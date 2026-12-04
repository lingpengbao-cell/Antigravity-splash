using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace AntigravitySplashLauncher
{
    internal sealed class CliOptions
    {
        public bool PreviewMode;
        public bool DevMode;
        public bool ForceSplash;
        public bool ForceInlineFallback;
        public bool DebugOverlay;
        public double? RateOverride;
        public string ModeOverride;
        public string ThemeOverride;
        public string WindowModeOverride;
        public string AnimationOverride;
        public int? SimulateReadyMs;
        public readonly List<string> ForwardArgs = new List<string>();
    }

    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            var runClock = Stopwatch.StartNew();
            EnableDpiAwareness();
            Log.Init();

            CliOptions cli = ParseArgs(args);
            SplashConfig config = SplashConfig.LoadOrBootstrap();
            StateData state = StateStore.Load();

            ApplyCliOverrides(config, cli);

            string targetExe = Paths.ResolveAntigravityExe(config.App.WindowsExePath);
            bool isNonLaunch = cli.PreviewMode || cli.DevMode;
            bool alreadyRunning = !isNonLaunch && AppWindowLocator.IsAntigravityRunning(targetExe);
            bool shouldPlaySplash = isNonLaunch || cli.ForceSplash ||
                                    (config.Enabled && (!config.ColdStartOnly || !alreadyRunning));

            Log.Info(string.Format(
                "Startup: preview={0} dev={1} force={2} enabled={3} coldStartOnly={4} alreadyRunning={5} shouldPlay={6} exe='{7}'",
                cli.PreviewMode, cli.DevMode, cli.ForceSplash, config.Enabled, config.ColdStartOnly, alreadyRunning, shouldPlaySplash, targetExe));

            if (!isNonLaunch)
            {
                LaunchAntigravity(targetExe, cli.ForwardArgs);
            }

            if (!shouldPlaySplash)
            {
                return 0;
            }

            // Prevent duplicate splash playback on rapid double-click (A5)
            bool mutexCreated;
            using (var mutex = new Mutex(true, "Local\\AntigravitySplashLauncherMutex", out mutexCreated))
            {
                if (!mutexCreated && !cli.DevMode)
                {
                    Log.Info("Another splash instance is already active; exiting quietly.");
                    return 0;
                }

                // Scan and select animation
                var catalog = AnimationCatalog.ScanAll();
                bool cursorMutated;
                AnimationInfo selected = AnimationCatalog.SelectAnimation(
                    catalog, config, state, cli.AnimationOverride, isNonLaunch, out cursorMutated);
                AnimationInfo fallbackAnim = catalog.Find(a => a.Valid && a.Id == "gemini-hello")
                    ?? catalog.Find(a => a.Valid && a.Id == "pulse-dots")
                    ?? selected;

                if (selected == null)
                {
                    Log.Error("No valid animations found in " + Paths.BuiltInAnimationsDir);
                    return 0;
                }

                if (cursorMutated)
                {
                    StateStore.Save(state);
                }

                bool reducedMotion = ThemeProbe.DetectReducedMotion();
                string resolvedTheme = ThemeProbe.ResolveExitTheme(config.Theme.ExitTheme);
                string resolvedPlayMode = ResolvePlayMode(config, state, selected.Id, reducedMotion, cli.ModeOverride);
                InitialWindowPlacement placement = AppWindowLocator.ResolveInitialPlacement(config, state, cli.PreviewMode, targetExe);

                Log.Info(string.Format(
                    "Resolved runtime: anim={0} mode={1} theme={2} windowMode={3} reducedMotion={4} rate={5:0.##} animPlayCount={6}",
                    selected.Id, resolvedPlayMode, resolvedTheme, config.Window.Mode, reducedMotion, config.Playback.PlaybackRate, state.GetAnimationPlayCount(selected.Id)));

                var specWarnings = new List<string>();
                var resolvedSpec = selected.BuildResolvedSpec(config, specWarnings);
                var fallbackSpec = fallbackAnim != null ? fallbackAnim.BuildResolvedSpec(config, null) : resolvedSpec;
                foreach (var w in specWarnings) Log.Warn("Animation override warning (" + selected.Id + "): " + w);

                bool modeExplicit = !string.IsNullOrEmpty(cli.ModeOverride);
                string configJson = BuildConfigJson(
                    config, reducedMotion, resolvedTheme, resolvedPlayMode, modeExplicit, cli.PreviewMode, cli.DevMode,
                    resolvedSpec, fallbackSpec, catalog);
                string inlineFallbackHtml = BuildInlineFallbackHtml(configJson, fallbackSpec);

                SplashRunResult result = null;
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                using (var form = new SplashForm(
                    configJson, inlineFallbackHtml, config, placement, targetExe,
                    cli.PreviewMode, cli.DevMode, cli.ForceInlineFallback, cli.SimulateReadyMs, runClock))
                {
                    Application.Run(form);
                    result = form.RunResult;
                }

                if (result != null && !cli.DevMode)
                {
                    if (string.IsNullOrEmpty(result.AnimationId)) result.AnimationId = selected.Id;
                    PersistRunOutcome(cli, config, state, resolvedPlayMode, resolvedTheme, result);
                }
            }

            return 0;
        }

        private static string BuildConfigJson(
            SplashConfig config,
            bool reducedMotion,
            string resolvedTheme,
            string resolvedPlayMode,
            bool modeExplicit,
            bool previewMode,
            bool devMode,
            Dictionary<string, object> resolvedSpec,
            Dictionary<string, object> fallbackSpec,
            List<AnimationInfo> catalog)
        {
            if (!devMode)
            {
                return config.SerializeForJsInjection(
                    Paths.AppVersion, reducedMotion, resolvedTheme, resolvedPlayMode, modeExplicit, previewMode, false,
                    resolvedSpec, fallbackSpec);
            }

            var ser = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
            var baseJson = config.SerializeForJsInjection(
                Paths.AppVersion, reducedMotion, resolvedTheme, resolvedPlayMode, modeExplicit, previewMode, true,
                resolvedSpec, fallbackSpec);
            var root = ser.Deserialize<Dictionary<string, object>>(baseJson);

            var devCatalog = new List<object>();
            foreach (var a in catalog)
            {
                if (!a.Valid) continue;
                devCatalog.Add(a.BuildResolvedSpec(config, null));
            }
            root["devCatalog"] = devCatalog.ToArray();
            string json = ser.Serialize(root);
            return json.Replace("</", "<\\/").Replace("\u2028", "\\u2028").Replace("\u2029", "\\u2029");
        }

        private static string BuildInlineFallbackHtml(string configJson, Dictionary<string, object> fallbackSpec)
        {
            try
            {
                string cssPath = Path.Combine(Paths.RuntimeAssetsDir, "runtime.css");
                string libPath = Path.Combine(Paths.RuntimeAssetsDir, "lib.js");
                string rtPath = Path.Combine(Paths.RuntimeAssetsDir, "runtime.js");
                string inlineId = "pulse-dots";
                string animPath = Path.Combine(Paths.BuiltInAnimationsDir, "pulse-dots", "animation.js");
                if (!File.Exists(animPath))
                {
                    inlineId = "gemini-hello";
                    animPath = Path.Combine(Paths.BuiltInAnimationsDir, "gemini-hello", "animation.js");
                }

                if (File.Exists(cssPath) && File.Exists(libPath) && File.Exists(rtPath) && File.Exists(animPath))
                {
                    // In inline fallback mode, force resolvedAnimation to the inlined built-in animation (pulse-dots) with empty baseUrl
                    var ser = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
                    var cfgObj = ser.Deserialize<Dictionary<string, object>>(configJson);
                    var inlineSpec = (fallbackSpec != null && fallbackSpec.ContainsKey("id") && string.Equals(Convert.ToString(fallbackSpec["id"]), inlineId, StringComparison.Ordinal))
                        ? (Dictionary<string, object>)SchemaValidator.DeepClone(fallbackSpec)
                        : new Dictionary<string, object> { { "id", inlineId }, { "manifest", new Dictionary<string, object>() }, { "params", new Dictionary<string, object>() }, { "timings", new Dictionary<string, object>() } };
                    inlineSpec["baseUrl"] = "";
                    cfgObj["resolvedAnimation"] = inlineSpec;
                    cfgObj["fallbackAnimation"] = inlineSpec;
                    string inlineCfg = ser.Serialize(cfgObj).Replace("</", "<\\/");

                    string css = File.ReadAllText(cssPath, Encoding.UTF8);
                    string libJs = File.ReadAllText(libPath, Encoding.UTF8).Replace("</script", "<\\/script");
                    string rtJs = File.ReadAllText(rtPath, Encoding.UTF8).Replace("</script", "<\\/script");
                    string animJs = File.ReadAllText(animPath, Encoding.UTF8).Replace("</script", "<\\/script");

                    var sb = new StringBuilder(65536);
                    sb.AppendLine("<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"UTF-8\" /><title>Antigravity Splash</title>");
                    sb.AppendLine("<style>").AppendLine(css).AppendLine("</style>");
                    sb.AppendLine("<script>window.__AG_SPLASH_CONFIG__ = " + inlineCfg + ";</script>");
                    sb.AppendLine("</head><body>");
                    sb.AppendLine("<div id=\"ag-splash-overlay\"><div id=\"ag-anim-root\"></div><canvas id=\"ag-splash-canvas\"></canvas><div class=\"ag-skip-hint\">点击、Esc 或空格跳过</div></div>");
                    sb.AppendLine("<div id=\"ag-debug-overlay\"></div>");
                    sb.AppendLine("<script>").AppendLine(libJs).AppendLine("</script>");
                    sb.AppendLine("<script>").AppendLine(rtJs).AppendLine("</script>");
                    sb.AppendLine("<script>").AppendLine(animJs).AppendLine("</script>");
                    sb.AppendLine("</body></html>");
                    return sb.ToString();
                }
            }
            catch (Exception ex)
            {
                Log.Warn("BuildInlineFallbackHtml failed: " + ex.Message);
            }
            return "<!doctype html><html><body style='background:#000'></body></html>";
        }

        private static CliOptions ParseArgs(string[] args)
        {
            var opts = new CliOptions();
            if (args == null) return opts;

            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i] ?? "";
                if (a.Equals("--preview", StringComparison.OrdinalIgnoreCase))
                {
                    opts.PreviewMode = true;
                }
                else if (a.Equals("--dev", StringComparison.OrdinalIgnoreCase))
                {
                    opts.DevMode = true;
                }
                else if (a.Equals("--force-splash", StringComparison.OrdinalIgnoreCase))
                {
                    opts.ForceSplash = true;
                }
                else if (a.Equals("--force-inline-fallback", StringComparison.OrdinalIgnoreCase))
                {
                    opts.ForceInlineFallback = true;
                }
                else if (a.Equals("--debug", StringComparison.OrdinalIgnoreCase))
                {
                    opts.DebugOverlay = true;
                }
                else if (a.Equals("--animation", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                {
                    opts.AnimationOverride = (args[++i] ?? "").Trim();
                }
                else if (a.Equals("--rate", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                {
                    double r;
                    if (double.TryParse(args[++i], NumberStyles.Float, CultureInfo.InvariantCulture, out r) && r > 0.05 && r <= 10.0)
                    {
                        opts.RateOverride = r;
                    }
                }
                else if (a.Equals("--mode", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                {
                    string m = (args[++i] ?? "").Trim().ToLowerInvariant();
                    if (m == "full" || m == "compact" || m == "minimal")
                    {
                        opts.ModeOverride = m;
                    }
                }
                else if (a.Equals("--theme", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                {
                    string th = (args[++i] ?? "").Trim().ToLowerInvariant();
                    if (th == "light" || th == "dark")
                    {
                        opts.ThemeOverride = th;
                    }
                }
                else if (a.Equals("--window", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                {
                    string w = (args[++i] ?? "").Trim();
                    if (w.Equals("matchApp", StringComparison.OrdinalIgnoreCase)) opts.WindowModeOverride = "matchApp";
                    else if (w.Equals("fullscreen", StringComparison.OrdinalIgnoreCase)) opts.WindowModeOverride = "fullscreen";
                }
                else if (a.Equals("--simulate-ready-ms", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                {
                    int ms;
                    if (int.TryParse(args[++i], NumberStyles.Integer, CultureInfo.InvariantCulture, out ms) && ms >= 0)
                    {
                        opts.SimulateReadyMs = ms;
                    }
                }
                else
                {
                    opts.ForwardArgs.Add(a);
                }
            }
            return opts;
        }

        private static void ApplyCliOverrides(SplashConfig config, CliOptions cli)
        {
            if (cli.RateOverride.HasValue) config.Playback.PlaybackRate = cli.RateOverride.Value;
            if (!string.IsNullOrEmpty(cli.ThemeOverride)) config.Theme.ExitTheme = cli.ThemeOverride;
            if (!string.IsNullOrEmpty(cli.WindowModeOverride)) config.Window.Mode = cli.WindowModeOverride;
            if (cli.DebugOverlay) config.Debug.ShowPhaseOverlay = true;
        }

        private static string ResolvePlayMode(SplashConfig config, StateData state, string animId, bool reducedMotion, string cliModeOverride)
        {
            if (!string.IsNullOrEmpty(cliModeOverride))
            {
                return cliModeOverride;
            }
            if (config.Playback.RespectReducedMotion && reducedMotion)
            {
                return "minimal";
            }

            string configured = (config.Playback.PlayMode ?? "auto").ToLowerInvariant();
            if (configured == "full" || configured == "compact" || configured == "minimal")
            {
                return configured;
            }

            // SPEC §3.4: playMode: "auto" counts per animation via playCountByAnimation[id]
            return state.GetAnimationPlayCount(animId) < config.Playback.FullPlaysBeforeCompact ? "full" : "compact";
        }

        private static void PersistRunOutcome(
            CliOptions cli,
            SplashConfig config,
            StateData state,
            string resolvedPlayMode,
            string resolvedTheme,
            SplashRunResult result)
        {
            try
            {
                bool stateDirty = false;
                string actualAnimId = string.IsNullOrEmpty(result.AnimationId) ? "gemini-hello" : result.AnimationId;

                if (!cli.PreviewMode && result.ShouldIncrementPlayCount)
                {
                    state.IncrementAnimationPlayCount(actualAnimId);
                    state.LastAnimationId = actualAnimId;
                    stateDirty = true;
                }

                if (!string.IsNullOrEmpty(resolvedTheme) && state.LastResolvedTheme != resolvedTheme)
                {
                    state.LastResolvedTheme = resolvedTheme;
                    stateDirty = true;
                }

                if (result.DetectedAppWindow != null)
                {
                    var w = result.DetectedAppWindow;
                    state.LastWindowBounds = new WindowBounds
                    {
                        X = w.Bounds.Left,
                        Y = w.Bounds.Top,
                        Width = w.Bounds.Width,
                        Height = w.Bounds.Height,
                        Maximized = w.IsMaximized,
                        Fullscreen = w.IsFullScreen,
                        MonitorId = w.MonitorId ?? ""
                    };
                    stateDirty = true;
                }

                if (!string.IsNullOrEmpty(result.DetectedAppAumid) && state.AppAumid != result.DetectedAppAumid)
                {
                    state.AppAumid = result.DetectedAppAumid;
                    stateDirty = true;
                }

                if (stateDirty)
                {
                    StateStore.Save(state);
                }

                // SPEC §4.4: preview and dev runs are NOT written to runs.jsonl
                if (!cli.PreviewMode && !cli.DevMode)
                {
                    StateStore.AppendRunRecord(new RunRecord
                    {
                        Ts = DateTime.UtcNow.ToString("o"),
                        Version = Paths.AppVersion,
                        AnimationId = actualAnimId,
                        Fallback = result.Fallback,
                        FallbackReason = result.FallbackReason ?? "",
                        Mode = resolvedPlayMode,
                        Theme = resolvedTheme,
                        WindowMode = config.Window.Mode,
                        AppReadyMs = result.AppReadyMs,
                        ExitReason = result.ExitReason,
                        DurationMs = result.DurationMs,
                        AvgFrameMs = result.AvgFrameMs,
                        MaxFrameMs = result.MaxFrameMs
                    }, config.Stats.MaxRuns);
                }
            }
            catch (Exception ex)
            {
                Log.Warn("PersistRunOutcome failed: " + ex.Message);
            }
        }

        private static void EnableDpiAwareness()
        {
            try
            {
                if (!NativeMethods.SetProcessDpiAwarenessContext(NativeMethods.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2))
                {
                    NativeMethods.SetProcessDPIAware();
                }
            }
            catch
            {
                try { NativeMethods.SetProcessDPIAware(); } catch { }
            }
        }

        private static void LaunchAntigravity(string exePath, List<string> args)
        {
            if (string.IsNullOrEmpty(exePath) || !File.Exists(exePath))
            {
                Log.Error("Antigravity executable not found: " + exePath);
                return;
            }

            try
            {
                string quoted = QuoteArgs(args);
                Log.Info("Launching Antigravity: '" + exePath + "' args=" + quoted);
                var psi = new ProcessStartInfo
                {
                    FileName = exePath,
                    Arguments = quoted,
                    WorkingDirectory = Path.GetDirectoryName(exePath) ?? "",
                    UseShellExecute = false
                };
                var proc = Process.Start(psi);
                if (proc != null)
                {
                    try { NativeMethods.AllowSetForegroundWindow(proc.Id); } catch { }
                }
            }
            catch (Exception ex)
            {
                Log.Error("LaunchAntigravity exception: " + ex.Message);
            }
        }

        public static string QuoteArgs(List<string> args)
        {
            if (args == null || args.Count == 0) return "";
            var sb = new StringBuilder();
            for (int i = 0; i < args.Count; i++)
            {
                if (i > 0) sb.Append(' ');
                sb.Append(QuoteSingleArg(args[i] ?? ""));
            }
            return sb.ToString();
        }

        public static string QuoteSingleArg(string arg)
        {
            if (arg.Length == 0) return "\"\"";
            bool needsQuotes = false;
            for (int i = 0; i < arg.Length; i++)
            {
                char c = arg[i];
                if (c == ' ' || c == '\t' || c == '\n' || c == '\v' || c == '"')
                {
                    needsQuotes = true;
                    break;
                }
            }
            if (!needsQuotes) return arg;

            var sb = new StringBuilder(arg.Length + 8);
            sb.Append('"');
            int backslashes = 0;
            for (int i = 0; i < arg.Length; i++)
            {
                char c = arg[i];
                if (c == '\\')
                {
                    backslashes++;
                }
                else if (c == '"')
                {
                    sb.Append('\\', backslashes * 2 + 1);
                    sb.Append('"');
                    backslashes = 0;
                }
                else
                {
                    if (backslashes > 0)
                    {
                        sb.Append('\\', backslashes);
                        backslashes = 0;
                    }
                    sb.Append(c);
                }
            }
            if (backslashes > 0)
            {
                sb.Append('\\', backslashes * 2);
            }
            sb.Append('"');
            return sb.ToString();
        }
    }
}
