#Requires -Version 5.1
<#
  Dual-path installer logging (local logs\ + %TEMP%\withrun-edge-nginx\latest.log).
#>

$script:InstallerPrimaryLogPath = $null
$script:InstallerFallbackLogPath = $null

function Initialize-InstallerLogFiles {
    param(
        [Parameter(Mandatory)]
        [string] $ScriptDir
    )

    $tempDir = Join-Path $env:TEMP 'withrun-edge-nginx'
    try {
        if (-not (Test-Path $tempDir)) {
            New-Item -ItemType Directory -Path $tempDir -Force | Out-Null
        }
        $script:InstallerFallbackLogPath = Join-Path $tempDir 'latest.log'
    } catch {
        $script:InstallerFallbackLogPath = Join-Path $env:TEMP 'withrun-edge-nginx-latest.log'
    }

    $localLogDir = Join-Path $ScriptDir 'logs'
    try {
        if (-not (Test-Path $localLogDir)) {
            New-Item -ItemType Directory -Path $localLogDir -Force | Out-Null
        }
        $name = 'withrun-edge-nginx-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss')
        $script:InstallerPrimaryLogPath = Join-Path $localLogDir $name
    } catch {
        $script:InstallerPrimaryLogPath = $null
    }
}

function Get-InstallerLogDestinations {
  @(
        $script:InstallerPrimaryLogPath
        $script:InstallerFallbackLogPath
    ) | Where-Object { $_ }
}

function Write-InstallerLog {
    param(
        [ValidateSet('INFO', 'WARN', 'ERROR', 'STEP')]
        [string] $Level,
        [string] $Message
    )

    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line = "[$ts] [$Level] $Message"
    foreach ($path in (Get-InstallerLogDestinations)) {
        try {
            $parent = Split-Path -Parent $path
            if ($parent -and -not (Test-Path $parent)) {
                New-Item -ItemType Directory -Path $parent -Force | Out-Null
            }
            Add-Content -LiteralPath $path -Value $line -Encoding UTF8 -ErrorAction Stop
        } catch {
            # Keep going so at least console output survives
        }
    }

    switch ($Level) {
        'ERROR' { Write-Host $line -ForegroundColor Red }
        'WARN' { Write-Host $line -ForegroundColor Yellow }
        'STEP' { Write-Host "`n==> $Message" -ForegroundColor Cyan }
        default { Write-Host $line }
    }
}

function Show-InstallerLogLocations {
    Write-Host ''
    Write-Host 'Log locations:' -ForegroundColor Cyan
    if ($script:InstallerPrimaryLogPath) {
        Write-Host "  Local:    $script:InstallerPrimaryLogPath"
    } else {
        Write-Host '  Local:    (could not write under script logs\)'
    }
    if ($script:InstallerFallbackLogPath) {
        Write-Host "  Fallback: $script:InstallerFallbackLogPath"
    }
    Write-Host ''
}

function Wait-InstallerConsolePause {
    if (-not [Environment]::UserInteractive) {
        return
    }
    try {
        [void](Read-Host 'Press Enter to close')
    } catch {
        Start-Sleep -Seconds 30
    }
}