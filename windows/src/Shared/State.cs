using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;
using System.Web.Script.Serialization;

namespace AntigravitySplashLauncher
{
    internal sealed class WindowBounds
    {
        public int X;
        public int Y;
        public int Width;
        public int Height;
        public bool Maximized;
        public bool Fullscreen;
        public string MonitorId = "";

        public bool IsValidSize
        {
            get { return Width >= 200 && Height >= 150; }
        }
    }

    internal sealed class StateData
    {
        public int PlayCount;
        public Dictionary<string, int> PlayCountByAnimation = new Dictionary<string, int>();
        public int AnimationCursor;
        public string LastAnimationId = "";
        public WindowBounds LastWindowBounds;
        public string LastResolvedTheme = "light";
        public string AppAumid = "";

        public int GetAnimationPlayCount(string animationId)
        {
            if (string.IsNullOrEmpty(animationId)) return 0;
            int c;
            return PlayCountByAnimation.TryGetValue(animationId, out c) ? c : 0;
        }

        public void IncrementAnimationPlayCount(string animationId)
        {
            PlayCount++;
            if (string.IsNullOrEmpty(animationId)) return;
            PlayCountByAnimation[animationId] = GetAnimationPlayCount(animationId) + 1;
        }
    }

    internal sealed class RunRecord
    {
        public string Ts = "";
        public string Version = "";
        public string AnimationId = "gemini-hello";
        public bool Fallback = false;
        public string FallbackReason = "";
        public string Mode = "";
        public string Theme = "";
        public string WindowMode = "";
        public int AppReadyMs = -1;
        public string ExitReason = "";
        public int DurationMs = 0;
        public double AvgFrameMs = 0;
        public double MaxFrameMs = 0;

        public Dictionary<string, object> ToDict()
        {
            return new Dictionary<string, object>
            {
                { "ts", string.IsNullOrEmpty(Ts) ? DateTime.UtcNow.ToString("o") : Ts },
                { "version", Version ?? "" },
                { "animationId", string.IsNullOrEmpty(AnimationId) ? "gemini-hello" : AnimationId },
                { "fallback", Fallback },
                { "fallbackReason", FallbackReason ?? "" },
                { "mode", Mode ?? "" },
                { "theme", Theme ?? "" },
                { "windowMode", WindowMode ?? "" },
                { "appReadyMs", AppReadyMs },
                { "exitReason", ExitReason ?? "" },
                { "durationMs", DurationMs },
                { "avgFrameMs", Math.Round(AvgFrameMs, 2) },
                { "maxFrameMs", Math.Round(MaxFrameMs, 2) }
            };
        }
    }

    internal static class StateStore
    {
        public static StateData Load()
        {
            return LoadFromFile(Paths.StatePath);
        }

