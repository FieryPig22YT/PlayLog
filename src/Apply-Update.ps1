param(
    [Parameter(Mandatory = $true)][string]$Source,
    [Parameter(Mandatory = $true)][string]$Dest
)
$ErrorActionPreference = 'Continue'
$log = Join-Path $env:TEMP 'playlog-apply-update.log'

function Write-PlaylogUpdateLog {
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
    # Never filter on Process.Path — it is often $null/inaccessible and left hosts holding Local\PlaylogTray.
    Get-Process -Name Playlog -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            Write-PlaylogUpdateLog ("Stopping Playlog pid=" + $_.Id)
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
                Write-PlaylogUpdateLog ("Stopping helper pid=" + $_.ProcessId + " name=" + $_.Name)
                Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
            } catch {}
        }
    }
}

function Wait-PlaylogShutdown {
    param([string]$Root, [int]$Seconds = 45)
    $deadline = (Get-Date).AddSeconds($Seconds)
    do {
        Stop-PlaylogHostProcesses -Root $Root
        $exePath = Join-Path $Root 'Playlog.exe'
        $stillHost = @(Get-Process -Name Playlog -ErrorAction SilentlyContinue)
        $portOpen = Test-PlaylogPortOpen
        if (-not $portOpen -and $stillHost.Count -eq 0) {
            # Make sure the exe is not locked before robocopy replaces it.
            $locked = $false
            if (Test-Path -LiteralPath $exePath) {
                try {
                    $fs = [System.IO.File]::Open($exePath, 'Open', 'ReadWrite', 'None')
                    $fs.Close()
                } catch {
                    $locked = $true
                }
            }
            if (-not $locked) { return $true }
        }
        Start-Sleep -Milliseconds 400
    } while ((Get-Date) -lt $deadline)
    return $false
}

function Clear-PlaylogWebViewLocks {
    param([string]$Root)
    # Force-killed hosts leave msedgewebview2 locks; a locked profile paints a blank window.
    # Keep the profile folder so the signed-in session in local storage survives the update.
    foreach ($name in @('webview', 'webview-boot')) {
        $path = Join-Path $Root ('data\' + $name)
        if (-not (Test-Path -LiteralPath $path)) { continue }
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
        Write-PlaylogUpdateLog ("Cleared WebView lock files for " + $name)
    }
}

function Start-PlaylogFresh {
    param([string]$Root)
    Clear-PlaylogWebViewLocks -Root $Root
    $shell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $server = Join-Path $Root 'Start-Playlog.ps1'
    if (Test-Path -LiteralPath $server) {
        Start-Process -FilePath $shell -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$server`" -server" -WorkingDirectory $Root -WindowStyle Hidden | Out-Null
        $ready = (Get-Date).AddSeconds(40)
        do {
            if (Test-PlaylogPortOpen) { break }
            Start-Sleep -Milliseconds 300
        } while ((Get-Date) -lt $ready)
        if (-not (Test-PlaylogPortOpen)) {
            Write-PlaylogUpdateLog 'Tracker port did not open; retrying Start-Playlog.ps1 -server'
            Start-Process -FilePath $shell -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$server`" -server" -WorkingDirectory $Root -WindowStyle Hidden | Out-Null
            $ready = (Get-Date).AddSeconds(40)
            do {
                if (Test-PlaylogPortOpen) { break }
                Start-Sleep -Milliseconds 300
            } while ((Get-Date) -lt $ready)
        }
        if (-not (Test-PlaylogPortOpen)) {
            Write-PlaylogUpdateLog 'Tracker port still closed after retry'
        }
    }
    $exe = Join-Path $Root 'Playlog.exe'
    if (Test-Path -LiteralPath $exe) {
        Start-Process -FilePath $exe -WorkingDirectory $Root | Out-Null
        Write-PlaylogUpdateLog 'Started Playlog.exe'
    } else {
        Write-PlaylogUpdateLog 'Playlog.exe missing after update'
    }
}

