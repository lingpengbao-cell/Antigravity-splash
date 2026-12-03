---
name: antigravity-splash
description: Preview, configure, diagnose, repair, rebuild, and install/uninstall the Antigravity 2.0 native cold-start splash screen launcher (v2) on Windows (AntigravitySplash.exe) and macOS (AntigravitySplash.app). Use when the user wants to preview the Antigravity startup splash animation, test readiness-gated waiting or dark/light themes, tweak play modes or timings, inspect recent startup latency stats, repair overwritten shortcuts, or uninstall the launcher.
---

# Antigravity Splash Launcher Manager (v2 — Windows & macOS)

This skill manages the lossless native cold-start splash launcher (**v2**) for **Antigravity 2.0** across **Windows** and **macOS**. Always detect the host OS first and use the fixed runtime/data paths below. Never hardcode machine-specific source paths; resolve the source repository dynamically from `<Data>/install-info.json`.

---

## Standard Runtime & Data Paths

### Windows
- **Deployed runtime**: `%LOCALAPPDATA%\AntigravitySplash\app\AntigravitySplash.exe`
- **User data directory (`<Data>`)**: `%LOCALAPPDATA%\AntigravitySplash\`
- **User config**: `%LOCALAPPDATA%\AntigravitySplash\splash-config.json`
- **State**: `%LOCALAPPDATA%\AntigravitySplash\state.json`
- **Install metadata**: `%LOCALAPPDATA%\AntigravitySplash\install-info.json` (`sourceDir`, `runtimeDir`, `version`, `installedAt`)
- **Logs & stats**:
  - `%LOCALAPPDATA%\AntigravitySplash\logs\last-run.log`
  - `%LOCALAPPDATA%\AntigravitySplash\logs\runs.jsonl` (last 50 launches)

### macOS
- **Deployed runtime**: `/Applications/AntigravitySplash.app` (fallback: `~/Applications/AntigravitySplash.app`)
- **Executable**: `<App>/Contents/MacOS/AntigravitySplash`
- **User data directory (`<Data>`)**: `~/Library/Application Support/AntigravitySplash/`
- **User config**: `~/Library/Application Support/AntigravitySplash/splash-config.json` (stored outside `.app` so editing never breaks code signing)
- **State**: `~/Library/Application Support/AntigravitySplash/state.json`
- **Install metadata**: `~/Library/Application Support/AntigravitySplash/install-info.json`
- **Logs & stats**:
  - `~/Library/Application Support/AntigravitySplash/logs/last-run.log`
  - `~/Library/Application Support/AntigravitySplash/logs/runs.jsonl`

### Resolving Source Directory (for Rebuild / Install / Repair / Uninstall)
Read `<Data>/install-info.json` and use its `sourceDir` field:
- **Windows**:
  ```powershell
  $infoPath = Join-Path $env:LOCALAPPDATA 'AntigravitySplash\install-info.json'
  $sourceDir = if (Test-Path $infoPath) { (Get-Content -Raw $infoPath | ConvertFrom-Json).sourceDir } else { $null }
  ```
- **macOS**:
  ```bash
  INFO="$HOME/Library/Application Support/AntigravitySplash/install-info.json"
  ```
If `install-info.json` is missing or `sourceDir` no longer exists on disk, ask the user where their `antigravity-splash` folder is located before running source-based scripts.

---

## Operations

### 1. Preview Splash Animation
Supports all v2 CLI preview/debug flags on both platforms:
- `--preview`: Do not launch Antigravity, ignore cold-start check, do not increment `playCount`
- `--mode full|compact|minimal`: Force playback mode
- `--theme light|dark`: Force exit bloom theme
- `--window matchApp|fullscreen`: Force window placement mode
- `--simulate-ready-ms <n>`: Simulate Antigravity becoming ready after `n` ms (verify breathing `Waiting` state); omit to treat as immediately ready
- `--rate <x>`: Playback speed multiplier (e.g. `0.5` for slow motion, `2.0` for 2x)
- `--debug`: Show top-left phase / FPS / frame-time overlay
- `--force-splash`: Non-preview mode flag to ignore cold-start check

**Windows**:
```powershell
$exe = Join-Path $env:LOCALAPPDATA 'AntigravitySplash\app\AntigravitySplash.exe'
& $exe --preview
& $exe --preview --mode full --theme dark --window matchApp --debug
& $exe --preview --mode compact --simulate-ready-ms 7000 --debug
& $exe --preview --mode minimal --rate 0.5
```

**macOS**:
```bash
APP="/Applications/AntigravitySplash.app"
[ -d "$APP" ] || APP="$HOME/Applications/AntigravitySplash.app"
"$APP/Contents/MacOS/AntigravitySplash" --preview
"$APP/Contents/MacOS/AntigravitySplash" --preview --mode compact --theme dark --simulate-ready-ms 5000 --debug
```

**Browser-only preview** (no native host required; uses CSS fade fallback + replay button):
Open `<runtime>/assets/splash.html` in any browser with query parameters:
`?mode=compact&theme=dark&readyMs=3000&rate=0.5&debug=1`

### 2. Check Status & Repair Shortcuts (Windows)
Use `sourceDir` from `install-info.json`:
```powershell
# Check shortcut targets, AUMID parity, and deployed version
& "$sourceDir\windows\install.ps1" -Status

# Repair shortcuts if an Antigravity update overwrote them back to the original exe
& "$sourceDir\windows\install.ps1" -Repair

