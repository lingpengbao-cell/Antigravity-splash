# Antigravity 开机动画启动器 & 插件（v3.1.0）

面向 **Antigravity 2.0 桌面端** 的无损原生开机动画启动器与管理插件：完全不修改宿主 `app.asar`，抗客户端自动更新，支持 **Windows 10/11（x64）** 与 **macOS 12+（arm64 / x86_64）**。

---

## 内置动画预览

| `gemini-hello`（Hello 与四芒星） | `antigravity`（Antigravity 品牌流光） |
| :---: | :---: |
| ![gemini-hello 开机动画预览](docs/previews/gemini-hello.gif) | ![antigravity 开机动画预览](docs/previews/antigravity.gif) |
| 单线花体 Hello 书写 → 四边光轨汇入 → 流光四芒星穿入界面 | 四色流光图标渐显展字 → 角标锚定 → Google 径向扫掠拼合 |

---

## 核心特性

- **内置 MCP App 管理面板（v3）**：零外部运行时依赖的原生 stdio MCP 服务端（Windows C# / macOS Swift），提供 15 个工具与自包含交互式面板（`ui://antigravity-splash/manager.html`），支持在 Antigravity 侧边栏（`aux_pane`）与左侧导航全页（`global`）中直接切换动画、可视化调参（常用设置分段按钮 + 条件显隐 + 高级设置折叠 + 系统「减少动态效果」实时联动）、实时预览、查看冷启动耗时趋势、导出诊断包以及**面板内一键卸载**。
- **多动画包架构与内置动画库（`apiVersion = 1`）**：
  - 共享运行时（`assets/runtime/`）与动画包（`assets/animations/<id>/`）解耦，开箱内置 3 套动画：
    - `gemini-hello`（默认）：经典单线花体 Hello 书写，四边光轨汇入勾勒流光四芒星并穿入界面。
    - `antigravity`：四色流光 Antigravity 图标渐显展字，随后角标锚定与 Google 径向扫掠拼合。
    - `pulse-dots`：Google 四色光点旋转汇聚成流光光球，再放大穿入界面。
  - 支持 `fixed`（固定）、`random`（随机）、`sequence`（顺序轮播）、`daily`（每日轮换）四种选择策略，以及按动画独立的时长与参数覆写；生产异常时自动回退至 `gemini-hello`（`compact`）。
  - 提供 `_template` 模板、`tools/new-animation.{sh,ps1}` 脚手架与 `--dev` 开发调试台（时间轴拖动、4 种窗口尺寸预设、性能 HUD 与 5 项自动 Lint 校验）。
- **就绪门控退场**：异步拉起 Antigravity 后，原生端每 100ms 轮询主窗口就绪（稳定期 250ms）；若动画播完最短展示时主窗口仍未就绪，无缝进入呼吸等待，就绪后平滑退场并聚焦主窗口；超时（`maxWaitForAppMs`）与看门狗（`watchdogMs`）均优雅淡出，永不生硬闪关。
- **跟随主窗口模式（`matchApp`，默认）**：按 `state.json` 自学习缓存 → Antigravity `window_state.json` / `storage.json` → 当前屏 80% 居中兜底三级定位，退场时正好露出 Antigravity 主窗口；Windows 11 与 macOS 自动圆角；偏差 > 8px 时自动缓动对齐校正。保留 `fullscreen` 全屏模式可选。
- **浅色 / 深色主题适配**：自动探测 Antigravity 2.0 界面底色（`app_storage.json` / `settings.json`）与系统主题；浅色主题柔和穿入 `#FFFFFF`，深色主题穿入 `#1F1F1F`，无纯白强闪。
- **多种播放模式与无障碍**：
  - `full`（默认）：每次冷启动均播放完整版开机动画。
  - `compact`（精简）：跳过开场段，更快速进入主界面；`auto`（自动）可在前 3 次播放完整版后自动切换精简版。
  - `minimal`（~0.55s）：极简淡入淡出。可在设置中手动开启「遵循系统“减少动态效果”」（默认关闭），开启后若检测到系统已开启减少动态效果，播放模式会自动联动锁定为极简模式。
  - 任意时刻点击窗口或按 `Esc` / `Space` 均可平滑跳过。
