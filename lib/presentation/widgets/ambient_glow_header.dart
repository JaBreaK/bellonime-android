import 'package:flutter/material.dart';

/// Gradasi ambient sumber yang sangat halus di bagian atas layar (tanpa shader blur berat).
class AmbientGlowHeader extends StatelessWidget {
  const AmbientGlowHeader({
    super.key,
    required this.accentColor,
    this.enabled = true,
    this.height = 240,
    this.intensity = 0.11,
  });

  final Color accentColor;
  final bool enabled;
  final double height;
  final double intensity;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
        height: height,
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -1.05),
            radius: 1.25,
            colors: [
              accentColor.withValues(alpha: enabled ? intensity : 0.0),
              accentColor.withValues(alpha: enabled ? intensity * 0.35 : 0.0),
              Colors.transparent,
            ],
            stops: const [0.0, 0.48, 1.0],
          ),
        ),
      ),
    );
  }
}
