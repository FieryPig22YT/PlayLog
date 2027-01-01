function Fold-CoverText {
    param([string]$Text)
    if (-not $Text) { return '' }
    $formD = $Text.Normalize([Text.NormalizationForm]::FormD)
    $chars = New-Object System.Text.StringBuilder
    foreach ($ch in $formD.ToCharArray()) {
        if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$chars.Append($ch)
        }
    }
    return $chars.ToString()
}

function Convert-CoverNumberToken {
    param([string]$Token)
    switch ($Token) {
        'ii' { return '2' }
        'iii' { return '3' }
        'iv' { return '4' }
        'vi' { return '6' }
        'vii' { return '7' }
        'viii' { return '8' }
        'ix' { return '9' }
        'xi' { return '11' }
        'xii' { return '12' }
        default { return $Token }
    }
}

function Get-CoverAliasName {
    param([string]$Name)
    $key = ''
    try { $key = (Fold-CoverText $Name).ToLowerInvariant() } catch { $key = ([string]$Name).ToLowerInvariant() }
    $key = [regex]::Replace($key, '[^a-z0-9]+', '')
    switch ($key) {
        'gtav' { return 'Grand Theft Auto V' }
        'gta5' { return 'Grand Theft Auto V' }
        'gta' { return 'Grand Theft Auto V' }
        'rdr2' { return 'Red Dead Redemption 2' }
        'cs2' { return 'Counter-Strike 2' }
        'csgo' { return 'Counter-Strike 2' }
        'lol' { return 'League of Legends' }
        'wow' { return 'World of Warcraft' }
        'ffxiv' { return 'Final Fantasy XIV' }
        'ff14' { return 'Final Fantasy XIV' }
        're4' { return 'Resident Evil 4' }
        'rainbowsix' { return 'Rainbow Six Siege' }
        'cod' { return 'Call of Duty' }
        'warzone' { return 'Call of Duty Warzone' }
        'minecraftforwindows' { return 'Minecraft' }
        'minecraftwindows' { return 'Minecraft' }
        'minecraftlauncher' { return 'Minecraft' }
        'minecraftpreviewforwindows' { return 'Minecraft' }
        'robloxplayer' { return 'Roblox' }
        'robloxplayerbeta' { return 'Roblox' }
        default { return '' }
    }
}

function Split-CoverCompactName {
    param([string]$Name)
    if (-not $Name) { return '' }
    $text = [regex]::Replace($Name, '([a-z])([A-Z])', '$1 $2')
    $text = [regex]::Replace($text, '([A-Za-z])([0-9])', '$1 $2')
    $text = [regex]::Replace($text, '([0-9])([A-Za-z])', '$1 $2')
    return $text.Trim()
}

function Get-CoverMatchQueries {
    param([string]$Name)
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($item in @($Name, (Split-CoverCompactName $Name), (Get-CoverAliasName $Name))) {
        $text = $(if ($item) { ([string]$item).Trim() } else { '' })
        if ($text.Length -ge 2 -and -not $list.Contains($text)) { [void]$list.Add($text) }
    }
    return $list
}

function Step-CoverLookupClients {
    # Finish the current lookup, but answer waiting library requests between store calls.
    if (Get-Command Drain-PlaylogClients -ErrorAction SilentlyContinue) {
        try { [void](Drain-PlaylogClients -Limit 8) } catch {}
    }
}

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
    $raw = $(if ($Name) { $Name.Trim() } else { '' })
    if ($raw.Length -ge 2 -and -not $list.Contains($raw)) { $list.Add($raw) }
    Add-CoverQuery $Name
    Add-CoverQuery (Split-CoverCompactName $Name)
    Add-CoverQuery (Get-CoverAliasName $Name)
    Add-CoverQuery (Fold-CoverText $Name)
    $enDash = [string][char]0x2013
    Add-CoverQuery ([regex]::Replace($Name, ('[:\-' + $enDash + ']'), ' '))
    foreach ($sep in @(':', ' - ', (' ' + $enDash + ' '))) {
        $idx = $Name.IndexOf($sep)
        if ($idx -gt 2) { Add-CoverQuery $Name.Substring(0, $idx) }
    }
    $stripped = [regex]::Replace($Name, '(?i)\b(game of the year|goty|definitive|remastered|remake|edition|deluxe|ultimate|complete|enhanced|anniversary)\b', ' ')
    Add-CoverQuery $stripped
    # Keep store lookups short, but always keep a split or alias query when the raw name needs it.
    $alias = Get-CoverAliasName $Name
    $split = Split-CoverCompactName $Name
    $keep = New-Object System.Collections.Generic.List[string]
    foreach ($item in @($raw, $split, $alias)) {
        $text = $(if ($item) { ([string]$item).Trim() } else { '' })
        if ($text.Length -ge 2 -and -not $keep.Contains($text)) { [void]$keep.Add($text) }
    }
    foreach ($item in $list) {
        if ($keep.Count -ge 3) { break }
        if ($item -and -not $keep.Contains($item)) { [void]$keep.Add($item) }
    }
    return $keep
}

function Get-CoverSearchCache {
    if (-not $script:CoverSearchCache) { $script:CoverSearchCache = @{} }
    return $script:CoverSearchCache
}

