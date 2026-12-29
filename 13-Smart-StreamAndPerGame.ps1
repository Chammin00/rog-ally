<#
.SYNOPSIS
    Phase 13: Smart Wake-on-LAN Moonlight Streamer, Per-Game Playnite Auto-TDP,
    Live ROG Ally Telemetry Probe, and Weekly Self-Healing Config Backup.

.DESCRIPTION
    Installs the next-level 5-Star ecosystem tooling onto the ROG Ally (C:\Tools):
      1. C:\Tools\Start-SmartMoonlightStream.ps1 + Desktop shortcuts:
         - Probes champc on LAN first; if asleep, sends UDP Wake-on-LAN magic packet
           and waits for Sunshine/DuoStream to wake up.
         - Automatically falls back to champc's Tailscale IP when away from home.
         - Switches the Ally to StreamingUltra (8-10W @ 120Hz VRR) when on battery
           so RTX 4080 streaming achieves 3.5h+ battery life.
         - Launches Moonlight directly into Playnite Fullscreen or Duo Split-Session.
      2. C:\Tools\Invoke-PlayniteGameProfile.ps1:
         - Reads C:\Tools\ally-game-profiles.json on Playnite BeforeGameStarted and
           AfterGameStopped events to apply per-game TDP/display presets automatically
           and trigger post-game Ludusavi save sync.
      3. C:\Tools\Get-AllyLiveTelemetry.ps1:
         - Fast read-only JSON probe for Command Center's Live ROG Ally Telemetry Card
           (battery %, AC state, active preset, SSD free space, RAM, CPU, active game,
           and Syncthing status).
      4. Scheduled Task 'ROG-Ally-WeeklyBackup':
         - Silently snapshots configs to C:\Sync\Ally-Backup\<HOST>\latest and runs
           Ludusavi save backup every Sunday (StartWhenAvailable enabled).

.EXAMPLE
    .\12-Smart-StreamAndPerGame.ps1
    Installs all Phase 13 scripts, shortcuts, and weekly backup task.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$SkipWeeklyTask,
    [switch]$SkipDesktopShortcuts
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

$ToolsDir = 'C:\Tools'
if (-not (Test-Path -Path $ToolsDir)) {
    New-Item -Path $ToolsDir -ItemType Directory -Force | Out-Null
}

Write-Host '===============================================================' -ForegroundColor Cyan
Write-Host '  Phase 13: SMART WoL STREAMER, PER-GAME TDP & LIVE TELEMETRY' -ForegroundColor Cyan
Write-Host '===============================================================' -ForegroundColor Cyan

# Copy config JSONs if present alongside script
foreach ($cfgName in @('stream-host-config.json', 'ally-game-profiles.json', 'ally-hardware-config.json')) {
    $src = Join-Path $ScriptDir $cfgName
    $dst = Join-Path $ToolsDir $cfgName
    if ((Test-Path -Path $src) -and ($src -ne $dst)) {
        Copy-Item -Path $src -Destination $dst -Force
        Write-Host "[+] Synced $cfgName -> $dst" -ForegroundColor Green
    }
}

# 1. Install Live Telemetry Probe (fast read-only JSON for Command Center)
$telemetryScriptPath = Join-Path $ToolsDir 'Get-AllyLiveTelemetry.ps1'
$telemetryScript = @'
$ErrorActionPreference = 'SilentlyContinue'

$bat = Get-CimInstance -ClassName Win32_Battery | Select-Object -First 1
$os  = Get-CimInstance -ClassName Win32_OperatingSystem | Select-Object -First 1
$cpu = Get-CimInstance -ClassName Win32_Processor | Select-Object -First 1
$drv = Get-CimInstance -ClassName Win32_LogicalDisk -Filter "DeviceID='C:'" | Select-Object -First 1

$presetFile = 'C:\Tools\ally-active-preset.txt'
$activePreset = if (Test-Path -Path $presetFile) { (Get-Content -Path $presetFile -Raw).Trim() } else { 'Default' }

$syncthingRunning = ($null -ne (Get-Process -Name 'syncthing' -ErrorAction SilentlyContinue))
$ghelperRunning   = ($null -ne (Get-Process -Name 'GHelper' -ErrorAction SilentlyContinue))

