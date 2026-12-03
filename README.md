# Antigravity 开机动画启动器 & 插件（v2）

面向 **Antigravity 2.0 桌面端** 的无损原生开机动画启动器：完全不修改宿主 `app.asar`，抗客户端自动更新，支持 **Windows 10/11（x64）** 与 **macOS 12+（arm64 / x86_64）**。

## v2 核心特性

- **就绪门控退场**：异步拉起 Antigravity 后，原生端每 100ms 轮询主窗口就绪（稳定期 250ms）；若动画播完最短展示时主窗口仍未就绪，四芒星无缝进入**呼吸等待**，就绪后平滑穿入退场并聚焦主窗口；超时（`maxWaitForAppMs`）与看门狗（`watchdogMs`）均优雅淡出，永不生硬闪关。
- **跟随主窗口模式（`matchApp`，默认）**：按 `state.json` 自学习缓存 → Antigravity `window_state.json` / `storage.json` → 当前屏 80% 居中兜底三级定位，退场时正好露出 Antigravity 主窗口；Windows 11 与 macOS 自动圆角；偏差 > 8px 时自动 ≤200ms 缓动对齐校正。保留 `fullscreen` 全屏模式可选。
- **浅色 / 深色主题适配**：自动探测 Antigravity 2.0 界面底色（`app_storage.json` / `settings.json`）与系统主题；浅色主题白光穿入 `#FFFFFF`，深色主题彩色星芒穿入 `#1F1F1F`，无纯白强闪。
- **多种播放模式与无障碍**：
  - `auto`（默认）：前 3 次播放 `full`（~4.6s），第 4 次起自动切换 `compact`（~2.8s，跳过 Hello 段）。
  - `minimal`（~0.55s）：四芒星直接淡入并淡出，无缩放与全屏白光；系统开启"减少动态效果"时自动启用。
