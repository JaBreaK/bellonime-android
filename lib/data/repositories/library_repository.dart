import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/reader_page_math.dart';
import '../models/anime_models.dart';
import '../models/library_models.dart';
import '../models/manga_models.dart';
import '../models/settings_models.dart';

/// Snapshot disk ringkas halaman Beranda per sumber agar cold-start tampil instan 0ms (SWR).
class HomeDiskSnapshot {
  const HomeDiskSnapshot({
    this.carouselAnime = const [],
    this.carouselManga = const [],
    this.feedAnime = const [],
    this.feedManga = const [],
    this.feedHasNext = false,
    this.savedAt = 0,
  });

  final List<AnimeItem> carouselAnime;
  final List<MangaItem> carouselManga;
  final List<AnimeItem> feedAnime;
  final List<MangaItem> feedManga;
  final bool feedHasNext;
  final int savedAt;

  bool get hasAnyContent =>
      carouselAnime.isNotEmpty ||
      carouselManga.isNotEmpty ||
      feedAnime.isNotEmpty ||
      feedManga.isNotEmpty;
}

class LibraryRepository {
  LibraryRepository(this._prefs);

  final SharedPreferences _prefs;

  static const String _bookmarksKey = 'bellonime_bookmarks_v1';
  static const String _historyKey = 'bellonime_history_v1';
  static const String _recentSearchKey = 'bellonime_recent_searches_v1';
  static const String _lastSourceKey = 'bellonime_last_source_v1';
  static const String _readerModeKey = 'bellonime_reader_mode_v1';
  static const String _settingsKey = 'bellonime_settings_v1';
  static const String _lastUpdateCheckKey = 'bellonime_last_update_check_v1';
  static const String _skippedUpdateVersionKey = 'bellonime_skipped_update_v1';
  static const String _entryProgressKey = 'bellonime_entry_progress_v1';
  static const String _notificationsKey = 'bellonime_notifications_v1';
  static const String _notifSnapshotsKey = 'bellonime_notif_snapshots_v1';
  static const String _notifiedAppVerKey = 'bellonime_notified_app_ver_v1';
  static const String _notifPermPromptedKey =
      'bellonime_notif_perm_prompted_v1';
  static const String _lastBmCheckKey = 'bellonime_last_bm_check_v1';
  static const String _homeCachePrefix = 'bellonime_home_cache_v1_';
  static const String _genreCachePrefix = 'bellonime_genre_cache_v1_';
  static const String _readerRatiosKey = 'bellonime_reader_ratios_v1';

  /// Batas chapter yang rasio halamannya disimpan. Cukup untuk resume
  /// chapter yang sedang dibaca tanpa membengkakkan storage.
  static const int maxReaderRatioChapters = 12;
  static const Duration _homeSnapshotMaxAge = Duration(hours: 24);
  static const Duration _genreDiskTtl = Duration(days: 7);

  Future<void> reloadFromDisk() => _prefs.reload();

  /// Satu rantai antrean untuk semua penulisan riwayat/progress/rasio.
  ///
  /// Tanpa antrean, dua penulisan yang tumpang tindih membaca snapshot
  /// yang sama lalu tulisan terakhir menimpa yang pertama (tulisan
  /// basi menang). Semua operasi tulis di bawah berjalan berurutan
  /// lewat rantai ini; bacaan tetap sinkron dari cache prefs.
  /// Operasi di dalam rantai memanggil varian *Locked, bukan publik,
  /// supaya tidak deadlock menunggu dirinya sendiri.
  Future<void> _writeChain = Future<void>.value();

