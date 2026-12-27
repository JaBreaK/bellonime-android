import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import '../../core/network/dio_clients.dart';
import '../../core/utils/stream_selector.dart';
import '../models/anime_models.dart';
import 'scraper_utils.dart';

typedef SokujaHomeBundle = ({
  List<AnimeItem> popular,
  PaginatedList<AnimeItem> latest,
  PaginatedList<AnimeItem> ongoing,
  PaginatedList<AnimeItem> completed,
});

/// Scraper native Dart untuk Sokuja (`https://x6.sokuja.uk`) — 100% mandiri tanpa server Python.
/// Keunggulan Sokuja:
/// - Stream MP4 langsung per kualitas (`480p`/`720p`/`1080p`) lewat `/api/video-mirrors/?e={id}`
///   beserta grup mirror CDN (`videoHostFallbacks`) untuk auto-failover tanpa iklan popup.
/// - Endpoint pencarian JSON bawaan (`/api/search/?q=...`).
/// - 1 request `GET /?page=1` sekaligus menghasilkan Populer Mingguan + Update Terbaru + Ongoing + Completed.
class SokujaScraper {
  SokujaScraper(this._clients);

  static const int _isolateParseThreshold = 20000;
  static const List<String> _qualityOrder = ['360p', '480p', '720p', '1080p', '4k'];

  /// Host mirror yang diketahui bisa memblokir TLS client non-browser (taruh di akhir agar
  /// ExoPlayer Android & WebView2 Windows langsung memutar mirror terbuka 200 OK terlebih dulu).
  static const Set<String> _strictCfVideoHosts = {
    'storages.sokuja.uk',
  };

  static Future<R> _parseOffMain<M, R>(
    ComputeCallback<M, R> parser,
    M message,
    int payloadLength,
  ) {
    if (payloadLength >= _isolateParseThreshold) {
      return compute(parser, message);
    }
    return Future.value(parser(message));
  }

  static final RegExp _nextFlightRe = RegExp(
    r'self\.__next_f\.push\((\[[\s\S]*?\])\)</script>',
  );
  static final RegExp _latestFlightCardRe = RegExp(
    r'"ep-(\d+)",\{"prefetch":false,"href":"([^"]+)"'
    r'[\s\S]{0,1100}?"src":"([^"]+)"'
    r'[\s\S]{0,240}?"alt":"([^"]*)"'
    r'[\s\S]{0,600}?"children":\["EP ","(\d+)"\]'
    r'(?:[\s\S]{0,360}?"children":"([A-Za-z]+)")?'
    r'(?:[\s\S]{0,900}?"children":\["· ","([^"]*)"\])?',
  );
  static final RegExp _pageParamRe = RegExp(r'[?&]page=(\d+)');
  static final RegExp _genreLinkRe = RegExp(
    r'href="/genre/([^"/]+)/">\s*<span[^>]*>([^<]+)</span>\s*<span[^>]*>(\d+)</span>',
  );
  static final RegExp _episodeIdRe = RegExp(r'"episodeId":(\d+)');
  static final RegExp _prevNavRe = RegExp(
    r'"prev":\{"slug":"([^"]+)","title":"([^"]*)"',
  );
  static final RegExp _nextNavRe = RegExp(
    r'"next":\{"slug":"([^"]+)","title":"([^"]*)"',
  );
  static final RegExp _altNameRe = RegExp(r'"alternateName":"([^"]*)"');
  static final RegExp _ratingValRe = RegExp(r'"ratingValue":([\d.]+)');
  static final RegExp _jsonLdImageRe = RegExp(r'"image":"(https?://[^"]+)"');
  static final RegExp _thumbUrlRe = RegExp(r'"thumbnailUrl":"(https?://[^"]+)"');
  static final RegExp _downloadXPhpRe = RegExp(
    r'href="(https://sokuja\.id/x\.php\?[^"]+)"[\s\S]{0,400}?font-semibold text-primary">([^<]+)</span>\s*Download',
  );
  static final RegExp _stripEpisodeSuffixRe = RegExp(
    r'-episode-\d+.*$',
    caseSensitive: false,
  );
  static final RegExp _scoreTextRe = RegExp(r'★?\s*(\d+\.\d+)');

  final ApiClients _clients;

  String get _baseUrl => _clients.sokujaBaseUrl;

  /// Ambil Populer Mingguan + Terbaru + Ongoing + Completed sekaligus dalam 1 request `GET /?page=1`.
  Future<SokujaHomeBundle?> fetchHomeBundle({
    bool forceRefresh = false,
  }) async {
    final html = await _clients.getDirectText(
      '$_baseUrl/?page=1',
      referer: '$_baseUrl/',
      forceRefresh: forceRefresh,
    );
    if (html == null || html.isEmpty) return null;
    return _parseOffMain(
      _parseHomeBundleArgs,
      (html: html, baseUrl: _baseUrl),
      html.length,
    );
  }

  Future<List<AnimeItem>> fetchPopularCarousel({
    bool forceRefresh = false,
  }) async {
    final bundle = await fetchHomeBundle(forceRefresh: forceRefresh);
    return bundle?.popular ?? const [];
  }

