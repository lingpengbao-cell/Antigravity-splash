#!/usr/bin/env python3
"""
Antigravity Splash animation pack validator & bundle-manifest generator.

Validates external animation packs against plugin compatibility rules before
bundling, and optionally emits bundle-manifest.json and a Markdown table for
GitHub Release notes.
"""

from __future__ import annotations

import argparse
import datetime
import json
import os
import re
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

ID_RE = re.compile(r"^[a-z0-9][a-z0-9-]{1,40}$")
IGNORED_TOP_DIRS = {".git", ".github", "docs", "scripts", "tools", "node_modules", "__pycache__"}


SEMVER_RE = re.compile(r"^v?(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$")
RESOURCE_LIMIT = 10 * 1024 * 1024
THUMB_LIMIT = 256 * 1024


def parse_semver(raw: str) -> Optional[Tuple[int, int, int]]:
    match = SEMVER_RE.fullmatch(raw.strip())
    return tuple(map(int, match.groups())) if match else None


def safe_resolve_child(base_dir: Path, rel_path: str) -> Optional[Path]:
    if not isinstance(rel_path, str) or not rel_path.strip():
        return None
    if rel_path.startswith("/") or "\\" in rel_path or ":" in rel_path or ".." in rel_path.split("/"):
        return None
    base_resolved = base_dir.resolve()
    candidate = (base_dir / rel_path).resolve()
    try:
        candidate.relative_to(base_resolved)
    except ValueError:
        return None
    return candidate if candidate != base_resolved else None


def schema_number(value: Any) -> bool:
    return type(value) in (int, float) and float("-inf") < value < float("inf")


def valid_schema_value(schema: Dict[str, Any], value: Any) -> bool:
    kind = schema["type"]
    if kind in ("integer", "number"):
        if not schema_number(value) or (kind == "integer" and int(value) != value):
            return False
        minimum, maximum = schema.get("minimum"), schema.get("maximum")
        if schema_number(minimum) and value < minimum or schema_number(maximum) and value > maximum:
            return False
    elif kind == "string":
        if not isinstance(value, str):
            return False
        pattern = schema.get("pattern")
        if pattern and not re.search(pattern, value):
            return False
        if schema_number(schema.get("maxLength")) and len(value) > schema["maxLength"]:
            return False
    elif kind == "boolean" and not isinstance(value, bool):
        return False
    elif kind == "array":
        if not isinstance(value, list):
            return False
        if schema_number(schema.get("maxItems")) and len(value) > schema["maxItems"]:
            return False
        items = schema.get("items")
        if isinstance(items, dict) and not all(valid_schema_value(items, item) for item in value):
            return False
    elif kind == "object":
        if not isinstance(value, dict):
            return False
        children = schema.get("properties", {})
        for key, item in value.items():
            if key in children:
                if not valid_schema_value(children[key], item):
                    return False
            elif schema.get("additionalProperties") is False:
                return False
    return "enum" not in schema or value in schema["enum"]


def valid_settings_schema(schema: Any) -> bool:
    if not isinstance(schema, dict) or schema.get("type") != "object":
        return False
    properties = schema.get("properties", {})
    if not isinstance(properties, dict):
        return True
    try:
        for prop in properties.values():
            if not isinstance(prop, dict) or "default" not in prop:
                return False
            if prop.get("type") not in {"object", "array", "string", "integer", "number", "boolean"}:
                return False
            items = prop.get("items")
            if prop["type"] == "array" and isinstance(items, dict) and items.get("type") != "string":
                return False
            if not valid_schema_value(prop, prop["default"]):
                return False
    except (KeyError, TypeError, ValueError, re.error):
        return False
    return True


def dir_size_bytes(directory: Path) -> int:
    total = 0
    for root, _, files in os.walk(directory):
        for fname in files:
            fpath = Path(root) / fname
            try:
                total += fpath.stat().st_size
            except OSError:
                pass
    return total


def pick_localized_name(name_obj: Any, fallback: str) -> str:
    if isinstance(name_obj, str) and name_obj.strip():
        return name_obj.strip()
    if isinstance(name_obj, dict):
        for key in ("zh-CN", "en"):
            val = name_obj.get(key)
            if isinstance(val, str) and val.strip():
                return val.strip()
        for val in name_obj.values():
            if isinstance(val, str) and val.strip():
                return val.strip()
    return fallback


