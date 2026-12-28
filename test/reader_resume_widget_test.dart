import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bellonime/core/constants/app_constants.dart';
import 'package:bellonime/core/network/dio_clients.dart';
import 'package:bellonime/core/utils/reader_page_math.dart';
import 'package:bellonime/data/models/library_models.dart';
import 'package:bellonime/data/models/manga_models.dart';
import 'package:bellonime/data/repositories/library_repository.dart';
import 'package:bellonime/data/repositories/manga_repository.dart';
import 'package:bellonime/presentation/features/manga/manga_reader_screen.dart';
import 'package:bellonime/providers/app_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeMangaRepository extends MangaRepository {
  _FakeMangaRepository(this.chapter) : super(ApiClients());

  final ChapterDetail chapter;

  @override
  Future<ChapterDetail?> fetchChapterDetail(String chapterId) async => chapter;

  @override
  Future<MangaDetail?> fetchMangaDetail(
    String mangaId, {
    bool forceRefresh = false,
  }) async =>
      null;

  @override
  Future<ChapterDetail?> prefetchChapter(String chapterId) async => null;

  @override
  Future<List<ChapterItem>?> fetchAllChapters(
    String mangaId, {
    int maxPages = AppConstants.chapterMaxCursorPages,
    bool forceRefresh = false,
  }) async =>
      const [];
}

/// Chapter 40 halaman: 30 pertama pendek (rasio 2, tinggi 200 pada
/// lebar 400), 10 berikutnya sangat tinggi (rasio 0.1, tinggi 4000).
/// Estimasi extent ListView lazy dari item awal jauh di bawah extent
/// sebenarnya, sehingga lompatan resume ter-clamp.
ChapterDetail _chapter() => ChapterDetail(
      chapterId: 'ch-1',
      mangaId: 'manga-1',
      chapterNumber: '1',
      imageUrls: [
        for (var i = 0; i < 40; i++) 'https://example.invalid/page-$i.jpg',
      ],
    );

Map<int, double> _ratios() => {
      for (var i = 0; i < 40; i++) i: i < 30 ? 2.0 : 0.1,
    };

Future<LibraryRepository> _seededRepo(
  ReaderAnchor anchor, {
  bool withRatios = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = LibraryRepository(prefs);
  if (withRatios) {
    await repo.saveReaderAspectRatios('ch-1', _ratios(), totalPages: 40);
  }
  await repo.upsertEntryProgress(
    EntryProgress.keyOf(MediaSource.belloreaper, 'ch-1'),
    EntryProgress(
      position: anchor.page + 1,
      total: anchor.total,
      updatedAt: anchor.updatedAt,
      anchor: anchor,
    ),
  );
  return repo;
}

Future<void> _pumpReader(
  WidgetTester tester,
  LibraryRepository repo, {
  void Function()? onFrame,
  int frames = 20,
}) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        mangaRepositoryProvider
            .overrideWithValue(_FakeMangaRepository(_chapter())),
      ],
      child: const MaterialApp(
        home: MangaReaderScreen(
          chapterId: 'ch-1',
          initialMangaId: 'manga-1',
          initialMangaTitle: 'Komik',
        ),
      ),
    ),
  );
  // Pompa manual: placeholder halaman punya animasi tak berujung,
  // pumpAndSettle tidak akan pernah settle.
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    onFrame?.call();
  }
}

ScrollPosition _position(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable).first).position;

/// HTTP yang tidak pernah menjawab: resolve rasio menggantung sampai
/// anggaran penantian habis, seperti jaringan lambat di perangkat.
class _HangingHttpClient extends Fake implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      Completer<HttpClientRequest>().future;
}

class _HangingHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _HangingHttpClient();
}

void _hangHttp() {
  HttpOverrides.global = _HangingHttpOverrides();
  addTearDown(() => HttpOverrides.global = null);
}

void _ignoreImageErrors() {
  // Gambar halaman sengaja URL palsu: errorWidget yang tampil.
  // Exception image resource-nya bukan yang diuji di sini.
  final original = FlutterError.onError;
  FlutterError.onError = (details) {
    final message = details.exception.toString();
    if (message.contains('HTTP request failed') ||
        message.contains('ImageCacheManager') ||
        message.contains('cacheManager is ImageCacheManager')) {
      return;
    }
    original?.call(details);
  };
  addTearDown(() => FlutterError.onError = original);
}

