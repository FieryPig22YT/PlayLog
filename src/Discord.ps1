$script:DiscordPipe = $null
$script:DiscordConnected = $false
$script:DiscordError = ''
$script:DiscordShownId = ''
$script:DiscordRetry = [datetime]::MinValue
$script:DiscordUserId = ''
$script:DiscordUsername = ''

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

function Send-DiscordFrame {
    param($Pipe, [int]$Opcode, [string]$Json)
    $payload = [System.Text.Encoding]::UTF8.GetBytes($Json)
    $header = New-Object byte[] 8
    [Array]::Copy([BitConverter]::GetBytes($Opcode), 0, $header, 0, 4)
    [Array]::Copy([BitConverter]::GetBytes([int]$payload.Length), 0, $header, 4, 4)
    $Pipe.Write($header, 0, 8)
    if ($payload.Length -gt 0) { $Pipe.Write($payload, 0, $payload.Length) }
    $Pipe.Flush()
}

function Read-DiscordFrame {
    param($Pipe)
    $header = New-Object byte[] 8
    $got = 0
    while ($got -lt 8) {
        $count = $Pipe.Read($header, $got, 8 - $got)
        if ($count -le 0) { throw 'Discord closed the connection.' }
        $got += $count
    }
    $length = [BitConverter]::ToInt32($header, 4)
    if ($length -lt 2 -or $length -gt 131072) { throw 'Discord sent a bad frame.' }
    $buffer = New-Object byte[] $length
    $got = 0
    while ($got -lt $length) {
        $count = $Pipe.Read($buffer, $got, $length - $got)
        if ($count -le 0) { throw 'Discord closed the connection.' }
        $got += $count
    }
    return [System.Text.Encoding]::UTF8.GetString($buffer)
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
        Start-Sleep -Milliseconds 30
    }
    return $false
}

function Connect-Discord {
    param([string]$ClientId)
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
            if (-not (Wait-DiscordData $pipe 1500)) { throw 'Discord did not answer. Check the application ID.' }
            $reply = Read-DiscordFrame $pipe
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
    if (-not $script:DiscordPipe -or -not $script:DiscordPipe.IsConnected) {
        Connect-Discord $config.clientId
    }
    $nonce = [guid]::NewGuid().ToString('N')
    $args = @{ pid = $PID }
    if ($Activity) { $args.activity = $Activity }
    $payload = @{ cmd = 'SET_ACTIVITY'; nonce = $nonce; args = $args } | ConvertTo-Json -Depth 6 -Compress
    Send-DiscordFrame $script:DiscordPipe 1 $payload
    try { Read-DiscordFrame $script:DiscordPipe | Out-Null } catch {}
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
        if ($script:DiscordConnected) {
            try { Send-DiscordActivity $null } catch {}
            Close-DiscordPipe
            $script:DiscordShownId = ''
        }
        if ($config.enabled -and $config.clientId -and $config.clientId -notmatch '^\d{15,22}$') {
            $script:DiscordError = 'The application ID should be 15 to 22 digits.'
        }
        return
    }
    if ((Get-Date) -lt $script:DiscordRetry -and -not $script:DiscordConnected) { return }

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
        } elseif ([int64]$script:DiscordOpenedAt -ne [int64]$sessionStart) {
            $script:DiscordOpenedAt = $sessionStart
            $script:DiscordShownId = ''
        }
    }

    if ($shownKey -eq $script:DiscordShownId -and $script:DiscordConnected) { return }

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
            return
        }
        $hours = 0
        if ($game.playtimeSeconds) { $hours = [Math]::Round(([double]$game.playtimeSeconds) / 3600, 1) }
        $state = $(if ($detail) { $detail } elseif ($hours -ge 1) { "$hours h played" } else { 'Just started' })
        if ($state.Length -gt 128) {
            $cut = $state.LastIndexOf(' · ', 127)
            if ($cut -lt 24) { $cut = 128 }
            $state = $state.Substring(0, $cut).TrimEnd(' ', '·')
        }
        $activity = @{
            details = [string]$game.name
            state = $state
            timestamps = @{ start = [int64]$script:DiscordOpenedAt }
            instance = $false
        }
        $image = ''
        if ($game.appId) { $image = Get-SteamPresenceUrl ([string]$game.appId) }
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
        Close-DiscordPipe
        $script:DiscordShownId = ''
        $message = $_.Exception.Message
        if ($message -match 'timed out|Connect') { $message = 'Discord did not answer. Leave Discord open, then save the application ID again.' }
        $script:DiscordError = $message
        $script:DiscordRetry = (Get-Date).AddSeconds(20)
    }
}