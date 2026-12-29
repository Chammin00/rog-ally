<#
.SYNOPSIS
    Phase 11: 5-Star ROG Ally Polish, Auto AC/Battery Profile Switcher,
    Windows Update Driver Lock, Post-Game Save-Sync Hook, Config Snapshot & Health Audit.

.DESCRIPTION
    Elevates an ASUS ROG Ally (Chamasus) to a 5-star console-like handheld:
      1. Locks Windows Update from silently overwriting the AMD Z1 Extreme GPU driver
         (ExcludeWUDriversInQualityUpdate = 1).
      2. Tunes instant-resume reliability: disables spurious RTC wake timers on battery
         and AC, sets Power Button to Hibernate on battery, and sets 15-min HibernateAfter
         on battery so sleep never drains in a case.
      3. Installs an automatic AC / Battery power-event watcher (Scheduled Task
         'ROG-Ally-AutoPowerProfile' on Kernel-Power Event 105) that switches between
         DockedMax (plugged in) and Default (unplugged) using 07-Tune-AllyHardwareAndPower.ps1.
      4. Creates C:\Tools\Sync-PlayniteSaveAfterExit.ps1 so Playnite automatically triggers
         a fast Ludusavi backup to C:\Sync\GameSaves whenever a game exits.
      5. Snapshots G-Helper, Playnite, Syncthing, and ally-hardware-config.json into
         C:\Sync\Ally-Backup\<COMPUTERNAME>\latest for 15-minute disaster recovery.
      6. Provides a live -StatusOnly -Json 5-Star Health Audit consumed by Command Center.

.EXAMPLE
    .\11-FiveStar-AllyPolish.ps1 -StatusOnly -Json
    Returns the live 5-Star Health Audit JSON without making changes.

.EXAMPLE
    .\11-FiveStar-AllyPolish.ps1
    Applies all 5-Star polish upgrades, installs the Auto AC/Battery watcher, and backs up configs.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$StatusOnly,
    [switch]$Json,
    [switch]$BackupOnly,
    [switch]$SkipAutoPowerTask,
    [ValidateSet('Default', 'BatterySaver')]
    [string]$BatteryPreset = 'Default',
    [ValidateSet('DockedMax', 'Default')]
    [string]$AcPreset = 'DockedMax',
    [string]$BackupRoot = 'C:\Sync\Ally-Backup'
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

function Test-IsAdministrator {
    [CmdletBinding()]
    param()
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-DriverUpdateLockState {
    [CmdletBinding()]
    param()
    $regPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    $prop = Get-ItemProperty -Path $regPath -Name 'ExcludeWUDriversInQualityUpdate' -ErrorAction SilentlyContinue
    if ($null -eq $prop) { return $false }
    return ([int]$prop.ExcludeWUDriversInQualityUpdate -eq 1)
}

function Get-WakeTimersDisabledState {
    [CmdletBinding()]
    param()
    try {
        $out = (& powercfg /query SCHEME_CURRENT SUB_SLEEP RTCWAKE 2>$null) -join "`n"
        if ($out -match 'Current DC Power Setting Index:\s*0x00000000') {
            return $true
        }
        return $false
    } catch {
        return $false
    }
}

function Get-GHelperChargeLimit {
    [CmdletBinding()]
    param()
    $cfgPath = Join-Path $env:APPDATA 'GHelper\config.json'
    if (-not (Test-Path -Path $cfgPath)) { return $null }
    try {
        $cfg = Get-Content -Path $cfgPath -Raw -Encoding utf8 | ConvertFrom-Json
        if ($null -ne $cfg.charge_limit) { return [int]$cfg.charge_limit }
        return $null
    } catch {
        return $null
    }
}

function Get-DetectedVramGb {
    [CmdletBinding()]
    param()
    try {
        $gpu = Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match 'AMD|Radeon|780M|Z1' } |
            Select-Object -First 1
        if ($null -ne $gpu -and $gpu.AdapterRAM -gt 0) {
            return [math]::Round(($gpu.AdapterRAM / 1GB), 1)
        }
        $anyGpu = Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue |
            Sort-Object -Property AdapterRAM -Descending |
            Select-Object -First 1
        if ($null -ne $anyGpu -and $anyGpu.AdapterRAM -gt 0) {
            return [math]::Round(($anyGpu.AdapterRAM / 1GB), 1)
        }
        return $null
    } catch {
        return $null
    }
}

