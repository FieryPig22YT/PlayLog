$script:ActiveGameDetail = $null
$script:ActiveGameDetailAt = [datetime]::MinValue
$script:ActiveGameDetailId = ''
$script:WarThunderWasInBattle = $false
$script:WarThunderBattleGameId = ''

function Test-GameIsWarThunder {
    param($Game)
    if (-not $Game) { return $false }
    $name = ''
    try { $name = [string]$Game.name } catch { $name = '' }
    if ($name -match '(?i)war\s*thunder') { return $true }
    $exe = ''
    try {
        if ($Game.exePath) { $exe = [System.IO.Path]::GetFileName([string]$Game.exePath) }
    } catch { $exe = '' }
    if ($exe -match '(?i)^aces\.exe$') { return $true }
    return $false
}

function Get-PlaylogLocalJson {
    param([string]$Url, [int]$TimeoutMs = 350)
    if (-not $Url) { return $null }
    $response = $null
    try {
        $request = [System.Net.HttpWebRequest]::Create($Url)
        $request.Method = 'GET'
        $request.Timeout = $TimeoutMs
        $request.ReadWriteTimeout = $TimeoutMs
        $request.Proxy = $null
        $response = $request.GetResponse()
        $stream = $response.GetResponseStream()
        $reader = New-Object System.IO.StreamReader($stream)
        $text = $reader.ReadToEnd()
        $reader.Close()
        if (-not $text) { return $null }
        return ($text | ConvertFrom-Json)
    } catch {
        return $null
    } finally {
        if ($response) { try { $response.Close() } catch {} }
    }
}

function Get-PlaylogDetailText {
    param($Value)
    if ($null -eq $Value) { return '' }
    $text = [string]$Value
    if (-not $text) { return '' }
    $text = $text.Trim()
    if (-not $text) { return '' }
    if ($text -match '^(?i)(false|true|null|undefined)$') { return '' }
    return $text
}

function Add-PlaylogDetailPart {
    param($Parts, [string]$Label, $Value)
    $text = Get-PlaylogDetailText $Value
    if (-not $text) { return }
    if ($Label) { [void]$Parts.Add(($Label + ' ' + $text)) }
    else { [void]$Parts.Add($text) }
}

function Format-WarThunderVehicleName {
    param($Value)
    $text = Get-PlaylogDetailText $Value
    if (-not $text) { return '' }
    $text = $text -replace '_', ' '
    $text = ($text -replace '\s+', ' ').Trim()
    return $text
}

function Get-WarThunderMissionPhrase {
    param($Status)
    $text = Get-PlaylogDetailText $Status
    if (-not $text) { return '' }
    if ($text -match '^(?i)running$') { return 'Battle in progress' }
    if ($text -match '^(?i)fail(ed)?$') { return 'Mission failed' }
    if ($text -match '^(?i)success$') { return 'Mission complete' }
    return ''
}

function Reset-WarThunderBattleMemory {
    $script:WarThunderWasInBattle = $false
    $script:WarThunderBattleGameId = ''
}

function Get-WarThunderBattleDetail {
    # Local War Thunder API is only present while the game is running.
    # Fields are copied only when the game actually returns them.
    $state = Get-PlaylogLocalJson 'http://127.0.0.1:8111/state'
    if (-not $state) { return $null }

    $valid = $false
    try { $valid = [bool]$state.valid } catch { $valid = $false }
    if ($valid) { $script:WarThunderWasInBattle = $true }

    $mission = Get-PlaylogLocalJson 'http://127.0.0.1:8111/mission.json'
    $phrase = ''
    if ($mission) { $phrase = Get-WarThunderMissionPhrase $mission.status }
    if (-not $valid) {
        if (-not $script:WarThunderWasInBattle) { return $null }
        if ($phrase -ne 'Mission failed' -and $phrase -ne 'Mission complete') {
            $phrase = 'Left the battle'
        }
    }

    $vehicle = Format-WarThunderVehicleName $state.type
    if (-not $vehicle) {
        $indicators = Get-PlaylogLocalJson 'http://127.0.0.1:8111/indicators'
        $indicatorValid = $false
        if ($indicators) {
            try { $indicatorValid = [bool]$indicators.valid } catch { $indicatorValid = $false }
        }
        if ($indicatorValid) { $vehicle = Format-WarThunderVehicleName $indicators.type }
    }

    $parts = New-Object System.Collections.Generic.List[string]
    Add-PlaylogDetailPart $parts '' $phrase
    Add-PlaylogDetailPart $parts 'Vehicle' $vehicle
    Add-PlaylogDetailPart $parts 'Army' $state.army

    if ($mission -and $mission.name) {
        Add-PlaylogDetailPart $parts '' $mission.name
    }

    $map = Get-PlaylogLocalJson 'http://127.0.0.1:8111/map_info.json'
    if ($map) {
        if ($map.name) { Add-PlaylogDetailPart $parts 'Map' $map.name }
        elseif ($map.map_name) { Add-PlaylogDetailPart $parts 'Map' $map.map_name }
    }

    if ($parts.Count -eq 0) { return $null }
    # Plain separator. Windows PowerShell 5.1 misreads a UTF-8 middle dot in this file.
    $detail = ($parts -join ' | ')
    if ($detail.Length -gt 200) { $detail = $detail.Substring(0, 200) }
    return $detail
}

function Update-ActiveGameDetail {
    $gameId = ''
    if ($script:ActiveGameId) { $gameId = [string]$script:ActiveGameId }
    if (-not $gameId) {
        $script:ActiveGameDetail = $null
        $script:ActiveGameDetailId = ''
        Reset-WarThunderBattleMemory
        return
    }
    if ($script:WarThunderBattleGameId -ne $gameId) {
        $script:WarThunderWasInBattle = $false
        $script:WarThunderBattleGameId = $gameId
    }
    if ($script:ActiveGameDetailId -eq $gameId -and $script:ActiveGameDetailAt -and ((Get-Date) - [datetime]$script:ActiveGameDetailAt).TotalSeconds -lt 4) {
        return
    }

    $game = $null
    foreach ($item in @($script:Store.games)) {
        if ([string]$item.id -eq $gameId) { $game = $item; break }
    }

    $detail = $null
    if (Test-GameIsWarThunder $game) {
        try { $detail = Get-WarThunderBattleDetail } catch { $detail = $null }
    } else {
        Reset-WarThunderBattleMemory
    }

    $script:ActiveGameDetail = $detail
    $script:ActiveGameDetailId = $gameId
    $script:ActiveGameDetailAt = Get-Date
}

function Get-ActiveGameDetailText {
    if ($null -eq $script:ActiveGameDetail) { return '' }
    return [string]$script:ActiveGameDetail
}
