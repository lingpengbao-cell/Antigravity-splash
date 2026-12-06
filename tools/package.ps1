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
if (-not (Test-Path $versionFile)) { throw "找不到 VERSION 文件：$versionFile" }
$version = (Get-Content -Raw -Encoding UTF8 $versionFile).Trim()

$pluginJsonPath = Join-Path $rootDir 'plugin\plugin.json'
if (Test-Path $pluginJsonPath) {
  $pj = Get-Content -Raw -Encoding UTF8 $pluginJsonPath | ConvertFrom-Json
  if ($pj.version -ne $version) {
    throw "plugin/plugin.json 版本 ($($pj.version)) 与 VERSION ($version) 不一致！"
  }
}

$exePath = Join-Path $rootDir 'AntigravitySplash.exe'
$mcpExePath = Join-Path $rootDir 'AntigravitySplashMcp.exe'
if (-not $SkipBuild) {
  & (Join-Path $rootDir 'windows\build.ps1') -OutExe $exePath -OutMcpExe $mcpExePath
  & (Join-Path $rootDir 'tools\build-ui.ps1')
}
if (-not (Test-Path $exePath)) { throw "找不到启动器：$exePath" }
if (-not (Test-Path (Join-Path $rootDir 'WebView2Loader.dll'))) { throw '找不到 x64 WebView2Loader.dll' }
if (-not (Test-Path $mcpExePath)) { throw "找不到插件后台：$mcpExePath" }

$distDir = Join-Path $rootDir 'dist'
New-Item -ItemType Directory -Path $distDir -Force | Out-Null

$stageRoot = Join-Path ([IO.Path]::GetTempPath()) ("antigravity-splash-pkg-" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$stageDir = Join-Path $stageRoot 'antigravity-splash'
New-Item -ItemType Directory -Path $stageDir -Force | Out-Null

try {
  $topFiles = @(
    'VERSION', 'CHANGELOG.md', 'README.md',
    'splash-config.default.json', 'config.schema.json', 'bundle-manifest.json',
    '一键安装.bat', '一键卸载.bat',
    'AntigravitySplash.exe', 'AntigravitySplashMcp.exe', 'WebView2Loader.dll'
  )
  foreach ($f in $topFiles) {
    $src = Join-Path $rootDir $f
    if (Test-Path $src) { Copy-Item -Path $src -Destination (Join-Path $stageDir $f) -Force }
  }

  $copyDirs = @('assets', 'ui', 'docs', 'windows', 'macos', 'plugin', 'tools')
  foreach ($d in $copyDirs) {
    $srcDir = Join-Path $rootDir $d
    if (Test-Path $srcDir) { Copy-Item -Path $srcDir -Destination (Join-Path $stageDir $d) -Recurse -Force }
  }

  # 清理阶段性临时文件，且绝不包含已渲染的 plugin/mcp_config.json（SPEC §6.6）
  Get-ChildItem -Path $stageDir -Recurse -Include '*.pdb','*.tmp','*.bak','*.old','AssemblyInfo.g.cs' -ErrorAction SilentlyContinue |
    Remove-Item -Force -ErrorAction SilentlyContinue
  $renderedMcp = Join-Path $stageDir 'plugin\mcp_config.json'
  if (Test-Path $renderedMcp) { Remove-Item -Path $renderedMcp -Force }

  $zipPath = Join-Path $distDir "antigravity-splash-$version.zip"
  if (Test-Path $zipPath) { Remove-Item -Path $zipPath -Force }
  Compress-Archive -Path $stageDir -DestinationPath $zipPath -CompressionLevel Optimal

  $info = Get-Item $zipPath
  Write-Host ("打包成功：{0} ({1:N1} KB)" -f $info.FullName, ($info.Length / 1KB)) -ForegroundColor Green
} finally {
  if (Test-Path $stageRoot) { Remove-Item -Path $stageRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
