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
    foreach ($key in @('launchAtLogin', 'discordClientId', 'discordEnabled', 'playtimeModel', 'libraryPushRevision', 'stats', 'toolPlaytimeRepair', 'coverFillRev')) {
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

function Read-StoreFileText {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    $utf8 = New-Object System.Text.UTF8Encoding $false
    try {
        $text = [System.IO.File]::ReadAllText($Path, $utf8)
        if ($text -and $text.Trim().Length -gt 0) { return $text }
    } catch {}
    return $null
}

function Convert-StoreText {
    param([string]$Text)
    if (-not $Text) { return $null }
    try {
        $raw = $Text | ConvertFrom-Json
        if ($null -eq $raw) { return $null }
        return $raw
    } catch {
        return $null
    }
}

function Move-CorruptStoreFile {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return }
    $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
    $dest = $Path + '.corrupt-' + $stamp
    try { Move-Item -LiteralPath $Path -Destination $dest -Force } catch {}
}

function Load-Store {
    $path = $script:StorePath
    $bak = $path + '.bak'
    $good = $path + '.good'
    $candidates = @($path, $bak, $good)
    $loaded = $null
    $loadedFrom = $null
    foreach ($candidate in $candidates) {
        $text = Read-StoreFileText $candidate
        if (-not $text) { continue }
        $raw = Convert-StoreText $text
        if ($null -eq $raw) { continue }
        $loaded = $raw
        $loadedFrom = $candidate
        break
    }
    if ($null -eq $loaded) {
        # Do not Save-Store over a corrupt file: File.Replace would copy the bad JSON onto .bak
        # and wipe the last good backup. Quarantine unreadable copies and start empty only
        # when nothing recoverable remains.
        foreach ($candidate in $candidates) {
            if ((Test-Path -LiteralPath $candidate) -and -not (Convert-StoreText (Read-StoreFileText $candidate))) {
                Move-CorruptStoreFile $candidate
            }
        }
        $script:Store = New-EmptyStore
        Ensure-TrackerLists
        if (-not (Test-Path -LiteralPath $path)) { Save-Store }
        return
    }
    try {
        $script:Store = Convert-RawStore $loaded
        Ensure-TrackerLists
        $bootRemoved = 0
        $splitChanged = $false
        $launcherChanged = $false
        try { $splitChanged = [bool](Repair-MinecraftDungeonsSplit) } catch { $splitChanged = $false }
        try { $launcherChanged = [bool](Repair-MinecraftLauncherRows) } catch { $launcherChanged = $false }
        try { $bootRemoved = [int](Invoke-LibraryBootDedupe) } catch { $bootRemoved = 0 }
        if ($bootRemoved -gt 0 -or $splitChanged -or $launcherChanged -or ($loadedFrom -and $loadedFrom -ne $path)) {
            # Persist recovered copies and the one-time boot duplicate sweep.
            Save-Store
        }
    } catch {
        $script:Store = New-EmptyStore
        Ensure-TrackerLists
    }
}

function Invalidate-StoreCache {
    $script:StoreRevision = [int]$script:StoreRevision + 1
    $script:SnapshotBytes = $null
    $script:SnapshotKey = $null
    $script:GameIndex = $null
    $script:SessionIndex = $null
}

function Invalidate-SessionIndex {
    $script:SessionIndex = $null
}

function Write-StoreDisk {
    param([switch]$SkipGoodCopy)
    $dir = Split-Path -Parent $script:StorePath
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
    }
    if (-not $script:SkipPlayStatsOnSave) {
        try { [void](Update-PlayStats) } catch {}
    }
    $json = $script:Store | ConvertTo-Json -Depth 12
    if (-not $json -or $json.Trim().Length -lt 2) { return }
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $tmp = $script:StorePath + '.tmp'
    [System.IO.File]::WriteAllText($tmp, $json, $utf8)
    if (Test-Path -LiteralPath $script:StorePath) {
        [System.IO.File]::Replace($tmp, $script:StorePath, ($script:StorePath + '.bak'), $true)
    } else {
        [System.IO.File]::Move($tmp, $script:StorePath)
    }
    if (-not $SkipGoodCopy) {
        try {
            Copy-Item -LiteralPath $script:StorePath -Destination ($script:StorePath + '.good') -Force
        } catch {}
    }
    $script:StoreDirty = $false
    $script:StoreSaveDue = $null
}

function Save-Store {
    param([switch]$SkipStats)
    # Structural / user mutation: bump revision (invalidates snapshot ETag) and persist now.
    Invalidate-StoreCache
    $script:SkipPlayStatsOnSave = [bool]$SkipStats
    try { Write-StoreDisk } finally { $script:SkipPlayStatsOnSave = $false }
}

