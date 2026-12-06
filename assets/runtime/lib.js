(function (global) {
  'use strict';

  function clamp01(v) {
    return v < 0 ? 0 : (v > 1 ? 1 : v);
  }

  function clamp(v, min, max) {
    return v < min ? min : (v > max ? max : v);
  }

  function lerp(a, b, t) {
    return a + (b - a) * t;
  }

  function invLerp(a, b, v) {
    if (b === a) return 0;
    return clamp01((v - a) / (b - a));
  }

  function smoothstep(e0, e1, x) {
    var t = invLerp(e0, e1, x);
    return t * t * (3 - 2 * t);
  }

  function segment(x, start, dur) {
    if (dur <= 0) return x >= start ? 1 : 0;
    return clamp01((x - start) / dur);
  }

  var ease = {
    linear: function (t) { return t; },
    inQuad: function (t) { return t * t; },
    outQuad: function (t) { return 1 - (1 - t) * (1 - t); },
    inOutQuad: function (t) { return t < 0.5 ? 2 * t * t : 1 - Math.pow(-2 * t + 2, 2) / 2; },
    inCubic: function (t) { return t * t * t; },
    outCubic: function (t) { return 1 - Math.pow(1 - t, 3); },
    inOutCubic: function (t) { return t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2; },
    inOutSine: function (t) { return -(Math.cos(Math.PI * t) - 1) / 2; },
    outExpo: function (t) { return t >= 1 ? 1 : 1 - Math.pow(2, -10 * t); }
  };

  function random(seed) {
    var a = (seed >>> 0) || 1;
    return function () {
      a |= 0;
      a = (a + 0x6D2B79F5) | 0;
      var t = Math.imul(a ^ (a >>> 15), 1 | a);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }

  function googlePalette() {
    return [
      [66, 133, 244],
      [234, 67, 53],
      [251, 188, 5],
      [52, 168, 83]
    ];
  }

  function sampleCycle(palette, phase) {
    if (!palette || !palette.length) return [255, 255, 255];
    var p = ((phase % 1) + 1) % 1;
    var scaled = p * palette.length;
    var idx = Math.floor(scaled);
    var frac = scaled - idx;
    var c1 = palette[idx % palette.length];
    var c2 = palette[(idx + 1) % palette.length];
    return [
      Math.round(c1[0] + (c2[0] - c1[0]) * frac),
      Math.round(c1[1] + (c2[1] - c1[1]) * frac),
      Math.round(c1[2] + (c2[2] - c1[2]) * frac)
    ];
  }

  function mix(rgbA, rgbB, t) {
    var k = clamp01(t);
    return [
      Math.round(rgbA[0] + (rgbB[0] - rgbA[0]) * k),
      Math.round(rgbA[1] + (rgbB[1] - rgbA[1]) * k),
      Math.round(rgbA[2] + (rgbB[2] - rgbA[2]) * k)
    ];
  }

  function whiten(rgb, k) {
    var f = clamp01(k);
    return [
      Math.round(rgb[0] + (255 - rgb[0]) * f),
      Math.round(rgb[1] + (255 - rgb[1]) * f),
      Math.round(rgb[2] + (255 - rgb[2]) * f)
    ];
  }

  function rgba(rgb, alpha) {
    var a = alpha === undefined ? 1 : alpha;
    return 'rgba(' + Math.round(rgb[0]) + ',' + Math.round(rgb[1]) + ',' + Math.round(rgb[2]) + ',' + a + ')';
  }

  function hexToRgb(hex) {
    if (typeof hex !== 'string') return [255, 255, 255];
    var h = hex.trim();
    if (h.charAt(0) === '#') h = h.slice(1);
    if (h.length === 3) h = h[0] + h[0] + h[1] + h[1] + h[2] + h[2];
    if (h.length !== 6) return [255, 255, 255];
    var r = parseInt(h.slice(0, 2), 16);
    var g = parseInt(h.slice(2, 4), 16);
    var b = parseInt(h.slice(4, 6), 16);
    if (!isFinite(r) || !isFinite(g) || !isFinite(b)) return [255, 255, 255];
    return [r, g, b];
  }

  function createLib(getSize, layersList, onLayerAdded) {
    return {
      clamp01: clamp01,
      clamp: clamp,
      lerp: lerp,
      invLerp: invLerp,
      smoothstep: smoothstep,
      segment: segment,
      ease: ease,
      random: random,
      color: {
        googlePalette: googlePalette,
        sampleCycle: sampleCycle,
        mix: mix,
        whiten: whiten,
        rgba: rgba,
        hexToRgb: hexToRgb
      },
      createLayer: function (opts) {
        var scale = (opts && typeof opts.scale === 'number' && opts.scale > 0 && opts.scale <= 2) ? opts.scale : 1;
        var c = document.createElement('canvas');
        var g = c.getContext('2d');
        var layer = {
          canvas: c,
          g: g,
          width: 1,
          height: 1,
          get scale() { return scale; },
          _sync: function () {
            var sz = getSize();
            var pw = Math.max(1, Math.floor(sz.width * sz.dpr * scale));
            var ph = Math.max(1, Math.floor(sz.height * sz.dpr * scale));
            if (c.width !== pw) c.width = pw;
            if (c.height !== ph) c.height = ph;
            layer.width = sz.width;
            layer.height = sz.height;
            g.setTransform(sz.dpr * scale, 0, 0, sz.dpr * scale, 0, 0);
          },
          clear: function () {
            g.save();
            g.setTransform(1, 0, 0, 1, 0, 0);
            g.clearRect(0, 0, c.width, c.height);
            g.restore();
          }
        };
        if (layersList) layersList.push(layer);
        if (onLayerAdded) onLayerAdded();
        else layer._sync();
        return layer;
      }
    };
  }

  global.AGSplashLib = {
    createLib: createLib,
    hexToRgb: hexToRgb,
    clamp01: clamp01,
    ease: ease
  };
})(window);
