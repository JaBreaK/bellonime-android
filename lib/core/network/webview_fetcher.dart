import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../utils/desktop_platform.dart';

class WebViewFetchResult {
  const WebViewFetchResult({
    required this.html,
    this.cookieHeader = '',
    this.userAgent = '',
  });

  final String html;
  final String cookieHeader;
  final String userAgent;
}

class _WarmOriginSession {
  _WarmOriginSession(this.origin);

  final String origin;
  HeadlessInAppWebView? headless;
  InAppWebViewController? controller;
  bool ready = false;
  bool disposed = false;
  String userAgent = '';
  String cookieHeader = '';
  Timer? idleTimer;

  void touch(VoidCallback onIdle) {
    idleTimer?.cancel();
    idleTimer = Timer(const Duration(minutes: 3), onIdle);
  }

  void dispose() {
    if (disposed) return;
    disposed = true;
    ready = false;
    idleTimer?.cancel();
    idleTimer = null;
    controller = null;
    final h = headless;
    headless = null;
    if (h != null) {
      unawaited(h.dispose());
    }
  }
}

/// Fallback berbasis Chromium/WebView2 asli (`HeadlessInAppWebView`) khusus saat
/// Cloudflare WAF menolak TLS fingerprint client HTTP native.
///
/// Menyimpan sesi `HeadlessInAppWebView` tetap hangat (*warm pool*) per origin
/// selama 3 menit agar request GET maupun POST (`admin-ajax.php`) berikutnya
/// cukup menjalankan `fetch()` paralel di dalam origin yang sudah terbuka tanpa
/// cold-boot Chromium atau render ulang seluruh halaman HTML.
class WebViewDirectFetcher {
  final Map<String, _WarmOriginSession> _sessions = {};
  final Map<String, Future<WebViewFetchResult?>> _bootInFlight = {};

  static const List<String> _cfMarkers = [
    'just a moment',
    'attention required',
    'cf-browser-verification',
    'checking your browser',
    'challenge-platform',
    'cf_chl_opt',
  ];

  static bool looksLikeChallenge(String html, String title) {
    final lowTitle = title.toLowerCase();
    for (final m in _cfMarkers) {
      if (lowTitle.contains(m)) return true;
    }
    if (html.length < 25000) {
      final lowHtml = html.toLowerCase();
      for (final m in _cfMarkers) {
        if (lowHtml.contains(m)) return true;
      }
    }
    return false;
  }