def validate_pack(
    pack_dir: Path,
    source_label: str,
    config: Dict[str, Any],
    plugin_version: str,
    seen_ids: Dict[str, str],
) -> Tuple[Optional[Dict[str, Any]], List[str], List[str]]:
    errors: List[str] = []
    warnings: List[str] = []
    dir_name = pack_dir.name
    manifest_path = pack_dir / "manifest.json"

    if pack_dir.is_symlink() or any(path.is_symlink() for path in pack_dir.rglob("*")):
        return None, [f"[{dir_name}] 动画包含符号链接"], warnings
    if not manifest_path.is_file() or manifest_path.stat().st_size > RESOURCE_LIMIT:
        errors.append(f"[{dir_name}] 缺少 manifest.json")
        return None, errors, warnings

    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except Exception as exc:
        errors.append(f"[{dir_name}] manifest.json JSON 解析失败: {exc}")
        return None, errors, warnings

    if not isinstance(manifest, dict):
        errors.append(f"[{dir_name}] manifest.json 根节点必须为 JSON 对象")
        return None, errors, warnings

    # 1. Required metadata fields
    for req in ("schemaVersion", "apiVersion", "id", "version", "name", "modes", "timings"):
        if req not in manifest:
            errors.append(f"[{dir_name}] manifest.json 缺少必填字段 '{req}'")

    pack_id = manifest.get("id")
    if not isinstance(pack_id, str) or not ID_RE.match(pack_id):
        errors.append(f"[{dir_name}] 字段 'id' 非法（必须匹配 ^[a-z0-9][a-z0-9-]{{1,40}}$）: {pack_id!r}")
    elif pack_id != dir_name:
        errors.append(f"[{dir_name}] 字段 'id' ({pack_id!r}) 与目录名 ({dir_name!r}) 不一致")
    elif pack_id in seen_ids:
        errors.append(f"[{dir_name}] 动画 ID '{pack_id}' 重复（已存在于 {seen_ids[pack_id]}）")

    version = manifest.get("version")
    if not isinstance(version, str) or not version.strip():
        errors.append(f"[{dir_name}] 字段 'version' 必须为非空字符串")

    name_field = manifest.get("name")
    if isinstance(name_field, str):
        if not name_field.strip():
            errors.append(f"[{dir_name}] 字段 'name' 不能为空")
    elif isinstance(name_field, dict):
        if not any(isinstance(v, str) and v.strip() for v in name_field.values()):
            errors.append(f"[{dir_name}] 字段 'name' 必须包含至少一个非空本地化文本")
    else:
        errors.append(f"[{dir_name}] 字段 'name' 必须为字符串或本地化对象")

    # 2. API & runtime compatibility
    supported_schema = config.get("supportedSchemaVersions", [1])
    supported_api = config.get("supportedApiVersions", [1])
    schema_ver = manifest.get("schemaVersion")
    api_ver = manifest.get("apiVersion")

    if type(schema_ver) not in (int, float) or schema_ver not in supported_schema:
        errors.append(
            f"[{dir_name}] schemaVersion={schema_ver!r} 不兼容（插件支持: {supported_schema}）"
        )
    if type(api_ver) not in (int, float) or api_ver not in supported_api:
        errors.append(
            f"[{dir_name}] apiVersion={api_ver!r} 不兼容（插件支持: {supported_api}）"
        )

    min_runtime = manifest.get("minRuntime")
    if min_runtime is not None and min_runtime != "":
        required = parse_semver(min_runtime) if isinstance(min_runtime, str) else None
        runtime = parse_semver(plugin_version)
        if required is None or runtime is None or required > runtime:
            errors.append(f"[{dir_name}] minRuntime ({min_runtime}) 与当前插件版本 ({plugin_version}) 不兼容")

    modes = manifest.get("modes")
    if not isinstance(modes, list) or "full" not in modes or not all(isinstance(mode, str) for mode in modes):
        errors.append(f"[{dir_name}] 字段 'modes' 必须为字符串数组且包含 'full'")

    for field in ("timings", "params"):
        schema = manifest.get(field)
        if (schema is not None or field == "timings") and not valid_settings_schema(schema):
            errors.append(f"[{dir_name}] 字段 {field!r} 必须为合法的 JSON Schema object")

    def check_resource(path: Any, label: str, limit: int = RESOURCE_LIMIT) -> None:
        resource = safe_resolve_child(pack_dir, path)
        if resource is None or not resource.is_file() or not 0 < resource.stat().st_size <= limit:
            errors.append(f"[{dir_name}] {label} 文件为空、超限或路径不安全: {path!r}")

    entry = manifest.get("entry")
    check_resource("animation.js" if entry is None or isinstance(entry, str) and not entry.strip() else entry, "entry")
    if manifest.get("thumbnail") is not None:
        check_resource(manifest["thumbnail"], "thumbnail", THUMB_LIMIT)
    styles = manifest.get("styles")
    if styles is not None:
        if not isinstance(styles, list):
            errors.append(f"[{dir_name}] styles 必须为路径数组")
        else:
            for style in styles:
                check_resource(style, "style")
    ui = manifest.get("ui")
    if isinstance(ui, dict) and "skipBehavior" in ui and ui["skipBehavior"] not in ("anywhere", "buttonOnly"):
        errors.append(f"[{dir_name}] ui.skipBehavior 无效")
    for section, key, lo, hi in (("preload", "timeoutMs", 100, 2000), ("exit", "fadeStartAt", 0, 0.95)):
        group = manifest.get(section)
        if isinstance(group, dict) and key in group and (not schema_number(group[key]) or not lo <= group[key] <= hi):
            errors.append(f"[{dir_name}] {section}.{key} 超出有效范围")

    # 4. Pack size check
    total_bytes = dir_size_bytes(pack_dir)
    max_bytes = int(config.get("maxPackSizeBytes", 20 * 1024 * 1024))
    warn_bytes = int(config.get("warnPackSizeBytes", 5 * 1024 * 1024))
    if total_bytes > max_bytes:
        errors.append(f"[{dir_name}] 动画包体积 {total_bytes}B 超出上限 {max_bytes}B")
    elif total_bytes > warn_bytes:
        warnings.append(f"[{dir_name}] 动画包体积 {total_bytes / (1024 * 1024):.2f}MB 超出建议值 5MB")

    if errors:
        return None, errors, warnings

    seen_ids[pack_id] = source_label
    show_skip_hint = True
    ui_obj = manifest.get("ui")
    if isinstance(ui_obj, dict) and ui_obj.get("showSkipHint") is False:
        show_skip_hint = False

    record = {
        "id": pack_id,
        "name": manifest.get("name"),
        "displayName": pick_localized_name(manifest.get("name"), pack_id),
        "version": version.strip(),
        "apiVersion": api_ver,
        "schemaVersion": schema_ver,
        "minRuntime": min_runtime or "",
        "modes": modes,
        "showSkipHint": show_skip_hint,
        "source": source_label,
        "sizeBytes": total_bytes,
    }
    return record, errors, warnings


