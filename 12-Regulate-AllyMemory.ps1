<#
.SYNOPSIS
    Phase 12: ROG Ally Memory Regulator (Auto Standby/Working-Set Trimmer,
    Playnite Pre-Game RAM Reclaim Hook, Memory Compression Audit & Live Telemetry).

.DESCRIPTION
    Keeps 16 GB Windows 11 handhelds (ASUS ROG Ally with 6 GB UMA VRAM leaving
    ~10 GB OS RAM) stutter-free and prevents OOM crashes during AAA gaming:
      1. Trims idle process working sets safely via Win32 EmptyWorkingSet while
         strictly protecting games, Xbox/Gaming Services, AMD drivers, G-Helper,
         Playnite, Sunshine, Moonlight, Syncthing, and OpenSSH.
      2. When elevated, purges the Windows Standby Memory List via native
         NtSetSystemInformation (SystemMemoryListInformation = 80) to eliminate
         standby-cache frame pacing stutters.
      3. Installs Scheduled Task 'ROG-Ally-MemoryRegulator' (every 5 min) that
         only triggers a trim when free physical RAM drops below -ThresholdFreeMb
         (default 2560 MB), keeping idle CPU overhead near zero.
      4. Generates C:\Tools\Trim-AllyMemoryBeforeGame.ps1 for Playnite's
         "Execute before starting a game" hook.
      5. Audits Windows Memory Compression, Pagefile health, and Top RAM
         consumers via -StatusOnly -Json for Command Center.

.EXAMPLE
    .\12-Regulate-AllyMemory.ps1 -StatusOnly -Json
    Returns live RAM, Standby, Memory Compression, Regulator Task, and Top Processes JSON.

.EXAMPLE
    .\12-Regulate-AllyMemory.ps1 -TrimNow -Json
    Runs a safe working-set + standby reclaim pass and returns before/after JSON.

.EXAMPLE
    .\12-Regulate-AllyMemory.ps1
    Installs C:\Tools\12-Regulate-AllyMemory.ps1, Scheduled Task, Playnite hook, and trims now.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$StatusOnly,
    [switch]$Json,
    [switch]$TrimNow,
    [switch]$IfBelowThreshold,
    [switch]$Aggressive,
    [switch]$Install,
    [switch]$Uninstall,
    [int]$ThresholdFreeMb = 2560,
    [int]$IntervalMinutes = 5,
    [int]$MinWorkingSetMb = 45
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

$TaskName = 'ROG-Ally-MemoryRegulator'
$InstalledScriptPath = 'C:\Tools\12-Regulate-AllyMemory.ps1'
$PreGameHookPath = 'C:\Tools\Trim-AllyMemoryBeforeGame.ps1'

function Test-IsAdministrator {
    [CmdletBinding()]
    param()
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Initialize-NativeMemoryHelper {
    [CmdletBinding()]
    param()
    if ('AllyMemoryNative' -as [type]) { return }

    $code = @'
using System;
using System.Runtime.InteropServices;

public static class AllyMemoryNative
{
    [DllImport("psapi.dll", SetLastError = true)]
    public static extern bool EmptyWorkingSet(IntPtr hProcess);

    [DllImport("ntdll.dll")]
    private static extern int NtSetSystemInformation(int infoClass, ref int info, int length);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool OpenProcessToken(IntPtr processHandle, uint desiredAccess, out IntPtr tokenHandle);

    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool LookupPrivilegeValue(string lpSystemName, string lpName, out LUID lpLuid);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool AdjustTokenPrivileges(
        IntPtr tokenHandle,
        bool disableAllPrivileges,
        ref TOKEN_PRIVILEGES newState,
        int bufferLength,
        IntPtr previousState,
        IntPtr returnLength
    );

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr GetCurrentProcess();

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr hObject);

    [StructLayout(LayoutKind.Sequential)]
    private struct LUID
    {
        public uint LowPart;
        public int HighPart;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct TOKEN_PRIVILEGES
    {
        public int PrivilegeCount;
        public LUID Luid;
        public int Attributes;
    }

    private const uint TOKEN_ADJUST_PRIVILEGES = 0x0020;
    private const uint TOKEN_QUERY = 0x0008;
    private const int SE_PRIVILEGE_ENABLED = 0x00000002;
    private const int SystemMemoryListInformation = 80;
    private const int MemoryPurgeStandbyList = 4;

    private static bool EnablePrivilege(string privilegeName)
    {
        IntPtr tokenHandle = IntPtr.Zero;
        try
        {
            if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, out tokenHandle))
                return false;

            LUID luid;
            if (!LookupPrivilegeValue(null, privilegeName, out luid))
                return false;

            TOKEN_PRIVILEGES tp = new TOKEN_PRIVILEGES();
            tp.PrivilegeCount = 1;
            tp.Luid = luid;
            tp.Attributes = SE_PRIVILEGE_ENABLED;

            if (!AdjustTokenPrivileges(tokenHandle, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero))
                return false;

            return Marshal.GetLastWin32Error() == 0;
        }
        finally
        {
            if (tokenHandle != IntPtr.Zero)
                CloseHandle(tokenHandle);
        }
    }

    public static bool PurgeStandbyList()
    {
        if (!EnablePrivilege("SeProfileSingleProcessPrivilege"))
            return false;

        int command = MemoryPurgeStandbyList;
        int status = NtSetSystemInformation(SystemMemoryListInformation, ref command, sizeof(int));
        return status == 0;
    }
}
'@
    Add-Type -TypeDefinition $code -Language CSharp -ErrorAction Stop
}

