<#
.SYNOPSIS
    Creates local Windows accounts (Chandler, Chance, Cham) and scoped LAN + Tailscale
    firewall rules for simultaneous DuoStream / Moonlight streaming to ROG Ally,
    Z Fold 3, and Z Fold 6 while keeping your main desktop free.

.DESCRIPTION
    Follows the Moonlight Simultaneous Streaming & Wake-on-LAN architecture:
      1. Creates three Standard local Windows user accounts:
           - Chandler (DuoStream base port 38000)
           - Chance   (DuoStream base port 38100)
           - Cham     (DuoStream base port 38200 - shared Ally / Z Fold 3 / Z Fold 6)
      2. Prompts securely for masked password(s) so credentials never touch disk or logs.
      3. Adds each account to 'Users' and 'Remote Desktop Users' (required by DuoStream).
      4. Configures Windows Firewall rules scoped to LocalSubnet + Tailscale (100.64.0.0/10)
         for all three DuoStream instance port ranges.
      5. Checks DuoStream installation status and prints exact Moonlight/Artemis endpoints.

.EXAMPLE
    .\Setup-DuoStreamAccounts.ps1
    Prompts to use one shared password or individual passwords, creates all 3 accounts,
    and configures DuoStream firewall rules.

.EXAMPLE
    .\Setup-DuoStreamAccounts.ps1 -OpenDuoReleases
    Runs setup and opens the DuoStream GitHub Releases page if Duo is not installed yet.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateSet('Prompt', 'Shared', 'Individual')]
    [string]$PasswordMode = 'Prompt',

    [switch]$OpenDuoReleases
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

function Read-ConfirmedSecurePassword {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Label
    )

    while ($true) {
        $p1 = Read-Host -Prompt ("Enter password for {0} (required by DuoStream)" -f $Label) -AsSecureString
        $p2 = Read-Host -Prompt ("Confirm password for {0}" -f $Label) -AsSecureString

        $b1 = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($p1)
        $b2 = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($p2)
        try {
            $s1 = [Runtime.InteropServices.Marshal]::PtrToStringAuto($b1)
            $s2 = [Runtime.InteropServices.Marshal]::PtrToStringAuto($b2)
            if ([string]::IsNullOrEmpty($s1)) {
                Write-Warning 'Password cannot be empty. DuoStream requires a passworded Windows account.'
                continue
            }
            if ($s1 -ceq $s2) {
                return $p1
            }
            Write-Warning 'Passwords did not match. Please try again.'
        }
        finally {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b1)
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b2)
        }
    }
}

function Ensure-LocalGroupMember {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory)]
        [string]$GroupName,

        [Parameter(Mandatory)]
        [string]$UserName,

        [switch]$Optional
    )

    $groupObj = Get-LocalGroup -Name $GroupName -ErrorAction SilentlyContinue
    if ($null -eq $groupObj) {
        if ($Optional) {
            Write-Host ("[*] Group '{0}' is not present on this Windows edition (normal on Windows Home; DuoStream handles sessions directly)." -f $GroupName) -ForegroundColor Gray
            return
        }
        throw ("Required local group '{0}' was not found." -f $GroupName)
    }

    $alreadyMember = $false
    try {
        $members = @(Get-LocalGroupMember -Group $GroupName -ErrorAction Stop)
        foreach ($m in $members) {
            if ($m.Name -like ("*\{0}" -f $UserName) -or $m.Name -eq $UserName) {
                $alreadyMember = $true
                break
            }
        }
    }
    catch {
        Write-Warning ("Could not inspect group '{0}': {1}" -f $GroupName, $_.Exception.Message)
    }

    if (-not $alreadyMember) {
        if ($PSCmdlet.ShouldProcess($UserName, ("Add to local group '{0}'" -f $GroupName))) {
            Add-LocalGroupMember -Group $GroupName -Member $UserName
        }
    }
}

function Set-ScopedFirewallRule {
    [CmdletBinding(SupportsShouldProcess = $true)]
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

    if ($PSCmdlet.ShouldProcess($DisplayName, 'Create or update DuoStream firewall rule (LAN + Tailscale)')) {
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
        }
        else {
            Set-NetFirewallRule -Name $Name -Enabled True -Action Allow -Profile Any | Out-Null
            Get-NetFirewallRule -Name $Name | Set-NetFirewallPortFilter -Protocol $Protocol -LocalPort $LocalPort | Out-Null
            Get-NetFirewallRule -Name $Name | Set-NetFirewallAddressFilter -RemoteAddress $remoteSubnets | Out-Null
        }
    }
}

if (-not (Test-IsAdministrator)) {
    throw 'Please run this script as Administrator (or double-click SETUP-DUOSTREAM-ACCOUNTS.bat).'
}

