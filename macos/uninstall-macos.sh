#!/usr/bin/env bash
set -euo pipefail

# macOS v3 一键卸载脚本（不改动原版 /Applications/Antigravity.app）
# 可选参数：
#   --all              彻底卸载（包含 LaunchAgent、.app、Antigravity 插件与数据目录）
#   --keep-config      配合 --all 使用：保留 splash-config.json 与 animations/，仅清理缓存与日志
#   --remove-app-data  同时删除 ~/Library/Application Support/AntigravitySplash/
#   --remove-plugin    同时删除 ~/.gemini/config/plugins/antigravity-splash/

REMOVE_APP_DATA=false
REMOVE_PLUGIN=false
KEEP_CONFIG=false
for arg in "$@"; do
  case "${arg}" in
    --all)             REMOVE_APP_DATA=true; REMOVE_PLUGIN=true ;;
    --keep-config)     KEEP_CONFIG=true ;;
    --remove-app-data) REMOVE_APP_DATA=true ;;
    --remove-plugin)   REMOVE_PLUGIN=true ;;
  esac
done

AGENT_LABEL="local.antigravity.splash-agent"
AGENT_PLIST="${HOME}/Library/LaunchAgents/${AGENT_LABEL}.plist"
GUI_DOMAIN="gui/$(id -u)"
if [ -f "${AGENT_PLIST}" ]; then
  launchctl bootout "${GUI_DOMAIN}/${AGENT_LABEL}" >/dev/null 2>&1 || launchctl unload "${AGENT_PLIST}" >/dev/null 2>&1 || true
  rm -f "${AGENT_PLIST}"
  echo "已卸载冷启动监听代理：${AGENT_PLIST}"
fi

REMOVED_ANY=false
for APP_PATH in "/Applications/AntigravitySplash.app" "${HOME}/Applications/AntigravitySplash.app"; do
  if [ -d "${APP_PATH}" ]; then
    rm -rf "${APP_PATH}"
    echo "已移除启动器：${APP_PATH}"
    REMOVED_ANY=true
  fi
done

if [ "${REMOVED_ANY}" = false ]; then
  echo "未在 /Applications 或 ~/Applications 中找到 AntigravitySplash.app。"
fi

DATA_DIR="${HOME}/Library/Application Support/AntigravitySplash"
if [ "${REMOVE_APP_DATA}" = true ] && [ -d "${DATA_DIR}" ]; then
  if [ "${KEEP_CONFIG}" = true ]; then
    rm -rf "${DATA_DIR}/logs" "${DATA_DIR}/diagnostics" "${DATA_DIR}/state.json" "${DATA_DIR}/install-info.json"
    echo "已清理缓存与日志，并保留个人配置与自定义动画：${DATA_DIR}"
  else
    rm -rf "${DATA_DIR}"
    echo "已删除用户数据目录：${DATA_DIR}"
  fi
elif [ -d "${DATA_DIR}" ]; then
  echo "提示：用户配置与日志保留在 ${DATA_DIR}（传 --all 可一并清理）。"
fi

PLUGIN_DIR="${HOME}/.gemini/config/plugins/antigravity-splash"
if [ "${REMOVE_PLUGIN}" = true ] && [ -d "${PLUGIN_DIR}" ]; then
  rm -rf "${PLUGIN_DIR}"
  echo "已移除 Antigravity 插件：${PLUGIN_DIR}"
elif [ -d "${PLUGIN_DIR}" ]; then
  echo "提示：配套插件仍保留在 ${PLUGIN_DIR}（传 --all 或 --remove-plugin 可一并移除）。"
fi

echo "卸载完成。原版 Antigravity.app 未受任何修改，可继续正常使用。"
