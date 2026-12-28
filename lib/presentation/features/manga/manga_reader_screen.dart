import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_haptics.dart';
import '../../../core/utils/desktop_platform.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/reader_page_math.dart';
import '../../../data/models/library_models.dart';
import '../../../data/models/manga_models.dart';
import '../../../data/repositories/library_repository.dart';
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
  late final LibraryRepository _libraryRepo;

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

  // Simpan inset stabil agar toggle fullscreen/HUD tidak menyebabkan flicker atau lompatan layout
  double _stableTopInset = 0;
  double _stableBottomInset = 0;

  final Map<int, double> _aspectRatios = {};
  final Set<int> _precachedIndices = {};

  // Kunci per halaman untuk mengukur posisi item yang benar-benar
  // ter-layout, supaya halaman aktif tidak ditebak dari akumulasi
  // perkiraan tinggi.
  final Map<int, GlobalKey> _pageKeys = {};
  bool _visibleCheckScheduled = false;
  bool _ratioRebuildScheduled = false;
  Timer? _savePageTimer;
  Timer? _ratioSaveTimer;

  // Pengaman resume: selama lompatan awal belum terbukti mendarat di
  // halaman tersimpan, progress tidak boleh ditimpa halaman hasil
  // lompatan. Dilepas saat posisi terbukti benar, pengguna mengambil
  // alih (sentuh/slider/auto-scroll), atau batas waktu habis.
  bool _resumePending = false;
  int _resumeTargetPage = 0;
  int _resumeCorrectionAttempts = 0;
  bool _resumeCorrectionScheduled = false;
  Timer? _resumeGuardTimer;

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
    _libraryRepo = ref.read(libraryRepositoryProvider);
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
  void didChangeDependencies() {
    super.didChangeDependencies();
    final vp = MediaQuery.viewPaddingOf(context);
    if (vp.top > _stableTopInset) _stableTopInset = vp.top;
    if (vp.bottom > _stableBottomInset) _stableBottomInset = vp.bottom;
  }

  @override
  void dispose() {
    _savePageTimer?.cancel();
    _ratioSaveTimer?.cancel();
    _resumeGuardTimer?.cancel();
    _autoScrollTimer?.cancel();
    _flushPageProgress();
    _persistAspectRatios();
    _webtoonScroll.removeListener(_onWebtoonScroll);
    _webtoonScroll.dispose();
    _webtoonTransform.removeListener(_onTransformChanged);
    _webtoonTransform.dispose();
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
    if (!isMobilePlatform) return;
    if (visible) {
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: SystemUiOverlay.values,
      );
      SystemChrome.setSystemUIOverlayStyle(AppTheme.defaultSystemUi);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  void _restoreSystemUi() {
    if (!isMobilePlatform) return;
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
    _resumeGuardTimer?.cancel();
    _resumePending = false;
    _resumeCorrectionAttempts = 0;
    setState(() {
      _loading = true;
      _hasError = false;
      _aspectRatios.clear();
      _precachedIndices.clear();
      _pageKeys.clear();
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
    final savedEntry = ref
        .read(entryProgressProvider.notifier)
        .forEntry(MediaSource.belloreaper, widget.chapterId);
    final total = ch.imageUrls.length;
    final rawPageIdx = saved?.lastPageIndex ??
        (savedEntry != null && savedEntry.position > 0
            ? savedEntry.position - 1
            : null);
    final resumeIndex =
        (rawPageIdx != null && total > 0) ? rawPageIdx.clamp(0, total - 1) : 0;

    // Rasio asli dari kunjungan sebelumnya dimuat sebelum lompatan
    // resume, supaya offset memakai tinggi asli halaman sebelumnya,
    // bukan tebakan rasio default yang membuat mendarat di halaman
    // lain (keluar halaman 15, masuk lagi halaman 17).
    _aspectRatios.addAll(
      _libraryRepo.loadReaderAspectRatios(widget.chapterId, totalPages: total),
    );
    if (resumeIndex > 0) {
      _resumePending = true;
      _resumeTargetPage = resumeIndex;
      _resumeCorrectionAttempts = 0;
      // Batas waktu pengaman: sesudah ini pengguna dianggap sudah
      // mengambil alih; progress tersimpan tidak diubah paksa.
      _resumeGuardTimer = Timer(const Duration(seconds: 5), () {
        _resumePending = false;
      });
    }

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

    // Auto-resume posisi halaman + precache 3 halaman ke depan
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _precacheAhead(resumeIndex);
      if (resumeIndex > 0) {
        _jumpWebtoonToPage(resumeIndex, animate: false);
        _scheduleResumeCorrection();
        showTopRightBanner(
          context,
          message: 'Melanjutkan dari halaman ${resumeIndex + 1}',
          icon: Icons.auto_stories_outlined,
        );
      }
    });
  }

  void _startAutoScroll() {
    _cancelResumeGuard();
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

  /// Lebar tampil halaman: penuh di ponsel, dibatasi 860 di desktop.
  /// Satu basis untuk tinggi halaman, placeholder, jump, dan decode.
  double _readerDisplayWidth() {
    final width = MediaQuery.sizeOf(context).width;
    return (isDesktopPlatform && width > 860) ? 860.0 : width;
  }

  /// Tinggi halaman [index] dari rumus tunggal reader_page_math.
  /// Rasio asli dipakai begitu diketahui; sebelumnya asumsi default.
  double _pageHeight(int index) => readerPageHeight(
        displayWidth: _readerDisplayWidth(),
        aspectRatio: _aspectRatios[index],
      );

  List<double> _allPageHeights(int total) =>
      List<double>.generate(total, _pageHeight);

  void _onWebtoonScroll() {
    // Ukur setelah layout frame ini selesai supaya posisi item yang
    // dibaca adalah posisi terbaru, bukan sisa frame sebelumnya.
    if (_visibleCheckScheduled) return;
    _visibleCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibleCheckScheduled = false;
      if (mounted) _updateCurrentPageFromVisible();
    });
  }

  void _updateCurrentPageFromVisible() {
    final ch = _chapter;
    if (ch == null || ch.imageUrls.isEmpty || !_webtoonScroll.hasClients) {
      return;
    }
    final total = ch.imageUrls.length;
    final probeY = MediaQuery.sizeOf(context).height * 0.28;

    int? found;
    if (!_isZoomed) {
      // Halaman aktif dari rentang item yang benar-benar terlihat.
      final spans = <ReaderPageSpan>[];
      for (final entry in _pageKeys.entries) {
        final ctx = entry.value.currentContext;
        if (ctx == null) continue;
        final box = ctx.findRenderObject();
        if (box is! RenderBox || !box.attached || !box.hasSize) continue;
        spans.add((
          index: entry.key,
          top: box.localToGlobal(Offset.zero).dy,
          height: box.size.height,
        ));
      }
      found = readerPageAtProbe(spans, probeY);
    }
    // Fallback (zoom aktif atau belum ada item terukur): akumulasi
    // tinggi dari rumus yang sama dengan placeholder dan jump.
    found ??= readerPageAtOffset(
      _allPageHeights(total),
      _webtoonScroll.offset + probeY,
    );

    final clamped = found.clamp(0, total - 1);
    if (_resumePending) {
      // Lompatan resume belum terbukti benar: jangan timpa progress
      // tersimpan dengan halaman hasil lompatan. Kalau sudah tepat,
      // lepas pengaman; kalau meleset, coba koreksi posisinya.
      if (clamped == _resumeTargetPage) {
        _finishResume();
      } else {
        _scheduleResumeCorrection();
      }
      return;
    }
    if (clamped != _currentPage) {
      setState(() => _currentPage = clamped);
      _precacheAhead(clamped);
      _scheduleSavePageProgress(clamped);
    }
  }

  /// Rasio asli halaman baru diketahui: catat dan jadwalkan satu
  /// rebuild ter-batch supaya tinggi item terkunci ke nilai asli.
  /// Tinggi gambar yang sudah tampil memang segitu, jadi tidak ada
  /// lompatan layout; yang berubah hanya placeholder halaman lain
  /// yang rasio-nya ikut diketahui dan basis hitungan progress.
  void _onAspectRatioKnown(int index, double ratio) {
    if (_aspectRatios[index] == ratio) return;
    _aspectRatios[index] = ratio;
    _schedulePersistAspectRatios();
    // Rasio baru di halaman sebelum/sampai tujuan mengubah offset
    // resume yang benar; beri kesempatan koreksi memakai angka baru.
    if (_resumePending && index <= _resumeTargetPage) {
      _scheduleResumeCorrection();
    }
    if (_ratioRebuildScheduled || !mounted) return;
    _ratioRebuildScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ratioRebuildScheduled = false;
      if (mounted) setState(() {});
    });
  }

  void _jumpWebtoonToPage(int index, {bool animate = true}) {
    final ch = _chapter;
    if (ch == null || !_webtoonScroll.hasClients) return;
    final total = ch.imageUrls.length;
    final clamped = index.clamp(0, (total - 1).clamp(0, 99999));
    final offset = readerOffsetForPage(_allPageHeights(total), clamped);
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
    // Koreksi sekali setelah layout: kalau halaman tujuan sudah
    // ter-build, sejajarkan tepi atasnya persis. Ini menutup sisa
    // selisih perkiraan untuk halaman yang rasio-nya belum diketahui
    // saat offset dihitung.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_webtoonScroll.hasClients) return;
      final ctx = _pageKeys[clamped]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx, alignment: 0);
      }
    });
  }

  /// Simpan rasio yang sudah diketahui (debounce) supaya kunjungan
  /// berikutnya bisa resume dengan tinggi asli.
  void _schedulePersistAspectRatios() {
    _ratioSaveTimer?.cancel();
    _ratioSaveTimer =
        Timer(const Duration(milliseconds: 800), _persistAspectRatios);
  }

  void _persistAspectRatios() {
    final total = _chapter?.imageUrls.length ?? 0;
    if (total <= 0 || _aspectRatios.isEmpty) return;
    _libraryRepo.saveReaderAspectRatios(
      widget.chapterId,
      Map<int, double>.from(_aspectRatios),
      totalPages: total,
    );
  }

  void _finishResume() {
    _resumePending = false;
    _resumeGuardTimer?.cancel();
    if (_currentPage != _resumeTargetPage && mounted) {
      setState(() => _currentPage = _resumeTargetPage);
    }
    _scheduleSavePageProgress(_resumeTargetPage);
  }

  /// Pengguna mengambil alih posisi: pengaman resume dilepas dan
  /// halaman aktif kembali mengikuti posisi yang terlihat.
  void _cancelResumeGuard() {
    if (!_resumePending) return;
    _resumePending = false;
    _resumeGuardTimer?.cancel();
  }

  void _scheduleResumeCorrection() {
    if (!_resumePending || _resumeCorrectionScheduled) return;
    _resumeCorrectionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _resumeCorrectionScheduled = false;
      if (mounted) _attemptResumeCorrection();
    });
  }

  /// Koreksi sekali-sekali posisi resume: kalau halaman tujuan sudah
  /// ter-layout dan tepinya sejajar atas layar, resume terbukti benar.
  /// Kalau belum sejajar, sejajarkan; kalau belum ter-build, lompat
  /// ulang dengan offset terbaru (rasio yang baru diketahui ikut).
  void _attemptResumeCorrection() {
    if (!_resumePending || !_webtoonScroll.hasClients) return;
    final ctx = _pageKeys[_resumeTargetPage]?.currentContext;
    final box = ctx?.findRenderObject();
    if (ctx != null && box is RenderBox && box.attached && box.hasSize) {
      final top = box.localToGlobal(Offset.zero).dy;
      if (top.abs() <= 4) {
        _finishResume();
        return;
      }
      if (_resumeCorrectionAttempts >= 6) return;
      _resumeCorrectionAttempts++;
      Scrollable.ensureVisible(ctx, alignment: 0);
      _scheduleResumeCorrection();
      return;
    }
    if (_resumeCorrectionAttempts >= 6) return;
    _resumeCorrectionAttempts++;
    _jumpWebtoonToPage(_resumeTargetPage, animate: false);
    _scheduleResumeCorrection();
  }

  /// Lebar decode halaman komik: lebar tampil x devicePixelRatio.
  /// Kualitas visual sama, RAM decode turun drastis untuk halaman webtoon
  /// resolusi besar yang sebelumnya ter-decode utuh.
  int _readerDecodeWidth() {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return (_readerDisplayWidth() * dpr).ceil();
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
          maxWidth: _readerDecodeWidth(),
        ),
        context,
      );
    } catch (_) {}
  }

  void _scheduleSavePageProgress(int pageIndex) {
    // Selama resume belum terbukti benar, hanya halaman tujuan yang
    // boleh disimpan; halaman hasil lompatan yang meleset tidak.
    if (_resumePending && pageIndex != _resumeTargetPage) return;
    _savePageTimer?.cancel();
    _savePageTimer = Timer(const Duration(milliseconds: 500), () {
      _flushPageProgress(overridePage: pageIndex);
    });
  }

  void _flushPageProgress({int? overridePage}) {
    final total = _chapter?.imageUrls.length ?? 0;
    if (total <= 0) return;
    // Keluar saat resume masih pending: simpan halaman tujuan, bukan
    // posisi lompatan yang mungkin meleset.
    final page = (_resumePending
            ? _resumeTargetPage
            : (overridePage ?? _currentPage))
        .clamp(0, total - 1);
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
    _persistAspectRatios();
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
    final chapter = _chapter;
    final viewPad = MediaQuery.viewPaddingOf(context);
    final topInset = viewPad.top > _stableTopInset ? viewPad.top : _stableTopInset;
    final bottomInset =
        viewPad.bottom > _stableBottomInset ? viewPad.bottom : _stableBottomInset;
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
          else
            Listener(
              onPointerDown: (_) {
                _cancelResumeGuard();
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
                    // Padding tetap (EdgeInsets.zero) agar gambar penuh hingga area kamera/poni & 0 flicker saat toggle fullscreen
                    padding: EdgeInsets.zero,
                    scrollCacheExtent: const ScrollCacheExtent.pixels(1400),
                    itemCount: totalPages + 1,
                    itemBuilder: (context, index) {
                      final screenW = MediaQuery.sizeOf(context).width;
                      Widget child;
                      if (index == totalPages) {
                        child = _ChapterEndFooter(
                          chapter: chapter,
                          mangaId: _mangaId,
                          mangaTitle: _mangaTitle,
                          poster: _poster,
                          onOpenChapter: _openChapter,
                        );
                      } else {
                        child = _FullResReaderPage(
                          key: ValueKey('wt-${widget.chapterId}-$index'),
                          measureKey:
                              _pageKeys.putIfAbsent(index, GlobalKey.new),
                          url: chapter.imageUrls[index],
                          pageNumber: index + 1,
                          displayWidth: _readerDisplayWidth(),
                          pageHeight: _pageHeight(index),
                          cachedAspectRatio: _aspectRatios[index],
                          onAspectRatioKnown: (ratio) =>
                              _onAspectRatioKnown(index, ratio),
                        );
                      }
                      if (isDesktopPlatform && screenW > 860) {
                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 860),
                            child: child,
                          ),
                        );
                      }
                      return child;
                    },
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
                                        _cancelResumeGuard();
                                        final target = v.round();
                                        setState(() => _currentPage = target);
                                      },
                                      onChangeEnd: (v) {
                                        _cancelResumeGuard();
                                        final target = v.round();
                                        _jumpWebtoonToPage(target, animate: false);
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
                              Container(
                                height: 40,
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
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Semantics(
                                      button: true,
                                      label: _autoScrolling
                                          ? 'Jeda auto-scroll'
                                          : 'Mulai auto-scroll',
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () {
                                          AppHaptics.selection();
                                          if (_autoScrolling) {
                                            _stopAutoScroll();
                                          } else {
                                            _startAutoScroll();
                                          }
                                        },
                                        onLongPress: _cycleAutoScrollSpeed,
                                        child: SizedBox(
                                          height: 40,
                                          child: Padding(
                                            padding: const EdgeInsets.fromLTRB(11, 0, 6, 0),
                                            child: Center(
                                              widthFactor: 1,
                                              child: Icon(
                                                _autoScrolling
                                                    ? Icons.pause_rounded
                                                    : Icons.slow_motion_video_rounded,
                                                size: 16,
                                                color: _autoScrolling
                                                    ? AppColors.bgDeep
                                                    : AppColors.textSecondary,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    Container(
                                      width: 1,
                                      height: 18,
                                      color: _autoScrolling
                                          ? AppColors.bgDeep.withValues(alpha: 0.18)
                                          : AppColors.borderSubtle,
                                    ),
                                    // Label kecepatan bisa diketuk untuk ganti
                                    // 1x/1.5x/2x, tidak hanya long-press.
                                    Semantics(
                                      button: true,
                                      label:
                                          'Kecepatan auto-scroll ${_autoScrollSpeed == _autoScrollSpeed.truncateToDouble() ? '${_autoScrollSpeed.toInt()}x' : '${_autoScrollSpeed}x'}, ketuk untuk ganti',
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: _cycleAutoScrollSpeed,
                                        child: SizedBox(
                                          height: 40,
                                          child: Padding(
                                            padding: const EdgeInsets.fromLTRB(6, 0, 8, 0),
                                            child: Center(
                                              widthFactor: 1,
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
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
                                                  Icon(
                                                    Icons.expand_more_rounded,
                                                    size: 14,
                                                    color: _autoScrolling
                                                        ? AppColors.bgDeep
                                                        : AppColors.textMuted,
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

/// Halaman komik dengan decode dibatasi lebar tampil x devicePixelRatio
/// (`memCacheWidth`), aspect-ratio tracking & per-page retry.
class _FullResReaderPage extends StatefulWidget {
  const _FullResReaderPage({
    super.key,
    required this.measureKey,
    required this.url,
    required this.pageNumber,
    required this.displayWidth,
    required this.pageHeight,
    required this.onAspectRatioKnown,
    this.cachedAspectRatio,
  });

  /// Kunci untuk mengukur rentang halaman ini di layar.
  final GlobalKey measureKey;
  final String url;
  final int pageNumber;

  /// Lebar dan tinggi tampil dari rumus tunggal reader_page_math.
  /// [pageHeight] memakai rasio asli bila [cachedAspectRatio] ada,
  /// kalau belum memakai asumsi default yang sama dengan hitungan
  /// progress dan jump.
  final double displayWidth;
  final double pageHeight;
  final ValueChanged<double> onAspectRatioKnown;
  final double? cachedAspectRatio;

  @override
  State<_FullResReaderPage> createState() => _FullResReaderPageState();
}

class _FullResReaderPageState extends State<_FullResReaderPage> {
  int _retryCount = 0;
  bool _ratioResolveStarted = false;

  @override
  void didUpdateWidget(_FullResReaderPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _ratioResolveStarted = false;
  }

  @override
  Widget build(BuildContext context) {
    final decodeWidth =
        (widget.displayWidth * MediaQuery.devicePixelRatioOf(context)).ceil();
    // Rasio asli sudah diketahui: kunci tinggi item persis ke nilai
    // itu supaya layout dan hitungan progress tidak pernah bergeser.
    // Belum diketahui: gambar tampil setinggi alaminya, placeholder
    // dan error memakai pageHeight dari rumus yang sama.
    final lockedHeight =
        widget.cachedAspectRatio != null ? widget.pageHeight : null;

    return SizedBox(
      key: widget.measureKey,
      width: widget.displayWidth,
      height: lockedHeight,
      child: CachedNetworkImage(
      key: ValueKey('${widget.url}#$_retryCount'),
      imageUrl: widget.url,
      cacheManager: readerCacheManager,
      memCacheWidth: decodeWidth,
      httpHeaders: const {'User-Agent': AppConstants.userAgent},
      width: double.infinity,
      fit: BoxFit.fitWidth,
      filterQuality: FilterQuality.medium,
      fadeInDuration: const Duration(milliseconds: 120),
      fadeOutDuration: Duration.zero,
      imageBuilder: (context, imageProvider) {
        return Image(
          image: imageProvider,
          width: double.infinity,
          fit: BoxFit.fitWidth,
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
        height: widget.pageHeight,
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
        height: widget.pageHeight,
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
                if (mounted) {
                  setState(() {
                    _retryCount++;
                    _ratioResolveStarted = false;
                  });
                }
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
      ),
    );
  }

  void _resolveNaturalRatio(ImageProvider provider) {
    if (_ratioResolveStarted) return;
    _ratioResolveStarted = true;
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
  late final ScrollController _scrollController;
  final GlobalKey _activeItemKey = GlobalKey();

  /// Perkiraan tinggi satu item + separator, untuk offset awal sebelum
  /// item aktif benar-benar ter-layout (lalu dikoreksi ensureVisible).
  static const double _estimatedItemStride = 56;

  @override
  void initState() {
    super.initState();
    _chapters = widget.initialChapters;
    final activeIndex = _chapters == null ? -1 : _activeIndexIn(_chapters!);
    _scrollController = ScrollController(
      initialScrollOffset: _offsetForIndex(activeIndex),
    );
    if (_chapters == null) {
      _load();
    } else if (activeIndex > 3) {
      _ensureActiveVisibleSoon();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Indeks chapter aktif pada urutan awal sheet (terbaru dulu).
  int _activeIndexIn(List<ChapterItem> chapters) {
    final sorted = List<ChapterItem>.from(chapters)
      ..sort((a, b) => b.numericOrder.compareTo(a.numericOrder));
    return sorted.indexWhere((c) => c.chapterId == widget.currentChapterId);
  }

  double _offsetForIndex(int index) {
    if (index <= 3) return 0;
    // Sisakan sekitar dua item di atas chapter aktif sebagai konteks.
    final offset = index * _estimatedItemStride - _estimatedItemStride * 2;
    return offset < 0 ? 0 : offset;
  }

  void _ensureActiveVisibleSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _activeItemKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx, alignment: 0.25);
      }
    });
  }

  /// Chapter baru termuat setelah sheet terbuka: lompat ke chapter aktif.
  void _scrollToActiveAfterLoad(List<ChapterItem> chapters) {
    final index = _activeIndexIn(chapters);
    if (index <= 3) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final max = _scrollController.position.maxScrollExtent;
      _scrollController.jumpTo(_offsetForIndex(index).clamp(0.0, max));
      _ensureActiveVisibleSoon();
    });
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
    _scrollToActiveAfterLoad(res);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final sheetHeight = MediaQuery.sizeOf(context).height * 0.72;
    final entryProgressMap = ref.watch(entryProgressProvider);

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
                      borderRadius: BorderRadius.circular(10),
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
                textAlignVertical: TextAlignVertical.center,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 13,
                  height: 1.2,
                ),
                cursorColor: Colors.white,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Cari nomor atau judul chapter...',
                  hintStyle: const TextStyle(color: AppColors.textDim, fontSize: 12.5),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    size: 17,
                    color: AppColors.textDim,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 40,
                  ),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close_rounded, size: 16),
                          color: AppColors.textDim,
                          padding: EdgeInsets.zero,
                        )
                      : null,
                  suffixIconConstraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 40,
                  ),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.only(right: 10),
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
                              controller: _scrollController,
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 6),
                              itemBuilder: (_, index) {
                                final ch = filtered[index];
                                final active = ch.chapterId == widget.currentChapterId;
                                final dateStr = formatShortDateId(ch.releaseDate);
                                final prog = entryProgressMap[EntryProgress.keyOf(
                                  MediaSource.belloreaper,
                                  ch.chapterId,
                                )];
                                final hasProg = prog != null && prog.total > 0;
                                final isDone = prog?.isMangaCompleted ?? false;
                                final progColor = isDone
                                    ? AppColors.emerald
                                    : MediaSource.belloreaper.accentColor;
                                final progLabel = !hasProg
                                    ? null
                                    : isDone
                                        ? 'Selesai'
                                        : 'Hal. ${prog.position.clamp(1, prog.total)}/${prog.total}';

                                return Material(
                                  key: active ? _activeItemKey : null,
                                  color: active
                                      ? AppColors.surfaceActive
                                      : AppColors.surface,
                                  borderRadius: BorderRadius.circular(10),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () => widget.onSelect(ch),
                                    borderRadius: BorderRadius.circular(10),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: active
                                              ? AppColors.borderStrong
                                              : AppColors.borderSubtle,
                                        ),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 13,
                                              vertical: 10,
                                            ),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment.start,
                                                    children: [
                                                      Row(
                                                        children: [
                                                          Flexible(
                                                            child: Text(
                                                              'Chapter ${ch.chapterNumber}',
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
                                                              style: TextStyle(
                                                                color: active || hasProg
                                                                    ? Colors.white
                                                                    : AppColors.textSecondary,
                                                                fontSize: 13,
                                                                fontWeight: active
                                                                    ? FontWeight.w700
                                                                    : FontWeight.w600,
                                                                fontFeatures: kTabularFigures,
                                                              ),
                                                            ),
                                                          ),
                                                          if (active) ...[
                                                            const SizedBox(width: 6),
                                                            Container(
                                                              padding: const EdgeInsets.symmetric(
                                                                horizontal: 6,
                                                                vertical: 1.5,
                                                              ),
                                                              decoration: BoxDecoration(
                                                                color: Colors.white
                                                                    .withValues(alpha: 0.14),
                                                                borderRadius:
                                                                    BorderRadius.circular(5),
                                                              ),
                                                              child: const Text(
                                                                'Dibaca',
                                                                style: TextStyle(
                                                                  color: Colors.white,
                                                                  fontSize: 9.5,
                                                                  fontWeight: FontWeight.w600,
                                                                ),
                                                              ),
                                                            ),
                                                          ],
                                                        ],
                                                      ),
                                                      if (ch.hasUniqueTitle) ...[
                                                        const SizedBox(height: 2),
                                                        Text(
                                                          ch.chapterTitle,
                                                          maxLines: 1,
                                                          overflow: TextOverflow.ellipsis,
                                                          style: const TextStyle(
                                                            color: Color(0xFF8E8E98),
                                                            fontSize: 11,
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                if (progLabel != null)
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(
                                                      horizontal: 6.5,
                                                      vertical: 2.5,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: progColor.withValues(alpha: 0.14),
                                                      borderRadius: BorderRadius.circular(6),
                                                    ),
                                                    child: Text(
                                                      progLabel,
                                                      style: TextStyle(
                                                        color: progColor,
                                                        fontSize: 10.5,
                                                        fontWeight: FontWeight.w600,
                                                        fontFeatures: kTabularFigures,
                                                      ),
                                                    ),
                                                  )
                                                else if (dateStr != null)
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
                                          if (hasProg)
                                            SizedBox(
                                              height: 2.2,
                                              width: double.infinity,
                                              child: LinearProgressIndicator(
                                                value: isDone ? 1.0 : prog.fraction,
                                                backgroundColor: Colors.white
                                                    .withValues(alpha: 0.06),
                                                valueColor: AlwaysStoppedAnimation<Color>(
                                                  progColor.withValues(alpha: 0.85),
                                                ),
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
