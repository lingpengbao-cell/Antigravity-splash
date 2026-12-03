using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.Text.RegularExpressions;

namespace AntigravitySplashLauncher
{
    internal sealed class ValidationError
    {
        public string Path = "";
        public string Code = "";
        public string Message = "";
        public object Limit = null;

        public Dictionary<string, object> ToDict()
        {
            var d = new Dictionary<string, object>
            {
                { "path", Path ?? "" },
                { "code", Code ?? "" },
                { "message", Message ?? "" }
            };
            if (Limit != null) d["limit"] = Limit;
            return d;
        }
    }

    internal static class SchemaValidator
    {
        private static readonly HashSet<string> AllowedTypes = new HashSet<string>(StringComparer.Ordinal)
        {
            "object", "boolean", "integer", "number", "string", "array"
        };

        public static List<ValidationError> Validate(Dictionary<string, object> schema, object value, string path = "")
        {
            var errors = new List<ValidationError>();
            if (schema == null) return errors;
            ValidateNode(schema, value, path ?? "", errors);
            return errors;
        }

        private static void ValidateNode(Dictionary<string, object> schema, object value, string path, List<ValidationError> errors)
        {
            string expectedType = GetString(schema, "type");
            if (string.IsNullOrEmpty(expectedType)) return;

            if (value == null)
            {
                errors.Add(new ValidationError { Path = path, Code = "type", Message = "Expected " + expectedType + ", got null", Limit = expectedType });
                return;
            }

            switch (expectedType)
            {
                case "boolean":
                    if (!(value is bool))
                    {
                        errors.Add(new ValidationError { Path = path, Code = "type", Message = "Expected boolean", Limit = "boolean" });
                    }
                    else
                    {
                        CheckEnum(schema, value, path, errors);
                    }
                    break;

                case "integer":
                {
                    long intVal;
                    if (!TryGetInteger(value, out intVal))
                    {
                        errors.Add(new ValidationError { Path = path, Code = "type", Message = "Expected integer", Limit = "integer" });
                        return;
                    }
                    CheckNumericBounds(schema, (double)intVal, path, errors);
                    CheckEnum(schema, intVal, path, errors);
                    break;
                }

                case "number":
                {
                    double numVal;
                    if (!TryGetNumber(value, out numVal))
                    {
                        errors.Add(new ValidationError { Path = path, Code = "type", Message = "Expected number", Limit = "number" });
                        return;
                    }
                    CheckNumericBounds(schema, numVal, path, errors);
                    CheckEnum(schema, numVal, path, errors);
                    break;
                }

                case "string":
                {
                    var s = value as string;
                    if (s == null)
                    {
                        errors.Add(new ValidationError { Path = path, Code = "type", Message = "Expected string", Limit = "string" });
                        return;
                    }
                    double minLen;
                    if (TryGetSchemaNumber(schema, "minLength", out minLen) && s.Length < (int)minLen)
                    {
                        errors.Add(new ValidationError { Path = path, Code = "minLength", Message = "String shorter than minLength " + (int)minLen, Limit = (int)minLen });
                    }
                    double maxLen;
                    if (TryGetSchemaNumber(schema, "maxLength", out maxLen) && s.Length > (int)maxLen)
                    {
                        errors.Add(new ValidationError { Path = path, Code = "maxLength", Message = "String longer than maxLength " + (int)maxLen, Limit = (int)maxLen });
                    }
                    string pat = GetString(schema, "pattern");
                    if (!string.IsNullOrEmpty(pat))
                    {
                        try
                        {
                            if (!Regex.IsMatch(s, pat))
                            {
                                errors.Add(new ValidationError { Path = path, Code = "pattern", Message = "String does not match pattern " + pat, Limit = pat });
                            }
                        }
                        catch { }
                    }
                    CheckEnum(schema, s, path, errors);
                    break;
                }

                case "array":
                {
                    var list = AsObjectList(value);
                    if (list == null)
                    {
                        errors.Add(new ValidationError { Path = path, Code = "type", Message = "Expected array", Limit = "array" });
                        return;
                    }
                    double maxItems;
                    if (TryGetSchemaNumber(schema, "maxItems", out maxItems) && list.Count > (int)maxItems)
                    {
                        errors.Add(new ValidationError { Path = path, Code = "maxItems", Message = "Array exceeds maxItems " + (int)maxItems, Limit = (int)maxItems });
                    }
                    var itemSchema = GetDict(schema, "items");
                    if (itemSchema != null)
                    {
                        for (int i = 0; i < list.Count; i++)
                        {
                            string itemPath = string.IsNullOrEmpty(path) ? ("[" + i + "]") : (path + "[" + i + "]");
                            ValidateNode(itemSchema, list[i], itemPath, errors);
                        }
                    }
                    break;
                }

                case "object":
                {
                    var dict = value as Dictionary<string, object>;
                    if (dict == null)
                    {
                        errors.Add(new ValidationError { Path = path, Code = "type", Message = "Expected object", Limit = "object" });
                        return;
                    }
                    var props = GetDict(schema, "properties");
                    bool disallowAdditional = schema.ContainsKey("additionalProperties") &&
                                              schema["additionalProperties"] is bool &&
                                              !(bool)schema["additionalProperties"];
                    foreach (var kv in dict)
                    {
                        string childPath = string.IsNullOrEmpty(path) ? kv.Key : (path + "." + kv.Key);
                        if (props != null && props.ContainsKey(kv.Key))
                        {
                            var childSchema = props[kv.Key] as Dictionary<string, object>;
                            if (childSchema != null)
                            {
                                ValidateNode(childSchema, kv.Value, childPath, errors);
                            }
                        }
                        else if (disallowAdditional)
                        {
                            errors.Add(new ValidationError
                            {
                                Path = childPath,
                                Code = "additionalProperties",
                                Message = "Unknown property '" + kv.Key + "'",
                                Limit = false
                            });
                        }
                    }
                    break;
                }
            }
        }

