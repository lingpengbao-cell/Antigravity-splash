(function () {
  'use strict';

  var TAU = Math.PI * 2;
  var HALF_PI = Math.PI * 0.5;
  var FONT_FAMILY = 'Google Sans Antigravity';
  var FONT_DISPLAY = '"' + FONT_FAMILY + '", "Google Sans", "Product Sans", system-ui, sans-serif';

  // 官方反重力图标 Path2D（归一化坐标系 x ∈ [-1, 1], y ∈ [-1, 1]）
  function buildOfficialAntigravityPath() {
    var p = new Path2D();
    p.moveTo(0.0, -0.96);
    p.bezierCurveTo( 0.36, -0.96,  0.48, -0.44,  0.64,  0.10);
    p.bezierCurveTo( 0.75,  0.46,  0.86,  0.72,  0.96,  0.85);
    p.bezierCurveTo( 1.02,  0.94,  0.92,  1.02,  0.81,  0.94);
    p.bezierCurveTo( 0.66,  0.83,  0.52,  0.58,  0.38,  0.34);
    p.bezierCurveTo( 0.25,  0.12,  0.14,  0.04,  0.00,  0.04);
    p.bezierCurveTo(-0.14,  0.04, -0.25,  0.12, -0.38,  0.34);
    p.bezierCurveTo(-0.52,  0.58, -0.66,  0.83, -0.81,  0.94);
    p.bezierCurveTo(-0.92,  1.02, -1.02,  0.94, -0.96,  0.85);
    p.bezierCurveTo(-0.86,  0.72, -0.75,  0.46, -0.64,  0.10);
    p.bezierCurveTo(-0.48, -0.44, -0.36, -0.96,  0.00, -0.96);
    p.closePath();
    return p;
  }

  // 官方 Product Sans Google 矢量字形（viewBox 272 × 92）
  function buildGooglePaths() {
    return [
      // G (x: 0.36..67.52, y: 0.47..69.35, center ≈ 35.35, 34.91)
      new Path2D('M35.29 41.41V32h31.76c.31 1.64.47 3.58.47 5.68 0 7.06-1.93 15.79-8.15 22.01-6.05 6.3-13.78 9.66-24.02 9.66C16.32 69.35.36 53.89.36 34.91.36 15.93 16.32.47 35.35.47c10.5 0 17.98 4.12 23.6 9.49l-6.64 6.64c-4.03-3.78-9.49-6.72-16.97-6.72-13.86 0-24.7 11.17-24.7 25.03 0 13.86 10.84 25.03 24.7 25.03 8.99 0 14.11-3.61 17.39-6.89 2.66-2.66 4.41-6.46 5.1-11.65l-22.54.01z'),
      // o
      new Path2D('M115.75 47.18c0 12.77-9.99 22.18-22.25 22.18s-22.25-9.41-22.25-22.18C71.25 34.32 81.24 25 93.5 25s22.25 9.32 22.25 22.18zm-9.74 0c0-7.98-5.79-13.44-12.51-13.44S80.99 39.2 80.99 47.18c0 7.9 5.79 13.44 12.51 13.44s12.51-5.55 12.51-13.44z'),
      // o
      new Path2D('M163.75 47.18c0 12.77-9.99 22.18-22.25 22.18s-22.25-9.41-22.25-22.18c0-12.85 9.99-22.18 22.25-22.18s22.25 9.32 22.25 22.18zm-9.74 0c0-7.98-5.79-13.44-12.51-13.44s-12.51 5.46-12.51 13.44c0 7.9 5.79 13.44 12.51 13.44s12.51-5.55 12.51-13.44z'),
      // g
      new Path2D('M209.75 26.34v39.82c0 16.38-9.66 23.07-21.08 23.07-10.75 0-17.22-7.19-19.66-13.07l8.48-3.53c1.51 3.61 5.21 7.87 11.17 7.87 7.31 0 11.84-4.51 11.84-13v-3.19h-.34c-2.18 2.69-6.38 5.04-11.68 5.04-11.09 0-21.25-9.66-21.25-22.09 0-12.52 10.16-22.26 21.25-22.26 5.29 0 9.49 2.35 11.68 4.96h.34v-3.61h9.25zm-8.56 20.92c0-7.81-5.21-13.52-11.84-13.52-6.72 0-12.35 5.71-12.35 13.52 0 7.73 5.63 13.36 12.35 13.36 6.63 0 11.84-5.63 11.84-13.36z'),
      // l
      new Path2D('M225 3v65h-9.5V3h9.5z'),
      // e（官方标志性倾斜横线）
      new Path2D('M262.02 54.48l7.56 5.04c-2.44 3.61-8.32 9.83-18.48 9.83-12.6 0-22.01-9.74-22.01-22.18 0-13.19 9.49-22.18 20.92-22.18 11.51 0 17.14 9.16 18.98 14.11l1.01 2.52-29.65 12.28c2.27 4.45 5.8 6.72 10.75 6.72 4.96 0 8.4-2.44 10.92-6.14zm-23.27-7.98l19.82-8.23c-1.09-2.77-4.37-4.7-8.23-4.7-4.95 0-11.84 4.37-11.59 12.93z')
    ];
  }

  function getTimings(tm) {
    var iconFadeInMs  = tm.iconFadeInMs  !== undefined ? tm.iconFadeInMs  : 700;
    var iconFlowMs    = tm.iconFlowMs    !== undefined ? tm.iconFlowMs    : 800;
    var agSlideMs     = tm.agSlideMs     !== undefined ? tm.agSlideMs     : 800;
    var agHoldMs      = tm.agHoldMs      !== undefined ? tm.agHoldMs      : 1400;
    var transitionMs  = tm.transitionMs  !== undefined ? tm.transitionMs  : 500;
    var gSweepMs      = tm.gSweepMs      !== undefined ? tm.gSweepMs      : 800;
    var gPauseMs      = tm.gPauseMs      !== undefined ? tm.gPauseMs      : 200;
    var googleSlideMs = tm.googleSlideMs !== undefined ? tm.googleSlideMs : 500;
    var holdMinMs     = tm.holdMinMs     !== undefined ? tm.holdMinMs     : 700;
    var exitMs        = tm.exitMs        !== undefined ? tm.exitMs        : 500;

    var t1 = iconFadeInMs;
    var t2 = t1 + iconFlowMs;
    var t3 = t2 + agSlideMs;
    var t4 = t3 + agHoldMs;
    var introMs = t4 + transitionMs;
    var buildMs = gSweepMs + gPauseMs + googleSlideMs;

    return {
      iconFadeInMs: iconFadeInMs,
      iconFlowMs: iconFlowMs,
      agSlideMs: agSlideMs,
      agHoldMs: agHoldMs,
      transitionMs: transitionMs,
      gSweepMs: gSweepMs,
      gPauseMs: gPauseMs,
      googleSlideMs: googleSlideMs,
      holdMinMs: holdMinMs,
      exitMs: exitMs,
      t1: t1,
      t2: t2,
      t3: t3,
      t4: t4,
      introMs: introMs,
      buildMs: buildMs
    };
  }

  function fillAntigravityMesh(g, C, palette, agPath, cx, cy, r, flowPhase, alpha) {
    if (alpha <= 0.002 || r <= 0.1) return;

    g.save();
    g.globalAlpha = alpha;
    g.translate(cx, cy);
    g.scale(r, r);
    g.clip(agPath);

    var baseColor = C.mix(palette[0], C.sampleCycle(palette, flowPhase), 0.22);
    g.fillStyle = C.rgba(baseColor, 1);
    g.fillRect(-1.2, -1.2, 2.4, 2.4);

    var a = flowPhase * TAU;
    var blobs = [
      {
        x: -0.15 + Math.cos(a) * 0.36,
        y: -0.82 + Math.sin(a) * 0.24,
        rad: 1.18,
        rgb: C.sampleCycle(palette, flowPhase + 0.50)
      },
      {
        x: 0.44 + Math.cos(a + 1.9) * 0.34,
        y: -0.52 + Math.sin(a + 1.9) * 0.32,
        rad: 1.12,
        rgb: C.sampleCycle(palette, flowPhase + 0.25)
      },
      {
        x: -0.58 + Math.cos(a + 3.8) * 0.28,
        y: -0.12 + Math.sin(a + 3.8) * 0.36,
        rad: 1.05,
        rgb: C.sampleCycle(palette, flowPhase + 0.75)
      },
      {
        x: 0.12 + Math.cos(a + 5.1) * 0.30,
        y: 0.34 + Math.sin(a + 5.1) * 0.28,
        rad: 1.10,
        rgb: C.sampleCycle(palette, flowPhase + 0.02)
      }
    ];

    for (var i = 0; i < blobs.length; i++) {
      var b = blobs[i];
      var rg = g.createRadialGradient(b.x, b.y, 0.05, b.x, b.y, b.rad);
      rg.addColorStop(0.0, C.rgba(b.rgb, 0.96));
      rg.addColorStop(0.52, C.rgba(b.rgb, 0.52));
      rg.addColorStop(1.0, C.rgba(b.rgb, 0));
      g.fillStyle = rg;
      g.fillRect(-1.2, -1.2, 2.4, 2.4);
    }

    g.restore();
  }

  function createGoogleFlowGradient(g, C, palette, flowPhase, x0, y0, x1, y1) {
    var angle = flowPhase * TAU * 0.35;
    var mx = (x0 + x1) * 0.5;
    var my = (y0 + y1) * 0.5;
    var span = Math.max(60, Math.hypot(x1 - x0, y1 - y0)) * 0.56;
    var dx = Math.cos(angle) * span;
    var dy = Math.sin(angle) * span;

    var lg = g.createLinearGradient(mx - dx, my - dy, mx + dx, my + dy);
    for (var i = 0; i <= 4; i++) {
      var rgb = C.sampleCycle(palette, flowPhase + i * 0.22);
      lg.addColorStop(i / 4, C.rgba(rgb, 1));
    }
    return lg;
  }

  function drawMiniCornerIcon(g, C, palette, agPath, W, H, unit, flowPhase, breathScale, alpha) {
    if (alpha <= 0.002) return;
    var pad = Math.max(20, Math.min(W, H) * 0.046);
    var r = Math.max(11, Math.min(20, unit * 0.022));
    fillAntigravityMesh(g, C, palette, agPath, pad + r, pad + r, r * breathScale, flowPhase, alpha);
  }

  function drawAntigravityStage(g, lib, C, palette, agPath, W, cx, cy, unit, flowPhase, fadeInP, slideP, alpha, isDark) {
    var ease = lib.ease;
    var iconR = unit * 0.078;
    var fontSize = Math.round(iconR * 2.16);
    var gap = iconR * 0.48;
    var label = 'Antigravity';

    g.save();
    g.font = '500 ' + fontSize + 'px ' + FONT_DISPLAY;
    var textW = g.measureText(label).width;
    var totalW = iconR * 2 + gap + textW;
    var fit = Math.min(1, (W * 0.84) / Math.max(1, totalW));

    iconR *= fit;
    fontSize *= fit;
    gap *= fit;
    textW *= fit;
    totalW *= fit;

    var finalIconX = cx - totalW * 0.5 + iconR;
    var iconX = lib.lerp(cx, finalIconX, slideP);
    var iconY = cy;

    // A. 反重力图标直接平滑渐显
    var iconAlpha = ease.inOutSine(fadeInP);
    var scaleIn = lib.lerp(0.94, 1.0, ease.outCubic(fadeInP));
    if (iconAlpha > 0.002) {
      fillAntigravityMesh(g, C, palette, agPath, iconX, iconY, iconR * scaleIn, flowPhase, iconAlpha * alpha);
    }

    // B. "Antigravity" 隐藏在图标右侧遮罩后抽拉滑出 + 逐字淡入
    if (slideP > 0.008) {
      var textStartX = iconX + iconR + gap;
      var clipLeft = iconX + iconR * 0.92;

      g.save();
      g.beginPath();
      g.rect(clipLeft, cy - fontSize * 0.95, W - clipLeft, fontSize * 1.9);
      g.clip();

      g.font = '500 ' + fontSize + 'px ' + FONT_DISPLAY;
      g.textBaseline = 'middle';
      g.textAlign = 'left';
      g.fillStyle = isDark ? '#F1F3F4' : '#14161A';

      var cursorX = textStartX;
      var n = label.length;
      for (var ci = 0; ci < n; ci++) {
        var ch = label.charAt(ci);
        var chW = g.measureText(ch).width;
        var charDelay = (ci / n) * 0.42;
        var charP = ease.outCubic(lib.segment(slideP, charDelay, 0.58));

        if (charP > 0.002) {
          var offsetX = (1 - charP) * (-fontSize * 0.42);
          g.globalAlpha = charP * alpha;
          g.fillText(ch, cursorX + offsetX, cy + fontSize * 0.04);
        }
        cursorX += chW;
      }
      g.restore();
    }

    g.restore();
  }

  function drawGoogleStage(g, lib, C, palette, googlePaths, W, cx, cy, unit, flowPhase, sweepP, slideP, breathScale, alpha) {
    if (sweepP <= 0.001 || alpha <= 0.002) return;

    var ease = lib.ease;
    var capH = unit * 0.140;
    var svgCapH = 69.0;
    var svgTotalW = 269.6;
    var s = (capH / svgCapH) * breathScale;
    var totalW = svgTotalW * s;

    var fit = Math.min(1, (W * 0.78) / Math.max(1, totalW));
    s *= fit;

    var startOriginX = cx - 34.0 * s;
    var finalOriginX = cx - 135.0 * s;
    var originX = lib.lerp(startOriginX, finalOriginX, slideP);
    var topY = cy - 35.0 * s;

    var gCenterX = originX + 35.35 * s;
    var gCenterY = topY + 34.91 * s;

    // 渐变定义在 SVG 本地坐标系下，与 translate/scale 精准对齐
    var grad = createGoogleFlowGradient(g, C, palette, flowPhase, 0, 0, svgTotalW, 75.0);

    g.save();
    g.fillStyle = grad;

    // A. 字母 "G" 360° 顺时针径向扫掠
    g.save();
    if (sweepP < 0.999) {
      var clipR = 52.0 * s;
      var startAngle = -HALF_PI;
      var endAngle = startAngle + sweepP * TAU;
      g.beginPath();
      g.moveTo(gCenterX, gCenterY);
      g.arc(gCenterX, gCenterY, clipR, startAngle, endAngle, false);
      g.closePath();
      g.clip();
    }
    g.globalAlpha = alpha;
    g.translate(originX, topY);
    g.scale(s, s);
    g.fill(googlePaths[0], 'evenodd');
    g.restore();

    // B. "oogle" 抽拉滑出 + 逐字依次浮现
    if (slideP > 0.008) {
      var clipLeft = originX + 68.5 * s;

      g.save();
      g.beginPath();
      g.rect(clipLeft, topY - 12 * s, W - clipLeft, 118 * s);
      g.clip();

      var tailCount = googlePaths.length - 1;
      for (var i = 1; i < googlePaths.length; i++) {
        var idx = i - 1;
        var charDelay = (idx / tailCount) * 0.36;
        var charP = ease.outCubic(lib.segment(slideP, charDelay, 0.64));

        if (charP > 0.002) {
          var offsetX = (1 - charP) * (-30.0 * s);
          g.save();
          g.globalAlpha = charP * alpha;
          g.translate(originX + offsetX, topY);
          g.scale(s, s);
          g.fill(googlePaths[i], 'evenodd');
          g.restore();
        }
      }
      g.restore();
    }

    g.restore();
  }

  AGSplash.register({
    id: 'antigravity',

    computeTimeline: function (tm, mode, rt) {
      if (mode === 'minimal') {
        return {
          introMs: 0,
          buildMs: rt.minimalInMs,
          holdMinMs: 0,
          exitMs: rt.minimalOutMs
        };
      }
      var t = getTimings(tm);
      return {
        introMs: t.introMs,
        buildMs: t.buildMs,
        holdMinMs: t.holdMinMs,
        exitMs: t.exitMs
      };
    },

    preload: async function (ctx) {
      try {
        await ctx.assets.loadFont(FONT_FAMILY, 'assets/google-sans-subset.woff2', {
          weight: '400 700',
          style: 'normal'
        });
      } catch (err) {
        ctx.log('warn', 'Failed to preload Google Sans subset font: ' + err);
      }
    },

    mount: function (ctx) {
      this.palette = ctx.lib.color.googlePalette();
      this.agPath = buildOfficialAntigravityPath();
      this.googlePaths = buildGooglePaths();
    },

    render: function (f, ctx) {
      var g = ctx.g;
      var lib = ctx.lib;
      var ease = lib.ease;
      var C = lib.color;
      var cfg = ctx.config;
      var params = cfg.params;
      var tm = getTimings(cfg.timings);
      var tl = f.timeline;

      var W = f.width;
      var H = f.height;
      var cx = W * 0.5;
      var cy = H * 0.5;
      var unit = Math.min(W, H);
      var isDark = (f.theme === 'dark');
      var showCorner = params.showCornerIcon !== false;
      var flowSpeed = params.flowSpeed !== undefined ? params.flowSpeed : 1.0;

      // 1. 主题底色（浅色纯白 #FFFFFF，深色 #14161A，深色主题下禁止纯白强闪）
      g.fillStyle = isDark ? '#14161A' : '#FFFFFF';
      g.fillRect(0, 0, W, H);

      // 2. minimal 无障碍模式：仅透明度变化，无位移、无缩放、无退场铺色
      if (f.mode === 'minimal') {
        var minAlpha = ease.outCubic(lib.segment(f.t, 0, Math.max(1, tl.buildMs)));
        var staticPhase = 0.08;
        if (showCorner) {
          drawMiniCornerIcon(g, C, this.palette, this.agPath, W, H, unit, staticPhase, 1, minAlpha);
        }
        drawGoogleStage(g, lib, C, this.palette, this.googlePaths, W, cx, cy, unit, staticPhase, 1, 1, 1, minAlpha);
        return;
      }

      // 3. 连续流光相位（由 f.clock 驱动，wait 阶段无缝循环不停）
      var flowPhase = f.clock * 0.00011 * flowSpeed;

      // 4. 退场淡出系数（full / compact 模式）
      var exitFade = (f.phase === 'exit')
        ? (1 - ease.inOutCubic(lib.segment(f.exitP, 0, 0.56)))
        : 1;

      // 5. 第一阶段（intro，仅 full 模式）：反重力图标渐显 -> 流光呼吸 -> 左移展开 Antigravity -> 定格 -> 消散与角标锚定
      if (f.mode === 'full' && f.t < tl.buildStart) {
        var fadeInP = lib.segment(f.t, 0, tm.iconFadeInMs);
        var slideP = ease.inOutCubic(lib.segment(f.t, tm.t2, tm.agSlideMs));
        var agFadeOut = 1 - ease.inOutCubic(lib.segment(f.t, tm.t4, tm.transitionMs));

        if (agFadeOut > 0.002) {
          drawAntigravityStage(
            g, lib, C, this.palette, this.agPath,
            W, cx, cy, unit, flowPhase, fadeInP, slideP, agFadeOut, isDark
          );
        }

        if (showCorner) {
          var cornerIn = ease.outCubic(
            lib.segment(f.t, tm.t4 + tm.transitionMs * 0.25, tm.transitionMs * 0.75)
          );
          if (cornerIn > 0.002) {
            drawMiniCornerIcon(g, C, this.palette, this.agPath, W, H, unit, flowPhase, 1, cornerIn);
          }
        }
      }

      // 6. 第二阶段（build / hold / wait / exit）：左上角角标常亮 + G 径向扫掠 + Google 拼合展开 + 呼吸等待 + 同步渐隐
      if (f.t >= tl.buildStart && exitFade > 0.002) {
        var breathScaleGoogle = 1 + 0.018 * f.breath;
        var breathScaleCorner = 1 + 0.025 * f.breath;

        if (showCorner) {
          var cornerAlpha = (f.mode === 'compact')
            ? ease.outCubic(lib.segment(f.t, tl.buildStart, 300)) * exitFade
            : exitFade;
          drawMiniCornerIcon(
            g, C, this.palette, this.agPath,
            W, H, unit, flowPhase, breathScaleCorner, cornerAlpha
          );
        }

        var gSweepStart = tl.buildStart;
        var gSlideStart = tl.buildStart + tm.gSweepMs + tm.gPauseMs;
        var sweepP = ease.inOutCubic(lib.segment(f.t, gSweepStart, tm.gSweepMs));
        var gSlideP = ease.inOutCubic(lib.segment(f.t, gSlideStart, tm.googleSlideMs));

        drawGoogleStage(
          g, lib, C, this.palette, this.googlePaths,
          W, cx, cy, unit, flowPhase, sweepP, gSlideP, breathScaleGoogle, exitFade
        );
      }

      // 7. 退场终态铺色：exitP 到达 fadeStartAt (0.64) 前平滑铺满 ctx.config.bloomColor，确保 exitP = 1 时 100% 均匀覆盖
      if (f.phase === 'exit') {
        var cover = ease.inOutCubic(lib.segment(f.exitP, 0.12, 0.50));
        if (cover > 0) {
          var b = cfg.bloomColor;
          g.fillStyle = C.rgba([b.r, b.g, b.b], cover);
          g.fillRect(0, 0, W, H);
        }
      }
    }
  });
})();
