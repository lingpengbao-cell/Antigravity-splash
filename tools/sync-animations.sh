#!/usr/bin/env bash
set -euo pipefail

# 本地同步与校验外部动画包（Antigravity-splash-anime -> assets/animations/）
# 用法：
#   ./tools/sync-animations.sh [--source <本地动画仓库路径>] [--ref <分支/标签/SHA>] [--remote] [--validate-only] [--clean]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
CONFIG_FILE="${SCRIPT_DIR}/animations-source.json"
VALIDATOR="${SCRIPT_DIR}/validate-animations.py"
DEST_DIR="${ROOT_DIR}/assets/animations"
MANIFEST_OUT="${ROOT_DIR}/bundle-manifest.json"

SOURCE_DIR="${ANIMATIONS_REPO_DIR:-}"
GIT_REF=""
FORCE_REMOTE=false
VALIDATE_ONLY=false
CLEAN_ONLY=false

while [ $# -gt 0 ]; do
  case "$1" in
    --source)
      SOURCE_DIR="${2:-}"
      shift 2
      ;;
    --ref)
      GIT_REF="${2:-}"
      shift 2
      ;;
    --remote)
      FORCE_REMOTE=true
      shift
      ;;
    --validate-only)
      VALIDATE_ONLY=true
      shift
      ;;
    --clean)
      CLEAN_ONLY=true
      shift
      ;;
    -h|--help)
      sed -n '3,7p' "$0"
      exit 0
      ;;
    *)
      echo "未知参数: $1" >&2
      exit 1
      ;;
  esac
done

if ! command -v python3 >/dev/null 2>&1; then
  echo "错误：未检测到 python3，无法执行动画包校验与同步。" >&2
  exit 1
fi

clean_external_animations() {
  python3 - "${CONFIG_FILE}" "${DEST_DIR}" <<'PY'
import json, shutil, sys
from pathlib import Path

cfg = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
dest = Path(sys.argv[2])
kept = set(cfg.get("keptBuiltinIds", ["pulse-dots"]))
if not dest.is_dir():
    sys.exit(0)
for entry in dest.iterdir():
    if not entry.is_dir():
        continue
    if entry.name.startswith("_") or entry.name in kept:
        continue
    shutil.rmtree(entry)
PY
  rm -f "${MANIFEST_OUT}"
}

if [ "${CLEAN_ONLY}" = true ]; then
  clean_external_animations
  echo "已清理外部同步动画及 bundle-manifest.json（仅保留 pulse-dots 与 _template）。"
  exit 0
fi

REPO_SLUG="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["repository"])' "${CONFIG_FILE}")"
DEFAULT_REF="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("defaultRef","main"))' "${CONFIG_FILE}")"
TARGET_REF="${GIT_REF:-${DEFAULT_REF}}"

TMP_CLONE=""
cleanup() {
  if [ -n "${TMP_CLONE}" ] && [ -d "${TMP_CLONE}" ]; then
    rm -rf "${TMP_CLONE}"
  fi
}
trap cleanup EXIT

# 自动探测本地相邻动画仓库（兼容主仓库与 git worktree 两种路径）
if [ "${FORCE_REMOTE}" = false ] && [ -z "${SOURCE_DIR}" ]; then
  MAIN_REPO_ROOT="$(git -C "${ROOT_DIR}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null | sed 's|/\.git$||' || echo "${ROOT_DIR}")"
  CANDIDATE_BASES=("${ROOT_DIR}" "${MAIN_REPO_ROOT}")
  while IFS= read -r rel_dir; do
    for base in "${CANDIDATE_BASES[@]}"; do
      cand="${base}/${rel_dir}"
      if [ -d "${cand}" ]; then
        SOURCE_DIR="$(cd "${cand}" && pwd)"
        break 2
      fi
    done
  done < <(python3 -c 'import json,sys; print("\n".join(json.load(open(sys.argv[1])).get("localFallbackDirs", [])))' "${CONFIG_FILE}")
fi

ANIME_SHA="local"
if [ -n "${SOURCE_DIR}" ]; then
  if [ ! -d "${SOURCE_DIR}" ]; then
    echo "错误：指定的本地动画仓库不存在：${SOURCE_DIR}" >&2
    exit 1
  fi
  echo "==> 使用本地动画仓库：${SOURCE_DIR}"
  if git -C "${SOURCE_DIR}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    ANIME_SHA="$(git -C "${SOURCE_DIR}" rev-parse HEAD 2>/dev/null || echo "local")"
    TARGET_REF="$(git -C "${SOURCE_DIR}" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "${TARGET_REF}")"
  fi
else
  TMP_CLONE="$(mktemp -d)"
  CLONE_URL="https://github.com/${REPO_SLUG}.git"
  if [ -n "${ANIMATIONS_REPO_TOKEN:-}" ]; then
    CLONE_URL="https://x-access-token:${ANIMATIONS_REPO_TOKEN}@github.com/${REPO_SLUG}.git"
  fi
  echo "==> 正在从远程拉取动画仓库 ${REPO_SLUG} (${TARGET_REF})..."
  if ! git clone --depth 1 --branch "${TARGET_REF}" "${CLONE_URL}" "${TMP_CLONE}" 2>/dev/null; then
    git clone --depth 1 "${CLONE_URL}" "${TMP_CLONE}"
    git -C "${TMP_CLONE}" fetch --depth 1 origin "${TARGET_REF}"
    git -C "${TMP_CLONE}" checkout FETCH_HEAD
  fi
  SOURCE_DIR="${TMP_CLONE}"
  ANIME_SHA="$(git -C "${SOURCE_DIR}" rev-parse HEAD 2>/dev/null || echo "unknown")"
fi

PLUGIN_SHA="$(git -C "${ROOT_DIR}" rev-parse HEAD 2>/dev/null || echo "local")"

if [ "${VALIDATE_ONLY}" = true ]; then
  python3 "${VALIDATOR}" \
    --plugin-root "${ROOT_DIR}" \
    --source "${SOURCE_DIR}" \
    --plugin-sha "${PLUGIN_SHA}" \
    --anime-ref "${TARGET_REF}" \
    --anime-sha "${ANIME_SHA}"
  exit 0
fi

PACK_PATHS="$(python3 "${VALIDATOR}" \
  --plugin-root "${ROOT_DIR}" \
  --source "${SOURCE_DIR}" \
  --plugin-sha "${PLUGIN_SHA}" \
  --anime-ref "${TARGET_REF}" \
  --anime-sha "${ANIME_SHA}" \
  --write-manifest "${MANIFEST_OUT}" \
  --print-ids)"

clean_external_animations
# 重新生成 bundle-manifest.json（clean_external_animations 会删掉旧文件）
python3 "${VALIDATOR}" \
  --plugin-root "${ROOT_DIR}" \
  --source "${SOURCE_DIR}" \
  --plugin-sha "${PLUGIN_SHA}" \
  --anime-ref "${TARGET_REF}" \
  --anime-sha "${ANIME_SHA}" \
  --write-manifest "${MANIFEST_OUT}" >/dev/null

SYNCED_COUNT=0
while IFS= read -r pack_path; do
  [ -z "${pack_path}" ] && continue
  pack_id="$(basename "${pack_path}")"
  cp -R "${pack_path}" "${DEST_DIR}/${pack_id}"
  SYNCED_COUNT=$((SYNCED_COUNT + 1))
done <<< "${PACK_PATHS}"

echo "==> 同步完成：已校验并合入 ${SYNCED_COUNT} 个外部动画包 -> ${DEST_DIR}"
echo "==> 已生成构建清单：${MANIFEST_OUT}"
