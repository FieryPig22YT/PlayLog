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
    param([string]$Query, $List, $Seen, [int]$TimeoutSec = 8, [int]$Cap = 12)
    $query = $(if ($Query) { $Query.Trim() } else { '' })
    if ($query.Length -lt 2) { return }
    $url = 'https://store.steampowered.com/api/storesearch/?l=english&cc=US&term=' + [Uri]::EscapeDataString($query)
    $response = Invoke-RestMethod -Uri $url -TimeoutSec $TimeoutSec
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
        if ($List.Count -ge $Cap) { break }
    }
}

function Search-SteamCovers {
    param([string]$Query, [int]$TimeoutSec = 8, [int]$Cap = 12)
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($term in @(Get-CoverQueries $Query)) {
        if ($list.Count -ge $Cap) { break }
        try { Search-SteamCoverTerm $term $list $seen $TimeoutSec $Cap } catch {}
    }
    return $list
}

function Search-GogCoverTerm {
    param([string]$Query, $List, $Seen, [int]$TimeoutSec = 8, [int]$Cap = 12)
    $query = $(if ($Query) { $Query.Trim() } else { '' })
    if ($query.Length -lt 2) { return }
    $url = 'https://embed.gog.com/games/ajax/filtered?mediaType=game&search=' + [Uri]::EscapeDataString($query)
    $response = Invoke-RestMethod -Uri $url -TimeoutSec $TimeoutSec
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
        if ($List.Count -ge $Cap) { break }
    }
}

