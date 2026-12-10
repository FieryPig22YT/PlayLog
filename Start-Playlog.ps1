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
    Initialize-Native
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    Load-Catalog
    Initialize-Store (Join-Path $script:Root 'data')
    Repair-Library
    Close-DanglingSessions
    try {
        Build-Index
        Link-InstalledGames
        Import-AccountGames | Out-Null
    } catch {}
}

if ($args -contains '-server') {
    try { $Host.UI.RawUI.WindowTitle = 'Playlog' } catch {}
    Initialize-Playlog
    Start-PlaylogServer -Port 48123 -Silent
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
