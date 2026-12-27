import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../../data/repositories/library_repository.dart';
import '../constants/app_constants.dart';

/// Normalisasi tag versi (`v1.3.0+7` -> `1.3.0`).
String normalizeVersionTag(String raw) {
  var v = raw.trim();
  if (v.startsWith('v') || v.startsWith('V')) {
    v = v.substring(1);
  }
  final plusIdx = v.indexOf('+');
  if (plusIdx >= 0) v = v.substring(0, plusIdx);
  final dashIdx = v.indexOf('-');
  if (dashIdx >= 0) v = v.substring(0, dashIdx);
  return v.trim();
}

/// Bandingkan dua string semver (`1.3.0` vs `1.2.2`).
/// Mengembalikan > 0 jika [a] lebih baru, 0 jika sama, < 0 jika lebih lama.
int compareSemver(String a, String b) {
  final partsA = normalizeVersionTag(a)
      .split('.')
      .map((s) => int.tryParse(s) ?? 0)
      .toList();
  final partsB = normalizeVersionTag(b)
      .split('.')
      .map((s) => int.tryParse(s) ?? 0)
      .toList();
  final len = partsA.length > partsB.length ? partsA.length : partsB.length;
  for (var i = 0; i < len; i++) {
    final va = i < partsA.length ? partsA[i] : 0;
    final vb = i < partsB.length ? partsB[i] : 0;
    if (va != vb) return va.compareTo(vb);
  }
  return 0;
}

bool isNewerVersion({
  required String currentVersion,
  required String latestTag,
}) {
  final cleanLatest = normalizeVersionTag(latestTag);
  if (cleanLatest.isEmpty) return false;
  return compareSemver(cleanLatest, currentVersion) > 0;
}

/// Ringkas body Markdown GitHub Release agar rapi di bottom sheet update
/// (buang blok SHA-256 & daftar URL mentah agar fokus ke catatan perubahan).
String cleanReleaseNotes(String rawBody) {
  if (rawBody.trim().isEmpty) {
    return 'Pembaruan performa, kestabilan, dan perbaikan terbaru untuk BelloNime.';
  }

  final cleanedLines = <String>[];
  var skipSection = false;
  var inCodeBlock = false;

  for (final rawLine in rawBody.replaceAll('\r\n', '\n').split('\n')) {
    final trimmed = rawLine.trim();

    if (trimmed.startsWith('```')) {
      inCodeBlock = !inCodeBlock;
      continue;
    }
    if (inCodeBlock) continue;

    final lower = trimmed.toLowerCase();
    if (lower.startsWith('### download apk') ||
        lower.startsWith('## download apk') ||
        lower.startsWith('### sha-256') ||
        lower.startsWith('## sha-256')) {
      skipSection = true;
      continue;
    }
    if (trimmed.startsWith('## ') || trimmed.startsWith('### ')) {
      skipSection = false;
    }
    if (skipSection) continue;

    if (trimmed.isEmpty) {
      if (cleanedLines.isNotEmpty && cleanedLines.last.isNotEmpty) {
        cleanedLines.add('');
      }
      continue;
    }
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) continue;
    if (lower.contains('raw/releases/') || lower.contains('tree/releases/')) continue;
    if (lower.startsWith('backend:') || lower.startsWith('atau lihat daftar file')) {
      continue;
    }

    final plain = trimmed
        .replaceFirst(RegExp(r'^#{1,6}\s+'), '')
        .replaceAll('**', '')
        .replaceAll('`', '');
    if (plain.isNotEmpty) cleanedLines.add(plain);
  }

  while (cleanedLines.isNotEmpty && cleanedLines.last.isEmpty) {
    cleanedLines.removeLast();
  }

  final joined = cleanedLines.join('\n').trim();
  return joined.isNotEmpty
      ? joined
      : 'Pembaruan performa, kestabilan, dan perbaikan terbaru untuk BelloNime.';
}

class _ApkCandidate {
  const _ApkCandidate({
    required this.url,
    required this.fileName,
    this.sizeBytes,
    this.sha256,
  });

  final String url;
  final String fileName;
  final int? sizeBytes;
  final String? sha256;
}

/// Hanya URL HTTPS dengan host yang boleh dipakai updater.
bool isSecureApkUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}

String? _normalizeSha256(Object? raw) {
  if (raw == null) return null;
  var v = raw.toString().trim().toLowerCase();
  if (v.startsWith('sha256:')) v = v.substring(7).trim();
  return RegExp(r'^[0-9a-f]{64}$').hasMatch(v) ? v : null;
}

