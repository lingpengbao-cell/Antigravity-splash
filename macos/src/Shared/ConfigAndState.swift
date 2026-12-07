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
    var macAppPath: String = ""
    var macBundleId: String = ""

    var windowMode: String = "matchApp"
    var defaultSizeRatio: Double = 0.8
    var cornerRadius: String = "auto"
    var alignCorrection: Bool = true

    var playMode: String = "full"
    var fullPlaysBeforeCompact: Int = 3
    var playbackRate: Double = 1.0
    var respectReducedMotion: Bool = false

    var waitForApp: Bool = true
    var readySettleMs: Int = 250
    var maxWaitForAppMs: Int = 8000
    var watchdogMs: Int = 15000
    var firstFrameTimeoutMs: Int = 1500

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
        do {
            let root = try readCurrent()
            if root.version == 3 && root.exists { return effective(root.values) }
            return try withFileLock(SplashPaths.configLockURL) {
                let latest = try readCurrent()
                if latest.version < 3 || !latest.exists {
                    try commit(latest.values, previousVersion: latest.version)
                }
                return effective(latest.values)
            }
        } catch {
            SplashLogger.shared.warn("Config load or migration failed: \(error.localizedDescription)")
            return (try? readCurrent()).map { effective($0.values) } ?? SplashConfig()
        }
    }

    private static func readCurrent() throws -> (values: [String: Any], version: Int, exists: Bool) {
        let data: Data
        do {
            data = try Data(contentsOf: SplashPaths.userConfigURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return (defaults(), 3, false)
        }
        let config = try decodeConfiguration(data)
        return (config.values, config.version, true)
    }

    private static func decodeConfiguration(_ data: Data) throws -> (values: [String: Any], version: Int) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let version = (root["configVersion"] as? NSNumber)?.intValue ?? 1
        if version > 3 { throw CocoaError(.fileReadUnknown) }
        if version < 2 { return (convertV2ToV3(convertV1ToV2(root)), version) }
        if version == 2 { return (convertV2ToV3(root), version) }
        return (root, version)
    }

    static func importBundledConfiguration(from url: URL) throws {
        try withFileLock(SplashPaths.configLockURL) {
            guard !FileManager.default.fileExists(atPath: SplashPaths.userConfigURL.path) else { return }
            let original = try Data(contentsOf: url)
            let config = try decodeConfiguration(original)
            try commit(config.values, previousVersion: config.version, bundledOriginal: original)
        }
    }

    static func defaults() -> [String: Any] {
        if let data = try? Data(contentsOf: SplashPaths.defaultConfigURL),
           let values = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return values
        }
        return SplashConfig().toDict()
    }

    private static func effective(_ values: [String: Any]) -> SplashConfig {
        var cfg = SplashConfig()
        if let schema = loadSchema() {
            var warnings: [String] = []
            cfg.applyDict(SchemaValidator.mergeAndSanitize(schema: schema, userValues: values, warnings: &warnings))

        } else {
            cfg.applyDict(values)
        }
        return cfg
    }

    private static func commit(_ values: [String: Any], previousVersion: Int, section: String? = nil,
                               bundledOriginal: Data? = nil) throws {
        let url = SplashPaths.userConfigURL
        let original: Data?
        do { original = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { original = bundledOriginal }
        let data: Data
        if let original = original, previousVersion == 3, let section = section, let value = values[section] {
            let replacement = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
            data = Data(try replacingSection(section, in: String(decoding: original, as: UTF8.self),
                                             with: String(decoding: replacement, as: UTF8.self)).utf8)
        } else {
            data = try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys]) + Data([10])
        }
        try writeDataAtomically(data, to: url) {
            if let old = original {
                if previousVersion < 3 {
                    let suffix = previousVersion < 2 ? ".v1.bak" : ".v2.bak"
                    let legacy = URL(fileURLWithPath: url.path + suffix)
                    if !FileManager.default.fileExists(atPath: legacy.path) { try writeDataAtomically(old, to: legacy) }
                }
                try writeDataAtomically(old, to: URL(fileURLWithPath: url.path + ".bak"))
            }
        }
    }

    // The input has already parsed as JSON. Locate the top-level value without re-encoding its siblings.
    private static func replacingSection(_ section: String, in json: String, with replacement: String) throws -> String {
        let source = json as NSString
        let tokenizer = try NSRegularExpression(pattern: #""(?:[^"\\]|\\.)*"|[{}\[\]:,]|[^\s{}\[\]:,"]+"#)
        let tokens = tokenizer.matches(in: json, range: NSRange(location: 0, length: source.length))
        var depth = 0, close: Int?, start: Int?, end: Int?
        var pendingStart: Int?, pendingEnd: Int?
        var hasProperty = false
        for (index, match) in tokens.enumerated() {
            let token = source.substring(with: match.range)
            if depth == 1 && (token == "," || token == "}") {
                if let found = pendingStart, let finish = pendingEnd { start = found; end = finish }
                pendingStart = nil
                pendingEnd = nil
                if token == "}" { close = match.range.location }
            }
            if pendingStart != nil { pendingEnd = NSMaxRange(match.range) }
            if depth == 1 && token.hasPrefix("\"") && index + 2 < tokens.count &&
               source.substring(with: tokens[index + 1].range) == ":" {
                hasProperty = true
                if let name = try? JSONSerialization.jsonObject(with: Data(token.utf8), options: .fragmentsAllowed) as? String,
                   name == section { pendingStart = tokens[index + 2].range.location }
            }
            if token == "{" || token == "[" { depth += 1 }
            if token == "}" || token == "]" { depth -= 1 }
        }
        if let start = start, let end = end {
            return source.replacingCharacters(in: NSRange(location: start, length: end - start), with: replacement)
        }
        guard let close = close else { throw CocoaError(.fileReadCorruptFile) }
        let insertion = (hasProperty ? "," : "") + "\"\(section)\": " + replacement
        return source.replacingCharacters(in: NSRange(location: close, length: 0), with: insertion)
    }

    private static func convertV1ToV2(_ v1: [String: Any]) -> [String: Any] {
        var v2: [String: Any] = [
            "configVersion": 2,
            "enabled": (v1["enabled"] as? Bool) ?? true,
            "coldStartOnly": (v1["coldStartOnly"] as? Bool) ?? true,
            "app": ["windowsExePath": (v1["antigravityExePath"] as? String) ?? "", "macAppPath": (v1["antigravityAppPath"] as? String) ?? "", "macBundleId": ""],
            "playback": ["playMode": "full", "fullPlaysBeforeCompact": 3, "playbackRate": (v1["playbackRate"] as? Double) ?? 1.0, "respectReducedMotion": false],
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
            if let i = (r["firstFrameTimeoutMs"] as? NSNumber)?.intValue { firstFrameTimeoutMs = min(5000, max(500, i)) }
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
            "readiness": ["waitForApp": waitForApp, "readySettleMs": readySettleMs, "maxWaitForAppMs": maxWaitForAppMs, "watchdogMs": watchdogMs, "firstFrameTimeoutMs": firstFrameTimeoutMs],
            "theme": ["exitTheme": exitTheme, "lightBloomColor": lightBloomColor, "darkBloomColor": darkBloomColor],
            "animation": ["selection": animSelection, "active": animActive, "pool": animPool, "overrides": animOverrides],
            "runtimeTimings": ["skipFadeMs": skipFadeMs, "minimalInMs": minimalInMs, "minimalOutMs": minimalOutMs, "breathPeriodMs": breathPeriodMs],
            "stats": ["maxRuns": maxRuns],
            "debug": ["showPhaseOverlay": showPhaseOverlay]
        ]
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

    typealias WriteResult = (ok: Bool, config: [String: Any], errors: [[String: Any]])

    private static func transaction(dryRun: Bool = false, allowCorrupt: Bool = false, section: String? = nil,
                                    _ change: @escaping ([String: Any]) -> WriteResult) -> WriteResult {
        let operation = {
            let previous: (values: [String: Any], version: Int, exists: Bool)
            do {
                previous = try readCurrent()
            } catch where allowCorrupt {
                previous = (defaults(), 3, true)
            }
            let result = change(previous.values)
            if result.ok && !dryRun { try commit(result.config, previousVersion: previous.version, section: section) }
            return result
        }
        do {
            return try dryRun ? operation() : withFileLock(SplashPaths.configLockURL, operation)
        } catch {
            let code = (error as? FileLockError)?.rawValue ?? "CONFIG_IO_ERROR"
            return (false, [:], [["path": "", "code": code, "message": error.localizedDescription]])
        }
    }

    static func updateWithPatch(_ patch: [String: Any], dryRun: Bool) -> WriteResult {
        transaction(dryRun: dryRun) { values in
            let current = effective(values).toDict()
            var merged = applyMergePatch(target: current, patch: patch) as? [String: Any] ?? current
            merged["configVersion"] = 3
            if let schema = loadSchema() {
                let errors = SchemaValidator.validate(schema: schema, value: merged)
                if !errors.isEmpty { return (false, current, errors.map { $0.toDict() }) }
            }
            return (true, effective(merged).toDict(), [])
        }
    }

    static func resetSection(_ section: String) -> WriteResult {
        let def = defaults()
        guard section == "all" || def[section] is [String: Any] else {
            return (false, [:], [["path": section, "code": "INVALID_SECTION", "message": "Specify a configuration section or all."]])
        }
        return transaction(allowCorrupt: section == "all", section: section == "all" ? nil : section) { current in
            if section == "all" { return (true, def, []) }
            var next = current
            next[section] = def[section]
            return (true, next, [])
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

struct QuarantineEntry: Codable {
    var version: String
    var digest: String
    var consecutiveFailures: Int
    var quarantined: Bool
    var lastReason: String
    var updatedAt: String
}

struct StateData {
    var quarantine: [String: QuarantineEntry] = [:]

    func matchingFailure(_ animation: AnimationInfo, digest: String) -> QuarantineEntry? {
        guard let entry = quarantine[animation.id], entry.version == animation.version, entry.digest == digest else { return nil }
        return entry
    }

    mutating func recordFailure(_ animation: AnimationInfo, digest: String, reason: String) {
        let failures = min(2, (matchingFailure(animation, digest: digest)?.consecutiveFailures ?? 0) + 1)
        quarantine[animation.id] = QuarantineEntry(version: animation.version, digest: digest,
            consecutiveFailures: failures, quarantined: failures >= 2, lastReason: reason,
            updatedAt: ISO8601DateFormatter().string(from: Date()))
    }

    mutating func clearFailure(_ animation: AnimationInfo, digest: String) {
        if matchingFailure(animation, digest: digest) != nil { quarantine.removeValue(forKey: animation.id) }
    }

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
    var hostLaunchMs = -1
    var webviewReadyMs = -1
    var firstFrameMs = -1
    var clickThroughMs = -1

    func toDict() -> [String: Any] {
        return [
            "ts": ts, "version": version, "animationId": animationId,
            "fallback": fallback, "fallbackReason": fallbackReason,
            "mode": mode, "theme": theme, "windowMode": windowMode,
            "appReadyMs": appReadyMs, "exitReason": exitReason,
            "durationMs": durationMs, "avgFrameMs": avgFrameMs, "maxFrameMs": maxFrameMs,
            "hostLaunchMs": hostLaunchMs, "webviewReadyMs": webviewReadyMs,
            "firstFrameMs": firstFrameMs, "clickThroughMs": clickThroughMs
        ]
    }
}

enum StateStore {
    static func load() -> StateData {
        var st = StateData()
        guard let data = try? Data(contentsOf: SplashPaths.stateURL),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return st }
        if let entries = d["quarantine"] as? [String: Any] {
            for (id, entry) in entries {
                if let data = try? JSONSerialization.data(withJSONObject: entry, options: .fragmentsAllowed),
                   let record = try? JSONDecoder().decode(QuarantineEntry.self, from: data) {
                    st.quarantine[id] = record
                }
            }
        }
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

    private static let lockURL = SplashPaths.dataDir.appendingPathComponent(".state.lock")

    static func update(_ change: (inout StateData) -> Void) throws {
        try withFileLock(lockURL) {
            var latest = load()
            change(&latest)
            try save(latest)
        }
    }

    private static func save(_ st: StateData) throws {
        let b = st.lastWindowBounds ?? WindowBounds()
        let root: [String: Any] = [
            "quarantine": try JSONSerialization.jsonObject(with: JSONEncoder().encode(st.quarantine)),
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
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try writeDataAtomically(data + Data([10]), to: SplashPaths.stateURL)
    }

    static func appendRunRecord(_ rec: RunRecord, maxRuns: Int = 200) {
        do {
            try withFileLock(lockURL) {
                let cap = max(20, min(1000, maxRuns))
                let data = try JSONSerialization.data(withJSONObject: rec.toDict())
                let raw: String
                do { raw = try String(contentsOf: SplashPaths.runsJsonlURL, encoding: .utf8) }
                catch let error as CocoaError where error.code == .fileReadNoSuchFile { raw = "" }
                var lines = raw.split(whereSeparator: \.isNewline).filter {
                    (try? JSONSerialization.jsonObject(with: Data($0.utf8))) is [String: Any]
                }.map(String.init)
                lines.append(String(decoding: data, as: UTF8.self))
                try writeFileAtomically(content: lines.suffix(cap).joined(separator: "\n") + "\n", to: SplashPaths.runsJsonlURL)
            }
        } catch {
            SplashLogger.shared.warn("Could not append run record: \(error.localizedDescription)")
        }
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
                maxFrameMs: (d["maxFrameMs"] as? NSNumber)?.doubleValue ?? 0,
                hostLaunchMs: d["hostLaunchMs"] as? Int ?? -1, webviewReadyMs: d["webviewReadyMs"] as? Int ?? -1,
                firstFrameMs: d["firstFrameMs"] as? Int ?? -1, clickThroughMs: d["clickThroughMs"] as? Int ?? -1
            ))
        }
        return limit > 0 && out.count > limit ? Array(out.suffix(limit)) : out
    }
}
