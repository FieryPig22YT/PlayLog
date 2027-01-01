$script:UiHidden = $true
$script:UiHiddenPosted = $false
$script:LastUiRequestAt = $null
$script:UiVisiblePostedAt = $null

function Test-PlaylogClientsWaiting {
    try {
        if ($script:HttpListener -and $script:HttpListener.Pending()) { return $true }
    } catch {}
    return $false
}

function Note-PlaylogUiRequest {
    param([string]$Path)
    if (-not $Path) { return }
    if ($Path -eq '/api/tray' -or $Path -eq '/api/ready' -or $Path -eq '/api/ui') { return }
    $script:LastUiRequestAt = Get-Date
    if (-not $script:UiHiddenPosted) { $script:UiHidden = $false }
}

function Set-PlaylogUiHidden {
    param([bool]$Hidden)
    $script:UiHiddenPosted = [bool]$Hidden
    $script:UiHidden = [bool]$Hidden
    if (-not $Hidden) {
        $script:UiVisiblePostedAt = Get-Date
        $script:LastUiRequestAt = Get-Date
    }
}

function Test-PlaylogUiHidden {
    if ($script:UiHiddenPosted) { return $true }
    if ($script:UiVisiblePostedAt) {
        try {
            if (((Get-Date) - [datetime]$script:UiVisiblePostedAt).TotalSeconds -lt 30) { return $false }
        } catch {}
    }
    if (-not $script:LastUiRequestAt) { return $true }
    try {
        # Snapshot polls are slower now. Treat a quiet page as hidden only after 20s.
        return (((Get-Date) - [datetime]$script:LastUiRequestAt).TotalSeconds -ge 25)
    } catch {
        return $true
    }
}

function Get-PlaylogAcceptWaitMs {
    try { if (Test-PlaylogUiHidden) { return 300 } } catch {}
    if ($script:ActiveGameId) { return 180 }
    return 120
}

function Wait-PlaylogAccept {
    param([int]$Milliseconds = 120)
    if ($Milliseconds -lt 40) { $Milliseconds = 40 }
    $listener = $script:HttpListener
    if ($listener) {
        try {
            $socket = $listener.Server
            if ($socket) {
                # Wake as soon as a page request arrives. Idle waits no longer spin every 25 ms.
                [void]$socket.Poll(($Milliseconds * 1000), [System.Net.Sockets.SelectMode]::SelectRead)
                return
            }
        } catch {}
    }
    Start-Sleep -Milliseconds $Milliseconds
}

function Drain-PlaylogClients {
    param([int]$Limit = 8)
    # Cover search and downloads used to own the only tracker thread, so Settings
    # Fix duplicates sat in the accept queue until the lookup finished.
    if ($script:DrainingClients) { return 0 }
    if (-not $script:HttpListener) { return 0 }
    $script:DrainingClients = $true
    $handled = 0
    try {
        while ($script:HttpListener.Pending() -and $handled -lt $Limit) {
            $client = $script:HttpListener.AcceptTcpClient()
            try { Handle-Client $client } catch {
                Write-Host ("Request error: " + $_.Exception.Message)
            } finally {
                try { $client.Close() } catch {}
            }
            $handled++
        }
    } catch {}
    finally { $script:DrainingClients = $false }
    return $handled
}

function Test-PlaylogReady {
    param([int]$Port = 48123)
    try {
        $response = Invoke-WebRequest -Uri ("http://127.0.0.1:$Port/api/ready") -UseBasicParsing -TimeoutSec 2
        return ([int]$response.StatusCode -eq 200)
    } catch {
        return $false
    }
}

function Start-PlaylogServer {
    param(
        [int]$Port = 48123,
        [switch]$Silent,
        $Listener
    )

    $listener = $Listener
    $script:HttpListener = $listener
    if (-not $listener) {
        $listener = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback, $Port)
        try {
            $listener.Start()
            $script:HttpListener = $listener
        } catch {
            if (Test-PlaylogReady -Port $Port) { return }
            Write-Host "Port $Port is already in use. Close the other Playlog window and try again."
            return
        }
    }

    $url = "http://127.0.0.1:$Port/"
    if (-not $Silent) {
        Write-Host ""
        Write-Host "Playlog is running at $url"
        Write-Host "Tracking stays on while this window is open. Close it to stop."
        Write-Host ""
    } else {
        Write-Host "Playlog tracker ready at $url"
    }

    try { Start-PlaylogUpdateLookup (Get-PlaylogLocalVersion) } catch {}

    while (-not $script:StopServer) {
        try { Complete-PlaylogUpdateLookup } catch {}
        try { Flush-StoreIfDue } catch {}
        $handled = 0
        # Drain pending clients before any background work so polls never queue behind covers/Epic.
        $handled = Drain-PlaylogClients -Limit 32
        if ($handled -eq 0) {
            # Detect a running game before launcher walks, cover HTTP, or warmup disk scans.
            Update-TrackingIfDue
            try { Step-PlaylogBackgroundWork } catch {}
            if (-not $listener.Pending()) { Wait-PlaylogAccept -Milliseconds (Get-PlaylogAcceptWaitMs) }
        }
    }
    try { Flush-StoreIfDue -Force } catch {}
    try { Clear-DiscordPresence } catch { try { Close-DiscordPipe } catch {} }
    $listener.Stop()
}

function Handle-Client {
    param($Client)
    $Client.NoDelay = $true
    $stream = $Client.GetStream()
    $stream.ReadTimeout = 20000
    $stream.WriteTimeout = 20000
    $request = Read-HttpRequest $stream
    if (-not $request) { return }
    try { Note-PlaylogUiRequest ([string]$request.Path) } catch {}
    try {
        Invoke-Route $stream $request
    } catch {
        Send-Json $stream 500 @{ error = $_.Exception.Message }
    }
}

