import 'package:bellonime/core/utils/failover_logic.dart';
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
      // Kandidat resolusi tak diketahui (default/unknown) adalah tingkat
      // terpisah paling bawah, bukan bagian antrean Auto tingkat tertinggi.
      expect(
        options.map((o) => o.id).toList(),
        ['auto', '1080p', '720p', '480p', 'unknown'],
      );

      // Defunct solidfiles otomatis disaring keluar
      final q480Ids = options.firstWhere((o) => o.id == '480p').candidates.map((c) => c.serverId).toList();
      expect(q480Ids, isNot(contains('s-dead')));
      expect(q480Ids.first, 's-od480');

      // Auto ikut tangga resolusi: antreannya hanya tingkat tertinggi
      // (1080p). Kandidat unknown/default dan tingkat lebih rendah tidak
      // masuk Auto, jadi label Auto tidak pernah memutar resolusi yang
      // tidak diketahui atau lebih rendah tanpa konfirmasi turun.
      final auto = options.first;
      final autoIds = auto.candidates.map((c) => c.serverId).toList();
      expect(autoIds, ['s-m1080']);
      expect(auto.candidates.map((c) => c.qualityKey).toSet(), {'1080p'});
      expect(auto.chipLabel, '1080p (Auto)');
      expect(nextLowerQuality(options, 'auto')?.id, '720p');

      // Tingkat unknown tetap bisa dicapai lewat konfirmasi turun sampai
      // tingkat diketahui terendah habis; di dalamnya urutan host tetap
      // prioritas tercepat (bonus URL default hanya berlaku di sini).
      final unknown = options.last;
      expect(unknown.label, 'Auto (server lain)');
      expect(unknown.chipLabel, 'Auto (server lain)');
      expect(
        unknown.candidates.map((c) => c.serverId).toList(),
        [
          'direct:https://www.blogger.com/video.g?token=abc',
          's-blog',
          's-vip',
        ],
      );
      expect(nextLowerQuality(options, '480p')?.id, 'unknown');
      expect(nextLowerQuality(options, 'unknown'), isNull);
      // 'unknown' bukan preferensi kualitas: tersimpan pun awalnya Auto.
      expect(pickInitialQuality(options, 'unknown')?.id, 'auto');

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

  group('Auto tangga resolusi (F2)', () {
    // Keputusan Ade: "Auto ikut tangga resolusi, turun harus konfirmasi".
    // Antrean Auto hanya boleh berisi satu tingkat resolusi (tertinggi
    // yang tersedia); kandidat tingkat lebih rendah tidak boleh dicoba
    // sebelum tingkat di atasnya habis dan pengguna mengonfirmasi turun.
    test('server 360p host cepat tidak mendahului 1080p host lambat di Auto',
        () {
      const detail = EpisodeDetail(
        title: 'Ep 1',
        animeId: 'x',
        defaultStreamingUrl: '',
        qualities: [
          QualityServer(
            title: '1080p',
            serverList: [ServerItem(title: 'Mega 1080p', serverId: 's-m1080')],
          ),
          QualityServer(
            title: '720p',
            serverList: [ServerItem(title: 'filelions', serverId: 's-fl720')],
          ),
          QualityServer(
            title: '360p',
            serverList: [ServerItem(title: 'Blogspot', serverId: 's-blog360')],
          ),
        ],
      );
      final options = buildQualityOptions(detail);
      final auto = options.firstWhere((o) => o.id == 'auto');
      // Semua kandidat Auto se-resolusi di tingkat tertinggi.
      expect(auto.candidates.map((c) => c.qualityKey).toSet(), {'1080p'});
      expect(
        auto.candidates.map((c) => c.serverId),
        isNot(contains('s-blog360')),
      );
      expect(
        auto.candidates.map((c) => c.serverId),
        isNot(contains('s-fl720')),
      );
      // Batas konfirmasi antar tingkat: dari Auto, satu tingkat di bawah
      // tingkat awal Auto adalah 720p (bukan langsung habis/null).
      expect(nextLowerQuality(options, 'auto')?.id, '720p');
    });

    test('Auto mulai di 4K bila tersedia, turunnya ke 1080p', () {
      const detail = EpisodeDetail(
        title: 'Ep 1',
        animeId: 'x',
        defaultStreamingUrl: '',
        qualities: [
          QualityServer(
            title: '4K',
            serverList: [ServerItem(title: 'Mega 4K', serverId: 's-m4k')],
          ),
          QualityServer(
            title: '1080p',
            serverList: [ServerItem(title: 'Blogspot', serverId: 's-blog1080')],
          ),
        ],
      );
      final options = buildQualityOptions(detail);
      final auto = options.firstWhere((o) => o.id == 'auto');
      expect(auto.candidates.map((c) => c.qualityKey).toSet(), {'4k'});
      expect(nextLowerQuality(options, 'auto')?.id, '1080p');
    });

    test('kandidat resolusi tak diketahui tingkat terpisah di bawah '
        'tingkat diketahui, dicapai lewat konfirmasi turun', () {
      const detail = EpisodeDetail(
        title: 'Ep 1',
        animeId: 'x',
        defaultStreamingUrl: 'https://www.blogger.com/video.g?token=abc',
        qualities: [
          QualityServer(
            title: 'unknown',
            serverList: [ServerItem(title: 'VIP STREAMING', serverId: 's-vip')],
          ),
          // Grup non-tangga lain resolusinya juga tidak diketahui.
          QualityServer(
            title: 'MP4',
            serverList: [ServerItem(title: 'Blogspot', serverId: 's-mp4')],
          ),
          QualityServer(
            title: '720p',
            serverList: [ServerItem(title: 'Mega 720p', serverId: 's-m720')],
          ),
          QualityServer(
            title: '360p',
            serverList: [ServerItem(title: 'Blogspot', serverId: 's-blog360')],
          ),
        ],
      );
      final options = buildQualityOptions(detail);
      expect(
        options.map((o) => o.id).toList(),
        ['auto', '720p', '360p', 'unknown'],
      );
      final auto = options.firstWhere((o) => o.id == 'auto');
      // Antrean Auto hanya tingkat tertinggi (720p); default/unknown
      // tidak mendahului atau bergabung dengannya.
      expect(auto.candidates.map((c) => c.serverId).toList(), ['s-m720']);
      expect(auto.chipLabel, '720p (Auto)');
      // Turun bertahap sampai unknown sebagai tingkat terakhir.
      expect(nextLowerQuality(options, 'auto')?.id, '360p');
      expect(nextLowerQuality(options, '360p')?.id, 'unknown');
      expect(nextLowerQuality(options, 'unknown'), isNull);
      final unknown = options.firstWhere((o) => o.id == 'unknown');
      expect(unknown.label, 'Auto (server lain)');
      expect(unknown.chipLabel, 'Auto (server lain)');
      expect(
        unknown.candidates.map((c) => c.serverId).toList(),
        [
          'direct:https://www.blogger.com/video.g?token=abc',
          's-mp4',
          's-vip',
        ],
      );
      expect(
        unknown.candidates.map((c) => c.qualityKey).toSet(),
        {'unknown'},
      );
    });

    test('URL default host cepat tidak mendahului 4K host lambat di Auto',
        () {
      const detail = EpisodeDetail(
        title: 'Ep 1',
        animeId: 'x',
        // Blogger + bonus default jauh lebih cepat dari Mega, tapi
        // resolusinya tidak diketahui: tidak boleh diputar atas nama 4K.
        defaultStreamingUrl: 'https://www.blogger.com/video.g?token=abc',
        qualities: [
          QualityServer(
            title: '4K',
            serverList: [ServerItem(title: 'Mega 4K', serverId: 's-m4k')],
          ),
        ],
      );
      final options = buildQualityOptions(detail);
      expect(options.map((o) => o.id).toList(), ['auto', '4k', 'unknown']);
      final auto = options.firstWhere((o) => o.id == 'auto');
      expect(auto.candidates.map((c) => c.serverId).toList(), ['s-m4k']);
      expect(auto.chipLabel, '4K (Auto)');
      // Tidak ada tingkat diketahui di bawah 4K, jadi konfirmasi turun
      // langsung menawarkan tingkat unknown berlabel jujur.
      expect(nextLowerQuality(options, 'auto')?.id, 'unknown');
      expect(nextLowerQuality(options, '4k')?.id, 'unknown');
    });

    test('Auto tanpa resolusi eksplisit: tidak ada tingkat di bawahnya', () {
      const detail = EpisodeDetail(
        title: 'Ep 1',
        animeId: 'x',
        defaultStreamingUrl: 'https://www.blogger.com/video.g?token=xyz',
      );
      final options = buildQualityOptions(detail);
      // Jalur default tidak putus: tanpa tingkat diketahui, Auto sendiri
      // berisi kandidat unknown dan tidak ada tingkat di bawahnya.
      expect(options.map((o) => o.id).toList(), ['auto']);
      // Tidak ada kualitas diketahui yang bisa diklaim terbaik: label
      // dan chip Auto harus jujur menyebut server lain.
      expect(options.first.label, 'Auto (server lain)');
      expect(options.first.chipLabel, 'Auto (server lain)');
      expect(options.first.candidates, isNotEmpty);
      expect(
        options.first.candidates.map((c) => c.qualityKey).toSet(),
        {'unknown'},
      );
      expect(nextLowerQuality(options, 'auto'), isNull);
    });

    test('Auto di tingkat terendah: tidak ada turun lagi', () {
      const detail = EpisodeDetail(
        title: 'Ep 1',
        animeId: 'x',
        defaultStreamingUrl: '',
        qualities: [
          QualityServer(
            title: '360p',
            serverList: [ServerItem(title: 'Blogspot', serverId: 's-blog360')],
          ),
        ],
      );
      final options = buildQualityOptions(detail);
      final auto = options.firstWhere((o) => o.id == 'auto');
      expect(auto.candidates.map((c) => c.qualityKey).toSet(), {'360p'});
      expect(nextLowerQuality(options, 'auto'), isNull);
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
      // Hanya pola kuat yang gagal seketika. Frasa lemah seperti
      // "error loading media" / "tidak tersedia" sekarang sinyal penguat
      // yang butuh konfirmasi cek berikutnya (lihat classifyDeadEmbedText).
      for (final text in [
        'File no longer accessible',
        'This file was deleted',
        'Video not found',
        'File not found',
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

      // Tingkat unknown adalah tingkat terakhir di bawah tangga.
      final withUnknown = [opt('auto'), opt('1080p'), opt('480p'), opt('unknown')];
      expect(nextLowerQuality(withUnknown, '480p')?.id, 'unknown');
      expect(nextLowerQuality(withUnknown, 'unknown'), isNull);
    });
  });

  group('FailoverAttemptTracker', () {
    test('event dari attempt lama diabaikan setelah attempt baru mulai', () {
      final tracker = FailoverAttemptTracker();
      final first = tracker.beginAttempt();
      expect(tracker.isCurrent(first), isTrue);
      final second = tracker.beginAttempt();
      expect(second, greaterThan(first));
      expect(tracker.isCurrent(first), isFalse);
      expect(tracker.isCurrent(second), isTrue);
    });
  });

  group('watchdog playable evidence', () {
    test('progress halaman saja bukan bukti playable', () {
      // Halaman termuat 100% tapi tidak ada video playable: tetap gagal
      // setelah batas akhir, tidak menggantung.
      expect(
        watchdogDecision(
          elapsed: const Duration(seconds: 20),
          pageProgress: 100,
          hasPlayableEvidence: false,
        ),
        WatchdogDecision.fail,
      );
      // Di batas awal, halaman yang masih bergerak diberi waktu tambahan.
      expect(
        watchdogDecision(
          elapsed: const Duration(seconds: 10),
          pageProgress: 80,
          hasPlayableEvidence: false,
        ),
        WatchdogDecision.wait,
      );
      // Halaman macet di bawah 35% gagal di batas awal seperti sebelumnya.
      expect(
        watchdogDecision(
          elapsed: const Duration(seconds: 10),
          pageProgress: 10,
          hasPlayableEvidence: false,
        ),
        WatchdogDecision.fail,
      );
      // Bukti playable selalu menang.
      expect(
        watchdogDecision(
          elapsed: const Duration(seconds: 30),
          pageProgress: 0,
          hasPlayableEvidence: true,
        ),
        WatchdogDecision.playable,
      );
    });

    test('bukti playable butuh readyState cukup atau waktu bergerak', () {
      expect(
        isPlayableEvidence(readyState: 3, currentTime: 0, baselineTime: 0),
        isTrue,
      );
      expect(
        isPlayableEvidence(readyState: 2, currentTime: 2.5, baselineTime: 0),
        isTrue,
      );
      expect(
        isPlayableEvidence(readyState: 2, currentTime: 0, baselineTime: 0),
        isFalse,
      );
      expect(
        isPlayableEvidence(readyState: 1, currentTime: 5, baselineTime: 0),
        isFalse,
      );
    });
  });

  group('classifyDeadEmbedText', () {
    test('pola kuat langsung mati, pola lemah hanya sinyal penguat', () {
      expect(
        classifyDeadEmbedText('File no longer accessible',
            hasPlayableVideo: false),
        DeadEmbedSignal.strong,
      );
      expect(
        classifyDeadEmbedText('This video has been deleted',
            hasPlayableVideo: false),
        DeadEmbedSignal.strong,
      );
      expect(
        classifyDeadEmbedText('Error loading media: File could not be played',
            hasPlayableVideo: false),
        DeadEmbedSignal.weak,
      );
      expect(
        classifyDeadEmbedText('This content is no longer available',
            hasPlayableVideo: false),
        DeadEmbedSignal.weak,
      );
      expect(
        classifyDeadEmbedText('Video tidak tersedia', hasPlayableVideo: false),
        DeadEmbedSignal.weak,
      );
      // Video playable selalu menang, termasuk atas pola kuat.
      expect(
        classifyDeadEmbedText('File no longer accessible',
            hasPlayableVideo: true),
        DeadEmbedSignal.none,
      );
      // isDeadEmbedPageText hanya untuk pola kuat (gagal seketika).
      expect(
        isDeadEmbedPageText('Error loading media', hasPlayableVideo: false),
        isFalse,
      );
    });

    test('bridge script mengonfirmasi pola lemah di cek berikutnya', () {
      final script = buildVideoBridgeScript(
        resumeSeconds: 0,
        nonce: 'testnonce0123456789abcdef',
      );
      expect(script, contains('SOFT_DEAD_STRONG_RX'));
      expect(script, contains('SOFT_DEAD_WEAK_RX'));
      expect(script, contains('weakDeadSeen'));
      expect(script, contains('setTimeout(checkSoftDead, 12000);'));
      expect(script, contains('bellonimeVideoPlayable'));
    });
  });

  group('MidWatchOfferTracker', () {
    test('batal (nanti saja) boleh ditanya lagi setelah jeda, bukan penolakan',
        () {
      final tracker = MidWatchOfferTracker();
      final t0 = DateTime(2026, 12, 28, 9);
      tracker.recordSnooze('https://a.example/embed', t0);
      // Segera setelah batal tidak langsung ditanya lagi (anti loop dialog).
      expect(
        tracker.shouldOffer('https://a.example/embed',
            now: t0.add(const Duration(seconds: 5))),
        isFalse,
      );
      // Setelah jeda, boleh ditanya lagi: batal bukan menolak permanen.
      expect(
        tracker.shouldOffer('https://a.example/embed',
            now: t0.add(const Duration(seconds: 61))),
        isTrue,
      );
    });

    test('penolakan eksplisit tidak permanen bila error berulang/memburuk', () {
      final tracker = MidWatchOfferTracker();
      final t0 = DateTime(2026, 12, 28, 9);
      tracker.recordDecline('https://a.example/embed', positionSeconds: 100);
      expect(
        tracker.shouldOffer('https://a.example/embed', now: t0),
        isFalse,
      );
      // URL lain tidak ikut tertolak.
      expect(
        tracker.shouldOffer('https://b.example/embed', now: t0),
        isTrue,
      );
      // Error berulang untuk URL yang sama: tawarkan lagi.
      tracker.recordFailureWhileDeclined('https://a.example/embed');
      expect(
        tracker.shouldOffer('https://a.example/embed', now: t0),
        isFalse,
      );
      tracker.recordFailureWhileDeclined('https://a.example/embed');
      expect(
        tracker.shouldOffer('https://a.example/embed', now: t0),
        isTrue,
      );
    });

    test('penolakan gugur setelah playback pulih jauh dari titik tolak', () {
      final tracker = MidWatchOfferTracker();
      final t0 = DateTime(2026, 12, 28, 9);
      tracker.recordDecline('https://a.example/embed', positionSeconds: 100);
      tracker.onProgress('https://a.example/embed', 105);
      expect(
        tracker.shouldOffer('https://a.example/embed', now: t0),
        isFalse,
      );
      tracker.onProgress('https://a.example/embed', 115);
      expect(
        tracker.shouldOffer('https://a.example/embed', now: t0),
        isTrue,
      );
    });
  });

  group('candidate lock & host down', () {
    test('kandidat dikunci per pasangan kualitas+URL', () {
      expect(
        candidateTriedKey('1080p', 'https://a.example/embed'),
        isNot(candidateTriedKey('720p', 'https://a.example/embed')),
      );
      expect(
        candidateTriedKey('1080p', 'https://a.example/embed'),
        candidateTriedKey('1080p', 'https://a.example/embed'),
      );
    });

    test('hostDown hanya untuk error jaringan dan HTTP 5xx', () {
      expect(marksHostDown(FailoverFailureKind.network), isTrue);
      expect(marksHostDown(FailoverFailureKind.http5xx), isTrue);
      expect(marksHostDown(FailoverFailureKind.timeoutNoPlayable), isFalse);
      expect(marksHostDown(FailoverFailureKind.deadPage), isFalse);
      expect(marksHostDown(FailoverFailureKind.mediaError), isFalse);
      expect(marksHostDown(FailoverFailureKind.unsafeUrl), isFalse);
    });
  });
}
