#Requires -Version 5.1
<#
  Unattended fixes for double-click install: nginx discovery, C:\nginx, port 80 / IIS, health checks.
#>

function Sync-InstallerProcessPath {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @($machine, $user) | Where-Object { $_ }
    $env:Path = ($parts -join ';')
}

function Invoke-InstallerAutomationLog {
    param(
        [string] $Level,
        [string] $Message,
        [scriptblock] $OnLog
    )
    if ($OnLog) {
        & $OnLog $Level $Message
    }
}

function Get-WithrunCanonicalNginxExe {
    return 'C:\nginx\nginx.exe'
}

function Get-WithrunCanonicalNginxRoot {
    return 'C:\nginx'
}

function Get-WithrunEdgeNginxProgramDataDir {
    return 'C:\ProgramData\WithRun-EdgeNginx'
}

function Test-NginxInstallLayout {
    param([Parameter(Mandatory)][string] $NginxExe)

    if (-not (Test-Path -LiteralPath $NginxExe)) { return $false }
    $root = Split-Path -Parent $NginxExe
    $mainConf = Join-Path $root 'conf\nginx.conf'
    $htmlDir = Join-Path $root 'html'
    return (Test-Path -LiteralPath $mainConf) -and (Test-Path -LiteralPath $htmlDir)
}

function Test-CanWriteToPath {
    param([Parameter(Mandatory)][string] $Directory)

    try {
        if (-not (Test-Path -LiteralPath $Directory)) {
            New-Item -ItemType Directory -Path $Directory -Force | Out-Null
        }
        $probe = Join-Path $Directory ('.write-test-{0}' -f ([guid]::NewGuid().ToString('N')))
        [System.IO.File]::WriteAllText($probe, 'ok')
        Remove-Item -LiteralPath $probe -Force
        return $true
    } catch {
        return $false
    }
}

function Resolve-NginxExeCandidate {
    param([string] $Candidate)

    if (-not $Candidate) { return $null }
    try {
        if (-not (Test-Path -LiteralPath $Candidate)) { return $null }
        $item = Get-Item -LiteralPath $Candidate -Force
        if ($item.LinkType -eq 'SymbolicLink' -and $item.Target) {
            $target = $item.Target
            if ($target -is [System.Array]) { $target = $target[0] }
            if ($target -and -not [System.IO.Path]::IsPathRooted($target)) {
                $target = Join-Path $item.Directory.FullName $target
            }
            if ($target -and (Test-Path -LiteralPath $target)) {
                $Candidate = $target
            }
        } else {
            $Candidate = $item.FullName
        }
    } catch {
        return $null
    }

    if ($Candidate -match '\\Microsoft\\WinGet\\Links\\') {
        return $null
    }

    if (Test-NginxInstallLayout -NginxExe $Candidate) {
        return $Candidate
    }
    return $null
}

function Find-NginxExeInWinGetPackages {
    $packageRoots = @(
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'),
        (Join-Path ${env:ProgramFiles} 'WinGet\Packages'),
        (Join-Path ${env:ProgramFiles(x86)} 'WinGet\Packages')
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }

    foreach ($packagesRoot in $packageRoots) {
        $pkgDirs = Get-ChildItem -Path $packagesRoot -Directory -Filter 'nginxinc.nginx*' -ErrorAction SilentlyContinue
        foreach ($pkgDir in $pkgDirs) {
            $exes = Get-ChildItem -Path $pkgDir.FullName -Recurse -Filter 'nginx.exe' -File -ErrorAction SilentlyContinue
            foreach ($exe in $exes) {
                $valid = Resolve-NginxExeCandidate -Candidate $exe.FullName
                if ($valid) { return $valid }
            }
        }
    }

    return $null
}

