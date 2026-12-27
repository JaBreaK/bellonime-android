import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:bellonime/core/constants/app_constants.dart';
import 'package:bellonime/core/theme/app_theme.dart';
import 'package:bellonime/data/models/library_models.dart';
import 'package:bellonime/data/repositories/library_repository.dart';
import 'package:bellonime/presentation/widgets/genre_pill_strip.dart';
import 'package:bellonime/presentation/widgets/media_card.dart';
import 'package:bellonime/providers/app_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _contrast(Color fg, Color bg) {
  final l1 = fg.computeLuminance();
  final l2 = bg.computeLuminance();
  return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
}

void main() {
  group('Geometri MediaCard mengikuti textScaler', () {
    test('rasio grid mengecil saat skala teks membesar', () {
      final cell = mediaCardGridCellWidth(360, 3);
      final at10 = mediaCardGridAspectRatio(
        cellWidth: cell,
        textScaler: const TextScaler.linear(1.0),
      );
      final at13 = mediaCardGridAspectRatio(
        cellWidth: cell,
        textScaler: const TextScaler.linear(1.3),
      );
      expect(at13, lessThan(at10));
      expect(at13, lessThan(0.56));
      // Tinggi sel hasil rasio cukup untuk poster + judul 2 baris + meta.
      expect(
        cell / at13,
        greaterThanOrEqualTo(
          mediaCardHeight(cell, const TextScaler.linear(1.3)),
        ),
      );
    });

    test('sel lebar tetap dibatasi rasio lama 0.56', () {
      final cell = mediaCardGridCellWidth(800, 2);
      expect(
        mediaCardGridAspectRatio(
          cellWidth: cell,
          textScaler: const TextScaler.linear(1.3),
        ),
        0.56,
      );
    });

    testWidgets('grid sempit skala 1.3 tidak overflow', (tester) async {
      const scaler = TextScaler.linear(1.3);
      final ratio = mediaCardGridAspectRatio(
        cellWidth: mediaCardGridCellWidth(360, 3),
        textScaler: scaler,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: scaler),
            child: Scaffold(
              body: SizedBox(
                width: 360,
                height: 640,
                child: GridView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 12,
                    childAspectRatio: ratio,
                  ),
                  itemCount: 6,
                  itemBuilder: (_, __) => MediaCard(
                    title: 'Judul Anime Sangat Panjang Sekali Sampai Dua Baris Penuh',
                    posterUrl: '',
                    metaLine: 'Episode 1234',
                    onTap: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('carousel skala 1.3 tidak overflow', (tester) async {
      const scaler = TextScaler.linear(1.3);
      final height = mediaCardHeight(132, scaler);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: scaler),
            child: Scaffold(
              body: SizedBox(
                height: height > 234 ? height : 234,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    MediaCard(
                      width: 132,
                      title: 'Judul Anime Sangat Panjang Sekali Sampai Dua Baris',
                      posterUrl: '',
                      metaLine: 'Episode 1234',
                      onTap: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });

  test('textDim lolos kontras 4.5 di semua surface gelap', () {
    for (final bg in [
      AppColors.bgDeep,
      AppColors.bg,
      AppColors.surface,
      AppColors.surfaceElevated,
      AppColors.surfaceActive,
    ]) {
      expect(_contrast(AppColors.textDim, bg), greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('pill genre target 48dp dan semantik terpilih', (tester) async {
    String? selected = 'belum';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GenrePillStrip(
            items: const [
              GenrePillItem(id: 'action', label: 'Action'),
              GenrePillItem(id: 'drama', label: 'Drama'),
            ],
            activeId: 'action',
            onSelected: (id) => selected = id,
          ),
        ),
      ),
    );

    final action = find.bySemanticsLabel('Action');
    expect(action, findsOneWidget);
    expect(tester.getSize(action).height, 48);
    final flags = tester.getSemantics(action).getSemanticsData().flagsCollection;
    expect(flags.isButton, isTrue);
    expect(flags.isSelected, ui.Tristate.isTrue);

    // Ketuk di tepi atas area 48dp (di luar visual pill 32dp) tetap kena.
    final center = tester.getCenter(find.bySemanticsLabel('Drama'));
    await tester.tapAt(center + const Offset(0, -20));
    expect(selected, 'drama');
  });

  test('restore bookmark mengembalikan item persis di posisi asal', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final notifier = BookmarksNotifier(LibraryRepository(prefs));

    BookmarkItem item(String id, int addedAt) => BookmarkItem(
          mediaId: id,
          title: 'Judul $id',
          poster: 'https://example.com/$id.jpg',
          source: MediaSource.samehadaku,
          addedAt: addedAt,
          status: 'Ongoing',
        );

    await notifier.restore(item('a', 100));
    await notifier.restore(item('b', 200), index: 1);
    await notifier.restore(item('c', 300), index: 2);
    expect(notifier.state.map((e) => e.mediaId), ['a', 'b', 'c']);

    final removed = notifier.state[1];
    await notifier.remove('b', MediaSource.samehadaku);
    expect(notifier.state.map((e) => e.mediaId), ['a', 'c']);

    await notifier.restore(removed, index: 1);
    expect(notifier.state.map((e) => e.mediaId), ['a', 'b', 'c']);
    expect(notifier.state[1].addedAt, 200);
    expect(notifier.state[1].status, 'Ongoing');

    // Undo ganda tidak menggandakan bookmark.
    await notifier.restore(removed, index: 1);
    expect(notifier.state.length, 3);
  });
}