function Get-MemorySnapshot {
    [CmdletBinding()]
    param(
        [int]$TopCount = 8
    )

    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $totalMb = [math]::Round(($os.TotalVisibleMemorySize / 1024), 0)
    $freeMb = [math]::Round(($os.FreePhysicalMemory / 1024), 0)
    $usedMb = [math]::Max(0, $totalMb - $freeMb)
    $usedPct = if ($totalMb -gt 0) { [math]::Round(($usedMb / $totalMb) * 100, 1) } else { 0 }

    $standbyMb = $null
    try {
        $perf = Get-CimInstance -ClassName Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue
        if ($null -ne $perf) {
            $standbyBytes = 0
            if ($null -ne $perf.StandbyCacheNormalPriorityBytes) { $standbyBytes += [double]$perf.StandbyCacheNormalPriorityBytes }
            if ($null -ne $perf.StandbyCacheReserveBytes) { $standbyBytes += [double]$perf.StandbyCacheReserveBytes }
            if ($null -ne $perf.StandbyCacheCoreBytes) { $standbyBytes += [double]$perf.StandbyCacheCoreBytes }
            $standbyMb = [math]::Round($standbyBytes / 1MB, 0)
        }
    } catch {
        $standbyMb = $null
    }

    $topProcs = @(
        Get-Process -ErrorAction SilentlyContinue |
            Group-Object -Property ProcessName |
            ForEach-Object {
                $sumBytes = ($_.Group | Measure-Object -Property WorkingSet64 -Sum).Sum
                [PSCustomObject]@{
                    Name  = $_.Name
                    Count = @($_.Group).Count
                    Mb    = [math]::Round(($sumBytes / 1MB), 1)
                }
            } |
            Sort-Object -Property Mb -Descending |
            Select-Object -First $TopCount
    )

    return [PSCustomObject]@{
        TotalMb      = [int]$totalMb
        UsedMb       = [int]$usedMb
        FreeMb       = [int]$freeMb
        TotalGb      = [math]::Round($totalMb / 1024, 2)
        UsedGb       = [math]::Round($usedMb / 1024, 2)
        FreeGb       = [math]::Round($freeMb / 1024, 2)
        UsedPct      = $usedPct
        StandbyMb    = $standbyMb
        TopProcesses = $topProcs
    }
}

function Get-MemoryCompressionEnabled {
    [CmdletBinding()]
    param()
    try {
        $mm = Get-MMAgent -ErrorAction SilentlyContinue
        if ($null -ne $mm) { return [bool]$mm.MemoryCompression }
        return $null
    } catch {
        return $null
    }
}

