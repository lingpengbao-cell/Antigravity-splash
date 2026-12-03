#Requires -Version 5.1
<#
.SYNOPSIS
  使用 Windows 自带 .NET Framework 64 位 csc.exe 编译 AntigravitySplash.exe（零外部依赖）。
#>
[CmdletBinding()]
param(
  [string]$OutExe = (Join-Path (Split-Path -Parent $PSScriptRoot) 'AntigravitySplash.exe')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$rootDir = Split-Path -Parent $PSScriptRoot
$versionFile = Join-Path $rootDir 'VERSION'
$version = if (Test-Path $versionFile) { (Get-Content -Raw -Encoding UTF8 $versionFile).Trim() } else { '2.0.0' }
if ($version -notmatch '^\d+\.\d+\.\d+') {
  throw "无效的 VERSION 文件内容：$version"
}
$asmVersion = "$($version.Split('-')[0]).0"

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) {
  throw "未找到系统内置 C# 编译器：$csc"
}

$srcDir = Join-Path $PSScriptRoot 'src'
$csFiles = @(Get-ChildItem -Path $srcDir -Filter '*.cs' | Where-Object { $_.Name -ne 'AssemblyInfo.g.cs' } | Select-Object -ExpandProperty FullName)
if ($csFiles.Count -eq 0) {
  throw "未在 $srcDir 中找到任何 .cs 源码文件"
}

$outDir = Split-Path -Parent $OutExe
if (-not (Test-Path $outDir)) {
  New-Item -ItemType Directory -Path $outDir -Force | Out-Null
}

# 生成包含 VERSION 的临时 AssemblyInfo.g.cs
$asmInfoPath = Join-Path $srcDir 'AssemblyInfo.g.cs'
@"
using System.Reflection;

[assembly: AssemblyTitle("Antigravity Splash Launcher")]
[assembly: AssemblyProduct("Antigravity Splash")]
[assembly: AssemblyVersion("$asmVersion")]
[assembly: AssemblyFileVersion("$asmVersion")]
[assembly: AssemblyInformationalVersion("$version")]
"@ | Set-Content -Path $asmInfoPath -Encoding UTF8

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

Write-Host "正在编译 AntigravitySplash.exe v$version ($($csFiles.Count) 个源码文件)..." -ForegroundColor Cyan

try {
  $cscArgs = @(
    '/nologo',
    '/utf8output',
    '/target:winexe',
    '/platform:x64',
    '/optimize+',
    "/out:$OutExe",
    '/r:System.dll',
    '/r:System.Drawing.dll',
    '/r:System.Windows.Forms.dll',
    '/r:System.Web.Extensions.dll'
  ) + $iconArg + $csFiles + @($asmInfoPath)

  & $csc @cscArgs
  if ($LASTEXITCODE -ne 0) {
    throw "csc.exe 编译失败，退出码：$LASTEXITCODE"
  }
} finally {
  if (Test-Path $asmInfoPath) { Remove-Item $asmInfoPath -Force -ErrorAction SilentlyContinue }
  if (Test-Path $tempIco) { Remove-Item $tempIco -Force -ErrorAction SilentlyContinue }
}

$info = Get-Item $OutExe
$verInfo = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($info.FullName)
Write-Host ("编译成功：{0} ({1:N1} KB, FileVersion={2})" -f $info.FullName, ($info.Length / 1KB), $verInfo.FileVersion) -ForegroundColor Green