  Future<List<GenreItem>> fetchGenres({bool forceRefresh = false}) async {
    final html = await _clients.getDirectText(
      '$_baseUrl/genre/',
      referer: '$_baseUrl/',
      forceRefresh: forceRefresh,
    );
    if (html == null || html.isEmpty) return const [];
    return _parseOffMain(parseGenresHtml, html, html.length);
  }

  Future<PaginatedList<AnimeItem>?> fetchPaginated(
    String endpoint, {
    int page = 1,
    CancelToken? cancelToken,
    bool forceRefresh = false,
  }) async {
    final safePage = page < 1 ? 1 : page;
    final String url;
    final bool isLatest;

    if (endpoint == 'latest') {
      url = '$_baseUrl/?page=$safePage';
      isLatest = true;
    } else if (endpoint == 'ongoing') {
      url = safePage == 1
          ? '$_baseUrl/anime/?status=ongoing&order=update'
          : '$_baseUrl/anime/?status=ongoing&order=update&page=$safePage';
      isLatest = false;
    } else if (endpoint == 'completed') {
      url = safePage == 1
          ? '$_baseUrl/anime/?status=completed&order=update'
          : '$_baseUrl/anime/?status=completed&order=update&page=$safePage';
      isLatest = false;
    } else if (endpoint == 'popular') {
      url = safePage == 1
          ? '$_baseUrl/anime/?order=popular'
          : '$_baseUrl/anime/?order=popular&page=$safePage';
      isLatest = false;
    } else if (endpoint == 'movies') {
      url = safePage == 1
          ? '$_baseUrl/anime/?type=Movie&order=update'
          : '$_baseUrl/anime/?type=Movie&order=update&page=$safePage';
      isLatest = false;
    } else if (endpoint.startsWith('genres/')) {
      final rawSlug = Uri.decodeComponent(endpoint.substring('genres/'.length));
      final slug = Uri.encodeComponent(rawSlug.trim().toLowerCase());
      url = '$_baseUrl/genre/$slug/?page=$safePage';
      isLatest = false;
    } else {
      url = '$_baseUrl/?page=$safePage';
      isLatest = true;
    }

    final html = await _clients.getDirectText(
      url,
      referer: '$_baseUrl/',
      cancelToken: cancelToken,
      forceRefresh: forceRefresh,
    );
    if (html == null || html.isEmpty) return null;

    if (isLatest) {
      return _parseOffMain(
        _parseLatestArgs,
        (html: html, baseUrl: _baseUrl, page: safePage),
        html.length,
      );
    }
    return _parseOffMain(
      _parsePosterGridArgs,
      (html: html, baseUrl: _baseUrl, page: safePage),
      html.length,
    );
  }

