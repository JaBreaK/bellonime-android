import 'package:dio/dio.dart';
import '../../core/constants/app_constants.dart';
import '../../core/network/dio_clients.dart';
import '../../core/utils/formatters.dart';
import '../models/anime_models.dart';
import '../models/manga_models.dart';
import 'library_repository.dart';

/// Fallback 38 genre resmi sesuai `/v1/taxonomy/list?type=genre` (tanpa slug mati).
final List<MangaTaxonomyItem> defaultBelloGenres = sortGenresByPriority(
  const [
    MangaTaxonomyItem(slug: 'action', name: 'Action'),
    MangaTaxonomyItem(slug: 'adult', name: 'Adult'),
    MangaTaxonomyItem(slug: 'adventure', name: 'Adventure'),
    MangaTaxonomyItem(slug: 'boys-love', name: "Boys' Love"),
    MangaTaxonomyItem(slug: 'comedy', name: 'Comedy'),
    MangaTaxonomyItem(slug: 'crime', name: 'Crime'),
    MangaTaxonomyItem(slug: 'demon', name: 'Demon'),
    MangaTaxonomyItem(slug: 'drama', name: 'Drama'),
    MangaTaxonomyItem(slug: 'ecchi', name: 'Ecchi'),
    MangaTaxonomyItem(slug: 'fantasy', name: 'Fantasy'),
    MangaTaxonomyItem(slug: 'game', name: 'Game'),
    MangaTaxonomyItem(slug: 'girls-love', name: "Girls' Love"),
    MangaTaxonomyItem(slug: 'harem', name: 'Harem'),
    MangaTaxonomyItem(slug: 'historical', name: 'Historical'),
    MangaTaxonomyItem(slug: 'horror', name: 'Horror'),
    MangaTaxonomyItem(slug: 'isekai', name: 'Isekai'),
    MangaTaxonomyItem(slug: 'josei-genre', name: 'Josei'),
    MangaTaxonomyItem(slug: 'magic', name: 'Magic'),
    MangaTaxonomyItem(slug: 'martial-arts', name: 'Martial Arts'),
    MangaTaxonomyItem(slug: 'mature', name: 'Mature'),
    MangaTaxonomyItem(slug: 'medical', name: 'Medical'),
    MangaTaxonomyItem(slug: 'murim', name: 'Murim'),
    MangaTaxonomyItem(slug: 'mystery', name: 'Mystery'),
    MangaTaxonomyItem(slug: 'philosophical', name: 'Philosophical'),
    MangaTaxonomyItem(slug: 'psychological', name: 'Psychological'),
    MangaTaxonomyItem(slug: 'romance', name: 'Romance'),
    MangaTaxonomyItem(slug: 'school-life', name: 'School Life'),
    MangaTaxonomyItem(slug: 'sci-fi', name: 'Sci-fi'),
    MangaTaxonomyItem(slug: 'seinen', name: 'Seinen'),
    MangaTaxonomyItem(slug: 'shoujo', name: 'Shoujo'),
    MangaTaxonomyItem(slug: 'shounen', name: 'Shounen'),
    MangaTaxonomyItem(slug: 'slice-of-life', name: 'Slice of Life'),
    MangaTaxonomyItem(slug: 'smut', name: 'Smut'),
    MangaTaxonomyItem(slug: 'sports', name: 'Sports'),
    MangaTaxonomyItem(slug: 'supernatural', name: 'Supernatural'),
    MangaTaxonomyItem(slug: 'thriller', name: 'Thriller'),
    MangaTaxonomyItem(slug: 'tragedy', name: 'Tragedy'),
    MangaTaxonomyItem(slug: 'wuxia', name: 'Wuxia'),
  ],
  (g) => g.slug,
);

class MangaRepository {
  MangaRepository(this._clients, {LibraryRepository? libraryRepo})
      : _libraryRepo = libraryRepo;

  final ApiClients _clients;
  final LibraryRepository? _libraryRepo;

  ({List<MangaItem> items, DateTime expiresAt})? _heroCache;
  ({List<MangaTaxonomyItem> items, DateTime expiresAt})? _genreCache;
  final Map<String, ({PaginatedList<MangaItem> page, DateTime expiresAt})>
      _listCache = {};
  final Map<String, ({MangaDetail detail, DateTime expiresAt})> _detailCache =
      {};
  final Map<String, ({List<ChapterItem> chapters, DateTime expiresAt})>
      _chaptersCache = {};
  final Map<String, ({ChapterDetail detail, DateTime expiresAt})> _chapterCache =
      {};
  final Set<String> _chapterPrefetching = {};

  /// Kembalikan daftar genre komik secara sinkron (RAM -> disk -> bawaan 38 slug).
  List<MangaTaxonomyItem> getInstantGenres() {
    final mem = _genreCache;
    if (mem != null && mem.items.isNotEmpty) return mem.items;
    final disk = _libraryRepo?.loadCachedMangaGenres();
    if (disk != null && disk.items.isNotEmpty) return disk.items;
    return defaultBelloGenres;
  }