function Search-GogCovers {
    param([string]$Query, [int]$TimeoutSec = 8, [int]$Cap = 12)
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($term in @(Get-CoverQueries $Query)) {
        if ($list.Count -ge $Cap) { break }
        try { Search-GogCoverTerm $term $list $seen $TimeoutSec $Cap } catch {}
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

function Get-EpicCoverImageFromPage {
    param($Page)
    if (-not $Page) { return '' }
    $data = $null
    try { $data = $Page.data } catch { $data = $null }
    $hero = $null
    try { if ($data) { $hero = $data.hero } } catch { $hero = $null }

    function Read-EpicImageValue($Value) {
        if ($null -eq $Value) { return '' }
        if ($Value -is [string]) {
            $text = [string]$Value
            if ($text -match '^https://') { return $text }
            return ''
        }
        try {
            if ($Value.src -and ([string]$Value.src -match '^https://')) { return [string]$Value.src }
        } catch {}
        try {
            if ($Value.url -and ([string]$Value.url -match '^https://')) { return [string]$Value.url }
        } catch {}
        return ''
    }

    $candidates = New-Object System.Collections.Generic.List[string]
    if ($hero) {
        foreach ($name in @('portraitImage', 'portraitBackgroundImageUrl', 'image', 'backgroundImageUrl', 'logoImage')) {
            try {
                $img = Read-EpicImageValue $hero.$name
                if ($img) { [void]$candidates.Add($img) }
            } catch {}
        }
    }
    try {
        if ($data -and $data.about -and $data.about.image) {
            $img = Read-EpicImageValue $data.about.image
            if ($img) { [void]$candidates.Add($img) }
        }
    } catch {}
    try {
        if ($data -and $data.image) {
            $img = Read-EpicImageValue $data.image
            if ($img) { [void]$candidates.Add($img) }
        }
    } catch {}
    try {
        if ($data -and $data.carousel -and $data.carousel.items) {
            foreach ($item in @($data.carousel.items)) {
                if (-not $item) { continue }
                $img = Read-EpicImageValue $item.image
                if ($img) { [void]$candidates.Add($img); break }
            }
        }
    } catch {}
    if ($Page.keyImages) {
        foreach ($img in @($Page.keyImages)) {
            if ($img.url -and ([string]$img.type -match '(?i)OfferImageTall|Thumbnail|OfferImageWide|DieselStoreFrontWide|DieselStoreFrontTall')) {
                $url = [string]$img.url
                if ($url -match '^https://') { [void]$candidates.Add($url) }
                if ([string]$img.type -match '(?i)OfferImageTall|Thumbnail') { break }
            }
        }
    }
    foreach ($url in $candidates) {
        # Prefer portrait/tall art over logos and rating badges.
        if ($url -match '(?i)(1200x1600|portrait|tall|blade-1200)') { return $url }
    }
    foreach ($url in $candidates) {
        if ($url -notmatch '(?i)(logo|rating|esrb|pegi|usk|cero)') { return $url }
    }
    if ($candidates.Count -gt 0) { return [string]$candidates[0] }
    return ''
}

function Get-EpicCoverTitle {
    param($Page, [string]$Fallback)
    if (-not $Page) { return $Fallback }
    $product = ''
    try { if ($Page.productName) { $product = [string]$Page.productName } } catch { $product = '' }
    $title = ''
    try { if ($Page._title) { $title = [string]$Page._title } } catch { $title = '' }
    if (-not $title) {
        try { if ($Page.title) { $title = [string]$Page.title } } catch { $title = '' }
    }
    # Epic product pages often use short section slugs like "og" / "home" in _title.
    if ($product -and ($title.Length -lt 3 -or $title -match '^(?i)(og|home|about|index)$' -or $product.Length -gt $title.Length)) {
        return $product
    }
    if ($title) { return $title }
    if ($product) { return $product }
    return $Fallback
}

function Search-EpicCoverTerm {
    param([string]$Query, $List, $Seen, [int]$TimeoutSec = 8, [int]$Cap = 12)
    $query = $(if ($Query) { $Query.Trim() } else { '' })
    if ($query.Length -lt 2) { return }
    $slug = Convert-ToEpicSlug $query
    if (-not $slug) { return }
    $slugHints = New-Object System.Collections.Generic.List[string]
    foreach ($candidate in @($slug, ($slug -replace '-', ''))) {
        if ($candidate -and -not $slugHints.Contains($candidate)) { [void]$slugHints.Add($candidate) }
    }
    # Fortnite's store slug is stable; keep an explicit alias when query variants drift.
    if ($query -match '(?i)^fortnite' -and -not $slugHints.Contains('fortnite')) { [void]$slugHints.Insert(0, 'fortnite') }
    foreach ($candidate in $slugHints) {
        if (-not $candidate) { continue }
        $url = 'https://store-content.ak.epicgames.com/api/en-US/content/products/' + [Uri]::EscapeDataString($candidate)
        try {
            $response = Invoke-RestMethod -Uri $url -TimeoutSec $TimeoutSec
        } catch { continue }
        $pages = @()
        if ($response.pages) { $pages = @($response.pages) }
        elseif ($response) { $pages = @($response) }
        $rootProduct = ''
        try { if ($response.productName) { $rootProduct = [string]$response.productName } } catch { $rootProduct = '' }
        foreach ($page in $pages) {
            $title = Get-EpicCoverTitle $page $(if ($rootProduct) { $rootProduct } else { $query })
            if (-not $title) { $title = $query }
            $image = Get-EpicCoverImageFromPage $page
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
            if ($List.Count -ge $Cap) { return }
        }
    }
}

function Search-EpicCovers {
    param([string]$Query, [int]$TimeoutSec = 8, [int]$Cap = 12)
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($term in @(Get-CoverQueries $Query)) {
        if ($list.Count -ge $Cap) { break }
        try { Search-EpicCoverTerm $term $list $seen $TimeoutSec $Cap } catch {}
    }
    return $list
}

function Search-WebCoverTerm {
    param([string]$Query, $List, $Seen, [int]$TimeoutSec = 8, [int]$Cap = 12)
    $query = $(if ($Query) { $Query.Trim() } else { '' })
    if ($query.Length -lt 2) { return }

    # Wikipedia / Wikimedia often has a usable game box art thumbnail without an API key.
    $titles = @(
        ($query + ' (video game)'),
        $query
    )
    foreach ($title in $titles) {
        if ($List.Count -ge $Cap) { break }
        $url = 'https://en.wikipedia.org/api/rest_v1/page/summary/' + [Uri]::EscapeDataString($title.Replace(' ', '_'))
        try {
            $response = Invoke-RestMethod -Uri $url -TimeoutSec $TimeoutSec -Headers @{ 'Api-User-Agent' = 'Playlog/1.0 (local game library)' }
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
    param([string]$Query, [int]$TimeoutSec = 8, [int]$Cap = 12)
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($term in @(Get-CoverQueries $Query)) {
        if ($list.Count -ge $Cap) { break }
        try { Search-WebCoverTerm $term $list $seen $TimeoutSec $Cap } catch {}
    }
    return $list
}

function Add-CoverSearchHits {
    param($List, $Seen, $Hits, [int]$Cap, [switch]$StopOnFirst)
    foreach ($hit in @($Hits)) {
        if (-not $hit -or -not $hit.image) { continue }
        $key = [string]$hit.source + ':' + [string]$hit.image
        if ($hit.appId) { $key = [string]$hit.source + ':' + [string]$hit.appId }
        if ($Seen.ContainsKey($key)) { continue }
        $Seen[$key] = $true
        [void]$List.Add($hit)
        if ($StopOnFirst -and $List.Count -ge 1) { return $true }
        if ($List.Count -ge $Cap) { return $true }
    }
    return $false
}

function Search-GameCovers {
    param(
        [string]$Query,
        [string]$Platform = '',
        [switch]$Quick,
        [switch]$StopOnFirst
    )
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    $platform = $(if ($Platform) { $Platform.ToLowerInvariant() } else { '' })
    $timeout = $(if ($Quick) { 3 } else { 8 })
    $cap = $(if ($Quick) { 4 } else { 12 })

    # Prefer the game's own store first, then Steam, then other launchers, then the open web.
    if ($platform -eq 'epic' -or $platform -eq 'ea' -or $platform -eq 'ubisoft') {
        try {
            if (Add-CoverSearchHits $list $seen (Search-EpicCovers $Query $timeout $cap) $cap -StopOnFirst:$StopOnFirst) { return $list }
        } catch {}
    }
    if ($platform -eq 'gog') {
        try {
            if (Add-CoverSearchHits $list $seen (Search-GogCovers $Query $timeout $cap) $cap -StopOnFirst:$StopOnFirst) { return $list }
        } catch {}
    }

    try {
        if (Add-CoverSearchHits $list $seen (Search-SteamCovers $Query $timeout $cap) $cap -StopOnFirst:$StopOnFirst) { return $list }
    } catch {}

    if ($platform -ne 'epic' -and $platform -ne 'ea' -and $platform -ne 'ubisoft') {
        try {
            if (Add-CoverSearchHits $list $seen (Search-EpicCovers $Query $timeout $cap) $cap -StopOnFirst:$StopOnFirst) { return $list }
        } catch {}
    }
    if ($platform -ne 'gog') {
        try {
            if (Add-CoverSearchHits $list $seen (Search-GogCovers $Query $timeout $cap) $cap -StopOnFirst:$StopOnFirst) { return $list }
        } catch {}
    }

    # Wikipedia/web is last-resort and relatively slow — skip during boot/quick fill.
    if (-not $Quick) {
        try {
            if (Add-CoverSearchHits $list $seen (Search-WebCovers $Query $timeout $cap) $cap -StopOnFirst:$StopOnFirst) { return $list }
        } catch {}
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
    $first = $null
    foreach ($hit in @($Hits)) {
        if (-not $hit -or -not $hit.image -or [string]$hit.image -notmatch '^https://') { continue }
        if (-not $first) { $first = $hit }
        $hitKey = Normalize-GameName ([string]$hit.name)
        if (-not $hitKey) { continue }
        if ($hitKey -eq $needle) { $exact = $hit; break }
        if (-not $fuzzy -and $hitKey.Length -ge 4 -and ($hitKey.Contains($needle) -or $needle.Contains($hitKey))) {
            $fuzzy = $hit
        }
    }
    if ($exact) { return $exact }
    if ($fuzzy) { return $fuzzy }
    # Epic product pages / StopOnFirst can return one good image with a section slug title.
    if ($first -and ([string]$first.source -eq 'epic' -or [string]$first.source -eq 'web')) { return $first }
    return $null
}

function Test-GameCoverPresent {
    param($Game)
    if (Test-GameCoverReady $Game) { return $true }
    if (-not $Game -or -not $Game.cover) { return $false }
    $cover = [string]$Game.cover
    return [bool]($cover -match '^https://')
}

function Get-CoverMissKey {
    param($Game)
    if (-not $Game) { return '' }
    $id = ''
    try { $id = [string]$Game.id } catch { $id = '' }
    if ($id) { return $id }
    return ([string]$Game.platform + '|' + [string]$Game.name).ToLowerInvariant()
}

function Test-CoverMissCached {
    param([string]$Key)
    if (-not $Key -or -not $script:CoverMissCache) { return $false }
    if (-not $script:CoverMissCache.ContainsKey($Key)) { return $false }
    $at = $script:CoverMissCache[$Key]
    if (-not $at) { return $false }
    return ((Get-Date) - [datetime]$at).TotalHours -lt 12
}

function Set-CoverMissCached {
    param([string]$Key)
    if (-not $Key) { return }
    if (-not $script:CoverMissCache) { $script:CoverMissCache = @{} }
    $script:CoverMissCache[$Key] = Get-Date
}

function Fill-MissingCovers {
    param(
        [int]$Limit = 0,
        [int]$BudgetMs = 0,
        [switch]$Quick
    )
    $filled = 0
    $skipped = 0
    $considered = 0
    $remaining = 0
    $started = Get-Date
    $pending = New-Object System.Collections.Generic.List[object]

    foreach ($game in @($script:Store.games)) {
        # Local cache or an existing remote URL already counts; avoid re-downloading every Steam header on boot.
        if (Test-GameCoverPresent $game) { continue }
        $missKey = Get-CoverMissKey $game
        if (Test-CoverMissCached $missKey) { $skipped++; continue }
        [void]$pending.Add($game)
    }
    $remaining = $pending.Count

    foreach ($game in $pending) {
        if ($Limit -gt 0 -and $considered -ge $Limit) { break }
        if ($BudgetMs -gt 0 -and ((Get-Date) - $started).TotalMilliseconds -ge $BudgetMs) { break }

        $considered++
        $remaining--
        $missKey = Get-CoverMissKey $game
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
        try {
            if ($Quick) {
                $hits = @(Search-GameCovers -Query ([string]$game.name) -Platform $platform -Quick -StopOnFirst)
            } else {
                $hits = @(Search-GameCovers -Query ([string]$game.name) -Platform $platform -StopOnFirst)
            }
        } catch { $hits = @() }
        $chosen = Pick-CoverSearchHit ([string]$game.name) $hits
        if (-not $chosen -and ([string]$game.name) -match '(?i)^fortnite') {
            # Last-resort Epic CDN portrait when store-content parsing still misses.
            $chosen = [ordered]@{
                name = 'Fortnite'
                appId = ''
                image = 'https://cdn2.unrealengine.com/en-fn-og-42-10-c1sx-egs-launcher-blade-1200x1600-1200x1600-6e74a083a5cd.jpg'
                source = 'epic'
            }
        }
        if (-not $chosen) {
            # Quick mode skips Wikipedia and short-circuits — do not remember those soft misses for 12h.
            if (-not $Quick) { Set-CoverMissCached $missKey }
            $skipped++
            continue
        }
        try {
            $chosenApp = ''
            if ($chosen.appId) { $chosenApp = [string]$chosen.appId }
            Set-RemoteCover $game ([string]$chosen.image) $chosenApp
            $filled++
        } catch {
            if (-not $Quick) { Set-CoverMissCached $missKey }
            $skipped++
        }
    }
    if ($filled -gt 0) { Save-Store }
    [ordered]@{ filled = $filled; skipped = $skipped; remaining = $remaining; considered = $considered }
}
