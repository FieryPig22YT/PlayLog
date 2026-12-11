param(
    [Parameter(Mandatory = $true)][string]$Dest
)
$ErrorActionPreference = 'Continue'
$log = Join-Path $env:TEMP 'playlog-restart.log'

function Write-PlaylogRestartLog {
    param([string]$Message)
    try {
        $line = '{0:u} {1}' -f (Get-Date).ToUniversalTime(), $Message
        Add-Content -LiteralPath $log -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch {}
}

function Test-PlaylogPortOpen {
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $client.Connect('127.0.0.1', 48123)
        return $true
    } catch {
        return $false
    } finally {
        if ($client) { $client.Close() }
    }
}

function Stop-PlaylogHostProcesses {
    param([string]$Root)
    Get-Process -Name Playlog -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            Write-PlaylogRestartLog ("Stopping Playlog pid=" + $_.Id)
            Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
        } catch {}
    }

    $markers = @(
        (Join-Path $Root 'data\webview'),
        (Join-Path $Root 'data\app-window'),
        (Join-Path $Root 'Start-Playlog.ps1')
    )
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | ForEach-Object {
        $cmd = [string]$_.CommandLine
        if (-not $cmd) { return }
        $name = ([string]$_.Name).ToLowerInvariant()
        $kill = $false
        if ($cmd.Contains('Start-Playlog.ps1') -and $cmd.Contains('-server')) { $kill = $true }
        if ($name -eq 'msedgewebview2.exe' -or $name -eq 'msedge.exe') {
            foreach ($marker in $markers) {
                if ($marker -and $cmd.IndexOf($marker, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $kill = $true
                    break
                }
            }
        }
        if ($kill) {
            try {
                Write-PlaylogRestartLog ("Stopping helper pid=" + $_.ProcessId + " name=" + $_.Name)
                Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
            } catch {}
        }
    }
}

function Reset-PlaylogWebViewProfile {
    param([string]$Root)
    foreach ($name in @('webview', 'webview-boot')) {
        $path = Join-Path $Root ('data\' + $name)
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $stamp = Get-Date -Format 'yyyyMMddHHmmss'
        $moved = Join-Path $Root ('data\' + $name + '.bak-' + $stamp)
        try {
            Move-Item -LiteralPath $path -Destination $moved -Force -ErrorAction Stop
            Write-PlaylogRestartLog ("Rotated WebView profile " + $name)
        } catch {
            foreach ($lockName in @('lockfile', 'SingletonLock', 'SingletonCookie', 'SingletonSocket')) {
                foreach ($candidate in @(
                    (Join-Path $path $lockName),
                    (Join-Path $path ('EBWebView\' + $lockName))
                )) {
                    if (Test-Path -LiteralPath $candidate) {
                        Remove-Item -LiteralPath $candidate -Force -ErrorAction SilentlyContinue
                    }
                }
            }
            Write-PlaylogRestartLog ("Could not rotate " + $name + "; cleared lock files")
        }
        Get-ChildItem -LiteralPath (Join-Path $Root 'data') -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like ($name + '.bak-*') } |
            Sort-Object Name -Descending |
            Select-Object -Skip 1 |
            ForEach-Object {
                try { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue } catch {}
            }
    }
}

Write-PlaylogRestartLog ("Restart begin dest=" + $Dest)
Start-Sleep -Milliseconds 300
$deadline = (Get-Date).AddSeconds(30)
do {
    Stop-PlaylogHostProcesses -Root $Dest
    $stillHost = @(Get-Process -Name Playlog -ErrorAction SilentlyContinue)
    if (-not (Test-PlaylogPortOpen) -and $stillHost.Count -eq 0) { break }
    Start-Sleep -Milliseconds 400
} while ((Get-Date) -lt $deadline)

Start-Sleep -Milliseconds 400
Reset-PlaylogWebViewProfile -Root $Dest
$shell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$server = Join-Path $Dest 'Start-Playlog.ps1'
Start-Process -FilePath $shell -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$server`" -server" -WorkingDirectory $Dest -WindowStyle Hidden | Out-Null
$ready = (Get-Date).AddSeconds(40)
do {
    if (Test-PlaylogPortOpen) { break }
    Start-Sleep -Milliseconds 300
} while ((Get-Date) -lt $ready)

if (-not (Test-PlaylogPortOpen)) {
    Write-PlaylogRestartLog 'Tracker port did not open; retrying Start-Playlog.ps1 -server'
    Start-Process -FilePath $shell -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$server`" -server" -WorkingDirectory $Dest -WindowStyle Hidden | Out-Null
    $ready = (Get-Date).AddSeconds(40)
    do {
        if (Test-PlaylogPortOpen) { break }
        Start-Sleep -Milliseconds 300
    } while ((Get-Date) -lt $ready)
}

if (-not (Test-PlaylogPortOpen)) {
    Write-PlaylogRestartLog 'Tracker port still closed after retry'
}

$exe = Join-Path $Dest 'Playlog.exe'
if (Test-Path -LiteralPath $exe) {
    Start-Process -FilePath $exe -WorkingDirectory $Dest | Out-Null
    Write-PlaylogRestartLog 'Started Playlog.exe'
} else {
    Write-PlaylogRestartLog 'Playlog.exe missing'
}
