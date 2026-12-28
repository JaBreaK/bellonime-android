import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/desktop_platform.dart';
import '../../core/theme/app_tokens.dart';

OverlayEntry? _activeTopBannerEntry;
Timer? _activeTopBannerTimer;

void dismissTopRightBanner() {
  _activeTopBannerTimer?.cancel();
  _activeTopBannerTimer = null;
  final entry = _activeTopBannerEntry;
  _activeTopBannerEntry = null;
  if (entry != null && entry.mounted) {
    entry.remove();
  }
}

/// Tampilkan banner notifikasi ringkas di pojok KANAN ATAS layar (tidak menutupi dock bawah / subtitle).
void showTopRightBanner(
  BuildContext context, {
  required String message,
  IconData? icon,
  Color? accentColor,
  String? actionLabel,
  VoidCallback? onAction,
  Duration? duration,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  dismissTopRightBanner();

  final effectiveDuration = duration ??
      (actionLabel != null
          ? const Duration(seconds: 4)
          : const Duration(milliseconds: 2400));

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => _TopRightBannerOverlay(
      message: message,
      icon: icon,
      accentColor: accentColor,
      actionLabel: actionLabel,
      onAction: () {
        dismissTopRightBanner();
        onAction?.call();
      },
      onDismiss: dismissTopRightBanner,
    ),
  );

  _activeTopBannerEntry = entry;
  overlay.insert(entry);
  _activeTopBannerTimer = Timer(effectiveDuration, () {
    if (_activeTopBannerEntry == entry) {
      dismissTopRightBanner();
    }
  });
}

class _TopRightBannerOverlay extends StatefulWidget {
  const _TopRightBannerOverlay({
    required this.message,
    required this.onDismiss,
    this.icon,
    this.accentColor,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final IconData? icon;
  final Color? accentColor;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback onDismiss;

  @override
  State<_TopRightBannerOverlay> createState() => _TopRightBannerOverlayState();
}

class _TopRightBannerOverlayState extends State<_TopRightBannerOverlay>
    with SingleTickerProviderStateMixin {
  final Key _dismissKey = UniqueKey();

  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: AppMotion.of(context, AppMotion.standard),
  )..forward();

  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0.22, 0),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    final maxW = (MediaQuery.sizeOf(context).width - 28).clamp(200.0, 310.0);

    return Positioned(
      top: topInset + 10,
      right: 14,
      child: Material(
        color: Colors.transparent,
        child: SlideTransition(
          position: _slide,
          child: FadeTransition(
            opacity: _ctrl,
            child: Dismissible(
              key: _dismissKey,
              direction: DismissDirection.horizontal,
              onDismissed: (_) => widget.onDismiss(),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxW),
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    12,
                    9,
                    widget.actionLabel != null ? 8 : 12,
                    9,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated
                        .withValues(alpha: AppAlpha.surfaceScrim),
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    border: Border.all(
                      color: (widget.accentColor ?? Colors.white)
                          .withValues(alpha: AppAlpha.borderMedium),
                    ),
                    boxShadow: isWindowsPlatform
                        ? null
                        : [
                            BoxShadow(
                              color: Colors.black
                                  .withValues(alpha: AppAlpha.overlay),
                              blurRadius: 18,
                              offset: const Offset(0, 8),
                            ),
                          ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.icon != null) ...[
                        Icon(
                          widget.icon,
                          size: 16,
                          color: widget.accentColor ?? Colors.white,
                        ),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Text(
                          widget.message,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.body.copyWith(
                              color: AppColors.textPrimary, height: 1.3),
                        ),
                      ),
                      if (widget.actionLabel != null &&
                          widget.onAction != null) ...[
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: widget.onAction,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4.5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius:
                                  BorderRadius.circular(AppRadius.chip),
                            ),
                            child: Text(
                              widget.actionLabel!,
                              style: AppType.captionStrong
                                  .copyWith(color: AppColors.bgDeep),
                            ),
                          ),
                        ),
                      ],
                    ],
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
