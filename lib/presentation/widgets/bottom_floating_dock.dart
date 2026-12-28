import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icons_d2/icons_d2.dart';
import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_haptics.dart';
import '../../core/utils/desktop_platform.dart';
import '../../providers/app_providers.dart';
import '../../core/theme/app_tokens.dart';

const double kDockClearance = 92.0;

Future<void> showSourcePickerSheet(
  BuildContext context,
  WidgetRef ref, {
  ValueChanged<MediaSource>? onSelected,
}) async {
  AppHaptics.selection();
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => _SourcePickerSheet(
      onSelected: (src) async {
        AppHaptics.light();
        await ref.read(activeSourceProvider.notifier).setSource(src);
        if (ctx.mounted) Navigator.of(ctx).pop();
        onSelected?.call(src);
      },
    ),
  );
}

/// Floating frosted-glass capsule dock ramping (*icon-only* di tengah seperti web)
/// dengan fisika spring: `Beranda · Sumber · Cari · Koleksi · Setelan`.
class BottomFloatingDock extends ConsumerStatefulWidget {
  const BottomFloatingDock({
    super.key,
    required this.currentIndex,
    required this.onSelectBranch,
    required this.onOpenSearch,
  });

  final int currentIndex;
  final ValueChanged<int> onSelectBranch;
  final VoidCallback onOpenSearch;

  @override
  ConsumerState<BottomFloatingDock> createState() => _BottomFloatingDockState();
}

