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
            source = 'steam'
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

function Search-GogCoverTerm {
    param([string]$Query, $List, $Seen)
    $query = $(if ($Query) { $Query.Trim() } else { '' })
    if ($query.Length -lt 2) { return }
    $url = 'https://embed.gog.com/games/ajax/filtered?mediaType=game&search=' + [Uri]::EscapeDataString($query)
    $response = Invoke-RestMethod -Uri $url -TimeoutSec 8
    foreach ($item in @($response.products)) {
        if (-not $item -or -not $item.title) { continue }
        $id = ''
        try { $id = [string]$item.id } catch { $id = '' }
        if (-not $id) { $id = [string]$item.title }
        $key = 'gog:' + $id
        if ($Seen.ContainsKey($key)) { continue }
        $image = ''
        if ($item.image) {
            $image = [string]$item.image
            if ($image -and $image -notmatch '^https?:') { $image = 'https:' + $image }
            if ($image -notmatch '\.(png|jpg|jpeg|webp)(\?|$)') { $image = $image + '.jpg' }
        }
        if (-not $image -or $image -notmatch '^https://') { continue }
        $Seen[$key] = $true
        $List.Add([ordered]@{
            name = [string]$item.title
            appId = ''
            image = $image
            source = 'gog'
        })
        if ($List.Count -ge 12) { break }
    }
}

function Search-GogCovers {
    param([string]$Query)
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($term in @(Get-CoverQueries $Query)) {
        if ($list.Count -ge 12) { break }
        try { Search-GogCoverTerm $term $list $seen } catch {}
    }
    return $list
}

function Convert-ToEpicSlug {
    param([string]$Name)
    if (-not $Name) { return '' }
    $slug = $Name.ToLowerInvariant()
    $slug = [regex]::Replace($slug, "[^a-z0-9]+", '-')
    $slug = $slug.Trim('-')
    return $slug
}

function Search-EpicCoverTerm {
    param([string]$Query, $List, $Seen)
    $query = $(if ($Query) { $Query.Trim() } else { '' })
    if ($query.Length -lt 2) { return }
    $slug = Convert-ToEpicSlug $query
    if (-not $slug) { return }
    foreach ($candidate in @($slug, ($slug -replace '-', ''))) {
        if (-not $candidate) { continue }
        $url = 'https://store-content.ak.epicgames.com/api/en-US/content/products/' + [Uri]::EscapeDataString($candidate)
        try {
            $response = Invoke-RestMethod -Uri $url -TimeoutSec 8
        } catch { continue }
        $pages = @()
        if ($response.pages) { $pages = @($response.pages) }
        elseif ($response) { $pages = @($response) }
        foreach ($page in $pages) {
            $title = ''
            if ($page._title) { $title = [string]$page._title }
            elseif ($page.productName) { $title = [string]$page.productName }
            elseif ($page.title) { $title = [string]$page.title }
            if (-not $title) { $title = $query }
            $image = ''
            $data = $null
            try { $data = $page.data } catch { $data = $null }
            if ($data -and $data.hero -and $data.hero.portraitImage) { $image = [string]$data.hero.portraitImage.src }
            if (-not $image -and $data -and $data.hero -and $data.hero.image) { $image = [string]$data.hero.image.src }
            if (-not $image -and $data -and $data.image) { $image = [string]$data.image.src }
            if (-not $image -and $page.keyImages) {
                foreach ($img in @($page.keyImages)) {
                    if ($img.url -and ([string]$img.type -match '(?i)OfferImageWide|DieselStoreFrontWide|Thumbnail|OfferImageTall')) {
                        $image = [string]$img.url
                        if ([string]$img.type -match '(?i)OfferImageWide|DieselStoreFrontWide') { break }
                    }
                }
            }
            if (-not $image -or $image -notmatch '^https://') { continue }
            $key = 'epic:' + $candidate + ':' + $image
            if ($Seen.ContainsKey($key)) { continue }
            $Seen[$key] = $true
            $List.Add([ordered]@{
                name = $title
                appId = ''
                image = $image
                source = 'epic'
            })
            if ($List.Count -ge 12) { return }
        }
    }
}

function Search-EpicCovers {
    param([string]$Query)
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($term in @(Get-CoverQueries $Query)) {
        if ($list.Count -ge 12) { break }
        try { Search-EpicCoverTerm $term $list $seen } catch {}
    }
    return $list
}

