using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32;

namespace AntigravitySplashLauncher
{
    internal static class McpServer
    {
        private const string ManagerUiUri = "ui://antigravity-splash/manager.html";
        private const string ManagerUiMime = "text/html;profile=mcp-app";
        private const uint SPI_GETCLIENTAREAANIMATION = 0x1042;
        private static readonly string[] SupportedProtocols = { "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05" };
        private static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 32 * 1024 * 1024 };

        [DllImport("user32.dll")]
        private static extern bool SystemParametersInfo(uint uiAction, uint uiParam, out bool pvParam, uint fWinIni);

        private static bool DetectSystemReducedMotion()
        {
            try
            {
                bool animationsEnabled = true;
                if (SystemParametersInfo(SPI_GETCLIENTAREAANIMATION, 0, out animationsEnabled, 0))
                {
                    return !animationsEnabled;
                }
            }
            catch (Exception ex)
            {
                Log.Warn("DetectSystemReducedMotion failed: " + ex.Message);
            }
            return false;
        }

        private static Dictionary<string, object> BuildSystemInfo()
        {
            return new Dictionary<string, object>
            {
                { "platform", "windows" },
                { "reducedMotion", DetectSystemReducedMotion() }
            };
        }

        // 30-second cache for shortcut status (SPEC §6.3)
        private static Dictionary<string, object> _cachedStatus = null;
        private static DateTime _cachedStatusTime = DateTime.MinValue;
        private static bool _uninstallQueued;

        public static int Main(string[] args)
        {
            Console.InputEncoding = new UTF8Encoding(false);
            Console.OutputEncoding = new UTF8Encoding(false);
            Log.InitMcp();

            string line;
            while (!_uninstallQueued && (line = Console.ReadLine()) != null)
            {
                if (string.IsNullOrWhiteSpace(line)) continue;
                HandleLine(line);
            }
            Log.Info("AntigravitySplashMcp exiting.");
            return 0;
        }

        private static void HandleLine(string line)
        {
            Dictionary<string, object> req;
            try
            {
                req = Json.Deserialize<Dictionary<string, object>>(line);
            }
            catch (Exception ex)
            {
                Log.Warn("Invalid JSON-RPC input: " + ex.Message);
                WriteResponse(null, null, -32700, "Parse error: " + ex.Message);
                return;
            }

            if (req == null) return;
            string method = GetStr(req, "method", "");
            bool hasId = req.ContainsKey("id");
            object id = hasId ? req["id"] : null;
            var @params = GetDict(req, "params") ?? new Dictionary<string, object>();

            if (!hasId)
            {
                // JSON-RPC notification (e.g. notifications/initialized)
                return;
            }

            try
            {
                switch (method)
                {
                    case "initialize":
                        WriteResponse(id, HandleInitialize(@params), 0, null);
                        break;
                    case "ping":
                        WriteResponse(id, new Dictionary<string, object>(), 0, null);
                        break;
                    case "tools/list":
                        WriteResponse(id, HandleToolsList(), 0, null);
                        break;
                    case "tools/call":
                        WriteResponse(id, HandleToolsCall(@params), 0, null);
                        break;
                    case "resources/list":
                        WriteResponse(id, HandleResourcesList(), 0, null);
                        break;
                    case "resources/read":
                        if (GetStr(@params, "uri", "") != ManagerUiUri)
                            WriteResponse(id, null, -32602, "Unknown resource URI");
                        else
                            WriteResponse(id, HandleResourcesRead(@params), 0, null);
                        break;
                    default:
                        WriteResponse(id, null, -32601, "Method not found: " + method);
                        break;
                }
            }
            catch (Exception ex)
            {
                Log.Error("Error handling " + method + ": " + ex);
                WriteResponse(id, null, -32603, "Internal error: " + ex.Message);
            }
        }

        private static void WriteResponse(object id, object result, int errorCode, string errorMessage)
        {
            var resp = new Dictionary<string, object>
            {
                { "jsonrpc", "2.0" },
                { "id", id }
            };
            if (errorMessage != null)
            {
                resp["error"] = new Dictionary<string, object>
                {
                    { "code", errorCode },
                    { "message", errorMessage }
                };
            }
            else
            {
                resp["result"] = result ?? new Dictionary<string, object>();
            }
            Console.Out.WriteLine(Json.Serialize(resp));
            Console.Out.Flush();
        }

        private static Dictionary<string, object> HandleInitialize(Dictionary<string, object> p)
        {
            string requested = GetStr(p, "protocolVersion", "");
            string chosen = SupportedProtocols[0];
            foreach (var v in SupportedProtocols)
            {
                if (string.Equals(v, requested, StringComparison.Ordinal))
                {
                    chosen = v;
                    break;
                }
            }

            return new Dictionary<string, object>
            {
                { "protocolVersion", chosen },
                { "capabilities", new Dictionary<string, object>
                    {
                        { "tools", new Dictionary<string, object>() },
                        { "resources", new Dictionary<string, object>() }
                    }
                },
                { "serverInfo", new Dictionary<string, object>
                    {
                        { "name", "antigravity-splash-mcp" },
                        { "version", Paths.AppVersion }
                    }
                }
            };
        }

