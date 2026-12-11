function Initialize-Store {
    param([string]$DataDir)
    $script:DataDir = $DataDir
    $script:StorePath = Join-Path $DataDir 'library.json'
    $covers = Join-Path $DataDir 'covers'
    if (-not (Test-Path -LiteralPath $covers)) {
        New-Item -ItemType Directory -Force -Path $covers | Out-Null
    }
    Load-Store
}

function New-PlaylogId {
    param([string]$Prefix)
    return $Prefix + [guid]::NewGuid().ToString('N').Substring(0, 10)
}

function Convert-StringArray {
    param($Value)
    if ($null -eq $Value) { return }
    if ($Value -is [string]) {
        if ($Value.Trim().Length -gt 0) { $Value.Trim() }
        return
    }
    foreach ($item in $Value) {
        if ($null -eq $item) { continue }
        if ($item -is [string]) {
            if ($item.Trim().Length -gt 0) { $item.Trim() }
            continue
        }
        if ($item -is [System.Collections.IEnumerable]) {
            foreach ($inner in $item) {
                if ($null -eq $inner) { continue }
                $text = [string]$inner
                if ($text.Trim().Length -gt 0) { $text.Trim() }
            }
            continue
        }
        $text = [string]$item
        if ($text.Trim().Length -gt 0) { $text.Trim() }
    }
}

function New-EmptyStore {
    $games = New-Object System.Collections.ArrayList
    $sessions = New-Object System.Collections.ArrayList
    $ignored = New-Object System.Collections.ArrayList
    $settings = [pscustomobject]@{
        ignored = $ignored
        theme = 'ink'
    }
    foreach ($name in @('goals', 'missions', 'achievements', 'records', 'counters', 'dismissed')) {
        $list = New-Object System.Collections.ArrayList
        Set-NoteProperty $settings $name $list
    }
    return [pscustomobject]@{
        version = 1
        games = $games
        sessions = $sessions
        settings = $settings
    }
}

function Set-NoteProperty {
    param($Object, [string]$Name, $Value)
    $existing = $Object.PSObject.Properties[$Name]
    if ($existing) { $Object.PSObject.Properties.Remove($Name) }
    $note = New-Object System.Management.Automation.PSNoteProperty($Name, $Value)
    $Object.PSObject.Properties.Add($note)
}

function Ensure-TrackerLists {
    foreach ($name in @('goals', 'missions', 'achievements', 'records', 'counters', 'dismissed')) {
        $prop = $script:Store.settings.PSObject.Properties[$name]
        if ($prop -and $prop.Value -is [System.Collections.ArrayList]) { continue }
        $list = New-Object System.Collections.ArrayList
        if ($prop -and $prop.Value) {
            foreach ($item in @($prop.Value)) {
                if ($item) { [void]$list.Add($item) }
            }
        }
        Set-NoteProperty $script:Store.settings $name $list
    }
    if (-not $script:Store.settings.PSObject.Properties['theme']) {
        Set-NoteProperty $script:Store.settings 'theme' 'ink'
    }
}

function Get-TrackerBucket {
    param([string]$Name)
    Ensure-TrackerLists
    ,$script:Store.settings.PSObject.Properties[$Name].Value
}

function Convert-RawStore {
    param($Raw)
    $store = New-EmptyStore
    if ($null -eq $Raw) { return $store }
    if ($Raw.games) {
        foreach ($game in @($Raw.games)) { [void]$store.games.Add($game) }
    }
    if ($Raw.sessions) {
        foreach ($session in @($Raw.sessions)) { [void]$store.sessions.Add($session) }
    }
    if ($Raw.settings -and $Raw.settings.ignored) {
        foreach ($name in @($Raw.settings.ignored)) {
            if ($name) { [void]$store.settings.ignored.Add(([string]$name).ToLowerInvariant()) }
        }
    }
    if ($Raw.settings -and $Raw.settings.theme) { $store.settings.theme = [string]$Raw.settings.theme }
    foreach ($key in @('launchAtLogin', 'discordClientId', 'discordEnabled', 'playtimeModel')) {
        if ($Raw.settings -and $Raw.settings.PSObject.Properties[$key]) {
            Set-NoteProperty $store.settings $key $Raw.settings.$key
        }
    }
    foreach ($key in @('goals', 'missions', 'achievements', 'records', 'counters', 'dismissed')) {
        $bucket = $store.settings.PSObject.Properties[$key].Value
        $rawProp = $null
        if ($Raw.settings) { $rawProp = $Raw.settings.PSObject.Properties[$key] }
        if ($rawProp -and $rawProp.Value) {
            foreach ($item in @($rawProp.Value)) {
                if ($item) { [void]$bucket.Add($item) }
            }
        }
    }
    return $store
}

function Load-Store {
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $path = $script:StorePath
    $bak = $path + '.bak'
    $rawText = $null
    if (Test-Path -LiteralPath $path) {
        try { $rawText = [System.IO.File]::ReadAllText($path, $utf8) } catch { $rawText = $null }
    }
    if (-not $rawText -and (Test-Path -LiteralPath $bak)) {
        try { $rawText = [System.IO.File]::ReadAllText($bak, $utf8) } catch { $rawText = $null }
    }
    if (-not $rawText) {
        $script:Store = New-EmptyStore
        Ensure-TrackerLists
        Save-Store
        return
    }
    try {
        $script:Store = Convert-RawStore ($rawText | ConvertFrom-Json)
        Ensure-TrackerLists
    } catch {
        $script:Store = New-EmptyStore
        Ensure-TrackerLists
        Save-Store
    }
}

