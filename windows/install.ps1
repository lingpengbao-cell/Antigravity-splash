#Requires -Version 5.1
<#
.SYNOPSIS
  部署 AntigravitySplash v2 到 %LOCALAPPDATA%\AntigravitySplash\app\，无损备份并更新 Antigravity 快捷方式（支持 AUMID 任务栏合并、保留原参数、状态检查与自动修复）。
.PARAMETER Status
  仅查看当前部署版本、快捷方式与 AUMID 状态，不做任何修改。
.PARAMETER Repair
  检测快捷方式是否被 Antigravity 更新覆盖回原版或丢失 AUMID，若是则重新应用。
.PARAMETER AntigravityExe
  手动指定 Antigravity.exe 路径。
.PARAMETER IncludeMachine
  一并处理全机开始菜单 (%ProgramData%\Microsoft\Windows\Start Menu\Programs) 中的 Antigravity 快捷方式（需管理员权限）。
.PARAMETER SkipPlugin
  跳过同步部署 Antigravity 内置插件到 %USERPROFILE%\.gemini\config\plugins\antigravity-splash\。
#>
[CmdletBinding()]
param(
  [switch]$Status,
  [switch]$Repair,
  [string]$AntigravityExe = '',
  [switch]$IncludeMachine,
  [switch]$SkipPlugin
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$rootDir = Split-Path -Parent $PSScriptRoot
$versionFile = Join-Path $rootDir 'VERSION'
$sourceVersion = if (Test-Path $versionFile) { (Get-Content -Raw -Encoding UTF8 $versionFile).Trim() } else { '2.0.0' }

$dataDir = Join-Path $env:LOCALAPPDATA 'AntigravitySplash'
$runtimeDir = Join-Path $dataDir 'app'
$deployedExe = Join-Path $runtimeDir 'AntigravitySplash.exe'
$backupDir = Join-Path $dataDir 'shortcut-backups'
$manifestPath = Join-Path $backupDir 'manifest.json'
$userConfigPath = Join-Path $dataDir 'splash-config.json'
$statePath = Join-Path $dataDir 'state.json'
$installInfoPath = Join-Path $dataDir 'install-info.json'

# 加载 COM 互操作助手：读写 .lnk 的 System.AppUserModel.ID 及从运行中的 Antigravity 主窗口读取 AUMID
if (-not ('AgSplashLnkHelper' -as [type])) {
  Add-Type -TypeDefinition @"
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

public static class AgSplashLnkHelper {
    [StructLayout(LayoutKind.Sequential)]
    public struct PROPERTYKEY { public Guid fmtid; public uint pid; }

    [StructLayout(LayoutKind.Explicit, Size = 24)]
    public struct PROPVARIANT {
        [FieldOffset(0)] public ushort vt;
        [FieldOffset(8)] public IntPtr ptrVal;
    }

    [ComImport, Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IPropertyStore {
        [PreserveSig] int GetCount(out uint cProps);
        [PreserveSig] int GetAt(uint iProp, out PROPERTYKEY pkey);
        [PreserveSig] int GetValue(ref PROPERTYKEY key, out PROPVARIANT pv);
        [PreserveSig] int SetValue(ref PROPERTYKEY key, ref PROPVARIANT pv);
        [PreserveSig] int Commit();
    }

    [ComImport, Guid("00021401-0000-0000-C000-000000000046")]
    public class ShellLink { }

    [ComImport, Guid("0000010b-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IPersistFile {
        [PreserveSig] int GetClassID(out Guid pClassID);
        [PreserveSig] int IsDirty();
        [PreserveSig] int Load([MarshalAs(UnmanagedType.LPWStr)] string pszFileName, uint dwMode);
        [PreserveSig] int Save([MarshalAs(UnmanagedType.LPWStr)] string pszFileName, [MarshalAs(UnmanagedType.Bool)] bool fRemember);
        [PreserveSig] int SaveCompleted([MarshalAs(UnmanagedType.LPWStr)] string pszFileName);
        [PreserveSig] int GetCurFile([MarshalAs(UnmanagedType.LPWStr)] out string ppszFileName);
    }

    public static PROPERTYKEY PKEY_AppUserModel_ID = new PROPERTYKEY {
        fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"),
        pid = 5
    };

    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("shell32.dll")] public static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid riid, out IPropertyStore ppv);
    [DllImport("ole32.dll")] public static extern int PropVariantClear(ref PROPVARIANT pvar);
    [DllImport("kernel32.dll", SetLastError = true)] public static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool QueryFullProcessImageName(IntPtr hProcess, int flags, StringBuilder exeName, ref int size);
    [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);

    private const uint STGM_READ = 0x00000000;
    private const uint STGM_READWRITE = 0x00000002;
    private const ushort VT_LPWSTR = 31;

    public static string ReadLnkAumid(string path) {
        if (string.IsNullOrEmpty(path)) return "";
        try {
            var link = new ShellLink();
            var pf = (IPersistFile)link;
            if (pf.Load(path, STGM_READ) != 0) return "";
            var store = (IPropertyStore)link;
            PROPVARIANT pv;
            if (store.GetValue(ref PKEY_AppUserModel_ID, out pv) != 0) return "";
            string res = "";
            try {
                if (pv.vt == VT_LPWSTR && pv.ptrVal != IntPtr.Zero) {
                    res = Marshal.PtrToStringUni(pv.ptrVal) ?? "";
                }
            } finally {
                PropVariantClear(ref pv);
            }
            return res;
        } catch {
            return "";
        }
    }

    public static bool WriteLnkAumid(string path, string aumid) {
        if (string.IsNullOrEmpty(path) || string.IsNullOrEmpty(aumid)) return false;
        try {
            var link = new ShellLink();
            var pf = (IPersistFile)link;
            if (pf.Load(path, STGM_READWRITE) < 0) return false;
            var store = (IPropertyStore)link;
            var pv = new PROPVARIANT {
                vt = VT_LPWSTR,
                ptrVal = Marshal.StringToCoTaskMemUni(aumid)
            };
            try {
                int hr = store.SetValue(ref PKEY_AppUserModel_ID, ref pv);
                if (hr < 0) return false;
                hr = store.Commit();
                if (hr < 0) return false;
                hr = pf.Save(path, true);
                return hr >= 0;
            } finally {
                PropVariantClear(ref pv);
            }
        } catch {
            return false;
        }
    }

    public static string ReadRunningAppWindowAumid(string targetExePath) {
        if (string.IsNullOrEmpty(targetExePath)) return "";
        string norm = System.IO.Path.GetFullPath(targetExePath);
        string found = "";
        EnumWindows((hWnd, lp) => {
            if (!IsWindowVisible(hWnd)) return true;
            if (GetWindow(hWnd, 4) != IntPtr.Zero) return true;
            if ((GetWindowLong(hWnd, -20) & 0x80) != 0) return true;
            uint pid;
            GetWindowThreadProcessId(hWnd, out pid);
            IntPtr h = OpenProcess(0x1000, false, pid);
            if (h == IntPtr.Zero) return true;
            string img = "";
            try {
                var sb = new StringBuilder(1024); int sz = sb.Capacity;
                if (QueryFullProcessImageName(h, 0, sb, ref sz)) img = System.IO.Path.GetFullPath(sb.ToString());
            } finally { CloseHandle(h); }
            if (!string.Equals(img, norm, StringComparison.OrdinalIgnoreCase)) return true;

            Guid iid = new Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99");
            IPropertyStore store;
            if (SHGetPropertyStoreForWindow(hWnd, ref iid, out store) == 0 && store != null) {
                PROPVARIANT pv;
                if (store.GetValue(ref PKEY_AppUserModel_ID, out pv) == 0) {
                    try {
                        if (pv.vt == VT_LPWSTR && pv.ptrVal != IntPtr.Zero) {
                            string val = Marshal.PtrToStringUni(pv.ptrVal);
                            if (!string.IsNullOrEmpty(val)) {
                                found = val;
                                return false;
                            }
                        }
                    } finally { PropVariantClear(ref pv); }
                }
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}
"@
}

function Test-IsAdmin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  $p = New-Object Security.Principal.WindowsPrincipal($id)
  return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Read-JsonFileSafe([string]$path) {
  if (-not (Test-Path $path)) { return $null }
  try { return (Get-Content -Raw -Encoding UTF8 $path | ConvertFrom-Json) } catch { return $null }
}

function Save-StateAumid([string]$aumid) {
  if ([string]::IsNullOrWhiteSpace($aumid)) { return }
  New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
  $st = Read-JsonFileSafe $statePath
  if ($null -eq $st) {
    $st = [ordered]@{
      playCount         = 0
      lastWindowBounds  = [ordered]@{ x = 0; y = 0; width = 0; height = 0; maximized = $false; fullscreen = $false; monitorId = '' }
      lastResolvedTheme = 'light'
      appAumid          = $aumid
    }
  } else {
    if ($st.PSObject.Properties.Name -contains 'appAumid') {
      $st.appAumid = $aumid
    } else {
      $st | Add-Member -NotePropertyName 'appAumid' -NotePropertyValue $aumid
    }
  }
  $tmp = "$statePath.tmp.$PID"
  ($st | ConvertTo-Json -Depth 6) | Set-Content -Path $tmp -Encoding UTF8
  Move-Item -Path $tmp -Destination $statePath -Force
}

$wsh = New-Object -ComObject WScript.Shell

function Read-LnkProps([string]$lnkPath) {
  if (-not (Test-Path $lnkPath)) { return $null }
  # WScript.Shell.CreateShortcut 仅支持 .lnk 扩展名；若传入 .bak 则临时复制到 .lnk 读取
  $readPath = $lnkPath
  $tempCopy = $null
  if (-not $lnkPath.EndsWith('.lnk', [StringComparison]::OrdinalIgnoreCase)) {
    $tempCopy = Join-Path $env:TEMP ("ag-lnk-inspect-" + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.lnk')
    Copy-Item -Path $lnkPath -Destination $tempCopy -Force
    $readPath = $tempCopy
  }
  try {
    $sc = $wsh.CreateShortcut($readPath)
    return [PSCustomObject]@{
      TargetPath       = [string]$sc.TargetPath
      Arguments        = [string]$sc.Arguments
      WorkingDirectory = [string]$sc.WorkingDirectory
      IconLocation     = [string]$sc.IconLocation
      Aumid            = [AgSplashLnkHelper]::ReadLnkAumid($lnkPath)
    }
  } finally {
    if ($tempCopy -and (Test-Path $tempCopy)) { Remove-Item $tempCopy -Force -ErrorAction SilentlyContinue }
  }
}

# 读取已有备份清单（首次备份永不覆盖）
$manifest = [ordered]@{}
$loadedManifest = Read-JsonFileSafe $manifestPath
if ($null -ne $loadedManifest) {
  foreach ($prop in $loadedManifest.PSObject.Properties) {
    $manifest[$prop.Name] = $prop.Value
  }
}

# 发现目标快捷方式（当前用户桌面、当前用户开始菜单；同时检测全机开始菜单）
$desktopDir = [Environment]::GetFolderPath('Desktop')
$userStartMenuDir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
$machineStartMenuDir = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'

$targets = New-Object 'System.Collections.Generic.List[hashtable]'
$targets.Add(@{ Name = 'Desktop';   Path = (Join-Path $desktopDir 'Antigravity.lnk'); Scope = 'User' })
$targets.Add(@{ Name = 'StartMenu'; Path = (Join-Path $userStartMenuDir 'Antigravity.lnk'); Scope = 'User' })

# 检测全机开始菜单中是否存在 Antigravity.lnk
$machineLnks = @()
if (Test-Path $machineStartMenuDir) {
  $machineLnks = @(Get-ChildItem -Path $machineStartMenuDir -Recurse -Filter 'Antigravity.lnk' -ErrorAction SilentlyContinue)
}
if ($machineLnks.Count -gt 0) {
  $idx = 0
  foreach ($ml in $machineLnks) {
    $idx++
    $mName = if ($idx -eq 1) { 'MachineStartMenu' } else { "MachineStartMenu$idx" }
    if ($IncludeMachine -or $Status) {
      $targets.Add(@{ Name = $mName; Path = $ml.FullName; Scope = 'Machine' })
    }
  }
}

# 解析 Antigravity.exe 路径：-AntigravityExe -> user config -> 原快捷方式 TargetPath -> 默认路径
function Resolve-TargetAntigravityExe {
  if (-not [string]::IsNullOrWhiteSpace($AntigravityExe) -and (Test-Path $AntigravityExe)) {
    return (Resolve-Path $AntigravityExe).Path
  }
  $cfg = Read-JsonFileSafe $userConfigPath
  if ($null -ne $cfg) {
    if (($cfg.PSObject.Properties.Name -contains 'app') -and $null -ne $cfg.app -and
        ($cfg.app.PSObject.Properties.Name -contains 'windowsExePath') -and
        -not [string]::IsNullOrWhiteSpace($cfg.app.windowsExePath) -and (Test-Path $cfg.app.windowsExePath)) {
      return (Resolve-Path $cfg.app.windowsExePath).Path
    }
  }
  foreach ($key in $manifest.Keys) {
    $entry = $manifest[$key]
    if (($entry.PSObject.Properties.Name -contains 'OriginalExe') -and
        -not [string]::IsNullOrWhiteSpace($entry.OriginalExe) -and
        (Test-Path $entry.OriginalExe) -and
        ($entry.OriginalExe -notmatch 'AntigravitySplash\.exe$')) {
      return $entry.OriginalExe
    }
  }
  foreach ($t in $targets) {
    if (Test-Path $t.Path) {
      $props = Read-LnkProps $t.Path
      if ($null -ne $props -and -not [string]::IsNullOrWhiteSpace($props.TargetPath) -and
          (Test-Path $props.TargetPath) -and ($props.TargetPath -notmatch 'AntigravitySplash\.exe$')) {
        return $props.TargetPath
      }
    }
  }
  $defaultExe = Join-Path $env:LOCALAPPDATA 'Programs\antigravity\Antigravity.exe'
  return $defaultExe
}

$resolvedAgExe = Resolve-TargetAntigravityExe
$stateObj = Read-JsonFileSafe $statePath
$cachedAumid = if ($null -ne $stateObj -and ($stateObj.PSObject.Properties.Name -contains 'appAumid')) { [string]$stateObj.appAumid } else { '' }
$windowAumid = [AgSplashLnkHelper]::ReadRunningAppWindowAumid($resolvedAgExe)

function Resolve-ExpectedAumidForTarget([hashtable]$t) {
  # 1. 优先读取原始备份 .lnk.bak 的 AUMID
  if ($manifest.Contains($t.Name)) {
    $entry = $manifest[$t.Name]
    if (($entry.PSObject.Properties.Name -contains 'BackupFile') -and $entry.BackupFile -and (Test-Path $entry.BackupFile)) {
      $a = [AgSplashLnkHelper]::ReadLnkAumid($entry.BackupFile)
      if (-not [string]::IsNullOrWhiteSpace($a)) { return $a }
    }
  }
  # 2. 读取当前 .lnk 的 AUMID
  if (Test-Path $t.Path) {
    $a = [AgSplashLnkHelper]::ReadLnkAumid($t.Path)
    if (-not [string]::IsNullOrWhiteSpace($a)) { return $a }
  }
  # 3. 从运行中的 Antigravity 主窗口读取 AUMID
  if (-not [string]::IsNullOrWhiteSpace($windowAumid)) { return $windowAumid }
  # 4. 使用 state.json 缓存的 AUMID
  if (-not [string]::IsNullOrWhiteSpace($cachedAumid)) { return $cachedAumid }
  return ''
}

function Resolve-OriginalArgsForTarget([hashtable]$t) {
  if ($manifest.Contains($t.Name)) {
    $entry = $manifest[$t.Name]
    if (($entry.PSObject.Properties.Name -contains 'OriginalArguments') -and $null -ne $entry.OriginalArguments) {
      return [string]$entry.OriginalArguments
    }
    if (($entry.PSObject.Properties.Name -contains 'BackupFile') -and $entry.BackupFile -and (Test-Path $entry.BackupFile)) {
      $p = Read-LnkProps $entry.BackupFile
      if ($null -ne $p) { return $p.Arguments }
    }
  }
  if (Test-Path $t.Path) {
    $p = Read-LnkProps $t.Path
    if ($null -ne $p) { return $p.Arguments }
  }
  return ''
}

# ==================== -Status 模式 ====================
if ($Status) {
  Write-Host "=== Antigravity Splash 状态 ===" -ForegroundColor Cyan
  $deployedVer = '<未部署>'
  if (Test-Path $deployedExe) {
    $vi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($deployedExe)
    $deployedVer = if ($vi.ProductVersion) { $vi.ProductVersion } else { $vi.FileVersion }
  }
  Write-Host ("源码版本  ：{0}" -f $sourceVersion)
  Write-Host ("运行时版本：{0} ({1})" -f $deployedVer, $deployedExe)
  Write-Host ("反重力路径：{0} ({1})" -f $resolvedAgExe, $(if (Test-Path $resolvedAgExe) { '存在' } else { '未找到' }))
  Write-Host ("备份清单  ：{0} ({1})" -f $manifestPath, $(if (Test-Path $manifestPath) { '已有原始备份' } else { '尚无备份' }))
  Write-Host ""

  $anyMissingAumid = $false
  foreach ($t in $targets) {
    if (Test-Path $t.Path) {
      $props = Read-LnkProps $t.Path
      $isEnabled = ($props.TargetPath -ieq $deployedExe)
      $isLegacy = (-not $isEnabled) -and ($props.TargetPath -match 'AntigravitySplash\.exe$')
      $tag = if ($isEnabled) { '[已启用 v2]' } elseif ($isLegacy) { '[旧版路径]' } else { '[原版直启]' }
      $expectedAumid = Resolve-ExpectedAumidForTarget $t
      $aumidStatus = if ([string]::IsNullOrWhiteSpace($expectedAumid) -and [string]::IsNullOrWhiteSpace($props.Aumid)) {
        $anyMissingAumid = $true
        '未获取（任务栏可能出现两个图标）'
      } elseif ($props.Aumid -eq $expectedAumid -and -not [string]::IsNullOrWhiteSpace($props.Aumid)) {
        "一致 ($($props.Aumid))"
      } else {
        "不一致 (当前='$($props.Aumid)', 预期='$expectedAumid')"
      }
      Write-Host ("{0,-18} {1} {2}" -f $t.Name, $tag, $t.Path)
      Write-Host ("  Target : {0}" -f $props.TargetPath)
      if (-not [string]::IsNullOrWhiteSpace($props.Arguments)) {
        Write-Host ("  Args   : {0}" -f $props.Arguments)
      }
      Write-Host ("  AUMID  : {0}" -f $aumidStatus)
    } else {
      Write-Host ("{0,-18} [不存在] {1}" -f $t.Name, $t.Path)
    }
  }

  if ($machineLnks.Count -gt 0 -and -not $IncludeMachine) {
    Write-Host ""
    Write-Host "提示：检测到全机开始菜单中也存在 Antigravity.lnk；如需一并管理，请以管理员身份运行并加 -IncludeMachine 参数。" -ForegroundColor Yellow
  }
  if ($anyMissingAumid) {
    Write-Host ""
    Write-Host "提示：部分快捷方式未能获取 AUMID，任务栏可能出现两个图标。可在 Antigravity 运行时再次执行 install.ps1 -Repair 自动采集。" -ForegroundColor Yellow
  }
  exit 0
}

# ==================== 权限检查（-IncludeMachine） ====================
if ($machineLnks.Count -gt 0 -and -not $IncludeMachine) {
  Write-Warning ("检测到全机开始菜单存在 Antigravity 快捷方式 ({0})。本次仅更新当前用户快捷方式；如需一并更新全机入口，请以管理员身份运行并添加 -IncludeMachine 参数。" -f (($machineLnks | ForEach-Object { $_.FullName }) -join ', '))
}
if ($IncludeMachine -and $machineLnks.Count -gt 0 -and -not (Test-IsAdmin)) {
  throw "指定了 -IncludeMachine 且检测到全机开始菜单快捷方式，但当前非管理员权限。请以管理员身份重新运行。"
}

# ==================== 部署运行时到 %LOCALAPPDATA%\AntigravitySplash\app\ ====================
function Deploy-Runtime {
  $srcExe = Join-Path $rootDir 'AntigravitySplash.exe'
  if (-not (Test-Path $srcExe)) {
    Write-Host "未找到编译产物，正在调用 windows\build.ps1 编译..." -ForegroundColor Yellow
    & (Join-Path $PSScriptRoot 'build.ps1') -OutExe $srcExe
  }
  if (-not (Test-Path $srcExe)) {
    throw "编译失败，找不到 $srcExe"
  }

  New-Item -ItemType Directory -Path (Join-Path $runtimeDir 'assets') -Force | Out-Null
  Copy-Item -Path $srcExe -Destination $deployedExe -Force
  Copy-Item -Path (Join-Path $rootDir 'assets\splash.html') -Destination (Join-Path $runtimeDir 'assets\splash.html') -Force
  if (Test-Path (Join-Path $rootDir 'splash-config.default.json')) {
    Copy-Item -Path (Join-Path $rootDir 'splash-config.default.json') -Destination (Join-Path $runtimeDir 'splash-config.default.json') -Force
  }
  if (Test-Path $versionFile) {
    Copy-Item -Path $versionFile -Destination (Join-Path $runtimeDir 'VERSION') -Force
  }

  # 写入 install-info.json 供 Skill 动态定位源码目录与版本
  $installInfo = [ordered]@{
    sourceDir      = $rootDir
    runtimeDir     = $runtimeDir
    version        = $sourceVersion
    installedAt    = (Get-Date).ToString('o')
    antigravityExe = $resolvedAgExe
  }
  New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
  $tmpInfo = "$installInfoPath.tmp.$PID"
  ($installInfo | ConvertTo-Json -Depth 4) | Set-Content -Path $tmpInfo -Encoding UTF8
  Move-Item -Path $tmpInfo -Destination $installInfoPath -Force

  Write-Host ("已部署运行时 v{0} 到：{1}" -f $sourceVersion, $runtimeDir) -ForegroundColor Green

  # 同步部署内置插件到 ~/.gemini/config/plugins/antigravity-splash/
  if (-not $SkipPlugin) {
    $pluginSrc = Join-Path $rootDir 'plugin'
    if (Test-Path $pluginSrc) {
      $pluginDestRoot = Join-Path $env:USERPROFILE '.gemini\config\plugins'
      $pluginDest = Join-Path $pluginDestRoot 'antigravity-splash'
      New-Item -ItemType Directory -Path $pluginDestRoot -Force | Out-Null
      if (Test-Path $pluginDest) { Remove-Item -Path $pluginDest -Recurse -Force }
      Copy-Item -Path $pluginSrc -Destination $pluginDest -Recurse -Force
      Write-Host ("已同步 Antigravity 插件到：{0}" -f $pluginDest) -ForegroundColor Green
    }
  }
}

if (-not $Repair -or -not (Test-Path $deployedExe)) {
  Deploy-Runtime
}

# ==================== 备份并应用快捷方式 ====================
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
$iconLocation = if (Test-Path $resolvedAgExe) { "$resolvedAgExe,0" } else { "$deployedExe,0" }
$firstCapturedAumid = ''
$repairedCount = 0

foreach ($t in $targets) {
  $name = $t.Name
  $lnkPath = $t.Path
  $bakFile = Join-Path $backupDir "$name.Antigravity.lnk.bak"

  # 1. 首次备份永不覆盖
  if (-not $manifest.Contains($name)) {
    $existed = Test-Path $lnkPath
    $origTarget = ''
    $origArgs = ''
    $origAumid = ''
    if ($existed) {
      $origProps = Read-LnkProps $lnkPath
      $origTarget = $origProps.TargetPath
      $origArgs = $origProps.Arguments
      $origAumid = $origProps.Aumid
      if ($origTarget -notmatch 'AntigravitySplash\.exe$') {
        Copy-Item -Path $lnkPath -Destination $bakFile -Force
      }
    }
    $manifest[$name] = [PSCustomObject]@{
      Path              = $lnkPath
      Scope             = $t.Scope
      Existed           = $existed
      BackupFile        = $(if (Test-Path $bakFile) { $bakFile } else { '' })
      OriginalExe       = $(if ($origTarget -and ($origTarget -notmatch 'AntigravitySplash\.exe$')) { $origTarget } else { $resolvedAgExe })
      OriginalArguments = $origArgs
      OriginalAumid     = $origAumid
      BackedUpAt        = (Get-Date).ToString('o')
    }
  }

  $expectedAumid = Resolve-ExpectedAumidForTarget $t
  $origArguments = Resolve-OriginalArgsForTarget $t

  if ($Repair) {
    if (Test-Path $lnkPath) {
      $curProps = Read-LnkProps $lnkPath
      $targetOk = ($curProps.TargetPath -ieq $deployedExe)
      $aumidOk = ([string]::IsNullOrWhiteSpace($expectedAumid) -or ($curProps.Aumid -eq $expectedAumid))
      $argsOk = ($curProps.Arguments -eq $origArguments)
      if ($targetOk -and $aumidOk -and $argsOk) {
        Write-Host ("{0} 状态正常，无需修复：{1}" -f $name, $lnkPath) -ForegroundColor DarkGray
        continue
      }
      Write-Host ("检测到 {0} 需要修复（TargetOk={1}, AumidOk={2}, ArgsOk={3}），正在重新应用..." -f $name, $targetOk, $aumidOk, $argsOk) -ForegroundColor Yellow
    } else {
      Write-Host ("检测到 {0} 缺失，正在重新创建..." -f $name) -ForegroundColor Yellow
    }
  }

  $parentDir = Split-Path -Parent $lnkPath
  if (-not (Test-Path $parentDir)) {
    New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
  }

  $sc = $wsh.CreateShortcut($lnkPath)
  $sc.TargetPath = $deployedExe
  $sc.Arguments = $origArguments
  $sc.WorkingDirectory = $runtimeDir
  $sc.IconLocation = $iconLocation
  $sc.Description = 'Antigravity (带开机动画启动器)'
  $sc.Save()

  if (-not [string]::IsNullOrWhiteSpace($expectedAumid)) {
    $okAumid = [AgSplashLnkHelper]::WriteLnkAumid($lnkPath, $expectedAumid)
    if ($okAumid) {
      if ([string]::IsNullOrWhiteSpace($firstCapturedAumid)) { $firstCapturedAumid = $expectedAumid }
      Write-Host ("已更新 {0} 快捷方式：{1} (AUMID={2})" -f $name, $lnkPath, $expectedAumid) -ForegroundColor Green
    } else {
      Write-Warning ("已更新 {0} 快捷方式，但写入 AUMID ({1}) 失败：{2}" -f $name, $expectedAumid, $lnkPath)
    }
  } else {
    Write-Host ("已更新 {0} 快捷方式：{1} (未获取到 AUMID，任务栏可能出现两个图标)" -f $name, $lnkPath) -ForegroundColor Yellow
  }
  $repairedCount++
}

# 保存备份清单与 state.json 中的 appAumid 缓存
$tmpManifest = "$manifestPath.tmp.$PID"
($manifest | ConvertTo-Json -Depth 4) | Set-Content -Path $tmpManifest -Encoding UTF8
Move-Item -Path $tmpManifest -Destination $manifestPath -Force

if (-not [string]::IsNullOrWhiteSpace($firstCapturedAumid)) {
  Save-StateAumid $firstCapturedAumid
}

Write-Host ""
if ($Repair) {
  Write-Host ("修复检查完成（共更新 {0} 项快捷方式）。" -f $repairedCount) -ForegroundColor Cyan
} else {
  Write-Host "Antigravity Splash v$sourceVersion 安装完成！" -ForegroundColor Cyan
  Write-Host "预览命令：& `"$deployedExe`" --preview"
  Write-Host "状态检查：& `"$PSScriptRoot\install.ps1`" -Status"
  Write-Host "还原卸载：& `"$PSScriptRoot\uninstall.ps1`""
}
