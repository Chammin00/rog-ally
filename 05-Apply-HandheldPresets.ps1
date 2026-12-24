<#
.SYNOPSIS
    Phase 5 Handheld Presets for CHAMASUS (ROG Ally).
    Configures G-Helper (80% Battery Limit, RGB off while sleeping),
    trims PowerToys to lean Mouse Without Borders mode, wires Ludusavi
    to C:\Sync\GameSaves, and creates a Playnite Fullscreen shortcut.
#>
[CmdletBinding(SupportsShouldProcess)]
param()

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

Write-Host '======================================================' -ForegroundColor Magenta
Write-Host '  CHAMASUS - PHASE 5 HANDHELD PRESETS' -ForegroundColor Magenta
Write-Host '======================================================' -ForegroundColor Magenta

# 0. Ensure OpenSSH Server is running and allowed over Tailscale + Local LAN
if ($PSCmdlet.ShouldProcess('OpenSSH Firewall & sshd', 'Allow Tailscale/LAN TCP 22 and start sshd')) {
    $tsRule = Get-NetFirewallRule -Name 'OpenSSH-Tailscale-In-TCP' -ErrorAction SilentlyContinue
    if ($null -eq $tsRule) {
        New-NetFirewallRule -Name 'OpenSSH-Tailscale-In-TCP' -DisplayName 'OpenSSH Server (Tailscale + LAN)' -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 -RemoteAddress @('100.64.0.0/10', 'LocalSubnet') -Profile Any | Out-Null
        Write-Host '[+] Added Tailscale + LAN firewall rule for SSH (TCP 22).' -ForegroundColor Green
    } else {
        Set-NetFirewallRule -Name 'OpenSSH-Tailscale-In-TCP' -Enabled True -Profile Any -RemoteAddress @('100.64.0.0/10', 'LocalSubnet') | Out-Null
        Write-Host '[+] Verified Tailscale + LAN firewall rule for SSH (TCP 22).' -ForegroundColor Green
    }
    Set-Service -Name sshd -StartupType Automatic -ErrorAction SilentlyContinue
    Start-Service -Name sshd -ErrorAction SilentlyContinue
    Write-Host ('[+] sshd status: ' + (Get-Service -Name sshd).Status) -ForegroundColor Green
}

# 1. G-Helper: 80% Battery Charge Limit + RGB off during sleep
$ghDir = Join-Path $env:APPDATA 'GHelper'
$ghCfgPath = Join-Path $ghDir 'config.json'
if ($PSCmdlet.ShouldProcess($ghCfgPath, 'Set 80% battery limit and sleep RGB off')) {
    if (-not (Test-Path $ghDir)) { New-Item -Path $ghDir -ItemType Directory -Force | Out-Null }
    $ghCfg = @{}
    if (Test-Path $ghCfgPath) {
        try {
            $parsed = Get-Content -Path $ghCfgPath -Raw | ConvertFrom-Json
            foreach ($prop in $parsed.PSObject.Properties) {
                $ghCfg[$prop.Name] = $prop.Value
            }
        } catch {
            Write-Warning 'Existing G-Helper config.json could not be parsed; creating fresh preset.'
        }
    }
    $ghCfg['charge_limit'] = 80
    $ghCfg['aura_sleep'] = 0
    $ghCfg['auto_apply'] = $true
    $ghCfg | ConvertTo-Json -Depth 5 | Set-Content -Path $ghCfgPath -Encoding utf8
    Write-Host '[+] G-Helper preset written (80% charge limit, sleep RGB off).' -ForegroundColor Green
}

# 2. PowerToys: Lean Handheld Mode (keep Mouse Without Borders enabled)
$ptCfgPath = Join-Path $env:LOCALAPPDATA 'Microsoft\PowerToys\settings.json'
if ((Test-Path $ptCfgPath) -and $PSCmdlet.ShouldProcess($ptCfgPath, 'Enable Mouse Without Borders and disable unused modules')) {
    $ptJson = Get-Content -Path $ptCfgPath -Raw | ConvertFrom-Json
    if ($null -ne $ptJson.enabled) {
        foreach ($prop in $ptJson.enabled.PSObject.Properties) {
            if ($prop.Name -eq 'MouseWithoutBorders') {
                $ptJson.enabled.$($prop.Name) = $true
            } else {
                $ptJson.enabled.$($prop.Name) = $false
            }
        }
        $ptJson | ConvertTo-Json -Depth 10 | Set-Content -Path $ptCfgPath -Encoding utf8
        Write-Host '[+] PowerToys trimmed to Mouse Without Borders only (saves RAM/battery).' -ForegroundColor Green
    }
} else {
    Write-Host '[*] PowerToys settings.json not created yet; open PowerToys once then re-run.' -ForegroundColor Yellow
}

# 3. Ludusavi: Wire backup & restore path to C:\Sync\GameSaves
$ludDir = Join-Path $env:APPDATA 'ludusavi'
$ludCfgPath = Join-Path $ludDir 'config.yaml'
if ($PSCmdlet.ShouldProcess($ludCfgPath, 'Point Ludusavi backup/restore path to C:\Sync\GameSaves')) {
    if (-not (Test-Path $ludDir)) { New-Item -Path $ludDir -ItemType Directory -Force | Out-Null }
    if (Test-Path $ludCfgPath) {
        $yaml = Get-Content -Path $ludCfgPath -Raw
        $yaml = [regex]::Replace($yaml, '(?m)^(\s*path:\s*).*$', '$1"C:/Sync/GameSaves"')
        Set-Content -Path $ludCfgPath -Value $yaml -Encoding utf8
    } else {
        $minimalYaml = @"
---
backup:
  path: "C:/Sync/GameSaves"
restore:
  path: "C:/Sync/GameSaves"
"@
        Set-Content -Path $ludCfgPath -Value $minimalYaml -Encoding utf8
    }
    Write-Host '[+] Ludusavi configured to sync saves via C:\Sync\GameSaves.' -ForegroundColor Green
}

# 4. Playnite Fullscreen Desktop Shortcut
$playniteFs = Join-Path $env:LOCALAPPDATA 'Playnite\Playnite.FullscreenApp.exe'
if ((Test-Path $playniteFs) -and $PSCmdlet.ShouldProcess('Playnite Fullscreen Shortcut', 'Create on Desktop')) {
    $desktop = [Environment]::GetFolderPath('Desktop')
    $lnkPath = Join-Path $desktop 'Playnite Console Mode.lnk'
    $ws = New-Object -ComObject WScript.Shell
    $sc = $ws.CreateShortcut($lnkPath)
    $sc.TargetPath = $playniteFs
    $sc.WorkingDirectory = Split-Path -Parent $playniteFs
    $sc.Save()
    Write-Host "[+] Created Desktop shortcut: $lnkPath" -ForegroundColor Green
}

Write-Host ''
Write-Host '[+] Phase 5 Handheld Presets complete! Restart G-Helper / PowerToys (or reboot) to apply.' -ForegroundColor Green
