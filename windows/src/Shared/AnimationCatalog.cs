using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Security.Cryptography;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace AntigravitySplashLauncher
{
    internal sealed class AnimationInfo
    {
        public string Fingerprint()
        {
            try { return ComputeFingerprint(); }
            catch (IOException) { return ""; }
            catch (UnauthorizedAccessException) { return ""; }
        }

        private string ComputeFingerprint()
        {
            using (var sha = SHA256.Create())
            {
                var files = new List<string>(AnimationCatalog.SafePackageFiles(DirPath));
                files.Sort(StringComparer.Ordinal);
                foreach (string file in files)
                {
                    if ((File.GetAttributes(file) & FileAttributes.ReparsePoint) != 0) continue;
                    var name = Encoding.UTF8.GetBytes(file.Substring(DirPath.Length) + "\0");
                    sha.TransformBlock(name, 0, name.Length, name, 0);
                    byte[] digest;
                    using (var content = File.OpenRead(file))
                    using (var item = SHA256.Create()) digest = item.ComputeHash(content);
                    sha.TransformBlock(digest, 0, digest.Length, digest, 0);
                }
                sha.TransformFinalBlock(new byte[0], 0, 0);
                return BitConverter.ToString(sha.Hash).Replace("-", "").ToLowerInvariant();
            }
        }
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
                foreach (var file in SafePackageFiles(dirPath))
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
            catch (Exception ex)
            {
                info.InvalidReason = "Unsafe or unreadable package: " + ex.Message;
                return info;
            }

            string manifestPath;
            if (!TryResolveSafeRelative(dirPath, "manifest.json", out manifestPath) || !File.Exists(manifestPath) || new FileInfo(manifestPath).Length > 10 * 1024 * 1024)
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

            object minimum;
            string minRt = GetStr(manifest, "minRuntime", "");
            if (manifest.TryGetValue("minRuntime", out minimum) && minimum != null &&
                (!(minimum is string) || (minRt != "" && (!SemVer.IsMatch(minRt.Trim()) ||
                 CompareSemVer(minRt, Paths.AppVersion) > 0))))
            {
                info.InvalidReason = "Incompatible minRuntime";
                return info;
            }

            // entry, styles, thumbnail relative path checks
            object entryValue;
            if (manifest.TryGetValue("entry", out entryValue) && entryValue != null && !(entryValue is string))
            {
                info.InvalidReason = "Entry must be a relative path";
                return info;
            }
            string entry = GetStr(manifest, "entry", "animation.js");
            if (string.IsNullOrWhiteSpace(entry)) entry = "animation.js";
            string entryFull;
            if (!TryResolveSafeRelative(dirPath, entry, out entryFull) || !File.Exists(entryFull) || new FileInfo(entryFull).Length == 0 || new FileInfo(entryFull).Length > 10 * 1024 * 1024)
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
                    if (string.IsNullOrWhiteSpace(stStr) || !TryResolveSafeRelative(dirPath, stStr, out stFull) || !File.Exists(stFull) || new FileInfo(stFull).Length == 0 || new FileInfo(stFull).Length > 10 * 1024 * 1024)
                    {
                        info.InvalidReason = "Style file missing or unsafe path: " + stStr;
                        return info;
                    }
                }
            }

            object thumbValue;
            string thumb = GetStr(manifest, "thumbnail", "");
            if (manifest.TryGetValue("thumbnail", out thumbValue) && thumbValue != null)
            {
                string thumbFull;
                if (!TryResolveSafeRelative(dirPath, thumb, out thumbFull) || !File.Exists(thumbFull) || new FileInfo(thumbFull).Length == 0)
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
                if (ms == null) { info.InvalidReason = "Modes must be strings"; return info; }
                info.Modes.Add(ms);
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
            if (manifest.ContainsKey("params") && manifest["params"] != null && paramsSchema == null)
            {
                info.InvalidReason = "Invalid params schema";
                return info;
            }
            if (paramsSchema != null)
            {
                if (!SchemaValidator.ValidateSchemaDefinition(paramsSchema, out schemaErr))
                {
                    info.InvalidReason = "Invalid params schema: " + schemaErr;
                    return info;
                }
                info.ParamsSchema = paramsSchema;
            }

            var ui = GetDict(manifest, "ui");
            if (ui != null && ui.ContainsKey("skipBehavior"))
            {
                var behavior = ui["skipBehavior"] as string;
                if (behavior != "anywhere" && behavior != "buttonOnly")
                {
                    info.InvalidReason = "Invalid ui.skipBehavior";
                    return info;
                }
            }
            info.Valid = true;
            return info;
        }

        public const string DefaultId = "gemini-hello";
        public const string OfflineId = "pulse-dots";

        public static AnimationInfo OfflineFallback(List<AnimationInfo> catalog)
        {
            return catalog.Find(a => a.Valid && a.Id == OfflineId && a.Source == "builtin");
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

            AnimationInfo fallback = byId.ContainsKey(DefaultId) ? byId[DefaultId] : OfflineFallback(catalog) ?? (valid.Count > 0 ? valid[0] : null);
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

        internal static IEnumerable<string> SafePackageFiles(string root)
        {
            if ((File.GetAttributes(root) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("Package directory is a reparse point.");
            var pending = new Stack<string>();
            pending.Push(root);
            while (pending.Count > 0)
            {
                foreach (string item in Directory.EnumerateFileSystemEntries(pending.Pop()))
                {
                    var attributes = File.GetAttributes(item);
                    if ((attributes & FileAttributes.ReparsePoint) != 0)
                        throw new IOException("Package contains a reparse point.");
                    if ((attributes & FileAttributes.Directory) != 0) pending.Push(item);
                    else yield return item;
                }
            }
        }

        internal static bool TryResolveSafeRelative(string baseDir, string relPath, out string fullPath)
        {
            fullPath = null;
            if (string.IsNullOrWhiteSpace(relPath)) return false;
            if (Path.IsPathRooted(relPath) || relPath.Contains("\\") || relPath.Contains(":") ||
                Array.IndexOf(relPath.Split('/'), "..") >= 0) return false;
            try
            {
                string normBase = Path.GetFullPath(baseDir).TrimEnd('\\', '/') + Path.DirectorySeparatorChar;
                string candidate = Path.GetFullPath(Path.Combine(baseDir, relPath.Replace('/', Path.DirectorySeparatorChar)));
                if (!candidate.StartsWith(normBase, StringComparison.OrdinalIgnoreCase)) return false;
                if (HasReparsePoint(baseDir, candidate)) return false;
                fullPath = candidate;
                return true;
            }
            catch
            {
                return false;
            }
        }

        private static bool HasReparsePoint(string root, string file)
        {
            string boundary = Path.GetFullPath(root).TrimEnd('\\', '/');
            string current = file;
            while (true)
            {
                if ((File.Exists(current) || Directory.Exists(current)) &&
                    (File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0) return true;
                if (string.Equals(current, boundary, StringComparison.OrdinalIgnoreCase)) return false;
                current = Path.GetDirectoryName(current);
                if (string.IsNullOrEmpty(current)) return true;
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

        private static readonly Regex SemVer = new Regex(@"^v?(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$");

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
            string core = v.Trim().TrimStart('v').Split('-', '+')[0];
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