        private static Dictionary<string, object> HandleResourcesList()
        {
            return new Dictionary<string, object>
            {
                { "resources", new object[]
                    {
                        new Dictionary<string, object>
                        {
                            { "uri", ManagerUiUri },
                            { "name", "Antigravity Splash Manager" },
                            { "description", "Interactive management panel for Antigravity Splash v3." },
                            { "mimeType", ManagerUiMime },
                            { "_meta", new Dictionary<string, object>
                                {
                                    { "ui", new Dictionary<string, object> { { "prefersBorder", false } } }
                                }
                            }
                        }
                    }
                }
            };
        }

        private static Dictionary<string, object> HandleResourcesRead(Dictionary<string, object> p)
        {
            string uri = GetStr(p, "uri", "");
            if (!string.Equals(uri, ManagerUiUri, StringComparison.Ordinal))
            {
                throw new Exception("Unknown resource URI: " + uri);
            }
            string htmlPath = Paths.UiHtmlPath;
            string html = File.Exists(htmlPath)
                ? File.ReadAllText(htmlPath, Encoding.UTF8)
                : "<!doctype html><html><body style='font-family:sans-serif;padding:24px'><h3>Antigravity Splash Manager</h3><p>manager.html not found at: " + htmlPath + "</p></body></html>";

            return new Dictionary<string, object>
            {
                { "contents", new object[]
                    {
                        new Dictionary<string, object>
                        {
                            { "uri", ManagerUiUri },
                            { "mimeType", ManagerUiMime },
                            { "text", html },
                            { "_meta", new Dictionary<string, object>
                                {
                                    { "ui", new Dictionary<string, object> { { "prefersBorder", false } } }
                                }
                            }
                        }
                    }
                }
            };
        }

        private static readonly List<object> ToolContract = LoadToolContract();

        private static List<object> LoadToolContract()
        {
            try
            {
                string path = Path.Combine(Paths.RuntimeDir, "mcp-contract.json");
                if (!File.Exists(path)) path = Path.Combine(Paths.ToolsDir, "mcp-contract.json");
                var contract = Json.Deserialize<Dictionary<string, object>>(File.ReadAllText(path, Encoding.UTF8));
                if (GetInt(contract, "version", -1) != 1) throw new InvalidDataException("Unsupported MCP contract.");
                return SchemaValidator.AsObjectList(contract["tools"]);
            }
            catch (Exception ex) { Log.Error("Could not load MCP contract: " + ex.Message); }
            return new List<object>();
        }

        private static Dictionary<string, object> HandleToolsList()
        {
            return new Dictionary<string, object> { { "tools", ToolContract } };
        }

        private static Dictionary<string, object> ToolFailure(string code, string message, string path = "")
        {
            return ToolResult(message, new Dictionary<string, object>
            {
                { "ok", false },
                { "errors", new[] { new Dictionary<string, object> { { "code", code }, { "path", path }, { "message", message } } } }
            }, true);
        }

        private static Dictionary<string, object> ToolResult(string summaryText, Dictionary<string, object> structured, bool isError = false)
        {
            var r = new Dictionary<string, object>
            {
                { "content", new object[] { new Dictionary<string, object> { { "type", "text" }, { "text", summaryText } } } },
                { "structuredContent", structured ?? new Dictionary<string, object>() }
            };
            if (isError) r["isError"] = true;
            return r;
        }

