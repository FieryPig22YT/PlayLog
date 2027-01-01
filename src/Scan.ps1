$script:Catalog = @()
$script:Index = New-Object System.Collections.ArrayList
$script:SteamApiCache = @{}
$script:SkipDirs = @{
    'engine' = $true
    'redist' = $true
    '_commonredist' = $true
    'directx' = $true
    'dotnet' = $true
    'easyanticheat' = $true
    'battleye' = $true
    'crashdumps' = $true
    'support' = $true
    'videos' = $true
    'video' = $true
    'thirdparty' = $true
    '__installer' = $true
    'redistributables' = $true
}
$script:GenericExes = @{
    'start_protected_game.exe' = $true
    'launcher.exe' = $true
    'game.exe' = $true
    'start.exe' = $true
    'play.exe' = $true
    'app.exe' = $true
    'client.exe' = $true
    'bootstrap.exe' = $true
}
$script:ToolAppIds = @{
    '228980' = $true
    '1070560' = $true
    '1391110' = $true
    '1628350' = $true
    '1493710' = $true
    '2180100' = $true
    '858280' = $true
}
# Counter-Strike 2 can be labeled oddly by Steam, so keep it in the owned-game scan.
$script:ForceIncludeAppIds = @{
    '730' = $true   # Counter-Strike 2
}
$script:UtilityExes = @{
    'crosshairx.exe' = $true
    'wallpaper32.exe' = $true
    'wallpaper64.exe' = $true
}
$script:NoiseExes = @{
    'explorer.exe' = $true; 'searchhost.exe' = $true; 'startmenuexperiencehost.exe' = $true
    'textinputhost.exe' = $true; 'runtimebroker.exe' = $true; 'applicationframehost.exe' = $true
    'shellexperiencehost.exe' = $true; 'widgetservice.exe' = $true; 'widgets.exe' = $true
    'sihost.exe' = $true; 'taskhostw.exe' = $true; 'dllhost.exe' = $true; 'conhost.exe' = $true
    'cmd.exe' = $true; 'powershell.exe' = $true; 'pwsh.exe' = $true; 'windowsterminal.exe' = $true
    'openconsole.exe' = $true; 'svchost.exe' = $true; 'dwm.exe' = $true; 'audiodg.exe' = $true
    'chrome.exe' = $true; 'msedge.exe' = $true; 'firefox.exe' = $true; 'brave.exe' = $true
    'opera.exe' = $true; 'discord.exe' = $true; 'spotify.exe' = $true; 'slack.exe' = $true
    'teams.exe' = $true; 'ms-teams.exe' = $true; 'code.exe' = $true; 'cursor.exe' = $true
    'devenv.exe' = $true; 'steam.exe' = $true; 'steamwebhelper.exe' = $true
    'steamservice.exe' = $true; 'steamerrorreporter.exe' = $true; 'epicgameslauncher.exe' = $true
    'epicwebhelper.exe' = $true; 'easyanticheat.exe' = $true; 'easyanticheat_eos.exe' = $true
    'beservice.exe' = $true; 'riotclientservices.exe' = $true; 'riotclientux.exe' = $true
    'riotclientuxrender.exe' = $true; 'leagueclient.exe' = $true; 'leagueclientux.exe' = $true
    'leagueclientuxrender.exe' = $true; 'goggalaxy.exe' = $true; 'galaxyclient.exe' = $true
    'battle.net.exe' = $true; 'onedrive.exe' = $true; 'obs64.exe' = $true; 'obs32.exe' = $true
    'gamebar.exe' = $true; 'gamebarftserver.exe' = $true; 'systemsettings.exe' = $true
    'notepad.exe' = $true; 'winword.exe' = $true; 'excel.exe' = $true; 'powerpnt.exe' = $true
    'outlook.exe' = $true; 'node.exe' = $true; 'java.exe' = $true; 'javaw.exe' = $true
    'python.exe' = $true; 'dotnet.exe' = $true; 'msbuild.exe' = $true; 'nvidia share.exe' = $true
    'nvcontainer.exe' = $true; 'securityhealthsystray.exe' = $true; 'phoneexperiencehost.exe' = $true
    'lockapp.exe' = $true; 'searchapp.exe' = $true; 'gameinputsvc.exe' = $true
}

function Load-Catalog {
    $path = Join-Path $script:Root 'src\catalog.json'
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $raw = [System.IO.File]::ReadAllText($path, $utf8)
    $parsed = $raw | ConvertFrom-Json
    $list = New-Object System.Collections.ArrayList
    foreach ($entry in $parsed) { [void]$list.Add($entry) }
    $script:Catalog = $list
    $byApp = @{}
    $byName = @{}
    $fuzzy = New-Object System.Collections.Generic.List[object]
    foreach ($entry in @($script:Catalog)) {
        if (-not $entry) { continue }
        $app = ''
        try { $app = [string]$entry.appId } catch { $app = '' }
        if ($app -and -not $byApp.ContainsKey($app)) { $byApp[$app] = $entry }
        $key = Normalize-GameName $entry.name
        if ($key -and -not $byName.ContainsKey($key)) { $byName[$key] = $entry }
        if ($key.Length -ge 6) { [void]$fuzzy.Add([pscustomobject]@{ Key = $key; Entry = $entry; Len = $key.Length }) }
    }
    $script:CatalogByAppId = $byApp
    $script:CatalogByName = $byName
    $script:CatalogFuzzy = @($fuzzy | Sort-Object Len -Descending)
}

function Normalize-GameName {
    param([string]$Name)
    if (-not $Name) { return '' }
    return ([regex]::Replace($Name.ToLowerInvariant(), '[^a-z0-9]+', ''))
}

function Get-SteamPresenceUrl {
    param([string]$AppId)
    if (-not $AppId) { return '' }
    return "https://cdn.cloudflare.steamstatic.com/steam/apps/$AppId/library_600x900.jpg"
}

function Get-SteamCoverUrl {
    param([string]$AppId)
    if (-not $AppId) { return '' }
    return "https://cdn.cloudflare.steamstatic.com/steam/apps/$AppId/header.jpg"
}

function Get-SteamAppIdFromCoverUrl {
    param([string]$Url)
    if ($Url -match '/(?:steam/apps|apps)/(\d+)/') { return $Matches[1] }
    return ''
}

function Test-PlaylogNetworkUp {
    # False only when Windows has no usable adapter. A LAN without internet still reports true.
    if ($script:NetworkUpAt -and ((Get-Date) - $script:NetworkUpAt).TotalSeconds -lt 2) { return [bool]$script:NetworkUp }
    try { $script:NetworkUp = [System.Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable() } catch { $script:NetworkUp = $true }
    $script:NetworkUpAt = Get-Date
    return [bool]$script:NetworkUp
}

function Test-CoverUrlReachable {
    param([string]$Url)
    if (-not $Url -or $Url -notmatch '^https://') { return $false }
    try {
        $request = [System.Net.HttpWebRequest]::Create($Url)
        $request.Method = 'HEAD'
        $request.Timeout = 2500
        $request.ReadWriteTimeout = 2500
        $request.AllowAutoRedirect = $true
        $request.MaximumAutomaticRedirections = 4
        $request.UserAgent = 'Playlog/1.0'
        $response = $request.GetResponse()
        try {
            $type = [string]$response.ContentType
            $code = [int]$response.StatusCode
            if ($code -ge 200 -and $code -lt 400) {
                if (-not $type -or $type -match '(?i)image/(jpeg|jpg|png|gif|webp)|octet-stream') { return $true }
            }
        } finally {
            $response.Close()
        }
    } catch {}
    try {
        # Some CDNs reject HEAD. Read only the first bytes instead of the whole image.
        $request = [System.Net.HttpWebRequest]::Create($Url)
        $request.Method = 'GET'
        $request.Timeout = 3000
        $request.ReadWriteTimeout = 3000
        $request.AllowAutoRedirect = $true
        $request.AddRange(0, 63)
        $request.UserAgent = 'Playlog/1.0'
        $response = $request.GetResponse()
        try {
            $type = [string]$response.ContentType
            if ($type -and $type -notmatch '(?i)image/(jpeg|jpg|png|gif|webp)|octet-stream') { return $false }
            return $true
        } finally {
            $response.Close()
        }
    } catch {
        return $false
    }
}

function Test-LegacySteamCoverUrl {
    param([string]$Url)
    return [bool]($Url -match '/steam/apps/\d+/header\.jpg(\?|$)')
}

function Test-CatalogFuzzyName {
    param([string]$Needle, [string]$Candidate)
    if (-not $Needle -or -not $Candidate) { return $false }
    if ($Needle -eq $Candidate) { return $true }
    $longer = $Needle
    $shorter = $Candidate
    if ($Candidate.Length -gt $Needle.Length) {
        $longer = $Candidate
        $shorter = $Needle
    }
    if ($shorter.Length -lt 6) { return $false }
    # Prefix only. A substring hit would treat Minecraft Dungeons as Minecraft.
    if (-not $longer.StartsWith($shorter)) { return $false }
    $rest = $longer.Substring($shorter.Length)
    if (-not $rest) { return $true }
    # Edition / store leftovers only. A new word such as "dungeons" is a different game.
    return [bool]($rest -match '^(forwindows|windows|pc|win32|win64|x64|gamepass|xbox|steam|epic|gog|launcher|preview|previewforwindows|goty|gameoftheyear|definitive|remastered|remake|edition|deluxe|ultimate|complete|enhanced|anniversary|special)+$')
}

function Find-CatalogEntry {
    param([string]$Name, [string]$AppId)
    if ($AppId -and $script:CatalogByAppId -and $script:CatalogByAppId.ContainsKey([string]$AppId)) {
        return $script:CatalogByAppId[[string]$AppId]
    }
    $needle = Normalize-GameName $Name
    try {
        $mapped = Get-GameNameKey $Name
        if ($mapped) { $needle = $mapped }
    } catch {}
    if (-not $needle) { return $null }
    if ($script:CatalogByName -and $script:CatalogByName.ContainsKey($needle)) {
        return $script:CatalogByName[$needle]
    }
    foreach ($row in @($script:CatalogFuzzy)) {
        if (-not $row) { continue }
        if (Test-CatalogFuzzyName $needle ([string]$row.Key)) {
            return $row.Entry
        }
    }
    return $null
}

function Find-CatalogByExe {
    param([string]$ExeName)
    if (-not $ExeName) { return $null }
    foreach ($entry in @($script:Catalog)) {
        foreach ($exe in @(Convert-StringArray $entry.exes)) {
            if ($exe -ieq $ExeName) { return $entry }
        }
    }
    if (Test-GenericExe $ExeName) { return $null }
    if (Test-DeniedExe $ExeName) { return $null }
    if (Get-Command Test-HostedLauncherExe -ErrorAction SilentlyContinue) {
        if (Test-HostedLauncherExe $ExeName) { return $null }
    }
    $stem = Normalize-GameName ([System.IO.Path]::GetFileNameWithoutExtension($ExeName))
    if ($stem.Length -lt 4) { return $null }
    if ($script:NoiseExes.ContainsKey($ExeName.ToLowerInvariant())) { return $null }
    foreach ($entry in @($script:Catalog)) {
        if ((Normalize-GameName $entry.name) -eq $stem) { return $entry }
    }
    return $null
}

function New-Candidate {
    param(
        [string]$Name,
        [string]$Platform,
        [string]$AppId = '',
        [string]$InstallDir = '',
        [string]$ExePath = '',
        $ExeNames = @(),
        [string]$LaunchUrl = '',
        [string]$Cover = '',
        [int]$PlaytimeMinutes = 0,
        $LastPlayedUnix = $null,
        $Tags = @(),
        [bool]$Installed = $true
    )
    $tags = @(Convert-StringArray $Tags)
    $exeNames = @(Convert-StringArray $ExeNames)
    if (-not $Cover -and $AppId -and $Platform -eq 'steam') { $Cover = Get-SteamCoverUrl $AppId }
    if (-not $Cover) {
        $catalog = Find-CatalogEntry $Name $AppId
        if ($catalog -and $catalog.appId) { $Cover = Get-SteamCoverUrl ([string]$catalog.appId) }
        if ($catalog -and @($tags).Count -eq 0) { $tags = @(Convert-StringArray $catalog.tags) }
    }
    [pscustomobject]@{
        name = $Name
        platform = $(if ($Platform) { $Platform } else { 'manual' })
        appId = $(if ($AppId) { $AppId } else { '' })
        installDir = $(if ($InstallDir) { $InstallDir } else { '' })
        exePath = $(if ($ExePath) { $ExePath } else { '' })
        exeNames = $exeNames
        launchUrl = $(if ($LaunchUrl) { $LaunchUrl } else { '' })
        cover = $(if ($Cover) { $Cover } else { '' })
        playtimeMinutes = [int]$PlaytimeMinutes
        lastPlayedUnix = $LastPlayedUnix
        tags = $tags
        installed = [bool]$Installed
    }
}

function Read-TextSmart {
    param([string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 255 -and $bytes[1] -eq 254) {
        return [System.Text.Encoding]::Unicode.GetString($bytes)
    }
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 254 -and $bytes[1] -eq 255) {
        return [System.Text.Encoding]::BigEndianUnicode.GetString($bytes)
    }
    return (New-Object System.Text.UTF8Encoding $true).GetString($bytes)
}

function Read-VdfFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $text = Read-TextSmart $Path
    return [Playlog.Vdf]::Parse($text)
}

function Get-VdfChild {
    param($Node, [string]$Key)
    if ($null -eq $Node) { return $null }
    if ($Node -is [System.Collections.IDictionary] -and $Node.ContainsKey($Key)) { return $Node[$Key] }
    return $null
}

function Test-DeniedExe {
    param([string]$Name)
    if (-not $Name) { return $true }
    $lower = $Name.ToLowerInvariant()
    if ($lower -in @('installer.exe', 'uninstall.exe', 'setup.exe', 'unins000.exe')) { return $true }
    $parts = @(
        'uninstall', 'unins000', 'crashpad', 'crashhandler', 'crashreporter',
        'unitycrash', 'vcredist', 'dxsetup', 'easyanti', 'eac_', 'beservice',
        'battleye', 'qcexternal', 'touchup', 'modorganizer', 'creationkit',
        'redist', 'dotnetfx', 'physx'
    )
    foreach ($part in $parts) {
        if ($lower.Contains($part)) { return $true }
    }
    return $false
}

function Test-GenericExe {
    param([string]$Name)
    if (-not $Name) { return $true }
    return $script:GenericExes.ContainsKey($Name.ToLowerInvariant())
}

function Normalize-Dir {
    param([string]$Path)
    if (-not $Path) { return '' }
    try { return ([System.IO.Path]::GetFullPath($Path)).TrimEnd('\') } catch { return $Path.TrimEnd('\') }
}

function Test-SafeDir {
    param([string]$Dir)
    $full = Normalize-Dir $Dir
    if (-not $full) { return $false }
    if ($full -match '^[A-Za-z]:$') { return $false }
    $blocked = @(
        $env:SystemRoot,
        (Join-Path $env:SystemRoot 'System32'),
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)},
        $env:ProgramData
    )
    foreach ($item in $blocked) {
        if ($item -and ((Normalize-Dir $item) -ieq $full)) { return $false }
    }
    return $true
}

