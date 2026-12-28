/// Matematika halaman reader komik: satu-satunya sumber rumus tinggi
/// halaman, offset lompat, dan penentuan halaman aktif.
///
/// Sebelumnya estimasi progress, placeholder gambar, dan jump memakai
/// rumus serta clamp yang berbeda untuk halaman yang sama, sehingga
/// kesalahan perkiraan menumpuk sepanjang chapter dan slider tidak
/// sinkron dengan gambar yang sedang dibaca. Semua jalur sekarang
/// memakai fungsi di sini.
library;

/// Rasio lebar/tinggi asumsi untuk halaman yang rasio aslinya belum
/// diketahui. Begitu gambar termuat, rasio asli menggantikannya.
const double defaultReaderAspectRatio = 0.68;

/// Tinggi tampil satu halaman pada [displayWidth].
///
/// Tanpa clamp: halaman webtoon yang sangat tinggi memang setinggi itu,
/// dan memotongnya di satu tempat tapi tidak di tempat lain adalah
/// sumber desinkronisasi progress. Rasio tidak valid (null, nol,
/// negatif, tak hingga) jatuh ke [defaultReaderAspectRatio].
double readerPageHeight({required double displayWidth, double? aspectRatio}) {
  if (displayWidth <= 0) return 0;
  final ratio = (aspectRatio != null && aspectRatio.isFinite && aspectRatio > 0)
      ? aspectRatio
      : defaultReaderAspectRatio;
  return displayWidth / ratio;
}

/// Offset scroll awal halaman [index] dari akumulasi tinggi halaman
/// sebelumnya. Dipakai jump-to-page dan resume.
double readerOffsetForPage(List<double> pageHeights, int index) {
  var offset = 0.0;
  final limit = index.clamp(0, pageHeights.length);
  for (var i = 0; i < limit; i++) {
    offset += pageHeights[i];
  }
  return offset;
}

/// Halaman yang memuat posisi [targetY] menurut akumulasi tinggi.
/// Fallback saat item yang terlihat tidak bisa diukur langsung.
int readerPageAtOffset(List<double> pageHeights, double targetY) {
  if (pageHeights.isEmpty) return 0;
  var acc = 0.0;
  for (var i = 0; i < pageHeights.length; i++) {
    if (targetY < acc + pageHeights[i]) return i;
    acc += pageHeights[i];
  }
  return pageHeights.length - 1;
}

/// Rentang vertikal satu halaman yang benar-benar ter-layout di layar,
/// dalam koordinat global: [top] adalah tepi atasnya, [height] tinggi
/// aslinya.
typedef ReaderPageSpan = ({int index, double top, double height});

/// Halaman aktif dari posisi item asli: halaman yang rentangnya memuat
/// garis probe [probeY]. Probe di celah antar halaman atau di footer
/// akhir chapter memilih halaman terakhir yang tepinya sudah dilewati;
/// probe di atas halaman pertama memilih halaman pertama.
/// Mengembalikan null bila tidak ada span yang bisa diukur.
int? readerPageAtProbe(List<ReaderPageSpan> spans, double probeY) {
  if (spans.isEmpty) return null;
  final sorted = List<ReaderPageSpan>.from(spans)
    ..sort((a, b) => a.top.compareTo(b.top));
  var candidate = sorted.first.index;
  for (final span in sorted) {
    if (probeY < span.top) break;
    candidate = span.index;
    if (probeY < span.top + span.height) return span.index;
  }
  return candidate;
}

/// Indeks halaman 0..[target] yang rasio aslinya belum diketahui.
///
/// Resume mengambil dimensi asli halaman-halaman ini dulu sebelum
/// melompat, supaya offset halaman tujuan dihitung dari tinggi
/// sebenarnya, bukan tebakan. Halaman tujuan ikut diambil supaya
/// tingginya terkunci begitu tampil.
List<int> readerMissingRatioIndices(Set<int> known, int target) => [
      for (var i = 0; i <= target; i++)
        if (!known.contains(i)) i,
    ];

/// Garis baca probe: 28% tinggi viewport dari tepi atas layar.
///
/// Satu definisi simetris untuk simpan dan resume: anchor menyimpan
/// fraksi posisi garis ini di dalam halaman, resume meletakkan fraksi
/// yang sama kembali di garis ini. Sebelumnya simpan memakai probe
/// 28% tetapi resume mensejajarkan tepi atas halaman ke tepi atas
/// layar, sehingga halaman pendek (<28% viewport) ter-ratchet naik
/// tiap keluar-masuk dan halaman tinggi terasa mundur ke tepi atas.
const double readerProbeFraction = 0.28;

