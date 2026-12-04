#Requires -Version 5.1
<#
  Double-click entry: requests UAC elevation, then runs withrun-edge-nginx-setup.ps1.
  If the user cancels UAC, shows an error dialog and exits non-zero.
#>
param(
    [Parameter(Mandatory)]
    [ValidateSet('Production', 'Testing')]
    [string] $Environment
)

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$SetupScript = Join-Path $ScriptDir 'withrun-edge-nginx-setup.ps1'

. (Join-Path $ScriptDir 'installer-logging.ps1')
Initialize-InstallerLogFiles -ScriptDir $ScriptDir
Write-InstallerLog 'INFO' "invoke-elevated-setup.ps1 started (Environment=$Environment)"

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Show-UacOrElevationError([string] $Detail) {
    Write-InstallerLog 'ERROR' $Detail
    try {
        Add-Type -AssemblyName System.Windows.Forms | Out-Null
        [void][System.Windows.Forms.MessageBox]::Show(
            $Detail,
            'WithRun edge nginx setup',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        )
    } catch {
        Write-Host $Detail -ForegroundColor Red
    }
}

function Exit-InvokeWithCode {
    param([int] $Code)
    if ($Code -ne 0) {
        Show-InstallerLogLocations
        Wait-InstallerConsolePause
    }
    exit $Code
}

try {
    . (Join-Path $ScriptDir 'platform-requirements.ps1')
} catch {
    $msg = "Could not load platform-requirements.ps1: $($_.Exception.Message)"
    Show-UacOrElevationError $msg
    Exit-InvokeWithCode 3
}

Assert-WithrunSupportedPlatform -OnFailure {
    param([string] $Message)
    Show-UacOrElevationError $Message
    Exit-InvokeWithCode 2
}

if (Test-IsAdmin) {
    Write-InstallerLog 'INFO' 'Already elevated - running withrun-edge-nginx-setup.ps1 in this window'
    $code = 0
    try {
        & $SetupScript -Environment $Environment
        if (-not $?) {
            $code = 1
        } elseif ($null -ne $LASTEXITCODE -and $LASTEXITCODE -ne 0) {
            $code = [int]$LASTEXITCODE
        }
    } catch {
        Write-InstallerLog 'ERROR' "Setup script failed: $($_.Exception.Message)"
        if ($_.InvocationInfo -and $_.InvocationInfo.PositionMessage) {
            Write-InstallerLog 'ERROR' $_.InvocationInfo.PositionMessage
        }
        $code = 1
    }
    Write-InstallerLog 'INFO' "Setup finished with exit code $code"
    if ($code -ne 0) {
        Show-InstallerLogLocations
        Wait-InstallerConsolePause
    }
    exit $code
}

Write-InstallerLog 'INFO' 'Requesting UAC elevation for setup'
$argList = @(
    '-NoProfile',
    '-ExecutionPolicy', 'Bypass',
    '-File', $SetupScript,
    '-Environment', $Environment
)

$proc = $null
try {
    $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs -PassThru -Wait
} catch {
    Show-UacOrElevationError @"
Administrator access is required.

The elevation request failed or was canceled.
Double-click Install-Production.bat or Install-Testing.bat again, and click Yes on the UAC prompt.
"@
    Exit-InvokeWithCode 1
}

if ($null -eq $proc -or $proc.ExitCode -eq 1223) {
    Show-UacOrElevationError @"
Administrator access was not granted.

Setup cannot continue without administrator rights.
Run the installer again and click Yes when Windows asks for permission.
"@
    Exit-InvokeWithCode 1
}

$childCode = [int]$proc.ExitCode
Write-InstallerLog 'INFO' "Elevated setup exited with code $childCode"

if ($childCode -ne 0) {
    Write-Host ''
    Write-Host 'The elevated setup window may have shown the error first.' -ForegroundColor Yellow
    Write-Host 'If that window closed, check the fallback log below.' -ForegroundColor Yellow
    Show-InstallerLogLocations
    Wait-InstallerConsolePause
}

exit $childCode