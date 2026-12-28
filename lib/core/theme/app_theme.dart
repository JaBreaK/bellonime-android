import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_tokens.dart';

class AppColors {
  AppColors._();

  static const Color bgDeep = Color(0xFF0A0A0C);
  static const Color bg = Color(0xFF0F0F11);
  static const Color readerBg = Color(0xFF050505);
  static const Color surface = Color(0xFF16161A);
  static const Color surfaceElevated = Color(0xFF1C1C21);
  static const Color surfaceActive = Color(0xFF26262C);
  static const Color surfaceSheet = Color(0xFF131316);
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFFE5E5E7);
  static const Color textMuted = Color(0xFFA1A1AA);
  // #91919B: kontras >= 4.5:1 di semua surface gelap (termasuk surfaceActive).
  static const Color textDim = Color(0xFF91919B);
  static const Color amber = Color(0xFFFBBF24);
  static const Color emerald = Color(0xFF34D399);
  static const Color danger = Color(0xFFF87171);
  static const Color textFaint = Color(0xFFB4B4BE);
  static const Color textGhost = Color(0xFF8E8E98);
  static const Color dockSurfaceTop = Color(0xFF24242A);
  static const Color dockSurfaceBottom = Color(0xFF141418);
  static const Color dockInactive = Color(0xFFD4D4D8);
  // Aksen per sumber (bukan aksen merek).
  static const Color sourceOrange = Color(0xFFFB923C);
  static const Color sourceBlue = Color(0xFF60A5FA);
  static const Color sourceEmerald = Color(0xFF34D399);
  static const Color sourcePurple = Color(0xFFC084FC);

  static Color borderSubtle =
      Colors.white.withValues(alpha: AppAlpha.borderSubtle);
  static Color borderMedium =
      Colors.white.withValues(alpha: AppAlpha.borderMedium);
  static Color borderStrong =
      Colors.white.withValues(alpha: AppAlpha.borderStrong);
  static Color badgeBg =
      const Color(0xFF0A0A0C).withValues(alpha: AppAlpha.scrim);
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
    return ThemeData(
      useMaterial3: true,
      fontFamily: 'Inter',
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
      textTheme: const TextTheme(
        displaySmall: AppType.display,
        titleLarge: AppType.titleLg,
        titleMedium: AppType.title,
        bodyLarge: AppType.bodyLg,
        bodyMedium: AppType.body,
        bodySmall: AppType.caption,
        labelSmall: AppType.micro,
      ).apply(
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
        color: Colors.white.withValues(alpha: AppAlpha.faint),
        thickness: 1,
        space: 1,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: AppColors.surfaceSheet,
        modalBackgroundColor: AppColors.surfaceSheet,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
        ),
        dragHandleColor: Colors.white.withValues(alpha: AppAlpha.borderStrong),
        dragHandleSize: const Size(40, 4),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: WidgetStateProperty.all(3),
        radius: const Radius.circular(AppRadius.pill),
        thumbColor: WidgetStateProperty.all(
            Colors.white.withValues(alpha: AppAlpha.borderMedium)),
      ),
      splashColor: Colors.white.withValues(alpha: AppAlpha.borderSubtle),
      highlightColor: Colors.white.withValues(alpha: AppAlpha.faint),
    );
  }
}