/// Histeresis anchor: perubahan titik baca di bawah 2% tinggi
/// viewport tidak ditulis, supaya keluar-masuk tanpa scroll
/// menghasilkan posisi yang persis sama.
const double readerAnchorHysteresisFraction = 0.02;

/// Anchor tempat terakhir membaca: halaman 0-based + fraksi posisi
/// garis probe di dalam halaman itu.
///
/// Ini satu-satunya sumber kebenaran progress komik. Field lama
/// p/t/u di JSON EntryProgress adalah proyeksi 1-based dari anchor
/// ini supaya versi lama (downgrade) tetap membaca halaman yang sama.
/// [seq] monoton per chapter: tulisan dengan seq lebih lama ditolak.
/// Anchor hasil migrasi data lama (hanya nomor halaman) ber-frac 0
/// dan seq 0; ia tidak boleh ditimpa sebelum pendaratan terverifikasi
/// atau pengguna benar-benar scroll.
class ReaderAnchor {
  const ReaderAnchor({
    required this.page,
    required this.frac,
    required this.total,
    required this.seq,
    required this.updatedAt,
  });

  /// Migrasi dari progress lama yang hanya menyimpan nomor halaman.
  const ReaderAnchor.legacy({
    required this.page,
    required this.total,
    this.seq = 0,
    this.updatedAt = 0,
  }) : frac = 0;

  /// Halaman 0-based yang memuat garis probe.
  final int page;

  /// Posisi garis probe relatif tepi atas halaman, 0..1.
  final double frac;

  /// Jumlah halaman chapter saat anchor ditulis.
  final int total;

  /// Urutan tulisan monoton; tulisan seq lebih lama ditolak.
  final int seq;

  final int updatedAt;

  bool get isLegacy => seq == 0;

