#Requires -Version 5.1
<#
.SYNOPSIS
  Install/configure nginx for WithRun same-origin NAS (/webapi/) + WMS app.
.NOTES
  Normally started by double-clicking Install-*.bat (admin elevation).
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateSet('Production', 'Testing')]
    [string] $Environment = 'Production',

    [string] $NasHost,
    [string] $AppUpstream,
    [string] $ServerName,

    [int] $ListenPort = 80,

    [switch] $SkipInstall,

    [switch] $SkipStartupTask,

    [switch] $NoPause
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $ScriptDir 'installer-logging.ps1')
. (Join-Path $ScriptDir 'installer-automation.ps1')
Initialize-InstallerLogFiles -ScriptDir $ScriptDir
$LogDir = Join-Path $ScriptDir 'logs'
$script:LogPath = $script:InstallerPrimaryLogPath
$script:InstallerFailed = $false

function Initialize-InstallerLog {
    Write-LogLine 'INFO' 'withrun-edge-nginx-setup.ps1 logging started'
    if ($script:LogPath) {
        Write-LogLine 'INFO' "Local log: $script:LogPath"
    } else {
        Write-LogLine 'WARN' "Could not create log under $LogDir  -  using TEMP fallback only."
    }
    Write-LogLine 'INFO' "Fallback log: $script:InstallerFallbackLogPath"
}

function Write-Utf8NoBomFile {
    param(
        [Parameter(Mandatory)]
        [string] $Path,
        [Parameter(Mandatory)]
        [string] $Content
    )
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, $Content, $utf8)
}

function Write-LogLine {
    param(
        [ValidateSet('INFO', 'WARN', 'ERROR', 'STEP')]
        [string] $Level,
        [string] $Message
    )
    Write-InstallerLog -Level $Level -Message $Message
}

function Show-InstallerDialog {
    param(
        [Parameter(Mandatory)]
        [string] $Title,
        [Parameter(Mandatory)]
        [string] $Text,
        [ValidateSet('Error', 'Warning', 'Information')]
        [string] $Icon = 'Error'
    )
    try {
        Add-Type -AssemblyName System.Windows.Forms | Out-Null
        $iconEnum = [System.Windows.Forms.MessageBoxIcon]::Error
        if ($Icon -eq 'Warning') { $iconEnum = [System.Windows.Forms.MessageBoxIcon]::Warning }
        if ($Icon -eq 'Information') { $iconEnum = [System.Windows.Forms.MessageBoxIcon]::Information }
        [void][System.Windows.Forms.MessageBox]::Show(
            $Text,
            $Title,
            [System.Windows.Forms.MessageBoxButtons]::OK,
            $iconEnum
        )
    } catch {
        Write-LogLine 'WARN' "Could not show dialog: $($_.Exception.Message)"
    }
}

