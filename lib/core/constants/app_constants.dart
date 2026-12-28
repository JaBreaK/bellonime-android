import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

enum MediaSource {
  samehadaku,
  otakudesu,
  sokuja,
  belloreaper;

  String get id => name;

  String get label => switch (this) {
        MediaSource.samehadaku => 'Samehadaku',
        MediaSource.otakudesu => 'Otakudesu',
        MediaSource.sokuja => 'Sokuja',
        MediaSource.belloreaper => 'Belloreaper',
      };

  String get subtitle => switch (this) {
        MediaSource.samehadaku => 'Anime Ongoing',
        MediaSource.otakudesu => 'Batch & Klasik',
        MediaSource.sokuja => 'Direct MP4 HD',
        MediaSource.belloreaper => 'Manga & Manhwa',
      };

  String get badge => switch (this) {
        MediaSource.samehadaku => 'Update Harian',
        MediaSource.otakudesu => 'Batch Lengkap',
        MediaSource.sokuja => 'Tanpa Iklan',
        MediaSource.belloreaper => 'HD Reader',
      };

  String get description => switch (this) {
        MediaSource.samehadaku => 'Episode terbaru & server HD',
        MediaSource.otakudesu => 'Arsip anime & batch lengkap',
        MediaSource.sokuja => 'Streaming MP4 langsung & 4 mirror HD',
        MediaSource.belloreaper => 'Manga & manhwa sub Indo',
      };

  bool get isManga => this == MediaSource.belloreaper;
  bool get isAnime => !isManga;

  Color get accentColor => switch (this) {
        MediaSource.samehadaku => AppColors.sourceOrange,
        MediaSource.otakudesu => AppColors.sourceBlue,
        MediaSource.sokuja => AppColors.sourceEmerald,
        MediaSource.belloreaper => AppColors.sourcePurple,
      };

  IconData get icon => switch (this) {
        MediaSource.samehadaku => Icons.explore_outlined,
        MediaSource.otakudesu => Icons.tv_rounded,
        MediaSource.sokuja => Icons.bolt_rounded,
        MediaSource.belloreaper => Icons.menu_book_rounded,
      };

  static MediaSource? fromId(String? value) {
    if (value == null) return null;
    for (final s in MediaSource.values) {
      if (s.name == value) return s;
    }
    return null;
  }
}

class SourceTabConfig {
  const SourceTabConfig({
    required this.id,
    required this.label,
    required this.dotColor,
    this.endpoint,
    this.typeFilter,
    this.formatFilter,
  });

  final String id;
  final String label;
  final Color dotColor;
  final String? endpoint;
  final String? typeFilter;
  final String? formatFilter;
}

class AppConstants {
  AppConstants._();

  static const String appVersion = '1.9.12';
  static const int appBuildNumber = 17;