function Invalidate-StoreCache {
    $script:StoreRevision = [int]$script:StoreRevision + 1
    $script:SnapshotBytes = $null
    $script:SnapshotKey = $null
    $script:GameIndex = $null
}

function Write-StoreDisk {
    $dir = Split-Path -Parent $script:StorePath
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    $json = $script:Store | ConvertTo-Json -Depth 12
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $tmp = $script:StorePath + '.tmp'
    [System.IO.File]::WriteAllText($tmp, $json, $utf8)
    if (Test-Path -LiteralPath $script:StorePath) {
        [System.IO.File]::Replace($tmp, $script:StorePath, ($script:StorePath + '.bak'), $true)
    } else {
        [System.IO.File]::Move($tmp, $script:StorePath)
    }
    $script:StoreDirty = $false
    $script:StoreSaveDue = $null
}

function Save-Store {
    # Structural / user mutation: bump revision (invalidates snapshot ETag) and persist now.
    Invalidate-StoreCache
    Write-StoreDisk
}

function Save-StoreSoft {
    # Live second ticks only: keep the cached snapshot/ETag so polls can 304.
    # The UI advances open clocks locally; disk write is debounced.
    $script:StoreDirty = $true
    $due = (Get-Date).AddSeconds(12)
    if (-not $script:StoreSaveDue -or $due -lt $script:StoreSaveDue) {
        $script:StoreSaveDue = $due
    }
}

function Flush-StoreIfDue {
    param([switch]$Force)
    if (-not $script:StoreDirty) { return }
    if (-not $Force) {
        if ($script:StoreSaveDue -and (Get-Date) -lt $script:StoreSaveDue) { return }
    }
    Write-StoreDisk
}

function Ensure-GameIndex {
    if ($script:GameIndex) { return }
    $map = @{}
    foreach ($game in @($script:Store.games)) {
        if ($game -and $game.id) { $map[[string]$game.id] = $game }
    }
    $script:GameIndex = $map
}

function Find-Game {
    param([string]$Id)
    if (-not $Id) { return $null }
    Ensure-GameIndex
    if ($script:GameIndex.ContainsKey($Id)) { return $script:GameIndex[$Id] }
    return $null
}

function Get-GameSessions {
    param([string]$GameId)
    foreach ($session in @($script:Store.sessions)) {
        if ([string]$session.gameId -eq $GameId) { $session }
    }
}

function Update-GameTotals {
    param([string]$GameId)
    $game = Find-Game $GameId
    if (-not $game) { return }
    $import = 0
    $auto = 0
    $manual = 0
    $last = $null
    foreach ($session in @(Get-GameSessions $GameId)) {
        $sec = [int]$session.seconds
        $source = [string]$session.source
        if ($source -eq 'import') { if ($sec -gt $import) { $import = $sec } }
        elseif ($source -eq 'manual') { $manual += $sec }
        else {
            # seedSeconds is process-uptime shown on the live clock only; lifetime stays launcher + Playlog-tracked.
            $seed = 0
            try {
                if ($session.PSObject.Properties['seedSeconds'] -and $null -ne $session.seedSeconds) {
                    $seed = [int]$session.seedSeconds
                }
            } catch { $seed = 0 }
            if ($seed -lt 0) { $seed = 0 }
            if ($seed -gt $sec) { $seed = $sec }
            $auto += [Math]::Max(0, $sec - $seed)
        }
        $stamp = $session.startedAt
        if ($stamp) {
            try {
                $when = [datetime]::Parse([string]$stamp)
                if ([string]$session.source -ne 'import' -and $session.seconds) {
                    $when = $when.AddSeconds([int]$session.seconds)
                }
                if ($null -eq $last -or $when -gt $last) { $last = $when }
            } catch {}
        }
    }
    # Launcher import is the baseline; Playlog auto sessions continue on top until the next launcher sync folds overlap.
    $game.playtimeSeconds = [int]($import + $auto + $manual)
    if ($last) { $game.lastPlayed = $last.ToString('o') }
    else { $game.lastPlayed = $null }
}

