# Changelog

All notable changes to `antigravity-splash` are documented in this file.

## [3.1.0]

- 配置和运行状态采用跨进程写事务，支持指定配置节重置、只读预检及迁移备份。
- 双端共用 MCP 工具契约，补齐 macOS 的统计建议、预览参数与窗口对齐。
- 新增首帧期限、基础动画兜底和动画隔离，可在动画库清除失败记录。
- 新增支持键盘和读屏器的跳过按钮，支持刘海安全区和高分屏像素预算。
- 诊断包默认脱敏，启动数据记录首帧、宿主就绪与输入交接耗时。
- Windows 升级先验证独立的运行时目录，再原子更新各启动入口。旧版进程可继续使用原有文件。

## [3.0.4] - 2026-12-04

### Added
- **Dual-Repository Automatic Bundle Release Pipeline**:
  - Added centralized animations source config (`tools/animations-source.json`), quality-gate validator (`tools/validate-animations.py`), and cross-platform local sync scripts (`tools/sync-animations.sh`, `tools/sync-animations.ps1`) that validate manifest schema, `apiVersion` / `minRuntime` compatibility, duplicate IDs, and asset integrity before bundling, while keeping `git status` clean via `.gitignore`.
  - Upgraded `.github/workflows/release.yml` into a 4-stage pipeline (`prepare-bundle` → `build-macos` & `build-windows` → `publish-release`) supporting `v*` tag releases, `workflow_dispatch` (custom `animations_ref`, `release_tag`, `prerelease`), and `repository_dispatch` (`animations-updated` draft releases), automatically generating `bundle-manifest.json`, `SHA256SUMS.txt`, and a built-in animations table in GitHub Release Notes.
  - Added `docs/release.md` documenting Private animations repo Secret setup, local sync, and release workflows.

### Changed
- **Built-in Animation Split & Skip-Hint Cleanup**:
  - Migrated `antigravity` (`v1.0.1`) and `gemini-hello` (`v1.0.1`) to the dedicated animations repository (`Antigravity-splash-anime`) with `"ui": { "showSkipHint": false }` to hide the "点击、Esc 或空格跳过" hint text while keeping click/Esc/Space skip interaction intact.
  - Plugin repository Git history now retains only `pulse-dots` (keeping `"showSkipHint": true`) and `_template`; updated macOS and Windows selection fallback priority to `active → gemini-hello (if present) → pulse-dots → first valid`, and Windows inline fallback to `pulse-dots`.
  - Set `.ag-skip-hint` to `display: none` by default in `assets/runtime/runtime.css` (and explicit `block`/`none` toggle in `assets/runtime/runtime.js`) to eliminate any initial flash of skip-hint text.

### Fixed
- **Full-Screen Preview & Multi-Window State Adaptation (macOS & Windows)**:
  - **macOS**: Overrode `SplashWindow.constrainFrameRect` so borderless full-screen splash windows are no longer clipped back to `visibleFrame` (fixing Dock/Menu Bar gap); added Tier 0 live Antigravity window detection in preview mode; upgraded full-screen `matchApp` windows to `.screenSaver` level with `[.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]`; added Notch `safeAreaInsets.top`-aware full-screen detection; fixed CG/AppKit coordinate conversion and `monitorId` persistence in `state.lastWindowBounds`; added display-change frame sync.
  - **Windows**: Added Tier 0 live Antigravity window detection in preview mode; checked full-screen physical bounds before `IsZoomed` so maximized-then-F11 windows cover the taskbar cleanly; enforced `SetWindowPos(HWND_TOPMOST, ...)` on full-screen `SplashForm` show.
  - **Runtime**: Added `ResizeObserver` on `#ag-splash-overlay` with immediate frame re-render for 1-frame HiDPI/viewport responsiveness during dynamic resizes and full-screen transitions.

## [3.0.3] - 2026-12-04

### Fixed
- **Real-Time Slider Readout in Manager Panel**:
  - Bound immediate `input` event handlers for all `x-widget: "slider"` controls across both **Settings** and the **Animation Parameters Drawer** so displayed values update smoothly while dragging instead of remaining static until reload.
  - Formatted slider readouts cleanly with tabular numerals and optional units (`x-unit`) while preventing floating-point artifacts.
- **Windows Installer Stale Binary Detection**:
  - Updated `windows/install.ps1` to automatically rebuild `AntigravitySplash.exe` / `AntigravitySplashMcp.exe` when existing local binaries have a mismatched `ProductVersion` or older timestamp than C# sources, and to rebuild `ui/dist/manager.html` when `ui/manager/*` files are newer.
  - Updated fallback `appVersion` in `assets/runtime/runtime.js` to `3.0.3`.

### Changed
- **Center-Baseline Logarithmic Playback Speed Slider**:
  - Added schema-driven `"x-scale": "log-center"` (`"x-center": 1.0`) support for `playback.playbackRate` (`0.25x` – `4.0x`).
  - Placed the `1.00x` normal playback rate at the exact center (`50%`) of the slider track, giving equal fine-grained resolution to both slow-down (`0.25x` – `1.00x`) and speed-up (`1.00x` – `4.00x`) ranges, with `0.25x` / `1.0x` / `4.0x` ticks and one-click reset on the `1.0x` center tick.

## [3.0.2] - 2026-12-04