function Stop-InstallerWithError {
    param(
        [Parameter(Mandatory)]
        [string] $UserMessage,
        [string] $TechnicalDetail = '',
        [int] $ExitCode = 1
    )
    $script:InstallerFailed = $true
    Write-LogLine 'ERROR' $UserMessage
    if ($TechnicalDetail) {
        Write-LogLine 'ERROR' "Detail: $TechnicalDetail"
    }
    $dialogText = $UserMessage
    if ($TechnicalDetail) { $dialogText += "`n`n$TechnicalDetail" }
    if ($script:LogPath) { $dialogText += "`n`nFull log:`n$script:LogPath" }
    if ($script:InstallerFallbackLogPath) { $dialogText += "`n`nFallback log:`n$script:InstallerFallbackLogPath" }
    Show-InstallerDialog -Title 'WithRun edge nginx setup' -Text $dialogText -Icon 'Error'
    throw $UserMessage
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-SupportedPlatform {
    $check = Test-WithrunSupportedPlatform
    if (-not $check.Supported) {
        Stop-InstallerWithError -UserMessage 'Unsupported Windows or PowerShell version.' -TechnicalDetail $check.Message
    }
    if ($check.OsInfo) {
        Write-LogLine 'INFO' "OS: $($check.OsInfo.Caption)  build $($check.OsInfo.Build)"
    }
    foreach ($w in $check.Warnings) {
        Write-LogLine 'WARN' $w
    }
}

function Assert-Administrator {
    if (Test-IsAdmin) { return }
    $msg = @"
This installer must run as Administrator.

What to do:
  1. Close this window.
  2. Double-click Install-Production.bat or Install-Testing.bat (not the .ps1 file).
  3. When Windows asks, click Yes on the administrator (UAC) prompt.

If you already clicked Yes and still see this message, contact IT  -  your account may not have admin rights on this PC.
"@
    Stop-InstallerWithError -UserMessage 'Administrator rights are required.' -TechnicalDetail $msg -ExitCode 2
}

function Write-InstallerAutomationLog {
    param(
        [string] $Level,
        [string] $Message
    )
    Write-LogLine -Level $Level -Message $Message
}

function Get-NginxRoot([string] $NginxExe) {
    return Split-Path -Parent $NginxExe
}

function Install-NginxViaPackageManagers {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'

    Write-LogLine 'STEP' 'nginx not found  -  installing via winget (nginxinc.nginx)'
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($winget) {
        & winget install -e --id nginxinc.nginx --accept-package-agreements --accept-source-agreements 2>&1 | ForEach-Object { Write-LogLine 'INFO' $_ }
        $wingetCode = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 0 }
        Write-LogLine 'INFO' "winget exit code: $wingetCode"
        if (-not (Test-WingetInstallSucceeded -ExitCode $wingetCode)) {
            Write-LogLine 'WARN' 'winget did not report success  -  will try Chocolatey or download to C:\nginx.'
        }
        Sync-InstallerProcessPath
    } else {
        Write-LogLine 'WARN' 'winget.exe not found  -  will try Chocolatey or download to C:\nginx.'
    }

    $choco = Get-Command choco.exe -ErrorAction SilentlyContinue
    if ($choco) {
        Write-LogLine 'STEP' 'Trying Chocolatey package: nginx'
        & choco install nginx -y --no-progress 2>&1 | ForEach-Object { Write-LogLine 'INFO' $_ }
        Write-LogLine 'INFO' "chocolatey exit code: $LASTEXITCODE"
        Sync-InstallerProcessPath
    }

    $ErrorActionPreference = $prevEap
}

function Ensure-IncludeWithrunConf([string] $NginxConf, [string] $IncludeName) {
    if (-not (Test-Path -LiteralPath $NginxConf)) {
        throw "nginx.conf not found at: $NginxConf"
    }
    $content = Get-Content -LiteralPath $NginxConf -Raw
    if ($content -match [regex]::Escape($IncludeName)) { return }
    $line = "    include $IncludeName;"
    if ($content -notmatch 'http\s*\{') {
        throw "nginx.conf has no http { } block: $NginxConf"
    }
    $content = $content -replace '(http\s*\{)', "`$1`r`n$line"
    $backup = "$NginxConf.bak-include-$(Get-Date -Format yyyyMMddHHmmss)"
    Copy-Item -LiteralPath $NginxConf -Destination $backup
    Write-Utf8NoBomFile -Path $NginxConf -Content $content
    Write-LogLine 'STEP' "Added include $IncludeName to nginx.conf (backup: $backup)"
}

function Ensure-ServerNamesHashInNginxConf([string] $NginxConf) {
    if (-not (Test-Path -LiteralPath $NginxConf)) {
        throw "nginx.conf not found at: $NginxConf"
    }
    $content = Get-Content -LiteralPath $NginxConf -Raw
    if ($content -match 'server_names_hash_bucket_size') { return }
    if ($content -notmatch 'http\s*\{') {
        throw "nginx.conf has no http { } block: $NginxConf"
    }
    $line = "    server_names_hash_bucket_size 128;"
    $content = $content -replace '(http\s*\{)', "`$1`r`n$line"
    $backup = "$NginxConf.bak-servernames-$(Get-Date -Format yyyyMMddHHmmss)"
    Copy-Item -LiteralPath $NginxConf -Destination $backup
    Write-Utf8NoBomFile -Path $NginxConf -Content $content
    Write-LogLine 'STEP' "Added server_names_hash_bucket_size to nginx.conf (backup: $backup)"
}

