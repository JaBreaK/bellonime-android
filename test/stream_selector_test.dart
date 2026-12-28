import 'package:bellonime/core/utils/stream_selector.dart';
import 'package:bellonime/core/utils/video_bridge_script.dart';
import 'package:bellonime/data/models/anime_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalizeStreamUrl', () {
    test('repairs broken Otakudesu double-embed filedon URLs', () {
      expect(
        normalizeStreamUrl(
          'https://filedon.co/embed/https://filedon.co/view/EgxDCy96Yh',
        ),
        'https://filedon.co/embed/EgxDCy96Yh',
      );
      expect(
        normalizeStreamUrl('https://filedon.co/view/abc123'),
        'https://filedon.co/embed/abc123',
      );
    });

    test('normalizes protocol-relative URLs and rejects invalid placeholders', () {
      expect(
        normalizeStreamUrl('//desustream.net/dstream/odcdn/?id=123'),
        'https://desustream.net/dstream/odcdn/?id=123',
      );
      expect(normalizeStreamUrl('no iframe found'), '');
      expect(normalizeStreamUrl(''), '');
      expect(normalizeStreamUrl('javascript:alert(1)'), '');
      expect(normalizeStreamUrl('https://www.solidfiles.com/e/Y8avxwKDnvzBv'), '');
      expect(normalizeStreamUrl('https://www54.zippyshare.com/v/abc/file.html'), '');
      expect(normalizeStreamUrl('https://hadestream.net/embed/123'), '');
      expect(isDefunctStreamHost('solidfiles'), isTrue);
      expect(isDefunctStreamHost('hadestream'), isTrue);
      expect(isDefunctStreamHost('desustream'), isFalse);
    });
  });

  group('computeHostPriority', () {
    test('ranks direct mp4/m3u8 first, reliable CDNs high, and dood/defunct last', () {
      expect(
        computeHostPriority('Wibufile', knownUrl: 'https://s0.wibufile.com/video/ep1.mp4'),
        0,
      );
      expect(
        computeHostPriority('Blogspot'),
        lessThan(computeHostPriority('desustream')),
      );
      expect(
        computeHostPriority('desustream'),
        lessThan(computeHostPriority('mp4load')),
      );
      expect(
        computeHostPriority('mp4load'),
        lessThan(computeHostPriority('Mega 720p')),
      );
      expect(
        computeHostPriority('Mega 720p'),
        lessThan(computeHostPriority('Doodstream')),
      );
    });
  });

  group('buildQualityOptions & host prioritization', () {
    test('ranks Blogger/odcdn/desustream/wibufile ahead of flaky old hosts and filters defunct hosts', () {
      const detail = EpisodeDetail(
        title: 'Doumo Suki Episode 10',
        animeId: 'doumo-suki',
        defaultStreamingUrl: 'https://www.blogger.com/video.g?token=abc',
        qualities: [
          QualityServer(
            title: 'unknown',
            serverList: [
              ServerItem(title: 'Blogspot', serverId: 's-blog'),
              ServerItem(title: 'VIP STREAMING', serverId: 's-vip'),
            ],
          ),
          QualityServer(
            title: '480p',
            serverList: [
              ServerItem(title: 'solidfiles', serverId: 's-dead'),
              ServerItem(title: 'mp4load', serverId: 's-mp4'),
              ServerItem(title: 'Mega 480p', serverId: 's-m480'),
              ServerItem(title: 'odcdn', serverId: 's-od480'),
            ],
          ),
          QualityServer(
            title: '720p',
            serverList: [
              ServerItem(title: 'Mega 720p', serverId: 's-m720'),
              ServerItem(title: 'filelions', serverId: 's-fl'),
              ServerItem(title: 'ondesuhd', serverId: 's-hd720'),
            ],
          ),
          QualityServer(
            title: '1080p',
            serverList: [
              ServerItem(title: 'Mega 1080p', serverId: 's-m1080'),
            ],
          ),
        ],
      );

      final options = buildQualityOptions(detail);
      expect(options.map((o) => o.id).toList(), ['auto', '1080p', '720p', '480p']);

      // Defunct solidfiles otomatis disaring keluar
      final q480Ids = options.firstWhere((o) => o.id == '480p').candidates.map((c) => c.serverId).toList();
      expect(q480Ids, isNot(contains('s-dead')));
      expect(q480Ids.first, 's-od480');

      // Di Auto, default Blogger & host cepat selalu sebelum Mega
      final autoIds = options.first.candidates.map((c) => c.serverId).toList();
      expect(autoIds.first, 'direct:https://www.blogger.com/video.g?token=abc');
      expect(autoIds.indexOf('s-vip'), lessThan(autoIds.indexOf('s-m720')));

      // Di 720p, ondesuhd diprioritaskan di atas filelions & Mega 720p
      final q720 = options.firstWhere((o) => o.id == '720p');
      expect(q720.candidates.first.serverId, 's-hd720');
      expect(q720.candidates.last.serverId, 's-m720');

      // Preferensi 1080p: pilih 1080p di Samehadaku, otomatis turun ke 720p di Otakudesu
      expect(pickInitialQuality(options, '1080p')?.id, '1080p');
      expect(pickInitialQuality(options, '720p')?.id, '720p');
      expect(pickInitialQuality(options, '360p')?.id, '480p');
      expect(pickInitialQuality(options, 'auto')?.id, 'auto');

      const otakudesuEp = EpisodeDetail(
        title: 'Doumo Suki Episode 10',
        animeId: 'doumo-suki',
        defaultStreamingUrl: 'https://desustream.net/dstream/odstream/?id=abc',
        qualities: [
          QualityServer(
            title: '720p',
            serverList: [ServerItem(title: 'ondesuhd', serverId: 'od-720')],
          ),
          QualityServer(
            title: '480p',
            serverList: [ServerItem(title: 'odcdn', serverId: 'od-480')],
          ),
        ],
      );
      final odOptions = buildQualityOptions(otakudesuEp);
      expect(pickInitialQuality(odOptions, '1080p')?.id, '720p');

      const autoOnlyEp = EpisodeDetail(
        title: 'Classic Ep 1',
        animeId: 'classic',
        defaultStreamingUrl: 'https://www.blogger.com/video.g?token=xyz',
      );
      final autoOnlyOpts = buildQualityOptions(autoOnlyEp);
      expect(pickInitialQuality(autoOnlyOpts, '1080p')?.id, 'auto');
    });
  });

  group('buildVideoBridgeScript', () {
    test('embeds target resume position minus 3s context buffer, ended flag & soft-404 detector', () {
      final script = buildVideoBridgeScript(resumeSeconds: 125, nonce: 'testnonce0123456789abcdef');
      expect(script, contains('var TARGET_RESUME = 122;'));
      expect(script, contains('bellonimeVideoProgress'));
      expect(script, contains('bellonimeVideoDead'));
      expect(script, contains('ended: !!ended'));
      expect(script, contains('__bnNonce'));
      expect(script, contains('testnonce0123456789abcdef'));

      final fresh = buildVideoBridgeScript(resumeSeconds: 2, nonce: 'testnonce0123456789abcdef');
      expect(fresh, contains('var TARGET_RESUME = 0;'));
    });
  });

  group('isDeadEmbedPageText', () {
    test('detects dead embed pages including File no longer accessible', () {
      for (final text in [
        'File no longer accessible',
        'This file was deleted',
        'Video not found',
        'File not found',
        'This video is unavailable',
        'The file you are looking for does not exist',
        'Error loading media: File could not be played',
        'Video tidak tersedia',
        'File sudah dihapus',
      ]) {
        expect(
          isDeadEmbedPageText(text, hasPlayableVideo: false),
          isTrue,
          reason: text,
        );
      }
    });

    test('playable video always wins and normal text is not dead', () {
      expect(
        isDeadEmbedPageText(
          'File no longer accessible',
          hasPlayableVideo: true,
        ),
        isFalse,
      );
      expect(
        isDeadEmbedPageText('Dragon Ball Super Episode 8', hasPlayableVideo: false),
        isFalse,
      );
      expect(
        isDeadEmbedPageText('File is available', hasPlayableVideo: false),
        isFalse,
      );
      expect(isDeadEmbedPageText('', hasPlayableVideo: false), isFalse);
      // Teks panjang halaman normal bukan halaman mati walau memuat frasa.
      expect(
        isDeadEmbedPageText(
          '${'x' * 1600} file not found',
          hasPlayableVideo: false,
        ),
        isFalse,
      );
    });

    test('bridge script carries the shared dead patterns', () {
      final script = buildVideoBridgeScript(
        resumeSeconds: 0,
        nonce: 'testnonce0123456789abcdef',
      );
      expect(script, contains('no'));
      expect(script, contains('accessible'));
      expect(script, contains('setTimeout(checkSoftDead, 8000);'));
    });
  });

  group('nextLowerQuality', () {
    QualityOption opt(String id) => QualityOption(
          id: id,
          label: id,
          chipLabel: id,
          candidates: [
            StreamCandidate(
              serverId: 's-$id',
              hostLabel: 'host',
              qualityKey: id,
              priority: 1,
            ),
          ],
        );

    test('steps down one rung at a time, skipping missing rungs', () {
      final options = [opt('auto'), opt('1080p'), opt('720p'), opt('480p')];
      expect(nextLowerQuality(options, '1080p')?.id, '720p');
      expect(nextLowerQuality(options, '720p')?.id, '480p');
      expect(nextLowerQuality(options, '480p'), isNull);
      expect(nextLowerQuality(options, 'auto'), isNull);

      final sparse = [opt('auto'), opt('1080p'), opt('480p')];
      expect(nextLowerQuality(sparse, '1080p')?.id, '480p');
      expect(nextLowerQuality(sparse, '4k')?.id, '1080p');
    });
  });
}
