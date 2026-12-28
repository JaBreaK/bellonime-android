import 'package:bellonime/core/constants/app_constants.dart';
import 'package:bellonime/presentation/features/home/home_screen.dart';
import 'package:bellonime/presentation/widgets/app_hero.dart';
import 'package:bellonime/presentation/widgets/bottom_floating_dock.dart';
import 'package:bellonime/presentation/widgets/error_state_view.dart';
import 'package:bellonime/providers/app_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icons_d2/icons_d2.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('atribusi Solar CC BY 4.0 lengkap', () {
    expect(SolarAttribution.text, contains('Solar by 480 Design'));
    expect(SolarAttribution.text, contains('CC BY 4.0'));
    expect(SolarAttribution.text,
        contains('https://creativecommons.org/licenses/by/4.0/'));
    expect(SolarAttribution.text, contains('modified by icons-d2'));
  });

  testWidgets('tombol notifikasi: label semantik + unread, bell Bold',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HomeNotificationButton(unreadCount: 3, onTap: () {}),
      ),
    ));
    expect(find.bySemanticsLabel('Notifikasi, 3 belum dibaca'), findsOneWidget);
    final icon = tester.widget<SolarIcon>(find.byType(SolarIcon));
    expect(icon.icon, SolarIcons.bellBold);
    semantics.dispose();
  });

  testWidgets('tombol notifikasi tanpa unread: bell Linear', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: HomeNotificationButton(unreadCount: 0, onTap: () {}),
      ),
    ));
    expect(find.bySemanticsLabel('Notifikasi'), findsOneWidget);
    final icon = tester.widget<SolarIcon>(find.byType(SolarIcon));
    expect(icon.icon, SolarIcons.bellLinear);
    semantics.dispose();
  });

  testWidgets('ErrorStateView solarIcon tampil, bukan Material',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: ErrorStateView(
          title: 'Gagal',
          solarIcon: SolarIcons.inboxLinear,
        ),
      ),
    ));
    final icon = tester.widget<SolarIcon>(find.byType(SolarIcon));
    expect(icon.icon, SolarIcons.inboxLinear);
  });

  testWidgets('sheet Pilih Sumber: ikon sumber Solar', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          home: Scaffold(
            body: BottomFloatingDock(
              currentIndex: 0,
              onSelectBranch: (_) {},
              onOpenSearch: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Sumber')));
    await tester.pumpAndSettle();
    final icons = tester
        .widgetList<SolarIcon>(find.byType(SolarIcon))
        .map((w) => w.icon)
        .toList();
    expect(icons, contains(SolarIcons.compassLinear));
    expect(icons, contains(SolarIcons.tvLinear));
    expect(icons, contains(SolarIcons.boltLinear));
    expect(icons, contains(SolarIcons.bookLinear));
  });

  testWidgets('AppHero mati saat disableAnimations', (tester) async {
    await tester.pumpWidget(const MediaQuery(
      data: MediaQueryData(disableAnimations: true),
      child: MaterialApp(
        home: Scaffold(body: AppHero(tag: 'x', child: Text('poster'))),
      ),
    ));
    expect(find.byType(Hero), findsNothing);
    expect(find.text('poster'), findsOneWidget);
  });

  testWidgets('AppHero jalan saat animasi normal', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: AppHero(tag: 'x', child: Text('poster'))),
    ));
    expect(find.byType(Hero), findsOneWidget);
  });
}
