#Requires -Version 5.1

<#
.SYNOPSIS
    Verify a file hash against the VirusTotal API.
.DESCRIPTION
    Computes SHA-256 of a file (or its quarantined copy) and queries the
    VirusTotal v3 API. Returns exit codes for use by the virus handler.
    Replaces virustotal_check.ps1.
.PARAMETER FilePath
    Path to the original or quarantined file.
.PARAMETER VirusName
    ClamAV detection name (for logging).
.OUTPUTS
    Exit code: 0 = safe/unknown, 1 = confirmed malicious, 2 = likely false positive.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$FilePath,
    [string]$VirusName = ''
)

$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\modules\ClamAVConfig.psm1') -Force

$cfg     = Get-ClamAVSettings
$logFile = Join-Path $cfg.LogsDir 'virustotal.log'

Assert-Directory $cfg.LogsDir

# ── Load API key ─────────────────────────────────────────────────────────────

$apiKey = $null
if (Test-Path $cfg.VirusTotalApiKeyFile) {
    $raw = (Get-Content $cfg.VirusTotalApiKeyFile -First 1).Trim()
    if ($raw -and $raw -ne 'YOUR_VIRUSTOTAL_API_KEY_HERE') {
        $apiKey = $raw
    }
}

if (-not $apiKey) {
    Write-ClamAVLog -LogFile $logFile -Message 'No VirusTotal API key configured. Skipping check.' -Level WARN
    exit 0
}

# ── Compute hash ─────────────────────────────────────────────────────────────

$hashTarget = $FilePath
if (-not (Test-Path $hashTarget)) {
    # Try quarantine copy
    $hashTarget = Join-Path $cfg.QuarantineDir (Split-Path $FilePath -Leaf)
}

if (-not (Test-Path $hashTarget)) {
    Write-ClamAVLog -LogFile $logFile -Message "File not found for hashing: $FilePath" -Level ERROR
    exit 1  # default to malicious
}

$hash = (Get-FileHash $hashTarget -Algorithm SHA256).Hash
Write-ClamAVLog -LogFile $logFile -Message "Hash: $hash ($VirusName)" -Level INFO

# ── Query VirusTotal ─────────────────────────────────────────────────────────

$headers = @{ 'x-apikey' = $apiKey }
$uri     = "https://www.virustotal.com/api/v3/files/$hash"

try {
    $response = Invoke-RestMethod -Uri $uri -Headers $headers -Method Get -TimeoutSec 30
} catch {
    $status = $_.Exception.Response.StatusCode.value__
    if ($status -eq 404) {
        Write-ClamAVLog -LogFile $logFile -Message "Hash not in VT database" -Level INFO
        exit 0
    }
    if ($status -eq 429) {
        Write-ClamAVLog -LogFile $logFile -Message 'VT rate limit hit' -Level WARN
        exit 1  # default to malicious
    }
    Write-ClamAVLog -LogFile $logFile -Message "VT query failed: $_" -Level ERROR
    exit 1
}

# ── Analyse response ─────────────────────────────────────────────────────────

$stats     = $response.data.attributes.last_analysis_stats
$malicious = [int]$stats.malicious
$suspicious= [int]$stats.suspicious
$clean     = [int]$stats.harmless + [int]$stats.undetected
$total     = $malicious + $suspicious + $clean

Write-ClamAVLog -LogFile $logFile -Message "VT: $malicious malicious, $suspicious suspicious, $clean clean / $total total" -Level INFO

if ($malicious -ge $cfg.VirusTotalMinEngines) {
    Write-ClamAVLog -LogFile $logFile -Message 'CONFIRMED malicious' -Level DETECTION
    exit 1
}

if ($malicious -eq 0 -and $suspicious -eq 0) {
    Write-ClamAVLog -LogFile $logFile -Message 'LIKELY false positive' -Level INFO
    exit 2
}

if ($malicious -le 2 -and $total -gt 50) {
    Write-ClamAVLog -LogFile $logFile -Message 'POSSIBLE false positive (very few detections)' -Level INFO
    exit 2
}

Write-ClamAVLog -LogFile $logFile -Message 'Inconclusive - treating as malicious' -Level WARN
exit 1