  /// Null bila endpoint pencarian gagal diambil; kosong bila tidak ada hasil.
  Future<List<AnimeItem>?> search(
    String query, {
    int limit = 30,
    CancelToken? cancelToken,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final safeLimit = limit.clamp(1, 30);
    final url =
        '$_baseUrl/api/search/?q=${Uri.encodeQueryComponent(q)}&limit=$safeLimit';
    final raw = await _clients.getDirectText(
      url,
      referer: '$_baseUrl/',
      cancelToken: cancelToken,
    );
    if (raw == null || raw.isEmpty) return null;
    return parseSearchJson(raw, baseUrl: _baseUrl);
  }

  Future<AnimeDetail?> fetchDetail(
    String animeId, {
    int depth = 0,
    bool allowWebViewFallback = true,
  }) async {
    final cleanId = animeId.trim();
    if (cleanId.isEmpty) return null;

    if (depth == 0 && cleanId.contains('-episode-')) {
      final epHtml = await _clients.getDirectText(
        '$_baseUrl/$cleanId/',
        referer: '$_baseUrl/',
        allowWebViewFallback: allowWebViewFallback,
      );
      if (epHtml != null && epHtml.isNotEmpty) {
        final resolved = _extractSeriesSlugFromEpisodeHtml(epHtml);
        if (resolved.isNotEmpty && resolved != cleanId) {
          return fetchDetail(
            resolved,
            depth: depth + 1,
            allowWebViewFallback: allowWebViewFallback,
          );
        }
      }
      final guessed = _deriveSeriesSlug(cleanId);
      if (guessed.isNotEmpty && guessed != cleanId) {
        return fetchDetail(
          guessed,
          depth: depth + 1,
          allowWebViewFallback: allowWebViewFallback,
        );
      }
    }

    final html = await _clients.getDirectText(
      '$_baseUrl/anime/$cleanId/',
      referer: '$_baseUrl/',
      allowWebViewFallback: allowWebViewFallback,
    );
    if (html == null || html.isEmpty) return null;
    return _parseOffMain(
      _parseDetailArgs,
      (html: html, baseUrl: _baseUrl),
      html.length,
    );
  }

  Future<EpisodeDetail?> fetchEpisode(String episodeId) async {
    final cleanId = episodeId.trim();
    if (cleanId.isEmpty) return null;
    final epUrl = '$_baseUrl/$cleanId/';
    final html = await _clients.getDirectText(epUrl, referer: '$_baseUrl/');
    if (html == null || html.isEmpty) return null;

    final flightText = extractNextFlightText(html);
    final numericEpId = _episodeIdRe.firstMatch(flightText)?.group(1) ??
        _episodeIdRe.firstMatch(html)?.group(1) ??
        '';

    String? mirrorsJson;
    if (numericEpId.isNotEmpty) {
      mirrorsJson = await _clients.getDirectText(
        '$_baseUrl/api/video-mirrors/?e=$numericEpId',
        referer: epUrl,
      );
    }

    return _parseOffMain(
      _parseEpisodeArgs,
      (
        html: html,
        mirrorsJson: mirrorsJson ?? '',
        baseUrl: _baseUrl,
        episodeSlug: cleanId,
      ),
      html.length,
    );
  }

  Future<String?> fetchServerUrl(String serverId) async {
    if (serverId.startsWith('direct:')) {
      final normalized = normalizeStreamUrl(serverId.substring('direct:'.length));
      return normalized.isNotEmpty ? normalized : null;
    }
    return null;
  }

  // ==================== PURE PARSERS (unit-testable, isolate-safe) ====================

  static SokujaHomeBundle _parseHomeBundleArgs(
    ({String html, String baseUrl}) args,
  ) =>
      parseHomeBundleHtml(args.html, baseUrl: args.baseUrl);

  static PaginatedList<AnimeItem> _parseLatestArgs(
    ({String html, String baseUrl, int page}) args,
  ) =>
      parseLatestHtml(args.html, baseUrl: args.baseUrl, page: args.page);

  static PaginatedList<AnimeItem> _parsePosterGridArgs(
    ({String html, String baseUrl, int page}) args,
  ) =>
      parsePosterGridHtml(args.html, baseUrl: args.baseUrl, page: args.page);

  static AnimeDetail? _parseDetailArgs(
    ({String html, String baseUrl}) args,
  ) =>
      parseDetailHtml(args.html, baseUrl: args.baseUrl);

  static EpisodeDetail? _parseEpisodeArgs(
    ({String html, String mirrorsJson, String baseUrl, String episodeSlug}) args,
  ) =>
      parseEpisodeHtml(
        args.html,
        mirrorsJson: args.mirrorsJson,
        baseUrl: args.baseUrl,
        episodeSlug: args.episodeSlug,
      );

  /// Gabungkan seluruh string payload Next.js App Router (`self.__next_f.push([...])`).
  static String extractNextFlightText(String html) {
    final buf = StringBuffer();
    for (final m in _nextFlightRe.allMatches(html)) {
      final raw = m.group(1);
      if (raw == null || raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List && decoded.length >= 2 && decoded[1] is String) {
          buf.writeln(decoded[1] as String);
        }
      } catch (_) {}
    }
    return buf.toString();
  }

  /// Resolve URL gambar/path relatif Next.js (`/_next/image/?url=...`, `/uploads/...`, `//...`).
  static String resolveMediaUrl(String raw, String baseUrl) {
    var src = raw.trim().replaceAll('&amp;', '&');
    if (src.isEmpty) return '';

    // Unwrap Next.js image optimizer `/_next/image/?url=...` ke URL gambar asli.
    if (src.contains('/_next/image')) {
      final parsed = Uri.tryParse(
        src.startsWith('http') ? src : '$baseUrl${src.startsWith('/') ? src : '/$src'}',
      );
      final inner = parsed?.queryParameters['url'];
      if (inner != null && inner.trim().isNotEmpty) {
        src = Uri.decodeComponent(inner.trim());
      }
    }

    if (src.startsWith('//')) return 'https:$src';
    if (src.startsWith('/')) {
      final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
      return '$cleanBase$src';
    }
    return src;
  }

  static String _extractImgFromElement(Element? img, String baseUrl) {
    if (img == null) return '';
    final rawSrc = attrOf(img, 'src');
    if (rawSrc.isNotEmpty && !rawSrc.startsWith('data:')) {
      return resolveMediaUrl(rawSrc, baseUrl);
    }
    final srcset = attrOf(img, 'srcset').isNotEmpty
        ? attrOf(img, 'srcset')
        : attrOf(img, 'srcSet');
    if (srcset.isNotEmpty) {
      final parts = srcset.split(',');
      if (parts.isNotEmpty) {
        final candidate = parts.last.trim().split(RegExp(r'\s+')).first;
        if (candidate.isNotEmpty) return resolveMediaUrl(candidate, baseUrl);
      }
    }
    return '';
  }

  static String _deriveSeriesSlug(String episodeSlug) {
    final cleaned = episodeSlug.replaceFirst(_stripEpisodeSuffixRe, '').trim();
    if (cleaned.isEmpty) return episodeSlug;
    if (cleaned.endsWith('-subtitle-indonesia')) return cleaned;
    return '$cleaned-subtitle-indonesia';
  }

