<#
.SYNOPSIS
    Phase 7 Hardware & Power Tuning for ASUS ROG Ally (CHAMASUS).
    Applies G-Helper TDP profiles (Silent/Balanced/Turbo), SD-card-safe custom
    fan curves, 80% battery charge limit, RGB/Aura rules, Windows CPU Boost
    exposure, VRR/HAGS/Game Mode flags, 900p/120Hz display mode switching,
    and audits UMA VRAM allocation.

.PARAMETER ConfigPath
    Path to ally-hardware-config.json (defaults to script directory).

.PARAMETER Preset
    Named preset overlay from ally-hardware-config.json: Default, BatterySaver, or DockedMax.

.PARAMETER SkipGHelper
    Skip writing G-Helper config.json.

.PARAMETER SkipDisplay
    Skip changing screen resolution and refresh rate.

.PARAMETER SkipWindowsTuning
    Skip Windows powercfg / VRR / HAGS / Game Mode tweaks.

.PARAMETER NoRestartGHelper
    Do not relaunch GHelper.exe after writing config.json.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$ConfigPath,

    [ValidateSet('Default', 'BatterySaver', 'DockedMax', 'StreamingUltra')]
    [string]$Preset = 'Default',

    [switch]$SkipGHelper,
    [switch]$SkipDisplay,
    [switch]$SkipWindowsTuning,
    [switch]$NoRestartGHelper
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

if (-not $ConfigPath) {
    $ConfigPath = Join-Path $ScriptDir 'ally-hardware-config.json'
}
if (-not (Test-Path $ConfigPath)) {
    throw "Hardware config file not found at: $ConfigPath"
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function ConvertTo-HashtableRecursive {
    param([Parameter(Mandatory)]$InputObject)

    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [System.Collections.IDictionary]) {
        $ht = @{}
        foreach ($key in $InputObject.Keys) {
            $ht[$key] = ConvertTo-HashtableRecursive -InputObject $InputObject[$key]
        }
        return $ht
    }
    if ($InputObject -is [PSCustomObject]) {
        $ht = @{}
        foreach ($prop in $InputObject.PSObject.Properties) {
            $ht[$prop.Name] = ConvertTo-HashtableRecursive -InputObject $prop.Value
        }
        return $ht
    }
    if (($InputObject -is [System.Collections.IEnumerable]) -and -not ($InputObject -is [string])) {
        $list = @()
        foreach ($item in $InputObject) {
            $list += ,(ConvertTo-HashtableRecursive -InputObject $item)
        }
        return ,$list
    }
    return $InputObject
}

function Merge-HashtableDeep {
    param(
        [Parameter(Mandatory)][hashtable]$Base,
        [Parameter(Mandatory)][hashtable]$Override
    )
    foreach ($key in $Override.Keys) {
        if ($Base.ContainsKey($key) -and ($Base[$key] -is [hashtable]) -and ($Override[$key] -is [hashtable])) {
            Merge-HashtableDeep -Base $Base[$key] -Override $Override[$key]
        } else {
            $Base[$key] = $Override[$key]
        }
    }
}

function ConvertTo-GHelperFanHex {
    <#
    .SYNOPSIS
        Encodes 8 temperature points (C) and 8 fan speeds (%) into G-Helper's
        16-byte dash-separated hex format (BitConverter.ToString).
    #>
    param(
        [Parameter(Mandatory)][object[]]$TempsC,
        [Parameter(Mandatory)][object[]]$SpeedsPct
    )
    if (@($TempsC).Count -ne 8 -or @($SpeedsPct).Count -ne 8) {
        throw 'G-Helper fan curves require exactly 8 temperature points and 8 speed points.'
    }
    $bytes = New-Object byte[] 16
    for ($i = 0; $i -lt 8; $i++) {
        $t = [int]$TempsC[$i]
        $s = [int]$SpeedsPct[$i]
        if ($t -lt 20 -or $t -gt 110) { throw "Temperature point out of range (20-110 C): $t" }
        if ($s -lt 0 -or $s -gt 100)  { throw "Fan speed point out of range (0-100 %): $s" }
        $bytes[$i] = [byte]$t
        $bytes[$i + 8] = [byte]$s
    }
    return [System.BitConverter]::ToString($bytes)
}

