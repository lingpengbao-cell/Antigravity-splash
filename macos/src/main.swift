import Cocoa
import QuartzCore
import WebKit

struct CliOptions {
    var previewMode: Bool = false
    var forceSplash: Bool = false
    var debugOverlay: Bool = false
    var rateOverride: Double? = nil
    var modeOverride: String? = nil
    var themeOverride: String? = nil
    var windowModeOverride: String? = nil
    var simulateReadyMs: Int? = nil
    var forwardArgs: [String] = []
}

final class SplashWindow: NSWindow {
    var onSkipRequested: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func keyDown(with event: NSEvent) {
        // Esc (53) or Space (49)
        if event.keyCode == 53 || event.keyCode == 49 {
            onSkipRequested?()
            return
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        onSkipRequested?()
        super.mouseDown(with: event)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler {
    private let cli: CliOptions
    private var config: SplashConfig
    private var state: StateData
    private let startTime: Date
    private let targetBundleId: String

    private var resolvedTheme: String = "light"
    private var resolvedPlayMode: String = "full"

    private var window: SplashWindow?
    private var containerView: NSView?
    private var webView: WKWebView?

    private var watchdogTimer: Timer?
    private var watchdogGraceTimer: Timer?
    private var maxWaitTimer: Timer?
    private var readinessTimer: Timer?
    private var simulateReadyTimer: Timer?

    private var outgoingQueue: [String] = []
    private var jsReady: Bool = false
    private var appReadySent: Bool = false
    private var forceExitSent: Bool = false
    private var fadeStarted: Bool = false
    private var finished: Bool = false

    private var candidateWinNum: Int? = nil
    private var candidateOwnerPID: pid_t = 0
    private var candidateFirstSeen: Date? = nil
    private var readyWindow: DetectedMacWindow? = nil

    private var exitReason: String = "completed"
    private var appReadyMs: Int = -1
    private var shouldIncrementPlayCount: Bool = false

    init(cli: CliOptions, config: SplashConfig, state: StateData, startTime: Date) {
        self.cli = cli
        self.config = config
        self.state = state
        self.startTime = startTime
        self.targetBundleId = MacAppLocator.resolveTargetBundleId(config: config)
        super.init()
    }

    private var elapsedMs: Int {
        Int(Date().timeIntervalSince(startTime) * 1000.0)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let alreadyRunning = !cli.previewMode && MacAppLocator.isAntigravityRunning(config: config)
        let shouldPlay = cli.previewMode || cli.forceSplash || (config.enabled && (!config.coldStartOnly || !alreadyRunning))

        SplashLogger.shared.info(
            "Startup: preview=\(cli.previewMode) force=\(cli.forceSplash) enabled=\(config.enabled) " +
            "coldStartOnly=\(config.coldStartOnly) alreadyRunning=\(alreadyRunning) shouldPlay=\(shouldPlay) bundleId='\(targetBundleId)'"
        )

        if !cli.previewMode {
            launchAntigravity()
        }

        // Prevent duplicate splash playback on rapid double-click (A5)
        if !cli.previewMode {
            let myPid = ProcessInfo.processInfo.processIdentifier
            let otherLauncher = NSWorkspace.shared.runningApplications.contains { app in
                app.processIdentifier != myPid && app.bundleIdentifier == "local.antigravity.splash-launcher"
            }
            if otherLauncher {
                SplashLogger.shared.info("Another splash instance is already active; exiting quietly.")
                NSApp.terminate(nil)
                return
            }
        }

        let htmlURL = SplashPaths.htmlURL
        guard shouldPlay, FileManager.default.fileExists(atPath: htmlURL.path) else {
            if shouldPlay {
                SplashLogger.shared.error("Splash HTML missing at: \(htmlURL.path)")
            }
            NSApp.terminate(nil)
            return
        }

        let reducedMotion = MacThemeProbe.detectReducedMotion()
        resolvedTheme = MacThemeProbe.resolveExitTheme(config.exitTheme)
        resolvedPlayMode = resolvePlayMode(reducedMotion: reducedMotion)
        let placement = MacAppLocator.resolveInitialPlacement(config: config, state: state)

        SplashLogger.shared.info(
            "Resolved runtime: mode=\(resolvedPlayMode) theme=\(resolvedTheme) windowMode=\(config.windowMode) " +
            "reducedMotion=\(reducedMotion) rate=\(config.playbackRate) playCount=\(state.playCount)"
        )

        showSplashWindow(htmlURL: htmlURL, placement: placement, reducedMotion: reducedMotion)
    }

    private func resolvePlayMode(reducedMotion: Bool) -> String {
        if let override = cli.modeOverride, !override.isEmpty {
            return override
        }
        if config.respectReducedMotion && reducedMotion {
            return "minimal"
        }
        let configured = config.playMode.lowercased()
        if configured == "full" || configured == "compact" || configured == "minimal" {
            return configured
        }
        return state.playCount < config.fullPlaysBeforeCompact ? "full" : "compact"
    }

    private func launchAntigravity() {
        let appURL = URL(fileURLWithPath: config.macAppPath)
        if FileManager.default.fileExists(atPath: appURL.path) {
            let openCfg = NSWorkspace.OpenConfiguration()
            openCfg.activates = false
            openCfg.arguments = cli.forwardArgs
            NSWorkspace.shared.openApplication(at: appURL, configuration: openCfg, completionHandler: nil)
        } else {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            var openArgs = ["-g", "-a", "Antigravity"]
            if !cli.forwardArgs.isEmpty {
                openArgs.append("--args")
                openArgs.append(contentsOf: cli.forwardArgs)
            }
            task.arguments = openArgs
            try? task.run()
        }
    }

    private func showSplashWindow(htmlURL: URL, placement: InitialMacPlacement, reducedMotion: Bool) {
        let isMatchApp = config.windowMode.caseInsensitiveCompare("matchApp") == .orderedSame
        let win = SplashWindow(
            contentRect: placement.nsRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        let cornerPx = computeCornerRadius(isMaximized: placement.isMaximized, isFullScreen: placement.isFullScreen)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = (cornerPx > 0)
        // M4: matchApp uses .floating; fullscreen uses .screenSaver
        win.level = isMatchApp ? .floating : .screenSaver
        win.collectionBehavior = isMatchApp ? [.fullScreenAuxiliary] : [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.alphaValue = 1.0
        win.onSkipRequested = { [weak self] in self?.handleUserSkip() }

        let container = NSView(frame: NSRect(origin: .zero, size: placement.nsRect.size))
        container.wantsLayer = true
        container.autoresizingMask = [.width, .height]
        container.layer?.backgroundColor = NSColor.black.cgColor
        container.layer?.cornerRadius = cornerPx
        container.layer?.masksToBounds = true

        let userContent = WKUserContentController()
        userContent.add(self, name: "splash")

        let cfgJson = config.serializeForJsInjection(
            version: SplashPaths.appVersion,
            reducedMotion: reducedMotion,
            resolvedTheme: resolvedTheme,
            resolvedPlayMode: resolvedPlayMode,
            modeExplicit: cli.modeOverride != nil,
            previewMode: cli.previewMode
        )
        let injectJs = "window.__AG_SPLASH_CONFIG__ = \(cfgJson);"
        userContent.addUserScript(WKUserScript(source: injectJs, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        let webCfg = WKWebViewConfiguration()
        webCfg.userContentController = userContent

        let wv = WKWebView(frame: container.bounds, configuration: webCfg)
        wv.setValue(false, forKey: "drawsBackground")
        wv.autoresizingMask = [.width, .height]
        container.addSubview(wv)

        win.contentView = container
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        SplashLogger.shared.info(
            "SplashWindow frame=(\(Int(placement.nsRect.origin.x)),\(Int(placement.nsRect.origin.y))," +
            "\(Int(placement.nsRect.width))x\(Int(placement.nsRect.height))) max=\(placement.isMaximized) " +
            "full=\(placement.isFullScreen) corner=\(Int(cornerPx)) source=\(placement.source)"
        )

        guard let html = try? String(contentsOf: htmlURL, encoding: .utf8) else {
            SplashLogger.shared.error("Failed to read splash HTML.")
            finishAndTerminate()
            return
        }

        self.window = win
        self.containerView = container
        self.webView = wv

        startTimers()
        wv.loadHTMLString(html, baseURL: htmlURL.deletingLastPathComponent())
    }

    private func computeCornerRadius(isMaximized: Bool, isFullScreen: Bool) -> CGFloat {
        if isMaximized || isFullScreen { return 0 }
        let cr = config.cornerRadius.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cr == "0" { return 0 }
        if cr == "auto" { return 10.0 }
        if let n = Double(cr), n >= 0 { return CGFloat(n) }
        return 10.0
    }

    private func startTimers() {
        let effRate = max(0.1, config.playbackRate)
        let watchdogSec = max(1.0, (Double(config.watchdogMs) / 1000.0) / min(1.0, effRate) - Double(elapsedMs) / 1000.0)
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: watchdogSec, repeats: false) { [weak self] _ in
            self?.onWatchdogTimeout()
        }

        if cli.previewMode {
            if let simMs = cli.simulateReadyMs, simMs > 0 {
                SplashLogger.shared.info("Preview mode: scheduled simulated app-ready in \(simMs)ms")
                simulateReadyTimer = Timer.scheduledTimer(withTimeInterval: Double(simMs) / 1000.0, repeats: false) { [weak self] _ in
                    guard let self = self, !self.finished else { return }
                    SplashLogger.shared.info("Simulated app-ready fired at \(self.elapsedMs)ms")
                    self.markAppReady(nil)
                }
            } else {
                markAppReady(nil)
            }
        } else if config.waitForApp {
            readinessTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                self?.onReadinessPoll()
            }
            let maxWaitSec = max(0.2, Double(config.maxWaitForAppMs - elapsedMs) / 1000.0)
            maxWaitTimer = Timer.scheduledTimer(withTimeInterval: maxWaitSec, repeats: false) { [weak self] _ in
                self?.onMaxWaitTimeout()
            }
        } else {
            readinessTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                self?.onReadinessPoll()
            }
            markAppReady(nil)
        }
    }

    private func onReadinessPoll() {
        guard !finished else { readinessTimer?.invalidate(); return }
        guard let found = MacAppLocator.findAntigravityMainWindow(bundleId: targetBundleId) else {
            candidateWinNum = nil
            candidateOwnerPID = 0
            candidateFirstSeen = nil
            return
        }

        let now = Date()
        if candidateWinNum != found.windowNumber || candidateOwnerPID != found.ownerPID {
            candidateWinNum = found.windowNumber
            candidateOwnerPID = found.ownerPID
            candidateFirstSeen = now
            SplashLogger.shared.info(
                "Candidate Antigravity window seen at \(elapsedMs)ms: win=\(found.windowNumber) pid=\(found.ownerPID) " +
                "bounds=(\(Int(found.cgRect.origin.x)),\(Int(found.cgRect.origin.y)),\(Int(found.cgRect.width))x\(Int(found.cgRect.height)))"
            )
            return
        }

        if let first = candidateFirstSeen, Int(now.timeIntervalSince(first) * 1000.0) >= config.readySettleMs {
            guard let settled = MacAppLocator.windowStillExists(windowNumber: found.windowNumber, ownerPID: found.ownerPID) else {
                candidateWinNum = nil
                candidateFirstSeen = nil
                return
            }
            readinessTimer?.invalidate()
            maxWaitTimer?.invalidate()
            readyWindow = settled
            appReadyMs = elapsedMs

            SplashLogger.shared.info(
                "Antigravity main window ready (settled) at \(elapsedMs)ms: win=\(settled.windowNumber) pid=\(settled.ownerPID)"
            )

            if !appReadySent {
                beginAlignOrSendAppReady(settled)
            }
        }
    }

    private func beginAlignOrSendAppReady(_ info: DetectedMacWindow) {
        guard !finished, !appReadySent else { return }
        let isMatchApp = config.windowMode.caseInsensitiveCompare("matchApp") == .orderedSame
        if isMatchApp, config.alignCorrection, let win = window {
            let cur = win.frame
            let target = info.nsRect
            let maxDiff = max(
                max(abs(cur.minX - target.minX), abs(cur.minY - target.minY)),
                max(abs(cur.maxX - target.maxX), abs(cur.maxY - target.maxY))
            )
            if maxDiff > 8.0 {
                SplashLogger.shared.info("Align correction triggered (maxDiff=\(Int(maxDiff))px)")
                let cornerPx = computeCornerRadius(isMaximized: info.isMaximized, isFullScreen: info.isFullScreen)
                containerView?.layer?.cornerRadius = cornerPx
                win.hasShadow = (cornerPx > 0)

                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    win.animator().setFrame(target, display: true)
                }, completionHandler: { [weak self] in
                    self?.markAppReady(info)
                })
                return
            }
        }
        markAppReady(info)
    }

    private func markAppReady(_ info: DetectedMacWindow?) {
        guard !appReadySent, !finished else { return }
        appReadySent = true
        if appReadyMs < 0 { appReadyMs = elapsedMs }

        var payload: [String: Any] = ["type": "app-ready"]
        if let w = info {
            payload["rect"] = [
                "x": Int(round(w.cgRect.origin.x)),
                "y": Int(round(w.cgRect.origin.y)),
                "width": Int(round(w.cgRect.width)),
                "height": Int(round(w.cgRect.height)),
                "maximized": w.isMaximized,
                "fullscreen": w.isFullScreen
            ]
        }
        sendToJs(payload)
    }

    private func onMaxWaitTimeout() {
        maxWaitTimer?.invalidate()
        guard !finished, !appReadySent, !forceExitSent else { return }
        forceExitSent = true
        exitReason = "app-timeout"
        SplashLogger.shared.warn("App readiness timeout reached (reason=app-timeout at \(elapsedMs)ms); sending force-exit.")
        sendToJs(["type": "force-exit", "reason": "app-timeout"])
    }

    private func onWatchdogTimeout() {
        watchdogTimer?.invalidate()
        guard !finished, !fadeStarted else { return }
        exitReason = "watchdog"
        SplashLogger.shared.warn("Watchdog timeout at \(elapsedMs)ms; requesting graceful skip.")
        if jsReady {
            sendToJs(["type": "skip"])
            watchdogGraceTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
                guard let self = self, !self.finished, !self.fadeStarted else { return }
                SplashLogger.shared.warn("Watchdog grace elapsed; executing native 200ms fade.")
                self.enableClickThroughAndFocus()
                self.startNativeFade(durationMs: 200, easing: "easeOutCubic")
            }
        } else {
            enableClickThroughAndFocus()
            startNativeFade(durationMs: 200, easing: "easeOutCubic")
        }
    }

    private func handleUserSkip() {
        guard !finished, !fadeStarted else { return }
        SplashLogger.shared.info("User requested skip (jsReady=\(jsReady))")
        exitReason = "skipped"
        shouldIncrementPlayCount = true

        if !jsReady {
            enableClickThroughAndFocus()
            startNativeFade(durationMs: config.skipFadeMs, easing: "easeOutCubic")
            return
        }
        sendToJs(["type": "skip"])
    }

    private func sendToJs(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let json = String(data: data, encoding: .utf8) else { return }
        if !jsReady || webView == nil {
            outgoingQueue.append(json)
            return
        }
        dispatchJsJson(json)
    }

    private func flushOutgoingQueue() {
        guard jsReady, webView != nil else { return }
        let items = outgoingQueue
        outgoingQueue.removeAll()
        for json in items {
            dispatchJsJson(json)
        }
    }

    private func dispatchJsJson(_ json: String) {
        let js = "window.__agSplash && window.__agSplash.receive(\(json));"
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    private func enableClickThroughAndFocus() {
        window?.ignoresMouseEvents = true
        if !cli.previewMode {
            let pid = readyWindow?.ownerPID ?? (candidateOwnerPID > 0 ? candidateOwnerPID : nil)
            MacAppLocator.focusAntigravity(detectedPID: pid, bundleId: targetBundleId)
        }
    }

    // M5: Native window fade via NSAnimationContext (no per-frame IPC)
    private func startNativeFade(durationMs: Int, easing: String) {
        guard !finished, !fadeStarted else { return }
        fadeStarted = true
        watchdogGraceTimer?.invalidate()

        let durSec = max(0.0, Double(durationMs) / 1000.0)
        SplashLogger.shared.info("Native fade started: durationMs=\(durationMs) easing=\(easing)")

        guard let win = window, durSec > 0.005 else {
            finishAndTerminate()
            return
        }

        let timing: CAMediaTimingFunctionName = (easing.caseInsensitiveCompare("linear") == .orderedSame) ? .linear : .easeOut
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = durSec
            ctx.timingFunction = CAMediaTimingFunction(name: timing)
            win.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            self?.finishAndTerminate()
        })
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard !finished, let dict = message.body as? [String: Any],
              let type = dict["type"] as? String else { return }

        switch type {
        case "ready":
            let ver = (dict["version"] as? String) ?? ""
            SplashLogger.shared.info("JS ready (version=\(ver))")
            jsReady = true
            flushOutgoingQueue()

        case "phase":
            let name = (dict["name"] as? String) ?? ""
            let t = (dict["t"] as? NSNumber)?.intValue ?? 0
            SplashLogger.shared.info("JS phase: \(name) t=\(t)")

        case "waiting":
            SplashLogger.shared.info("JS entered waiting state at \(elapsedMs)ms")

        case "exit-start":
            SplashLogger.shared.info("JS exit-start at \(elapsedMs)ms")
            enableClickThroughAndFocus()

        case "fade":
            let dur = (dict["durationMs"] as? NSNumber)?.intValue ?? 280
            let easing = (dict["easing"] as? String) ?? "easeOutCubic"
            enableClickThroughAndFocus()
            startNativeFade(durationMs: dur, easing: easing)

        case "done":
            let reason = (dict["reason"] as? String) ?? "completed"
            SplashLogger.shared.info("JS done (reason=\(reason))")
            if exitReason == "completed" || exitReason.isEmpty {
                exitReason = reason
            }
            if reason == "completed" || reason == "skipped" || reason == "app-timeout" {
                shouldIncrementPlayCount = true
            }
            if !fadeStarted {
                finishAndTerminate()
            }

        default:
            break
        }
    }

