import '../../core/constants/app_constants.dart';
import '../../core/network/url_guard.dart';
import '../../core/utils/formatters.dart';

class MangaTaxonomyItem {
  const MangaTaxonomyItem({required this.name, required this.slug, this.id});

  final String name;
  final String slug;
  final String? id;

  factory MangaTaxonomyItem.fromJson(Map<String, dynamic> json) {
    return MangaTaxonomyItem(
      id: (json['taxonomy_id'] ?? json['id'])?.toString(),
      name: (json['name'] ?? '').toString().trim(),
      slug: (json['slug'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        if (id != null && id!.isNotEmpty) 'id': id,
        'name': name,
        'slug': slug,
      };
}

class MangaItem {
  const MangaItem({
    required this.mangaId,
    required this.title,
    required this.coverUrl,
    this.latestChapterNumber,
    this.latestChapterId,
    this.userRate,
    this.format = 'Manga',
    this.hasExplicitFormat = false,
    this.releaseYear,
    this.status,
  });

  final String mangaId;
  final String title;
  final String coverUrl;
  final String? latestChapterNumber;
  final String? latestChapterId;
  final double? userRate;
  final String format;
  final bool hasExplicitFormat;
  final String? releaseYear;
  final int? status;

  String? get formattedRate {
    if (userRate == null || userRate! <= 0) return null;
    return userRate == userRate!.truncateToDouble()
        ? userRate!.toInt().toString()
        : userRate!.toStringAsFixed(1);
  }

  factory MangaItem.fromJson(Map<String, dynamic> json) {
    final portrait = (json['cover_portrait_url'] ?? '').toString().trim();
    final fallback = (json['cover_image_url'] ?? '').toString().trim();
    final cover = portrait.isNotEmpty ? portrait : fallback;

    var format = 'Manga';
    var hasExplicitFormat = false;
    final tax = json['taxonomy'];
    if (tax is Map && tax['Format'] is List && (tax['Format'] as List).isNotEmpty) {
      final first = (tax['Format'] as List).first;
      if (first is Map && (first['name'] ?? '').toString().trim().isNotEmpty) {
        format = first['name'].toString().trim();
        hasExplicitFormat = true;
      }
    }

    final rawCh = json['latest_chapter_number'];
    final chStr = rawCh != null && rawCh.toString().trim().isNotEmpty
        ? formatChapterNumber(rawCh)
        : null;

    final rateRaw = json['user_rate'];
    final rate = rateRaw is num ? rateRaw.toDouble() : double.tryParse('$rateRaw');

    final yearRaw = json['release_year'];
    final yearStr = yearRaw != null && yearRaw.toString().trim().isNotEmpty && '$yearRaw' != '0'
        ? yearRaw.toString().trim()
        : null;

    return MangaItem(
      mangaId: (json['manga_id'] ?? '').toString().trim(),
      title: (json['title'] ?? 'Untitled').toString().trim(),
      coverUrl: cover,
      latestChapterNumber: chStr,
      latestChapterId: json['latest_chapter_id']?.toString().trim(),
      userRate: rate,
      format: format,
      hasExplicitFormat: hasExplicitFormat,
      releaseYear: yearStr,
      status: json['status'] is num ? (json['status'] as num).toInt() : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'manga_id': mangaId,
        'title': title,
        'cover_portrait_url': coverUrl,
        if (latestChapterNumber != null)
          'latest_chapter_number': latestChapterNumber,
        if (latestChapterId != null) 'latest_chapter_id': latestChapterId,
        if (userRate != null) 'user_rate': userRate,
        if (releaseYear != null) 'release_year': releaseYear,
        if (status != null) 'status': status,
        if (hasExplicitFormat)
          'taxonomy': {
            'Format': [
              {'name': format, 'slug': format.toLowerCase()},
            ],
          },
      };
}

class MangaDetail {
  const MangaDetail({
    required this.mangaId,
    required this.title,
    required this.coverUrl,
    this.alternativeTitle,
    this.description = '',
    this.status,
    this.userRate,
    this.releaseYear,
    this.totalChapters = 0,
    this.authors = const [],
    this.artists = const [],
    this.genres = const [],
    this.formats = const [],
  });

  final String mangaId;
  final String title;
  final String coverUrl;
  final String? alternativeTitle;
  final String description;
  final int? status;
  final double? userRate;
  final String? releaseYear;
  final int totalChapters;
  final List<MangaTaxonomyItem> authors;
  final List<MangaTaxonomyItem> artists;
  final List<MangaTaxonomyItem> genres;
  final List<MangaTaxonomyItem> formats;

  String get statusLabel => switch (status) {
        1 => 'Ongoing',
        2 => 'Completed',
        _ => 'Unknown',
      };

  String get formatLabel =>
      formats.isEmpty ? 'Manga' : formats.map((e) => e.name).join(', ');

  String get authorsLabel =>
      authors.isEmpty ? '-' : authors.map((e) => e.name).join(', ');

  String get artistsLabel =>
      artists.isEmpty ? '-' : artists.map((e) => e.name).join(', ');

  static List<MangaTaxonomyItem> _readTax(dynamic tax, String key) {
    if (tax is! Map || tax[key] is! List) return const [];
    return (tax[key] as List)
        .whereType<Map<String, dynamic>>()
        .map(MangaTaxonomyItem.fromJson)
        .where((item) => item.name.isNotEmpty)
        .toList();
  }

  factory MangaDetail.fromJson(Map<String, dynamic> json) {
    final portrait = (json['cover_portrait_url'] ?? '').toString().trim();
    final fallback = (json['cover_image_url'] ?? '').toString().trim();
    final tax = json['taxonomy'];
    final rateRaw = json['user_rate'];
    final yearRaw = json['release_year'];

    return MangaDetail(
      mangaId: (json['manga_id'] ?? '').toString().trim(),
      title: (json['title'] ?? 'Untitled').toString().trim(),
      alternativeTitle: json['alternative_title']?.toString().trim(),
      description: stripSynopsisPrefix((json['description'] ?? '').toString()),
      coverUrl: portrait.isNotEmpty ? portrait : fallback,
      status: json['status'] is num ? (json['status'] as num).toInt() : null,
      userRate: rateRaw is num ? rateRaw.toDouble() : double.tryParse('$rateRaw'),
      releaseYear: yearRaw != null && '$yearRaw' != '0' && '$yearRaw'.trim().isNotEmpty
          ? yearRaw.toString().trim()
          : null,
      totalChapters: json['total_chapters'] is num ? (json['total_chapters'] as num).toInt() : 0,
      authors: _readTax(tax, 'Author'),
      artists: _readTax(tax, 'Artist'),
      genres: _readTax(tax, 'Genre'),
      formats: _readTax(tax, 'Format'),
    );
  }
}

class ChapterItem {
  const ChapterItem({
    required this.chapterId,
    required this.chapterNumber,
    required this.numericOrder,
    this.chapterTitle = '',
    this.releaseDate,
  });

  final String chapterId;
  final String chapterNumber;
  final double numericOrder;
  final String chapterTitle;
  final String? releaseDate;

  bool get hasUniqueTitle {
    final t = chapterTitle.trim();
    if (t.isEmpty) return false;
    final low = t.toLowerCase();
    final numLow = chapterNumber.toLowerCase();
    return low != 'chapter $numLow' && low != 'ch $numLow' && low != 'ch. $numLow';
  }

  factory ChapterItem.fromJson(Map<String, dynamic> json) {
    final rawNum = json['chapter_number'];
    final numStr = formatChapterNumber(rawNum);
    final numVal = rawNum is num ? rawNum.toDouble() : (double.tryParse(numStr) ?? 0);
    return ChapterItem(
      chapterId: (json['chapter_id'] ?? '').toString().trim(),
      chapterNumber: numStr,
      numericOrder: numVal,
      chapterTitle: (json['chapter_title'] ?? '').toString().trim(),
      releaseDate: json['release_date']?.toString().trim(),
    );
  }
}

class ChapterDetail {
  const ChapterDetail({
    required this.chapterId,
    required this.mangaId,
    required this.chapterNumber,
    required this.imageUrls,
    this.chapterTitle = '',
    this.prevChapterId,
    this.prevChapterNumber,
    this.nextChapterId,
    this.nextChapterNumber,
  });

  final String chapterId;
  final String mangaId;
  final String chapterNumber;
  final String chapterTitle;
  final List<String> imageUrls;
  final String? prevChapterId;
  final String? prevChapterNumber;
  final String? nextChapterId;
  final String? nextChapterNumber;

  String get displayLabel =>
      chapterTitle.trim().isNotEmpty ? chapterTitle.trim() : 'Chapter $chapterNumber';

  /// Subjudul HUD reader yang selalu menyertakan nomor chapter (`Ch. 1 · Judul`).
  String get hudSubtitle {
    final title = chapterTitle.trim();
    final num = chapterNumber.trim();
    if (num.isEmpty) return title.isNotEmpty ? title : 'Chapter';
    if (title.isEmpty) return 'Chapter $num';
    final low = title.toLowerCase();
    final numLow = num.toLowerCase();
    if (low == 'chapter $numLow' || low == 'ch $numLow' || low == 'ch. $numLow') {
      return 'Chapter $num';
    }
    return 'Ch. $num · $title';
  }

  factory ChapterDetail.fromJson(Map<String, dynamic> json) {
    final baseLow = (json['base_url_low'] ?? '').toString().trim();
    final base = (json['base_url'] ?? '').toString().trim();
    final rawBase = baseLow.isNotEmpty
        ? baseLow
        : (base.isNotEmpty ? base : AppConstants.shngmCdn);
    // Base URL dari API hanya dipakai bila HTTPS host publik; selain itu
    // jatuh ke CDN config agar gambar tidak diarahkan ke host privat/http.
    final parsedBase = Uri.tryParse(rawBase);
    final safeBase =
        (parsedBase != null && UrlGuard.isSafeRemoteConfigUrl(parsedBase))
            ? rawBase
            : AppConstants.shngmCdn;
    final cleanBase = safeBase.replaceFirst(RegExp(r'/+$'), '');

    final chObj = json['chapter'];
    final urls = <String>[];
    if (chObj is Map && chObj['data'] is List) {
      var path = (chObj['path'] ?? '').toString().trim();
      if (!path.startsWith('/')) path = '/$path';
      if (!path.endsWith('/')) path = '$path/';
      for (final file in chObj['data'] as List) {
        final name = file.toString().trim();
        if (name.isNotEmpty) {
          urls.add('$cleanBase$path$name');
        }
      }
    }

    final prevId = (json['prev_chapter_id'] ?? json['previous_chapter_id'])?.toString().trim();
    final nextId = json['next_chapter_id']?.toString().trim();

    return ChapterDetail(
      chapterId: (json['chapter_id'] ?? '').toString().trim(),
      mangaId: (json['manga_id'] ?? '').toString().trim(),
      chapterNumber: formatChapterNumber(json['chapter_number']),
      chapterTitle: (json['chapter_title'] ?? '').toString().trim(),
      imageUrls: urls,
      prevChapterId: prevId != null && prevId.isNotEmpty ? prevId : null,
      prevChapterNumber: json['prev_chapter_number'] != null
          ? formatChapterNumber(json['prev_chapter_number'])
          : null,
      nextChapterId: nextId != null && nextId.isNotEmpty ? nextId : null,
      nextChapterNumber: json['next_chapter_number'] != null
          ? formatChapterNumber(json['next_chapter_number'])
          : null,
    );
  }
}

class MangaListMeta {
  const MangaListMeta({required this.limit, required this.offset, required this.hasNext});

  final int limit;
  final int offset;
  final bool hasNext;

  factory MangaListMeta.fromJson(Map<String, dynamic> json) {
    return MangaListMeta(
      limit: json['limit'] is num ? (json['limit'] as num).toInt() : 12,
      offset: json['offset'] is num ? (json['offset'] as num).toInt() : 0,
      hasNext: json['has_next'] == true,
    );
  }
}

class ChapterCursorMeta {
  const ChapterCursorMeta({required this.limit, required this.hasNext, this.nextCursor});

  final int limit;
  final bool hasNext;
  final String? nextCursor;

  factory ChapterCursorMeta.fromJson(Map<String, dynamic> json) {
    final c = json['next_cursor']?.toString().trim();
    return ChapterCursorMeta(
      limit: json['limit'] is num ? (json['limit'] as num).toInt() : 12,
      hasNext: json['has_next'] == true,
      nextCursor: c != null && c.isNotEmpty ? c : null,
    );
  }
}
