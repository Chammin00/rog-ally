<#
.SYNOPSIS
    Phase 6: Windows 11 7-inch Handheld Touch UX + Unified Ally Command Hub.
    - Enables Auto-Popup Touch Keyboard, comfortable File Explorer touch spacing,
      3/4-finger touch gestures, and touch visual feedback.
    - Registers Playnite Fullscreen to auto-launch at logon (console boot).
    - Builds C:\Tools\AllyHub with clean shortcuts for Xbox, Steam, Antigravity,
      Chrome, Google Drive, Moonlight, RetroArch, Dolphin, PCSX2, PPSSPP, and G-Helper
      so Playnite can import all of them as big controller-friendly tiles in one scan.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$SkipPlayniteAutoStart
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

function Set-RegSafe {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)]$Value,
        [string]$Type = 'DWord'
    )
    try {
        if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
        New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
    } catch {
        Write-Warning "Skipped protected registry value $Path\$Name ($($_.Exception.Message))"
    }
}

function New-HubShortcut {
    param(
        [Parameter(Mandatory)][string]$Folder,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$TargetPath,
        [string]$Arguments = '',
        [string]$WorkingDirectory = ''
    )
    $lnkPath = Join-Path $Folder "$Name.lnk"
    $ws = New-Object -ComObject WScript.Shell
    $sc = $ws.CreateShortcut($lnkPath)
    $sc.TargetPath = $TargetPath
    if ($Arguments) { $sc.Arguments = $Arguments }
    if ($WorkingDirectory) { $sc.WorkingDirectory = $WorkingDirectory }
    $sc.Save()
    Write-Host "    [+] Hub tile shortcut ready: $Name" -ForegroundColor Green
}

Write-Host '======================================================' -ForegroundColor Magenta
Write-Host '  CHAMASUS - PHASE 6 TOUCH UX & UNIFIED ALLY HUB' -ForegroundColor Magenta
Write-Host '======================================================' -ForegroundColor Magenta

# 1. Windows 11 7-inch Handheld Touch & Navigation UX
Write-Host '[*] Applying Windows 11 7-inch Touch & Navigation UX...' -ForegroundColor Cyan

# Auto-show Touch Keyboard when tapping text inputs with no physical keyboard attached
Set-RegSafe -Path 'HKCU:\Software\Microsoft\TabletTip\1.7' -Name 'EnableDesktopModeAutoInvoke' -Value 1
Set-RegSafe -Path 'HKCU:\Software\Microsoft\TabletTip\1.7' -Name 'TipbandDesiredVisibility' -Value 1
Set-RegSafe -Path 'HKCU:\Software\Microsoft\TabletTip\1.7' -Name 'KeyboardLayoutPreference' -Value 1

# Larger thumb-friendly row spacing in File Explorer (disable Compact Mode)
Set-RegSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'UseCompactMode' -Value 0

# Enable touch visual feedback & 3/4-finger touch gestures
Set-RegSafe -Path 'HKCU:\Control Panel\Cursors' -Name 'ContactVisualization' -Value 1
Set-RegSafe -Path 'HKCU:\Control Panel\Cursors' -Name 'GestureVisualization' -Value 31

# Enable Snap Assist & easy window management
Set-RegSafe -Path 'HKCU:\Control Panel\Desktop' -Name 'WindowArrangementActive' -Value '1' -Type 'String'

Write-Host '[+] Touch keyboard auto-popup, Explorer touch spacing, and gesture feedback enabled.' -ForegroundColor Green

# 2. Register Playnite Fullscreen auto-launch at logon
$playniteFs = Join-Path $env:LOCALAPPDATA 'Playnite\Playnite.FullscreenApp.exe'
if ((-not $SkipPlayniteAutoStart) -and (Test-Path $playniteFs)) {
    if ($PSCmdlet.ShouldProcess('PlayniteFullscreenAutoStart', 'Register logon Scheduled Task')) {
        $act = New-ScheduledTaskAction -Execute $playniteFs -WorkingDirectory (Split-Path -Parent $playniteFs)
        $trg = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
        $trg.Delay = 'PT5S'
        $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Seconds 0)
        Register-ScheduledTask -TaskName 'PlayniteFullscreenAutoStart' -Action $act -Trigger $trg -Settings $set -Force | Out-Null
        Write-Host '[+] Playnite Fullscreen set to auto-launch 5s after logon.' -ForegroundColor Green
    }
}

