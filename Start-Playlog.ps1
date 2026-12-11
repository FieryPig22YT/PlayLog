$ErrorActionPreference = 'Stop'
$script:Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:StopServer = $false
. (Join-Path $script:Root 'src\Native.ps1')
. (Join-Path $script:Root 'src\Store.ps1')
. (Join-Path $script:Root 'src\Scan.ps1')
. (Join-Path $script:Root 'src\Covers.ps1')
. (Join-Path $script:Root 'src\Tracker.ps1')
. (Join-Path $script:Root 'src\Discord.ps1')
. (Join-Path $script:Root 'src\SteamInfo.ps1')
. (Join-Path $script:Root 'src\Update.ps1')
. (Join-Path $script:Root 'src\Server.ps1')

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
            $result = Fill-MissingCovers -Limit 2 -BudgetMs 1200 -Quick
            $remaining = 0
            try { $remaining = [int]$result.remaining } catch { $remaining = 0 }
            if ($remaining -le 0) { $script:NeedsCoverFill = $false }
        } catch {
            $script:NeedsCoverFill = $false
        }
    }
}

if ($args -contains '-server') {
    try { $Host.UI.RawUI.WindowTitle = 'Playlog' } catch {}
    # Always open the port on a quick store load so the UI can first-paint immediately.
    # Full library repair/index/import (+ cover fill) runs after the first snapshot,
    # including after -quick restart so detection is never permanently skipped.
    try {
        Initialize-Playlog -Quick
    } catch {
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
        Start-PlaylogServer -Port 48123 -Silent
    } catch {
        Write-Host ("Playlog tracker failed: " + $_.Exception.Message)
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
