import Cocoa
import QuartzCore
import WebKit

struct CliOptions {
    var previewMode: Bool = false
    var devMode: Bool = false
    var forceSplash: Bool = false
    var fromAgent: Bool = false
    var targetPid: pid_t? = nil
    var hostObservedNs: UInt64? = nil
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
    var buttonOnly = false
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // Prevent AppKit from clamping borderless full-screen splash windows back to visibleFrame (Dock/Menu Bar gap)
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return isDevWindow ? super.constrainFrameRect(frameRect, to: screen) : frameRect
    }

    override func sendEvent(_ event: NSEvent) {
        if !isDevWindow && (
            (event.type == .keyDown && (event.keyCode == 53 || (event.keyCode == 49 && !buttonOnly))) ||
            (!buttonOnly && (event.type == .leftMouseDown || event.type == .rightMouseDown))
        ) {
            onSkipRequested?()
            return
        }
        super.sendEvent(event)
    }
}

final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private let cli: CliOptions
    private var config: SplashConfig
    private var state: StateData
    private let startTime: UInt64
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
    private var firstFrameTimer: Timer?
    private var selectedAnimation: AnimationInfo?
    private var selectedDigest = ""
    private var currentPackageId: String?
    private var fallbackPackageId: String?
    private var failedPackageReason: String?
    private var firstFrameSeen = false
    private var fallbackRequested = false
    private var hostLaunchMs = -1
    private var webviewReadyMs = -1
    private var firstFrameMs = -1
    private var clickThroughMs = -1

    private var outgoingQueue: [String] = []
    private var jsReady: Bool = false
    private var appReadySent: Bool = false
    private var fadeStarted: Bool = false
    private var finished: Bool = false

    private var candidateWinNum: Int? = nil
    private var candidateFirstSeen: Int? = nil
    private var readyWindow: DetectedMacWindow? = nil
    private var exitReason: String = "completed"
    private var appReadyMs: Int = -1
    private var shouldIncrementPlayCount: Bool = false
    private var splashLockFd: Int32 = -1
    private var targetPID: pid_t?
    private var entryURL: URL {
        // Both paths are fixed runtime resources.
        URL(string: cli.devMode ? "agsplash://assets/runtime/dev.html" : "agsplash://assets/runtime/host.html")!
    }

    private enum SplashLock: Equatable {
        case acquired
        case busy
        case unavailable
    }

    init(cli: CliOptions, config: SplashConfig, state: StateData, startTime: UInt64) {
        self.cli = cli
        self.config = config
        self.state = state
        self.startTime = startTime
        self.targetBundleId = MacAppLocator.resolveTargetBundleId(config: config)
        self.targetPID = cli.targetPid
        super.init()
    }

    private var elapsedMs: Int { Int((DispatchTime.now().uptimeNanoseconds - startTime) / 1_000_000) }

    private func acquireSplashLock() -> SplashLock {
        try? FileManager.default.createDirectory(at: SplashPaths.dataDir, withIntermediateDirectories: true)
        let fd = open(SplashPaths.splashLockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            SplashLogger.shared.warn("Could not open splash lock (errno=\(errno)); skipping overlay.")
            return .unavailable
        }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            close(fd)
            if code == EWOULDBLOCK { return .busy }
            SplashLogger.shared.warn("Could not acquire splash lock (errno=\(code)); skipping overlay.")
            return .unavailable
        }
        splashLockFd = fd
        return .acquired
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
        let alreadyRunning = !isNonLaunch && !cli.fromAgent && MacAppLocator.isAntigravityRunning(config: config)
        let shouldPlay: Bool
        if isNonLaunch || cli.forceSplash {
            shouldPlay = true
        } else if cli.fromAgent {
            shouldPlay = config.enabled
        } else {
            shouldPlay = config.enabled && (!config.coldStartOnly || !alreadyRunning)
        }

        let lock = shouldPlay && !cli.devMode ? acquireSplashLock() : .acquired
        let canShowOverlay = shouldPlay && lock == .acquired
        if !isNonLaunch && !cli.fromAgent {
            let appURL = MacAppLocator.resolveTargetAppURL(config: config)
            let options = NSWorkspace.OpenConfiguration()
            options.activates = !shouldPlay || lock == .unavailable
            options.arguments = cli.forwardArgs
            NSWorkspace.shared.openApplication(at: appURL, configuration: options) { [weak self] app, error in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    if let error = error {
                        SplashLogger.shared.error("Could not start Antigravity at \(appURL.path): \(error.localizedDescription)")
                        NSApp.terminate(nil)
                        return
                    }
                    self.targetPID = app?.processIdentifier
                    self.hostLaunchMs = self.elapsedMs
                    self.startOverlayIfNeeded(canShowOverlay, nonLaunch: false)
                }
            }
        } else {
            startOverlayIfNeeded(canShowOverlay, nonLaunch: isNonLaunch)
        }
    }

    private func startOverlayIfNeeded(_ shouldPlay: Bool, nonLaunch: Bool) {
        guard shouldPlay else {
            NSApp.terminate(nil)
            return
        }

        let catalog = AnimationCatalog.scanAll()
        let (selectedOpt, cursorMutated) = AnimationCatalog.selectAnimation(
            catalog: catalog, config: config, state: &state,
            cliOverride: cli.animationOverride, previewMode: nonLaunch)
        guard let selected = selectedOpt else {
            SplashLogger.shared.error("No valid animations found.")
            if !nonLaunch { releaseInput() }
            NSApp.terminate(nil)
            return
        }
        if cursorMutated {
            do { try StateStore.update { $0.animationCursor += 1 } }
            catch { SplashLogger.shared.warn("Could not advance animation cursor: \(error.localizedDescription)") }
        }
        let fallbackAnim = AnimationCatalog.offlineFallback(catalog) ?? selected
        let fingerprint = nonLaunch ? "" : selected.fingerprint()
        if !nonLaunch, let previous = state.quarantine[selected.id],
           state.matchingFailure(selected, digest: fingerprint) == nil {
            do {
                try StateStore.update { latest in
                    if let record = latest.quarantine[selected.id], record.version == previous.version,
                       record.digest == previous.digest { latest.quarantine.removeValue(forKey: selected.id) }
                }
            } catch { SplashLogger.shared.warn("Could not clear stale quarantine: \(error.localizedDescription)") }
        }
        let quarantined = !nonLaunch && selected.id != fallbackAnim.id &&
            state.matchingFailure(selected, digest: fingerprint)?.quarantined == true
        let playing = quarantined ? fallbackAnim : selected
        selectedAnimation = playing
        selectedDigest = quarantined ? playing.fingerprint() : fingerprint
        fallbackPackageId = fallbackAnim.id
        actualAnimationId = playing.id
        if quarantined { didFallback = true; fallbackReason = "quarantined" }

        let reducedMotion = MacThemeProbe.detectReducedMotion()
        resolvedTheme = MacThemeProbe.resolveExitTheme(config.exitTheme)
        resolvedPlayMode = quarantined ? "compact" : resolvePlayMode(animId: playing.id, reducedMotion: reducedMotion)
        let placement = MacAppLocator.resolveInitialPlacement(
            config: config, state: state, isPreview: cli.previewMode, targetBundleId: targetBundleId)
        SplashLogger.shared.info("macOS placement: rect=\(placement.nsRect) max=\(placement.isMaximized) full=\(placement.isFullScreen) source=\(placement.source)")

        showSplashWindow(
            selected: playing, fallbackAnim: fallbackAnim, catalog: catalog,
            placement: placement, reducedMotion: reducedMotion)
    }

    private func resolvePlayMode(animId: String, reducedMotion: Bool) -> String {
        if let ov = cli.modeOverride, !ov.isEmpty { return ov }
        if config.respectReducedMotion && reducedMotion { return "minimal" }
        let cfg = config.playMode.lowercased()
        if cfg == "full" || cfg == "compact" || cfg == "minimal" { return cfg }
        return state.animationPlayCount(animId) < config.fullPlaysBeforeCompact ? "full" : "compact"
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
        cfgDict["safeArea"] = safeAreaInsets(for: win)
        cfgDict["resolvedAnimation"] = selected.buildResolvedSpec(config: config)
        cfgDict["fallbackAnimation"] = fallbackAnim.buildResolvedSpec(config: config)
        if isDev {
            cfgDict["devCatalog"] = catalog.filter { $0.valid }.map { $0.buildResolvedSpec(config: config) }
        }

        let cfgJson: String
        if let data = try? JSONSerialization.data(withJSONObject: cfgDict), let s = String(data: data, encoding: .utf8) {
            cfgJson = escapeJavaScriptJSON(s)
        } else {
            cfgJson = "{}"
        }

        let userContent = WKUserContentController()
        userContent.add(WeakScriptMessageHandler(self), name: "splash")
        userContent.addUserScript(WKUserScript(
            source: "window.__AG_SPLASH_CONFIG__ = \(cfgJson);",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true))

        try? FileManager.default.createDirectory(at: SplashPaths.userAnimationsDir, withIntermediateDirectories: true)
        let handler = AgSplashSchemeHandler(assetsRoot: SplashPaths.assetsDir, userRoot: SplashPaths.userAnimationsDir, entryURL: entryURL)
        self.schemeHandler = handler

        let webCfg = WKWebViewConfiguration()
        webCfg.userContentController = userContent
        webCfg.setURLSchemeHandler(handler, forURLScheme: "agsplash")

        let wv = WKWebView(frame: NSRect(origin: .zero, size: win.frame.size), configuration: webCfg)
        wv.navigationDelegate = self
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
        wv.load(URLRequest(url: entryURL))
    }

    private func safeAreaInsets(for window: NSWindow) -> [String: CGFloat] {
        guard activeCoverFullScreen, let insets = (window.screen ?? NSScreen.main)?.safeAreaInsets else { return [:] }
        return ["top": insets.top, "right": insets.right, "bottom": insets.bottom, "left": insets.left]
    }

    @objc private func handleScreenParametersChanged() {
        guard !fadeStarted, !cli.devMode, let win = window else { return }
        if activeCoverFullScreen, let screen = win.screen ?? NSScreen.main {
            win.setFrame(screen.frame, display: true)
        } else if let screen = NSScreen.main, !NSScreen.screens.contains(where: { $0.frame.intersects(win.frame) }) {
            win.setFrameOrigin(screen.visibleFrame.origin)
        }
        sendToJs(["type": "safe-area", "insets": safeAreaInsets(for: win)])
    }

    private func scheduleFirstFrameDeadline(_ delay: Int) {
        firstFrameTimer?.invalidate()
        firstFrameTimer = Timer(timeInterval: Double(delay) / 1000, repeats: false) { [weak self] _ in
            self?.handleFirstFrameDeadline()
        }
        if let timer = firstFrameTimer { RunLoop.main.add(timer, forMode: .common) }
    }

    private func handleFirstFrameDeadline() {
        guard !fadeStarted, !finished, !firstFrameSeen else { return }
        if currentPackageId == selectedAnimation?.id, currentPackageId != nil {
            failedPackageReason = failedPackageReason ?? "first-frame-timeout"
        }
        let remaining = config.watchdogMs - elapsedMs
        if jsReady, let current = currentPackageId, current != fallbackPackageId,
           !fallbackRequested, remaining >= 700 {
            fallbackRequested = true
            sendToJs(["type": "first-frame-fallback"])
            scheduleFirstFrameDeadline(min(config.firstFrameTimeoutMs, remaining - 200))
        } else {
            startNativeFade(durationMs: 200, reason: jsReady ? "first-frame-timeout" : "load-timeout", stopRuntime: true)
        }
    }

    private func startTimers() {
        scheduleFirstFrameDeadline(config.firstFrameTimeoutMs)
        let wdSec = max(0.2, Double(config.watchdogMs - elapsedMs) / 1000.0)
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: wdSec, repeats: false) { [weak self] _ in
            guard let self = self, !self.finished else { return }
            self.startNativeFade(durationMs: 200, reason: "watchdog", stopRuntime: true)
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
                self.startNativeFade(durationMs: 200, reason: "app-timeout", stopRuntime: true)
            }
            readinessTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                self?.pollReadiness()
            }
        } else {
            sendToJs(["type": "app-ready"])
            readinessTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                self?.pollReadiness()
            }
        }
    }

    private func pollReadiness() {
        guard !finished && !fadeStarted else { return }
        if hostLaunchMs < 0, let pid = targetPID,
           NSRunningApplication(processIdentifier: pid)?.isFinishedLaunching == true {
            hostLaunchMs = elapsedMs
        }
        guard let found = MacAppLocator.findAntigravityMainWindow(bundleId: targetBundleId, preferredPID: targetPID) else {
            candidateWinNum = nil; candidateFirstSeen = nil; return
        }
        if candidateWinNum != found.windowNumber {
            candidateWinNum = found.windowNumber
            candidateFirstSeen = elapsedMs
            return
        }
        if let first = candidateFirstSeen, elapsedMs - first >= config.readySettleMs {
            readinessTimer?.invalidate()
            maxWaitTimer?.invalidate()
            readyWindow = found
            appReadyMs = elapsedMs
            if config.windowMode == "matchApp", found.isFullScreen, let window = window {
                activeCoverFullScreen = true
                window.level = .screenSaver
                window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
                window.setFrame(found.nsRect, display: true)
                sendToJs(["type": "safe-area", "insets": safeAreaInsets(for: window)])
            }
            if config.alignCorrection, config.windowMode == "matchApp",
               !found.isFullScreen, let window = window {
                if activeCoverFullScreen {
                    activeCoverFullScreen = false
                    window.level = .floating
                    window.collectionBehavior = [.fullScreenAuxiliary]
                    sendToJs(["type": "safe-area", "insets": safeAreaInsets(for: window)])
                }
                let from = window.frame
                let to = found.nsRect
                let error = max(abs(from.minX - to.minX), abs(from.maxX - to.maxX),
                                abs(from.minY - to.minY), abs(from.maxY - to.maxY))
                if error > 8 {
                    appReadySent = true
                    NSAnimationContext.runAnimationGroup({ ctx in
                        ctx.duration = 0.180
                        ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.33, 1, 0.68, 1)
                        window.animator().setFrame(to, display: true)
                    }, completionHandler: { [weak self] in
                        self?.sendToJs(["type": "app-ready"])
                    })
                    return
                }
            }
            markAppReady()
        }
    }

    private func markAppReady() {
        guard !appReadySent && !fadeStarted else { return }
        appReadySent = true
        if appReadyMs < 0 { appReadyMs = elapsedMs }
        sendToJs(["type": "app-ready"])
    }

    private func handleUserSkip() {
        startNativeFade(durationMs: config.skipFadeMs, reason: "skipped", stopRuntime: true)
    }

    private func startNativeFade(durationMs: Int, reason: String, stopRuntime: Bool = false) {
        guard !fadeStarted, !finished, let window = window else { return }
        exitReason = reason
        shouldIncrementPlayCount = reason == "completed" || reason == "skipped" || reason == "app-timeout"
        if stopRuntime && jsReady { sendToJs(["type": "native-exit"]) }
        fadeStarted = true
        firstFrameTimer?.invalidate()
        releaseInput()
        let sec = Double(max(20, min(durationMs, 1000))) / 1000
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = sec
            window.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in self?.finishAndTerminate() })
        // The window server can defer animation completion during a display change.
        DispatchQueue.main.asyncAfter(deadline: .now() + sec + 0.05) { [weak self] in self?.finishAndTerminate() }
    }

    private func releaseInput() {
        guard clickThroughMs < 0 else { return }
        window?.ignoresMouseEvents = true
        clickThroughMs = elapsedMs
        if !cli.previewMode && !cli.devMode {
            MacAppLocator.focusAntigravity(detectedPID: readyWindow?.ownerPID ?? targetPID, bundleId: targetBundleId)
        }
    }

    private func escapeJavaScriptJSON(_ json: String) -> String {
        json.replacingOccurrences(of: "</", with: "<\\/")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    private func sendToJs(_ obj: [String: Any]) {
        guard !finished, !fadeStarted, let data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        let json = escapeJavaScriptJSON(String(decoding: data, as: UTF8.self))
        if !jsReady || webView == nil { outgoingQueue.append(json); return }
        webView?.evaluateJavaScript("window.__agSplash && window.__agSplash.receive(\(json));", completionHandler: nil)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard !finished, message.name == "splash", message.frameInfo.isMainFrame,
              let url = message.frameInfo.request.url, url.scheme == "agsplash", url.host == "assets",
              url.path == (cli.devMode ? "/runtime/dev.html" : "/runtime/host.html"),
              let dict = message.body as? [String: Any],
              let type = dict["type"] as? String, type.utf8.count <= 32,
              JSONSerialization.isValidJSONObject(dict),
              let data = try? JSONSerialization.data(withJSONObject: dict), data.count <= 16_384 else { return }
        if fadeStarted && type != "done" { return }
        switch type {
        case "ready":
            guard !jsReady else { return }
            jsReady = true
            webviewReadyMs = elapsedMs
            SplashLogger.shared.info("WebView ready at \(webviewReadyMs)ms")
            for q in outgoingQueue {
                webView?.evaluateJavaScript("window.__agSplash && window.__agSplash.receive(\(q));", completionHandler: nil)
            }
            outgoingQueue.removeAll()
        case "animation-loading":
            guard jsReady, let id = dict["id"] as? String,
                  id == selectedAnimation?.id || id == fallbackPackageId else { return }
            currentPackageId = id
            window?.buttonOnly = false
            if dict["fallback"] as? Bool == true {
                if !fallbackRequested { scheduleFirstFrameDeadline(config.firstFrameTimeoutMs) }
                fallbackRequested = true
            }
            firstFrameSeen = false
        case "first-frame":
            guard !firstFrameSeen, let id = dict["animationId"] as? String, id == currentPackageId,
                  let mode = dict["mode"] as? String, ["full", "compact", "minimal"].contains(mode),
                  let render = dict["renderMs"] as? Double, render.isFinite, render >= 0 else { return }
            firstFrameSeen = true
            resolvedPlayMode = mode
            if firstFrameMs < 0 { firstFrameMs = elapsedMs }
            firstFrameTimer?.invalidate()
            SplashLogger.shared.info("First frame: \(id), mode=\(mode), elapsed=\(elapsedMs)ms, render=\(render)ms")
            window?.buttonOnly = dict["skipBehavior"] as? String == "buttonOnly"
        case "animation":
            guard let id = dict["id"] as? String, id == currentPackageId else { return }
            actualAnimationId = id
            if dict["fallback"] as? Bool == true {
                didFallback = true
                fallbackReason = String((dict["fallbackReason"] as? String ?? "").prefix(256))
            }
        case "error":
            guard let stage = dict["stage"] as? String,
                  ["load", "preload", "mount", "render", "exit", "first-frame"].contains(stage),
                  let id = dict["animationId"] as? String, id == currentPackageId else { return }
            let detail = String((dict["message"] as? String ?? "").prefix(256))
            SplashLogger.shared.error("Animation \(id) \(stage): \(detail)")
            if id == selectedAnimation?.id { failedPackageReason = stage + ": " + detail }
        case "skip":
            handleUserSkip()
        case "exit-start":
            releaseInput()
        case "fade", "done":
            let reason = dict["reason"] as? String ?? "completed"
            guard ["completed", "skipped", "app-timeout", "load-timeout", "first-frame-timeout", "render-crash"].contains(reason) else { return }
            if type == "done" {
                if let avg = dict["avgFrameMs"] as? Double, avg.isFinite { avgFrameMs = max(0, avg) }
                if let max = dict["maxFrameMs"] as? Double, max.isFinite { maxFrameMs = Swift.max(0, max) }
            }
            startNativeFade(durationMs: (dict["durationMs"] as? NSNumber)?.intValue ?? 200, reason: reason)
        default: break
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        let allowed = action.targetFrame?.isMainFrame == true && url == entryURL
        decisionHandler(allowed ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if response.isForMainFrame, let status = (response.response as? HTTPURLResponse)?.statusCode, status >= 400 {
            decisionHandler(.cancel)
            SplashLogger.shared.warn("WebView main document returned HTTP \(status).")
            startNativeFade(durationMs: 200, reason: "nav-failed")
        } else { decisionHandler(.allow) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        navigationFailed(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        navigationFailed(error)
    }

    private func navigationFailed(_ error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        SplashLogger.shared.warn("WebView navigation failed: \(error.localizedDescription)")
        startNativeFade(durationMs: 200, reason: "nav-failed")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        SplashLogger.shared.warn("WebView rendering process terminated.")
        startNativeFade(durationMs: 200, reason: "render-crash")
    }

    private func cleanup() {
        NotificationCenter.default.removeObserver(self)
        [watchdogTimer, maxWaitTimer, readinessTimer, simulateReadyTimer, firstFrameTimer].forEach { $0?.invalidate() }
        webView?.navigationDelegate = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "splash")
        webView?.stopLoading()
        window?.orderOut(nil)
        window?.contentView = nil
        webView = nil
        schemeHandler = nil
    }

    func applicationWillTerminate(_ notification: Notification) {
        cleanup()
        releaseSplashLock()
    }

    private func finishAndTerminate() {
        guard !finished else { return }
        finished = true
        cleanup()
        if !cli.previewMode && !cli.devMode {
            do {
                try StateStore.update { state in
                    if let package = selectedAnimation {
                        if let reason = failedPackageReason, exitReason != "skipped", exitReason != "app-timeout" {
                            state.recordFailure(package, digest: selectedDigest, reason: reason)
                        } else if firstFrameSeen && actualAnimationId == package.id && exitReason == "completed" {
                            state.clearFailure(package, digest: selectedDigest)
                        }
                    }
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
                }
            } catch {
                SplashLogger.shared.warn("Could not persist splash state: \(error.localizedDescription)")
            }
            let iso = ISO8601DateFormatter().string(from: Date())
            StateStore.appendRunRecord(RunRecord(
                ts: iso, version: SplashPaths.appVersion, animationId: actualAnimationId,
                fallback: didFallback, fallbackReason: fallbackReason,
                mode: resolvedPlayMode, theme: resolvedTheme, windowMode: config.windowMode,
                appReadyMs: appReadyMs, exitReason: exitReason, durationMs: elapsedMs,
                avgFrameMs: avgFrameMs, maxFrameMs: maxFrameMs, hostLaunchMs: hostLaunchMs,
                webviewReadyMs: webviewReadyMs, firstFrameMs: firstFrameMs, clickThroughMs: clickThroughMs
            ), maxRuns: config.maxRuns)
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
        case "--host-observed-ns":
            if i + 1 < args.count { i += 1; opts.hostObservedNs = UInt64(args[i]) }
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

let processStart = DispatchTime.now().uptimeNanoseconds
let cli = parseArgs()
let startTime = cli.hostObservedNs.flatMap { observed in
    cli.fromAgent && observed <= processStart && processStart - observed <= 120_000_000_000 ? observed : nil
} ?? processStart
SplashLogger.shared.initLog()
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
