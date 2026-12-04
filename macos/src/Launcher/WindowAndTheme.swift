import Cocoa
import CoreGraphics

struct DetectedMacWindow {
    var windowNumber: Int
    var ownerPID: pid_t
    var cgRect: CGRect      // Top-left origin (CG coordinates)
    var nsRect: NSRect      // Bottom-left origin (AppKit coordinates)
    var isMaximized: Bool
    var isFullScreen: Bool
    var monitorId: String
}

struct InitialMacPlacement {
    var nsRect: NSRect
    var isMaximized: Bool
    var isFullScreen: Bool
    var source: String
}

enum MacThemeProbe {
    static func detectReducedMotion() -> Bool {
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func resolveExitTheme(_ configured: String) -> String {
        if configured.caseInsensitiveCompare("light") == .orderedSame { return "light" }
        if configured.caseInsensitiveCompare("dark") == .orderedSame { return "dark" }

        // 1. Antigravity 2.0: ~/Library/Application Support/Antigravity/app_storage.json
        if let fromStorage = readAppStorageTheme() {
            SplashLogger.shared.info("Theme resolved from app_storage.json: \(fromStorage)")
            return fromStorage
        }

        // 2. VS Code-compatible fallback: User/settings.json
        if let fromSettings = readVsCodeSettingsTheme() {
            SplashLogger.shared.info("Theme resolved from User/settings.json: \(fromSettings)")
            return fromSettings
        }

        // 3. macOS system appearance (AppleInterfaceStyle == "Dark")
        if let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle"),
           style.caseInsensitiveCompare("Dark") == .orderedSame {
            SplashLogger.shared.info("Theme resolved from macOS AppleInterfaceStyle: dark")
            return "dark"
        }

        // 4. Fallback default (Antigravity 2.0 light UI)
        SplashLogger.shared.info("Theme resolved via fallback default: light")
        return "light"
    }

    private static func readAppStorageTheme() -> String? {
        let url = SplashPaths.antigravityUserDataDir.appendingPathComponent("app_storage.json")
        guard let data = try? Data(contentsOf: url),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let hex = dict["hubSurfaceBackgroundColor"] as? String else {
            return nil
        }
        guard let lum = hexLuminance(hex) else { return nil }
        return lum < 0.5 ? "dark" : "light"
    }

    private static func readVsCodeSettingsTheme() -> String? {
        let url = SplashPaths.antigravityUserDataDir.appendingPathComponent("User/settings.json")
        guard let data = try? Data(contentsOf: url),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        if let autoDetect = dict["window.autoDetectColorScheme"] as? Bool, autoDetect {
            return nil
        }
        if let theme = dict["workbench.colorTheme"] as? String {
            let low = theme.lowercased()
            if low.contains("dark") || low.contains("black") { return "dark" }
            if low.contains("light") { return "light" }
        }
        return nil
    }

    private static func hexLuminance(_ rawHex: String) -> Double? {
        var h = rawHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("#") { h.removeFirst() }
        if h.count == 3 {
            let chars = Array(h)
            h = String([chars[0], chars[0], chars[1], chars[1], chars[2], chars[2]])
        }
        guard h.count >= 6,
              let r = Int(h.prefix(2), radix: 16),
              let g = Int(h.dropFirst(2).prefix(2), radix: 16),
              let b = Int(h.dropFirst(4).prefix(2), radix: 16) else {
            return nil
        }
        return (0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)) / 255.0
    }
}

enum MacAppLocator {
    private static let selfBundleId = "local.antigravity.splash-launcher"
    private static let minWidth: CGFloat = 400
    private static let minHeight: CGFloat = 300

    // M3: Resolve bundle ID from config -> Info.plist of macAppPath -> empty (fallback to name)
    static func resolveTargetBundleId(config: SplashConfig) -> String {
        let configured = config.macBundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !configured.isEmpty { return configured }

        let plistURL = URL(fileURLWithPath: config.macAppPath).appendingPathComponent("Contents/Info.plist")
        if let data = try? Data(contentsOf: plistURL),
           let plist = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
           let bid = plist["CFBundleIdentifier"] as? String,
           !bid.isEmpty {
            return bid
        }
        return ""
    }

    static func runningAntigravityApps(bundleId: String) -> [NSRunningApplication] {
        let myPid = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.filter { app in
            guard app.processIdentifier != myPid else { return false }
            let bid = app.bundleIdentifier ?? ""
            if bid == selfBundleId { return false }
            if !bundleId.isEmpty {
                return bid.caseInsensitiveCompare(bundleId) == .orderedSame
            }
            let name = app.localizedName ?? ""
            return name.caseInsensitiveCompare("Antigravity") == .orderedSame
        }
    }

