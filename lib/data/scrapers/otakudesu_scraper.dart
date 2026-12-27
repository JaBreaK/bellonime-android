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

typedef OtakudesuHomeBundle = ({
  List<AnimeItem> ongoing,
  List<AnimeItem> completed,
});

/// Scraper native Dart untuk Otakudesu (tanpa server backend eksternal).
class OtakudesuScraper {
  OtakudesuScraper(this._clients);

  static const int _isolateParseThreshold = 16000;
  static const Duration _nonceTtl = Duration(hours: 6);
  static const String _nonceAction = 'aa1208d27f29ca340c92c66d1926f13f';
  static const String _iframeAction = '2a3505c93b0035d3f455df82bf976b84';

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

  static PaginatedList<AnimeItem> _parseListPageArgs(
    ({String html, bool isCompleted}) args,
  ) =>
      parseListPageHtml(args.html, isCompleted: args.isCompleted);

  static final RegExp _epNumRe =
      RegExp(r'episode\s*(\d+(?:\.\d+)?)', caseSensitive: false);

  final ApiClients _clients;
  String _cachedNonce = '';
  DateTime _nonceExpiresAt = DateTime.fromMillisecondsSinceEpoch(0);
  Future<String>? _nonceInFlight;

  String get _baseUrl => _clients.otakudesuBaseUrl;

  Future<String> _getNonce({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cachedNonce.isNotEmpty &&
        _nonceExpiresAt.isAfter(DateTime.now())) {
      return _cachedNonce;
    }
    if (_nonceInFlight != null) return _nonceInFlight!;

    final future = () async {
      try {
        final res = await _clients.postDirectForm(
          '$_baseUrl/wp-admin/admin-ajax.php',
          const {'action': _nonceAction},
          referer: _baseUrl,
        );
        if (res == null || res.body.isEmpty) return '';
        final decoded = jsonDecode(res.body);
        final val = decoded is Map ? (decoded['data']?.toString().trim() ?? '') : '';
        if (val.isNotEmpty) {
          _cachedNonce = val;
          _nonceExpiresAt = DateTime.now().add(_nonceTtl);
        }
        return val;
      } catch (_) {
        return '';
      }
    }();

    _nonceInFlight = future.whenComplete(() => _nonceInFlight = null);
    return _nonceInFlight!;
  }

