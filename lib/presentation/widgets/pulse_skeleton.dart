import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_tokens.dart';

/// Skeleton ringan berbasis opacity pulse (tanpa shimmer shader berat).
class PulseSkeleton extends StatefulWidget {
  const PulseSkeleton({
    super.key,
    this.width,
    this.height,
    this.borderRadius = const BorderRadius.all(Radius.circular(AppRadius.card)),
    this.color = AppColors.surfaceElevated,
    this.child,
  });

  final double? width;
  final double? height;
  final BorderRadiusGeometry borderRadius;
  final Color color;
  final Widget? child;

  @override
  State<PulseSkeleton> createState() => _PulseSkeletonState();
}

class _PulseSkeletonState extends State<PulseSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: AppMotion.pulse,
    )..repeat(reverse: true);
    _opacity = Tween<double>(begin: 0.42, end: 0.88).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Reduced motion: skeleton statis, tanpa pulse berulang.
    if (AppMotion.reduced(context)) {
      return Opacity(
        opacity: 0.65,
        child: widget.child ??
            Container(
              width: widget.width,
              height: widget.height,
              decoration: BoxDecoration(
                color: widget.color,
                borderRadius: widget.borderRadius,
              ),
            ),
      );
    }
    return FadeTransition(
      opacity: _opacity,
      child: widget.child ??
          Container(
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              color: widget.color,
              borderRadius: widget.borderRadius,
            ),
          ),
    );
  }
}

/// Kartu skeleton dengan 1 AnimationController tunggal per kartu (3x lebih ringan di CPU/GPU).
class MediaCardSkeleton extends StatelessWidget {
  const MediaCardSkeleton({super.key, this.width});

  final double? width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: const PulseSkeleton(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 3 / 4,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius:
                      BorderRadius.all(Radius.circular(AppRadius.card)),
                ),
              ),
            ),
            SizedBox(height: 8),
            SizedBox(
              height: 12,
              width: double.infinity,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius:
                      BorderRadius.all(Radius.circular(AppRadius.chip)),
                ),
              ),
            ),
            SizedBox(height: 6),
            FractionallySizedBox(
              widthFactor: 0.62,
              child: SizedBox(
                height: 10,
                width: double.infinity,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius:
                        BorderRadius.all(Radius.circular(AppRadius.chip)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
