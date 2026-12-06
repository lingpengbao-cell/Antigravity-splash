(function () {
  'use strict';

  var SDK = window.McpExtApps;
  var app = new SDK.App({ name: 'AntigravitySplashManager', version: '3.1.0' }, {});

  // State
  var state = {
    locale: 'zh-CN',
    canMessage: false,
    tab: 'overview',
    overview: null,
    stats: null,
    statsLimit: 50,
    statsAnim: '',
    statsMode: '',
    animations: null,
    configData: null,
    fieldErrors: {},
    drawerAnimId: null
  };

  // Max 4 concurrent requests queue (SPEC §7.2)
  var inFlight = 0;
  var reqQueue = [];
  function callTool(name, args) {
    return new Promise(function (resolve, reject) {
      function run() {
        inFlight++;
        app.callServerTool({ name: name, arguments: args || {} }).then(function (res) {
          inFlight--;
          pump();
          resolve(res);
        }, function (err) {
          inFlight--;
          pump();
          reject(err);
        });
      }
      function pump() {
        while (inFlight < 4 && reqQueue.length > 0) {
          var next = reqQueue.shift();
          next();
        }
      }
      if (inFlight < 4) run();
      else reqQueue.push(run);
    });
  }

  function isZh() { return !state.locale || state.locale.toLowerCase().indexOf('zh') === 0; }
  function tr(zh, en) { return isZh() ? zh : en; }
  function locText(val) {
    if (!val) return '';
    if (typeof val === 'string') return val;
    if (isZh() && val['zh-CN']) return val['zh-CN'];
    return val['en'] || val['zh-CN'] || Object.values(val)[0] || '';
  }

  function labelPlayMode(m) {
    var map = {
      full: tr('完整', 'Full'),
      compact: tr('精简', 'Compact'),
      minimal: tr('极简', 'Minimal'),
      auto: tr('自动', 'Auto')
    };
    return map[m] || m || '-';
  }

  function labelExitTheme(t) {
    var map = {
      auto: tr('自动探测', 'Auto'),
      light: tr('浅色', 'Light'),
      dark: tr('深色', 'Dark')
    };
    return map[t] || t || '-';
  }

  function labelWindowMode(w) {
    var map = {
      matchApp: tr('跟随应用窗口', 'Match app window'),
      fullscreen: tr('全屏', 'Fullscreen')
    };
    return map[w] || w || '-';
  }

  function isMacSystem(obj) {
    if (obj && obj.system && obj.system.platform) return obj.system.platform === 'macos';
    if (obj && obj.shortcuts && obj.shortcuts.available === false && obj.shortcuts.macAppInstalled !== undefined) return true;
    return false;
  }

  function evalShowWhen(showWhen, eff) {
    if (!showWhen || typeof showWhen !== 'object') return true;
    var keys = Object.keys(showWhen);
    for (var i = 0; i < keys.length; i++) {
      var k = keys[i];
      var expected = showWhen[k];
      var actual = getByPath(eff, k);
      if (Array.isArray(expected)) {
        if (expected.indexOf(actual) < 0) return false;
      } else if (actual !== expected) {
        return false;
      }
    }
    return true;
  }

  var toastTimer = null;
  function showToast(msg, isErr) {
    var el = document.getElementById('toast');
    el.textContent = msg;
    el.className = 'toast' + (isErr ? ' err' : '');
    if (toastTimer) clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { el.className = 'toast hidden'; }, 2800);
  }

  function esc(s) {
    return String(s === undefined || s === null ? '' : s)
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  }

  function applyHostContext(ctx) {
    if (!ctx) return;
    if (ctx.theme) {
      SDK.applyDocumentTheme(ctx.theme);
      document.documentElement.setAttribute('data-theme', ctx.theme);
    }
    if (ctx.styles && ctx.styles.variables) {
      SDK.applyHostStyleVariables(ctx.styles.variables);
    }
    if (ctx.locale) {
      state.locale = ctx.locale;
      updateChromeLabels();
    }
  }

  function updateChromeLabels() {
    document.getElementById('hdr-title').textContent = tr('开机动画', 'Splash Screen');
    document.getElementById('btn-quick-preview').textContent = tr('预览', 'Preview');
    var labels = {
      overview: tr('概览', 'Overview'),
      stats: tr('冷启动统计', 'Stats'),
      animations: tr('动画库', 'Animations'),
      settings: tr('设置', 'Settings'),
      maintenance: tr('维护', 'Maintenance')
    };
    document.querySelectorAll('.tab-btn').forEach(function (b) {
      b.textContent = labels[b.dataset.tab] || b.dataset.tab;
    });
  }

  function setTab(tab) {
    if (!tab) tab = 'overview';
    state.tab = tab;
    document.querySelectorAll('.tab-btn').forEach(function (b) {
      b.classList.toggle('active', b.dataset.tab === tab);
    });
    loadCurrentTab();
  }

  function renderError(msg, retryFn) {
    var root = document.getElementById('tab-content');
    root.innerHTML = '<div class="error-box"><p>' + esc(msg) + '</p><br/><button id="btn-retry" class="btn btn-sm">' + tr('重试', 'Retry') + '</button></div>';
    document.getElementById('btn-retry').addEventListener('click', retryFn);
  }

  function loadCurrentTab() {
    var root = document.getElementById('tab-content');
    root.innerHTML = '<div class="loading-box">' + tr('加载中…', 'Loading…') + '</div>';

    if (state.tab === 'overview') {
      callTool('splash_get_overview', {}).then(function (r) {
        state.overview = r.structuredContent;
        renderOverview();
      }, function (e) { renderError(String(e), loadCurrentTab); });
    } else if (state.tab === 'stats') {
      callTool('splash_get_stats', { limit: state.statsLimit, animationId: state.statsAnim || undefined }).then(function (r) {
        state.stats = r.structuredContent;
        renderStats();
      }, function (e) { renderError(String(e), loadCurrentTab); });
    } else if (state.tab === 'animations') {
      callTool('splash_list_animations', { includeThumbnails: true }).then(function (r) {
        state.animations = r.structuredContent;
        renderAnimations();
      }, function (e) { renderError(String(e), loadCurrentTab); });
    } else if (state.tab === 'settings') {
      callTool('splash_get_config', { includeSchema: true }).then(function (r) {
        state.configData = r.structuredContent;
        state.fieldErrors = {};
        renderSettings();
      }, function (e) { renderError(String(e), loadCurrentTab); });
    } else if (state.tab === 'maintenance') {
      callTool('splash_get_overview', {}).then(function (r) {
        state.overview = r.structuredContent;
        renderMaintenance();
      }, function (e) { renderError(String(e), loadCurrentTab); });
    }
  }

  // ==================== 1. Overview ====================
  function renderOverview() {
    var ov = state.overview;
    if (!ov) return;
    document.getElementById('hdr-ver').textContent = 'v' + ((ov.versions && ov.versions.runtime) || '3.1.0');

    var lr = ov.lastRun;
    var sc = ov.shortcuts || {};
    var isMac = isMacSystem(ov);
    var scList = Array.isArray(sc.shortcuts) ? sc.shortcuts : [];
    var hasOverwritten = scList.some(function (s) { return s.status === 'overwritten'; });
    var allMissing = scList.length > 0 && scList.every(function (s) { return s.status === 'missing'; });
    var scBadge = hasOverwritten
      ? '<span class="badge warn">' + tr('被覆盖', 'Overwritten') + '</span>'
      : (allMissing ? '<span class="badge err">' + tr('缺失', 'Missing') + '</span>' : '<span class="badge ok">' + tr('正常', 'OK') + '</span>');

    var v = ov.versions || {};
    var verMismatch = (v.runtime && v.plugin && v.runtime !== v.plugin);
    var sysReduced = Boolean(ov.system && ov.system.reducedMotion);
    var rmOverride = Boolean(ov.playback && ov.playback.respectReducedMotion && sysReduced);
    var playModeDisplay = rmOverride
      ? (labelPlayMode('minimal') + ' <span class="badge warn">' + tr('系统动态减弱', 'Reduced motion') + '</span>')
      : (esc(labelPlayMode(ov.playback && ov.playback.playMode)) + ' (' + esc(ov.playback && ov.playback.playbackRate) + 'x)');
    var themeMode = ov.theme && ov.theme.exitTheme;
    var resolvedTheme = ov.theme && ov.theme.lastResolvedTheme;
    var themeDisplay = labelExitTheme(themeMode) + (themeMode === 'auto' && resolvedTheme ? (' · ' + labelExitTheme(resolvedTheme)) : '');

    var html = '<div class="grid-2">';

    // Status Card
    html += '<div class="card">' +
      '<div class="card-title"><span>' + tr('状态', 'Status') + '</span>' +
      '<label class="switch"><input id="ov-enabled" type="checkbox" ' + (ov.enabled ? 'checked' : '') + ' /><span class="switch-slider"></span></label></div>' +
      '<div class="kv-row"><span class="kv-k">' + tr('当前动画', 'Active animation') + '</span>' +
      '<span class="kv-v"><a href="#" id="ov-jump-anim" style="color:var(--accent);text-decoration:none;display:inline-flex;align-items:center;gap:6px">' +
      (ov.animation && ov.animation.activeThumbnail ? '<img src="' + esc(ov.animation.activeThumbnail) + '" style="width:36px;height:22px;border-radius:4px;object-fit:cover;background:#000" />' : '') +
      esc(locText(ov.animation && ov.animation.activeName) || (ov.animation && ov.animation.active) || 'gemini-hello') +
      ' →</a></span></div>' +
      '<div class="kv-row"><span class="kv-k">' + tr('播放模式', 'Play mode') + '</span><span class="kv-v">' + playModeDisplay + '</span></div>' +
      '<div class="kv-row"><span class="kv-k">' + tr('退场主题', 'Theme') + '</span><span class="kv-v">' + esc(themeDisplay) + '</span></div>' +
      '<div class="kv-row"><span class="kv-k">' + tr('窗口模式', 'Window') + '</span><span class="kv-v">' + esc(labelWindowMode(ov.window && ov.window.mode)) + '</span></div>' +
      '</div>';

    // Last Run Card
    html += '<div class="card"><div class="card-title"><span>' + tr('最近一次冷启动', 'Last Cold Start') + '</span>' +
      (lr && lr.fallback ? '<span class="badge err">' + tr('发生兜底', 'FALLBACK') + '</span>' : '') + '</div>';
    if (!lr) {
      html += '<div style="color:var(--fg-2);padding:8px 0">' + tr('暂无冷启动记录。', 'No cold-start runs recorded yet.') + '</div>';
    } else {
      html += '<div class="kv-row"><span class="kv-k">' + tr('时间', 'Time') + '</span><span class="kv-v">' + esc(formatTime(lr.ts)) + '</span></div>' +
        '<div class="kv-row"><span class="kv-k">' + tr('实际播放动画', 'Animation') + '</span><span class="kv-v">' + esc(lr.animationId) + (lr.fallback ? ' (' + esc(lr.fallbackReason) + ')' : '') + '</span></div>' +
        '<div class="kv-row"><span class="kv-k">' + tr('应用就绪耗时', 'App ready') + '</span><span class="kv-v">' + (lr.appReadyMs >= 0 ? lr.appReadyMs + ' ms' : '-') + '</span></div>' +
        '<div class="kv-row"><span class="kv-k">' + tr('总时长', 'Duration') + '</span><span class="kv-v">' + esc(lr.durationMs) + ' ms</span></div>' +
        '<div class="kv-row"><span class="kv-k">' + tr('退出原因', 'Exit reason') + '</span><span class="kv-v"><span class="badge subtle">' + esc(lr.exitReason) + '</span></span></div>';
    }
    html += '</div>';

    // Platform Integration Card (macOS LaunchAgent vs Windows Shortcuts)
    if (isMac) {
      var macOk = Boolean(sc.macAppInstalled && sc.macAgentInstalled);
      html += '<div class="card"><div class="card-title"><span>' + tr('冷启动监听代理', 'Cold-Start Agent') + '</span>' +
        '<span class="badge ' + (macOk ? 'ok' : 'warn') + '">' + (macOk ? tr('正常', 'OK') : tr('需检查', 'Check')) + '</span></div>' +
        '<div class="kv-row"><span class="kv-k">' + tr('原生启动器 (.app)', 'Native launcher (.app)') + '</span><span class="kv-v"><span class="badge ' + (sc.macAppInstalled ? 'ok' : 'err') + '">' + (sc.macAppInstalled ? tr('已安装', 'Installed') : tr('未找到', 'Missing')) + '</span></span></div>' +
        '<div class="kv-row"><span class="kv-k">' + tr('后台监听 (LaunchAgent)', 'Background agent') + '</span><span class="kv-v"><span class="badge ' + (sc.macAgentInstalled ? 'ok' : 'warn') + '">' + (sc.macAgentInstalled ? tr('已启用', 'Enabled') : tr('未启用', 'Disabled')) + '</span></span></div>' +
        (!macOk ? '<div style="margin-top:8px"><button id="ov-repair-btn" class="btn btn-primary btn-sm">' + tr('重载监听代理', 'Reload agent') + '</button></div>' : '') +
        '</div>';
    } else {
      html += '<div class="card"><div class="card-title"><span>' + tr('快捷方式', 'Shortcuts') + '</span>' + scBadge + '</div>';
      scList.forEach(function (s) {
        var b = s.status === 'ok' ? 'ok' : (s.status === 'overwritten' ? 'warn' : 'err');
        html += '<div class="kv-row"><span class="kv-k">' + esc(s.name) + '</span><span class="kv-v"><span class="badge ' + b + '">' + esc(s.status) + '</span></span></div>';
      });
      if (hasOverwritten) {
        html += '<div style="margin-top:8px"><button id="ov-repair-btn" class="btn btn-primary btn-sm">' + tr('修复快捷方式', 'Repair shortcuts') + '</button></div>';
      }
      html += '</div>';
    }

    // Versions Card
    html += '<div class="card"><div class="card-title"><span>' + tr('组件版本', 'Versions') + '</span>' +
      (verMismatch ? '<span class="badge warn">' + tr('版本不一致', 'Mismatch') + '</span>' : '<span class="badge ok">' + tr('一致', 'Aligned') + '</span>') + '</div>' +
      '<div class="kv-row"><span class="kv-k">' + tr('运行时', 'Runtime') + '</span><span class="kv-v">' + esc(v.runtime) + '</span></div>' +
      '<div class="kv-row"><span class="kv-k">' + tr('插件', 'Plugin') + '</span><span class="kv-v">' + esc(v.plugin) + '</span></div>' +
      '<div class="kv-row"><span class="kv-k">' + tr('配置结构', 'Config schema') + '</span><span class="kv-v">v' + esc(v.configSchema) + '</span></div>' +
      (verMismatch ? '<div class="field-err" style="margin-top:6px">' + tr('检测到运行时与插件版本不一致，请重新运行安装脚本并重启 MCP 服务。', 'Version mismatch detected. Re-run install script and restart MCP server.') + '</div>' : '') +
      '</div>';

    html += '</div>';
    var root = document.getElementById('tab-content');
    root.innerHTML = html;

    document.getElementById('ov-enabled').addEventListener('change', function (e) {
      var val = e.target.checked;
      callTool('splash_update_config', { patch: { enabled: val } }).then(function (r) {
        if (r.structuredContent && r.structuredContent.ok) {
          showToast(tr('已保存，下次冷启动生效', 'Saved for next cold start'));
        } else {
          e.target.checked = !val;
          showToast(tr('保存失败', 'Save failed'), true);
        }
      }, function () { e.target.checked = !val; showToast(tr('保存失败', 'Save failed'), true); });
    });

    var jump = document.getElementById('ov-jump-anim');
    if (jump) jump.addEventListener('click', function (e) { e.preventDefault(); setTab('animations'); });
    var rep = document.getElementById('ov-repair-btn');
    if (rep) rep.addEventListener('click', function () {
      rep.disabled = true;
      callTool('splash_repair_shortcuts', {}).then(function () {
        showToast(tr('快捷方式已修复', 'Shortcuts repaired'));
        loadCurrentTab();
      }, function (err) { rep.disabled = false; showToast(String(err), true); });
    });
  }

  // ==================== 2. Stats ====================
  function renderStats() {
    var st = state.stats;
    if (!st) return;
    var sum = st.summary || {};
    var ar = sum.appReadyMs || {};
    var runs = Array.isArray(st.runs) ? st.runs : [];
    if (state.statsMode) {
      runs = runs.filter(function (r) { return r.mode === state.statsMode; });
    }
    var recs = Array.isArray(st.recommendations) ? st.recommendations : [];

    var html = '<div class="toolbar">' +
      '<div class="toolbar-group">' +
      '<div class="segmented">' +
      [20, 50, 200].map(function (n) {
        return '<button class="seg-btn' + (state.statsLimit === n ? ' active' : '') + '" data-limit="' + n + '">' + tr('最近 ' + n + ' 次', 'Last ' + n) + '</button>';
      }).join('') +
      '</div>' +
      '<select id="st-mode-filter"><option value="">' + tr('全部模式', 'All modes') + '</option><option value="full">full</option><option value="compact">compact</option><option value="minimal">minimal</option></select>' +
      '</div>' +
      '<div class="toolbar-group">' +
      (state.canMessage ? '<button id="btn-ask-agent" class="btn btn-primary btn-sm">' + tr('让 Agent 分析', 'Ask Agent to analyze') + '</button>' : '') +
      '</div></div>';

    // Metric cards
    html += '<div class="metrics-grid">' +
      metricCard('appReadyMs ' + tr('中位数 / P95', 'Med / P95'), Math.round(ar.median || 0) + ' / ' + Math.round(ar.p95 || 0) + ' ms', tr('平均 ', 'Avg ') + Math.round(ar.avg || 0) + ' ms') +
      metricCard(tr('平均动画时长', 'Avg Duration'), Math.round(sum.avgDurationMs || 0) + ' ms', tr('共 ', 'Total ') + (st.count || 0) + tr(' 次', ' runs')) +
      metricCard(tr('跳过率', 'Skip Rate'), Math.round((sum.skipRate || 0) * 100) + '%', (sum.skipCount || 0) + tr(' 次跳过', ' skipped')) +
      metricCard(tr('超时 / 兜底', 'Timeouts / Fallbacks'), (sum.timeoutCount || 0) + ' / ' + (sum.fallbackCount || 0), '') +
      '</div>';

    // Recommendations
    if (recs.length > 0) {
      html += '<div class="card"><div class="card-title"><span>' + tr('优化建议', 'Recommendations') + '</span></div>';
      recs.forEach(function (rec, idx) {
        html += '<div class="rec-item ' + esc(rec.level || 'info') + '"><span>' + esc(rec.text) + '</span>' +
          (rec.apply ? '<button class="btn btn-primary btn-sm rec-apply" data-idx="' + idx + '">' + tr('一键应用', 'Apply') + '</button>' : '') +
          '</div>';
      });
      html += '</div>';
    }

    // SVG Trend Chart
    html += '<div class="card"><div class="card-title"><span>' + tr('耗时趋势 (appReadyMs vs 总时长)', 'Latency Trend (appReadyMs vs Duration)') + '</span>' +
      '<span style="font-size:11px;color:var(--fg-2)"><span style="color:#4285F4">●</span> appReadyMs &nbsp; <span style="color:#34A853">●</span> ' + tr('总时长', 'Duration') + '</span></div>' +
      '<div class="chart-wrap" id="chart-wrap">' + buildTrendSvg(runs) + '<div id="chart-tip" class="chart-tooltip hidden"></div></div></div>';

    // Exit reason distribution bar
    var byReason = sum.byExitReason || {};
    var reasonColors = { completed: '#34A853', skipped: '#4285F4', 'app-timeout': '#FBBC05', watchdog: '#EA4335' };
    var totalR = Object.values(byReason).reduce(function (a, b) { return a + b; }, 0) || 1;
    html += '<div class="card"><div class="card-title"><span>' + tr('退出原因分布', 'Exit Reasons') + '</span></div><div class="dist-bar">';
    Object.keys(byReason).forEach(function (k) {
      var pct = (byReason[k] / totalR * 100).toFixed(1);
      html += '<div style="width:' + pct + '%;background:' + (reasonColors[k] || '#9aa0a6') + '" title="' + esc(k + ': ' + byReason[k]) + '"></div>';
    });
    html += '</div><div class="dist-legend">' + Object.keys(byReason).map(function (k) {
      return '<span><span style="color:' + (reasonColors[k] || '#9aa0a6') + '">●</span> ' + esc(k) + ': ' + byReason[k] + '</span>';
    }).join('') + '</div></div>';

    // Recent runs table (max 50)
    var tableRuns = runs.slice(-50).reverse();
    html += '<div class="card"><div class="card-title"><span>' + tr('最近记录 (最多 50 条)', 'Recent Runs (max 50)') + '</span></div><div class="table-scroll"><table class="data-table">' +
      '<thead><tr><th>' + tr('时间', 'Time') + '</th><th>' + tr('动画', 'Animation') + '</th><th>' + tr('模式', 'Mode') + '</th><th>appReady</th><th>' + tr('总时长', 'Duration') + '</th><th>' + tr('退出', 'Exit') + '</th></tr></thead><tbody>';
    tableRuns.forEach(function (r) {
      html += '<tr><td>' + esc(formatTime(r.ts)) + '</td><td>' + esc(r.animationId) + (r.fallback ? ' <span class="badge err">FB</span>' : '') + '</td><td>' + esc(r.mode) + '</td><td>' + (r.appReadyMs >= 0 ? r.appReadyMs + 'ms' : '-') + '</td><td>' + esc(r.durationMs) + 'ms</td><td>' + esc(r.exitReason) + '</td></tr>';
    });
    html += '</tbody></table></div></div>';

    var root = document.getElementById('tab-content');
    root.innerHTML = html;

    document.getElementById('st-mode-filter').value = state.statsMode;
    document.getElementById('st-mode-filter').addEventListener('change', function (e) { state.statsMode = e.target.value; renderStats(); });
    root.querySelectorAll('[data-limit]').forEach(function (btn) {
      btn.addEventListener('click', function () { state.statsLimit = Number(btn.dataset.limit); loadCurrentTab(); });
    });
    root.querySelectorAll('.rec-apply').forEach(function (btn) {
      btn.addEventListener('click', function () {
        var rec = recs[Number(btn.dataset.idx)];
        if (!rec || !rec.apply) return;
        callTool('splash_update_config', { patch: rec.apply }).then(function (r) {
          if (r.structuredContent && r.structuredContent.ok) {
            showToast(tr('已应用优化建议', 'Recommendation applied'));
          } else {
            showToast(tr('应用失败', 'Failed to apply'), true);
          }
        });
      });
    });

    var askBtn = document.getElementById('btn-ask-agent');
    if (askBtn) {
      askBtn.addEventListener('click', function () {
        var summaryMsg = '请帮我分析 Antigravity 开机动画最近 ' + (st.count || 0) + ' 次冷启动数据：' +
          'appReadyMs 中位数 ' + Math.round(ar.median || 0) + 'ms / P95 ' + Math.round(ar.p95 || 0) + 'ms，' +
          '平均总时长 ' + Math.round(sum.avgDurationMs || 0) + 'ms，跳过率 ' + Math.round((sum.skipRate || 0) * 100) + '%，' +
          '超时 ' + (sum.timeoutCount || 0) + ' 次，兜底 ' + (sum.fallbackCount || 0) + ' 次。有什么优化建议？';
        app.sendMessage({ role: 'user', content: [{ type: 'text', text: summaryMsg }] });
        showToast(tr('已发送到对话', 'Sent to conversation'));
      });
    }

    // Chart hover tooltip
    var tip = document.getElementById('chart-tip');
    var wrap = document.getElementById('chart-wrap');
    root.querySelectorAll('.chart-pt').forEach(function (pt) {
      pt.addEventListener('mouseenter', function () {
        var idx = Number(pt.dataset.idx);
        var r = runs[idx];
        if (!r) return;
        tip.innerHTML = '<strong>' + esc(formatTime(r.ts)) + '</strong><br/>' +
          esc(r.animationId) + ' (' + esc(r.mode) + ')<br/>' +
          'appReady: ' + r.appReadyMs + 'ms | ' + tr('总时长: ', 'Dur: ') + r.durationMs + 'ms<br/>' +
          tr('退出: ', 'Exit: ') + esc(r.exitReason);
        tip.classList.remove('hidden');
        var rect = wrap.getBoundingClientRect();
        var cx = Math.min(rect.width - 170, Math.max(8, Number(pt.getAttribute('cx'))));
        tip.style.left = cx + 'px';
        tip.style.top = '8px';
      });
      pt.addEventListener('mouseleave', function () { tip.classList.add('hidden'); });
    });
  }

  function metricCard(label, val, sub) {
    return '<div class="metric-card"><div class="metric-label">' + esc(label) + '</div><div class="metric-val">' + esc(val) + '</div>' + (sub ? '<div class="metric-sub">' + esc(sub) + '</div>' : '') + '</div>';
  }

  function buildTrendSvg(runs) {
    if (!runs || runs.length === 0) {
      return '<div style="padding:24px;text-align:center;color:var(--fg-2)">' + tr('暂无数据', 'No data') + '</div>';
    }
    var W = 680, H = 170, padL = 38, padR = 14, padT = 14, padB = 22;
    var maxY = 1000;
    runs.forEach(function (r) {
      if (r.durationMs > maxY) maxY = r.durationMs;
      if (r.appReadyMs > maxY) maxY = r.appReadyMs;
    });
    maxY = Math.ceil(maxY / 500) * 500;
    var plotW = W - padL - padR, plotH = H - padT - padB;
    function xAt(i) { return runs.length === 1 ? (padL + plotW / 2) : (padL + (i / (runs.length - 1)) * plotW); }
    function yAt(v) { return padT + plotH - (Math.max(0, v) / maxY) * plotH; }

    var durPts = [], readyPts = [], dots = '';
    runs.forEach(function (r, i) {
      var x = xAt(i).toFixed(1);
      var yd = yAt(r.durationMs).toFixed(1);
      durPts.push(x + ',' + yd);
      dots += '<circle class="chart-pt" data-idx="' + i + '" cx="' + x + '" cy="' + yd + '" r="3.5" fill="#34A853" style="cursor:pointer" />';
      if (r.appReadyMs >= 0) {
        var yr = yAt(r.appReadyMs).toFixed(1);
        readyPts.push(x + ',' + yr);
        dots += '<circle class="chart-pt" data-idx="' + i + '" cx="' + x + '" cy="' + yr + '" r="3.5" fill="#4285F4" style="cursor:pointer" />';
      }
    });

    return '<svg class="chart-svg" viewBox="0 0 ' + W + ' ' + H + '">' +
      '<line x1="' + padL + '" y1="' + padT + '" x2="' + padL + '" y2="' + (H - padB) + '" stroke="var(--bd-1)" />' +
      '<line x1="' + padL + '" y1="' + (H - padB) + '" x2="' + (W - padR) + '" y2="' + (H - padB) + '" stroke="var(--bd-1)" />' +
      '<text x="4" y="' + (padT + 8) + '" font-size="10" fill="var(--fg-3)">' + maxY + '</text>' +
      '<text x="4" y="' + (H - padB) + '" font-size="10" fill="var(--fg-3)">0</text>' +
      '<polyline fill="none" stroke="#34A853" stroke-width="2" points="' + durPts.join(' ') + '" />' +
      (readyPts.length > 0 ? '<polyline fill="none" stroke="#4285F4" stroke-width="2" points="' + readyPts.join(' ') + '" />' : '') +
      dots + '</svg>';
  }

  // ==================== 3. Animations ====================
  function renderAnimations() {
    var data = state.animations;
    if (!data) return;
    var sel = data.selection || 'fixed';
    var active = data.active || 'gemini-hello';
    var pool = Array.isArray(data.pool) ? data.pool : [];
    var anims = Array.isArray(data.animations) ? data.animations : [];
    var orphans = Array.isArray(data.orphanOverrides) ? data.orphanOverrides : [];

    var selLabels = { fixed: tr('固定', 'Fixed'), random: tr('随机', 'Random'), sequence: tr('顺序', 'Sequence'), daily: tr('每日', 'Daily') };

    var html = '<div class="toolbar">' +
      '<div class="toolbar-group"><div class="segmented">' +
      ['fixed', 'random', 'sequence', 'daily'].map(function (m) {
        return '<button class="seg-btn' + (sel === m ? ' active' : '') + '" data-sel="' + m + '">' + selLabels[m] + '</button>';
      }).join('') +
      '</div></div>' +
      '<div class="toolbar-group">' +
      '<button id="btn-open-anims" class="btn btn-sm">' + tr('打开动画文件夹', 'Open folder') + '</button>' +
      '<button id="btn-refresh-anims" class="btn btn-sm">' + tr('刷新', 'Refresh') + '</button>' +
      '<button id="btn-dev-guide" class="btn btn-sm">' + tr('开发指南', 'Guide') + '</button>' +
      '</div></div>';

    html += '<div class="card-grid">';
    anims.forEach(function (a) {
      var isAct = a.valid && a.id === active;
      var inPool = pool.indexOf(a.id) >= 0;
      var isolated = a.quarantine && a.quarantine.quarantined;
      var lintBadge = '';
      if (a.lint && a.lint.status === 'fail') lintBadge = '<span class="badge err">' + tr('未通过检查', 'Lint failed') + '</span>';
      else if (a.lint && a.lint.status === 'pass') lintBadge = '<span class="badge ok">' + tr('检查通过', 'Lint OK') + '</span>';

      html += '<div class="anim-card' + (isAct ? ' active' : '') + (!a.valid ? ' invalid' : '') + '">' +
        (a.thumbnail ? '<img class="anim-thumb" src="' + esc(a.thumbnail) + '" alt="' + esc(a.id) + '" />' : '<div class="anim-thumb"></div>') +
        '<div class="anim-body">' +
        '<div class="anim-head"><span class="anim-name">' + esc(locText(a.name) || a.id) + '</span>' +
        '<span class="badge ' + (a.source === 'builtin' ? 'subtle' : 'info') + '">' + (a.source === 'builtin' ? tr('内置', 'Built-in') : tr('用户', 'User')) + '</span></div>' +
        '<div class="anim-desc">' + esc(locText(a.description)) + '</div>' +
        '<div class="anim-tags">' +
        (isAct ? '<span class="badge info">' + tr('当前', 'Active') + '</span>' : '') +
        (a.version ? '<span class="badge subtle">v' + esc(a.version) + '</span>' : '') +
        (Array.isArray(a.modes) ? a.modes.map(function (m) { return '<span class="badge subtle">' + esc(m) + '</span>'; }).join('') : '') +
        lintBadge + (isolated ? '<span class="badge warn">' + tr('已隔离', 'Quarantined') + '</span>' : '') + '</div>' +
        (isolated ? '<div class="field-err">' + esc(a.quarantine.lastReason || '') + '</div>' : '') +
        (!a.valid ? '<div class="field-err">' + tr('无效原因：', 'Invalid: ') + esc(a.invalidReason) + '</div>' : '') +
        (sel !== 'fixed' && a.valid ? '<label style="display:flex;align-items:center;gap:6px;font-size:12px"><input type="checkbox" class="pool-chk" data-id="' + esc(a.id) + '" ' + (inPool ? 'checked' : '') + ' /> ' + tr('加入轮换池', 'Include in pool') + '</label>' : '') +
        '<div class="anim-actions">' +
        (isolated ? '<button class="btn btn-sm act-retry" data-id="' + esc(a.id) + '">' + tr('重置隔离并重试', 'Reset quarantine and retry') + '</button>' : '') +
        '<button class="btn btn-primary btn-sm act-set" data-id="' + esc(a.id) + '"' + (!a.valid || isAct ? ' disabled' : '') + '>' + tr('设为当前', 'Set active') + '</button>' +
        '<button class="btn btn-sm act-preview" data-id="' + esc(a.id) + '"' + (!a.valid ? ' disabled' : '') + '>' + tr('预览', 'Preview') + '</button>' +
        '<button class="btn btn-sm act-params" data-id="' + esc(a.id) + '"' + (!a.valid ? ' disabled' : '') + '>' + tr('参数', 'Params') + '</button>' +
        '</div></div></div>';
    });
    html += '</div>';

    if (orphans.length > 0) {
      html += '<div class="card" style="margin-top:12px;display:flex;align-items:center;justify-content:space-between">' +
        '<span>' + tr('检测到已删除动画残留的参数覆盖：', 'Orphan overrides found: ') + esc(orphans.join(', ')) + '</span>' +
        '<button id="btn-clean-orphans" class="btn btn-danger btn-sm">' + tr('清理', 'Clean up') + '</button></div>';
    }

    var root = document.getElementById('tab-content');
    root.innerHTML = html;

    root.querySelectorAll('.act-retry').forEach(function (btn) {
      btn.addEventListener('click', function () {
        btn.disabled = true;
        callTool('splash_reset_quarantine', { id: btn.dataset.id }).then(function (result) {
          if (result.isError) throw new Error(result.content[0].text);
          return callTool('splash_preview', { animation: btn.dataset.id });
        }).then(function (result) {
          if (result.isError) throw new Error(result.content[0].text);
          showToast(tr('隔离已解除，正在预览', 'Quarantine cleared. Preview started.'));
          loadCurrentTab();
        }).catch(function (err) {
          showToast(err.message || String(err), true);
          loadCurrentTab();
        });
      });
    });

    root.querySelectorAll('[data-sel]').forEach(function (btn) {
      btn.addEventListener('click', function () {
        callTool('splash_set_animation', { selection: btn.dataset.sel }).then(function () {
          showToast(tr('已切换选择方式', 'Selection mode updated'));
          loadCurrentTab();
        });
      });
    });

    root.querySelectorAll('.act-set').forEach(function (btn) {
      btn.addEventListener('click', function () {
        callTool('splash_set_animation', { active: btn.dataset.id }).then(function () {
          showToast(tr('已设为当前动画', 'Active animation updated'));
          loadCurrentTab();
        });
      });
    });

    root.querySelectorAll('.act-preview').forEach(function (btn) {
      btn.addEventListener('click', function () {
        callTool('splash_preview', { animation: btn.dataset.id }).then(function (r) {
          if (r.isError) showToast((r.content && r.content[0] && r.content[0].text) || tr('预览失败', 'Preview failed'), true);
          else showToast(tr('已启动预览', 'Preview started'));
        });
      });
    });

    root.querySelectorAll('.act-params').forEach(function (btn) {
      btn.addEventListener('click', function () { openAnimDrawer(btn.dataset.id); });
    });

    root.querySelectorAll('.pool-chk').forEach(function (chk) {
      chk.addEventListener('change', function () {
        var nextPool = [];
        root.querySelectorAll('.pool-chk:checked').forEach(function (c) { nextPool.push(c.dataset.id); });
        callTool('splash_set_animation', { pool: nextPool }).then(function () {
          showToast(tr('已更新轮换池', 'Pool updated'));
        });
      });
    });

    document.getElementById('btn-open-anims').addEventListener('click', function () {
      callTool('splash_open_folder', { target: 'animations' });
    });
    document.getElementById('btn-refresh-anims').addEventListener('click', loadCurrentTab);
    document.getElementById('btn-dev-guide').addEventListener('click', function () {
      var guidePath = (state.overview && state.overview.paths && state.overview.paths.guidePath) || '';
      if (!guidePath) { showToast('docs/ANIMATION-GUIDE.md'); return; }
      var uri = 'file:///' + guidePath.replace(/\\/g, '/').replace(/^\/+/, '');
      try {
        app.request({ method: 'com.google.antigravity/toggle-aux-pane', params: { tabType: 'fileView', uri: uri } })
          .then(function (res) { if (res && res.isError) showToast(guidePath); }, function () { showToast(guidePath); });
      } catch (_) {
        showToast(guidePath);
      }
    });

    var cleanBtn = document.getElementById('btn-clean-orphans');
    if (cleanBtn) {
      cleanBtn.addEventListener('click', function () {
        var ovPatch = {};
        orphans.forEach(function (oid) { ovPatch[oid] = null; });
        callTool('splash_update_config', { patch: { animation: { overrides: ovPatch } } }).then(function () {
          showToast(tr('已清理孤立覆盖', 'Orphan overrides cleaned'));
          loadCurrentTab();
        });
      });
    }
  }

  function openAnimDrawer(animId) {
    var anim = (state.animations && state.animations.animations || []).find(function (a) { return a.id === animId; });
    if (!anim) return;
    state.drawerAnimId = animId;
    document.getElementById('drawer-title').textContent = (locText(anim.name) || anim.id) + ' · ' + tr('参数与时长', 'Params & Timings');
    var body = document.getElementById('drawer-body');
    var ovT = (anim.overrides && anim.overrides.timings) || {};
    var ovP = (anim.overrides && anim.overrides.params) || {};

    var html = '';
    if (anim.paramsSchema && anim.paramsSchema.properties && Object.keys(anim.paramsSchema.properties).length > 0) {
      html += '<div class="field-group"><div class="field-group-title">' + tr('动画参数', 'Parameters') + '</div>';
      html += renderSchemaProps(anim.paramsSchema.properties, ovP, 'params');
      html += '</div>';
    }
    if (anim.timingsSchema && anim.timingsSchema.properties && Object.keys(anim.timingsSchema.properties).length > 0) {
      html += '<div class="field-group"><div class="field-group-title">' + tr('时间轴时长', 'Timings') + '</div>';
      html += renderSchemaProps(anim.timingsSchema.properties, ovT, 'timings');
      html += '</div>';
    }
    if (!html) html = '<div style="color:var(--fg-2)">' + tr('该动画没有可配置参数。', 'No configurable parameters.') + '</div>';
    body.innerHTML = html;
    document.getElementById('drawer-backdrop').classList.remove('hidden');
    bindSliderRealtime(body);

    var saveDebounced = debounce(function () {
      var timingsOut = {}, paramsOut = {};
      body.querySelectorAll('[data-bucket]').forEach(function (inp) {
        var val = readControlValue(inp);
        if (inp.dataset.bucket === 'timings') timingsOut[inp.dataset.key] = val;
        else paramsOut[inp.dataset.key] = val;
      });
      callTool('splash_set_animation_overrides', { id: animId, timings: timingsOut, params: paramsOut }).then(function (r) {
        if (r.isError) showToast((r.content && r.content[0] && r.content[0].text) || tr('保存失败', 'Save failed'), true);
        else showToast(tr('已保存参数', 'Parameters saved'));
      });
    }, 350);

    body.querySelectorAll('[data-bucket]').forEach(function (inp) {
      inp.addEventListener('input', saveDebounced);
      inp.addEventListener('change', saveDebounced);
    });
  }

  function renderSchemaProps(props, currentObj, bucket) {
    var keys = Object.keys(props).sort(function (a, b) { return (props[a]['x-order'] || 99) - (props[b]['x-order'] || 99); });
    return keys.map(function (k) {
      var s = props[k];
      var val = currentObj.hasOwnProperty(k) ? currentObj[k] : s.default;
      return '<div class="field-row"><div class="field-top"><span class="field-label">' + esc(locText(s['x-title']) || k) +
        (s['x-unit'] ? ' <span style="color:var(--fg-3)">(' + esc(s['x-unit']) + ')</span>' : '') + '</span>' +
        buildControlHtml(s, val, 'data-bucket="' + bucket + '" data-key="' + esc(k) + '"') + '</div>' +
        (s['x-description'] ? '<div class="field-desc">' + esc(locText(s['x-description'])) + '</div>' : '') + '</div>';
    }).join('');
  }

  // ==================== 4. Settings (Schema-driven) ====================
  function renderSettings(keepAdvOpen) {
    var cd = state.configData;
    if (!cd || !cd.schema) return;
    var eff = cd.effective || {};
    var defs = cd.defaults || {};
    var schema = cd.schema;
    var sys = cd.system || {};
    var sysReducedMotion = Boolean(sys.reducedMotion);
    var rmOverrideActive = Boolean(getByPath(eff, 'playback.respectReducedMotion') && sysReducedMotion);

    var groups = {
      basic: { title: tr('基础', 'Basic'), fields: [] },
      playback: { title: tr('播放体验', 'Playback'), fields: [] },
      appearance: { title: tr('外观与窗口', 'Appearance & Window'), fields: [] },
      advanced: { title: tr('高级设置', 'Advanced Settings'), fields: [] }
    };

    function collectFields(props, prefix) {
      Object.keys(props || {}).forEach(function (k) {
        var s = props[k];
        if (!s || s['x-hidden']) return;
        var path = prefix ? (prefix + '.' + k) : k;
        if (s.type === 'object' && s.properties) {
          collectFields(s.properties, path);
        } else {
          var g = s['x-group'] || (s['x-advanced'] ? 'advanced' : 'basic');
          if (g === 'window' || g === 'theme') g = 'appearance';
          if (g === 'readiness') g = 'advanced';
          if (!groups[g]) g = 'advanced';
          var subGroup = s['x-subGroup'] || (path.indexOf('.') > 0 ? path.split('.')[0] : 'other');
          groups[g].fields.push({ path: path, schema: s, order: s['x-order'] || 99, subGroup: subGroup });
        }
      });
    }
    collectFields(schema.properties, '');

    function isFieldVisible(f) {
      if (f.path === 'playback.fullPlaysBeforeCompact' && rmOverrideActive) return false;
      return evalShowWhen(f.schema['x-showWhen'], eff);
    }

    var html = '<div class="toolbar">' +
      '<span class="settings-hint">' + tr('所有修改自动保存，下次冷启动生效', 'Changes auto-save for the next cold start') + '</span>' +
      '<div class="toolbar-group">' +
      '<button id="btn-save-preview" class="btn btn-primary btn-sm">' + tr('立即预览当前效果', 'Preview now') + '</button>' +
      '</div></div>';

    ['basic', 'playback', 'appearance'].forEach(function (gk) {
      var grp = groups[gk];
      var visibleFields = grp.fields.filter(isFieldVisible);
      if (visibleFields.length === 0) return;
      visibleFields.sort(function (a, b) { return a.order - b.order; });
      html += '<div class="field-group"><div class="field-group-title">' + esc(grp.title) + '</div>' +
        visibleFields.map(function (f) { return renderConfigField(f, eff, defs, sysReducedMotion, rmOverrideActive); }).join('') + '</div>';
    });

    var advVisible = groups.advanced.fields.filter(isFieldVisible);
    if (advVisible.length > 0) {
      var subOrder = ['window', 'readiness', 'theme', 'runtimeTimings', 'app', 'stats', 'debug', 'other'];
      var subTitles = {
        window: tr('窗口微调', 'Window Tuning'),
        readiness: tr('等待与就绪', 'Readiness & Wait'),
        theme: tr('退场光晕颜色', 'Exit Bloom Colors'),
        runtimeTimings: tr('公共时长', 'Runtime Timings'),
        app: tr('应用路径覆盖', 'Application Paths'),
        stats: tr('统计保留', 'Statistics'),
        debug: tr('调试选项', 'Debug'),
        other: tr('其他', 'Other')
      };
      var subBuckets = {};
      advVisible.forEach(function (f) {
        var sk = subOrder.indexOf(f.subGroup) >= 0 ? f.subGroup : 'other';
        if (!subBuckets[sk]) subBuckets[sk] = [];
        subBuckets[sk].push(f);
      });
      var advInner = '';
      subOrder.forEach(function (sk) {
        var list = subBuckets[sk];
        if (!list || list.length === 0) return;
        list.sort(function (a, b) { return a.order - b.order; });
        advInner += '<div class="adv-sub-title">' + esc(subTitles[sk] || sk) + '</div>' +
          list.map(function (f) { return renderConfigField(f, eff, defs, sysReducedMotion, rmOverrideActive); }).join('');
      });
      html += '<details class="adv-details"' + (keepAdvOpen ? ' open' : '') + '><summary>' +
        esc(groups.advanced.title) + ' (' + advVisible.length + ')' +
        '</summary><div style="margin-top:6px">' + advInner + '</div></details>';
    }

    html += '<div class="toolbar" style="margin-top:16px">' +
      '<span class="settings-hint">' + tr('如配置混乱，可随时一键还原', 'Restore all settings to factory defaults anytime') + '</span>' +
      '<button id="btn-reset-all" class="btn btn-danger btn-sm">' + tr('全部恢复默认', 'Reset all to defaults') + '</button></div>';

    var root = document.getElementById('tab-content');
    root.innerHTML = html;
    bindSliderRealtime(root);

    function saveField(path, val, shouldRerender) {
      var patch = buildPatchFromPath(path, val);
      var advEl = root.querySelector('details.adv-details');
      var advOpen = Boolean(advEl && advEl.open);
      callTool('splash_update_config', { patch: patch }).then(function (r) {
        var sc = r.structuredContent || {};
        if (sc.ok) {
          state.configData.effective = sc.config;
          delete state.fieldErrors[path];
          if (shouldRerender) {
            renderSettings(advOpen);
          } else {
            var errEl = root.querySelector('[data-err-for="' + path + '"]');
            if (errEl) errEl.textContent = '';
          }
          showToast(tr('已保存，下次冷启动生效', 'Saved for next cold start'));
        } else {
          var msg = (sc.errors && sc.errors[0] && sc.errors[0].message) || tr('校验失败', 'Validation failed');
          state.fieldErrors[path] = msg;
          var errEl2 = root.querySelector('[data-err-for="' + path + '"]');
          if (errEl2) errEl2.textContent = msg;
          showToast(msg, true);
        }
      });
    }

    root.querySelectorAll('[data-cfg-path]').forEach(function (inp) {
      var path = inp.dataset.cfgPath;
      if (inp.dataset.segControl === '1') {
        inp.querySelectorAll('.seg-btn').forEach(function (btn) {
          btn.addEventListener('click', function () {
            if (btn.disabled) return;
            var val = btn.dataset.segVal;
            saveField(path, val, true);
          });
        });
        return;
      }
      var isImmediate = (inp.type === 'checkbox' || inp.tagName === 'SELECT');
      var handler = function () {
        var val = readControlValue(inp);
        saveField(path, val, isImmediate);
      };
      if (isImmediate) inp.addEventListener('change', handler);
      else inp.addEventListener('input', debounce(handler, 400));
    });

    root.querySelectorAll('.field-reset-btn').forEach(function (btn) {
      btn.addEventListener('click', function () {
        var path = btn.dataset.resetPath;
        var defVal = getByPath(defs, path);
        var advEl = root.querySelector('details.adv-details');
        var advOpen = Boolean(advEl && advEl.open);
        callTool('splash_update_config', { patch: buildPatchFromPath(path, defVal) }).then(function (r) {
          var sc = r.structuredContent || {};
          if (sc.ok && sc.config) state.configData.effective = sc.config;
          showToast(tr('已恢复默认值', 'Reset to default'));
          renderSettings(advOpen);
        });
      });
    });

    document.getElementById('btn-save-preview').addEventListener('click', function () {
      callTool('splash_preview', {}).then(function (r) {
        if (r.isError) showToast((r.content && r.content[0] && r.content[0].text) || tr('预览失败', 'Preview failed'), true);
        else showToast(tr('已启动预览', 'Preview started'));
      });
    });

    var resetConfirm = false;
    var resetBtn = document.getElementById('btn-reset-all');
    resetBtn.addEventListener('click', function () {
      if (!resetConfirm) {
        resetConfirm = true;
        resetBtn.textContent = tr('再次点击确认重置', 'Click again to confirm');
        setTimeout(function () { resetConfirm = false; resetBtn.textContent = tr('全部恢复默认', 'Reset all to defaults'); }, 4000);
        return;
      }
      callTool('splash_reset_config', { section: 'all' }).then(function () {
        showToast(tr('已全部恢复默认', 'All settings reset'));
        loadCurrentTab();
      });
    });
  }

  function renderConfigField(f, eff, defs, sysReducedMotion, rmOverrideActive) {
    var s = f.schema;
    var savedVal = getByPath(eff, f.path);
    if (savedVal === undefined) savedVal = s.default;
    var defVal = getByPath(defs, f.path);
    var modified = JSON.stringify(savedVal) !== JSON.stringify(defVal);
    var err = state.fieldErrors[f.path] || '';

    var isLockedPlayMode = (f.path === 'playback.playMode' && rmOverrideActive);
    var displayVal = isLockedPlayMode ? 'minimal' : savedVal;

    var extraBadge = '';
    if (f.path === 'playback.respectReducedMotion') {
      extraBadge = sysReducedMotion
        ? ' <span class="badge warn">' + tr('系统当前：已开启', 'OS: Enabled') + '</span>'
        : ' <span class="badge subtle">' + tr('系统当前：未开启', 'OS: Off') + '</span>';
    }

    var linkageBanner = '';
    if (isLockedPlayMode) {
      linkageBanner = '<div class="info-banner warn">' +
        tr(
          '已检测到系统开启“减少动态效果”，当前自动以「极简」模式播放；关闭下方“遵循系统减少动态效果”开关或系统设置后，将自动恢复原模式（' + labelPlayMode(savedVal) + '）。',
          'OS Reduced Motion is active, so Minimal mode is applied automatically. Turning off the toggle below or OS Reduced Motion will restore your saved mode (' + labelPlayMode(savedVal) + ').'
        ) + '</div>';
    }

    return '<div class="field-row">' +
      '<div class="field-top">' +
      '<span class="field-label">' + (modified ? '<span class="mod-dot" title="' + tr('已修改', 'Modified') + '"></span>' : '') +
      esc(locText(s['x-title']) || f.path) +
      (s['x-unit'] ? ' <span style="color:var(--fg-3)">(' + esc(s['x-unit']) + ')</span>' : '') +
      extraBadge + '</span>' +
      '<div style="display:flex;align-items:center;gap:6px">' +
      buildControlHtml(s, displayVal, 'data-cfg-path="' + esc(f.path) + '" data-stype="' + esc(s.type) + '"', isLockedPlayMode) +
      (modified && !isLockedPlayMode ? '<button class="btn btn-ghost btn-sm field-reset-btn" data-reset-path="' + esc(f.path) + '" title="' + tr('恢复默认', 'Reset') + '">↺</button>' : '') +
      '</div></div>' +
      linkageBanner +
      (s['x-description'] ? '<div class="field-desc">' + esc(locText(s['x-description'])) + '</div>' : '') +
      '<div class="field-err" data-err-for="' + esc(f.path) + '">' + esc(err) + '</div>' +
      '</div>';
  }

  function buildControlHtml(s, val, attrs, isDisabled) {
    var w = s['x-widget'] || '';
    if (s.type === 'boolean' || w === 'toggle') {
      return '<label class="switch"><input type="checkbox" ' + attrs + (val ? ' checked' : '') + (isDisabled ? ' disabled' : '') + ' /><span class="switch-slider"></span></label>';
    }
    if (Array.isArray(s.enum) && w === 'segmented') {
      var segLabels = s['x-enumLabels'] || {};
      return '<div class="segmented' + (isDisabled ? ' locked' : '') + '" data-seg-control="1" ' + attrs + '>' +
        s.enum.map(function (ev) {
          var lbl = segLabels[ev] ? locText(segLabels[ev]) : ev;
          var active = String(val) === String(ev);
          return '<button type="button" class="seg-btn' + (active ? ' active' : '') + '" data-seg-val="' + esc(ev) + '"' + (isDisabled ? ' disabled' : '') + '>' + esc(lbl) + '</button>';
        }).join('') + '</div>';
    }
    if (Array.isArray(s.enum)) {
      var labels = s['x-enumLabels'] || {};
      return '<select ' + attrs + (isDisabled ? ' disabled' : '') + '>' + s.enum.map(function (ev) {
        var lbl = labels[ev] ? locText(labels[ev]) : ev;
        return '<option value="' + esc(ev) + '"' + (String(val) === String(ev) ? ' selected' : '') + '>' + esc(lbl) + '</option>';
      }).join('') + '</select>';
    }
    if (w === 'color') {
      return '<input type="color" ' + attrs + ' value="' + esc(val || '#ffffff') + '" />';
    }
    if (w === 'slider' && (s.type === 'number' || s.type === 'integer')) {
      var minVal = s.minimum !== undefined ? s.minimum : 0;
      var maxVal = s.maximum !== undefined ? s.maximum : 100;
      var unit = s['x-unit'] || '';
      var isLogCenter = s['x-scale'] === 'log-center' && minVal > 0 && maxVal > minVal;
      if (isLogCenter) {
        var centerVal = (s['x-center'] !== undefined && s['x-center'] > minVal && s['x-center'] < maxVal)
          ? s['x-center']
          : ((s.default !== undefined && s.default > minVal && s.default < maxVal) ? s.default : Math.sqrt(minVal * maxVal));
        var pos = roundClean(valueToSliderPos(val, minVal, maxVal, centerVal), 4);
        var dispVal = formatSliderValue(val, unit, true, 0.01);
        return '<div class="slider-wrap">' +
          '<div class="slider-track-col">' +
            '<input type="range" ' + attrs + ' data-scale="log-center" data-min="' + esc(minVal) + '" data-max="' + esc(maxVal) + '" data-center="' + esc(centerVal) + '" data-unit="' + esc(unit) + '" min="-1" max="1" step="0.025" value="' + esc(pos) + '" />' +
            '<div class="slider-ticks">' +
              '<span>' + esc(minVal + unit) + '</span>' +
              '<button type="button" class="slider-tick-center" title="' + tr('点击恢复基准速率', 'Click to reset to normal speed') + '">' + esc(centerVal.toFixed(1) + unit) + '</button>' +
              '<span>' + esc(maxVal + unit) + '</span>' +
            '</div>' +
          '</div>' +
          '<span class="slider-val">' + esc(dispVal) + '</span>' +
        '</div>';
      }
      var stepVal = s['x-step'] || (s.type === 'integer' ? 1 : 0.05);
      var dispLinear = formatSliderValue(val, unit, false, stepVal);
      return '<div class="slider-wrap">' +
        '<input type="range" ' + attrs + ' data-unit="' + esc(unit) + '" min="' + esc(minVal) + '" max="' + esc(maxVal) + '" step="' + esc(stepVal) + '" value="' + esc(val) + '" />' +
        '<span class="slider-val">' + esc(dispLinear) + '</span>' +
      '</div>';
    }
    if (s.type === 'integer' || s.type === 'number') {
      return '<input type="number" ' + attrs + ' min="' + (s.minimum !== undefined ? s.minimum : '') + '" max="' + (s.maximum !== undefined ? s.maximum : '') + '" step="' + (s['x-step'] || (s.type === 'integer' ? 1 : 0.1)) + '" value="' + esc(val) + '" style="width:96px" />';
    }
    return '<input type="text" ' + attrs + ' value="' + esc(val || '') + '" style="width:180px" />';
  }

  function roundClean(n, decimals) {
    var p = Math.pow(10, decimals);
    return Math.round(n * p) / p;
  }

  function stepDecimals(step) {
    var s = String(step || 0.05);
    var dot = s.indexOf('.');
    return dot < 0 ? 0 : Math.min(4, s.length - dot - 1);
  }

  function valueToSliderPos(val, min, max, center) {
    var v = Number(val);
    if (!isFinite(v)) v = center;
    v = Math.max(min, Math.min(max, v));
    if (v === center) return 0;
    if (v < center) {
      if (min >= center || min <= 0) return 0;
      return -Math.log(v / center) / Math.log(min / center);
    }
    if (max <= center) return 0;
    return Math.log(v / center) / Math.log(max / center);
  }

  function sliderPosToValue(inp) {
    if (inp.dataset.scale === 'log-center') {
      var u = Number(inp.value);
      var min = Number(inp.dataset.min);
      var max = Number(inp.dataset.max);
      var center = Number(inp.dataset.center);
      if (!isFinite(u) || Math.abs(u) < 1e-6) return center;
      var raw = u < 0
        ? center * Math.pow(min / center, -u)
        : center * Math.pow(max / center, u);
      raw = Math.max(min, Math.min(max, raw));
      return roundClean(raw, 2);
    }
    var n = Number(inp.value);
    if (inp.dataset.stype === 'integer') return Math.round(n);
    return roundClean(n, stepDecimals(inp.step));
  }

  function formatSliderValue(val, unit, isLogCenter, step) {
    var text;
    if (isLogCenter) {
      text = Number(val).toFixed(2);
    } else {
      var dec = stepDecimals(step);
      text = dec > 0 ? Number(val).toFixed(dec) : String(Math.round(Number(val)));
    }
    return unit ? (text + unit) : text;
  }

  function bindSliderRealtime(container) {
    container.querySelectorAll('input[type="range"]').forEach(function (inp) {
      var wrap = inp.closest('.slider-wrap');
      if (!wrap) return;
      var valEl = wrap.querySelector('.slider-val');
      var unit = inp.dataset.unit || '';
      var isLog = inp.dataset.scale === 'log-center';
      inp.addEventListener('input', function () {
        if (!valEl) return;
        valEl.textContent = formatSliderValue(sliderPosToValue(inp), unit, isLog, inp.step);
      });
      var centerBtn = wrap.querySelector('.slider-tick-center');
      if (centerBtn) {
        centerBtn.addEventListener('click', function () {
          inp.value = '0';
          inp.dispatchEvent(new Event('input', { bubbles: true }));
        });
      }
    });
  }

  function readControlValue(inp) {
    if (inp.type === 'checkbox') return inp.checked;
    if (inp.type === 'range') return sliderPosToValue(inp);
    if (inp.type === 'number') {
      var n = Number(inp.value);
      return inp.dataset.stype === 'integer' ? Math.round(n) : n;
    }
    return inp.value;
  }

  // ==================== 5. Maintenance ====================
  function renderMaintenance() {
    var ov = state.overview || {};
    var sc = ov.shortcuts || {};
    var isMac = isMacSystem(ov);
    var scList = Array.isArray(sc.shortcuts) ? sc.shortcuts : [];
    var uninstallCmd = (ov.paths && ov.paths.uninstallCommand) || '& (Join-Path (Get-Content "$env:LOCALAPPDATA\\AntigravitySplash\\install-info.json" -Raw | ConvertFrom-Json).runtimeDir "tools\\uninstall.ps1") -RemoveAll';

    var html = '';
    if (isMac) {
      html += '<div class="card"><div class="card-title"><span>' + tr('冷启动监听代理 (LaunchAgent)', 'Cold-Start Agent (LaunchAgent)') + '</span>' +
        '<button id="mt-repair" class="btn btn-primary btn-sm">' + tr('重载监听代理', 'Reload Agent') + '</button></div>' +
        '<div class="kv-row"><span class="kv-k">' + tr('原生启动器 (.app)', 'Native Launcher (.app)') + '</span><span class="kv-v"><span class="badge ' + (sc.macAppInstalled ? 'ok' : 'err') + '">' + (sc.macAppInstalled ? tr('已安装', 'Installed') : tr('未找到', 'Missing')) + '</span></span></div>' +
        '<div class="kv-row"><span class="kv-k">' + tr('后台监听 (local.antigravity.splash-agent)', 'Background Agent') + '</span><span class="kv-v"><span class="badge ' + (sc.macAgentInstalled ? 'ok' : 'warn') + '">' + (sc.macAgentInstalled ? tr('已启用', 'Enabled') : tr('未启用', 'Disabled')) + '</span></span></div>' +
        '</div>';
    } else {
      html += '<div class="card"><div class="card-title"><span>' + tr('快捷方式状态', 'Shortcuts') + '</span>' +
        '<button id="mt-repair" class="btn btn-primary btn-sm">' + tr('修复快捷方式', 'Repair') + '</button></div>' +
        '<div class="table-scroll"><table class="data-table"><thead><tr><th>' + tr('位置', 'Location') + '</th><th>' + tr('状态', 'Status') + '</th><th>AUMID</th></tr></thead><tbody>';
      scList.forEach(function (s) {
        var b = s.status === 'ok' ? 'ok' : (s.status === 'overwritten' ? 'warn' : 'err');
        html += '<tr><td>' + esc(s.name) + '</td><td><span class="badge ' + b + '">' + esc(s.status) + '</span></td><td>' + (s.aumidOk ? '✓' : esc(s.aumid || '-')) + '</td></tr>';
      });
      html += '</tbody></table></div></div>';
    }

    html += '<div class="card"><div class="card-title"><span>' + tr('目录与诊断', 'Folders & Diagnostics') + '</span></div>' +
      '<div class="toolbar-group">' +
      '<button class="btn btn-sm mt-folder" data-target="data">' + tr('数据目录', 'Data folder') + '</button>' +
      '<button class="btn btn-sm mt-folder" data-target="logs">' + tr('日志目录', 'Logs folder') + '</button>' +
      '<button class="btn btn-sm mt-folder" data-target="animations">' + tr('用户动画目录', 'Animations folder') + '</button>' +
      '<button class="btn btn-sm mt-folder" data-target="runtime">' + tr('运行时目录', 'Runtime folder') + '</button>' +
      '</div>' +
      '<p>' + tr('诊断包包含以下文件（如存在）', 'Diagnostic files, when present') + '</p>' +
      '<ul class="diagnostic-files">' + [
        'splash-config.json', 'state.json', 'install-info.json', 'last-run.log', 'mcp.log',
        'runs.jsonl', '.lint-cache.json', 'diagnostics.json'
      ].concat(isMac ? ['agent.log'] : []).map(function (name) { return '<li><code>' + name + '</code></li>'; }).join('') + '</ul>' +
      '<label class="chk-row"><input type="checkbox" id="mt-diag-redact" checked /> ' +
      tr('脱敏本地用户名路径和转发参数', 'Redact local user paths and forwarded arguments') + '</label>' +
      '<button id="mt-diag" class="btn btn-primary btn-sm">' + tr('导出诊断包 (.zip)', 'Export diagnostics (.zip)') + '</button>' +
      '<p id="mt-diag-path" role="status"></p></div>';

    html += '<div class="card"><div class="card-title"><span>' + tr('重启插件后台', 'Restart MCP Server') + '</span></div>' +
      '<p style="color:var(--fg-2);font-size:12px">' + tr('升级插件后，请在 Antigravity 的 “MCP Servers” 设置中重启 antigravity-splash_splash 服务以加载新版本。', 'After upgrading, restart antigravity-splash_splash in Antigravity MCP Servers settings.') + '</p></div>';

    html += '<div class="card"><div class="card-title"><span>' + tr('一键卸载', 'One-Click Uninstall') + '</span></div>' +
      '<p style="color:var(--fg-2);font-size:12px">' +
      (isMac
        ? tr('将自动停止并移除后台监听代理、AntigravitySplash.app 与本插件，不会修改原版 Antigravity.app。', 'Automatically removes the background agent, AntigravitySplash.app, and this plugin without touching Antigravity.app.')
        : tr('将自动还原桌面、开始菜单与任务栏快捷方式回原版 Antigravity，并移除启动器与插件。', 'Automatically restores Desktop, Start Menu, and Taskbar shortcuts to Antigravity and removes the launcher and plugin.')) +
      '</p>' +
      '<div class="uninstall-actions">' +
      '<label class="chk-row"><input id="mt-keep-data" type="checkbox" checked /> ' + tr('保留我的个人配置与自定义动画', 'Keep my config and custom animations') + '</label>' +
      '<button id="mt-uninstall-btn" class="btn btn-danger btn-sm">' + tr('一键卸载开机动画', 'Uninstall Splash') + '</button>' +
      '</div>' +
      '<div id="mt-uninstall-status"></div>' +
      '<details style="margin-top:10px"><summary style="cursor:pointer;font-size:11.5px;color:var(--fg-3)">' + tr('查看手动卸载命令（备选）', 'Manual uninstall command (fallback)') + '</summary>' +
      '<div style="display:flex;align-items:center;gap:6px;margin-top:6px">' +
      '<div class="code-box" id="uninst-cmd" style="flex:1">' + esc(uninstallCmd) + '</div>' +
      '<button id="mt-copy-uninst" class="btn btn-sm">' + tr('复制', 'Copy') + '</button></div></details>' +
      '</div>';

    var root = document.getElementById('tab-content');
    root.innerHTML = html;

    document.getElementById('mt-repair').addEventListener('click', function (e) {
      e.target.disabled = true;
      callTool('splash_repair_shortcuts', {}).then(function () {
        showToast(isMac ? tr('监听代理已重载', 'Agent reloaded') : tr('修复完成', 'Repair finished'));
        loadCurrentTab();
      }, function (err) { e.target.disabled = false; showToast(String(err), true); });
    });

    root.querySelectorAll('.mt-folder').forEach(function (b) {
      b.addEventListener('click', function () { callTool('splash_open_folder', { target: b.dataset.target }); });
    });

    document.getElementById('mt-diag').addEventListener('click', function (e) {
      e.target.disabled = true;
      var redact = document.getElementById('mt-diag-redact').checked;
      callTool('splash_export_diagnostics', { redact: redact }).then(function (r) {
        if (r.isError) throw new Error(r.content[0].text);
        var status = document.getElementById('mt-diag-path');
        if (status) status.textContent = r.structuredContent.path;
        showToast(tr('诊断包已导出', 'Diagnostics exported'));
      }).catch(function (err) {
        showToast(err.message || String(err), true);
      }).finally(function () { e.target.disabled = false; });
    });

    var uninstConfirm = false;
    var uninstTimer = null;
    var uninstBtn = document.getElementById('mt-uninstall-btn');
    uninstBtn.addEventListener('click', function () {
      if (!uninstConfirm) {
        uninstConfirm = true;
        uninstBtn.textContent = tr('再次点击确认卸载', 'Click again to confirm');
        uninstBtn.className = 'btn btn-danger-solid btn-sm';
        uninstTimer = setTimeout(function () {
          uninstConfirm = false;
          uninstBtn.textContent = tr('一键卸载开机动画', 'Uninstall Splash');
          uninstBtn.className = 'btn btn-danger btn-sm';
        }, 5000);
        return;
      }
      if (uninstTimer) clearTimeout(uninstTimer);
      uninstBtn.disabled = true;
      uninstBtn.textContent = tr('正在卸载…', 'Uninstalling…');
      var keepUserData = Boolean(document.getElementById('mt-keep-data').checked);
      callTool('splash_uninstall', { confirm: true, keepUserData: keepUserData }).then(function (r) {
        var sc = r.structuredContent || {};
        if (r.isError || !sc.ok) {
          uninstBtn.disabled = false;
          uninstConfirm = false;
          uninstBtn.textContent = tr('一键卸载开机动画', 'Uninstall Splash');
          uninstBtn.className = 'btn btn-danger btn-sm';
          showToast((r.content && r.content[0] && r.content[0].text) || tr('卸载失败', 'Uninstall failed'), true);
          return;
        }
        document.getElementById('mt-uninstall-status').innerHTML =
          '<div class="info-banner ok">' + tr('后台一键卸载已启动！请稍候 2 秒后重启 Antigravity，开机动画与侧边栏插件即会完全移除。', 'Uninstall started! Restart Antigravity in 2 seconds to finish removing the splash launcher and plugin.') + '</div>';
        uninstBtn.textContent = tr('已启动卸载', 'Uninstall started');
        showToast(tr('已启动一键卸载', 'Uninstall started'));
      }, function (err) {
        uninstBtn.disabled = false;
        uninstConfirm = false;
        uninstBtn.textContent = tr('一键卸载开机动画', 'Uninstall Splash');
        uninstBtn.className = 'btn btn-danger btn-sm';
        showToast(String(err), true);
      });
    });

    document.getElementById('mt-copy-uninst').addEventListener('click', function () {
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(uninstallCmd).then(function () { showToast(tr('已复制卸载命令', 'Copied')); });
      } else {
        showToast(tr('请手动复制上方命令', 'Select and copy the command above'));
      }
    });
  }

  // Helpers
  function getByPath(obj, path) {
    return path.split('.').reduce(function (acc, k) { return acc && acc[k] !== undefined ? acc[k] : undefined; }, obj);
  }
  function buildPatchFromPath(path, val) {
    var parts = path.split('.');
    var root = {}, cur = root;
    for (var i = 0; i < parts.length - 1; i++) { cur[parts[i]] = {}; cur = cur[parts[i]]; }
    cur[parts[parts.length - 1]] = val;
    return root;
  }
  function debounce(fn, ms) {
    var t = null;
    return function () { var a = arguments; if (t) clearTimeout(t); t = setTimeout(function () { fn.apply(null, a); }, ms); };
  }
  function formatTime(iso) {
    if (!iso) return '-';
    try { var d = new Date(iso); return d.toLocaleString(); } catch (_) { return iso; }
  }

  // Static UI listeners
  document.querySelectorAll('.tab-btn').forEach(function (b) {
    b.addEventListener('click', function () { setTab(b.dataset.tab); });
  });
  document.getElementById('btn-quick-preview').addEventListener('click', function () {
    callTool('splash_preview', {}).then(function (r) {
      if (r.isError) showToast((r.content && r.content[0] && r.content[0].text) || tr('预览失败', 'Preview failed'), true);
      else showToast(tr('已启动预览', 'Preview started'));
    });
  });
  document.getElementById('drawer-close').addEventListener('click', function () { document.getElementById('drawer-backdrop').classList.add('hidden'); });
  document.getElementById('drawer-done').addEventListener('click', function () { document.getElementById('drawer-backdrop').classList.add('hidden'); loadCurrentTab(); });
  document.getElementById('drawer-reset').addEventListener('click', function () {
    if (!state.drawerAnimId) return;
    callTool('splash_set_animation_overrides', { id: state.drawerAnimId, reset: true }).then(function () {
      showToast(tr('已恢复动画默认参数', 'Animation defaults restored'));
      document.getElementById('drawer-backdrop').classList.add('hidden');
      loadCurrentTab();
    });
  });

  // Register SDK handlers BEFORE connect() (SPEC §7.2)
  app.ontoolresult = function (result) {
    var sc = result && result.structuredContent;
    if (sc && sc.overview) state.overview = sc.overview;
    if (sc && sc.tab) setTab(sc.tab);
    else if (state.overview && state.tab === 'overview') renderOverview();
  };
  app.onhostcontextchanged = function (ctx) { applyHostContext(ctx); };

  // Connect!
  app.connect().then(function () {
    var ctx = app.getHostContext();
    applyHostContext(ctx);
    var caps = app.getHostCapabilities() || {};
    state.canMessage = Boolean(caps.message);
    updateChromeLabels();
    loadCurrentTab();
  }, function (err) {
    document.getElementById('tab-content').innerHTML = '<div class="error-box">MCP App connect failed: ' + esc(err) + '</div>';
  });
})();
