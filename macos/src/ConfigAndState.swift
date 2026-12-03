import Foundation

struct WindowBoundsData {
    var x: Double = 0
    var y: Double = 0
    var width: Double = 0
    var height: Double = 0
    var maximized: Bool = false
    var fullscreen: Bool = false
    var monitorId: String = ""

    var isValidSize: Bool {
        width >= 200 && height >= 150
    }
}

struct StateData {
    var playCount: Int = 0
    var lastWindowBounds: WindowBoundsData? = nil
    var lastResolvedTheme: String = "light"
    var appAumid: String = ""
}

struct RunRecord {
    var ts: String
    var mode: String
    var theme: String
    var windowMode: String
    var appReadyMs: Int
    var exitReason: String
    var durationMs: Int
}

enum StateStore {
    private static let maxRunsLines = 50

    static func load() -> StateData {
        var st = StateData()
        guard let data = try? Data(contentsOf: SplashPaths.stateURL),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return st
        }
        if let pc = dict["playCount"] as? NSNumber {
            st.playCount = max(0, pc.intValue)
        }
        if let theme = dict["lastResolvedTheme"] as? String, theme == "dark" || theme == "light" {
            st.lastResolvedTheme = theme
        }
        if let aumid = dict["appAumid"] as? String {
            st.appAumid = aumid
        }
        if let b = dict["lastWindowBounds"] as? [String: Any] {
            var wb = WindowBoundsData()
            wb.x = (b["x"] as? NSNumber)?.doubleValue ?? 0
            wb.y = (b["y"] as? NSNumber)?.doubleValue ?? 0
            wb.width = (b["width"] as? NSNumber)?.doubleValue ?? 0
            wb.height = (b["height"] as? NSNumber)?.doubleValue ?? 0
            wb.maximized = (b["maximized"] as? Bool) ?? false
            wb.fullscreen = (b["fullscreen"] as? Bool) ?? false
            wb.monitorId = (b["monitorId"] as? String) ?? ""
            if wb.isValidSize {
                st.lastWindowBounds = wb
            }
        }
        return st
    }

    static func save(_ state: StateData) {
        let b = state.lastWindowBounds ?? WindowBoundsData()
        let obj: [String: Any] = [
            "playCount": state.playCount,
            "lastWindowBounds": [
                "x": Int(round(b.x)),
                "y": Int(round(b.y)),
                "width": Int(round(b.width)),
                "height": Int(round(b.height)),
                "maximized": b.maximized,
                "fullscreen": b.fullscreen,
                "monitorId": b.monitorId
            ],
            "lastResolvedTheme": state.lastResolvedTheme,
            "appAumid": state.appAumid
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return }
        do {
            try writeFileAtomically(content: json + "\n", to: SplashPaths.stateURL)
        } catch {
            SplashLogger.shared.warn("Failed to save state.json: \(error.localizedDescription)")
        }
    }

    static func appendRunRecord(_ rec: RunRecord) {
        let obj: [String: Any] = [
            "ts": rec.ts,
            "mode": rec.mode,
            "theme": rec.theme,
            "windowMode": rec.windowMode,
            "appReadyMs": rec.appReadyMs,
            "exitReason": rec.exitReason,
            "durationMs": rec.durationMs
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let line = String(data: data, encoding: .utf8) else { return }

        var lines: [String] = []
        if let existing = try? String(contentsOf: SplashPaths.runsJsonlURL, encoding: .utf8) {
            lines = existing.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        }
        lines.append(line)
        if lines.count > maxRunsLines {
            lines = Array(lines.suffix(maxRunsLines))
        }
        let content = lines.joined(separator: "\n") + "\n"
        do {
            try writeFileAtomically(content: content, to: SplashPaths.runsJsonlURL)
        } catch {
            SplashLogger.shared.warn("Failed to append runs.jsonl: \(error.localizedDescription)")
        }
    }
}

struct SplashConfig {
    var configVersion: Int = 2
    var enabled: Bool = true
    var coldStartOnly: Bool = true

