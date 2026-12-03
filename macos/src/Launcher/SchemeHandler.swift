import Foundation
import WebKit

final class AgSplashSchemeHandler: NSObject, WKURLSchemeHandler {
    private let assetsRoot: URL
    private let userRoot: URL

    init(assetsRoot: URL, userRoot: URL) {
        self.assetsRoot = assetsRoot.standardizedFileURL
        self.userRoot = userRoot.standardizedFileURL
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let host = url.host else {
            fail(urlSchemeTask, code: 400)
            return
        }

        let baseRoot: URL
        if host == "assets" {
            baseRoot = assetsRoot
        } else if host == "user" {
            baseRoot = userRoot
        } else {
            fail(urlSchemeTask, code: 403)
            return
        }

        let relPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if relPath.contains("..") {
            fail(urlSchemeTask, code: 403)
            return
        }

        let targetURL = baseRoot.appendingPathComponent(relPath).standardizedFileURL
        let basePrefix = baseRoot.path.hasSuffix("/") ? baseRoot.path : (baseRoot.path + "/")
        guard targetURL.path.hasPrefix(basePrefix),
              let data = try? Data(contentsOf: targetURL) else {
            fail(urlSchemeTask, code: 404)
            return
        }

        let mime = mimeType(for: targetURL.pathExtension.lowercased())
        let headers: [String: String] = [
            "Content-Type": mime,
            "Content-Length": "\(data.count)",
            "Access-Control-Allow-Origin": "*",
            "Cache-Control": "no-store"
        ]
        guard let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
            fail(urlSchemeTask, code: 500)
            return
        }
        urlSchemeTask.didReceive(resp)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private func fail(_ task: WKURLSchemeTask, code: Int) {
        let err = NSError(domain: "AgSplashScheme", code: code, userInfo: nil)
        task.didFailWithError(err)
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
