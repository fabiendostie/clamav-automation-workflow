#Requires -Version 5.1

<#
.SYNOPSIS
    Update detection statistics and trend data.
.DESCRIPTION
    Appends detection events to a CSV for trend analysis and maintains
    a running stats summary. Replaces update_stats.bat.
.PARAMETER VirusName
    ClamAV detection name.
.PARAMETER Category
    Threat category (Trojan, Adware, PUP, etc.).
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$VirusName,
    [string]$Category = 'Unknown'
)

$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\modules\ClamAVConfig.psm1') -Force

$cfg        = Get-ClamAVSettings
$trendsFile = Join-Path $cfg.LogsDir 'detection_trends.csv'
$statsFile  = Join-Path $cfg.LogsDir 'detection_stats.json'

Assert-Directory $cfg.LogsDir

# ── Append to trends CSV ────────────────────────────────────────────────────

if (-not (Test-Path $trendsFile)) {
    'Date,Time,VirusName,Category,Action' | Set-Content $trendsFile -Encoding UTF8
}

$now = Get-Date
$row = '{0},{1},"{2}",{3},Detected' -f $now.ToString('yyyy-MM-dd'), $now.ToString('HH:mm:ss'), ($VirusName -replace '"','""'), $Category
$row | Add-Content $trendsFile -Encoding UTF8

# ── Update summary stats ────────────────────────────────────────────────────

$stats = if (Test-Path $statsFile) {
    Get-Content $statsFile -Raw | ConvertFrom-Json
} else {
    [PSCustomObject]@{
        TotalDetections  = 0
        FalsePositives   = 0
        ConfirmedThreats = 0
        LastUpdated      = ''
    }
}

$stats.TotalDetections++
$stats.LastUpdated = $now.ToString('o')

$stats | ConvertTo-Json | Set-Content $statsFile -Encoding UTF8

# ── Trigger weekly report on Sundays ─────────────────────────────────────────

if ($now.DayOfWeek -eq 'Sunday') {
    $reportScript = Join-Path $PSScriptRoot 'New-WeeklyReport.ps1'
    if (Test-Path $reportScript) {
        & $reportScript
    }
}