    private func persistOutcome() {
        var dirty = false
        if !cli.previewMode && shouldIncrementPlayCount {
            state.playCount += 1
            dirty = true
        }
        if state.lastResolvedTheme != resolvedTheme {
            state.lastResolvedTheme = resolvedTheme
            dirty = true
        }
        if let w = readyWindow {
            state.lastWindowBounds = WindowBoundsData(
                x: Double(w.cgRect.origin.x),
                y: Double(w.cgRect.origin.y),
                width: Double(w.cgRect.width),
                height: Double(w.cgRect.height),
                maximized: w.isMaximized,
                fullscreen: w.isFullScreen,
                monitorId: w.monitorId
            )
            dirty = true
        }
        if dirty {
            StateStore.save(state)
        }

        let iso = ISO8601DateFormatter()
        StateStore.appendRunRecord(RunRecord(
            ts: iso.string(from: Date()),
            mode: resolvedPlayMode,
            theme: resolvedTheme,
            windowMode: config.windowMode,
            appReadyMs: appReadyMs,
            exitReason: exitReason,
            durationMs: elapsedMs
        ))
    }

    private func finishAndTerminate() {
        guard !finished else { return }
        finished = true
        watchdogTimer?.invalidate()
        watchdogGraceTimer?.invalidate()
        maxWaitTimer?.invalidate()
        readinessTimer?.invalidate()
        simulateReadyTimer?.invalidate()

        if !cli.previewMode {
            let pid = readyWindow?.ownerPID ?? (candidateOwnerPID > 0 ? candidateOwnerPID : nil)
            MacAppLocator.focusAntigravity(detectedPID: pid, bundleId: targetBundleId)
        }

        persistOutcome()
        window?.orderOut(nil)
        NSApp.terminate(nil)
    }
}

