import 'package:flutter/services.dart';

/// Wrapper haptic global agar menghormati toggle `hapticsEnabled` di halaman Setelan.
class AppHaptics {
  AppHaptics._();

  static bool enabled = true;

  static void selection() {
    if (!enabled) return;
    HapticFeedback.selectionClick();
  }

  static void light() {
    if (!enabled) return;
    HapticFeedback.lightImpact();
  }

  static void medium() {
    if (!enabled) return;
    HapticFeedback.mediumImpact();
  }
}
