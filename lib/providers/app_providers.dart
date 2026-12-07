import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/constants/app_constants.dart';
import '../core/network/dio_clients.dart';
import '../data/models/library_models.dart';
import '../data/repositories/anime_repository.dart';
import '../data/repositories/library_repository.dart';
import '../data/repositories/manga_repository.dart';

/// Di-override di `main.dart` setelah `SharedPreferences.getInstance()`.
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('sharedPreferencesProvider belum di-override di ProviderScope');
});

final apiClientsProvider = Provider<ApiClients>((ref) => ApiClients());

final animeRepositoryProvider = Provider<AnimeRepository>((ref) {
  return AnimeRepository(ref.watch(apiClientsProvider));
});

final mangaRepositoryProvider = Provider<MangaRepository>((ref) {
  return MangaRepository(ref.watch(apiClientsProvider));
});

final libraryRepositoryProvider = Provider<LibraryRepository>((ref) {
  return LibraryRepository(ref.watch(sharedPreferencesProvider));
});

/// Cache disk khusus cover/poster agar thumbnail tetap ringan dan tahan lama.
final coverCacheManager = CacheManager(
  Config(
    'bellonime_covers_v1',
    stalePeriod: const Duration(days: 7),
    maxNrOfCacheObjects: 400,
  ),
);

/// Cache disk khusus halaman komik full-res agar tidak memenuhi storage HP low-end.
final readerCacheManager = CacheManager(
  Config(
    'bellonime_reader_pages_v1',
    stalePeriod: const Duration(days: 2),
    maxNrOfCacheObjects: 240,
  ),
);

class ActiveSourceNotifier extends StateNotifier<MediaSource> {
  ActiveSourceNotifier(this._repo) : super(_repo.loadLastSource());

  final LibraryRepository _repo;

  Future<void> setSource(MediaSource source) async {
    if (state == source) return;
    state = source;
    await _repo.saveLastSource(source);
  }
}

final activeSourceProvider = StateNotifierProvider<ActiveSourceNotifier, MediaSource>((ref) {
  return ActiveSourceNotifier(ref.watch(libraryRepositoryProvider));
});

/// Dipakai saat user tap chip genre di halaman detail anime/manga untuk langsung filter di Home.
final pendingGenreFilterProvider =
    StateProvider<({MediaSource source, String genreId})?>((ref) => null);

class BookmarksNotifier extends StateNotifier<List<BookmarkItem>> {
  BookmarksNotifier(this._repo) : super(_repo.loadBookmarks());

  final LibraryRepository _repo;

  bool isBookmarked(String mediaId, MediaSource source) {
    return state.any((b) => b.mediaId == mediaId && b.source == source);
  }

  Future<bool> toggle(BookmarkItem item) async {
    final exists = isBookmarked(item.mediaId, item.source);
    final updated = exists
        ? state.where((b) => !(b.mediaId == item.mediaId && b.source == item.source)).toList()
        : [item, ...state];
    state = updated;
    await _repo.saveBookmarks(updated);
    return !exists;
  }

  Future<void> remove(String mediaId, MediaSource source) async {
    final updated =
        state.where((b) => !(b.mediaId == mediaId && b.source == source)).toList();
    state = updated;
    await _repo.saveBookmarks(updated);
  }
}

final bookmarksProvider = StateNotifierProvider<BookmarksNotifier, List<BookmarkItem>>((ref) {
  return BookmarksNotifier(ref.watch(libraryRepositoryProvider));
});

class HistoryNotifier extends StateNotifier<List<HistoryItem>> {
  HistoryNotifier(this._repo) : super(_repo.loadHistory());

  final LibraryRepository _repo;

  HistoryItem? findForSeries(String seriesId, MediaSource source) {
    if (seriesId.isEmpty) return null;
    for (final h in state) {
      if (h.source == source && h.seriesId == seriesId) return h;
    }
    return null;
  }

  HistoryItem? findForChapter(String chapterId) {
    if (chapterId.isEmpty) return null;
    for (final h in state) {
      if (h.source == MediaSource.belloreaper && h.entryId == chapterId) return h;
    }
    return null;
  }

  Future<void> upsert(HistoryItem item) async {
    state = await _repo.upsertHistory(item);
  }

  Future<void> updateMangaPage({
    required String chapterId,
    required int pageIndex,
    required int totalPages,
  }) async {
    state = await _repo.updateMangaPageProgress(
      chapterId: chapterId,
      pageIndex: pageIndex,
      totalPages: totalPages,
    );
  }

  Future<void> remove(HistoryItem item) async {
    state = await _repo.removeHistory(item);
  }

  Future<void> clear() async {
    await _repo.clearHistory();
    state = const [];
  }
}

final historyProvider = StateNotifierProvider<HistoryNotifier, List<HistoryItem>>((ref) {
  return HistoryNotifier(ref.watch(libraryRepositoryProvider));
});

class RecentSearchesNotifier extends StateNotifier<List<String>> {
  RecentSearchesNotifier(this._repo) : super(_repo.loadRecentSearches());

  final LibraryRepository _repo;

  Future<void> add(String term) async {
    state = await _repo.saveRecentSearch(term);
  }

  Future<void> remove(String term) async {
    state = await _repo.removeRecentSearch(term);
  }

  Future<void> clear() async {
    await _repo.clearRecentSearches();
    state = const [];
  }
}

final recentSearchesProvider =
    StateNotifierProvider<RecentSearchesNotifier, List<String>>((ref) {
  return RecentSearchesNotifier(ref.watch(libraryRepositoryProvider));
});

class ReaderModeNotifier extends StateNotifier<ReaderMode> {
  ReaderModeNotifier(this._repo) : super(_repo.loadReaderMode());

  final LibraryRepository _repo;

  Future<void> setMode(ReaderMode mode) async {
    if (state == mode) return;
    state = mode;
    await _repo.saveReaderMode(mode);
  }

  Future<void> toggle() async {
    await setMode(state == ReaderMode.webtoon ? ReaderMode.paged : ReaderMode.webtoon);
  }
}

final readerModeProvider = StateNotifierProvider<ReaderModeNotifier, ReaderMode>((ref) {
  return ReaderModeNotifier(ref.watch(libraryRepositoryProvider));
});
