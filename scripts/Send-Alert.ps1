#Requires -Version 5.1

<#
.SYNOPSIS
    Unified notification system for ClamAV alerts.
.DESCRIPTION
    Sends alerts via Windows toast notifications, desktop files, and system
    sounds based on settings.json configuration. Replaces toast_notification.ps1,
    simple_alert.ps1, and virus_alert.bat.
.PARAMETER Title
    Alert title text.
.PARAMETER Message
    Alert body text.
.PARAMETER Severity
    One of Info, Warning, Critical. Affects icon and sound.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Title,
    [Parameter(Mandatory)][string]$Message,
    [ValidateSet('Info','Warning','Critical')]
    [string]$Severity = 'Warning'
)

$ErrorActionPreference = 'SilentlyContinue'

Import-Module (Join-Path $PSScriptRoot '..\modules\ClamAVConfig.psm1') -Force

$cfg = Get-ClamAVSettings

# ── Toast notification ───────────────────────────────────────────────────────

if ($cfg.Notifications.Toast) {
    try {
        [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
        [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null

        $scenario = if ($Severity -eq 'Critical') { 'urgent' } else { 'default' }
        $xml = @"
<toast scenario="$scenario">
    <visual>
        <binding template="ToastGeneric">
            <text>$([System.Security.SecurityElement]::Escape($Title))</text>
            <text>$([System.Security.SecurityElement]::Escape($Message))</text>
        </binding>
    </visual>
    <audio src="ms-winsoundevent:Notification.Default" loop="false"/>
</toast>
"@
        $doc = [Windows.Data.Xml.Dom.XmlDocument]::new()
        $doc.LoadXml($xml)

        $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
        $toast = [Windows.UI.Notifications.ToastNotification]::new($doc)
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show($toast)
    } catch {
        # Toast API unavailable (e.g. headless server) - fall through to desktop alert
    }
}

# ── Desktop alert file ───────────────────────────────────────────────────────

if ($cfg.Notifications.Desktop) {
    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $alertFile = Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'ClamAV_ALERT.txt'

    @"
$('=' * 60)
  CLAMAV SECURITY ALERT
$('=' * 60)
  Time     : $timestamp
  Severity : $Severity
  Title    : $Title
  Details  : $Message
$('=' * 60)
  Review logs: $($cfg.LogsDir)\virus_alerts.log
$('=' * 60)
"@ | Set-Content -Path $alertFile -Encoding UTF8 -Force
}

# ── System sound ─────────────────────────────────────────────────────────────

if ($cfg.Notifications.Sound) {
    $soundFile = switch ($Severity) {
        'Critical' { 'C:\Windows\Media\Windows Critical Stop.wav' }
        'Warning'  { 'C:\Windows\Media\Windows Exclamation.wav' }
        default    { 'C:\Windows\Media\Windows Notify.wav' }
    }

    if (Test-Path $soundFile) {
        try {
            $player = [System.Media.SoundPlayer]::new($soundFile)
            $player.PlaySync()
            $player.Dispose()
        } catch { }
    }
}