function Get-CachedCoverSearch {
    param([string]$Key)
    $cache = Get-CoverSearchCache
    if (-not $Key -or -not $cache.ContainsKey($Key)) { return $null }
    $entry = $cache[$Key]
    if (-not $entry) { return $null }
    try {
        if (((Get-Date) - [datetime]$entry.at).TotalMinutes -ge 30) {
            $cache.Remove($Key)
            return $null
        }
    } catch { return $null }
    return $entry.hits
}

function Set-CachedCoverSearch {
    param([string]$Key, $Hits)
    if (-not $Key) { return }
    $cache = Get-CoverSearchCache
    $rows = New-Object System.Collections.Generic.List[object]
    if ($Hits) {
        if ($Hits -is [System.Collections.IDictionary]) { [void]$rows.Add($Hits) }
        else { foreach ($hit in $Hits) { if ($hit) { [void]$rows.Add($hit) } } }
    }
    $cache[$Key] = @{ at = Get-Date; hits = $rows.ToArray() }
}

function Test-CoverLookupTimeout {
    param($ErrorRecord)
    $text = ''
    try { $text = [string]$ErrorRecord.Exception.Message } catch { $text = [string]$ErrorRecord }
    return [bool]($text -match '(?i)timeout|timed out|canceled|cancelled|task was canceled')
}

function Test-CoverAddonName {
    param([string]$Name)
    if (-not $Name) { return $false }
    return [bool]($Name -match '(?i)\b(soundtrack|ost|demo|artbook|upgrade|dlc|season pass|year pass|texture pack|starter pack|bundle|dedicated server|\bsdk\b|toolkit|redkit|benchmark|donation|ranked access|operators|creation kit|script extender|skse|audiobook|player profiles)\b')
}

function Get-CoverNameTokens {
    param([string]$Name)
    if (-not $Name) { return @() }
    $text = (Fold-CoverText ([string]$Name)).ToLowerInvariant()
    $marks = [string][char]0x00AE + [char]0x2122 + [char]0x00A9
    $text = [regex]::Replace($text, ('[' + $marks + ']'), '')
    $tokens = @([regex]::Matches($text, '[a-z0-9]+') | ForEach-Object { Convert-CoverNumberToken $_.Value })
    return $tokens
}

function Get-CoverMatchKey {
    param([string]$Name)
    if (-not $Name) { return '' }
    $text = (Fold-CoverText ([string]$Name)).ToLowerInvariant()
    $marks = [string][char]0x00AE + [char]0x2122 + [char]0x00A9
    $text = [regex]::Replace($text, ('[' + $marks + ']'), '')
    return ([regex]::Replace($text, '[^a-z0-9]+', ''))
}

function Get-CoverIgnoreTokens {
    return @{
        'the' = $true; 'a' = $true; 'of' = $true; 'and' = $true
        'game' = $true; 'edition' = $true; 'goty' = $true; 'definitive' = $true
        'remastered' = $true; 'remake' = $true; 'deluxe' = $true; 'ultimate' = $true
        'complete' = $true; 'enhanced' = $true; 'anniversary' = $true; 'video' = $true
        'year' = $true; 'directors' = $true; 'director' = $true; 'cut' = $true
        'special' = $true; 'gold' = $true
    }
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
    $cacheKey = 'steam|' + ([string]$Query).ToLowerInvariant() + '|' + $TimeoutSec + '|' + $Cap
    $cached = Get-CachedCoverSearch $cacheKey
    if ($null -ne $cached) { return $cached }
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($term in @(Get-CoverQueries $Query)) {
        Step-CoverLookupClients
        try { Search-SteamCoverTerm $term $list $seen $TimeoutSec ([Math]::Max($Cap, $list.Count + 4)) } catch {
            $script:CoverLookupFailed = $true
        }
        if (Pick-CoverSearchHit $Query $list.ToArray()) { break }
    }
    if (-not $script:CoverLookupFailed -and -not $script:CoverSearchYielded) { Set-CachedCoverSearch $cacheKey $list }
    return $list
}