function Get-PagefileInfo {
    [CmdletBinding()]
    param()
    try {
        $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
        $usage = @(Get-CimInstance -ClassName Win32_PageFileUsage -ErrorAction SilentlyContinue)
        $allocatedMb = 0
        $currentMb = 0
        foreach ($u in $usage) {
            $allocatedMb += [int]$u.AllocatedBaseSize
            $currentMb += [int]$u.CurrentUsage
        }
        return [PSCustomObject]@{
            AutoManaged = if ($null -ne $cs) { [bool]$cs.AutomaticManagedPagefile } else { $true }
            AllocatedMb = $allocatedMb
            CurrentMb   = $currentMb
        }
    } catch {
        return [PSCustomObject]@{
            AutoManaged = $true
            AllocatedMb = 0
            CurrentMb   = 0
        }
    }
}

function Get-MemoryRegulatorStatus {
    [CmdletBinding()]
    param(
        [int]$ThresholdMb
    )

    $snap = Get-MemorySnapshot -TopCount 8
    $compression = Get-MemoryCompressionEnabled
    $pagefile = Get-PagefileInfo
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    $taskActive = ($null -ne $task -and $task.State -ne 'Disabled')
    $hookExists = Test-Path -Path $PreGameHookPath
    $isAdmin = Test-IsAdministrator

    $pressure = 'Healthy'
    if ($snap.UsedPct -ge 85 -or $snap.FreeMb -lt 1800) {
        $pressure = 'High'
    } elseif ($snap.UsedPct -ge 72 -or $snap.FreeMb -lt $ThresholdMb) {
        $pressure = 'Elevated'
    }

    $checks = @(
        [PSCustomObject]@{
            Id     = 'ram-headroom'
            Label  = 'Available RAM Headroom'
            Passed = ($snap.FreeMb -ge $ThresholdMb)
            Detail = "$($snap.FreeGb) GB free ($($snap.UsedPct)% used, threshold $([math]::Round($ThresholdMb / 1024, 1)) GB)"
        }
        [PSCustomObject]@{
            Id     = 'memory-compression'
            Label  = 'Windows Memory Compression'
            Passed = ($compression -eq $true)
            Detail = if ($compression -eq $true) { 'Enabled (optimal for 16 GB handheld)' } elseif ($compression -eq $false) { 'Disabled (enable via Install)' } else { 'Unavailable (requires Admin)' }
        }
        [PSCustomObject]@{
            Id     = 'pagefile'
            Label  = 'Pagefile Safety Cushion'
            Passed = ($pagefile.AutoManaged -or $pagefile.AllocatedMb -ge 8192)
            Detail = if ($pagefile.AutoManaged) { "System Managed ($($pagefile.AllocatedMb) MB allocated)" } else { "Manual ($($pagefile.AllocatedMb) MB allocated)" }
        }
        [PSCustomObject]@{
            Id     = 'auto-regulator-task'
            Label  = 'Auto Regulator Task (5m)'
            Passed = $taskActive
            Detail = if ($taskActive) { "Active ($TaskName)" } else { 'Not installed yet' }
        }
        [PSCustomObject]@{
            Id     = 'pregame-hook'
            Label  = 'Playnite Pre-Game RAM Hook'
            Passed = $hookExists
            Detail = if ($hookExists) { "Ready ($PreGameHookPath)" } else { 'Not generated yet' }
        }
    )

    return [PSCustomObject]@{
        Hostname            = $env:COMPUTERNAME
        Timestamp           = (Get-Date).ToString('o')
        IsAdmin             = $isAdmin
        Pressure            = $pressure
        ThresholdFreeMb     = $ThresholdMb
        Memory              = $snap
        MemoryCompression   = $compression
        Pagefile            = $pagefile
        RegulatorTaskActive = $taskActive
        PreGameHookReady    = $hookExists
        Checks              = $checks
    }
}

