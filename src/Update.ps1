$script:PlaylogReleaseUrl = 'https://api.github.com/repos/FieryPig22YT/PlayLog/releases/latest'
$script:PlaylogVersionUrl = 'https://raw.githubusercontent.com/FieryPig22YT/PlayLog/main/version.json'
$script:PlaylogMainArchiveUrl = 'https://github.com/FieryPig22YT/PlayLog/archive/refs/heads/main.zip'

function Get-PlaylogReleaseNotes {
    param([string]$Body)
    $notes = New-Object System.Collections.Generic.List[string]
    foreach ($line in @(([string]$Body) -split "`r?`n")) {
        $clean = $line.Trim().TrimStart('#').Trim()
        if ($clean.StartsWith('- ')) { $clean = $clean.Substring(2).Trim() }
        if ($clean) { $notes.Add($clean) }
    }
    return $notes
}

function Convert-PlaylogVersion {
    param([string]$Text)
    $parts = New-Object System.Collections.Generic.List[int]
    foreach ($piece in @(([string]$Text) -split '\.')) {
        if ($piece -eq '') { return $null }
        $number = 0
        if (-not [int]::TryParse($piece, [ref]$number)) { return $null }
        $parts.Add($number)
    }
    if ($parts.Count -eq 0) { return $null }
    return $parts
}

function Normalize-PlaylogVersionText {
    param([string]$Text)
    $value = ([string]$Text).Trim()
    if ($value.StartsWith('v') -and $value.Length -gt 1 -and [char]::IsDigit($value[1])) {
        $value = $value.Substring(1).Trim()
    }
    return $value
}

function Test-PlaylogNewer {
    param([string]$Latest, [string]$Current)
    $Latest = Normalize-PlaylogVersionText $Latest
    $Current = Normalize-PlaylogVersionText $Current
    if (-not $Latest -or $Latest -eq $Current) { return $false }
    $next = Convert-PlaylogVersion $Latest
    $have = Convert-PlaylogVersion $Current
    if (-not $next -or -not $have) { return $true }
    $count = [Math]::Max($next.Count, $have.Count)
    for ($i = 0; $i -lt $count; $i++) {
        $left = 0
        $right = 0
        if ($i -lt $next.Count) { $left = $next[$i] }
        if ($i -lt $have.Count) { $right = $have[$i] }
        if ($left -gt $right) { return $true }
        if ($left -lt $right) { return $false }
    }
    return $false
}

function Get-PlaylogReleaseArchive {
    param([string]$Tag)
    $Tag = Normalize-PlaylogVersionText $Tag
    if (-not $Tag) { return $script:PlaylogMainArchiveUrl }
    return 'https://github.com/FieryPig22YT/PlayLog/archive/refs/tags/' + [Uri]::EscapeDataString($Tag) + '.zip'
}

function Get-PlaylogReleaseAssetUrl {
    param([string]$Tag, [string]$Name)
    $Tag = Normalize-PlaylogVersionText $Tag
    if (-not $Tag -or -not $Name) { return '' }
    return 'https://github.com/FieryPig22YT/PlayLog/releases/download/' + [Uri]::EscapeDataString($Tag) + '/' + $Name
}

function Test-PlaylogPeFile {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        $item = Get-Item -LiteralPath $Path
        if ($item.Length -lt 1024) { return $false }
        $fs = [System.IO.File]::OpenRead($Path)
        try {
            $b0 = $fs.ReadByte()
            $b1 = $fs.ReadByte()
            return ($b0 -eq 0x4D -and $b1 -eq 0x5A)
        } finally {
            $fs.Close()
        }
    } catch {
        return $false
    }
}

function Get-PlaylogExeFileVersion {
    param([string]$Path)
    if (-not (Test-PlaylogPeFile $Path)) { return $null }
    try {
        $info = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
        $text = [string]$info.FileVersion
        if (-not $text) { $text = [string]$info.ProductVersion }
        if (-not $text) { return $null }
        return (Normalize-PlaylogVersionText $text)
    } catch {
        return $null
    }
}

