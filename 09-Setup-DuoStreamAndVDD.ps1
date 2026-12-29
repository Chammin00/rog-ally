<#
.SYNOPSIS
    Phase 9: DuoStream & Virtual Display Automation Suite for Simultaneous
    Laptop + ROG Ally Streaming.

.DESCRIPTION
    Automates the host-side prerequisites for running an independent background
    gaming session (via DuoStream) on the RTX 4080 laptop while keeping your
    main Windows desktop, mouse, keyboard, and audio completely free:
      1. Audits Virtual Display drivers and optionally disables/repairs errored
         Virtual Desktop Monitor devices.
      2. Provisions a dedicated local Windows account (default: AllyStream)
         and adds it to Remote Desktop Users.
      3. Adds scoped LAN + Tailscale (100.64.0.0/10) Windows Firewall rules for
         the DuoStream Sunshine instance ports.
      4. Checks for DuoStream installation and fetches the latest GitHub release
         URL (or downloads the installer into C:\Tools\DuoStream).

.EXAMPLE
    .\09-Setup-DuoStreamAndVDD.ps1 -StatusOnly -Json
    Returns live JSON readiness status for the Command Center dashboard.

.EXAMPLE
    .\09-Setup-DuoStreamAndVDD.ps1 -DuoPort 38000 -RepairVirtualDisplay
    Runs full interactive setup as Administrator.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$StreamUser = 'AllyStream',

    [ValidateRange(10000, 60000)]
    [int]$DuoPort = 38000,

    [switch]$RepairVirtualDisplay,
    [switch]$DownloadDuoInstaller,
    [switch]$StatusOnly,
    [switch]$Json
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

function Get-DuoReadinessStatus {
    [CmdletBinding()]
    param(
        [string]$UserName,
        [int]$Port
    )

    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $localUser = Get-LocalUser -Name $UserName -ErrorAction SilentlyContinue
    $inRdpGroup = $false
    if ($null -ne $localUser) {
        try {
            $members = @(Get-LocalGroupMember -Group 'Remote Desktop Users' -ErrorAction SilentlyContinue)
            foreach ($m in $members) {
                if ($m.Name -like "*\$UserName" -or $m.Name -eq $UserName) {
                    $inRdpGroup = $true
                    break
                }
            }
        } catch {
            $inRdpGroup = $false
        }
    }

    $displays = @(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | ForEach-Object {
        [PSCustomObject]@{
            FriendlyName = $_.FriendlyName
            Status       = [string]$_.Status
            InstanceId   = $_.InstanceId
        }
    })
    $erroredVdd = @($displays | Where-Object { $_.FriendlyName -match 'Virtual|IddSample|Indirect|SudoVDA' -and $_.Status -ne 'OK' })
    $healthyVdd = @($displays | Where-Object { $_.FriendlyName -match 'Virtual|IddSample|Indirect|SudoVDA|Duo' -and $_.Status -eq 'OK' })

    $duoPaths = @(
        'C:\Program Files\Duo\DuoManager.exe',
        'C:\Program Files\DuoStream\DuoManager.exe',
        (Join-Path $env:LOCALAPPDATA 'Duo\DuoManager.exe')
    )
    $duoExe = $null
    foreach ($p in $duoPaths) {
        if (Test-Path -Path $p) {
            $duoExe = $p
            break
        }
    }
    $duoSvc = @(Get-Service -Name '*Duo*' -ErrorAction SilentlyContinue)
    $fwRules = @(Get-NetFirewallRule -Name 'DuoStream-Moonlight-*' -ErrorAction SilentlyContinue)

    return [PSCustomObject]@{
        WindowsCaption      = $os.Caption
        WindowsBuild        = [string]$os.BuildNumber
        StreamUser          = $UserName
        StreamUserExists    = ($null -ne $localUser)
        StreamUserEnabled   = ($null -ne $localUser -and $localUser.Enabled)
        StreamUserInRdp     = $inRdpGroup
        DuoPort             = $Port
        DuoInstalled        = ($null -ne $duoExe -or @($duoSvc).Count -gt 0)
        DuoExecutable       = $duoExe
        DuoServices         = @($duoSvc | ForEach-Object { "$($_.Name):$($_.Status)" })
        FirewallConfigured  = (@($fwRules).Count -ge 2)
        HealthyVirtualDisp  = (@($healthyVdd).Count -gt 0)
        ErroredVirtualDisp  = @($erroredVdd | ForEach-Object { $_.FriendlyName })
        Displays            = $displays
    }
}

