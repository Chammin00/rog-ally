<#
.SYNOPSIS
    Phase 3 Host PC (champc) Setup for Tri-Device Sync (champc <-> ROG Ally <-> Z Fold 6).
    Installs Syncthing, Ludusavi, Microsoft PowerToys (Mouse Without Borders), and LocalSend,
    and initializes the matching C:\Sync folder tree.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$SkipApps
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

function Install-HostWingetPackage {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$PackageId
    )
    if ($PSCmdlet.ShouldProcess($PackageId, 'Install via winget')) {
        Write-Host "[*] Installing $PackageId ..." -ForegroundColor Cyan
        winget install --id $PackageId --exact --silent --accept-package-agreements --accept-source-agreements
        if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) {
            Write-Warning "winget exited with $LASTEXITCODE for $PackageId"
        }
    }
}

Write-Host '======================================================' -ForegroundColor Magenta
Write-Host '  CHAMPC - PHASE 3 TRI-DEVICE SYNC HOST SETUP' -ForegroundColor Magenta
Write-Host '======================================================' -ForegroundColor Magenta

if (-not $SkipApps) {
    $packages = @(
        'Syncthing.Syncthing',
        'mtkennerly.ludusavi',
        'Microsoft.PowerToys',
        'LocalSend.LocalSend'
    )
    foreach ($pkg in $packages) {
        Install-HostWingetPackage -PackageId $pkg
    }
}

# Create matching C:\Sync folder layout
$syncFolders = @(
    'C:\Sync\GameSaves',
    'C:\Sync\Emulation\ROMs',
    'C:\Sync\Emulation\Saves',
    'C:\Sync\Emulation\BIOS',
    'C:\Sync\Screenshots',
    'C:\Sync\DropBox-TriDevice',
    'C:\Sync\Antigravity-Config'
)

foreach ($dir in $syncFolders) {
    if (-not (Test-Path $dir)) {
        if ($PSCmdlet.ShouldProcess($dir, 'Create directory')) {
            New-Item -Path $dir -ItemType Directory -Force | Out-Null
            Write-Host "    [+] Created $dir" -ForegroundColor DarkGray
        }
    }
}

Write-Host ''
Write-Host '[+] Host PC (champc) sync stack and C:\Sync layout are ready.' -ForegroundColor Green