- **安全资源加载与高性能原生淡出**：Windows 使用发行包内的官方 x64 WebView2Loader 并拦截用户动画资源请求。macOS 使用 `WKURLSchemeHandler`（`agsplash://`）。两端校验实际资源路径，并通过原生窗口释放输入和执行淡出。
- **外置配置 v3、Schema 校验与双端单图标体验**：用户配置统一存放在用户数据目录（不改动 macOS 原版 `.app` 签名），支持 `config.schema.json` 校验、跨进程写入锁与 v1/v2 配置自动迁移备份；Windows 端自动采集并写入 AUMID 防止任务栏双图标，macOS 端通过轻量级用户 `LaunchAgent`（`AntigravitySplashAgent`）无感监听原版 `Antigravity.app` 冷启动，彻底实现程序坞全程单图标与全入口触发。

---

## 目录结构

```text
Antigravity-splash/
├── VERSION                          # 唯一版本号来源（当前 3.1.0）
├── CHANGELOG.md
├── README.md
├── 一键安装.bat / 一键卸载.bat       # Windows 零终端双击安装/卸载入口（支持优雅重启与任务栏图标还原）
├── 一键安装.command / 一键卸载.command # macOS 零终端双击安装/卸载入口（预编译免 Xcode CLT + 优雅重启）
├── config.schema.json               # v3 配置 JSON Schema（双端共用）
├── splash-config.default.json       # 只读默认配置模板
├── .github/workflows/release.yml    # GitHub Actions 双仓库自动合包与双端发布工作流
├── docs/release.md                  # 双仓库合包发版、Secret 配置与本地联调手册
├── assets/
│   ├── runtime/                     # 双端共用运行时（host.html, dev.html, runtime.js, lib.js, runtime.css）
│   └── animations/
│       ├── pulse-dots/              # 主仓库唯一内置兜底动画（外部动画在构建/发版时自动合包）
│       └── _template/               # 新动画脚手架模板
│       ├── pulse-dots/              # 内置动画：四色光点汇聚
│       └── _template/               # 自定义动画包模板
├── ui/
│   └── manager/                     # MCP App 管理面板源码（构建产物输出至 ui/dist/manager.html）
├── docs/
│   ├── ANIMATION-GUIDE.md           # 自定义动画包开发指南
│   └── previews/                    # 内置开机动画 GIF 预览（gemini-hello.gif, antigravity.gif）
├── windows/
│   ├── src/{Launcher,Mcp,Shared}/   # 模块化 C# + WebView2 COM 源码
│   ├── build.ps1                    # 使用系统内置 csc.exe 编译启动器与 MCP 服务
│   ├── install.ps1                  # 部署运行时、写入 AUMID 快捷方式、部署插件，支持 -Status/-Repair
│   └── uninstall.ps1                # 无损还原桌面/开始菜单/任务栏固定快捷方式（支持 -RemoveAll / -KeepUserConfig）
├── macos/
│   ├── src/{Agent,Launcher,Mcp,Shared}/ # 原生 Swift + AppKit + WKWebView 源码（含单图标冷启动监听代理）
│   ├── build-macos.sh               # 构建管理面板、编译三原生二进制并 Ad-hoc 签名（支持 --universal）
│   ├── install-macos.sh             # 预编译优先免编译安装 .app、注册 LaunchAgent、迁移 Dock 固定项并部署插件
│   ├── uninstall-macos.sh           # 卸载 LaunchAgent 并移除 .app（支持 --all / --keep-config）
│   └── MACOS-HANDOVER-TEST.md       # macOS 实机验收测试清单
├── plugin/                          # Antigravity 原生插件（v3 Skill + MCP 配置模板）
│   ├── plugin.json
│   ├── mcp_config.template.json
│   ├── README.md
│   ├── assets/logo.svg
│   └── skills/antigravity-splash/SKILL.md
└── tools/
    ├── build-ui.{ps1,sh}            # 打包单文件 manager.html
    ├── new-animation.{ps1,sh}       # 创建自定义动画包脚手架
    └── package.{ps1,sh}             # 生成发布压缩包至 dist/
```

