# Antigravity Splash v2.0.0 — macOS 交接与安装测试指南

> **适用对象**：在 macOS 端接手构建、实机安装与验收测试的 Antigravity Agent 或开发者。  
> **当前状态**：v2.0.0 已在 Windows 11 上完成 M0–M10 全量开发、单元测试与端到端实测；macOS 端 Swift 源码与安装脚本已按 `SPEC-v2.md` 对齐 M1–M6，但**尚未在真实 macOS 环境下编译与实机验证**。

---

## 0. 一键给 Mac 端 Antigravity 的启动提示词

把压缩包 `antigravity-splash-2.0.0.zip` 拷到 Mac 并解压后，在 Mac 端打开 Antigravity（打开解压后的 `antigravity-splash` 目录），可直接发送下面这段指令：

> 请阅读 `macos/MACOS-HANDOVER-TEST.md`，按文档中的 Step 0 → Step 1 → Step 2 依次在当前 macOS 机器上完成环境探测、编译安装与全部验收测试。若探测到 Antigravity 的路径/字段差异或 `swiftc` 编译报错，请直接修复源码并重新构建验证，最后输出逐项测试结果报告。

---

## 1. 交付包结构与 macOS 相关文件

解压 `antigravity-splash-2.0.0.zip` 后目录如下：

```text
antigravity-splash/
├── VERSION                          # 2.0.0（唯一版本号来源）
├── splash-config.default.json       # 只读默认配置（会打进 .app/Contents/Resources/）
├── assets/
│   └── splash.html                  # 双端共用动画页（协议 v2 + 降采样渲染管线）
├── macos/
│   ├── MACOS-HANDOVER-TEST.md       # 本文档
│   ├── src/
│   │   ├── PathsAndLog.swift        # Application Support 数据目录、日志、原子写入
│   │   ├── ConfigAndState.swift     # v2 配置解析、v1 自动迁移、state.json、runs.jsonl
│   │   ├── WindowAndTheme.swift     # Bundle ID 探测、CGWindowList 就绪探测、CG<->NS 坐标换算、主题与减弱动态效果探测
│   │   └── main.swift               # CLI 参数解析、SplashWindow、消息队列、NSAnimationContext 原生淡出、看门狗
│   ├── build-macos.sh               # swiftc 编译 + Info.plist + 复用图标 + Ad-hoc 签名
│   ├── install-macos.sh             # 迁移旧包内 v1 配置 + 构建安装 .app + 写 install-info.json + 部署插件
│   └── uninstall-macos.sh           # 移除 .app（可选 --remove-app-data / --remove-plugin）
├── plugin/                          # Antigravity 原生插件（v2.0.0，无硬编码路径）
└── tools/
    └── package.sh                   # macOS/Linux 打包脚本
```

### 运行时与数据目录约定（macOS）

| 用途 | 路径 |
|---|---|
| 启动器应用 | `/Applications/AntigravitySplash.app`（无写权限时自动安装到 `~/Applications/AntigravitySplash.app`） |
| 用户数据根目录 `<Data>` | `~/Library/Application Support/AntigravitySplash/` |
| 用户配置（不破坏 `.app` 签名） | `<Data>/splash-config.json` |
| 运行状态缓存 | `<Data>/state.json` |
| 安装元数据（供 Skill 定位源码） | `<Data>/install-info.json` |
| 日志与启动统计 | `<Data>/logs/last-run.log`、`<Data>/logs/runs.jsonl`（最多保留 50 条） |
| Antigravity 插件 | `~/.gemini/config/plugins/antigravity-splash/` |

---

## Step 0：macOS 端 M0 环境探测（必须先执行）

在编译安装前，先执行以下命令确认本机 Antigravity 的真实路径、Bundle ID 与用户数据文件结构：

