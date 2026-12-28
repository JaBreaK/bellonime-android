import '../../data/models/anime_models.dart';
import 'formatters.dart';

const List<String> _defunctHostFragments = [
  'solidfiles',
  'zippyshare',
  'hadestream',
];

bool isDefunctStreamHost(String hostOrTitle) {
  final lower = hostOrTitle.toLowerCase();
  for (final frag in _defunctHostFragments) {
    if (lower.contains(frag)) return true;
  }
  return false;
}

/// Perbaiki URL embed yang rusak/ganda (mis. Otakudesu `filedon.co/embed/https://filedon.co/view/<id>`),
/// tolak placeholder (`no iframe found`), dan lewati domain mati permanen (`solidfiles`/`zippyshare`).
String normalizeStreamUrl(String? raw) {
  if (raw == null) return '';
  var s = raw.trim();
  if (s.isEmpty || s.toLowerCase() == 'no iframe found') return '';
  if (s.startsWith('//')) s = 'https:$s';

  // Perbaiki pola rusak: https://filedon.co/embed/https://filedon.co/view/<id>
  final brokenFiledon = RegExp(
    r'^https?://(?:www\.)?filedon\.co/embed/https?://(?:www\.)?filedon\.co/(?:view|embed)/([A-Za-z0-9_-]+)',
    caseSensitive: false,
  ).firstMatch(s);
  if (brokenFiledon != null) {
    return 'https://filedon.co/embed/${brokenFiledon.group(1)}';
  }

  // Konversi halaman view filedon langsung ke endpoint embed agar tidak muncul halaman web penuh.
  final viewFiledon = RegExp(
    r'^https?://(?:www\.)?filedon\.co/view/([A-Za-z0-9_-]+)',
    caseSensitive: false,
  ).firstMatch(s);
  if (viewFiledon != null) {
    return 'https://filedon.co/embed/${viewFiledon.group(1)}';
  }

  final uri = Uri.tryParse(s);
  if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) {
    return '';
  }
  if (isDefunctStreamHost(uri.host)) return '';
  return s;
}

class StreamCandidate {
  const StreamCandidate({
    required this.serverId,
    required this.hostLabel,
    required this.qualityKey,
    required this.priority,
  });

  final String serverId;
  final String hostLabel;
  final String qualityKey;

  /// Makin kecil makin diprioritaskan untuk dipilih otomatis.
  final int priority;
}

class QualityOption {
  const QualityOption({
    required this.id,
    required this.label,
    required this.chipLabel,
    required this.candidates,
    this.rungId,
  });

  final String id;
  final String label;
  final String chipLabel;
  final List<StreamCandidate> candidates;

  /// Tingkat tangga resolusi opsi ini (lihat qualityLadder). Untuk opsi
  /// eksplisit sama dengan [id]. Untuk Auto: tingkat tertinggi yang
  /// tersedia, karena antrean Auto hanya berisi tingkat itu; turun ke
  /// tingkat berikutnya wajib konfirmasi pengguna. Null untuk tingkat
  /// unknown (`Auto (server lain)`, tingkat terakhir di bawah tangga)
  /// dan untuk Auto bila tidak ada resolusi eksplisit sama sekali,
  /// karena saat itu Auto sendiri berisi kandidat unknown.
  final String? rungId;
}

