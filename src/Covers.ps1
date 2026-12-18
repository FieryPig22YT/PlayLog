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
        if (Get-Command Test-CoverFillShouldYield -ErrorAction SilentlyContinue) {
            if ($script:CoverFillStarted -and (Test-CoverFillShouldYield $script:CoverFillStarted ([int]$script:CoverFillBudgetMs))) { $script:CoverSearchYielded = $true; break }
        }
        try { Search-SteamCoverTerm $term $list $seen $TimeoutSec $Cap } catch { $script:CoverLookupFailed = $true }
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
        if ($script:CoverFillStarted -and (Test-CoverFillShouldYield $script:CoverFillStarted ([int]$script:CoverFillBudgetMs))) { $script:CoverSearchYielded = $true; break }
        try { Search-GogCoverTerm $term $list $seen $TimeoutSec $Cap } catch { $script:CoverLookupFailed = $true }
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
        if ($script:CoverFillStarted -and (Test-CoverFillShouldYield $script:CoverFillStarted ([int]$script:CoverFillBudgetMs))) { $script:CoverSearchYielded = $true; break }
        try { Search-EpicCoverTerm $term $list $seen $TimeoutSec $Cap } catch { $script:CoverLookupFailed = $true }
    }
    return $list
}

function Test-CoverTitleMatch {
    param([string]$Query, [string]$HitName)
    $needle = Normalize-GameName $Query
    $hitKey = Normalize-GameName $HitName
    if (-not $needle -or -not $hitKey) { return $false }
    if ($hitKey -eq $needle) { return $true }

    $queryTokens = @([regex]::Matches(([string]$Query).ToLowerInvariant(), '[a-z0-9]+') | ForEach-Object { $_.Value })
    $hitTokens = @([regex]::Matches(([string]$HitName).ToLowerInvariant(), '[a-z0-9]+') | ForEach-Object { $_.Value })
    if ($queryTokens.Count -eq 0 -or $hitTokens.Count -eq 0) { return $false }

    $ignore = @{
        'the' = $true; 'a' = $true; 'of' = $true; 'and' = $true
        'game' = $true; 'edition' = $true; 'goty' = $true; 'definitive' = $true
        'remastered' = $true; 'remake' = $true; 'deluxe' = $true; 'ultimate' = $true
        'complete' = $true; 'enhanced' = $true; 'anniversary' = $true; 'video' = $true
    }
    $queryCore = @($queryTokens | Where-Object { -not $ignore.ContainsKey($_) })
    $hitCore = @($hitTokens | Where-Object { -not $ignore.ContainsKey($_) })
    if ($queryCore.Count -eq 0) { $queryCore = $queryTokens }
    if ($hitCore.Count -eq 0) { $hitCore = $hitTokens }

    $hitSet = @{}
    foreach ($token in $hitCore) { $hitSet[$token] = $true }
    $querySet = @{}
    foreach ($token in $queryCore) { $querySet[$token] = $true }

    $missing = 0
    foreach ($token in $queryCore) {
        if (-not $hitSet.ContainsKey($token)) { $missing++ }
    }
    $extra = 0
    foreach ($token in $hitCore) {
        if (-not $querySet.ContainsKey($token)) { $extra++ }
    }
    # Require the same core tokens. Edition words are already stripped above.
    if ($missing -eq 0 -and $extra -eq 0) { return $true }
    return $false
}

