import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_haptics.dart';
import '../../../core/utils/formatters.dart';
import '../../../data/models/anime_models.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/poster_image.dart';
import '../../widgets/pulse_skeleton.dart';
import '../../widgets/segmented_tab_bar.dart';
import '../../widgets/top_banner.dart';
import '../../../core/theme/app_tokens.dart';

class AnimeBatchScreen extends ConsumerStatefulWidget {
  const AnimeBatchScreen({
    super.key,
    required this.source,
    required this.batchId,
  });

  final MediaSource source;
  final String batchId;

  @override
  ConsumerState<AnimeBatchScreen> createState() => _AnimeBatchScreenState();
}

class _AnimeBatchScreenState extends ConsumerState<AnimeBatchScreen> {
  AnimeBatchDetail? _batch;
  bool _loading = true;
  bool _hasError = false;
  int _selectedFormatIndex = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _hasError = false;
    });
    final res = await ref
        .read(animeRepositoryProvider)
        .fetchBatch(widget.source, widget.batchId);
    if (!mounted) return;
    setState(() {
      _batch = res;
      _loading = false;
      _hasError = res == null;
      _selectedFormatIndex = 0;
    });
  }

  Future<void> _openUrl(String rawUrl) async {
    AppHaptics.selection();
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      showTopRightBanner(
        context,
        message: 'Tidak dapat membuka tautan unduhan',
        icon: Icons.error_outline_rounded,
        accentColor: AppColors.danger,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final batch = _batch;
    final dl = batch?.downloadData;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        leading: IconButton(
          onPressed: () => context.pop(),
          icon: const Icon(Icons.arrow_back_rounded, size: 21),
        ),
        title: const Text(
          'Batch Download',
          style: AppType.titleLg,
        ),
      ),
      body: _loading
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: Column(
                children: [
                  Row(
                    children: [
                      PulseSkeleton(width: 82, height: 112),
                      SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            PulseSkeleton(height: 16),
                            SizedBox(height: 8),
                            PulseSkeleton(height: 12, width: 140),
                          ],
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 22),
                  PulseSkeleton(height: 40),
                  SizedBox(height: 14),
                  PulseSkeleton(height: 96),
                  SizedBox(height: 12),
                  PulseSkeleton(height: 96),
                ],
              ),
            )
          : _hasError || batch == null
              ? ErrorStateView(
                  title: 'Gagal memuat tautan batch',
                  message: 'Periksa koneksi internetmu lalu coba lagi.',
                  onAction: _load,
                )
              : ListView(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, bottomInset + 28),
                  children: [
                    // Header card
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(AppRadius.card),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          PosterImage(
                            url: batch.poster,
                            width: 78,
                            height: 106,
                            memCacheWidth: 240,
                            borderRadius: BorderRadius.circular(AppRadius.card),
                          ),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  batch.title,
                                  style: AppType.title.copyWith(
                                      color: AppColors.textPrimary,
                                      height: 1.3),
                                ),
                                const SizedBox(height: 7),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 5,
                                  children: [
                                    if (formatScore(batch.score) != null)
                                      _MetaChip(
                                        label: '★ ${formatScore(batch.score)}',
                                        highlight: true,
                                      ),
                                    if (batch.type?.isNotEmpty == true)
                                      _MetaChip(label: batch.type!),
                                    if (batch.episodes?.isNotEmpty == true)
                                      _MetaChip(label: '${batch.episodes} EP'),
                                    if (batch.status?.isNotEmpty == true)
                                      _MetaChip(label: batch.status!),
                                  ],
                                ),
                                if (batch.animeId != null &&
                                    batch.animeId!.isNotEmpty) ...[
                                  const SizedBox(height: 9),
                                  GestureDetector(
                                    onTap: () => context.push(
                                      AppRoutes.animeDetail(
                                        widget.source,
                                        batch.animeId!,
                                        poster: batch.poster,
                                        title: batch.title,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'Lihat detail anime',
                                          style: AppType.body.copyWith(
                                              color: AppColors.textSecondary),
                                        ),
                                        const SizedBox(width: 3),
                                        const Icon(
                                          Icons.chevron_right_rounded,
                                          size: 15,
                                          color: AppColors.textMuted,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 18),

                    if (dl == null || dl.isEmpty)
                      const ErrorStateView(
                        icon: Icons.download_for_offline_outlined,
                        title: 'Tautan unduhan belum tersedia',
                        compact: true,
                      )
                    else ...[
                      if (dl.formats.isNotEmpty) ...[
                        if (dl.formats.length > 1) ...[
                          SegmentedTabBar(
                            activeId: '$_selectedFormatIndex',
                            items: [
                              for (var i = 0; i < dl.formats.length; i++)
                                SegmentedTabItem(
                                  id: '$i',
                                  label: compactDownloadFormatLabel(
                                      dl.formats[i].title),
                                ),
                            ],
                            onChanged: (id) {
                              setState(() =>
                                  _selectedFormatIndex = int.tryParse(id) ?? 0);
                            },
                          ),
                          const SizedBox(height: 14),
                        ],
                        for (final q in dl
                            .formats[_selectedFormatIndex.clamp(
                                0, dl.formats.length - 1)]
                            .qualities) ...[
                          _QualityDownloadCard(quality: q, onOpenUrl: _openUrl),
                          const SizedBox(height: 10),
                        ],
                      ] else ...[
                        for (final q in dl.qualities) ...[
                          _QualityDownloadCard(quality: q, onOpenUrl: _openUrl),
                          const SizedBox(height: 10),
                        ],
                      ],
                    ],
                  ],
                ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.label, this.highlight = false});

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2.5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: highlight ? 0.1 : 0.06),
        borderRadius: BorderRadius.circular(AppRadius.chip),
      ),
      child: Text(
        label,
        style: AppType.micro.copyWith(
            color: highlight ? AppColors.amber : AppColors.textMuted,
            fontFeatures: kTabularFigures),
      ),
    );
  }
}

class _QualityDownloadCard extends StatelessWidget {
  const _QualityDownloadCard({
    required this.quality,
    required this.onOpenUrl,
  });

  final DownloadQuality quality;
  final ValueChanged<String> onOpenUrl;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                normalizeQualityLabel(quality.title),
                style: AppType.bodyLgStrong.copyWith(
                    color: AppColors.textPrimary,
                    fontFeatures: kTabularFigures),
              ),
              if (quality.size != null && quality.size!.isNotEmpty) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: AppAlpha.faint),
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                  child: Text(
                    quality.size!,
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: AppType.microSize,
                      fontFeatures: kTabularFigures,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final link in quality.urls)
                Material(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(AppRadius.chip),
                  child: InkWell(
                    onTap: () => onOpenUrl(link.url),
                    borderRadius: BorderRadius.circular(AppRadius.chip),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 11, vertical: 7.5),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(AppRadius.chip),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            link.title.isNotEmpty ? link.title : 'Download',
                            style: AppType.body
                                .copyWith(color: AppColors.textSecondary),
                          ),
                          const SizedBox(width: 5),
                          const Icon(
                            Icons.open_in_new_rounded,
                            size: 12.5,
                            color: AppColors.textDim,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