/// Skor stabilitas/kecepatan host berbasis uji live anime lama & terbaru (makin kecil makin baik).
int computeHostPriority(String hostOrTitle, {String? knownUrl}) {
  final combined = '${hostOrTitle.toLowerCase()} ${(knownUrl ?? '').toLowerCase()}';
  if (RegExp(r'\.(mp4|m3u8)(\?|$)').hasMatch(combined)) return 0;
  if (isDefunctStreamHost(combined)) return 95;
  if (combined.contains('dood') || combined.contains('playmogo')) return 85;
  if (combined.contains('blogger') ||
      combined.contains('blogspot') ||
      combined.contains('odcdn')) {
    return 10;
  }
  if (combined.contains('wibufile') ||
      combined.contains('premium') ||
      combined.contains('ondesu') ||
      combined.contains('odstream') ||
      combined.contains('playdesu') ||
      combined.contains('desudesu') ||
      combined.contains('moedesu') ||
      combined.contains('otakustream') ||
      combined.contains('otakuplay') ||
      combined.contains('desudrive') ||
      combined.contains('desustream') ||
      combined.contains('filedon') ||
      combined.contains('vip')) {
    return 14;
  }
  if (combined.contains('kraken') ||
      combined.contains('gdrive') ||
      combined.contains('acefile') ||
      combined.contains('vidhide') ||
      combined.contains('streamwish') ||
      combined.contains('yourupload')) {
    return 28;
  }
  if (combined.contains('pixeldrain') ||
      combined.contains('pdrain') ||
      combined.contains('nakama') ||
      combined.contains('filelions') ||
      combined.contains('mp4upload') ||
      combined.contains('mp4load')) {
    return 34;
  }
  if (combined.contains('mega')) return 55;
  return 38;
}

String _canonicalQualityId(String rawTitle) {
  final norm = normalizeQualityLabel(rawTitle);
  final lower = norm.toLowerCase();
  if (lower == 'auto') return 'auto';
  if (lower.contains('4k') || lower.contains('2160')) return '4k';
  if (lower.contains('1080')) return '1080p';
  if (lower.contains('720')) return '720p';
  if (lower.contains('480')) return '480p';
  if (lower.contains('360')) return '360p';
  return lower;
}

String _qualityDisplayLabel(String id) => switch (id) {
      'auto' => 'Auto (Terbaik)',
      'unknown' => 'Auto (server lain)',
      '4k' => '4K',
      '1080p' => '1080p',
      '720p' => '720p',
      '480p' => '480p',
      '360p' => '360p',
      _ => id.toUpperCase(),
    };

String _qualityChipLabel(String id) => switch (id) {
      'auto' => 'Auto',
      'unknown' => 'Auto (server lain)',
      '4k' => '4K',
      _ => id,
    };

int _qualitySortRank(String id) => switch (id) {
      'auto' => 0,
      '4k' => 1,
      '1080p' => 2,
      '720p' => 3,
      '480p' => 4,
      '360p' => 5,
      _ => 10,
    };

