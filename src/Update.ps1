$script:PlaylogReleaseUrl = 'https://api.github.com/repos/FieryPig22YT/PlayLog/releases/latest'

function Get-PlaylogReleaseNotes {
    param([string]$Body)
    $notes = New-Object System.Collections.Generic.List[string]
    foreach ($line in @(([string]$Body) -split "`r?`n")) {
        $clean = $line.Trim().TrimStart('#').Trim()
        if ($clean.StartsWith('- ')) { $clean = $clean.Substring(2).Trim() }
        if ($clean) { $notes.Add($clean) }
    }
    return $notes
}

function Convert-PlaylogVersion {
    param([string]$Text)
    $parts = New-Object System.Collections.Generic.List[int]
    foreach ($piece in @(([string]$Text) -split '\.')) {
        if ($piece -eq '') { return $null }
        $number = 0
        if (-not [int]::TryParse($piece, [ref]$number)) { return $null }
        $parts.Add($number)
    }
    if ($parts.Count -eq 0) { return $null }
    return $parts
}

function Test-PlaylogNewer {
    param([string]$Latest, [string]$Current)
    if (-not $Latest -or $Latest -eq $Current) { return $false }
    $next = Convert-PlaylogVersion $Latest
    $have = Convert-PlaylogVersion $Current
    if (-not $next -or -not $have) { return $true }
    $count = [Math]::Max($next.Count, $have.Count)
    for ($i = 0; $i -lt $count; $i++) {
        $left = 0
        $right = 0
        if ($i -lt $next.Count) { $left = $next[$i] }
        if ($i -lt $have.Count) { $right = $have[$i] }
        if ($left -gt $right) { return $true }
        if ($left -lt $right) { return $false }
    }
    return $false
}

function Get-PlaylogReleaseArchive {
    param([string]$Tag)
    if (-not $Tag) { throw 'That release has no tag.' }
    return 'https://github.com/FieryPig22YT/PlayLog/archive/refs/tags/' + [Uri]::EscapeDataString($Tag) + '.zip'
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

function Get-PlaylogRemoteManifest {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    $request = [System.Net.HttpWebRequest]::Create($script:PlaylogReleaseUrl)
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
    $release = $text | ConvertFrom-Json
    $title = ''
    if ($release.name) { $title = [string]$release.name.Trim() }
    if (-not $title -and $release.tag_name) { $title = [string]$release.tag_name.Trim() }
    $tag = ''
    if ($release.tag_name) { $tag = [string]$release.tag_name.Trim() }
    return [pscustomobject]@{
        version = $title
        tag = $tag
        notes = (Get-PlaylogReleaseNotes ([string]$release.body))
    }
}

function Get-PlaylogLocalNotes {
    $notes = New-Object System.Collections.Generic.List[string]
    $path = Join-Path $script:Root 'version.json'
    if (-not (Test-Path -LiteralPath $path)) { return $notes }
    try {
        $manifest = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($line in @($manifest.notes)) {
            if ($line) { $notes.Add(([string]$line).Trim()) }
        }
    } catch {}
    return $notes
}

function Get-PlaylogUpdateInfo {
    $current = Get-PlaylogLocalVersion
    $latest = $current
    $notes = New-Object System.Collections.Generic.List[string]
    $available = $false
    $tag = ''
    try {
        $remote = Get-PlaylogRemoteManifest
        if ($remote -and $remote.version) {
            $latest = [string]$remote.version
            $notes = $remote.notes
            if ($remote.tag) { $tag = [string]$remote.tag }
            $available = Test-PlaylogNewer $latest $current
        }
    } catch {}
    return [pscustomobject]@{
        current = $current
        latest = $latest
        available = $available
        notes = $notes
        changes = (Get-PlaylogLocalNotes)
        tag = $tag
    }
}

function Start-PlaylogSelfUpdate {
    $info = Get-PlaylogUpdateInfo
    if (-not $info.available) { throw 'Playlog is already up to date.' }
    $zip = Join-Path $env:TEMP 'playlog-update.zip'
    $unpack = Join-Path $env:TEMP 'playlog-update-unpack'
    if (Test-Path -LiteralPath $unpack) { Remove-Item -LiteralPath $unpack -Recurse -Force }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    $request = [System.Net.HttpWebRequest]::Create((Get-PlaylogReleaseArchive $info.tag))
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
    $stampPath = Join-Path $env:TEMP 'playlog-update-release.json'
    @{
        version = [string]$info.latest
        notes = @($info.notes)
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $stampPath -Encoding UTF8
    $runner = Join-Path $env:TEMP 'playlog-apply-update.ps1'
    Copy-Item -LiteralPath (Join-Path $script:Root 'src\Apply-Update.ps1') -Destination $runner -Force
    $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$runner`" -Source `"$($source.FullName)`" -Dest `"$script:Root`""
    Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList $arg -WindowStyle Hidden | Out-Null
    $script:StopServer = $true
    return @{ ok = $true; version = [string]$info.latest }
}
