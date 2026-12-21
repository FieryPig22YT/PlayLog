function Get-SteamRootPath {
    $steam = Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue
    if ($steam -and $steam.SteamPath) { return [string]$steam.SteamPath }
    return $null
}

function ConvertTo-PlaylogSteamId64 {
    param([string]$AccountId)
    if (-not $AccountId -or $AccountId -notmatch '^\d+$') { return '' }
    try {
        $id = [uint64]$AccountId
        if ($id -ge [uint64]76561197960265728) { return [string]$id }
        return [string]($id + [uint64]76561197960265728)
    } catch {
        return ''
    }
}

function Find-PlaylogVdfNode {
    param($Node, [string]$Key)
    if ($Node -isnot [System.Collections.IDictionary]) { return $null }
    if ($Node.ContainsKey($Key)) { return $Node[$Key] }
    foreach ($childKey in @($Node.Keys)) {
        $hit = Find-PlaylogVdfNode $Node[$childKey] $Key
        if ($null -ne $hit) { return $hit }
    }
    return $null
}

function Get-PlaylogSteamAccountId {
    $root = Get-SteamRootPath
    if (-not $root) { return '' }
    $login = Join-Path $root 'config\loginusers.vdf'
    if (Test-Path -LiteralPath $login) {
        try {
            $tree = Read-VdfFile $login
            $users = Find-PlaylogVdfNode $tree 'users'
            if ($users -is [System.Collections.IDictionary]) {
                $fallback = ''
                foreach ($key in @($users.Keys)) {
                    $steamId = ConvertTo-PlaylogSteamId64 ([string]$key)
                    if (-not $steamId) { continue }
                    if (-not $fallback) { $fallback = $steamId }
                    $row = $users[$key]
                    if ($row -is [System.Collections.IDictionary]) {
                        $recent = ''
                        if ($row.ContainsKey('MostRecent')) { $recent = [string]$row['MostRecent'] }
                        elseif ($row.ContainsKey('mostrecent')) { $recent = [string]$row['mostrecent'] }
                        if ($recent -eq '1') { return $steamId }
                    }
                }
                if ($fallback) { return $fallback }
            }
        } catch {}
    }
    $userRoot = Join-Path $root 'userdata'
    if (-not (Test-Path -LiteralPath $userRoot)) { return '' }
    $best = $null
    foreach ($dir in @(Get-ChildItem -LiteralPath $userRoot -Directory -ErrorAction SilentlyContinue)) {
        if ($dir.Name -notmatch '^\d+$') { continue }
        $config = Join-Path $dir.FullName 'config\localconfig.vdf'
        if (-not (Test-Path -LiteralPath $config)) { continue }
        $item = Get-Item -LiteralPath $config
        if (-not $best -or $item.LastWriteTime -gt $best.LastWriteTime) {
            $best = [pscustomobject]@{ AccountId = $dir.Name; LastWriteTime = $item.LastWriteTime }
        }
    }
    if ($best) { return (ConvertTo-PlaylogSteamId64 $best.AccountId) }
    return ''
}