function ConvertFrom-HexColorToArgbInt {
    param([Parameter(Mandatory)][string]$HexColor)

    $clean = $HexColor.Trim().TrimStart('#')
    if ($clean.Length -ne 6) {
        throw "Expected 6-digit RGB hex color (e.g. #00D4FF), got: $HexColor"
    }
    $r = [Convert]::ToInt32($clean.Substring(0, 2), 16)
    $g = [Convert]::ToInt32($clean.Substring(2, 2), 16)
    $b = [Convert]::ToInt32($clean.Substring(4, 2), 16)
    return [System.Drawing.Color]::FromArgb(255, $r, $g, $b).ToArgb()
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

function Set-GHelperHardwareConfig {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][hashtable]$Config,
        [switch]$NoRestart
    )

    Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue

    $ghDir = Join-Path $env:APPDATA 'GHelper'
    $ghCfgPath = Join-Path $ghDir 'config.json'
    $ghExeCandidates = @(
        'C:\Tools\G-Helper\GHelper.exe',
        (Join-Path $env:LOCALAPPDATA 'GHelper\GHelper.exe')
    )
    $ghExe = $ghExeCandidates | Where-Object { Test-Path $_ } | Select-Object -First 1

    if (-not $PSCmdlet.ShouldProcess($ghCfgPath, 'Apply ROG Ally TDP, fan curves, battery cap, and RGB settings')) {
        return [PSCustomObject]@{ Applied = $false; Path = $ghCfgPath; Backup = $null }
    }

    # Exit G-Helper first so it does not overwrite config.json on shutdown
    $running = @(Get-Process -Name 'GHelper' -ErrorAction SilentlyContinue)
    if ($running.Count -gt 0) {
        Write-Host '[*] Stopping running G-Helper instance before editing config.json...' -ForegroundColor Cyan
        $running | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 800
    }

    if (-not (Test-Path $ghDir)) {
        New-Item -Path $ghDir -ItemType Directory -Force | Out-Null
    }

    $ghCfg = @{}
    $backupPath = $null
    if (Test-Path $ghCfgPath) {
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $backupPath = "$ghCfgPath.bak.$stamp"
        Copy-Item -Path $ghCfgPath -Destination $backupPath -Force
        try {
            $parsed = Get-Content -Path $ghCfgPath -Raw | ConvertFrom-Json
            $ghCfg = ConvertTo-HashtableRecursive -InputObject $parsed
        } catch {
            Write-Warning 'Existing G-Helper config.json could not be parsed; creating clean config (backup preserved).'
            $ghCfg = @{}
        }
    }

    # Battery charge limit
    $ghCfg['charge_limit'] = [int]$Config.battery.chargeLimitPercent

    # RGB / Aura lighting
    $ghCfg['aura_awake']      = [int]$Config.rgb.awake
    $ghCfg['aura_sleep']      = [int]$Config.rgb.sleep
    $ghCfg['aura_boot']       = [int]$Config.rgb.boot
    $ghCfg['aura_mode']       = [int]$Config.rgb.mode
    $ghCfg['aura_brightness'] = [int]$Config.rgb.brightness
    if ($Config.rgb.colorHex) {
        try {
            $ghCfg['aura_color'] = ConvertFrom-HexColorToArgbInt -HexColor $Config.rgb.colorHex
        } catch {
            Write-Warning "Skipping aura_color: $($_.Exception.Message)"
        }
    }

    # Per-mode TDP limits, CPU Boost, and 16-byte hex fan curves
    foreach ($slotName in @('silent', 'balanced', 'turbo')) {
        $p = $Config.ghelperProfiles[$slotName]
        if ($null -eq $p) { continue }
        $idx = [int]$p.modeIndex

        $ghCfg["limit_total_$idx"]      = [int]$p.splWatts
        $ghCfg["limit_slow_$idx"]       = [int]$p.spptWatts
        $ghCfg["limit_fast_$idx"]       = [int]$p.fpptWatts
        $ghCfg["auto_apply_power_$idx"] = [bool]$p.autoApplyPower
        $ghCfg["auto_apply_$idx"]       = [bool]$p.autoApplyFan
        $ghCfg["auto_boost_$idx"]       = [int]$p.cpuBoost

        if ($null -ne $p.cpuFanCurve) {
            $ghCfg["fan_profile_cpu_$idx"] = ConvertTo-GHelperFanHex -TempsC $p.cpuFanCurve.tempsC -SpeedsPct $p.cpuFanCurve.speedsPct
        }
        if ($null -ne $p.gpuFanCurve) {
            $ghCfg["fan_profile_gpu_$idx"] = ConvertTo-GHelperFanHex -TempsC $p.gpuFanCurve.tempsC -SpeedsPct $p.gpuFanCurve.speedsPct
        }
    }

    # Also keep global auto_apply enabled
    $ghCfg['auto_apply'] = $true

    $ghCfg | ConvertTo-Json -Depth 6 | Set-Content -Path $ghCfgPath -Encoding utf8
    Write-Host "[+] Wrote G-Helper hardware tuning to $ghCfgPath" -ForegroundColor Green

    if (-not $NoRestart -and $ghExe) {
        Write-Host "[*] Relaunching G-Helper ($ghExe)..." -ForegroundColor Cyan
        Start-Process -FilePath $ghExe
    }

    return [PSCustomObject]@{
        Applied = $true
        Path    = $ghCfgPath
        Backup  = $backupPath
    }
}

