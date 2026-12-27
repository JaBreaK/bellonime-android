import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';
import 'sni_fragment_relay.dart';
import 'url_guard.dart';
import 'webview_fetcher.dart';
import 'windows_curl_client.dart';

/// HTTP client langsung 3-lapis untuk seluruh sumber BelloNime (Samehadaku, Otakudesu, & Belloreaper)
/// tanpa server backend eksternal:
/// 1) Direct HTTPS dengan header Chrome lengkap + cookie sesi persisten
/// 2) Auto-fallback DoH (`1.1.1.1` / `8.8.8.8`) + TLS ClientHello SNI fragmentation (tembus blokir DNS & DPI SNI ISP)
/// 3) Auto-fallback Chromium Android `HeadlessInAppWebView` (tembus Cloudflare 403 / JS challenge + tangkap `cf_clearance`)
class ApiClients {
  ApiClients({
    SharedPreferences? prefs,
    Dio? directClient,
    Dio? shngmClient,
  })  : _prefs = prefs,
        _allowNativeCurl = directClient == null && WindowsCurlClient.isSupported,
        directDio = directClient ?? _createDirectDio(),
        shngmDio = shngmClient ?? _createShngmDio() {
    _loadCachedDomains();
    _loadPersistedNetworkState();
    if (_prefs != null) {
      unawaited(refreshSourceDomainsIfNeeded());
      unawaited(_prewarmDohHosts());
    }
  }

  static const String sourceDomainsPrefsKey = 'bellonime_source_domains_v1';
  static const String _sourceDomainsTsKey = 'bellonime_source_domains_ts_v1';
  static const String _dohHostsPrefsKey = 'bellonime_doh_hosts_v1';
  static const String _nativeHttpHostsPrefsKey = 'bellonime_native_http_hosts_v1';
  static const String _cfSessionsPrefsKey = 'bellonime_cf_sessions_v1';
  static const Duration _domainsTtl = Duration(hours: 6);
  static const Duration _dohCacheTtl = Duration(minutes: 20);
  static const Duration _cfSessionTtl = Duration(hours: 2);
  static const Duration _htmlCacheTtl = Duration(minutes: 3);
  static const int _maxHtmlCacheEntries = 60;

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

  static const List<String> _cfChallengeMarkers = [
    'just a moment',
    'cf-browser-verification',
    'checking your browser',
    'challenge-platform',
    'cf_chl_opt',
    'attention required! | cloudflare',
  ];

  // Shared static state agar `CachedNetworkImage` / `HttpOverrides` ikut menembus DPI & memakai cookie Cloudflare
  static final Set<String> _sharedDohHosts = {};
  static final Map<String, ({InternetAddress ip, DateTime expiresAt})>
      _sharedDohCache = {};
  static final Map<String, Future<InternetAddress?>> _sharedDohInFlight = {};
  static final Map<String, String> _sharedHostCookies = {};
  static final Map<String, String> _sharedHostUserAgents = {};
  static Dio? _sharedDohLookupDio;

  static bool isDohPreferredHost(String host) {
    final normalized = host.trim().toLowerCase();
    return normalized.isNotEmpty && _sharedDohHosts.contains(normalized);
  }

  /// Header optimal untuk `CachedNetworkImage` (ikut sertakan cookie & UA sesi Cloudflare jika ada).
  static Map<String, String> imageHeadersFor(String targetUrl) {
    final uri = Uri.tryParse(targetUrl);
    if (uri != null && uri.hasScheme && uri.host.isNotEmpty) {
      final host = uri.host.toLowerCase();
      final ua = _sharedHostUserAgents[host];
      final cookie = _sharedHostCookies[host];
      return {
        'User-Agent': (ua != null && ua.isNotEmpty) ? ua : AppConstants.scraperUserAgent,
        'Referer': '${uri.scheme}://${uri.host}/',
        if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      };
    }
    return const {'User-Agent': AppConstants.scraperUserAgent};
  }

  /// `HttpOverrides` global untuk gambar/asset (`CachedNetworkImage`) agar host terblokir ISP
  /// otomatis melewati DoH + SNI Fragmentation tanpa hang/No Cover.
  static HttpOverrides createImageHttpOverrides() => _DohAwareHttpOverrides();

