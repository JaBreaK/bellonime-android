import 'package:dio/dio.dart';
import '../../core/constants/app_constants.dart';
import '../../core/network/dio_clients.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/stream_selector.dart';
import '../models/anime_models.dart';
import '../scrapers/otakudesu_scraper.dart';
import '../scrapers/samehadaku_scraper.dart';
import '../scrapers/sokuja_scraper.dart';
import 'library_repository.dart';

typedef AnimeHomeBundle = ({
  List<AnimeItem> carousel,
  PaginatedList<AnimeItem> defaultFeed,
});

/// Daftar genre bawaan Samehadaku agar pil genre tampil instan 0ms tanpa menunggu scrape 150 KB.
final List<GenreItem> defaultSamehadakuGenres = sortGenresByPriority(
  const [
    GenreItem(title: 'Action', genreId: 'action'),
    GenreItem(title: 'Adventure', genreId: 'adventure'),
    GenreItem(title: 'Comedy', genreId: 'comedy'),
    GenreItem(title: 'Demons', genreId: 'demons'),
    GenreItem(title: 'Drama', genreId: 'drama'),
    GenreItem(title: 'Ecchi', genreId: 'ecchi'),
    GenreItem(title: 'Fantasy', genreId: 'fantasy'),
    GenreItem(title: 'Game', genreId: 'game'),
    GenreItem(title: 'Gore', genreId: 'gore'),
    GenreItem(title: 'Harem', genreId: 'harem'),
    GenreItem(title: 'Historical', genreId: 'historical'),
    GenreItem(title: 'Horror', genreId: 'horror'),
    GenreItem(title: 'Isekai', genreId: 'isekai'),
    GenreItem(title: 'Josei', genreId: 'josei'),
    GenreItem(title: 'Magic', genreId: 'magic'),
    GenreItem(title: 'Martial Arts', genreId: 'martial-arts'),
    GenreItem(title: 'Mecha', genreId: 'mecha'),
    GenreItem(title: 'Military', genreId: 'military'),
    GenreItem(title: 'Music', genreId: 'music'),
    GenreItem(title: 'Mystery', genreId: 'mystery'),
    GenreItem(title: 'Parody', genreId: 'parody'),
    GenreItem(title: 'Psychological', genreId: 'psychological'),
    GenreItem(title: 'Reincarnation', genreId: 'reincarnation'),
    GenreItem(title: 'Romance', genreId: 'romance'),
    GenreItem(title: 'Samurai', genreId: 'samurai'),
    GenreItem(title: 'School', genreId: 'school'),
    GenreItem(title: 'Sci-Fi', genreId: 'sci-fi'),
    GenreItem(title: 'Seinen', genreId: 'seinen'),
    GenreItem(title: 'Shoujo', genreId: 'shoujo'),
    GenreItem(title: 'Shounen', genreId: 'shounen'),
    GenreItem(title: 'Slice of Life', genreId: 'slice-of-life'),
    GenreItem(title: 'Space', genreId: 'space'),
    GenreItem(title: 'Sports', genreId: 'sports'),
    GenreItem(title: 'Super Power', genreId: 'super-power'),
    GenreItem(title: 'Supernatural', genreId: 'supernatural'),
    GenreItem(title: 'Suspense', genreId: 'suspense'),
    GenreItem(title: 'Thriller', genreId: 'thriller'),
    GenreItem(title: 'Time Travel', genreId: 'time-travel'),
    GenreItem(title: 'Vampire', genreId: 'vampire'),
  ],
  (g) => g.genreId,
);