---

## 一键安装与卸载（普通用户推荐，零终端命令）

从 GitHub Release 下载对应系统的预编译压缩包并解压：
- **Windows**：
  - **安装 / 升级**：双击 `一键安装.bat` 即可完成安装；若检测到 Antigravity 正在运行，末尾会询问是否**优雅重启**以立即加载最新版本（未运行时则询问是否立即启动体验开机动画）。
  - **卸载**：双击 `一键卸载.bat`，或在 Antigravity 侧边栏「开机动画 → 维护」页直接点击**一键卸载**（可选保留个人配置与自定义动画）。卸载时会自动扫描并还原**桌面、开始菜单与任务栏固定快捷方式**，确保原版入口不失效。
- **macOS**：
  - **安装 / 升级**：双击 `一键安装.command` 即可直接安装预编译的 Universal Binary（`arm64 + x86_64`，**无需安装 Xcode 命令行工具**），安装末尾同样支持智能检测并询问优雅重启或直接启动 Antigravity。
  - **卸载**：双击 `一键卸载.command`，或在管理面板「维护」页直接点击**一键卸载**（可选保留个人配置与自定义动画），彻底清理后台监听代理、启动器与插件，不改动原版 `Antigravity.app`。

> Windows 安装器先验证新版目录，再分别替换启动快捷方式和 MCP 配置。当前进程可继续使用其已加载的运行时。升级后若选择暂不重启 Antigravity，也可在 Antigravity 的 MCP Servers 设置中重启 `antigravity-splash_splash` 服务，或下次重启软件后自动加载新版本。

---

## Windows 命令行快速开始（开发者）

1. **安装部署**（自动编译启动器与 MCP 服务、部署到 `%LOCALAPPDATA%\AntigravitySplash\releases\` 下独立的运行时目录、无损备份并更新桌面/开始菜单快捷方式与 AUMID、同步插件）：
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
   $install = Get-Content "$env:LOCALAPPDATA\AntigravitySplash\install-info.json" -Raw | ConvertFrom-Json
   $exe = Join-Path $install.runtimeDir 'AntigravitySplash.exe'
   & $exe --preview
   & $exe --preview --animation antigravity --mode full --debug
   & $exe --preview --mode compact --theme dark --simulate-ready-ms 5000 --debug
   & $exe --dev --animation gemini-hello
   ```
4. **无损卸载**（逐字节还原桌面/开始菜单快捷方式，并自动扫描还原任务栏固定图标）：
   ```powershell
   .\windows\uninstall.ps1
   # 一键彻底卸载（可配合 -KeepUserConfig 保留配置与自定义动画）：
   .\windows\uninstall.ps1 -RemoveAll -KeepUserConfig
   ```

---

## macOS 命令行快速开始（开发者）

1. **一键编译与安装**（需要 Xcode Command Line Tools：`xcode-select --install`；自动构建管理面板、编译 `AntigravitySplash` / `AntigravitySplashMcp` / `AntigravitySplashAgent`、Ad-hoc 签名、注册用户级 `LaunchAgent` 并部署插件）：
   ```bash
   chmod +x macos/*.sh tools/*.sh
   ./macos/install-macos.sh
   ```
   > 安装完成后重启 Antigravity（或重新加载 `antigravity-splash` 插件的 MCP 服务），即可在侧边栏 / 左侧导航打开 **开机动画** 管理面板。
2. **程序坞（Dock）单图标机制**：
   > 安装脚本会注册轻量后台代理 `local.antigravity.splash-agent`（监听 `NSWorkspace.willLaunchApplicationNotification`，不改写原版 `Antigravity.app` 签名），并自动将旧版 `AntigravitySplash.app` 固定项原地替换为原版 `/Applications/Antigravity.app`（可传 `--skip-dock-fix` 跳过）。日常直接点击程序坞中的原版 `Antigravity` 图标，或通过 Spotlight / Finder / 终端冷启动，都会自动弹出开机动画，**全程只显示 1 个 Dock 图标**。
