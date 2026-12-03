import Foundation

struct SplashConfig {
    static let geminiHelloDefaults: [String: Int] = [
        "helloDrawMs": 1200, "helloHoldMs": 400, "helloFadeMs": 360,
        "trailsOverlapMs": 200, "trailsInMs": 560, "starTraceMs": 520,
        "retractOverlapMs": 100, "starColorRetractMs": 640, "starHoldMinMs": 300, "exitMs": 800
    ]

    var configVersion: Int = 3
    var enabled: Bool = true
    var coldStartOnly: Bool = true

    var windowsExePath: String = ""
    var macAppPath: String = "/Applications/Antigravity.app"
    var macBundleId: String = ""

    var windowMode: String = "matchApp"
    var defaultSizeRatio: Double = 0.8
    var cornerRadius: String = "auto"
    var alignCorrection: Bool = true

    var playMode: String = "auto"
    var fullPlaysBeforeCompact: Int = 3
    var playbackRate: Double = 1.0
    var respectReducedMotion: Bool = true

    var waitForApp: Bool = true
    var readySettleMs: Int = 250
    var maxWaitForAppMs: Int = 8000
    var watchdogMs: Int = 15000

    var exitTheme: String = "auto"
    var lightBloomColor: String = "#FFFFFF"
    var darkBloomColor: String = "#1F1F1F"

    var animSelection: String = "fixed"
    var animActive: String = "gemini-hello"
    var animPool: [String] = []
    var animOverrides: [String: [String: [String: Any]]] = [:]

    var skipFadeMs: Int = 220
    var minimalInMs: Int = 250
    var minimalOutMs: Int = 300
    var breathPeriodMs: Int = 1600

    var maxRuns: Int = 200
    var showPhaseOverlay: Bool = false

    static func loadSchema() -> [String: Any]? {
        guard let data = try? Data(contentsOf: SplashPaths.schemaURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj
    }

    static func loadOrBootstrap() -> SplashConfig {
        let userURL = SplashPaths.userConfigURL
        let fm = FileManager.default
        try? fm.createDirectory(at: SplashPaths.dataDir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: userURL.path) {
            if fm.fileExists(atPath: SplashPaths.defaultConfigURL.path) {
                try? fm.copyItem(at: SplashPaths.defaultConfigURL, to: userURL)
            } else {
                let def = SplashConfig()
                try? save(def, to: userURL)
                return def
            }
        }
        return loadFromFile(userURL)
    }

    static func loadFromFile(_ url: URL) -> SplashConfig {
        var cfg = SplashConfig()
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return cfg }
        let ver = (root["configVersion"] as? NSNumber)?.intValue ?? 0
        if ver < 2 {
            try? FileManager.default.copyItem(at: url, to: URL(fileURLWithPath: url.path + ".v1.bak"))
            let v3 = convertV2ToV3(convertV1ToV2(root))
            cfg.applyDict(v3)
            try? save(cfg, to: url)
            return cfg
        }
        if ver == 2 {
            try? FileManager.default.copyItem(at: url, to: URL(fileURLWithPath: url.path + ".v2.bak"))
            let v3 = convertV2ToV3(root)
            cfg.applyDict(v3)
            try? save(cfg, to: url)
            return cfg
        }
        if let schema = loadSchema() {
            var warnings: [String] = []
            let sanitized = SchemaValidator.mergeAndSanitize(schema: schema, userValues: root, warnings: &warnings)
            for w in warnings { SplashLogger.shared.warn("Config warning: \(w)") }
            cfg.applyDict(sanitized)
        } else {
            cfg.applyDict(root)
        }
        return cfg
    }

