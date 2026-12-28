import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'package:chewie/chewie.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/network/url_guard.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_haptics.dart';
import '../../../core/utils/desktop_platform.dart';
import '../../../core/utils/failover_logic.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/stream_selector.dart';
import '../../../core/utils/video_bridge_script.dart';
import '../../../data/models/anime_models.dart';
import '../../../data/models/library_models.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/poster_image.dart';
import '../../widgets/pulse_skeleton.dart';
import '../../widgets/segmented_tab_bar.dart';
import '../../widgets/top_banner.dart';
import '../../../core/theme/app_tokens.dart';

class AnimeWatchScreen extends ConsumerStatefulWidget {
  const AnimeWatchScreen({
    super.key,
    required this.source,
    required this.episodeId,
    this.fallbackPoster,
  });

  final MediaSource source;
  final String episodeId;
  final String? fallbackPoster;

  @override
  ConsumerState<AnimeWatchScreen> createState() => _AnimeWatchScreenState();
}

class _AnimeWatchScreenState extends ConsumerState<AnimeWatchScreen>
    with WidgetsBindingObserver {
  late final HistoryNotifier _historyNotifier;

  /// Episode yang sedang diputar. State internal, bukan widget.episodeId,
  /// supaya ganti episode tidak perlu navigasi halaman baru: halaman,
  /// posisi scroll, dan urutan daftar episode tetap, hanya isi player
  /// dan metadata yang diganti di tempat.
  late String _episodeId;
  String? _fallbackPoster;

  EpisodeDetail? _detail;
  bool _loading = true;
  bool _hasError = false;

  /// Sedang pindah episode di halaman yang sama. Detail lama tetap tampil,
  /// area player menunjukkan loading, halaman tidak dikosongkan.
  bool _switchingEpisode = false;

  final ScrollController _scrollController = ScrollController();

  List<QualityOption> _qualityOptions = const [];
  QualityOption? _activeQuality;
  int _candidateIndex = 0;
  int _loadGeneration = 0;

  /// Identitas percobaan failover aktif. Callback player dan pilihan
  /// dialog membawa attemptId saat mereka dibuat; event/pilihan dari
  /// attempt lama (player lama, dialog yang state-nya sudah berubah
  /// karena ganti episode/kualitas) diabaikan.
  final FailoverAttemptTracker _attempts = FailoverAttemptTracker();

  /// Attempt milik player yang sedang terpasang. Diisi saat kandidat
  /// terpilih (attempt baru per kandidat, bukan sekali per antrean) dan
  /// dipakai callback player; bukan _attempts.current saat build, karena
  /// resolve berikutnya menaikkan attempt sebelum kandidat pengganti
  /// terpilih. Pengecualian: stream yang dipertahankan saat antrean
  /// habis diadopsi ulang ke attempt terbaru di _onQualityExhausted.
  int _playerAttemptId = 0;

  /// Sesi player per kandidat terpilih, masuk key player (lihat
  /// playerAttemptKey). Naik hanya saat kandidat baru benar benar
  /// dimuat, jadi ganti kualitas/retry ke URL+indeks yang sama tetap
  /// state player baru, sementara stream yang dipertahankan saat
  /// antrean habis tidak dibuat ulang.
  int _playerSessionId = 0;

  /// Kualitas milik kandidat yang sedang terpasang, snapshot saat
  /// kandidat terpilih. Bukan _activeQuality saat build: itu sudah
  /// diganti di awal resolve, dan memakainya di key akan membuat ulang
  /// player lama pada jalur stream-dipertahankan setelah ganti
  /// kualitas yang semua kandidatnya gagal.
  String _playerQualityId = '';

  /// Kandidat yang sudah dicoba, dikunci per pasangan kualitas+URL
  /// (lihat candidateTriedKey) supaya turun resolusi tidak terblokir
  /// URL yang sama di kualitas sebelumnya.
  final Set<String> _triedUrls = {};

  /// Host yang terbukti down karena error jaringan/HTTP 5xx saja.
  /// Halaman mati dan timeout tanpa bukti playable tidak masuk sini.
  final Set<String> _downHosts = {};

  String _activeStreamUrl = '';
  bool _resolvingServer = false;
  String _statusNote = 'Mencari server yang bisa diputar...';
  String? _serverError;

  // Pelacakan posisi detik video & auto-resume
  int _resumeSeconds = 0;
  int _lastPositionSeconds = 0;
  int _totalDurationSeconds = 0;
  bool _shownResumeToast = false;

  /// Video di server aktif benar benar sudah berputar (posisi bergerak
  /// maju dari laporan pertama). Selama ini true, failover tidak boleh
  /// pindah server sendiri: pengguna sedang nonton.
  bool _playbackStarted = false;
  int? _playbackBaselineSeconds;
  bool _failoverDialogShowing = false;

  /// Aturan penawaran pindah server tengah nonton: batal beda dari
  /// menolak, dan penolakan eksplisit tidak permanen membabi buta.
  final MidWatchOfferTracker _midWatchOffers = MidWatchOfferTracker();
  Timer? _saveProgressTimer;
  int _lastFlushedSeconds = -1;
  int _prevReportedSeconds = -1;

  // Auto-Next Episode countdown saat video selesai
  int? _autoNextSeconds;
  Timer? _autoNextTimer;

  bool _synopsisExpanded = false;
  bool _relatedNewestFirst = true;

  /// Batas tampil awal episode terkait agar seri ratusan episode tidak
  /// membangun semua tile + poster di frame pertama.
  static const int _relatedInitialCount = 30;
  static const int _relatedLoadStep = 60;
  int _relatedVisibleCount = _relatedInitialCount;
  bool _isEmbedFullscreen = false;
  bool _isManualFullscreen = false;

  bool get _isAnyFullscreen => _isEmbedFullscreen || _isManualFullscreen;

  int get _totalUniqueCandidates {
    // Antrean Auto hanya berisi satu tingkat resolusi, jadi total server
    // unik dihitung dari semua opsi, bukan hanya antrean Auto.
    final ids = <String>{
      for (final opt in _qualityOptions)
        for (final c in opt.candidates) c.serverId,
    };
    return ids.length;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _episodeId = widget.episodeId;
    _fallbackPoster = widget.fallbackPoster;
    _historyNotifier = ref.read(historyProvider.notifier);
    if (ref.read(appSettingsProvider).wakelockEnabled) {
      _enableWakelock();
    }
    _loadEpisode();
  }

  @override
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Aplikasi ke latar belakang: simpan progress sekarang juga.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _flushVideoProgress();
    }
  }

  @override
  void didUpdateWidget(AnimeWatchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Rute dipakai ulang dengan episode lain (mis. deep link): pindah di
    // tempat juga, jangan sampai state menunjuk episode lama.
    if (widget.episodeId != oldWidget.episodeId &&
        widget.episodeId != _episodeId) {
      _navigateEpisode(widget.episodeId, widget.fallbackPoster ?? '');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveProgressTimer?.cancel();
    _autoNextTimer?.cancel();
    _scrollController.dispose();
    _flushVideoProgress();
    _disableWakelock();
    _restorePortraitUi();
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

  Future<void> _restorePortraitUi() async {
    try {
      if (isDesktopPlatform) {
        await setDesktopFullscreen(false);
        return;
      }
      if (!isMobilePlatform) return;
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setSystemUIOverlayStyle(AppTheme.defaultSystemUi);
    } catch (_) {}
  }

  Future<void> _toggleManualFullscreen() async {
    AppHaptics.selection();
    final next = !_isManualFullscreen;
    setState(() => _isManualFullscreen = next);
    if (next) {
      try {
        if (isDesktopPlatform) {
          await setDesktopFullscreen(true);
        } else if (isMobilePlatform) {
          await SystemChrome.setPreferredOrientations([
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]);
          await SystemChrome.setEnabledSystemUIMode(
              SystemUiMode.immersiveSticky);
        }
      } catch (_) {}
    } else {
      await _restorePortraitUi();
    }
  }

  void _showToast(String message) {
    if (!mounted) return;
    showTopRightBanner(
      context,
      message: message,
      icon: Icons.play_circle_outline_rounded,
    );
  }

  void _cancelAutoNext() {
    _autoNextTimer?.cancel();
    _autoNextTimer = null;
    if (_autoNextSeconds != null && mounted) {
      setState(() => _autoNextSeconds = null);
    }
  }

  void _startAutoNextCountdown() {
    final nextId = _detail?.nextEpisodeId;
    if (nextId == null ||
        nextId.isEmpty ||
        _autoNextTimer != null ||
        !mounted) {
      return;
    }
    setState(() => _autoNextSeconds = 5);
    _autoNextTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final rem = (_autoNextSeconds ?? 1) - 1;
      if (rem <= 0) {
        timer.cancel();
        _autoNextTimer = null;
        setState(() => _autoNextSeconds = null);
        final poster = (_detail?.poster.isNotEmpty ?? false)
            ? _detail!.poster
            : (_fallbackPoster ?? '');
        _navigateEpisode(nextId, poster);
      } else {
        setState(() => _autoNextSeconds = rem);
      }
    });
  }

  void _resetPlaybackTracking() {
    _playbackStarted = false;
    _playbackBaselineSeconds = null;
  }

  void _onVideoProgress(int posSeconds, int durSeconds, bool resumed) {
    if (posSeconds >= 0) _lastPositionSeconds = posSeconds;
    // Playback pulih jauh dari titik tolak pindah server: penolakan lama
    // gugur, error berikutnya boleh ditawarkan lagi.
    _midWatchOffers.onProgress(_activeStreamUrl, posSeconds);
    if (posSeconds > 0 && durSeconds > 0 && !_playbackStarted) {
      _playbackBaselineSeconds ??= posSeconds;
      if (posSeconds >= _playbackBaselineSeconds! + 3) {
        _playbackStarted = true;
      }
    }
    if (durSeconds > 0) _totalDurationSeconds = durSeconds;

    if (resumed && !_shownResumeToast && posSeconds >= 5) {
      _shownResumeToast = true;
      _showToast('Melanjutkan dari ${formatDurationTimestamp(posSeconds)}');
    }

    if (posSeconds >= 3) {
      // Posisi tidak bergerak (pause/buffering): flush sekarang, jangan
      // menunggu timer, supaya progress tidak hilang kalau aplikasi ditutup.
      if (posSeconds == _prevReportedSeconds) {
        _saveProgressTimer?.cancel();
        _saveProgressTimer = null;
        _flushVideoProgress();
      } else {
        _saveProgressTimer ??= Timer(const Duration(seconds: 15), () {
          _saveProgressTimer = null;
          _flushVideoProgress();
        });
      }
    }
    _prevReportedSeconds = posSeconds;
  }

  void _flushVideoProgress() {
    if (_lastPositionSeconds < 3) return;
    if (_lastPositionSeconds == _lastFlushedSeconds) return;
    _lastFlushedSeconds = _lastPositionSeconds;
    _historyNotifier.updateAnimeProgress(
      source: widget.source,
      episodeId: _episodeId,
      positionSeconds: _lastPositionSeconds,
      durationSeconds: _totalDurationSeconds,
    );
  }

  /// Muat episode [targetEpisodeId] (default episode aktif) di halaman ini.
  /// Dengan [keepPage], detail lama tetap tampil selama memuat dan episode
  /// aktif baru diganti setelah detail baru berhasil diambil; kalau gagal,
  /// episode lama dimuat ulang supaya player tidak menggantung kosong.
  Future<void> _loadEpisode({
    String? targetEpisodeId,
    String? targetPoster,
    bool keepPage = false,
  }) async {
    final targetId = targetEpisodeId ?? _episodeId;
    final keepOldPage = keepPage && _detail != null && targetId != _episodeId;
    final gen = ++_loadGeneration;
    _attempts.beginAttempt();
    _triedUrls.clear();
    _downHosts.clear();

    // Baca detik tersimpan sebelum upsert riwayat (cek riwayat & progress per-episode)
    final existing = _historyNotifier.findForEpisode(widget.source, targetId);
    final savedEntry = ref
        .read(entryProgressProvider.notifier)
        .forEntry(widget.source, targetId);
    final int savedSec;
    final int savedDur;
    if (existing != null && existing.hasResumableVideoProgress) {
      savedSec = existing.lastPositionSeconds!;
      savedDur = existing.totalDurationSeconds ?? 0;
    } else if (savedEntry != null &&
        savedEntry.position >= 5 &&
        !savedEntry.isAnimeCompleted) {
      savedSec = savedEntry.position;
      savedDur = savedEntry.total;
    } else {
      savedSec = 0;
      savedDur = existing?.totalDurationSeconds ?? savedEntry?.total ?? 0;
    }

    setState(() {
      // Pindah episode: halaman dan detail lama tetap, player saja yang
      // dikosongkan (player lama ter-dispose) dan menunjukkan loading.
      _loading = !keepOldPage;
      _switchingEpisode = keepOldPage;
      _hasError = false;
      _serverError = null;
      _activeStreamUrl = '';
      if (!keepOldPage) {
        _qualityOptions = const [];
        _activeQuality = null;
      }
      _candidateIndex = 0;
      _resumeSeconds = savedSec;
      _lastPositionSeconds = savedSec;
      _resetPlaybackTracking();
      _midWatchOffers.reset();
      _lastFlushedSeconds = -1;
      _prevReportedSeconds = -1;
      _totalDurationSeconds = savedDur;
      _shownResumeToast = false;
      _statusNote = keepOldPage
          ? 'Memuat episode...'
          : 'Mencari server yang bisa diputar...';
    });

    final detail = await ref
        .read(animeRepositoryProvider)
        .fetchEpisode(widget.source, targetId);
    if (!mounted || gen != _loadGeneration) return;

    if (detail == null) {
      if (keepOldPage) {
        // Gagal pindah: tetap di episode lama, muat ulang player-nya.
        setState(() => _switchingEpisode = false);
        _showToast('Gagal memuat episode, tetap di episode ini');
        await _loadEpisode();
        return;
      }
      setState(() {
        _loading = false;
        _switchingEpisode = false;
        _hasError = true;
      });
      return;
    }

    final options = buildQualityOptions(detail);
    final preferredQ = ref.read(appSettingsProvider).preferredQuality;
    final initialQuality = pickInitialQuality(options, preferredQ);

    setState(() {
      // Detail baru berhasil diambil: baru sekarang episode aktif diganti.
      _episodeId = targetId;
      if (targetPoster != null && targetPoster.isNotEmpty) {
        _fallbackPoster = targetPoster;
      }
      _detail = detail;
      _loading = false;
      _switchingEpisode = false;
      _qualityOptions = options;
      _activeQuality = initialQuality;
    });

    // Catat riwayat tontonan (pertahankan detik terakhir jika episode sama)
    final epNum = parseEpisodeNumber(detail.title);
    final compactEp = epNum != null
        ? 'Episode ${epNum == epNum.truncateToDouble() ? epNum.toInt() : epNum}'
        : detail.title;
    final poster =
        detail.poster.isNotEmpty ? detail.poster : (_fallbackPoster ?? '');
    unawaited(
      _historyNotifier.upsert(
        HistoryItem(
          entryId: targetId,
          entryTitle: compactEp,
          seriesId: detail.animeId,
          seriesTitle: detail.seriesTitle,
          poster: poster,
          source: widget.source,
          watchedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      ),
    );

    if (initialQuality == null) {
      setState(() {
        _serverError = 'Sumber video belum tersedia untuk episode ini.';
      });
      return;
    }

    // Diam-diam prefetch metadata + URL server episode berikutnya agar tombol Next instan
    if (detail.nextEpisodeId != null && detail.nextEpisodeId!.isNotEmpty) {
      unawaited(
        ref.read(animeRepositoryProvider).prefetchEpisode(
              widget.source,
              detail.nextEpisodeId!,
              preferredQuality: preferredQ,
            ),
      );
    }

    await _resolveFromQueue(initialQuality,
        startIndex: 0, note: 'Mencari server yang bisa diputar...');
  }

  /// Cari dan muat kandidat server pertama yang valid secara otomatis, melewati URL duplikat/rusak.
  Future<void> _resolveFromQueue(
    QualityOption option, {
    required int startIndex,
    required String note,
  }) async {
    final gen = ++_loadGeneration;
    _attempts.beginAttempt();
    setState(() {
      _activeQuality = option;
      _resolvingServer = true;
      _serverError = null;
      _statusNote = note;
    });

    final repo = ref.read(animeRepositoryProvider);

    for (var i = startIndex; i < option.candidates.length; i++) {
      final candidate = option.candidates[i];
      final url = await repo.fetchServerUrl(widget.source, candidate.serverId);
      if (!mounted || gen != _loadGeneration) return;
      if (url == null || url.isEmpty) continue;
      final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
      if (host.isNotEmpty && _downHosts.contains(host)) continue;
      if (!_triedUrls.add(candidateTriedKey(option.id, url))) continue;

      // Attempt dan sesi player per kandidat terpilih, bukan sekali per
      // antrean: kandidat ini identitasnya sendiri, dan key player-nya
      // beda dari player sebelumnya walau URL dan indeksnya sama
      // (ganti kualitas manual/retry ke embed yang sama), jadi state
      // player lama tidak dipakai ulang dengan callback attempt baru.
      _playerAttemptId = _attempts.beginAttempt();
      _resetPlaybackTracking();
      setState(() {
        _playerSessionId++;
        _playerQualityId = option.id;
        _candidateIndex = i;
        _activeStreamUrl = url;
        _resolvingServer = false;
        _serverError = null;
      });
      return;
    }

    if (!mounted || gen != _loadGeneration) return;
    await _onQualityExhausted(option);
  }

  /// Tidak ada server di tingkat resolusi [option] yang bisa diputar.
  /// Berhenti dan tanya pengguna: turun satu tingkat resolusi, coba lagi
  /// server yang sama, atau nanti saja. Ini berlaku juga untuk Auto,
  /// yang antreannya hanya tingkat tertinggi yang tersedia, jadi Auto
  /// tidak pernah turun resolusi diam diam. Di tingkat terendah tidak
  /// ada turun lagi: jalan keluarnya coba lagi, pilih manual, atau nanti
  /// saja. Penurunan darurat ini tidak menimpa preferredQuality
  /// tersimpan; hanya pilihan manual di _selectQuality yang menulisnya.
  /// Pilihan dialog hanya diterapkan bila attempt masih sama saat dialog
  /// ditutup; kalau state sudah berubah (ganti episode/kualitas), pilihan
  /// basi diabaikan.
  Future<void> _onQualityExhausted(QualityOption option) async {
    final attemptId = _attempts.current;
    final lower = nextLowerQuality(_qualityOptions, option.id);
    // Sampai sini dari tombol ganti server saat video masih jalan:
    // jangan matikan stream yang sedang diputar hanya untuk bertanya.
    // "Nanti saja" harus benar benar mempertahankan playback.
    final keepCurrentStream = _playbackStarted && _activeStreamUrl.isNotEmpty;
    setState(() {
      _resolvingServer = false;
      if (keepCurrentStream) {
        // Player yang sama dipertahankan: adopsi ulang ke attempt
        // terbaru supaya callback-nya (progres/failover) tetap berlaku,
        // tanpa sesi baru di key player jadi playback tidak restart.
        _playerAttemptId = attemptId;
      }
      if (!keepCurrentStream) {
        _activeStreamUrl = '';
        _serverError = lower != null
            ? 'Server ${option.chipLabel} tidak bisa diputar.'
            : 'Server ${option.chipLabel} tidak bisa diputar. '
                'Coba lagi untuk mencoba server yang sama.';
      }
    });
    if (_failoverDialogShowing || !mounted) return;
    _failoverDialogShowing = true;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Server ${option.chipLabel} tidak bisa diputar'),
        content: Text(
          lower != null
              ? 'Tidak ada server ${option.chipLabel} yang bisa diputar. '
                  'Turun ke ${lower.chipLabel}? '
                  'Pilihan kualitasmu tidak diubah.'
              : 'Tidak ada server ${option.chipLabel} yang bisa diputar '
                  'dan tidak ada resolusi lebih rendah. Coba lagi server '
                  'yang sama atau pilih kualitas lain secara manual. '
                  'Pilihan kualitasmu tidak diubah.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('later'),
            child: const Text('Nanti saja'),
          ),
          if (lower == null)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('manual'),
              child: const Text('Pilih manual'),
            ),
          if (lower != null)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('retry'),
              child: Text('Coba lagi ${option.chipLabel}'),
            ),
          if (lower != null)
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('downgrade'),
              child: Text('Turun ke ${lower.chipLabel}'),
            )
          else
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('retry'),
              child: Text('Coba lagi ${option.chipLabel}'),
            ),
        ],
      ),
    );
    _failoverDialogShowing = false;
    if (!mounted || !_attempts.isCurrent(attemptId)) return;
    if (choice == 'manual') {
      _openQualitySheet();
    } else if (choice == 'downgrade' && lower != null) {
      if (_lastPositionSeconds >= 5) {
        _resumeSeconds = _lastPositionSeconds;
        _shownResumeToast = true;
      }
      // _triedUrls tidak dibersihkan: kuncinya per kualitas+URL, jadi
      // kandidat kualitas bawah tidak terblokir percobaan kualitas ini.
      // _downHosts juga tetap: isinya hanya host error jaringan/5xx.
      await _resolveFromQueue(
        lower,
        startIndex: 0,
        note: 'Memuat ${lower.chipLabel}...',
      );
    } else if (choice == 'retry') {
      _triedUrls.clear();
      _downHosts.clear();
      await _resolveFromQueue(
        option,
        startIndex: 0,
        note: 'Mencari server ${option.chipLabel} yang bisa diputar...',
      );
    }
  }

  Future<void> _selectQuality(QualityOption option) async {
    if (_switchingEpisode) return;
    if (_lastPositionSeconds >= 5) {
      _resumeSeconds = _lastPositionSeconds;
      _shownResumeToast = true;
    }
    ref.read(appSettingsProvider.notifier).setPreferredQuality(option.id);
    _triedUrls.clear();
    _downHosts.clear();
    await _resolveFromQueue(
      option,
      startIndex: 0,
      note: 'Memuat ${option.chipLabel}...',
    );
  }

  /// Failover saat embed error HTTP/jaringan, halaman mati (soft-404),
  /// atau macet sebelum video jalan. Event dari attempt lama diabaikan.
  /// Kalau pengguna sudah benar benar nonton, jangan pindah server
  /// sendiri: tawarkan pilihan saja.
  Future<void> _handleAutoFailover(
    FailoverFailureKind kind, {
    required int attemptId,
  }) async {
    if (!_attempts.isCurrent(attemptId)) return;
    final active = _activeQuality;
    if (active == null || _resolvingServer || _switchingEpisode) return;
    if (_playbackStarted) {
      await _offerMidWatchSwitch(kind: kind, attemptId: attemptId);
      return;
    }
    if (marksHostDown(kind)) {
      final failedHost =
          Uri.tryParse(_activeStreamUrl)?.host.toLowerCase() ?? '';
      if (failedHost.isNotEmpty) _downHosts.add(failedHost);
    }
    if (_lastPositionSeconds >= 5) {
      _resumeSeconds = _lastPositionSeconds;
      _shownResumeToast = true;
    }
    final nextIndex = _candidateIndex + 1;
    if (nextIndex < active.candidates.length) {
      // Satu toast teragregasi berisi posisi antrean, bukan klaim server
      // mati sebelum penggantinya terbukti bisa diputar.
      _showToast(
        'Mencoba server lain di ${active.chipLabel} '
        '(${nextIndex + 1} dari ${active.candidates.length})',
      );
    }
    await _resolveFromQueue(
      active,
      startIndex: nextIndex,
      note: 'Mencoba server lain di ${active.chipLabel}...',
    );
  }

  /// Server bermasalah di tengah nonton: pengguna yang memutuskan.
  /// "Nanti saja" dan ketuk di luar dialog adalah batal, bukan penolakan:
  /// boleh ditanya lagi setelah jeda singkat. "Tetap di sini" adalah
  /// penolakan eksplisit untuk URL ini, tetapi gugur bila playback pulih
  /// atau error berulang memburuk (lihat MidWatchOfferTracker).
  Future<void> _offerMidWatchSwitch({
    required FailoverFailureKind kind,
    required int attemptId,
  }) async {
    if (_failoverDialogShowing || !mounted) return;
    final url = _activeStreamUrl;
    if (!_midWatchOffers.shouldOffer(url, now: DateTime.now())) {
      // Error baru setelah penolakan/snooze: catat, dan tawarkan lagi
      // hanya bila error berulang sudah memburuk melewati ambang.
      _midWatchOffers.recordFailureWhileDeclined(url);
      if (!_midWatchOffers.shouldOffer(url, now: DateTime.now())) return;
    }
    final chipLabel = _activeQuality?.chipLabel ?? '';
    _failoverDialogShowing = true;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Server bermasalah'),
        content: Text(
          'Video yang sedang diputar bermasalah. '
          'Pindah ke server lain di $chipLabel? '
          'Resolusi tetap sama, posisi nonton dipertahankan, '
          'mungkin ada buffering singkat.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('later'),
            child: const Text('Nanti saja'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('stay'),
            child: const Text('Tetap di sini'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('switch'),
            child: const Text('Pindah server'),
          ),
        ],
      ),
    );
    _failoverDialogShowing = false;
    // State berubah selama dialog terbuka (ganti episode/kualitas):
    // pilihan untuk attempt lama tidak diterapkan ke state baru.
    if (!mounted || !_attempts.isCurrent(attemptId)) return;
    if (choice == 'switch') {
      if (marksHostDown(kind)) {
        final failedHost = Uri.tryParse(url)?.host.toLowerCase() ?? '';
        if (failedHost.isNotEmpty) _downHosts.add(failedHost);
      }
      await _switchToNextBackup();
    } else if (choice == 'stay') {
      _midWatchOffers.recordDecline(
        url,
        positionSeconds: _lastPositionSeconds,
      );
    } else {
      // 'later' atau null (ketuk di luar dialog / tombol kembali): batal.
      _midWatchOffers.recordSnooze(url, DateTime.now());
    }
  }

  /// Tombol 1-tap user saat video lag/buffering untuk pindah ke server lain berikutnya.
  Future<void> _switchToNextBackup() async {
    final active = _activeQuality;
    if (active == null || _resolvingServer || _switchingEpisode) return;
    AppHaptics.selection();
    if (_lastPositionSeconds >= 5) {
      _resumeSeconds = _lastPositionSeconds;
      _shownResumeToast = true;
    }

    final hasMoreInActive = _candidateIndex + 1 < active.candidates.length;
    if (hasMoreInActive) {
      await _resolveFromQueue(
        active,
        startIndex: _candidateIndex + 1,
        note: 'Pindah ke server lain...',
      );
      return;
    }

    // Server terakhir di tingkat ini, termasuk Auto yang antreannya
    // hanya satu tingkat: konfirmasi turun satu tingkat atau coba lagi,
    // sama seperti failover otomatis. Tidak ada reset-putar-ulang dan
    // tidak ada turun resolusi diam diam.
    await _onQualityExhausted(active);
  }

  void _openQualitySheet() {
    if (_qualityOptions.isEmpty) return;
    AppHaptics.selection();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _QualityBottomSheet(
        options: _qualityOptions,
        activeQualityId: _activeQuality?.id ?? 'auto',
        canSwitchBackup: _totalUniqueCandidates > 1,
        onSelectQuality: (opt) {
          Navigator.of(ctx).pop();
          if (opt.id != _activeQuality?.id || _activeStreamUrl.isEmpty) {
            _selectQuality(opt);
          }
        },
        onSwitchBackup: () {
          Navigator.of(ctx).pop();
          _switchToNextBackup();
        },
      ),
    );
  }

  void _openDownloadSheet(DownloadData dl) {
    AppHaptics.selection();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _DownloadBottomSheet(
        downloadData: dl,
        onOpenUrl: (raw) async {
          final uri = Uri.tryParse(raw);
          if (uri == null) return;
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        },
      ),
    );
  }

  /// Pindah episode di halaman yang sama: tanpa navigasi, tanpa transisi
  /// halaman, posisi scroll dan urutan daftar episode tidak berubah.
  /// Dipakai daftar episode, tombol Prev/Next, dan auto-next.
  void _navigateEpisode(String episodeId, String poster) {
    if (episodeId.isEmpty || episodeId == _episodeId || _switchingEpisode) {
      return;
    }
    _cancelAutoNext();
    AppHaptics.light();
    // Progress episode lama disimpan sebelum state posisi direset.
    _flushVideoProgress();
    _saveProgressTimer?.cancel();
    _saveProgressTimer = null;
    unawaited(
      _loadEpisode(
        targetEpisodeId: episodeId,
        targetPoster: poster,
        keepPage: true,
      ),
    );
  }

  List<RelatedEpisode> _sortedRelated(EpisodeDetail d) {
    final copy = List<RelatedEpisode>.from(d.relatedEpisodes);
    copy.sort((a, b) {
      final na = parseEpisodeNumber(a.title);
      final nb = parseEpisodeNumber(b.title);
      if (na != null && nb != null) {
        return _relatedNewestFirst ? nb.compareTo(na) : na.compareTo(nb);
      }
      return 0;
    });
    return copy;
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    // Ditangkap sebagai nilai lokal: callback player membawa attempt
    // kandidat yang sedang terpasang, bukan attempt terbaru saat
    // callback terlambat datang dari player lama atau saat resolve
    // berikutnya sudah mulai tapi kandidatnya belum terpilih.
    final playerAttemptId = _playerAttemptId;
    final settings = ref.watch(appSettingsProvider);
    // Hanya rebuild kalau progress episode terkait (selain yang sedang
    // diputar) berubah; flush progress episode ini tidak memicu rebuild.
    final relatedIds = detail == null
        ? const <String>[]
        : detail.relatedEpisodes
            .map((e) => e.episodeId)
            .where((id) => id != _episodeId)
            .toList();
    ref.watch(
      entryProgressProvider.select(
        (map) => relatedIds
            .map((id) =>
                map[EntryProgress.keyOf(widget.source, id)]?.position ?? -1)
            .join(','),
      ),
    );
    final entryProgressMap = ref.read(entryProgressProvider);
    final screenSize = MediaQuery.sizeOf(context);
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final isFs = _isAnyFullscreen;
    final hasDownloads = detail?.downloadData?.isNotEmpty ?? false;
    final hasQualities = _qualityOptions.isNotEmpty;
    final hasRealSynopsis = detail != null &&
        detail.synopsis.trim().isNotEmpty &&
        detail.synopsis.trim() != '-';
    final related =
        detail != null ? _sortedRelated(detail) : const <RelatedEpisode>[];

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_isAnyFullscreen) {
            setState(() {
              _isEmbedFullscreen = false;
              _isManualFullscreen = false;
            });
            _restorePortraitUi();
          }
        },
        const SingleActivator(LogicalKeyboardKey.f11): () {
          if (isDesktopPlatform &&
              !_loading &&
              !_resolvingServer &&
              _activeStreamUrl.isNotEmpty) {
            _toggleManualFullscreen();
          }
        },
      },
      child: Focus(
        autofocus: isDesktopPlatform,
        child: PopScope(
          canPop: !isFs,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && isFs) {
              setState(() {
                _isEmbedFullscreen = false;
                _isManualFullscreen = false;
              });
              _restorePortraitUi();
            }
          },
          child: Scaffold(
            backgroundColor: isFs ? Colors.black : AppColors.bg,
            body: Column(
              children: [
                // Tetap pertahankan slot index 0 agar toggle fullscreen TIDAK menggeser/unmount WebView video!
                SizedBox(
                  width: screenSize.width,
                  height: isFs ? 0 : topInset,
                  child: const ColoredBox(color: Colors.black),
                ),

                // Sticky 16:9 Hybrid Video Player (key & posisi tree stabil agar tidak reload saat fullscreen)
                SizedBox(
                  key: const ValueKey('bellonime-player-slot'),
                  width: screenSize.width,
                  height: isFs
                      ? screenSize.height
                      : (screenSize.width * 9 / 16).clamp(
                          200.0,
                          screenSize.height * (isDesktopPlatform ? 0.62 : 0.54),
                        ),
                  child: Container(
                    color: Colors.black,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (_loading || _switchingEpisode)
                          Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 28,
                                  height: 28,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: Colors.white,
                                  ),
                                ),
                                if (_switchingEpisode) ...[
                                  const SizedBox(height: 10),
                                  const Text(
                                    'Memuat episode...',
                                    style: TextStyle(
                                      color: AppColors.textMuted,
                                      fontSize: AppType.bodySize,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          )
                        else if (_resolvingServer)
                          Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 26,
                                  height: 26,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  _statusNote,
                                  style: const TextStyle(
                                    color: AppColors.textMuted,
                                    fontSize: AppType.bodySize,
                                  ),
                                ),
                              ],
                            ),
                          )
                        else if (_serverError != null ||
                            _activeStreamUrl.isEmpty)
                          Center(
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.play_disabled_rounded,
                                    color: AppColors.textMuted,
                                    size: 30,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    _serverError ??
                                        'Video belum tersedia untuk episode ini.',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: AppColors.textMuted,
                                      fontSize: AppType.bodySize,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  FilledButton(
                                    onPressed: () {
                                      _triedUrls.clear();
                                      _downHosts.clear();
                                      if (hasQualities) {
                                        _resolveFromQueue(
                                          _activeQuality ??
                                              _qualityOptions.first,
                                          startIndex: 0,
                                          note:
                                              'Mencari server yang bisa diputar...',
                                        );
                                      } else {
                                        // Belum ada opsi kualitas (detail/server
                                        // belum termuat): muat ulang episode.
                                        _loadEpisode();
                                      }
                                    },
                                    style: FilledButton.styleFrom(
                                      backgroundColor: Colors.white,
                                      foregroundColor: AppColors.bgDeep,
                                      shape: const StadiumBorder(),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 18,
                                        vertical: 8,
                                      ),
                                      minimumSize: const Size(48, 48),
                                    ),
                                    child: const Text(
                                      'Coba lagi',
                                      style: AppType.bodyStrong,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else
                          _HybridVideoPlayer(
                            // Key per sesi kandidat: episode, kualitas, URL,
                            // indeks, dan sesi. Ganti kualitas manual atau
                            // retry ke URL+indeks yang sama tetap player
                            // baru (state, nonce, watchdog, resume segar);
                            // stream yang dipertahankan saat antrean habis
                            // sesinya sama jadi tidak dibuat ulang.
                            key: ValueKey(
                              playerAttemptKey(
                                episodeId: _episodeId,
                                qualityId: _playerQualityId,
                                url: _activeStreamUrl,
                                candidateIndex: _candidateIndex,
                                sessionId: _playerSessionId,
                              ),
                            ),
                            url: _activeStreamUrl,
                            resumeSeconds: _resumeSeconds,
                            adBlockEnabled: settings.adBlockEnabled,
                            // Callback player lama yang terlambat datang setelah
                            // pindah episode/kualitas tidak boleh mengotori
                            // state baru: attemptId-nya sudah basi.
                            onProgressReported: (pos, dur, resumed) {
                              if (_switchingEpisode ||
                                  !_attempts.isCurrent(playerAttemptId)) {
                                return;
                              }
                              _onVideoProgress(pos, dur, resumed);
                            },
                            onPlaybackEnded: () {
                              if (_switchingEpisode ||
                                  !_attempts.isCurrent(playerAttemptId)) {
                                return;
                              }
                              _startAutoNextCountdown();
                            },
                            onPlaybackFailed: (kind) {
                              if (_switchingEpisode ||
                                  !_attempts.isCurrent(playerAttemptId)) {
                                return;
                              }
                              _handleAutoFailover(
                                kind,
                                attemptId: playerAttemptId,
                              );
                            },
                            onFullscreenChanged: (isEmbedFs) {
                              if (mounted) {
                                setState(() {
                                  _isEmbedFullscreen = isEmbedFs;
                                  if (!isEmbedFs) _isManualFullscreen = false;
                                });
                              }
                            },
                            onSwitchBackup: _totalUniqueCandidates > 1
                                ? _switchToNextBackup
                                : null,
                          ),

                        // Subtle top-left back button saat tidak fullscreen
                        if (!isFs)
                          Positioned(
                            top: 8,
                            left: 8,
                            child: Tooltip(
                              message: 'Kembali',
                              child: Material(
                                color: Colors.black
                                    .withValues(alpha: AppAlpha.overlay),
                                shape: const CircleBorder(),
                                child: InkWell(
                                  onTap: () => context.pop(),
                                  customBorder: const CircleBorder(),
                                  // Target sentuh 48dp, ikon tetap 19dp.
                                  child: const SizedBox(
                                    width: 48,
                                    height: 48,
                                    child: Icon(
                                      Icons.arrow_back_rounded,
                                      color: Colors.white,
                                      size: 19,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),

                        // Tombol manual landscape fullscreen
                        if (!_loading &&
                            !_resolvingServer &&
                            _activeStreamUrl.isNotEmpty &&
                            !_isEmbedFullscreen &&
                            _autoNextSeconds == null)
                          Positioned(
                            top: 8,
                            right: 8,
                            child: Tooltip(
                              message: _isManualFullscreen
                                  ? 'Keluar layar penuh'
                                  : 'Layar penuh',
                              child: Material(
                                color: Colors.black
                                    .withValues(alpha: AppAlpha.overlay),
                                shape: const CircleBorder(),
                                child: InkWell(
                                  onTap: _toggleManualFullscreen,
                                  customBorder: const CircleBorder(),
                                  // Target sentuh 48dp, ikon tetap 19dp.
                                  child: SizedBox(
                                    width: 48,
                                    height: 48,
                                    child: Icon(
                                      _isManualFullscreen
                                          ? Icons.fullscreen_exit_rounded
                                          : Icons.fullscreen_rounded,
                                      color: Colors.white,
                                      size: 19,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),

                        // Banner Auto-Next Episode di pojok kanan atas player (tidak tutupi subtitle)
                        if (_autoNextSeconds != null &&
                            detail?.nextEpisodeId != null)
                          Positioned(
                            top: 10,
                            right: 10,
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(11, 0, 0, 0),
                              decoration: BoxDecoration(
                                color: AppColors.surfaceElevated
                                    .withValues(alpha: AppAlpha.surfaceScrim),
                                borderRadius:
                                    BorderRadius.circular(AppRadius.card),
                                border:
                                    Border.all(color: AppColors.borderMedium),
                                boxShadow: isWindowsPlatform
                                    ? null
                                    : [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                              alpha: AppAlpha.strong),
                                          blurRadius: 16,
                                          offset: const Offset(0, 6),
                                        ),
                                      ],
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Berikutnya · ${_autoNextSeconds}s',
                                    style: AppType.captionStrong.copyWith(
                                        color: Colors.white,
                                        fontFeatures: kTabularFigures),
                                  ),
                                  const SizedBox(width: 4),
                                  // Target sentuh Putar minimal 48dp tinggi,
                                  // visual tombol tetap ringkas di tengah.
                                  Semantics(
                                    button: true,
                                    label: 'Putar episode berikutnya sekarang',
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () {
                                        final poster = detail!.poster.isNotEmpty
                                            ? detail.poster
                                            : (_fallbackPoster ?? '');
                                        _navigateEpisode(
                                            detail.nextEpisodeId!, poster);
                                      },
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
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 9,
                                                vertical: 4.5,
                                              ),
                                              decoration: BoxDecoration(
                                                color: Colors.white,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                        AppRadius.chip),
                                              ),
                                              child: Text(
                                                'Putar',
                                                style: AppType.captionStrong
                                                    .copyWith(
                                                        color:
                                                            AppColors.bgDeep),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Semantics(
                                    button: true,
                                    label: 'Tutup, jangan lanjut otomatis',
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () {
                                        AppHaptics.selection();
                                        _cancelAutoNext();
                                      },
                                      child: const SizedBox(
                                        width: 48,
                                        height: 48,
                                        child: Icon(
                                          Icons.close_rounded,
                                          size: 15,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

                // Scrollable metadata, action bars, synopsis & related episodes
                if (!isFs)
                  Expanded(
                    child: _loading
                        ? const Padding(
                            padding: EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                PulseSkeleton(width: 140, height: 13),
                                SizedBox(height: 10),
                                PulseSkeleton(height: 20),
                                SizedBox(height: 16),
                                Row(
                                  children: [
                                    Expanded(child: PulseSkeleton(height: 42)),
                                    SizedBox(width: 10),
                                    PulseSkeleton(width: 112, height: 42),
                                  ],
                                ),
                                SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(child: PulseSkeleton(height: 42)),
                                    SizedBox(width: 10),
                                    Expanded(child: PulseSkeleton(height: 42)),
                                  ],
                                ),
                              ],
                            ),
                          )
                        : _hasError || detail == null
                            ? ErrorStateView(
                                title: 'Gagal memuat episode',
                                message:
                                    'Periksa koneksi internetmu atau coba lagi.',
                                onAction: _loadEpisode,
                              )
                            : ListView(
                                // Controller tetap: posisi scroll bertahan saat
                                // pindah episode di halaman yang sama.
                                controller: _scrollController,
                                padding: EdgeInsets.fromLTRB(
                                    16, 14, 16, bottomInset + 28),
                                children: [
                                  // Breadcrumb ‹ seriesTitle
                                  Row(
                                    children: [
                                      Expanded(
                                        child: GestureDetector(
                                          onTap: detail.animeId.isEmpty
                                              ? null
                                              : () => context.push(
                                                    AppRoutes.animeDetail(
                                                      widget.source,
                                                      detail.animeId,
                                                      poster: detail
                                                              .poster.isNotEmpty
                                                          ? detail.poster
                                                          : _fallbackPoster,
                                                      title: detail.seriesTitle,
                                                    ),
                                                  ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(
                                                Icons.chevron_left_rounded,
                                                size: 17,
                                                color: AppColors.textMuted,
                                              ),
                                              const SizedBox(width: 2),
                                              Flexible(
                                                child: Text(
                                                  detail.seriesTitle,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: AppType.body.copyWith(
                                                      color:
                                                          AppColors.textMuted),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),

                                  const SizedBox(height: 6),

                                  Text(
                                    detail.title,
                                    style: AppType.titleLg.copyWith(
                                        color: AppColors.textPrimary,
                                        height: 1.28,
                                        letterSpacing: -0.3),
                                  ),

                                  const SizedBox(height: 14),

                                  // Symmetric 2-row action bar
                                  // Row 1: Kualitas Otomatis (tanpa nama host ribet) | Download
                                  Row(
                                    children: [
                                      Expanded(
                                        flex: 3,
                                        child: _ActionTileButton(
                                          onTap: hasQualities
                                              ? _openQualitySheet
                                              : null,
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              if (_resolvingServer)
                                                const SizedBox(
                                                  width: 12,
                                                  height: 12,
                                                  child:
                                                      CircularProgressIndicator(
                                                    strokeWidth: 1.8,
                                                    color: Colors.white,
                                                  ),
                                                )
                                              else
                                                Icon(
                                                  Icons.high_quality_outlined,
                                                  size: 15.5,
                                                  color: hasQualities
                                                      ? AppColors.textSecondary
                                                      : AppColors.textDim,
                                                ),
                                              const SizedBox(width: 6),
                                              Flexible(
                                                child: Text(
                                                  _resolvingServer
                                                      ? 'Menyiapkan...'
                                                      : 'Kualitas · ${_activeQuality?.chipLabel ?? 'Auto'}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: AppType.bodyStrong
                                                      .copyWith(
                                                          color: AppColors
                                                              .textPrimary,
                                                          fontFeatures:
                                                              kTabularFigures),
                                                ),
                                              ),
                                              const SizedBox(width: 3),
                                              const Icon(
                                                Icons
                                                    .keyboard_arrow_down_rounded,
                                                size: 17,
                                                color: AppColors.textMuted,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 2,
                                        child: _ActionTileButton(
                                          onTap: hasDownloads
                                              ? () => _openDownloadSheet(
                                                  detail.downloadData!)
                                              : null,
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                Icons.download_rounded,
                                                size: 16,
                                                color: hasDownloads
                                                    ? AppColors.textSecondary
                                                    : AppColors.textDim,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                'Download',
                                                style: AppType.body.copyWith(
                                                    color: hasDownloads
                                                        ? AppColors
                                                            .textSecondary
                                                        : AppColors.textDim),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),

                                  const SizedBox(height: 8),

                                  // Row 2: ‹ Prev | Solid white Next ›
                                  Row(
                                    children: [
                                      Expanded(
                                        child: _ActionTileButton(
                                          onTap: detail.prevEpisodeId
                                                      ?.isNotEmpty ==
                                                  true
                                              ? () => _navigateEpisode(
                                                    detail.prevEpisodeId!,
                                                    detail.poster.isNotEmpty
                                                        ? detail.poster
                                                        : (_fallbackPoster ??
                                                            ''),
                                                  )
                                              : null,
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                Icons.chevron_left_rounded,
                                                size: 18,
                                                color: detail.prevEpisodeId
                                                            ?.isNotEmpty ==
                                                        true
                                                    ? AppColors.textPrimary
                                                    : AppColors.textDim,
                                              ),
                                              const SizedBox(width: 3),
                                              Text(
                                                'Prev',
                                                style: AppType.bodyLgStrong.copyWith(
                                                    color: detail.prevEpisodeId
                                                                ?.isNotEmpty ==
                                                            true
                                                        ? AppColors.textPrimary
                                                        : AppColors.textDim),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: _ActionTileButton(
                                          solidWhite: detail
                                                  .nextEpisodeId?.isNotEmpty ==
                                              true,
                                          onTap: detail.nextEpisodeId
                                                      ?.isNotEmpty ==
                                                  true
                                              ? () => _navigateEpisode(
                                                    detail.nextEpisodeId!,
                                                    detail.poster.isNotEmpty
                                                        ? detail.poster
                                                        : (_fallbackPoster ??
                                                            ''),
                                                  )
                                              : null,
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Text(
                                                'Next',
                                                style: AppType.bodyLgStrong.copyWith(
                                                    color: detail.nextEpisodeId
                                                                ?.isNotEmpty ==
                                                            true
                                                        ? AppColors.bgDeep
                                                        : AppColors.textDim),
                                              ),
                                              const SizedBox(width: 3),
                                              Icon(
                                                Icons.chevron_right_rounded,
                                                size: 18,
                                                color: detail.nextEpisodeId
                                                            ?.isNotEmpty ==
                                                        true
                                                    ? AppColors.bgDeep
                                                    : AppColors.textDim,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),

                                  if (hasRealSynopsis) ...[
                                    const SizedBox(height: 18),
                                    GestureDetector(
                                      onTap: () => setState(
                                        () => _synopsisExpanded =
                                            !_synopsisExpanded,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.all(13),
                                        decoration: BoxDecoration(
                                          color: AppColors.surface,
                                          borderRadius: BorderRadius.circular(
                                              AppRadius.card),
                                          border: Border.all(
                                              color: AppColors.borderSubtle),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              detail.synopsis,
                                              maxLines:
                                                  _synopsisExpanded ? null : 3,
                                              overflow: _synopsisExpanded
                                                  ? TextOverflow.visible
                                                  : TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: AppColors.textMuted,
                                                fontSize: AppType.bodySize,
                                                height: 1.52,
                                              ),
                                            ),
                                            if (detail.synopsis.length >
                                                150) ...[
                                              const SizedBox(height: 5),
                                              Text(
                                                _synopsisExpanded
                                                    ? 'Ringkas'
                                                    : 'Selengkapnya',
                                                style: AppType.caption.copyWith(
                                                    color:
                                                        AppColors.textPrimary),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],

                                  if (related.isNotEmpty) ...[
                                    const SizedBox(height: 22),
                                    Row(
                                      children: [
                                        Text(
                                          'Episode Lainnya (${related.length})',
                                          style: AppType.title.copyWith(
                                              color: AppColors.textPrimary,
                                              fontFeatures: kTabularFigures),
                                        ),
                                        const Spacer(),
                                        GestureDetector(
                                          onTap: () {
                                            AppHaptics.selection();
                                            setState(() {
                                              _relatedNewestFirst =
                                                  !_relatedNewestFirst;
                                              _relatedVisibleCount =
                                                  _relatedInitialCount;
                                            });
                                          },
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 5,
                                            ),
                                            decoration: BoxDecoration(
                                              color: AppColors.surface,
                                              borderRadius:
                                                  BorderRadius.circular(
                                                      AppRadius.card),
                                              border: Border.all(
                                                  color:
                                                      AppColors.borderSubtle),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  _relatedNewestFirst
                                                      ? Icons.south_rounded
                                                      : Icons.north_rounded,
                                                  size: 13,
                                                  color: AppColors.textMuted,
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  _relatedNewestFirst
                                                      ? 'Terbaru'
                                                      : 'Terlama',
                                                  style: AppType.caption
                                                      .copyWith(
                                                          color: AppColors
                                                              .textSecondary),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    for (final ep in related.take(
                                      _relatedVisibleCount,
                                    )) ...[
                                      _RelatedEpisodeTile(
                                        episode: ep,
                                        seriesTitle: detail.seriesTitle,
                                        isPlaying: ep.episodeId == _episodeId,
                                        accentColor: widget.source.accentColor,
                                        progress: entryProgressMap[
                                            EntryProgress.keyOf(
                                          widget.source,
                                          ep.episodeId,
                                        )],
                                        fallbackPoster: detail.poster.isNotEmpty
                                            ? detail.poster
                                            : (_fallbackPoster ?? ''),
                                        onTap: ep.episodeId == _episodeId
                                            ? null
                                            : () => _navigateEpisode(
                                                  ep.episodeId,
                                                  ep.poster.isNotEmpty
                                                      ? ep.poster
                                                      : (detail
                                                              .poster.isNotEmpty
                                                          ? detail.poster
                                                          : (_fallbackPoster ??
                                                              '')),
                                                ),
                                      ),
                                      const SizedBox(height: 8),
                                    ],
                                    if (related.length > _relatedVisibleCount)
                                      GestureDetector(
                                        onTap: () {
                                          AppHaptics.selection();
                                          setState(
                                            () => _relatedVisibleCount +=
                                                _relatedLoadStep,
                                          );
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 12,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppColors.surface,
                                            borderRadius: BorderRadius.circular(
                                                AppRadius.card),
                                            border: Border.all(
                                              color: AppColors.borderSubtle,
                                            ),
                                          ),
                                          child: Center(
                                            child: Text(
                                              'Tampilkan lebih banyak (${related.length - _relatedVisibleCount} lagi)',
                                              style: AppType.bodyStrong
                                                  .copyWith(
                                                      color: AppColors
                                                          .textPrimary),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ],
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

/// Player hybrid: ExoPlayer/Chewie untuk stream langsung (.mp4/.m3u8) dan InAppWebView
/// dengan JS Video Bridge (`forMainFrameOnly: false`), auto-seek detik, ad-blocker, dan auto-failover.
class _HybridVideoPlayer extends StatefulWidget {
  const _HybridVideoPlayer({
    super.key,
    required this.url,
    required this.resumeSeconds,
    required this.onProgressReported,
    required this.onPlaybackEnded,
    required this.onPlaybackFailed,
    required this.onFullscreenChanged,
    this.adBlockEnabled = true,
    this.onSwitchBackup,
  });

  final String url;
  final int resumeSeconds;
  final void Function(int positionSeconds, int durationSeconds, bool resumed)
      onProgressReported;
  final VoidCallback onPlaybackEnded;
  final ValueChanged<FailoverFailureKind> onPlaybackFailed;
  final ValueChanged<bool> onFullscreenChanged;
  final bool adBlockEnabled;
  final VoidCallback? onSwitchBackup;

  @override
  State<_HybridVideoPlayer> createState() => _HybridVideoPlayerState();
}

class _HybridVideoPlayerState extends State<_HybridVideoPlayer> {
  static final RegExp _directVideoPattern =
      RegExp(r'\.(mp4|m3u8|webm|mkv)(\?.*)?$', caseSensitive: false);

  static const List<String> _blockedAdHostFragments = [
    'doubleclick.net',
    'googlesyndication',
    'popads.net',
    'popcash.net',
    'exoclick.com',
    'propellerads',
    'adsterra',
    'juicyads',
    'trafficjunky',
    'onclickalgo',
    'acscdn.com',
    'highperformanceformat',
    'topcreativeformat',
    'bet365',
    '1xbet',
    'shopee.co',
    'lazada.co',
    'tokopedia.com',
    'play.google.com',
  ];

  bool _useNativePlayer = false;
  bool _useDirectHtmlWrapper = false;
  VideoPlayerController? _videoController;
  ChewieController? _chewieController;
  bool _nativeLoading = false;
  int _lastNativeReportedSec = -1;
  bool _endedDispatched = false;

  /// Nonce bridge per sesi player; payload WebView tanpa nonce ini ditolak.
  final String _bridgeNonce = _generateBridgeNonce();

  static String _generateBridgeNonce() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  bool _isValidBridgePayload(Object? arg) =>
      arg is Map && arg['__bnNonce'] == _bridgeNonce;

  InAppWebViewController? _webController;
  int _webProgress = 0;
  bool _webError = false;
  bool _failoverDispatched = false;
  Timer? _loadTimeoutTimer;

  /// Bukti video bisa diputar (sinyal bridge readyState/currentTime atau
  /// posisi bergerak). Watchdog muat berbasis bukti ini, bukan progres
  /// halaman: halaman termuat tanpa video playable tetap gagal di batas
  /// akhir, tidak menggantung.
  bool _hasPlayableEvidence = false;
  DateTime? _watchdogStartedAt;

  @override
  void initState() {
    super.initState();
    if (!UrlGuard.isSafeStreamUrl(widget.url)) {
      // URL stream dari host privat/localhost atau skema asing tidak dimuat;
      // langsung failover ke server cadangan.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _notifyFailed(FailoverFailureKind.unsafeUrl),
      );
      return;
    }
    if (_isDirectStream(widget.url)) {
      if (isWindowsPlatform) {
        _useDirectHtmlWrapper = true;
        _startLoadTimeout();
      } else {
        _useNativePlayer = true;
        _initNativePlayer();
      }
    } else {
      _startLoadTimeout();
    }
  }

  String _buildDirectVideoHtml(String streamUrl) {
    final encodedUrl = jsonEncode(streamUrl);
    final isHls =
        RegExp(r'\.m3u8(\?.*)?$', caseSensitive: false).hasMatch(streamUrl);
    return '''
<!doctype html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>
  html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }
  video { width: 100%; height: 100%; background: #000; object-fit: contain; outline: none; }
</style>
</head>
<body>
<video id="bellonime-video" controls autoplay playsinline></video>
<script>
(function() {
  var src = $encodedUrl;
  var video = document.getElementById('bellonime-video');
  var errored = false;
  video.addEventListener('error', function() {
    if (errored) return;
    errored = true;
    try {
      if (window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
        window.flutter_inappwebview.callHandler('bellonimeVideoDead', { __bnNonce: '$_bridgeNonce', reason: 'direct_media_error' });
      }
    } catch (_) {}
  });
  function fallbackSrc() { video.src = src; video.play().catch(function(){}); }
  if (${isHls ? 'true' : 'false'}) {
    if (video.canPlayType('application/vnd.apple.mpegurl')) {
      fallbackSrc();
    } else {
      var s = document.createElement('script');
      s.src = 'https://cdn.jsdelivr.net/npm/hls.js@1.7.5/dist/hls.min.js';
      s.integrity = 'sha384-OYXwUsBNRex9vwWB4Qxhv5BJQXmysScivKT6Q/AC3xiCOcczxtUcVMrTZ4DbM7M2';
      s.crossOrigin = 'anonymous';
      s.onload = function() {
        if (window.Hls && Hls.isSupported()) {
          var hls = new Hls({ enableWorker: true });
          hls.loadSource(src);
          hls.attachMedia(video);
          hls.on(Hls.Events.MANIFEST_PARSED, function() { video.play().catch(function(){}); });
        } else {
          fallbackSrc();
        }
      };
      s.onerror = fallbackSrc;
      document.head.appendChild(s);
    }
  } else {
    fallbackSrc();
  }
})();
</script>
</body>
</html>
''';
  }

  @override
  void dispose() {
    _loadTimeoutTimer?.cancel();
    _videoController?.removeListener(_onNativeTick);
    _chewieController?.dispose();
    _videoController?.dispose();
    _chewieController = null;
    _videoController = null;
    super.dispose();
  }

  void _startLoadTimeout() {
    _loadTimeoutTimer?.cancel();
    _hasPlayableEvidence = false;
    _watchdogStartedAt = DateTime.now();
    _scheduleWatchdogCheck(watchdogInitialDeadline);
  }

  void _scheduleWatchdogCheck(Duration delay) {
    _loadTimeoutTimer?.cancel();
    _loadTimeoutTimer = Timer(delay, () {
      if (!mounted || _useNativePlayer) return;
      final startedAt = _watchdogStartedAt;
      final elapsed = startedAt == null
          ? watchdogFinalDeadline
          : DateTime.now().difference(startedAt);
      switch (watchdogDecision(
        elapsed: elapsed,
        pageProgress: _webProgress,
        hasPlayableEvidence: _hasPlayableEvidence,
      )) {
        case WatchdogDecision.playable:
          return;
        case WatchdogDecision.fail:
          _notifyFailed(FailoverFailureKind.timeoutNoPlayable);
        case WatchdogDecision.wait:
          final remaining = watchdogFinalDeadline - elapsed;
          _scheduleWatchdogCheck(
            remaining > Duration.zero
                ? remaining
                : const Duration(milliseconds: 1),
          );
      }
    });
  }

  void _markPlayableEvidence() {
    _hasPlayableEvidence = true;
    _loadTimeoutTimer?.cancel();
  }

  void _notifyFailed(FailoverFailureKind kind) {
    if (!mounted || _failoverDispatched) return;
    _failoverDispatched = true;
    _loadTimeoutTimer?.cancel();
    widget.onPlaybackFailed(kind);
  }

  bool _isDirectStream(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null) return false;
    return _directVideoPattern.hasMatch(uri.path) ||
        _directVideoPattern.hasMatch(raw);
  }

  bool _nativeErrorHandled = false;
  int? _nativeBaselineSec;
  bool _nativePlaybackStarted = false;

  void _onNativeTick() {
    final ctrl = _videoController;
    if (ctrl == null) return;
    if (ctrl.value.hasError) {
      // Error ExoPlayer di tengah jalan: lepas controller lalu failover,
      // jangan biarkan player menggantung dengan controller bocor.
      if (_nativeErrorHandled) return;
      _nativeErrorHandled = true;
      ctrl.removeListener(_onNativeTick);
      final chewie = _chewieController;
      _chewieController = null;
      _videoController = null;
      chewie?.dispose();
      ctrl.dispose();
      if (!mounted) return;
      if (_nativePlaybackStarted) {
        // Sudah nonton: jangan ganti server atau renderer sendiri.
        // Tampilkan keadaan error dan biarkan pengguna memutuskan
        // lewat dialog dari parent.
        setState(() {
          _useNativePlayer = false;
          _nativeLoading = false;
          _webError = true;
        });
        _notifyFailed(FailoverFailureKind.mediaError);
        return;
      }
      setState(() {
        _useNativePlayer = false;
        _nativeLoading = false;
      });
      _startLoadTimeout();
      return;
    }
    if (!ctrl.value.isInitialized) return;
    final posSec = ctrl.value.position.inSeconds;
    final durSec = ctrl.value.duration.inSeconds;
    if (posSec <= 0) return;
    _nativeBaselineSec ??= posSec;
    if (posSec >= _nativeBaselineSec! + 3) _nativePlaybackStarted = true;
    final shouldEmit =
        !ctrl.value.isPlaying || (posSec - _lastNativeReportedSec).abs() >= 3;
    if (shouldEmit && posSec != _lastNativeReportedSec) {
      _lastNativeReportedSec = posSec;
      widget.onProgressReported(posSec, durSec, false);
    }
    if (!_endedDispatched &&
        durSec > 10 &&
        posSec >= durSec - 1 &&
        !ctrl.value.isPlaying) {
      _endedDispatched = true;
      widget.onPlaybackEnded();
    }
  }

  Future<void> _initNativePlayer() async {
    if (mounted) setState(() => _nativeLoading = true);
    VideoPlayerController? controller;
    try {
      final parsed = Uri.tryParse(widget.url);
      final host = parsed?.host.toLowerCase() ?? '';
      final isSokujaCdn = host.contains('sokuja') ||
          host.contains('opqrstuvwxyz') ||
          host.contains('jantan.net') ||
          host.contains('nontony');
      controller = VideoPlayerController.networkUrl(
        Uri.parse(widget.url),
        httpHeaders: {
          'User-Agent': AppConstants.userAgent,
          if (isSokujaCdn) 'Referer': '${AppConstants.defaultSokujaBaseUrl}/',
        },
      );
      // Tanpa timeout, initialize yang menggantung membuat player macet
      // selamanya tanpa failover. Timeout masuk catch di bawah dan
      // fallback ke WebView yang punya watchdog playable.
      await controller.initialize().timeout(const Duration(seconds: 15));
      if (!mounted) {
        await controller.dispose();
        return;
      }

      final durSec = controller.value.duration.inSeconds;
      if (widget.resumeSeconds >= 5 &&
          (durSec <= 0 || widget.resumeSeconds < durSec * 0.93)) {
        final seekTarget = (widget.resumeSeconds - 3)
            .clamp(0, durSec > 5 ? durSec - 5 : widget.resumeSeconds);
        await controller.seekTo(Duration(seconds: seekTarget));
        if (!mounted) {
          await controller.dispose();
          return;
        }
        _lastNativeReportedSec = seekTarget;
        widget.onProgressReported(seekTarget, durSec, true);
      }

      controller.addListener(_onNativeTick);

      final chewie = ChewieController(
        videoPlayerController: controller,
        autoPlay: true,
        allowFullScreen: true,
        allowMuting: true,
        aspectRatio: controller.value.aspectRatio > 0
            ? controller.value.aspectRatio
            : 16 / 9,
        deviceOrientationsOnEnterFullScreen: const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
        deviceOrientationsAfterFullScreen: const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ],
        materialProgressColors: ChewieProgressColors(
          playedColor: Colors.white,
          handleColor: Colors.white,
          bufferedColor: Colors.white.withValues(alpha: AppAlpha.medium),
          backgroundColor:
              Colors.white.withValues(alpha: AppAlpha.borderMedium),
        ),
      );
      if (!mounted) {
        chewie.dispose();
        await controller.dispose();
        return;
      }
      setState(() {
        _videoController = controller;
        _chewieController = chewie;
        _nativeLoading = false;
      });
      // Kepemilikan controller berpindah ke state; jangan dispose di catch.
      controller = null;
    } catch (_) {
      // Fallback mulus ke InAppWebView jika codec/header ditolak ExoPlayer.
      // Controller yang gagal initialize/seek wajib dilepas agar tidak bocor.
      final failed = controller;
      if (failed != null) {
        failed.removeListener(_onNativeTick);
        try {
          await failed.dispose();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _useNativePlayer = false;
        _nativeLoading = false;
      });
      _startLoadTimeout();
    }
  }

  bool _isBlockedUrl(String rawScheme, String rawHost) {
    final scheme = rawScheme.toLowerCase();
    if (scheme != 'http' &&
        scheme != 'https' &&
        scheme != 'about' &&
        scheme != 'blob') {
      return true;
    }
    final host = rawHost.toLowerCase();
    for (final frag in _blockedAdHostFragments) {
      if (host.contains(frag)) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (_useNativePlayer) {
      if (_nativeLoading || _chewieController == null) {
        return const Center(
          child: SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(
                strokeWidth: 2.2, color: Colors.white),
          ),
        );
      }
      return Chewie(controller: _chewieController!);
    }

    if (_webError) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded,
                  color: AppColors.textMuted, size: 28),
              const SizedBox(height: 8),
              Text(
                'Video gagal dimuat',
                style:
                    AppType.bodyLgStrong.copyWith(color: AppColors.textPrimary),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton(
                    onPressed: () {
                      setState(() {
                        _webError = false;
                        _webProgress = 0;
                        _failoverDispatched = false;
                      });
                      _startLoadTimeout();
                      _webController?.reload();
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(color: AppColors.borderMedium),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 6),
                    ),
                    child: const Text('Muat ulang',
                        style: TextStyle(fontSize: AppType.bodySize)),
                  ),
                  if (widget.onSwitchBackup != null)
                    FilledButton(
                      onPressed: widget.onSwitchBackup,
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: AppColors.bgDeep,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 6),
                      ),
                      child: const Text(
                        'Server lain',
                        style: AppType.bodyStrong,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final parsed = Uri.tryParse(widget.url);
    final hostLower = parsed?.host.toLowerCase() ?? '';
    final isWibufile = hostLower.contains('wibufile.com');
    final isSokujaCdn = hostLower.contains('sokuja') ||
        hostLower.contains('opqrstuvwxyz') ||
        hostLower.contains('jantan.net') ||
        hostLower.contains('nontony');
    final referer = isWibufile
        ? '${AppConstants.defaultSamehadakuBaseUrl}/'
        : isSokujaCdn
            ? '${AppConstants.defaultSokujaBaseUrl}/'
            : (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty
                ? '${parsed.scheme}://${parsed.host}/'
                : null);

    return Stack(
      fit: StackFit.expand,
      children: [
        InAppWebView(
          webViewEnvironment: windowsWebViewEnvironment,
          initialUrlRequest: _useDirectHtmlWrapper
              ? null
              : URLRequest(
                  url: WebUri(widget.url),
                  headers: referer != null ? {'Referer': referer} : null,
                ),
          initialData: _useDirectHtmlWrapper
              ? InAppWebViewInitialData(
                  data: _buildDirectVideoHtml(widget.url),
                  baseUrl: WebUri(referer ?? widget.url),
                )
              : null,
          initialUserScripts: UnmodifiableListView<UserScript>([
            UserScript(
              source: buildVideoBridgeScript(
                resumeSeconds: widget.resumeSeconds,
                nonce: _bridgeNonce,
              ),
              injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
              forMainFrameOnly: false,
            ),
          ]),
          initialSettings: InAppWebViewSettings(
            javaScriptEnabled: true,
            domStorageEnabled: true,
            mediaPlaybackRequiresUserGesture: false,
            allowsInlineMediaPlayback: true,
            supportMultipleWindows: false,
            javaScriptCanOpenWindowsAutomatically: false,
            useShouldOverrideUrlLoading: true,
            builtInZoomControls: false,
            displayZoomControls: false,
            transparentBackground: true,
            mixedContentMode: MixedContentMode.MIXED_CONTENT_COMPATIBILITY_MODE,
            userAgent: AppConstants.userAgent,
            isInspectable: kDebugMode,
          ),
          onWebViewCreated: (controller) {
            _webController = controller;
            controller.addJavaScriptHandler(
              handlerName: 'bellonimeVideoProgress',
              callback: (args) {
                if (args.isEmpty || !_isValidBridgePayload(args.first)) {
                  return null;
                }
                final data = args.first as Map;
                final pos = data['position'] is num
                    ? (data['position'] as num).toInt()
                    : int.tryParse('${data['position']}') ?? 0;
                final dur = data['duration'] is num
                    ? (data['duration'] as num).toInt()
                    : int.tryParse('${data['duration']}') ?? 0;
                final resumed = data['resumed'] == true;
                final ended = data['ended'] == true;
                // Posisi bergerak adalah bukti playable juga.
                if (pos >= 1) _markPlayableEvidence();
                if (mounted) {
                  widget.onProgressReported(pos, dur, resumed);
                  if (ended && !_endedDispatched) {
                    _endedDispatched = true;
                    widget.onPlaybackEnded();
                  }
                }
                return null;
              },
            );
            controller.addJavaScriptHandler(
              handlerName: 'bellonimeVideoDead',
              callback: (args) {
                if (args.isNotEmpty &&
                    _isValidBridgePayload(args.first) &&
                    mounted) {
                  _notifyFailed(FailoverFailureKind.deadPage);
                }
                return null;
              },
            );
            controller.addJavaScriptHandler(
              handlerName: 'bellonimeVideoPlayable',
              callback: (args) {
                if (args.isNotEmpty &&
                    _isValidBridgePayload(args.first) &&
                    mounted) {
                  _markPlayableEvidence();
                }
                return null;
              },
            );
          },
          onCreateWindow: (_, __) async => false,
          shouldOverrideUrlLoading: (controller, action) async {
            final uri = action.request.url;
            if (uri == null) return NavigationActionPolicy.ALLOW;
            // Navigasi ke host privat/localhost selalu dibatalkan, terlepas
            // dari pengaturan ad-block.
            if ((uri.scheme == 'http' || uri.scheme == 'https') &&
                UrlGuard.isPrivateOrLocalHost(uri.host)) {
              return NavigationActionPolicy.CANCEL;
            }
            if (!widget.adBlockEnabled) return NavigationActionPolicy.ALLOW;
            if (_isBlockedUrl(uri.scheme, uri.host)) {
              return NavigationActionPolicy.CANCEL;
            }
            return NavigationActionPolicy.ALLOW;
          },
          onProgressChanged: (_, progress) {
            // Progres halaman bukan bukti playable: watchdog tidak
            // dibatalkan di sini, hanya jadi bahan keputusan perpanjangan.
            if (mounted) setState(() => _webProgress = progress);
          },
          onReceivedError: (_, request, __) {
            if (request.isForMainFrame == true && mounted) {
              _notifyFailed(FailoverFailureKind.network);
            }
          },
          onReceivedHttpError: (_, request, errorResponse) {
            final status = errorResponse.statusCode ?? 0;
            if (request.isForMainFrame == true && status >= 400 && mounted) {
              // Hanya 5xx yang menandai host down; 4xx adalah kegagalan
              // file/URL ini, bukan host-nya.
              _notifyFailed(
                status >= 500
                    ? FailoverFailureKind.http5xx
                    : FailoverFailureKind.mediaError,
              );
            }
          },
          onEnterFullscreen: (_) async {
            widget.onFullscreenChanged(true);
            if (isDesktopPlatform) {
              await setDesktopFullscreen(true);
            } else if (isMobilePlatform) {
              await SystemChrome.setPreferredOrientations([
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ]);
              await SystemChrome.setEnabledSystemUIMode(
                  SystemUiMode.immersiveSticky);
            }
          },
          onExitFullscreen: (_) async {
            widget.onFullscreenChanged(false);
            if (isDesktopPlatform) {
              await setDesktopFullscreen(false);
            } else if (isMobilePlatform) {
              await SystemChrome.setPreferredOrientations([
                DeviceOrientation.portraitUp,
                DeviceOrientation.portraitDown,
              ]);
              await SystemChrome.setEnabledSystemUIMode(
                  SystemUiMode.edgeToEdge);
              SystemChrome.setSystemUIOverlayStyle(AppTheme.defaultSystemUi);
            }
          },
        ),
        if (_webProgress < 100)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(
              value: _webProgress > 0 ? _webProgress / 100.0 : null,
              minHeight: 2.2,
              backgroundColor: Colors.transparent,
              color: Colors.white,
            ),
          ),
      ],
    );
  }
}

class _ActionTileButton extends StatelessWidget {
  const _ActionTileButton({
    required this.child,
    this.onTap,
    this.solidWhite = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool solidWhite;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final bg = solidWhite && enabled
        ? Colors.white
        : (enabled
            ? AppColors.surface
            : AppColors.surface.withValues(alpha: AppAlpha.strong));
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(
              color:
                  solidWhite && enabled ? Colors.white : AppColors.borderSubtle,
            ),
          ),
          alignment: Alignment.center,
          child: child,
        ),
      ),
    );
  }
}

class _RelatedEpisodeTile extends StatelessWidget {
  const _RelatedEpisodeTile({
    required this.episode,
    required this.seriesTitle,
    required this.isPlaying,
    required this.accentColor,
    required this.fallbackPoster,
    this.progress,
    this.onTap,
  });

  final RelatedEpisode episode;
  final String seriesTitle;
  final bool isPlaying;
  final Color accentColor;
  final String fallbackPoster;
  final EntryProgress? progress;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final shortLabel = compactEpisodeTitle(episode.title);
    final hasProg = progress != null && progress!.position > 0;
    final isDone = progress?.isAnimeCompleted ?? false;
    final progColor = isDone ? AppColors.emerald : accentColor;
    final String? progText = !hasProg
        ? null
        : isDone
            ? 'Selesai'
            : (progress!.total > 0
                ? '${formatDurationTimestamp(progress!.position)} / ${formatDurationTimestamp(progress!.total)}'
                : formatDurationTimestamp(progress!.position));
    final showSubtitle = !isPlaying &&
        progText == null &&
        seriesTitle.trim().isNotEmpty &&
        seriesTitle.trim().toLowerCase() != shortLabel.toLowerCase();

    return Material(
      color: isPlaying ? AppColors.surfaceActive : AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(
              color:
                  isPlaying ? AppColors.borderStrong : AppColors.borderSubtle,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    PosterImage(
                      url: episode.poster.isNotEmpty
                          ? episode.poster
                          : fallbackPoster,
                      fallbackUrl: fallbackPoster,
                      width: 68,
                      height: 46,
                      memCacheWidth: 200,
                      borderRadius: BorderRadius.circular(AppRadius.chip),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            shortLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppType.bodyLgStrong.copyWith(
                                color: isPlaying
                                    ? Colors.white
                                    : AppColors.textPrimary,
                                letterSpacing: -0.1,
                                fontFeatures: kTabularFigures),
                          ),
                          if (isPlaying) ...[
                            const SizedBox(height: 2.5),
                            Text(
                              progText != null
                                  ? 'Sedang diputar · $progText'
                                  : 'Sedang diputar',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.caption.copyWith(
                                  color: AppColors.textDim,
                                  fontFeatures: kTabularFigures),
                            ),
                          ] else if (progText != null) ...[
                            const SizedBox(height: 3),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: progColor.withValues(
                                    alpha: AppAlpha.borderMedium),
                                borderRadius:
                                    BorderRadius.circular(AppRadius.chip),
                              ),
                              child: Text(
                                progText,
                                style: AppType.micro.copyWith(
                                    color: progColor,
                                    fontFeatures: kTabularFigures),
                              ),
                            ),
                          ] else if (showSubtitle) ...[
                            const SizedBox(height: 2.5),
                            Text(
                              seriesTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.textGhost,
                                fontSize: AppType.captionSize,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Icon(
                      isPlaying
                          ? Icons.equalizer_rounded
                          : (isDone
                              ? Icons.check_circle_rounded
                              : Icons.play_arrow_rounded),
                      size: isDone && !isPlaying ? 16.5 : 18,
                      color: isPlaying
                          ? Colors.white
                          : (isDone ? AppColors.emerald : AppColors.textDim),
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),
              if (hasProg)
                SizedBox(
                  height: 2.2,
                  width: double.infinity,
                  child: LinearProgressIndicator(
                    value: isDone ? 1.0 : progress!.fraction,
                    backgroundColor:
                        Colors.white.withValues(alpha: AppAlpha.faint),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      progColor.withValues(alpha: AppAlpha.scrim),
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

/// Sheet super ringkas: user cukup pilih kualitas (`Auto`, `1080p`, `720p`, `480p`, `360p`),
/// pemilihan host & failover ditangani otomatis di belakang layar.
class _QualityBottomSheet extends StatelessWidget {
  const _QualityBottomSheet({
    required this.options,
    required this.activeQualityId,
    required this.canSwitchBackup,
    required this.onSelectQuality,
    required this.onSwitchBackup,
  });

  final List<QualityOption> options;
  final String activeQualityId;
  final bool canSwitchBackup;
  final ValueChanged<QualityOption> onSelectQuality;
  final VoidCallback onSwitchBackup;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, bottomInset + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Kualitas Video',
            style: AppType.titleLg
                .copyWith(color: AppColors.textPrimary, letterSpacing: -0.3),
          ),
          const SizedBox(height: 4),
          const Text(
            'Server dipilih otomatis untuk pemutaran paling lancar.',
            style: TextStyle(
                color: AppColors.textMuted, fontSize: AppType.bodySize),
          ),
          const SizedBox(height: 14),
          for (final opt in options) ...[
            _QualityTile(
              label: opt.label,
              active: opt.id == activeQualityId,
              onTap: () => onSelectQuality(opt),
            ),
            if (opt != options.last) const SizedBox(height: 7),
          ],
          if (canSwitchBackup) ...[
            const SizedBox(height: 14),
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onSwitchBackup,
                borderRadius: BorderRadius.circular(AppRadius.card),
                child: Container(
                  height: 42,
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.swap_horiz_rounded,
                        size: 17,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        'Lag atau macet? Ganti server lain',
                        style: AppType.body
                            .copyWith(color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _QualityTile extends StatelessWidget {
  const _QualityTile({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? Colors.white : AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(
              color: active ? Colors.white : AppColors.borderSubtle,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: active ? AppColors.bgDeep : AppColors.textSecondary,
                    fontSize: AppType.bodyLgSize,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    fontFeatures: kTabularFigures,
                  ),
                ),
              ),
              if (active)
                const Icon(Icons.check_rounded,
                    size: 17, color: AppColors.bgDeep),
            ],
          ),
        ),
      ),
    );
  }
}

class _DownloadBottomSheet extends StatefulWidget {
  const _DownloadBottomSheet({
    required this.downloadData,
    required this.onOpenUrl,
  });

  final DownloadData downloadData;
  final ValueChanged<String> onOpenUrl;

  @override
  State<_DownloadBottomSheet> createState() => _DownloadBottomSheetState();
}

class _DownloadBottomSheetState extends State<_DownloadBottomSheet> {
  int _formatIndex = 0;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.68;
    final dl = widget.downloadData;
    final activeFormat = dl.formats.isNotEmpty
        ? dl.formats[_formatIndex.clamp(0, dl.formats.length - 1)]
        : null;
    final qualities = activeFormat?.qualities ?? dl.qualities;
    final activeCompactLabel = activeFormat != null
        ? compactDownloadFormatLabel(activeFormat.title)
        : '';

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, bottomInset + 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Download Episode',
              style: AppType.titleLg
                  .copyWith(color: AppColors.textPrimary, letterSpacing: -0.3),
            ),
            const SizedBox(height: 4),
            const Text(
              'Tautan dibuka di browser eksternal perangkatmu.',
              style: TextStyle(
                  color: AppColors.textMuted, fontSize: AppType.bodySize),
            ),
            const SizedBox(height: 14),
            if (dl.formats.length > 1) ...[
              SegmentedTabBar(
                activeId: '$_formatIndex',
                items: [
                  for (var i = 0; i < dl.formats.length; i++)
                    SegmentedTabItem(
                      id: '$i',
                      label: compactDownloadFormatLabel(dl.formats[i].title),
                    ),
                ],
                onChanged: (id) =>
                    setState(() => _formatIndex = int.tryParse(id) ?? 0),
              ),
              if (activeFormat != null &&
                  activeFormat.title.trim() != activeCompactLabel)
                Padding(
                  padding: const EdgeInsets.only(top: 8, left: 2),
                  child: Text(
                    activeFormat.title,
                    style: AppType.caption.copyWith(color: AppColors.textDim),
                  ),
                ),
              const SizedBox(height: 12),
            ],
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: qualities.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (_, idx) {
                  final q = qualities[idx];
                  return Container(
                    padding: const EdgeInsets.all(12),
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
                              normalizeQualityLabel(q.title),
                              style: AppType.bodyStrong.copyWith(
                                  color: AppColors.textPrimary,
                                  fontFeatures: kTabularFigures),
                            ),
                            if (q.size != null && q.size!.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Text(
                                q.size!,
                                style: const TextStyle(
                                  color: AppColors.textDim,
                                  fontSize: AppType.captionSize,
                                  fontFeatures: kTabularFigures,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 7,
                          runSpacing: 7,
                          children: [
                            for (final link in q.urls)
                              Material(
                                color: AppColors.surfaceElevated,
                                borderRadius:
                                    BorderRadius.circular(AppRadius.chip),
                                child: InkWell(
                                  onTap: () => widget.onOpenUrl(link.url),
                                  borderRadius:
                                      BorderRadius.circular(AppRadius.chip),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6.5,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius:
                                          BorderRadius.circular(AppRadius.chip),
                                      border: Border.all(
                                          color: AppColors.borderSubtle),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          link.title.isNotEmpty
                                              ? link.title
                                              : 'Download',
                                          style: AppType.caption.copyWith(
                                              color: AppColors.textSecondary),
                                        ),
                                        const SizedBox(width: 4),
                                        const Icon(
                                          Icons.open_in_new_rounded,
                                          size: 11.5,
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
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