$Accounts = @(
    [PSCustomObject]@{
        UserName    = 'Chandler'
        FullName    = 'Chandler'
        Description = 'DuoStream / Moonlight gaming session (ROG Ally)'
        DuoInstance = 'Duo-Chandler'
        BasePort    = 38000
        Devices     = 'ROG Ally'
    },
    [PSCustomObject]@{
        UserName    = 'Chance'
        FullName    = 'Chance'
        Description = 'DuoStream / Moonlight gaming session (ROG Ally)'
        DuoInstance = 'Duo-Chance'
        BasePort    = 38100
        Devices     = 'ROG Ally'
    },
    [PSCustomObject]@{
        UserName    = 'Cham'
        FullName    = 'Cham'
        Description = 'DuoStream session (Ally, Z Fold 3, Z Fold 6)'
        DuoInstance = 'Duo-Cham'
        BasePort    = 38200
        Devices     = 'ROG Ally, Z Fold 3, Z Fold 6'
    }
)

Write-Host ''
Write-Host '================================================================' -ForegroundColor Cyan
Write-Host '  DuoStream Multi-Session Account & Firewall Setup (Host PC)' -ForegroundColor Cyan
Write-Host '  Accounts: Chandler (38000) | Chance (38100) | Cham (38200)' -ForegroundColor Cyan
Write-Host '================================================================' -ForegroundColor Cyan
Write-Host ''

# Determine which accounts need creation
$missingAccounts = @()
foreach ($acct in $Accounts) {
    $existingUser = Get-LocalUser -Name $acct.UserName -ErrorAction SilentlyContinue
    if ($null -eq $existingUser) {
        $missingAccounts += $acct
    }
}

$sharedSecurePwd = $null
if (@($missingAccounts).Count -gt 0) {
    if ($PasswordMode -eq 'Prompt') {
        Write-Host 'Password setup for new streaming accounts:' -ForegroundColor Yellow
        Write-Host '  [1] Use ONE shared password for all new accounts (easiest for DuoStream)' -ForegroundColor White
        Write-Host '  [2] Set an individual password for each account' -ForegroundColor White
        $choice = Read-Host -Prompt 'Choose 1 or 2 (default 1)'
        if ($choice -eq '2') {
            $PasswordMode = 'Individual'
        }
        else {
            $PasswordMode = 'Shared'
        }
    }

    if ($PasswordMode -eq 'Shared') {
        $sharedSecurePwd = Read-ConfirmedSecurePassword -Label 'all new DuoStream accounts (Chandler / Chance / Cham)'
    }
}

Write-Host ''
Write-Host '--- Step 1: Creating / Verifying Local Windows Accounts ---' -ForegroundColor Cyan

$results = @()
foreach ($acct in $Accounts) {
    $existingUser = Get-LocalUser -Name $acct.UserName -ErrorAction SilentlyContinue
    $status = 'Verified'

    if ($null -eq $existingUser) {
        $pwdToUse = if ($null -ne $sharedSecurePwd) {
            $sharedSecurePwd
        }
        else {
            Read-ConfirmedSecurePassword -Label $acct.UserName
        }

        if ($PSCmdlet.ShouldProcess($acct.UserName, 'Create local Windows Standard User account')) {
            New-LocalUser `
                -Name $acct.UserName `
                -FullName $acct.FullName `
                -Description $acct.Description `
                -Password $pwdToUse `
                -PasswordNeverExpires `
                -AccountNeverExpires | Out-Null
            $status = 'Created'
            Write-Host ('[+] Created local user: ' + $acct.UserName) -ForegroundColor Green
        }
    }
    else {
        if ($PSCmdlet.ShouldProcess($acct.UserName, 'Ensure account enabled and PasswordNeverExpires')) {
            Enable-LocalUser -Name $acct.UserName -ErrorAction SilentlyContinue
            Set-LocalUser -Name $acct.UserName -PasswordNeverExpires $true -Description $acct.Description
            $status = 'Already Exists (Updated)'
            Write-Host ('[*] Existing user verified: ' + $acct.UserName) -ForegroundColor Yellow
        }
    }

    Ensure-LocalGroupMember -GroupName 'Users' -UserName $acct.UserName
    Ensure-LocalGroupMember -GroupName 'Remote Desktop Users' -UserName $acct.UserName -Optional

    $results += [PSCustomObject]@{
        Account     = $acct.UserName
        Status      = $status
        DuoInstance = $acct.DuoInstance
        DuoPort     = $acct.BasePort
        Devices     = $acct.Devices
    }
}

Write-Host ''
Write-Host '--- Step 2: Configuring Scoped Firewall Rules (LAN + Tailscale) ---' -ForegroundColor Cyan
$duoPorts = @('37995-38025', '38095-38125', '38195-38225')
Set-ScopedFirewallRule -Name 'DuoStream-MultiSession-TCP' -DisplayName 'DuoStream Multi-Session (LAN + Tailscale TCP)' -Protocol TCP -LocalPort $duoPorts
Set-ScopedFirewallRule -Name 'DuoStream-MultiSession-UDP' -DisplayName 'DuoStream Multi-Session (LAN + Tailscale UDP)' -Protocol UDP -LocalPort $duoPorts
Write-Host '[+] Firewall rules applied for ports 38000 / 38100 / 38200 (+/- range) on LocalSubnet + Tailscale.' -ForegroundColor Green

