import '../../core/constants/app_constants.dart';
import '../../core/utils/reader_page_math.dart';

class BookmarkItem {
  const BookmarkItem({
    required this.mediaId,
    required this.title,
    required this.poster,
    required this.source,
    required this.addedAt,
    this.status,
    this.type,
    this.score,
  });

  final String mediaId;
  final String title;
  final String poster;
  final MediaSource source;
  final int addedAt;
  final String? status;
  final String? type;
  final String? score;

  Map<String, dynamic> toJson() => {
        'mediaId': mediaId,
        'title': title,
        'poster': poster,
        'source': source.id,
        'addedAt': addedAt,
        'status': status,
        'type': type,
        'score': score,
      };

  static BookmarkItem? fromJson(Map<String, dynamic> json) {
    final src = MediaSource.fromId(json['source']?.toString());
    final id = (json['mediaId'] ?? json['animeId'] ?? '').toString().trim();
    if (src == null || id.isEmpty) return null;
    return BookmarkItem(
      mediaId: id,
      title: (json['title'] ?? 'Untitled').toString(),
      poster: (json['poster'] ?? '').toString(),
      source: src,
      addedAt: json['addedAt'] is num ? (json['addedAt'] as num).toInt() : 0,
      status: json['status']?.toString(),
      type: json['type']?.toString(),
      score: json['score']?.toString(),
    );
  }
}

class HistoryItem {
  const HistoryItem({
    required this.entryId,
    required this.entryTitle,
    required this.seriesId,
    required this.seriesTitle,
    required this.poster,
    required this.source,
    required this.watchedAt,
    this.lastPageIndex,
    this.totalPages,
    this.lastPositionSeconds,
    this.totalDurationSeconds,
  });

  /// `episodeId` untuk anime, `chapterId` untuk manga.
  final String entryId;
  final String entryTitle;

  /// `animeId` untuk anime, `mangaId` untuk manga.
  final String seriesId;
  final String seriesTitle;
  final String poster;
  final MediaSource source;
  final int watchedAt;

  /// Khusus manga reader: simpan posisi halaman terakhir untuk auto-resume.
  final int? lastPageIndex;
  final int? totalPages;

  /// Khusus anime player: simpan posisi detik terakhir & durasi total untuk auto-resume.
  final int? lastPositionSeconds;
  final int? totalDurationSeconds;

  bool get isVideoCompleted {
    if (!source.isAnime) return false;
    final pos = lastPositionSeconds;
    final dur = totalDurationSeconds;
    if (pos == null || dur == null || dur < 30) return false;
    return (pos / dur) >= 0.93;
  }

  bool get hasResumableVideoProgress {
    if (!source.isAnime) return false;
    final pos = lastPositionSeconds;
    if (pos == null || pos < 5) return false;
    return !isVideoCompleted;
  }

  double? get videoProgressRatio {
    if (!source.isAnime) return null;
    final pos = lastPositionSeconds;
    final dur = totalDurationSeconds;
    if (pos == null || pos <= 0 || dur == null || dur <= 0) return null;
    return (pos / dur).clamp(0.0, 1.0);
  }

  HistoryItem copyWith({
    String? entryId,
    String? entryTitle,
    String? seriesTitle,
    String? poster,
    int? watchedAt,
    int? lastPageIndex,
    int? totalPages,
    int? lastPositionSeconds,
    int? totalDurationSeconds,
  }) {
    return HistoryItem(
      entryId: entryId ?? this.entryId,
      entryTitle: entryTitle ?? this.entryTitle,
      seriesId: seriesId,
      seriesTitle: seriesTitle ?? this.seriesTitle,
      poster: poster ?? this.poster,
      source: source,
      watchedAt: watchedAt ?? this.watchedAt,
      lastPageIndex: lastPageIndex ?? this.lastPageIndex,
      totalPages: totalPages ?? this.totalPages,
      lastPositionSeconds: lastPositionSeconds ?? this.lastPositionSeconds,
      totalDurationSeconds: totalDurationSeconds ?? this.totalDurationSeconds,
    );
  }

  Map<String, dynamic> toJson() => {
        'entryId': entryId,
        'entryTitle': entryTitle,
        'seriesId': seriesId,
        'seriesTitle': seriesTitle,
        'poster': poster,
        'source': source.id,
        'watchedAt': watchedAt,
        'lastPageIndex': lastPageIndex,
        'totalPages': totalPages,
        'lastPositionSeconds': lastPositionSeconds,
        'totalDurationSeconds': totalDurationSeconds,
      };

  static HistoryItem? fromJson(Map<String, dynamic> json) {
    final src = MediaSource.fromId(json['source']?.toString());
    final entryId =
        (json['entryId'] ?? json['episodeId'] ?? '').toString().trim();
    if (src == null || entryId.isEmpty) return null;
    return HistoryItem(
      entryId: entryId,
      entryTitle: (json['entryTitle'] ?? json['episodeTitle'] ?? '').toString(),
      seriesId: (json['seriesId'] ?? json['animeId'] ?? '').toString().trim(),
      seriesTitle: (json['seriesTitle'] ?? json['animeTitle'] ?? '').toString(),
      poster: (json['poster'] ?? '').toString(),
      source: src,
      watchedAt:
          json['watchedAt'] is num ? (json['watchedAt'] as num).toInt() : 0,
      lastPageIndex: json['lastPageIndex'] is num
          ? (json['lastPageIndex'] as num).toInt()
          : null,
      totalPages: json['totalPages'] is num
          ? (json['totalPages'] as num).toInt()
          : null,
      lastPositionSeconds: json['lastPositionSeconds'] is num
          ? (json['lastPositionSeconds'] as num).toInt()
          : null,
      totalDurationSeconds: json['totalDurationSeconds'] is num
          ? (json['totalDurationSeconds'] as num).toInt()
          : null,
    );
  }
}

