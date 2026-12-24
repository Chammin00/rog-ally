<#
.SYNOPSIS
    Selectively syncs portable Antigravity rules and custom skills between
    ~/.gemini/config and C:\Sync\Antigravity-Config (mirrored via Syncthing).
    Intentionally excludes credentials, OAuth tokens, caches, and machine-local logs.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('Export', 'Import')]
    [string]$Mode = 'Export',
    [string]$SyncRoot = 'C:\Sync\Antigravity-Config'
)

$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ScriptDir) { $ScriptDir = $PSScriptRoot }
if ($ScriptDir) { Set-Location -Path $ScriptDir }

$geminiConfigRoot = Join-Path $env:USERPROFILE '.gemini\config'
$portableSubdirs = @('skills', 'rules')

if (-not (Test-Path $SyncRoot)) {
    New-Item -Path $SyncRoot -ItemType Directory -Force | Out-Null
}

$results = @()

foreach ($sub in $portableSubdirs) {
    $localPath = Join-Path $geminiConfigRoot $sub
    $syncPath = Join-Path $SyncRoot $sub

    if ($Mode -eq 'Export') {
        $src = $localPath
        $dst = $syncPath
    } else {
        $src = $syncPath
        $dst = $localPath
    }

    if (-not (Test-Path $src)) {
        Write-Warning "Source path does not exist, skipping: $src"
        continue
    }

    if ($PSCmdlet.ShouldProcess("$src -> $dst", "Robocopy ($Mode)")) {
        if (-not (Test-Path $dst)) {
            New-Item -Path $dst -ItemType Directory -Force | Out-Null
        }
        # Mirror portable files, excluding caches, secrets, and node_modules
        $roboArgs = @(
            $src, $dst, '/E', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS',
            '/XD', '.git', 'node_modules', '__pycache__', 'cache',
            '/XF', '*.key', '*.pem', '*.token', '*secret*', '.env*'
        )
        & robocopy.exe @roboArgs | Out-Null
        $rc = $LASTEXITCODE
        # Robocopy exit codes 0-7 indicate success
        if ($rc -ge 8) {
            throw "Robocopy failed for $sub with exit code $rc"
        }

        $results += [PSCustomObject]@{
            Mode        = $Mode
            Folder      = $sub
            Source      = $src
            Destination = $dst
            RobocopyRC  = $rc
        }
    }
}

$results
