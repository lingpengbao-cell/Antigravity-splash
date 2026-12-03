import Foundation

struct ValidationErrorItem {
    let path: String
    let code: String
    let message: String
    let limit: Any?

    func toDict() -> [String: Any] {
        var d: [String: Any] = ["path": path, "code": code, "message": message]
        if let l = limit { d["limit"] = l }
        return d
    }
}

enum SchemaValidator {
    private static let allowedTypes: Set<String> = ["object", "boolean", "integer", "number", "string", "array"]

    static func validate(schema: [String: Any], value: Any?, path: String = "") -> [ValidationErrorItem] {
        var errors: [ValidationErrorItem] = []
        validateNode(schema: schema, value: value, path: path, errors: &errors)
        return errors
    }

    private static func isBool(_ value: Any) -> Bool {
        if let num = value as? NSNumber {
            return CFGetTypeID(num) == CFBooleanGetTypeID()
        }
        return value is Bool
    }

    private static func asInt(_ value: Any) -> Int64? {
        if isBool(value) || value is String { return nil }
        if let n = value as? NSNumber {
            let d = n.doubleValue
            if d.isFinite && abs(d - d.rounded()) < 1e-9 { return Int64(d.rounded()) }
        }
        return nil
    }

    private static func asDouble(_ value: Any) -> Double? {
        if isBool(value) || value is String { return nil }
        if let n = value as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        return nil
    }

    private static func validateNode(schema: [String: Any], value: Any?, path: String, errors: inout [ValidationErrorItem]) {
        guard let expected = schema["type"] as? String else { return }
        guard let val = value, !(val is NSNull) else {
            errors.append(ValidationErrorItem(path: path, code: "type", message: "Expected \(expected), got null", limit: expected))
            return
        }

        switch expected {
        case "boolean":
            if !isBool(val) {
                errors.append(ValidationErrorItem(path: path, code: "type", message: "Expected boolean", limit: "boolean"))
            }
        case "integer":
            guard let iv = asInt(val) else {
                errors.append(ValidationErrorItem(path: path, code: "type", message: "Expected integer", limit: "integer"))
                return
            }
            checkBounds(schema: schema, val: Double(iv), path: path, errors: &errors)
            checkEnum(schema: schema, val: iv, path: path, errors: &errors)
        case "number":
            guard let dv = asDouble(val) else {
                errors.append(ValidationErrorItem(path: path, code: "type", message: "Expected number", limit: "number"))
                return
            }
            checkBounds(schema: schema, val: dv, path: path, errors: &errors)
            checkEnum(schema: schema, val: dv, path: path, errors: &errors)
        case "string":
            guard let s = val as? String else {
                errors.append(ValidationErrorItem(path: path, code: "type", message: "Expected string", limit: "string"))
                return
            }
            if let minL = (schema["minLength"] as? NSNumber)?.intValue, s.count < minL {
                errors.append(ValidationErrorItem(path: path, code: "minLength", message: "Shorter than minLength \(minL)", limit: minL))
            }
            if let maxL = (schema["maxLength"] as? NSNumber)?.intValue, s.count > maxL {
                errors.append(ValidationErrorItem(path: path, code: "maxLength", message: "Longer than maxLength \(maxL)", limit: maxL))
            }
            if let pat = schema["pattern"] as? String,
               let regex = try? NSRegularExpression(pattern: pat) {
                let range = NSRange(location: 0, length: s.utf16.count)
                if regex.firstMatch(in: s, range: range) == nil {
                    errors.append(ValidationErrorItem(path: path, code: "pattern", message: "Does not match pattern \(pat)", limit: pat))
                }
            }
            checkEnum(schema: schema, val: s, path: path, errors: &errors)
        case "array":
            guard let arr = val as? [Any] else {
                errors.append(ValidationErrorItem(path: path, code: "type", message: "Expected array", limit: "array"))
                return
            }
            if let maxI = (schema["maxItems"] as? NSNumber)?.intValue, arr.count > maxI {
                errors.append(ValidationErrorItem(path: path, code: "maxItems", message: "Exceeds maxItems \(maxI)", limit: maxI))
            }
            if let itemSchema = schema["items"] as? [String: Any] {
                for (i, item) in arr.enumerated() {
                    let ip = path.isEmpty ? "[\(i)]" : "\(path)[\(i)]"
                    validateNode(schema: itemSchema, value: item, path: ip, errors: &errors)
                }
            }
        case "object":
            guard let dict = val as? [String: Any] else {
                errors.append(ValidationErrorItem(path: path, code: "type", message: "Expected object", limit: "object"))
                return
            }
            let props = schema["properties"] as? [String: Any]
            let disallowAdd = (schema["additionalProperties"] as? Bool) == false
            for (k, v) in dict {
                let cp = path.isEmpty ? k : "\(path).\(k)"
                if let pSchema = props?[k] as? [String: Any] {
                    validateNode(schema: pSchema, value: v, path: cp, errors: &errors)
                } else if disallowAdd {
                    errors.append(ValidationErrorItem(path: cp, code: "additionalProperties", message: "Unknown property '\(k)'", limit: false))
                }
            }
        default:
            break
        }
    }