function Test-UnderDir {
    param([string]$Path, [string]$Dir)
    if (-not (Test-SafeDir $Dir) -or -not $Path) { return $false }
    try { $fullPath = [System.IO.Path]::GetFullPath($Path) } catch { return $false }
    $root = Normalize-Dir $Dir
    return $fullPath.StartsWith($root + '\', [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-SamePath {
    param([string]$Left, [string]$Right)
    if (-not $Left -or -not $Right) { return $false }
    try {
        $a = [System.IO.Path]::GetFullPath($Left)
        $b = [System.IO.Path]::GetFullPath($Right)
        return $a.Equals($b, [System.StringComparison]::OrdinalIgnoreCase)
    } catch {
        return $Left -ieq $Right
    }
}

function Get-ExesUnder {
    param([string]$Root, [int]$MaxDepth = 3)
    $found = New-Object 'System.Collections.Generic.List[System.IO.FileInfo]'
    if (-not (Test-SafeDir $Root) -or -not (Test-Path -LiteralPath $Root)) { return }
    $stack = New-Object 'System.Collections.Generic.Stack[object]'
    $stack.Push(@{ path = $Root; depth = 0 })
    while ($stack.Count -gt 0) {
        $current = $stack.Pop()
        if ($found.Count -ge 400) { break }
        try {
            foreach ($file in [System.IO.Directory]::EnumerateFiles($current.path, '*.exe')) {
                $found.Add((New-Object System.IO.FileInfo $file))
                if ($found.Count -ge 400) { break }
            }
            if ([int]$current.depth -ge $MaxDepth) { continue }
            foreach ($dir in [System.IO.Directory]::EnumerateDirectories($current.path)) {
                $name = [System.IO.Path]::GetFileName($dir).ToLowerInvariant()
                if ($script:SkipDirs.ContainsKey($name)) { continue }
                $stack.Push(@{ path = $dir; depth = ([int]$current.depth + 1) })
            }
        } catch {}
    }
    foreach ($file in $found) { $file }
}

function Get-ExeScore {
    param($File, [string]$GameName)
    if (Test-DeniedExe $File.Name) { return -1 }
    $score = [Math]::Min(24, [Math]::Log10([Math]::Max([double]$File.Length, 1)) * 5)
    $game = Normalize-GameName $GameName
    $exe = Normalize-GameName ([System.IO.Path]::GetFileNameWithoutExtension($File.Name))
    if ($game -and $exe) {
        if ($game -eq $exe) { $score += 70 }
        elseif ($exe.Length -ge 4 -and $game.Contains($exe)) { $score += 28 }
        elseif ($game.Length -ge 4 -and $exe.Contains($game)) { $score += 36 }
    }
    if ($File.Name -match 'shipping') { $score += 10 }
    if ($File.Name -match 'launcher') { $score -= 8 }
    if (Test-HostedLauncherExe $File.Name) { $score -= 40 }
    return $score
}

function Resolve-CandidateExe {
    param($Candidate)
    if ((Get-HostedGameKind $Candidate) -eq 'roblox') {
        Repair-RobloxTarget $Candidate | Out-Null
        return $Candidate
    }
    if ($Candidate.exePath -and (Test-Path -LiteralPath $Candidate.exePath)) {
        $fileName = [System.IO.Path]::GetFileName($Candidate.exePath)
        if ((Get-HostedGameKind $Candidate) -and ((Test-HostedLauncherExe $fileName) -or (Test-MinecraftHostedHelperExe $fileName) -or (Test-MinecraftLauncherInstall $Candidate.exePath))) {
            $Candidate.exePath = ''
        } elseif (-not (Test-GenericExe $fileName) -and -not (Test-DeniedExe $fileName)) {
            $names = New-Object System.Collections.Generic.List[string]
            foreach ($name in @(Convert-StringArray $Candidate.exeNames)) { if (-not $names.Contains($name)) { $names.Add($name) } }
            if (-not $names.Contains($fileName)) { $names.Insert(0, $fileName) }
            $Candidate.exeNames = $names.ToArray()
            return $Candidate
        } else {
            return $Candidate
        }
    }
    if (-not $Candidate.installDir -or -not (Test-Path -LiteralPath $Candidate.installDir)) { return $Candidate }
    if ((Get-HostedGameKind $Candidate) -eq 'minecraft' -and (Test-MinecraftLauncherInstall $Candidate.installDir)) { return $Candidate }
    $files = @(Get-ExesUnder $Candidate.installDir 3)
    $best = $null
    $bestScore = -999
    $names = New-Object System.Collections.Generic.List[string]
    $catalog = Find-CatalogEntry $Candidate.name $Candidate.appId
    foreach ($file in $files) {
        if ((Get-HostedGameKind $Candidate) -and (Test-HostedLauncherExe $file.Name)) { continue }
        if ((Get-HostedGameKind $Candidate) -eq 'minecraft' -and (Test-MinecraftHostedHelperExe $file.Name)) { continue }
        $score = Get-ExeScore $file $Candidate.name
        if ($score -lt 0) { continue }
        if ($catalog) {
            foreach ($exe in @(Convert-StringArray $catalog.exes)) {
                if ($file.Name -ieq $exe) { $score += 80 }
            }
        }
        if ($score -gt $bestScore) { $bestScore = $score; $best = $file }
        if ($score -ge 12 -and -not (Test-GenericExe $file.Name) -and -not $names.Contains($file.Name) -and $names.Count -lt 4) {
            $names.Add($file.Name)
        }
    }
    if ($best) { $Candidate.exePath = $best.FullName }
    if ($names.Count -gt 0 -or -not (Get-HostedGameKind $Candidate)) {
        $Candidate.exeNames = $names.ToArray()
    }
    return $Candidate
}

function ConvertTo-SteamUserdataFolder {
    param([string]$SteamId)
    if (-not $SteamId -or $SteamId -notmatch '^\d+$') { return '' }
    try {
        $id = [uint64]$SteamId
        $base = [uint64]76561197960265728
        if ($id -ge $base) { return [string]($id - $base) }
        return [string]$id
    } catch {
        return ''
    }
}

function Find-SteamUsersNode {
    param($Node)
    if ($Node -isnot [System.Collections.IDictionary]) { return $null }
    if ($Node.ContainsKey('users') -and $Node['users'] -is [System.Collections.IDictionary]) {
        return $Node['users']
    }
    foreach ($key in @($Node.Keys)) {
        $hit = Find-SteamUsersNode $Node[$key]
        if ($hit) { return $hit }
    }
    return $null
}

function Get-SteamMostRecentUserFolder {
    param([string]$Root)
    if (-not $Root) { return '' }
    $login = Join-Path $Root 'config\loginusers.vdf'
    if (-not (Test-Path -LiteralPath $login)) { return '' }
    try {
        $tree = Read-VdfFile $login
        $users = Find-SteamUsersNode $tree
        if ($users -isnot [System.Collections.IDictionary]) { return '' }
        $fallback = ''
        foreach ($key in @($users.Keys)) {
            $folder = ConvertTo-SteamUserdataFolder ([string]$key)
            if (-not $folder) { continue }
            if (-not $fallback) { $fallback = $folder }
            $row = $users[$key]
            if ($row -is [System.Collections.IDictionary]) {
                $recent = ''
                if ($row.ContainsKey('MostRecent')) { $recent = [string]$row['MostRecent'] }
                elseif ($row.ContainsKey('mostrecent')) { $recent = [string]$row['mostrecent'] }
                if ($recent -eq '1') { return $folder }
            }
        }
        return $fallback
    } catch {
        return ''
    }
}

function Get-SteamPlaytimeUserDirs {
    param([string]$UserRoot, [string]$Root)
    $all = @(Get-ChildItem -LiteralPath $UserRoot -Directory -ErrorAction SilentlyContinue)
    if ($all.Count -eq 0) { return @() }
    $folder = Get-SteamMostRecentUserFolder $Root
    if (-not $folder) {
        try {
            if (Get-Command Get-PlaylogSteamAccountId -ErrorAction SilentlyContinue) {
                $folder = ConvertTo-SteamUserdataFolder ([string](Get-PlaylogSteamAccountId))
            }
        } catch { $folder = '' }
    }
    if ($folder) {
        $match = @($all | Where-Object { $_.Name -eq $folder })
        if ($match.Count -gt 0) { return $match }
    }
    $best = $null
    foreach ($dir in $all) {
        $config = Join-Path $dir.FullName 'config\localconfig.vdf'
        if (-not (Test-Path -LiteralPath $config)) { continue }
        try {
            $item = Get-Item -LiteralPath $config
            if (-not $best -or $item.LastWriteTime -gt $best.LastWriteTime) {
                $best = [pscustomobject]@{ Dir = $dir; LastWriteTime = $item.LastWriteTime }
            }
        } catch {}
    }
    if ($best) { return @($best.Dir) }
    return $all
}

function Get-SteamPlaytimes {
    $map = @{}
    $steam = Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue
    $root = $null
    if ($steam -and $steam.SteamPath) { $root = [string]$steam.SteamPath }
    if (-not $root) { return $map }
    $userRoot = Join-Path $root 'userdata'
    if (-not (Test-Path -LiteralPath $userRoot)) { return $map }
    # Steam library hours belong to the signed-in account. Taking the max across
    # every userdata folder can import another account's Playtime minutes.
    foreach ($userDir in @(Get-SteamPlaytimeUserDirs $userRoot $root)) {
        $config = Join-Path $userDir.FullName 'config\localconfig.vdf'
        if (-not (Test-Path -LiteralPath $config)) { continue }
        try {
            $tree = Read-VdfFile $config
            Collect-Playtimes $tree $map
        } catch {}
    }
    return $map
}

function Collect-Playtimes {
    param($Node, $Map)
    if ($Node -isnot [System.Collections.IDictionary]) { return }
    $hits = 0
    foreach ($key in @($Node.Keys)) {
        if ($key -match '^\d+$' -and $Node[$key] -is [System.Collections.IDictionary] -and $Node[$key].ContainsKey('Playtime')) {
            $hits++
        }
    }
    if ($hits -gt 0) {
        foreach ($key in @($Node.Keys)) {
            if ($key -notmatch '^\d+$') { continue }
            $child = $Node[$key]
            if ($child -isnot [System.Collections.IDictionary]) { continue }
            if (-not $child.ContainsKey('Playtime')) { continue }
            $minutes = 0
            try { $minutes = [int]$child['Playtime'] } catch { $minutes = 0 }
            $last = $null
            if ($child.ContainsKey('LastPlayed')) {
                try { $last = [int64]$child['LastPlayed'] } catch { $last = $null }
            }
            if (-not $Map.ContainsKey($key) -or $minutes -gt [int]$Map[$key].minutes) {
                $Map[$key] = @{ minutes = $minutes; last = $last }
            }
        }
    }
    foreach ($key in @($Node.Keys)) {
        if ($Node[$key] -is [System.Collections.IDictionary]) {
            Collect-Playtimes $Node[$key] $Map
        }
    }
}

function Add-IndexGame {
    param($Candidate)
    if (-not $Candidate -or -not $Candidate.name) { return }
    foreach ($existing in @($script:Index)) {
        if ($Candidate.appId -and $existing.appId -eq $Candidate.appId -and $existing.platform -eq $Candidate.platform) { return }
        if ($Candidate.installDir -and $existing.installDir -and ((Normalize-Dir $existing.installDir) -ieq (Normalize-Dir $Candidate.installDir)) -and $existing.platform -eq $Candidate.platform) { return }
        if (Test-GamesSameIdentity $existing $Candidate) { return }
    }
    [void]$script:Index.Add($Candidate)
}

function Get-SteamLibraryPaths {
    $paths = New-Object System.Collections.Generic.List[string]
    $steam = Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue
    if ($steam -and $steam.SteamPath) { $paths.Add([string]$steam.SteamPath) }
    foreach ($guess in @(
        (Join-Path ${env:ProgramFiles(x86)} 'Steam'),
        (Join-Path $env:ProgramFiles 'Steam')
    )) {
        if ($guess -and (Test-Path -LiteralPath $guess)) { $paths.Add($guess) }
    }
    $libraries = New-Object System.Collections.Generic.List[string]
    $seen = @{}
    foreach ($root in $paths) {
        $vdf = Join-Path $root 'steamapps\libraryfolders.vdf'
        $tree = $null
        try { $tree = Read-VdfFile $vdf } catch { $tree = $null }
        $folders = Get-VdfChild $tree 'libraryfolders'
        if ($folders -is [System.Collections.IDictionary]) {
            foreach ($key in @($folders.Keys)) {
                $node = $folders[$key]
                if ($node -is [System.Collections.IDictionary] -and $node.ContainsKey('path')) {
                    Add-SteamLibrary $libraries $seen ([string]$node['path'])
                }
            }
        }
        Add-SteamLibrary $libraries $seen $root
    }
    foreach ($library in $libraries) { $library }
}

function Add-SteamLibrary {
    param($List, $Seen, [string]$Path)
    if (-not $Path) { return }
    $full = $Path
    try { $full = [System.IO.Path]::GetFullPath($Path) } catch { return }
    $key = $full.TrimEnd('\').ToLowerInvariant()
    if ($Seen.ContainsKey($key)) { return }
    if (-not (Test-Path -LiteralPath (Join-Path $full 'steamapps'))) { return }
    $Seen[$key] = $true
    [void]$List.Add($full)
}

function Add-SteamGames {
    param($Playtimes)
    $libraries = @(Get-SteamLibraryPaths)
    foreach ($library in $libraries) {
        if ($library -isnot [string]) { continue }
        $steamapps = Join-Path $library 'steamapps'
        if (-not (Test-Path -LiteralPath $steamapps)) { continue }
        foreach ($manifest in @(Get-ChildItem -LiteralPath $steamapps -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue)) {
            try {
                $tree = Read-VdfFile $manifest.FullName
                $state = Get-VdfChild $tree 'AppState'
                if ($state -isnot [System.Collections.IDictionary]) { continue }
                $appId = [string]$state['appid']
                $name = [string]$state['name']
                $installRel = [string]$state['installdir']
                $flags = 0
                try { $flags = [int]$state['StateFlags'] } catch { $flags = 0 }
                if (-not $name -or -not $appId) { continue }
                if ($script:ToolAppIds.ContainsKey($appId)) { continue }
                if ($name -match 'Redistributable|Steamworks Common|Proton |Linux Runtime|Dedicated Server') { continue }
                $installDir = ''
                if ($installRel) {
                    $candidateDir = Join-Path (Join-Path $steamapps 'common') $installRel
                    if ($candidateDir -isnot [string]) {
                        $candidateDir = @($candidateDir | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1)
                        if ($candidateDir) { $candidateDir = [string]$candidateDir }
                    }
                    $installDir = [string]$candidateDir
                }
                $fullyInstalled = (($flags -band 4) -ne 0)
                $dirPresent = $installDir -and (Test-Path -LiteralPath $installDir)
                # Accept FullyInstalled, or a present install folder (updating / partial flags used to drop real games).
                if (-not $fullyInstalled -and -not $dirPresent) { continue }
                $minutes = 0
                $last = $null
                if ($Playtimes.ContainsKey($appId)) {
                    $minutes = [int]$Playtimes[$appId].minutes
                    $last = $Playtimes[$appId].last
                }
                $catalog = Find-CatalogEntry $name $appId
                $tags = @()
                $exeNames = @()
                if ($catalog) {
                    $tags = @(Convert-StringArray $catalog.tags)
                    $exeNames = @(Convert-StringArray $catalog.exes)
                }
                Add-IndexGame (New-Candidate -Name $name -Platform 'steam' -AppId $appId -InstallDir $installDir -ExeNames $exeNames -Tags $tags -PlaytimeMinutes $minutes -LastPlayedUnix $last -Installed $true -Cover (Get-SteamCoverUrl $appId))
            } catch {}
        }
    }
}

# Epic Games Launcher public OAuth client (same id/secret the launcher and Playnite use).
$script:EpicOAuthBasic = 'MzRhMDJjZjhmNDQxNGUyOWIxNTkyMTg3NmRhMzZmOWE6ZGFhZmJjY2M3Mzc3NDUwMzlkZmZlNTNkOTRmYzc2Y2Y='
$script:EpicPlaytimeCache = $null
$script:EpicPlaytimeCacheAt = [datetime]::MinValue
# Boot/index sets this false so first paint is not blocked on Epic OAuth + library API.
$script:EpicPlaytimeNetworkAllowed = $true
$script:EpicPlaytimeCacheMinutes = 30

function Get-FortnitePlaytimeMinutes {
    $paths = @(
        (Join-Path $env:LOCALAPPDATA 'FortniteGame\Saved\Config\WindowsClient\GameUserSettings.ini'),
        (Join-Path $env:LOCALAPPDATA 'FortniteGame\Saved\Config\Windows\GameUserSettings.ini'),
        (Join-Path $env:LOCALAPPDATA 'FortniteGame\Saved\Config\WindowsEGS\GameUserSettings.ini'),
        (Join-Path $env:LOCALAPPDATA 'FortniteGame\Saved\Config\WindowsClient\GameUserSettings.ini.bak')
    )
    $bestSeconds = [int64]0
    foreach ($path in $paths) {
        if (-not $path -or -not (Test-Path -LiteralPath $path)) { continue }
        try {
            $text = [System.IO.File]::ReadAllText($path)
            # Prefer SimpleMobileStats.SecondsPlayed (lifetime client counter) when present.
            foreach ($match in [regex]::Matches($text, 'SimpleMobileStats=\([^)]*SecondsPlayed=(\d+)')) {
                $seconds = [int64]0
                try { $seconds = [int64]$match.Groups[1].Value } catch { $seconds = 0 }
                if ($seconds -gt $bestSeconds) { $bestSeconds = $seconds }
            }
            foreach ($match in [regex]::Matches($text, '(?<![A-Za-z])SecondsPlayed=(\d+)')) {
                $seconds = [int64]0
                try { $seconds = [int64]$match.Groups[1].Value } catch { $seconds = 0 }
                if ($seconds -gt $bestSeconds) { $bestSeconds = $seconds }
            }
        } catch {}
    }
    if ($bestSeconds -le 0) { return 0 }
    return [int][Math]::Min([int][Math]::Floor($bestSeconds / 60), 2000000000)
}

function Get-EpicLauncherRefreshToken {
    $paths = @(
        (Join-Path $env:LOCALAPPDATA 'EpicGamesLauncher\Saved\Config\Windows\GameUserSettings.ini'),
        (Join-Path $env:LOCALAPPDATA 'EpicGamesLauncher\Saved\Config\WindowsClient\GameUserSettings.ini')
    )
    foreach ($path in $paths) {
        if (-not $path -or -not (Test-Path -LiteralPath $path)) { continue }
        try {
            $text = [System.IO.File]::ReadAllText($path)
            $inRemember = $false
            $dataLine = ''
            foreach ($line in ($text -split "`r?`n")) {
                if ($line -match '^\s*\[(.+)\]\s*$') {
                    $inRemember = ([string]$Matches[1] -eq 'RememberMe')
                    continue
                }
                if ($inRemember -and $line -match '^\s*Data=(.+)\s*$') {
                    $dataLine = $Matches[1].Trim()
                    break
                }
            }
            if (-not $dataLine) { continue }
            $json = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($dataLine))
            $parsed = $json | ConvertFrom-Json
            foreach ($entry in @($parsed)) {
                if ($entry -and $entry.Token) { return [string]$entry.Token }
            }
        } catch {}
    }
    return $null
}

function Get-EpicOAuthSession {
    $refresh = Get-EpicLauncherRefreshToken
    if (-not $refresh) { return $null }
    try {
        $body = 'grant_type=refresh_token&refresh_token=' + [uri]::EscapeDataString($refresh) + '&token_type=eg1'
        $headers = @{
            Authorization = 'basic ' + $script:EpicOAuthBasic
            'User-Agent' = 'EpicGamesLauncher/16.0.0'
        }
        return Invoke-RestMethod -Uri 'https://account-public-service-prod03.ol.epicgames.com/account/api/oauth/token' -Method Post -Body $body -ContentType 'application/x-www-form-urlencoded' -Headers $headers -TimeoutSec 12
    } catch {
        return $null
    }
}

function Add-EpicPlaytimeKey {
    param($Map, [string]$Key, [int]$Minutes)
    if (-not $Key -or $Minutes -le 0) { return }
    $existing = 0
    if ($Map.ContainsKey($Key)) {
        try { $existing = [int]$Map[$Key].minutes } catch { $existing = 0 }
    }
    if ($Minutes -lt $existing) { return }
    $Map[$Key] = [pscustomobject]@{ minutes = $Minutes; last = $null }
    $lower = $Key.ToLowerInvariant()
    if ($lower -ne $Key) {
        $Map[$lower] = [pscustomobject]@{ minutes = $Minutes; last = $null }
    }
}

function Get-EpicApiPlaytimeMinutes {
    $ttl = 30
    try { if ($script:EpicPlaytimeCacheMinutes) { $ttl = [int]$script:EpicPlaytimeCacheMinutes } } catch { $ttl = 30 }
    if ($ttl -lt 5) { $ttl = 5 }
    if ($script:EpicPlaytimeCache -and ((Get-Date) - $script:EpicPlaytimeCacheAt).TotalMinutes -lt $ttl) {
        return $script:EpicPlaytimeCache
    }
    # During boot index, skip network and keep whatever we already cached (often empty).
    if ($script:EpicPlaytimeNetworkAllowed -eq $false) {
        if ($script:EpicPlaytimeCache) { return $script:EpicPlaytimeCache }
        return @{}
    }
    # Offline, keep the last hours and do not hold the tracker thread on a lookup that cannot finish.
    if (-not (Test-PlaylogNetworkUp)) {
        if ($script:EpicPlaytimeCache) { return $script:EpicPlaytimeCache }
        return @{}
    }
    $map = @{}
    $session = Get-EpicOAuthSession
    if (-not $session -or -not $session.access_token -or -not $session.account_id) {
        $script:EpicPlaytimeCache = $map
        $script:EpicPlaytimeCacheAt = Get-Date
        return $map
    }
    try {
        $url = 'https://library-service.live.use1a.on.epicgames.com/library/api/public/playtime/account/' + [uri]::EscapeDataString([string]$session.account_id) + '/all'
        $headers = @{
            Authorization = 'Bearer ' + [string]$session.access_token
            'User-Agent' = 'EpicGamesLauncher/16.0.0'
        }
        $list = Invoke-RestMethod -Uri $url -Headers $headers -TimeoutSec 12
        foreach ($entry in @($list)) {
            if (-not $entry) { continue }
            $artifact = [string]$entry.artifactId
            if (-not $artifact) { continue }
            $seconds = [int64]0
            try { $seconds = [int64]$entry.totalTime } catch { $seconds = 0 }
            if ($seconds -le 0) { continue }
            $minutes = [int][Math]::Min([int][Math]::Floor($seconds / 60), 2000000000)
            Add-EpicPlaytimeKey $map $artifact $minutes
        }
        # Fortnite is sometimes missing from /all; query the artifact endpoint directly.
        $hasFortnite = $false
        foreach ($key in @('Fortnite', 'fortnite')) {
            if ($map.ContainsKey($key)) { $hasFortnite = $true; break }
        }
        if (-not $hasFortnite) {
            try {
                $fnUrl = 'https://library-service.live.use1a.on.epicgames.com/library/api/public/playtime/account/' + [uri]::EscapeDataString([string]$session.account_id) + '/artifact/Fortnite'
                $fnEntry = Invoke-RestMethod -Uri $fnUrl -Headers $headers -TimeoutSec 8
                $seconds = [int64]0
                try { $seconds = [int64]$fnEntry.totalTime } catch { $seconds = 0 }
                if ($seconds -gt 0) {
                    $minutes = [int][Math]::Min([int][Math]::Floor($seconds / 60), 2000000000)
                    Add-EpicPlaytimeKey $map 'Fortnite' $minutes
                }
            } catch {}
        }
    } catch {
        $script:EpicPlaytimeCache = $map
        $script:EpicPlaytimeCacheAt = Get-Date
        return $map
    }

    # Index CatalogItemId / DisplayName / AppName aliases from installed manifests so library rows match.
    $root = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    if (Test-Path -LiteralPath $root) {
        $utf8 = New-Object System.Text.UTF8Encoding $true
        foreach ($file in @(Get-ChildItem -LiteralPath $root -Filter '*.item' -File -ErrorAction SilentlyContinue)) {
            try {
                $item = [System.IO.File]::ReadAllText($file.FullName, $utf8) | ConvertFrom-Json
                $appName = [string]$item.AppName
                $catalogId = [string]$item.CatalogItemId
                $display = [string]$item.DisplayName
                $minutes = 0
                foreach ($probe in @($appName, $catalogId, $display)) {
                    if (-not $probe) { continue }
                    if ($map.ContainsKey($probe)) {
                        try { $minutes = [int]$map[$probe].minutes } catch { $minutes = 0 }
                        if ($minutes -gt 0) { break }
                    }
                    $lower = $probe.ToLowerInvariant()
                    if ($lower -ne $probe -and $map.ContainsKey($lower)) {
                        try { $minutes = [int]$map[$lower].minutes } catch { $minutes = 0 }
                        if ($minutes -gt 0) { break }
                    }
                }
                if ($minutes -le 0) { continue }
                Add-EpicPlaytimeKey $map $appName $minutes
                Add-EpicPlaytimeKey $map $catalogId $minutes
                Add-EpicPlaytimeKey $map $display $minutes
            } catch {}
        }
    }

    $script:EpicPlaytimeCache = $map
    $script:EpicPlaytimeCacheAt = Get-Date
    return $map
}

function Get-EpicPlaytimeMap {
    $map = @{}
    $allowNetwork = $true
    try { $allowNetwork = [bool]($script:EpicPlaytimeNetworkAllowed -ne $false) } catch { $allowNetwork = $true }
    if ($allowNetwork) {
        try {
            $api = Get-EpicApiPlaytimeMinutes
            foreach ($key in @($api.Keys)) {
                try { Add-EpicPlaytimeKey $map ([string]$key) ([int]$api[$key].minutes) } catch {}
            }
        } catch {}
    } elseif ($script:EpicPlaytimeCache) {
        try {
            foreach ($key in @($script:EpicPlaytimeCache.Keys)) {
                try { Add-EpicPlaytimeKey $map ([string]$key) ([int]$script:EpicPlaytimeCache[$key].minutes) } catch {}
            }
        } catch {}
    }

    # Local Fortnite SecondsPlayed is a useful floor when the launcher token is missing/stale.
    $fnMinutes = 0
    try { $fnMinutes = Get-FortnitePlaytimeMinutes } catch { $fnMinutes = 0 }
    if ($fnMinutes -gt 0) {
        Add-EpicPlaytimeKey $map 'Fortnite' $fnMinutes
        Add-EpicPlaytimeKey $map 'fortnite' $fnMinutes
        # Common Epic artifact / catalog aliases seen in manifests and launch URLs.
        Add-EpicPlaytimeKey $map 'FortniteGame' $fnMinutes
    }
    return $map
}

function Get-EpicArtifactKeysFromGame {
    param($Game)
    $keys = New-Object System.Collections.Generic.List[string]
    function Add-Key([string]$Value) {
        if (-not $Value) { return }
        if (-not $keys.Contains($Value)) { [void]$keys.Add($Value) }
        $lower = $Value.ToLowerInvariant()
        if ($lower -ne $Value -and -not $keys.Contains($lower)) { [void]$keys.Add($lower) }
    }
    $launch = ''
    try { if ($Game.launchUrl) { $launch = [string]$Game.launchUrl } } catch {}
    if ($launch -match '(?i)com\.epicgames\.launcher://apps/([^?]+)') {
        $decoded = [uri]::UnescapeDataString($Matches[1])
        if ($decoded -match ':') {
            $parts = $decoded.Split(':', 3)
            if ($parts.Count -ge 3) { Add-Key $parts[2] }
            if ($parts.Count -ge 2) { Add-Key $parts[1] }
            if ($parts.Count -ge 1) { Add-Key $parts[0] }
        } else {
            Add-Key $decoded
        }
    }
    try { if ($Game.appId) { Add-Key ([string]$Game.appId) } } catch {}
    try { if ($Game.name) { Add-Key ([string]$Game.name) } } catch {}
    $name = ''
    try { $name = [string]$Game.name } catch {}
    if ($name -match '(?i)fortnite') {
        Add-Key 'Fortnite'
        Add-Key 'fortnite'
    }
    return $keys
}

function Get-EpicMinutesForGame {
    param($Game, $Map)
    if (-not $Game -or -not $Map -or $Map.Count -eq 0) { return 0 }
    $best = 0
    foreach ($key in @(Get-EpicArtifactKeysFromGame $Game)) {
        if (-not $Map.ContainsKey($key)) { continue }
        $minutes = 0
        try { $minutes = [int]$Map[$key].minutes } catch { $minutes = 0 }
        if ($minutes -gt $best) { $best = $minutes }
    }
    return $best
}

function Add-EpicGames {
    $root = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    if (-not (Test-Path -LiteralPath $root)) { return }
    $utf8 = New-Object System.Text.UTF8Encoding $true
    $epicPlay = @{}
    try { $epicPlay = Get-EpicPlaytimeMap } catch { $epicPlay = @{} }
    foreach ($file in @(Get-ChildItem -LiteralPath $root -Filter '*.item' -File -ErrorAction SilentlyContinue)) {
        try {
            $item = [System.IO.File]::ReadAllText($file.FullName, $utf8) | ConvertFrom-Json
            if ($item.bIsIncompleteInstall) { continue }
            $name = [string]$item.DisplayName
            $install = [string]$item.InstallLocation
            if (-not $name -or -not $install) { continue }
            $exe = ''
            if ($item.LaunchExecutable) {
                $rel = [string]$item.LaunchExecutable
                if ([System.IO.Path]::IsPathRooted($rel)) { $exe = $rel }
                else { $exe = Join-Path $install $rel }
            }
            $launch = ''
            if ($item.CatalogNamespace -and $item.CatalogItemId -and $item.AppName) {
                $launch = 'com.epicgames.launcher://apps/' + [uri]::EscapeDataString(([string]$item.CatalogNamespace + ':' + [string]$item.CatalogItemId + ':' + [string]$item.AppName)) + '?action=launch'
            }
            $catalog = Find-CatalogEntry $name ''
            $tags = @()
            $exeNames = @()
            if ($catalog) {
                $tags = @(Convert-StringArray $catalog.tags)
                $exeNames = @(Convert-StringArray $catalog.exes)
            }
            $minutes = 0
            $probe = [pscustomobject]@{
                name = $name
                appId = [string]$item.CatalogItemId
                launchUrl = $launch
            }
            try { $minutes = Get-EpicMinutesForGame $probe $epicPlay } catch { $minutes = 0 }
            if ($name -match '(?i)fortnite' -and $exeNames.Count -eq 0) {
                $exeNames = @('FortniteClient-Win64-Shipping.exe', 'FortniteClient-Win64-Shipping_EAC_EOS.exe')
            }
            Add-IndexGame (New-Candidate -Name $name -Platform 'epic' -AppId ([string]$item.CatalogItemId) -InstallDir $install -ExePath $exe -ExeNames $exeNames -Tags $tags -LaunchUrl $launch -PlaytimeMinutes $minutes -Installed $true)
        } catch {}
    }
}

function Add-FortniteFallback {
    foreach ($candidate in @($script:Index)) {
        if (([string]$candidate.name) -match '(?i)^fortnite') { return }
    }
    $epicPlay = @{}
    try { $epicPlay = Get-EpicPlaytimeMap } catch { $epicPlay = @{} }
    $probe = [pscustomobject]@{
        name = 'Fortnite'
        appId = ''
        launchUrl = 'com.epicgames.launcher://apps/Fortnite?action=launch'
    }
    $minutes = 0
    try { $minutes = Get-EpicMinutesForGame $probe $epicPlay } catch { $minutes = 0 }
    if ($minutes -le 0) {
        try { $minutes = Get-FortnitePlaytimeMinutes } catch { $minutes = 0 }
    }
    $install = ''
    foreach ($root in @(
        (Join-Path $env:ProgramFiles 'Epic Games\Fortnite'),
        (Join-Path ${env:ProgramFiles(x86)} 'Epic Games\Fortnite'),
        'D:\Epic Games\Fortnite',
        'E:\Epic Games\Fortnite'
    )) {
        if ($root -and (Test-Path -LiteralPath $root)) { $install = $root; break }
    }
    $iniDir = Join-Path $env:LOCALAPPDATA 'FortniteGame'
    if (-not $install -and $minutes -le 0 -and -not (Test-Path -LiteralPath $iniDir)) { return }
    $exe = ''
    if ($install) {
        $shipping = Join-Path $install 'FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe'
        if (Test-Path -LiteralPath $shipping) { $exe = $shipping }
    }
    $installed = [bool]$install
    Add-IndexGame (New-Candidate -Name 'Fortnite' -Platform 'epic' -InstallDir $install -ExePath $exe -ExeNames @('FortniteClient-Win64-Shipping.exe', 'FortniteClient-Win64-Shipping_EAC_EOS.exe') -Tags @('battle royale') -LaunchUrl 'com.epicgames.launcher://apps/Fortnite?action=launch' -PlaytimeMinutes $minutes -Installed $installed)
}

function Add-FiveM {
    $roots = New-Object System.Collections.Generic.List[string]
    $seen = @{}
    function Add-FiveMRoot {
        param([string]$Path)
        if (-not $Path) { return }
        $full = $Path
        try { $full = [System.IO.Path]::GetFullPath($Path) } catch { return }
        $key = $full.TrimEnd('\').ToLowerInvariant()
        if ($seen.ContainsKey($key)) { return }
        $exe = Join-Path $full 'FiveM.exe'
        $app = Join-Path $full 'FiveM.app'
        if (-not (Test-Path -LiteralPath $exe) -and -not (Test-Path -LiteralPath $app)) { return }
        $seen[$key] = $true
        [void]$roots.Add($full)
    }

    Add-FiveMRoot (Join-Path $env:LOCALAPPDATA 'FiveM')
    try {
        $key = Get-ItemProperty 'HKCU:\Software\CitizenFX\FiveM' -ErrorAction SilentlyContinue
        if ($key) {
            foreach ($name in @('Last Run Location', 'LastRunLocation', 'TargetExePath', 'InstallFolder')) {
                $val = $null
                try { $val = [string]$key.$name } catch { $val = $null }
                if (-not $val) { continue }
                if (Test-Path -LiteralPath $val -PathType Leaf) { $val = Split-Path -Parent $val }
                if ($val -match '(?i)\\FiveM\.app$') { $val = Split-Path -Parent $val }
                Add-FiveMRoot $val
            }
        }
    } catch {}
    try {
        $uninstall = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\FiveM' -ErrorAction SilentlyContinue
        if ($uninstall -and $uninstall.InstallLocation) { Add-FiveMRoot ([string]$uninstall.InstallLocation) }
    } catch {}

    foreach ($root in $roots) {
        $exe = Join-Path $root 'FiveM.exe'
        if (-not (Test-Path -LiteralPath $exe)) { $exe = '' }
        $exeNames = @(
            'FiveM.exe',
            'FiveM_GTAProcess.exe',
            'FiveM_b2060_GTAProcess.exe',
            'FiveM_b2189_GTAProcess.exe',
            'FiveM_b2372_GTAProcess.exe',
            'FiveM_b2545_GTAProcess.exe',
            'FiveM_b2612_GTAProcess.exe',
            'FiveM_b2699_GTAProcess.exe',
            'FiveM_b2802_GTAProcess.exe',
            'FiveM_b2944_GTAProcess.exe',
            'FiveM_b3095_GTAProcess.exe',
            'FiveM_GameProcess.exe',
            'FiveM_ChromeBrowser.exe'
        )
        Add-IndexGame (New-Candidate -Name 'FiveM' -Platform 'manual' -InstallDir $root -ExePath $exe -ExeNames $exeNames -Tags @('multiplayer', 'mod') -Installed $true)
    }
}

function Add-ForcedSteamTitles {
    param($Playtimes)
    # Ensure Counter-Strike 2 appears even when Steam labels it oddly or omits type=game.
    $forced = @(
        @{ appId = '730'; name = 'Counter-Strike 2'; exes = @('cs2.exe', 'csgo.exe'); tags = @('fps') }
    )
    foreach ($entry in $forced) {
        $appId = [string]$entry.appId
        $minutes = 0
        $last = $null
        if ($Playtimes -and $Playtimes.ContainsKey($appId)) {
            $minutes = [int]$Playtimes[$appId].minutes
            $last = $Playtimes[$appId].last
        }
        $installDir = ''
        $installed = $false
        foreach ($candidate in @($script:Index)) {
            if ([string]$candidate.appId -eq $appId -and [string]$candidate.platform -eq 'steam') {
                $installed = [bool]$candidate.installed
                $installDir = [string]$candidate.installDir
                break
            }
        }
        if (-not $installed) {
            foreach ($library in @(Get-SteamLibraryPaths)) {
                if ($library -isnot [string]) { continue }
                $manifest = Join-Path (Join-Path $library 'steamapps') ("appmanifest_$appId.acf")
                if (-not (Test-Path -LiteralPath $manifest)) { continue }
                try {
                    $tree = Read-VdfFile $manifest
                    $state = Get-VdfChild $tree 'AppState'
                    if ($state -is [System.Collections.IDictionary]) {
                        $rel = [string]$state['installdir']
                        if ($rel) {
                            $dir = Join-Path (Join-Path (Join-Path $library 'steamapps') 'common') $rel
                            if (Test-Path -LiteralPath $dir) {
                                $installDir = $dir
                                $installed = $true
                            }
                        }
                    }
                } catch {}
            }
        }
        # Include when installed, or when Steam has recorded playtime / ownership interest.
        if (-not $installed -and $minutes -le 0 -and -not ($Playtimes -and $Playtimes.ContainsKey($appId))) { continue }
        Add-IndexGame (New-Candidate -Name $entry.name -Platform 'steam' -AppId $appId -InstallDir $installDir -ExeNames $entry.exes -Tags $entry.tags -PlaytimeMinutes $minutes -LastPlayedUnix $last -Installed $installed -Cover (Get-SteamCoverUrl $appId))
    }
}

function Add-GogGames {
    $roots = @(
        'HKLM:\SOFTWARE\WOW6432Node\GOG.com\Games',
        'HKLM:\SOFTWARE\GOG.com\Games'
    )
    $found = $false
    foreach ($root in $roots) {
        if (-not (Test-Path $root)) { continue }
        foreach ($key in @(Get-ChildItem $root -ErrorAction SilentlyContinue)) {
            $props = Get-ItemProperty $key.PSPath -ErrorAction SilentlyContinue
            if (-not $props) { continue }
            $name = [string]$props.gameName
            $exe = [string]$props.exe
            $folder = [string]$props.path
            $id = [string]$props.gameID
            if (-not $name) { continue }
            if ($exe -and -not [System.IO.Path]::IsPathRooted($exe) -and $folder) { $exe = Join-Path $folder $exe }
            if ($folder -and -not (Test-Path -LiteralPath $folder)) { continue }
            $catalog = Find-CatalogEntry $name ''
            $tags = @()
            if ($catalog) { $tags = @(Convert-StringArray $catalog.tags) }
            Add-IndexGame (New-Candidate -Name $name -Platform 'gog' -AppId $id -InstallDir $folder -ExePath $exe -Tags $tags -Installed $true)
            $found = $true
        }
    }
    if ($found) { return }
    foreach ($root in @('C:\GOG Games', 'D:\GOG Games')) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            $catalog = Find-CatalogEntry $dir.Name ''
            $tags = @()
            if ($catalog) { $tags = @(Convert-StringArray $catalog.tags) }
            Add-IndexGame (New-Candidate -Name $dir.Name -Platform 'gog' -InstallDir $dir.FullName -Tags $tags -Installed $true)
        }
    }
}

