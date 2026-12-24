<#
.SYNOPSIS
    Phase 8: Deep Windows 11 Handheld Debloat (Keep Xbox App & Gaming Essentials Only)
    + Sonic 2 Sonic & Tails Animated Live Wallpaper & Native Windows Screensaver.

.PARAMETER SkipDebloat
    Skip Windows 11 app removal and privacy/background debloat.

.PARAMETER KeepOneDrive
    Keep Microsoft OneDrive installed instead of removing it.

.PARAMETER SkipSonicTheme
    Skip installing the Sonic 2 Sonic & Tails background and screensaver.

.PARAMETER SkipLivelyWallpaper
    Skip installing Lively Wallpaper (still installs the native Windows .scr screensaver and static fallback wallpaper).

.PARAMETER ScreensaverTimeoutSeconds
    Idle timeout in seconds before Sonic2Screensaver.scr launches (default: 180 = 3 minutes).
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$SkipDebloat,
    [switch]$KeepOneDrive,
    [switch]$SkipSonicTheme,
    [switch]$SkipLivelyWallpaper,
    [int]$ScreensaverTimeoutSeconds = 180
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
            Write-Warning ("Skipped registry value {0}\{1}: {2}" -f $Path, $Name, $_.Exception.Message)
        }
    }
}

function Invoke-XboxOnlyDebloat {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [switch]$KeepOneDriveApp
    )

    Write-Host '[*] Running Deep Windows 11 Handheld Debloat (Keeping Xbox App + Store + Drivers)...' -ForegroundColor Cyan

    # Hard protection allowlist: never remove Xbox, Store, runtimes, Terminal, Security, or hardware drivers
    $protectedPattern = @(
        'Microsoft\.GamingApp',
        'Microsoft\.GamingServices',
        'Microsoft\.Xbox',
        'Microsoft\.WindowsStore',
        'Microsoft\.StorePurchaseApp',
        'Microsoft\.DesktopAppInstaller',
        'Microsoft\.VCLibs',
        'Microsoft\.UI\.Xaml',
        'Microsoft\.NET\.Native',
        'Microsoft\.WindowsAppRuntime',
        'Microsoft\.Services\.Store\.Engagement',
        'Microsoft\.DirectX',
        'Microsoft\.HEVCVideoExtension',
        'Microsoft\.VP9VideoExtensions',
        'Microsoft\.WebMediaExtensions',
        'Microsoft\.WebpImageExtension',
        'Microsoft\.AV1VideoExtension',
        'Microsoft\.WindowsTerminal',
        'Microsoft\.WindowsNotepad',
        'Microsoft\.SecHealthUI',
        'Microsoft\.AAD\.BrokerPlugin',
        'Microsoft\.AccountsControl',
        'Microsoft\.Windows\.CloudExperienceHost',
        'AMD', 'ASUS', 'Realtek', 'Dolby', 'Intel', 'MediaTek', 'Qualcomm'
    ) -join '|'

    # Safe removal list of unnecessary built-in Windows 11 consumer & productivity apps
    $removeTargets = @(
        'Microsoft.BingNews',
        'Microsoft.BingWeather',
        'Microsoft.BingSearch',
        'Microsoft.BingFinance',
        'Microsoft.BingSports',
        'Microsoft.OutlookForWindows',
        'microsoft.windowscommunicationsapps',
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
        'Microsoft.ZuneMusic',
        'MicrosoftCorporationII.QuickAssist',
        'Microsoft.MicrosoftOfficeHub',
        'Microsoft.Office.OneNote',
        'Microsoft.549981C3F5F10',
        'Microsoft.Copilot',
        'MicrosoftWindows.Client.WebExperience',
        'Microsoft.Windows.DevHome',
        'MicrosoftCorporationII.MicrosoftFamily',
        'Microsoft.MicrosoftStickyNotes',
        'Microsoft.WindowsAlarms',
        'Microsoft.WindowsCamera',
        'Microsoft.WindowsSoundRecorder',
        'Microsoft.Paint',
        'Microsoft.Windows.Photos',
        'Microsoft.Whiteboard',
        'Microsoft.MicrosoftJournal',
        'Microsoft.SkypeApp',
        'Microsoft.3DBuilder',
        'Microsoft.Microsoft3DViewer',
        'Microsoft.MSPaint',
        'Microsoft.MixedReality.Portal',
        'SpotifyAB.SpotifyMusic',
        'Disney.37853FC22B2CE',
        'BytedancePte.Ltd.TikTok',
        'Facebook.InstagramBeta',
        'AmazonVideo.PrimeVideo',
        'LinkedInforWindows'
    )

    $isAdmin = Test-IsAdministrator
    $removedCount = 0
    foreach ($target in $removeTargets) {
        if ($target -match $protectedPattern) { continue }

        $pkgs = if ($isAdmin) {
            @(Get-AppxPackage -Name "*$target*" -AllUsers -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch $protectedPattern })
        } else {
            @(Get-AppxPackage -Name "*$target*" -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch $protectedPattern })
        }
        foreach ($pkg in $pkgs) {
            if ($PSCmdlet.ShouldProcess($pkg.Name, 'Remove AppxPackage')) {
                try {
                    if ($isAdmin) {
                        Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction SilentlyContinue
                    } else {
                        Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction SilentlyContinue
                    }
                    Write-Host "    [-] Removed package: $($pkg.Name)" -ForegroundColor DarkGray
                    $removedCount++
                } catch {
                    Write-Warning "Could not remove $($pkg.Name): $($_.Exception.Message)"
                }
            }
        }

        if ($isAdmin) {
            $provPkgs = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like "*$target*" -and $_.DisplayName -notmatch $protectedPattern })
            foreach ($prov in $provPkgs) {
                if ($PSCmdlet.ShouldProcess($prov.DisplayName, 'Remove Provisioned AppxPackage')) {
                    try {
                        Remove-AppxProvisionedPackage -Online -PackageName $prov.PackageName -ErrorAction SilentlyContinue | Out-Null
                        Write-Host "    [-] De-provisioned: $($prov.DisplayName)" -ForegroundColor DarkGray
                    } catch {
                        Write-Warning "Could not de-provision $($prov.DisplayName): $($_.Exception.Message)"
                    }
                }
            }
        }
    }

    # Remove OneDrive unless user opted to keep it
    if (-not $KeepOneDriveApp) {
        if ($PSCmdlet.ShouldProcess('Microsoft OneDrive', 'Stop and uninstall OneDrive')) {
            Get-Process -Name 'OneDrive' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            $odSetupPaths = @(
                "$env:SystemRoot\SysWOW64\OneDriveSetup.exe",
                "$env:SystemRoot\System32\OneDriveSetup.exe"
            )
            foreach ($odExe in $odSetupPaths) {
                if (Test-Path $odExe) {
                    Start-Process -FilePath $odExe -ArgumentList '/uninstall' -Wait -NoNewWindow -ErrorAction SilentlyContinue
                    Write-Host "    [-] Uninstalled OneDrive via $odExe" -ForegroundColor DarkGray
                    break
                }
            }
            Set-RegistryValueSafe -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' -Name 'DisableFileSyncNGSC' -Value 1
        }
    }

    # Strip Windows 11 ads, Widgets, Copilot, Bing Search, Spotlight, and background app noise
    Set-RegistryValueSafe -Path 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' -Name 'DisableSearchBoxSuggestions' -Value 1
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SubscribedContent-338388Enabled' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SubscribedContent-338389Enabled' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SubscribedContent-338393Enabled' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SubscribedContent-353694Enabled' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SubscribedContent-353696Enabled' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SoftLandingEnabled' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SystemPaneSuggestionsEnabled' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'RotatingLockScreenEnabled' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'RotatingLockScreenOverlayEnabled' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'TaskbarDa' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'ShowCopilotButton' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'Start_IrisRecommendations' -Value 0
    Set-RegistryValueSafe -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' -Name 'DisableWindowsConsumerFeatures' -Value 1
    Set-RegistryValueSafe -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' -Name 'AllowNewsAndInterests' -Value 0
    Set-RegistryValueSafe -Path 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' -Name 'TurnOffWindowsCopilot' -Value 1
    Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' -Name 'GlobalUserDisabled' -Value 1

    # Disable DiagTrack telemetry service (keeps Xbox/Store services untouched)
    $diagSvc = Get-Service -Name 'DiagTrack' -ErrorAction SilentlyContinue
    if ($null -ne $diagSvc -and $PSCmdlet.ShouldProcess('DiagTrack', 'Stop and disable telemetry service')) {
        Stop-Service -Name 'DiagTrack' -Force -ErrorAction SilentlyContinue
        Set-Service -Name 'DiagTrack' -StartupType Disabled -ErrorAction SilentlyContinue
    }

    # Verify Xbox App & Gaming Services are still present
    $xboxPresent = if ($isAdmin) {
        @(Get-AppxPackage -Name 'Microsoft.GamingApp' -AllUsers -ErrorAction SilentlyContinue).Count -gt 0
    } else {
        @(Get-AppxPackage -Name 'Microsoft.GamingApp' -ErrorAction SilentlyContinue).Count -gt 0
    }
    Write-Host ("[+] Xbox-only handheld debloat complete ({0} packages removed; Xbox App present: {1})." -f $removedCount, $xboxPresent) -ForegroundColor Green
    return $removedCount
}