/// Daftar 36 genre resmi Otakudesu untuk tampilan instan 0ms.
final List<GenreItem> defaultOtakudesuGenres = sortGenresByPriority(
  const [
    GenreItem(title: 'Action', genreId: 'action'),
    GenreItem(title: 'Adventure', genreId: 'adventure'),
    GenreItem(title: 'Comedy', genreId: 'comedy'),
    GenreItem(title: 'Demons', genreId: 'demons'),
    GenreItem(title: 'Drama', genreId: 'drama'),
    GenreItem(title: 'Ecchi', genreId: 'ecchi'),
    GenreItem(title: 'Fantasy', genreId: 'fantasy'),
    GenreItem(title: 'Game', genreId: 'game'),
    GenreItem(title: 'Harem', genreId: 'harem'),
    GenreItem(title: 'Historical', genreId: 'historical'),
    GenreItem(title: 'Horror', genreId: 'horror'),
    GenreItem(title: 'Josei', genreId: 'josei'),
    GenreItem(title: 'Magic', genreId: 'magic'),
    GenreItem(title: 'Martial Arts', genreId: 'martial-arts'),
    GenreItem(title: 'Mecha', genreId: 'mecha'),
    GenreItem(title: 'Military', genreId: 'military'),
    GenreItem(title: 'Music', genreId: 'music'),
    GenreItem(title: 'Mystery', genreId: 'mystery'),
    GenreItem(title: 'Parody', genreId: 'parody'),
    GenreItem(title: 'Police', genreId: 'police'),
    GenreItem(title: 'Psychological', genreId: 'psychological'),
    GenreItem(title: 'Romance', genreId: 'romance'),
    GenreItem(title: 'Samurai', genreId: 'samurai'),
    GenreItem(title: 'School', genreId: 'school'),
    GenreItem(title: 'Sci-Fi', genreId: 'sci-fi'),
    GenreItem(title: 'Seinen', genreId: 'seinen'),
    GenreItem(title: 'Shoujo', genreId: 'shoujo'),
    GenreItem(title: 'Shoujo Ai', genreId: 'shoujo-ai'),
    GenreItem(title: 'Shounen', genreId: 'shounen'),
    GenreItem(title: 'Slice of Life', genreId: 'slice-of-life'),
    GenreItem(title: 'Space', genreId: 'space'),
    GenreItem(title: 'Sports', genreId: 'sports'),
    GenreItem(title: 'Super Power', genreId: 'super-power'),
    GenreItem(title: 'Supernatural', genreId: 'supernatural'),
    GenreItem(title: 'Thriller', genreId: 'thriller'),
    GenreItem(title: 'Vampire', genreId: 'vampire'),
  ],
  (g) => g.genreId,
);

/// Repository Anime 100% mandiri di dalam aplikasi (embedded Samehadaku, Otakudesu & Sokuja scraper + multi-tier TTL cache).
class AnimeRepository {
  AnimeRepository(ApiClients clients, {LibraryRepository? libraryRepo})
      : _samehadaku = SamehadakuScraper(clients),
        _otakudesu = OtakudesuScraper(clients),
        _sokuja = SokujaScraper(clients),
        _libraryRepo = libraryRepo;

  final SamehadakuScraper _samehadaku;
  final OtakudesuScraper _otakudesu;
  final SokujaScraper _sokuja;
  final LibraryRepository? _libraryRepo;

  final Map<MediaSource, ({List<AnimeItem> items, DateTime expiresAt})>
      _carouselCache = {};
  final Map<MediaSource, ({List<GenreItem> items, DateTime expiresAt})>
      _genreCache = {};
  final Map<String, ({PaginatedList<AnimeItem> page, DateTime expiresAt})>
      _paginatedCache = {};
  final Map<String, ({AnimeDetail detail, DateTime expiresAt})> _detailCache =
      {};
  final Map<String, ({EpisodeDetail detail, DateTime expiresAt})>
      _episodeCache = {};
  final Map<String, ({String url, DateTime expiresAt})> _serverUrlCache = {};
  final Set<String> _episodePrefetching = {};

  static List<GenreItem> fallbackGenresFor(MediaSource source) => switch (source) {
        MediaSource.samehadaku => defaultSamehadakuGenres,
        MediaSource.otakudesu => defaultOtakudesuGenres,
        MediaSource.sokuja => defaultSamehadakuGenres,
        MediaSource.belloreaper => defaultSamehadakuGenres,
      };

  /// Kembalikan daftar genre secara sinkron (RAM -> disk cache -> bawaan) agar UI tampil instan 0ms.
  List<GenreItem> getInstantGenres(MediaSource source) {
    assert(source.isAnime);
    final mem = _genreCache[source];
    if (mem != null && mem.items.isNotEmpty) return mem.items;
    final disk = _libraryRepo?.loadCachedAnimeGenres(source);
    if (disk != null && disk.items.isNotEmpty) return disk.items;
    return fallbackGenresFor(source);
  }

