@echo off
chcp 65001 >nul
setlocal DisableDelayedExpansion
title Antigravity 开机动画 · Windows 一键卸载

echo ==================================================
echo       Antigravity 开机动画 · Windows 一键卸载
echo ==================================================
echo.
echo 此操作将自动还原桌面、开始菜单与任务栏快捷方式回原版 Antigravity，
echo 并移除启动器与配套插件。
echo.

set "KEEP_ANS=Y"
set /p "KEEP_ANS=是否保留你的个人配置与自定义动画？[Y/N，默认 Y 保留]: "

set "SCRIPT_DIR=%~dp0"
set "UNINST_PS1=%SCRIPT_DIR%windows\uninstall.ps1"
if not exist "%UNINST_PS1%" set "UNINST_PS1=%SCRIPT_DIR%uninstall.ps1"
if not exist "%UNINST_PS1%" (
  for /f "usebackq delims=" %%R in (`powershell -NoProfile -Command "$f=Join-Path $env:LOCALAPPDATA 'AntigravitySplash/install-info.json'; if (Test-Path -LiteralPath $f) { (Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json).runtimeDir }"`) do set "UNINST_PS1=%%R\tools\uninstall.ps1"
)
if not exist "%UNINST_PS1%" set "UNINST_PS1=%LOCALAPPDATA%\AntigravitySplash\app\tools\uninstall.ps1"

if not exist "%UNINST_PS1%" (
  echo [错误] 未找到卸载脚本 uninstall.ps1。
  echo.
  pause
  exit /b 1
)

if /I "%KEEP_ANS%"=="N" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%UNINST_PS1%" -RemoveAll
) else (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%UNINST_PS1%" -RemoveAll -KeepUserConfig
)

if errorlevel 1 (
  echo [错误] 卸载未完成，请查看上方错误信息。
  pause
  exit /b 1
)
echo.
echo ==================================================
echo   卸载完成！请重启 Antigravity 使侧边栏插件图标消失。
echo ==================================================
echo.
pause
endlocal
