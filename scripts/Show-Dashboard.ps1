#Requires -Version 5.1

<#
.SYNOPSIS
    Unified ClamAV monitoring dashboard.
.DESCRIPTION
    Displays daemon status, signature info, scheduled tasks, recent scan
    results, and an overall health score. Optionally exports a report.
    Replaces granular_dashboard.ps1 and clean_dashboard.ps1.
.PARAMETER Export
    Write report to a text file in the reports directory.
#>

[CmdletBinding()]
param([switch]$Export)

$ErrorActionPreference = 'SilentlyContinue'

Import-Module (Join-Path $PSScriptRoot '..\modules\ClamAVConfig.psm1') -Force

$cfg = Get-ClamAVSettings

# ── Helpers ──────────────────────────────────────────────────────────────────

function Write-Section ([string]$Label) {
    Write-Host "`n[$Label]" -ForegroundColor Cyan
}

function Write-Ok  ([string]$Msg) { Write-Host "  [OK]   $Msg" -ForegroundColor Green }
function Write-Bad ([string]$Msg) { Write-Host "  [FAIL] $Msg" -ForegroundColor Red }
function Write-Meh ([string]$Msg) { Write-Host "  [WARN] $Msg" -ForegroundColor Yellow }
function Write-Dim ([string]$Msg) { Write-Host "  $Msg" -ForegroundColor DarkGray }

$report = [System.Text.StringBuilder]::new()
function Log ([string]$Msg) { $report.AppendLine($Msg) | Out-Null }

# ── Header ───────────────────────────────────────────────────────────────────

Clear-Host
$banner = @"
================================================================
           ClamAV Monitoring Dashboard
================================================================
  Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
"@
Write-Host $banner -ForegroundColor Cyan
Log $banner

# ── 1. Daemon status ────────────────────────────────────────────────────────

Write-Section 'DAEMON STATUS'
$daemonOk = $false

$proc = Get-Process -Name 'clamd' -ErrorAction SilentlyContinue | Select-Object -First 1
if ($proc) {
    $memMB  = [math]::Round($proc.WorkingSet64 / 1MB, 1)
    $uptime = (Get-Date) - $proc.StartTime
    Write-Ok "Running (PID $($proc.Id), $memMB MB, uptime $($uptime.Days)d $($uptime.Hours)h)"
    Log "Daemon: Running (PID $($proc.Id), $memMB MB)"
    $daemonOk = $true
} else {
    $svc = Get-Service -Name 'ClamAV' -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -eq 'Running') {
        Write-Ok 'Running as Windows service'
        Log 'Daemon: Windows service running'
        $daemonOk = $true
    } else {
        $tcp = Get-NetTCPConnection -LocalPort 3310 -State Listen -ErrorAction SilentlyContinue
        if ($tcp) {
            Write-Ok 'Listening on TCP 3310'
            Log 'Daemon: TCP 3310'
            $daemonOk = $true
        } elseif (Test-Path (Join-Path $cfg.ClamAVRoot 'clamscan.exe')) {
            Write-Meh 'On-demand scanner available (daemon not running)'
            Log 'Daemon: On-demand only'
            $daemonOk = $true
        } else {
            Write-Bad 'ClamAV not operational'
            Log 'Daemon: NOT operational'
        }
    }
}

# ── 2. Signatures ───────────────────────────────────────────────────────────

Write-Section 'SIGNATURES'
$totalSigs = 0

try {
    $sigtool = Join-Path $cfg.ClamAVRoot 'sigtool.exe'
    foreach ($db in @('main.cvd','daily.cld','bytecode.cvd')) {
        $dbPath = Join-Path $cfg.DatabaseDir $db
        if (Test-Path $dbPath) {
            $info    = & $sigtool "--info=$dbPath" 2>$null
            $sigLine = ($info | Select-String 'Signatures:').ToString() -replace '.*Signatures:\s*', ''
            $totalSigs += [int]$sigLine
            Write-Dim "$db : $sigLine signatures"
        }
    }
    if ($totalSigs -gt 0) {
        Write-Ok "Total: $totalSigs signatures"
    } else {
        Write-Bad 'No signatures found'
    }
    Log "Signatures: $totalSigs"
} catch {
    Write-Bad "Cannot read signature databases: $_"
    Log 'Signatures: error'
}

# ── 3. Scheduled tasks ──────────────────────────────────────────────────────

Write-Section 'SCHEDULED TASKS'
$taskNames = @(
    'ClamAV Daily Quick Scan'
    'ClamAV Signature Updates'
    'ClamAV Weekly Full Scan'
    'ClamAV Monthly Maintenance'
    'ClamAV Real-time Monitor'
)

