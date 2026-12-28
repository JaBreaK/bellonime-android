import 'package:bellonime/core/theme/app_theme.dart';
import 'package:bellonime/core/theme/app_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('skala tipografi 7 tingkat sesuai spec', () {
    expect(AppType.display.fontSize, 20);
    expect(AppType.titleLg.fontSize, 17);
    expect(AppType.title.fontSize, 15);
    expect(AppType.bodyLg.fontSize, 13.5);
    expect(AppType.body.fontSize, 12.5);
    expect(AppType.caption.fontSize, 11.5);
    expect(AppType.micro.fontSize, 10.5);
    expect(AppType.body.fontWeight, FontWeight.w400);
    expect(AppType.body.height, 1.4);
  });

  test('radius peran, alpha, ruang, durasi sesuai spec', () {
    expect(AppRadius.chip, 8);
    expect(AppRadius.card, 12);
    expect(AppRadius.large, 16);
    expect(AppRadius.sheet, 24);
    expect(AppRadius.pill, 999);
    expect(AppAlpha.borderSubtle, 0.08);
    expect(AppAlpha.borderMedium, 0.16);
    expect(AppAlpha.borderStrong, 0.24);
    expect(AppSpace.screenMargin, 16);
    expect(AppMotion.fast, const Duration(milliseconds: 140));
    expect(AppMotion.standard, const Duration(milliseconds: 220));
    expect(AppMotion.slow, const Duration(milliseconds: 320));
  });

  test('textTheme tema terisi dari skala token', () {
    final theme = AppTheme.dark();
    expect(theme.textTheme.displaySmall?.fontSize, 20);
    expect(theme.textTheme.titleLarge?.fontSize, 17);
    expect(theme.textTheme.titleMedium?.fontSize, 15);
    expect(theme.textTheme.bodyLarge?.fontSize, 13.5);
    expect(theme.textTheme.bodyMedium?.fontSize, 12.5);
    expect(theme.textTheme.bodySmall?.fontSize, 11.5);
    expect(theme.textTheme.labelSmall?.fontSize, 10.5);
  });

  testWidgets('reduced motion: durasi nol saat disableAnimations',
      (tester) async {
    late Duration resolved;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Builder(
          builder: (context) {
            resolved = AppMotion.of(context, AppMotion.standard);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(resolved, Duration.zero);
  });
}
