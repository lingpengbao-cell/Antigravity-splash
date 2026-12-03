(function () {
  'use strict';

  var HELLO_PATH_D = [
    'M 66 44',
    'C 58 88, 50 132, 42 170',
    'C 42 150, 56 112, 82 105',
    'C 108 98, 130 94, 140 74',
    'C 148 56, 150 40, 142 40',
    'C 134 40, 124 82, 112 156',
    'C 108 174, 126 176, 150 152',
    'C 176 126, 204 112, 204 96',
    'C 204 82, 184 80, 170 96',
    'C 154 114, 154 152, 176 164',
    'C 198 176, 224 156, 242 126',
    'C 268 88, 290 50, 286 34',
    'C 282 22, 264 28, 254 64',
    'C 242 106, 236 154, 256 166',
    'C 276 176, 302 156, 322 126',
    'C 348 88, 370 50, 366 34',
    'C 362 22, 344 28, 334 64',
    'C 322 106, 316 154, 336 166',
    'C 358 178, 390 156, 412 116',
    'C 428 88, 460 84, 468 106',
    'C 476 132, 452 168, 424 166',
    'C 400 164, 398 122, 420 98',
    'C 438 80, 466 100, 502 96'
  ].join(' ');

  function trailInEase(t) { return 0.27 * t * t * t - 0.82 * t * t + 1.55 * t; }
  function starTraceEase(t) { return 1 - Math.pow(1 - t, 1.9); }
  function trailRetractEase(t) { return Math.pow(t, 2.1); }

  function subQuad(p0, p1, p2, u) {
    var q0 = { x: p0.x + (p1.x - p0.x) * u, y: p0.y + (p1.y - p0.y) * u };
    var q1 = { x: p1.x + (p2.x - p1.x) * u, y: p1.y + (p2.y - p1.y) * u };
    var r0 = { x: q0.x + (q1.x - q0.x) * u, y: q0.y + (q1.y - q0.y) * u };
    return { cp: q0, end: r0 };
  }

  function traceFullStarPath(targetCtx, cx, cy, R) {
    targetCtx.beginPath();
    targetCtx.moveTo(cx, cy - R);
    targetCtx.quadraticCurveTo(cx, cy, cx + R, cy);
    targetCtx.quadraticCurveTo(cx, cy, cx, cy + R);
    targetCtx.quadraticCurveTo(cx, cy, cx - R, cy);
    targetCtx.quadraticCurveTo(cx, cy, cx, cy - R);
    targetCtx.closePath();
  }

  function getTimingStamps(tm) {
    var helloDrawMs = tm.helloDrawMs !== undefined ? tm.helloDrawMs : 1200;
    var helloHoldMs = tm.helloHoldMs !== undefined ? tm.helloHoldMs : 400;
    var helloFadeMs = tm.helloFadeMs !== undefined ? tm.helloFadeMs : 360;
    var trailsOverlapMs = tm.trailsOverlapMs !== undefined ? tm.trailsOverlapMs : 200;
    var trailsInMs = tm.trailsInMs !== undefined ? tm.trailsInMs : 560;
    var starTraceMs = tm.starTraceMs !== undefined ? tm.starTraceMs : 520;
    var retractOverlapMs = tm.retractOverlapMs !== undefined ? tm.retractOverlapMs : 100;
    var starColorRetractMs = tm.starColorRetractMs !== undefined ? tm.starColorRetractMs : 640;
    var starHoldMinMs = tm.starHoldMinMs !== undefined ? tm.starHoldMinMs : 300;
    var exitMs = tm.exitMs !== undefined ? tm.exitMs : 800;

    var tHelloDrawEnd = helloDrawMs;
    var tHelloFadeStart = tHelloDrawEnd + helloHoldMs;
    var tHelloFadeEnd = tHelloFadeStart + helloFadeMs;
    var tTrailsInStart = Math.max(0, tHelloFadeEnd - trailsOverlapMs);
    var tTrailsInEnd = tTrailsInStart + trailsInMs;
    var tStarTraceEnd = tTrailsInEnd + starTraceMs;
    var tRetractStart = Math.max(tTrailsInStart, tStarTraceEnd - retractOverlapMs);
    var tColorRetractEnd = tStarTraceEnd + starColorRetractMs;

    return {
      helloDrawMs: helloDrawMs,
      helloHoldMs: helloHoldMs,
      helloFadeMs: helloFadeMs,
      trailsInMs: trailsInMs,
      starTraceMs: starTraceMs,
      retractOverlapMs: retractOverlapMs,
      starColorRetractMs: starColorRetractMs,
      starHoldMinMs: starHoldMinMs,
      exitMs: exitMs,
      tHelloDrawEnd: tHelloDrawEnd,
      tHelloFadeStart: tHelloFadeStart,
      tHelloFadeEnd: tHelloFadeEnd,
      tTrailsInStart: tTrailsInStart,
      tTrailsInEnd: tTrailsInEnd,
      tStarTraceEnd: tStarTraceEnd,
      tRetractStart: tRetractStart,
      tColorRetractEnd: tColorRetractEnd
    };
  }

  AGSplash.register({
    id: 'gemini-hello',

    computeTimeline: function (tm, mode, rt) {
      if (mode === 'minimal') {
        return {
          introMs: 0,
          buildMs: rt.minimalInMs,
          holdMinMs: 0,
          exitMs: rt.minimalOutMs
        };
      }
      var s = getTimingStamps(tm || {});
      return {
        introMs: s.tTrailsInStart,
        buildMs: Math.max(1, s.tColorRetractEnd - s.tTrailsInStart),
        holdMinMs: s.starHoldMinMs,
        exitMs: s.exitMs
      };
    },

    mount: function (ctx) {
      this.palette = ctx.lib.color.googlePalette();
      this.coreLayer = ctx.lib.createLayer({ scale: 1 });
      this.glowLayer = ctx.lib.createLayer({ scale: 0.5 });
      this.stamps = getTimingStamps(ctx.config.timings || {});

      var wrap = document.createElement('div');
      wrap.style.cssText = 'position:absolute;inset:0;display:none;align-items:center;justify-content:center;pointer-events:none;will-change:opacity,transform;';
      wrap.innerHTML =
        '<svg viewBox="0 0 540 205" fill="none" xmlns="http://www.w3.org/2000/svg" style="height:25vh;width:auto;max-width:82vw;overflow:visible;">' +
        '  <defs>' +
        '    <linearGradient id="ag-hello-grad" x1="0%" y1="0%" x2="100%" y2="0%">' +
        '      <stop id="ag-stop-0" offset="0%" stop-color="#4285F4" />' +
        '      <stop id="ag-stop-1" offset="33%" stop-color="#EA4335" />' +
        '      <stop id="ag-stop-2" offset="66%" stop-color="#FBBC05" />' +
        '      <stop id="ag-stop-3" offset="100%" stop-color="#34A853" />' +
        '    </linearGradient>' +
        '    <filter id="ag-soft-halo" x="-35%" y="-35%" width="170%" height="170%">' +
        '      <feGaussianBlur in="SourceGraphic" stdDeviation="14" result="outerGlow" />' +
        '      <feGaussianBlur in="SourceGraphic" stdDeviation="5.5" result="midGlow" />' +
        '      <feGaussianBlur in="SourceGraphic" stdDeviation="1.6" result="softCore" />' +
        '      <feMerge><feMergeNode in="outerGlow" /><feMergeNode in="midGlow" /><feMergeNode in="softCore" /></feMerge>' +
        '    </filter>' +
        '    <filter id="ag-tip-glow" x="-100%" y="-100%" width="300%" height="300%">' +
        '      <feGaussianBlur in="SourceGraphic" stdDeviation="5" result="tipBlur" />' +
        '      <feMerge><feMergeNode in="tipBlur" /><feMergeNode in="SourceGraphic" /></feMerge>' +
        '    </filter>' +
        '  </defs>' +
        '  <path id="ag-hello-halo-path" d="' + HELLO_PATH_D + '" stroke="url(#ag-hello-grad)" stroke-width="15" stroke-linecap="round" stroke-linejoin="round" opacity="0.45" filter="url(#ag-soft-halo)" />' +
        '  <path id="ag-hello-path" d="' + HELLO_PATH_D + '" stroke="url(#ag-hello-grad)" stroke-width="10.5" stroke-linecap="round" stroke-linejoin="round" filter="url(#ag-soft-halo)" />' +
        '  <circle id="ag-pen-tip" r="6" fill="#ffffff" opacity="0" filter="url(#ag-tip-glow)" />' +
        '</svg>';
      ctx.root.appendChild(wrap);

      this.helloWrap = wrap;
      this.helloHaloPath = wrap.querySelector('#ag-hello-halo-path');
      this.helloPath = wrap.querySelector('#ag-hello-path');
      this.penTip = wrap.querySelector('#ag-pen-tip');
      this.stops = [
        wrap.querySelector('#ag-stop-0'),
        wrap.querySelector('#ag-stop-1'),
        wrap.querySelector('#ag-stop-2'),
        wrap.querySelector('#ag-stop-3')
      ];
      this.pathLen = this.helloPath.getTotalLength();
      this.helloPath.style.strokeDasharray = String(this.pathLen);
      this.helloHaloPath.style.strokeDasharray = String(this.pathLen);
    },

    render: function (f, ctx) {
      var g = ctx.g;
      var lib = ctx.lib;
      var ease = lib.ease;
      var C = lib.color;
      var pal = this.palette;
      var s = this.stamps;
      var W = f.width;
      var H = f.height;
      var dpr = f.dpr;
      var cx = W / 2;
      var cy = H / 2;
      var R = Math.min(W, H) * 0.175;
      var basePhase = f.clock * 0.00055;
      var isDark = (f.theme === 'dark');

      function sampleCss(phase, whitenAmt) {
        var rgb = C.sampleCycle(pal, phase);
        if (whitenAmt > 0) rgb = C.whiten(rgb, whitenAmt);
        return 'rgb(' + rgb[0] + ',' + rgb[1] + ',' + rgb[2] + ')';
      }

      // === Minimal mode ===
      if (f.mode === 'minimal') {
        this.helloWrap.style.display = 'none';
        var starAlpha = (f.phase === 'build' || f.phase === 'intro')
          ? ease.outCubic(lib.segment(f.t, 0, Math.max(1, f.timeline.buildMs)))
          : 1.0;

        g.save();
        traceFullStarPath(g, cx, cy, R);
        var mAngle = basePhase * Math.PI * 2;
        var mgx = Math.cos(mAngle) * R;
        var mgy = Math.sin(mAngle) * R;
        var mGrad = g.createLinearGradient(cx - mgx, cy - mgy, cx + mgx, cy + mgy);
        mGrad.addColorStop(0, sampleCss(basePhase, 0));
        mGrad.addColorStop(0.35, sampleCss(basePhase + 0.25, 0));
        mGrad.addColorStop(0.7, sampleCss(basePhase + 0.5, 0));
        mGrad.addColorStop(1, sampleCss(basePhase + 0.75, 0));
        g.globalAlpha = starAlpha;
        g.shadowColor = sampleCss(basePhase + 0.12, 0);
        g.shadowBlur = 24 * starAlpha;
        g.fillStyle = mGrad;
        g.fill();
        g.restore();
        return;
      }

      // === Full & Compact modes ===

      // 1. Hello SVG (only in full mode)
      if (f.mode === 'full' && f.t <= s.tHelloFadeEnd) {
        this.helloWrap.style.display = 'flex';
        for (var i = 0; i < 4; i++) {
          this.stops[i].setAttribute('stop-color', sampleCss(basePhase + i * 0.25, 0));
        }
        var drawProgress = lib.clamp01(f.t / Math.max(1, s.helloDrawMs));
        var easedDraw = ease.inOutCubic(drawProgress);
        var drawnLen = this.pathLen * easedDraw;
        var dashOffset = String(this.pathLen - drawnLen);
        this.helloPath.style.strokeDashoffset = dashOffset;
        this.helloHaloPath.style.strokeDashoffset = dashOffset;

        if (drawProgress > 0 && drawProgress < 0.995) {
          var pt = this.helloPath.getPointAtLength(drawnLen);
          this.penTip.setAttribute('cx', pt.x);
          this.penTip.setAttribute('cy', pt.y);
          var tipFade = lib.clamp01(drawProgress / 0.06) * lib.clamp01((0.995 - drawProgress) / 0.08);
          this.penTip.setAttribute('opacity', (0.84 * tipFade).toFixed(3));
        } else {
          this.penTip.setAttribute('opacity', '0');
        }

        if (f.t >= s.tHelloFadeStart) {
          var fadeP = lib.clamp01((f.t - s.tHelloFadeStart) / Math.max(1, s.helloFadeMs));
          this.helloWrap.style.opacity = String(1 - ease.inOutCubic(fadeP));
          this.helloWrap.style.transform = 'scale(' + (1 - fadeP * 0.025) + ')';
        } else {
          this.helloWrap.style.opacity = '1';
          this.helloWrap.style.transform = 'scale(1)';
        }
      } else {
        this.helloWrap.style.display = 'none';
        this.helloWrap.style.opacity = '0';
      }

      if (f.t < s.tTrailsInStart) return;

      // 2. Exit & breathing parameters
      var exitP = f.exitP;
      var breathGlowDelta = 0.22 * f.breath;
      var starScale = 1.0 + 0.03 * f.breath;
      var bloomP = 0;
      var starFillExitAlpha = 1.0;
      var starOutlineExitAlpha = 1.0;
      var starWhiten = 0;
      var frontVeilAlpha = 0;

      if (f.phase === 'exit') {
        starScale += Math.pow(exitP, 2.05) * 6.2;
        bloomP = ease.inOutCubic(lib.clamp01((exitP - 0.04) / 0.64));
        var maxWhiten = isDark ? 0.25 : 0.62;
        var maxVeil = isDark ? 0.10 : 0.30;
        starWhiten = ease.inOutCubic(lib.clamp01((exitP - 0.10) / 0.54)) * maxWhiten;
        starFillExitAlpha = 1 - ease.inOutCubic(lib.clamp01((exitP - 0.16) / 0.54));
        starOutlineExitAlpha = 1 - ease.outCubic(lib.clamp01((exitP - 0.04) / 0.48));
        var veilT = lib.clamp01((exitP - 0.22) / 0.48);
        frontVeilAlpha = Math.sin(veilT * Math.PI) * maxVeil;
      }

      var maxDiag = Math.hypot(cx, cy) * 1.35;

      // 3. Bloom background
      if (bloomP > 0.001) {
        var b = ctx.config.bloomColor;
        var br = b.r, bg = b.g, bb = b.b;
        g.save();
        if (bloomP >= 0.995) {
          g.fillStyle = 'rgb(' + br + ',' + bg + ',' + bb + ')';
          g.fillRect(0, 0, W, H);
        } else {
          var outerRadius = R * 0.45 + maxDiag * Math.pow(bloomP, 1.08);
          var bloomGrad = g.createRadialGradient(cx, cy, 0, cx, cy, outerRadius);
          var c0 = lib.clamp01(bloomP * 1.55);
          var c1 = lib.clamp01(bloomP * 1.22);
          var c2 = lib.clamp01(Math.max(0, (bloomP - 0.14) * 1.18));
          var c3 = lib.clamp01(Math.max(0, (bloomP - 0.52) / 0.48));
          if (isDark) {
            bloomGrad.addColorStop(0, 'rgba(' + br + ',' + bg + ',' + bb + ',' + c0 + ')');
            bloomGrad.addColorStop(0.36, 'rgba(' + br + ',' + bg + ',' + bb + ',' + c1 + ')');
            bloomGrad.addColorStop(0.72, 'rgba(' + Math.max(0, br - 8) + ',' + Math.max(0, bg - 8) + ',' + Math.max(0, bb - 6) + ',' + c2 + ')');
            bloomGrad.addColorStop(1, 'rgba(' + br + ',' + bg + ',' + bb + ',' + c3 + ')');
          } else {
            bloomGrad.addColorStop(0, 'rgba(' + br + ',' + bg + ',' + bb + ',' + c0 + ')');
            bloomGrad.addColorStop(0.36, 'rgba(' + Math.max(0, br - 2) + ',' + Math.max(0, bg - 1) + ',' + bb + ',' + c1 + ')');
            bloomGrad.addColorStop(0.72, 'rgba(' + Math.max(0, br - 9) + ',' + Math.max(0, bg - 5) + ',' + bb + ',' + c2 + ')');
            bloomGrad.addColorStop(1, 'rgba(' + br + ',' + bg + ',' + bb + ',' + c3 + ')');
          }
          g.fillStyle = bloomGrad;
          g.fillRect(0, 0, W, H);
        }
        g.restore();
      }

      var edges = [{ x: cx, y: 0 }, { x: W, y: cy }, { x: cx, y: H }, { x: 0, y: cy }];
      var tips = [{ x: cx, y: cy - R }, { x: cx + R, y: cy }, { x: cx, y: cy + R }, { x: cx - R, y: cy }];
      var center = { x: cx, y: cy };

      var trailsInP = lib.clamp01((f.t - s.tTrailsInStart) / Math.max(1, s.trailsInMs));
      var starTraceP = lib.clamp01((f.t - s.tTrailsInEnd) / Math.max(1, s.starTraceMs));
      var retractTotalMs = Math.max(1, s.starColorRetractMs + s.retractOverlapMs);
      var retractP = lib.clamp01((f.t - s.tRetractStart) / retractTotalMs);
      var colorP = lib.clamp01((f.t - s.tStarTraceEnd) / Math.max(1, s.starColorRetractMs));

      var inEase = trailInEase(trailsInP);
      var retractEase = trailRetractEase(retractP);
      var hasTrails = retractEase < 0.998 && starOutlineExitAlpha > 0.005;
      var hasStarOutline = starTraceP > 0 && starOutlineExitAlpha > 0.004;

      // 4A. Star color fill
      g.save();
      g.translate(cx, cy);
      g.scale(starScale, starScale);
      g.translate(-cx, -cy);

      if (colorP > 0 && starFillExitAlpha > 0.004) {
        var fillAlpha = ease.inOutCubic(colorP) * starFillExitAlpha;
        g.save();
        traceFullStarPath(g, cx, cy, R);
        var angle = basePhase * Math.PI * 2;
        var gx = Math.cos(angle) * R;
        var gy = Math.sin(angle) * R;
        var starGrad = g.createLinearGradient(cx - gx, cy - gy, cx + gx, cy + gy);
        starGrad.addColorStop(0, sampleCss(basePhase, starWhiten));
        starGrad.addColorStop(0.35, sampleCss(basePhase + 0.25, starWhiten));
        starGrad.addColorStop(0.7, sampleCss(basePhase + 0.5, starWhiten));
        starGrad.addColorStop(1, sampleCss(basePhase + 0.75, starWhiten));
        g.globalAlpha = fillAlpha;
        g.shadowColor = sampleCss(basePhase + 0.12, Math.min(1, starWhiten * (isDark ? 0.6 : 1.4)));
        var baseBlur = isDark
          ? (34 * (1 + breathGlowDelta) + exitP * 30)
          : (32 * (1 + breathGlowDelta) * (1 - bloomP * 0.55) + exitP * 18);
        g.shadowBlur = Math.min(64, Math.max(0, baseBlur) * fillAlpha);
        g.fillStyle = starGrad;
        g.fill();

        if (exitP > 0.04) {
          var corePeak = isDark ? 0.22 : 0.82;
          var coreAlpha = ease.inOutSine(lib.clamp01((exitP - 0.04) / 0.48)) * corePeak * starFillExitAlpha;
          var coreGrad = g.createRadialGradient(cx, cy, 0, cx, cy, R * 0.95);
          coreGrad.addColorStop(0, 'rgba(255,255,255,' + coreAlpha + ')');
          coreGrad.addColorStop(0.55, 'rgba(255,255,255,' + (coreAlpha * 0.42) + ')');
          coreGrad.addColorStop(1, 'rgba(255,255,255,0)');
          g.shadowBlur = 0;
          g.fillStyle = coreGrad;
          g.fill();
        }
        g.restore();
      }
      g.restore();

      // 4B. Downsampled 3-layer white halo pipeline
      var branchTips = [];
      if (hasTrails || hasStarOutline) {
        var coreBuf = this.coreLayer.canvas;
        var coreCtx = this.coreLayer.g;
        var glowBuf = this.glowLayer.canvas;
        var glowCtx = this.glowLayer.g;
        var GLOW_SCALE = this.glowLayer.scale;

        coreCtx.save();
        coreCtx.setTransform(1, 0, 0, 1, 0, 0);
        coreCtx.globalCompositeOperation = 'source-over';
        coreCtx.fillStyle = '#000000';
        coreCtx.fillRect(0, 0, coreBuf.width, coreBuf.height);

        coreCtx.setTransform(dpr, 0, 0, dpr, 0, 0);
        coreCtx.translate(cx, cy);
        coreCtx.scale(starScale, starScale);
        coreCtx.translate(-cx, -cy);
        coreCtx.lineCap = 'round';
        coreCtx.lineJoin = 'round';

        if (hasTrails) {
          coreCtx.globalCompositeOperation = 'source-over';
          for (var ti = 0; ti < 4; ti++) {
            var se = edges[ti], tp = tips[ti];
            var tailX = se.x + (tp.x - se.x) * retractEase;
            var tailY = se.y + (tp.y - se.y) * retractEase;
            var headX = se.x + (tp.x - se.x) * inEase;
            var headY = se.y + (tp.y - se.y) * inEase;
            var segLen = Math.hypot(headX - tailX, headY - tailY);
            if (segLen < 0.8) continue;
            var microTuck = retractEase > 0 ? lib.clamp01((segLen - 0.8) / 7.2) : 1;
            var trailAlpha = microTuck * starOutlineExitAlpha;
            if (trailAlpha <= 0.004) continue;
            var tGrad = coreCtx.createLinearGradient(tailX, tailY, headX, headY);
            tGrad.addColorStop(0, 'rgba(255,255,255,0)');
            tGrad.addColorStop(0.28, 'rgba(255,255,255,0.58)');
            tGrad.addColorStop(0.60, 'rgba(255,255,255,0.94)');
            tGrad.addColorStop(0.78, 'rgba(255,255,255,1)');
            tGrad.addColorStop(1, 'rgba(255,255,255,1)');
            coreCtx.save();
            coreCtx.globalAlpha = trailAlpha;
            coreCtx.lineWidth = 3.1;
            coreCtx.strokeStyle = tGrad;
            coreCtx.beginPath();
            coreCtx.moveTo(tailX, tailY);
            coreCtx.lineTo(headX, headY);
            coreCtx.stroke();
            coreCtx.restore();
          }
        }

        if (hasStarOutline) {
          coreCtx.globalCompositeOperation = hasTrails ? 'lighten' : 'source-over';
          var traceEaseVal = starTraceEase(starTraceP);
          var baseLineWidth = 3.1 / Math.sqrt(Math.max(0.5, starScale));
          coreCtx.save();
          coreCtx.globalAlpha = starOutlineExitAlpha;
          coreCtx.lineWidth = baseLineWidth;
          coreCtx.strokeStyle = '#ffffff';
          if (traceEaseVal < 0.9985) {
            var u = traceEaseVal * 0.5;
            coreCtx.beginPath();
            for (var si = 0; si < 4; si++) {
              var curr = tips[si];
              var next = tips[(si + 1) % 4];
              var prev = tips[(si + 3) % 4];
              var cw = subQuad(curr, center, next, u);
              var ccw = subQuad(curr, center, prev, u);
              coreCtx.moveTo(ccw.end.x, ccw.end.y);
              coreCtx.quadraticCurveTo(ccw.cp.x, ccw.cp.y, curr.x, curr.y);
              coreCtx.quadraticCurveTo(cw.cp.x, cw.cp.y, cw.end.x, cw.end.y);
              if (branchTips.length < 8) branchTips.push(cw.end, ccw.end);
            }
            coreCtx.stroke();
          } else {
            traceFullStarPath(coreCtx, cx, cy, R);
            coreCtx.stroke();
          }
          coreCtx.restore();
        }
        coreCtx.restore();

        var gw = glowBuf.width, gh = glowBuf.height;
        glowCtx.save();
        glowCtx.setTransform(1, 0, 0, 1, 0, 0);
        glowCtx.globalCompositeOperation = 'source-over';
        glowCtx.filter = 'none';
        glowCtx.fillStyle = '#000000';
        glowCtx.fillRect(0, 0, gw, gh);
        glowCtx.globalCompositeOperation = 'screen';
        glowCtx.filter = 'blur(' + (5.2 * dpr * GLOW_SCALE).toFixed(2) + 'px)';
        glowCtx.globalAlpha = 0.52;
        glowCtx.drawImage(coreBuf, 0, 0, gw, gh);
        glowCtx.filter = 'blur(' + (2.1 * dpr * GLOW_SCALE).toFixed(2) + 'px)';
        glowCtx.globalAlpha = 0.68;
        glowCtx.drawImage(coreBuf, 0, 0, gw, gh);
        glowCtx.restore();

        g.save();
        g.setTransform(1, 0, 0, 1, 0, 0);
        g.globalCompositeOperation = 'screen';
        g.filter = 'none';
        g.globalAlpha = 1.0;
        g.imageSmoothingEnabled = true;
        g.imageSmoothingQuality = 'high';
        g.drawImage(glowBuf, 0, 0, ctx.canvas.width, ctx.canvas.height);
        g.filter = 'blur(' + (1.25 * dpr).toFixed(2) + 'px)';
        g.globalAlpha = 0.94;
        g.drawImage(coreBuf, 0, 0);
        g.restore();
      }

      // 4C. Soft front sparks
      function drawSoftSpark(x, y, radius, alpha) {
        if (alpha <= 0.004 || radius <= 0.5) return;
        g.save();
        var grad = g.createRadialGradient(x, y, 0, x, y, radius);
        grad.addColorStop(0, 'rgba(255,255,255,' + alpha + ')');
        grad.addColorStop(0.32, 'rgba(255,255,255,' + (alpha * 0.62) + ')');
        grad.addColorStop(0.7, 'rgba(232,242,255,' + (alpha * 0.2) + ')');
        grad.addColorStop(1, 'rgba(255,255,255,0)');
        g.fillStyle = grad;
        g.beginPath();
        g.arc(x, y, radius, 0, Math.PI * 2);
        g.fill();
        g.restore();
      }

      g.save();
      g.translate(cx, cy);
      g.scale(starScale, starScale);
      g.translate(-cx, -cy);

      if (hasTrails && trailsInP > 0 && starTraceP < 0.14) {
        var enterAlpha = ease.outCubic(lib.clamp01(trailsInP / 0.14));
        var impactFade = 1 - ease.outCubic(lib.clamp01(starTraceP / 0.14));
        for (var j = 0; j < 4; j++) {
          var se2 = edges[j], tp2 = tips[j];
          drawSoftSpark(se2.x + (tp2.x - se2.x) * inEase, se2.y + (tp2.y - se2.y) * inEase, 9.5, 0.55 * enterAlpha * impactFade);
        }
      }

      if (hasStarOutline && starTraceP < 0.995 && branchTips.length > 0) {
        var traceEase2 = starTraceEase(starTraceP);
        var glintIn = ease.outCubic(lib.clamp01(starTraceP / 0.16));
        var glintOut = 1 - ease.inOutCubic(lib.clamp01((starTraceP - 0.68) / 0.32));
        var glintAlpha = 0.62 * glintIn * glintOut;
        var glintRadius = (8.8 - 2.8 * traceEase2) / Math.sqrt(Math.max(0.5, starScale));
        for (var k = 0; k < branchTips.length; k++) {
          drawSoftSpark(branchTips[k].x, branchTips[k].y, glintRadius, glintAlpha);
        }
      }
      g.restore();

      // 4D. Front veil
      if (frontVeilAlpha > 0.004) {
        g.save();
        g.fillStyle = 'rgba(255,255,255,' + frontVeilAlpha + ')';
        g.fillRect(0, 0, W, H);
        g.restore();
      }
    }
  });
})();