        public static StateData LoadFromFile(string path)
        {
            var state = new StateData();
            try
            {
                if (!File.Exists(path)) return state;
                string raw = File.ReadAllText(path, Encoding.UTF8);
                if (string.IsNullOrWhiteSpace(raw)) return state;

                var serializer = new JavaScriptSerializer();
                var dict = serializer.Deserialize<Dictionary<string, object>>(raw);
                if (dict == null) return state;

                state.PlayCount = Math.Max(0, ReadInt(dict, "playCount", 0));
                state.AnimationCursor = Math.Max(0, ReadInt(dict, "animationCursor", 0));
                state.LastAnimationId = ReadString(dict, "lastAnimationId", "");

                object byAnimObj;
                if (dict.TryGetValue("playCountByAnimation", out byAnimObj) && byAnimObj is Dictionary<string, object>)
                {
                    var byAnim = (Dictionary<string, object>)byAnimObj;
                    foreach (var kv in byAnim)
                    {
                        int c = ReadInt(byAnim, kv.Key, 0);
                        if (c >= 0) state.PlayCountByAnimation[kv.Key] = c;
                    }
                }
                else if (state.PlayCount > 0)
                {
                    // Migrate v2 playCount -> playCountByAnimation["gemini-hello"] (SPEC §4.3)
                    state.PlayCountByAnimation["gemini-hello"] = state.PlayCount;
                }

                string theme = ReadString(dict, "lastResolvedTheme", "light");
                state.LastResolvedTheme = (theme == "dark") ? "dark" : "light";
                state.AppAumid = ReadString(dict, "appAumid", "");

                object boundsObj;
                if (dict.TryGetValue("lastWindowBounds", out boundsObj))
                {
                    var bDict = boundsObj as Dictionary<string, object>;
                    if (bDict != null)
                    {
                        var wb = new WindowBounds
                        {
                            X = ReadInt(bDict, "x", 0),
                            Y = ReadInt(bDict, "y", 0),
                            Width = ReadInt(bDict, "width", 0),
                            Height = ReadInt(bDict, "height", 0),
                            Maximized = ReadBool(bDict, "maximized", false),
                            Fullscreen = ReadBool(bDict, "fullscreen", false),
                            MonitorId = ReadString(bDict, "monitorId", "")
                        };
                        if (wb.IsValidSize)
                        {
                            state.LastWindowBounds = wb;
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to read state.json (using empty state): " + ex.Message);
            }

            return state;
        }

        public static void Save(StateData state)
        {
            SaveToFile(Paths.StatePath, state);
        }

        public static void SaveToFile(string path, StateData state)
        {
            if (state == null) return;
            try
            {
                string dir = Path.GetDirectoryName(path);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                var bounds = state.LastWindowBounds ?? new WindowBounds();
                var byAnimOut = new Dictionary<string, object>();
                foreach (var kv in state.PlayCountByAnimation) byAnimOut[kv.Key] = kv.Value;

                var root = new Dictionary<string, object>
                {
                    { "playCount", state.PlayCount },
                    { "playCountByAnimation", byAnimOut },
                    { "animationCursor", state.AnimationCursor },
                    { "lastAnimationId", state.LastAnimationId ?? "" },
                    { "lastWindowBounds", new Dictionary<string, object>
                        {
                            { "x", bounds.X },
                            { "y", bounds.Y },
                            { "width", bounds.Width },
                            { "height", bounds.Height },
                            { "maximized", bounds.Maximized },
                            { "fullscreen", bounds.Fullscreen },
                            { "monitorId", bounds.MonitorId ?? "" }
                        }
                    },
                    { "lastResolvedTheme", string.IsNullOrEmpty(state.LastResolvedTheme) ? "light" : state.LastResolvedTheme },
                    { "appAumid", state.AppAumid ?? "" }
                };

                var serializer = new JavaScriptSerializer();
                string json = JsonFormatter.Format(serializer.Serialize(root));
                WriteAtomic(path, json);
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to save state.json: " + ex.Message);
            }
        }

        public static void AppendRunRecord(RunRecord rec, int maxRuns = 200)
        {
            AppendRunRecordToFile(Paths.RunsJsonlPath, rec, maxRuns);
        }

        public static void AppendRunRecordToFile(string path, RunRecord rec, int maxRuns = 200)
        {
            if (rec == null) return;
            int cap = Math.Max(20, Math.Min(1000, maxRuns));
            try
            {
                string dir = Path.GetDirectoryName(path);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                var serializer = new JavaScriptSerializer();
                string line = serializer.Serialize(rec.ToDict());

                var lines = new List<string>();
                if (File.Exists(path))
                {
                    string[] existing = File.ReadAllLines(path, Encoding.UTF8);
                    foreach (var l in existing)
                    {
                        if (!string.IsNullOrWhiteSpace(l)) lines.Add(l);
                    }
                }
                lines.Add(line);
                if (lines.Count > cap)
                {
                    lines.RemoveRange(0, lines.Count - cap);
                }

                string content = string.Join(Environment.NewLine, lines.ToArray()) + Environment.NewLine;
                WriteAtomic(path, content);
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to append runs.jsonl: " + ex.Message);
            }
        }

        public static List<RunRecord> ReadRunRecords(int limit = 200)
        {
            return ReadRunRecordsFromFile(Paths.RunsJsonlPath, limit);
        }

        public static List<RunRecord> ReadRunRecordsFromFile(string path, int limit = 200)
        {
            var result = new List<RunRecord>();
            if (!File.Exists(path)) return result;
            try
            {
                var serializer = new JavaScriptSerializer();
                string[] lines = File.ReadAllLines(path, Encoding.UTF8);
                foreach (var rawLine in lines)
                {
                    if (string.IsNullOrWhiteSpace(rawLine)) continue;
                    try
                    {
                        var d = serializer.Deserialize<Dictionary<string, object>>(rawLine);
                        if (d == null) continue;
                        string animId = ReadString(d, "animationId", "");
                        if (string.IsNullOrEmpty(animId)) animId = "gemini-hello"; // v2 compat (SPEC §4.4)
                        result.Add(new RunRecord
                        {
                            Ts = ReadString(d, "ts", ""),
                            Version = ReadString(d, "version", ""),
                            AnimationId = animId,
                            Fallback = ReadBool(d, "fallback", false),
                            FallbackReason = ReadString(d, "fallbackReason", ""),
                            Mode = ReadString(d, "mode", ""),
                            Theme = ReadString(d, "theme", ""),
                            WindowMode = ReadString(d, "windowMode", ""),
                            AppReadyMs = ReadInt(d, "appReadyMs", -1),
                            ExitReason = ReadString(d, "exitReason", ""),
                            DurationMs = ReadInt(d, "durationMs", 0),
                            AvgFrameMs = ReadDouble(d, "avgFrameMs", 0),
                            MaxFrameMs = ReadDouble(d, "maxFrameMs", 0)
                        });
                    }
                    catch { }
                }
                if (limit > 0 && result.Count > limit)
                {
                    result.RemoveRange(0, result.Count - limit);
                }
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to read runs.jsonl: " + ex.Message);
            }
            return result;
        }

        public static void WriteAtomic(string targetPath, string content)
        {
            string dir = Path.GetDirectoryName(targetPath);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            string tmpPath = targetPath + ".tmp." + Process.GetCurrentProcess().Id + "." + Guid.NewGuid().ToString("N").Substring(0, 6);
            File.WriteAllText(tmpPath, content, new UTF8Encoding(false));
            try
            {
                if (File.Exists(targetPath))
                {
                    File.Replace(tmpPath, targetPath, null, true);
                }
                else
                {
                    File.Move(tmpPath, targetPath);
                }
            }
            catch
            {
                try
                {
                    File.Copy(tmpPath, targetPath, true);
                }
                finally
                {
                    try { if (File.Exists(tmpPath)) File.Delete(tmpPath); } catch { }
                }
            }
        }

        private static int ReadInt(Dictionary<string, object> dict, string key, int def)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            try { return Convert.ToInt32(v, CultureInfo.InvariantCulture); }
            catch { return def; }
        }

        private static double ReadDouble(Dictionary<string, object> dict, string key, double def)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            try { return Convert.ToDouble(v, CultureInfo.InvariantCulture); }
            catch { return def; }
        }

        private static bool ReadBool(Dictionary<string, object> dict, string key, bool def)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            if (v is bool) return (bool)v;
            bool b;
            return bool.TryParse(v.ToString(), out b) ? b : def;
        }

        private static string ReadString(Dictionary<string, object> dict, string key, string def)
        {
            object v;
            if (!dict.TryGetValue(key, out v) || v == null) return def;
            return v.ToString();
        }
    }
}
