import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

typedef NativeHttpResponse = ({
  int statusCode,
  String body,
  String finalUrl,
});

/// Fast HTTP client khusus Windows berbasis `curl.exe` bawaan Windows 10/11 (WinSSL/SChannel).
///
/// Cloudflare pada situs seperti Samehadaku sering memblokir TLS JA3/JA4 fingerprint
/// BoringSSL milik Dart `HttpClient` dengan HTTP 403 (`cf-mitigated: challenge`),
/// sementara Windows SChannel lewat `curl.exe` langsung mendapat HTTP 200 dalam ~350–450ms
/// tanpa perlu cold-boot Chromium `HeadlessInAppWebView` (4–8 detik).
class WindowsCurlClient {
  WindowsCurlClient._();

  static const String _metaMarker = '\n__BELLONIME_META__:';
  static String? _resolvedCurlPath;
  static bool _checkedCurlPath = false;

  static bool get isSupported {
    if (kIsWeb || !Platform.isWindows) return false;
    return _curlExecutable != null;
  }

  static String? get _curlExecutable {
    if (_checkedCurlPath) return _resolvedCurlPath;
    _checkedCurlPath = true;

    final systemRoot = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final candidates = [
      '$systemRoot\\System32\\curl.exe',
      r'C:\Windows\System32\curl.exe',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) {
        _resolvedCurlPath = path;
        return _resolvedCurlPath;
      }
    }
    return null;
  }

  /// Decode respons mentah (otomatis deteksi & dekompresi `gzip` via magic bytes `0x1F 0x8B`).
  static String decodeResponseBytes(List<int> rawBytes) {
    if (rawBytes.isEmpty) return '';
    List<int> decodedBytes = rawBytes;
    if (rawBytes.length >= 2 && rawBytes[0] == 0x1F && rawBytes[1] == 0x8B) {
      try {
        decodedBytes = gzip.decode(rawBytes);
      } catch (_) {
        decodedBytes = rawBytes;
      }
    }
    return utf8.decode(decodedBytes, allowMalformed: true);
  }

  /// Pisahkan body mentah dan metadata trailing (`statusCode`, `finalUrl`).
  static NativeHttpResponse? parseRawOutput(List<int> allBytes) {
    final markerBytes = utf8.encode(_metaMarker);
    final idx = _lastIndexOfBytes(allBytes, markerBytes);
    if (idx < 0) return null;

    final bodyBytes = allBytes.sublist(0, idx);
    final metaStr = utf8
        .decode(allBytes.sublist(idx + markerBytes.length), allowMalformed: true)
        .trim();
    final tabIdx = metaStr.indexOf('\t');
    final codeStr = tabIdx >= 0 ? metaStr.substring(0, tabIdx) : metaStr;
    final finalUrl = tabIdx >= 0 ? metaStr.substring(tabIdx + 1).trim() : '';
    final statusCode = int.tryParse(codeStr.trim()) ?? 0;

    return (
      statusCode: statusCode,
      body: decodeResponseBytes(bodyBytes),
      finalUrl: finalUrl,
    );
  }

  static int _lastIndexOfBytes(List<int> haystack, List<int> needle) {
    if (needle.isEmpty || haystack.length < needle.length) return -1;
    // Metadata selalu ada di ~300 byte terakhir; cari mundur agar O(1) untuk HTML besar.
    for (var i = haystack.length - needle.length; i >= 0; i--) {
      var match = true;
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          match = false;
          break;
        }
      }
      if (match) return i;
    }
    return -1;
  }

  static Future<NativeHttpResponse?> get(
    String url, {
    Map<String, String>? headers,
    InternetAddress? resolveIp,
    CancelToken? cancelToken,
    int connectTimeoutSec = 6,
    int maxTimeSec = 12,
  }) {
    return _run(
      url: url,
      method: 'GET',
      headers: headers,
      resolveIp: resolveIp,
      cancelToken: cancelToken,
      connectTimeoutSec: connectTimeoutSec,
      maxTimeSec: maxTimeSec,
    );
  }

  static Future<NativeHttpResponse?> postForm(
    String url,
    Map<String, String> form, {
    Map<String, String>? headers,
    InternetAddress? resolveIp,
    CancelToken? cancelToken,
    int connectTimeoutSec = 6,
    int maxTimeSec = 14,
  }) {
    final encodedBody = form.entries
        .map(
          (e) =>
              '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
        )
        .join('&');
    return _run(
      url: url,
      method: 'POST',
      formBody: encodedBody,
      headers: {
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        if (headers != null) ...headers,
      },
      resolveIp: resolveIp,
      cancelToken: cancelToken,
      connectTimeoutSec: connectTimeoutSec,
      maxTimeSec: maxTimeSec,
    );
  }

  static Future<NativeHttpResponse?> _run({
    required String url,
    required String method,
    String? formBody,
    Map<String, String>? headers,
    InternetAddress? resolveIp,
    CancelToken? cancelToken,
    required int connectTimeoutSec,
    required int maxTimeSec,
  }) async {
    final exe = _curlExecutable;
    if (exe == null || cancelToken?.isCancelled == true) return null;

    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;

    final args = <String>[
      '-sS',
      '-L',
      '--max-redirs',
      '5',
      '--connect-timeout',
      '$connectTimeoutSec',
      '--max-time',
      '$maxTimeSec',
      '-H',
      'Accept-Encoding: gzip',
      '-w',
      '$_metaMarker%{http_code}\t%{url_effective}',
    ];

    if (resolveIp != null && resolveIp.address.isNotEmpty) {
      final port = uri.port > 0
          ? uri.port
          : (uri.scheme.toLowerCase() == 'https' ? 443 : 80);
      args.addAll(['--resolve', '${uri.host}:$port:${resolveIp.address}']);
    }

    if (method == 'POST') {
      args.addAll(['-X', 'POST', '--data-raw', formBody ?? '']);
    }

    final mergedHeaders = <String, String>{
      if (headers != null) ...headers,
    };
    mergedHeaders.forEach((key, value) {
      final k = key.trim();
      final v = value.trim();
      if (k.isEmpty || v.isEmpty) return;
      if (k.toLowerCase() == 'accept-encoding') return;
      args.addAll(['-H', '$k: $v']);
    });

    args.add(url);

    Process? proc;
    var cancelled = false;
    try {
      proc = await Process.start(exe, args, runInShell: false);

      if (cancelToken != null) {
        unawaited(
          cancelToken.whenCancel.then((_) {
            cancelled = true;
            try {
              proc?.kill();
            } catch (_) {}
          }),
        );
      }

      final stdoutFuture = proc.stdout.fold<BytesBuilder>(
        BytesBuilder(copy: false),
        (builder, chunk) => builder..add(chunk),
      );
      final stderrFuture = proc.stderr.drain<void>();

      final exitCode = await proc.exitCode.timeout(
        Duration(seconds: maxTimeSec + 3),
        onTimeout: () {
          try {
            proc?.kill();
          } catch (_) {}
          return -1;
        },
      );
      final stdoutBuilder = await stdoutFuture;
      await stderrFuture;

      if (cancelled || cancelToken?.isCancelled == true) return null;
      if (exitCode != 0 && stdoutBuilder.isEmpty) return null;

      return parseRawOutput(stdoutBuilder.takeBytes());
    } catch (_) {
      try {
        proc?.kill();
      } catch (_) {}
      return null;
    }
  }
}
