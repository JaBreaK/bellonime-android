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
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_haptics.dart';
import '../../../core/utils/formatters.dart';
import '../../../data/models/anime_models.dart';
import '../../../data/models/library_models.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/poster_image.dart';
import '../../widgets/pulse_skeleton.dart';
import '../../widgets/segmented_tab_bar.dart';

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

class _AnimeWatchScreenState extends ConsumerState<AnimeWatchScreen> {
  EpisodeDetail? _detail;
  bool _loading = true;
  bool _hasError = false;

  String _activeStreamUrl = '';
  String _selectedServerId = '';
  String _selectedServerLabel = 'Auto';
  bool _resolvingServer = false;
  String? _serverError;

  bool _synopsisExpanded = false;
  bool _relatedNewestFirst = true;
  bool _isEmbedFullscreen = false;
  bool _isManualFullscreen = false;

  bool get _isAnyFullscreen => _isEmbedFullscreen || _isManualFullscreen;

  @override
  void initState() {
    super.initState();
    if (ref.read(appSettingsProvider).wakelockEnabled) {
      _enableWakelock();
    }
    _loadEpisode();
  }

  Future<void> _toggleManualFullscreen() async {
    AppHaptics.selection();
    final next = !_isManualFullscreen;
    setState(() => _isManualFullscreen = next);
    if (next) {
      try {
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      } catch (_) {}
    } else {
      await _restorePortraitUi();
    }
  }