    private static func convertV1ToV2(_ v1: [String: Any]) -> [String: Any] {
        var v2: [String: Any] = [
            "configVersion": 2,
            "enabled": (v1["enabled"] as? Bool) ?? true,
            "coldStartOnly": (v1["coldStartOnly"] as? Bool) ?? true,
            "app": ["windowsExePath": (v1["antigravityExePath"] as? String) ?? "", "macAppPath": (v1["antigravityAppPath"] as? String) ?? "", "macBundleId": ""],
            "playback": ["playMode": "auto", "fullPlaysBeforeCompact": 3, "playbackRate": (v1["playbackRate"] as? Double) ?? 1.0, "respectReducedMotion": true],
            "readiness": ["waitForApp": true, "readySettleMs": 250, "maxWaitForAppMs": 8000, "watchdogMs": (v1["maxDurationMs"] as? Int) ?? 15000]
        ]
        if let t = v1["timings"] as? [String: Any] {
            var nt = t
            if let sh = t["starHoldMs"] { nt["starHoldMinMs"] = sh }
            if let ef = t["exitFadeMs"] { nt["exitMs"] = ef }
            v2["timings"] = nt
        }
        return v2
    }

    private static func convertV2ToV3(_ v2: [String: Any]) -> [String: Any] {
        var v3 = SplashConfig().toDict()
        if let e = v2["enabled"] { v3["enabled"] = e }
        if let c = v2["coldStartOnly"] { v3["coldStartOnly"] = c }
        for sec in ["app", "window", "playback", "readiness", "theme", "debug"] {
            if let src = v2[sec] as? [String: Any], var dst = v3[sec] as? [String: Any] {
                for (k, val) in src { dst[k] = val }
                v3[sec] = dst
            }
        }
        if let t = v2["timings"] as? [String: Any] {
            var rt = (v3["runtimeTimings"] as? [String: Any]) ?? [:]
            for rk in ["skipFadeMs", "minimalInMs", "minimalOutMs", "breathPeriodMs"] {
                if let rv = t[rk] { rt[rk] = rv }
            }
            v3["runtimeTimings"] = rt
            var ghOv: [String: Any] = [:]
            for (k, defVal) in geminiHelloDefaults {
                if let iv = (t[k] as? NSNumber)?.intValue, iv != defVal { ghOv[k] = iv }
            }
            if !ghOv.isEmpty {
                var anim = (v3["animation"] as? [String: Any]) ?? [:]
                var ovs = (anim["overrides"] as? [String: Any]) ?? [:]
                ovs["gemini-hello"] = ["timings": ghOv]
                anim["overrides"] = ovs
                v3["animation"] = anim
            }
        }
        v3["configVersion"] = 3
        return v3
    }