function Invoke-AllyMemoryTrim {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [switch]$AggressiveMode,
        [int]$MinMb = 45
    )

    Initialize-NativeMemoryHelper

    $before = Get-MemorySnapshot -TopCount 5
    $isAdmin = Test-IsAdministrator

    # Never touch core Windows, AMD GPU, Xbox Gaming Services, G-Helper, Playnite, Streaming, or Sync
    $protectedNames = @(
        'System', 'Idle', 'Registry', 'smss', 'csrss', 'wininit', 'services', 'lsass',
        'svchost', 'dwm', 'Memory Compression', 'explorer', 'audiodg', 'fontdrvhost',
        'sihost', 'ctfmon', 'conhost', 'sshd', 'powershell', 'pwsh', 'node',
        'GHelper', 'Playnite.FullscreenApp', 'Playnite.DesktopApp',
        'sunshine', 'Moonlight', 'syncthing', 'Tailscale', 'tailscaled',
        'GamingServices', 'GamingServicesNet', 'XboxPcApp', 'GameBar', 'GameBarFTServer',
        'RadeonSoftware', 'AMDRSServ', 'atiesrxx', 'atieclxx', 'NVDisplay.Container',
        'steam', 'steamservice', 'EpicGamesLauncher', 'RetroArch', 'Dolphin', 'RMG'
    )

    $protectedSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($name in $protectedNames) {
        [void]$protectedSet.Add($name)
    }

    $trimmedCount = 0
    $closedHelpers = New-Object System.Collections.Generic.List[string]
    $currentPid = $PID

    if ($AggressiveMode) {
        $disposableHelpers = @('Widgets', 'WidgetService', 'PhoneExperienceHost', 'Copilot', 'Microsoft.SharePoint')
        foreach ($helper in $disposableHelpers) {
            $procs = @(Get-Process -Name $helper -ErrorAction SilentlyContinue)
            foreach ($p in $procs) {
                if ($PSCmdlet.ShouldProcess("$($p.ProcessName) (PID $($p.Id))", 'Stop idle helper process')) {
                    try {
                        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
                        $closedHelpers.Add($p.ProcessName)
                    } catch {
                        # Ignore protected process errors
                    }
                }
            }
        }
    }

    $minBytes = [int64]$MinMb * 1MB
    $candidates = @(
        Get-Process -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Id -ne $currentPid -and
                $_.WorkingSet64 -ge $minBytes -and
                -not $protectedSet.Contains($_.ProcessName)
            }
    )

    foreach ($proc in $candidates) {
        # Skip active fullscreen foreground game-like processes (high CPU / active window with >1.5 GB RAM)
        if (-not $AggressiveMode -and $proc.MainWindowHandle -ne [IntPtr]::Zero -and $proc.WorkingSet64 -ge 1536MB) {
            continue
        }
        try {
            $handle = $proc.Handle
            if ($handle -ne [IntPtr]::Zero) {
                if ([AllyMemoryNative]::EmptyWorkingSet($handle)) {
                    $trimmedCount++
                }
            }
        } catch {
            # Access denied on protected/system processes is expected
        }
    }

    $standbyPurged = $false
    if ($isAdmin) {
        try {
            $standbyPurged = [AllyMemoryNative]::PurgeStandbyList()
        } catch {
            $standbyPurged = $false
        }
    }

    Start-Sleep -Milliseconds 350
    $after = Get-MemorySnapshot -TopCount 5
    $reclaimedMb = [math]::Max(0, $before.UsedMb - $after.UsedMb)

    return [PSCustomObject]@{
        Hostname         = $env:COMPUTERNAME
        Timestamp        = (Get-Date).ToString('o')
        IsAdmin          = $isAdmin
        Aggressive       = [bool]$AggressiveMode
        TrimmedProcesses = $trimmedCount
        ClosedHelpers    = @($closedHelpers | Select-Object -Unique)
        StandbyPurged    = $standbyPurged
        BeforeUsedMb     = $before.UsedMb
        AfterUsedMb      = $after.UsedMb
        ReclaimedMb      = $reclaimedMb
        BeforeUsedGb     = $before.UsedGb
        AfterUsedGb      = $after.UsedGb
        FreeGb           = $after.FreeGb
        TotalGb          = $after.TotalGb
        UsedPct          = $after.UsedPct
        StandbyAfterMb   = $after.StandbyMb
    }
}