function Test-PlaylogHostLooksCurrent {
    param([string]$Path, [string]$Wanted)
    if (-not (Test-PlaylogPeFile $Path)) { return $false }
    $have = Get-PlaylogExeFileVersion $Path
    if ($have -and $Wanted -and -not (Test-PlaylogNewer $Wanted $have)) {
        # have is equal or newer than wanted
        return $true
    }
    # FileVersion can be missing on some copies; a current host contains /api/ready.
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        $utf16 = [System.Text.Encoding]::Unicode.GetString($bytes)
        if ($utf16.Contains('/api/ready')) { return $true }
    } catch {}
    return $false
}

function Save-PlaylogHttpFile {
    param([string]$Url, [string]$Path, [int]$TimeoutMs = 20000)
    if (-not $Url -or -not $Path) { return $false }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    $request = [System.Net.HttpWebRequest]::Create($Url)
    $request.UserAgent = 'Playlog'
    $request.AllowAutoRedirect = $true
    $request.Timeout = $TimeoutMs
    $request.ReadWriteTimeout = 120000
    try { $request.Proxy = $null } catch {}
    $response = $null
    try {
        $response = $request.GetResponse()
        $input = $response.GetResponseStream()
        $output = [System.IO.File]::Create($Path)
        try { $input.CopyTo($output) } finally { $output.Close(); $input.Close() }
        return $true
    } catch {
        try { if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force } } catch {}
        return $false
    } finally {
        if ($response) { $response.Close() }
    }
}

function Find-PlaylogUpdateRoot {
    param([string]$Unpack)
    if (-not $Unpack -or -not (Test-Path -LiteralPath $Unpack)) { return $null }
    $direct = Join-Path $Unpack 'Start-Playlog.ps1'
    if (Test-Path -LiteralPath $direct) { return (Get-Item -LiteralPath $Unpack) }
    foreach ($dir in @(Get-ChildItem -LiteralPath $Unpack -Directory -ErrorAction SilentlyContinue)) {
        if (Test-Path -LiteralPath (Join-Path $dir.FullName 'Start-Playlog.ps1')) { return $dir }
        foreach ($child in @(Get-ChildItem -LiteralPath $dir.FullName -Directory -ErrorAction SilentlyContinue)) {
            if (Test-Path -LiteralPath (Join-Path $child.FullName 'Start-Playlog.ps1')) { return $child }
        }
    }
    return $null
}

function Install-PlaylogReleaseHost {
    param([string]$Root, [string]$Tag)
    if (-not $Root -or -not $Tag) { return $false }
    $assetUrl = Get-PlaylogReleaseAssetUrl -Tag $Tag -Name 'Playlog.exe'
    if (-not $assetUrl) { return $false }
    $tmp = Join-Path $env:TEMP 'playlog-release-Playlog.exe'
    if (-not (Save-PlaylogHttpFile -Url $assetUrl -Path $tmp -TimeoutMs 30000)) { return $false }
    if (-not (Test-PlaylogPeFile $tmp)) { return $false }
    Copy-Item -LiteralPath $tmp -Destination (Join-Path $Root 'Playlog.exe') -Force
    return $true
}

function Get-PlaylogLocalVersion {
    $path = Join-Path $script:Root 'version.json'
    if (-not (Test-Path -LiteralPath $path)) { return '0.0.0' }
    try {
        $manifest = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($manifest.version) { return (Normalize-PlaylogVersionText ([string]$manifest.version)) }
    } catch {}
    return '0.0.0'
}

function Read-PlaylogHttpText {
    param([string]$Url, [int]$TimeoutMs = 5000, [string]$Accept = '')
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
    $request = [System.Net.HttpWebRequest]::Create($Url)
    $request.UserAgent = 'Playlog'
    if ($Accept) { $request.Accept = $Accept }
    $request.Timeout = $TimeoutMs
    $request.ReadWriteTimeout = $TimeoutMs
    try { $request.Proxy = $null } catch {}
    $response = $request.GetResponse()
    try {
        $reader = New-Object System.IO.StreamReader($response.GetResponseStream())
        $text = $reader.ReadToEnd()
        $reader.Close()
        return $text
    } finally {
        $response.Close()
    }
}