  static bool get _platformSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isWindows);

  static String _originOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return '';
    final portSeg = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host.toLowerCase()}$portSeg';
  }

  void _disposeSession(String origin) {
    final s = _sessions.remove(origin);
    s?.dispose();
  }

  Future<String> _readCookieHeader(WebUri targetUri) async {
    try {
      final cookies = await CookieManager.instance().getCookies(url: targetUri);
      if (cookies.isEmpty) return '';
      return cookies
          .where((c) => c.name.isNotEmpty)
          .map((c) => '${c.name}=${c.value ?? ''}')
          .join('; ');
    } catch (_) {
      return '';
    }
  }

  /// Pastikan sesi hangat untuk [origin] sudah terbuka & lolos Cloudflare.
  /// Jika [bootUrl] langsung menjadi halaman awal, HTML-nya sekaligus dikembalikan.
  Future<WebViewFetchResult?> _ensureWarmSession({
    required String origin,
    required String bootUrl,
    String? referer,
    required Duration timeout,
  }) async {
    final existing = _sessions[origin];
    if (existing != null && existing.ready && !existing.disposed && existing.controller != null) {
      existing.touch(() => _disposeSession(origin));
      return WebViewFetchResult(
        html: '',
        cookieHeader: existing.cookieHeader,
        userAgent: existing.userAgent,
      );
    }

    final inflight = _bootInFlight[origin];
    if (inflight != null) {
      await inflight;
      final after = _sessions[origin];
      if (after != null && after.ready && !after.disposed) {
        return WebViewFetchResult(
          html: '',
          cookieHeader: after.cookieHeader,
          userAgent: after.userAgent,
        );
      }
    }

    final future = _bootOriginSession(
      origin: origin,
      bootUrl: bootUrl,
      referer: referer,
      timeout: timeout,
    ).whenComplete(() {
      _bootInFlight.remove(origin);
    });
    _bootInFlight[origin] = future;
    return future;
  }

  Future<WebViewFetchResult?> _bootOriginSession({
    required String origin,
    required String bootUrl,
    String? referer,
    required Duration timeout,
  }) async {
    _disposeSession(origin);
    final session = _WarmOriginSession(origin);
    final completer = Completer<WebViewFetchResult?>();
    Timer? hardTimer;
    var finished = false;
    var polling = false;

    void finish(WebViewFetchResult? value) {
      if (finished) return;
      finished = true;
      hardTimer?.cancel();
      if (value != null && !session.disposed && session.controller != null) {
        session.ready = true;
        session.cookieHeader = value.cookieHeader;
        session.userAgent = value.userAgent;
        _sessions[origin] = session;
        session.touch(() => _disposeSession(origin));
      } else {
        session.dispose();
      }
      if (!completer.isCompleted) completer.complete(value);
    }

    Future<void> inspectPage(
      InAppWebViewController controller,
      WebUri? loadedUrl,
    ) async {
      if (finished || polling || session.disposed) return;
      polling = true;
      try {
        final deadline = DateTime.now().add(const Duration(seconds: 9));
        while (!finished && !session.disposed && DateTime.now().isBefore(deadline)) {
          final titleRaw =
              await controller.evaluateJavascript(source: 'document.title || ""');
          final htmlRaw = await controller.evaluateJavascript(
            source: 'document.documentElement ? document.documentElement.outerHTML : ""',
          );
          final title = titleRaw?.toString() ?? '';
          final html = htmlRaw?.toString() ?? '';

          if (html.length > 800 && !looksLikeChallenge(html, title)) {
            final uaRaw = await controller.evaluateJavascript(
              source: 'navigator.userAgent || ""',
            );
            final cookieHeader = await _readCookieHeader(loadedUrl ?? WebUri(bootUrl));
            session.controller = controller;
            finish(
              WebViewFetchResult(
                html: html,
                cookieHeader: cookieHeader,
                userAgent: uaRaw?.toString().trim() ?? '',
              ),
            );
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 220));
        }
        finish(null);
      } catch (_) {
        finish(null);
      } finally {
        polling = false;
      }
    }

    hardTimer = Timer(timeout, () => finish(null));

    try {
      session.headless = HeadlessInAppWebView(
        webViewEnvironment: windowsWebViewEnvironment,
        initialUrlRequest: URLRequest(
          url: WebUri(bootUrl),
          headers: (referer != null && referer.isNotEmpty)
              ? {'Referer': referer}
              : null,
        ),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          domStorageEnabled: true,
          blockNetworkImage: true,
          mediaPlaybackRequiresUserGesture: true,
          cacheEnabled: true,
          mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
        ),
        onWebViewCreated: (controller) {
          session.controller = controller;
        },
        onLoadStop: (controller, loadedUrl) {
          unawaited(inspectPage(controller, loadedUrl));
        },
        onReceivedError: (controller, request, error) {
          if (request.isForMainFrame == true && !session.ready) {
            finish(null);
          }
        },
      );
      await session.headless?.run();
    } catch (_) {
      finish(null);
    }

    return completer.future;
  }

  Future<WebViewFetchResult?> _warmFetchGet(
    _WarmOriginSession session,
    String url, {
    required Duration timeout,
  }) async {
    final controller = session.controller;
    if (controller == null || session.disposed || !session.ready) return null;
    session.touch(() => _disposeSession(session.origin));

    try {
      final res = await controller
          .callAsyncJavaScript(
            functionBody: '''
              const resp = await fetch(targetUrl, {
                method: 'GET',
                credentials: 'include',
                headers: { 'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8' }
              });
              const text = await resp.text();
              return JSON.stringify({ status: resp.status, body: text });
            ''',
            arguments: {'targetUrl': url},
          )
          .timeout(timeout);

      final raw = res?.value?.toString() ?? '';
      if (raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final status =
          decoded['status'] is num ? (decoded['status'] as num).toInt() : 200;
      final body = decoded['body']?.toString() ?? '';
      if (status >= 200 &&
          status < 400 &&
          body.length > 400 &&
          !looksLikeChallenge(body, '')) {
        return WebViewFetchResult(
          html: body,
          cookieHeader: session.cookieHeader,
          userAgent: session.userAgent,
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<WebViewFetchResult?> fetchHtml(
    String url, {
    String? referer,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (!_platformSupported) return null;
    final origin = _originOf(url);
    if (origin.isEmpty) return null;

    // 1) Jalur super cepat: pakai sesi hangat yang sudah terbuka via in-origin fetch() paralel!
    final existing = _sessions[origin];
    if (existing != null && existing.ready && !existing.disposed) {
      final fast = await _warmFetchGet(existing, url, timeout: timeout);
      if (fast != null) return fast;
      // Sesi kadaluarsa / kena challenge baru -> reset & boot ulang sekali.
      _disposeSession(origin);
    }

    // 2) Boot sesi hangat (langsung membuka `url` agar hemat 1 round-trip).
    final booted = await _ensureWarmSession(
      origin: origin,
      bootUrl: url,
      referer: referer,
      timeout: timeout,
    );
    if (booted != null && booted.html.isNotEmpty) {
      return booted;
    }

    // Jika request lain yang baru saja menyelesaikan boot untuk origin sama, langsung fetch `url`!
    final warmed = _sessions[origin];
    if (warmed != null && warmed.ready && !warmed.disposed) {
      return _warmFetchGet(warmed, url, timeout: timeout);
    }
    return null;
  }

  /// Menjalankan POST form (`admin-ajax.php`) di dalam origin Chromium WebView hangat
  /// tanpa reload halaman episode berulang kali.
  Future<({int statusCode, String body})?> postForm({
    required String originPageUrl,
    required String ajaxUrl,
    required Map<String, String> form,
    Duration timeout = const Duration(seconds: 14),
  }) async {
    if (!_platformSupported) return null;
    final origin = _originOf(ajaxUrl);
    if (origin.isEmpty) return null;

    final encodedBody = form.entries
        .map(
          (e) =>
              '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
        )
        .join('&');

    Future<({int statusCode, String body})?> runPostOnSession(
      _WarmOriginSession session,
    ) async {
      final controller = session.controller;
      if (controller == null || session.disposed || !session.ready) return null;
      session.touch(() => _disposeSession(origin));
      try {
        final res = await controller
            .callAsyncJavaScript(
              functionBody: '''
                const resp = await fetch(targetUrl, {
                  method: 'POST',
                  credentials: 'include',
                  headers: {
                    'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
                    'X-Requested-With': 'XMLHttpRequest'
                  },
                  body: formBody
                });
                const text = await resp.text();
                return JSON.stringify({ status: resp.status, body: text });
              ''',
              arguments: {
                'targetUrl': ajaxUrl,
                'formBody': encodedBody,
              },
            )
            .timeout(timeout);
        final raw = res?.value?.toString() ?? '';
        if (raw.isEmpty) return null;
        final decoded = jsonDecode(raw);
        if (decoded is! Map) return null;
        final status =
            decoded['status'] is num ? (decoded['status'] as num).toInt() : 200;
        final body = decoded['body']?.toString() ?? '';
        if (status == 403 || status == 503 || looksLikeChallenge(body, '')) {
          return null;
        }
        return (statusCode: status, body: body);
      } catch (_) {
        return null;
      }
    }

    // 1) Pakai sesi hangat jika sudah ada (~200-400ms tanpa reload HTML episode!)
    final existing = _sessions[origin];
    if (existing != null && existing.ready && !existing.disposed) {
      final fast = await runPostOnSession(existing);
      if (fast != null) return fast;
      _disposeSession(origin);
    }

    // 2) Boot sesi hangat di origin tersebut lalu kirim POST
    await _ensureWarmSession(
      origin: origin,
      bootUrl: originPageUrl,
      timeout: timeout,
    );
    final warmed = _sessions[origin];
    if (warmed != null && warmed.ready && !warmed.disposed) {
      return runPostOnSession(warmed);
    }
    return null;
  }

  void disposeAll() {
    for (final s in _sessions.values.toList()) {
      s.dispose();
    }
    _sessions.clear();
  }
}
