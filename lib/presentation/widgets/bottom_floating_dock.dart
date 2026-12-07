import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_haptics.dart';
import '../../providers/app_providers.dart';

const double kDockClearance = 96.0;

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

/// Floating capsule dock (`Beranda · Cari · Koleksi · Setelan`) + tombol floating
/// khusus Ganti Sumber di sisi kanan agar bisa pindah sumber kapan saja dengan 1 ketukan.
class BottomFloatingDock extends ConsumerWidget {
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
  Widget build(BuildContext context, WidgetRef ref) {
    final activeSource = ref.watch(activeSourceProvider);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(14, 0, 14, bottomInset + 12),
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Row(
          children: [
            Expanded(
              child: Container(
                height: 58,
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated.withValues(alpha: 0.96),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.55),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _DockItem(
                        icon: currentIndex == 0 ? Icons.home_rounded : Icons.home_outlined,
                        label: 'Beranda',
                        active: currentIndex == 0,
                        onTap: () {
                          AppHaptics.selection();
                          onSelectBranch(0);
                        },
                      ),
                    ),
                    Expanded(
                      child: _DockItem(
                        icon: Icons.search_rounded,
                        label: 'Cari',
                        active: false,
                        onTap: () {
                          AppHaptics.selection();
                          onOpenSearch();
                        },
                      ),
                    ),
                    Expanded(
                      child: _DockItem(
                        icon: currentIndex == 1
                            ? Icons.bookmark_rounded
                            : Icons.bookmark_border_rounded,
                        label: 'Koleksi',
                        active: currentIndex == 1,
                        onTap: () {
                          AppHaptics.selection();
                          onSelectBranch(1);
                        },
                      ),
                    ),
                    Expanded(
                      child: _DockItem(
                        icon: currentIndex == 2
                            ? Icons.settings_rounded
                            : Icons.settings_outlined,
                        label: 'Setelan',
                        active: currentIndex == 2,
                        onTap: () {
                          AppHaptics.selection();
                          onSelectBranch(2);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            _FloatingSourceButton(
              source: activeSource,
              onTap: () => showSourcePickerSheet(
                context,
                ref,
                onSelected: (_) {
                  if (currentIndex != 0) onSelectBranch(0);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FloatingSourceButton extends StatefulWidget {
  const _FloatingSourceButton({
    required this.source,
    required this.onTap,
  });

  final MediaSource source;
  final VoidCallback onTap;

  @override
  State<_FloatingSourceButton> createState() => _FloatingSourceButtonState();
}

class _FloatingSourceButtonState extends State<_FloatingSourceButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Ganti sumber (${widget.source.label})',
      child: GestureDetector(
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        behavior: HitTestBehavior.opaque,
        child: AnimatedScale(
          scale: _pressed ? 0.90 : 1.0,
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeOutCubic,
          child: Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated.withValues(alpha: 0.96),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.55),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  child: Icon(
                    widget.source.icon,
                    key: ValueKey(widget.source.id),
                    size: 21,
                    color: AppColors.textPrimary,
                  ),
                ),
                Positioned(
                  right: 10,
                  bottom: 10,
                  child: Container(
                    width: 17,
                    height: 17,
                    decoration: BoxDecoration(
                      color: AppColors.bgDeep,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.18),
                        width: 0.9,
                      ),
                    ),
                    child: const Icon(
                      Icons.swap_horiz_rounded,
                      size: 10.5,
                      color: AppColors.textSecondary,
                    ),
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

class _DockItem extends StatefulWidget {
  const _DockItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_DockItem> createState() => _DockItemState();
}

class _DockItemState extends State<_DockItem> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      behavior: HitTestBehavior.opaque,
      child: AnimatedScale(
        scale: _pressed ? 0.92 : 1.0,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: widget.active
                ? Colors.white.withValues(alpha: 0.11)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                widget.icon,
                size: 20,
                color: widget.active ? AppColors.textPrimary : AppColors.textMuted,
              ),
              const SizedBox(height: 2.5),
              Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: widget.active ? AppColors.textPrimary : AppColors.textDim,
                  fontSize: 10,
                  fontWeight: widget.active ? FontWeight.w600 : FontWeight.w500,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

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
          const Padding(
            padding: EdgeInsets.only(left: 2, bottom: 4),
            child: Text(
              'Pilih Sumber',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.3,
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(left: 2, bottom: 14),
            child: Text(
              'Ganti katalog anime atau komik secara instan.',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12.5),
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
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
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
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Icon(source.icon, size: 19, color: AppColors.textPrimary),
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
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            source.badge,
                            style: const TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 10,
                              fontWeight: FontWeight.w500,
                            ),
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
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (active)
                const Icon(Icons.check_rounded, color: Colors.white, size: 19)
              else
                const Icon(Icons.chevron_right_rounded, color: AppColors.textDim, size: 19),
            ],
          ),
        ),
      ),
    );
  }
}
