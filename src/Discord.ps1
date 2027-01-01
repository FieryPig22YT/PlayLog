$script:DiscordPipe = $null
$script:DiscordConnected = $false
$script:DiscordError = ''
$script:DiscordShownId = ''
$script:DiscordRetry = [datetime]::MinValue
$script:DiscordUserId = ''
$script:DiscordUsername = ''
$script:DiscordSentAt = [datetime]::MinValue
$script:DiscordRefreshSeconds = 60

function Get-DiscordConfig {
    $clientId = '1575226910777147563'
    $enabled = $false
    if ($script:Store -and $script:Store.settings -and $script:Store.settings.discordEnabled) {
        $enabled = [bool]$script:Store.settings.discordEnabled
    }
    [ordered]@{
        enabled = $enabled
        clientId = $clientId
        connected = [bool]$script:DiscordConnected
        error = [string]$script:DiscordError
        userId = [string]$script:DiscordUserId
        username = [string]$script:DiscordUsername
    }
}

function Close-DiscordPipe {
    if ($script:DiscordPipe) {
        try { $script:DiscordPipe.Dispose() } catch {}
    }
    $script:DiscordPipe = $null
    $script:DiscordConnected = $false
    $script:DiscordUserId = ''
    $script:DiscordUsername = ''
}

function Test-DiscordPipeAlive {
    if (-not $script:DiscordPipe -or -not $script:DiscordConnected) { return $false }
    try {
        $handle = $script:DiscordPipe.SafeFileHandle
        if (-not $handle -or $handle.IsClosed -or $handle.IsInvalid) { return $false }
        if (-not [Playlog.DiscordIpc]::Alive($handle)) { return $false }
        return $true
    } catch {
        return $false
    }
}

function Send-DiscordFrame {
    param($Pipe, [int]$Opcode, [string]$Json)
    if ($null -eq $Json) { $Json = '' }
    $payload = [System.Text.Encoding]::UTF8.GetBytes($Json)
    $header = New-Object byte[] 8
    [Array]::Copy([BitConverter]::GetBytes($Opcode), 0, $header, 0, 4)
    [Array]::Copy([BitConverter]::GetBytes([int]$payload.Length), 0, $header, 4, 4)
    $Pipe.Write($header, 0, 8)
    if ($payload.Length -gt 0) { $Pipe.Write($payload, 0, $payload.Length) }
    $Pipe.Flush()
}

function Read-DiscordPacket {
    param($Pipe)
    $header = New-Object byte[] 8
    $got = 0
    while ($got -lt 8) {
        $count = $Pipe.Read($header, $got, 8 - $got)
        if ($count -le 0) { throw 'Discord closed the connection.' }
        $got += $count
    }
    $opcode = [BitConverter]::ToInt32($header, 0)
    $length = [BitConverter]::ToInt32($header, 4)
    if ($length -lt 0 -or $length -gt 131072) { throw 'Discord sent a bad frame.' }
    $json = ''
    if ($length -gt 0) {
        $buffer = New-Object byte[] $length
        $got = 0
        while ($got -lt $length) {
            $count = $Pipe.Read($buffer, $got, $length - $got)
            if ($count -le 0) { throw 'Discord closed the connection.' }
            $got += $count
        }
        $json = [System.Text.Encoding]::UTF8.GetString($buffer)
    }
    return @{ opcode = [int]$opcode; json = [string]$json }
}

