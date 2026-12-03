using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace AntigravitySplashLauncher
{
    internal sealed class CliOptions
    {
        public bool PreviewMode;
        public bool ForceSplash;
        public bool DebugOverlay;
        public double? RateOverride;
        public string ModeOverride;
        public string ThemeOverride;
        public string WindowModeOverride;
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
            string htmlPath = Paths.HtmlPath;

            bool alreadyRunning = !cli.PreviewMode && AppWindowLocator.IsAntigravityRunning(targetExe);
            bool shouldPlaySplash = cli.PreviewMode || cli.ForceSplash ||
                                    (config.Enabled && (!config.ColdStartOnly || !alreadyRunning));

            Log.Info(string.Format(
                "Startup: preview={0} force={1} enabled={2} coldStartOnly={3} alreadyRunning={4} shouldPlay={5} exe='{6}'",
                cli.PreviewMode, cli.ForceSplash, config.Enabled, config.ColdStartOnly, alreadyRunning, shouldPlaySplash, targetExe));

            if (!cli.PreviewMode)
            {
                LaunchAntigravity(targetExe, cli.ForwardArgs);
            }

            if (!shouldPlaySplash)
            {
                return 0;
            }

            if (!File.Exists(htmlPath))
            {
                Log.Error("Splash HTML missing at: " + htmlPath);
                return 0;
            }

            // Prevent duplicate splash playback on rapid double-click (A5)
            bool mutexCreated;
            using (var mutex = new Mutex(true, "Local\\AntigravitySplashLauncherMutex", out mutexCreated))
            {
                if (!mutexCreated && !cli.PreviewMode)
                {
                    Log.Info("Another splash instance is already active; exiting quietly.");
                    return 0;
                }

                bool reducedMotion = ThemeProbe.DetectReducedMotion();
                string resolvedTheme = ThemeProbe.ResolveExitTheme(config.Theme.ExitTheme);
                string resolvedPlayMode = ResolvePlayMode(config, state, reducedMotion, cli.ModeOverride);
                InitialWindowPlacement placement = AppWindowLocator.ResolveInitialPlacement(config, state);

                Log.Info(string.Format(
                    "Resolved runtime: mode={0} theme={1} windowMode={2} reducedMotion={3} rate={4:0.##} playCount={5}",
                    resolvedPlayMode, resolvedTheme, config.Window.Mode, reducedMotion, config.Playback.PlaybackRate, state.PlayCount));

                bool modeExplicit = !string.IsNullOrEmpty(cli.ModeOverride);
                string html;
                try
                {
                    html = BuildInjectedHtml(htmlPath, config, reducedMotion, resolvedTheme, resolvedPlayMode, modeExplicit, cli.PreviewMode);
                }
                catch (Exception ex)
                {
                    Log.Error("Failed to prepare splash HTML: " + ex.Message);
                    return 0;
                }

                SplashRunResult result = null;
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                using (var form = new SplashForm(html, config, placement, targetExe, cli.PreviewMode, cli.SimulateReadyMs, runClock))
                {
                    Application.Run(form);
                    result = form.RunResult;
                }

                if (result != null)
                {
                    PersistRunOutcome(cli, config, state, resolvedPlayMode, resolvedTheme, result);
                }
            }

            return 0;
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
                else if (a.Equals("--force-splash", StringComparison.OrdinalIgnoreCase))
                {
                    opts.ForceSplash = true;
                }
                else if (a.Equals("--debug", StringComparison.OrdinalIgnoreCase))
                {
                    opts.DebugOverlay = true;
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

        private static string ResolvePlayMode(SplashConfig config, StateData state, bool reducedMotion, string cliModeOverride)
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

            // auto: playCount < fullPlaysBeforeCompact -> full, else compact
            return state.PlayCount < config.Playback.FullPlaysBeforeCompact ? "full" : "compact";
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

                if (!cli.PreviewMode && result.ShouldIncrementPlayCount)
                {
                    state.PlayCount++;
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

                StateStore.AppendRunRecord(new RunRecord
                {
                    Ts = DateTime.UtcNow.ToString("o"),
                    Mode = resolvedPlayMode,
                    Theme = resolvedTheme,
                    WindowMode = config.Window.Mode,
                    AppReadyMs = result.AppReadyMs,
                    ExitReason = result.ExitReason,
                    DurationMs = result.DurationMs
                });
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

        private static string BuildInjectedHtml(
            string htmlPath,
            SplashConfig config,
            bool reducedMotion,
            string resolvedTheme,
            string resolvedPlayMode,
            bool modeExplicit,
            bool previewMode)
        {
            string html = File.ReadAllText(htmlPath, Encoding.UTF8);
            string cfgJson = config.SerializeForJsInjection(
                Paths.AppVersion, reducedMotion, resolvedTheme, resolvedPlayMode, modeExplicit, previewMode);

            string inject = "<script>window.__AG_SPLASH_CONFIG__ = " + cfgJson + ";</script>";
            int idx = html.IndexOf("<head>", StringComparison.OrdinalIgnoreCase);
            if (idx >= 0)
            {
                return html.Insert(idx + 6, "\n  " + inject);
            }
            return inject + html;
        }

        // W3: Exact CommandLineToArgvW quoting (doubles backslashes before quotes and before closing quote)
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
