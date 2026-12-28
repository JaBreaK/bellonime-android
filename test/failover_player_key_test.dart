import 'package:bellonime/core/utils/failover_logic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('playerAttemptKey', () {
    // Skenario temuan 4: ganti kualitas manual ke embed URL yang sama di
    // indeks kandidat yang sama (mis. embed sama untuk 1080p dan 720p).
    // Key lama hanya episode+URL+indeks, jadi state player lama
    // (_failoverDispatched, _webError, nonce bridge, watchdog,
    // resumeSeconds) dipakai ulang sementara callback membawa attempt baru.
    test('kualitas beda dengan URL dan indeks sama menghasilkan key beda', () {
      final before = playerAttemptKey(
        episodeId: 'ep-1',
        qualityId: '1080p',
        url: 'https://host.example/embed/abc',
        candidateIndex: 0,
        sessionId: 1,
      );
      final after = playerAttemptKey(
        episodeId: 'ep-1',
        qualityId: '720p',
        url: 'https://host.example/embed/abc',
        candidateIndex: 0,
        sessionId: 2,
      );
      expect(after, isNot(before));
    });

    test(
        'sesi kandidat baru dengan semua field lain sama menghasilkan key beda',
        () {
      // Retry kualitas yang sama ke URL+indeks yang sama tetap kandidat
      // baru: player wajib state baru, bukan mewarisi _failoverDispatched.
      final first = playerAttemptKey(
        episodeId: 'ep-1',
        qualityId: '720p',
        url: 'https://host.example/embed/abc',
        candidateIndex: 0,
        sessionId: 3,
      );
      final retry = playerAttemptKey(
        episodeId: 'ep-1',
        qualityId: '720p',
        url: 'https://host.example/embed/abc',
        candidateIndex: 0,
        sessionId: 4,
      );
      expect(retry, isNot(first));
    });

    test(
        'field identik menghasilkan key sama supaya stream yang '
        'dipertahankan tidak dibuat ulang', () {
      // Jalur keepCurrentStream (antrean habis saat nonton, pilihan
      // "Nanti saja"): sesi tidak berubah, key harus sama persis agar
      // playback yang jalan tidak restart.
      final a = playerAttemptKey(
        episodeId: 'ep-1',
        qualityId: 'auto',
        url: 'https://host.example/embed/abc',
        candidateIndex: 1,
        sessionId: 5,
      );
      final b = playerAttemptKey(
        episodeId: 'ep-1',
        qualityId: 'auto',
        url: 'https://host.example/embed/abc',
        candidateIndex: 1,
        sessionId: 5,
      );
      expect(b, a);
    });

    test('episode, URL, dan indeks kandidat tetap membedakan key', () {
      final base = playerAttemptKey(
        episodeId: 'ep-1',
        qualityId: '720p',
        url: 'https://host.example/embed/abc',
        candidateIndex: 0,
        sessionId: 1,
      );
      expect(
        playerAttemptKey(
          episodeId: 'ep-2',
          qualityId: '720p',
          url: 'https://host.example/embed/abc',
          candidateIndex: 0,
          sessionId: 1,
        ),
        isNot(base),
      );
      expect(
        playerAttemptKey(
          episodeId: 'ep-1',
          qualityId: '720p',
          url: 'https://host.example/embed/def',
          candidateIndex: 0,
          sessionId: 1,
        ),
        isNot(base),
      );
      expect(
        playerAttemptKey(
          episodeId: 'ep-1',
          qualityId: '720p',
          url: 'https://host.example/embed/abc',
          candidateIndex: 1,
          sessionId: 1,
        ),
        isNot(base),
      );
    });
  });
}
