#Requires -Version 5.1

<#
.SYNOPSIS
    Validation test suite for the ClamAV Automation Workflow.
.DESCRIPTION
    Tests directory structure, scripts, configuration, permissions,
    PowerShell integration, and optionally EICAR detection. Replaces
    clamav_workflow_test.bat.
.PARAMETER IncludeEicar
    Create and scan an EICAR test file (requires ClamAV binaries).
#>

[CmdletBinding()]
param([switch]$IncludeEicar)

$ErrorActionPreference = 'SilentlyContinue'

Import-Module (Join-Path $PSScriptRoot '..\modules\ClamAVConfig.psm1') -Force -ErrorAction Stop

$cfg = Get-ClamAVSettings

$passed = 0
$failed = 0

function Assert-Test {
    param([string]$Name, [scriptblock]$Test)

    $ok = try { & $Test } catch { $false }
    if ($ok) {
        Write-Host "  [PASS] $Name" -ForegroundColor Green
        $script:passed++
    } else {
        Write-Host "  [FAIL] $Name" -ForegroundColor Red
        $script:failed++
    }
}

Write-Host "`n================================================================" -ForegroundColor Cyan
Write-Host '  ClamAV Automation Workflow - Test Suite' -ForegroundColor Yellow
Write-Host "================================================================`n" -ForegroundColor Cyan

# ── 1. Directory structure ───────────────────────────────────────────────────

Write-Host '[1] Directory Structure' -ForegroundColor Cyan
foreach ($dir in @($cfg.ScriptsDir, $cfg.LogsDir, $cfg.QuarantineDir, $cfg.BackupDir, $cfg.DatabaseDir, $cfg.ReportsDir, $cfg.ConfigDir)) {
    Assert-Test "Directory exists: $dir" { Test-Path $dir }
}

# ── 2. Script files ─────────────────────────────────────────────────────────

Write-Host "`n[2] Script Files" -ForegroundColor Cyan
$scripts = @(
    'Install-ClamAVAutomation.ps1'
    'Invoke-QuickScan.ps1'
    'Invoke-FullScan.ps1'
    'Update-Signatures.ps1'
    'Watch-ClamAVLogs.ps1'
    'Send-Alert.ps1'
    'Invoke-VirusHandler.ps1'
    'Invoke-VirusTotalCheck.ps1'
    'Remove-Threat.ps1'
    'Update-DetectionStats.ps1'
    'Show-Dashboard.ps1'
    'New-WeeklyReport.ps1'
    'Test-ClamAVWorkflow.ps1'
)

foreach ($s in $scripts) {
    Assert-Test "Script exists: $s" { Test-Path (Join-Path $cfg.ScriptsDir $s) }
}

# ── 3. Configuration ────────────────────────────────────────────────────────

Write-Host "`n[3] Configuration" -ForegroundColor Cyan
Assert-Test 'settings.json readable' { (Get-ClamAVSettings) -ne $null }

$clamdConf = Join-Path $cfg.ClamAVRoot 'clamd.conf'
Assert-Test 'clamd.conf exists' { Test-Path $clamdConf }

if (Test-Path $clamdConf) {
    $conf = Get-Content $clamdConf -Raw
    Assert-Test 'clamd.conf has VirusEvent' { $conf -match 'VirusEvent' }
    Assert-Test 'clamd.conf has Quarantine' { $conf -match 'Quarantine' }
    Assert-Test 'clamd.conf has MoveInfected' { $conf -match 'MoveInfected' }
}

# ── 4. VirusTotal config ────────────────────────────────────────────────────

Write-Host "`n[4] VirusTotal Configuration" -ForegroundColor Cyan
Assert-Test 'VT config file exists' { Test-Path $cfg.VirusTotalApiKeyFile }

if (Test-Path $cfg.VirusTotalApiKeyFile) {
    $vtKey = (Get-Content $cfg.VirusTotalApiKeyFile -First 1).Trim()
    if ($vtKey -eq 'YOUR_VIRUSTOTAL_API_KEY_HERE') {
        Write-Host '  [WARN] Default API key placeholder - update with real key' -ForegroundColor Yellow
    } else {
        Assert-Test 'VT API key configured' { $vtKey.Length -gt 10 }
    }
}

# ── 5. Permissions ───────────────────────────────────────────────────────────

Write-Host "`n[5] Permissions" -ForegroundColor Cyan

$testFile = Join-Path $cfg.LogsDir '__perm_test.tmp'
Assert-Test 'Logs directory writable' {
    'test' | Set-Content $testFile -Force -ErrorAction Stop
    Remove-Item $testFile -Force
    $true
}

$testFile = Join-Path $cfg.QuarantineDir '__perm_test.tmp'
Assert-Test 'Quarantine directory writable' {
    'test' | Set-Content $testFile -Force -ErrorAction Stop
    Remove-Item $testFile -Force
    $true
}

# ── 6. Scheduled tasks ──────────────────────────────────────────────────────

Write-Host "`n[6] Scheduled Tasks" -ForegroundColor Cyan
foreach ($tn in @('ClamAV Daily Quick Scan','ClamAV Signature Updates','ClamAV Weekly Full Scan','ClamAV Monthly Maintenance','ClamAV Real-time Monitor')) {
    Assert-Test "Task: $tn" { (Get-ScheduledTask -TaskName $tn -ErrorAction Stop) -ne $null }
}

# ── 7. ClamAV binaries ──────────────────────────────────────────────────────

Write-Host "`n[7] ClamAV Binaries" -ForegroundColor Cyan
foreach ($bin in @('clamscan.exe','freshclam.exe','sigtool.exe')) {
    Assert-Test $bin { Test-Path (Join-Path $cfg.ClamAVRoot $bin) }
}

# ── 8. EICAR detection (optional) ───────────────────────────────────────────

if ($IncludeEicar) {
    Write-Host "`n[8] EICAR Detection Test" -ForegroundColor Cyan
    $testDir = Join-Path $env:TEMP 'clamav_eicar_test'
    New-Item -Path $testDir -ItemType Directory -Force | Out-Null
    $eicarFile = Join-Path $testDir 'eicar.txt'

    # Standard EICAR test string
    'X5O!P%@AP[4\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*' |
        Set-Content $eicarFile -Encoding ASCII

    $scanner = Join-Path $cfg.ClamAVRoot 'clamscan.exe'
    if (Test-Path $scanner) {
        $result = & $scanner $eicarFile 2>&1
        Assert-Test 'EICAR detected by clamscan' { $LASTEXITCODE -eq 1 }
    } else {
        Write-Host '  [SKIP] clamscan.exe not found' -ForegroundColor Yellow
    }

    Remove-Item $testDir -Recurse -Force -ErrorAction SilentlyContinue
}

# ── Summary ──────────────────────────────────────────────────────────────────

Write-Host "`n================================================================" -ForegroundColor Cyan
$total = $passed + $failed
$pct   = if ($total -gt 0) { [math]::Round(($passed / $total) * 100) } else { 0 }
$color = if ($pct -ge 90) { 'Green' } elseif ($pct -ge 70) { 'Yellow' } else { 'Red' }

Write-Host "  Results: $passed passed, $failed failed ($pct%)" -ForegroundColor $color
Write-Host "================================================================`n" -ForegroundColor Cyan

exit $failed
