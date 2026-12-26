<#
.SYNOPSIS
    Toggles an "Away Remote Streaming" power mode on the Host PC/Laptop so
    Moonlight + Sunshine + Tailscale stay reachable while you are away from home.

.DESCRIPTION
    Creates and activates a dedicated Windows power plan ("Away Remote Streaming")
    when enabled:
      - Plugged-in (AC) Sleep: Never
      - Plugged-in (AC) Hibernate: Never
      - Plugged-in (AC) Lid Close Action: Do nothing
      - Plugged-in (AC) Display Timeout: 3 minutes (customizable)
      - Verifies SunshineService is running and set to Automatic
      - Prints Tailscale IP + LAN IP for Moonlight

    When toggled off, restores your previous Windows power plan automatically.

.EXAMPLE
    .\Set-HostRemoteStreamMode.ps1
    Toggles between Away Remote Streaming Mode and your previous power plan.

.EXAMPLE
    .\Set-HostRemoteStreamMode.ps1 -Mode Enable -LockNow
    Enables Away Remote Streaming Mode and locks Windows immediately.

.EXAMPLE
    .\Set-HostRemoteStreamMode.ps1 -Mode Status
    Displays current power plan, Sunshine, and Tailscale readiness.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('Toggle', 'Enable', 'Disable', 'Status')]
    [string]$Mode = 'Toggle',

    [ValidateRange(1, 60)]
    [int]$DisplayOffMinutes = 3,

    [switch]$LockNow
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

$PlanName = 'Away Remote Streaming'
$StateDir = Join-Path $env:ProgramData 'RogAllyHost'
$StateFile = Join-Path $StateDir 'away-mode-state.json'

function Test-IsAdministrator {
    [CmdletBinding()]
    param()
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-ActivePowerScheme {
    [CmdletBinding()]
    param()
    $output = (& powercfg /getactivescheme) -join "`n"
    if ($output -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\s+\((.+)\)') {
        return [PSCustomObject]@{
            Guid = $Matches[1].ToLowerInvariant()
            Name = $Matches[2].Trim()
        }
    }
    throw "Could not parse active Windows power scheme from powercfg output: $output"
}

function Get-PowerSchemeByName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Name
    )
    $lines = & powercfg /list
    foreach ($line in $lines) {
        if ($line -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\s+\((.+)\)') {
            $guid = $Matches[1].ToLowerInvariant()
            $schemeName = $Matches[2].Trim()
            if ($schemeName -eq $Name) {
                return [PSCustomObject]@{
                    Guid = $guid
                    Name = $schemeName
                }
            }
        }
    }
    return $null
}

function Get-OrCreateAwayPowerScheme {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$Name
    )
    $existing = Get-PowerSchemeByName -Name $Name
    if ($null -ne $existing) {
        return $existing.Guid
    }

    if ($PSCmdlet.ShouldProcess($Name, 'Create dedicated Windows power plan from Balanced')) {
        $dupOutput = (& powercfg /duplicatescheme 381b4222-f694-41f0-9685-ff5bb260df2e) -join "`n"
        if ($dupOutput -notmatch '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') {
            throw "Failed to duplicate Balanced power scheme: $dupOutput"
        }
        $newGuid = $Matches[1].ToLowerInvariant()
        & powercfg /changename $newGuid $Name 'Keeps host awake on AC with screen off for Moonlight/Sunshine remote streaming.' | Out-Null
        return $newGuid
    }
    return $null
}

