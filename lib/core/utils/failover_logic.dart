// Logika murni failover server, dipisah dari widget supaya bisa ditest.
//
// Latar: state machine failover sebelumnya implisit (banyak boolean) dan
// callback kegagalan player tidak membawa identitas percobaan, jadi event
// basi dari player/episode lama bisa diterapkan ke state yang sudah
// berubah. Kelas dan fungsi di sini memberi identitas attempt, aturan
// watchdog berbasis bukti playable, dan aturan penawaran pindah server
// di tengah nonton yang membedakan batal dari menolak.

/// Identitas percobaan memutar satu kandidat server. Setiap percobaan
/// baru (resolve antrean, ganti kualitas manual, pindah episode, URL
/// aktif baru) memulai attempt baru; event yang membawa attempt lama
/// wajib diabaikan pemanggil.
class FailoverAttemptTracker {
  int _current = 0;

  int get current => _current;

  /// Mulai attempt baru dan kembalikan identitasnya.
  int beginAttempt() => ++_current;

  bool isCurrent(int attemptId) => attemptId == _current;
}

/// Jenis kegagalan player. Hanya error jaringan dan HTTP 5xx yang boleh
/// menandai host down untuk sisa sesi: halaman mati (soft-404), timeout
/// tanpa bukti playable, dan error media adalah kegagalan file/server
/// itu, bukan bukti host-nya mati untuk kualitas lain.
enum FailoverFailureKind {
  network,
  http5xx,
  timeoutNoPlayable,
  deadPage,
  mediaError,
  unsafeUrl,
}

bool marksHostDown(FailoverFailureKind kind) =>
    kind == FailoverFailureKind.network || kind == FailoverFailureKind.http5xx;

/// Kunci kandidat yang sudah dicoba: per pasangan kualitas+URL. URL yang
/// sama di kualitas lain (mis. embed yang sama untuk 1080p dan 720p)
/// tidak boleh ikut terblokir saat turun resolusi.
String candidateTriedKey(String qualityId, String url) => '$qualityId|$url';

/// Identitas sesi player untuk satu kandidat terpilih, dipakai sebagai
/// key widget player. Setiap kandidat yang benar benar dimuat adalah
/// sesi baru ([sessionId] naik), termasuk ganti kualitas manual atau
/// retry yang mendarat di URL dan indeks kandidat yang sama: tanpa itu
/// Flutter memakai ulang state player lama (flag failover terkirim,
/// error WebView, nonce bridge, watchdog, resumeSeconds lama) sementara
/// callback-nya sudah membawa attempt baru.
///
/// [sessionId] sengaja terpisah dari attemptId FailoverAttemptTracker:
/// saat antrean habis di tengah nonton dan stream aktif dipertahankan,
/// player yang sama diadopsi ulang ke attempt terbaru tanpa sesi baru,
/// jadi key tidak berubah dan playback tidak restart.
typedef PlayerAttemptKey = ({
  String episodeId,
  String qualityId,
  String url,
  int candidateIndex,
  int sessionId,
});

PlayerAttemptKey playerAttemptKey({
  required String episodeId,
  required String qualityId,
  required String url,
  required int candidateIndex,
  required int sessionId,
}) =>
    (
      episodeId: episodeId,
      qualityId: qualityId,
      url: url,
      candidateIndex: candidateIndex,
      sessionId: sessionId,
    );

/// Bukti video benar-benar bisa diputar: readyState cukup untuk data
/// masa depan, atau data saat ini tersedia dan currentTime bergerak maju
/// dari baseline. Progres muat halaman bukan bukti playable.
bool isPlayableEvidence({
  required int readyState,
  required double currentTime,
  required double baselineTime,
}) {
  if (readyState >= 3) return true;
  return readyState >= 2 && currentTime > baselineTime + 0.5;
}

enum WatchdogDecision { wait, playable, fail }