function Add-RiotGames {
    $valorant = 'C:\Riot Games\VALORANT'
    if (Test-Path -LiteralPath $valorant) {
        $live = Join-Path $valorant 'live'
        $install = $(if (Test-Path -LiteralPath $live) { $live } else { $valorant })
        Add-IndexGame (New-Candidate -Name 'VALORANT' -Platform 'riot' -InstallDir $install -Tags @('fps') -Installed $true)
    }
    $league = 'C:\Riot Games\League of Legends\Game\League of Legends.exe'
    if (Test-Path -LiteralPath $league) {
        Add-IndexGame (New-Candidate -Name 'League of Legends' -Platform 'riot' -InstallDir 'C:\Riot Games\League of Legends\Game' -ExePath $league -ExeNames @('League of Legends.exe') -Tags @('moba') -Installed $true)
    }
}

function Add-XboxFolderGames {
    foreach ($root in @('C:\XboxGames', 'D:\XboxGames')) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            if ($dir.Name -match '^(Content|Games)$') { continue }
            # Minecraft / Roblox installs are claimed by the dedicated scanners so hours stay on one library row.
            if ($dir.Name -match '(?i)^Minecraft( for Windows| Preview for Windows| Launcher)?$') { continue }
            if ($dir.Name -match '(?i)^Roblox') { continue }
            Add-IndexGame (New-Candidate -Name $dir.Name -Platform 'xbox' -InstallDir $dir.FullName -Installed $true)
        }
    }
}