function Save-StoreSoft {
    # Live second ticks only: keep the cached snapshot/ETag so polls can 304.
    # The UI advances open clocks locally; disk write is debounced.
    $script:StoreDirty = $true
    $seconds = 12
    if ($script:ActiveGameId) { $seconds = 45 }
    elseif (Get-Command Test-PlaylogUiHidden -ErrorAction SilentlyContinue) {
        try { if (Test-PlaylogUiHidden) { $seconds = 30 } } catch {}
    }
    $due = (Get-Date).AddSeconds($seconds)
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
    if ($Force) {
        Write-StoreDisk
        return
    }
    # Live flushes rewrite library.json. Skip the extra stats walk until a structural save.
    $script:SkipPlayStatsOnSave = $true
    try { Write-StoreDisk -SkipGoodCopy } finally { $script:SkipPlayStatsOnSave = $false }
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

function Ensure-SessionIndex {
    if ($script:SessionIndex) { return }
    $map = @{}
    foreach ($session in @($script:Store.sessions)) {
        if (-not $session) { continue }
        $id = [string]$session.gameId
        if (-not $id) { continue }
        if (-not $map.ContainsKey($id)) {
            $map[$id] = New-Object System.Collections.Generic.List[object]
        }
        [void]$map[$id].Add($session)
    }
    $script:SessionIndex = $map
}

function Get-GameSessions {
    param([string]$GameId)
    if (-not $GameId) { return }
    Ensure-SessionIndex
    if ($script:SessionIndex.ContainsKey($GameId)) {
        foreach ($session in $script:SessionIndex[$GameId]) { $session }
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
    Set-NoteProperty $game 'playtimeSeconds' ([int]($import + $auto + $manual))
    if ($last) { Set-NoteProperty $game 'lastPlayed' $last.ToString('o') }
    else { Set-NoteProperty $game 'lastPlayed' $null }
}

function Get-SessionFoldedSeconds {
    param($Session)
    try {
        if ($Session.PSObject.Properties['foldedSeconds'] -and $null -ne $Session.foldedSeconds) {
            return [Math]::Max(0, [int]$Session.foldedSeconds)
        }
    } catch {}
    return 0
}

function Get-SessionSpanSeconds {
    # Wall-clock length of an ended auto session; 0 when it cannot be known.
    param($Session)
    if ([string]$Session.source -ne 'auto' -or -not $Session.endedAt -or -not $Session.startedAt) { return 0 }
    try {
        $span = ([datetime]::Parse([string]$Session.endedAt) - [datetime]::Parse([string]$Session.startedAt)).TotalSeconds
        return [int][Math]::Max(0, [Math]::Floor($span))
    } catch { return 0 }
}

function Get-SessionPlayedSeconds {
    # Session.seconds is only the part the launcher total does not cover yet. Add back what was folded into it.
    param($Session)
    $sec = 0
    try { $sec = [Math]::Max(0, [int]$Session.seconds) } catch { $sec = 0 }
    $folded = Get-SessionFoldedSeconds $Session
    if ($folded -le 0) { return $sec }
    $whole = $sec + $folded
    # A cloud copy can restore the unfolded seconds next to foldedSeconds; never exceed the real session length.
    $span = Get-SessionSpanSeconds $Session
    if ($span -gt 0 -and $whole -gt $span) { $whole = [Math]::Max($sec, $span) }
    return [int]$whole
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
        $fold = [Math]::Min($credit, $left)
        $left -= $fold
        $session.seconds = $sec - $fold
        # Lifetime hours now come from the launcher, but streaks and weekly hours still need the real play length.
        Set-NoteProperty $session 'foldedSeconds' ((Get-SessionFoldedSeconds $session) + $fold)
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
            $steamSeconds = [Math]::Max(0, $minutes) * 60
            $prevSteam = $null
            try {
                if ($game.PSObject.Properties['steamPlaytimeSeconds'] -and $null -ne $game.steamPlaytimeSeconds) {
                    $prevSteam = [int]$game.steamPlaytimeSeconds
                }
            } catch { $prevSteam = $null }
            if ($null -eq $prevSteam -or $prevSteam -ne $steamSeconds) {
                Set-NoteProperty $game 'steamPlaytimeSeconds' $steamSeconds
                $changed = $true
            }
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
        $script:CoverStampCache = @{}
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

function Get-CoverDirIndex {
    if ($script:CoverDirIndex -and $script:CoverDirIndexAt -and ((Get-Date) - $script:CoverDirIndexAt).TotalSeconds -lt 30) {
        return $script:CoverDirIndex
    }
    $map = @{}
    $dir = Join-Path $script:DataDir 'covers'
    try {
        if ([System.IO.Directory]::Exists($dir)) {
            foreach ($file in [System.IO.Directory]::EnumerateFiles($dir)) {
                $name = [System.IO.Path]::GetFileName($file)
                try { $map[$name] = [string]([System.IO.File]::GetLastWriteTimeUtc($file).Ticks) } catch { $map[$name] = '1' }
            }
        }
    } catch {}
    $script:CoverDirIndex = $map
    $script:CoverDirIndexAt = Get-Date
    return $map
}

function Get-CachedCoverStamp {
    param([string]$Path)
    if (-not $Path) { return '' }
    $name = [System.IO.Path]::GetFileName($Path)
    $index = Get-CoverDirIndex
    if ($index.ContainsKey($name)) { return [string]$index[$name] }
    return ''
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
        $stamp = Get-CachedCoverStamp $coverFile
        if ($stamp) { $cover = $coverPath + '?v=' + $stamp }
        else { $cover = $coverPath }
    }
    $last = $null
    if ($Game.lastPlayed) { $last = [string]$Game.lastPlayed }
    $added = $null
    if ($Game.addedAt) { $added = [string]$Game.addedAt }
    $exeOk = $false
    $installOk = $false
    if ($exe) {
        try { $exeOk = [bool](Test-CachedPathExists $exe) } catch { $exeOk = $false }
    }
    if ($install) {
        try { $installOk = [bool](Test-CachedPathExists $install) } catch { $installOk = $false }
    }
    $row = [ordered]@{
        id = [string]$Game.id
        name = [string]$Game.name
        platform = $(if ($Game.platform) { [string]$Game.platform } else { 'manual' })
        appId = $(if ($Game.appId) { [string]$Game.appId } else { '' })
        exePath = $exe
        exeNames = @(Convert-StringArray $Game.exeNames)
        installDir = $install
        launchUrl = $(if ($Game.launchUrl) { [string]$Game.launchUrl } else { '' })
        cover = $cover
        hasCover = [bool]($(try { $Game.hasCover } catch { $false }))
        coverSkip = [bool]($(try { $Game.coverSkip } catch { $false }))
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
    $steamSeconds = $null
    try {
        if ([string]$Game.platform -eq 'steam' -and $Game.PSObject.Properties['steamPlaytimeSeconds'] -and $null -ne $Game.steamPlaytimeSeconds) {
            $steamSeconds = [Math]::Max(0, [int]$Game.steamPlaytimeSeconds)
        }
    } catch { $steamSeconds = $null }
    if ($null -eq $steamSeconds -and [string]$Game.platform -eq 'steam') {
        $import = 0
        $foundImport = $false
        foreach ($session in @(Get-GameSessions ([string]$Game.id))) {
            if ([string]$session.source -ne 'import') { continue }
            $foundImport = $true
            $sec = 0
            try { $sec = [int]$session.seconds } catch { $sec = 0 }
            if ($sec -gt $import) { $import = $sec }
        }
        if ($foundImport) { $steamSeconds = [Math]::Max(0, $import) }
    }
    if ($null -ne $steamSeconds) { $row.steamPlaytimeSeconds = $steamSeconds }
    return $row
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
    $folded = Get-SessionFoldedSeconds $Session
    if ($folded -gt 0) { $row.foldedSeconds = $folded }
    return $row
}

function Get-PlaylogDayKey {
    param([datetime]$When)
    return ([string]$When.Year + '-' + [string]$When.Month + '-' + [string]$When.Day)
}

function Get-SessionOverlapSeconds {
    param($Session, [datetime]$Start, [datetime]$End)
    if (-not $Session -or [string]$Session.source -eq 'import' -or -not $Session.startedAt) { return 0 }
    try {
        $began = [datetime]::Parse([string]$Session.startedAt)
    } catch {
        return 0
    }
    $finished = $began.AddSeconds((Get-SessionPlayedSeconds $Session))
    $overlapStart = $began
    if ($Start -gt $overlapStart) { $overlapStart = $Start }
    $overlapEnd = $finished
    if ($End -lt $overlapEnd) { $overlapEnd = $End }
    $span = ($overlapEnd - $overlapStart).TotalSeconds
    if ($span -gt 0) { return [int][Math]::Floor($span) }
    return 0
}

function Get-PlayStats {
    $now = Get-Date
    $dayKey = Get-PlaylogDayKey $now.Date
    $rev = 0
    try { $rev = [int]$script:StoreRevision } catch { $rev = 0 }
    if ($script:PlayStatsCache -and [int]$script:PlayStatsCacheRev -eq $rev -and [string]$script:PlayStatsCacheDay -eq $dayKey) {
        return $script:PlayStatsCache
    }
    $todayStart = $now.Date
    $todayEnd = $todayStart.AddDays(1)
    $weekStart = $todayStart.AddDays(-6)
    $dayTotals = @{}
    $played = New-Object 'System.Collections.Generic.HashSet[string]'
    $todaySeconds = 0
    $weekSeconds = 0
    $totalSeconds = 0
    foreach ($game in @($script:Store.games)) {
        if (-not $game -or $game.hidden) { continue }
        try { $totalSeconds += [Math]::Max(0, [int]$game.playtimeSeconds) } catch {}
    }
    $horizon = $todayStart.AddDays(-399)
    foreach ($session in @($script:Store.sessions)) {
        if (-not $session -or [string]$session.source -eq 'import' -or -not $session.startedAt) { continue }
        try { $began = [datetime]::Parse([string]$session.startedAt) } catch { continue }
        $sec = Get-SessionPlayedSeconds $session
        # Older libraries folded sessions without recording foldedSeconds; the clock times still prove that day was played.
        if ($sec -ge 60 -or (Get-SessionSpanSeconds $session) -ge 60) { [void]$played.Add((Get-PlaylogDayKey $began.Date)) }
        if ($sec -le 0) { continue }
        $finished = $began.AddSeconds($sec)
        $cursor = $began.Date
        if ($cursor -lt $horizon) { $cursor = $horizon }
        $lastDay = $finished.Date
        if ($finished -eq $lastDay -and $sec -gt 0) { $lastDay = $lastDay.AddDays(-1) }
        while ($cursor -le $lastDay -and $cursor -le $todayStart) {
            $overlap = Get-SessionOverlapSeconds $session $cursor $cursor.AddDays(1)
            if ($overlap -gt 0) {
                $key = Get-PlaylogDayKey $cursor
                $prev = 0
                if ($dayTotals.ContainsKey($key)) { $prev = [int]$dayTotals[$key] }
                $dayTotals[$key] = $prev + $overlap
                if ($overlap -ge 60) { [void]$played.Add($key) }
            }
            $cursor = $cursor.AddDays(1)
        }
    }
    $days = [ordered]@{}
    for ($i = 0; $i -lt 400; $i++) {
        $day = $todayStart.AddDays(-$i)
        $key = Get-PlaylogDayKey $day
        $sum = 0
        if ($dayTotals.ContainsKey($key)) { $sum = [int]$dayTotals[$key] }
        if ($sum -gt 0) { $days[$key] = $sum }
        if ($i -eq 0) { $todaySeconds = $sum }
        if ($day -ge $weekStart) { $weekSeconds += $sum }
    }
    $streak = 0
    $cursor = $todayStart
    if (-not $played.Contains((Get-PlaylogDayKey $cursor))) { $cursor = $cursor.AddDays(-1) }
    while ($played.Contains((Get-PlaylogDayKey $cursor))) {
        $streak++
        $cursor = $cursor.AddDays(-1)
    }
    $best = 0
    $run = 0
    $prev = $null
    $orderedDays = @($played | ForEach-Object {
        try { [datetime]::ParseExact($_, 'yyyy-M-d', [cultureinfo]::InvariantCulture) } catch { $null }
    } | Where-Object { $_ } | Sort-Object)
    foreach ($day in $orderedDays) {
        if ($null -eq $prev) {
            $run = 1
        } elseif (($day - $prev).TotalDays -eq 1) {
            $run++
        } else {
            $run = 1
        }
        if ($run -gt $best) { $best = $run }
        $prev = $day
    }
    $savedBest = 0
    try {
        if ($script:Store.settings.PSObject.Properties['stats'] -and $script:Store.settings.stats) {
            $savedBest = [int]$script:Store.settings.stats.bestStreak
        }
    } catch { $savedBest = 0 }
    if ($savedBest -gt $best) { $best = $savedBest }
    $stats = [ordered]@{
        dayKey = (Get-PlaylogDayKey $todayStart)
        todaySeconds = [int]$todaySeconds
        weekSeconds = [int]$weekSeconds
        totalSeconds = [int]$totalSeconds
        streak = [int]$streak
        bestStreak = [int]$best
        sessionCount = @($script:Store.sessions).Count
        days = $days
        updatedAt = $now.ToString('o')
    }
    $script:PlayStatsCache = $stats
    $script:PlayStatsCacheRev = $rev
    $script:PlayStatsCacheDay = $dayKey
    return $stats
}

function Update-PlayStats {
    Ensure-TrackerLists
    $stats = Get-PlayStats
    Set-NoteProperty $script:Store.settings 'stats' $stats
    return $stats
}

function Set-LibraryPushRevision {
    param([string]$Revision)
    if (-not $Revision) { return }
    Ensure-TrackerLists
    Set-NoteProperty $script:Store.settings 'libraryPushRevision' ([string]$Revision)
}

function Get-SnapshotObject {
    $games = New-Object System.Collections.Generic.List[object]
    foreach ($game in @($script:Store.games)) { $games.Add((Format-Game $game)) }
    $sessions = New-Object System.Collections.Generic.List[object]
    foreach ($session in @($script:Store.sessions)) { $sessions.Add((Format-Session $session)) }
    $active = $null
    if ($script:ActiveGameId) { $active = [string]$script:ActiveGameId }
    $stats = $null
    try {
        if ($script:Store.settings.PSObject.Properties['stats'] -and $script:Store.settings.stats -and $script:Store.settings.stats.dayKey) {
            $todayKey = Get-PlaylogDayKey (Get-Date)
            $saved = $script:Store.settings.stats
            $savedDays = 0
            try { if ($saved.days) { $savedDays = @($saved.days.PSObject.Properties).Count } } catch { $savedDays = 0 }
            if ([string]$saved.dayKey -eq $todayKey) {
                $stats = $saved
            }
        }
    } catch { $stats = $null }
    if (-not $stats) {
        try { $stats = Get-PlayStats } catch { $stats = $null }
    }
    $pushRev = ''
    try {
        if ($script:Store.settings.PSObject.Properties['libraryPushRevision'] -and $script:Store.settings.libraryPushRevision) {
            $pushRev = [string]$script:Store.settings.libraryPushRevision
        }
    } catch { $pushRev = '' }
    [ordered]@{
        games = $games
        sessions = $sessions
        activeGameId = $active
        closedProcessGameIds = @($script:ClosedProcessGameIds | Where-Object { $_ })
        serverTime = (Get-Date).ToString('o')
        theme = $(if ($script:Store.settings.theme) { [string]$script:Store.settings.theme } else { 'ink' })
        trackers = (Get-TrackerSnapshot)
        stats = $stats
        libraryPushRevision = $pushRev
        discord = (Get-DiscordConfig)
        steamId = $(try { Get-PlaylogSteamAccountId } catch { '' })
        activeGameDetail = $(try { Get-ActiveGameDetailText } catch { '' })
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
    $text = ([string]$Name).ToLowerInvariant()
    # Drop common edition / trademark noise so near-identical titles still collide.
    $marks = [string][char]0x00AE + [char]0x2122 + [char]0x00A9
    $text = [regex]::Replace($text, ('[' + $marks + ']'), '')
    $text = [regex]::Replace($text, '\((?:windows|pc|win32|win64|x64|gamepass|xbox|steam|epic|gog)\)', '')
    $text = [regex]::Replace($text, '[^a-z0-9]+', '')
    if ($text -in @('minecraftforwindows', 'minecraftwindows', 'minecraftlauncher', 'minecraftpreviewforwindows', 'minecraftpreview')) {
        return 'minecraft'
    }
    return $text
}

function Test-MinecraftLauncherTitle {
    param([string]$Name)
    if (-not $Name) { return $false }
    $text = ([string]$Name).ToLowerInvariant()
    $marks = [string][char]0x00AE + [char]0x2122 + [char]0x00A9
    $text = [regex]::Replace($text, ('[' + $marks + ']'), '')
    $text = [regex]::Replace($text, '[^a-z0-9]+', '')
    return $text -eq 'minecraftlauncher'
}

function Test-MinecraftLauncherExe {
    param([string]$Name)
    if (-not $Name) { return $false }
    $text = ([string]$Name).Trim().Replace('/', '\')
    $leaf = $text
    $slash = $text.LastIndexOf('\')
    if ($slash -ge 0) { $leaf = $text.Substring($slash + 1) }
    $leaf = $leaf.ToLowerInvariant()
    return $leaf -in @('minecraftlauncher.exe', 'minecraft.exe', 'minecraftinstaller.exe')
}

function Test-MinecraftLauncherInstall {
    param([string]$Path)
    if (-not $Path) { return $false }
    $norm = ([string]$Path).ToLowerInvariant().Replace('/', '\')
    while ($norm.Contains('\\')) { $norm = $norm.Replace('\\', '\') }
    if ($norm -match 'dungeons|lovika') { return $false }
    return [bool]($norm -match '\\minecraft launcher(\\|$)|\\packages\\microsoft\.4297127d64ec6|\\windowsapps\\microsoft\.4297127d64ec6')
}

function Test-MinecraftHostedHelperExe {
    param([string]$Name)
    if (-not $Name) { return $false }
    $leaf = ([string]$Name).Trim().ToLowerInvariant()
    $slash = $leaf.LastIndexOf('\')
    if ($slash -ge 0) { $leaf = $leaf.Substring($slash + 1) }
    if ($leaf -in @('java.exe', 'javaw.exe', 'gamelaunchhelper.exe')) { return $true }
    return (Test-MinecraftLauncherExe $leaf)
}

function Get-MinecraftGameInstallDir {
    $javaDir = ''
    try { if ($env:APPDATA) { $javaDir = Join-Path $env:APPDATA '.minecraft' } } catch { $javaDir = '' }
    if ($javaDir -and (Test-Path -LiteralPath $javaDir)) { return $javaDir }
    foreach ($xbox in @(
        'C:\XboxGames\Minecraft for Windows',
        'D:\XboxGames\Minecraft for Windows',
        'C:\XboxGames\Minecraft Preview for Windows',
        'D:\XboxGames\Minecraft Preview for Windows'
    )) {
        if (Test-Path -LiteralPath $xbox) { return $xbox }
    }
    return ''
}

function Repair-MinecraftLauncherRows {
    # A launcher shortcut or process must not stay in the library as the game.
    $changed = $false
    $gameExes = @('Minecraft.Windows.exe', 'Lunar Client.exe', 'Badlion Client.exe')
    foreach ($game in @($script:Store.games)) {
        if (-not $game) { continue }
        $nameKey = ''
        try { $nameKey = Get-GameNameKey ([string]$game.name) } catch { $nameKey = '' }
        if ($nameKey -ne 'minecraft') { continue }
        if (Test-MinecraftLauncherTitle ([string]$game.name)) {
            $game.name = 'Minecraft'
            $changed = $true
        }
        $exePath = ''
        try { if ($game.exePath) { $exePath = [string]$game.exePath } } catch { $exePath = '' }
        if ($exePath -and ((Test-MinecraftLauncherExe $exePath) -or (Test-MinecraftLauncherInstall $exePath) -or (Test-MinecraftHostedHelperExe $exePath))) {
            $game.exePath = ''
            $changed = $true
        }
        $installDir = ''
        try { if ($game.installDir) { $installDir = [string]$game.installDir } } catch { $installDir = '' }
        if ($installDir -and (Test-MinecraftLauncherInstall $installDir)) {
            $game.installDir = Get-MinecraftGameInstallDir
            $changed = $true
        }
        $kept = New-Object System.Collections.Generic.List[string]
        $stripped = $false
        foreach ($exeName in @(Convert-StringArray $game.exeNames)) {
            if ((Test-MinecraftLauncherExe $exeName) -or (Test-MinecraftHostedHelperExe $exeName)) { $stripped = $true; continue }
            if ($exeName -and -not $kept.Contains($exeName)) { [void]$kept.Add($exeName) }
        }
        foreach ($exeName in $gameExes) {
            if (-not $kept.Contains($exeName)) { [void]$kept.Add($exeName); $stripped = $true }
        }
        if ($stripped) {
            $game.exeNames = @($kept)
            $changed = $true
        }
    }
    return $changed
}

function Test-MinecraftFamilyExe {
    param([string]$Name)
    if (-not $Name) { return $false }
    $text = ([string]$Name).Trim().Replace('/', '\')
    $leaf = $text
    $slash = $text.LastIndexOf('\')
    if ($slash -ge 0) { $leaf = $text.Substring($slash + 1) }
    $leaf = $leaf.ToLowerInvariant()
    # Do not use GetFileNameWithoutExtension: Minecraft.Windows would lose ".Windows".
    if ($leaf.EndsWith('.exe')) { $leaf = $leaf.Substring(0, $leaf.Length - 4) }
    return $leaf -in @('minecraft.windows', 'lunar client', 'badlion client', 'feather client')
}

function Test-MinecraftFamilyInstall {
    param([string]$Path)
    if (-not $Path) { return $false }
    $norm = ([string]$Path).ToLowerInvariant().Replace('/', '\')
    while ($norm.Contains('\\')) { $norm = $norm.Replace('\\', '\') }
    if ($norm -match 'dungeons|lovika') { return $false }
    return [bool]($norm -match '\\\.minecraft(\\|$)|\\minecraft launcher(\\|$)|\\xboxgames\\minecraft( for windows| preview for windows| launcher)?(\\|$)|\\packages\\microsoft\.4297127d64ec6|\\windowsapps\\microsoft\.minecraft(uwp|windowsbeta)|\\packages\\microsoft\.minecraft(uwp|windowsbeta)')
}

function Repair-MinecraftDungeonsSplit {
    # Undo libraries that already glued Minecraft onto a Minecraft Dungeons row.
    $changed = $false
    foreach ($game in @($script:Store.games)) {
        if (-not $game) { continue }
        $nameKey = Get-GameNameKey ([string]$game.name)
        if (-not $nameKey -or $nameKey -eq 'minecraft') { continue }
        $kept = New-Object System.Collections.Generic.List[string]
        $stripped = $false
        foreach ($exeName in @(Convert-StringArray $game.exeNames)) {
            if (Test-MinecraftFamilyExe $exeName) { $stripped = $true; continue }
            if ($exeName -and -not $kept.Contains($exeName)) { [void]$kept.Add($exeName) }
        }
        if ($stripped) {
            $game.exeNames = @($kept)
            $changed = $true
        }
        $exePath = ''
        try { if ($game.exePath) { $exePath = [string]$game.exePath } } catch { $exePath = '' }
        if ($exePath -and ((Test-MinecraftFamilyExe $exePath) -or (Test-MinecraftFamilyInstall $exePath))) {
            $game.exePath = ''
            $changed = $true
        }
        $installDir = ''
        try { if ($game.installDir) { $installDir = [string]$game.installDir } } catch { $installDir = '' }
        if ($installDir -and (Test-MinecraftFamilyInstall $installDir) -and $nameKey.StartsWith('minecraftdungeons')) {
            $game.installDir = ''
            $changed = $true
        }
    }
    return $changed
}

function Get-NormalizedPathKey {
    param([string]$Path)
    if (-not $Path) { return '' }
    $text = ([string]$Path).Trim()
    if (-not $text) { return '' }
    $text = $text -replace '/', '\'
    while ($text.Contains('\\')) { $text = $text.Replace('\\', '\') }
    return $text.TrimEnd('\').ToLowerInvariant()
}

function Get-NormalizedLaunchKey {
    param([string]$LaunchUrl)
    if (-not $LaunchUrl) { return '' }
    $text = ([string]$LaunchUrl).Trim()
    if (-not $text) { return '' }
    try { $text = [uri]::UnescapeDataString($text) } catch {}
    $hash = $text.IndexOf('#')
    if ($hash -ge 0) { $text = $text.Substring(0, $hash) }
    $query = $text.IndexOf('?')
    if ($query -ge 0) { $text = $text.Substring(0, $query) }
    $text = $text.TrimEnd('/').ToLowerInvariant()
    if ($text -match '^steam://rungameid/(\d+)') {
        return ('steam-app:' + $Matches[1])
    }
    if ($text -match '^com\.epicgames\.launcher://apps/(.+)$') {
        $decoded = $Matches[1]
        if ($decoded -match ':') {
            $parts = $decoded.Split(':', 3)
            if ($parts.Count -ge 3 -and $parts[2]) { return ('epic-app:' + $parts[2].ToLowerInvariant()) }
            if ($parts.Count -ge 2 -and $parts[1]) { return ('epic-id:' + $parts[1].ToLowerInvariant()) }
        }
        return ('epic-launch:' + $decoded.ToLowerInvariant())
    }
    return ('launch:' + $text)
}

function Add-GameIdentityKey {
    param($Keys, [string]$Value)
    # Empty List/ArrayList is falsy in PowerShell, so -not $Keys would refuse the first key
    # and leave every game with no identity. Restart scans then re-add the same titles.
    if ($null -eq $Keys -or -not $Value) { return }
    if (-not $Keys.Contains($Value)) { [void]$Keys.Add($Value) }
}

function Get-GameIdentityKeys {
    param($Game)
    $keys = New-Object System.Collections.Generic.List[string]
    if (-not $Game) { return $keys }

    $platform = ''
    try { if ($Game.platform) { $platform = ([string]$Game.platform).Trim().ToLowerInvariant() } } catch { $platform = '' }
    $appId = ''
    try { if ($Game.appId) { $appId = ([string]$Game.appId).Trim() } } catch { $appId = '' }
    if ($appId) {
        $appKey = $appId.ToLowerInvariant()
        if ($platform) { Add-GameIdentityKey $keys ('plat-app:' + $platform + ':' + $appKey) }
        # Same store id without platform still collides (manual vs steam/epic imports).
        if ($platform -eq 'steam' -or $appKey -match '^\d+$') {
            Add-GameIdentityKey $keys ('steam-app:' + $appKey)
        } elseif ($platform -eq 'epic' -or $appKey.Contains('-') -or $appKey.Length -ge 16) {
            Add-GameIdentityKey $keys ('epic-app:' + $appKey)
        } else {
            Add-GameIdentityKey $keys ('app:' + $appKey)
        }
    }

    $launch = ''
    try { if ($Game.launchUrl) { $launch = [string]$Game.launchUrl } } catch { $launch = '' }
    $launchKey = Get-NormalizedLaunchKey $launch
    if ($launchKey) { Add-GameIdentityKey $keys $launchKey }

    $exePath = ''
    try { if ($Game.exePath) { $exePath = [string]$Game.exePath } } catch { $exePath = '' }
    $pathKey = Get-NormalizedPathKey $exePath
    if ($pathKey) { Add-GameIdentityKey $keys ('exe:' + $pathKey) }

    $installDir = ''
    try { if ($Game.installDir) { $installDir = [string]$Game.installDir } } catch { $installDir = '' }
    $dirKey = Get-NormalizedPathKey $installDir
    if ($dirKey) { Add-GameIdentityKey $keys ('dir:' + $dirKey) }

    $nameKeyForExe = Get-GameNameKey ([string]$Game.name)
    foreach ($exeName in @(Convert-StringArray $Game.exeNames)) {
        $base = [System.IO.Path]::GetFileNameWithoutExtension(([string]$exeName).Trim()).ToLowerInvariant()
        if (-not $base) { continue }
        # Skip generic redistributable / helper process names.
        if ($base -match '^(unitycrashhandler|crashpad|launcher|setup|install|unins\d*|vcredist|dxsetup|easyanticheat|eac|battleye)') { continue }
        # Minecraft Dungeons used to inherit these exe names from the Minecraft catalog row.
        # They must not identify a non-Minecraft title, or the two games collapse into one library entry.
        if ((Test-MinecraftFamilyExe $base) -and $nameKeyForExe -ne 'minecraft') { continue }
        Add-GameIdentityKey $keys ('exename:' + $base)
    }

    $nameKey = Get-GameNameKey ([string]$Game.name)
    if ($nameKey -and $nameKey.Length -ge 3) {
        if ($platform) { Add-GameIdentityKey $keys ('plat-name:' + $platform + ':' + $nameKey) }
        # Cross-platform title match — personal libraries almost never keep two different
        # games that normalize to the same name key.
        Add-GameIdentityKey $keys ('name:' + $nameKey)
    }
    return @($keys)
}

function Test-GamesSameIdentity {
    param($Left, $Right)
    if (-not $Left -or -not $Right) { return $false }
    $leftId = ''
    $rightId = ''
    try { if ($Left.id) { $leftId = [string]$Left.id } } catch { $leftId = '' }
    try { if ($Right.id) { $rightId = [string]$Right.id } } catch { $rightId = '' }
    if ($leftId -and $rightId -and $leftId -eq $rightId) { return $true }

    $leftKeys = @(Get-GameIdentityKeys $Left)
    if ($leftKeys.Count -eq 0) { return $false }
    $rightSet = @{}
    foreach ($key in @(Get-GameIdentityKeys $Right)) {
        if ($key) { $rightSet[$key] = $true }
    }
    if ($rightSet.Count -eq 0) { return $false }
    foreach ($key in $leftKeys) {
        if ($rightSet.ContainsKey($key)) { return $true }
    }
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
            Invalidate-SessionIndex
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
    foreach ($flag in @('favorite', 'pinned', 'hidden', 'hasCover')) {
        $left = $false
        $right = $false
        try { if ($Keeper.$flag) { $left = [bool]$Keeper.$flag } } catch { $left = $false }
        try { if ($Donor.$flag) { $right = [bool]$Donor.$flag } } catch { $right = $false }
        if ($left -or $right) { Set-NoteProperty $Keeper $flag $true }
    }
    $keeperSkip = $false
    $donorSkip = $false
    try { if ($Keeper.coverSkip) { $keeperSkip = [bool]$Keeper.coverSkip } } catch { $keeperSkip = $false }
    try { if ($Donor.coverSkip) { $donorSkip = [bool]$Donor.coverSkip } } catch { $donorSkip = $false }
    if (-not $Keeper.cover -and -not $Keeper.hasCover -and ($keeperSkip -or $donorSkip)) {
        Set-NoteProperty $Keeper 'coverSkip' $true
        Set-NoteProperty $Keeper 'hasCover' $false
    } elseif ($Keeper.hasCover) {
        Set-NoteProperty $Keeper 'coverSkip' $false
    }
    $leftLast = $null
    $rightLast = $null
    try { if ($Keeper.lastPlayed) { $leftLast = [datetime]::Parse([string]$Keeper.lastPlayed) } } catch { $leftLast = $null }
    try { if ($Donor.lastPlayed) { $rightLast = [datetime]::Parse([string]$Donor.lastPlayed) } } catch { $rightLast = $null }
    if ($rightLast -and (-not $leftLast -or $rightLast -gt $leftLast)) {
        Set-NoteProperty $Keeper 'lastPlayed' ([string]$Donor.lastPlayed)
    }
    $donorInstalled = $false
    try { if ($Donor.installed) { $donorInstalled = [bool]$Donor.installed } } catch { $donorInstalled = $false }
    if ($donorInstalled) { Set-NoteProperty $Keeper 'installed' $true }
}

function Merge-IncomingGameOntoExisting {
    param($Existing, $Incoming)
    if (-not $Existing -or -not $Incoming) { return $Existing }
    Merge-LocalGameFields $Existing $Incoming
    try {
        if (Test-MinecraftLauncherTitle ([string]$Existing.name)) {
            Set-NoteProperty $Existing 'name' 'Minecraft'
        }
    } catch {}
    foreach ($name in @('exePath', 'installDir', 'launchUrl', 'appId', 'platform')) {
        $have = ''
        $extra = ''
        try { if ($Existing.$name) { $have = [string]$Existing.$name } } catch { $have = '' }
        try { if ($Incoming.$name) { $extra = [string]$Incoming.$name } } catch { $extra = '' }
        if (-not $have -and $extra) { Set-NoteProperty $Existing $name $extra }
    }
    $incomingExes = @(Convert-StringArray $Incoming.exeNames)
    if ($incomingExes.Count -gt 0 -and @(Convert-StringArray $Existing.exeNames).Count -eq 0) {
        Set-NoteProperty $Existing 'exeNames' $incomingExes
    }
    $script:GameIndex = $null
    return $Existing
}

function Add-LibraryGame {
    param($Game)
    if (-not $Game) { return $null }
    $existing = Find-GameInLibrary $Game
    if ($existing) {
        return (Merge-IncomingGameOntoExisting $existing $Game)
    }
    if (-not $Game.id) {
        Set-NoteProperty $Game 'id' (New-PlaylogId 'g')
    }
    [void]$script:Store.games.Add($Game)
    $script:GameIndex = $null
    return $Game
}

function Invoke-LibraryBootDedupe {
    $removed = 0
    try {
        if ([int](Measure-LibraryDuplicateCount) -le 0) { return 0 }
        $repair = Repair-LibraryDuplicates
        if ($repair) { $removed = [int]$repair.removed }
    } catch {
        $removed = 0
    }
    return $removed
}

function Get-GameDuplicateScore {
    param($Game, $SessionCounts)
    if (-not $Game) { return 0 }
    $score = 0
    try { $score += [int]$Game.playtimeSeconds } catch { $score += 0 }
    $sessions = 0
    $gid = [string]$Game.id
    if ($SessionCounts -and $gid -and $SessionCounts.ContainsKey($gid)) {
        $sessions = [int]$SessionCounts[$gid]
    } else {
        foreach ($session in @($script:Store.sessions)) {
            if ([string]$session.gameId -eq $gid) { $sessions++ }
        }
    }
    $score += ($sessions * 10)
    foreach ($name in @('appId', 'launchUrl', 'exePath', 'cover', 'notes')) {
        try {
            if ($Game.$name -and [string]$Game.$name) { $score += 5 }
        } catch {}
    }
    return $score
}

function Get-LibrarySessionCounts {
    $counts = @{}
    foreach ($session in @($script:Store.sessions)) {
        if (-not $session -or -not $session.gameId) { continue }
        $gid = [string]$session.gameId
        if ($counts.ContainsKey($gid)) { $counts[$gid] = [int]$counts[$gid] + 1 }
        else { $counts[$gid] = 1 }
    }
    return $counts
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
            Invalidate-SessionIndex
            continue
        }
        Set-NoteProperty $session 'gameId' $keepId
        Invalidate-SessionIndex
        if ($sid) { $knownSessionIds[$sid] = $true }
    }

    Merge-LocalGameFields $Keeper $Loser
    [void]$script:Store.games.Remove($Loser)
    $script:GameIndex = $null
    if ([string]$script:ActiveGameId -eq $loseId) { $script:ActiveGameId = $keepId }
    Update-GameTotals $keepId
    return $true
}

function Get-DuplicateGroupRoot {
    param($Parent, [string]$Id)
    $cur = $Id
    $hop = 0
    while ($Parent.ContainsKey($cur) -and $Parent[$cur] -ne $cur -and $hop -lt 64) {
        $hop++
        $cur = $Parent[$cur]
    }
    return $cur
}

function Join-DuplicateGroupRoots {
    param($Parent, [string]$A, [string]$B)
    $ra = Get-DuplicateGroupRoot $Parent $A
    $rb = Get-DuplicateGroupRoot $Parent $B
    if ($ra -eq $rb) { return }
    $Parent[$rb] = $ra
}

function Get-LibraryDuplicateGroups {
    # Union-find over identity keys so A~B and B~C collapse even when A does not
    # share a direct key with C until fields are merged.
    $games = @($script:Store.games | Where-Object { $_ -and $_.id })
    if ($games.Count -lt 2) { return @() }

    $parent = @{}
    foreach ($game in $games) {
        $gid = [string]$game.id
        if (-not $parent.ContainsKey($gid)) { $parent[$gid] = $gid }
    }

    $keyOwners = @{}
    foreach ($game in $games) {
        $gid = [string]$game.id
        foreach ($key in @(Get-GameIdentityKeys $game)) {
            if (-not $key) { continue }
            if ($keyOwners.ContainsKey($key)) {
                Join-DuplicateGroupRoots $parent $keyOwners[$key] $gid
            } else {
                $keyOwners[$key] = $gid
            }
        }
    }

    $groups = @{}
    foreach ($game in $games) {
        $gid = [string]$game.id
        $root = Get-DuplicateGroupRoot $parent $gid
        if (-not $groups.ContainsKey($root)) {
            $groups[$root] = New-Object System.Collections.Generic.List[object]
        }
        $groups[$root].Add($game)
    }

    $result = New-Object System.Collections.Generic.List[object]
    foreach ($root in @($groups.Keys)) {
        $bucket = $groups[$root].ToArray()
        # Store the member array as one list item. A unary comma here wraps the
        # bucket again, so repair sees one nested array instead of the duplicate rows.
        if ($bucket.Length -gt 1) { [void]$result.Add($bucket) }
    }
    # Unary comma keeps a single group from being unwrapped by return/pipeline.
    if ($result.Count -eq 0) { return @() }
    return ,$result.ToArray()
}

function Test-LibraryGameRow {
    param($Item)
    if (-not $Item -or ($Item -is [System.Array])) { return $false }
    try { return [bool]$Item.id } catch { return $false }
}

function Add-NormalizedDuplicateGroup {
    param($Groups, $Node)
    if ($null -eq $Node -or $null -eq $Groups) { return }
    if (Test-LibraryGameRow $Node) { return }
    if ($Node -is [System.Array] -or $Node -is [System.Collections.IList]) {
        $children = New-Object System.Collections.Generic.List[object]
        foreach ($child in $Node) { [void]$children.Add($child) }
        $allGames = $children.Count -gt 0
        foreach ($child in $children) {
            if (-not (Test-LibraryGameRow $child)) { $allGames = $false; break }
        }
        if ($allGames) {
            if ($children.Count -gt 1) { [void]$Groups.Add($children.ToArray()) }
            return
        }
        foreach ($child in $children) { Add-NormalizedDuplicateGroup $Groups $child }
    }
}

function Get-NormalizedDuplicateGroups {
    # @(Get-LibraryDuplicateGroups) wraps a comma-returned array again, so repair
    # must flatten nested buckets before it can see the duplicate rows.
    $groups = New-Object System.Collections.Generic.List[object]
    Add-NormalizedDuplicateGroup $groups (Get-LibraryDuplicateGroups)
    # Unary comma keeps the group list from being unwrapped into individual games.
    return ,$groups
}

function Repair-LibraryDuplicates {
    param([string]$PreferId)
    $removed = 0
    $mergedPairs = 0
    $guard = 0
    while ($guard -lt 500) {
        $guard++
        $groups = Get-NormalizedDuplicateGroups
        if ($null -eq $groups -or $groups.Count -eq 0) { break }

        $progress = $false
        $sessionCounts = Get-LibrarySessionCounts
        foreach ($group in $groups) {
            $members = @($group | Where-Object { $_ -and $_.id })
            if ($members.Count -lt 2) { continue }

            $keeper = $null
            if ($PreferId) {
                foreach ($game in $members) {
                    if ([string]$game.id -eq $PreferId) { $keeper = $game; break }
                }
            }
            if (-not $keeper) {
                $keeper = $members[0]
                $best = Get-GameDuplicateScore $keeper $sessionCounts
                for ($i = 1; $i -lt $members.Count; $i++) {
                    $score = Get-GameDuplicateScore $members[$i] $sessionCounts
                    if ($score -gt $best) {
                        $best = $score
                        $keeper = $members[$i]
                    }
                }
            }

            $keepId = [string]$keeper.id
            foreach ($loser in $members) {
                $loseId = [string]$loser.id
                if (-not $loseId -or $loseId -eq $keepId) { continue }
                # Re-resolve keeper each time in case the object was replaced.
                $liveKeeper = Find-Game $keepId
                $liveLoser = Find-Game $loseId
                if (-not $liveKeeper -or -not $liveLoser) { continue }
                if (Merge-DuplicateGamePair $liveKeeper $liveLoser) {
                    $mergedPairs++
                    $removed++
                    $progress = $true
                }
            }
        }
        if (-not $progress) { break }
    }
    return @{
        merged = $mergedPairs
        removed = $removed
        remaining = (Measure-LibraryDuplicateCount)
    }
}

function Measure-LibraryDuplicateCount {
    $extras = 0
    foreach ($group in (Get-NormalizedDuplicateGroups)) {
        $count = @($group).Count
        if ($count -gt 1) { $extras += ($count - 1) }
    }
    return $extras
}

function Clear-Library {
    $gameCount = @($script:Store.games).Count
    $sessionCount = @($script:Store.sessions).Count
    if ($script:Store.games -is [System.Collections.ArrayList]) {
        $script:Store.games.Clear()
    } else {
        Set-NoteProperty $script:Store 'games' (New-Object System.Collections.ArrayList)
    }
    if ($script:Store.sessions -is [System.Collections.ArrayList]) {
        $script:Store.sessions.Clear()
        Invalidate-SessionIndex
    } else {
        Set-NoteProperty $script:Store 'sessions' (New-Object System.Collections.ArrayList)
    }
    Ensure-TrackerLists
    # Drop dismissals so the next launcher scan can refill an empty library.
    Set-NoteProperty $script:Store.settings 'dismissed' (New-Object System.Collections.ArrayList)
    $script:ActiveGameId = $null
    $script:GameIndex = $null
    return @{
        clearedGames = $gameCount
        clearedSessions = $sessionCount
    }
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
    Invalidate-SessionIndex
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
    if ($doomed.Count -gt 0) { Invalidate-SessionIndex }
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
    Invalidate-SessionIndex
    Update-GameTotals $gameId
    return $true
}
