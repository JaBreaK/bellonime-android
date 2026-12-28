import 'package:flutter/material.dart';
import 'app_hero.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import 'poster_image.dart';
import '../../core/theme/app_tokens.dart';

/// Tinggi total MediaCard pada [width] tertentu: poster 3:4 + jarak 7 +
/// judul 2 baris (12.5 x 1.28) + jarak 2.5 + meta 1 baris (11 x 1.25),
/// dengan ukuran font yang sudah diskalakan [textScaler].
double mediaCardHeight(double width, TextScaler textScaler) {
  final titleHeight = textScaler.scale(12.5) * 1.28 * 2;
  final metaHeight = textScaler.scale(11) * 1.25;
  // +2 buffer pembulatan line-height font.
  return width * 4 / 3 + 7 + titleHeight + 2.5 + metaHeight + 2;
}

/// childAspectRatio grid MediaCard yang mengikuti lebar sel dan textScaler,
/// supaya judul 2 baris + meta tidak overflow saat skala teks membesar.
/// Dibatasi maks 0.56 agar tampilan sel lebar (2 kolom/tablet) tidak berubah
/// dari sebelumnya; sel sempit/skala besar otomatis lebih tinggi.
double mediaCardGridAspectRatio({
  required double cellWidth,
  required TextScaler textScaler,
}) {
  if (cellWidth <= 0) return 0.56;
  final ratio = cellWidth / mediaCardHeight(cellWidth, textScaler);
  return ratio > 0.56 ? 0.56 : ratio;
}

/// Lebar sel grid dengan padding horizontal 16 dan crossAxisSpacing 12,
/// pola yang dipakai grid Beranda/Koleksi/Pencarian.
double mediaCardGridCellWidth(double screenWidth, int columns) {
  return (screenWidth - 32 - 12 * (columns - 1)) / columns;
}

/// Kartu poster 3:4 monokrom minimalis dengan efek press-scale halus (tanpa BackdropFilter).
class MediaCard extends StatefulWidget {
  const MediaCard({
    super.key,
    required this.title,
    required this.posterUrl,
    required this.onTap,
    this.onLongPress,
    this.topLeftBadge,
    this.topRightScore,
    this.topRightBadge,
    this.metaLine,
    this.heroTag,
    this.width,
    this.memCacheWidth = 380,
    this.titleMaxLines = 2,
  });

  final String title;
  final String posterUrl;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? topLeftBadge;
  final String? topRightScore;
  final String? topRightBadge;
  final String? metaLine;
  final String? heroTag;
  final double? width;
  final int memCacheWidth;
  final int titleMaxLines;

  @override
  State<MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<MediaCard> {
  bool _pressed = false;

  bool _hasTopBadge(String? cleanScore) {
    return (widget.topLeftBadge != null &&
            widget.topLeftBadge!.trim().isNotEmpty) ||
        cleanScore != null ||
        (widget.topRightBadge != null &&
            widget.topRightBadge!.trim().isNotEmpty);
  }

  @override
  Widget build(BuildContext context) {
    final cleanScore = formatScore(widget.topRightScore);
    final Widget poster = PosterImage(
      url: widget.posterUrl,
      memCacheWidth: widget.memCacheWidth,
      fit: BoxFit.cover,
    );

    return SizedBox(
      width: widget.width,
      child: AnimatedScale(
        scale: _pressed ? 0.965 : 1.0,
        duration: AppMotion.of(context, AppMotion.fast),
        curve: Curves.easeOutCubic,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onHighlightChanged: (v) {
              if (v != _pressed) setState(() => _pressed = v);
            },
            borderRadius: BorderRadius.circular(AppRadius.card),
            splashColor: Colors.white.withValues(alpha: AppAlpha.faint),
            highlightColor: Colors.white.withValues(alpha: AppAlpha.faint),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                AspectRatio(
                  aspectRatio: 3 / 4,
                  child: Container(
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadius.card),
                      border: Border.all(
                        color: _pressed
                            ? AppColors.borderMedium
                            : AppColors.borderSubtle,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (widget.heroTag != null &&
                            widget.heroTag!.isNotEmpty)
                          AppHero(tag: widget.heroTag!, child: poster)
                        else
                          poster,
                        // Whisper-thin top gradient untuk kontras badge tanpa blur berat.
                        if (_hasTopBadge(cleanScore))
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            height: 52,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      AppColors.bgDeep
                                          .withValues(alpha: AppAlpha.strong),
                                      Colors.transparent,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (widget.topLeftBadge != null &&
                            widget.topLeftBadge!.trim().isNotEmpty)
                          Positioned(
                            top: 6,
                            left: 6,
                            child: _PosterBadge(
                                label: widget.topLeftBadge!.trim()),
                          ),
                        if (cleanScore != null)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: _ScoreBadge(score: cleanScore),
                          )
                        else if (widget.topRightBadge != null &&
                            widget.topRightBadge!.trim().isNotEmpty)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: _PosterBadge(
                                label: widget.topRightBadge!.trim()),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  widget.title,
                  maxLines: widget.titleMaxLines,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.body.copyWith(
                      color: AppColors.textPrimary,
                      height: 1.28,
                      letterSpacing: -0.1),
                ),
                if (widget.metaLine != null &&
                    widget.metaLine!.trim().isNotEmpty) ...[
                  const SizedBox(height: 2.5),
                  Text(
                    widget.metaLine!.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.caption.copyWith(
                        color: AppColors.textDim,
                        height: 1.25,
                        fontFeatures: kTabularFigures),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PosterBadge extends StatelessWidget {
  const _PosterBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 86),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
      decoration: BoxDecoration(
        color: AppColors.badgeBg,
        borderRadius: BorderRadius.circular(AppRadius.chip),
        border: Border.all(
            color: Colors.white.withValues(alpha: AppAlpha.subtle), width: 0.7),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppType.micro.copyWith(
            color: AppColors.textPrimary,
            height: 1.2,
            fontFeatures: kTabularFigures),
      ),
    );
  }
}

class _ScoreBadge extends StatelessWidget {
  const _ScoreBadge({required this.score});

  final String score;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
      decoration: BoxDecoration(
        color: AppColors.badgeBg,
        borderRadius: BorderRadius.circular(AppRadius.chip),
        border: Border.all(
            color: Colors.white.withValues(alpha: AppAlpha.subtle), width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.star_rounded, color: AppColors.amber, size: 11),
          const SizedBox(width: 2.5),
          Text(
            score,
            style: AppType.micro.copyWith(
                color: AppColors.textPrimary,
                height: 1.2,
                fontFeatures: kTabularFigures),
          ),
        ],
      ),
    );
  }
}