function Reduce-AutoPlaytime {
    param([string]$GameId, [int]$Seconds, [switch]$EndedOnly)
    if ($Seconds -le 0) { return $false }
    $left = [int]$Seconds
    $ended = New-Object System.Collections.Generic.List[object]
    $open = New-Object System.Collections.Generic.List[object]
    foreach ($session in @(Get-GameSessions $GameId)) {
        if ([string]$session.source -ne 'auto') { continue }
        if ($session.endedAt) { [void]$ended.Add($session) }
        elseif (-not $EndedOnly) { [void]$open.Add($session) }
    }
    $changed = $false
    # Prefer ended sessions so a live open timer is not eaten by launcher catch-up.
    # Only fold Playlog-credited time; keep seedSeconds (process-uptime display) intact.
    foreach ($session in @($ended + $open)) {
        if ($left -le 0) { break }
        $sec = 0
        try { $sec = [int]$session.seconds } catch { $sec = 0 }
        if ($sec -le 0) { continue }
        $seed = 0
        try {
            if ($session.PSObject.Properties['seedSeconds'] -and $null -ne $session.seedSeconds) {
                $seed = [int]$session.seedSeconds
            }
        } catch { $seed = 0 }
        if ($seed -lt 0) { $seed = 0 }
        if ($seed -gt $sec) { $seed = $sec }
        $credit = $sec - $seed
        if ($credit -le 0) { continue }
        if ($credit -le $left) {
            $left -= $credit
            $session.seconds = $seed
        } else {
            $session.seconds = $sec - $left
            $left = 0
        }
        $changed = $true
    }
    return $changed
}

function Convert-PlaytimeModel {
    # Older builds treated launcher import as the displayed total and ignored auto sessions.
    # Fold ended auto into that baseline once so import + auto does not double-count history.
    $model = ''
    try {
        if ($script:Store.settings.PSObject.Properties['playtimeModel']) {
            $model = [string]$script:Store.settings.playtimeModel
        }
    } catch { $model = '' }
    if ($model -eq 'launcher-plus-local') { return $false }
    $changed = $false
    foreach ($game in @($script:Store.games)) {
        $import = 0
        foreach ($session in @(Get-GameSessions ([string]$game.id))) {
            if ([string]$session.source -ne 'import') { continue }
            $sec = 0
            try { $sec = [int]$session.seconds } catch { $sec = 0 }
            if ($sec -gt $import) { $import = $sec }
        }
        if ($import -le 0) { continue }
        foreach ($session in @(Get-GameSessions ([string]$game.id))) {
            if ([string]$session.source -ne 'auto') { continue }
            if (-not $session.endedAt) { continue }
            if ([int]$session.seconds -eq 0) { continue }
            $session.seconds = 0
            $changed = $true
        }
        Update-GameTotals ([string]$game.id)
    }
    Set-NoteProperty $script:Store.settings 'playtimeModel' 'launcher-plus-local'
    return $true
}

function Apply-LauncherImportMinutes {
    param($Game, [int]$Minutes, $LastUnix = $null)
    if (-not $Game -or $Minutes -lt 0) { return $false }
    $seconds = $Minutes * 60
    $imports = @()
    foreach ($session in @(Get-GameSessions ([string]$Game.id))) {
        if ([string]$session.source -eq 'import') { $imports += $session }
    }
    $oldImport = 0
    if ($imports.Count -gt 0) {
        try { $oldImport = [int]$imports[0].seconds } catch { $oldImport = 0 }
    }
    $changed = $false
    if ($imports.Count -eq 0) {
        if ($seconds -le 0) { return $false }
        $started = Get-Date
        if ($LastUnix) {
            try { $started = [DateTimeOffset]::FromUnixTimeSeconds([int64]$LastUnix).LocalDateTime } catch {}
        }
        # Seed launcher hours as the baseline only. Local auto/manual stay on top;
        # overlap is folded later when the launcher total grows (see growth path below).
        Add-PlaySession -GameId ([string]$Game.id) -Seconds $seconds -Source 'import' -StartedAt $started -EndedAt $started | Out-Null
        return $true
    }
    if ([int]$imports[0].seconds -ne $seconds) {
        $imports[0].seconds = $seconds
        $changed = $true
    }
    for ($i = 1; $i -lt $imports.Count; $i++) {
        if ([int]$imports[$i].seconds -ne 0) {
            $imports[$i].seconds = 0
            $changed = $true
        }
    }
    # Launcher caught up with play Playlog already counted — fold that overlap out of ended auto only.
    # Never carve into the open live session; that time stays on top of the launcher baseline.
    $growth = $seconds - $oldImport
    if ($growth -gt 0) {
        if (Reduce-AutoPlaytime -GameId ([string]$Game.id) -Seconds $growth -EndedOnly) { $changed = $true }
    }
    return $changed
}