/// Bangun daftar kualitas sederhana (`Auto`, `1080p`, `720p`, `480p`, `360p`)
/// lengkap dengan antrean kandidat server yang sudah diurutkan untuk auto-failover.
///
/// Auto mengikuti tangga resolusi: antreannya hanya berisi kandidat satu
/// tingkat, yaitu tingkat tertinggi yang tersedia. Kandidat yang
/// resolusinya tidak diketahui (URL default dan grup non-tangga seperti
/// `unknown`) adalah tingkat terpisah paling bawah berlabel
/// `Auto (server lain)`, bukan bagian tingkat tertinggi: label Auto
/// tingkat tertinggi tidak pernah memutar resolusi yang tidak diketahui,
/// dan bonus prioritas URL default hanya berlaku di dalam tingkat
/// unknown. Kandidat tingkat lebih rendah juga tidak masuk antrean Auto,
/// jadi failover Auto tidak pernah turun resolusi diam diam: semua server
/// tingkat itu mati berarti berhenti dan minta konfirmasi turun satu
/// tingkat (lihat nextLowerQuality), sampai unknown sebagai tingkat
/// terakhir. Bila tidak ada tingkat diketahui sama sekali, Auto sendiri
/// berisi kandidat unknown supaya jalur default tidak putus. Di dalam
/// satu tingkat, urutan tetap prioritas host tercepat.
List<QualityOption> buildQualityOptions(EpisodeDetail detail) {
  final byQuality = <String, List<StreamCandidate>>{};
  final seenPerQuality = <String, Set<String>>{};

  void addCandidate(String qId, StreamCandidate candidate) {
    final seen = seenPerQuality.putIfAbsent(qId, () => <String>{});
    if (!seen.add(candidate.serverId)) return;
    byQuality.putIfAbsent(qId, () => <StreamCandidate>[]).add(candidate);
  }

  final cleanDefault = normalizeStreamUrl(detail.defaultStreamingUrl);
  final defaultCandidate = cleanDefault.isNotEmpty
      ? StreamCandidate(
          serverId: 'direct:$cleanDefault',
          hostLabel: 'Default',
          qualityKey: 'unknown',
          // Beri sedikit bonus karena URL sudah siap tanpa round-trip API tambahan,
          // kecuali jika host-nya Mega dan ada host CDN cepat lain.
          priority: computeHostPriority('', knownUrl: cleanDefault) - 2,
        )
      : null;

  for (final q in detail.qualities) {
    final qId = _canonicalQualityId(q.title);
    for (final s in q.serverList) {
      if (s.serverId.isEmpty) continue;
      final cleanName = cleanServerTitle(s.title, q.title);
      if (isDefunctStreamHost(cleanName)) continue;
      addCandidate(
        qId,
        StreamCandidate(
          serverId: s.serverId,
          hostLabel: cleanName,
          qualityKey: qId,
          priority: computeHostPriority(cleanName),
        ),
      );
    }
  }

  // Urutkan server di setiap resolusi berdasarkan prioritas host tercepat.
  for (final list in byQuality.values) {
    list.sort((a, b) => a.priority.compareTo(b.priority));
  }

  // Tingkat tertinggi tangga yang benar benar tersedia di episode ini.
  String? topRungId;
  for (final rung in qualityLadder) {
    if ((byQuality[rung] ?? const []).isNotEmpty) {
      topRungId = rung;
      break;
    }
  }

  // Tingkat unknown = kandidat resolusi tidak diketahui: URL default
  // dan semua grup non-tangga. Tingkat ini di bawah semua tingkat
  // diketahui, jadi kandidatnya tidak pernah mendahului atau bergabung
  // dengan tingkat tertinggi Auto.
  final unknownQueue = <StreamCandidate>[];
  final unknownSeen = <String>{};
  void pushUnknown(StreamCandidate c) {
    if (!unknownSeen.add(c.serverId)) return;
    unknownQueue.add(
      StreamCandidate(
        serverId: c.serverId,
        hostLabel: c.hostLabel,
        qualityKey: 'unknown',
        priority: c.priority,
      ),
    );
  }

  if (defaultCandidate != null) pushUnknown(defaultCandidate);
  for (final entry in byQuality.entries) {
    if (qualityLadder.contains(entry.key)) continue;
    for (final c in entry.value) {
      pushUnknown(c);
    }
  }
  // Di dalam satu tingkat, host tercepat dulu.
  unknownQueue.sort((a, b) => a.priority.compareTo(b.priority));

  // Antrean Auto = satu tingkat saja: tingkat tertinggi di atas.
  // Kandidat tingkat lebih rendah dan unknown sengaja tidak dimasukkan
  // supaya failover tidak bisa menyeberang tingkat tanpa konfirmasi.
  // Tanpa tingkat diketahui, Auto berisi tingkat unknown itu sendiri.
  final autoQueue = topRungId == null
      ? unknownQueue
      : List<StreamCandidate>.of(byQuality[topRungId]!);

  if (autoQueue.isEmpty) return const [];

  final options = <QualityOption>[
    QualityOption(
      id: 'auto',
      // Tanpa tingkat diketahui, Auto berisi kandidat unknown: labelnya
      // Auto (server lain), bukan Auto (Terbaik), karena tidak ada
      // kualitas diketahui yang bisa diklaim terbaik.
      label: topRungId == null
          ? _qualityDisplayLabel('unknown')
          : 'Auto (${_qualityDisplayLabel(topRungId)})',
      // Chip resolusi dulu supaya kalimat dialog berbunyi
      // "Server 1080p (Auto) tidak bisa diputar" di semua tempat
      // chipLabel dipakai.
      chipLabel: topRungId == null
          ? _qualityChipLabel('unknown')
          : '${_qualityChipLabel(topRungId)} (Auto)',
      candidates: autoQueue,
      rungId: topRungId,
    ),
  ];

  // Tambahkan opsi resolusi eksplisit dari tangga saja; grup non-tangga
  // sudah tergabung di tingkat unknown di bawah.
  final explicitKeys = byQuality.keys.where(qualityLadder.contains).toList()
    ..sort((a, b) => _qualitySortRank(a).compareTo(_qualitySortRank(b)));

  for (final qId in explicitKeys) {
    final list = byQuality[qId]!;
    if (list.isEmpty) continue;
    options.add(
      QualityOption(
        id: qId,
        label: _qualityDisplayLabel(qId),
        chipLabel: _qualityChipLabel(qId),
        candidates: list,
        rungId: qId,
      ),
    );
  }

  // Tingkat unknown terakhir, hanya bila Auto bukan tingkat itu sendiri.
  if (topRungId != null && unknownQueue.isNotEmpty) {
    options.add(
      QualityOption(
        id: 'unknown',
        label: _qualityDisplayLabel('unknown'),
        chipLabel: _qualityChipLabel('unknown'),
        candidates: unknownQueue,
      ),
    );
  }

  return options;
}

