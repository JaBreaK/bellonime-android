import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_haptics.dart';
import '../../data/models/library_models.dart';
import '../../providers/app_providers.dart';
import 'poster_image.dart';
import 'top_banner.dart';

/// Kartu aksi cepat saat user menekan lama poster di Beranda atau Cari
/// (Bookmark instan tanpa keluar-masuk halaman detail).
Future<void> showQuickMediaSheet(
  BuildContext context,
  WidgetRef ref, {
  required String mediaId,
  required String title,
  required String poster,
  required MediaSource source,
  required VoidCallback onOpenDetail,
  String? subtitle,
  String? score,
}) async {
  if (mediaId.isEmpty) return;
  AppHaptics.medium();

  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (ctx) => Consumer(
      builder: (ctx, sheetRef, _) {
        final bookmarked = sheetRef
            .watch(bookmarksProvider)
            .any((b) => b.mediaId == mediaId && b.source == source);
        final bottomInset = MediaQuery.paddingOf(ctx).bottom;

        return Padding(
          padding: EdgeInsets.fromLTRB(18, 0, 18, bottomInset + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PosterImage(
                    url: poster,
                    width: 58,
                    height: 78,
                    memCacheWidth: 200,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          source.label,
                          style: const TextStyle(
                            color: Color(0xFF91919B),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            letterSpacing: -0.2,
                          ),
                        ),
                        if (subtitle != null && subtitle.trim().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            subtitle.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textDim,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        AppHaptics.selection();
                        Navigator.of(ctx).pop();
                        onOpenDetail();
                      },
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: const Text('Buka Detail'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textSecondary,
                        side: BorderSide(color: AppColors.borderMedium),
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () async {
                        AppHaptics.light();
                        final added = await sheetRef
                            .read(bookmarksProvider.notifier)
                            .toggle(
                              BookmarkItem(
                                mediaId: mediaId,
                                title: title,
                                poster: poster,
                                source: source,
                                score: score,
                                addedAt: DateTime.now().millisecondsSinceEpoch,
                              ),
                            );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (context.mounted) {
                          showTopRightBanner(
                            context,
                            message: added
                                ? 'Disimpan ke Koleksi'
                                : 'Dihapus dari Koleksi',
                            icon: added
                                ? Icons.bookmark_added_rounded
                                : Icons.bookmark_remove_outlined,
                          );
                        }
                      },
                      icon: Icon(
                        bookmarked
                            ? Icons.bookmark_remove_outlined
                            : Icons.bookmark_add_outlined,
                        size: 17,
                      ),
                      label: Text(bookmarked ? 'Hapus Simpan' : 'Simpan'),
                      style: FilledButton.styleFrom(
                        backgroundColor:
                            bookmarked ? AppColors.surfaceActive : Colors.white,
                        foregroundColor:
                            bookmarked ? Colors.white : AppColors.bgDeep,
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
}