    mutating func applyDict(_ root: [String: Any]) {
        configVersion = 3
        if let v = root["enabled"] as? Bool { enabled = v }
        if let v = root["coldStartOnly"] as? Bool { coldStartOnly = v }
        if let a = root["app"] as? [String: Any] {
            if let s = a["windowsExePath"] as? String { windowsExePath = s }
            if let s = a["macAppPath"] as? String, !s.isEmpty { macAppPath = s }
            if let s = a["macBundleId"] as? String { macBundleId = s }
        }
        if let w = root["window"] as? [String: Any] {
            if let s = w["mode"] as? String { windowMode = s }
            if let d = (w["defaultSizeRatio"] as? NSNumber)?.doubleValue { defaultSizeRatio = d }
            if let s = w["cornerRadius"] as? String { cornerRadius = s }
            if let b = w["alignCorrection"] as? Bool { alignCorrection = b }
        }
        if let p = root["playback"] as? [String: Any] {
            if let s = p["playMode"] as? String { playMode = s }
            if let i = (p["fullPlaysBeforeCompact"] as? NSNumber)?.intValue { fullPlaysBeforeCompact = i }
            if let d = (p["playbackRate"] as? NSNumber)?.doubleValue { playbackRate = d }
            if let b = p["respectReducedMotion"] as? Bool { respectReducedMotion = b }
        }
        if let r = root["readiness"] as? [String: Any] {
            if let b = r["waitForApp"] as? Bool { waitForApp = b }
            if let i = (r["readySettleMs"] as? NSNumber)?.intValue { readySettleMs = i }
            if let i = (r["maxWaitForAppMs"] as? NSNumber)?.intValue { maxWaitForAppMs = i }
            if let i = (r["watchdogMs"] as? NSNumber)?.intValue { watchdogMs = i }
        }
        if let th = root["theme"] as? [String: Any] {
            if let s = th["exitTheme"] as? String { exitTheme = s }
            if let s = th["lightBloomColor"] as? String { lightBloomColor = s }
            if let s = th["darkBloomColor"] as? String { darkBloomColor = s }
        }
        if let an = root["animation"] as? [String: Any] {
            if let s = an["selection"] as? String { animSelection = s }
            if let s = an["active"] as? String, !s.isEmpty { animActive = s }
            if let arr = an["pool"] as? [String] { animPool = arr }
            if let ovs = an["overrides"] as? [String: [String: Any]] {
                var parsed: [String: [String: [String: Any]]] = [:]
                for (id, entry) in ovs {
                    var e: [String: [String: Any]] = [:]
                    if let tm = entry["timings"] as? [String: Any], !tm.isEmpty { e["timings"] = tm }
                    if let pr = entry["params"] as? [String: Any], !pr.isEmpty { e["params"] = pr }
                    if !e.isEmpty { parsed[id] = e }
                }
                animOverrides = parsed
            }
        }
        if let rt = root["runtimeTimings"] as? [String: Any] {
            if let i = (rt["skipFadeMs"] as? NSNumber)?.intValue { skipFadeMs = i }
            if let i = (rt["minimalInMs"] as? NSNumber)?.intValue { minimalInMs = i }
            if let i = (rt["minimalOutMs"] as? NSNumber)?.intValue { minimalOutMs = i }
            if let i = (rt["breathPeriodMs"] as? NSNumber)?.intValue { breathPeriodMs = i }
        }
        if let st = root["stats"] as? [String: Any], let i = (st["maxRuns"] as? NSNumber)?.intValue {
            maxRuns = max(20, min(1000, i))
        }
        if let dbg = root["debug"] as? [String: Any], let b = dbg["showPhaseOverlay"] as? Bool {
            showPhaseOverlay = b
        }
    }

    func toDict() -> [String: Any] {
        return [
            "configVersion": 3,
            "enabled": enabled,
            "coldStartOnly": coldStartOnly,
            "app": ["windowsExePath": windowsExePath, "macAppPath": macAppPath, "macBundleId": macBundleId],
            "window": ["mode": windowMode, "defaultSizeRatio": defaultSizeRatio, "cornerRadius": cornerRadius, "alignCorrection": alignCorrection],
            "playback": ["playMode": playMode, "fullPlaysBeforeCompact": fullPlaysBeforeCompact, "playbackRate": playbackRate, "respectReducedMotion": respectReducedMotion],
            "readiness": ["waitForApp": waitForApp, "readySettleMs": readySettleMs, "maxWaitForAppMs": maxWaitForAppMs, "watchdogMs": watchdogMs],
            "theme": ["exitTheme": exitTheme, "lightBloomColor": lightBloomColor, "darkBloomColor": darkBloomColor],
            "animation": ["selection": animSelection, "active": animActive, "pool": animPool, "overrides": animOverrides],
            "runtimeTimings": ["skipFadeMs": skipFadeMs, "minimalInMs": minimalInMs, "minimalOutMs": minimalOutMs, "breathPeriodMs": breathPeriodMs],
            "stats": ["maxRuns": maxRuns],
            "debug": ["showPhaseOverlay": showPhaseOverlay]
        ]
    }

    static func save(_ cfg: SplashConfig, to url: URL) throws {
        try saveDict(cfg.toDict(), to: url)
    }

