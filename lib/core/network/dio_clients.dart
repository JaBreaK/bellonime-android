import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';

/// HTTP client langsung untuk seluruh sumber BelloNime (Samehadaku, Otakudesu, & Shinigami/Belloreaper)
/// tanpa server backend eksternal — dilengkapi:
/// - Auto-fallback DNS-over-HTTPS (Cloudflare `1.1.1.1` / Google `8.8.8.8`) saat ISP memblokir DNS
/// - Sinkronisasi otomatis daftar domain sumber dari `config/sources.json` (cache 6 jam)
/// - Deduplikasi request paralel & deteksi offline otomatis
class ApiClients {
  ApiClients({
    SharedPreferences? prefs,
    Dio? directClient,
    Dio? shngmClient,
  })  : _prefs = prefs,
        directDio = directClient ?? _createDirectDio(),
        shngmDio = shngmClient ?? _createShngmDio() {
    _loadCachedDomains();
    if (_prefs != null) {
      unawaited(refreshSourceDomainsIfNeeded());
    }
  }

  static const String sourceDomainsPrefsKey = 'bellonime_source_domains_v1';
  static const String _sourceDomainsTsKey = 'bellonime_source_domains_ts_v1';
  static const Duration _domainsTtl = Duration(hours: 6);
  static const Duration _dohCacheTtl = Duration(minutes: 15);

  static const List<String> _ispBlockMarkers = [
    'internetpositif',
    'trustpositif',
    'kominfo.go.id',
    'mercusuar.uzone',
    'lamanlabuh.aduankonten',
    'aduankonten.id',
    'blockpage',
    'situs diblokir',
    'website diblokir',
  ];

  final SharedPreferences? _prefs;
  final Dio directDio;
  final Dio shngmDio;
  Dio? _dohDio;
  Dio? _dohLookupDio;

  String _samehadakuBaseUrl = AppConstants.defaultSamehadakuBaseUrl;
  String _otakudesuBaseUrl = AppConstants.defaultOtakudesuBaseUrl;

  String get samehadakuBaseUrl => _samehadakuBaseUrl;
  String get otakudesuBaseUrl => _otakudesuBaseUrl;

  final Map<String, Future<Map<String, dynamic>?>> _inFlightJson = {};
  final Map<String, Future<String?>> _inFlightText = {};
  final Map<String, ({InternetAddress ip, DateTime expiresAt})> _dohCache = {};
  final Set<String> _dohHosts = {};

  /// Status offline ringan tanpa plugin eksternal, otomatis diperbarui dari hasil request.
  final ValueNotifier<bool> isOfflineNotifier = ValueNotifier<bool>(false);
  bool _probingOffline = false;
  bool _refreshingDomains = false;

  static String _cleanBaseUrl(String raw, String fallback) {
    final trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return fallback;
    if (uri.scheme != 'http' && uri.scheme != 'https') return fallback;
    return trimmed;
  }

  void _loadCachedDomains() {
    final raw = _prefs?.getString(sourceDomainsPrefsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      _applyDomainsMap(decoded);
    } catch (_) {}
  }

  void _applyDomainsMap(Map<dynamic, dynamic> map) {
    final sh = map['samehadaku']?.toString();
    final od = map['otakudesu']?.toString();
    final brApi = map['belloreaperApi']?.toString();
    if (sh != null && sh.isNotEmpty) {
      _samehadakuBaseUrl = _cleanBaseUrl(sh, _samehadakuBaseUrl);
    }
    if (od != null && od.isNotEmpty) {
      _otakudesuBaseUrl = _cleanBaseUrl(od, _otakudesuBaseUrl);
    }
    if (brApi != null && brApi.isNotEmpty) {
      final cleaned = _cleanBaseUrl(brApi, shngmDio.options.baseUrl);
      if (cleaned.isNotEmpty) {
        shngmDio.options.baseUrl = cleaned;
      }
    }
  }