/// Cari SHA-256 untuk [fileName] di body rilis (baris nama file + hex, atau
/// satu hex tunggal). Null kalau tidak ada / ambigu.
String? _sha256FromBody(String body, String fileName) {
  final hexRx = RegExp(r'\b[0-9a-fA-F]{64}\b');
  for (final line in body.split('\n')) {
    if (line.contains(fileName)) {
      final m = hexRx.firstMatch(line);
      if (m != null) return m.group(0)!.toLowerCase();
    }
  }
  final all = hexRx.allMatches(body).map((m) => m.group(0)!.toLowerCase()).toSet();
  return all.length == 1 ? all.single : null;
}

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.tagName,
    required this.title,
    required this.notes,
    required this.releasePageUrl,
    required this.downloadUrl,
    required this.fileName,
    required this.abiLabel,
    this.sizeBytes,
    this.sha256,
    this.publishedAt,
  });

  final String version;
  final String tagName;
  final String title;
  final String notes;
  final String releasePageUrl;
  final String downloadUrl;
  final String fileName;
  final String abiLabel;
  final int? sizeBytes;
  final String? sha256;
  final String? publishedAt;
}

String _detectAbiLabel(String fileNameOrUrl) {
  final lower = fileNameOrUrl.toLowerCase();
  if (lower.contains('arm64-v8a') || lower.contains('arm64')) return 'arm64-v8a';
  if (lower.contains('armeabi-v7a') || lower.contains('armeabi')) return 'armeabi-v7a';
  if (lower.contains('x86_64')) return 'x86_64';
  return 'universal';
}

_ApkCandidate? _pickBestApkForAbis(
  List<_ApkCandidate> candidates,
  List<String> supportedAbis,
) {
  if (candidates.isEmpty) return null;
  final abis = supportedAbis.map((e) => e.toLowerCase().trim()).toList();

  for (final abi in abis) {
    if (abi.contains('arm64')) {
      for (final c in candidates) {
        final key = '${c.fileName} ${c.url}'.toLowerCase();
        if (key.contains('arm64-v8a') || key.contains('arm64')) return c;
      }
    } else if (abi.contains('armeabi-v7a') || abi.contains('armeabi')) {
      for (final c in candidates) {
        final key = '${c.fileName} ${c.url}'.toLowerCase();
        if (key.contains('armeabi-v7a') || key.contains('armeabi')) return c;
      }
    }
  }

  for (final c in candidates) {
    final key = '${c.fileName} ${c.url}'.toLowerCase();
    if (key.contains('universal')) return c;
  }
  return candidates.first;
}

