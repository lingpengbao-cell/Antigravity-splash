@echo off
chcp 65001 >nul
setlocal
title Antigravity 开机动画 · Windows 一键安装

echo ==================================================
echo       Antigravity 开机动画 · Windows 一键安装
echo ==================================================
echo.

set "ROOT_DIR=%~dp0"
set "INSTALL_PS1=%ROOT_DIR%windows\install.ps1"

if not exist "%INSTALL_PS1%" (
  echo [错误] 未找到安装脚本：%INSTALL_PS1%
  echo 请确认已完整解压压缩包后再双击运行。
  echo.
  pause
  exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%INSTALL_PS1%"
set "ERR=%ERRORLEVEL%"

echo.
if "%ERR%"=="0" (
  echo ==================================================
  echo   安装成功！
  echo   1. 重启 Antigravity 后，即可在侧边栏看到最新版「开机动画」面板。
  echo   2. 以后直接点击桌面/开始菜单中的 Antigravity 即可播放动画。
  echo ==================================================
  echo.
  powershell -NoProfile -ExecutionPolicy Bypass -Command ^
    "$dataDir = Join-Path $env:LOCALAPPDATA 'AntigravitySplash';" ^
    "$splashExe = Join-Path $dataDir 'app\AntigravitySplash.exe';" ^
    "$infoPath = Join-Path $dataDir 'install-info.json';" ^
    "if (Test-Path -LiteralPath $infoPath) { try { $rt = (Get-Content -LiteralPath $infoPath -Raw -Encoding UTF8 | ConvertFrom-Json).runtimeDir; if ($rt) { $cand = Join-Path $rt 'AntigravitySplash.exe'; if (Test-Path -LiteralPath $cand) { $splashExe = $cand } } } catch {} }" ^
    "$procs = @(Get-Process -Name 'Antigravity' -ErrorAction SilentlyContinue);" ^
    "if ($procs.Count -gt 0) {" ^
    "  $ans = Read-Host '检测到 Antigravity 正在运行，需重启才能加载最新版本。是否立即重启？[y/N，默认 N]';" ^
    "  if ($ans -match '^(y|yes)$') {" ^
    "    Write-Host '正在请求 Antigravity 优雅退出...';" ^
    "    foreach ($p in $procs) { if ($p.MainWindowHandle -ne 0) { $null = $p.CloseMainWindow() } }" ^
    "    $exited = $false;" ^
    "    for ($i = 0; $i -lt 20; $i++) {" ^
    "      Start-Sleep -Milliseconds 500;" ^
    "      if (@(Get-Process -Name 'Antigravity' -ErrorAction SilentlyContinue).Count -eq 0) { $exited = $true; break }" ^
    "    }" ^
    "    if ($exited) {" ^
    "      Start-Sleep -Milliseconds 400;" ^
    "      if (Test-Path $splashExe) { Write-Host '正在重新启动 Antigravity...'; Start-Process -FilePath $splashExe }" ^
    "    } else {" ^
    "      Write-Host 'Antigravity 尚未退出（可能存在未保存的内容），已取消自动重启，请稍后手动重启。' -ForegroundColor Yellow;" ^
    "    }" ^
    "  } else {" ^
    "    Write-Host '已跳过重启。下次重启 Antigravity（或在 MCP Servers 设置中重启服务）后即可生效。' -ForegroundColor DarkGray;" ^
    "  }" ^
    "} elseif (Test-Path $splashExe) {" ^
    "  $ans = Read-Host '是否立即启动 Antigravity 体验开机动画？[Y/n，默认 Y]';" ^
    "  if ($ans -notmatch '^(n|no)$') { Write-Host '正在启动 Antigravity...'; Start-Process -FilePath $splashExe }" ^
    "}"
) else (
  echo [提示] 安装未完成（退出码 %ERR%），请查看上方错误信息。
)

echo.
pause
endlocal