function Find-NginxExe {
    Sync-InstallerProcessPath

    $ordered = @(
        (Get-WithrunCanonicalNginxExe)
        'C:\tools\nginx\nginx.exe'
        "$env:ProgramFiles\nginx\nginx.exe"
    )

    $fromPkgs = Find-NginxExeInWinGetPackages
    if ($fromPkgs) { $ordered += $fromPkgs }

    $cmd = Get-Command nginx.exe -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source) { $ordered += $cmd.Source }

    foreach ($raw in $ordered | Select-Object -Unique) {
        $valid = Resolve-NginxExeCandidate -Candidate $raw
        if ($valid) { return $valid }
    }
    return $null
}

function Remove-IncompleteNginxRoot {
    param(
        [string] $Root,
        [scriptblock] $OnLog
    )

    if (-not $Root -or -not (Test-Path -LiteralPath $Root)) { return }
    $exe = Join-Path $Root 'nginx.exe'
    if (Test-NginxInstallLayout -NginxExe $exe) { return }

    Invoke-InstallerAutomationLog 'WARN' "Removing incomplete nginx folder: $Root" $OnLog
    try {
        Remove-Item -LiteralPath $Root -Recurse -Force -ErrorAction Stop
    } catch {
        Invoke-InstallerAutomationLog 'WARN' "Could not remove ${Root}: $($_.Exception.Message)" $OnLog
    }
}

function Copy-NginxTreeToCanonicalRoot {
    param(
        [Parameter(Mandatory)]
        [string] $SourceExe,
        [scriptblock] $OnLog
    )

    $sourceExeResolved = Resolve-NginxExeCandidate -Candidate $SourceExe
    if (-not $sourceExeResolved) {
        return $null
    }

    $sourceRoot = Split-Path -Parent $sourceExeResolved
    $destRoot = Get-WithrunCanonicalNginxRoot
    $destExe = Get-WithrunCanonicalNginxExe

    if (-not (Test-CanWriteToPath -Directory (Split-Path -Parent $destRoot))) {
        Invoke-InstallerAutomationLog 'WARN' 'Cannot write to C:\ (admin rights or policy may block C:\nginx).' $OnLog
        return $null
    }

    if (Test-NginxInstallLayout -NginxExe $destExe) {
        return $destExe
    }

    Remove-IncompleteNginxRoot -Root $destRoot -OnLog $OnLog

    try {
        $srcNorm = (Resolve-Path -LiteralPath $sourceRoot).Path
        $destNorm = (Resolve-Path -LiteralPath $destRoot -ErrorAction SilentlyContinue).Path
        if ($destNorm -and $srcNorm -ieq $destNorm) {
            return $destExe
        }
    } catch { }

    if (Test-Path -LiteralPath $destRoot) {
        $backupName = 'nginx.bak-{0}' -f (Get-Date -Format 'yyyyMMddHHmmss')
        try {
            Rename-Item -LiteralPath $destRoot -NewName $backupName -Force
            Invoke-InstallerAutomationLog 'INFO' "Backed up existing $destRoot to C:\$backupName" $OnLog
        } catch {
            Invoke-InstallerAutomationLog 'WARN' "Could not backup ${destRoot}: $($_.Exception.Message)" $OnLog
            return $null
        }
    }

    Invoke-InstallerAutomationLog 'STEP' "Copying nginx install from $sourceRoot to $destRoot" $OnLog
    try {
        Copy-Item -LiteralPath $sourceRoot -Destination $destRoot -Recurse -Force
    } catch {
        Invoke-InstallerAutomationLog 'WARN' "Copy to C:\nginx failed: $($_.Exception.Message)" $OnLog
        return $null
    }

    if (Test-NginxInstallLayout -NginxExe $destExe) {
        Invoke-InstallerAutomationLog 'INFO' "nginx ready at $destExe" $OnLog
        return $destExe
    }

    Invoke-InstallerAutomationLog 'WARN' 'Copy to C:\nginx completed but layout is invalid' $OnLog
    return $null
}

function Test-WingetInstallSucceeded {
    param([int] $ExitCode)
    $ok = @(
        0
        -1978335189  # already installed
        -1978335188  # newer version installed
        -1978335192  # no upgrade available
    )
    return $ExitCode -in $ok
}

