using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Web.Script.Serialization;

namespace AntigravitySplashLauncher
{
    internal sealed class AppSettings
    {
        public string WindowsExePath = "";
        public string MacAppPath = "";
        public string MacBundleId = "";
    }

    internal sealed class WindowSettings
    {
        public string Mode = "matchApp";          // matchApp | fullscreen
        public double DefaultSizeRatio = 0.8;     // 0.3 .. 1.0
        public string CornerRadius = "auto";      // auto | 0 | numeric
        public bool AlignCorrection = true;
    }

    internal sealed class PlaybackSettings
    {
        public string PlayMode = "auto";          // auto | full | compact | minimal
        public int FullPlaysBeforeCompact = 3;
        public double PlaybackRate = 1.0;
        public bool RespectReducedMotion = true;
    }

    internal sealed class ReadinessSettings
    {
        public bool WaitForApp = true;
        public int ReadySettleMs = 250;
        public int MaxWaitForAppMs = 8000;
        public int WatchdogMs = 15000;
    }

    internal sealed class ThemeSettings
    {
        public string ExitTheme = "auto";         // auto | light | dark
        public string LightBloomColor = "#FFFFFF";
        public string DarkBloomColor = "#1F1F1F";
    }

    internal sealed class TimingsSettings
    {
        public int HelloDrawMs = 1200;
        public int HelloHoldMs = 400;
        public int HelloFadeMs = 360;
        public int TrailsOverlapMs = 200;
        public int TrailsInMs = 560;
        public int StarTraceMs = 520;
        public int RetractOverlapMs = 100;
        public int StarColorRetractMs = 640;
        public int StarHoldMinMs = 300;
        public int BreathPeriodMs = 1600;
        public int ExitMs = 800;
        public int SkipFadeMs = 220;
        public int MinimalInMs = 250;
        public int MinimalOutMs = 300;
    }

    internal sealed class DebugSettings
    {
        public bool ShowPhaseOverlay = false;
    }

    internal sealed class SplashConfig
    {
        public int ConfigVersion = 2;
        public bool Enabled = true;
        public bool ColdStartOnly = true;
        public AppSettings App = new AppSettings();
        public WindowSettings Window = new WindowSettings();
        public PlaybackSettings Playback = new PlaybackSettings();
        public ReadinessSettings Readiness = new ReadinessSettings();
        public ThemeSettings Theme = new ThemeSettings();
        public TimingsSettings Timings = new TimingsSettings();
        public DebugSettings Debug = new DebugSettings();

        public static SplashConfig LoadOrBootstrap()
        {
            string userPath = Paths.UserConfigPath;
            try
            {
                Directory.CreateDirectory(Paths.DataDir);
                if (!File.Exists(userPath))
                {
                    if (File.Exists(Paths.LegacyRuntimeConfigPath))
                    {
                        File.Copy(Paths.LegacyRuntimeConfigPath, userPath, false);
                        Log.Info("Copied legacy runtime splash-config.json to user data directory for migration.");
                    }
                    else if (File.Exists(Paths.DefaultConfigPath))
                    {
                        File.Copy(Paths.DefaultConfigPath, userPath, false);
                        Log.Info("Bootstrapped user splash-config.json from default config.");
                    }
                    else
                    {
                        var defCfg = new SplashConfig();
                        SaveConfig(userPath, defCfg);
                        Log.Info("Created default user splash-config.json.");
                        return defCfg;
                    }
                }
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to bootstrap user config: " + ex.Message);
            }

            return LoadFromFile(userPath);
        }

        public static SplashConfig LoadFromFile(string configPath)
        {
            var cfg = new SplashConfig();
            if (!File.Exists(configPath)) return cfg;

            try
            {
                string raw = File.ReadAllText(configPath, Encoding.UTF8);
                var serializer = new JavaScriptSerializer();
                var root = serializer.Deserialize<Dictionary<string, object>>(raw);
                if (root == null)
                {
                    Log.Warn("Config JSON is empty or null; using defaults.");
                    return cfg;
                }

                int version = ReadInt(root, "configVersion", 0, false);
                if (version < 2)
                {
                    Log.Info("Detected v1 splash-config.json (missing configVersion=2); migrating to v2.");
                    ApplyV1(cfg, root);
                    try
                    {
                        string bakPath = configPath + ".v1.bak";
                        File.Copy(configPath, bakPath, true);
                        SaveConfig(configPath, cfg);
                        Log.Info("Migrated v1 config to v2 and saved backup: " + bakPath);
                    }
                    catch (Exception mex)
                    {
                        Log.Warn("Failed to persist migrated v2 config: " + mex.Message);
                    }
                    return cfg;
                }

                ApplyV2(cfg, root);
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to parse splash-config.json (falling back to defaults): " + ex.Message);
            }

            return cfg;
        }