function Set-WindowsHandheldGamingTuning {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][hashtable]$Config)

    Write-Host '[*] Applying Windows 11 handheld power, CPU Boost, VRR & HAGS tuning...' -ForegroundColor Cyan

    # Unhide "Processor performance boost mode" so G-Helper and powercfg can control it cleanly
    # SUB_PROCESSOR (54533251-82be-4824-96c1-47b60b740d00) / PERFBOOSTMODE (be337238-0d82-4146-a960-4f3749d470c7)
    if ($PSCmdlet.ShouldProcess('PowerCfg PERFBOOSTMODE', 'Unhide CPU Boost setting and disable boost on battery')) {
        & powercfg.exe -attributes 54533251-82be-4824-96c1-47b60b740d00 be337238-0d82-4146-a960-4f3749d470c7 -ATTRIB_HIDE | Out-Null
        # Default DC (battery) CPU Boost = 0 (Disabled) to maximize GPU power budget & battery life
        & powercfg.exe /setdcvalueindex SCHEME_CURRENT 54533251-82be-4824-96c1-47b60b740d00 be337238-0d82-4146-a960-4f3749d470c7 0 | Out-Null
        & powercfg.exe /setactive SCHEME_CURRENT | Out-Null
    }

    # Game Mode
    if ($Config.display.enableGameMode) {
        Set-RegistryValueSafe -Path 'HKCU:\Software\Microsoft\GameBar' -Name 'AutoGameModeEnabled' -Value 1 -Type 'DWord'
    }

    # Hardware-Accelerated GPU Scheduling (HwSchMode = 2 enables HAGS; requires reboot to take effect)
    if ($Config.display.enableHags) {
        Set-RegistryValueSafe -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name 'HwSchMode' -Value 2 -Type 'DWord'
    }

    # DirectX VRR + Windowed Game Optimizations
    if ($Config.display.enableVrr) {
        $dxPath = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
        if ($PSCmdlet.ShouldProcess("$dxPath\DirectXUserGlobalSettings", 'Enable VRR & SwapEffectUpgrade')) {
            if (-not (Test-Path $dxPath)) {
                New-Item -Path $dxPath -Force | Out-Null
            }
            $current = (Get-ItemProperty -Path $dxPath -Name 'DirectXUserGlobalSettings' -ErrorAction SilentlyContinue).DirectXUserGlobalSettings
            $pairs = [ordered]@{}
            if ($current) {
                foreach ($token in ($current -split ';')) {
                    if ($token -match '^([^=]+)=(.*)$') {
                        $pairs[$Matches[1]] = $Matches[2]
                    }
                }
            }
            $pairs['VRROptimizeEnable'] = '1'
            $pairs['SwapEffectUpgradeEnable'] = '1'
            $merged = (($pairs.Keys | ForEach-Object { "$_=$($pairs[$_])" }) -join ';') + ';'
            New-ItemProperty -Path $dxPath -Name 'DirectXUserGlobalSettings' -Value $merged -PropertyType String -Force | Out-Null
        }
    }

    Write-Host '[+] Windows handheld power & DirectX VRR/HAGS settings applied.' -ForegroundColor Green
}

