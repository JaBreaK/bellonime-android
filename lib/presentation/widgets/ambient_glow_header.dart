import 'package:flutter/material.dart';
import '../../core/theme/app_tokens.dart';

/// Gradasi ambient sumber yang sangat halus di bagian atas layar.
/// Menggunakan oval lembut berbasis `MaskFilter.blur` (dibungkus `RepaintBoundary`)
/// agar mulus di Android maupun GPU Windows/ANGLE tanpa artefak banding/ring `RadialGradient`.
class AmbientGlowHeader extends StatelessWidget {
  const AmbientGlowHeader({
    super.key,
    required this.accentColor,
    this.enabled = true,
    this.height = 240,
    this.intensity = 0.11,
    this.baseColor,
  });

  final Color accentColor;
  final bool enabled;
  final double height;
  final double intensity;
  final Color? baseColor;

  @override
  Widget build(BuildContext context) {
    final targetColor = enabled
        ? accentColor.withValues(alpha: intensity.clamp(0.0, 1.0))
        : Colors.transparent;

    return IgnorePointer(
      child: RepaintBoundary(
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: ClipRect(
            child: TweenAnimationBuilder<Color?>(
              duration: AppMotion.of(context, AppMotion.slow),
              curve: Curves.easeOutCubic,
              tween: ColorTween(end: targetColor),
              builder: (context, color, _) {
                final c = color ?? Colors.transparent;
                if (c.a <= 0.001) return const SizedBox.shrink();
                return CustomPaint(
                  painter: _AmbientGlowPainter(color: c),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _AmbientGlowPainter extends CustomPainter {
  const _AmbientGlowPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final sigma = (size.height * 0.34).clamp(42.0, 96.0);
    final paint = Paint()
      ..color = color
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma);

    final ovalWidth = (size.width * 0.72).clamp(320.0, 960.0);
    final ovalHeight = size.height * 0.95;
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, -ovalHeight * 0.18),
      width: ovalWidth,
      height: ovalHeight,
    );
    canvas.drawOval(rect, paint);
  }

  @override
  bool shouldRepaint(covariant _AmbientGlowPainter oldDelegate) =>
      oldDelegate.color != color;
}
