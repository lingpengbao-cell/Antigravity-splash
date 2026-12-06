---
name: antigravity-splash
description: >-
  Manage, preview, configure, diagnose, and develop animations for the
  Antigravity Splash v3 native cold-start splash launcher and MCP App manager.
  Use when the user wants to open the splash management panel, switch or
  preview splash animations, inspect cold-start latency stats, tweak playback
  settings, repair overwritten shortcuts, export diagnostics, or create a new
  custom animation pack.
---

# Antigravity Splash v3 Skill

## 1. 优先使用插件后台工具（MCP Tools）

插件后台 `antigravity-splash_splash` 已提供完整的数据与配置操作。**请优先调用工具，不要手动编辑 `splash-config.json`！**

| 场景 | 调用工具 |
|---|---|
| 用户要打开图形管理界面 | `open_splash_manager`（可传 `tab`: `overview` / `stats` / `animations` / `settings` / `maintenance`） |
| 查看总开关、当前动画、版本、快捷方式状态 | `splash_get_overview` |
| 查看最近冷启动耗时与优化建议 | `splash_get_stats`（可传 `limit`, `animationId`） |
| 读取配置 / 校验并修改配置 / 恢复默认 | `splash_get_config` / `splash_update_config` / `splash_reset_config` |
| 列出内置与用户动画 / 切换动画或轮换模式 | `splash_list_animations` / `splash_set_animation` |
| 修改某个动画的参数或时长 | `splash_set_animation_overrides` |
| 预览开机动画 | `splash_preview`（支持 `animation`, `mode`, `theme`, `window`, `simulateReadyMs`, `rate`, `debug`） |
| 修复被更新覆盖的快捷方式 | `splash_repair_shortcuts` |
| 打开数据 / 日志 / 用户动画 / 运行时目录 | `splash_open_folder` |
| 导出排障诊断 zip（不含 WebView2 缓存） | `splash_export_diagnostics` |

## 2. 开发新动画

完整接口、阶段约定、描述文件 `manifest.json`、参数结构与性能预算见：`docs/ANIMATION-GUIDE.md`。

快速脚手架与开发窗口：
- **Windows**：
  ```powershell
  # 生成新动画包到 %LOCALAPPDATA%\AntigravitySplash\animations\<id>
  & "<源码目录>\tools\new-animation.ps1" -Id my-anim
  # 在开发窗口中实时调试、拖动时间轴、运行自动检查
  $runtime = (Get-Content "$env:LOCALAPPDATA\AntigravitySplash\install-info.json" -Raw | ConvertFrom-Json).runtimeDir
  & "$runtime\AntigravitySplash.exe" --dev --animation my-anim
  ```
- **macOS**：
  ```bash
  ./tools/new-animation.sh my-anim
  /Applications/AntigravitySplash.app/Contents/MacOS/AntigravitySplash --dev --animation my-anim
  ```

## 3. 命令行备用方案（当插件后台不可用时）

先在 PowerShell 读取 Windows 当前运行时路径。

```powershell
$runtime = (Get-Content "$env:LOCALAPPDATA\AntigravitySplash\install-info.json" -Raw | ConvertFrom-Json).runtimeDir
```

- **Windows 预览**：
  `& "$runtime\AntigravitySplash.exe" --preview --animation pulse-dots --mode full --theme dark --simulate-ready-ms 2000 --debug`
- **Windows 状态检查与修复**：
  `& "$runtime\tools\install.ps1" -Status`
  `& "$runtime\tools\install.ps1" -Repair`
- **Windows 卸载（仅由用户确认后执行）**：
  `& "$runtime\tools\uninstall.ps1"`
- **macOS 预览**：
  `/Applications/AntigravitySplash.app/Contents/MacOS/AntigravitySplash --preview`