  static String _extractSeriesSlugFromEpisodeHtml(String html) {
    final idx = html.indexOf('Informasi Series');
    final slice = idx >= 0
        ? html.substring(idx, (idx + 2000).clamp(0, html.length))
        : html;
    final m = RegExp(r'href="/anime/([a-z0-9-]+)/"').firstMatch(slice);
    return m?.group(1)?.trim() ?? '';
  }

  static List<AnimeItem> _parseSectionAnimeCards(
    String html, {
    required String heading,
    required String baseUrl,
    bool assignRank = false,
  }) {
    final start = html.indexOf(heading);
    if (start < 0) return const [];
    // Ambil potongan hingga heading `<h2>` section berikutnya
    final afterHeading = html.indexOf('</h2>', start);
    if (afterHeading < 0) return const [];
    final nextH2 = html.indexOf('<h2', afterHeading + 5);
    final sectionHtml = nextH2 > afterHeading
        ? html.substring(afterHeading + 5, nextH2)
        : html.substring(
            afterHeading + 5,
            (afterHeading + 60000).clamp(0, html.length),
          );

    final doc = html_parser.parseFragment(sectionHtml);
    final out = <AnimeItem>[];
    final seen = <String>{};

    for (final a in doc.querySelectorAll('a[href^="/anime/"]')) {
      final href = attrOf(a, 'href');
      final slug = extractSlug(href);
      if (slug.isEmpty || slug == 'list-mode' || !seen.add(slug)) continue;

      final img = a.querySelector('img');
      final poster = _extractImgFromElement(img, baseUrl);
      var title = attrOf(img, 'alt').trim();
      if (title.isEmpty) {
        title = a.querySelector('h3, p')?.text.trim() ?? '';
      }
      if (title.isEmpty) continue;

      String? type;
      String? score;
      for (final sp in a.querySelectorAll('span')) {
        final t = sp.text.trim();
        if (t.isEmpty) continue;
        final sm = _scoreTextRe.firstMatch(t);
        if (score == null && sm != null) {
          score = sm.group(1);
          continue;
        }
        final upper = t.toUpperCase();
        if (type == null &&
            (upper == 'TV' ||
                upper == 'MOVIE' ||
                upper == 'OVA' ||
                upper == 'ONA' ||
                upper == 'SPECIAL')) {
          type = upper == 'MOVIE' ? 'Movie' : upper;
        }
      }

      out.add(
        AnimeItem(
          title: title,
          animeId: slug,
          poster: poster,
          type: type,
          score: score,
          rank: assignRank ? out.length + 1 : null,
        ),
      );
    }
    return out;
  }

  /// Parse halaman beranda Sokuja (`/?page=1`) sekaligus untuk:
  /// Populer Mingguan (Carousel) + Update Terbaru + Ongoing + Completed.
  static SokujaHomeBundle parseHomeBundleHtml(
    String html, {
    String baseUrl = 'https://x6.sokuja.uk',
  }) {
    final popular = _parseSectionAnimeCards(
      html,
      heading: 'Anime Populer Mingguan',
      baseUrl: baseUrl,
      assignRank: true,
    );
    final ongoing = _parseSectionAnimeCards(
      html,
      heading: 'Ongoing Series',
      baseUrl: baseUrl,
    );
    final completed = _parseSectionAnimeCards(
      html,
      heading: 'Anime Completed',
      baseUrl: baseUrl,
    );
    final latest = parseLatestHtml(html, baseUrl: baseUrl, page: 1);

    return (
      popular: popular.isNotEmpty ? popular : ongoing.take(10).toList(),
      latest: latest,
      ongoing: PaginatedList(items: ongoing, hasNext: ongoing.isNotEmpty),
      completed: PaginatedList(items: completed, hasNext: completed.isNotEmpty),
    );
  }

  /// Parse daftar episode terbaru dari payload Next.js Flight (`Update Terbaru`).
  static PaginatedList<AnimeItem> parseLatestHtml(
    String html, {
    String baseUrl = 'https://x6.sokuja.uk',
    int page = 1,
  }) {
    final big = extractNextFlightText(html);
    final items = <AnimeItem>[];
    final seen = <String>{};

    for (final m in _latestFlightCardRe.allMatches(big)) {
      final rawHref = (m.group(2) ?? '').trim();
      final epSlug = rawHref.replaceAll(RegExp(r'^/+|/+$'), '');
      if (epSlug.isEmpty || !seen.add(epSlug)) continue;

      final poster = resolveMediaUrl(m.group(3) ?? '', baseUrl);
      final title = (m.group(4) ?? '').trim();
      final epNum = (m.group(5) ?? '').trim();
      final type = (m.group(6) ?? '').trim();
      final releasedAgo = (m.group(7) ?? '').trim();
      if (title.isEmpty) continue;

      items.add(
        AnimeItem(
          title: title,
          animeId: _deriveSeriesSlug(epSlug),
          episodeId: epSlug,
          poster: poster,
          episodes: epNum.isNotEmpty ? epNum : null,
          type: type.isNotEmpty ? type : null,
          releasedOn: releasedAgo.isNotEmpty ? releasedAgo : null,
        ),
      );
    }

    final pages = <int>{};
    for (final m in _pageParamRe.allMatches(html)) {
      final n = int.tryParse(m.group(1) ?? '');
      if (n != null) pages.add(n);
    }
    final hasNext = pages.contains(page + 1) || (page == 1 && items.length >= 12);
    return PaginatedList(items: items, hasNext: hasNext);
  }

