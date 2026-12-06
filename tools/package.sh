#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
VERSION="$(tr -d ' \t\r\n' < "${ROOT_DIR}/VERSION")"
MACOS_RELEASE=false
for arg in "$@"; do
  [ "${arg}" = "--macos-release" ] && MACOS_RELEASE=true
done

chmod +x "${ROOT_DIR}/tools/build-ui.sh"
"${ROOT_DIR}/tools/build-ui.sh" "${ROOT_DIR}/ui/dist/manager.html"

DIST_DIR="${ROOT_DIR}/dist"
mkdir -p "${DIST_DIR}"
STAGE_ROOT="$(mktemp -d)"
STAGE_DIR="${STAGE_ROOT}/antigravity-splash"
mkdir -p "${STAGE_DIR}"
trap 'rm -rf "${STAGE_ROOT}"' EXIT

for f in VERSION CHANGELOG.md README.md splash-config.default.json config.schema.json bundle-manifest.json "一键安装.command" "一键卸载.command"; do
  [ -f "${ROOT_DIR}/${f}" ] && cp "${ROOT_DIR}/${f}" "${STAGE_DIR}/${f}"
done
if [ "${MACOS_RELEASE}" = false ]; then
  for f in "一键安装.bat" "一键卸载.bat" AntigravitySplash.exe AntigravitySplashMcp.exe WebView2Loader.dll; do
    [ -f "${ROOT_DIR}/${f}" ] && cp "${ROOT_DIR}/${f}" "${STAGE_DIR}/${f}"
  done
  for d in assets ui docs windows macos plugin tools; do
    [ -d "${ROOT_DIR}/${d}" ] && cp -R "${ROOT_DIR}/${d}" "${STAGE_DIR}/${d}"
  done
  [ -d "${ROOT_DIR}/AntigravitySplash.app" ] && cp -R "${ROOT_DIR}/AntigravitySplash.app" "${STAGE_DIR}/AntigravitySplash.app"
  ZIP_PATH="${DIST_DIR}/antigravity-splash-${VERSION}.zip"
else
  for d in assets ui docs macos plugin tools; do
    [ -d "${ROOT_DIR}/${d}" ] && cp -R "${ROOT_DIR}/${d}" "${STAGE_DIR}/${d}"
  done
  if [ -d "${ROOT_DIR}/AntigravitySplash.app" ]; then
    cp -R "${ROOT_DIR}/AntigravitySplash.app" "${STAGE_DIR}/AntigravitySplash.app"
  fi
  ZIP_PATH="${DIST_DIR}/antigravity-splash-v${VERSION}-macos.zip"
fi
chmod +x "${STAGE_DIR}/一键安装.command" "${STAGE_DIR}/一键卸载.command" 2>/dev/null || true
rm -f "${STAGE_DIR}/plugin/mcp_config.json"

rm -f "${ZIP_PATH}"
(cd "${STAGE_ROOT}" && zip -rq "${ZIP_PATH}" "antigravity-splash")
echo "Packaged: ${ZIP_PATH}"
