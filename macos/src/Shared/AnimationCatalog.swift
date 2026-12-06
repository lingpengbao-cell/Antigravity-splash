import Foundation
import CryptoKit
import CoreFoundation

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

    func fingerprint() -> String {
        guard let entries = FileManager.default.enumerator(at: dirURL, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return version }
        var hash = SHA256()
        let files = entries.compactMap { $0 as? URL }.sorted { $0.path < $1.path }
        for file in files {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let data = try? Data(contentsOf: file) else { continue }
            hash.update(data: Data(file.path.dropFirst(dirURL.path.count).utf8))
            hash.update(data: Data([0]))
            hash.update(data: Data(SHA256.hash(data: data)))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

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
    static let defaultId = "gemini-hello"
    static let offlineId = "pulse-dots"

    static func offlineFallback(_ catalog: [AnimationInfo]) -> AnimationInfo? {
        catalog.first { $0.valid && $0.id == offlineId && $0.source == "builtin" }
    }

    private static func runtimeVersion(_ value: String) -> [Int]? {
        let version = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^v?(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$"#
        guard version.range(of: pattern, options: .regularExpression) != nil else { return nil }
        let core = version.trimmingCharacters(in: CharacterSet(charactersIn: "v"))
            .components(separatedBy: CharacterSet(charactersIn: "-+"))[0]
        return core.components(separatedBy: ".").compactMap(Int.init)
    }

    private static func nonempty(_ value: Any?) -> Bool {
        guard let text = value as? String else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func boundedFile(_ url: URL, limit: Int = 10 * 1024 * 1024) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, let size = values.fileSize else { return false }
        return size > 0 && size <= limit
    }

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
            guard safeRelative(base: root, rel: name)?.path == root.resolvingSymlinksInPath().appendingPathComponent(name).path else {
                out.append(AnimationInfo(id: name, dirURL: dir, source: source, invalidReason: "Unsafe package path"))
                continue
            }
            let info = loadAndValidate(dir: dir, dirName: name, source: source, builtInIds: builtInIds)
            if source == "builtin" && info.valid { builtInIds.insert(info.id) }
            out.append(info)
        }
    }

    private static func loadAndValidate(dir: URL, dirName: String, source: String, builtInIds: Set<String>) -> AnimationInfo {
        var info = AnimationInfo(id: dirName, dirURL: dir, source: source, name: dirName)
        guard let manifestURL = safeRelative(base: dir, rel: "manifest.json"), boundedFile(manifestURL),
              let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            info.invalidReason = "Missing or invalid manifest.json"
            return info
        }
        info.manifest = manifest
        guard let schemaVersion = manifest["schemaVersion"] as? NSNumber,
              let apiVersion = manifest["apiVersion"] as? NSNumber,
              CFGetTypeID(schemaVersion) != CFBooleanGetTypeID(), CFGetTypeID(apiVersion) != CFBooleanGetTypeID(),
              schemaVersion.doubleValue == 1, apiVersion.doubleValue == 1 else {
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
        let name = manifest["name"]
        guard nonempty(name) || (name as? [String: Any])?.values.contains(where: nonempty) == true else {
            info.invalidReason = "Missing or empty name"
            return info
        }
        info.name = name ?? dirName
        if let d = manifest["description"] { info.description = d }
        guard let ver = manifest["version"] as? String, nonempty(ver) else {
            info.invalidReason = "Missing version"
            return info
        }
        info.version = ver
        if let minimum = manifest["minRuntime"], !(minimum is NSNull), minimum as? String != "" {
            guard let required = (minimum as? String).flatMap(runtimeVersion),
                  let runtime = runtimeVersion(SplashPaths.appVersion),
                  !runtime.lexicographicallyPrecedes(required) else {
                info.invalidReason = "Incompatible minRuntime"
                return info
            }
        }
        let entry: String
        if let value = manifest["entry"], !(value is NSNull) {
            guard let path = value as? String else {
                info.invalidReason = "Entry must be a relative path"
                return info
            }
            entry = nonempty(path) ? path : "animation.js"
        } else { entry = "animation.js" }
        guard let entryURL = safeRelative(base: dir, rel: entry), boundedFile(entryURL) else {
            info.invalidReason = "Entry file missing or unsafe path"
            return info
        }
        info.entry = entry
        if let thumbnail = manifest["thumbnail"], !(thumbnail is NSNull) {
            guard let thumb = thumbnail as? String, let url = safeRelative(base: dir, rel: thumb),
                  boundedFile(url, limit: 256 * 1024) else {
                info.invalidReason = "Thumbnail missing, oversized or unsafe"
                return info
            }
            info.thumbnailURL = url
        }
        if let styles = manifest["styles"], !(styles is NSNull) {
            guard let list = styles as? [String], list.allSatisfy({ path in
                safeRelative(base: dir, rel: path).map { boundedFile($0) } == true
            }) else {
                info.invalidReason = "Style missing, oversized or unsafe"
                return info
            }
        }
        if let ui = manifest["ui"] as? [String: Any], let behavior = ui["skipBehavior"],
           !["anywhere", "buttonOnly"].contains(behavior as? String ?? "") {
            info.invalidReason = "Invalid ui.skipBehavior"
            return info
        }
        for (section, key, range) in [("exit", "fadeStartAt", 0.0...0.95), ("preload", "timeoutMs", 100.0...2000.0)] {
            if let values = manifest[section] as? [String: Any], let value = values[key] {
                guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      range.contains(number.doubleValue) else {
                    info.invalidReason = "Invalid \(section).\(key)"
                    return info
                }
            }
        }
        let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        var bytes = 0
        while let url = files?.nextObject() as? URL {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                  values.isSymbolicLink != true else {
                info.invalidReason = "Unsafe package resource"
                return info
            }
            if values.isRegularFile == true { bytes += values.fileSize ?? 0 }
            if bytes > 20 * 1024 * 1024 {
                info.invalidReason = "Animation pack exceeds 20MB"
                return info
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
        if let value = manifest["params"], !(value is NSNull) {
            guard let params = value as? [String: Any] else {
                info.invalidReason = "Invalid params schema"
                return info
            }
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
        guard nonempty(rel), !rel.hasPrefix("/"), !rel.contains("\\"), !rel.contains(":"),
              !rel.split(separator: "/").contains("..") else { return nil }
        let root = base.resolvingSymlinksInPath().standardizedFileURL
        let candidate = root.appendingPathComponent(rel).resolvingSymlinksInPath().standardizedFileURL
        return candidate.path.hasPrefix(root.path + "/") ? candidate : nil
    }

    static func selectAnimation(catalog: [AnimationInfo], config: SplashConfig, state: inout StateData, cliOverride: String?, previewMode: Bool) -> (AnimationInfo?, Bool) {
        let valid = catalog.filter { $0.valid }
        guard !valid.isEmpty else { return (nil, false) }
        let byId = Dictionary(uniqueKeysWithValues: valid.map { ($0.id, $0) })
        let fallback = byId[defaultId] ?? offlineFallback(catalog) ?? valid[0]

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