    // app
    var windowsExePath: String = ""
    var macAppPath: String = "/Applications/Antigravity.app"
    var macBundleId: String = ""

    // window
    var windowMode: String = "matchApp"
    var defaultSizeRatio: Double = 0.8
    var cornerRadius: String = "auto"
    var alignCorrection: Bool = true

    // playback
    var playMode: String = "auto"
    var fullPlaysBeforeCompact: Int = 3
    var playbackRate: Double = 1.0
    var respectReducedMotion: Bool = true

    // readiness
    var waitForApp: Bool = true
    var readySettleMs: Int = 250
    var maxWaitForAppMs: Int = 8000
    var watchdogMs: Int = 15000

    // theme
    var exitTheme: String = "auto"
    var lightBloomColor: String = "#FFFFFF"
    var darkBloomColor: String = "#1F1F1F"

    // timings
    var helloDrawMs: Int = 1200
    var helloHoldMs: Int = 400
    var helloFadeMs: Int = 360
    var trailsOverlapMs: Int = 200
    var trailsInMs: Int = 560
    var starTraceMs: Int = 520
    var retractOverlapMs: Int = 100
    var starColorRetractMs: Int = 640
    var starHoldMinMs: Int = 300
    var breathPeriodMs: Int = 1600
    var exitMs: Int = 800
    var skipFadeMs: Int = 220
    var minimalInMs: Int = 250
    var minimalOutMs: Int = 300

    // debug
    var showPhaseOverlay: Bool = false

    static func loadOrBootstrap() -> SplashConfig {
        let fm = FileManager.default
        let userURL = SplashPaths.userConfigURL
        try? fm.createDirectory(at: SplashPaths.dataDir, withIntermediateDirectories: true)

        if !fm.fileExists(atPath: userURL.path) {
            if fm.fileExists(atPath: SplashPaths.defaultConfigURL.path) {
                try? fm.copyItem(at: SplashPaths.defaultConfigURL, to: userURL)
                SplashLogger.shared.info("Bootstrapped user splash-config.json from default config.")
            } else {
                let defCfg = SplashConfig()
                save(defCfg, to: userURL)
                SplashLogger.shared.info("Created default user splash-config.json.")
                return defCfg
            }
        }
        return load(from: userURL)
    }

    static func load(from url: URL) -> SplashConfig {
        var cfg = SplashConfig()
        guard let data = try? Data(contentsOf: url) else { return cfg }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            SplashLogger.shared.warn("Failed to parse splash-config.json; falling back to v2 defaults.")
            return cfg
        }

        let ver = (root["configVersion"] as? NSNumber)?.intValue ?? 0
        if ver < 2 {
            SplashLogger.shared.info("Detected v1 splash-config.json; migrating to v2.")
            applyV1(&cfg, root)
            let bakURL = url.appendingPathExtension("v1.bak")
            try? FileManager.default.removeItem(at: bakURL)
            try? FileManager.default.copyItem(at: url, to: bakURL)
            save(cfg, to: url)
            SplashLogger.shared.info("Migrated v1 config to v2 and saved backup: \(bakURL.path)")
            return cfg
        }