function Set-AllyDisplayMode {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][int]$Width,
        [Parameter(Mandatory)][int]$Height,
        [Parameter(Mandatory)][int]$RefreshRateHz,
        [int]$FallbackWidth = 1920,
        [int]$FallbackHeight = 1080
    )

    if (-not ('AllyDisplayNative' -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class AllyDisplayNative {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmDeviceName;
        public short dmSpecVersion;
        public short dmDriverVersion;
        public short dmSize;
        public short dmDriverExtra;
        public int dmFields;
        public int dmPositionX;
        public int dmPositionY;
        public int dmDisplayOrientation;
        public int dmDisplayFixedOutput;
        public short dmColor;
        public short dmDuplex;
        public short dmYResolution;
        public short dmTTOption;
        public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel;
        public int dmPelsWidth;
        public int dmPelsHeight;
        public int dmDisplayFlags;
        public int dmDisplayFrequency;
        public int dmICMMethod;
        public int dmICMIntent;
        public int dmMediaType;
        public int dmDitherType;
        public int dmReserved1;
        public int dmReserved2;
        public int dmPanningWidth;
        public int dmPanningHeight;
    }

    public const int ENUM_CURRENT_SETTINGS = -1;
    public const int CDS_UPDATEREGISTRY = 0x01;
    public const int CDS_TEST = 0x02;
    public const int DISP_CHANGE_SUCCESSFUL = 0;

    [DllImport("user32.dll", CharSet = CharSet.Ansi)]
    public static extern bool EnumDisplaySettings(string deviceName, int modeNum, ref DEVMODE devMode);

    [DllImport("user32.dll", CharSet = CharSet.Ansi)]
    public static extern int ChangeDisplaySettings(ref DEVMODE devMode, int flags);

    public static bool HasMode(int width, int height, int hz) {
        DEVMODE dm = new DEVMODE();
        dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        int idx = 0;
        while (EnumDisplaySettings(null, idx, ref dm)) {
            if (dm.dmPelsWidth == width && dm.dmPelsHeight == height && dm.dmDisplayFrequency == hz) {
                return true;
            }
            idx++;
        }
        return false;
    }

    public static int SetMode(int width, int height, int hz) {
        DEVMODE dm = new DEVMODE();
        dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        if (!EnumDisplaySettings(null, ENUM_CURRENT_SETTINGS, ref dm)) {
            return -99;
        }
        dm.dmPelsWidth = width;
        dm.dmPelsHeight = height;
        dm.dmDisplayFrequency = hz;
        dm.dmFields = 0x00080000 | 0x00100000 | 0x00400000; // PELSWIDTH | PELSHEIGHT | DISPLAYFREQUENCY
        int testResult = ChangeDisplaySettings(ref dm, CDS_TEST);
        if (testResult != DISP_CHANGE_SUCCESSFUL) {
            return testResult;
        }
        return ChangeDisplaySettings(ref dm, CDS_UPDATEREGISTRY);
    }
}
"@
    }

    $targetW = $Width
    $targetH = $Height
    $targetHz = $RefreshRateHz

    if (-not [AllyDisplayNative]::HasMode($targetW, $targetH, $targetHz)) {
        Write-Warning ("Display mode {0}x{1}@{2}Hz is not advertised by the current GPU driver." -f $targetW, $targetH, $targetHz)
        if ([AllyDisplayNative]::HasMode($FallbackWidth, $FallbackHeight, $targetHz)) {
            Write-Host ("[*] Falling back to supported mode {0}x{1}@{2}Hz..." -f $FallbackWidth, $FallbackHeight, $targetHz) -ForegroundColor Yellow
            $targetW = $FallbackWidth
            $targetH = $FallbackHeight
        } else {
            Write-Warning 'Skipping display mode switch to avoid unsupported resolution.'
            return [PSCustomObject]@{ Switched = $false; Resolution = 'Unchanged'; RefreshRateHz = 0 }
        }
    }

    if ($PSCmdlet.ShouldProcess(("{0}x{1}@{2}Hz" -f $targetW, $targetH, $targetHz), 'Switch primary display mode')) {
        $rc = [AllyDisplayNative]::SetMode($targetW, $targetH, $targetHz)
        if ($rc -eq 0) {
            Write-Host ("[+] Display switched to {0}x{1} @ {2}Hz." -f $targetW, $targetH, $targetHz) -ForegroundColor Green
            return [PSCustomObject]@{ Switched = $true; Resolution = "${targetW}x${targetH}"; RefreshRateHz = $targetHz }
        } else {
            Write-Warning "ChangeDisplaySettings returned code $rc."
        }
    }
    return [PSCustomObject]@{ Switched = $false; Resolution = "${targetW}x${targetH}"; RefreshRateHz = $targetHz }
}

