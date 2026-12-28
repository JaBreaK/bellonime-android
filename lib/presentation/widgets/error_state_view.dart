import 'package:flutter/material.dart';
import 'package:icons_d2/icons_d2.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_tokens.dart';

class ErrorStateView extends StatelessWidget {
  const ErrorStateView({
    super.key,
    required this.title,
    this.message,
    this.icon = Icons.wifi_off_rounded,
    this.solarIcon,
    this.actionLabel = 'Coba lagi',
    this.onAction,
    this.compact = false,
  });

  final String title;
  final String? message;
  final IconData icon;
  final SolarIconData? solarIcon;
  final String actionLabel;
  final VoidCallback? onAction;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 24,
          vertical: compact ? 24 : 48,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: compact ? 44 : 56,
              height: compact ? 44 : 56,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.large),
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: solarIcon != null
                  ? SolarIcon(
                      solarIcon!,
                      color: AppColors.textMuted,
                      size: compact ? 22 : 26,
                    )
                  : Icon(
                      icon,
                      color: AppColors.textMuted,
                      size: compact ? 22 : 26,
                    ),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: compact ? 14 : 16,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
              ),
            ),
            if (message != null && message!.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: AppType.bodyLgSize,
                    height: 1.45,
                  ),
                ),
              ),
            ],
            if (onAction != null) ...[
              const SizedBox(height: 18),
              FilledButton(
                onPressed: onAction,
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: AppColors.bgDeep,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                  shape: const StadiumBorder(),
                  textStyle: AppType.bodyLgStrong,
                ),
                child: Text(actionLabel),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
