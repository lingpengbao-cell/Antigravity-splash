#Requires -Version 5.1
<#
.SYNOPSIS
  使用 Windows 自带 .NET Framework 64 位 csc.exe 编译 AntigravitySplash.exe（winexe）
  和 AntigravitySplashMcp.exe（exe），同时暂存微软官方 x64 WebView2Loader.dll。
#>
[CmdletBinding()]
param(
  [string]$OutExe = '',
  [string]$OutMcpExe = '',
  [switch]$LauncherOnly,
  [switch]$McpOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$rootDir = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($OutExe)) { $OutExe = Join-Path $rootDir 'AntigravitySplash.exe' }
if ([string]::IsNullOrWhiteSpace($OutMcpExe)) { $OutMcpExe = Join-Path $rootDir 'AntigravitySplashMcp.exe' }
$versionFile = Join-Path $rootDir 'VERSION'
$version = if (Test-Path $versionFile) { (Get-Content -Raw -Encoding UTF8 $versionFile).Trim() } else { '3.1.0' }
if ($version -notmatch '^\d+\.\d+\.\d+') {
  throw "无效的 VERSION 文件内容：$version"
}
$asmVersion = "$($version.Split('-')[0]).0"

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) {
  throw "未找到系统内置 C# 编译器：$csc"
}

