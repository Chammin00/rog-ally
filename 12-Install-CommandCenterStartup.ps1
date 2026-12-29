<#
.SYNOPSIS
    Phase 12: Install or Remove Persistent Windows Logon Startup Task for the
    ROG Ally & Host Command Center (Port 3090).

.DESCRIPTION
    Creates a Scheduled Task ("ROG-Ally-Command-Center") that launches
    command-center\server.mjs silently at user logon via start-hidden.vbs
    (no popup console window, automatic restart on failure).

.EXAMPLE
    .\12-Install-CommandCenterStartup.ps1
    Installs the logon startup task and starts it immediately.

.EXAMPLE
    .\12-Install-CommandCenterStartup.ps1 -Uninstall
    Stops and removes the startup task.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Uninstall,
    [switch]$StatusOnly,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

$TaskName = 'ROG-Ally-Command-Center'
$VbsPath = Join-Path $ScriptDir 'command-center\start-hidden.vbs'

if ($StatusOnly) {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    $listener = Get-NetTCPConnection -LocalPort 3090 -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    $obj = [PSCustomObject]@{
        TaskInstalled = ($null -ne $task)
        TaskState     = if ($null -ne $task) { [string]$task.State } else { 'Not Installed' }
        ServerRunning = ($null -ne $listener)
        ServerPid     = if ($null -ne $listener) { $listener.OwningProcess } else { $null }
    }
    if ($Json) {
        $obj | ConvertTo-Json -Compress
    } else {
        Write-Host ("Startup Task : {0} ({1})" -f $obj.TaskInstalled, $obj.TaskState)
        Write-Host ("Port 3090    : {0} (PID={1})" -f $(if ($obj.ServerRunning) { 'Running' } else { 'Stopped' }), $obj.ServerPid)
    }
    return
}

if ($Uninstall) {
    $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($null -ne $existing -and $PSCmdlet.ShouldProcess($TaskName, 'Unregister Scheduled Task')) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-Host "[+] Removed Windows startup task '$TaskName'." -ForegroundColor Green
    } else {
        Write-Host "[*] Startup task '$TaskName' was not installed." -ForegroundColor Yellow
    }
    return
}

if (-not (Test-Path -Path $VbsPath)) {
    throw "Missing launcher script: $VbsPath"
}

if ($PSCmdlet.ShouldProcess($TaskName, 'Register persistent user logon task for Command Center')) {
    $action = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument ("`"$VbsPath`"") -WorkingDirectory (Split-Path -Parent $VbsPath)
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $settings = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -StartWhenAvailable `
        -ExecutionTimeLimit ([TimeSpan]::Zero) `
        -RestartCount 3 `
        -RestartInterval (New-TimeSpan -Minutes 1)

    Register-ScheduledTask `
        -TaskName $TaskName `
        -Action $action `
        -Trigger $trigger `
        -Settings $settings `
        -Description 'Keeps the ROG Ally & Host Command Center (http://localhost:3090) running silently in the background.' `
        -Force | Out-Null

    Write-Host "[+] Installed Windows Startup Task '$TaskName' (runs silently at logon)." -ForegroundColor Green

    $alreadyRunning = Get-NetTCPConnection -LocalPort 3090 -State Listen -ErrorAction SilentlyContinue
    if ($null -eq $alreadyRunning) {
        Start-ScheduledTask -TaskName $TaskName
        Start-Sleep -Seconds 2
        Write-Host '[+] Started ROG Ally Command Center on http://localhost:3090' -ForegroundColor Green
    } else {
        Write-Host '[+] Command Center is already listening on port 3090.' -ForegroundColor Green
    }
}