function Get-HostStreamReadiness {
    [CmdletBinding()]
    param()

    $active = Get-ActivePowerScheme
    $sunshineSvc = Get-Service -Name 'SunshineService' -ErrorAction SilentlyContinue
    $sunshineStatus = if ($null -ne $sunshineSvc) { "$($sunshineSvc.Status) ($($sunshineSvc.StartType))" } else { 'Not Installed' }

    $tailscaleSvc = Get-Service -Name 'Tailscale' -ErrorAction SilentlyContinue
    $tailscaleIp = ''
    if (Get-Command -Name 'tailscale' -ErrorAction SilentlyContinue) {
        try {
            $tsOut = & tailscale ip -4 2>$null
            $tailscaleIp = (@($tsOut) | Select-Object -First 1)
        } catch {
            $tailscaleIp = ''
        }
    }

    $lanIps = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object {
        $_.InterfaceAlias -notmatch 'Loopback|vEthernet|Tailscale|VMware' -and $_.IPAddress -notlike '169.254.*'
    } | Select-Object -ExpandProperty IPAddress)

    $vddPresent = $false
    try {
        $displays = @(Get-PnpDevice -Class Display -Status OK -ErrorAction SilentlyContinue)
        foreach ($dev in $displays) {
            if ($dev.FriendlyName -match 'Virtual|IddSample|Indirect|SudoVDA|Parsec|Duo') {
                $vddPresent = $true
                break
            }
        }
    } catch {
        $vddPresent = $false
    }

    $duoSvc = Get-Service -Name '*Duo*' -ErrorAction SilentlyContinue | Select-Object -First 1
    $duoStatus = if ($null -ne $duoSvc) { "$($duoSvc.Status) ($($duoSvc.StartType))" } else { 'Not Installed' }

    $streamAccounts = @('Chandler', 'Chance', 'Cham')
    $readyAccounts = @()
    foreach ($acctName in $streamAccounts) {
        $u = Get-LocalUser -Name $acctName -ErrorAction SilentlyContinue
        if ($null -ne $u -and $u.Enabled) {
            $readyAccounts += $acctName
        }
    }

    return [PSCustomObject]@{
        ActiveSchemeName      = $active.Name
        ActiveSchemeGuid      = $active.Guid
        IsAwayModeActive      = ($active.Name -eq $PlanName)
        SunshineService       = $sunshineStatus
        DuoService            = $duoStatus
        ReadyStreamAccounts   = $readyAccounts
        TailscaleService      = if ($null -ne $tailscaleSvc) { [string]$tailscaleSvc.Status } else { 'Not Installed' }
        TailscaleIP           = if ($tailscaleIp) { $tailscaleIp.Trim() } else { '(Not connected)' }
        LanIPs                = if (@($lanIps).Count -gt 0) { $lanIps -join ', ' } else { '(None)' }
        VirtualDisplayPresent = $vddPresent
    }
}

function Show-ReadinessSummary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [PSCustomObject]$Status
    )
    $acctSummary = if (@($Status.ReadyStreamAccounts).Count -gt 0) {
        ($Status.ReadyStreamAccounts -join ', ') + ' (Ports 38000 / 38100 / 38200)'
    } else {
        'Not created yet (run SETUP-DUOSTREAM-ACCOUNTS.bat)'
    }

    Write-Host ''
    Write-Host '============= HOST REMOTE STREAM STATUS =============' -ForegroundColor Cyan
    Write-Host ('  Power Plan      : ' + $Status.ActiveSchemeName) -ForegroundColor $(if ($Status.IsAwayModeActive) { 'Green' } else { 'White' })
    Write-Host ('  Away Mode       : ' + $(if ($Status.IsAwayModeActive) { 'ENABLED (AC Never Sleep / Lid Safe)' } else { 'OFF (Normal Laptop Mode)' })) -ForegroundColor $(if ($Status.IsAwayModeActive) { 'Green' } else { 'Yellow' })
    Write-Host ('  SunshineService : ' + $Status.SunshineService) -ForegroundColor White
    Write-Host ('  DuoStream Svc   : ' + $Status.DuoService) -ForegroundColor $(if ($Status.DuoService -like 'Running*') { 'Green' } else { 'Yellow' })
    Write-Host ('  Stream Accounts : ' + $acctSummary) -ForegroundColor $(if (@($Status.ReadyStreamAccounts).Count -eq 3) { 'Green' } else { 'Yellow' })
    Write-Host ('  Tailscale       : ' + $Status.TailscaleService + ' | IP: ' + $Status.TailscaleIP) -ForegroundColor White
    Write-Host ('  LAN IP(s)       : ' + $Status.LanIPs) -ForegroundColor White
    Write-Host ('  Virtual Display : ' + $(if ($Status.VirtualDisplayPresent) { 'Detected (lid-closed streaming ready)' } else { 'Not detected (keep lid cracked open or install VDD/Duo/Apollo)' })) -ForegroundColor $(if ($Status.VirtualDisplayPresent) { 'Green' } else { 'Yellow' })
    Write-Host '=====================================================' -ForegroundColor Cyan
}

if ($Mode -eq 'Status') {
    $status = Get-HostStreamReadiness
    Show-ReadinessSummary -Status $status
    return
}

if (-not (Test-IsAdministrator)) {
    throw 'Please run this script as Administrator (or double-click TOGGLE-AWAY-STREAM-MODE.bat).'
}

$currentScheme = Get-ActivePowerScheme
$effectiveMode = $Mode
if ($Mode -eq 'Toggle') {
    if ($currentScheme.Name -eq $PlanName) {
        $effectiveMode = 'Disable'
    } else {
        $effectiveMode = 'Enable'
    }
}