void main() {
  testWidgets('resume jauh mendarat persis di offset anchor (extent pasti)',
      (tester) async {
    _ignoreImageErrors();
    const anchor = ReaderAnchor(
      page: 38,
      frac: 0.5,
      total: 40,
      seq: 5,
      updatedAt: 2000,
    );
    final repo = await _seededRepo(anchor);
    await _pumpReader(tester, repo);

    final layout = ReaderPageLayout.fromRatios(
      width: 400,
      total: 40,
      ratios: _ratios(),
    );
    final expected = layout.offsetForAnchor(anchor, viewportHeight: 800);
    expect(_position(tester).pixels, closeTo(expected, 2));
    // Pendaratan resume tidak menulis progress: anchor tersimpan
    // persis sama, gerbang simpan masih tertutup.
    final stored = repo.loadEntryProgress()[
        EntryProgress.keyOf(MediaSource.belloreaper, 'ch-1')];
    expect(jsonEncode(stored?.anchor?.toJson()), jsonEncode(anchor.toJson()));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('maxScrollExtent persis total halaman + footer - viewport',
      (tester) async {
    _ignoreImageErrors();
    const anchor = ReaderAnchor(
      page: 0,
      frac: 0,
      total: 40,
      seq: 1,
      updatedAt: 2000,
    );
    final repo = await _seededRepo(anchor);
    await _pumpReader(tester, repo);

    final layout = ReaderPageLayout.fromRatios(
      width: 400,
      total: 40,
      ratios: _ratios(),
    );
    // Lompat ke akhir supaya footer ter-layout dan bisa diukur.
    // Extent halaman persis sejak awal, bukan estimasi item awal:
    // maxScrollExtent minimal total halaman - viewport.
    expect(
      _position(tester).maxScrollExtent,
      greaterThanOrEqualTo(layout.totalHeight - 800),
    );
    _position(tester).jumpTo(_position(tester).maxScrollExtent);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // Footer sliver terpisah diukur saat mendekat; lompat sekali lagi
    // ke max yang kini memuat tinggi footer.
    _position(tester).jumpTo(_position(tester).maxScrollExtent);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final footerFinder = find.textContaining('Selesai membaca');
    expect(footerFinder, findsOneWidget);
    // Tinggi footer terukur dari render box leluhur terdekat yang
    // memuat margin bawah 84: ukur lewat posisi akhir konten.
    final pos = _position(tester);
    expect(pos.maxScrollExtent, greaterThan(layout.totalHeight - 800));
    // Extent pasti: sesudah footer ter-layout, maxScrollExtent tidak
    // berubah lagi oleh estimasi item yang baru terlihat.
    final before = pos.maxScrollExtent;
    pos.jumpTo(0);
    await tester.pump();
    pos.jumpTo(pos.maxScrollExtent);
    await tester.pump();
    expect(pos.maxScrollExtent, before);
  });

  testWidgets('rasio cache: tanpa overlay, banner hanya sesudah terverifikasi',
      (tester) async {
    _ignoreImageErrors();
    const anchor = ReaderAnchor(
      page: 38,
      frac: 0.5,
      total: 40,
      seq: 5,
      updatedAt: 2000,
    );
    final repo = await _seededRepo(anchor);
    var overlaySeen = false;
    await _pumpReader(tester, repo, onFrame: () {
      if (find.textContaining('Menyiapkan halaman').evaluate().isNotEmpty) {
        overlaySeen = true;
      }
    });
    expect(overlaySeen, isFalse);
    expect(find.text('Kembali ke halaman 39'), findsOneWidget);
    expect(find.textContaining('Melanjutkan dari halaman'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
      'rasio hilang: overlay berprogres terukur, anggaran habis '
      'mendarat estimasi, banner jujur', (tester) async {
    _ignoreImageErrors();
    _hangHttp();
    const anchor = ReaderAnchor(
      page: 10,
      frac: 0.5,
      total: 40,
      seq: 5,
      updatedAt: 2000,
    );
    final repo = await _seededRepo(anchor, withRatios: false);
    final overlayTexts = <String>[];
    await _pumpReader(tester, repo, frames: 60, onFrame: () {
      for (final element
          in find.textContaining('Menyiapkan halaman').evaluate()) {
        overlayTexts.add((element.widget as Text).data ?? '');
      }
    });
    // Progres terukur (x/y) pernah tampil selama menunggu.
    expect(
      overlayTexts.any((t) => RegExp(r'\(\d+/11\)').hasMatch(t)),
      isTrue,
      reason: 'overlay texts: $overlayTexts',
    );
    // Rasio gagal diambil (URL palsu): mendarat estimasi, banner
    // tidak mengklaim pasti.
    expect(find.text('Menuju sekitar halaman 11'), findsOneWidget);
    expect(find.text('Kembali ke halaman 11'), findsNothing);
    // Anchor asli tidak ditimpa pendaratan estimasi.
    final stored = repo.loadEntryProgress()[
        EntryProgress.keyOf(MediaSource.belloreaper, 'ch-1')];
    expect(stored?.anchor, anchor);
    // Kuras timer timeout rasio (10 dtk) dan banner.
    await tester.pump(const Duration(seconds: 90));
  });

  testWidgets('sentuhan pada overlay tidak mengubah hasil akhir',
      (tester) async {
    _ignoreImageErrors();
    _hangHttp();
    const anchor = ReaderAnchor(
      page: 38,
      frac: 0.5,
      total: 40,
      seq: 5,
      updatedAt: 2000,
    );
    final repo = await _seededRepo(anchor, withRatios: false);
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          mangaRepositoryProvider
              .overrideWithValue(_FakeMangaRepository(_chapter())),
        ],
        child: const MaterialApp(
          home: MangaReaderScreen(
            chapterId: 'ch-1',
            initialMangaId: 'manga-1',
            initialMangaTitle: 'Komik',
          ),
        ),
      ),
    );
    // Tunggu overlay muncul, lalu sentuh tengah layar.
    var tapped = false;
    for (var i = 0; i < 40 && !tapped; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      if (find.textContaining('Menyiapkan halaman').evaluate().isNotEmpty) {
        await tester.tapAt(const Offset(200, 400));
        tapped = true;
      }
    }
    expect(tapped, isTrue, reason: 'overlay tidak pernah muncul');
    await tester.pump(const Duration(milliseconds: 16));
    // Sentuhan bukan pembatal: penantian berlanjut.
    expect(find.textContaining('Menyiapkan halaman'), findsOneWidget);
    // Tombol eksplisit mengakhiri penantian: mendarat estimasi.
    await tester.tap(find.text('Lompat sekarang'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.textContaining('Menyiapkan halaman'), findsNothing);
    expect(find.text('Menuju sekitar halaman 39'), findsOneWidget);
    final stored = repo.loadEntryProgress()[
        EntryProgress.keyOf(MediaSource.belloreaper, 'ch-1')];
    expect(stored?.anchor, anchor);
    await tester.pump(const Duration(seconds: 90));
  });

  testWidgets('anchor legacy ter-upgrade sesudah pendaratan terverifikasi',
      (tester) async {
    _ignoreImageErrors();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = LibraryRepository(prefs);
    await repo.saveReaderAspectRatios('ch-1', _ratios(), totalPages: 40);
    // Progress lama tanpa anchor: halaman 11 (1-based).
    await repo.upsertEntryProgress(
      EntryProgress.keyOf(MediaSource.belloreaper, 'ch-1'),
      const EntryProgress(position: 11, total: 40, updatedAt: 1000),
    );
    await _pumpReader(tester, repo);
    expect(find.text('Kembali ke halaman 11'), findsOneWidget);
    final stored = repo.loadEntryProgress()[
        EntryProgress.keyOf(MediaSource.belloreaper, 'ch-1')];
    expect(stored?.anchor?.page, 10);
    expect(stored?.anchor?.frac, closeTo(0, 0.01));
    expect(stored?.anchor?.seq, greaterThan(0));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
      'total halaman berubah: migrasi anchor persisten sesudah '
      'pendaratan terverifikasi', (tester) async {
    _ignoreImageErrors();
    // Anchor lama total 30 seq 5, chapter sekarang 40 halaman.
    // Anchor diturunkan jadi legacy halaman sama frac 0 total 40,
    // tetapi seq lama membuatnya bukan legacy (isLegacy hanya
    // seq 0) dan total turunannya sudah sama total baru, jadi
    // syarat upgrade lama tidak pernah menulis: anchor total 30
    // tetap tersimpan dan penurunan berulang tiap kunjungan.
    const anchor = ReaderAnchor(
      page: 10,
      frac: 0.42,
      total: 30,
      seq: 5,
      updatedAt: 2000,
    );
    final repo = await _seededRepo(anchor);
    await _pumpReader(tester, repo);
    expect(find.text('Kembali ke halaman 11'), findsOneWidget);
    final stored = repo.loadEntryProgress()[
        EntryProgress.keyOf(MediaSource.belloreaper, 'ch-1')];
    expect(stored?.anchor?.total, 40);
    expect(stored?.anchor?.page, 10);
    expect(stored?.anchor?.frac, closeTo(0, 0.01));
    expect(stored?.anchor?.seq, greaterThan(5));
    expect(stored?.total, 40);
    await tester.pump(const Duration(seconds: 3));
  });
}
