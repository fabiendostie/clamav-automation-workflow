#Requires -Version 5.1

<#
.SYNOPSIS
    Update ClamAV virus signature databases.
.DESCRIPTION
    Runs freshclam and optionally reloads the daemon. Replaces
    update_signatures.bat.
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\modules\ClamAVConfig.psm1') -Force

$cfg       = Get-ClamAVSettings
$ts        = Get-SafeTimestamp
$logFile   = Join-Path $cfg.LogsDir "signature_update_$ts.log"
$freshclam = Get-ClamAVBinary 'freshclam'

Assert-Directory $cfg.LogsDir

Write-ClamAVLog -LogFile $logFile -Message 'Signature update started' -Level INFO

$confPath = Join-Path $cfg.ClamAVRoot 'freshclam.conf'
$args_    = if (Test-Path $confPath) { @("--config-file=$confPath") } else { @() }

$proc = Start-Process -FilePath $freshclam -ArgumentList $args_ `
            -Wait -PassThru -NoNewWindow `
            -RedirectStandardOutput (Join-Path $cfg.LogsDir 'freshclam_stdout.tmp')

$stdout = Get-Content (Join-Path $cfg.LogsDir 'freshclam_stdout.tmp') -Raw -ErrorAction SilentlyContinue
Remove-Item (Join-Path $cfg.LogsDir 'freshclam_stdout.tmp') -Force -ErrorAction SilentlyContinue

if ($proc.ExitCode -eq 0) {
    Write-ClamAVLog -LogFile $logFile -Message 'Signatures updated successfully' -Level INFO
} else {
    Write-ClamAVLog -LogFile $logFile -Message "freshclam exited with code $($proc.ExitCode)" -Level WARN
}

# Log signature info if sigtool is available
try {
    $sigtool = Get-ClamAVBinary 'sigtool'
    foreach ($db in @('main.cvd','daily.cld','bytecode.cvd')) {
        $dbPath = Join-Path $cfg.DatabaseDir $db
        if (Test-Path $dbPath) {
            $info = & $sigtool "--info=$dbPath" 2>$null
            $sigLine = ($info | Select-String 'Signatures:') -replace '.*Signatures:\s*', ''
            Write-ClamAVLog -LogFile $logFile -Message "$db : $sigLine signatures" -Level INFO
        }
    }
} catch {
    # sigtool not available; non-critical
}

# Reload daemon if running
if (Test-ClamDRunning) {
    Write-ClamAVLog -LogFile $logFile -Message 'Reloading ClamAV daemon' -Level INFO
    try {
        $clamd = Get-Process -Name 'clamd' -ErrorAction SilentlyContinue
        if ($clamd) {
            Stop-Process -Id $clamd.Id -Force
            Start-Sleep -Seconds 2
            $clamdExe = Get-ClamAVBinary 'clamd'
            Start-Process -FilePath $clamdExe -ArgumentList "--config-file=$(Join-Path $cfg.ClamAVRoot 'clamd.conf')" -WindowStyle Hidden
            Write-ClamAVLog -LogFile $logFile -Message 'Daemon reloaded' -Level INFO
        }
    } catch {
        Write-ClamAVLog -LogFile $logFile -Message "Daemon reload failed: $_" -Level WARN
    }
}

Write-ClamAVLog -LogFile $logFile -Message 'Signature update completed' -Level INFO
