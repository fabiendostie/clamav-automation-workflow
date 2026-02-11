#Requires -Version 5.1
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Master setup script for the ClamAV Automation Workflow.
.DESCRIPTION
    Creates directory structure, sets permissions, registers scheduled tasks,
    deploys config templates, and validates the installation. Replaces
    clamav_automation_setup.bat, clamav_workflow_setup.bat, and
    task_scheduler_setup.ps1.
.PARAMETER Force
    Recreate scheduled tasks even if they already exist.
#>

[CmdletBinding()]
param([switch]$Force)

$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '..\modules\ClamAVConfig.psm1') -Force

$cfg = Get-ClamAVSettings

# ── Step 1: Directory structure ──────────────────────────────────────────────

Write-Host "`n[Step 1] Creating directory structure" -ForegroundColor Cyan

@(
    $cfg.ScriptsDir
    $cfg.ModulesDir
    $cfg.LogsDir
    $cfg.DatabaseDir
    $cfg.QuarantineDir
    $cfg.BackupDir
    $cfg.ConfigDir
    $cfg.ReportsDir
) | ForEach-Object {
    Assert-Directory $_
    Write-Host "  [OK] $_" -ForegroundColor Green
}

# ── Step 2: Permissions ──────────────────────────────────────────────────────

Write-Host "`n[Step 2] Setting directory permissions" -ForegroundColor Cyan

$acl = @{
    $cfg.LogsDir       = 'FullControl'
    $cfg.QuarantineDir = 'FullControl'
    $cfg.BackupDir     = 'FullControl'
    $cfg.ReportsDir    = 'FullControl'
    $cfg.ScriptsDir    = 'ReadAndExecute'
}