enum ReaderMode {
  webtoon,
  paged;

  static ReaderMode fromId(String? value) =>
      value == 'paged' ? ReaderMode.paged : ReaderMode.webtoon;
}

/// Progress per-episode (detik) atau per-chapter (halaman) agar daftar episode/chapter
/// selalu menampilkan progress bar & keterangan yang sama seperti di Riwayat.
class EntryProgress {
  const EntryProgress({
    required this.position,
    required this.total,
    required this.updatedAt,
    this.anchor,
  });

  /// Anime: detik terakhir; Komik: halaman 1-based (`anchor.page + 1`).
  /// Untuk komik ini proyeksi dari [anchor], bukan sumber kebenaran.
  final int position;

  /// Anime: durasi total (detik); Komik: jumlah total halaman.
  final int total;
  final int updatedAt;

  /// Anchor tempat terakhir membaca (komik saja). Satu sumber
  /// kebenaran progress komik; null untuk anime dan data lama yang
  /// belum termigrasi.
  final ReaderAnchor? anchor;

  static String keyOf(MediaSource source, String entryId) =>
      '${source.id}::$entryId';

  double get fraction {
    if (total <= 0) return position > 0 ? 0.08 : 0.0;
    return (position / total).clamp(0.0, 1.0);
  }

  bool get isAnimeCompleted => total > 20 && position >= total * 0.92;
  bool get isMangaCompleted => total > 0 && position >= total;

  /// Field lama p/t/u selalu ditulis sebagai proyeksi 1-based dari
  /// anchor supaya versi lama (downgrade) membaca halaman yang sama;
  /// anchor lengkap ada di field tambahan `r` (v=2).
  Map<String, dynamic> toJson() {
    final a = anchor;
    if (a == null) {
      return {
        'p': position,
        't': total,
        'u': updatedAt,
      };
    }
    return {
      'p': a.page + 1,
      't': a.total > 0 ? a.total : total,
      'u': a.updatedAt,
      'r': a.toJson(),
    };
  }

  static EntryProgress? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final p = raw['p'] is num ? (raw['p'] as num).toInt() : 0;
    final t = raw['t'] is num ? (raw['t'] as num).toInt() : 0;
    final u = raw['u'] is num ? (raw['u'] as num).toInt() : 0;
    final anchor = ReaderAnchor.fromJson(raw['r']);
    if (anchor != null) {
      // Anchor sumber kebenaran; p/t/u hanya proyeksi.
      return EntryProgress(
        position: anchor.page + 1,
        total: anchor.total > 0 ? anchor.total : t,
        updatedAt: anchor.updatedAt,
        anchor: anchor,
      );
    }
    if (p <= 0 && t <= 0) return null;
    return EntryProgress(position: p, total: t, updatedAt: u);
  }
}

/// Item kotak masuk notifikasi (episode baru bookmark, chapter baru, & update aplikasi).
class AppNotificationItem {
  const AppNotificationItem({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.createdAt,
    this.source,
    this.seriesId = '',
    this.entryId,
    this.poster = '',
    this.read = false,
  });

  final String id;

  /// `'episode'`, `'chapter'`, atau `'appUpdate'`
  final String type;
  final String title;
  final String body;
  final MediaSource? source;
  final String seriesId;
  final String? entryId;
  final String poster;
  final int createdAt;
  final bool read;

  AppNotificationItem copyWith({bool? read}) => AppNotificationItem(
        id: id,
        type: type,
        title: title,
        body: body,
        source: source,
        seriesId: seriesId,
        entryId: entryId,
        poster: poster,
        createdAt: createdAt,
        read: read ?? this.read,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'title': title,
        'body': body,
        'source': source?.id,
        'seriesId': seriesId,
        'entryId': entryId,
        'poster': poster,
        'createdAt': createdAt,
        'read': read,
      };

  static AppNotificationItem? fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString().trim();
    final title = (json['title'] ?? '').toString().trim();
    if (id.isEmpty || title.isEmpty) return null;
    return AppNotificationItem(
      id: id,
      type: (json['type'] ?? 'episode').toString().trim(),
      title: title,
      body: (json['body'] ?? '').toString().trim(),
      source: MediaSource.fromId(json['source']?.toString()),
      seriesId: (json['seriesId'] ?? '').toString().trim(),
      entryId: json['entryId']?.toString().trim(),
      poster: (json['poster'] ?? '').toString().trim(),
      createdAt:
          json['createdAt'] is num ? (json['createdAt'] as num).toInt() : 0,
      read: json['read'] == true,
    );
  }
}
