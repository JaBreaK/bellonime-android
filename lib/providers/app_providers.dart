import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/constants/app_constants.dart';
import '../core/network/dio_clients.dart';
import '../core/utils/app_haptics.dart';
import '../core/utils/app_updater.dart';
import '../core/utils/notification_service.dart';
import '../data/models/library_models.dart';
import '../data/models/settings_models.dart';
import '../data/repositories/anime_repository.dart';
import '../data/repositories/library_repository.dart';
import '../data/repositories/manga_repository.dart';

const String kCoverCacheKey = 'bellonime_covers_v1';
const String kReaderCacheKey = 'bellonime_reader_pages_v1';

/// Di-override di `main.dart` setelah `SharedPreferences.getInstance()`.
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('sharedPreferencesProvider belum di-override di ProviderScope');
});

final libraryRepositoryProvider = Provider<LibraryRepository>((ref) {
  return LibraryRepository(ref.watch(sharedPreferencesProvider));
});

final apiClientsProvider = Provider<ApiClients>((ref) {
  return ApiClients(prefs: ref.watch(sharedPreferencesProvider));
});

final animeRepositoryProvider = Provider<AnimeRepository>((ref) {
  return AnimeRepository(
    ref.watch(apiClientsProvider),
    libraryRepo: ref.watch(libraryRepositoryProvider),
  );
});

final mangaRepositoryProvider = Provider<MangaRepository>((ref) {
  return MangaRepository(
    ref.watch(apiClientsProvider),
    libraryRepo: ref.watch(libraryRepositoryProvider),
  );
});

final appUpdaterProvider = Provider<AppUpdaterService>((ref) {
  return AppUpdaterService(ref.watch(libraryRepositoryProvider));
});

final notificationServiceProvider = Provider<AppNotificationService>((ref) {
  return AppNotificationService(ref.watch(libraryRepositoryProvider));
});

/// Pastikan auto-check update saat startup hanya berjalan sekali per sesi aplikasi.
final updateAutoCheckedSessionProvider = StateProvider<bool>((ref) => false);

/// Cache disk khusus cover/poster agar thumbnail tetap ringan dan tahan lama.
final coverCacheManager = CacheManager(
  Config(
    kCoverCacheKey,
    stalePeriod: const Duration(days: 7),
    maxNrOfCacheObjects: 400,
  ),
);

/// Cache disk khusus halaman komik full-res agar tidak memenuhi storage HP low-end.
final readerCacheManager = CacheManager(
  Config(
    kReaderCacheKey,
    stalePeriod: const Duration(days: 2),
    maxNrOfCacheObjects: 240,
  ),
);

class AppSettingsNotifier extends StateNotifier<AppSettings> {
  AppSettingsNotifier(this._repo) : super(_repo.loadSettings()) {
    AppHaptics.enabled = state.hapticsEnabled;
  }

  final LibraryRepository _repo;

  Future<void> _update(AppSettings next) async {
    state = next;
    AppHaptics.enabled = next.hapticsEnabled;
    await _repo.saveSettings(next);
  }

  Future<void> setStartPage(StartPage page) => _update(state.copyWith(startPage: page));

  Future<void> setDefaultSource(MediaSource? source) => _update(
        source == null
            ? state.copyWith(clearDefaultSource: true)
            : state.copyWith(defaultSource: source),
      );

  Future<void> setGridDensity(GridDensity density) =>
      _update(state.copyWith(gridDensity: density));

  Future<void> setHapticsEnabled(bool value) =>
      _update(state.copyWith(hapticsEnabled: value));

  Future<void> setAmbientGlowEnabled(bool value) =>
      _update(state.copyWith(ambientGlowEnabled: value));

  Future<void> setWakelockEnabled(bool value) =>
      _update(state.copyWith(wakelockEnabled: value));

  Future<void> setAdBlockEnabled(bool value) =>
      _update(state.copyWith(adBlockEnabled: value));

  Future<void> setAutoCheckUpdates(bool value) =>
      _update(state.copyWith(autoCheckUpdates: value));

  Future<void> setNotificationsEnabled(bool value) =>
      _update(state.copyWith(notificationsEnabled: value));

  Future<void> setPreferredQuality(String qualityId) =>
      _update(state.copyWith(preferredQuality: qualityId.trim().toLowerCase()));
}

final appSettingsProvider =
    StateNotifierProvider<AppSettingsNotifier, AppSettings>((ref) {
  return AppSettingsNotifier(ref.watch(libraryRepositoryProvider));
});

class ActiveSourceNotifier extends StateNotifier<MediaSource> {
  ActiveSourceNotifier(this._repo, MediaSource? defaultOverride)
      : super(defaultOverride ?? _repo.loadLastSource());

  final LibraryRepository _repo;

  Future<void> setSource(MediaSource source) async {
    if (state == source) return;
    state = source;
    await _repo.saveLastSource(source);
  }
}

final activeSourceProvider =
    StateNotifierProvider<ActiveSourceNotifier, MediaSource>((ref) {
  final repo = ref.watch(libraryRepositoryProvider);
  final defaultOverride = ref.read(appSettingsProvider).defaultSource;
  return ActiveSourceNotifier(repo, defaultOverride);
});

/// Dipakai saat user tap chip genre di halaman detail anime/manga untuk langsung filter di Home.
final pendingGenreFilterProvider =
    StateProvider<({MediaSource source, String genreId})?>((ref) => null);

/// Signal scroll-to-top saat user tap ulang tab Beranda / Koleksi yang sedang aktif.
final homeScrollToTopProvider = StateProvider<int>((ref) => 0);
final libraryScrollToTopProvider = StateProvider<int>((ref) => 0);