function Add-WebCoverHit {
    param($List, $Seen, [string]$Name, [string]$Image, [int]$Cap)
    if (-not $Image) { return }
    if ($Image.StartsWith('//')) { $Image = 'https:' + $Image }
    if ($Image -notmatch '^https://') { return }
    $key = 'web:' + $Image
    if ($Seen.ContainsKey($key)) { return }
    $Seen[$key] = $true
    $List.Add([ordered]@{
        name = $Name
        appId = ''
        image = $Image
        source = 'web'
    })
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
        $pageTitle = $query
        if ($response.title) { $pageTitle = [string]$response.title }
        # FiveM redirects to "Grand Theft Auto modding"; do not accept that unrelated screenshot.
        if (-not (Test-CoverTitleMatch $query $pageTitle) -and -not (Test-CoverTitleMatch $title $pageTitle)) { continue }
        $image = ''
        if ($response.originalimage -and $response.originalimage.source) { $image = [string]$response.originalimage.source }
        elseif ($response.thumbnail -and $response.thumbnail.source) { $image = [string]$response.thumbnail.source }
        if ($image) { Add-WebCoverHit $List $Seen $pageTitle $image $Cap }
        if ($List.Count -ge $Cap) { break }

        # Summaries for Fortnite / Minecraft often have no lead image. Use the page media list.
        try {
            $mediaUrl = 'https://en.wikipedia.org/api/rest_v1/page/media-list/' + [Uri]::EscapeDataString($pageTitle.Replace(' ', '_'))
            $media = Invoke-RestMethod -Uri $mediaUrl -TimeoutSec $TimeoutSec -Headers @{ 'Api-User-Agent' = 'Playlog/1.0 (local game library)' }
            foreach ($item in @($media.items)) {
                if ($List.Count -ge $Cap) { break }
                if (-not $item) { continue }
                $src = ''
                try { $src = [string](@($item.srcset)[0].src) } catch { $src = '' }
                if (-not $src) { continue }
                $fileTitle = [string]$item.title
                if ($fileTitle -match '(?i)\.(svg)$' -and $src -notmatch '(?i)\.(png|jpg|jpeg|webp)(\?|$)') { continue }
                if ($src -match '(?i)(icon|flag|commons-logo|wiki\.png|edit-icon)') { continue }
                Add-WebCoverHit $List $Seen $(if ($fileTitle) { $fileTitle } else { $pageTitle }) $src $Cap
            }
        } catch {}
    }

    if ($List.Count -ge $Cap) { return }
    try {
        $commons = 'https://commons.wikimedia.org/w/api.php?action=query&list=search&srnamespace=6&srlimit=8&format=json&srsearch=' + [Uri]::EscapeDataString($query + ' logo')
        $found = Invoke-RestMethod -Uri $commons -TimeoutSec $TimeoutSec -Headers @{ 'Api-User-Agent' = 'Playlog/1.0 (local game library)' }
        foreach ($hit in @($found.query.search)) {
            if ($List.Count -ge $Cap) { break }
            $fileTitle = [string]$hit.title
            if (-not $fileTitle) { continue }
            $plain = $fileTitle -replace '^File:', ''
            if (-not (Test-CoverTitleMatch $query $plain) -and $plain -notmatch [regex]::Escape($query)) { continue }
            $infoUrl = 'https://commons.wikimedia.org/w/api.php?action=query&prop=imageinfo&iiprop=url|mime&format=json&titles=' + [Uri]::EscapeDataString($fileTitle)
            $info = Invoke-RestMethod -Uri $infoUrl -TimeoutSec $TimeoutSec -Headers @{ 'Api-User-Agent' = 'Playlog/1.0 (local game library)' }
            foreach ($page in @($info.query.pages.PSObject.Properties.Value)) {
                $row = @($page.imageinfo)[0]
                if (-not $row) { continue }
                $mime = [string]$row.mime
                if ($mime -and $mime -notmatch '(?i)image/(png|jpeg|jpg|gif|webp)') { continue }
                Add-WebCoverHit $List $Seen $plain ([string]$row.url) $Cap
            }
        }
    } catch {}
}

