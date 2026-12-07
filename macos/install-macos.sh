#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
DATA_DIR="${HOME}/Library/Application Support/AntigravitySplash"
AGENT_LABEL="local.antigravity.splash-agent"
AGENT_DIR="${HOME}/Library/LaunchAgents"
AGENT_PLIST="${AGENT_DIR}/${AGENT_LABEL}.plist"

VERSION="3.1.0"
if [ -f "${ROOT_DIR}/VERSION" ]; then
  VERSION="$(tr -d ' \t\r\n' < "${ROOT_DIR}/VERSION")"
fi

SKIP_DOCK_FIX=false
FORCE_BUILD=false
APP_DEST=""
for arg in "$@"; do
  case "${arg}" in
    --skip-dock-fix) SKIP_DOCK_FIX=true ;;
    --build)         FORCE_BUILD=true ;;
    *)
      if [ -z "${APP_DEST}" ]; then
        APP_DEST="${arg}"
      fi
      ;;
  esac
done

if [ -z "${APP_DEST}" ]; then
  if [ -w "/Applications" ]; then
    APP_DEST="/Applications/AntigravitySplash.app"
  else
    mkdir -p "${HOME}/Applications"
    APP_DEST="${HOME}/Applications/AntigravitySplash.app"
  fi
fi

mkdir -p "${DATA_DIR}"
OLD_BUNDLE_CFG="${APP_DEST}/Contents/Resources/splash-config.json"
PREBUILT_APP="${ROOT_DIR}/AntigravitySplash.app"
USE_PREBUILT=false
if [ "${FORCE_BUILD}" = false ] \
   && [ -x "${PREBUILT_APP}/Contents/MacOS/AntigravitySplash" ] \
   && [ -x "${PREBUILT_APP}/Contents/MacOS/AntigravitySplashMcp" ] \
   && [ -x "${PREBUILT_APP}/Contents/MacOS/AntigravitySplashAgent" ]; then
  USE_PREBUILT=true
fi

INSTALL_PARENT="$(dirname "${APP_DEST}")"
mkdir -p "${INSTALL_PARENT}"
TEMP_INSTALL="$(mktemp -d "${INSTALL_PARENT}/.splash-install.XXXXXX")"
TEMP_PLUGIN=""
INSTALL_INFO_TMP=""
AGENT_TMP=""
TMP_DOCK=""
cleanup() {
  rm -rf "${TEMP_INSTALL}"
  if [ -n "${TEMP_PLUGIN}" ]; then rm -rf "${TEMP_PLUGIN}"; fi
  for file in "${INSTALL_INFO_TMP}" "${AGENT_TMP}" "${TMP_DOCK}"; do
    if [ -n "${file}" ]; then rm -f "${file}"; fi
  done
}
trap cleanup EXIT

activate_staged_directory() {
  local executable="$1" staged="$2" destination="$3" identity
  identity="$(stat -f '%d:%i' "${staged}")"
  "${executable}" --activate-install "${staged}" "${destination}" </dev/null
  test "$(stat -f '%d:%i' "${destination}")" = "${identity}"
}

STAGED_APP="${TEMP_INSTALL}/AntigravitySplash.app"
if [ "${USE_PREBUILT}" = true ]; then
  echo "==> [1/5] 暂存预编译启动器 v${VERSION}"
  ditto "${PREBUILT_APP}" "${STAGED_APP}"
else
  echo "==> [1/5] 构建启动器、插件后台与监听代理 v${VERSION}"
  bash "${SCRIPT_DIR}/build-macos.sh" "${STAGED_APP}"
fi

for executable in AntigravitySplash AntigravitySplashMcp AntigravitySplashAgent; do
  test -x "${STAGED_APP}/Contents/MacOS/${executable}"
done
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${STAGED_APP}/Contents/Info.plist")" = "${VERSION}"
for resource in config.schema.json splash-config.default.json mcp-contract.json ui/manager.html assets/runtime/host.html assets/animations/pulse-dots/animation.js; do
  test -s "${STAGED_APP}/Contents/Resources/${resource}"
