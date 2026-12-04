using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace AntigravitySplashLauncher
{
    internal sealed class AnimationInfo
    {
        public string Id = "";
        public string DirPath = "";
        public string Source = "builtin"; // builtin | user
        public bool Valid = false;
        public string InvalidReason = "";
        public List<string> Warnings = new List<string>();
        public Dictionary<string, object> Manifest = new Dictionary<string, object>();
        public string Entry = "animation.js";
        public string ThumbnailPath = "";
        public string Version = "";
        public object Name = "";
        public object Description = "";
        public object Author = null;
        public List<string> Modes = new List<string>();
        public List<string> Themes = new List<string>();
        public List<string> Tags = new List<string>();
        public Dictionary<string, object> TimingsSchema = null;
        public Dictionary<string, object> ParamsSchema = null;
        public long TotalSizeBytes = 0;

        public string BaseUrl
        {
            get
            {
                if (Source == "user")
                {
                    return "https://user.agsplash.example/" + Uri.EscapeDataString(Id) + "/";
                }
                return "https://assets.agsplash.example/animations/" + Uri.EscapeDataString(Id) + "/";
            }
        }

        public Dictionary<string, object> BuildResolvedSpec(SplashConfig cfg, List<string> warningsOut = null)
        {
            var ov = (cfg != null && cfg.Animation != null && cfg.Animation.Overrides != null && cfg.Animation.Overrides.ContainsKey(Id))
                ? cfg.Animation.Overrides[Id] : null;
            var timings = SchemaValidator.MergeAndSanitize(TimingsSchema, ov != null ? ov.Timings : null, warningsOut, "timings");
            var parameters = SchemaValidator.MergeAndSanitize(ParamsSchema, ov != null ? ov.Params : null, warningsOut, "params");

            return new Dictionary<string, object>
            {
                { "id", Id },
                { "baseUrl", BaseUrl },
                { "entry", Entry },
                { "manifest", Manifest },
                { "params", parameters },
                { "timings", timings }
            };
        }
    }

    internal static class AnimationCatalog
    {
        private static readonly Regex IdRegex = new Regex("^[a-z0-9][a-z0-9-]{1,40}$", RegexOptions.Compiled);
        private const long WarnDirSizeBytes = 5L * 1024 * 1024;
        private const long MaxDirSizeBytes = 20L * 1024 * 1024;
        private const long MaxThumbSizeBytes = 256L * 1024;

        public static List<AnimationInfo> ScanAll()
        {
            var result = new List<AnimationInfo>();
            var builtInIds = new HashSet<string>(StringComparer.Ordinal);

            ScanDirectory(Paths.BuiltInAnimationsDir, "builtin", builtInIds, result);
            ScanDirectory(Paths.UserAnimationsDir, "user", builtInIds, result);

            result.Sort((a, b) =>
            {
                if (a.Id == "gemini-hello" && b.Id != "gemini-hello") return -1;
                if (b.Id == "gemini-hello" && a.Id != "gemini-hello") return 1;
                if (a.Id == "pulse-dots" && b.Id != "pulse-dots") return -1;
                if (b.Id == "pulse-dots" && a.Id != "pulse-dots") return 1;
                int s = string.Compare(a.Source, b.Source, StringComparison.Ordinal);
                if (s != 0) return s;
                return string.Compare(a.Id, b.Id, StringComparison.Ordinal);
            });
            return result;
        }

        private static void ScanDirectory(string rootDir, string source, HashSet<string> builtInIds, List<AnimationInfo> result)
        {
            if (string.IsNullOrEmpty(rootDir) || !Directory.Exists(rootDir)) return;
            string[] dirs;
            try { dirs = Directory.GetDirectories(rootDir); }
            catch { return; }

            foreach (var dir in dirs)
            {
                string dirName = Path.GetFileName(dir);
                if (string.IsNullOrEmpty(dirName) || dirName.StartsWith("_", StringComparison.Ordinal)) continue;
                var info = LoadAndValidate(dir, dirName, source, builtInIds);
                if (source == "builtin" && info.Valid)
                {
                    builtInIds.Add(info.Id);
                }
                result.Add(info);
            }
        }

        private static AnimationInfo LoadAndValidate(string dirPath, string dirName, string source, HashSet<string> builtInIds)
        {
            var info = new AnimationInfo
            {
                Id = dirName,
                DirPath = dirPath,
                Source = source,
                Name = dirName
            };

            // Directory size check
            try
            {
                long total = 0;
                foreach (var file in Directory.GetFiles(dirPath, "*", SearchOption.AllDirectories))
                {
                    try { total += new FileInfo(file).Length; } catch { }
                }
                info.TotalSizeBytes = total;
                if (total > MaxDirSizeBytes)
                {
                    info.InvalidReason = "Directory size exceeds 20MB limit";
                    return info;
                }
                if (total > WarnDirSizeBytes)
                {
                    info.Warnings.Add("Directory size exceeds 5MB recommendation");
                }
            }
            catch { }

            string manifestPath = Path.Combine(dirPath, "manifest.json");
            if (!File.Exists(manifestPath))
            {
                info.InvalidReason = "Missing manifest.json";
                return info;
            }

            Dictionary<string, object> manifest;
            try
            {
                var ser = new JavaScriptSerializer { MaxJsonLength = 4 * 1024 * 1024 };
                manifest = ser.Deserialize<Dictionary<string, object>>(File.ReadAllText(manifestPath, Encoding.UTF8));
            }
            catch (Exception ex)
            {
                info.InvalidReason = "Invalid manifest.json: " + ex.Message;
                return info;
            }

            if (manifest == null)
            {
                info.InvalidReason = "Empty manifest.json";
                return info;
            }
            info.Manifest = manifest;

            // schemaVersion == 1, apiVersion == 1
            long schemaVer;
            if (!TryGetLong(manifest, "schemaVersion", out schemaVer) || schemaVer != 1)
            {
                info.InvalidReason = "schemaVersion must be 1";
                return info;
            }
            long apiVer;
            if (!TryGetLong(manifest, "apiVersion", out apiVer) || apiVer != 1)
            {
                info.InvalidReason = "apiVersion must be 1";
                return info;
            }

            // id validation
            string id = GetStr(manifest, "id", "");
            if (string.IsNullOrEmpty(id) || !IdRegex.IsMatch(id))
            {
                info.InvalidReason = "Invalid id format (must match ^[a-z0-9][a-z0-9-]{1,40}$)";
                return info;
            }
            if (!string.Equals(id, dirName, StringComparison.Ordinal))
            {
                info.InvalidReason = "manifest id '" + id + "' does not match directory name '" + dirName + "'";
                return info;
            }
            info.Id = id;

            if (source == "user" && builtInIds.Contains(id))
            {
                info.InvalidReason = "duplicate-id";
                return info;
            }

            // name & version
            object nameObj;
            if (!manifest.TryGetValue("name", out nameObj) || !HasNonEmptyLocalizedText(nameObj))
            {
                info.InvalidReason = "Missing or empty 'name'";
                return info;
            }
            info.Name = nameObj;

            if (manifest.ContainsKey("description")) info.Description = manifest["description"];
            if (manifest.ContainsKey("author")) info.Author = manifest["author"];

            string ver = GetStr(manifest, "version", "");
            if (string.IsNullOrWhiteSpace(ver))
            {
                info.InvalidReason = "Missing or empty 'version'";
                return info;
            }
            info.Version = ver;

            // minRuntime
            string minRt = GetStr(manifest, "minRuntime", "");
            if (!string.IsNullOrWhiteSpace(minRt) && CompareSemVer(minRt, Paths.AppVersion) > 0)
            {
                info.InvalidReason = "Requires runtime >= " + minRt + " (current: " + Paths.AppVersion + ")";
                return info;
            }

            // entry, styles, thumbnail relative path checks
            string entry = GetStr(manifest, "entry", "animation.js");
            if (string.IsNullOrWhiteSpace(entry)) entry = "animation.js";
            string entryFull;
            if (!TryResolveSafeRelative(dirPath, entry, out entryFull) || !File.Exists(entryFull))
            {
                info.InvalidReason = "Entry file missing or unsafe path: " + entry;
                return info;
            }
            info.Entry = entry;

            object stylesObj;
            if (manifest.TryGetValue("styles", out stylesObj) && stylesObj != null)
            {
                var stylesList = SchemaValidator.AsObjectList(stylesObj);
                if (stylesList == null)
                {
                    info.InvalidReason = "'styles' must be an array";
                    return info;
                }
                foreach (var st in stylesList)
                {
                    var stStr = st as string;
                    string stFull;
                    if (string.IsNullOrWhiteSpace(stStr) || !TryResolveSafeRelative(dirPath, stStr, out stFull) || !File.Exists(stFull))
                    {
                        info.InvalidReason = "Style file missing or unsafe path: " + stStr;
                        return info;
                    }
                }
            }

            string thumb = GetStr(manifest, "thumbnail", "");
            if (!string.IsNullOrWhiteSpace(thumb))
            {
                string thumbFull;
                if (!TryResolveSafeRelative(dirPath, thumb, out thumbFull) || !File.Exists(thumbFull))
                {
                    info.InvalidReason = "Thumbnail missing or unsafe path: " + thumb;
                    return info;
                }
                if (new FileInfo(thumbFull).Length > MaxThumbSizeBytes)
                {
                    info.InvalidReason = "Thumbnail exceeds 256KB limit";
                    return info;
                }
                info.ThumbnailPath = thumbFull;
            }

            // modes must contain "full"
            object modesObj;
            if (!manifest.TryGetValue("modes", out modesObj) || modesObj == null)
            {
                info.InvalidReason = "Missing 'modes' array";
                return info;
            }
            var modesList = SchemaValidator.AsObjectList(modesObj);
            if (modesList == null)
            {
                info.InvalidReason = "'modes' must be an array";
                return info;
            }
            foreach (var m in modesList)
            {
                var ms = m as string;
                if (!string.IsNullOrEmpty(ms)) info.Modes.Add(ms);
            }
            if (!info.Modes.Contains("full"))
            {
                info.InvalidReason = "'modes' must include 'full'";
                return info;
            }

            object themesObj;
            if (manifest.TryGetValue("themes", out themesObj) && themesObj != null)
            {
                var tl = SchemaValidator.AsObjectList(themesObj);
                if (tl != null) foreach (var x in tl) if (x is string) info.Themes.Add((string)x);
            }
            if (info.Themes.Count == 0) { info.Themes.Add("light"); info.Themes.Add("dark"); }

            object tagsObj;
            if (manifest.TryGetValue("tags", out tagsObj) && tagsObj != null)
            {
                var tl = SchemaValidator.AsObjectList(tagsObj);
                if (tl != null) foreach (var x in tl) if (x is string) info.Tags.Add((string)x);
            }

            // exit.fadeStartAt in 0..0.95
            var exitDict = GetDict(manifest, "exit");
            if (exitDict != null && exitDict.ContainsKey("fadeStartAt"))
            {
                double fsa;
                if (!SchemaValidator.TryGetNumber(exitDict["fadeStartAt"], out fsa) || fsa < 0 || fsa > 0.95)
                {
                    info.InvalidReason = "exit.fadeStartAt must be between 0 and 0.95";
                    return info;
                }
            }

            // preload.timeoutMs in 100..2000
            var preloadDict = GetDict(manifest, "preload");
            if (preloadDict != null && preloadDict.ContainsKey("timeoutMs"))
            {
                double ptm;
                if (!SchemaValidator.TryGetNumber(preloadDict["timeoutMs"], out ptm) || ptm < 100 || ptm > 2000)
                {
                    info.InvalidReason = "preload.timeoutMs must be between 100 and 2000";
                    return info;
                }
            }

            // timings & params schema validation
            var timingsSchema = GetDict(manifest, "timings");
            if (timingsSchema == null)
            {
                info.InvalidReason = "Missing 'timings' schema object";
                return info;
            }
            string schemaErr;
            if (!SchemaValidator.ValidateSchemaDefinition(timingsSchema, out schemaErr))
            {
                info.InvalidReason = "Invalid timings schema: " + schemaErr;
                return info;
            }
            info.TimingsSchema = timingsSchema;

            var paramsSchema = GetDict(manifest, "params");
            if (paramsSchema != null)
            {
                if (!SchemaValidator.ValidateSchemaDefinition(paramsSchema, out schemaErr))
                {
                    info.InvalidReason = "Invalid params schema: " + schemaErr;
                    return info;
                }
                info.ParamsSchema = paramsSchema;
            }

            info.Valid = true;
            return info;
        }

        public static AnimationInfo SelectAnimation(
            List<AnimationInfo> catalog,
            SplashConfig config,
            StateData state,
            string cliAnimationOverride,
            bool previewMode,
            out bool stateMutated)
        {
            stateMutated = false;
            var valid = new List<AnimationInfo>();
            var byId = new Dictionary<string, AnimationInfo>(StringComparer.Ordinal);
            foreach (var a in catalog)
            {
                if (a.Valid)
                {
                    valid.Add(a);
                    byId[a.Id] = a;
                }
            }

            AnimationInfo fallback = byId.ContainsKey("gemini-hello")
                ? byId["gemini-hello"]
                : (byId.ContainsKey("pulse-dots") ? byId["pulse-dots"] : (valid.Count > 0 ? valid[0] : null));
            if (valid.Count == 0) return null;

            // CLI --animation <id> overrides everything
            if (!string.IsNullOrWhiteSpace(cliAnimationOverride))
            {
                AnimationInfo cliAnim;
                if (byId.TryGetValue(cliAnimationOverride.Trim(), out cliAnim))
                {
                    return cliAnim;
                }
                Log.Warn("CLI --animation '" + cliAnimationOverride + "' not found or invalid; falling back.");
                return fallback;
            }

            string selection = (config != null && config.Animation != null && !string.IsNullOrEmpty(config.Animation.Selection))
                ? config.Animation.Selection : "fixed";

            if (selection == "fixed")
            {
                string activeId = (config != null && config.Animation != null) ? config.Animation.Active : "gemini-hello";
                AnimationInfo active;
                if (!string.IsNullOrEmpty(activeId) && byId.TryGetValue(activeId, out active)) return active;
                return fallback;
            }

            // Build candidate pool
            var pool = new List<AnimationInfo>();
            if (config != null && config.Animation != null && config.Animation.Pool != null && config.Animation.Pool.Count > 0)
            {
                foreach (var pid in config.Animation.Pool)
                {
                    AnimationInfo pa;
                    if (byId.TryGetValue(pid, out pa)) pool.Add(pa);
                }
            }
            if (pool.Count == 0) pool = valid;

            if (selection == "random")
            {
                var candidates = pool;
                if (pool.Count >= 2 && state != null && !string.IsNullOrEmpty(state.LastAnimationId))
                {
                    var filtered = pool.FindAll(a => a.Id != state.LastAnimationId);
                    if (filtered.Count > 0) candidates = filtered;
                }
                var rng = new Random(Guid.NewGuid().GetHashCode());
                return candidates[rng.Next(candidates.Count)];
            }

            if (selection == "sequence")
            {
                int cursor = state != null ? Math.Max(0, state.AnimationCursor) : 0;
                var picked = pool[cursor % pool.Count];
                if (!previewMode && state != null)
                {
                    state.AnimationCursor = cursor + 1;
                    stateMutated = true;
                }
                return picked;
            }

            if (selection == "daily")
            {
                string dateKey = DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
                uint hash = Fnv1a32(dateKey);
                return pool[(int)(hash % (uint)pool.Count)];
            }

            return fallback;
        }

        public static uint Fnv1a32(string text)
        {
            uint hash = 2166136261u;
            byte[] bytes = Encoding.UTF8.GetBytes(text ?? "");
            for (int i = 0; i < bytes.Length; i++)
            {
                hash ^= bytes[i];
                hash *= 16777619u;
            }
            return hash;
        }

        public static string ReadThumbnailDataUri(AnimationInfo info)
        {
            if (info == null || string.IsNullOrEmpty(info.ThumbnailPath) || !File.Exists(info.ThumbnailPath)) return "";
            try
            {
                string ext = Path.GetExtension(info.ThumbnailPath).ToLowerInvariant();
                string mime = "image/png";
                if (ext == ".svg") mime = "image/svg+xml";
                else if (ext == ".webp") mime = "image/webp";
                else if (ext == ".jpg" || ext == ".jpeg") mime = "image/jpeg";
                byte[] bytes = File.ReadAllBytes(info.ThumbnailPath);
                return "data:" + mime + ";base64," + Convert.ToBase64String(bytes);
            }
            catch
            {
                return "";
            }
        }

        public static Dictionary<string, object> LoadLintCache()
        {
            try
            {
                if (File.Exists(Paths.LintCachePath))
                {
                    var ser = new JavaScriptSerializer();
                    return ser.Deserialize<Dictionary<string, object>>(File.ReadAllText(Paths.LintCachePath, Encoding.UTF8))
                        ?? new Dictionary<string, object>();
                }
            }
            catch { }
            return new Dictionary<string, object>();
        }

        public static void SaveLintResult(string animationId, Dictionary<string, object> lintResult)
        {
            if (string.IsNullOrEmpty(animationId) || lintResult == null) return;
            try
            {
                var cache = LoadLintCache();
                cache[animationId] = lintResult;
                var ser = new JavaScriptSerializer();
                StateStore.WriteAtomic(Paths.LintCachePath, JsonFormatter.Format(ser.Serialize(cache)));
            }
            catch { }
        }

        private static bool TryResolveSafeRelative(string baseDir, string relPath, out string fullPath)
        {
            fullPath = null;
            if (string.IsNullOrWhiteSpace(relPath)) return false;
            if (Path.IsPathRooted(relPath) || relPath.Contains("..")) return false;
            try
            {
                string normBase = Path.GetFullPath(baseDir).TrimEnd('\\', '/') + Path.DirectorySeparatorChar;
                string candidate = Path.GetFullPath(Path.Combine(baseDir, relPath.Replace('/', Path.DirectorySeparatorChar)));
                if (!candidate.StartsWith(normBase, StringComparison.OrdinalIgnoreCase)) return false;
                fullPath = candidate;
                return true;
            }
            catch
            {
                return false;
            }
        }

        private static bool HasNonEmptyLocalizedText(object obj)
        {
            var s = obj as string;
            if (s != null) return !string.IsNullOrWhiteSpace(s);
            var d = obj as Dictionary<string, object>;
            if (d != null)
            {
                foreach (var kv in d)
                {
                    var vs = kv.Value as string;
                    if (!string.IsNullOrWhiteSpace(vs)) return true;
                }
            }
            return false;
        }

        private static int CompareSemVer(string a, string b)
        {
            int[] pa = ParseSemVer(a);
            int[] pb = ParseSemVer(b);
            for (int i = 0; i < 3; i++)
            {
                if (pa[i] != pb[i]) return pa[i].CompareTo(pb[i]);
            }
            return 0;
        }

        private static int[] ParseSemVer(string v)
        {
            int[] res = { 0, 0, 0 };
            if (string.IsNullOrWhiteSpace(v)) return res;
            string core = v.Trim().Split('-')[0];
            string[] parts = core.Split('.');
            for (int i = 0; i < Math.Min(3, parts.Length); i++)
            {
                int n;
                if (int.TryParse(parts[i], NumberStyles.Integer, CultureInfo.InvariantCulture, out n)) res[i] = n;
            }
            return res;
        }

        private static bool TryGetLong(Dictionary<string, object> d, string key, out long val)
        {
            val = 0;
            object o;
            if (!d.TryGetValue(key, out o) || o == null) return false;
            return SchemaValidator.TryGetInteger(o, out val);
        }

        private static string GetStr(Dictionary<string, object> d, string key, string def)
        {
            object o;
            if (d.TryGetValue(key, out o) && o is string) return (string)o;
            return def;
        }

        private static Dictionary<string, object> GetDict(Dictionary<string, object> d, string key)
        {
            object o;
            if (d.TryGetValue(key, out o)) return o as Dictionary<string, object>;
            return null;
        }
    }
}