function Get-PlaylogRemoteManifest {
    $releaseText = $null
    try {
        $releaseText = Read-PlaylogHttpText -Url $script:PlaylogReleaseUrl -TimeoutMs 5000 -Accept 'application/vnd.github+json'
    } catch {}
    if ($releaseText) {
        $release = $releaseText | ConvertFrom-Json
        $tag = ''
        if ($release.tag_name) { $tag = Normalize-PlaylogVersionText ([string]$release.tag_name) }
        $title = $tag
        if (-not $title -and $release.name) { $title = Normalize-PlaylogVersionText ([string]$release.name) }
        if (-not $tag) { $tag = $title }
        if ($title) {
            return [pscustomobject]@{
                version = $title
                tag = $tag
                notes = (Get-PlaylogReleaseNotes ([string]$release.body))
                source = 'release'
            }
        }
    }

    $rawText = Read-PlaylogHttpText -Url $script:PlaylogVersionUrl -TimeoutMs 5000
    if (-not $rawText) { return $null }
    $manifest = $rawText | ConvertFrom-Json
    $version = ''
    if ($manifest.version) { $version = Normalize-PlaylogVersionText ([string]$manifest.version) }
    if (-not $version) { return $null }
    $notes = New-Object System.Collections.Generic.List[string]
    foreach ($line in @($manifest.notes)) {
        if ($line) { $notes.Add(([string]$line).Trim()) }
    }
    return [pscustomobject]@{
        version = $version
        tag = $version
        notes = $notes
        source = 'raw'
    }
}

function Get-PlaylogLocalNotes {
    $notes = New-Object System.Collections.Generic.List[string]
    $path = Join-Path $script:Root 'version.json'
    if (-not (Test-Path -LiteralPath $path)) { return $notes }
    try {
        $manifest = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($line in @($manifest.notes)) {
            if ($line) { $notes.Add(([string]$line).Trim()) }
        }
    } catch {}
    return $notes
}

function Get-PlaylogUpdateInfo {
    $current = Get-PlaylogLocalVersion
    $latest = $current
    $notes = New-Object System.Collections.Generic.List[string]
    $available = $false
    $tag = ''
    try {
        $remote = Get-PlaylogRemoteManifest
        if ($remote -and $remote.version) {
            $latest = [string]$remote.version
            $notes = $remote.notes
            if ($remote.tag) { $tag = [string]$remote.tag }
            $available = Test-PlaylogNewer $latest $current
        }
    } catch {}
    return [pscustomobject]@{
        current = $current
        latest = $latest
        available = $available
        notes = $notes
        changes = (Get-PlaylogLocalNotes)
        tag = $tag
    }
}