function Get-PlaylogSteamFriends {
    $steamId = Get-PlaylogSteamAccountId
    $friends = New-Object System.Collections.Generic.List[object]
    $root = Get-SteamRootPath
    if (-not $root -or -not $steamId) {
        return @{ steamId = $steamId; friends = @() }
    }
    $accountId = ''
    try { $accountId = [string]([uint64]$steamId - [uint64]76561197960265728) } catch { $accountId = '' }
    $config = Join-Path $root ("userdata\" + $accountId + "\config\localconfig.vdf")
    if (-not (Test-Path -LiteralPath $config)) {
        return @{ steamId = $steamId; friends = @() }
    }
    try {
        $tree = Read-VdfFile $config
        $node = Find-PlaylogVdfNode $tree 'friends'
        if ($node -is [System.Collections.IDictionary]) {
            foreach ($key in @($node.Keys)) {
                $friendId = ConvertTo-PlaylogSteamId64 ([string]$key)
                if (-not $friendId -or $friendId -eq $steamId) { continue }
                $name = ''
                $row = $node[$key]
                if ($row -is [System.Collections.IDictionary]) {
                    if ($row.ContainsKey('name')) { $name = [string]$row['name'] }
                    elseif ($row.ContainsKey('Name')) { $name = [string]$row['Name'] }
                }
                $friends.Add([pscustomobject]@{ steamId = $friendId; name = $name })
                if ($friends.Count -ge 2000) { break }
            }
        }
    } catch {}
    return @{ steamId = $steamId; friends = $friends.ToArray() }
}

function Find-SteamLibraryCache {
    param([string]$AppId)
    $root = Get-SteamRootPath
    if (-not $root -or -not $AppId) { return $null }
    $users = Join-Path $root 'userdata'
    if (-not (Test-Path -LiteralPath $users)) { return $null }
    $best = $null
    foreach ($dir in @(Get-ChildItem -LiteralPath $users -Directory -ErrorAction SilentlyContinue)) {
        $file = Join-Path $dir.FullName ("config\librarycache\" + $AppId + ".json")
        if (-not (Test-Path -LiteralPath $file)) { continue }
        $item = Get-Item -LiteralPath $file
        if (-not $best -or $item.LastWriteTime -gt $best.LastWriteTime) { $best = $item }
    }
    return $best
}

function Get-CacheSection {
    param($Document, [string]$Name)
    foreach ($pair in @($Document)) {
        if ($pair -and [string]$pair[0] -eq $Name) { return $pair[1] }
    }
    return $null
}

function Read-SchemaAchievements {
    param([string]$AppId)
    $root = Get-SteamRootPath
    if (-not $root) { return @() }
    $path = Join-Path $root ("appcache\stats\UserGameStatsSchema_" + $AppId + ".bin")
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $chunk = New-Object System.Collections.Generic.List[byte]
    $strings = New-Object System.Collections.Generic.List[string]
    $utf8 = New-Object System.Text.UTF8Encoding $false
    foreach ($byte in $bytes) {
        # Keep UTF-8 bytes. Splitting on non-ASCII used to cut names such as Pokemon with an accent.
        if ($byte -ge 32) { [void]$chunk.Add($byte) }
        elseif ($chunk.Count -ge 2) {
            $strings.Add($utf8.GetString($chunk.ToArray()))
            $chunk.Clear()
        } else { $chunk.Clear() }
    }
    if ($chunk.Count -ge 2) { $strings.Add($utf8.GetString($chunk.ToArray())) }
    $items = New-Object System.Collections.Generic.List[object]
    for ($i = 2; $i -lt $strings.Count; $i++) {
        if ($strings[$i] -ne 'display' -or $strings[$i - 2] -ne 'name') { continue }
        $api = $strings[$i - 1]
        if ($api -in @('name', 'display', 'english', 'desc', 'icon', 'hidden', 'token')) { continue }
        $display = ''
        $detail = ''
        $icon = ''
        $limit = [Math]::Min($strings.Count - 1, $i + 90)
        for ($j = $i + 1; $j -le $limit; $j++) {
            if ($strings[$j] -eq 'display' -and $j -gt $i + 1) { break }
            if (-not $display -and $strings[$j] -eq 'english' -and $strings[$j + 1]) { $display = $strings[$j + 1] }
            if ($strings[$j] -eq 'desc') {
                for ($k = $j + 1; $k -le [Math]::Min($strings.Count - 2, $j + 6); $k++) {
                    if ($strings[$k] -eq 'english') { $detail = $strings[$k + 1]; break }
                }
            }
            if ($strings[$j] -eq 'icon' -and $strings[$j + 1] -like '*.jpg') { $icon = $strings[$j + 1] }
        }
        if (-not $display) { continue }
        $items.Add([pscustomobject]@{ id = $api; name = $display; description = $detail; icon = $icon })
        if ($items.Count -ge 400) { break }
    }
    return $items
}

function Convert-AchievementCatalog {
    param($Raw)
    $parsed = $Raw
    if ($Raw -is [string]) {
        if (-not $Raw) { return @() }
        $parsed = $Raw | ConvertFrom-Json
    }
    $outer = @($parsed)
    if (-not $outer.Count) { return @() }
    $gameRow = @($outer[0])
    if ($gameRow.Count -lt 2) { return @() }
    return @($gameRow[1])
}

function Get-SteamGameInfo {
    param([string]$AppId)
    $empty = [ordered]@{
        available = $false
        source = 'steam'
        developer = ''
        publisher = ''
        about = ''
        unlocked = 0
        total = 0
        note = 'Steam has not cached this game yet. Open it in your Steam library once, online.'
        achievements = @()
    }
    if (-not $AppId) {
        $empty.note = 'Add a Steam App ID to read achievements and store details.'
        return $empty
    }
    $file = Find-SteamLibraryCache $AppId
    if (-not $file) { return $empty }
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $doc = [System.IO.File]::ReadAllText($file.FullName, $utf8) | ConvertFrom-Json
    $achSection = Get-CacheSection $doc 'achievements'
    $assoc = Get-CacheSection $doc 'associations'
    $desc = Get-CacheSection $doc 'descriptions'
    $mapSection = Get-CacheSection $doc 'achievementmap'

    $known = @{}
    $unlocked = 0
    $total = 0
    if ($achSection -and $achSection.data) {
        $data = $achSection.data
        if ($null -ne $data.nAchieved) { $unlocked = [int]$data.nAchieved }
        if ($null -ne $data.nTotal) { $total = [int]$data.nTotal }
        foreach ($bucket in @($data.vecHighlight, $data.vecUnachieved, $data.vecAchievedHidden)) {
            foreach ($item in @($bucket)) {
                if ($item -and $item.strID) { $known[[string]$item.strID] = [bool]$item.bAchieved }
            }
        }
    }

    $developer = ''
    $publisher = ''
    if ($assoc -and $assoc.data) {
        $devs = @($assoc.data.rgDevelopers)
        $pubs = @($assoc.data.rgPublishers)
        if ($devs.Count -and $devs[0].strName) { $developer = [string]$devs[0].strName }
        if ($pubs.Count -and $pubs[0].strName) { $publisher = [string]$pubs[0].strName }
    }
    $about = ''
    if ($desc -and $desc.data -and $desc.data.strSnippet) {
        $about = ([string]$desc.data.strSnippet) -replace '<[^>]+>', ''
        $about = $about.Trim()
    }

    $list = New-Object System.Collections.Generic.List[object]
    $rows = @()
    if ($mapSection) { $rows = Convert-AchievementCatalog $mapSection.data }
    foreach ($row in $rows) {
        $pair = @($row)
        if ($pair.Count -lt 2 -or -not $pair[1]) { continue }
        $obj = $pair[1]
        $id = ''
        if ($obj.strID) { $id = [string]$obj.strID }
        elseif ($pair[0]) { $id = [string]$pair[0] }
        if (-not $id) { continue }
        $state = $null
        if ($known.ContainsKey($id)) { $state = [bool]$known[$id] }
        $hidden = [bool]$obj.bHidden
        $name = [string]$obj.strName
        $detail = [string]$obj.strDescription
        $icon = [string]$obj.strImage
        if ($hidden -and $state -ne $true) {
            $name = 'Hidden achievement'
            $detail = 'Steam hides this until you unlock it.'
        }
        $percent = 0
        if ($obj.flAchieved) { $percent = [Math]::Round([double]$obj.flAchieved, 1) }
        $list.Add([ordered]@{
            id = $id
            name = $name
            description = $detail
            icon = $icon
            hidden = $hidden
            unlocked = $state
            percent = $percent
        })
        if ($list.Count -ge 400) { break }
    }

    $schema = @(Read-SchemaAchievements $AppId)
    if ($schema.Count -gt $list.Count) {
        $byId = @{}
        foreach ($item in $list) { $byId[$item.id] = $item }
        $list = New-Object System.Collections.Generic.List[object]
        foreach ($item in $schema) {
            $extra = $byId[$item.id]
            $state = $null
            if ($known.ContainsKey($item.id)) { $state = [bool]$known[$item.id] }
            $name = $item.name
            $detail = $item.description
            $icon = $item.icon
            $percent = 0
            $hidden = $false
            if ($extra) {
                if ($extra.icon) { $icon = $extra.icon }
                if ($extra.percent) { $percent = $extra.percent }
                $hidden = [bool]$extra.hidden
                if ($extra.name -and $extra.name -ne 'Hidden achievement') { $name = $extra.name }
                if ($extra.description -and $extra.description -ne 'Steam hides this until you unlock it.') { $detail = $extra.description }
            }
            if ($icon -and $icon -notlike 'http*') {
                $icon = "https://shared.steamstatic.com/community_assets/images/apps/$AppId/$icon"
            }
            if ($hidden -and $state -ne $true) {
                $name = 'Hidden achievement'
                $detail = 'Steam hides this until you unlock it.'
            }
            $list.Add([ordered]@{
                id = $item.id
                name = $name
                description = $detail
                icon = $icon
                hidden = $hidden
                unlocked = $state
                percent = $percent
            })
            if ($list.Count -ge 400) { break }
        }
    }

    [ordered]@{
        available = $true
        source = 'steam'
        developer = $developer
        publisher = $publisher
        about = $about
        unlocked = $unlocked
        total = $(if ($total) { $total } else { $list.Count })
        note = $(if ($list.Count) { 'From the Steam library cache on this PC. A check mark is a cached unlock; a blank one has not been cached yet.' } else { 'Steam cached the summary, but not the achievement list.' })
        achievements = $list
    }
}
