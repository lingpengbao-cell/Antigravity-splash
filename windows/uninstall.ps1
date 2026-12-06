#Requires -Version 5.1
<#
.SYNOPSIS
  无损还原桌面、开始菜单与任务栏的 Antigravity 原版快捷方式，并卸载启动器与插件。
.PARAMETER RemoveAll
  一键彻底卸载：还原所有快捷方式并移除运行时、缓存与 Antigravity 插件（可配合 -KeepUserConfig 保留个人配置与自定义动画）。
.PARAMETER KeepUserConfig
  配合 -RemoveAll 或 -RemoveAppData 使用：保留 splash-config.json 与 animations\ 目录。
.PARAMETER RemoveAppData
  一并删除 %LOCALAPPDATA%\AntigravitySplash\（包含运行时、配置、状态、日志与备份）。
.PARAMETER RemovePlugin
  一并删除 %USERPROFILE%\.gemini\config\plugins\antigravity-splash\ 插件目录。
#>
[CmdletBinding()]
param(
  [switch]$RemoveAll,
  [switch]$KeepUserConfig,
  [switch]$RemoveAppData,
  [switch]$RemovePlugin
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$maintenanceMutex = [Threading.Mutex]::new($false, 'Local\AntigravitySplashMaintenance')
$maintenanceLocked = $false
$configMutex = [Threading.Mutex]::new($false, 'Local\AntigravitySplashConfigWrite')
$locked = $false
try {
  try { $maintenanceLocked = $maintenanceMutex.WaitOne(3000) }
  catch [Threading.AbandonedMutexException] { $maintenanceLocked = $true }
  if (-not $maintenanceLocked) { throw '另一项开机动画安装、修复或卸载正在进行。' }
  try { $locked = $configMutex.WaitOne(3000) }
  catch [System.Threading.AbandonedMutexException] { $locked = $true }
  if (-not $locked) { throw '正在写入开机动画配置，无法开始卸载。' }

if ($RemoveAll) {
  $RemoveAppData = $true
  $RemovePlugin = $true
}

$dataDir = Join-Path $env:LOCALAPPDATA 'AntigravitySplash'
$backupDir = Join-Path $dataDir 'shortcut-backups'
$manifestPath = Join-Path $backupDir 'manifest.json'
$wsh = New-Object -ComObject WScript.Shell

function Resolve-OriginalAntigravityExe($manifestObj) {
  if ($null -ne $manifestObj) {
    foreach ($prop in $manifestObj.PSObject.Properties) {
      $entry = $prop.Value
      if (($entry.PSObject.Properties.Name -contains 'OriginalExe') -and
          -not [string]::IsNullOrWhiteSpace($entry.OriginalExe) -and
          (Test-Path $entry.OriginalExe) -and
          ($entry.OriginalExe -notmatch 'AntigravitySplash\.exe$')) {
        return $entry.OriginalExe
      }
    }
  }
  $candidates = @(
    (Join-Path $env:LOCALAPPDATA 'Programs\antigravity\Antigravity.exe'),
    (Join-Path $env:LOCALAPPDATA 'Programs\Antigravity\Antigravity.exe'),
    (Join-Path $env:ProgramFiles 'Antigravity\Antigravity.exe')
  )
  foreach ($c in $candidates) {
    if ($c -and (Test-Path $c)) { return $c }
  }
  return (Join-Path $env:LOCALAPPDATA 'Programs\antigravity\Antigravity.exe')
}

$manifest = $null
if (Test-Path $manifestPath) {
  try { $manifest = Get-Content -Raw -Encoding UTF8 $manifestPath | ConvertFrom-Json } catch { $manifest = $null }
}
$agExe = Resolve-OriginalAntigravityExe $manifest

if ($null -ne $manifest) {
  foreach ($prop in $manifest.PSObject.Properties) {
    $name = $prop.Name
    $entry = $prop.Value
    $lnkPath = $entry.Path

    try {
      if ($entry.BackupFile -and (Test-Path $entry.BackupFile)) {
        $parent = Split-Path -Parent $lnkPath
        if ($parent -and -not (Test-Path $parent)) {
          New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        Copy-Item -Path $entry.BackupFile -Destination $lnkPath -Force
        Write-Host ("已从原始备份逐字节还原 {0}：{1}" -f $name, $lnkPath) -ForegroundColor Green
      } elseif (-not $entry.Existed) {
        if (Test-Path $lnkPath) {
          Remove-Item -Path $lnkPath -Force
          Write-Host ("已移除安装时新建的 {0} 快捷方式：{1}" -f $name, $lnkPath) -ForegroundColor Green
        }
      } else {
        $targetExe = if (($entry.PSObject.Properties.Name -contains 'OriginalExe') -and $entry.OriginalExe -and (Test-Path $entry.OriginalExe)) {
          $entry.OriginalExe
        } else {
          $agExe
        }
        if (Test-Path $targetExe) {
          $sc = $wsh.CreateShortcut($lnkPath)
          $sc.TargetPath = $targetExe
          if ($entry.PSObject.Properties.Name -contains 'OriginalArguments') {
            $sc.Arguments = [string]$entry.OriginalArguments
          }
          $sc.WorkingDirectory = (Split-Path -Parent $targetExe)
          $sc.IconLocation = "$targetExe,0"
          $sc.Save()
          Write-Host ("已重置 {0} 指向原版 Antigravity：{1}" -f $name, $lnkPath) -ForegroundColor Green
        }
      }
    } catch {
      Write-Warning ("还原 {0} ({1}) 失败：{2}。若属于全机开始菜单，请以管理员身份运行卸载脚本。" -f $name, $lnkPath, $_.Exception.Message)
    }
  }
} else {
  $desktopLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Antigravity.lnk'
  $startMenuLnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Antigravity.lnk'
  foreach ($lnkPath in @($desktopLnk, $startMenuLnk)) {
    if ((Test-Path $lnkPath) -and (Test-Path $agExe)) {
      $sc = $wsh.CreateShortcut($lnkPath)
      $sc.TargetPath = $agExe
      $sc.WorkingDirectory = (Split-Path -Parent $agExe)
      $sc.IconLocation = "$agExe,0"
      $sc.Save()
      Write-Host ("已还原快捷方式指向原版 Antigravity：{0}" -f $lnkPath) -ForegroundColor Green
    }
  }
}

# 扫描并还原任务栏固定快捷方式（User Pinned\TaskBar & ImplicitAppShortcuts），防止卸载后任务栏图标失效
if (Test-Path $agExe) {
  $pinnedRoots = @(
    (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'),
    (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\ImplicitAppShortcuts')
  )
  foreach ($pinRoot in $pinnedRoots) {
    if (-not (Test-Path $pinRoot)) { continue }
    $lnkFiles = @(Get-ChildItem -Path $pinRoot -Recurse -Filter '*.lnk' -ErrorAction SilentlyContinue)
    foreach ($lf in $lnkFiles) {
      try {
        $sc = $wsh.CreateShortcut($lf.FullName)
        if ($sc.TargetPath -and ($sc.TargetPath -match 'AntigravitySplash\.exe$')) {
          $sc.TargetPath = $agExe
          $sc.WorkingDirectory = (Split-Path -Parent $agExe)
          $sc.IconLocation = "$agExe,0"
          $sc.Save()
          Write-Host ("已自动还原任务栏固定图标指向原版 Antigravity：{0}" -f $lf.FullName) -ForegroundColor Green
        }
      } catch {
        Write-Warning ("检查/还原任务栏图标失败 ({0})：{1}" -f $lf.FullName, $_.Exception.Message)
      }
    }
  }
}

if ($RemoveAppData) {
  if (Test-Path $dataDir) {
    if ($KeepUserConfig) {
      foreach ($sub in @('app', 'releases', 'logs', 'diagnostics', 'shortcut-backups', 'state.json', 'install-info.json')) {
        $p = Join-Path $dataDir $sub
        if (Test-Path $p) { Remove-Item -Path $p -Recurse -Force -ErrorAction SilentlyContinue }
      }
      Write-Host ("已移除启动器与缓存，并保留个人配置与自定义动画：{0}" -f $dataDir) -ForegroundColor Green
    } else {
      Remove-Item -Path $dataDir -Recurse -Force -ErrorAction SilentlyContinue
      Write-Host ("已删除用户数据与运行时目录：{0}" -f $dataDir) -ForegroundColor Green
    }
  }
} else {
  Write-Host ("提示：配置、日志与备份保留在 {0}（加 -RemoveAll 可一并清理）。" -f $dataDir) -ForegroundColor DarkGray
}

if ($RemovePlugin) {
  $pluginDir = Join-Path $env:USERPROFILE '.gemini\config\plugins\antigravity-splash'
  if (Test-Path $pluginDir) {
    Remove-Item -Path $pluginDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host ("已移除 Antigravity 插件：{0}" -f $pluginDir) -ForegroundColor Green
  }
}

Write-Host "卸载与还原完成。桌面、开始菜单与任务栏快捷方式均已指向原版 Antigravity。" -ForegroundColor Cyan

} finally {
  if ($locked) { $configMutex.ReleaseMutex() }
  $configMutex.Dispose()
  if ($maintenanceLocked) { $maintenanceMutex.ReleaseMutex() }
  $maintenanceMutex.Dispose()
}