function Ensure-NginxCanonicalForWithrun {
    param(
        [scriptblock] $OnLog,
        [scriptblock] $InstallMissing
    )

    $canonical = Get-WithrunCanonicalNginxExe
    if (Test-NginxInstallLayout -NginxExe $canonical) {
        Invoke-InstallerAutomationLog 'INFO' "Using nginx at $canonical" $OnLog
        return $canonical
    }

    Remove-IncompleteNginxRoot -Root (Get-WithrunCanonicalNginxRoot) -OnLog $OnLog

    $found = Find-NginxExe
    if (-not $found -and $InstallMissing) {
        Invoke-InstallerAutomationLog 'STEP' 'nginx not found on disk; running package installers' $OnLog
        & $InstallMissing
        $found = Find-NginxExe
    }

    if ($found) {
        $onCanonical = Copy-NginxTreeToCanonicalRoot -SourceExe $found -OnLog $OnLog
        if ($onCanonical) { return $onCanonical }
    }

    $extracted = Install-NginxExtractToCanonicalRoot -OnLog $OnLog
    if ($extracted -and (Test-NginxInstallLayout -NginxExe $extracted)) {
        return $extracted
    }

    return $null
}

function Test-NginxConfigTestSucceeded {
    param(
        [string[]] $Lines,
        [int] $ExitCode
    )

    $text = ($Lines -join "`n")
    if ($text -match '\[emerg\]' -or $text -match 'configuration file .+ test failed') {
        return $false
    }
    if ($text -match 'syntax is ok' -and $text -match 'test is successful') {
        return $true
    }
    return ($ExitCode -eq 0)
}

function Invoke-WithrunNginxCommand {
    param(
        [Parameter(Mandatory)]
        [string] $NginxExe,
        [Parameter(Mandatory)]
        [string] $NginxRoot,
        [Parameter(Mandatory)]
        [string[]] $ArgumentList
    )

    if (-not (Test-Path -LiteralPath $NginxExe)) {
        return [PSCustomObject]@{
            Lines    = @("nginx.exe not found: $NginxExe")
            ExitCode = 1
        }
    }

    Push-Location -LiteralPath $NginxRoot
    try {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $lines = @(& $NginxExe @ArgumentList 2>&1 | ForEach-Object { $_.ToString() })
        $ErrorActionPreference = $prevEap
        $code = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 0 }
        return [PSCustomObject]@{
            Lines    = $lines
            ExitCode = $code
        }
    } catch {
        return [PSCustomObject]@{
            Lines    = @($_.Exception.Message)
            ExitCode = 1
        }
    } finally {
        Pop-Location
    }
}

function Get-NginxZipDownloadUrl {
    $defaultUrl = 'https://nginx.org/download/nginx-1.31.10.zip'
    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $winget) { return $defaultUrl }

    try {
        $show = & winget.exe show -e --id nginxinc.nginx 2>&1 | ForEach-Object { $_.ToString() }
        $versionLine = $show | Where-Object { $_ -match 'Version:\s*(\d+\.\d+\.\d+)' } | Select-Object -First 1
        if ($versionLine -match 'Version:\s*(\d+\.\d+\.\d+)') {
            return "https://nginx.org/download/nginx-$($Matches[1]).zip"
        }
    } catch { }

    return $defaultUrl
}