function Get-AutoPowerTaskInstalled {
    [CmdletBinding()]
    param()
    try {
        $task = Get-ScheduledTask -TaskName 'ROG-Ally-AutoPowerProfile' -ErrorAction SilentlyContinue
        return ($null -ne $task -and $task.State -ne 'Disabled')
    } catch {
        return $false
    }
}

function Get-LatestBackupAgeHours {
    [CmdletBinding()]
    param([string]$RootPath)
    $manifest = Join-Path $RootPath "$env:COMPUTERNAME\latest\backup-manifest.json"
    if (-not (Test-Path -Path $manifest)) { return $null }
    try {
        $item = Get-Item -Path $manifest
        return [math]::Round(((Get-Date) - $item.LastWriteTime).TotalHours, 1)
    } catch {
        return $null
    }
}

function Get-FiveStarAudit {
    [CmdletBinding()]
    param([string]$RootPath)

    $driverLock = Get-DriverUpdateLockState
    $wakeTimersOff = Get-WakeTimersDisabledState
    $autoPowerTask = Get-AutoPowerTaskInstalled
    $chargeLimit = Get-GHelperChargeLimit
    $vramGb = Get-DetectedVramGb
    $sshSvc = Get-Service -Name 'sshd' -ErrorAction SilentlyContinue
    $sshRunning = ($null -ne $sshSvc -and $sshSvc.Status -eq 'Running')
    $syncthingProc = Get-Process -Name 'syncthing' -ErrorAction SilentlyContinue
    $syncthingOk = ($null -ne $syncthingProc) -or (Test-Path -Path 'C:\Sync')
    $ludusaviCmd = Get-Command -Name 'ludusavi' -ErrorAction SilentlyContinue
    $saveHookPath = 'C:\Tools\Sync-PlayniteSaveAfterExit.ps1'
    $saveHookReady = Test-Path -Path $saveHookPath
    $playniteFound = @(
        (Join-Path $env:LOCALAPPDATA 'Playnite\Playnite.FullscreenApp.exe'),
        'C:\Program Files\Playnite\Playnite.FullscreenApp.exe',
        'C:\Program Files (x86)\Playnite\Playnite.FullscreenApp.exe'
    ) | Where-Object { Test-Path -Path $_ } | Select-Object -First 1
    $backupAge = Get-LatestBackupAgeHours -RootPath $RootPath
    $backupFresh = ($null -ne $backupAge -and $backupAge -le 168)

    $checks = @(
        [PSCustomObject]@{
            Id     = 'driver-lock'
            Label  = 'AMD Driver Update Lock'
            Passed = $driverLock
            Detail = if ($driverLock) { 'Locked (WU cannot overwrite GPU driver)' } else { 'Unlocked (Windows Update can overwrite driver)' }
        }
        [PSCustomObject]@{
            Id     = 'wake-timers'
            Label  = 'Instant-Resume Wake Timers'
            Passed = $wakeTimersOff
            Detail = if ($wakeTimersOff) { 'Disabled on battery (case-safe)' } else { 'Enabled (can wake in case)' }
        }
        [PSCustomObject]@{
            Id     = 'auto-power'
            Label  = 'Auto AC / Battery Switcher'
            Passed = $autoPowerTask
            Detail = if ($autoPowerTask) { 'Scheduled Task active (Kernel-Power 105)' } else { 'Not installed yet' }
        }
        [PSCustomObject]@{
            Id     = 'battery-cap'
            Label  = 'G-Helper 80% Battery Cap'
            Passed = ($null -ne $chargeLimit -and $chargeLimit -le 85 -and $chargeLimit -ge 60)
            Detail = if ($null -ne $chargeLimit) { "Configured at $chargeLimit%" } else { 'G-Helper config not detected' }
        }
        [PSCustomObject]@{
            Id     = 'save-hook'
            Label  = 'Post-Game Ludusavi Save Hook'
            Passed = $saveHookReady
            Detail = if ($saveHookReady) { "Ready ($saveHookPath)" } else { 'Not generated yet' }
        }
        [PSCustomObject]@{
            Id     = 'playnite'
            Label  = 'Playnite Fullscreen Launcher'
            Passed = ($null -ne $playniteFound)
            Detail = if ($null -ne $playniteFound) { 'Installed' } else { 'Not installed' }
        }
        [PSCustomObject]@{
            Id     = 'ssh-remote'
            Label  = 'OpenSSH Remote Control'
            Passed = $sshRunning
            Detail = if ($sshRunning) { 'sshd Running' } else { 'sshd Stopped / Not Installed' }
        }
        [PSCustomObject]@{
            Id     = 'sync-stack'
            Label  = 'Tri-Device Sync & Ludusavi'
            Passed = ($syncthingOk -and ($null -ne $ludusaviCmd))
            Detail = ('C:\Sync=' + $syncthingOk + ' | Ludusavi=' + ($null -ne $ludusaviCmd))
        }
        [PSCustomObject]@{
            Id     = 'config-backup'
            Label  = 'Disaster Recovery Snapshot'
            Passed = $backupFresh
            Detail = if ($null -ne $backupAge) { "Last snapshot ${backupAge}h ago" } else { 'No snapshot in C:\Sync\Ally-Backup yet' }
        }
    )

    $passedCount = @($checks | Where-Object { $_.Passed }).Count
    $totalCount = @($checks).Count
    $stars = if ($totalCount -gt 0) { [math]::Round(($passedCount / $totalCount) * 5.0, 1) } else { 0.0 }

    return [PSCustomObject]@{
        Hostname      = $env:COMPUTERNAME
        Timestamp     = (Get-Date).ToString('o')
        PassedCount   = $passedCount
        TotalCount    = $totalCount
        StarRating    = $stars
        DetectedVramGb = $vramGb
        Checks        = $checks
    }
}