/// Parse payload JSON dari GitHub `/releases/latest`.
/// Mendukung dua pola publikasi sekaligus:
/// 1) Release assets standar (`assets[].browser_download_url`)
/// 2) Tautan langsung `.apk` di `body` / fallback branch `releases/<tag>` (dipakai build Remote Conversations).
AppUpdateInfo? parseGitHubReleaseUpdate(
  Map<String, dynamic> json, {
  required List<String> supportedAbis,
  String repoOwner = AppConstants.githubOwner,
  String repoName = AppConstants.githubRepo,
}) {
  if (json['draft'] == true || json['prerelease'] == true) return null;

  final tagName = (json['tag_name'] ?? '').toString().trim();
  final version = normalizeVersionTag(tagName);
  if (version.isEmpty) return null;

  final title = (json['name'] ?? '').toString().trim();
  final body = (json['body'] ?? '').toString();
  final htmlUrl = (json['html_url'] ?? '').toString().trim();
  final releasePageUrl = htmlUrl.isNotEmpty
      ? htmlUrl
      : 'https://github.com/$repoOwner/$repoName/releases/tag/$tagName';
  final publishedAt = (json['published_at'] ?? '').toString().trim();

  final candidates = <_ApkCandidate>[];

  // 1) Prioritaskan GitHub Release Assets
  final rawAssets = json['assets'];
  if (rawAssets is List) {
    for (final item in rawAssets.whereType<Map>()) {
      final name = (item['name'] ?? '').toString().trim();
      final url = (item['browser_download_url'] ?? '').toString().trim();
      final size = item['size'] is num ? (item['size'] as num).toInt() : null;
      if (name.toLowerCase().endsWith('.apk') && isSecureApkUrl(url)) {
        candidates.add(_ApkCandidate(
          url: url,
          fileName: name,
          sizeBytes: size,
          sha256: _normalizeSha256(item['digest']),
        ));
      }
    }
  }

  // 2) Fallback: parse tautan .apk langsung dari deskripsi release
  if (candidates.isEmpty && body.isNotEmpty) {
    final urlRx = RegExp(
      r'https://[^\s)\]>"]+\.apk(?:\?[^\s)\]>"]*)?',
      caseSensitive: false,
    );
    final seen = <String>{};
    for (final match in urlRx.allMatches(body)) {
      final url = match.group(0)!.trim();
      if (!seen.add(url)) continue;
      final parsed = Uri.tryParse(url);
      final seg = (parsed != null && parsed.pathSegments.isNotEmpty)
          ? parsed.pathSegments.last
          : 'bellonime-$version.apk';
      candidates.add(_ApkCandidate(url: url, fileName: seg));
    }
  }

  // 3) Fallback terakhir: pola branch `releases/<tag>`
  if (candidates.isEmpty && tagName.isNotEmpty) {
    final base = 'https://github.com/$repoOwner/$repoName/raw/releases/$tagName';
    candidates.addAll([
      _ApkCandidate(
        url: '$base/bellonime-arm64-v8a-release.apk',
        fileName: 'bellonime-arm64-v8a-release.apk',
      ),
      _ApkCandidate(
        url: '$base/bellonime-armeabi-v7a-release.apk',
        fileName: 'bellonime-armeabi-v7a-release.apk',
      ),
      _ApkCandidate(
        url: '$base/bellonime-universal-release.apk',
        fileName: 'bellonime-universal-release.apk',
      ),
    ]);
  }

  final picked = _pickBestApkForAbis(candidates, supportedAbis);
  if (picked == null) return null;

  return AppUpdateInfo(
    version: version,
    tagName: tagName,
    title: title.isNotEmpty ? title : 'BelloNime v$version',
    notes: cleanReleaseNotes(body),
    releasePageUrl: releasePageUrl,
    downloadUrl: picked.url,
    fileName: picked.fileName,
    abiLabel: _detectAbiLabel('${picked.fileName} ${picked.url}'),
    sizeBytes: picked.sizeBytes,
    sha256: picked.sha256 ?? _sha256FromBody(body, picked.fileName),
    publishedAt: publishedAt.isNotEmpty ? publishedAt : null,
  );
}

enum UpdateCheckStatus { available, upToDate, error }

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.status,
    this.update,
    this.errorMessage,
  });

  final UpdateCheckStatus status;
  final AppUpdateInfo? update;
  final String? errorMessage;
}

enum ApkInstallResult { launched, needsPermission, failed }

