#Requires -Version 5.1
<#
  OS / PowerShell preflight for WithRun edge nginx installer.
#>

function Get-WithrunWindowsOsInfo {
    if ($env:OS -ne 'Windows_NT') {
        return $null
    }

    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        return [PSCustomObject]@{
            Build       = [int]$os.BuildNumber
            ProductType = [int]$os.ProductType
            Caption     = [string]$os.Caption
            Version     = [string]$os.Version
        }
    } catch {
        try {
            $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
            $productType = 1
            if ($cv.InstallationType -match 'Server') {
                $productType = 3
            }
            return [PSCustomObject]@{
                Build       = [int]$cv.CurrentBuildNumber
                ProductType = $productType
                Caption     = [string]$cv.ProductName
                Version     = [string]$cv.CurrentVersion
            }
        } catch {
            return $null
        }
    }
}

function Test-WithrunSupportedPlatform {
    [CmdletBinding()]
    param()

    $warnings = @()

    if ($env:OS -ne 'Windows_NT') {
        return [PSCustomObject]@{
            Supported = $false
            Message   = 'This installer must run on Microsoft Windows (Windows_NT).'
            Warnings  = @()
            OsInfo    = $null
        }
    }

    $psVer = $PSVersionTable.PSVersion
    if ($psVer.Major -lt 5 -or ($psVer.Major -eq 5 -and $psVer.Minor -lt 1)) {
        return [PSCustomObject]@{
            Supported = $false
            Message   = @"
PowerShell 5.1 or newer is required for this installer.
This session reports: $($psVer.ToString()).

Use Windows 10 or Windows 11, or install the Windows Management Framework 5.1 update and start the setup from that PowerShell.
"@
            Warnings  = @()
            OsInfo    = $null
        }
    }

    $osInfo = Get-WithrunWindowsOsInfo
    if (-not $osInfo) {
        return [PSCustomObject]@{
            Supported = $false
            Message   = 'Could not read Windows version information. Contact IT before continuing.'
            Warnings  = @()
            OsInfo    = $null
        }
    }

    # ProductType: 1 = workstation, 2 = domain controller, 3 = server
    $isWorkstation = $osInfo.ProductType -eq 1
    $minBuild = if ($isWorkstation) { 10240 } else { 14393 }
    $minLabel = if ($isWorkstation) { 'Windows 10 (build 10240) or later' } else { 'Windows Server 2016 (build 14393) or later' }

    if ($osInfo.Build -lt $minBuild) {
        return [PSCustomObject]@{
            Supported = $false
            Message   = @"
Unsupported Windows version.

Detected: $($osInfo.Caption) (build $($osInfo.Build))

Supported:
  - $minLabel on workstations
  - Windows Server 2016 or later on servers

Windows 7, Windows 8 / 8.1, and Windows Server 2012 R2 are not supported.
"@
            Warnings  = @()
            OsInfo    = $osInfo
        }
    }

    # 1809  -  winget is commonly available from here on client SKUs
    if ($isWorkstation -and $osInfo.Build -lt 17763) {
        $warnings += 'Windows build is below version 1809 (17763). Automatic nginx install via winget may be unavailable  -  pre-install nginx or use Chocolatey.'
    }

    return [PSCustomObject]@{
        Supported = $true
        Message   = ''
        Warnings  = $warnings
        OsInfo    = $osInfo
    }
}

function Assert-WithrunSupportedPlatform {
    param(
        [scriptblock] $OnFailure
    )

    $check = Test-WithrunSupportedPlatform
    if (-not $check.Supported) {
        if ($OnFailure) {
            & $OnFailure $check.Message
        } else {
            throw $check.Message
        }
        return
    }

    foreach ($w in $check.Warnings) {
        Write-Host "WARNING: $w" -ForegroundColor Yellow
    }
}