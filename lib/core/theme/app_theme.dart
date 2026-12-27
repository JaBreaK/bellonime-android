import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

class AppColors {
  AppColors._();

  static const Color bgDeep = Color(0xFF0A0A0C);
  static const Color bg = Color(0xFF0F0F11);
  static const Color readerBg = Color(0xFF050505);
  static const Color surface = Color(0xFF16161A);
  static const Color surfaceElevated = Color(0xFF1C1C21);
  static const Color surfaceActive = Color(0xFF26262C);
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFFE5E5E7);
  static const Color textMuted = Color(0xFFA1A1AA);
  // #91919B: kontras >= 4.5:1 di semua surface gelap (termasuk surfaceActive).
  static const Color textDim = Color(0xFF91919B);
  static const Color amber = Color(0xFFFBBF24);
  static const Color emerald = Color(0xFF34D399);
  static const Color danger = Color(0xFFF87171);

  static Color borderSubtle = Colors.white.withValues(alpha: 0.08);
  static Color borderMedium = Colors.white.withValues(alpha: 0.15);
  static Color borderStrong = Colors.white.withValues(alpha: 0.28);
  static Color badgeBg = const Color(0xFF0A0A0C).withValues(alpha: 0.84);
}

class AppTheme {
  AppTheme._();

  static const SystemUiOverlayStyle defaultSystemUi = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarContrastEnforced: false,
  );

  static ThemeData dark() {
    final baseText = GoogleFonts.interTextTheme(ThemeData.dark().textTheme);

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: AppColors.bg,
      colorScheme: const ColorScheme.dark(
        primary: Colors.white,
        onPrimary: AppColors.bgDeep,
        secondary: Color(0xFFA1A1AA),
        onSecondary: AppColors.bgDeep,
        surface: AppColors.surface,
        onSurface: Colors.white,
        error: AppColors.danger,
        onError: AppColors.bgDeep,
      ),
      textTheme: baseText.apply(
        bodyColor: AppColors.textSecondary,
        displayColor: AppColors.textPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        foregroundColor: Colors.white,
        systemOverlayStyle: defaultSystemUi,
      ),
      dividerTheme: DividerThemeData(
        color: Colors.white.withValues(alpha: 0.06),
        thickness: 1,
        space: 1,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: const Color(0xFF131316),
        modalBackgroundColor: const Color(0xFF131316),
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        dragHandleColor: Colors.white.withValues(alpha: 0.2),
        dragHandleSize: const Size(40, 4),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: WidgetStateProperty.all(3),
        radius: const Radius.circular(999),
        thumbColor: WidgetStateProperty.all(Colors.white.withValues(alpha: 0.16)),
      ),
      splashColor: Colors.white.withValues(alpha: 0.06),
      highlightColor: Colors.white.withValues(alpha: 0.04),
    );
  }
}
