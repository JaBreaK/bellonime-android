import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';

class SegmentedTabItem {
  const SegmentedTabItem({
    required this.id,
    required this.label,
    this.dotColor,
    this.count,
  });

  final String id;
  final String label;
  final Color? dotColor;
  final int? count;
}

/// Tab bar 1-baris elegan; otomatis `Expanded` saat jumlah tab <= 4 agar proporsional.
class SegmentedTabBar extends StatelessWidget {
  const SegmentedTabBar({
    super.key,
    required this.items,
    required this.activeId,
    required this.onChanged,
    this.height = 40,
  });

  final List<SegmentedTabItem> items;
  final String activeId;
  final ValueChanged<String> onChanged;
  final double height;

  @override
  Widget build(BuildContext context) {
    final expand = items.length <= 4;

    return Container(
      height: height,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: expand
          ? Row(
              children: [
                for (final item in items)
                  Expanded(
                    child: _TabButton(
                      item: item,
                      active: item.id == activeId,
                      onTap: () => _handleTap(item.id),
                    ),
                  ),
              ],
            )
          : ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 2),
              itemBuilder: (context, index) {
                final item = items[index];
                return _TabButton(
                  item: item,
                  active: item.id == activeId,
                  onTap: () => _handleTap(item.id),
                  horizontalPadding: 14,
                );
              },
            ),
    );
  }

  void _handleTap(String id) {
    if (id == activeId) return;
    HapticFeedback.selectionClick();
    onChanged(id);
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.item,
    required this.active,
    required this.onTap,
    this.horizontalPadding = 6,
  });

  final SegmentedTabItem item;
  final bool active;
  final VoidCallback onTap;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        alignment: Alignment.center,
        padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
        decoration: BoxDecoration(
          color: active ? AppColors.surfaceActive : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: active
              ? Border.all(color: Colors.white.withValues(alpha: 0.1), width: 0.8)
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (active && item.dotColor != null) ...[
              Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  color: item.dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                item.count != null ? '${item.label} (${item.count})' : item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: active ? AppColors.textPrimary : AppColors.textMuted,
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  letterSpacing: -0.1,
                  fontFeatures: kTabularFigures,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
