import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../providers/app_providers.dart';
import 'pulse_skeleton.dart';

class PosterImage extends StatelessWidget {
  const PosterImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.memCacheWidth = 420,
    this.borderRadius,
    this.width,
    this.height,
    this.alignment = Alignment.center,
  });

  final String url;
  final BoxFit fit;
  final int? memCacheWidth;
  final BorderRadius? borderRadius;
  final double? width;
  final double? height;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final cleanUrl = sanitizePosterUrl(url);
    final Widget content = cleanUrl.isEmpty
        ? const _NoCoverFallback()
        : CachedNetworkImage(
            imageUrl: cleanUrl,
            cacheManager: coverCacheManager,
            httpHeaders: const {'User-Agent': AppConstants.userAgent},
            fit: fit,
            width: width,
            height: height,
            alignment: alignment,
            memCacheWidth: memCacheWidth,
            fadeInDuration: const Duration(milliseconds: 180),
            fadeOutDuration: const Duration(milliseconds: 100),
            placeholder: (context, _) => const PulseSkeleton(
              borderRadius: BorderRadius.zero,
            ),
            errorWidget: (context, _, __) => const _NoCoverFallback(),
          );

    if (borderRadius != null) {
      return ClipRRect(
        borderRadius: borderRadius!,
        child: SizedBox(width: width, height: height, child: content),
      );
    }
    return SizedBox(width: width, height: height, child: content);
  }
}

class _NoCoverFallback extends StatelessWidget {
  const _NoCoverFallback();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.surface,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.image_not_supported_outlined, color: AppColors.textDim, size: 20),
          SizedBox(height: 4),
          Text(
            'No Cover',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.textDim,
              fontSize: 10,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