/// Pilih opsi kualitas awal sesuai preferensi user (`auto`, `1080p`, `720p`, `480p`, `360p`).
/// Jika resolusi target tidak tersedia (mis. `1080p` di Otakudesu), otomatis turun ke resolusi
/// tertinggi di bawahnya (`720p` -> `480p` -> `360p`), baru terakhir fallback ke `Auto`.
QualityOption? pickInitialQuality(
  List<QualityOption> options,
  String preferredQualityId,
) {
  if (options.isEmpty) return null;
  final target = preferredQualityId.trim().toLowerCase();
  // Tingkat unknown adalah jalur darurat terakhir, bukan preferensi:
  // kalau sempat tersimpan sebagai pilihan, awalnya tetap Auto.
  if (target.isEmpty || target == 'auto' || target == 'unknown') {
    return options.first;
  }

  const ladder = ['4k', '1080p', '720p', '480p', '360p'];
  final startIdx = ladder.indexOf(target);
  if (startIdx >= 0) {
    for (var i = startIdx; i < ladder.length; i++) {
      final id = ladder[i];
      for (final opt in options) {
        if (opt.id == id) return opt;
      }
    }
    for (var i = startIdx - 1; i >= 0; i--) {
      final id = ladder[i];
      for (final opt in options) {
        if (opt.id == id) return opt;
      }
    }
  } else {
    for (final opt in options) {
      if (opt.id == target) return opt;
    }
  }
  return options.first;
}

/// Pola teks halaman embed mati (soft-404: HTTP 200 tapi file sudah tidak
/// ada, mis. "File no longer accessible"). Satu sumber pola dipakai bersama
/// oleh deteksi Dart di bawah dan regex JavaScript di video bridge, supaya
/// keduanya tidak pernah berbeda.
///
/// Pola kuat menyebut subjek file/video secara eksplisit dan boleh gagal
/// seketika. Pola lemah ("error loading media", "no longer available"
/// tanpa subjek, "tidak tersedia") bisa muncul di halaman yang sebenarnya
/// hidup atau gangguan sesaat, jadi hanya sinyal penguat: video bridge
/// baru melaporkan mati bila pola lemah masih ada dan tetap tidak ada
/// video playable pada cek berikutnya.
const List<String> deadEmbedStrongTextPatterns = [
  r'file\s+no\s+longer\s+(?:accessible|available)',
  r'(?:file|video)\s+(?:not\s+found|was\s+deleted|has\s+been\s+(?:deleted|removed)|does\s+not\s+exist|removed|deleted)',
  r'(?:file|video)\s+is\s+no\s+longer\s+(?:available|accessible)',
  r'this\s+(?:file|video)\s+(?:has\s+been\s+(?:deleted|removed)|does\s+not\s+exist)',
  r'(?:file|video)\s+(?:tidak\s+ditemukan|sudah\s+dihapus|telah\s+dihapus|tidak\s+dapat\s+diakses)',
];

