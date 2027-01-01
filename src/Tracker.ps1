$script:ActiveGameId = $null
$script:LastPoll = Get-Date
$script:NextPoll = (Get-Date).AddSeconds(2)
$script:TimeRemainder = 0.0
$script:TrackingPrimed = $false
$script:TrackableCacheRev = -1
$script:TrackableCache = $null
$script:TrackPidKey = ''
$script:TrackProcRows = $null
$script:TrackRunningGames = @()
$script:TrackRunningIds = @()
$script:TrackRunningPids = @()
$script:LastFullProcessScanAt = [datetime]::MinValue
$script:TrackFullScanEverySeconds = 12

function Step-PlaylogTrackingClients {
    # The accept loop is one thread. Answer queued page requests between scan chunks.
    if (-not (Get-Command Drain-PlaylogClients -ErrorAction SilentlyContinue)) { return }
    try { [void](Drain-PlaylogClients -Limit 8) } catch {}
}

function Get-PlaylogProcessStart {
    param($Proc)
    if (-not $Proc) { return $null }
    try {
        if ($null -eq $Proc.CreationDate) { return $null }
        if ($Proc.CreationDate -is [datetime]) { return [datetime]$Proc.CreationDate }
        return [System.Management.ManagementDateTimeConverter]::ToDateTime([string]$Proc.CreationDate)
    } catch {
        return $null
    }
}