function Sync-LauncherPlaytime {
    $changed = $false
    try {
        if (Convert-PlaytimeModel) { $changed = $true }
    } catch {}
    $map = @{}
    try { $map = Get-SteamPlaytimes } catch { $map = @{} }
    if ($map -and $map.Count -gt 0) {
        foreach ($game in @($script:Store.games)) {
            if ([string]$game.platform -ne 'steam' -or -not $game.appId) { continue }
            $key = [string]$game.appId
            if (-not $map.ContainsKey($key)) { continue }
            $minutes = 0
            try { $minutes = [int]$map[$key].minutes } catch { $minutes = 0 }
            $last = $null
            if ($map[$key].last) { $last = $map[$key].last }
            if (Apply-LauncherImportMinutes $game $minutes $last) { $changed = $true }
        }
    }
    # Epic / Fortnite: launcher account playtime (RememberMe → library API) plus local SecondsPlayed floor.
    $epicMap = @{}
    try { $epicMap = Get-EpicPlaytimeMap } catch { $epicMap = @{} }
    if ($epicMap -and $epicMap.Count -gt 0) {
        foreach ($game in @($script:Store.games)) {
            $platform = ''
            try { $platform = [string]$game.platform } catch { $platform = '' }
            $launch = ''
            try { if ($game.launchUrl) { $launch = [string]$game.launchUrl } } catch { $launch = '' }
            $isEpic = $platform -eq 'epic' -or $platform -eq 'ea' -or $platform -eq 'ubisoft' -or ($launch -match '(?i)com\.epicgames\.launcher://') -or (([string]$game.name) -match '(?i)fortnite')
            if (-not $isEpic) { continue }
            $minutes = 0
            try { $minutes = Get-EpicMinutesForGame $game $epicMap } catch { $minutes = 0 }
            if ($minutes -le 0) { continue }
            if (Apply-LauncherImportMinutes $game $minutes $null) { $changed = $true }
        }
    }
    foreach ($game in @($script:Store.games)) {
        $before = 0
        try { $before = [int]$game.playtimeSeconds } catch { $before = 0 }
        Update-GameTotals ([string]$game.id)
        if ([int]$game.playtimeSeconds -ne $before) { $changed = $true }
    }
    if ($changed) { Save-Store }
    return $changed
}

function Set-GameField {
    param($Game, [string]$Name, $Value)
    try {
        Set-NoteProperty $Game $Name $Value
    } catch {
        throw ("Set-GameField " + $Name + " " + $_.Exception.Message)
    }
}

function Test-CachedPathExists {
    param([string]$Path)
    if (-not $Path) { return $false }
    if (-not $script:PathExistsCache -or -not $script:PathExistsCacheAt -or ((Get-Date) - $script:PathExistsCacheAt).TotalSeconds -gt 90) {
        $script:PathExistsCache = @{}
        $script:PathExistsCacheAt = Get-Date
    }
    if ($script:PathExistsCache.ContainsKey($Path)) {
        return [bool]$script:PathExistsCache[$Path]
    }
    $exists = $false
    try { $exists = Test-Path -LiteralPath $Path } catch { $exists = $false }
    $script:PathExistsCache[$Path] = $exists
    return $exists
}

function Format-Game {
    param($Game)
    $exe = ''
    if ($Game.exePath) { $exe = [string]$Game.exePath }
    $install = ''
    if ($Game.installDir) { $install = [string]$Game.installDir }
    $goal = $null
    if ($null -ne $Game.goalHours -and [string]$Game.goalHours -ne '') {
        $goal = [double]$Game.goalHours
    }
    $cover = ''
    if ($Game.cover) { $cover = [string]$Game.cover }
    if ($cover.StartsWith('/covers/')) {
        $coverPath = ($cover -split '\?', 2)[0]
        $coverFile = Join-Path (Join-Path $script:DataDir 'covers') ([System.IO.Path]::GetFileName($coverPath))
        if (Test-CachedPathExists $coverFile) {
            try {
                $stamp = (Get-Item -LiteralPath $coverFile).LastWriteTimeUtc.Ticks
                $cover = $coverPath + '?v=' + $stamp
            } catch {
                $cover = $coverPath
            }
        } else {
            $cover = $coverPath
        }
    }
    $last = $null
    if ($Game.lastPlayed) { $last = [string]$Game.lastPlayed }
    $added = $null
    if ($Game.addedAt) { $added = [string]$Game.addedAt }
    $exeOk = [bool]($exe -and (Test-CachedPathExists $exe))
    $installOk = [bool]($install -and (Test-CachedPathExists $install))
    [ordered]@{
        id = [string]$Game.id
        name = [string]$Game.name
        platform = $(if ($Game.platform) { [string]$Game.platform } else { 'manual' })
        appId = $(if ($Game.appId) { [string]$Game.appId } else { '' })
        exePath = $exe
        exeNames = @(Convert-StringArray $Game.exeNames)
        installDir = $install
        launchUrl = $(if ($Game.launchUrl) { [string]$Game.launchUrl } else { '' })
        cover = $cover
        status = $(if ($Game.status) { [string]$Game.status } else { 'backlog' })
        rating = $(if ($Game.rating) { [int]$Game.rating } else { 0 })
        notes = $(if ($null -ne $Game.notes) { [string]$Game.notes } else { '' })
        tags = @(Convert-StringArray $Game.tags)
        favorite = [bool]$Game.favorite
        pinned = [bool]$Game.pinned
        hidden = [bool]$Game.hidden
        playtimeSeconds = $(if ($Game.playtimeSeconds) { [int]$Game.playtimeSeconds } else { 0 })
        lastPlayed = $last
        addedAt = $added
        goalHours = $goal
        exeExists = $exeOk
        installExists = $installOk
        installed = [bool]($exeOk -or $installOk -or ([string]$Game.platform -eq 'manual') -or -not $Game.platform)
    }
}

