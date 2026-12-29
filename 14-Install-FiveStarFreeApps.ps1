<#
.SYNOPSIS
    Phase 14: 5-Star Free ROG Ally App Stack Installer & Auditor.

.DESCRIPTION
    Installs and configures the top free, zero-bloat ROG Ally upgrades via winget and GitHub:
      - Performance & Frame Pacing: RivaTuner Statistics Server (RTSS), HWiNFO64, Special K, OptiScaler (FSR 3.1/XeSS/FG)
      - Console UX & Quick Resume: Nyrna (process suspend/resume), AntiMicroX (gamepad desktop mouse/keyboard)
      - Storage & Maintenance: CompactGUI (LZX game compression), WizTree (2s SSD visualizer), UniGetUI (1-click updater)
      - Emulation Suite (synced to C:\Sync\Emulation): RetroArch, PCSX2, PPSSPP, Cemu
      - Audio Audit: Verifies ROG Ally hardware-licensed Dolby Access / Atmos is installed (re-installs from Store if missing)

.EXAMPLE
    .\14-Install-FiveStarFreeApps.ps1
    Installs all free 5-Star apps, OptiScaler, emulation stack, and checks Dolby Access.

.EXAMPLE
    .\14-Install-FiveStarFreeApps.ps1 -SkipEmulators
    Installs only the core performance, UX, and storage utilities (skips RetroArch/PCSX2/PPSSPP/Cemu).

.EXAMPLE
    .\14-Install-FiveStarFreeApps.ps1 -StatusOnly -Json
    Returns a machine-readable JSON audit of which Phase 14 free apps are installed.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$StatusOnly,
    [switch]$Json,
    [switch]$SkipEmulators,
    [switch]$SkipOptiScaler,
    [switch]$SkipDolbyCheck,
    [string]$ToolsDir = 'C:\Tools',
    [string]$EmulationRoot = 'C:\Sync\Emulation'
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

function Get-WingetInstalledMap {
    [CmdletBinding()]
    param()
    $installed = @{}
    $wingetCmd = Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue
    if ($null -eq $wingetCmd) {
        return $installed
    }
    try {
        $lines = & winget.exe list --accept-source-agreements 2>$null
        foreach ($line in @($lines)) {
            if ($null -ne $line) {
                $installed[$line.ToString()] = $true
            }
        }
    } catch {
        # Best-effort cache; individual checks also test file paths.
    }
    return $installed
}

function Test-AppInstalled {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$PackageId,
        [string[]]$ProbePaths = @(),
        [hashtable]$WingetLines = @{}
    )
    foreach ($p in $ProbePaths) {
        if ($p -and (Test-Path -Path $p)) {
            return $true
        }
    }
    if ($WingetLines.Count -gt 0) {
        foreach ($key in $WingetLines.Keys) {
            if ($key -match [regex]::Escape($PackageId)) {
                return $true
            }
        }
    }
    return $false
}

