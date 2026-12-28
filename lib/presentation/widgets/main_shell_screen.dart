import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_constants.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_updater.dart';
import '../../core/utils/desktop_platform.dart';
import '../../providers/app_providers.dart';
import 'bottom_floating_dock.dart';
import 'top_banner.dart';
import 'update_dialog_sheet.dart';
import '../../core/theme/app_tokens.dart';

class MainShellScreen extends ConsumerStatefulWidget {
  const MainShellScreen({
    super.key,
    required this.navigationShell,
  });

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends ConsumerState<MainShellScreen>
    with WidgetsBindingObserver {
  DateTime? _lastBackPress;
  Timer? _updateCheckTimer;
  Timer? _offlineProbeTimer;
  bool _isOffline = false;
  late final ValueNotifier<bool> _offlineNotifier;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _offlineNotifier = ref.read(apiClientsProvider).isOfflineNotifier;
    _isOffline = _offlineNotifier.value;
    _offlineNotifier.addListener(_onOfflineChanged);

    final notifService = ref.read(notificationServiceProvider);
    notifService.setTapListener(_handleNotificationPayload);
    notifService.scheduleBackgroundChecks(
      ref.read(appSettingsProvider).notificationsEnabled,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final initialPayload = await notifService.consumeInitialPayload();
      if (initialPayload != null && mounted) {
        _handleNotificationPayload(initialPayload);
      }
    });

