import 'package:flutter/material.dart';

/// Token desain BelloNime (spec Lumen, basis a15ac89).
/// Warna teks tetap dari AppColors; token teks tidak membawa warna.
class AppType {
  AppType._();

  static const double displaySize = 20;
  static const double titleLgSize = 17;
  static const double titleSize = 15;
  static const double bodyLgSize = 13.5;
  static const double bodySize = 12.5;
  static const double captionSize = 11.5;
  static const double microSize = 10.5;

  static const TextStyle display = TextStyle(
    fontFamily: 'Inter',
    fontSize: displaySize,
    fontWeight: FontWeight.w700,
    height: 1.15,
    letterSpacing: -0.4,
  );
  static const TextStyle titleLg = TextStyle(
    fontFamily: 'Inter',
    fontSize: titleLgSize,
    fontWeight: FontWeight.w700,
    height: 1.2,
    letterSpacing: -0.3,
  );
  static const TextStyle title = TextStyle(
    fontFamily: 'Inter',
    fontSize: titleSize,
    fontWeight: FontWeight.w600,
    height: 1.25,
    letterSpacing: -0.2,
  );
  static const TextStyle bodyLg = TextStyle(
    fontFamily: 'Inter',
    fontSize: bodyLgSize,
    fontWeight: FontWeight.w400,
    height: 1.45,
    letterSpacing: -0.1,
  );
  static const TextStyle body = TextStyle(
    fontFamily: 'Inter',
    fontSize: bodySize,
    fontWeight: FontWeight.w400,
    height: 1.4,
    letterSpacing: -0.1,
  );

  /// Judul media di grid: body penekanan, geometri 2 baris kartu.
  static const TextStyle mediaTitle = TextStyle(
    fontFamily: 'Inter',
    fontSize: bodySize,
    fontWeight: FontWeight.w600,
    height: 1.28,
    letterSpacing: -0.1,
  );

  /// Varian penekanan bernama: teks biasa tetap w400, penekanan w600.
  static const TextStyle bodyLgStrong = TextStyle(
    fontFamily: 'Inter',
    fontSize: bodyLgSize,
    fontWeight: FontWeight.w600,
    height: 1.45,
    letterSpacing: -0.1,
  );
  static const TextStyle bodyStrong = TextStyle(
    fontFamily: 'Inter',
    fontSize: bodySize,
    fontWeight: FontWeight.w600,
    height: 1.4,
    letterSpacing: -0.1,
  );
  static const TextStyle captionStrong = TextStyle(
    fontFamily: 'Inter',
    fontSize: captionSize,
    fontWeight: FontWeight.w600,
    height: 1.3,
  );
  static const TextStyle titleStrong = TextStyle(
    fontFamily: 'Inter',
    fontSize: titleSize,
    fontWeight: FontWeight.w700,
    height: 1.25,
    letterSpacing: -0.2,
  );
  static const TextStyle caption = TextStyle(
    fontFamily: 'Inter',
    fontSize: captionSize,
    fontWeight: FontWeight.w500,
    height: 1.3,
  );

  /// Badge dan chip saja, bukan teks yang harus dibaca.
  static const TextStyle micro = TextStyle(
    fontFamily: 'Inter',
    fontSize: microSize,
    fontWeight: FontWeight.w600,
    height: 1.2,
    letterSpacing: 0.1,
  );

  static const List<FontFeature> tabularFigures = [
    FontFeature.tabularFigures(),
  ];
}

class AppRadius {
  AppRadius._();

  static const double chip = 8;
  static const double card = 12;
  static const double large = 16;
  static const double sheet = 24;
  static const double pill = 999;
}

class AppAlpha {
  AppAlpha._();

  static const double faint = 0.04;
  static const double borderSubtle = 0.08;
  static const double subtle = 0.12;
  static const double borderMedium = 0.16;
  static const double borderStrong = 0.24;
  static const double medium = 0.40;
  static const double overlay = 0.48;
  static const double strong = 0.60;
  static const double veil = 0.72;
  static const double scrim = 0.85;
  static const double surfaceScrim = 0.94;
}

class AppSpace {
  AppSpace._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
  static const double screenMargin = lg;
  static const double gridGap = md;
  static const double sectionGap = xxl;
}

class AppMotion {
  AppMotion._();

  static const Duration fast = Duration(milliseconds: 140);
  static const Duration standard = Duration(milliseconds: 220);
  static const Duration slow = Duration(milliseconds: 320);
  static const Curve curve = Curves.easeOutCubic;

  /// Pengecualian tercatat di luar tangga 140/220/320:
  /// umpan balik tekan dock dan fade poster harus terasa seketika.
  static const Duration instant = Duration(milliseconds: 60);

  /// Pengecualian tercatat: periode pulse skeleton, bukan transisi.
  static const Duration pulse = Duration(milliseconds: 950);

  /// Reduced motion: durasi nol bila sistem mematikan animasi.
  static Duration of(BuildContext context, Duration duration) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;

  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);
}