function Start-PlaylogSelfUpdate {
    $info = Get-PlaylogUpdateInfo
    if (-not $info.available) { throw 'Playlog is already up to date.' }
    $zip = Join-Path $env:TEMP 'playlog-update.zip'
    $unpack = Join-Path $env:TEMP 'playlog-update-unpack'
    if (Test-Path -LiteralPath $unpack) { Remove-Item -LiteralPath $unpack -Recurse -Force }
    $assetTag = [string]$info.tag
    if (-not $assetTag) { $assetTag = [string]$info.latest }
    $assetTag = Normalize-PlaylogVersionText $assetTag
    $usedWindowsZip = $false
    if ($assetTag) {
        $windowsZipUrl = Get-PlaylogReleaseAssetUrl -Tag $assetTag -Name 'Playlog-windows.zip'
        if (Save-PlaylogHttpFile -Url $windowsZipUrl -Path $zip -TimeoutMs 30000) {
            try {
                Expand-Archive -LiteralPath $zip -DestinationPath $unpack -Force
                $probe = Find-PlaylogUpdateRoot $unpack
                if ($probe -and (Test-Path -LiteralPath (Join-Path $probe.FullName 'Playlog.exe'))) {
                    $usedWindowsZip = $true
                }
            } catch {
                $usedWindowsZip = $false
            }
        }
    }
    if (-not $usedWindowsZip) {
        if (Test-Path -LiteralPath $unpack) { Remove-Item -LiteralPath $unpack -Recurse -Force }
        if (-not (Save-PlaylogHttpFile -Url (Get-PlaylogReleaseArchive $info.tag) -Path $zip -TimeoutMs 30000)) {
            throw 'Playlog could not download the update.'
        }
        Expand-Archive -LiteralPath $zip -DestinationPath $unpack -Force
    }
    $source = Find-PlaylogUpdateRoot $unpack
    if (-not $source) { throw 'The update download was empty.' }
    # Always overlay the Windows-built host from the GitHub Release when that asset exists.
    $hostOk = $false
    if ($assetTag) { $hostOk = Install-PlaylogReleaseHost -Root $source.FullName -Tag $assetTag }
    $exePath = Join-Path $source.FullName 'Playlog.exe'
    if (-not $hostOk) { $hostOk = Test-PlaylogHostLooksCurrent -Path $exePath -Wanted $assetTag }
    if (-not $hostOk) {
        throw 'This update is missing the Windows Playlog.exe host. Download Playlog.exe from the GitHub Release and try again.'
    }
    $stampPath = Join-Path $env:TEMP 'playlog-update-release.json'
    @{
        version = [string]$info.latest
        notes = @($info.notes)
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $stampPath -Encoding UTF8
    $runner = Join-Path $env:TEMP 'playlog-apply-update.ps1'
    Copy-Item -LiteralPath (Join-Path (Join-Path $script:Root 'src') 'Apply-Update.ps1') -Destination $runner -Force
    $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$runner`" -Source `"$($source.FullName)`" -Dest `"$script:Root`""
    Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList $arg -WindowStyle Hidden | Out-Null
    $script:StopServer = $true
    return @{ ok = $true; version = [string]$info.latest }
}

function Convert-PlaylogUpdateCache {
    param($Row)
    $current = Get-PlaylogLocalVersion
    $latest = $current
    $available = $false
    $tag = ''
    $notes = @()
    $ok = $false
    $errorText = ''
    if ($Row) {
        if ($Row.latest) { $latest = Normalize-PlaylogVersionText ([string]$Row.latest) }
        # Always prefer live local version over a stale cached "current".
        $current = Get-PlaylogLocalVersion
        try { $ok = [bool]$Row.ok } catch { $ok = $false }
        if ($Row.tag) { $tag = Normalize-PlaylogVersionText ([string]$Row.tag) }
        if ($Row.error) { $errorText = [string]$Row.error }
        foreach ($line in @($Row.notes)) {
            if ($line) { $notes += [string]$line }
        }
        if ($ok -and $latest) {
            $available = Test-PlaylogNewer $latest $current
        }
    }
    return [pscustomobject]@{
        current = $current
        latest = $latest
        available = $available
        notes = $notes
        changes = (Get-PlaylogLocalNotes)
        tag = $tag
        checking = $false
        ok = $ok
        error = $errorText
    }
}

function Start-PlaylogUpdateLookup {
    param([string]$Current)
    if ($script:UpdateRunning) { return }
    if (-not $Current) { $Current = Get-PlaylogLocalVersion }
    $script:UpdateRunning = $true
    $releaseUrl = $script:PlaylogReleaseUrl
    $rawUrl = $script:PlaylogVersionUrl
    $rs = [runspacefactory]::CreateRunspace()
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $scriptBlock = {
        param($ReleaseUrl, $RawUrl, $Have)
        $result = @{
            current = $Have
            latest = $Have
            available = $false
            notes = @()
            tag = ''
            ok = $false
            error = ''
        }
        function Normalize([string]$Text) {
            $value = ([string]$Text).Trim()
            if ($value.StartsWith('v') -and $value.Length -gt 1 -and [char]::IsDigit($value[1])) {
                $value = $value.Substring(1).Trim()
            }
            return $value
        }
        function Read-Text([string]$Url, [string]$Accept) {
            try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
            $request = [System.Net.HttpWebRequest]::Create($Url)
            $request.UserAgent = 'Playlog'
            if ($Accept) { $request.Accept = $Accept }
            $request.Timeout = 5000
            $request.ReadWriteTimeout = 5000
            try { $request.Proxy = $null } catch {}
            $response = $request.GetResponse()
            try {
                $reader = New-Object System.IO.StreamReader($response.GetResponseStream())
                $text = $reader.ReadToEnd()
                $reader.Close()
                return $text
            } finally { $response.Close() }
        }
        function Test-Newer([string]$Latest, [string]$Current) {
            $Latest = Normalize $Latest
            $Current = Normalize $Current
            if (-not $Latest -or $Latest -eq $Current) { return $false }
            $nextParts = @($Latest -split '\.')
            $haveParts = @($Current -split '\.')
            foreach ($piece in @($nextParts + $haveParts)) {
                $number = 0
                if (-not [int]::TryParse([string]$piece, [ref]$number)) { return $true }
            }
            $count = [Math]::Max($nextParts.Count, $haveParts.Count)
            for ($i = 0; $i -lt $count; $i++) {
                $left = 0
                $right = 0
                if ($i -lt $nextParts.Count) { $left = [int]$nextParts[$i] }
                if ($i -lt $haveParts.Count) { $right = [int]$haveParts[$i] }
                if ($left -gt $right) { return $true }
                if ($left -lt $right) { return $false }
            }
            return $false
        }
        try {
            $title = ''
            $tag = ''
            $notes = @()
            $errors = New-Object System.Collections.Generic.List[string]
            try {
                $text = Read-Text $ReleaseUrl 'application/vnd.github+json'
                if ($text) {
                    $release = $text | ConvertFrom-Json
                    if ($release.tag_name) { $tag = Normalize ([string]$release.tag_name) }
                    $title = $tag
                    if (-not $title -and $release.name) { $title = Normalize ([string]$release.name) }
                    if (-not $tag) { $tag = $title }
                    foreach ($line in @(([string]$release.body) -split "`r?`n")) {
                        $clean = $line.Trim().TrimStart('#').Trim()
                        if ($clean.StartsWith('- ')) { $clean = $clean.Substring(2).Trim() }
                        if ($clean) { $notes += $clean }
                    }
                } else {
                    $errors.Add('release-empty')
                }
            } catch {
                $errors.Add('release:' + $_.Exception.Message)
            }
            if (-not $title) {
                try {
                    $raw = Read-Text $RawUrl ''
                    if ($raw) {
                        $manifest = $raw | ConvertFrom-Json
                        if ($manifest.version) { $title = Normalize ([string]$manifest.version) }
                        $tag = $title
                        $notes = @()
                        foreach ($line in @($manifest.notes)) {
                            if ($line) { $notes += ([string]$line).Trim() }
                        }
                    } else {
                        $errors.Add('raw-empty')
                    }
                } catch {
                    $errors.Add('raw:' + $_.Exception.Message)
                }
            }
            if ($title) {
                $result.latest = $title
                $result.tag = $(if ($tag) { $tag } else { $title })
                $result.notes = $notes
                $result.available = Test-Newer $title $Have
                $result.ok = $true
            } else {
                $result.error = (($errors -join '; ').Trim())
                if (-not $result.error) { $result.error = 'update-check-failed' }
                $result.ok = $false
            }
        } catch {
            $result.error = $_.Exception.Message
            $result.ok = $false
        }
        # PSCustomObject must not be a bare Hashtable — pipeline output enumerates
        # hashtables into DictionaryEntry rows and the cache then looks like a failed probe.
        return [pscustomobject]$result
    }
    [void]$ps.AddScript($scriptBlock).AddArgument($releaseUrl).AddArgument($rawUrl).AddArgument($Current)
    $script:UpdatePowerShell = $ps
    $script:UpdateRunspace = $rs
    $script:UpdateHandle = $ps.BeginInvoke()
}

function Complete-PlaylogUpdateLookup {
    if (-not $script:UpdateRunning -or -not $script:UpdateHandle) { return }
    if (-not $script:UpdateHandle.IsCompleted) { return }
    try {
        $rows = @($script:UpdatePowerShell.EndInvoke($script:UpdateHandle))
        $row = $null
        foreach ($item in $rows) {
            if (-not $item) { continue }
            # Happy path: PSCustomObject / dictionary with update fields.
            if ($item -is [System.Collections.IDictionary] -or $item.PSObject.Properties['ok'] -or $item.PSObject.Properties['latest']) {
                $row = $item
                break
            }
        }
        # Legacy/buggy path: Hashtable was enumerated into DictionaryEntry rows.
        if (-not $row -and $rows.Count -gt 0 -and $rows[0] -is [System.Collections.DictionaryEntry]) {
            $map = @{}
            foreach ($entry in $rows) {
                if ($entry -is [System.Collections.DictionaryEntry]) {
                    $map[[string]$entry.Key] = $entry.Value
                }
            }
            if ($map.Count -gt 0) { $row = [pscustomobject]$map }
        }
        if ($row) {
            $script:UpdateCache = $row
            $script:UpdateCacheAt = Get-Date
            try { $script:UpdateCacheOk = [bool]$row.ok } catch { $script:UpdateCacheOk = $false }
        }
    } catch {}
    try { $script:UpdatePowerShell.Dispose() } catch {}
    try { $script:UpdateRunspace.Close() } catch {}
    try { $script:UpdateRunspace.Dispose() } catch {}
    $script:UpdatePowerShell = $null
    $script:UpdateRunspace = $null
    $script:UpdateHandle = $null
    $script:UpdateRunning = $false
}

function Wait-PlaylogUpdateLookup {
    param([int]$TimeoutMs = 5500)
    if (-not $script:UpdateRunning -or -not $script:UpdateHandle) {
        Complete-PlaylogUpdateLookup
        return
    }
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    while ($script:UpdateRunning -and $script:UpdateHandle -and -not $script:UpdateHandle.IsCompleted) {
        if ([DateTime]::UtcNow -ge $deadline) { break }
        Start-Sleep -Milliseconds 20
    }
    Complete-PlaylogUpdateLookup
}

function Request-PlaylogUpdate {
    param([switch]$Force)
    Complete-PlaylogUpdateLookup
    $current = Get-PlaylogLocalVersion
    $okCache = $false
    if ($script:UpdateCache) {
        try { $okCache = [bool]$script:UpdateCacheOk } catch { $okCache = $false }
    }
    # Successful probes: 120s warm. Failed probes: retry after 15s.
    # Force reuses a successful result for 3s (client poll storm) but never keeps a failed "up to date".
    $freshWindow = 120
    if (-not $okCache) { $freshWindow = 15 }
    if ($Force) {
        if ($okCache) { $freshWindow = 3 } else { $freshWindow = 0 }
    }
    $fresh = $false
    if ($script:UpdateCache -and $script:UpdateCacheAt) {
        $fresh = ((Get-Date) - $script:UpdateCacheAt).TotalSeconds -lt $freshWindow
    }
    if ($fresh) { return (Convert-PlaylogUpdateCache $script:UpdateCache) }
    if (-not $script:UpdateRunning) { Start-PlaylogUpdateLookup $current }
    if ($Force) {
        Wait-PlaylogUpdateLookup -TimeoutMs 5500
        $info = Convert-PlaylogUpdateCache $script:UpdateCache
        if ($script:UpdateRunning) { $info.checking = $true }
        # Last resort: sync probe so a stuck/broken runspace cannot strand the badge forever.
        $needSync = $false
        if ($script:UpdateRunning) { $needSync = $true }
        elseif (-not $info.ok -and -not $info.available) { $needSync = $true }
        if ($needSync) {
            try {
                $sync = Get-PlaylogUpdateInfo
                $script:UpdateCache = [pscustomobject]@{
                    current = [string]$sync.current
                    latest = [string]$sync.latest
                    available = [bool]$sync.available
                    notes = @($sync.notes)
                    tag = [string]$sync.tag
                    ok = $true
                    error = ''
                }
                $script:UpdateCacheAt = Get-Date
                $script:UpdateCacheOk = $true
                $info = Convert-PlaylogUpdateCache $script:UpdateCache
                $info.checking = $false
            } catch {
                if (-not $info.error) { $info.error = $_.Exception.Message }
                $info.ok = $false
            }
        }
        return $info
    }
    $info = Convert-PlaylogUpdateCache $script:UpdateCache
    $info.checking = [bool]$script:UpdateRunning
    return $info
}