function Read-HttpRequest {
    param($Stream)
    # Buffered read — byte-at-a-time headers made every loopback poll pay thousands of syscalls.
    $buffer = New-Object byte[] 8192
    $chunks = New-Object System.Collections.Generic.List[byte]
    $headerEnd = -1
    while ($chunks.Count -lt 65536) {
        $read = $Stream.Read($buffer, 0, $buffer.Length)
        if ($read -le 0) { break }
        for ($i = 0; $i -lt $read; $i++) { [void]$chunks.Add($buffer[$i]) }
        $count = $chunks.Count
        $start = [Math]::Max(0, $count - $read - 3)
        for ($i = $start; $i -le $count - 4; $i++) {
            if ($chunks[$i] -eq 13 -and $chunks[$i + 1] -eq 10 -and $chunks[$i + 2] -eq 13 -and $chunks[$i + 3] -eq 10) {
                $headerEnd = $i + 4
                break
            }
        }
        if ($headerEnd -ge 0) { break }
    }
    if ($chunks.Count -eq 0 -or $headerEnd -lt 0) { return $null }
    $all = $chunks.ToArray()
    $headText = [System.Text.Encoding]::ASCII.GetString($all, 0, $headerEnd)
    $blocks = $headText -split "`r`n`r`n", 2
    $lines = $blocks[0] -split "`r`n"
    $first = $lines[0].Split(' ')
    if ($first.Count -lt 2) { return $null }
    $target = $first[1]
    $path = $target
    $queryText = ''
    $qIndex = $target.IndexOf('?')
    if ($qIndex -ge 0) {
        $path = $target.Substring(0, $qIndex)
        $queryText = $target.Substring($qIndex + 1)
    }
    $headers = @{}
    foreach ($line in $lines | Select-Object -Skip 1) {
        $splitAt = $line.IndexOf(':')
        if ($splitAt -gt 0) {
            $headers[$line.Substring(0, $splitAt).Trim().ToLowerInvariant()] = $line.Substring($splitAt + 1).Trim()
        }
    }
    $length = 0
    if ($headers.ContainsKey('content-length')) { $length = [int]$headers['content-length'] }
    if ($length -gt 12000000) { throw 'Request is too large.' }
    $bodyBytes = New-Object byte[] 0
    if ($length -gt 0) {
        $bodyBytes = New-Object byte[] $length
        $have = $all.Length - $headerEnd
        if ($have -gt 0) {
            $copy = [Math]::Min($have, $length)
            [Array]::Copy($all, $headerEnd, $bodyBytes, 0, $copy)
            $offset = $copy
        } else {
            $offset = 0
        }
        while ($offset -lt $length) {
            $read = $Stream.Read($bodyBytes, $offset, $length - $offset)
            if ($read -le 0) { break }
            $offset += $read
        }
    }
    $body = $null
    if ($bodyBytes.Length -gt 0) {
        $text = [System.Text.Encoding]::UTF8.GetString($bodyBytes)
        if ($text.Trim()) { $body = $text | ConvertFrom-Json }
    }
    return [pscustomobject]@{
        Method = $first[0].ToUpperInvariant()
        Path = [System.Uri]::UnescapeDataString($path)
        Query = (Parse-Query $queryText)
        Headers = $headers
        Body = $body
    }
}

function Parse-Query {
    param([string]$Text)
    $map = @{}
    if (-not $Text) { return $map }
    foreach ($pair in $Text.Split('&')) {
        if (-not $pair) { continue }
        $parts = $pair.Split('=')
        $key = [System.Net.WebUtility]::UrlDecode($parts[0])
        $value = ''
        if ($parts.Length -gt 1) {
            $value = [System.Net.WebUtility]::UrlDecode(($parts[1..($parts.Length - 1)] -join '='))
        }
        $map[$key] = $value
    }
    return $map
}

function Send-Bytes {
    param($Stream, [int]$Status, [string]$ContentType, [byte[]]$Bytes, [string]$CacheControl = 'no-cache', [string]$Extra = '')
    $text = @{
        200 = 'OK'
        304 = 'Not Modified'
        400 = 'Bad Request'
        404 = 'Not Found'
        405 = 'Method Not Allowed'
        500 = 'Internal Server Error'
    }[[int]$Status]
    if (-not $text) { $text = 'OK' }
    if (-not $CacheControl) { $CacheControl = 'no-cache' }
    if ($null -eq $Bytes) { $Bytes = New-Object byte[] 0 }
    $head = "HTTP/1.1 $Status $text`r`nContent-Type: $ContentType`r`nContent-Length: $($Bytes.Length)`r`nConnection: close`r`nCache-Control: $CacheControl`r`n$Extra`r`n"
    $headBytes = [System.Text.Encoding]::ASCII.GetBytes($head)
    $Stream.Write($headBytes, 0, $headBytes.Length)
    if ($Bytes.Length -gt 0) { $Stream.Write($Bytes, 0, $Bytes.Length) }
    $Stream.Flush()
}

function Get-PlaylogOnlineSessionPath {
    $dir = $script:DataDir
    if (-not $dir) { $dir = Join-Path $script:Root 'data' }
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    return Join-Path $dir 'online-session.json'
}

function Read-PlaylogOnlineSession {
    $path = Get-PlaylogOnlineSessionPath
    $token = ''
    $autoSignIn = $true
    if (Test-Path -LiteralPath $path) {
        try {
            $raw = Get-Content -LiteralPath $path -Raw -Encoding UTF8
            if ($raw) {
                $saved = $raw | ConvertFrom-Json
                if ($saved -and $saved.token) { $token = [string]$saved.token }
                if ($saved -and $null -ne $saved.autoSignIn) { $autoSignIn = [bool]$saved.autoSignIn }
            }
        } catch {
            $token = ''
        }
    }
    if ($token.Length -gt 4096) { $token = '' }
    return @{ token = $token; autoSignIn = $autoSignIn }
}

function Write-PlaylogOnlineSession {
    param($Body)
    $current = Read-PlaylogOnlineSession
    $token = [string]$current.token
    $autoSignIn = [bool]$current.autoSignIn
    if ($Body) {
        if ($null -ne $Body.token) { $token = [string]$Body.token }
        if ($null -ne $Body.autoSignIn) { $autoSignIn = [bool]$Body.autoSignIn }
    }
    $token = $token.Trim()
    if ($token.Length -gt 4096 -or $token -match '[\r\n]') { throw 'Session token is not valid.' }
    $path = Get-PlaylogOnlineSessionPath
    $payload = @{ token = $token; autoSignIn = $autoSignIn } | ConvertTo-Json -Compress
    $tmp = $path + '.tmp'
    [System.IO.File]::WriteAllText($tmp, $payload)
    Move-Item -LiteralPath $tmp -Destination $path -Force
    return @{ token = $token; autoSignIn = $autoSignIn }
}

function Reset-PlaylogNetworkMisses {
    # Lookups that failed offline were stored as misses or used up their retries. Let them run again.
    $script:NetworkUpAt = $null
    $script:CoverRetry = @{}
    $script:CoverQuickTried = @{}
    $script:CoverReachCache = @{}
    $script:CoverFillFullPass = $false
    $script:NeedsCoverFill = $true
    foreach ($key in @($script:SteamApiCache.Keys)) {
        if ($null -eq $script:SteamApiCache[$key]) { $script:SteamApiCache.Remove($key) }
    }
    $script:EpicPlaytimeCacheAt = [datetime]::MinValue
    $script:NeedsEpicSync = $true
    if (-not $script:UpdateCacheOk) {
        $script:UpdateCache = $null
        $script:UpdateCacheAt = $null
    }
}

function Send-Json {
    param($Stream, [int]$Status, $Object)
    $json = $Object | ConvertTo-Json -Depth 12 -Compress
    if (-not $json) { $json = '{}' }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    Send-Bytes $Stream $Status 'application/json; charset=utf-8' $bytes
}

function Get-SnapshotETag {
    $active = ''
    if ($script:ActiveGameId) { $active = [string]$script:ActiveGameId }
    $disc = '0'
    if ($script:DiscordConnected) { $disc = '1' }
    $detail = ''
    try { $detail = [string](Get-ActiveGameDetailText) } catch { $detail = '' }
    $rev = 0
    if ($script:StoreRevision) { $rev = [int]$script:StoreRevision }
    # Open-session seconds are advanced in the UI; ETag ignores them so quiet/live polls can 304.
    $closedKey = [string]$script:ClosedProcessKey
    $closedHash = ''
    if ($closedKey) {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            $closedHash = ([BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($closedKey)))).Replace('-', '')
        } finally { $sha.Dispose() }
    }
    $key = "$rev|$active|$disc|$detail|$closedHash"
    return [pscustomobject]@{ Key = $key; ETag = ('"' + $key.Replace('|', '.') + '"') }
}

