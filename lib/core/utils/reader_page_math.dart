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
