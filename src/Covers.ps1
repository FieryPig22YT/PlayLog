function Search-SteamCovers {
    param([string]$Query)
    $query = $(if ($Query) { $Query.Trim() } else { '' })
    $list = New-Object System.Collections.Generic.List[object]
    if ($query.Length -lt 2) { return $list }
    $url = 'https://store.steampowered.com/api/storesearch/?l=english&cc=US&term=' + [Uri]::EscapeDataString($query)
    $response = Invoke-RestMethod -Uri $url -TimeoutSec 8
    foreach ($item in @($response.items)) {
        if (-not $item -or -not $item.id -or -not $item.name) { continue }
        if ($item.type -and [string]$item.type -ne 'app') { continue }
        $appId = [string]$item.id
        $list.Add([ordered]@{
            name = [string]$item.name
            appId = $appId
            image = (Get-SteamCoverUrl $appId)
        })
        if ($list.Count -ge 8) { break }
    }
    return $list
}

function Set-RemoteCover {
    param($Game, [string]$Url, [string]$AppId)
    if (-not $Game) { throw 'Not found' }
    if ($Url -notmatch '^https://') { throw 'Pick a cover from the search.' }
    $cached = Cache-CoverFile $Url ([string]$Game.id)
    if (-not $cached -or $cached -eq $Url) {
        $probe = Join-Path (Join-Path $script:DataDir 'covers') (([string]$Game.id) + '.jpg')
        if (-not (Test-Path -LiteralPath $probe)) { throw 'That image could not be saved.' }
        $cached = '/covers/' + ([string]$Game.id) + '.jpg'
    }
    $Game.cover = $cached
    if ($AppId -and -not $Game.appId) { $Game.appId = [string]$AppId }
    if ($AppId -and [string]$Game.platform -eq 'manual') { $Game.platform = 'steam' }
}

function Fill-MissingCovers {
    $filled = 0
    $skipped = 0
    $checked = 0
    foreach ($game in @($script:Store.games)) {
        if ($game.cover) { continue }
        if ($checked -ge 12) { break }
        $checked++
        $url = ''
        $appId = ''
        if ($game.appId) {
            $appId = [string]$game.appId
            $url = Get-SteamCoverUrl $appId
        } else {
            try {
                $hits = Search-SteamCovers ([string]$game.name)
            } catch { $hits = $null }
            $wanted = Normalize-GameName ([string]$game.name)
            if ($hits) {
                foreach ($hit in $hits) {
                    if ((Normalize-GameName ([string]$hit.name)) -eq $wanted) {
                        $url = [string]$hit.image
                        $appId = [string]$hit.appId
                        break
                    }
                }
            }
        }
        if (-not $url) { $skipped++; continue }
        try {
            Set-RemoteCover $game $url $appId
            $filled++
        } catch { $skipped++ }
    }
    if ($filled -gt 0) { Save-Store }
    [ordered]@{ filled = $filled; skipped = $skipped }
}