        private static Dictionary<string, object> HandleToolsCall(Dictionary<string, object> p)
        {
            string name = GetStr(p, "name", "");
            var tool = ToolContract.Find(item => GetStr(item as Dictionary<string, object>, "name", "") == name)
                as Dictionary<string, object>;
            if (tool == null) return ToolFailure("UNKNOWN_TOOL", "未知工具。");
            var args = GetDict(p, "arguments");
            if (args == null && p.ContainsKey("arguments")) return ToolFailure("INVALID_ARGUMENTS", "arguments 必须是对象。");
            args = args ?? new Dictionary<string, object>();
            var schema = GetDict(tool, "inputSchema");
            object required;
            if (schema.TryGetValue("required", out required))
            {
                foreach (string key in SchemaValidator.AsObjectList(required))
                {
                    if (args.ContainsKey(key)) continue;
                    if (name == "splash_reset_config") return ToolFailure("INVALID_SECTION", "请明确指定配置节或 all。", key);
                    if (name == "splash_uninstall") return ToolFailure("CONFIRMATION_REQUIRED", "卸载需要二次确认。", key);
                    return ToolFailure("INVALID_ARGUMENTS", "缺少必填参数。", key);
                }
            }
            var validation = SchemaValidator.Validate(schema, args, "");
            if (validation.Count > 0) return ToolFailure("INVALID_ARGUMENTS", validation[0].Message, validation[0].Path);

            switch (name)
            {
                case "open_splash_manager":
                {
                    string tab = GetStr(args, "tab", "overview");
                    var ov = BuildOverview();
                    return ToolResult("已打开开机动画管理面板（当前选项卡：" + tab + "）。", new Dictionary<string, object>
                    {
                        { "tab", tab },
                        { "overview", ov }
                    });
                }
                case "splash_get_overview":
                {
                    var ov = BuildOverview();
                    string active = GetStr(GetDict(ov, "animation"), "active", "gemini-hello");
                    bool en = GetBool(ov, "enabled", true);
                    return ToolResult(string.Format("开机动画{0}，当前动画：{1}，版本：{2}。", en ? "已启用" : "已关闭", active, Paths.AppVersion), ov);
                }
                case "splash_get_stats":
                {
                    int limit = GetInt(args, "limit", 200);
                    string animFilter = GetStr(args, "animationId", "");
                    var runs = StateStore.ReadRunRecords(Math.Max(1, Math.Min(1000, limit)));
                    var data = StatsAnalyzer.Analyze(runs, animFilter);
                    var sum = GetDict(data, "summary");
                    var ar = GetDict(sum, "appReadyMs");
                    string text = string.Format("共 {0} 条冷启动记录，appReadyMs 中位数 {1}ms / P95 {2}ms，平均总时长 {3}ms。",
                        data["count"], ar["median"], ar["p95"], sum["avgDurationMs"]);
                    return ToolResult(text, data);
                }
                case "splash_get_config":
                {
                    bool includeSchema = GetBool(args, "includeSchema", false);
                    var effective = SplashConfig.LoadOrBootstrap().ToSerializableDict();
                    var userRaw = SplashConfig.LoadRawUserDict(Paths.UserConfigPath);
                    var defaults = SplashConfig.LoadDefaultDict();
                    var data = new Dictionary<string, object>
                    {
                        { "effective", effective },
                        { "user", userRaw },
                        { "defaults", defaults },
                        { "system", BuildSystemInfo() }
                    };
                    if (includeSchema) data["schema"] = SplashConfig.LoadSchema();
                    return ToolResult("已读取开机动画配置（v3）。", data);
                }
                case "splash_update_config":
                {
                    var patch = GetDict(args, "patch") ?? new Dictionary<string, object>();
                    bool dryRun = GetBool(args, "dryRun", false);
                    var res = SplashConfig.UpdateWithPatch(patch, dryRun);
                    var errArr = new List<object>();
                    foreach (var e in res.Errors) errArr.Add(e.ToDict());
                    var data = new Dictionary<string, object>
                    {
                        { "ok", res.Ok },
                        { "config", res.Config },
                        { "warnings", res.Warnings.ToArray() },
                        { "errors", errArr.ToArray() }
                    };
                    string msg = res.Ok
                        ? (dryRun ? "配置校验通过（dryRun，未写入）。" : "配置已保存，下次冷启动生效。")
                        : ("配置校验失败（未写入）：" + (res.Errors.Count > 0 ? res.Errors[0].Path + " " + res.Errors[0].Message : ""));
                    return ToolResult(msg, data, !res.Ok);
                }
                case "splash_reset_config":
                {
                    string sec = GetStr(args, "section", "");
                    var res = SplashConfig.ResetSection(sec);
                    var errArr = new List<object>();
                    foreach (var e in res.Errors) errArr.Add(e.ToDict());
                    var data = new Dictionary<string, object>
                    {
                        { "ok", res.Ok },
                        { "section", sec },
                        { "config", res.Config },
                        { "errors", errArr.ToArray() }
                    };
                    return ToolResult(res.Ok ? ("已将配置节 '" + sec + "' 恢复为默认值。") : "重置配置失败。", data, !res.Ok);
                }
                case "splash_list_animations":
                {
                    bool includeThumbs = GetBool(args, "includeThumbnails", false);
                    var data = BuildAnimationList(includeThumbs);
                    var list = (object[])data["animations"];
                    return ToolResult(string.Format("共发现 {0} 个动画包。", list.Length), data);
                }
                case "splash_set_animation":
                {
                    var animPatch = new Dictionary<string, object>();
                    if (args.ContainsKey("selection")) animPatch["selection"] = args["selection"];
                    if (args.ContainsKey("active")) animPatch["active"] = args["active"];
                    if (args.ContainsKey("pool")) animPatch["pool"] = args["pool"];
                    var res = SplashConfig.UpdateWithPatch(new Dictionary<string, object> { { "animation", animPatch } }, false);
                    var errArr = new List<object>();
                    foreach (var e in res.Errors) errArr.Add(e.ToDict());
                    var data = new Dictionary<string, object>
                    {
                        { "ok", res.Ok },
                        { "config", res.Config },
                        { "errors", errArr.ToArray() }
                    };
                    return ToolResult(res.Ok ? "已更新动画选择设置。" : "更新动画设置失败。", data, !res.Ok);
                }
                case "splash_set_animation_overrides":
                {
                    return HandleSetAnimationOverrides(args);
                }
                case "splash_reset_quarantine":
                {
                    string id = GetStr(args, "id", "");
                    try
                    {
                        StateStore.Update(state => state.Quarantine.Remove(id));
                        return ToolResult("已清除隔离记录。", new Dictionary<string, object> { { "ok", true }, { "id", id } });
                    }
                    catch (Exception ex) { return ToolFailure(ex is TimeoutException ? "LOCK_TIMEOUT" : "IO_ERROR", ex.Message); }
                }
                case "splash_preview":
                {
                    return HandlePreview(args);
                }
                case "splash_repair_shortcuts":
                {
                    return HandleRepairShortcuts();
                }
                case "splash_open_folder":
                {
                    return HandleOpenFolder(args);
                }
                case "splash_export_diagnostics":
                {
                    return HandleExportDiagnostics(GetBool(args, "redact", true));
                }
                case "splash_uninstall":
                {
                    return HandleUninstall(args);
                }
                default:
                    return ToolResult("未知工具：" + name, new Dictionary<string, object>(), true);
            }
        }