function Search-GogCoverTerm {
    param([string]$Query, $List, $Seen, [int]$TimeoutSec = 8, [int]$Cap = 12)
    $query = $(if ($Query) { $Query.Trim() } else { '' })
    if ($query.Length -lt 2) { return }
    # The old embed.gog.com ajax search now returns an empty product list.
    $url = 'https://catalog.gog.com/v1/catalog?limit=8&query=like:' + [Uri]::EscapeDataString($query)
    $response = Invoke-RestMethod -Uri $url -TimeoutSec $TimeoutSec
    foreach ($item in @($response.products)) {
        if (-not $item -or -not $item.title) { continue }
        $id = ''
        try { $id = [string]$item.id } catch { $id = '' }
        if (-not $id) { $id = [string]$item.title }
        $key = 'gog:' + $id
        if ($Seen.ContainsKey($key)) { continue }
        $image = ''
        foreach ($field in @('coverVertical', 'coverHorizontal', 'galaxyBackgroundImage', 'logo')) {
            try {
                if ($item.$field -and ([string]$item.$field -match '^https://')) {
                    $image = [string]$item.$field
                    break
                }
            } catch {}
        }
        if (-not $image) { continue }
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
    $cacheKey = 'gog|' + ([string]$Query).ToLowerInvariant() + '|' + $TimeoutSec + '|' + $Cap
    $cached = Get-CachedCoverSearch $cacheKey
    if ($null -ne $cached) { return $cached }
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($term in @(Get-CoverQueries $Query)) {
        Step-CoverLookupClients
        try { Search-GogCoverTerm $term $list $seen $TimeoutSec ([Math]::Max($Cap, $list.Count + 4)) } catch { $script:CoverLookupFailed = $true }
        if (Pick-CoverSearchHit $Query $list.ToArray()) { break }
    }
    if (-not $script:CoverLookupFailed -and -not $script:CoverSearchYielded) { Set-CachedCoverSearch $cacheKey $list }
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
        } catch {
            if (Test-CoverLookupTimeout $_) { $script:CoverLookupFailed = $true }
            continue
        }
        $pages = @()
        if ($response.pages) { $pages = @($response.pages) }
        elseif ($response) { $pages = @($response) }
        $rootProduct = ''
        try { if ($response.productName) { $rootProduct = [string]$response.productName } } catch { $rootProduct = '' }
        $slugMatchesQuery = ($candidate -eq (Convert-ToEpicSlug $query))
        foreach ($page in $pages) {
            $title = Get-EpicCoverTitle $page $(if ($rootProduct) { $rootProduct } elseif ($slugMatchesQuery) { $query } else { $query })
            if (-not $title) { $title = $query }
            if ($slugMatchesQuery -and ($title.Length -lt 3 -or $title -match '^(?i)(og|home|about|index|faq)$')) { $title = $query }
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
    $cacheKey = 'epic|' + ([string]$Query).ToLowerInvariant() + '|' + $TimeoutSec + '|' + $Cap
    $cached = Get-CachedCoverSearch $cacheKey
    if ($null -ne $cached) { return $cached }
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($term in @(Get-CoverQueries $Query)) {
        Step-CoverLookupClients
        try { Search-EpicCoverTerm $term $list $seen $TimeoutSec ([Math]::Max($Cap, $list.Count + 4)) } catch { $script:CoverLookupFailed = $true }
        if (Pick-CoverSearchHit $Query $list.ToArray()) { break }
    }
    if (-not $script:CoverLookupFailed -and -not $script:CoverSearchYielded) { Set-CachedCoverSearch $cacheKey $list }
    return $list
}

function Test-CoverTitleMatch {
    param([string]$Query, [string]$HitName)
    return ((Get-CoverTitleScore $Query $HitName) -ge 55)
}

function Test-CoverSequelExtra {
    param($QueryCore, $HitCore)
    $queryNums = @{}
    foreach ($token in @($QueryCore)) {
        if ($token -match '^\d+$') { $queryNums[$token] = $true }
    }
    foreach ($token in @($HitCore)) {
        if ($token -match '^\d+$' -and -not $queryNums.ContainsKey($token)) { return $true }
    }
    return $false
}

function Get-CoverTitleScoreOne {
    param([string]$Query, [string]$HitName)
    $needle = Get-CoverMatchKey $Query
    $hitKey = Get-CoverMatchKey $HitName
    if (-not $needle -or -not $hitKey) { return 0 }
    if ($hitKey -eq $needle) { return 100 }
    if ((Test-CoverAddonName $HitName) -and -not (Test-CoverAddonName $Query)) { return 0 }

    # Compact launcher folders such as SeaOfThieves still match "Sea of Thieves: 2026 Edition".
    if ($needle.Length -ge 8 -and $hitKey.StartsWith($needle)) {
        $rest = $hitKey.Substring($needle.Length)
        $rest = [regex]::Replace($rest, '(goty|definitive|remastered|remake|edition|deluxe|ultimate|complete|enhanced|anniversary|special|gameof theyear)', '')
        $rest = [regex]::Replace($rest, '\d+', '')
        if (-not $rest) { return 88 }
    }

    $queryTokens = @(Get-CoverNameTokens $Query)
    $hitTokens = @(Get-CoverNameTokens $HitName)
    if ($queryTokens.Count -eq 0 -or $hitTokens.Count -eq 0) { return 0 }

    $ignore = Get-CoverIgnoreTokens
    $queryCore = @($queryTokens | Where-Object { -not $ignore.ContainsKey($_) })
    $hitCore = @($hitTokens | Where-Object { -not $ignore.ContainsKey($_) })
    if ($queryCore.Count -eq 0) { $queryCore = $queryTokens }
    if ($hitCore.Count -eq 0) { $hitCore = $hitTokens }

    # "GTA V" and "Grand Theft Auto 5" share a trailing numeral after roman folding.
    if ($queryCore.Count -ge 1 -and $hitCore.Count -ge 1) {
        $qLast = [string]$queryCore[$queryCore.Count - 1]
        $hLast = [string]$hitCore[$hitCore.Count - 1]
        if ($qLast -eq 'v') { $queryCore[$queryCore.Count - 1] = '5'; $qLast = '5' }
        if ($hLast -eq 'v' -and $qLast -eq '5') { $hitCore[$hitCore.Count - 1] = '5' }
    }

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
    if ($missing -eq 0 -and $extra -eq 0) { return 90 }

    $prefix = $true
    if ($queryCore.Count -gt $hitCore.Count) { $prefix = $false }
    else {
        for ($i = 0; $i -lt $queryCore.Count; $i++) {
            if ($queryCore[$i] -ne $hitCore[$i]) { $prefix = $false; break }
        }
    }
    $suffix = $true
    if ($queryCore.Count -gt $hitCore.Count) { $suffix = $false }
    else {
        $offset = $hitCore.Count - $queryCore.Count
        for ($i = 0; $i -lt $queryCore.Count; $i++) {
            if ($queryCore[$i] -ne $hitCore[$offset + $i]) { $suffix = $false; break }
        }
    }
    if (-not $prefix -and -not $suffix) { return 0 }
    if ($extra -gt 4) { return 0 }
    if ($prefix -and (Test-CoverSequelExtra $queryCore $hitCore)) { return 0 }
    # A one-word title such as Minecraft must not take a longer distinct game (Minecraft Dungeons).
    if ($prefix -and $queryCore.Count -lt 2 -and $extra -gt 0) { return 0 }

    # One-word queries only match a longer title when Pick can see it is unique.
    if ($queryCore.Count -lt 2) {
        if ($suffix -and $needle.Length -ge 6) { return 64 }
        if ($prefix) { return 55 }
        return 0
    }
    if ($prefix) { return [Math]::Max(60, 78 - $extra) }
    # Publisher prefixes such as "Tom Clancy's Rainbow Six Siege".
    if ($suffix -and $extra -le 3) { return [Math]::Max(60, 70 - $extra) }
    return 0
}

function Get-CoverTitleScore {
    param([string]$Query, [string]$HitName)
    $best = 0
    foreach ($variant in @(Get-CoverMatchQueries $Query)) {
        $score = Get-CoverTitleScoreOne $variant $HitName
        if ($score -gt $best) { $best = $score }
    }
    return $best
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
        } catch {
            if (Test-CoverLookupTimeout $_) { $script:CoverLookupFailed = $true }
            continue
        }
        $pageTitle = $query
        if ($response.title) { $pageTitle = [string]$response.title }
        # FiveM redirects to "Grand Theft Auto modding"; do not accept that unrelated screenshot.
        $pageScore = [Math]::Max((Get-CoverTitleScore $query $pageTitle), (Get-CoverTitleScore $title $pageTitle))
        if ($pageScore -lt 55) { continue }
        $image = ''
        if ($response.originalimage -and $response.originalimage.source) { $image = [string]$response.originalimage.source }
        elseif ($response.thumbnail -and $response.thumbnail.source) { $image = [string]$response.thumbnail.source }
        if ($image) { Add-WebCoverHit $List $Seen $pageTitle $image $Cap }
        if ($List.Count -ge $Cap) { break }

        # Summaries for Fortnite / Minecraft often have no lead image. Use the page media list.
        try {
            $mediaUrl = 'https://en.wikipedia.org/api/rest_v1/page/media-list/' + [Uri]::EscapeDataString($pageTitle.Replace(' ', '_'))
            $media = Invoke-RestMethod -Uri $mediaUrl -TimeoutSec $TimeoutSec -Headers @{ 'Api-User-Agent' = 'Playlog/1.0 (local game library)' }
            $addedMedia = 0
            foreach ($item in @($media.items)) {
                if ($List.Count -ge $Cap -or $addedMedia -ge 2) { break }
                if (-not $item) { continue }
                $src = ''
                try { $src = [string](@($item.srcset)[0].src) } catch { $src = '' }
                if (-not $src) { continue }
                $fileTitle = [string]$item.title
                if ($fileTitle -match '(?i)\.(svg)$' -and $src -notmatch '(?i)\.(png|jpg|jpeg|webp)(\?|$)') { continue }
                if ($src -match '(?i)(icon|flag|commons-logo|wiki\.png|edit-icon|map_of)') { continue }
                # Keep the Wikipedia page title so a matching article can still be picked.
                Add-WebCoverHit $List $Seen $pageTitle $src $Cap
                $addedMedia++
            }
        } catch {
            if (Test-CoverLookupTimeout $_) { $script:CoverLookupFailed = $true }
        }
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
    $cacheKey = 'web|' + ([string]$Query).ToLowerInvariant() + '|' + $TimeoutSec + '|' + $Cap
    $cached = Get-CachedCoverSearch $cacheKey
    if ($null -ne $cached) { return $cached }
    $list = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    # Full-name Wikipedia lookup is enough; extra prefix queries are slow and noisy.
    $terms = @(Get-CoverQueries $Query)
    foreach ($term in $terms) {
        Step-CoverLookupClients
        try { Search-WebCoverTerm $term $list $seen $TimeoutSec ([Math]::Max($Cap, $list.Count + 4)) } catch { $script:CoverLookupFailed = $true }
        if (Pick-CoverSearchHit $Query $list.ToArray()) { break }
    }
    if (-not $script:CoverLookupFailed -and -not $script:CoverSearchYielded) { Set-CachedCoverSearch $cacheKey $list }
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

    $alias = $null
    try { $alias = Get-KnownCoverOverride $Query '' $platform } catch { $alias = $null }
    if ($alias -and $alias.image) {
        [void](Add-CoverSearchHits $list $seen @($alias) ([Math]::Max($cap, 12)))
        if (Pick-CoverSearchHit $Query $list.ToArray()) { return $list }
    }

    # Prefer the game's own store first, then Steam, then other launchers, then the open web.
    if ($platform -eq 'epic' -or $platform -eq 'ea' -or $platform -eq 'ubisoft' -or $platform -eq 'riot') {
        try {
            [void](Add-CoverSearchHits $list $seen (Search-EpicCovers $Query $timeout $cap) ([Math]::Max($cap, 12)) -StopOnFirst:$StopOnFirst)
            if (Pick-CoverSearchHit $Query $list.ToArray()) { return $list }
        } catch { $script:CoverLookupFailed = $true }
    }
    if ($platform -eq 'gog') {
        try {
            [void](Add-CoverSearchHits $list $seen (Search-GogCovers $Query $timeout $cap) ([Math]::Max($cap, 12)) -StopOnFirst:$StopOnFirst)
            if (Pick-CoverSearchHit $Query $list.ToArray()) { return $list }
        } catch { $script:CoverLookupFailed = $true }
    }

    try {
        [void](Add-CoverSearchHits $list $seen (Search-SteamCovers $Query $timeout $cap) ([Math]::Max($cap, 12)) -StopOnFirst:$StopOnFirst)
        if (Pick-CoverSearchHit $Query $list.ToArray()) { return $list }
    } catch { $script:CoverLookupFailed = $true }

    if ($platform -ne 'epic' -and $platform -ne 'ea' -and $platform -ne 'ubisoft' -and $platform -ne 'riot') {
        try {
            [void](Add-CoverSearchHits $list $seen (Search-EpicCovers $Query $timeout $cap) ([Math]::Max($cap, 12)) -StopOnFirst:$StopOnFirst)
            if (Pick-CoverSearchHit $Query $list.ToArray()) { return $list }
        } catch { $script:CoverLookupFailed = $true }
    }
    if ($platform -ne 'gog') {
        try {
            [void](Add-CoverSearchHits $list $seen (Search-GogCovers $Query $timeout $cap) ([Math]::Max($cap, 12)) -StopOnFirst:$StopOnFirst)
            if (Pick-CoverSearchHit $Query $list.ToArray()) { return $list }
        } catch { $script:CoverLookupFailed = $true }
    }

    # Wikipedia/web is last-resort and relatively slow — skip during boot/quick fill.
    if (-not $Quick) {
        try {
            [void](Add-CoverSearchHits $list $seen (Search-WebCovers $Query $timeout $cap) ([Math]::Max($cap, 12)) -StopOnFirst:$StopOnFirst)
            if (Pick-CoverSearchHit $Query $list.ToArray()) { return $list }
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
    $needle = Get-CoverMatchKey $Name
    if (-not $needle) { return $null }
    $best = $null
    $bestScore = 0
    $bestLen = 9999
    $oneWordHits = New-Object System.Collections.Generic.List[object]
    $firstTrusted = $null
    $rows = New-Object System.Collections.Generic.List[object]
    if ($Hits) {
        if ($Hits -is [System.Collections.IDictionary] -or ($Hits.PSObject -and $Hits.PSObject.Properties['image'] -and -not ($Hits -is [System.Array]) -and -not ($Hits -is [System.Collections.IList]))) {
            [void]$rows.Add($Hits)
        } else {
            foreach ($hit in $Hits) { if ($hit) { [void]$rows.Add($hit) } }
        }
    }
    foreach ($hit in $rows) {
        if (-not $hit -or -not $hit.image -or [string]$hit.image -notmatch '^https://') { continue }
        $source = [string]$hit.source
        $hitName = [string]$hit.name
        if (-not $firstTrusted -and ($source -eq 'epic' -or $source -eq 'alias') -and ((Get-CoverTitleScore $Name $hitName) -ge 50 -or (Get-CoverMatchKey $hitName) -eq $needle)) {
            $firstTrusted = $hit
        }
        if (-not $hitName) { continue }
        $score = Get-CoverTitleScore $Name $hitName
        if ($score -le 0) { continue }
        if ($score -eq 55) {
            [void]$oneWordHits.Add($hit)
            continue
        }
        $len = $hitName.Length
        if ($score -gt $bestScore -or ($score -eq $bestScore -and $len -lt $bestLen)) {
            $best = $hit
            $bestScore = $score
            $bestLen = $len
        }
    }
    if ($best -and $bestScore -ge 60) { return $best }
    # Accept a one-word prefix only when every remaining candidate is the same title family.
    if ($oneWordHits.Count -eq 1) { return $oneWordHits[0] }
    if ($oneWordHits.Count -gt 1) {
        $keys = @{}
        foreach ($hit in $oneWordHits) { $keys[(Get-CoverMatchKey ([string]$hit.name))] = $true }
        if ($keys.Count -eq 1) { return $oneWordHits[0] }
    }
    if ($best) { return $best }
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
    # Editions only. Dungeons, Legends, Story Mode, and Education are different games.
    if ($key -match '^minecraft(for|windows|pc|launcher|preview|beta|java|bedrock|and|edition|\d+)*$') {
        return [ordered]@{
            name = 'Minecraft'
            appId = ''
            # Microsoft Store box art. The logo is centred, so it survives the wide card crop.
            image = 'https://store-images.s-microsoft.com/image/apps.42664.13510798885735219.3576178f-5830-46af-9837-7194db7781e8.b3e584ef-cdd4-4e1c-ad75-beebd48b7018?w=920&h=920&q=90'
            source = 'alias'
            bundled = 'cover-minecraft.png'
        }
    }
    if ($key -eq 'roblox' -or $name -match '(?i)^roblox\b') {
        return [ordered]@{
            name = 'Roblox'
            appId = ''
            image = 'https://upload.wikimedia.org/wikipedia/commons/1/1e/Roblox_Logo_2025.png'
            source = 'alias'
            bundled = 'cover-roblox.png'
        }
    }
    return $null
}

function Set-BundledCover {
    param($Game, [string]$FileName)
    if (-not $Game -or -not $FileName) { return $false }
    $source = Join-Path (Join-Path $script:Root 'web') $FileName
    if (-not (Test-Path -LiteralPath $source)) { return $false }
    $dir = Join-Path $script:DataDir 'covers'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $destName = [string]$Game.id + '-bundled.png'
    Copy-Item -LiteralPath $source -Destination (Join-Path $dir $destName) -Force
    $Game.cover = '/covers/' + $destName
    Mark-GameHasCover $Game
    return $true
}

function Set-MissingBundledCovers {
    # With no network the cover pass is skipped, but bundled art needs none. Lookups still run after reconnecting.
    if ($script:BundledCoversAt -and ((Get-Date) - $script:BundledCoversAt).TotalSeconds -lt 30) { return }
    $script:BundledCoversAt = Get-Date
    $placed = $false
    foreach ($game in @($script:Store.games)) {
        if (Test-GameCoverReady $game) { continue }
        $alias = Get-KnownCoverOverride ([string]$game.name) ([string]$game.appId) ([string]$game.platform)
        if ($alias -and $alias.bundled -and (Set-BundledCover $game ([string]$alias.bundled))) { $placed = $true }
    }
    if (-not $placed) { return }
    $script:CoverDirIndex = $null
    $script:CoverImageOkCache = @{}
    Save-Store -SkipStats
}

function Test-GameCoverStandIn {
    # A stand-in shows like any cover, but the store art is still looked up.
    param($Game)
    if (-not $Game -or -not $Game.cover) { return $false }
    $file = [System.IO.Path]::GetFileName((([string]$Game.cover) -split '\?', 2)[0])
    if ($file.EndsWith('-bundled.png')) { return $true }
    # Up to 1.4.64 Minecraft was given a 968x251 strip that the card crops to "INECRAF".
    if ($file -ne ([string]$Game.id + '.png') -or (Get-GameNameKey ([string]$Game.name)) -ne 'minecraft') { return $false }
    try { return (Get-Item -LiteralPath (Join-Path (Join-Path $script:DataDir 'covers') $file)).Length -eq 236563 } catch { return $false }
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
    if (Test-GameCoverStandIn $Game) { return $true }
    if (Test-GameCoverReady $Game) { return $false }
    # hasCover with only a remote URL still needs a local cache or a fresh lookup.
    if (Get-GameCoverFlag $Game 'hasCover') { return $true }
    if (Get-GameCoverFlag $Game 'coverSkip') {
        # Known fallbacks (Fortnite, FiveM, CS2, Source SDK Base 2007, Minecraft, Roblox) still get a retry.
        $alias = $null
        try { $alias = Get-KnownCoverOverride ([string]$Game.name) ([string]$Game.appId) ([string]$Game.platform) } catch { $alias = $null }
        if ($alias -and $alias.image) { return $true }
        return $false
    }
    return $true
}

function Get-CoverFillRev {
    $rev = 0
    try {
        if ($script:Store -and $script:Store.settings -and $script:Store.settings.PSObject.Properties['coverFillRev']) {
            $rev = [int]$script:Store.settings.coverFillRev
        }
    } catch { $rev = 0 }
    return $rev
}

function Reset-StaleCoverSkips {
    if ((Get-CoverFillRev) -ge 3) { return $false }
    $changed = $false
    foreach ($game in @($script:Store.games)) {
        if (-not $game) { continue }
        if (Test-GameCoverReady $game) { continue }
        if (Get-GameCoverFlag $game 'coverSkip') {
            Set-GameCoverFlag $game 'coverSkip' $false
            $changed = $true
        }
        if ((Get-GameCoverFlag $game 'hasCover') -and -not (Test-GameCoverReady $game)) {
            $cover = ''
            try { if ($game.cover) { $cover = [string]$game.cover } } catch { $cover = '' }
            if (-not $cover -or $cover.StartsWith('/covers/')) {
                Set-GameCoverFlag $game 'hasCover' $false
                $changed = $true
            }
        }
    }
    if (-not $script:Store.settings.PSObject.Properties['coverFillRev']) {
        Set-NoteProperty $script:Store.settings 'coverFillRev' 3
    } else {
        $script:Store.settings.coverFillRev = 3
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

function Get-CoverWorkerRoot {
    if ($script:Root) { return [string]$script:Root }
    return ''
}

function Invoke-CoverJobs {
    param($Jobs, [int]$Concurrency = 3)
    $results = @{}
    $rows = @($Jobs | Where-Object { $_ })
    if ($rows.Count -eq 0) { return $results }
    # One cover job does not need a runspace pool that reloads Scan.ps1 and Covers.ps1.
    if ($rows.Count -eq 1) {
        $results[[string]$rows[0].key] = Invoke-CoverJob $rows[0]
        return $results
    }
    $root = Get-CoverWorkerRoot
    $dataDir = ''
    try { $dataDir = [string]$script:DataDir } catch { $dataDir = '' }
    if (-not $root -or -not (Test-Path -LiteralPath (Join-Path $root 'src/Covers.ps1'))) {
        foreach ($job in $rows) { $results[[string]$job.key] = Invoke-CoverJob $job }
        return $results
    }
    if ($Concurrency -lt 1) { $Concurrency = 1 }
    if ($Concurrency -gt 4) { $Concurrency = 4 }
    $pool = $null
    try {
        $pool = [runspacefactory]::CreateRunspacePool(1, $Concurrency)
        $pool.Open()
    } catch {
        if ($pool) { try { $pool.Close() } catch {} }
        foreach ($job in $rows) { $results[[string]$job.key] = Invoke-CoverJob $job }
        return $results
    }
    $workers = New-Object System.Collections.Generic.List[object]
    $scriptText = @'
param($Root, $DataDir, $Job)
$script:Root = $Root
$script:DataDir = $DataDir
. (Join-Path $Root 'src/Scan.ps1')
. (Join-Path $Root 'src/Covers.ps1')
if ([string]$Job.mode -eq 'download') {
    $saved = ''
    try { $saved = [string](Cache-CoverFile ([string]$Job.url) ([string]$Job.id) -SkipLookup:([bool]$Job.skipLookup)) } catch { $saved = '' }
    return [pscustomobject]@{ key = [string]$Job.key; saved = $saved; failed = $false; hits = @() }
}
$script:CoverLookupFailed = $false
$script:CoverSearchYielded = $false
$found = $null
try {
    if ([bool]$Job.quick) { $found = Search-SteamCovers ([string]$Job.query) 2 4 }
    else { $found = Search-GameCovers -Query ([string]$Job.query) -Platform ([string]$Job.platform) }
} catch {
    $script:CoverLookupFailed = $true
    $found = $null
}
$hits = New-Object System.Collections.Generic.List[object]
if ($found) {
    if ($found -is [System.Collections.IDictionary]) { [void]$hits.Add($found) }
    else { foreach ($hit in $found) { if ($hit) { [void]$hits.Add($hit) } } }
}
return [pscustomobject]@{ key = [string]$Job.key; saved = ''; failed = [bool]$script:CoverLookupFailed; hits = $hits.ToArray() }
'@
    try {
        foreach ($job in $rows) {
            $ps = [powershell]::Create()
            $ps.RunspacePool = $pool
            [void]$ps.AddScript($scriptText)
            [void]$ps.AddArgument($root)
            [void]$ps.AddArgument($dataDir)
            [void]$ps.AddArgument($job)
            $workers.Add([pscustomobject]@{ pipe = $ps; handle = $ps.BeginInvoke(); key = [string]$job.key })
        }
        while ($true) {
            $left = $false
            foreach ($worker in $workers) {
                if (-not $worker.handle.IsCompleted) { $left = $true }
            }
            Step-CoverLookupClients
            if (-not $left) { break }
            Start-Sleep -Milliseconds 20
        }
        foreach ($worker in $workers) {
            $output = $null
            try { $output = $worker.pipe.EndInvoke($worker.handle) } catch { $output = $null }
            $row = $null
            if ($output) {
                foreach ($item in @($output)) { if ($item) { $row = $item } }
            }
            if (-not $row) { $row = [pscustomobject]@{ key = $worker.key; saved = ''; failed = $true; hits = @() } }
            $results[$worker.key] = $row
            try { $worker.pipe.Dispose() } catch {}
        }
    } finally {
        try { $pool.Close() } catch {}
        try { $pool.Dispose() } catch {}
    }
    return $results
}

function Invoke-CoverJob {
    param($Job)
    if ([string]$Job.mode -eq 'download') {
        $saved = ''
        try { $saved = [string](Cache-CoverFile ([string]$Job.url) ([string]$Job.id) -SkipLookup:([bool]$Job.skipLookup)) } catch { $saved = '' }
        return [pscustomobject]@{ key = [string]$Job.key; saved = $saved; failed = $false; hits = @() }
    }
    $script:CoverLookupFailed = $false
    $found = $null
    try {
        if ([bool]$Job.quick) { $found = Search-SteamCovers ([string]$Job.query) 2 4 }
        else { $found = Search-GameCovers -Query ([string]$Job.query) -Platform ([string]$Job.platform) }
    } catch {
        $script:CoverLookupFailed = $true
    }
    $hits = New-Object System.Collections.Generic.List[object]
    if ($found) {
        if ($found -is [System.Collections.IDictionary]) { [void]$hits.Add($found) }
        else { foreach ($hit in $found) { if ($hit) { [void]$hits.Add($hit) } } }
    }
    return [pscustomobject]@{ key = [string]$Job.key; saved = ''; failed = [bool]$script:CoverLookupFailed; hits = $hits.ToArray() }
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
    if (Reset-StaleCoverSkips) { $dirty = $true }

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

    $batch = New-Object System.Collections.Generic.List[object]
    foreach ($game in $pending) {
        if ($Limit -gt 0 -and $batch.Count -ge $Limit) { break }
        if ($batch.Count -gt 0 -and (Test-CoverFillShouldYield $started $BudgetMs)) { break }
        [void]$batch.Add($game)
    }

    $needSearch = New-Object System.Collections.Generic.List[object]
    $downloadJobs = New-Object System.Collections.Generic.List[object]
    foreach ($game in $batch) {
        $considered++
        $missKey = Get-CoverMissKey $game
        if ($Quick) { $script:CoverQuickTried[$missKey] = $true }
        $appId = ''
        if ($game.appId) { $appId = [string]$game.appId }
        if (-not ($appId -match '^\d+$') -and $script:CatalogByName) {
            $catalogKey = Normalize-GameName ([string]$game.name)
            if ($catalogKey -and $script:CatalogByName.ContainsKey($catalogKey)) {
                try { $appId = [string]$script:CatalogByName[$catalogKey].appId } catch { $appId = '' }
            }
        }
        $url = ''
        if ($game.cover -and ([string]$game.cover -match '^https://')) { $url = [string]$game.cover }
        elseif ($appId -match '^\d+$') { $url = Get-SteamCoverUrl $appId }
        if ($url) {
            [void]$downloadJobs.Add([pscustomobject]@{
                key = [string]$game.id
                mode = 'download'
                url = $url
                id = [string]$game.id
                skipLookup = [bool]$skipLookup
            })
        }
    }

    $downloadResults = Invoke-CoverJobs $downloadJobs 4
    $afterDownload = New-Object System.Collections.Generic.List[object]
    foreach ($game in $batch) {
        $key = [string]$game.id
        $saved = ''
        if ($downloadResults.ContainsKey($key)) { $saved = [string]$downloadResults[$key].saved }
        if ($saved -and $saved.StartsWith('/covers/')) {
            $game.cover = $saved
            Mark-GameHasCover $game
            Clear-CoverRetry (Get-CoverMissKey $game)
            $filled++
            $dirty = $true
        } else {
            [void]$afterDownload.Add($game)
        }
    }

    foreach ($game in $afterDownload) {
        $missKey = Get-CoverMissKey $game
        $applied = $false
        $appId = ''
        if ($game.appId) { $appId = [string]$game.appId }
        $platform = ''
        try { $platform = [string]$game.platform } catch { $platform = '' }
        if (-not ($appId -match '^\d+$') -and $script:CatalogByName) {
            $catalogKey = Normalize-GameName ([string]$game.name)
            if ($catalogKey -and $script:CatalogByName.ContainsKey($catalogKey)) {
                try { $appId = [string]$script:CatalogByName[$catalogKey].appId } catch { $appId = '' }
            }
        }
        if ($appId -match '^\d+$') {
            $portrait = Get-SteamPresenceUrl $appId
            if ($portrait) {
                Step-CoverLookupClients
                try {
                    Set-RemoteCover $game $portrait $appId -SkipLookup
                    Mark-GameHasCover $game
                    Clear-CoverRetry $missKey
                    $applied = $true
                    $filled++
                    $dirty = $true
                } catch { $applied = $false }
            }
            if (-not $applied -and -not $Quick -and (Get-Command Get-SteamAppDetails -ErrorAction SilentlyContinue)) {
                Step-CoverLookupClients
                try {
                    $info = Get-SteamAppDetails $appId
                    if ($info -and $info.cover -and ([string]$info.cover -match '^https://')) {
                        Set-RemoteCover $game ([string]$info.cover) $appId -SkipLookup
                        Mark-GameHasCover $game
                        Clear-CoverRetry $missKey
                        $applied = $true
                        $filled++
                        $dirty = $true
                    }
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
            if (-not $applied -and $alias -and $alias.bundled) {
                $covered = $false
                try { $covered = [bool](Test-GameCoverReady $game) } catch { $covered = $false }
                if (-not $covered) {
                    try { $covered = [bool](Set-BundledCover $game ([string]$alias.bundled)) } catch { $covered = $false }
                    if ($covered) { $filled++; $dirty = $true }
                }
                if ($covered) {
                    $applied = $true
                    if (-not $Quick) { Register-CoverRetry $missKey }
                }
            }
        }
        if (-not $applied) { [void]$needSearch.Add($game) }
    }

    $searchJobs = New-Object System.Collections.Generic.List[object]
    foreach ($game in $needSearch) {
        $platform = ''
        try { $platform = [string]$game.platform } catch { $platform = '' }
        [void]$searchJobs.Add([pscustomobject]@{
            key = [string]$game.id
            mode = 'search'
            query = [string]$game.name
            platform = $platform
            quick = [bool]$Quick
        })
    }
    # Started searches finish, including Epic, GOG, and the web. Clients are drained while they run.
    $searchResults = Invoke-CoverJobs $searchJobs 3
    $applyJobs = New-Object System.Collections.Generic.List[object]
    $chosenById = @{}
    foreach ($game in $needSearch) {
        $key = [string]$game.id
        $missKey = Get-CoverMissKey $game
        $row = $null
        if ($searchResults.ContainsKey($key)) { $row = $searchResults[$key] }
        $hits = @()
        $failed = $true
        if ($row) {
            $failed = [bool]$row.failed
            $hits = @($row.hits)
        }
        $chosen = Pick-CoverSearchHit ([string]$game.name) $hits
        if (-not $chosen) {
            if ($failed -or $Quick) {
                if (-not $Quick) { Register-CoverRetry $missKey }
            } else {
                Mark-GameCoverSkipped $game
                Clear-CoverRetry $missKey
                $dirty = $true
            }
            $skipped++
            continue
        }
        $chosenById[$key] = $chosen
        [void]$applyJobs.Add([pscustomobject]@{
            key = $key
            mode = 'download'
            url = [string]$chosen.image
            id = $key
            skipLookup = $true
        })
    }
    $applyResults = Invoke-CoverJobs $applyJobs 4
    foreach ($game in $needSearch) {
        $key = [string]$game.id
        if (-not $chosenById.ContainsKey($key)) { continue }
        $chosen = $chosenById[$key]
        $missKey = Get-CoverMissKey $game
        $saved = ''
        if ($applyResults.ContainsKey($key)) { $saved = [string]$applyResults[$key].saved }
        if ($saved -and $saved.StartsWith('/covers/')) {
            $game.cover = $saved
            $chosenApp = ''
            if ($chosen.appId) { $chosenApp = [string]$chosen.appId }
            if ($chosenApp -and -not $game.appId) { $game.appId = $chosenApp }
            Mark-GameHasCover $game
            Clear-CoverRetry $missKey
            $filled++
            $dirty = $true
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
