#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
DATA_DIR="${HOME}/Library/Application Support/AntigravitySplash"
USER_CFG="${DATA_DIR}/splash-config.json"

VERSION="3.0.1"
if [ -f "${ROOT_DIR}/VERSION" ]; then
  VERSION="$(tr -d ' \t\r\n' < "${ROOT_DIR}/VERSION")"
fi

if [ $# -ge 1 ] && [ -n "$1" ]; then
  APP_DEST="$1"
elif [ -w "/Applications" ]; then
  APP_DEST="/Applications/AntigravitySplash.app"
else
  mkdir -p "${HOME}/Applications"
  APP_DEST="${HOME}/Applications/AntigravitySplash.app"
fi

mkdir -p "${DATA_DIR}"
OLD_BUNDLE_CFG="${APP_DEST}/Contents/Resources/splash-config.json"
if [ -f "${OLD_BUNDLE_CFG}" ] && [ ! -f "${USER_CFG}" ]; then
  cp "${OLD_BUNDLE_CFG}" "${USER_CFG}"
fi

echo "==> [1/3] 构建并安装原生开机动画启动器与插件后台 v${VERSION}..."
chmod +x "${SCRIPT_DIR}/build-macos.sh"
"${SCRIPT_DIR}/build-macos.sh" "${APP_DEST}"

echo "==> [2/3] 写入安装元数据..."
INSTALLED_AT="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
cat > "${DATA_DIR}/install-info.json" <<EOF
{
  "sourceDir": "${ROOT_DIR}",
  "runtimeDir": "${APP_DEST}",
  "version": "${VERSION}",
  "installedAt": "${INSTALLED_AT}"
}
EOF

echo "==> [3/3] 部署 Antigravity 插件与 MCP 配置..."
PLUGIN_SRC="${ROOT_DIR}/plugin"
PLUGIN_DEST="${HOME}/.gemini/config/plugins/antigravity-splash"
if [ -d "${PLUGIN_SRC}" ]; then
  mkdir -p "${HOME}/.gemini/config/plugins"
  rm -rf "${PLUGIN_DEST}"
  cp -R "${PLUGIN_SRC}" "${PLUGIN_DEST}"
  MCP_BIN="${APP_DEST}/Contents/MacOS/AntigravitySplashMcp"
  if [ -f "${PLUGIN_DEST}/mcp_config.template.json" ]; then
    sed "s|{{MCP_COMMAND}}|${MCP_BIN}|g" "${PLUGIN_DEST}/mcp_config.template.json" > "${PLUGIN_DEST}/mcp_config.json"
    rm -f "${PLUGIN_DEST}/mcp_config.template.json"
  fi
  echo "插件与 MCP 配置已部署：${PLUGIN_DEST}"
fi

echo "macOS v${VERSION} 安装完成！请重启 Antigravity 中的 antigravity-splash_splash MCP 服务以启用管理面板。"