        private static Dictionary<string, object> BuildOverview()
        {
            var cfg = SplashConfig.LoadOrBootstrap();
            var state = StateStore.Load();
            var catalog = AnimationCatalog.ScanAll();
            var activeAnim = catalog.Find(a => a.Valid && a.Id == cfg.Animation.Active) ?? catalog.Find(a => a.Valid);
            var runs = StateStore.ReadRunRecords(1);
            var lastRun = runs.Count > 0 ? runs[runs.Count - 1].ToDict() : null;

            string pluginVer = ReadPluginVersion();
            var status = GetShortcutStatus(false);

            return new Dictionary<string, object>
            {
                { "enabled", cfg.Enabled },
                { "coldStartOnly", cfg.ColdStartOnly },
                { "system", BuildSystemInfo() },
                { "versions", new Dictionary<string, object>
                    {
                        { "runtime", Paths.AppVersion },
                        { "plugin", pluginVer },
                        { "configSchema", cfg.ConfigVersion }
                    }
                },
                { "animation", new Dictionary<string, object>
                    {
                        { "selection", cfg.Animation.Selection },
                        { "active", cfg.Animation.Active },
                        { "activeName", activeAnim != null ? activeAnim.Name : cfg.Animation.Active },
                        { "activeThumbnail", activeAnim != null ? AnimationCatalog.ReadThumbnailDataUri(activeAnim) : "" }
                    }
                },
                { "playback", new Dictionary<string, object>
                    {
                        { "playMode", cfg.Playback.PlayMode },
                        { "playbackRate", cfg.Playback.PlaybackRate },
                        { "respectReducedMotion", cfg.Playback.RespectReducedMotion }
                    }
                },
                { "theme", new Dictionary<string, object>
                    {
                        { "exitTheme", cfg.Theme.ExitTheme },
                        { "lastResolvedTheme", state.LastResolvedTheme }
                    }
                },
                { "window", new Dictionary<string, object>
                    {
                        { "mode", cfg.Window.Mode }
                    }
                },
                { "lastRun", lastRun },
                { "shortcuts", status },
                { "paths", new Dictionary<string, object>
                    {
                        { "runtimeDir", Paths.RuntimeDir },
                        { "dataDir", Paths.DataDir },
                        { "animationsDir", Paths.UserAnimationsDir },
                        { "guidePath", Path.Combine(Paths.RuntimeDir, "docs", "ANIMATION-GUIDE.md") },
                        { "uninstallCommand", "powershell -NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(Paths.ToolsDir, "uninstall.ps1") + "\" -RemoveAll" }
                    }
                }
            };
        }

        private static Dictionary<string, object> BuildAnimationList(bool includeThumbnails)
        {
            var cfg = SplashConfig.LoadOrBootstrap();
            var state = StateStore.Load();
            var catalog = AnimationCatalog.ScanAll();
            var lintCache = AnimationCatalog.LoadLintCache();
            var knownIds = new HashSet<string>(StringComparer.Ordinal);

            var items = new List<object>();
            foreach (var a in catalog)
            {
                knownIds.Add(a.Id);
                object lintObj = null;
                lintCache.TryGetValue(a.Id, out lintObj);
                AnimationOverride ov = null;
                if (cfg.Animation.Overrides != null) cfg.Animation.Overrides.TryGetValue(a.Id, out ov);

                var entry = new Dictionary<string, object>
                {
                    { "id", a.Id },
                    { "name", a.Name },
                    { "description", a.Description },
                    { "version", a.Version },
                    { "author", a.Author },
                    { "source", a.Source },
                    { "modes", a.Modes.ToArray() },
                    { "themes", a.Themes.ToArray() },
                    { "tags", a.Tags.ToArray() },
                    { "valid", a.Valid },
                    { "invalidReason", a.InvalidReason },
                    { "warnings", a.Warnings.ToArray() },
                    { "lint", lintObj },
                    { "timingsSchema", a.TimingsSchema },
                    { "paramsSchema", a.ParamsSchema },
                    { "overrides", new Dictionary<string, object>
                        {
                            { "timings", ov != null ? ov.Timings : new Dictionary<string, object>() },
                            { "params", ov != null ? ov.Params : new Dictionary<string, object>() }
                        }
                    },
                    { "playCount", state.GetAnimationPlayCount(a.Id) }
                };
                QuarantineEntry previous;
                if (a.Valid && state.Quarantine.TryGetValue(a.Id, out previous) && previous.Quarantined &&
                    state.MatchingFailure(a, a.Fingerprint()) != null) entry["quarantine"] = previous.ToDict();
                if (includeThumbnails)
                {
                    entry["thumbnail"] = AnimationCatalog.ReadThumbnailDataUri(a);
                }
                items.Add(entry);
            }

            var orphans = new List<string>();
            if (cfg.Animation.Overrides != null)
            {
                foreach (var k in cfg.Animation.Overrides.Keys)
                {
                    if (!knownIds.Contains(k)) orphans.Add(k);
                }
            }

            return new Dictionary<string, object>
            {
                { "animations", items.ToArray() },
                { "selection", cfg.Animation.Selection },
                { "active", cfg.Animation.Active },
                { "pool", cfg.Animation.Pool.ToArray() },
                { "orphanOverrides", orphans.ToArray() }
            };
        }