function Invoke-ConfigSnapshot {
    [CmdletBinding(SupportsShouldProcess)]
    param([string]$RootPath)

    $destDir = Join-Path $RootPath "$env:COMPUTERNAME\latest"
    if ($PSCmdlet.ShouldProcess($destDir, 'Snapshot ROG Ally / Host configs')) {
        if (-not (Test-Path -Path $destDir)) {
            New-Item -Path $destDir -ItemType Directory -Force | Out-Null
        }

        $sources = @(
            @{ Name = 'ghelper-config.json';   Path = (Join-Path $env:APPDATA 'GHelper\config.json') }
            @{ Name = 'syncthing-config.xml';  Path = (Join-Path $env:LOCALAPPDATA 'Syncthing\config.xml') }
            @{ Name = 'ally-hardware-config.json'; Path = 'C:\Tools\ally-hardware-config.json' }
            @{ Name = 'ally-hardware-config-repo.json'; Path = (Join-Path $ScriptDir 'ally-hardware-config.json') }
            @{ Name = 'sunshine-apps.json';    Path = 'C:\Program Files\Sunshine\config\apps.json' }
            @{ Name = 'sunshine.conf';         Path = 'C:\Program Files\Sunshine\config\sunshine.conf' }
            @{ Name = 'playnite-config.json';  Path = (Join-Path $env:APPDATA 'Playnite\config.json') }
        )

        $copied = @()
        foreach ($src in $sources) {
            if (Test-Path -Path $src.Path) {
                $target = Join-Path $destDir $src.Name
                Copy-Item -Path $src.Path -Destination $target -Force -ErrorAction SilentlyContinue
                $copied += $src.Name
            }
        }

        $manifestObj = [PSCustomObject]@{
            Hostname  = $env:COMPUTERNAME
            Timestamp = (Get-Date).ToString('o')
            Files     = $copied
        }
        $manifestPath = Join-Path $destDir 'backup-manifest.json'
        $manifestObj | ConvertTo-Json -Depth 4 | Set-Content -Path $manifestPath -Encoding utf8
        return $manifestObj
    }
}

# --- STATUS ONLY MODE ---
if ($StatusOnly) {
    $audit = Get-FiveStarAudit -RootPath $BackupRoot
    if ($Json) {
        $audit | ConvertTo-Json -Depth 5
    } else {
        Write-Host ''
        Write-Host "========= 5-STAR ALLY HEALTH AUDIT ($($audit.Hostname)) =========" -ForegroundColor Cyan
        Write-Host ("  Rating: $($audit.StarRating) / 5.0 Stars ($($audit.PassedCount)/$($audit.TotalCount) checks passed)") -ForegroundColor $(if ($audit.StarRating -ge 4.5) { 'Green' } else { 'Yellow' })
        foreach ($c in $audit.Checks) {
            $mark = if ($c.Passed) { '[PASS]' } else { '[TODO]' }
            $color = if ($c.Passed) { 'Green' } else { 'Yellow' }
            Write-Host ("  $mark $($c.Label): $($c.Detail)") -ForegroundColor $color
        }
        Write-Host '============================================================' -ForegroundColor Cyan
    }
    return
}

