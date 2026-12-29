<#
.SYNOPSIS
    Remote management wrapper from champc to the ROG Ally over Direct Local LAN SSH
    (or any custom IP/Tailscale host passed via -AllyHost).
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$AllyHost,

    [string]$AllyUser = 'chase',

    [string]$KeyPath = (Join-Path $env:USERPROFILE '.ssh\rog_ally_ed25519'),

    [int]$Port = 22,

    [switch]$Test,
    [switch]$SaveSshConfig,
    [switch]$DeployAndRunCustomize,
    [switch]$DeployAndRunHardwareTuning,
    [ValidateSet('Default', 'BatterySaver', 'DockedMax', 'StreamingUltra')]
    [string]$HardwarePreset = 'Default',
    [switch]$DeployAndRunXboxDebloatAndSonic,
    [switch]$DeployAndRunFiveStarPolish,
    [switch]$GetAllyFiveStarAuditJson,
    [switch]$DeployAndRunMemoryRegulator,
    [switch]$GetAllyMemoryAuditJson,
    [switch]$TrimAllyMemoryNow,
    [switch]$AggressiveMemoryTrim,
    [switch]$DeployAndRunPhase13,
    [switch]$GetAllyTelemetryJson,
    [switch]$DeployAndRunPhase14,
    [switch]$SkipEmulators,
    [switch]$GetAllyPhase14AuditJson,
    [string]$Command
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

if (-not (Test-Path $KeyPath)) {
    throw "SSH private key not found at $KeyPath"
}

function Test-TcpPortFast {
    param(
        [Parameter(Mandatory)][string]$TargetHost,
        [int]$TargetPort = 22,
        [int]$TimeoutMs = 1500
    )
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $iar = $client.BeginConnect($TargetHost, $TargetPort, $null, $null)
        if ($iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            $client.EndConnect($iar)
            return $true
        }
        return $false
    } catch {
        return $false
    } finally {
        if ($null -ne $client) { $client.Close() }
    }
}

function Resolve-AllyLanHost {
    param(
        [int]$TargetPort = 22
    )
    $candidates = @('Chamasus.local', 'Chamasus', 'rog-ally.local', 'rog-ally')
    foreach ($candidate in $candidates) {
        if (Test-TcpPortFast -TargetHost $candidate -TargetPort $TargetPort) {
            return $candidate
        }
    }
    return $null
}

if (-not $AllyHost) {
    Write-Host '[*] Auto-discovering ROG Ally on local LAN...' -ForegroundColor Cyan
    $discovered = Resolve-AllyLanHost -TargetPort $Port
    if ($discovered) {
        $AllyHost = $discovered
        Write-Host "[+] Found ROG Ally at $AllyHost (TCP $Port open)" -ForegroundColor Green
    } else {
        throw "Could not auto-discover ROG Ally on local LAN (tried Chamasus.local, Chamasus, rog-ally.local, rog-ally on port $Port). Pass -AllyHost <LAN_IP> explicitly."
    }
}

if ($SaveSshConfig) {
    $sshDir = Join-Path $env:USERPROFILE '.ssh'
    if (-not (Test-Path $sshDir)) {
        New-Item -Path $sshDir -ItemType Directory -Force | Out-Null
    }
    $sshConfigPath = Join-Path $sshDir 'config'
    $block = @"
Host rog-ally
    HostName $AllyHost
    User $AllyUser
    Port $Port
    IdentityFile "$KeyPath"
    StrictHostKeyChecking accept-new
    ServerAliveInterval 30
    ConnectTimeout 8
"@
    if ($PSCmdlet.ShouldProcess($sshConfigPath, "Write Host rog-ally ($AllyHost)")) {
        $existing = ''
        if (Test-Path $sshConfigPath) {
            $existing = Get-Content -Path $sshConfigPath -Raw -ErrorAction SilentlyContinue
        }
        if ($existing -match '(?ms)^Host\s+rog-ally\b.*?(?=^Host\s|\z)') {
            $updated = [regex]::Replace($existing, '(?ms)^Host\s+rog-ally\b.*?(?=^Host\s|\z)', ($block + "`r`n`r`n"))
            Set-Content -Path $sshConfigPath -Value $updated.TrimEnd() -Encoding utf8
            Write-Host "[+] Updated Host rog-ally -> $AllyHost in ~/.ssh/config" -ForegroundColor Green
        } else {
            $prefix = if ($existing -and -not $existing.EndsWith("`n")) { "`r`n`r`n" } elseif ($existing) { "`r`n" } else { '' }
            Add-Content -Path $sshConfigPath -Value ($prefix + $block) -Encoding utf8
            Write-Host "[+] Added Host rog-ally -> $AllyHost to ~/.ssh/config" -ForegroundColor Green
        }
    }
}