function Ensure-WebsocketMapInNginxConf([string] $NginxConf) {
    if (-not (Test-Path -LiteralPath $NginxConf)) {
        throw "nginx.conf not found at: $NginxConf"
    }
    $content = Get-Content -LiteralPath $NginxConf -Raw
    if ($content -match 'map\s+\$http_upgrade\s+\$connection_upgrade') { return }

    $snippet = @'

    # WithRun  -  WebSocket upgrade (added by withrun-edge-nginx-setup)
    map $http_upgrade $connection_upgrade {
        default upgrade;
        ''      close;
    }
'@

    if ($content -notmatch 'http\s*\{') {
        throw "nginx.conf has no http { } block: $NginxConf"
    }
    $content = $content -replace '(http\s*\{)', "`$1$snippet"
    $backup = "$NginxConf.bak-$(Get-Date -Format yyyyMMddHHmmss)"
    Copy-Item -LiteralPath $NginxConf -Destination $backup
    Write-Utf8NoBomFile -Path $NginxConf -Content $content
    Write-LogLine 'STEP' "Added websocket map to nginx.conf (backup: $backup)"
}

function Get-AppProxySslBlock {
    param([string] $AppUpstream, [string] $ServerName)
    if ($AppUpstream -notmatch '^https://') {
        return ''
    }
    return @"

        proxy_ssl_server_name on;
        proxy_ssl_name $ServerName;
"@
}

function Normalize-NasHostValue {
    param([string] $NasHost)
    if (-not $NasHost) { return $NasHost }
    $value = $NasHost.Trim().TrimEnd('/')
    if ($value -match '^(?i)https?://(.+)$') {
        $value = $Matches[1]
    }
    return $value.TrimEnd('/')
}

function Expand-TemplateFile {
    param([string] $Path, [hashtable] $Vars)
    $text = Get-Content -LiteralPath $Path -Raw
    foreach ($k in $Vars.Keys) {
        $placeholder = '{{' + $k + '}}'
        $text = $text.Replace($placeholder, [string] $Vars[$k])
    }
    return $text
}

function Set-WithrunNginxEdgeState {
    param(
        [Parameter(Mandatory)]
        [string] $NginxExe,
        [Parameter(Mandatory)]
        [string] $NginxRoot,
        [Parameter(Mandatory)]
        [int] $ListenPort
    )

    $configDir = Join-Path $ScriptDir 'config'
    if (-not (Test-Path $configDir)) {
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
    }

    $statePath = Join-Path $configDir 'nginx-edge.state.json'
    $state = @{
        NginxExe    = $NginxExe
        NginxRoot   = $NginxRoot
        ListenPort  = $ListenPort
        Environment = $Environment
        UpdatedAt   = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    }
    ($state | ConvertTo-Json) | Set-Content -Path $statePath -Encoding UTF8
    Write-LogLine 'STEP' "Wrote $statePath"
}

