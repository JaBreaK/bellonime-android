import 'dart:ui';
import 'package:flutter/material.dart';
import '../../widgets/app_hero.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_haptics.dart';
import '../../../core/utils/desktop_platform.dart';
import '../../../core/utils/formatters.dart';
import '../../../data/models/anime_models.dart';
import '../../../data/models/library_models.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/poster_image.dart';
import '../../widgets/pulse_skeleton.dart';
import '../../widgets/segmented_tab_bar.dart';
import '../../widgets/top_banner.dart';
import '../../../core/theme/app_tokens.dart';

class AnimeDetailScreen extends ConsumerStatefulWidget {
  const AnimeDetailScreen({
    super.key,
    required this.source,
    required this.animeId,
    this.initialPoster,
    this.initialTitle,
    this.heroTag,
  });

  final MediaSource source;
  final String animeId;
  final String? initialPoster;
  final String? initialTitle;
  final String? heroTag;

  @override
  ConsumerState<AnimeDetailScreen> createState() => _AnimeDetailScreenState();
}

class _AnimeDetailScreenState extends ConsumerState<AnimeDetailScreen> {
  AnimeDetail? _detail;
  bool _loading = true;
  bool _hasError = false;
  bool _synopsisExpanded = false;
  String _activeTab = 'episodes';
  bool _newestFirst = true;
  String _epQuery = '';
  int _visibleCount = AppConstants.initialVisibleEntries;
  final TextEditingController _epSearchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _epSearchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _hasError = false;
    });
    final res = await ref
        .read(animeRepositoryProvider)
        .fetchDetail(widget.source, widget.animeId);
    if (!mounted) return;
    setState(() {
      _detail = res;
      _loading = false;
      _hasError = res == null;
    });
  }

  List<EpisodeSummary> _filteredEpisodes(AnimeDetail d) {
    final sorted = List<EpisodeSummary>.from(d.episodeList);
    sorted.sort((a, b) {
      final na = parseEpisodeNumber(a.title);
      final nb = parseEpisodeNumber(b.title);
      if (na != null && nb != null) {
        return _newestFirst ? nb.compareTo(na) : na.compareTo(nb);
      }
      return 0;
    });

    final q = _epQuery.trim().toLowerCase();
    if (q.isEmpty) return sorted;
    return sorted.where((e) => e.title.toLowerCase().contains(q)).toList();
  }

  String _compactEpisodeLabel(String rawTitle) {
    final num = parseEpisodeNumber(rawTitle);
    if (num != null) {
      final s = num == num.truncateToDouble()
          ? num.toInt().toString()
          : num.toString();
      return 'Episode $s';
    }
    return rawTitle.trim().isNotEmpty ? rawTitle.trim() : 'Episode';
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final poster = (detail?.poster.isNotEmpty ?? false)
        ? detail!.poster
        : (widget.initialPoster ?? '');
    final title = detail?.displayTitle ?? widget.initialTitle ?? '';
    final rating = formatDetailRating(detail?.score);
    final bookmarks = ref.watch(bookmarksProvider);
    final isBookmarked = bookmarks
        .any((b) => b.mediaId == widget.animeId && b.source == widget.source);
    final history = ref.watch(historyProvider);
    final entryProgressMap = ref.watch(entryProgressProvider);
    HistoryItem? resumeItem;
    for (final h in history) {
      if (h.source == widget.source && h.seriesId == widget.animeId) {
        resumeItem = h;
        break;
      }
    }

    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final synopsisText = detail?.synopsisParagraphs.join('\n') ?? '';
    final firstEp = detail?.firstEpisode;
    final filteredEps =
        detail != null ? _filteredEpisodes(detail) : const <EpisodeSummary>[];
    final displayedEps = filteredEps.take(_visibleCount).toList();
    final remaining =
        (filteredEps.length - displayedEps.length).clamp(0, 99999);

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: CustomScrollView(
        slivers: [
          // Top hero backdrop + header info
          SliverToBoxAdapter(
            child: Stack(
              children: [
                if (poster.isNotEmpty)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 310 + topInset,
                    child: ClipRect(
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                        child: Opacity(
                          opacity: 0.34,
                          child: PosterImage(
                            url: poster,
                            memCacheWidth: 220,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 316 + topInset,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.45, 1.0],
                        colors: [
                          AppColors.bg.withValues(alpha: AppAlpha.overlay),
                          AppColors.bg.withValues(alpha: AppAlpha.veil),
                          AppColors.bg,
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(16, topInset + 10, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Nav bar
                      Row(
                        children: [
                          _CircleIconButton(
                            icon: Icons.arrow_back_rounded,
                            tooltip: 'Kembali',
                            onTap: () => context.pop(),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: AppColors.bgDeep
                                  .withValues(alpha: AppAlpha.strong),
                              borderRadius:
                                  BorderRadius.circular(AppRadius.card),
                              border: Border.all(color: AppColors.borderSubtle),
                            ),
                            child: Text(
                              widget.source.label,
                              style: AppType.captionStrong.copyWith(
                                  color: AppColors.textSecondary,
                                  letterSpacing: -0.1),
                            ),
                          ),
                          const Spacer(),
                          if (detail != null)
                            _CircleIconButton(
                              icon: Icons.share_outlined,
                              tooltip: 'Bagikan',
                              onTap: () {
                                Share.share(
                                  'Nonton ${detail.displayTitle} (${widget.source.label}) di BelloNime!\n'
                                  'https://bellonime.vercel.app/${widget.source.id}/anime/${Uri.encodeComponent(widget.animeId)}',
                                );
                              },
                            ),
                        ],
                      ),

                      const SizedBox(height: 18),

                      // Poster + Metadata
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 116,
                            height: 156,
                            decoration: BoxDecoration(
                              borderRadius:
                                  BorderRadius.circular(AppRadius.card),
                              border: Border.all(color: AppColors.borderMedium),
                              boxShadow: isWindowsPlatform
                                  ? null
                                  : [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                            alpha: AppAlpha.overlay),
                                        blurRadius: 18,
                                        offset: const Offset(0, 8),
                                      ),
                                    ],
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: widget.heroTag != null &&
                                    widget.heroTag!.isNotEmpty
                                ? AppHero(
                                    tag: widget.heroTag!,
                                    child: PosterImage(
                                      url: poster,
                                      memCacheWidth: 420,
                                      fit: BoxFit.cover,
                                    ),
                                  )
                                : PosterImage(
                                    url: poster,
                                    memCacheWidth: 420,
                                    fit: BoxFit.cover,
                                  ),
                          ),
                          const SizedBox(width: 15),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (rating != null || detail != null)
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (rating != null)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3.5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppColors.surfaceElevated,
                                            borderRadius: BorderRadius.circular(
                                                AppRadius.chip),
                                            border: Border.all(
                                                color: AppColors.borderMedium),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(
                                                Icons.star_rounded,
                                                size: 13,
                                                color: AppColors.amber,
                                              ),
                                              const SizedBox(width: 3),
                                              Text(
                                                rating.value,
                                                style: AppType.captionStrong
                                                    .copyWith(
                                                        color: AppColors
                                                            .textPrimary,
                                                        fontFeatures:
                                                            kTabularFigures),
                                              ),
                                              if (!rating.isPercent)
                                                const Text(
                                                  ' /10',
                                                  style: TextStyle(
                                                    color: AppColors.textDim,
                                                    fontSize: AppType.microSize,
                                                    fontFeatures:
                                                        kTabularFigures,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      if (detail != null)
                                        _buildStatusRow(detail),
                                    ],
                                  ),
                                const SizedBox(height: 9),
                                if (title.isNotEmpty)
                                  Text(
                                    title,
                                    style: AppType.display.copyWith(
                                        color: AppColors.textPrimary,
                                        height: 1.2,
                                        letterSpacing: -0.45),
                                  )
                                else
                                  const Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      PulseSkeleton(height: 18, width: 180),
                                      SizedBox(height: 8),
                                      PulseSkeleton(height: 14, width: 120),
                                    ],
                                  ),
                                if (detail != null &&
                                    detail.subtitle.isNotEmpty) ...[
                                  const SizedBox(height: 5),
                                  Text(
                                    detail.subtitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppColors.textDim,
                                      fontSize: AppType.bodySize,
                                      height: 1.38,
                                      letterSpacing: -0.05,
                                    ),
                                  ),
                                ],
                                if (detail != null &&
                                    detail.genreList.isNotEmpty) ...[
                                  const SizedBox(height: 11),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 0,
                                    children: [
                                      for (final g in detail.genreList)
                                        Semantics(
                                          button: true,
                                          label: 'Genre ${g.title}',
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTap: () {
                                              if (g.genreId.isEmpty) return;
                                              AppHaptics.selection();
                                              ref
                                                  .read(
                                                      pendingGenreFilterProvider
                                                          .notifier)
                                                  .state = (
                                                source: widget.source,
                                                genreId: g.genreId,
                                              );
                                              context.go('/home');
                                            },
                                            // Target sentuh minimal 48dp tinggi,
                                            // visual chip tetap ringkas di tengah.
                                            child: ConstrainedBox(
                                              constraints: const BoxConstraints(
                                                minWidth: 48,
                                                minHeight: 48,
                                              ),
                                              child: Center(
                                                widthFactor: 1,
                                                heightFactor: 1,
                                                child: ExcludeSemantics(
                                                  child: Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 9,
                                                      vertical: 3.5,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: AppColors.surface,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              AppRadius.chip),
                                                      border: Border.all(
                                                          color: AppColors
                                                              .borderSubtle),
                                                    ),
                                                    child: Text(
                                                      g.title,
                                                      style: AppType.caption
                                                          .copyWith(
                                                              color: AppColors
                                                                  .textSecondary),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          if (_loading && detail == null)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 22, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PulseSkeleton(
                        height: 46,
                        borderRadius:
                            BorderRadius.all(Radius.circular(AppRadius.card))),
                    SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(child: PulseSkeleton(height: 40)),
                        SizedBox(width: 10),
                        Expanded(child: PulseSkeleton(height: 40)),
                      ],
                    ),
                    SizedBox(height: 20),
                    PulseSkeleton(height: 12),
                    SizedBox(height: 8),
                    PulseSkeleton(height: 12),
                    SizedBox(height: 8),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: 0.72,
                      child: PulseSkeleton(height: 12),
                    ),
                    SizedBox(height: 24),
                    PulseSkeleton(height: 40),
                  ],
                ),
              ),
            )
          else if (_hasError && detail == null)
            SliverToBoxAdapter(
              child: ErrorStateView(
                title: 'Gagal memuat detail anime',
                message: 'Cek koneksi internetmu atau coba beberapa saat lagi.',
                onAction: _load,
              ),
            )
          else if (detail != null) ...[
            // Primary CTA + Secondary actions + Synopsis + Tab bar
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Primary solid white CTA
                    if (resumeItem != null || firstEp != null)
                      FilledButton.icon(
                        onPressed: () {
                          AppHaptics.light();
                          final targetId =
                              resumeItem?.entryId ?? firstEp!.episodeId;
                          context.push(
                            AppRoutes.animeWatch(
                              widget.source,
                              targetId,
                              poster: detail.poster,
                            ),
                          );
                        },
                        icon: const Icon(Icons.play_arrow_rounded, size: 20),
                        label: Text(
                          resumeItem != null
                              ? (resumeItem.hasResumableVideoProgress
                                  ? 'Lanjut · ${_compactEpisodeLabel(resumeItem.entryTitle)} (${formatDurationTimestamp(resumeItem.lastPositionSeconds!)})'
                                  : 'Lanjut · ${_compactEpisodeLabel(resumeItem.entryTitle)}')
                              : 'Mulai Nonton · ${_compactEpisodeLabel(firstEp!.title)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: AppColors.bgDeep,
                          minimumSize: const Size.fromHeight(46),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadius.card),
                          ),
                          textStyle: AppType.bodyLgStrong
                              .copyWith(fontFeatures: kTabularFigures),
                        ),
                      ),

                    const SizedBox(height: 10),

                    // Labeled secondary actions
                    Row(
                      children: [
                        Expanded(
                          child: _SecondaryActionButton(
                            icon: isBookmarked
                                ? Icons.bookmark_rounded
                                : Icons.bookmark_border_rounded,
                            label: isBookmarked ? 'Tersimpan' : 'Bookmark',
                            active: isBookmarked,
                            onTap: () async {
                              AppHaptics.selection();
                              final added = await ref
                                  .read(bookmarksProvider.notifier)
                                  .toggle(
                                    BookmarkItem(
                                      mediaId: widget.animeId,
                                      title: detail.displayTitle,
                                      poster: detail.poster,
                                      source: widget.source,
                                      addedAt:
                                          DateTime.now().millisecondsSinceEpoch,
                                      status: detail.status,
                                      type: detail.type,
                                      score: formatScore(detail.score),
                                    ),
                                  );
                              if (!context.mounted) return;
                              showTopRightBanner(
                                context,
                                message: added
                                    ? 'Disimpan ke Koleksi'
                                    : 'Dihapus dari Koleksi',
                                icon: added
                                    ? Icons.bookmark_added_rounded
                                    : Icons.bookmark_remove_outlined,
                              );
                            },
                          ),
                        ),
                        if (detail.batchId != null &&
                            detail.batchId!.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: _SecondaryActionButton(
                              icon: Icons.folder_zip_outlined,
                              label: 'Batch',
                              onTap: () {
                                AppHaptics.selection();
                                context.push(
                                  AppRoutes.animeBatch(
                                      widget.source, detail.batchId!),
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    ),

                    if (synopsisText.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      GestureDetector(
                        onTap: () => setState(
                            () => _synopsisExpanded = !_synopsisExpanded),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              synopsisText,
                              maxLines: _synopsisExpanded ? null : 3,
                              overflow: _synopsisExpanded
                                  ? TextOverflow.visible
                                  : TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.textFaint,
                                fontSize: AppType.bodyLgSize,
                                height: 1.56,
                                letterSpacing: -0.05,
                              ),
                            ),
                            if (synopsisText.length > 160) ...[
                              const SizedBox(height: 5),
                              Text(
                                _synopsisExpanded ? 'Ringkas' : 'Selengkapnya',
                                style: AppType.bodyStrong
                                    .copyWith(color: AppColors.textPrimary),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 18),

                    SegmentedTabBar(
                      activeId: _activeTab,
                      items: [
                        SegmentedTabItem(
                          id: 'episodes',
                          label: 'Episode',
                          count: detail.episodeList.length,
                        ),
                        const SegmentedTabItem(
                          id: 'info',
                          label: 'Info',
                        ),
                      ],
                      onChanged: (id) => setState(() => _activeTab = id),
                    ),
                  ],
                ),
              ),
            ),

            if (_activeTab == 'episodes') ...[
              if (detail.episodeList.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: bottomInset + 24),
                    child: const ErrorStateView(
                      icon: Icons.movie_outlined,
                      title: 'Episode belum tersedia',
                      compact: true,
                    ),
                  ),
                )
              else ...[
                // Search (> 20 ep) & sort row
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
                    child: Row(
                      children: [
                        if (detail.episodeList.length > 20) ...[
                          Expanded(
                            child: Container(
                              height: 38,
                              decoration: BoxDecoration(
                                color: AppColors.surface,
                                borderRadius:
                                    BorderRadius.circular(AppRadius.card),
                                border:
                                    Border.all(color: AppColors.borderSubtle),
                              ),
                              child: TextField(
                                controller: _epSearchController,
                                textAlignVertical: TextAlignVertical.center,
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: AppType.bodyLgSize,
                                  height: 1.2,
                                ),
                                cursorColor: Colors.white,
                                decoration: InputDecoration(
                                  isDense: true,
                                  hintText: 'Cari episode...',
                                  hintStyle: const TextStyle(
                                    color: AppColors.textDim,
                                    fontSize: AppType.bodySize,
                                  ),
                                  prefixIcon: const Icon(
                                    Icons.search_rounded,
                                    size: 16,
                                    color: AppColors.textDim,
                                  ),
                                  prefixIconConstraints: const BoxConstraints(
                                    minWidth: 34,
                                    minHeight: 38,
                                  ),
                                  suffixIcon: _epQuery.isNotEmpty
                                      ? IconButton(
                                          onPressed: () {
                                            _epSearchController.clear();
                                            setState(() => _epQuery = '');
                                          },
                                          icon: const Icon(Icons.close_rounded,
                                              size: 15),
                                          color: AppColors.textDim,
                                          padding: EdgeInsets.zero,
                                        )
                                      : null,
                                  suffixIconConstraints: const BoxConstraints(
                                    minWidth: 34,
                                    minHeight: 38,
                                  ),
                                  border: InputBorder.none,
                                  contentPadding:
                                      const EdgeInsets.only(right: 10),
                                ),
                                onChanged: (v) => setState(() {
                                  _epQuery = v;
                                  _visibleCount =
                                      AppConstants.initialVisibleEntries;
                                }),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ] else ...[
                          Text(
                            formatEntryRangeLabel(
                                  filteredEps
                                      .map((e) => parseEpisodeNumber(e.title)),
                                  prefix: 'Ep',
                                ) ??
                                'Urutan',
                            style: AppType.body.copyWith(
                                color: AppColors.textMuted,
                                fontFeatures: kTabularFigures),
                          ),
                          const Spacer(),
                        ],
                        GestureDetector(
                          onTap: () {
                            AppHaptics.selection();
                            setState(() => _newestFirst = !_newestFirst);
                          },
                          child: Container(
                            height: 38,
                            padding: const EdgeInsets.symmetric(horizontal: 11),
                            decoration: BoxDecoration(
                              color: AppColors.surface,
                              borderRadius:
                                  BorderRadius.circular(AppRadius.card),
                              border: Border.all(color: AppColors.borderSubtle),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _newestFirst
                                      ? Icons.south_rounded
                                      : Icons.north_rounded,
                                  size: 14,
                                  color: AppColors.textMuted,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  _newestFirst ? 'Terbaru' : 'Terlama',
                                  style: AppType.body
                                      .copyWith(color: AppColors.textSecondary),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                if (displayedEps.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.only(bottom: bottomInset + 24),
                      child: ErrorStateView(
                        icon: Icons.search_off_rounded,
                        title: 'Episode tidak ditemukan',
                        message: 'Tidak ada episode cocok dengan "$_epQuery".',
                        compact: true,
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      0,
                      16,
                      remaining > 0 ? 12 : bottomInset + 32,
                    ),
                    sliver: SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: MediaQuery.sizeOf(context).width >= 900
                            ? 4
                            : (MediaQuery.sizeOf(context).width >= 600 ? 3 : 2),
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        mainAxisExtent: 60,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final ep = displayedEps[index];
                          final isLastWatched =
                              resumeItem?.entryId == ep.episodeId;
                          final savedProg = entryProgressMap[
                              EntryProgress.keyOf(widget.source, ep.episodeId)];
                          final prog = savedProg ??
                              (isLastWatched &&
                                      (resumeItem?.lastPositionSeconds ?? 0) > 0
                                  ? EntryProgress(
                                      position:
                                          resumeItem!.lastPositionSeconds!,
                                      total:
                                          resumeItem.totalDurationSeconds ?? 0,
                                      updatedAt: resumeItem.watchedAt,
                                    )
                                  : null);
                          final hasProg = prog != null && prog.position > 0;
                          final isDone = prog?.isAnimeCompleted ?? false;
                          final progColor = isDone
                              ? AppColors.emerald
                              : widget.source.accentColor;
                          final String? progLabel = !hasProg
                              ? (isLastWatched ? 'Terakhir ditonton' : null)
                              : isDone
                                  ? 'Selesai'
                                  : (prog.total > 0
                                      ? '${formatDurationTimestamp(prog.position)} / ${formatDurationTimestamp(prog.total)}'
                                      : formatDurationTimestamp(prog.position));

                          return Material(
                            color: isLastWatched
                                ? AppColors.surfaceActive
                                : AppColors.surface,
                            borderRadius: BorderRadius.circular(AppRadius.card),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () {
                                AppHaptics.selection();
                                context.push(
                                  AppRoutes.animeWatch(
                                    widget.source,
                                    ep.episodeId,
                                    poster: detail.poster,
                                  ),
                                );
                              },
                              borderRadius:
                                  BorderRadius.circular(AppRadius.card),
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius:
                                      BorderRadius.circular(AppRadius.card),
                                  border: Border.all(
                                    color: isLastWatched
                                        ? AppColors.borderStrong
                                        : AppColors.borderSubtle,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  children: [
                                    Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    _compactEpisodeLabel(
                                                        ep.title),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: AppType.bodyLgStrong
                                                        .copyWith(
                                                            color: isLastWatched ||
                                                                    hasProg
                                                                ? AppColors
                                                                    .textPrimary
                                                                : AppColors
                                                                    .textSecondary,
                                                            letterSpacing: -0.1,
                                                            fontFeatures:
                                                                kTabularFigures),
                                                  ),
                                                  if (progLabel != null) ...[
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      progLabel,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        color: hasProg
                                                            ? progColor
                                                            : AppColors
                                                                .textMuted,
                                                        fontSize:
                                                            AppType.microSize,
                                                        fontWeight: hasProg
                                                            ? FontWeight.w600
                                                            : FontWeight.w400,
                                                        fontFeatures:
                                                            kTabularFigures,
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            Icon(
                                              isDone
                                                  ? Icons.check_circle_rounded
                                                  : (isLastWatched
                                                      ? Icons
                                                          .play_circle_filled_rounded
                                                      : Icons
                                                          .play_arrow_rounded),
                                              size: isDone ? 15.5 : 16,
                                              color: isDone
                                                  ? AppColors.emerald
                                                  : (isLastWatched
                                                      ? Colors.white
                                                      : AppColors.textDim),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (hasProg)
                                      SizedBox(
                                        height: 2.2,
                                        width: double.infinity,
                                        child: LinearProgressIndicator(
                                          value: isDone ? 1.0 : prog.fraction,
                                          backgroundColor: Colors.white
                                              .withValues(
                                                  alpha: AppAlpha.faint),
                                          valueColor:
                                              AlwaysStoppedAnimation<Color>(
                                            progColor.withValues(
                                                alpha: AppAlpha.scrim),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                        childCount: displayedEps.length,
                      ),
                    ),
                  ),

                if (remaining > 0)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(16, 4, 16, bottomInset + 32),
                      child: OutlinedButton(
                        onPressed: () {
                          setState(() {
                            _visibleCount += AppConstants.entriesLoadStep;
                          });
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: BorderSide(color: AppColors.borderMedium),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadius.card),
                          ),
                          minimumSize: const Size.fromHeight(42),
                        ),
                        child: Text(
                          'Muat lebih banyak (+${remaining > AppConstants.entriesLoadStep ? AppConstants.entriesLoadStep : remaining} dari $remaining tersisa)',
                          style: AppType.body
                              .copyWith(fontFeatures: kTabularFigures),
                        ),
                      ),
                    ),
                  ),
              ],
            ] else ...[
              // Info tab
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, bottomInset + 32),
                  child: Container(
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadius.card),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Column(
                      children: [
                        _InfoRow(label: 'Sumber', value: widget.source.label),
                        _InfoRow(label: 'Status', value: detail.status),
                        _InfoRow(label: 'Tipe', value: detail.type),
                        _InfoRow(
                          label: 'Total Episode',
                          value: detail.episodes?.isNotEmpty == true
                              ? detail.episodes
                              : '${detail.episodeList.length}',
                        ),
                        _InfoRow(
                            label: 'Skor', value: formatScore(detail.score)),
                        _InfoRow(label: 'Studio', value: detail.studios),
                        _InfoRow(label: 'Tayang', value: detail.aired),
                        _InfoRow(label: 'Judul Inggris', value: detail.english),
                        _InfoRow(
                          label: 'Judul Jepang',
                          value: detail.japanese,
                          isLast: true,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildStatusRow(AnimeDetail d) {
    final parts = <String>[];
    if (d.status != null && d.status!.isNotEmpty) parts.add(d.status!);
    if (d.type != null && d.type!.isNotEmpty) parts.add(d.type!);
    final epCount = d.episodes?.isNotEmpty == true
        ? d.episodes!
        : (d.episodeList.isNotEmpty ? '${d.episodeList.length}' : '');
    if (epCount.isNotEmpty) parts.add('$epCount EP');
    if (parts.isEmpty) return const SizedBox.shrink();

    return Text(
      parts.join(' · '),
      style: AppType.caption
          .copyWith(color: AppColors.textDim, fontFeatures: kTabularFigures),
    );
  }
}

class _CircleIconButton extends StatelessWidget {
  const _CircleIconButton({
    required this.icon,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      icon: Icon(icon, size: 19, color: Colors.white),
      style: IconButton.styleFrom(
        backgroundColor: AppColors.bgDeep.withValues(alpha: AppAlpha.strong),
        side: BorderSide(color: AppColors.borderSubtle),
        minimumSize: const Size(38, 38),
        padding: EdgeInsets.zero,
      ),
    );
  }
}

class _SecondaryActionButton extends StatelessWidget {
  const _SecondaryActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? AppColors.surfaceActive : AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Container(
          height: 40,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(
              color: active ? AppColors.borderStrong : AppColors.borderSubtle,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16.5,
                color: active ? Colors.white : AppColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: AppType.body.copyWith(
                    color: active ? Colors.white : AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
    this.isLast = false,
  });

  final String label;
  final String? value;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final text = (value ?? '').trim();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        border: isLast
            ? null
            : Border(
                bottom: BorderSide(
                    color: Colors.white.withValues(alpha: AppAlpha.faint)),
              ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.textDim,
                fontSize: AppType.bodySize,
                height: 1.35,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text.isEmpty ? '-' : text,
              textAlign: TextAlign.right,
              style: AppType.body.copyWith(
                  color: AppColors.textPrimary,
                  height: 1.35,
                  fontFeatures: kTabularFigures),
            ),
          ),
        ],
      ),
    );
  }
}
