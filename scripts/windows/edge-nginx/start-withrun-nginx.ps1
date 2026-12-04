#Requires -Version 5.1
<#
  Starts nginx after reboot if the health check is not already OK.
  Installed copy lives under C:\ProgramData\WithRun-EdgeNginx (readable by SYSTEM at boot).
#>
$ErrorActionPreference = 'SilentlyContinue'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$LogDir = Join-Path $ScriptDir 'logs'
$StatePath = Join-Path $ScriptDir 'nginx-edge.state.json'

. (Join-Path $ScriptDir 'installer-automation.ps1')

function Write-StartupLog([string] $Message) {
    if (-not (Test-Path -LiteralPath $LogDir)) {
        New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    }
    $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    $logFile = Join-Path $LogDir 'nginx-startup.log'
    Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8
}

function Write-StartupAutomationLog {
    param(
        [string] $Level,
        [string] $Message
    )
    Write-StartupLog "[$Level] $Message"
}

if (-not (Test-Path -LiteralPath $StatePath)) {
    Write-StartupLog "No state file at $StatePath - skip (run Install-*.bat first)."
    exit 0
}

try {
    $state = Get-Content -LiteralPath $StatePath -Raw | ConvertFrom-Json
} catch {
    Write-StartupLog "Could not read state file: $($_.Exception.Message)"
    exit 1
}

$port = [int]$state.ListenPort
$onLog = ${function:Write-StartupAutomationLog}

$nginxExe = Ensure-NginxCanonicalForWithrun -OnLog $onLog
if (-not $nginxExe) {
    $candidate = [string]$state.NginxExe
    if ($candidate -and (Test-NginxInstallLayout -NginxExe $candidate)) {
        $nginxExe = $candidate
        Write-StartupLog "Using nginx from state: $nginxExe"
    } else {
        Write-StartupLog "nginx not available at C:\nginx and state path invalid: $candidate"
        exit 1
    }
}

$nginxRoot = Split-Path -Parent $nginxExe

Start-Sleep -Seconds 5

if (Test-WithrunNginxHealthEndpointWithRetry -Port $port -Attempts 3 -DelaySeconds 2) {
    Write-StartupLog 'nginx already healthy - nothing to do.'
    exit 0
}

Write-StartupLog 'Health check failed - freeing port 80 / IIS if needed and starting nginx.'
$ok = Restart-WithrunNginxForSetup -NginxExe $nginxExe -NginxRoot $nginxRoot -Port $port -OnLog $onLog

if ($ok) {
    Write-StartupLog 'nginx started successfully after boot.'
    exit 0
}

Write-StartupLog 'nginx still unhealthy after boot start (see logs above in nginx-startup.log).'
exit 1