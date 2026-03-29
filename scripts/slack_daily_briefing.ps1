# ClamAV Daily Slack Briefing
# Gathers system status, scan results, and detection trends
# then posts a summarized daily briefing to a Slack channel via webhook.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File slack_daily_briefing.ps1
#
# Configuration:
#   Set the CLAMAV_SLACK_WEBHOOK environment variable to your Slack Incoming Webhook URL,
#   or place the URL in config\slack_webhook.txt (one line, no trailing whitespace).

param(
    [string]$WebhookUrl = "",
    [string]$ClamAVPath = "C:\Program Files\ClamAV",
    [string]$Channel = ""
)

# ---------------------------------------------------------------------------
# Resolve the Slack webhook URL
# ---------------------------------------------------------------------------
if (-not $WebhookUrl) {
    $WebhookUrl = $env:CLAMAV_SLACK_WEBHOOK
}
if (-not $WebhookUrl) {
    $cfgFile = Join-Path $PSScriptRoot "..\config\slack_webhook.txt"
    if (Test-Path $cfgFile) {
        $WebhookUrl = (Get-Content $cfgFile -First 1).Trim()
    }
}
if (-not $WebhookUrl) {
    Write-Error "No Slack webhook URL configured. Set CLAMAV_SLACK_WEBHOOK or create config\slack_webhook.txt."
    exit 1
}

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
$LogDir      = Join-Path $ClamAVPath "logs"
$DBDir       = Join-Path $ClamAVPath "database"
$StatsFile   = Join-Path $LogDir "detection_stats.txt"
$TrendsFile  = Join-Path $LogDir "detection_trends.csv"
$ScanLogDir  = $LogDir  # scan logs live here

# ---------------------------------------------------------------------------
# 1. Daemon status
# ---------------------------------------------------------------------------
$daemonProc = Get-Process -Name "clamd" -ErrorAction SilentlyContinue | Select-Object -First 1
if ($daemonProc) {
    $memMB       = [math]::Round($daemonProc.WorkingSet64 / 1MB, 1)
    $daemonText  = "Running ($memMB MB)"
    $daemonEmoji = ":white_check_mark:"
} else {
    $daemonText  = "Stopped"
    $daemonEmoji = ":red_circle:"
}

# ---------------------------------------------------------------------------
# 2. Signature database freshness
# ---------------------------------------------------------------------------
$sigTotal   = 0
$sigFresh   = "Unknown"
$sigColor   = "warning"

try {
    $sigtool = Join-Path $ClamAVPath "sigtool.exe"

    $mainInfo  = & $sigtool --info="$DBDir\main.cvd" 2>$null
    $mainSigs  = ($mainInfo | Select-String "Signatures:").ToString().Split(":")[1].Trim()

    $dailyFile = if (Test-Path "$DBDir\daily.cld") { "$DBDir\daily.cld" } else { "$DBDir\daily.cvd" }
    $dailyInfo = & $sigtool --info=$dailyFile 2>$null
    $dailySigs = ($dailyInfo | Select-String "Signatures:").ToString().Split(":")[1].Trim()
    $dailyDate = ($dailyInfo | Select-String "Build time:").ToString().Split(":",2)[1].Trim()

    $sigTotal = [int]$mainSigs + [int]$dailySigs

    $age = (Get-Date) - [datetime]::ParseExact($dailyDate.Substring(0,11), "dd MMM yyyy", $null)
    if ($age.Days -le 1) {
        $sigFresh = "Current (updated today)"
        $sigColor = "good"
    } elseif ($age.Days -le 3) {
        $sigFresh = "Recent ($($age.Days) days old)"
        $sigColor = "warning"
    } else {
        $sigFresh = "Outdated ($($age.Days) days old)"
        $sigColor = "danger"
    }
} catch {
    $sigFresh = "Error reading databases"
    $sigColor = "danger"
}

# ---------------------------------------------------------------------------
# 3. Scheduled-task health
# ---------------------------------------------------------------------------
$taskNames  = @("ClamAV Daily Quick Scan", "ClamAV Signature Updates", "ClamAV Weekly Full Scan")
$tasksReady = 0
$taskLines  = @()
foreach ($name in $taskNames) {
    $task = Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
    if ($task -and $task.State -eq "Ready") {
        $tasksReady++
        $taskLines += "  :white_check_mark: $name"
    } else {
        $taskLines += "  :x: $name"
    }
}