function Install-WingetPackageSafe {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$PackageId,
        [string]$Source = 'winget'
    )
    if (-not $PSCmdlet.ShouldProcess("$Name ($PackageId)", "Install via winget ($Source)")) {
        return [PSCustomObject]@{ Name = $Name; Id = $PackageId; Status = 'Skipped (WhatIf)'; ExitCode = 0 }
    }

    $wingetCmd = Get-Command -Name 'winget.exe' -ErrorAction SilentlyContinue
    if ($null -eq $wingetCmd) {
        Write-Warning "winget.exe not found; cannot install $Name ($PackageId)."
        return [PSCustomObject]@{ Name = $Name; Id = $PackageId; Status = 'WingetMissing'; ExitCode = -1 }
    }

    Write-Host ("[*] Installing {0} ({1})..." -f $Name, $PackageId) -ForegroundColor Cyan
    $exitCode = 0
    try {
        & winget.exe install --id $PackageId --exact --source $Source --silent --accept-package-agreements --accept-source-agreements
        $exitCode = $LASTEXITCODE
    } catch {
        Write-Warning ("winget failed for {0}: {1}" -f $PackageId, $_.Exception.Message)
        return [PSCustomObject]@{ Name = $Name; Id = $PackageId; Status = 'Error'; ExitCode = 1 }
    }

    # -1978335189 (0x8A15002B) = already installed / no applicable update found
    if ($exitCode -eq 0) {
        Write-Host ("    [+] Installed {0}." -f $Name) -ForegroundColor Green
        return [PSCustomObject]@{ Name = $Name; Id = $PackageId; Status = 'Installed'; ExitCode = 0 }
    } elseif ($exitCode -eq -1978335189) {
        Write-Host ("    [+] {0} is already up to date." -f $Name) -ForegroundColor DarkGray
        return [PSCustomObject]@{ Name = $Name; Id = $PackageId; Status = 'AlreadyInstalled'; ExitCode = 0 }
    } else {
        Write-Warning ("    [!] winget returned exit code {0} for {1}." -f $exitCode, $PackageId)
        return [PSCustomObject]@{ Name = $Name; Id = $PackageId; Status = "ExitCode:$exitCode"; ExitCode = $exitCode }
    }
}

function Install-OptiScalerLatest {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$DestinationDir
    )
    if (-not $PSCmdlet.ShouldProcess($DestinationDir, 'Download latest OptiScaler release from GitHub')) {
        return [PSCustomObject]@{ Name = 'OptiScaler'; Id = 'optiscaler/OptiScaler'; Status = 'Skipped (WhatIf)'; Version = $null }
    }

    if (-not (Test-Path -Path $DestinationDir)) {
        New-Item -Path $DestinationDir -ItemType Directory -Force | Out-Null
    }

    $versionMarker = Join-Path $DestinationDir 'version.txt'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/optiscaler/OptiScaler/releases/latest' -Headers @{ 'User-Agent' = 'RogAlly-Phase14' }
        $tag = if ($null -ne $release.tag_name) { [string]$release.tag_name } else { 'latest' }
        $asset = $release.assets | Where-Object { $_.name -match '\.(7z|zip)$' } | Select-Object -First 1

        if ($null -eq $asset) {
            Write-Warning 'Could not find a .7z or .zip release asset for OptiScaler.'
            return [PSCustomObject]@{ Name = 'OptiScaler'; Id = 'optiscaler/OptiScaler'; Status = 'NoAsset'; Version = $tag }
        }

        if ((Test-Path -Path $versionMarker) -and ((Get-Content -Path $versionMarker -Raw).Trim() -eq $tag)) {
            Write-Host ("    [+] OptiScaler {0} is already staged in {1}." -f $tag, $DestinationDir) -ForegroundColor DarkGray
            return [PSCustomObject]@{ Name = 'OptiScaler'; Id = 'optiscaler/OptiScaler'; Status = 'AlreadyInstalled'; Version = $tag }
        }

        $archivePath = Join-Path $env:TEMP $asset.name
        Write-Host ("[*] Downloading OptiScaler {0} ({1})..." -f $tag, $asset.name) -ForegroundColor Cyan
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $archivePath -UseBasicParsing

        if ($asset.name -like '*.zip') {
            Expand-Archive -Path $archivePath -DestinationPath $DestinationDir -Force
        } else {
            $sevenZipCandidates = @(
                'C:\Program Files\7-Zip\7z.exe',
                'C:\Program Files (x86)\7-Zip\7z.exe'
            )
            $sevenZip = $sevenZipCandidates | Where-Object { Test-Path -Path $_ } | Select-Object -First 1
            if ($null -eq $sevenZip) {
                $cmd7z = Get-Command -Name '7z.exe' -ErrorAction SilentlyContinue
                if ($null -ne $cmd7z) { $sevenZip = $cmd7z.Source }
            }
            if ($null -ne $sevenZip) {
                & $sevenZip x $archivePath ("-o" + $DestinationDir) -y | Out-Null
            } else {
                # Fallback: keep archive in DestinationDir so user can extract after 7-Zip install
                Copy-Item -Path $archivePath -Destination (Join-Path $DestinationDir $asset.name) -Force
                Write-Warning "7-Zip not found; saved OptiScaler archive to $DestinationDir\$($asset.name)."
            }
        }

        Remove-Item -Path $archivePath -Force -ErrorAction SilentlyContinue
        Set-Content -Path $versionMarker -Value $tag -Encoding utf8

        $guidePath = Join-Path $DestinationDir 'HOW-TO-USE-OPTISCALER.txt'
        $guideText = @"