function Expand-NginxZipToCanonicalRoot {
    param(
        [Parameter(Mandatory)]
        [string] $ZipPath,
        [scriptblock] $OnLog
    )

    $root = Get-WithrunCanonicalNginxRoot
    $stage = Join-Path $env:TEMP ('withrun-nginx-stage-{0}' -f (Get-Date -Format 'yyyyMMddHHmmss'))
    New-Item -ItemType Directory -Path $stage -Force | Out-Null

    try {
        Expand-Archive -LiteralPath $ZipPath -DestinationPath $stage -Force
    } catch {
        Invoke-InstallerAutomationLog 'WARN' "Expand-Archive failed: $($_.Exception.Message)" $OnLog
        return $null
    }

    $nested = Get-ChildItem -Path $stage -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'nginx.exe') } |
        Select-Object -First 1

    if (-not $nested) {
        $flatExe = Join-Path $stage 'nginx.exe'
        if (Test-Path -LiteralPath $flatExe) {
            $nested = Get-Item -LiteralPath $stage
        }
    }

    if (-not $nested) {
        Invoke-InstallerAutomationLog 'WARN' "No nginx.exe found inside $ZipPath" $OnLog
        return $null
    }

    Remove-IncompleteNginxRoot -Root $root -OnLog $OnLog
    if (Test-Path -LiteralPath $root) {
        $backupName = 'nginx.bak-{0}' -f (Get-Date -Format 'yyyyMMddHHmmss')
        try {
            Rename-Item -LiteralPath $root -NewName $backupName -Force
            Invoke-InstallerAutomationLog 'INFO' "Backed up existing C:\nginx to C:\$backupName" $OnLog
        } catch {
            Invoke-InstallerAutomationLog 'WARN' "Could not rename existing C:\nginx: $($_.Exception.Message)" $OnLog
            return $null
        }
    }

    try {
        Move-Item -LiteralPath $nested.FullName -Destination $root -Force
    } catch {
        Invoke-InstallerAutomationLog 'WARN' "Could not move nginx tree to C:\nginx: $($_.Exception.Message)" $OnLog
        return $null
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }

    $exe = Join-Path $root 'nginx.exe'
    if (Test-NginxInstallLayout -NginxExe $exe) {
        Invoke-InstallerAutomationLog 'INFO' "nginx deployed to $exe" $OnLog
        return $exe
    }
    return $null
}

function Install-NginxExtractToCanonicalRoot {
    param([scriptblock] $OnLog)

    $existing = Get-WithrunCanonicalNginxExe
    if (Test-NginxInstallLayout -NginxExe $existing) {
        return $existing
    }

    Invoke-InstallerAutomationLog 'STEP' 'Deploying nginx to C:\nginx (winget download or nginx.org zip)' $OnLog

    $downloadDir = Join-Path $env:TEMP ('withrun-nginx-dl-{0}' -f (Get-Date -Format 'yyyyMMddHHmmss'))
    New-Item -ItemType Directory -Path $downloadDir -Force | Out-Null
    $zipPath = $null

    $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($winget) {
        & winget.exe download -e --id nginxinc.nginx `
            --accept-package-agreements --accept-source-agreements `
            --download-directory $downloadDir 2>&1 |
            ForEach-Object { Invoke-InstallerAutomationLog 'INFO' $_.ToString() $OnLog }
        Invoke-InstallerAutomationLog 'INFO' "winget download exit code: $LASTEXITCODE" $OnLog
        $zipPath = Get-ChildItem -Path $downloadDir -Filter '*.zip' -Recurse -File -ErrorAction SilentlyContinue |
            Select-Object -First 1 |
            ForEach-Object { $_.FullName }
    }

    if (-not $zipPath) {
        foreach ($url in @((Get-NginxZipDownloadUrl), 'https://nginx.org/download/nginx-1.31.10.zip')) {
            $zipPath = Join-Path $downloadDir 'nginx.zip'
            Invoke-InstallerAutomationLog 'INFO' "Downloading $url" $OnLog
            try {
                Invoke-WebRequest -Uri $url -OutFile $zipPath -UseBasicParsing -TimeoutSec 180
                if ((Get-Item -LiteralPath $zipPath).Length -gt 100000) { break }
            } catch {
                Invoke-InstallerAutomationLog 'WARN' "Download failed: $($_.Exception.Message)" $OnLog
                $zipPath = $null
            }
        }
    }

    if (-not $zipPath -or -not (Test-Path -LiteralPath $zipPath)) {
        return $null
    }

    return Expand-NginxZipToCanonicalRoot -ZipPath $zipPath -OnLog $OnLog
}

