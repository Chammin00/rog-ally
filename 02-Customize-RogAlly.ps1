<#
.SYNOPSIS
    Phase 2 Full Customization Suite for ASUS ROG Ally (Windows 11).
    Debloats Windows 11, configures Hibernate/handheld power profiles,
    installs G-Helper (replacing Armoury Crate SE background bloat),
    sets up Playnite, Syncthing, Ludusavi, PowerToys, LocalSend, Google Drive,
    and applies clean handheld visual polish.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$SkipDebloat,
    [switch]$SkipPower,
    [switch]$SkipGHelper,
    [switch]$KeepArmouryCrate,
    [switch]$SkipApps,
    [switch]$SkipVisuals
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Set-RegistryValueSafe {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)]$Value,
        [string]$Type = 'DWord'
    )
    if ($PSCmdlet.ShouldProcess("$Path\$Name", "Set to $Value")) {
        try {
            if (-not (Test-Path $Path)) {
                New-Item -Path $Path -Force | Out-Null
            }
            New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
        } catch {
            Write-Warning "Skipped protected registry value $Path\$Name ($($_.Exception.Message))"
        }
    }
}

function Invoke-HandheldDebloat {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    Write-Host '[*] Running Windows 11 Handheld Debloat...' -ForegroundColor Cyan

    # Safe consumer bloatware list (preserves Xbox, GamingServices, Store, AMD/ASUS drivers)
    $bloatApps = @(
        'Microsoft.BingNews',
        'Microsoft.BingWeather',
        'Microsoft.BingSearch',
        'Clipchamp.Clipchamp',
        'Microsoft.MicrosoftSolitaireCollection',
        'MicrosoftTeams',
        'MSTeams',
        'Microsoft.WindowsFeedbackHub',
        'Microsoft.GetHelp',
        'Microsoft.Getstarted',
        'Microsoft.People',
        'Microsoft.Todos',
        'Microsoft.PowerAutomateDesktop',
        'Microsoft.YourPhone',
        'Microsoft.WindowsMaps',
        'Microsoft.ZuneVideo',
        'MicrosoftCorporationII.QuickAssist'
    )

    foreach ($app in $bloatApps) {
        $pkgs = @(Get-AppxPackage -Name $app -AllUsers -ErrorAction SilentlyContinue)
        foreach ($pkg in $pkgs) {
            if ($PSCmdlet.ShouldProcess($pkg.Name, 'Remove AppxPackage')) {
                try {
                    Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction SilentlyContinue
                    Write-Host "    [-] Removed $($pkg.Name)" -ForegroundColor DarkGray
                } catch {
                    Write-Warning "Could not remove $($pkg.Name): $($_.Exception.Message)"
                }
            }
        }
    }

    # Disable Start Menu web search, ads, tips, Widgets, and Copilot
    Set-RegistryValueSafe -Path 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' -Name 'DisableSearchBoxSuggestions' -Value 1
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SubscribedContent-338388Enabled' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SubscribedContent-338389Enabled' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SoftLandingEnabled' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SystemPaneSuggestionsEnabled' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'TaskbarDa' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'ShowCopilotButton' -Value 0
    Set-RegistryValueSafe -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' -Name 'DisableWindowsConsumerFeatures' -Value 1

    Write-Host '[+] Handheld debloat complete.' -ForegroundColor Green
}

function Set-HandheldPowerProfile {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    Write-Host '[*] Configuring Handheld Power & Hibernate Profile...' -ForegroundColor Cyan
    if (-not $PSCmdlet.ShouldProcess('PowerCfg', 'Enable Hibernate and disable Fast Startup')) {
        return
    }

    # Enable Hibernate
    powercfg /h on

    # Power Button Action: 2 = Hibernate on Battery (DC), 2 = Hibernate on AC
    # Subgroup SUB_BUTTONS (4f971e89-eebd-4455-a8de-9e59040e7347), PBUTTONACTION (7648efa3-dd9c-4e3e-b566-50f929386280)
    powercfg /setdcvalueindex SCHEME_CURRENT 4f971e89-eebd-4455-a8de-9e59040e7347 7648efa3-dd9c-4e3e-b566-50f929386280 2
    powercfg /setacvalueindex SCHEME_CURRENT 4f971e89-eebd-4455-a8de-9e59040e7347 7648efa3-dd9c-4e3e-b566-50f929386280 2

    # Hibernate after 15 min idle on battery (900s), never on AC (0)
    powercfg /change hibernate-timeout-dc 15
    powercfg /change hibernate-timeout-ac 0

    # Disable USB Selective Suspend (prevents docked/controller dropouts)
    # SUB_USB (2a737441-1930-4402-8d77-b2bebba308a3), USBSELECTIVESUSPEND (48e6b7a6-50f5-4782-a5d4-53bb8f07e226)
    powercfg /setdcvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0
    powercfg /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0

    powercfg /setactive SCHEME_CURRENT

    # Disable Fast Startup for clean wake/driver behavior
    Set-RegistryValueSafe -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled' -Value 0

    Write-Host '[+] Power & Hibernate profile applied.' -ForegroundColor Green
}

