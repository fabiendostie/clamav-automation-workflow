#Requires -Version 5.1

<#
.SYNOPSIS
    Securely remove a confirmed threat with forensic backup.
.DESCRIPTION
    Creates a forensic backup then deletes the quarantined file. Does NOT
    kill Explorer or touch the registry (the old script did both, which was
    dangerous and unnecessary). Replaces remove_threat.bat.
.PARAMETER FilePath
    Full path to the quarantined file.
.PARAMETER VirusName
    ClamAV detection name (for naming the backup).
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$FilePath,
    [string]$VirusName = 'unknown'
)

$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\modules\ClamAVConfig.psm1') -Force

$cfg     = Get-ClamAVSettings
$logFile = Join-Path $cfg.LogsDir 'removals.log'
$ts      = Get-SafeTimestamp

Assert-Directory $cfg.BackupDir

if (-not (Test-Path $FilePath)) {
    Write-ClamAVLog -LogFile $logFile -Message "File not found: $FilePath" -Level ERROR
    return
}

# ── Forensic backup ─────────────────────────────────────────────────────────

$safeName   = ($VirusName -replace '[\\/:*?"<>|]', '_')
$backupName = "${ts}_${safeName}_$(Split-Path $FilePath -Leaf).backup"
$backupPath = Join-Path $cfg.BackupDir $backupName

try {
    Copy-Item -Path $FilePath -Destination $backupPath -Force
    Write-ClamAVLog -LogFile $logFile -Message "BACKUP: $backupPath" -Level ACTION
} catch {
    Write-ClamAVLog -LogFile $logFile -Message "Backup failed: $_" -Level WARN
}

# ── Delete ───────────────────────────────────────────────────────────────────

try {
    Remove-Item -Path $FilePath -Force
    Write-ClamAVLog -LogFile $logFile -Message "REMOVED: $FilePath ($VirusName)" -Level ACTION
} catch {
    # Try taking ownership
    try {
        & takeown /f $FilePath 2>$null | Out-Null
        & icacls $FilePath /grant 'Administrators:F' 2>$null | Out-Null
        Remove-Item -Path $FilePath -Force
        Write-ClamAVLog -LogFile $logFile -Message "REMOVED (elevated): $FilePath ($VirusName)" -Level ACTION
    } catch {
        Write-ClamAVLog -LogFile $logFile -Message "REMOVAL FAILED: $FilePath - manual intervention required" -Level ERROR
    }
}