function Set-DuoScopedFirewallRule {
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

    if ($PSCmdlet.ShouldProcess($DisplayName, 'Create or update DuoStream firewall rule for LAN + Tailscale')) {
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

if ($StatusOnly) {
    $status = Get-DuoReadinessStatus -UserName $StreamUser -Port $DuoPort
    if ($Json) {
        $status | ConvertTo-Json -Depth 4
    } else {
        Write-Host ''
        Write-Host '============= DUOSTREAM & VDD READINESS =============' -ForegroundColor Cyan
        Write-Host ('  OS                 : ' + $status.WindowsCaption + ' (Build ' + $status.WindowsBuild + ')') -ForegroundColor White
        Write-Host ('  Stream User        : ' + $status.StreamUser + ' | Exists=' + $status.StreamUserExists + ' | RDP=' + $status.StreamUserInRdp) -ForegroundColor White
        Write-Host ('  DuoStream          : ' + $(if ($status.DuoInstalled) { 'Installed' } else { 'Not Installed Yet' })) -ForegroundColor $(if ($status.DuoInstalled) { 'Green' } else { 'Yellow' })
        Write-Host ('  Duo Firewall Rules : ' + $(if ($status.FirewallConfigured) { 'Configured (LAN + Tailscale)' } else { 'Not Configured Yet' })) -ForegroundColor $(if ($status.FirewallConfigured) { 'Green' } else { 'Yellow' })
        Write-Host ('  Virtual Display    : ' + $(if ($status.HealthyVirtualDisp) { 'Healthy' } else { 'None Healthy' })) -ForegroundColor $(if ($status.HealthyVirtualDisp) { 'Green' } else { 'Yellow' })
        if (@($status.ErroredVirtualDisp).Count -gt 0) {
            Write-Host ('  Errored Displays   : ' + ($status.ErroredVirtualDisp -join ', ')) -ForegroundColor Red
        }
        Write-Host '=====================================================' -ForegroundColor Cyan
    }
    return
}

if (-not (Test-IsAdministrator)) {
    throw 'Please run this script as Administrator (or double-click RUN-DUOSTREAM-VDD-SETUP.bat).'
}

Write-Host '=========================================================' -ForegroundColor Cyan
Write-Host '  PHASE 9: DUOSTREAM & VIRTUAL DISPLAY AUTOMATION SUITE' -ForegroundColor Cyan
Write-Host '=========================================================' -ForegroundColor Cyan

# 1. Repair / clean up errored Virtual Display device if requested
$erroredVddDevices = @(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | Where-Object {
    $_.FriendlyName -match 'Virtual|IddSample|Indirect' -and $_.Status -ne 'OK'
})
if (@($erroredVddDevices).Count -gt 0) {
    Write-Host ('[!] Found errored virtual display device(s): ' + (($erroredVddDevices | Select-Object -ExpandProperty FriendlyName) -join ', ')) -ForegroundColor Yellow
    if ($RepairVirtualDisplay) {
        foreach ($dev in $erroredVddDevices) {
            if ($PSCmdlet.ShouldProcess($dev.FriendlyName, 'Disable and re-enable errored virtual display device')) {
                try {
                    Disable-PnpDevice -InstanceId $dev.InstanceId -Confirm:$false -ErrorAction Stop
                    Start-Sleep -Seconds 2
                    Enable-PnpDevice -InstanceId $dev.InstanceId -Confirm:$false -ErrorAction Stop
                    Write-Host ("[+] Cycled device: {0}" -f $dev.FriendlyName) -ForegroundColor Green
                } catch {
                    Write-Warning ("Could not re-enable {0}: {1}. You can safely remove it in Device Manager before installing DuoStream." -f $dev.FriendlyName, $_.Exception.Message)
                }
            }
        }
    } else {
        Write-Host '    Tip: Pass -RepairVirtualDisplay to cycle/reset it, or remove it in Device Manager if unused.' -ForegroundColor DarkGray
    }
}

# 2. Provision dedicated local Windows account for DuoStream
$existingUser = Get-LocalUser -Name $StreamUser -ErrorAction SilentlyContinue
if ($null -eq $existingUser) {
    if ($PSCmdlet.ShouldProcess($StreamUser, 'Create dedicated local Windows user for DuoStream')) {
        Write-Host "[*] Creating local Windows account '$StreamUser' for independent Ally streaming..." -ForegroundColor Yellow
        $secPwd = Read-Host -Prompt "Enter a password for local account '$StreamUser' (required by DuoStream)" -AsSecureString
        New-LocalUser `
            -Name $StreamUser `
            -Password $secPwd `
            -FullName 'ROG Ally Stream Session' `
            -Description 'Dedicated background gaming session user for DuoStream / Moonlight.' `
            -PasswordNeverExpires `
            -AccountNeverExpires | Out-Null
        Add-LocalGroupMember -Group 'Users' -Member $StreamUser -ErrorAction SilentlyContinue
        Write-Host "[+] Created local user '$StreamUser'." -ForegroundColor Green
    }
} else {
    Write-Host "[+] Local user '$StreamUser' already exists." -ForegroundColor Green
}

# Ensure user is in Remote Desktop Users group
try {
    $rdpMembers = @(Get-LocalGroupMember -Group 'Remote Desktop Users' -ErrorAction SilentlyContinue)
    $alreadyMember = $false
    foreach ($m in $rdpMembers) {
        if ($m.Name -like "*\$StreamUser" -or $m.Name -eq $StreamUser) {
            $alreadyMember = $true
            break
        }
    }
    if (-not $alreadyMember -and $PSCmdlet.ShouldProcess($StreamUser, 'Add to Remote Desktop Users group')) {
        Add-LocalGroupMember -Group 'Remote Desktop Users' -Member $StreamUser
        Write-Host "[+] Added '$StreamUser' to Remote Desktop Users." -ForegroundColor Green
    }
} catch {
    Write-Warning ("Could not update Remote Desktop Users group: " + $_.Exception.Message)
}

# 3. Scoped LAN + Tailscale Firewall Rules for DuoStream port block
# DuoStream / Sunshine uses a port window around the configured base port (e.g., 38000 -> 37984..38020)
$tcpPorts = @("$($DuoPort - 16)", "$($DuoPort - 11)", "$($DuoPort - 10)", "$DuoPort", "$($DuoPort + 10)")
$udpRange = "$($DuoPort - 2)-$($DuoPort + 15)"

Set-DuoScopedFirewallRule `
    -Name 'DuoStream-Moonlight-TCP' `
    -DisplayName "DuoStream / Moonlight (LAN + Tailscale TCP $DuoPort)" `
    -Protocol TCP `
    -LocalPort $tcpPorts

Set-DuoScopedFirewallRule `
    -Name 'DuoStream-Moonlight-UDP' `
    -DisplayName "DuoStream / Moonlight (LAN + Tailscale UDP $udpRange)" `
    -Protocol UDP `
    -LocalPort @($udpRange)

# 4. Check latest DuoStream release from GitHub
$latestUrl = 'https://github.com/DuoStream/Duo/releases/latest'
try {
    $headers = @{ 'User-Agent' = 'RogAllyCommandCenter' }
    $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/DuoStream/Duo/releases/latest' -Headers $headers -TimeoutSec 10
    if ($release.html_url) { $latestUrl = $release.html_url }
    Write-Host ("[+] Latest DuoStream GitHub Release: {0} ({1})" -f $release.tag_name, $latestUrl) -ForegroundColor Green

    if ($DownloadDuoInstaller -and $release.assets) {
        $asset = $release.assets | Where-Object { $_.name -match '\.(exe|zip)$' } | Select-Object -First 1
        if ($null -ne $asset) {
            $toolsDir = 'C:\Tools\DuoStream'
            if (-not (Test-Path -Path $toolsDir)) { New-Item -Path $toolsDir -ItemType Directory -Force | Out-Null }
            $destPath = Join-Path $toolsDir $asset.name
            if ($PSCmdlet.ShouldProcess($destPath, 'Download DuoStream release asset')) {
                Write-Host "[*] Downloading $($asset.name) to $destPath ..." -ForegroundColor Yellow
                Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $destPath -UseBasicParsing
                Write-Host "[+] Downloaded to $destPath" -ForegroundColor Green
            }
        }
    }
} catch {
    Write-Host "[*] DuoStream releases page: $latestUrl" -ForegroundColor Yellow
}

$finalStatus = Get-DuoReadinessStatus -UserName $StreamUser -Port $DuoPort
Write-Host ''
Write-Host '================ NEXT STEPS IN DUO MANAGER ================' -ForegroundColor Cyan
Write-Host "  1. Download/open DuoManager from: $latestUrl" -ForegroundColor White
Write-Host "  2. Click Add -> Name: ROG-Ally | User: $StreamUser | Port: $DuoPort" -ForegroundColor White
Write-Host "  3. Enable Virtual Display (1600x900 or 1920x1080) & Start." -ForegroundColor White
Write-Host "  4. In Moonlight on ROG Ally, pair to: 192.168.1.194:$DuoPort (LAN) or 100.82.93.43:$DuoPort (Tailscale)." -ForegroundColor Green
Write-Host '===========================================================' -ForegroundColor Cyan