class _BottomFloatingDockState extends ConsumerState<BottomFloatingDock>
    with TickerProviderStateMixin {
  static const int _slotCount = 5;
  // 48dp: target sentuh minimum yang nyaman dan aksesibel.
  static const double _itemSize = 48.0;
  static const double _itemGap = 6.0;
  static const double _dockPadding = 6.0;
  static const double _slotStride = _itemSize + _itemGap;
  static const double _innerWidth =
      (_slotCount * _itemSize) + ((_slotCount - 1) * _itemGap);

  static const SpringDescription _slideSpring = SpringDescription(
    mass: 1.0,
    stiffness: 340.0,
    damping: 23.0,
  );

  static const SpringDescription _bounceSpring = SpringDescription(
    mass: 1.0,
    stiffness: 360.0,
    damping: 18.0,
  );

  late final AnimationController _slideController;
  late final AnimationController _bounceController;

  double _slotForBranch(int branchIndex) {
    return switch (branchIndex) {
      0 => 0.0, // Beranda
      1 => 3.0, // Koleksi
      2 => 4.0, // Setelan
      _ => 0.0,
    };
  }

  @override
  void initState() {
    super.initState();
    _slideController = AnimationController.unbounded(
      vsync: this,
      value: _slotForBranch(widget.currentIndex),
    );
    _bounceController = AnimationController.unbounded(
      vsync: this,
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant BottomFloatingDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex) {
      final targetSlot = _slotForBranch(widget.currentIndex);
      _slideController.animateWith(
        SpringSimulation(_slideSpring, _slideController.value, targetSlot, 0.0),
      );
    }
  }

  @override
  void dispose() {
    _slideController.dispose();
    _bounceController.dispose();
    super.dispose();
  }

  void _triggerDockBounce({double impulse = 1.035}) {
    _bounceController.animateWith(
      SpringSimulation(_bounceSpring, impulse, 1.0, 0.25),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeSource = ref.watch(activeSourceProvider);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset + 14),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _bounceController,
            builder: (context, child) => Transform.scale(
              scale: _bounceController.value.clamp(0.95, 1.07),
              child: child,
            ),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.pill),
                boxShadow: isWindowsPlatform
                    ? null
                    : [
                        BoxShadow(
                          color:
                              Colors.black.withValues(alpha: AppAlpha.strong),
                          blurRadius: 30,
                          offset: const Offset(0, 12),
                        ),
                        BoxShadow(
                          color: Colors.black
                              .withValues(alpha: AppAlpha.borderStrong),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.pill),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      border: Border.all(
                        color: Colors.white
                            .withValues(alpha: AppAlpha.borderMedium),
                      ),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          AppColors.dockSurfaceTop
                              .withValues(alpha: AppAlpha.scrim),
                          AppColors.dockSurfaceBottom
                              .withValues(alpha: AppAlpha.veil),
                        ],
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(_dockPadding),
                      child: SizedBox(
                        width: _innerWidth,
                        height: _itemSize,
                        child: Stack(
                          children: [
                            // Sliding circular frosted bubble dengan spring physics
                            Positioned(
                              top: 0,
                              left: 0,
                              width: _itemSize,
                              height: _itemSize,
                              child: IgnorePointer(
                                child: AnimatedBuilder(
                                  animation: _slideController,
                                  builder: (context, child) {
                                    final clampedSlot = _slideController.value
                                        .clamp(-0.14, _slotCount - 0.86);
                                    return Transform.translate(
                                      offset:
                                          Offset(clampedSlot * _slotStride, 0),
                                      child: child,
                                    );
                                  },
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(
                                          alpha: AppAlpha.borderMedium),
                                      borderRadius:
                                          BorderRadius.circular(AppRadius.pill),
                                      border: Border.all(
                                        color: Colors.white
                                            .withValues(alpha: AppAlpha.subtle),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _DockItem(
                                  size: _itemSize,
                                  icon: widget.currentIndex == 0
                                      ? SolarIcons.homeBold
                                      : SolarIcons.homeLinear,
                                  label: 'Beranda',
                                  active: widget.currentIndex == 0,
                                  onTap: () {
                                    AppHaptics.selection();
                                    _triggerDockBounce(impulse: 1.028);
                                    widget.onSelectBranch(0);
                                  },
                                ),
                                const SizedBox(width: _itemGap),
                                _DockItem(
                                  size: _itemSize,
                                  icon: _solarSourceIcon(activeSource),
                                  iconKey: activeSource.id,
                                  iconColor: activeSource.accentColor,
                                  label: 'Sumber (${activeSource.label})',
                                  active: false,
                                  onTap: () {
                                    _triggerDockBounce(impulse: 1.036);
                                    showSourcePickerSheet(
                                      context,
                                      ref,
                                      onSelected: (_) {
                                        if (widget.currentIndex != 0) {
                                          widget.onSelectBranch(0);
                                        }
                                      },
                                    );
                                  },
                                ),
                                const SizedBox(width: _itemGap),
                                _DockItem(
                                  size: _itemSize,
                                  icon: SolarIcons.magnifierLinear,
                                  label: 'Cari',
                                  active: false,
                                  onTap: () {
                                    AppHaptics.selection();
                                    _triggerDockBounce(impulse: 1.042);
                                    widget.onOpenSearch();
                                  },
                                ),
                                const SizedBox(width: _itemGap),
                                _DockItem(
                                  size: _itemSize,
                                  icon: widget.currentIndex == 1
                                      ? SolarIcons.bookmarkBold
                                      : SolarIcons.bookmarkLinear,
                                  label: 'Koleksi',
                                  active: widget.currentIndex == 1,
                                  onTap: () {
                                    AppHaptics.selection();
                                    _triggerDockBounce(impulse: 1.028);
                                    widget.onSelectBranch(1);
                                  },
                                ),
                                const SizedBox(width: _itemGap),
                                _DockItem(
                                  size: _itemSize,
                                  icon: widget.currentIndex == 2
                                      ? SolarIcons.settingsBold
                                      : SolarIcons.settingsLinear,
                                  label: 'Setelan',
                                  active: widget.currentIndex == 2,
                                  onTap: () {
                                    AppHaptics.selection();
                                    _triggerDockBounce(impulse: 1.028);
                                    widget.onSelectBranch(2);
                                  },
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
            ),
          ),
        ),
      ),
    );
  }
}

class _DockItem extends StatefulWidget {
  const _DockItem({
    required this.size,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.iconKey,
    this.iconColor,
  });

  final double size;
  final SolarIconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final String? iconKey;
  final Color? iconColor;

  @override
  State<_DockItem> createState() => _DockItemState();
}

class _DockItemState extends State<_DockItem>
    with SingleTickerProviderStateMixin {
  static const SpringDescription _popSpring = SpringDescription(
    mass: 1.0,
    stiffness: 420.0,
    damping: 16.0,
  );

  late final AnimationController _iconPopController;
  bool _pressed = false;
  Offset? _downPos;
  Offset _nudge = Offset.zero;

  @override
  void initState() {
    super.initState();
    _iconPopController = AnimationController.unbounded(
      vsync: this,
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant _DockItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active) {
      _triggerIconPop();
    }
  }

  @override
  void dispose() {
    _iconPopController.dispose();
    super.dispose();
  }

  void _triggerIconPop() {
    // Reduced motion: pop ikon dock mati.
    if (AppMotion.reduced(context)) return;
    _iconPopController.animateWith(
      SpringSimulation(_popSpring, 0.85, 1.0, 2.4),
    );
  }

  void _resetTouch() {
    _downPos = null;
    if (_pressed || _nudge != Offset.zero) {
      setState(() {
        _pressed = false;
        _nudge = Offset.zero;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final resolvedColor = widget.iconColor ??
        (widget.active ? Colors.white : AppColors.dockInactive);
    final iconWidget = SolarIcon(
      widget.icon,
      key: widget.iconKey != null ? ValueKey(widget.iconKey) : null,
      size: 21,
      color: resolvedColor,
    );

    return Semantics(
      label: widget.label,
      button: true,
      selected: widget.active,
      child: Listener(
        onPointerDown: (e) {
          _downPos = e.localPosition;
          setState(() => _pressed = true);
        },
        onPointerMove: (e) {
          final start = _downPos;
          if (start == null) return;
          final delta = e.localPosition - start;
          final next = Offset(
            (delta.dx * 0.18).clamp(-4.0, 4.0),
            (delta.dy * 0.18).clamp(-3.0, 3.0),
          );
          if ((next - _nudge).distanceSquared > 0.04) {
            setState(() => _nudge = next);
          }
        },
        onPointerUp: (_) => _resetTouch(),
        onPointerCancel: (_) => _resetTouch(),
        child: GestureDetector(
          onTap: () {
            _triggerIconPop();
            widget.onTap();
          },
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: TweenAnimationBuilder<Offset>(
              tween: Tween<Offset>(begin: Offset.zero, end: _nudge),
              duration: _pressed ? AppMotion.instant : AppMotion.standard,
              curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
              builder: (context, offset, child) => Transform.translate(
                offset: offset,
                child: child,
              ),
              child: AnimatedScale(
                scale: _pressed ? 0.88 : 1.0,
                duration: AppMotion.of(context, AppMotion.fast),
                curve: Curves.easeOutCubic,
                child: Center(
                  child: AnimatedBuilder(
                    animation: _iconPopController,
                    builder: (context, child) => Transform.scale(
                      scale: _iconPopController.value.clamp(0.78, 1.2),
                      child: child,
                    ),
                    child: widget.iconKey != null
                        ? AnimatedSwitcher(
                            duration: AppMotion.of(context, AppMotion.standard),
                            child: iconWidget,
                          )
                        : iconWidget,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pilot ikon Solar: ikon sumber di dock memakai gaya Linear.
SolarIconData _solarSourceIcon(MediaSource source) => switch (source) {
      MediaSource.samehadaku => SolarIcons.compassLinear,
      MediaSource.otakudesu => SolarIcons.tvLinear,
      MediaSource.sokuja => SolarIcons.boltLinear,
      MediaSource.belloreaper => SolarIcons.bookLinear,
    };

class _SourcePickerSheet extends ConsumerWidget {
  const _SourcePickerSheet({required this.onSelected});

  final ValueChanged<MediaSource> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(activeSourceProvider);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, bottomInset + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 4),
            child: Text(
              'Pilih Sumber',
              style: AppType.titleLg
                  .copyWith(color: AppColors.textPrimary, letterSpacing: -0.3),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(left: 2, bottom: 14),
            child: Text(
              'Ganti katalog anime atau komik secara instan.',
              style: TextStyle(
                  color: AppColors.textMuted, fontSize: AppType.bodySize),
            ),
          ),
          for (final src in MediaSource.values) ...[
            _SourceOptionTile(
              source: src,
              active: src == active,
              onTap: () => onSelected(src),
            ),
            if (src != MediaSource.values.last) const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}

class _SourceOptionTile extends StatelessWidget {
  const _SourceOptionTile({
    required this.source,
    required this.active,
    required this.onTap,
  });

  final MediaSource source;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? AppColors.surfaceActive : AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(
              color: active ? AppColors.borderStrong : AppColors.borderSubtle,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppColors.bgDeep,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: SolarIcon(_solarSourceIcon(source),
                    size: 19, color: AppColors.textPrimary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          source.label,
                          style: AppType.title
                              .copyWith(color: AppColors.textPrimary),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color:
                                Colors.white.withValues(alpha: AppAlpha.faint),
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                          ),
                          child: Text(
                            source.badge,
                            style: AppType.micro
                                .copyWith(color: AppColors.textMuted),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      source.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textDim,
                        fontSize: AppType.bodySize,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (active)
                const SolarIcon(SolarIcons.checkLinear,
                    color: Colors.white, size: 19)
              else
                const SolarIcon(SolarIcons.altArrowRightLinear,
                    color: AppColors.textDim, size: 19),
            ],
          ),
        ),
      ),
    );
  }
}