done
codesign --verify --deep --strict "${STAGED_APP}"
xattr -dr com.apple.quarantine "${STAGED_APP}" >/dev/null 2>&1 || true
STAGED_MCP="${STAGED_APP}/Contents/MacOS/AntigravitySplashMcp"
MCP_BIN="${APP_DEST}/Contents/MacOS/AntigravitySplashMcp"

# Stage every launch entry before activating the application at its permanent path.
PLUGIN_SRC="${ROOT_DIR}/plugin"
PLUGIN_PARENT="${HOME}/.gemini/config/plugins"
PLUGIN_DEST="${PLUGIN_PARENT}/antigravity-splash"
if [ -d "${PLUGIN_SRC}" ]; then
  mkdir -p "${PLUGIN_PARENT}"
  TEMP_PLUGIN="$(mktemp -d "${PLUGIN_PARENT}/.splash-plugin.XXXXXX")"
  STAGED_PLUGIN="${TEMP_PLUGIN}/antigravity-splash"
  ditto "${PLUGIN_SRC}" "${STAGED_PLUGIN}"
  /usr/bin/plutil -replace mcpServers.splash.command -string "${MCP_BIN}" \
    -o "${STAGED_PLUGIN}/mcp_config.json" "${STAGED_PLUGIN}/mcp_config.template.json"
  rm -f "${STAGED_PLUGIN}/mcp_config.template.json"
fi
test ! -d "${DATA_DIR}/install-info.json"
INSTALLED_AT="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
INSTALL_INFO_TMP="$(mktemp "${DATA_DIR}/.install-info.XXXXXX")"
/usr/bin/plutil -create xml1 "${INSTALL_INFO_TMP}"
/usr/bin/plutil -insert sourceDir -string "${ROOT_DIR}" "${INSTALL_INFO_TMP}"
/usr/bin/plutil -insert runtimeDir -string "${APP_DEST}" "${INSTALL_INFO_TMP}"
/usr/bin/plutil -insert version -string "${VERSION}" "${INSTALL_INFO_TMP}"
/usr/bin/plutil -insert installedAt -string "${INSTALLED_AT}" "${INSTALL_INFO_TMP}"
/usr/bin/plutil -convert json "${INSTALL_INFO_TMP}"
AGENT_BIN="${APP_DEST}/Contents/MacOS/AntigravitySplashAgent"
mkdir -p "${AGENT_DIR}"
test ! -d "${AGENT_PLIST}"
AGENT_TMP="$(mktemp "${AGENT_DIR}/.splash-agent.XXXXXX")"
/usr/bin/plutil -create xml1 "${AGENT_TMP}"
/usr/bin/plutil -insert Label -string "${AGENT_LABEL}" "${AGENT_TMP}"
/usr/bin/plutil -insert ProgramArguments -array "${AGENT_TMP}"
/usr/bin/plutil -insert ProgramArguments.0 -string "${AGENT_BIN}" "${AGENT_TMP}"
/usr/bin/plutil -insert RunAtLoad -bool true "${AGENT_TMP}"
/usr/bin/plutil -insert KeepAlive -bool true "${AGENT_TMP}"
/usr/bin/plutil -insert LimitLoadToSessionType -string Aqua "${AGENT_TMP}"
/usr/bin/plutil -insert ProcessType -string Interactive "${AGENT_TMP}"

if [ -f "${OLD_BUNDLE_CFG}" ]; then
  AG_SPLASH_DATA_DIR="${DATA_DIR}" "${STAGED_MCP}" --import-bundled-config "${OLD_BUNDLE_CFG}" </dev/null
fi
activate_staged_directory "${STAGED_MCP}" "${STAGED_APP}" "${APP_DEST}"

echo "==> [2/5] 写入安装元数据..."
mv -f "${INSTALL_INFO_TMP}" "${DATA_DIR}/install-info.json"

echo "==> [3/5] 部署 Antigravity 插件与 MCP 配置..."
if [ -n "${TEMP_PLUGIN}" ]; then
  activate_staged_directory "${MCP_BIN}" "${STAGED_PLUGIN}" "${PLUGIN_DEST}"
  echo "插件与 MCP 配置已部署：${PLUGIN_DEST}"
fi

