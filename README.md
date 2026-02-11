# ClamAV Automation Workflow

Automated malware protection for Windows using ClamAV, written entirely in
modern PowerShell (5.1+). Provides scheduled scanning, real-time log
monitoring, VirusTotal integration, toast notifications, and a health
dashboard -- all driven by a single `settings.json` configuration file.

## Quick Start

```powershell
# 1. Install (run as Administrator)
powershell -ExecutionPolicy Bypass -File scripts\Install-ClamAVAutomation.ps1

# 2. Verify
powershell -ExecutionPolicy Bypass -File scripts\Test-ClamAVWorkflow.ps1

# 3. View dashboard
powershell -ExecutionPolicy Bypass -File scripts\Show-Dashboard.ps1
```

## Project Structure

```
clamav-automation-workflow/
├── config/
│   ├── settings.json              # Central configuration (paths, schedules, options)
│   ├── clamd.conf.template        # ClamAV daemon config template
│   ├── freshclam.conf.template    # Signature updater config template
│   └── vt_config.txt.template     # VirusTotal API key placeholder
├── modules/
│   └── ClamAVConfig.psm1          # Shared PowerShell module (paths, logging, helpers)
├── scripts/
│   ├── Install-ClamAVAutomation.ps1   # Master setup & scheduled-task registration
│   ├── Invoke-QuickScan.ps1           # Daily quick scan (Downloads, Desktop, Temp, Docs)
│   ├── Invoke-FullScan.ps1            # Weekly full-system scan with sig update
│   ├── Update-Signatures.ps1          # Signature database update + daemon reload
│   ├── Watch-ClamAVLogs.ps1           # Real-time log monitor (FileSystemWatcher + poll)
│   ├── Send-Alert.ps1                 # Unified notification (toast, desktop file, sound)
│   ├── Invoke-VirusHandler.ps1        # Threat response orchestrator (ClamAV VirusEvent)
│   ├── Invoke-VirusTotalCheck.ps1     # VirusTotal API v3 hash verification
│   ├── Remove-Threat.ps1              # Forensic backup + secure deletion
│   ├── Update-DetectionStats.ps1      # Detection statistics & trend CSV
│   ├── Show-Dashboard.ps1             # Health dashboard with optional export
│   ├── New-WeeklyReport.ps1           # Weekly security report generator
│   └── Test-ClamAVWorkflow.ps1        # Validation test suite
├── .gitignore
├── LICENSE
└── README.md
```

## Configuration

All settings live in **`config/settings.json`**. Key options:

| Setting | Default | Description |
|---------|---------|-------------|
| `ClamAVRoot` | `C:\Program Files\ClamAV` | ClamAV installation directory |
| `QuickScanPaths` | Downloads, Desktop, Documents, Temp | Directories for daily quick scan |
| `FullScanExcludeDirs` | System32, SysWOW64, Windows Defender | Excluded from full scans |
| `SignatureUpdateIntervalHours` | 4 | How often signatures are refreshed |
| `LogRetentionDays` | 30 | Automatic log cleanup threshold |
| `DailyScanTime` | 09:00 | When the daily quick scan runs |
| `WeeklyScanDay` / `WeeklyScanTime` | Sunday 02:00 | When the weekly full scan runs |
| `VirusTotalMinEngines` | 3 | Minimum VT detections to confirm malicious |
| `Notifications.Toast` | true | Enable Windows toast notifications |
| `Notifications.Desktop` | true | Write alert file to Public Desktop |
| `Notifications.Sound` | true | Play system alert sound |

Environment variables (e.g. `%USERPROFILE%`) are expanded at runtime.

## Scheduled Tasks

The installer registers five tasks in Windows Task Scheduler:

| Task | Schedule | Script |
|------|----------|--------|
| ClamAV Daily Quick Scan | Daily at 09:00 | `Invoke-QuickScan.ps1` |
| ClamAV Signature Updates | Every 4 hours | `Update-Signatures.ps1` |
| ClamAV Weekly Full Scan | Sundays at 02:00 | `Invoke-FullScan.ps1` |
| ClamAV Monthly Maintenance | 1st Monday 03:00 | Log cleanup |
| ClamAV Real-time Monitor | At startup | `Watch-ClamAVLogs.ps1` |

## Threat Response Flow

```
Detection (ClamAV) -> Invoke-VirusHandler.ps1
  1. Log detection
  2. Verify quarantine
  3. Query VirusTotal
  4. If confirmed: forensic backup + delete (Remove-Threat.ps1)
  5. Update stats (Update-DetectionStats.ps1)
  6. Send alert (Send-Alert.ps1)
```

## Logging

All logs use JSON-lines format (one JSON object per line) for easy parsing:

```json
{"timestamp":"2026-02-11T09:15:00.0000000-05:00","level":"DETECTION","message":"Eicar-Signature FOUND in C:\\test.txt","host":"PC","user":"admin"}
```

Log files are stored in the configured `LogsDir` and automatically rotated
after `LogRetentionDays`.

## Requirements

- Windows 10/11
- PowerShell 5.1+ (ships with Windows)
- ClamAV for Windows installed at `ClamAVRoot`
- Administrator privileges for setup and scheduled tasks

## VirusTotal Integration

1. Get a free API key from <https://www.virustotal.com/gui/join-us>
2. Put the key (one line) in `config/vt_config.txt`
3. The handler will automatically verify detections before removal

## License

MIT -- see [LICENSE](LICENSE).