    static func saveDict(_ dict: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])
        if let str = String(data: data, encoding: .utf8) {
            try writeFileAtomically(content: str + "\n", to: url)
        }
    }

    static func withConfigLock<T>(_ body: () -> T) -> T {
        try? FileManager.default.createDirectory(at: SplashPaths.dataDir, withIntermediateDirectories: true)
        let fd = open(SplashPaths.configLockURL.path, O_CREAT | O_RDWR, 0o600)
        if fd >= 0 { flock(fd, LOCK_EX) }
        defer {
            if fd >= 0 {
                flock(fd, LOCK_UN)
                close(fd)
            }
        }
        return body()
    }

    static func applyMergePatch(target: Any?, patch: Any?) -> Any {
        guard let patchDict = patch as? [String: Any] else { return patch ?? NSNull() }
        var result = (target as? [String: Any]) ?? [:]
        for (k, v) in patchDict {
            if v is NSNull { result.removeValue(forKey: k) }
            else { result[k] = applyMergePatch(target: result[k], patch: v) }
        }
        return result
    }

    static func updateWithPatch(_ patch: [String: Any], dryRun: Bool) -> (ok: Bool, config: [String: Any], errors: [[String: Any]]) {
        return withConfigLock {
            let current = loadOrBootstrap().toDict()
            guard var merged = applyMergePatch(target: current, patch: patch) as? [String: Any] else {
                return (false, current, [["path": "", "code": "type", "message": "Invalid patch"]])
            }
            merged["configVersion"] = 3
            if let schema = loadSchema() {
                let errs = SchemaValidator.validate(schema: schema, value: merged)
                if !errs.isEmpty {
                    return (false, current, errs.map { $0.toDict() })
                }
            }
            var validated = SplashConfig()
            validated.applyDict(merged)
            let finalDict = validated.toDict()
            if !dryRun {
                let bak = URL(fileURLWithPath: SplashPaths.userConfigURL.path + ".bak")
                try? FileManager.default.removeItem(at: bak)
                try? FileManager.default.copyItem(at: SplashPaths.userConfigURL, to: bak)
                try? saveDict(finalDict, to: SplashPaths.userConfigURL)
            }
            return (true, finalDict, [])
        }
    }
}

struct WindowBounds {
    var x: Double = 0
    var y: Double = 0
    var width: Double = 0
    var height: Double = 0
    var maximized: Bool = false
    var fullscreen: Bool = false
    var monitorId: String = ""
    var isValidSize: Bool { width >= 200 && height >= 150 }
}

struct StateData {
    var playCount: Int = 0
    var playCountByAnimation: [String: Int] = [:]
    var animationCursor: Int = 0
    var lastAnimationId: String = ""
    var lastWindowBounds: WindowBounds? = nil
    var lastResolvedTheme: String = "light"

    func animationPlayCount(_ id: String) -> Int { playCountByAnimation[id] ?? 0 }
    mutating func incrementPlayCount(_ id: String) {
        playCount += 1
        playCountByAnimation[id] = (playCountByAnimation[id] ?? 0) + 1
    }
}

struct RunRecord {
    var ts: String
    var version: String
    var animationId: String
    var fallback: Bool
    var fallbackReason: String
    var mode: String
    var theme: String
    var windowMode: String
    var appReadyMs: Int
    var exitReason: String
    var durationMs: Int
    var avgFrameMs: Double
    var maxFrameMs: Double

    func toDict() -> [String: Any] {
        return [
            "ts": ts, "version": version, "animationId": animationId,
            "fallback": fallback, "fallbackReason": fallbackReason,
            "mode": mode, "theme": theme, "windowMode": windowMode,
            "appReadyMs": appReadyMs, "exitReason": exitReason,
            "durationMs": durationMs, "avgFrameMs": avgFrameMs, "maxFrameMs": maxFrameMs
        ]
    }
}