        private static void CheckNumericBounds(Dictionary<string, object> schema, double val, string path, List<ValidationError> errors)
        {
            double min;
            if (TryGetSchemaNumber(schema, "minimum", out min) && val < min)
            {
                errors.Add(new ValidationError { Path = path, Code = "minimum", Message = "Value " + val.ToString(CultureInfo.InvariantCulture) + " is less than minimum " + min.ToString(CultureInfo.InvariantCulture), Limit = min });
            }
            double max;
            if (TryGetSchemaNumber(schema, "maximum", out max) && val > max)
            {
                errors.Add(new ValidationError { Path = path, Code = "maximum", Message = "Value " + val.ToString(CultureInfo.InvariantCulture) + " exceeds maximum " + max.ToString(CultureInfo.InvariantCulture), Limit = max });
            }
        }

        private static void CheckEnum(Dictionary<string, object> schema, object val, string path, List<ValidationError> errors)
        {
            object enumObj;
            if (!schema.TryGetValue("enum", out enumObj) || enumObj == null) return;
            var allowed = AsObjectList(enumObj);
            if (allowed == null) return;
            foreach (var a in allowed)
            {
                if (ValuesEqual(val, a)) return;
            }
            errors.Add(new ValidationError { Path = path, Code = "enum", Message = "Value is not one of the allowed enum values", Limit = allowed.ToArray() });
        }

        public static Dictionary<string, object> ExtractDefaults(Dictionary<string, object> objectSchema)
        {
            var result = new Dictionary<string, object>();
            if (objectSchema == null) return result;
            var props = GetDict(objectSchema, "properties");
            if (props == null) return result;
            foreach (var kv in props)
            {
                var propSchema = kv.Value as Dictionary<string, object>;
                if (propSchema == null) continue;
                string type = GetString(propSchema, "type");
                if (propSchema.ContainsKey("default"))
                {
                    result[kv.Key] = DeepClone(propSchema["default"]);
                }
                else if (type == "object")
                {
                    result[kv.Key] = ExtractDefaults(propSchema);
                }
            }
            return result;
        }