3. **预览、调试台与卸载**：
   ```bash
   BIN="/Applications/AntigravitySplash.app/Contents/MacOS/AntigravitySplash"
   "$BIN" --preview --debug
   "$BIN" --preview --animation antigravity --mode full --debug
   "$BIN" --dev --animation gemini-hello
   ./macos/uninstall-macos.sh --all [--keep-config]
   ```

---

## 预览与开发台参数（双端一致）

| 参数 | 说明 |
|---|---|
| `--preview` | 预览模式：不拉起 Antigravity、不检查冷启动、不计入 `playCount` |
| `--dev` | 启动带标题栏的动画开发调试台（`dev.html`），支持时间轴拖动与自动 Lint |
| `--animation <id>` | 临时指定播放某个内置或用户动画包（如 `gemini-hello`、`antigravity`、`pulse-dots`） |
| `--mode full\|compact\|minimal` | 指定播放模式 |
| `--theme light\|dark` | 指定退场主题 |
| `--window matchApp\|fullscreen` | 指定窗口模式 |
| `--simulate-ready-ms <n>` | 预览时模拟 Antigravity 在 `n` 毫秒后就绪，用于检验呼吸等待状态 |
| `--rate <x>` | 播放倍速（如 `0.5`、`2.0`） |
| `--debug` | 左上角显示阶段、FPS 与单帧渲染耗时 |
| `--force-splash` | 非预览模式下忽略冷启动判定强制播放 |

---

## 自定义动画开发

使用脚手架在用户动画目录快速生成新动画包，再用 `--dev` 调试台实时开发与校验：

```bash
# macOS / Linux
./tools/new-animation.sh my-splash

# Windows PowerShell
.\tools\new-animation.ps1 my-splash
```

完整的动画包目录规范、生命周期 API（`apiVersion = 1`）、`manifest.json` 参数声明与主题适配指南请参见 [docs/ANIMATION-GUIDE.md](docs/ANIMATION-GUIDE.md)。

---

## 配置、用户动画与日志位置

| 项目 | Windows | macOS |
|---|---|---|
| 用户配置 | `%LOCALAPPDATA%\AntigravitySplash\splash-config.json` | `~/Library/Application Support/AntigravitySplash/splash-config.json` |
| 状态缓存 | `%LOCALAPPDATA%\AntigravitySplash\state.json` | `~/Library/Application Support/AntigravitySplash/state.json` |
| 用户动画包 | `%LOCALAPPDATA%\AntigravitySplash\animations\<id>\` | `~/Library/Application Support/AntigravitySplash/animations/<id>/` |
| 启动器日志 | `%LOCALAPPDATA%\AntigravitySplash\logs\last-run.log` | `~/Library/Application Support/AntigravitySplash/logs/last-run.log` |
| 监听代理日志 | — | `~/Library/Application Support/AntigravitySplash/logs/agent.log` |
| 后台监听代理配置 | — | `~/Library/LaunchAgents/local.antigravity.splash-agent.plist` |
| MCP 服务日志 | `%LOCALAPPDATA%\AntigravitySplash\logs\mcp.log` | `~/Library/Application Support/AntigravitySplash/logs/mcp.log` |
| 冷启动统计 | `%LOCALAPPDATA%\AntigravitySplash\logs\runs.jsonl` | `~/Library/Application Support/AntigravitySplash/logs/runs.jsonl` |
| 诊断导出包 | `%LOCALAPPDATA%\AntigravitySplash\diagnostics\` | `~/Library/Application Support/AntigravitySplash/diagnostics/` |
| Antigravity 插件 | `%USERPROFILE%\.gemini\config\plugins\antigravity-splash\` | `~/.gemini/config/plugins/antigravity-splash/` |