  ReaderAnchor copyWith({
    int? page,
    double? frac,
    int? total,
    int? seq,
    int? updatedAt,
  }) {
    return ReaderAnchor(
      page: page ?? this.page,
      frac: frac ?? this.frac,
      total: total ?? this.total,
      seq: seq ?? this.seq,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'v': 2,
        'page': page,
        'frac': frac,
        'total': total,
        'seq': seq,
        'updatedAt': updatedAt,
      };

  /// Null bila format tidak dikenal/rusak; pemanggil jatuh ke
  /// proyeksi lama p/t/u (migrasi legacy), bukan mengarang anchor.
  static ReaderAnchor? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    if (raw['v'] != 2) return null;
    final page = raw['page'];
    final frac = raw['frac'];
    final total = raw['total'];
    final seq = raw['seq'];
    final updatedAt = raw['updatedAt'];
    if (page is! num || frac is! num || total is! num) return null;
    if (!frac.isFinite || frac < 0 || frac > 1) return null;
    if (page < 0 || total <= 0) return null;
    return ReaderAnchor(
      page: page.toInt(),
      frac: frac.toDouble(),
      total: total.toInt(),
      seq: seq is num && seq >= 0 ? seq.toInt() : 0,
      updatedAt: updatedAt is num && updatedAt >= 0 ? updatedAt.toInt() : 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ReaderAnchor &&
      other.page == page &&
      other.frac == frac &&
      other.total == total &&
      other.seq == seq &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(page, frac, total, seq, updatedAt);

  @override
  String toString() =>
      'ReaderAnchor(page: $page, frac: $frac, total: $total, seq: $seq)';
}

/// Tinggi semua halaman + prefix sum untuk satu lebar tampil.
///
/// Dihitung sekali tiap lebar atau rasio berubah; builder extent dan
/// hitungan offset sesudahnya murni O(1) per halaman. [width] harus
/// sama persis dengan lebar item (termasuk batas 860 desktop), kalau
/// tidak offset meleset tepat di platform berlayar lebar.
class ReaderPageLayout {
  ReaderPageLayout({required this.width, required List<double> heights})
      : heights = List<double>.unmodifiable(heights),
        _prefix = _prefixSums(heights);

  factory ReaderPageLayout.fromRatios({
    required double width,
    required int total,
    required Map<int, double> ratios,
  }) {
    return ReaderPageLayout(
      width: width,
      heights: [
        for (var i = 0; i < total; i++)
          readerPageHeight(displayWidth: width, aspectRatio: ratios[i]),
      ],
    );
  }

  final double width;
  final List<double> heights;
  final List<double> _prefix;

  static List<double> _prefixSums(List<double> heights) {
    final prefix = List<double>.filled(heights.length + 1, 0);
    for (var i = 0; i < heights.length; i++) {
      prefix[i + 1] = prefix[i] + heights[i];
    }
    return prefix;
  }

  int get total => heights.length;
  double get totalHeight => _prefix.isEmpty ? 0 : _prefix.last;

  double heightAt(int index) =>
      (index >= 0 && index < heights.length) ? heights[index] : 0;

  /// Offset tepi atas halaman [index] dari awal konten. O(1).
  double offsetOf(int index) => _prefix[index.clamp(0, heights.length)];

  /// Halaman yang memuat posisi konten [y]. Binary search atas
  /// prefix sum; y di footer melewati akhir jatuh ke halaman terakhir.
  int pageAtOffset(double y) {
    if (heights.isEmpty) return 0;
    if (y <= 0) return 0;
    var lo = 0;
    var hi = heights.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      if (_prefix[mid] <= y) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// Posisi konten (dari awal chapter) titik baca [anchor].
  double probeContentY(ReaderAnchor anchor) {
    final page = anchor.page.clamp(0, (total - 1).clamp(0, 1 << 30));
    return offsetOf(page) + anchor.frac.clamp(0.0, 1.0) * heightAt(page);
  }

  /// Anchor dari posisi scroll saat ini: halaman yang memuat garis
  /// probe dan fraksi garis itu di dalam halamannya.
  ReaderAnchor anchorAtProbe({
    required double scrollOffset,
    required double viewportHeight,
    required int seq,
    required int updatedAt,
  }) {
    final probeY = scrollOffset + readerProbeFraction * viewportHeight;
    if (total == 0) {
      return ReaderAnchor(
        page: 0,
        frac: 0,
        total: 0,
        seq: seq,
        updatedAt: updatedAt,
      );
    }
    if (probeY >= totalHeight) {
      return ReaderAnchor(
        page: total - 1,
        frac: 1,
        total: total,
        seq: seq,
        updatedAt: updatedAt,
      );
    }
    final page = pageAtOffset(probeY);
    final height = heightAt(page);
    final frac =
        height > 0 ? ((probeY - offsetOf(page)) / height).clamp(0.0, 1.0) : 0.0;
    return ReaderAnchor(
      page: page,
      frac: frac,
      total: total,
      seq: seq,
      updatedAt: updatedAt,
    );
  }

  /// Offset scroll resume untuk [anchor]: fraksi tersimpan kembali
  /// tepat di garis probe. Simetris dengan [anchorAtProbe].
  double offsetForAnchor(
    ReaderAnchor anchor, {
    required double viewportHeight,
  }) {
    final offset = probeContentY(anchor) - readerProbeFraction * viewportHeight;
    return offset < 0 ? 0 : offset;
  }
}

/// Hasil pemeriksaan pendaratan resume dari span halaman tujuan yang
/// benar-benar ter-layout.
typedef ReaderLandingCheck = ({bool verified, double correction});

/// Periksa apakah fraksi anchor sudah berada di garis probe.
///
/// [measuredTop]/[measuredHeight] span halaman tujuan dalam koordinat
/// global, [probeY] garis probe global, [targetFrac] fraksi anchor.
/// Terverifikasi bila selisih posisi <= 2px atau selisih fraksi
/// < 0.01. [ReaderLandingCheck.correction] adalah delta scroll yang
/// harus ditambahkan untuk menutup selisih.
ReaderLandingCheck readerLandingCheck({
  required double measuredTop,
  required double measuredHeight,
  required double probeY,
  required double targetFrac,
}) {
  final expectedTop = probeY - targetFrac.clamp(0.0, 1.0) * measuredHeight;
  final correction = measuredTop - expectedTop;
  final fracDiff = measuredHeight > 0
      ? (correction / measuredHeight).abs()
      : double.infinity;
  return (
    verified: correction.abs() <= 2 || fracDiff < 0.01,
    correction: correction,
  );
}

/// Tunggu [work] paling lama [budget]. True bila selesai dalam
/// anggaran; false bila anggaran habis (work tetap berjalan di
/// belakang untuk koreksi sesudah mendarat estimasi).
Future<bool> readerWaitWithinBudget(Future<void> work, Duration budget) {
  return Future.any([
    work.then((_) => true),
    Future<void>.delayed(budget).then((_) => false),
  ]);
}

/// True bila titik baca [next] bergeser melewati histeresis dari
/// [previous], sehingga layak ditulis. Tanpa anchor sebelumnya
/// selalu layak.
bool readerAnchorBeyondHysteresis({
  required ReaderAnchor? previous,
  required ReaderAnchor next,
  required ReaderPageLayout layout,
  required double viewportHeight,
}) {
  if (previous == null) return true;
  final delta =
      (layout.probeContentY(next) - layout.probeContentY(previous)).abs();
  return delta > readerAnchorHysteresisFraction * viewportHeight;
}
