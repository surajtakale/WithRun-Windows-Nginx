#Requires -Version 5.1
<#
  Unattended fixes for double-click install: nginx discovery, C:\nginx fallback, port 80 / IIS.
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

function Find-NginxExeInWinGetLayout {
    $linkCandidates = @(
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\nginx.exe'),
        (Join-Path ${env:ProgramFiles} 'WinGet\Links\nginx.exe')
    )
    foreach ($link in $linkCandidates) {
        if (-not (Test-Path -LiteralPath $link)) { continue }
        try {
            $resolved = (Resolve-Path -LiteralPath $link).Path
            if ($resolved) { return $resolved }
        } catch { }
    }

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
                $conf = Join-Path $exe.DirectoryName 'conf\nginx.conf'
                if (Test-Path -LiteralPath $conf) {
                    return $exe.FullName
                }
            }
            if ($exes.Count -gt 0) {
                return $exes[0].FullName
            }
        }
    }

    return $null
}

function Find-NginxExe {
    Sync-InstallerProcessPath

    $cmd = Get-Command nginx.exe -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source)) {
        return $cmd.Source
    }

    $wingetExe = Find-NginxExeInWinGetLayout
    if ($wingetExe) { return $wingetExe }

    $canonical = 'C:\nginx\nginx.exe'
    if (Test-Path -LiteralPath $canonical) { return $canonical }

    $candidates = @(
        'C:\tools\nginx\nginx.exe',
        "$env:ProgramFiles\nginx\nginx.exe"
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return $null
}

function Get-NginxZipDownloadUrl {
  $defaultUrl = 'https://nginx.org/download/nginx-1.31.10.zip'
  $winget = Get-Command winget.exe -ErrorAction SilentlyContinue
  if (-not $winget) { return $defaultUrl }

  try {
    $show = & winget.exe show -e --id nginxinc.nginx 2>&1 | ForEach-Object { $_.ToString() }
    $versionLine = $show | Where-Object { $_ -match '^\s*Version:\s*(\d+\.\d+\.\d+)\s*$' } | Select-Object -First 1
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

    $root = 'C:\nginx'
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

    $sourceDir = $nested.FullName
    if (Test-Path -LiteralPath $root) {
        $backup = ('C:\nginx.bak-{0}' -f (Get-Date -Format 'yyyyMMddHHmmss'))
        try {
            Rename-Item -LiteralPath $root -NewName (Split-Path -Leaf $backup) -Force
            Invoke-InstallerAutomationLog 'INFO' "Backed up existing C:\nginx to $backup" $OnLog
        } catch {
            Invoke-InstallerAutomationLog 'WARN' "Could not rename existing C:\nginx: $($_.Exception.Message)" $OnLog
            return $null
        }
    }

    try {
        Move-Item -LiteralPath $sourceDir -Destination $root -Force
    } catch {
        Invoke-InstallerAutomationLog 'WARN' "Could not move nginx tree to C:\nginx: $($_.Exception.Message)" $OnLog
        return $null
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }

    $exe = Join-Path $root 'nginx.exe'
    if (Test-Path -LiteralPath $exe) {
        Invoke-InstallerAutomationLog 'INFO' "nginx deployed to $exe" $OnLog
        return $exe
    }
    return $null
}

function Install-NginxExtractToCanonicalRoot {
    param([scriptblock] $OnLog)

    $existing = 'C:\nginx\nginx.exe'
    if (Test-Path -LiteralPath $existing) {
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
        $url = Get-NginxZipDownloadUrl
        $zipPath = Join-Path $downloadDir 'nginx.zip'
        Invoke-InstallerAutomationLog 'INFO' "Downloading $url" $OnLog
        try {
            Invoke-WebRequest -Uri $url -OutFile $zipPath -UseBasicParsing -TimeoutSec 120
        } catch {
            Invoke-InstallerAutomationLog 'WARN' "Download failed: $($_.Exception.Message)" $OnLog
            return $null
        }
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
        return ($body -match 'WithRun edge nginx' -and $body -match 'check_nginx_health|Proxy is healthy')
    } catch {
        return $false
    }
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
            Invoke-InstallerAutomationLog 'INFO' "Set service $Name startup type to Manual (won't take port 80 at boot before nginx task)" $OnLog
        } catch {
            Invoke-InstallerAutomationLog 'WARN' "Could not change startup type for ${Name}: $($_.Exception.Message)" $OnLog
        }
    }
    return $true
}

function Ensure-HttpListenPortForNginx {
    param(
        [Parameter(Mandatory)]
        [int] $Port,
        [scriptblock] $OnLog
    )

    if ($Port -ne 80) {
        return
    }

    $w3 = Get-Service -Name 'W3SVC' -ErrorAction SilentlyContinue
    if ($w3) {
        Stop-ServiceIfRunning -Name 'W3SVC' -OnLog $OnLog | Out-Null
    }

    # Some IIS installs keep HTTP.SYS listening until WAS stops
    $was = Get-Service -Name 'WAS' -ErrorAction SilentlyContinue
    if ($was -and $was.Status -eq 'Running') {
        $w3After = Get-Service -Name 'W3SVC' -ErrorAction SilentlyContinue
        if ($w3After -and $w3After.Status -eq 'Running') {
            Stop-ServiceIfRunning -Name 'WAS' -OnLog $OnLog | Out-Null
        }
    }

    $pids = Get-TcpPortListenerProcessIds -Port $Port
    foreach ($procId in $pids) {
        try {
            $proc = Get-Process -Id $procId -ErrorAction Stop
            $name = $proc.ProcessName
            if ($name -ieq 'nginx') {
                continue
            }
            if ($name -ieq 'System' -or $procId -eq 4) {
                Invoke-InstallerAutomationLog 'INFO' "Port $Port held by HTTP.SYS (PID 4) - IIS/W3SVC stop above should clear it after a moment" $OnLog
                Start-Sleep -Seconds 2
                continue
            }
            Invoke-InstallerAutomationLog 'WARN' "Port $Port is in use by $name (PID $procId). Stop that program or use -ListenPort on a different port." $OnLog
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