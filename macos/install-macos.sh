#!/usr/bin/env bash
set -euo pipefail

# macOS v2 一键安装脚本：
#   1) 检测旧版 .app 包内是否存有用户修改过的 v1 配置，若有则先迁移到 Application Support
#   2) 编译并安装原生开机动画启动器 AntigravitySplash.app
#   3) 写入 install-info.json 并部署 Antigravity 插件到 ~/.gemini/config/plugins/antigravity-splash/

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
DATA_DIR="${HOME}/Library/Application Support/AntigravitySplash"
USER_CFG="${DATA_DIR}/splash-config.json"

VERSION="2.0.0"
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
  echo "提示：/Applications 无直接写权限，将自动安装到 ${APP_DEST}"
fi

# §10: 安装覆盖前，如检测到旧版 .app 包内存在 v1 splash-config.json，先保留迁移到 Application Support
mkdir -p "${DATA_DIR}"
OLD_BUNDLE_CFG="${APP_DEST}/Contents/Resources/splash-config.json"
if [ -f "${OLD_BUNDLE_CFG}" ] && [ ! -f "${USER_CFG}" ]; then
  cp "${OLD_BUNDLE_CFG}" "${USER_CFG}"
  echo "已检测到旧版 .app 包内配置，已复制到 ${USER_CFG}（首次启动将自动迁移为 v2 并生成 .v1.bak 备份）。"
fi

echo "==> [1/3] 构建并安装原生开机动画启动器 v${VERSION}..."
chmod +x "${SCRIPT_DIR}/build-macos.sh"
"${SCRIPT_DIR}/build-macos.sh" "${APP_DEST}"

echo ""
echo "==> [2/3] 写入安装元数据（install-info.json）..."
INSTALLED_AT="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
cat > "${DATA_DIR}/install-info.json" <<EOF
{
  "sourceDir": "${ROOT_DIR}",
  "runtimeDir": "${APP_DEST}",
  "version": "${VERSION}",
  "installedAt": "${INSTALLED_AT}"
}
EOF

echo ""
echo "==> [3/3] 部署 Antigravity 原生插件（/plugin）..."
PLUGIN_SRC="${ROOT_DIR}/plugin"
PLUGIN_DEST="${HOME}/.gemini/config/plugins/antigravity-splash"

if [ -d "${PLUGIN_SRC}" ]; then
  mkdir -p "${HOME}/.gemini/config/plugins"
  rm -rf "${PLUGIN_DEST}"
  cp -R "${PLUGIN_SRC}" "${PLUGIN_DEST}"
  echo "插件已部署：${PLUGIN_DEST}"
else
  echo "警告：未找到内置插件目录 ${PLUGIN_SRC}，已跳过插件部署。" >&2
fi

echo ""
echo "=========================================="
echo "macOS 安装完成（v${VERSION}）！"
echo "=========================================="
echo "1) 预览开机动画："
echo "   \"${APP_DEST}/Contents/MacOS/AntigravitySplash\" --preview"
echo "2) 程序坞推荐用法："
echo "   将 ${APP_DEST} 固定在程序坞，取消固定原版 Antigravity 图标，减少程序坞视觉重复。"
echo "3) 修改配置（位于 Application Support，不会破坏 .app 签名）："
echo "   ${USER_CFG}"
echo "4) 查看日志与统计："
echo "   ${DATA_DIR}/logs/last-run.log"
echo "   ${DATA_DIR}/logs/runs.jsonl"
echo "5) 如需卸载："
echo "   \"${SCRIPT_DIR}/uninstall-macos.sh\" [--remove-app-data] [--remove-plugin]"
