$script:PlaylogVersionUrl = 'https://raw.githubusercontent.com/FieryPig22YT/PlayLog/main/version.json'
$script:PlaylogArchiveUrl = 'https://github.com/FieryPig22YT/PlayLog/archive/refs/heads/main.zip'

function Convert-PlaylogVersion {
    param([string]$Text)
    $parts = New-Object System.Collections.Generic.List[int]
    foreach ($piece in @(([string]$Text) -split '\.')) {
        $number = 0
        [void][int]::TryParse($piece, [ref]$number)
        $parts.Add($number)
    }
    while ($parts.Count -lt 3) { $parts.Add(0) }
    return $parts
}

function Test-PlaylogNewer {
    param([string]$Latest, [string]$Current)
    $next = Convert-PlaylogVersion $Latest
    $have = Convert-PlaylogVersion $Current
    for ($i = 0; $i -lt 3; $i++) {
        if ($next[$i] -gt $have[$i]) { return $true }
        if ($next[$i] -lt $have[$i]) { return $false }
    }
    return $false
}

function Get-PlaylogLocalVersion {
    $path = Join-Path $script:Root 'version.json'
    if (-not (Test-Path -LiteralPath $path)) { return '0.0.0' }
    try {
        $manifest = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($manifest.version) { return [string]$manifest.version }
    } catch {}
    return '0.0.0'
}

function Get-PlaylogNotes {
    param($Manifest)
    $notes = New-Object System.Collections.Generic.List[string]
    if ($Manifest -and $Manifest.notes) {
        foreach ($line in @($Manifest.notes)) {
            if ($line) { $notes.Add([string]$line) }
        }
    }
    return $notes
}

function Get-PlaylogRemoteManifest {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    $request = [System.Net.HttpWebRequest]::Create($script:PlaylogVersionUrl)
    $request.UserAgent = 'Playlog'
    $request.Timeout = 8000
    $request.ReadWriteTimeout = 8000
    $response = $request.GetResponse()
    try {
        $reader = New-Object System.IO.StreamReader($response.GetResponseStream())
        $text = $reader.ReadToEnd()
        $reader.Close()
    } finally {
        $response.Close()
    }
    if (-not $text) { return $null }
    return $text | ConvertFrom-Json
}

function Get-PlaylogUpdateInfo {
    $current = Get-PlaylogLocalVersion
    $latest = $current
    $notes = New-Object System.Collections.Generic.List[string]
    $available = $false
    try {
        $remote = Get-PlaylogRemoteManifest
        if ($remote -and $remote.version) {
            $latest = [string]$remote.version
            $notes = Get-PlaylogNotes $remote
            $available = Test-PlaylogNewer $latest $current
        }
    } catch {}
    return [pscustomobject]@{
        current = $current
        latest = $latest
        available = $available
        notes = $notes
    }
}

function Start-PlaylogSelfUpdate {
    $info = Get-PlaylogUpdateInfo
    if (-not $info.available) { throw 'Playlog is already up to date.' }
    $zip = Join-Path $env:TEMP 'playlog-update.zip'
    $unpack = Join-Path $env:TEMP 'playlog-update-unpack'
    if (Test-Path -LiteralPath $unpack) { Remove-Item -LiteralPath $unpack -Recurse -Force }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    $request = [System.Net.HttpWebRequest]::Create($script:PlaylogArchiveUrl)
    $request.UserAgent = 'Playlog'
    $request.Timeout = 20000
    $request.ReadWriteTimeout = 120000
    $response = $request.GetResponse()
    try {
        $input = $response.GetResponseStream()
        $output = [System.IO.File]::Create($zip)
        try { $input.CopyTo($output) } finally { $output.Close(); $input.Close() }
    } finally {
        $response.Close()
    }
    Expand-Archive -LiteralPath $zip -DestinationPath $unpack -Force
    $source = Get-ChildItem -LiteralPath $unpack -Directory | Select-Object -First 1
    if (-not $source) { throw 'The update download was empty.' }
    $manifestPath = Join-Path $source.FullName 'version.json'
    if (-not (Test-Path -LiteralPath $manifestPath)) { throw 'The update did not include a version.' }
    $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not (Test-PlaylogNewer ([string]$manifest.version) (Get-PlaylogLocalVersion))) {
        throw 'Playlog is already up to date.'
    }
    $runner = Join-Path $env:TEMP 'playlog-apply-update.ps1'
    Copy-Item -LiteralPath (Join-Path $script:Root 'src\Apply-Update.ps1') -Destination $runner -Force
    $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$runner`" -Source `"$($source.FullName)`" -Dest `"$script:Root`""
    Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList $arg -WindowStyle Hidden | Out-Null
    $script:StopServer = $true
    return @{ ok = $true; version = [string]$manifest.version }
}