  Future<T> _enqueue<T>(Future<T> Function() op) {
    final result = _writeChain.then((_) => op());
    _writeChain = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  // --- Bookmarks ---
  List<BookmarkItem> loadBookmarks() {
    final raw = _prefs.getString(_bookmarksKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(BookmarkItem.fromJson)
          .whereType<BookmarkItem>()
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveBookmarks(List<BookmarkItem> items) async {
    final encoded = jsonEncode(items.map((e) => e.toJson()).toList());
    await _prefs.setString(_bookmarksKey, encoded);
  }

  // --- History (1 entri terbaru per seri) ---
  List<HistoryItem> loadHistory() {
    final raw = _prefs.getString(_historyKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final seen = <String>{};
      final out = <HistoryItem>[];
      for (final m in decoded.whereType<Map<String, dynamic>>()) {
        final item = HistoryItem.fromJson(m);
        if (item == null) continue;
        final key = item.seriesId.isNotEmpty
            ? '${item.source.id}::${item.seriesId}'
            : '${item.source.id}::e::${item.entryId}';
        if (seen.add(key)) out.add(item);
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<List<HistoryItem>> upsertHistory(HistoryItem item) =>
      _enqueue(() => _upsertHistoryLocked(item));

  Future<List<HistoryItem>> _upsertHistoryLocked(HistoryItem item) async {
    final current = loadHistory();
    HistoryItem? previousSameEntry;
    final filtered = <HistoryItem>[];

    for (final h in current) {
      final sameSeries = h.source == item.source &&
          ((item.seriesId.isNotEmpty && h.seriesId == item.seriesId) ||
              h.entryId == item.entryId);
      if (sameSeries) {
        if (h.entryId == item.entryId) previousSameEntry = h;
      } else {
        filtered.add(h);
      }
    }

    // Pertahankan lastPageIndex & lastPositionSeconds jika entryId sama (mis. update metadata / dibuka ulang)
    final merged = item.copyWith(
      lastPageIndex: item.lastPageIndex ?? previousSameEntry?.lastPageIndex,
      totalPages: item.totalPages ?? previousSameEntry?.totalPages,
      lastPositionSeconds:
          item.lastPositionSeconds ?? previousSameEntry?.lastPositionSeconds,
      totalDurationSeconds:
          item.totalDurationSeconds ?? previousSameEntry?.totalDurationSeconds,
    );

    final updated =
        [merged, ...filtered].take(AppConstants.maxHistoryItems).toList();
    await _saveHistory(updated);

    // Progress per-entry hanya dibuat dari riwayat bila belum ada.
    // Jalur riwayat adalah sumber sekunder: ia tidak boleh menimpa
    // progress yang sudah ada (mis. anchor reader yang lebih baru)
    // hanya karena chapter dibuka ulang sebelum pendaratan resume
    // terverifikasi. Penulis progress yang sah adalah
    // updateMangaPageProgress/updateAnimePlaybackProgress.
    final existingProgress = loadEntryProgress();
    if (merged.source.isManga &&
        item.lastPageIndex != null &&
        (merged.totalPages ?? 0) > 0 &&
        !existingProgress.containsKey(
            EntryProgress.keyOf(MediaSource.belloreaper, merged.entryId))) {
      await _upsertEntryProgressLocked(
        EntryProgress.keyOf(MediaSource.belloreaper, merged.entryId),
        EntryProgress(
          position: item.lastPageIndex! + 1,
          total: merged.totalPages!,
          updatedAt: merged.watchedAt > 0
              ? merged.watchedAt
              : DateTime.now().millisecondsSinceEpoch,
        ),
      );
    } else if (merged.source.isAnime &&
        (item.lastPositionSeconds ?? 0) > 0 &&
        !existingProgress
            .containsKey(EntryProgress.keyOf(merged.source, merged.entryId))) {
      await _upsertEntryProgressLocked(
        EntryProgress.keyOf(merged.source, merged.entryId),
        EntryProgress(
          position: item.lastPositionSeconds!,
          total: merged.totalDurationSeconds ?? 0,
          updatedAt: merged.watchedAt > 0
              ? merged.watchedAt
              : DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
    return updated;
  }

  Future<List<HistoryItem>> updateMangaPageProgress({
    required String chapterId,
    required int pageIndex,
    required int totalPages,
    ReaderAnchor? anchor,
  }) =>
      _enqueue(() => _updateMangaPageProgressLocked(
            chapterId: chapterId,
            pageIndex: pageIndex,
            totalPages: totalPages,
            anchor: anchor,
          ));

  Future<List<HistoryItem>> _updateMangaPageProgressLocked({
    required String chapterId,
    required int pageIndex,
    required int totalPages,
    ReaderAnchor? anchor,
  }) async {
    final result = await _upsertEntryProgressLocked(
      EntryProgress.keyOf(MediaSource.belloreaper, chapterId),
      anchor != null
          ? EntryProgress(
              position: anchor.page + 1,
              total: anchor.total > 0 ? anchor.total : totalPages,
              updatedAt: anchor.updatedAt,
              anchor: anchor,
            )
          : EntryProgress(
              position: pageIndex + 1,
              total: totalPages,
              updatedAt: DateTime.now().millisecondsSinceEpoch,
            ),
    );
    // Tulisan basi yang ditolak menghentikan penulisan riwayat
    // juga: riwayat adalah proyeksi anchor yang diterima, bukan
    // jalur kedua yang boleh mundur mengikuti anchor basi.
    if (!result.accepted) return loadHistory();
    final current = loadHistory();
    final idx = current.indexWhere(
      (h) => h.source == MediaSource.belloreaper && h.entryId == chapterId,
    );
    if (idx == -1) return current;

    final updated = List<HistoryItem>.from(current);
    updated[idx] = updated[idx].copyWith(
      // Riwayat mengikuti anchor (sumber kebenaran), bukan parameter
      // halaman terpisah yang bisa berbeda.
      lastPageIndex: anchor?.page ?? pageIndex,
      totalPages: totalPages,
    );
    await _saveHistory(updated);
    return updated;
  }

  Future<List<HistoryItem>> updateAnimePlaybackProgress({
    required MediaSource source,
    required String episodeId,
    required int positionSeconds,
    required int durationSeconds,
  }) =>
      _enqueue(() => _updateAnimePlaybackProgressLocked(
            source: source,
            episodeId: episodeId,
            positionSeconds: positionSeconds,
            durationSeconds: durationSeconds,
          ));

  Future<List<HistoryItem>> _updateAnimePlaybackProgressLocked({
    required MediaSource source,
    required String episodeId,
    required int positionSeconds,
    required int durationSeconds,
  }) async {
    final safePos = positionSeconds < 0 ? 0 : positionSeconds;
    final current = loadHistory();
    final idx = current.indexWhere(
      (h) => h.source == source && h.entryId == episodeId,
    );
    final safeDur = durationSeconds > 0
        ? durationSeconds
        : (idx != -1 ? (current[idx].totalDurationSeconds ?? 0) : 0);
    await _upsertEntryProgressLocked(
      EntryProgress.keyOf(source, episodeId),
      EntryProgress(
        position: safePos,
        total: safeDur,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (idx == -1) return current;

    final updated = List<HistoryItem>.from(current);
    final prev = updated[idx];
    updated[idx] = prev.copyWith(
      lastPositionSeconds: safePos,
      totalDurationSeconds: safeDur > 0 ? safeDur : null,
    );
    await _saveHistory(updated);
    return updated;
  }

  Future<List<HistoryItem>> removeHistory(HistoryItem item) =>
      _enqueue(() => _removeHistoryLocked(item));

  Future<List<HistoryItem>> _removeHistoryLocked(HistoryItem item) async {
    final updated = loadHistory().where((h) {
      if (h.source != item.source) return true;
      if (item.seriesId.isNotEmpty && h.seriesId.isNotEmpty) {
        return h.seriesId != item.seriesId;
      }
      return h.entryId != item.entryId;
    }).toList();
    await _saveHistory(updated);
    return updated;
  }

  Future<void> clearHistory() => _enqueue(() async {
        await _prefs.remove(_historyKey);
        await _prefs.remove(_entryProgressKey);
      });

  Future<void> _saveHistory(List<HistoryItem> items) async {
    await _prefs.setString(
        _historyKey, jsonEncode(items.map((e) => e.toJson()).toList()));
  }

  // --- Rasio halaman reader per chapter (untuk resume yang tepat) ---
  // Tanpa ini, lompatan resume menghitung tinggi halaman sebelumnya
  // dari tebakan rasio default dan mendarat di halaman yang salah.
  // Format: {chapterId: {updatedAt, total, ratios: {"0": 0.68, ...}}}
  Map<String, dynamic> _loadReaderRatioChapters() {
    final raw = _prefs.getString(_readerRatiosKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return decoded.map((k, v) => MapEntry(k.toString(), v));
    } catch (_) {
      return {};
    }
  }

  /// Rasio tersimpan untuk [chapterId]. Kosong bila belum ada, rusak,
  /// atau jumlah halaman berubah sejak disimpan (isi chapter berubah,
  /// rasio lama tidak lagi bisa dipercaya).
  Map<int, double> loadReaderAspectRatios(
    String chapterId, {
    int? totalPages,
  }) {
    final entry = _loadReaderRatioChapters()[chapterId];
    if (entry is! Map) return const {};
    final storedTotal =
        entry['total'] is num ? (entry['total'] as num).toInt() : null;
    if (totalPages != null &&
        totalPages > 0 &&
        storedTotal != null &&
        storedTotal != totalPages) {
      return const {};
    }
    final ratios = entry['ratios'];
    if (ratios is! Map) return const {};
    final out = <int, double>{};
    ratios.forEach((key, value) {
      final index = int.tryParse(key.toString());
      final ratio = value is num ? value.toDouble() : null;
      if (index != null &&
          index >= 0 &&
          (totalPages == null || index < totalPages) &&
          ratio != null &&
          ratio.isFinite &&
          ratio > 0) {
        out[index] = ratio;
      }
    });
    return out;
  }

  Future<void> saveReaderAspectRatios(
    String chapterId,
    Map<int, double> ratios, {
    required int totalPages,
  }) =>
      _enqueue(() => _saveReaderAspectRatiosLocked(
            chapterId,
            ratios,
            totalPages: totalPages,
          ));

  Future<void> _saveReaderAspectRatiosLocked(
    String chapterId,
    Map<int, double> ratios, {
    required int totalPages,
  }) async {
    if (chapterId.isEmpty || ratios.isEmpty || totalPages <= 0) return;
    final clean = <String, double>{
      for (final e in ratios.entries)
        if (e.key >= 0 && e.key < totalPages && e.value.isFinite && e.value > 0)
          '${e.key}': e.value,
    };
    if (clean.isEmpty) return;
    final chapters = _loadReaderRatioChapters();
    // Cap waktu monoton supaya urutan terbaru/tertua selalu pasti,
    // termasuk beberapa simpan dalam milidetik yang sama.
    var updatedAt = DateTime.now().millisecondsSinceEpoch;
    for (final entry in chapters.values) {
      if (entry is Map && entry['updatedAt'] is num) {
        final at = (entry['updatedAt'] as num).toInt();
        if (at >= updatedAt) updatedAt = at + 1;
      }
    }
    chapters[chapterId] = {
      'updatedAt': updatedAt,
      'total': totalPages,
      'ratios': clean,
    };
    // Pangkas ke chapter terbaru saja.
    if (chapters.length > maxReaderRatioChapters) {
      final sorted = chapters.entries.toList()
        ..sort((a, b) {
          int at(MapEntry<String, dynamic> e) =>
              e.value is Map && (e.value as Map)['updatedAt'] is num
                  ? ((e.value as Map)['updatedAt'] as num).toInt()
                  : 0;
          return at(b).compareTo(at(a));
        });
      chapters
        ..clear()
        ..addEntries(sorted.take(maxReaderRatioChapters));
    }
    await _prefs.setString(_readerRatiosKey, jsonEncode(chapters));
  }

  // --- Recent Searches ---
  List<String> loadRecentSearches() {
    final raw = _prefs.getStringList(_recentSearchKey);
    if (raw == null) return const [];
    return raw
        .where((s) => s.trim().isNotEmpty)
        .take(AppConstants.maxRecentSearches)
        .toList();
  }

  Future<List<String>> saveRecentSearch(String term) async {
    final trimmed = term.trim();
    if (trimmed.length < 2) return loadRecentSearches();
    final prev = loadRecentSearches();
    final updated = [
      trimmed,
      ...prev.where((e) => e.toLowerCase() != trimmed.toLowerCase()),
    ].take(AppConstants.maxRecentSearches).toList();
    await _prefs.setStringList(_recentSearchKey, updated);
    return updated;
  }

  Future<List<String>> removeRecentSearch(String term) async {
    final updated = loadRecentSearches().where((e) => e != term).toList();
    await _prefs.setStringList(_recentSearchKey, updated);
    return updated;
  }

  Future<void> clearRecentSearches() async {
    await _prefs.remove(_recentSearchKey);
  }

  // --- Preferences ---
  MediaSource loadLastSource() =>
      MediaSource.fromId(_prefs.getString(_lastSourceKey)) ??
      MediaSource.samehadaku;

  Future<void> saveLastSource(MediaSource source) async {
    await _prefs.setString(_lastSourceKey, source.id);
  }

  ReaderMode loadReaderMode() =>
      ReaderMode.fromId(_prefs.getString(_readerModeKey));

  Future<void> saveReaderMode(ReaderMode mode) async {
    await _prefs.setString(_readerModeKey, mode.name);
  }

  // --- App Settings ---
  AppSettings loadSettings() {
    final raw = _prefs.getString(_settingsKey);
    if (raw == null || raw.isEmpty) return const AppSettings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return AppSettings.fromJson(decoded);
      }
    } catch (_) {}
    return const AppSettings();
  }

  Future<void> saveSettings(AppSettings settings) async {
    await _prefs.setString(_settingsKey, jsonEncode(settings.toJson()));
  }

  // --- In-App Update State ---
  int loadLastUpdateCheckAt() => _prefs.getInt(_lastUpdateCheckKey) ?? 0;

  Future<void> saveLastUpdateCheckAt(int epochMs) async {
    await _prefs.setInt(_lastUpdateCheckKey, epochMs);
  }

  String loadSkippedUpdateVersion() =>
      _prefs.getString(_skippedUpdateVersionKey) ?? '';

  Future<void> saveSkippedUpdateVersion(String version) async {
    if (version.isEmpty) {
      await _prefs.remove(_skippedUpdateVersionKey);
    } else {
      await _prefs.setString(_skippedUpdateVersionKey, version);
    }
  }

  // --- Per-Entry Progress (setiap episode & chapter) ---
  Map<String, EntryProgress> loadEntryProgress() {
    final raw = _prefs.getString(_entryProgressKey);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final out = <String, EntryProgress>{};
      decoded.forEach((key, value) {
        final parsed = EntryProgress.fromJson(value);
        if (parsed != null) out[key.toString()] = parsed;
      });
      return out;
    } catch (_) {
      return const {};
    }
  }

  Future<Map<String, EntryProgress>> upsertEntryProgress(
    String key,
    EntryProgress progress,
  ) async =>
      (await _enqueue(() => _upsertEntryProgressLocked(key, progress)))
          .progress;

  /// [accepted] false berarti tulisan basi ditolak dan progress
  /// yang ada dipertahankan apa adanya; pemanggil yang menulis
  /// proyeksi sesudahnya (riwayat) wajib berhenti juga.
  Future<({Map<String, EntryProgress> progress, bool accepted})>
      _upsertEntryProgressLocked(
    String key,
    EntryProgress progress,
  ) async {
    final current = Map<String, EntryProgress>.from(loadEntryProgress());
    final prev = current[key];
    if (prev != null && _isStaleProgressWrite(prev, progress)) {
      // Tulisan basi ditolak: progress yang ada dipertahankan apa
      // adanya, termasuk anchor-nya.
      return (progress: current, accepted: false);
    }
    final effectiveTotal =
        progress.total > 0 ? progress.total : (prev?.total ?? 0);
    current[key] = EntryProgress(
      position: progress.position,
      total: effectiveTotal,
      updatedAt: progress.updatedAt,
      anchor: progress.anchor,
    );
    if (current.length > 600) {
      final sorted = current.entries.toList()
        ..sort((a, b) => b.value.updatedAt.compareTo(a.value.updatedAt));
      final trimmed = Map<String, EntryProgress>.fromEntries(sorted.take(550));
      await _saveEntryProgress(trimmed);
      return (progress: trimmed, accepted: true);
    }
    await _saveEntryProgress(current);
    return (progress: current, accepted: true);
  }

  Future<void> _saveEntryProgress(Map<String, EntryProgress> map) async {
    final payload = <String, dynamic>{
      for (final e in map.entries) e.key: e.value.toJson(),
    };
    await _prefs.setString(_entryProgressKey, jsonEncode(payload));
  }

  /// True bila [incoming] tidak boleh menimpa [prev]:
  /// - anchor seq lebih lama ditolak; seq sama hanya menang bila
  ///   cap waktunya lebih baru (dua sesi dari basis yang sama);
  /// - tulisan tanpa anchor tidak pernah menghapus/menimpa anchor
  ///   yang sudah ada (jalur riwayat/metadata bukan pemilik anchor);
  /// - tanpa anchor di kedua sisi, cap waktu lebih lama ditolak.
  bool _isStaleProgressWrite(EntryProgress prev, EntryProgress incoming) {
    final prevAnchor = prev.anchor;
    final incomingAnchor = incoming.anchor;
    if (prevAnchor != null && incomingAnchor == null) return true;
    if (prevAnchor != null && incomingAnchor != null) {
      if (incomingAnchor.seq < prevAnchor.seq) return true;
      if (incomingAnchor.seq == prevAnchor.seq &&
          incomingAnchor != prevAnchor &&
          incomingAnchor.updatedAt <= prevAnchor.updatedAt) {
        return true;
      }
      return false;
    }
    return incoming.updatedAt < prev.updatedAt;
  }

  // --- Notifications Inbox & Snapshots ---
  List<AppNotificationItem> loadNotifications() {
    final raw = _prefs.getString(_notificationsKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(AppNotificationItem.fromJson)
          .whereType<AppNotificationItem>()
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveNotifications(List<AppNotificationItem> items) async {
    final trimmed = items.take(40).map((e) => e.toJson()).toList();
    await _prefs.setString(_notificationsKey, jsonEncode(trimmed));
  }

  Map<String, String> loadNotifSnapshots() {
    final raw = _prefs.getString(_notifSnapshotsKey);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
    } catch (_) {
      return const {};
    }
  }

  Future<void> saveNotifSnapshots(Map<String, String> snapshots) async {
    await _prefs.setString(_notifSnapshotsKey, jsonEncode(snapshots));
  }

  String loadNotifiedAppVersion() => _prefs.getString(_notifiedAppVerKey) ?? '';

  Future<void> saveNotifiedAppVersion(String version) async {
    await _prefs.setString(_notifiedAppVerKey, version);
  }

  bool loadNotifPermissionPrompted() =>
      _prefs.getBool(_notifPermPromptedKey) ?? false;

  Future<void> markNotifPermissionPrompted() async {
    await _prefs.setBool(_notifPermPromptedKey, true);
  }

  int loadLastBookmarkCheckAt() => _prefs.getInt(_lastBmCheckKey) ?? 0;

  Future<void> saveLastBookmarkCheckAt(int epochMs) async {
    await _prefs.setInt(_lastBmCheckKey, epochMs);
  }

  // --- Disk SWR Cache untuk Beranda & Daftar Genre (Instan 0ms saat buka ulang) ---
  HomeDiskSnapshot? loadHomeSnapshot(MediaSource source) {
    final raw = _prefs.getString('$_homeCachePrefix${source.id}');
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final savedAt =
          decoded['savedAt'] is num ? (decoded['savedAt'] as num).toInt() : 0;
      final ageMs = DateTime.now().millisecondsSinceEpoch - savedAt;
      if (savedAt <= 0 || ageMs > _homeSnapshotMaxAge.inMilliseconds) {
        return null;
      }

      if (source.isManga) {
        final car = (decoded['carousel'] is List)
            ? (decoded['carousel'] as List)
                .whereType<Map<String, dynamic>>()
                .map(MangaItem.fromJson)
                .where((m) => m.mangaId.isNotEmpty)
                .toList()
            : <MangaItem>[];
        final feed = (decoded['feed'] is List)
            ? (decoded['feed'] as List)
                .whereType<Map<String, dynamic>>()
                .map(MangaItem.fromJson)
                .where((m) => m.mangaId.isNotEmpty)
                .toList()
            : <MangaItem>[];
        final snap = HomeDiskSnapshot(
          carouselManga: car,
          feedManga: feed,
          feedHasNext: decoded['hasNext'] == true,
          savedAt: savedAt,
        );
        return snap.hasAnyContent ? snap : null;
      } else {
        final car = (decoded['carousel'] is List)
            ? (decoded['carousel'] as List)
                .whereType<Map<String, dynamic>>()
                .map(AnimeItem.fromJson)
                .where((a) => a.animeId.isNotEmpty)
                .toList()
            : <AnimeItem>[];
        final feed = (decoded['feed'] is List)
            ? (decoded['feed'] as List)
                .whereType<Map<String, dynamic>>()
                .map(AnimeItem.fromJson)
                .where((a) => a.animeId.isNotEmpty)
                .toList()
            : <AnimeItem>[];
        final snap = HomeDiskSnapshot(
          carouselAnime: car,
          feedAnime: feed,
          feedHasNext: decoded['hasNext'] == true,
          savedAt: savedAt,
        );
        return snap.hasAnyContent ? snap : null;
      }
    } catch (_) {
      return null;
    }
  }

  Future<void> saveHomeSnapshot(
    MediaSource source,
    HomeDiskSnapshot snapshot,
  ) async {
    if (!snapshot.hasAnyContent) return;
    final payload = <String, dynamic>{
      'savedAt': snapshot.savedAt > 0
          ? snapshot.savedAt
          : DateTime.now().millisecondsSinceEpoch,
      'hasNext': snapshot.feedHasNext,
      if (source.isManga) ...{
        'carousel':
            snapshot.carouselManga.take(15).map((e) => e.toJson()).toList(),
        'feed': snapshot.feedManga.take(24).map((e) => e.toJson()).toList(),
      } else ...{
        'carousel':
            snapshot.carouselAnime.take(15).map((e) => e.toJson()).toList(),
        'feed': snapshot.feedAnime.take(24).map((e) => e.toJson()).toList(),
      },
    };
    await _prefs.setString(
      '$_homeCachePrefix${source.id}',
      jsonEncode(payload),
    );
  }

  ({List<GenreItem> items, bool isFresh}) loadCachedAnimeGenres(
    MediaSource source,
  ) {
    final raw = _prefs.getString('$_genreCachePrefix${source.id}');
    if (raw == null || raw.isEmpty) return (items: const [], isFresh: false);
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> || decoded['items'] is! List) {
        return (items: const [], isFresh: false);
      }
      final savedAt =
          decoded['savedAt'] is num ? (decoded['savedAt'] as num).toInt() : 0;
      final fresh = savedAt > 0 &&
          DateTime.now().millisecondsSinceEpoch - savedAt <
              _genreDiskTtl.inMilliseconds;
      final items = (decoded['items'] as List)
          .whereType<Map<String, dynamic>>()
          .map(GenreItem.fromJson)
          .where((g) => g.genreId.isNotEmpty && g.title.isNotEmpty)
          .toList();
      return (items: items, isFresh: fresh && items.isNotEmpty);
    } catch (_) {
      return (items: const [], isFresh: false);
    }
  }

  Future<void> saveCachedAnimeGenres(
    MediaSource source,
    List<GenreItem> items,
  ) async {
    if (items.isEmpty) return;
    await _prefs.setString(
      '$_genreCachePrefix${source.id}',
      jsonEncode({
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'items': items.map((e) => e.toJson()).toList(),
      }),
    );
  }

  ({List<MangaTaxonomyItem> items, bool isFresh}) loadCachedMangaGenres() {
    final raw = _prefs.getString('${_genreCachePrefix}belloreaper');
    if (raw == null || raw.isEmpty) return (items: const [], isFresh: false);
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> || decoded['items'] is! List) {
        return (items: const [], isFresh: false);
      }
      final savedAt =
          decoded['savedAt'] is num ? (decoded['savedAt'] as num).toInt() : 0;
      final fresh = savedAt > 0 &&
          DateTime.now().millisecondsSinceEpoch - savedAt <
              _genreDiskTtl.inMilliseconds;
      final items = (decoded['items'] as List)
          .whereType<Map<String, dynamic>>()
          .map(MangaTaxonomyItem.fromJson)
          .where((g) => g.slug.isNotEmpty && g.name.isNotEmpty)
          .toList();
      return (items: items, isFresh: fresh && items.isNotEmpty);
    } catch (_) {
      return (items: const [], isFresh: false);
    }
  }

  Future<void> saveCachedMangaGenres(List<MangaTaxonomyItem> items) async {
    if (items.isEmpty) return;
    await _prefs.setString(
      '${_genreCachePrefix}belloreaper',
      jsonEncode({
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'items': items.map((e) => e.toJson()).toList(),
      }),
    );
  }

  // --- Backup & Restore JSON ---
  String exportBackupJson() {
    final progressMap = loadEntryProgress();
    final payload = {
      'app': 'BelloNime',
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'bookmarks': loadBookmarks().map((e) => e.toJson()).toList(),
      'history': loadHistory().map((e) => e.toJson()).toList(),
      'entryProgress': {
        for (final e in progressMap.entries) e.key: e.value.toJson(),
      },
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Pulihkan bookmark & riwayat dari string JSON hasil export.
  /// Melempar [FormatException] jika format tidak valid.
  Future<({int bookmarks, int history})> importBackupJson(
    String rawJson, {
    bool merge = true,
  }) =>
      _enqueue(() => _importBackupJsonLocked(rawJson, merge: merge));

  Future<({int bookmarks, int history})> _importBackupJsonLocked(
    String rawJson, {
    bool merge = true,
  }) async {
    final decoded = jsonDecode(rawJson.trim());
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Format backup harus berupa objek JSON.');
    }

    final hasBm = decoded.containsKey('bookmarks');
    final hasHist = decoded.containsKey('history');
    if (!hasBm && !hasHist) {
      throw const FormatException(
          'File JSON tidak berisi data bookmarks atau history.');
    }

    // Validasi ketat sebelum menyentuh data lama: key yang ada tapi bukan
    // List (atau berisi item bukan objek) membatalkan seluruh import.
    List<Map<String, dynamic>> strictList(String key) {
      if (!decoded.containsKey(key)) return const [];
      final value = decoded[key];
      if (value is! List) {
        throw FormatException('Data "$key" pada backup harus berupa daftar.');
      }
      final items = <Map<String, dynamic>>[];
      for (final item in value) {
        if (item is! Map<String, dynamic>) {
          throw FormatException('Item "$key" pada backup tidak valid.');
        }
        items.add(item);
      }
      return items;
    }

    final rawBm = strictList('bookmarks');
    final rawHist = strictList('history');
    if (decoded.containsKey('entryProgress') &&
        decoded['entryProgress'] is! Map) {
      throw const FormatException(
        'Data "entryProgress" pada backup harus berupa objek.',
      );
    }

    final incomingBm =
        rawBm.map(BookmarkItem.fromJson).whereType<BookmarkItem>().toList();
    if (incomingBm.length != rawBm.length) {
      throw const FormatException(
        'Sebagian bookmark pada backup tidak valid, import dibatalkan.',
      );
    }

    final incomingHist =
        rawHist.map(HistoryItem.fromJson).whereType<HistoryItem>().toList();
    if (incomingHist.length != rawHist.length) {
      throw const FormatException(
        'Sebagian riwayat pada backup tidak valid, import dibatalkan.',
      );
    }

    final List<BookmarkItem> finalBm;
    if (merge) {
      final map = <String, BookmarkItem>{};
      for (final b in [...loadBookmarks(), ...incomingBm]) {
        final key = '${b.source.id}::${b.mediaId}';
        final prev = map[key];
        if (prev == null || b.addedAt >= prev.addedAt) {
          map[key] = b;
        }
      }
      finalBm = map.values.toList()
        ..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    } else {
      final seen = <String>{};
      finalBm = [
        for (final b in incomingBm)
          if (seen.add('${b.source.id}::${b.mediaId}')) b,
      ];
    }

    final List<HistoryItem> finalHist;
    if (merge) {
      final map = <String, HistoryItem>{};
      for (final h in [...loadHistory(), ...incomingHist]) {
        final key = h.seriesId.isNotEmpty
            ? '${h.source.id}::${h.seriesId}'
            : '${h.source.id}::e::${h.entryId}';
        final prev = map[key];
        if (prev == null || h.watchedAt >= prev.watchedAt) {
          map[key] = h;
        }
      }
      finalHist = (map.values.toList()
            ..sort((a, b) => b.watchedAt.compareTo(a.watchedAt)))
          .take(AppConstants.maxHistoryItems)
          .toList();
    } else {
      final seen = <String>{};
      finalHist = [
        for (final h in incomingHist)
          if (seen.add(
            h.seriesId.isNotEmpty
                ? '${h.source.id}::${h.seriesId}'
                : '${h.source.id}::e::${h.entryId}',
          ))
            h,
      ].take(AppConstants.maxHistoryItems).toList();
    }

    // Parse entryProgress juga sebelum menulis apa pun.
    Map<String, EntryProgress>? incomingProg;
    if (decoded['entryProgress'] is Map) {
      incomingProg = <String, EntryProgress>{};
      for (final e in (decoded['entryProgress'] as Map).entries) {
        final parsed = EntryProgress.fromJson(e.value);
        if (parsed == null) {
          throw const FormatException(
            'Sebagian progress pada backup tidak valid, import dibatalkan.',
          );
        }
        incomingProg[e.key.toString()] = parsed;
      }
    }

    await saveBookmarks(finalBm);
    await _saveHistory(finalHist);

    if (incomingProg != null) {
      if (merge) {
        final mergedProg = Map<String, EntryProgress>.from(loadEntryProgress());
        for (final e in incomingProg.entries) {
          final prev = mergedProg[e.key];
          if (prev == null || e.value.updatedAt >= prev.updatedAt) {
            mergedProg[e.key] = e.value;
          }
        }
        await _saveEntryProgress(mergedProg);
      } else {
        await _saveEntryProgress(incomingProg);
      }
    }

    return (bookmarks: finalBm.length, history: finalHist.length);
  }
}
