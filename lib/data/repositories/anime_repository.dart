import 'package:dio/dio.dart';
import '../../core/constants/app_constants.dart';
import '../../core/network/dio_clients.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/stream_selector.dart';
import '../models/anime_models.dart';
import '../scrapers/otakudesu_scraper.dart';
import '../scrapers/samehadaku_scraper.dart';

/// Repository Anime 100% mandiri di dalam aplikasi (embedded Samehadaku & Otakudesu scraper + TTL cache).
class AnimeRepository {
  AnimeRepository(ApiClients clients)
      : _samehadaku = SamehadakuScraper(clients),
        _otakudesu = OtakudesuScraper(clients);

  final SamehadakuScraper _samehadaku;
  final OtakudesuScraper _otakudesu;

  final Map<MediaSource, ({List<AnimeItem> items, DateTime expiresAt})>
      _carouselCache = {};
  final Map<MediaSource, ({List<GenreItem> items, DateTime expiresAt})>
      _genreCache = {};
  final Map<String, ({AnimeDetail detail, DateTime expiresAt})> _detailCache =
      {};
  final Map<String, ({EpisodeDetail detail, DateTime expiresAt})>
      _episodeCache = {};
  final Set<String> _episodePrefetching = {};

  Future<List<AnimeItem>> fetchHomeCarousel(MediaSource source) async {
    assert(source.isAnime);
    final cached = _carouselCache[source];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.items;
    }

    final items = source == MediaSource.samehadaku
        ? await _samehadaku.fetchTop10()
        : await _otakudesu.fetchHomeOngoing();
    if (items.isNotEmpty) {
      _carouselCache[source] = (
        items: items,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
      );
    }
    return items;
  }

  Future<List<GenreItem>> fetchGenres(MediaSource source) async {
    assert(source.isAnime);
    final cached = _genreCache[source];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.items;
    }

    final raw = source == MediaSource.samehadaku
        ? await _samehadaku.fetchGenres()
        : await _otakudesu.fetchGenres();
    final sorted = sortGenresByPriority(
      raw,
      (g) => g.genreId.isNotEmpty ? g.genreId : g.title,
    );
    if (sorted.isNotEmpty) {
      _genreCache[source] = (
        items: sorted,
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      );
    }
    return sorted;
  }

  Future<PaginatedList<AnimeItem>?> fetchPaginated(
    MediaSource source,
    String endpoint, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    assert(source.isAnime);
    return source == MediaSource.samehadaku
        ? _samehadaku.fetchPaginated(
            endpoint,
            page: page,
            cancelToken: cancelToken,
          )
        : _otakudesu.fetchPaginated(
            endpoint,
            page: page,
            cancelToken: cancelToken,
          );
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
    return source == MediaSource.samehadaku
        ? _samehadaku.search(q, page: page, cancelToken: cancelToken)
        : _otakudesu.search(q, cancelToken: cancelToken);
  }

  Future<AnimeDetail?> fetchDetail(MediaSource source, String animeId) async {
    assert(source.isAnime);
    final cacheKey = '${source.id}::$animeId';
    final cached = _detailCache[cacheKey];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.detail;
    }

    final detail = source == MediaSource.samehadaku
        ? await _samehadaku.fetchDetail(animeId)
        : await _otakudesu.fetchDetail(animeId);
    if (detail != null) {
      if (_detailCache.length >= 24) {
        _detailCache.remove(_detailCache.keys.first);
      }
      _detailCache[cacheKey] = (
        detail: detail,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
      );
    }
    return detail;
  }

  Future<EpisodeDetail?> fetchEpisode(MediaSource source, String episodeId) async {
    assert(source.isAnime);
    final cacheKey = '${source.id}::$episodeId';
    final cached = _episodeCache[cacheKey];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.detail;
    }

    var detail = source == MediaSource.samehadaku
        ? await _samehadaku.fetchEpisode(episodeId)
        : await _otakudesu.fetchEpisode(episodeId);
    if (detail == null) return null;

    // Khusus Otakudesu: ambil poster dari halaman detail jika payload episode kosong
    if (source == MediaSource.otakudesu &&
        detail.poster.isEmpty &&
        detail.animeId.isNotEmpty) {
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
        detail = detail.copyWith(
          poster: anime.poster,
          relatedEpisodes: patchedRelated,
        );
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
      final normalized =
          normalizeStreamUrl(serverId.substring('direct:'.length));
      return normalized.isNotEmpty ? normalized : null;
    }
    return source == MediaSource.samehadaku
        ? _samehadaku.fetchServerUrl(serverId)
        : _otakudesu.fetchServerUrl(serverId);
  }

  Future<AnimeBatchDetail?> fetchBatch(MediaSource source, String batchId) async {
    assert(source.isAnime);
    return source == MediaSource.samehadaku
        ? _samehadaku.fetchBatch(batchId)
        : _otakudesu.fetchBatch(batchId);
  }
}
