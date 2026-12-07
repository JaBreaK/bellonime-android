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
    });
  });

  group('buildQualityOptions & host prioritization', () {
    test('ranks Blogger/odcdn/filedon ahead of Mega and collapses quality choices', () {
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
              ServerItem(title: 'Mega 480p', serverId: 's-m480'),
              ServerItem(title: 'odcdn', serverId: 's-od480'),
            ],
          ),
          QualityServer(
            title: '720p',
            serverList: [
              ServerItem(title: 'Mega 720p', serverId: 's-m720'),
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

      // Di Auto, default Blogger & host cepat selalu sebelum Mega
      final autoIds = options.first.candidates.map((c) => c.serverId).toList();
      expect(autoIds.first, 'direct:https://www.blogger.com/video.g?token=abc');
      expect(autoIds.indexOf('s-vip'), lessThan(autoIds.indexOf('s-m720')));

      // Di 720p, ondesuhd diprioritaskan di atas Mega 720p
      final q720 = options.firstWhere((o) => o.id == '720p');
      expect(q720.candidates.first.serverId, 's-hd720');
      expect(q720.candidates.last.serverId, 's-m720');

      // Preferensi user dipilih otomatis bila tersedia, fallback ke Auto jika tidak
      expect(pickInitialQuality(options, '720p')?.id, '720p');
      expect(pickInitialQuality(options, '360p')?.id, 'auto');
    });
  });

  group('buildVideoBridgeScript', () {
    test('embeds target resume position minus 3s context buffer', () {
      final script = buildVideoBridgeScript(resumeSeconds: 125);
      expect(script, contains('var TARGET_RESUME = 122;'));
      expect(script, contains('bellonimeVideoProgress'));

      final fresh = buildVideoBridgeScript(resumeSeconds: 2);
      expect(fresh, contains('var TARGET_RESUME = 0;'));
    });
  });
}
