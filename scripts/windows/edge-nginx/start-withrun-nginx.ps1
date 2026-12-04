#Requires -Version 5.1
<#
  Starts nginx after reboot if the health check is not already OK.
  Invoked by scheduled task WithRunEdgeNginx (At system startup).
#>
$ErrorActionPreference = 'SilentlyContinue'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$LogDir = Join-Path $ScriptDir 'logs'
$StatePath = Join-Path $ScriptDir 'config\nginx-edge.state.json'

. (Join-Path $ScriptDir 'installer-automation.ps1')

function Write-StartupLog([string] $Message) {
    if (-not (Test-Path $LogDir)) {
        New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    }
    $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    $logFile = Join-Path $LogDir 'nginx-startup.log'
    Add-Content -Path $logFile -Value $line -Encoding UTF8
}

function Write-StartupAutomationLog {
    param(
        [string] $Level,
        [string] $Message
    )
    Write-StartupLog "[$Level] $Message"
}

if (-not (Test-Path $StatePath)) {
    Write-StartupLog 'No config\nginx-edge.state.json  -  skip (run installer first).'
    exit 0
}

try {
    $state = Get-Content $StatePath -Raw | ConvertFrom-Json
} catch {
    Write-StartupLog "Could not read state file: $($_.Exception.Message)"
    exit 1
}

$nginxExe = [string]$state.NginxExe
$nginxRoot = [string]$state.NginxRoot
$port = [int]$state.ListenPort

if (-not $nginxExe -or -not (Test-Path -LiteralPath $nginxExe)) {
    $resolved = Find-NginxExe
    if ($resolved) {
        Write-StartupLog "State path missing; using discovered nginx.exe at $resolved"
        $nginxExe = $resolved
        $nginxRoot = Split-Path -Parent $nginxExe
    } else {
        Write-StartupLog "nginx.exe not found at: $nginxExe"
        exit 1
    }
}

# Allow DHCP / stack to settle after boot
Start-Sleep -Seconds 5

if (Test-WithrunNginxHealthEndpoint -Port $port) {
    Write-StartupLog 'nginx already healthy  -  nothing to do.'
    exit 0
}

Write-StartupLog 'Health check failed before start  -  freeing port 80 / IIS if needed and starting nginx.'
$onLog = ${function:Write-StartupAutomationLog}
Ensure-HttpListenPortForNginx -Port $port -OnLog $onLog

try {
    Start-WithrunNginxProcess -NginxExe $nginxExe -NginxRoot $nginxRoot -OnLog $onLog
} catch {
    Write-StartupLog "Start-WithrunNginxProcess failed: $($_.Exception.Message)"
    exit 1
}

if (Test-WithrunNginxHealthEndpoint -Port $port) {
    Write-StartupLog 'nginx started successfully after boot.'
    exit 0
}

Write-StartupLog 'nginx process started but WithRun health check still failed (IIS or another service may still own the port).'
exit 1