function Format-Session {
    param($Session)
    $ended = $null
    if ($Session.endedAt) { $ended = [string]$Session.endedAt }
    $seed = 0
    try {
        if ($Session.PSObject.Properties['seedSeconds'] -and $null -ne $Session.seedSeconds) {
            $seed = [Math]::Max(0, [int]$Session.seedSeconds)
        }
    } catch { $seed = 0 }
    $row = [ordered]@{
        id = [string]$Session.id
        gameId = [string]$Session.gameId
        startedAt = [string]$Session.startedAt
        endedAt = $ended
        seconds = $(if ($Session.seconds) { [int]$Session.seconds } else { 0 })
        source = $(if ($Session.source) { [string]$Session.source } else { 'manual' })
    }
    if ($seed -gt 0) { $row.seedSeconds = $seed }
    return $row
}

function Get-SnapshotObject {
    $games = New-Object System.Collections.Generic.List[object]
    foreach ($game in @($script:Store.games)) { $games.Add((Format-Game $game)) }
    $sessions = New-Object System.Collections.Generic.List[object]
    foreach ($session in @($script:Store.sessions)) { $sessions.Add((Format-Session $session)) }
    $active = $null
    if ($script:ActiveGameId) { $active = [string]$script:ActiveGameId }
    [ordered]@{
        games = $games
        sessions = $sessions
        activeGameId = $active
        serverTime = (Get-Date).ToString('o')
        theme = $(if ($script:Store.settings.theme) { [string]$script:Store.settings.theme } else { 'ink' })
        trackers = (Get-TrackerSnapshot)
        discord = (Get-DiscordConfig)
    }
}

function Format-Tracker {
    param($Item)
    $text = {
        param($Value)
        if ($null -eq $Value) { return '' }
        return [string]$Value
    }
    $num = {
        param($Value)
        if ($null -eq $Value -or [string]$Value -eq '') { return 0 }
        return [double]$Value
    }
    [ordered]@{
        id = [string]$Item.id
        title = [string]$Item.title
        detail = (& $text $Item.detail)
        notes = (& $text $Item.notes)
        gameId = (& $text $Item.gameId)
        kind = $(if ($Item.kind) { [string]$Item.kind } else { 'custom' })
        target = (& $num $Item.target)
        progress = (& $num $Item.progress)
        count = $(if ($null -ne $Item.count) { [int]$Item.count } else { 0 })
        step = $(if ($Item.step) { [int]$Item.step } else { 1 })
        value = (& $text $Item.value)
        unit = (& $text $Item.unit)
        deadline = (& $text $Item.deadline)
        due = (& $text $Item.due)
        date = (& $text $Item.date)
        done = [bool]$Item.done
        createdAt = (& $text $Item.createdAt)
    }
}

function Get-TrackerSnapshot {
    $pack = [ordered]@{}
    foreach ($key in @('goals', 'missions', 'achievements', 'records', 'counters')) {
        $list = New-Object System.Collections.Generic.List[object]
        $bucket = Get-TrackerBucket $key
        foreach ($item in $bucket) {
            if ($item) { $list.Add((Format-Tracker $item)) }
        }
        $pack[$key] = $list
    }
    return $pack
}

function Find-Tracker {
    param([string]$Kind, [string]$Id)
    $bucket = Get-TrackerBucket $Kind
    foreach ($item in $bucket) {
        if ($item -and [string]$item.id -eq $Id) { return $item }
    }
    return $null
}

function Add-Tracker {
    param([string]$Kind, $Body)
    Ensure-TrackerLists
    $allowed = @('goals', 'missions', 'achievements', 'records', 'counters')
    if ($allowed -notcontains $Kind) { throw 'Unknown tracker' }
    $title = ''
    if ($Body.title) { $title = ([string]$Body.title).Trim() }
    if (-not $title) { throw 'Give it a name.' }
    if ($title.Length -gt 80) { $title = $title.Substring(0, 80) }
    $trackerKind = 'custom'
    if ($Body.kind) { $trackerKind = [string]$Body.kind }
    $item = [pscustomobject]@{
        id = (New-PlaylogId 't')
        title = $title
        detail = $(if ($Body.detail) { [string]$Body.detail } else { '' })
        notes = $(if ($Body.notes) { [string]$Body.notes } else { '' })
        gameId = $(if ($Body.gameId) { [string]$Body.gameId } else { '' })
        kind = $trackerKind
        target = $(if ($Body.target) { [double]$Body.target } else { 1 })
        progress = $(if ($Body.progress) { [double]$Body.progress } else { 0 })
        count = $(if ($Body.count) { [int]$Body.count } else { 0 })
        step = $(if ($Body.step) { [int]$Body.step } else { 1 })
        value = $(if ($Body.value) { [string]$Body.value } else { '' })
        unit = $(if ($Body.unit) { [string]$Body.unit } else { '' })
        deadline = $(if ($Body.deadline) { [string]$Body.deadline } else { '' })
        due = $(if ($Body.due) { [string]$Body.due } else { '' })
        date = $(if ($Body.date) { [string]$Body.date } else { '' })
        done = [bool]$Body.done
        createdAt = (Get-Date).ToString('o')
    }
    $bucket = Get-TrackerBucket $Kind
    [void]$bucket.Add($item)
    return $item
}

