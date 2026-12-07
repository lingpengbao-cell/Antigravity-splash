import Foundation

let managerUiUri = "ui://antigravity-splash/manager.html"
let managerUiMime = "text/html;profile=mcp-app"
let supportedProtocols = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

func writeResp(id: Any?, result: Any? = nil, errorCode: Int? = nil, errorMsg: String? = nil) {
    var resp: [String: Any] = ["jsonrpc": "2.0", "id": id ?? NSNull()]
    if let code = errorCode, let msg = errorMsg {
        resp["error"] = ["code": code, "message": msg]
    } else {
        resp["result"] = result ?? [:]
    }
    if let data = try? JSONSerialization.data(withJSONObject: resp),
       let line = String(data: data, encoding: .utf8) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }
}

func toolResult(_ text: String, _ structured: [String: Any], isError: Bool = false) -> [String: Any] {
    var r: [String: Any] = [
        "content": [["type": "text", "text": text]],
        "structuredContent": structured
    ]
    if isError { r["isError"] = true }
    return r
}

func detectSystemReducedMotion() -> Bool {
    if let ud = UserDefaults(suiteName: "com.apple.universalaccess") {
        return ud.bool(forKey: "reduceMotion")
    }
    return false
}

func buildSystemInfo() -> [String: Any] {
    return [
        "platform": "macos",
        "reducedMotion": detectSystemReducedMotion()
    ]
}

func buildOverview() -> [String: Any] {
    let cfg = SplashConfig.loadOrBootstrap()
    let st = StateStore.load()
    let catalog = AnimationCatalog.scanAll()
    let active = catalog.first(where: { $0.valid && $0.id == cfg.animActive }) ?? catalog.first(where: { $0.valid })
    let runs = StateStore.readRunRecords(limit: 1)
    let appExists = FileManager.default.fileExists(atPath: SplashPaths.launcherExeURL.path)
    let agentInstalled = FileManager.default.fileExists(atPath: SplashPaths.launchAgentPlistURL.path)

    return [
        "enabled": cfg.enabled,
        "coldStartOnly": cfg.coldStartOnly,
        "system": buildSystemInfo(),
        "versions": ["runtime": SplashPaths.appVersion, "plugin": SplashPaths.appVersion, "configSchema": cfg.configVersion],
        "animation": [
            "selection": cfg.animSelection,
            "active": cfg.animActive,
            "activeName": active?.name ?? cfg.animActive,
            "activeThumbnail": active.map { AnimationCatalog.readThumbnailDataUri($0) } ?? ""
        ],
        "playback": [
            "playMode": cfg.playMode,
            "playbackRate": cfg.playbackRate,
            "respectReducedMotion": cfg.respectReducedMotion
        ],
        "theme": ["exitTheme": cfg.exitTheme, "lastResolvedTheme": st.lastResolvedTheme],
        "window": ["mode": cfg.windowMode],
        "lastRun": runs.last?.toDict() ?? NSNull(),
        "shortcuts": ["available": false, "macAppInstalled": appExists, "macAgentInstalled": agentInstalled, "shortcuts": []],
        "paths": [
            "runtimeDir": SplashPaths.resourceDir.path,
            "dataDir": SplashPaths.dataDir.path,
            "animationsDir": SplashPaths.userAnimationsDir.path,
            "guidePath": SplashPaths.guideURL.path,
            "uninstallCommand": "\"\(SplashPaths.resourceDir.path)/uninstall-macos.sh\" --all"
        ]
    ]
}

private let toolContract: [String: Any] = {
    let bundled = SplashPaths.resourceDir.appendingPathComponent("mcp-contract.json")
    let source = SplashPaths.resourceDir.appendingPathComponent("tools/mcp-contract.json")
    let path = FileManager.default.fileExists(atPath: bundled.path) ? bundled : source
    do {
        let data = try Data(contentsOf: path)
        guard let contract = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              contract["version"] as? Int == 1 else { throw CocoaError(.fileReadCorruptFile) }
        return contract
    } catch {
        SplashLogger.shared.error("Could not load MCP contract: \(error.localizedDescription)")
        return [:]
    }
}()
private let tools = toolContract["tools"] as? [[String: Any]] ?? []

func toolFailure(_ code: String, _ message: String, path: String = "") -> [String: Any] {
    toolResult(message, ["ok": false, "errors": [["code": code, "path": path, "message": message]]], isError: true)
}

private enum ChildFailure: Error {
    case timeout
    case exit(Int32)
}