function Send-Snapshot {
    param($Stream, [int]$Status = 200, $Extra, $Request)
    $script:ServedSnapshot = $true
    if (-not $script:SnapshotServedAt) { $script:SnapshotServedAt = Get-Date }
    if ($Extra) {
        $snap = Get-SnapshotObject
        foreach ($key in @($Extra.Keys)) { $snap[$key] = $Extra[$key] }
        Send-Json $Stream $Status $snap
        return
    }
    $meta = Get-SnapshotETag
    $key = [string]$meta.Key
    $etag = [string]$meta.ETag
    $clientTag = ''
    if ($Request -and $Request.Headers -and $Request.Headers.ContainsKey('if-none-match')) {
        $clientTag = [string]$Request.Headers['if-none-match']
    }
    if ($clientTag -and $clientTag -eq $etag -and $script:SnapshotKey -eq $key -and $script:SnapshotBytes) {
        Send-Bytes $Stream 304 'application/json; charset=utf-8' (New-Object byte[] 0) 'no-cache' "ETag: $etag`r`n"
        return
    }
    if ($script:SnapshotKey -ne $key -or -not $script:SnapshotBytes) {
        $json = (Get-SnapshotObject) | ConvertTo-Json -Depth 12 -Compress
        if (-not $json) { $json = '{}' }
        $script:SnapshotBytes = [System.Text.Encoding]::UTF8.GetBytes($json)
        $script:SnapshotKey = $key
    }
    Send-Bytes $Stream $Status 'application/json; charset=utf-8' $script:SnapshotBytes 'no-cache' "ETag: $etag`r`n"
}

function Convert-LegalMarkdown {
    param([string]$Markdown)
    $html = New-Object System.Text.StringBuilder
    $list = $false
    foreach ($raw in @($Markdown -split "`n")) {
        $line = $raw.TrimEnd()
        if (-not $line.Trim()) {
            if ($list) { [void]$html.AppendLine('</ul>'); $list = $false }
            continue
        }
        $encoded = [System.Net.WebUtility]::HtmlEncode($line)
        if ($line.StartsWith('# ')) {
            if ($list) { [void]$html.AppendLine('</ul>'); $list = $false }
            [void]$html.AppendLine('<h1>' + [System.Net.WebUtility]::HtmlEncode($line.Substring(2)) + '</h1>')
            continue
        }
        if ($line.StartsWith('## ')) {
            if ($list) { [void]$html.AppendLine('</ul>'); $list = $false }
            [void]$html.AppendLine('<h2>' + [System.Net.WebUtility]::HtmlEncode($line.Substring(3)) + '</h2>')
            continue
        }
        if ($line.StartsWith('- ')) {
            if (-not $list) { [void]$html.AppendLine('<ul>'); $list = $true }
            [void]$html.AppendLine('<li>' + [System.Net.WebUtility]::HtmlEncode($line.Substring(2)) + '</li>')
            continue
        }
        if ($list) { [void]$html.AppendLine('</ul>'); $list = $false }
        [void]$html.AppendLine('<p>' + $encoded + '</p>')
    }
    if ($list) { [void]$html.AppendLine('</ul>') }
    return $html.ToString()
}