        private static void ApplyV1(SplashConfig cfg, Dictionary<string, object> root)
        {
            cfg.ConfigVersion = 2;
            cfg.Enabled = ReadBool(root, "enabled", cfg.Enabled);
            cfg.ColdStartOnly = ReadBool(root, "coldStartOnly", cfg.ColdStartOnly);
            cfg.App.WindowsExePath = ReadString(root, "antigravityExePath", cfg.App.WindowsExePath);
            cfg.App.MacAppPath = ReadString(root, "antigravityAppPath", cfg.App.MacAppPath);
            cfg.Playback.PlaybackRate = ReadDoubleRange(root, "playbackRate", cfg.Playback.PlaybackRate, 0.05, 10.0);
            cfg.Readiness.WatchdogMs = ReadIntRange(root, "maxDurationMs", cfg.Readiness.WatchdogMs, 2000, 120000);

            var timings = ReadDict(root, "timings");
            if (timings != null)
            {
                cfg.Timings.HelloDrawMs = ReadIntRange(timings, "helloDrawMs", cfg.Timings.HelloDrawMs, 0, 30000);
                cfg.Timings.HelloHoldMs = ReadIntRange(timings, "helloHoldMs", cfg.Timings.HelloHoldMs, 0, 30000);
                cfg.Timings.HelloFadeMs = ReadIntRange(timings, "helloFadeMs", cfg.Timings.HelloFadeMs, 0, 30000);
                cfg.Timings.TrailsOverlapMs = ReadIntRange(timings, "trailsOverlapMs", cfg.Timings.TrailsOverlapMs, 0, 30000);
                cfg.Timings.TrailsInMs = ReadIntRange(timings, "trailsInMs", cfg.Timings.TrailsInMs, 0, 30000);
                cfg.Timings.StarTraceMs = ReadIntRange(timings, "starTraceMs", cfg.Timings.StarTraceMs, 0, 30000);
                cfg.Timings.RetractOverlapMs = ReadIntRange(timings, "retractOverlapMs", cfg.Timings.RetractOverlapMs, 0, 30000);
                cfg.Timings.StarColorRetractMs = ReadIntRange(timings, "starColorRetractMs", cfg.Timings.StarColorRetractMs, 0, 30000);
                cfg.Timings.StarHoldMinMs = ReadIntRange(timings, "starHoldMs", cfg.Timings.StarHoldMinMs, 0, 30000);
                cfg.Timings.ExitMs = ReadIntRange(timings, "exitFadeMs", cfg.Timings.ExitMs, 50, 30000);
                cfg.Timings.SkipFadeMs = ReadIntRange(timings, "skipFadeMs", cfg.Timings.SkipFadeMs, 0, 10000);
            }
        }

