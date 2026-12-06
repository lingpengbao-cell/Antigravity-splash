import Cocoa

final class TestHost: NSObject, NSApplicationDelegate {
    private let activationMarker: URL
    private var window: NSWindow?

    init(activationMarker: URL) {
        self.activationMarker = activationMarker
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 640, height: 420),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "Antigravity Splash test host"
        window.orderFront(nil)
        self.window = window
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { NSApp.terminate(nil) }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        try? Data("focus received\n".utf8).write(to: activationMarker, options: .atomic)
        NSApp.terminate(nil)
    }
}

@main
enum HostMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let marker = URL(fileURLWithPath: CommandLine.arguments[1])
        let delegate = TestHost(activationMarker: marker)
        app.delegate = delegate
        app.run()
    }
}
