@echo off
REM ================================
REM Daily Slack Briefing Launcher
REM File: C:\Program Files\ClamAV\scripts\slack_briefing.bat
REM Schedule via Task Scheduler to run once daily (e.g. 8:00 AM)
REM ================================

set "SCRIPTS_DIR=C:\Program Files\ClamAV\scripts"

echo [%date% %time%] Starting Slack daily briefing...
powershell.exe -ExecutionPolicy Bypass -File "%SCRIPTS_DIR%\slack_daily_briefing.ps1"

if %ERRORLEVEL% EQU 0 (
    echo [%date% %time%] Slack briefing sent successfully.
) else (
    echo [%date% %time%] ERROR: Slack briefing failed with exit code %ERRORLEVEL%.
)
