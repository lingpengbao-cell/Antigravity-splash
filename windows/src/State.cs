using System;
using System.Collections.Generic;
using System.Diagnostics;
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
        public WindowBounds LastWindowBounds;
        public string LastResolvedTheme = "light";
        public string AppAumid = "";
    }

    internal sealed class RunRecord
    {
        public string Ts = "";
        public string Mode = "";
        public string Theme = "";
        public string WindowMode = "";
        public int AppReadyMs = -1;
        public string ExitReason = "";
        public int DurationMs = 0;
    }

    internal static class StateStore
    {
        private const int MaxRunsLines = 50;

        public static StateData Load()
        {
            var state = new StateData();
            try
            {
                if (!File.Exists(Paths.StatePath)) return state;
                string raw = File.ReadAllText(Paths.StatePath, Encoding.UTF8);
                if (string.IsNullOrWhiteSpace(raw)) return state;

                var serializer = new JavaScriptSerializer();
                var dict = serializer.Deserialize<Dictionary<string, object>>(raw);
                if (dict == null) return state;

                state.PlayCount = ReadInt(dict, "playCount", 0);
                if (state.PlayCount < 0) state.PlayCount = 0;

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
            if (state == null) return;
            try
            {
                Directory.CreateDirectory(Paths.DataDir);
                var bounds = state.LastWindowBounds ?? new WindowBounds();
                var root = new Dictionary<string, object>
                {
                    { "playCount", state.PlayCount },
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
                WriteAtomic(Paths.StatePath, json);
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to save state.json: " + ex.Message);
            }
        }

        public static void AppendRunRecord(RunRecord rec)
        {
            if (rec == null) return;
            try
            {
                Directory.CreateDirectory(Paths.LogsDir);
                var obj = new Dictionary<string, object>
                {
                    { "ts", string.IsNullOrEmpty(rec.Ts) ? DateTime.UtcNow.ToString("o") : rec.Ts },
                    { "mode", rec.Mode ?? "" },
                    { "theme", rec.Theme ?? "" },
                    { "windowMode", rec.WindowMode ?? "" },
                    { "appReadyMs", rec.AppReadyMs },
                    { "exitReason", rec.ExitReason ?? "" },
                    { "durationMs", rec.DurationMs }
                };
                var serializer = new JavaScriptSerializer();
                string line = serializer.Serialize(obj);

                var lines = new List<string>();
                if (File.Exists(Paths.RunsJsonlPath))
                {
                    string[] existing = File.ReadAllLines(Paths.RunsJsonlPath, Encoding.UTF8);
                    foreach (var l in existing)
                    {
                        if (!string.IsNullOrWhiteSpace(l)) lines.Add(l);
                    }
                }
                lines.Add(line);
                if (lines.Count > MaxRunsLines)
                {
                    lines.RemoveRange(0, lines.Count - MaxRunsLines);
                }

                string content = string.Join(Environment.NewLine, lines.ToArray()) + Environment.NewLine;
                WriteAtomic(Paths.RunsJsonlPath, content);
            }
            catch (Exception ex)
            {
                Log.Warn("Failed to append runs.jsonl: " + ex.Message);
            }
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
            try { return Convert.ToInt32(v, System.Globalization.CultureInfo.InvariantCulture); }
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