enum StateStore {
    static func load() -> StateData {
        var st = StateData()
        guard let data = try? Data(contentsOf: SplashPaths.stateURL),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return st }
        st.playCount = max(0, (d["playCount"] as? NSNumber)?.intValue ?? 0)
        st.animationCursor = max(0, (d["animationCursor"] as? NSNumber)?.intValue ?? 0)
        st.lastAnimationId = (d["lastAnimationId"] as? String) ?? ""
        if let byAnim = d["playCountByAnimation"] as? [String: Any] {
            for (k, v) in byAnim {
                if let c = (v as? NSNumber)?.intValue, c >= 0 { st.playCountByAnimation[k] = c }
            }
        } else if st.playCount > 0 {
            st.playCountByAnimation["gemini-hello"] = st.playCount
        }
        st.lastResolvedTheme = ((d["lastResolvedTheme"] as? String) == "dark") ? "dark" : "light"
        if let b = d["lastWindowBounds"] as? [String: Any] {
            let wb = WindowBounds(
                x: (b["x"] as? NSNumber)?.doubleValue ?? 0,
                y: (b["y"] as? NSNumber)?.doubleValue ?? 0,
                width: (b["width"] as? NSNumber)?.doubleValue ?? 0,
                height: (b["height"] as? NSNumber)?.doubleValue ?? 0,
                maximized: (b["maximized"] as? Bool) ?? false,
                fullscreen: (b["fullscreen"] as? Bool) ?? false,
                monitorId: (b["monitorId"] as? String) ?? ""
            )
            if wb.isValidSize { st.lastWindowBounds = wb }
        }
        return st
    }

    static func save(_ st: StateData) {
        let b = st.lastWindowBounds ?? WindowBounds()
        let root: [String: Any] = [
            "playCount": st.playCount,
            "playCountByAnimation": st.playCountByAnimation,
            "animationCursor": st.animationCursor,
            "lastAnimationId": st.lastAnimationId,
            "lastWindowBounds": [
                "x": b.x, "y": b.y, "width": b.width, "height": b.height,
                "maximized": b.maximized, "fullscreen": b.fullscreen, "monitorId": b.monitorId
            ],
            "lastResolvedTheme": st.lastResolvedTheme
        ]
        if let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            try? writeFileAtomically(content: str + "\n", to: SplashPaths.stateURL)
        }
    }

    static func appendRunRecord(_ rec: RunRecord, maxRuns: Int = 200) {
        let cap = max(20, min(1000, maxRuns))
        guard let data = try? JSONSerialization.data(withJSONObject: rec.toDict()),
              let line = String(data: data, encoding: .utf8) else { return }
        var lines: [String] = []
        if let raw = try? String(contentsOf: SplashPaths.runsJsonlURL, encoding: .utf8) {
            lines = raw.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }
        lines.append(line)
        if lines.count > cap { lines = Array(lines.suffix(cap)) }
        try? writeFileAtomically(content: lines.joined(separator: "\n") + "\n", to: SplashPaths.runsJsonlURL)
    }

    static func readRunRecords(limit: Int = 200) -> [RunRecord] {
        guard let raw = try? String(contentsOf: SplashPaths.runsJsonlURL, encoding: .utf8) else { return [] }
        var out: [RunRecord] = []
        for l in raw.components(separatedBy: .newlines) where !l.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let d = (try? JSONSerialization.jsonObject(with: Data(l.utf8))) as? [String: Any] else { continue }
            let animId = (d["animationId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "gemini-hello"
            out.append(RunRecord(
                ts: (d["ts"] as? String) ?? "",
                version: (d["version"] as? String) ?? "",
                animationId: animId,
                fallback: (d["fallback"] as? Bool) ?? false,
                fallbackReason: (d["fallbackReason"] as? String) ?? "",
                mode: (d["mode"] as? String) ?? "",
                theme: (d["theme"] as? String) ?? "",
                windowMode: (d["windowMode"] as? String) ?? "",
                appReadyMs: (d["appReadyMs"] as? NSNumber)?.intValue ?? -1,
                exitReason: (d["exitReason"] as? String) ?? "",
                durationMs: (d["durationMs"] as? NSNumber)?.intValue ?? 0,
                avgFrameMs: (d["avgFrameMs"] as? NSNumber)?.doubleValue ?? 0,
                maxFrameMs: (d["maxFrameMs"] as? NSNumber)?.doubleValue ?? 0
            ))
        }
        return limit > 0 && out.count > limit ? Array(out.suffix(limit)) : out
    }
}