        applyV2(&cfg, root)
        return cfg
    }

    private static func applyV1(_ cfg: inout SplashConfig, _ root: [String: Any]) {
        cfg.enabled = readBool(root, "enabled", cfg.enabled)
        cfg.coldStartOnly = readBool(root, "coldStartOnly", cfg.coldStartOnly)
        cfg.windowsExePath = readString(root, "antigravityExePath", cfg.windowsExePath)
        let macPath = readString(root, "antigravityAppPath", "")
        if !macPath.isEmpty { cfg.macAppPath = macPath }
        cfg.playbackRate = readDouble(root, "playbackRate", cfg.playbackRate, min: 0.05, max: 10.0)
        cfg.watchdogMs = readInt(root, "maxDurationMs", cfg.watchdogMs, min: 2000, max: 120000)

        if let t = root["timings"] as? [String: Any] {
            cfg.helloDrawMs = readInt(t, "helloDrawMs", cfg.helloDrawMs, min: 0, max: 30000)
            cfg.helloHoldMs = readInt(t, "helloHoldMs", cfg.helloHoldMs, min: 0, max: 30000)
            cfg.helloFadeMs = readInt(t, "helloFadeMs", cfg.helloFadeMs, min: 0, max: 30000)
            cfg.trailsOverlapMs = readInt(t, "trailsOverlapMs", cfg.trailsOverlapMs, min: 0, max: 30000)
            cfg.trailsInMs = readInt(t, "trailsInMs", cfg.trailsInMs, min: 0, max: 30000)
            cfg.starTraceMs = readInt(t, "starTraceMs", cfg.starTraceMs, min: 0, max: 30000)
            cfg.retractOverlapMs = readInt(t, "retractOverlapMs", cfg.retractOverlapMs, min: 0, max: 30000)
            cfg.starColorRetractMs = readInt(t, "starColorRetractMs", cfg.starColorRetractMs, min: 0, max: 30000)
            cfg.starHoldMinMs = readInt(t, "starHoldMs", cfg.starHoldMinMs, min: 0, max: 30000)
            cfg.exitMs = readInt(t, "exitFadeMs", cfg.exitMs, min: 50, max: 30000)
            cfg.skipFadeMs = readInt(t, "skipFadeMs", cfg.skipFadeMs, min: 0, max: 10000)
        }
    }

    private static func applyV2(_ cfg: inout SplashConfig, _ root: [String: Any]) {
        cfg.enabled = readBool(root, "enabled", cfg.enabled)
        cfg.coldStartOnly = readBool(root, "coldStartOnly", cfg.coldStartOnly)

        if let app = root["app"] as? [String: Any] {
            cfg.windowsExePath = readString(app, "windowsExePath", cfg.windowsExePath)
            let p = readString(app, "macAppPath", "")
            if !p.isEmpty { cfg.macAppPath = p }
            cfg.macBundleId = readString(app, "macBundleId", cfg.macBundleId)
        }

        if let win = root["window"] as? [String: Any] {
            cfg.windowMode = readEnum(win, "mode", cfg.windowMode, allowed: ["matchApp", "fullscreen"])
            cfg.defaultSizeRatio = readDouble(win, "defaultSizeRatio", cfg.defaultSizeRatio, min: 0.3, max: 1.0)
            cfg.cornerRadius = readCornerRadius(win, "cornerRadius", cfg.cornerRadius)
            cfg.alignCorrection = readBool(win, "alignCorrection", cfg.alignCorrection)
        }

        if let pb = root["playback"] as? [String: Any] {
            cfg.playMode = readEnum(pb, "playMode", cfg.playMode, allowed: ["auto", "full", "compact", "minimal"])
            cfg.fullPlaysBeforeCompact = readInt(pb, "fullPlaysBeforeCompact", cfg.fullPlaysBeforeCompact, min: 0, max: 1000)
            cfg.playbackRate = readDouble(pb, "playbackRate", cfg.playbackRate, min: 0.05, max: 10.0)
            cfg.respectReducedMotion = readBool(pb, "respectReducedMotion", cfg.respectReducedMotion)
        }

        if let rd = root["readiness"] as? [String: Any] {
            cfg.waitForApp = readBool(rd, "waitForApp", cfg.waitForApp)
            cfg.readySettleMs = readInt(rd, "readySettleMs", cfg.readySettleMs, min: 0, max: 5000)
            cfg.maxWaitForAppMs = readInt(rd, "maxWaitForAppMs", cfg.maxWaitForAppMs, min: 500, max: 60000)
            cfg.watchdogMs = readInt(rd, "watchdogMs", cfg.watchdogMs, min: 2000, max: 120000)
        }

        if let th = root["theme"] as? [String: Any] {
            cfg.exitTheme = readEnum(th, "exitTheme", cfg.exitTheme, allowed: ["auto", "light", "dark"])
            cfg.lightBloomColor = readHexColor(th, "lightBloomColor", cfg.lightBloomColor)
            cfg.darkBloomColor = readHexColor(th, "darkBloomColor", cfg.darkBloomColor)
        }

        if let t = root["timings"] as? [String: Any] {
            cfg.helloDrawMs = readInt(t, "helloDrawMs", cfg.helloDrawMs, min: 0, max: 30000)
            cfg.helloHoldMs = readInt(t, "helloHoldMs", cfg.helloHoldMs, min: 0, max: 30000)
            cfg.helloFadeMs = readInt(t, "helloFadeMs", cfg.helloFadeMs, min: 0, max: 30000)
            cfg.trailsOverlapMs = readInt(t, "trailsOverlapMs", cfg.trailsOverlapMs, min: 0, max: 30000)
            cfg.trailsInMs = readInt(t, "trailsInMs", cfg.trailsInMs, min: 0, max: 30000)
            cfg.starTraceMs = readInt(t, "starTraceMs", cfg.starTraceMs, min: 0, max: 30000)
            cfg.retractOverlapMs = readInt(t, "retractOverlapMs", cfg.retractOverlapMs, min: 0, max: 30000)
            cfg.starColorRetractMs = readInt(t, "starColorRetractMs", cfg.starColorRetractMs, min: 0, max: 30000)
            cfg.starHoldMinMs = readInt(t, "starHoldMinMs", cfg.starHoldMinMs, min: 0, max: 30000)
            cfg.breathPeriodMs = readInt(t, "breathPeriodMs", cfg.breathPeriodMs, min: 200, max: 10000)
            cfg.exitMs = readInt(t, "exitMs", cfg.exitMs, min: 50, max: 30000)
            cfg.skipFadeMs = readInt(t, "skipFadeMs", cfg.skipFadeMs, min: 0, max: 10000)
            cfg.minimalInMs = readInt(t, "minimalInMs", cfg.minimalInMs, min: 0, max: 10000)
            cfg.minimalOutMs = readInt(t, "minimalOutMs", cfg.minimalOutMs, min: 0, max: 10000)
        }

        if let dbg = root["debug"] as? [String: Any] {
            cfg.showPhaseOverlay = readBool(dbg, "showPhaseOverlay", cfg.showPhaseOverlay)
        }
    }

    func toDict() -> [String: Any] {
        return [
            "configVersion": 2,
            "enabled": enabled,
            "coldStartOnly": coldStartOnly,
            "app": [
                "windowsExePath": windowsExePath,
                "macAppPath": macAppPath,
                "macBundleId": macBundleId
            ],
            "window": [
                "mode": windowMode,
                "defaultSizeRatio": defaultSizeRatio,
                "cornerRadius": cornerRadius,
                "alignCorrection": alignCorrection
            ],
            "playback": [
                "playMode": playMode,
                "fullPlaysBeforeCompact": fullPlaysBeforeCompact,
                "playbackRate": playbackRate,
                "respectReducedMotion": respectReducedMotion
            ],
            "readiness": [
                "waitForApp": waitForApp,
                "readySettleMs": readySettleMs,
                "maxWaitForAppMs": maxWaitForAppMs,
                "watchdogMs": watchdogMs
            ],
            "theme": [
                "exitTheme": exitTheme,
                "lightBloomColor": lightBloomColor,
                "darkBloomColor": darkBloomColor
            ],
            "timings": [
                "helloDrawMs": helloDrawMs,
                "helloHoldMs": helloHoldMs,
                "helloFadeMs": helloFadeMs,
                "trailsOverlapMs": trailsOverlapMs,
                "trailsInMs": trailsInMs,
                "starTraceMs": starTraceMs,
                "retractOverlapMs": retractOverlapMs,
                "starColorRetractMs": starColorRetractMs,
                "starHoldMinMs": starHoldMinMs,
                "breathPeriodMs": breathPeriodMs,
                "exitMs": exitMs,
                "skipFadeMs": skipFadeMs,
                "minimalInMs": minimalInMs,
                "minimalOutMs": minimalOutMs
            ],
            "debug": [
                "showPhaseOverlay": showPhaseOverlay
            ]
        ]
    }

    static func save(_ cfg: SplashConfig, to url: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: cfg.toDict(), options: [.prettyPrinted, .sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return }
        try? writeFileAtomically(content: json + "\n", to: url)
    }

    func serializeForJsInjection(
        version: String,
        reducedMotion: Bool,
        resolvedTheme: String,
        resolvedPlayMode: String,
        modeExplicit: Bool,
        previewMode: Bool
    ) -> String {
        var dict = toDict()
        dict["version"] = version
        dict["reducedMotion"] = reducedMotion
        dict["resolvedTheme"] = resolvedTheme
        dict["resolvedPlayMode"] = resolvedPlayMode
        dict["modeExplicit"] = modeExplicit
        dict["previewMode"] = previewMode
        dict["playbackRate"] = playbackRate

        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: []),
              let raw = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return raw
            .replacingOccurrences(of: "</", with: "<\\/")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    private static func readBool(_ dict: [String: Any], _ key: String, _ def: Bool) -> Bool {
        guard let v = dict[key] else { return def }
        if let b = v as? Bool { return b }
        SplashLogger.shared.warn("Config field '\(key)' invalid boolean; using default \(def).")
        return def
    }

    private static func readString(_ dict: [String: Any], _ key: String, _ def: String) -> String {
        guard let v = dict[key] else { return def }
        if let s = v as? String { return s }
        SplashLogger.shared.warn("Config field '\(key)' invalid string; using default.")
        return def
    }

    private static func readEnum(_ dict: [String: Any], _ key: String, _ def: String, allowed: [String]) -> String {
        guard let v = dict[key] else { return def }
        guard let s = v as? String else { return def }
        for item in allowed where item.caseInsensitiveCompare(s) == .orderedSame {
            return item
        }
        SplashLogger.shared.warn("Config field '\(key)' invalid value '\(s)'; using default '\(def)'.")
        return def
    }

    private static func readCornerRadius(_ dict: [String: Any], _ key: String, _ def: String) -> String {
        guard let v = dict[key] else { return def }
        if let s = v as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.caseInsensitiveCompare("auto") == .orderedSame { return "auto" }
            if let n = Int(trimmed), n >= 0, n <= 64 { return "\(n)" }
        } else if let num = v as? NSNumber {
            let n = num.intValue
            if n >= 0 && n <= 64 { return "\(n)" }
        }
        SplashLogger.shared.warn("Config field '\(key)' invalid cornerRadius; using default '\(def)'.")
        return def
    }

    private static func readHexColor(_ dict: [String: Any], _ key: String, _ def: String) -> String {
        guard let s = dict[key] as? String else { return def }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count == 7, trimmed.hasPrefix("#"), Int(trimmed.dropFirst(), radix: 16) != nil {
            return trimmed
        }
        SplashLogger.shared.warn("Config field '\(key)' invalid hex color '\(trimmed)'; using default '\(def)'.")
        return def
    }

    private static func readInt(_ dict: [String: Any], _ key: String, _ def: Int, min lo: Int, max hi: Int) -> Int {
        guard let v = dict[key] else { return def }
        guard let n = v as? NSNumber else {
            SplashLogger.shared.warn("Config field '\(key)' invalid integer; using default \(def).")
            return def
        }
        let val = n.intValue
        if val < lo || val > hi {
            SplashLogger.shared.warn("Config field '\(key)'=\(val) out of range [\(lo),\(hi)]; using default \(def).")
            return def
        }
        return val
    }

    private static func readDouble(_ dict: [String: Any], _ key: String, _ def: Double, min lo: Double, max hi: Double) -> Double {
        guard let v = dict[key] else { return def }
        guard let n = v as? NSNumber else {
            SplashLogger.shared.warn("Config field '\(key)' invalid number; using default \(def).")
            return def
        }
        let val = n.doubleValue
        if !val.isFinite || val < lo || val > hi {
            SplashLogger.shared.warn("Config field '\(key)'=\(val) out of range [\(lo),\(hi)]; using default \(def).")
            return def
        }
        return val
    }
}
