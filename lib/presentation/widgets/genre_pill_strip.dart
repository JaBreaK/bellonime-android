import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_haptics.dart';
import 'pulse_skeleton.dart';
import '../../core/theme/app_tokens.dart';

class GenrePillItem {
  const GenrePillItem({required this.id, required this.label});

  final String id;
  final String label;
}

class GenrePillStrip extends StatelessWidget {
  const GenrePillStrip({
    super.key,
    required this.items,
    required this.activeId,
    required this.onSelected,
    this.allLabel = 'Semua',
    this.loading = false,
    this.horizontalPadding = 16,
  });

  final List<GenrePillItem> items;
  final String? activeId;
  final ValueChanged<String?> onSelected;
  final String allLabel;
  final bool loading;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    if (loading && items.isEmpty) {
      return SizedBox(
        // Area sentuh 48dp, visual pill tetap 32dp di tengah.
        height: 48,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          itemCount: 7,
          separatorBuilder: (_, __) => const SizedBox(width: 7),
          itemBuilder: (_, index) => Center(
            child: PulseSkeleton(
              width: 56.0 + (index % 3) * 18,
              height: 32,
              borderRadius:
                  const BorderRadius.all(Radius.circular(AppRadius.card)),
            ),
          ),
        ),
      );
    }

    if (items.isEmpty) return const SizedBox.shrink();

    return SizedBox(
      height: 48,
      child: ShaderMask(
        shaderCallback: (bounds) => const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          stops: [0.0, 0.03, 0.94, 1.0],
          colors: [
            Colors.transparent,
            Colors.white,
            Colors.white,
            Colors.transparent,
          ],
        ).createShader(bounds),
        blendMode: BlendMode.dstIn,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          itemCount: items.length + 1,
          separatorBuilder: (_, __) => const SizedBox(width: 7),
          itemBuilder: (context, index) {
            final isAll = index == 0;
            final id = isAll ? null : items[index - 1].id;
            final label = isAll ? allLabel : items[index - 1].label;
            final active = activeId == id;

            return Semantics(
              button: true,
              selected: active,
              label: label,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  AppHaptics.selection();
                  onSelected(active && !isAll ? null : id);
                },
                child: SizedBox(
                  height: 48,
                  child: Center(
                    child: ExcludeSemantics(
                      child: AnimatedContainer(
                        duration: AppMotion.of(context, AppMotion.fast),
                        height: 32,
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: active ? Colors.white : AppColors.surface,
                          borderRadius: BorderRadius.circular(AppRadius.card),
                          border: Border.all(
                            color:
                                active ? Colors.white : AppColors.borderSubtle,
                          ),
                        ),
                        child: Text(
                          label,
                          style: TextStyle(
                            color:
                                active ? AppColors.bgDeep : AppColors.textMuted,
                            fontSize: AppType.bodySize,
                            fontWeight:
                                active ? FontWeight.w600 : FontWeight.w400,
                            letterSpacing: -0.05,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
