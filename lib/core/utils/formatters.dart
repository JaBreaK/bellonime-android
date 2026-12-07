import 'dart:ui';

const List<FontFeature> kTabularFigures = [FontFeature.tabularFigures()];

/// Hapus simbol bintang bawaan sumber (`★`, `⭐`, `☆`) dan nilai kosong/nol.
String? formatScore(dynamic score) {
  if (score == null) return null;
  final raw = score is Map ? score['value'] : score;
  if (raw == null) return null;

  final cleaned = raw.toString().replaceAll(RegExp(r'[★☆⭐]'), '').trim();
  if (cleaned.isEmpty ||
      cleaned == '0' ||
      cleaned == '0.0' ||
      cleaned == '0.00' ||
      cleaned == '?' ||
      cleaned.toUpperCase() == 'N/A') {
    return null;
  }
  return cleaned;
}

/// Format angka rating ke 1 desimal untuk pill detail (`7.6` / `85%`).
({String value, bool isPercent})? formatDetailRating(dynamic score) {
  final cleaned = formatScore(score);
  if (cleaned == null) return null;

  final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(cleaned);
  if (match == null) return null;

  var val = double.tryParse(match.group(1)!) ?? 0;
  if (val <= 0) return null;
  if (val > 10 && val <= 100) val = val / 10;
  final clamped = val.clamp(0.0, 10.0);
  final isPercent = cleaned.contains('%');

  return (
    value: isPercent ? '${(clamped * 10).round()}%' : clamped.toStringAsFixed(1),
    isPercent: isPercent,
  );
}

/// Bersihkan proxy WordPress `i0.wp.com` yang kadang lambat/gagal.
String sanitizePosterUrl(String? url) {
  if (url == null) return '';
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  return trimmed.replaceFirst('https://i0.wp.com/', 'https://');
}

/// Hapus prefix `"Sinopsis:"` dobel dari hasil scrape.
String stripSynopsisPrefix(String text) {
  return text.replaceFirst(RegExp(r'^\s*sinopsis\s*:\s*', caseSensitive: false), '').trim();
}

/// Normalisasi label kualitas server (`unknown` -> `Auto`).
String normalizeQualityLabel(String? raw) {
  final cleaned = (raw ?? '').trim();
  if (cleaned.isEmpty ||
      RegExp(r'^(unknown|none)$', caseSensitive: false).hasMatch(cleaned) ||
      cleaned == '-') {
    return 'Auto';
  }
  return cleaned;
}

/// Hapus suffix resolusi dobel pada nama server (mis. `Mega 480p` di grup `480p` -> `Mega`).
String cleanServerTitle(String serverTitle, String? qualityTitle) {
  final trimmed = serverTitle.trim();
  if (trimmed.isEmpty) return 'Default';
  final normQ = normalizeQualityLabel(qualityTitle);
  if (normQ != 'Auto') {
    final escaped = RegExp.escape(normQ);
    final stripped =
        trimmed.replaceFirst(RegExp('\\s*\\(?$escaped\\)?\\s*\$', caseSensitive: false), '').trim();
    if (stripped.isNotEmpty) return stripped;
  }
  return trimmed;
}

/// Ekstrak angka episode/chapter dari judul atau angka mentah.
double? parseEpisodeNumber(dynamic title) {
  if (title == null) return null;
  if (title is num) return title.toDouble();
  final str = title.toString().trim();
  final direct = double.tryParse(str);
  if (direct != null) return direct;

  final epMatch = RegExp(
    r'(?:episode|eps?\.?|ova|chapter|ch\.?)\s*(\d+(?:\.\d+)?)',
    caseSensitive: false,
  ).firstMatch(str);
  if (epMatch != null) return double.tryParse(epMatch.group(1)!);

  final anyMatch = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(str);
  return anyMatch != null ? double.tryParse(anyMatch.group(1)!) : null;
}

/// Format label episode singkat untuk badge poster (strip awalan `EP` / `Eps`).
String cleanEpisodeBadge(dynamic value) {
  if (value == null) return '';
  return value.toString().trim().replaceFirst(RegExp(r'^eps?\.?\s*', caseSensitive: false), '');
}

/// Ringkas judul episode panjang menjadi `Episode X` agar nomor tidak terpotong elipsis.
String compactEpisodeTitle(String rawTitle) {
  final trimmed = rawTitle.trim();
  if (trimmed.isEmpty) return 'Episode';
  final num = parseEpisodeNumber(trimmed);
  if (num != null) {
    final s = num == num.truncateToDouble() ? num.toInt().toString() : num.toString();
    final isOva = RegExp(r'\bova\b', caseSensitive: false).hasMatch(trimmed);
    return isOva ? 'OVA $s' : 'Episode $s';
  }
  return trimmed;
}

