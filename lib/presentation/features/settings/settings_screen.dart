import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/app_haptics.dart';
import '../../../core/utils/app_updater.dart';
import '../../../core/utils/formatters.dart';
import '../../../data/models/settings_models.dart';
import '../../../providers/app_providers.dart';
import '../../widgets/ambient_glow_header.dart';
import '../../widgets/bottom_floating_dock.dart';
import '../../widgets/top_banner.dart';
import '../../widgets/update_dialog_sheet.dart';
import '../../../core/theme/app_tokens.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  int _coverCacheBytes = 0;
  int _readerCacheBytes = 0;
  bool _loadingCache = true;
  bool _clearingCache = false;

  bool _checkingUpdate = false;
  bool _upToDateConfirmed = false;

  @override
  void initState() {
    super.initState();
    _measureCache();
  }

  Future<int> _dirSize(Directory dir) async {
    try {
      if (!await dir.exists()) return 0;
      var total = 0;
      await for (final entity
          in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          total += await entity.length();
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  Future<void> _measureCache() async {
    if (mounted) setState(() => _loadingCache = true);
    try {
      final tempDir = await getTemporaryDirectory();
      final coverBytes =
          await _dirSize(Directory('${tempDir.path}/$kCoverCacheKey'));
      final readerBytes =
          await _dirSize(Directory('${tempDir.path}/$kReaderCacheKey'));
      if (!mounted) return;
      setState(() {
        _coverCacheBytes = coverBytes;
        _readerCacheBytes = readerBytes;
        _loadingCache = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingCache = false);
    }
  }

  Future<void> _clearImageCache() async {
    AppHaptics.medium();
    setState(() => _clearingCache = true);
    try {
      await Future.wait([
        coverCacheManager.emptyCache(),
        readerCacheManager.emptyCache(),
      ]);
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    await _measureCache();
    if (!mounted) return;
    setState(() => _clearingCache = false);
    _showToast('Cache gambar berhasil dibersihkan');
  }

  Future<void> _checkForUpdateManual() async {
    if (_checkingUpdate) return;
    AppHaptics.selection();
    setState(() {
      _checkingUpdate = true;
      _upToDateConfirmed = false;
    });
    final res = await ref.read(appUpdaterProvider).checkForUpdate(force: true);
    if (!mounted) return;
    setState(() => _checkingUpdate = false);

    if (res.status == UpdateCheckStatus.available && res.update != null) {
      await showUpdateBottomSheet(
        context,
        ref,
        res.update!,
        showSkipAction: false,
      );
    } else if (res.status == UpdateCheckStatus.upToDate) {
      setState(() => _upToDateConfirmed = true);
      _showToast('BelloNime sudah versi terbaru (v${AppConstants.appVersion})');
    } else {
      _showToast(res.errorMessage ?? 'Gagal memeriksa pembaruan');
    }
  }

  void _showToast(String message) {
    showTopRightBanner(
      context,
      message: message,
      icon: Icons.check_circle_outline_rounded,
    );
  }

  Future<void> _openDefaultSourcePicker(MediaSource? current) async {
    AppHaptics.selection();
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (ctx) {
        final bottomInset = MediaQuery.paddingOf(ctx).bottom;
        return Padding(
          padding: EdgeInsets.fromLTRB(18, 0, 18, bottomInset + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Sumber Default',
                style: AppType.titleLg.copyWith(color: AppColors.textPrimary),
              ),
              const SizedBox(height: 4),
              const Text(
                'Dipakai saat aplikasi pertama kali dibuka.',
                style: TextStyle(
                    color: AppColors.textMuted, fontSize: AppType.bodySize),
              ),
              const SizedBox(height: 14),
              _SheetOptionTile(
                title: 'Terakhir dibuka',
                subtitle: 'Otomatis ikuti sumber sesi sebelumnya',
                selected: current == null,
                onTap: () {
                  AppHaptics.selection();
                  ref.read(appSettingsProvider.notifier).setDefaultSource(null);
                  Navigator.of(ctx).pop();
                },
              ),
              const SizedBox(height: 8),
              for (final src in MediaSource.values) ...[
                _SheetOptionTile(
                  title: src.label,
                  subtitle: src.description,
                  icon: src.icon,
                  selected: current == src,
                  onTap: () {
                    AppHaptics.selection();
                    ref
                        .read(appSettingsProvider.notifier)
                        .setDefaultSource(src);
                    Navigator.of(ctx).pop();
                  },
                ),
                if (src != MediaSource.values.last) const SizedBox(height: 8),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _openBackupSheet() async {
    AppHaptics.selection();
    final json = ref.read(libraryRepositoryProvider).exportBackupJson();
    final bmCount = ref.read(bookmarksProvider).length;
    final histCount = ref.read(historyProvider).length;

    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final bottomInset = MediaQuery.paddingOf(ctx).bottom;
        return Padding(
          padding: EdgeInsets.fromLTRB(18, 0, 18, bottomInset + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Backup Koleksi (JSON)',
                style: AppType.titleLg.copyWith(color: AppColors.textPrimary),
              ),
              const SizedBox(height: 4),
              Text(
                'Berisi $bmCount bookmark & $histCount riwayat. Simpan agar data aman saat update APK.',
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: AppType.bodySize,
                  fontFeatures: kTabularFigures,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 150),
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: AppColors.bgDeep,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    json,
                    style: const TextStyle(
                      color: AppColors.textMuted,
                      fontSize: AppType.microSize,
                      fontFamily: 'monospace',
                      height: 1.4,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        AppHaptics.selection();
                        Share.share(json, subject: 'BelloNime Backup Koleksi');
                      },
                      icon: const Icon(Icons.share_outlined, size: 17),
                      label: const Text('Bagikan'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(color: AppColors.borderMedium),
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.card),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () async {
                        AppHaptics.light();
                        await Clipboard.setData(ClipboardData(text: json));
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (mounted) {
                          _showToast('JSON backup disalin ke clipboard');
                        }
                      },
                      icon: const Icon(Icons.copy_rounded, size: 17),
                      label: const Text('Salin JSON'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: AppColors.bgDeep,
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.card),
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
    );
  }

  Future<void> _openRestoreSheet() async {
    AppHaptics.selection();
    final controller = TextEditingController();
    var mergeMode = true;
    String? errorMsg;

    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final bottomInset = MediaQuery.viewInsetsOf(ctx).bottom +
                MediaQuery.paddingOf(ctx).bottom;
            return Padding(
              padding: EdgeInsets.fromLTRB(18, 0, 18, bottomInset + 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Restore Koleksi (JSON)',
                          style: AppType.titleLg
                              .copyWith(color: AppColors.textPrimary),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          final data =
                              await Clipboard.getData(Clipboard.kTextPlain);
                          final text = data?.text?.trim() ?? '';
                          if (text.isNotEmpty) {
                            controller.text = text;
                            setSheetState(() => errorMsg = null);
                          }
                        },
                        icon: const Icon(Icons.content_paste_rounded, size: 15),
                        label: const Text('Tempel',
                            style: TextStyle(fontSize: AppType.bodySize)),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      color: AppColors.bgDeep,
                      borderRadius: BorderRadius.circular(AppRadius.card),
                      border: Border.all(
                        color: errorMsg != null
                            ? AppColors.danger
                                .withValues(alpha: AppAlpha.strong)
                            : AppColors.borderSubtle,
                      ),
                    ),
                    child: TextField(
                      controller: controller,
                      maxLines: 5,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: AppType.captionSize,
                        fontFamily: 'monospace',
                      ),
                      cursorColor: Colors.white,
                      decoration: const InputDecoration(
                        hintText:
                            'Tempel teks JSON backup BelloNime di sini...',
                        hintStyle: TextStyle(
                            color: AppColors.textDim,
                            fontSize: AppType.bodySize),
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.all(12),
                      ),
                      onChanged: (_) {
                        if (errorMsg != null) {
                          setSheetState(() => errorMsg = null);
                        }
                      },
                    ),
                  ),
                  if (errorMsg != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      errorMsg!,
                      style: const TextStyle(
                          color: AppColors.danger,
                          fontSize: AppType.captionSize),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Text(
                        'Mode:',
                        style: TextStyle(
                            color: AppColors.textMuted,
                            fontSize: AppType.bodySize),
                      ),
                      const SizedBox(width: 10),
                      _InlineChoicePills<bool>(
                        value: mergeMode,
                        options: const [
                          (value: true, label: 'Gabungkan'),
                          (value: false, label: 'Timpa'),
                        ],
                        onChanged: (v) => setSheetState(() => mergeMode = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () async {
                        final raw = controller.text.trim();
                        if (raw.isEmpty) {
                          setSheetState(() =>
                              errorMsg = 'Masukkan teks JSON terlebih dahulu.');
                          return;
                        }
                        try {
                          final result = await ref
                              .read(libraryRepositoryProvider)
                              .importBackupJson(raw, merge: mergeMode);
                          ref.read(bookmarksProvider.notifier).reload();
                          ref.read(historyProvider.notifier).reload();
                          ref.read(entryProgressProvider.notifier).reload();
                          AppHaptics.medium();
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          if (mounted) {
                            _showToast(
                              'Dipulihkan: ${result.bookmarks} bookmark & ${result.history} riwayat',
                            );
                          }
                        } catch (_) {
                          setSheetState(
                            () => errorMsg = 'Format JSON backup tidak valid.',
                          );
                        }
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: AppColors.bgDeep,
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.card),
                        ),
                        textStyle: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      child: const Text('Pulihkan Koleksi'),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    controller.dispose();
  }

  Future<void> _confirmAction({
    required String title,
    required String message,
    required String confirmLabel,
    required Future<void> Function() onConfirm,
  }) async {
    AppHaptics.selection();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.large),
          side: BorderSide(color: AppColors.borderSubtle),
        ),
        title: Text(
          title,
          style: AppType.titleLg.copyWith(color: AppColors.textPrimary),
        ),
        content: Text(
          message,
          style: const TextStyle(
              color: AppColors.textMuted,
              fontSize: AppType.bodyLgSize,
              height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal',
                style: TextStyle(color: AppColors.textMuted)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: AppColors.bgDeep,
              shape: const StadiumBorder(),
            ),
            child: Text(
              confirmLabel,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    if (ok == true) {
      AppHaptics.medium();
      await onConfirm();
    }
  }

  String _normalizePreferredQuality(String raw) {
    final q = raw.trim().toLowerCase();
    return switch (q) {
      'auto' => 'auto',
      '4k' || '1080p' => '1080p',
      '720p' => '720p',
      '480p' || '360p' => '480p',
      _ => '1080p',
    };
  }

  String _qualitySubtitle(String normalized) => switch (normalized) {
        '1080p' => 'Samehadaku & Sokuja 1080p · Otakudesu otomatis 720p',
        '720p' => 'Resolusi 720p · seimbang tajam & lancar',
        '480p' => 'Resolusi 480p · hemat kuota & cepat dimuat',
        _ => 'Pilih jalur server tercepat secara otomatis',
      };

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final activeSource = ref.watch(activeSourceProvider);
    final historyCount = ref.watch(historyProvider).length;
    final recentCount = ref.watch(recentSearchesProvider).length;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final totalCache = _coverCacheBytes + _readerCacheBytes;
    final selectedQuality =
        _normalizePreferredQuality(settings.preferredQuality);

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AmbientGlowHeader(
              accentColor: activeSource.accentColor,
              enabled: settings.ambientGlowEnabled,
              height: 190,
              intensity: 0.08,
            ),
          ),
          CustomScrollView(
            slivers: [
              SliverAppBar(
                pinned: true,
                automaticallyImplyLeading: false,
                backgroundColor:
                    AppColors.bg.withValues(alpha: AppAlpha.surfaceScrim),
                surfaceTintColor: Colors.transparent,
                titleSpacing: 16,
                title: Text(
                  'Setelan',
                  style: AppType.display.copyWith(
                      color: AppColors.textPrimary, letterSpacing: -0.5),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                    16, 8, 16, bottomInset + kDockClearance),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    const _SectionHeader(label: 'Tampilan & Navigasi'),
                    _SettingsGroup(
                      children: [
                        _SettingRow(
                          icon: Icons.home_work_outlined,
                          title: 'Halaman Awal',
                          subtitle: 'Layar pertama saat dibuka',
                          trailing: _InlineChoicePills<StartPage>(
                            value: settings.startPage,
                            options: const [
                              (value: StartPage.portal, label: 'Portal'),
                              (value: StartPage.home, label: 'Beranda'),
                            ],
                            onChanged: (v) {
                              AppHaptics.selection();
                              notifier.setStartPage(v);
                            },
                          ),
                        ),
                        _SettingRow(
                          icon: Icons.layers_outlined,
                          title: 'Sumber Default',
                          subtitle: settings.defaultSource?.label ??
                              'Terakhir dibuka',
                          onTap: () =>
                              _openDefaultSourcePicker(settings.defaultSource),
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            size: 19,
                            color: AppColors.textDim,
                          ),
                        ),
                        _SettingRow(
                          icon: Icons.grid_view_rounded,
                          title: 'Kolom Grid Poster',
                          subtitle: 'Jumlah kolom katalog',
                          trailing: _InlineChoicePills<GridDensity>(
                            value: settings.gridDensity,
                            options: const [
                              (value: GridDensity.auto, label: 'Auto'),
                              (value: GridDensity.two, label: '2'),
                              (value: GridDensity.three, label: '3'),
                            ],
                            onChanged: (v) {
                              AppHaptics.selection();
                              notifier.setGridDensity(v);
                            },
                          ),
                        ),
                        _SettingSwitchRow(
                          icon: Icons.auto_awesome_outlined,
                          title: 'Nuansa Aksen Sumber',
                          subtitle: 'Gradasi lembut sesuai sumber aktif',
                          value: settings.ambientGlowEnabled,
                          onChanged: (v) {
                            AppHaptics.selection();
                            notifier.setAmbientGlowEnabled(v);
                          },
                        ),
                        _SettingSwitchRow(
                          icon: Icons.vibration_rounded,
                          title: 'Efek Getar (Haptic)',
                          subtitle: 'Umpan balik halus saat mengetuk',
                          value: settings.hapticsEnabled,
                          onChanged: (v) async {
                            await notifier.setHapticsEnabled(v);
                            if (v) AppHaptics.light();
                          },
                          isLast: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    const _SectionHeader(label: 'Player & Reader'),
                    _SettingsGroup(
                      children: [
                        _SettingSegmentedRow<String>(
                          icon: Icons.high_quality_outlined,
                          title: 'Kualitas Video Default',
                          subtitle: _qualitySubtitle(selectedQuality),
                          value: selectedQuality,
                          options: const [
                            (value: 'auto', label: 'Auto'),
                            (value: '1080p', label: '1080p'),
                            (value: '720p', label: '720p'),
                            (value: '480p', label: '480p'),
                          ],
                          onChanged: (v) {
                            AppHaptics.selection();
                            notifier.setPreferredQuality(v);
                          },
                        ),
                        _SettingSwitchRow(
                          icon: Icons.light_mode_outlined,
                          title: 'Layar Tetap Menyala',
                          subtitle: 'Cegah layar mati saat nonton & baca',
                          value: settings.wakelockEnabled,
                          onChanged: (v) {
                            AppHaptics.selection();
                            notifier.setWakelockEnabled(v);
                          },
                        ),
                        _SettingSwitchRow(
                          icon: Icons.shield_outlined,
                          title: 'Blokir Popup & Iklan',
                          subtitle: 'Cegah redirect iklan di pemutar video',
                          value: settings.adBlockEnabled,
                          onChanged: (v) {
                            AppHaptics.selection();
                            notifier.setAdBlockEnabled(v);
                          },
                          isLast: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    const _SectionHeader(label: 'Penyimpanan & Backup'),
                    _SettingsGroup(
                      children: [
                        _SettingRow(
                          icon: Icons.cleaning_services_outlined,
                          title: 'Cache Gambar',
                          subtitle: _loadingCache
                              ? 'Menghitung ukuran cache...'
                              : 'Cover ${formatBytes(_coverCacheBytes)} · Reader ${formatBytes(_readerCacheBytes)}',
                          onTap: _loadingCache ? null : _measureCache,
                          trailing: _clearingCache
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : OutlinedButton(
                                  onPressed:
                                      totalCache > 0 ? _clearImageCache : null,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    disabledForegroundColor: AppColors.textDim,
                                    side: BorderSide(
                                      color: totalCache > 0
                                          ? AppColors.borderMedium
                                          : AppColors.borderSubtle,
                                    ),
                                    shape: const StadiumBorder(),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 0,
                                    ),
                                    minimumSize: const Size(0, 30),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: Text(
                                    totalCache > 0
                                        ? formatBytes(totalCache)
                                        : 'Bersih',
                                    style: AppType.caption.copyWith(
                                        fontFeatures: kTabularFigures),
                                  ),
                                ),
                        ),
                        _SettingRow(
                          icon: Icons.upload_outlined,
                          title: 'Backup Koleksi (JSON)',
                          subtitle: 'Salin atau bagikan bookmark & riwayat',
                          onTap: _openBackupSheet,
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            size: 19,
                            color: AppColors.textDim,
                          ),
                        ),
                        _SettingRow(
                          icon: Icons.download_outlined,
                          title: 'Restore Koleksi (JSON)',
                          subtitle: 'Pulihkan data setelah update APK',
                          onTap: _openRestoreSheet,
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            size: 19,
                            color: AppColors.textDim,
                          ),
                        ),
                        _SettingRow(
                          icon: Icons.manage_search_rounded,
                          title: 'Hapus Riwayat Pencarian',
                          subtitle: recentCount > 0
                              ? '$recentCount kata kunci tersimpan'
                              : 'Sudah kosong',
                          onTap: recentCount > 0
                              ? () => _confirmAction(
                                    title: 'Hapus riwayat pencarian?',
                                    message:
                                        'Semua $recentCount kata kunci pencarian terakhir akan dihapus.',
                                    confirmLabel: 'Hapus',
                                    onConfirm: () async {
                                      await ref
                                          .read(recentSearchesProvider.notifier)
                                          .clear();
                                      if (mounted) {
                                        _showToast('Riwayat pencarian dihapus');
                                      }
                                    },
                                  )
                              : null,
                        ),
                        _SettingRow(
                          icon: Icons.delete_sweep_outlined,
                          title: 'Hapus Semua Riwayat',
                          subtitle: historyCount > 0
                              ? '$historyCount entri tontonan & bacaan'
                              : 'Sudah kosong',
                          titleColor: historyCount > 0
                              ? AppColors.danger
                              : AppColors.textDim,
                          onTap: historyCount > 0
                              ? () => _confirmAction(
                                    title: 'Hapus semua riwayat?',
                                    message:
                                        'Semua $historyCount riwayat tontonan & bacaan (termasuk posisi halaman manga) akan dihapus. Bookmark tetap aman.',
                                    confirmLabel: 'Hapus semua',
                                    onConfirm: () async {
                                      await ref
                                          .read(historyProvider.notifier)
                                          .clear();
                                      if (mounted) {
                                        _showToast('Semua riwayat dihapus');
                                      }
                                    },
                                  )
                              : null,
                          isLast: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    const _SectionHeader(label: 'Aplikasi & Tentang'),
                    _SettingsGroup(
                      children: [
                        _SettingRow(
                          icon: Icons.explore_outlined,
                          title: 'Buka Portal Sumber',
                          subtitle: 'Kembali ke layar sambutan BelloNime',
                          onTap: () {
                            AppHaptics.selection();
                            context.go('/');
                          },
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            size: 19,
                            color: AppColors.textDim,
                          ),
                        ),
                        _SettingSwitchRow(
                          icon: Icons.notifications_active_outlined,
                          title: 'Notifikasi HP',
                          subtitle:
                              'Episode baru bookmark & pembaruan aplikasi',
                          value: settings.notificationsEnabled,
                          onChanged: (v) async {
                            AppHaptics.selection();
                            final service =
                                ref.read(notificationServiceProvider);
                            if (v) {
                              final granted = await service.requestPermission();
                              if (!mounted) return;
                              if (!granted) {
                                // Izin ditolak: switch tetap mati dan cek
                                // latar tidak dijadwalkan, jangan pura-pura aktif.
                                _showToast(
                                  'Izin notifikasi ditolak. Aktifkan dulu di setelan HP, lalu nyalakan lagi di sini',
                                );
                                return;
                              }
                              await notifier.setNotificationsEnabled(true);
                              await service.scheduleBackgroundChecks(true);
                              if (!mounted) return;
                              _showToast('Notifikasi HP aktif');
                            } else {
                              await notifier.setNotificationsEnabled(false);
                              await service.scheduleBackgroundChecks(false);
                            }
                          },
                        ),
                        _SettingSwitchRow(
                          icon: Icons.system_update_outlined,
                          title: 'Cek Pembaruan Otomatis',
                          subtitle: 'Periksa versi baru saat aplikasi dibuka',
                          value: settings.autoCheckUpdates,
                          onChanged: (v) {
                            AppHaptics.selection();
                            notifier.setAutoCheckUpdates(v);
                          },
                        ),
                        _SettingRow(
                          icon: Icons.history_edu_rounded,
                          title: 'Catatan Perubahan',
                          subtitle: 'Lihat fitur baru & perbaikan tiap versi',
                          onTap: () => showChangelogBottomSheet(context),
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            size: 19,
                            color: AppColors.textDim,
                          ),
                        ),
                        _SettingRow(
                          icon: Icons.info_outline_rounded,
                          title: 'Versi Aplikasi',
                          subtitle:
                              'BelloNime v${AppConstants.appVersion} (build ${AppConstants.appBuildNumber})',
                          onTap: _checkingUpdate ? null : _checkForUpdateManual,
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceElevated,
                              borderRadius:
                                  BorderRadius.circular(AppRadius.card),
                              border: Border.all(color: AppColors.borderSubtle),
                            ),
                            child: _checkingUpdate
                                ? const SizedBox(
                                    width: 12,
                                    height: 12,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.6,
                                      color: Colors.white,
                                    ),
                                  )
                                : _upToDateConfirmed
                                    ? Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.check_rounded,
                                            size: 12.5,
                                            color: AppColors.emerald,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            'Terbaru',
                                            style: AppType.captionStrong
                                                .copyWith(
                                                    color: AppColors.emerald),
                                          ),
                                        ],
                                      )
                                    : Text(
                                        'Cek Update',
                                        style: AppType.caption.copyWith(
                                            color: AppColors.textSecondary),
                                      ),
                          ),
                          isLast: true,
                        ),
                      ],
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(6, 14, 6, 0),
                      child: SelectableText(
                        SolarAttribution.text,
                        style: TextStyle(
                          color: AppColors.textDim,
                          fontSize: AppType.captionSize,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 6, bottom: 9),
      child: Text(
        label.toUpperCase(),
        style: AppType.captionStrong.copyWith(
            color: AppColors.textMuted.withValues(alpha: AppAlpha.scrim),
            letterSpacing: 0.75),
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.large),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

class _SettingIconBadge extends StatelessWidget {
  const _SettingIconBadge({
    required this.icon,
    this.color,
  });

  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(AppRadius.chip),
        border:
            Border.all(color: Colors.white.withValues(alpha: AppAlpha.faint)),
      ),
      child: Icon(icon, size: 16.5, color: color ?? AppColors.textSecondary),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.titleColor,
    this.isLast = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? titleColor;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final child = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: BoxDecoration(
        border: isLast
            ? null
            : Border(
                bottom: BorderSide(
                    color: Colors.white.withValues(alpha: AppAlpha.faint)),
              ),
      ),
      child: Row(
        children: [
          _SettingIconBadge(icon: icon, color: titleColor),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.title.copyWith(
                      color: titleColor ?? AppColors.textPrimary,
                      letterSpacing: -0.15,
                      height: 1.25),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2.5),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.body.copyWith(
                        color: AppColors.textDim,
                        height: 1.35,
                        fontFeatures: kTabularFigures),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 10),
            trailing!,
          ],
        ],
      ),
    );

    if (onTap == null) return child;
    return Material(
      color: Colors.transparent,
      child: InkWell(onTap: onTap, child: child),
    );
  }
}

class _SettingSegmentedRow<T> extends StatelessWidget {
  const _SettingSegmentedRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final T value;
  final List<({T value, String label})> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
      decoration: BoxDecoration(
        border: Border(
          bottom:
              BorderSide(color: Colors.white.withValues(alpha: AppAlpha.faint)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _SettingIconBadge(icon: icon),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.title.copyWith(
                          color: AppColors.textPrimary,
                          letterSpacing: -0.15,
                          height: 1.25),
                    ),
                    const SizedBox(height: 2.5),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.body.copyWith(
                          color: AppColors.textDim,
                          height: 1.35,
                          fontFeatures: kTabularFigures),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: AppColors.bgDeep,
              borderRadius: BorderRadius.circular(AppRadius.card),
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Row(
              children: [
                for (final opt in options)
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        if (opt.value != value) onChanged(opt.value);
                      },
                      behavior: HitTestBehavior.opaque,
                      child: AnimatedContainer(
                        duration: AppMotion.of(context, AppMotion.fast),
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        decoration: BoxDecoration(
                          color: opt.value == value
                              ? Colors.white
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(AppRadius.chip),
                        ),
                        child: Text(
                          opt.label,
                          style: TextStyle(
                            color: opt.value == value
                                ? AppColors.bgDeep
                                : AppColors.textMuted,
                            fontSize: AppType.bodySize,
                            fontWeight: opt.value == value
                                ? FontWeight.w600
                                : FontWeight.w400,
                            fontFeatures: kTabularFigures,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingSwitchRow extends StatelessWidget {
  const _SettingSwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.isLast = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    return _SettingRow(
      icon: icon,
      title: title,
      subtitle: subtitle,
      isLast: isLast,
      onTap: () => onChanged(!value),
      trailing: Transform.scale(
        scale: 0.84,
        alignment: Alignment.centerRight,
        child: SizedBox(
          height: 28,
          child: Switch(
            value: value,
            onChanged: onChanged,
            thumbColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? AppColors.bgDeep
                  : AppColors.textMuted,
            ),
            trackColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? Colors.white
                  : AppColors.surfaceActive,
            ),
            trackOutlineColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? Colors.white
                  : AppColors.borderSubtle,
            ),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      ),
    );
  }
}

class _InlineChoicePills<T> extends StatelessWidget {
  const _InlineChoicePills({
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;
  final List<({T value, String label})> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: AppColors.bgDeep,
        borderRadius: BorderRadius.circular(AppRadius.chip),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final opt in options)
            GestureDetector(
              onTap: () {
                if (opt.value != value) onChanged(opt.value);
              },
              child: AnimatedContainer(
                duration: AppMotion.of(context, AppMotion.fast),
                padding:
                    const EdgeInsets.symmetric(horizontal: 9.5, vertical: 5),
                decoration: BoxDecoration(
                  color: opt.value == value ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppRadius.chip),
                ),
                child: Text(
                  opt.label,
                  style: TextStyle(
                    color: opt.value == value
                        ? AppColors.bgDeep
                        : AppColors.textMuted,
                    fontSize: AppType.captionSize,
                    fontWeight:
                        opt.value == value ? FontWeight.w600 : FontWeight.w400,
                    fontFeatures: kTabularFigures,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SheetOptionTile extends StatelessWidget {
  const _SheetOptionTile({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.surfaceActive : AppColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(
              color: selected ? AppColors.borderStrong : AppColors.borderSubtle,
            ),
          ),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: AppColors.textSecondary),
                const SizedBox(width: 11),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppType.title.copyWith(
                          color: AppColors.textPrimary, letterSpacing: -0.15),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textDim,
                        fontSize: AppType.bodySize,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                const Icon(Icons.check_rounded, size: 18, color: Colors.white),
            ],
          ),
        ),
      ),
    );
  }
}
