<#
.SYNOPSIS
    Phase 1 Bootstrapper for ASUS ROG Ally (Windows 11) - Direct Local LAN SSH.
    Configures the local Wi-Fi profile as Private, installs and enables Windows OpenSSH Server,
    restricts SSH firewall access to the local Private subnet, and authorizes champc's SSH key.
    Tailscale is skipped by default; pass -IncludeTailscale to also install Tailscale.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$DesiredHostname = 'Chamasus',
    [switch]$IncludeTailscale,
    [switch]$InstallAntigravity,
    [switch]$KeepNetworkProfile,
    [switch]$SkipRename,
    [string]$LogPath = "$env:TEMP\rog-ally-bootstrap.log"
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

function Install-WingetPackage {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$PackageId
    )
    if ($PSCmdlet.ShouldProcess($PackageId, 'Install via winget')) {
        Write-Host "[*] Installing $PackageId ..." -ForegroundColor Cyan
        winget install --id $PackageId --exact --silent --accept-package-agreements --accept-source-agreements
        if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) {
            Write-Warning "winget returned exit code $LASTEXITCODE for $PackageId (may already be installed)."
        }
    }
}

function Write-AsciiLineIfMissing {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Line
    )
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $existing = @()
    if (Test-Path $Path) {
        $existing = @([System.IO.File]::ReadAllLines($Path) | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    }
    if ($existing -notcontains $Line.Trim()) {
        $existing += $Line.Trim()
        [System.IO.File]::WriteAllText($Path, ($existing -join "`r`n") + "`r`n", $utf8NoBom)
    }
}

function Set-PrivateLanProfile {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    Write-Host '[*] Checking active network profile(s)...' -ForegroundColor Cyan
    $profiles = @(Get-NetConnectionProfile -ErrorAction SilentlyContinue | Where-Object { $_.IPv4Connectivity -ne 'Disconnected' -or $_.IPv6Connectivity -ne 'Disconnected' })
    foreach ($prof in $profiles) {
        if ($prof.NetworkCategory -eq 'Public') {
            if ($PSCmdlet.ShouldProcess("$($prof.Name) ($($prof.InterfaceAlias))", 'Set NetworkCategory to Private')) {
                Set-NetConnectionProfile -InterfaceIndex $prof.InterfaceIndex -NetworkCategory Private
                Write-Host "    [+] Switched '$($prof.Name)' ($($prof.InterfaceAlias)) from Public -> Private" -ForegroundColor Green
            }
        } else {
            Write-Host "    [+] Network '$($prof.Name)' ($($prof.InterfaceAlias)) is already $($prof.NetworkCategory)." -ForegroundColor DarkGray
        }
    }
}

