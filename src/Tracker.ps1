$script:ActiveGameId = $null
$script:LastPoll = Get-Date
$script:NextPoll = (Get-Date).AddSeconds(2)
$script:TimeRemainder = 0.0

function Test-ProcessMatch {
    param($Game, $Proc)
    $name = [string]$Proc.Name
    if (-not $name -or (Test-DeniedExe $name)) { return $false }
    if ($script:UtilityExes.ContainsKey($name.ToLowerInvariant())) { return $false }
    if (Test-MinecraftLauncherExe $name) { return $false }
    # Minecraft / Roblox run under javaw, Store stubs, or their own launchers.
    # Match the game process only; a launcher window is not play.
    $hosted = ''
    try { $hosted = Get-HostedGameKind $Game } catch { $hosted = '' }
    if ($hosted) { return [bool](Test-HostedGameProcess $hosted $Game $Proc) }
    $path = [string]$Proc.ExecutablePath
    if ($path) {
        if ($Game.installDir -and (Test-UnderDir $path $Game.installDir)) { return $true }
        if ($Game.exePath -and (Test-SamePath $path $Game.exePath)) { return $true }
    }
    if (Test-GenericExe $name) { return $false }
    if ($script:NoiseExes.ContainsKey($name.ToLowerInvariant())) { return $false }
    if ($Game.exePath -and ($name -ieq [System.IO.Path]::GetFileName([string]$Game.exePath))) { return $true }
    foreach ($exeName in @(Convert-StringArray $Game.exeNames)) {
        if ($name -ieq $exeName) { return $true }
    }
    $stem = Normalize-GameName ([System.IO.Path]::GetFileNameWithoutExtension($name))
    $gameKey = Normalize-GameName ([string]$Game.name)
    if ($stem.Length -ge 4 -and $stem -eq $gameKey) { return $true }
    # FiveM spawns versioned host processes (FiveM_b####_GTAProcess.exe) under the install tree.
    if ($gameKey -eq 'fivem' -and $name -match '(?i)^FiveM(_b\d+)?_') { return $true }
    # Counter-Strike 2 still briefly exposes csgo.exe on some installs.
    if ($gameKey -eq 'counterstrike2' -and $name -match '(?i)^(cs2|csgo)\.exe$') { return $true }
    return $false
}

function Close-OpenSessions {
    param($RunningIds, $Now)
    $changed = $false
    $remove = New-Object System.Collections.Generic.List[object]
    $running = @{}
    foreach ($id in $RunningIds) { if ($id) { $running[[string]$id] = $true } }
    foreach ($session in @($script:Store.sessions)) {
        if ([string]$session.source -ne 'auto' -or $session.endedAt) { continue }
        if ($running.ContainsKey([string]$session.gameId)) { continue }
        if ([int]$session.seconds -lt 20) { $remove.Add($session) }
        else { $session.endedAt = $Now.ToString('o') }
        $changed = $true
    }
    foreach ($session in $remove) {
        [void]$script:Store.sessions.Remove($session)
    }
    return $changed
}

function Test-OpenAutoSession {
    param([string]$GameId)
    foreach ($session in @($script:Store.sessions)) {
        if ([string]$session.gameId -eq $GameId -and [string]$session.source -eq 'auto' -and -not $session.endedAt) {
            return $true
        }
    }
    return $false
}

function Test-ImportSession {
    param([string]$GameId)
    foreach ($session in @($script:Store.sessions)) {
        if ([string]$session.gameId -eq $GameId -and [string]$session.source -eq 'import') {
            return $true
        }
    }
    return $false
}

function Get-MatchedProcessStart {
    param($Game, $Procs)
    $earliest = $null
    foreach ($proc in @($Procs)) {
        if (-not (Test-ProcessMatch $Game $proc)) { continue }
        $started = $null
        try {
            if ($null -ne $proc.CreationDate) {
                if ($proc.CreationDate -is [datetime]) { $started = [datetime]$proc.CreationDate }
                else { $started = [System.Management.ManagementDateTimeConverter]::ToDateTime([string]$proc.CreationDate) }
            }
        } catch { $started = $null }
        if (-not $started) { continue }
        if (-not $earliest -or $started -lt $earliest) { $earliest = $started }
    }
    return $earliest
}