  static Dio _getSharedDohLookupDio() {
    return _sharedDohLookupDio ??= Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 4),
        receiveTimeout: const Duration(seconds: 4),
        headers: const {'Accept': 'application/dns-json'},
        responseType: ResponseType.plain,
        validateStatus: (s) => s != null && s >= 200 && s < 300,
      ),
    );
  }

  static Future<InternetAddress?> resolveSharedDohAddress(String host) async {
    final normalized = host.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    final literal = InternetAddress.tryParse(normalized);
    if (literal != null) return literal;

    final cached = _sharedDohCache[normalized];
    if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
      return cached.ip;
    }

    final inFlight = _sharedDohInFlight[normalized];
    if (inFlight != null) return inFlight;

    final future = () async {
      final dio = _getSharedDohLookupDio();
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
            if (entry['type'] != 1) continue;
            final data = entry['data']?.toString().trim() ?? '';
            final addr = InternetAddress.tryParse(data);
            if (addr != null) {
              _sharedDohCache[normalized] = (
                ip: addr,
                expiresAt: DateTime.now().add(_dohCacheTtl),
              );
              return addr;
            }
          }
        } catch (_) {}
      }
      return null;
    }().whenComplete(() => _sharedDohInFlight.remove(normalized));

    _sharedDohInFlight[normalized] = future;
    return future;
  }

  final SharedPreferences? _prefs;
  final bool _allowNativeCurl;
  final Dio directDio;
  final Dio shngmDio;
  final WebViewDirectFetcher _webViewFetcher = WebViewDirectFetcher();
  Dio? _dohDio;

  String _samehadakuBaseUrl = AppConstants.defaultSamehadakuBaseUrl;
  String _otakudesuBaseUrl = AppConstants.defaultOtakudesuBaseUrl;
  String _sokujaBaseUrl = AppConstants.defaultSokujaBaseUrl;

  String get samehadakuBaseUrl => _samehadakuBaseUrl;
  String get otakudesuBaseUrl => _otakudesuBaseUrl;
  String get sokujaBaseUrl => _sokujaBaseUrl;

  final Map<String, Future<Map<String, dynamic>?>> _inFlightJson = {};
  final Map<String, Future<String?>> _inFlightText = {};
  final Map<String, ({String body, DateTime expiresAt})> _htmlCache = {};
  final Set<String> _dohHosts = {};
  final Set<String> _nativeHttpHosts = {};
  final Set<String> _webViewHosts = {};
  final Map<String, String> _hostCookies = {};
  final Map<String, String> _hostUserAgents = {};
  final Map<String, Future<void>> _cfUnlockInFlight = {};

  /// Status offline ringan tanpa plugin eksternal, otomatis diperbarui dari hasil request.
  final ValueNotifier<bool> isOfflineNotifier = ValueNotifier<bool>(false);
  bool _probingOffline = false;
  bool _refreshingDomains = false;

  /// Config domain remote hanya diterima bila HTTPS ke host publik
  /// (lihat [UrlGuard]); selain itu fallback bawaan yang dipakai, jadi
  /// config kompromi tidak bisa mengarahkan aplikasi ke http polos,
  /// IP privat/localhost, atau host mencurigakan.
  static String _cleanBaseUrl(String raw, String fallback) {
    final trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !UrlGuard.isSafeRemoteConfigUrl(uri)) return fallback;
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

  void _loadPersistedNetworkState() {
    final savedDoh = _prefs?.getStringList(_dohHostsPrefsKey);
    if (savedDoh != null && savedDoh.isNotEmpty) {
      for (final h in savedDoh) {
        final norm = h.trim().toLowerCase();
        if (norm.isNotEmpty) {
          _dohHosts.add(norm);
          _sharedDohHosts.add(norm);
        }
      }
    }

    final savedNative = _prefs?.getStringList(_nativeHttpHostsPrefsKey);
    if (savedNative != null && savedNative.isNotEmpty) {
      for (final h in savedNative) {
        final norm = h.trim().toLowerCase();
        if (norm.isNotEmpty) {
          _nativeHttpHosts.add(norm);
        }
      }
    }

    final rawSessions = _prefs?.getString(_cfSessionsPrefsKey);
    if (rawSessions != null && rawSessions.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawSessions);
        if (decoded is Map) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          decoded.forEach((k, v) {
            if (v is! Map) return;
            final exp = v['expiresAt'] is num ? (v['expiresAt'] as num).toInt() : 0;
            if (exp <= nowMs) return;
            final host = k.toString().trim().toLowerCase();
            final cookie = (v['cookie'] ?? '').toString().trim();
            final ua = (v['ua'] ?? '').toString().trim();
            if (host.isEmpty) return;
            if (cookie.isNotEmpty) {
              _hostCookies[host] = cookie;
              _sharedHostCookies[host] = cookie;
            }
            if (ua.isNotEmpty) {
              _hostUserAgents[host] = ua;
              _sharedHostUserAgents[host] = ua;
            }
          });
        }
      } catch (_) {}
    }
  }

  void _rememberDohHost(String host) {
    final norm = host.trim().toLowerCase();
    if (norm.isEmpty) return;
    _sharedDohHosts.add(norm);
    if (_dohHosts.add(norm)) {
      final prefs = _prefs;
      if (prefs != null) {
        final list = _dohHosts.take(16).toList();
        unawaited(prefs.setStringList(_dohHostsPrefsKey, list));
      }
    }
  }

  void _rememberNativeHttpHost(String host) {
    final norm = host.trim().toLowerCase();
    if (norm.isEmpty) return;
    if (_nativeHttpHosts.add(norm)) {
      final prefs = _prefs;
      if (prefs != null) {
        final list = _nativeHttpHosts.take(16).toList();
        unawaited(prefs.setStringList(_nativeHttpHostsPrefsKey, list));
      }
    }
  }

  bool _shouldPreferNativeHttp(String host) {
    if (!_allowNativeCurl || host.isEmpty) return false;
    if (_nativeHttpHosts.contains(host)) return true;
    final shHost = Uri.tryParse(_samehadakuBaseUrl)?.host.toLowerCase() ?? '';
    final skHost = Uri.tryParse(_sokujaBaseUrl)?.host.toLowerCase() ?? '';
    return (shHost.isNotEmpty && host == shHost) ||
        (skHost.isNotEmpty && host == skHost);
  }

  Map<String, String> _buildNativeHeaders(
    String host, {
    String? referer,
    Map<String, String>? extra,
  }) {
    final ua = _hostUserAgents[host];
    final cookie = _hostCookies[host];
    return {
      'User-Agent': (ua != null && ua.isNotEmpty) ? ua : AppConstants.scraperUserAgent,
      'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      'Accept-Language': 'id-ID,id;q=0.9,en-US;q=0.8,en;q=0.7',
      if (referer != null && referer.isNotEmpty)
        'Referer': referer.endsWith('/') ? referer : '$referer/',
      if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
      if (extra != null) ...extra,
    };
  }

  Future<({String? body, bool cfBlocked, bool notFound, bool networkZero})>
      _tryNativeGet(
    String url, {
    required String host,
    String? referer,
    CancelToken? cancelToken,
  }) async {
    if (!_allowNativeCurl || cancelToken?.isCancelled == true) {
      return (body: null, cfBlocked: false, notFound: false, networkZero: false);
    }

    final headers = _buildNativeHeaders(host, referer: referer);
    InternetAddress? resolveIp;
    if (host.isNotEmpty && _dohHosts.contains(host)) {
      resolveIp = await resolveSharedDohAddress(host);
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      final res = await WindowsCurlClient.get(
        url,
        headers: headers,
        resolveIp: resolveIp,
        cancelToken: cancelToken,
      );
      if (cancelToken?.isCancelled == true) {
        return (body: null, cfBlocked: false, notFound: false, networkZero: false);
      }
      if (res == null || res.statusCode == 0) {
        if (attempt == 0 && resolveIp == null && host.isNotEmpty) {
          resolveIp = await resolveSharedDohAddress(host);
          if (resolveIp != null) continue;
        }
        return (body: null, cfBlocked: false, notFound: false, networkZero: true);
      }

      final finalUri = Uri.tryParse(res.finalUrl);
      if (resolveIp == null && _looksLikeIspBlock(res.body, finalUri)) {
        if (host.isNotEmpty) _rememberDohHost(host);
        if (attempt == 0 && host.isNotEmpty) {
          resolveIp = await resolveSharedDohAddress(host);
          if (resolveIp != null) continue;
        }
        return (body: null, cfBlocked: false, notFound: false, networkZero: true);
      }

      if (res.statusCode == 404 || res.statusCode == 410) {
        _markOnline();
        return (body: null, cfBlocked: false, notFound: true, networkZero: false);
      }

      if (res.statusCode == 403 ||
          res.statusCode == 503 ||
          _looksLikeCloudflareChallenge(res.body)) {
        return (body: null, cfBlocked: true, notFound: false, networkZero: false);
      }

      if (res.statusCode >= 200 && res.statusCode < 400 && res.body.isNotEmpty) {
        _markOnline();
        if (host.isNotEmpty) {
          _rememberNativeHttpHost(host);
          if (resolveIp != null) _rememberDohHost(host);
        }
        _storeHtmlCache(url, res.body);
        return (body: res.body, cfBlocked: false, notFound: false, networkZero: false);
      }

      return (body: null, cfBlocked: false, notFound: false, networkZero: false);
    }

    return (body: null, cfBlocked: false, notFound: false, networkZero: false);
  }

  Future<({int statusCode, String body})?> _tryNativePost(
    String url,
    Map<String, String> form, {
    required String host,
    String? referer,
    required String origin,
    CancelToken? cancelToken,
  }) async {
    if (!_allowNativeCurl || cancelToken?.isCancelled == true) return null;

    final headers = _buildNativeHeaders(
      host,
      referer: referer,
      extra: {
        'X-Requested-With': 'XMLHttpRequest',
        'Accept': '*/*',
        if (origin.isNotEmpty) 'Origin': origin,
      },
    );
    InternetAddress? resolveIp;
    if (host.isNotEmpty && _dohHosts.contains(host)) {
      resolveIp = await resolveSharedDohAddress(host);
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      final res = await WindowsCurlClient.postForm(
        url,
        form,
        headers: headers,
        resolveIp: resolveIp,
        cancelToken: cancelToken,
      );
      if (cancelToken?.isCancelled == true) return null;
      if (res == null || res.statusCode == 0) {
        if (attempt == 0 && resolveIp == null && host.isNotEmpty) {
          resolveIp = await resolveSharedDohAddress(host);
          if (resolveIp != null) continue;
        }
        return null;
      }

      final finalUri = Uri.tryParse(res.finalUrl);
      if (resolveIp == null && _looksLikeIspBlock(res.body, finalUri)) {
        if (host.isNotEmpty) _rememberDohHost(host);
        if (attempt == 0 && host.isNotEmpty) {
          resolveIp = await resolveSharedDohAddress(host);
          if (resolveIp != null) continue;
        }
        return null;
      }

      if (_looksLikeCloudflareChallenge(res.body) ||
          ((res.statusCode == 403 || res.statusCode == 503) &&
              res.body.toLowerCase().contains('cloudflare'))) {
        return null;
      }

      if (res.statusCode >= 200 && res.statusCode < 300) {
        _markOnline();
        if (host.isNotEmpty) {
          _rememberNativeHttpHost(host);
          if (resolveIp != null) _rememberDohHost(host);
        }
        return (statusCode: res.statusCode, body: res.body);
      }
      return (statusCode: res.statusCode, body: res.body);
    }

    return null;
  }

  void _rememberHostSession(String host, {String? cookie, String? userAgent}) {
    final norm = host.trim().toLowerCase();
    if (norm.isEmpty) return;
    var changed = false;
    if (cookie != null && cookie.isNotEmpty && _hostCookies[norm] != cookie) {
      _hostCookies[norm] = cookie;
      _sharedHostCookies[norm] = cookie;
      changed = true;
    }
    if (userAgent != null &&
        userAgent.isNotEmpty &&
        _hostUserAgents[norm] != userAgent) {
      _hostUserAgents[norm] = userAgent;
      _sharedHostUserAgents[norm] = userAgent;
      changed = true;
    }
    final prefs = _prefs;
    if (!changed || prefs == null) return;
    final expMs = DateTime.now().add(_cfSessionTtl).millisecondsSinceEpoch;
    final payload = <String, dynamic>{};
    for (final h in {..._hostCookies.keys, ..._hostUserAgents.keys}) {
      payload[h] = {
        'cookie': _hostCookies[h] ?? '',
        'ua': _hostUserAgents[h] ?? '',
        'expiresAt': expMs,
      };
    }
    unawaited(prefs.setString(_cfSessionsPrefsKey, jsonEncode(payload)));
  }

  Future<void> _prewarmDohHosts() async {
    if (_dohHosts.isEmpty) return;
    for (final h in _dohHosts.take(4)) {
      unawaited(resolveSharedDohAddress(h));
    }
  }

  void _applyDomainsMap(Map<dynamic, dynamic> map) {
    final sh = map['samehadaku']?.toString();
    final od = map['otakudesu']?.toString();
    final sk = map['sokuja']?.toString();
    final brApi = map['belloreaperApi']?.toString();
    final brCdn = map['belloreaperCdn']?.toString();
    if (sh != null && sh.isNotEmpty) {
      _samehadakuBaseUrl = _cleanBaseUrl(sh, _samehadakuBaseUrl);
    }
    if (od != null && od.isNotEmpty) {
      _otakudesuBaseUrl = _cleanBaseUrl(od, _otakudesuBaseUrl);
    }
    if (sk != null && sk.isNotEmpty) {
      _sokujaBaseUrl = _cleanBaseUrl(sk, _sokujaBaseUrl);
    }
    if (brApi != null && brApi.isNotEmpty) {
      final cleaned = _cleanBaseUrl(brApi, shngmDio.options.baseUrl);
      if (cleaned.isNotEmpty) {
        shngmDio.options.baseUrl = cleaned;
      }
    }
    if (brCdn != null && brCdn.isNotEmpty) {
      // CDN manga ikut pindah bersama config; sebelumnya kunci ini diabaikan
      // sehingga gambar chapter tetap menembak CDN lama.
      AppConstants.shngmCdn = _cleanBaseUrl(brCdn, AppConstants.shngmCdn);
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
          receiveTimeout: const Duration(seconds: 6),
          sendTimeout: const Duration(seconds: 6),
        ),
      );
      final text = res.data?.toString() ?? '';
      if (text.isEmpty) return;
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        _applyDomainsMap(decoded);
        await _prefs?.setString(
          sourceDomainsPrefsKey,
          jsonEncode({
            'samehadaku': _samehadakuBaseUrl,
            'otakudesu': _otakudesuBaseUrl,
            'sokuja': _sokujaBaseUrl,
            'belloreaperApi': shngmDio.options.baseUrl,
            'belloreaperCdn': AppConstants.shngmCdn,
          }),
        );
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
        // Timeout connect ringkas agar host terblokir ISP langsung failover ke DoH+SNI tanpa hang 12 detik.
        connectTimeout: const Duration(milliseconds: 4500),
        receiveTimeout: const Duration(seconds: 12),
        followRedirects: true,
        maxRedirects: 5,
        headers: const {
          'User-Agent': AppConstants.scraperUserAgent,
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8',
          'Accept-Language': 'id-ID,id;q=0.9,en-US;q=0.8,en;q=0.7',
          'Sec-Ch-Ua':
              '"Google Chrome";v="131", "Chromium";v="131", "Not_A Brand";v="24"',
          'Sec-Ch-Ua-Mobile': '?0',
          'Sec-Ch-Ua-Platform': '"Windows"',
          'Sec-Fetch-Dest': 'document',
          'Sec-Fetch-Mode': 'navigate',
          'Sec-Fetch-Site': 'same-origin',
          'Upgrade-Insecure-Requests': '1',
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
        connectTimeout: const Duration(seconds: 7),
        receiveTimeout: const Duration(seconds: 12),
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

  /// Dio lapis-2: DoH (`1.1.1.1`/`8.8.8.8`) + TLS ClientHello SNI fragmentation.
  /// Otomatis menembus blokir DNS maupun DPI TLS-SNI operator ISP Indonesia.
  Dio _getDohFragmentDio() {
    if (_dohDio != null) return _dohDio!;
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 7),
        receiveTimeout: const Duration(seconds: 14),
        followRedirects: true,
        maxRedirects: 5,
        headers: _createDirectDio().options.headers,
        responseType: ResponseType.plain,
        validateStatus: (status) =>
            status != null && status >= 200 && status < 400,
      ),
    );
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 7);
        client.connectionFactory =
            (Uri uri, String? proxyHost, int? proxyPort) async {
          final isHttps = uri.scheme.toLowerCase() == 'https';
          final port = uri.port > 0 ? uri.port : (isHttps ? 443 : 80);
          final resolvedIp = await resolveSharedDohAddress(uri.host);
          if (resolvedIp == null) {
            return isHttps
                ? SecureSocket.startConnect(uri.host, port)
                : Socket.startConnect(uri.host, port);
          }

          if (isHttps) {
            return ConnectionTask.fromSocket<Socket>(
              connectWithSniFragmentation(
                targetIp: resolvedIp,
                port: port,
                sniHost: uri.host,
              ),
              () {},
            );
          }
          return Socket.startConnect(resolvedIp, port);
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
    if (body.length < 15000) {
      final low = body.toLowerCase();
      for (final marker in _ispBlockMarkers) {
        if (low.contains(marker)) return true;
      }
    }
    return false;
  }

  static bool _looksLikeCloudflareChallenge(String body) {
    if (body.isEmpty) return true;
    if (body.length < 25000) {
      final low = body.toLowerCase();
      for (final marker in _cfChallengeMarkers) {
        if (low.contains(marker)) return true;
      }
    }
    return false;
  }

  Map<String, dynamic> _buildRequestHeaders(
    String host, {
    String? referer,
    Map<String, dynamic>? extra,
  }) {
    final map = <String, dynamic>{
      if (extra != null) ...extra,
    };
    if (referer != null && referer.isNotEmpty) {
      map['Referer'] = referer.endsWith('/') ? referer : '$referer/';
    }
    final cookie = _hostCookies[host];
    if (cookie != null && cookie.isNotEmpty) {
      map['Cookie'] = cookie;
    }
    final ua = _hostUserAgents[host];
    if (ua != null && ua.isNotEmpty) {
      map['User-Agent'] = ua;
    }
    return map;
  }

  // Batas waktu total per rantai fallback, bukan per lapis, agar tumpukan
  // Direct + DoH + native + WebView tidak menggantung ~100 detik.
  static const Duration _directGetDeadline = Duration(seconds: 35);
  static const Duration _directPostDeadline = Duration(seconds: 30);
  static const Duration _jsonDeadline = Duration(seconds: 20);

  Future<T> _withDeadline<T>(
    Duration deadline,
    CancelToken? callerToken,
    Future<T> Function(CancelToken token) run,
    T onTimeout,
  ) async {
    final token = CancelToken();
    final timer = Timer(deadline, () => token.cancel('deadline'));
    if (callerToken != null) {
      unawaited(
        callerToken.whenCancel.then((_) {
          if (!token.isCancelled) token.cancel('caller');
        }),
      );
    }
    try {
      return await run(token).timeout(
        deadline + const Duration(seconds: 2),
        onTimeout: () => onTimeout,
      );
    } catch (_) {
      return onTimeout;
    } finally {
      timer.cancel();
    }
  }

  void _storeHtmlCache(String url, String body) {
    // Jangan cache body parsial / soft-error: halaman challenge, blokir ISP,
    // respons mungil, atau HTML terpotong tanpa penutup.
    if (body.length < 512) return;
    if (_looksLikeCloudflareChallenge(body)) return;
    if (_looksLikeIspBlock(body, Uri.tryParse(url))) return;
    final low = body.toLowerCase();
    if (low.contains('<html') && !low.contains('</html>')) return;
    if (_htmlCache.length >= _maxHtmlCacheEntries) {
      _htmlCache.remove(_htmlCache.keys.first);
    }
    _htmlCache[url] = (
      body: body,
      expiresAt: DateTime.now().add(_htmlCacheTtl),
    );
  }

  /// GET HTML/teks langsung ke situs sumber dengan cache 90 detik + 3-lapis self-healing:
  /// Direct -> DoH + SNI Fragmentation -> Android Chromium HeadlessInAppWebView.
  Future<String?> getDirectText(
    String url, {
    String? referer,
    CancelToken? cancelToken,
    bool forceRefresh = false,
    bool allowWebViewFallback = true,
  }) {
    if (!forceRefresh) {
      final cached = _htmlCache[url];
      if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
        return Future.value(cached.body);
      }
    }
    if (cancelToken != null) {
      return _withDeadline<String?>(
        _directGetDeadline,
        cancelToken,
        (token) => _executeDirectGet(
          url,
          referer: referer,
          cancelToken: token,
          allowWebViewFallback: allowWebViewFallback,
        ),
        null,
      );
    }
    final inFlightKey = allowWebViewFallback ? url : 'bg::$url';
    final existing = _inFlightText[inFlightKey] ?? _inFlightText[url];
    if (existing != null) return existing;

    final future = _withDeadline<String?>(
      _directGetDeadline,
      null,
      (token) => _executeDirectGet(
        url,
        referer: referer,
        cancelToken: token,
        allowWebViewFallback: allowWebViewFallback,
      ),
      null,
    ).whenComplete(() {
      _inFlightText.remove(inFlightKey);
    });
    _inFlightText[inFlightKey] = future;
    return future;
  }

  Future<String?> _executeDirectGet(
    String url, {
    String? referer,
    CancelToken? cancelToken,
    bool allowWebViewFallback = true,
  }) async {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    var triedNative = false;
    var sawCloudflare403 = false;
    var sawNetworkZero = false;

    // Lapis 0 (khusus Windows): host yang diketahui lolos WinSSL/SChannel langsung pakai
    // `WindowsCurlClient` (~350-450ms, gzip) tanpa buang waktu 403 di BoringSSL Dart.
    if (_shouldPreferNativeHttp(host)) {
      triedNative = true;
      final nativeRes = await _tryNativeGet(
        url,
        host: host,
        referer: referer,
        cancelToken: cancelToken,
      );
      if (cancelToken?.isCancelled == true) return null;
      if (nativeRes.body != null) return nativeRes.body;
      if (nativeRes.notFound) return null;
      if (nativeRes.cfBlocked) sawCloudflare403 = true;
      if (nativeRes.networkZero) sawNetworkZero = true;
    }

    // Jika host sudah ditandai khusus WebView (dan native SChannel tidak tersedia/gagal),
    // langsung ke warm WebView pool jika kita belum punya cookie segar.
    final skipDioForKnownWebView = host.isNotEmpty &&
        _webViewHosts.contains(host) &&
        !_allowNativeCurl &&
        allowWebViewFallback;

    if (!skipDioForKnownWebView && !sawCloudflare403) {
      final headers = _buildRequestHeaders(host, referer: referer);
      final opts = Options(
        headers: headers.isEmpty ? null : headers,
        responseType: ResponseType.plain,
      );

      final useDohFirst = host.isNotEmpty && _dohHosts.contains(host);
      final clients = useDohFirst
          ? <({Dio dio, bool isDoh})>[
              (dio: _getDohFragmentDio(), isDoh: true),
              (dio: directDio, isDoh: false),
            ]
          : <({Dio dio, bool isDoh})>[
              (dio: directDio, isDoh: false),
              (dio: _getDohFragmentDio(), isDoh: true),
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
            if (host.isNotEmpty) _rememberDohHost(host);
            continue;
          }
          if (_looksLikeCloudflareChallenge(body)) {
            sawCloudflare403 = true;
            // Koneksi sudah mencapai Cloudflare; DoH+SNI tidak akan mengubah TLS fingerprint.
            break;
          }
          _markOnline();
          if (entry.isDoh && host.isNotEmpty) {
            _rememberDohHost(host);
          }
          _storeHtmlCache(url, body);
          return body;
        } on DioException catch (e) {
          if (CancelToken.isCancel(e)) return null;
          final status = e.response?.statusCode ?? 0;
          if (status == 404 || status == 410) {
            _markOnline();
            return null;
          }
          if (status == 403 || status == 503) {
            sawCloudflare403 = true;
            // Cloudflare sudah merespons; tidak perlu buang waktu round-trip DoH+SNI kedua.
            break;
          }
          if (status == 0) {
            sawNetworkZero = true;
          }
          continue;
        } catch (_) {
          continue;
        }
      }
    }

    // Jika Dio kena Cloudflare 403 di Windows dan native SChannel belum dicoba, coba dulu (~380ms)
    // sebelum harus membuka Chromium HeadlessInAppWebView.
    if (sawCloudflare403 && !triedNative && _allowNativeCurl) {
      triedNative = true;
      final nativeRes = await _tryNativeGet(
        url,
        host: host,
        referer: referer,
        cancelToken: cancelToken,
      );
      if (cancelToken?.isCancelled == true) return null;
      if (nativeRes.body != null) return nativeRes.body;
      if (nativeRes.notFound) return null;
    }

    // Lapis 3: Chromium WebView asli (untuk Cloudflare 403 / Managed Challenge / TLS JA3).
    // Dilewati untuk task latar belakang (mis. cek notifikasi bookmark) agar tidak menahan navigasi user.
    if (allowWebViewFallback &&
        cancelToken?.isCancelled != true &&
        (sawCloudflare403 || _webViewHosts.contains(host) || sawNetworkZero)) {
      final hadCookieBefore = host.isNotEmpty && _hostCookies.containsKey(host);

      // Jika request lain sedang membuka sesi Cloudflare untuk host ini, tunggu lalu coba fast Dio lagi
      if (host.isNotEmpty &&
          !hadCookieBefore &&
          _cfUnlockInFlight.containsKey(host)) {
        await _cfUnlockInFlight[host];
        if (cancelToken?.isCancelled == true) return null;
        if (_hostCookies.containsKey(host)) {
          final retryHeaders = _buildRequestHeaders(host, referer: referer);
          final retryDio =
              _dohHosts.contains(host) ? _getDohFragmentDio() : directDio;
          try {
            final res = await retryDio.get<dynamic>(
              url,
              options: Options(
                headers: retryHeaders,
                responseType: ResponseType.plain,
              ),
              cancelToken: cancelToken,
            );
            final body = res.data?.toString() ?? '';
            if (body.isNotEmpty &&
                !_looksLikeIspBlock(body, res.realUri) &&
                !_looksLikeCloudflareChallenge(body)) {
              _markOnline();
              _storeHtmlCache(url, body);
              return body;
            }
          } catch (_) {}
        }
      }

      Completer<void>? unlockCompleter;
      if (host.isNotEmpty && !_cfUnlockInFlight.containsKey(host)) {
        unlockCompleter = Completer<void>();
        _cfUnlockInFlight[host] = unlockCompleter.future;
      }
      try {
        final wvRes = await _webViewFetcher.fetchHtml(url, referer: referer);
        if (wvRes != null && wvRes.html.isNotEmpty) {
          _markOnline();
          if (host.isNotEmpty) {
            _rememberHostSession(
              host,
              cookie: wvRes.cookieHeader,
              userAgent: wvRes.userAgent,
            );
            _webViewHosts.add(host);
          }
          _storeHtmlCache(url, wvRes.html);
          return wvRes.html;
        }
      } finally {
        if (unlockCompleter != null) {
          _cfUnlockInFlight.remove(host);
          if (!unlockCompleter.isCompleted) unlockCompleter.complete();
        }
      }
    }

    if (sawNetworkZero && !sawCloudflare403) {
      _scheduleOfflineCheck();
    }
    return null;
  }

  /// POST `application/x-www-form-urlencoded` (untuk `wp-admin/admin-ajax.php`)
  /// dengan 3-lapis fallback (Direct -> DoH+SNI Fragment -> Chromium WebView fetch).
  Future<({int statusCode, String body})?> postDirectForm(
    String url,
    Map<String, String> form, {
    String? referer,
    CancelToken? cancelToken,
  }) {
    return _withDeadline<({int statusCode, String body})?>(
      _directPostDeadline,
      cancelToken,
      (token) => _executePostDirectForm(
        url,
        form,
        referer: referer,
        cancelToken: token,
      ),
      null,
    );
  }

  Future<({int statusCode, String body})?> _executePostDirectForm(
    String url,
    Map<String, String> form, {
    String? referer,
    CancelToken? cancelToken,
  }) async {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    final origin = _extractOrigin(referer ?? url);
    var triedNative = false;

    // Lapis 0 (khusus Windows): langsung POST lewat Windows SChannel untuk host Cloudflare (~0.9-1.3s).
    if (_shouldPreferNativeHttp(host)) {
      triedNative = true;
      final nativeResp = await _tryNativePost(
        url,
        form,
        host: host,
        referer: referer,
        origin: origin,
        cancelToken: cancelToken,
      );
      if (cancelToken?.isCancelled == true) return null;
      if (nativeResp != null) return nativeResp;
    }

    final headers = _buildRequestHeaders(
      host,
      referer: referer,
      extra: {
        'X-Requested-With': 'XMLHttpRequest',
        'Accept': '*/*',
        'Sec-Fetch-Dest': 'empty',
        'Sec-Fetch-Mode': 'cors',
        'Sec-Fetch-Site': 'same-origin',
        if (origin.isNotEmpty) 'Origin': origin,
      },
    );
    final opts = Options(
      contentType: Headers.formUrlEncodedContentType,
      responseType: ResponseType.plain,
      headers: headers,
      validateStatus: (s) => s != null && s >= 200 && s < 500,
    );

    final useDohFirst = host.isNotEmpty && _dohHosts.contains(host);
    final clients = useDohFirst
        ? <({Dio dio, bool isDoh})>[
            (dio: _getDohFragmentDio(), isDoh: true),
            (dio: directDio, isDoh: false),
          ]
        : <({Dio dio, bool isDoh})>[
            (dio: directDio, isDoh: false),
            (dio: _getDohFragmentDio(), isDoh: true),
          ];

    ({int statusCode, String body})? lastResp;
    var sawCloudflare403 = false;
    var sawNetworkZero = false;

    final skipDio = host.isNotEmpty &&
        _webViewHosts.contains(host) &&
        !_allowNativeCurl;

    if (!skipDio) {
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
            if (host.isNotEmpty) _rememberDohHost(host);
            continue;
          }
          lastResp = (statusCode: status, body: body);
          if (status >= 200 &&
              status < 300 &&
              !_looksLikeCloudflareChallenge(body)) {
            _markOnline();
            if (entry.isDoh && host.isNotEmpty) _rememberDohHost(host);
            return lastResp;
          }
          if (status == 403 || status == 503 || _looksLikeCloudflareChallenge(body)) {
            sawCloudflare403 = true;
            break;
          }
          _markOnline();
          return lastResp;
        } on DioException catch (e) {
          if (CancelToken.isCancel(e)) return null;
          final status = e.response?.statusCode ?? 0;
          if (status == 403 || status == 503) {
            sawCloudflare403 = true;
            break;
          }
          if (status == 0) sawNetworkZero = true;
          continue;
        } catch (_) {
          continue;
        }
      }
    }

    if (sawCloudflare403 && !triedNative && _allowNativeCurl) {
      final nativeResp = await _tryNativePost(
        url,
        form,
        host: host,
        referer: referer,
        origin: origin,
        cancelToken: cancelToken,
      );
      if (cancelToken?.isCancelled == true) return null;
      if (nativeResp != null) return nativeResp;
    }

    // Lapis 3: POST lewat Chromium WebView dalam origin yang sama (jika Cloudflare 403)
    if (cancelToken?.isCancelled != true && origin.isNotEmpty) {
      final wvPost = await _webViewFetcher.postForm(
        originPageUrl: referer ?? '$origin/',
        ajaxUrl: url,
        form: form,
      );
      if (wvPost != null) {
        _markOnline();
        return wvPost;
      }
    }

    if (sawNetworkZero) _scheduleOfflineCheck();
    return lastResp;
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
      return _withDeadline<Map<String, dynamic>?>(
        _jsonDeadline,
        cancelToken,
        (token) => _executeShngmGet(
          path,
          queryParameters: queryParameters,
          cancelToken: token,
        ),
        null,
      );
    }
    final key = _buildKey(path, queryParameters);
    final existing = _inFlightJson[key];
    if (existing != null) return existing;

    final future = _withDeadline<Map<String, dynamic>?>(
      _jsonDeadline,
      null,
      (token) => _executeShngmGet(
        path,
        queryParameters: queryParameters,
        cancelToken: token,
      ),
      null,
    ).whenComplete(() {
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
          await Future<void>.delayed(const Duration(milliseconds: 250));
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

class _DohAwareHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionTimeout = const Duration(seconds: 9);
    client.connectionFactory =
        (Uri uri, String? proxyHost, int? proxyPort) async {
      if (proxyHost != null && proxyHost.isNotEmpty) {
        return Socket.startConnect(proxyHost, proxyPort ?? 80);
      }
      final isHttps = uri.scheme.toLowerCase() == 'https';
      final port = uri.port > 0 ? uri.port : (isHttps ? 443 : 80);
      final host = uri.host.toLowerCase();

      if (ApiClients.isDohPreferredHost(host)) {
        final resolvedIp = await ApiClients.resolveSharedDohAddress(host);
        if (resolvedIp != null) {
          if (isHttps) {
            return ConnectionTask.fromSocket<Socket>(
              connectWithSniFragmentation(
                targetIp: resolvedIp,
                port: port,
                sniHost: uri.host,
              ),
              () {},
            );
          }
          return Socket.startConnect(resolvedIp, port);
        }
      }
      return isHttps
          ? SecureSocket.startConnect(uri.host, port, context: context)
          : Socket.startConnect(uri.host, port);
    };
    return client;
  }
}
