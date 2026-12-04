#Requires -Version 5.1
<#
  Starts nginx after reboot if the health check is not already OK.
  Invoked by scheduled task WithRunEdgeNginx (At system startup).
#>
$ErrorActionPreference = 'SilentlyContinue'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$LogDir = Join-Path $ScriptDir 'logs'
$StatePath = Join-Path $ScriptDir 'config\nginx-edge.state.json'

function Write-StartupLog([string] $Message) {
    if (-not (Test-Path $LogDir)) {
        New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    }
    $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    $logFile = Join-Path $LogDir 'nginx-startup.log'
    Add-Content -Path $logFile -Value $line -Encoding UTF8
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
    Write-StartupLog "nginx.exe not found at: $nginxExe"
    exit 1
}

# Allow DHCP / stack to settle after boot
Start-Sleep -Seconds 5

$healthUri = "http://127.0.0.1:$port/check_nginx_health"
try {
    $response = Invoke-WebRequest -Uri $healthUri -UseBasicParsing -TimeoutSec 10
    if ($response.StatusCode -eq 200) {
        Write-StartupLog 'nginx already healthy  -  nothing to do.'
        exit 0
    }
} catch {
    Write-StartupLog "Health check before start failed  -  will start nginx. ($($_.Exception.Message))"
}

try {
    Start-Process -FilePath $nginxExe -WorkingDirectory $nginxRoot -WindowStyle Hidden
    Start-Sleep -Seconds 2
} catch {
    Write-StartupLog "Start-Process failed: $($_.Exception.Message)"
    exit 1
}

try {
    $response = Invoke-WebRequest -Uri $healthUri -UseBasicParsing -TimeoutSec 15
    if ($response.StatusCode -eq 200) {
        Write-StartupLog 'nginx started successfully after boot.'
        exit 0
    }
} catch {
    Write-StartupLog "nginx process started but health check still failed: $($_.Exception.Message)"
    exit 1
}

Write-StartupLog 'Unexpected exit after start attempt.'
exit 1