    static func isAntigravityRunning(config: SplashConfig) -> Bool {
        let bid = resolveTargetBundleId(config: config)
        return !runningAntigravityApps(bundleId: bid).isEmpty
    }

    // §4.1: CGWindowListCopyWindowInfo without reading window name (no Screen Recording permission required)
    static func findAntigravityMainWindow(bundleId: String) -> DetectedMacWindow? {
        let apps = runningAntigravityApps(bundleId: bundleId)
        guard !apps.isEmpty else { return nil }
        let pids = Set(apps.map { $0.processIdentifier })

        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        var best: DetectedMacWindow? = nil
        var bestArea: CGFloat = 0

        for item in infoList {
            guard let ownerNum = item[kCGWindowOwnerPID as String] as? NSNumber else { continue }
            let pid = pid_t(ownerNum.int32Value)
            guard pids.contains(pid) else { continue }

            let layer = (item[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            guard layer == 0 else { continue }

            let alpha = (item[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            guard alpha > 0.01 else { continue }

            guard let boundsDict = item[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict) else { continue }

            guard cgRect.width >= minWidth, cgRect.height >= minHeight else { continue }

            let area = cgRect.width * cgRect.height
            if area > bestArea {
                bestArea = area
                let winNum = (item[kCGWindowNumber as String] as? NSNumber)?.intValue ?? 0
                let nsRect = cgRectToNSRect(cgRect)
                let screen = bestMatchingScreen(for: nsRect) ?? NSScreen.main ?? NSScreen.screens.first
                let isFull = screen.map { isWindowFullScreen(nsRect, on: $0) } ?? false
                let effectiveNSRect = (isFull ? screen?.frame : nil) ?? nsRect
                let isMax = !isFull && (screen.map { rectsClose(nsRect, $0.visibleFrame, tolerance: 8) } ?? false)
                let monId = screen.map { screenIdentifier($0) } ?? ""

                best = DetectedMacWindow(
                    windowNumber: winNum,
                    ownerPID: pid,
                    cgRect: cgRect,
                    nsRect: effectiveNSRect,
                    isMaximized: isMax,
                    isFullScreen: isFull,
                    monitorId: monId
                )
            }
        }
        return best
    }

    static func windowStillExists(windowNumber: Int, ownerPID: pid_t) -> DetectedMacWindow? {
        guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for item in infoList {
            let num = (item[kCGWindowNumber as String] as? NSNumber)?.intValue ?? -1
            let pid = pid_t((item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? -1)
            guard num == windowNumber, pid == ownerPID else { continue }
            guard let boundsDict = item[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict),
                  cgRect.width >= minWidth, cgRect.height >= minHeight else { continue }

            let nsRect = cgRectToNSRect(cgRect)
            let screen = bestMatchingScreen(for: nsRect) ?? NSScreen.main ?? NSScreen.screens.first
            let isFull = screen.map { isWindowFullScreen(nsRect, on: $0) } ?? false
            let effectiveNSRect = (isFull ? screen?.frame : nil) ?? nsRect
            let isMax = !isFull && (screen.map { rectsClose(nsRect, $0.visibleFrame, tolerance: 8) } ?? false)
            return DetectedMacWindow(
                windowNumber: num,
                ownerPID: pid,
                cgRect: cgRect,
                nsRect: effectiveNSRect,
                isMaximized: isMax,
                isFullScreen: isFull,
                monitorId: screen.map { screenIdentifier($0) } ?? ""
            )
        }
        return nil
    }

    // M6: Focus via readiness-detected PID
    static func focusAntigravity(detectedPID: pid_t?, bundleId: String) {
        if let pid = detectedPID, pid > 0,
           let app = NSRunningApplication(processIdentifier: pid) {
            app.activate(options: [.activateIgnoringOtherApps])
            return
        }
        if let app = runningAntigravityApps(bundleId: bundleId).first {
            app.activate(options: [.activateIgnoringOtherApps])
        }
    }

    // §3.2: Tier 0 (live preview window) + 3-tier initial placement in AppKit coordinates
    static func resolveInitialPlacement(config: SplashConfig, state: StateData, isPreview: Bool = false, targetBundleId: String = "") -> InitialMacPlacement {
        var livePlacement: InitialMacPlacement? = nil
        if isPreview {
            let bid = targetBundleId.isEmpty ? resolveTargetBundleId(config: config) : targetBundleId
            if let live = findAntigravityMainWindow(bundleId: bid) {
                let matched = bestMatchingScreen(for: live.nsRect) ?? NSScreen.main ?? NSScreen.screens.first
                if live.isFullScreen, let scr = matched {
                    livePlacement = InitialMacPlacement(nsRect: scr.frame, isMaximized: false, isFullScreen: true, source: "live-preview(fullscreen)")
                } else if live.isMaximized, let scr = matched {
                    livePlacement = InitialMacPlacement(nsRect: scr.visibleFrame, isMaximized: true, isFullScreen: false, source: "live-preview(maximized)")
                } else {
                    livePlacement = InitialMacPlacement(nsRect: live.nsRect, isMaximized: false, isFullScreen: false, source: "live-preview")
                }
            }
        }

        let predicted = livePlacement ?? resolveFromStateCache(state) ?? resolveFromAntigravityFiles()

        if config.windowMode.caseInsensitiveCompare("fullscreen") == .orderedSame {
            let screen = predicted.flatMap { bestMatchingScreen(for: $0.nsRect) }
                ?? screenAtMouseLocation()
                ?? NSScreen.main
                ?? NSScreen.screens.first
            let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            return InitialMacPlacement(
                nsRect: frame,
                isMaximized: false,
                isFullScreen: true,
                source: predicted.map { "fullscreen@\($0.source)" } ?? "fullscreen@cursor"
            )
        }

        if let p = predicted {
            return p
        }

        let screen = screenAtMouseLocation() ?? NSScreen.main ?? NSScreen.screens.first
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let ratio = CGFloat(max(0.3, min(1.0, config.defaultSizeRatio)))
        let w = max(minWidth, round(vf.width * ratio))
        let h = max(minHeight, round(vf.height * ratio))
        let x = vf.origin.x + round((vf.width - w) / 2.0)
        let y = vf.origin.y + round((vf.height - h) / 2.0)

        return InitialMacPlacement(
            nsRect: NSRect(x: x, y: y, width: w, height: h),
            isMaximized: false,
            isFullScreen: false,
            source: "fallback-ratio"
        )
    }

    private static func resolveFromStateCache(_ state: StateData) -> InitialMacPlacement? {
        guard let b = state.lastWindowBounds, b.isValidSize else { return nil }
        let cgRect = CGRect(x: b.x, y: b.y, width: b.width, height: b.height)
        let nsRect = cgRectToNSRect(cgRect)
        guard let matched = findScreenWithSufficientOverlap(nsRect, preferredId: b.monitorId) else {
            SplashLogger.shared.info("Cached lastWindowBounds failed >=50% monitor overlap; discarding.")
            return nil
        }
        if b.fullscreen {
            return InitialMacPlacement(nsRect: matched.frame, isMaximized: false, isFullScreen: true, source: "state-cache(fullscreen)")
        }
        if b.maximized {
            return InitialMacPlacement(nsRect: matched.visibleFrame, isMaximized: true, isFullScreen: false, source: "state-cache(maximized)")
        }
        return InitialMacPlacement(nsRect: nsRect, isMaximized: false, isFullScreen: false, source: "state-cache")
    }

    private static func resolveFromAntigravityFiles() -> InitialMacPlacement? {
        // 2a. Antigravity 2.0 window_state.json
        let wsURL = SplashPaths.antigravityUserDataDir.appendingPathComponent("window_state.json")
        if let data = try? Data(contentsOf: wsURL),
           let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            let x = (dict["x"] as? NSNumber)?.doubleValue ?? 0
            let y = (dict["y"] as? NSNumber)?.doubleValue ?? 0
            let w = (dict["width"] as? NSNumber)?.doubleValue ?? 0
            let h = (dict["height"] as? NSNumber)?.doubleValue ?? 0
            let isMax = (dict["isMaximized"] as? Bool) ?? false
            let isFull = (dict["isFullScreen"] as? Bool) ?? false
            if w >= 200 && h >= 150 {
                let nsRect = cgRectToNSRect(CGRect(x: x, y: y, width: w, height: h))
                if let matched = findScreenWithSufficientOverlap(nsRect, preferredId: nil) {
                    if isFull {
                        return InitialMacPlacement(nsRect: matched.frame, isMaximized: false, isFullScreen: true, source: "antigravity-window_state.json(fullscreen)")
                    }
                    if isMax {
                        return InitialMacPlacement(nsRect: matched.visibleFrame, isMaximized: true, isFullScreen: false, source: "antigravity-window_state.json(maximized)")
                    }
                    return InitialMacPlacement(nsRect: nsRect, isMaximized: false, isFullScreen: false, source: "antigravity-window_state.json")
                }
            }
        }

        // 2b. VS Code fallback: User/globalStorage/storage.json
        let stURL = SplashPaths.antigravityUserDataDir.appendingPathComponent("User/globalStorage/storage.json")
        if let data = try? Data(contentsOf: stURL),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let ws = root["windowsState"] as? [String: Any],
           let last = ws["lastActiveWindow"] as? [String: Any],
           let ui = last["uiState"] as? [String: Any] {
            let mode = (ui["mode"] as? NSNumber)?.intValue ?? 1
            let x = (ui["x"] as? NSNumber)?.doubleValue ?? 0
            let y = (ui["y"] as? NSNumber)?.doubleValue ?? 0
            let w = (ui["width"] as? NSNumber)?.doubleValue ?? 0
            let h = (ui["height"] as? NSNumber)?.doubleValue ?? 0
            if w >= 200 && h >= 150 {
                let nsRect = cgRectToNSRect(CGRect(x: x, y: y, width: w, height: h))
                if let matched = findScreenWithSufficientOverlap(nsRect, preferredId: nil) {
                    if mode == 3 {
                        return InitialMacPlacement(nsRect: matched.frame, isMaximized: false, isFullScreen: true, source: "vscode-storage.json(fullscreen)")
                    }
                    if mode == 0 {
                        return InitialMacPlacement(nsRect: matched.visibleFrame, isMaximized: true, isFullScreen: false, source: "vscode-storage.json(maximized)")
                    }
                    return InitialMacPlacement(nsRect: nsRect, isMaximized: false, isFullScreen: false, source: "vscode-storage.json")
                }
            }
        }
        return nil
    }

    // Coordinate conversion: CG (primary top-left origin) <-> NS (primary bottom-left origin)
    static func cgRectToNSRect(_ cg: CGRect) -> NSRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 900
        let nsY = primaryHeight - cg.origin.y - cg.size.height
        return NSRect(x: cg.origin.x, y: nsY, width: cg.size.width, height: cg.size.height)
    }

    static func nsRectToCGRect(_ ns: NSRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 900
        let cgY = primaryHeight - ns.origin.y - ns.size.height
        return CGRect(x: ns.origin.x, y: cgY, width: ns.size.width, height: ns.size.height)
    }

    private static func screenAtMouseLocation() -> NSScreen? {
        let loc = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(loc) }
    }

    private static func bestMatchingScreen(for rect: NSRect) -> NSScreen? {
        return findScreenWithSufficientOverlap(rect, preferredId: nil)
    }

    static func findScreenWithSufficientOverlap(_ rect: NSRect, preferredId: String?) -> NSScreen? {
        let targetArea = rect.width * rect.height
        guard targetArea > 0 else { return nil }
        var best: NSScreen? = nil
        var bestRatio: CGFloat = 0

        for screen in NSScreen.screens {
            let inter = rect.intersection(screen.frame)
            if inter.isNull || inter.width <= 0 || inter.height <= 0 { continue }
            let ratio = (inter.width * inter.height) / targetArea
            if ratio >= 0.5 {
                if let pref = preferredId, !pref.isEmpty, screenIdentifier(screen) == pref {
                    return screen
                }
                if ratio > bestRatio {
                    bestRatio = ratio
                    best = screen
                }
            }
        }
        return best
    }

    private static func screenIdentifier(_ screen: NSScreen) -> String {
        if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return "display-\(num.uint32Value)"
        }
        return ""
    }

    private static func isWindowFullScreen(_ nsRect: NSRect, on screen: NSScreen) -> Bool {
        if rectsClose(nsRect, screen.frame, tolerance: 4) {
            return true
        }
        // macOS Notch displays: native full-screen Space window height may exclude safeAreaInsets.top
        if #available(macOS 12.0, *) {
            let topInset = screen.safeAreaInsets.top
            if topInset > 0 {
                let notchAwareFrame = NSRect(
                    x: screen.frame.minX,
                    y: screen.frame.minY,
                    width: screen.frame.width,
                    height: screen.frame.height - topInset
                )
                if rectsClose(nsRect, notchAwareFrame, tolerance: 4) {
                    return true
                }
            }
        }
        return false
    }

    private static func rectsClose(_ a: NSRect, _ b: NSRect, tolerance: CGFloat) -> Bool {
        return abs(a.minX - b.minX) <= tolerance &&
               abs(a.minY - b.minY) <= tolerance &&
               abs(a.width - b.width) <= tolerance &&
               abs(a.height - b.height) <= tolerance
    }
}