function Ensure-WithrunNginxStartupTask {
    param(
        [Parameter(Mandatory)]
        [string] $NginxExe,
        [Parameter(Mandatory)]
        [string] $NginxRoot,
        [Parameter(Mandatory)]
        [int] $ListenPort
    )

    $taskName = 'WithRunEdgeNginx'
    $startScript = Join-Path $ScriptDir 'start-withrun-nginx.ps1'

    if ($WhatIfPreference) {
        Write-LogLine 'INFO' "WhatIf: would write state and register scheduled task '$taskName' (At startup, SYSTEM)"
        return
    }

    $state = @{
        NginxExe    = $NginxExe
        NginxRoot   = $NginxRoot
        ListenPort  = $ListenPort
        Environment = $Environment
        UpdatedAt   = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    }
    Set-WithrunNginxEdgeState -NginxExe $NginxExe -NginxRoot $NginxRoot -ListenPort $ListenPort
    $bootDir = Publish-WithrunEdgeNginxBootAssets -SourceScriptDir $ScriptDir -State $state
    $startScript = Join-Path $bootDir 'start-withrun-nginx.ps1'
    Write-LogLine 'STEP' "Published boot assets to $bootDir (scheduled task uses this path, not Downloads)"

    $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$startScript`""
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $settings = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -StartWhenAvailable `
        -ExecutionTimeLimit (New-TimeSpan -Hours 2)
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest

    try {
        $existing = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        if ($existing) {
            Write-LogLine 'INFO' "Updating existing scheduled task: $taskName"
        }
        Register-ScheduledTask `
            -TaskName $taskName `
            -Action $action `
            -Trigger $trigger `
            -Settings $settings `
            -Principal $principal `
            -Force | Out-Null
        Write-LogLine 'STEP' "Registered scheduled task '$taskName'  -  nginx starts at each system boot"
    } catch {
        Stop-InstallerWithError -UserMessage 'Could not register nginx startup task.' -TechnicalDetail @"
Failed to create Windows scheduled task '$taskName'.

$($_.Exception.Message)

You can start nginx manually after reboot, or ask IT to create a startup task pointing to:
$startScript
"@
    }
}

