import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

/// Skeleton ringan berbasis opacity pulse (tanpa shimmer shader berat).
class PulseSkeleton extends StatefulWidget {
  const PulseSkeleton({
    super.key,
    this.width,
    this.height,
    this.borderRadius = const BorderRadius.all(Radius.circular(12)),
    this.color = AppColors.surfaceElevated,
  });

  final double? width;
  final double? height;
  final BorderRadiusGeometry borderRadius;
  final Color color;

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
      duration: const Duration(milliseconds: 950),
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
    return FadeTransition(
      opacity: _opacity,
      child: Container(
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

class MediaCardSkeleton extends StatelessWidget {
  const MediaCardSkeleton({super.key, this.width});

  final double? width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 3 / 4,
            child: PulseSkeleton(
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
          ),
          SizedBox(height: 8),
          PulseSkeleton(
            height: 12,
            borderRadius: BorderRadius.all(Radius.circular(6)),
          ),
          SizedBox(height: 6),
          FractionallySizedBox(
            widthFactor: 0.62,
            child: PulseSkeleton(
              height: 10,
              borderRadius: BorderRadius.all(Radius.circular(6)),
            ),
          ),
        ],
      ),
    );
  }
}
