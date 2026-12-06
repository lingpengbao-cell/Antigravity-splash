import Foundation

@main
struct StateWorker {
    static func main() throws {
        switch CommandLine.arguments[1] {
        case "lock":
            try withFileLock(SplashPaths.configLockURL) {
                print("locked")
                fflush(stdout)
                Thread.sleep(forTimeInterval: 5)
            }
        case "increment":
            for _ in 0..<50 {
                try StateStore.update { state in
                    state.incrementPlayCount("pulse-dots")
                    state.animationCursor += 1
                }
            }
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
}