    // Tunda cek latar belakang 8 detik agar Beranda & navigasi awal user mendapat 100% prioritas jaringan.
    _updateCheckTimer = Timer(const Duration(seconds: 8), _runStartupChecks);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _updateCheckTimer?.cancel();
    _offlineProbeTimer?.cancel();
    _offlineNotifier.removeListener(_onOfflineChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_handleAppResumed());
    }
  }

  Future<void> _handleAppResumed() async {
    await _syncBackgroundNotifications();
    if (!mounted || !isMobilePlatform) return;
    final settings = ref.read(appSettingsProvider);
    if (!settings.autoCheckUpdates && !settings.notificationsEnabled) return;

    // Cooldown 30 menit dijaga oleh AppUpdaterService, jadi resume cepat tidak nembak jaringan berulang.
    final updRes =
        await ref.read(appUpdaterProvider).checkForUpdate(force: false);
    if (!mounted ||
        updRes.status != UpdateCheckStatus.available ||
        updRes.update == null) {
      return;
    }

    if (settings.notificationsEnabled) {
      final found = await ref.read(notificationServiceProvider).checkAllUpdates(
        bookmarks: const [],
        animeRepo: ref.read(animeRepositoryProvider),
        mangaRepo: ref.read(mangaRepositoryProvider),
        updater: ref.read(appUpdaterProvider),
        notifyPhone: true,
        precheckedUpdate: updRes,
      );
      if (found.isNotEmpty && mounted) {
        await ref.read(notificationsProvider.notifier).addNew(found);
      }
    }

    if (mounted && settings.autoCheckUpdates) {
      await showUpdateBottomSheet(context, ref, updRes.update!);
    }
  }

  Future<void> _syncBackgroundNotifications() async {
    await ref.read(libraryRepositoryProvider).reloadFromDisk();
    if (!mounted) return;
    ref.read(notificationsProvider.notifier).reload();
  }

  Future<void> _handleNotificationPayload(String rawPayload) async {
    if (!mounted || rawPayload.trim().isEmpty) return;
    await _syncBackgroundNotifications();
    if (!mounted) return;
    try {
      final decoded = jsonDecode(rawPayload);
      if (decoded is! Map) return;
      final type = (decoded['type'] ?? '').toString().trim();
      final sourceId = (decoded['source'] ?? '').toString().trim();
      final seriesId = (decoded['seriesId'] ?? '').toString().trim();
      final entryId = (decoded['entryId'] ?? '').toString().trim();
      final title = (decoded['title'] ?? '').toString().trim();
      final poster = (decoded['poster'] ?? '').toString().trim();

      if (type == 'appUpdate') {
        final ver = (decoded['version'] ?? '').toString().trim();
        if (ver.isNotEmpty) {
          await ref
              .read(notificationsProvider.notifier)
              .markRead('update::$ver');
        }
        final res =
            await ref.read(appUpdaterProvider).checkForUpdate(force: true);
        if (!mounted) return;
        if (res.status == UpdateCheckStatus.available && res.update != null) {
          await showUpdateBottomSheet(
            context,
            ref,
            res.update!,
            showSkipAction: false,
          );
        }
        return;
      }

      if (type == 'chapter') {
        if (entryId.isNotEmpty) {
          await ref
              .read(notificationsProvider.notifier)
              .markRead('ch::belloreaper::$entryId');
          if (!mounted) return;
          context.push(
            AppRoutes.mangaRead(
              entryId,
              mangaId: seriesId,
              title: title.isNotEmpty ? title : null,
              poster: poster.isNotEmpty ? poster : null,
            ),
          );
        } else if (seriesId.isNotEmpty) {
          context.push(
            AppRoutes.mangaDetail(
              seriesId,
              title: title.isNotEmpty ? title : null,
              poster: poster.isNotEmpty ? poster : null,
            ),
          );
        }
        return;
      }

      final src = MediaSource.fromId(sourceId);
      if (src != null) {
        if (entryId.isNotEmpty) {
          await ref
              .read(notificationsProvider.notifier)
              .markRead('ep::${src.id}::$entryId');
          if (!mounted) return;
          context.push(
            AppRoutes.animeWatch(
              src,
              entryId,
              poster: poster.isNotEmpty ? poster : null,
            ),
          );
        } else if (seriesId.isNotEmpty) {
          context.push(
            AppRoutes.animeDetail(
              src,
              seriesId,
              poster: poster.isNotEmpty ? poster : null,
            ),
          );
        }
      }
    } catch (_) {}
  }

  void _onOfflineChanged() {
    final nowOffline = _offlineNotifier.value;
    if (nowOffline == _isOffline) return;
    if (!mounted) return;
    setState(() => _isOffline = nowOffline);

    if (nowOffline) {
      _offlineProbeTimer?.cancel();
      _offlineProbeTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        ref.read(apiClientsProvider).checkOnlineNow();
      });
    } else {
      _offlineProbeTimer?.cancel();
      _offlineProbeTimer = null;
      ref.read(connectivityRestoredProvider.notifier).state++;
      showTopRightBanner(
        context,
        message: 'Koneksi kembali',
        icon: Icons.wifi_rounded,
        accentColor: AppColors.emerald,
      );
    }
  }

  Future<void> _runStartupChecks() async {
    if (!mounted) return;
    if (ref.read(updateAutoCheckedSessionProvider)) return;
    ref.read(updateAutoCheckedSessionProvider.notifier).state = true;

    final settings = ref.read(appSettingsProvider);
    final repo = ref.read(libraryRepositoryProvider);
    final notifService = ref.read(notificationServiceProvider);

    if (isMobilePlatform &&
        settings.notificationsEnabled &&
        !repo.loadNotifPermissionPrompted()) {
      await repo.markNotifPermissionPrompted();
      final hasPerm = await notifService.hasPermission();
      if (!hasPerm) {
        await notifService.requestPermission();
      }
      if (!mounted) return;
    }

    UpdateCheckResult? updRes;
    if (isMobilePlatform &&
        (settings.autoCheckUpdates || settings.notificationsEnabled)) {
      updRes = await ref.read(appUpdaterProvider).checkForUpdate(force: false);
    }

    if (!mounted) return;
    if (settings.notificationsEnabled) {
      final found = await notifService.checkAllUpdates(
        bookmarks: ref.read(bookmarksProvider),
        animeRepo: ref.read(animeRepositoryProvider),
        mangaRepo: ref.read(mangaRepositoryProvider),
        updater: ref.read(appUpdaterProvider),
        notifyPhone: isMobilePlatform,
        precheckedUpdate: isMobilePlatform
            ? updRes
            : const UpdateCheckResult(status: UpdateCheckStatus.upToDate),
        forceBookmarkCheck: false,
        allowWebViewFallback: false,
      );
      if (found.isNotEmpty && mounted) {
        await ref.read(notificationsProvider.notifier).addNew(found);
      }
    }

    if (!mounted) return;
    if (isMobilePlatform &&
        settings.autoCheckUpdates &&
        updRes != null &&
        updRes.status == UpdateCheckStatus.available &&
        updRes.update != null) {
      await showUpdateBottomSheet(context, ref, updRes.update!);
    }
  }

  void _handleBack() {
    if (widget.navigationShell.currentIndex != 0) {
      widget.navigationShell.goBranch(0);
      return;
    }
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
    final topInset = MediaQuery.paddingOf(context).top;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        extendBody: true,
        body: Stack(
          children: [
            widget.navigationShell,
            // Banner offline ringkas di pojok kanan atas
            Positioned(
              top: topInset + 10,
              right: 14,
              child: IgnorePointer(
                ignoring: !_isOffline,
                child: AnimatedSlide(
                  offset: _isOffline ? Offset.zero : const Offset(0.3, 0),
                  duration: AppMotion.of(context, AppMotion.standard),
                  curve: Curves.easeOutCubic,
                  child: AnimatedOpacity(
                    opacity: _isOffline ? 1.0 : 0.0,
                    duration: AppMotion.of(context, AppMotion.standard),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceElevated
                            .withValues(alpha: AppAlpha.surfaceScrim),
                        borderRadius: BorderRadius.circular(AppRadius.card),
                        border: Border.all(
                          color: AppColors.danger
                              .withValues(alpha: AppAlpha.medium),
                        ),
                        boxShadow: isWindowsPlatform
                            ? null
                            : [
                                BoxShadow(
                                  color: Colors.black
                                      .withValues(alpha: AppAlpha.overlay),
                                  blurRadius: 14,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.wifi_off_rounded,
                            size: 14,
                            color: AppColors.danger,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Koneksi terputus',
                            style: AppType.captionStrong
                                .copyWith(color: AppColors.textPrimary),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: BottomFloatingDock(
                currentIndex: widget.navigationShell.currentIndex,
                onSelectBranch: (index) {
                  final reTapped = index == widget.navigationShell.currentIndex;
                  if (reTapped) {
                    if (index == 0) {
                      ref.read(homeScrollToTopProvider.notifier).state++;
                    } else if (index == 1) {
                      ref.read(libraryScrollToTopProvider.notifier).state++;
                    }
                  }
                  widget.navigationShell.goBranch(
                    index,
                    initialLocation: reTapped,
                  );
                },
                onOpenSearch: () {
                  final src = ref.read(activeSourceProvider);
                  context.push(AppRoutes.search(source: src));
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
