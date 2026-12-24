<#
.SYNOPSIS
    Finalizes Syncthing firewall/addresses on CHAMASUS and imports synced
    Antigravity skills & rules from C:\Sync\Antigravity-Config.
#>
[CmdletBinding(SupportsShouldProcess)]
param()

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

$st = (Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\Syncthing*" -Recurse -Filter 'syncthing.exe' -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
if (-not $st) { $st = (Get-Command syncthing -ErrorAction SilentlyContinue).Source }

if (-not (Get-Process -Name syncthing -ErrorAction SilentlyContinue)) {
    Start-ScheduledTask -TaskName 'SyncthingAutoStart' -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3
}

$pcId = '456OGME-VSY2FA3-E3FUMMK-4LJRWER-N3QQNVJ-GFNPN33-L5I64WO-PFPUZQG'
& $st cli config devices $pcId addresses add 'tcp://100.82.93.43:22000' 2>&1 | Out-Null
& $st cli config devices $pcId addresses add 'dynamic' 2>&1 | Out-Null

if (-not (Get-NetFirewallRule -DisplayName 'Syncthing Sync TCP' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName 'Syncthing Sync TCP' -Direction Inbound -Protocol TCP -LocalPort 22000 -Action Allow | Out-Null
    New-NetFirewallRule -DisplayName 'Syncthing Sync UDP' -Direction Inbound -Protocol UDP -LocalPort 22000 -Action Allow | Out-Null
    Write-Host '[+] Opened Windows Firewall TCP/UDP 22000 for Syncthing.' -ForegroundColor Green
}

Start-Sleep -Seconds 5
$conns = & $st cli show connections | ConvertFrom-Json
$pcConn = $conns.connections.$pcId
Write-Host ("[*] CHAMPC Syncthing Connected: " + $pcConn.connected + " (" + $pcConn.address + ")") -ForegroundColor Cyan

if (Test-Path 'C:\Sync\Antigravity-Config\skills') {
    $syncScript = Join-Path $ScriptDir 'Sync-AntigravityConfig.ps1'
    if (Test-Path $syncScript) {
        & $syncScript -Mode Import
        Write-Host '[+] Imported Antigravity skills & rules on CHAMASUS.' -ForegroundColor Green
    }
}