  /// Parse grid katalog anime (`/anime/?...` atau `/genre/{slug}/`).
  static PaginatedList<AnimeItem> parsePosterGridHtml(
    String html, {
    String baseUrl = 'https://x6.sokuja.uk',
    int page = 1,
  }) {
    final doc = html_parser.parse(html);
    final out = <AnimeItem>[];
    final seen = <String>{};

    for (final a in doc.querySelectorAll('a.group.block[href^="/anime/"]')) {
      final slug = extractSlug(attrOf(a, 'href'));
      if (slug.isEmpty || slug == 'list-mode' || !seen.add(slug)) continue;

      final img = a.querySelector('img');
      final poster = _extractImgFromElement(img, baseUrl);
      var title = attrOf(img, 'alt').trim();
      if (title.isEmpty) {
        title = a.querySelector('h3, h2, p')?.text.trim() ?? '';
      }
      if (title.isEmpty) continue;

      String? type;
      String? score;
      for (final sp in a.querySelectorAll('span')) {
        final t = sp.text.trim();
        if (t.isEmpty) continue;
        final sm = _scoreTextRe.firstMatch(t);
        if (score == null && sm != null) {
          score = sm.group(1);
          continue;
        }
        final upper = t.toUpperCase();
        if (type == null &&
            (upper == 'TV' ||
                upper == 'MOVIE' ||
                upper == 'OVA' ||
                upper == 'ONA' ||
                upper == 'SPECIAL')) {
          type = upper == 'MOVIE' ? 'Movie' : upper;
        }
      }

      out.add(
        AnimeItem(
          title: title,
          animeId: slug,
          poster: poster,
          type: type,
          score: score,
        ),
      );
    }

    final pages = <int>{};
    for (final m in _pageParamRe.allMatches(html)) {
      final n = int.tryParse(m.group(1) ?? '');
      if (n != null) pages.add(n);
    }
    final hasNext = pages.contains(page + 1) ||
        html.contains('page=${page + 1}') ||
        (pages.isNotEmpty && pages.any((p) => p > page));
    return PaginatedList(items: out, hasNext: hasNext);
  }

  /// Parse daftar genre Sokuja (`/genre/`).
  static List<GenreItem> parseGenresHtml(String html) {
    final out = <GenreItem>[];
    final seen = <String>{};
    for (final m in _genreLinkRe.allMatches(html)) {
      final slug = (m.group(1) ?? '').trim();
      final name = (m.group(2) ?? '').trim();
      if (slug.isEmpty || name.isEmpty || !seen.add(slug)) continue;
      out.add(GenreItem(title: name, genreId: slug));
    }
    if (out.isNotEmpty) return out;

    // Fallback DOM jika class/span berubah
    final doc = html_parser.parse(html);
    for (final a in doc.querySelectorAll('a[href^="/genre/"]')) {
      final slug = extractSlug(attrOf(a, 'href'));
      final text = a.text.replaceAll(RegExp(r'\d+$'), '').trim();
      if (slug.isNotEmpty && text.isNotEmpty && seen.add(slug)) {
        out.add(GenreItem(title: text, genreId: slug));
      }
    }
    return out;
  }

