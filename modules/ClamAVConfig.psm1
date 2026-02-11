#Requires -Version 5.1

<#
.SYNOPSIS
    Shared configuration module for ClamAV Automation Workflow.
.DESCRIPTION
    Provides centralized path resolution, logging, and configuration
    for all ClamAV automation scripts. Import this module instead of
    hardcoding paths.
#>

Set-StrictMode -Version Latest

# ---------- path resolution ----------

$script:SettingsPath = Join-Path $PSScriptRoot '..\config\settings.json'

function Get-ClamAVSettings {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    if (-not (Test-Path $script:SettingsPath)) {
        throw "Settings file not found at $script:SettingsPath. Run Install-ClamAVAutomation.ps1 first."
    }

    $raw = Get-Content $script:SettingsPath -Raw | ConvertFrom-Json

    # Expand environment variables in every string property
    $expanded = [ordered]@{}
    foreach ($prop in $raw.PSObject.Properties) {
        if ($prop.Value -is [string]) {
            $expanded[$prop.Name] = [Environment]::ExpandEnvironmentVariables($prop.Value)
        } else {
            $expanded[$prop.Name] = $prop.Value
        }
    }

    [PSCustomObject]$expanded
}

# ---------- directory helpers ----------

function Assert-Directory {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path $Path)) {
        New-Item -Path $Path -ItemType Directory -Force | Out-Null
    }
}

# ---------- structured logging ----------

function Write-ClamAVLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$LogFile,
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO','WARN','ERROR','DETECTION','ACTION')]
        [string]$Level = 'INFO'
    )

    $entry = [ordered]@{
        timestamp = Get-Date -Format 'o'   # ISO 8601
        level     = $Level
        message   = $Message
        host      = $env:COMPUTERNAME
        user      = $env:USERNAME
    }

    $json = $entry | ConvertTo-Json -Compress
    $json | Add-Content -Path $LogFile -Encoding UTF8

    switch ($Level) {
        'ERROR'     { Write-Error   $Message }
        'WARN'      { Write-Warning $Message }
        'DETECTION' { Write-Host "[!] $Message" -ForegroundColor Red }
        default     { Write-Verbose $Message }
    }
}

# ---------- admin check ----------

function Assert-Administrator {
    [CmdletBinding()]
    param()

    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]$identity
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'This script must be run as Administrator.'
    }
}

# ---------- ClamAV binary helpers ----------

function Get-ClamAVBinary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('clamscan','clamdscan','clamd','freshclam','sigtool')]
        [string]$Name
    )

    $cfg  = Get-ClamAVSettings
    $path = Join-Path $cfg.ClamAVRoot "$Name.exe"

    if (-not (Test-Path $path)) {
        throw "$Name.exe not found at $path"
    }
    $path
}

function Test-ClamDRunning {
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    # Process check
    if (Get-Process -Name 'clamd' -ErrorAction SilentlyContinue) { return $true }

    # Service check
    $svc = Get-Service -Name 'ClamAV' -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -eq 'Running') { return $true }

    # TCP check
    $tcp = Get-NetTCPConnection -LocalPort 3310 -State Listen -ErrorAction SilentlyContinue
    if ($tcp) { return $true }

    return $false
}

# ---------- timestamp helpers ----------

function Get-SafeTimestamp {
    [CmdletBinding()]
    [OutputType([string])]
    param()
    Get-Date -Format 'yyyyMMdd_HHmmss'
}

# ---------- exports ----------

Export-ModuleMember -Function @(
    'Get-ClamAVSettings'
    'Assert-Directory'
    'Write-ClamAVLog'
    'Assert-Administrator'
    'Get-ClamAVBinary'
    'Test-ClamDRunning'
    'Get-SafeTimestamp'
)