function Get-AllyVramAudit {
    param([int]$RecommendedGb = 6)

    $gpus = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue)
    $amdGpu = $gpus | Where-Object { $_.Name -match 'AMD|Radeon|780M' } | Select-Object -First 1
    if ($null -eq $amdGpu) {
        $amdGpu = $gpus | Select-Object -First 1
    }

    $reportedGb = $null
    if ($null -ne $amdGpu -and $amdGpu.AdapterRAM -gt 0) {
        $reportedGb = [math]::Round(($amdGpu.AdapterRAM / 1GB), 2)
    }

    # Check 64-bit qwMemorySize in display adapter registry (Win32_VideoController caps at 4GB uint32)
    $regGb = $null
    try {
        $classKey = 'HKLM:\SYSTEM\ControlSet001\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
        $subKeys = @(Get-ChildItem -Path $classKey -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' })
        foreach ($sk in $subKeys) {
            $props = Get-ItemProperty -Path $sk.PSPath -ErrorAction SilentlyContinue
            if ($props.'HardwareInformation.qwMemorySize') {
                $val = [uint64]$props.'HardwareInformation.qwMemorySize'
                if ($val -gt 0) {
                    $regGb = [math]::Round(($val / 1GB), 2)
                    break
                }
            }
        }
    } catch {
        # Ignore inaccessible keys
    }

    $effectiveGb = if ($null -ne $regGb) { $regGb } else { $reportedGb }
    $gpuName = if ($null -ne $amdGpu) { $amdGpu.Name } else { 'Unknown GPU' }

    return [PSCustomObject]@{
        GpuName       = $gpuName
        AllocatedGb   = $effectiveGb
        RecommendedGb = $RecommendedGb
        MatchesTarget = ($null -ne $effectiveGb -and [math]::Abs($effectiveGb - $RecommendedGb) -lt 0.5)
    }
}

# --- Main Execution ---
Write-Host '======================================================' -ForegroundColor Magenta
Write-Host "  ASUS ROG ALLY - PHASE 7 HARDWARE & POWER TUNING" -ForegroundColor Magenta
Write-Host "  Preset: $Preset" -ForegroundColor Magenta
Write-Host '======================================================' -ForegroundColor Magenta

if (-not (Test-IsAdministrator)) {
    Write-Warning 'Running without Administrator privileges. HAGS and some powercfg settings may be skipped.'
}

$rawJson = Get-Content -Path $ConfigPath -Raw | ConvertFrom-Json
$cfg = ConvertTo-HashtableRecursive -InputObject $rawJson

