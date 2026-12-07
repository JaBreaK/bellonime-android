import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/constants/app_constants.dart';
import '../models/library_models.dart';

class LibraryRepository {
  LibraryRepository(this._prefs);

  final SharedPreferences _prefs;

  static const String _bookmarksKey = 'bellonime_bookmarks_v1';
  static const String _historyKey = 'bellonime_history_v1';
  static const String _recentSearchKey = 'bellonime_recent_searches_v1';
  static const String _lastSourceKey = 'bellonime_last_source_v1';
  static const String _readerModeKey = 'bellonime_reader_mode_v1';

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

  Future<List<HistoryItem>> upsertHistory(HistoryItem item) async {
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

    // Pertahankan lastPageIndex jika entryId sama dan pembaruan hanya update judul/cover
    final merged = item.copyWith(
      lastPageIndex: item.lastPageIndex ?? previousSameEntry?.lastPageIndex,
      totalPages: item.totalPages ?? previousSameEntry?.totalPages,
    );

    final updated = [merged, ...filtered].take(AppConstants.maxHistoryItems).toList();
    await _saveHistory(updated);
    return updated;
  }

  Future<List<HistoryItem>> updateMangaPageProgress({
    required String chapterId,
    required int pageIndex,
    required int totalPages,
  }) async {
    final current = loadHistory();
    final idx = current.indexWhere(
      (h) => h.source == MediaSource.belloreaper && h.entryId == chapterId,
    );
    if (idx == -1) return current;

    final updated = List<HistoryItem>.from(current);
    updated[idx] = updated[idx].copyWith(
      lastPageIndex: pageIndex,
      totalPages: totalPages,
    );
    await _saveHistory(updated);
    return updated;
  }

  Future<List<HistoryItem>> removeHistory(HistoryItem item) async {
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

  Future<void> clearHistory() async {
    await _prefs.remove(_historyKey);
  }

  Future<void> _saveHistory(List<HistoryItem> items) async {
    await _prefs.setString(_historyKey, jsonEncode(items.map((e) => e.toJson()).toList()));
  }

  // --- Recent Searches ---
  List<String> loadRecentSearches() {
    final raw = _prefs.getStringList(_recentSearchKey);
    if (raw == null) return const [];
    return raw.where((s) => s.trim().isNotEmpty).take(AppConstants.maxRecentSearches).toList();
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
      MediaSource.fromId(_prefs.getString(_lastSourceKey)) ?? MediaSource.samehadaku;

  Future<void> saveLastSource(MediaSource source) async {
    await _prefs.setString(_lastSourceKey, source.id);
  }

  ReaderMode loadReaderMode() => ReaderMode.fromId(_prefs.getString(_readerModeKey));

  Future<void> saveReaderMode(ReaderMode mode) async {
    await _prefs.setString(_readerModeKey, mode.name);
  }
}
