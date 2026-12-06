using System;
using System.Collections.Generic;
using System.Threading;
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

    internal sealed class QuarantineEntry
    {
        public string Version = "";
        public string Digest = "";
        public int ConsecutiveFailures;
        public bool Quarantined;
        public string LastReason = "";
        public string UpdatedAt = "";

        public Dictionary<string, object> ToDict()
        {
            return new Dictionary<string, object>
            {
                { "version", Version }, { "digest", Digest }, { "consecutiveFailures", ConsecutiveFailures },
                { "quarantined", Quarantined }, { "lastReason", LastReason }, { "updatedAt", UpdatedAt }
            };
        }
    }

    internal sealed class StateData
    {
        public readonly Dictionary<string, QuarantineEntry> Quarantine = new Dictionary<string, QuarantineEntry>();

        public QuarantineEntry MatchingFailure(AnimationInfo package, string digest)
        {
            QuarantineEntry entry;
            return Quarantine.TryGetValue(package.Id, out entry) && entry.Version == package.Version &&
                entry.Digest == digest ? entry : null;
        }

        public void RecordFailure(AnimationInfo package, string digest, string reason)
        {
            var previous = MatchingFailure(package, digest);
            var count = previous == null ? 1 : Math.Min(2, previous.ConsecutiveFailures + 1);
            Quarantine[package.Id] = new QuarantineEntry
            {
                Version = package.Version, Digest = digest, ConsecutiveFailures = count,
                Quarantined = count >= 2, LastReason = reason, UpdatedAt = DateTime.UtcNow.ToString("o")
            };
        }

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
        public int HostLaunchMs = -1;
        public int WebviewReadyMs = -1;
        public int FirstFrameMs = -1;
        public int ClickThroughMs = -1;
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
                { "hostLaunchMs", HostLaunchMs }, { "webviewReadyMs", WebviewReadyMs },
                { "firstFrameMs", FirstFrameMs }, { "clickThroughMs", ClickThroughMs },
                { "exitReason", ExitReason ?? "" },
                { "durationMs", DurationMs },
                { "avgFrameMs", Math.Round(AvgFrameMs, 2) },
                { "maxFrameMs", Math.Round(MaxFrameMs, 2) }
            };
        }
    }

    internal static class StateStore
    {
        private const string StateLock = "Local\\AntigravitySplashStateWrite";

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

                object records;
                if (dict.TryGetValue("quarantine", out records) && records is Dictionary<string, object>)
                {
                    foreach (var item in (Dictionary<string, object>)records)
                    {
                        var entry = item.Value as Dictionary<string, object>;
                        if (entry == null) continue;
                        state.Quarantine[item.Key] = new QuarantineEntry
                        {
                            Version = ReadString(entry, "version", ""), Digest = ReadString(entry, "digest", ""),
                            ConsecutiveFailures = ReadInt(entry, "consecutiveFailures", 0),
                            Quarantined = ReadBool(entry, "quarantined", false),
                            LastReason = ReadString(entry, "lastReason", ""), UpdatedAt = ReadString(entry, "updatedAt", "")
                        };
                    }
                }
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

        public static void Update(Action<StateData> change)
        {
            WithWriteLock(StateLock, () =>
            {
                var state = Load();
                change(state);
                Save(state);
                return true;
            });
        }

        private static void Save(StateData state)
        {
            var bounds = state.LastWindowBounds ?? new WindowBounds();
            var byAnimOut = new Dictionary<string, object>();
            foreach (var kv in state.PlayCountByAnimation) byAnimOut[kv.Key] = kv.Value;

            var quarantine = new Dictionary<string, object>();
            foreach (var entry in state.Quarantine) quarantine[entry.Key] = entry.Value.ToDict();
            var root = new Dictionary<string, object>
            {
                { "quarantine", quarantine },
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
            WriteAtomic(Paths.StatePath, json);
        }

        public static void AppendRunRecord(RunRecord rec, int maxRuns = 200)
        {
            WithWriteLock(StateLock, () =>
            {
                AppendRunRecordToFile(Paths.RunsJsonlPath, rec, maxRuns);
                return true;
            });
        }

        private static void AppendRunRecordToFile(string path, RunRecord rec, int maxRuns = 200)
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
                    foreach (var existingLine in existing)
                    {
                        if (string.IsNullOrWhiteSpace(existingLine)) continue;
                        try
                        {
                            if (serializer.Deserialize<Dictionary<string, object>>(existingLine) != null) lines.Add(existingLine);
                        }
                        catch (ArgumentException) { }
                        catch (InvalidOperationException) { }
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
                            HostLaunchMs = ReadInt(d, "hostLaunchMs", -1),
                            WebviewReadyMs = ReadInt(d, "webviewReadyMs", -1),
                            FirstFrameMs = ReadInt(d, "firstFrameMs", -1),
                            ClickThroughMs = ReadInt(d, "clickThroughMs", -1),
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

        public static T WithWriteLock<T>(string name, Func<T> action)
        {
            using (var mutex = new Mutex(false, name))
            {
                bool acquired;
                try { acquired = mutex.WaitOne(3000); }
                catch (AbandonedMutexException) { acquired = true; }
                if (!acquired) throw new TimeoutException("Timed out acquiring the write lock.");
                try { return action(); }
                finally { mutex.ReleaseMutex(); }
            }
        }

        public static void WriteAtomic(string targetPath, string content, Action beforeReplace = null)
        {
            WriteAtomicBytes(targetPath, new UTF8Encoding(false).GetBytes(content), beforeReplace);
        }

        public static void WriteAtomicBytes(string targetPath, byte[] bytes, Action beforeReplace = null)
        {
            string dir = Path.GetDirectoryName(targetPath);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            string temporary = targetPath + ".tmp." + Guid.NewGuid().ToString("N");
            try
            {
                using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    stream.Write(bytes, 0, bytes.Length);
                    stream.Flush(true);
                }
                if (beforeReplace != null) beforeReplace();
                if (File.Exists(targetPath)) File.Replace(temporary, targetPath, null);
                else File.Move(temporary, targetPath);
            }
            finally
            {
                try { File.Delete(temporary); } catch (IOException) { }
                catch (UnauthorizedAccessException) { }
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