function Update-Tracker {
    param([string]$Kind, [string]$Id, $Patch)
    $item = Find-Tracker $Kind $Id
    if (-not $item) { throw 'Not found' }
    if ($null -eq $Patch) { return }
    foreach ($prop in @($Patch.PSObject.Properties)) {
        switch ($prop.Name) {
            'title' { if ([string]$prop.Value) { $item.title = ([string]$prop.Value).Trim() } }
            'detail' { $item.detail = [string]$prop.Value }
            'notes' { $item.notes = [string]$prop.Value }
            'gameId' { $item.gameId = [string]$prop.Value }
            'kind' { $item.kind = [string]$prop.Value }
            'target' { $item.target = [double]$prop.Value }
            'progress' { $item.progress = [double]$prop.Value }
            'count' { $item.count = [int]$prop.Value }
            'step' { $item.step = [int]$prop.Value }
            'value' { $item.value = [string]$prop.Value }
            'unit' { $item.unit = [string]$prop.Value }
            'deadline' { $item.deadline = [string]$prop.Value }
            'due' { $item.due = [string]$prop.Value }
            'date' { $item.date = [string]$prop.Value }
            'done' { $item.done = [bool]$prop.Value }
        }
    }
}

function Remove-Tracker {
    param([string]$Kind, [string]$Id)
    $item = Find-Tracker $Kind $Id
    if (-not $item) { return $false }
    $bucket = Get-TrackerBucket $Kind
    [void]$bucket.Remove($item)
    return $true
}

function Get-GameNameKey {
    param([string]$Name)
    if (-not $Name) { return '' }
    return ([regex]::Replace(([string]$Name).ToLowerInvariant(), '[^a-z0-9]+', ''))
}

function Test-GamesSameIdentity {
    param($Left, $Right)
    if (-not $Left -or -not $Right) { return $false }
    $samePlatform = [string]$Left.platform -eq [string]$Right.platform

    $leftApp = ''
    $rightApp = ''
    try { if ($Left.appId) { $leftApp = ([string]$Left.appId).Trim() } } catch { $leftApp = '' }
    try { if ($Right.appId) { $rightApp = ([string]$Right.appId).Trim() } } catch { $rightApp = '' }
    if ($leftApp -and $rightApp -and $samePlatform -and $leftApp -eq $rightApp) { return $true }

    $leftExe = ''
    $rightExe = ''
    try { if ($Left.exePath) { $leftExe = [string]$Left.exePath } } catch { $leftExe = '' }
    try { if ($Right.exePath) { $rightExe = [string]$Right.exePath } } catch { $rightExe = '' }
    if ($leftExe -and $rightExe -and ($leftExe -ieq $rightExe)) { return $true }

    $leftLaunch = ''
    $rightLaunch = ''
    try { if ($Left.launchUrl) { $leftLaunch = ([string]$Left.launchUrl).Trim() } } catch { $leftLaunch = '' }
    try { if ($Right.launchUrl) { $rightLaunch = ([string]$Right.launchUrl).Trim() } } catch { $rightLaunch = '' }
    if ($leftLaunch -and $rightLaunch -and ($leftLaunch -ieq $rightLaunch)) { return $true }

    $leftName = Get-GameNameKey ([string]$Left.name)
    $rightName = Get-GameNameKey ([string]$Right.name)
    if ($samePlatform -and $leftName -and $leftName -eq $rightName) { return $true }
    return $false
}

function Find-GameInLibrary {
    param($Candidate, $ExcludeIds)
    $skip = @{}
    if ($ExcludeIds) {
        if ($ExcludeIds -is [hashtable]) {
            foreach ($key in @($ExcludeIds.Keys)) { $skip[[string]$key] = $true }
        } else {
            foreach ($id in @($ExcludeIds)) {
                if ($id) { $skip[[string]$id] = $true }
            }
        }
    }
    foreach ($game in @($script:Store.games)) {
        if (-not $game) { continue }
        $gid = [string]$game.id
        if ($gid -and $skip.ContainsKey($gid)) { continue }
        if (Test-GamesSameIdentity $game $Candidate) { return $game }
    }
    return $null
}

function Test-GameInLibrary {
    param($Candidate)
    return [bool](Find-GameInLibrary $Candidate)
}

function Remap-GameId {
    param([string]$FromId, [string]$ToId)
    if (-not $FromId -or -not $ToId -or $FromId -eq $ToId) { return $false }
    $game = Find-Game $FromId
    if (-not $game) { return $false }
    # Destination id must not already belong to a different game.
    $existing = Find-Game $ToId
    if ($existing) { return $false }
    Set-NoteProperty $game 'id' $ToId
    $script:GameIndex = $null
    foreach ($session in @($script:Store.sessions)) {
        if ([string]$session.gameId -eq $FromId) {
            Set-NoteProperty $session 'gameId' $ToId
        }
    }
    if ([string]$script:ActiveGameId -eq $FromId) { $script:ActiveGameId = $ToId }
    return $true
}

