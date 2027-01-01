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
    'GameStatus.ps1',
    'Discord.ps1',
    'SteamInfo.ps1',
    'Update.ps1',
    'Server.ps1'
)) {
    $path = Join-Path (Join-Path $script:Root 'src') $module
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
    while (-not $script:WarmupDone) { Step-PlaylogWarmup }
}

function Step-PlaylogWarmup {
    if ($script:WarmupDone) { return }
    if (-not $script:WarmupStage) { $script:WarmupStage = 1 }
    $stage = [int]$script:WarmupStage
    if ($stage -eq 1) {
        if (-not $script:RepairOffset) { $script:RepairOffset = 0 }
        $done = $true
        try { $done = [bool](Repair-Library -Offset ([int]$script:RepairOffset) -Limit 40) } catch { $done = $true }
        $script:RepairOffset = [int]$script:RepairOffset + 40
        if ($done) {
            $script:RepairOffset = 0
            $script:WarmupStage = 2
        }
        return
    }
    if ($stage -eq 2) {
        try {
            # Index/import must not wait on Epic OAuth / library API — that runs after first paint.
            $script:EpicPlaytimeNetworkAllowed = $false
            Build-Index
        } catch {}
        finally { $script:EpicPlaytimeNetworkAllowed = $true }
        $script:WarmupStage = 3
        return
    }
    if ($stage -eq 3) {
        try { Link-InstalledGames } catch {}
        $script:WarmupStage = 4
        return
    }
    if ($stage -eq 4) {
        try {
            $script:EpicPlaytimeNetworkAllowed = $false
            Import-AccountGames | Out-Null
        } catch {}
        finally { $script:EpicPlaytimeNetworkAllowed = $true }
        $script:CoverFlagsSynced = $false
        $script:WarmupStage = 5
        return
    }
    $script:WarmupDone = $true
    $script:NeedsWarmup = $false
    $script:WarmupStage = 0
    # Cover fan-out and Epic API sync are stepped in the server loop so polls stay responsive.
    $script:NeedsCoverFill = $true
    $script:CoverFillFullPass = $false
    $script:CoverQuickTried = @{}
    $script:CoverRetry = @{}
    $script:NeedsEpicSync = $true
}

function Test-PlaylogBootQuiet {
    if (-not $script:ServedSnapshot) { return $false }
    if (-not $script:SnapshotServedAt) { return $false }
    try {
        if (((Get-Date) - [datetime]$script:SnapshotServedAt).TotalMilliseconds -lt 800) { return $false }
    } catch {}
    if (Get-Command Test-PlaylogClientsWaiting -ErrorAction SilentlyContinue) {
        if (Test-PlaylogClientsWaiting) { return $false }
    }
    return $true
}

function Step-PlaylogBackgroundWork {
    # One small slice per call so /api/snapshot polls are never starved.
    if (-not (Test-PlaylogBootQuiet)) { return }
    # Hold launcher walks, cover lookups, and Epic sync until tracking has looked
    # once, and while a game is open. Those slices share the tracker thread and
    # can hitch a running game.
    if (-not $script:TrackingPrimed) { return }
    if ($script:ActiveGameId) { return }
    # Tray / hidden window: keep tracking, and leave launcher walks, covers, and Epic alone.
    if (Get-Command Test-PlaylogUiHidden -ErrorAction SilentlyContinue) {
        try { if (Test-PlaylogUiHidden) { return } } catch {}
    }
    if ($script:NeedsWarmup) {
        try { Step-PlaylogWarmup } catch {
            $script:WarmupDone = $true
            $script:NeedsWarmup = $false
            $script:NeedsCoverFill = $true
            $script:NeedsEpicSync = $true
        }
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
    if ($script:NeedsCoverFill -and (Test-PlaylogNetworkUp)) {
        try {
            $quick = -not [bool]$script:CoverFillFullPass
            # After the full pass, wait for the next retry instead of searching every loop.
            if (-not $quick -and (Get-Command Test-CoverRetryDueNow -ErrorAction SilentlyContinue)) {
                $due = $false
                try { $due = [bool](Test-CoverRetryDueNow) } catch { $due = $false }
                $pendingRetry = $false
                try { $pendingRetry = [bool](Test-CoverRetryPending) } catch { $pendingRetry = $false }
                if ($pendingRetry -and -not $due) {
                    $stillOpen = $false
                    foreach ($game in @($script:Store.games)) {
                        if (-not (Test-GameNeedsCoverSearch $game)) { continue }
                        $key = Get-CoverMissKey $game
                        if (Test-CoverRetryWaiting $key) { continue }
                        if (Test-CoverRetryExhausted $key) { continue }
                        $stillOpen = $true
                        break
                    }
                    if (-not $stillOpen) { return }
                }
            }
            if ($quick) {
                $result = Fill-MissingCovers -Limit 8 -BudgetMs 2500 -Quick
            } else {
                # Full pass includes Wikipedia/Commons after the cheap Steam/Epic/GOG slice.
                $result = Fill-MissingCovers -Limit 6 -BudgetMs 4000
            }
            $remaining = 0
            $waiting = 0
            try { $remaining = [int]$result.remaining } catch { $remaining = 0 }
            try { $waiting = [int]$result.waiting } catch { $waiting = 0 }
            # remaining is titles still eligible for search. Skipped/unmatched games do not keep the queue alive.
            if ($remaining -le 0) {
                if ($quick) {
                    # Cheap Steam/Epic/GOG/alias pass finished; Wikipedia/Commons still needed once.
                    $script:CoverFillFullPass = $true
                } elseif ($waiting -gt 0 -or ((Get-Command Test-CoverRetryPending -ErrorAction SilentlyContinue) -and (Test-CoverRetryPending))) {
                    # Timeouts stay armed until the backoff is due or the session retry cap is hit.
                    $script:CoverFillFullPass = $true
                } else {
                    $script:NeedsCoverFill = $false
                    $script:CoverFillFullPass = $false
                }
            }
        } catch {
            if (-not $script:CoverFillFullPass) { $script:CoverFillFullPass = $true }
            else { $script:NeedsCoverFill = $false }
        }
    } elseif ($script:NeedsCoverFill) {
        try { Set-MissingBundledCovers } catch {}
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

$playlogExe = Join-Path $script:Root 'Playlog.exe'
if (Test-Path -LiteralPath $playlogExe) {
    Start-Process -FilePath $playlogExe -WorkingDirectory $script:Root | Out-Null
    exit
}

. (Join-Path (Join-Path $script:Root 'src') 'Host.ps1')
Start-PlaylogTray