@discardableResult
private func runChild(_ path: String, _ args: [String], allowFailure: Bool = false) throws -> Int32 {
    let task = Process()
    let exited = DispatchSemaphore(value: 0)
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = args
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    task.terminationHandler = { _ in exited.signal() }
    try task.run()
    if exited.wait(timeout: .now() + 15) == .timedOut {
        if task.isRunning { kill(task.processIdentifier, SIGKILL) }
        _ = exited.wait(timeout: .now() + 0.2)
        throw ChildFailure.timeout
    }
    let code = task.terminationStatus
    if code != 0 && !allowFailure { throw ChildFailure.exit(code) }
    return code
}

private func childFailure(_ error: Error) -> [String: Any] {
    switch error {
    case ChildFailure.timeout: return toolFailure("PROCESS_TIMEOUT", "子进程运行超过 15 秒，已终止。")
    case ChildFailure.exit(let code): return toolFailure("PROCESS_FAILED", "子进程退出码为 \(code)。")
    default: return toolFailure("IO_ERROR", error.localizedDescription)
    }
}

private enum NSRunningApplicationPath {
    static func isLauncher(_ pid: pid_t) -> Bool {
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
        return URL(fileURLWithPath: String(cString: path)).lastPathComponent == "AntigravitySplash"
    }
}

private var previewChild: Process?
private func preview(_ args: [String: Any]) -> [String: Any] {
    do {
        return try withFileLock(SplashPaths.dataDir.appendingPathComponent(".preview-request.lock")) {
            if previewChild?.isRunning == true {
                return toolFailure("PREVIEW_BUSY", "当前有动画正在播放。")
            }
            let reservation = SplashPaths.dataDir.appendingPathComponent(".preview.pid")
            if let contents = try? String(contentsOf: reservation), let pid = Int32(contents), pid > 1,
               NSRunningApplicationPath.isLauncher(pid) {
                return toolFailure("PREVIEW_BUSY", "当前有动画正在播放。")
            }
            let fd = open(SplashPaths.splashLockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { return toolFailure("IO_ERROR", "无法打开预览锁。") }
            defer { close(fd) }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { return toolFailure("PREVIEW_BUSY", "当前有动画正在播放。") }
            flock(fd, LOCK_UN)

            var cli = ["--preview"]
            for key in ["animation", "mode", "theme", "window"] {
                if let value = args[key] as? String, !value.isEmpty { cli += ["--" + key, value] }
            }
            if let value = args["simulateReadyMs"] as? Int { cli += ["--simulate-ready-ms", String(value)] }
            if let value = args["rate"] as? Double { cli += ["--rate", String(value)] }
            if args["debug"] as? Bool == true { cli.append("--debug") }
            let task = Process()
            task.executableURL = SplashPaths.launcherExeURL
            task.arguments = cli
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            do { try task.run() }
            catch { return toolFailure("PREVIEW_START_FAILED", error.localizedDescription) }
            previewChild = task
            do { try writeFileAtomically(content: String(task.processIdentifier), to: reservation) }
            catch { SplashLogger.shared.warn("Could not persist preview reservation: \(error.localizedDescription)") }
            return toolResult("已启动开机动画预览。", ["ok": true, "args": cli])
        }
    } catch {
        return toolFailure((error as? FileLockError)?.rawValue ?? "IO_ERROR", error.localizedDescription)
    }
}

private func exportDiagnostics(redact: Bool) -> [String: Any] {
    let fm = FileManager.default
    let id = UUID().uuidString
    let stage = SplashPaths.diagnosticsDir.appendingPathComponent(".staging-" + id, isDirectory: true)
    // zip can create an intermediate file beside its output. Keep both in the per-export directory.
    let temporary = stage.appendingPathComponent("archive.zip")
    let output = SplashPaths.diagnosticsDir.appendingPathComponent("diag-" + id + ".zip")
    defer { try? fm.removeItem(at: stage) }
    do {
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        let candidates = [SplashPaths.userConfigURL, SplashPaths.stateURL, SplashPaths.installInfoURL,
                          SplashPaths.lastRunLogURL, SplashPaths.mcpLogURL, SplashPaths.agentLogURL,
                          SplashPaths.runsJsonlURL, SplashPaths.lintCacheURL]
        var files = ["diagnostics.json"]
        for file in candidates where fm.fileExists(atPath: file.path) {
            var text = try String(contentsOf: file, encoding: .utf8)
            if redact { text = redactDiagnosticText(text) }
            try text.write(to: stage.appendingPathComponent(file.lastPathComponent), atomically: false, encoding: .utf8)
            files.append(file.lastPathComponent)
        }
        let info: [String: Any] = ["platform": "macos", "version": SplashPaths.appVersion,
                                   "osVersion": ProcessInfo.processInfo.operatingSystemVersionString,
                                   "files": files, "redacted": redact]
        try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted]).write(to: stage.appendingPathComponent("diagnostics.json"))
        try runChild("/usr/bin/zip", ["-j", temporary.path] + files.map { stage.appendingPathComponent($0).path })
        try fm.moveItem(at: temporary, to: output)
        return toolResult("已导出诊断包。", ["ok": true, "path": output.path, "files": files, "redacted": redact])
    } catch { return childFailure(error) }
}

