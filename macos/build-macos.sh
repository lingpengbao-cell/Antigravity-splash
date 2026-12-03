#!/usr/bin/env bash
set -euo pipefail

# 在 macOS 上编译生成零外部依赖的原生 AntigravitySplash.app 启动器（v2）
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
OUT_APP="${1:-${ROOT_DIR}/AntigravitySplash.app}"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "错误：未检测到 swiftc。请先运行 xcode-select --install 安装 Xcode 命令行工具。" >&2
  exit 1
fi

VERSION="2.0.0"
if [ -f "${ROOT_DIR}/VERSION" ]; then
  VERSION="$(tr -d ' \t\r\n' < "${ROOT_DIR}/VERSION")"
fi

# 自动识别原生 CPU 架构（即使在 Rosetta 终端中运行也能在 Apple Silicon 上编出原生 arm64）
ARCH="$(uname -m)"
if [ "${ARCH}" = "x86_64" ] && [ "$(sysctl -in sysctl.proc_translated 2>/dev/null || echo 0)" = "1" ]; then
  ARCH="arm64"
fi
MIN_MACOS="12.0"
TARGET_TRIPLE="${ARCH}-apple-macos${MIN_MACOS}"

echo "正在为 ${TARGET_TRIPLE} 构建 AntigravitySplash.app v${VERSION} -> ${OUT_APP} ..."
rm -rf "${OUT_APP}"
mkdir -p "${OUT_APP}/Contents/MacOS" "${OUT_APP}/Contents/Resources/assets"

# 编译 macos/src/*.swift，显式指定 -target 兼容 macOS 12+
swiftc -O \
  -target "${TARGET_TRIPLE}" \
  -framework Cocoa \
  -framework WebKit \
  -framework QuartzCore \
  "${SCRIPT_DIR}/src/PathsAndLog.swift" \
  "${SCRIPT_DIR}/src/ConfigAndState.swift" \
  "${SCRIPT_DIR}/src/WindowAndTheme.swift" \
  "${SCRIPT_DIR}/src/main.swift" \
  -o "${OUT_APP}/Contents/MacOS/AntigravitySplash"

chmod +x "${OUT_APP}/Contents/MacOS/AntigravitySplash"

cp "${ROOT_DIR}/assets/splash.html" "${OUT_APP}/Contents/Resources/assets/splash.html"
cp "${ROOT_DIR}/splash-config.default.json" "${OUT_APP}/Contents/Resources/splash-config.default.json"
printf '%s\n' "${VERSION}" > "${OUT_APP}/Contents/Resources/VERSION"

# 如本机已安装 /Applications/Antigravity.app，自动复用其应用图标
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

# 清除 quarantine 隔离属性并进行本地 Ad-hoc 签名（用户配置位于 Application Support，后续改配置不会破坏签名）
xattr -cr "${OUT_APP}" 2>/dev/null || true
if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "${OUT_APP}" >/dev/null 2>&1 || true
fi

touch "${OUT_APP}"
LSREG="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "${LSREG}" ]; then
  "${LSREG}" -f "${OUT_APP}" >/dev/null 2>&1 || true
fi

echo "构建完成：${OUT_APP} (v${VERSION})"
echo "预览测试：\"${OUT_APP}/Contents/MacOS/AntigravitySplash\" --preview"
echo "用户配置：~/Library/Application Support/AntigravitySplash/splash-config.json"
