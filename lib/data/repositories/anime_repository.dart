import 'package:dio/dio.dart';
import '../../core/constants/app_constants.dart';
import '../../core/network/dio_clients.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/stream_selector.dart';
import '../models/anime_models.dart';

class AnimeRepository {
  AnimeRepository(this._clients);

  final ApiClients _clients;
  final Map<MediaSource, ({List<GenreItem> items, DateTime expiresAt})> _genreCache = {};
  final Map<String, ({EpisodeDetail detail, DateTime expiresAt})> _episodeCache = {};
  final Set<String> _episodePrefetching = {};

  Future<List<AnimeItem>> fetchHomeCarousel(MediaSource source) async {
    assert(source.isAnime);
    final json = await _clients.getAnimeJson('/${source.id}/home');
    final data = json?['data'];
    if (data is! Map<String, dynamic>) return const [];

    final section = source == MediaSource.samehadaku ? data['top10'] : data['ongoing'];
    if (section is! Map || section['animeList'] is! List) return const [];

    return (section['animeList'] as List)
        .whereType<Map<String, dynamic>>()
        .map(AnimeItem.fromJson)
        .where((e) => e.animeId.isNotEmpty)
        .toList();
  }

  Future<List<GenreItem>> fetchGenres(MediaSource source) async {
    assert(source.isAnime);
    final cached = _genreCache[source];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.items;
    }

    final json = await _clients.getAnimeJson('/${source.id}/genres');
    final data = json?['data'];
    if (data is! Map || data['genreList'] is! List) return const [];

    final raw = (data['genreList'] as List)
        .whereType<Map<String, dynamic>>()
        .map(GenreItem.fromJson)
        .where((g) => g.genreId.isNotEmpty && g.title.isNotEmpty)
        .toList();
    final sorted = sortGenresByPriority(raw, (g) => g.genreId.isNotEmpty ? g.genreId : g.title);
    _genreCache[source] = (
      items: sorted,
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
    );
    return sorted;
  }

  Future<PaginatedList<AnimeItem>?> fetchPaginated(
    MediaSource source,
    String endpoint, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    assert(source.isAnime);
    final json = await _clients.getAnimeJson(
      '/${source.id}/$endpoint',
      queryParameters: {'page': page},
      cancelToken: cancelToken,
    );
    if (json == null) return null;

    final data = json['data'];
    final list = (data is Map && data['animeList'] is List)
        ? (data['animeList'] as List)
            .whereType<Map<String, dynamic>>()
            .map(AnimeItem.fromJson)
            .where((e) => e.animeId.isNotEmpty || (e.episodeId?.isNotEmpty ?? false))
            .toList()
        : <AnimeItem>[];

    final pagination = json['pagination'];
    final hasNext = pagination is Map && pagination['hasNextPage'] == true;
    return PaginatedList(items: list, hasNext: hasNext);
  }

  Future<List<AnimeItem>> search(
    MediaSource source,
    String query, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    assert(source.isAnime);
    final q = query.trim();
    if (q.isEmpty) return const [];

    final json = await _clients.getAnimeJson(
      '/${source.id}/search',
      queryParameters: {'q': q, 'page': page},
      cancelToken: cancelToken,
    );
    final data = json?['data'];
    if (data is! Map || data['animeList'] is! List) return const [];

    return (data['animeList'] as List)
        .whereType<Map<String, dynamic>>()
        .map(AnimeItem.fromJson)
        .where((e) => e.animeId.isNotEmpty || (e.episodeId?.isNotEmpty ?? false))
        .toList();
  }

  Future<AnimeDetail?> fetchDetail(MediaSource source, String animeId) async {
    assert(source.isAnime);
    final json = await _clients.getAnimeJson(
      '/${source.id}/anime/${Uri.encodeComponent(animeId)}',
    );
    final data = json?['data'];
    if (data is! Map<String, dynamic>) return null;
    return AnimeDetail.fromJson(data);
  }

  Future<EpisodeDetail?> fetchEpisode(MediaSource source, String episodeId) async {
    assert(source.isAnime);
    final cacheKey = '${source.id}::$episodeId';
    final cached = _episodeCache[cacheKey];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.detail;
    }

    final json = await _clients.getAnimeJson(
      '/${source.id}/episode/${Uri.encodeComponent(episodeId)}',
    );
    final data = json?['data'];
    if (data is! Map<String, dynamic>) return null;

    var detail = EpisodeDetail.fromJson(data);

    // Khusus Otakudesu: ambil poster dari halaman detail jika payload episode kosong
    if (source == MediaSource.otakudesu && detail.poster.isEmpty && detail.animeId.isNotEmpty) {
      final anime = await fetchDetail(source, detail.animeId);
      if (anime != null && anime.poster.isNotEmpty) {
        final patchedRelated = detail.relatedEpisodes
            .map(
              (ep) => RelatedEpisode(
                title: ep.title,
                episodeId: ep.episodeId,
                poster: ep.poster.isNotEmpty ? ep.poster : anime.poster,
              ),
            )
            .toList();
        detail = detail.copyWith(poster: anime.poster, relatedEpisodes: patchedRelated);
      }
    }

    if (_episodeCache.length >= 12) {
      _episodeCache.remove(_episodeCache.keys.first);
    }
    _episodeCache[cacheKey] = (
      detail: detail,
      expiresAt: DateTime.now().add(const Duration(minutes: 5)),
    );
    return detail;
  }

  /// Diam-diam preload metadata episode berikutnya agar perpindahan terasa instan.
  Future<void> prefetchEpisode(MediaSource source, String episodeId) async {
    if (episodeId.isEmpty) return;
    final key = '${source.id}::$episodeId';
    final cached = _episodeCache[key];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) return;
    if (!_episodePrefetching.add(key)) return;
    try {
      await fetchEpisode(source, episodeId);
    } catch (_) {
    } finally {
      _episodePrefetching.remove(key);
    }
  }

  Future<String?> fetchServerUrl(MediaSource source, String serverId) async {
    if (serverId.startsWith('direct:')) {
      final normalized = normalizeStreamUrl(serverId.substring('direct:'.length));
      return normalized.isNotEmpty ? normalized : null;
    }
    final json = await _clients.getAnimeJson(
      '/${source.id}/server/${Uri.encodeComponent(serverId)}',
    );
    final data = json?['data'];
    if (data is! Map) return null;
    final normalized = normalizeStreamUrl(data['url']?.toString());
    return normalized.isNotEmpty ? normalized : null;
  }

  Future<AnimeBatchDetail?> fetchBatch(MediaSource source, String batchId) async {
    assert(source.isAnime);
    final json = await _clients.getAnimeJson(
      '/${source.id}/batch/${Uri.encodeComponent(batchId)}',
    );
    final data = json?['data'];
    if (data is! Map<String, dynamic>) return null;
    return AnimeBatchDetail.fromJson(data);
  }
}