private func redactDiagnosticText(_ text: String) -> String {
    text.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        .replacingOccurrences(of: "/Users/[^/\\s\"']+", with: "/Users/<redacted>", options: .regularExpression)
        .replacingOccurrences(of: "(?m)( args=)[^\\r\\n]*", with: "$1<redacted>", options: .regularExpression)
}

func handleToolCall(_ params: [String: Any]) -> [String: Any] {
    let name = (params["name"] as? String) ?? ""
    guard let tool = tools.first(where: { $0["name"] as? String == name }),
          let schema = tool["inputSchema"] as? [String: Any] else {
        return toolFailure("UNKNOWN_TOOL", "未知工具。")
    }
    let args: [String: Any]
    if let input = params["arguments"] {
        guard let object = input as? [String: Any] else { return toolFailure("INVALID_ARGUMENTS", "arguments 必须是对象。") }
        args = object
    } else { args = [:] }
    for key in schema["required"] as? [String] ?? [] where args[key] == nil {
        if name == "splash_reset_config" { return toolFailure("INVALID_SECTION", "请明确指定配置节或 all。", path: key) }
        if name == "splash_uninstall" { return toolFailure("CONFIRMATION_REQUIRED", "卸载需要二次确认。", path: key) }
        return toolFailure("INVALID_ARGUMENTS", "缺少必填参数。", path: key)
    }
    let errors = SchemaValidator.validate(schema: schema, value: args)
    if let error = errors.first { return toolFailure("INVALID_ARGUMENTS", error.message, path: error.path) }
    switch name {
    case "open_splash_manager":
        let tab = (args["tab"] as? String) ?? "overview"
        return toolResult("已打开开机动画管理面板。", ["tab": tab, "overview": buildOverview()])
    case "splash_get_overview":
        return toolResult("已获取开机动画概览。", buildOverview())
    case "splash_get_stats":
        let limit = args["limit"] as? Int ?? 200
        let filter = args["animationId"] as? String ?? ""
        return toolResult("已读取冷启动统计。", StatsAnalyzer.analyze(StateStore.readRunRecords(limit: limit), filter: filter))
    case "splash_get_config":
        var data: [String: Any] = [
            "effective": SplashConfig.loadOrBootstrap().toDict(),
            "defaults": SplashConfig.defaults(),
            "user": ((try? Data(contentsOf: SplashPaths.userConfigURL)).flatMap {
                try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
            }) ?? [:],
            "system": buildSystemInfo()
        ]
        if (args["includeSchema"] as? Bool) == true, let s = SplashConfig.loadSchema() { data["schema"] = s }
        return toolResult("已读取配置。", data)
    case "splash_update_config":
        let patch = (args["patch"] as? [String: Any]) ?? [:]
        let dry = (args["dryRun"] as? Bool) ?? false
        let res = SplashConfig.updateWithPatch(patch, dryRun: dry)
        return toolResult(res.ok ? (dry ? "配置校验通过（dryRun，未写入）。" : "配置已保存。") : "配置校验失败。", ["ok": res.ok, "config": res.config, "errors": res.errors, "warnings": []], isError: !res.ok)
    case "splash_reset_config":
        let section = args["section"] as? String ?? ""
        let res = SplashConfig.resetSection(section)
        return toolResult(res.ok ? "已恢复默认配置。" : "重置配置失败。",
                          ["ok": res.ok, "section": section, "config": res.config, "errors": res.errors], isError: !res.ok)
    case "splash_list_animations":
        let cfg = SplashConfig.loadOrBootstrap()
        let st = StateStore.load()
        let thumbs = (args["includeThumbnails"] as? Bool) ?? false
        let anims = AnimationCatalog.scanAll().map { a -> [String: Any] in
            var d: [String: Any] = [
                "id": a.id, "name": a.name, "description": a.description, "version": a.version,
                "source": a.source, "modes": a.modes, "valid": a.valid, "invalidReason": a.invalidReason,
                "timingsSchema": a.timingsSchema ?? [:], "paramsSchema": a.paramsSchema ?? [:],
                "overrides": cfg.animOverrides[a.id] ?? ["timings": [:], "params": [:]],
                "playCount": st.animationPlayCount(a.id)
            ]
            if a.valid, st.quarantine[a.id]?.quarantined == true,
               let entry = st.matchingFailure(a, digest: a.fingerprint()) {
                d["quarantine"] = ["quarantined": true, "lastReason": entry.lastReason,
                                   "consecutiveFailures": entry.consecutiveFailures, "version": entry.version]
            }
            if thumbs { d["thumbnail"] = AnimationCatalog.readThumbnailDataUri(a) }
            return d
        }
        return toolResult("共 \(anims.count) 个动画包。", [
            "animations": anims, "selection": cfg.animSelection, "active": cfg.animActive,
            "pool": cfg.animPool, "orphanOverrides": cfg.animOverrides.keys.filter { id in !anims.contains { $0["id"] as? String == id } }.sorted()
        ])
    case "splash_set_animation":
        var ap: [String: Any] = [:]
        if let v = args["selection"] { ap["selection"] = v }
        if let v = args["active"] { ap["active"] = v }
        if let v = args["pool"] { ap["pool"] = v }
        let res = SplashConfig.updateWithPatch(["animation": ap], dryRun: false)
        return toolResult(res.ok ? "已更新动画设置。" : "更新失败。",
                          ["ok": res.ok, "config": res.config, "errors": res.errors], isError: !res.ok)
    case "splash_set_animation_overrides":
        let id = args["id"] as? String ?? ""
        if args["reset"] as? Bool == true {
            let result = SplashConfig.updateWithPatch(["animation": ["overrides": [id: NSNull()]]], dryRun: false)
            return toolResult(result.ok ? "已重置动画参数。" : "重置失败。",
                              ["ok": result.ok, "config": result.config, "errors": result.errors], isError: !result.ok)
        }
        guard let animation = AnimationCatalog.scanAll().first(where: { $0.valid && $0.id == id }) else {
            return toolFailure("INVALID_ANIMATION", "未找到有效动画。", path: "id")
        }
        var patch: [String: Any] = [:]
        var errors: [ValidationErrorItem] = []
        for (key, schema) in [("timings", animation.timingsSchema), ("params", animation.paramsSchema)] {
            guard let values = args[key] as? [String: Any], let schema = schema else { continue }
            errors += SchemaValidator.validate(schema: schema, value: values, path: key)
            let defaults = SchemaValidator.extractDefaults(schema: schema)
            patch[key] = values.reduce(into: [String: Any]()) { diff, item in
                let defaultValue = defaults[item.key] ?? NSNull()
                let equal = NSDictionary(dictionary: ["value": defaultValue]).isEqual(to: ["value": item.value])
                diff[item.key] = equal ? NSNull() : item.value
            }
        }
        if let first = errors.first {
            return toolResult(first.message, ["ok": false, "errors": errors.map { $0.toDict() }], isError: true)
        }
        let result = SplashConfig.updateWithPatch(["animation": ["overrides": [id: patch]]], dryRun: false)
        return toolResult(result.ok ? "已保存动画参数。" : "保存失败。",
                          ["ok": result.ok, "config": result.config, "errors": result.errors], isError: !result.ok)
    case "splash_preview":
        return preview(args)
    case "splash_reset_quarantine":
        let id = args["id"] as? String ?? ""
        do {
            try StateStore.update { $0.quarantine.removeValue(forKey: id) }
            return toolResult("已清除隔离记录。", ["ok": true, "id": id])
        } catch { return toolFailure((error as? FileLockError)?.rawValue ?? "IO_ERROR", error.localizedDescription) }
    case "splash_repair_shortcuts":
        let installed = FileManager.default.fileExists(atPath: SplashPaths.launcherExeURL.path)
        let plistPath = SplashPaths.launchAgentPlistURL.path
        let agentInstalled = FileManager.default.fileExists(atPath: plistPath)
        guard installed, agentInstalled else {
            return toolFailure("PROCESS_FAILED", "找不到启动器或 LaunchAgent。")
        }
        let domain = "gui/\(getuid())"
        do {
            try runChild("/bin/launchctl", ["bootout", "\(domain)/\(SplashPaths.launchAgentLabel)"], allowFailure: true)
            try runChild("/bin/launchctl", ["bootstrap", domain, plistPath])
            return toolResult("已重载启动监听代理。", ["ok": true, "agentReloaded": true])
        } catch { return childFailure(error) }
    case "splash_open_folder":
        let t = (args["target"] as? String) ?? "data"
        let url: URL = (t == "logs") ? SplashPaths.logsDir : (t == "animations" ? SplashPaths.userAnimationsDir : (t == "runtime" ? SplashPaths.resourceDir : SplashPaths.dataDir))
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = [url.path]
        do {
            try task.run()
            return toolResult("已打开目录：\(url.path)", ["ok": true, "path": url.path, "target": t])
        } catch { return childFailure(error) }
    case "splash_export_diagnostics":
        return exportDiagnostics(redact: args["redact"] as? Bool ?? true)
    case "splash_uninstall":
        guard args["confirm"] as? Bool == true else { return toolFailure("CONFIRMATION_REQUIRED", "卸载需要二次确认。") }
        let keep = args["keepUserData"] as? Bool ?? false
        let script = SplashPaths.resourceDir.appendingPathComponent("uninstall-macos.sh")
        do {
            _ = try withFileLock(SplashPaths.configLockURL) {
                try runChild("/bin/bash", [script.path, "--all"] + (keep ? ["--keep-config"] : []))
            }
            return toolResult("已完成卸载。", ["ok": true, "keepUserData": keep])
        } catch { return childFailure(error) }
    default:
        return toolResult("未知工具：\(name)", [:], isError: true)
    }
}