class AppUpdaterService {
  AppUpdaterService(this._repo)
      : _dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 12),
            receiveTimeout: const Duration(seconds: 15),
            followRedirects: true,
            maxRedirects: 5,
            headers: const {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'BelloNime/${AppConstants.appVersion}',
            },
          ),
        );

  static const MethodChannel _channel = MethodChannel('com.bellonime.app/updater');
  static const int _autoCheckIntervalMs = 30 * 60 * 1000; // 30 menit

  final LibraryRepository _repo;
  final Dio _dio;

  Future<List<String>> getSupportedAbis() async {
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('getSupportedAbis');
      if (raw != null && raw.isNotEmpty) {
        return raw.map((e) => e.toString()).toList();
      }
    } catch (_) {}
    return const ['arm64-v8a'];
  }

  Future<bool> canRequestPackageInstalls() async {
    try {
      final res = await _channel.invokeMethod<bool>('canRequestPackageInstalls');
      return res ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> openInstallPermissionSettings() async {
    try {
      await _channel.invokeMethod<void>('openInstallPermissionSettings');
    } catch (_) {}
  }

  Future<void> skipVersion(String version) =>
      _repo.saveSkippedUpdateVersion(normalizeVersionTag(version));

  Future<UpdateCheckResult> checkForUpdate({bool force = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force) {
      final last = _repo.loadLastUpdateCheckAt();
      if (last > 0 && (now - last) < _autoCheckIntervalMs) {
        return const UpdateCheckResult(status: UpdateCheckStatus.upToDate);
      }
    }

    try {
      final res = await _dio.get<dynamic>(AppConstants.githubLatestReleaseApi);
      final data = res.data;
      if (data is! Map) {
        return const UpdateCheckResult(
          status: UpdateCheckStatus.error,
          errorMessage: 'Respons rilis GitHub tidak valid.',
        );
      }

      await _repo.saveLastUpdateCheckAt(now);
      final abis = await getSupportedAbis();
      final info = parseGitHubReleaseUpdate(
        Map<String, dynamic>.from(data),
        supportedAbis: abis,
      );

      if (info == null ||
          !isNewerVersion(
            currentVersion: AppConstants.appVersion,
            latestTag: info.tagName,
          )) {
        return const UpdateCheckResult(status: UpdateCheckStatus.upToDate);
      }

      if (!force) {
        final skipped = _repo.loadSkippedUpdateVersion();
        if (skipped.isNotEmpty &&
            normalizeVersionTag(skipped) == info.version) {
          return const UpdateCheckResult(status: UpdateCheckStatus.upToDate);
        }
      }

      return UpdateCheckResult(
        status: UpdateCheckStatus.available,
        update: info,
      );
    } on DioException catch (e) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.error,
        errorMessage: e.response?.statusCode == 403
            ? 'Batas akses GitHub API tercapai. Coba beberapa saat lagi.'
            : 'Gagal terhubung ke server rilis.',
      );
    } catch (_) {
      return const UpdateCheckResult(
        status: UpdateCheckStatus.error,
        errorMessage: 'Gagal memeriksa pembaruan.',
      );
    }
  }

  /// Unduh APK ke cache internal (`updates/`) dengan progress callback & verifikasi ukuran dasar.
  Future<String> downloadApk(
    AppUpdateInfo info, {
    required void Function(int received, int total) onProgress,
    required CancelToken cancelToken,
  }) async {
    if (!isSecureApkUrl(info.downloadUrl)) {
      throw Exception('URL unduhan pembaruan tidak aman (harus HTTPS).');
    }
    final tempDir = await getTemporaryDirectory();
    final updateDir = Directory('${tempDir.path}/updates');
    if (await updateDir.exists()) {
      // Bersihkan file APK rilis lama agar cache tidak menumpuk
      try {
        await for (final entity in updateDir.list()) {
          if (entity is File) await entity.delete();
        }
      } catch (_) {}
    } else {
      await updateDir.create(recursive: true);
    }

    final safeName = info.fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final finalPath = '${updateDir.path}/$safeName';
    final partPath = '$finalPath.part';

    final downloadDio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 10),
        followRedirects: true,
        maxRedirects: 8,
        headers: const {
          'User-Agent': 'BelloNime/${AppConstants.appVersion}',
        },
      ),
    );

    try {
      await downloadDio.download(
        info.downloadUrl,
        partPath,
        cancelToken: cancelToken,
        deleteOnError: true,
        onReceiveProgress: (received, total) {
          final effectiveTotal =
              total > 0 ? total : (info.sizeBytes ?? 0);
          onProgress(received, effectiveTotal);
        },
      );

      final partFile = File(partPath);
      if (!await partFile.exists()) {
        throw Exception('File APK gagal tersimpan.');
      }
      final length = await partFile.length();
      // APK Flutter minimal beberapa MB; tolak respons HTML error kecil
      if (length < 1024 * 1024) {
        await partFile.delete();
        throw Exception('File APK tidak valid atau terpotong.');
      }
      if (info.sizeBytes != null && info.sizeBytes! > 0 && length != info.sizeBytes) {
        await partFile.delete();
        throw Exception('Ukuran APK tidak cocok dengan data rilis.');
      }
      final expectedSha = info.sha256;
      if (expectedSha != null) {
        String? actualSha;
        try {
          actualSha = await _channel.invokeMethod<String>(
            'sha256File',
            {'path': partPath},
          );
        } catch (_) {
          actualSha = null;
        }
        if (actualSha == null || actualSha.toLowerCase() != expectedSha) {
          await partFile.delete();
          throw Exception('Verifikasi SHA-256 APK gagal.');
        }
      }

      final destFile = File(finalPath);
      if (await destFile.exists()) await destFile.delete();
      await partFile.rename(finalPath);
      return finalPath;
    } finally {
      downloadDio.close(force: false);
    }
  }

  Future<ApkInstallResult> installApk(String filePath) async {
    final allowed = await canRequestPackageInstalls();
    if (!allowed) {
      return ApkInstallResult.needsPermission;
    }
    try {
      final ok = await _channel.invokeMethod<bool>('installApk', {'path': filePath});
      return ok == true ? ApkInstallResult.launched : ApkInstallResult.failed;
    } catch (_) {
      return ApkInstallResult.failed;
    }
  }
}