function Build-Sonic2NativeScreensaver {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$OutputScrPath,
        [Parameter(Mandatory)][string]$GifPath
    )

    $escapedGif = $GifPath.Replace('\', '\\')
    $csSource = @"
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Windows.Forms;

public class Sonic2ScreenSaverForm : Form {
    private Image _gif;
    private Point _lastMouse;
    private bool _mouseInitialized = false;
    private readonly bool _isPreview;

    public Sonic2ScreenSaverForm(Rectangle bounds, string gifPath, bool isPreview) {
        _isPreview = isPreview;
        this.FormBorderStyle = FormBorderStyle.None;
        this.BackColor = Color.FromArgb(10, 20, 40);
        this.DoubleBuffered = true;
        this.TopMost = !isPreview;
        this.ShowInTaskbar = false;
        this.StartPosition = FormStartPosition.Manual;
        this.Bounds = bounds;

        if (File.Exists(gifPath)) {
            _gif = Image.FromFile(gifPath);
            ImageAnimator.Animate(_gif, OnFrameChanged);
        }

        if (!isPreview) {
            Cursor.Hide();
            this.KeyDown += (s, e) => Application.Exit();
            this.MouseClick += (s, e) => Application.Exit();
            this.MouseMove += OnMouseMoveExit;
        }
    }

    private void OnFrameChanged(object sender, EventArgs e) {
        if (!this.IsDisposed && this.IsHandleCreated) {
            this.Invalidate();
        }
    }

    private void OnMouseMoveExit(object sender, MouseEventArgs e) {
        if (!_mouseInitialized) {
            _lastMouse = e.Location;
            _mouseInitialized = true;
            return;
        }
        if (Math.Abs(e.X - _lastMouse.X) > 10 || Math.Abs(e.Y - _lastMouse.Y) > 10) {
            Application.Exit();
        }
    }

    protected override void OnPaint(PaintEventArgs e) {
        base.OnPaint(e);
        if (_gif == null) return;
        ImageAnimator.UpdateFrames(_gif);

        e.Graphics.InterpolationMode = InterpolationMode.NearestNeighbor;
        e.Graphics.PixelOffsetMode = PixelOffsetMode.Half;

        // Cover-scale the pixel art so it fills the entire 16:9 Ally screen cleanly
        float scaleX = (float)this.ClientSize.Width / _gif.Width;
        float scaleY = (float)this.ClientSize.Height / _gif.Height;
        float scale = Math.Max(scaleX, scaleY);
        int drawW = (int)Math.Ceiling(_gif.Width * scale);
        int drawH = (int)Math.Ceiling(_gif.Height * scale);
        int drawX = (this.ClientSize.Width - drawW) / 2;
        int drawY = this.ClientSize.Height - drawH;

        e.Graphics.DrawImage(_gif, new Rectangle(drawX, drawY, drawW, drawH));
    }

    protected override void OnFormClosed(FormClosedEventArgs e) {
        if (_gif != null) {
            ImageAnimator.StopAnimate(_gif, OnFrameChanged);
            _gif.Dispose();
            _gif = null;
        }
        if (!_isPreview) {
            Cursor.Show();
        }
        base.OnFormClosed(e);
    }
}

public static class Program {
    [STAThread]
    public static void Main(string[] args) {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);

        string gifPath = "$escapedGif";
        string arg = (args.Length > 0) ? args[0].Trim().ToLowerInvariant() : "/s";

        if (arg.StartsWith("/c")) {
            MessageBox.Show(
                "Sonic 2 - Sonic & Tails Running Screensaver\n\nGIF Source: " + gifPath + "\n\nReplace that GIF anytime to swap animations.",
                "Sonic 2 Screensaver",
                MessageBoxButtons.OK,
                MessageBoxIcon.Information
            );
            return;
        }
        if (arg.StartsWith("/p")) {
            return;
        }

        foreach (Screen scr in Screen.AllScreens) {
            var form = new Sonic2ScreenSaverForm(scr.Bounds, gifPath, false);
            form.Show();
        }
        Application.Run();
    }
}
"@

    if ($PSCmdlet.ShouldProcess($OutputScrPath, 'Compile native Sonic2Screensaver.scr')) {
        $tempCs = Join-Path $env:TEMP 'Sonic2Screensaver.cs'
        Set-Content -Path $tempCs -Value $csSource -Encoding utf8
        try {
            $cscPath = Join-Path ([System.Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()) 'csc.exe'
            if (-not (Test-Path $cscPath)) {
                throw "C# compiler not found at $cscPath"
            }
            $outDir = Split-Path -Parent $OutputScrPath
            if (-not (Test-Path $outDir)) {
                New-Item -Path $outDir -ItemType Directory -Force | Out-Null
            }
            $proc = Start-Process -FilePath $cscPath -ArgumentList @(
                '/nologo',
                '/target:winexe',
                '/optimize+',
                "/out:`"$OutputScrPath`"",
                '/reference:System.Windows.Forms.dll',
                '/reference:System.Drawing.dll',
                "`"$tempCs`""
            ) -Wait -PassThru -NoNewWindow
            if ($proc.ExitCode -ne 0) {
                throw "csc.exe failed with exit code $($proc.ExitCode)"
            }
            Write-Host "[+] Built native Windows screensaver: $OutputScrPath" -ForegroundColor Green
        } finally {
            Remove-Item -Path $tempCs -Force -ErrorAction SilentlyContinue
        }
    }
}