        private static void ApplyV2(SplashConfig cfg, Dictionary<string, object> root)
        {
            cfg.ConfigVersion = 2;
            cfg.Enabled = ReadBool(root, "enabled", cfg.Enabled);
            cfg.ColdStartOnly = ReadBool(root, "coldStartOnly", cfg.ColdStartOnly);

            var app = ReadDict(root, "app");
            if (app != null)
            {
                cfg.App.WindowsExePath = ReadString(app, "windowsExePath", cfg.App.WindowsExePath);
                cfg.App.MacAppPath = ReadString(app, "macAppPath", cfg.App.MacAppPath);
                cfg.App.MacBundleId = ReadString(app, "macBundleId", cfg.App.MacBundleId);
            }

            var win = ReadDict(root, "window");
            if (win != null)
            {
                cfg.Window.Mode = ReadEnum(win, "mode", cfg.Window.Mode, new[] { "matchApp", "fullscreen" });
                cfg.Window.DefaultSizeRatio = ReadDoubleRange(win, "defaultSizeRatio", cfg.Window.DefaultSizeRatio, 0.3, 1.0);
                cfg.Window.CornerRadius = ReadCornerRadius(win, "cornerRadius", cfg.Window.CornerRadius);
                cfg.Window.AlignCorrection = ReadBool(win, "alignCorrection", cfg.Window.AlignCorrection);
            }

            var pb = ReadDict(root, "playback");
            if (pb != null)
            {
                cfg.Playback.PlayMode = ReadEnum(pb, "playMode", cfg.Playback.PlayMode, new[] { "auto", "full", "compact", "minimal" });
                cfg.Playback.FullPlaysBeforeCompact = ReadIntRange(pb, "fullPlaysBeforeCompact", cfg.Playback.FullPlaysBeforeCompact, 0, 1000);
                cfg.Playback.PlaybackRate = ReadDoubleRange(pb, "playbackRate", cfg.Playback.PlaybackRate, 0.05, 10.0);
                cfg.Playback.RespectReducedMotion = ReadBool(pb, "respectReducedMotion", cfg.Playback.RespectReducedMotion);
            }

            var rd = ReadDict(root, "readiness");
            if (rd != null)
            {
                cfg.Readiness.WaitForApp = ReadBool(rd, "waitForApp", cfg.Readiness.WaitForApp);
                cfg.Readiness.ReadySettleMs = ReadIntRange(rd, "readySettleMs", cfg.Readiness.ReadySettleMs, 0, 5000);
                cfg.Readiness.MaxWaitForAppMs = ReadIntRange(rd, "maxWaitForAppMs", cfg.Readiness.MaxWaitForAppMs, 500, 60000);
                cfg.Readiness.WatchdogMs = ReadIntRange(rd, "watchdogMs", cfg.Readiness.WatchdogMs, 2000, 120000);
            }

            var th = ReadDict(root, "theme");
            if (th != null)
            {
                cfg.Theme.ExitTheme = ReadEnum(th, "exitTheme", cfg.Theme.ExitTheme, new[] { "auto", "light", "dark" });
                cfg.Theme.LightBloomColor = ReadHexColor(th, "lightBloomColor", cfg.Theme.LightBloomColor);
                cfg.Theme.DarkBloomColor = ReadHexColor(th, "darkBloomColor", cfg.Theme.DarkBloomColor);
            }

            var t = ReadDict(root, "timings");
            if (t != null)
            {
                cfg.Timings.HelloDrawMs = ReadIntRange(t, "helloDrawMs", cfg.Timings.HelloDrawMs, 0, 30000);
                cfg.Timings.HelloHoldMs = ReadIntRange(t, "helloHoldMs", cfg.Timings.HelloHoldMs, 0, 30000);
                cfg.Timings.HelloFadeMs = ReadIntRange(t, "helloFadeMs", cfg.Timings.HelloFadeMs, 0, 30000);
                cfg.Timings.TrailsOverlapMs = ReadIntRange(t, "trailsOverlapMs", cfg.Timings.TrailsOverlapMs, 0, 30000);
                cfg.Timings.TrailsInMs = ReadIntRange(t, "trailsInMs", cfg.Timings.TrailsInMs, 0, 30000);
                cfg.Timings.StarTraceMs = ReadIntRange(t, "starTraceMs", cfg.Timings.StarTraceMs, 0, 30000);
                cfg.Timings.RetractOverlapMs = ReadIntRange(t, "retractOverlapMs", cfg.Timings.RetractOverlapMs, 0, 30000);
                cfg.Timings.StarColorRetractMs = ReadIntRange(t, "starColorRetractMs", cfg.Timings.StarColorRetractMs, 0, 30000);
                cfg.Timings.StarHoldMinMs = ReadIntRange(t, "starHoldMinMs", cfg.Timings.StarHoldMinMs, 0, 30000);
                cfg.Timings.BreathPeriodMs = ReadIntRange(t, "breathPeriodMs", cfg.Timings.BreathPeriodMs, 200, 10000);
                cfg.Timings.ExitMs = ReadIntRange(t, "exitMs", cfg.Timings.ExitMs, 50, 30000);
                cfg.Timings.SkipFadeMs = ReadIntRange(t, "skipFadeMs", cfg.Timings.SkipFadeMs, 0, 10000);
                cfg.Timings.MinimalInMs = ReadIntRange(t, "minimalInMs", cfg.Timings.MinimalInMs, 0, 10000);
                cfg.Timings.MinimalOutMs = ReadIntRange(t, "minimalOutMs", cfg.Timings.MinimalOutMs, 0, 10000);
            }

            var dbg = ReadDict(root, "debug");
            if (dbg != null)
            {
                cfg.Debug.ShowPhaseOverlay = ReadBool(dbg, "showPhaseOverlay", cfg.Debug.ShowPhaseOverlay);
            }
        }

