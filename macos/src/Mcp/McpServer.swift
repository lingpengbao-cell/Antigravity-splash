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

func handleToolsList() -> [String: Any] {
    let entryMeta: [String: Any] = [
        "ui": ["resourceUri": managerUiUri],
        "com.google.antigravity/ui": [
            "entrypoints": [
                ["type": "aux_pane", "title": "开机动画"],
                ["type": "global", "title": "开机动画"]
            ]
        ]
    ]
    let bothMeta: [String: Any] = ["ui": ["visibility": ["model", "app"]]]
    func mk(_ n: String, _ t: String, _ d: String, _ m: [String: Any]) -> [String: Any] {
        return ["name": n, "title": t, "description": d, "inputSchema": ["type": "object", "properties": [:]], "_meta": m]
    }
    return ["tools": [
        mk("open_splash_manager", "开机动画", "打开开机动画管理面板", entryMeta),
        mk("splash_get_overview", "获取概览", "获取总开关、版本、当前动画和状态", bothMeta),
        mk("splash_get_stats", "获取冷启动统计", "获取冷启动历史记录、汇总和建议", bothMeta),
        mk("splash_get_config", "获取配置", "获取生效配置、用户配置、默认配置和结构描述", bothMeta),
        mk("splash_update_config", "更新配置", "校验并原子更新配置", bothMeta),
        mk("splash_reset_config", "重置配置", "重置指定配置节或全部配置", bothMeta),
        mk("splash_list_animations", "列出动画库", "扫描内置与用户动画", bothMeta),
        mk("splash_set_animation", "切换动画", "修改选择方式、当前动画和候选池", bothMeta),
        mk("splash_set_animation_overrides", "修改动画参数", "修改指定动画的参数或时长", bothMeta),
        mk("splash_preview", "预览动画", "在后台启动启动器预览动画", bothMeta),
        mk("splash_repair_shortcuts", "修复快捷方式", "macOS 不适用，返回 .app 安装状态", bothMeta),
        mk("splash_open_folder", "打开目录", "在 Finder 中打开目录", bothMeta),
        mk("splash_export_diagnostics", "导出诊断包", "导出配置、状态、日志和系统信息 zip", bothMeta),
        mk("splash_uninstall", "一键卸载", "安全卸载开机动画启动器、后台监听代理与插件（需 confirm=true）", bothMeta)
    ]]
}

