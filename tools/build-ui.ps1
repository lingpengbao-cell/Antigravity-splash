#Requires -Version 5.1
<#
.SYNOPSIS
  将 ui/manager 源码和固定版 MCP Apps SDK 内联打包成单个 ui/dist/manager.html（不需要 Node）。
#>
[CmdletBinding()]
param(
  [string]$OutHtml = (Join-Path (Split-Path -Parent $PSScriptRoot) 'ui\dist\manager.html')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$rootDir = Split-Path -Parent $PSScriptRoot
$srcDir = Join-Path $rootDir 'ui\manager'
$indexPath = Join-Path $srcDir 'index.html'
$cssPath = Join-Path $srcDir 'styles.css'
$appPath = Join-Path $srcDir 'app.js'
$sdkPath = Join-Path $srcDir 'vendor\ext-apps.bundle.js'

foreach ($p in @($indexPath, $cssPath, $appPath, $sdkPath)) {
  if (-not (Test-Path $p)) { throw "缺少面板源文件：$p" }
}

$html = [System.IO.File]::ReadAllText($indexPath, [System.Text.Encoding]::UTF8)
$css = [System.IO.File]::ReadAllText($cssPath, [System.Text.Encoding]::UTF8)
$sdk = [System.IO.File]::ReadAllText($sdkPath, [System.Text.Encoding]::UTF8).Replace('</script', '<\/script')
$app = [System.IO.File]::ReadAllText($appPath, [System.Text.Encoding]::UTF8).Replace('</script', '<\/script')

$out = $html.Replace('<!-- INLINE_STYLES -->', "<style>`n$css`n</style>")
$out = $out.Replace('<!-- INLINE_SDK -->', "<script>`n$sdk`n</script>")
$out = $out.Replace('<!-- INLINE_APP -->', "<script>`n$app`n</script>")

$outDir = Split-Path -Parent $OutHtml
if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }
[System.IO.File]::WriteAllText($OutHtml, $out, (New-Object System.Text.UTF8Encoding($false)))

$len = (Get-Item $OutHtml).Length
if ($len -gt 1048576) {
  throw "构建产物 manager.html 超过 1MB 限制 ($len bytes)"
}
Write-Host ("构建管理面板成功：{0} ({1:N1} KB)" -f $OutHtml, ($len / 1KB)) -ForegroundColor Green
