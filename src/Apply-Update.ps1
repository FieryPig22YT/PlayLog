param(
    [Parameter(Mandatory = $true)][string]$Source,
    [Parameter(Mandatory = $true)][string]$Dest
)
$ErrorActionPreference = 'Continue'
$deadline = (Get-Date).AddSeconds(45)
do {
    $portOpen = $false
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $client.Connect('127.0.0.1', 48123)
        $portOpen = $true
    } catch {
        $portOpen = $false
    } finally {
        if ($client) { $client.Close() }
    }
    $exePath = Join-Path $Dest 'Playlog.exe'
    $running = @(Get-Process -Name Playlog -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exePath })
    foreach ($proc in $running) {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
    }
    if (-not $portOpen -and $running.Count -eq 0) { break }
    Start-Sleep -Milliseconds 400
} while ((Get-Date) -lt $deadline)

Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
    $_.CommandLine -and $_.CommandLine.Contains('Start-Playlog.ps1') -and $_.CommandLine.Contains('-server')
} | ForEach-Object {
    Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Seconds 1
$robocopy = Join-Path $env:SystemRoot 'System32\robocopy.exe'
& $robocopy $Source $Dest /E /XD data .git /NFL /NDL /NJH /NJS /NP | Out-Null
$stamp = Join-Path $env:TEMP 'playlog-update-release.json'
if (Test-Path -LiteralPath $stamp) {
    Copy-Item -LiteralPath $stamp -Destination (Join-Path $Dest 'version.json') -Force
}
Start-Process -FilePath (Join-Path $Dest 'Playlog.exe') -WorkingDirectory $Dest
