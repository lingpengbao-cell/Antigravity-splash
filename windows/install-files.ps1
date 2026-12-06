function Read-SplashJson([string]$Path) {
  $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
  try { $file = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, $share) }
  catch [IO.FileNotFoundException] { return $null }
  catch [IO.DirectoryNotFoundException] { return $null }
  try {
    $reader = [IO.StreamReader]::new($file, [Text.Encoding]::UTF8, $true)
    try {
      $text = $reader.ReadToEnd()
      if (-not $text.TrimStart().StartsWith('{', [StringComparison]::Ordinal)) { throw "Expected a JSON object: $Path" }
      return ($text | ConvertFrom-Json)
    } finally { $reader.Dispose() }
  } finally { $file.Dispose() }
}

function Publish-SplashFile([string]$Staged, [string]$Destination) {
  if ([IO.File]::Exists($Destination)) {
    [IO.File]::Replace($Staged, $Destination, [System.Management.Automation.Language.NullString]::Value)
  } else {
    [IO.File]::Move($Staged, $Destination)
  }
}

function Write-SplashJsonAtomic([string]$Path, $Value) {
  $staged = "$Path.tmp.$([guid]::NewGuid().ToString('N'))"
  $utf8 = [Text.UTF8Encoding]::new($false)
  $data = $utf8.GetBytes(($Value | ConvertTo-Json -Depth 100) + [Environment]::NewLine)
  try {
    $file = [IO.FileStream]::new($staged, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
      $file.Write($data, 0, $data.Length)
      $file.Flush($true)
    } finally { $file.Dispose() }
    Publish-SplashFile $staged $Path
  } finally {
    if ([IO.File]::Exists($staged)) { [IO.File]::Delete($staged) }
  }
}

function Get-InstalledSplashRuntime([string]$DataDirectory) {
  $legacy = Join-Path $DataDirectory 'app'
  $releases = [IO.Path]::GetFullPath((Join-Path $DataDirectory 'releases'))
  try {
    $info = Read-SplashJson (Join-Path $DataDirectory 'install-info.json')
    if ($null -ne $info -and $info.PSObject.Properties['runtimeDir'] -and
        $info.runtimeDir -is [string] -and [IO.Path]::IsPathRooted($info.runtimeDir)) {
      $candidate = [IO.Path]::GetFullPath($info.runtimeDir)
      if ([IO.Path]::GetDirectoryName($candidate) -ieq $releases -and
          [IO.Path]::GetFileName($candidate) -cmatch '^[a-f0-9]{32}$' -and
          [IO.File]::Exists((Join-Path $candidate 'AntigravitySplash.exe')) -and
          [IO.File]::Exists((Join-Path $candidate 'AntigravitySplashMcp.exe'))) {
        return $candidate
      }
    }
  } catch { }
  return $legacy
}

function Publish-SplashRuntime([string]$Staged, [string]$DataDirectory, [string]$ReleaseId) {
  if ($ReleaseId -cnotmatch '^[a-f0-9]{32}$') { throw 'Invalid runtime release ID.' }
  $releases = Join-Path $DataDirectory 'releases'
  New-Item -ItemType Directory -Path $releases -Force | Out-Null
  $published = Join-Path $releases $ReleaseId
  # The complete, validated generation appears at a new path in one same-volume rename.
  [IO.Directory]::Move($Staged, $published)
  return $published
}

function Save-SplashStateAumid([string]$Path, [string]$Aumid) {
  if ([string]::IsNullOrWhiteSpace($Aumid)) { return }
  # Share the native StateStore mutex. Read only after taking ownership to preserve concurrent updates.
  $mutex = [Threading.Mutex]::new($false, 'Local\AntigravitySplashStateWrite')
  $locked = $false
  try {
    try { $locked = $mutex.WaitOne(3000) }
    catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { throw 'Timed out waiting for the splash state write lock.' }
    $state = Read-SplashJson $Path
    if ($null -eq $state -and -not [IO.File]::Exists($Path)) { $state = [PSCustomObject]@{} }
    if ($state -isnot [PSCustomObject]) { throw "Invalid splash state: $Path" }
    $state | Add-Member -NotePropertyName appAumid -NotePropertyValue $Aumid -Force
    Write-SplashJsonAtomic $Path $state
  } finally {
    if ($locked) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
  }
}
