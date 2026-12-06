using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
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
        public string Mode = "matchApp";
        public double DefaultSizeRatio = 0.8;
        public string CornerRadius = "auto";
        public bool AlignCorrection = true;
    }

    internal sealed class PlaybackSettings
    {
        public string PlayMode = "full";
        public int FullPlaysBeforeCompact = 3;
        public double PlaybackRate = 1.0;
        public bool RespectReducedMotion = false;
    }

    internal sealed class ReadinessSettings
    {
        public bool WaitForApp = true;
        public int ReadySettleMs = 250;
        public int MaxWaitForAppMs = 8000;
        public int FirstFrameTimeoutMs = 1500;
        public int WatchdogMs = 15000;
    }

    internal sealed class ThemeSettings
    {
        public string ExitTheme = "auto";
        public string LightBloomColor = "#FFFFFF";
        public string DarkBloomColor = "#1F1F1F";
    }

    internal sealed class AnimationOverride
    {
        public Dictionary<string, object> Timings = new Dictionary<string, object>();
        public Dictionary<string, object> Params = new Dictionary<string, object>();

        public bool IsEmpty
        {
            get { return (Timings == null || Timings.Count == 0) && (Params == null || Params.Count == 0); }
        }
    }

    internal sealed class AnimationSettings
    {
        public string Selection = "fixed"; // fixed | random | sequence | daily
        public string Active = "gemini-hello";
        public List<string> Pool = new List<string>();
        public Dictionary<string, AnimationOverride> Overrides = new Dictionary<string, AnimationOverride>();
    }

    internal sealed class RuntimeTimingsSettings
    {
        public int SkipFadeMs = 220;
        public int MinimalInMs = 250;
        public int MinimalOutMs = 300;
        public int BreathPeriodMs = 1600;
    }

    internal sealed class StatsSettings
    {
        public int MaxRuns = 200;
    }

    internal sealed class DebugSettings
    {
        public bool ShowPhaseOverlay = false;
    }

    internal sealed class ConfigUpdateResult
    {
        public bool Ok;
        public Dictionary<string, object> Config;
        public List<string> Warnings = new List<string>();
        public List<ValidationError> Errors = new List<ValidationError>();
    }

    internal sealed class SplashConfig
    {
        public const string ConfigWriteMutexName = "Local\\AntigravitySplashConfigWrite";

        public static readonly Dictionary<string, int> GeminiHelloDefaultTimings = new Dictionary<string, int>
        {
            { "helloDrawMs", 1200 },
            { "helloHoldMs", 400 },
            { "helloFadeMs", 360 },
            { "trailsOverlapMs", 200 },
            { "trailsInMs", 560 },
            { "starTraceMs", 520 },
            { "retractOverlapMs", 100 },
            { "starColorRetractMs", 640 },
            { "starHoldMinMs", 300 },
            { "exitMs", 800 }
        };

        public int ConfigVersion = 3;
        public bool Enabled = true;
        public bool ColdStartOnly = true;
        public AppSettings App = new AppSettings();
        public WindowSettings Window = new WindowSettings();
        public PlaybackSettings Playback = new PlaybackSettings();
        public ReadinessSettings Readiness = new ReadinessSettings();
        public ThemeSettings Theme = new ThemeSettings();
        public AnimationSettings Animation = new AnimationSettings();
        public RuntimeTimingsSettings RuntimeTimings = new RuntimeTimingsSettings();
        public StatsSettings Stats = new StatsSettings();
        public DebugSettings Debug = new DebugSettings();

        public static Dictionary<string, object> LoadSchema()
        {
            try
            {
                if (File.Exists(Paths.SchemaPath))
                {
                    string raw = File.ReadAllText(Paths.SchemaPath, Encoding.UTF8);
                    var ser = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
                    return ser.Deserialize<Dictionary<string, object>>(raw);
                }
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to load config.schema.json: " + ex.Message);
            }
            return null;
        }

        public static Dictionary<string, object> LoadDefaultDict()
        {
            try
            {
                if (File.Exists(Paths.DefaultConfigPath))
                {
                    string raw = File.ReadAllText(Paths.DefaultConfigPath, Encoding.UTF8);
                    var ser = new JavaScriptSerializer();
                    var d = ser.Deserialize<Dictionary<string, object>>(raw);
                    if (d != null && ReadInt(d, "configVersion", 0) == 3) return d;
                }
            }
            catch { }
            return new SplashConfig().ToSerializableDict();
        }

        public static SplashConfig LoadOrBootstrap()
        {
            try
            {
                int version;
                var current = ReadCurrent(out version);
                if (version == 3 && File.Exists(Paths.UserConfigPath)) return Effective(current);
                return StateStore.WithWriteLock(ConfigWriteMutexName, () =>
                {
                    int latestVersion;
                    var latest = ReadCurrent(out latestVersion);
                    if (latestVersion < 3 || !File.Exists(Paths.UserConfigPath))
                        Commit(latest, latestVersion);
                    return Effective(latest);
                });
            }
            catch (Exception ex)
            {
                Log.Warn("Config load or migration failed: " + ex.Message);
                try { int version; return Effective(ReadCurrent(out version)); }
                catch { return new SplashConfig(); }
            }
        }

        public static string ReadHostPath()
        {
            string path = File.Exists(Paths.UserConfigPath) ? Paths.UserConfigPath : Paths.LegacyRuntimeConfigPath;
            var root = LoadRawUserDict(File.Exists(path) ? path : Paths.DefaultConfigPath);
            return ReadInt(root, "configVersion", 0) < 2
                ? ReadString(root, "antigravityExePath", "")
                : ReadString(ReadDict(root, "app"), "windowsExePath", "");
        }

        private static Dictionary<string, object> ReadCurrent(out int version)
        {
            string path = Paths.UserConfigPath;
            if (!File.Exists(path)) path = Paths.LegacyRuntimeConfigPath;
            if (!File.Exists(path))
            {
                version = 3;
                return LoadDefaultDict();
            }
            var root = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(File.ReadAllText(path, Encoding.UTF8));
            if (root == null) throw new InvalidDataException("Config must be an object.");
            version = ReadInt(root, "configVersion", 1);
            if (version > 3) throw new InvalidDataException("Unsupported config version.");
            if (version < 2) return ConvertV2ToV3Dict(ConvertV1ToV2Dict(root));
            if (version == 2) return ConvertV2ToV3Dict(root);
            return root;
        }

        private static SplashConfig Effective(Dictionary<string, object> values)
        {
            var config = new SplashConfig();
            var schema = LoadSchema();
            if (schema != null)
            {
                var warnings = new List<string>();
                values = SchemaValidator.MergeAndSanitize(schema, values, warnings);

            }
            ApplyV3FromDict(config, values);
            return config;
        }

        public static Dictionary<string, object> LoadRawUserDict(string configPath)
        {
            if (!File.Exists(configPath)) return new Dictionary<string, object>();
            try
            {
                string raw = File.ReadAllText(configPath, Encoding.UTF8);
                var ser = new JavaScriptSerializer();
                return ser.Deserialize<Dictionary<string, object>>(raw) ?? new Dictionary<string, object>();
            }
            catch
            {
                return new Dictionary<string, object>();
            }
        }

        private static Dictionary<string, object> ConvertV1ToV2Dict(Dictionary<string, object> v1)
        {
            var v2 = new Dictionary<string, object>
            {
                { "configVersion", 2 },
                { "enabled", ReadBool(v1, "enabled", true) },
                { "coldStartOnly", ReadBool(v1, "coldStartOnly", true) },
                { "app", new Dictionary<string, object>
                    {
                        { "windowsExePath", ReadString(v1, "antigravityExePath", "") },
                        { "macAppPath", ReadString(v1, "antigravityAppPath", "") },
                        { "macBundleId", "" }
                    }
                },
                { "playback", new Dictionary<string, object>
                    {
                        { "playMode", "full" },
                        { "fullPlaysBeforeCompact", 3 },
                        { "playbackRate", ReadDouble(v1, "playbackRate", 1.0) },
                        { "respectReducedMotion", false }
                    }
                },
                { "readiness", new Dictionary<string, object>
                    {
                        { "waitForApp", true },
                        { "readySettleMs", 250 },
                        { "maxWaitForAppMs", 8000 },
                        { "watchdogMs", ReadInt(v1, "maxDurationMs", 15000) }
                    }
                }
            };

            var t = ReadDict(v1, "timings");
            if (t != null)
            {
                var v2t = new Dictionary<string, object>();
                string[] direct = { "helloDrawMs", "helloHoldMs", "helloFadeMs", "trailsOverlapMs", "trailsInMs", "starTraceMs", "retractOverlapMs", "starColorRetractMs", "skipFadeMs" };
                foreach (var k in direct)
                {
                    if (t.ContainsKey(k)) v2t[k] = t[k];
                }
                if (t.ContainsKey("starHoldMs")) v2t["starHoldMinMs"] = t["starHoldMs"];
                if (t.ContainsKey("exitFadeMs")) v2t["exitMs"] = t["exitFadeMs"];
                v2["timings"] = v2t;
            }
            return v2;
        }

        public static Dictionary<string, object> ConvertV2ToV3Dict(Dictionary<string, object> v2)
        {
            var v3 = new SplashConfig().ToSerializableDict();
            if (v2 == null) return v3;

            if (v2.ContainsKey("enabled")) v3["enabled"] = v2["enabled"];
            if (v2.ContainsKey("coldStartOnly")) v3["coldStartOnly"] = v2["coldStartOnly"];

            string[] copySections = { "app", "window", "playback", "readiness", "theme", "debug" };
            foreach (var sec in copySections)
            {
                var srcSec = ReadDict(v2, sec);
                var dstSec = ReadDict(v3, sec);
                if (srcSec != null && dstSec != null)
                {
                    foreach (var kv in srcSec) dstSec[kv.Key] = SchemaValidator.DeepClone(kv.Value);
                }
            }

            var rt = ReadDict(v3, "runtimeTimings");
            var t = ReadDict(v2, "timings");
            if (t != null)
            {
                string[] rtKeys = { "skipFadeMs", "minimalInMs", "minimalOutMs", "breathPeriodMs" };
                foreach (var rk in rtKeys)
                {
                    if (t.ContainsKey(rk) && rt != null) rt[rk] = t[rk];
                }

                var geminiOverrides = new Dictionary<string, object>();
                foreach (var kv in GeminiHelloDefaultTimings)
                {
                    object valObj;
                    if (t.TryGetValue(kv.Key, out valObj) && valObj != null)
                    {
                        long iv;
                        if (SchemaValidator.TryGetInteger(valObj, out iv) && (int)iv != kv.Value)
                        {
                            geminiOverrides[kv.Key] = (int)iv;
                        }
                    }
                }

                if (geminiOverrides.Count > 0)
                {
                    var anim = ReadDict(v3, "animation");
                    var overrides = anim != null ? ReadDict(anim, "overrides") : null;
                    if (overrides != null)
                    {
                        overrides["gemini-hello"] = new Dictionary<string, object>
                        {
                            { "timings", geminiOverrides }
                        };
                    }
                }
            }

            v3["configVersion"] = 3;
            return v3;
        }

        private static void ApplyV3FromDict(SplashConfig cfg, Dictionary<string, object> root)
        {
            if (root == null) return;
            cfg.ConfigVersion = 3;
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
                cfg.Playback.PlaybackRate = ReadDoubleRange(pb, "playbackRate", cfg.Playback.PlaybackRate, 0.25, 4.0);
                cfg.Playback.RespectReducedMotion = ReadBool(pb, "respectReducedMotion", cfg.Playback.RespectReducedMotion);
            }

            var rd = ReadDict(root, "readiness");
            if (rd != null)
            {
                cfg.Readiness.WaitForApp = ReadBool(rd, "waitForApp", cfg.Readiness.WaitForApp);
                cfg.Readiness.ReadySettleMs = ReadIntRange(rd, "readySettleMs", cfg.Readiness.ReadySettleMs, 0, 5000);
                cfg.Readiness.MaxWaitForAppMs = ReadIntRange(rd, "maxWaitForAppMs", cfg.Readiness.MaxWaitForAppMs, 500, 60000);
                cfg.Readiness.FirstFrameTimeoutMs = ReadIntRange(rd, "firstFrameTimeoutMs", 1500, 500, 5000);
                cfg.Readiness.WatchdogMs = ReadIntRange(rd, "watchdogMs", cfg.Readiness.WatchdogMs, 2000, 120000);
            }

            var th = ReadDict(root, "theme");
            if (th != null)
            {
                cfg.Theme.ExitTheme = ReadEnum(th, "exitTheme", cfg.Theme.ExitTheme, new[] { "auto", "light", "dark" });
                cfg.Theme.LightBloomColor = ReadHexColor(th, "lightBloomColor", cfg.Theme.LightBloomColor);
                cfg.Theme.DarkBloomColor = ReadHexColor(th, "darkBloomColor", cfg.Theme.DarkBloomColor);
            }

            var anim = ReadDict(root, "animation");
            if (anim != null)
            {
                cfg.Animation.Selection = ReadEnum(anim, "selection", cfg.Animation.Selection, new[] { "fixed", "random", "sequence", "daily" });
                string active = ReadString(anim, "active", cfg.Animation.Active);
                cfg.Animation.Active = string.IsNullOrWhiteSpace(active) ? "gemini-hello" : active.Trim();

                cfg.Animation.Pool = new List<string>();
                object poolObj;
                if (anim.TryGetValue("pool", out poolObj) && poolObj != null)
                {
                    var list = SchemaValidator.AsObjectList(poolObj);
                    if (list != null)
                    {
                        foreach (var item in list)
                        {
                            var s = item as string;
                            if (!string.IsNullOrWhiteSpace(s) && !cfg.Animation.Pool.Contains(s))
                            {
                                cfg.Animation.Pool.Add(s);
                            }
                        }
                    }
                }

                cfg.Animation.Overrides = new Dictionary<string, AnimationOverride>();
                var ovDict = ReadDict(anim, "overrides");
                if (ovDict != null)
                {
                    foreach (var kv in ovDict)
                    {
                        var entry = kv.Value as Dictionary<string, object>;
                        if (entry == null) continue;
                        var ov = new AnimationOverride();
                        var tm = ReadDict(entry, "timings");
                        if (tm != null)
                        {
                            foreach (var tkv in tm) ov.Timings[tkv.Key] = SchemaValidator.DeepClone(tkv.Value);
                        }
                        var pr = ReadDict(entry, "params");
                        if (pr != null)
                        {
                            foreach (var pkv in pr) ov.Params[pkv.Key] = SchemaValidator.DeepClone(pkv.Value);
                        }
                        if (!ov.IsEmpty) cfg.Animation.Overrides[kv.Key] = ov;
                    }
                }
            }

            var rt = ReadDict(root, "runtimeTimings");
            if (rt != null)
            {
                cfg.RuntimeTimings.SkipFadeMs = ReadIntRange(rt, "skipFadeMs", cfg.RuntimeTimings.SkipFadeMs, 0, 5000);
                cfg.RuntimeTimings.MinimalInMs = ReadIntRange(rt, "minimalInMs", cfg.RuntimeTimings.MinimalInMs, 0, 5000);
                cfg.RuntimeTimings.MinimalOutMs = ReadIntRange(rt, "minimalOutMs", cfg.RuntimeTimings.MinimalOutMs, 0, 5000);
                cfg.RuntimeTimings.BreathPeriodMs = ReadIntRange(rt, "breathPeriodMs", cfg.RuntimeTimings.BreathPeriodMs, 200, 10000);
            }

            var st = ReadDict(root, "stats");
            if (st != null)
            {
                cfg.Stats.MaxRuns = ReadIntRange(st, "maxRuns", cfg.Stats.MaxRuns, 20, 1000);
            }

            var dbg = ReadDict(root, "debug");
            if (dbg != null)
            {
                cfg.Debug.ShowPhaseOverlay = ReadBool(dbg, "showPhaseOverlay", cfg.Debug.ShowPhaseOverlay);
            }
        }

        public Dictionary<string, object> ToSerializableDict()
        {
            var overridesDict = new Dictionary<string, object>();
            if (Animation.Overrides != null)
            {
                foreach (var kv in Animation.Overrides)
                {
                    if (kv.Value == null || kv.Value.IsEmpty) continue;
                    var entry = new Dictionary<string, object>();
                    if (kv.Value.Timings != null && kv.Value.Timings.Count > 0) entry["timings"] = kv.Value.Timings;
                    if (kv.Value.Params != null && kv.Value.Params.Count > 0) entry["params"] = kv.Value.Params;
                    overridesDict[kv.Key] = entry;
                }
            }

            return new Dictionary<string, object>
            {
                { "configVersion", 3 },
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
                        { "watchdogMs", Readiness.WatchdogMs },
                        { "firstFrameTimeoutMs", Readiness.FirstFrameTimeoutMs }
                    }
                },
                { "theme", new Dictionary<string, object>
                    {
                        { "exitTheme", Theme.ExitTheme },
                        { "lightBloomColor", Theme.LightBloomColor },
                        { "darkBloomColor", Theme.DarkBloomColor }
                    }
                },
                { "animation", new Dictionary<string, object>
                    {
                        { "selection", Animation.Selection },
                        { "active", Animation.Active },
                        { "pool", Animation.Pool != null ? Animation.Pool.ToArray() : new string[0] },
                        { "overrides", overridesDict }
                    }
                },
                { "runtimeTimings", new Dictionary<string, object>
                    {
                        { "skipFadeMs", RuntimeTimings.SkipFadeMs },
                        { "minimalInMs", RuntimeTimings.MinimalInMs },
                        { "minimalOutMs", RuntimeTimings.MinimalOutMs },
                        { "breathPeriodMs", RuntimeTimings.BreathPeriodMs }
                    }
                },
                { "stats", new Dictionary<string, object>
                    {
                        { "maxRuns", Stats.MaxRuns }
                    }
                },
                { "debug", new Dictionary<string, object>
                    {
                        { "showPhaseOverlay", Debug.ShowPhaseOverlay }
                    }
                }
            };
        }

        private static void Commit(Dictionary<string, object> values, int previousVersion, string section = null)
        {
            string path = Paths.UserConfigPath;
            bool existing = File.Exists(path);
            string source = existing ? path : Paths.LegacyRuntimeConfigPath;
            var original = File.Exists(source) ? File.ReadAllBytes(source) : null;
            var serializer = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
            string formatted = existing && previousVersion == 3 && section != null
                ? ReplaceSection(Encoding.UTF8.GetString(original), section, JsonFormatter.Format(serializer.Serialize(values[section])).Trim(), serializer)
                : JsonFormatter.Format(serializer.Serialize(values));
            StateStore.WriteAtomic(path, formatted, () =>
            {
                if (original == null) return;
                if (previousVersion < 3)
                {
                    string legacy = path + (previousVersion < 2 ? ".v1.bak" : ".v2.bak");
                    if (!File.Exists(legacy)) StateStore.WriteAtomicBytes(legacy, original);
                }
                StateStore.WriteAtomicBytes(path + ".bak", original);
            });
        }

        // Input has already parsed as JSON. Replace its top-level value without re-encoding its siblings.
        private static string ReplaceSection(string json, string section, string replacement, JavaScriptSerializer serializer)
        {
            var tokens = Regex.Matches(json, @"""(?:[^""\\]|\\.)*""|[{}\[\]:,]|[^\s{}\[\]:,""]+");
            int depth = 0, close = -1, start = -1, end = -1, pendingStart = -1, pendingEnd = -1;
            bool hasProperty = false;
            for (int i = 0; i < tokens.Count; i++)
            {
                var match = tokens[i];
                string token = match.Value;
                if (depth == 1 && (token == "," || token == "}"))
                {
                    if (pendingStart >= 0 && pendingEnd >= 0) { start = pendingStart; end = pendingEnd; }
                    pendingStart = -1;
                    pendingEnd = -1;
                    if (token == "}") close = match.Index;
                }
                if (pendingStart >= 0) pendingEnd = match.Index + match.Length;
                if (depth == 1 && token.StartsWith("\"", StringComparison.Ordinal) &&
                    i + 2 < tokens.Count && tokens[i + 1].Value == ":")
                {
                    hasProperty = true;
                    if (serializer.Deserialize<string>(token) == section) pendingStart = tokens[i + 2].Index;
                }
                if (token == "{" || token == "[") depth++;
                if (token == "}" || token == "]") depth--;
            }
            if (start >= 0) return json.Substring(0, start) + replacement + json.Substring(end);
            if (close < 0) throw new InvalidDataException("Config must be an object.");
            return json.Insert(close, (hasProperty ? "," : "") + serializer.Serialize(section) + ": " + replacement);
        }

        private static ConfigUpdateResult Transaction(bool dryRun, Func<Dictionary<string, object>, ConfigUpdateResult> change, bool allowCorrupt = false, string section = null)
        {
            Func<ConfigUpdateResult> operation = () =>
            {
                int version;
                Dictionary<string, object> current;
                try { current = ReadCurrent(out version); }
                catch { if (!allowCorrupt) throw; current = LoadDefaultDict(); version = 3; }
                var result = change(current);
                if (result.Ok && !dryRun) Commit(result.Config, version, section);
                return result;
            };
            try { return dryRun ? operation() : StateStore.WithWriteLock(ConfigWriteMutexName, operation); }
            catch (Exception ex)
            {
                var code = ex is TimeoutException ? "LOCK_TIMEOUT" : "CONFIG_IO_ERROR";
                return Failure("", code, ex.Message);
            }
        }

        private static ConfigUpdateResult Failure(string path, string code, string message)
        {
            var result = new ConfigUpdateResult { Config = new Dictionary<string, object>() };
            result.Errors.Add(new ValidationError { Path = path, Code = code, Message = message });
            return result;
        }

        public static ConfigUpdateResult UpdateWithPatch(Dictionary<string, object> patch, bool dryRun)
        {
            return Transaction(dryRun, values =>
            {
                var current = Effective(values).ToSerializableDict();
                var merged = (Dictionary<string, object>)ApplyMergePatch(current, patch);
                merged["configVersion"] = 3;
                var schema = LoadSchema();
                if (schema != null)
                {
                    var errors = SchemaValidator.Validate(schema, merged, "");
                    if (errors.Count > 0) return new ConfigUpdateResult { Config = current, Errors = errors };
                }
                return new ConfigUpdateResult { Ok = true, Config = Effective(merged).ToSerializableDict() };
            });
        }

        public static ConfigUpdateResult ResetSection(string section)
        {
            var defaults = LoadDefaultDict();
            object value;
            if (section != "all" && (!defaults.TryGetValue(section, out value) || !(value is Dictionary<string, object>)))
                return Failure(section, "INVALID_SECTION", "Specify a configuration section or all.");
            return Transaction(false, current =>
            {
                if (section == "all") return new ConfigUpdateResult { Ok = true, Config = defaults };
                current[section] = defaults[section];
                return new ConfigUpdateResult { Ok = true, Config = current };
            }, section == "all", section == "all" ? null : section);
        }

        /// <summary>
        /// RFC 7396 JSON Merge Patch.
        /// </summary>
        public static object ApplyMergePatch(object target, object patch)
        {
            var patchDict = patch as Dictionary<string, object>;
            if (patchDict == null)
            {
                return SchemaValidator.DeepClone(patch);
            }

            var targetDict = target as Dictionary<string, object>;
            var result = targetDict != null
                ? (Dictionary<string, object>)SchemaValidator.DeepClone(targetDict)
                : new Dictionary<string, object>();

            foreach (var kv in patchDict)
            {
                if (kv.Value == null)
                {
                    result.Remove(kv.Key);
                }
                else
                {
                    object existing;
                    result.TryGetValue(kv.Key, out existing);
                    result[kv.Key] = ApplyMergePatch(existing, kv.Value);
                }
            }
            return result;
        }

        public string SerializeForJsInjection(
            string version,
            bool reducedMotion,
            string resolvedTheme,
            string resolvedPlayMode,
            bool modeExplicit,
            bool previewMode,
            bool devMode,
            Dictionary<string, object> resolvedAnimation,
            Dictionary<string, object> fallbackAnimation)
        {
            var dict = ToSerializableDict();
            dict["version"] = version ?? "3.1.0";
            dict["reducedMotion"] = reducedMotion;
            dict["resolvedTheme"] = resolvedTheme ?? "light";
            dict["resolvedPlayMode"] = resolvedPlayMode ?? "full";
            dict["modeExplicit"] = modeExplicit;
            dict["previewMode"] = previewMode;
            dict["devMode"] = devMode;
            dict["locale"] = CultureInfo.CurrentUICulture.Name;
            dict["playbackRate"] = Playback.PlaybackRate;
            if (resolvedAnimation != null) dict["resolvedAnimation"] = resolvedAnimation;
            if (fallbackAnimation != null) dict["fallbackAnimation"] = fallbackAnimation;

            var serializer = new JavaScriptSerializer { MaxJsonLength = 16 * 1024 * 1024 };
            string json = serializer.Serialize(dict);
            return json.Replace("</", "<\\/").Replace("\u2028", "\\u2028").Replace("\u2029", "\\u2029");
        }

        private static Dictionary<string, object> ReadDict(Dictionary<string, object> parent, string key)
        {
            object v;
            if (parent == null || !parent.TryGetValue(key, out v) || v == null) return null;
            return v as Dictionary<string, object>;
        }

        private static bool ReadBool(Dictionary<string, object> dict, string key, bool def)
        {
            object v;
            if (!dict.TryGetValue(key, out v)) return def;
            if (v is bool) return (bool)v;
            return def;
        }

        private static string ReadString(Dictionary<string, object> dict, string key, string def)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            var s = v as string;
            return s ?? def;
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
            return def;
        }

        private static int ReadInt(Dictionary<string, object> dict, string key, int def)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            long iv;
            return SchemaValidator.TryGetInteger(v, out iv) ? (int)iv : def;
        }

        private static double ReadDouble(Dictionary<string, object> dict, string key, double def)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            double dv;
            return SchemaValidator.TryGetNumber(v, out dv) ? dv : def;
        }

        private static int ReadIntRange(Dictionary<string, object> dict, string key, int def, int min, int max)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            long iv;
            if (!SchemaValidator.TryGetInteger(v, out iv) || iv < min || iv > max) return def;
            return (int)iv;
        }

        private static double ReadDoubleRange(Dictionary<string, object> dict, string key, double def, double min, double max)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            double dv;
            if (!SchemaValidator.TryGetNumber(v, out dv) || dv < min || dv > max) return def;
            return dv;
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
                        // Keep empty {} or [] compact
                        if (i + 1 < json.Length && ((ch == '{' && json[i + 1] == '}') || (ch == '[' && json[i + 1] == ']')))
                        {
                            sb.Append(json[++i]);
                        }
                        else
                        {
                            indent++;
                            sb.Append(Environment.NewLine);
                            sb.Append(' ', indent * 2);
                        }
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
