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


def parse_semver(raw: str) -> Tuple[int, int, int]:
    core = raw.strip().lstrip("v").split("-", 1)[0]
    parts = core.split(".")
    nums = [0, 0, 0]
    for i in range(min(3, len(parts))):
        try:
            nums[i] = int(parts[i])
        except ValueError:
            nums[i] = 0
    return (nums[0], nums[1], nums[2])


def safe_resolve_child(base_dir: Path, rel_path: str) -> Optional[Path]:
    if not isinstance(rel_path, str) or not rel_path.strip():
        return None
    if rel_path.startswith("/") or rel_path.startswith("\\") or ".." in Path(rel_path).parts:
        return None
    base_resolved = base_dir.resolve()
    candidate = (base_dir / rel_path).resolve()
    try:
        candidate.relative_to(base_resolved)
    except ValueError:
        return None
    return candidate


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

    if not manifest_path.is_file():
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

    if not isinstance(schema_ver, int) or schema_ver not in supported_schema:
        errors.append(
            f"[{dir_name}] schemaVersion={schema_ver!r} 不兼容（插件支持: {supported_schema}）"
        )
    if not isinstance(api_ver, int) or api_ver not in supported_api:
        errors.append(
            f"[{dir_name}] apiVersion={api_ver!r} 不兼容（插件支持: {supported_api}）"
        )

    min_runtime = manifest.get("minRuntime")
    if isinstance(min_runtime, str) and min_runtime.strip():
        if parse_semver(min_runtime) > parse_semver(plugin_version):
            errors.append(
                f"[{dir_name}] minRuntime ({min_runtime}) 高于当前插件版本 ({plugin_version})"
            )

    modes = manifest.get("modes")
    if not isinstance(modes, list) or "full" not in modes:
        errors.append(f"[{dir_name}] 字段 'modes' 必须为数组且包含 'full'")

    timings = manifest.get("timings")
    if not isinstance(timings, dict) or timings.get("type") != "object":
        errors.append(f"[{dir_name}] 字段 'timings' 必须为合法的 JSON Schema object")

    # 3. Entry & thumbnail file existence and non-empty check
    entry = manifest.get("entry") or "animation.js"
    entry_path = safe_resolve_child(pack_dir, entry)
    if entry_path is None or not entry_path.is_file():
        errors.append(f"[{dir_name}] entry 文件不存在或路径不安全: {entry!r}")
    elif entry_path.stat().st_size == 0:
        errors.append(f"[{dir_name}] entry 文件为空: {entry!r}")

    thumbnail = manifest.get("thumbnail")
    if thumbnail is not None:
        if not isinstance(thumbnail, str) or not thumbnail.strip():
            errors.append(f"[{dir_name}] 字段 'thumbnail' 必须为非空路径字符串")
        else:
            thumb_path = safe_resolve_child(pack_dir, thumbnail)
            if thumb_path is None or not thumb_path.is_file():
                errors.append(f"[{dir_name}] thumbnail 文件不存在或路径不安全: {thumbnail!r}")
            elif thumb_path.stat().st_size == 0:
                errors.append(f"[{dir_name}] thumbnail 文件为空: {thumbnail!r}")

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
    plugin_version = version_path.read_text(encoding="utf-8").strip() if version_path.is_file() else "3.0.4"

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