function New-PlaylogTrackProcess {
    param($Proc)
    $name = ''
    try { $name = [string]$Proc.Name } catch { $name = '' }
    $lower = ''
    if ($name) { $lower = $name.ToLowerInvariant() }
    $path = ''
    try { $path = [string]$Proc.ExecutablePath } catch { $path = '' }
    $full = ''
    $fullOk = $false
    if ($path) {
        try {
            $full = [System.IO.Path]::GetFullPath($path)
            $fullOk = $true
        } catch {
            $full = ''
            $fullOk = $false
        }
    }
    $denied = $true
    if ($name) {
        try { $denied = [bool](Test-DeniedExe $name) } catch { $denied = $true }
    }
    $launcherExe = $false
    $hostedLauncher = $false
    $generic = $false
    if ($name) {
        try { $launcherExe = [bool](Test-MinecraftLauncherExe $name) } catch { $launcherExe = $false }
        try { $hostedLauncher = [bool](Test-HostedLauncherExe $name) } catch { $hostedLauncher = $false }
        try { $generic = [bool](Test-GenericExe $name) } catch { $generic = $false }
    }
    $launcherInstall = $false
    if ($path) {
        try { $launcherInstall = [bool](Test-MinecraftLauncherInstall $path) } catch { $launcherInstall = $false }
    }
    $javaEvidence = $false
    if ($lower -in @('java.exe', 'javaw.exe')) {
        try { $javaEvidence = [bool](Test-MinecraftJavaEvidence $Proc) } catch { $javaEvidence = $false }
    }
    $stem = ''
    if ($name) {
        try { $stem = Normalize-GameName ([System.IO.Path]::GetFileNameWithoutExtension($name)) } catch { $stem = '' }
    }
    $processId = 0
    try { $processId = [int]$Proc.ProcessId } catch { $processId = 0 }
    $pathNorm = ''
    if ($path) { $pathNorm = $path.ToLowerInvariant().Replace('/', '\') }
    return [pscustomobject]@{
        Name = $name
        Lower = $lower
        Path = $path
        FullPath = $full
        FullOk = $fullOk
        PathNorm = $pathNorm
        Denied = $denied
        Utility = [bool]($lower -and $script:UtilityExes.ContainsKey($lower))
        LauncherExe = $launcherExe
        HostedLauncher = $hostedLauncher
        Generic = $generic
        Noise = [bool]($lower -and $script:NoiseExes.ContainsKey($lower))
        LauncherInstall = $launcherInstall
        JavaEvidence = $javaEvidence
        Stem = $stem
        ProcessId = $processId
        Started = (Get-PlaylogProcessStart $Proc)
        SeenAt = (Get-Date)
        CommandLine = $(try { [string]$Proc.CommandLine } catch { '' })
    }
}

function New-PlaylogTrackGame {
    param($Game)
    $hosted = ''
    try { $hosted = Get-HostedGameKind $Game } catch { $hosted = '' }
    $install = ''
    try { if ($Game.installDir) { $install = [string]$Game.installDir } } catch { $install = '' }
    $safe = $false
    $root = ''
    if ($install) {
        try { $safe = [bool](Test-SafeDir $install) } catch { $safe = $false }
        if ($safe) {
            try { $root = Normalize-Dir $install } catch { $root = '' }
        }
    }
    $exePath = ''
    try { if ($Game.exePath) { $exePath = [string]$Game.exePath } } catch { $exePath = '' }
    $exeFull = ''
    $exeFullOk = $false
    $exeLeaf = ''
    if ($exePath) {
        try {
            $exeFull = [System.IO.Path]::GetFullPath($exePath)
            $exeFullOk = $true
        } catch {
            $exeFull = ''
            $exeFullOk = $false
        }
        try { $exeLeaf = [System.IO.Path]::GetFileName($exePath) } catch { $exeLeaf = '' }
    }
    $names = @{}
    foreach ($exeName in @(Convert-StringArray $Game.exeNames)) {
        if (-not $exeName) { continue }
        $names[$exeName.ToLowerInvariant()] = $true
    }
    $gameKey = ''
    try { $gameKey = Normalize-GameName ([string]$Game.name) } catch { $gameKey = '' }
    return [pscustomobject]@{
        Hosted = $hosted
        InstallDir = $install
        SafeDir = $safe
        Root = $root
        ExePath = $exePath
        ExeFull = $exeFull
        ExeFullOk = $exeFullOk
        ExeLeaf = $exeLeaf
        ExeNames = $names
        GameKey = $gameKey
    }
}

function Test-PreparedUnderDir {
    param($ProcInfo, $GameInfo)
    if (-not $GameInfo -or -not $ProcInfo) { return $false }
    if (-not $GameInfo.SafeDir -or -not $GameInfo.Root -or -not $ProcInfo.FullOk -or -not $ProcInfo.FullPath) { return $false }
    return $ProcInfo.FullPath.StartsWith(($GameInfo.Root + '\'), [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-PreparedSamePath {
    param($ProcInfo, $GameInfo)
    if (-not $ProcInfo -or -not $GameInfo) { return $false }
    if (-not $ProcInfo.Path -or -not $GameInfo.ExePath) { return $false }
    if ($ProcInfo.FullOk -and $GameInfo.ExeFullOk) {
        return $ProcInfo.FullPath.Equals($GameInfo.ExeFull, [System.StringComparison]::OrdinalIgnoreCase)
    }
    return $ProcInfo.Path -ieq $GameInfo.ExePath
}

function Test-PreparedHostedProcess {
    param($GameInfo, $ProcInfo)
    # Same rules as Test-HostedGameProcess. Launcher, path, and Java checks are already on the process.
    $kind = ''
    if ($GameInfo) { $kind = [string]$GameInfo.Hosted }
    if (-not $ProcInfo -or -not $ProcInfo.Name) { return $false }
    if ($ProcInfo.HostedLauncher) { return $false }
    $lowerName = [string]$ProcInfo.Lower
    $path = [string]$ProcInfo.Path
    if ($kind -eq 'minecraft') {
        if ($lowerName -eq 'gamelaunchhelper.exe') { return $false }
        if ($path -and $ProcInfo.LauncherInstall -and $lowerName -notin @('java.exe', 'javaw.exe', 'minecraft.windows.exe', 'lunar client.exe', 'badlion client.exe', 'feather client.exe')) {
            return $false
        }
        if ($lowerName -in @('minecraft.windows.exe', 'lunar client.exe', 'badlion client.exe', 'feather client.exe')) { return $true }
        if ($lowerName -in @('java.exe', 'javaw.exe')) { return [bool]$ProcInfo.JavaEvidence }
        if ($path) {
            $norm = [string]$ProcInfo.PathNorm
            $minecraftXbox = [bool]($norm -match '\\xboxgames\\minecraft( for windows| preview for windows| launcher)?(\\|$)')
            $minecraftStore = [bool]($norm -match '\\windowsapps\\microsoft\.minecraft(uwp|windowsbeta)')
            if ($minecraftXbox -and $lowerName -eq 'minecraft.windows.exe') { return $true }
            if (($minecraftStore -or $minecraftXbox) -and $lowerName -like 'minecraft*.exe' -and -not $ProcInfo.HostedLauncher) {
                return $true
            }
        }
        if ($GameInfo.InstallDir -and $path -and (Test-PreparedUnderDir $ProcInfo $GameInfo) -and $lowerName -eq 'minecraft.windows.exe') { return $true }
        return $false
    }
    if ($kind -eq 'roblox') {
        if ($lowerName -eq 'robloxplayerbeta.exe') { return $true }
        if ($lowerName -eq 'windows10universal.exe') {
            if (-not $path) { return $true }
            $norm = [string]$ProcInfo.PathNorm
            return $norm.Contains('\roblox') -or $norm.Contains('robloxcorporation.roblox')
        }
        return $false
    }
    return $false
}

function Test-PreparedProcessMatch {
    param($GameInfo, $ProcInfo)
    # Same order as the old pair match. A Minecraft Launcher process is not play.
    if (-not $ProcInfo -or -not $GameInfo) { return $false }
    if (-not $ProcInfo.Name -or $ProcInfo.Denied) { return $false }
    if ($ProcInfo.Utility) { return $false }
    if ($ProcInfo.LauncherExe) { return $false }
    if ($GameInfo.Hosted) { return [bool](Test-PreparedHostedProcess $GameInfo $ProcInfo) }
    if ($ProcInfo.Path) {
        if ($GameInfo.InstallDir -and (Test-PreparedUnderDir $ProcInfo $GameInfo)) { return $true }
        if ($GameInfo.ExePath -and (Test-PreparedSamePath $ProcInfo $GameInfo)) { return $true }
    }
    if ($ProcInfo.Generic) { return $false }
    if ($ProcInfo.Noise) { return $false }
    if ($GameInfo.ExeLeaf -and ($ProcInfo.Name -ieq $GameInfo.ExeLeaf)) { return $true }
    if ($ProcInfo.Lower -and $GameInfo.ExeNames -and $GameInfo.ExeNames.ContainsKey($ProcInfo.Lower)) { return $true }
    if ($ProcInfo.Stem -and $ProcInfo.Stem.Length -ge 4 -and $ProcInfo.Stem -eq $GameInfo.GameKey) { return $true }
    # FiveM spawns versioned host processes (FiveM_b####_GTAProcess.exe) under the install tree.
    if ($GameInfo.GameKey -eq 'fivem' -and $ProcInfo.Name -match '(?i)^FiveM(_b\d+)?_') { return $true }
    # Counter-Strike 2 still briefly exposes csgo.exe on some installs.
    if ($GameInfo.GameKey -eq 'counterstrike2' -and $ProcInfo.Name -match '(?i)^(cs2|csgo)\.exe$') { return $true }
    return $false
}

function Test-ProcessMatch {
    param($Game, $Proc)
    # Minecraft / Roblox run under javaw, Store stubs, or their own launchers.
    # Match the game process only; a launcher window is not play.
    return [bool](Test-PreparedProcessMatch (New-PlaylogTrackGame $Game) (New-PlaylogTrackProcess $Proc))
}

function Convert-PlaylogMatchGames {
    param($Games)
    $rev = 0
    try { $rev = [int]$script:StoreRevision } catch { $rev = 0 }
    if (-not $script:TrackGameInfoCache -or [int]$script:TrackGameInfoCacheRev -ne $rev) {
        $script:TrackGameInfoCache = @{}
        $script:TrackGameInfoCacheRev = $rev
    }
    $rows = New-Object Playlog.MatchGame[] @($Games).Count
    $i = 0
    foreach ($game in @($Games)) {
        $info = $game
        if (-not ($game -and $game.PSObject -and $game.PSObject.Properties['GameKey'] -and $game.PSObject.Properties['Hosted'])) {
            $id = ''
            try { $id = [string]$game.id } catch { $id = '' }
            if ($id -and $script:TrackGameInfoCache.ContainsKey($id)) {
                $info = $script:TrackGameInfoCache[$id]
            } else {
                $info = New-PlaylogTrackGame $game
                if ($id) { $script:TrackGameInfoCache[$id] = $info }
            }
        }
        $under = ''
        if ($info.SafeDir -and $info.Root) { $under = [string]$info.Root + '\' }
        $names = @()
        if ($info.ExeNames) { $names = @($info.ExeNames.Keys) }
        $row = New-Object Playlog.MatchGame
        $row.Hosted = [string]$info.Hosted
        $row.InstallDir = [string]$info.InstallDir
        $row.UnderPrefix = $under
        $row.ExePath = [string]$info.ExePath
        $row.ExeFull = [string]$info.ExeFull
        $row.ExeFullOk = [bool]$info.ExeFullOk
        $row.ExeLeaf = [string]$info.ExeLeaf
        $row.ExeNames = [string[]]$names
        $row.GameKey = [string]$info.GameKey
        $rows[$i] = $row
        $i++
    }
    return $rows
}

function Convert-PlaylogMatchProcs {
    param($ProcRows)
    $rows = New-Object Playlog.MatchProc[] @($ProcRows).Count
    $i = 0
    foreach ($proc in @($ProcRows)) {
        $row = New-Object Playlog.MatchProc
        $row.Name = [string]$proc.Name
        $row.Lower = [string]$proc.Lower
        $row.Path = [string]$proc.Path
        $row.FullPath = [string]$proc.FullPath
        $row.FullOk = [bool]$proc.FullOk
        $row.PathNorm = [string]$proc.PathNorm
        $row.HostedLauncher = [bool]$proc.HostedLauncher
        $row.LauncherInstall = [bool]$proc.LauncherInstall
        $row.JavaEvidence = [bool]$proc.JavaEvidence
        $row.Generic = [bool]$proc.Generic
        $row.Noise = [bool]$proc.Noise
        $row.ProcessId = [int]$proc.ProcessId
        $row.Stem = [string]$proc.Stem
        $started = $null
        try { if ($proc.Started) { $started = [datetime]$proc.Started } } catch { $started = $null }
        $row.Started = $started
        $rows[$i] = $row
        $i++
    }
    return $rows
}

function Find-PlaylogTrackingMatches {
    param($Games, $ProcRows, [int]$Foreground)
    # Keep this loop aligned with Test-PreparedProcessMatch. The pair helpers stay
    # the readable rule set. The native matcher runs the same checks without the
    # PowerShell game-by-process loop.
    $gameList = @($Games)
    $procList = @($ProcRows)
    if ($script:NativeReady -and $gameList.Count -gt 0) {
        try {
            $nativeHits = @([Playlog.TrackMatch]::Find((Convert-PlaylogMatchGames $gameList), (Convert-PlaylogMatchProcs $procList), $Foreground))
            $hits = New-Object System.Collections.Generic.List[object]
            foreach ($hit in $nativeHits) {
                if (-not $hit) { continue }
                $index = [int]$hit.GameIndex
                if ($index -lt 0 -or $index -ge $gameList.Count) { continue }
                $hits.Add([pscustomobject]@{
                    Game = $gameList[$index]
                    HasForeground = [bool]$hit.HasForeground
                    Started = $hit.Started
                })
            }
            return $hits.ToArray()
        } catch {}
    }
    $hits = New-Object System.Collections.Generic.List[object]
    foreach ($game in $Games) {
        $gameInfo = New-PlaylogTrackGame $game
        $hosted = [string]$gameInfo.Hosted
        $installDir = [string]$gameInfo.InstallDir
        $safe = [bool]$gameInfo.SafeDir
        $rootDir = [string]$gameInfo.Root
        $underPrefix = ''
        if ($safe -and $rootDir) { $underPrefix = $rootDir + '\' }
        $exePath = [string]$gameInfo.ExePath
        $exeFull = [string]$gameInfo.ExeFull
        $exeFullOk = [bool]$gameInfo.ExeFullOk
        $exeLeaf = [string]$gameInfo.ExeLeaf
        $exeNames = $gameInfo.ExeNames
        $gameKey = [string]$gameInfo.GameKey
        $matched = $false
        $hasForeground = $false
        $earliest = $null
        $checked = 0
        foreach ($procInfo in $ProcRows) {
            $checked++
            if (($checked % 32) -eq 0) { Step-PlaylogTrackingClients }
            $isMatch = $false
            if ($procInfo -and $procInfo.Name -and -not $procInfo.Denied -and -not $procInfo.Utility -and -not $procInfo.LauncherExe) {
                if ($hosted) {
                    $lowerName = [string]$procInfo.Lower
                    $path = [string]$procInfo.Path
                    if (-not $procInfo.HostedLauncher) {
                        if ($hosted -eq 'minecraft') {
                            if ($lowerName -ne 'gamelaunchhelper.exe') {
                                $blocked = $path -and $procInfo.LauncherInstall -and $lowerName -notin @('java.exe', 'javaw.exe', 'minecraft.windows.exe', 'lunar client.exe', 'badlion client.exe', 'feather client.exe')
                                if (-not $blocked) {
                                    if ($lowerName -in @('minecraft.windows.exe', 'lunar client.exe', 'badlion client.exe', 'feather client.exe')) {
                                        $isMatch = $true
                                    } elseif ($lowerName -in @('java.exe', 'javaw.exe')) {
                                        $isMatch = [bool]$procInfo.JavaEvidence
                                    } else {
                                        if ($path) {
                                            $norm = [string]$procInfo.PathNorm
                                            $minecraftXbox = [bool]($norm -match '\\xboxgames\\minecraft( for windows| preview for windows| launcher)?(\\|$)')
                                            $minecraftStore = [bool]($norm -match '\\windowsapps\\microsoft\.minecraft(uwp|windowsbeta)')
                                            if ($minecraftXbox -and $lowerName -eq 'minecraft.windows.exe') { $isMatch = $true }
                                            elseif (($minecraftStore -or $minecraftXbox) -and $lowerName -like 'minecraft*.exe') { $isMatch = $true }
                                        }
                                        if (-not $isMatch -and $installDir -and $path -and $underPrefix -and $procInfo.FullOk -and $procInfo.FullPath -and $procInfo.FullPath.StartsWith($underPrefix, [System.StringComparison]::OrdinalIgnoreCase) -and $lowerName -eq 'minecraft.windows.exe') {
                                            $isMatch = $true
                                        }
                                    }
                                }
                            }
                        } elseif ($hosted -eq 'roblox') {
                            if ($lowerName -eq 'robloxplayerbeta.exe') {
                                $isMatch = $true
                            } elseif ($lowerName -eq 'windows10universal.exe') {
                                if (-not $path) { $isMatch = $true }
                                else {
                                    $norm = [string]$procInfo.PathNorm
                                    $isMatch = $norm.Contains('\roblox') -or $norm.Contains('robloxcorporation.roblox')
                                }
                            }
                        }
                    }
                } else {
                    if ($procInfo.Path) {
                        if ($installDir -and $underPrefix -and $procInfo.FullOk -and $procInfo.FullPath -and $procInfo.FullPath.StartsWith($underPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                            $isMatch = $true
                        } elseif ($exePath) {
                            if ($procInfo.FullOk -and $exeFullOk) {
                                if ($procInfo.FullPath.Equals($exeFull, [System.StringComparison]::OrdinalIgnoreCase)) { $isMatch = $true }
                            } elseif ($procInfo.Path -ieq $exePath) {
                                $isMatch = $true
                            }
                        }
                    }
                    if (-not $isMatch -and -not $procInfo.Generic -and -not $procInfo.Noise) {
                        if ($exeLeaf -and ($procInfo.Name -ieq $exeLeaf)) { $isMatch = $true }
                        elseif ($procInfo.Lower -and $exeNames -and $exeNames.ContainsKey($procInfo.Lower)) { $isMatch = $true }
                        elseif ($procInfo.Stem -and $procInfo.Stem.Length -ge 4 -and $procInfo.Stem -eq $gameKey) { $isMatch = $true }
                        elseif ($gameKey -eq 'fivem' -and $procInfo.Name -match '(?i)^FiveM(_b\d+)?_') { $isMatch = $true }
                        elseif ($gameKey -eq 'counterstrike2' -and $procInfo.Name -match '(?i)^(cs2|csgo)\.exe$') { $isMatch = $true }
                    }
                }
            }
            if (-not $isMatch) { continue }
            $matched = $true
            if ([int]$procInfo.ProcessId -eq $Foreground) { $hasForeground = $true }
            $started = $procInfo.Started
            if ($started -and (-not $earliest -or $started -lt $earliest)) { $earliest = $started }
        }
        Step-PlaylogTrackingClients
        if (-not $matched) { continue }
        $hits.Add([pscustomobject]@{
            Game = $game
            HasForeground = $hasForeground
            Started = $earliest
        })
    }
    return $hits.ToArray()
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
    if ($remove.Count -gt 0) { Invalidate-SessionIndex }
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
    $gameInfo = New-PlaylogTrackGame $Game
    $index = 0
    foreach ($proc in @($Procs)) {
        $procInfo = $proc
        if (-not ($proc -and $proc.PSObject -and $proc.PSObject.Properties['LauncherExe'] -and $proc.PSObject.Properties['JavaEvidence'])) {
            $procInfo = New-PlaylogTrackProcess $proc
        }
        $index++
        if (($index % 32) -eq 0) { Step-PlaylogTrackingClients }
        if (-not (Test-PreparedProcessMatch $gameInfo $procInfo)) { continue }
        $started = $procInfo.Started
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
        Invalidate-SessionIndex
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

function Test-PlaylogCheapTrackPass {
    if (-not $script:ActiveGameId) { return $false }
    $pids = @($script:TrackRunningPids | Where-Object { $_ -gt 0 })
    if ($pids.Count -eq 0) { return $false }
    if (-not $script:LastFullProcessScanAt -or $script:LastFullProcessScanAt -eq [datetime]::MinValue) { return $false }
    $age = 99
    try { $age = ((Get-Date) - [datetime]$script:LastFullProcessScanAt).TotalSeconds } catch { $age = 99 }
    if ($age -ge [int]$script:TrackFullScanEverySeconds) { return $false }
    try { return [bool](Test-PlaylogTrackPidsAlive $pids) } catch { return $false }
}

function Get-PlaylogRunningMatchPids {
    param($Games, $ProcRows)
    $pids = New-Object System.Collections.Generic.List[int]
    $seen = @{}
    foreach ($game in @($Games)) {
        if (-not $game) { continue }
        $info = $game
        if (-not ($game.PSObject -and $game.PSObject.Properties['GameKey'] -and $game.PSObject.Properties['Hosted'])) {
            $info = New-PlaylogTrackGame $game
        }
        foreach ($proc in @($ProcRows)) {
            if (-not $proc) { continue }
            if (-not (Test-PreparedProcessMatch $info $proc)) { continue }
            $processId = 0
            try { $processId = [int]$proc.ProcessId } catch { $processId = 0 }
            if ($processId -gt 0 -and -not $seen.ContainsKey($processId)) {
                $seen[$processId] = $true
                $pids.Add($processId)
            }
        }
    }
    return @($pids.ToArray())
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

    $rev = 0
    try { $rev = [int]$script:StoreRevision } catch { $rev = 0 }
    $trackable = $script:TrackableCache
    if (-not $trackable -or [int]$script:TrackableCacheRev -ne $rev) {
        $trackable = New-Object System.Collections.Generic.List[object]
        foreach ($game in @($script:Store.games)) {
            if ($game.hidden) { continue }
            $hasDir = $game.installDir -and (Test-SafeDir ([string]$game.installDir))
            $hasExe = [string]$game.exePath
            $hasNames = @(Convert-StringArray $game.exeNames).Count -gt 0
            if ($hasDir -or $hasExe -or $hasNames) { $trackable.Add($game) }
        }
        $script:TrackableCache = $trackable
        $script:TrackableCacheRev = $rev
    }

    $procs = @()
    $processErrors = @()
    $processScanFailed = $false
    $procRows = $null
    $cheap = $false
    try { $cheap = [bool](Test-PlaylogCheapTrackPass) } catch { $cheap = $false }

    $runningIds = New-Object System.Collections.Generic.List[string]
    $runningGames = New-Object System.Collections.Generic.List[object]
    $runningStarts = @{}
    $runningSet = @{}
    $focused = $null
    $foreground = 0
    try { $foreground = [int][Playlog.WinForeground]::Pid() } catch { $foreground = 0 }

    if ($cheap) {
        foreach ($game in @($script:TrackRunningGames)) {
            if (-not $game) { continue }
            $id = [string]$game.id
            if (-not $id) { continue }
            $runningIds.Add($id)
            $runningGames.Add($game)
            $runningSet[$id] = $true
        }
        $procs = @($script:TrackRunningPids)
        foreach ($game in $runningGames) {
            $info = New-PlaylogTrackGame $game
            foreach ($proc in $script:TrackProcRows) {
                if (-not $proc) { continue }
                if ([int]$proc.ProcessId -ne $foreground) { continue }
                if (Test-PreparedProcessMatch $info $proc) { $focused = $game; break }
            }
            if ($focused) { break }
        }
    } else {
        if ($trackable.Count -gt 0) {
            try {
                $procs = @(Get-PlaylogProcessTable)
                if ($script:PlaylogProcessScanError) {
                    $processErrors = @($script:PlaylogProcessScanError)
                    if ($procs.Count -eq 0) { $processScanFailed = $true }
                }
            } catch {
                $procs = @()
                $processScanFailed = $true
            }
        }
        Step-PlaylogTrackingClients

        if (-not $script:TrackProcCache) { $script:TrackProcCache = @{} }
        $seenPids = @{}
        $pidParts = New-Object System.Collections.Generic.List[string]
        $javaRetry = $false
        foreach ($proc in $procs) {
            $processId = 0
            try { $processId = [int]$proc.ProcessId } catch { $processId = 0 }
            if ($processId -gt 0) { $pidParts.Add([string]$processId) }
            $name = ''
            try { $name = [string]$proc.Name } catch { $name = '' }
            if ($name -and ($name -ieq 'java.exe' -or $name -ieq 'javaw.exe')) {
                $cmd = ''
                try { $cmd = [string]$proc.CommandLine } catch { $cmd = '' }
                if (-not $cmd) {
                    $cached = $null
                    if ($processId -gt 0 -and $script:TrackProcCache -and $script:TrackProcCache.ContainsKey($processId)) {
                        $cached = $script:TrackProcCache[$processId]
                    }
                    $age = 99
                    try { if ($cached -and $cached.SeenAt) { $age = ((Get-Date) - [datetime]$cached.SeenAt).TotalSeconds } } catch { $age = 99 }
                    if ($age -lt 20) { $javaRetry = $true }
                } elseif ($processId -gt 0 -and $script:TrackProcCache -and $script:TrackProcCache.ContainsKey($processId)) {
                    $cached = $script:TrackProcCache[$processId]
                    if (-not $cached -or [string]$cached.CommandLine -ne $cmd) { $javaRetry = $true }
                }
            }
        }
        $pidKey = ($pidParts -join ',')
        if (-not $javaRetry -and $pidKey -and $pidKey -eq [string]$script:TrackPidKey -and $script:TrackProcRows) {
            $procRows = $script:TrackProcRows
        } else {
            $procRows = New-Object System.Collections.Generic.List[object]
            $procIndex = 0
            foreach ($proc in $procs) {
                $name = ''
                try { $name = [string]$proc.Name } catch { $name = '' }
                $processId = 0
                try { $processId = [int]$proc.ProcessId } catch { $processId = 0 }
                if ($processId -gt 0) { $seenPids[$processId] = $true }
                $skip = $false
                if ($name) {
                    try { if (Test-DeniedExe $name) { $skip = $true } } catch { $skip = $true }
                    if (-not $skip) {
                        $lower = $name.ToLowerInvariant()
                        if ($script:UtilityExes.ContainsKey($lower)) { $skip = $true }
                        try { if (Test-MinecraftLauncherExe $name) { $skip = $true } } catch {}
                    }
                } else {
                    $skip = $true
                }
                if (-not $skip) {
                    $row = $null
                    $java = $false
                    try { $java = $name.ToLowerInvariant() -in @('java.exe', 'javaw.exe') } catch { $java = $false }
                    if (-not $java -and $processId -gt 0 -and $script:TrackProcCache.ContainsKey($processId)) {
                        $cached = $script:TrackProcCache[$processId]
                        if ($cached -and [string]$cached.Name -eq $name) { $row = $cached }
                    }
                    if ($java -and $processId -gt 0 -and $script:TrackProcCache.ContainsKey($processId)) {
                        $cached = $script:TrackProcCache[$processId]
                        $cmd = ''
                        try { $cmd = [string]$proc.CommandLine } catch { $cmd = '' }
                        if ($cached -and [string]$cached.Name -eq $name -and [string]$cached.CommandLine -eq $cmd) {
                            $age = 99
                            try { if ($cached.SeenAt) { $age = ((Get-Date) - [datetime]$cached.SeenAt).TotalSeconds } } catch { $age = 99 }
                            # Keep a confirmed Minecraft Java hit, and keep a settled miss.
                            # An empty command line is retried only for the first 20 seconds.
                            if ($cached.JavaEvidence -or $cmd -or $age -ge 20) { $row = $cached }
                        }
                    }
                    if (-not $row) {
                        $row = New-PlaylogTrackProcess $proc
                        if ($processId -gt 0) { $script:TrackProcCache[$processId] = $row }
                    }
                    if ($row -and $row.Name -and -not $row.Denied -and -not $row.Utility -and -not $row.LauncherExe) {
                        $procRows.Add($row)
                    }
                }
                $procIndex++
                if (($procIndex % 32) -eq 0) { Step-PlaylogTrackingClients }
            }
            foreach ($cachedId in @($script:TrackProcCache.Keys)) {
                if (-not $seenPids.ContainsKey($cachedId)) { $script:TrackProcCache.Remove($cachedId) }
            }
            $script:TrackProcRows = $procRows
            $script:TrackPidKey = $pidKey
        }

        $found = Find-PlaylogTrackingMatches $trackable $procRows $foreground
        foreach ($hit in $found) {
            $game = $hit.Game
            $id = [string]$game.id
            $runningIds.Add($id)
            $runningGames.Add($game)
            $runningStarts[$id] = $hit.Started
            $runningSet[$id] = $true
            # Credit while the process is alive — focus is only used to prefer which game is "now playing".
            if ($hit.HasForeground) { $focused = $game }
        }
        $script:TrackRunningGames = @($runningGames.ToArray())
        $script:TrackRunningIds = @($runningIds.ToArray())
        $script:TrackRunningPids = @(Get-PlaylogRunningMatchPids $runningGames $procRows)
        $script:LastFullProcessScanAt = Get-Date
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

    try {
        $closed = Close-OpenSessions $runningIds $now
    } finally {
        # Warn only if an automatic tracking session remains open after its process closed.
        $processScanOk = -not $processScanFailed -and @($processErrors | Where-Object { $_ }).Count -eq 0
        if ($trackable.Count -gt 0 -and @($procs).Count -eq 0) { $processScanOk = $false }
        $closedIds = New-Object System.Collections.Generic.List[string]
        if ($processScanOk) {
            $warned = @{}
            foreach ($session in $script:Store.sessions) {
                if (-not $session -or [string]$session.source -ne 'auto' -or $session.endedAt) { continue }
                $id = [string]$session.gameId
                if ($id -and -not $runningSet.ContainsKey($id) -and -not $warned.ContainsKey($id)) {
                    $warned[$id] = $true
                    $closedIds.Add($id)
                }
            }
        }
        $script:ClosedProcessGameIds = @($closedIds.ToArray())
        $script:ClosedProcessKey = (@($closedIds.ToArray()) -join ',')
    }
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
    # Hold the next pass until this one returns, so a slow scan cannot start again immediately.
    $script:NextPoll = (Get-Date).AddSeconds(5)
    $uiHidden = $false
    try { if (Get-Command Test-PlaylogUiHidden -ErrorAction SilentlyContinue) { $uiHidden = [bool](Test-PlaylogUiHidden) } } catch { $uiHidden = $false }
    if (-not $script:ActiveGameId -and (-not $script:NextPlaytimeSync -or (Get-Date) -ge $script:NextPlaytimeSync)) {
        # Steam local cache is cheap; Epic network is cached ~30m inside Get-EpicApiPlaytimeMinutes.
        # Skip the periodic walk while a game is open. Session open/close still syncs.
        $script:NextPlaytimeSync = (Get-Date).AddMinutes(15)
        try { Sync-LauncherPlaytime | Out-Null } catch {}
    }
    try { Update-Tracking } catch {
        Write-Host ("Tracking error: " + $_.Exception.Message)
    }
    $script:TrackingPrimed = $true
    $needDetail = -not $uiHidden
    if (-not $needDetail -and $script:ActiveGameId -and (Get-Command Test-GameIsWarThunder -ErrorAction SilentlyContinue)) {
        try {
            $activeGame = Find-Game ([string]$script:ActiveGameId)
            if (Test-GameIsWarThunder $activeGame) { $needDetail = $true }
        } catch { $needDetail = $false }
    }
    if ($needDetail) {
        try { Update-ActiveGameDetail } catch {
            $script:ActiveGameDetail = $null
        }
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
    $script:NextPoll = (Get-Date).AddSeconds(5)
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

function Get-PlaylogTrayStatus {
    $lines = New-Object System.Collections.Generic.List[string]
    $tooltip = 'Playlog'
    $active = [string]$script:ActiveGameId
    if ($active) {
        $ordered = New-Object System.Collections.Generic.List[object]
        foreach ($session in @($script:Store.sessions)) {
            if (-not $session -or [string]$session.source -ne 'auto' -or $session.endedAt) { continue }
            if ([string]$session.gameId -eq $active) { $ordered.Insert(0, $session) }
            else { $ordered.Add($session) }
        }
        foreach ($session in $ordered) {
            $game = Find-Game ([string]$session.gameId)
            if (-not $game) { continue }
            $seconds = [Math]::Max(0, [int]$session.seconds)
            $hours = [int][Math]::Floor($seconds / 3600)
            $minutes = [int][Math]::Floor(($seconds % 3600) / 60)
            $duration = "$hours" + 'h ' + "$minutes" + 'm'
            $name = ([string]$game.name -replace '[\r\n]+', ' ').Trim()
            $lines.Add("$name - $duration")
            if ($lines.Count -eq 1) {
                # .NET Framework limits notification icon tooltips to 63 characters.
                $suffix = ' - ' + $duration
                $limit = 63 - $suffix.Length
                $short = $name
                if ($short.Length -gt $limit) {
                    $cut = $limit - 3
                    if ($cut -gt 0 -and [char]::IsHighSurrogate($short[$cut - 1])) { $cut-- }
                    $short = $short.Substring(0, $cut) + '...'
                }
                $tooltip = $short + $suffix
            }
        }
    }
    return [ordered]@{
        playing = ($lines.Count -gt 0)
        tooltip = $tooltip
        menu = ($lines.ToArray() -join '; ')
    }
}
