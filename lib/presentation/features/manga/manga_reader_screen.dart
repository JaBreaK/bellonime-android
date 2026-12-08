import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_haptics.dart';
import '../../../core/utils/formatters.dart';
import '../../../data/models/library_models.dart';
import '../../../data/models/manga_models.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/top_banner.dart';

class MangaReaderScreen extends ConsumerStatefulWidget {
  const MangaReaderScreen({
    super.key,
    required this.chapterId,
    this.initialMangaId,
    this.initialMangaTitle,
    this.initialPoster,
  });

  final String chapterId;
  final String? initialMangaId;
  final String? initialMangaTitle;
  final String? initialPoster;

  @override
  ConsumerState<MangaReaderScreen> createState() => _MangaReaderScreenState();
}

class _MangaReaderScreenState extends ConsumerState<MangaReaderScreen> {
  late final HistoryNotifier _historyNotifier;

  ChapterDetail? _chapter;
  bool _loading = true;
  bool _hasError = false;

  String _mangaId = '';
  String _mangaTitle = '';
  String _poster = '';

  bool _showHud = true;
  int _currentPage = 0;
  bool _isZoomed = false;
  Offset? _webtoonDoubleTapPos;

  final ScrollController _webtoonScroll = ScrollController();
  final TransformationController _webtoonTransform = TransformationController();
  PageController? _pageController;

  final Map<int, double> _aspectRatios = {};
  final Set<int> _precachedIndices = {};
  Timer? _savePageTimer;

  // Auto-scroll Webtoon halus (1x / 1.5x / 2x) + prefetch chapter berikutnya
  bool _autoScrolling = false;
  double _autoScrollSpeed = 1.0;
  Timer? _autoScrollTimer;
  String? _prefetchedNextChapterId;

  // Lazy-loaded chapter list (hanya diambil saat drawer dibuka).
  List<ChapterItem>? _allChapters;
  bool _loadingChapters = false;

  @override
  void initState() {
    super.initState();
    _historyNotifier = ref.read(historyProvider.notifier);
    _mangaId = widget.initialMangaId ?? '';
    _mangaTitle = widget.initialMangaTitle ?? '';
    _poster = widget.initialPoster ?? '';

    _webtoonScroll.addListener(_onWebtoonScroll);
    _webtoonTransform.addListener(_onTransformChanged);
    if (ref.read(appSettingsProvider).wakelockEnabled) {
      _enableWakelock();
    }
    _applySystemUi(visible: true);
    _loadChapter();
  }

  @override
  void dispose() {
    _savePageTimer?.cancel();
    _autoScrollTimer?.cancel();
    _flushPageProgress();
    _webtoonScroll.removeListener(_onWebtoonScroll);
    _webtoonScroll.dispose();
    _webtoonTransform.removeListener(_onTransformChanged);
    _webtoonTransform.dispose();
    _pageController?.dispose();
    _disableWakelock();
    _restoreSystemUi();
    super.dispose();
  }

  Future<void> _enableWakelock() async {
    try {
      await WakelockPlus.enable();
    } catch (_) {}
  }

  Future<void> _disableWakelock() async {
    try {
      await WakelockPlus.disable();
    } catch (_) {}
  }

  void _applySystemUi({required bool visible}) {
    if (visible) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setSystemUIOverlayStyle(AppTheme.defaultSystemUi);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  void _restoreSystemUi() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(AppTheme.defaultSystemUi);
  }

  void _onTransformChanged() {
    final scale = _webtoonTransform.value.getMaxScaleOnAxis();
    final zoomed = scale > 1.03;
    if (zoomed != _isZoomed && mounted) {
      setState(() => _isZoomed = zoomed);
    }
  }