if ($cfg.presets -and $cfg.presets.ContainsKey($Preset) -and $cfg.presets[$Preset].overrides) {
    Merge-HashtableDeep -Base $cfg -Override $cfg.presets[$Preset].overrides
    Write-Host ("[+] Loaded preset '{0}': {1}" -f $Preset, $cfg.presets[$Preset].description) -ForegroundColor Cyan
}

$ghelperResult = $null
if (-not $SkipGHelper) {
    $ghelperResult = Set-GHelperHardwareConfig -Config $cfg -NoRestart:$NoRestartGHelper
}

if (-not $SkipWindowsTuning) {
    Set-WindowsHandheldGamingTuning -Config $cfg
}

$displayResult = $null
if (-not $SkipDisplay -and $cfg.display.applyOnRun) {
    $displayResult = Set-AllyDisplayMode `
        -Width ([int]$cfg.display.width) `
        -Height ([int]$cfg.display.height) `
        -RefreshRateHz ([int]$cfg.display.refreshRateHz) `
        -FallbackWidth ([int]$cfg.display.fallbackWidth) `
        -FallbackHeight ([int]$cfg.display.fallbackHeight)
}

$vramAudit = Get-AllyVramAudit -RecommendedGb ([int]$cfg.vram.recommendedGb)
Write-Host ''
Write-Host ("[*] GPU / VRAM Audit: {0} | Current UMA: {1} GB | Target: {2} GB" -f $vramAudit.GpuName, $vramAudit.AllocatedGb, $vramAudit.RecommendedGb) -ForegroundColor Cyan
if (-not $vramAudit.MatchesTarget) {
    Write-Host ("    [i] Tip: To set UMA VRAM to {0} GB on ROG Ally:" -f $vramAudit.RecommendedGb) -ForegroundColor Yellow
    Write-Host '        1. Reboot while holding Volume Down to enter ASUS BIOS (or use G-Helper Extra -> GPU Memory if exposed).' -ForegroundColor DarkGray
    Write-Host '        2. Press Y (Advanced Mode) -> Advanced -> UMA Frame Buffer Size -> 6G (or Auto).' -ForegroundColor DarkGray
    Write-Host '        3. Press F10 to Save & Exit.' -ForegroundColor DarkGray
}

$summary = [PSCustomObject]@{
    Preset           = $Preset
    BatteryLimitPct  = $cfg.battery.chargeLimitPercent
    SilentTdpW       = "$($cfg.ghelperProfiles.silent.splWatts)/$($cfg.ghelperProfiles.silent.spptWatts)/$($cfg.ghelperProfiles.silent.fpptWatts)"
    BalancedTdpW     = "$($cfg.ghelperProfiles.balanced.splWatts)/$($cfg.ghelperProfiles.balanced.spptWatts)/$($cfg.ghelperProfiles.balanced.fpptWatts)"
    TurboTdpW        = "$($cfg.ghelperProfiles.turbo.splWatts)/$($cfg.ghelperProfiles.turbo.spptWatts)/$($cfg.ghelperProfiles.turbo.fpptWatts)"
    DisplayApplied   = if ($null -ne $displayResult) { "$($displayResult.Resolution)@$($displayResult.RefreshRateHz)Hz" } else { 'Skipped' }
    GHelperUpdated   = if ($null -ne $ghelperResult) { $ghelperResult.Applied } else { $false }
    VramCurrentGb    = $vramAudit.AllocatedGb
    VramTargetGb     = $vramAudit.RecommendedGb
}

try {
    $presetStateDir = 'C:\Tools'
    if (-not (Test-Path -Path $presetStateDir)) {
        New-Item -Path $presetStateDir -ItemType Directory -Force | Out-Null
    }
    Set-Content -Path (Join-Path $presetStateDir 'ally-active-preset.txt') -Value $Preset -Encoding utf8
} catch {
    # non-fatal state write
}

Write-Host ''
Write-Host '[+] Phase 7 Hardware & Power Tuning complete!' -ForegroundColor Green
Write-Output $summary
