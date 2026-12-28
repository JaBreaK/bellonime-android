import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_haptics.dart';
import '../../../core/utils/desktop_platform.dart';
import '../../../core/utils/formatters.dart';
import '../../../data/models/library_models.dart';
import '../../../data/repositories/library_repository.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/ambient_glow_header.dart';
import '../../widgets/top_banner.dart';
import '../../../core/theme/app_tokens.dart';

class PortalScreen extends ConsumerStatefulWidget {
  const PortalScreen({super.key});

  @override
  ConsumerState<PortalScreen> createState() => _PortalScreenState();
}

class _PortalScreenState extends ConsumerState<PortalScreen> {
  static bool _samehadakuPrewarmed = false;
  DateTime? _lastBackPress;

  @override
  void initState() {
    super.initState();
    // Pre-warm Samehadaku Home Bundle secara diam-diam (~14 KB gzip, ~380ms) saat user di Portal
    // sehingga begitu Samehadaku diklik, Beranda terbuka instan 0ms.
    if (!_samehadakuPrewarmed) {
      _samehadakuPrewarmed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final repo = ref.read(animeRepositoryProvider);
        final libRepo = ref.read(libraryRepositoryProvider);
        final active = ref.read(activeSourceProvider);
        final target = active == MediaSource.sokuja
            ? MediaSource.sokuja
            : MediaSource.samehadaku;
        unawaited(() async {
          try {
            final bundle = await repo.fetchHomeBundle(target);
            if (bundle != null &&
                (bundle.carousel.isNotEmpty ||
                    bundle.defaultFeed.items.isNotEmpty)) {
              await libRepo.saveHomeSnapshot(
                target,
                HomeDiskSnapshot(
                  carouselAnime: bundle.carousel,
                  feedAnime: bundle.defaultFeed.items,
                  feedHasNext: bundle.defaultFeed.hasNext,
                  savedAt: DateTime.now().millisecondsSinceEpoch,
                ),
              );
            }
          } catch (_) {}
        }());
      });
    }
  }

  void _handleBack() {
    final now = DateTime.now();
    if (_lastBackPress != null &&
        now.difference(_lastBackPress!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackPress = now;
    showTopRightBanner(
      context,
      message: 'Tekan sekali lagi untuk keluar',
      icon: Icons.exit_to_app_rounded,
      duration: const Duration(seconds: 2),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bookmarks = ref.watch(bookmarksProvider);
    final history = ref.watch(historyProvider);
    final activeSource = ref.watch(activeSourceProvider);
    final settings = ref.watch(appSettingsProvider);
    final latestHistory = history.isNotEmpty ? history.first : null;
    final totalSaved = bookmarks.length;
    final glowColor = (latestHistory?.source ?? activeSource).accentColor;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        backgroundColor: AppColors.bgDeep,
        body: Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AmbientGlowHeader(
                accentColor: glowColor,
                enabled: settings.ambientGlowEnabled,
                height: 320,
                intensity: 0.12,
                baseColor: AppColors.bgDeep,
              ),
            ),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 14),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: (constraints.maxHeight - 28)
                            .clamp(0.0, double.infinity),
                      ),
                      child: IntrinsicHeight(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Top bar bersih tanpa duplikasi maskot/judul BelloNime
                            Row(
                              children: [
                                IconButton(
                                  onPressed: () {
                                    AppHaptics.selection();
                                    context.go('/settings');
                                  },
                                  tooltip: 'Setelan',
                                  icon: const Icon(Icons.settings_outlined,
                                      size: 19),
                                  color: AppColors.textMuted,
                                  style: IconButton.styleFrom(
                                    backgroundColor: AppColors.surface,
                                    side: BorderSide(
                                        color: AppColors.borderSubtle),
                                    minimumSize: const Size(36, 36),
                                    padding: EdgeInsets.zero,
                                  ),
                                ),
                                const Spacer(),
                                _LibraryPillButton(
                                  count: totalSaved,
                                  onTap: () {
                                    AppHaptics.selection();
                                    context.go('/library');
                                  },
                                ),
                              ],
                            ),

                            const Spacer(flex: 2),
                            const SizedBox(height: 26),

                            // Single focal brand display header
                            Center(
                              child: Column(
                                children: [
                                  Container(
                                    width: 76,
                                    height: 76,
                                    decoration: BoxDecoration(
                                      color: AppColors.surface,
                                      borderRadius: BorderRadius.circular(
                                          AppRadius.large),
                                      border: Border.all(
                                          color: AppColors.borderMedium),
                                      boxShadow: isWindowsPlatform
                                          ? null
                                          : [
                                              BoxShadow(
                                                color: glowColor.withValues(
                                                  alpha: settings
                                                          .ambientGlowEnabled
                                                      ? 0.16
                                                      : 0.0,
                                                ),
                                                blurRadius: 28,
                                                offset: const Offset(0, 8),
                                              ),
                                            ],
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: Image.asset(
                                      'assets/images/mascot.png',
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                  Text(
                                    'BelloNime.',
                                    textAlign: TextAlign.center,
                                    style: AppType.display.copyWith(
                                        color: AppColors.textPrimary,
                                        letterSpacing: -1.4,
                                        height: 1.05),
                                  ),
                                  const SizedBox(height: 8),
                                  const Text(
                                    'Streaming anime & baca komik tanpa ribet.\nPilih sumber untuk mulai.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: AppColors.textMuted,
                                      fontSize: AppType.bodyLgSize,
                                      height: 1.48,
                                    ),
                                  ),
                                  if (latestHistory != null) ...[
                                    const SizedBox(height: 18),
                                    _ResumePill(
                                      item: latestHistory,
                                      onTap: () =>
                                          _openResume(context, latestHistory),
                                    ),
                                  ],
                                ],
                              ),
                            ),

                            const SizedBox(height: 28),

                            // 3 non-overlapping monochrome source cards dengan press-scale halus
                            Center(
                              child: ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 460),
                                child: Column(
                                  children: [
                                    for (final src in MediaSource.values) ...[
                                      _PortalSourceCard(
                                        source: src,
                                        onTap: () async {
                                          AppHaptics.light();
                                          await ref
                                              .read(
                                                  activeSourceProvider.notifier)
                                              .setSource(src);
                                          if (context.mounted) {
                                            context.go('/home');
                                          }
                                        },
                                      ),
                                      if (src != MediaSource.values.last)
                                        const SizedBox(height: 10),
                                    ],
                                  ],
                                ),
                              ),
                            ),

                            const SizedBox(height: 24),
                            const Spacer(flex: 3),

                            const Padding(
                              padding: EdgeInsets.only(bottom: 6),
                              child: Text(
                                'BelloNime v${AppConstants.appVersion} · Multi-Sumber',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: AppColors.textDim,
                                  fontSize: AppType.captionSize,
                                  letterSpacing: 0.1,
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

  void _openResume(BuildContext context, HistoryItem item) {
    AppHaptics.light();
    ref.read(activeSourceProvider.notifier).setSource(item.source);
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
        AppRoutes.animeWatch(
          item.source,
          item.entryId,
          poster: item.poster,
        ),
      );
    }
  }
}

class _LibraryPillButton extends StatelessWidget {
  const _LibraryPillButton({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(color: AppColors.borderSubtle),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.bookmark_border_rounded,
                size: 15,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                count > 0 ? 'Koleksi ($count)' : 'Koleksi',
                style: AppType.body.copyWith(
                    color: AppColors.textSecondary,
                    fontFeatures: kTabularFigures),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ResumePill extends StatelessWidget {
  const _ResumePill({required this.item, required this.onTap});

  final HistoryItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final title = item.seriesTitle.trim().isNotEmpty
        ? item.seriesTitle.trim()
        : item.entryTitle;
    final sub =
        item.entryTitle.trim().isNotEmpty && item.entryTitle.trim() != title
            ? ' · ${item.entryTitle.trim()}'
            : '';

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340),
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(color: AppColors.borderMedium),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.history_rounded,
                  size: 14,
                  color: AppColors.textMuted,
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    'Lanjut: $title$sub',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        AppType.body.copyWith(color: AppColors.textSecondary),
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(
                  Icons.arrow_forward_rounded,
                  size: 14,
                  color: AppColors.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PortalSourceCard extends StatefulWidget {
  const _PortalSourceCard({
    required this.source,
    required this.onTap,
  });

  final MediaSource source;
  final VoidCallback onTap;

  @override
  State<_PortalSourceCard> createState() => _PortalSourceCardState();
}

class _PortalSourceCardState extends State<_PortalSourceCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    return AnimatedScale(
      scale: _pressed ? 0.975 : 1.0,
      duration: AppMotion.of(context, AppMotion.fast),
      curve: Curves.easeOutCubic,
      child: Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.large),
        child: InkWell(
          onTap: widget.onTap,
          onHighlightChanged: (v) {
            if (v != _pressed) setState(() => _pressed = v);
          },
          borderRadius: BorderRadius.circular(AppRadius.large),
          splashColor: Colors.white.withValues(alpha: AppAlpha.faint),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.large),
              border: Border.all(
                color:
                    _pressed ? AppColors.borderMedium : AppColors.borderSubtle,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.bgDeep,
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Icon(
                    source.icon,
                    color: source.accentColor,
                    size: 21,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            source.label,
                            style: AppType.title.copyWith(
                                color: AppColors.textPrimary,
                                letterSpacing: -0.2),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.white
                                  .withValues(alpha: AppAlpha.faint),
                              borderRadius:
                                  BorderRadius.circular(AppRadius.pill),
                            ),
                            child: Text(
                              source.badge,
                              style: AppType.micro
                                  .copyWith(color: AppColors.textMuted),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        source.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: AppType.bodySize,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: AppAlpha.faint),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.arrow_forward_rounded,
                    size: 16,
                    color: AppColors.textSecondary,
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
