#!/usr/bin/env bash
set -euo pipefail

# 生成可分发的 dist/antigravity-splash-<version>.zip（及 .tar.gz）
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

if [ ! -f "${ROOT_DIR}/VERSION" ]; then
  echo "错误：找不到 ${ROOT_DIR}/VERSION" >&2
  exit 1
fi
VERSION="$(tr -d ' \t\r\n' < "${ROOT_DIR}/VERSION")"

DIST_DIR="${ROOT_DIR}/dist"
mkdir -p "${DIST_DIR}"

STAGE_ROOT="$(mktemp -d)"
STAGE_DIR="${STAGE_ROOT}/antigravity-splash"
mkdir -p "${STAGE_DIR}"
trap 'rm -rf "${STAGE_ROOT}"' EXIT

for f in VERSION CHANGELOG.md README.md splash-config.default.json; do
  if [ -f "${ROOT_DIR}/${f}" ]; then
    cp "${ROOT_DIR}/${f}" "${STAGE_DIR}/${f}"
  fi
done

for d in assets windows macos plugin tools; do
  if [ -d "${ROOT_DIR}/${d}" ]; then
    cp -R "${ROOT_DIR}/${d}" "${STAGE_DIR}/${d}"
  fi
done

find "${STAGE_DIR}" \( -name '*.pdb' -o -name '*.tmp' -o -name '*.bak' -o -name 'AssemblyInfo.g.cs' \) -delete 2>/dev/null || true

ZIP_OUT="${DIST_DIR}/antigravity-splash-${VERSION}.zip"
rm -f "${ZIP_OUT}"
(cd "${STAGE_ROOT}" && zip -qr "${ZIP_OUT}" antigravity-splash)

echo "打包成功：${ZIP_OUT}"