        private static Dictionary<string, object> HandleSetAnimationOverrides(Dictionary<string, object> args)
        {
            string id = GetStr(args, "id", "").Trim();
            if (string.IsNullOrEmpty(id))
            {
                return ToolResult("缺少动画 id 参数。", new Dictionary<string, object> { { "ok", false } }, true);
            }

            bool reset = GetBool(args, "reset", false);
            if (reset)
            {
                var patch = new Dictionary<string, object>
                {
                    { "animation", new Dictionary<string, object>
                        {
                            { "overrides", new Dictionary<string, object> { { id, null } } }
                        }
                    }
                };
                var res = SplashConfig.UpdateWithPatch(patch, false);
                return ToolResult("已清除动画 '" + id + "' 的参数覆盖。", new Dictionary<string, object> { { "ok", res.Ok }, { "config", res.Config }, { "errors", res.Errors.ConvertAll(e => e.ToDict()) } }, !res.Ok);
            }

            var catalog = AnimationCatalog.ScanAll();
            var anim = catalog.Find(a => a.Valid && a.Id == id);
            if (anim == null)
            {
                return ToolFailure("INVALID_ANIMATION", "未找到有效动画。", "id");
            }

            var timingsIn = GetDict(args, "timings");
            var paramsIn = GetDict(args, "params");
            var errors = new List<ValidationError>();
            var entry = new Dictionary<string, object>();

            if (timingsIn != null && anim.TimingsSchema != null)
            {
                var tErrs = SchemaValidator.Validate(anim.TimingsSchema, timingsIn, "timings");
                errors.AddRange(tErrs);
                var defs = SchemaValidator.ExtractDefaults(anim.TimingsSchema);
                var diff = DiffFromDefaults(defs, timingsIn);
                entry["timings"] = diff;
            }
            if (paramsIn != null && anim.ParamsSchema != null)
            {
                var pErrs = SchemaValidator.Validate(anim.ParamsSchema, paramsIn, "params");
                errors.AddRange(pErrs);
                var defs = SchemaValidator.ExtractDefaults(anim.ParamsSchema);
                var diff = DiffFromDefaults(defs, paramsIn);
                entry["params"] = diff;
            }

            if (errors.Count > 0)
            {
                var errArr = new List<object>();
                foreach (var e in errors) errArr.Add(e.ToDict());
                return ToolResult("动画参数校验失败：" + errors[0].Message, new Dictionary<string, object> { { "ok", false }, { "errors", errArr.ToArray() } }, true);
            }

            var updatePatch = new Dictionary<string, object>
            {
                { "animation", new Dictionary<string, object>
                    {
                        { "overrides", new Dictionary<string, object>
                            {
                                { id, entry.Count > 0 ? (object)entry : null }
                            }
                        }
                    }
                }
            };
            var upd = SplashConfig.UpdateWithPatch(updatePatch, false);
            return ToolResult(upd.Ok ? ("已保存动画 '" + id + "' 的参数设置。") : "保存失败。", new Dictionary<string, object> { { "ok", upd.Ok }, { "config", upd.Config }, { "errors", upd.Errors.ConvertAll(e => e.ToDict()) } }, !upd.Ok);
        }

        private static Dictionary<string, object> DiffFromDefaults(Dictionary<string, object> defaults, Dictionary<string, object> values)
        {
            var diff = new Dictionary<string, object>();
            foreach (var kv in values)
            {
                object defVal;
                bool keep = !defaults.TryGetValue(kv.Key, out defVal) || !SchemaValidator.ValuesEqual(defVal, kv.Value);
                diff[kv.Key] = keep ? kv.Value : null;
            }
            return diff;
        }