  /// Ambil Carousel + Feed tab utama dalam **1 request `GET /`** saja (hemat 50-66% traffic awal).
  /// Sekaligus mempopulasi cache halaman 1 tab default (dan tab Tamat untuk Otakudesu).
  Future<AnimeHomeBundle?> fetchHomeBundle(
    MediaSource source, {
    bool forceRefresh = false,
  }) async {
    assert(source.isAnime);
    final now = DateTime.now();

    if (source == MediaSource.samehadaku) {
      if (!forceRefresh) {
        final car = _carouselCache[source];
        final rec = _paginatedCache['${source.id}::recent::1'];
        if (car != null &&
            car.expiresAt.isAfter(now) &&
            rec != null &&
            rec.expiresAt.isAfter(now)) {
          return (carousel: car.items, defaultFeed: rec.page);
        }
      }

      final bundle = await _samehadaku.fetchHomeBundle(
        forceRefresh: forceRefresh,
      );
      if (bundle == null) return null;

      if (bundle.top10.isNotEmpty) {
        _carouselCache[source] = (
          items: bundle.top10,
          expiresAt: now.add(const Duration(minutes: 5)),
        );
      }
      if (bundle.recent.items.isNotEmpty) {
        _storePaginatedCache(
          '${source.id}::recent::1',
          bundle.recent,
          const Duration(minutes: 3),
        );
      }
      return (carousel: bundle.top10, defaultFeed: bundle.recent);
    } else if (source == MediaSource.sokuja) {
      if (!forceRefresh) {
        final car = _carouselCache[source];
        final lat = _paginatedCache['${source.id}::latest::1'];
        if (car != null &&
            car.expiresAt.isAfter(now) &&
            lat != null &&
            lat.expiresAt.isAfter(now)) {
          return (carousel: car.items, defaultFeed: lat.page);
        }
      }

      final bundle = await _sokuja.fetchHomeBundle(
        forceRefresh: forceRefresh,
      );
      if (bundle == null) return null;

      if (bundle.popular.isNotEmpty) {
        _carouselCache[source] = (
          items: bundle.popular,
          expiresAt: now.add(const Duration(minutes: 5)),
        );
      }
      if (bundle.latest.items.isNotEmpty) {
        _storePaginatedCache(
          '${source.id}::latest::1',
          bundle.latest,
          const Duration(minutes: 3),
        );
      }
      if (bundle.ongoing.items.isNotEmpty) {
        _storePaginatedCache(
          '${source.id}::ongoing::1',
          bundle.ongoing,
          const Duration(minutes: 3),
        );
      }
      if (bundle.completed.items.isNotEmpty) {
        _storePaginatedCache(
          '${source.id}::completed::1',
          bundle.completed,
          const Duration(minutes: 3),
        );
      }
      return (carousel: bundle.popular, defaultFeed: bundle.latest);
    } else {
      if (!forceRefresh) {
        final car = _carouselCache[source];
        final ong = _paginatedCache['${source.id}::ongoing::1'];
        if (car != null &&
            car.expiresAt.isAfter(now) &&
            ong != null &&
            ong.expiresAt.isAfter(now)) {
          return (carousel: car.items, defaultFeed: ong.page);
        }
      }

      final bundle = await _otakudesu.fetchHomeBundle(
        forceRefresh: forceRefresh,
      );
      if (bundle == null) return null;

      final ongoingPage = PaginatedList(
        items: bundle.ongoing,
        hasNext: bundle.ongoing.isNotEmpty,
      );
      if (bundle.ongoing.isNotEmpty) {
        _carouselCache[source] = (
          items: bundle.ongoing,
          expiresAt: now.add(const Duration(minutes: 5)),
        );
        _storePaginatedCache(
          '${source.id}::ongoing::1',
          ongoingPage,
          const Duration(minutes: 3),
        );
      }
      if (bundle.completed.isNotEmpty) {
        _storePaginatedCache(
          '${source.id}::completed::1',
          PaginatedList(items: bundle.completed, hasNext: true),
          const Duration(minutes: 3),
        );
      }
      return (carousel: bundle.ongoing, defaultFeed: ongoingPage);
    }
  }

  Future<List<AnimeItem>> fetchHomeCarousel(
    MediaSource source, {
    bool forceRefresh = false,
  }) async {
    assert(source.isAnime);
    if (!forceRefresh) {
      final cached = _carouselCache[source];
      if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
        return cached.items;
      }
    }

