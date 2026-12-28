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
  });

  final String id;
  final String label;
  final String chipLabel;
  final List<StreamCandidate> candidates;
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
      '4k' => '4K',
      '1080p' => '1080p',
      '720p' => '720p',
      '480p' => '480p',
      '360p' => '360p',
      _ => id.toUpperCase(),
    };

String _qualityChipLabel(String id) => switch (id) {
      'auto' => 'Auto',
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

/// Rank preferensi resolusi saat memilih kandidat otomatis di mode `Auto`:
/// Auto/1080p/720p diutamakan agar tajam & tetap memilih host tercepat lebih dulu.
int _autoQualityPreference(String id) => switch (id) {
      'auto' => 0,
      '1080p' => 1,
      '720p' => 2,
      '480p' => 3,
      '360p' => 4,
      '4k' => 5,
      _ => 6,
    };

/// Bangun daftar kualitas sederhana (`Auto (Terbaik)`, `1080p`, `720p`, `480p`, `360p`)
/// lengkap dengan antrean kandidat server yang sudah diurutkan untuk auto-failover.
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
          qualityKey: 'auto',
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

  // Susun antrean komprehensif untuk `Auto (Terbaik)` dari seluruh kandidat episode.
  final autoQueue = <StreamCandidate>[];
  final autoSeen = <String>{};
  void pushAuto(StreamCandidate c) {
    if (autoSeen.add(c.serverId)) autoQueue.add(c);
  }

  final allCandidates = <StreamCandidate>[
    if (defaultCandidate != null) defaultCandidate,
    for (final list in byQuality.values) ...list,
  ];
  allCandidates.sort((a, b) {
    final pCmp = a.priority.compareTo(b.priority);
    if (pCmp != 0) return pCmp;
    return _autoQualityPreference(a.qualityKey)
        .compareTo(_autoQualityPreference(b.qualityKey));
  });
  for (final c in allCandidates) {
    pushAuto(c);
  }

  if (autoQueue.isEmpty) return const [];

  final options = <QualityOption>[
    QualityOption(
      id: 'auto',
      label: _qualityDisplayLabel('auto'),
      chipLabel: _qualityChipLabel('auto'),
      candidates: autoQueue,
    ),
  ];

  // Tambahkan opsi resolusi eksplisit (tidak menduplikasi grup `auto`).
  final explicitKeys = byQuality.keys.where((k) => k != 'auto').toList()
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
  if (target.isEmpty || target == 'auto') {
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
const List<String> deadEmbedTextPatterns = [
  r'file\s+no\s+longer\s+(?:accessible|available)',
  r'no\s+longer\s+(?:accessible|available)',
  r'(?:file|video)\s+(?:not\s+found|was\s+deleted|has\s+been\s+(?:deleted|removed)|does\s+not\s+exist|removed|deleted|expired|unavailable)',
  r'(?:file|video)\s+is\s+no\s+longer\s+(?:available|accessible)',
  r'this\s+(?:file|video)\s+(?:is\s+unavailable|has\s+been\s+(?:deleted|removed)|does\s+not\s+exist)',
  r'(?:file|video)\s+you\s+(?:are\s+)?looking\s+for',
  r'error\s+loading\s+media',
  r'(?:file|video)\s+(?:tidak\s+ditemukan|tidak\s+tersedia|sudah\s+dihapus|telah\s+dihapus|tidak\s+dapat\s+diakses)',
];

final RegExp _deadEmbedTextRx = RegExp(
  deadEmbedTextPatterns.join('|'),
  caseSensitive: false,
);

/// True kalau teks halaman embed menunjukkan file mati. Video yang benar
/// benar bisa diputar selalu menang: halaman player yang hidup tidak pernah
/// dianggap mati hanya karena ada teks mirip di sekitarnya.
bool isDeadEmbedPageText(String text, {required bool hasPlayableVideo}) {
  if (hasPlayableVideo) return false;
  final trimmed = text.trim();
  if (trimmed.isEmpty || trimmed.length > 1500) return false;
  return _deadEmbedTextRx.hasMatch(trimmed);
}

/// Tangga resolusi eksplisit dari tinggi ke rendah. `auto` bukan anak
/// tangga: antreannya campuran semua resolusi.
const List<String> qualityLadder = ['4k', '1080p', '720p', '480p', '360p'];

/// Opsi satu tingkat di bawah [currentId] yang benar benar tersedia di
/// [options], atau null kalau sudah paling rendah / sedang di Auto.
/// Turunnya bertahap: 1080p ke 720p, bukan langsung ke Auto atau 360p.
QualityOption? nextLowerQuality(
  List<QualityOption> options,
  String currentId,
) {
  final idx = qualityLadder.indexOf(currentId.trim().toLowerCase());
  if (idx < 0) return null;
  for (var i = idx + 1; i < qualityLadder.length; i++) {
    for (final opt in options) {
      if (opt.id == qualityLadder[i] && opt.candidates.isNotEmpty) {
        return opt;
      }
    }
  }
  return null;
}