function Send-LegalPage {
    param($Stream, [string]$Path)
    $name = 'privacy'
    if ($Path -match '^/legal/([a-z-]+)') { $name = $Matches[1] }
    $allowed = @{
        privacy = 'privacy.md'
        terms = 'terms.md'
        licenses = 'licenses.md'
        data = 'data.md'
        deletion = 'deletion.md'
        gaps = 'remaining-gaps.md'
    }
    if (-not $allowed.ContainsKey($name)) {
        Send-Json $Stream 404 @{ error = 'Not found' }
        return
    }
    $file = Join-Path (Join-Path $script:Root 'legal') $allowed[$name]
    if (-not (Test-Path -LiteralPath $file)) {
        Send-Json $Stream 404 @{ error = 'Not found' }
        return
    }
    $markdown = Get-Content -LiteralPath $file -Raw -Encoding UTF8
    $body = Convert-LegalMarkdown $markdown
    $page = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<title>Playlog</title>
<style>
body { margin: 0; background: #0b0f14; color: #e8eef5; font: 16px/1.5 Segoe UI, sans-serif; }
main { max-width: 760px; margin: 0 auto; padding: 32px 20px 64px; }
a { color: #8fd3ff; }
nav { display: flex; flex-wrap: wrap; gap: 12px; margin-bottom: 24px; }
</style>
</head>
<body>
<main>
<nav>
<a href="/">Back to Playlog</a>
<a href="/legal/privacy">Privacy</a>
<a href="/legal/terms">Terms</a>
<a href="/legal/licenses">Licenses</a>
<a href="/legal/data">Data handling</a>
<a href="/legal/deletion">Account deletion</a>
</nav>
$body
</main>
</body>
</html>
"@
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($page)
    Send-Bytes $Stream 200 'text/html; charset=utf-8' $bytes 'no-cache'
}

function Get-WebFileCacheLimit {
    return 24MB
}

function Remove-WebFileCacheEntry {
    param([string]$Path)
    if (-not $script:WebFileCache -or -not $script:WebFileCache.ContainsKey($Path)) { return }
    $old = $script:WebFileCache[$Path]
    $script:WebFileCache.Remove($Path)
    if ($old -and $old.Bytes) {
        $script:WebFileCacheBytes = [Math]::Max(0, [int64]$script:WebFileCacheBytes - [int64]$old.Bytes.Length)
    }
    if ($script:WebFileCacheOrder) { [void]$script:WebFileCacheOrder.Remove($Path) }
}

function Trim-WebFileCache {
    $limit = Get-WebFileCacheLimit
    while ($script:WebFileCacheBytes -gt $limit -and $script:WebFileCacheOrder -and $script:WebFileCacheOrder.Count -gt 0) {
        $oldest = [string]$script:WebFileCacheOrder[0]
        Remove-WebFileCacheEntry $oldest
    }
}

function Send-File {
    param($Stream, [string]$Path, [string]$ContentType, [string]$CacheControl = 'no-cache')
    if (-not (Test-Path -LiteralPath $Path)) {
        Send-Json $Stream 404 @{ error = 'Not found' }
        return
    }
    if (-not $script:WebFileCache) { $script:WebFileCache = @{} }
    if (-not $script:WebFileCacheOrder) { $script:WebFileCacheOrder = New-Object System.Collections.ArrayList }
    if ($null -eq $script:WebFileCacheBytes) { $script:WebFileCacheBytes = [int64]0 }
    $stamp = 0L
    $modified = ''
    try {
        $written = [System.IO.File]::GetLastWriteTimeUtc($Path)
        $stamp = [int64]$written.Ticks
        $modified = $written.ToString('r')
    } catch {
        $stamp = 0L
        $modified = ''
    }
    $entry = $null
    if ($script:WebFileCache.ContainsKey($Path)) { $entry = $script:WebFileCache[$Path] }
    if ($entry -and [int64]$entry.Stamp -eq $stamp) {
        [void]$script:WebFileCacheOrder.Remove($Path)
        [void]$script:WebFileCacheOrder.Add($Path)
    } else {
        if ($entry) { Remove-WebFileCacheEntry $Path }
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        $entry = @{ Stamp = $stamp; Bytes = $bytes; Modified = $modified }
        if ($bytes.Length -le 4MB) {
            $script:WebFileCache[$Path] = $entry
            [void]$script:WebFileCacheOrder.Add($Path)
            $script:WebFileCacheBytes = [int64]$script:WebFileCacheBytes + [int64]$bytes.Length
            Trim-WebFileCache
        }
    }
    $extra = ''
    if ($CacheControl -and $CacheControl -ne 'no-cache' -and $entry.Modified) {
        $extra = "Last-Modified: $($entry.Modified)`r`n"
    }
    Send-Bytes $Stream 200 $ContentType $entry.Bytes $CacheControl $extra
}

function Get-ContentType {
    param([string]$Path)
    switch ([System.IO.Path]::GetExtension($Path).ToLowerInvariant()) {
        '.html' { return 'text/html; charset=utf-8' }
        '.css' { return 'text/css; charset=utf-8' }
        '.js' { return 'text/javascript; charset=utf-8' }
        '.svg' { return 'image/svg+xml' }
        '.json' { return 'application/json; charset=utf-8' }
        '.png' { return 'image/png' }
        '.jpg' { return 'image/jpeg' }
        '.jpeg' { return 'image/jpeg' }
        '.webp' { return 'image/webp' }
        '.gif' { return 'image/gif' }
        default { return 'application/octet-stream' }
    }
}

function Test-Inside {
    param([string]$Root, [string]$Path)
    $sep = [string][System.IO.Path]::DirectorySeparatorChar
    $fullRoot = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $fullPath = [System.IO.Path]::GetFullPath($Path)
    return $fullPath.StartsWith($fullRoot + $sep, [System.StringComparison]::OrdinalIgnoreCase) -or ($fullPath -ieq $fullRoot)
}

function Invoke-Route {
    param($Stream, $Request)
    $method = $Request.Method
    $path = $Request.Path
    if ($path.Contains('..')) {
        Send-Json $Stream 400 @{ error = 'Bad path' }
        return
    }

    if ($path -eq '/' -or $path -eq '') {
        Send-File $Stream (Join-Path (Join-Path $script:Root 'web') 'index.html') 'text/html; charset=utf-8'
        return
    }
    if ($path -eq '/legal' -or $path.StartsWith('/legal/')) {
        Send-LegalPage $Stream $path
        return
    }
    if ($path -eq '/app.js' -or $path -eq '/i18n.js' -or $path -eq '/styles.css' -or $path -eq '/favicon.svg' -or $path -eq '/logo.svg' -or $path -eq '/icon.png' -or $path -eq '/logo.png' -or $path -eq '/avatar-default.svg') {
        $file = Join-Path (Join-Path $script:Root 'web') ($path.TrimStart('/'))
        Send-File $Stream $file (Get-ContentType $file)
        return
    }
    if ($path.StartsWith('/covers/')) {
        $name = [System.IO.Path]::GetFileName($path)
        $file = Join-Path (Join-Path $script:DataDir 'covers') $name
        if (-not (Test-Inside (Join-Path $script:DataDir 'covers') $file)) {
            Send-Json $Stream 400 @{ error = 'Bad path' }
            return
        }
        # Filenames are stable; snapshot URLs add ?v=mtime so replacements bust cache.
        Send-File $Stream $file (Get-ContentType $file) 'private, max-age=31536000, immutable'
        return
    }

    if (-not $path.StartsWith('/api/')) {
        Send-Json $Stream 404 @{ error = 'Not found' }
        return
    }

    # Lightweight session data for the tray, including while the window is closed.
    if ($method -eq 'GET' -and $path -eq '/api/tray') {
        Send-Json $Stream 200 (Get-PlaylogTrayStatus)
        return
    }

    # Tiny ready probe for the WinForms host — must stay cheaper than snapshot / index.html.
    if ($method -eq 'GET' -and $path -eq '/api/ready') {
        Send-Json $Stream 200 @{ ok = $true; ready = $true }
        return
    }

    if ($method -eq 'POST' -and $path -eq '/api/ui') {
        $hidden = $true
        try {
            if ($Request.Body -and $null -ne $Request.Body.hidden) { $hidden = [bool]$Request.Body.hidden }
        } catch { $hidden = $true }
        Set-PlaylogUiHidden $hidden
        Send-Json $Stream 200 @{ ok = $true; hidden = [bool](Test-PlaylogUiHidden) }
        return
    }

    # Loopback-only copy of the Online session. WebView local storage is not enough:
    # a fallback profile or a wiped browser store would otherwise sign the user out.
    if ($method -eq 'GET' -and $path -eq '/api/online/session') {
        Send-Json $Stream 200 (Read-PlaylogOnlineSession)
        return
    }
    if ($method -eq 'PUT' -and $path -eq '/api/online/session') {
        Send-Json $Stream 200 (Write-PlaylogOnlineSession $Request.Body)
        return
    }
    if ($method -eq 'DELETE' -and $path -eq '/api/online/session') {
        Send-Json $Stream 200 (Write-PlaylogOnlineSession @{ token = '' })
        return
    }

    if ($method -eq 'GET' -and $path -eq '/api/steam/friends') {
        Send-Json $Stream 200 (Get-PlaylogSteamFriends)
        return
    }
    if ($method -eq 'GET' -and $path -eq '/api/snapshot') { Send-Snapshot $Stream -Request $Request; return }
    if ($method -eq 'GET' -and $path -eq '/api/changes') {
        Send-Json $Stream 200 @{ version = (Get-PlaylogLocalVersion); notes = (Get-PlaylogLocalNotes) }
        return
    }
    if ($method -eq 'GET' -and $path -eq '/api/update') {
        $forceUpdate = $false
        if ($Request.Query -and $Request.Query.ContainsKey('force')) {
            $rawForce = [string]$Request.Query['force']
            if ($rawForce -and $rawForce -ne '0' -and $rawForce.ToLowerInvariant() -ne 'false') {
                $forceUpdate = $true
            }
        }
        if ($forceUpdate) {
            Send-Json $Stream 200 (Request-PlaylogUpdate -Force)
        } else {
            Send-Json $Stream 200 (Request-PlaylogUpdate)
        }
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/update') {
        $result = Start-PlaylogSelfUpdate
        Send-Json $Stream 200 $result
        return
    }
    if ($method -eq 'GET' -and $path -eq '/api/search') {
        $query = ''
        if ($Request.Query.ContainsKey('q')) { $query = [string]$Request.Query['q'] }
        Send-Json $Stream 200 (Search-Playlog $query)
        return
    }
    if ($method -eq 'GET' -and $path -eq '/api/processes') {
        Send-Json $Stream 200 (Get-ProcessSuggestions)
        return
    }
    if ($method -eq 'GET' -and $path -eq '/api/export') {
        $json = $script:Store | ConvertTo-Json -Depth 12
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
        Send-Bytes $Stream 200 'application/json; charset=utf-8' $bytes 'no-cache' "Content-Disposition: attachment; filename=`"playlog-backup.json`"`r`n"
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/scan') {
        Send-Json $Stream 200 (Get-ScanPayload)
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/import') {
        $added = 0
        $skipped = 0
        $items = @()
        if ($Request.Body -and $Request.Body.games) { $items = @($Request.Body.games) }
        foreach ($item in $items) {
            if (Test-Dismissed $item) { $skipped++; continue }
            $existing = Find-GameInLibrary $item
            $status = ''
            if ($item.status) { $status = [string]$item.status }
            New-GameFromCandidate $item $status | Out-Null
            if ($existing) { $skipped++ } else { $added++ }
        }
        try { [void](Repair-LibraryDuplicates) } catch {}
        # Match launcher totals before any local session can start on the new games.
        try { Sync-LauncherPlaytime | Out-Null } catch {}
        if ($added -gt 0) {
            # Budget a few quick covers now; finish the rest in background slices.
            $script:NeedsCoverFill = $true
        }
        Save-Store
        Send-Snapshot $Stream 200 @{ added = $added; skipped = $skipped }
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/games/missing') {
        $added = [int](Add-MissingInstalledGames)
        try { [void](Repair-LibraryDuplicates) } catch {}
        # Match launcher totals before any local session can start on the new games.
        try { Sync-LauncherPlaytime | Out-Null } catch {}
        if ($added -gt 0) {
            $script:NeedsCoverFill = $true
        }
        Save-Store
        Send-Snapshot $Stream 200 @{ added = $added }
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/identify') {
        $exe = ''
        if ($Request.Body -and $Request.Body.exePath) { $exe = [string]$Request.Body.exePath }
        Send-Json $Stream 200 (Identify-Executable $exe)
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/browse') {
        $type = 'exe'
        if ($Request.Body -and $Request.Body.type) { $type = [string]$Request.Body.type }
        if ($type -eq 'folder') {
            $picked = Show-PickDialog 'folder' '' 'Select the game folder'
        } elseif ($type -eq 'image') {
            $picked = Show-PickDialog 'file' 'Images (*.png;*.jpg;*.jpeg;*.webp;*.gif)|*.png;*.jpg;*.jpeg;*.webp;*.gif' 'Select cover art'
        } else {
            $picked = Show-PickDialog 'file' 'Games (*.exe;*.lnk)|*.exe;*.lnk' 'Select the game executable'
        }
        Send-Json $Stream 200 @{ path = $picked }
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/open-data') {
        Start-Process explorer.exe $script:DataDir
        Send-Json $Stream 200 @{ ok = $true }
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/ignore') {
        $name = ''
        if ($Request.Body -and $Request.Body.name) { $name = ([string]$Request.Body.name).ToLowerInvariant() }
        if ($name -and -not @($script:Store.settings.ignored).Contains($name)) {
            [void]$script:Store.settings.ignored.Add($name)
            Save-Store
        }
        Send-Json $Stream 200 (Get-ProcessSuggestions)
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/theme') {
        $name = 'ink'
        if ($Request.Body -and $Request.Body.theme) { $name = [string]$Request.Body.theme }
        $allowedThemes = @('ink', 'midnight', 'ember', 'harbor', 'dusk', 'paper', 'arcade', 'crimson', 'gold', 'void', 'mythic', 'glacier', 'sakura', 'crown', 'aurora', 'forge', 'shift', 'tide', 'chrome', 'platinum')
        if ($allowedThemes -notcontains $name) { $name = 'ink' }
        $script:Store.settings.theme = $name
        Save-Store
        Send-Snapshot $Stream
        return
    }
    if ($path -match '^/api/trackers/(goals|missions|achievements|records|counters)$' -and $method -eq 'POST') {
        Add-Tracker $Matches[1] $Request.Body | Out-Null
        Save-Store
        Send-Snapshot $Stream
        return
    }
    if ($path -match '^/api/trackers/(goals|missions|achievements|records|counters)/([^/]+)$' -and $method -eq 'PATCH') {
        Update-Tracker $Matches[1] ([System.Uri]::UnescapeDataString($Matches[2])) $Request.Body
        Save-Store
        Send-Snapshot $Stream
        return
    }
    if ($path -match '^/api/trackers/(goals|missions|achievements|records|counters)/([^/]+)$' -and $method -eq 'DELETE') {
        Remove-Tracker $Matches[1] ([System.Uri]::UnescapeDataString($Matches[2])) | Out-Null
        Save-Store
        Send-Snapshot $Stream
        return
    }
    if ($method -eq 'GET' -and $path -eq '/api/covers/search') {
        $query = ''
        if ($Request.Query -and $Request.Query['q']) { $query = [string]$Request.Query['q'] }
        $platform = ''
        if ($Request.Query -and $Request.Query['platform']) { $platform = [string]$Request.Query['platform'] }
        if (-not $platform -and $Request.Query -and $Request.Query['id']) {
            $game = Find-Game ([string]$Request.Query['id'])
            if ($game -and $game.platform) { $platform = [string]$game.platform }
            if (-not $query -and $game -and $game.name) { $query = [string]$game.name }
        }
        $hits = New-Object System.Collections.Generic.List[object]
        foreach ($hit in (Search-GameCovers $query $platform)) {
            if ($hit -and $hit.name -and $hit.image) { [void]$hits.Add($hit) }
        }
        if ($hits.Count -eq 0) {
            Send-Json $Stream 200 ([pscustomobject]@{ matches = @() })
        } else {
            Send-Json $Stream 200 @{ matches = $hits.ToArray() }
        }
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/covers/fill') {
        $script:CoverQuickTried = @{}
        $script:CoverMissCache = @{}
        $script:CoverRetry = @{}
        $script:CoverSearchCache = @{}
        # Manual fill retries timeouts and titles that previously found no art.
        foreach ($game in @($script:Store.games)) {
            if (Test-GameCoverReady $game) { continue }
            if (Get-GameCoverFlag $game 'coverSkip') {
                Set-GameCoverFlag $game 'coverSkip' $false
            }
        }
        $script:CoverFlagsSynced = $true
        $result = Fill-MissingCovers -Limit 12 -BudgetMs 8000
        try {
            $left = 0
            $waiting = 0
            if ($result) { $left = [int]$result.remaining }
            if ($result) { $waiting = [int]$result.waiting }
            if ($left -gt 0 -or $waiting -gt 0) {
                $script:NeedsCoverFill = $true
                $script:CoverFillFullPass = $true
            } else {
                $script:NeedsCoverFill = $false
                $script:CoverFillFullPass = $false
            }
        } catch {}
        Send-Snapshot $Stream 200 $result
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/discord') {
        $enabled = $false
        if ($Request.Body -and $null -ne $Request.Body.enabled) { $enabled = [bool]$Request.Body.enabled }
        Set-NoteProperty $script:Store.settings 'discordClientId' '1575226910777147563'
        Set-NoteProperty $script:Store.settings 'discordEnabled' $enabled
        Save-Store
        if (-not $enabled) {
            try { Clear-DiscordPresence } catch { Close-DiscordPipe }
        } else {
            Close-DiscordPipe
        }
        $script:DiscordShownId = ''
        $script:DiscordRetry = [datetime]::MinValue
        Send-Snapshot $Stream
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/network/restored') {
        Reset-PlaylogNetworkMisses
        Send-Json $Stream 200 @{ ok = $true }
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/restart') {
        $runner = Join-Path $env:TEMP 'playlog-restart.ps1'
        Copy-Item -LiteralPath (Join-Path $script:Root 'src\Restart-Playlog.ps1') -Destination $runner -Force
        $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$runner`" -Dest `"$script:Root`""
        Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList $arg -WindowStyle Hidden | Out-Null
        $script:StopServer = $true
        Send-Json $Stream 200 @{ ok = $true }
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/shutdown') {
        $changed = Close-OpenSessions $null (Get-Date)
        if ($changed) {
            foreach ($game in @($script:Store.games)) { Update-GameTotals ([string]$game.id) }
            Save-Store
        } else {
            try { Flush-StoreIfDue -Force } catch {}
        }
        $script:StopServer = $true
        Send-Json $Stream 200 @{ ok = $true }
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/library/sync-revision') {
        $revision = ''
        if ($Request.Body -and $Request.Body.libraryPushRevision) {
            $revision = [string]$Request.Body.libraryPushRevision
        }
        if ($revision) {
            Set-LibraryPushRevision $revision
            Save-Store
        }
        Send-Snapshot $Stream
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/startup') {
        $enabled = $true
        if ($Request.Body -and $null -ne $Request.Body.enabled) { $enabled = [bool]$Request.Body.enabled }
        Set-NoteProperty $script:Store.settings 'launchAtLogin' $enabled
        Save-Store
        Send-Json $Stream 200 @{ enabled = [bool]$script:Store.settings.launchAtLogin }
        return
    }
    if ($method -eq 'GET' -and $path -match '^/api/games/([^/]+)/info$') {
        $game = Find-Game ([System.Uri]::UnescapeDataString($Matches[1]))
        if (-not $game) { Send-Json $Stream 404 @{ error = 'Not found' }; return }
        $info = Get-SteamGameInfo ([string]$game.appId)
        $info.gameId = [string]$game.id
        Send-Json $Stream 200 $info
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/restore') {
        $result = Restore-Backup $Request.Body
        Save-Store
        Send-Snapshot $Stream 200 $result
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/library/dedupe') {
        $result = @{ merged = 0; removed = 0; remaining = 0 }
        try {
            $repair = Repair-LibraryDuplicates
            if ($repair) {
                $result.merged = [int]$repair.merged
                $result.removed = [int]$repair.removed
                $result.remaining = [int]$repair.remaining
            }
            Save-Store
        } catch {
            try { $result.remaining = [int](Measure-LibraryDuplicateCount) } catch { $result.remaining = 0 }
            Send-Json $Stream 500 @{
                error = ('Could not fix duplicates: ' + $_.Exception.Message)
                merged = [int]$result.merged
                removed = [int]$result.removed
                remaining = [int]$result.remaining
            }
            return
        }
        Send-Snapshot $Stream 200 @{
            merged = [int]$result.merged
            removed = [int]$result.removed
            remaining = [int]$result.remaining
        }
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/library/clear') {
        $result = Clear-Library
        Save-Store
        Send-Snapshot $Stream 200 @{
            clearedGames = [int]$result.clearedGames
            clearedSessions = [int]$result.clearedSessions
        }
        return
    }
    if ($method -eq 'GET' -and $path -eq '/api/library/duplicates') {
        Send-Json $Stream 200 @{ remaining = [int](Measure-LibraryDuplicateCount) }
        return
    }
    if ($method -eq 'POST' -and $path -match '^/api/launch/([^/]+)$') {
        Launch-Game ([System.Uri]::UnescapeDataString($Matches[1]))
        Send-Json $Stream 200 @{ ok = $true }
        return
    }
    if ($path -match '^/api/games/([^/]+)/sessions$' -and $method -eq 'POST') {
        Add-ManualSession ([System.Uri]::UnescapeDataString($Matches[1])) $Request.Body
        Save-Store
        Send-Snapshot $Stream
        return
    }
    if ($path -match '^/api/games/([^/]+)$' -and $method -eq 'PATCH') {
        Update-GameFields ([System.Uri]::UnescapeDataString($Matches[1])) $Request.Body
        Save-Store
        Send-Snapshot $Stream
        return
    }
    if ($path -match '^/api/games/([^/]+)$' -and $method -eq 'DELETE') {
        $ok = Remove-GameById ([System.Uri]::UnescapeDataString($Matches[1]))
        if (-not $ok) { Send-Json $Stream 404 @{ error = 'Game not found' }; return }
        Save-Store
        Send-Snapshot $Stream
        return
    }
    if ($path -match '^/api/sessions/([^/]+)$' -and $method -eq 'DELETE') {
        $ok = Remove-SessionById ([System.Uri]::UnescapeDataString($Matches[1]))
        if (-not $ok) { Send-Json $Stream 404 @{ error = 'Session not found' }; return }
        Save-Store
        Send-Snapshot $Stream
        return
    }
    if ($path -match '^/api/games/([^/]+)/cover$' -and $method -eq 'POST') {
        $id = [System.Uri]::UnescapeDataString($Matches[1])
        $game = Find-Game $id
        if (-not $game) { Send-Json $Stream 404 @{ error = 'Game not found' }; return }
        $source = ''
        if ($Request.Body -and $Request.Body.path) { $source = [string]$Request.Body.path }
        if (-not $source) { $source = Show-PickDialog 'file' 'Images (*.png;*.jpg;*.jpeg;*.webp;*.gif)|*.png;*.jpg;*.jpeg;*.webp;*.gif' 'Select cover art' }
        if ($source) {
            $game.cover = Import-LocalCover $source $id
            if ($game.cover) { Mark-GameHasCover $game }
        }
        Save-Store
        Send-Snapshot $Stream
        return
    }
    if ($path -match '^/api/games/([^/]+)/cover-remote$' -and $method -eq 'POST') {
        $game = Find-Game ([System.Uri]::UnescapeDataString($Matches[1]))
        if (-not $game) { Send-Json $Stream 404 @{ error = 'Game not found' }; return }
        $url = ''
        $appId = ''
        if ($Request.Body -and $Request.Body.url) { $url = [string]$Request.Body.url }
        if ($Request.Body -and $Request.Body.appId) { $appId = [string]$Request.Body.appId }
        # The user already picked an image — save that URL first instead of waiting on Steam appdetails.
        Set-RemoteCover $game $url $appId -SkipLookup
        Save-Store
        Send-Snapshot $Stream
        return
    }

    Send-Json $Stream 404 @{ error = 'Not found' }
}

function Update-GameFields {
    param([string]$Id, $Patch)
    $game = Find-Game $Id
    if (-not $game) { throw 'Game not found' }
    if ($null -eq $Patch) { return }
    foreach ($prop in @($Patch.PSObject.Properties)) {
        switch ($prop.Name) {
            'name' {
                $name = [string]$prop.Value
                if ($name.Trim()) { $game.name = $name.Trim() }
            }
            'status' {
                $status = [string]$prop.Value
                if (@('playing', 'backlog', 'completed', 'dropped', 'wishlist') -contains $status) {
                    $game.status = $status
                    if ($status -eq 'playing') { Set-GameField $game 'playingSince' (Get-Date).ToString('o') }
                }
            }
            'rating' { $game.rating = [Math]::Max(0, [Math]::Min(5, [int]$prop.Value)) }
            'notes' { $game.notes = [string]$prop.Value }
            'favorite' { Set-GameField $game 'favorite' ([bool]$prop.Value) }
            'pinned' { Set-GameField $game 'pinned' ([bool]$prop.Value) }
            'hidden' { Set-GameField $game 'hidden' ([bool]$prop.Value) }
            'platform' {
                $platform = [string]$prop.Value
                if (@('steam', 'epic', 'gog', 'riot', 'xbox', 'battlenet', 'manual') -contains $platform) { $game.platform = $platform }
            }
            'appId' { $game.appId = [string]$prop.Value }
            'exePath' {
                $nextExe = [string]$prop.Value
                if ($nextExe -and ((Test-MinecraftLauncherExe $nextExe) -or (Test-MinecraftLauncherInstall $nextExe))) {
                    if ((Get-GameNameKey ([string]$game.name)) -eq 'minecraft' -or (Test-MinecraftLauncherTitle ([string]$game.name))) {
                        $game.name = 'Minecraft'
                        $game.exePath = ''
                    } else {
                        $game.exePath = $nextExe
                    }
                } else {
                    $game.exePath = $nextExe
                }
            }
            'installDir' { $game.installDir = [string]$prop.Value }
            'cover' {
                $game.cover = [string]$prop.Value
                if ($game.cover) { Mark-GameHasCover $game }
                else {
                    Set-GameCoverFlag $game 'hasCover' $false
                    Set-GameCoverFlag $game 'coverSkip' $false
                }
            }
            'goalHours' {
                if ($null -eq $prop.Value -or [string]$prop.Value -eq '') { $game.goalHours = $null }
                else { $game.goalHours = [double]$prop.Value }
            }
            'tags' { $game.tags = @(Convert-TagList $prop.Value) }
        }
    }
    if ($game.notes -and $game.notes.Length -gt 8000) { $game.notes = $game.notes.Substring(0, 8000) }
}

function Convert-TagList {
    param($Value)
    $raw = @()
    if ($Value -is [string]) { $raw = $Value.Split(',') }
    elseif ($null -ne $Value) { $raw = @($Value) }
    $tags = New-Object System.Collections.Generic.List[string]
    foreach ($tag in $raw) {
        if ($null -eq $tag) { continue }
        $text = ([string]$tag).Trim()
        if (-not $text) { continue }
        if ($text.Length -gt 24) { $text = $text.Substring(0, 24) }
        if (-not $tags.Contains($text) -and $tags.Count -lt 12) { $tags.Add($text) }
    }
    foreach ($tag in $tags) { $tag }
}

function Add-ManualSession {
    param([string]$Id, $Body)
    $game = Find-Game $Id
    if (-not $game) { throw 'Game not found' }
    $minutes = 0
    if ($Body.minutes) { $minutes = [int]$Body.minutes }
    if ($Body.hours) { $minutes += [int]([double]$Body.hours * 60) }
    if ($minutes -le 0) { throw 'Enter some time to log.' }
    if ($minutes -gt 600000) { throw 'That is too much time for one entry.' }
    $started = (Get-Date).AddMinutes(-$minutes)
    if ($Body.date -and [string]$Body.date -match '^\d{4}-\d{2}-\d{2}$') {
        $started = [datetime]::Parse([string]$Body.date).AddHours(12)
    }
    Add-PlaySession -GameId $Id -Seconds ($minutes * 60) -Source 'manual' -StartedAt $started -EndedAt $started.AddMinutes($minutes) | Out-Null
}

function Launch-Game {
    param([string]$Id)
    $game = Find-Game $Id
    if (-not $game) { throw 'Game not found' }
    if ($game.platform -eq 'steam' -and $game.appId) {
        Start-Process ("steam://rungameid/" + $game.appId)
        return
    }
    if ($game.launchUrl) {
        Start-Process ([string]$game.launchUrl)
        return
    }
    if ((Get-HostedGameKind $game) -eq 'roblox' -or [string]$game.exePath -match '(?i)\\RobloxPlayerBeta\.exe$') {
        Start-RobloxGame $game
        return
    }
    if ($game.exePath -and (Test-Path -LiteralPath $game.exePath)) {
        $work = Split-Path -Parent ([string]$game.exePath)
        Start-Process -FilePath ([string]$game.exePath) -WorkingDirectory $work
        return
    }
    throw 'No launch target yet. Link an executable or a Steam App ID.'
}

function Start-RobloxGame {
    param($Game)
    $targets = @(Get-RobloxLaunchTargets $Game)
    if ($targets.Count -eq 0) { throw 'Roblox was not found on this PC. Install Roblox, then try again.' }
    foreach ($target in $targets) {
        $start = @{ FilePath = $target.Path; ErrorAction = 'Stop' }
        if ($target.Arguments) { $start.ArgumentList = $target.Arguments }
        if ($target.Path -notlike 'shell:*') { $start.WorkingDirectory = Split-Path -Parent $target.Path }
        try {
            Start-Process @start
            return
        } catch {}
    }
    throw 'Windows could not start Roblox. Try opening it from the Start menu.'
}

function Merge-CloudGameFields {
    param($Local, $Remote)
    # Cloud wins on library metadata; keep machine-local paths when this PC already has them.
    foreach ($name in @(
        'name', 'platform', 'appId', 'exeNames', 'launchUrl', 'status', 'rating', 'notes',
        'tags', 'favorite', 'pinned', 'hidden', 'playtimeSeconds', 'lastPlayed', 'addedAt', 'goalHours'
    )) {
        if ($Remote.PSObject.Properties[$name]) {
            Set-NoteProperty $Local $name $Remote.$name
        }
    }
    $remoteCover = ''
    if ($Remote.cover) { $remoteCover = [string]$Remote.cover }
    if ($remoteCover -and ($remoteCover.StartsWith('http://') -or $remoteCover.StartsWith('https://'))) {
        $localCover = ''
        if ($Local.cover) { $localCover = [string]$Local.cover }
        if (-not $localCover -or $localCover.StartsWith('/covers/') -or $localCover.StartsWith('http')) {
            Set-NoteProperty $Local 'cover' $remoteCover
        }
    }
    foreach ($flag in @('hasCover', 'coverSkip')) {
        if ($Remote.PSObject.Properties[$flag]) {
            Set-NoteProperty $Local $flag ([bool]$Remote.$flag)
        }
    }
    try { [void](Sync-GameCoverFlags $Local) } catch {}
    if (-not $Local.exePath) { Set-NoteProperty $Local 'exePath' '' }
    if (-not $Local.installDir) { Set-NoteProperty $Local 'installDir' '' }
}

function Apply-CloudSettings {
    param($RemoteSettings)
    if ($null -eq $RemoteSettings) { return }
    Ensure-TrackerLists
    if ($RemoteSettings.theme) {
        $script:Store.settings.theme = [string]$RemoteSettings.theme
    }
    if ($RemoteSettings.PSObject.Properties['ignored'] -and $RemoteSettings.ignored) {
        $ignored = New-Object System.Collections.ArrayList
        foreach ($name in @($RemoteSettings.ignored)) {
            if ($name) { [void]$ignored.Add(([string]$name).ToLowerInvariant()) }
        }
        Set-NoteProperty $script:Store.settings 'ignored' $ignored
    }
    foreach ($key in @('goals', 'missions', 'achievements', 'records', 'counters', 'dismissed')) {
        if (-not $RemoteSettings.PSObject.Properties[$key]) { continue }
        $bucket = New-Object System.Collections.ArrayList
        foreach ($item in @($RemoteSettings.$key)) {
            if ($item) { [void]$bucket.Add($item) }
        }
        Set-NoteProperty $script:Store.settings $key $bucket
    }
    if ($RemoteSettings.PSObject.Properties['stats'] -and $RemoteSettings.stats) {
        Set-NoteProperty $script:Store.settings 'stats' $RemoteSettings.stats
    }
}

function Restore-Backup {
    param($Body)
    if ($null -eq $Body -or -not $Body.games) { throw 'That file does not look like a Playlog backup.' }
    $mode = 'merge'
    if ($Body.mode) { $mode = ([string]$Body.mode).ToLowerInvariant() }
    $cloud = ($mode -eq 'cloud')

    $addedGames = 0
    $updatedGames = 0
    $mergedGames = 0
    $addedSessions = 0
    $updatedSessions = 0
    $knownGames = @{}
    $knownSessions = @{}
    $gameById = @{}
    $sessionById = @{}
    $claimedLocalIds = @{}
    $idMap = @{}
    foreach ($game in @($script:Store.games)) {
        $gid = [string]$game.id
        $knownGames[$gid] = $true
        $gameById[$gid] = $game
        $idMap[$gid] = $gid
    }
    foreach ($session in @($script:Store.sessions)) {
        $sid = [string]$session.id
        $knownSessions[$sid] = $true
        $sessionById[$sid] = $session
    }

    foreach ($game in @($Body.games)) {
        if (-not $game.id) { continue }
        $gid = [string]$game.id
        if ($cloud -and $knownGames.ContainsKey($gid)) {
            Merge-CloudGameFields $gameById[$gid] $game
            $claimedLocalIds[$gid] = $true
            $idMap[$gid] = $gid
            $updatedGames++
            continue
        }
        if ($knownGames.ContainsKey($gid)) { continue }

        # Cloud pull and file restore both merge by identity instead of appending a second row.
        $localMatch = Find-GameInLibrary $game $claimedLocalIds
        if ($localMatch) {
            $localId = [string]$localMatch.id
            if ($cloud -and $localId -and $localId -ne $gid) {
                if (Remap-GameId $localId $gid) {
                    if ($knownGames.ContainsKey($localId)) { $knownGames.Remove($localId) }
                    if ($gameById.ContainsKey($localId)) { $gameById.Remove($localId) }
                    $knownGames[$gid] = $true
                    $gameById[$gid] = $localMatch
                    $idMap[$localId] = $gid
                    $idMap[$gid] = $gid
                    $mergedGames++
                } else {
                    # Could not adopt cloud id; still merge fields onto the local match.
                    Merge-CloudGameFields $localMatch $game
                    $claimedLocalIds[$localId] = $true
                    $knownGames[$gid] = $true
                    $idMap[$gid] = $localId
                    $updatedGames++
                    continue
                }
            } else {
                Merge-IncomingGameOntoExisting $localMatch $game | Out-Null
                $claimedLocalIds[$localId] = $true
                $knownGames[$gid] = $true
                $idMap[$gid] = $localId
                $updatedGames++
                continue
            }
            Merge-CloudGameFields $localMatch $game
            $claimedLocalIds[$gid] = $true
            $idMap[$gid] = [string]$localMatch.id
            $updatedGames++
            continue
        }

        if ($cloud) {
            Set-NoteProperty $game 'exePath' ''
            Set-NoteProperty $game 'installDir' ''
        }

        $stored = Add-LibraryGame $game
        $storedId = $gid
        if ($stored -and $stored.id) { $storedId = [string]$stored.id }
        $knownGames[$gid] = $true
        $knownGames[$storedId] = $true
        $gameById[$storedId] = $stored
        $claimedLocalIds[$storedId] = $true
        $idMap[$gid] = $storedId
        if ($storedId -ne $gid) { $mergedGames++ } else { $addedGames++ }
    }

    if ($Body.sessions) {
        foreach ($session in @($Body.sessions)) {
            if (-not $session.id) { continue }
            $sid = [string]$session.id
            $gid = [string]$session.gameId
            if ($idMap.ContainsKey($gid)) { $gid = [string]$idMap[$gid] }
            if (-not $gid -or -not (Find-Game $gid)) { continue }
            if ([string]$session.gameId -ne $gid) {
                Set-NoteProperty $session 'gameId' $gid
                Invalidate-SessionIndex
            }
            if ($cloud -and $knownSessions.ContainsKey($sid)) {
                $local = $sessionById[$sid]
                foreach ($name in @('gameId', 'startedAt', 'endedAt', 'seconds', 'seedSeconds', 'foldedSeconds', 'source')) {
                    if ($session.PSObject.Properties[$name]) {
                        Set-NoteProperty $local $name $session.$name
                    }
                }
                Invalidate-SessionIndex
                $updatedSessions++
                continue
            }
            if ($knownSessions.ContainsKey($sid)) { continue }
            [void]$script:Store.sessions.Add($session)
            Invalidate-SessionIndex
            $knownSessions[$sid] = $true
            $sessionById[$sid] = $session
            $addedSessions++
        }
    }

    if ($cloud -and $Body.settings) {
        Apply-CloudSettings $Body.settings
    }

    $deduped = 0
    $remainingDupes = 0
    # Always sweep leftover identity duplicates after cloud pull or file restore.
    $repair = Repair-LibraryDuplicates
    $deduped = [int]$repair.removed
    $remainingDupes = [int]$repair.remaining

    $ids = @{}
    foreach ($game in @($script:Store.games)) { $ids[[string]$game.id] = $true }
    foreach ($id in @($ids.Keys)) {
        $game = Find-Game $id
        $kept = 0
        try { if ($game -and $game.playtimeSeconds) { $kept = [int]$game.playtimeSeconds } } catch { $kept = 0 }
        Update-GameTotals $id
        $game = Find-Game $id
        if ($game -and $kept -gt [int]$game.playtimeSeconds) {
            # Sessions can be missing after a partial restore; never drop stored lifetime hours.
            Set-NoteProperty $game 'playtimeSeconds' $kept
        }
    }
    try { [void](Update-PlayStats) } catch {}
    return @{
        added = $addedGames
        updated = $updatedGames
        merged = $mergedGames
        deduped = $deduped
        duplicatesRemaining = $remainingDupes
        sessionsAdded = $addedSessions
        sessionsUpdated = $updatedSessions
        mode = $mode
    }
}