        private static Dictionary<string, object> HandlePreview(Dictionary<string, object> args)
        {
            try { return StateStore.WithWriteLock("Local\\AntigravitySplashPreviewRequest", () => StartPreview(args)); }
            catch (TimeoutException) { return ToolFailure("PREVIEW_BUSY", "当前有动画正在播放。"); }
            catch (Exception ex) { return ToolFailure("PREVIEW_START_FAILED", ex.Message); }
        }

        private static Dictionary<string, object> StartPreview(Dictionary<string, object> args)
        {
            if (!File.Exists(Paths.LauncherExePath))
            {
                return ToolFailure("PREVIEW_START_FAILED", "未找到启动器程序：" + Paths.LauncherExePath);
            }

            // Check if another splash/preview is already running
            bool createdNew;
            using (var m = new Mutex(false, "Local\\AntigravitySplashLauncherMutex", out createdNew))
            {
                if (!createdNew)
                {
                    return ToolFailure("PREVIEW_BUSY", "当前有动画正在播放。");
                }
            }

            string reservation = Path.Combine(Paths.DataDir, ".preview.pid");
            if (File.Exists(reservation))
            {
                int pid;
                if (int.TryParse(File.ReadAllText(reservation), out pid))
                {
                    try
                    {
                        using (var running = Process.GetProcessById(pid))
                            if (!running.HasExited && running.ProcessName == "AntigravitySplash")
                                return ToolFailure("PREVIEW_BUSY", "当前有动画正在播放。");
                    }
                    catch (ArgumentException) { }
                }
            }
            var cliArgs = new List<string> { "--preview" };
            string anim = GetStr(args, "animation", "");
            if (!string.IsNullOrWhiteSpace(anim)) { cliArgs.Add("--animation"); cliArgs.Add(anim.Trim()); }
            string mode = GetStr(args, "mode", "");
            if (!string.IsNullOrWhiteSpace(mode)) { cliArgs.Add("--mode"); cliArgs.Add(mode.Trim()); }
            string theme = GetStr(args, "theme", "");
            if (!string.IsNullOrWhiteSpace(theme)) { cliArgs.Add("--theme"); cliArgs.Add(theme.Trim()); }
            string win = GetStr(args, "window", "");
            if (!string.IsNullOrWhiteSpace(win)) { cliArgs.Add("--window"); cliArgs.Add(win.Trim()); }
            if (args.ContainsKey("simulateReadyMs"))
            {
                int sim = GetInt(args, "simulateReadyMs", 0);
                if (sim >= 0) { cliArgs.Add("--simulate-ready-ms"); cliArgs.Add(sim.ToString(CultureInfo.InvariantCulture)); }
            }
            if (args.ContainsKey("rate"))
            {
                double rate;
                if (SchemaValidator.TryGetNumber(args["rate"], out rate) && rate > 0.05 && rate <= 10.0)
                {
                    cliArgs.Add("--rate");
                    cliArgs.Add(rate.ToString("R", CultureInfo.InvariantCulture));
                }
            }
            if (GetBool(args, "debug", false)) cliArgs.Add("--debug");

            var psi = new ProcessStartInfo
            {
                FileName = Paths.LauncherExePath,
                Arguments = string.Join(" ", cliArgs.ToArray()),
                WorkingDirectory = Paths.RuntimeDir,
                UseShellExecute = false
            };
            using (var child = Process.Start(psi))
            {
                if (child == null) return ToolFailure("PREVIEW_START_FAILED", "未能启动预览。");
                try { StateStore.WriteAtomic(reservation, child.Id.ToString(CultureInfo.InvariantCulture)); }
                catch (Exception ex) { Log.Warn("Could not persist preview reservation: " + ex.Message); }
            }
            return ToolResult("已启动开机动画预览。", new Dictionary<string, object> { { "ok", true }, { "args", cliArgs.ToArray() } });
        }

        private static Dictionary<string, object> HandleRepairShortcuts()
        {
            string scriptPath = Path.Combine(Paths.ToolsDir, "install.ps1");
            if (!File.Exists(scriptPath))
            {
                return ToolResult("未找到维护脚本：" + scriptPath, new Dictionary<string, object> { { "ok", false } }, true);
            }

            string output;
            int code;
            try { code = RunPowerShell(scriptPath, "-Repair", 15000, out output); }
            catch (Exception ex) { return ToolFailure("PROCESS_FAILED", ex.Message); }
            _cachedStatus = null;
            if (code == -1) return ToolFailure("PROCESS_TIMEOUT", output);
            if (code != 0) return ToolFailure("PROCESS_FAILED", "修复进程退出码为 " + code + "。");
            return ToolResult("快捷方式修复完成。", new Dictionary<string, object> { { "ok", true }, { "exitCode", code }, { "output", output } });
        }