function Get-PlaylogExeFileVersion {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $info = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
        $text = [string]$info.FileVersion
        if (-not $text) { $text = [string]$info.ProductVersion }
        if (-not $text) { return $null }
        return $text.Trim()
    } catch {
        return $null
    }
}

function Compare-PlaylogFileVersion {
    param([string]$Left, [string]$Right)
    $leftParts = @()
    $rightParts = @()
    foreach ($piece in @(([string]$Left) -split '[^\d]+')) {
        if ($piece -ne '') { $leftParts += [int]$piece }
    }
    foreach ($piece in @(([string]$Right) -split '[^\d]+')) {
        if ($piece -ne '') { $rightParts += [int]$piece }
    }
    $count = [Math]::Max($leftParts.Count, $rightParts.Count)
    for ($i = 0; $i -lt $count; $i++) {
        $a = 0
        $b = 0
        if ($i -lt $leftParts.Count) { $a = $leftParts[$i] }
        if ($i -lt $rightParts.Count) { $b = $rightParts[$i] }
        if ($a -gt $b) { return 1 }
        if ($a -lt $b) { return -1 }
    }
    return 0
}

Write-PlaylogUpdateLog ("Apply-Update begin source=" + $Source + " dest=" + $Dest)
if (-not (Wait-PlaylogShutdown -Root $Dest -Seconds 45)) {
    Write-PlaylogUpdateLog 'Shutdown wait timed out; continuing with best-effort copy'
}
Start-Sleep -Milliseconds 500

# Tag zips have been shipping a stale Playlog.exe (1.4.20 host inside 1.4.21/1.4.22).
# Keep a newer local host instead of letting robocopy roll the desktop binary backward.
$destExe = Join-Path $Dest 'Playlog.exe'
$srcExe = Join-Path $Source 'Playlog.exe'
$keepDestExe = $null
$destVer = Get-PlaylogExeFileVersion $destExe
$srcVer = Get-PlaylogExeFileVersion $srcExe
if ($destVer -and $srcVer -and ((Compare-PlaylogFileVersion $destVer $srcVer) -gt 0)) {
    $keepDestExe = Join-Path $env:TEMP 'playlog-keep-Playlog.exe'
    Copy-Item -LiteralPath $destExe -Destination $keepDestExe -Force
    Write-PlaylogUpdateLog ("Keeping newer local Playlog.exe " + $destVer + " over zip " + $srcVer)
}

$robocopy = Join-Path $env:SystemRoot 'System32\robocopy.exe'
& $robocopy $Source $Dest /E /XD data .git /NFL /NDL /NJH /NJS /NP /R:2 /W:1 | Out-Null
$copyCode = [int]$LASTEXITCODE
Write-PlaylogUpdateLog ("robocopy exit=" + $copyCode)
# robocopy 0-7 = success / extra files; 8+ = failures
if ($copyCode -ge 8) {
    Write-PlaylogUpdateLog 'robocopy reported failures'
}

if ($keepDestExe -and (Test-Path -LiteralPath $keepDestExe)) {
    Copy-Item -LiteralPath $keepDestExe -Destination $destExe -Force -ErrorAction SilentlyContinue
    Write-PlaylogUpdateLog 'Restored newer local Playlog.exe after copy'
}

function Test-PlaylogHostCurrent {
    param([string]$Path, [string]$Wanted)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $false }
    $have = Get-PlaylogExeFileVersion $Path
    if ($have -and $Wanted) {
        if ((Compare-PlaylogFileVersion $have $Wanted) -ge 0) { return $true }
        # 1.4.23+ hosts wait for /api/ready and do not stay on the old in-memory splash.
        if ((Compare-PlaylogFileVersion $have '1.4.23') -ge 0) { return $true }
    }
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        $utf16 = [System.Text.Encoding]::Unicode.GetString($bytes)
        if ($utf16.Contains('/api/ready')) { return $true }
    } catch {}
    return $false
}