function Install-GHelperAndTuneAsus {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [switch]$KeepArmouryCrateServices
    )

    Write-Host '[*] Installing G-Helper (lightweight ROG Ally control center)...' -ForegroundColor Cyan
    $gHelperDir = 'C:\Tools\G-Helper'
    if (-not (Test-Path $gHelperDir)) {
        New-Item -Path $gHelperDir -ItemType Directory -Force | Out-Null
    }

    $zipPath = Join-Path $gHelperDir 'GHelper.zip'
    $exePath = Join-Path $gHelperDir 'GHelper.exe'

    if (-not (Test-Path $exePath)) {
        if ($PSCmdlet.ShouldProcess('G-Helper', 'Download latest GitHub release')) {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/seerge/g-helper/releases/latest' -Headers @{ 'User-Agent' = 'RogAlly-Customizer' }
            $asset = $release.assets | Where-Object { $_.name -like 'GHelper*.zip' } | Select-Object -First 1
            if ($null -eq $asset) {
                throw 'Could not locate GHelper zip asset in latest GitHub release.'
            }
            Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zipPath -UseBasicParsing
            Expand-Archive -Path $zipPath -DestinationPath $gHelperDir -Force
            Remove-Item -Path $zipPath -Force -ErrorAction SilentlyContinue
        }
    }

    # Register auto-start scheduled task for G-Helper
    if ((Test-Path $exePath) -and $PSCmdlet.ShouldProcess('GHelperAutoStart', 'Register Scheduled Task')) {
        $action = New-ScheduledTaskAction -Execute $exePath
        $trigger = New-ScheduledTaskTrigger -AtLogOn
        $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Highest
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Seconds 0)
        Register-ScheduledTask -TaskName 'GHelperAutoStart' -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    }

    # Stop and disable heavy ASUS Armoury Crate services unless user opted to keep them
    if (-not $KeepArmouryCrateServices) {
        $asusServices = @(
            'ArmouryCrateControlInterface',
            'ArmouryCrateSEService',
            'AsusAppService',
            'ASUSOptimization',
            'ASUSSwitch',
            'ASUSSystemAnalysis',
            'ASUSSystemDiagnosis',
            'LightingService'
        )
        foreach ($svcName in $asusServices) {
            $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
            if ($null -ne $svc) {
                if ($PSCmdlet.ShouldProcess($svcName, 'Stop and disable ASUS service')) {
                    try {
                        if ($svc.Status -eq 'Running') {
                            Stop-Service -Name $svcName -Force -ErrorAction SilentlyContinue
                        }
                        Set-Service -Name $svcName -StartupType Disabled -ErrorAction SilentlyContinue
                        Write-Host "    [-] Disabled service: $svcName" -ForegroundColor DarkGray
                    } catch {
                        Write-Warning "Could not disable ${svcName}: $($_.Exception.Message)"
                    }
                }
            }
        }
    }

    Write-Host '[+] G-Helper installed at C:\Tools\G-Helper\GHelper.exe.' -ForegroundColor Green
}