OptiScaler $tag (Staged by Phase 14)
====================================
1. Copy the OptiScaler files from this folder into a game's executable directory
   (next to the main .exe, e.g. Engine\Binaries\Win64 for Unreal games).
2. Run setup_windows.bat inside the game folder to pick your hook DLL (dxgi.dll,
   winmm.dll, or dbghelp.dll) and target upscaler (FSR 3.1 / XeSS + Frame Gen).
3. Press INSERT in-game to open the OptiScaler overlay.
NOTE: Do NOT drop OptiScaler into competitive multiplayer games with kernel anti-cheat.
"@
        Set-Content -Path $guidePath -Value $guideText -Encoding utf8
        Write-Host ("    [+] OptiScaler {0} ready at {1}." -f $tag, $DestinationDir) -ForegroundColor Green
        return [PSCustomObject]@{ Name = 'OptiScaler'; Id = 'optiscaler/OptiScaler'; Status = 'Installed'; Version = $tag }
    } catch {
        Write-Warning ("OptiScaler download failed: {0}" -f $_.Exception.Message)
        return [PSCustomObject]@{ Name = 'OptiScaler'; Id = 'optiscaler/OptiScaler'; Status = 'Error'; Version = $null }
    }
}

function Initialize-EmulationSyncFolders {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$RootPath
    )
    $subDirs = @(
        'ROMs\PS2',
        'ROMs\PSP',
        'ROMs\WiiU',
        'ROMs\GameCube',
        'ROMs\N64',
        'ROMs\PS1',
        'ROMs\SNES',
        'ROMs\GBA',
        'ROMs\Genesis',
        'Saves',
        'BIOS'
    )
    if ($PSCmdlet.ShouldProcess($RootPath, 'Create tri-device emulation subfolders')) {
        foreach ($rel in $subDirs) {
            $full = Join-Path $RootPath $rel
            if (-not (Test-Path -Path $full)) {
                New-Item -Path $full -ItemType Directory -Force | Out-Null
            }
        }
    }
}

function Get-DolbyAccessState {
    [CmdletBinding()]
    param()
    $pkg = Get-AppxPackage -Name '*Dolby*' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $pkg) {
        return [PSCustomObject]@{ Installed = $true; Name = $pkg.Name; Version = [string]$pkg.Version }
    }
    return [PSCustomObject]@{ Installed = $false; Name = 'DolbyAccess'; Version = $null }
}