function Enable-RogAllyOpenSsh {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$AuthorizedPublicKey,
        [switch]$AllowAnyRemoteAddress
    )

    if (-not $PSCmdlet.ShouldProcess('OpenSSH Server', 'Install and configure for local LAN SSH')) {
        return
    }

    Write-Host '[*] Checking OpenSSH Server capability...' -ForegroundColor Cyan
    $cap = Get-WindowsCapability -Online | Where-Object { $_.Name -like 'OpenSSH.Server*' } | Select-Object -First 1
    if ($null -eq $cap) {
        throw 'OpenSSH.Server Windows capability was not found on this system.'
    }
    if ($cap.State -ne 'Installed') {
        Write-Host "[*] Installing $($cap.Name) (this may take 15-60 seconds)..." -ForegroundColor Cyan
        Add-WindowsCapability -Online -Name $cap.Name | Out-Null
    } else {
        Write-Host '    [+] OpenSSH.Server is already installed.' -ForegroundColor DarkGray
    }

    Set-Service -Name sshd -StartupType Automatic
    if ((Get-Service -Name sshd).Status -ne 'Running') {
        Start-Service -Name sshd
    }

    # Configure Windows Firewall for inbound SSH on Private network (LocalSubnet by default)
    $remoteAddr = if ($AllowAnyRemoteAddress) { 'Any' } else { 'LocalSubnet' }
    $fwProfile = if ($AllowAnyRemoteAddress) { 'Private,Domain' } else { 'Private' }
    $fwRule = Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue
    if ($null -eq $fwRule) {
        New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' `
            -DisplayName 'OpenSSH Server (sshd)' `
            -Enabled True `
            -Direction Inbound `
            -Protocol TCP `
            -Action Allow `
            -LocalPort 22 `
            -Profile $fwProfile `
            -RemoteAddress $remoteAddr | Out-Null
        Write-Host "    [+] Created firewall rule OpenSSH-Server-In-TCP (Profile=$fwProfile, RemoteAddress=$remoteAddr)" -ForegroundColor Green
    } else {
        Set-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' `
            -Enabled True `
            -Action Allow `
            -Profile $fwProfile `
            -RemoteAddress $remoteAddr | Out-Null
        Write-Host "    [+] Updated firewall rule OpenSSH-Server-In-TCP (Profile=$fwProfile, RemoteAddress=$remoteAddr)" -ForegroundColor Green
    }

    # Set PowerShell as default SSH shell
    $openSshReg = 'HKLM:\SOFTWARE\OpenSSH'
    if (-not (Test-Path $openSshReg)) {
        New-Item -Path $openSshReg -Force | Out-Null
    }
    New-ItemProperty -Path $openSshReg -Name 'DefaultShell' -Value 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -PropertyType String -Force | Out-Null

    # Configure Administrators authorized_keys with strict ACLs required by Windows OpenSSH
    $adminKeysPath = 'C:\ProgramData\ssh\administrators_authorized_keys'
    $sshProgramData = Split-Path -Parent $adminKeysPath
    if (-not (Test-Path $sshProgramData)) {
        New-Item -Path $sshProgramData -ItemType Directory -Force | Out-Null
    }

    Write-AsciiLineIfMissing -Path $adminKeysPath -Line $AuthorizedPublicKey

    # Enforce required ACL: SYSTEM and Administrators only, inheritance disabled
    & icacls.exe $adminKeysPath /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F' | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "icacls failed on $adminKeysPath with exit code $LASTEXITCODE"
    }

    # Also add to current user's .ssh/authorized_keys for non-admin fallback
    $userSshDir = Join-Path $env:USERPROFILE '.ssh'
    if (-not (Test-Path $userSshDir)) {
        New-Item -Path $userSshDir -ItemType Directory -Force | Out-Null
    }
    $userKeysPath = Join-Path $userSshDir 'authorized_keys'
    Write-AsciiLineIfMissing -Path $userKeysPath -Line $AuthorizedPublicKey

    Restart-Service -Name sshd
    Start-Sleep -Seconds 1

    $svc = Get-Service -Name sshd
    if ($svc.Status -ne 'Running') {
        throw "sshd failed to start (status: $($svc.Status))"
    }
    Write-Host '[+] OpenSSH Server (sshd) is running and authorized for champc.' -ForegroundColor Green
}

# --- Main Execution ---
if (-not (Test-IsAdministrator)) {
    Write-Error 'Please run this script as Administrator (or double-click RUN-ON-ALLY.bat).'
    exit 1
}

try {
    Start-Transcript -Path $LogPath -Force | Out-Null
} catch {
    Write-Warning "Could not start transcript at ${LogPath}: $($_.Exception.Message)"
}

try {
    Write-Host '======================================================' -ForegroundColor Magenta
    Write-Host '  ROG ALLY - PHASE 1 DIRECT LOCAL LAN SSH SETUP' -ForegroundColor Magenta
    Write-Host '======================================================' -ForegroundColor Magenta

    $champcPubKey = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINqM30lKgtmMUtNWMPLaegZA3hdr+Vd8dQopFm4cCTbF champc-to-rog-ally'

    # 1. Ensure active Wi-Fi/LAN profile is Private so LAN SSH works cleanly
    if (-not $KeepNetworkProfile) {
        Set-PrivateLanProfile
    }

    # 2. Enable OpenSSH Server & install champc's SSH public key
    Enable-RogAllyOpenSsh -AuthorizedPublicKey $champcPubKey -AllowAnyRemoteAddress:$IncludeTailscale

    # 3. Optional: Tailscale (off by default for Direct LAN SSH)
    if ($IncludeTailscale) {
        if (-not (Get-Command tailscale -ErrorAction SilentlyContinue)) {
            Install-WingetPackage -PackageId 'Tailscale.Tailscale'
        } else {
            Write-Host '[+] Tailscale is already installed.' -ForegroundColor Green
        }
        $tsExe = 'C:\Program Files\Tailscale\tailscale-ipn.exe'
        if (Test-Path $tsExe) {
            Write-Host '[*] Launching Tailscale...' -ForegroundColor Cyan
            Start-Process -FilePath $tsExe
        }
    } else {
        Write-Host '[*] Skipping Tailscale (Direct Local LAN SSH mode).' -ForegroundColor DarkGray
    }

    # 4. Optional: Google Antigravity App & CLI
    if ($InstallAntigravity) {
        Install-WingetPackage -PackageId 'Google.Antigravity'
        Install-WingetPackage -PackageId 'Google.AntigravityCLI'
    }

    # 5. Gather local LAN connection info
    $lanIps = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object {
            $_.IPAddress -notlike '127.*' -and
            $_.IPAddress -notlike '169.254.*' -and
            $_.InterfaceAlias -notlike '*Loopback*'
        } |
        Select-Object -ExpandProperty IPAddress)
    $primaryIp = if ($lanIps.Count -gt 0) { $lanIps[0] } else { '<ALLY_LAN_IP>' }

    Write-Host ''
    Write-Host '======================================================' -ForegroundColor Green
    Write-Host '  LOCAL LAN SSH SETUP COMPLETE!' -ForegroundColor Green
    Write-Host "  Computer Name    : $env:COMPUTERNAME ($($env:COMPUTERNAME).local)" -ForegroundColor White
    Write-Host "  Local LAN IPv4   : $($lanIps -join ', ')" -ForegroundColor White
    Write-Host "  Windows Username : $env:USERNAME" -ForegroundColor White
    Write-Host '  SSH Port         : 22 (Private network / LocalSubnet)' -ForegroundColor White
    Write-Host ''
    Write-Host '  Run on champc to test & save SSH config:' -ForegroundColor Cyan
    Write-Host "    .\Invoke-AllyRemote.ps1 -SaveSshConfig -Test" -ForegroundColor Yellow
    Write-Host "  Or specify IP explicitly:" -ForegroundColor DarkGray
    Write-Host "    .\Invoke-AllyRemote.ps1 -AllyHost $primaryIp -AllyUser $env:USERNAME -SaveSshConfig -Test" -ForegroundColor Gray
    Write-Host '======================================================' -ForegroundColor Green
} finally {
    try { Stop-Transcript | Out-Null } catch {}
}
