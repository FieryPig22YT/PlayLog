param(
    [Parameter(Mandatory = $true)][string]$Dest
)
$ErrorActionPreference = 'Continue'
Start-Sleep -Milliseconds 300
$deadline = (Get-Date).AddSeconds(30)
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
Start-Sleep -Milliseconds 300
$shell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$server = Join-Path $Dest 'Start-Playlog.ps1'
Start-Process -FilePath $shell -ArgumentList "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$server`" -server -quick" -WorkingDirectory $Dest -WindowStyle Hidden | Out-Null
$ready = (Get-Date).AddSeconds(25)
do {
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $client.Connect('127.0.0.1', 48123)
        break
    } catch {
        Start-Sleep -Milliseconds 400
    } finally {
        if ($client) { $client.Close() }
    }
} while ((Get-Date) -lt $ready)
$exe = Join-Path $Dest 'Playlog.exe'
if (Test-Path -LiteralPath $exe) {
    Start-Process -FilePath $exe -WorkingDirectory $Dest | Out-Null
}