function Search-WebCovers {
    param([string]$Query, [int]$TimeoutSec = 8, [int]$Cap = 12)
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($term in @(Get-CoverQueries $Query)) {
        if ($list.Count -ge $Cap) { break }
        if ($script:CoverFillStarted -and (Test-CoverFillShouldYield $script:CoverFillStarted ([int]$script:CoverFillBudgetMs))) { $script:CoverSearchYielded = $true; break }
        try { Search-WebCoverTerm $term $list $seen $TimeoutSec $Cap } catch { $script:CoverLookupFailed = $true }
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
    $timeout = $(if ($Quick) { 2 } else { 4 })
    $cap = $(if ($Quick) { 4 } else { 8 })

    # Prefer the game's own store first, then Steam, then other launchers, then the open web.
    if ($platform -eq 'epic' -or $platform -eq 'ea' -or $platform -eq 'ubisoft') {
        try {
            if (Add-CoverSearchHits $list $seen (Search-EpicCovers $Query $timeout $cap) $cap -StopOnFirst:$StopOnFirst) { return $list }
        } catch { $script:CoverLookupFailed = $true }
    }
    if ($platform -eq 'gog') {
        try {
            if (Add-CoverSearchHits $list $seen (Search-GogCovers $Query $timeout $cap) $cap -StopOnFirst:$StopOnFirst) { return $list }
        } catch { $script:CoverLookupFailed = $true }
    }

    try {
        if (Add-CoverSearchHits $list $seen (Search-SteamCovers $Query $timeout $cap) $cap -StopOnFirst:$StopOnFirst) { return $list }
    } catch { $script:CoverLookupFailed = $true }

    if ($platform -ne 'epic' -and $platform -ne 'ea' -and $platform -ne 'ubisoft') {
        try {
            if (Add-CoverSearchHits $list $seen (Search-EpicCovers $Query $timeout $cap) $cap -StopOnFirst:$StopOnFirst) { return $list }
        } catch { $script:CoverLookupFailed = $true }
    }
    if ($platform -ne 'gog') {
        try {
            if (Add-CoverSearchHits $list $seen (Search-GogCovers $Query $timeout $cap) $cap -StopOnFirst:$StopOnFirst) { return $list }
        } catch { $script:CoverLookupFailed = $true }
    }

    # Wikipedia/web is last-resort and relatively slow — skip during boot/quick fill.
    if (-not $Quick) {
        try {
            if (Add-CoverSearchHits $list $seen (Search-WebCovers $Query $timeout $cap) $cap -StopOnFirst:$StopOnFirst) { return $list }
        } catch { $script:CoverLookupFailed = $true }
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
    param($Game, [string]$Url, [string]$AppId, [switch]$SkipLookup)
    if (-not $Game) { throw 'Not found' }
    if ($Url -notmatch '^https://') { throw 'Pick a cover from the search.' }
    $candidates = New-Object System.Collections.Generic.List[string]
    # Prefer the image the caller already chose so applying a cover does not wait on extra lookups.
    if ($Url -match '^https://') { [void]$candidates.Add($Url) }
    if ($AppId -and -not $SkipLookup) {
        $info = Get-SteamAppDetails $AppId
        if ($info -and $info.cover) {
            $header = [string]$info.cover
            if ($header -match '^https://' -and -not (Test-LegacySteamCoverUrl $header) -and -not $candidates.Contains($header)) { [void]$candidates.Add($header) }
        }
        $cdn = Get-SteamCoverUrl $AppId
        if ($cdn -and -not $candidates.Contains($cdn)) { [void]$candidates.Add($cdn) }
    } elseif ($AppId) {
        $cdn = Get-SteamCoverUrl $AppId
        if ($cdn -and -not $candidates.Contains($cdn)) { [void]$candidates.Add($cdn) }
        $portrait = Get-SteamPresenceUrl $AppId
        if ($portrait -and -not $candidates.Contains($portrait)) { [void]$candidates.Add($portrait) }
    }
    $cached = ''
    $remoteFallback = ''
    foreach ($candidate in $candidates) {
        $saved = Cache-CoverFile $candidate ([string]$Game.id) -SkipLookup:$SkipLookup
        if ($saved -and $saved.StartsWith('/covers/')) { $cached = $saved; break }
        if ($saved -match '^https://' -and -not $remoteFallback) { $remoteFallback = $saved }
    }
    if (-not $cached) { $cached = $remoteFallback }
    if (-not $cached -and -not $SkipLookup) {
        foreach ($candidate in $candidates) {
            if (Test-CoverUrlReachable $candidate) { $cached = $candidate; break }
        }
    }
    if (-not $cached) { throw 'That image could not be saved.' }
    $Game.cover = $cached
    if ($AppId -and -not $Game.appId) { $Game.appId = [string]$AppId }
    if ($AppId -and [string]$Game.platform -eq 'manual') { $Game.platform = 'steam' }
    Mark-GameHasCover $Game
}

function Pick-CoverSearchHit {
    param([string]$Name, $Hits)
    $needle = Normalize-GameName $Name
    if (-not $needle) { return $null }
    $exact = $null
    $fuzzy = $null
    $firstTrusted = $null
    foreach ($hit in @($Hits)) {
        if (-not $hit -or -not $hit.image -or [string]$hit.image -notmatch '^https://') { continue }
        $source = [string]$hit.source
        if (-not $firstTrusted -and ($source -eq 'epic' -or $source -eq 'web' -or $source -eq 'alias')) { $firstTrusted = $hit }
        $hitName = [string]$hit.name
        $hitKey = Normalize-GameName $hitName
        if (-not $hitKey) { continue }
        if ($hitKey -eq $needle) { $exact = $hit; break }
        if (-not $fuzzy -and (Test-CoverTitleMatch $Name $hitName)) { $fuzzy = $hit }
    }
    if ($exact) { return $exact }
    if ($fuzzy) { return $fuzzy }
    # Epic product pages can return one good image with a section slug title.
    if ($firstTrusted -and ([string]$firstTrusted.source -eq 'epic' -or [string]$firstTrusted.source -eq 'alias')) { return $firstTrusted }
    return $null
}

function Get-KnownCoverOverride {
    param([string]$Name, [string]$AppId, [string]$Platform)
    $name = $(if ($Name) { $Name.Trim() } else { '' })
    $appId = $(if ($AppId) { [string]$AppId } else { '' })
    $key = Normalize-GameName $name

    if ($appId -eq '730' -or $key -eq 'counterstrike2' -or $key -eq 'cs2') {
        return [ordered]@{ name = 'Counter-Strike 2'; appId = '730'; image = (Get-SteamCoverUrl '730'); source = 'alias' }
    }
    if ($appId -eq '218' -or $key -eq 'sourcesdkbase2007' -or $name -match '(?i)source sdk base 2007') {
        # App 218 has no store art (appdetails success=false, CDN header 404). Half-Life 2 is the SDK's base game.
        return [ordered]@{ name = 'Source SDK Base 2007'; appId = '218'; image = (Get-SteamPresenceUrl '220'); source = 'alias' }
    }
    if ($key -eq 'fivem' -or $name -match '(?i)^fivem\b') {
        return [ordered]@{
            name = 'FiveM'
            appId = ''
            image = 'https://commons.wikimedia.org/wiki/Special:FilePath/FiveM-Logo.png'
            source = 'alias'
        }
    }
    if ($key -eq 'fortnite' -or $name -match '(?i)^fortnite') {
        return [ordered]@{
            name = 'Fortnite'
            appId = ''
            image = 'https://cdn2.unrealengine.com/en-fn-og-42-10-c1sx-egs-launcher-blade-1200x1600-1200x1600-6e74a083a5cd.jpg'
            source = 'alias'
        }
    }
    if ($key -eq 'minecraft' -or $name -match '(?i)^minecraft$') {
        return [ordered]@{
            name = 'Minecraft'
            appId = ''
            image = 'https://commons.wikimedia.org/wiki/Special:FilePath/Minecraft_Key-art.png'
            source = 'alias'
        }
    }
    return $null
}

function Test-GameCoverPresent {
    param($Game)
    if (Test-GameCoverReady $Game) { return $true }
    if (-not $Game -or -not $Game.cover) { return $false }
    $cover = [string]$Game.cover
    if ($cover.StartsWith('/covers/')) { return $false }
    if ($cover -notmatch '^https://') { return $false }
    # A stored remote URL only counts when it still returns an image.
    return (Test-CoverUrlReachable $cover)
}

function Get-GameCoverFlag {
    param($Game, [string]$Name)
    if (-not $Game -or -not $Name) { return $false }
    try {
        $prop = $Game.PSObject.Properties[$Name]
        if ($prop -and $null -ne $prop.Value) { return [bool]$prop.Value }
    } catch {}
    return $false
}

function Set-GameCoverFlag {
    param($Game, [string]$Name, [bool]$Value)
    if (-not $Game -or -not $Name) { return }
    Set-NoteProperty $Game $Name $Value
}

function Mark-GameHasCover {
    param($Game)
    if (-not $Game) { return }
    Set-GameCoverFlag $Game 'hasCover' $true
    Set-GameCoverFlag $Game 'coverSkip' $false
}

function Mark-GameCoverSkipped {
    param($Game)
    if (-not $Game) { return }
    if (Test-GameCoverReady $Game) {
        Mark-GameHasCover $Game
        return
    }
    Set-GameCoverFlag $Game 'hasCover' $false
    Set-GameCoverFlag $Game 'coverSkip' $true
}

function Sync-GameCoverFlags {
    param($Game)
    if (-not $Game) { return $false }
    $changed = $false
    $ready = $false
    try { $ready = [bool](Test-GameCoverReady $Game) } catch { $ready = $false }
    if ($ready) {
        if (-not (Get-GameCoverFlag $Game 'hasCover') -or (Get-GameCoverFlag $Game 'coverSkip')) { $changed = $true }
        Mark-GameHasCover $Game
        return $changed
    }

    $cover = ''
    try { if ($Game.cover) { $cover = [string]$Game.cover } } catch { $cover = '' }
    $hasCover = Get-GameCoverFlag $Game 'hasCover'
    $coverSkip = Get-GameCoverFlag $Game 'coverSkip'

    # A saved remote URL still counts as a cover. Dead local cache files do not.
    if ($hasCover) {
        if (-not $cover -or $cover.StartsWith('/covers/')) {
            Set-GameCoverFlag $Game 'hasCover' $false
            $hasCover = $false
            $changed = $true
        }
    } elseif (-not $Game.PSObject.Properties['hasCover']) {
        Set-GameCoverFlag $Game 'hasCover' $false
        $changed = $true
    }

    if ($coverSkip -and $hasCover) {
        Set-GameCoverFlag $Game 'coverSkip' $false
        $changed = $true
    } elseif (-not $Game.PSObject.Properties['coverSkip']) {
        Set-GameCoverFlag $Game 'coverSkip' $false
        $changed = $true
    }
    return $changed
}

function Test-GameNeedsCoverSearch {
    param($Game)
    if (-not $Game) { return $false }
    if (-not $script:CoverFlagsSynced) { [void](Sync-GameCoverFlags $Game) }
    if (Get-GameCoverFlag $Game 'hasCover') { return $false }
    if (Get-GameCoverFlag $Game 'coverSkip') {
        # Known fallbacks (Fortnite, FiveM, CS2, Source SDK Base 2007, Minecraft) still get a retry.
        $alias = $null
        try { $alias = Get-KnownCoverOverride ([string]$Game.name) ([string]$Game.appId) ([string]$Game.platform) } catch { $alias = $null }
        if ($alias -and $alias.image) { return $true }
        return $false
    }
    return $true
}

function Test-CoverFillShouldYield {
    param([datetime]$Started, [int]$BudgetMs)
    if (Get-Command Drain-PlaylogClients -ErrorAction SilentlyContinue) {
        try { [void](Drain-PlaylogClients -Limit 8) } catch {}
    }
    if ($BudgetMs -gt 0 -and ((Get-Date) - $Started).TotalMilliseconds -ge $BudgetMs) { return $true }
    if (Get-Command Test-PlaylogClientsWaiting -ErrorAction SilentlyContinue) {
        if (Test-PlaylogClientsWaiting) { return $true }
    }
    return $false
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

function Ensure-CoverRetryState {
    if (-not $script:CoverRetry) { $script:CoverRetry = @{} }
    if (-not $script:CoverRetryMax) { $script:CoverRetryMax = 4 }
}

function Get-CoverRetryDelaySeconds {
    param([int]$Attempts)
    if ($Attempts -le 1) { return 20 }
    if ($Attempts -eq 2) { return 90 }
    if ($Attempts -eq 3) { return 240 }
    return 720
}

function Register-CoverRetry {
    param([string]$Key)
    if (-not $Key) { return }
    Ensure-CoverRetryState
    $attempts = 1
    if ($script:CoverRetry.ContainsKey($Key) -and $script:CoverRetry[$Key]) {
        try { $attempts = [int]$script:CoverRetry[$Key].attempts + 1 } catch { $attempts = 1 }
    }
    $delay = Get-CoverRetryDelaySeconds $attempts
    $script:CoverRetry[$Key] = @{
        attempts = $attempts
        nextAt = (Get-Date).AddSeconds($delay)
    }
}

function Clear-CoverRetry {
    param([string]$Key)
    Ensure-CoverRetryState
    if ($Key -and $script:CoverRetry.ContainsKey($Key)) {
        $script:CoverRetry.Remove($Key)
    }
}

function Test-CoverRetryWaiting {
    param([string]$Key)
    if (-not $Key) { return $false }
    Ensure-CoverRetryState
    if (-not $script:CoverRetry.ContainsKey($Key)) { return $false }
    $entry = $script:CoverRetry[$Key]
    if (-not $entry) { return $false }
    $attempts = 0
    try { $attempts = [int]$entry.attempts } catch { $attempts = 0 }
    if ($attempts -ge [int]$script:CoverRetryMax) { return $false }
    try { return (Get-Date) -lt [datetime]$entry.nextAt } catch { return $false }
}

function Test-CoverRetryExhausted {
    param([string]$Key)
    if (-not $Key) { return $false }
    Ensure-CoverRetryState
    if (-not $script:CoverRetry.ContainsKey($Key)) { return $false }
    $entry = $script:CoverRetry[$Key]
    if (-not $entry) { return $false }
    try { return [int]$entry.attempts -ge [int]$script:CoverRetryMax } catch { return $false }
}

function Test-CoverRetryDueNow {
    Ensure-CoverRetryState
    foreach ($key in @($script:CoverRetry.Keys)) {
        if (Test-CoverRetryWaiting $key) { continue }
        if (Test-CoverRetryExhausted $key) { continue }
        $entry = $script:CoverRetry[$key]
        if (-not $entry) { continue }
        try {
            if ((Get-Date) -ge [datetime]$entry.nextAt) { return $true }
        } catch {}
    }
    return $false
}

function Test-CoverRetryPending {
    Ensure-CoverRetryState
    foreach ($key in @($script:CoverRetry.Keys)) {
        if (Test-CoverRetryExhausted $key) { continue }
        if ($script:CoverRetry[$key]) { return $true }
    }
    return $false
}

function Test-GameCoverUsable {
    param($Game)
    if (Test-GameCoverReady $Game) { return $true }
    if (-not $Game -or -not $Game.cover) { return $false }
    $cover = [string]$Game.cover
    if ($cover -notmatch '^https://') { return $false }
    if (-not $script:CoverReachCache) { $script:CoverReachCache = @{} }
    if ($script:CoverReachCache.ContainsKey($cover)) { return [bool]$script:CoverReachCache[$cover] }
    $ok = Test-CoverUrlReachable $cover
    $script:CoverReachCache[$cover] = $ok
    return $ok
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
    $dirty = $false
    $started = Get-Date
    $script:CoverFillStarted = $started
    $script:CoverFillBudgetMs = $BudgetMs
    $pending = New-Object System.Collections.Generic.List[object]
    if (-not $script:CoverQuickTried) { $script:CoverQuickTried = @{} }
    if (-not $script:CoverMissCache) { $script:CoverMissCache = @{} }
    Ensure-CoverRetryState

    if (-not $script:CoverFlagsSynced) {
        foreach ($game in @($script:Store.games)) {
            if (Sync-GameCoverFlags $game) { $dirty = $true }
        }
        $script:CoverFlagsSynced = $true
    }

    foreach ($game in @($script:Store.games)) {
        # hasCover true means this title already has a saved cover — never search it again.
        if (-not (Test-GameNeedsCoverSearch $game)) { $skipped++; continue }
        $missKey = Get-CoverMissKey $game
        if ($Quick -and $script:CoverQuickTried.ContainsKey($missKey)) { $skipped++; continue }
        # Timeouts wait on a short backoff. They are not 12h misses and not coverSkip.
        if (Test-CoverRetryWaiting $missKey) { $skipped++; continue }
        if (Test-CoverRetryExhausted $missKey) { $skipped++; continue }
        if ((-not $Quick) -and (Test-CoverMissCached $missKey)) { $skipped++; continue }
        [void]$pending.Add($game)
    }
    $remaining = $pending.Count
    $skipLookup = [bool]$Quick

    foreach ($game in $pending) {
        if ($Limit -gt 0 -and $considered -ge $Limit) { break }
        if (Test-CoverFillShouldYield $started $BudgetMs) { break }

        $considered++
        $missKey = Get-CoverMissKey $game
        if ($Quick) { $script:CoverQuickTried[$missKey] = $true }
        $applied = $false
        $appId = ''
        if ($game.appId) { $appId = [string]$game.appId }
        $platform = ''
        try { $platform = [string]$game.platform } catch { $platform = '' }

        if ($game.cover -and ([string]$game.cover -match '^https://')) {
            try {
                $cached = Cache-CoverFile ([string]$game.cover) ([string]$game.id) -SkipLookup:$skipLookup
                if ($cached -and $cached.StartsWith('/covers/')) {
                    $game.cover = $cached
                    Mark-GameHasCover $game
                    Clear-CoverRetry $missKey
                    $applied = $true
                    $filled++
                    $dirty = $true
                }
            } catch { $applied = $false }
        }

        if (-not $applied -and $appId -match '^\d+$') {
            $steamUrls = @(
                (Get-SteamCoverUrl $appId),
                (Get-SteamPresenceUrl $appId)
            )
            if (-not $Quick) {
                $steamUrls += ("https://cdn.cloudflare.steamstatic.com/steam/apps/$appId/capsule_616x353.jpg")
            }
            foreach ($steamUrl in $steamUrls) {
                if (-not $steamUrl) { continue }
                if (Test-CoverFillShouldYield $started $BudgetMs) { break }
                try {
                    Set-RemoteCover $game $steamUrl $appId -SkipLookup
                    Mark-GameHasCover $game
                    Clear-CoverRetry $missKey
                    $applied = $true
                    $filled++
                    $dirty = $true
                    break
                } catch { $applied = $false }
            }
        }

        if (-not $applied) {
            $alias = Get-KnownCoverOverride ([string]$game.name) $appId $platform
            if ($alias -and $alias.image) {
                try {
                    $aliasApp = ''
                    if ($alias.appId) { $aliasApp = [string]$alias.appId }
                    Set-RemoteCover $game ([string]$alias.image) $aliasApp -SkipLookup
                    Mark-GameHasCover $game
                    Clear-CoverRetry $missKey
                    $applied = $true
                    $filled++
                    $dirty = $true
                } catch { $applied = $false }
            }
        }

        if ($applied) { continue }
        if (Test-CoverFillShouldYield $started $BudgetMs) { break }

        $hits = @()
        $script:CoverLookupFailed = $false
        $script:CoverSearchYielded = $false
        try {
            # Do not StopOnFirst: a Steam miss-hit (FiveM → Five More Minutes) used to hide later sources.
            if ($Quick) {
                # Boot/quick pass: one Steam name search only. Epic/GOG/web wait for the full pass.
                $hits = @(Search-SteamCovers ([string]$game.name) 2 4)
            } else {
                $hits = @(Search-GameCovers -Query ([string]$game.name) -Platform $platform)
            }
        } catch {
            $hits = @()
            $script:CoverLookupFailed = $true
        }
        $lookupFailed = [bool]$script:CoverLookupFailed -or [bool]$script:CoverSearchYielded
        $chosen = Pick-CoverSearchHit ([string]$game.name) $hits
        if (-not $chosen) {
            if ($script:CoverSearchYielded) { break }
            # Timeouts stay retryable with a capped backoff. Only a completed empty full lookup marks coverSkip.
            if ($lookupFailed -or $Quick) {
                if (-not $Quick) { Register-CoverRetry $missKey }
            } else {
                Mark-GameCoverSkipped $game
                Clear-CoverRetry $missKey
                $dirty = $true
            }
            $skipped++
            continue
        }
        try {
            $chosenApp = ''
            if ($chosen.appId) { $chosenApp = [string]$chosen.appId }
            Set-RemoteCover $game ([string]$chosen.image) $chosenApp -SkipLookup
            Mark-GameHasCover $game
            Clear-CoverRetry $missKey
            $filled++
            $dirty = $true
        } catch {
            Register-CoverRetry $missKey
            $skipped++
        }
    }
    $untried = 0
    $unresolved = 0
    $waiting = 0
    foreach ($game in @($script:Store.games)) {
        $needsSearch = Test-GameNeedsCoverSearch $game
        if (-not (Get-GameCoverFlag $game 'hasCover')) { $unresolved++ }
        if (-not $needsSearch) { continue }
        $missKey = Get-CoverMissKey $game
        if (Test-CoverRetryExhausted $missKey) { continue }
        if (Test-CoverRetryWaiting $missKey) { $waiting++; continue }
        if ((-not $Quick) -and (Test-CoverMissCached $missKey)) { continue }
        if ($Quick) {
            if (-not $script:CoverQuickTried.ContainsKey($missKey)) { $untried++ }
        } else {
            $untried++
        }
    }
    $remaining = $untried
    if ($filled -gt 0 -or $dirty) {
        $script:CoverDirIndex = $null
        $script:CoverImageOkCache = @{}
        Save-Store -SkipStats
    }
    [ordered]@{ filled = $filled; skipped = $skipped; remaining = $remaining; waiting = $waiting; unresolved = $unresolved; considered = $considered }
}