function Install-MemoryRegulatorSuite {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [int]$ThresholdMb,
        [int]$Minutes
    )

    if (-not (Test-IsAdministrator)) {
        throw 'Installation requires Administrator privileges. Right-click RUN-MEMORY-REGULATOR-ON-ALLY.bat or run elevated.'
    }

    if (-not (Test-Path -Path 'C:\Tools')) {
        New-Item -Path 'C:\Tools' -ItemType Directory -Force | Out-Null
    }

    $currentPath = $MyInvocation.PSCommandPath
    if (-not $currentPath) { $currentPath = $PSCommandPath }
    if ($currentPath -and ($currentPath -ne $InstalledScriptPath) -and (Test-Path -Path $currentPath)) {
        if ($PSCmdlet.ShouldProcess($InstalledScriptPath, 'Copy 12-Regulate-AllyMemory.ps1')) {
            Copy-Item -Path $currentPath -Destination $InstalledScriptPath -Force
        }
    }

    # 1. Ensure Windows Memory Compression is enabled (critical for 16 GB handhelds)
    try {
        $mm = Get-MMAgent -ErrorAction SilentlyContinue
        if ($null -ne $mm -and -not $mm.MemoryCompression) {
            if ($PSCmdlet.ShouldProcess('MMAgent', 'Enable MemoryCompression')) {
                Enable-MMAgent -MemoryCompression
            }
        }
    } catch {
        Write-Warning "Could not verify/enable MemoryCompression: $($_.Exception.Message)"
    }

    # 2. Generate Playnite Pre-Game RAM Reclaim Hook
    $hookContent = @"
<#
.SYNOPSIS
    Playnite Pre-Game Hook: Reclaims idle RAM and Windows Standby cache before launching a game.
    Wire in Playnite: Settings -> Scripts -> "Execute before starting a game":
      powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\Tools\Trim-AllyMemoryBeforeGame.ps1"