function Invoke-WithrunEdgeSetup {
    . (Join-Path $ScriptDir 'config\environments.ps1')
    $envCfg = Get-WithrunEdgeEnvironment -Name $Environment

    if ($ServerName) { $envCfg.ServerName = $ServerName }
    if ($NasHost) { $envCfg.NasHost = $NasHost }
    if ($AppUpstream) { $envCfg.AppUpstream = $AppUpstream }

    $envCfg.NasHost = Normalize-NasHostValue -NasHost $envCfg.NasHost

    if ($envCfg.NasHost -match '^REPLACE_') {
        Stop-InstallerWithError -UserMessage 'NAS host is not configured.' -TechnicalDetail @"
Set NAS host:port in config\environments.ps1
or pass -NasHost 14.99.243.70:5000

Current value: $($envCfg.NasHost)
"@
    }

    $nasUrl = "http://$($envCfg.NasHost)"
    $nasHeader = $envCfg.NasHost

    if ($ListenPort -lt 1 -or $ListenPort -gt 65535) {
        Stop-InstallerWithError -UserMessage 'Invalid listen port.' -TechnicalDetail "ListenPort must be 1-65535 (got $ListenPort)."
    }

    Write-LogLine 'INFO' "WithRun edge nginx setup  -  $($envCfg.DisplayName)"
    Write-LogLine 'INFO' "Listen port: $ListenPort  server_name: $($envCfg.ServerName)"

    $onLog = ${function:Write-InstallerAutomationLog}
    if (-not $SkipInstall -and -not $WhatIfPreference) {
        $nginxExe = Ensure-NginxCanonicalForWithrun -OnLog $onLog -InstallMissing {
            Install-NginxViaPackageManagers
        }
        if (-not $nginxExe) {
            Stop-InstallerWithError -UserMessage 'Could not install nginx automatically.' -TechnicalDetail @"
The installer tried winget, Chocolatey, WinGet package folders, and downloading to C:\nginx.

Double-click Install-Testing.bat or Install-Production.bat again.
If it still fails, check the log path shown above and contact IT.
"@
        }
    } else {
        $nginxExe = Ensure-NginxCanonicalForWithrun -OnLog $onLog
        if (-not $nginxExe) {
            Stop-InstallerWithError -UserMessage 'nginx.exe not found.' -TechnicalDetail 'Install nginx first, or run without -SkipInstall.'
        }
    }

    $canonicalExe = Get-WithrunCanonicalNginxExe
    if ($nginxExe -ine $canonicalExe) {
        Stop-InstallerWithError -UserMessage 'nginx must run from C:\nginx.' -TechnicalDetail @"
Unexpected nginx.exe path: $nginxExe
Expected: $canonicalExe

Re-run Install-Testing.bat or Install-Production.bat.
"@
    }

    $nginxRoot = Get-NginxRoot $nginxExe
    if (-not (Test-NginxInstallLayout -NginxExe $nginxExe)) {
        Stop-InstallerWithError -UserMessage 'nginx installation is incomplete.' -TechnicalDetail @"
Expected a full nginx tree under C:\nginx (nginx.exe, conf\nginx.conf, html\).

Re-run Install-Testing.bat or Install-Production.bat.
"@
    }
    $confDir = Join-Path $nginxRoot 'conf'
    $confOut = Join-Path $confDir 'withrun-edge.conf'
    $includeName = 'withrun-edge.conf'
    $htmlOut = Join-Path $nginxRoot 'html\check_nginx_health.html'

    $appSslBlock = Get-AppProxySslBlock -AppUpstream $envCfg.AppUpstream -ServerName $envCfg.ServerName

    $templateVars = @{
        ENVIRONMENT_NAME   = $Environment
        LISTEN_PORT        = $ListenPort
        SERVER_NAME        = $envCfg.ServerName
        NAS_UPSTREAM       = $nasUrl
        NAS_HOST_HEADER    = $nasHeader
        APP_UPSTREAM       = $envCfg.AppUpstream
        APP_PROXY_SSL_BLOCK = $appSslBlock
        NAS_HOST           = $envCfg.NasHost
        GENERATED_AT       = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss') + ' UTC'
    }

    $confTemplate = Join-Path $ScriptDir 'templates\withrun-edge-server.conf.template'
    $htmlTemplate = Join-Path $ScriptDir 'static\check_nginx_health.html'
    foreach ($required in @($confTemplate, $htmlTemplate)) {
        if (-not (Test-Path -LiteralPath $required)) {
            Stop-InstallerWithError -UserMessage 'Installer files are missing.' -TechnicalDetail @"
Missing: $required

Copy the full edge-nginx folder from the repo (do not run setup.ps1 from an incomplete zip).
"@
        }
    }

    $htmlDir = Split-Path -Parent $htmlOut
    if (-not (Test-Path -LiteralPath $htmlDir)) {
        New-Item -ItemType Directory -Path $htmlDir -Force | Out-Null
    }

    if ($WhatIfPreference) {
        Write-LogLine 'INFO' "WhatIf: would write $confOut"
        Write-LogLine 'INFO' "WhatIf: would write $htmlOut"
        if (-not $SkipStartupTask) {
            Ensure-WithrunNginxStartupTask -NginxExe $nginxExe -NginxRoot $nginxRoot -ListenPort $ListenPort
        }
        return
    }

    if (Test-Path $confOut) {
        $bak = "$confOut.bak-$(Get-Date -Format yyyyMMddHHmmss)"
        Copy-Item $confOut $bak
        Write-LogLine 'STEP' "Backed up existing conf to $bak"
    }

    $mainConf = Join-Path $confDir 'nginx.conf'
    Ensure-ServerNamesHashInNginxConf $mainConf
    Ensure-WebsocketMapInNginxConf $mainConf
    Ensure-IncludeWithrunConf $mainConf $includeName

    $confBody = Expand-TemplateFile -Path $confTemplate -Vars $templateVars
    Write-Utf8NoBomFile -Path $confOut -Content $confBody
    Write-LogLine 'STEP' "Wrote $confOut"

    $htmlBody = Expand-TemplateFile -Path $htmlTemplate -Vars $templateVars
    Write-Utf8NoBomFile -Path $htmlOut -Content $htmlBody
    Write-LogLine 'STEP' "Wrote $htmlOut"

    Write-LogLine 'STEP' 'Testing nginx configuration (nginx -t)'
    $testResult = Invoke-WithrunNginxCommand -NginxExe $nginxExe -NginxRoot $nginxRoot -ArgumentList @('-t')
    foreach ($line in $testResult.Lines) { Write-LogLine 'INFO' $line }
    if (-not (Test-NginxConfigTestSucceeded -Lines $testResult.Lines -ExitCode $testResult.ExitCode)) {
        Stop-InstallerWithError -UserMessage 'nginx configuration test failed (nginx -t).' -TechnicalDetail ($testResult.Lines -join "`n")
    }

    Write-LogLine 'STEP' 'Starting or reloading nginx and verifying health endpoint'
    $healthOk = Restart-WithrunNginxForSetup -NginxExe $nginxExe -NginxRoot $nginxRoot -Port $ListenPort -OnLog $onLog

    if (-not $healthOk) {
        Stop-InstallerWithError -UserMessage 'nginx health check failed.' -TechnicalDetail @"
Expected the WithRun page at:
http://127.0.0.1:$ListenPort/check_nginx_health

The installer stopped IIS (W3SVC) when possible so nginx can use port $ListenPort.
If you still see an IIS page, another program may be using that port — see the log above.

Double-click Install-Testing.bat or Install-Production.bat to try again, or contact IT.
"@
    }

    if (-not $SkipStartupTask) {
        Ensure-WithrunNginxStartupTask -NginxExe $nginxExe -NginxRoot $nginxRoot -ListenPort $ListenPort
    } else {
        Write-LogLine 'WARN' 'Skipped registering nginx startup scheduled task (-SkipStartupTask).'
    }

    Write-LogLine 'INFO' 'Setup completed successfully.'
    Write-Host "`nDone." -ForegroundColor Green
    Write-Host "  Health:  http://127.0.0.1:$ListenPort/check_nginx_health"
    Write-Host "  Log:     $script:LogPath"

    $startupNote = if ($SkipStartupTask) {
        'Startup task: not registered (installer was run with -SkipStartupTask).'
    } else {
        'Startup: scheduled task WithRunEdgeNginx will start nginx after each reboot.'
    }

    $okText = @"
Setup completed successfully.

Health check:
http://127.0.0.1:$ListenPort/check_nginx_health

$startupNote

Log file:
$script:LogPath
"@
    Show-InstallerDialog -Title 'WithRun edge nginx setup' -Text $okText -Icon 'Information'
}