Write-Host ''
Write-Host '--- Step 3: Granting Shared Emulation Folder Access (C:\Sync\Emulation) ---' -ForegroundColor Cyan
$sharedPaths = @('C:\Sync\Emulation', 'C:\Sync\GameSaves', 'C:\Sync\Screenshots')
$existingShared = @($sharedPaths | Where-Object { Test-Path $_ })
if (@($existingShared).Count -gt 0) {
    foreach ($folder in $existingShared) {
        if ($PSCmdlet.ShouldProcess($folder, 'Grant Modify (OI)(CI)M permissions to Chandler, Chance, Cham')) {
            foreach ($acct in $Accounts) {
                $grantArg = ('{0}:(OI)(CI)M' -f $acct.UserName)
                & icacls $folder /grant $grantArg /T /C /Q | Out-Null
            }
            Write-Host ('[+] Granted read/write access on: ' + $folder) -ForegroundColor Green
        }
    }

    if (Test-Path 'C:\Sync\Emulation') {
        $publicDesktop = [Environment]::GetFolderPath('CommonDesktopDirectory')
        if ($publicDesktop) {
            $shortcutPath = Join-Path $publicDesktop 'Shared Emulation.lnk'
            if ($PSCmdlet.ShouldProcess($shortcutPath, 'Create shared desktop shortcut to C:\Sync\Emulation')) {
                $wsh = New-Object -ComObject WScript.Shell
                $lnk = $wsh.CreateShortcut($shortcutPath)
                $lnk.TargetPath = 'C:\Sync\Emulation'
                $lnk.Description = 'Shared Emulators, ROMs, BIOS, and Saves for Chandler, Chance, and Cham'
                $lnk.Save()
                Write-Host ('[+] Public Desktop shortcut created: ' + $shortcutPath) -ForegroundColor Green
            }
        }
    }
}
else {
    Write-Host '[*] C:\Sync\Emulation not found yet; skipped shared folder ACLs.' -ForegroundColor Yellow
}

Write-Host ''
Write-Host '--- Step 4: Checking Host Network & DuoStream Status ---' -ForegroundColor Cyan
$lanIps = @(Get-NetIPAddress -AddressFamily IPv4 | Where-Object {
    $_.InterfaceAlias -notmatch 'Loopback|vEthernet|Tailscale|VMware' -and $_.IPAddress -notlike '169.254.*'
} | Select-Object -ExpandProperty IPAddress)
$primaryLan = if (@($lanIps).Count -gt 0) { $lanIps[0] } else { '<LAN_IP>' }

$tsIp = ''
if (Get-Command tailscale -ErrorAction SilentlyContinue) {
    $tsIp = (tailscale ip -4 2>$null | Select-Object -First 1)
}
if (-not $tsIp) { $tsIp = '100.82.93.43' }

$duoInstalled = (Test-Path 'C:\Program Files\Duo') -or ($null -ne (Get-Service -Name '*Duo*' -ErrorAction SilentlyContinue))

Write-Host ''
Write-Host '================ ACCOUNT & DUOSTREAM SUMMARY ================' -ForegroundColor Cyan
foreach ($r in $results) {
    Write-Host ('  User: {0,-10} | Status: {1,-24} | Duo Port: {2}' -f $r.Account, $r.Status, $r.DuoPort) -ForegroundColor White
    Write-Host ('    Moonlight LAN       : {0}:{1}' -f $primaryLan, $r.DuoPort) -ForegroundColor Gray
    Write-Host ('    Moonlight Tailscale : {0}:{1}' -f $tsIp, $r.DuoPort) -ForegroundColor Gray
    Write-Host ('    Target Devices      : {0}' -f $r.Devices) -ForegroundColor Gray
}
Write-Host '-------------------------------------------------------------' -ForegroundColor DarkCyan
if ($duoInstalled) {
    Write-Host '  DuoStream Status : INSTALLED' -ForegroundColor Green
}
else {
    Write-Host '  DuoStream Status : Not installed yet' -ForegroundColor Yellow
    Write-Host '  Download URL     : https://github.com/DuoStream/Duo/releases' -ForegroundColor Yellow
    if ($OpenDuoReleases) {
        Start-Process 'https://github.com/DuoStream/Duo/releases'
    }
}
Write-Host '=============================================================' -ForegroundColor Cyan
Write-Host ''
Write-Host 'Next steps in Duo Manager:' -ForegroundColor Green
Write-Host '  1. Install DuoStream from GitHub Releases (run DuoManager as Admin).'
Write-Host '  2. Click Add to create 3 instances: Duo-Chandler (38000), Duo-Chance (38100), Duo-Cham (38200).'
Write-Host '  3. Assign each instance to its matching Windows user & password, enable Sandboxed/Virtual Display, and Start.'
Write-Host '  4. Pair Moonlight/Artemis on Ally, Z Fold 3, and Z Fold 6 using the IP:Port entries above.'
Write-Host ''