$target = "${AllyUser}@${AllyHost}"
$sshBaseArgs = @(
    '-i', $KeyPath,
    '-p', "$Port",
    '-o', 'StrictHostKeyChecking=accept-new',
    '-o', 'ConnectTimeout=8'
)

if ($Test) {
    Write-Host "[*] Testing Direct LAN SSH connection to $target ..." -ForegroundColor Cyan
    & ssh.exe @sshBaseArgs $target 'Write-Output "CONNECTED: $env:COMPUTERNAME ($env:USERNAME)"'
    exit $LASTEXITCODE
}

if ($DeployAndRunCustomize) {
    $localScript = Join-Path $ScriptDir '02-Customize-RogAlly.ps1'
    if (-not (Test-Path $localScript)) {
        throw "Could not find $localScript"
    }
    if ($PSCmdlet.ShouldProcess($target, 'Copy and execute 02-Customize-RogAlly.ps1')) {
        Write-Host "[*] Ensuring C:\Tools exists on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target 'New-Item -Path C:\Tools -ItemType Directory -Force | Out-Null'
        Write-Host "[*] Uploading 02-Customize-RogAlly.ps1 to $target ..." -ForegroundColor Cyan
        & scp.exe -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localScript "${target}:C:/Tools/02-Customize-RogAlly.ps1"
        Write-Host "[*] Running 02-Customize-RogAlly.ps1 on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\Tools\02-Customize-RogAlly.ps1'
        exit $LASTEXITCODE
    }
}

if ($DeployAndRunHardwareTuning) {
    $localScript = Join-Path $ScriptDir '07-Tune-AllyHardwareAndPower.ps1'
    $localConfig = Join-Path $ScriptDir 'ally-hardware-config.json'
    if (-not (Test-Path $localScript)) { throw "Could not find $localScript" }
    if (-not (Test-Path $localConfig)) { throw "Could not find $localConfig" }
    if ($PSCmdlet.ShouldProcess($target, "Copy and execute 07-Tune-AllyHardwareAndPower.ps1 (Preset: $HardwarePreset)")) {
        Write-Host "[*] Ensuring C:\Tools exists on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target 'New-Item -Path C:\Tools -ItemType Directory -Force | Out-Null'
        Write-Host "[*] Uploading Phase 7 hardware tuning script & config to $target ..." -ForegroundColor Cyan
        & scp.exe -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localScript "${target}:C:/Tools/07-Tune-AllyHardwareAndPower.ps1"
        & scp.exe -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localConfig "${target}:C:/Tools/ally-hardware-config.json"
        Write-Host "[*] Running 07-Tune-AllyHardwareAndPower.ps1 (-Preset $HardwarePreset) on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target "powershell -NoProfile -ExecutionPolicy Bypass -File C:\Tools\07-Tune-AllyHardwareAndPower.ps1 -ConfigPath C:\Tools\ally-hardware-config.json -Preset $HardwarePreset"
        exit $LASTEXITCODE
    }
}

if ($DeployAndRunXboxDebloatAndSonic) {
    $localScript = Join-Path $ScriptDir '08-Debloat-KeepXboxAndSonicTheme.ps1'
    $localGif = Join-Path $ScriptDir 'assets\sonic2-sonic-tails.gif'
    $localHtml = Join-Path $ScriptDir 'assets\sonic2-wallpaper.html'
    if (-not (Test-Path $localScript)) { throw "Could not find $localScript" }
    if (-not (Test-Path $localGif))    { throw "Could not find $localGif" }
    if ($PSCmdlet.ShouldProcess($target, 'Copy and execute 08-Debloat-KeepXboxAndSonicTheme.ps1')) {
        Write-Host "[*] Preparing C:\Tools\assets on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target 'New-Item -Path C:\Tools\assets -ItemType Directory -Force | Out-Null'
        Write-Host "[*] Uploading Phase 8 script & Sonic 2 assets to $target ..." -ForegroundColor Cyan
        & scp.exe -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localScript "${target}:C:/Tools/08-Debloat-KeepXboxAndSonicTheme.ps1"
        & scp.exe -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localGif "${target}:C:/Tools/assets/sonic2-sonic-tails.gif"
        if (Test-Path $localHtml) {
            & scp.exe -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localHtml "${target}:C:/Tools/assets/sonic2-wallpaper.html"
        }
        Write-Host "[*] Running 08-Debloat-KeepXboxAndSonicTheme.ps1 on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\Tools\08-Debloat-KeepXboxAndSonicTheme.ps1'
        exit $LASTEXITCODE
    }
}

