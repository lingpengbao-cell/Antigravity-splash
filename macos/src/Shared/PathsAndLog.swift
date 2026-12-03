import Foundation

enum SplashPaths {
    static let dataDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AntigravitySplash", isDirectory: true)
    }()

    static let logsDir: URL = dataDir.appendingPathComponent("logs", isDirectory: true)
    static let lastRunLogURL: URL = logsDir.appendingPathComponent("last-run.log")
    static let mcpLogURL: URL = logsDir.appendingPathComponent("mcp.log")
    static let agentLogURL: URL = logsDir.appendingPathComponent("agent.log")
    static let runsJsonlURL: URL = logsDir.appendingPathComponent("runs.jsonl")
    static let userConfigURL: URL = dataDir.appendingPathComponent("splash-config.json")
    static let configLockURL: URL = dataDir.appendingPathComponent(".config.lock")
    static let splashLockURL: URL = dataDir.appendingPathComponent(".splash.lock")
    static let stateURL: URL = dataDir.appendingPathComponent("state.json")
    static let installInfoURL: URL = dataDir.appendingPathComponent("install-info.json")
    static let userAnimationsDir: URL = dataDir.appendingPathComponent("animations", isDirectory: true)
    static let lintCacheURL: URL = userAnimationsDir.appendingPathComponent(".lint-cache.json")
    static let diagnosticsDir: URL = dataDir.appendingPathComponent("diagnostics", isDirectory: true)

    static let launchAgentLabel: String = "local.antigravity.splash-agent"
    static let launchAgentPlistURL: URL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")

    static let antigravityUserDataDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Antigravity", isDirectory: true)
    }()

    static let pluginDir: URL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".gemini/config/plugins/antigravity-splash", isDirectory: true)

    static let resourceDir: URL = {
        if let res = Bundle.main.resourceURL,
           FileManager.default.fileExists(atPath: res.appendingPathComponent("assets").path) {
            return res
        }
        // Fallback when running AntigravitySplashMcp directly inside Contents/MacOS/
        let exeURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let contentsDir = exeURL.deletingLastPathComponent().deletingLastPathComponent()
        let resCandidate = contentsDir.appendingPathComponent("Resources", isDirectory: true)
        if FileManager.default.fileExists(atPath: resCandidate.appendingPathComponent("assets").path) {
            return resCandidate
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    }()

    static var launcherExeURL: URL {
        let exeURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        return exeURL.deletingLastPathComponent().appendingPathComponent("AntigravitySplash")
    }

    static var assetsDir: URL { resourceDir.appendingPathComponent("assets", isDirectory: true) }
    static var runtimeAssetsDir: URL { assetsDir.appendingPathComponent("runtime", isDirectory: true) }
    static var builtInAnimationsDir: URL { assetsDir.appendingPathComponent("animations", isDirectory: true) }
    static var schemaURL: URL { resourceDir.appendingPathComponent("config.schema.json") }
    static var guideURL: URL { resourceDir.appendingPathComponent("docs/ANIMATION-GUIDE.md") }

    static var uiHtmlURL: URL {
        if let env = ProcessInfo.processInfo.environment["AG_SPLASH_UI_HTML"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }
        return resourceDir.appendingPathComponent("ui/manager.html")
    }

    static var defaultConfigURL: URL {
        let p = resourceDir.appendingPathComponent("splash-config.default.json")
        if FileManager.default.fileExists(atPath: p.path) { return p }
        return resourceDir.appendingPathComponent("splash-config.json")
    }

    static var appVersion: String {
        if let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, !v.isEmpty {
            return v
        }
        let verFile = resourceDir.appendingPathComponent("VERSION")
        if let s = try? String(contentsOf: verFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        return "3.0.2"
    }
}

final class SplashLogger {
    static let shared = SplashLogger()
    private let queue = DispatchQueue(label: "local.antigravity.splash.log")
    private var logURL: URL = SplashPaths.lastRunLogURL
    private var mirrorStderr: Bool = false
    private var maxBytes: Int = 0
    private let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    func initLog() {
        queue.sync {
            logURL = SplashPaths.lastRunLogURL
            mirrorStderr = false
            maxBytes = 0
            try? FileManager.default.createDirectory(at: SplashPaths.logsDir, withIntermediateDirectories: true)
            let header = "=== AntigravitySplash v\(SplashPaths.appVersion) \(timeFmt.string(from: Date())) ===\n"
            try? header.write(to: logURL, atomically: true, encoding: .utf8)
        }
    }

    func initMcp() {
        queue.sync {
            logURL = SplashPaths.mcpLogURL
            mirrorStderr = true
            maxBytes = 1024 * 1024
            try? FileManager.default.createDirectory(at: SplashPaths.logsDir, withIntermediateDirectories: true)
            writeLocked("INFO", "=== AntigravitySplashMcp v\(SplashPaths.appVersion) started ===")
        }
    }

    func initAgent() {
        queue.sync {
            logURL = SplashPaths.agentLogURL
            mirrorStderr = false
            maxBytes = 1024 * 1024
            try? FileManager.default.createDirectory(at: SplashPaths.logsDir, withIntermediateDirectories: true)
            writeLocked("INFO", "=== AntigravitySplashAgent v\(SplashPaths.appVersion) started (pid=\(ProcessInfo.processInfo.processIdentifier)) ===")
        }
    }

    func info(_ msg: String) { queue.sync { writeLocked("INFO", msg) } }
    func warn(_ msg: String) { queue.sync { writeLocked("WARN", msg) } }
    func error(_ msg: String) { queue.sync { writeLocked("ERROR", msg) } }

    private func writeLocked(_ level: String, _ msg: String) {
        let line = "\(timeFmt.string(from: Date())) [\(level)] \(msg)\n"
        if mirrorStderr, let data = line.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
        try? FileManager.default.createDirectory(at: SplashPaths.logsDir, withIntermediateDirectories: true)
        if maxBytes > 0, let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
           let sz = attrs[.size] as? Int, sz > maxBytes,
           let raw = try? Data(contentsOf: logURL) {
            let keep = maxBytes * 3 / 4
            let tail = raw.suffix(keep)
            try? tail.write(to: logURL, options: .atomic)
        }
        guard let data = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: logURL.path),
           let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL, options: .atomic)
        }
    }
}

func writeFileAtomically(content: String, to url: URL) throws {
    let dir = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp.\(ProcessInfo.processInfo.processIdentifier).\(UUID().uuidString.prefix(6))")
    guard let data = content.data(using: .utf8) else { return }
    try data.write(to: tmp, options: .atomic)
    if FileManager.default.fileExists(atPath: url.path) {
        _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
    } else {
        try FileManager.default.moveItem(at: tmp, to: url)
    }
}
