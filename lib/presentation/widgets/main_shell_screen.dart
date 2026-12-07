import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/app_providers.dart';
import 'bottom_floating_dock.dart';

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
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text(
            'Tekan sekali lagi untuk keluar',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: 12.5),
          ),
          backgroundColor: AppColors.surfaceElevated,
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(
            56,
            0,
            56,
            MediaQuery.paddingOf(context).bottom + 82,
          ),
          shape: const StadiumBorder(),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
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
