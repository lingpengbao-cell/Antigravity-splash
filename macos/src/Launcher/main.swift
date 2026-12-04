import Cocoa
import QuartzCore
import WebKit

struct CliOptions {
    var previewMode: Bool = false
    var devMode: Bool = false
    var forceSplash: Bool = false
    var fromAgent: Bool = false
    var targetPid: pid_t? = nil
    var debugOverlay: Bool = false
    var rateOverride: Double? = nil
    var modeOverride: String? = nil
    var themeOverride: String? = nil
    var windowModeOverride: String? = nil
    var animationOverride: String? = nil
    var simulateReadyMs: Int? = nil
    var forwardArgs: [String] = []
}

final class SplashWindow: NSWindow {
    var onSkipRequested: (() -> Void)?
    var isDevWindow: Bool = false
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // Prevent AppKit from clamping borderless full-screen splash windows back to visibleFrame (Dock/Menu Bar gap)
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return isDevWindow ? super.constrainFrameRect(frameRect, to: screen) : frameRect
    }

    override func keyDown(with event: NSEvent) {
        if !isDevWindow && (event.keyCode == 53 || event.keyCode == 49) {
            onSkipRequested?()
            return
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        if !isDevWindow { onSkipRequested?() }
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
    private var actualAnimationId: String = "gemini-hello"
    private var didFallback: Bool = false
    private var fallbackReason: String = ""
    private var avgFrameMs: Double = 0
    private var maxFrameMs: Double = 0

    private var window: SplashWindow?
    private var webView: WKWebView?
    private var schemeHandler: AgSplashSchemeHandler?
    private var activeCoverFullScreen: Bool = false

    private var watchdogTimer: Timer?
    private var maxWaitTimer: Timer?
    private var readinessTimer: Timer?
    private var simulateReadyTimer: Timer?

    private var outgoingQueue: [String] = []
    private var jsReady: Bool = false
    private var appReadySent: Bool = false
    private var fadeStarted: Bool = false
    private var finished: Bool = false

    private var candidateWinNum: Int? = nil
    private var candidateFirstSeen: Date? = nil
    private var readyWindow: DetectedMacWindow? = nil
    private var exitReason: String = "completed"
    private var appReadyMs: Int = -1
    private var shouldIncrementPlayCount: Bool = false
    private var splashLockFd: Int32 = -1

    init(cli: CliOptions, config: SplashConfig, state: StateData, startTime: Date) {
        self.cli = cli
        self.config = config
        self.state = state
        self.startTime = startTime
        self.targetBundleId = MacAppLocator.resolveTargetBundleId(config: config)
        super.init()
    }

    private var elapsedMs: Int { Int(Date().timeIntervalSince(startTime) * 1000.0) }

    private func acquireSplashLock() -> Bool {
        try? FileManager.default.createDirectory(at: SplashPaths.dataDir, withIntermediateDirectories: true)
        let fd = open(SplashPaths.splashLockURL.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        splashLockFd = fd
        return true
    }

    private func releaseSplashLock() {
        if splashLockFd >= 0 {
            flock(splashLockFd, LOCK_UN)
            close(splashLockFd)
            splashLockFd = -1
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isNonLaunch = cli.previewMode || cli.devMode
        if !isNonLaunch && !acquireSplashLock() {
            SplashLogger.shared.info("Another splash instance is already active; exiting.")
            NSApp.terminate(nil)
            return
        }
        let alreadyRunning = !isNonLaunch && !cli.fromAgent && MacAppLocator.isAntigravityRunning(config: config)
        let shouldPlay: Bool
        if isNonLaunch || cli.forceSplash {
            shouldPlay = true
        } else if cli.fromAgent {
            shouldPlay = config.enabled
        } else {
            shouldPlay = config.enabled && (!config.coldStartOnly || !alreadyRunning)
        }

        if !isNonLaunch && !cli.fromAgent { launchAntigravity() }
        guard shouldPlay else {
            releaseSplashLock()
            NSApp.terminate(nil)
            return
        }

        let catalog = AnimationCatalog.scanAll()
        let (selectedOpt, cursorMutated) = AnimationCatalog.selectAnimation(
            catalog: catalog, config: config, state: &state,
            cliOverride: cli.animationOverride, previewMode: isNonLaunch)
        guard let selected = selectedOpt else {
            SplashLogger.shared.error("No valid animations found.")
            NSApp.terminate(nil)
            return
        }
        if cursorMutated { StateStore.save(state) }
        actualAnimationId = selected.id
        let fallbackAnim = catalog.first(where: { $0.valid && $0.id == "gemini-hello" })
            ?? catalog.first(where: { $0.valid && $0.id == "pulse-dots" })
            ?? selected

        let reducedMotion = MacThemeProbe.detectReducedMotion()
        resolvedTheme = MacThemeProbe.resolveExitTheme(config.exitTheme)
        resolvedPlayMode = resolvePlayMode(animId: selected.id, reducedMotion: reducedMotion)
        let placement = MacAppLocator.resolveInitialPlacement(
            config: config, state: state, isPreview: cli.previewMode, targetBundleId: targetBundleId)
        SplashLogger.shared.info("macOS placement: rect=\(placement.nsRect) max=\(placement.isMaximized) full=\(placement.isFullScreen) source=\(placement.source)")

        showSplashWindow(
            selected: selected, fallbackAnim: fallbackAnim, catalog: catalog,
            placement: placement, reducedMotion: reducedMotion)
    }

    private func resolvePlayMode(animId: String, reducedMotion: Bool) -> String {
        if let ov = cli.modeOverride, !ov.isEmpty { return ov }
        if config.respectReducedMotion && reducedMotion { return "minimal" }
        let cfg = config.playMode.lowercased()
        if cfg == "full" || cfg == "compact" || cfg == "minimal" { return cfg }
        return state.animationPlayCount(animId) < config.fullPlaysBeforeCompact ? "full" : "compact"
    }

    private func launchAntigravity() {
        let appURL = URL(fileURLWithPath: config.macAppPath)
        if FileManager.default.fileExists(atPath: appURL.path) {
            let openCfg = NSWorkspace.OpenConfiguration()
            openCfg.activates = false
            openCfg.arguments = cli.forwardArgs
            NSWorkspace.shared.openApplication(at: appURL, configuration: openCfg, completionHandler: nil)
        }
    }

    private func showSplashWindow(selected: AnimationInfo, fallbackAnim: AnimationInfo, catalog: [AnimationInfo], placement: InitialMacPlacement, reducedMotion: Bool) {
        let isDev = cli.devMode
        let rect = isDev ? NSRect(x: 120, y: 120, width: 1280, height: 820) : placement.nsRect
        let style: NSWindow.StyleMask = isDev ? [.titled, .closable, .resizable, .miniaturizable] : [.borderless]
        let win = SplashWindow(contentRect: rect, styleMask: style, backing: .buffered, defer: false)
        win.isDevWindow = isDev

        if isDev {
            win.title = "Antigravity Splash Dev Harness (v\(SplashPaths.appVersion))"
            win.center()
        } else {
            let isMatchApp = config.windowMode.caseInsensitiveCompare("matchApp") == .orderedSame
            let coverFullScreen = !isMatchApp || placement.isFullScreen
            self.activeCoverFullScreen = coverFullScreen
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = false
            win.isMovable = false
            win.level = coverFullScreen ? .screenSaver : .floating
            win.collectionBehavior = coverFullScreen
                ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
                : [.fullScreenAuxiliary]
            win.setFrame(rect, display: true)
            win.onSkipRequested = { [weak self] in self?.handleUserSkip() }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleScreenParametersChanged),
                name: NSApplication.didChangeScreenParametersNotification,
                object: nil
            )
        }

        var cfgDict = config.toDict()
        cfgDict["version"] = SplashPaths.appVersion
        cfgDict["reducedMotion"] = reducedMotion
        cfgDict["resolvedTheme"] = resolvedTheme
        cfgDict["resolvedPlayMode"] = resolvedPlayMode
        cfgDict["modeExplicit"] = (cli.modeOverride != nil)
        cfgDict["previewMode"] = cli.previewMode
        cfgDict["devMode"] = isDev
        cfgDict["locale"] = Locale.current.identifier
        cfgDict["resolvedAnimation"] = selected.buildResolvedSpec(config: config)
        cfgDict["fallbackAnimation"] = fallbackAnim.buildResolvedSpec(config: config)
        if isDev {
            cfgDict["devCatalog"] = catalog.filter { $0.valid }.map { $0.buildResolvedSpec(config: config) }
        }

        let cfgJson: String
        if let data = try? JSONSerialization.data(withJSONObject: cfgDict), let s = String(data: data, encoding: .utf8) {
            cfgJson = s
        } else {
            cfgJson = "{}"
        }

        let userContent = WKUserContentController()
        userContent.add(self, name: "splash")
        userContent.addUserScript(WKUserScript(
            source: "window.__AG_SPLASH_CONFIG__ = \(cfgJson);",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true))

        try? FileManager.default.createDirectory(at: SplashPaths.userAnimationsDir, withIntermediateDirectories: true)
        let handler = AgSplashSchemeHandler(assetsRoot: SplashPaths.assetsDir, userRoot: SplashPaths.userAnimationsDir)
        self.schemeHandler = handler

        let webCfg = WKWebViewConfiguration()
        webCfg.userContentController = userContent
        webCfg.setURLSchemeHandler(handler, forURLScheme: "agsplash")

        let wv = WKWebView(frame: NSRect(origin: .zero, size: win.frame.size), configuration: webCfg)
        wv.setValue(false, forKey: "drawsBackground")
        wv.autoresizingMask = [.width, .height]
        win.contentView = wv
        if !isDev && activeCoverFullScreen {
            win.setFrame(rect, display: true)
        }
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        self.window = win
        self.webView = wv

        if !isDev { startTimers() }
        let entry = isDev ? "agsplash://assets/runtime/dev.html" : "agsplash://assets/runtime/host.html"
        if let url = URL(string: entry) {
            wv.load(URLRequest(url: url))
        }
    }

    @objc private func handleScreenParametersChanged() {
        guard !cli.devMode, activeCoverFullScreen, let win = window else { return }
        if let scr = win.screen ?? NSScreen.main ?? NSScreen.screens.first {
            win.setFrame(scr.frame, display: true)
        }
    }

    private func startTimers() {
        let wdSec = max(2.0, Double(config.watchdogMs) / 1000.0)
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: wdSec, repeats: false) { [weak self] _ in
            guard let self = self, !self.finished else { return }
            self.exitReason = "watchdog"
            self.startNativeFade(durationMs: 200)
        }
        if cli.previewMode {
            if let sim = cli.simulateReadyMs, sim > 0 {
                simulateReadyTimer = Timer.scheduledTimer(withTimeInterval: Double(sim) / 1000.0, repeats: false) { [weak self] _ in
                    self?.markAppReady()
                }
            } else {
                markAppReady()
            }
        } else if config.waitForApp {
            maxWaitTimer = Timer.scheduledTimer(withTimeInterval: Double(config.maxWaitForAppMs) / 1000.0, repeats: false) { [weak self] _ in
                guard let self = self, !self.appReadySent else { return }
                self.exitReason = "app-timeout"
                self.sendToJs(["type": "force-exit", "reason": "app-timeout"])
            }
            readinessTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                self?.pollReadiness()
            }
        } else {
            markAppReady()
        }
    }

    private func pollReadiness() {
        guard !finished else { return }
        guard let found = MacAppLocator.findAntigravityMainWindow(bundleId: targetBundleId) else {
            candidateWinNum = nil; candidateFirstSeen = nil; return
        }
        if candidateWinNum != found.windowNumber {
            candidateWinNum = found.windowNumber
            candidateFirstSeen = Date()
            return
        }
        if let first = candidateFirstSeen, Int(Date().timeIntervalSince(first) * 1000) >= config.readySettleMs {
            readinessTimer?.invalidate()
            maxWaitTimer?.invalidate()
            readyWindow = found
            appReadyMs = elapsedMs
            markAppReady()
        }
    }

    private func markAppReady() {
        guard !appReadySent else { return }
        appReadySent = true
        if appReadyMs < 0 { appReadyMs = elapsedMs }
        sendToJs(["type": "app-ready"])
    }

    private func handleUserSkip() {
        guard !finished && !fadeStarted else { return }
        exitReason = "skipped"
        shouldIncrementPlayCount = true
        if !jsReady { startNativeFade(durationMs: config.skipFadeMs); return }
        sendToJs(["type": "skip"])
    }

    private func startNativeFade(durationMs: Int) {
        guard !fadeStarted else { return }
        fadeStarted = true
        window?.ignoresMouseEvents = true
        let sec = max(0.02, Double(durationMs) / 1000.0)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = sec
            self.window?.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            self?.finishAndTerminate()
        })
    }

    private func sendToJs(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let json = String(data: data, encoding: .utf8) else { return }
        if !jsReady || webView == nil { outgoingQueue.append(json); return }
        webView?.evaluateJavaScript("window.__agSplash && window.__agSplash.receive(\(json));", completionHandler: nil)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let dict = message.body as? [String: Any], let type = dict["type"] as? String else { return }
        switch type {
        case "ready":
            jsReady = true
            for q in outgoingQueue {
                webView?.evaluateJavaScript("window.__agSplash && window.__agSplash.receive(\(q));", completionHandler: nil)
            }
            outgoingQueue.removeAll()
        case "animation":
            if let id = dict["id"] as? String { actualAnimationId = id }
            didFallback = (dict["fallback"] as? Bool) ?? false
            fallbackReason = (dict["fallbackReason"] as? String) ?? ""
        case "error":
            SplashLogger.shared.error("JS error: \(dict["message"] ?? "")")
        case "fade":
            let dur = (dict["durationMs"] as? NSNumber)?.intValue ?? 280
            startNativeFade(durationMs: dur)
        case "done":
            if let r = dict["reason"] as? String { exitReason = r }
            if let a = (dict["avgFrameMs"] as? NSNumber)?.doubleValue { avgFrameMs = a }
            if let m = (dict["maxFrameMs"] as? NSNumber)?.doubleValue { maxFrameMs = m }
            if exitReason == "completed" || exitReason == "skipped" || exitReason == "app-timeout" {
                shouldIncrementPlayCount = true
            }
            if !fadeStarted { finishAndTerminate() }
        default:
            break
        }
    }

    private func finishAndTerminate() {
        guard !finished else { return }
        finished = true
        if !cli.previewMode && !cli.devMode {
            if shouldIncrementPlayCount {
                state.incrementPlayCount(actualAnimationId)
                state.lastAnimationId = actualAnimationId
            }
            state.lastResolvedTheme = resolvedTheme
            if let w = readyWindow {
                let cg = MacAppLocator.nsRectToCGRect(w.nsRect)
                state.lastWindowBounds = WindowBounds(
                    x: Double(cg.origin.x), y: Double(cg.origin.y),
                    width: Double(cg.size.width), height: Double(cg.size.height),
                    maximized: w.isMaximized, fullscreen: w.isFullScreen, monitorId: w.monitorId)
            }
            StateStore.save(state)
            let iso = ISO8601DateFormatter().string(from: Date())
            StateStore.appendRunRecord(RunRecord(
                ts: iso, version: SplashPaths.appVersion, animationId: actualAnimationId,
                fallback: didFallback, fallbackReason: fallbackReason,
                mode: resolvedPlayMode, theme: resolvedTheme, windowMode: config.windowMode,
                appReadyMs: appReadyMs, exitReason: exitReason, durationMs: elapsedMs,
                avgFrameMs: avgFrameMs, maxFrameMs: maxFrameMs
            ), maxRuns: config.maxRuns)
            MacAppLocator.focusAntigravity(detectedPID: readyWindow?.ownerPID ?? cli.targetPid, bundleId: targetBundleId)
        }
        releaseSplashLock()
        NSApp.terminate(nil)
    }
}