### Added
- **macOS Single-Icon Cold-Start Architecture (`AntigravitySplashAgent`)**:
  - Added lightweight per-user `LaunchAgent` binary `AntigravitySplashAgent` (`macos/src/Agent/AgentMain.swift`, no WebKit linkage, `.prohibited` activation policy) that observes `NSWorkspace.willLaunchApplicationNotification` / `didLaunchApplicationNotification` / `didTerminateApplicationNotification` for the unmodified `/Applications/Antigravity.app`.
  - Users now pin only the official `/Applications/Antigravity.app` in the Dock, eliminating the duplicate Dock icon during runtime while triggering the splash screen from Dock, Spotlight, Finder, or CLI cold starts without breaking Google's Developer ID code signature.
  - Added `--from-agent` and `--target-pid` launcher flags, kernel-level `flock` single-instance guard (`.splash.lock`), and post-fade `focusAntigravity` activation in `macos/src/Launcher/main.swift`.
  - Updated `macos/install-macos.sh` to register/reload `~/Library/LaunchAgents/local.antigravity.splash-agent.plist` and automatically migrate legacy `AntigravitySplash.app` Dock pins in-place to `/Applications/Antigravity.app` (with `--skip-dock-fix` opt-out); updated `macos/uninstall-macos.sh` to cleanly unload and remove the `LaunchAgent`.
  - Updated `macos/src/Mcp/McpServer.swift` to expose `macAgentInstalled` status, reload the `LaunchAgent` via `splash_repair_shortcuts`, and include `agent.log` in diagnostic exports.

## [3.0.1] - 2026-12-03

### Fixed
- **macOS Build & Swift 6 Compatibility**:
  - Fixed bash heredoc syntax error in `tools/build-ui.sh` when building `ui/dist/manager.html`.
  - Fixed argument label mismatch (`bundleId:`) in `macos/src/Launcher/main.swift` when calling `MacAppLocator.findAntigravityMainWindow`.
  - Wrapped top-level statements in `macos/src/Mcp/McpServer.swift` inside `@main struct McpServerMain` so `AntigravitySplashMcp` compiles cleanly with `swiftc`.
  - Marked macOS and tool shell scripts (`macos/*.sh`, `tools/*.sh`) as executable.

## [3.0.0] - 2026-12-03

### Added
- **Built-in MCP App Management Panel (`AntigravitySplashMcp` + `manager.html`)**:
  - Native C# (`.NET Framework`, zero Node/Python dependency) and Swift stdio MCP servers exposing 13 tools (`open_splash_manager`, `splash_get_overview`, `splash_get_stats`, `splash_get_config`, `splash_update_config`, `splash_reset_config`, `splash_list_animations`, `splash_set_animation`, `splash_set_animation_overrides`, `splash_preview`, `splash_repair_shortcuts`, `splash_open_folder`, `splash_export_diagnostics`) and the self-contained `ui://antigravity-splash/manager.html` MCP App resource.
  - Both side-pane (`aux_pane`) and left-sidebar full-page (`global`) entrypoints titled **开机动画** with light/dark theme adaptation, bilingual UI, responsive 320px–full-page layout, schema-driven Settings form, SVG latency trend chart, deterministic optimization recommendations, and capability-gated "Ask Agent" integration.
- **Multi-Animation Pack Architecture (`apiVersion = 1`)**:
  - Split shared runtime (`assets/runtime/host.html`, `runtime.js`, `lib.js`, `runtime.css`) from animation packs (`assets/animations/<id>/`).
  - Ported `gemini-hello` with full v2 visual fidelity and added `pulse-dots` as the second built-in animation plus `_template` and `tools/new-animation.{ps1,sh}` scaffold scripts.
  - Added `fixed` (default), `random`, `sequence`, and `daily` animation selection modes, per-animation `playCountByAnimation` tracking, automatic production fallback to `gemini-hello` (`compact`), and `--dev` harness (`dev.html`) with timeline scrubbing, 4 size presets, performance HUD, and automated 5-point lint checks.
- **Virtual Host / Custom Scheme Loading & Strict CSP**:
  - Windows uses `ICoreWebView2_3.SetVirtualHostNameToFolderMapping` (`assets.agsplash.example` / `user.agsplash.example`) with `AddScriptToExecuteOnDocumentCreated` and automatic `loader=inline-fallback` for older WebView2 runtimes.
  - macOS uses `WKURLSchemeHandler` (`agsplash://assets` / `agsplash://user`) with canonicalized path-traversal protection.
- **Config v3 & Schema Validation (`config.schema.json`)**:
  - Added unified JSON Schema subset validator in C# and Swift, automatic v1/v2 → v3 migration (`.v2.bak`, custom `gemini-hello` timings preserved in `animation.overrides`), cross-process config write locking (`Local\AntigravitySplashConfigWrite` / `flock`), and `runs.jsonl` v3 with `animationId`, `fallback`, `avgFrameMs`, `maxFrameMs`, and configurable `stats.maxRuns` (20–1000).
- **Installer & Packaging v3**:
  - `windows/install.ps1` adds `-Status -Json`, safe rename-replace (`*.old`) for running executables, `tools/` deployment, and automatic `mcp_config.json` rendering.

## [2.0.0] - 2026-12-03

- Readiness-gated exit, `matchApp` window mode, light/dark theme adaptation, play modes (`auto`/`full`/`compact`/`minimal`), JSON protocol v2, downsampled glow pipeline, AUMID taskbar integration, and v2 config/telemetry.

## [1.0.0] - 2026-12-02

- Initial lossless native cold-start splash launcher for Windows (C# + WebView2 COM) and macOS (Swift + AppKit + WKWebView).
