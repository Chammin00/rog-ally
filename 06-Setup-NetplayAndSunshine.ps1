<#
.SYNOPSIS
    Phase 6: Configure 4-Player Emulator Netplay (Dolphin + RMG N64) and
    Sunshine Game Streaming (for Sony TV, Z Fold 3, Z Fold 6, and ROG Ally)
    over Local LAN and Tailscale.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$ClientOnly
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
if (-not $isAdmin) {
    throw 'Please run this script as Administrator (or double-click RUN-NETPLAY-SUNSHINE-SETUP.bat).'
}

function Set-ScopedFirewallRule {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$Name,
        [Parameter(Mandatory)]
        [string]$DisplayName,
        [Parameter(Mandatory)]
        [ValidateSet('TCP', 'UDP')]
        [string]$Protocol,
        [Parameter(Mandatory)]
        [string[]]$LocalPort
    )

    $remoteSubnets = @('LocalSubnet', '100.64.0.0/10')
    $existing = Get-NetFirewallRule -Name $Name -ErrorAction SilentlyContinue

    if ($PSCmdlet.ShouldProcess($DisplayName, 'Create or update firewall rule for LAN + Tailscale')) {
        if ($null -eq $existing) {
            New-NetFirewallRule `
                -Name $Name `
                -DisplayName $DisplayName `
                -Enabled True `
                -Direction Inbound `
                -Protocol $Protocol `
                -Action Allow `
                -LocalPort $LocalPort `
                -RemoteAddress $remoteSubnets `
                -Profile Any | Out-Null
            Write-Host ("[+] Added firewall rule: {0} ({1} {2})" -f $DisplayName, $Protocol, ($LocalPort -join ',')) -ForegroundColor Green
        } else {
            Set-NetFirewallRule `
                -Name $Name `
                -Enabled True `
                -Profile Any `
                -RemoteAddress $remoteSubnets | Out-Null
            Write-Host ("[+] Verified firewall rule: {0}" -f $DisplayName) -ForegroundColor Green
        }
    }
}

Write-Host '======================================================' -ForegroundColor Cyan
Write-Host '  PHASE 6: 4-PLAYER NETPLAY & SUNSHINE STREAMING' -ForegroundColor Cyan
Write-Host '======================================================' -ForegroundColor Cyan

# 1. Firewall rules for Dolphin NetPlay (2626) & RMG/Mupen64Plus Netplay (45000)
Set-ScopedFirewallRule -Name 'Dolphin-NetPlay-TCP' -DisplayName 'Dolphin NetPlay (LAN + Tailscale TCP)' -Protocol TCP -LocalPort @('2626')
Set-ScopedFirewallRule -Name 'Dolphin-NetPlay-UDP' -DisplayName 'Dolphin NetPlay (LAN + Tailscale UDP)' -Protocol UDP -LocalPort @('2626')
Set-ScopedFirewallRule -Name 'RMG-NetPlay-TCP'     -DisplayName 'RMG N64 Netplay (LAN + Tailscale TCP)' -Protocol TCP -LocalPort @('45000')
Set-ScopedFirewallRule -Name 'RMG-NetPlay-UDP'     -DisplayName 'RMG N64 Netplay (LAN + Tailscale UDP)' -Protocol UDP -LocalPort @('45000')

# 2. Enable all 4 GameCube controller ports in Dolphin.ini
$dolphinCfgDir = Join-Path $env:APPDATA 'Dolphin Emulator\Config'
$dolphinIni = Join-Path $dolphinCfgDir 'Dolphin.ini'
if ((Test-Path $dolphinIni) -and $PSCmdlet.ShouldProcess($dolphinIni, 'Enable GameCube controller ports 1-4')) {
    $iniText = Get-Content -Path $dolphinIni -Raw
    for ($port = 0; $port -lt 4; $port++) {
        $pattern = "(?m)^SIDevice$port\s*=\s*\d+"
        if ($iniText -match $pattern) {
            $iniText = [regex]::Replace($iniText, $pattern, "SIDevice$port = 6")
        }
    }
    Set-Content -Path $dolphinIni -Value $iniText -Encoding utf8
    Write-Host '[+] Dolphin.ini updated: GameCube Ports 1-4 enabled (Standard Controller).' -ForegroundColor Green
} else {
    Write-Host '[*] Dolphin.ini not found yet; launch Dolphin once to initialize config.' -ForegroundColor Yellow
}

# 3. Host PC only: Sunshine install + firewall rules for Moonlight (Sony TV, Z Fold 3/6, ROG Ally)
if (-not $ClientOnly) {
    Set-ScopedFirewallRule -Name 'Sunshine-Moonlight-TCP' -DisplayName 'Sunshine / Moonlight (LAN + Tailscale TCP)' -Protocol TCP -LocalPort @('47984', '47989', '47990', '48010')
    Set-ScopedFirewallRule -Name 'Sunshine-Moonlight-UDP' -DisplayName 'Sunshine / Moonlight (LAN + Tailscale UDP)' -Protocol UDP -LocalPort @('47998-48000', '48002', '48010')

    $sunshineExe = 'C:\Program Files\Sunshine\sunshine.exe'
    if (-not (Test-Path $sunshineExe)) {
        if ($PSCmdlet.ShouldProcess('LizardByte.Sunshine', 'Install via winget')) {
            Write-Host '[*] Installing LizardByte Sunshine via winget...' -ForegroundColor Yellow
            winget install --id LizardByte.Sunshine --exact --silent --accept-package-agreements --accept-source-agreements
            if ($LASTEXITCODE -ne 0) {
                Write-Warning ('winget returned exit code ' + $LASTEXITCODE + '. Verify Sunshine installation manually.')
            }
        }
    } else {
        Write-Host '[+] Sunshine is already installed.' -ForegroundColor Green
    }

    $sunshineSvc = Get-Service -Name 'SunshineService' -ErrorAction SilentlyContinue
    if ($null -ne $sunshineSvc) {
        if ($sunshineSvc.Status -ne 'Running') {
            Start-Service -Name 'SunshineService'
        }
        Write-Host ('[+] SunshineService status: ' + (Get-Service -Name 'SunshineService').Status) -ForegroundColor Green
    }
}

# 4. Print connection summary
$lanIps = @(Get-NetIPAddress -AddressFamily IPv4 | Where-Object {
    $_.InterfaceAlias -notmatch 'Loopback|vEthernet|Tailscale|VMware' -and $_.IPAddress -notlike '169.254.*'
} | Select-Object -ExpandProperty IPAddress)

$tsIp = ''
if (Get-Command tailscale -ErrorAction SilentlyContinue) {
    $tsIp = (tailscale ip -4 2>$null | Select-Object -First 1)
}

Write-Host ''
Write-Host '================ CONNECTION DETAILS ================' -ForegroundColor Cyan
Write-Host ('  LAN IP(s)      : ' + ($lanIps -join ', ')) -ForegroundColor White
if ($tsIp) {
    Write-Host ('  Tailscale IP   : ' + $tsIp) -ForegroundColor White
}
Write-Host '  Dolphin NetPlay: Port 2626 (LAN Direct or Traversal Server)' -ForegroundColor White
Write-Host '  RMG N64 Netplay: Public Server or Port 45000' -ForegroundColor White
if (-not $ClientOnly) {
    Write-Host '  Sunshine WebUI : https://localhost:47990' -ForegroundColor Green
    Write-Host '  Moonlight App  : Install on Sony TV, Z Fold 3, Z Fold 6, ROG Ally' -ForegroundColor Green
}
Write-Host '====================================================' -ForegroundColor Cyan
