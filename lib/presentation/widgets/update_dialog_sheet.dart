import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/constants/app_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_haptics.dart';
import '../../core/utils/app_updater.dart';
import '../../core/utils/desktop_platform.dart';
import '../../core/utils/formatters.dart';
import '../../providers/app_providers.dart';

Future<void> showUpdateBottomSheet(
  BuildContext context,
  WidgetRef ref,
  AppUpdateInfo info, {
  bool showSkipAction = true,
}) async {
  AppHaptics.selection();
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _UpdateBottomSheetContent(
      info: info,
      showSkipAction: showSkipAction,
    ),
  );
}

/// Bottom sheet Catatan Perubahan (Changelog) yang rapi & mudah dibaca langsung dari Setelan.
Future<void> showChangelogBottomSheet(BuildContext context) async {
  AppHaptics.selection();
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final bottomInset = MediaQuery.paddingOf(ctx).bottom;
      final maxH = MediaQuery.sizeOf(ctx).height * 0.74;
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Padding(
          padding: EdgeInsets.fromLTRB(18, 0, 18, bottomInset + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: const Icon(
                      Icons.history_edu_rounded,
                      size: 20,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Catatan Perubahan',
                          style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.35,
                            height: 1.2,
                          ),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'BelloNime v${AppConstants.appVersion} (build ${AppConstants.appBuildNumber})',
                          style: TextStyle(
                            color: Color(0xFF91919B),
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            fontFeatures: kTabularFigures,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: AppConstants.appChangelog.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (_, idx) {
                    final entry = AppConstants.appChangelog[idx];
                    final isLatest = idx == 0;
                    return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.bgDeep,
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: isLatest
                              ? AppColors.borderMedium
                              : AppColors.borderSubtle,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                'v${entry.version}',
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                  fontFeatures: kTabularFigures,
                                ),
                              ),
                              if (isLatest) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Text(
                                    'Terpasang',
                                    style: TextStyle(
                                      color: AppColors.bgDeep,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 10),
                          _ChangelogBulletList(lines: entry.changes),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

List<String> _parseNoteLines(String rawNotes) {
  final out = <String>[];
  for (final line in rawNotes.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    final clean = trimmed.replaceFirst(RegExp(r'^[-*•]\s+'), '').trim();
    if (clean.isNotEmpty) out.add(clean);
  }
  return out.isNotEmpty
      ? out
      : const ['Pembaruan performa, kestabilan, dan perbaikan terbaru untuk BelloNime.'];
}

class _ChangelogBulletList extends StatelessWidget {
  const _ChangelogBulletList({required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < lines.length; i++) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 7, right: 9),
                child: SizedBox(
                  width: 4,
                  height: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0xFF91919B),
                      borderRadius: BorderRadius.all(Radius.circular(2)),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  lines[i],
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                    height: 1.48,
                    letterSpacing: -0.05,
                  ),
                ),
              ),
            ],
          ),
          if (i < lines.length - 1) const SizedBox(height: 8),
        ],
      ],
    );
  }
}

enum _UpdatePhase { idle, downloading, needsPermission, readyToInstall, error }

class _UpdateBottomSheetContent extends ConsumerStatefulWidget {
  const _UpdateBottomSheetContent({
    required this.info,
    required this.showSkipAction,
  });

  final AppUpdateInfo info;
  final bool showSkipAction;

  @override
  ConsumerState<_UpdateBottomSheetContent> createState() =>
      _UpdateBottomSheetContentState();
}

