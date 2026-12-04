#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "${SCRIPT_DIR}"

echo "=================================================="
echo "      Antigravity 开机动画 · macOS 一键安装"
echo "=================================================="
echo ""

# 尝试清理下载压缩包可能自带的隔离属性，避免首次运行被拦截
xattr -dr com.apple.quarantine "${SCRIPT_DIR}" >/dev/null 2>&1 || true

chmod +x "${SCRIPT_DIR}/macos/"*.sh "${SCRIPT_DIR}/tools/"*.sh 2>/dev/null || true

if "${SCRIPT_DIR}/macos/install-macos.sh"; then
  echo ""
  echo "=================================================="
  echo "  安装成功！"
  echo "  1. 重启 Antigravity 后，即可在侧边栏看到最新版「开机动画」面板。"
  echo "  2. 以后直接点击原版 Antigravity 图标冷启动即可自动播放动画。"
  echo "=================================================="
  echo ""

  AG_APP="/Applications/Antigravity.app"
  [ -d "${AG_APP}" ] || AG_APP="${HOME}/Applications/Antigravity.app"

  if [ -d "${AG_APP}" ]; then
    if pgrep -f "/Antigravity.app/Contents/MacOS/" >/dev/null 2>&1; then
      read -r -p "检测到 Antigravity 正在运行，需重启才能加载最新版本。是否立即重启？[y/N，默认 N] " RESTART_ANS
      case "${RESTART_ANS:-N}" in
        [yY]|[yY][eE][sS])
          echo "正在请求 Antigravity 优雅退出..."
          osascript -e 'tell application "Antigravity" to quit' >/dev/null 2>&1 || true
          EXITED=false
          for _ in $(seq 1 20); do
            if ! pgrep -f "/Antigravity.app/Contents/MacOS/" >/dev/null 2>&1; then
              EXITED=true
              break
            fi
            sleep 0.5
          done
          if [ "${EXITED}" = true ]; then
            sleep 0.4
            echo "正在重新启动 Antigravity..."
            open -a "${AG_APP}"
          else
            echo "Antigravity 尚未退出（可能存在未保存的内容），已取消自动重启，请稍后手动重启。"
          fi
          ;;
        *)
          echo "已跳过重启。下次重启 Antigravity（或在 MCP Servers 设置中重启服务）后即可生效。"
          ;;
      esac
    else
      read -r -p "是否立即启动 Antigravity 体验开机动画？[Y/n，默认 Y] " LAUNCH_ANS
      case "${LAUNCH_ANS:-Y}" in
        [nN]|[nN][oO])
          ;;
        *)
          echo "正在启动 Antigravity..."
          open -a "${AG_APP}"
          ;;
      esac
    fi
  fi
else
  echo ""
  echo "安装过程中遇到错误，请查看上方提示信息。"
fi

echo ""
read -r -p "按回车键关闭窗口..." _