func parseArgs() -> CliOptions {
    var opts = CliOptions()
    let args = Array(CommandLine.arguments.dropFirst())
    var i = 0
    while i < args.count {
        let a = args[i]
        switch a {
        case "--preview": opts.previewMode = true
        case "--dev": opts.devMode = true
        case "--force-splash": opts.forceSplash = true
        case "--from-agent": opts.fromAgent = true
        case "--target-pid": if i + 1 < args.count { i += 1; if let p = Int32(args[i]) { opts.targetPid = pid_t(p) } }
        case "--debug": opts.debugOverlay = true
        case "--animation": if i + 1 < args.count { i += 1; opts.animationOverride = args[i] }
        case "--mode": if i + 1 < args.count { i += 1; opts.modeOverride = args[i] }
        case "--theme": if i + 1 < args.count { i += 1; opts.themeOverride = args[i] }
        case "--window": if i + 1 < args.count { i += 1; opts.windowModeOverride = args[i] }
        case "--rate": if i + 1 < args.count { i += 1; opts.rateOverride = Double(args[i]) }
        case "--simulate-ready-ms": if i + 1 < args.count { i += 1; opts.simulateReadyMs = Int(args[i]) }
        default: opts.forwardArgs.append(a)
        }
        i += 1
    }
    return opts
}

let startTime = Date()
SplashLogger.shared.initLog()
let cli = parseArgs()
var config = SplashConfig.loadOrBootstrap()
if let r = cli.rateOverride { config.playbackRate = r }
if let th = cli.themeOverride { config.exitTheme = th }
if let w = cli.windowModeOverride { config.windowMode = w }
if cli.debugOverlay { config.showPhaseOverlay = true }
let state = StateStore.load()

let app = NSApplication.shared
app.setActivationPolicy(cli.devMode ? .regular : .accessory)
let delegate = AppDelegate(cli: cli, config: config, state: state, startTime: startTime)
app.delegate = delegate
app.run()
