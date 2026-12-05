#Requires -Version 5.1
<#
.SYNOPSIS
  本地同步与校验外部动画包（Antigravity-splash-anime -> assets\animations\）。
.EXAMPLE
  .\tools\sync-animations.ps1
  .\tools\sync-animations.ps1 -Source ..\antigravity_splash_anime
  .\tools\sync-animations.ps1 -Remote -Ref main
  .\tools\sync-animations.ps1 -Clean
#>
[CmdletBinding()]
param(
  [string]$Source = $env:ANIMATIONS_REPO_DIR,
  [string]$Ref = '',
  [switch]$Remote,
  [switch]$ValidateOnly,
  [switch]$Clean
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$rootDir = Split-Path -Parent $PSScriptRoot
$configPath = Join-Path $PSScriptRoot 'animations-source.json'
$validatorPy = Join-Path $PSScriptRoot 'validate-animations.py'
$destDir = Join-Path $rootDir 'assets\animations'
$manifestOut = Join-Path $rootDir 'bundle-manifest.json'

if (-not (Test-Path $configPath)) { throw "缺少配置文件：$configPath" }
$cfg = Get-Content -Raw -Encoding UTF8 $configPath | ConvertFrom-Json
$keptIds = @($cfg.keptBuiltinIds)

function Clear-ExternalAnimations {
  if (Test-Path $destDir) {
    Get-ChildItem -Path $destDir -Directory | ForEach-Object {
      if (-not $_.Name.StartsWith('_') -and ($keptIds -notcontains $_.Name)) {
        Remove-Item -Path $_.FullName -Recurse -Force
      }
    }
  }
  if (Test-Path $manifestOut) {
    Remove-Item -Path $manifestOut -Force
  }
}

if ($Clean) {
  Clear-ExternalAnimations
  Write-Host '已清理外部同步动画及 bundle-manifest.json（仅保留 pulse-dots 与 _template）。' -ForegroundColor Green
  exit 0
}

$targetRef = if ([string]::IsNullOrWhiteSpace($Ref)) { [string]$cfg.defaultRef } else { $Ref }
$tmpClone = ''

try {
  if (-not $Remote -and [string]::IsNullOrWhiteSpace($Source)) {
    foreach ($rel in $cfg.localFallbackDirs) {
      $cand = Join-Path $rootDir $rel
      if (Test-Path $cand -PathType Container) {
        $Source = (Resolve-Path $cand).Path
        break
      }
    }
  }

  $animeSha = 'local'
  if (-not [string]::IsNullOrWhiteSpace($Source)) {
    if (-not (Test-Path $Source -PathType Container)) {
      throw "指定的本地动画仓库不存在：$Source"
    }
    Write-Host "==> 使用本地动画仓库：$Source"
    try {
      $shaOut = & git -C $Source rev-parse HEAD 2>$null
      if ($LASTEXITCODE -eq 0 -and $shaOut) { $animeSha = $shaOut.Trim() }
      $branchOut = & git -C $Source rev-parse --abbrev-ref HEAD 2>$null
      if ($LASTEXITCODE -eq 0 -and $branchOut) { $targetRef = $branchOut.Trim() }
    } catch { }
  } else {
    $tmpClone = Join-Path $env:TEMP ('ag-splash-anime-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    $repoSlug = [string]$cfg.repository
    $cloneUrl = if (-not [string]::IsNullOrWhiteSpace($env:ANIMATIONS_REPO_TOKEN)) {
      "https://x-access-token:$($env:ANIMATIONS_REPO_TOKEN)@github.com/$repoSlug.git"
    } else {
      "https://github.com/$repoSlug.git"
    }
    Write-Host "==> 正在从远程拉取动画仓库 $repoSlug ($targetRef)..."
    $prevEap = $ErrorActionPreference
    try {
      $ErrorActionPreference = 'Continue'
      & git clone --quiet --depth 1 --branch $targetRef $cloneUrl $tmpClone 2>$null
      if ($LASTEXITCODE -ne 0) {
        if (Test-Path $tmpClone) { Remove-Item -Path $tmpClone -Recurse -Force -ErrorAction SilentlyContinue }
        & git clone --quiet --depth 1 $cloneUrl $tmpClone 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "克隆动画仓库失败：$repoSlug" }
        & git -C $tmpClone fetch --quiet --depth 1 origin $targetRef 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "拉取动画仓库引用失败：$targetRef" }
        & git -C $tmpClone checkout --quiet FETCH_HEAD 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "检出动画仓库引用失败：$targetRef" }
      }
      $animeSha = (& git -C $tmpClone rev-parse HEAD 2>$null).Trim()
    } finally {
      $ErrorActionPreference = $prevEap
    }
    $Source = $tmpClone
  }

  $pluginSha = 'local'
  try {
    $pOut = & git -C $rootDir rev-parse HEAD 2>$null
    if ($LASTEXITCODE -eq 0 -and $pOut) { $pluginSha = $pOut.Trim() }
  } catch { }

  $pyExe = $null
  foreach ($candName in @('python3', 'python')) {
    $cmds = @(Get-Command $candName -CommandType Application -All -ErrorAction SilentlyContinue)
    foreach ($c in $cmds) {
      if ([string]::IsNullOrWhiteSpace($c.Source)) { continue }
      if ($c.Source -match '[\\/]Microsoft[\\/]WindowsApps[\\/]') { continue }
      try {
        $verOut = & $c.Source --version 2>&1
        if ($LASTEXITCODE -eq 0 -and ("$verOut" -match 'Python\s+3\.')) {
          $pyExe = $c.Source
          break
        }
      } catch { }
    }
    if ($pyExe) { break }
  }

  if ($pyExe) {
    $pyArgs = @(
      $validatorPy,
      '--plugin-root', $rootDir,
      '--source', $Source,
      '--plugin-sha', $pluginSha,
      '--anime-ref', $targetRef,
      '--anime-sha', $animeSha
    )
    if ($ValidateOnly) {
      & $pyExe @pyArgs
      if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
      exit 0
    }
    $packPaths = & $pyExe @pyArgs '--print-ids'
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    Clear-ExternalAnimations
    & $pyExe @pyArgs '--write-manifest' $manifestOut | Out-Null
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $count = 0
    foreach ($p in $packPaths) {
      if ([string]::IsNullOrWhiteSpace($p)) { continue }
      $id = Split-Path -Leaf $p.Trim()
      Copy-Item -Path $p.Trim() -Destination (Join-Path $destDir $id) -Recurse -Force
      $count++
    }
    Write-Host "==> 同步完成：已校验并合入 $count 个外部动画包 -> $destDir" -ForegroundColor Green
    Write-Host "==> 已生成构建清单：$manifestOut" -ForegroundColor Green
  } else {
    # Pure PowerShell fallback validator when Python is not installed on Windows
    $versionFile = Join-Path $rootDir 'VERSION'
    $pluginVersion = if (Test-Path $versionFile) { (Get-Content -Raw -Encoding UTF8 $versionFile).Trim() } else { '3.0.4' }
    $ignored = @('.git', '.github', 'docs', 'scripts', 'tools', 'node_modules')
    $errors = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($k in $keptIds) { [void]$seen.Add($k) }

    $validDirs = New-Object System.Collections.Generic.List[string]
    $records = New-Object System.Collections.Generic.List[object]

    $scanRoot = $Source
    $rootHasManifest = @(Get-ChildItem -Path $Source -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'manifest.json') }).Count -gt 0
    if (-not $rootHasManifest -and (Test-Path (Join-Path $Source 'animations') -PathType Container)) {
      $scanRoot = Join-Path $Source 'animations'
    }

    foreach ($dir in (Get-ChildItem -Path $scanRoot -Directory | Sort-Object Name)) {
      if ($dir.Name.StartsWith('.') -or $dir.Name.StartsWith('_') -or ($ignored -contains $dir.Name)) { continue }
      $mfPath = Join-Path $dir.FullName 'manifest.json'
      $animJs = Join-Path $dir.FullName 'animation.js'
      if (-not (Test-Path $mfPath) -and -not (Test-Path $animJs)) { continue }
      if (-not (Test-Path $mfPath)) { $errors.Add("[$($dir.Name)] 缺少 manifest.json"); continue }

      try { $mf = Get-Content -Raw -Encoding UTF8 $mfPath | ConvertFrom-Json }
      catch { $errors.Add("[$($dir.Name)] manifest.json 解析失败"); continue }

      if ($mf.id -ne $dir.Name -or $mf.id -notmatch '^[a-z0-9][a-z0-9-]{1,40}$') { $errors.Add("[$($dir.Name)] id 非法或与目录名不一致") }
      if (-not $seen.Add([string]$mf.id)) { $errors.Add("[$($dir.Name)] 动画 ID 重复：$($mf.id)") }
      if (@($cfg.supportedApiVersions) -notcontains [int]$mf.apiVersion) { $errors.Add("[$($dir.Name)] apiVersion=$($mf.apiVersion) 不兼容") }
      if (@($cfg.supportedSchemaVersions) -notcontains [int]$mf.schemaVersion) { $errors.Add("[$($dir.Name)] schemaVersion=$($mf.schemaVersion) 不兼容") }

      $entryRel = if ($mf.entry) { [string]$mf.entry } else { 'animation.js' }
      $entryPath = Join-Path $dir.FullName $entryRel
      if (-not (Test-Path $entryPath) -or (Get-Item $entryPath).Length -eq 0) { $errors.Add("[$($dir.Name)] entry 文件缺失或为空：$entryRel") }

      if ($mf.thumbnail) {
        $thumbPath = Join-Path $dir.FullName ([string]$mf.thumbnail)
        if (-not (Test-Path $thumbPath) -or (Get-Item $thumbPath).Length -eq 0) { $errors.Add("[$($dir.Name)] thumbnail 缺失或为空：$($mf.thumbnail)") }
      }

      if ($errors.Count -eq 0) {
        $validDirs.Add($dir.FullName)
        $records.Add(@{
          id = [string]$mf.id
          version = [string]$mf.version
          apiVersion = [int]$mf.apiVersion
          source = 'animations-repo'
        })
      }
    }

    if ($validDirs.Count -eq 0 -and $errors.Count -eq 0) { $errors.Add("未发现有效动画包：$scanRoot") }
    if ($errors.Count -gt 0) {
      Write-Error ("动画包校验失败：`n - " + ($errors -join "`n - "))
      exit 1
    }
    if ($ValidateOnly) {
      Write-Host "OK: 校验通过，共 $($validDirs.Count) 个外部动画包。" -ForegroundColor Green
      exit 0
    }

    Clear-ExternalAnimations
    foreach ($d in $validDirs) {
      $id = Split-Path -Leaf $d
      Copy-Item -Path $d -Destination (Join-Path $destDir $id) -Recurse -Force
    }
    $bundleObj = @{
      schemaVersion = 1
      builtAtUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
      plugin = @{ version = $pluginVersion; commit = $pluginSha }
      animationsRepo = @{ repository = [string]$cfg.repository; ref = $targetRef; commit = $animeSha }
      animations = $records
    }
    $bundleObj | ConvertTo-Json -Depth 6 | Set-Content -Path $manifestOut -Encoding UTF8
    Write-Host "==> 同步完成：已校验并合入 $($validDirs.Count) 个外部动画包 -> $destDir" -ForegroundColor Green
  }
} finally {
  if ($tmpClone -and (Test-Path $tmpClone)) {
    Remove-Item -Path $tmpClone -Recurse -Force -ErrorAction SilentlyContinue
  }
}