function Merge-LocalGameFields {
    param($Keeper, $Donor)
    if (-not $Keeper -or -not $Donor) { return }
    foreach ($name in @(
        'name', 'platform', 'appId', 'exeNames', 'launchUrl', 'status', 'rating', 'notes',
        'tags', 'cover', 'exePath', 'installDir', 'addedAt', 'goalHours'
    )) {
        $have = $null
        $extra = $null
        try { if ($Keeper.PSObject.Properties[$name]) { $have = $Keeper.$name } } catch { $have = $null }
        try { if ($Donor.PSObject.Properties[$name]) { $extra = $Donor.$name } } catch { $extra = $null }
        $haveEmpty = $false
        if ($null -eq $have) { $haveEmpty = $true }
        elseif ($have -is [string] -and -not $have) { $haveEmpty = $true }
        elseif ($have -is [System.Collections.IEnumerable] -and -not ($have -is [string]) -and (@($have).Count -eq 0)) { $haveEmpty = $true }
        if ($haveEmpty -and $null -ne $extra -and "$extra" -ne '') {
            Set-NoteProperty $Keeper $name $extra
        }
    }
    foreach ($flag in @('favorite', 'pinned', 'hidden')) {
        $left = $false
        $right = $false
        try { if ($Keeper.$flag) { $left = [bool]$Keeper.$flag } } catch { $left = $false }
        try { if ($Donor.$flag) { $right = [bool]$Donor.$flag } } catch { $right = $false }
        if ($left -or $right) { Set-NoteProperty $Keeper $flag $true }
    }
    $leftLast = $null
    $rightLast = $null
    try { if ($Keeper.lastPlayed) { $leftLast = [datetime]::Parse([string]$Keeper.lastPlayed) } } catch { $leftLast = $null }
    try { if ($Donor.lastPlayed) { $rightLast = [datetime]::Parse([string]$Donor.lastPlayed) } } catch { $rightLast = $null }
    if ($rightLast -and (-not $leftLast -or $rightLast -gt $leftLast)) {
        Set-NoteProperty $Keeper 'lastPlayed' ([string]$Donor.lastPlayed)
    }
}

function Get-GameDuplicateScore {
    param($Game)
    if (-not $Game) { return 0 }
    $score = 0
    try { $score += [int]$Game.playtimeSeconds } catch { $score += 0 }
    $sessions = 0
    $gid = [string]$Game.id
    foreach ($session in @($script:Store.sessions)) {
        if ([string]$session.gameId -eq $gid) { $sessions++ }
    }
    $score += ($sessions * 10)
    foreach ($name in @('appId', 'launchUrl', 'exePath', 'cover', 'notes')) {
        try {
            if ($Game.$name -and [string]$Game.$name) { $score += 5 }
        } catch {}
    }
    return $score
}

function Merge-DuplicateGamePair {
    param($Keeper, $Loser)
    if (-not $Keeper -or -not $Loser) { return $false }
    $keepId = [string]$Keeper.id
    $loseId = [string]$Loser.id
    if (-not $keepId -or -not $loseId -or $keepId -eq $loseId) { return $false }

    $knownSessionIds = @{}
    foreach ($session in @($script:Store.sessions)) {
        if ([string]$session.gameId -eq $keepId -and $session.id) {
            $knownSessionIds[[string]$session.id] = $true
        }
    }
    foreach ($session in @($script:Store.sessions)) {
        if ([string]$session.gameId -ne $loseId) { continue }
        $sid = [string]$session.id
        if ($sid -and $knownSessionIds.ContainsKey($sid)) {
            [void]$script:Store.sessions.Remove($session)
            continue
        }
        Set-NoteProperty $session 'gameId' $keepId
        if ($sid) { $knownSessionIds[$sid] = $true }
    }

    Merge-LocalGameFields $Keeper $Loser
    [void]$script:Store.games.Remove($Loser)
    $script:GameIndex = $null
    if ([string]$script:ActiveGameId -eq $loseId) { $script:ActiveGameId = $keepId }
    Update-GameTotals $keepId
    return $true
}

function Repair-LibraryDuplicates {
    param([string]$PreferId)
    $removed = 0
    $mergedPairs = 0
    $guard = 0
    while ($guard -lt 200) {
        $guard++
        $games = @($script:Store.games)
        $pair = $null
        for ($i = 0; $i -lt $games.Count; $i++) {
            $left = $games[$i]
            if (-not $left) { continue }
            for ($j = $i + 1; $j -lt $games.Count; $j++) {
                $right = $games[$j]
                if (-not $right) { continue }
                if (-not (Test-GamesSameIdentity $left $right)) { continue }
                $keeper = $left
                $loser = $right
                $leftId = [string]$left.id
                $rightId = [string]$right.id
                if ($PreferId) {
                    if ($rightId -eq $PreferId -and $leftId -ne $PreferId) {
                        $keeper = $right
                        $loser = $left
                    }
                } else {
                    $leftScore = Get-GameDuplicateScore $left
                    $rightScore = Get-GameDuplicateScore $right
                    if ($rightScore -gt $leftScore) {
                        $keeper = $right
                        $loser = $left
                    }
                }
                $pair = @{ Keeper = $keeper; Loser = $loser }
                break
            }
            if ($pair) { break }
        }
        if (-not $pair) { break }
        if (Merge-DuplicateGamePair $pair.Keeper $pair.Loser) {
            $mergedPairs++
            $removed++
        } else {
            break
        }
    }
    return @{
        merged = $mergedPairs
        removed = $removed
        remaining = (Measure-LibraryDuplicateCount)
    }
}

