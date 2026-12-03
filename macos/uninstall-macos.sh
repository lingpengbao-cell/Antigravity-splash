#!/usr/bin/env bash
set -euo pipefail

# macOS v2 一键卸载脚本（不改动原版 /Applications/Antigravity.app）
# 可选参数：
#   --remove-app-data  同时删除 ~/Library/Application Support/AntigravitySplash/
#   --remove-plugin    同时删除 ~/.gemini/config/plugins/antigravity-splash/

REMOVE_APP_DATA=false
REMOVE_PLUGIN=false
for arg in "$@"; do
  case "${arg}" in
    --remove-app-data) REMOVE_APP_DATA=true ;;
    --remove-plugin)   REMOVE_PLUGIN=true ;;
  esac
done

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
  rm -rf "${DATA_DIR}"
  echo "已删除用户数据目录：${DATA_DIR}"
elif [ -d "${DATA_DIR}" ]; then
  echo "提示：用户配置与日志保留在 ${DATA_DIR}（传 --remove-app-data 可一并清理）。"
fi

PLUGIN_DIR="${HOME}/.gemini/config/plugins/antigravity-splash"
if [ "${REMOVE_PLUGIN}" = true ] && [ -d "${PLUGIN_DIR}" ]; then
  rm -rf "${PLUGIN_DIR}"
  echo "已移除 Antigravity 插件：${PLUGIN_DIR}"
elif [ -d "${PLUGIN_DIR}" ]; then
  echo "提示：配套插件仍保留在 ${PLUGIN_DIR}（传 --remove-plugin 可一并移除）。"
fi

echo "卸载完成。请从 /Applications 将原版 Antigravity.app 拖回程序坞即可。"
