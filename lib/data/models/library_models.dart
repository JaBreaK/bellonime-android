import '../../core/constants/app_constants.dart';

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
    final entryId = (json['entryId'] ?? json['episodeId'] ?? '').toString().trim();
    if (src == null || entryId.isEmpty) return null;
    return HistoryItem(
      entryId: entryId,
      entryTitle: (json['entryTitle'] ?? json['episodeTitle'] ?? '').toString(),
      seriesId: (json['seriesId'] ?? json['animeId'] ?? '').toString().trim(),
      seriesTitle: (json['seriesTitle'] ?? json['animeTitle'] ?? '').toString(),
      poster: (json['poster'] ?? '').toString(),
      source: src,
      watchedAt: json['watchedAt'] is num ? (json['watchedAt'] as num).toInt() : 0,
      lastPageIndex: json['lastPageIndex'] is num ? (json['lastPageIndex'] as num).toInt() : null,
      totalPages: json['totalPages'] is num ? (json['totalPages'] as num).toInt() : null,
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
