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
import '../../../data/models/library_models.dart';
import '../../../data/models/manga_models.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/poster_image.dart';
import '../../widgets/pulse_skeleton.dart';
import '../../widgets/segmented_tab_bar.dart';
import '../../widgets/top_banner.dart';
import '../../../core/theme/app_tokens.dart';

class MangaDetailScreen extends ConsumerStatefulWidget {
  const MangaDetailScreen({
    super.key,
    required this.mangaId,
    this.initialPoster,
    this.initialTitle,
    this.heroTag,
  });

  final String mangaId;
  final String? initialPoster;
  final String? initialTitle;
  final String? heroTag;

  @override
  ConsumerState<MangaDetailScreen> createState() => _MangaDetailScreenState();
}

class _MangaDetailScreenState extends ConsumerState<MangaDetailScreen> {
  MangaDetail? _detail;
  bool _loadingDetail = true;
  bool _detailError = false;

  List<ChapterItem> _chapters = const [];
  bool _loadingChapters = true;
  bool _chaptersError = false;

  bool _descExpanded = false;
  String _activeTab = 'chapters';
  bool _newestFirst = true;
  String _chQuery = '';
  int _visibleCount = AppConstants.initialVisibleEntries;
  final TextEditingController _chSearchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Parallel non-blocking: detail header tampil duluan saat cursor chapter (bisa 3800+ ch) diambil.
    _loadDetail();
    _loadChapters();
  }

  @override
  void dispose() {
    _chSearchController.dispose();
    super.dispose();
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loadingDetail = true;
      _detailError = false;
    });
    final res = await ref
        .read(mangaRepositoryProvider)
        .fetchMangaDetail(widget.mangaId);
    if (!mounted) return;
    setState(() {
      _detail = res;
      _loadingDetail = false;
      _detailError = res == null;
    });
  }

  Future<void> _loadChapters() async {
    setState(() {
      _loadingChapters = true;
      _chaptersError = false;
    });
    final res = await ref
        .read(mangaRepositoryProvider)
        .fetchAllChapters(widget.mangaId);
    if (!mounted) return;
    setState(() {
      _chapters = res ?? const [];
      _loadingChapters = false;
      _chaptersError = res == null;
    });
  }

  ChapterItem? get _firstChapter {
    if (_chapters.isEmpty) return null;
    var minCh = _chapters.first;
    for (final ch in _chapters) {
      if (ch.numericOrder < minCh.numericOrder) minCh = ch;
    }
    return minCh;
  }

  List<ChapterItem> get _filteredChapters {
    final sorted = List<ChapterItem>.from(_chapters);
    sorted.sort(
      (a, b) => _newestFirst
          ? b.numericOrder.compareTo(a.numericOrder)
          : a.numericOrder.compareTo(b.numericOrder),
    );
    final q = _chQuery.trim().toLowerCase();
    if (q.isEmpty) return sorted;
    return sorted.where((c) {
      return c.chapterNumber.toLowerCase().contains(q) ||
          c.chapterTitle.toLowerCase().contains(q) ||
          'ch ${c.chapterNumber}'.toLowerCase().contains(q) ||
          'chapter ${c.chapterNumber}'.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final poster = (detail?.coverUrl.isNotEmpty ?? false)
        ? detail!.coverUrl
        : (widget.initialPoster ?? '');
    final title = detail?.title ?? widget.initialTitle ?? '';
    final rating = formatDetailRating(detail?.userRate);

    final bookmarks = ref.watch(bookmarksProvider);
    final isBookmarked = bookmarks.any(
      (b) => b.mediaId == widget.mangaId && b.source == MediaSource.belloreaper,
    );
    final history = ref.watch(historyProvider);
    final entryProgressMap = ref.watch(entryProgressProvider);
    HistoryItem? resumeItem;
    for (final h in history) {
      if (h.source == MediaSource.belloreaper && h.seriesId == widget.mangaId) {
        resumeItem = h;
        break;
      }
    }

    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final filtered = _filteredChapters;
    final displayed = filtered.take(_visibleCount).toList();
    final remaining = (filtered.length - displayed.length).clamp(0, 99999);
    final firstCh = _firstChapter;
    final chapterCountDisplay =
        _chapters.isNotEmpty ? _chapters.length : (detail?.totalChapters ?? 0);

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: CustomScrollView(
        slivers: [
          // Blurred Backdrop + Header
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
                      Row(
                        children: [
                          _CircleBtn(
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
                              'Belloreaper',
                              style: AppType.captionStrong.copyWith(
                                  color: AppColors.textSecondary,
                                  letterSpacing: -0.1),
                            ),
                          ),
                          const Spacer(),
                          if (detail != null)
                            _CircleBtn(
                              icon: Icons.share_outlined,
                              tooltip: 'Bagikan',
                              onTap: () {
                                Share.share(
                                  'Baca ${detail.title} di BelloNime!\n'
                                  'https://bellonime.vercel.app/belloreaper/manga/${Uri.encodeComponent(widget.mangaId)}',
                                );
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 18),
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
                                      if (detail != null) _buildMetaRow(detail),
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
                                      PulseSkeleton(height: 14, width: 110),
                                    ],
                                  ),
                                if (detail?.alternativeTitle?.isNotEmpty ==
                                    true) ...[
                                  const SizedBox(height: 5),
                                  Text(
                                    detail!.alternativeTitle!,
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
                                    detail.genres.isNotEmpty) ...[
                                  const SizedBox(height: 11),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 0,
                                    children: [
                                      for (final g in detail.genres)
                                        Semantics(
                                          button: true,
                                          label: 'Genre ${g.name}',
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTap: () {
                                              if (g.slug.isEmpty) return;
                                              AppHaptics.selection();
                                              ref
                                                  .read(
                                                      pendingGenreFilterProvider
                                                          .notifier)
                                                  .state = (
                                                source: MediaSource.belloreaper,
                                                genreId: g.slug,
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
                                                      g.name,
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

          if (_loadingDetail && detail == null)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 22, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PulseSkeleton(
                        height: 46,
                        borderRadius:
                            BorderRadius.all(Radius.circular(AppRadius.card))),
                    SizedBox(height: 10),
                    PulseSkeleton(height: 40),
                    SizedBox(height: 18),
                    PulseSkeleton(height: 12),
                    SizedBox(height: 8),
                    PulseSkeleton(height: 12),
                  ],
                ),
              ),
            )
          else if (_detailError &&
              detail == null &&
              _chapters.isEmpty &&
              !_loadingChapters)
            // Error penuh hanya bila tidak ada chapter yang bisa ditampilkan.
            // Bila chapter sudah termuat, lanjut ke tampilan normal dengan
            // banner error detail di atasnya.
            SliverToBoxAdapter(
              child: ErrorStateView(
                title: 'Gagal memuat detail komik',
                message: 'Pastikan koneksi stabil lalu coba lagi.',
                onAction: () {
                  _loadDetail();
                  _loadChapters();
                },
              ),
            )
          else ...[
            // CTAs + Description + Tabs
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_detailError && detail == null) ...[
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                        decoration: BoxDecoration(
                          color: AppColors.danger
                              .withValues(alpha: AppAlpha.subtle),
                          borderRadius: BorderRadius.circular(AppRadius.card),
                          border: Border.all(
                            color: AppColors.danger
                                .withValues(alpha: AppAlpha.medium),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.cloud_off_rounded,
                              size: 17,
                              color: AppColors.danger,
                            ),
                            const SizedBox(width: 9),
                            const Expanded(
                              child: Text(
                                'Detail komik gagal dimuat. Daftar chapter tetap bisa dibaca.',
                                style: TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: AppType.bodySize,
                                  height: 1.35,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _loadDetail,
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.white,
                                minimumSize: const Size(48, 48),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                              ),
                              child: const Text(
                                'Coba lagi',
                                style: AppType.bodyStrong,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (resumeItem != null || firstCh != null)
                      FilledButton.icon(
                        onPressed: () {
                          AppHaptics.light();
                          final targetId =
                              resumeItem?.entryId ?? firstCh!.chapterId;
                          context.push(
                            AppRoutes.mangaRead(
                              targetId,
                              mangaId: widget.mangaId,
                              title: detail?.title ?? title,
                              poster: poster,
                            ),
                          );
                        },
                        icon: const Icon(Icons.menu_book_rounded, size: 19),
                        label: Text(
                          _buildCtaLabel(resumeItem, firstCh),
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
                      )
                    else if (_loadingChapters)
                      const PulseSkeleton(
                        height: 46,
                        borderRadius:
                            BorderRadius.all(Radius.circular(AppRadius.card)),
                      ),
                    const SizedBox(height: 10),
                    Material(
                      color: isBookmarked
                          ? AppColors.surfaceActive
                          : AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadius.card),
                      child: InkWell(
                        onTap: detail == null
                            ? null
                            : () async {
                                AppHaptics.selection();
                                final added = await ref
                                    .read(bookmarksProvider.notifier)
                                    .toggle(
                                      BookmarkItem(
                                        mediaId: widget.mangaId,
                                        title: detail.title,
                                        poster: detail.coverUrl,
                                        source: MediaSource.belloreaper,
                                        addedAt: DateTime.now()
                                            .millisecondsSinceEpoch,
                                        status: detail.statusLabel,
                                        type: detail.formatLabel,
                                        score: formatScore(detail.userRate),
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
                        borderRadius: BorderRadius.circular(AppRadius.card),
                        child: Container(
                          height: 40,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(AppRadius.card),
                            border: Border.all(
                              color: isBookmarked
                                  ? AppColors.borderStrong
                                  : AppColors.borderSubtle,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                isBookmarked
                                    ? Icons.bookmark_rounded
                                    : Icons.bookmark_border_rounded,
                                size: 17,
                                color: isBookmarked
                                    ? Colors.white
                                    : AppColors.textSecondary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                isBookmarked
                                    ? 'Tersimpan di Bookmark'
                                    : 'Simpan ke Bookmark',
                                style: AppType.body.copyWith(
                                    color: isBookmarked
                                        ? Colors.white
                                        : AppColors.textSecondary),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (detail != null && detail.description.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      GestureDetector(
                        onTap: () =>
                            setState(() => _descExpanded = !_descExpanded),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              detail.description,
                              maxLines: _descExpanded ? null : 3,
                              overflow: _descExpanded
                                  ? TextOverflow.visible
                                  : TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.textFaint,
                                fontSize: AppType.bodyLgSize,
                                height: 1.56,
                                letterSpacing: -0.05,
                              ),
                            ),
                            if (detail.description.length > 160) ...[
                              const SizedBox(height: 5),
                              Text(
                                _descExpanded ? 'Ringkas' : 'Selengkapnya',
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
                          id: 'chapters',
                          label: 'Chapter',
                          count: chapterCountDisplay > 0
                              ? chapterCountDisplay
                              : null,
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

            if (_activeTab == 'chapters') ...[
              if (_loadingChapters && _chapters.isEmpty)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, bottomInset + 32),
                  sliver: SliverGrid(
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      mainAxisExtent: 54,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (_, __) => const PulseSkeleton(
                        borderRadius:
                            BorderRadius.all(Radius.circular(AppRadius.card)),
                      ),
                      childCount: 10,
                    ),
                  ),
                )
              else if (_chaptersError && _chapters.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: bottomInset + 28),
                    child: ErrorStateView(
                      title: 'Gagal memuat daftar chapter',
                      onAction: _loadChapters,
                      compact: true,
                    ),
                  ),
                )
              else if (_chapters.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: bottomInset + 28),
                    child: const ErrorStateView(
                      icon: Icons.menu_book_outlined,
                      title: 'Belum ada chapter',
                      compact: true,
                    ),
                  ),
                )
              else ...[
                // Balanced search (> 20 ch) + sort bar
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
                    child: Row(
                      children: [
                        if (_chapters.length > 20) ...[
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
                                controller: _chSearchController,
                                textAlignVertical: TextAlignVertical.center,
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: AppType.bodyLgSize,
                                  height: 1.2,
                                ),
                                cursorColor: Colors.white,
                                decoration: InputDecoration(
                                  isDense: true,
                                  hintText: 'Cari chapter...',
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
                                  suffixIcon: _chQuery.isNotEmpty
                                      ? IconButton(
                                          onPressed: () {
                                            _chSearchController.clear();
                                            setState(() => _chQuery = '');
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
                                  _chQuery = v;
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
                                  filtered.map((c) => c.numericOrder),
                                  prefix: 'Ch.',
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

                if (displayed.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.only(bottom: bottomInset + 24),
                      child: ErrorStateView(
                        icon: Icons.search_off_rounded,
                        title: 'Chapter tidak ditemukan',
                        message: 'Tidak ada chapter cocok dengan "$_chQuery".',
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
                        mainAxisExtent: 66,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final ch = displayed[index];
                          final isCurrent = resumeItem?.entryId == ch.chapterId;
                          final savedProg =
                              entryProgressMap[EntryProgress.keyOf(
                            MediaSource.belloreaper,
                            ch.chapterId,
                          )];
                          final prog = savedProg ??
                              (isCurrent &&
                                      resumeItem?.lastPageIndex != null &&
                                      (resumeItem?.totalPages ?? 0) > 0
                                  ? EntryProgress(
                                      position: resumeItem!.lastPageIndex! + 1,
                                      total: resumeItem.totalPages!,
                                      updatedAt: resumeItem.watchedAt,
                                    )
                                  : null);
                          final hasProg = prog != null && prog.total > 0;
                          final isDone = prog?.isMangaCompleted ?? false;
                          final progColor = isDone
                              ? AppColors.emerald
                              : MediaSource.belloreaper.accentColor;
                          final sub = ch.hasUniqueTitle
                              ? ch.chapterTitle
                              : formatShortDateId(ch.releaseDate);
                          final String? secondLine = hasProg
                              ? (isDone
                                  ? 'Selesai · ${prog.total} hal.'
                                  : 'Hal. ${prog.position.clamp(1, prog.total)}/${prog.total}')
                              : sub;

                          return Material(
                            color: isCurrent
                                ? AppColors.surfaceActive
                                : AppColors.surface,
                            borderRadius: BorderRadius.circular(AppRadius.card),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () {
                                AppHaptics.selection();
                                context.push(
                                  AppRoutes.mangaRead(
                                    ch.chapterId,
                                    mangaId: widget.mangaId,
                                    title: detail?.title ?? title,
                                    poster: poster,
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
                                    color: isCurrent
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
                                          vertical: 8,
                                        ),
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    'Ch. ${ch.chapterNumber}',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: AppType.bodyLgStrong
                                                        .copyWith(
                                                            color: isCurrent || hasProg
                                                                ? AppColors
                                                                    .textPrimary
                                                                : AppColors
                                                                    .textSecondary,
                                                            letterSpacing: -0.1,
                                                            fontFeatures:
                                                                kTabularFigures),
                                                  ),
                                                ),
                                                Icon(
                                                  isDone
                                                      ? Icons
                                                          .check_circle_rounded
                                                      : Icons
                                                          .chevron_right_rounded,
                                                  size: isDone ? 14.5 : 15,
                                                  color: isDone
                                                      ? AppColors.emerald
                                                      : (isCurrent
                                                          ? Colors.white
                                                          : AppColors.textDim),
                                                ),
                                              ],
                                            ),
                                            if (secondLine != null &&
                                                secondLine.isNotEmpty) ...[
                                              const SizedBox(height: 2.5),
                                              Text(
                                                secondLine,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: hasProg
                                                      ? progColor
                                                      : AppColors.textGhost,
                                                  fontSize: AppType.microSize,
                                                  fontWeight: hasProg
                                                      ? FontWeight.w600
                                                      : FontWeight.w400,
                                                  fontFeatures: kTabularFigures,
                                                ),
                                              ),
                                            ],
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
                        childCount: displayed.length,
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
            ] else if (detail != null) ...[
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
                        const _MangaInfoRow(
                            label: 'Sumber', value: 'Belloreaper'),
                        _MangaInfoRow(
                            label: 'Status', value: detail.statusLabel),
                        _MangaInfoRow(
                            label: 'Format', value: detail.formatLabel),
                        _MangaInfoRow(
                            label: 'Tahun Rilis', value: detail.releaseYear),
                        _MangaInfoRow(
                          label: 'Total Chapter',
                          value: chapterCountDisplay > 0
                              ? '$chapterCountDisplay'
                              : '-',
                        ),
                        _MangaInfoRow(
                            label: 'Skor', value: formatScore(detail.userRate)),
                        _MangaInfoRow(
                            label: 'Penulis', value: detail.authorsLabel),
                        _MangaInfoRow(
                          label: 'Ilustrator',
                          value: detail.artistsLabel,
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

  String _buildCtaLabel(HistoryItem? resume, ChapterItem? firstCh) {
    if (resume != null) {
      final base =
          resume.entryTitle.isNotEmpty ? resume.entryTitle : 'Lanjut Baca';
      final hasPage = resume.lastPageIndex != null &&
          resume.totalPages != null &&
          resume.totalPages! > 0;
      if (hasPage) {
        final p = (resume.lastPageIndex! + 1).clamp(1, resume.totalPages!);
        return 'Lanjut · $base (Hal. $p)';
      }
      return 'Lanjut · $base';
    }
    return 'Mulai Baca · Ch. ${firstCh!.chapterNumber}';
  }

  Widget _buildMetaRow(MangaDetail d) {
    final parts = <String>[d.statusLabel, d.formatLabel];
    if (d.releaseYear != null && d.releaseYear!.isNotEmpty) {
      parts.add(d.releaseYear!);
    }
    return Text(
      parts.join(' · '),
      style: AppType.caption
          .copyWith(color: AppColors.textDim, fontFeatures: kTabularFigures),
    );
  }
}

class _CircleBtn extends StatelessWidget {
  const _CircleBtn({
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

class _MangaInfoRow extends StatelessWidget {
  const _MangaInfoRow({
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