$gameCandidates = @(
    'Moonlight', 'Playnite.FullscreenApp', 'Dolphin', 'RMG', 'RetroArch',
    'Sonic', 'Cyberpunk2077', 'eldenring', 'TEKKEN 8', 'Hades', 'Hades2',
    'SquirrelWithAGun', 'SquirrelWithAGun-Win64-Shipping'
)
$runningProcs = Get-Process | Where-Object { $_.MainWindowTitle -and $_.ProcessName -notin @('explorer', 'TextInputHost', 'ApplicationFrameHost', 'SystemSettings', 'Taskmgr', 'powershell', 'WindowsTerminal') }
$activeGame = $null
foreach ($cand in $gameCandidates) {
    $hit = $runningProcs | Where-Object { $_.ProcessName -like "*$cand*" } | Select-Object -First 1
    if ($null -ne $hit) {
        $activeGame = if ($hit.MainWindowTitle) { $hit.MainWindowTitle } else { $hit.ProcessName }
        break
    }
}

$ramTotalGb = if ($os) { [math]::Round(($os.TotalVisibleMemorySize / 1MB), 1) } else { 0 }
$ramFreeGb  = if ($os) { [math]::Round(($os.FreePhysicalMemory / 1MB), 1) } else { 0 }
$ramUsedGb  = [math]::Round(($ramTotalGb - $ramFreeGb), 1)

$freeSsdGb  = if ($drv) { [math]::Round(($drv.FreeSpace / 1GB), 1) } else { 0 }
$totalSsdGb = if ($drv) { [math]::Round(($drv.Size / 1GB), 1) } else { 0 }

$batteryPct = if ($bat) { [int]$bat.EstimatedChargeRemaining } else { $null }
$isCharging = if ($bat) { ($bat.BatteryStatus -in @(2, 6, 7, 8, 9)) } else { $true }

[PSCustomObject]@{
    online           = $true
    hostname         = $env:COMPUTERNAME
    timestamp        = (Get-Date).ToString('o')
    batteryPct       = $batteryPct
    isCharging       = $isCharging
    powerSource      = if ($isCharging) { 'AC Power' } else { 'Battery' }
    activePreset     = $activePreset
    cpuLoadPct       = if ($cpu -and $null -ne $cpu.LoadPercentage) { [int]$cpu.LoadPercentage } else { 0 }
    ramUsedGb        = $ramUsedGb
    ramTotalGb       = $ramTotalGb
    freeSsdGb        = $freeSsdGb
    totalSsdGb       = $totalSsdGb
    syncthingRunning = $syncthingRunning
    ghelperRunning   = $ghelperRunning
    activeGame       = if ($activeGame) { $activeGame } else { 'Idle / Desktop' }
} | ConvertTo-Json -Compress
'@

if ($PSCmdlet.ShouldProcess($telemetryScriptPath, 'Write Live Telemetry Probe')) {
    Set-Content -Path $telemetryScriptPath -Value $telemetryScript -Encoding utf8
    Write-Host "[+] Installed Live Telemetry probe: $telemetryScriptPath" -ForegroundColor Green
}

# 2. Install Smart Wake-on-LAN + LAN/Tailscale Moonlight Streamer
$streamerScriptPath = Join-Path $ToolsDir 'Start-SmartMoonlightStream.ps1'
$streamerScript = @'
<#
.SYNOPSIS
    Smart Wake-on-LAN + Auto LAN/Tailscale Moonlight Stream Launcher for ROG Ally.
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = 'C:\Tools\stream-host-config.json',
    [string]$AppName = '',
    [switch]$UseDuoStream,
    [switch]$SkipStreamingPreset
)

$ErrorActionPreference = 'Continue'

function Test-TcpQuick {
    param([string]$TargetHost, [int]$Port, [int]$TimeoutMs = 900)
    if (-not $TargetHost) { return $false }
    $c = $null
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $iar = $c.BeginConnect($TargetHost, $Port, $null, $null)
        if ($iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            $c.EndConnect($iar)
            return $true
        }
        return $false
    } catch {
        return $false
    } finally {
        if ($null -ne $c) { $c.Close() }
    }
}

