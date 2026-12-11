import '../../core/utils/formatters.dart';

class GenreItem {
  const GenreItem({required this.title, required this.genreId});

  final String title;
  final String genreId;

  factory GenreItem.fromJson(Map<String, dynamic> json) {
    return GenreItem(
      title: (json['title'] ?? json['name'] ?? '').toString().trim(),
      genreId: (json['genreId'] ?? json['slug'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        'genreId': genreId,
      };
}

class AnimeItem {
  const AnimeItem({
    required this.title,
    required this.animeId,
    required this.poster,
    this.episodeId,
    this.episodes,
    this.releasedOn,
    this.score,
    this.status,
    this.type,
    this.rank,
  });

  final String title;
  final String animeId;
  final String poster;
  final String? episodeId;
  final String? episodes;
  final String? releasedOn;
  final String? score;
  final String? status;
  final String? type;
  final int? rank;

  bool get isBatchLink {
    return RegExp(r'(?:^|-)batch(?:-|$)|\[batch\]', caseSensitive: false)
        .hasMatch('$animeId $title');
  }

  bool get isEpisodeLink {
    if (isBatchLink) return false;
    if (episodeId != null && episodeId!.isNotEmpty) return true;
    return RegExp(r'-(?:episode|ova)-', caseSensitive: false).hasMatch(animeId);
  }

  String get targetId => (episodeId != null && episodeId!.isNotEmpty) ? episodeId! : animeId;

  /// Label badge kiri atas poster yang seragam (`BATCH`, `EP 1180`, atau `TV`).
  String? get topLeftBadgeLabel {
    if (isBatchLink) return 'BATCH';
    final ep = cleanEpisodeBadge(episodes);
    if (ep.isNotEmpty) return 'EP $ep';
    final rawType = type?.trim() ?? '';
    if (rawType.isEmpty) return null;
    if (RegExp(r'^eps?\.?\s*\d+', caseSensitive: false).hasMatch(rawType)) {
      return 'EP ${cleanEpisodeBadge(rawType)}';
    }
    return rawType;
  }

  factory AnimeItem.fromJson(Map<String, dynamic> json) {
    final rawScore = json['score'];
    final scoreStr = rawScore is Map ? rawScore['value']?.toString() : rawScore?.toString();
    final rawEp = json['episodes'] ?? json['lastch'] ?? json['episode'];
    return AnimeItem(
      title: (json['title'] ?? json['judul'] ?? json['anime_name'] ?? 'Untitled').toString().trim(),
      animeId: (json['animeId'] ?? json['id'] ?? '').toString().trim(),
      episodeId: json['episodeId']?.toString().trim(),
      poster: sanitizePosterUrl(
        (json['poster'] ?? json['cover'] ?? json['thumb'] ?? '').toString(),
      ),
      episodes: rawEp?.toString().trim(),
      releasedOn: (json['releasedOn'] ?? json['releaseDate'] ?? json['latestReleaseDate'])
          ?.toString()
          .trim(),
      score: scoreStr?.trim(),
      status: json['status']?.toString().trim(),
      type: json['type']?.toString().trim(),
      rank: json['rank'] is num ? (json['rank'] as num).toInt() : int.tryParse('${json['rank']}'),
    );
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        'animeId': animeId,
        'poster': poster,
        if (episodeId != null && episodeId!.isNotEmpty) 'episodeId': episodeId,
        if (episodes != null && episodes!.isNotEmpty) 'episodes': episodes,
        if (releasedOn != null && releasedOn!.isNotEmpty) 'releasedOn': releasedOn,
        if (score != null && score!.isNotEmpty) 'score': score,
        if (status != null && status!.isNotEmpty) 'status': status,
        if (type != null && type!.isNotEmpty) 'type': type,
        if (rank != null) 'rank': rank,
      };
}

class EpisodeSummary {
  const EpisodeSummary({
    required this.title,
    required this.episodeId,
  });

  final String title;
  final String episodeId;

  factory EpisodeSummary.fromJson(Map<String, dynamic> json) {
    return EpisodeSummary(
      title: (json['title'] ?? '').toString().trim(),
      episodeId: (json['episodeId'] ?? '').toString().trim(),
    );
  }
}

class BatchRef {
  const BatchRef({required this.batchId, this.title});

  final String batchId;
  final String? title;

  factory BatchRef.fromJson(Map<String, dynamic> json) {
    return BatchRef(
      batchId: (json['batchId'] ?? '').toString().trim(),
      title: json['title']?.toString().trim(),
    );
  }
}

class AnimeDetail {
  const AnimeDetail({
    required this.title,
    required this.poster,
    this.japanese,
    this.english,
    this.status,
    this.type,
    this.episodes,
    this.score,
    this.studios,
    this.aired,
    this.synopsisParagraphs = const [],
    this.genreList = const [],
    this.episodeList = const [],
    this.batchId,
  });

  final String title;
  final String poster;
  final String? japanese;
  final String? english;
  final String? status;
  final String? type;
  final String? episodes;
  final String? score;
  final String? studios;
  final String? aired;
  final List<String> synopsisParagraphs;
  final List<GenreItem> genreList;
  final List<EpisodeSummary> episodeList;
  final String? batchId;

  String get displayTitle {
    if (title.trim().isNotEmpty) return title.trim();
    if (english != null && english!.trim().isNotEmpty) return english!.trim();
    if (japanese != null && japanese!.trim().isNotEmpty) return japanese!.trim();
    return 'Untitled';
  }

  String get subtitle {
    final seen = <String>{displayTitle.toLowerCase()};
    final parts = <String>[];
    for (final c in [english, japanese]) {
      final t = c?.trim() ?? '';
      if (t.isNotEmpty && seen.add(t.toLowerCase())) {
        parts.add(t);
      }
    }
    return parts.join(' · ');
  }

  EpisodeSummary? get firstEpisode {
    if (episodeList.isEmpty) return null;
    var minEp = episodeList.last;
    var minNum = parseEpisodeNumber(minEp.title);
    for (final ep in episodeList) {
      final num = parseEpisodeNumber(ep.title);
      if (num != null && (minNum == null || num < minNum)) {
        minNum = num;
        minEp = ep;
      }
    }
    return minEp;
  }

  EpisodeSummary? get latestEpisode {
    if (episodeList.isEmpty) return null;
    var maxEp = episodeList.first;
    var maxNum = parseEpisodeNumber(maxEp.title);
    for (final ep in episodeList) {
      final num = parseEpisodeNumber(ep.title);
      if (num != null && (maxNum == null || num > maxNum)) {
        maxNum = num;
        maxEp = ep;
      }
    }
    return maxEp;
  }

  factory AnimeDetail.fromJson(Map<String, dynamic> json) {
    final rawScore = json['score'];
    final scoreStr = rawScore is Map ? rawScore['value']?.toString() : rawScore?.toString();

    final synRaw = json['synopsis'];
    final paragraphs = <String>[];
    if (synRaw is String) {
      final cleaned = stripSynopsisPrefix(synRaw);
      if (cleaned.isNotEmpty) paragraphs.add(cleaned);
    } else if (synRaw is Map && synRaw['paragraphs'] is List) {
      for (final p in synRaw['paragraphs'] as List) {
        final cleaned = stripSynopsisPrefix(p.toString());
        if (cleaned.isNotEmpty) paragraphs.add(cleaned);
      }
    }

    final genres = (json['genreList'] is List)
        ? (json['genreList'] as List)
            .whereType<Map<String, dynamic>>()
            .map(GenreItem.fromJson)
            .where((g) => g.title.isNotEmpty)
            .toList()
        : <GenreItem>[];

    final eps = (json['episodeList'] is List)
        ? (json['episodeList'] as List)
            .whereType<Map<String, dynamic>>()
            .map(EpisodeSummary.fromJson)
            .where((e) => e.episodeId.isNotEmpty)
            .toList()
        : <EpisodeSummary>[];

    String? batchId;
    if (json['batch'] is Map<String, dynamic>) {
      final b = (json['batch'] as Map<String, dynamic>)['batchId']?.toString().trim();
      if (b != null && b.isNotEmpty) batchId = b;
    }
    if (batchId == null && json['batchList'] is List && (json['batchList'] as List).isNotEmpty) {
      final first = (json['batchList'] as List).first;
      if (first is Map<String, dynamic>) {
        final b = first['batchId']?.toString().trim();
        if (b != null && b.isNotEmpty) batchId = b;
      }
    }

    return AnimeDetail(
      title: (json['title'] ?? '').toString().trim(),
      japanese: json['japanese']?.toString().trim(),
      english: json['english']?.toString().trim(),
      poster: sanitizePosterUrl(json['poster']?.toString()),
      status: json['status']?.toString().trim(),
      type: json['type']?.toString().trim(),
      episodes: json['episodes']?.toString().trim(),
      score: scoreStr?.trim(),
      studios: json['studios']?.toString().trim(),
      aired: json['aired']?.toString().trim(),
      synopsisParagraphs: paragraphs,
      genreList: genres,
      episodeList: eps,
      batchId: batchId,
    );
  }
}

class ServerItem {
  const ServerItem({required this.title, required this.serverId});

  final String title;
  final String serverId;

  factory ServerItem.fromJson(Map<String, dynamic> json) {
    return ServerItem(
      title: (json['title'] ?? '').toString().trim(),
      serverId: (json['serverId'] ?? '').toString().trim(),
    );
  }
}

class QualityServer {
  const QualityServer({required this.title, required this.serverList});

  final String title;
  final List<ServerItem> serverList;

  factory QualityServer.fromJson(Map<String, dynamic> json) {
    final list = (json['serverList'] is List)
        ? (json['serverList'] as List)
            .whereType<Map<String, dynamic>>()
            .map(ServerItem.fromJson)
            .where((s) => s.serverId.isNotEmpty)
            .toList()
        : <ServerItem>[];
    return QualityServer(
      title: (json['title'] ?? 'Auto').toString().trim(),
      serverList: list,
    );
  }
}

class DownloadLink {
  const DownloadLink({required this.title, required this.url});

  final String title;
  final String url;

  factory DownloadLink.fromJson(Map<String, dynamic> json) {
    return DownloadLink(
      title: (json['title'] ?? '').toString().trim(),
      url: (json['url'] ?? '').toString().trim(),
    );
  }
}

class DownloadQuality {
  const DownloadQuality({required this.title, required this.urls, this.size});

  final String title;
  final String? size;
  final List<DownloadLink> urls;

  factory DownloadQuality.fromJson(Map<String, dynamic> json) {
    final links = (json['urls'] is List)
        ? (json['urls'] as List)
            .whereType<Map<String, dynamic>>()
            .map(DownloadLink.fromJson)
            .where((l) => l.url.isNotEmpty)
            .toList()
        : <DownloadLink>[];
    return DownloadQuality(
      title: (json['title'] ?? '').toString().trim(),
      size: json['size']?.toString().trim(),
      urls: links,
    );
  }
}

class DownloadFormat {
  const DownloadFormat({required this.title, required this.qualities});

  final String title;
  final List<DownloadQuality> qualities;

  factory DownloadFormat.fromJson(Map<String, dynamic> json) {
    final quals = (json['qualities'] is List)
        ? (json['qualities'] as List)
            .whereType<Map<String, dynamic>>()
            .map(DownloadQuality.fromJson)
            .where((q) => q.urls.isNotEmpty)
            .toList()
        : <DownloadQuality>[];
    return DownloadFormat(
      title: (json['title'] ?? 'Download').toString().trim(),
      qualities: quals,
    );
  }
}

class DownloadData {
  const DownloadData({this.formats = const [], this.qualities = const []});

  final List<DownloadFormat> formats;
  final List<DownloadQuality> qualities;

  bool get isEmpty => formats.isEmpty && qualities.isEmpty;
  bool get isNotEmpty => !isEmpty;

  factory DownloadData.fromJson(Map<String, dynamic> json) {
    final fmts = (json['formats'] is List)
        ? (json['formats'] as List)
            .whereType<Map<String, dynamic>>()
            .map(DownloadFormat.fromJson)
            .where((f) => f.qualities.isNotEmpty)
            .toList()
        : <DownloadFormat>[];
    final quals = (json['qualities'] is List)
        ? (json['qualities'] as List)
            .whereType<Map<String, dynamic>>()
            .map(DownloadQuality.fromJson)
            .where((q) => q.urls.isNotEmpty)
            .toList()
        : <DownloadQuality>[];
    return DownloadData(formats: fmts, qualities: quals);
  }
}

class RelatedEpisode {
  const RelatedEpisode({
    required this.title,
    required this.episodeId,
    required this.poster,
  });

  final String title;
  final String episodeId;
  final String poster;

  factory RelatedEpisode.fromJson(Map<String, dynamic> json, {String fallbackPoster = ''}) {
    final rawTitle = (json['title'] ?? '').toString().trim();
    final formattedTitle = RegExp(r'^\d+(?:\.\d+)?$').hasMatch(rawTitle)
        ? 'Episode $rawTitle'
        : rawTitle;
    return RelatedEpisode(
      title: formattedTitle,
      episodeId: (json['episodeId'] ?? '').toString().trim(),
      poster: sanitizePosterUrl((json['poster'] ?? fallbackPoster).toString()),
    );
  }
}

class EpisodeDetail {
  const EpisodeDetail({
    required this.title,
    required this.animeId,
    required this.defaultStreamingUrl,
    this.japanese,
    this.poster = '',
    this.synopsis = '',
    this.qualities = const [],
    this.downloadData,
    this.prevEpisodeId,
    this.nextEpisodeId,
    this.relatedEpisodes = const [],
  });

  final String title;
  final String animeId;
  final String defaultStreamingUrl;
  final String? japanese;
  final String poster;
  final String synopsis;
  final List<QualityServer> qualities;
  final DownloadData? downloadData;
  final String? prevEpisodeId;
  final String? nextEpisodeId;
  final List<RelatedEpisode> relatedEpisodes;

  String get seriesTitle {
    final stripped = title
        .replaceFirst(RegExp(r'\s*(?:episode|ep\.?)\s*\d+.*$', caseSensitive: false), '')
        .replaceFirst(RegExp(r'\s*subtitle\s*indonesia.*$', caseSensitive: false), '')
        .replaceFirst(RegExp(r'\s*sub\s*indo.*$', caseSensitive: false), '')
        .trim();
    if (stripped.isNotEmpty) return stripped;
    if (japanese != null && japanese!.trim().isNotEmpty) return japanese!.trim();
    return 'Kembali ke seri';
  }

  EpisodeDetail copyWith({
    String? poster,
    List<RelatedEpisode>? relatedEpisodes,
  }) {
    return EpisodeDetail(
      title: title,
      animeId: animeId,
      defaultStreamingUrl: defaultStreamingUrl,
      japanese: japanese,
      poster: poster ?? this.poster,
      synopsis: synopsis,
      qualities: qualities,
      downloadData: downloadData,
      prevEpisodeId: prevEpisodeId,
      nextEpisodeId: nextEpisodeId,
      relatedEpisodes: relatedEpisodes ?? this.relatedEpisodes,
    );
  }

  factory EpisodeDetail.fromJson(Map<String, dynamic> json) {
    final poster = sanitizePosterUrl(json['poster']?.toString());
    final serverRaw = json['server'];
    final qualities = (serverRaw is Map && serverRaw['qualities'] is List)
        ? (serverRaw['qualities'] as List)
            .whereType<Map<String, dynamic>>()
            .map(QualityServer.fromJson)
            .where((q) => q.serverList.isNotEmpty)
            .toList()
        : <QualityServer>[];

    final synRaw = json['synopsis'];
    var synopsis = '';
    if (synRaw is String) {
      synopsis = stripSynopsisPrefix(synRaw);
    } else if (synRaw is Map && synRaw['paragraphs'] is List) {
      synopsis = (synRaw['paragraphs'] as List)
          .map((p) => stripSynopsisPrefix(p.toString()))
          .where((p) => p.isNotEmpty)
          .join('\n\n');
    }

    var related = <RelatedEpisode>[];
    if (json['recommendedEpisodeList'] is List &&
        (json['recommendedEpisodeList'] as List).isNotEmpty) {
      related = (json['recommendedEpisodeList'] as List)
          .whereType<Map<String, dynamic>>()
          .map((e) => RelatedEpisode.fromJson(e, fallbackPoster: poster))
          .where((e) => e.episodeId.isNotEmpty)
          .toList();
    } else if (json['info'] is Map && (json['info'] as Map)['episodeList'] is List) {
      related = ((json['info'] as Map)['episodeList'] as List)
          .whereType<Map<String, dynamic>>()
          .map((e) => RelatedEpisode.fromJson(e, fallbackPoster: poster))
          .where((e) => e.episodeId.isNotEmpty)
          .toList();
    }

    final rawStream = (json['defaultStreamingUrl'] ?? '').toString().trim();
    final safeStream = rawStream.toLowerCase() == 'no iframe found' ? '' : rawStream;

    final prevRaw = json['prevEpisode'];
    final nextRaw = json['nextEpisode'];

    return EpisodeDetail(
      title: (json['title'] ?? '').toString().trim(),
      animeId: (json['animeId'] ?? '').toString().trim(),
      japanese: json['japanese']?.toString().trim(),
      poster: poster,
      defaultStreamingUrl: safeStream,
      synopsis: synopsis,
      qualities: qualities,
      downloadData: json['downloadUrl'] is Map<String, dynamic>
          ? DownloadData.fromJson(json['downloadUrl'] as Map<String, dynamic>)
          : null,
      prevEpisodeId: prevRaw is Map ? prevRaw['episodeId']?.toString().trim() : null,
      nextEpisodeId: nextRaw is Map ? nextRaw['episodeId']?.toString().trim() : null,
      relatedEpisodes: related,
    );
  }
}

class AnimeBatchDetail {
  const AnimeBatchDetail({
    required this.title,
    required this.poster,
    this.animeId,
    this.status,
    this.type,
    this.episodes,
    this.aired,
    this.studios,
    this.score,
    this.downloadData,
  });

  final String title;
  final String poster;
  final String? animeId;
  final String? status;
  final String? type;
  final String? episodes;
  final String? aired;
  final String? studios;
  final String? score;
  final DownloadData? downloadData;

  factory AnimeBatchDetail.fromJson(Map<String, dynamic> json) {
    final rawScore = json['score'];
    return AnimeBatchDetail(
      title: (json['title'] ?? 'Batch Download').toString().trim(),
      poster: sanitizePosterUrl(json['poster']?.toString()),
      animeId: json['animeId']?.toString().trim(),
      status: json['status']?.toString().trim(),
      type: json['type']?.toString().trim(),
      episodes: json['episodes']?.toString().trim(),
      aired: json['aired']?.toString().trim(),
      studios: json['studios']?.toString().trim(),
      score: rawScore is Map ? rawScore['value']?.toString() : rawScore?.toString(),
      downloadData: json['downloadUrl'] is Map<String, dynamic>
          ? DownloadData.fromJson(json['downloadUrl'] as Map<String, dynamic>)
          : null,
    );
  }
}

class PaginatedList<T> {
  const PaginatedList({required this.items, required this.hasNext});

  final List<T> items;
  final bool hasNext;
}