        public Dictionary<string, object> ToSerializableDict()
        {
            return new Dictionary<string, object>
            {
                { "configVersion", 2 },
                { "enabled", Enabled },
                { "coldStartOnly", ColdStartOnly },
                { "app", new Dictionary<string, object>
                    {
                        { "windowsExePath", App.WindowsExePath ?? "" },
                        { "macAppPath", App.MacAppPath ?? "" },
                        { "macBundleId", App.MacBundleId ?? "" }
                    }
                },
                { "window", new Dictionary<string, object>
                    {
                        { "mode", Window.Mode },
                        { "defaultSizeRatio", Window.DefaultSizeRatio },
                        { "cornerRadius", Window.CornerRadius },
                        { "alignCorrection", Window.AlignCorrection }
                    }
                },
                { "playback", new Dictionary<string, object>
                    {
                        { "playMode", Playback.PlayMode },
                        { "fullPlaysBeforeCompact", Playback.FullPlaysBeforeCompact },
                        { "playbackRate", Playback.PlaybackRate },
                        { "respectReducedMotion", Playback.RespectReducedMotion }
                    }
                },
                { "readiness", new Dictionary<string, object>
                    {
                        { "waitForApp", Readiness.WaitForApp },
                        { "readySettleMs", Readiness.ReadySettleMs },
                        { "maxWaitForAppMs", Readiness.MaxWaitForAppMs },
                        { "watchdogMs", Readiness.WatchdogMs }
                    }
                },
                { "theme", new Dictionary<string, object>
                    {
                        { "exitTheme", Theme.ExitTheme },
                        { "lightBloomColor", Theme.LightBloomColor },
                        { "darkBloomColor", Theme.DarkBloomColor }
                    }
                },
                { "timings", new Dictionary<string, object>
                    {
                        { "helloDrawMs", Timings.HelloDrawMs },
                        { "helloHoldMs", Timings.HelloHoldMs },
                        { "helloFadeMs", Timings.HelloFadeMs },
                        { "trailsOverlapMs", Timings.TrailsOverlapMs },
                        { "trailsInMs", Timings.TrailsInMs },
                        { "starTraceMs", Timings.StarTraceMs },
                        { "retractOverlapMs", Timings.RetractOverlapMs },
                        { "starColorRetractMs", Timings.StarColorRetractMs },
                        { "starHoldMinMs", Timings.StarHoldMinMs },
                        { "breathPeriodMs", Timings.BreathPeriodMs },
                        { "exitMs", Timings.ExitMs },
                        { "skipFadeMs", Timings.SkipFadeMs },
                        { "minimalInMs", Timings.MinimalInMs },
                        { "minimalOutMs", Timings.MinimalOutMs }
                    }
                },
                { "debug", new Dictionary<string, object>
                    {
                        { "showPhaseOverlay", Debug.ShowPhaseOverlay }
                    }
                }
            };
        }

        public static void SaveConfig(string path, SplashConfig cfg)
        {
            var serializer = new JavaScriptSerializer();
            string raw = serializer.Serialize(cfg.ToSerializableDict());
            StateStore.WriteAtomic(path, JsonFormatter.Format(raw));
        }

        public string SerializeForJsInjection(
            string version,
            bool reducedMotion,
            string resolvedTheme,
            string resolvedPlayMode,
            bool modeExplicit,
            bool previewMode)
        {
            var dict = ToSerializableDict();
            dict["version"] = version ?? "2.0.0";
            dict["reducedMotion"] = reducedMotion;
            dict["resolvedTheme"] = resolvedTheme ?? "light";
            dict["resolvedPlayMode"] = resolvedPlayMode ?? "full";
            dict["modeExplicit"] = modeExplicit;
            dict["previewMode"] = previewMode;
            // Convenience top-level mirror for backward-compatible playbackRate lookup
            dict["playbackRate"] = Playback.PlaybackRate;

            var serializer = new JavaScriptSerializer();
            string json = serializer.Serialize(dict);
            // Escape </ to <\/ so embedded script tag cannot be prematurely closed
            return json.Replace("</", "<\\/").Replace("\u2028", "\\u2028").Replace("\u2029", "\\u2029");
        }

        private static Dictionary<string, object> ReadDict(Dictionary<string, object> parent, string key)
        {
            object v;
            if (!parent.TryGetValue(key, out v) || v == null) return null;
            var d = v as Dictionary<string, object>;
            if (d == null)
            {
                Log.Warn("Config field '" + key + "' expected object; using defaults.");
            }
            return d;
        }

        private static bool ReadBool(Dictionary<string, object> dict, string key, bool def)
        {
            object v;
            if (!dict.TryGetValue(key, out v)) return def;
            if (v is bool) return (bool)v;
            Log.Warn("Config field '" + key + "' invalid boolean; using default " + def);
            return def;
        }

        private static string ReadString(Dictionary<string, object> dict, string key, string def)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            var s = v as string;
            if (s != null) return s;
            Log.Warn("Config field '" + key + "' invalid string; using default.");
            return def;
        }