  /// Parse JSON pencarian bawaan `/api/search/?q=...`.
  /// Null bila respons bukan JSON pencarian yang valid (dianggap gagal),
  /// list kosong bila valid tapi tidak ada hasil.
  static List<AnimeItem>? parseSearchJson(
    String rawJson, {
    String baseUrl = 'https://x6.sokuja.uk',
  }) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map || decoded['results'] is! List) return null;
      final out = <AnimeItem>[];
      for (final raw in decoded['results'] as List) {
        if (raw is! Map) continue;
        final slug = (raw['slug'] ?? '').toString().trim();
        final title = (raw['title'] ?? '').toString().trim();
        if (slug.isEmpty || title.isEmpty) continue;
        final thumb = (raw['thumbnailUrl'] ?? raw['coverUrl'] ?? '').toString();
        final type = (raw['type'] ?? '').toString().trim();
        final status = (raw['status'] ?? '').toString().trim();
        final score = (raw['score'] ?? '').toString().trim();
        out.add(
          AnimeItem(
            title: title,
            animeId: slug,
            poster: resolveMediaUrl(thumb, baseUrl),
            type: type.isNotEmpty ? type : null,
            status: status.isNotEmpty ? status : null,
            score: score.isNotEmpty ? score : null,
          ),
        );
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  /// Parse halaman detail anime Sokuja (`/anime/{slug}/`).
  static AnimeDetail? parseDetailHtml(
    String html, {
    String baseUrl = 'https://x6.sokuja.uk',
  }) {
    if (!html.contains('Informasi Anime') && !html.contains('<h1')) {
      return null;
    }
    final doc = html_parser.parse(html);

    final title = (safeQuery(doc, 'h1')?.text ?? '')
        .replaceAll(RegExp(r'Subtitle Indonesia', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final alt = _altNameRe.firstMatch(html)?.group(1)?.trim();
    final scoreRaw = _ratingValRe.firstMatch(html)?.group(1)?.trim();
    var poster = _jsonLdImageRe.firstMatch(html)?.group(1)?.trim() ?? '';
    if (poster.isEmpty) {
      poster = _extractImgFromElement(
        safeQuery(doc, 'img[alt]') ?? safeQuery(doc, 'img'),
        baseUrl,
      );
    } else {
      poster = resolveMediaUrl(poster, baseUrl);
    }

    // Metadata `<dl class="space-y-2">`
    final info = <String, String>{};
    final dl = safeQuery(doc, 'dl.space-y-2') ?? safeQuery(doc, 'dl');
    if (dl != null) {
      final dts = dl.querySelectorAll('dt');
      final dds = dl.querySelectorAll('dd');
      final count = dts.length < dds.length ? dts.length : dds.length;
      for (var i = 0; i < count; i++) {
        final key = dts[i].text.replaceAll(':', '').trim().toLowerCase();
        final val = dds[i].text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (key.isNotEmpty && val.isNotEmpty) {
          info[key] = val;
        }
      }
    }

    // Genre chips
    final genres = <GenreItem>[];
    final seenGenres = <String>{};
    for (final a in safeQueryAll(doc, 'a[href^="/genre/"]')) {
      final slug = extractSlug(attrOf(a, 'href'));
      final name = a.text.trim();
      if (slug.isNotEmpty &&
          name.isNotEmpty &&
          !RegExp(r'^\d+$').hasMatch(name) &&
          seenGenres.add(slug)) {
        genres.add(GenreItem(title: name, genreId: slug));
      }
    }

    // Sinopsis
    final synopsis = <String>[];
    final prose = safeQuery(doc, '.prose');
    if (prose != null) {
      for (final p in prose.querySelectorAll('p')) {
        final t = p.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (t.isNotEmpty) synopsis.add(t);
      }
      if (synopsis.isEmpty) {
        final raw = prose.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (raw.isNotEmpty) synopsis.add(raw);
      }
    }

    // Daftar episode dari Next.js Flight JSON (`[{"id":...,"episodeNumber":...}]`)
    final episodes = _extractEpisodesFromFlight(extractNextFlightText(html));

    if (title.isEmpty && episodes.isEmpty) return null;

    final aired = [
      if ((info['musim'] ?? '').isNotEmpty) info['musim']!,
      if ((info['tahun'] ?? '').isNotEmpty &&
          !(info['musim'] ?? '').contains(info['tahun']!))
        info['tahun']!,
    ].join(' ');

    return AnimeDetail(
      title: title,
      poster: poster,
      japanese: (alt != null && alt.isNotEmpty) ? alt : null,
      status: info['status'],
      type: info['tipe'],
      episodes: episodes.isNotEmpty ? '${episodes.length}' : info['total episode'],
      score: _normalizeScore(scoreRaw),
      studios: info['studio'],
      aired: aired.isNotEmpty ? aired : null,
      synopsisParagraphs: synopsis,
      genreList: genres,
      episodeList: episodes,
    );
  }

  static List<EpisodeSummary> _extractEpisodesFromFlight(String flightText) {
    final bestRaw = _findLargestJsonArrayWithKey(flightText, 'episodeNumber');
    if (bestRaw.isEmpty) return const [];

    final parsed = <({double num, EpisodeSummary summary})>[];
    final seen = <String>{};
    for (final entry in bestRaw) {
      if (entry is! Map) continue;
      final slug = (entry['slug'] ?? '').toString().trim();
      if (slug.isEmpty || !seen.add(slug)) continue;
      final epNumRaw = entry['episodeNumber'];
      final epNum = epNumRaw is num
          ? epNumRaw.toDouble()
          : double.tryParse(epNumRaw?.toString() ?? '');
      final rawTitle = (entry['title'] ?? '').toString().trim();
      final label = epNum != null
          ? 'Episode ${epNum == epNum.truncateToDouble() ? epNum.toInt() : epNum}'
          : (rawTitle.isNotEmpty ? rawTitle : slug);
      parsed.add((
        num: epNum ?? -1,
        summary: EpisodeSummary(
          title: label,
          episodeId: slug,
        ),
      ));
    }

    parsed.sort((a, b) => b.num.compareTo(a.num));
    return parsed.map((e) => e.summary).toList();
  }

  static List<dynamic> _findLargestJsonArrayWithKey(String text, String key) {
    final needle = '"$key"';
    var best = const <dynamic>[];
    var searchFrom = 0;

    while (true) {
      final start = text.indexOf('[{"id":', searchFrom);
      if (start < 0) break;
      searchFrom = start + 7;

      var depth = 0;
      var inString = false;
      var escaped = false;
      var end = -1;
      for (var i = start; i < text.length; i++) {
        final code = text.codeUnitAt(i);
        if (inString) {
          if (escaped) {
            escaped = false;
          } else if (code == 92) {
            escaped = true;
          } else if (code == 34) {
            inString = false;
          }
          continue;
        }
        if (code == 34) {
          inString = true;
        } else if (code == 91) {
          depth++;
        } else if (code == 93) {
          depth--;
          if (depth == 0) {
            end = i;
            break;
          }
        }
      }
      if (end <= start) continue;
      final candidate = text.substring(start, end + 1);
      if (!candidate.contains(needle)) continue;
      try {
        final decoded = jsonDecode(candidate);
        if (decoded is List &&
            decoded.isNotEmpty &&
            decoded.first is Map &&
            (decoded.first as Map).containsKey(key) &&
            decoded.length > best.length) {
          best = decoded;
        }
      } catch (_) {}
    }
    return best;
  }

  /// Parse halaman episode + JSON `/api/video-mirrors/?e={id}` menjadi `EpisodeDetail`
  /// lengkap dengan kandidat MP4 langsung per kualitas + 4 mirror CDN cadangan.
  static EpisodeDetail? parseEpisodeHtml(
    String html, {
    required String mirrorsJson,
    String baseUrl = 'https://x6.sokuja.uk',
    String episodeSlug = '',
  }) {
    if (!html.contains('video-player-area') && !html.contains('<h1')) {
      return null;
    }
    final doc = html_parser.parse(html);
    final flightText = extractNextFlightText(html);

    final title = (safeQuery(doc, 'h1')?.text ?? '')
        .replaceAll(RegExp(r'Subtitle Indonesia', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final animeId = _extractSeriesSlugFromEpisodeHtml(html);
    var poster = _thumbUrlRe.firstMatch(html)?.group(1)?.trim() ?? '';
    if (poster.isEmpty) {
      final infoIdx = html.indexOf('Informasi Series');
      if (infoIdx >= 0) {
        final frag = html_parser.parseFragment(
          html.substring(infoIdx, (infoIdx + 2500).clamp(0, html.length)),
        );
        poster = _extractImgFromElement(frag.querySelector('img'), baseUrl);
      }
    } else {
      poster = resolveMediaUrl(poster, baseUrl);
    }

    // Parse direct MP4 mirrors & CDN host fallbacks dari `/api/video-mirrors/?e={id}`
    final buckets = <String, List<ServerItem>>{
      'unknown': [],
      for (final q in _qualityOrder) q: [],
    };
    final mp4DownloadQualities = <DownloadQuality>[];
    var defaultUrl = '';

    if (mirrorsJson.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(mirrorsJson);
        if (decoded is Map) {
          final fallbackGroups = <List<String>>[];
          final rawGroups = decoded['videoHostFallbackGroups'];
          if (rawGroups is List) {
            for (final g in rawGroups) {
              if (g is List) {
                final hosts = g
                    .map((e) => e.toString().trim().toLowerCase())
                    .where((e) => e.isNotEmpty)
                    .toList();
                if (hosts.isNotEmpty) fallbackGroups.add(hosts);
              }
            }
          }
          if (fallbackGroups.isEmpty && decoded['videoHostFallbacks'] is List) {
            final hosts = (decoded['videoHostFallbacks'] as List)
                .map((e) => e.toString().trim().toLowerCase())
                .where((e) => e.isNotEmpty)
                .toList();
            if (hosts.isNotEmpty) fallbackGroups.add(hosts);
          }

          final rawMirrors = decoded['mirrors'];
          if (rawMirrors is List) {
            for (final m in rawMirrors.whereType<Map>()) {
              final rawUrl = normalizeStreamUrl(
                (m['embedUrl'] ?? '').toString().trim(),
              );
              if (rawUrl.isEmpty) continue;
              final serverName = (m['serverName'] ?? 'Sokuja').toString().trim();
              final qRaw = (m['quality'] ?? '').toString().trim().toLowerCase();
              var bucketKey = 'unknown';
              for (final q in _qualityOrder) {
                if (qRaw.contains(q)) {
                  bucketKey = q;
                  break;
                }
              }

              final expandedUrls = _expandMirrorUrls(rawUrl, fallbackGroups);
              final dlLinks = <DownloadLink>[];
              for (var i = 0; i < expandedUrls.length; i++) {
                final u = expandedUrls[i];
                final host = Uri.tryParse(u)?.host ?? 'Mirror ${i + 1}';
                final label = i == 0
                    ? '$serverName ${bucketKey != 'unknown' ? bucketKey : ''}'.trim()
                    : '$serverName Mirror ${i + 1}';
                buckets[bucketKey]!.add(
                  ServerItem(title: label, serverId: 'direct:$u'),
                );
                dlLinks.add(DownloadLink(title: host, url: u));
              }

              if (defaultUrl.isEmpty && expandedUrls.isNotEmpty) {
                defaultUrl = expandedUrls.first;
              }
              if (dlLinks.isNotEmpty) {
                mp4DownloadQualities.add(
                  DownloadQuality(
                    title: bucketKey != 'unknown' ? bucketKey.toUpperCase() : 'MP4',
                    urls: dlLinks,
                  ),
                );
              }
            }
          }
        }
      } catch (_) {}
    }

    final qualities = <QualityServer>[
      for (final key in ['unknown', ..._qualityOrder])
        if (buckets[key]!.isNotEmpty)
          QualityServer(title: key, serverList: buckets[key]!),
    ];

    // Navigasi Prev / Next
    final prevId = _prevNavRe.firstMatch(flightText)?.group(1)?.trim();
    final nextId = _nextNavRe.firstMatch(flightText)?.group(1)?.trim();

    // Link download tambahan (`sokuja.id/x.php`)
    final externalDlQualities = <DownloadQuality>[];
    for (final m in _downloadXPhpRe.allMatches(html)) {
      final href = (m.group(1) ?? '').replaceAll('&amp;', '&').trim();
      final qLabel = (m.group(2) ?? 'Download').trim();
      if (href.isNotEmpty) {
        externalDlQualities.add(
          DownloadQuality(
            title: qLabel,
            urls: [DownloadLink(title: 'Sokuja Link', url: href)],
          ),
        );
      }
    }

    final downloadFormats = <DownloadFormat>[
      if (mp4DownloadQualities.isNotEmpty)
        DownloadFormat(title: 'MP4 Direct', qualities: mp4DownloadQualities),
      if (externalDlQualities.isNotEmpty)
        DownloadFormat(title: 'Mirror Link', qualities: externalDlQualities),
    ];

    // Related episodes (`Episode Lainnya`)
    final related = <RelatedEpisode>[];
    final seenRel = <String>{};
    final relIdx = html.indexOf('Episode Lainnya');
    if (relIdx >= 0) {
      final nextSec = html.indexOf('Informasi Series', relIdx);
      final relSlice = nextSec > relIdx
          ? html.substring(relIdx, nextSec)
          : html.substring(relIdx, (relIdx + 18000).clamp(0, html.length));
      final frag = html_parser.parseFragment(relSlice);
      for (final a in frag.querySelectorAll('a[href^="/"]')) {
        final href = attrOf(a, 'href');
        if (href.startsWith('/anime/') || href.startsWith('/genre/')) continue;
        final slug = href.replaceAll(RegExp(r'^/+|/+$'), '');
        if (slug.isEmpty || slug.contains('/') || !seenRel.add(slug)) continue;
        final img = a.querySelector('img');
        final epPoster = _extractImgFromElement(img, baseUrl);
        var epTitle = attrOf(img, 'alt').trim();
        if (epTitle.isEmpty) epTitle = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        related.add(
          RelatedEpisode(
            title: epTitle.isNotEmpty ? epTitle : slug,
            episodeId: slug,
            poster: epPoster.isNotEmpty ? epPoster : poster,
          ),
        );
      }
    }

    if (title.isEmpty && defaultUrl.isEmpty && qualities.isEmpty) {
      return null;
    }

    return EpisodeDetail(
      title: title.isNotEmpty ? title : episodeSlug,
      animeId: animeId.isNotEmpty ? animeId : _deriveSeriesSlug(episodeSlug),
      poster: poster,
      defaultStreamingUrl: defaultUrl,
      qualities: qualities,
      downloadData: downloadFormats.isNotEmpty
          ? DownloadData(formats: downloadFormats)
          : null,
      prevEpisodeId: (prevId != null && prevId.isNotEmpty) ? prevId : null,
      nextEpisodeId: (nextId != null && nextId.isNotEmpty) ? nextId : null,
      relatedEpisodes: related,
    );
  }

  /// Ekspansi URL MP4 dengan mirror CDN dari `videoHostFallbackGroups`,
  /// memprioritaskan host CDN terbuka (`200 OK` di ExoPlayer/WebView2) sebelum host CF ketat.
  static List<String> _expandMirrorUrls(
    String primaryUrl,
    List<List<String>> fallbackGroups,
  ) {
    final uri = Uri.tryParse(primaryUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return [primaryUrl];
    final primaryHost = uri.host.toLowerCase();

    List<String>? matchedGroup;
    for (final g in fallbackGroups) {
      if (g.contains(primaryHost)) {
        matchedGroup = g;
        break;
      }
    }
    if (matchedGroup == null || matchedGroup.length <= 1) return [primaryUrl];

    final openUrls = <String>[];
    final strictUrls = <String>[];
    final seen = <String>{};

    for (final h in matchedGroup) {
      final built = uri.replace(host: h).toString();
      if (!seen.add(built)) continue;
      if (_strictCfVideoHosts.contains(h)) {
        strictUrls.add(built);
      } else {
        openUrls.add(built);
      }
    }
    return [...openUrls, ...strictUrls];
  }

  /// Normalisasi rating Sokuja: JSON-LD kadang memakai skala 0–100 (mis. 79.2 → 7.92).
  static String? _normalizeScore(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final val = double.tryParse(trimmed);
    if (val == null || val <= 0) return null;
    if (val > 10 && val <= 100) {
      final scaled = val / 10.0;
      return scaled
          .toStringAsFixed(2)
          .replaceFirst(RegExp(r'0+$'), '')
          .replaceFirst(RegExp(r'\.$'), '');
    }
    return trimmed;
  }
}