/// Ringkas label tab format unduhan (mis. `x265 [Mode Irit Kuota]` -> `x265`).
String compactDownloadFormatLabel(String rawTitle) {
  final trimmed = rawTitle.trim();
  if (trimmed.isEmpty) return 'Download';
  final stripped = trimmed
      .replaceAll(RegExp(r'\s*[\[\(][^\]\)]*[\]\)]\s*'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return stripped.isNotEmpty ? stripped : trimmed;
}

/// Format rentang nomor episode/chapter ringkas (`Ep 1–10`, `Ch. 1–156`) tanpa menduplikasi jumlah tab.
String? formatEntryRangeLabel(
  Iterable<double?> numbers, {
  required String prefix,
}) {
  double? minVal;
  double? maxVal;
  for (final n in numbers) {
    if (n == null) continue;
    if (minVal == null || n < minVal) minVal = n;
    if (maxVal == null || n > maxVal) maxVal = n;
  }
  if (minVal == null || maxVal == null) return null;
  final minStr = formatChapterNumber(minVal);
  final maxStr = formatChapterNumber(maxVal);
  if (minStr == maxStr) return '$prefix $minStr';
  return '$prefix $minStr–$maxStr';
}

/// Format ukuran byte menjadi label mudah dibaca (`0 B`, `420 KB`, `14.2 MB`, `1.2 GB`).
String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb >= 100 ? 0 : 1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb >= 100 ? 0 : 1)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB';
}

/// Format detik video menjadi timestamp ringkas (`12:34` atau `1:05:12`).
String formatDurationTimestamp(int totalSeconds) {
  final safe = totalSeconds < 0 ? 0 : totalSeconds;
  final hours = safe ~/ 3600;
  final minutes = (safe % 3600) ~/ 60;
  final seconds = safe % 60;
  final secStr = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    final minStr = minutes.toString().padLeft(2, '0');
    return '$hours:$minStr:$secStr';
  }
  return '$minutes:$secStr';
}

/// Format angka integer bila tanpa desimal (`156.0` -> `156`, `12.5` -> `12.5`).
String formatChapterNumber(dynamic raw) {
  if (raw == null) return '';
  if (raw is int) return raw.toString();
  if (raw is double) {
    return raw == raw.truncateToDouble() ? raw.toInt().toString() : raw.toString();
  }
  return raw.toString().trim();
}

/// Format tanggal Indonesia ringkas (`5 Des 2026`) tanpa ketergantungan `intl`.
String? formatShortDateId(String? isoDate) {
  if (isoDate == null || isoDate.trim().isEmpty) return null;
  final dt = DateTime.tryParse(isoDate.trim());
  if (dt == null) return null;
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
    'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des',
  ];
  return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
}

/// Format waktu relatif bahasa Indonesia (`Baru saja`, `15 mnt lalu`, `2 jam lalu`, dst).
String formatRelativeTimeId(int timestampMs, {DateTime? now}) {
  final ref = now ?? DateTime.now();
  final diffSec = ((ref.millisecondsSinceEpoch - timestampMs) ~/ 1000).clamp(0, 1 << 31);
  if (diffSec < 60) return 'Baru saja';
  final diffMin = diffSec ~/ 60;
  if (diffMin < 60) return '$diffMin mnt lalu';
  final diffHour = diffMin ~/ 60;
  if (diffHour < 24) return '$diffHour jam lalu';
  final diffDay = diffHour ~/ 24;
  if (diffDay < 30) return '$diffDay hari lalu';
  final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs);
  return formatShortDateId(dt.toIso8601String()) ?? '';
}

const List<String> _popularGenreOrder = [
  'action',
  'adventure',
  'fantasy',
  'isekai',
  'murim',
  'martial-arts',
  'comedy',
  'romance',
  'magic',
  'drama',
  'shounen',
  'seinen',
  'supernatural',
  'sci-fi',
  'mystery',
  'school-life',
  'school',
  'slice-of-life',
  'wuxia',
  'game',
  'demon',
  'horror',
  'thriller',
  'psychological',
  'sports',
  'historical',
  'tragedy',
  'mecha',
  'music',
  'military',
  'harem',
  'shoujo',
  'josei',
  'josei-genre',
];

const List<String> _deferredGenreOrder = [
  'adult-cast',
  'mature',
  'ecchi',
  'boys-love',
  'girls-love',
  'yaoi',
  'yuri',
  'erotica',
  'adult',
  'smut',
  'hentai',
];

final Map<String, int> _popularRank = {
  for (var i = 0; i < _popularGenreOrder.length; i++) _popularGenreOrder[i]: i,
};
final Map<String, int> _deferredRank = {
  for (var i = 0; i < _deferredGenreOrder.length; i++) _deferredGenreOrder[i]: i,
};

String _normalizeGenreKey(String value) {
  return value
      .toLowerCase()
      .trim()
      .replaceAll(RegExp('[\'"]'), '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
}

/// Urutkan genre populer di depan dan tag dewasa/niche di belakang tanpa menghapus item.
List<T> sortGenresByPriority<T>(List<T> items, String Function(T item) getKey) {
  final copy = List<T>.from(items);
  copy.sort((a, b) {
    final keyA = _normalizeGenreKey(getKey(a));
    final keyB = _normalizeGenreKey(getKey(b));

    final popA = _popularRank[keyA];
    final popB = _popularRank[keyB];
    if (popA != null || popB != null) {
      if (popA == null) return 1;
      if (popB == null) return -1;
      return popA.compareTo(popB);
    }

    final defA = _deferredRank[keyA];
    final defB = _deferredRank[keyB];
    if (defA != null || defB != null) {
      if (defA == null) return -1;
      if (defB == null) return 1;
      return defA.compareTo(defB);
    }

    return keyA.compareTo(keyB);
  });
  return copy;
}