class _UpdateBottomSheetContentState
    extends ConsumerState<_UpdateBottomSheetContent> {
  _UpdatePhase _phase = _UpdatePhase.idle;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  String? _downloadedPath;
  String? _errorMsg;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    _totalBytes = widget.info.sizeBytes ?? 0;
  }

  @override
  void dispose() {
    _cancelToken?.cancel('closed');
    super.dispose();
  }

  Future<void> _startDownloadAndInstall() async {
    AppHaptics.light();
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _phase = _UpdatePhase.downloading;
      _receivedBytes = 0;
      _totalBytes = widget.info.sizeBytes ?? 0;
      _errorMsg = null;
    });

    final updater = ref.read(appUpdaterProvider);
    try {
      final path = await updater.downloadApk(
        widget.info,
        cancelToken: token,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = received;
            if (total > 0) _totalBytes = total;
          });
        },
      );
      if (!mounted) return;
      _downloadedPath = path;
      await _triggerInstall(path);
    } on DioException catch (e) {
      if (!mounted) return;
      if (CancelToken.isCancel(e)) {
        setState(() => _phase = _UpdatePhase.idle);
        return;
      }
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMsg = 'Unduhan terputus. Cek koneksi atau unduh lewat browser.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMsg = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _triggerInstall(String path) async {
    final updater = ref.read(appUpdaterProvider);
    final res = await updater.installApk(path);
    if (!mounted) return;
    switch (res) {
      case ApkInstallResult.launched:
        setState(() => _phase = _UpdatePhase.readyToInstall);
      case ApkInstallResult.needsPermission:
        setState(() => _phase = _UpdatePhase.needsPermission);
      case ApkInstallResult.failed:
        setState(() {
          _phase = _UpdatePhase.error;
          _errorMsg =
              'Gagal membuka pemasang APK. Coba unduh langsung lewat browser.';
        });
    }
  }

  Future<void> _openInBrowser() async {
    AppHaptics.selection();
    final targetUrl = isMobilePlatform
        ? widget.info.downloadUrl
        : widget.info.releasePageUrl;
    final uri = Uri.tryParse(targetUrl) ??
        Uri.tryParse(widget.info.releasePageUrl);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.74;
    final info = widget.info;
    final noteLines = _parseNoteLines(info.notes);
    final progress = (_totalBytes > 0 && _receivedBytes > 0)
        ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0)
        : null;
    final pct = progress != null ? (progress * 100).round() : null;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, bottomInset + 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: const Icon(
                    Icons.system_update_rounded,
                    size: 20,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Pembaruan Tersedia',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.35,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text(
                            'v${AppConstants.appVersion}',
                            style: TextStyle(
                              color: Color(0xFF91919B),
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              fontFeatures: kTabularFigures,
                            ),
                          ),
                          const Icon(
                            Icons.arrow_forward_rounded,
                            size: 12,
                            color: AppColors.textDim,
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceActive,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: AppColors.borderMedium),
                            ),
                            child: Text(
                              'v${info.version}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                fontFeatures: kTabularFigures,
                              ),
                            ),
                          ),
                          Text(
                            '· ${info.abiLabel}'
                            '${info.sizeBytes != null && info.sizeBytes! > 0 ? ' · ${formatBytes(info.sizeBytes!)}' : ''}',
                            style: const TextStyle(
                              color: Color(0xFF91919B),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              fontFeatures: kTabularFigures,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: 18),

            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 8),
              child: Text(
                'APA YANG BARU',
                style: TextStyle(
                  color: AppColors.textMuted.withValues(alpha: 0.85),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.75,
                ),
              ),
            ),

            // Catatan rilis terstruktur
            Flexible(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.bgDeep,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: SingleChildScrollView(
                  child: _ChangelogBulletList(lines: noteLines),
                ),
              ),
            ),

            const SizedBox(height: 16),

            if (_phase == _UpdatePhase.downloading) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _totalBytes > 0
                        ? 'Mengunduh · ${formatBytes(_receivedBytes)} / ${formatBytes(_totalBytes)}'
                        : 'Mengunduh · ${formatBytes(_receivedBytes)}',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      fontFeatures: kTabularFigures,
                    ),
                  ),
                  if (pct != null)
                    Text(
                      '$pct%',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: kTabularFigures,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  backgroundColor: AppColors.surfaceActive,
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () {
                    AppHaptics.selection();
                    _cancelToken?.cancel('user_cancelled');
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    side: BorderSide(color: AppColors.borderMedium),
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: const Text('Batal Unduh'),
                ),
              ),
            ] else if (_phase == _UpdatePhase.needsPermission) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderMedium),
                ),
                child: const Text(
                  'Aktifkan izin "Instal aplikasi yang tidak dikenal" untuk BelloNime di pengaturan Android, lalu kembali dan ketuk Pasang Sekarang.',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        AppHaptics.selection();
                        await ref
                            .read(appUpdaterProvider)
                            .openInstallPermissionSettings();
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(color: AppColors.borderMedium),
                        minimumSize: const Size.fromHeight(46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: const Text('Buka Izin'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: _downloadedPath != null
                          ? () => _triggerInstall(_downloadedPath!)
                          : _startDownloadAndInstall,
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: AppColors.bgDeep,
                        minimumSize: const Size.fromHeight(46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: const Text('Pasang Sekarang'),
                    ),
                  ),
                ],
              ),
            ] else if (_phase == _UpdatePhase.readyToInstall) ...[
              const Text(
                'File APK siap. Jika dialog pemasangan belum muncul, ketuk tombol di bawah.',
                style: TextStyle(
                  color: Color(0xFF91919B),
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _openInBrowser,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textSecondary,
                        side: BorderSide(color: AppColors.borderMedium),
                        minimumSize: const Size.fromHeight(46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: const Text('Browser'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: _downloadedPath != null
                          ? () => _triggerInstall(_downloadedPath!)
                          : _startDownloadAndInstall,
                      icon: const Icon(Icons.install_mobile_rounded, size: 18),
                      label: const Text('Pasang Sekarang'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: AppColors.bgDeep,
                        minimumSize: const Size.fromHeight(46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ] else ...[
              if (_phase == _UpdatePhase.error && _errorMsg != null) ...[
                Text(
                  _errorMsg!,
                  style: const TextStyle(
                    color: AppColors.danger,
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (!isMobilePlatform)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _openInBrowser,
                    icon: const Icon(Icons.open_in_new_rounded, size: 17),
                    label: const Text('Buka Halaman Rilis'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: AppColors.bgDeep,
                      minimumSize: const Size.fromHeight(46),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _openInBrowser,
                        icon: const Icon(Icons.open_in_new_rounded, size: 15),
                        label: const Text('Browser'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.textSecondary,
                          side: BorderSide(color: AppColors.borderMedium),
                          minimumSize: const Size.fromHeight(46),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        onPressed: _startDownloadAndInstall,
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: Text(
                          _phase == _UpdatePhase.error
                              ? 'Coba Lagi'
                              : 'Unduh & Pasang',
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: AppColors.bgDeep,
                          minimumSize: const Size.fromHeight(46),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              if (widget.showSkipAction) ...[
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: () async {
                        AppHaptics.selection();
                        await ref
                            .read(appUpdaterProvider)
                            .skipVersion(info.version);
                        if (context.mounted) Navigator.of(context).pop();
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF91919B),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      child: const Text(
                        'Lewati versi ini',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.textSecondary,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      child: const Text(
                        'Nanti',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