function Install-AllyAppStack {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    Write-Host '[*] Installing Gaming, Console UI, and Tri-Device Sync Stack...' -ForegroundColor Cyan

    $packages = @(
        'Google.Antigravity',
        'Google.AntigravityCLI',
        'Playnite.Playnite',
        'Syncthing.Syncthing',
        'mtkennerly.ludusavi',
        'Microsoft.PowerToys',
        'LocalSend.LocalSend',
        'Google.GoogleDrive',
        'Git.Git',
        '7zip.7zip',
        'Microsoft.WindowsTerminal'
    )

    foreach ($pkg in $packages) {
        if ($pkg -eq 'Google.Antigravity' -and (Get-Process -Name 'Antigravity' -ErrorAction SilentlyContinue)) {
            Write-Host '    [+] Google.Antigravity is already running; skipping reinstall.' -ForegroundColor DarkGray
            continue
        }
        if ($PSCmdlet.ShouldProcess($pkg, 'Install via winget')) {
            Write-Host "    [*] Installing $pkg ..." -ForegroundColor Cyan
            try {
                & winget.exe install --id $pkg --exact --silent --accept-package-agreements --accept-source-agreements
                if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) {
                    Write-Warning "winget exited with $LASTEXITCODE for $pkg"
                }
            } catch {
                Write-Warning "winget failed for ${pkg}: $($_.Exception.Message)"
            }
        }
    }

    # Create standard C:\Sync folder structure for tri-device synchronization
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
            New-Item -Path $dir -ItemType Directory -Force | Out-Null
        }
    }

    Write-Host '[+] App stack & C:\Sync folder structure ready.' -ForegroundColor Green
}

function Set-HandheldVisualPolish {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    Write-Host '[*] Applying Handheld Visual Polish (Dark Mode, Clean Taskbar, Explorer)...' -ForegroundColor Cyan

    # System and App Dark Mode
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name 'AppsUseLightTheme' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name 'SystemUsesLightTheme' -Value 0

    # Clean Taskbar: hide Search bar (icon only = 1, hidden = 0), hide Task View, hide Chat
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' -Name 'SearchboxTaskbarMode' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'ShowTaskViewButton' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'TaskbarMn' -Value 0

    # Show file extensions and hidden files for power-user tweaking
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'HideFileExt' -Value 0

    # Auto-hide taskbar for clean console-like screen space
    if ($PSCmdlet.ShouldProcess('Taskbar', 'Enable auto-hide')) {
        $stuckPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StuckRects3'
        if (Test-Path $stuckPath) {
            $settings = (Get-ItemProperty -Path $stuckPath -Name 'Settings').Settings
            if ($null -ne $settings -and $settings.Length -ge 9) {
                $settings[8] = 3
                Set-ItemProperty -Path $stuckPath -Name 'Settings' -Value $settings
            }
        }
    }

    Write-Host '[+] Visual polish applied (takes full effect after Explorer restart or reboot).' -ForegroundColor Green
}

# --- Main Execution ---
if (-not (Test-IsAdministrator)) {
    Write-Error 'Please run 02-Customize-RogAlly.ps1 as Administrator.'
    exit 1
}

Write-Host '======================================================' -ForegroundColor Magenta
Write-Host '  ROG ALLY - PHASE 2 FULL CUSTOMIZATION SUITE' -ForegroundColor Magenta
Write-Host '======================================================' -ForegroundColor Magenta

if (-not $SkipDebloat) { Invoke-HandheldDebloat }
if (-not $SkipPower)   { Set-HandheldPowerProfile }
if (-not $SkipGHelper) { Install-GHelperAndTuneAsus -KeepArmouryCrateServices:$KeepArmouryCrate }
if (-not $SkipApps)    { Install-AllyAppStack }
if (-not $SkipVisuals) { Set-HandheldVisualPolish }

Write-Host ''
Write-Host '======================================================' -ForegroundColor Green
Write-Host '  PHASE 2 COMPLETE!' -ForegroundColor Green
Write-Host '  Recommended next actions on the ROG Ally:' -ForegroundColor White
Write-Host '   1. Open C:\Tools\G-Helper\GHelper.exe -> set 80% Battery Limit,' -ForegroundColor White
Write-Host '      TDP profiles (10W/15W/25W), and disable RGB while sleeping.' -ForegroundColor White
Write-Host '   2. Open Playnite -> Settings -> enable Launch in Fullscreen Mode.' -ForegroundColor White
Write-Host '   3. Reboot once so all power, service, and Explorer tweaks take effect.' -ForegroundColor White
Write-Host '======================================================' -ForegroundColor Green
