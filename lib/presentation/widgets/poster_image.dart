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
    this.fallbackUrl,
    this.fit = BoxFit.cover,
    this.memCacheWidth = 420,
    this.borderRadius,
    this.width,
    this.height,
    this.alignment = Alignment.center,
  });

  final String url;
  final String? fallbackUrl;
  final BoxFit fit;
  final int? memCacheWidth;
  final BorderRadius? borderRadius;
  final double? width;
  final double? height;
  final Alignment alignment;

  Map<String, String> _headersFor(String targetUrl) {
    final uri = Uri.tryParse(targetUrl);
    if (uri != null && uri.hasScheme && uri.host.isNotEmpty) {
      return {
        'User-Agent': AppConstants.userAgent,
        'Referer': '${uri.scheme}://${uri.host}/',
      };
    }
    return const {'User-Agent': AppConstants.userAgent};
  }

  Widget _buildNetworkImage(String imageUrl, {Widget? onError}) {
    return CachedNetworkImage(
      imageUrl: imageUrl,
      cacheManager: coverCacheManager,
      httpHeaders: _headersFor(imageUrl),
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
      errorWidget: (context, _, __) => onError ?? const _NoCoverFallback(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rawUrl = url.trim();
    final cleanUrl = sanitizePosterUrl(rawUrl);
    final cleanFallback = sanitizePosterUrl(fallbackUrl);

    // Jika URL utama hasil strip `i0.wp.com` gagal, coba fallbackUrl seri atau URL proxy asli.
    final secondaryUrl = (cleanFallback.isNotEmpty && cleanFallback != cleanUrl)
        ? cleanFallback
        : (rawUrl.isNotEmpty && rawUrl != cleanUrl ? rawUrl : '');

    final Widget content = cleanUrl.isEmpty
        ? (secondaryUrl.isNotEmpty
            ? _buildNetworkImage(secondaryUrl)
            : const _NoCoverFallback())
        : _buildNetworkImage(
            cleanUrl,
            onError: secondaryUrl.isNotEmpty ? _buildNetworkImage(secondaryUrl) : null,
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
      padding: const EdgeInsets.all(6),
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.image_not_supported_outlined, color: AppColors.textDim, size: 18),
          SizedBox(height: 3),
          Text(
            'No Cover',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.textDim,
              fontSize: 9.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