    private static func checkBounds(schema: [String: Any], val: Double, path: String, errors: inout [ValidationErrorItem]) {
        if let min = (schema["minimum"] as? NSNumber)?.doubleValue, val < min {
            errors.append(ValidationErrorItem(path: path, code: "minimum", message: "Value \(val) < minimum \(min)", limit: min))
        }
        if let max = (schema["maximum"] as? NSNumber)?.doubleValue, val > max {
            errors.append(ValidationErrorItem(path: path, code: "maximum", message: "Value \(val) > maximum \(max)", limit: max))
        }
    }

    private static func checkEnum(schema: [String: Any], val: Any, path: String, errors: inout [ValidationErrorItem]) {
        guard let allowed = schema["enum"] as? [Any] else { return }
        for a in allowed {
            if String(describing: val) == String(describing: a) { return }
        }
        errors.append(ValidationErrorItem(path: path, code: "enum", message: "Value not in allowed enum", limit: allowed))
    }

    static func extractDefaults(schema: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        guard let props = schema["properties"] as? [String: Any] else { return out }
        for (k, v) in props {
            guard let ps = v as? [String: Any] else { continue }
            if let def = ps["default"] {
                out[k] = def
            } else if (ps["type"] as? String) == "object" {
                out[k] = extractDefaults(schema: ps)
            }
        }
        return out
    }

    static func mergeAndSanitize(schema: [String: Any], userValues: [String: Any]?, warnings: inout [String], prefix: String = "") -> [String: Any] {
        var out = extractDefaults(schema: schema)
        guard let u = userValues else { return out }
        let props = schema["properties"] as? [String: Any]
        let disallowAdd = (schema["additionalProperties"] as? Bool) == false
        for (k, v) in u {
            let p = prefix.isEmpty ? k : "\(prefix).\(k)"
            guard let ps = props?[k] as? [String: Any] else {
                if disallowAdd { warnings.append("Dropped unknown key: \(p)") }
                else { out[k] = v }
                continue
            }
            if (ps["type"] as? String) == "object", ps["properties"] != nil {
                if let sub = v as? [String: Any] {
                    out[k] = mergeAndSanitize(schema: ps, userValues: sub, warnings: &warnings, prefix: p)
                } else {
                    warnings.append("Invalid object at \(p); using default")
                }
            } else {
                let errs = validate(schema: ps, value: v, path: p)
                if errs.isEmpty { out[k] = v }
                else { warnings.append("Invalid value at \(p): \(errs[0].message); using default") }
            }
        }
        return out
    }

    static func validateSchemaDefinition(_ schema: [String: Any]) -> String? {
        guard (schema["type"] as? String) == "object" else { return "Schema root type must be 'object'" }
        guard let props = schema["properties"] as? [String: Any] else { return nil }
        for (k, v) in props {
            guard let p = v as? [String: Any] else { return "Property '\(k)' schema must be an object" }
            guard let t = p["type"] as? String, allowedTypes.contains(t) else { return "Property '\(k)' has unsupported type" }
            guard let def = p["default"] else { return "Property '\(k)' missing 'default'" }
            if t == "array", let items = p["items"] as? [String: Any], (items["type"] as? String) != "string" {
                return "Property '\(k)' array items must be string"
            }
            let errs = validate(schema: p, value: def, path: k)
            if !errs.isEmpty { return "Property '\(k)' default invalid: \(errs[0].message)" }
        }
        return nil
    }
}
