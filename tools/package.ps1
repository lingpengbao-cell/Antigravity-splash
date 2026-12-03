#Requires -Version 5.1
<#
.SYNOPSIS
  构建并打包可分发的 antigravity-splash-<version>.zip 到 dist/ 目录。
#>
[CmdletBinding()]
param(
  [switch]$SkipBuild
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$rootDir = Split-Path -Parent $PSScriptRoot
$versionFile = Join-Path $rootDir 'VERSION'
if (-not (Test-Path $versionFile)) {
  throw "找不到 VERSION 文件：$versionFile"
}
$version = (Get-Content -Raw -Encoding UTF8 $versionFile).Trim()

# 校验 plugin.json 版本与 VERSION 一致
$pluginJsonPath = Join-Path $rootDir 'plugin\plugin.json'
if (Test-Path $pluginJsonPath) {
  $pj = Get-Content -Raw -Encoding UTF8 $pluginJsonPath | ConvertFrom-Json
  if ($pj.version -ne $version) {
    throw "plugin/plugin.json 版本 ($($pj.version)) 与 VERSION ($version) 不一致！"
  }
}

$exePath = Join-Path $rootDir 'AntigravitySplash.exe'
if (-not $SkipBuild) {
  & (Join-Path $rootDir 'windows\build.ps1') -OutExe $exePath
}
if (-not (Test-Path $exePath)) {
  throw "找不到已编译的启动器：$exePath"
}

$distDir = Join-Path $rootDir 'dist'
New-Item -ItemType Directory -Path $distDir -Force | Out-Null

$stageRoot = Join-Path $env:TEMP ("antigravity-splash-pkg-" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$stageDir = Join-Path $stageRoot 'antigravity-splash'
New-Item -ItemType Directory -Path $stageDir -Force | Out-Null

try {
  $topFiles = @('VERSION', 'CHANGELOG.md', 'README.md', 'splash-config.default.json', 'AntigravitySplash.exe')
  foreach ($f in $topFiles) {
    $src = Join-Path $rootDir $f
    if (Test-Path $src) {
      Copy-Item -Path $src -Destination (Join-Path $stageDir $f) -Force
    }
  }

  $copyDirs = @('assets', 'windows', 'macos', 'plugin', 'tools')
  foreach ($d in $copyDirs) {
    $srcDir = Join-Path $rootDir $d
    if (Test-Path $srcDir) {
      Copy-Item -Path $srcDir -Destination (Join-Path $stageDir $d) -Recurse -Force
    }
  }

  # 清理阶段性临时文件
  Get-ChildItem -Path $stageDir -Recurse -Include '*.pdb','*.tmp','*.bak','AssemblyInfo.g.cs' -ErrorAction SilentlyContinue |
    Remove-Item -Force -ErrorAction SilentlyContinue

  $zipPath = Join-Path $distDir "antigravity-splash-$version.zip"
  if (Test-Path $zipPath) { Remove-Item -Path $zipPath -Force }
  Compress-Archive -Path $stageDir -DestinationPath $zipPath -CompressionLevel Optimal

  $info = Get-Item $zipPath
  Write-Host ("打包成功：{0} ({1:N1} KB)" -f $info.FullName, ($info.Length / 1KB)) -ForegroundColor Green
} finally {
  if (Test-Path $stageRoot) {
    Remove-Item -Path $stageRoot -Recurse -Force -ErrorAction SilentlyContinue
  }
}
