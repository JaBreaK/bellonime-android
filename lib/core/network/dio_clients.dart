import 'package:dio/dio.dart';
import '../constants/app_constants.dart';

/// HTTP client untuk backend Anime (Samehadaku & Otakudesu) dan API Shinigami v1 (direct).
class ApiClients {
  ApiClients({Dio? animeClient, Dio? shngmClient})
      : animeDio = animeClient ?? _createAnimeDio(),
        shngmDio = shngmClient ?? _createShngmDio();

  final Dio animeDio;
  final Dio shngmDio;
  final Map<String, Future<Map<String, dynamic>?>> _inFlight = {};

  static Dio _createAnimeDio() {
    final dio = Dio(
      BaseOptions(
        baseUrl: AppConstants.apiBaseUrl,
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 18),
        headers: const {
          'Accept': 'application/json, text/plain, */*',
          'User-Agent': AppConstants.userAgent,
        },
        responseType: ResponseType.json,
        validateStatus: (status) => status != null && status >= 200 && status < 300,
      ),
    );
    return dio;
  }

  static Dio _createShngmDio() {
    final dio = Dio(
      BaseOptions(
        baseUrl: AppConstants.shngmBaseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
        headers: const {
          'Accept': 'application/json, text/plain, */*',
        },
        responseType: ResponseType.json,
        validateStatus: (status) => status != null && status >= 200 && status < 300,
      ),
    );
    return dio;
  }

  /// GET JSON ke backend Anime dengan 1x retry ringan pada error jaringan/timeout.
  Future<Map<String, dynamic>?> getAnimeJson(
    String path, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await animeDio.get<dynamic>(
          path,
          queryParameters: queryParameters,
          cancelToken: cancelToken,
        );
        if (res.data is Map<String, dynamic>) {
          return res.data as Map<String, dynamic>;
        }
        return null;
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) return null;
        final status = e.response?.statusCode ?? 0;
        final isRetriable = status == 0 || status >= 500;
        if (attempt == 0 && isRetriable) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
          continue;
        }
        return null;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  /// GET JSON ke Shinigami API v1 dengan in-flight request deduplication.
  Future<Map<String, dynamic>?> getShngmJson(
    String path, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) {
    if (cancelToken != null) {
      return _executeShngmGet(path, queryParameters: queryParameters, cancelToken: cancelToken);
    }
    final key = _buildKey(path, queryParameters);
    final existing = _inFlight[key];
    if (existing != null) return existing;

    final future = _executeShngmGet(path, queryParameters: queryParameters).whenComplete(() {
      _inFlight.remove(key);
    });
    _inFlight[key] = future;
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
