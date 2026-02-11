#Requires -Version 5.1

<#
.SYNOPSIS
    Orchestrates the full threat response workflow.
.DESCRIPTION
    When ClamAV detects a threat (via VirusEvent), this script:
      1. Logs the detection
      2. Verifies quarantine status
      3. Checks VirusTotal
      4. Removes confirmed threats (with forensic backup)
      5. Updates statistics
    Replaces virus_handler.bat.
.PARAMETER VirusName
    ClamAV detection name (passed by ClamAV as %v).
.PARAMETER FilePath
    Original file path (passed by ClamAV as %f).
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$VirusName,
    [Parameter(Mandatory)][string]$FilePath
)

$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\modules\ClamAVConfig.psm1') -Force

$cfg       = Get-ClamAVSettings
$ts        = Get-SafeTimestamp
$logFile   = Join-Path $cfg.LogsDir 'detections.log'

Assert-Directory $cfg.LogsDir
Assert-Directory $cfg.QuarantineDir
Assert-Directory $cfg.BackupDir

# ── 1. Log detection ────────────────────────────────────────────────────────

Write-ClamAVLog -LogFile $logFile -Message "DETECTION: $VirusName in $FilePath" -Level DETECTION

# ── 2. Verify quarantine ────────────────────────────────────────────────────

$quarantinedFile = Join-Path $cfg.QuarantineDir (Split-Path $FilePath -Leaf)
if (Test-Path $quarantinedFile) {
    Write-ClamAVLog -LogFile $logFile -Message "QUARANTINED: $FilePath -> $quarantinedFile" -Level ACTION
} else {
    Write-ClamAVLog -LogFile $logFile -Message "Quarantine not confirmed for $FilePath" -Level WARN
}

# ── 3. VirusTotal verification ──────────────────────────────────────────────

$vtScript = Join-Path $PSScriptRoot 'Invoke-VirusTotalCheck.ps1'
$vtExitCode = 0

if (Test-Path $vtScript) {
    try {
        & $vtScript -FilePath $FilePath -VirusName $VirusName
        $vtExitCode = $LASTEXITCODE
    } catch {
        Write-ClamAVLog -LogFile $logFile -Message "VirusTotal check failed: $_" -Level WARN
        $vtExitCode = 1  # default to malicious
    }
}

# ── 4. Threat removal (confirmed malicious) ─────────────────────────────────

if ($vtExitCode -eq 1) {
    Write-ClamAVLog -LogFile $logFile -Message "CONFIRMED MALICIOUS: $VirusName" -Level DETECTION

    $removeScript = Join-Path $PSScriptRoot 'Remove-Threat.ps1'
    if (Test-Path $removeScript) {
        & $removeScript -FilePath $quarantinedFile -VirusName $VirusName
    }
} elseif ($vtExitCode -eq 2) {
    Write-ClamAVLog -LogFile $logFile -Message "LIKELY FALSE POSITIVE: $VirusName - manual review recommended" -Level WARN
} else {
    Write-ClamAVLog -LogFile $logFile -Message "VT inconclusive for $VirusName - manual review recommended" -Level WARN
}

# ── 5. Update statistics ────────────────────────────────────────────────────

$statsScript = Join-Path $PSScriptRoot 'Update-DetectionStats.ps1'
if (Test-Path $statsScript) {
    & $statsScript -VirusName $VirusName -Category (
        switch -Regex ($VirusName) {
            'Trojan'     { 'Trojan' }
            'Adware'     { 'Adware' }
            'PUP|PUA'    { 'PUP' }
            'Worm'       { 'Worm' }
            'Ransom'     { 'Ransomware' }
            'Backdoor'   { 'Backdoor' }
            'Rootkit'    { 'Rootkit' }
            default      { 'Unknown' }
        }
    )
}

# ── 6. Alert ─────────────────────────────────────────────────────────────────

$alertScript = Join-Path $PSScriptRoot 'Send-Alert.ps1'
if (Test-Path $alertScript) {
    & $alertScript -Title "Virus Detected: $VirusName" `
                   -Message "File: $FilePath`nAction: $(if ($vtExitCode -eq 1) {'Removed'} elseif ($vtExitCode -eq 2) {'False positive - review'} else {'Quarantined - review'})" `
                   -Severity 'Critical'
}

Write-ClamAVLog -LogFile $logFile -Message "Handler complete for $VirusName (VT exit: $vtExitCode)" -Level INFO