        private static Dictionary<string, object> HandleOpenFolder(Dictionary<string, object> args)
        {
            string target = GetStr(args, "target", "data").ToLowerInvariant();
            string path;
            switch (target)
            {
                case "logs": path = Paths.LogsDir; break;
                case "animations": path = Paths.UserAnimationsDir; break;
                case "runtime": path = Paths.RuntimeDir; break;
                default: path = Paths.DataDir; target = "data"; break;
            }
            Directory.CreateDirectory(path);
            Process.Start(new ProcessStartInfo { FileName = "explorer.exe", Arguments = "\"" + path + "\"", UseShellExecute = true });
            return ToolResult("已打开目录：" + path, new Dictionary<string, object> { { "ok", true }, { "target", target }, { "path", path } });
        }

        private static Dictionary<string, object> HandleExportDiagnostics(bool redact)
        {
            var id = Guid.NewGuid().ToString("N");
            string zipPath = Path.Combine(Paths.DiagnosticsDir, "diag-" + id + ".zip");
            string temporary = Path.Combine(Paths.DiagnosticsDir, ".diag-" + id + ".zip");
            string staging = Path.Combine(Paths.DiagnosticsDir, ".staging-" + id);
            try
            {
                Directory.CreateDirectory(staging);
                var files = new List<string> { "diagnostics.json" };
                foreach (string source in new[] { Paths.UserConfigPath, Paths.StatePath, Paths.InstallInfoPath,
                         Paths.LastRunLogPath, Paths.McpLogPath, Paths.RunsJsonlPath, Paths.LintCachePath })
                {
                    if (!File.Exists(source)) continue;
                    string name = Path.GetFileName(source);
                    string text = File.ReadAllText(source, Encoding.UTF8);
                    if (redact) text = RedactDiagnostics(text);
                    File.WriteAllText(Path.Combine(staging, name), text, new UTF8Encoding(false));
                    files.Add(name);
                }
                var envInfo = new Dictionary<string, object>
                {
                    { "platform", "windows" }, { "version", Paths.AppVersion },
                    { "osVersion", Environment.OSVersion.ToString() }, { "files", files }, { "redacted", redact }
                };
                File.WriteAllText(Path.Combine(staging, "diagnostics.json"),
                    JsonFormatter.Format(Json.Serialize(envInfo)), new UTF8Encoding(false));
                ZipFile.CreateFromDirectory(staging, temporary);
                File.Move(temporary, zipPath);
                return ToolResult("已导出诊断包。", new Dictionary<string, object>
                {
                    { "ok", true }, { "path", zipPath }, { "files", files }, { "redacted", redact }
                });
            }
            catch (Exception ex) { return ToolFailure("IO_ERROR", ex.Message); }
            finally
            {
                try { Directory.Delete(staging, true); } catch (IOException) { } catch (UnauthorizedAccessException) { }
                try { File.Delete(temporary); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
        }

        private static string RedactDiagnostics(string text)
        {
            string profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (!string.IsNullOrEmpty(profile))
            {
                text = Regex.Replace(text, Regex.Escape(profile), "~", RegexOptions.IgnoreCase);
                text = Regex.Replace(text, Regex.Escape(profile.Replace("\\", "\\\\")), "~", RegexOptions.IgnoreCase);
            }
            text = Regex.Replace(text, @"(?i)([a-z]:[\\/]+Users[\\/]+)[^\\/\s""']+", "$1<redacted>");
            return Regex.Replace(text, @"(?m)( args=)[^\r\n]*", "$1<redacted>");
        }

        private static Dictionary<string, object> HandleUninstall(Dictionary<string, object> args)
        {
            if (!GetBool(args, "confirm", false)) return ToolFailure("CONFIRMATION_REQUIRED", "卸载需要二次确认。");
            bool keep = GetBool(args, "keepUserData", false);
            string script = Path.Combine(Paths.ToolsDir, "uninstall.ps1");
            if (!File.Exists(script)) return ToolFailure("PROCESS_FAILED", "找不到卸载脚本。");
            string temporary = Path.Combine(Path.GetTempPath(), "ag-splash-uninstall-" + Guid.NewGuid().ToString("N") + ".ps1");
            try
            {
                File.Copy(script, temporary, false);
                int currentPid;
                using (var current = Process.GetCurrentProcess()) currentPid = current.Id;
                string literalPath = "'" + temporary.Replace("'", "''") + "'";
                string cleanup = "$scriptPath=" + literalPath + "; try { " +
                    "Wait-Process -Id " + currentPid.ToString(CultureInfo.InvariantCulture) + " -Timeout 10 -ErrorAction SilentlyContinue; " +
                    "if (Get-Process -Id " + currentPid.ToString(CultureInfo.InvariantCulture) + " -ErrorAction SilentlyContinue) { exit 1 }; " +
                    "& $scriptPath " + (keep ? "-RemoveAll -KeepUserConfig" : "-RemoveAll") +
                    " } finally { Remove-Item -LiteralPath $scriptPath -Force -ErrorAction SilentlyContinue }";
                string encoded = Convert.ToBase64String(Encoding.Unicode.GetBytes(cleanup));
                using (var process = Process.Start(new ProcessStartInfo
                {
                    FileName = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe"),
                    Arguments = "-NoProfile -ExecutionPolicy Bypass -EncodedCommand " + encoded,
                    UseShellExecute = false,
                    CreateNoWindow = true
                }))
                {
                    if (process == null) throw new IOException("Could not start uninstaller.");
                }
                _uninstallQueued = true;
                return ToolResult("已安排卸载，插件后台退出后开始清理。",
                    new Dictionary<string, object> { { "ok", true }, { "keepUserData", keep }, { "pending", true } });
            }
            catch (Exception ex) { return ToolFailure("PROCESS_FAILED", ex.Message); }
            finally
            {
                if (!_uninstallQueued)
                {
                    try { File.Delete(temporary); } catch (IOException) { } catch (UnauthorizedAccessException) { }
                }
            }
        }


        private static Dictionary<string, object> GetShortcutStatus(bool forceRefresh)
        {
            if (!forceRefresh && _cachedStatus != null && (DateTime.UtcNow - _cachedStatusTime).TotalSeconds < 30)
            {
                return _cachedStatus;
            }
            string scriptPath = Path.Combine(Paths.ToolsDir, "install.ps1");
            if (!File.Exists(scriptPath))
            {
                return new Dictionary<string, object> { { "available", false }, { "reason", "install.ps1 not found in runtime tools" } };
            }
            try
            {
                string output;
                int code = RunPowerShell(scriptPath, "-Status -Json", 15000, out output);
                if (code == 0 && !string.IsNullOrWhiteSpace(output))
                {
                    int jsonStart = output.IndexOf('{');
                    if (jsonStart >= 0)
                    {
                        var parsed = Json.Deserialize<Dictionary<string, object>>(output.Substring(jsonStart));
                        if (parsed != null)
                        {
                            _cachedStatus = parsed;
                            _cachedStatusTime = DateTime.UtcNow;
                            return parsed;
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                Log.Warn("GetShortcutStatus failed: " + ex.Message);
            }
            return new Dictionary<string, object> { { "available", false }, { "reason", "status probe failed" } };
        }

        private static int RunPowerShell(string scriptPath, string extraArgs, int timeoutMs, out string output)
        {
            output = "";
            var psi = new ProcessStartInfo
            {
                FileName = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe"),
                Arguments = "-NoProfile -ExecutionPolicy Bypass -File \"" + scriptPath + "\" " + extraArgs,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8
            };
            using (var proc = Process.Start(psi))
            {
                var stdout = proc.StandardOutput.ReadToEndAsync();
                var stderr = proc.StandardError.ReadToEndAsync();
                var clock = Stopwatch.StartNew();
                if (!proc.WaitForExit(timeoutMs) ||
                    !Task.WaitAll(new Task[] { stdout, stderr }, Math.Max(0, timeoutMs - (int)clock.ElapsedMilliseconds)))
                {
                    try { proc.Kill(); } catch { }
                    output = "Timed out after " + timeoutMs + "ms";
                    return -1;
                }
                output = (stdout.Result + "\n" + stderr.Result).Trim();
                return proc.ExitCode;
            }
        }

        private static string ReadPluginVersion()
        {
            try
            {
                string pj = Path.Combine(Paths.PluginDir, "plugin.json");
                if (File.Exists(pj))
                {
                    var d = Json.Deserialize<Dictionary<string, object>>(File.ReadAllText(pj, Encoding.UTF8));
                    string v = GetStr(d, "version", "");
                    if (!string.IsNullOrEmpty(v)) return v;
                }
            }
            catch { }
            return Paths.AppVersion;
        }

        private static string DetectWebView2Version()
        {
            string[] paths = {
                @"SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}",
                @"SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}"
            };
            foreach (var hive in new[] { Registry.LocalMachine, Registry.CurrentUser })
            {
                foreach (var p in paths)
                {
                    try
                    {
                        using (var k = hive.OpenSubKey(p))
                        {
                            string pv = k != null ? k.GetValue("pv") as string : null;
                            if (!string.IsNullOrEmpty(pv)) return pv;
                        }
                    }
                    catch { }
                }
            }
            return "unknown";
        }

        private static void CopyIfExists(string src, string dst)
        {
            try { if (File.Exists(src)) File.Copy(src, dst, true); } catch { }
        }

        private static Dictionary<string, object> GetDict(Dictionary<string, object> d, string key)
        {
            object o;
            if (d != null && d.TryGetValue(key, out o)) return o as Dictionary<string, object>;
            return null;
        }

        private static string GetStr(Dictionary<string, object> d, string key, string def)
        {
            object o;
            if (d != null && d.TryGetValue(key, out o) && o != null) return o.ToString();
            return def;
        }

        private static bool GetBool(Dictionary<string, object> d, string key, bool def)
        {
            object o;
            if (d != null && d.TryGetValue(key, out o) && o is bool) return (bool)o;
            return def;
        }

        private static int GetInt(Dictionary<string, object> d, string key, int def)
        {
            object o;
            if (d != null && d.TryGetValue(key, out o) && o != null)
            {
                long iv;
                if (SchemaValidator.TryGetInteger(o, out iv)) return (int)iv;
            }
            return def;
        }
    }
}