foreach ($dir in $acl.Keys) {
    try {
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule(
            'NT AUTHORITY\SYSTEM', $acl[$dir], 'ContainerInherit,ObjectInherit', 'None', 'Allow'
        )
        $dirAcl = Get-Acl $dir
        $dirAcl.AddAccessRule($rule)
        Set-Acl -Path $dir -AclObject $dirAcl
        Write-Host "  [OK] $dir -> $($acl[$dir])" -ForegroundColor Green
    } catch {
        Write-Host "  [WARN] $dir: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

# ── Step 3: Deploy config templates ─────────────────────────────────────────

Write-Host "`n[Step 3] Deploying configuration templates" -ForegroundColor Cyan

$templateDir = Join-Path $PSScriptRoot '..\config'
$templates = @{
    'clamd.conf.template'    = Join-Path $cfg.ClamAVRoot 'clamd.conf'
    'freshclam.conf.template'= Join-Path $cfg.ClamAVRoot 'freshclam.conf'
    'vt_config.txt.template' = $cfg.VirusTotalApiKeyFile
}

foreach ($tpl in $templates.Keys) {
    $src = Join-Path $templateDir $tpl
    $dst = $templates[$tpl]

    if (Test-Path $src) {
        if (-not (Test-Path $dst)) {
            Copy-Item $src $dst
            Write-Host "  [OK] Deployed $tpl -> $dst" -ForegroundColor Green
        } else {
            Write-Host "  [SKIP] $dst already exists" -ForegroundColor DarkGray
        }
    } else {
        Write-Host "  [SKIP] Template not found: $tpl" -ForegroundColor DarkGray
    }
}

# ── Step 4: Register scheduled tasks ────────────────────────────────────────

Write-Host "`n[Step 4] Registering scheduled tasks" -ForegroundColor Cyan

$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable

$tasks = @(
    @{
        Name        = 'ClamAV Daily Quick Scan'
        Description = 'Daily quick scan of high-risk directories'
        Action      = New-ScheduledTaskAction -Execute 'powershell.exe' `
                        -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$($cfg.ScriptsDir)\Invoke-QuickScan.ps1`"" `
                        -WorkingDirectory $cfg.ScriptsDir
        Trigger     = New-ScheduledTaskTrigger -Daily -At $cfg.DailyScanTime
    }
    @{
        Name        = 'ClamAV Signature Updates'
        Description = "Virus signature database updates every $($cfg.SignatureUpdateIntervalHours) hours"
        Action      = New-ScheduledTaskAction -Execute 'powershell.exe' `
                        -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$($cfg.ScriptsDir)\Update-Signatures.ps1`"" `
                        -WorkingDirectory $cfg.ScriptsDir
        Trigger     = New-ScheduledTaskTrigger -Once -At '00:00' `
                        -RepetitionInterval (New-TimeSpan -Hours $cfg.SignatureUpdateIntervalHours) `
                        -RepetitionDuration (New-TimeSpan -Days 365)
    }
    @{
        Name        = 'ClamAV Weekly Full Scan'
        Description = 'Weekly comprehensive system scan'
        Action      = New-ScheduledTaskAction -Execute 'powershell.exe' `
                        -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$($cfg.ScriptsDir)\Invoke-FullScan.ps1`"" `
                        -WorkingDirectory $cfg.ScriptsDir
        Trigger     = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $cfg.WeeklyScanDay -At $cfg.WeeklyScanTime
    }
    @{
        Name        = 'ClamAV Monthly Maintenance'
        Description = "Monthly log cleanup (retain $($cfg.LogRetentionDays) days)"
        Action      = New-ScheduledTaskAction -Execute 'powershell.exe' `
                        -Argument "-NoProfile -ExecutionPolicy Bypass -Command `"Get-ChildItem '$($cfg.LogsDir)' -Filter '*.log' | Where-Object { `$_.CreationTime -lt (Get-Date).AddDays(-$($cfg.LogRetentionDays)) } | Remove-Item -Force`"" `
                        -WorkingDirectory $cfg.ScriptsDir
        Trigger     = New-ScheduledTaskTrigger -Weekly -WeeksInterval 4 -DaysOfWeek $cfg.MaintenanceDay -At $cfg.MaintenanceTime
    }
    @{
        Name        = 'ClamAV Real-time Monitor'
        Description = 'Continuous log monitoring for real-time threat detection'
        Action      = New-ScheduledTaskAction -Execute 'powershell.exe' `
                        -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$($cfg.ScriptsDir)\Watch-ClamAVLogs.ps1`"" `
                        -WorkingDirectory $cfg.ScriptsDir
        Trigger     = New-ScheduledTaskTrigger -AtStartup
    }
)

foreach ($t in $tasks) {
    $existing = Get-ScheduledTask -TaskName $t.Name -ErrorAction SilentlyContinue
    if ($existing -and -not $Force) {
        Write-Host "  [SKIP] $($t.Name) (exists, use -Force to recreate)" -ForegroundColor DarkGray
        continue
    }

    if ($existing) {
        Unregister-ScheduledTask -TaskName $t.Name -Confirm:$false
    }

    $task = New-ScheduledTask -Action $t.Action -Trigger $t.Trigger -Principal $principal -Settings $settings -Description $t.Description
    Register-ScheduledTask -TaskName $t.Name -InputObject $task | Out-Null
    Write-Host "  [OK] $($t.Name)" -ForegroundColor Green
}

# ── Step 5: Validate installation ────────────────────────────────────────────

Write-Host "`n[Step 5] Validating installation" -ForegroundColor Cyan

$checks = @(
    @{ Label = 'ClamAV root exists';   Test = { Test-Path $cfg.ClamAVRoot } }
    @{ Label = 'Scripts directory';     Test = { Test-Path $cfg.ScriptsDir } }
    @{ Label = 'Logs directory';        Test = { Test-Path $cfg.LogsDir } }
    @{ Label = 'Quarantine directory';  Test = { Test-Path $cfg.QuarantineDir } }
    @{ Label = 'Database directory';    Test = { Test-Path $cfg.DatabaseDir } }
)

$passed = 0
foreach ($c in $checks) {
    $ok = & $c.Test
    $icon = if ($ok) { '[OK]' } else { '[FAIL]' }
    $color = if ($ok) { 'Green' } else { 'Red' }
    Write-Host "  $icon $($c.Label)" -ForegroundColor $color
    if ($ok) { $passed++ }
}

# ── Summary ──────────────────────────────────────────────────────────────────

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "  Installation complete ($passed/$($checks.Count) checks passed)" -ForegroundColor $(if ($passed -eq $checks.Count) { 'Green' } else { 'Yellow' })
Write-Host "========================================" -ForegroundColor Cyan
Write-Host @"

Scheduled tasks:
  - Daily Quick Scan     : $($cfg.DailyScanTime) every day
  - Signature Updates    : Every $($cfg.SignatureUpdateIntervalHours) hours
  - Weekly Full Scan     : $($cfg.WeeklyScanDay) at $($cfg.WeeklyScanTime)
  - Monthly Maintenance  : $($cfg.MaintenanceDay) at $($cfg.MaintenanceTime)
  - Real-time Monitor    : At system startup

Quick actions:
  - Dashboard  : scripts\Show-Dashboard.ps1
  - Quick scan : scripts\Invoke-QuickScan.ps1
  - Full scan  : scripts\Invoke-FullScan.ps1
  - Update sigs: scripts\Update-Signatures.ps1
  - Run tests  : scripts\Test-ClamAVWorkflow.ps1
"@