function Send-WakeOnLan {
    param([Parameter(Mandatory)][string]$MacAddress)
    $clean = $MacAddress -replace '[:-]', ''
    if ($clean.Length -ne 12) { return }
    $macBytes = New-Object byte[] 6
    for ($i = 0; $i -lt 6; $i++) {
        $macBytes[$i] = [Convert]::ToByte($clean.Substring($i * 2, 2), 16)
    }
    $packet = New-Object byte[] 102
    for ($i = 0; $i -lt 6; $i++) { $packet[$i] = 0xFF }
    for ($i = 1; $i -le 16; $i++) {
        [Array]::Copy($macBytes, 0, $packet, $i * 6, 6)
    }
    $udp = New-Object System.Net.Sockets.UdpClient
    try {
        $udp.EnableBroadcast = $true
        $endpoint = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Broadcast, 9)
        [void]$udp.Send($packet, $packet.Length, $endpoint)
    } finally {
        $udp.Close()
    }
}

function Find-MoonlightExe {
    $candidates = @(
        'C:\Program Files\Moonlight Game Streaming\Moonlight.exe',
        'C:\Program Files (x86)\Moonlight Game Streaming\Moonlight.exe',
        (Join-Path $env:LOCALAPPDATA 'Programs\Moonlight\Moonlight.exe')
    )
    foreach ($p in $candidates) {
        if (Test-Path -Path $p) { return $p }
    }
    $cmd = Get-Command -Name 'Moonlight.exe' -ErrorAction SilentlyContinue
    if ($null -ne $cmd) { return $cmd.Source }
    return $null
}

if (-not (Test-Path -Path $ConfigPath)) {
    Write-Host "[!] Missing $ConfigPath. Opening Moonlight directly..." -ForegroundColor Yellow
    $ml = Find-MoonlightExe
    if ($ml) { Start-Process -FilePath $ml }
    exit 0
}

$cfg = Get-Content -Path $ConfigPath -Raw -Encoding utf8 | ConvertFrom-Json
$targetPort = if ($UseDuoStream) { [int]$cfg.duoStreamPort } else { [int]$cfg.sunshinePort }
$targetApp  = if ($AppName) { $AppName } else { [string]$cfg.defaultApp }

# Switch Ally to StreamingUltra (8-10W @ 120Hz VRR) when unplugged
if (-not $SkipStreamingPreset) {
    $bat = Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
    $onBattery = ($null -ne $bat -and $bat.BatteryStatus -ne 2)
    $tuneScript = 'C:\Tools\07-Tune-AllyHardwareAndPower.ps1'
    $hwCfg      = 'C:\Tools\ally-hardware-config.json'
    if ($onBattery -and (Test-Path -Path $tuneScript) -and (Test-Path -Path $hwCfg)) {
        Write-Host '[*] Applying StreamingUltra preset (8-10W @ 120Hz VRR) for max battery...' -ForegroundColor Cyan
        & powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File $tuneScript -ConfigPath $hwCfg -Preset StreamingUltra -SkipWindowsTuning | Out-Null
    }
}

$resolvedHost = $null
Write-Host "[*] Checking $($cfg.hostName) on Home LAN ($($cfg.lanIp):$targetPort)..." -ForegroundColor Cyan
if (Test-TcpQuick -TargetHost $cfg.lanIp -Port $targetPort) {
    $resolvedHost = $cfg.lanIp
    Write-Host "[+] Host online on Home LAN ($resolvedHost)" -ForegroundColor Green
} else {
    Write-Host "[*] Checking Tailscale ($($cfg.tailscaleIp):$targetPort)..." -ForegroundColor Cyan
    if (Test-TcpQuick -TargetHost $cfg.tailscaleIp -Port $targetPort -TimeoutMs 1500) {
        $resolvedHost = $cfg.tailscaleIp
        Write-Host "[+] Host online via Tailscale ($resolvedHost)" -ForegroundColor Green
    } elseif ($cfg.macAddress) {
        Write-Host "[*] Host asleep — sending Wake-on-LAN magic packet to $($cfg.macAddress)..." -ForegroundColor Yellow
        Send-WakeOnLan -MacAddress $cfg.macAddress
        $waitMax = if ($cfg.wolWaitSeconds) { [int]$cfg.wolWaitSeconds } else { 25 }
        for ($sec = 1; $sec -le $waitMax; $sec++) {
            Start-Sleep -Seconds 1
            if (Test-TcpQuick -TargetHost $cfg.lanIp -Port $targetPort -TimeoutMs 700) {
                $resolvedHost = $cfg.lanIp
                Write-Host "[+] $($cfg.hostName) woke up in ${sec}s! ($resolvedHost)" -ForegroundColor Green
                break
            }
        }
    }
}

