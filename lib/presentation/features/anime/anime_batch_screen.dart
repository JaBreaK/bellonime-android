import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../../data/models/anime_models.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/poster_image.dart';
import '../../widgets/pulse_skeleton.dart';
import '../../widgets/segmented_tab_bar.dart';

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
    HapticFeedback.selectionClick();
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tidak dapat membuka tautan unduhan.'),
          backgroundColor: AppColors.surfaceElevated,
          behavior: SnackBarBehavior.floating,
        ),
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
        title: Row(
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: widget.source.accentColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            const Text(
              'Batch Download',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ],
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
                        borderRadius: BorderRadius.circular(14),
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
                            borderRadius: BorderRadius.circular(10),
                          ),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  batch.title,
                                  style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    height: 1.3,
                                  ),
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
                                if (batch.animeId != null && batch.animeId!.isNotEmpty) ...[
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
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'Lihat detail anime',
                                          style: TextStyle(
                                            color: AppColors.textSecondary,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        SizedBox(width: 3),
                                        Icon(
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
                                  label: compactDownloadFormatLabel(dl.formats[i].title),
                                ),
                            ],
                            onChanged: (id) {
                              setState(() => _selectedFormatIndex = int.tryParse(id) ?? 0);
                            },
                          ),
                          const SizedBox(height: 14),
                        ],
                        for (final q in dl
                            .formats[_selectedFormatIndex.clamp(0, dl.formats.length - 1)]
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
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: highlight ? AppColors.amber : AppColors.textMuted,
          fontSize: 10.5,
          fontWeight: FontWeight.w500,
          fontFeatures: kTabularFigures,
        ),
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
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                normalizeQualityLabel(quality.title),
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  fontFeatures: kTabularFigures,
                ),
              ),
              if (quality.size != null && quality.size!.isNotEmpty) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    quality.size!,
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: 10.5,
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
                  borderRadius: BorderRadius.circular(9),
                  child: InkWell(
                    onTap: () => onOpenUrl(link.url),
                    borderRadius: BorderRadius.circular(9),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7.5),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            link.title.isNotEmpty ? link.title : 'Download',
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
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
