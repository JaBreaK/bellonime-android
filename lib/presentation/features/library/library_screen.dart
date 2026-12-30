import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_haptics.dart';
import '../../../core/utils/formatters.dart';
import '../../../data/models/library_models.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/ambient_glow_header.dart';
import '../../widgets/bottom_floating_dock.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/media_card.dart';
import '../../widgets/poster_image.dart';
import '../../widgets/segmented_tab_bar.dart';
import '../../widgets/source_dot.dart';
import '../../widgets/top_banner.dart';
import '../../../core/theme/app_tokens.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final ScrollController _scrollController = ScrollController();
  String _activeTab = 'history';
  MediaSource? _sourceFilter;
  bool _confirmClearAll = false;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(libraryScrollToTopProvider, (_, __) {
      if (_scrollController.hasClients && _scrollController.offset > 0) {
        _scrollController.animateTo(
          0,
          duration: AppMotion.of(context, AppMotion.slow),
          curve: Curves.easeOutCubic,
        );
      }
    });

    final historyAll = ref.watch(historyProvider);
    final bookmarksAll = ref.watch(bookmarksProvider);
    final settings = ref.watch(appSettingsProvider);
    final activeSource = ref.watch(activeSourceProvider);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final width = MediaQuery.sizeOf(context).width;
    final cols = settings.gridDensity.resolveColumns(width);
    final gridAspectRatio = mediaCardGridAspectRatio(
      cellWidth: mediaCardGridCellWidth(width, cols),
      textScaler: MediaQuery.textScalerOf(context),
    );

    final filteredHistory = _sourceFilter == null
        ? historyAll
        : historyAll.where((h) => h.source == _sourceFilter).toList();
    final filteredBookmarks = _sourceFilter == null
        ? bookmarksAll
        : bookmarksAll.where((b) => b.source == _sourceFilter).toList();

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AmbientGlowHeader(
              accentColor: (_sourceFilter ?? activeSource).accentColor,
              enabled: settings.ambientGlowEnabled,
              height: 190,
              intensity: 0.08,
            ),
          ),
          CustomScrollView(
            controller: _scrollController,
            slivers: [
              SliverAppBar(
                pinned: true,
                backgroundColor:
                    AppColors.bg.withValues(alpha: AppAlpha.surfaceScrim),
                surfaceTintColor: Colors.transparent,
                automaticallyImplyLeading: false,
                titleSpacing: 16,
                title: Row(
                  children: [
                    Text(
                      'Koleksi Saya',
                      style: AppType.display.copyWith(
                          color: AppColors.textPrimary, letterSpacing: -0.5),
                    ),
                    const Spacer(),
                    if (_activeTab == 'history' && historyAll.isNotEmpty)
                      GestureDetector(
                        onTap: () async {
                          if (!_confirmClearAll) {
                            AppHaptics.selection();
                            setState(() => _confirmClearAll = true);
                            Future<void>.delayed(const Duration(seconds: 4),
                                () {
                              if (mounted && _confirmClearAll) {
                                setState(() => _confirmClearAll = false);
                              }
                            });
                            return;
                          }
                          AppHaptics.medium();
                          await ref.read(historyProvider.notifier).clear();
                          if (mounted) setState(() => _confirmClearAll = false);
                        },
                        child: AnimatedContainer(
                          duration: AppMotion.of(context, AppMotion.fast),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 6),
                          decoration: BoxDecoration(
                            color: _confirmClearAll
                                ? AppColors.danger
                                    .withValues(alpha: AppAlpha.borderMedium)
                                : AppColors.surface,
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                            border: Border.all(
                              color: _confirmClearAll
                                  ? AppColors.danger
                                      .withValues(alpha: AppAlpha.overlay)
                                  : AppColors.borderSubtle,
                            ),
                          ),
                          child: Text(
                            _confirmClearAll ? 'Yakin hapus?' : 'Hapus semua',
                            style: AppType.caption.copyWith(
                                color: _confirmClearAll
                                    ? AppColors.danger
                                    : AppColors.textMuted),
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              // Tab switcher Riwayat | Bookmark + filter sumber
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SegmentedTabBar(
                        activeId: _activeTab,
                        items: [
                          SegmentedTabItem(
                            id: 'history',
                            label: 'Riwayat',
                            count: historyAll.length,
                          ),
                          SegmentedTabItem(
                            id: 'bookmarks',
                            label: 'Bookmark',
                            count: bookmarksAll.length,
                          ),
                        ],
                        onChanged: (id) {
                          setState(() {
                            _activeTab = id;
                            _confirmClearAll = false;
                          });
                        },
                      ),
                      const SizedBox(height: 12),
                      // Filter sumber muat satu baris: sumber tidak
                      // terpilih cukup titik warna, yang terpilih
                      // mengembang dengan nama penuh.
                      SizedBox(
                        height: 32,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _FilterPill(
                              label: 'Semua',
                              active: _sourceFilter == null,
                              onTap: () => setState(() => _sourceFilter = null),
                            ),
                            const SizedBox(width: 6),
                            for (final src in MediaSource.values) ...[
                              _FilterPill(
                                label: src.label,
                                source: src,
                                active: _sourceFilter == src,
                                onTap: () => setState(
                                  () => _sourceFilter =
                                      _sourceFilter == src ? null : src,
                                ),
                              ),
                              if (src != MediaSource.values.last)
                                const SizedBox(width: 6),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Content
              if (_activeTab == 'history') ...[
                if (filteredHistory.isEmpty)
                  SliverToBoxAdapter(
                    child: ErrorStateView(
                      icon: Icons.history_rounded,
                      title: _sourceFilter == null
                          ? 'Belum ada riwayat'
                          : 'Belum ada riwayat di ${_sourceFilter!.label}',
                      message:
                          'Episode anime atau chapter komik yang kamu buka otomatis tercatat di sini.',
                      actionLabel: 'Jelajahi Beranda',
                      onAction: () => context.go('/home'),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                        16, 2, 16, bottomInset + kDockClearance),
                    sliver: SliverList.separated(
                      itemCount: filteredHistory.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final item = filteredHistory[index];
                        return Dismissible(
                          key: ValueKey(
                              'hist-${item.source.id}-${item.seriesId}-${item.entryId}'),
                          direction: DismissDirection.endToStart,
                          onDismissed: (_) => _removeHistoryWithUndo(item),
                          background: Container(
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(right: 18),
                            decoration: BoxDecoration(
                              color: AppColors.danger
                                  .withValues(alpha: AppAlpha.borderMedium),
                              borderRadius:
                                  BorderRadius.circular(AppRadius.card),
                              border: Border.all(
                                color: AppColors.danger
                                    .withValues(alpha: AppAlpha.medium),
                              ),
                            ),
                            child: const Icon(
                              Icons.delete_outline_rounded,
                              color: AppColors.danger,
                              size: 21,
                            ),
                          ),
                          child: _HistoryCard(
                            item: item,
                            onOpenEntry: () => _openHistoryEntry(item),
                            onOpenSeries: item.seriesId.isNotEmpty
                                ? () => _openHistorySeries(item)
                                : null,
                            onRemove: () => _removeHistoryWithUndo(item),
                          ),
                        );
                      },
                    ),
                  ),
              ] else ...[
                if (filteredBookmarks.isEmpty)
                  SliverToBoxAdapter(
                    child: ErrorStateView(
                      icon: Icons.bookmark_border_rounded,
                      title: _sourceFilter == null
                          ? 'Belum ada bookmark'
                          : 'Belum ada bookmark di ${_sourceFilter!.label}',
                      message:
                          'Simpan anime atau komik favoritmu dari halaman detail agar mudah ditemukan.',
                      actionLabel: 'Jelajahi Beranda',
                      onAction: () => context.go('/home'),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                        16, 4, 16, bottomInset + kDockClearance),
                    sliver: SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisSpacing: 16,
                        crossAxisSpacing: 12,
                        childAspectRatio: gridAspectRatio,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final b = filteredBookmarks[index];
                          final hero = 'bm-${b.source.id}-${b.mediaId}';
                          return Stack(
                            children: [
                              MediaCard(
                                title: b.title,
                                posterUrl: b.poster,
                                heroTag: hero,
                                topLeftBadge: b.source.label,
                                topRightScore: b.score,
                                metaLine: b.type?.isNotEmpty == true
                                    ? b.type
                                    : b.status,
                                onTap: () {
                                  if (b.source.isManga) {
                                    context.push(
                                      AppRoutes.mangaDetail(
                                        b.mediaId,
                                        poster: b.poster,
                                        title: b.title,
                                        heroTag: hero,
                                      ),
                                    );
                                  } else {
                                    context.push(
                                      AppRoutes.animeDetail(
                                        b.source,
                                        b.mediaId,
                                        poster: b.poster,
                                        title: b.title,
                                        heroTag: hero,
                                      ),
                                    );
                                  }
                                },
                              ),
                              Positioned(
                                right: 0,
                                bottom: 35,
                                // Target sentuh 48dp, visual lingkaran tetap 26dp.
                                child: IconButton(
                                  onPressed: () => _removeBookmarkWithUndo(
                                    b,
                                    bookmarksAll.indexOf(b),
                                  ),
                                  tooltip: 'Hapus bookmark',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 48,
                                    minHeight: 48,
                                  ),
                                  icon: Container(
                                    width: 26,
                                    height: 26,
                                    decoration: BoxDecoration(
                                      color: AppColors.badgeBg,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white.withValues(
                                            alpha: AppAlpha.borderMedium),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: const Icon(
                                      Icons.bookmark_remove_outlined,
                                      size: 14,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                        childCount: filteredBookmarks.length,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  void _removeBookmarkWithUndo(BookmarkItem item, int index) {
    AppHaptics.light();
    ref.read(bookmarksProvider.notifier).remove(item.mediaId, item.source);
    showTopRightBanner(
      context,
      message: 'Bookmark dihapus',
      icon: Icons.bookmark_remove_outlined,
      actionLabel: 'Urungkan',
      onAction: () {
        AppHaptics.selection();
        ref.read(bookmarksProvider.notifier).restore(item, index: index);
      },
    );
  }

  void _removeHistoryWithUndo(HistoryItem item) {
    AppHaptics.light();
    ref.read(historyProvider.notifier).remove(item);
    showTopRightBanner(
      context,
      message: 'Riwayat dihapus',
      icon: Icons.delete_outline_rounded,
      actionLabel: 'Urungkan',
      onAction: () {
        AppHaptics.selection();
        ref.read(historyProvider.notifier).upsert(item);
      },
    );
  }

  void _openHistoryEntry(HistoryItem item) {
    if (item.source.isManga) {
      context.push(
        AppRoutes.mangaRead(
          item.entryId,
          mangaId: item.seriesId,
          title: item.seriesTitle,
          poster: item.poster,
        ),
      );
    } else {
      context.push(
        AppRoutes.animeWatch(item.source, item.entryId, poster: item.poster),
      );
    }
  }

  void _openHistorySeries(HistoryItem item) {
    if (item.source.isManga) {
      context.push(
        AppRoutes.mangaDetail(
          item.seriesId,
          poster: item.poster,
          title: item.seriesTitle,
        ),
      );
    } else {
      context.push(
        AppRoutes.animeDetail(
          item.source,
          item.seriesId,
          poster: item.poster,
          title: item.seriesTitle,
        ),
      );
    }
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.active,
    required this.onTap,
    this.source,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  /// Bila terisi, pill mewakili satu sumber: saat tidak terpilih hanya
  /// titik warna aksennya yang tampil, saat terpilih nama penuh muncul.
  /// Semantik aksesibilitas selalu nama penuh.
  final MediaSource? source;

  @override
  Widget build(BuildContext context) {
    final src = source;
    final showLabel = src == null || active;
    return Semantics(
      container: true,
      button: true,
      selected: active,
      label: label,
      child: GestureDetector(
        onTap: () {
          AppHaptics.selection();
          onTap();
        },
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.fast),
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(horizontal: showLabel ? 11 : 10),
          decoration: BoxDecoration(
            color: active ? Colors.white : AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(
              color: active ? Colors.white : AppColors.borderSubtle,
            ),
          ),
          child: AnimatedSize(
            duration: AppMotion.of(context, AppMotion.fast),
            curve: Curves.easeOutCubic,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (src != null) ...[
                  SourceDot(source: src),
                  if (showLabel) const SizedBox(width: 6),
                ],
                if (showLabel)
                  Text(
                    label,
                    style: TextStyle(
                      color: active ? AppColors.bgDeep : AppColors.textMuted,
                      fontSize: AppType.captionSize,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.item,
    required this.onOpenEntry,
    required this.onRemove,
    this.onOpenSeries,
  });

  final HistoryItem item;
  final VoidCallback onOpenEntry;
  final VoidCallback onRemove;
  final VoidCallback? onOpenSeries;

  @override
  Widget build(BuildContext context) {
    final hasPageProgress = item.source.isManga &&
        item.lastPageIndex != null &&
        item.totalPages != null &&
        item.totalPages! > 0;
    final currentPage = hasPageProgress
        ? (item.lastPageIndex! + 1).clamp(1, item.totalPages!)
        : 0;
    final hasVideoPos = item.hasResumableVideoProgress;
    final isVideoDone = item.isVideoCompleted;
    final videoRatio = item.videoProgressRatio;
    final showProgressBar =
        hasPageProgress || (videoRatio != null && videoRatio > 0);
    final progressRatio = hasPageProgress
        ? (currentPage / item.totalPages!).clamp(0.0, 1.0)
        : (videoRatio ?? 0.0);

    final String? progressChip;
    final Color progressChipColor;
    if (hasPageProgress) {
      progressChip = 'Hal. $currentPage/${item.totalPages}';
      progressChipColor = item.source.accentColor;
    } else if (isVideoDone) {
      progressChip = 'Selesai';
      progressChipColor = AppColors.emerald;
    } else if (hasVideoPos) {
      final posStr = formatDurationTimestamp(item.lastPositionSeconds!);
      final dur = item.totalDurationSeconds;
      progressChip = (dur != null && dur > 0)
          ? '$posStr / ${formatDurationTimestamp(dur)}'
          : posStr;
      progressChipColor = item.source.accentColor;
    } else {
      progressChip = null;
      progressChipColor = item.source.accentColor;
    }

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpenEntry,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(color: AppColors.borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: onOpenSeries ?? onOpenEntry,
                      child: PosterImage(
                        url: item.poster,
                        width: 58,
                        height: 78,
                        memCacheWidth: 200,
                        borderRadius: BorderRadius.circular(AppRadius.chip),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              SourceDot(source: item.source),
                              const SizedBox(width: 5),
                              Text(
                                item.source.label,
                                style: AppType.caption
                                    .copyWith(color: AppColors.textMuted),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '· ${formatRelativeTimeId(item.watchedAt)}',
                                style: const TextStyle(
                                  color: AppColors.textDim,
                                  fontSize: AppType.captionSize,
                                  fontFeatures: kTabularFigures,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            item.seriesTitle.isNotEmpty
                                ? item.seriesTitle
                                : item.entryTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.bodyLgStrong.copyWith(
                                color: AppColors.textPrimary,
                                letterSpacing: -0.1),
                          ),
                          const SizedBox(height: 5),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white
                                      .withValues(alpha: AppAlpha.borderSubtle),
                                  borderRadius:
                                      BorderRadius.circular(AppRadius.chip),
                                ),
                                child: Text(
                                  item.entryTitle.isNotEmpty
                                      ? item.entryTitle
                                      : 'Lanjut',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppType.caption.copyWith(
                                      color: AppColors.textSecondary,
                                      fontFeatures: kTabularFigures),
                                ),
                              ),
                              if (progressChip != null)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6.5,
                                    vertical: 2.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: progressChipColor.withValues(
                                        alpha: AppAlpha.borderMedium),
                                    borderRadius:
                                        BorderRadius.circular(AppRadius.chip),
                                  ),
                                  child: Text(
                                    progressChip,
                                    style: AppType.micro.copyWith(
                                        color: progressChipColor,
                                        fontFeatures: kTabularFigures),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: onRemove,
                      icon: const Icon(Icons.close_rounded, size: 17),
                      color: AppColors.textDim,
                      tooltip: 'Hapus dari riwayat',
                      constraints:
                          const BoxConstraints(minWidth: 34, minHeight: 34),
                      padding: EdgeInsets.zero,
                    ),
                  ],
                ),
              ),
              if (showProgressBar)
                SizedBox(
                  height: 2.2,
                  width: double.infinity,
                  child: LinearProgressIndicator(
                    value: progressRatio,
                    backgroundColor:
                        Colors.white.withValues(alpha: AppAlpha.faint),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      progressChipColor.withValues(alpha: AppAlpha.scrim),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