$moonlight = Find-MoonlightExe
if (-not $moonlight) {
    Write-Host '[!] Moonlight.exe not found. Install Moonlight Game Streaming on this device.' -ForegroundColor Red
    exit 1
}

if ($resolvedHost) {
    $hostArg = if ($UseDuoStream) { "${resolvedHost}:${targetPort}" } else { $resolvedHost }
    if ($targetApp -and -not $UseDuoStream) {
        Write-Host "[*] Launching Moonlight -> $hostArg ($targetApp)" -ForegroundColor Green
        Start-Process -FilePath $moonlight -ArgumentList @('stream', $hostArg, $targetApp)
    } else {
        Write-Host "[*] Opening Moonlight for $hostArg" -ForegroundColor Green
        Start-Process -FilePath $moonlight
    }
} else {
    Write-Host '[!] Host did not respond yet. Opening Moonlight UI...' -ForegroundColor Yellow
    Start-Process -FilePath $moonlight
}
'@

if ($PSCmdlet.ShouldProcess($streamerScriptPath, 'Write Smart WoL Moonlight Streamer')) {
    Set-Content -Path $streamerScriptPath -Value $streamerScript -Encoding utf8
    Write-Host "[+] Installed Smart WoL Streamer: $streamerScriptPath" -ForegroundColor Green
}

# 3. Install Playnite Per-Game Auto-TDP & Post-Game Save-Sync Hook
$perGamePath = Join-Path $ToolsDir 'Invoke-PlayniteGameProfile.ps1'
$perGameScript = @'
<#
.SYNOPSIS
    Playnite BeforeGameStarted / AfterGameStopped Per-Game Auto-TDP & Save-Sync Hook.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Before', 'After')]
    [string]$Phase,

    [string]$GameName = '',
    [string]$ProfilesPath = 'C:\Tools\ally-game-profiles.json'
)

$ErrorActionPreference = 'SilentlyContinue'
$tuneScript = 'C:\Tools\07-Tune-AllyHardwareAndPower.ps1'
$hwCfg      = 'C:\Tools\ally-hardware-config.json'
$saveHook   = 'C:\Tools\Sync-PlayniteSaveAfterExit.ps1'

if (-not (Test-Path -Path $ProfilesPath)) { exit 0 }
$profiles = Get-Content -Path $ProfilesPath -Raw -Encoding utf8 | ConvertFrom-Json

if ($Phase -eq 'Before') {
    $matchedPreset = $null
    foreach ($rule in @($profiles.rules)) {
        if ($GameName -and ($GameName -match $rule.pattern)) {
            $matchedPreset = [string]$rule.preset
            break
        }
    }
    if ($matchedPreset -and (Test-Path -Path $tuneScript) -and (Test-Path -Path $hwCfg)) {
        & powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File $tuneScript -ConfigPath $hwCfg -Preset $matchedPreset -SkipWindowsTuning | Out-Null
    }
} else {
    # Restore AC / Battery baseline preset
    $bat = Get-CimInstance -ClassName Win32_Battery | Select-Object -First 1
    $isAc = ($null -ne $bat -and $bat.BatteryStatus -eq 2)
    $restorePreset = if ($isAc) {
        if ($profiles.defaultExitPresetAc) { [string]$profiles.defaultExitPresetAc } else { 'DockedMax' }
    } else {
        if ($profiles.defaultExitPresetBattery) { [string]$profiles.defaultExitPresetBattery } else { 'Default' }
    }
    if ((Test-Path -Path $tuneScript) -and (Test-Path -Path $hwCfg)) {
        & powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File $tuneScript -ConfigPath $hwCfg -Preset $restorePreset -SkipWindowsTuning | Out-Null
    }
    # Trigger automatic Ludusavi save sync to C:\Sync\GameSaves
    if (Test-Path -Path $saveHook) {
        & powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File $saveHook -GameName $GameName | Out-Null
    }
}
'@

