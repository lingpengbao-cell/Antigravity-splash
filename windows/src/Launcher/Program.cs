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
            CliOptions cli = ParseArgs(args);
            bool isNonLaunch = cli.PreviewMode || cli.DevMode;
            string targetExe = Paths.ResolveAntigravityExe(SplashConfig.ReadHostPath());
            DateTime launchRequestedAt = DateTime.UtcNow;
            int hostLaunchMs = -1;
            string launchError;
            if (!isNonLaunch && !LaunchAntigravity(targetExe, cli.ForwardArgs, out launchError))
            {
                Log.Init();
                Log.Error("Could not start Antigravity at '" + targetExe + "': " + launchError);
                return 1;
            }
            if (!isNonLaunch) hostLaunchMs = (int)runClock.ElapsedMilliseconds;

            Log.Init();
            SplashConfig config = SplashConfig.LoadOrBootstrap();
            ApplyCliOverrides(config, cli);
            bool alreadyRunning = !isNonLaunch && config.ColdStartOnly &&
                                  AppWindowLocator.IsAntigravityRunning(targetExe, launchRequestedAt);
            bool shouldPlaySplash = isNonLaunch || cli.ForceSplash ||
                                    (config.Enabled && (!config.ColdStartOnly || !alreadyRunning));

            if (!shouldPlaySplash)
            {
                return 0;
            }

            EnableDpiAwareness();

            // Prevent duplicate splash playback on rapid double-click (A5)
            bool mutexCreated;
            using (var mutex = new Mutex(true, "Local\\AntigravitySplashLauncherMutex", out mutexCreated))
            {
                if (!mutexCreated && !cli.DevMode)
                {
                    Log.Info("Another splash instance is already active; exiting quietly.");
                    return 0;
                }

                StateData state = StateStore.Load();
                // Scan and select animation
                var catalog = AnimationCatalog.ScanAll();
                bool cursorMutated;
                AnimationInfo selected = AnimationCatalog.SelectAnimation(
                    catalog, config, state, cli.AnimationOverride, isNonLaunch, out cursorMutated);
                AnimationInfo fallbackAnim = AnimationCatalog.OfflineFallback(catalog) ?? selected;

                if (selected == null)
                {
                    Log.Error("No valid animations found in " + Paths.BuiltInAnimationsDir);
                    return 0;
                }

                if (cursorMutated)
                {
                    try { StateStore.Update(latest => latest.AnimationCursor++); }
                    catch (Exception ex) { Log.Warn("Could not advance animation cursor: " + ex.Message); }
                }

                string selectedDigest = isNonLaunch ? "" : selected.Fingerprint();
                var failure = state.MatchingFailure(selected, selectedDigest);
                QuarantineEntry previous;
                if (!isNonLaunch && failure == null && state.Quarantine.TryGetValue(selected.Id, out previous))
                {
                    string id = selected.Id;
                    try
                    {
                        StateStore.Update(latest =>
                        {
                            QuarantineEntry current;
                            if (latest.Quarantine.TryGetValue(id, out current) && current.Version == previous.Version &&
                                current.Digest == previous.Digest) latest.Quarantine.Remove(id);
                        });
                    }
                    catch (Exception ex) { Log.Warn("Could not clear stale quarantine: " + ex.Message); }
                }
                bool quarantined = !isNonLaunch && failure != null && failure.Quarantined &&
                                   fallbackAnim.Id != selected.Id;
                if (quarantined)
                {
                    selected = fallbackAnim;
                    selectedDigest = selected.Fingerprint();
                }

                bool reducedMotion = ThemeProbe.DetectReducedMotion();
                string resolvedTheme = ThemeProbe.ResolveExitTheme(config.Theme.ExitTheme);
                string resolvedPlayMode = quarantined ? "compact" : ResolvePlayMode(config, state, selected.Id, reducedMotion, cli.ModeOverride);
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
                    cli.PreviewMode, cli.DevMode, cli.ForceInlineFallback, cli.SimulateReadyMs, runClock, selected.Id, fallbackAnim.Id))
                {
                    form.RunResult.AnimationId = selected.Id;
                    form.RunResult.Fallback = quarantined;
                    if (quarantined) form.RunResult.FallbackReason = "quarantined";
                    Application.Run(form);
                    result = form.RunResult;
                }

                if (result != null && !cli.DevMode)
                {
                    if (string.IsNullOrEmpty(result.AnimationId)) result.AnimationId = selected.Id;
                    PersistRunOutcome(cli, config, resolvedPlayMode, resolvedTheme, result, hostLaunchMs, selected, selectedDigest);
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
                string inlineId = AnimationCatalog.OfflineId;
                string animPath = Path.Combine(Paths.BuiltInAnimationsDir, inlineId, "animation.js");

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
                    cfgObj["resolvedPlayMode"] = "compact";
                    string inlineCfg = ser.Serialize(cfgObj).Replace("</", "<\\/")
                        .Replace("\u2028", "\\u2028").Replace("\u2029", "\\u2029");

                    string css = File.ReadAllText(cssPath, Encoding.UTF8);
                    string libJs = File.ReadAllText(libPath, Encoding.UTF8).Replace("</script", "<\\/script");
                    string rtJs = File.ReadAllText(rtPath, Encoding.UTF8).Replace("</script", "<\\/script");
                    string animJs = File.ReadAllText(animPath, Encoding.UTF8).Replace("</script", "<\\/script");

                    var sb = new StringBuilder(65536);
                    sb.AppendLine("<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"UTF-8\" /><title>Antigravity Splash</title>");
                    sb.AppendLine("<style>").AppendLine(css).AppendLine("</style>");
                    sb.AppendLine("<script>window.__AG_SPLASH_CONFIG__ = " + inlineCfg + ";</script>");
                    sb.AppendLine("</head><body>");
                    sb.AppendLine("<div id=\"ag-splash-overlay\"><div id=\"ag-anim-root\"></div><canvas id=\"ag-splash-canvas\"></canvas><button class=\"ag-skip-hint\" type=\"button\" aria-label=\"跳过开机动画 / Skip splash screen\">跳过</button></div>");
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
            string resolvedPlayMode,
            string resolvedTheme,
            SplashRunResult result,
            int hostLaunchMs,
            AnimationInfo selected,
            string selectedDigest)
        {
            try
            {
                string actualAnimId = string.IsNullOrEmpty(result.AnimationId) ? "gemini-hello" : result.AnimationId;
                if (cli.PreviewMode || cli.DevMode) return;
                try
                {
                    StateStore.Update(state =>
                    {
                        if (!string.IsNullOrEmpty(result.FailedPackageReason) &&
                            result.ExitReason != "skipped" && result.ExitReason != "app-timeout")
                            state.RecordFailure(selected, selectedDigest, result.FailedPackageReason);
                        else if (result.FirstFrameMs >= 0 && result.ExitReason == "completed" && actualAnimId == selected.Id &&
                                 state.MatchingFailure(selected, selectedDigest) != null)
                            state.Quarantine.Remove(selected.Id);
                        if (result.ShouldIncrementPlayCount)
                        {
                            state.IncrementAnimationPlayCount(actualAnimId);
                            state.LastAnimationId = actualAnimId;
                        }
                        state.LastResolvedTheme = resolvedTheme;
                        if (result.DetectedAppWindow != null)
                        {
                            var w = result.DetectedAppWindow;
                            state.LastWindowBounds = new WindowBounds
                            {
                                X = w.Bounds.Left, Y = w.Bounds.Top,
                                Width = w.Bounds.Width, Height = w.Bounds.Height,
                                Maximized = w.IsMaximized, Fullscreen = w.IsFullScreen,
                                MonitorId = w.MonitorId ?? ""
                            };
                        }
                        if (!string.IsNullOrEmpty(result.DetectedAppAumid)) state.AppAumid = result.DetectedAppAumid;
                    });
                }
                catch (Exception ex) { Log.Warn("Could not persist splash state: " + ex.Message); }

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
                        Mode = string.IsNullOrEmpty(result.Mode) ? resolvedPlayMode : result.Mode,
                        Theme = resolvedTheme,
                        WindowMode = config.Window.Mode,
                        HostLaunchMs = hostLaunchMs,
                        WebviewReadyMs = result.WebviewReadyMs,
                        FirstFrameMs = result.FirstFrameMs,
                        ClickThroughMs = result.ClickThroughMs,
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

        private static bool LaunchAntigravity(string exePath, List<string> args, out string failure)
        {
            try
            {
                using (var process = Process.Start(new ProcessStartInfo
                {
                    FileName = exePath,
                    Arguments = QuoteArgs(args),
                    WorkingDirectory = Path.GetDirectoryName(exePath) ?? "",
                    UseShellExecute = false
                }))
                {
                    if (process == null) throw new InvalidOperationException("No host process was created.");
                    try { NativeMethods.AllowSetForegroundWindow(process.Id); } catch { }
                }
                failure = "";
                return true;
            }
            catch (Exception ex)
            {
                failure = ex.Message;
                return false;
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