# 3. Build Unified C:\Tools\AllyHub Shortcuts (for 1-click Playnite import + touch access)
Write-Host '[*] Building Unified Ally Command Hub (C:\Tools\AllyHub)...' -ForegroundColor Cyan
$hubDir = 'C:\Tools\AllyHub'
if (-not (Test-Path $hubDir)) { New-Item -Path $hubDir -ItemType Directory -Force | Out-Null }

# Xbox App (UWP)
New-HubShortcut -Folder $hubDir -Name 'Xbox' -TargetPath 'explorer.exe' -Arguments 'shell:AppsFolder\Microsoft.GamingApp_8wekyb3d8bbwe!Microsoft.Xbox.App'

# Google Drive (Antigravity Workspace)
$gdPath = if (Test-Path 'G:\My Drive\Antigravity') { 'G:\My Drive\Antigravity' } else { 'G:\My Drive' }
New-HubShortcut -Folder $hubDir -Name 'Google Drive' -TargetPath 'explorer.exe' -Arguments "`"$gdPath`""

# Dynamically locate installed desktop apps
$appCandidates = @(
    @{ Name = 'Steam';       Paths = @('C:\Program Files (x86)\Steam\steam.exe', 'C:\Program Files\Steam\steam.exe'); Args = '-bigpicture' },
    @{ Name = 'Antigravity'; Paths = @("$env:LOCALAPPDATA\Programs\Antigravity\Antigravity.exe", "$env:ProgramFiles\Antigravity\Antigravity.exe"); Args = '' },
    @{ Name = 'Chrome';      Paths = @('C:\Program Files\Google\Chrome\Application\chrome.exe', 'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe'); Args = '--start-maximized' },
    @{ Name = 'Moonlight';   Paths = @('C:\Program Files\Moonlight Game Streaming\Moonlight.exe', "$env:LOCALAPPDATA\Programs\Moonlight\Moonlight.exe"); Args = '' },
    @{ Name = 'RetroArch';   Paths = @('C:\RetroArch-Win64\retroarch.exe'); Args = '' },
    @{ Name = 'Dolphin';     Paths = @('C:\Emulators\Dolphin\Dolphin-x64\Dolphin.exe'); Args = '' },
    @{ Name = 'PCSX2';       Paths = @("$env:LOCALAPPDATA\Programs\PCSX2\pcsx2-qt.exe", 'C:\Program Files\PCSX2\pcsx2-qt.exe'); Args = '' },
    @{ Name = 'G-Helper';    Paths = @('C:\Tools\G-Helper\GHelper.exe'); Args = '' }
)

foreach ($app in $appCandidates) {
    $found = $null
    foreach ($p in $app.Paths) {
        if (Test-Path $p) { $found = $p; break }
    }
    if ($null -ne $found) {
        New-HubShortcut -Folder $hubDir -Name $app.Name -TargetPath $found -Arguments $app.Args -WorkingDirectory (Split-Path -Parent $found)
    }
}

# PPSSPP (WinGet portable)
$ppssppExe = (Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\PPSSPPTeam.PPSSPP*" -Recurse -Filter 'PPSSPPWindows64.exe' -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
if ($ppssppExe) {
    New-HubShortcut -Folder $hubDir -Name 'PPSSPP' -TargetPath $ppssppExe -WorkingDirectory (Split-Path -Parent $ppssppExe)
}

# Create Desktop shortcut to Ally Hub folder
$desktop = [Environment]::GetFolderPath('Desktop')
New-HubShortcut -Folder $desktop -Name 'Ally Command Hub' -TargetPath 'explorer.exe' -Arguments "`"$hubDir`""

Write-Host ''
Write-Host '======================================================' -ForegroundColor Green
Write-Host '  PHASE 6 COMPLETE!' -ForegroundColor Green
Write-Host '  Next in Playnite (Desktop mode, 10 seconds):' -ForegroundColor White
Write-Host '   -> Menu -> Add Game -> Scan Automatically -> select C:\Tools\AllyHub' -ForegroundColor White
Write-Host '   -> All your apps (Xbox, Steam, Antigravity, Chrome, Google Drive,' -ForegroundColor White
Write-Host '      Moonlight, RetroArch, Dolphin, PCSX2, PPSSPP) become big' -ForegroundColor White
Write-Host '      controller-selectable tiles in Playnite Fullscreen!' -ForegroundColor White
Write-Host '======================================================' -ForegroundColor Green
