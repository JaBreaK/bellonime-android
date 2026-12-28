import 'stream_selector.dart';

/// JavaScript UserScript lintas-frame (`forMainFrameOnly: false`) untuk WebView embed.
/// 1) Melacak posisi detik `<video>` (main frame & cross-origin iframe) dan auto-seek ke posisi terakhir.
/// 2) Mendeteksi halaman soft-404 anime lama (HTTP 200 bertuliskan "Video removed" / "no longer available")
///    lalu memberi sinyal `bellonimeVideoDead` agar app otomatis failover ke server lain.
///    Pola teks kuat langsung dilaporkan; pola lemah hanya sinyal penguat
///    dan baru dilaporkan bila masih ada tanpa video playable di cek berikutnya.
/// 3) Memberi sinyal `bellonimeVideoPlayable` saat ada bukti video bisa
///    diputar (readyState cukup atau currentTime bergerak), supaya watchdog
///    app berbasis bukti playable, bukan progres muat halaman.
/// [nonce] rahasia per sesi player: setiap payload wajib membawanya dan
/// frame atas hanya meneruskan pesan ber-nonce sama, jadi frame/script lain
/// di halaman embed tidak bisa memalsukan progress, ended, atau sinyal dead.
String buildVideoBridgeScript(
    {required int resumeSeconds, required String nonce}) {
  final safeResume =
      resumeSeconds >= 5 ? (resumeSeconds - 3).clamp(0, 86400) : 0;
  return '''
(function() {
  if (window.__bellonimeBridgeActive) return;
  window.__bellonimeBridgeActive = true;

  var TARGET_RESUME = $safeResume;
  var NONCE = '$nonce';
  var IS_TOP = (window === window.top);
  var resumeApplied = (TARGET_RESUME <= 0);
  var resumeNotified = false;
  var deadReported = false;
  var weakDeadSeen = false;
  var playableReported = false;
  var playableBaseline = null;
  var lastSentPos = -1;
  var lastSentAt = 0;

  var SOFT_DEAD_STRONG_RX = /${deadEmbedStrongTextPatterns.join('|')}/i;
  var SOFT_DEAD_WEAK_RX = /${deadEmbedWeakTextPatterns.join('|')}/i;

  function sendToFlutter(pos, dur, resumed, ended) {
    var payload = {
      __bellonimeVideo: true,
      __bnNonce: NONCE,
      position: Math.floor(pos),
      duration: Math.floor(dur || 0),
      resumed: !!resumed,
      ended: !!ended
    };
    try {
      if (IS_TOP && window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
        window.flutter_inappwebview.callHandler('bellonimeVideoProgress', payload);
      } else if (!IS_TOP && window.top && typeof window.top.postMessage === 'function') {
        window.top.postMessage(payload, '*');
      }
    } catch (_) {}
  }

  function reportDead(reason) {
    if (deadReported) return;
    deadReported = true;
    var payload = { __bellonimeDead: true, __bnNonce: NONCE, reason: String(reason || 'dead') };
    try {
      if (IS_TOP && window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
        window.flutter_inappwebview.callHandler('bellonimeVideoDead', payload);
      } else if (!IS_TOP && window.top && typeof window.top.postMessage === 'function') {
        window.top.postMessage(payload, '*');
      }
    } catch (_) {}
  }

  function reportPlayable() {
    if (playableReported) return;
    playableReported = true;
    var payload = { __bellonimePlayable: true, __bnNonce: NONCE };
    try {
      if (IS_TOP && window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
        window.flutter_inappwebview.callHandler('bellonimeVideoPlayable', payload);
      } else if (!IS_TOP && window.top && typeof window.top.postMessage === 'function') {
        window.top.postMessage(payload, '*');
      }
    } catch (_) {}
  }

  // Bukti playable: readyState >= 3 (data masa depan tersedia), atau
  // readyState >= 2 dan currentTime bergerak maju dari baseline pertama.
  function checkPlayable(v) {
    if (playableReported || !v) return;
    try {
      var t = v.currentTime || 0;
      if (playableBaseline === null) playableBaseline = t;
      if (v.readyState >= 3 || (v.readyState >= 2 && t > playableBaseline + 0.5)) {
        reportPlayable();
      }
    } catch (_) {}
  }

  if (IS_TOP) {
    window.addEventListener('message', function(ev) {
      try {
        var d = ev && ev.data;
        if (!d || d.__bnNonce !== NONCE) return;
        // Hanya pesan dari frame anak yang diteruskan, bukan dari frame atas sendiri.
        if (!ev.source || ev.source === window) return;
        if (d.__bellonimeVideo === true) {
          if (window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
            window.flutter_inappwebview.callHandler('bellonimeVideoProgress', d);
          }
        } else if (d.__bellonimeDead === true) {
          if (window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
            window.flutter_inappwebview.callHandler('bellonimeVideoDead', d);
          }
        } else if (d.__bellonimePlayable === true) {
          if (window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
            window.flutter_inappwebview.callHandler('bellonimeVideoPlayable', d);
          }
        }
      } catch (_) {}
    }, false);
  }

  function tryApplyResume(v) {
    if (resumeApplied || !v) return;
    try {
      var dur = v.duration;
      if (typeof dur === 'number' && isFinite(dur) && dur > 20) {
        if (TARGET_RESUME >= dur * 0.93) {
          resumeApplied = true;
          return;
        }
      }
      if (v.readyState >= 1) {
        if (Math.abs((v.currentTime || 0) - TARGET_RESUME) > 4) {
          v.currentTime = TARGET_RESUME;
        }
        if ((v.currentTime || 0) >= Math.max(1, TARGET_RESUME - 5)) {
          resumeApplied = true;
          if (!resumeNotified) {
            resumeNotified = true;
            sendToFlutter(v.currentTime, isFinite(dur) ? dur : 0, true);
          }
        }
      }
    } catch (_) {}
  }

  function reportVideo(v, force, ended) {
    if (!v) return;
    try {
      var pos = v.currentTime || 0;
      var dur = (typeof v.duration === 'number' && isFinite(v.duration) && v.duration > 0) ? v.duration : 0;
      if (pos < 1 && !force && !ended) return;
      var now = Date.now();
      var sec = Math.floor(pos);
      if (!force && !ended && sec === lastSentPos && (now - lastSentAt) < 4000) return;
      if (!force && !ended && (now - lastSentAt) < 1800) return;
      lastSentPos = sec;
      lastSentAt = now;
      sendToFlutter(pos, dur, false, !!ended);
    } catch (_) {}
  }

  function attachVideo(v) {
    if (!v || v.__bnAttached) return;
    v.__bnAttached = true;
    var onReady = function() { tryApplyResume(v); checkPlayable(v); };
    v.addEventListener('loadedmetadata', onReady, false);
    v.addEventListener('canplay', onReady, false);
    v.addEventListener('canplaythrough', onReady, false);
    v.addEventListener('playing', onReady, false);
    v.addEventListener('timeupdate', function() {
      if (!resumeApplied) tryApplyResume(v);
      checkPlayable(v);
      reportVideo(v, false, false);
    }, false);
    v.addEventListener('pause', function() { reportVideo(v, true, false); }, false);
    v.addEventListener('seeked', function() { reportVideo(v, true, false); }, false);
    v.addEventListener('ended', function() { reportVideo(v, true, true); }, false);
    tryApplyResume(v);
    checkPlayable(v);
  }

  function checkSoftDead() {
    if (deadReported) return;
    try {
      var videos = document.querySelectorAll('video');
      for (var i = 0; i < videos.length; i++) {
        checkPlayable(videos[i]);
        if (videos[i].readyState >= 1 || (videos[i].currentTime || 0) > 0) {
          // Ada video yang hidup: pola teks tidak boleh memvonis mati,
          // dan sinyal lemah sebelumnya gugur.
          weakDeadSeen = false;
          return;
        }
      }
      var iframes = document.querySelectorAll('iframe');
      for (var j = 0; j < iframes.length; j++) {
        var src = iframes[j].getAttribute('src') || '';
        if (src && src !== 'about:blank') return;
      }
      var text = ((document.title || '') + ' ' + ((document.body && document.body.innerText) || '')).trim();
      if (text.length > 0 && text.length <= 1500) {
        var strong = text.match(SOFT_DEAD_STRONG_RX);
        if (strong) {
          reportDead(strong[0]);
          return;
        }
        var weak = text.match(SOFT_DEAD_WEAK_RX);
        if (weak) {
          // Pola lemah hanya sinyal penguat: laporkan mati hanya bila
          // cek berikutnya mengonfirmasi pola yang sama masih ada dan
          // tetap tidak ada video playable.
          if (weakDeadSeen) {
            reportDead(weak[0]);
          } else {
            weakDeadSeen = true;
          }
          return;
        }
      }
      weakDeadSeen = false;
    } catch (_) {}
  }

  function scanVideos() {
    try {
      var list = document.querySelectorAll('video');
      for (var i = 0; i < list.length; i++) {
        attachVideo(list[i]);
      }
    } catch (_) {}
  }

  scanVideos();
  setInterval(scanVideos, 2000);
  setTimeout(checkSoftDead, 1500);
  setTimeout(checkSoftDead, 4200);
  setTimeout(checkSoftDead, 8000);
  setTimeout(checkSoftDead, 12000);
  try {
    if (document.documentElement && typeof MutationObserver !== 'undefined') {
      new MutationObserver(scanVideos).observe(document.documentElement, {
        childList: true,
        subtree: true
      });
    }
  } catch (_) {}
})();
''';
}
