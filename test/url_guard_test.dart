import 'package:bellonime/core/network/url_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UrlGuard.isSafeRemoteConfigUrl', () {
    test('menerima HTTPS host publik', () {
      expect(
        UrlGuard.isSafeRemoteConfigUrl(Uri.parse('https://v1.samehadaku.si')),
        isTrue,
      );
      expect(
        UrlGuard.isSafeRemoteConfigUrl(
          Uri.parse('https://api.shinigami.io/v1'),
        ),
        isTrue,
      );
    });

    test('menolak http, privat, localhost, userinfo, port asing', () {
      for (final raw in [
        'http://v1.samehadaku.si',
        'https://127.0.0.1',
        'https://192.168.1.10',
        'https://10.0.0.5',
        'https://172.16.0.9',
        'https://[::1]',
        'https://localhost',
        'https://router.local',
        'https://intranet',
        'https://user:pass@evil.example.com',
        'https://evil.example.com:8443',
        'https://100.64.1.1',
      ]) {
        expect(
          UrlGuard.isSafeRemoteConfigUrl(Uri.parse(raw)),
          isFalse,
          reason: raw,
        );
      }
    });
  });

  group('UrlGuard.isSafeStreamUrl', () {
    test('menerima http/https publik, menolak privat dan skema asing', () {
      expect(UrlGuard.isSafeStreamUrl('https://cdn.example.com/a.m3u8'), isTrue);
      expect(UrlGuard.isSafeStreamUrl('http://cdn.example.com/a.mp4'), isTrue);
      expect(UrlGuard.isSafeStreamUrl('https://192.168.0.2/a.mp4'), isFalse);
      expect(UrlGuard.isSafeStreamUrl('file:///etc/passwd'), isFalse);
      expect(UrlGuard.isSafeStreamUrl('javascript:alert(1)'), isFalse);
    });
  });
}
