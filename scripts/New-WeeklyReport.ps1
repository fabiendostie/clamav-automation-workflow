#Requires -Version 5.1

<#
.SYNOPSIS
    Generate a weekly ClamAV security report.
.DESCRIPTION
    Analyses detection_trends.csv for the last 7 days and produces a
    human-readable report with threat categories, daily breakdown,
    quarantine status, and recommendations. Replaces generate_weekly_report.bat.
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\modules\ClamAVConfig.psm1') -Force

$cfg        = Get-ClamAVSettings
$ts         = Get-SafeTimestamp
$trendsFile = Join-Path $cfg.LogsDir 'detection_trends.csv'
$reportFile = Join-Path $cfg.ReportsDir "weekly_report_$ts.txt"

Assert-Directory $cfg.ReportsDir

$cutoff = (Get-Date).AddDays(-7)

# ── Load trend data ─────────────────────────────────────────────────────────

$weeklyData = @()
if (Test-Path $trendsFile) {
    $all = Import-Csv $trendsFile -ErrorAction SilentlyContinue
    $weeklyData = $all | Where-Object {
        try { [datetime]::ParseExact($_.Date, 'yyyy-MM-dd', $null) -gt $cutoff } catch { $false }
    }
}

$weekCount = $weeklyData.Count

# ── Build report ─────────────────────────────────────────────────────────────

$sb = [System.Text.StringBuilder]::new()
$null = $sb.AppendLine('================================================================')
$null = $sb.AppendLine('  ClamAV Weekly Security Report')
$null = $sb.AppendLine("  Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
$null = $sb.AppendLine('================================================================')
$null = $sb.AppendLine()

# Summary
$null = $sb.AppendLine("=== SUMMARY ===")
$null = $sb.AppendLine("Detections this week: $weekCount")
$null = $sb.AppendLine()

# Categories
$null = $sb.AppendLine("=== THREAT CATEGORIES ===")
if ($weeklyData.Count -gt 0) {
    $weeklyData | Group-Object Category | Sort-Object Count -Descending | ForEach-Object {
        $null = $sb.AppendLine("  $($_.Name): $($_.Count)")
    }
} else {
    $null = $sb.AppendLine("  No detections this week.")
}
$null = $sb.AppendLine()

# Daily breakdown
$null = $sb.AppendLine("=== DAILY BREAKDOWN ===")
if ($weeklyData.Count -gt 0) {
    $weeklyData | Group-Object Date | Sort-Object Name | ForEach-Object {
        $null = $sb.AppendLine("  $($_.Name): $($_.Count) detection(s)")
    }
} else {
    $null = $sb.AppendLine("  No data.")
}
$null = $sb.AppendLine()

# Quarantine
$null = $sb.AppendLine("=== QUARANTINE STATUS ===")
$qCount = (Get-ChildItem $cfg.QuarantineDir -ErrorAction SilentlyContinue | Measure-Object).Count
$null = $sb.AppendLine("  Files in quarantine: $qCount")
if ($qCount -gt $cfg.QuarantineAlertThreshold) {
    $null = $sb.AppendLine("  WARNING: Quarantine count exceeds threshold ($($cfg.QuarantineAlertThreshold)).")
}
$null = $sb.AppendLine()

# Recommendations
$null = $sb.AppendLine("=== RECOMMENDATIONS ===")
if ($weekCount -eq 0) {
    $null = $sb.AppendLine("  - No threats detected. System appears healthy.")
    $null = $sb.AppendLine("  - Consider running a full scan if not done recently.")
} elseif ($weekCount -lt 3) {
    $null = $sb.AppendLine("  - Low threat activity. Current protection is effective.")
} elseif ($weekCount -lt 10) {
    $null = $sb.AppendLine("  - Moderate threat activity. Review detection patterns.")
    $null = $sb.AppendLine("  - Check for false positives in frequently-detected paths.")
} else {
    $null = $sb.AppendLine("  - HIGH threat activity this week.")
    $null = $sb.AppendLine("  - Review security practices and browsing habits.")
    $null = $sb.AppendLine("  - Consider increasing scan frequency.")
}
$null = $sb.AppendLine()

# Signature info
$null = $sb.AppendLine("=== SIGNATURE DATABASE ===")
foreach ($db in @('main.cvd','daily.cld')) {
    $dbPath = Join-Path $cfg.DatabaseDir $db
    if (Test-Path $dbPath) {
        $age = (Get-Date) - (Get-Item $dbPath).LastWriteTime
        $null = $sb.AppendLine("  $db : updated $($age.Days) day(s) ago")
    }
}
$null = $sb.AppendLine()
$null = $sb.AppendLine('================================================================')
$null = $sb.AppendLine('  END OF REPORT')
$null = $sb.AppendLine('================================================================')

# ── Write report ─────────────────────────────────────────────────────────────

$sb.ToString() | Set-Content $reportFile -Encoding UTF8
Write-Host "Weekly report: $reportFile" -ForegroundColor Green
