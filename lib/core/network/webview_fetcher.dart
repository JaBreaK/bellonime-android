import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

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

/// Fallback berbasis Chromium Android asli (`HeadlessInAppWebView`) khusus saat
/// Cloudflare WAF menolak TLS fingerprint Dart `HttpClient` (HTTP 403 / Managed Challenge).
/// Otomatis menangkap cookie (`cf_clearance`) & `User-Agent` agar request berikutnya
/// kembali melesat lewat HTTP native tanpa perlu membuka WebView lagi.
class WebViewDirectFetcher {
  Future<void> _serialLock = Future<void>.value();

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

  Future<T?> _enqueue<T>(Future<T?> Function() task) {
    final completer = Completer<T?>();
    _serialLock = _serialLock.then((_) async {
      try {
        completer.complete(await task());
      } catch (_) {
        completer.complete(null);
      }
    });
    return completer.future;
  }

  Future<WebViewFetchResult?> fetchHtml(
    String url, {
    String? referer,
    Duration timeout = const Duration(seconds: 15),
  }) {
    if (kIsWeb || !Platform.isAndroid) return Future.value(null);
    return _enqueue(() => _runFetchHtml(url, referer: referer, timeout: timeout));
  }

  Future<WebViewFetchResult?> _runFetchHtml(
    String url, {
    String? referer,
    required Duration timeout,
  }) async {
    final completer = Completer<WebViewFetchResult?>();
    HeadlessInAppWebView? headless;
    Timer? hardTimer;
    var finished = false;
    var polling = false;

    void finish(WebViewFetchResult? value) {
      if (finished) return;
      finished = true;
      hardTimer?.cancel();
      if (!completer.isCompleted) completer.complete(value);
      final h = headless;
      headless = null;
      if (h != null) {
        unawaited(h.dispose());
      }
    }

    Future<String> buildCookieHeader(WebUri targetUri) async {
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

    Future<void> inspectPage(
      InAppWebViewController controller,
      WebUri? loadedUrl,
    ) async {
      if (finished || polling) return;
      polling = true;
      try {
        final deadline = DateTime.now().add(const Duration(seconds: 9));
        while (!finished && DateTime.now().isBefore(deadline)) {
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
            final cookieHeader = await buildCookieHeader(loadedUrl ?? WebUri(url));
            finish(
              WebViewFetchResult(
                html: html,
                cookieHeader: cookieHeader,
                userAgent: uaRaw?.toString().trim() ?? '',
              ),
            );
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 550));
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
      headless = HeadlessInAppWebView(
        initialUrlRequest: URLRequest(
          url: WebUri(url),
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
        onLoadStop: (controller, loadedUrl) {
          unawaited(inspectPage(controller, loadedUrl));
        },
        onReceivedError: (controller, request, error) {
          if (request.isForMainFrame == true) {
            finish(null);
          }
        },
      );
      await headless?.run();
    } catch (_) {
      finish(null);
    }

    return completer.future;
  }

  /// Menjalankan POST form (`admin-ajax.php`) di dalam origin Chromium WebView asli
  /// agar membawa cookie `cf_clearance` dan TLS fingerprint browser.
  Future<({int statusCode, String body})?> postForm({
    required String originPageUrl,
    required String ajaxUrl,
    required Map<String, String> form,
    Duration timeout = const Duration(seconds: 14),
  }) {
    if (kIsWeb || !Platform.isAndroid) return Future.value(null);
    return _enqueue(
      () => _runPostForm(
        originPageUrl: originPageUrl,
        ajaxUrl: ajaxUrl,
        form: form,
        timeout: timeout,
      ),
    );
  }

  Future<({int statusCode, String body})?> _runPostForm({
    required String originPageUrl,
    required String ajaxUrl,
    required Map<String, String> form,
    required Duration timeout,
  }) async {
    final completer = Completer<({int statusCode, String body})?>();
    HeadlessInAppWebView? headless;
    Timer? hardTimer;
    var finished = false;
    var startedPost = false;

    void finish(({int statusCode, String body})? value) {
      if (finished) return;
      finished = true;
      hardTimer?.cancel();
      if (!completer.isCompleted) completer.complete(value);
      final h = headless;
      headless = null;
      if (h != null) {
        unawaited(h.dispose());
      }
    }

    hardTimer = Timer(timeout, () => finish(null));

    final encodedBody = form.entries
        .map(
          (e) =>
              '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
        )
        .join('&');

    try {
      headless = HeadlessInAppWebView(
        initialUrlRequest: URLRequest(url: WebUri(originPageUrl)),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          domStorageEnabled: true,
          blockNetworkImage: true,
          mediaPlaybackRequiresUserGesture: true,
          cacheEnabled: true,
        ),
        onLoadStop: (controller, _) async {
          if (finished || startedPost) return;
          final titleRaw =
              await controller.evaluateJavascript(source: 'document.title || ""');
          if (looksLikeChallenge('', titleRaw?.toString() ?? '')) return;

          startedPost = true;
          try {
            final res = await controller.callAsyncJavaScript(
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
            );
            final raw = res?.value?.toString() ?? '';
            if (raw.isNotEmpty) {
              final decoded = jsonDecode(raw);
              if (decoded is Map) {
                final status = decoded['status'] is num
                    ? (decoded['status'] as num).toInt()
                    : 200;
                final body = decoded['body']?.toString() ?? '';
                finish((statusCode: status, body: body));
                return;
              }
            }
            finish(null);
          } catch (_) {
            finish(null);
          }
        },
        onReceivedError: (controller, request, error) {
          if (request.isForMainFrame == true) {
            finish(null);
          }
        },
      );
      await headless?.run();
    } catch (_) {
      finish(null);
    }

    return completer.future;
  }
}