$srcDir = Join-Path $PSScriptRoot 'src'
$sharedFiles = @(Get-ChildItem -Path (Join-Path $srcDir 'Shared') -Filter '*.cs' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
$launcherFiles = @(Get-ChildItem -Path (Join-Path $srcDir 'Launcher') -Filter '*.cs' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
$mcpFiles = @(Get-ChildItem -Path (Join-Path $srcDir 'Mcp') -Filter '*.cs' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)

function Build-Target {
  param(
    [string]$Title,
    [string]$TargetType,
    [string]$OutPath,
    [string[]]$Files,
    [string[]]$Refs,
    [string[]]$ExtraArgs
  )

  $outDir = Split-Path -Parent $OutPath
  if (-not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
  }

  $asmInfoPath = Join-Path $env:TEMP ("antigravity-splash-asminfo-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + ".cs")
  @"
using System.Reflection;

[assembly: AssemblyTitle("$Title")]
[assembly: AssemblyProduct("Antigravity Splash")]
[assembly: AssemblyVersion("$asmVersion")]
[assembly: AssemblyFileVersion("$asmVersion")]
[assembly: AssemblyInformationalVersion("$version")]
"@ | Set-Content -Path $asmInfoPath -Encoding UTF8

  Write-Host "正在编译 $(Split-Path -Leaf $OutPath) v$version ($($Files.Count) 个源码文件)..." -ForegroundColor Cyan

  try {
    $cscArgs = @(
      '/nologo',
      '/utf8output',
      "/target:$TargetType",
      '/platform:x64',
      '/optimize+',
      "/out:$OutPath"
    ) + $Refs + $ExtraArgs + $Files + @($asmInfoPath)

    & $csc @cscArgs
    if ($LASTEXITCODE -ne 0) {
      throw "csc.exe 编译 $OutPath 失败，退出码：$LASTEXITCODE"
    }
  } finally {
    if (Test-Path $asmInfoPath) { Remove-Item $asmInfoPath -Force -ErrorAction SilentlyContinue }
  }

  $info = Get-Item $OutPath
  $verInfo = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($info.FullName)
  Write-Host ("编译成功：{0} ({1:N1} KB, FileVersion={2})" -f $info.FullName, ($info.Length / 1KB), $verInfo.FileVersion) -ForegroundColor Green
}

if (-not $McpOnly) {
  if ($launcherFiles.Count -eq 0) { throw "未在 $srcDir\Launcher 中找到任何 .cs 文件" }

  # Extract only the x64 loader from the pinned Microsoft NuGet distribution.
  $loaderName = 'WebView2Loader.dll'
  $loaderDestination = Join-Path (Split-Path -Parent $OutExe) $loaderName
  $loaderSha = '462b36fd1be6ca9f7563466a89e57c41ef4a4def3e0a84fa885d203aea4a3aaf'
  if (-not (Test-Path $loaderDestination) -or (Get-FileHash -Algorithm SHA256 $loaderDestination).Hash -ne $loaderSha) {
    $sdkVersion = '1.0.2903.40'
    $sdkStage = Join-Path $env:TEMP ('agsplash-webview2-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $sdkStage | Out-Null
    Write-Host "正在下载微软官方 WebView2Loader.dll (SDK v$sdkVersion)..." -ForegroundColor Cyan
    $prevProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
      [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
      $sdkArchive = Join-Path $sdkStage 'webview2.zip'
      $sdkUrl = "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$sdkVersion/microsoft.web.webview2.$sdkVersion.nupkg"
      Invoke-WebRequest -UseBasicParsing -Uri $sdkUrl -OutFile $sdkArchive
      if ((Get-FileHash -Algorithm SHA256 $sdkArchive).Hash -ne 'ef128016dd1e51c59178c827ed5b8aa3322c57afa8675d930f8109505542ad74') {
        throw 'WebView2 SDK SHA-256 mismatch.'
      }
      Add-Type -AssemblyName System.IO.Compression.FileSystem
      $archive = [System.IO.Compression.ZipFile]::OpenRead($sdkArchive)
      try {
        $entry = $archive.GetEntry('runtimes/win-x64/native/WebView2Loader.dll')
        if (-not $entry) { throw 'The SDK is missing the x64 WebView2 loader.' }
        $stagedLoader = Join-Path $sdkStage $loaderName
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $stagedLoader)
        if ((Get-FileHash -Algorithm SHA256 $stagedLoader).Hash -ne $loaderSha) {
          throw 'WebView2Loader.dll SHA-256 mismatch.'
        }
        New-Item -ItemType Directory -Path (Split-Path -Parent $OutExe) -Force | Out-Null
        Copy-Item -LiteralPath $stagedLoader -Destination $loaderDestination -Force
      } finally {
        $archive.Dispose()
      }
    } finally {
      $ProgressPreference = $prevProgress
      Remove-Item -LiteralPath $sdkStage -Recurse -Force
    }
  }

  # 尝试从本机 Antigravity.exe 提取图标嵌入到启动器 .exe 中
  $iconArg = @()
  $tempIco = Join-Path $env:TEMP 'antigravity-splash-build.ico'
  $agExe = Join-Path $env:LOCALAPPDATA 'Programs\antigravity\Antigravity.exe'
  if (Test-Path $agExe) {
    try {
      Add-Type -AssemblyName System.Drawing
      $icon = [System.Drawing.Icon]::ExtractAssociatedIcon($agExe)
      if ($null -ne $icon) {
        $fs = [System.IO.File]::Create($tempIco)
        try { $icon.Save($fs) } finally { $fs.Close(); $icon.Dispose() }
        if ((Test-Path $tempIco) -and ((Get-Item $tempIco).Length -gt 0)) {
          $iconArg = @("/win32icon:$tempIco")
        }
      }
    } catch {
      Write-Warning "提取 Antigravity.exe 图标失败，将使用默认可执行文件图标。"
    }
  }

  try {
    Build-Target `
      -Title "Antigravity Splash Launcher" `
      -TargetType "winexe" `
      -OutPath $OutExe `
      -Files ($sharedFiles + $launcherFiles) `
      -Refs @('/r:System.dll', '/r:System.Drawing.dll', '/r:System.Windows.Forms.dll', '/r:System.Web.Extensions.dll') `
      -ExtraArgs $iconArg
  } finally {
    if (Test-Path $tempIco) { Remove-Item $tempIco -Force -ErrorAction SilentlyContinue }
  }
}

if (-not $LauncherOnly -and $mcpFiles.Count -gt 0) {
  Build-Target `
    -Title "Antigravity Splash MCP Server" `
    -TargetType "exe" `
    -OutPath $OutMcpExe `
    -Files ($sharedFiles + $mcpFiles) `
    -Refs @('/r:System.dll', '/r:System.Web.Extensions.dll', '/r:System.IO.Compression.dll', '/r:System.IO.Compression.FileSystem.dll') `
    -ExtraArgs @()
}
