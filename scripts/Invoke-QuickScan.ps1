#Requires -Version 5.1

<#
.SYNOPSIS
    Quick scan of high-risk directories using ClamAV.
.DESCRIPTION
    Scans the directories defined in settings.json QuickScanPaths (Downloads,
    Desktop, Documents, Temp) and triggers alerts on detection. Replaces
    quick_scan.bat.
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\modules\ClamAVConfig.psm1') -Force

$cfg       = Get-ClamAVSettings
$ts        = Get-SafeTimestamp
$logFile   = Join-Path $cfg.LogsDir "quick_scan_$ts.log"
$scanner   = if (Test-ClamDRunning) { Get-ClamAVBinary 'clamdscan' } else { Get-ClamAVBinary 'clamscan' }

Assert-Directory $cfg.LogsDir

Write-ClamAVLog -LogFile $logFile -Message 'Quick scan started' -Level INFO

$threatsFound = $false

foreach ($rawPath in $cfg.QuickScanPaths) {
    $path = [Environment]::ExpandEnvironmentVariables($rawPath)

    if (-not (Test-Path $path)) {
        Write-ClamAVLog -LogFile $logFile -Message "Skipping missing path: $path" -Level WARN
        continue
    }

    Write-ClamAVLog -LogFile $logFile -Message "Scanning: $path" -Level INFO

    $args_ = @('--recursive', '--infected', "--log=$logFile", $path)
    $proc  = Start-Process -FilePath $scanner -ArgumentList $args_ -Wait -PassThru -NoNewWindow

    if ($proc.ExitCode -eq 1) {
        $threatsFound = $true
        Write-ClamAVLog -LogFile $logFile -Message "THREATS FOUND in $path" -Level DETECTION
    } elseif ($proc.ExitCode -ne 0) {
        Write-ClamAVLog -LogFile $logFile -Message "Scan error in $path (exit $($proc.ExitCode))" -Level ERROR
    }
}

Write-ClamAVLog -LogFile $logFile -Message 'Quick scan completed' -Level INFO

if ($threatsFound) {
    $alertScript = Join-Path $PSScriptRoot 'Send-Alert.ps1'
    if (Test-Path $alertScript) {
        & $alertScript -Title 'ClamAV Quick Scan Alert' `
                       -Message 'Threats detected during quick scan. Check logs for details.' `
                       -Severity 'Critical'
    }
}
