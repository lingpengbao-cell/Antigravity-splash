#Requires -Version 5.1
<#
.SYNOPSIS
  从 _template 生成一个新的开机动画包目录。
.EXAMPLE
  .\tools\new-animation.ps1 -Id my-anim
  .\tools\new-animation.ps1 -Id my-anim -BuiltIn
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)]
  [string]$Id,
  [string]$NameZh = "",
  [string]$NameEn = "",
  [switch]$BuiltIn
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($Id -notmatch '^[a-z0-9][a-z0-9-]{1,40}$') {
  throw "无效的动画 ID '$Id'：必须匹配 ^[a-z0-9][a-z0-9-]{1,40}$"
}

if ([string]::IsNullOrWhiteSpace($NameEn)) {
  $NameEn = ($Id -split '-' | ForEach-Object { if ($_.Length -gt 0) { $_.Substring(0,1).ToUpper() + $_.Substring(1) } }) -join ' '
}
if ([string]::IsNullOrWhiteSpace($NameZh)) {
  $NameZh = $NameEn
}

$rootDir = Split-Path -Parent $PSScriptRoot
$templateDir = Join-Path $rootDir 'assets\animations\_template'
if (-not (Test-Path $templateDir)) {
  throw "未找到动画模板目录：$templateDir"
}

$targetRoot = if ($BuiltIn) {
  Join-Path $rootDir 'assets\animations'
} else {
  Join-Path $env:LOCALAPPDATA 'AntigravitySplash\animations'
}

$targetDir = Join-Path $targetRoot $Id
if (Test-Path $targetDir) {
  throw "目标目录已存在：$targetDir"
}

New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
Copy-Item -Path (Join-Path $templateDir '*') -Destination $targetDir -Recurse -Force

foreach ($rel in @('manifest.json', 'animation.js')) {
  $p = Join-Path $targetDir $rel
  if (Test-Path $p) {
    $text = Get-Content -Raw -Encoding UTF8 $p
    $text = $text.Replace('{{ID}}', $Id).Replace('{{NAME_ZH}}', $NameZh).Replace('{{NAME_EN}}', $NameEn)
    [System.IO.File]::WriteAllText($p, $text, (New-Object System.Text.UTF8Encoding($false)))
  }
}

Write-Host "已生成动画包：$targetDir" -ForegroundColor Green
Write-Host "开发预览命令：& `"$env:LOCALAPPDATA\AntigravitySplash\app\AntigravitySplash.exe`" --dev --animation $Id" -ForegroundColor Cyan
