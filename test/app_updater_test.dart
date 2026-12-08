import 'package:bellonime/core/utils/app_updater.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Semver comparison', () {
    test('compares tags cleanly with and without v prefix or build metadata', () {
      expect(normalizeVersionTag('v1.3.0+7'), '1.3.0');
      expect(normalizeVersionTag('V1.2.2-beta.1'), '1.2.2');
      expect(compareSemver('1.3.0', '1.2.2'), greaterThan(0));
      expect(compareSemver('v1.10.0', '1.9.9'), greaterThan(0));
      expect(compareSemver('v1.2.2', '1.2.2'), 0);
      expect(compareSemver('1.2.1', '1.2.2'), lessThan(0));
      expect(isNewerVersion(currentVersion: '1.2.2', latestTag: 'v1.3.0'), isTrue);
      expect(isNewerVersion(currentVersion: '1.3.0', latestTag: 'v1.3.0'), isFalse);
      expect(isNewerVersion(currentVersion: '1.3.0', latestTag: 'v1.2.2'), isFalse);
    });
  });

  group('parseGitHubReleaseUpdate', () {
    test('picks matching ABI from standard GitHub release assets', () {
      final json = {
        'tag_name': 'v1.4.0',
        'name': 'BelloNime Android v1.4.0',
        'draft': false,
        'prerelease': false,
        'html_url': 'https://github.com/JaBreaK/bellonime-android/releases/tag/v1.4.0',
        'body': '- Perbaikan player\n- Mode gelap baru',
        'assets': [
          {
            'name': 'bellonime-arm64-v8a-release.apk',
            'browser_download_url':
                'https://github.com/JaBreaK/bellonime-android/releases/download/v1.4.0/bellonime-arm64-v8a-release.apk',
            'size': 21500000,
          },
          {
            'name': 'bellonime-armeabi-v7a-release.apk',
            'browser_download_url':
                'https://github.com/JaBreaK/bellonime-android/releases/download/v1.4.0/bellonime-armeabi-v7a-release.apk',
            'size': 19300000,
          },
          {
            'name': 'bellonime-universal-release.apk',
            'browser_download_url':
                'https://github.com/JaBreaK/bellonime-android/releases/download/v1.4.0/bellonime-universal-release.apk',
            'size': 59100000,
          },
        ],
      };

      final arm64 = parseGitHubReleaseUpdate(json, supportedAbis: const ['arm64-v8a', 'armeabi-v7a']);
      expect(arm64, isNotNull);
      expect(arm64!.version, '1.4.0');
      expect(arm64.abiLabel, 'arm64-v8a');
      expect(arm64.sizeBytes, 21500000);
      expect(arm64.downloadUrl, contains('arm64-v8a-release.apk'));

      final arm32 = parseGitHubReleaseUpdate(json, supportedAbis: const ['armeabi-v7a']);
      expect(arm32!.abiLabel, 'armeabi-v7a');
      expect(arm32.downloadUrl, contains('armeabi-v7a-release.apk'));

      final x86 = parseGitHubReleaseUpdate(json, supportedAbis: const ['x86_64']);
      expect(x86!.abiLabel, 'universal');
      expect(x86.downloadUrl, contains('universal-release.apk'));
    });

    test('falls back to parsing raw branch APK URLs from release body when assets are empty', () {
      final json = {
        'tag_name': 'v1.2.2',
        'name': 'BelloNime Android v1.2.2',
        'draft': false,
        'prerelease': false,
        'html_url': 'https://github.com/JaBreaK/bellonime-android/releases/tag/v1.2.2',
        'assets': <dynamic>[],
        'body': '''
Native Android Flutter release build `1.2.2+6` dari commit `e7e6b3d`.
Backend: `https://bellonime-api.vercel.app`

### Download APK (pilih salah satu)
- **Android modern 64-bit:**
  https://github.com/JaBreaK/bellonime-android/raw/releases/v1.2.2/bellonime-arm64-v8a-release.apk
- **Android lama 32-bit:**
  https://github.com/JaBreaK/bellonime-android/raw/releases/v1.2.2/bellonime-armeabi-v7a-release.apk
- **Universal:**
  https://github.com/JaBreaK/bellonime-android/raw/releases/v1.2.2/bellonime-universal-release.apk

### SHA-256
```text
d89091ffb95d542e7613afbcfb8c91e6a6b899bb8ea7b81277460254c47c37af  bellonime-arm64-v8a-release.apk
```
''',
      };

      final parsed = parseGitHubReleaseUpdate(json, supportedAbis: const ['arm64-v8a']);
      expect(parsed, isNotNull);
      expect(parsed!.version, '1.2.2');
      expect(parsed.abiLabel, 'arm64-v8a');
      expect(
        parsed.downloadUrl,
        'https://github.com/JaBreaK/bellonime-android/raw/releases/v1.2.2/bellonime-arm64-v8a-release.apk',
      );
      expect(parsed.notes, contains('1.2.2+6'));
      expect(parsed.notes, isNot(contains('d89091ffb95d542e7613')));
      expect(parsed.notes, isNot(contains('raw/releases/')));
    });

    test('ignores draft and prerelease GitHub releases', () {
      expect(
        parseGitHubReleaseUpdate(
          {'tag_name': 'v2.0.0-rc1', 'prerelease': true},
          supportedAbis: const ['arm64-v8a'],
        ),
        isNull,
      );
      expect(
        parseGitHubReleaseUpdate(
          {'tag_name': 'v2.0.0', 'draft': true},
          supportedAbis: const ['arm64-v8a'],
        ),
        isNull,
      );
    });
  });
}