```bash
echo "=== 1. 系统与工具链 ==="
sw_vers
uname -m
swiftc --version
[ -w /Applications ] && echo "/Applications writable: YES" || echo "/Applications writable: NO"

echo "=== 2. Antigravity.app 信息 ==="
AG_APP="/Applications/Antigravity.app"
[ -d "$AG_APP" ] || AG_APP="$HOME/Applications/Antigravity.app"
echo "AG_APP=$AG_APP"
if [ -f "$AG_APP/Contents/Info.plist" ]; then
  /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$AG_APP/Contents/Info.plist" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$AG_APP/Contents/Info.plist" 2>/dev/null || true
  find "$AG_APP/Contents/Resources" -maxdepth 1 -name '*.icns' 2>/dev/null || true
fi

echo "=== 3. Antigravity 用户数据目录 ==="
AG_DATA="$HOME/Library/Application Support/Antigravity"
ls -la "$AG_DATA" 2>/dev/null || echo "NOT FOUND: $AG_DATA"
[ -f "$AG_DATA/window_state.json" ] && echo "--- window_state.json ---" && cat "$AG_DATA/window_state.json"
[ -f "$AG_DATA/app_storage.json" ] && echo "--- hubSurfaceBackgroundColor ---" && grep -o '"hubSurfaceBackgroundColor"[^,}]*' "$AG_DATA/app_storage.json" || true
[ -f "$AG_DATA/User/globalStorage/storage.json" ] && echo "VSCode storage.json EXISTS"
[ -f "$AG_DATA/User/settings.json" ] && echo "VSCode settings.json EXISTS"

echo "=== 4. 检查旧版 v1 安装残留 ==="
for p in "/Applications/AntigravitySplash.app" "$HOME/Applications/AntigravitySplash.app"; do
  if [ -d "$p" ]; then
    echo "EXISTING: $p"
    [ -f "$p/Contents/Resources/splash-config.json" ] && echo "  Has v1 bundle splash-config.json"
  fi
done
```

### 如实测与代码预期有差异时的修改定位

1. **Antigravity 安装路径不在 `/Applications/Antigravity.app`**：可在用户配置 `<Data>/splash-config.json` 中设置 `app.macAppPath`，或在 `ConfigAndState.swift` 调整默认值。
2. **用户数据目录名称不是 `Antigravity`**：修改 `macos/src/PathsAndLog.swift` 中 `SplashPaths.antigravityUserDataDir`。
3. **窗口状态或主题字段名不同**：修改 `macos/src/WindowAndTheme.swift` 中 `MacAppLocator.resolveFromAntigravityFiles()` 与 `MacThemeProbe.readAppStorageTheme()`。
4. **Bundle ID 匹配**：`MacAppLocator.resolveTargetBundleId` 已自动从 `macAppPath/Contents/Info.plist` 读取 `CFBundleIdentifier`，无需写死；如需覆盖可填 `app.macBundleId`。

---

## Step 1：编译与一键安装

在解压后的 `antigravity-splash` 根目录执行：

```bash
chmod +x macos/*.sh tools/*.sh
./macos/install-macos.sh
```

### 安装后即时校验

```bash
APP="/Applications/AntigravitySplash.app"
[ -d "$APP" ] || APP="$HOME/Applications/AntigravitySplash.app"
DATA="$HOME/Library/Application Support/AntigravitySplash"

# 1. 校验版本与图标
/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist"
ls -la "$APP/Contents/Resources/"

# 2. 校验 Ad-hoc 签名完整
codesign --verify --deep --strict --verbose=2 "$APP"

# 3. 校验 install-info.json 与插件部署
cat "$DATA/install-info.json"
cat "$HOME/.gemini/config/plugins/antigravity-splash/plugin.json"
```

**编译常见排查提示**（若 `swiftc` 报错，Agent 可直接修复后重跑 `./macos/install-macos.sh`）：
- Swift 5.x / 6 严格并发检查：若较新 Xcode 16+ 提示 `@Sendable` 或主线程隔离警告，检查 `Timer` 回调与 `NSAnimationContext.runAnimationGroup` 闭包。
- `WKWebView` 的 `setValue(false, forKey: "drawsBackground")` 在 macOS 12–15 均有效；若遇到异常可包一层 `responds(to:)` 检查。

---

## Step 2：macOS 端逐项验收测试清单

先设置便捷变量：

