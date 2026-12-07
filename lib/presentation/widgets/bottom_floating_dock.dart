import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/app_providers.dart';

const double kDockClearance = 96.0;

Future<void> showSourcePickerSheet(
  BuildContext context,
  WidgetRef ref, {
  ValueChanged<MediaSource>? onSelected,
}) async {
  HapticFeedback.selectionClick();
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => _SourcePickerSheet(
      onSelected: (src) async {
        await ref.read(activeSourceProvider.notifier).setSource(src);
        if (ctx.mounted) Navigator.of(ctx).pop();
        onSelected?.call(src);
      },
    ),
  );
}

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

    return IgnorePointer(
      ignoring: false,
      child: Container(
        padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 12),
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Container(
            height: 60,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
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
                      HapticFeedback.selectionClick();
                      onSelectBranch(0);
                    },
                  ),
                ),
                Expanded(
                  child: _DockItem(
                    icon: Icons.layers_outlined,
                    label: 'Sumber',
                    dotColor: activeSource.accentColor,
                    active: false,
                    onTap: () => showSourcePickerSheet(
                      context,
                      ref,
                      onSelected: (_) {
                        if (currentIndex != 0) onSelectBranch(0);
                      },
                    ),
                  ),
                ),
                Expanded(
                  child: _DockItem(
                    icon: Icons.search_rounded,
                    label: 'Cari',
                    active: false,
                    onTap: () {
                      HapticFeedback.selectionClick();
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
                      HapticFeedback.selectionClick();
                      onSelectBranch(1);
                    },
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

class _DockItem extends StatelessWidget {
  const _DockItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.dotColor,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: active ? Colors.white.withValues(alpha: 0.1) : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: active ? AppColors.textPrimary : AppColors.textMuted,
                ),
                if (dotColor != null)
                  Positioned(
                    top: -1,
                    right: -3,
                    child: Container(
                      width: 6.5,
                      height: 6.5,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.surfaceElevated, width: 1.1),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2.5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: active ? AppColors.textPrimary : AppColors.textDim,
                fontSize: 10.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                height: 1.1,
              ),
            ),
          ],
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
                child: Icon(source.icon, size: 19, color: source.accentColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: source.accentColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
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