func parseCliArgs() -> CliOptions {
    let args = Array(CommandLine.arguments.dropFirst())
    var opts = CliOptions()
    var i = 0
    while i < args.count {
        let a = args[i]
        switch a {
        case "--preview":
            opts.previewMode = true
        case "--force-splash":
            opts.forceSplash = true
        case "--debug":
            opts.debugOverlay = true
        case "--rate":
            if i + 1 < args.count, let r = Double(args[i + 1]), r > 0.05, r <= 10.0 {
                opts.rateOverride = r
                i += 1
            }
        case "--mode":
            if i + 1 < args.count {
                let m = args[i + 1].lowercased()
                if m == "full" || m == "compact" || m == "minimal" {
                    opts.modeOverride = m
                }
                i += 1
            }
        case "--theme":
            if i + 1 < args.count {
                let t = args[i + 1].lowercased()
                if t == "light" || t == "dark" {
                    opts.themeOverride = t
                }
                i += 1
            }
        case "--window":
            if i + 1 < args.count {
                let w = args[i + 1]
                if w.caseInsensitiveCompare("matchApp") == .orderedSame { opts.windowModeOverride = "matchApp" }
                else if w.caseInsensitiveCompare("fullscreen") == .orderedSame { opts.windowModeOverride = "fullscreen" }
                i += 1
            }
        case "--simulate-ready-ms":
            if i + 1 < args.count, let ms = Int(args[i + 1]), ms >= 0 {
                opts.simulateReadyMs = ms
                i += 1
            }
        default:
            opts.forwardArgs.append(a)
        }
        i += 1
    }
    return opts
}

let launchStart = Date()
SplashLogger.shared.initLog()

let cli = parseCliArgs()
var config = SplashConfig.loadOrBootstrap()
let state = StateStore.load()

if let r = cli.rateOverride { config.playbackRate = r }
if let th = cli.themeOverride { config.exitTheme = th }
if let wm = cli.windowModeOverride { config.windowMode = wm }
if cli.debugOverlay { config.showPhaseOverlay = true }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate(cli: cli, config: config, state: state, startTime: launchStart)
app.delegate = delegate
app.run()