        private static string ReadEnum(Dictionary<string, object> dict, string key, string def, string[] allowed)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            string s = v.ToString();
            foreach (var a in allowed)
            {
                if (string.Equals(s, a, StringComparison.OrdinalIgnoreCase)) return a;
            }
            Log.Warn("Config field '" + key + "' invalid value '" + s + "'; using default '" + def + "'.");
            return def;
        }

        private static string ReadCornerRadius(Dictionary<string, object> dict, string key, string def)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            string s = v.ToString().Trim();
            if (string.Equals(s, "auto", StringComparison.OrdinalIgnoreCase)) return "auto";
            int n;
            if (int.TryParse(s, NumberStyles.Integer, CultureInfo.InvariantCulture, out n) && n >= 0 && n <= 64)
            {
                return n.ToString(CultureInfo.InvariantCulture);
            }
            Log.Warn("Config field '" + key + "' invalid cornerRadius '" + s + "'; using default '" + def + "'.");
            return def;
        }

        private static string ReadHexColor(Dictionary<string, object> dict, string key, string def)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            string s = v.ToString().Trim();
            if (s.Length == 7 && s[0] == '#')
            {
                int unused;
                if (int.TryParse(s.Substring(1), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out unused))
                {
                    return s;
                }
            }
            Log.Warn("Config field '" + key + "' invalid hex color '" + s + "'; using default '" + def + "'.");
            return def;
        }

        private static int ReadInt(Dictionary<string, object> dict, string key, int def, bool warnInvalid)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            try
            {
                return Convert.ToInt32(v, CultureInfo.InvariantCulture);
            }
            catch
            {
                if (warnInvalid) Log.Warn("Config field '" + key + "' invalid integer; using default " + def);
                return def;
            }
        }

        private static int ReadIntRange(Dictionary<string, object> dict, string key, int def, int min, int max)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            try
            {
                int n = Convert.ToInt32(v, CultureInfo.InvariantCulture);
                if (n < min || n > max)
                {
                    Log.Warn(string.Format("Config field '{0}'={1} out of range [{2},{3}]; using default {4}.", key, n, min, max, def));
                    return def;
                }
                return n;
            }
            catch
            {
                Log.Warn("Config field '" + key + "' invalid integer; using default " + def);
                return def;
            }
        }

        private static double ReadDoubleRange(Dictionary<string, object> dict, string key, double def, double min, double max)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            try
            {
                double d = Convert.ToDouble(v, CultureInfo.InvariantCulture);
                if (double.IsNaN(d) || double.IsInfinity(d) || d < min || d > max)
                {
                    Log.Warn(string.Format("Config field '{0}'={1} out of range [{2},{3}]; using default {4}.", key, d, min, max, def));
                    return def;
                }
                return d;
            }
            catch
            {
                Log.Warn("Config field '" + key + "' invalid number; using default " + def);
                return def;
            }
        }
    }

    internal static class JsonFormatter
    {
        public static string Format(string json)
        {
            if (string.IsNullOrEmpty(json)) return "{}";
            var sb = new StringBuilder(json.Length * 2);
            int indent = 0;
            bool inString = false;
            bool escaped = false;

            for (int i = 0; i < json.Length; i++)
            {
                char ch = json[i];
                if (escaped)
                {
                    sb.Append(ch);
                    escaped = false;
                    continue;
                }
                if (ch == '\\' && inString)
                {
                    sb.Append(ch);
                    escaped = true;
                    continue;
                }
                if (ch == '"')
                {
                    inString = !inString;
                    sb.Append(ch);
                    continue;
                }
                if (inString)
                {
                    sb.Append(ch);
                    continue;
                }

                switch (ch)
                {
                    case '{':
                    case '[':
                        sb.Append(ch);
                        indent++;
                        sb.Append(Environment.NewLine);
                        sb.Append(' ', indent * 2);
                        break;
                    case '}':
                    case ']':
                        indent = Math.Max(0, indent - 1);
                        sb.Append(Environment.NewLine);
                        sb.Append(' ', indent * 2);
                        sb.Append(ch);
                        break;
                    case ',':
                        sb.Append(ch);
                        sb.Append(Environment.NewLine);
                        sb.Append(' ', indent * 2);
                        break;
                    case ':':
                        sb.Append(": ");
                        break;
                    default:
                        if (!char.IsWhiteSpace(ch)) sb.Append(ch);
                        break;
                }
            }
            sb.Append(Environment.NewLine);
            return sb.ToString();
        }
    }
}