function Get-Phase14Catalog {
    [CmdletBinding()]
    param()
    $localAppData = $env:LOCALAPPDATA
    $programFiles = $env:ProgramFiles
    $programFilesX86 = ${env:ProgramFiles(x86)}

    return @(
        [PSCustomObject]@{
            Category   = 'Performance'
            Name       = 'RivaTuner Statistics Server (RTSS)'
            Id         = 'Guru3D.RTSS'
            ProbePaths = @(
                (Join-Path $programFilesX86 'RivaTuner Statistics Server\RTSS.exe'),
                (Join-Path $programFiles 'RivaTuner Statistics Server\RTSS.exe')
            )
            IsEmulator = $false
        }
        [PSCustomObject]@{
            Category   = 'Performance'
            Name       = 'HWiNFO64'
            Id         = 'REALiX.HWiNFO'
            ProbePaths = @(
                (Join-Path $programFiles 'HWiNFO64\HWiNFO64.EXE')
            )
            IsEmulator = $false
        }
        [PSCustomObject]@{
            Category   = 'Performance'
            Name       = 'Special K'
            Id         = 'SpecialK.SpecialK'
            ProbePaths = @(
                (Join-Path $localAppData 'Programs\Special K\SKIF.exe'),
                (Join-Path $programFiles 'Special K\SKIF.exe')
            )
            IsEmulator = $false
        }
        [PSCustomObject]@{
            Category   = 'ConsoleUX'
            Name       = 'Nyrna (Quick Resume Suspend)'
            Id         = 'KristenMcWilliam.Nyrna'
            ProbePaths = @(
                (Join-Path $localAppData 'Programs\Nyrna\nyrna.exe'),
                (Join-Path $programFiles 'Nyrna\nyrna.exe')
            )
            IsEmulator = $false
        }
        [PSCustomObject]@{
            Category   = 'ConsoleUX'
            Name       = 'AntiMicroX (Gamepad Desktop Mouse)'
            Id         = 'AntiMicroX.antimicrox'
            ProbePaths = @(
                (Join-Path $programFiles 'AntiMicroX\bin\antimicrox.exe'),
                (Join-Path $programFilesX86 'AntiMicroX\bin\antimicrox.exe')
            )
            IsEmulator = $false
        }
        [PSCustomObject]@{
            Category   = 'Storage'
            Name       = 'CompactGUI (Game Compression)'
            Id         = 'IridiumIO.CompactGUI'
            ProbePaths = @(
                (Join-Path $localAppData 'Programs\CompactGUI\CompactGUI.exe'),
                (Join-Path $programFiles 'CompactGUI\CompactGUI.exe')
            )
            IsEmulator = $false
        }
        [PSCustomObject]@{
            Category   = 'Storage'
            Name       = 'WizTree (SSD Visualizer)'
            Id         = 'AntibodySoftware.WizTree'
            ProbePaths = @(
                (Join-Path $programFiles 'WizTree\WizTree64.exe'),
                (Join-Path $programFilesX86 'WizTree\WizTree.exe')
            )
            IsEmulator = $false
        }
        [PSCustomObject]@{
            Category   = 'Maintenance'
            Name       = 'UniGetUI (1-Click App Updater)'
            Id         = 'Devolutions.UniGetUI'
            ProbePaths = @(
                (Join-Path $localAppData 'Programs\UniGetUI\UniGetUI.exe'),
                (Join-Path $programFiles 'UniGetUI\UniGetUI.exe')
            )
            IsEmulator = $false
        }
        [PSCustomObject]@{
            Category   = 'Emulation'
            Name       = 'RetroArch'
            Id         = 'Libretro.RetroArch'
            ProbePaths = @(
                'C:\RetroArch-Win64\retroarch.exe',
                (Join-Path $env:APPDATA 'RetroArch\retroarch.exe'),
                (Join-Path $programFiles 'RetroArch\retroarch.exe')
            )
            IsEmulator = $true
        }
        [PSCustomObject]@{
            Category   = 'Emulation'
            Name       = 'PCSX2 (PS2)'
            Id         = 'PCSX2Team.PCSX2'
            ProbePaths = @(
                (Join-Path $localAppData 'Programs\PCSX2\pcsx2-qt.exe'),
                (Join-Path $programFiles 'PCSX2\pcsx2-qt.exe')
            )
            IsEmulator = $true
        }
        [PSCustomObject]@{
            Category   = 'Emulation'
            Name       = 'PPSSPP (PSP)'
            Id         = 'PPSSPPTeam.PPSSPP'
            ProbePaths = @(
                (Join-Path $programFiles 'PPSSPP\PPSSPPWindows64.exe'),
                (Join-Path $localAppData 'Programs\PPSSPP\PPSSPPWindows64.exe')
            )
            IsEmulator = $true
        }
        [PSCustomObject]@{
            Category   = 'Emulation'
            Name       = 'Cemu (Wii U)'
            Id         = 'Cemu.Cemu'
            ProbePaths = @(
                (Join-Path $programFiles 'Cemu\Cemu.exe'),
                (Join-Path $localAppData 'Programs\Cemu\Cemu.exe')
            )
            IsEmulator = $true
        }
    )
}

