import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_updater.dart';
import '../../providers/app_providers.dart';
import 'bottom_floating_dock.dart';
import 'top_banner.dart';
import 'update_dialog_sheet.dart';

class MainShellScreen extends ConsumerStatefulWidget {
  const MainShellScreen({
    super.key,
    required this.navigationShell,
  });

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends ConsumerState<MainShellScreen> {
  DateTime? _lastBackPress;
  Timer? _updateCheckTimer;
  Timer? _offlineProbeTimer;
  bool _isOffline = false;
  late final ValueNotifier<bool> _offlineNotifier;

  @override
  void initState() {
    super.initState();
    _offlineNotifier = ref.read(apiClientsProvider).isOfflineNotifier;
    _isOffline = _offlineNotifier.value;
    _offlineNotifier.addListener(_onOfflineChanged);
    _updateCheckTimer = Timer(const Duration(seconds: 2), _maybeCheckUpdate);
  }

  @override
  void dispose() {
    _updateCheckTimer?.cancel();
    _offlineProbeTimer?.cancel();
    _offlineNotifier.removeListener(_onOfflineChanged);
    super.dispose();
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

  Future<void> _maybeCheckUpdate() async {
    if (!mounted) return;
    if (!ref.read(appSettingsProvider).autoCheckUpdates) return;
    if (ref.read(updateAutoCheckedSessionProvider)) return;
    ref.read(updateAutoCheckedSessionProvider.notifier).state = true;

    final res = await ref.read(appUpdaterProvider).checkForUpdate(force: false);
    if (!mounted) return;
    if (res.status == UpdateCheckStatus.available && res.update != null) {
      await showUpdateBottomSheet(context, ref, res.update!);
    }
  }

  void _handleBack() {
    if (widget.navigationShell.currentIndex != 0) {
      ref.read(dockVisibleProvider.notifier).state = true;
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

  bool _onUserScroll(UserScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    final currentVisible = ref.read(dockVisibleProvider);
    final pixels = notification.metrics.pixels;

    if (notification.direction == ScrollDirection.reverse && pixels > 80) {
      if (currentVisible) {
        ref.read(dockVisibleProvider.notifier).state = false;
      }
    } else if (notification.direction == ScrollDirection.forward || pixels <= 40) {
      if (!currentVisible) {
        ref.read(dockVisibleProvider.notifier).state = true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final dockVisible = ref.watch(dockVisibleProvider);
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
            NotificationListener<UserScrollNotification>(
              onNotification: _onUserScroll,
              child: widget.navigationShell,
            ),
            // Banner offline ringkas di pojok kanan atas
            Positioned(
              top: topInset + 10,
              right: 14,
              child: IgnorePointer(
                ignoring: !_isOffline,
                child: AnimatedSlide(
                  offset: _isOffline ? Offset.zero : const Offset(0.3, 0),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: AnimatedOpacity(
                    opacity: _isOffline ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceElevated.withValues(alpha: 0.96),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: AppColors.danger.withValues(alpha: 0.35),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.45),
                            blurRadius: 14,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.wifi_off_rounded,
                            size: 14,
                            color: AppColors.danger,
                          ),
                          SizedBox(width: 6),
                          Text(
                            'Koneksi terputus',
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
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
              child: IgnorePointer(
                ignoring: !dockVisible,
                child: AnimatedSlide(
                  offset: dockVisible ? Offset.zero : const Offset(0, 1.35),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: AnimatedOpacity(
                    opacity: dockVisible ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 160),
                    child: BottomFloatingDock(
                      currentIndex: widget.navigationShell.currentIndex,
                      onSelectBranch: (index) {
                        ref.read(dockVisibleProvider.notifier).state = true;
                        final reTapped =
                            index == widget.navigationShell.currentIndex;
                        if (reTapped) {
                          if (index == 0) {
                            ref.read(homeScrollToTopProvider.notifier).state++;
                          } else if (index == 1) {
                            ref
                                .read(libraryScrollToTopProvider.notifier)
                                .state++;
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
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