# --- BACKUP ONLY MODE (No Admin Required) ---
if ($BackupOnly) {
    $snap = Invoke-ConfigSnapshot -RootPath $BackupRoot
    if ($Json) {
        $snap | ConvertTo-Json -Depth 4
    } else {
        Write-Host "[+] Snapshot saved for $($snap.Hostname): $(@($snap.Files).Count) config file(s) copied to $BackupRoot\$($snap.Hostname)\latest" -ForegroundColor Green
    }
    return
}

# --- FULL APPLY MODE (Requires Administrator) ---
if (-not (Test-IsAdministrator)) {
    throw 'Please run Phase 11 as Administrator (or double-click RUN-FIVESTAR-ALLY-ON-ALLY.bat).'
}

Write-Host '===============================================================' -ForegroundColor Cyan
Write-Host '  PHASE 11: 5-STAR ROG ALLY POLISH & SELF-HEALING UPGRADE' -ForegroundColor Cyan
Write-Host '===============================================================' -ForegroundColor Cyan

# 1. Lock Windows Update from overwriting AMD Z1 Extreme GPU drivers
$wuPolicyPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
if ($PSCmdlet.ShouldProcess($wuPolicyPath, 'Set ExcludeWUDriversInQualityUpdate = 1')) {
    if (-not (Test-Path -Path $wuPolicyPath)) {
        New-Item -Path $wuPolicyPath -Force | Out-Null
    }
    New-ItemProperty -Path $wuPolicyPath -Name 'ExcludeWUDriversInQualityUpdate' -Value 1 -PropertyType DWord -Force | Out-Null
    Write-Host '[+] Locked AMD GPU drivers from Windows Update overwrites.' -ForegroundColor Green
}

# 2. Instant-Resume & Case-Safe Power Tuning
if ($PSCmdlet.ShouldProcess('Active Power Plan', 'Disable wake timers and set case-safe hibernate')) {
    & powercfg /setdcvalueindex SCHEME_CURRENT SUB_SLEEP RTCWAKE 0 2>$null
    & powercfg /setacvalueindex SCHEME_CURRENT SUB_SLEEP RTCWAKE 0 2>$null
    # Power button -> Hibernate (2) on battery
    & powercfg /setdcvalueindex SCHEME_CURRENT SUB_BUTTONS PBUTTONACTION 2 2>$null
    # Auto-Hibernate after 15 minutes (900s) idle on battery
    & powercfg /setdcvalueindex SCHEME_CURRENT SUB_SLEEP HIBERNATEIDLE 900 2>$null
    & powercfg /setactive SCHEME_CURRENT 2>$null
    Write-Host '[+] Disabled RTC wake timers and tuned battery Hibernate (Power button + 15m idle).' -ForegroundColor Green
}

# 3. Ensure C:\Tools exists and install Post-Game Ludusavi Save-Sync Hook
$toolsDir = 'C:\Tools'
if (-not (Test-Path -Path $toolsDir)) {
    New-Item -Path $toolsDir -ItemType Directory -Force | Out-Null
}

$saveHookPath = Join-Path $toolsDir 'Sync-PlayniteSaveAfterExit.ps1'
$saveHookContent = @'
<#
.SYNOPSIS
    Playnite Post-Game Exit Hook: Triggers a fast Ludusavi backup to C:\Sync\GameSaves
    so Syncthing immediately propagates fresh saves across champc, ROG Ally, and Z Fold 6.
#>
param(
    [string]$GameName = ''
)
$ErrorActionPreference = 'SilentlyContinue'
$saveRoot = 'C:\Sync\GameSaves'
if (-not (Test-Path -Path $saveRoot)) {
    New-Item -Path $saveRoot -ItemType Directory -Force | Out-Null
}
$ludusavi = Get-Command -Name 'ludusavi' -ErrorAction SilentlyContinue
if ($null -eq $ludusavi) {
    exit 0
}
if ($GameName) {
    & $ludusavi.Source backup --force --path $saveRoot $GameName | Out-Null
} else {
    & $ludusavi.Source backup --force --path $saveRoot | Out-Null
}
'@

