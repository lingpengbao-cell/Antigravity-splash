(function () {
  'use strict';

  var TAU = Math.PI * 2;

  AGSplash.register({
    id: 'pulse-dots',

    computeTimeline: function (tm, mode, rt) {
      if (mode === 'minimal') {
        return { introMs: 0, buildMs: rt.minimalInMs, holdMinMs: 0, exitMs: rt.minimalOutMs };
      }
      return {
        introMs: tm.introMs,
        buildMs: tm.convergeMs + tm.mergeMs,
        holdMinMs: tm.holdMinMs,
        exitMs: tm.exitMs
      };
    },

    mount: function (ctx) {
      this.palette = ctx.lib.color.googlePalette();
    },

    render: function (f, ctx) {
      var g = ctx.g, lib = ctx.lib, ease = lib.ease, C = lib.color;
      var p = ctx.config.params, tm = ctx.config.timings, tl = f.timeline;
      var W = f.width, H = f.height, cx = W / 2, cy = H / 2;
      var unit = Math.min(W, H);
      var ringR = unit * p.ringRadius;
      var dotR = unit * 0.022;
      var minimal = (f.mode === 'minimal');

      var appear = (f.mode === 'full')
        ? ease.outCubic(lib.segment(f.t, 0, tl.introMs))
        : ease.outCubic(lib.segment(f.t, tl.buildStart, 200));
      var converge = ease.inOutCubic(lib.segment(f.t, tl.buildStart, tm.convergeMs));
      var merge = ease.outCubic(lib.segment(f.t, tl.buildStart + tm.convergeMs, tm.mergeMs));

      var spin = f.clock * 0.001 * p.spinSpeed * TAU * 0.25;

      if (!minimal && merge < 1) {
        if (p.showRing) {
          g.save();
          g.globalAlpha = 0.18 * appear * (1 - converge);
          g.strokeStyle = '#ffffff';
          g.lineWidth = 1.5;
          g.beginPath();
          g.arc(cx, cy, ringR, 0, TAU);
          g.stroke();
          g.restore();
        }
        var r = ringR * (1 - converge * 0.82);
        for (var i = 0; i < 4; i++) {
          var a = spin + converge * TAU * 0.75 + i * TAU / 4;
          drawDot(g, C, cx + Math.cos(a) * r, cy + Math.sin(a) * r,
                  dotR * (1 + merge), this.palette[i], appear * (1 - merge));
        }
      }

      var orbAlpha = minimal ? ease.outCubic(lib.segment(f.t, 0, tl.buildMs)) : merge;
      if (orbAlpha > 0) {
        var orbR = ringR * 0.42 * (1 + 0.04 * f.breath);
        if (f.phase === 'exit' && !minimal) {
          orbR *= 1 + Math.pow(f.exitP, 2.2) * 9;
        }
        drawOrb(g, C, cx, cy, orbR, this.palette, f.clock, orbAlpha);
      }

      if (f.phase === 'exit' && !minimal) {
        var cover = ease.inOutCubic(lib.segment(f.exitP, 0.15, 0.6));
        if (cover > 0) {
          var b = ctx.config.bloomColor, rgb = [b.r, b.g, b.b];
          var grad = g.createRadialGradient(cx, cy, 0, cx, cy, Math.hypot(cx, cy));
          grad.addColorStop(0, C.rgba(rgb, cover));
          grad.addColorStop(1, C.rgba(rgb, cover * cover));
          g.fillStyle = grad;
          g.fillRect(0, 0, W, H);
        }
      }
    }
  });

  function drawDot(g, C, x, y, r, rgb, alpha) {
    if (alpha <= 0.002) return;
    var grad = g.createRadialGradient(x, y, 0, x, y, r * 3);
    grad.addColorStop(0, C.rgba(rgb, alpha));
    grad.addColorStop(0.35, C.rgba(rgb, alpha * 0.8));
    grad.addColorStop(1, C.rgba(rgb, 0));
    g.fillStyle = grad;
    g.beginPath();
    g.arc(x, y, r * 3, 0, TAU);
    g.fill();
  }

  function drawOrb(g, C, cx, cy, r, palette, clock, alpha) {
    var phase = clock * 0.00055;
    var a = phase * TAU;
    var gx = Math.cos(a) * r, gy = Math.sin(a) * r;
    var lg = g.createLinearGradient(cx - gx, cy - gy, cx + gx, cy + gy);
    for (var i = 0; i < 4; i++) {
      lg.addColorStop(i / 3, C.rgba(C.sampleCycle(palette, phase + i * 0.25), 1));
    }
    g.save();
    g.globalAlpha = alpha;
    g.shadowColor = C.rgba(C.sampleCycle(palette, phase + 0.12), 0.9);
    g.shadowBlur = Math.min(48, r * 0.8);
    g.fillStyle = lg;
    g.beginPath();
    g.arc(cx, cy, r, 0, TAU);
    g.fill();
    g.restore();
  }
})();
