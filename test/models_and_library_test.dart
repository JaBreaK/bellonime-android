import 'package:bellonime/core/constants/app_constants.dart';
import 'package:bellonime/data/models/anime_models.dart';
import 'package:bellonime/data/models/library_models.dart';
import 'package:bellonime/data/models/manga_models.dart';
import 'package:bellonime/data/models/settings_models.dart';
import 'package:bellonime/data/repositories/library_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Anime models JSON parsing', () {
    test('parses AnimeItem and detects episode links', () {
      final item = AnimeItem.fromJson({
        'title': 'Solo Leveling S2',
        'animeId': 'solo-leveling-s2-episode-12',
        'poster': 'https://i0.wp.com/cdn.example.com/sl.jpg',
        'episodes': 'EP 12',
        'score': {'value': '★ 8.9'},
        'rank': 1,
      });

      expect(item.title, 'Solo Leveling S2');
      expect(item.poster, 'https://cdn.example.com/sl.jpg');
      expect(item.isEpisodeLink, isTrue);
      expect(item.isBatchLink, isFalse);
      expect(item.topLeftBadgeLabel, 'EP 12');
      expect(item.score, '★ 8.9');
      expect(item.rank, 1);

      final batchItem = AnimeItem.fromJson({
        'title': 'One Piece [BATCH] Part 2',
        'animeId': 'one-piece-batch-part-2',
        'poster': '',
        'type': 'TV',
      });
      expect(batchItem.isBatchLink, isTrue);
      expect(batchItem.isEpisodeLink, isFalse);
      expect(batchItem.topLeftBadgeLabel, 'BATCH');

      final epsTypeItem = AnimeItem.fromJson({
        'title': 'One Piece Episode 1180',
        'animeId': 'one-piece-episode-1180',
        'poster': '',
        'type': 'Eps 1180',
      });
      expect(epsTypeItem.topLeftBadgeLabel, 'EP 1180');
    });

    test('parses AnimeDetail subtitle deduplication and firstEpisode', () {
      final detail = AnimeDetail.fromJson({
        'title': 'Sousou no Frieren',
        'english': "Frieren: Beyond Journey's End",
        'japanese': '葬送のフリーレン',
        'poster': 'https://cdn.example.com/frieren.jpg',
        'synopsis': {
          'paragraphs': ['Sinopsis: Setelah mengalahkan Raja Iblis.'],
        },
        'batchList': [
          {'batchId': 'frieren-batch-1'},
        ],
        'episodeList': [
          {'title': 'Episode 28', 'episodeId': 'frieren-ep-28'},
          {'title': 'Episode 1', 'episodeId': 'frieren-ep-1'},
          {'title': 'Episode 14', 'episodeId': 'frieren-ep-14'},
        ],
      });

      expect(detail.displayTitle, 'Sousou no Frieren');
      expect(detail.subtitle, "Frieren: Beyond Journey's End · 葬送のフリーレン");
      expect(detail.synopsisParagraphs, ['Setelah mengalahkan Raja Iblis.']);
      expect(detail.batchId, 'frieren-batch-1');
      expect(detail.firstEpisode?.episodeId, 'frieren-ep-1');
      expect(detail.latestEpisode?.episodeId, 'frieren-ep-28');
    });

    test('parses EpisodeDetail with servers, downloads and seriesTitle', () {
      final ep = EpisodeDetail.fromJson({
        'title': 'Jujutsu Kaisen Episode 23 Subtitle Indonesia',
        'animeId': 'jjk-s2',
        'defaultStreamingUrl': 'no iframe found',
        'server': {
          'qualities': [
            {
              'title': '720p',
              'serverList': [
                {'title': 'Blogspot 720p', 'serverId': 'srv-720-1'},
              ],
            },
          ],
        },
        'downloadUrl': {
          'formats': [
            {
              'title': 'MKV',
              'qualities': [
                {
                  'title': '720p',
                  'size': '145 MB',
                  'urls': [
                    {'title': 'Pixeldrain', 'url': 'https://pixeldrain.com/u/abc'},
                  ],
                },
              ],
            },
          ],
        },
        'nextEpisode': {'episodeId': 'jjk-ep-24'},
      });

      expect(ep.seriesTitle, 'Jujutsu Kaisen');
      expect(ep.defaultStreamingUrl, '');
      expect(ep.qualities.length, 1);
      expect(ep.downloadData?.isNotEmpty, isTrue);
      expect(ep.nextEpisodeId, 'jjk-ep-24');
    });
  });

  group('Shinigami v1 Manga models JSON parsing', () {
    test('prefers cover_portrait_url and parses taxonomy format', () {
      final manga = MangaItem.fromJson({
        'manga_id': 'uuid-123',
        'title': 'Omniscient Reader',
        'cover_portrait_url': 'https://cdn.shinigami.gg/portrait.webp',
        'cover_image_url': 'https://cdn.shinigami.gg/fallback.webp',
        'latest_chapter_number': 240.0,
        'user_rate': 9.4,
        'release_year': 2020,
        'taxonomy': {
          'Format': [
            {'name': 'Manhwa', 'slug': 'manhwa'},
          ],
        },
      });

      expect(manga.coverUrl, 'https://cdn.shinigami.gg/portrait.webp');
      expect(manga.latestChapterNumber, '240');
      expect(manga.formattedRate, '9.4');
      expect(manga.format, 'Manhwa');
      expect(manga.hasExplicitFormat, isTrue);

      final heroManga = MangaItem.fromJson({
        'manga_id': 'uuid-456',
        'title': 'Hero Without Taxonomy',
        'cover_portrait_url': 'https://cdn.shinigami.gg/h.webp',
      });
      expect(heroManga.hasExplicitFormat, isFalse);
    });

    test('builds ChapterDetail full CDN image URLs cleanly', () {
      final ch = ChapterDetail.fromJson({
        'chapter_id': 'ch-10',
        'manga_id': 'm-1',
        'chapter_number': 10.0,
        'base_url': 'https://cdn.shinigami.gg/',
        'chapter': {
          'path': 'chapters/m-1/10',
          'data': ['001.webp', '002.webp'],
        },
        'prev_chapter_id': 'ch-9',
        'prev_chapter_number': 9,
        'next_chapter_id': 'ch-11',
        'next_chapter_number': 11,
      });

      expect(ch.imageUrls, [
        'https://cdn.shinigami.gg/chapters/m-1/10/001.webp',
        'https://cdn.shinigami.gg/chapters/m-1/10/002.webp',
      ]);
      expect(ch.prevChapterId, 'ch-9');
      expect(ch.nextChapterId, 'ch-11');
      expect(ch.hudSubtitle, 'Chapter 10');

      const titledCh = ChapterDetail(
        chapterId: 'ch-1',
        mangaId: 'm-1',
        chapterNumber: '1',
        chapterTitle: 'Hari Ini Aku Membunuh Atasanku',
        imageUrls: [],
      );
      expect(titledCh.hudSubtitle, 'Ch. 1 · Hari Ini Aku Membunuh Atasanku');
    });

    test('parses cursor pagination meta', () {
      final meta = ChapterCursorMeta.fromJson({
        'limit': 2000,
        'has_next': true,
        'next_cursor': 'cur_abc123',
      });
      expect(meta.limit, 2000);
      expect(meta.hasNext, isTrue);
      expect(meta.nextCursor, 'cur_abc123');
    });
  });

  group('LibraryRepository persistence & deduplication', () {
    late LibraryRepository repo;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      repo = LibraryRepository(prefs);
    });

    test('deduplicates history to 1 latest entry per series', () async {
      await repo.upsertHistory(
        const HistoryItem(
          entryId: 'ep-1',
          entryTitle: 'Episode 1',
          seriesId: 'naruto',
          seriesTitle: 'Naruto',
          poster: 'https://img/1.jpg',
          source: MediaSource.samehadaku,
          watchedAt: 1000,
        ),
      );
      final afterSecond = await repo.upsertHistory(
        const HistoryItem(
          entryId: 'ep-2',
          entryTitle: 'Episode 2',
          seriesId: 'naruto',
          seriesTitle: 'Naruto',
          poster: 'https://img/1.jpg',
          source: MediaSource.samehadaku,
          watchedAt: 2000,
        ),
      );

      expect(afterSecond.length, 1);
      expect(afterSecond.first.entryId, 'ep-2');
    });

    test('preserves lastPageIndex when updating manga title & cover in place', () async {
      await repo.upsertHistory(
        const HistoryItem(
          entryId: 'ch-50',
          entryTitle: 'Ch. 50',
          seriesId: 'manga-abc',
          seriesTitle: 'Komik',
          poster: '',
          source: MediaSource.belloreaper,
          watchedAt: 1000,
          lastPageIndex: 14,
          totalPages: 32,
        ),
      );

      // Update background metadata tanpa mengirim lastPageIndex
      final updated = await repo.upsertHistory(
        const HistoryItem(
          entryId: 'ch-50',
          entryTitle: 'Ch. 50',
          seriesId: 'manga-abc',
          seriesTitle: 'Solo Leveling',
          poster: 'https://cdn.shinigami.gg/cover.webp',
          source: MediaSource.belloreaper,
          watchedAt: 1050,
          totalPages: 32,
        ),
      );

      expect(updated.length, 1);
      expect(updated.first.seriesTitle, 'Solo Leveling');
      expect(updated.first.poster, 'https://cdn.shinigami.gg/cover.webp');
      expect(updated.first.lastPageIndex, 14);
      expect(updated.first.totalPages, 32);

      // Update progress halaman
      final progressed = await repo.updateMangaPageProgress(
        chapterId: 'ch-50',
        pageIndex: 20,
        totalPages: 32,
      );
      expect(progressed.first.lastPageIndex, 20);
    });

    test('persists anime video playback timestamp & preserves on reopen', () async {
      await repo.upsertHistory(
        const HistoryItem(
          entryId: 'ep-10',
          entryTitle: 'Episode 10',
          seriesId: 'kusuriya-s3',
          seriesTitle: 'Kusuriya S3',
          poster: 'https://img/k.jpg',
          source: MediaSource.samehadaku,
          watchedAt: 1000,
        ),
      );

      final saved = await repo.updateAnimePlaybackProgress(
        source: MediaSource.samehadaku,
        episodeId: 'ep-10',
        positionSeconds: 754,
        durationSeconds: 1440,
      );
      expect(saved.first.lastPositionSeconds, 754);
      expect(saved.first.totalDurationSeconds, 1440);
      expect(saved.first.hasResumableVideoProgress, isTrue);
      expect(saved.first.isVideoCompleted, isFalse);

      // Saat episode dibuka ulang (upsert tanpa position), detik tetap terjaga
      final reopened = await repo.upsertHistory(
        const HistoryItem(
          entryId: 'ep-10',
          entryTitle: 'Episode 10',
          seriesId: 'kusuriya-s3',
          seriesTitle: 'Kusuriya S3',
          poster: 'https://img/k.jpg',
          source: MediaSource.samehadaku,
          watchedAt: 2000,
        ),
      );
      expect(reopened.first.lastPositionSeconds, 754);

      // Saat >= 93% ditonton, ditandai selesai
      final finished = await repo.updateAnimePlaybackProgress(
        source: MediaSource.samehadaku,
        episodeId: 'ep-10',
        positionSeconds: 1380,
        durationSeconds: 1440,
      );
      expect(finished.first.isVideoCompleted, isTrue);
      expect(finished.first.hasResumableVideoProgress, isFalse);
    });

    test('stores recent searches deduplicated and capped at 6 items', () async {
      for (var i = 1; i <= 8; i++) {
        await repo.saveRecentSearch('query $i');
      }
      await repo.saveRecentSearch('QUERY 4');
      final recent = repo.loadRecentSearches();

      expect(recent.length, AppConstants.maxRecentSearches);
      expect(recent.first, 'QUERY 4');
    });

    test('persists last source and reader mode preferences', () async {
      expect(repo.loadLastSource(), MediaSource.samehadaku);
      expect(repo.loadReaderMode(), ReaderMode.webtoon);

      await repo.saveLastSource(MediaSource.belloreaper);
      await repo.saveReaderMode(ReaderMode.paged);

      expect(repo.loadLastSource(), MediaSource.belloreaper);
      expect(repo.loadReaderMode(), ReaderMode.paged);
    });

    test('persists AppSettings cleanly', () async {
      expect(repo.loadSettings().startPage, StartPage.portal);
      expect(repo.loadSettings().preferredQuality, '1080p');
      expect(repo.loadSettings().autoCheckUpdates, isTrue);
      expect(repo.loadSettings().notificationsEnabled, isTrue);
      expect(GridDensity.two.resolveColumns(390), 2);
      expect(GridDensity.three.resolveColumns(390), 3);

      const custom = AppSettings(
        startPage: StartPage.home,
        defaultSource: MediaSource.belloreaper,
        gridDensity: GridDensity.three,
        hapticsEnabled: false,
        ambientGlowEnabled: false,
        wakelockEnabled: false,
        adBlockEnabled: false,
        autoCheckUpdates: false,
        notificationsEnabled: false,
        preferredQuality: '720p',
      );
      await repo.saveSettings(custom);
      final loaded = repo.loadSettings();

      expect(loaded.startPage, StartPage.home);
      expect(loaded.defaultSource, MediaSource.belloreaper);
      expect(loaded.gridDensity, GridDensity.three);
      expect(loaded.hapticsEnabled, isFalse);
      expect(loaded.ambientGlowEnabled, isFalse);
      expect(loaded.wakelockEnabled, isFalse);
      expect(loaded.adBlockEnabled, isFalse);
      expect(loaded.autoCheckUpdates, isFalse);
      expect(loaded.notificationsEnabled, isFalse);
      expect(loaded.preferredQuality, '720p');
    });

    test('persists per-episode & per-chapter EntryProgress across series entries', () async {
      await repo.upsertHistory(
        const HistoryItem(
          entryId: 'ep-1',
          entryTitle: 'Episode 1',
          seriesId: 'frieren',
          seriesTitle: 'Frieren',
          poster: '',
          source: MediaSource.samehadaku,
          watchedAt: 1000,
        ),
      );
      await repo.updateAnimePlaybackProgress(
        source: MediaSource.samehadaku,
        episodeId: 'ep-1',
        positionSeconds: 1380,
        durationSeconds: 1440,
      );
      // Lanjut ke Episode 2 (menimpa entri riwayat seri, tapi progress Ep 1 tetap tersimpan)
      await repo.upsertHistory(
        const HistoryItem(
          entryId: 'ep-2',
          entryTitle: 'Episode 2',
          seriesId: 'frieren',
          seriesTitle: 'Frieren',
          poster: '',
          source: MediaSource.samehadaku,
          watchedAt: 2000,
        ),
      );
      await repo.updateAnimePlaybackProgress(
        source: MediaSource.samehadaku,
        episodeId: 'ep-2',
        positionSeconds: 420,
        durationSeconds: 1440,
      );
      await repo.updateMangaPageProgress(
        chapterId: 'ch-12',
        pageIndex: 8,
        totalPages: 19,
      );

      final prog = repo.loadEntryProgress();
      final ep1 = prog[EntryProgress.keyOf(MediaSource.samehadaku, 'ep-1')];
      final ep2 = prog[EntryProgress.keyOf(MediaSource.samehadaku, 'ep-2')];
      final ch12 = prog[EntryProgress.keyOf(MediaSource.belloreaper, 'ch-12')];

      expect(ep1?.isAnimeCompleted, isTrue);
      expect(ep2?.position, 420);
      expect(ep2?.isAnimeCompleted, isFalse);
      expect(ch12?.position, 9);
      expect(ch12?.total, 19);
      expect(ch12?.isMangaCompleted, isFalse);

      await repo.clearHistory();
      expect(repo.loadEntryProgress(), isEmpty);
    });

    test('persists AppNotificationItem inbox & bookmark snapshots', () async {
      const items = [
        AppNotificationItem(
          id: 'update::1.5.0',
          type: 'appUpdate',
          title: 'Pembaruan BelloNime v1.5.0',
          body: 'Versi baru tersedia.',
          seriesId: '1.5.0',
          createdAt: 123456,
        ),
        AppNotificationItem(
          id: 'ep::samehadaku::ep-99',
          type: 'episode',
          title: 'Episode Baru · Frieren',
          body: 'Episode 99 sudah tersedia.',
          source: MediaSource.samehadaku,
          seriesId: 'frieren',
          entryId: 'ep-99',
          createdAt: 123457,
          read: true,
        ),
      ];
      await repo.saveNotifications(items);
      await repo.saveNotifSnapshots({'samehadaku::frieren': 'ep-99'});
      await repo.saveNotifiedAppVersion('1.5.0');

      final loaded = repo.loadNotifications();
      expect(loaded.length, 2);
      expect(loaded.first.type, 'appUpdate');
      expect(loaded.first.read, isFalse);
      expect(loaded.last.source, MediaSource.samehadaku);
      expect(loaded.last.read, isTrue);
      expect(repo.loadNotifSnapshots()['samehadaku::frieren'], 'ep-99');
      expect(repo.loadNotifiedAppVersion(), '1.5.0');
    });

    test('exports and imports JSON collection backup with merge & overwrite', () async {
      await repo.saveBookmarks(const [
        BookmarkItem(
          mediaId: 'frieren',
          title: 'Frieren',
          poster: 'https://img/f.jpg',
          source: MediaSource.samehadaku,
          addedAt: 1000,
        ),
      ]);
      await repo.upsertHistory(const HistoryItem(
        entryId: 'ch-5',
        entryTitle: 'Ch. 5',
        seriesId: 'orv',
        seriesTitle: 'ORV',
        poster: 'https://img/o.jpg',
        source: MediaSource.belloreaper,
        watchedAt: 2000,
        lastPageIndex: 8,
        totalPages: 24,
      ));

      final exported = repo.exportBackupJson();

      // Tambah bookmark lokal baru lalu restore mode merge
      await repo.saveBookmarks(const [
        BookmarkItem(
          mediaId: 'one-piece',
          title: 'One Piece',
          poster: 'https://img/op.jpg',
          source: MediaSource.otakudesu,
          addedAt: 3000,
        ),
      ]);
      await repo.clearHistory();

      final merged = await repo.importBackupJson(exported, merge: true);
      expect(merged.bookmarks, 2);
      expect(merged.history, 1);
      expect(repo.loadHistory().first.lastPageIndex, 8);

      // Restore mode overwrite
      final overwritten = await repo.importBackupJson(exported, merge: false);
      expect(overwritten.bookmarks, 1);
      expect(repo.loadBookmarks().first.mediaId, 'frieren');

      // Invalid JSON melempar FormatException
      expect(
        () => repo.importBackupJson('{"foo":"bar"}'),
        throwsFormatException,
      );
    });

    test('persists HomeDiskSnapshot, genre caches, and bookmark check throttle', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await repo.saveHomeSnapshot(
        MediaSource.samehadaku,
        HomeDiskSnapshot(
          carouselAnime: const [
            AnimeItem(
              title: 'Frieren',
              animeId: 'frieren',
              poster: 'https://img/f.jpg',
              rank: 1,
              score: '9.15',
            ),
          ],
          feedAnime: const [
            AnimeItem(
              title: 'Frieren',
              animeId: 'frieren',
              episodeId: 'frieren-episode-28',
              poster: 'https://img/f.jpg',
              episodes: '28',
            ),
          ],
          feedHasNext: true,
          savedAt: now,
        ),
      );
      final shSnap = repo.loadHomeSnapshot(MediaSource.samehadaku);
      expect(shSnap, isNotNull);
      expect(shSnap!.carouselAnime.first.rank, 1);
      expect(shSnap.feedAnime.first.episodeId, 'frieren-episode-28');
      expect(shSnap.feedHasNext, isTrue);

      await repo.saveHomeSnapshot(
        MediaSource.belloreaper,
        HomeDiskSnapshot(
          carouselManga: const [
            MangaItem(
              mangaId: 'm-1',
              title: 'ORV',
              coverUrl: 'https://cdn.shinigami.gg/orv.webp',
              format: 'Manhwa',
              hasExplicitFormat: true,
              userRate: 9.5,
            ),
          ],
          feedManga: const [
            MangaItem(
              mangaId: 'm-2',
              title: 'Solo Leveling',
              coverUrl: 'https://cdn.shinigami.gg/sl.webp',
              latestChapterNumber: '200',
            ),
          ],
          feedHasNext: true,
          savedAt: now,
        ),
      );
      final brSnap = repo.loadHomeSnapshot(MediaSource.belloreaper);
      expect(brSnap, isNotNull);
      expect(brSnap!.carouselManga.first.hasExplicitFormat, isTrue);
      expect(brSnap.carouselManga.first.format, 'Manhwa');
      expect(brSnap.feedManga.first.latestChapterNumber, '200');

      await repo.saveCachedAnimeGenres(MediaSource.samehadaku, const [
        GenreItem(title: 'Action', genreId: 'action'),
        GenreItem(title: 'Isekai', genreId: 'isekai'),
      ]);
      final cachedAnimeGenres =
          repo.loadCachedAnimeGenres(MediaSource.samehadaku);
      expect(cachedAnimeGenres.isFresh, isTrue);
      expect(cachedAnimeGenres.items.length, 2);

      await repo.saveCachedMangaGenres(const [
        MangaTaxonomyItem(name: 'Murim', slug: 'murim'),
      ]);
      final cachedMangaGenres = repo.loadCachedMangaGenres();
      expect(cachedMangaGenres.isFresh, isTrue);
      expect(cachedMangaGenres.items.first.slug, 'murim');

      expect(repo.loadLastBookmarkCheckAt(), 0);
      await repo.saveLastBookmarkCheckAt(now);
      expect(repo.loadLastBookmarkCheckAt(), now);
    });

    test('reader aspect ratios round-trip per chapter', () async {
      await repo.saveReaderAspectRatios(
        'ch-1',
        {0: 0.5, 1: 0.25, 14: 0.8},
        totalPages: 34,
      );
      final loaded = repo.loadReaderAspectRatios('ch-1', totalPages: 34);
      expect(loaded, {0: 0.5, 1: 0.25, 14: 0.8});
      expect(repo.loadReaderAspectRatios('ch-lain', totalPages: 34), isEmpty);
    });

    test('reader aspect ratios discarded when page count changed', () async {
      await repo.saveReaderAspectRatios('ch-1', {0: 0.5}, totalPages: 34);
      expect(repo.loadReaderAspectRatios('ch-1', totalPages: 35), isEmpty);
    });

    test('reader aspect ratios ignore invalid entries', () async {
      await repo.saveReaderAspectRatios(
        'ch-1',
        {0: 0.5, 1: 0, 2: -1, 99: 0.7},
        totalPages: 34,
      );
      expect(repo.loadReaderAspectRatios('ch-1', totalPages: 34), {0: 0.5});
    });

    test('reader aspect ratio cache capped to newest chapters', () async {
      for (var i = 0;
          i < LibraryRepository.maxReaderRatioChapters + 3;
          i++) {
        await repo.saveReaderAspectRatios('ch-$i', {0: 0.5}, totalPages: 10);
      }
      // Tiga chapter tertua terbuang, yang terbaru tetap ada.
      expect(repo.loadReaderAspectRatios('ch-0', totalPages: 10), isEmpty);
      expect(repo.loadReaderAspectRatios('ch-2', totalPages: 10), isEmpty);
      expect(
        repo.loadReaderAspectRatios(
          'ch-${LibraryRepository.maxReaderRatioChapters + 2}',
          totalPages: 10,
        ),
        {0: 0.5},
      );
    });
  });
}
