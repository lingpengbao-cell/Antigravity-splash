(function () {
  'use strict';

  var TAU = Math.PI * 2;

  AGSplash.register({
    id: '{{ID}}',

    mount: function (ctx) {
      this.accentRgb = ctx.lib.color.hexToRgb(ctx.config.params.accent || '#4285F4');
    },

    render: function (f, ctx) {
      var g = ctx.g, lib = ctx.lib, ease = lib.ease, C = lib.color;
      var tl = f.timeline;
      var W = f.width, H = f.height, cx = W / 2, cy = H / 2;
      var unit = Math.min(W, H);
      var minimal = (f.mode === 'minimal');

      var introP = (f.mode === 'full')
        ? ease.outCubic(lib.segment(f.t, 0, Math.max(1, tl.introMs)))
        : 1;
      var buildP = minimal
        ? ease.outCubic(lib.segment(f.t, 0, Math.max(1, tl.buildMs)))
        : ease.outCubic(lib.segment(f.t, tl.buildStart, Math.max(1, tl.buildMs)));

      var r = unit * 0.09 * (minimal ? 1 : (0.4 + 0.6 * buildP)) * (1 + 0.03 * f.breath);
      if (f.phase === 'exit' && !minimal) {
        r *= 1 + Math.pow(f.exitP, 2.1) * 7;
      }

      var alpha = minimal ? buildP : (f.mode === 'full' ? introP : buildP);
      if (alpha > 0.002) {
        g.save();
        g.globalAlpha = alpha;
        g.fillStyle = C.rgba(this.accentRgb, 1);
        g.shadowColor = C.rgba(this.accentRgb, 0.85);
        g.shadowBlur = Math.min(40, r * 0.6);
        g.beginPath();
        g.arc(cx, cy, Math.max(1, r), 0, TAU);
        g.fill();
        g.restore();
      }

      if (f.phase === 'exit' && !minimal) {
        var cover = ease.inOutCubic(lib.segment(f.exitP, 0.12, 0.58));
        if (cover > 0) {
          var b = ctx.config.bloomColor, rgb = [b.r, b.g, b.b];
          g.save();
          g.fillStyle = C.rgba(rgb, cover);
          g.fillRect(0, 0, W, H);
          g.restore();
        }
      }
    }
  });
})();