function Search-WebCoverTerm {
    param([string]$Query, $List, $Seen)
    $query = $(if ($Query) { $Query.Trim() } else { '' })
    if ($query.Length -lt 2) { return }

    # Wikipedia / Wikimedia often has a usable game box art thumbnail without an API key.
    $titles = @(
        ($query + ' (video game)'),
        $query
    )
    foreach ($title in $titles) {
        if ($List.Count -ge 12) { break }
        $url = 'https://en.wikipedia.org/api/rest_v1/page/summary/' + [Uri]::EscapeDataString($title.Replace(' ', '_'))
        try {
            $response = Invoke-RestMethod -Uri $url -TimeoutSec 8 -Headers @{ 'Api-User-Agent' = 'Playlog/1.0 (local game library)' }
        } catch { continue }
        $image = ''
        if ($response.originalimage -and $response.originalimage.source) { $image = [string]$response.originalimage.source }
        elseif ($response.thumbnail -and $response.thumbnail.source) { $image = [string]$response.thumbnail.source }
        if (-not $image -or $image -notmatch '^https://') { continue }
        $key = 'web:' + $image
        if ($Seen.ContainsKey($key)) { continue }
        $name = $query
        if ($response.title) { $name = [string]$response.title }
        $Seen[$key] = $true
        $List.Add([ordered]@{
            name = $name
            appId = ''
            image = $image
            source = 'web'
        })
    }
}

function Search-WebCovers {
    param([string]$Query)
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($term in @(Get-CoverQueries $Query)) {
        if ($list.Count -ge 12) { break }
        try { Search-WebCoverTerm $term $list $seen } catch {}
    }
    return $list
}

function Search-GameCovers {
    param([string]$Query, [string]$Platform = '')
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    $platform = $(if ($Platform) { $Platform.ToLowerInvariant() } else { '' })

    # Prefer the game's own store first, then Steam, then other launchers, then the open web.
    if ($platform -eq 'epic' -or $platform -eq 'ea' -or $platform -eq 'ubisoft') {
        try {
            foreach ($hit in @(Search-EpicCovers $Query)) {
                $key = [string]$hit.image
                if ($seen.ContainsKey($key)) { continue }
                $seen[$key] = $true
                [void]$list.Add($hit)
            }
        } catch {}
    }
    if ($platform -eq 'gog') {
        try {
            foreach ($hit in @(Search-GogCovers $Query)) {
                $key = [string]$hit.image
                if ($seen.ContainsKey($key)) { continue }
                $seen[$key] = $true
                [void]$list.Add($hit)
            }
        } catch {}
    }

    try {
        foreach ($hit in @(Search-SteamCovers $Query)) {
            if ($list.Count -ge 12) { break }
            $key = 'steam:' + [string]$hit.appId
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            [void]$list.Add($hit)
        }
    } catch {}

    if ($platform -ne 'epic' -and $platform -ne 'ea' -and $platform -ne 'ubisoft') {
        try {
            foreach ($hit in @(Search-EpicCovers $Query)) {
                if ($list.Count -ge 12) { break }
                $key = [string]$hit.image
                if ($seen.ContainsKey($key)) { continue }
                $seen[$key] = $true
                [void]$list.Add($hit)
            }
        } catch {}
    }
    if ($platform -ne 'gog') {
        try {
            foreach ($hit in @(Search-GogCovers $Query)) {
                if ($list.Count -ge 12) { break }
                $key = [string]$hit.image
                if ($seen.ContainsKey($key)) { continue }
                $seen[$key] = $true
                [void]$list.Add($hit)
            }
        } catch {}
    }

    try {
        foreach ($hit in @(Search-WebCovers $Query)) {
            if ($list.Count -ge 12) { break }
            $key = [string]$hit.image
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            [void]$list.Add($hit)
        }
    } catch {}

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

        $platform = ''
        try { $platform = [string]$game.platform } catch { $platform = '' }
        $hits = @()
        try { $hits = @(Search-GameCovers ([string]$game.name) $platform) } catch { $hits = @() }
        $chosen = Pick-CoverSearchHit ([string]$game.name) $hits
        if (-not $chosen) { $skipped++; continue }
        try {
            $chosenApp = ''
            if ($chosen.appId) { $chosenApp = [string]$chosen.appId }
            Set-RemoteCover $game ([string]$chosen.image) $chosenApp
            $filled++
        } catch { $skipped++ }
    }
    if ($filled -gt 0) { Save-Store }
    [ordered]@{ filled = $filled; skipped = $skipped }
}
