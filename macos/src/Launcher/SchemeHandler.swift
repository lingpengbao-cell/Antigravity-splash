import Foundation
import WebKit

final class AgSplashSchemeHandler: NSObject, WKURLSchemeHandler {
    private let assetsRoot: URL
    private let userRoot: URL
    private let entryURL: URL
    private let readQueue = DispatchQueue(label: "local.antigravity.splash.resources", qos: .userInitiated)
    private var pending: [ObjectIdentifier: UUID] = [:]
    private static let assetLimit = 10 * 1024 * 1024

    init(assetsRoot: URL, userRoot: URL, entryURL: URL) {
        self.assetsRoot = assetsRoot.resolvingSymlinksInPath().standardizedFileURL
        self.userRoot = userRoot.resolvingSymlinksInPath().standardizedFileURL
        self.entryURL = entryURL
        super.init()
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return fail(task, code: 400) }
        let key = ObjectIdentifier(task)
        let token = UUID()
        pending[key] = token
        readQueue.async { [weak self] in
            guard let self = self else { return }
            let (status, type, data) = self.read(url)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.pending[key] == token else { return }
                // Fail the entry navigation explicitly. HTTP-style errors remain visible to asset fetches.
                if url == self.entryURL && (status >= 400 || data.isEmpty) {
                    self.pending.removeValue(forKey: key)
                    self.fail(task, code: status >= 400 ? status : 500)
                    return
                }
                guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": type, "Content-Length": String(data.count),
                                   "Access-Control-Allow-Origin": "*", "Cache-Control": "no-store"]) else {
                    self.pending.removeValue(forKey: key)
                    self.fail(task, code: 500)
                    return
                }
                task.didReceive(response)
                guard self.pending[key] == token else { return }
                if !data.isEmpty { task.didReceive(data) }
                guard self.pending.removeValue(forKey: key) == token else { return }
                task.didFinish()
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        pending.removeValue(forKey: ObjectIdentifier(task))
    }

    private func read(_ url: URL) -> (Int, String, Data) {
        let failureType = "text/plain"
        let parts = url.path.split(separator: "/")
        let base: URL
        let relative: String
        switch url.host {
        case "assets":
            base = assetsRoot
            relative = parts.joined(separator: "/")
        case "user":
            guard parts.count >= 2, let pack = parts.first,
                  let root = AnimationCatalog.safeRelative(base: userRoot, rel: String(pack)),
                  root.path == userRoot.appendingPathComponent(String(pack)).path else {
                return (403, failureType, Data())
            }
            base = root
            relative = parts.dropFirst().joined(separator: "/")
        default:
            return (403, failureType, Data())
        }
        guard let target = AnimationCatalog.safeRelative(base: base, rel: relative) else {
            return (403, failureType, Data())
        }
        let fd = open(target.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return (errno == ELOOP ? 403 : 404, failureType, Data()) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var statbuf = stat()
        guard fstat(fd, &statbuf) == 0, statbuf.st_mode & S_IFMT == S_IFREG else { return (403, failureType, Data()) }
        var physical = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var physicalRoot = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &physical) == 0,
              realpath(base.path, &physicalRoot) != nil,
              String(cString: physical).hasPrefix(String(cString: physicalRoot) + "/") else {
            return (403, failureType, Data())
        }
        guard statbuf.st_size <= Self.assetLimit else { return (413, failureType, Data()) }
        do {
            let data = try handle.read(upToCount: Self.assetLimit + 1) ?? Data()
            guard data.count <= Self.assetLimit else { return (413, failureType, Data()) }
            return (200, mimeType(for: target.pathExtension.lowercased()), data)
        } catch {
            return (404, failureType, Data())
        }
    }

    private func fail(_ task: WKURLSchemeTask, code: Int) {
        task.didFailWithError(NSError(domain: "AgSplashScheme", code: code))
    }

    private func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "webp": return "image/webp"
        case "jpg", "jpeg": return "image/jpeg"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        default: return "application/octet-stream"
        }
    }
}