@main
struct McpServerMain {
    static func main() {
        let args = CommandLine.arguments
        if args.count == 4 && args[1] == "--activate-install" {
            if renamex_np(args[2], args[3], UInt32(RENAME_EXCL)) == 0 { return }
            if errno == EEXIST && renamex_np(args[2], args[3], UInt32(RENAME_SWAP)) == 0 { return }
            FileHandle.standardError.write(Data("Could not activate staged installation: \(String(cString: strerror(errno)))\n".utf8))
            exit(1)
        }
        if args.count == 3 && args[1] == "--import-bundled-config" {
            do {
                try SplashConfig.importBundledConfiguration(from: URL(fileURLWithPath: args[2]))
            } catch {
                FileHandle.standardError.write(Data("Could not migrate bundled configuration: \(error.localizedDescription)\n".utf8))
                exit(1)
            }
            return
        }
        SplashLogger.shared.initMcp()
        while let line = readLine(strippingNewline: true) {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            guard let req = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { continue }
            guard let id = req["id"] else { continue }
            let method = (req["method"] as? String) ?? ""
            let params = (req["params"] as? [String: Any]) ?? [:]
            switch method {
            case "initialize":
                let reqVer = (params["protocolVersion"] as? String) ?? ""
                let ver = supportedProtocols.contains(reqVer) ? reqVer : supportedProtocols[0]
                writeResp(id: id, result: [
                    "protocolVersion": ver,
                    "capabilities": ["tools": [:], "resources": [:]],
                    "serverInfo": ["name": "antigravity-splash-mcp", "version": SplashPaths.appVersion]
                ])
            case "ping":
                writeResp(id: id, result: [:])
            case "tools/list":
                writeResp(id: id, result: ["tools": tools])
            case "tools/call":
                writeResp(id: id, result: handleToolCall(params))
            case "resources/list":
                writeResp(id: id, result: ["resources": [[
                    "uri": managerUiUri, "name": "Antigravity Splash Manager",
                    "description": "Interactive management panel for Antigravity Splash v3.",
                    "mimeType": managerUiMime, "_meta": ["ui": ["prefersBorder": false]]
                ]]])
            case "resources/read":
                guard params["uri"] as? String == managerUiUri else {
                    writeResp(id: id, errorCode: -32602, errorMsg: "Unknown resource URI")
                    continue
                }
                let html = (try? String(contentsOf: SplashPaths.uiHtmlURL, encoding: .utf8)) ?? "<!doctype html><html><body>manager.html missing</body></html>"
                writeResp(id: id, result: ["contents": [[
                    "uri": managerUiUri, "mimeType": managerUiMime, "text": html,
                    "_meta": ["ui": ["prefersBorder": false]]
                ]]])
            default:
                writeResp(id: id, errorCode: -32601, errorMsg: "Method not found: \(method)")
            }
        }
    }
}
