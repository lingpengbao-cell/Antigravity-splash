import Foundation

struct AnimationInfo {
    var id: String
    var dirURL: URL
    var source: String // builtin | user
    var valid: Bool = false
    var invalidReason: String = ""
    var manifest: [String: Any] = [:]
    var entry: String = "animation.js"
    var thumbnailURL: URL? = nil
    var version: String = ""
    var name: Any = ""
    var description: Any = ""
    var modes: [String] = []
    var timingsSchema: [String: Any]? = nil
    var paramsSchema: [String: Any]? = nil

    var baseUrl: String {
        if source == "user" { return "agsplash://user/\(id)/" }
        return "agsplash://assets/animations/\(id)/"
    }

    func buildResolvedSpec(config: SplashConfig) -> [String: Any] {
        var warnings: [String] = []
        let ov = config.animOverrides[id]
        let timings = timingsSchema.map { SchemaValidator.mergeAndSanitize(schema: $0, userValues: ov?["timings"], warnings: &warnings) } ?? [:]
        let params = paramsSchema.map { SchemaValidator.mergeAndSanitize(schema: $0, userValues: ov?["params"], warnings: &warnings) } ?? [:]
        return [
            "id": id,
            "baseUrl": baseUrl,
            "entry": entry,
            "manifest": manifest,
            "params": params,
            "timings": timings
        ]
    }
}

enum AnimationCatalog {
    static func scanAll() -> [AnimationInfo] {
        var result: [AnimationInfo] = []
        var builtInIds: Set<String> = []
        scanDir(SplashPaths.builtInAnimationsDir, source: "builtin", builtInIds: &builtInIds, out: &result)
        scanDir(SplashPaths.userAnimationsDir, source: "user", builtInIds: &builtInIds, out: &result)
        return result.sorted { a, b in
            if a.id == "gemini-hello" && b.id != "gemini-hello" { return true }
            if b.id == "gemini-hello" && a.id != "gemini-hello" { return false }
            if a.id == "pulse-dots" && b.id != "pulse-dots" { return true }
            if b.id == "pulse-dots" && a.id != "pulse-dots" { return false }
            return a.id < b.id
        }
    }

    private static func scanDir(_ root: URL, source: String, builtInIds: inout Set<String>, out: inout [AnimationInfo]) {
        guard let entries = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return }
        for dir in entries {
            let name = dir.lastPathComponent
            if name.hasPrefix("_") { continue }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let info = loadAndValidate(dir: dir, dirName: name, source: source, builtInIds: builtInIds)
            if source == "builtin" && info.valid { builtInIds.insert(info.id) }
            out.append(info)
        }
    }

    private static func loadAndValidate(dir: URL, dirName: String, source: String, builtInIds: Set<String>) -> AnimationInfo {
        var info = AnimationInfo(id: dirName, dirURL: dir, source: source, name: dirName)
        let manifestURL = dir.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            info.invalidReason = "Missing or invalid manifest.json"
            return info
        }
        info.manifest = manifest
        guard (manifest["schemaVersion"] as? NSNumber)?.intValue == 1,
              (manifest["apiVersion"] as? NSNumber)?.intValue == 1 else {
            info.invalidReason = "Unsupported schemaVersion/apiVersion"
            return info
        }
        guard let id = manifest["id"] as? String, id == dirName,
              id.range(of: "^[a-z0-9][a-z0-9-]{1,40}$", options: .regularExpression) != nil else {
            info.invalidReason = "Invalid id or id mismatch with directory name"
            return info
        }
        if source == "user" && builtInIds.contains(id) {
            info.invalidReason = "duplicate-id"
            return info
        }
        info.id = id
        if let n = manifest["name"] { info.name = n }
        if let d = manifest["description"] { info.description = d }
        guard let ver = manifest["version"] as? String, !ver.isEmpty else {
            info.invalidReason = "Missing version"
            return info
        }
        info.version = ver
        let entry = (manifest["entry"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "animation.js"
        guard let entryURL = safeRelative(base: dir, rel: entry), FileManager.default.fileExists(atPath: entryURL.path) else {
            info.invalidReason = "Entry file missing or unsafe path"
            return info
        }
        info.entry = entry
        if let thumb = manifest["thumbnail"] as? String, !thumb.isEmpty {
            if let tu = safeRelative(base: dir, rel: thumb), FileManager.default.fileExists(atPath: tu.path) {
                info.thumbnailURL = tu
            }
        }
        guard let modes = manifest["modes"] as? [String], modes.contains("full") else {
            info.invalidReason = "'modes' must include 'full'"
            return info
        }
        info.modes = modes
        guard let timings = manifest["timings"] as? [String: Any], SchemaValidator.validateSchemaDefinition(timings) == nil else {
            info.invalidReason = "Invalid timings schema"
            return info
        }
        info.timingsSchema = timings
        if let params = manifest["params"] as? [String: Any] {
            if let err = SchemaValidator.validateSchemaDefinition(params) {
                info.invalidReason = "Invalid params schema: \(err)"
                return info
            }
            info.paramsSchema = params
        }
        info.valid = true
        return info
    }

    static func safeRelative(base: URL, rel: String) -> URL? {
        if rel.hasPrefix("/") || rel.contains("..") { return nil }
        let stdBase = base.standardizedFileURL.path + "/"
        let cand = base.appendingPathComponent(rel).standardizedFileURL
        return cand.path.hasPrefix(stdBase) ? cand : nil
    }

    static func selectAnimation(catalog: [AnimationInfo], config: SplashConfig, state: inout StateData, cliOverride: String?, previewMode: Bool) -> (AnimationInfo?, Bool) {
        let valid = catalog.filter { $0.valid }
        guard !valid.isEmpty else { return (nil, false) }
        let byId = Dictionary(uniqueKeysWithValues: valid.map { ($0.id, $0) })
        let fallback = byId["gemini-hello"] ?? byId["pulse-dots"] ?? valid[0]

        if let ov = cliOverride, !ov.isEmpty { return (byId[ov] ?? fallback, false) }
        let sel = config.animSelection
        if sel == "fixed" { return (byId[config.animActive] ?? fallback, false) }

        var pool = config.animPool.compactMap { byId[$0] }
        if pool.isEmpty { pool = valid }

        if sel == "random" {
            let candidates = (pool.count >= 2 && !state.lastAnimationId.isEmpty) ? pool.filter { $0.id != state.lastAnimationId } : pool
            return (candidates.randomElement() ?? fallback, false)
        }
        if sel == "sequence" {
            let picked = pool[state.animationCursor % pool.count]
            if !previewMode {
                state.animationCursor += 1
                return (picked, true)
            }
            return (picked, false)
        }
        if sel == "daily" {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd"
            let key = fmt.string(from: Date())
            var hash: UInt32 = 2166136261
            for b in key.utf8 { hash ^= UInt32(b); hash = hash &* 16777619 }
            return (pool[Int(hash % UInt32(pool.count))], false)
        }
        return (fallback, false)
    }

    static func readThumbnailDataUri(_ info: AnimationInfo) -> String {
        guard let u = info.thumbnailURL, let data = try? Data(contentsOf: u) else { return "" }
        let ext = u.pathExtension.lowercased()
        let mime = ext == "svg" ? "image/svg+xml" : (ext == "webp" ? "image/webp" : "image/png")
        return "data:\(mime);base64,\(data.base64EncodedString())"
    }
}