- **高性能降采样渲染管线**：白色柔光管线降采样至 0.5x，每帧 `ctx.filter` 从 ~15 次降至 ≤ 3 次，4K 核显帧耗时远低于 12ms；取消逐帧 IPC 改由原生端执行 60Hz / `NSAnimationContext` 淡出。
- **Windows 任务栏图标合并（AUMID）**：自动从原快捷方式或运行中主窗口采集 `System.AppUserModel.ID` 并写入新快捷方式，防止任务栏出现双图标；支持 `-Status` 状态诊断与 `-Repair` 一键修复。
- **配置外置与 v1 自动迁移**：用户配置与日志统一放在用户数据目录（Windows `%LOCALAPPDATA%\AntigravitySplash\`，macOS `~/Library/Application Support/AntigravitySplash/`），不再修改 macOS `.app` 包内文件（不破坏签名）；自动迁移旧版 v1 配置并生成 `.v1.bak` 备份。

---

## 目录结构

```text
antigravity-splash/
├── VERSION                          # 唯一版本号来源
├── CHANGELOG.md
├── README.md
├── splash-config.default.json       # 只读默认配置模板
├── assets/
│   └── splash.html                  # 唯一动画源（双端生产与浏览器预览共用）
├── windows/
│   ├── src/*.cs                     # 模块化 C# + WebView2 COM 源码（零外部依赖）
│   ├── build.ps1                    # 使用系统内置 csc.exe 编译
│   ├── install.ps1                  # 部署到 %LOCALAPPDATA%\AntigravitySplash\app\、写入 AUMID、支持 -Status/-Repair
│   └── uninstall.ps1                # 逐字节还原原版快捷方式（可选 -RemoveAppData / -RemovePlugin）
├── macos/
│   ├── src/*.swift                  # 原生 Swift + AppKit + WKWebView 源码
│   ├── build-macos.sh
│   ├── install-macos.sh             # 自动迁移旧包内 v1 配置、构建签名、部署插件
│   └── uninstall-macos.sh
├── plugin/                          # Antigravity 原生插件（含无硬编码路径的 v2 Skill）
│   ├── plugin.json
│   ├── README.md
│   ├── assets/logo.svg
│   └── skills/antigravity-splash/SKILL.md
├── tools/
│   ├── package.ps1                  # 生成 dist/antigravity-splash-<ver>.zip
│   └── package.sh
└── dist/                            # 打包输出目录（已加入 .gitignore）
```

---

## Windows 快速开始

1. **安装部署**（自动编译、部署到 `%LOCALAPPDATA%\AntigravitySplash\app\`、无损备份并更新桌面/开始菜单快捷方式与 AUMID、同步插件）：
   ```powershell
   .\windows\install.ps1
   # 若全机开始菜单也存在 Antigravity.lnk，以管理员身份运行：
   .\windows\install.ps1 -IncludeMachine
   ```
2. **查看状态 / 更新后一键修复**：
   ```powershell
   .\windows\install.ps1 -Status
   .\windows\install.ps1 -Repair
   ```
3. **预览与调试**：
   ```powershell
   $exe = "$env:LOCALAPPDATA\AntigravitySplash\app\AntigravitySplash.exe"
   & $exe --preview
   & $exe --preview --mode compact --theme dark --simulate-ready-ms 5000 --debug
   & $exe --preview --mode minimal
   ```
4. **无损卸载**（逐字节还原原版快捷方式）：
   ```powershell
   .\windows\uninstall.ps1
   # 如需同时清除配置、日志与运行时：
   .\windows\uninstall.ps1 -RemoveAppData
   ```

---

## macOS 快速开始

1. **一键安装**（自动迁移旧版 `.app` 包内配置、构建签名 `AntigravitySplash.app` 并部署插件）：
   ```bash
   chmod +x macos/*.sh
   ./macos/install-macos.sh
   ```
2. **程序坞（Dock）推荐用法**：
   > macOS 上启动器进程与 Antigravity 主进程分属不同 App Bundle，同时运行时程序坞会同时出现两个图标（系统机制限制）。建议**仅将 `AntigravitySplash.app` 固定在程序坞，取消固定原版 `Antigravity.app`**，点击固定图标即可冷启动播放动画。
3. **预览与卸载**：
   ```bash
   /Applications/AntigravitySplash.app/Contents/MacOS/AntigravitySplash --preview --debug
   ./macos/uninstall-macos.sh [--remove-app-data] [--remove-plugin]
   ```

---

## 预览参数（双端一致）

| 参数 | 说明 |
|---|---|
| `--preview` | 预览模式：不拉起反重力、不检查冷启动、不计入 `playCount` |
| `--mode full\|compact\|minimal` | 指定播放模式 |
| `--theme light\|dark` | 指定退场主题 |
| `--window matchApp\|fullscreen` | 指定窗口模式 |
| `--simulate-ready-ms <n>` | 预览时模拟反重力在 `n` 毫秒后就绪，用于检验呼吸等待状态 |
| `--rate <x>` | 播放倍速（如 `0.5`、`2.0`） |
| `--debug` | 左上角显示阶段、FPS 与单帧渲染耗时 |
| `--force-splash` | 非预览模式下忽略冷启动判定强制播放 |

也可直接在浏览器打开 `assets/splash.html` 进行调试，支持同名 URL 参数，例如：
`assets/splash.html?mode=compact&theme=dark&readyMs=3000&rate=0.5&debug=1`

---

## 配置与日志位置

| 项目 | Windows | macOS |
|---|---|---|
| 用户配置 | `%LOCALAPPDATA%\AntigravitySplash\splash-config.json` | `~/Library/Application Support/AntigravitySplash/splash-config.json` |
| 状态缓存 | `%LOCALAPPDATA%\AntigravitySplash\state.json` | `~/Library/Application Support/AntigravitySplash/state.json` |
| 最近日志 | `%LOCALAPPDATA%\AntigravitySplash\logs\last-run.log` | `~/Library/Application Support/AntigravitySplash/logs/last-run.log` |
| 启动统计 | `%LOCALAPPDATA%\AntigravitySplash\logs\runs.jsonl` | `~/Library/Application Support/AntigravitySplash/logs/runs.jsonl` |
