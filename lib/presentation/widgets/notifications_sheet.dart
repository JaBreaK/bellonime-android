import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_constants.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_haptics.dart';
import '../../core/utils/app_updater.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/library_models.dart';
import '../../providers/app_providers.dart';
import 'poster_image.dart';
import 'top_banner.dart';
import 'update_dialog_sheet.dart';

Future<void> showNotificationsSheet(BuildContext context, WidgetRef ref) async {
  AppHaptics.selection();
  await ref.read(libraryRepositoryProvider).reloadFromDisk();
  ref.read(notificationsProvider.notifier).reload();
  if (!context.mounted) return;

  final parentContext = context;
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: AppColors.surfaceElevated,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) => _NotificationsSheetBody(parentContext: parentContext),
  );
}

class _NotificationsSheetBody extends ConsumerStatefulWidget {
  const _NotificationsSheetBody({required this.parentContext});

  final BuildContext parentContext;

  @override
  ConsumerState<_NotificationsSheetBody> createState() =>
      _NotificationsSheetBodyState();
}

class _NotificationsSheetBodyState
    extends ConsumerState<_NotificationsSheetBody> {
  bool _checking = false;

  Future<void> _runManualCheck() async {
    if (_checking) return;
    AppHaptics.selection();
    setState(() => _checking = true);

    final settings = ref.read(appSettingsProvider);
    final service = ref.read(notificationServiceProvider);
    if (settings.notificationsEnabled) {
      final hasPerm = await service.hasPermission();
      if (!hasPerm) {
        await service.requestPermission();
      }
      await service.scheduleBackgroundChecks(true);
    }

    final found = await service.checkAllUpdates(
      bookmarks: ref.read(bookmarksProvider),
      animeRepo: ref.read(animeRepositoryProvider),
      mangaRepo: ref.read(mangaRepositoryProvider),
      updater: ref.read(appUpdaterProvider),
      notifyPhone: settings.notificationsEnabled,
      forceAppUpdateCheck: true,
      forceBookmarkCheck: true,
      allowWebViewFallback: true,
    );

    if (found.isNotEmpty) {
      await ref.read(notificationsProvider.notifier).addNew(found);
    }

    if (!mounted) return;
    setState(() => _checking = false);

    if (widget.parentContext.mounted) {
      showTopRightBanner(
        widget.parentContext,
        message: found.isNotEmpty
            ? '${found.length} notifikasi baru ditemukan'
            : 'Semua bookmark & aplikasi sudah terbaru',
        icon: found.isNotEmpty
            ? Icons.notifications_active_outlined
            : Icons.check_circle_outline_rounded,
        accentColor: found.isNotEmpty ? Colors.white : AppColors.emerald,
      );
    }
  }

  Future<void> _onTapItem(AppNotificationItem item) async {
    AppHaptics.light();
    await ref.read(notificationsProvider.notifier).markRead(item.id);
    if (mounted) Navigator.of(context).pop();
    if (!widget.parentContext.mounted) return;

    if (item.type == 'appUpdate') {
      final res =
          await ref.read(appUpdaterProvider).checkForUpdate(force: true);
      if (!widget.parentContext.mounted) return;
      if (res.status == UpdateCheckStatus.available && res.update != null) {
        await showUpdateBottomSheet(
          widget.parentContext,
          ref,
          res.update!,
          showSkipAction: false,
        );
      } else {
        showTopRightBanner(
          widget.parentContext,
          message: 'BelloNime sudah versi terbaru (v${AppConstants.appVersion})',
          icon: Icons.check_circle_outline_rounded,
          accentColor: AppColors.emerald,
        );
      }
      return;
    }

    if (item.type == 'chapter') {
      if (item.entryId != null && item.entryId!.isNotEmpty) {
        widget.parentContext.push(
          AppRoutes.mangaRead(
            item.entryId!,
            mangaId: item.seriesId,
            poster: item.poster,
          ),
        );
      } else if (item.seriesId.isNotEmpty) {
        widget.parentContext.push(
          AppRoutes.mangaDetail(item.seriesId, poster: item.poster),
        );
      }
      return;
    }

    final src = item.source;
    if (src != null) {
      if (item.entryId != null && item.entryId!.isNotEmpty) {
        widget.parentContext.push(
          AppRoutes.animeWatch(src, item.entryId!, poster: item.poster),
        );
      } else if (item.seriesId.isNotEmpty) {
        widget.parentContext.push(
          AppRoutes.animeDetail(src, item.seriesId, poster: item.poster),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(notificationsProvider);
    final unreadCount = items.where((e) => !e.read).length;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.76;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'Notifikasi',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.35,
                  ),
                ),
                if (unreadCount > 0) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2.5),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      '$unreadCount baru',
                      style: const TextStyle(
                        color: AppColors.bgDeep,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: kTabularFigures,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                _SheetActionPill(
                  icon: Icons.refresh_rounded,
                  label: 'Cek',
                  loading: _checking,
                  onTap: _checking ? null : _runManualCheck,
                ),
                if (unreadCount > 0) ...[
                  const SizedBox(width: 6),
                  _SheetActionPill(
                    icon: Icons.done_all_rounded,
                    label: 'Baca',
                    onTap: () {
                      AppHaptics.selection();
                      ref.read(notificationsProvider.notifier).markAllRead();
                    },
                  ),
                ],
                if (items.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  IconButton(
                    onPressed: () {
                      AppHaptics.medium();
                      ref.read(notificationsProvider.notifier).clear();
                    },
                    tooltip: 'Hapus semua',
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: AppColors.textMuted,
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.surface,
                      side: BorderSide(color: AppColors.borderSubtle),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                      minimumSize: const Size(32, 32),
                      padding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 14),
            if (items.isEmpty)
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: const Icon(
                        Icons.notifications_none_rounded,
                        size: 22,
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Belum ada notifikasi',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 5),
                    const Text(
                      'Episode baru anime/komik yang di-bookmark dan info update aplikasi akan muncul di sini.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Color(0xFF91919B),
                        fontSize: 12,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: _checking ? null : _runManualCheck,
                      icon: _checking
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: AppColors.bgDeep,
                              ),
                            )
                          : const Icon(Icons.refresh_rounded, size: 16),
                      label: Text(_checking ? 'Memeriksa...' : 'Periksa Sekarang'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: AppColors.bgDeep,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, index) {
                    final item = items[index];
                    return _NotificationTile(
                      item: item,
                      onTap: () => _onTapItem(item),
                      onDismiss: () {
                        AppHaptics.selection();
                        ref.read(notificationsProvider.notifier).remove(item.id);
                      },
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SheetActionPill extends StatelessWidget {
  const _SheetActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.loading = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: AppColors.borderSubtle),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading)
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.7,
                    color: Colors.white,
                  ),
                )
              else
                Icon(icon, size: 14, color: AppColors.textSecondary),
              const SizedBox(width: 5),
              Text(
                label,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  const _NotificationTile({
    required this.item,
    required this.onTap,
    required this.onDismiss,
  });

  final AppNotificationItem item;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  String get _categoryLabel {
    if (item.type == 'appUpdate') return 'Update Aplikasi';
    return item.source?.label ?? (item.type == 'chapter' ? 'Belloreaper' : 'Anime');
  }

  IconData get _leadingIcon {
    if (item.type == 'appUpdate') return Icons.system_update_rounded;
    if (item.type == 'chapter') return Icons.menu_book_rounded;
    return Icons.play_circle_outline_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final unread = !item.read;
    return Material(
      color: unread ? AppColors.surfaceActive : AppColors.surface,
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(13),
        child: Container(
          padding: const EdgeInsets.fromLTRB(11, 10, 6, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: unread ? AppColors.borderStrong : AppColors.borderSubtle,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (item.poster.isNotEmpty)
                PosterImage(
                  url: item.poster,
                  width: 40,
                  height: 54,
                  memCacheWidth: 160,
                  borderRadius: BorderRadius.circular(8),
                )
              else
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Icon(
                    _leadingIcon,
                    size: 19,
                    color: unread ? Colors.white : AppColors.textSecondary,
                  ),
                ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          _categoryLabel,
                          style: const TextStyle(
                            color: Color(0xFF91919B),
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (item.createdAt > 0) ...[
                          const SizedBox(width: 5),
                          Text(
                            '· ${formatRelativeTimeId(item.createdAt)}',
                            style: const TextStyle(
                              color: AppColors.textDim,
                              fontSize: 11,
                              fontFeatures: kTabularFigures,
                            ),
                          ),
                        ],
                        if (unread) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5.5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: const Text(
                              'Baru',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3.5),
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: unread
                            ? AppColors.textPrimary
                            : AppColors.textSecondary,
                        fontSize: 13.5,
                        fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
                        letterSpacing: -0.15,
                      ),
                    ),
                    if (item.body.isNotEmpty) ...[
                      const SizedBox(height: 2.5),
                      Text(
                        item.body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF91919B),
                          fontSize: 12,
                          height: 1.38,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                onPressed: onDismiss,
                icon: const Icon(Icons.close_rounded, size: 15),
                color: AppColors.textDim,
                tooltip: 'Hapus notifikasi',
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                padding: EdgeInsets.zero,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