function Get-DiscordPipeNames {
    $names = New-Object System.Collections.Generic.List[string]
    try {
        foreach ($full in [System.IO.Directory]::GetFiles('\\.\pipe\')) {
            $leaf = [System.IO.Path]::GetFileName($full)
            if ($leaf -match '^discord-ipc-\d+$') { [void]$names.Add($leaf) }
        }
    } catch {}
    return $names
}

function Wait-DiscordData {
    param($Pipe, [int]$Milliseconds)
    $until = [DateTime]::UtcNow.AddMilliseconds($Milliseconds)
    while ([DateTime]::UtcNow -lt $until) {
        if ([Playlog.DiscordIpc]::Available($Pipe.SafeFileHandle) -gt 0) { return $true }
        if (-not [Playlog.DiscordIpc]::Alive($Pipe.SafeFileHandle)) { throw 'Discord closed the connection.' }
        Start-Sleep -Milliseconds 30
    }
    return $false
}

function Receive-DiscordPacket {
    param($Pipe, [int]$Milliseconds)
    $guard = 0
    while ($guard -lt 8) {
        $guard++
        if (-not (Wait-DiscordData $Pipe $Milliseconds)) { return $null }
        $packet = Read-DiscordPacket $Pipe
        if ([int]$packet.opcode -eq 3) {
            Send-DiscordFrame $Pipe 4 $packet.json
            continue
        }
        if ([int]$packet.opcode -eq 2) { throw 'Discord closed the connection.' }
        return $packet
    }
    return $null
}

function Update-DiscordPipe {
    if (-not (Test-DiscordPipeAlive)) {
        if ($script:DiscordConnected -or $script:DiscordPipe) {
            Close-DiscordPipe
            $script:DiscordShownId = ''
        }
        return $false
    }
    $guard = 0
    while ($guard -lt 8) {
        $guard++
        $available = 0
        try { $available = [Playlog.DiscordIpc]::Available($script:DiscordPipe.SafeFileHandle) } catch { $available = 0 }
        if ($available -le 0) { return $true }
        $packet = Read-DiscordPacket $script:DiscordPipe
        if ([int]$packet.opcode -eq 3) {
            Send-DiscordFrame $script:DiscordPipe 4 $packet.json
            continue
        }
        if ([int]$packet.opcode -eq 2) { throw 'Discord closed the connection.' }
    }
    return $true
}

function Read-DiscordActivityReply {
    # A status-line change must not drop the pipe just because Discord's reply is late.
    try {
        $packet = Receive-DiscordPacket $script:DiscordPipe 400
        if (-not $packet) { return }
        $reply = [string]$packet.json
        if ($reply -match '"evt"\s*:\s*"ERROR"') {
            $script:DiscordError = 'Discord rejected the presence update.'
        }
    } catch {
        if (-not (Test-DiscordPipeAlive)) { throw }
    }
}

function Connect-Discord {
    param([string]$ClientId)
    if (Test-DiscordPipeAlive) { return }
    Close-DiscordPipe
    $names = @(Get-DiscordPipeNames)
    if ($names.Count -eq 0) {
        $script:DiscordError = 'Discord is not running.'
        $script:DiscordConnected = $false
        throw $script:DiscordError
    }
    foreach ($name in $names) {
        $handle = [Playlog.DiscordIpc]::Open([string]$name)
        if (-not $handle) { continue }
        $pipe = $null
        try {
            $pipe = New-Object System.IO.FileStream($handle, [System.IO.FileAccess]::ReadWrite, 8192, $false)
            $hello = '{"v":1,"client_id":"' + $ClientId + '"}'
            Send-DiscordFrame $pipe 0 $hello
            $packet = Receive-DiscordPacket $pipe 1500
            if (-not $packet) { throw 'Discord did not answer. Check the application ID.' }
            $reply = [string]$packet.json
            if ($reply -match '"evt"\s*:\s*"ERROR"' -or $reply -match 'Invalid Client ID') {
                throw 'Discord rejected that application ID.'
            }
            try {
                $parsed = $reply | ConvertFrom-Json
                $user = $null
                if ($parsed -and $parsed.data) { $user = $parsed.data.user }
                if ($user -and $user.id) { $script:DiscordUserId = [string]$user.id }
                if ($user -and $user.username) { $script:DiscordUsername = [string]$user.username }
            } catch {}
            $script:DiscordPipe = $pipe
            $script:DiscordConnected = $true
            $script:DiscordError = ''
            return
        } catch {
            try { if ($pipe) { $pipe.Dispose() } } catch {}
            $script:DiscordError = $_.Exception.Message
        }
    }
    $script:DiscordConnected = $false
    if (-not $script:DiscordError) { $script:DiscordError = 'Discord is open, but Playlog could not connect. Restart Discord and try again.' }
    throw $script:DiscordError
}

function Send-DiscordActivity {
    param($Activity)
    $config = Get-DiscordConfig
    if (-not $config.enabled -or $config.clientId -notmatch '^\d{15,22}$') { return }
    if (-not (Test-DiscordPipeAlive)) {
        Connect-Discord $config.clientId
    } else {
        try { [void](Update-DiscordPipe) } catch {
            if (-not (Test-DiscordPipeAlive)) { Connect-Discord $config.clientId }
        }
        if (-not (Test-DiscordPipeAlive)) { Connect-Discord $config.clientId }
    }
    $nonce = [guid]::NewGuid().ToString('N')
    $payloadArgs = @{ pid = $PID }
    # Omit activity only when the caller is clearing presence on purpose.
    if ($null -ne $Activity) { $payloadArgs.activity = $Activity }
    $payload = @{ cmd = 'SET_ACTIVITY'; nonce = $nonce; args = $payloadArgs } | ConvertTo-Json -Depth 6 -Compress
    Send-DiscordFrame $script:DiscordPipe 1 $payload
    Read-DiscordActivityReply
    $script:DiscordSentAt = Get-Date
}

function Clear-DiscordPresence {
    if ($script:DiscordConnected -and (Test-DiscordPipeAlive)) {
        try { Send-DiscordActivity $null } catch {}
    }
    Close-DiscordPipe
    $script:DiscordShownId = ''
    $script:DiscordSentAt = [datetime]::MinValue
}

function Get-DiscordSessionStartUnix {
    param([string]$GameId)
    if (-not $GameId) { return [int64]0 }
    foreach ($session in @($script:Store.sessions)) {
        if ([string]$session.gameId -ne $GameId) { continue }
        if ([string]$session.source -ne 'auto') { continue }
        if ($session.endedAt) { continue }
        if (-not $session.startedAt) { break }
        try {
            $parsed = [DateTimeOffset]::Parse(
                [string]$session.startedAt,
                [System.Globalization.CultureInfo]::InvariantCulture,
                [System.Globalization.DateTimeStyles]::RoundtripKind
            )
            return [int64]$parsed.ToUnixTimeSeconds()
        } catch {
            try {
                $dt = [datetime]$session.startedAt
                if ($dt.Kind -eq [System.DateTimeKind]::Unspecified) {
                    $dt = [datetime]::SpecifyKind($dt, [System.DateTimeKind]::Local)
                }
                return [int64]([DateTimeOffset]$dt.ToUniversalTime()).ToUnixTimeSeconds()
            } catch { break }
        }
    }
    return [int64]0
}

function Sync-DiscordPresence {
    $config = Get-DiscordConfig
    if (-not $config.enabled -or $config.clientId -notmatch '^\d{15,22}$') {
        if ($script:DiscordConnected -or $script:DiscordPipe) {
            Clear-DiscordPresence
        }
        if ($config.enabled -and $config.clientId -and $config.clientId -notmatch '^\d{15,22}$') {
            $script:DiscordError = 'The application ID should be 15 to 22 digits.'
        }
        return
    }
    if ((Get-Date) -lt $script:DiscordRetry -and -not (Test-DiscordPipeAlive)) { return }

    try { [void](Update-DiscordPipe) } catch {
        if (-not (Test-DiscordPipeAlive)) {
            Close-DiscordPipe
            $script:DiscordShownId = ''
        }
    }

    $game = $null
    if ($script:ActiveGameId) {
        foreach ($item in @($script:Store.games)) {
            if ([string]$item.id -eq [string]$script:ActiveGameId) { $game = $item; break }
        }
    }
    $gameId = ''
    if ($game) { $gameId = [string]$game.id }
    $detail = ''
    try { $detail = [string](Get-ActiveGameDetailText) } catch { $detail = '' }
    $shownKey = $(if ($gameId) { $gameId + '|' + $detail } else { 'idle' })

    # Prefer the open auto session start (process-seeded mid-session) so Discord elapsed matches the in-app live clock.
    $sessionStart = Get-DiscordSessionStartUnix $gameId
    if (-not $gameId) {
        $script:DiscordOpenedGameId = ''
        $script:DiscordOpenedAt = 0
    } else {
        if ($sessionStart -le 0) {
            $sessionStart = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        }
        if ([string]$script:DiscordOpenedGameId -ne $gameId) {
            $script:DiscordOpenedGameId = $gameId
            $script:DiscordOpenedAt = $sessionStart
            $script:DiscordSentAt = [datetime]::MinValue
        } elseif ([int64]$script:DiscordOpenedAt -ne [int64]$sessionStart) {
            $script:DiscordOpenedAt = $sessionStart
            # Force a timestamp refresh without clearing the activity Discord is already showing.
            $script:DiscordSentAt = [datetime]::MinValue
        }
    }

    $alive = Test-DiscordPipeAlive
    $refresh = [int]$script:DiscordRefreshSeconds
    if (-not $gameId) { $refresh = 180 }
    $stale = $true
    if ($script:DiscordSentAt -and $script:DiscordSentAt -ne [datetime]::MinValue) {
        $stale = (((Get-Date) - [datetime]$script:DiscordSentAt).TotalSeconds -ge $refresh)
    }
    if ($shownKey -eq $script:DiscordShownId -and $alive -and -not $stale) { return }

    try {
        if (-not $game) {
            $idle = @{
                details = 'Idle'
                state = 'Playlog is open'
                instance = $false
            }
            Send-DiscordActivity $idle
            $script:DiscordShownId = 'idle'
            $script:DiscordError = ''
            $script:DiscordRetry = [datetime]::MinValue
            return
        }
        $hours = 0
        if ($game.playtimeSeconds) { $hours = [Math]::Round(([double]$game.playtimeSeconds) / 3600, 1) }
        $state = $(if ($detail) { $detail } elseif ($hours -ge 1) { "$hours h played" } else { 'Just started' })
        if ($state.Length -gt 128) {
            $cut = $state.LastIndexOf(' | ', 127)
            if ($cut -lt 24) { $cut = 128 }
            $state = $state.Substring(0, $cut).TrimEnd(' ', '|')
        }
        $activity = @{
            details = [string]$game.name
            state = $state
            timestamps = @{ start = [int64]$script:DiscordOpenedAt }
            instance = $false
        }
        $image = ''
        if ($game.appId) { $image = Get-SteamPresenceUrl ([string]$game.appId) }
        if (-not $image) {
            $alias = $null
            try { $alias = Get-KnownCoverOverride ([string]$game.name) ([string]$game.appId) ([string]$game.platform) } catch { $alias = $null }
            if ($alias -and $alias.image) { $image = [string]$alias.image }
        }
        if (-not $image) {
            $cover = [string]$game.cover
            if ($cover -match '^https://') { $image = $cover }
        }
        if ($image) {
            $activity.assets = @{
                large_image = $image
                large_text = [string]$game.name
            }
        }
        Send-DiscordActivity $activity
        $script:DiscordShownId = $shownKey
        $script:DiscordError = ''
        $script:DiscordRetry = [datetime]::MinValue
    } catch {
        $message = $_.Exception.Message
        if ($message -match 'timed out|Connect') { $message = 'Discord did not answer. Leave Discord open, then save the application ID again.' }
        $script:DiscordError = $message
        if (Test-DiscordPipeAlive) {
            # Keep the activity Discord is already showing. The next sync only updates the text.
            $script:DiscordRetry = [datetime]::MinValue
            return
        }
        Close-DiscordPipe
        $script:DiscordShownId = ''
        $script:DiscordRetry = (Get-Date).AddSeconds(5)
    }
}