```bash
APP="/Applications/AntigravitySplash.app"
[ -d "$APP" ] || APP="$HOME/Applications/AntigravitySplash.app"
BIN="$APP/Contents/MacOS/AntigravitySplash"
DATA="$HOME/Library/Application Support/AntigravitySplash"
```

### T1. 完整模式 + 调试叠加层 + 原生淡出（A1 / M5 / F1）

```bash
"$BIN" --preview --mode full --theme light --debug
cat "$DATA/logs/last-run.log"
```

**预期**：
- 首帧纯黑无闪白，窗口位置跟随上次 Antigravity 窗口或居中 80%，非全屏/非最大化时呈现 10px 圆角；
- 左上角显示 Phase / FPS / Frame 耗时（目标 ≤ 8–12ms）；
- 日志出现：`JS ready (version=2.0.0)` → `Intro` → `Trails` → `StarTrace` → `ColorRetract` → `HoldMin` → `Exit` → `Native fade started: durationMs=288` → `JS done (reason=completed)`；
- 总动画时长约 4.6s，`state.json` 中 `playCount` **未增加**。

### T2. 就绪门控与呼吸等待（B1）

```bash
"$BIN" --preview --mode compact --simulate-ready-ms 5500 --debug
cat "$DATA/logs/last-run.log"
```

**预期**：
- 跳过 Hello，约 2.0s 后进入 `Waiting`（日志记 `JS entered waiting state`），四芒星轻微呼吸缩放（`1 ± 0.03`），进出等待无跳帧；
- 约 5.5s 触发 `Simulated app-ready` 后立刻切入 `Exit` 并原生淡出。

### T3. 深色主题 + 全屏模式（D1 / M4）

```bash
"$BIN" --preview --mode compact --theme dark --window fullscreen
cat "$DATA/logs/last-run.log"
```

**预期**：
- 全屏覆盖（`.screenSaver` 层级，含菜单栏与程序坞区域），无圆角；
- 退场径向光晕为 `#1F1F1F`，彩色星芒穿入深色界面，全程无大面积纯白闪光。

### T4. 极简模式（D3）

```bash
"$BIN" --preview --mode minimal
cat "$DATA/logs/last-run.log"
```

**预期**：
- 四芒星直接淡入（250ms）→ 原生淡出（300ms），总动画约 0.55s，无放大与全屏白光。

### T5. 任意时刻跳过（A3）

```bash
"$BIN" --preview --mode full --rate 0.4
```

**预期**：
- 测试点击窗口、按 `Esc`、按 `Space` 三种方式均平滑淡出退出；
- 在刚执行命令、页面尚未渲染完成前立刻点击或按 `Esc`，也应直接触发原生平滑淡出（无卡死、无无效点击）。

### T6. 外置配置与签名保护（E4 / M1）

```bash
# 修改外置用户配置（例如把 debug.showPhaseOverlay 改为 true 或修改 playbackRate）
plutil -lint "$DATA/splash-config.json" || python3 -m json.tool "$DATA/splash-config.json" > /dev/null

# 修改外部配置后验证 .app 签名依然有效
codesign --verify --deep --strict --verbose=2 "$APP"
```

**预期**：
- 修改 `<Data>/splash-config.json` 后无需重编译，下次启动立刻生效，且 `codesign --verify` 返回成功（签名未被破坏）。

### T7. v1 配置自动迁移（E5 / M2）

```bash
cp "$DATA/splash-config.json" /tmp/ag-v2-backup.json
cat > "$DATA/splash-config.json" <<'EOF'
{
  "enabled": true,
  "coldStartOnly": true,
  "antigravityAppPath": "/Applications/Antigravity.app",
  "playbackRate": 1.2,
  "maxDurationMs": 10000,
  "timings": { "starHoldMs": 400, "exitFadeMs": 700 }
}
EOF

"$BIN" --preview --mode minimal
ls -la "$DATA/splash-config.json.v1.bak"
cat "$DATA/splash-config.json"

# 还原之前的 v2 配置
mv /tmp/ag-v2-backup.json "$DATA/splash-config.json"
rm -f "$DATA/splash-config.json.v1.bak"
```