if ($PSCmdlet.ShouldProcess($perGamePath, 'Write Playnite Per-Game Auto-TDP Hook')) {
    Set-Content -Path $perGamePath -Value $perGameScript -Encoding utf8
    Write-Host "[+] Installed Playnite Per-Game Auto-TDP hook: $perGamePath" -ForegroundColor Green
    Write-Host '    Playnite BeforeGameStarted: powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "C:\Tools\Invoke-PlayniteGameProfile.ps1" -Phase Before -GameName "$($game.Name)"' -ForegroundColor Gray
    Write-Host '    Playnite AfterGameStopped : powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "C:\Tools\Invoke-PlayniteGameProfile.ps1" -Phase After -GameName "$($game.Name)"' -ForegroundColor Gray
}

# 4. Create Desktop Shortcuts on the Ally for 1-Tap Smart Streaming
if (-not $SkipDesktopShortcuts) {
    try {
        $desktopDir = [Environment]::GetFolderPath('Desktop')
        if ($desktopDir -and (Test-Path -Path $desktopDir)) {
            $wsh = New-Object -ComObject WScript.Shell

            $sc1 = $wsh.CreateShortcut((Join-Path $desktopDir 'Stream RTX 4080 (Smart WoL).lnk'))
            $sc1.TargetPath = 'powershell.exe'
            $sc1.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "C:\Tools\Start-SmartMoonlightStream.ps1"'
            $sc1.WorkingDirectory = 'C:\Tools'
            $sc1.Description = 'Wake champc if asleep, switch Ally to StreamingUltra (8-10W @ 120Hz), and stream via LAN or Tailscale'
            $sc1.Save()

            $sc2 = $wsh.CreateShortcut((Join-Path $desktopDir 'Stream Duo Split-Session.lnk'))
            $sc2.TargetPath = 'powershell.exe'
            $sc2.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "C:\Tools\Start-SmartMoonlightStream.ps1" -UseDuoStream'
            $sc2.WorkingDirectory = 'C:\Tools'
            $sc2.Description = 'Wake champc and connect to DuoStream Split-Session (Port 38000)'
            $sc2.Save()

            Write-Host "[+] Created 1-Tap Smart Stream shortcuts on Desktop." -ForegroundColor Green
        }
    } catch {
        Write-Host "[!] Could not create Desktop shortcuts: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

# 5. Install Weekly Automated Self-Heal Config & Save Backup Task
if (-not $SkipWeeklyTask) {
    $weeklyScriptPath = Join-Path $ToolsDir 'Run-WeeklyAllyBackup.ps1'
    $weeklyScript = @'
$ErrorActionPreference = 'SilentlyContinue'
if (Test-Path -Path 'C:\Tools\11-FiveStar-AllyPolish.ps1') {
    & powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File 'C:\Tools\11-FiveStar-AllyPolish.ps1' -BackupOnly | Out-Null
}
$ludusavi = Get-Command -Name 'ludusavi' -ErrorAction SilentlyContinue
if ($null -ne $ludusavi) {
    & $ludusavi.Source backup --force --path 'C:\Sync\GameSaves' | Out-Null
}
'@
    Set-Content -Path $weeklyScriptPath -Value $weeklyScript -Encoding utf8

    try {
        $action   = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$weeklyScriptPath`""
        $trigger  = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At 3:00AM
        $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 15)
        Register-ScheduledTask -TaskName 'ROG-Ally-WeeklyBackup' -Action $action -Trigger $trigger -Settings $settings -Description 'Weekly automated config snapshot + Ludusavi save backup to C:\Sync.' -Force | Out-Null
        Write-Host '[+] Installed Weekly Backup task (ROG-Ally-WeeklyBackup, Sundays 3:00 AM, StartWhenAvailable).' -ForegroundColor Green
    } catch {
        Write-Host "[!] Weekly task registration skipped (needs Admin): $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

Write-Host ''
Write-Host '[+] Phase 13 Smart Streamer, Per-Game TDP & Live Telemetry installation complete!' -ForegroundColor Green

