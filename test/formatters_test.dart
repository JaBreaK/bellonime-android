import 'package:bellonime/core/utils/formatters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatScore', () {
    test('strips star glyphs and trims whitespace', () {
      expect(formatScore('★ 8.45'), '8.45');
      expect(formatScore('⭐7.9'), '7.9');
      expect(formatScore({'value': '☆ 9.1'}), '9.1');
    });

    test('returns null for empty, zero, or invalid scores', () {
      expect(formatScore(null), isNull);
      expect(formatScore(''), isNull);
      expect(formatScore('0'), isNull);
      expect(formatScore('0.00'), isNull);
      expect(formatScore('?'), isNull);
      expect(formatScore('N/A'), isNull);
    });
  });

  group('formatDetailRating', () {
    test('formats numeric ratings to 1 decimal place', () {
      final r = formatDetailRating('★ 7.64');
      expect(r, isNotNull);
      expect(r!.value, '7.6');
      expect(r.isPercent, isFalse);
    });

    test('normalizes 100-scale percentage ratings', () {
      final r = formatDetailRating('86%');
      expect(r, isNotNull);
      expect(r!.value, '86%');
      expect(r.isPercent, isTrue);
    });

    test('returns null for zero/invalid values', () {
      expect(formatDetailRating('0'), isNull);
      expect(formatDetailRating('N/A'), isNull);
    });
  });

  group('sanitizePosterUrl & stripSynopsisPrefix', () {
    test('removes i0.wp.com WordPress proxy prefix', () {
      expect(
        sanitizePosterUrl('https://i0.wp.com/example.com/poster.jpg'),
        'https://example.com/poster.jpg',
      );
      expect(sanitizePosterUrl(null), '');
    });

    test('strips duplicate Sinopsis: prefix case-insensitively', () {
      expect(stripSynopsisPrefix('Sinopsis: Kisah petualangan.'), 'Kisah petualangan.');
      expect(stripSynopsisPrefix('  sinopsis :   Halo dunia'), 'Halo dunia');
    });
  });

  group('server & episode formatters', () {
    test('normalizes unknown quality labels to Auto', () {
      expect(normalizeQualityLabel('unknown'), 'Auto');
      expect(normalizeQualityLabel('NONE'), 'Auto');
      expect(normalizeQualityLabel('-'), 'Auto');
      expect(normalizeQualityLabel(''), 'Auto');
      expect(normalizeQualityLabel('720p'), '720p');
    });

    test('removes duplicate quality suffix from server title', () {
      expect(cleanServerTitle('Blogspot 720p', '720p'), 'Blogspot');
      expect(cleanServerTitle('Mega (480p)', '480p'), 'Mega');
      expect(cleanServerTitle('Pdrain', 'Auto'), 'Pdrain');
      expect(cleanServerTitle('', '720p'), 'Default');
    });

    test('extracts episode and chapter numbers accurately', () {
      expect(parseEpisodeNumber('One Piece Episode 1122 Sub Indo'), 1122);
      expect(parseEpisodeNumber('Ch. 12.5'), 12.5);
      expect(parseEpisodeNumber(42), 42.0);
      expect(parseEpisodeNumber('Special'), isNull);
    });

    test('cleans episode badge and formats chapter numbers', () {
      expect(cleanEpisodeBadge('EP 12'), '12');
      expect(cleanEpisodeBadge('ep. 08'), '08');
      expect(cleanEpisodeBadge('Eps 1180'), '1180');
      expect(formatChapterNumber(156.0), '156');
      expect(formatChapterNumber(12.5), '12.5');
    });

    test('compacts long episode titles and download format labels', () {
      expect(
        compactEpisodeTitle('Kusuriya no Hitorigoto Season 3 Episode 10'),
        'Episode 10',
      );
      expect(compactEpisodeTitle('Attack on Titan OVA 2'), 'OVA 2');
      expect(compactEpisodeTitle('Special Recap'), 'Special Recap');
      expect(compactDownloadFormatLabel('x265 [Mode Irit Kuota]'), 'x265');
      expect(compactDownloadFormatLabel('MKV (Softsub)'), 'MKV');
      expect(compactDownloadFormatLabel('MP4'), 'MP4');
    });
  });

  group('Indonesian date & relative time formatters', () {
    test('formats ISO date to Indonesian short format', () {
      expect(formatShortDateId('2026-12-05T10:00:00Z'), '5 Des 2026');
      expect(formatShortDateId('2026-08-17'), '17 Agu 2026');
      expect(formatShortDateId('invalid'), isNull);
    });

    test('formats relative time cleanly', () {
      final now = DateTime(2026, 12, 7, 12, 0, 0);
      expect(
        formatRelativeTimeId(
          now.subtract(const Duration(seconds: 20)).millisecondsSinceEpoch,
          now: now,
        ),
        'Baru saja',
      );
      expect(
        formatRelativeTimeId(
          now.subtract(const Duration(minutes: 15)).millisecondsSinceEpoch,
          now: now,
        ),
        '15 mnt lalu',
      );
      expect(
        formatRelativeTimeId(
          now.subtract(const Duration(hours: 3)).millisecondsSinceEpoch,
          now: now,
        ),
        '3 jam lalu',
      );
      expect(
        formatRelativeTimeId(
          now.subtract(const Duration(days: 5)).millisecondsSinceEpoch,
          now: now,
        ),
        '5 hari lalu',
      );
    });
  });

  group('sortGenresByPriority', () {
    test('places popular genres first and deferred adult genres last', () {
      final sorted = sortGenresByPriority(
        ['ecchi', 'zebra-tag', 'fantasy', 'action', 'smut', 'isekai'],
        (s) => s,
      );
      expect(sorted, ['action', 'fantasy', 'isekai', 'zebra-tag', 'ecchi', 'smut']);
    });
  });

  group('formatEntryRangeLabel & formatBytes', () {
    test('formats episode and chapter number ranges cleanly', () {
      expect(formatEntryRangeLabel([10, 1, 5], prefix: 'Ep'), 'Ep 1–10');
      expect(formatEntryRangeLabel([12.5, 12.5], prefix: 'Ch.'), 'Ch. 12.5');
      expect(formatEntryRangeLabel([null, null], prefix: 'Ep'), isNull);
    });

    test('formats cache byte counts into readable units', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(512), '512 B');
      expect(formatBytes(2048), '2.0 KB');
      expect(formatBytes(15 * 1024 * 1024), '15.0 MB');
      expect(formatBytes(2 * 1024 * 1024 * 1024), '2.00 GB');
    });

    test('formats video duration seconds into mm:ss and h:mm:ss', () {
      expect(formatDurationTimestamp(0), '0:00');
      expect(formatDurationTimestamp(65), '1:05');
      expect(formatDurationTimestamp(754), '12:34');
      expect(formatDurationTimestamp(3665), '1:01:05');
    });
  });
}
