$ErrorActionPreference = 'Stop'
$script:Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:StopServer = $false

function Write-PlaylogTrackerLog {
    param([string]$Message)
    try {
        $dir = Join-Path $script:Root 'data'
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
        }
        $line = '{0:u} {1}' -f (Get-Date).ToUniversalTime(), $Message
        Add-Content -LiteralPath (Join-Path $dir 'tracker-start.log') -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch {}
    try { Write-Host $Message } catch {}
}

$script:PlaylogLoadError = $null
foreach ($module in @(
    'Native.ps1',
    'Store.ps1',
    'Scan.ps1',
    'Covers.ps1',
    'Tracker.ps1',
    'Discord.ps1',
    'SteamInfo.ps1',
    'Update.ps1',
    'Server.ps1'
)) {
    $path = Join-Path $script:Root ('src\' + $module)
    try {
        if (-not (Test-Path -LiteralPath $path)) { throw "Missing $path" }
        # Dot-source at script scope so module functions stay visible to the tracker.
        . $path
    } catch {
        $script:PlaylogLoadError = $_
        Write-PlaylogTrackerLog ("Load failed " + $module + ": " + $_.Exception.Message)
    }
}

function Initialize-Playlog {
    param([switch]$Quick)
    Initialize-Native
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    Load-Catalog
    Initialize-Store (Join-Path $script:Root 'data')
    Close-DanglingSessions
    if ($Quick) { return }
    Complete-PlaylogWarmup
}

function Complete-PlaylogWarmup {
    if ($script:WarmupDone) { return }
    $script:WarmupDone = $true
    $script:NeedsWarmup = $false
    try { Repair-Library } catch {}
    try {
        # Index/import must not wait on Epic OAuth / library API — that runs after first paint.
        $script:EpicPlaytimeNetworkAllowed = $false
        Build-Index
        Link-InstalledGames
        Import-AccountGames | Out-Null
    } catch {}
    finally {
        $script:EpicPlaytimeNetworkAllowed = $true
    }
    # Cover fan-out and Epic API sync are stepped in the server loop so polls stay responsive.
    $script:NeedsCoverFill = $true
    $script:CoverFillFullPass = $false
    $script:CoverQuickTried = @{}
    $script:NeedsEpicSync = $true
}

function Step-PlaylogBackgroundWork {
    # One small slice per call so /api/snapshot polls are never starved.
    if ($script:NeedsWarmup -and $script:ServedSnapshot) {
        try { Complete-PlaylogWarmup } catch {}
        return
    }
    if ($script:NeedsEpicSync) {
        $script:NeedsEpicSync = $false
        try {
            $script:EpicPlaytimeNetworkAllowed = $true
            Sync-LauncherPlaytime | Out-Null
            $script:NextPlaytimeSync = (Get-Date).AddMinutes(30)
        } catch {}
        return
    }
    if ($script:NeedsCoverFill) {
        try {
            $quick = -not [bool]$script:CoverFillFullPass
            if ($quick) {
                $result = Fill-MissingCovers -Limit 2 -BudgetMs 1200 -Quick
            } else {
                # Full pass includes Wikipedia/Commons after the cheap Steam/Epic/GOG slice.
                $result = Fill-MissingCovers -Limit 1 -BudgetMs 2500
            }
            $remaining = 0
            $unresolved = 0
            try { $remaining = [int]$result.remaining } catch { $remaining = 0 }
            try { $unresolved = [int]$result.unresolved } catch { $unresolved = $remaining }
            if ($unresolved -le 0) {
                $script:NeedsCoverFill = $false
                $script:CoverFillFullPass = $false
            } elseif ($quick -and $remaining -le 0) {
                # Cheap Steam/Epic/GOG/alias pass finished; Wikipedia/Commons still needed.
                $script:CoverFillFullPass = $true
            } elseif (-not $quick -and $remaining -le 0) {
                $script:NeedsCoverFill = $false
                $script:CoverFillFullPass = $false
            }
        } catch {
            if (-not $script:CoverFillFullPass) { $script:CoverFillFullPass = $true }
            else { $script:NeedsCoverFill = $false }
        }
    }
}

if ($args -contains '-server') {
    try { $Host.UI.RawUI.WindowTitle = 'Playlog' } catch {}
    Write-PlaylogTrackerLog 'Tracker start'

    if (-not (Get-Command Start-PlaylogServer -ErrorAction SilentlyContinue)) {
        Write-PlaylogTrackerLog 'Server.ps1 did not load; cannot bind 48123'
        if ($script:PlaylogLoadError) { throw $script:PlaylogLoadError }
        throw 'Server.ps1 did not load.'
    }

    # Bind before native compile / store load so Playlog.exe can see port 48123 quickly.
    $listener = $null
    try {
        $listener = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback, 48123)
        $listener.Start()
        Write-PlaylogTrackerLog 'Bound 127.0.0.1:48123'
    } catch {
        Write-PlaylogTrackerLog ("Bind failed: " + $_.Exception.Message)
        if (Get-Command Test-PlaylogReady -ErrorAction SilentlyContinue) {
            if (Test-PlaylogReady -Port 48123) {
                Write-PlaylogTrackerLog 'Existing tracker is ready'
                exit 0
            }
        }
        throw
    }

    # Always open the port on a quick store load so the UI can first-paint immediately.
    # Full library repair/index/import (+ cover fill) runs after the first snapshot,
    # including after -quick restart so detection is never permanently skipped.
    try {
        Initialize-Playlog -Quick
    } catch {
        Write-PlaylogTrackerLog ("Initialize-Playlog: " + $_.Exception.Message)
        # Prefer a degraded tracker over a blank WebView waiting on a dead port.
        try { if (-not $script:NativeReady) { Initialize-Native } } catch {}
        try {
            if (-not $script:Store) {
                Initialize-Store (Join-Path $script:Root 'data')
            }
        } catch {
            try {
                $script:DataDir = Join-Path $script:Root 'data'
                $script:StorePath = Join-Path $script:DataDir 'library.json'
                $script:Store = New-EmptyStore
                Ensure-TrackerLists
            } catch {}
        }
    }
    $script:NeedsWarmup = $true
    try {
        Start-PlaylogServer -Port 48123 -Silent -Listener $listener
    } catch {
        Write-PlaylogTrackerLog ("Playlog tracker failed: " + $_.Exception.Message)
    }
    exit
}

if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arg = "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$($MyInvocation.MyCommand.Path)`""
    Start-Process -FilePath $exe -ArgumentList $arg -WindowStyle Hidden
    exit
}

. (Join-Path $script:Root 'src\Host.ps1')
Start-PlaylogTray