  static const List<({String version, String tag, List<String> changes})>
      appChangelog = [
    (
      version: '1.9.12',
      tag: 'Terbaru',
      changes: [
        'Sumber baru Sokuja (Direct MP4 HD · Tanpa Iklan) tertanam langsung di aplikasi — streaming file MP4 asli per kualitas (480p/720p/1080p) dengan 4 mirror CDN auto-failover, pencarian JSON instan, 90 genre, dan 1-request Home Bundle (Populer Mingguan + Terbaru + Ongoing + Tamat).',
        'Chip sumber di halaman Pencarian kini bisa digeser horizontal agar 4 sumber (Samehadaku, Otakudesu, Sokuja, Belloreaper) tetap lega di semua ukuran layar.',
        'Tambahkan auto-failover deteksi error media langsung pada HTML5 video player Windows.',
      ],
    ),
    (
      version: '1.8.1',
      tag: 'v1.8.1',
      changes: [
        'Perbaiki notifikasi update & episode latar belakang: JobScheduler kini tidak ter-reset setiap kali aplikasi dibuka dan tetap aktif setelah HP di-restart (setPersisted + RECEIVE_BOOT_COMPLETED).',
        'Percepat interval cek pembaruan otomatis dari 12 jam menjadi 30 menit serta aktifkan cek otomatis saat aplikasi dibuka kembali dari latar belakang.',
      ],
    ),
    (
      version: '1.8.0',
      tag: 'v1.8.0',
      changes: [
        'Dukungan penuh Windows Desktop (x64): dark title bar, borderless fullscreen native (F11 / Esc), WebView2 shared profile, player HTML5 + HLS.js, dan mouse-drag scroll.',
        'Optimalisasi kecepatan Samehadaku besar-besaran: persistent warm HeadlessInAppWebView pool dengan fetch() paralel di Android & Windows, jalur native WinSSL/SChannel + gzip di Windows (~460–790ms), serta skip DoH+SNI saat kena HTTP 403 Cloudflare.',
        'Prioritaskan Home Bundle sebelum refresh genre dan tambahkan pre-warm Samehadaku otomatis dari Portal agar Beranda terbuka instan.',
        'Perbaiki artefak visual RadialGradient & RRect BoxShadow pada GPU Windows/ANGLE.',
      ],
    ),
    (
      version: '1.7.0',
      tag: 'v1.7.0',
      changes: [
        'Optimalisasi kecepatan menyeluruh: Beranda kini tampil instan 0ms dari cache disk (SWR) & diperbarui diam-diam di latar belakang tanpa kedipan skeleton.',
        'Hemat hingga 66% request jaringan di Beranda — Samehadaku & Otakudesu kini memuat Carousel + Daftar Utama sekaligus dalam 1 request tunggal, plus pil genre instan dengan cache disk 7 hari.',
        'Persistensi host DoH & sesi Cloudflare antar restart, timeout failover lebih sigap (4.5 detik), serta bypass DoH + SNI Fragmentation otomatis untuk pemuatan gambar poster.',
        'Parsing HTML berat dipindah ke background isolate (compute), hilangkan waterfall request saat buka episode, tambah cache URL server & pre-resolve episode berikutnya, serta batasi cek notifikasi bookmark agar tidak mengganggu navigasi.',
      ],
    ),
    (
      version: '1.6.1',
      tag: 'v1.6.1',
      changes: [
        'Perbaiki akses langsung Samehadaku pada ISP Indonesia & Cloudflare WAF dengan 3-lapis koneksi otomatis (Direct Chrome headers, DoH + TLS SNI Fragmentation, dan fallback Chromium Headless WebView + tangkap cookie cf_clearance).',
        'Hilangkan redirect 301 berlebih pada halaman pertama daftar anime Samehadaku.',
      ],
    ),
    (
      version: '1.6.0',
      tag: 'v1.6.0',
      changes: [
        'Backend tertanam langsung di dalam aplikasi — Samehadaku, Otakudesu, & Belloreaper kini berjalan mandiri tanpa server eksternal.',
        'Dilengkapi auto-fallback DNS-over-HTTPS (Cloudflare 1.1.1.1 / Google 8.8.8.8) untuk menembus blokir DNS operator secara otomatis.',
        'Daftar domain sumber diperbarui otomatis di latar belakang sehingga tetap lancar meski domain situs berubah.',
      ],
    ),
    (
      version: '1.5.1',
      tag: 'v1.5.1',
      changes: [
        'Floating Dock kini ramping (icon-only di tengah) dengan efek kaca blur (frosted glass) seperti versi web.',
        'Animasi fisika spring (dock bounce, sliding circular bubble elastis, icon spring pop, & touch magnetic nudge) yang ringan di GPU.',
      ],
    ),
    (
      version: '1.5.0',
      tag: 'v1.5.0',
      changes: [
        'Notifikasi HP & kotak masuk di kanan atas Beranda untuk episode/chapter terbaru bookmark dan pembaruan aplikasi (aktif di foreground maupun latar belakang).',
        'Progress tontonan & bacaan (bar + menit/halaman) kini tampil di setiap daftar episode anime dan daftar chapter komik.',
        'Perbaiki tipografi halaman Detail Anime/Komik, ratakan vertikal kotak pencarian episode/chapter, dan hapus sisa titik warna.',
      ],
    ),
    (
      version: '1.4.1',
      tag: 'v1.4.1',
      changes: [
        'Perbaiki video player agar tidak reload saat masuk maupun keluar fullscreen.',
        'Layar penuh edge-to-edge hingga area poni/kamera (tanpa bar hitam) & bebas flicker saat baca komik.',
        'Hapus indikator nomor halaman saat fullscreen & hapus tombol Webtoon/Halaman agar baca lebih fokus.',
        'Floating Dock tetap tampil stabil tanpa auto-hide saat scroll.',
        'Rapikan tipografi dialog pembaruan, tambah Catatan Perubahan (Changelog), dan hapus pengaturan Custom API.',
      ],
    ),
    (
      version: '1.4.0',
      tag: 'v1.4.0',
      changes: [
        'Pindahkan seluruh banner notifikasi, offline, undo & auto-next ke pojok kanan atas.',
        'Auto-hide Floating Dock saat scroll ke bawah & muncul kembali saat scroll naik.',
        'Long-press poster untuk bookmark cepat, Auto-Next episode 5 detik, Auto-Scroll Webtoon, dan prefetch episode/chapter.',
      ],
    ),
    (
      version: '1.3.0',
      tag: 'v1.3.0',
      changes: [
        'Fitur In-App Auto-Update dari GitHub Releases dengan deteksi arsitektur CPU (arm64-v8a / armeabi-v7a).',
      ],
    ),
    (
      version: '1.2.2',
      tag: 'v1.2.2',
      changes: [
        'Gabungkan tombol ganti sumber ke Floating Dock, samakan curve pil genre, dan default kualitas 1080p (Otakudesu otomatis 720p).',
        'Pemilihan server otomatis dengan auto-failover & simpan detik tontonan di riwayat.',
      ],
    ),
  ];

