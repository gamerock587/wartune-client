/** Document-start configuration and diagnostics. The bundled loader follows this script. */
(function () {
  'use strict';

  /* ── Flutter bridge ─────────────────────────────────────────────────────── */
  var pending = [];
  function toFlutter(channel, payload) {
    if (!window.flutter_inappwebview || !window.flutter_inappwebview.callHandler) {
      if (pending.length < 100) pending.push([channel, payload]);
      return;
    }
    window.flutter_inappwebview.callHandler(channel, JSON.stringify(payload));
  }
  window.__wartuneRuffleReport = toFlutter;
  window.addEventListener('flutterInAppWebViewPlatformReady', function () {
    pending.splice(0).forEach(function (event) { toFlutter(event[0], event[1]); });
  });

  /* The migrated 7ROAD client still assigns document.domain=r2games.com.
     Ignore that obsolete assignment only on the game page; keep the browser's
     origin isolation. Its optional parent analytics callback must not abort
     ExternalInterface and prevent the SWF loader from continuing. */
  if (/(^|\.)7road\.net$/.test(location.hostname) &&
      location.pathname === '/client/game.jsp') {
    var NativeCustomEvent = window.CustomEvent;
    var domain = Object.getOwnPropertyDescriptor(Document.prototype, 'domain');
    if (domain && domain.get && domain.set) {
      Object.defineProperty(document, 'domain', {
        configurable: true,
        get: function () { return domain.get.call(document); },
        set: function (value) {
          if (value === 'r2games.com') {
            console.info('[WARTUNE] Ignoring obsolete r2games.com domain assignment');
            return;
          }
          domain.set.call(document, value);
        }
      });
    }
    document.addEventListener('DOMContentLoaded', function () {
      var original = window.CustomEvent;
      window.CustomEvent = function (args, options) {
        // shenqu.js shadows the browser's CustomEvent constructor with its
        // analytics function. Ruffle also needs real DOM CustomEvent objects.
        if (typeof args === 'string') return new NativeCustomEvent(args, options);
        try { return original(args); }
        catch (error) {
          if (error.name !== 'SecurityError' && error.name !== 'TypeError') throw error;
          console.warn('[WARTUNE] Parent analytics unavailable: ' + error.name);
        }
      };
    });
  }

  /* ── 1. Ruffle global config (MUST be set before ruffle.js executes) ────── */
  window.RufflePlayer = window.RufflePlayer || {};
  window.RufflePlayer.config = {
    autoplay: 'on',
    unmuteOverlay: 'hidden',
    quality: 'autoHigh',  // degrades automatically if frame rate drops on weak GPUs
    letterbox: 'dynamic', // scales to fill screen without black bars
    polyfills: true,
    favorFlash: false,
    publicPath: window.location.origin + '/__wartune_ruffle__/',
    logLevel: 'warn',
    splashScreen: false,
  };

  /* ── 2. Fullscreen layout ───────────────────────────────────────────────── */
  document.addEventListener('DOMContentLoaded', function () {
    var style = document.createElement('style');

    if (/(^|\.)7road\.net$/.test(location.hostname) &&
        location.pathname === '/client/game.jsp') {
      /* Inside the game iframe: stretch everything to fill the frame */
      style.textContent =
        'html,body{width:100%;height:100%;margin:0;padding:0;overflow:hidden;}' +
        '#gameContainer,#game,embed,object,ruffle-player' +
        '{width:100%!important;height:100%!important;display:block!important;}';
      /* Overwrite explicit width/height attributes that Ruffle won't resize */
      document.querySelectorAll('embed,object').forEach(function (el) {
        el.style.setProperty('width', '100%', 'important');
        el.style.setProperty('height', '100%', 'important');
      });
    } else if (/(^|\.)7\.wan\.com$/.test(location.hostname)) {
      /* Lobby page: push the game iframe on top of everything, fullscreen */
      style.textContent =
        'body{overflow:hidden!important;}' +
        'iframe[src*="7road.net"]{' +
        'position:fixed!important;inset:0!important;' +
        'width:100vw!important;height:100vh!important;' +
        'border:none!important;z-index:2147483647!important;}';
    }

    if (style.textContent) {
      (document.head || document.documentElement).appendChild(style);
    }
  });

  /* ── 3. WebSocket diagnostics ────────────────────────────────────────────── */
  var OrigWS = window.WebSocket;
  if (OrigWS) {
    function PatchedWS(url, protocols) {
      var ws = protocols === undefined
        ? new OrigWS(url)
        : new OrigWS(url, protocols);

      ws.addEventListener('error', function () {
        toFlutter('onSocketError', {
          url: String(url),
          ts: Date.now(),
          note: 'WebSocket error. Note: raw TCP/policy sockets (XMLSocket) are NOT ' +
                'available as browser TCP sockets. Ruffle needs a matching socket proxy.'
        });
      });

      ws.addEventListener('close', function (ev) {
        /* 1000 = Normal, 1001 = Going Away – not errors */
        if (ev.code !== 1000 && ev.code !== 1001) {
          toFlutter('onSocketClose', {
            url: String(url),
            code: ev.code,
            reason: ev.reason || '',
            ts: Date.now()
          });
        }
      });

      return ws;
    }

    /* Copy static constants so instanceof checks still work */
    PatchedWS.CONNECTING = OrigWS.CONNECTING;
    PatchedWS.OPEN       = OrigWS.OPEN;
    PatchedWS.CLOSING    = OrigWS.CLOSING;
    PatchedWS.CLOSED     = OrigWS.CLOSED;
    PatchedWS.prototype  = OrigWS.prototype;
    window.WebSocket = PatchedWS;
  }

  /* ── 4. XHR diagnostics ──────────────────────────────────────────────────── */
  (function patchXHR() {
    var origOpen = XMLHttpRequest.prototype.open;
    var origSend = XMLHttpRequest.prototype.send;

    XMLHttpRequest.prototype.open = function (method, url) {
      this.__url    = String(url);
      this.__method = String(method);
      return origOpen.apply(this, arguments);
    };

    XMLHttpRequest.prototype.send = function () {
      var self = this;
      this.addEventListener('error', function () {
        toFlutter('onNetworkError', { url: self.__url, method: self.__method, ts: Date.now() });
      });
      this.addEventListener('load', function () {
        if (self.status >= 400) {
          toFlutter('onNetworkError', {
            url: self.__url, method: self.__method,
            status: self.status, ts: Date.now()
          });
        }
      });
      return origSend.apply(this, arguments);
    };
  })();

  /* ── 5. fetch diagnostics ────────────────────────────────────────────────── */
  if (window.fetch) {
    var origFetch = window.fetch.bind(window);
    window.fetch = function (input, init) {
      var url = typeof input === 'string' ? input
        : (input && input.url) ? input.url : String(input);
      return origFetch(input, init).then(function (resp) {
        if (!resp.ok) {
          toFlutter('onNetworkError', { url: url, status: resp.status, ts: Date.now() });
        }
        return resp;
      }, function (err) {
        toFlutter('onNetworkError', { url: url, error: err.message || String(err), ts: Date.now() });
        throw err;
      });
    };
  }

  /* The Ruffle loader is appended inline by RuffleInjector.loadScript(). */
})();
