import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:bellonime/core/network/sni_fragment_relay.dart';
import 'package:bellonime/core/network/windows_curl_client.dart';
import 'package:bellonime/data/scrapers/otakudesu_scraper.dart';
import 'package:bellonime/data/scrapers/samehadaku_scraper.dart';
import 'package:bellonime/data/scrapers/scraper_utils.dart';
import 'package:bellonime/data/scrapers/sokuja_scraper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('scraper_utils', () {
    test('extracts slugs, iframe src, camelCase keys, and direct text', () {
      expect(
        extractSlug('https://v2.samehadaku.how/anime/sousou-no-frieren/'),
        'sousou-no-frieren',
      );
      expect(
        extractSlug('https://otakudesu.blog/episode/frieren-ep-1/?ref=home#top'),
        'frieren-ep-1',
      );
      expect(
        extractIframeSrc(
          '<div class="wrap"><iframe src="https://sametv.online/e/abc&#038;q=1080p" allowfullscreen></iframe></div>',
        ),
        'https://sametv.online/e/abc&q=1080p',
      );
      expect(toCamelCaseKey('Total Episode:'), 'totalEpisode');
      expect(toCamelCaseKey('Tanggal Rilis:'), 'tanggalRilis');
    });

    test('fragments TLS ClientHello record across SNI hostname cleanly', () {
      final hostBytes = utf8.encode('v2.samehadaku.how');
      final payload = Uint8List.fromList([
        ...List<int>.filled(24, 0x01),
        ...hostBytes,
        ...List<int>.filled(16, 0x02),
      ]);
      final record = Uint8List.fromList([
        0x16,
        0x03,
        0x01,
        (payload.length >> 8) & 0xFF,
        payload.length & 0xFF,
        ...payload,
      ]);

      final fragments = fragmentTlsClientHello(record, 'v2.samehadaku.how');
      expect(fragments.length, 2);
      expect(fragments[0][0], 0x16);
      expect(fragments[1][0], 0x16);

      // Reassembling both TLS record payloads yields the exact original payload
      final reassembled = Uint8List.fromList([
        ...fragments[0].sublist(5),
        ...fragments[1].sublist(5),
      ]);
      expect(reassembled, payload);
      // Neither single fragment contains the full unbroken SNI hostname
      expect(utf8.decode(fragments[0].sublist(5), allowMalformed: true).contains('v2.samehadaku.how'), isFalse);
      expect(utf8.decode(fragments[1].sublist(5), allowMalformed: true).contains('v2.samehadaku.how'), isFalse);
    });
  });

  group('SamehadakuScraper pure HTML parsers', () {
    test('parses home top 10 carousel', () {
      const html = '''
        <div class="widget_senction">
          <div class="topten-animesu">
            <ul>
              <li>
                <a class="series" href="https://v2.samehadaku.how/anime/solo-leveling-s2/">
                  <img src="https://i0.wp.com/cdn.example.com/sl.jpg" />
                  <span class="is-topten">TOP 1</span>
                  <span class="judul">Solo Leveling S2</span>
                  <span class="rating">8.95</span>
                </a>
              </li>
            </ul>
          </div>
        </div>
      ''';
      final list = SamehadakuScraper.parseHomeTop10Html(html);
      expect(list.length, 1);
      expect(list.first.animeId, 'solo-leveling-s2');
      expect(list.first.title, 'Solo Leveling S2');
      expect(list.first.rank, 1);
      expect(list.first.score, '8.95');
      expect(list.first.poster, 'https://cdn.example.com/sl.jpg');
    });

    test('parses home bundle (top 10 + recent) in a single pass', () {
      const html = '''
        <div class="topten-animesu">
          <ul>
            <li>
              <a class="series" href="https://v2.samehadaku.how/anime/frieren/">
                <img src="https://cdn.example.com/f.jpg" />
                <span class="is-topten">TOP 1</span>
                <span class="judul">Frieren</span>
                <span class="rating">9.15</span>
              </a>
            </li>
          </ul>
        </div>
        <div class="post-show">
          <ul>
            <li>
              <div class="thumb">
                <a href="https://v2.samehadaku.how/frieren-episode-28/">
                  <img src="https://cdn.example.com/f28.jpg" />
                </a>
              </div>
              <div class="dtla">
                <h2 class="entry-title">
                  <a href="https://v2.samehadaku.how/anime/frieren/">Frieren</a>
                </h2>
                <span>Episode 28</span>
                <span>Released on: 1 hour ago</span>
              </div>
            </li>
          </ul>
        </div>
      ''';
      final bundle = SamehadakuScraper.parseHomeBundleHtml(html);
      expect(bundle.top10.length, 1);
      expect(bundle.top10.first.animeId, 'frieren');
      expect(bundle.recent.items.length, 1);
      expect(bundle.recent.items.first.episodeId, 'frieren-episode-28');
      expect(bundle.recent.hasNext, isTrue);
    });

    test('parses Alpine x-data genres JSON', () {
      const html = '''
        <div x-data='genreMultiSelect({ genres: [{"slug":"action","name":"Action"},{"slug":"school","name":"School"}] })'></div>
      ''';
      final genres = SamehadakuScraper.parseGenresHtml(html);
      expect(genres.length, 2);
      expect(genres.first.genreId, 'action');
      expect(genres.last.title, 'School');
    });

    test('parses recent list & pagination', () {
      const html = '''
        <div class="post-show">
          <ul>
            <li>
              <div class="thumb">
                <a href="https://v2.samehadaku.how/frieren-episode-12/">
                  <img src="https://cdn.example.com/f.jpg" />
                </a>
              </div>
              <div class="dtla">
                <h2 class="entry-title">
                  <a href="https://v2.samehadaku.how/anime/frieren/">Sousou no Frieren</a>
                </h2>
                <span>Episode 12</span>
                <span>Released on: 2 hours ago</span>
              </div>
            </li>
          </ul>
        </div>
        <div class="pagination"><span>Page 1 of 42</span></div>
      ''';
      final page = SamehadakuScraper.parseRecentHtml(html);
      expect(page.items.length, 1);
      expect(page.items.first.animeId, 'frieren');
      expect(page.items.first.episodeId, 'frieren-episode-12');
      expect(page.items.first.episodes, '12');
      expect(page.items.first.releasedOn, '2 hours ago');
      expect(page.hasNext, isTrue);
    });

    test('parses card2 grid (genre/popular/completed/search)', () {
      const html = '''
        <div class="anime-grid">
          <article class="animepost">
            <div class="animposx">
              <a href="https://v2.samehadaku.how/anime/horimiya/" title="Horimiya">
                <div class="content-thumb">
                  <img data-src="https://cdn.example.com/horimiya.jpg" />
                  <div class="type">TV</div>
                  <div class="score">8.20</div>
                </div>
                <div class="data">
                  <div class="title">Horimiya</div>
                  <div class="type">Completed</div>
                </div>
              </a>
            </div>
          </article>
        </div>
        <div class="pagination"><span>Page 2 of 2</span></div>
      ''';
      final page = SamehadakuScraper.parseCard2ListHtml(html);
      expect(page.items.length, 1);
      expect(page.items.first.animeId, 'horimiya');
      expect(page.items.first.poster, 'https://cdn.example.com/horimiya.jpg');
      expect(page.items.first.type, 'TV');
      expect(page.items.first.score, '8.20');
      expect(page.hasNext, isFalse);
    });

    test('parses anime detail with metadata, genres, batch, and episodes', () {
      const html = '''
        <h1>Nonton Anime Sousou no Frieren Sub Indo</h1>
        <div class="thumb"><img src="https://v2.samehadaku.how/wp-content/uploads/frieren.jpg" /></div>
        <div class="score">★ 9.15</div>
        <div class="flex items-center gap-1.5">
          <a href="https://v2.samehadaku.how/genre/fantasy/">Fantasy</a>
          <a href="https://v2.samehadaku.how/genre/adventure/">Adventure</a>
        </div>
        <div>
          <h3>Detail Anime</h3>
          <div class="grid">
            <div><span>Japanese</span><span>葬送のフリーレン</span></div>
            <div><span>Status</span><span>Completed</span></div>
            <div><span>Type</span><span>TV</span></div>
            <div><span>Total Episode</span><span>28</span></div>
            <div><span>Studio</span><span>Madhouse</span></div>
          </div>
        </div>
        <div class="entry-content entry-content-single">
          <p>Sinopsis: Petualangan penyihir elf Frieren.</p>
        </div>
        <div class="listbatch">
          <a href="https://v2.samehadaku.how/batch/frieren-batch/">Download Batch</a>
        </div>
        <h4><a href="https://v2.samehadaku.how/frieren-episode-28/">Episode 28</a></h4>
        <h4><a href="https://v2.samehadaku.how/frieren-episode-1/">Episode 1</a></h4>
      ''';
      final detail = SamehadakuScraper.parseDetailHtml(html);
      expect(detail, isNotNull);
      expect(detail!.title, 'Sousou no Frieren');
      expect(detail.japanese, '葬送のフリーレン');
      expect(detail.score, '9.15');
      expect(detail.episodes, '28');
      expect(detail.studios, 'Madhouse');
      expect(detail.batchId, 'frieren-batch');
      expect(detail.genreList.length, 2);
      expect(detail.episodeList.length, 2);
      expect(detail.firstEpisode?.episodeId, 'frieren-episode-1');
      expect(detail.latestEpisode?.episodeId, 'frieren-episode-28');
    });

    test('parses episode servers, downloads, prev/next, and related episodes', () {
      const html = '''
        <h1 class="entry-title">Sousou no Frieren Episode 12 Sub Indo</h1>
        <div id="player_embed"><iframe src="https://sametv.online/embed/xyz"></iframe></div>
        <div class="server_option">
          <ul>
            <li><div class="east_player_option" data-post="551" data-nume="1" data-type="schtml">Vidhide 1080p</div></li>
            <li><div class="east_player_option" data-post="551" data-nume="2" data-type="schtml" data-embed='<iframe src="https://direct.example.com/e/1"></iframe>'>Blogspot 720p</div></li>
            <li><div class="east_player_option disabled" data-post="551" data-nume="3" data-type="schtml">Dead 480p</div></li>
          </ul>
        </div>
        <div class="naveps">
          <div class="nvs"><a href="https://v2.samehadaku.how/frieren-episode-11/">Prev</a></div>
          <div class="nvs nvsc"><a href="https://v2.samehadaku.how/anime/frieren/">All</a></div>
          <div class="nvs"><a href="https://v2.samehadaku.how/frieren-episode-13/">Next</a></div>
        </div>
        <div class="download-eps">
          <p>MKV</p>
          <ul>
            <li><strong>1080p</strong><span><a href="https://pixeldrain.com/u/123">Pixeldrain</a></span></li>
          </ul>
        </div>
      ''';
      final ep = SamehadakuScraper.parseEpisodeHtml(html, nonce: 'abc999');
      expect(ep, isNotNull);
      expect(ep!.animeId, 'frieren');
      expect(ep.defaultStreamingUrl, 'https://sametv.online/embed/xyz');
      expect(ep.prevEpisodeId, 'frieren-episode-11');
      expect(ep.nextEpisodeId, 'frieren-episode-13');
      expect(ep.qualities.length, 2);
      expect(ep.qualities.first.title, '720p');
      expect(
        ep.qualities.first.serverList.first.serverId,
        'direct:https://direct.example.com/e/1',
      );
      expect(ep.qualities.last.title, '1080p');
      expect(ep.qualities.last.serverList.first.serverId, 'sh|551|1|schtml|abc999');
      expect(ep.downloadData?.formats.first.title, 'MKV');
    });
  });

  group('OtakudesuScraper pure HTML parsers', () {
    test('parses home ongoing carousel and genre list', () {
      const homeHtml = '''
        <div class="venz">
          <ul>
            <li>
              <div class="detpost">
                <a href="https://otakudesu.blog/anime/dandadan-sub-indo/">
                  <img src="https://otakudesu.blog/wp-content/uploads/ddd.jpg" />
                  <h2 class="jdlflm">Dandadan</h2>
                </a>
                <div class="epz">Episode 10</div>
                <div class="epztipe">Kamis</div>
                <div class="newnime">10 Des</div>
              </div>
            </li>
          </ul>
        </div>
      ''';
      final items = OtakudesuScraper.parseHomeOngoingHtml(homeHtml);
      expect(items.length, 1);
      expect(items.first.animeId, 'dandadan-sub-indo');
      expect(items.first.episodes, '10');
      expect(items.first.releasedOn, '10 Des');

      const bundleHtml = '''
        <div class="venz">
          <ul>
            <li>
              <div class="detpost">
                <a href="https://otakudesu.blog/anime/dandadan-sub-indo/">
                  <img src="https://otakudesu.blog/wp-content/uploads/ddd.jpg" />
                  <h2 class="jdlflm">Dandadan</h2>
                </a>
                <div class="epz">Episode 10</div>
                <div class="epztipe">Kamis</div>
                <div class="newnime">10 Des</div>
              </div>
            </li>
          </ul>
        </div>
        <div class="venz">
          <ul>
            <li>
              <div class="detpost">
                <a href="https://otakudesu.blog/anime/frieren-sub-indo/">
                  <img src="https://otakudesu.blog/wp-content/uploads/fr.jpg" />
                  <h2 class="jdlflm">Frieren</h2>
                </a>
                <div class="epz">28 Episode</div>
                <div class="epztipe">9.15</div>
                <div class="newnime">01 Des</div>
              </div>
            </li>
          </ul>
        </div>
      ''';
      final bundle = OtakudesuScraper.parseHomeBundleHtml(bundleHtml);
      expect(bundle.ongoing.length, 1);
      expect(bundle.ongoing.first.animeId, 'dandadan-sub-indo');
      expect(bundle.completed.length, 1);
      expect(bundle.completed.first.animeId, 'frieren-sub-indo');
      expect(bundle.completed.first.score, '9.15');

      const genreHtml = '''
        <ul class="genres">
          <li><a href="https://otakudesu.blog/genres/action/">Action</a></li>
          <li><a href="https://otakudesu.blog/genres/comedy/">Comedy</a></li>
        </ul>
      ''';
      final genres = OtakudesuScraper.parseGenresHtml(genreHtml);
      expect(genres.length, 2);
      expect(genres.first.genreId, 'action');
    });

    test('parses anime detail with batch and episodes', () {
      const html = '''
        <div id="venkonten">
          <div class="fotoanime"><img src="https://otakudesu.blog/img/jjk.jpg" /></div>
        </div>
        <div class="infozingle">
          <p><span><b>Judul</b>: Jujutsu Kaisen</span></p>
          <p><span><b>Skor</b>: 8.65</span></p>
          <p><span><b>Status</b>: Completed</span></p>
          <p><span><b>Total Episode</b>: 24</span></p>
          <p><span><b>Genre</b>: <a href="https://otakudesu.blog/genres/action/">Action</a></span></p>
        </div>
        <div class="sinopc"><p>Sinopsis: Yuji Itadori menelan jari Sukuna.</p></div>
        <div class="episodelist">
          <ul>
            <li><a href="https://otakudesu.blog/batch/jjk-batch-sub-indo/">JJK Batch</a></li>
          </ul>
        </div>
        <div class="episodelist">
          <ul>
            <li><a href="https://otakudesu.blog/episode/jjk-ep-24-sub-indo/">JJK Episode 24 Sub Indo</a></li>
            <li><a href="https://otakudesu.blog/episode/jjk-ep-1-sub-indo/">JJK Episode 1 Sub Indo</a></li>
          </ul>
        </div>
      ''';
      final detail = OtakudesuScraper.parseDetailHtml(html);
      expect(detail, isNotNull);
      expect(detail!.title, 'Jujutsu Kaisen');
      expect(detail.score, '8.65');
      expect(detail.batchId, 'jjk-batch-sub-indo');
      expect(detail.genreList.first.genreId, 'action');
      expect(detail.episodeList.length, 2);
      expect(detail.firstEpisode?.episodeId, 'jjk-ep-1-sub-indo');
      expect(detail.latestEpisode?.episodeId, 'jjk-ep-24-sub-indo');
    });

    test('parses episode mirrorstream base64 tokens, downloads, and navigation', () {
      final token720 = base64Encode(utf8.encode('{"id":1234,"i":0,"q":"720p"}'));
      final html = '''
        <h1 class="posttl">Jujutsu Kaisen Episode 5 Subtitle Indonesia</h1>
        <div class="prevnext">
          <div class="flir">
            <a href="https://otakudesu.blog/episode/jjk-ep-4/">Previous Eps.</a>
            <a href="https://otakudesu.blog/anime/jjk-sub-indo/">See All Episodes</a>
            <a href="https://otakudesu.blog/episode/jjk-ep-6/">Next Eps.</a>
          </div>
        </div>
        <div class="responsive-embed-stream">
          <iframe src="https://desustream.info/dstream/ondemand/abc"></iframe>
        </div>
        <div class="mirrorstream">
          <ul class="m720p">
            Mirror 720p
            <li><a href="#" data-content="$token720">Ondemand</a></li>
          </ul>
        </div>
        <div class="download">
          <ul>
            <li><strong>Mp4 720p</strong><i>120 MB</i><a href="https://mega.nz/file/123">Mega</a></li>
          </ul>
        </div>
        <ul class="keyingpost">
          <li><a href="https://otakudesu.blog/episode/jjk-ep-5/">Episode 5</a></li>
        </ul>
      ''';
      final ep = OtakudesuScraper.parseEpisodeHtml(html);
      expect(ep, isNotNull);
      expect(ep!.animeId, 'jjk-sub-indo');
      expect(ep.prevEpisodeId, 'jjk-ep-4');
      expect(ep.nextEpisodeId, 'jjk-ep-6');
      expect(ep.defaultStreamingUrl, 'https://desustream.info/dstream/ondemand/abc');
      expect(ep.qualities.length, 1);
      expect(ep.qualities.first.title, '720p');
      expect(ep.qualities.first.serverList.first.serverId, 'od|1234|0|720p');
      expect(ep.downloadData?.qualities.first.size, '120 MB');
      expect(ep.relatedEpisodes.first.title, 'Episode 5');
    });
  });

  group('WindowsCurlClient response decoding', () {
    test('parses plain HTML body and trailing status/url metadata', () {
      final raw = utf8.encode(
        '<html><title>Samehadaku</title></html>\n__BELLONIME_META__:200\thttps://v2.samehadaku.how/',
      );
      final parsed = WindowsCurlClient.parseRawOutput(raw);
      expect(parsed, isNotNull);
      expect(parsed!.statusCode, 200);
      expect(parsed.finalUrl, 'https://v2.samehadaku.how/');
      expect(parsed.body, '<html><title>Samehadaku</title></html>');
    });

    test('transparently decompresses gzip body before metadata marker', () {
      const html = '<html><body><h1>Sousou no Frieren</h1></body></html>';
      final gzBody = gzip.encode(utf8.encode(html));
      final meta = utf8.encode(
        '\n__BELLONIME_META__:200\thttps://v2.samehadaku.how/anime/frieren/',
      );
      final parsed = WindowsCurlClient.parseRawOutput([...gzBody, ...meta]);
      expect(parsed, isNotNull);
      expect(parsed!.statusCode, 200);
      expect(parsed.body, html);
      expect(parsed.finalUrl, 'https://v2.samehadaku.how/anime/frieren/');
    });
  });

  group('SokujaScraper pure parsers', () {
    test('resolves Next.js _next/image proxy URLs and relative paths', () {
      expect(
        SokujaScraper.resolveMediaUrl(
          '/_next/image/?url=%2Fuploads%2F2026%2F09%2Fposter.webp&amp;w=640&amp;q=75',
          'https://x7.sokuja.uk',
        ),
        'https://x7.sokuja.uk/uploads/2026/09/poster.webp',
      );
      expect(
        SokujaScraper.resolveMediaUrl(
          '/uploads/2026/12/thumb.webp',
          'https://x7.sokuja.uk',
        ),
        'https://x7.sokuja.uk/uploads/2026/12/thumb.webp',
      );
    });

    test('parses home bundle (popular, ongoing, completed, and latest flight cards)', () {
      const flightPayload =
          r'1:["$","$L3e","ep-11240",{"prefetch":false,"href":"/ao-ashi-season-2-episode-11-subtitle-indonesia/","children":[["$","div",null,{"children":[["$","$L3f",null,{"src":"/uploads/2026/12/ao.webp","alt":"Ao Ashi Season 2"}],["$","span",null,{"children":["EP ","11"]}],["$","span",null,{"children":"TV"}],["$","span",null,{"children":"Ongoing"}]]}],["$","div",null,{"children":[["$","span",null,{"children":["Episode ","11"]}],["$","span",null,{"children":["· ","2 jam lalu"]}]]}]]}]';
      final html = '''
        <h2>Anime Populer Mingguan</h2>
        <div><a class="group block" href="/anime/black-clover-season-2-subtitle-indonesia/">
          <img alt="Black Clover Season 2" src="/_next/image/?url=%2Fuploads%2Fbc.webp&amp;w=640&amp;q=75" />
          <span>TV</span><span>★ 8.7</span>
        </a></div>
        <h2>Ongoing Series</h2>
        <div><a class="group block" href="/anime/ao-ashi-season-2-subtitle-indonesia/">
          <img alt="Ao Ashi Season 2" src="/uploads/ao.webp" />
          <span>TV</span>
        </a></div>
        <h2>Anime Completed</h2>
        <div><a class="group block" href="/anime/bleach-subtitle-indonesia/">
          <img alt="Bleach" src="https://gbr.sokuja.uk/bleach.jpg" />
          <span>TV</span>
        </a></div>
        <h2>Update Terbaru</h2>
        <a href="/?page=2">2</a>
        <script>self.__next_f.push(${jsonEncode([1, flightPayload])})</script>
      ''';

      final bundle = SokujaScraper.parseHomeBundleHtml(html);
      expect(bundle.popular.length, 1);
      expect(bundle.popular.first.title, 'Black Clover Season 2');
      expect(bundle.popular.first.rank, 1);
      expect(bundle.popular.first.poster, 'https://x7.sokuja.uk/uploads/bc.webp');
      expect(bundle.ongoing.items.length, 1);
      expect(bundle.completed.items.length, 1);
      expect(bundle.latest.items.length, 1);
      expect(bundle.latest.items.first.title, 'Ao Ashi Season 2');
      expect(bundle.latest.items.first.episodes, '11');
      expect(bundle.latest.items.first.episodeId, 'ao-ashi-season-2-episode-11-subtitle-indonesia');
      expect(bundle.latest.items.first.releasedOn, '2 jam lalu');
      expect(bundle.latest.hasNext, isTrue);
    });

    test('parses native search JSON and genres HTML', () {
      const searchJson = '''
        {"results":[{"slug":"one-piece-subtitle-indonesia","title":"One Piece","thumbnailUrl":"https://gbr.sokuja.uk/op.jpg","type":"TV","status":"Hiatus","score":"8.72"}]}
      ''';
      final items = SokujaScraper.parseSearchJson(searchJson);
      expect(items, isNotNull);
      expect(items!.length, 1);
      expect(items.first.animeId, 'one-piece-subtitle-indonesia');
      expect(items.first.score, '8.72');
      // JSON valid tanpa hasil = kosong, respons rusak = null (error).
      expect(SokujaScraper.parseSearchJson('{"results":[]}'), isEmpty);
      expect(SokujaScraper.parseSearchJson('<html>blocked</html>'), isNull);

      const genreHtml =
          '<a href="/genre/action/"><span>Action</span><span>337</span></a>'
          '<a href="/genre/isekai/"><span>Isekai</span><span>120</span></a>';
      final genres = SokujaScraper.parseGenresHtml(genreHtml);
      expect(genres.length, 2);
      expect(genres.first.genreId, 'action');
    });

    test('parses detail HTML with flight episodes and episode HTML with expanded MP4 CDN mirrors', () {
      final flightEps = jsonEncode([
        {
          'id': 10866,
          'slug': 'one-piece-episode-1179-subtitle-indonesia',
          'title': 'One Piece Episode 1179',
          'episodeNumber': 1179,
          'createdAt': r'$D2026-09-20T16:00:00Z',
        },
        {
          'id': 10867,
          'slug': 'one-piece-episode-1180-subtitle-indonesia',
          'title': 'One Piece Episode 1180',
          'episodeNumber': 1180,
          'createdAt': r'$D2026-09-27T16:00:00Z',
        },
      ]);
      final detailHtml = '''
        <h1>One Piece Subtitle Indonesia</h1>
        <script type="application/ld+json">{"alternateName":"ワンピース","ratingValue":87.2,"bestRating":100,"image":"https://gbr.sokuja.uk/op.jpg"}</script>
        <dl class="space-y-2">
          <dt>Status</dt><dd>Ongoing</dd>
          <dt>Tipe</dt><dd>TV</dd>
          <dt>Studio</dt><dd>Toei Animation</dd>
          <dt>Tahun</dt><dd>1999</dd>
        </dl>
        <a href="/genre/action/">Action</a>
        <div class="prose"><p>Petualangan Monkey D. Luffy.</p></div>
        <div>Informasi Anime</div>
        <script>self.__next_f.push(${jsonEncode([1, 'episodes:$flightEps'])})</script>
      ''';
      final det = SokujaScraper.parseDetailHtml(detailHtml);
      expect(det, isNotNull);
      expect(det!.title, 'One Piece');
      expect(det.score, '8.72');
      expect(det.studios, 'Toei Animation');
      expect(det.episodeList.length, 2);
      expect(det.episodeList.first.episodeId, 'one-piece-episode-1180-subtitle-indonesia');

      final epFlight =
          '{"episodeId":10867,"prev":{"slug":"one-piece-episode-1179-subtitle-indonesia","title":"Ep 1179"},"next":{"slug":"one-piece-episode-1181-subtitle-indonesia","title":"Ep 1181"}}';
      final epHtml = '''
        <div id="video-player-area"></div>
        <h1>One Piece Episode 1180 Subtitle Indonesia</h1>
        <script>{"thumbnailUrl":"https://gbr.sokuja.uk/op.jpg"}</script>
        <h2>Episode Lainnya</h2>
        <a href="/one-piece-episode-1179-subtitle-indonesia/"><img alt="Episode 1179" src="/uploads/ep1179.webp" /></a>
        <h2>Informasi Series</h2>
        <a href="/anime/one-piece-subtitle-indonesia/"><img alt="One Piece" src="https://gbr.sokuja.uk/op.jpg" /></a>
        <script>self.__next_f.push(${jsonEncode([1, epFlight])})</script>
      ''';
      const mirrorsJson = '''
        {
          "mirrors": [
            {"id":1,"serverName":"SOKUJA","embedUrl":"https://storages.sokuja.uk/op-1080p.mp4","embedType":"mp4","quality":"1080p"},
            {"id":2,"serverName":"SOKUJA","embedUrl":"https://storages.sokuja.uk/op-720p.mp4","embedType":"mp4","quality":"720p"}
          ],
          "videoHostFallbackGroups": [
            ["storages.sokuja.uk","ww.opqrstuvwxyz.uk","youtube.jantan.net","storages.sokuja.id"]
          ]
        }
      ''';
      final ep = SokujaScraper.parseEpisodeHtml(
        epHtml,
        mirrorsJson: mirrorsJson,
        episodeSlug: 'one-piece-episode-1180-subtitle-indonesia',
      );
      expect(ep, isNotNull);
      expect(ep!.animeId, 'one-piece-subtitle-indonesia');
      expect(ep.prevEpisodeId, 'one-piece-episode-1179-subtitle-indonesia');
      expect(ep.nextEpisodeId, 'one-piece-episode-1181-subtitle-indonesia');
      expect(ep.relatedEpisodes.length, 1);
      expect(ep.qualities.length, 2);
      final q1080 = ep.qualities.firstWhere((q) => q.title == '1080p');
      expect(q1080.serverList.length, 4);
      // Open non-CF mirror prioritized ahead of strict CF storages.sokuja.uk
      expect(q1080.serverList.first.serverId, 'direct:https://ww.opqrstuvwxyz.uk/op-1080p.mp4');
      expect(q1080.serverList.last.serverId, 'direct:https://storages.sokuja.uk/op-1080p.mp4');
      expect(ep.downloadData?.formats.first.title, 'MP4 Direct');
    });
  });
}
