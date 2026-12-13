import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';

bool get isDesktopPlatform =>
    !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

bool get isMobilePlatform => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

bool get isWindowsPlatform => !kIsWeb && Platform.isWindows;

/// Shared WebView2 environment pada Windows agar semua `InAppWebView` &
/// `HeadlessInAppWebView` berbagi folder profil writable (termasuk cookie
/// `cf_clearance`) dan aman dijalankan dari direktori read-only.
WebViewEnvironment? windowsWebViewEnvironment;

const MethodChannel _windowChannel = MethodChannel('com.bellonime.app/window');

Future<void> initDesktopPlatform() async {
  if (!isWindowsPlatform) return;
  try {
    final availableVersion = await WebViewEnvironment.getAvailableVersion();
    if (availableVersion == null || availableVersion.isEmpty) return;

    final supportDir = await getApplicationSupportDirectory();
    final userDataDir = Directory('${supportDir.path}\\WebView2');
    if (!await userDataDir.exists()) {
      await userDataDir.create(recursive: true);
    }

    windowsWebViewEnvironment = await WebViewEnvironment.create(
      settings: WebViewEnvironmentSettings(
        userDataFolder: userDataDir.path,
      ),
    );
  } catch (_) {
    // Biarkan fallback ke environment default WebView2 jika inisialisasi kustom gagal.
    windowsWebViewEnvironment = null;
  }
}

/// Toggle borderless fullscreen native pada jendela Windows.
Future<bool> setDesktopFullscreen(bool fullscreen) async {
  if (!isWindowsPlatform) return false;
  try {
    final res = await _windowChannel.invokeMethod<bool>(
      'setFullscreen',
      fullscreen,
    );
    return res == true;
  } catch (_) {
    return false;
  }
}