function Test-WithrunNginxHealthEndpoint {
    param([int] $Port)

    $uri = "http://127.0.0.1:$Port/check_nginx_health"
    try {
        $response = Invoke-WebRequest -Uri $uri -UseBasicParsing -TimeoutSec 15
        if ($response.StatusCode -ne 200) { return $false }
        $body = [string]$response.Content
        if ($body -match 'Internet Information Services') { return $false }
        return ($body -match 'WithRun edge nginx' -and $body -match 'Proxy is healthy')
    } catch {
        return $false
    }
}

function Test-WithrunNginxHealthEndpointWithRetry {
    param(
        [int] $Port,
        [int] $Attempts = 5,
        [int] $DelaySeconds = 2
    )

    for ($i = 1; $i -le $Attempts; $i++) {
        if (Test-WithrunNginxHealthEndpoint -Port $Port) {
            return $true
        }
        if ($i -lt $Attempts) {
            Start-Sleep -Seconds $DelaySeconds
        }
    }
    return $false
}

function Get-TcpPortListenerProcessIds {
    param([int] $Port)

    $pids = @()
    if (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue) {
        $pids = @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue |
            Select-Object -ExpandProperty OwningProcess -Unique)
    } else {
        $lines = netstat -ano | Select-String -Pattern ":\s*$Port\s+"
        foreach ($line in $lines) {
            if ($line -match '\s+(\d+)\s*$') {
                $pids += [int]$Matches[1]
            }
        }
        $pids = $pids | Select-Object -Unique
    }
    return @($pids | Where-Object { $_ -gt 0 })
}

function Stop-ServiceIfRunning {
    param(
        [Parameter(Mandatory)]
        [string] $Name,
        [scriptblock] $OnLog
    )

    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if (-not $svc) { return $false }
    if ($svc.Status -eq 'Running') {
        Invoke-InstallerAutomationLog 'STEP' "Stopping service $Name (needed for nginx listen port)" $OnLog
        Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
    }
    if ($svc.StartType -ne 'Disabled') {
        try {
            Set-Service -Name $Name -StartupType Manual -ErrorAction Stop
            Invoke-InstallerAutomationLog 'INFO' "Set service $Name startup type to Manual" $OnLog
        } catch {
            Invoke-InstallerAutomationLog 'WARN' "Could not change startup type for ${Name}: $($_.Exception.Message)" $OnLog
        }
    }
    return $true
}

function Stop-IisBindingToPort {
    param(
        [int] $Port,
        [scriptblock] $OnLog
    )

    if ($Port -ne 80) { return }

    $w3 = Get-Service -Name 'W3SVC' -ErrorAction SilentlyContinue
    if ($w3) {
        Stop-ServiceIfRunning -Name 'W3SVC' -OnLog $OnLog | Out-Null
    }

    if (Get-Command iisreset.exe -ErrorAction SilentlyContinue) {
        $needsReset = ($w3 -and $w3.Status -eq 'Running')
        if (-not $needsReset) {
            $pids = Get-TcpPortListenerProcessIds -Port $Port
            $needsReset = ($pids -contains 4)
        }
        if ($needsReset) {
            Invoke-InstallerAutomationLog 'STEP' 'Running iisreset /stop to release port 80' $OnLog
            & iisreset.exe /stop 2>&1 | ForEach-Object { Invoke-InstallerAutomationLog 'INFO' $_.ToString() $OnLog }
            Start-Sleep -Seconds 2
        }
    }

    $was = Get-Service -Name 'WAS' -ErrorAction SilentlyContinue
    if ($was -and $was.Status -eq 'Running') {
        $w3After = Get-Service -Name 'W3SVC' -ErrorAction SilentlyContinue
        if (-not $w3After -or $w3After.Status -eq 'Running') {
            Stop-ServiceIfRunning -Name 'WAS' -OnLog $OnLog | Out-Null
        }
    }

    $pids = Get-TcpPortListenerProcessIds -Port $Port
    foreach ($procId in $pids) {
        if ($procId -eq 4) {
            Invoke-InstallerAutomationLog 'INFO' "Port $Port may still be registered with HTTP.SYS; waiting for IIS stop to take effect" $OnLog
            Start-Sleep -Seconds 3
        }
    }
}