if ($DeployAndRunFiveStarPolish) {
    $localPhase11 = Join-Path $ScriptDir '11-FiveStar-AllyPolish.ps1'
    $localPhase7  = Join-Path $ScriptDir '07-Tune-AllyHardwareAndPower.ps1'
    $localConfig  = Join-Path $ScriptDir 'ally-hardware-config.json'
    if (-not (Test-Path $localPhase11)) { throw "Could not find $localPhase11" }
    if ($PSCmdlet.ShouldProcess($target, 'Copy and execute 11-FiveStar-AllyPolish.ps1')) {
        Write-Host "[*] Ensuring C:\Tools exists on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target 'New-Item -Path C:\Tools -ItemType Directory -Force | Out-Null'
        Write-Host "[*] Uploading Phase 11 5-Star Polish suite to $target ..." -ForegroundColor Cyan
        & scp.exe -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localPhase11 "${target}:C:/Tools/11-FiveStar-AllyPolish.ps1"
        if (Test-Path $localPhase7) {
            & scp.exe -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localPhase7 "${target}:C:/Tools/07-Tune-AllyHardwareAndPower.ps1"
        }
        if (Test-Path $localConfig) {
            & scp.exe -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localConfig "${target}:C:/Tools/ally-hardware-config.json"
        }
        Write-Host "[*] Running 11-FiveStar-AllyPolish.ps1 on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\Tools\11-FiveStar-AllyPolish.ps1'
        exit $LASTEXITCODE
    }
}

if ($GetAllyFiveStarAuditJson) {
    $localPhase11 = Join-Path $ScriptDir '11-FiveStar-AllyPolish.ps1'
    if (-not (Test-Path $localPhase11)) { throw "Could not find $localPhase11" }
    & ssh.exe @sshBaseArgs $target 'New-Item -Path C:\Tools -ItemType Directory -Force | Out-Null' 2>$null
    & scp.exe -q -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localPhase11 "${target}:C:/Tools/11-FiveStar-AllyPolish.ps1"
    & ssh.exe @sshBaseArgs $target 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\Tools\11-FiveStar-AllyPolish.ps1 -StatusOnly -Json'
    exit $LASTEXITCODE
}

if ($DeployAndRunMemoryRegulator) {
    $localPhase12 = Join-Path $ScriptDir '12-Regulate-AllyMemory.ps1'
    if (-not (Test-Path $localPhase12)) { throw "Could not find $localPhase12" }
    if ($PSCmdlet.ShouldProcess($target, 'Copy and execute 12-Regulate-AllyMemory.ps1')) {
        Write-Host "[*] Ensuring C:\Tools exists on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target 'New-Item -Path C:\Tools -ItemType Directory -Force | Out-Null'
        Write-Host "[*] Uploading Phase 12 Memory Regulator to $target ..." -ForegroundColor Cyan
        & scp.exe -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localPhase12 "${target}:C:/Tools/12-Regulate-AllyMemory.ps1"
        Write-Host "[*] Installing Phase 12 Memory Regulator on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\Tools\12-Regulate-AllyMemory.ps1'
        exit $LASTEXITCODE
    }
}

if ($GetAllyMemoryAuditJson) {
    $localPhase12 = Join-Path $ScriptDir '12-Regulate-AllyMemory.ps1'
    if (-not (Test-Path $localPhase12)) { throw "Could not find $localPhase12" }
    & ssh.exe @sshBaseArgs $target 'New-Item -Path C:\Tools -ItemType Directory -Force | Out-Null' 2>$null
    & scp.exe -q -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localPhase12 "${target}:C:/Tools/12-Regulate-AllyMemory.ps1"
    & ssh.exe @sshBaseArgs $target 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\Tools\12-Regulate-AllyMemory.ps1 -StatusOnly -Json'
    exit $LASTEXITCODE
}