if ($effectiveMode -eq 'Enable') {
    Write-Host '[*] Enabling Away Remote Streaming Mode...' -ForegroundColor Cyan

    if (-not (Test-Path -Path $StateDir)) {
        New-Item -Path $StateDir -ItemType Directory -Force | Out-Null
    }

    if ($currentScheme.Name -ne $PlanName) {
        $stateObj = [PSCustomObject]@{
            PreviousSchemeGuid = $currentScheme.Guid
            PreviousSchemeName = $currentScheme.Name
            EnabledAtUtc       = (Get-Date).ToUniversalTime().ToString('o')
        }
        $stateObj | ConvertTo-Json | Set-Content -Path $StateFile -Encoding utf8
    }

    $awayGuid = Get-OrCreateAwayPowerScheme -Name $PlanName
    if ($PSCmdlet.ShouldProcess($PlanName, 'Activate Away Remote Streaming power settings')) {
        & powercfg /setactive $awayGuid | Out-Null

        # Plugged-in (AC) settings: never sleep, never hibernate, screen off after N min
        & powercfg /change standby-timeout-ac 0 | Out-Null
        & powercfg /change hibernate-timeout-ac 0 | Out-Null
        & powercfg /change monitor-timeout-ac $DisplayOffMinutes | Out-Null

        # Lid close action on AC = 0 (Do nothing)
        & powercfg /setacvalueindex $awayGuid 4f971e89-eebd-4455-a8de-9e59040e7347 5ca83367-6e45-459f-a27b-476b1d01c936 0 | Out-Null

        # Best-effort: Wireless Adapter Power Saving Mode on AC = 0 (Maximum Performance)
        try {
            & powercfg /setacvalueindex $awayGuid 19cbb8fa-5279-450e-9fac-8a3d5fedd0c1 12bbebe6-58d6-4636-95bb-3217ef867c1a 0 2>$null | Out-Null
        } catch {
            # Modern Standby systems may not expose this subgroup; safe to ignore
        }

        # Re-apply active scheme so index updates take effect immediately
        & powercfg /setactive $awayGuid | Out-Null

        # Ensure SunshineService is Automatic and Running so Moonlight can reach the Windows lock screen
        $sunshineSvc = Get-Service -Name 'SunshineService' -ErrorAction SilentlyContinue
        if ($null -ne $sunshineSvc) {
            if ($sunshineSvc.StartType -ne 'Automatic') {
                Set-Service -Name 'SunshineService' -StartupType Automatic
            }
            if ($sunshineSvc.Status -ne 'Running') {
                Start-Service -Name 'SunshineService'
            }
        }

        # Ensure DuoStream service (if installed) is Automatic and Running for simultaneous sessions
        $duoSvc = Get-Service -Name '*Duo*' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $duoSvc) {
            if ($duoSvc.StartType -ne 'Automatic') {
                Set-Service -Name $duoSvc.Name -StartupType Automatic
            }
            if ($duoSvc.Status -ne 'Running') {
                Start-Service -Name $duoSvc.Name
            }
        }

        # Ensure Tailscale service is running if installed
        $tsSvc = Get-Service -Name 'Tailscale' -ErrorAction SilentlyContinue
        if ($null -ne $tsSvc -and $tsSvc.Status -ne 'Running') {
            Start-Service -Name 'Tailscale'
        }
    }

    Write-Host "[+] Away Remote Streaming Mode is ON (Screen off after $DisplayOffMinutes min on AC; Never sleep; Lid close = Do nothing)." -ForegroundColor Green
    $status = Get-HostStreamReadiness
    Show-ReadinessSummary -Status $status

    Write-Host ''
    Write-Host 'Tips before leaving home:' -ForegroundColor Yellow
    Write-Host '  1. Keep the laptop plugged into AC power.' -ForegroundColor White
    Write-Host '  2. In Moonlight on the ROG Ally, connect to the Tailscale IP above.' -ForegroundColor White
    Write-Host '  3. Because SunshineService runs as a Windows service, Moonlight can unlock your Windows PIN/password screen.' -ForegroundColor White

    if ($LockNow) {
        Write-Host '[*] Locking workstation now...' -ForegroundColor Cyan
        & rundll32.exe user32.dll,LockWorkStation
    }
}
elseif ($effectiveMode -eq 'Disable') {
    Write-Host '[*] Restoring normal laptop power plan...' -ForegroundColor Cyan

    $targetGuid = '381b4222-f694-41f0-9685-ff5bb260df2e'
    $targetName = 'Balanced'

    if (Test-Path -Path $StateFile) {
        try {
            $saved = Get-Content -Path $StateFile -Raw | ConvertFrom-Json
            if ($saved.PreviousSchemeGuid) {
                $targetGuid = $saved.PreviousSchemeGuid
                $targetName = $saved.PreviousSchemeName
            }
        } catch {
            Write-Warning 'Could not read saved power scheme state; falling back to Balanced.'
        }
    }

    if ($PSCmdlet.ShouldProcess($targetName, 'Restore previous Windows power plan')) {
        & powercfg /setactive $targetGuid | Out-Null
    }

    Write-Host "[+] Restored normal power plan: $targetName" -ForegroundColor Green
    $status = Get-HostStreamReadiness
    Show-ReadinessSummary -Status $status
}
