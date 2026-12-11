function Get-CoverQueries {
    param([string]$Name)
    $list = New-Object System.Collections.Generic.List[string]
    function Add-CoverQuery {
        param([string]$Text)
        if (-not $Text) { return }
        $clean = ([regex]::Replace($Text, '[^\p{L}\p{N}\s:\-]', ' ')).Trim()
        $clean = [regex]::Replace($clean, '\s+', ' ').Trim()
        if ($clean.Length -ge 2 -and -not $list.Contains($clean)) { $list.Add($clean) }
    }
    Add-CoverQuery $Name
    foreach ($sep in @(':', ' - ', ' – ')) {
        $idx = $Name.IndexOf($sep)
        if ($idx -gt 2) { Add-CoverQuery $Name.Substring(0, $idx) }
    }
    $stripped = [regex]::Replace($Name, '(?i)\b(game of the year|goty|definitive|remastered|remake|edition|deluxe|ultimate|complete|enhanced|anniversary)\b', ' ')
    Add-CoverQuery $stripped
    return $list
}

function Search-SteamCoverTerm {
    param([string]$Query, $List, $Seen)
    $query = $(if ($Query) { $Query.Trim() } else { '' })
    if ($query.Length -lt 2) { return }
    $url = 'https://store.steampowered.com/api/storesearch/?l=english&cc=US&term=' + [Uri]::EscapeDataString($query)
    $response = Invoke-RestMethod -Uri $url -TimeoutSec 8
    foreach ($item in @($response.items)) {
        if (-not $item -or -not $item.id -or -not $item.name) { continue }
        if ($item.type -and [string]$item.type -ne 'app') { continue }
        $appId = [string]$item.id
        if ($Seen.ContainsKey($appId)) { continue }
        $Seen[$appId] = $true
        $image = ''
        if ($item.tiny_image) { $image = [string]$item.tiny_image }
        if (-not $image) { $image = Get-SteamCoverUrl $appId }
        $List.Add([ordered]@{
            name = [string]$item.name
            appId = $appId
            image = $image
        })
        if ($List.Count -ge 12) { break }
    }
}

function Search-SteamCovers {
    param([string]$Query)
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($term in @(Get-CoverQueries $Query)) {
        if ($list.Count -ge 12) { break }
        try { Search-SteamCoverTerm $term $list $seen } catch {}
    }
    return $list
}

function Test-GameCoverReady {
    param($Game)
    if (-not $Game -or -not $Game.cover) { return $false }
    $cover = [string]$Game.cover
    if (-not $cover) { return $false }
    if ($cover.StartsWith('/covers/')) {
        $file = Join-Path (Join-Path $script:DataDir 'covers') ([System.IO.Path]::GetFileName(($cover -split '\?', 2)[0]))
        return Test-CoverImageFile $file
    }
    return $false
}

function Set-RemoteCover {
    param($Game, [string]$Url, [string]$AppId)
    if (-not $Game) { throw 'Not found' }
    if ($Url -notmatch '^https://') { throw 'Pick a cover from the search.' }
    $candidates = New-Object System.Collections.Generic.List[string]
    if ($AppId) {
        $info = Get-SteamAppDetails $AppId
        if ($info -and $info.cover) {
            $header = [string]$info.cover
            if ($header -match '^https://' -and -not (Test-LegacySteamCoverUrl $header)) { [void]$candidates.Add($header) }
        }
        $cdn = Get-SteamCoverUrl $AppId
        if ($cdn -and -not $candidates.Contains($cdn)) { [void]$candidates.Add($cdn) }
    }
    if (-not $candidates.Contains($Url)) { [void]$candidates.Add($Url) }
    $cached = ''
    $remoteFallback = ''
    foreach ($candidate in $candidates) {
        $saved = Cache-CoverFile $candidate ([string]$Game.id)
        if ($saved -and $saved.StartsWith('/covers/')) { $cached = $saved; break }
        if ($saved -match '^https://' -and -not $remoteFallback) { $remoteFallback = $saved }
    }
    if (-not $cached) { $cached = $remoteFallback }
    if (-not $cached) { throw 'That image could not be saved.' }
    $Game.cover = $cached
    if ($AppId -and -not $Game.appId) { $Game.appId = [string]$AppId }
    if ($AppId -and [string]$Game.platform -eq 'manual') { $Game.platform = 'steam' }
}

function Pick-CoverSearchHit {
    param([string]$Name, $Hits)
    $needle = Normalize-GameName $Name
    if (-not $needle) { return $null }
    $exact = $null
    $fuzzy = $null
    foreach ($hit in @($Hits)) {
        if (-not $hit -or -not $hit.image -or [string]$hit.image -notmatch '^https://') { continue }
        $hitKey = Normalize-GameName ([string]$hit.name)
        if (-not $hitKey) { continue }
        if ($hitKey -eq $needle) { $exact = $hit; break }
        if (-not $fuzzy -and $hitKey.Length -ge 4 -and ($hitKey.Contains($needle) -or $needle.Contains($hitKey))) {
            $fuzzy = $hit
        }
    }
    if ($exact) { return $exact }
    return $fuzzy
}

function Test-GameCoverPresent {
    param($Game)
    if (Test-GameCoverReady $Game) { return $true }
    if (-not $Game -or -not $Game.cover) { return $false }
    $cover = [string]$Game.cover
    return [bool]($cover -match '^https://')
}

function Fill-MissingCovers {
    $filled = 0
    $skipped = 0
    foreach ($game in @($script:Store.games)) {
        # Local cache or an existing remote URL already counts; avoid re-downloading every Steam header on boot.
        if (Test-GameCoverPresent $game) { continue }

        $applied = $false
        $appId = ''
        if ($game.appId) { $appId = [string]$game.appId }
        if ($appId -match '^\d+$') {
            try {
                Set-RemoteCover $game (Get-SteamCoverUrl $appId) $appId
                $applied = $true
                $filled++
            } catch { $applied = $false }
        }
        if ($applied) { continue }

        $hits = @()
        try { $hits = @(Search-SteamCovers ([string]$game.name)) } catch { $hits = @() }
        $chosen = Pick-CoverSearchHit ([string]$game.name) $hits
        if (-not $chosen) { $skipped++; continue }
        try {
            Set-RemoteCover $game ([string]$chosen.image) ([string]$chosen.appId)
            $filled++
        } catch { $skipped++ }
    }
    if ($filled -gt 0) { Save-Store }
    [ordered]@{ filled = $filled; skipped = $skipped }
}