function Add-RunningTime {
    param($Game, [int]$Seconds, $Now, $ProcessStartedAt = $null)
    $open = $null
    foreach ($session in @($script:Store.sessions)) {
        if ([string]$session.gameId -eq [string]$Game.id -and [string]$session.source -eq 'auto' -and -not $session.endedAt) {
            $open = $session
            break
        }
    }
    if (-not $open) {
        # Mid-session attach: seed the live clock from Windows process start, but keep
        # seedSeconds out of lifetime totals (launcher baseline stays the source of truth).
        $seed = 0
        $started = $Now
        if ($ProcessStartedAt) {
            try {
                $procStart = [datetime]$ProcessStartedAt
                if ($procStart -lt $Now) {
                    $seed = [int][Math]::Floor(($Now - $procStart).TotalSeconds)
                    if ($seed -lt 0) { $seed = 0 }
                    # Sanity cap against mis-matched long-lived helpers.
                    if ($seed -gt 604800) {
                        $seed = 604800
                        $started = $Now.AddSeconds(-$seed)
                    } else {
                        $started = $procStart
                    }
                }
            } catch {
                $seed = 0
                $started = $Now
            }
        } elseif ($Seconds -gt 0) {
            $started = $Now.AddSeconds(-$Seconds)
        }
        $open = [pscustomobject]@{
            id = (New-PlaylogId 's')
            gameId = [string]$Game.id
            startedAt = $started.ToString('o')
            endedAt = $null
            seconds = $seed
            seedSeconds = $seed
            source = 'auto'
        }
        [void]$script:Store.sessions.Add($open)
        if ($Seconds -gt 0 -and $seed -eq 0) {
            $open.seconds = [int]$open.seconds + $Seconds
        }
    } elseif ($Seconds -gt 0) {
        $open.seconds = [int]$open.seconds + $Seconds
    }
    if ($Game.status -eq 'backlog' -or $Game.status -eq 'wishlist') {
        $Game.status = 'playing'
        Set-GameField $Game 'playingSince' $Now.ToString('o')
    }
}

function Update-StalePlaying {
    param($RunningIds)
    $live = @{}
    foreach ($id in @($RunningIds)) { if ($id) { $live[[string]$id] = $true } }
    $cutoff = (Get-Date).AddDays(-30)
    $changed = $false
    foreach ($game in @($script:Store.games)) {
        if ([string]$game.status -ne 'playing') { continue }
        if ($live.ContainsKey([string]$game.id)) { continue }
        $last = $null
        $since = $null
        try { if ($game.lastPlayed) { $last = [datetime]$game.lastPlayed } } catch {}
        try { if ($game.playingSince) { $since = [datetime]$game.playingSince } } catch {}
        $playedRecently = $last -and $last -ge $cutoff
        $markedRecently = $since -and $since -ge $cutoff
        if ($playedRecently -or $markedRecently) { continue }
        $game.status = 'backlog'
        $changed = $true
    }
    return $changed
}