        /// <summary>
        /// Merges defaults from schema with user values; invalid fields fall back to default and emit warnings.
        /// Unknown keys when additionalProperties=false are dropped with warnings.
        /// </summary>
        public static Dictionary<string, object> MergeAndSanitize(
            Dictionary<string, object> objectSchema,
            Dictionary<string, object> userValues,
            List<string> warnings,
            string prefix = "")
        {
            var result = ExtractDefaults(objectSchema);
            if (objectSchema == null || userValues == null) return result;
            var props = GetDict(objectSchema, "properties");
            bool disallowAdditional = objectSchema.ContainsKey("additionalProperties") &&
                                      objectSchema["additionalProperties"] is bool &&
                                      !(bool)objectSchema["additionalProperties"];

            foreach (var kv in userValues)
            {
                string path = string.IsNullOrEmpty(prefix) ? kv.Key : (prefix + "." + kv.Key);
                if (props == null || !props.ContainsKey(kv.Key))
                {
                    if (disallowAdditional)
                    {
                        if (warnings != null) warnings.Add("Dropped unknown key: " + path);
                    }
                    else
                    {
                        result[kv.Key] = DeepClone(kv.Value);
                    }
                    continue;
                }

                var propSchema = props[kv.Key] as Dictionary<string, object>;
                if (propSchema == null)
                {
                    result[kv.Key] = DeepClone(kv.Value);
                    continue;
                }

                string type = GetString(propSchema, "type");
                if (type == "object" && propSchema.ContainsKey("properties"))
                {
                    var subDict = kv.Value as Dictionary<string, object>;
                    if (subDict != null)
                    {
                        result[kv.Key] = MergeAndSanitize(propSchema, subDict, warnings, path);
                    }
                    else
                    {
                        if (warnings != null) warnings.Add("Invalid object at " + path + "; using default.");
                    }
                }
                else
                {
                    var errs = Validate(propSchema, kv.Value, path);
                    if (errs.Count == 0)
                    {
                        result[kv.Key] = NormalizeValue(type, kv.Value);
                    }
                    else
                    {
                        if (warnings != null) warnings.Add("Invalid value at " + path + " (" + errs[0].Message + "); using default.");
                    }
                }
            }

            return result;
        }

        /// <summary>
        /// Validates that a manifest's timings/params schema conforms to SPEC §5.1 subset and every property has a default.
        /// </summary>
        public static bool ValidateSchemaDefinition(Dictionary<string, object> schema, out string error)
        {
            error = null;
            if (schema == null) return true;
            if (GetString(schema, "type") != "object")
            {
                error = "Schema root type must be 'object'";
                return false;
            }
            var props = GetDict(schema, "properties");
            if (props == null) return true;
            foreach (var kv in props)
            {
                var p = kv.Value as Dictionary<string, object>;
                if (p == null)
                {
                    error = "Property '" + kv.Key + "' schema must be an object";
                    return false;
                }
                string t = GetString(p, "type");
                if (string.IsNullOrEmpty(t) || !AllowedTypes.Contains(t))
                {
                    error = "Property '" + kv.Key + "' has unsupported type '" + t + "'";
                    return false;
                }
                if (!p.ContainsKey("default"))
                {
                    error = "Property '" + kv.Key + "' is missing required 'default'";
                    return false;
                }
                if (t == "array")
                {
                    var items = GetDict(p, "items");
                    if (items != null && GetString(items, "type") != "string")
                    {
                        error = "Property '" + kv.Key + "' array items must have type 'string'";
                        return false;
                    }
                }
                var defErrs = Validate(p, p["default"], kv.Key);
                if (defErrs.Count > 0)
                {
                    error = "Property '" + kv.Key + "' default fails validation: " + defErrs[0].Message;
                    return false;
                }
            }
            return true;
        }

        private static object NormalizeValue(string type, object val)
        {
            if (type == "integer")
            {
                long iv;
                if (TryGetInteger(val, out iv)) return (iv >= int.MinValue && iv <= int.MaxValue) ? (object)(int)iv : (object)iv;
            }
            else if (type == "number")
            {
                double dv;
                if (TryGetNumber(val, out dv)) return dv;
            }
            return DeepClone(val);
        }

