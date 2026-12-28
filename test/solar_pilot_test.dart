import 'package:bellonime/presentation/widgets/bottom_floating_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bellonime/providers/app_providers.dart';
import 'package:icons_d2/icons_d2.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('dock pilot: Solar Bold untuk terpilih, Linear untuk normal',
      (tester) async {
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

    final icons = tester
        .widgetList<SolarIcon>(find.byType(SolarIcon))
        .map((w) => w.icon)
        .toList();
    // Beranda terpilih Bold; Cari, Koleksi, Setelan Linear.
    expect(icons, contains(SolarIcons.homeBold));
    expect(icons, contains(SolarIcons.magnifierLinear));
    expect(icons, contains(SolarIcons.bookmarkLinear));
    expect(icons, contains(SolarIcons.settingsLinear));
    expect(icons, isNot(contains(SolarIcons.homeLinear)));
  });
}