if ($TrimAllyMemoryNow) {
    $localPhase12 = Join-Path $ScriptDir '12-Regulate-AllyMemory.ps1'
    if (-not (Test-Path $localPhase12)) { throw "Could not find $localPhase12" }
    & ssh.exe @sshBaseArgs $target 'New-Item -Path C:\Tools -ItemType Directory -Force | Out-Null' 2>$null
    & scp.exe -q -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localPhase12 "${target}:C:/Tools/12-Regulate-AllyMemory.ps1"
    $aggFlag = if ($AggressiveMemoryTrim) { ' -Aggressive' } else { '' }
    & ssh.exe @sshBaseArgs $target "powershell -NoProfile -ExecutionPolicy Bypass -File C:\Tools\12-Regulate-AllyMemory.ps1 -TrimNow -Json$aggFlag"
    exit $LASTEXITCODE
}

if ($DeployAndRunPhase13) {
    $filesToUpload = @(
        '13-Smart-StreamAndPerGame.ps1',
        '07-Tune-AllyHardwareAndPower.ps1',
        'ally-hardware-config.json',
        'ally-game-profiles.json',
        'stream-host-config.json'
    )
    if ($PSCmdlet.ShouldProcess($target, 'Copy and execute Phase 13 Smart Streamer, Per-Game TDP & Live Telemetry')) {
        Write-Host "[*] Ensuring C:\Tools exists on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target 'New-Item -Path C:\Tools -ItemType Directory -Force | Out-Null'
        foreach ($fname in $filesToUpload) {
            $localPath = Join-Path $ScriptDir $fname
            if (Test-Path -Path $localPath) {
                Write-Host "[*] Uploading $fname to $target ..." -ForegroundColor Cyan
                & scp.exe -q -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localPath "${target}:C:/Tools/$fname"
            }
        }
        Write-Host "[*] Running 13-Smart-StreamAndPerGame.ps1 on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\Tools\13-Smart-StreamAndPerGame.ps1'
        exit $LASTEXITCODE
    }
}

if ($GetAllyTelemetryJson) {
    & ssh.exe @sshBaseArgs $target 'if (Test-Path C:\Tools\Get-AllyLiveTelemetry.ps1) { powershell -NoProfile -ExecutionPolicy Bypass -File C:\Tools\Get-AllyLiveTelemetry.ps1 } else { Write-Output ''{"online":true,"needsPhase13":true}'' }'
    exit $LASTEXITCODE
}

if ($DeployAndRunPhase14) {
    $localPhase14 = Join-Path $ScriptDir '14-Install-FiveStarFreeApps.ps1'
    if (-not (Test-Path $localPhase14)) { throw "Could not find $localPhase14" }
    if ($PSCmdlet.ShouldProcess($target, 'Copy and execute 14-Install-FiveStarFreeApps.ps1')) {
        Write-Host "[*] Ensuring C:\Tools exists on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target 'New-Item -Path C:\Tools -ItemType Directory -Force | Out-Null'
        Write-Host "[*] Uploading Phase 14 Free 5-Star Apps installer to $target ..." -ForegroundColor Cyan
        & scp.exe -q -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localPhase14 "${target}:C:/Tools/14-Install-FiveStarFreeApps.ps1"
        $emuFlag = if ($SkipEmulators) { ' -SkipEmulators' } else { '' }
        Write-Host "[*] Running 14-Install-FiveStarFreeApps.ps1$emuFlag on $target ..." -ForegroundColor Cyan
        & ssh.exe @sshBaseArgs $target "powershell -NoProfile -ExecutionPolicy Bypass -File C:\Tools\14-Install-FiveStarFreeApps.ps1$emuFlag"
        exit $LASTEXITCODE
    }
}

if ($GetAllyPhase14AuditJson) {
    $localPhase14 = Join-Path $ScriptDir '14-Install-FiveStarFreeApps.ps1'
    if (-not (Test-Path $localPhase14)) { throw "Could not find $localPhase14" }
    & ssh.exe @sshBaseArgs $target 'New-Item -Path C:\Tools -ItemType Directory -Force | Out-Null' 2>$null
    & scp.exe -q -i $KeyPath -P "$Port" -o StrictHostKeyChecking=accept-new $localPhase14 "${target}:C:/Tools/14-Install-FiveStarFreeApps.ps1"
    & ssh.exe @sshBaseArgs $target 'powershell -NoProfile -ExecutionPolicy Bypass -File C:\Tools\14-Install-FiveStarFreeApps.ps1 -StatusOnly -Json'
    exit $LASTEXITCODE
}

if ($Command) {
    & ssh.exe @sshBaseArgs $target $Command
    exit $LASTEXITCODE
}

if (-not $SaveSshConfig) {
    Write-Host "[*] Opening interactive SSH session to $target ..." -ForegroundColor Cyan
    & ssh.exe @sshBaseArgs $target
    exit $LASTEXITCODE
}