func handleToolCall(_ params: [String: Any]) -> [String: Any] {
    let name = (params["name"] as? String) ?? ""
    let args = (params["arguments"] as? [String: Any]) ?? [:]
    switch name {
    case "open_splash_manager":
        let tab = (args["tab"] as? String) ?? "overview"
        return toolResult("已打开开机动画管理面板。", ["tab": tab, "overview": buildOverview()])
    case "splash_get_overview":
        return toolResult("已获取开机动画概览。", buildOverview())
    case "splash_get_stats":
        let limit = (args["limit"] as? NSNumber)?.intValue ?? 200
        let runs = StateStore.readRunRecords(limit: limit)
        let ready = runs.map { $0.appReadyMs }.filter { $0 >= 0 }.sorted()
        let avgR = ready.isEmpty ? 0.0 : Double(ready.reduce(0, +)) / Double(ready.count)
        let medR = ready.isEmpty ? 0.0 : Double(ready[ready.count / 2])
        let p95R = ready.isEmpty ? 0.0 : Double(ready[min(ready.count - 1, Int(Double(ready.count - 1) * 0.95))])
        let avgD = runs.isEmpty ? 0.0 : Double(runs.map { $0.durationMs }.reduce(0, +)) / Double(runs.count)
        let skips = runs.filter { $0.exitReason == "skipped" }.count
        let timeouts = runs.filter { $0.exitReason == "app-timeout" }.count
        let fallbacks = runs.filter { $0.fallback }.count
        var byReason: [String: Int] = [:]
        for r in runs { byReason[r.exitReason, default: 0] += 1 }
        return toolResult("共 \(runs.count) 条冷启动记录。", [
            "count": runs.count,
            "runs": runs.map { $0.toDict() },
            "summary": [
                "appReadyMs": ["avg": avgR, "median": medR, "p95": p95R, "max": ready.last ?? 0],
                "avgDurationMs": avgD,
                "skipRate": runs.isEmpty ? 0.0 : Double(skips) / Double(runs.count),
                "skipCount": skips, "timeoutCount": timeouts, "fallbackCount": fallbacks,
                "byExitReason": byReason
            ],
            "recommendations": []
        ])
    case "splash_get_config":
        var data: [String: Any] = [
            "effective": SplashConfig.loadOrBootstrap().toDict(),
            "defaults": SplashConfig().toDict(),
            "system": buildSystemInfo()
        ]
        if (args["includeSchema"] as? Bool) == true, let s = SplashConfig.loadSchema() { data["schema"] = s }
        return toolResult("已读取配置。", data)
    case "splash_update_config":
        let patch = (args["patch"] as? [String: Any]) ?? [:]
        let dry = (args["dryRun"] as? Bool) ?? false
        let res = SplashConfig.updateWithPatch(patch, dryRun: dry)
        return toolResult(res.ok ? "配置已保存。" : "配置校验失败。", ["ok": res.ok, "config": res.config, "errors": res.errors, "warnings": []], isError: !res.ok)
    case "splash_reset_config":
        let def = SplashConfig().toDict()
        try? SplashConfig.saveDict(def, to: SplashPaths.userConfigURL)
        return toolResult("已恢复默认配置。", ["ok": true, "config": def])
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
            if thumbs { d["thumbnail"] = AnimationCatalog.readThumbnailDataUri(a) }
            return d
        }
        return toolResult("共 \(anims.count) 个动画包。", [
            "animations": anims, "selection": cfg.animSelection, "active": cfg.animActive,
            "pool": cfg.animPool, "orphanOverrides": []
        ])
    case "splash_set_animation":
        var ap: [String: Any] = [:]
        if let v = args["selection"] { ap["selection"] = v }
        if let v = args["active"] { ap["active"] = v }
        if let v = args["pool"] { ap["pool"] = v }
        let res = SplashConfig.updateWithPatch(["animation": ap], dryRun: false)
        return toolResult(res.ok ? "已更新动画设置。" : "更新失败。", ["ok": res.ok, "config": res.config], isError: !res.ok)
    case "splash_set_animation_overrides":
        guard let id = args["id"] as? String, !id.isEmpty else { return toolResult("缺少 id。", ["ok": false], isError: true) }
        if (args["reset"] as? Bool) == true {
            let res = SplashConfig.updateWithPatch(["animation": ["overrides": [id: NSNull()]]], dryRun: false)
            return toolResult("已重置动画参数。", ["ok": res.ok, "config": res.config], isError: !res.ok)
        }
        var entry: [String: Any] = [:]
        if let t = args["timings"] as? [String: Any] { entry["timings"] = t }
        if let p = args["params"] as? [String: Any] { entry["params"] = p }
        let res = SplashConfig.updateWithPatch(["animation": ["overrides": [id: entry]]], dryRun: false)
        return toolResult(res.ok ? "已保存动画参数。" : "保存失败。", ["ok": res.ok, "config": res.config], isError: !res.ok)
    case "splash_preview":
        var cliArgs = ["--preview"]
        if let a = args["animation"] as? String, !a.isEmpty { cliArgs += ["--animation", a] }
        if let m = args["mode"] as? String, !m.isEmpty { cliArgs += ["--mode", m] }
        if let th = args["theme"] as? String, !th.isEmpty { cliArgs += ["--theme", th] }
        let task = Process()
        task.executableURL = SplashPaths.launcherExeURL
        task.arguments = cliArgs
        try? task.run()
        return toolResult("已启动预览。", ["ok": true])
    case "splash_repair_shortcuts":
        let installed = FileManager.default.fileExists(atPath: SplashPaths.launcherExeURL.path)
        let plistPath = SplashPaths.launchAgentPlistURL.path
        let agentInstalled = FileManager.default.fileExists(atPath: plistPath)
        var reloaded = false
        if agentInstalled {
            let uid = getuid()
            let domain = "gui/\(uid)"
            let bootout = Process()
            bootout.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            bootout.arguments = ["bootout", "\(domain)/\(SplashPaths.launchAgentLabel)"]
            try? bootout.run(); bootout.waitUntilExit()
            let bootstrap = Process()
            bootstrap.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            bootstrap.arguments = ["bootstrap", domain, plistPath]
            try? bootstrap.run(); bootstrap.waitUntilExit()
            reloaded = (bootstrap.terminationStatus == 0)
        }
        return toolResult(
            "macOS 单图标模式检查完成（.app：\(installed ? "已安装" : "未找到")，LaunchAgent：\(agentInstalled ? (reloaded ? "已重载" : "已安装") : "未安装")）。",
            ["ok": true, "applicable": false, "macAppInstalled": installed, "macAgentInstalled": agentInstalled, "agentReloaded": reloaded]
        )
    case "splash_open_folder":
        let t = (args["target"] as? String) ?? "data"
        let url: URL = (t == "logs") ? SplashPaths.logsDir : (t == "animations" ? SplashPaths.userAnimationsDir : (t == "runtime" ? SplashPaths.resourceDir : SplashPaths.dataDir))
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = [url.path]
        try? task.run()
        return toolResult("已打开目录：\(url.path)", ["ok": true, "path": url.path])
    case "splash_export_diagnostics":
        try? FileManager.default.createDirectory(at: SplashPaths.diagnosticsDir, withIntermediateDirectories: true)
        let ts = Int(Date().timeIntervalSince1970)
        let zipURL = SplashPaths.diagnosticsDir.appendingPathComponent("diag-\(ts).zip")
        let candidates = [
            SplashPaths.userConfigURL.path,
            SplashPaths.stateURL.path,
            SplashPaths.lastRunLogURL.path,
            SplashPaths.mcpLogURL.path,
            SplashPaths.agentLogURL.path,
            SplashPaths.runsJsonlURL.path
        ].filter { FileManager.default.fileExists(atPath: $0) }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        task.arguments = ["-j", zipURL.path] + candidates
        try? task.run(); task.waitUntilExit()
        return toolResult("已导出诊断包：\(zipURL.path)", ["ok": true, "path": zipURL.path])
    case "splash_uninstall":
        guard (args["confirm"] as? Bool) == true else {
            return toolResult("卸载需要传入 confirm=true 确认。", ["ok": false], isError: true)
        }
        let keepUserData = (args["keepUserData"] as? Bool) ?? false
        let srcScript = SplashPaths.resourceDir.appendingPathComponent("uninstall-macos.sh")
        let tmpScript = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ag-splash-uninstall-\(ProcessInfo.processInfo.processIdentifier).sh")
        let fm = FileManager.default
        try? fm.removeItem(at: tmpScript)
        if fm.fileExists(atPath: srcScript.path) {
            try? fm.copyItem(at: srcScript, to: tmpScript)
        } else {
            let fallback = """
            #!/usr/bin/env bash
            set -e
            launchctl bootout "gui/$(id -u)/local.antigravity.splash-agent" >/dev/null 2>&1 || true
            rm -f "${HOME}/Library/LaunchAgents/local.antigravity.splash-agent.plist"
            rm -rf "/Applications/AntigravitySplash.app" "${HOME}/Applications/AntigravitySplash.app"
            rm -rf "${HOME}/.gemini/config/plugins/antigravity-splash"
            if [ "${1:-}" != "--keep-config" ]; then
              rm -rf "${HOME}/Library/Application Support/AntigravitySplash"
            fi
            """
            try? fallback.write(to: tmpScript, atomically: true, encoding: .utf8)
        }
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmpScript.path)
        let extraFlag = keepUserData ? "--all --keep-config" : "--all"
        let cmd = "nohup /bin/bash -c 'sleep 1; /bin/bash \"\(tmpScript.path)\" \(extraFlag) >/dev/null 2>&1; rm -f \"\(tmpScript.path)\"' >/dev/null 2>&1 &"
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", cmd]
        do {
            try task.run()
            return toolResult("已启动后台一键卸载，请稍候 2 秒后重启 Antigravity 完成清理。", ["ok": true, "keepUserData": keepUserData])
        } catch {
            return toolResult("启动卸载程序失败：\(error.localizedDescription)", ["ok": false], isError: true)
        }
    default:
        return toolResult("未知工具：\(name)", [:], isError: true)
    }
}

@main
struct McpServerMain {
    static func main() {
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
                writeResp(id: id, result: handleToolsList())
            case "tools/call":
                writeResp(id: id, result: handleToolCall(params))
            case "resources/list":
                writeResp(id: id, result: ["resources": [[
                    "uri": managerUiUri, "name": "Antigravity Splash Manager",
                    "mimeType": managerUiMime, "_meta": ["ui": ["prefersBorder": false]]
                ]]])
            case "resources/read":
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