echo "==> [4/5] 注册并启动单图标冷启动监听代理 (${AGENT_LABEL})..."
mv -f "${AGENT_TMP}" "${AGENT_PLIST}"

GUI_DOMAIN="gui/$(id -u)"
launchctl bootout "${GUI_DOMAIN}/${AGENT_LABEL}" >/dev/null 2>&1 || launchctl unload "${AGENT_PLIST}" >/dev/null 2>&1 || true
AGENT_BOOTSTRAPPED=false
for _ in 1 2 3 4 5; do
  if launchctl bootstrap "${GUI_DOMAIN}" "${AGENT_PLIST}" >/dev/null 2>&1; then
    AGENT_BOOTSTRAPPED=true
    break
  fi
  sleep 0.3
done
if [ "${AGENT_BOOTSTRAPPED}" != true ]; then
  launchctl load -w "${AGENT_PLIST}"
fi
echo "LaunchAgent 已启用：${AGENT_PLIST}"

echo "==> [5/5] 检查程序坞（Dock）固定项..."
if [ "${SKIP_DOCK_FIX}" = true ]; then
  echo "已跳过 Dock 自动迁移（--skip-dock-fix）。请确保程序坞中仅固定原版 Antigravity.app。"
else
  AG_APP="/Applications/Antigravity.app"
  [ -d "${AG_APP}" ] || AG_APP="${HOME}/Applications/Antigravity.app"
  if [ -d "${AG_APP}" ] && command -v python3 >/dev/null 2>&1; then
    TMP_DOCK="$(mktemp /tmp/ag-dock.XXXXXX.plist)"
    if defaults export com.apple.dock "${TMP_DOCK}" 2>/dev/null; then
      MIGRATED="$(python3 - "${TMP_DOCK}" "${AG_APP}" <<'PY'
import plistlib, sys

plist_path, ag_app = sys.argv[1], sys.argv[2]
with open(plist_path, "rb") as f:
    data = plistlib.load(f)

apps = data.get("persistent-apps", [])
if not isinstance(apps, list):
    print("unchanged")
    sys.exit(0)

def is_splash_tile(item):
    td = item.get("tile-data", {}) if isinstance(item, dict) else {}
    if td.get("bundle-identifier") == "local.antigravity.splash-launcher":
        return True
    url = (td.get("file-data") or {}).get("_CFURLString", "")
    return "AntigravitySplash.app" in url

def is_ag_tile(item):
    td = item.get("tile-data", {}) if isinstance(item, dict) else {}
    if td.get("bundle-identifier") == "com.google.antigravity":
        return True
    url = (td.get("file-data") or {}).get("_CFURLString", "")
    return url.rstrip("/").endswith("/Antigravity.app")

has_splash = any(is_splash_tile(x) for x in apps)
if not has_splash:
    print("unchanged")
    sys.exit(0)

has_ag = any(is_ag_tile(x) for x in apps)
new_apps = []
replaced = False
for item in apps:
    if is_splash_tile(item):
        if not has_ag and not replaced:
            new_apps.append({
                "tile-type": "file-tile",
                "tile-data": {
                    "file-data": {
                        "_CFURLString": f"file://{ag_app.rstrip('/')}/",
                        "_CFURLStringType": 15,
                    }
                },
            })
            replaced = True
        continue
    new_apps.append(item)

data["persistent-apps"] = new_apps
with open(plist_path, "wb") as f:
    plistlib.dump(data, f, fmt=plistlib.FMT_BINARY)
print("migrated")
PY
)"
      if [ "${MIGRATED}" = "migrated" ]; then
        defaults import com.apple.dock "${TMP_DOCK}"
        killall Dock >/dev/null 2>&1 || true
        echo "已将程序坞中的 AntigravitySplash.app 原地替换为原版 ${AG_APP} 并刷新 Dock。"
      else
        echo "程序坞中未检测到旧版 AntigravitySplash.app 固定项，无需迁移。"
      fi
    fi
  else
    echo "提示：请手动从程序坞移除 AntigravitySplash.app，并固定原版 Antigravity.app。"
  fi
fi

echo "macOS v${VERSION} 安装完成！现在可直接点击程序坞中的原版 Antigravity 图标冷启动（全程单图标）。"