function Install-PlaylogReleaseHost {
    param([string]$Root, [string]$Version)
    if (-not $Root -or -not $Version) { return $false }
    $url = 'https://playlog-online.vercel.app/downloads/Playlog-windows.zip'
    $tmp = Join-Path $env:TEMP ('playlog-apply-' + [guid]::NewGuid().ToString('N'))
    try {
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        $zip = Join-Path $tmp 'Playlog-windows.zip'
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
        $request = [System.Net.HttpWebRequest]::Create($url)
        $request.UserAgent = 'Playlog'
        $request.AllowAutoRedirect = $true
        $request.Timeout = 30000
        $request.ReadWriteTimeout = 120000
        try { $request.Proxy = $null } catch {}
        $response = $request.GetResponse()
        try {
            $input = $response.GetResponseStream()
            $output = [System.IO.File]::Create($zip)
            try { $input.CopyTo($output) } finally { $output.Close(); $input.Close() }
        } finally {
            $response.Close()
        }
        $unpack = Join-Path $tmp 'unpack'
        Expand-Archive -LiteralPath $zip -DestinationPath $unpack -Force
        $exe = Join-Path $unpack 'Playlog.exe'
        $manifest = Get-Content -LiteralPath (Join-Path $unpack 'version.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $manifest.version -or (Compare-PlaylogFileVersion ([string]$manifest.version) $Version) -lt 0) { return $false }
        $fs = [System.IO.File]::OpenRead($exe)
        try {
            if ($fs.ReadByte() -ne 0x4D -or $fs.ReadByte() -ne 0x5A) { return $false }
        } finally { $fs.Close() }
        $hostVersion = Get-PlaylogExeFileVersion $exe
        $currentVersion = Get-PlaylogExeFileVersion (Join-Path $Root 'Playlog.exe')
        if ($hostVersion -and $currentVersion -and (Compare-PlaylogFileVersion $currentVersion $hostVersion) -gt 0) { return $false }
        Copy-Item -LiteralPath $exe -Destination (Join-Path $Root 'Playlog.exe') -Force
        Write-PlaylogUpdateLog ("Installed Playlog.exe from the download site for " + $Version)
        return $true
    } catch {
        Write-PlaylogUpdateLog ("Download site Playlog.exe recovery failed: " + $_.Exception.Message)
        return $false
    } finally {
        try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force } } catch {}
    }
}

$stamp = Join-Path $env:TEMP 'playlog-update-release.json'
if (Test-Path -LiteralPath $stamp) {
    Copy-Item -LiteralPath $stamp -Destination (Join-Path $Dest 'version.json') -Force -ErrorAction SilentlyContinue
}

$wantedVersion = ''
$versionPath = Join-Path $Dest 'version.json'
if (Test-Path -LiteralPath $versionPath) {
    try {
        $manifest = Get-Content -LiteralPath $versionPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($manifest.version) { $wantedVersion = [string]$manifest.version }
    } catch {}
}
$haveVersion = Get-PlaylogExeFileVersion $destExe
$needReleaseHost = $true
if ($haveVersion -and $wantedVersion -and ((Compare-PlaylogFileVersion $haveVersion $wantedVersion) -ge 0)) {
    $needReleaseHost = $false
}
if ($needReleaseHost -and $wantedVersion) {
    Write-PlaylogUpdateLog ("Fetching Playlog.exe from the download site for " + $wantedVersion + " (have " + $haveVersion + ")")
    [void](Install-PlaylogReleaseHost -Root $Dest -Version $wantedVersion)
}
if (-not (Test-PlaylogHostCurrent -Path $destExe -Wanted $wantedVersion)) {
    Write-PlaylogUpdateLog 'Playlog.exe is still the stale zip host after update'
}

$required = @(
    (Join-Path $Dest 'Playlog.exe'),
    (Join-Path $Dest 'Start-Playlog.ps1'),
    (Join-Path $Dest 'src\Server.ps1'),
    (Join-Path $Dest 'WebView2Loader.dll')
)
foreach ($path in $required) {
    if (-not (Test-Path -LiteralPath $path)) {
        Write-PlaylogUpdateLog ("Missing after copy: " + $path)
    }
}

Start-PlaylogFresh -Root $Dest
Write-PlaylogUpdateLog 'Apply-Update done'