#>
`$ErrorActionPreference = 'SilentlyContinue'
if (Test-Path -Path '$InstalledScriptPath') {
    & '$InstalledScriptPath' -TrimNow -ThresholdFreeMb $ThresholdMb | Out-Null
}
"@
    if ($PSCmdlet.ShouldProcess($PreGameHookPath, 'Write Playnite Pre-Game RAM Hook')) {
        Set-Content -Path $PreGameHookPath -Value $hookContent -Encoding utf8
    }

    # 3. Register low-overhead Scheduled Task (runs every N min, trims ONLY if free RAM < threshold)
    if ($PSCmdlet.ShouldProcess($TaskName, "Register Scheduled Task (every $Minutes min, threshold $ThresholdMb MB)")) {
        $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        if ($null -ne $existing) {
            Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        }

        $actionArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$InstalledScriptPath`" -TrimNow -IfBelowThreshold -ThresholdFreeMb $ThresholdMb"
        $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $actionArgs
        $triggerLogon = New-ScheduledTaskTrigger -AtLogOn
        $triggerRepeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes $Minutes)
        $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
        $settings = New-ScheduledTaskSettingsSet `
            -AllowStartIfOnBatteries `
            -DontStopIfGoingOnBatteries `
            -StartWhenAvailable `
            -ExecutionTimeLimit (New-TimeSpan -Minutes 2) `
            -MultipleInstances IgnoreNew

        Register-ScheduledTask `
            -TaskName $TaskName `
            -Action $action `
            -Trigger @($triggerLogon, $triggerRepeat) `
            -Principal $principal `
            -Settings $settings `
            -Description "ROG Ally Phase 12 Memory Regulator: trims working sets and standby cache when free RAM drops below $ThresholdMb MB." | Out-Null
    }
}

function Uninstall-MemoryRegulatorSuite {
    [CmdletBinding(SupportsShouldProcess)]
    param()
    if (-not (Test-IsAdministrator)) {
        throw 'Uninstall requires Administrator privileges.'
    }
    $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($null -ne $existing) {
        if ($PSCmdlet.ShouldProcess($TaskName, 'Unregister Scheduled Task')) {
            Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        }
    }
}

# --- MAIN ENTRYPOINT ---
if ($StatusOnly) {
    $status = Get-MemoryRegulatorStatus -ThresholdMb $ThresholdFreeMb
    if ($Json) {
        $status | ConvertTo-Json -Depth 6 -Compress
    } else {
        Write-Host "=== ROG ALLY MEMORY REGULATOR STATUS ($($status.Hostname)) ===" -ForegroundColor Cyan
        Write-Host ("RAM: {0} / {1} GB ({2}% used, {3} GB free) | Pressure: {4}" -f $status.Memory.UsedGb, $status.Memory.TotalGb, $status.Memory.UsedPct, $status.Memory.FreeGb, $status.Pressure) -ForegroundColor Yellow
        foreach ($c in $status.Checks) {
            $mark = if ($c.Passed) { '[PASS]' } else { '[WARN]' }
            $color = if ($c.Passed) { 'Green' } else { 'Yellow' }
            Write-Host ("  {0} {1}: {2}" -f $mark, $c.Label, $c.Detail) -ForegroundColor $color
        }
    }
    exit 0
}

if ($Uninstall) {
    Uninstall-MemoryRegulatorSuite
    if ($Json) {
        [PSCustomObject]@{ Ok = $true; Action = 'Uninstalled'; TaskName = $TaskName } | ConvertTo-Json -Compress
    } else {
        Write-Host "[+] Uninstalled Scheduled Task '$TaskName'." -ForegroundColor Green
    }
    exit 0
}

if ($TrimNow) {
    if ($IfBelowThreshold) {
        $snap = Get-MemorySnapshot -TopCount 3
        if ($snap.FreeMb -ge $ThresholdFreeMb) {
            if ($Json) {
                [PSCustomObject]@{
                    Skipped         = $true
                    Reason          = "Free RAM ($($snap.FreeMb) MB) >= threshold ($ThresholdFreeMb MB)"
                    FreeGb          = $snap.FreeGb
                    UsedPct         = $snap.UsedPct
                } | ConvertTo-Json -Compress
            }
            exit 0
        }
    }

    $trimResult = Invoke-AllyMemoryTrim -AggressiveMode:$Aggressive -MinMb $MinWorkingSetMb
    if ($Json) {
        $trimResult | ConvertTo-Json -Depth 5 -Compress
    } else {
        Write-Host ("[+] Memory Regulated on {0}: Reclaimed {1} MB ({2} GB -> {3} GB used, {4} GB free)" -f $trimResult.Hostname, $trimResult.ReclaimedMb, $trimResult.BeforeUsedGb, $trimResult.AfterUsedGb, $trimResult.FreeGb) -ForegroundColor Green
        Write-Host ("    Trimmed Processes: {0} | Standby Purged: {1}" -f $trimResult.TrimmedProcesses, $trimResult.StandbyPurged) -ForegroundColor Cyan
    }
    exit 0
}

# Default action (or -Install): Install Scheduled Task + Playnite Hook + Memory Compression + Trim Now
Install-MemoryRegulatorSuite -ThresholdMb $ThresholdFreeMb -Minutes $IntervalMinutes
$trim = Invoke-AllyMemoryTrim -AggressiveMode:$Aggressive -MinMb $MinWorkingSetMb
$finalStatus = Get-MemoryRegulatorStatus -ThresholdMb $ThresholdFreeMb

if ($Json) {
    [PSCustomObject]@{
        Ok      = $true
        Action  = 'Installed'
        Trim    = $trim
        Status  = $finalStatus
    } | ConvertTo-Json -Depth 6 -Compress
} else {
    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host '  PHASE 12: ROG ALLY MEMORY REGULATOR INSTALLED' -ForegroundColor Cyan
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host "[+] Scheduled Task  : $TaskName (every $IntervalMinutes min, triggers below $ThresholdFreeMb MB free)" -ForegroundColor Green
    Write-Host "[+] Playnite Hook   : $PreGameHookPath" -ForegroundColor Green
    Write-Host ("[+] Initial Reclaim : {0} MB reclaimed ({1} GB -> {2} GB used, {3} GB free)" -f $trim.ReclaimedMb, $trim.BeforeUsedGb, $trim.AfterUsedGb, $trim.FreeGb) -ForegroundColor Green
    Write-Host ("    Standby Purged  : {0} | Trimmed Processes: {1}" -f $trim.StandbyPurged, $trim.TrimmedProcesses) -ForegroundColor Cyan
    Write-Host ''
    Write-Host 'Tip: In Playnite -> Settings -> Scripts -> "Execute before starting a game":' -ForegroundColor Yellow
    Write-Host "     powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PreGameHookPath`"" -ForegroundColor Gray
}