    final items = switch (source) {
      MediaSource.samehadaku =>
        await _samehadaku.fetchTop10(forceRefresh: forceRefresh),
      MediaSource.sokuja =>
        await _sokuja.fetchPopularCarousel(forceRefresh: forceRefresh),
      _ => await _otakudesu.fetchHomeOngoing(forceRefresh: forceRefresh),
    };
    if (items.isNotEmpty) {
      _carouselCache[source] = (
        items: items,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
      );
    }
    return items;
  }

  Future<List<GenreItem>> fetchGenres(
    MediaSource source, {
    bool forceRefresh = false,
  }) async {
    assert(source.isAnime);
    if (!forceRefresh) {
      final cached = _genreCache[source];
      if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
        return cached.items;
      }
      final disk = _libraryRepo?.loadCachedAnimeGenres(source);
      if (disk != null && disk.isFresh) {
        _genreCache[source] = (
          items: disk.items,
          expiresAt: DateTime.now().add(const Duration(hours: 6)),
        );
        return disk.items;
      }
    }

    final raw = switch (source) {
      MediaSource.samehadaku =>
        await _samehadaku.fetchGenres(forceRefresh: forceRefresh),
      MediaSource.sokuja =>
        await _sokuja.fetchGenres(forceRefresh: forceRefresh),
      _ => await _otakudesu.fetchGenres(forceRefresh: forceRefresh),
    };
    final sorted = sortGenresByPriority(
      raw,
      (g) => g.genreId.isNotEmpty ? g.genreId : g.title,
    );
    if (sorted.isNotEmpty) {
      _genreCache[source] = (
        items: sorted,
        expiresAt: DateTime.now().add(const Duration(hours: 6)),
      );
      await _libraryRepo?.saveCachedAnimeGenres(source, sorted);
      return sorted;
    }
    return getInstantGenres(source);
  }

  void _storePaginatedCache(
    String key,
    PaginatedList<AnimeItem> page,
    Duration ttl,
  ) {
    if (_paginatedCache.length >= 24) {
      _paginatedCache.remove(_paginatedCache.keys.first);
    }
    _paginatedCache[key] = (
      page: page,
      expiresAt: DateTime.now().add(ttl),
    );
  }

  /// Ambil halaman dari cache RAM secara sinkron (0ms) jika masih segar (mis. tab Tamat Otakudesu).
  PaginatedList<AnimeItem>? peekPaginated(
    MediaSource source,
    String endpoint, {
    int page = 1,
  }) {
    final safePage = page < 1 ? 1 : page;
    final cached = _paginatedCache['${source.id}::$endpoint::$safePage'];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.page;
    }
    return null;
  }

  Future<PaginatedList<AnimeItem>?> fetchPaginated(
    MediaSource source,
    String endpoint, {
    int page = 1,
    CancelToken? cancelToken,
    bool forceRefresh = false,
  }) async {
    assert(source.isAnime);
    final safePage = page < 1 ? 1 : page;
    final cacheKey = '${source.id}::$endpoint::$safePage';

    if (!forceRefresh) {
      final cached = _paginatedCache[cacheKey];
      if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
        return cached.page;
      }
    }

    final res = switch (source) {
      MediaSource.samehadaku => await _samehadaku.fetchPaginated(
          endpoint,
          page: safePage,
          cancelToken: cancelToken,
          forceRefresh: forceRefresh,
        ),
      MediaSource.sokuja => await _sokuja.fetchPaginated(
          endpoint,
          page: safePage,
          cancelToken: cancelToken,
          forceRefresh: forceRefresh,
        ),
      _ => await _otakudesu.fetchPaginated(
          endpoint,
          page: safePage,
          cancelToken: cancelToken,
          forceRefresh: forceRefresh,
        ),
    };
    if (res != null && res.items.isNotEmpty) {
      _storePaginatedCache(cacheKey, res, const Duration(minutes: 3));
    }
    return res;
  }

  /// Hasil pencarian anime. Null berarti gagal ambil data dari sumber
  /// (jaringan/server), list kosong berarti pencarian berhasil tapi tidak
  /// ada hasil yang cocok.
  Future<List<AnimeItem>?> search(
    MediaSource source,
    String query, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    assert(source.isAnime);
    final q = query.trim();
    if (q.isEmpty) return const [];
    return switch (source) {
      MediaSource.samehadaku =>
        _samehadaku.search(q, page: page, cancelToken: cancelToken),
      MediaSource.sokuja => _sokuja.search(q, cancelToken: cancelToken),
      _ => _otakudesu.search(q, cancelToken: cancelToken),
    };
  }

  Future<AnimeDetail?> fetchDetail(
    MediaSource source,
    String animeId, {
    bool allowWebViewFallback = true,
  }) async {
    assert(source.isAnime);
    final cacheKey = '${source.id}::$animeId';
    final cached = _detailCache[cacheKey];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.detail;
    }

    final detail = switch (source) {
      MediaSource.samehadaku => await _samehadaku.fetchDetail(
          animeId,
          allowWebViewFallback: allowWebViewFallback,
        ),
      MediaSource.sokuja => await _sokuja.fetchDetail(
          animeId,
          allowWebViewFallback: allowWebViewFallback,
        ),
      _ => await _otakudesu.fetchDetail(
          animeId,
          allowWebViewFallback: allowWebViewFallback,
        ),
    };
    // Detail kosong/parsial (tanpa judul atau daftar episode) tidak di-cache
    // agar percobaan berikutnya benar-benar mengambil ulang.
    if (detail != null &&
        detail.title.trim().isNotEmpty &&
        detail.episodeList.isNotEmpty) {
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

    var detail = switch (source) {
      MediaSource.samehadaku => await _samehadaku.fetchEpisode(episodeId),
      MediaSource.sokuja => await _sokuja.fetchEpisode(episodeId),
      _ => await _otakudesu.fetchEpisode(episodeId),
    };
    if (detail == null) return null;

    // Jika poster Otakudesu kosong, ambil secara sinkron 0ms dari cache detail di RAM saja
    // (TIDAK pernah memblokir pemutar video dengan scrape halaman detail kedua).
    if (source == MediaSource.otakudesu &&
        detail.poster.isEmpty &&
        detail.animeId.isNotEmpty) {
      final cachedAnime = _detailCache['${source.id}::${detail.animeId}'];
      final cachedPoster = cachedAnime?.detail.poster ?? '';
      if (cachedPoster.isNotEmpty) {
        final patchedRelated = detail.relatedEpisodes
            .map(
              (ep) => RelatedEpisode(
                title: ep.title,
                episodeId: ep.episodeId,
                poster: ep.poster.isNotEmpty ? ep.poster : cachedPoster,
              ),
            )
            .toList();
        detail = detail.copyWith(
          poster: cachedPoster,
          relatedEpisodes: patchedRelated,
        );
      }
    }

    // Episode tanpa jalur streaming sama sekali dianggap parsial: jangan cache.
    if (detail.title.trim().isNotEmpty &&
        (detail.qualities.isNotEmpty ||
            detail.defaultStreamingUrl.trim().isNotEmpty)) {
      if (_episodeCache.length >= 12) {
        _episodeCache.remove(_episodeCache.keys.first);
      }
      _episodeCache[cacheKey] = (
        detail: detail,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
      );
    }
    return detail;
  }

  /// Diam-diam preload metadata + URL server prioritas episode berikutnya agar tombol Next instan.
  Future<void> prefetchEpisode(
    MediaSource source,
    String episodeId, {
    String preferredQuality = '1080p',
  }) async {
    if (episodeId.isEmpty) return;
    final key = '${source.id}::$episodeId';
    if (!_episodePrefetching.add(key)) return;
    try {
      final detail = await fetchEpisode(source, episodeId);
      if (detail == null) return;
      final options = buildQualityOptions(detail);
      final target = pickInitialQuality(options, preferredQuality);
      if (target != null && target.candidates.isNotEmpty) {
        final firstId = target.candidates.first.serverId;
        if (!firstId.startsWith('direct:')) {
          await fetchServerUrl(source, firstId);
        }
      }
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

    final cacheKey = '${source.id}::$serverId';
    final cached = _serverUrlCache[cacheKey];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.url;
    }

    final resolved = switch (source) {
      MediaSource.samehadaku => await _samehadaku.fetchServerUrl(serverId),
      MediaSource.sokuja => await _sokuja.fetchServerUrl(serverId),
      _ => await _otakudesu.fetchServerUrl(serverId),
    };
    if (resolved != null && resolved.isNotEmpty) {
      if (_serverUrlCache.length >= 48) {
        _serverUrlCache.remove(_serverUrlCache.keys.first);
      }
      _serverUrlCache[cacheKey] = (
        url: resolved,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
      );
    }
    return resolved;
  }

  Future<AnimeBatchDetail?> fetchBatch(MediaSource source, String batchId) async {
    assert(source.isAnime);
    return switch (source) {
      MediaSource.samehadaku => _samehadaku.fetchBatch(batchId),
      MediaSource.sokuja => Future.value(null),
      _ => _otakudesu.fetchBatch(batchId),
    };
  }
}
