#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
VERSION="$(tr -d ' \t\r\n' < "${ROOT_DIR}/VERSION")"

chmod +x "${ROOT_DIR}/tools/build-ui.sh"
"${ROOT_DIR}/tools/build-ui.sh" "${ROOT_DIR}/ui/dist/manager.html"

DIST_DIR="${ROOT_DIR}/dist"
mkdir -p "${DIST_DIR}"
STAGE_ROOT="$(mktemp -d)"
STAGE_DIR="${STAGE_ROOT}/antigravity-splash"
mkdir -p "${STAGE_DIR}"
trap 'rm -rf "${STAGE_ROOT}"' EXIT

for f in VERSION CHANGELOG.md README.md splash-config.default.json config.schema.json AntigravitySplash.exe AntigravitySplashMcp.exe; do
  [ -f "${ROOT_DIR}/${f}" ] && cp "${ROOT_DIR}/${f}" "${STAGE_DIR}/${f}"
done
for d in assets ui docs windows macos plugin tools; do
  [ -d "${ROOT_DIR}/${d}" ] && cp -R "${ROOT_DIR}/${d}" "${STAGE_DIR}/${d}"
done
rm -f "${STAGE_DIR}/plugin/mcp_config.json"

ZIP_PATH="${DIST_DIR}/antigravity-splash-${VERSION}.zip"
rm -f "${ZIP_PATH}"
(cd "${STAGE_ROOT}" && zip -rq "${ZIP_PATH}" "antigravity-splash")
echo "Packaged: ${ZIP_PATH}"