if ($PSCmdlet.ShouldProcess($saveHookPath, 'Write Playnite post-game Ludusavi save-sync hook')) {
    Set-Content -Path $saveHookPath -Value $saveHookContent -Encoding utf8
    Write-Host "[+] Installed Playnite post-game save-sync hook: $saveHookPath" -ForegroundColor Green
    Write-Host '    Tip: In Playnite -> Settings -> Scripts -> "Execute after exiting a game", add:' -ForegroundColor Gray
    Write-Host '    powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "C:\Tools\Sync-PlayniteSaveAfterExit.ps1" -GameName "$($game.Name)"' -ForegroundColor Gray
}

# 4. Install Auto AC / Battery Profile Switcher (Kernel-Power Event 105)
if (-not $SkipAutoPowerTask) {
    $switcherPath = Join-Path $toolsDir 'Auto-Switch-AllyPowerProfile.ps1'
    $switcherContent = @"
<#
.SYNOPSIS
    Automatically switches ROG Ally hardware preset when AC power is plugged or unplugged.
#>
`$ErrorActionPreference = 'SilentlyContinue'
`$tuningScript = 'C:\Tools\07-Tune-AllyHardwareAndPower.ps1'
`$configPath   = 'C:\Tools\ally-hardware-config.json'
if (-not (Test-Path -Path `$tuningScript) -or -not (Test-Path -Path `$configPath)) {
    exit 0
}
`$battery = Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
if (`$null -eq `$battery) {
    exit 0
}
# BatteryStatus 2 = AC Power Connected
`$isAc = (`$battery.BatteryStatus -eq 2)
`$preset = if (`$isAc) { '$AcPreset' } else { '$BatteryPreset' }
& powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `$tuningScript -ConfigPath `$configPath -Preset `$preset
"@

    if ($PSCmdlet.ShouldProcess('ROG-Ally-AutoPowerProfile', 'Install Kernel-Power Event 105 Scheduled Task')) {
        Set-Content -Path $switcherPath -Value $switcherContent -Encoding utf8

        $taskXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.3" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>Automatically switches ROG Ally G-Helper/Display preset between $AcPreset (AC) and $BatteryPreset (Battery) on power source change.</Description>
  </RegistrationInfo>
  <Triggers>
    <EventTrigger>
      <Enabled>true</Enabled>
      <Subscription>&lt;QueryList&gt;&lt;Query Id="0" Path="System"&gt;&lt;Select Path="System"&gt;*[System[Provider[@Name='Microsoft-Windows-Kernel-Power'] and EventID=105]]&lt;/Select&gt;&lt;/Query&gt;&lt;/QueryList&gt;</Subscription>
    </EventTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>false</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <ExecutionTimeLimit>PT2M</ExecutionTimeLimit>
    <Enabled>true</Enabled>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "$switcherPath"</Arguments>
    </Exec>
  </Actions>
</Task>
"@
        Register-ScheduledTask -TaskName 'ROG-Ally-AutoPowerProfile' -Xml $taskXml -Force | Out-Null
        Write-Host "[+] Installed Auto AC/Battery switcher task (AC=$AcPreset, Battery=$BatteryPreset)." -ForegroundColor Green
    }
}

# 5. Snapshot configs for 15-minute disaster recovery
$snap = Invoke-ConfigSnapshot -RootPath $BackupRoot
if ($null -ne $snap) {
    Write-Host "[+] Disaster recovery snapshot saved: $(@($snap.Files).Count) file(s) -> $BackupRoot\$($snap.Hostname)\latest" -ForegroundColor Green
}

# 6. Print final 5-Star Audit summary
$finalAudit = Get-FiveStarAudit -RootPath $BackupRoot
Write-Host ''
Write-Host ("[*] Final 5-Star Score ($($finalAudit.Hostname)): $($finalAudit.StarRating) / 5.0 Stars ($($finalAudit.PassedCount)/$($finalAudit.TotalCount))") -ForegroundColor Cyan
foreach ($c in $finalAudit.Checks) {
    $mark = if ($c.Passed) { '[PASS]' } else { '[TODO]' }
    $color = if ($c.Passed) { 'Green' } else { 'Yellow' }
    Write-Host ("    $mark $($c.Label): $($c.Detail)") -ForegroundColor $color
}