function Get-Phase14Audit {
    [CmdletBinding()]
    param(
        [string]$ToolsPath,
        [switch]$ExcludeEmulators
    )
    $wingetMap = Get-WingetInstalledMap
    $catalog = Get-Phase14Catalog
    if ($ExcludeEmulators) {
        $catalog = @($catalog | Where-Object { -not $_.IsEmulator })
    }

    $items = @()
    foreach ($entry in $catalog) {
        $found = Test-AppInstalled -PackageId $entry.Id -ProbePaths $entry.ProbePaths -WingetLines $wingetMap
        $items += [PSCustomObject]@{
            Category  = $entry.Category
            Name      = $entry.Name
            Id        = $entry.Id
            Installed = $found
        }
    }

    $optiDir = Join-Path $ToolsPath 'OptiScaler'
    $optiMarker = Join-Path $optiDir 'version.txt'
    $optiFound = (Test-Path -Path $optiMarker)
    $items += [PSCustomObject]@{
        Category  = 'Performance'
        Name      = 'OptiScaler (FSR 3.1 / XeSS / FG)'
        Id        = 'optiscaler/OptiScaler'
        Installed = $optiFound
    }

    $dolby = Get-DolbyAccessState
    $items += [PSCustomObject]@{
        Category  = 'Audio'
        Name      = 'Dolby Access (Ally Atmos License)'
        Id        = '9N0866FS04W8'
        Installed = $dolby.Installed
    }

    $installedCount = @($items | Where-Object { $_.Installed }).Count
    $totalCount = @($items).Count

    return [PSCustomObject]@{
        Hostname       = $env:COMPUTERNAME
        Timestamp      = (Get-Date).ToString('o')
        InstalledCount = $installedCount
        TotalCount     = $totalCount
        Items          = $items
    }
}

# --- Status-Only Audit Mode ---
if ($StatusOnly) {
    $audit = Get-Phase14Audit -ToolsPath $ToolsDir -ExcludeEmulators:$SkipEmulators
    if ($Json) {
        $audit | ConvertTo-Json -Depth 6
    } else {
        Write-Host ("=== Phase 14 Free 5-Star Apps Audit ({0}) : {1}/{2} installed ===" -f $audit.Hostname, $audit.InstalledCount, $audit.TotalCount) -ForegroundColor Cyan
        foreach ($item in $audit.Items) {
            $tag = if ($item.Installed) { '[OK]     ' } else { '[MISSING]' }
            $color = if ($item.Installed) { 'Green' } else { 'Yellow' }
            Write-Host ("  {0} [{1}] {2} ({3})" -f $tag, $item.Category, $item.Name, $item.Id) -ForegroundColor $color
        }
    }
    exit 0
}

# --- Full Install Mode ---
Write-Host '================================================================' -ForegroundColor Cyan
Write-Host '  Phase 14: 5-STAR FREE ROG ALLY APP STACK INSTALLER' -ForegroundColor Cyan
Write-Host '================================================================' -ForegroundColor Cyan

if (-not (Test-IsAdministrator)) {
    Write-Warning 'Running without Administrator elevation. Some installers (RTSS/HWiNFO/WizTree) may prompt for UAC.'
}

if (-not (Test-Path -Path $ToolsDir)) {
    New-Item -Path $ToolsDir -ItemType Directory -Force | Out-Null
}

$catalog = Get-Phase14Catalog
if ($SkipEmulators) {
    $catalog = @($catalog | Where-Object { -not $_.IsEmulator })
}

$results = @()
foreach ($app in $catalog) {
    $res = Install-WingetPackageSafe -Name $app.Name -PackageId $app.Id
    $results += $res
}

if (-not $SkipOptiScaler) {
    $optiRes = Install-OptiScalerLatest -DestinationDir (Join-Path $ToolsDir 'OptiScaler')
    $results += $optiRes
}