  Future<void> _loadChapter() async {
    setState(() {
      _loading = true;
      _hasError = false;
      _aspectRatios.clear();
      _precachedIndices.clear();
    });

    final ch = await ref.read(mangaRepositoryProvider).fetchChapterDetail(widget.chapterId);
    if (!mounted) return;

    if (ch == null) {
      setState(() {
        _loading = false;
        _hasError = true;
      });
      return;
    }

    final resolvedMangaId = ch.mangaId.isNotEmpty ? ch.mangaId : _mangaId;
    final saved = _historyNotifier.findForChapter(widget.chapterId);
    final total = ch.imageUrls.length;
    final resumeIndex = (saved?.lastPageIndex != null && total > 0)
        ? saved!.lastPageIndex!.clamp(0, total - 1)
        : 0;

    _pageController?.dispose();
    _pageController = PageController(initialPage: resumeIndex);

    setState(() {
      _chapter = ch;
      _mangaId = resolvedMangaId;
      _currentPage = resumeIndex;
      _loading = false;
    });

    // Simpan riwayat awal segera dengan judul/poster yang tersedia
    await _recordHistory(ch, totalPages: total, pageIndex: resumeIndex);

    // Ambil detail manga di background untuk memastikan judul asli & cover portrait tersimpan
    if (resolvedMangaId.isNotEmpty) {
      _syncMangaMetadata(resolvedMangaId, ch);
    }

    // Auto-resume posisi halaman di Webtoon mode + precache 3 halaman ke depan
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _precacheAhead(resumeIndex);
      if (resumeIndex > 0 && ref.read(readerModeProvider) == ReaderMode.webtoon) {
        _jumpWebtoonToPage(resumeIndex, animate: false);
        showTopRightBanner(
          context,
          message: 'Melanjutkan dari halaman ${resumeIndex + 1}',
          icon: Icons.auto_stories_outlined,
        );
      }
    });
  }

  void _startAutoScroll() {
    if (ref.read(readerModeProvider) != ReaderMode.webtoon) return;
    _autoScrollTimer?.cancel();
    setState(() {
      _autoScrolling = true;
      _showHud = false;
    });
    _applySystemUi(visible: false);
    _autoScrollTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted || !_autoScrolling || !_webtoonScroll.hasClients) {
        _stopAutoScroll(silent: true);
        return;
      }
      final pos = _webtoonScroll.position;
      if (pos.pixels >= pos.maxScrollExtent - 2) {
        _stopAutoScroll();
        return;
      }
      final step = 1.35 * _autoScrollSpeed;
      _webtoonScroll.jumpTo((pos.pixels + step).clamp(0.0, pos.maxScrollExtent));
    });
  }

  void _stopAutoScroll({bool silent = false}) {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    if (_autoScrolling && mounted && !silent) {
      setState(() => _autoScrolling = false);
    } else {
      _autoScrolling = false;
    }
  }

  void _cycleAutoScrollSpeed() {
    AppHaptics.selection();
    final next = _autoScrollSpeed == 1.0
        ? 1.5
        : (_autoScrollSpeed == 1.5 ? 2.0 : 1.0);
    setState(() => _autoScrollSpeed = next);
    showTopRightBanner(
      context,
      message: 'Auto-scroll ${next == next.truncateToDouble() ? '${next.toInt()}×' : '$next×'}',
      icon: Icons.speed_rounded,
      duration: const Duration(milliseconds: 1400),
    );
  }

  Future<void> _syncMangaMetadata(String mangaId, ChapterDetail ch) async {
    final detail = await ref.read(mangaRepositoryProvider).fetchMangaDetail(mangaId);
    if (!mounted || detail == null) return;
    final updatedTitle = detail.title.trim().isNotEmpty ? detail.title.trim() : _mangaTitle;
    final updatedPoster =
        detail.coverUrl.trim().isNotEmpty ? detail.coverUrl.trim() : _poster;
    setState(() {
      _mangaTitle = updatedTitle;
      _poster = updatedPoster;
    });
    // Perbarui judul & cover di riwayat tanpa mereset lastPageIndex
    await _recordHistory(ch, totalPages: ch.imageUrls.length);
  }

  Future<void> _recordHistory(
    ChapterDetail ch, {
    required int totalPages,
    int? pageIndex,
  }) async {
    final safeTitle = _mangaTitle.trim().isNotEmpty ? _mangaTitle.trim() : 'Komik';
    final entryLabel =
        ch.chapterNumber.isNotEmpty ? 'Ch. ${ch.chapterNumber}' : ch.displayLabel;
    await _historyNotifier.upsert(
      HistoryItem(
        entryId: widget.chapterId,
        entryTitle: entryLabel,
        seriesId: _mangaId.isNotEmpty ? _mangaId : ch.mangaId,
        seriesTitle: safeTitle,
        poster: _poster,
        source: MediaSource.belloreaper,
        watchedAt: DateTime.now().millisecondsSinceEpoch,
        lastPageIndex: pageIndex,
        totalPages: totalPages > 0 ? totalPages : null,
      ),
    );
  }

  double _estimatedPageHeight(int index, double screenWidth) {
    final ratio = _aspectRatios[index] ?? 0.68;
    return (screenWidth / ratio).clamp(220.0, screenWidth * 4.5);
  }

  void _onWebtoonScroll() {
    final ch = _chapter;
    if (ch == null || ch.imageUrls.isEmpty || !_webtoonScroll.hasClients) return;

    final screenWidth = MediaQuery.sizeOf(context).width;
    final targetY = _webtoonScroll.offset + MediaQuery.sizeOf(context).height * 0.28;
    var acc = 0.0;
    var found = ch.imageUrls.length - 1;
    for (var i = 0; i < ch.imageUrls.length; i++) {
      final h = _estimatedPageHeight(i, screenWidth);
      if (targetY < acc + h) {
        found = i;
        break;
      }
      acc += h;
    }

    if (found != _currentPage) {
      setState(() => _currentPage = found);
      _precacheAhead(found);
      _scheduleSavePageProgress(found);
    }
  }

  void _jumpWebtoonToPage(int index, {bool animate = true}) {
    final ch = _chapter;
    if (ch == null || !_webtoonScroll.hasClients) return;
    final clamped = index.clamp(0, (ch.imageUrls.length - 1).clamp(0, 99999));
    final screenWidth = MediaQuery.sizeOf(context).width;
    var offset = 0.0;
    for (var i = 0; i < clamped; i++) {
      offset += _estimatedPageHeight(i, screenWidth);
    }
    final maxScroll = _webtoonScroll.position.maxScrollExtent;
    final target = offset.clamp(0.0, maxScroll > 0 ? maxScroll : offset);
    if (animate) {
      _webtoonScroll.animateTo(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    } else {
      _webtoonScroll.jumpTo(target);
    }
  }

  void _precacheAhead(int currentIndex) {
    final ch = _chapter;
    if (ch == null || !mounted) return;
    for (var delta = 1; delta <= 3; delta++) {
      final idx = currentIndex + delta;
      if (idx >= ch.imageUrls.length) break;
      if (!_precachedIndices.add(idx)) continue;
      final url = ch.imageUrls[idx];
      _precacheUrl(url);
    }
    // Prefetch metadata + 3 gambar awal chapter berikutnya saat pembaca mencapai >= 60% chapter
    final nextId = ch.nextChapterId;
    if (nextId != null &&
        nextId.isNotEmpty &&
        _prefetchedNextChapterId != nextId &&
        (ch.imageUrls.length <= 5 || currentIndex >= (ch.imageUrls.length * 0.6).floor())) {
      _prefetchedNextChapterId = nextId;
      _prefetchNextChapter(nextId);
    }
  }

  Future<void> _prefetchNextChapter(String nextChapterId) async {
    final next = await ref.read(mangaRepositoryProvider).prefetchChapter(nextChapterId);
    if (!mounted || next == null) return;
    for (final url in next.imageUrls.take(3)) {
      _precacheUrl(url);
    }
  }

  Future<void> _precacheUrl(String url) async {
    try {
      await precacheImage(
        CachedNetworkImageProvider(
          url,
          cacheManager: readerCacheManager,
          headers: const {'User-Agent': AppConstants.userAgent},
        ),
        context,
      );
    } catch (_) {}
  }

  void _scheduleSavePageProgress(int pageIndex) {
    _savePageTimer?.cancel();
    _savePageTimer = Timer(const Duration(milliseconds: 500), () {
      _flushPageProgress(overridePage: pageIndex);
    });
  }

  void _flushPageProgress({int? overridePage}) {
    final total = _chapter?.imageUrls.length ?? 0;
    if (total <= 0) return;
    final page = (overridePage ?? _currentPage).clamp(0, total - 1);
    _historyNotifier.updateMangaPage(
      chapterId: widget.chapterId,
      pageIndex: page,
      totalPages: total,
    );
  }

  void _toggleHud() {
    final next = !_showHud;
    setState(() => _showHud = next);
    _applySystemUi(visible: next);
  }

  void _openChapter(String chapterId) {
    AppHaptics.light();
    _flushPageProgress();
    context.pushReplacement(
      AppRoutes.mangaRead(
        chapterId,
        mangaId: _mangaId,
        title: _mangaTitle,
        poster: _poster,
      ),
    );
  }

  Future<void> _openChapterDrawer() async {
    AppHaptics.selection();
    if (_allChapters == null && !_loadingChapters && _mangaId.isNotEmpty) {
      _loadingChapters = true;
      ref.read(mangaRepositoryProvider).fetchAllChapters(_mangaId).then((res) {
        if (!mounted) return;
        setState(() {
          _allChapters = res ?? const [];
          _loadingChapters = false;
        });
      });
    }

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _ChapterListSheet(
        mangaId: _mangaId,
        currentChapterId: widget.chapterId,
        initialChapters: _allChapters,
        onChaptersLoaded: (list) {
          if (mounted) {
            setState(() {
              _allChapters = list;
              _loadingChapters = false;
            });
          }
        },
        onSelect: (ch) {
          Navigator.of(ctx).pop();
          if (ch.chapterId != widget.chapterId) {
            _openChapter(ch.chapterId);
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(readerModeProvider);
    final chapter = _chapter;
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final totalPages = chapter?.imageUrls.length ?? 0;

    return Scaffold(
      backgroundColor: AppColors.readerBg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_loading)
            const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                  ),
                  SizedBox(height: 12),
                  Text(
                    'Memuat chapter...',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12.5),
                  ),
                ],
              ),
            )
          else if (_hasError || chapter == null)
            ErrorStateView(
              title: 'Gagal memuat chapter',
              message: 'Periksa koneksi internetmu lalu coba lagi.',
              onAction: _loadChapter,
            )
          else if (chapter.imageUrls.isEmpty)
            ErrorStateView(
              icon: Icons.broken_image_outlined,
              title: 'Halaman chapter kosong',
              message: 'Sumber belum menyediakan gambar untuk chapter ini.',
              actionLabel: 'Kembali',
              onAction: () => context.pop(),
            )
          else if (mode == ReaderMode.webtoon)
            Listener(
              onPointerDown: (_) {
                if (_autoScrolling) _stopAutoScroll();
              },
              child: GestureDetector(
                onTap: _toggleHud,
                onDoubleTapDown: (details) => _webtoonDoubleTapPos = details.localPosition,
                onDoubleTap: () {
                  if (_isZoomed) {
                    _webtoonTransform.value = Matrix4.identity();
                  } else {
                    final size = MediaQuery.sizeOf(context);
                    final pos = _webtoonDoubleTapPos ??
                        Offset(size.width / 2, size.height / 2);
                    const scale = 2.0;
                    final tx = (-pos.dx * (scale - 1))
                        .clamp(-size.width * (scale - 1), 0.0);
                    final ty = (-pos.dy * (scale - 1))
                        .clamp(-size.height * (scale - 1), 0.0);
                    _webtoonTransform.value = Matrix4.diagonal3Values(scale, scale, 1.0)
                      ..setTranslationRaw(tx, ty, 0.0);
                  }
                },
                behavior: HitTestBehavior.translucent,
                child: InteractiveViewer(
                  transformationController: _webtoonTransform,
                  minScale: 1.0,
                  maxScale: 3.0,
                  panEnabled: _isZoomed,
                  child: ListView.builder(
                    controller: _webtoonScroll,
                    padding: EdgeInsets.only(top: topInset + 64, bottom: bottomInset + 24),
                    cacheExtent: 1400,
                    itemCount: totalPages + 1,
                    itemBuilder: (context, index) {
                      if (index == totalPages) {
                        return _ChapterEndFooter(
                          chapter: chapter,
                          mangaId: _mangaId,
                          mangaTitle: _mangaTitle,
                          poster: _poster,
                          onOpenChapter: _openChapter,
                        );
                      }
                      return _FullResReaderPage(
                        key: ValueKey('wt-${widget.chapterId}-$index'),
                        url: chapter.imageUrls[index],
                        pageNumber: index + 1,
                        cachedAspectRatio: _aspectRatios[index],
                        onAspectRatioKnown: (ratio) {
                          if (_aspectRatios[index] != ratio) {
                            _aspectRatios[index] = ratio;
                          }
                        },
                      );
                    },
                  ),
                ),
              ),
            )
          else
            // Paged mode (horizontal swipe + tap zona kiri/tengah/kanan + zoom)
            PageView.builder(
              controller: _pageController,
              itemCount: totalPages,
              onPageChanged: (index) {
                setState(() => _currentPage = index);
                _precacheAhead(index);
                _scheduleSavePageProgress(index);
              },
              itemBuilder: (context, index) {
                return _ZoomablePagedPage(
                  url: chapter.imageUrls[index],
                  pageNumber: index + 1,
                  chapterId: widget.chapterId,
                  cachedAspectRatio: _aspectRatios[index],
                  onAspectRatioKnown: (ratio) => _aspectRatios[index] = ratio,
                  onTapLeft: () {
                    if (index > 0) {
                      _pageController?.previousPage(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                      );
                    } else if (chapter.prevChapterId != null) {
                      _openChapter(chapter.prevChapterId!);
                    }
                  },
                  onTapRight: () {
                    if (index < totalPages - 1) {
                      _pageController?.nextPage(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                      );
                    } else if (chapter.nextChapterId != null) {
                      _openChapter(chapter.nextChapterId!);
                    }
                  },
                  onTapCenter: _toggleHud,
                );
              },
            ),

          // Mini page indicator saat HUD tersembunyi
          if (!_showHud && totalPages > 0)
            Positioned(
              right: 12,
              bottom: bottomInset + 10,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.68),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.6),
                  ),
                  child: Text(
                    '${_currentPage + 1}/$totalPages',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      fontFeatures: kTabularFigures,
                    ),
                  ),
                ),
              ),
            ),

          // Top HUD bar
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_showHud,
              child: AnimatedSlide(
                duration: const Duration(milliseconds: 190),
                curve: Curves.easeOutCubic,
                offset: _showHud ? Offset.zero : const Offset(0, -1),
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 170),
                  opacity: _showHud ? 1.0 : 0.0,
                  child: Container(
                    padding: EdgeInsets.fromLTRB(8, topInset + 6, 8, 10),
                    decoration: BoxDecoration(
                      color: AppColors.bgDeep.withValues(alpha: 0.92),
                      border: Border(
                        bottom: BorderSide(color: AppColors.borderSubtle),
                      ),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: () => context.pop(),
                          icon: const Icon(Icons.arrow_back_rounded, size: 21),
                          color: Colors.white,
                          tooltip: 'Kembali',
                        ),
                        Expanded(
                          child: GestureDetector(
                            onTap: _mangaId.isEmpty
                                ? null
                                : () => context.push(
                                      AppRoutes.mangaDetail(
                                        _mangaId,
                                        title: _mangaTitle,
                                        poster: _poster,
                                      ),
                                    ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _mangaTitle.isNotEmpty ? _mangaTitle : 'Belloreaper Reader',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (chapter != null)
                                  Text(
                                    chapter.hudSubtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppColors.textMuted,
                                      fontSize: 11.5,
                                      fontFeatures: kTabularFigures,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        // Mode toggle cukup di Bottom HUD (tanpa duplikasi di Top HUD agar judul lebih lega)
                        if (_mangaId.isNotEmpty)
                          IconButton(
                            onPressed: _openChapterDrawer,
                            tooltip: 'Daftar Chapter',
                            icon: const Icon(Icons.format_list_bulleted_rounded, size: 21),
                            color: Colors.white,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Bottom HUD bar (slider halaman + Prev / Mode / Next)
          if (chapter != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: !_showHud,
                child: AnimatedSlide(
                  duration: const Duration(milliseconds: 190),
                  curve: Curves.easeOutCubic,
                  offset: _showHud ? Offset.zero : const Offset(0, 1),
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 170),
                    opacity: _showHud ? 1.0 : 0.0,
                    child: Container(
                      padding: EdgeInsets.fromLTRB(14, 10, 14, bottomInset + 12),
                      decoration: BoxDecoration(
                        color: AppColors.bgDeep.withValues(alpha: 0.94),
                        border: Border(
                          top: BorderSide(color: AppColors.borderSubtle),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (totalPages > 1)
                            Row(
                              children: [
                                Text(
                                  'Hal. ${_currentPage + 1}',
                                  style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: kTabularFigures,
                                  ),
                                ),
                                Expanded(
                                  child: SliderTheme(
                                    data: SliderTheme.of(context).copyWith(
                                      activeTrackColor: Colors.white,
                                      inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
                                      thumbColor: Colors.white,
                                      overlayColor: Colors.white.withValues(alpha: 0.12),
                                      trackHeight: 2.5,
                                      thumbShape: const RoundSliderThumbShape(
                                        enabledThumbRadius: 6,
                                      ),
                                    ),
                                    child: Slider(
                                      min: 0,
                                      max: (totalPages - 1).toDouble(),
                                      value: _currentPage
                                          .clamp(0, totalPages - 1)
                                          .toDouble(),
                                      onChanged: (v) {
                                        final target = v.round();
                                        setState(() => _currentPage = target);
                                      },
                                      onChangeEnd: (v) {
                                        final target = v.round();
                                        if (mode == ReaderMode.paged) {
                                          _pageController?.jumpToPage(target);
                                        } else {
                                          _jumpWebtoonToPage(target, animate: false);
                                        }
                                        _precacheAhead(target);
                                        _scheduleSavePageProgress(target);
                                      },
                                    ),
                                  ),
                                ),
                                Text(
                                  '$totalPages',
                                  style: const TextStyle(
                                    color: AppColors.textDim,
                                    fontSize: 11.5,
                                    fontFeatures: kTabularFigures,
                                  ),
                                ),
                              ],
                            ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: _HudNavButton(
                                  label: chapter.prevChapterNumber != null
                                      ? 'Ch. ${chapter.prevChapterNumber}'
                                      : 'Prev',
                                  leadingIcon: Icons.chevron_left_rounded,
                                  onTap: chapter.prevChapterId != null
                                      ? () => _openChapter(chapter.prevChapterId!)
                                      : null,
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (mode == ReaderMode.webtoon) ...[
                                GestureDetector(
                                  onTap: () {
                                    AppHaptics.selection();
                                    if (_autoScrolling) {
                                      _stopAutoScroll();
                                    } else {
                                      _startAutoScroll();
                                    }
                                  },
                                  onLongPress: _cycleAutoScrollSpeed,
                                  child: Container(
                                    height: 40,
                                    padding: const EdgeInsets.symmetric(horizontal: 10),
                                    decoration: BoxDecoration(
                                      color: _autoScrolling
                                          ? Colors.white
                                          : AppColors.surface,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: _autoScrolling
                                            ? Colors.white
                                            : AppColors.borderSubtle,
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          _autoScrolling
                                              ? Icons.pause_rounded
                                              : Icons.slow_motion_video_rounded,
                                          size: 16,
                                          color: _autoScrolling
                                              ? AppColors.bgDeep
                                              : AppColors.textSecondary,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          _autoScrollSpeed ==
                                                  _autoScrollSpeed.truncateToDouble()
                                              ? '${_autoScrollSpeed.toInt()}×'
                                              : '$_autoScrollSpeed×',
                                          style: TextStyle(
                                            color: _autoScrolling
                                                ? AppColors.bgDeep
                                                : AppColors.textSecondary,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            fontFeatures: kTabularFigures,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              GestureDetector(
                                onTap: () {
                                  _stopAutoScroll();
                                  AppHaptics.selection();
                                  final cur = _currentPage;
                                  ref.read(readerModeProvider.notifier).toggle();
                                  WidgetsBinding.instance.addPostFrameCallback((_) {
                                    if (!mounted) return;
                                    if (ref.read(readerModeProvider) == ReaderMode.paged) {
                                      _pageController?.jumpToPage(cur);
                                    } else {
                                      _jumpWebtoonToPage(cur, animate: false);
                                    }
                                  });
                                },
                                child: Container(
                                  height: 40,
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  decoration: BoxDecoration(
                                    color: AppColors.surface,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: AppColors.borderSubtle),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    mode == ReaderMode.webtoon ? 'Webtoon' : 'Halaman',
                                    style: const TextStyle(
                                      color: AppColors.textSecondary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _HudNavButton(
                                  label: chapter.nextChapterNumber != null
                                      ? 'Ch. ${chapter.nextChapterNumber}'
                                      : 'Next',
                                  trailingIcon: Icons.chevron_right_rounded,
                                  solidWhite: chapter.nextChapterId != null,
                                  onTap: chapter.nextChapterId != null
                                      ? () => _openChapter(chapter.nextChapterId!)
                                      : null,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Wrapper halaman Paged mode dengan double-tap zoom 2.2x di titik ketukan.
class _ZoomablePagedPage extends StatefulWidget {
  const _ZoomablePagedPage({
    required this.url,
    required this.pageNumber,
    required this.chapterId,
    required this.onAspectRatioKnown,
    required this.onTapLeft,
    required this.onTapRight,
    required this.onTapCenter,
    this.cachedAspectRatio,
  });

  final String url;
  final int pageNumber;
  final String chapterId;
  final double? cachedAspectRatio;
  final ValueChanged<double> onAspectRatioKnown;
  final VoidCallback onTapLeft;
  final VoidCallback onTapRight;
  final VoidCallback onTapCenter;

  @override
  State<_ZoomablePagedPage> createState() => _ZoomablePagedPageState();
}

class _ZoomablePagedPageState extends State<_ZoomablePagedPage> {
  final TransformationController _controller = TransformationController();
  Offset? _doubleTapPos;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleDoubleTap() {
    final currentScale = _controller.value.getMaxScaleOnAxis();
    if (currentScale > 1.05) {
      _controller.value = Matrix4.identity();
      return;
    }
    final size = MediaQuery.sizeOf(context);
    final pos = _doubleTapPos ?? Offset(size.width / 2, size.height / 2);
    const scale = 2.2;
    final tx = (-pos.dx * (scale - 1)).clamp(-size.width * (scale - 1), 0.0);
    final ty = (-pos.dy * (scale - 1)).clamp(-size.height * (scale - 1), 0.0);
    _controller.value = Matrix4.diagonal3Values(scale, scale, 1.0)
      ..setTranslationRaw(tx, ty, 0.0);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onDoubleTapDown: (d) => _doubleTapPos = d.localPosition,
      onDoubleTap: _handleDoubleTap,
      onTapUp: (details) {
        if (_controller.value.getMaxScaleOnAxis() > 1.05) {
          widget.onTapCenter();
          return;
        }
        final w = MediaQuery.sizeOf(context).width;
        final dx = details.localPosition.dx;
        if (dx < w * 0.24) {
          widget.onTapLeft();
        } else if (dx > w * 0.76) {
          widget.onTapRight();
        } else {
          widget.onTapCenter();
        }
      },
      child: InteractiveViewer(
        transformationController: _controller,
        minScale: 1.0,
        maxScale: 3.5,
        child: Center(
          child: _FullResReaderPage(
            key: ValueKey('pg-${widget.chapterId}-${widget.pageNumber}'),
            url: widget.url,
            pageNumber: widget.pageNumber,
            fit: BoxFit.contain,
            cachedAspectRatio: widget.cachedAspectRatio,
            onAspectRatioKnown: widget.onAspectRatioKnown,
          ),
        ),
      ),
    );
  }
}

/// Halaman komik **100% full-res** (tanpa `memCacheWidth` cap) dengan aspect-ratio tracking & per-page retry.
class _FullResReaderPage extends StatefulWidget {
  const _FullResReaderPage({
    super.key,
    required this.url,
    required this.pageNumber,
    required this.onAspectRatioKnown,
    this.cachedAspectRatio,
    this.fit = BoxFit.fitWidth,
  });

  final String url;
  final int pageNumber;
  final ValueChanged<double> onAspectRatioKnown;
  final double? cachedAspectRatio;
  final BoxFit fit;

  @override
  State<_FullResReaderPage> createState() => _FullResReaderPageState();
}

class _FullResReaderPageState extends State<_FullResReaderPage> {
  int _retryCount = 0;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final placeholderHeight =
        (screenWidth / (widget.cachedAspectRatio ?? 0.68)).clamp(240.0, 900.0);

    return CachedNetworkImage(
      key: ValueKey('${widget.url}#$_retryCount'),
      imageUrl: widget.url,
      cacheManager: readerCacheManager,
      httpHeaders: const {'User-Agent': AppConstants.userAgent},
      width: widget.fit == BoxFit.fitWidth ? double.infinity : null,
      fit: widget.fit,
      filterQuality: FilterQuality.medium,
      fadeInDuration: const Duration(milliseconds: 120),
      fadeOutDuration: Duration.zero,
      imageBuilder: (context, imageProvider) {
        return Image(
          image: imageProvider,
          width: widget.fit == BoxFit.fitWidth ? double.infinity : null,
          fit: widget.fit,
          gaplessPlayback: true,
          frameBuilder: (context, child, frame, _) {
            if (frame != null && widget.cachedAspectRatio == null) {
              _resolveNaturalRatio(imageProvider);
            }
            return child;
          },
        );
      },
      placeholder: (context, _) => Container(
        width: double.infinity,
        height: widget.fit == BoxFit.fitWidth ? placeholderHeight : 360,
        color: AppColors.bgDeep,
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${widget.pageNumber}',
              style: const TextStyle(
                color: AppColors.textDim,
                fontSize: 22,
                fontWeight: FontWeight.w600,
                fontFeatures: kTabularFigures,
              ),
            ),
            const SizedBox(height: 10),
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: AppColors.textDim,
              ),
            ),
          ],
        ),
      ),
      errorWidget: (context, _, __) => Container(
        width: double.infinity,
        height: 240,
        color: AppColors.bgDeep,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.broken_image_outlined, color: AppColors.textDim, size: 24),
            const SizedBox(height: 8),
            Text(
              'Halaman ${widget.pageNumber} gagal dimuat',
              style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () async {
                await readerCacheManager.removeFile(widget.url);
                if (mounted) setState(() => _retryCount++);
              },
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: BorderSide(color: AppColors.borderMedium),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              ),
              child: const Text('Muat ulang', style: TextStyle(fontSize: 11.5)),
            ),
          ],
        ),
      ),
    );
  }

  void _resolveNaturalRatio(ImageProvider provider) {
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        final w = info.image.width.toDouble();
        final h = info.image.height.toDouble();
        if (w > 0 && h > 0) {
          widget.onAspectRatioKnown(w / h);
        }
        stream.removeListener(listener);
      },
      onError: (_, __) => stream.removeListener(listener),
    );
    stream.addListener(listener);
  }
}

class _ChapterEndFooter extends StatelessWidget {
  const _ChapterEndFooter({
    required this.chapter,
    required this.mangaId,
    required this.mangaTitle,
    required this.poster,
    required this.onOpenChapter,
  });

  final ChapterDetail chapter;
  final String mangaId;
  final String mangaTitle;
  final String poster;
  final ValueChanged<String> onOpenChapter;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 28, 16, 84),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        children: [
          Text(
            'Selesai membaca ${chapter.displayLabel}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _HudNavButton(
                  label: chapter.prevChapterNumber != null
                      ? 'Ch. ${chapter.prevChapterNumber}'
                      : 'Sebelumnya',
                  leadingIcon: Icons.chevron_left_rounded,
                  onTap: chapter.prevChapterId != null
                      ? () => onOpenChapter(chapter.prevChapterId!)
                      : null,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HudNavButton(
                  label: chapter.nextChapterNumber != null
                      ? 'Lanjut Ch. ${chapter.nextChapterNumber}'
                      : 'Chapter Akhir',
                  trailingIcon:
                      chapter.nextChapterId != null ? Icons.chevron_right_rounded : null,
                  solidWhite: chapter.nextChapterId != null,
                  onTap: chapter.nextChapterId != null
                      ? () => onOpenChapter(chapter.nextChapterId!)
                      : null,
                ),
              ),
            ],
          ),
          if (mangaId.isNotEmpty) ...[
            const SizedBox(height: 10),
            TextButton(
              onPressed: () => context.push(
                AppRoutes.mangaDetail(mangaId, title: mangaTitle, poster: poster),
              ),
              style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
              child: const Text(
                'Kembali ke detail komik',
                style: TextStyle(fontSize: 12.5),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _HudNavButton extends StatelessWidget {
  const _HudNavButton({
    required this.label,
    this.leadingIcon,
    this.trailingIcon,
    this.solidWhite = false,
    this.onTap,
  });

  final String label;
  final IconData? leadingIcon;
  final IconData? trailingIcon;
  final bool solidWhite;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final fg = solidWhite && enabled
        ? AppColors.bgDeep
        : (enabled ? AppColors.textPrimary : AppColors.textDim);
    return Material(
      color: solidWhite && enabled
          ? Colors.white
          : (enabled ? AppColors.surface : AppColors.surface.withValues(alpha: 0.5)),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: solidWhite && enabled ? Colors.white : AppColors.borderSubtle,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (leadingIcon != null) Icon(leadingIcon, size: 17, color: fg),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: kTabularFigures,
                  ),
                ),
              ),
              if (trailingIcon != null) Icon(trailingIcon, size: 17, color: fg),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChapterListSheet extends ConsumerStatefulWidget {
  const _ChapterListSheet({
    required this.mangaId,
    required this.currentChapterId,
    required this.initialChapters,
    required this.onChaptersLoaded,
    required this.onSelect,
  });

  final String mangaId;
  final String currentChapterId;
  final List<ChapterItem>? initialChapters;
  final ValueChanged<List<ChapterItem>> onChaptersLoaded;
  final ValueChanged<ChapterItem> onSelect;

  @override
  ConsumerState<_ChapterListSheet> createState() => _ChapterListSheetState();
}

class _ChapterListSheetState extends ConsumerState<_ChapterListSheet> {
  List<ChapterItem>? _chapters;
  bool _loading = false;
  bool _hasError = false;
  bool _newestFirst = true;
  String _query = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _chapters = widget.initialChapters;
    if (_chapters == null) {
      _load();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _hasError = false;
    });
    final res = await ref.read(mangaRepositoryProvider).fetchAllChapters(widget.mangaId);
    if (!mounted) return;
    if (res == null) {
      setState(() {
        _loading = false;
        _hasError = true;
      });
      return;
    }
    widget.onChaptersLoaded(res);
    setState(() {
      _chapters = res;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final sheetHeight = MediaQuery.sizeOf(context).height * 0.72;

    final list = _chapters == null ? const <ChapterItem>[] : List<ChapterItem>.from(_chapters!);
    list.sort(
      (a, b) => _newestFirst
          ? b.numericOrder.compareTo(a.numericOrder)
          : a.numericOrder.compareTo(b.numericOrder),
    );
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? list
        : list
            .where(
              (c) =>
                  c.chapterNumber.toLowerCase().contains(q) ||
                  c.chapterTitle.toLowerCase().contains(q),
            )
            .toList();

    return SizedBox(
      height: sheetHeight,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  _chapters != null
                      ? 'Daftar Chapter (${_chapters!.length})'
                      : 'Daftar Chapter',
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: kTabularFigures,
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: () => setState(() => _newestFirst = !_newestFirst),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _newestFirst ? Icons.south_rounded : Icons.north_rounded,
                          size: 13,
                          color: AppColors.textMuted,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _newestFirst ? 'Terbaru' : 'Terlama',
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: TextField(
                controller: _searchController,
                style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
                cursorColor: Colors.white,
                decoration: InputDecoration(
                  hintText: 'Cari nomor atau judul chapter...',
                  hintStyle: const TextStyle(color: AppColors.textDim, fontSize: 12.5),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    size: 17,
                    color: AppColors.textDim,
                  ),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close_rounded, size: 16),
                          color: AppColors.textDim,
                        )
                      : null,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _loading
                  ? const Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      ),
                    )
                  : _hasError
                      ? ErrorStateView(
                          title: 'Gagal memuat daftar chapter',
                          onAction: _load,
                          compact: true,
                        )
                      : filtered.isEmpty
                          ? const ErrorStateView(
                              icon: Icons.search_off_rounded,
                              title: 'Chapter tidak ditemukan',
                              compact: true,
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 6),
                              itemBuilder: (_, index) {
                                final ch = filtered[index];
                                final active = ch.chapterId == widget.currentChapterId;
                                final dateStr = formatShortDateId(ch.releaseDate);
                                return Material(
                                  color: active
                                      ? AppColors.surfaceActive
                                      : AppColors.surface,
                                  borderRadius: BorderRadius.circular(10),
                                  child: InkWell(
                                    onTap: () => widget.onSelect(ch),
                                    borderRadius: BorderRadius.circular(10),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 13,
                                        vertical: 11,
                                      ),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: active
                                              ? AppColors.borderStrong
                                              : AppColors.borderSubtle,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          if (active) ...[
                                            Container(
                                              width: 6,
                                              height: 6,
                                              decoration: BoxDecoration(
                                                color: MediaSource.belloreaper.accentColor,
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                          ],
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  'Chapter ${ch.chapterNumber}',
                                                  style: TextStyle(
                                                    color: active
                                                        ? Colors.white
                                                        : AppColors.textSecondary,
                                                    fontSize: 13,
                                                    fontWeight: active
                                                        ? FontWeight.w600
                                                        : FontWeight.w500,
                                                    fontFeatures: kTabularFigures,
                                                  ),
                                                ),
                                                if (ch.hasUniqueTitle)
                                                  Text(
                                                    ch.chapterTitle,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      color: AppColors.textDim,
                                                      fontSize: 11,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          if (dateStr != null)
                                            Text(
                                              dateStr,
                                              style: const TextStyle(
                                                color: AppColors.textDim,
                                                fontSize: 11,
                                                fontFeatures: kTabularFigures,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}
