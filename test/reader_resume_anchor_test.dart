import 'dart:convert';

import 'package:bellonime/core/constants/app_constants.dart';
import 'package:bellonime/core/utils/reader_page_math.dart';
import 'package:bellonime/data/models/library_models.dart';
import 'package:bellonime/data/repositories/library_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Regresi resume reader berbasis anchor.
///
/// Bukti masalah di basis de62b9d (test yang sama gagal sebelum
/// perbaikan): ratchet halaman pendek 1 -> 4 dalam 3 siklus
/// keluar-masuk, jalur riwayat menimpa progress 21 -> 11, tulisan
/// basi menimpa 11 -> 4.
void main() {
  group('anchor simetris garis probe', () {
    // Viewport 800, garis probe 28% = 224. Halaman 1..3 pendek
    // (150 < 224): definisi lama (simpan probe, resume tepi atas)
    // ter-ratchet naik tiap siklus.
    final layout = ReaderPageLayout(
      width: 400,
      heights: const [1000, 150, 150, 150, 1000],
    );
    const viewportHeight = 800.0;

    test('halaman pendek tidak ratchet: siklus resume stabil', () {
      var anchor = const ReaderAnchor(
        page: 1,
        frac: 0.5,
        total: 5,
        seq: 1,
        updatedAt: 1000,
      );
      for (var cycle = 0; cycle < 3; cycle++) {
        final offset =
            layout.offsetForAnchor(anchor, viewportHeight: viewportHeight);
        anchor = layout.anchorAtProbe(
          scrollOffset: offset,
          viewportHeight: viewportHeight,
          seq: anchor.seq + 1,
          updatedAt: 1000 + cycle,
        );
        expect(anchor.page, 1);
        expect(anchor.frac, closeTo(0.5, 0.0001));
      }
    });

    test('anchor legacy frac 0 halaman pendek juga stabil', () {
      const legacy = ReaderAnchor.legacy(page: 1, total: 5);
      final offset =
          layout.offsetForAnchor(legacy, viewportHeight: viewportHeight);
      final captured = layout.anchorAtProbe(
        scrollOffset: offset,
        viewportHeight: viewportHeight,
        seq: 1,
        updatedAt: 1000,
      );
      expect(captured.page, 1);
      expect(captured.frac, closeTo(0, 0.0001));
    });

    test('halaman tinggi: fraksi tengah kembali ke posisi layar sama', () {
      const anchor = ReaderAnchor(
        page: 4,
        frac: 0.6,
        total: 5,
        seq: 3,
        updatedAt: 1000,
      );
      final offset =
          layout.offsetForAnchor(anchor, viewportHeight: viewportHeight);
      final captured = layout.anchorAtProbe(
        scrollOffset: offset,
        viewportHeight: viewportHeight,
        seq: 4,
        updatedAt: 2000,
      );
      expect(captured.page, 4);
      expect(captured.frac, closeTo(0.6, 0.0001));
    });

    test('probe di footer jatuh ke halaman terakhir frac 1', () {
      final captured = layout.anchorAtProbe(
        scrollOffset: layout.totalHeight,
        viewportHeight: viewportHeight,
        seq: 1,
        updatedAt: 1000,
      );
      expect(captured.page, 4);
      expect(captured.frac, 1);
    });

    test('histeresis: geser kecil tidak layak tulis, geser besar layak', () {
      const stored = ReaderAnchor(
        page: 0,
        frac: 0.5,
        total: 5,
        seq: 1,
        updatedAt: 1000,
      );
      // 1% viewport = 8px di halaman setinggi 1000 -> frac +0.008.
      final small = stored.copyWith(frac: 0.508, seq: 2);
      final big = stored.copyWith(frac: 0.53, seq: 2);
      expect(
        readerAnchorBeyondHysteresis(
          previous: stored,
          next: small,
          layout: layout,
          viewportHeight: viewportHeight,
        ),
        isFalse,
      );
      expect(
        readerAnchorBeyondHysteresis(
          previous: stored,
          next: big,
          layout: layout,
          viewportHeight: viewportHeight,
        ),
        isTrue,
      );
      expect(
        readerAnchorBeyondHysteresis(
          previous: null,
          next: small,
          layout: layout,
          viewportHeight: viewportHeight,
        ),
        isTrue,
      );
    });
  });

  group('verifikasi pendaratan dan anggaran penantian', () {
    test('tepat di garis probe terverifikasi', () {
      // Probe 224, frac 0.5 halaman 1600: tepi atas diharapkan -576.
      final check = readerLandingCheck(
        measuredTop: -576,
        measuredHeight: 1600,
        probeY: 224,
        targetFrac: 0.5,
      );
      expect(check.verified, isTrue);
      expect(check.correction, 0);
    });

    test('selisih <=2px terverifikasi, koreksi sebesar selisih', () {
      final check = readerLandingCheck(
        measuredTop: -574,
        measuredHeight: 1600,
        probeY: 224,
        targetFrac: 0.5,
      );
      expect(check.verified, isTrue);
      expect(check.correction, 2);
    });

    test('selisih fraksi <0.01 terverifikasi walau >2px', () {
      final check = readerLandingCheck(
        measuredTop: -576 + 12,
        measuredHeight: 1600,
        probeY: 224,
        targetFrac: 0.5,
      );
      expect(check.verified, isTrue);
    });

    test('meleset jauh tidak terverifikasi, koreksi menutup selisih', () {
      final check = readerLandingCheck(
        measuredTop: -100,
        measuredHeight: 1600,
        probeY: 224,
        targetFrac: 0.5,
      );
      expect(check.verified, isFalse);
      expect(check.correction, 476);
    });

    test('anggaran: selesai dalam anggaran true, lewat false', () async {
      expect(
        await readerWaitWithinBudget(
          Future<void>.delayed(const Duration(milliseconds: 5)),
          const Duration(milliseconds: 200),
        ),
        isTrue,
      );
      expect(
        await readerWaitWithinBudget(
          Future<void>.delayed(const Duration(milliseconds: 200)),
          const Duration(milliseconds: 5),
        ),
        isFalse,
      );
    });
  });

  group('format anchor di EntryProgress', () {
    test('JSON r v2 + proyeksi lama p/t/u 1-based untuk downgrade', () {
      const anchor = ReaderAnchor(
        page: 10,
        frac: 0.42,
        total: 40,
        seq: 7,
        updatedAt: 123456,
      );
      const progress = EntryProgress(
        position: 999,
        total: 999,
        updatedAt: 999,
        anchor: anchor,
      );
      final json = progress.toJson();
      expect(json['p'], 11);
      expect(json['t'], 40);
      expect(json['u'], 123456);
      expect(json['r'], {
        'v': 2,
        'page': 10,
        'frac': 0.42,
        'total': 40,
        'seq': 7,
        'updatedAt': 123456,
      });
      final parsed = EntryProgress.fromJson(jsonDecode(jsonEncode(json)));
      expect(parsed?.anchor, anchor);
      expect(parsed?.position, 11);
      expect(parsed?.total, 40);
    });

    test('JSON lama tanpa r tetap terbaca sebagai legacy', () {
      final parsed = EntryProgress.fromJson({'p': 11, 't': 40, 'u': 500});
      expect(parsed?.position, 11);
      expect(parsed?.anchor, isNull);
    });

    test('r rusak/versi asing diabaikan, proyeksi lama dipakai', () {
      for (final bad in [
        {'v': 3, 'page': 5, 'frac': 0.5, 'total': 40, 'seq': 1, 'updatedAt': 1},
        {
          'v': 2,
          'page': -1,
          'frac': 0.5,
          'total': 40,
          'seq': 1,
          'updatedAt': 1
        },
        {'v': 2, 'page': 5, 'frac': 1.5, 'total': 40, 'seq': 1, 'updatedAt': 1},
        {'v': 2, 'page': 5, 'frac': double.nan, 'total': 40},
        'bukan map',
      ]) {
        final parsed =
            EntryProgress.fromJson({'p': 11, 't': 40, 'u': 500, 'r': bad});
        expect(parsed?.anchor, isNull, reason: '$bad');
        expect(parsed?.position, 11);
      }
    });
  });

  group('repository: antrean, seq, dan sumber kebenaran', () {
    late LibraryRepository repo;
    final key = EntryProgress.keyOf(MediaSource.belloreaper, 'ch-1');

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      repo = LibraryRepository(await SharedPreferences.getInstance());
    });

    EntryProgress withAnchor(int page, int seq, int updatedAt) => EntryProgress(
          position: page + 1,
          total: 40,
          updatedAt: updatedAt,
          anchor: ReaderAnchor(
            page: page,
            frac: 0.25,
            total: 40,
            seq: seq,
            updatedAt: updatedAt,
          ),
        );

    test(
        'jalur riwayat (_recordHistory) tidak menimpa progress yang '
        'lebih baru sebelum pendaratan', () async {
      await repo.upsertEntryProgress(
        key,
        const EntryProgress(position: 21, total: 40, updatedAt: 1000),
      );
      await repo.upsertHistory(
        const HistoryItem(
          entryId: 'ch-1',
          entryTitle: 'Ch. 1',
          seriesId: 'manga-1',
          seriesTitle: 'Komik',
          poster: '',
          source: MediaSource.belloreaper,
          watchedAt: 2000,
          lastPageIndex: 10,
          totalPages: 40,
        ),
      );
      expect(repo.loadEntryProgress()[key]?.position, 21);
    });

    test('tulisan basi menang tidak lagi: updatedAt lama ditolak', () async {
      await repo.upsertEntryProgress(
        key,
        const EntryProgress(position: 11, total: 40, updatedAt: 2000),
      );
      await repo.upsertEntryProgress(
        key,
        const EntryProgress(position: 4, total: 40, updatedAt: 1000),
      );
      expect(repo.loadEntryProgress()[key]?.position, 11);
    });

    test('anchor seq lama ditolak, seq baru diterima', () async {
      await repo.upsertEntryProgress(key, withAnchor(10, 5, 2000));
      await repo.upsertEntryProgress(key, withAnchor(3, 3, 3000));
      expect(repo.loadEntryProgress()[key]?.anchor?.page, 10);
      await repo.upsertEntryProgress(key, withAnchor(12, 6, 2500));
      expect(repo.loadEntryProgress()[key]?.anchor?.page, 12);
    });

    test('tulisan tanpa anchor tidak menghapus anchor', () async {
      await repo.upsertEntryProgress(key, withAnchor(10, 5, 2000));
      await repo.upsertEntryProgress(
        key,
        const EntryProgress(position: 4, total: 40, updatedAt: 9999),
      );
      final prog = repo.loadEntryProgress()[key];
      expect(prog?.anchor?.page, 10);
      expect(prog?.position, 11);
    });

    test('antrean: tulisan bersamaan kunci berbeda tidak saling hilang',
        () async {
      final futures = <Future<dynamic>>[
        for (var i = 0; i < 20; i++)
          repo.upsertEntryProgress(
            EntryProgress.keyOf(MediaSource.belloreaper, 'ch-$i'),
            withAnchor(i, 1, 1000 + i),
          ),
        repo.upsertHistory(
          const HistoryItem(
            entryId: 'ch-x',
            entryTitle: 'Ch. X',
            seriesId: 'manga-1',
            seriesTitle: 'Komik',
            poster: '',
            source: MediaSource.belloreaper,
            watchedAt: 5000,
            lastPageIndex: 2,
            totalPages: 40,
          ),
        ),
      ];
      await Future.wait(futures);
      final prog = repo.loadEntryProgress();
      for (var i = 0; i < 20; i++) {
        expect(
          prog[EntryProgress.keyOf(MediaSource.belloreaper, 'ch-$i')]
              ?.anchor
              ?.page,
          i,
        );
      }
      expect(repo.loadHistory().single.entryId, 'ch-x');
    });

    test('antrean: seq besar lalu seq kecil bersamaan, yang besar menang',
        () async {
      final f1 = repo.upsertEntryProgress(key, withAnchor(10, 5, 2000));
      final f2 = repo.upsertEntryProgress(key, withAnchor(3, 3, 3000));
      await Future.wait([f1, f2]);
      expect(repo.loadEntryProgress()[key]?.anchor?.page, 10);
    });

    test('updateMangaPageProgress dengan anchor: riwayat mengikuti anchor',
        () async {
      await repo.upsertHistory(
        const HistoryItem(
          entryId: 'ch-1',
          entryTitle: 'Ch. 1',
          seriesId: 'manga-1',
          seriesTitle: 'Komik',
          poster: '',
          source: MediaSource.belloreaper,
          watchedAt: 1000,
          totalPages: 40,
        ),
      );
      const anchor = ReaderAnchor(
        page: 10,
        frac: 0.42,
        total: 40,
        seq: 1,
        updatedAt: 2000,
      );
      await repo.updateMangaPageProgress(
        chapterId: 'ch-1',
        pageIndex: 0,
        totalPages: 40,
        anchor: anchor,
      );
      expect(repo.loadEntryProgress()[key]?.anchor, anchor);
      expect(repo.loadHistory().single.lastPageIndex, 10);
    });

    test(
        'anchor basi ditolak: riwayat tidak ikut ditulis anchor basi',
        () async {
      await repo.upsertHistory(
        const HistoryItem(
          entryId: 'ch-1',
          entryTitle: 'Ch. 1',
          seriesId: 'manga-1',
          seriesTitle: 'Komik',
          poster: '',
          source: MediaSource.belloreaper,
          watchedAt: 1000,
          totalPages: 40,
        ),
      );
      const fresh = ReaderAnchor(
        page: 20,
        frac: 0.42,
        total: 40,
        seq: 5,
        updatedAt: 2000,
      );
      await repo.updateMangaPageProgress(
        chapterId: 'ch-1',
        pageIndex: 20,
        totalPages: 40,
        anchor: fresh,
      );
      expect(repo.loadHistory().single.lastPageIndex, 20);
      // Tulisan basi (seq lebih lama, total lama): EntryProgress
      // ditolak repository, riwayat sesudahnya tidak boleh ikut
      // mundur ke halaman/total basi.
      const stale = ReaderAnchor(
        page: 3,
        frac: 0.1,
        total: 30,
        seq: 3,
        updatedAt: 3000,
      );
      final returned = await repo.updateMangaPageProgress(
        chapterId: 'ch-1',
        pageIndex: 3,
        totalPages: 30,
        anchor: stale,
      );
      expect(repo.loadEntryProgress()[key]?.anchor, fresh);
      expect(repo.loadHistory().single.lastPageIndex, 20);
      expect(repo.loadHistory().single.totalPages, 40);
      expect(returned.single.lastPageIndex, 20);
      expect(returned.single.totalPages, 40);
    });
  });
}
