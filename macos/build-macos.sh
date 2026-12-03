#!/usr/bin/env bash
set -euo pipefail

# 在 macOS 上编译生成零外部依赖的原生 AntigravitySplash.app 启动器 + AntigravitySplashMcp（v3）
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
OUT_APP="${1:-${ROOT_DIR}/AntigravitySplash.app}"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "错误：未检测到 swiftc。请先运行 xcode-select --install 安装 Xcode 命令行工具。" >&2
  exit 1
fi

VERSION="3.0.2"
if [ -f "${ROOT_DIR}/VERSION" ]; then
  VERSION="$(tr -d ' \t\r\n' < "${ROOT_DIR}/VERSION")"
fi

ARCH="$(uname -m)"
if [ "${ARCH}" = "x86_64" ] && [ "$(sysctl -in sysctl.proc_translated 2>/dev/null || echo 0)" = "1" ]; then
  ARCH="arm64"
fi
MIN_MACOS="12.0"
TARGET_TRIPLE="${ARCH}-apple-macos${MIN_MACOS}"

# 构建管理面板 HTML
if [ -f "${ROOT_DIR}/tools/build-ui.sh" ]; then
  chmod +x "${ROOT_DIR}/tools/build-ui.sh"
  "${ROOT_DIR}/tools/build-ui.sh" "${ROOT_DIR}/ui/dist/manager.html"
fi

echo "正在为 ${TARGET_TRIPLE} 构建 AntigravitySplash.app v${VERSION} -> ${OUT_APP} ..."
rm -rf "${OUT_APP}"
mkdir -p "${OUT_APP}/Contents/MacOS" "${OUT_APP}/Contents/Resources/assets" "${OUT_APP}/Contents/Resources/ui" "${OUT_APP}/Contents/Resources/docs"

SHARED_SRCS=(
  "${SCRIPT_DIR}/src/Shared/PathsAndLog.swift"
  "${SCRIPT_DIR}/src/Shared/SchemaValidator.swift"
  "${SCRIPT_DIR}/src/Shared/ConfigAndState.swift"
  "${SCRIPT_DIR}/src/Shared/AnimationCatalog.swift"
)

# 1. 编译启动器 AntigravitySplash
swiftc -O \
  -target "${TARGET_TRIPLE}" \
  -framework Cocoa \
  -framework WebKit \
  -framework QuartzCore \
  "${SHARED_SRCS[@]}" \
  "${SCRIPT_DIR}/src/Launcher/WindowAndTheme.swift" \
  "${SCRIPT_DIR}/src/Launcher/SchemeHandler.swift" \
  "${SCRIPT_DIR}/src/Launcher/main.swift" \
  -o "${OUT_APP}/Contents/MacOS/AntigravitySplash"

# 2. 编译插件后台 AntigravitySplashMcp
swiftc -O \
  -target "${TARGET_TRIPLE}" \
  "${SHARED_SRCS[@]}" \
  "${SCRIPT_DIR}/src/Mcp/McpServer.swift" \
  -o "${OUT_APP}/Contents/MacOS/AntigravitySplashMcp"

# 3. 编译后台冷启动监听代理 AntigravitySplashAgent（轻量无 WebKit，实现单图标体验）
swiftc -O \
  -target "${TARGET_TRIPLE}" \
  -framework Cocoa \
  "${SHARED_SRCS[@]}" \
  "${SCRIPT_DIR}/src/Agent/AgentMain.swift" \
  -o "${OUT_APP}/Contents/MacOS/AntigravitySplashAgent"

chmod +x \
  "${OUT_APP}/Contents/MacOS/AntigravitySplash" \
  "${OUT_APP}/Contents/MacOS/AntigravitySplashMcp" \
  "${OUT_APP}/Contents/MacOS/AntigravitySplashAgent"

cp -R "${ROOT_DIR}/assets/runtime" "${OUT_APP}/Contents/Resources/assets/runtime"
cp -R "${ROOT_DIR}/assets/animations" "${OUT_APP}/Contents/Resources/assets/animations"
cp "${ROOT_DIR}/splash-config.default.json" "${OUT_APP}/Contents/Resources/splash-config.default.json"
cp "${ROOT_DIR}/config.schema.json" "${OUT_APP}/Contents/Resources/config.schema.json"
[ -f "${ROOT_DIR}/ui/dist/manager.html" ] && cp "${ROOT_DIR}/ui/dist/manager.html" "${OUT_APP}/Contents/Resources/ui/manager.html"
[ -f "${ROOT_DIR}/docs/ANIMATION-GUIDE.md" ] && cp "${ROOT_DIR}/docs/ANIMATION-GUIDE.md" "${OUT_APP}/Contents/Resources/docs/ANIMATION-GUIDE.md"
cp "${SCRIPT_DIR}/uninstall-macos.sh" "${OUT_APP}/Contents/Resources/uninstall-macos.sh"
printf '%s\n' "${VERSION}" > "${OUT_APP}/Contents/Resources/VERSION"

ICON_PLIST=""
if [ -d "/Applications/Antigravity.app/Contents/Resources" ]; then
  ICNS_SRC="$(find "/Applications/Antigravity.app/Contents/Resources" -maxdepth 1 -name '*.icns' | head -n 1 || true)"
  if [ -n "${ICNS_SRC}" ] && [ -f "${ICNS_SRC}" ]; then
    cp "${ICNS_SRC}" "${OUT_APP}/Contents/Resources/AppIcon.icns"
    ICON_PLIST="  <key>CFBundleIconFile</key>
  <string>AppIcon</string>"
  fi
fi

cat > "${OUT_APP}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleExecutable</key>
  <string>AntigravitySplash</string>
  <key>CFBundleIdentifier</key>
  <string>local.antigravity.splash-launcher</string>
  <key>CFBundleName</key>
  <string>Antigravity Splash</string>
  <key>CFBundleDisplayName</key>
  <string>Antigravity</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleSignature</key>
  <string>????</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>${MIN_MACOS}</string>
  <key>CFBundleSupportedPlatforms</key>
  <array>
    <string>MacOSX</string>
  </array>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
${ICON_PLIST}
</dict>
</plist>
EOF

xattr -cr "${OUT_APP}" 2>/dev/null || true
if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "${OUT_APP}" >/dev/null 2>&1 || true
fi

echo "构建完成：${OUT_APP} (v${VERSION})"