  @override
  void dispose() {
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
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setSystemUIOverlayStyle(AppTheme.defaultSystemUi);
    } catch (_) {}
  }

  Future<void> _loadEpisode() async {
    setState(() {
      _loading = true;
      _hasError = false;
      _serverError = null;
      _activeStreamUrl = '';
      _selectedServerId = '';
      _selectedServerLabel = 'Auto';
    });

    final detail = await ref
        .read(animeRepositoryProvider)
        .fetchEpisode(widget.source, widget.episodeId);
    if (!mounted) return;

    if (detail == null) {
      setState(() {
        _loading = false;
        _hasError = true;
      });
      return;
    }

    final initialUrl = detail.defaultStreamingUrl;
    var initialId = initialUrl.isNotEmpty ? 'direct:$initialUrl' : '';
    var initialLabel = 'Auto';

    if (initialUrl.isEmpty && detail.qualities.isNotEmpty) {
      final firstQ = detail.qualities.first;
      if (firstQ.serverList.isNotEmpty) {
        final firstS = firstQ.serverList.first;
        initialId = firstS.serverId;
        final normQ = normalizeQualityLabel(firstQ.title);
        final cleanS = cleanServerTitle(firstS.title, firstQ.title);
        initialLabel = '$normQ · $cleanS';
      }
    }

    setState(() {
      _detail = detail;
      _loading = false;
      _activeStreamUrl = initialUrl;
      _selectedServerId = initialId;
      _selectedServerLabel = initialLabel;
    });

    // Catat riwayat tontonan (otomatis dedup 1 entri per seri)
    final epNum = parseEpisodeNumber(detail.title);
    final compactEp = epNum != null
        ? 'Episode ${epNum == epNum.truncateToDouble() ? epNum.toInt() : epNum}'
        : detail.title;
    final poster = detail.poster.isNotEmpty
        ? detail.poster
        : (widget.fallbackPoster ?? '');
    ref.read(historyProvider.notifier).upsert(
          HistoryItem(
            entryId: widget.episodeId,
            entryTitle: compactEp,
            seriesId: detail.animeId,
            seriesTitle: detail.seriesTitle,
            poster: poster,
            source: widget.source,
            watchedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );

    // Jika tidak ada defaultStreamingUrl, resolve server pertama otomatis
    if (initialUrl.isEmpty && initialId.isNotEmpty) {
      await _selectServer(
        serverId: initialId,
        label: initialLabel,
      );
    }
  }

  Future<void> _selectServer({
    required String serverId,
    required String label,
  }) async {
    setState(() {
      _selectedServerId = serverId;
      _selectedServerLabel = label;
      _resolvingServer = true;
      _serverError = null;
    });

    final url = await ref
        .read(animeRepositoryProvider)
        .fetchServerUrl(widget.source, serverId);
    if (!mounted) return;

    if (url == null || url.isEmpty) {
      setState(() {
        _resolvingServer = false;
        _serverError = 'Server tidak merespons. Coba pilih server lain.';
      });
      return;
    }

    setState(() {
      _activeStreamUrl = url;
      _resolvingServer = false;
      _serverError = null;
    });
  }

  void _openServerSheet(EpisodeDetail detail) {
    AppHaptics.selection();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _ServerBottomSheet(
        defaultStreamingUrl: detail.defaultStreamingUrl,
        qualities: detail.qualities,
        selectedServerId: _selectedServerId,
        onSelect: (serverId, label) {
          Navigator.of(ctx).pop();
          _selectServer(serverId: serverId, label: label);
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

  void _navigateEpisode(String episodeId, String poster) {
    AppHaptics.light();
    context.pushReplacement(
      AppRoutes.animeWatch(widget.source, episodeId, poster: poster),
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
    final settings = ref.watch(appSettingsProvider);
    final screenSize = MediaQuery.sizeOf(context);
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final isFs = _isAnyFullscreen;
    final hasDownloads = detail?.downloadData?.isNotEmpty ?? false;
    final hasServers = detail != null &&
        (detail.defaultStreamingUrl.isNotEmpty || detail.qualities.isNotEmpty);
    final hasRealSynopsis = detail != null &&
        detail.synopsis.trim().isNotEmpty &&
        detail.synopsis.trim() != '-';
    final related = detail != null ? _sortedRelated(detail) : const <RelatedEpisode>[];

    return PopScope(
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
            // Safe top spacing hitam pekat agar sticky 16:9 player rapi di bawah status bar
            if (!isFs)
              Container(
                height: topInset,
                color: Colors.black,
              ),

            // Sticky 16:9 Hybrid Video Player (SizedBox tetap di posisi tree agar toggle fullscreen tidak reload video)
            SizedBox(
              width: screenSize.width,
              height: isFs ? screenSize.height : (screenSize.width * 9 / 16),
              child: Container(
                color: Colors.black,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_loading)
                      const Center(
                        child: SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Colors.white,
                          ),
                        ),
                      )
                    else if (_resolvingServer)
                      const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 26,
                              height: 26,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: Colors.white,
                              ),
                            ),
                            SizedBox(height: 10),
                            Text(
                              'Memuat server...',
                              style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                            ),
                          ],
                        ),
                      )
                    else if (_serverError != null || _activeStreamUrl.isEmpty)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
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
                                _serverError ?? 'Video tidak tersedia pada server default.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: AppColors.textMuted,
                                  fontSize: 12.5,
                                ),
                              ),
                              if (detail != null && hasServers) ...[
                                const SizedBox(height: 12),
                                FilledButton(
                                  onPressed: () => _openServerSheet(detail),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: AppColors.bgDeep,
                                    shape: const StadiumBorder(),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 8,
                                    ),
                                  ),
                                  child: const Text(
                                    'Pilih Server Lain',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                    else
                      _HybridVideoPlayer(
                        key: ValueKey(_activeStreamUrl),
                        url: _activeStreamUrl,
                        adBlockEnabled: settings.adBlockEnabled,
                        onFullscreenChanged: (isEmbedFs) {
                          if (mounted) {
                            setState(() {
                              _isEmbedFullscreen = isEmbedFs;
                              if (!isEmbedFs) _isManualFullscreen = false;
                            });
                          }
                        },
                        onSwitchServer: detail != null && hasServers
                            ? () => _openServerSheet(detail)
                            : null,
                      ),

                    // Subtle top-left back button saat tidak fullscreen
                    if (!isFs)
                      Positioned(
                        top: 8,
                        left: 8,
                        child: Material(
                          color: Colors.black.withValues(alpha: 0.52),
                          shape: const CircleBorder(),
                          child: InkWell(
                            onTap: () => context.pop(),
                            customBorder: const CircleBorder(),
                            child: const SizedBox(
                              width: 34,
                              height: 34,
                              child: Icon(
                                Icons.arrow_back_rounded,
                                color: Colors.white,
                                size: 19,
                              ),
                            ),
                          ),
                        ),
                      ),

                    // Tombol manual landscape fullscreen untuk embed yang menyembunyikan kontrol native
                    if (!_loading &&
                        !_resolvingServer &&
                        _activeStreamUrl.isNotEmpty &&
                        !_isEmbedFullscreen)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Material(
                          color: Colors.black.withValues(alpha: 0.48),
                          shape: const CircleBorder(),
                          child: InkWell(
                            onTap: _toggleManualFullscreen,
                            customBorder: const CircleBorder(),
                            child: SizedBox(
                              width: 34,
                              height: 34,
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
                          message: 'Periksa koneksi internetmu atau coba lagi.',
                          onAction: _loadEpisode,
                        )
                      : ListView(
                          padding: EdgeInsets.fromLTRB(16, 14, 16, bottomInset + 28),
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
                                                poster: detail.poster.isNotEmpty
                                                    ? detail.poster
                                                    : widget.fallbackPoster,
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
                                        Container(
                                          width: 6,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            color: widget.source.accentColor,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            detail.seriesTitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: AppColors.textMuted,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w500,
                                            ),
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
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                height: 1.28,
                                letterSpacing: -0.3,
                              ),
                            ),

                            const SizedBox(height: 14),

                            // Symmetric 2-row action bar
                            // Row 1: Server Picker | Download
                            Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: _ActionTileButton(
                                    onTap: hasServers ? () => _openServerSheet(detail) : null,
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Container(
                                          width: 6,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            color: hasServers
                                                ? widget.source.accentColor
                                                : AppColors.textDim,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                        Flexible(
                                          child: Text(
                                            _selectedServerLabel,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: AppColors.textPrimary,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                              fontFeatures: kTabularFigures,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 3),
                                        const Icon(
                                          Icons.keyboard_arrow_down_rounded,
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
                                        ? () => _openDownloadSheet(detail.downloadData!)
                                        : null,
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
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
                                          style: TextStyle(
                                            color: hasDownloads
                                                ? AppColors.textSecondary
                                                : AppColors.textDim,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w500,
                                          ),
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
                                    onTap: detail.prevEpisodeId?.isNotEmpty == true
                                        ? () => _navigateEpisode(
                                              detail.prevEpisodeId!,
                                              detail.poster.isNotEmpty
                                                  ? detail.poster
                                                  : (widget.fallbackPoster ?? ''),
                                            )
                                        : null,
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          Icons.chevron_left_rounded,
                                          size: 18,
                                          color: detail.prevEpisodeId?.isNotEmpty == true
                                              ? AppColors.textPrimary
                                              : AppColors.textDim,
                                        ),
                                        const SizedBox(width: 3),
                                        Text(
                                          'Prev',
                                          style: TextStyle(
                                            color: detail.prevEpisodeId?.isNotEmpty == true
                                                ? AppColors.textPrimary
                                                : AppColors.textDim,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _ActionTileButton(
                                    solidWhite: detail.nextEpisodeId?.isNotEmpty == true,
                                    onTap: detail.nextEpisodeId?.isNotEmpty == true
                                        ? () => _navigateEpisode(
                                              detail.nextEpisodeId!,
                                              detail.poster.isNotEmpty
                                                  ? detail.poster
                                                  : (widget.fallbackPoster ?? ''),
                                            )
                                        : null,
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          'Next',
                                          style: TextStyle(
                                            color: detail.nextEpisodeId?.isNotEmpty == true
                                                ? AppColors.bgDeep
                                                : AppColors.textDim,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(width: 3),
                                        Icon(
                                          Icons.chevron_right_rounded,
                                          size: 18,
                                          color: detail.nextEpisodeId?.isNotEmpty == true
                                              ? AppColors.bgDeep
                                              : AppColors.textDim,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),

                            // Optional real synopsis
                            if (hasRealSynopsis) ...[
                              const SizedBox(height: 18),
                              GestureDetector(
                                onTap: () =>
                                    setState(() => _synopsisExpanded = !_synopsisExpanded),
                                child: Container(
                                  padding: const EdgeInsets.all(13),
                                  decoration: BoxDecoration(
                                    color: AppColors.surface,
                                    borderRadius: BorderRadius.circular(13),
                                    border: Border.all(color: AppColors.borderSubtle),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        detail.synopsis,
                                        maxLines: _synopsisExpanded ? null : 3,
                                        overflow: _synopsisExpanded
                                            ? TextOverflow.visible
                                            : TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: AppColors.textMuted,
                                          fontSize: 12.5,
                                          height: 1.52,
                                        ),
                                      ),
                                      if (detail.synopsis.length > 150) ...[
                                        const SizedBox(height: 5),
                                        Text(
                                          _synopsisExpanded ? 'Ringkas' : 'Selengkapnya',
                                          style: const TextStyle(
                                            color: AppColors.textPrimary,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ],

                            // Sorted related episodes
                            if (related.isNotEmpty) ...[
                              const SizedBox(height: 22),
                              Row(
                                children: [
                                  Text(
                                    'Episode Lainnya (${related.length})',
                                    style: const TextStyle(
                                      color: AppColors.textPrimary,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: kTabularFigures,
                                    ),
                                  ),
                                  const Spacer(),
                                  GestureDetector(
                                    onTap: () {
                                      AppHaptics.selection();
                                      setState(
                                        () => _relatedNewestFirst = !_relatedNewestFirst,
                                      );
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.surface,
                                        borderRadius: BorderRadius.circular(999),
                                        border: Border.all(color: AppColors.borderSubtle),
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
                                            _relatedNewestFirst ? 'Terbaru' : 'Terlama',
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
                              for (final ep in related) ...[
                                _RelatedEpisodeTile(
                                  episode: ep,
                                  seriesTitle: detail.seriesTitle,
                                  isPlaying: ep.episodeId == widget.episodeId,
                                  accentColor: widget.source.accentColor,
                                  fallbackPoster: detail.poster.isNotEmpty
                                      ? detail.poster
                                      : (widget.fallbackPoster ?? ''),
                                  onTap: ep.episodeId == widget.episodeId
                                      ? null
                                      : () => _navigateEpisode(
                                            ep.episodeId,
                                            ep.poster.isNotEmpty
                                                ? ep.poster
                                                : (detail.poster.isNotEmpty
                                                    ? detail.poster
                                                    : (widget.fallbackPoster ?? '')),
                                          ),
                                ),
                                const SizedBox(height: 8),
                              ],
                            ],
                          ],
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Player hybrid: ExoPlayer/Chewie untuk stream langsung (.mp4/.m3u8),
/// otomatis fallback ke InAppWebView dengan popup blocker & landscape fullscreen untuk embed iframe.
class _HybridVideoPlayer extends StatefulWidget {
  const _HybridVideoPlayer({
    super.key,
    required this.url,
    required this.onFullscreenChanged,
    this.adBlockEnabled = true,
    this.onSwitchServer,
  });

  final String url;
  final ValueChanged<bool> onFullscreenChanged;
  final bool adBlockEnabled;
  final VoidCallback? onSwitchServer;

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
  VideoPlayerController? _videoController;
  ChewieController? _chewieController;
  bool _nativeLoading = false;

  InAppWebViewController? _webController;
  int _webProgress = 0;
  bool _webError = false;

  @override
  void initState() {
    super.initState();
    if (_isDirectStream(widget.url)) {
      _useNativePlayer = true;
      _initNativePlayer();
    }
  }

  @override
  void dispose() {
    _chewieController?.dispose();
    _videoController?.dispose();
    super.dispose();
  }

  bool _isDirectStream(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null) return false;
    return _directVideoPattern.hasMatch(uri.path) || _directVideoPattern.hasMatch(raw);
  }

  Future<void> _initNativePlayer() async {
    setState(() => _nativeLoading = true);
    try {
      final controller = VideoPlayerController.networkUrl(
        Uri.parse(widget.url),
        httpHeaders: const {'User-Agent': AppConstants.userAgent},
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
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
          bufferedColor: Colors.white.withValues(alpha: 0.35),
          backgroundColor: Colors.white.withValues(alpha: 0.14),
        ),
      );
      setState(() {
        _videoController = controller;
        _chewieController = chewie;
        _nativeLoading = false;
      });
    } catch (_) {
      // Fallback mulus ke InAppWebView jika codec/header ditolak ExoPlayer.
      if (!mounted) return;
      setState(() {
        _useNativePlayer = false;
        _nativeLoading = false;
      });
    }
  }

  bool _isBlockedUrl(String rawScheme, String rawHost) {
    final scheme = rawScheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https' && scheme != 'about' && scheme != 'blob') {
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
            child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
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
              const Icon(Icons.error_outline_rounded, color: AppColors.textMuted, size: 28),
              const SizedBox(height: 8),
              const Text(
                'Embed gagal dimuat',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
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
                      });
                      _webController?.reload();
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(color: AppColors.borderMedium),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    ),
                    child: const Text('Muat ulang', style: TextStyle(fontSize: 12)),
                  ),
                  if (widget.onSwitchServer != null)
                    FilledButton(
                      onPressed: widget.onSwitchServer,
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: AppColors.bgDeep,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      ),
                      child: const Text(
                        'Ganti server',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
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
    final referer =
        parsed != null && parsed.hasScheme && parsed.host.isNotEmpty
            ? '${parsed.scheme}://${parsed.host}/'
            : null;

    return Stack(
      fit: StackFit.expand,
      children: [
        InAppWebView(
          initialUrlRequest: URLRequest(
            url: WebUri(widget.url),
            headers: referer != null ? {'Referer': referer} : null,
          ),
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
            mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
            userAgent: AppConstants.userAgent,
            isInspectable: kDebugMode,
          ),
          onWebViewCreated: (controller) => _webController = controller,
          onCreateWindow: (_, __) async => false,
          shouldOverrideUrlLoading: (controller, action) async {
            if (!widget.adBlockEnabled) return NavigationActionPolicy.ALLOW;
            final uri = action.request.url;
            if (uri == null) return NavigationActionPolicy.ALLOW;
            if (_isBlockedUrl(uri.scheme, uri.host)) return NavigationActionPolicy.CANCEL;
            return NavigationActionPolicy.ALLOW;
          },
          onProgressChanged: (_, progress) {
            if (mounted) setState(() => _webProgress = progress);
          },
          onReceivedError: (_, request, __) {
            if (request.isForMainFrame == true && mounted) {
              setState(() => _webError = true);
            }
          },
          onEnterFullscreen: (_) async {
            widget.onFullscreenChanged(true);
            await SystemChrome.setPreferredOrientations([
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]);
            await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
          },
          onExitFullscreen: (_) async {
            widget.onFullscreenChanged(false);
            await SystemChrome.setPreferredOrientations([
              DeviceOrientation.portraitUp,
              DeviceOrientation.portraitDown,
            ]);
            await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
            SystemChrome.setSystemUIOverlayStyle(AppTheme.defaultSystemUi);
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
        : (enabled ? AppColors.surface : AppColors.surface.withValues(alpha: 0.55));
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: solidWhite && enabled ? Colors.white : AppColors.borderSubtle,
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
    this.onTap,
  });

  final RelatedEpisode episode;
  final String seriesTitle;
  final bool isPlaying;
  final Color accentColor;
  final String fallbackPoster;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final shortLabel = compactEpisodeTitle(episode.title);
    final showSubtitle = !isPlaying &&
        seriesTitle.trim().isNotEmpty &&
        seriesTitle.trim().toLowerCase() != shortLabel.toLowerCase();

    return Material(
      color: isPlaying ? AppColors.surfaceActive : AppColors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isPlaying ? AppColors.borderStrong : AppColors.borderSubtle,
            ),
          ),
          child: Row(
            children: [
              PosterImage(
                url: episode.poster.isNotEmpty ? episode.poster : fallbackPoster,
                fallbackUrl: fallbackPoster,
                width: 68,
                height: 46,
                memCacheWidth: 200,
                borderRadius: BorderRadius.circular(8),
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
                      style: TextStyle(
                        color: isPlaying ? Colors.white : AppColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        fontFeatures: kTabularFigures,
                      ),
                    ),
                    if (isPlaying) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Container(
                            width: 5.5,
                            height: 5.5,
                            decoration: BoxDecoration(
                              color: accentColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          const Text(
                            'Sedang diputar',
                            style: TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ] else if (showSubtitle) ...[
                      const SizedBox(height: 2.5),
                      Text(
                        seriesTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textDim,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                isPlaying ? Icons.equalizer_rounded : Icons.play_arrow_rounded,
                size: 18,
                color: isPlaying ? Colors.white : AppColors.textDim,
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServerBottomSheet extends StatelessWidget {
  const _ServerBottomSheet({
    required this.defaultStreamingUrl,
    required this.qualities,
    required this.selectedServerId,
    required this.onSelect,
  });

  final String defaultStreamingUrl;
  final List<QualityServer> qualities;
  final String selectedServerId;
  final void Function(String serverId, String label) onSelect;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.68;
    final defaultId =
        defaultStreamingUrl.isNotEmpty ? 'direct:$defaultStreamingUrl' : null;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, bottomInset + 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Pilih Server',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Ganti kualitas atau host jika pemutaran terasa lambat.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12.5),
            ),
            const SizedBox(height: 14),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  if (defaultId != null) ...[
                    _ServerTile(
                      label: 'Default (Bawaan)',
                      active: selectedServerId == defaultId,
                      onTap: () => onSelect(defaultId, 'Default'),
                    ),
                    const SizedBox(height: 14),
                  ],
                  for (final q in qualities) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 7, left: 2),
                      child: Text(
                        normalizeQualityLabel(q.title) == 'Auto'
                            ? 'Kualitas Otomatis'
                            : normalizeQualityLabel(q.title),
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.2,
                          fontFeatures: kTabularFigures,
                        ),
                      ),
                    ),
                    if (q.serverList.length <= 2)
                      Column(
                        children: [
                          for (final s in q.serverList) ...[
                            _ServerTile(
                              label: cleanServerTitle(s.title, q.title),
                              active: selectedServerId == s.serverId,
                              onTap: () {
                                final normQ = normalizeQualityLabel(q.title);
                                final cleanS = cleanServerTitle(s.title, q.title);
                                onSelect(s.serverId, '$normQ · $cleanS');
                              },
                            ),
                            const SizedBox(height: 7),
                          ],
                        ],
                      )
                    else
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: q.serverList.length,
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 7,
                          crossAxisSpacing: 7,
                          mainAxisExtent: 42,
                        ),
                        itemBuilder: (_, idx) {
                          final s = q.serverList[idx];
                          final cleanS = cleanServerTitle(s.title, q.title);
                          return _ServerTile(
                            label: cleanS,
                            active: selectedServerId == s.serverId,
                            onTap: () {
                              final normQ = normalizeQualityLabel(q.title);
                              onSelect(s.serverId, '$normQ · $cleanS');
                            },
                          );
                        },
                      ),
                    const SizedBox(height: 14),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ServerTile extends StatelessWidget {
  const _ServerTile({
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
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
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
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (active)
                const Icon(Icons.check_rounded, size: 16, color: AppColors.bgDeep),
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
    final activeCompactLabel =
        activeFormat != null ? compactDownloadFormatLabel(activeFormat.title) : '';

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, bottomInset + 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Download Episode',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Tautan dibuka di browser eksternal perangkatmu.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12.5),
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
                onChanged: (id) => setState(() => _formatIndex = int.tryParse(id) ?? 0),
              ),
              if (activeFormat != null && activeFormat.title.trim() != activeCompactLabel)
                Padding(
                  padding: const EdgeInsets.only(top: 8, left: 2),
                  child: Text(
                    activeFormat.title,
                    style: const TextStyle(
                      color: AppColors.textDim,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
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
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              normalizeQualityLabel(q.title),
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                fontFeatures: kTabularFigures,
                              ),
                            ),
                            if (q.size != null && q.size!.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Text(
                                q.size!,
                                style: const TextStyle(
                                  color: AppColors.textDim,
                                  fontSize: 11,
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
                                borderRadius: BorderRadius.circular(8),
                                child: InkWell(
                                  onTap: () => widget.onOpenUrl(link.url),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6.5,
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: AppColors.borderSubtle),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          link.title.isNotEmpty ? link.title : 'Download',
                                          style: const TextStyle(
                                            color: AppColors.textSecondary,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w500,
                                          ),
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
