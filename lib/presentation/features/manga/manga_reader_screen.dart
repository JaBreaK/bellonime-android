import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderSliverVariedExtentList, ScrollCacheExtent, SliverConstraints;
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
import '../../../core/theme/app_tokens.dart';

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
  late final EntryProgressNotifier _entryProgressNotifier;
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

  // Cache layout (tinggi + prefix sum) untuk extent pasti: dihitung
  // sekali tiap lebar tampil atau rasio berubah, builder extent
  // sesudahnya murni O(1) per halaman.
  ReaderPageLayout? _cachedLayout;
  int _ratiosVersion = 0;
  int _cachedLayoutVersion = -1;

  // Kunci per halaman untuk mengukur posisi item yang benar-benar
  // ter-layout, supaya halaman aktif tidak ditebak dari akumulasi
  // perkiraan tinggi.
  final Map<int, GlobalKey> _pageKeys = {};
  bool _visibleCheckScheduled = false;
  bool _ratioRebuildScheduled = false;
  Timer? _savePageTimer;
  Timer? _ratioSaveTimer;

  // Resume berbasis anchor: dimensi asli halaman 0..tujuan diambil
  // dulu (atau dari cache rasio), lalu lompat sekali ke offset anchor
  // (fraksi tersimpan kembali di garis probe 28%).
  bool _resuming = false;
  int _resumeTargetPage = 0;
  int _resumeToken = 0;
  ReaderAnchor? _resumeAnchor;

  // Penantian dimensi beranggaran: overlay hanya bila rasio belum
  // lengkap, dengan progres terukur, maksimal _resumeWaitBudget lalu
  // mendarat estimasi + koreksi saat rasio asli tiba. Sentuhan tidak
  // membatalkan; hanya tombol eksplisit/gestur scroll/slider.
  static const Duration _resumeWaitBudget = Duration(seconds: 2);
  bool _resumeWaiting = false;
  int _resumeRatiosReady = 0;
  int _resumeRatiosNeeded = 0;
  bool _landingVerified = false;
  bool _userTookOver = false;
  Completer<void>? _jumpNowCompleter;

  // Anchor tersimpan/terakhir ditulis: satu sumber kebenaran progress.
  // Progress hanya ditulis setelah pendaratan terverifikasi atau
  // pengguna benar-benar mengambil alih (gestur scroll/slider/
  // auto-scroll); pendaratan itu sendiri tidak pernah menulis.
  // Anchor legacy (migrasi nomor halaman, frac 0) tidak ditimpa
  // sebelum salah satu dari keduanya terjadi.
  ReaderAnchor? _storedAnchor;
  ReaderAnchor? _pendingAnchor;
  int _anchorSeq = 0;
  bool _saveGateOpen = true;

  // Penanda eksplisit: anchor yang dipakai adalah hasil penurunan
  // dari anchor tersimpan yang total halamannya berbeda (isi
  // chapter berubah). Turunannya membawa seq lama (bukan legacy,
  // isLegacy hanya seq 0) dan total baru, jadi tidak bisa dikenali
  // dari anchor-nya sendiri. Selama penanda ini menyala, anchor
  // tersimpan di disk masih total lama dan wajib ditulis ulang
  // begitu pendaratan terverifikasi (atau pengguna mengambil alih
  // posisi); tanpa itu penurunan berulang tiap kunjungan dan
  // keluar tanpa scroll tidak pernah mempersistensikan migrasi.
  bool _anchorMigrationPending = false;

  // Ukuran viewport terakhir yang diketahui, supaya flush di dispose
  // tidak perlu membaca MediaQuery dari context yang sedang dibongkar.
  double _viewportHeight = 0;
  double _viewportWidth = 0;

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
    _entryProgressNotifier = ref.read(entryProgressProvider.notifier);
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
    final size = MediaQuery.sizeOf(context);
    _viewportWidth = size.width;
    _viewportHeight = size.height;
  }

  @override
  void dispose() {
    _savePageTimer?.cancel();
    _ratioSaveTimer?.cancel();
    _resumeToken++;
    _autoScrollTimer?.cancel();
    _flushAnchorProgress();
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
      // Zoom mengubah span terukur: hentikan koreksi resume.
      if (zoomed && (_resuming || _resumeWaiting)) _onUserTookOver();
    }
  }

  Future<void> _loadChapter() async {
    final token = ++_resumeToken;
    _resuming = false;
    setState(() {
      _loading = true;
      _hasError = false;
      _aspectRatios.clear();
      _ratiosVersion++;
      _precachedIndices.clear();
      _pageKeys.clear();
    });

    final ch = await ref
        .read(mangaRepositoryProvider)
        .fetchChapterDetail(widget.chapterId);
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
    final savedEntry = _entryProgressNotifier.forEntry(
        MediaSource.belloreaper, widget.chapterId);
    final total = ch.imageUrls.length;

    // Anchor satu sumber kebenaran. Urutan: anchor tersimpan, lalu
    // migrasi legacy dari progress per-chapter, terakhir riwayat.
    // Total halaman berubah berarti isi chapter berubah: anchor lama
    // diturunkan jadi legacy (frac 0) dan tidak ditimpa sebelum
    // pendaratan terverifikasi/pengguna scroll.
    ReaderAnchor? anchor;
    var anchorMigrationPending = false;
    final savedAnchor = savedEntry?.anchor;
    if (savedAnchor != null && total > 0) {
      if (savedAnchor.total == total) {
        anchor = savedAnchor;
      } else {
        anchor = ReaderAnchor.legacy(
          page: savedAnchor.page.clamp(0, total - 1),
          total: total,
          seq: savedAnchor.seq,
          updatedAt: savedAnchor.updatedAt,
        );
        anchorMigrationPending = true;
      }
    } else if (savedEntry != null && savedEntry.position > 0 && total > 0) {
      anchor = ReaderAnchor.legacy(
        page: (savedEntry.position - 1).clamp(0, total - 1),
        total: total,
        updatedAt: savedEntry.updatedAt,
      );
    } else if (saved?.lastPageIndex != null && total > 0) {
      anchor = ReaderAnchor.legacy(
        page: saved!.lastPageIndex!.clamp(0, total - 1),
        total: total,
      );
    }
    final resumeIndex = anchor?.page ?? 0;
    final needsResume = anchor != null && (anchor.page > 0 || anchor.frac > 0);
    _storedAnchor = anchor;
    _resumeAnchor = anchor;
    _anchorSeq = anchor?.seq ?? 0;
    _anchorMigrationPending = anchorMigrationPending;
    _pendingAnchor = null;
    _landingVerified = false;
    _userTookOver = false;
    _resumeWaiting = false;
    // Gerbang simpan tertutup selama resume belum terverifikasi dan
    // pengguna belum mengambil alih.
    _saveGateOpen = !needsResume;

    // Rasio asli dari kunjungan sebelumnya dipakai langsung; yang
    // belum ada diambil dari dimensi gambar aslinya sebelum lompat.
    _aspectRatios.addAll(
      _libraryRepo.loadReaderAspectRatios(widget.chapterId, totalPages: total),
    );
    _ratiosVersion++;
    _resumeTargetPage = resumeIndex;

    setState(() {
      _chapter = ch;
      _mangaId = resolvedMangaId;
      _currentPage = resumeIndex;
      _loading = false;
      _resuming = needsResume;
    });

    // Simpan riwayat awal (judul/poster/waktu) tanpa menulis progress:
    // progress tidak ditulis sebelum pendaratan terverifikasi.
    await _recordHistory(ch, totalPages: total);

    // Ambil detail manga di background untuk memastikan judul asli & cover portrait tersimpan
    if (resolvedMangaId.isNotEmpty) {
      _syncMangaMetadata(resolvedMangaId, ch);
    }

    if (!needsResume) {
      _precacheAhead(0);
      return;
    }

    await _resumeToAnchor(ch, anchor, token);
  }

  /// Resume ke [anchor]: tunggu dimensi yang hilang dalam anggaran,
  /// lompat, verifikasi pendaratan terukur, banner hanya mengklaim
  /// yang terverifikasi.
  Future<void> _resumeToAnchor(
    ChapterDetail ch,
    ReaderAnchor anchor,
    int token,
  ) async {
    final target = anchor.page;
    final missing =
        readerMissingRatioIndices(_aspectRatios.keys.toSet(), target);
    var ratiosComplete = missing.isEmpty;
    if (!ratiosComplete) {
      // Rasio cache lengkap berarti tanpa overlay sama sekali; di
      // sini overlay berprogres terukur selama anggaran berjalan.
      _jumpNowCompleter = Completer<void>();
      setState(() {
        _resumeWaiting = true;
        _resumeRatiosNeeded = target + 1;
        _resumeRatiosReady = target + 1 - missing.length;
      });
      final resolveFuture = _resolveMissingRatios(
        ch,
        target,
        onProgress: (ready) {
          if (mounted && token == _resumeToken && _resumeWaiting) {
            setState(() => _resumeRatiosReady = ready);
          }
        },
      );
      ratiosComplete = await Future.any([
        readerWaitWithinBudget(resolveFuture, _resumeWaitBudget),
        _jumpNowCompleter!.future.then((_) => false),
      ]);
      if (!mounted || token != _resumeToken) return;
      setState(() => _resumeWaiting = false);
      if (!ratiosComplete) {
        // Anggaran habis/tombol lompat: mendarat estimasi sekarang,
        // koreksi halus saat rasio asli selesai diambil, selama
        // pengguna belum mengambil alih. Tanpa banner kedua.
        resolveFuture.then((_) {
          if (!mounted || token != _resumeToken) return;
          _persistAspectRatios();
          if (!_userTookOver && !_landingVerified) {
            _correctLanding(anchor, token);
          }
        });
      }
    }
    _persistAspectRatios();
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || token != _resumeToken || _userTookOver) return;
    _jumpWebtoonToAnchor(anchor, animate: false);
    final verified = await _verifyLanding(
      anchor,
      token,
      ratiosComplete: readerMissingRatioIndices(
        _aspectRatios.keys.toSet(),
        target,
      ).isEmpty,
    );
    if (!mounted || token != _resumeToken) return;
    setState(() => _resuming = false);
    _precacheAhead(target);
    if (_userTookOver) return;
    _updateCurrentPageFromVisible();
    showTopRightBanner(
      context,
      message: verified
          ? 'Kembali ke halaman ${target + 1}'
          : 'Menuju sekitar halaman ${target + 1}',
      icon: Icons.auto_stories_outlined,
    );
  }

  /// Ukur span halaman tujuan dan periksa fraksi anchor di garis
  /// probe. Null bila halaman tujuan belum ter-layout.
  ReaderLandingCheck? _measureLanding(ReaderAnchor anchor) {
    final ctx = _pageKeys[anchor.page]?.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return readerLandingCheck(
      measuredTop: box.localToGlobal(Offset.zero).dy,
      measuredHeight: box.size.height,
      probeY: MediaQuery.sizeOf(context).height * readerProbeFraction,
      targetFrac: anchor.frac,
    );
  }

  /// Verifikasi pendaratan beberapa frame: koreksi sebesar selisih
  /// terukur, termasuk saat rasio baru tiba di tengah jalan. Timeout
  /// mempertahankan anchor lama (gerbang simpan tetap tertutup).
  Future<bool> _verifyLanding(
    ReaderAnchor anchor,
    int token, {
    required bool ratiosComplete,
  }) async {
    for (var attempt = 0; attempt < 8; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || token != _resumeToken || _userTookOver) return false;
      if (!_webtoonScroll.hasClients) return false;
      final check = _measureLanding(anchor);
      if (check == null) {
        _jumpWebtoonToAnchor(anchor, animate: false);
        continue;
      }
      if (check.verified) {
        // Konsisten geometris dengan tinggi asumsi bukan terverifikasi:
        // banner pasti dan gerbang simpan hanya bila rasio asli
        // halaman 0..target lengkap.
        if (!ratiosComplete) return false;
        _onLandingVerified(anchor);
        return true;
      }
      final pos = _webtoonScroll.position;
      _webtoonScroll.jumpTo(
        (pos.pixels + check.correction).clamp(0.0, pos.maxScrollExtent),
      );
    }
    return false;
  }

  /// Koreksi pendaratan estimasi sesudah rasio asli tiba.
  Future<void> _correctLanding(ReaderAnchor anchor, int token) async {
    if (_userTookOver || _landingVerified) return;
    _jumpWebtoonToAnchor(anchor, animate: false);
    await _verifyLanding(
      anchor,
      token,
      ratiosComplete: readerMissingRatioIndices(
        _aspectRatios.keys.toSet(),
        anchor.page,
      ).isEmpty,
    );
    if (mounted && token == _resumeToken && !_userTookOver) {
      _updateCurrentPageFromVisible();
    }
  }

  void _onLandingVerified(ReaderAnchor anchor) {
    _landingVerified = true;
    _saveGateOpen = true;
    // Anchor legacy/total berubah baru boleh ditimpa sekarang:
    // upgrade ke format anchor dengan seq baru. Anchor hasil
    // penurunan total berubah dikenali dari penanda eksplisitnya:
    // seq-nya seq lama (bukan legacy) dan total turunannya sudah
    // total baru, jadi dua syarat lain tidak pernah menangkapnya.
    final stored = _storedAnchor;
    if (stored == null ||
        stored.isLegacy ||
        stored.total != anchor.total ||
        _anchorMigrationPending) {
      _pendingAnchor = anchor.copyWith(
        seq: ++_anchorSeq,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
      _writePendingAnchor();
    }
  }

  /// Tombol eksplisit "Lompat sekarang": akhiri penantian, mendarat
  /// estimasi. Sentuhan biasa tidak melakukan ini.
  void _jumpNow() {
    final completer = _jumpNowCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  /// Pengguna memilih posisi lain (slider/auto-scroll) selagi resume
  /// berjalan: batalkan resume tanpa lompat ke target resume dulu.
  void _abandonResumeForUser() {
    if (!_resuming && !_resumeWaiting) return;
    _resumeToken++;
    _jumpNow();
    setState(() {
      _resuming = false;
      _resumeWaiting = false;
    });
  }

  /// Dimensi asli halaman 0..[target] yang belum diketahui, paralel
  /// terbatas. Yang gagal dibiarkan: estimasi default halaman itu saja.
  /// [onProgress] menerima jumlah halaman 0..target yang rasionya
  /// sudah diketahui/diputuskan.
  Future<void> _resolveMissingRatios(
    ChapterDetail ch,
    int target, {
    void Function(int ready)? onProgress,
  }) async {
    final missing =
        readerMissingRatioIndices(_aspectRatios.keys.toSet(), target);
    var ready = target + 1 - missing.length;
    var next = 0;
    Future<void> worker() async {
      while (next < missing.length) {
        final index = missing[next++];
        final ratio = await _resolvePageRatio(ch.imageUrls[index]);
        if (ratio != null) {
          _aspectRatios[index] = ratio;
          _ratiosVersion++;
        }
        ready++;
        onProgress?.call(ready);
      }
    }

    await Future.wait([
      for (var i = 0; i < 6 && i < missing.length; i++) worker(),
    ]);
  }

  /// Rasio asli satu halaman dari ImageInfo provider yang sama dengan
  /// tampilan halaman (cache dan header sama). Null bila gagal.
  /// Tanpa maxWidth: readerCacheManager bukan ImageCacheManager,
  /// maxWidth diabaikan dan melempar assertion di debug sehingga
  /// resolve selalu gagal; batas decode ada di memCacheWidth widget.
  Future<double?> _resolvePageRatio(String url) async {
    final provider = CachedNetworkImageProvider(
      url,
      cacheManager: readerCacheManager,
      headers: const {'User-Agent': AppConstants.userAgent},
    );
    final stream = provider.resolve(ImageConfiguration.empty);
    final completer = Completer<double?>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!completer.isCompleted) {
          completer.complete(info.image.width / info.image.height);
        }
      },
      onError: (_, __) {
        if (!completer.isCompleted) completer.complete(null);
      },
    );
    stream.addListener(listener);
    try {
      return await completer.future.timeout(const Duration(seconds: 10));
    } catch (_) {
      return null;
    } finally {
      stream.removeListener(listener);
    }
  }

  /// Pengguna mengambil alih posisi baca (gestur scroll, slider,
  /// auto-scroll): gerbang simpan anchor dibuka dan koreksi resume
  /// berhenti. Sentuhan/tap overlay tidak termasuk.
  void _onUserTookOver() {
    _userTookOver = true;
    _saveGateOpen = true;
  }

  void _startAutoScroll() {
    if (_resuming || _resumeWaiting) {
      // Pilihan eksplisit pengguna: mendarat estimasi di anchor lalu
      // auto-scroll dari sana.
      _abandonResumeForUser();
      final anchor = _resumeAnchor;
      if (anchor != null) _jumpWebtoonToAnchor(anchor, animate: false);
    }
    _onUserTookOver();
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
      _webtoonScroll
          .jumpTo((pos.pixels + step).clamp(0.0, pos.maxScrollExtent));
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
    final next =
        _autoScrollSpeed == 1.0 ? 1.5 : (_autoScrollSpeed == 1.5 ? 2.0 : 1.0);
    setState(() => _autoScrollSpeed = next);
    showTopRightBanner(
      context,
      message:
          'Auto-scroll ${next == next.truncateToDouble() ? '${next.toInt()}×' : '$next×'}',
      icon: Icons.speed_rounded,
      duration: const Duration(milliseconds: 1400),
    );
  }

  Future<void> _syncMangaMetadata(String mangaId, ChapterDetail ch) async {
    final detail =
        await ref.read(mangaRepositoryProvider).fetchMangaDetail(mangaId);
    if (!mounted || detail == null) return;
    final updatedTitle =
        detail.title.trim().isNotEmpty ? detail.title.trim() : _mangaTitle;
    final updatedPoster =
        detail.coverUrl.trim().isNotEmpty ? detail.coverUrl.trim() : _poster;
    setState(() {
      _mangaTitle = updatedTitle;
      _poster = updatedPoster;
    });
    // Perbarui judul & cover di riwayat tanpa mereset lastPageIndex
    await _recordHistory(ch, totalPages: ch.imageUrls.length);
  }

  /// Tulis riwayat (judul/poster/waktu buka) tanpa menyentuh progress.
  /// lastPageIndex lama dipertahankan repository; anchor adalah
  /// sumber kebenaran progress dan hanya ditulis jalur simpan anchor.
  Future<void> _recordHistory(
    ChapterDetail ch, {
    required int totalPages,
  }) async {
    final safeTitle =
        _mangaTitle.trim().isNotEmpty ? _mangaTitle.trim() : 'Komik';
    final entryLabel = ch.chapterNumber.isNotEmpty
        ? 'Ch. ${ch.chapterNumber}'
        : ch.displayLabel;
    await _historyNotifier.upsert(
      HistoryItem(
        entryId: widget.chapterId,
        entryTitle: entryLabel,
        seriesId: _mangaId.isNotEmpty ? _mangaId : ch.mangaId,
        seriesTitle: safeTitle,
        poster: _poster,
        source: MediaSource.belloreaper,
        watchedAt: DateTime.now().millisecondsSinceEpoch,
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

  /// Tinggi halaman [index] dari layout yang sama dengan extent
  /// sliver, supaya tinggi item terkunci persis sama extent-nya.
  double _pageHeight(int index) => _layout().heightAt(index);

  /// Layout tinggi+prefix untuk lebar tampil saat ini.
  ReaderPageLayout _layout() => _layoutForWidth(_readerDisplayWidth());

  /// Layout untuk [width] persis (lebar item dari
  /// dimensions.crossAxisExtent, termasuk batas 860 desktop lewat
  /// padding sliver). Dihitung sekali per lebar/versi rasio/total;
  /// panggilan berikutnya O(1).
  ReaderPageLayout _layoutForWidth(double width) {
    final total = _chapter?.imageUrls.length ?? 0;
    final cached = _cachedLayout;
    if (cached != null &&
        cached.width == width &&
        cached.total == total &&
        _cachedLayoutVersion == _ratiosVersion) {
      return cached;
    }
    final layout = ReaderPageLayout.fromRatios(
      width: width,
      total: total,
      ratios: _aspectRatios,
    );
    _cachedLayout = layout;
    _cachedLayoutVersion = _ratiosVersion;
    return layout;
  }

  double _displayWidthFromViewport() =>
      (isDesktopPlatform && _viewportWidth > 860) ? 860.0 : _viewportWidth;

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
    final probeY = MediaQuery.sizeOf(context).height * readerProbeFraction;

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
    // Fallback (zoom aktif atau belum ada item terukur): layout
    // extent pasti yang sama dengan placeholder dan jump.
    found ??= _layout().pageAtOffset(_webtoonScroll.offset + probeY);

    // Selama resume menunggu dimensi, posisi yang terlihat masih
    // halaman awal di balik overlay: jangan ubah halaman HUD dan
    // jangan timpa progress tersimpan.
    if (_resuming) return;
    // Halaman HUD terpisah dari anchor: HUD mengikuti probe, anchor
    // hanya ditulis bila gerbang simpan terbuka.
    final clamped = found.clamp(0, total - 1);
    if (clamped != _currentPage) {
      setState(() => _currentPage = clamped);
      _precacheAhead(clamped);
    }
    if (_saveGateOpen) _scheduleAnchorSave();
  }

  /// Rasio asli halaman baru diketahui: catat dan jadwalkan satu
  /// rebuild ter-batch supaya tinggi item terkunci ke nilai asli.
  /// Tinggi gambar yang sudah tampil memang segitu, jadi tidak ada
  /// lompatan layout; yang berubah hanya placeholder halaman lain
  /// yang rasio-nya ikut diketahui dan basis hitungan progress.
  void _onAspectRatioKnown(int index, double ratio) {
    if (_aspectRatios[index] == ratio) return;
    _aspectRatios[index] = ratio;
    _ratiosVersion++;
    _schedulePersistAspectRatios();
    if (_ratioRebuildScheduled || !mounted) return;
    _ratioRebuildScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ratioRebuildScheduled = false;
      if (!mounted) return;
      setState(() {});
      // Rasio asli tiba sesudah pendaratan estimasi: koreksi halus
      // menahan anchor di tempat, selama pengguna belum ambil alih.
      final anchor = _resumeAnchor;
      if (anchor != null &&
          index <= anchor.page &&
          !_landingVerified &&
          !_userTookOver &&
          !_resuming &&
          !_resumeWaiting) {
        _correctLanding(anchor, _resumeToken);
      }
    });
  }

  /// Lompat ke halaman [index] dengan tepi atas halaman di garis
  /// probe (anchor frac 0), konsisten dengan definisi anchor.
  void _jumpWebtoonToPage(int index, {bool animate = true}) {
    final total = _chapter?.imageUrls.length ?? 0;
    if (total <= 0) return;
    _jumpWebtoonToAnchor(
      ReaderAnchor(
        page: index.clamp(0, total - 1),
        frac: 0,
        total: total,
        seq: _anchorSeq,
        updatedAt: 0,
      ),
      animate: animate,
    );
  }

  /// Lompat ke offset anchor: fraksi tersimpan kembali di garis
  /// probe 28%, simetris dengan cara anchor disimpan.
  void _jumpWebtoonToAnchor(ReaderAnchor anchor, {bool animate = true}) {
    final ch = _chapter;
    if (ch == null || !_webtoonScroll.hasClients) return;
    final offset = _layout().offsetForAnchor(
      anchor,
      viewportHeight: MediaQuery.sizeOf(context).height,
    );
    final maxScroll = _webtoonScroll.position.maxScrollExtent;
    final target = offset.clamp(0.0, maxScroll > 0 ? maxScroll : offset);
    if (animate) {
      _webtoonScroll.animateTo(
        target,
        duration: AppMotion.of(context, AppMotion.standard),
        curve: Curves.easeOutCubic,
      );
    } else {
      _webtoonScroll.jumpTo(target);
    }
    // Tanpa koreksi post-frame membabi buta: extent pasti membuat
    // lompatan tepat, dan resume diverifikasi terukur terpisah.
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
        (ch.imageUrls.length <= 5 ||
            currentIndex >= (ch.imageUrls.length * 0.6).floor())) {
      _prefetchedNextChapterId = nextId;
      _prefetchNextChapter(nextId);
    }
  }

  Future<void> _prefetchNextChapter(String nextChapterId) async {
    final next =
        await ref.read(mangaRepositoryProvider).prefetchChapter(nextChapterId);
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

  /// Jadwalkan simpan anchor. Timer yang sudah jalan tidak di-reset,
  /// supaya scroll/auto-scroll terus-menerus tetap menulis berkala,
  /// bukan hanya saat berhenti.
  void _scheduleAnchorSave() {
    if (!_saveGateOpen || _resuming) return;
    if (_savePageTimer?.isActive ?? false) return;
    _savePageTimer = Timer(const Duration(milliseconds: 500), () {
      _capturePendingAnchor();
      _writePendingAnchor();
    });
  }

  /// Anchor dari posisi scroll sekarang. Dihitung dari offset scroll
  /// (koordinat konten tak-zoom), jadi zoom tidak menggeser anchor.
  /// Null bila chapter/viewport belum siap.
  ReaderAnchor? _currentAnchor() {
    final total = _chapter?.imageUrls.length ?? 0;
    if (total <= 0 || !_webtoonScroll.hasClients || _viewportHeight <= 0) {
      return null;
    }
    return _layoutForWidth(_displayWidthFromViewport()).anchorAtProbe(
      scrollOffset: _webtoonScroll.offset,
      viewportHeight: _viewportHeight,
      seq: _anchorSeq,
      updatedAt: 0,
    );
  }

  /// Tangkap anchor sekarang sebagai pending bila bergeser melewati
  /// histeresis dari anchor tersimpan. Seq diberikan saat tangkap,
  /// sehingga tulisan yang tertunda kalah dari tulisan yang lebih
  /// baru di repository.
  void _capturePendingAnchor() {
    if (!_saveGateOpen) return;
    final anchor = _currentAnchor();
    if (anchor == null) return;
    final layout = _layoutForWidth(_displayWidthFromViewport());
    // Migrasi total berubah yang belum persisten melewati
    // histeresis: gerbang terbuka berarti pendaratan sudah
    // terverifikasi, pengguna sudah mengambil alih, atau tidak
    // ada resume yang perlu diverifikasi, jadi posisi sekarang
    // layak ditulis walau bergeser kecil dari anchor turunan.
    // Tanpa ini keluar tanpa scroll (atau scroll kecil) membiarkan
    // anchor total lama tersimpan dan penurunan berulang.
    if (!_anchorMigrationPending &&
        !readerAnchorBeyondHysteresis(
          previous: _storedAnchor,
          next: anchor,
          layout: layout,
          viewportHeight: _viewportHeight,
        )) {
      _pendingAnchor = null;
      return;
    }
    _pendingAnchor = anchor.copyWith(
      seq: ++_anchorSeq,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<void> _writePendingAnchor() async {
    final pending = _pendingAnchor;
    if (pending == null) return;
    _pendingAnchor = null;
    _storedAnchor = pending;
    // Setiap anchor pending ber-total chapter sekarang (upgrade
    // pendaratan, tangkapan posisi, pilihan slider), jadi tulisan
    // ini sekaligus mempersistensikan migrasi total berubah.
    _anchorMigrationPending = false;
    await _libraryRepo.updateMangaPageProgress(
      chapterId: widget.chapterId,
      pageIndex: pending.page,
      totalPages: pending.total,
      anchor: pending,
    );
    _historyNotifier.reload();
    _entryProgressNotifier.reload();
  }

  /// Flush anchor saat keluar/ganti chapter. Gerbang tertutup
  /// (resume belum terverifikasi, pengguna belum scroll) berarti
  /// tidak menulis apa pun: anchor tersimpan dipertahankan.
  void _flushAnchorProgress() {
    _savePageTimer?.cancel();
    _capturePendingAnchor();
    _writePendingAnchor();
  }

  /// Simpan anchor eksplisit pilihan pengguna (slider): tanpa
  /// histeresis, halaman tujuan frac 0.
  void _saveExplicitAnchor(int page) {
    final total = _chapter?.imageUrls.length ?? 0;
    if (total <= 0) return;
    _onUserTookOver();
    _pendingAnchor = ReaderAnchor(
      page: page.clamp(0, total - 1),
      frac: 0,
      total: total,
      seq: ++_anchorSeq,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _writePendingAnchor();
  }

  void _toggleHud() {
    final next = !_showHud;
    setState(() => _showHud = next);
    _applySystemUi(visible: next);
  }

  void _openChapter(String chapterId) {
    AppHaptics.light();
    _flushAnchorProgress();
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

  Widget _readerLoading(String message) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                  strokeWidth: 2.2, color: Colors.white),
            ),
            const SizedBox(height: 12),
            Text(message,
                style: const TextStyle(
                    color: AppColors.textMuted, fontSize: AppType.bodySize)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final chapter = _chapter;
    final viewPad = MediaQuery.viewPaddingOf(context);
    final topInset =
        viewPad.top > _stableTopInset ? viewPad.top : _stableTopInset;
    final bottomInset = viewPad.bottom > _stableBottomInset
        ? viewPad.bottom
        : _stableBottomInset;
    final totalPages = chapter?.imageUrls.length ?? 0;
    // Padding samping desktop membuat crossAxisExtent sliver persis
    // 860, sama dengan lebar item dan basis hitungan extent.
    final screenWidth = MediaQuery.sizeOf(context).width;
    final sidePad = (isDesktopPlatform && screenWidth > 860)
        ? (screenWidth - 860) / 2
        : 0.0;

    return Scaffold(
      backgroundColor: AppColors.readerBg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_loading)
            _readerLoading('Memuat chapter...')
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
            NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                // Hanya drag pengguna yang membuka gerbang simpan;
                // lompatan programatis (resume/koreksi) tidak.
                if (notification is ScrollStartNotification &&
                    notification.dragDetails != null) {
                  _onUserTookOver();
                }
                return false;
              },
              child: Listener(
                // Sentuhan tidak membatalkan resume; hanya menghentikan
                // auto-scroll seperti sebelumnya.
                onPointerDown: (_) {
                  if (_autoScrolling) _stopAutoScroll();
                },
                child: GestureDetector(
                  onTap: _toggleHud,
                  onDoubleTapDown: (details) =>
                      _webtoonDoubleTapPos = details.localPosition,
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
                      _webtoonTransform.value =
                          Matrix4.diagonal3Values(scale, scale, 1.0)
                            ..setTranslationRaw(tx, ty, 0.0);
                    }
                  },
                  behavior: HitTestBehavior.translucent,
                  child: InteractiveViewer(
                    transformationController: _webtoonTransform,
                    minScale: 1.0,
                    maxScale: 3.0,
                    panEnabled: _isZoomed,
                    // Extent pasti per halaman: maxScrollExtent dan
                    // offset lompatan tidak lagi estimasi item lazy,
                    // jadi resume jauh tidak ter-clamp. Footer sliver
                    // terpisah yang diukur apa adanya, bukan dipaksa
                    // rumus halaman.
                    child: CustomScrollView(
                      controller: _webtoonScroll,
                      scrollCacheExtent: const ScrollCacheExtent.pixels(1400),
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.symmetric(horizontal: sidePad),
                          sliver: _ExactExtentPageList(
                            itemCount: totalPages,
                            totalExtent: _layout().totalHeight,
                            itemExtentBuilder: (index, dimensions) =>
                                _layoutForWidth(dimensions.crossAxisExtent)
                                    .heightAt(index),
                            itemBuilder: (context, index) => _FullResReaderPage(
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
                            ),
                          ),
                        ),
                        SliverPadding(
                          padding: EdgeInsets.symmetric(horizontal: sidePad),
                          sliver: SliverToBoxAdapter(
                            child: _ChapterEndFooter(
                              chapter: chapter,
                              mangaId: _mangaId,
                              mangaTitle: _mangaTitle,
                              poster: _poster,
                              onOpenChapter: _openChapter,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Overlay penantian dimensi: hanya bila rasio belum lengkap,
          // progres terukur, sentuhan tidak mengubah hasil akhir.
          // Jalan keluar eksplisit lewat tombol "Lompat sekarang";
          // HUD (kembali/slider) tetap di atas overlay.
          if (_resumeWaiting)
            Positioned.fill(
              child: ColoredBox(
                color: AppColors.readerBg,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _readerLoading(
                        'Menyiapkan halaman ${_resumeTargetPage + 1}... '
                        '($_resumeRatiosReady/$_resumeRatiosNeeded)',
                      ),
                      const SizedBox(height: 18),
                      OutlinedButton(
                        onPressed: _jumpNow,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: BorderSide(color: AppColors.borderMedium),
                          shape: const StadiumBorder(),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 8),
                        ),
                        child: const Text('Lompat sekarang',
                            style: TextStyle(fontSize: AppType.bodySize)),
                      ),
                    ],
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
                duration: AppMotion.of(context, AppMotion.standard),
                curve: Curves.easeOutCubic,
                offset: _showHud ? Offset.zero : const Offset(0, -1),
                child: AnimatedOpacity(
                  duration: AppMotion.of(context, AppMotion.standard),
                  opacity: _showHud ? 1.0 : 0.0,
                  child: Container(
                    padding: EdgeInsets.fromLTRB(8, topInset + 6, 8, 10),
                    decoration: BoxDecoration(
                      color: AppColors.bgDeep
                          .withValues(alpha: AppAlpha.surfaceScrim),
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
                                  _mangaTitle.isNotEmpty
                                      ? _mangaTitle
                                      : 'Belloreaper Reader',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppType.bodyLgStrong
                                      .copyWith(color: AppColors.textPrimary),
                                ),
                                if (chapter != null)
                                  Text(
                                    chapter.hudSubtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppColors.textMuted,
                                      fontSize: AppType.captionSize,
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
                            icon: const Icon(Icons.format_list_bulleted_rounded,
                                size: 21),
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
                  duration: AppMotion.of(context, AppMotion.standard),
                  curve: Curves.easeOutCubic,
                  offset: _showHud ? Offset.zero : const Offset(0, 1),
                  child: AnimatedOpacity(
                    duration: AppMotion.of(context, AppMotion.standard),
                    opacity: _showHud ? 1.0 : 0.0,
                    child: Container(
                      padding:
                          EdgeInsets.fromLTRB(14, 10, 14, bottomInset + 12),
                      decoration: BoxDecoration(
                        color: AppColors.bgDeep
                            .withValues(alpha: AppAlpha.surfaceScrim),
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
                                  style: AppType.captionStrong.copyWith(
                                      color: AppColors.textPrimary,
                                      fontFeatures: kTabularFigures),
                                ),
                                Expanded(
                                  child: SliderTheme(
                                    data: SliderTheme.of(context).copyWith(
                                      activeTrackColor: Colors.white,
                                      inactiveTrackColor: Colors.white
                                          .withValues(
                                              alpha: AppAlpha.borderMedium),
                                      thumbColor: Colors.white,
                                      overlayColor: Colors.white
                                          .withValues(alpha: AppAlpha.subtle),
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
                                        // Slider pilihan eksplisit: batalkan
                                        // resume, lompat ke halaman slider.
                                        _abandonResumeForUser();
                                        final target = v.round();
                                        _jumpWebtoonToPage(target,
                                            animate: false);
                                        _precacheAhead(target);
                                        _saveExplicitAnchor(target);
                                      },
                                    ),
                                  ),
                                ),
                                Text(
                                  '$totalPages',
                                  style: const TextStyle(
                                    color: AppColors.textDim,
                                    fontSize: AppType.captionSize,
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
                                      ? () =>
                                          _openChapter(chapter.prevChapterId!)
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
                                  borderRadius:
                                      BorderRadius.circular(AppRadius.card),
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
                                            padding: const EdgeInsets.fromLTRB(
                                                11, 0, 6, 0),
                                            child: Center(
                                              widthFactor: 1,
                                              child: Icon(
                                                _autoScrolling
                                                    ? Icons.pause_rounded
                                                    : Icons
                                                        .slow_motion_video_rounded,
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
                                          ? AppColors.bgDeep.withValues(
                                              alpha: AppAlpha.borderMedium)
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
                                            padding: const EdgeInsets.fromLTRB(
                                                6, 0, 8, 0),
                                            child: Center(
                                              widthFactor: 1,
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    _autoScrollSpeed ==
                                                            _autoScrollSpeed
                                                                .truncateToDouble()
                                                        ? '${_autoScrollSpeed.toInt()}×'
                                                        : '$_autoScrollSpeed×',
                                                    style: TextStyle(
                                                      color: _autoScrolling
                                                          ? AppColors.bgDeep
                                                          : AppColors
                                                              .textSecondary,
                                                      fontSize:
                                                          AppType.captionSize,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      fontFeatures:
                                                          kTabularFigures,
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
                                      ? () =>
                                          _openChapter(chapter.nextChapterId!)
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

/// SliverVariedExtentList dengan total extent persis.
///
/// Offset anak pada SliverVariedExtentList memang pasti dari
/// itemExtentBuilder, tetapi estimateMaxScrollOffset bawaannya tetap
/// estimasi rata-rata item yang sudah ter-layout, sehingga
/// maxScrollExtent (dan lompatan yang di-clamp ke sana) meleset jauh
/// pada chapter dengan tinggi halaman bervariasi. Render object ini
/// melaporkan total extent dari layout yang sudah dihitung sekali,
/// jadi extent keseluruhan benar-benar pasti.
class _ExactExtentPageList extends SliverVariedExtentList {
  _ExactExtentPageList({
    required super.itemBuilder,
    required super.itemExtentBuilder,
    required super.itemCount,
    required this.totalExtent,
  }) : super.builder();

  final double totalExtent;

  @override
  _RenderExactExtentPageList createRenderObject(BuildContext context) {
    final element = context as SliverMultiBoxAdaptorElement;
    return _RenderExactExtentPageList(
      childManager: element,
      itemExtentBuilder: itemExtentBuilder,
      totalExtent: totalExtent,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderExactExtentPageList renderObject,
  ) {
    renderObject
      ..itemExtentBuilder = itemExtentBuilder
      ..totalExtent = totalExtent;
  }
}

class _RenderExactExtentPageList extends RenderSliverVariedExtentList {
  _RenderExactExtentPageList({
    required super.childManager,
    required super.itemExtentBuilder,
    required double totalExtent,
  }) : _totalExtent = totalExtent;

  double _totalExtent;
  set totalExtent(double value) {
    if (_totalExtent == value) return;
    _totalExtent = value;
    markNeedsLayout();
  }

  @override
  double estimateMaxScrollOffset(
    SliverConstraints constraints, {
    int? firstIndex,
    int? lastIndex,
    double? leadingScrollOffset,
    double? trailingScrollOffset,
  }) =>
      _totalExtent;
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

  Future<void> _retry() async {
    await readerCacheManager.removeFile(widget.url);
    if (mounted) {
      setState(() {
        _retryCount++;
        _ratioResolveStarted = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final decodeWidth =
        (widget.displayWidth * MediaQuery.devicePixelRatioOf(context)).ceil();
    // Tinggi item selalu terkunci persis sama extent sliver, baik
    // rasio sudah diketahui maupun masih asumsi default. Begitu rasio
    // asli tiba extent berubah terkendali lewat layout baru, bukan
    // item yang diam-diam lebih tinggi/rendah dari extent-nya.
    return SizedBox(
      key: widget.measureKey,
      width: widget.displayWidth,
      height: widget.pageHeight,
      child: CachedNetworkImage(
        key: ValueKey('${widget.url}#$_retryCount'),
        imageUrl: widget.url,
        cacheManager: readerCacheManager,
        memCacheWidth: decodeWidth,
        httpHeaders: const {'User-Agent': AppConstants.userAgent},
        width: widget.displayWidth,
        height: widget.pageHeight,
        // cover: rasio benar berarti persis pas; rasio basi terpotong
        // rapi di dalam extent, bukan gepeng/celah/overflow.
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        fadeInDuration: AppMotion.fast,
        fadeOutDuration: Duration.zero,
        imageBuilder: (context, imageProvider) {
          return Image(
            image: imageProvider,
            width: widget.displayWidth,
            height: widget.pageHeight,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            frameBuilder: (context, child, frame, _) {
              if (frame != null && widget.cachedAspectRatio == null) {
                _resolveNaturalRatio(imageProvider);
              }
              return child;
            },
          );
        },
        placeholder: (context, _) => _placeholder(),
        errorWidget: (context, _, __) => _error(),
      ),
    );
  }

  Widget _placeholder() {
    // Halaman pendek: nomor saja, tanpa spinner yang overflow.
    // Extent minimum tidak dinaikkan demi placeholder.
    final compact = widget.pageHeight < 90;
    return Container(
      width: double.infinity,
      height: widget.pageHeight,
      color: AppColors.bgDeep,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${widget.pageNumber}',
            style: TextStyle(
              color: AppColors.textDim,
              fontSize: compact ? 13 : 22,
              fontWeight: FontWeight.w600,
              fontFeatures: kTabularFigures,
            ),
          ),
          if (!compact) ...[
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
        ],
      ),
    );
  }

  Widget _error() {
    // Error setinggi extent halaman: halaman pendek memakai baris
    // ringkas supaya tombol muat ulang selalu terjangkau dan tidak
    // overflow; extent tidak dinaikkan.
    if (widget.pageHeight < 150) {
      return Container(
        width: double.infinity,
        height: widget.pageHeight,
        color: AppColors.bgDeep,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.broken_image_outlined,
                color: AppColors.textDim, size: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Halaman ${widget.pageNumber} gagal dimuat',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: AppColors.textMuted, fontSize: AppType.bodySize),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: _retry,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: BorderSide(color: AppColors.borderMedium),
                shape: const StadiumBorder(),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('Muat ulang',
                  style: TextStyle(fontSize: AppType.captionSize)),
            ),
          ],
        ),
      );
    }
    return Container(
      width: double.infinity,
      height: widget.pageHeight,
      color: AppColors.bgDeep,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.broken_image_outlined,
              color: AppColors.textDim, size: 24),
          const SizedBox(height: 8),
          Text(
            'Halaman ${widget.pageNumber} gagal dimuat',
            style: const TextStyle(
                color: AppColors.textMuted, fontSize: AppType.bodySize),
          ),
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: _retry,
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: BorderSide(color: AppColors.borderMedium),
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            ),
            child: const Text('Muat ulang',
                style: TextStyle(fontSize: AppType.captionSize)),
          ),
        ],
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
        borderRadius: BorderRadius.circular(AppRadius.large),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        children: [
          Text(
            'Selesai membaca ${chapter.displayLabel}',
            textAlign: TextAlign.center,
            style: AppType.title.copyWith(color: AppColors.textPrimary),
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
                  trailingIcon: chapter.nextChapterId != null
                      ? Icons.chevron_right_rounded
                      : null,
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
                AppRoutes.mangaDetail(mangaId,
                    title: mangaTitle, poster: poster),
              ),
              style: TextButton.styleFrom(foregroundColor: AppColors.textMuted),
              child: const Text(
                'Kembali ke detail komik',
                style: TextStyle(fontSize: AppType.bodySize),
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
          : (enabled
              ? AppColors.surface
              : AppColors.surface.withValues(alpha: AppAlpha.overlay)),
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(
              color:
                  solidWhite && enabled ? Colors.white : AppColors.borderSubtle,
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
                  style: AppType.bodyStrong
                      .copyWith(color: fg, fontFeatures: kTabularFigures),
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
    final res = await ref
        .read(mangaRepositoryProvider)
        .fetchAllChapters(widget.mangaId);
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

    final list = _chapters == null
        ? const <ChapterItem>[]
        : List<ChapterItem>.from(_chapters!);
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
                  style: AppType.titleLg.copyWith(
                      color: AppColors.textPrimary,
                      fontFeatures: kTabularFigures),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: () => setState(() => _newestFirst = !_newestFirst),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadius.card),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _newestFirst
                              ? Icons.south_rounded
                              : Icons.north_rounded,
                          size: 13,
                          color: AppColors.textMuted,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _newestFirst ? 'Terbaru' : 'Terlama',
                          style: AppType.caption
                              .copyWith(color: AppColors.textSecondary),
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
                borderRadius: BorderRadius.circular(AppRadius.card),
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: TextField(
                controller: _searchController,
                textAlignVertical: TextAlignVertical.center,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: AppType.bodyLgSize,
                  height: 1.2,
                ),
                cursorColor: Colors.white,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Cari nomor atau judul chapter...',
                  hintStyle: const TextStyle(
                      color: AppColors.textDim, fontSize: AppType.bodySize),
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
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 6),
                              itemBuilder: (_, index) {
                                final ch = filtered[index];
                                final active =
                                    ch.chapterId == widget.currentChapterId;
                                final dateStr =
                                    formatShortDateId(ch.releaseDate);
                                final prog =
                                    entryProgressMap[EntryProgress.keyOf(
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
                                  borderRadius:
                                      BorderRadius.circular(AppRadius.card),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () => widget.onSelect(ch),
                                    borderRadius:
                                        BorderRadius.circular(AppRadius.card),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(
                                            AppRadius.card),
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
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Row(
                                                        children: [
                                                          Flexible(
                                                            child: Text(
                                                              'Chapter ${ch.chapterNumber}',
                                                              maxLines: 1,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                              style: TextStyle(
                                                                color: active ||
                                                                        hasProg
                                                                    ? Colors
                                                                        .white
                                                                    : AppColors
                                                                        .textSecondary,
                                                                fontSize: AppType
                                                                    .bodyLgSize,
                                                                fontWeight: active
                                                                    ? FontWeight
                                                                        .w700
                                                                    : FontWeight
                                                                        .w600,
                                                                fontFeatures:
                                                                    kTabularFigures,
                                                              ),
                                                            ),
                                                          ),
                                                          if (active) ...[
                                                            const SizedBox(
                                                                width: 6),
                                                            Container(
                                                              padding:
                                                                  const EdgeInsets
                                                                      .symmetric(
                                                                horizontal: 6,
                                                                vertical: 1.5,
                                                              ),
                                                              decoration:
                                                                  BoxDecoration(
                                                                color: Colors
                                                                    .white
                                                                    .withValues(
                                                                        alpha:
                                                                            0.14),
                                                                borderRadius:
                                                                    BorderRadius
                                                                        .circular(
                                                                            5),
                                                              ),
                                                              child: const Text(
                                                                'Dibaca',
                                                                style:
                                                                    TextStyle(
                                                                  color: Colors
                                                                      .white,
                                                                  fontSize: AppType
                                                                      .microSize,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600,
                                                                ),
                                                              ),
                                                            ),
                                                          ],
                                                        ],
                                                      ),
                                                      if (ch
                                                          .hasUniqueTitle) ...[
                                                        const SizedBox(
                                                            height: 2),
                                                        Text(
                                                          ch.chapterTitle,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style:
                                                              const TextStyle(
                                                            color: Color(
                                                                0xFF8E8E98),
                                                            fontSize: AppType
                                                                .captionSize,
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                if (progLabel != null)
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 6.5,
                                                      vertical: 2.5,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color:
                                                          progColor.withValues(
                                                              alpha: AppAlpha
                                                                  .borderMedium),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              6),
                                                    ),
                                                    child: Text(
                                                      progLabel,
                                                      style: TextStyle(
                                                        color: progColor,
                                                        fontSize:
                                                            AppType.microSize,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        fontFeatures:
                                                            kTabularFigures,
                                                      ),
                                                    ),
                                                  )
                                                else if (dateStr != null)
                                                  Text(
                                                    dateStr,
                                                    style: const TextStyle(
                                                      color: AppColors.textDim,
                                                      fontSize:
                                                          AppType.captionSize,
                                                      fontFeatures:
                                                          kTabularFigures,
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
                                                value: isDone
                                                    ? 1.0
                                                    : prog.fraction,
                                                backgroundColor: Colors.white
                                                    .withValues(
                                                        alpha: AppAlpha.faint),
                                                valueColor:
                                                    AlwaysStoppedAnimation<
                                                        Color>(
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
                            ),
            ),
          ],
        ),
      ),
    );
  }
}