  /// Ambil Ongoing + Completed langsung dari halaman beranda dalam 1 request `GET /`.
  Future<OtakudesuHomeBundle?> fetchHomeBundle({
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

  Future<List<AnimeItem>> fetchHomeOngoing({bool forceRefresh = false}) async {
    final html = await _clients.getDirectText(
      '$_baseUrl/',
      referer: _baseUrl,
      forceRefresh: forceRefresh,
    );
    if (html == null || html.isEmpty) return const [];
    return _parseOffMain(parseHomeOngoingHtml, html, html.length);
  }

  Future<List<GenreItem>> fetchGenres({bool forceRefresh = false}) async {
    final html = await _clients.getDirectText(
      '$_baseUrl/genre-list/',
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
    final String url;

    if (endpoint == 'completed') {
      url = '$_baseUrl/complete-anime/page/$safePage/';
    } else if (endpoint.startsWith('genres/')) {
      final rawSlug = Uri.decodeComponent(endpoint.substring('genres/'.length));
      final slug = Uri.encodeComponent(rawSlug.trim().toLowerCase());
      url = '$_baseUrl/genres/$slug/page/$safePage/';
    } else {
      url = '$_baseUrl/ongoing-anime/page/$safePage/';
    }

    final html = await _clients.getDirectText(
      url,
      referer: _baseUrl,
      cancelToken: cancelToken,
      forceRefresh: forceRefresh,
    );
    if (html == null) return null;

    if (endpoint.startsWith('genres/')) {
      return _parseOffMain(parseGenreAnimesHtml, html, html.length);
    }
    return _parseOffMain(
      _parseListPageArgs,
      (html: html, isCompleted: endpoint == 'completed'),
      html.length,
    );
  }

  /// Null bila halaman pencarian gagal diambil; kosong bila tidak ada hasil.
  Future<List<AnimeItem>?> search(
    String query, {
    CancelToken? cancelToken,
  }) async {
    final q = Uri.encodeQueryComponent(query.trim());
    final html = await _clients.getDirectText(
      '$_baseUrl/?s=$q&post_type=anime',
      referer: _baseUrl,
      cancelToken: cancelToken,
    );
    if (html == null || html.isEmpty) return null;
    return _parseOffMain(parseSearchHtml, html, html.length);
  }

  Future<AnimeDetail?> fetchDetail(
    String animeId, {
    bool allowWebViewFallback = true,
  }) async {
    final html = await _clients.getDirectText(
      '$_baseUrl/anime/$animeId/',
      referer: _baseUrl,
      allowWebViewFallback: allowWebViewFallback,
    );
    if (html == null || html.isEmpty) return null;
    return _parseOffMain(parseDetailHtml, html, html.length);
  }

  Future<EpisodeDetail?> fetchEpisode(String episodeId) async {
    final html = await _clients.getDirectText(
      '$_baseUrl/episode/$episodeId/',
      referer: _baseUrl,
    );
    if (html == null || html.isEmpty) return null;
    return _parseOffMain(parseEpisodeHtml, html, html.length);
  }

  Future<String?> fetchServerUrl(String serverId) async {
    if (serverId.startsWith('direct:')) {
      final normalized = normalizeStreamUrl(serverId.substring('direct:'.length));
      return normalized.isNotEmpty ? normalized : null;
    }

    final parts = serverId.split('|');
    if (parts.length < 4 || parts[0] != 'od') return null;
    final id = parts[1];
    final i = parts[2];
    final q = parts[3];
    if (id.isEmpty || i.isEmpty || q.isEmpty) return null;

    Future<({int statusCode, String url})> requestIframe(String nonce) async {
      final res = await _clients.postDirectForm(
        '$_baseUrl/wp-admin/admin-ajax.php',
        {
          'id': id,
          'i': i,
          'q': q,
          'action': _iframeAction,
          'nonce': nonce,
        },
        referer: _baseUrl,
      );
      if (res == null || res.body.isEmpty) {
        return (statusCode: res?.statusCode ?? 0, url: '');
      }
      try {
        final decoded = jsonDecode(res.body);
        final b64 = decoded is Map ? (decoded['data']?.toString().trim() ?? '') : '';
        if (b64.isEmpty) return (statusCode: res.statusCode, url: '');
        final iframeHtml = utf8.decode(base64Decode(b64), allowMalformed: true);
        final src = normalizeStreamUrl(extractIframeSrc(iframeHtml));
        return (statusCode: res.statusCode, url: src);
      } catch (_) {
        return (statusCode: res.statusCode, url: '');
      }
    }

    final initialNonce = await _getNonce();
    var attempt = await requestIframe(initialNonce);

    if (attempt.url.isEmpty || attempt.statusCode == 403) {
      final freshNonce = await _getNonce(forceRefresh: true);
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

  /// Parse halaman beranda Otakudesu sekali saja untuk Ongoing (`venz[0]`) + Completed (`venz[1]`).
  static OtakudesuHomeBundle parseHomeBundleHtml(String html) {
    final doc = html_parser.parse(html);
    final venzList = safeQueryAll(doc, '.venz');
    if (venzList.isEmpty) {
      return (ongoing: const <AnimeItem>[], completed: const <AnimeItem>[]);
    }

    final ongoing = <AnimeItem>[];
    for (final card in safeQueryAll(venzList.first, 'ul li .detpost')) {
      final item = _parseDetpostCard(card, isCompleted: false);
      if (item != null) ongoing.add(item);
    }

    final completed = <AnimeItem>[];
    if (venzList.length > 1) {
      for (final card in safeQueryAll(venzList[1], 'ul li .detpost')) {
        final item = _parseDetpostCard(card, isCompleted: true);
        if (item != null) completed.add(item);
      }
    }

    return (ongoing: ongoing, completed: completed);
  }

  static List<AnimeItem> parseHomeOngoingHtml(String html) {
    return parseHomeBundleHtml(html).ongoing;
  }

  static List<GenreItem> parseGenresHtml(String html) {
    final doc = html_parser.parse(html);
    final out = <GenreItem>[];
    final seen = <String>{};
    for (final a in safeQueryAll(doc, '.genres li a')) {
      final slug = extractSlug(attrOf(a, 'href'));
      final title = a.text.trim();
      if (slug.isNotEmpty && title.isNotEmpty && seen.add(slug)) {
        out.add(GenreItem(title: title, genreId: slug));
      }
    }
    return out;
  }

  static PaginatedList<AnimeItem> parseListPageHtml(
    String html, {
    required bool isCompleted,
  }) {
    final doc = html_parser.parse(html);
    final out = <AnimeItem>[];
    for (final li in safeQueryAll(doc, '.venutama ul li')) {
      final item = _parseDetpostCard(li, isCompleted: isCompleted);
      if (item != null) out.add(item);
    }
    return PaginatedList(items: out, hasNext: _parseHasNextPage(doc));
  }

  static PaginatedList<AnimeItem> parseGenreAnimesHtml(String html) {
    final doc = html_parser.parse(html);
    final out = <AnimeItem>[];
    for (final el in safeQueryAll(doc, '.venser .col-anime')) {
      final titleLink = safeQuery(el, '.col-anime-title a');
      final animeId = extractSlug(attrOf(titleLink, 'href'));
      final title = titleLink?.text.trim() ?? '';
      if (animeId.isEmpty || title.isEmpty) continue;

      final poster = sanitizePosterUrl(
        imageSrcOf(safeQuery(el, '.col-anime-cover img')),
      );
      final score = safeQuery(el, '.col-anime-rating')?.text.trim();
      final epsRaw = (safeQuery(el, '.col-anime-eps')?.text ?? '')
          .replaceAll(RegExp(r'eps', caseSensitive: false), '')
          .trim();
      final date = safeQuery(el, '.col-anime-date')?.text.trim();

      out.add(
        AnimeItem(
          title: title,
          animeId: animeId,
          poster: poster,
          score: (score != null && score.isNotEmpty) ? score : null,
          episodes: epsRaw.isNotEmpty ? epsRaw : null,
          releasedOn: (date != null && date.isNotEmpty) ? date : null,
        ),
      );
    }
    return PaginatedList(items: out, hasNext: _parseHasNextPage(doc));
  }

  static List<AnimeItem> parseSearchHtml(String html) {
    final doc = html_parser.parse(html);
    final out = <AnimeItem>[];
    for (final li in safeQueryAll(doc, 'ul.chivsrc li')) {
      final link = safeQuery(li, 'h2 a');
      final animeId = extractSlug(attrOf(link, 'href'));
      final title = safeQuery(li, 'h2')?.text.trim() ?? '';
      if (animeId.isEmpty || title.isEmpty) continue;

      final poster = sanitizePosterUrl(imageSrcOf(safeQuery(li, 'img')));
      final sets = safeQueryAll(li, '.set');
      final status = sets.length > 1
          ? sets[1]
              .text
              .replaceAll(RegExp(r'status\s*:', caseSensitive: false), '')
              .trim()
          : null;
      final score = sets.length > 2
          ? sets[2]
              .text
              .replaceAll(RegExp(r'rating\s*:', caseSensitive: false), '')
              .trim()
          : null;

      out.add(
        AnimeItem(
          title: title,
          animeId: animeId,
          poster: poster,
          status: (status != null && status.isNotEmpty) ? status : null,
          score: (score != null && score.isNotEmpty) ? score : null,
        ),
      );
    }
    return out;
  }

  static AnimeDetail? parseDetailHtml(String html) {
    final doc = html_parser.parse(html);
    final parsedInfo = _parseInfozingle(safeQueryAll(doc, '.infozingle p'));
    final info = parsedInfo.info;

    final title = (info['judul'] ?? '').trim();
    final poster = sanitizePosterUrl(
      imageSrcOf(safeQuery(doc, '#venkonten .fotoanime img')),
    );

    final paragraphs = <String>[];
    for (final p in safeQueryAll(doc, '.sinopc p')) {
      if (safeQueryAll(p, 'a').isNotEmpty) continue;
      final cleaned = stripSynopsisPrefix(p.text.trim());
      if (cleaned.isNotEmpty) paragraphs.add(cleaned);
    }

    String? batchId;
    final episodes = <EpisodeSummary>[];
    final seenEps = <String>{};
    final epLists = safeQueryAll(doc, '.episodelist');

    for (var idx = 0; idx < epLists.length && idx < 2; idx++) {
      for (final li in safeQueryAll(epLists[idx], 'ul li')) {
        final a = safeQuery(li, 'a');
        if (a == null) continue;
        final href = attrOf(a, 'href');
        final slug = extractSlug(href);
        if (slug.isEmpty) continue;
        final rawText = a.text.trim();

        final isBatchLink = href.contains('/batch/') ||
            (idx == 0 && !href.contains('/episode/'));
        if (isBatchLink) {
          batchId ??= slug;
        } else if (seenEps.add(slug)) {
          final m = _epNumRe.firstMatch(rawText);
          final epTitle = m != null
              ? 'Episode ${m.group(1)}'
              : (rawText.isNotEmpty ? rawText : slug);
          episodes.add(EpisodeSummary(title: epTitle, episodeId: slug));
        }
      }
    }

    if (title.isEmpty && episodes.isEmpty) return null;

    return AnimeDetail(
      title: title,
      poster: poster,
      japanese: info['japanese'],
      status: info['status'],
      type: info['tipe'],
      episodes: info['totalEpisode'],
      score: info['skor'],
      studios: info['studio'],
      aired: info['tanggalRilis'],
      synopsisParagraphs: paragraphs,
      genreList: parsedInfo.genres,
      episodeList: episodes,
      batchId: batchId,
    );
  }

  static EpisodeDetail? parseEpisodeHtml(String html) {
    final doc = html_parser.parse(html);
    final title = safeQuery(doc, '.posttl')?.text.trim() ?? '';

    var animeId = '';
    String? prevId;
    String? nextId;
    final flirLinks = safeQueryAll(doc, '.prevnext .flir a, .flir a');
    var navIdx = 0;
    for (final a in flirLinks) {
      final text = a.text.trim();
      final slug = extractSlug(attrOf(a, 'href'));
      if (slug.isEmpty) continue;
      if (text.toLowerCase().contains('see all episodes')) {
        if (animeId.isEmpty) animeId = slug;
        continue;
      }
      final low = text.toLowerCase();
      if (low.contains('prev') || (navIdx == 0 && !low.contains('next'))) {
        prevId ??= slug;
      } else {
        nextId ??= slug;
      }
      navIdx++;
    }

    final defaultUrl = normalizeStreamUrl(
      attrOf(safeQuery(doc, '.responsive-embed-stream iframe'), 'src'),
    );

    // Server mirrors
    final qualities = <QualityServer>[];
    for (final ul in safeQueryAll(doc, '.mirrorstream ul')) {
      var qTitle = directTextOnly(ul)
          .replaceAll(RegExp(r'\s+'), '')
          .toLowerCase()
          .replaceAll('mirror', '');
      if (qTitle.isEmpty) {
        final cls = ul.className.toLowerCase();
        final m = RegExp(r'(360p|480p|720p|1080p)').firstMatch(cls);
        qTitle = m?.group(1) ?? 'auto';
      }

      final servers = <ServerItem>[];
      for (final a in safeQueryAll(ul, 'li a')) {
        final srvTitle = a.text.trim();
        final dataContent = attrOf(a, 'data-content');
        if (dataContent.isEmpty) continue;
        try {
          final decoded = jsonDecode(
            utf8.decode(base64Decode(dataContent), allowMalformed: true),
          );
          if (decoded is! Map) continue;
          final id = decoded['id']?.toString().trim() ?? '';
          final i = decoded['i']?.toString().trim() ?? '';
          final q = decoded['q']?.toString().trim() ?? '';
          if (id.isEmpty || i.isEmpty || q.isEmpty) continue;
          servers.add(
            ServerItem(
              title: srvTitle.isNotEmpty ? srvTitle : 'Mirror',
              serverId: 'od|$id|$i|$q',
            ),
          );
        } catch (_) {}
      }
      if (servers.isNotEmpty) {
        qualities.add(QualityServer(title: qTitle, serverList: servers));
      }
    }

    // Download links
    final dlQualities = <DownloadQuality>[];
    for (final li in safeQueryAll(doc, '.download ul li')) {
      final qTitle =
          (safeQuery(li, 'strong')?.text.trim() ?? '').replaceAll(' ', '_');
      final size = safeQuery(li, 'i')?.text.trim();
      final urls = <DownloadLink>[];
      for (final a in safeQueryAll(li, 'a')) {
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
        dlQualities.add(
          DownloadQuality(
            title: qTitle,
            size: (size != null && size.isNotEmpty) ? size : null,
            urls: urls,
          ),
        );
      }
    }

    // Related episodes
    final related = <RelatedEpisode>[];
    for (final li in safeQueryAll(doc, '.keyingpost li')) {
      final a = safeQuery(li, 'a');
      if (a == null) continue;
      final slug = extractSlug(attrOf(a, 'href'));
      if (slug.isEmpty) continue;
      final rawText = a.text.trim();
      final epNum = rawText
          .replaceAll(RegExp(r'episode', caseSensitive: false), '')
          .trim();
      final formatted = RegExp(r'^\d+(?:\.\d+)?$').hasMatch(epNum)
          ? 'Episode $epNum'
          : rawText;
      related.add(RelatedEpisode(title: formatted, episodeId: slug, poster: ''));
    }

    if (title.isEmpty &&
        defaultUrl.isEmpty &&
        prevId == null &&
        nextId == null &&
        dlQualities.isEmpty) {
      return null;
    }

    return EpisodeDetail(
      title: title,
      animeId: animeId,
      defaultStreamingUrl: defaultUrl,
      qualities: qualities,
      downloadData:
          dlQualities.isNotEmpty ? DownloadData(qualities: dlQualities) : null,
      prevEpisodeId: prevId,
      nextEpisodeId: nextId,
      relatedEpisodes: related,
    );
  }

  static AnimeBatchDetail? parseBatchHtml(String html) {
    final doc = html_parser.parse(html);
    final info = <String, String>{};
    final infosEl = safeQuery(doc, '.animeinfo .infos');
    if (infosEl != null) {
      final rawLines = infosEl.innerHtml
          .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'<[^>]+>'), '')
          .split('\n');
      for (final line in rawLines) {
        final colonIdx = line.indexOf(':');
        if (colonIdx == -1) continue;
        final key = toCamelCaseKey(line.substring(0, colonIdx));
        final val = normalizeHtmlEntities(line.substring(colonIdx + 1).trim());
        if (key.isNotEmpty && !key.contains('genre') && val.isNotEmpty) {
          info[key] = val;
        }
      }
    }

    final formats = <DownloadFormat>[];
    for (final h4 in safeQueryAll(doc, '.batchlink h4')) {
      final fmtTitle = h4.text.trim();
      final nextEl = h4.nextElementSibling;
      if (nextEl == null) continue;
      final qualities = <DownloadQuality>[];
      for (final li in safeQueryAll(nextEl, 'li')) {
        final qTitle = safeQuery(li, 'strong')?.text.trim() ?? '';
        final size = safeQuery(li, 'i')?.text.trim();
        final urls = <DownloadLink>[];
        for (final a in safeQueryAll(li, 'a')) {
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
          qualities.add(
            DownloadQuality(
              title: qTitle,
              size: (size != null && size.isNotEmpty) ? size : null,
              urls: urls,
            ),
          );
        }
      }
      if (qualities.isNotEmpty) {
        formats.add(DownloadFormat(title: fmtTitle, qualities: qualities));
      }
    }

    final title = (info['judul'] ?? '').trim();
    final animeId = extractSlug(attrOf(safeQuery(doc, '.totalepisode h3 a'), 'href'));
    final poster = sanitizePosterUrl(imageSrcOf(safeQuery(doc, '.animeinfo img')));

    if (title.isEmpty && formats.isEmpty) return null;

    return AnimeBatchDetail(
      title: title.isNotEmpty ? title : 'Batch Download',
      poster: poster,
      animeId: animeId.isNotEmpty ? animeId : null,
      type: info['tipe'],
      episodes: info['episodes'],
      aired: info['aired'],
      studios: info['studios'],
      score: info['rating'],
      downloadData: formats.isNotEmpty ? DownloadData(formats: formats) : null,
    );
  }

  static AnimeItem? _parseDetpostCard(Element el, {required bool isCompleted}) {
    final link = safeQuery(el, 'a');
    final animeId = extractSlug(attrOf(link, 'href'));
    final title = safeQuery(el, '.jdlflm')?.text.trim() ?? '';
    if (animeId.isEmpty || title.isEmpty) return null;

    final poster = sanitizePosterUrl(imageSrcOf(safeQuery(el, 'img')));
    final epRaw = (safeQuery(el, '.epz')?.text ?? '')
        .replaceAll(RegExp(r'episode', caseSensitive: false), '')
        .trim();
    final scoreOrDay = safeQuery(el, '.epztipe')?.text.trim() ?? '';
    final date = safeQuery(el, '.newnime')?.text.trim() ?? '';

    return AnimeItem(
      title: title,
      animeId: animeId,
      poster: poster,
      episodes: epRaw.isNotEmpty ? epRaw : null,
      score: isCompleted && scoreOrDay.isNotEmpty ? scoreOrDay : null,
      releasedOn: date.isNotEmpty ? date : (scoreOrDay.isNotEmpty ? scoreOrDay : null),
    );
  }

  static ({Map<String, String> info, List<GenreItem> genres}) _parseInfozingle(
    List<Element> paragraphs,
  ) {
    final info = <String, String>{};
    final genres = <GenreItem>[];
    final seenGenres = <String>{};

    for (final p in paragraphs) {
      final b = safeQuery(p, 'b');
      if (b == null) continue;
      final rawKey = b.text;
      final key = toCamelCaseKey(rawKey);
      if (key.isEmpty) continue;

      if (key.contains('genre')) {
        for (final a in safeQueryAll(p, 'a')) {
          final slug = extractSlug(attrOf(a, 'href'));
          final title = a.text.trim();
          if (slug.isNotEmpty && title.isNotEmpty && seenGenres.add(slug)) {
            genres.add(GenreItem(title: title, genreId: slug));
          }
        }
      } else {
        final val = p.text
            .replaceAll(rawKey, '')
            .replaceAll(':', '')
            .trim();
        if (val.isNotEmpty) info[key] = val;
      }
    }
    return (info: info, genres: genres);
  }

  static bool _parseHasNextPage(Document doc) {
    final nextLink = safeQuery(doc, '.pagination .next');
    if (nextLink != null && attrOf(nextLink, 'href').isNotEmpty) {
      return true;
    }
    final currentPage =
        parseFirstInt(safeQuery(doc, '.pagination [aria-current="page"]')?.text) ??
            1;
    var maxPage = currentPage;
    for (final el in safeQueryAll(doc, '.pagination .page-numbers')) {
      if (el.classes.contains('prev') ||
          el.classes.contains('next') ||
          el.classes.contains('dots')) {
        continue;
      }
      final n = parseFirstInt(el.text);
      if (n != null && n > maxPage) maxPage = n;
    }
    return currentPage < maxPage;
  }
}