/// Batas awal watchdog muat embed. Halaman yang macet di bawah ambang
/// progres pada batas ini gagal seperti perilaku lama.
const Duration watchdogInitialDeadline = Duration(seconds: 10);

/// Batas akhir: halaman termuat sebagian/penuh tanpa teks mati dan tanpa
/// bukti playable tidak boleh menggantung selamanya.
const Duration watchdogFinalDeadline = Duration(seconds: 20);

/// Ambang progres halaman untuk perpanjangan ke batas akhir.
const int watchdogProgressThreshold = 35;

WatchdogDecision watchdogDecision({
  required Duration elapsed,
  required int pageProgress,
  required bool hasPlayableEvidence,
}) {
  if (hasPlayableEvidence) return WatchdogDecision.playable;
  if (elapsed >= watchdogFinalDeadline) return WatchdogDecision.fail;
  if (elapsed >= watchdogInitialDeadline &&
      pageProgress < watchdogProgressThreshold) {
    return WatchdogDecision.fail;
  }
  return WatchdogDecision.wait;
}

/// Aturan penawaran pindah server di tengah nonton.
///
/// - Batal ("Nanti saja" / ketuk di luar dialog) bukan penolakan: hanya
///   jeda singkat anti-loop, sesudahnya boleh ditanya lagi.
/// - Penolakan eksplisit ("Tetap di sini") berlaku untuk URL itu, tetapi
///   tidak permanen membabi buta: gugur bila playback pulih jauh dari
///   titik tolak, dan ditawarkan lagi bila error berulang untuk URL yang
///   sama (error memburuk setelah penolakan pertama).
class MidWatchOfferTracker {
  /// Jeda setelah batal sebelum boleh ditanya lagi untuk URL yang sama.
  static const Duration snoozeDuration = Duration(seconds: 60);

  /// Jarak posisi dari titik tolak yang dianggap playback sudah pulih.
  static const int recoveryAdvanceSeconds = 10;

  /// Jumlah error berulang setelah penolakan sebelum ditawarkan lagi.
  static const int failuresBeforeReoffer = 2;

  String? _declinedUrl;
  int _declinedPositionSeconds = 0;
  int _failuresWhileDeclined = 0;
  String? _snoozedUrl;
  DateTime? _snoozedUntil;

  void reset() {
    _declinedUrl = null;
    _declinedPositionSeconds = 0;
    _failuresWhileDeclined = 0;
    _snoozedUrl = null;
    _snoozedUntil = null;
  }

  /// Pengguna membatalkan dialog (bukan menolak): jeda singkat saja.
  void recordSnooze(String url, DateTime now) {
    _snoozedUrl = url;
    _snoozedUntil = now.add(snoozeDuration);
  }

  /// Pengguna eksplisit memilih tetap di server ini.
  void recordDecline(String url, {required int positionSeconds}) {
    _declinedUrl = url;
    _declinedPositionSeconds = positionSeconds;
    _failuresWhileDeclined = 0;
  }

  /// Error baru datang untuk URL yang pernah ditolak.
  void recordFailureWhileDeclined(String url) {
    if (_declinedUrl == url) _failuresWhileDeclined++;
  }

  /// Posisi bergerak: penolakan gugur kalau playback sudah pulih jauh
  /// dari titik tolak, supaya error berikutnya di posisi baru boleh
  /// ditawarkan lagi.
  void onProgress(String url, int positionSeconds) {
    if (_declinedUrl == url &&
        positionSeconds >= _declinedPositionSeconds + recoveryAdvanceSeconds) {
      _declinedUrl = null;
      _failuresWhileDeclined = 0;
    }
  }

  bool shouldOffer(String url, {required DateTime now}) {
    if (_snoozedUrl == url &&
        _snoozedUntil != null &&
        now.isBefore(_snoozedUntil!)) {
      return false;
    }
    if (_declinedUrl == url && _failuresWhileDeclined < failuresBeforeReoffer) {
      return false;
    }
    return true;
  }
}