  static const String githubOwner = 'JaBreaK';
  static const String githubRepo = 'bellonime-android';
  static const String githubLatestReleaseApi =
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest';
  static const String githubReleasesPageUrl =
      'https://github.com/$githubOwner/$githubRepo/releases';
  static const String remoteSourcesConfigUrl =
      'https://raw.githubusercontent.com/$githubOwner/$githubRepo/main/config/sources.json';

  static const String defaultSamehadakuBaseUrl = 'https://v1.samehadaku.si';
  static const String defaultOtakudesuBaseUrl = 'https://otakudesu.show';
  static const String defaultSokujaBaseUrl = 'https://x6.sokuja.uk';

  static const String shngmBaseUrl = String.fromEnvironment(
    'BELLOREAPER_API_URL',
    defaultValue: 'https://api.shinigami.io/v1',
  );

  static const String shngmCdnFallback = 'https://cdn.shinigami.gg';

  /// CDN manga aktif; diperbarui dari config domain remote (`belloreaperCdn`)
  /// setelah lolos validasi HTTPS host publik, fallback ke [shngmCdnFallback].
  static String shngmCdn = shngmCdnFallback;

  static const String scraperUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static const String userAgent =
      'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36 BelloNime/1.0';

  static const int mangaPageSize = 24;
  static const int mangaMaxLimit = 100;
  static const int mangaSearchPageSize = 30;
  static const int chapterMaxLimit = 2000;
  static const int chapterMaxCursorPages = 10;
  static const int maxHistoryItems = 100;
  static const int maxRecentSearches = 6;
  static const int initialVisibleEntries = 60;
  static const int entriesLoadStep = 120;

  static const List<SourceTabConfig> samehadakuTabs = [
    SourceTabConfig(
      id: 'recent',
      label: 'Updates',
      endpoint: 'recent',
      dotColor: AppColors.sourceOrange,
    ),
    SourceTabConfig(
      id: 'completed',
      label: 'Completed',
      endpoint: 'completed',
      dotColor: AppColors.sourceEmerald,
    ),
    SourceTabConfig(
      id: 'popular',
      label: 'Popular',
      endpoint: 'popular',
      dotColor: AppColors.sourceBlue,
    ),
    SourceTabConfig(
      id: 'movies',
      label: 'Movies',
      endpoint: 'movies',
      dotColor: AppColors.sourcePurple,
    ),
  ];

  static const List<SourceTabConfig> otakudesuTabs = [
    SourceTabConfig(
      id: 'ongoing',
      label: 'On-Going',
      endpoint: 'ongoing',
      dotColor: AppColors.sourceBlue,
    ),
    SourceTabConfig(
      id: 'completed',
      label: 'Tamat',
      endpoint: 'completed',
      dotColor: AppColors.sourceEmerald,
    ),
  ];

  static const List<SourceTabConfig> sokujaTabs = [
    SourceTabConfig(
      id: 'latest',
      label: 'Terbaru',
      endpoint: 'latest',
      dotColor: AppColors.sourceEmerald,
    ),
    SourceTabConfig(
      id: 'ongoing',
      label: 'Ongoing',
      endpoint: 'ongoing',
      dotColor: AppColors.sourceBlue,
    ),
    SourceTabConfig(
      id: 'completed',
      label: 'Tamat',
      endpoint: 'completed',
      dotColor: AppColors.sourceOrange,
    ),
    SourceTabConfig(
      id: 'popular',
      label: 'Populer',
      endpoint: 'popular',
      dotColor: AppColors.sourcePurple,
    ),
  ];

  static const List<SourceTabConfig> belloreaperTabs = [
    SourceTabConfig(
      id: 'project',
      label: 'Project',
      typeFilter: 'project',
      dotColor: AppColors.sourcePurple,
    ),
    SourceTabConfig(
      id: 'mirror',
      label: 'Mirror',
      typeFilter: 'mirror',
      dotColor: AppColors.sourceBlue,
    ),
    SourceTabConfig(
      id: 'manhua',
      label: 'Manhua',
      formatFilter: 'manhua',
      dotColor: AppColors.sourceEmerald,
    ),
    SourceTabConfig(
      id: 'manga',
      label: 'Manga',
      formatFilter: 'manga',
      dotColor: AppColors.amber,
    ),
  ];

  static List<SourceTabConfig> tabsFor(MediaSource source) => switch (source) {
        MediaSource.samehadaku => samehadakuTabs,
        MediaSource.otakudesu => otakudesuTabs,
        MediaSource.sokuja => sokujaTabs,
        MediaSource.belloreaper => belloreaperTabs,
      };
}

/// Atribusi wajib ikon Solar (CC BY 4.0), tampil di Setelan.
class SolarAttribution {
  SolarAttribution._();
  static const String text = 'Icons: based on Solar by 480 Design '
      '(https://www.figma.com/community/file/1166831539721848736), '
      'licensed under CC BY 4.0 '
      '(https://creativecommons.org/licenses/by/4.0/); '
      'modified by icons-d2 (rescaled line styles, round joins, '
      'a derived dual-colour style).';
}