  Future<List<MangaItem>> fetchHomeHero({bool forceRefresh = false}) async {
    if (!forceRefresh) {
      final cached = _heroCache;
      if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
        return cached.items;
      }
    }

    final json =
        await _clients.getShngmJson('/manga/recommendation/lists/home-hero');
    final data = json?['data'];
    if (data is! Map || data['mangas'] is! List) return const [];

    final items = (data['mangas'] as List)
        .whereType<Map<String, dynamic>>()
        .map(MangaItem.fromJson)
        .where((m) => m.mangaId.isNotEmpty)
        .toList();
    if (items.isNotEmpty) {
      _heroCache = (
        items: items,
        expiresAt: DateTime.now().add(const Duration(minutes: 4)),
      );
    }
    return items;
  }

  /// Fetch `/manga/list` memakai pagination v1 `limit` (maks 100) + `offset` + `meta.has_next`.
  /// Kosongkan [sort] saat pencarian [query] agar memakai relevansi Meilisearch.
  Future<PaginatedList<MangaItem>?> fetchMangaList({
    int page = 1,
    int pageSize = AppConstants.mangaPageSize,
    String sort = 'latest',
    String sortOrder = 'desc',
    String? typeFilter,
    String? formatFilter,
    String? genreSlug,
    String? query,
    CancelToken? cancelToken,
    bool forceRefresh = false,
  }) async {
    final safePage = page < 1 ? 1 : page;
    final limit = pageSize.clamp(1, AppConstants.mangaMaxLimit);
    final offset = (safePage - 1) * limit;
    final trimmedQuery = query?.trim() ?? '';

    final cacheKey = trimmedQuery.isEmpty
        ? '$safePage|$limit|$sort|$sortOrder|${typeFilter ?? ''}|${formatFilter ?? ''}|${genreSlug ?? ''}'
        : null;

    if (!forceRefresh && cacheKey != null) {
      final cached = _listCache[cacheKey];
      if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
        return cached.page;
      }
    }

    final params = <String, dynamic>{
      'limit': limit,
      'offset': offset,
    };
    if (sort.isNotEmpty) {
      params['sort'] = sort;
      if (sortOrder.isNotEmpty) params['sort_order'] = sortOrder;
    }
    if (typeFilter != null && typeFilter.isNotEmpty) params['type'] = typeFilter;
    if (formatFilter != null && formatFilter.isNotEmpty) {
      params['format'] = formatFilter;
    }
    if (genreSlug != null && genreSlug.isNotEmpty) {
      params['genre_include'] = genreSlug;
    }
    if (trimmedQuery.isNotEmpty) params['q'] = trimmedQuery;

    final json = await _clients.getShngmJson(
      '/manga/list',
      queryParameters: params,
      cancelToken: cancelToken,
    );
    if (json == null) return null;

    final items = (json['data'] is List)
        ? (json['data'] as List)
            .whereType<Map<String, dynamic>>()
            .map(MangaItem.fromJson)
            .where((m) => m.mangaId.isNotEmpty)
            .toList()
        : <MangaItem>[];

    final hasNext = json['meta'] is Map<String, dynamic>
        ? MangaListMeta.fromJson(json['meta'] as Map<String, dynamic>).hasNext
        : items.length >= limit;

    final result = PaginatedList(items: items, hasNext: hasNext);
    if (cacheKey != null && items.isNotEmpty) {
      if (_listCache.length >= 20) {
        _listCache.remove(_listCache.keys.first);
      }
      _listCache[cacheKey] = (
        page: result,
        expiresAt: DateTime.now().add(const Duration(minutes: 2)),
      );
    }
    return result;
  }

  /// Fetch genre resmi dari `/taxonomy/list?type=genre` dengan cache RAM + disk 7 hari + fallback 38 slug.
  Future<List<MangaTaxonomyItem>> fetchGenres({
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = _genreCache;
      if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
        return cached.items;
      }
      final disk = _libraryRepo?.loadCachedMangaGenres();
      if (disk != null && disk.isFresh) {
        _genreCache = (
          items: disk.items,
          expiresAt: DateTime.now().add(const Duration(hours: 6)),
        );
        return disk.items;
      }
    }

    final json = await _clients.getShngmJson(
      '/taxonomy/list',
      queryParameters: const {'type': 'genre', 'limit': 100, 'offset': 0},
    );

    if (json != null &&
        json['data'] is List &&
        (json['data'] as List).isNotEmpty) {
      final parsed = (json['data'] as List)
          .whereType<Map<String, dynamic>>()
          .map(MangaTaxonomyItem.fromJson)
          .where((g) => g.slug.isNotEmpty && g.name.isNotEmpty)
          .toList();
      if (parsed.isNotEmpty) {
        final sorted = sortGenresByPriority(parsed, (g) => g.slug);
        _genreCache = (
          items: sorted,
          expiresAt: DateTime.now().add(const Duration(hours: 6)),
        );
        await _libraryRepo?.saveCachedMangaGenres(sorted);
        return sorted;
      }
    }

    return getInstantGenres();
  }

  Future<MangaDetail?> fetchMangaDetail(
    String mangaId, {
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = _detailCache[mangaId];
      if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
        return cached.detail;
      }
    }

    final json = await _clients
        .getShngmJson('/manga/detail/${Uri.encodeComponent(mangaId)}');
    final data = json?['data'];
    if (data is! Map<String, dynamic>) return null;
    final detail = MangaDetail.fromJson(data);
    if (detail.mangaId.isNotEmpty && detail.title.trim().isNotEmpty) {
      if (_detailCache.length >= 24) {
        _detailCache.remove(_detailCache.keys.first);
      }
      _detailCache[mangaId] = (
        detail: detail,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
      );
    }
    return detail;
  }

  /// Ambil seluruh chapter menggunakan cursor pagination API v1 (`limit=2000`, maks 10 halaman) + TTL cache 5 menit.
  Future<List<ChapterItem>?> fetchAllChapters(
    String mangaId, {
    int maxPages = AppConstants.chapterMaxCursorPages,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = _chaptersCache[mangaId];
      if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
        return cached.chapters;
      }
    }

    final all = <ChapterItem>[];
    final seenIds = <String>{};
    final seenCursors = <String>{};
    String? cursor;
    var complete = false;

    for (var i = 0; i < maxPages; i++) {
      final params = <String, dynamic>{'limit': AppConstants.chapterMaxLimit};
      if (cursor != null) params['cursor'] = cursor;

      final json = await _clients.getShngmJson(
        '/chapter/${Uri.encodeComponent(mangaId)}/list',
        queryParameters: params,
      );
      if (json == null) {
        return i == 0 ? null : all;
      }

      if (json['data'] is! List) {
        // Respons cacat di tengah pagination: hasil parsial, jangan cache.
        return all.isEmpty ? null : all;
      }
      for (final raw
          in (json['data'] as List).whereType<Map<String, dynamic>>()) {
        final ch = ChapterItem.fromJson(raw);
        if (ch.chapterId.isNotEmpty && seenIds.add(ch.chapterId)) {
          all.add(ch);
        }
      }

      final meta = json['meta'] is Map<String, dynamic>
          ? ChapterCursorMeta.fromJson(json['meta'] as Map<String, dynamic>)
          : null;
      final nextCursor = meta?.nextCursor;
      if (meta == null || !meta.hasNext || nextCursor == null) {
        complete = true;
        break;
      }
      if (!seenCursors.add(nextCursor)) {
        // Cursor berputar: berhenti, tapi hasil dianggap belum lengkap.
        break;
      }
      cursor = nextCursor;
    }

    // Hanya daftar chapter yang terbukti lengkap yang boleh masuk cache.
    if (complete && all.isNotEmpty) {
      if (_chaptersCache.length >= 16) {
        _chaptersCache.remove(_chaptersCache.keys.first);
      }
      _chaptersCache[mangaId] = (
        chapters: all,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
      );
    }
    return all;
  }

  /// Ambil chapter terbaru secara ringan (`limit=5`) untuk pengecekan notifikasi bookmark.
  Future<ChapterItem?> fetchLatestChapter(String mangaId) async {
    final json = await _clients.getShngmJson(
      '/chapter/${Uri.encodeComponent(mangaId)}/list',
      queryParameters: const {'limit': 5},
    );
    if (json == null || json['data'] is! List) return null;
    final items = (json['data'] as List)
        .whereType<Map<String, dynamic>>()
        .map(ChapterItem.fromJson)
        .where((c) => c.chapterId.isNotEmpty)
        .toList();
    if (items.isEmpty) return null;
    var latest = items.first;
    for (final c in items) {
      if (c.numericOrder > latest.numericOrder) latest = c;
    }
    return latest;
  }

  Future<ChapterDetail?> fetchChapterDetail(String chapterId) async {
    final cached = _chapterCache[chapterId];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.detail;
    }
    final json = await _clients
        .getShngmJson('/chapter/detail/${Uri.encodeComponent(chapterId)}');
    final data = json?['data'];
    if (data is! Map<String, dynamic>) return null;
    final detail = ChapterDetail.fromJson(data);
    if (detail.imageUrls.isNotEmpty) {
      if (_chapterCache.length >= 10) {
        _chapterCache.remove(_chapterCache.keys.first);
      }
      _chapterCache[chapterId] = (
        detail: detail,
        expiresAt: DateTime.now().add(const Duration(minutes: 5)),
      );
    }
    return detail;
  }

  /// Preload metadata chapter berikutnya untuk transisi instan saat baca komik.
  Future<ChapterDetail?> prefetchChapter(String chapterId) async {
    if (chapterId.isEmpty) return null;
    final cached = _chapterCache[chapterId];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.detail;
    }
    if (!_chapterPrefetching.add(chapterId)) return null;
    try {
      return await fetchChapterDetail(chapterId);
    } catch (_) {
      return null;
    } finally {
      _chapterPrefetching.remove(chapterId);
    }
  }
}
