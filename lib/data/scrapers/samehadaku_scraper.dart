import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import '../../core/network/dio_clients.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/stream_selector.dart';
import '../models/anime_models.dart';
import 'scraper_utils.dart';

typedef SamehadakuHomeBundle = ({
  List<AnimeItem> top10,
  PaginatedList<AnimeItem> recent,
});

/// Scraper native Dart untuk Samehadaku (tanpa server backend eksternal).
class SamehadakuScraper {
  SamehadakuScraper(this._clients);

  static const int _isolateParseThreshold = 16000;
  static const Duration _nonceTtl = Duration(hours: 12);
  static const List<String> _qualityOrder = ['360p', '480p', '720p', '1080p', '4k'];

  static Future<R> _parseOffMain<M, R>(
    ComputeCallback<M, R> parser,
    M message,
    int htmlLength,
  ) {
    if (htmlLength >= _isolateParseThreshold) {
      return compute(parser, message);
    }
    return Future.value(parser(message));
  }

  static EpisodeDetail? _parseEpisodeBundle(
    ({String html, String nonce}) args,
  ) =>
      parseEpisodeHtml(args.html, nonce: args.nonce);

  static final RegExp _nonceRe = RegExp(r'"nonce"\s*:\s*"([^"]+)"');
  static final RegExp _xDataGenresRe = RegExp(
    r'genres:\s*(\[\s*\{[\s\S]*?\}\s*\])',
  );
  static final RegExp _epHrefRe = RegExp(r'href="([^"]+-episode-\d+[^"]*)"');
  static final RegExp _epNumRe = RegExp(r'Episode\s+(\d+(?:\.\d+)?)', caseSensitive: false);
  static final RegExp _anyNumRe = RegExp(r'(\d+(?:\.\d+)?)');
  static final RegExp _stripEpisodeSuffixRe = RegExp(r'-episode-\d+.*$', caseSensitive: false);

  final ApiClients _clients;
  String _cachedNonce = '';
  DateTime _nonceExpiresAt = DateTime.fromMillisecondsSinceEpoch(0);
  Future<String>? _nonceInFlight;

  String get _baseUrl => _clients.samehadakuBaseUrl;

  Future<String> _getFreshNonce({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cachedNonce.isNotEmpty &&
        _nonceExpiresAt.isAfter(DateTime.now())) {
      return _cachedNonce;
    }
    if (_nonceInFlight != null) return _nonceInFlight!;

    final future = () async {
      try {
        final html = await _clients.getDirectText(
          '$_baseUrl/anime-terbaru/',
          referer: _baseUrl,
        );
        if (html == null || html.isEmpty) return '';
        final epMatch = _epHrefRe.firstMatch(html);
        final epUrl = epMatch?.group(1);
        if (epUrl == null || epUrl.isEmpty) return '';
        final epHtml = await _clients.getDirectText(epUrl, referer: _baseUrl);
        if (epHtml == null || epHtml.isEmpty) return '';
        final nonceMatch = _nonceRe.firstMatch(epHtml);
        final nonce = nonceMatch?.group(1)?.trim() ?? '';
        if (nonce.isNotEmpty) {
          _cachedNonce = nonce;
          _nonceExpiresAt = DateTime.now().add(_nonceTtl);
        }
        return nonce;
      } catch (_) {
        return '';
      }
    }();

    _nonceInFlight = future.whenComplete(() => _nonceInFlight = null);
    return _nonceInFlight!;
  }

  /// Ambil Top 10 carousel + daftar episode terbaru (page 1) sekaligus dalam 1 request `GET /`.
  Future<SamehadakuHomeBundle?> fetchHomeBundle({
    bool forceRefresh = false,
  }) async {
    final html = await _clients.getDirectText(
      '$_baseUrl/',
      referer: _baseUrl,
      forceRefresh: forceRefresh,
    );
    if (html == null || html.isEmpty) return null;
    return _parseOffMain(parseHomeBundleHtml, html, html.length);
  }

  Future<List<AnimeItem>> fetchTop10({bool forceRefresh = false}) async {
    final html = await _clients.getDirectText(
      '$_baseUrl/',
      referer: _baseUrl,
      forceRefresh: forceRefresh,
    );
    if (html == null || html.isEmpty) return const [];
    return _parseOffMain(parseHomeTop10Html, html, html.length);
  }

