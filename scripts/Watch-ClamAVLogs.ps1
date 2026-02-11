#Requires -Version 5.1

<#
.SYNOPSIS
    Real-time ClamAV log monitor with FileSystemWatcher.
.DESCRIPTION
    Watches clamd.log for virus detections using efficient filesystem events
    with periodic polling as a fallback. Replaces realtime_monitor.ps1 and
    monitor_clamav_logs.ps1 (two near-identical scripts in the old codebase).
.PARAMETER PollIntervalSeconds
    Fallback polling interval in seconds. Default 60.
#>

[CmdletBinding()]
param(
    [int]$PollIntervalSeconds = 60
)

$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\modules\ClamAVConfig.psm1') -Force

$cfg             = Get-ClamAVSettings
$logFile         = Join-Path $cfg.LogsDir 'clamd.log'
$positionFile    = Join-Path $cfg.LogsDir 'monitor_position.txt'
$alertLog        = Join-Path $cfg.LogsDir 'virus_alerts.log'

Assert-Directory $cfg.LogsDir

# ── Position tracking ────────────────────────────────────────────────────────

function Get-LastPosition {
    if (Test-Path $positionFile) {
        $val = (Get-Content $positionFile -First 1).Trim()
        if ($val -match '^\d+$') { return [long]$val }
    }
    return 0L
}

function Set-LastPosition ([long]$Position) {
    $Position.ToString() | Set-Content -Path $positionFile -Encoding UTF8 -Force
}

# ── Detection scanner ────────────────────────────────────────────────────────

function Read-NewDetections {
    if (-not (Test-Path $logFile)) { return }

    $lastPos     = Get-LastPosition
    $currentSize = (Get-Item $logFile).Length

    # Handle log rotation
    if ($currentSize -lt $lastPos) { $lastPos = 0L }
    if ($currentSize -le $lastPos) { return }

    # Read only the new bytes
    $stream = [System.IO.FileStream]::new(
        $logFile,
        [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read,
        [System.IO.FileShare]::ReadWrite
    )
    try {
        $stream.Position = $lastPos
        $reader  = [System.IO.StreamReader]::new($stream, [System.Text.Encoding]::UTF8)
        $content = $reader.ReadToEnd()
    } finally {
        $reader.Dispose()
        $stream.Dispose()
    }

    Set-LastPosition $currentSize

    # Find "FOUND" lines (ClamAV's detection marker)
    $detections = $content -split "`n" | Where-Object { $_ -match 'FOUND' }

    if ($detections.Count -eq 0) { return }

    $timestamp = Get-Date -Format 'o'

    foreach ($line in $detections) {
        $entry = [ordered]@{
            timestamp = $timestamp
            level     = 'DETECTION'
            message   = $line.Trim()
        } | ConvertTo-Json -Compress

        $entry | Add-Content -Path $alertLog -Encoding UTF8
    }

    # Trigger alert
    $alertScript = Join-Path $PSScriptRoot 'Send-Alert.ps1'
    if (Test-Path $alertScript) {
        & $alertScript -Title 'ClamAV Real-time Detection' `
                       -Message "$($detections.Count) threat(s) detected. Check virus_alerts.log." `
                       -Severity 'Critical'
    }

    Write-Host "[$(Get-Date -Format 'HH:mm:ss')] $($detections.Count) detection(s) logged" -ForegroundColor Red
}

# ── FileSystemWatcher setup ──────────────────────────────────────────────────

$watcher = $null
if (Test-Path (Split-Path $logFile -Parent)) {
    $watcher = [System.IO.FileSystemWatcher]::new(
        (Split-Path $logFile -Parent),
        (Split-Path $logFile -Leaf)
    )
    $watcher.NotifyFilter      = [System.IO.NotifyFilters]::LastWrite
    $watcher.EnableRaisingEvents = $true

    Register-ObjectEvent -InputObject $watcher -EventName Changed -SourceIdentifier ClamAVLogWatch -Action {
        Start-Sleep -Milliseconds 300
        Read-NewDetections
    } | Out-Null
}

# ── Main loop ────────────────────────────────────────────────────────────────

Write-Host 'ClamAV real-time monitor started. Press Ctrl+C to stop.' -ForegroundColor Cyan

# Initial check
Read-NewDetections

try {
    while ($true) {
        Start-Sleep -Seconds $PollIntervalSeconds
        Read-NewDetections
    }
} finally {
    if ($watcher) {
        Unregister-Event -SourceIdentifier ClamAVLogWatch -ErrorAction SilentlyContinue
        $watcher.Dispose()
    }
    Write-Host 'ClamAV real-time monitor stopped.' -ForegroundColor Yellow
}
