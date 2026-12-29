<#
.SYNOPSIS
    Phase 10: Sunshine Smart Client Profiles, Playnite Fullscreen Hook,
    Host Encoder Tweaks, and Port 3090 Command Center Firewall Setup.

.DESCRIPTION
    Safely upgrades your existing mainline Sunshine installation on champc
    without losing any existing games in apps.json:
      1. Opens TCP port 3090 in Windows Firewall (scoped to LocalSubnet +
         Tailscale 100.64.0.0/10) so ROG Ally & Z Fold 6 can reach the
         Command Center and Acorn & Chaos 2P Co-Op.
      2. Backs up C:\Program Files\Sunshine\config\apps.json, deduplicates
         duplicate entries (e.g. duplicate Xbox App), and adds Smart Entries:
         - ROG Ally Command Center (App Mode)
         - Acorn & Chaos (2P Co-Op)
         - Playnite Fullscreen (auto-detected or installed via -InstallPlaynite)
      3. Optional r/MoonlightStreaming host tweak: toggles Windows Game Mode
         OFF on the host (-DisableHostGameMode) to prevent NVENC frame-pacing
         stutter during Moonlight streams.
      4. Restarts SunshineService cleanly when apps.json is updated.

.EXAMPLE
    .\10-Configure-SunshineProfilesAndPlaynite.ps1 -StatusOnly -Json
    Returns live JSON status for the Command Center dashboard.

.EXAMPLE
    .\10-Configure-SunshineProfilesAndPlaynite.ps1 -DisableHostGameMode
    Applies Port 3090 firewall, Sunshine profiles, deduplication, and Game Mode tweak.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$InstallPlaynite,
    [switch]$DisableHostGameMode,
    [switch]$EnableHostGameMode,
    [switch]$StatusOnly,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

$SunshineAppsPath = 'C:\Program Files\Sunshine\config\apps.json'

function Test-IsAdministrator {
    [CmdletBinding()]
    param()
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Find-PlayniteFullscreenExe {
    [CmdletBinding()]
    param()
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Playnite\Playnite.FullscreenApp.exe'),
        'C:\Program Files\Playnite\Playnite.FullscreenApp.exe',
        'C:\Program Files (x86)\Playnite\Playnite.FullscreenApp.exe'
    )
    foreach ($c in $candidates) {
        if (Test-Path -Path $c) { return $c }
    }
    return $null
}

function Get-HostGameModeEnabled {
    [CmdletBinding()]
    param()
    $gm = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'AutoGameModeEnabled' -ErrorAction SilentlyContinue
    if ($null -eq $gm) { return $true }
    return ([int]$gm.AutoGameModeEnabled -ne 0)
}

function Get-Phase10Status {
    [CmdletBinding()]
    param()
    $fw3090 = Get-NetFirewallRule -Name 'ROG-Ally-Command-Center-TCP' -ErrorAction SilentlyContinue
    $playniteExe = Find-PlayniteFullscreenExe
    $gameModeOn = Get-HostGameModeEnabled

    $appNames = @()
    $hasCmdCenter = $false
    $hasCoopGame = $false
    $hasPlayniteEntry = $false
    $duplicateCount = 0

    if (Test-Path -Path $SunshineAppsPath) {
        try {
            $parsed = Get-Content -Path $SunshineAppsPath -Raw -Encoding utf8 | ConvertFrom-Json
            $seen = @{}
            foreach ($a in @($parsed.apps)) {
                $n = [string]$a.name
                if ($seen.ContainsKey($n)) { $duplicateCount++ } else { $seen[$n] = $true }
                $appNames += $n
                if ($n -eq 'ROG Ally Command Center') { $hasCmdCenter = $true }
                if ($n -eq 'Acorn & Chaos (2P Co-Op)') { $hasCoopGame = $true }
                if ($n -eq 'Playnite Fullscreen') { $hasPlayniteEntry = $true }
            }
        } catch {
            # ignore parse error in status mode
        }
    }

    return [PSCustomObject]@{
        Port3090FirewallOpen   = ($null -ne $fw3090 -and $fw3090.Enabled -eq 'True')
        HostGameModeEnabled    = $gameModeOn
        PlayniteInstalled      = ($null -ne $playniteExe)
        PlaynitePath           = $playniteExe
        SunshineAppsExists     = (Test-Path -Path $SunshineAppsPath)
        SunshineAppCount       = @($appNames).Count
        DuplicateEntriesFound  = $duplicateCount
        HasCommandCenterApp    = $hasCmdCenter
        HasCoopGameApp         = $hasCoopGame
        HasPlayniteApp         = $hasPlayniteEntry
    }
}

