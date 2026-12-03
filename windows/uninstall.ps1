#Requires -Version 5.1
<#
.SYNOPSIS
  无损还原桌面与开始菜单的 Antigravity 原版快捷方式（与备份逐字节一致）。
.PARAMETER RemoveAppData
  一并删除 %LOCALAPPDATA%\AntigravitySplash\（包含运行时、配置、状态、日志与备份）。
.PARAMETER RemovePlugin
  一并删除 %USERPROFILE%\.gemini\config\plugins\antigravity-splash\ 插件目录。
#>
[CmdletBinding()]
param(
  [switch]$RemoveAppData,
  [switch]$RemovePlugin
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$dataDir = Join-Path $env:LOCALAPPDATA 'AntigravitySplash'
$backupDir = Join-Path $dataDir 'shortcut-backups'
$manifestPath = Join-Path $backupDir 'manifest.json'
$agExe = Join-Path $env:LOCALAPPDATA 'Programs\antigravity\Antigravity.exe'
$wsh = New-Object -ComObject WScript.Shell

if (Test-Path $manifestPath) {
  $manifest = Get-Content -Raw -Encoding UTF8 $manifestPath | ConvertFrom-Json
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

if ($RemoveAppData) {
  if (Test-Path $dataDir) {
    Remove-Item -Path $dataDir -Recurse -Force
    Write-Host ("已删除用户数据与运行时目录：{0}" -f $dataDir) -ForegroundColor Green
  }
} else {
  Write-Host ("提示：配置、日志与备份保留在 {0}（加 -RemoveAppData 可一并清理）。" -f $dataDir) -ForegroundColor DarkGray
}

if ($RemovePlugin) {
  $pluginDir = Join-Path $env:USERPROFILE '.gemini\config\plugins\antigravity-splash'
  if (Test-Path $pluginDir) {
    Remove-Item -Path $pluginDir -Recurse -Force
    Write-Host ("已移除 Antigravity 插件：{0}" -f $pluginDir) -ForegroundColor Green
  }
}

Write-Host "卸载与还原完成。" -ForegroundColor Cyan