const List<String> deadEmbedWeakTextPatterns = [
  r'no\s+longer\s+(?:accessible|available)',
  r'(?:file|video)\s+(?:expired|unavailable)',
  r'this\s+(?:file|video)\s+is\s+unavailable',
  r'(?:file|video)\s+you\s+(?:are\s+)?looking\s+for',
  r'error\s+loading\s+media',
  r'(?:file|video)\s+tidak\s+tersedia',
];

/// Semua pola (kuat + lemah), untuk pemakai yang hanya butuh daftar gabungan.
const List<String> deadEmbedTextPatterns = [
  ...deadEmbedStrongTextPatterns,
  ...deadEmbedWeakTextPatterns,
];

enum DeadEmbedSignal { none, weak, strong }

final RegExp _deadEmbedStrongRx = RegExp(
  deadEmbedStrongTextPatterns.join('|'),
  caseSensitive: false,
);

final RegExp _deadEmbedWeakRx = RegExp(
  deadEmbedWeakTextPatterns.join('|'),
  caseSensitive: false,
);

/// Klasifikasi teks halaman embed. Video yang benar benar bisa diputar
/// selalu menang: halaman player yang hidup tidak pernah dianggap mati
/// hanya karena ada teks mirip di sekitarnya. Teks panjang halaman normal
/// juga bukan halaman mati walau memuat frasa mirip.
DeadEmbedSignal classifyDeadEmbedText(
  String text, {
  required bool hasPlayableVideo,
}) {
  if (hasPlayableVideo) return DeadEmbedSignal.none;
  final trimmed = text.trim();
  if (trimmed.isEmpty || trimmed.length > 1500) return DeadEmbedSignal.none;
  if (_deadEmbedStrongRx.hasMatch(trimmed)) return DeadEmbedSignal.strong;
  if (_deadEmbedWeakRx.hasMatch(trimmed)) return DeadEmbedSignal.weak;
  return DeadEmbedSignal.none;
}

/// True hanya untuk pola kuat: halaman embed yang boleh dianggap mati
/// seketika. Pola lemah butuh konfirmasi cek berikutnya di video bridge.
bool isDeadEmbedPageText(String text, {required bool hasPlayableVideo}) =>
    classifyDeadEmbedText(text, hasPlayableVideo: hasPlayableVideo) ==
    DeadEmbedSignal.strong;

/// Tangga resolusi eksplisit dari tinggi ke rendah. Auto mengikuti
/// tangga ini: antreannya hanya tingkat tertinggi yang tersedia (lihat
/// QualityOption.rungId), dan menyeberang ke tingkat berikutnya wajib
/// konfirmasi pengguna.
const List<String> qualityLadder = ['4k', '1080p', '720p', '480p', '360p'];

/// Opsi satu tingkat di bawah posisi [currentId] yang benar benar
/// tersedia di [options], atau null kalau sudah paling rendah. Untuk
/// Auto, posisinya adalah tingkat awalnya (rungId opsi Auto), jadi Auto
/// yang mulai di 1080p turunnya ke 720p setelah konfirmasi, sama seperti
/// resolusi eksplisit. Turunnya bertahap, tidak melompat tingkat yang
/// tersedia. Di bawah tingkat diketahui terendah masih ada tingkat
/// unknown (`Auto (server lain)`) bila tersedia; dari unknown tidak ada
/// turun lagi.
QualityOption? nextLowerQuality(
  List<QualityOption> options,
  String currentId,
) {
  final normalized = currentId.trim().toLowerCase();
  var idx = qualityLadder.indexOf(normalized);
  if (idx < 0 && normalized == 'auto') {
    for (final opt in options) {
      if (opt.id == 'auto' && opt.rungId != null) {
        idx = qualityLadder.indexOf(opt.rungId!);
        break;
      }
    }
  }
  if (idx < 0) return null;
  for (var i = idx + 1; i < qualityLadder.length; i++) {
    for (final opt in options) {
      if (opt.id == qualityLadder[i] && opt.candidates.isNotEmpty) {
        return opt;
      }
    }
  }
  // Tingkat terakhir di bawah tangga: kandidat resolusi tidak diketahui.
  for (final opt in options) {
    if (opt.id == 'unknown' && opt.candidates.isNotEmpty) return opt;
  }
  return null;
}