function Update-Tracking {
    $now = Get-Date
    $elapsed = ($now - $script:LastPoll).TotalSeconds
    $script:LastPoll = $now
    if ($elapsed -lt 0) { $elapsed = 0 }
    if ($elapsed -gt 180) { $elapsed = 0 }
    $script:TimeRemainder += $elapsed
    $whole = [int][Math]::Floor($script:TimeRemainder)
    if ($whole -gt 0) { $script:TimeRemainder -= $whole }

    $trackable = New-Object System.Collections.Generic.List[object]
    foreach ($game in @($script:Store.games)) {
        if ($game.hidden) { continue }
        $hasDir = $game.installDir -and (Test-SafeDir ([string]$game.installDir))
        $hasExe = [string]$game.exePath
        $hasNames = @(Convert-StringArray $game.exeNames).Count -gt 0
        if ($hasDir -or $hasExe -or $hasNames) { $trackable.Add($game) }
    }

    $procs = @()
    if ($trackable.Count -gt 0) {
        try {
            $procs = @(Get-CimInstance -ClassName Win32_Process -Property ProcessId, Name, ExecutablePath, CreationDate, CommandLine | Select-Object ProcessId, Name, ExecutablePath, CreationDate, CommandLine)
        } catch {
            $procs = @()
        }
    }

    $foreground = 0
    try { $foreground = [int][Playlog.WinForeground]::Pid() } catch { $foreground = 0 }

    $runningIds = New-Object System.Collections.Generic.List[string]
    $runningGames = New-Object System.Collections.Generic.List[object]
    $runningStarts = @{}
    $runningSet = @{}
    $focused = $null
    foreach ($game in $trackable) {
        $matched = $false
        $hasForeground = $false
        $earliest = $null
        foreach ($proc in $procs) {
            if (-not (Test-ProcessMatch $game $proc)) { continue }
            $matched = $true
            if ([int]$proc.ProcessId -eq $foreground) { $hasForeground = $true }
            # Capture CreationDate in the same pass (avoids a second full process scan per game).
            try {
                if ($null -ne $proc.CreationDate) {
                    $started = $null
                    if ($proc.CreationDate -is [datetime]) { $started = [datetime]$proc.CreationDate }
                    else { $started = [System.Management.ManagementDateTimeConverter]::ToDateTime([string]$proc.CreationDate) }
                    if ($started -and (-not $earliest -or $started -lt $earliest)) { $earliest = $started }
                }
            } catch {}
        }
        if (-not $matched) { continue }
        $id = [string]$game.id
        $runningIds.Add($id)
        $runningGames.Add($game)
        $runningStarts[$id] = $earliest
        $runningSet[$id] = $true
        # Credit while the process is alive — focus is only used to prefer which game is "now playing".
        if ($hasForeground) { $focused = $game }
    }

    # Launcher baseline FIRST: refresh Steam/import totals before opening or growing a local auto session.
    $needBaseline = $false
    foreach ($game in $runningGames) {
        $id = [string]$game.id
        if (-not (Test-OpenAutoSession $id)) { $needBaseline = $true; break }
        if ([string]$game.platform -eq 'steam' -and $game.appId -and -not (Test-ImportSession $id)) {
            $needBaseline = $true
            break
        }
    }
    if ($needBaseline) {
        try { Sync-LauncherPlaytime | Out-Null } catch {}
        $script:NextPlaytimeSync = (Get-Date).AddMinutes(10)
        foreach ($game in $runningGames) { Update-GameTotals ([string]$game.id) }
    }

    $opened = $false
    $grew = $false
    $touchIds = @{}
    foreach ($game in $runningGames) {
        $id = [string]$game.id
        $procStart = $null
        if ($runningStarts.ContainsKey($id)) { $procStart = $runningStarts[$id] }
        if (-not (Test-OpenAutoSession $id)) {
            Add-RunningTime $game 0 $now $procStart
            $opened = $true
            $touchIds[$id] = $true
        } elseif ($whole -gt 0) {
            Add-RunningTime $game $whole $now $null
            $grew = $true
            $touchIds[$id] = $true
        }
    }

    $closed = Close-OpenSessions $runningIds $now
    if ($closed) {
        try { Sync-LauncherPlaytime | Out-Null } catch {}
        $script:NextPlaytimeSync = (Get-Date).AddMinutes(10)
    }
    $stale = Update-StalePlaying $runningIds
    $structural = [bool]($opened -or $closed -or $stale -or $needBaseline)
    if ($structural -or $grew) {
        if ($structural) {
            # Session open/close / status / baseline — invalidate snapshot ETag and persist.
            if ($closed -or $stale -or $needBaseline) {
                foreach ($game in @($script:Store.games)) { Update-GameTotals ([string]$game.id) }
            } else {
                foreach ($id in @($touchIds.Keys)) { Update-GameTotals $id }
            }
            Save-Store
        } else {
            # Pure live-second growth: update totals for running games, debounce disk, keep snapshot cache.
            foreach ($id in @($touchIds.Keys)) { Update-GameTotals $id }
            Save-StoreSoft
        }
    }

    # Steam-like: keep the active session while the game process runs, even if tabbed out.
    $prev = [string]$script:ActiveGameId
    if ($focused) {
        $script:ActiveGameId = [string]$focused.id
    } elseif ($prev -and $runningSet.ContainsKey($prev)) {
        $script:ActiveGameId = $prev
    } elseif ($runningIds.Count -gt 0) {
        $script:ActiveGameId = [string]$runningIds[0]
    } else {
        $script:ActiveGameId = $null
    }
}

function Update-TrackingIfDue {
    if ((Get-Date) -lt $script:NextPoll) { return }
    $script:NextPoll = (Get-Date).AddSeconds(5)
    if (-not $script:NextPlaytimeSync -or (Get-Date) -ge $script:NextPlaytimeSync) {
        # Steam local cache is cheap; Epic network is cached ~30m inside Get-EpicApiPlaytimeMinutes.
        $script:NextPlaytimeSync = (Get-Date).AddMinutes(15)
        try { Sync-LauncherPlaytime | Out-Null } catch {}
    }
    try { Update-Tracking } catch {
        Write-Host ("Tracking error: " + $_.Exception.Message)
    }
    try { Update-ActiveGameDetail } catch {
        $script:ActiveGameDetail = $null
    }
    try { Sync-DiscordPresence } catch {
        $script:DiscordError = $_.Exception.Message
        $alive = $false
        try { $alive = [bool](Test-DiscordPipeAlive) } catch { $alive = $false }
        if (-not $alive) {
            try { Close-DiscordPipe } catch {}
            $script:DiscordShownId = ''
            $script:DiscordConnected = $false
            $script:DiscordRetry = (Get-Date).AddSeconds(5)
        }
    }
}

function Close-DanglingSessions {
    $now = Get-Date
    $changed = Close-OpenSessions @() $now
    if ($changed) {
        $ids = @{}
        foreach ($game in @($script:Store.games)) { Update-GameTotals $game.id }
        Save-Store
    }
}