        public static bool ValuesEqual(object a, object b)
        {
            if (ReferenceEquals(a, b)) return true;
            if (a == null || b == null) return false;
            double da, db;
            if (TryGetNumber(a, out da) && TryGetNumber(b, out db))
            {
                return Math.Abs(da - db) < 1e-9;
            }
            var la = AsObjectList(a);
            var lb = AsObjectList(b);
            if (la != null && lb != null)
            {
                if (la.Count != lb.Count) return false;
                for (int i = 0; i < la.Count; i++)
                {
                    if (!ValuesEqual(la[i], lb[i])) return false;
                }
                return true;
            }
            var dicta = a as Dictionary<string, object>;
            var dictb = b as Dictionary<string, object>;
            if (dicta != null && dictb != null)
            {
                if (dicta.Count != dictb.Count) return false;
                foreach (var kv in dicta)
                {
                    object bv;
                    if (!dictb.TryGetValue(kv.Key, out bv) || !ValuesEqual(kv.Value, bv)) return false;
                }
                return true;
            }
            return Equals(a, b);
        }

        public static object DeepClone(object obj)
        {
            if (obj == null) return null;
            var d = obj as Dictionary<string, object>;
            if (d != null)
            {
                var copy = new Dictionary<string, object>(d.Count);
                foreach (var kv in d) copy[kv.Key] = DeepClone(kv.Value);
                return copy;
            }
            var list = AsObjectList(obj);
            if (list != null)
            {
                var copy = new List<object>(list.Count);
                foreach (var item in list) copy.Add(DeepClone(item));
                return copy.ToArray();
            }
            return obj;
        }

        public static bool TryGetInteger(object value, out long result)
        {
            result = 0;
            if (value is bool || value is string) return false;
            if (value is int) { result = (int)value; return true; }
            if (value is long) { result = (long)value; return true; }
            if (value is short) { result = (short)value; return true; }
            if (value is byte) { result = (byte)value; return true; }
            if (value is decimal)
            {
                decimal dec = (decimal)value;
                if (decimal.Truncate(dec) == dec) { result = (long)dec; return true; }
                return false;
            }
            if (value is double || value is float)
            {
                double d = Convert.ToDouble(value, CultureInfo.InvariantCulture);
                if (!double.IsNaN(d) && !double.IsInfinity(d) && Math.Abs(d - Math.Round(d)) < 1e-9)
                {
                    result = (long)Math.Round(d);
                    return true;
                }
            }
            return false;
        }

        public static bool TryGetNumber(object value, out double result)
        {
            result = 0;
            if (value is bool || value is string) return false;
            if (value is int || value is long || value is short || value is byte || value is double || value is float || value is decimal)
            {
                result = Convert.ToDouble(value, CultureInfo.InvariantCulture);
                return !double.IsNaN(result) && !double.IsInfinity(result);
            }
            return false;
        }

        private static bool TryGetSchemaNumber(Dictionary<string, object> schema, string key, out double result)
        {
            result = 0;
            object v;
            if (!schema.TryGetValue(key, out v) || v == null) return false;
            return TryGetNumber(v, out result);
        }

        private static string GetString(Dictionary<string, object> dict, string key)
        {
            object v;
            if (dict != null && dict.TryGetValue(key, out v) && v != null) return v as string;
            return null;
        }

        private static Dictionary<string, object> GetDict(Dictionary<string, object> dict, string key)
        {
            object v;
            if (dict != null && dict.TryGetValue(key, out v)) return v as Dictionary<string, object>;
            return null;
        }

        public static List<object> AsObjectList(object value)
        {
            if (value == null || value is string || value is IDictionary) return null;
            var arr = value as object[];
            if (arr != null) return new List<object>(arr);
            var al = value as ArrayList;
            if (al != null)
            {
                var r = new List<object>(al.Count);
                foreach (var x in al) r.Add(x);
                return r;
            }
            var en = value as IEnumerable;
            if (en != null)
            {
                var r = new List<object>();
                foreach (var x in en) r.Add(x);
                return r;
            }
            return null;
        }
    }
}
