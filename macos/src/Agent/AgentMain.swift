import Cocoa
import Foundation

final class SplashAgentDelegate: NSObject, NSApplicationDelegate {
    private static let selfLauncherBundleId = "local.antigravity.splash-launcher"
    private var trackedPids: Set<pid_t> = []
    private var lastTriggerTime: Date = .distantPast
    private let debounceSeconds: TimeInterval = 2.5

    func applicationDidFinishLaunching(_ notification: Notification) {
        let cfg = SplashConfig.loadOrBootstrap()
        let bid = resolveTargetBundleId(config: cfg)
        for app in NSWorkspace.shared.runningApplications {
            if isTargetApp(app, config: cfg, targetBundleId: bid) {
                trackedPids.insert(app.processIdentifier)
            }
        }
        SplashLogger.shared.info("Agent ready. targetBundleId=\(bid.isEmpty ? "(by-path)" : bid) initialRunningPids=\(Array(trackedPids))")

        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(
            self,
            selector: #selector(handleAppLaunch(_:)),
            name: NSWorkspace.willLaunchApplicationNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleAppLaunch(_:)),
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleAppTerminate(_:)),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )
    }

    @objc private func handleAppLaunch(_ notification: Notification) {
        let observedNs = DispatchTime.now().uptimeNanoseconds
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }
        let pid = app.processIdentifier
        if pid <= 0 || pid == ProcessInfo.processInfo.processIdentifier { return }

        let cfg = SplashConfig.loadOrBootstrap()
        let targetBid = resolveTargetBundleId(config: cfg)
        guard isTargetApp(app, config: cfg, targetBundleId: targetBid) else { return }

        if trackedPids.contains(pid) {
            return
        }

        let otherRunning = hasOtherRunningTarget(excludingPid: pid, config: cfg, targetBundleId: targetBid)
        trackedPids.insert(pid)

        let eventName = notification.name.rawValue
        guard cfg.enabled else {
            SplashLogger.shared.info("Ignored \(eventName) pid=\(pid): splash disabled in config.")
            return
        }

        if cfg.coldStartOnly && otherRunning {
            SplashLogger.shared.info("Ignored \(eventName) pid=\(pid): coldStartOnly=true and another instance is running.")
            return
        }

        let now = Date()
        if now.timeIntervalSince(lastTriggerTime) < debounceSeconds {
            SplashLogger.shared.info("Ignored \(eventName) pid=\(pid): within debounce window.")
            return
        }

        if isLauncherAlreadyRunning() {
            SplashLogger.shared.info("Ignored \(eventName) pid=\(pid): AntigravitySplash is already running.")
            return
        }

        lastTriggerTime = now
        spawnSplash(targetPid: pid, eventName: eventName, observedNs: observedNs)
    }

    @objc private func handleAppTerminate(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }
        let pid = app.processIdentifier
        if trackedPids.remove(pid) != nil {
            SplashLogger.shared.info("Target terminated: pid=\(pid) remainingTracked=\(Array(trackedPids))")
        }
    }

    private func spawnSplash(targetPid: pid_t, eventName: String, observedNs: UInt64) {
        let launcherURL = SplashPaths.launcherExeURL
        guard FileManager.default.isExecutableFile(atPath: launcherURL.path) else {
            SplashLogger.shared.error("Launcher executable not found at \(launcherURL.path)")
            return
        }
        let task = Process()
        task.executableURL = launcherURL
        task.arguments = ["--from-agent", "--target-pid", "\(targetPid)", "--host-observed-ns", String(observedNs)]
        do {
            try task.run()
            SplashLogger.shared.info("Triggered splash on \(eventName) for pid=\(targetPid) -> splashPid=\(task.processIdentifier)")
        } catch {
            SplashLogger.shared.error("Failed to spawn splash: \(error.localizedDescription)")
        }
    }

    private func resolveTargetBundleId(config: SplashConfig) -> String {
        let configured = config.macBundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !configured.isEmpty { return configured }
        let plistURL = URL(fileURLWithPath: config.macAppPath.isEmpty ? "/Applications/Antigravity.app" : config.macAppPath).appendingPathComponent("Contents/Info.plist")
        if let data = try? Data(contentsOf: plistURL),
           let plist = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
           let bid = plist["CFBundleIdentifier"] as? String,
           !bid.isEmpty {
            return bid
        }
        return ""
    }

    private func isTargetApp(_ app: NSRunningApplication, config: SplashConfig, targetBundleId: String) -> Bool {
        let bid = app.bundleIdentifier ?? ""
        if bid == Self.selfLauncherBundleId { return false }
        if !targetBundleId.isEmpty {
            return bid.caseInsensitiveCompare(targetBundleId) == .orderedSame
        }
        let targetPath = URL(fileURLWithPath: config.macAppPath).standardizedFileURL.path
        if let url = app.bundleURL?.standardizedFileURL.path, url == targetPath {
            return true
        }
        let name = app.localizedName ?? ""
        return name.caseInsensitiveCompare("Antigravity") == .orderedSame
    }

    private func hasOtherRunningTarget(excludingPid: pid_t, config: SplashConfig, targetBundleId: String) -> Bool {
        for app in NSWorkspace.shared.runningApplications {
            if app.processIdentifier == excludingPid { continue }
            if app.isTerminated { continue }
            if isTargetApp(app, config: config, targetBundleId: targetBundleId) {
                return true
            }
        }
        return false
    }

    private func isLauncherAlreadyRunning() -> Bool {
        let myPid = ProcessInfo.processInfo.processIdentifier
        for app in NSWorkspace.shared.runningApplications {
            if app.isTerminated || app.processIdentifier == myPid { continue }
            if app.executableURL?.lastPathComponent == "AntigravitySplash" {
                return true
            }
        }
        return false
    }
}

@main
struct SplashAgentMain {
    static func main() {
        SplashLogger.shared.initAgent()
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let delegate = SplashAgentDelegate()
        app.delegate = delegate
        app.run()
    }
}
