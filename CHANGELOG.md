# Changelog

All notable changes to `antigravity-splash` are documented in this file.

## [2.0.0] - 2026-12-03

### Added
- **Readiness-gated exit**: Polls Antigravity main window every 100ms with a 250ms settle check; enters smooth breathing `Waiting` state until ready, with graceful `maxWaitForAppMs` (8000ms) and `watchdogMs` (15000ms) fallbacks.
- **Follow-window mode (`matchApp`, default)**: Matches Antigravity's predicted window placement via 3-tier resolution (`state.json` cache → Antigravity `window_state.json` / `storage.json` with per-monitor DPI scaling → 80% centered fallback), >=50% monitor overlap check, Win11/macOS rounded corners, and <=200ms ease-out alignment correction.
- **Light / Dark theme adaptation**: Auto-detects Antigravity 2.0 `app_storage.json` (`hubSurfaceBackgroundColor`), VS Code `settings.json`, and OS theme; dark theme exits via `#1F1F1F` bloom with reduced white veil and richer colored star glow.
- **Play modes & accessibility**: Added `full` (~4.6s), `compact` (~2.8s), `minimal` (~0.55s), and `auto` (default: 3 full plays then compact), plus OS reduced-motion detection (`SPI_GETCLIENTAREAANIMATION` / `accessibilityDisplayShouldReduceMotion` / `prefers-reduced-motion`).
- **JSON protocol v2 & native fade**: Replaced per-frame `opacity:x` IPC with structured JSON messages, pre-ready outgoing message queue, and native 60Hz / `NSAnimationContext` window fade.
- **Downsampled glow render pipeline**: Single white-stroke pass into `coreBuf` with `lighten` merge + 0.5x `glowBuf` blur passes (<=3 `ctx.filter` calls/frame), `dt` cap raised to 100ms, SVG gradient stop updates halted after Hello fades out, and `--debug` HUD overlay.
- **Windows installer v2 (`windows/install.ps1` & `windows/uninstall.ps1`)**: Deploys runtime to `%LOCALAPPDATA%\AntigravitySplash\app\`, reads/writes `System.AppUserModel.ID` for taskbar icon merging, preserves original shortcut arguments, detects machine-wide Start Menu shortcuts, adds `-Status` and `-Repair`, and restores original `.lnk` files byte-for-byte.
- **Unified v2 config & telemetry**: Centralized user config (`splash-config.json`), state (`state.json`), `last-run.log`, and 50-run `runs.jsonl` in user data directories; automatic v1→v2 migration with `.v1.bak` backup.
- **Engineering & packaging**: Split Windows C# sources (`windows/src/*.cs`) and macOS Swift sources (`macos/src/*.swift`), single `VERSION` source of truth, `tools/package.ps1` and `tools/package.sh`, and path-independent v2 plugin Skill.

### Fixed
- **Windows (W1–W7)**: Strict main-window focus filtering, pre-ready skip handling, `CommandLineToArgvW`-compliant argument quoting with trailing backslashes, graceful watchdog fade, multi-monitor fullscreen targeting, `JavaScriptSerializer` config parsing with `</` escaping, and full-path running detection via `QueryFullProcessImageName`.
- **macOS (M1–M6)**: Moved mutable config to Application Support (preserving `.app` code signing), unified v2 config schema, bundle-ID cold-start detection, mode-specific window levels (`.floating` / `.screenSaver`), native `NSAnimationContext` fade, and PID-based focus activation.

## [1.0.0] - 2026-12-02

- Initial lossless native cold-start splash launcher for Windows (C# + WebView2 COM) and macOS (Swift + AppKit + WKWebView) with shared `assets/splash.html` and Antigravity plugin.