/// Counter naik setiap kali koneksi internet pulih dari offline untuk auto-retry halaman gagal.
final connectivityRestoredProvider = StateProvider<int>((ref) => 0);

/// Kunci entri riwayat yang ditutup sementara dari strip "Lanjut" di Home.
final dismissedResumeKeyProvider = StateProvider<String?>((ref) => null);

class BookmarksNotifier extends StateNotifier<List<BookmarkItem>> {
  BookmarksNotifier(this._repo) : super(_repo.loadBookmarks());

  final LibraryRepository _repo;

  void reload() {
    state = _repo.loadBookmarks();
  }

  bool isBookmarked(String mediaId, MediaSource source) {
    return state.any((b) => b.mediaId == mediaId && b.source == source);
  }

  Future<bool> toggle(BookmarkItem item) async {
    final exists = isBookmarked(item.mediaId, item.source);
    final updated = exists
        ? state
            .where((b) => !(b.mediaId == item.mediaId && b.source == item.source))
            .toList()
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

  /// Kembalikan bookmark persis seperti semula (untuk undo), di posisi
  /// asalnya bila [index] diberikan. Tidak melakukan apa-apa bila bookmark
  /// yang sama sudah ada lagi, agar undo tidak menggandakan/menghapus.
  Future<void> restore(BookmarkItem item, {int? index}) async {
    if (isBookmarked(item.mediaId, item.source)) return;
    final updated = [...state];
    final at = (index ?? 0).clamp(0, updated.length);
    updated.insert(at, item);
    state = updated;
    await _repo.saveBookmarks(updated);
  }
}

final bookmarksProvider =
    StateNotifierProvider<BookmarksNotifier, List<BookmarkItem>>((ref) {
  return BookmarksNotifier(ref.watch(libraryRepositoryProvider));
});

class EntryProgressNotifier extends StateNotifier<Map<String, EntryProgress>> {
  EntryProgressNotifier(this._repo) : super(_repo.loadEntryProgress());

  final LibraryRepository _repo;

  void reload() {
    state = _repo.loadEntryProgress();
  }

  EntryProgress? forEntry(MediaSource source, String entryId) {
    return state[EntryProgress.keyOf(source, entryId)];
  }
}

final entryProgressProvider =
    StateNotifierProvider<EntryProgressNotifier, Map<String, EntryProgress>>(
  (ref) => EntryProgressNotifier(ref.watch(libraryRepositoryProvider)),
);

class NotificationsNotifier extends StateNotifier<List<AppNotificationItem>> {
  NotificationsNotifier(this._repo) : super(_repo.loadNotifications());

  final LibraryRepository _repo;

  void reload() {
    state = _repo.loadNotifications();
  }

  Future<void> addNew(List<AppNotificationItem> incoming) async {
    if (incoming.isEmpty) return;
    final existingIds = state.map((e) => e.id).toSet();
    final unique = incoming.where((e) => existingIds.add(e.id)).toList();
    if (unique.isEmpty) return;
    final updated = [...unique, ...state].take(40).toList();
    state = updated;
    await _repo.saveNotifications(updated);
  }

  Future<void> markRead(String id) async {
    final updated = [
      for (final n in state) n.id == id ? n.copyWith(read: true) : n,
    ];
    state = updated;
    await _repo.saveNotifications(updated);
  }

  Future<void> markAllRead() async {
    final updated = [for (final n in state) n.copyWith(read: true)];
    state = updated;
    await _repo.saveNotifications(updated);
  }

  Future<void> remove(String id) async {
    final updated = state.where((n) => n.id != id).toList();
    state = updated;
    await _repo.saveNotifications(updated);
  }

  Future<void> clear() async {
    state = const [];
    await _repo.saveNotifications(const []);
  }
}

final notificationsProvider =
    StateNotifierProvider<NotificationsNotifier, List<AppNotificationItem>>(
  (ref) => NotificationsNotifier(ref.watch(libraryRepositoryProvider)),
);

final unreadNotificationsCountProvider = Provider<int>((ref) {
  return ref.watch(notificationsProvider).where((n) => !n.read).length;
});

class HistoryNotifier extends StateNotifier<List<HistoryItem>> {
  HistoryNotifier(this._repo, this._onProgressChanged) : super(_repo.loadHistory());

  final LibraryRepository _repo;
  final VoidCallback _onProgressChanged;

  void reload() {
    state = _repo.loadHistory();
  }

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

  HistoryItem? findForEpisode(MediaSource source, String episodeId) {
    if (episodeId.isEmpty) return null;
    for (final h in state) {
      if (h.source == source && h.entryId == episodeId) return h;
    }
    return null;
  }

  Future<void> upsert(HistoryItem item) async {
    state = await _repo.upsertHistory(item);
    _onProgressChanged();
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
    _onProgressChanged();
  }

  Future<void> updateAnimeProgress({
    required MediaSource source,
    required String episodeId,
    required int positionSeconds,
    required int durationSeconds,
  }) async {
    state = await _repo.updateAnimePlaybackProgress(
      source: source,
      episodeId: episodeId,
      positionSeconds: positionSeconds,
      durationSeconds: durationSeconds,
    );
    _onProgressChanged();
  }

  Future<void> remove(HistoryItem item) async {
    state = await _repo.removeHistory(item);
  }

  Future<void> clear() async {
    await _repo.clearHistory();
    state = const [];
    _onProgressChanged();
  }
}

final historyProvider = StateNotifierProvider<HistoryNotifier, List<HistoryItem>>((ref) {
  return HistoryNotifier(
    ref.watch(libraryRepositoryProvider),
    () => ref.read(entryProgressProvider.notifier).reload(),
  );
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
