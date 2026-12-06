(function (global) {
  'use strict';

  var API_VERSION = 1;
  var registeredMap = Object.create(null);
  var lastRegistered = null;

  global.AGSplash = {
    apiVersion: API_VERSION,
    register: function (def) {
      if (!def || typeof def !== 'object' || typeof def.id !== 'string' || !def.id) {
        throw new Error('AGSplash.register requires an object with non-empty string id');
      }
      if (typeof def.render !== 'function') {
        throw new Error('AGSplash.register requires a render(frame, ctx) function');
      }
      registeredMap[def.id] = def;
      lastRegistered = def;
    },
    _getRegistered: function (id) {
      return registeredMap[id] || null;
    },
    _clearRegistered: function (id) {
      if (id) delete registeredMap[id];
      else {
        for (var k in registeredMap) delete registeredMap[k];
      }
      lastRegistered = null;
    }
  };

  // Native host bridge
  var hasWebView2 = Boolean(global.chrome && global.chrome.webview && typeof global.chrome.webview.postMessage === 'function');
  var hasWKWebView = Boolean(global.webkit && global.webkit.messageHandlers && global.webkit.messageHandlers.splash);
  var hasNativeHost = hasWebView2 || hasWKWebView;

  function postHost(obj) {
    try {
      if (hasWebView2) {
        global.chrome.webview.postMessage(obj);
        return true;
      }
      if (hasWKWebView) {
        global.webkit.messageHandlers.splash.postMessage(obj);
        return true;
      }
    } catch (_) {}
    return false;
  }

  function normalizeTimeline(raw) {
    var introMs = Math.max(0, Number(raw && raw.introMs) || 0);
    var buildMs = Math.max(0, Number(raw && raw.buildMs) || 0);
    var holdMinMs = Math.max(0, Number(raw && raw.holdMinMs) || 0);
    var exitMs = Math.max(1, Number(raw && raw.exitMs) || 600);
    var buildStart = introMs;
    var holdStart = introMs + buildMs;
    var gateAt = holdStart + holdMinMs;
    return {
      introMs: introMs,
      buildMs: buildMs,
      holdMinMs: holdMinMs,
      exitMs: exitMs,
      buildStart: buildStart,
      holdStart: holdStart,
      gateAt: gateAt
    };
  }

  function computeEffectiveTimeline(def, timings, mode, runtimeTimings, manifest) {
    var modes = (manifest && Array.isArray(manifest.modes)) ? manifest.modes : ['full'];
    var supportsMinimal = modes.indexOf('minimal') >= 0;
    var supportsCompact = modes.indexOf('compact') >= 0;

    var actualMode = mode;
    var synthesizedMinimal = false;
    if (mode === 'minimal' && !supportsMinimal) {
      synthesizedMinimal = true;
      actualMode = supportsCompact ? 'compact' : 'full';
    } else if (mode === 'compact' && !supportsCompact) {
      actualMode = 'full';
    }

    var raw;
    if (def && typeof def.computeTimeline === 'function') {
      raw = def.computeTimeline(timings || {}, actualMode, runtimeTimings);
    } else if (actualMode === 'minimal') {
      raw = {
        introMs: 0,
        buildMs: runtimeTimings.minimalInMs,
        holdMinMs: 0,
        exitMs: runtimeTimings.minimalOutMs
      };
    } else {
      raw = {
        introMs: (timings && timings.introMs) || 0,
        buildMs: (timings && timings.buildMs) || 800,
        holdMinMs: (timings && timings.holdMinMs) || 300,
        exitMs: (timings && timings.exitMs) || 700
      };
    }

    return {
      timeline: normalizeTimeline(raw),
      actualMode: actualMode,
      synthesizedMinimal: synthesizedMinimal
    };
  }

  function createAssetsHelper(baseUrl) {
    function resolveUrl(rel) {
      if (!rel) return baseUrl || '';
      if (!baseUrl) return rel;
      var clean = String(rel).replace(/^\/+/, '');
      return baseUrl.replace(/\/+$/, '') + '/' + clean;
    }

    return {
      url: resolveUrl,
      loadImage: function (rel) {
        return new Promise(function (resolve, reject) {
          var img = new Image();
          img.crossOrigin = 'anonymous';
          img.onload = function () {
            if (typeof img.decode === 'function') {
              img.decode().then(function () { resolve(img); }, function () { resolve(img); });
            } else {
              resolve(img);
            }
          };
          img.onerror = function () { reject(new Error('Failed to load image: ' + rel)); };
          img.src = resolveUrl(rel);
        });
      },
      loadFont: function (family, rel, descriptors) {
        var ff = new FontFace(family, 'url("' + resolveUrl(rel) + '")', descriptors || {});
        return ff.load().then(function (loaded) {
          document.fonts.add(loaded);
          return loaded;
        });
      },
      loadJSON: function (rel) {
        return fetch(resolveUrl(rel)).then(function (r) {
          if (!r.ok) throw new Error('HTTP ' + r.status + ' loading ' + rel);
          return r.json();
        });
      },
      loadText: function (rel) {
        return fetch(resolveUrl(rel)).then(function (r) {
          if (!r.ok) throw new Error('HTTP ' + r.status + ' loading ' + rel);
          return r.text();
        });
      }
    };
  }

  function loadScriptTag(src) {
    return new Promise(function (resolve, reject) {
      var s = document.createElement('script');
      s.src = src;
      s.async = false;
      s.onload = function () { resolve(s); };
      s.onerror = function () { reject(new Error('Failed to load script: ' + src)); };
      document.head.appendChild(s);
    });
  }

  function loadStyleTag(href) {
    return new Promise(function (resolve, reject) {
      var link = document.createElement('link');
      link.rel = 'stylesheet';
      link.href = href;
      link.onload = function () { resolve(link); };
      link.onerror = function () { reject(new Error('Failed to load style: ' + href)); };
      document.head.appendChild(link);
    });
  }

  function createRuntime(options) {
    var opts = options || {};
    var injected = opts.config || (global.__AG_SPLASH_CONFIG__ && typeof global.__AG_SPLASH_CONFIG__ === 'object' ? global.__AG_SPLASH_CONFIG__ : {});
    var isDevHarness = Boolean(opts.devHarness);

    var overlay = opts.overlay || document.getElementById('ag-splash-overlay');
    var animRoot = opts.animRoot || document.getElementById('ag-anim-root');
    var canvas = opts.canvas || document.getElementById('ag-splash-canvas');
    var skipHint = opts.skipHint || (overlay ? overlay.querySelector('.ag-skip-hint') : null);
    var debugEl = opts.debugEl || document.getElementById('ag-debug-overlay');
    var replayBtn = opts.replayBtn || document.getElementById('ag-browser-replay');
    var g = canvas.getContext('2d');

    var appVersion = (typeof injected.version === 'string' && injected.version) ? injected.version : '3.1.0';
    var locale = (typeof injected.locale === 'string' && injected.locale) ? injected.locale : (navigator.language || 'zh-CN');

    var runtimeTimings = Object.assign({
      skipFadeMs: 220,
      minimalInMs: 250,
      minimalOutMs: 300,
      breathPeriodMs: 1600
    }, injected.runtimeTimings || {});

    var playbackRate = Number(
      (injected.playback && injected.playback.playbackRate !== undefined)
        ? injected.playback.playbackRate
        : (injected.playbackRate || 1.0)
    );
    if (!isFinite(playbackRate) || playbackRate <= 0.05) playbackRate = 1.0;

    var theme = (injected.resolvedTheme === 'dark' || injected.resolvedTheme === 'light')
      ? injected.resolvedTheme
      : ((global.matchMedia && global.matchMedia('(prefers-color-scheme: dark)').matches) ? 'dark' : 'light');

    var lightBloomHex = (injected.theme && injected.theme.lightBloomColor) || '#FFFFFF';
    var darkBloomHex = (injected.theme && injected.theme.darkBloomColor) || '#1F1F1F';
    var bloomHex = (theme === 'dark') ? darkBloomHex : lightBloomHex;
    var bloomRgbArr = global.AGSplashLib.hexToRgb(bloomHex);
    var bloomColor = { r: bloomRgbArr[0], g: bloomRgbArr[1], b: bloomRgbArr[2], hex: bloomHex };

    var reducedMotion = Boolean(injected.reducedMotion) || Boolean(global.matchMedia && global.matchMedia('(prefers-reduced-motion: reduce)').matches);
    var waitForApp = (injected.readiness && injected.readiness.waitForApp !== undefined) ? Boolean(injected.readiness.waitForApp) : true;
    var showDebugOverlay = Boolean(injected.debug && injected.debug.showPhaseOverlay);
    if (debugEl && !isDevHarness) {
      debugEl.style.display = showDebugOverlay ? 'block' : 'none';
    }

    var safeArea = Object.freeze(Object.assign({ top: 0, right: 0, bottom: 0, left: 0 }, injected.safeArea));
    var size = { width: 1, height: 1, dpr: 1 };
    var contextSize = Object.freeze({
      get width() { return size.width; },
      get height() { return size.height; },
      get dpr() { return size.dpr; },
      get safeArea() { return safeArea; }
    });
    var loadGeneration = 0;
    var firstFramePosted = false;
    var buttonOnly = false;
    var pixelBudget = 2560 * 1440 * 1.5;
    var layers = [];
    var requestedDpr = 1;
    var lib = global.AGSplashLib.createLib(function () { return size; }, layers, syncDrawingSurfaces);

    var currentSpec = null;
    var currentDef = null;
    var currentCtx = null;
    var currentMode = (injected.resolvedPlayMode === 'full' || injected.resolvedPlayMode === 'compact' || injected.resolvedPlayMode === 'minimal')
      ? injected.resolvedPlayMode : 'full';
    var currentTimeline = null;
    var synthesizedMinimal = false;
    var fadeStartAt = 0.64;
    var isFallbackActive = false;
    var fallbackReason = '';
    var blackFallbackMode = false;
    var loadedStyles = [];

    // State machine variables
    var rafId = null;
    var lastNow = null;
    var clockMs = 0;
    var timelineT = 0;
    var phase = 'intro';
    var phaseT = 0;
    var waitMs = 0;
    var exitP = 0;
    var exitStartBreath = 0;
    var appReady = !waitForApp;
    var exitReason = 'completed';
    var exitStartNotified = false;
    var fadeRequested = false;
    var finished = false;
    var skipping = false;
    var paused = false;

    // Browser CSS fade
    var browserFadeActive = false;
    var browserFadeStart = 0;
    var browserFadeDuration = 220;
    var browserFadeEasing = 'easeOutCubic';

    // Perf metrics
    var fpsAccum = 0;
    var fpsFrames = 0;
    var currentFps = 0;
    var avgRenderMs = 0;
    var maxRenderMs = 0;

    function resize(customW, customH, customDpr) {
      var w = customW !== undefined ? Math.max(1, Math.floor(customW)) : Math.max(1, (overlay ? overlay.clientWidth : global.innerWidth) || global.innerWidth);
      var h = customH !== undefined ? Math.max(1, Math.floor(customH)) : Math.max(1, (overlay ? overlay.clientHeight : global.innerHeight) || global.innerHeight);
      requestedDpr = customDpr !== undefined ? customDpr : Math.min(global.devicePixelRatio || 1, 2);
      if (skipHint) skipHint.style.bottom = (28 + safeArea.bottom) + 'px';
      size.width = w;
      size.height = h;
      syncDrawingSurfaces();
      if (currentDef && typeof currentDef.resize === 'function' && currentCtx && (firstFramePosted || isDevHarness)) {
        try { currentDef.resize({ width: w, height: h, dpr: size.dpr, safeArea: safeArea }, currentCtx); } catch (_) {}
      }
    }

    function syncDrawingSurfaces() {
      // Each offscreen layer draws at the same logical size with its own relative scale.
      var areaFactor = 1; // Main canvas.
      for (var i = 0; i < layers.length; i++) areaFactor += layers[i].scale * layers[i].scale;
      var dpr = Math.min(requestedDpr, Math.sqrt(pixelBudget / (size.width * size.height * areaFactor)));
      var width = Math.max(1, Math.floor(size.width * dpr));
      var height = Math.max(1, Math.floor(size.height * dpr));
      var transformChanged = size.dpr !== dpr || canvas.width !== width || canvas.height !== height;
      size.dpr = dpr;
      if (canvas.width !== width) canvas.width = width;
      if (canvas.height !== height) canvas.height = height;
      if (transformChanged) g.setTransform(dpr, 0, 0, dpr, 0, 0);
      for (var j = 0; j < layers.length; j++) layers[j]._sync();
    }

    function translate(map) {
      if (typeof map === 'string') return map;
      if (!map || typeof map !== 'object') return '';
      if (map[locale]) return map[locale];
      var shortLoc = locale.split('-')[0];
      if (map[shortLoc]) return map[shortLoc];
      return map['en'] || map['zh-CN'] || Object.values(map)[0] || '';
    }

    function setPhase(next) {
      if (phase === next) return;
      phase = next;
      phaseT = 0;
      if (!isDevHarness) {
        if (phase === 'exit' && skipHint) skipHint.disabled = true;
        postHost({ type: 'phase', name: phase, t: Math.round(timelineT) });
        if (phase === 'wait') postHost({ type: 'waiting' });
      }
    }

    function emitExitStart() {
      if (exitStartNotified) return;
      exitStartNotified = true;
      if (!isDevHarness && skipHint) skipHint.disabled = true;
      if (!isDevHarness) postHost({ type: 'exit-start', reason: exitReason });
    }

    function requestFade(durationMs, easing) {
      if (fadeRequested) return;
      fadeRequested = true;
      var dur = Math.max(0, Math.round(durationMs));
      var easeName = (easing === 'linear') ? 'linear' : 'easeOutCubic';
      emitExitStart();
      if (isDevHarness) return;
      if (hasNativeHost) {
        postHost({ type: 'fade', durationMs: dur, easing: easeName, reason: exitReason });
      } else {
        browserFadeActive = true;
        browserFadeStart = performance.now();
        browserFadeDuration = dur;
        browserFadeEasing = easeName;
      }
    }

    function finishSplash(reason) {
      if (finished) return;
      finished = true;
      if (rafId) { cancelAnimationFrame(rafId); rafId = null; }
      if (!isDevHarness) {
        postHost({
          type: 'done',
          reason: reason || exitReason || 'completed',
          avgFrameMs: Number(avgRenderMs.toFixed(2)),
          maxFrameMs: Number(maxRenderMs.toFixed(2)),
          fps: Number(currentFps.toFixed(1))
        });
        if (!hasNativeHost && overlay) {
          overlay.style.opacity = '0';
          overlay.style.pointerEvents = 'none';
          if (replayBtn) replayBtn.style.display = 'inline-block';
        }
      }
    }

    function triggerSkip() {
      if (isDevHarness || finished || skipping || exitStartNotified) return;
      if (hasNativeHost) {
        skipping = true;
        postHost({ type: 'skip' });
        return;
      }
      skipping = true;
      exitReason = 'skipped';
      postHost({ type: 'phase', name: 'skipping', t: Math.round(timelineT) });
      var wallSkipMs = Math.max(40, runtimeTimings.skipFadeMs);
      requestFade(wallSkipMs, 'easeOutCubic');
      if (hasNativeHost) {
        finishSplash('skipped');
      }
    }

    function handleIncomingMessage(msg) {
      if (!msg) return;
      if (typeof msg === 'string') {
        try { msg = JSON.parse(msg); } catch (_) { return; }
      }
      if (typeof msg !== 'object' || !msg.type) return;
      if (msg.type === 'app-ready') {
        appReady = true;
      } else if (msg.type === 'force-exit') {
        exitReason = (typeof msg.reason === 'string' && msg.reason) ? msg.reason : 'app-timeout';
        appReady = true;
      } else if (msg.type === 'native-exit') {
        finished = true;
        loadGeneration++;
        if (rafId) cancelAnimationFrame(rafId);
        if (skipHint) { skipHint.disabled = true; skipHint.style.opacity = '0'; }
      } else if (msg.type === 'first-frame-fallback' && !finished && !isFallbackActive) {
        triggerFallback('first-frame', new Error('First frame deadline exceeded'));
      } else if (msg.type === 'safe-area' && msg.insets) {
        safeArea = Object.freeze(Object.assign({ top: 0, right: 0, bottom: 0, left: 0 }, msg.insets));
        resize();
      }
    }

    function cleanupCurrentAnimation() {
      if (currentDef && typeof currentDef.unmount === 'function' && currentCtx) {
        try { currentDef.unmount(currentCtx); } catch (_) {}
      }
      if (animRoot) animRoot.innerHTML = '';
      layers.length = 0;
      for (var i = 0; i < loadedStyles.length; i++) {
        try { loadedStyles[i].remove(); } catch (_) {}
      }
      loadedStyles.length = 0;
      g.save();
      g.setTransform(1, 0, 0, 1, 0, 0);
      g.clearRect(0, 0, canvas.width, canvas.height);
      g.restore();
      currentDef = null;
      currentCtx = null;
    }

    function reportError(stage, animId, err) {
      var msg = err ? (err.stack || err.message || String(err)) : 'Unknown error';
      if (!isDevHarness) {
        postHost({ type: 'error', stage: stage, animationId: animId || '', message: String(msg).slice(0, 2048) });
      }
      if (typeof opts.onError === 'function') {
        opts.onError({ stage: stage, animationId: animId || '', message: msg, error: err });
      }
    }

    function enterBlackFallback(reason) {
      cleanupCurrentAnimation();
      blackFallbackMode = true;
      isFallbackActive = true;
      fallbackReason = reason || 'fallback-failed';
      if (!isDevHarness) {
        postHost({ type: 'animation', id: 'black-fallback', fallback: true, fallbackReason: fallbackReason });
      }
      if (skipHint) { skipHint.disabled = true; skipHint.style.opacity = '0'; }
      if (!rafId && !finished) {
        lastNow = null;
        rafId = requestAnimationFrame(tick);
      }
    }

    function triggerFallback(stage, err) {
      var failedId = currentSpec ? currentSpec.id : '';
      reportError(stage, failedId, err);

      if (isDevHarness && !opts.simulateProductionFallback) {
        paused = true;
        return;
      }

      if (phase === 'exit') {
        var wallSkip = Math.max(40, runtimeTimings.skipFadeMs);
        requestFade(wallSkip, 'easeOutCubic');
        if (hasNativeHost) finishSplash(exitReason);
        return;
      }

      var fbSpec = injected.fallbackAnimation;
      if (isFallbackActive || !fbSpec || fbSpec.id === failedId) {
        if (hasNativeHost && !isDevHarness) {
          exitReason = stage === 'load' ? 'load-timeout' : (stage === 'first-frame' ? 'first-frame-timeout' : 'render-crash');
          requestFade(200, 'easeOutCubic');
          finishSplash(exitReason);
          return;
        }
        enterBlackFallback(stage + ':' + (err && err.message ? err.message : String(err)));
        return;
      }

      isFallbackActive = true;
      fallbackReason = stage + ':' + (err && err.message ? err.message : String(err));
      loadAndStart(fbSpec, 'compact', true);
    }

    function buildFrame(tVal, clockVal, dtVal, phaseVal, phaseTVal, phasePVal, exitPVal, waitMsVal, breathVal) {
      return {
        t: tVal,
        clock: clockVal,
        dt: dtVal,
        phase: phaseVal,
        phaseT: phaseTVal,
        phaseP: phasePVal,
        exitP: exitPVal,
        waitMs: waitMsVal,
        breath: breathVal,
        timeline: currentTimeline,
        mode: currentMode,
        theme: theme,
        width: size.width,
        height: size.height,
        dpr: size.dpr,
        appReady: appReady
      };
    }

    function renderFrameObject(frame) {
      if (!currentDef || !currentCtx) return;
      g.save();
      g.setTransform(1, 0, 0, 1, 0, 0);
      g.clearRect(0, 0, canvas.width, canvas.height);
      g.restore();
      g.setTransform(size.dpr, 0, 0, size.dpr, 0, 0);

      if (synthesizedMinimal) {
        // Synthesized minimal: static hold at gateAt with opacity fade-in
        var alpha = 1;
        if (frame.phase === 'build' || frame.phase === 'intro') {
          alpha = global.AGSplashLib.ease.outCubic(global.AGSplashLib.clamp01(frame.t / Math.max(1, runtimeTimings.minimalInMs)));
        }
        var holdFrame = Object.assign({}, frame, {
          t: currentTimeline.gateAt,
          phase: 'hold',
          phaseT: currentTimeline.holdMinMs,
          phaseP: 1,
          exitP: 0,
          breath: 0,
          mode: currentCtx.config.mode
        });
        g.save();
        g.globalAlpha = alpha;
        if (animRoot) animRoot.style.opacity = String(alpha);
        currentDef.render(holdFrame, currentCtx);
        g.restore();
      } else {
        if (animRoot) animRoot.style.opacity = '1';
        currentDef.render(frame, currentCtx);
      }
    }

    function loadAndStart(spec, modeToUse, isFallback) {
      if (rafId) { cancelAnimationFrame(rafId); rafId = null; }
      cleanupCurrentAnimation();
      var generation = ++loadGeneration;
      currentSpec = spec;
      firstFramePosted = false;
      buttonOnly = false;
      if (!isDevHarness && skipHint) skipHint.disabled = true;
      if (!isDevHarness) postHost({ type: 'animation-loading', id: spec.id, fallback: Boolean(isFallback) });
      blackFallbackMode = false;

      var animId = spec.id;
      var manifest = spec.manifest || {};
      var baseUrl = spec.baseUrl || '';
      var entry = spec.entry || manifest.entry || 'animation.js';

      function loadAllResources() {
        var tasks = [];
        if (Array.isArray(manifest.styles) && baseUrl) {
          for (var i = 0; i < manifest.styles.length; i++) {
            (function (st) {
              tasks.push(loadStyleTag(baseUrl.replace(/\/+$/, '') + '/' + st.replace(/^\/+/, '')).then(function (el) {
                if (generation === loadGeneration) loadedStyles.push(el);
                else el.remove();
              }));
            })(manifest.styles[i]);
          }
        }
        var existingDef = global.AGSplash._getRegistered(animId);
        if (!existingDef || isDevHarness) {
          if (baseUrl) {
            global.AGSplash._clearRegistered(animId);
            var url = baseUrl.replace(/\/+$/, '') + '/' + entry.replace(/^\/+/, '');
            if (isDevHarness) url += (url.indexOf('?') >= 0 ? '&' : '?') + '_v=' + Date.now();
            tasks.push(loadScriptTag(url));
          }
        }
        return Promise.all(tasks);
      }

      loadAllResources().then(function () {
        if (generation !== loadGeneration) return;
        var def = global.AGSplash._getRegistered(animId);
        if (!def) {
          throw new Error('Animation script did not call AGSplash.register with id="' + animId + '"');
        }
        currentDef = def;

        var computed = computeEffectiveTimeline(def, spec.timings || {}, modeToUse, runtimeTimings, manifest);
        currentTimeline = computed.timeline;
        synthesizedMinimal = computed.synthesizedMinimal;
        currentMode = synthesizedMinimal ? 'minimal' : computed.actualMode;

        var manifestFadeStart = (manifest.exit && typeof manifest.exit.fadeStartAt === 'number') ? manifest.exit.fadeStartAt : 0.64;
        fadeStartAt = (currentMode === 'minimal') ? 0 : global.AGSplashLib.clamp01(manifestFadeStart);

        buttonOnly = Boolean(manifest.ui && manifest.ui.skipBehavior === 'buttonOnly');
        if (skipHint && isDevHarness) skipHint.style.display = 'none';

        resize();

        currentCtx = {
          root: animRoot,
          canvas: canvas,
          g: g,
          size: contextSize,
          config: {
            mode: computed.actualMode,
            theme: theme,
            bloomColor: bloomColor,
            reducedMotion: reducedMotion,
            params: spec.params || {},
            timings: spec.timings || {},
            playbackRate: playbackRate
          },
          locale: locale,
          t: translate,
          assets: createAssetsHelper(baseUrl),
          lib: lib,
          log: function (level, msg) {
            if (!isDevHarness) {
              postHost({ type: 'log', level: level || 'info', animationId: animId, message: String(msg) });
            } else if (typeof opts.onLog === 'function') {
              opts.onLog(level || 'info', '[' + animId + '] ' + String(msg));
            }
          }
        };

        var preloadTimeoutMs = (manifest.preload && typeof manifest.preload.timeoutMs === 'number')
          ? Math.max(100, Math.min(2000, manifest.preload.timeoutMs))
          : 800;

        var preloadPromise;
        if (typeof def.preload === 'function') {
          preloadPromise = new Promise(function (resolve, reject) {
            var settled = false;
            var timer = setTimeout(function () {
              if (!settled) {
                settled = true;
                reject(new Error('preload timed out after ' + preloadTimeoutMs + 'ms'));
              }
            }, preloadTimeoutMs);
            Promise.resolve().then(function () {
              if (generation === loadGeneration) return def.preload(currentCtx);
            }).then(function () {
              if (!settled) { settled = true; clearTimeout(timer); resolve(); }
            }, function (err) {
              if (!settled) { settled = true; clearTimeout(timer); reject(err); }
            });
          });
        } else {
          preloadPromise = Promise.resolve();
        }

        return preloadPromise.then(function () {
          if (generation !== loadGeneration) return;
          try {
            if (typeof def.mount === 'function') def.mount(currentCtx);
          } catch (mErr) {
            mErr._stage = 'mount';
            throw mErr;
          }
        }, function (pErr) {
          pErr._stage = 'preload';
          throw pErr;
        });
      }).then(function () {
        if (generation !== loadGeneration) return;
        // Initialize playback state (preserving appReady on fallback per SPEC §3.5)
        clockMs = 0;
        timelineT = (currentMode === 'compact') ? currentTimeline.buildStart : 0;
        phase = (currentMode === 'compact' || currentTimeline.introMs <= 0) ? 'build' : 'intro';
        phaseT = 0;
        waitMs = 0;
        exitP = 0;
        exitStartBreath = 0;
        exitStartNotified = false;
        fadeRequested = false;
        finished = false;
        skipping = false;
        browserFadeActive = false;
        lastNow = null;
        avgRenderMs = 0;
        maxRenderMs = 0;
        fpsAccum = 0;
        fpsFrames = 0;

        if (overlay) {
          overlay.style.opacity = '1';
          overlay.style.pointerEvents = 'auto';
        }
        if (replayBtn) replayBtn.style.display = 'none';

        if (!isDevHarness) {
          postHost({
            type: 'animation',
            id: animId,
            fallback: Boolean(isFallback),
            fallbackReason: isFallback ? fallbackReason : ''
          });
          postHost({ type: 'phase', name: phase, t: Math.round(timelineT) });
        }
        if (typeof opts.onLoaded === 'function') {
          opts.onLoaded({ id: animId, timeline: currentTimeline, mode: currentMode, def: currentDef, ctx: currentCtx });
        }

        if (!paused) {
          rafId = requestAnimationFrame(tick);
        } else {
          renderAtTime(timelineT, 0, false);
        }
      }).catch(function (err) {
        if (generation !== loadGeneration) return;
        var stage = (err && err._stage) ? err._stage : 'load';
        triggerFallback(stage, err);
      });
    }

    function updateDebugHud(renderStartMs) {
      var renderMs = performance.now() - renderStartMs;
      avgRenderMs = avgRenderMs === 0 ? renderMs : (avgRenderMs * 0.9 + renderMs * 0.1);
      if (renderMs > maxRenderMs) maxRenderMs = renderMs;
      if (typeof opts.onMetrics === 'function') {
        opts.onMetrics({ fps: currentFps, lastFrameMs: renderMs, avgFrameMs: avgRenderMs, maxFrameMs: maxRenderMs, phase: phase, t: timelineT, waitMs: waitMs, exitP: exitP });
      }
      if (!debugEl || !showDebugOverlay || isDevHarness) return;
      debugEl.textContent =
        'Anim: ' + (currentSpec ? currentSpec.id : 'none') + (isFallbackActive ? ' (FALLBACK)' : '') + '\n' +
        'Phase: ' + phase + ' | Mode: ' + currentMode + ' | Theme: ' + theme + '\n' +
        'FPS: ' + currentFps.toFixed(0) + ' | Frame: ' + avgRenderMs.toFixed(2) + 'ms (max ' + maxRenderMs.toFixed(2) + 'ms)\n' +
        'Ready: ' + (appReady ? 'YES' : 'WAIT') + ' | t: ' + Math.round(timelineT) + 'ms | ' + size.width + 'x' + size.height + '@' + size.dpr + 'x';
    }

    function tick(now) {
      if (finished || paused) return;
      var renderStartMs = performance.now();

      if (lastNow === null) lastNow = now;
      var rawDt = Math.max(0, now - lastNow);
      var dt = Math.min(rawDt, 100);
      lastNow = now;

      fpsAccum += rawDt;
      fpsFrames++;
      if (fpsAccum >= 250) {
        currentFps = (fpsFrames * 1000) / fpsAccum;
        fpsAccum = 0;
        fpsFrames = 0;
      }

      if (browserFadeActive) {
        var fp = global.AGSplashLib.clamp01((now - browserFadeStart) / Math.max(1, browserFadeDuration));
        var eased = (browserFadeEasing === 'linear') ? fp : global.AGSplashLib.ease.outCubic(fp);
        if (overlay) overlay.style.opacity = String(1 - eased);
        if (fp >= 1) {
          browserFadeActive = false;
          finishSplash(exitReason);
          return;
        }
      }

      if (skipping) {
        updateDebugHud(renderStartMs);
        rafId = requestAnimationFrame(tick);
        return;
      }

      if (blackFallbackMode) {
        if (appReady || !waitForApp) {
          requestFade(runtimeTimings.minimalOutMs / playbackRate, 'easeOutCubic');
          if (hasNativeHost) finishSplash(exitReason);
        }
        updateDebugHud(renderStartMs);
        if (!finished) rafId = requestAnimationFrame(tick);
        return;
      }

      var scaledDt = dt * playbackRate;
      clockMs += scaledDt;

      var tl = currentTimeline;
      var breath = 0;
      var phaseP = 0;
      var wallFadeMs = null;

      if (phase !== 'wait' && phase !== 'exit') {
        timelineT += scaledDt;
        if (timelineT < tl.buildStart) {
          setPhase('intro');
          phaseT = timelineT;
          phaseP = tl.introMs > 0 ? global.AGSplashLib.clamp01(phaseT / tl.introMs) : 1;
        } else if (timelineT < tl.holdStart) {
          setPhase('build');
          phaseT = timelineT - tl.buildStart;
          phaseP = tl.buildMs > 0 ? global.AGSplashLib.clamp01(phaseT / tl.buildMs) : 1;
        } else if (timelineT < tl.gateAt) {
          setPhase('hold');
          phaseT = timelineT - tl.holdStart;
          phaseP = tl.holdMinMs > 0 ? global.AGSplashLib.clamp01(phaseT / tl.holdMinMs) : 1;
        } else {
          timelineT = tl.gateAt;
          if (!appReady && waitForApp) {
            setPhase('wait');
            waitMs = 0;
            phaseT = 0;
            phaseP = 0;
          } else {
            exitStartBreath = 0;
            setPhase('exit');
            phaseT = 0;
            exitP = 0;
            phaseP = 0;
          }
        }
      } else if (phase === 'wait') {
        waitMs += scaledDt;
        phaseT = waitMs;
        phaseP = 0;
        timelineT = tl.gateAt;
        if (currentMode !== 'minimal') {
          breath = Math.sin((waitMs / Math.max(200, runtimeTimings.breathPeriodMs)) * Math.PI * 2);
        }
        if (appReady) {
          exitStartBreath = breath;
          setPhase('exit');
          phaseT = 0;
          exitP = 0;
          phaseP = 0;
        }
      }

      if (phase === 'exit') {
        phaseT += scaledDt;
        exitP = global.AGSplashLib.clamp01(phaseT / Math.max(1, tl.exitMs));
        phaseP = exitP;
        timelineT = tl.gateAt + phaseT;
        if (currentMode !== 'minimal') {
          var decay = 1 - global.AGSplashLib.ease.outCubic(global.AGSplashLib.clamp01(phaseT / 150));
          breath = exitStartBreath * decay;
        }
        if (skipHint) {
          skipHint.style.opacity = String(1 - global.AGSplashLib.ease.outCubic(global.AGSplashLib.clamp01(exitP / 0.22)));
        }
        if (exitP >= fadeStartAt) {
          var remainRatio = Math.max(0.01, 1 - fadeStartAt);
          wallFadeMs = (tl.exitMs * remainRatio) / playbackRate;
        }
      }

      var frame = buildFrame(timelineT, clockMs, scaledDt, phase, phaseT, phaseP, exitP, waitMs, breath);
      var drawingStarted = performance.now();
      try {
        renderFrameObject(frame);
      } catch (rErr) {
        triggerFallback(phase === 'exit' ? 'exit' : 'render', rErr);
        return;
      }

      if (!firstFramePosted && !isDevHarness) {
        firstFramePosted = true;
        postHost({ type: 'first-frame', animationId: currentSpec.id, mode: currentMode,
          renderMs: performance.now() - drawingStarted, skipBehavior: buttonOnly ? 'buttonOnly' : 'anywhere' });
        if (skipHint && phase !== 'exit' && !exitStartNotified) {
          var ui = currentSpec.manifest && currentSpec.manifest.ui;
          skipHint.textContent = /^zh/i.test(locale) ? '跳过' : 'Skip';
          skipHint.style.display = buttonOnly || !(ui && ui.showSkipHint === false) ? 'block' : 'none';
          skipHint.style.opacity = '1';
          skipHint.disabled = false;
        }
      }
      if (wallFadeMs !== null) requestFade(wallFadeMs, 'easeOutCubic');
      updateDebugHud(renderStartMs);

      if (phase === 'exit' && exitP >= 1 && !browserFadeActive) {
        if (isDevHarness) {
          paused = true;
          if (typeof opts.onComplete === 'function') opts.onComplete();
          return;
        }
        finishSplash(exitReason);
        return;
      }

      rafId = requestAnimationFrame(tick);
    }

    function renderAtTime(tPos, waitDurMs, forceAppReady) {
      if (!currentTimeline || !currentDef) return;
      var tl = currentTimeline;
      var totalWait = Math.max(0, Number(waitDurMs) || 0);
      var t = Math.max(0, Number(tPos) || 0);
      var ph, phT, phP, exP = 0, wMs = 0, br = 0, frameT = t;

      if (t < tl.buildStart) {
        ph = 'intro'; phT = t; phP = tl.introMs > 0 ? t / tl.introMs : 1;
      } else if (t < tl.holdStart) {
        ph = 'build'; phT = t - tl.buildStart; phP = tl.buildMs > 0 ? phT / tl.buildMs : 1;
      } else if (t < tl.gateAt) {
        ph = 'hold'; phT = t - tl.holdStart; phP = tl.holdMinMs > 0 ? phT / tl.holdMinMs : 1;
      } else if (t < tl.gateAt + totalWait) {
        ph = 'wait'; wMs = t - tl.gateAt; phT = wMs; phP = 0; frameT = tl.gateAt;
        if (currentMode !== 'minimal') br = Math.sin((wMs / Math.max(200, runtimeTimings.breathPeriodMs)) * Math.PI * 2);
      } else {
        ph = 'exit'; wMs = totalWait; phT = t - (tl.gateAt + totalWait);
        exP = global.AGSplashLib.clamp01(phT / Math.max(1, tl.exitMs));
        phP = exP; frameT = tl.gateAt + phT;
        if (currentMode !== 'minimal' && totalWait > 0) {
          var startB = Math.sin((totalWait / Math.max(200, runtimeTimings.breathPeriodMs)) * Math.PI * 2);
          br = startB * (1 - global.AGSplashLib.ease.outCubic(global.AGSplashLib.clamp01(phT / 150)));
        }
      }

      phase = ph;
      timelineT = frameT;
      waitMs = wMs;
      exitP = exP;
      clockMs = t;
      appReady = Boolean(forceAppReady || ph === 'exit');

      var frame = buildFrame(frameT, t, 16.67, ph, phT, phP, exP, wMs, br);
      renderFrameObject(frame);
      return frame;
    }

    // Bind events in production mode
    if (!isDevHarness) {
      var handleViewportResize = function () {
        resize();
        if (firstFramePosted && currentDef && currentCtx && !finished) {
          var br = (phase === 'wait')
            ? Math.sin((waitMs / Math.max(200, runtimeTimings.breathPeriodMs)) * Math.PI * 2)
            : 0;
          var frame = buildFrame(timelineT, clockMs, 16.67, phase, phaseT, 0, exitP, waitMs, br);
          try { renderFrameObject(frame); }
          catch (err) { triggerFallback('render', err); }
        }
      };
      global.addEventListener('resize', handleViewportResize);
      if (typeof global.ResizeObserver === 'function' && overlay) {
        try {
          var ro = new global.ResizeObserver(function () { handleViewportResize(); });
          ro.observe(overlay);
        } catch (_) {}
      }
      global.addEventListener('keydown', function (e) {
        if (hasNativeHost && e.key === 'Tab' && !e.altKey && !e.ctrlKey && !e.metaKey &&
            skipHint && !skipHint.disabled && skipHint.style.display !== 'none' && e.target !== skipHint) {
          // Embedded WebKit may omit buttons from its default Tab order.
          e.preventDefault();
          skipHint.focus({ preventScroll: true });
          return;
        }
        if (e.key === 'Escape' || (e.key === ' ' && e.target !== skipHint && !(firstFramePosted && buttonOnly))) {
          e.preventDefault();
          triggerSkip();
        }
      });
      if (skipHint) skipHint.addEventListener('click', function (e) {
        e.stopPropagation();
        triggerSkip();
      });
      if (overlay) overlay.addEventListener('click', function () {
        if (!firstFramePosted || !buttonOnly) triggerSkip();
      });
      if (replayBtn) {
        replayBtn.addEventListener('click', function () {
          if (injected.resolvedAnimation) loadAndStart(injected.resolvedAnimation, currentMode, false);
        });
      }
      global.__agSplash = { receive: handleIncomingMessage };
      global.__agTriggerSkip = triggerSkip;
      if (hasWebView2 && typeof global.chrome.webview.addEventListener === 'function') {
        global.chrome.webview.addEventListener('message', function (ev) {
          handleIncomingMessage(ev ? ev.data : null);
        });
      }
      global.addEventListener('error', function (ev) {
        if (finished || blackFallbackMode || !currentSpec || !currentSpec.baseUrl || !ev.filename) return;
        var packageBase = currentSpec.baseUrl.replace(/\/+$/, '') + '/';
        if (ev.filename.indexOf(packageBase) === 0) {
          triggerFallback('load', ev.error || new Error(ev.message || 'Script error'));
        }
      });
    }

    return {
      loadAndStart: loadAndStart,
      resize: resize,
      renderAtTime: renderAtTime,
      renderFrameObject: renderFrameObject,
      buildFrame: buildFrame,
      triggerSkip: triggerSkip,
      handleIncomingMessage: handleIncomingMessage,
      setAppReady: function (val) { appReady = Boolean(val); },
      setPaused: function (val) {
        paused = Boolean(val);
        if (paused && rafId) { cancelAnimationFrame(rafId); rafId = null; }
        else if (!paused && !finished && !rafId) { lastNow = null; rafId = requestAnimationFrame(tick); }
      },
      setPlaybackRate: function (r) { playbackRate = Math.max(0.1, Number(r) || 1); },
      setTheme: function (th, lightHex, darkHex) {
        theme = (th === 'dark') ? 'dark' : 'light';
        var hex = (theme === 'dark') ? (darkHex || darkBloomHex) : (lightHex || lightBloomHex);
        var arr = global.AGSplashLib.hexToRgb(hex);
        bloomColor = { r: arr[0], g: arr[1], b: arr[2], hex: hex };
        if (currentCtx) {
          currentCtx.config.theme = theme;
          currentCtx.config.bloomColor = bloomColor;
        }
      },
      getState: function () {
        return {
          timeline: currentTimeline,
          mode: currentMode,
          theme: theme,
          bloomColor: bloomColor,
          phase: phase,
          t: timelineT,
          clock: clockMs,
          waitMs: waitMs,
          exitP: exitP,
          def: currentDef,
          ctx: currentCtx,
          canvas: canvas,
          size: size
        };
      },
      postReady: function () {
        if (!isDevHarness) postHost({ type: 'ready', version: appVersion });
      }
    };
  }

  global.AGSplashRuntime = {
    create: createRuntime
  };

  // Auto-boot when loaded inside host.html (non-dev)
  if (!global.__AG_SPLASH_DEV_HARNESS__) {
    global.addEventListener('DOMContentLoaded', function () {
      var injected = (global.__AG_SPLASH_CONFIG__ && typeof global.__AG_SPLASH_CONFIG__ === 'object')
        ? global.__AG_SPLASH_CONFIG__ : {};
      var rt = createRuntime({ config: injected, devHarness: false });
      rt.postReady();
      var spec = injected.resolvedAnimation || injected.fallbackAnimation;
      if (spec) {
        rt.loadAndStart(spec, injected.resolvedPlayMode || 'full', false);
      }
    });
  }
})(window);