if ($StatusOnly) {
    $st = Get-Phase10Status
    if ($Json) {
        $st | ConvertTo-Json -Depth 4
    } else {
        Write-Host ''
        Write-Host '========= PHASE 10: SUNSHINE PROFILES STATUS =========' -ForegroundColor Cyan
        Write-Host ('  Port 3090 Firewall   : ' + $(if ($st.Port3090FirewallOpen) { 'OPEN (LAN + Tailscale)' } else { 'Closed' })) -ForegroundColor $(if ($st.Port3090FirewallOpen) { 'Green' } else { 'Yellow' })
        Write-Host ('  Host Game Mode       : ' + $(if ($st.HostGameModeEnabled) { 'ON (Recommend OFF for Sunshine NVENC)' } else { 'OFF (Optimal for Sunshine)' })) -ForegroundColor $(if ($st.HostGameModeEnabled) { 'Yellow' } else { 'Green' })
        Write-Host ('  Playnite Fullscreen  : ' + $(if ($st.PlayniteInstalled) { $st.PlaynitePath } else { 'Not Installed' })) -ForegroundColor White
        Write-Host ('  Sunshine Apps Count  : ' + $st.SunshineAppCount + ' (Duplicates: ' + $st.DuplicateEntriesFound + ')') -ForegroundColor White
        Write-Host ('  Smart Entries Added  : CommandCenter=' + $st.HasCommandCenterApp + ' | CoOpGame=' + $st.HasCoopGameApp + ' | Playnite=' + $st.HasPlayniteApp) -ForegroundColor White
        Write-Host '======================================================' -ForegroundColor Cyan
    }
    return
}

if (-not (Test-IsAdministrator)) {
    throw 'Please run this script as Administrator (or double-click RUN-SUNSHINE-PROFILES-SETUP.bat).'
}

Write-Host '==========================================================' -ForegroundColor Cyan
Write-Host '  PHASE 10: SUNSHINE SMART PROFILES & PORT 3090 FIREWALL' -ForegroundColor Cyan
Write-Host '==========================================================' -ForegroundColor Cyan

