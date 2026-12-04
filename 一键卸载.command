#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "${SCRIPT_DIR}"

echo "=================================================="
echo "      Antigravity 开机动画 · macOS 一键卸载"
echo "=================================================="
echo ""
echo "此操作将停止并移除后台监听代理、AntigravitySplash.app 与配套插件。"
echo "原版 Antigravity.app 不会被修改。"
echo ""
read -r -p "是否保留你的个人配置与自定义动画？[Y/n，默认 Y 保留] " KEEP_ANS
KEEP_ANS="${KEEP_ANS:-Y}"

chmod +x "${SCRIPT_DIR}/macos/uninstall-macos.sh" 2>/dev/null || true

case "${KEEP_ANS}" in
  [nN]|[nN][oO])
    "${SCRIPT_DIR}/macos/uninstall-macos.sh" --all
    ;;
  *)
    "${SCRIPT_DIR}/macos/uninstall-macos.sh" --all --keep-config
    ;;
esac

echo ""
echo "=================================================="
echo "  卸载完成！请重启 Antigravity 使侧边栏插件图标消失。"
echo "=================================================="
echo ""
read -r -p "按回车键关闭窗口..." _