# Full install / re-deploy (add -IncludeMachine as Administrator if machine-wide Start Menu shortcut exists)
& "$sourceDir\windows\install.ps1"
```

### 3. Rebuild From Source
- **Windows**: `& "$sourceDir\windows\build.ps1"` followed by `& "$sourceDir\windows\install.ps1"` to deploy into `%LOCALAPPDATA%\AntigravitySplash\app\`.
- **macOS**: `"$sourceDir/macos/install-macos.sh"` (automatically migrates any legacy v1 bundle config before rebuilding and re-signing).

### 4. View Recent Launch Statistics (`runs.jsonl`)
Read `<Data>/logs/runs.jsonl` and summarize recent launches (count, median/avg/max `appReadyMs`, average `durationMs`, breakdown by `mode`, `theme`, and `exitReason`) to help the user tune `readiness.maxWaitForAppMs` and `playback.playMode`.

**Windows quick summary**:
```powershell
$runsPath = Join-Path $env:LOCALAPPDATA 'AntigravitySplash\logs\runs.jsonl'
if (Test-Path $runsPath) {
  $rows = Get-Content $runsPath | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json }
  $rows | Select-Object -Last 15 | Format-Table ts, mode, theme, windowMode, appReadyMs, durationMs, exitReason -AutoSize
  $ready = @($rows | Where-Object { $_.appReadyMs -gt 0 } | Select-Object -ExpandProperty appReadyMs | Sort-Object)
  if ($ready.Count -gt 0) {
    $avg = ($ready | Measure-Object -Average).Average
    $p50 = $ready[[int]($ready.Count * 0.5)]
    $p95 = $ready[[Math]::Min($ready.Count - 1, [int]($ready.Count * 0.95))]
    Write-Host ("appReadyMs stats (n={0}): avg={1:N0}ms p50={2}ms p95={3}ms max={4}ms" -f $ready.Count, $avg, $p50, $p95, $ready[-1])
  }
}
```

**macOS quick summary**:
```bash
RUNS="$HOME/Library/Application Support/AntigravitySplash/logs/runs.jsonl"
[ -f "$RUNS" ] && tail -n 15 "$RUNS"
```

### 5. Edit Configuration (`<Data>/splash-config.json`)
Edits take effect on the next launch with no rebuild required (v1 configs without `configVersion: 2` are auto-migrated with a `.v1.bak` backup):

- `enabled` (`bool`, default `true`): Master toggle; `false` launches Antigravity directly without splash.
- `coldStartOnly` (`bool`, default `true`): Skip splash if Antigravity is already running.
- `app.windowsExePath` / `app.macAppPath` / `app.macBundleId`: Optional overrides for locating Antigravity.
- `window.mode`: `"matchApp"` (default — matches Antigravity's predicted/cached window bounds) or `"fullscreen"`.
- `window.defaultSizeRatio` (`0.3`–`1.0`, default `0.8`): Fallback centered size ratio when no cached/saved bounds exist.
- `window.cornerRadius`: `"auto"` (Win11 rounded corners / macOS 10px radius when not maximized/fullscreen), `"0"`, or pixel radius.
- `window.alignCorrection` (`bool`, default `true`): Smooth <=200ms ease-out move/resize if detected main window differs by >8px.
- `playback.playMode`: `"auto"` (default — `full` for first `fullPlaysBeforeCompact` launches, then `compact`), `"full"` (~4.6s), `"compact"` (~2.8s), or `"minimal"` (~0.55s).
- `playback.fullPlaysBeforeCompact` (`int`, default `3`): Number of `full` plays before `auto` switches to `compact`.
- `playback.playbackRate` (`number`, default `1.0`): Speed multiplier (`0.05`–`10.0`).
- `playback.respectReducedMotion` (`bool`, default `true`): Force `minimal` when OS reduced-motion setting is enabled.
- `readiness.waitForApp` (`bool`, default `true`): Wait in breathing star state until Antigravity main window is ready.
- `readiness.readySettleMs` (`int`, default `250`): Settle period after main window first appears.
- `readiness.maxWaitForAppMs` (`int`, default `8000`): Soft timeout before forcing graceful exit (`reason=app-timeout`).
- `readiness.watchdogMs` (`int`, default `15000`): Hard upper bound; sends `skip` and falls back to native 200ms fade.
- `theme.exitTheme`: `"auto"` (default — detects Antigravity UI / OS theme), `"light"`, or `"dark"`.
- `theme.lightBloomColor` (`"#FFFFFF"`) / `theme.darkBloomColor` (`"#1F1F1F"`): Radial exit bloom colors.
- `timings.*`: `helloDrawMs` (1200), `helloHoldMs` (400), `helloFadeMs` (360), `trailsOverlapMs` (200), `trailsInMs` (560), `starTraceMs` (520), `retractOverlapMs` (100), `starColorRetractMs` (640), `starHoldMinMs` (300), `breathPeriodMs` (1600), `exitMs` (800), `skipFadeMs` (220), `minimalInMs` (250), `minimalOutMs` (300).
- `debug.showPhaseOverlay` (`bool`, default `false`): Always show phase/FPS/frame-time HUD.

### 6. Uninstall
- **Windows**:
  ```powershell
  & "$sourceDir\windows\uninstall.ps1"
  # Also remove user data/config/logs/runtime:
  & "$sourceDir\windows\uninstall.ps1" -RemoveAppData
  # Also remove installed plugin:
  & "$sourceDir\windows\uninstall.ps1" -RemoveAppData -RemovePlugin
  ```
- **macOS**:
  ```bash
  "$sourceDir/macos/uninstall-macos.sh"
  # Optional flags: --remove-app-data --remove-plugin
  ```