# ---------------------------------------------------------------------------
# 4. Detection summary (last 24 h)
# ---------------------------------------------------------------------------
$detectionsToday   = 0
$categorySummary   = ""
$recentDetections  = @()

if (Test-Path $TrendsFile) {
    try {
        $trends    = Import-Csv $TrendsFile
        $yesterday = (Get-Date).AddDays(-1)
        $recent    = $trends | Where-Object {
            [DateTime]::ParseExact($_.Date, "yyyy-MM-dd", $null) -ge $yesterday
        }
        $detectionsToday = $recent.Count

        if ($detectionsToday -gt 0) {
            $byCategory = $recent | Group-Object Category | Sort-Object Count -Descending
            $categorySummary = ($byCategory | ForEach-Object { "$($_.Name): $($_.Count)" }) -join ", "

            # Keep the 5 most recent for the briefing
            $recentDetections = $recent | Select-Object -Last 5 | ForEach-Object {
                "  - $($_.Date) $($_.Time) | $($_.VirusName) ($($_.Category))"
            }
        }
    } catch {
        $categorySummary = "Unable to parse trend data"
    }
}

# ---------------------------------------------------------------------------
# 5. Latest scan result summary
# ---------------------------------------------------------------------------
$lastScanSummary = "No recent scan logs found"
$scanLogs = Get-ChildItem -Path $ScanLogDir -Filter "*scan*.log" -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1

if ($scanLogs) {
    $content = Get-Content $scanLogs.FullName -Raw -ErrorAction SilentlyContinue
    if ($content -match "SCAN SUMMARY") {
        $summaryBlock = ($content -split "SCAN SUMMARY")[1]
        # Grab the next few meaningful lines
        $summaryLines = ($summaryBlock -split "`n" | Where-Object { $_.Trim() -ne "" } | Select-Object -First 6) -join "`n"
        $lastScanSummary = $summaryLines.Trim()
    }
}

# ---------------------------------------------------------------------------
# 6. Overall health score (mirrors clean_dashboard.ps1 logic)
# ---------------------------------------------------------------------------
$score = 0
if ($daemonProc)       { $score++ }
if ($sigTotal -gt 8000000) { $score++ }
if ($tasksReady -eq $taskNames.Count) { $score++ }
if ((Get-ChildItem $LogDir -Filter "*.log" -ErrorAction SilentlyContinue).Count -gt 0) { $score++ }

$pct = [math]::Round(($score / 4) * 100)
switch ($true) {
    ($pct -ge 90)  { $healthText = "Fully Operational ($pct%)"; $healthEmoji = ":large_green_circle:" }
    ($pct -ge 70)  { $healthText = "Mostly Operational ($pct%)"; $healthEmoji = ":large_yellow_circle:" }
    default        { $healthText = "Needs Attention ($pct%)";    $healthEmoji = ":red_circle:" }
}

# ---------------------------------------------------------------------------
# 7. Build the Slack message payload
# ---------------------------------------------------------------------------
$today = Get-Date -Format "yyyy-MM-dd"

$detectionBlock = if ($detectionsToday -eq 0) {
    ":shield: No threats detected in the last 24 hours."
} else {
    $lines = @(":warning: *$detectionsToday detection(s)* in the last 24 hours")
    if ($categorySummary) { $lines += "Categories: $categorySummary" }
    if ($recentDetections) { $lines += ""; $lines += $recentDetections }
    $lines -join "`n"
}

$text = @"
$healthEmoji *ClamAV Daily Briefing* — $today

*System Health:* $healthText

*Daemon:* $daemonEmoji $daemonText
*Signatures:* $sigTotal total — $sigFresh
*Scheduled Tasks:* $tasksReady / $($taskNames.Count) ready
$($taskLines -join "`n")

*Detections (24 h):*
$detectionBlock

*Last Scan Summary:*
``````
$lastScanSummary
``````
"@

$payload = @{ text = $text }
if ($Channel) { $payload["channel"] = $Channel }

$json = $payload | ConvertTo-Json -Depth 4 -Compress

# ---------------------------------------------------------------------------
# 8. Post to Slack
# ---------------------------------------------------------------------------
try {
    $response = Invoke-RestMethod -Uri $WebhookUrl -Method Post -ContentType "application/json" -Body $json -ErrorAction Stop
    Write-Output "Slack daily briefing sent successfully."
} catch {
    Write-Error "Failed to send Slack briefing: $_"
    exit 1
}
