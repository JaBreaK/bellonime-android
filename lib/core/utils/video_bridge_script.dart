/// JavaScript UserScript lintas-frame (`forMainFrameOnly: false`) untuk WebView embed.
/// Melacak posisi detik `<video>` (termasuk yang dimuat dinamis oleh JS atau di dalam cross-origin iframe)
/// dan otomatis melompat ke detik terakhir yang tersimpan di riwayat.
String buildVideoBridgeScript({required int resumeSeconds}) {
  final safeResume = resumeSeconds >= 5 ? (resumeSeconds - 3).clamp(0, 86400) : 0;
  return '''
(function() {
  if (window.__bellonimeBridgeActive) return;
  window.__bellonimeBridgeActive = true;

  var TARGET_RESUME = $safeResume;
  var IS_TOP = (window === window.top);
  var resumeApplied = (TARGET_RESUME <= 0);
  var resumeNotified = false;
  var lastSentPos = -1;
  var lastSentAt = 0;

  function sendToFlutter(pos, dur, resumed) {
    var payload = {
      __bellonimeVideo: true,
      position: Math.floor(pos),
      duration: Math.floor(dur || 0),
      resumed: !!resumed
    };
    try {
      if (IS_TOP && window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
        window.flutter_inappwebview.callHandler('bellonimeVideoProgress', payload);
      } else if (!IS_TOP && window.top && typeof window.top.postMessage === 'function') {
        window.top.postMessage(payload, '*');
      }
    } catch (_) {}
  }

  if (IS_TOP) {
    window.addEventListener('message', function(ev) {
      try {
        var d = ev && ev.data;
        if (d && d.__bellonimeVideo === true) {
          if (window.flutter_inappwebview && typeof window.flutter_inappwebview.callHandler === 'function') {
            window.flutter_inappwebview.callHandler('bellonimeVideoProgress', d);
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

  function reportVideo(v, force) {
    if (!v) return;
    try {
      var pos = v.currentTime || 0;
      var dur = (typeof v.duration === 'number' && isFinite(v.duration) && v.duration > 0) ? v.duration : 0;
      if (pos < 1 && !force) return;
      var now = Date.now();
      var sec = Math.floor(pos);
      if (!force && sec === lastSentPos && (now - lastSentAt) < 4000) return;
      if (!force && (now - lastSentAt) < 1800) return;
      lastSentPos = sec;
      lastSentAt = now;
      sendToFlutter(pos, dur, false);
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
      reportVideo(v, false);
    }, false);
    v.addEventListener('pause', function() { reportVideo(v, true); }, false);
    v.addEventListener('seeked', function() { reportVideo(v, true); }, false);
    v.addEventListener('ended', function() { reportVideo(v, true); }, false);
    tryApplyResume(v);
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