$tasksReady = 0
foreach ($tn in $taskNames) {
    $task = Get-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue
    if ($task) {
        $info = Get-ScheduledTaskInfo -TaskName $tn -ErrorAction SilentlyContinue
        $state = $task.State
        $last  = if ($info) { $info.LastRunTime } else { 'N/A' }

        if ($state -eq 'Ready' -or $state -eq 'Running') {
            Write-Ok "$tn ($state, last: $last)"
            $tasksReady++
        } else {
            Write-Meh "$tn ($state)"
        }
    } else {
        Write-Bad "$tn: not found"
    }
}
Write-Dim "$tasksReady / $($taskNames.Count) tasks ready"
Log "Tasks: $tasksReady / $($taskNames.Count)"

# ── 4. Recent scans ─────────────────────────────────────────────────────────

Write-Section 'RECENT SCANS (7 days)'
$scanLogs = Get-ChildItem -Path $cfg.LogsDir -Filter '*scan*.log' -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -gt (Get-Date).AddDays(-7) } |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 10

$cleanScans = 0; $threatScans = 0

if ($scanLogs) {
    foreach ($sl in $scanLogs) {
        $content = Get-Content $sl.FullName -ErrorAction SilentlyContinue
        $found   = $content | Select-String 'FOUND'
        if ($found) {
            Write-Bad "$($sl.Name): threats detected"
            $threatScans++
        } else {
            Write-Ok "$($sl.Name): clean"
            $cleanScans++
        }
    }
} else {
    Write-Dim 'No recent scan logs found'
}
Log "Scans: $cleanScans clean, $threatScans with threats"

# ── 5. Quarantine ────────────────────────────────────────────────────────────

Write-Section 'QUARANTINE'
$qCount = (Get-ChildItem $cfg.QuarantineDir -ErrorAction SilentlyContinue | Measure-Object).Count
if ($qCount -eq 0) {
    Write-Ok 'Quarantine empty'
} elseif ($qCount -lt $cfg.QuarantineAlertThreshold) {
    Write-Meh "$qCount file(s) quarantined"
} else {
    Write-Bad "$qCount file(s) quarantined (threshold: $($cfg.QuarantineAlertThreshold))"
}
Log "Quarantine: $qCount files"

# ── 6. Health score ──────────────────────────────────────────────────────────

Write-Section 'HEALTH SCORE'

$checks = @(
    @{ Label = 'ClamAV operational';   Pass = $daemonOk }
    @{ Label = 'Signatures loaded';    Pass = ($totalSigs -gt 0) }
    @{ Label = 'All tasks ready';      Pass = ($tasksReady -eq $taskNames.Count) }
    @{ Label = 'No recent threats';    Pass = ($threatScans -eq 0) }
    @{ Label = 'Quarantine under threshold'; Pass = ($qCount -lt $cfg.QuarantineAlertThreshold) }
)

$passed = ($checks | Where-Object { $_.Pass }).Count
$pct    = [math]::Round(($passed / $checks.Count) * 100)
$rating = switch ($pct) {
    { $_ -ge 90 } { 'EXCELLENT'; break }
    { $_ -ge 70 } { 'GOOD'; break }
    { $_ -ge 50 } { 'FAIR'; break }
    default        { 'POOR' }
}
$color = switch ($pct) {
    { $_ -ge 90 } { 'Green'; break }
    { $_ -ge 70 } { 'Yellow'; break }
    default        { 'Red' }
}

foreach ($c in $checks) {
    if ($c.Pass) { Write-Ok $c.Label } else { Write-Bad $c.Label }
}

Write-Host "`n  SCORE: $passed/$($checks.Count) ($pct%) - $rating" -ForegroundColor $color

Log "Health: $passed/$($checks.Count) ($pct%) - $rating"

# ── Footer ───────────────────────────────────────────────────────────────────

Write-Host "`n================================================================" -ForegroundColor Cyan
Write-Host "  $rating ($pct%)" -ForegroundColor $color
Write-Host '================================================================' -ForegroundColor Cyan

# ── Export ───────────────────────────────────────────────────────────────────

if ($Export) {
    Assert-Directory $cfg.ReportsDir
    $path = Join-Path $cfg.ReportsDir "dashboard_$(Get-SafeTimestamp).txt"
    $report.ToString() | Set-Content $path -Encoding UTF8
    Write-Host "`nReport exported: $path" -ForegroundColor DarkGray
}
