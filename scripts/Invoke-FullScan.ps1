#Requires -Version 5.1

<#
.SYNOPSIS
    Comprehensive system scan using ClamAV.
.DESCRIPTION
    Scans all fixed drives excluding configured directories. Updates
    signatures first. Replaces weekly_scan.bat and automated_scan.bat.
.PARAMETER SkipUpdate
    Skip the pre-scan signature update.
#>

[CmdletBinding()]
param([switch]$SkipUpdate)

$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\modules\ClamAVConfig.psm1') -Force

$cfg     = Get-ClamAVSettings
$ts      = Get-SafeTimestamp
$logFile = Join-Path $cfg.LogsDir "full_scan_$ts.log"
$scanner = if (Test-ClamDRunning) { Get-ClamAVBinary 'clamdscan' } else { Get-ClamAVBinary 'clamscan' }

Assert-Directory $cfg.LogsDir

Write-ClamAVLog -LogFile $logFile -Message 'Full system scan started' -Level INFO

# Update signatures before scanning
if (-not $SkipUpdate) {
    Write-ClamAVLog -LogFile $logFile -Message 'Updating virus signatures' -Level INFO
    try {
        & (Join-Path $PSScriptRoot 'Update-Signatures.ps1')
    } catch {
        Write-ClamAVLog -LogFile $logFile -Message "Signature update failed: $_" -Level WARN
    }
}

# Build exclusion arguments
$excludeArgs = $cfg.FullScanExcludeDirs | ForEach-Object { "--exclude-dir=$_" }

# Discover fixed drives
$drives = Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType=3' |
          Select-Object -ExpandProperty DeviceID

$threatsFound = $false

foreach ($drive in $drives) {
    $target = "$drive\"
    Write-ClamAVLog -LogFile $logFile -Message "Scanning drive: $target" -Level INFO

    $args_ = @(
        '--recursive'
        '--infected'
        "--log=$logFile"
        "--max-filesize=$($cfg.ScanMaxFileSizeMB)M"
        "--max-scansize=$($cfg.ScanMaxScanSizeMB)M"
    ) + $excludeArgs + @($target)

    $proc = Start-Process -FilePath $scanner -ArgumentList $args_ -Wait -PassThru -NoNewWindow

    if ($proc.ExitCode -eq 1) {
        $threatsFound = $true
        Write-ClamAVLog -LogFile $logFile -Message "THREATS FOUND on $target" -Level DETECTION
    } elseif ($proc.ExitCode -gt 1) {
        Write-ClamAVLog -LogFile $logFile -Message "Scan error on $target (exit $($proc.ExitCode))" -Level ERROR
    }
}

Write-ClamAVLog -LogFile $logFile -Message 'Full system scan completed' -Level INFO

if ($threatsFound) {
    $alertScript = Join-Path $PSScriptRoot 'Send-Alert.ps1'
    if (Test-Path $alertScript) {
        & $alertScript -Title 'ClamAV Full Scan Alert' `
                       -Message 'Threats detected during full system scan. Review logs immediately.' `
                       -Severity 'Critical'
    }
}

# Rotate old scan logs
Get-ChildItem -Path $cfg.LogsDir -Filter '*.log' -ErrorAction SilentlyContinue |
    Where-Object { $_.CreationTime -lt (Get-Date).AddDays(-$cfg.LogRetentionDays) } |
    Remove-Item -Force -ErrorAction SilentlyContinue
