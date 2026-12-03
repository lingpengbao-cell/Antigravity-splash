import Foundation

enum SplashPaths {
    static let dataDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AntigravitySplash", isDirectory: true)
    }()

    static let logsDir: URL = dataDir.appendingPathComponent("logs", isDirectory: true)
    static let lastRunLogURL: URL = logsDir.appendingPathComponent("last-run.log")
    static let runsJsonlURL: URL = logsDir.appendingPathComponent("runs.jsonl")
    static let userConfigURL: URL = dataDir.appendingPathComponent("splash-config.json")
    static let stateURL: URL = dataDir.appendingPathComponent("state.json")

    static let antigravityUserDataDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Antigravity", isDirectory: true)
    }()

    static let resourceDir: URL = {
        Bundle.main.resourceURL ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }()

    static var defaultConfigURL: URL {
        let p = resourceDir.appendingPathComponent("splash-config.default.json")
        if FileManager.default.fileExists(atPath: p.path) { return p }
        return resourceDir.appendingPathComponent("splash-config.json")
    }

    static var legacyBundleConfigURL: URL {
        resourceDir.appendingPathComponent("splash-config.json")
    }

    static var htmlURL: URL {
        let p = resourceDir.appendingPathComponent("assets/splash.html")
        if FileManager.default.fileExists(atPath: p.path) { return p }
        return resourceDir.appendingPathComponent("splash.html")
    }

    static var appVersion: String {
        if let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, !v.isEmpty {
            return v
        }
        let verFile = resourceDir.appendingPathComponent("VERSION")
        if let s = try? String(contentsOf: verFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        return "2.0.0"
    }
}

final class SplashLogger {
    static let shared = SplashLogger()
    private let queue = DispatchQueue(label: "local.antigravity.splash.log")
    private let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
    private let headerFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    func initLog() {
        queue.sync {
            try? FileManager.default.createDirectory(at: SplashPaths.logsDir, withIntermediateDirectories: true)
            let header = "=== AntigravitySplash v\(SplashPaths.appVersion) \(headerFmt.string(from: Date())) ===\n"
            try? header.write(to: SplashPaths.lastRunLogURL, atomically: true, encoding: .utf8)
        }
    }

    func info(_ msg: String) { write("INFO", msg) }
    func warn(_ msg: String) { write("WARN", msg) }
    func error(_ msg: String) { write("ERROR", msg) }

    private func write(_ level: String, _ msg: String) {
        queue.sync {
            try? FileManager.default.createDirectory(at: SplashPaths.logsDir, withIntermediateDirectories: true)
            let line = "\(timeFmt.string(from: Date())) [\(level)] \(msg)\n"
            guard let data = line.data(using: .utf8) else { return }
            if FileManager.default.fileExists(atPath: SplashPaths.lastRunLogURL.path),
               let handle = try? FileHandle(forWritingTo: SplashPaths.lastRunLogURL) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: SplashPaths.lastRunLogURL, options: .atomic)
            }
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