# 1. Open Port 3090 for Command Center (scoped to LocalSubnet + Tailscale)
$remoteSubnets = @('LocalSubnet', '100.64.0.0/10')
$existingFw = Get-NetFirewallRule -Name 'ROG-Ally-Command-Center-TCP' -ErrorAction SilentlyContinue
if ($PSCmdlet.ShouldProcess('ROG-Ally-Command-Center-TCP (Port 3090)', 'Allow inbound LAN + Tailscale')) {
    if ($null -eq $existingFw) {
        New-NetFirewallRule `
            -Name 'ROG-Ally-Command-Center-TCP' `
            -DisplayName 'ROG Ally Command Center (LAN + Tailscale TCP 3090)' `
            -Enabled True `
            -Direction Inbound `
            -Protocol TCP `
            -Action Allow `
            -LocalPort @('3090') `
            -RemoteAddress $remoteSubnets `
            -Profile Any | Out-Null
        Write-Host '[+] Added Windows Firewall rule: TCP 3090 (LAN + Tailscale).' -ForegroundColor Green
    } else {
        Set-NetFirewallRule `
            -Name 'ROG-Ally-Command-Center-TCP' `
            -Enabled True `
            -Profile Any `
            -RemoteAddress $remoteSubnets | Out-Null
        Write-Host '[+] Verified Windows Firewall rule: TCP 3090 (LAN + Tailscale).' -ForegroundColor Green
    }
}

# 2. Optional Host Game Mode toggle (r/MoonlightStreaming recommendation: OFF on host)
if ($DisableHostGameMode -and $PSCmdlet.ShouldProcess('Host Windows Game Mode', 'Set AutoGameModeEnabled = 0')) {
    if (-not (Test-Path -Path 'HKCU:\Software\Microsoft\GameBar')) {
        New-Item -Path 'HKCU:\Software\Microsoft\GameBar' -Force | Out-Null
    }
    Set-ItemProperty -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'AutoGameModeEnabled' -Value 0 -Type DWord
    Write-Host '[+] Disabled Host Windows Game Mode (prevents NVENC frame-pacing stutter).' -ForegroundColor Green
} elseif ($EnableHostGameMode -and $PSCmdlet.ShouldProcess('Host Windows Game Mode', 'Set AutoGameModeEnabled = 1')) {
    if (-not (Test-Path -Path 'HKCU:\Software\Microsoft\GameBar')) {
        New-Item -Path 'HKCU:\Software\Microsoft\GameBar' -Force | Out-Null
    }
    Set-ItemProperty -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'AutoGameModeEnabled' -Value 1 -Type DWord
    Write-Host '[+] Re-enabled Host Windows Game Mode.' -ForegroundColor Green
}

# 3. Optional Playnite install
$playniteExe = Find-PlayniteFullscreenExe
if ($InstallPlaynite -and $null -eq $playniteExe) {
    if ($PSCmdlet.ShouldProcess('Playnite.Playnite', 'Install via winget')) {
        Write-Host '[*] Installing Playnite via winget...' -ForegroundColor Yellow
        & winget install --id Playnite.Playnite --exact --silent --accept-package-agreements --accept-source-agreements
        $playniteExe = Find-PlayniteFullscreenExe
    }
}

# 4. Safely update Sunshine apps.json (backup + deduplicate + add Smart Entries)
if (Test-Path -Path $SunshineAppsPath) {
    $backupPath = "$SunshineAppsPath.bak"
    if ($PSCmdlet.ShouldProcess($SunshineAppsPath, 'Backup, deduplicate, and merge Sunshine Smart Entries')) {
        Copy-Item -Path $SunshineAppsPath -Destination $backupPath -Force
        Write-Host "[+] Backed up apps.json to $backupPath" -ForegroundColor DarkGray

        $jsonObj = Get-Content -Path $SunshineAppsPath -Raw -Encoding utf8 | ConvertFrom-Json
        $deduped = New-Object System.Collections.ArrayList
        $seenNames = @{}

        foreach ($app in @($jsonObj.apps)) {
            $name = [string]$app.name
            if (-not $seenNames.ContainsKey($name)) {
                $seenNames[$name] = $true
                [void]$deduped.Add($app)
            } else {
                Write-Host "[*] Removed duplicate Sunshine entry: $name" -ForegroundColor Yellow
            }
        }

        $edgeExe = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
        if (-not (Test-Path -Path $edgeExe)) { $edgeExe = 'msedge.exe' }

        if (-not $seenNames.ContainsKey('ROG Ally Command Center')) {
            [void]$deduped.Add([PSCustomObject]@{
                'auto-detach' = $true
                'cmd'         = ''
                'detached'    = @("`"$edgeExe`" --app=http://localhost:3090 --start-maximized")
                'image-path'  = 'desktop.png'
                'name'        = 'ROG Ally Command Center'
                'wait-all'    = $true
            })
            Write-Host '[+] Added Sunshine entry: ROG Ally Command Center' -ForegroundColor Green
        }

        if (-not $seenNames.ContainsKey('Acorn & Chaos (2P Co-Op)')) {
            [void]$deduped.Add([PSCustomObject]@{
                'auto-detach' = $true
                'cmd'         = ''
                'detached'    = @("`"$edgeExe`" --app=http://localhost:3090/game --start-fullscreen")
                'image-path'  = 'desktop.png'
                'name'        = 'Acorn & Chaos (2P Co-Op)'
                'wait-all'    = $true
            })
            Write-Host '[+] Added Sunshine entry: Acorn & Chaos (2P Co-Op)' -ForegroundColor Green
        }

        if ($null -ne $playniteExe -and -not $seenNames.ContainsKey('Playnite Fullscreen')) {
            [void]$deduped.Add([PSCustomObject]@{
                'auto-detach' = $true
                'cmd'         = ''
                'detached'    = @("`"$playniteExe`"")
                'image-path'  = 'desktop.png'
                'name'        = 'Playnite Fullscreen'
                'wait-all'    = $true
            })
            Write-Host "[+] Added Sunshine entry: Playnite Fullscreen ($playniteExe)" -ForegroundColor Green
        }

        $jsonObj.apps = @($deduped)
        $outJson = $jsonObj | ConvertTo-Json -Depth 10
        [System.IO.File]::WriteAllText($SunshineAppsPath, $outJson, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host "[+] Saved updated Sunshine apps.json ($(@($deduped).Count) entries)." -ForegroundColor Green

        $sunSvc = Get-Service -Name 'SunshineService' -ErrorAction SilentlyContinue
        if ($null -ne $sunSvc -and $sunSvc.Status -eq 'Running') {
            Restart-Service -Name 'SunshineService' -Force
            Write-Host '[+] Restarted SunshineService so Moonlight sees the new entries immediately.' -ForegroundColor Green
        }
    }
} else {
    Write-Warning "Sunshine apps.json not found at $SunshineAppsPath."
}