**预期**：
- 自动生成 `splash-config.json.v1.bak`；
- 迁移后的 `splash-config.json` 包含 `"configVersion": 2`、`app.macAppPath`、`playback.playbackRate: 1.2`、`readiness.watchdogMs: 10000`、`timings.starHoldMinMs: 400`、`timings.exitMs: 700`。

### T8. 真实冷启动、热启动跳过、跟随窗口与聚焦（A1 / A2 / B4 / C1–C4 / M3 / M6）

1. **热启动测试（A2 / M3）**：保持 Antigravity 正在运行，执行 `"$BIN"`：
   - 预期：日志记录 `alreadyRunning=true shouldPlay=false`，不播动画、立即退出。
2. **真实冷启动测试（A1 / B4 / C1 / M6）**：完全退出 Antigravity（`Cmd+Q`），从终端执行 `open "$APP"`（或直接点击程序坞中的 `AntigravitySplash.app`）：
   - 预期：
     - **不会弹出**“屏幕录制权限”系统授权框（因为只读 `CGWindowList` 几何边界，不读窗口标题）；
     - 动画播放期间后台拉起 Antigravity，探测到主窗口并等待 250ms 稳定期；
     - 若窗口偏差 > 8px，动画窗口以 ≤ 180ms ease-out 平滑移动/缩放对齐至 Antigravity 主窗口位置；
     - 淡出后露出的正是 Antigravity 主窗口，且 Antigravity 自动获得焦点；
     - 检查 `cat "$DATA/state.json"`：`playCount` 已加 1，`lastWindowBounds` 已记录实际窗口坐标；
     - 检查 `tail -n 5 "$DATA/logs/runs.jsonl"`：包含 `appReadyMs`、`durationMs`、`exitReason`。
3. **二次位置匹配与多显示器测试（C1 / C2 / C3）**：
   - 将 Antigravity 窗口拖到非居中位置（或副屏），退出后再次冷启动，验证动画窗口与上次 Antigravity 窗口位置重合（误差 ≤ 8px）；
   - 若有外接显示器，重点验证主副屏高度不同或副屏在主屏上方/左侧时，`cgRectToNSRect` 换算后 Y 坐标无上下颠倒。

### T9. 无障碍“减弱动态效果”测试（D3）

- 打开 **系统设置 → 辅助功能 → 显示 → 减弱动态效果**；
- 执行 `"$BIN" --preview`（不传 `--mode`）；
- 预期：日志中 `reducedMotion=true`、`mode=minimal`，播放极简淡入淡出模式。测试完可关闭该系统选项。

### T10. 卸载验证（如不需要保留测试环境时执行）

```bash
./macos/uninstall-macos.sh
# 如需彻底清理配置、状态、日志与插件：
# ./macos/uninstall-macos.sh --remove-app-data --remove-plugin
```

---

## Step 3：macOS 日常使用说明

- **程序坞（Dock）单图标机制**：安装脚本会注册轻量级用户 `LaunchAgent`（`~/Library/LaunchAgents/local.antigravity.splash-agent.plist`）监听原版 `Antigravity.app` 冷启动，并自动将程序坞中的旧版 `AntigravitySplash.app` 固定项替换为原版 `Antigravity.app`。日常直接点击原版 `Antigravity.app`（或通过 Spotlight / Finder 启动）即可自动播放开机动画，**运行全程仅显示 1 个图标**。
- **统计查看**：随时运行 `tail -n 20 "$HOME/Library/Application Support/AntigravitySplash/logs/runs.jsonl"` 查看最近冷启动的 `appReadyMs` 耗时，按需调整 `readiness.maxWaitForAppMs` 或 `playback.playMode`。

---

## Step 4：测试回报模板（Mac 端测完可回填）

```text
- macOS 版本 / 芯片：
- Antigravity.app Bundle ID / 版本：
- window_state.json / app_storage.json 实测路径：
- 编译结果（是否有修复）：
- 通过项：T1 / T2 / T3 / T4 / T5 / T6 / T7 / T8 / T9 / T10
- 实测 FPS 与单帧耗时（--debug）：
- 发现的问题与修改文件：
```