function Measure-LibraryDuplicateCount {
    $games = @($script:Store.games)
    $claimed = @{}
    $extras = 0
    for ($i = 0; $i -lt $games.Count; $i++) {
        $left = $games[$i]
        if (-not $left) { continue }
        $leftId = [string]$left.id
        if (-not $leftId -or $claimed.ContainsKey($leftId)) { continue }
        $claimed[$leftId] = $true
        for ($j = $i + 1; $j -lt $games.Count; $j++) {
            $right = $games[$j]
            if (-not $right) { continue }
            $rightId = [string]$right.id
            if (-not $rightId -or $claimed.ContainsKey($rightId)) { continue }
            if (Test-GamesSameIdentity $left $right) {
                $claimed[$rightId] = $true
                $extras++
            }
        }
    }
    return $extras
}

function Add-PlaySession {
    param(
        [string]$GameId,
        [int]$Seconds,
        [string]$Source,
        [datetime]$StartedAt,
        $EndedAt
    )
    $session = [pscustomobject]@{
        id = (New-PlaylogId 's')
        gameId = $GameId
        startedAt = $StartedAt.ToString('o')
        endedAt = $(if ($EndedAt) { ([datetime]$EndedAt).ToString('o') } else { $null })
        seconds = [int]$Seconds
        source = $Source
    }
    [void]$script:Store.sessions.Add($session)
    Update-GameTotals $GameId
    return $session
}

function Get-DismissKeys {
    param($Item)
    $keys = New-Object System.Collections.Generic.List[string]
    function Add-DismissKey([string]$Value) {
        if (-not $Value) { return }
        $text = $Value.Trim().ToLowerInvariant()
        if (-not $text) { return }
        if (-not $keys.Contains($text)) { [void]$keys.Add($text) }
    }
    if (-not $Item) { return $keys }
    $platform = ''
    try { if ($Item.platform) { $platform = ([string]$Item.platform).Trim().ToLowerInvariant() } } catch { $platform = '' }
    $appId = ''
    try { if ($Item.appId) { $appId = ([string]$Item.appId).Trim() } } catch { $appId = '' }
    $name = ''
    try { if ($Item.name) { $name = ([string]$Item.name).Trim() } } catch { $name = '' }
    $launch = ''
    try { if ($Item.launchUrl) { $launch = [string]$Item.launchUrl } } catch { $launch = '' }

    # Legacy format used by earlier builds.
    if ($platform -and $appId) { Add-DismissKey ($platform + ':' + $appId) }
    if ($platform -and $appId) { Add-DismissKey ($platform + ':id:' + $appId) }
    if ($platform -and $name) { Add-DismissKey ($platform + ':name:' + $name) }
    if ($name) { Add-DismissKey ('name:' + $name) }
    if ($launch -match '(?i)com\.epicgames\.launcher://apps/([^?]+)') {
        $decoded = [uri]::UnescapeDataString($Matches[1])
        if ($decoded) {
            Add-DismissKey ('epic:launch:' + $decoded)
            if ($decoded -match ':') {
                $parts = $decoded.Split(':', 3)
                if ($parts.Count -ge 3 -and $parts[2]) { Add-DismissKey ('epic:app:' + $parts[2]) }
                if ($parts.Count -ge 2 -and $parts[1]) { Add-DismissKey ('epic:id:' + $parts[1]) }
            } else {
                Add-DismissKey ('epic:app:' + $decoded)
            }
        }
    }
    return $keys
}

function Test-Dismissed {
    param($Candidate)
    if (-not $Candidate) { return $false }
    Ensure-TrackerLists
    $list = $script:Store.settings.PSObject.Properties['dismissed'].Value
    if (-not $list -or $list.Count -eq 0) { return $false }
    $wanted = @{}
    foreach ($entry in $list) {
        if ($entry) { $wanted[([string]$entry).Trim().ToLowerInvariant()] = $true }
    }
    foreach ($key in @(Get-DismissKeys $Candidate)) {
        if ($wanted.ContainsKey($key)) { return $true }
    }
    return $false
}

function Remove-GameById {
    param([string]$Id)
    $game = Find-Game $Id
    if (-not $game) { return $false }
    Ensure-TrackerLists
    $list = $script:Store.settings.PSObject.Properties['dismissed'].Value
    foreach ($key in @(Get-DismissKeys $game)) {
        $known = $false
        foreach ($entry in $list) {
            if ([string]$entry -eq $key) { $known = $true; break }
        }
        if (-not $known) { [void]$list.Add($key) }
    }
    [void]$script:Store.games.Remove($game)
    $doomed = @($script:Store.sessions | Where-Object { [string]$_.gameId -eq $Id })
    foreach ($session in $doomed) { [void]$script:Store.sessions.Remove($session) }
    if ($script:ActiveGameId -eq $Id) { $script:ActiveGameId = $null }
    return $true
}

function Remove-SessionById {
    param([string]$Id)
    $target = $null
    foreach ($session in @($script:Store.sessions)) {
        if ([string]$session.id -eq $Id) { $target = $session; break }
    }
    if (-not $target) { return $false }
    $gameId = [string]$target.gameId
    [void]$script:Store.sessions.Remove($target)
    Update-GameTotals $gameId
    return $true
}
