param([string]$StateWorker = '')

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'windows/install-files.ps1')

function Assert-Install([bool]$Condition, [string]$Message) {
  if (-not $Condition) { throw $Message }
}

# Test generation publication and activation in a disposable tree, with no system shortcuts.
$scratch = Join-Path ([IO.Path]::GetTempPath()) ("splash install & tests " + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$previousDataDirectory = $env:AG_SPLASH_DATA_DIR
$worker = $null
try {
  $legacy = Join-Path $scratch 'app'
  New-Item -ItemType Directory -Path $legacy | Out-Null
  Assert-Install ((Get-InstalledSplashRuntime $scratch) -eq $legacy) 'Legacy deployment must remain discoverable'
  $info = Join-Path $scratch 'install-info.json'
  foreach ($version in 1, 2) {
    $stage = Join-Path $scratch "stage-$version"
    New-Item -ItemType Directory -Path $stage | Out-Null
    [IO.File]::WriteAllText((Join-Path $stage 'AntigravitySplash.exe'), "launcher-$version")
    [IO.File]::WriteAllText((Join-Path $stage 'AntigravitySplashMcp.exe'), "mcp-$version")
    $release = Publish-SplashRuntime $stage $scratch ([guid]::NewGuid().ToString('N'))
    if ($version -eq 1) {
      Write-SplashJsonAtomic $info @{ runtimeDir = $release; version = 1 }
      $firstRelease = $release
    } else {
      Assert-Install ((Get-InstalledSplashRuntime $scratch) -eq $firstRelease) 'Staging must not change the active generation'
      try {
        Publish-SplashRuntime (Join-Path $scratch 'missing-stage') $scratch ([guid]::NewGuid().ToString('N'))
        throw 'Publishing an absent stage should fail'
      } catch [Management.Automation.MethodInvocationException] { }
      Assert-Install ((Get-InstalledSplashRuntime $scratch) -eq $firstRelease) 'Failed publication changed the active generation'
      # Existing readers can finish reading the previous snapshot after the atomic replacement.
      $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
      $file = [IO.File]::Open($info, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share)
      try {
        Write-SplashJsonAtomic $info @{ runtimeDir = $release; version = 2 }
        $reader = [IO.StreamReader]::new($file)
        try { Assert-Install (($reader.ReadToEnd() | ConvertFrom-Json).version -eq 1) 'Open reader saw a mixed snapshot' }
        finally { $reader.Dispose() }
      } finally { $file.Dispose() }
      Assert-Install ((Get-InstalledSplashRuntime $scratch) -eq $release) 'Activation did not select the verified runtime'
      Assert-Install ((Get-Content -LiteralPath (Join-Path $firstRelease 'AntigravitySplash.exe') -Raw) -eq 'launcher-1') 'Previous shortcut target no longer works'
    }
  }
  Write-SplashJsonAtomic $info @{ runtimeDir = Join-Path $scratch '../../missing' }
  Assert-Install ((Get-InstalledSplashRuntime $scratch) -eq $legacy) 'Out-of-store generation was accepted'

  if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
    $shell = New-Object -ComObject WScript.Shell
    $liveLink = Join-Path $scratch 'Antigravity.lnk'
    $stagedLink = Join-Path $scratch 'staged.lnk'
    try {
      foreach ($path in @($liveLink, $stagedLink)) {
        $link = $shell.CreateShortcut($path)
        try {
          $target = if ($path -eq $liveLink) { $firstRelease } else { $release }
          $link.TargetPath = Join-Path $target 'AntigravitySplash.exe'
          $link.Arguments = '--fixture "space & quotes"'
          $link.Save()
        } finally { [Runtime.InteropServices.Marshal]::ReleaseComObject($link) | Out-Null }
      }
      Publish-SplashFile $stagedLink $liveLink
      $link = $shell.CreateShortcut($liveLink)
      try {
        Assert-Install ($link.TargetPath -eq (Join-Path $release 'AntigravitySplash.exe')) 'Published shortcut points to the previous generation'
        Assert-Install ($link.Arguments -eq '--fixture "space & quotes"') 'Shortcut lost its launch arguments'
      } finally { [Runtime.InteropServices.Marshal]::ReleaseComObject($link) | Out-Null }
    } finally { [Runtime.InteropServices.Marshal]::ReleaseComObject($shell) | Out-Null }
    Write-Host 'Windows COM shortcut round trip passed'
  }

  $state = Join-Path $scratch 'state.json'
  Write-SplashJsonAtomic $state @{
    playCount = 25
    playCountByAnimation = @{ 'pulse-dots' = 25 }
    animationCursor = 7
    quarantine = @{ 'demo' = @{ version = '1.0'; digest = 'x'; quarantined = $true; consecutiveFailures = 2 } }
  }
  if ($StateWorker) {
    $env:AG_SPLASH_DATA_DIR = $scratch
    $signal = Join-Path $scratch 'worker.log'
    $worker = Start-Process -FilePath $StateWorker -ArgumentList 'install-state-race' -NoNewWindow -PassThru -RedirectStandardOutput $signal
    $null = $worker.Handle
    $deadline = [Diagnostics.Stopwatch]::StartNew()
    do {
      if ($worker.HasExited -or $deadline.ElapsedMilliseconds -gt 10000) { throw 'Native state worker never acquired its lock' }
      Start-Sleep -Milliseconds 20
      $locked = (Test-Path -LiteralPath $signal) -and ((Get-Content -LiteralPath $signal -Raw) -match 'locked')
    } until ($locked)
  }

  Save-SplashStateAumid $state 'Fixture.Antigravity'
  if ($null -ne $worker) {
    if (-not $worker.WaitForExit(5000) -or $worker.ExitCode -ne 0) { throw 'Native state worker failed' }
  }
  $result = Read-SplashJson $state
  $increase = [int] [bool] $StateWorker
  Assert-Install ($result.appAumid -eq 'Fixture.Antigravity') 'Installer AUMID was lost'
  Assert-Install ($result.playCount -eq (25 + $increase)) 'Concurrent play count was lost'
  Assert-Install ($result.playCountByAnimation.'pulse-dots' -eq (25 + $increase)) 'Per-animation count was lost'
  Assert-Install ($result.animationCursor -eq (7 + $increase)) 'Animation cursor was lost'
  Assert-Install ($result.quarantine.demo.quarantined) 'Quarantine state was lost'
  Write-Host 'Versioned Windows deployment, atomic metadata, and installer AUMID transaction passed'
} finally {
  $env:AG_SPLASH_DATA_DIR = $previousDataDirectory
  if ($null -ne $worker) {
    if (-not $worker.HasExited) { $worker.Kill(); $worker.WaitForExit() }
    $worker.Dispose()
  }
  Remove-Item -LiteralPath $scratch -Recurse -Force
}
