<#
.SYNOPSIS
    Phase 11: Fetch & Stage All ROG Ally / Host Enhancement Tools Locally.

.DESCRIPTION
    Downloads the latest official GitHub release assets for:
      - DuoStream (DuoStream/Duo) -> C:\Tools\RogAllyEnhancements\DuoStream\
      - OptiScaler (optiscaler/OptiScaler) -> C:\Tools\RogAllyEnhancements\OptiScaler\ (auto-extracted)
      - Virtual Display Driver x64 (VirtualDrivers/Virtual-Display-Driver) -> C:\Tools\RogAllyEnhancements\VirtualDisplayDriver\
      - Playnite Fullscreen Installer (JosefNemec/Playnite) -> C:\Tools\RogAllyEnhancements\Playnite\
    Saves a manifest.json with versions, file paths, and SHA-256 checksums so
    the Command Center UI can track and launch every staged tool.

.EXAMPLE
    .\11-Fetch-EnhancementTools.ps1
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$TargetRoot = 'C:\Tools\RogAllyEnhancements',
    [switch]$ForceRedownload
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

if (-not (Test-Path -Path $TargetRoot)) {
    New-Item -Path $TargetRoot -ItemType Directory -Force | Out-Null
}

$headers = @{ 'User-Agent' = 'RogAllyCommandCenter' }

$catalog = @(
    [PSCustomObject]@{
        Id            = 'duostream'
        Name          = 'DuoStream'
        Repo          = 'DuoStream/Duo'
        AssetPattern  = '^Duo\.exe$'
        Folder        = 'DuoStream'
        Extract       = $false
        Notes         = 'Run as Administrator to create independent background streaming sessions.'
    },
    [PSCustomObject]@{
        Id            = 'optiscaler'
        Name          = 'OptiScaler'
        Repo          = 'optiscaler/OptiScaler'
        AssetPattern  = '\.(7z|zip)$'
        Folder        = 'OptiScaler'
        Extract       = $true
        Notes         = 'Single-player upscaler/frame-gen swapper (FSR 3.1 / XeSS / DLSS). Never inject into anti-cheat online games.'
    },
    [PSCustomObject]@{
        Id            = 'vdd'
        Name          = 'Virtual Display Driver (x64)'
        Repo          = 'VirtualDrivers/Virtual-Display-Driver'
        AssetPattern  = 'VirtualDisplayDriver-x64.*\.zip$'
        Folder        = 'VirtualDisplayDriver'
        Extract       = $true
        Notes         = 'Lightweight x64 indirect display driver for lid-closed & auto-resolution streaming.'
    },
    [PSCustomObject]@{
        Id            = 'playnite'
        Name          = 'Playnite Fullscreen Launcher'
        Repo          = 'JosefNemec/Playnite'
        AssetPattern  = '^Playnite.*\.exe$'
        Folder        = 'Playnite'
        Extract       = $false
        Notes         = 'Unified console-style fullscreen launcher for Steam, Xbox, Epic, and Emulators.'
    }
)

$manifestItems = New-Object System.Collections.ArrayList

foreach ($item in $catalog) {
    $destDir = Join-Path $TargetRoot $item.Folder
    if (-not (Test-Path -Path $destDir)) {
        New-Item -Path $destDir -ItemType Directory -Force | Out-Null
    }

    Write-Host ("[*] Checking latest release for {0} ({1})..." -f $item.Name, $item.Repo) -ForegroundColor Cyan
    $rel = Invoke-RestMethod -Uri ("https://api.github.com/repos/{0}/releases/latest" -f $item.Repo) -Headers $headers -TimeoutSec 15
    $asset = $rel.assets | Where-Object { $_.name -match $item.AssetPattern } | Select-Object -First 1
    if ($null -eq $asset) {
        Write-Warning ("No matching asset found for {0} (pattern: {1})" -f $item.Name, $item.AssetPattern)
        continue
    }

    $destFile = Join-Path $destDir $asset.name
    $needsDownload = $ForceRedownload -or (-not (Test-Path -Path $destFile)) -or ((Get-Item -Path $destFile).Length -ne $asset.size)

    if ($needsDownload) {
        if ($PSCmdlet.ShouldProcess($destFile, ("Download {0} ({1:N1} MB)" -f $asset.name, ($asset.size / 1MB)))) {
            Write-Host ("    Downloading {0} ({1:N1} MB)..." -f $asset.name, ($asset.size / 1MB)) -ForegroundColor Yellow
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $destFile -Headers $headers -UseBasicParsing
            Write-Host ("    [+] Saved: {0}" -f $destFile) -ForegroundColor Green
        }
    } else {
        Write-Host ("    [+] Already staged (size verified): {0}" -f $destFile) -ForegroundColor Green
    }

    $extractedDir = $null
    if ($item.Extract -and (Test-Path -Path $destFile)) {
        $extractedDir = Join-Path $destDir 'extracted'
        if ($ForceRedownload -or (-not (Test-Path -Path $extractedDir)) -or (@(Get-ChildItem -Path $extractedDir -ErrorAction SilentlyContinue).Count -eq 0)) {
            if (-not (Test-Path -Path $extractedDir)) {
                New-Item -Path $extractedDir -ItemType Directory -Force | Out-Null
            }
            Write-Host ("    Extracting to {0}..." -f $extractedDir) -ForegroundColor Yellow
            if ($destFile -like '*.zip') {
                Expand-Archive -Path $destFile -DestinationPath $extractedDir -Force
            } else {
                & tar -xf $destFile -C $extractedDir
                if ($LASTEXITCODE -ne 0) {
                    Write-Warning ("tar returned exit code $LASTEXITCODE while extracting $destFile")
                }
            }
            Write-Host ("    [+] Extracted cleanly.") -ForegroundColor Green
        } else {
            Write-Host ("    [+] Already extracted: {0}" -f $extractedDir) -ForegroundColor Green
        }
    }

    $sha256 = ''
    if (Test-Path -Path $destFile) {
        $sha256 = (Get-FileHash -Path $destFile -Algorithm SHA256).Hash
    }

    [void]$manifestItems.Add([PSCustomObject]@{
        id           = $item.Id
        name         = $item.Name
        repo         = $item.Repo
        version      = $rel.tag_name
        releaseUrl   = $rel.html_url
        fileName     = $asset.name
        filePath     = $destFile
        extractedDir = $extractedDir
        sizeMb       = [math]::Round($asset.size / 1MB, 2)
        sha256       = $sha256
        notes        = $item.Notes
        stagedAtUtc  = (Get-Date).ToUniversalTime().ToString('o')
    })
}

$manifestObj = [PSCustomObject]@{
    rootDir   = $TargetRoot
    updatedAt = (Get-Date).ToUniversalTime().ToString('o')
    tools     = @($manifestItems)
}
$manifestPath = Join-Path $TargetRoot 'manifest.json'
$manifestObj | ConvertTo-Json -Depth 6 | Set-Content -Path $manifestPath -Encoding utf8
Write-Host ''
Write-Host ("[+] All enhancement tools staged under {0}" -f $TargetRoot) -ForegroundColor Green
Write-Host ("[+] Manifest saved: {0}" -f $manifestPath) -ForegroundColor Green