def discover_external_packs(source_dir: Path) -> Tuple[List[Path], List[str]]:
    packs: List[Path] = []
    errors: List[str] = []

    if not source_dir.is_dir():
        errors.append(f"外部动画源目录不存在: {source_dir}")
        return packs, errors

    # Support packs either at repo root or under an animations/ subdirectory
    scan_root = source_dir
    if not any((p / "manifest.json").is_file() for p in source_dir.iterdir() if p.is_dir()):
        candidate_sub = source_dir / "animations"
        if candidate_sub.is_dir():
            scan_root = candidate_sub

    for entry in sorted(scan_root.iterdir(), key=lambda p: p.name):
        if not entry.is_dir():
            continue
        name = entry.name
        if name.startswith(".") or name.startswith("_") or name in IGNORED_TOP_DIRS:
            continue
        has_manifest = (entry / "manifest.json").is_file()
        has_anim_js = (entry / "animation.js").is_file()
        if has_manifest or has_anim_js:
            packs.append(entry)

    if not packs:
        errors.append(f"在目录 {scan_root} 下未发现任何动画包（含 manifest.json 的子目录）")

    return packs, errors


def build_release_notes_markdown(manifest: Dict[str, Any]) -> str:
    repo = manifest["animationsRepo"]["repository"]
    ref = manifest["animationsRepo"]["ref"]
    sha = manifest["animationsRepo"]["commit"]
    short_sha = sha[:7] if sha and sha != "local" else "local"

    lines: List[str] = []
    lines.append("## 本次内置动画清单")
    lines.append("")
    if sha and sha != "local" and repo:
        lines.append(
            f"> 外部动画来源：[`{repo}@{short_sha}`](https://github.com/{repo}/commit/{sha})（分支/引用：`{ref}`）"
        )
    else:
        lines.append(f"> 外部动画来源：`{repo}`（本地同步，引用：`{ref}`）")
    lines.append("")
    lines.append("| 动画 ID | 名称 | 版本 | API | 来源 |")
    lines.append("| :--- | :--- | :---: | :---: | :---: |")

    for anim in manifest["animations"]:
        source_text = "插件内置" if anim["source"] == "builtin-core" else "动画仓库"
        lines.append(
            f"| `{anim['id']}` | {anim['displayName']} | `v{anim['version']}` | `v{anim['apiVersion']}` | {source_text} |"
        )
    lines.append("")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate Antigravity Splash animation packs.")
    parser.add_argument("--plugin-root", required=True, help="Path to plugin repository root")
    parser.add_argument("--source", required=True, help="Path to external animations repository")
    parser.add_argument("--plugin-sha", default="", help="Plugin repository commit SHA")
    parser.add_argument("--anime-ref", default="main", help="External animations git ref")
    parser.add_argument("--anime-sha", default="local", help="External animations commit SHA")
    parser.add_argument("--write-manifest", default="", help="Output path for bundle-manifest.json")
    parser.add_argument("--write-notes", default="", help="Output path for Markdown animations table")
    parser.add_argument("--print-ids", action="store_true", help="Print validated external pack directory paths")
    args = parser.parse_args()

    plugin_root = Path(args.plugin_root).resolve()
    source_dir = Path(args.source).resolve()

    config_path = plugin_root / "tools" / "animations-source.json"
    if not config_path.is_file():
        print(f"ERROR: 缺少配置文件 {config_path}", file=sys.stderr)
        return 1
    config = json.loads(config_path.read_text(encoding="utf-8"))

    version_path = plugin_root / "VERSION"
    plugin_version = version_path.read_text(encoding="utf-8").strip() if version_path.is_file() else "3.1.0"

    all_errors: List[str] = []
    all_warnings: List[str] = []
    seen_ids: Dict[str, str] = {}
    records: List[Dict[str, Any]] = []

    # Validate kept built-in core animations in plugin repo
    builtin_root = plugin_root / "assets" / "animations"
    for core_id in config.get("keptBuiltinIds", ["pulse-dots"]):
        core_dir = builtin_root / core_id
        if not core_dir.is_dir():
            all_errors.append(f"[builtin-core] 插件主仓库缺少保留内置动画目录: {core_dir}")
            continue
        rec, errs, warns = validate_pack(core_dir, "builtin-core", config, plugin_version, seen_ids)
        all_errors.extend(errs)
        all_warnings.extend(warns)
        if rec:
            records.append(rec)

    # Discover and validate external packs
    ext_dirs, disc_errors = discover_external_packs(source_dir)
    all_errors.extend(disc_errors)
    valid_ext_dirs: List[Path] = []
    for pack_dir in ext_dirs:
        rec, errs, warns = validate_pack(pack_dir, "animations-repo", config, plugin_version, seen_ids)
        all_errors.extend(errs)
        all_warnings.extend(warns)
        if rec:
            records.append(rec)
            valid_ext_dirs.append(pack_dir)

    for w in all_warnings:
        print(f"WARN: {w}", file=sys.stderr)

    if all_errors:
        print("ERROR: 动画包校验失败，已阻断合包：", file=sys.stderr)
        for e in all_errors:
            print(f"  - {e}", file=sys.stderr)
        return 1

    # Sort records: gemini-hello first, then pulse-dots, then alphabetical
    def sort_key(item: Dict[str, Any]) -> Tuple[int, str]:
        if item["id"] == "gemini-hello":
            return (0, item["id"])
        if item["id"] == "pulse-dots":
            return (1, item["id"])
        return (2, item["id"])

    records.sort(key=sort_key)

    bundle_manifest = {
        "schemaVersion": 1,
        "builtAtUtc": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "plugin": {
            "version": plugin_version,
            "commit": args.plugin_sha or "local",
        },
        "animationsRepo": {
            "repository": config.get("repository", ""),
            "ref": args.anime_ref,
            "commit": args.anime_sha or "local",
        },
        "animations": records,
    }

    if args.write_manifest:
        out_path = Path(args.write_manifest)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(bundle_manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    if args.write_notes:
        notes_path = Path(args.write_notes)
        notes_path.parent.mkdir(parents=True, exist_ok=True)
        notes_path.write_text(build_release_notes_markdown(bundle_manifest), encoding="utf-8")

    if args.print_ids:
        for p in valid_ext_dirs:
            print(str(p))
    else:
        ids = ", ".join(r["id"] for r in records)
        print(f"OK: 校验通过，共 {len(records)} 个动画包（{ids}）")

    return 0


if __name__ == "__main__":
    sys.exit(main())
