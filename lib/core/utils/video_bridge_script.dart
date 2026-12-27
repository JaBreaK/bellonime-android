/// JavaScript UserScript lintas-frame (`forMainFrameOnly: false`) untuk WebView embed.
/// 1) Melacak posisi detik `<video>` (main frame & cross-origin iframe) dan auto-seek ke posisi terakhir.
/// 2) Mendeteksi halaman soft-404 anime lama (HTTP 200 bertuliskan "Video removed" / "no longer available")
///    lalu memberi sinyal `bellonimeVideoDead` agar app otomatis failover ke jalur cadangan.
/// [nonce] rahasia per sesi player: setiap payload wajib membawanya dan
/// frame atas hanya meneruskan pesan ber-nonce sama, jadi frame/script lain
/// di halaman embed tidak bisa memalsukan progress, ended, atau sinyal dead.
String buildVideoBridgeScript({required int resumeSeconds, required String nonce}) {
  final safeResume = resumeSeconds >= 5 ? (resumeSeconds - 3).clamp(0, 86400) : 0;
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
  var lastSentPos = -1;
  var lastSentAt = 0;

  var SOFT_DEAD_RX = /video\\s*(?:not\\s*found|unavailable|removed|deleted|has\\s*been\\s*deleted|does\\s*not\\s*exist)|file\\s*(?:not\\s*found|was\\s*deleted|does\\s*not\\s*exist|removed|expired)|no\\s*longer\\s*available|error\\s*loading\\s*media|this\\s*video\\s*is\\s*unavailable|file\\s*tidak\\s*ditemukan/i;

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
    var onReady = function() { tryApplyResume(v); };
    v.addEventListener('loadedmetadata', onReady, false);
    v.addEventListener('canplay', onReady, false);
    v.addEventListener('playing', onReady, false);
    v.addEventListener('timeupdate', function() {
      if (!resumeApplied) tryApplyResume(v);
      reportVideo(v, false, false);
    }, false);
    v.addEventListener('pause', function() { reportVideo(v, true, false); }, false);
    v.addEventListener('seeked', function() { reportVideo(v, true, false); }, false);
    v.addEventListener('ended', function() { reportVideo(v, true, true); }, false);
    tryApplyResume(v);
  }

  function checkSoftDead() {
    if (deadReported) return;
    try {
      var videos = document.querySelectorAll('video');
      for (var i = 0; i < videos.length; i++) {
        if (videos[i].readyState >= 1 || (videos[i].currentSrc && videos[i].currentSrc.length > 0)) {
          return;
        }
      }
      var iframes = document.querySelectorAll('iframe');
      for (var j = 0; j < iframes.length; j++) {
        var src = iframes[j].getAttribute('src') || '';
        if (src && src !== 'about:blank') return;
      }
      var text = ((document.title || '') + ' ' + ((document.body && document.body.innerText) || '')).trim();
      if (text.length > 0 && text.length < 900) {
        var m = text.match(SOFT_DEAD_RX);
        if (m) reportDead(m[0]);
      }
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
