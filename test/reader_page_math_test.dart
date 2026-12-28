import 'package:bellonime/core/utils/reader_page_math.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('readerPageHeight', () {
    test('rasio asli dipakai apa adanya tanpa clamp', () {
      // Halaman webtoon sangat tinggi: dulu estimasi progress
      // memotong di 4.5x lebar layar dan placeholder di 900,
      // sekarang satu angka yang sama untuk semua jalur.
      expect(readerPageHeight(displayWidth: 400, aspectRatio: 0.1), 4000);
      expect(readerPageHeight(displayWidth: 400, aspectRatio: 2), 200);
    });

    test('rasio belum diketahui memakai asumsi default', () {
      expect(
        readerPageHeight(displayWidth: 340),
        closeTo(340 / defaultReaderAspectRatio, 0.001),
      );
    });

    test('rasio tidak valid jatuh ke asumsi default', () {
      for (final bad in [0.0, -1.0, double.infinity, double.nan]) {
        expect(
          readerPageHeight(displayWidth: 340, aspectRatio: bad),
          closeTo(340 / defaultReaderAspectRatio, 0.001),
        );
      }
    });

    test('lebar nol menghasilkan tinggi nol', () {
      expect(readerPageHeight(displayWidth: 0, aspectRatio: 0.5), 0);
    });
  });

  group('readerOffsetForPage dan readerPageAtOffset', () {
    final heights = [500.0, 1200.0, 300.0, 900.0];

    test('offset adalah akumulasi halaman sebelumnya', () {
      expect(readerOffsetForPage(heights, 0), 0);
      expect(readerOffsetForPage(heights, 2), 1700);
      expect(readerOffsetForPage(heights, 99), 2900);
    });

    test('halaman dari offset konsisten dengan offset halaman', () {
      for (var i = 0; i < heights.length; i++) {
        final offset = readerOffsetForPage(heights, i);
        expect(readerPageAtOffset(heights, offset), i);
        expect(readerPageAtOffset(heights, offset + heights[i] - 1), i);
      }
    });

    test('offset melewati akhir jatuh ke halaman terakhir', () {
      expect(readerPageAtOffset(heights, 99999), 3);
      expect(readerPageAtOffset(const [], 100), 0);
    });
  });

  group('readerPageAtProbe', () {
    // Tiga halaman ter-layout: halaman 5 di atas layar sebagian,
    // halaman 6 memenuhi layar, halaman 7 mulai di bawah.
    final spans = <ReaderPageSpan>[
      (index: 5, top: -800, height: 1000),
      (index: 6, top: 200, height: 1400),
      (index: 7, top: 1600, height: 900),
    ];

    test('probe di dalam rentang memilih halaman itu', () {
      expect(readerPageAtProbe(spans, 100), 5);
      expect(readerPageAtProbe(spans, 224), 6);
      expect(readerPageAtProbe(spans, 1700), 7);
    });

    test('probe di footer akhir memilih halaman terakhir', () {
      expect(readerPageAtProbe(spans, 2600), 7);
    });

    test('probe di atas halaman pertama memilih halaman pertama', () {
      expect(readerPageAtProbe(spans, -900), 5);
    });

    test('probe di celah memilih halaman sebelumnya', () {
      final gapped = <ReaderPageSpan>[
        (index: 0, top: 0, height: 500),
        (index: 1, top: 560, height: 500),
      ];
      expect(readerPageAtProbe(gapped, 530), 0);
    });

    test('tanpa span mengembalikan null untuk fallback', () {
      expect(readerPageAtProbe(const [], 100), isNull);
    });

    test('urutan span tidak harus terurut', () {
      final shuffled = [spans[2], spans[0], spans[1]];
      expect(readerPageAtProbe(shuffled, 224), 6);
    });
  });

  group('readerMissingRatioIndices', () {
    test('semua belum diketahui: 0 sampai target inklusif', () {
      expect(readerMissingRatioIndices(const {}, 14),
          List<int>.generate(15, (i) => i));
    });

    test('yang sudah diketahui dilewati', () {
      expect(readerMissingRatioIndices({0, 1, 3, 14}, 14),
          [2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13]);
    });

    test('semua diketahui: kosong, resume langsung lompat', () {
      expect(readerMissingRatioIndices({0, 1, 2}, 2), isEmpty);
    });

    test('target halaman pertama hanya halaman itu', () {
      expect(readerMissingRatioIndices(const {}, 0), [0]);
      expect(readerMissingRatioIndices({0, 5}, 0), isEmpty);
    });
  });
}