function Install-Sonic2BackgroundAndScreensaver {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [switch]$SkipLively,
        [int]$TimeoutSeconds = 180
    )

    Write-Host '[*] Installing Sonic 2 (Sonic & Tails Running) Background & Screensaver...' -ForegroundColor Cyan

    $themeDir = 'C:\Tools\Sonic2Theme'
    $srcGif = Join-Path $ScriptDir 'assets\sonic2-sonic-tails.gif'
    $srcHtml = Join-Path $ScriptDir 'assets\sonic2-wallpaper.html'
    if (-not (Test-Path $srcGif)) {
        $srcGif = Join-Path $ScriptDir 'sonic2-sonic-tails.gif'
    }
    if (-not (Test-Path $srcHtml)) {
        $srcHtml = Join-Path $ScriptDir 'sonic2-wallpaper.html'
    }
    if (-not (Test-Path $srcGif)) {
        throw "Sonic 2 GIF asset not found (expected assets\sonic2-sonic-tails.gif)."
    }

    $destGif = Join-Path $themeDir 'sonic2-sonic-tails.gif'
    $destHtml = Join-Path $themeDir 'sonic2-wallpaper.html'
    $destScr = Join-Path $themeDir 'Sonic2Screensaver.scr'
    $destFallbackPng = Join-Path $themeDir 'sonic2-fallback.png'

    if ($PSCmdlet.ShouldProcess($themeDir, 'Copy Sonic 2 GIF and HTML wallpaper assets')) {
        if (-not (Test-Path $themeDir)) {
            New-Item -Path $themeDir -ItemType Directory -Force | Out-Null
        }
        Copy-Item -Path $srcGif -Destination $destGif -Force
        if (Test-Path $srcHtml) {
            Copy-Item -Path $srcHtml -Destination $destHtml -Force
        }

        # Extract frame 0 as a static fallback desktop wallpaper
        Add-Type -AssemblyName System.Drawing
        $img = [System.Drawing.Image]::FromFile($destGif)
        try {
            $img.Save($destFallbackPng, [System.Drawing.Imaging.ImageFormat]::Png)
        } finally {
            $img.Dispose()
        }
    }

    # 1. Build and activate native Windows Screensaver (Sonic2Screensaver.scr)
    Build-Sonic2NativeScreensaver -OutputScrPath $destScr -GifPath $destGif

    Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Desktop' -Name 'SCRNSAVE.EXE' -Value $destScr -Type 'String'
    Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Desktop' -Name 'ScreenSaveActive' -Value '1' -Type 'String'
    Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Desktop' -Name 'ScreenSaveTimeOut' -Value "$TimeoutSeconds" -Type 'String'
    Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Desktop' -Name 'ScreenSaverIsSecure' -Value '0' -Type 'String'

    # Apply static fallback wallpaper immediately (shows Sonic & Tails even before Lively loads)
    if ((Test-Path $destFallbackPng) -and $PSCmdlet.ShouldProcess($destFallbackPng, 'Set static fallback desktop wallpaper')) {
        Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Desktop' -Name 'Wallpaper' -Value $destFallbackPng -Type 'String'
        Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Desktop' -Name 'WallpaperStyle' -Value '10' -Type 'String'
        Set-RegistryValueSafe -Path 'HKCU:\Control Panel\Desktop' -Name 'TileWallpaper' -Value '0' -Type 'String'
        & rundll32.exe user32.dll, UpdatePerUserSystemParameters 1, True | Out-Null
    }

    # 2. Install Lively Wallpaper for live animated desktop background (auto-pauses in fullscreen games!)
    $livelyConfigured = $false
    if (-not $SkipLively) {
        if ($PSCmdlet.ShouldProcess('rocksdanister.LivelyWallpaper', 'Install Lively Wallpaper via winget')) {
            Write-Host '[*] Installing Lively Wallpaper (auto-pauses at 0% GPU/CPU during fullscreen games)...' -ForegroundColor Cyan
            try {
                & winget.exe install --id rocksdanister.LivelyWallpaper --exact --silent --accept-package-agreements --accept-source-agreements
            } catch {
                Write-Warning "winget install for Lively Wallpaper returned an error: $($_.Exception.Message)"
            }
        }

        $livelyExeCandidates = @(
            (Join-Path $env:LOCALAPPDATA 'Programs\Lively Wallpaper\Lively.exe'),
            'C:\Program Files\Lively Wallpaper\Lively.exe'
        )
        $livelyExe = $livelyExeCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1
        $livelyCu = if ($livelyExe) { Join-Path (Split-Path -Parent $livelyExe) 'Livelycu.exe' } else { $null }
        $wallpaperTarget = if (Test-Path $destHtml) { $destHtml } else { $destGif }

        if ($livelyExe -and $PSCmdlet.ShouldProcess($wallpaperTarget, 'Apply Sonic 2 live wallpaper in Lively')) {
            if (-not (Get-Process -Name 'Lively' -ErrorAction SilentlyContinue)) {
                Start-Process -FilePath $livelyExe
                Start-Sleep -Seconds 4
            }
            if ($livelyCu -and (Test-Path $livelyCu)) {
                & $livelyCu setwp --file $wallpaperTarget | Out-Null
                $livelyConfigured = $true
                Write-Host "[+] Applied live Sonic 2 animated wallpaper via Lively ($wallpaperTarget)." -ForegroundColor Green
            } else {
                Write-Host "[*] Open Lively Wallpaper and drag-and-drop $wallpaperTarget to activate live desktop animation." -ForegroundColor Yellow
            }
        }
    }

    # Create a quick Desktop shortcut to preview the Sonic 2 screensaver anytime
    if ((Test-Path $destScr) -and $PSCmdlet.ShouldProcess('Sonic 2 Screensaver Shortcut', 'Create on Desktop')) {
        $desktop = [Environment]::GetFolderPath('Desktop')
        $lnkPath = Join-Path $desktop 'Preview Sonic 2 Screensaver.lnk'
        $ws = New-Object -ComObject WScript.Shell
        $sc = $ws.CreateShortcut($lnkPath)
        $sc.TargetPath = $destScr
        $sc.Arguments = '/s'
        $sc.WorkingDirectory = $themeDir
        $sc.Save()
        Write-Host "[+] Created Desktop shortcut: $lnkPath" -ForegroundColor Green
    }

    return [PSCustomObject]@{
        GifPath          = $destGif
        ScreensaverPath  = $destScr
        TimeoutSeconds   = $TimeoutSeconds
        LivelyConfigured = $livelyConfigured
    }
}