function Add-SteamOwnedGames {
    param($Playtimes)
    $root = $null
    $steam = Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue
    if ($steam -and $steam.SteamPath) { $root = [string]$steam.SteamPath }
    if (-not $root) { return }
    $wanted = @{}
    if ($Playtimes) {
        foreach ($key in @($Playtimes.Keys)) {
            if ($key -match '^\d+$') { $wanted[$key] = $true }
        }
    }
    $userRoot = Join-Path $root 'userdata'
    if (Test-Path -LiteralPath $userRoot) {
        foreach ($userDir in @(Get-ChildItem -LiteralPath $userRoot -Directory -ErrorAction SilentlyContinue)) {
            $cache = Join-Path $userDir.FullName 'config\librarycache'
            if (-not (Test-Path -LiteralPath $cache)) { continue }
            foreach ($file in @(Get-ChildItem -LiteralPath $cache -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
                $appId = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
                if ($appId -match '^\d+$') { $wanted[$appId] = $true }
            }
        }
    }
    $ids = New-Object System.Collections.Generic.List[uint32]
    foreach ($key in @($wanted.Keys)) {
        if ($script:ToolAppIds.ContainsKey([string]$key)) { continue }
        try { [void]$ids.Add([uint32]$key) } catch {}
    }
    if ($ids.Count -eq 0) { return }
    $infoPath = Join-Path $root 'appcache\appinfo.vdf'
    $hits = @()
    try { $hits = @([Playlog.SteamAppInfo]::Read($infoPath, $ids.ToArray())) } catch { $hits = @() }
    foreach ($hit in $hits) {
        if (-not $hit -or -not $hit.Name) { continue }
        $appId = [string]$hit.AppId
        $type = ([string]$hit.Type).ToLowerInvariant()
        $force = $script:ForceIncludeAppIds.ContainsKey($appId)
        if ($type -and $type -ne 'game' -and -not $force) { continue }
        $name = ([string]$hit.Name).Trim()
        if (-not $name) { continue }
        if (-not $force -and ($name -match 'Redistributable|Dedicated Server|Proton |Linux Runtime|Steamworks Common|Soundtrack|Server$')) { continue }
        if ($script:ToolAppIds.ContainsKey($appId) -and -not $force) { continue }
        $minutes = 0
        $last = $null
        if ($Playtimes -and $Playtimes.ContainsKey($appId)) {
            $minutes = [int]$Playtimes[$appId].minutes
            $last = $Playtimes[$appId].last
        }
        $catalog = Find-CatalogEntry $name $appId
        $tags = @()
        $exeNames = @()
        if ($catalog) {
            $tags = @(Convert-StringArray $catalog.tags)
            $exeNames = @(Convert-StringArray $catalog.exes)
        }
        Add-IndexGame (New-Candidate -Name $name -Platform 'steam' -AppId $appId -ExeNames $exeNames -Tags $tags -PlaytimeMinutes $minutes -LastPlayedUnix $last -Installed $false -Cover (Get-SteamCoverUrl $appId))
    }
}

function Add-LauncherAccountGames {
    $root = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\ThirPartyManagedApps'
    if (-not (Test-Path -LiteralPath $root)) { return }
    foreach ($file in @(Get-ChildItem -LiteralPath $root -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
        try {
            $utf8 = New-Object System.Text.UTF8Encoding $false
            $item = [System.IO.File]::ReadAllText($file.FullName, $utf8) | ConvertFrom-Json
            $name = [string]$item.Title
            if (-not $name) { $name = [string]$item.AppName }
            if (-not $name) { continue }
            $provider = [string]$item.Provider
            $platform = 'epic'
            if ($provider -match 'Ubisoft') { $platform = 'ubisoft' }
            elseif ($provider -match 'EA|Origin') { $platform = 'ea' }
            $install = ''
            $installed = $false
            if ($item.RegistryPath -and $item.RegistryKey) {
                $reg = 'HKLM:\' + ([string]$item.RegistryPath).TrimStart('\')
                if (Test-Path $reg) {
                    $props = Get-ItemProperty $reg -ErrorAction SilentlyContinue
                    $keyName = [string]$item.RegistryKey
                    if ($props -and $props.$keyName) { $install = [string]$props.$keyName }
                }
            }
            if ($install -and (Test-Path -LiteralPath $install)) { $installed = $true }
            $exe = ''
            if ($installed -and $item.MainWindowProcessName) {
                $leaf = [string]$item.MainWindowProcessName
                $candidateExe = Join-Path $install $leaf
                if (Test-Path -LiteralPath $candidateExe) { $exe = $candidateExe }
            }
            $appId = [string]$item.CatalogID
            if (-not $appId) { $appId = [string]$item.GameID }
            Add-IndexGame (New-Candidate -Name $name -Platform $platform -AppId $appId -InstallDir $install -ExePath $exe -Installed $installed)
        } catch {}
    }
}

function Get-HostedGameKind {
    param($Game)
    if (-not $Game) { return '' }
    $key = ''
    try { $key = Get-GameNameKey ([string]$Game.name) } catch { $key = '' }
    if (-not $key) {
        try { $key = Normalize-GameName ([string]$Game.name) } catch { $key = '' }
    }
    if ($key -eq 'minecraftdungeons' -or $key.StartsWith('minecraftdungeons')) { return '' }
    if ($key -in @('minecraft', 'minecraftforwindows', 'minecraftwindows', 'minecraftlauncher', 'minecraftpreviewforwindows', 'minecraftpreview')) {
        return 'minecraft'
    }
    if ($key -eq 'roblox') { return 'roblox' }
    $exePath = ''
    $installDir = ''
    try { if ($Game.exePath) { $exePath = [string]$Game.exePath } } catch { $exePath = '' }
    try { if ($Game.installDir) { $installDir = [string]$Game.installDir } } catch { $installDir = '' }
    if ((Test-MinecraftLauncherExe $exePath) -or (Test-MinecraftLauncherInstall $exePath) -or (Test-MinecraftLauncherInstall $installDir)) {
        return 'minecraft'
    }
    return ''
}

function Test-HostedLauncherExe {
    param([string]$Name)
    if (-not $Name) { return $false }
    $lower = $Name.ToLowerInvariant()
    return $lower -in @(
        'minecraftlauncher.exe',
        'minecraft.exe',
        'minecraftinstaller.exe',
        'robloxplayerlauncher.exe',
        'robloxplayerinstaller.exe',
        'robloxcrashhandler.exe',
        'robloxstudiobeta.exe',
        'robloxstudio.exe',
        'robloxstudiolauncherbeta.exe',
        'bloxstrap.exe',
        'corestrap.exe',
        'fishstrap.exe',
        'prismlauncher.exe',
        'multimc.exe'
    )
}

function Get-ProcessCommandLine {
    param($Proc)
    if (-not $Proc) { return '' }
    try { if ($Proc.CommandLine) { return [string]$Proc.CommandLine } } catch {}
    return ''
}

function Test-MinecraftJavaEvidence {
    param($Proc)
    $path = ''
    try { $path = [string]$Proc.ExecutablePath } catch { $path = '' }
    $cmd = Get-ProcessCommandLine $Proc
    $blob = (($path + ' ' + $cmd).ToLowerInvariant()).Replace('/', '\')
    if (-not $blob.Trim()) { return $false }
    foreach ($needle in @(
        '\.minecraft\',
        '\minecraft launcher\runtime\',
        '\packages\microsoft.4297127d64ec6',
        '\packages\microsoft.minecraftuwp',
        '\packages\microsoft.minecraftwindowsbeta',
        '\lunarclient\',
        '\.lunarclient\',
        '\badlion',
        '\prismlauncher\instances\',
        '\multimc\instances\',
        '\curseforge\minecraft\',
        '\modrinthapp\',
        '\feather\',
        '\atlauncher\',
        '\gdlauncher\',
        '\technic\',
        '\ftba\',
        '\.tlauncher\'
    )) {
        if ($path -and $path.ToLowerInvariant().Replace('/', '\').Contains($needle)) { return $true }
    }
    if (-not $cmd) { return $false }
    return [bool]($cmd -match '(?i)(net\.minecraft|net\.fabricmc|net\.minecraftforge|cpw\.mods|org\.quiltmc|com\.mojang|launchwrapper|fabric-loader|--gameDir|--assetsDir|minecraft\.jar|versions\\[^\\]+\\[^\\]+\.jar)')
}

function Test-HostedGameProcess {
    param([string]$Kind, $Game, $Proc)
    $name = [string]$Proc.Name
    if (-not $name) { return $false }
    if (Test-HostedLauncherExe $name) { return $false }
    $path = ''
    try { $path = [string]$Proc.ExecutablePath } catch { $path = '' }
    $lowerName = $name.ToLowerInvariant()
    if ($Kind -eq 'minecraft') {
        if ($lowerName -eq 'gamelaunchhelper.exe') { return $false }
        if ($path -and (Test-MinecraftLauncherInstall $path) -and $lowerName -notin @('java.exe', 'javaw.exe', 'minecraft.windows.exe', 'lunar client.exe', 'badlion client.exe', 'feather client.exe')) {
            return $false
        }
        if ($lowerName -in @('minecraft.windows.exe', 'lunar client.exe', 'badlion client.exe', 'feather client.exe')) { return $true }
        if ($lowerName -in @('java.exe', 'javaw.exe')) { return (Test-MinecraftJavaEvidence $Proc) }
        if ($path) {
            $norm = $path.ToLowerInvariant().Replace('/', '\')
            $minecraftXbox = [bool]($norm -match '\\xboxgames\\minecraft( for windows| preview for windows| launcher)?(\\|$)')
            $minecraftStore = [bool]($norm -match '\\windowsapps\\microsoft\.minecraft(uwp|windowsbeta)')
            if ($minecraftXbox -and $lowerName -eq 'minecraft.windows.exe') { return $true }
            if (($minecraftStore -or $minecraftXbox) -and $lowerName -like 'minecraft*.exe' -and -not (Test-HostedLauncherExe $name)) {
                return $true
            }
        }
        if ($Game.installDir -and $path -and (Test-UnderDir $path $Game.installDir) -and $lowerName -eq 'minecraft.windows.exe') { return $true }
        return $false
    }
    if ($Kind -eq 'roblox') {
        if ($lowerName -eq 'robloxplayerbeta.exe') { return $true }
        if ($lowerName -eq 'windows10universal.exe') {
            if (-not $path) { return $true }
            $norm = $path.ToLowerInvariant().Replace('/', '\')
            return $norm.Contains('\roblox') -or $norm.Contains('robloxcorporation.roblox')
        }
        return $false
    }
    return $false
}

function Test-PlaylogPath {
    param([string]$Path)
    if (-not $Path) { return $false }
    try { return [bool](Test-Path -LiteralPath $Path) } catch { return $false }
}

function Get-FirstExistingPath {
    param([string[]]$Paths)
    foreach ($path in @($Paths)) {
        if ($path -and (Test-PlaylogPath $path)) { return $path }
    }
    return ''
}

function Find-AppxPackageDir {
    param([string]$Prefix)
    if (-not $Prefix -or -not $env:LOCALAPPDATA) { return '' }
    $root = Join-Path $env:LOCALAPPDATA 'Packages'
    if (-not (Test-PlaylogPath $root)) { return '' }
    try {
        foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            if ($dir.Name.StartsWith($Prefix, [System.StringComparison]::OrdinalIgnoreCase)) { return $dir.FullName }
        }
    } catch {}
    return ''
}

function Find-NewestRobloxPlayer {
    param([string]$VersionsDir = '')
    $roots = New-Object System.Collections.Generic.List[string]
    foreach ($root in $(if ($VersionsDir) { $VersionsDir } else { @(
        $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Roblox\Versions' } else { '' }),
        $(if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'Roblox\Versions' } else { '' }),
        $(if (${env:ProgramFiles(x86)}) { Join-Path ${env:ProgramFiles(x86)} 'Roblox\Versions' } else { '' })
    ) })) {
        if ($root -and (Test-PlaylogPath $root)) { [void]$roots.Add($root) }
    }
    $best = $null
    $bestTime = [datetime]::MinValue
    foreach ($root in $roots) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            $exe = Join-Path $dir.FullName 'RobloxPlayerBeta.exe'
            if (-not (Test-PlaylogPath $exe)) { continue }
            try {
                $stamp = (Get-Item -LiteralPath $exe).LastWriteTime
                if (-not $best -or $stamp -gt $bestTime) {
                    $best = $exe
                    $bestTime = $stamp
                }
            } catch {}
        }
    }
    return $best
}

function Get-RobloxPlayerPath {
    # Bloxstrap keeps its own player and comes first while it is installed.
    $strap = Get-BloxstrapLauncher
    if ($strap) {
        $exe = [string](Find-NewestRobloxPlayer (Join-Path (Split-Path -Parent $strap.Path) 'Versions'))
        if ($exe) { return $exe }
    }
    return [string](Find-NewestRobloxPlayer)
}

function Test-RobloxPlayerExe {
    param([string]$Path)
    if (-not $Path) { return $false }
    return (($Path -split '[\\/]')[-1]) -in @('RobloxPlayerBeta.exe', 'Windows10Universal.exe')
}

function Test-BloxstrapPath {
    param([string]$Path)
    if ($Path -match '(?i)[\\/]\w*strap[\\/]') { return $true }
    $strap = Get-BloxstrapLauncher
    if (-not $strap) { return $false }
    $folder = (Split-Path -Parent $strap.Path) + [System.IO.Path]::DirectorySeparatorChar
    return $Path.StartsWith($folder, [System.StringComparison]::OrdinalIgnoreCase)
}

function Repair-RobloxTarget {
    # Roblox Studio shares the Roblox folder, so only the player may stand for the game.
    param($Game)
    $changed = $false
    $names = @(@(Convert-StringArray $Game.exeNames) | Where-Object { Test-RobloxPlayerExe $_ })
    if ($names -notcontains 'RobloxPlayerBeta.exe') { $names = @('RobloxPlayerBeta.exe') + $names }
    if (($names -join '|') -ne (@(Convert-StringArray $Game.exeNames) -join '|')) {
        $Game.exeNames = $names
        $changed = $true
    }
    $exe = [string]$Game.exePath
    $current = Get-RobloxPlayerPath
    if (-not (Test-RobloxPlayerExe $exe) -or -not (Test-PlaylogPath $exe) -or (Test-BloxstrapPath $exe) -or (Test-BloxstrapPath $current)) {
        $exe = $current
        if (-not $exe -and $Game.installDir) {
            $file = @(Get-ExesUnder ([string]$Game.installDir) 3) | Where-Object { $_.Name -ieq 'RobloxPlayerBeta.exe' -and -not (Test-BloxstrapPath $_.FullName) } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($file) { $exe = $file.FullName }
        }
        if ($exe -ne [string]$Game.exePath) {
            $Game.exePath = $exe
            $changed = $true
        }
    }
    return $changed
}

function Get-RobloxProtocolCommand {
    # Roblox and Bloxstrap rewrite this key when they install or update. A command whose program is gone is a leftover.
    foreach ($hive in @('HKCU:', 'HKLM:')) {
        $command = ''
        try { $command = [string](Get-ItemProperty -LiteralPath "$hive\Software\Classes\roblox-player\shell\open\command" -ErrorAction Stop).'(default)' } catch {}
        if ($command -notmatch '^\s*(?:"([^"]+)"|(.+?\.exe))\s*(.*)$') { continue }
        $exe = [Environment]::ExpandEnvironmentVariables([string]$Matches[1] + [string]$Matches[2])
        $rest = [string]$Matches[3]
        if (($exe -split '[\\/]')[-1] -match 'studio' -or -not (Test-PlaylogPath $exe)) { continue }
        return [pscustomobject]@{ Path = $exe; Arguments = $rest }
    }
}

function Get-BloxstrapLauncher {
    # Present means its program exists and either the protocol or its uninstall entry points at it. Leftover files alone do not count.
    $command = Get-RobloxProtocolCommand
    $exe = ''
    if ($command -and $command.Arguments -match '(^|\s)-player(\s|$)') { $exe = $command.Path }
    else {
        # Corestrap is the new name of Bloxstrap and keeps the old uninstall key and folder.
        $dir = ''
        try { $dir = [string](Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Bloxstrap' -ErrorAction Stop).InstallLocation } catch {}
        if ($dir) { $exe = [string](Get-FirstExistingPath @((Join-Path $dir 'Corestrap.exe'), (Join-Path $dir 'Bloxstrap.exe'))) }
    }
    # Without a link, -player opens Roblox itself.
    if ($exe) { return [pscustomobject]@{ Path = $exe; Arguments = '-player' } }
}

function Get-RobloxStoreTarget {
    try {
        $pkg = Get-AppxPackage -Name 'ROBLOXCORPORATION.ROBLOX' -ErrorAction Stop | Select-Object -First 1
        if (-not $pkg) { return '' }
        $id = 'App'
        try { $id = [string]@((Get-AppxPackageManifest $pkg -ErrorAction Stop).Package.Applications.Application)[0].Id } catch {}
        return 'shell:AppsFolder\' + $pkg.PackageFamilyName + '!' + $id
    } catch { return '' }
}

function Get-RobloxLaunchTargets {
    param($Game)
    # Bloxstrap when it is present, then the normal player, then the Store version, then any other registered launcher.
    $strap = Get-BloxstrapLauncher
    if ($strap) {
        $strap
        $exe = Get-RobloxPlayerPath
        if (Test-BloxstrapPath $exe) { [pscustomobject]@{ Path = $exe; Arguments = '--app' } }
    }
    $registered = Get-RobloxProtocolCommand
    foreach ($exe in @($(if ($registered) { $registered.Path }), [string](Find-NewestRobloxPlayer), [string]$Game.exePath)) {
        if (-not $exe -or (Test-BloxstrapPath $exe) -or $exe -notmatch '(?i)RobloxPlayerBeta\.exe$' -or -not (Test-PlaylogPath $exe)) { continue }
        [pscustomobject]@{ Path = $exe; Arguments = '--app' }
    }
    $store = Get-RobloxStoreTarget
    if ($store) { [pscustomobject]@{ Path = $store; Arguments = '' } }
    if ($registered -and -not $strap -and -not (Test-RobloxPlayerExe $registered.Path)) {
        [pscustomobject]@{ Path = $registered.Path; Arguments = $registered.Arguments.Replace('%1', 'roblox-player:1+launchmode:app') }
    }
}

function Add-Minecraft {
    $gameExeNames = @('Minecraft.Windows.exe', 'Lunar Client.exe', 'Badlion Client.exe')
    $installDir = ''
    $exePath = ''
    $found = $false

    $javaDir = $(if ($env:APPDATA) { Join-Path $env:APPDATA '.minecraft' } else { '' })
    if ($javaDir -and (Test-PlaylogPath $javaDir)) {
        $found = $true
        $installDir = $javaDir
    }

    foreach ($xbox in @('C:\XboxGames\Minecraft for Windows', 'D:\XboxGames\Minecraft for Windows', 'C:\XboxGames\Minecraft Preview for Windows', 'D:\XboxGames\Minecraft Preview for Windows')) {
        if (-not (Test-PlaylogPath $xbox)) { continue }
        $found = $true
        $bedrock = Join-Path $xbox 'Content\Minecraft.Windows.exe'
        if (-not (Test-PlaylogPath $bedrock)) { $bedrock = Join-Path $xbox 'Minecraft.Windows.exe' }
        if (Test-PlaylogPath $bedrock) { $exePath = $bedrock }
        if (-not $installDir) { $installDir = $xbox }
    }

    $uwp = Find-AppxPackageDir 'Microsoft.MinecraftUWP'
    if (-not $uwp) { $uwp = Find-AppxPackageDir 'Microsoft.MinecraftWindowsBeta' }
    if ($uwp) {
        $found = $true
        if (-not $installDir) { $installDir = $uwp }
    }

    $storeLauncher = Find-AppxPackageDir 'Microsoft.4297127D64EC6'
    if ($storeLauncher) { $found = $true }

    $launcher = Get-FirstExistingPath @(
        $(if ($env:ProgramFiles) { Join-Path $env:ProgramFiles 'Minecraft Launcher\MinecraftLauncher.exe' } else { '' }),
        $(if (${env:ProgramFiles(x86)}) { Join-Path ${env:ProgramFiles(x86)} 'Minecraft Launcher\MinecraftLauncher.exe' } else { '' }),
        $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Programs\Minecraft Launcher\MinecraftLauncher.exe' } else { '' }),
        'C:\XboxGames\Minecraft Launcher\Content\Minecraft.exe',
        'C:\XboxGames\Minecraft Launcher\MinecraftLauncher.exe',
        'D:\XboxGames\Minecraft Launcher\Content\Minecraft.exe'
    )
    if ($launcher) { $found = $true }

    try {
        $pkg = Get-AppxPackage -Name 'Microsoft.MinecraftUWP' -ErrorAction SilentlyContinue
        if (-not $pkg) { $pkg = Get-AppxPackage -Name 'Microsoft.4297127D64EC6' -ErrorAction SilentlyContinue }
        if ($pkg) { $found = $true }
    } catch {}

    if (-not $found) { return }
    # The launcher folder is not the game. Java lives in .minecraft; Bedrock lives in its own install.
    Add-IndexGame (New-Candidate -Name 'Minecraft' -Platform 'manual' -InstallDir $installDir -ExePath $exePath -ExeNames $gameExeNames -Tags @('sandbox') -Installed $true)
}

function Add-Roblox {
    # A Roblox folder alone is not enough: Roblox Studio and old logs live there too.
    $exe = Get-RobloxPlayerPath
    $installDir = ''
    if ($exe) { $installDir = Split-Path -Parent (Split-Path -Parent $exe) }
    else { $installDir = [string](Find-AppxPackageDir 'ROBLOXCORPORATION.ROBLOX') }
    if (-not $installDir -and @(Get-RobloxLaunchTargets $null).Count -eq 0) { return }
    Add-IndexGame (New-Candidate -Name 'Roblox' -Platform 'manual' -InstallDir $installDir -ExePath $exe -ExeNames @('RobloxPlayerBeta.exe', 'Windows10Universal.exe') -Tags @('sandbox') -Installed $true)
}

function Build-Index {
    $script:Index = New-Object System.Collections.ArrayList
    $playtimes = @{}
    try { $playtimes = Get-SteamPlaytimes } catch { $playtimes = @{} }
    try { Add-SteamGames $playtimes } catch {}
    try { Add-SteamOwnedGames $playtimes } catch {}
    try { Add-ForcedSteamTitles $playtimes } catch {}
    try { Add-EpicGames } catch {}
    try { Add-FortniteFallback } catch {}
    try { Add-LauncherAccountGames } catch {}
    try { Add-GogGames } catch {}
    try { Add-RiotGames } catch {}
    try { Add-XboxFolderGames } catch {}
    try { Add-FiveM } catch {}
    try { Add-Minecraft } catch {}
    try { Add-Roblox } catch {}
}

function Publish-Candidate {
    param($Candidate)
    $last = $null
    if ($Candidate.lastPlayedUnix) { $last = [int64]$Candidate.lastPlayedUnix }
    [ordered]@{
        name = [string]$Candidate.name
        platform = [string]$Candidate.platform
        appId = [string]$Candidate.appId
        installDir = [string]$Candidate.installDir
        exePath = [string]$Candidate.exePath
        exeNames = @(Convert-StringArray $Candidate.exeNames)
        launchUrl = [string]$Candidate.launchUrl
        cover = [string]$Candidate.cover
        playtimeMinutes = [int]$Candidate.playtimeMinutes
        lastPlayedUnix = $last
        tags = @(Convert-StringArray $Candidate.tags)
        installed = [bool]$Candidate.installed
        already = (Test-GameInLibrary $Candidate)
    }
}

function Get-ScanPayload {
    Build-Index
    $games = New-Object System.Collections.Generic.List[object]
    $counts = @{}
    foreach ($candidate in @($script:Index)) {
        $games.Add((Publish-Candidate $candidate))
        $platform = [string]$candidate.platform
        if (-not $counts.ContainsKey($platform)) { $counts[$platform] = 0 }
        $counts[$platform] = [int]$counts[$platform] + 1
    }
    $sorted = @($games | Sort-Object { $_.name })
    [ordered]@{
        counts = $counts
        games = $sorted
    }
}

function Find-IndexOwner {
    param([string]$Path)
    if (-not $Path) { return $null }
    $best = $null
    $bestLen = 0
    foreach ($candidate in @($script:Index)) {
        if ($candidate.installDir -and (Test-UnderDir $Path $candidate.installDir)) {
            $len = (Normalize-Dir $candidate.installDir).Length
            if ($len -gt $bestLen) { $best = $candidate; $bestLen = $len }
        }
    }
    return $best
}

function Find-SteamContext {
    param([string]$Path)
    if (-not $Path) { return $null }
    $norm = $Path.Replace('/', '\')
    $marker = '\steamapps\common\'
    $index = $norm.ToLowerInvariant().IndexOf($marker)
    if ($index -lt 0) { return $null }
    $after = $norm.Substring($index + $marker.Length)
    $folder = $after.Split('\')[0]
    if (-not $folder) { return $null }
    $steamapps = $norm.Substring(0, $index) + '\steamapps'
    if (-not (Test-Path -LiteralPath $steamapps)) { return $null }
    foreach ($manifest in @(Get-ChildItem -LiteralPath $steamapps -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue)) {
        try {
            $tree = Read-VdfFile $manifest.FullName
            $state = Get-VdfChild $tree 'AppState'
            if ($state -isnot [System.Collections.IDictionary]) { continue }
            if ([string]$state['installdir'] -eq $folder) {
                return [pscustomobject]@{
                    name = [string]$state['name']
                    appId = [string]$state['appid']
                    installDir = (Join-Path (Join-Path $steamapps 'common') $folder)
                }
            }
        } catch {}
    }
    return [pscustomobject]@{
        name = $folder
        appId = ''
        installDir = (Join-Path (Join-Path $steamapps 'common') $folder)
    }
}

function Get-ExeDescription {
    param([string]$Path)
    try {
        $info = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
        foreach ($value in @($info.FileDescription, $info.ProductName)) {
            if (-not $value) { continue }
            $text = $value.Trim()
            $lower = $text.ToLowerInvariant()
            if ($text.Length -lt 2) { continue }
            if ($lower -in @('game', 'application', 'unity', 'unreal', 'electron', 'setup', 'app', 'client')) { continue }
            return $text
        }
    } catch {}
    return [System.IO.Path]::GetFileNameWithoutExtension($Path)
}

function Get-SteamAppDetails {
    param([string]$AppId)
    if (-not $AppId) { return $null }
    if ($script:SteamApiCache.ContainsKey($AppId)) { return $script:SteamApiCache[$AppId] }
    $result = $null
    try {
        $url = "https://store.steampowered.com/api/appdetails?appids=$AppId"
        $response = Invoke-RestMethod -Uri $url -TimeoutSec 6
        $node = $response.$AppId
        if ($node -and $node.success -and $node.data.name) {
            $dev = ''
            if ($node.data.developers) { $dev = [string]@($node.data.developers)[0] }
            $result = [pscustomobject]@{
                name = [string]$node.data.name
                cover = $(if ($node.data.header_image) { [string]$node.data.header_image } else { (Get-SteamCoverUrl $AppId) })
                developer = $dev
            }
        }
    } catch { $result = $null }
    $script:SteamApiCache[$AppId] = $result
    return $result
}

function Search-Playlog {
    param([string]$Query)
    $query = $(if ($Query) { $Query.Trim() } else { '' })
    $foundMatches = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    if (-not $query) {
        return [ordered]@{ matches = @() }
    }

    function Add-Match {
        param($Candidate)
        if (-not $Candidate -or -not $Candidate.name) { return }
        $key = ([string]$Candidate.platform + '|' + [string]$Candidate.appId + '|' + (Normalize-GameName $Candidate.name))
        if ($seen.ContainsKey($key)) { return }
        $seen[$key] = $true
        [void]$foundMatches.Add((Publish-Candidate $Candidate))
    }

    $needle = Normalize-GameName $query
    foreach ($candidate in @($script:Index)) {
        $name = Normalize-GameName $candidate.name
        $idMatch = $candidate.appId -and ([string]$candidate.appId -eq $query)
        if ($idMatch -or ($needle -and $name.Contains($needle))) { Add-Match $candidate }
    }
    foreach ($entry in @($script:Catalog)) {
        $name = Normalize-GameName $entry.name
        $idMatch = $entry.appId -and ([string]$entry.appId -eq $query)
        if (-not $idMatch -and -not ($needle -and $name.Contains($needle))) { continue }
        $installed = $false
        $installDir = ''
        $exe = ''
        $minutes = 0
        $last = $null
        foreach ($candidate in @($script:Index)) {
            $sameId = $entry.appId -and $candidate.appId -eq [string]$entry.appId -and $candidate.platform -eq 'steam'
            $sameName = (Normalize-GameName $candidate.name) -eq $name
            if ($sameId -or $sameName) {
                $installed = $true
                $installDir = [string]$candidate.installDir
                $exe = [string]$candidate.exePath
                $minutes = [int]$candidate.playtimeMinutes
                $last = $candidate.lastPlayedUnix
                break
            }
        }
        $platform = $(if ($entry.platform) { [string]$entry.platform } else { 'steam' })
        Add-Match (New-Candidate -Name $entry.name -Platform $platform -AppId ([string]$entry.appId) -InstallDir $installDir -ExePath $exe -ExeNames $entry.exes -Tags $entry.tags -PlaytimeMinutes $minutes -LastPlayedUnix $last -Installed $installed -Cover $(if ($entry.appId) { Get-SteamCoverUrl ([string]$entry.appId) } else { '' }))
    }
    if ($query -match '^\d{3,8}$') {
        $info = Get-SteamAppDetails $query
        if ($info) {
            $installed = $false
            $installDir = ''
            $minutes = 0
            $last = $null
            foreach ($candidate in @($script:Index)) {
                if ($candidate.platform -eq 'steam' -and [string]$candidate.appId -eq $query) {
                    $installed = $true
                    $installDir = [string]$candidate.installDir
                    $minutes = [int]$candidate.playtimeMinutes
                    $last = $candidate.lastPlayedUnix
                    break
                }
            }
            Add-Match (New-Candidate -Name $info.name -Platform 'steam' -AppId $query -InstallDir $installDir -PlaytimeMinutes $minutes -LastPlayedUnix $last -Installed $installed -Cover $info.cover)
        }
    }
    return [ordered]@{ matches = $foundMatches }
}

function Identify-Executable {
    param([string]$Path)
    if (-not $Path) { return [ordered]@{ match = $null; matches = @() } }
    $resolved = Resolve-Shortcut $Path
    if (-not (Test-Path -LiteralPath $resolved)) {
        return [ordered]@{ match = $null; matches = @(); error = 'File not found' }
    }
    $exeName = [System.IO.Path]::GetFileName($resolved)
    if ((Test-MinecraftLauncherExe $exeName) -or (Test-MinecraftLauncherInstall $resolved)) {
        $owner = $null
        foreach ($candidate in @($script:Index)) {
            if ((Get-HostedGameKind $candidate) -eq 'minecraft') { $owner = $candidate; break }
        }
        if (-not $owner) {
            $install = Get-MinecraftGameInstallDir
            $owner = New-Candidate -Name 'Minecraft' -Platform 'manual' -InstallDir $install -ExeNames @('Minecraft.Windows.exe', 'Lunar Client.exe', 'Badlion Client.exe') -Tags @('sandbox') -Installed $true
        }
        $published = Publish-Candidate $owner
        $published.exePath = $(if ($owner.exePath -and -not (Test-MinecraftLauncherExe ([string]$owner.exePath)) -and -not (Test-MinecraftLauncherInstall ([string]$owner.exePath)) -and -not (Test-MinecraftHostedHelperExe ([string]$owner.exePath))) { [string]$owner.exePath } else { '' })
        $published.name = 'Minecraft'
        return [ordered]@{
            match = $published
            matches = @($published)
            path = $resolved
        }
    }
    $owner = Find-IndexOwner $resolved
    if ($owner -and (Get-HostedGameKind $owner) -eq 'roblox' -and -not (Test-RobloxPlayerExe $resolved)) { $owner = $null }
    if (-not $owner) {
        $steam = Find-SteamContext $resolved
        if ($steam) {
            $minutes = 0
            $last = $null
            foreach ($candidate in @($script:Index)) {
                if ($candidate.platform -eq 'steam' -and $candidate.appId -eq $steam.appId) {
                    $minutes = [int]$candidate.playtimeMinutes
                    $last = $candidate.lastPlayedUnix
                    break
                }
            }
            $owner = New-Candidate -Name $steam.name -Platform 'steam' -AppId $steam.appId -InstallDir $steam.installDir -ExePath $resolved -PlaytimeMinutes $minutes -LastPlayedUnix $last -Installed $true
        }
    }
    $found = New-Object System.Collections.Generic.List[object]
    if ($owner) {
        if (-not $owner.exePath) { $owner.exePath = $resolved }
        $found.Add((Publish-Candidate $owner))
    }
    $catalog = Find-CatalogByExe $exeName
    if ($catalog) {
        $found.Add((Publish-Candidate (New-Candidate -Name $catalog.name -Platform $(if ($catalog.platform) { [string]$catalog.platform } else { 'manual' }) -AppId ([string]$catalog.appId) -ExePath $resolved -InstallDir (Split-Path -Parent $resolved) -ExeNames @($exeName) -Tags $catalog.tags -Installed $true)))
    }
    $fallbackName = Get-ExeDescription $resolved
    $fallback = New-Candidate -Name $fallbackName -Platform 'manual' -ExePath $resolved -InstallDir (Split-Path -Parent $resolved) -ExeNames @($exeName) -Installed $true
    if ($found.Count -eq 0) { $found.Add((Publish-Candidate $fallback)) }
    return [ordered]@{
        match = $found[0]
        matches = $found
        path = $resolved
    }
}

function Resolve-Shortcut {
    param([string]$Path)
    if (-not $Path) { return '' }
    if ([System.IO.Path]::GetExtension($Path).ToLowerInvariant() -ne '.lnk') { return $Path }
    try {
        $shell = New-Object -ComObject WScript.Shell
        $link = $shell.CreateShortcut($Path)
        if ($link.TargetPath) { return [string]$link.TargetPath }
    } catch {}
    return $Path
}

function Get-PlaylogProcessTable {
    # Tracking used to ask WMI for every process command line every few seconds.
    # That opens protected game processes such as Rust and Easy Anti-Cheat.
    # The native snapshot lists names first, then caches path/start, and reads a
    # command line only for java/javaw.
    $script:PlaylogProcessScanError = $null
    try {
        if (-not $script:NativeReady) { Initialize-Native }
        return @([Playlog.ProcessScan]::Snapshot())
    } catch {
        $script:PlaylogProcessScanError = $_
    }
    try {
        if (-not $script:PlaylogWmiProcCache) { $script:PlaylogWmiProcCache = @{} }
        if (-not $script:PlaylogWmiJavaSeen) { $script:PlaylogWmiJavaSeen = @{} }
        $rows = New-Object System.Collections.Generic.List[object]
        $seen = @{}
        $basic = @(Get-CimInstance -ClassName Win32_Process -Property ProcessId, Name, ExecutablePath, CreationDate -ErrorAction Stop)
        foreach ($proc in $basic) {
            $cmd = ''
            $name = ''
            $processId = 0
            try { $name = [string]$proc.Name } catch { $name = '' }
            try { $processId = [int]$proc.ProcessId } catch { $processId = 0 }
            if ($processId -gt 0) { $seen[$processId] = $true }
            $java = $name -and ($name -ieq 'java.exe' -or $name -ieq 'javaw.exe')
            if ($java -and $processId -gt 0) {
                $cached = $null
                if ($script:PlaylogWmiProcCache.ContainsKey($processId)) { $cached = $script:PlaylogWmiProcCache[$processId] }
                $first = $null
                if ($script:PlaylogWmiJavaSeen.ContainsKey($processId)) { $first = $script:PlaylogWmiJavaSeen[$processId] }
                if (-not $first) {
                    $first = Get-Date
                    $script:PlaylogWmiJavaSeen[$processId] = $first
                }
                $age = 99
                try { $age = ((Get-Date) - [datetime]$first).TotalSeconds } catch { $age = 99 }
                if ($cached -and [string]$cached.Name -eq $name -and ([string]$cached.CommandLine -or $age -ge 20)) {
                    $cmd = [string]$cached.CommandLine
                } else {
                    try {
                        $javaProc = Get-CimInstance -ClassName Win32_Process -Filter ("ProcessId = " + $processId) -Property CommandLine -ErrorAction SilentlyContinue
                        if ($javaProc -and $javaProc.CommandLine) { $cmd = [string]$javaProc.CommandLine }
                    } catch { $cmd = '' }
                }
            }
            $row = [pscustomobject]@{
                ProcessId = $proc.ProcessId
                Name = $proc.Name
                ExecutablePath = $proc.ExecutablePath
                CreationDate = $proc.CreationDate
                CommandLine = $cmd
            }
            if ($processId -gt 0) { $script:PlaylogWmiProcCache[$processId] = $row }
            $rows.Add($row)
        }
        foreach ($cachedId in @($script:PlaylogWmiProcCache.Keys)) {
            if (-not $seen.ContainsKey($cachedId)) { $script:PlaylogWmiProcCache.Remove($cachedId) }
        }
        foreach ($cachedId in @($script:PlaylogWmiJavaSeen.Keys)) {
            if (-not $seen.ContainsKey($cachedId)) { $script:PlaylogWmiJavaSeen.Remove($cachedId) }
        }
        $script:PlaylogProcessScanError = $null
        return $rows.ToArray()
    } catch {
        $script:PlaylogProcessScanError = $_
        return @()
    }
}

function Test-PlaylogTrackPidsAlive {
    param([int[]]$Pids)
    if (-not $Pids -or @($Pids).Count -eq 0) { return $false }
    try {
        if (-not $script:NativeReady) { Initialize-Native }
        return [bool][Playlog.ProcessScan]::AllAlive([int[]]@($Pids))
    } catch {
        return $false
    }
}

function Get-RunningProcesses {
    try {
        @(Get-PlaylogProcessTable)
    } catch {
        @()
    }
}

function Get-ProcessSuggestions {
    $procs = @(Get-RunningProcesses)
    $foreground = 0
    try { $foreground = [int][Playlog.WinForeground]::Pid() } catch { $foreground = 0 }
    $ignored = @{}
    foreach ($name in @($script:Store.settings.ignored)) { if ($name) { $ignored[[string]$name] = $true } }
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($proc in $procs) {
        $path = [string]$proc.ExecutablePath
        $name = [string]$proc.Name
        if (-not $name) { continue }
        $lower = $name.ToLowerInvariant()
        if ($ignored.ContainsKey($lower)) { continue }
        if (Test-DeniedExe $name) { continue }
        if (Test-HostedLauncherExe $name) { continue }
        if ($path -and (Test-MinecraftLauncherInstall $path) -and $lower -notin @('javaw.exe', 'java.exe', 'minecraft.windows.exe')) { continue }
        $hostedName = ''
        if ($lower -in @('minecraft.windows.exe', 'lunar client.exe', 'badlion client.exe', 'feather client.exe')) { $hostedName = 'Minecraft' }
        elseif ($lower -in @('robloxplayerbeta.exe', 'windows10universal.exe') -and (Test-HostedGameProcess 'roblox' $null $proc)) { $hostedName = 'Roblox' }
        elseif (($lower -eq 'javaw.exe' -or $lower -eq 'java.exe') -and (Test-MinecraftJavaEvidence $proc)) { $hostedName = 'Minecraft' }
        if (-not $path -and -not $hostedName) { continue }
        $catalog = Find-CatalogByExe $name
        $owner = $(if ($path) { Find-IndexOwner $path } else { $null })
        $gameFolder = $(if ($path) { Test-GameFolderPath $path } else { $false })
        $noisy = $script:NoiseExes.ContainsKey($lower)
        $inWindows = $false
        if ($path -and $env:SystemRoot) {
            $inWindows = $path.StartsWith($env:SystemRoot, [System.StringComparison]::OrdinalIgnoreCase)
        }
        if ($noisy -and -not $catalog -and -not $owner -and -not $hostedName) { continue }
        if ($inWindows -and -not $catalog -and -not $hostedName) { continue }
        $size = 0
        try { if ($path) { $size = (New-Object System.IO.FileInfo $path).Length } } catch { $size = 0 }
        $isForeground = ([int]$proc.ProcessId -eq $foreground)
        $interesting = $catalog -or $owner -or $gameFolder -or $hostedName -or ($isForeground -and $size -gt 15MB -and -not $noisy)
        if (-not $interesting) { continue }
        if ($owner -and (Test-GameInLibrary $owner)) { continue }
        if ($hostedName) {
            $already = $false
            foreach ($game in @($script:Store.games)) {
                if ((Get-HostedGameKind $game) -and ((Get-HostedGameKind $game) -eq $(if ($hostedName -eq 'Minecraft') { 'minecraft' } else { 'roblox' }))) { $already = $true; break }
            }
            if ($already) { continue }
        }
        if (-not $owner -and $path) {
            $known = $false
            foreach ($game in @($script:Store.games)) {
                if ($game.exePath -and (Test-SamePath $game.exePath $path)) { $known = $true; break }
            }
            if ($known) { continue }
        }
        $candidate = $null
        if ($hostedName -eq 'Minecraft') {
            $candidate = New-Candidate -Name 'Minecraft' -Platform 'manual' -ExePath $(if ($lower -eq 'minecraft.windows.exe') { $path } else { '' }) -InstallDir $(if ($path) { Split-Path -Parent $path } else { '' }) -ExeNames @('Minecraft.Windows.exe', 'Lunar Client.exe', 'Badlion Client.exe') -Tags @('sandbox') -Installed $true
        } elseif ($hostedName -eq 'Roblox') {
            $candidate = New-Candidate -Name 'Roblox' -Platform 'manual' -ExePath $(if ($lower -eq 'robloxplayerbeta.exe') { $path } else { '' }) -InstallDir $(if ($path) { Split-Path -Parent $path } else { '' }) -ExeNames @('RobloxPlayerBeta.exe', 'Windows10Universal.exe') -Tags @('sandbox') -Installed $true
        } elseif ($owner) {
            if (-not $owner.exePath) { $owner.exePath = $path }
            $candidate = $owner
        } elseif ($catalog) {
            $candidate = New-Candidate -Name $catalog.name -Platform $(if ($catalog.platform) { [string]$catalog.platform } else { 'manual' }) -AppId ([string]$catalog.appId) -ExePath $path -InstallDir (Split-Path -Parent $path) -ExeNames @($name) -Tags $catalog.tags -Installed $true
        } else {
            $steam = Find-SteamContext $path
            if ($steam) {
                $candidate = New-Candidate -Name $steam.name -Platform 'steam' -AppId $steam.appId -InstallDir $steam.installDir -ExePath $path -Installed $true
            } else {
                $candidate = New-Candidate -Name (Get-ExeDescription $path) -Platform 'manual' -ExePath $path -InstallDir (Split-Path -Parent $path) -ExeNames @($name) -Installed $true
            }
        }
        $published = Publish-Candidate $candidate
        $published['exeName'] = $name
        $published['pid'] = [int]$proc.ProcessId
        $list.Add($published)
        if ($list.Count -ge 40) { break }
    }
    return [ordered]@{ processes = $list }
}

function Test-GameFolderPath {
    param([string]$Path)
    $lower = $Path.ToLowerInvariant()
    return $lower.Contains('\steamapps\common\') -or $lower.Contains('\epic games\') -or $lower.Contains('\gog games\') -or $lower.Contains('\gog galaxy\games\') -or $lower.Contains('\riot games\') -or $lower.Contains('\xboxgames\') -or $lower.Contains('\.minecraft\') -or $lower.Contains('\roblox\')
}

function Get-CoverFileExtension {
    param([string]$Url)
    if ($Url -match '\.png(\?|$)') { return '.png' }
    if ($Url -match '\.webp(\?|$)') { return '.webp' }
    if ($Url -match '\.gif(\?|$)') { return '.gif' }
    return '.jpg'
}

function Get-CoverImageExtensionFromFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $buf = New-Object byte[] 12
        $read = $stream.Read($buf, 0, 12)
    } finally { $stream.Close() }
    if ($read -ge 3 -and $buf[0] -eq 0xFF -and $buf[1] -eq 0xD8) { return '.jpg' }
    if ($read -ge 4 -and $buf[0] -eq 0x89 -and $buf[1] -eq 0x50 -and $buf[2] -eq 0x4E -and $buf[3] -eq 0x47) { return '.png' }
    if ($read -ge 3 -and $buf[0] -eq 0x47 -and $buf[1] -eq 0x49 -and $buf[2] -eq 0x46) { return '.gif' }
    if ($read -ge 12 -and $buf[0] -eq 0x52 -and $buf[1] -eq 0x49 -and $buf[2] -eq 0x46 -and $buf[3] -eq 0x46) { return '.webp' }
    return ''
}

function Move-CoverFileToDetectedExtension {
    param([string]$Path, [string]$Id)
    $actual = Get-CoverImageExtensionFromFile $Path
    if (-not $actual) { return $Path }
    $current = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
    if ($current -eq $actual) { return $Path }
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    $dest = Join-Path $dir ($Id + $actual)
    if ((Test-Path -LiteralPath $dest) -and ($dest -ne $Path)) {
        Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
    }
    Move-Item -LiteralPath $Path -Destination $dest -Force
    return $dest
}

function Test-CoverImageFile {
    param([string]$Path)
    if (-not $Path) { return $false }
    if (-not $script:CoverImageOkCache) { $script:CoverImageOkCache = @{} }
    # Cache hits only. A missing file used to be stored as false, then Save-RemoteCoverFile
    # downloaded the image and still saw the stale miss, deleted it, and reported failure.
    if ($script:CoverImageOkCache.ContainsKey($Path) -and $script:CoverImageOkCache[$Path]) { return $true }
    $ok = $false
    try { $ok = Test-CoverImageFileCore $Path } catch { $ok = $false }
    if ($ok) { $script:CoverImageOkCache[$Path] = $true }
    elseif ($script:CoverImageOkCache.ContainsKey($Path)) { $script:CoverImageOkCache.Remove($Path) }
    return $ok
}

function Test-CoverImageFileCore {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $item = Get-Item -LiteralPath $Path
    if ($item.Length -lt 800) { return $false }
    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $buf = New-Object byte[] 12
        $read = $stream.Read($buf, 0, 12)
    } finally { $stream.Close() }
    if ($read -ge 3 -and $buf[0] -eq 0xFF -and $buf[1] -eq 0xD8) { return $true }
    if ($read -ge 4 -and $buf[0] -eq 0x89 -and $buf[1] -eq 0x50 -and $buf[2] -eq 0x4E -and $buf[3] -eq 0x47) { return $true }
    if ($read -ge 3 -and $buf[0] -eq 0x47 -and $buf[1] -eq 0x49 -and $buf[2] -eq 0x46) { return $true }
    if ($read -ge 12 -and $buf[0] -eq 0x52 -and $buf[1] -eq 0x49 -and $buf[2] -eq 0x46 -and $buf[3] -eq 0x46) { return $true }
    return $false
}

function Save-RemoteCoverFile {
    param([string]$Url, [string]$Dest)
    if (Test-Path -LiteralPath $Dest) { Remove-Item -LiteralPath $Dest -Force -ErrorAction SilentlyContinue }
    try {
        Invoke-WebRequest -Uri $Url -OutFile $Dest -TimeoutSec 6 -UseBasicParsing | Out-Null
    } catch {
        if (Test-Path -LiteralPath $Dest) { Remove-Item -LiteralPath $Dest -Force -ErrorAction SilentlyContinue }
        return $false
    }
    if ($script:CoverImageOkCache) { $script:CoverImageOkCache.Remove($Dest) }
    if (Test-CoverImageFile $Dest) { return $true }
    if (Test-Path -LiteralPath $Dest) { Remove-Item -LiteralPath $Dest -Force -ErrorAction SilentlyContinue }
    return $false
}

function Cache-CoverFile {
    param([string]$Url, [string]$Id, [switch]$SkipLookup)
    if (-not $Url) { return '' }
    if ($Url.StartsWith('/covers/')) { return $Url }
    if ($Url -notmatch '^https?://') { return $Url }
    $dir = Join-Path $script:DataDir 'covers'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $urls = New-Object System.Collections.Generic.List[string]
    $urls.Add($Url)
    $appId = Get-SteamAppIdFromCoverUrl $Url
    if ($appId -and -not $SkipLookup) {
        $info = Get-SteamAppDetails $appId
        if ($info -and $info.cover) {
            $resolved = [string]$info.cover
            if ($resolved -and $resolved -ne $Url -and -not (Test-LegacySteamCoverUrl $resolved)) { $urls.Insert(0, $resolved) }
        }
        # Generic header.jpg 404s for some Steam tools (Source SDK Base 2007 / 218).
        # Keep trying hashed store art, the library portrait, and the wide capsule.
        foreach ($extra in @(
            (Get-SteamCoverUrl $appId),
            (Get-SteamPresenceUrl $appId),
            ("https://cdn.cloudflare.steamstatic.com/steam/apps/$appId/capsule_616x353.jpg"),
            ("https://shared.steamstatic.com/store_item_assets/steam/apps/$appId/header.jpg")
        )) {
            if ($extra -and -not $urls.Contains($extra)) { [void]$urls.Add($extra) }
        }
    } elseif ($appId -and $SkipLookup) {
        # Fast apply still falls back to one Steam portrait if the picked URL 404s.
        foreach ($extra in @((Get-SteamCoverUrl $appId), (Get-SteamPresenceUrl $appId))) {
            if ($extra -and -not $urls.Contains($extra)) { [void]$urls.Add($extra) }
        }
    }
    foreach ($candidate in $urls) {
        $ext = Get-CoverFileExtension $candidate
        $destName = ($Id + $ext)
        $dest = Join-Path $dir $destName
        if (Test-CoverImageFile $dest) {
            $fixed = Move-CoverFileToDetectedExtension $dest $Id
            return ('/covers/' + [System.IO.Path]::GetFileName($fixed))
        }
        if (Save-RemoteCoverFile $candidate $dest) {
            $fixed = Move-CoverFileToDetectedExtension $dest $Id
            if ($script:CoverImageOkCache) { $script:CoverImageOkCache.Remove($dest) }
            return ('/covers/' + [System.IO.Path]::GetFileName($fixed))
        }
    }
    # A dead Steam/CDN URL must not be stored as a "cover" — the UI then shows a blank tile.
    if (-not $SkipLookup -and (Test-CoverUrlReachable $Url)) { return $Url }
    return ''
}

function Import-LocalCover {
    param([string]$Source, [string]$Id)
    if (-not $Source -or -not (Test-Path -LiteralPath $Source)) { return '' }
    $ext = [System.IO.Path]::GetExtension($Source).ToLowerInvariant()
    if ($ext -notin @('.png', '.jpg', '.jpeg', '.webp', '.gif')) { throw 'Choose a png, jpg, webp, or gif image.' }
    if ($ext -eq '.jpeg') { $ext = '.jpg' }
    $dir = Join-Path $script:DataDir 'covers'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $destName = (New-PlaylogId 'c') + $ext
    Copy-Item -LiteralPath $Source -Destination (Join-Path $dir $destName)
    return "/covers/$destName"
}

function New-GameFromCandidate {
    param($Item, [string]$Status, [switch]$KeepRemoteCover)
    $name = $(if ($Item.name) { [string]$Item.name.Trim() } else { '' })
    if (-not $name) { throw 'A game needs a name.' }
    if ($name.Length -gt 140) { $name = $name.Substring(0, 140) }
    if (Test-MinecraftLauncherTitle $name) { $name = 'Minecraft' }
    try {
        if ($Item.exePath -and ((Test-MinecraftLauncherExe ([string]$Item.exePath)) -or (Test-MinecraftLauncherInstall ([string]$Item.exePath)))) {
            $Item.exePath = ''
            if (-not $Item.installDir -or (Test-MinecraftLauncherInstall ([string]$Item.installDir))) {
                $Item.installDir = Get-MinecraftGameInstallDir
            }
            if (-not $Item.exeNames -or @(Convert-StringArray $Item.exeNames).Count -eq 0 -or (@(Convert-StringArray $Item.exeNames) | Where-Object { Test-MinecraftLauncherExe $_ })) {
                $Item.exeNames = @('Minecraft.Windows.exe', 'Lunar Client.exe', 'Badlion Client.exe')
            }
        }
    } catch {}
    $platform = $(if ($Item.platform) { [string]$Item.platform } else { 'manual' })
    $allowed = @('steam', 'epic', 'gog', 'riot', 'xbox', 'battlenet', 'ubisoft', 'ea', 'manual')
    if ($allowed -notcontains $platform) { $platform = 'manual' }
    $owned = $true
    if ($null -ne $Item.installed) { $owned = [bool]$Item.installed }
    $candidate = New-Candidate -Name $name -Platform $platform -AppId ([string]$Item.appId) -InstallDir ([string]$Item.installDir) -ExePath ([string]$Item.exePath) -ExeNames $Item.exeNames -LaunchUrl ([string]$Item.launchUrl) -Cover ([string]$Item.cover) -Tags $Item.tags -PlaytimeMinutes 0 -Installed $owned
    if ($Item.playtimeMinutes) { $candidate.playtimeMinutes = [int]$Item.playtimeMinutes }
    $candidate = Resolve-CandidateExe $candidate
    $probe = [pscustomobject]@{
        name = $name
        platform = $platform
        appId = [string]$candidate.appId
        exePath = [string]$candidate.exePath
        exeNames = @(Convert-StringArray $candidate.exeNames)
        installDir = [string]$candidate.installDir
        launchUrl = [string]$candidate.launchUrl
        installed = [bool]$candidate.installed
    }
    $existing = Find-GameInLibrary $probe
    if ($existing) {
        # Restart/scan/manual add must merge into the row already in the library.
        Merge-IncomingGameOntoExisting $existing $probe | Out-Null
        return $existing
    }
    $id = New-PlaylogId 'g'
    $cover = ''
    $remote = [string]$candidate.cover
    $cover = Cache-CoverFile $remote $id
    if ((-not $cover) -and $KeepRemoteCover -and $remote -match '^https://' -and (Test-CoverUrlReachable $remote)) {
        # Prefer a local cache, but keep a live remote image when the download itself failed.
        $cover = $remote
    }
    if (-not $Status) {
        $hasTarget = $candidate.exePath -or $candidate.installDir -or $Item.installed
        if (-not $owned) { $Status = 'wishlist' }
        elseif (-not $hasTarget -and -not $candidate.exePath) { $Status = 'wishlist' }
        elseif ([int]$candidate.playtimeMinutes -gt 0) { $Status = 'playing' }
        else { $Status = 'backlog' }
    }
    $game = [pscustomobject]@{
        id = $id
        name = $name
        platform = $platform
        appId = [string]$candidate.appId
        exePath = [string]$candidate.exePath
        exeNames = @(Convert-StringArray $candidate.exeNames)
        installDir = [string]$candidate.installDir
        launchUrl = [string]$candidate.launchUrl
        cover = $cover
        hasCover = [bool]($cover -and (([string]$cover).StartsWith('/covers/') -or ([string]$cover).StartsWith('https://')))
        coverSkip = $false
        status = $Status
        rating = 0
        notes = ''
        tags = @(Convert-StringArray $candidate.tags)
        favorite = $false
        hidden = $false
        installed = [bool]$candidate.installed
        playtimeSeconds = 0
        lastPlayed = $null
        addedAt = (Get-Date).ToString('o')
        goalHours = $null
    }
    if ($Item.goalHours) { $game.goalHours = [double]$Item.goalHours }
    if ($platform -eq 'steam' -and $candidate.appId -and [int]$candidate.playtimeMinutes -gt 0) {
        Set-NoteProperty $game 'steamPlaytimeSeconds' ([int]$candidate.playtimeMinutes * 60)
    }
    [void](Add-LibraryGame $game)
    # Seed launcher hours as the baseline as soon as the game enters the library.
    if ([int]$candidate.playtimeMinutes -gt 0) {
        $started = Get-Date
        if ($Item.lastPlayedUnix) {
            try { $started = [DateTimeOffset]::FromUnixTimeSeconds([int64]$Item.lastPlayedUnix).LocalDateTime } catch { $started = Get-Date }
        }
        Add-PlaySession -GameId $id -Seconds ([int]$candidate.playtimeMinutes * 60) -Source 'import' -StartedAt $started -EndedAt $started | Out-Null
    }
    if ($Item.initialMinutes -and [int]$Item.initialMinutes -gt 0) {
        $minutes = [Math]::Min(600000, [int]$Item.initialMinutes)
        $started = (Get-Date).AddMinutes(-$minutes)
        Add-PlaySession -GameId $id -Seconds ($minutes * 60) -Source 'manual' -StartedAt $started -EndedAt (Get-Date) | Out-Null
    }
    return $game
}

function Show-PickDialog {
    param([string]$Mode, [string]$Filter, [string]$Title)
    $out = Join-Path $env:TEMP ('playlog-dialog-' + [guid]::NewGuid().ToString('N') + '.txt')
    $dialog = Join-Path $script:Root 'src\dialog.ps1'
    $argList = @(
        '-NoProfile', '-STA', '-File', $dialog,
        '-Mode', $Mode,
        '-Filter', $Filter,
        '-Title', $Title,
        '-OutFile', $out
    )
    $proc = Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $argList -PassThru -Wait
    $path = ''
    if (Test-Path -LiteralPath $out) {
        $utf8 = New-Object System.Text.UTF8Encoding $false
        $path = [System.IO.File]::ReadAllText($out, $utf8).Trim()
        Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue
    }
    if ($Mode -eq 'file' -and $path) { $path = Resolve-Shortcut $path }
    return $path
}

function Repair-InstallDir {
    param([string]$Value)
    if (-not $Value) { return '' }
    if (Test-Path -LiteralPath $Value) {
        try { return [System.IO.Path]::GetFullPath($Value).TrimEnd('\') } catch { return $Value }
    }
    $parts = [regex]::Split($Value, '\s+(?=[A-Za-z]:\\)')
    foreach ($part in $parts) {
        $part = $part.Trim()
        if ($part -and (Test-Path -LiteralPath $part)) {
            try { return [System.IO.Path]::GetFullPath($part).TrimEnd('\') } catch { return $part }
        }
    }
    return $Value
}

function Repair-Library {
    param([int]$Offset = 0, [int]$Limit = 0)
    $changed = $false
    try {
        if (Repair-MinecraftDungeonsSplit) { $changed = $true }
    } catch {}
    try {
        if (Repair-MinecraftLauncherRows) { $changed = $true }
    } catch {}
    $games = @($script:Store.games)
    $start = [Math]::Max(0, $Offset)
    $end = $games.Count
    if ($Limit -gt 0) { $end = [Math]::Min($games.Count, $start + $Limit) }
    for ($i = $start; $i -lt $end; $i++) {
        $game = $games[$i]
        if ($game.exePath -and (Test-Path -LiteralPath ([string]$game.exePath) -PathType Container)) {
            if (-not $game.installDir) { $game.installDir = [string]$game.exePath }
            $game.exePath = ''
            $changed = $true
        }
        $dir = Repair-InstallDir ([string]$game.installDir)
        if ($dir -ne [string]$game.installDir) {
            $game.installDir = $dir
            $changed = $true
        }
        $game.tags = @(Convert-StringArray $game.tags)
        $game.exeNames = @(Convert-StringArray $game.exeNames)
        try {
            if (Sync-GameCoverFlags $game) { $changed = $true }
        } catch {}
        if ($game.exePath -and (Get-HostedGameKind $game) -and (Test-HostedLauncherExe ([System.IO.Path]::GetFileName([string]$game.exePath)))) {
            $game.exePath = ''
            $changed = $true
        }
        if ((Get-HostedGameKind $game) -eq 'roblox') {
            if (Repair-RobloxTarget $game) { $changed = $true }
            continue
        }
        $needsExe = -not $game.exePath -or -not (Test-Path -LiteralPath ([string]$game.exePath))
        if ($needsExe -and $game.installDir -and (Test-Path -LiteralPath ([string]$game.installDir))) {
            $candidate = New-Candidate -Name ([string]$game.name) -Platform ([string]$game.platform) -AppId ([string]$game.appId) -InstallDir ([string]$game.installDir) -ExeNames $game.exeNames -Tags $game.tags -Installed $true
            Resolve-CandidateExe $candidate | Out-Null
            if ($candidate.exePath -and -not ((Get-HostedGameKind $game) -and (Test-HostedLauncherExe ([System.IO.Path]::GetFileName([string]$candidate.exePath))))) {
                $game.exePath = [string]$candidate.exePath
                $game.exeNames = @(Convert-StringArray $candidate.exeNames)
                $changed = $true
            }
        }
    }
    $done = ($Limit -le 0) -or ($end -ge $games.Count)
    if ($done) {
        try {
            $repair = Repair-LibraryDuplicates
            if ($repair -and [int]$repair.removed -gt 0) { $changed = $true }
        } catch {}
    }
    if ($changed) { Save-Store }
    return $done
}

function Import-AccountGames {
    $added = 0
    foreach ($candidate in @($script:Index)) {
        if (-not $candidate -or -not $candidate.name) { continue }
        # Auto-add every detected launcher title (installed + owned), not only uninstalled Steam / EA / Ubisoft.
        if (Test-Dismissed $candidate) { continue }
        $existing = Find-GameInLibrary $candidate
        try { $candidate | Add-Member -NotePropertyName fromScan -NotePropertyValue $true -Force } catch {}
        $status = ''
        if (-not [bool]$candidate.installed) { $status = 'wishlist' }
        elseif ([int]$candidate.playtimeMinutes -gt 0) { $status = 'playing' }
        else { $status = 'backlog' }
        New-GameFromCandidate $candidate $status -KeepRemoteCover | Out-Null
        if (-not $existing) { $added++ }
    }
    $swept = 0
    try {
        $repair = Repair-LibraryDuplicates
        if ($repair) { $swept = [int]$repair.removed }
    } catch { $swept = 0 }
    if ($added -gt 0 -or $swept -gt 0) { Save-Store }
    return $added
}

function Add-MissingInstalledGames {
    # Rescan launchers and add installed titles that are not in the library yet.
    # Same create path as a manual scan import. Owned-but-not-installed titles stay out.
    # Games the user removed stay dismissed, matching /api/import.
    Build-Index
    $added = 0
    foreach ($candidate in @($script:Index)) {
        if (-not $candidate -or -not $candidate.name) { continue }
        if (-not [bool]$candidate.installed) { continue }
        if (Test-Dismissed $candidate) { continue }
        if (Find-GameInLibrary $candidate) { continue }
        try { $candidate | Add-Member -NotePropertyName fromScan -NotePropertyValue $true -Force } catch {}
        New-GameFromCandidate $candidate '' | Out-Null
        if (Find-GameInLibrary $candidate) { $added++ }
    }
    return $added
}

function Link-InstalledGames {
    $changed = $false
    foreach ($game in @($script:Store.games)) {
        $match = $null
        foreach ($candidate in @($script:Index)) {
            $samePlatform = [string]$candidate.platform -eq [string]$game.platform
            $sameId = $game.appId -and [string]$candidate.appId -eq [string]$game.appId -and $samePlatform
            $sameName = $samePlatform -and [string]$candidate.name -eq [string]$game.name
            $sameHosted = $false
            try {
                $gameHost = Get-HostedGameKind $game
                $candHost = Get-HostedGameKind $candidate
                if ($gameHost -and $candHost -and $gameHost -eq $candHost) { $sameHosted = $true }
            } catch { $sameHosted = $false }
            $sameLaunch = $false
            try {
                if ($game.launchUrl -and $candidate.launchUrl -and ([string]$game.launchUrl -ieq [string]$candidate.launchUrl)) {
                    $sameLaunch = $true
                }
            } catch { $sameLaunch = $false }
            if ($sameId -or $sameName -or $sameLaunch -or $sameHosted) { $match = $candidate; break }
        }
        if ($match) {
            if ($match.installDir -and [string]$match.installDir -ne [string]$game.installDir) {
                $game.installDir = [string]$match.installDir
                $changed = $true
            }
            if ($match.appId -and (-not $game.appId -or [string]$game.appId -ne [string]$match.appId)) {
                Set-GameField $game 'appId' ([string]$match.appId)
                $changed = $true
            }
            if ($match.launchUrl -and (-not $game.launchUrl -or [string]$game.launchUrl -ne [string]$match.launchUrl)) {
                Set-GameField $game 'launchUrl' ([string]$match.launchUrl)
                $changed = $true
            }
            if ($match.exeNames -and (@($game.exeNames).Count -eq 0)) {
                $game.exeNames = @(Convert-StringArray $match.exeNames)
                $changed = $true
            }
            $hosted = Get-HostedGameKind $game
            if ($hosted -and $match.exeNames) {
                $merged = New-Object System.Collections.Generic.List[string]
                foreach ($exeName in @(Convert-StringArray $game.exeNames) + @(Convert-StringArray $match.exeNames)) {
                    if (-not $exeName -or (Test-HostedLauncherExe $exeName)) { continue }
                    if (-not $merged.Contains($exeName)) { [void]$merged.Add($exeName) }
                }
                $nextNames = @($merged)
                $prevNames = @(Convert-StringArray $game.exeNames)
                if (($nextNames -join '|') -ne ($prevNames -join '|')) {
                    $game.exeNames = $nextNames
                    $changed = $true
                }
            }
            if ($hosted -and $game.exePath -and (Test-HostedLauncherExe ([System.IO.Path]::GetFileName([string]$game.exePath)))) {
                $game.exePath = $(if ($match.exePath -and -not (Test-HostedLauncherExe ([System.IO.Path]::GetFileName([string]$match.exePath)))) { [string]$match.exePath } else { '' })
                $changed = $true
            }
            if ($match.cover -and -not $game.cover) {
                $game.cover = [string]$match.cover
                $changed = $true
            }
        }
        $catalog = Find-CatalogEntry ([string]$game.name) ([string]$game.appId)
        $tagBlob = @($game.tags) -join ' '
        if ($catalog -and (@($game.tags).Count -eq 0 -or $tagBlob.Length -gt 40)) {
            $game.tags = @(Convert-StringArray $catalog.tags)
            $changed = $true
        }
        if ($game.exePath -and (Test-DeniedExe ([System.IO.Path]::GetFileName([string]$game.exePath)))) {
            $game.exePath = ''
        }
        if ($game.exePath -and (Get-HostedGameKind $game) -and (Test-HostedLauncherExe ([System.IO.Path]::GetFileName([string]$game.exePath)))) {
            $game.exePath = ''
            $changed = $true
        }
        if ((Get-HostedGameKind $game) -eq 'roblox') {
            if (Repair-RobloxTarget $game) { $changed = $true }
            continue
        }
        $needsExe = -not $game.exePath -or -not (Test-Path -LiteralPath ([string]$game.exePath))
        if ($needsExe -and $game.installDir -and (Test-Path -LiteralPath ([string]$game.installDir))) {
            $candidate = New-Candidate -Name ([string]$game.name) -Platform ([string]$game.platform) -AppId ([string]$game.appId) -InstallDir ([string]$game.installDir) -Tags $game.tags -Installed $true
            if ($match -and $match.exeNames) { $candidate.exeNames = @(Convert-StringArray $match.exeNames) }
            Resolve-CandidateExe $candidate | Out-Null
            if ($candidate.exePath -and [string]$candidate.exePath -ne [string]$game.exePath) {
                $resolvedName = [System.IO.Path]::GetFileName([string]$candidate.exePath)
                if ((Get-HostedGameKind $game) -and (Test-HostedLauncherExe $resolvedName)) {
                    $candidate.exePath = ''
                } else {
                    $game.exePath = [string]$candidate.exePath
                    $game.exeNames = @(Convert-StringArray $candidate.exeNames)
                    $changed = $true
                }
            }
        }
    }
    if ($changed) { Save-Store }
}