$exitCode = 0
try {
    Initialize-InstallerLog
    Write-LogLine 'INFO' "Started as user: $([Environment]::UserName)  Environment: $Environment"
    . (Join-Path $ScriptDir 'platform-requirements.ps1')
    Assert-SupportedPlatform
    Assert-Administrator
    Invoke-WithrunEdgeSetup
} catch {
    $script:InstallerFailed = $true
    $exitCode = 1
    if ($_.Exception.Message -notmatch '^Administrator rights are required\.|^Unsupported Windows or PowerShell version\.|^Could not install nginx|^Could not register nginx startup task\.|^nginx\.exe not found|^nginx configuration test failed|^NAS host is not configured\.|^nginx health check failed\.|^nginx installation is incomplete\.|^nginx must run from C:\\nginx\.|^Invalid listen port\.|^Installer files are missing\.|^nginx\.conf') {
        Write-LogLine 'ERROR' $_.Exception.Message
        if ($_.ScriptStackTrace) {
            Write-LogLine 'ERROR' $_.ScriptStackTrace
        }
        Show-InstallerDialog -Title 'WithRun edge nginx setup' -Text @"
Setup failed.

$($_.Exception.Message)

See log:
$script:LogPath
"@ -Icon 'Error'
    }
} finally {
    if ($script:InstallerFailed -or $exitCode -ne 0) {
        Write-Host "`nSetup FAILED." -ForegroundColor Red
        Show-InstallerLogLocations
    }
    if (-not $NoPause) {
        Wait-InstallerConsolePause
    }
}

exit $exitCode