# --- Main Execution ---
Write-Host '======================================================' -ForegroundColor Magenta
Write-Host '  ROG ALLY - PHASE 8: XBOX-ONLY DEBLOAT & SONIC 2 THEME' -ForegroundColor Magenta
Write-Host '======================================================' -ForegroundColor Magenta

if (-not (Test-IsAdministrator)) {
    Write-Warning 'Running without Administrator privileges. Provisioned app removal and HKLM policies may be skipped.'
}

$removed = 0
if (-not $SkipDebloat) {
    $removed = Invoke-XboxOnlyDebloat -KeepOneDriveApp:$KeepOneDrive
}

$sonicResult = $null
if (-not $SkipSonicTheme) {
    $sonicResult = Install-Sonic2BackgroundAndScreensaver -SkipLively:$SkipLivelyWallpaper -TimeoutSeconds $ScreensaverTimeoutSeconds
}

$summary = [PSCustomObject]@{
    RemovedPackages  = $removed
    OneDriveKept     = [bool]$KeepOneDrive
    SonicGif         = if ($null -ne $sonicResult) { $sonicResult.GifPath } else { 'Skipped' }
    Screensaver      = if ($null -ne $sonicResult) { $sonicResult.ScreensaverPath } else { 'Skipped' }
    LivelyConfigured = if ($null -ne $sonicResult) { $sonicResult.LivelyConfigured } else { $false }
}

Write-Host ''
Write-Host '[+] Phase 8 complete! Reboot once to finish clearing removed Windows apps.' -ForegroundColor Green
Write-Output $summary