if (-not $SkipEmulators) {
    Write-Host ("[*] Ensuring Syncthing emulation folder tree at {0}..." -f $EmulationRoot) -ForegroundColor Cyan
    Initialize-EmulationSyncFolders -RootPath $EmulationRoot
    Write-Host '    [+] Emulation ROM/Save/BIOS subfolders verified.' -ForegroundColor Green
}

if (-not $SkipDolbyCheck) {
    Write-Host '[*] Auditing ROG Ally Dolby Access / Atmos audio app...' -ForegroundColor Cyan
    $dolbyState = Get-DolbyAccessState
    if ($dolbyState.Installed) {
        Write-Host ("    [+] Dolby Access detected ({0} v{1})." -f $dolbyState.Name, $dolbyState.Version) -ForegroundColor Green
    } else {
        Write-Host '    [!] Dolby Access not found; attempting Microsoft Store install (9N0866FS04W8)...' -ForegroundColor Yellow
        $dolbyRes = Install-WingetPackageSafe -Name 'Dolby Access' -PackageId '9N0866FS04W8' -Source 'msstore'
        $results += $dolbyRes
    }
}

# Write Playnite 5-Star Theme & Plugin Quick-Checklist
$playniteGuidePath = Join-Path $ToolsDir 'Playnite-5Star-Plugins.txt'
$playniteGuide = @"
Playnite 5-Star Free Console Makeover Checklist
===============================================
Open Playnite Desktop -> Add-ons (F9) -> Browse:

1. Fullscreen Themes (pick 1):
   - PS5ish (clean PlayStation 5 console look)
   - Ubiquity (crisp high-contrast handheld UI)
   - Hero (minimalist SteamOS / Switch aesthetic)

2. Essential Free Plugins:
   - Extra Metadata Loader (game logos + micro-trailers)
   - SuccessStory (unified achievements across Steam/Xbox/Emulators)
   - HowLongToBeat (completion time estimates right on the game card)
   - Playnite Sounds (console UI click/whoosh audio + background music)
   - DuplicateHider (merges Steam/Xbox/Epic duplicates cleanly)

3. RTSS + HWiNFO64 SteamOS-Style Top Bar:
   - Open HWiNFO64 (Sensors-only -> Configure -> OSD (RTSS) tab)
   - Enable: FPS, Frametime, CPU Package Power / Battery Charge Rate (W), GPU Temp, Battery %
   - In RTSS: enable 'Show Own Statistics' and set 'Framerate Limit' (e.g. 40, 48, or 60) for smooth VRR.
"@
if ($PSCmdlet.ShouldProcess($playniteGuidePath, 'Write Playnite & RTSS 5-Star checklist')) {
    Set-Content -Path $playniteGuidePath -Value $playniteGuide -Encoding utf8
}

# Save final audit snapshot
$finalAudit = Get-Phase14Audit -ToolsPath $ToolsDir -ExcludeEmulators:$SkipEmulators
$manifestPath = Join-Path $ToolsDir 'phase14-apps-status.json'
if ($PSCmdlet.ShouldProcess($manifestPath, 'Save Phase 14 install manifest')) {
    $finalAudit | ConvertTo-Json -Depth 6 | Set-Content -Path $manifestPath -Encoding utf8
}

Write-Host ''
Write-Host '================================================================' -ForegroundColor Green
Write-Host ("  Phase 14 Complete: {0}/{1} Free 5-Star Apps Ready on {2}" -f $finalAudit.InstalledCount, $finalAudit.TotalCount, $finalAudit.Hostname) -ForegroundColor Green
Write-Host ("  OptiScaler staged : {0}\OptiScaler" -f $ToolsDir) -ForegroundColor White
Write-Host ("  Playnite & RTSS   : {0}" -f $playniteGuidePath) -ForegroundColor White
Write-Host ("  Status Manifest   : {0}" -f $manifestPath) -ForegroundColor White
Write-Host '================================================================' -ForegroundColor Green

if ($Json) {
    $finalAudit | ConvertTo-Json -Depth 6
}