  Future<void> refreshSourceDomainsIfNeeded({bool force = false}) async {
    if (_refreshingDomains) return;
    final lastTs = _prefs?.getInt(_sourceDomainsTsKey) ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (!force && lastTs > 0 && nowMs - lastTs < _domainsTtl.inMilliseconds) {
      return;
    }
    _refreshingDomains = true;
    try {
      final res = await directDio.get<dynamic>(
        AppConstants.remoteSourcesConfigUrl,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 8),
          sendTimeout: const Duration(seconds: 8),
        ),
      );
      final text = res.data?.toString() ?? '';
      if (text.isEmpty) return;
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        _applyDomainsMap(decoded);
        await _prefs?.setString(sourceDomainsPrefsKey, jsonEncode({
          'samehadaku': _samehadakuBaseUrl,
          'otakudesu': _otakudesuBaseUrl,
          'belloreaperApi': shngmDio.options.baseUrl,
        }));
        await _prefs?.setInt(_sourceDomainsTsKey, nowMs);
      }
    } catch (_) {
    } finally {
      _refreshingDomains = false;
    }
  }

  void _markOnline() {
    if (isOfflineNotifier.value) {
      isOfflineNotifier.value = false;
    }
  }

  Future<bool> checkOnlineNow() async {
    try {
      final result = await InternetAddress.lookup('dns.google')
          .timeout(const Duration(seconds: 3));
      final online = result.isNotEmpty && result.first.rawAddress.isNotEmpty;
      isOfflineNotifier.value = !online;
      return online;
    } catch (_) {
      // Fallback cek TCP singkat ke Cloudflare 1.1.1.1:443 jika DNS operator bermasalah
      try {
        final sock = await Socket.connect(
          InternetAddress('1.1.1.1'),
          443,
          timeout: const Duration(seconds: 3),
        );
        sock.destroy();
        isOfflineNotifier.value = false;
        return true;
      } catch (_) {
        isOfflineNotifier.value = true;
        return false;
      }
    }
  }

  void _scheduleOfflineCheck() {
    if (_probingOffline) return;
    _probingOffline = true;
    checkOnlineNow().whenComplete(() => _probingOffline = false);
  }

  static Dio _createDirectDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 18),
        followRedirects: true,
        maxRedirects: 5,
        headers: const {
          'User-Agent': AppConstants.scraperUserAgent,
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'id-ID,id;q=0.9,en-US;q=0.8,en;q=0.7',
        },
        responseType: ResponseType.plain,
        validateStatus: (status) =>
            status != null && status >= 200 && status < 400,
      ),
    );
  }

  static Dio _createShngmDio() {
    return Dio(
      BaseOptions(
        baseUrl: AppConstants.shngmBaseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
        headers: const {
          'Accept': 'application/json, text/plain, */*',
          'User-Agent': AppConstants.scraperUserAgent,
        },
        responseType: ResponseType.json,
        validateStatus: (status) =>
            status != null && status >= 200 && status < 300,
      ),
    );
  }

  Dio _getDohLookupDio() {
    return _dohLookupDio ??= Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
        headers: const {'Accept': 'application/dns-json'},
        responseType: ResponseType.plain,
        validateStatus: (s) => s != null && s >= 200 && s < 300,
      ),
    );
  }

  Future<InternetAddress?> _resolveDohAddress(String host) async {
    final normalized = host.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    final literal = InternetAddress.tryParse(normalized);
    if (literal != null) return literal;

    final cached = _dohCache[normalized];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.ip;
    }

    final dio = _getDohLookupDio();
    final endpoints = [
      'https://1.1.1.1/dns-query?name=${Uri.encodeQueryComponent(normalized)}&type=A',
      'https://8.8.8.8/resolve?name=${Uri.encodeQueryComponent(normalized)}&type=A',
    ];

    for (final url in endpoints) {
      try {
        final res = await dio.get<String>(url);
        final raw = res.data;
        if (raw == null || raw.isEmpty) continue;
        final decoded = jsonDecode(raw);
        if (decoded is! Map || decoded['Answer'] is! List) continue;
        for (final entry in decoded['Answer'] as List) {
          if (entry is! Map) continue;
          final type = entry['type'];
          if (type != 1) continue;
          final data = entry['data']?.toString().trim() ?? '';
          final addr = InternetAddress.tryParse(data);
          if (addr != null) {
            _dohCache[normalized] = (
              ip: addr,
              expiresAt: DateTime.now().add(_dohCacheTtl),
            );
            return addr;
          }
        }
      } catch (_) {}
    }
    return null;
  }

  Dio _getDohDio() {
    if (_dohDio != null) return _dohDio!;
    final dio = _createDirectDio();
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 12);
        client.connectionFactory =
            (Uri uri, String? proxyHost, int? proxyPort) async {
          final isHttps = uri.scheme.toLowerCase() == 'https';
          final port = uri.port > 0 ? uri.port : (isHttps ? 443 : 80);
          final resolvedIp = await _resolveDohAddress(uri.host);
          if (resolvedIp == null) {
            return isHttps
                ? SecureSocket.startConnect(uri.host, port)
                : Socket.startConnect(uri.host, port);
          }

          Future<Socket> openSocket() async {
            final raw = await Socket.connect(
              resolvedIp,
              port,
              timeout: const Duration(seconds: 10),
            );
            if (isHttps) {
              try {
                return await SecureSocket.secure(raw, host: uri.host);
              } catch (_) {
                raw.destroy();
                rethrow;
              }
            }
            return raw;
          }

          return ConnectionTask<Socket>.fromSocket(openSocket(), () {});
        };
        return client;
      },
    );
    _dohDio = dio;
    return dio;
  }

  static bool _looksLikeIspBlock(String body, Uri? finalUri) {
    final host = finalUri?.host.toLowerCase() ?? '';
    for (final marker in _ispBlockMarkers) {
      if (host.contains(marker)) return true;
    }
    if (body.length < 12000) {
      final low = body.toLowerCase();
      for (final marker in _ispBlockMarkers) {
        if (low.contains(marker)) return true;
      }
    }
    return false;
  }

  /// GET HTML/teks langsung ke situs sumber dengan coalescing + auto-fallback DoH.
  Future<String?> getDirectText(
    String url, {
    String? referer,
    CancelToken? cancelToken,
  }) {
    if (cancelToken != null) {
      return _executeDirectGet(url, referer: referer, cancelToken: cancelToken);
    }
    final existing = _inFlightText[url];
    if (existing != null) return existing;

    final future = _executeDirectGet(url, referer: referer).whenComplete(() {
      _inFlightText.remove(url);
    });
    _inFlightText[url] = future;
    return future;
  }

  Future<String?> _executeDirectGet(
    String url, {
    String? referer,
    CancelToken? cancelToken,
  }) async {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    final headers = <String, dynamic>{
      if (referer != null && referer.isNotEmpty) 'Referer': referer,
    };
    final opts = Options(
      headers: headers.isEmpty ? null : headers,
      responseType: ResponseType.plain,
    );

    final useDohFirst = host.isNotEmpty && _dohHosts.contains(host);
    final clients = useDohFirst
        ? <({Dio dio, bool isDoh})>[
            (dio: _getDohDio(), isDoh: true),
            (dio: directDio, isDoh: false),
          ]
        : <({Dio dio, bool isDoh})>[
            (dio: directDio, isDoh: false),
            (dio: _getDohDio(), isDoh: true),
          ];

    for (var i = 0; i < clients.length; i++) {
      final entry = clients[i];
      try {
        final res = await entry.dio.get<dynamic>(
          url,
          options: opts,
          cancelToken: cancelToken,
        );
        final body = res.data?.toString() ?? '';
        if (!entry.isDoh && _looksLikeIspBlock(body, res.realUri)) {
          if (host.isNotEmpty) _dohHosts.add(host);
          continue;
        }
        _markOnline();
        if (entry.isDoh && host.isNotEmpty) {
          _dohHosts.add(host);
        }
        return body;
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) return null;
        final status = e.response?.statusCode ?? 0;
        if (status == 404 || status == 410) {
          _markOnline();
          return null;
        }
        // Coba fallback DoH jika koneksi / DNS / TLS gagal atau 403/5xx
        if (i == 0) {
          continue;
        }
        if (status == 0) _scheduleOfflineCheck();
        return null;
      } catch (_) {
        if (i == 0) continue;
        return null;
      }
    }
    return null;
  }

  /// POST `application/x-www-form-urlencoded` (untuk `wp-admin/admin-ajax.php`) dengan auto-fallback DoH.
  Future<({int statusCode, String body})?> postDirectForm(
    String url,
    Map<String, String> form, {
    String? referer,
    CancelToken? cancelToken,
  }) async {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    final opts = Options(
      contentType: Headers.formUrlEncodedContentType,
      responseType: ResponseType.plain,
      headers: {
        'X-Requested-With': 'XMLHttpRequest',
        'Accept': '*/*',
        if (referer != null && referer.isNotEmpty) 'Referer': referer,
        if (referer != null && referer.isNotEmpty)
          'Origin': _extractOrigin(referer),
      },
      validateStatus: (s) => s != null && s >= 200 && s < 500,
    );

    final useDohFirst = host.isNotEmpty && _dohHosts.contains(host);
    final clients = useDohFirst
        ? <({Dio dio, bool isDoh})>[
            (dio: _getDohDio(), isDoh: true),
            (dio: directDio, isDoh: false),
          ]
        : <({Dio dio, bool isDoh})>[
            (dio: directDio, isDoh: false),
            (dio: _getDohDio(), isDoh: true),
          ];

    for (var i = 0; i < clients.length; i++) {
      final entry = clients[i];
      try {
        final res = await entry.dio.post<dynamic>(
          url,
          data: form,
          options: opts,
          cancelToken: cancelToken,
        );
        final status = res.statusCode ?? 0;
        final body = res.data?.toString() ?? '';
        if (!entry.isDoh && _looksLikeIspBlock(body, res.realUri)) {
          if (host.isNotEmpty) _dohHosts.add(host);
          continue;
        }
        _markOnline();
        return (statusCode: status, body: body);
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) return null;
        if (i == 0) continue;
        if ((e.response?.statusCode ?? 0) == 0) _scheduleOfflineCheck();
        return null;
      } catch (_) {
        if (i == 0) continue;
        return null;
      }
    }
    return null;
  }

  static String _extractOrigin(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return '';
    return '${uri.scheme}://${uri.host}';
  }

  /// GET JSON ke Shinigami API v1 dengan in-flight request deduplication.
  Future<Map<String, dynamic>?> getShngmJson(
    String path, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) {
    if (cancelToken != null) {
      return _executeShngmGet(
        path,
        queryParameters: queryParameters,
        cancelToken: cancelToken,
      );
    }
    final key = _buildKey(path, queryParameters);
    final existing = _inFlightJson[key];
    if (existing != null) return existing;

    final future =
        _executeShngmGet(path, queryParameters: queryParameters).whenComplete(() {
      _inFlightJson.remove(key);
    });
    _inFlightJson[key] = future;
    return future;
  }

  Future<Map<String, dynamic>?> _executeShngmGet(
    String path, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await shngmDio.get<dynamic>(
          path,
          queryParameters: queryParameters,
          cancelToken: cancelToken,
        );
        _markOnline();
        if (res.data is Map<String, dynamic>) {
          return res.data as Map<String, dynamic>;
        }
        return null;
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) return null;
        final status = e.response?.statusCode ?? 0;
        final isRetriable = status == 0 || status >= 500;
        if (attempt == 0 && isRetriable) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
          continue;
        }
        if (status == 0) _scheduleOfflineCheck();
        return null;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static String _buildKey(String path, Map<String, dynamic>? params) {
    if (params == null || params.isEmpty) return path;
    final entries = params.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    final qs = entries.map((e) => '${e.key}=${e.value}').join('&');
    return '$path?$qs';
  }
}