  Future<List<GenreItem>> fetchGenres({bool forceRefresh = false}) async {
    final html = await _clients.getDirectText(
      '$_baseUrl/daftar-anime-2/',
      referer: _baseUrl,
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
    final pageSeg = safePage == 1 ? '' : 'page/$safePage/';
    final String url;
    final bool isRecent;

    if (endpoint == 'recent') {
      url = '$_baseUrl/anime-terbaru/$pageSeg';
      isRecent = true;
    } else if (endpoint == 'completed') {
      url =
          '$_baseUrl/daftar-anime-2/$pageSeg?status=Finished%20Airing&order=update';
      isRecent = false;
    } else if (endpoint == 'popular') {
      url = '$_baseUrl/daftar-anime-2/$pageSeg?order=popular';
      isRecent = false;
    } else if (endpoint == 'movies') {
      url = '$_baseUrl/daftar-anime-2/$pageSeg?type=Movie';
      isRecent = false;
    } else if (endpoint.startsWith('genres/')) {
      final rawSlug = Uri.decodeComponent(endpoint.substring('genres/'.length));
      final slug = Uri.encodeQueryComponent(rawSlug.trim().toLowerCase());
      url = '$_baseUrl/daftar-anime-2/$pageSeg?genre[]=$slug&order=update';
      isRecent = false;
    } else {
      url = '$_baseUrl/anime-terbaru/$pageSeg';
      isRecent = true;
    }

    final html = await _clients.getDirectText(
      url,
      referer: '$_baseUrl/',
      cancelToken: cancelToken,
      forceRefresh: forceRefresh,
    );
    if (html == null) return null;
    return isRecent
        ? _parseOffMain(parseRecentHtml, html, html.length)
        : _parseOffMain(parseCard2ListHtml, html, html.length);
  }

  /// Null bila halaman pencarian gagal diambil; kosong bila tidak ada hasil.
  Future<List<AnimeItem>?> search(
    String query, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final safePage = page < 1 ? 1 : page;
    final q = Uri.encodeQueryComponent(query.trim());
    final url =
        safePage == 1 ? '$_baseUrl/?s=$q' : '$_baseUrl/page/$safePage/?s=$q';
    final html = await _clients.getDirectText(
      url,
      referer: '$_baseUrl/',
      cancelToken: cancelToken,
    );
    if (html == null || html.isEmpty) return null;
    final parsed = await _parseOffMain(parseCard2ListHtml, html, html.length);
    return parsed.items;
  }

  Future<AnimeDetail?> fetchDetail(
    String animeId, {
    int depth = 0,
    bool allowWebViewFallback = true,
  }) async {
    if (depth == 0 && animeId.contains('-episode-')) {
      final epHtml = await _clients.getDirectText(
        '$_baseUrl/$animeId/',
        referer: _baseUrl,
        allowWebViewFallback: allowWebViewFallback,
      );
      if (epHtml != null && epHtml.isNotEmpty) {
        final doc = html_parser.parse(epHtml);
        final resolvedId = _extractAnimeIdFromEpisodeDoc(doc);
        if (resolvedId.isNotEmpty && resolvedId != animeId) {
          return fetchDetail(
            resolvedId,
            depth: depth + 1,
            allowWebViewFallback: allowWebViewFallback,
          );
        }
      }
      final cleaned = animeId.replaceFirst(_stripEpisodeSuffixRe, '');
      if (cleaned.isNotEmpty && cleaned != animeId) {
        return fetchDetail(
          cleaned,
          depth: depth + 1,
          allowWebViewFallback: allowWebViewFallback,
        );
      }
    }

    final html = await _clients.getDirectText(
      '$_baseUrl/anime/$animeId/',
      referer: _baseUrl,
      allowWebViewFallback: allowWebViewFallback,
    );
    if (html == null || html.isEmpty) return null;
    return _parseOffMain(parseDetailHtml, html, html.length);
  }

  Future<EpisodeDetail?> fetchEpisode(String episodeId) async {
    final epUrl = '$_baseUrl/$episodeId/';
    final html = await _clients.getDirectText(epUrl, referer: _baseUrl);
    if (html == null || html.isEmpty) return null;

    final nonceMatch = _nonceRe.firstMatch(html);
    var nonce = nonceMatch?.group(1)?.trim() ?? '';
    if (nonce.isNotEmpty) {
      _cachedNonce = nonce;
      _nonceExpiresAt = DateTime.now().add(_nonceTtl);
    } else if (_cachedNonce.isNotEmpty &&
        _nonceExpiresAt.isAfter(DateTime.now())) {
      nonce = _cachedNonce;
    }

    // Tidak perlu AJAX POST redundan di sini karena `AnimeWatchScreen` langsung
    // memilih server prioritas sesuai preferensi resolusi (mis. 1080p) lewat `fetchServerUrl`.
    return _parseOffMain(
      _parseEpisodeBundle,
      (html: html, nonce: nonce),
      html.length,
    );
  }

  Future<String?> fetchServerUrl(String serverId, {String? referer}) async {
    if (serverId.startsWith('direct:')) {
      final normalized = normalizeStreamUrl(serverId.substring('direct:'.length));
      return normalized.isNotEmpty ? normalized : null;
    }

    final parts = serverId.split('|');
    if (parts.length < 4 || parts[0] != 'sh') return null;
    final post = parts[1];
    final nume = parts[2];
    final type = parts[3];
    final encodedNonce = parts.length >= 5 ? parts[4] : '';
    if (post.isEmpty || nume.isEmpty || type.isEmpty) return null;

    Future<({int statusCode, String url})> requestIframe(String nonce) async {
      final res = await _clients.postDirectForm(
        '$_baseUrl/wp-admin/admin-ajax.php',
        {
          'action': 'player_ajax',
          'nonce': nonce,
          'post': post,
          'nume': nume,
          'type': type,
        },
        referer: referer ?? _baseUrl,
      );
      if (res == null) return (statusCode: 0, url: '');
      final rawUrl = extractIframeSrc(res.body);
      return (statusCode: res.statusCode, url: normalizeStreamUrl(rawUrl));
    }

    final initialNonce =
        encodedNonce.isNotEmpty ? encodedNonce : await _getFreshNonce();
    var attempt = await requestIframe(initialNonce);

    if (attempt.url.isEmpty || attempt.statusCode == 403) {
      final freshNonce = await _getFreshNonce(forceRefresh: true);
      if (freshNonce.isNotEmpty && freshNonce != initialNonce) {
        attempt = await requestIframe(freshNonce);
      }
    }

    return attempt.url.isNotEmpty ? attempt.url : null;
  }

  Future<AnimeBatchDetail?> fetchBatch(String batchId) async {
    final html = await _clients.getDirectText(
      '$_baseUrl/batch/$batchId/',
      referer: _baseUrl,
    );
    if (html == null || html.isEmpty) return null;
    return _parseOffMain(parseBatchHtml, html, html.length);
  }

  // ==================== PURE HTML PARSERS (unit-testable) ====================

  /// Parse halaman beranda Samehadaku sekali saja untuk Top 10 Carousel + Latest Episodes.
  static SamehadakuHomeBundle parseHomeBundleHtml(String html) {
    final doc = html_parser.parse(html);
    final top10 = _parseTop10FromDoc(doc);
    final postShow = safeQuery(doc, '.post-show');
    final recentItems = postShow != null
        ? _parseRecentItemsFromElements(safeQueryAll(postShow, 'ul li'))
        : const <AnimeItem>[];
    return (
      top10: top10,
      recent: PaginatedList(items: recentItems, hasNext: recentItems.isNotEmpty),
    );
  }

  static List<AnimeItem> parseHomeTop10Html(String html) {
    final doc = html_parser.parse(html);
    return _parseTop10FromDoc(doc);
  }

  static List<AnimeItem> _parseTop10FromDoc(Document doc) {
    var items = safeQueryAll(doc, '.widget_senction .topten-animesu ul li');
    if (items.isEmpty) {
      items = safeQueryAll(doc, '.topten-animesu ul li');
    }

    final out = <AnimeItem>[];
    for (final li in items) {
      final linkEl = safeQuery(li, 'a.series') ?? safeQuery(li, 'a');
      if (linkEl == null) continue;
      final oriUrl = attrOf(linkEl, 'href');
      final animeId = extractSlug(oriUrl);
      if (animeId.isEmpty) continue;

      final title = safeQuery(linkEl, '.judul')?.text.trim() ?? '';
      if (title.isEmpty) continue;
      final poster = sanitizePosterUrl(imageSrcOf(safeQuery(linkEl, 'img')));
      final rankText = (safeQuery(linkEl, '.is-topten')?.text ?? '')
          .replaceAll('TOP', '')
          .trim();
      final score = safeQuery(linkEl, '.rating')?.text.trim();

      out.add(
        AnimeItem(
          title: title,
          animeId: animeId,
          poster: poster,
          score: (score != null && score.isNotEmpty) ? score : null,
          rank: int.tryParse(rankText),
        ),
      );
    }
    return out;
  }

  static List<GenreItem> parseGenresHtml(String html) {
    final doc = html_parser.parse(html);
    final out = <GenreItem>[];
    final seen = <String>{};

    // 1) Utamakan Alpine x-data="genreMultiSelect..."
    for (final el in safeQueryAll(doc, '[x-data]')) {
      final xData = attrOf(el, 'x-data');
      if (!xData.contains('genreMultiSelect')) continue;
      final match = _xDataGenresRe.firstMatch(xData);
      if (match == null) continue;
      try {
        final decoded = jsonDecode(match.group(1)!);
        if (decoded is List) {
          for (final g in decoded) {
            if (g is! Map) continue;
            final slug = (g['slug'] ?? '').toString().trim();
            final name = (g['name'] ?? '').toString().trim();
            if (slug.isNotEmpty && name.isNotEmpty && seen.add(slug)) {
              out.add(GenreItem(title: name, genreId: slug));
            }
          }
        }
      } catch (_) {}
      if (out.isNotEmpty) return out;
    }

    // 2) Fallback DOM filter genre
    final candidates = [
      ...safeQueryAll(doc, '.filter_act.genres .tax_fil'),
      ...safeQueryAll(doc, 'a[href*="/genre/"]'),
    ];
    for (final el in candidates) {
      final inputVal = attrOf(safeQuery(el, 'input'), 'value');
      final dataVal = attrOf(el, 'data-value');
      final href = attrOf(el, 'href');
      final genreId = inputVal.isNotEmpty
          ? inputVal
          : (dataVal.isNotEmpty ? dataVal : extractSlug(href));
      final title = el.text.trim();
      if (title.isNotEmpty && genreId.isNotEmpty && seen.add(genreId)) {
        out.add(GenreItem(title: title, genreId: genreId));
      }
    }
    return out;
  }

  static PaginatedList<AnimeItem> parseRecentHtml(String html) {
    final doc = html_parser.parse(html);
    final out = _parseRecentItemsFromElements(
      safeQueryAll(doc, '.post-show ul li'),
    );
    return PaginatedList(items: out, hasNext: _parseHasNextPage(doc));
  }

  static List<AnimeItem> _parseRecentItemsFromElements(List<Element> elements) {
    final out = <AnimeItem>[];

    for (final li in elements) {
      final oriUrl = attrOf(safeQuery(li, '.thumb a'), 'href');
      final titleLink = attrOf(safeQuery(li, '.dtla .entry-title a'), 'href');
      final title = safeQuery(li, '.dtla .entry-title')?.text.trim() ?? '';
      if (title.isEmpty) continue;

      final poster = sanitizePosterUrl(imageSrcOf(safeQuery(li, '.thumb img')));

      var episodes = '';
      final dtlaSpans = safeQueryAll(li, '.dtla span');
      for (final s in dtlaSpans) {
        final t = s.text.trim();
        if (t.toLowerCase().contains('episode')) {
          episodes = t.replaceAll(RegExp(r'episode', caseSensitive: false), '').trim();
          break;
        }
      }
      if (episodes.isEmpty) {
        for (final s in dtlaSpans) {
          if (s.classes.contains('author')) continue;
          final nameEl = safeQuery(s, '[itemprop="name"]');
          if (nameEl != null && nameEl.text.trim().isNotEmpty) {
            episodes = nameEl.text.trim();
            break;
          }
        }
      }

      final releasedOn = dtlaSpans.isNotEmpty
          ? dtlaSpans.last.text
              .trim()
              .replaceAll(RegExp(r'released on:', caseSensitive: false), '')
              .trim()
          : '';

      final actualAnimeUrl = titleLink.isNotEmpty ? titleLink : oriUrl;
      final animeId = extractSlug(actualAnimeUrl);
      final episodeId = extractSlug(oriUrl);
      if (animeId.isEmpty && episodeId.isEmpty) continue;

      out.add(
        AnimeItem(
          title: title,
          animeId: animeId.isNotEmpty ? animeId : episodeId,
          episodeId: episodeId.isNotEmpty ? episodeId : null,
          poster: poster,
          episodes: episodes.isNotEmpty ? episodes : null,
          releasedOn: releasedOn.isNotEmpty ? releasedOn : null,
        ),
      );
    }

    return out;
  }

  static PaginatedList<AnimeItem> parseCard2ListHtml(String html) {
    final doc = html_parser.parse(html);
    var elements = safeQueryAll(doc, '.anime-grid article.animepost');
    if (elements.isEmpty) {
      elements = safeQueryAll(doc, '.animpost .animepost');
    }
    if (elements.isEmpty) {
      elements = safeQueryAll(doc, 'article.animepost');
    }
    if (elements.isEmpty) {
      elements = safeQueryAll(doc, '.animepost');
    }

    final out = <AnimeItem>[];
    for (final el in elements) {
      final box = safeQuery(el, '.animposx') ?? el;
      final link = safeQuery(box, 'a');
      final oriUrl = attrOf(link, 'href');
      final animeId = extractSlug(oriUrl);
      if (animeId.isEmpty) continue;

      var title = safeQuery(box, '.data .title')?.text.trim() ?? '';
      if (title.isEmpty) title = attrOf(link, 'title');
      if (title.isEmpty) continue;

      var poster = imageSrcOf(safeQuery(box, '.content-thumb img'));
      if (poster.isEmpty) {
        poster = imageSrcOf(safeQuery(box, '.content-thumb [itemprop="image"]'));
      }
      if (poster.isEmpty) {
        poster = imageSrcOf(safeQuery(box, 'img'));
      }
      final type = safeQuery(box, '.content-thumb .type')?.text.trim();
      final score = (safeQuery(box, '.content-thumb .score') ??
              safeQuery(box, '.score'))
          ?.text
          .trim();
      final status = safeQuery(box, '.data .type')?.text.trim();

      out.add(
        AnimeItem(
          title: title,
          animeId: animeId,
          poster: sanitizePosterUrl(poster),
          type: (type != null && type.isNotEmpty) ? type : null,
          score: (score != null && score.isNotEmpty) ? score : null,
          status: (status != null && status.isNotEmpty) ? status : null,
        ),
      );
    }

    return PaginatedList(items: out, hasNext: _parseHasNextPage(doc));
  }

  static AnimeDetail? parseDetailHtml(String html) {
    final doc = html_parser.parse(html);
    final info = _parseDetailsMap(doc);

    final title = (safeQuery(doc, 'h1')?.text ?? '')
        .replaceAll('Nonton Anime', '')
        .replaceAll('Sub Indo', '')
        .trim();

    final posterEl = safeQuery(doc, 'img[src*="/uploads/"]') ??
        safeQuery(doc, '.infoanime .thumb img') ??
        safeQuery(doc, '.thumb img');
    final poster = sanitizePosterUrl(imageSrcOf(posterEl));

    final scoreRaw = (safeQuery(doc, '.score') ??
            safeQuery(doc, '.rating-area [itemprop="ratingValue"]'))
        ?.text
        .replaceAll('★', '')
        .trim();

    String? batchId;
    for (final a in [
      ...safeQueryAll(doc, 'a[href*="/batch/"]'),
      ...safeQueryAll(doc, '.listbatch a'),
    ]) {
      final slug = extractSlug(attrOf(a, 'href'));
      if (slug.isNotEmpty) {
        batchId = slug;
        break;
      }
    }

    final genres = _extractGenresFromDetailDoc(doc);

    final episodes = <EpisodeSummary>[];
    final seenEps = <String>{};
    var epLinks = [
      ...safeQueryAll(doc, 'h4 a[href*="-episode-"]'),
      ...safeQueryAll(doc, '.lstepsiode ul li .eps a'),
      ...safeQueryAll(doc, '[class*="episode"] a[href*="-episode-"]'),
    ];
    if (epLinks.isEmpty) {
      epLinks = safeQueryAll(doc, 'a[href*="-episode-"]');
    }
    for (final a in epLinks) {
      final slug = extractSlug(attrOf(a, 'href'));
      if (slug.isEmpty || !seenEps.add(slug)) continue;
      final rawText = a.text.trim();
      final m = _epNumRe.firstMatch(rawText) ?? _anyNumRe.firstMatch(rawText);
      final epTitle = m != null
          ? 'Episode ${m.group(1)}'
          : (rawText.isNotEmpty ? rawText : slug);
      episodes.add(EpisodeSummary(title: epTitle, episodeId: slug));
    }

    final synopsis = _parseSynopsisParagraphs(doc);

    if (title.isEmpty && episodes.isEmpty && genres.isEmpty) return null;

    return AnimeDetail(
      title: title,
      poster: poster,
      japanese: info['japanese'],
      english: info['english'],
      status: info['status'],
      type: info['type'],
      episodes: info['totalEpisode'],
      score: (scoreRaw != null && scoreRaw.isNotEmpty) ? scoreRaw : null,
      studios: info['studio'],
      aired: info['released'],
      synopsisParagraphs: synopsis,
      genreList: genres,
      episodeList: episodes,
      batchId: batchId,
    );
  }

  static EpisodeDetail? parseEpisodeHtml(String html, {String nonce = ''}) {
    final doc = html_parser.parse(html);

    final title = (safeQuery(doc, 'h1.entry-title') ?? safeQuery(doc, 'h1'))
            ?.text
            .replaceAll('Nonton Anime', '')
            .replaceAll('Sub Indo', '')
            .trim() ??
        '';
    final animeId = _extractAnimeIdFromEpisodeDoc(doc);
    final posterEl = safeQuery(doc, 'img[src*="/uploads/"]') ??
        safeQuery(doc, '.thumb img');
    final poster = sanitizePosterUrl(imageSrcOf(posterEl));

    // Default streaming URL dari DOM iframe atau data-embed
    var defaultUrl = '';
    for (final iframe in [
      ...safeQueryAll(doc, '#player_embed iframe'),
      ...safeQueryAll(doc, '.player-embed iframe'),
      ...safeQueryAll(doc, 'iframe[src]'),
    ]) {
      final src = normalizeStreamUrl(attrOf(iframe, 'src'));
      if (src.isEmpty) continue;
      if (src.toLowerCase().contains('youtube.com/embed') &&
          iframe.parent?.classes.contains('trailer-anime') == true) {
        continue;
      }
      defaultUrl = src;
      break;
    }

    // Parse seluruh tombol server & kualitas
    final buckets = <String, List<ServerItem>>{
      'unknown': [],
      for (final q in _qualityOrder) q: [],
    };
    final seenKeys = <String>{};

    for (final el in safeQueryAll(doc, '.east_player_option')) {
      if (el.classes.contains('disabled')) continue;
      if (attrOf(el, 'style').contains('not-allowed')) continue;

      final post = attrOf(el, 'data-post');
      final nume = attrOf(el, 'data-nume');
      final type = attrOf(el, 'data-type');
      final embedAttr = attrOf(el, 'data-embed');
      if (post.isEmpty && embedAttr.isEmpty) continue;

      final serverKey = '$post-$nume-$type';
      if (post.isNotEmpty && !seenKeys.add(serverKey)) continue;

      final srvTitle = el.text.trim();
      final lower = srvTitle.toLowerCase();
      var bucketKey = 'unknown';
      for (final q in _qualityOrder) {
        if (lower.contains(q)) {
          bucketKey = q;
          break;
        }
      }

      String serverId;
      final embeddedSrc =
          embedAttr.isNotEmpty ? normalizeStreamUrl(extractIframeSrc(embedAttr)) : '';
      if (embeddedSrc.isNotEmpty) {
        if (defaultUrl.isEmpty) defaultUrl = embeddedSrc;
        serverId = 'direct:$embeddedSrc';
      } else {
        serverId = 'sh|$post|$nume|$type|$nonce';
      }

      buckets[bucketKey]!.add(
        ServerItem(
          title: srvTitle.isNotEmpty ? srvTitle : 'Server',
          serverId: serverId,
        ),
      );
    }

    final qualities = <QualityServer>[
      for (final key in ['unknown', ..._qualityOrder])
        if (buckets[key]!.isNotEmpty)
          QualityServer(title: key, serverList: buckets[key]!),
    ];

    // Navigasi Prev / Next
    String? prevId;
    String? nextId;
    var navIdx = 0;
    for (final nvs in safeQueryAll(doc, '.naveps .nvs')) {
      if (nvs.classes.contains('nvsc')) continue;
      final a = safeQuery(nvs, 'a');
      final href = attrOf(a, 'href');
      final slug = extractSlug(href);
      if (slug.isNotEmpty && slug != '#') {
        if (navIdx == 0) {
          prevId = slug;
        } else {
          nextId = slug;
        }
      }
      navIdx++;
    }

    // Download formats
    final downloadData = _parseDownloadData(doc);

    // Synopsis
    var synopsis = '';
    final descEl = safeQuery(doc, '.desc');
    if (descEl != null) {
      final cloned = descEl.clone(true);
      for (final a in safeQueryAll(cloned, 'a')) {
        a.remove();
      }
      synopsis = stripSynopsisPrefix(cloned.text.trim());
    }

    // Related episodes
    final related = <RelatedEpisode>[];
    for (final li in safeQueryAll(doc, '.lstepsiode ul li')) {
      final epHref = attrOf(safeQuery(li, '.epsright a'), 'href');
      final epSlug = extractSlug(epHref);
      if (epSlug.isEmpty) continue;
      final epTitle = safeQuery(li, '.epsleft .lchx')?.text.trim() ?? '';
      final epPoster = sanitizePosterUrl(
        imageSrcOf(safeQuery(li, '.epsright img')),
      );
      related.add(
        RelatedEpisode(
          title: epTitle.isNotEmpty ? epTitle : epSlug,
          episodeId: epSlug,
          poster: epPoster.isNotEmpty ? epPoster : poster,
        ),
      );
    }

    if (title.isEmpty &&
        defaultUrl.isEmpty &&
        qualities.isEmpty &&
        downloadData.isEmpty) {
      return null;
    }

    return EpisodeDetail(
      title: title,
      animeId: animeId,
      poster: poster,
      defaultStreamingUrl: defaultUrl,
      synopsis: synopsis,
      qualities: qualities,
      downloadData: downloadData.isNotEmpty ? downloadData : null,
      prevEpisodeId: prevId,
      nextEpisodeId: nextId,
      relatedEpisodes: related,
    );
  }

  static AnimeBatchDetail? parseBatchHtml(String html) {
    final doc = html_parser.parse(html);
    final info = _parseDetailsMap(doc);

    final title = (safeQuery(doc, 'h1.entry-title') ?? safeQuery(doc, 'h1'))
            ?.text
            .trim() ??
        '';
    final breadcrumbs = safeQueryAll(doc, '#breadcrumbs li a, .breadcrumb a');
    final animeHref = breadcrumbs.length >= 3
        ? attrOf(breadcrumbs[2], 'href')
        : attrOf(safeQuery(doc, 'a[href*="/anime/"]'), 'href');
    final animeId = extractSlug(animeHref);

    final posterEl = safeQuery(doc, 'img[src*="/uploads/"]') ??
        safeQuery(doc, '.thumb-batch img') ??
        safeQuery(doc, '.thumb img');
    final poster = sanitizePosterUrl(imageSrcOf(posterEl));
    final downloadData = _parseDownloadData(doc);

    if (title.isEmpty && downloadData.isEmpty) return null;

    return AnimeBatchDetail(
      title: title.isNotEmpty ? title : 'Batch Download',
      poster: poster,
      animeId: animeId.isNotEmpty ? animeId : null,
      status: info['status'],
      type: info['type'],
      episodes: info['totalEpisode'],
      aired: info['released'],
      studios: info['studio'],
      score: info['score'],
      downloadData: downloadData.isNotEmpty ? downloadData : null,
    );
  }

  static String _extractAnimeIdFromEpisodeDoc(Document doc) {
    final href = attrOf(
      safeQuery(doc, '.naveps .nvs.nvsc a') ?? safeQuery(doc, 'a[href*="/anime/"]'),
      'href',
    );
    return extractSlug(href);
  }

  static Map<String, String> _parseDetailsMap(Document doc) {
    final details = <String, String>{};
    Element? detailHeading;
    for (final h in safeQueryAll(doc, 'h1, h2, h3, h4')) {
      final t = h.text;
      if (t.contains('Detail Anime') || t.contains('Informasi Anime')) {
        detailHeading = h;
        break;
      }
    }

    final rows = detailHeading?.parent != null
        ? safeQueryAll(detailHeading!.parent!, '.grid > div')
        : safeQueryAll(doc, '.infox .spe span');

    for (final el in rows) {
      final spans = safeQueryAll(el, 'span');
      if (spans.length >= 2) {
        final key = toCamelCaseKey(spans.first.text);
        final val = spans.last.text.trim();
        if (key.isNotEmpty && val.isNotEmpty) details[key] = val;
        continue;
      }
      final b = safeQuery(el, 'b');
      if (b != null) {
        final rawKey = b.text;
        final key = toCamelCaseKey(rawKey);
        final val = el.text.replaceFirst(rawKey, '').replaceFirst(':', '').trim();
        if (key.isNotEmpty && val.isNotEmpty) details[key] = val;
      }
    }
    return details;
  }

  static List<String> _parseSynopsisParagraphs(Document doc) {
    final container = safeQuery(doc, '.entry-content.entry-content-single') ??
        safeQuery(doc, '.desc');
    if (container == null) return const [];
    final cloned = container.clone(true);
    for (final a in safeQueryAll(cloned, 'a')) {
      a.remove();
    }
    final paragraphs = <String>[];
    final pEls = safeQueryAll(cloned, 'p');
    if (pEls.isNotEmpty) {
      for (final p in pEls) {
        final cleaned = stripSynopsisPrefix(p.text.trim());
        if (cleaned.isNotEmpty) paragraphs.add(cleaned);
      }
    } else {
      final cleaned = stripSynopsisPrefix(cloned.text.trim());
      if (cleaned.isNotEmpty) paragraphs.add(cleaned);
    }
    return paragraphs;
  }

  static List<GenreItem> _extractGenresFromDetailDoc(Document doc) {
    final out = <GenreItem>[];
    final seen = <String>{};
    final links = <Element>[];

    for (final container in safeQueryAll(doc, '.flex')) {
      if (container.classes.contains('items-center') &&
          container.classes.contains('gap-1.5')) {
        links.addAll(safeQueryAll(container, 'a[href*="/genre/"]'));
      }
    }
    links.addAll(safeQueryAll(doc, '.genre-info a'));
    if (links.isEmpty) {
      links.addAll(safeQueryAll(doc, 'main a[href*="/genre/"], article a[href*="/genre/"]'));
    }

    for (final a in links) {
      final slug = extractSlug(attrOf(a, 'href'));
      final title = a.text.trim();
      if (slug.isNotEmpty && title.isNotEmpty && seen.add(slug)) {
        out.add(GenreItem(title: title, genreId: slug));
      }
    }
    return out;
  }

  static DownloadData _parseDownloadData(Document doc) {
    final formats = <DownloadFormat>[];
    for (final dl in safeQueryAll(doc, '.download-eps')) {
      final fmtTitle = safeQuery(dl, 'p')?.text.trim() ?? 'Download';
      final qualities = <DownloadQuality>[];
      for (final li in safeQueryAll(dl, 'ul li')) {
        final qTitle = safeQuery(li, 'strong')?.text.trim() ?? '';
        final urls = <DownloadLink>[];
        for (final a in safeQueryAll(li, 'span a')) {
          final href = attrOf(a, 'href');
          if (href.isEmpty) continue;
          urls.add(
            DownloadLink(
              title: a.text.trim(),
              url: normalizeHtmlEntities(href),
            ),
          );
        }
        if (urls.isNotEmpty) {
          qualities.add(DownloadQuality(title: qTitle, urls: urls));
        }
      }
      if (qualities.isNotEmpty) {
        formats.add(DownloadFormat(title: fmtTitle, qualities: qualities));
      }
    }
    return DownloadData(formats: formats);
  }

  static bool _parseHasNextPage(Document doc) {
    final firstSpan = safeQuery(doc, '.pagination span');
    if (firstSpan != null) {
      final nums = RegExp(r'\d+')
          .allMatches(firstSpan.text)
          .map((m) => int.tryParse(m.group(0)!))
          .whereType<int>()
          .toList();
      if (nums.length >= 2) {
        return nums[0] < nums[1];
      }
    }
    for (final a in safeQueryAll(doc, '.pagination a')) {
      if (a.classes.contains('next') || a.text.trim() == '»') {
        return true;
      }
    }
    return false;
  }
}