function Ensure-HttpListenPortForNginx {
    param(
        [Parameter(Mandatory)]
        [int] $Port,
        [scriptblock] $OnLog
    )

    Stop-IisBindingToPort -Port $Port -OnLog $OnLog

    $pids = Get-TcpPortListenerProcessIds -Port $Port
    foreach ($procId in $pids) {
        try {
            $proc = Get-Process -Id $procId -ErrorAction Stop
            $name = $proc.ProcessName
            if ($name -ieq 'nginx') { continue }
            if ($name -ieq 'System' -or $procId -eq 4) { continue }
            Invoke-InstallerAutomationLog 'WARN' "Port $Port is in use by $name (PID $procId)" $OnLog
        } catch { }
    }
}

function Stop-WithrunNginxWorkerProcesses {
    param([scriptblock] $OnLog)

    $procs = @(Get-Process -Name 'nginx' -ErrorAction SilentlyContinue)
    if ($procs.Count -eq 0) { return }

    Invoke-InstallerAutomationLog 'STEP' 'Stopping existing nginx processes before restart' $OnLog
    foreach ($p in $procs) {
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Seconds 1
}

function Start-WithrunNginxProcess {
    param(
        [Parameter(Mandatory)]
        [string] $NginxExe,
        [Parameter(Mandatory)]
        [string] $NginxRoot,
        [scriptblock] $OnLog
    )

    Stop-WithrunNginxWorkerProcesses -OnLog $OnLog
    Start-Process -FilePath $NginxExe -WorkingDirectory $NginxRoot -WindowStyle Hidden
    Start-Sleep -Seconds 2
}

function Restart-WithrunNginxForSetup {
    param(
        [Parameter(Mandatory)]
        [string] $NginxExe,
        [Parameter(Mandatory)]
        [string] $NginxRoot,
        [int] $Port,
        [scriptblock] $OnLog
    )

    Ensure-HttpListenPortForNginx -Port $Port -OnLog $OnLog

    $reload = Invoke-WithrunNginxCommand -NginxExe $NginxExe -NginxRoot $NginxRoot -ArgumentList @('-s', 'reload')
    foreach ($line in $reload.Lines) {
        Invoke-InstallerAutomationLog 'INFO' $line $OnLog
    }

    if (Test-WithrunNginxHealthEndpointWithRetry -Port $Port -Attempts 3 -DelaySeconds 2) {
        return $true
    }

    Invoke-InstallerAutomationLog 'STEP' 'Reload did not produce healthy endpoint; starting nginx fresh' $OnLog
    Start-WithrunNginxProcess -NginxExe $NginxExe -NginxRoot $NginxRoot -OnLog $OnLog
    return (Test-WithrunNginxHealthEndpointWithRetry -Port $Port -Attempts 5 -DelaySeconds 2)
}

function Publish-WithrunEdgeNginxBootAssets {
    param(
        [Parameter(Mandatory)]
        [string] $SourceScriptDir,
        [Parameter(Mandatory)]
        [hashtable] $State
    )

    $dest = Get-WithrunEdgeNginxProgramDataDir
    if (-not (Test-Path -LiteralPath $dest)) {
        New-Item -ItemType Directory -Path $dest -Force | Out-Null
    }

    $files = @(
        'installer-automation.ps1'
        'start-withrun-nginx.ps1'
    )
    foreach ($name in $files) {
        $src = Join-Path $SourceScriptDir $name
        if (-not (Test-Path -LiteralPath $src)) {
            throw "Missing boot asset: $src"
        }
        Copy-Item -LiteralPath $src -Destination (Join-Path $dest $name) -Force
    }

    $statePath = Join-Path $dest 'nginx-edge.state.json'
    ($State | ConvertTo-Json) | Set-Content -Path $statePath -Encoding UTF8
    return $dest
}