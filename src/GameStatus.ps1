$script:ActiveGameDetail = $null
$script:ActiveGameDetailAt = [datetime]::MinValue
$script:ActiveGameDetailId = ''
$script:WarThunderWasInBattle = $false
$script:WarThunderBattleGameId = ''
$script:WarThunderLastVehicle = ''
$script:WarThunderInstallDir = ''
$script:WarThunderUnitNames = $null
$script:WarThunderUnitNamesStamp = ''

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

function Test-WarThunderPlaceholderVehicle {
    param($Value)
    $text = Get-PlaylogDetailText $Value
    if (-not $text) { return $false }
    $text = $text -replace '\\', '/'
    if ($text.Contains('/')) {
        $leaf = @($text -split '/' | Where-Object { $_ })
        if ($leaf.Count -gt 0) { $text = [string]$leaf[-1] }
    }
    $text = ($text -replace '[_-]', ' ' -replace '\s+', ' ').Trim()
    if ($text -match '^(?i)dummy(\s+.+)?$') { return $true }
    return $false
}

function Get-WarThunderUnitId {
    param($Value)
    $text = Get-PlaylogDetailText $Value
    if (-not $text) { return '' }
    $text = $text -replace '\\', '/'
    $text = $text.Trim()
    if (-not $text) { return '' }
    return $text
}

function Get-WarThunderUnitLeafId {
    param([string]$UnitId)
    if (-not $UnitId) { return '' }
    $leaf = @($UnitId -split '/' | Where-Object { $_ })
    if ($leaf.Count -gt 0) { return [string]$leaf[-1] }
    return $UnitId
}

function ConvertTo-WarThunderDisplayName {
    param($Value)
    $text = Get-PlaylogDetailText $Value
    if (-not $text) { return '' }
    $text = [regex]::Replace($text, '[\uE000-\uF8FF\u2400-\u243F]', '')
    $text = [regex]::Replace($text, '[\u200B-\u200D\uFEFF]', '')
    # Rank, nation, and event markers in units.csv, such as ▂, ◄, ☢, and ⋠.
    $text = [regex]::Replace($text, '[\u2580-\u259F\u25A0-\u25FF\u2622\u22E0]', '')
    $text = ($text -replace '\s+', ' ').Trim()
    if ($text -match '^(?i)(\.|…|\.\.\.)$') { return '' }
    return $text
}

function Get-WarThunderUnitNameMapPath {
    $dir = $PSScriptRoot
    if (-not $dir -and $script:Root) { $dir = Join-Path $script:Root 'src' }
    if (-not $dir) { return '' }
    return (Join-Path $dir 'warthunder-unit-names.json')
}

function Read-WarThunderUtf8Text {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return '' }
    try {
        return [System.IO.File]::ReadAllText($Path, (New-Object System.Text.UTF8Encoding $false))
    } catch {
        return ''
    }
}

function Get-WarThunderCsvFields {
    param([string]$Line)
    $fields = New-Object System.Collections.Generic.List[string]
    if (-not $Line) { return $fields }
    $i = 0
    $n = $Line.Length
    while ($i -lt $n) {
        if ($Line[$i] -eq [char]'"') {
            $i++
            $value = New-Object System.Text.StringBuilder
            while ($i -lt $n) {
                if ($Line[$i] -eq [char]'"') {
                    if (($i + 1) -lt $n -and $Line[$i + 1] -eq [char]'"') {
                        [void]$value.Append('"')
                        $i += 2
                        continue
                    }
                    $i++
                    break
                }
                [void]$value.Append($Line[$i])
                $i++
            }
            [void]$fields.Add($value.ToString())
            if ($i -lt $n -and $Line[$i] -eq ';') { $i++; continue }
            break
        }
        $j = $Line.IndexOf(';', $i)
        if ($j -lt 0) {
            [void]$fields.Add($Line.Substring($i))
            break
        }
        [void]$fields.Add($Line.Substring($i, $j - $i))
        $i = $j + 1
    }
    return $fields
}

function Test-WarThunderClassLabel {
    param([string]$Name)
    if (-not $Name) { return $false }
    $text = ($Name -replace '\s+', ' ').Trim().ToLowerInvariant()
    $labels = @(
        'aaa', 'aa', 'spg', 'vehicle', 'artillery', 'carrier', 'ship', 'medium tank', 'light tank', 'heavy tank',
        'armored car', 'armoured car', 'tank destroyer', 'aircraft', 'cargo ship', 'landing craft', 'tank',
        'destroyer', 'battleship', 'light cruiser', 'heavy cruiser', 'light carrier', 'patrol boat', 'boat',
        'search light', 'base building', 'airfield', 'flag', 'cargo truck', 'truck', 'coastal artillery',
        'bombing point', 'runway', 'spaa', 'infantry tank',
        'light aa gun', 'light aa', 'light aaa', 'howitzer', 'mlrs', 'machine gun', 'light cargo ship'
    )
    return ($labels -contains $text)
}

function Test-WarThunderDisplayClassLabel {
    param([string]$Name)
    if (Test-WarThunderClassLabel $Name) { return $true }
    if (-not $Name) { return $false }
    return ($Name -match '^(?i)(cacciatorpediniere( urss)?|autocarro( da trasporto)?)$')
}

function Test-WarThunderGenericUnitName {
    param([string]$Name)
    if (-not $Name) { return $true }
    if (Test-WarThunderClassLabel $Name) { return $true }
    $text = ($Name -replace '\s+', ' ').Trim()
    if ($text -match '^(?i)(uss tls|n[°o]\s*\d+|25 pdr ordnance qf|25 pdr oqf|japonez|giapponese|taa)$') { return $true }
    if ($text -match '^(?i)(cacciatorpediniere( urss)?|autocarro( da trasporto)?|torp\u00E9doborec|distrug\u0103tor.*|de trasport|lehk\u00E1 n\u00E1kladn\u00ED lo\u010F|lanciarazzi|obice|mitragliatrice|mitralier\u0103|aa leggera|aa legggera|artillerie katiu.*|mlrs|lrm)$') { return $true }
    if ($text -match '^(?i)(tun\b|obuzier\b|motociclet)') { return $true }
    if ($text -notmatch '[A-Za-z]') { return $true }
    if ($text -match '^(?i)(nákladní loď|nakladni lod|nave da trasporto.*|nave da sbarco.*|cargou.*|cargo|ambulanza.*|ambulanță.*|motocicletta.*|motociletă.*|motocicleta.*|veicolo.*|vehicul.*|vozidlo|fahrzeug|semovente|panzerjäger|carro leggero|carro medio.*|carro pesante.*|portaerei.*|portavion.*|artiglieria.*|antiaerea|dělostřelectvo|samohybné dělo|dělo|automobil|tun antiaerian(?!.*\d)|navă de debarcare.*|vas .*debarcare.*|landing ship tank|antiaérien|anti-aérien|artillerie|véhicule|véhicule blindé|char léger|char moyen|char lourd|canon automoteur|porte-avion|barge de débarquement|transportowiec|statek towarowy|giapponese|usa|uk|ussr)$') {
        return $true
    }
    return $false
}

function ConvertTo-WarThunderShortUnitName {
    param([string]$Name)
    $text = ConvertTo-WarThunderDisplayName $Name
    if (-not $text) { return '' }
    $text = [regex]::Replace($text, '(?i)^(medium tank|light tank|heavy tank|infantry tank)\s+', '')
    $text = [regex]::Replace($text, '(?i)^(camion de marfă|camion cisternă|camion|autobotte)\s+', '')
    $text = [regex]::Replace($text, '(?i)^mitralier\u0103 antiaerian\u0103 u\u0219oar\u0103\s+', '')
    $text = [regex]::Replace($text, '(?i)^zis-5\s+(gruzovoj|n\u00E1kladn\u00ED)$', 'ZiS-5')
    if ($text -match '(?i)^Distrug\u0103tor tip \d+\s+(Z-?\d+\s+.+?)(?:\s+\(\d{4}\))?$') {
        $text = [string]$Matches[1]
    }
    if ($text -match '(?i)^\d+(?:[.,]\d+)?\s*mm\s+(?:gaubica|houfnice)\s+([A-Za-z]+-?\d+[A-Za-z0-9-]*)$') {
        $text = [string]$Matches[1]
    }
    return $text.Trim()
}

function Get-WarThunderFallbackUnitName {
    param($Rows, [string]$UnitId)
    $leaf = (Get-WarThunderUnitLeafId $UnitId).ToLowerInvariant()
    $orderedRows = @($Rows | Sort-Object @{ Expression = {
        if ([string]$_.kind -eq '0') { 0 } elseif ([string]$_.kind -eq 'shop') { 1 } else { 2 }
    } })
    $model = ''
    foreach ($row in $orderedRows) {
        $fields = @($row.fields)
        # Use other language columns only after the preferred columns found no name.
        foreach ($col in @(2, 4, 5, 7, 9, 12, 14, 15, 6, 13, 17, 21, 10, 19, 20, 11, 16)) {
            if ($fields.Count -le $col) { continue }
            $raw = ConvertTo-WarThunderDisplayName $fields[$col]
            if (-not $raw) { continue }
            $english = ConvertTo-WarThunderDisplayName $fields[1]
            if ($raw -ieq $english) { continue }

            # Chinese labels often combine a bracketed class with a Latin model designation.
            if ($col -in @(10, 19, 20, 11, 16)) {
                $tail = [regex]::Replace($raw, '^\u3010[^\u3011]*\u3011', '').Trim()
                $tail = [regex]::Replace($tail, '^\d+(?:[.,]\d+)?\s*(?:\u6BEB\u7C73|\u516C\u5206)\s*', '').Trim()
                if ($tail -match '^[A-Za-z][A-Za-z0-9.\-]*(?:\s+\d+[A-Za-z0-9.\-]*)?$') {
                    if (-not (Test-WarThunderGenericUnitName $tail) -and -not $model) { $model = $tail }
                } elseif ($tail -match '^([A-Za-z]+-?\d+[A-Za-z0-9.\-]*)\s+[\u3400-\u9FFF]+$') {
                    $token = [string]$Matches[1]
                    if (-not $model) { $model = $token }
                }
                continue
            }

            # Accept another language only when it contains a model designation or a name
            # that also appears in the unit id. Other translated class labels stay unused.
            $name = ConvertTo-WarThunderShortUnitName $raw
            if (-not $name -or (Test-WarThunderGenericUnitName $name)) { continue }
            if ($UnitId -match '90mm' -and $name -match '(?i)25\s*pdr') { continue }
            $tokens = @($leaf -split '[_-]' | Where-Object { $_.Length -ge 4 -and $_ -match '^[a-z]+$' })
            foreach ($token in $tokens) {
                if ($token -in @('arcade','event','support','light','heavy','cargo','ship','ships','destroyer','tutorial','ground','noground','artillery','carrier','vehicle','truck','quest','large','battle','battles','land')) { continue }
                if ($name -ieq $token) { return $name }
            }
        }
    }
    return $model
}

function Get-WarThunderAlternateUnitName {
    param($Rows, [string]$UnitId)
    if (-not $Rows) { return '' }
    $candidates = New-Object System.Collections.Generic.List[object]
    $rowList = New-Object System.Collections.Generic.List[object]
    if ($Rows -is [System.Collections.IEnumerable] -and -not ($Rows -is [string]) -and -not ($Rows -is [hashtable])) {
        foreach ($row in $Rows) { [void]$rowList.Add($row) }
    } else {
        [void]$rowList.Add($Rows)
    }
    foreach ($row in $rowList) {
        $kind = [string]$row.kind
        $fields = @($row.fields)
        $rank = 3
        if ($kind -eq '0') { $rank = 1 }
        elseif ($kind -eq 'shop') { $rank = 2 }
        # CSV fields: 0 id, 1 English, 3 Italian, 8 Czech, 18 Romanian.
        foreach ($col in @(3, 18, 8)) {
            if ($fields.Count -le $col) { continue }
            $name = ConvertTo-WarThunderShortUnitName $fields[$col]
            if (-not $name -or (Test-WarThunderGenericUnitName $name)) { continue }
            if ($UnitId -match '90mm' -and $name -match '(?i)25\s*pdr') { continue }
            [void]$candidates.Add(@{ rank = $rank; col = $col; name = $name })
        }
        # Some ship rows keep the real name only in the Chinese columns.
        foreach ($col in @(10, 19)) {
            if ($fields.Count -le $col) { continue }
            $raw = ConvertTo-WarThunderDisplayName $fields[$col]
            if ($raw -match '樫野') { [void]$candidates.Add(@{ rank = $rank; col = 3; name = 'Kashino' }) }
            if ($raw -match '俄亥俄') { [void]$candidates.Add(@{ rank = $rank; col = 3; name = 'SS Ohio' }) }
        }
    }
    if ($candidates.Count -eq 0) { return (Get-WarThunderFallbackUnitName $rowList $UnitId) }

    $preferred = $null
    foreach ($item in $candidates) {
        $name = [string]$item.name
        if ($name -match '(?i)(flakvierling|gepard|kübelwagen|harley-davidson|dodge wc54|liberty|daihacu|^lst$)') {
            if (-not $preferred -or [int]$item.rank -lt [int]$preferred.rank) { $preferred = $item }
        }
    }
    if ($preferred) { return [string]$preferred.name }

    $ordered = @($candidates | Sort-Object @{ Expression = { [int]$_.rank } }, @{ Expression = {
        $col = [int]$_.col
        if ($col -eq 3) { 0 } elseif ($col -eq 18) { 1 } else { 2 }
    } })
    $bestBare = $null
    foreach ($item in $ordered) {
        $name = [string]$item.name
        if ($name -match '^(?i)m\d+[a-z0-9]*$') {
            if (-not $bestBare) { $bestBare = $item }
            continue
        }
        return $name
    }
    if ($bestBare) {
        foreach ($item in $ordered) {
            $name = [string]$item.name
            if ($name -ne [string]$bestBare.name -and $name -match [regex]::Escape([string]$bestBare.name)) {
                return $name
            }
        }
        return [string]$bestBare.name
    }
    return ''
}

function Import-WarThunderUnitNamesFromCsv {
    param([string]$Path, $Map)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path) -or -not $Map) { return }
    $text = Read-WarThunderUtf8Text $Path
    if (-not $text) { return }
    $best = @{}
    $rowsByUnit = @{}
    foreach ($line in ($text -split "`r?`n")) {
        if (-not $line) { continue }
        $fields = @(Get-WarThunderCsvFields $line)
        if ($fields.Count -lt 2) { continue }
        $key = [string]$fields[0]
        if (-not $key -or $key -eq '<ID|readonly|noverify>') { continue }
        if ($key -notmatch '^(.*)_(shop|0|1)$') { continue }
        $unit = [string]$Matches[1]
        $kind = [string]$Matches[2]
        if (-not $rowsByUnit.ContainsKey($unit)) { $rowsByUnit[$unit] = New-Object System.Collections.ArrayList }
        [void]$rowsByUnit[$unit].Add(@{ kind = $kind; fields = $fields })
        $name = ConvertTo-WarThunderDisplayName $fields[1]
        if (-not $name) { continue }
        $rank = 3
        if ($kind -eq 'shop') { $rank = 1 }
        elseif ($kind -eq '0') { $rank = 2 }
        $prev = $best[$unit]
        if ($prev -and [int]$prev.rank -le $rank) { continue }
        $best[$unit] = @{ rank = $rank; name = $name }
    }
    foreach ($unit in @($best.Keys)) {
        if ($unit -match '^(?i)dummy(_plane)?$') { continue }
        $name = [string]$best[$unit].name
        if (Test-WarThunderClassLabel $name) {
            $alternate = Get-WarThunderAlternateUnitName $rowsByUnit[$unit] $unit
            if ($alternate) { $name = $alternate }
        }
        $unitKey = $unit.ToLowerInvariant()
        $leaf = Get-WarThunderUnitLeafId $unit
        $leafKey = ''
        if ($leaf) { $leafKey = $leaf.ToLowerInvariant() }
        # A local language file must not replace a bundled vehicle name with a class label.
        if (Test-WarThunderDisplayClassLabel $name) {
            foreach ($existingKey in @($unitKey, $leafKey)) {
                if ($existingKey -and $Map.ContainsKey($existingKey)) {
                    $existing = [string]$Map[$existingKey]
                    if ($existing -and -not (Test-WarThunderGenericUnitName $existing)) {
                        $name = $existing
                        break
                    }
                }
            }
        }
        $Map[$unitKey] = $name
        if ($leaf) {
            # Path rows are often class labels such as SPG. Keep a leaf shop name if one is already stored.
            if (-not $Map.ContainsKey($leafKey) -or $unit -notmatch '/') {
                $Map[$leafKey] = $name
            } elseif ((Test-WarThunderDisplayClassLabel ([string]$Map[$leafKey])) -and -not (Test-WarThunderGenericUnitName $name)) {
                $Map[$leafKey] = $name
            }
        }
    }
}

function Complete-WarThunderVariantNames {
    param($Map)
    if (-not $Map) { return }
    foreach ($key in @($Map.Keys)) {
        $name = [string]$Map[$key]
        if (-not (Test-WarThunderDisplayClassLabel $name)) { continue }
        $leaf = Get-WarThunderUnitLeafId ([string]$key)
        # Event, illumination, and terrain variants use the same vehicle as their base unit.
        $base = ''
        if ($leaf -match '^(?i)(.+)_(event|illum|noground)$') {
            $base = [string]$Matches[1]
        } elseif ($leaf -ieq 'ger_panzerwerfer_42_a') {
            $base = 'germ_panzerwerfer_42'
        }
        if (-not $base) { continue }
        $candidates = @($base)
        if ([string]$key -match '/') {
            $prefix = ([string]$key).Substring(0, ([string]$key).LastIndexOf('/') + 1)
            $candidates = @(($prefix + $base), $base)
        }
        foreach ($candidate in $candidates) {
            if (-not $Map.ContainsKey($candidate)) { continue }
            $baseName = [string]$Map[$candidate]
            if ($baseName -and -not (Test-WarThunderGenericUnitName $baseName)) {
                $Map[$key] = $baseName
                break
            }
        }
    }
}

function Get-WarThunderLocalUnitsCsv {
    $roots = New-Object System.Collections.Generic.List[string]
    if ($script:WarThunderInstallDir) { [void]$roots.Add([string]$script:WarThunderInstallDir) }
    foreach ($root in @($roots)) {
        if (-not $root) { continue }
        foreach ($rel in @('lang\units.csv', 'lang/units.csv', 'lang.vromfs.bin_u\lang\units.csv', 'lang.vromfs.bin_u/lang/units.csv')) {
            $path = Join-Path $root $rel
            if (Test-Path -LiteralPath $path) { return $path }
        }
    }
    return ''
}

function Initialize-WarThunderUnitNames {
    $bundled = Get-WarThunderUnitNameMapPath
    $local = Get-WarThunderLocalUnitsCsv
    $stamp = $bundled + '|' + $local + '|' + [string]$script:WarThunderInstallDir
    if ($script:WarThunderUnitNames -and $script:WarThunderUnitNamesStamp -eq $stamp) { return }

    $map = @{}
    $jsonText = Read-WarThunderUtf8Text $bundled
    if ($jsonText) {
        try {
            $parsed = $jsonText | ConvertFrom-Json
            foreach ($prop in @($parsed.PSObject.Properties)) {
                $name = ConvertTo-WarThunderDisplayName $prop.Value
                if ($name) { $map[[string]$prop.Name.ToLowerInvariant()] = $name }
            }
        } catch {}
    }
    Complete-WarThunderVariantNames $map
    if ($local) { Import-WarThunderUnitNamesFromCsv $local $map }
    Complete-WarThunderVariantNames $map
    $script:WarThunderUnitNames = $map
    $script:WarThunderUnitNamesStamp = $stamp
}

function Get-WarThunderUnitDisplayName {
    param($Value)
    $unitId = Get-WarThunderUnitId $Value
    if (-not $unitId) { return '' }
    if (Test-WarThunderPlaceholderVehicle $unitId) { return '' }
    Initialize-WarThunderUnitNames
    $map = $script:WarThunderUnitNames
    if (-not $map) { return '' }
    $candidates = New-Object System.Collections.Generic.List[string]
    # Prefer the leaf id. Path rows in units.csv are often class labels such as SPG or Carrier.
    foreach ($key in @((Get-WarThunderUnitLeafId $unitId), $unitId)) {
        if (-not $key) { continue }
        [void]$candidates.Add($key)
        $underscored = ($key -replace '\s+', '_')
        if ($underscored -and $underscored -ne $key) { [void]$candidates.Add($underscored) }
    }
    foreach ($key in $candidates) {
        $lookup = $key.ToLowerInvariant()
        if ($map.ContainsKey($lookup)) {
            $name = ConvertTo-WarThunderDisplayName $map[$lookup]
            if ($name) { return $name }
        }
    }
    return ''
}

function Format-WarThunderVehicleName {
    param($Value)
    $text = Get-WarThunderUnitId $Value
    if (-not $text) { return '' }
    if (Test-WarThunderPlaceholderVehicle $text) { return '' }
    $display = Get-WarThunderUnitDisplayName $text
    if ($display) { return $display }
    $text = Get-WarThunderUnitLeafId $text
    if (-not $text) { return '' }
    if (Test-WarThunderPlaceholderVehicle $text) { return '' }
    # Unit ids use a nation prefix such as ussr_ or us_. Keep names like su_30mkk.
    if ($text -match '^(?i)(ussr|germ|usa|uk|jp|cn|it|fr|sw|il|us)[_-](.+)$') {
        $rest = [string]$Matches[2]
        if ($rest) { $text = $rest }
    }
    $text = $text -replace '_', ' '
    $text = ($text -replace '\s+', ' ').Trim()
    if ($text -match '^(?i)(ussr|germ|usa|uk|jp|cn|it|fr|sw|il|us)\s+(.+)$') {
        $rest = [string]$Matches[2]
        if ($rest) { $text = $rest.Trim() }
    }
    if (-not $text) { return '' }
    if (Test-WarThunderPlaceholderVehicle $text) { return '' }
    return $text
}

function Select-WarThunderVehicleName {
    param($State, $Indicators)
    $candidates = New-Object System.Collections.Generic.List[object]
    if ($Indicators) { [void]$candidates.Add($Indicators.type) }
    if ($State) { [void]$candidates.Add($State.type) }
    $fallback = ''
    foreach ($candidate in $candidates) {
        $name = Format-WarThunderVehicleName $candidate
        if (-not $name) { continue }
        if (Test-WarThunderClassLabel $name) {
            if (-not $fallback) { $fallback = $name }
            continue
        }
        return $name
    }
    return $fallback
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
    $script:WarThunderLastVehicle = ''
}

function Get-WarThunderBattleDetail {
    # Local War Thunder API is only present while the game is running.
    # Fields are copied only when the game actually returns them.
    $state = Get-PlaylogLocalJson 'http://127.0.0.1:8111/state'
    if (-not $state) { return $null }

    $valid = $false
    try { $valid = [bool]$state.valid } catch { $valid = $false }

    # Ground vehicles keep /state valid false. /indicators valid means a vehicle is active.
    $indicators = Get-PlaylogLocalJson 'http://127.0.0.1:8111/indicators'
    $indicatorValid = $false
    if ($indicators) {
        try { $indicatorValid = [bool]$indicators.valid } catch { $indicatorValid = $false }
    }

    $inVehicle = $valid -or $indicatorValid
    if ($inVehicle) { $script:WarThunderWasInBattle = $true }

    $mission = Get-PlaylogLocalJson 'http://127.0.0.1:8111/mission.json'
    $phrase = ''
    if ($mission) { $phrase = Get-WarThunderMissionPhrase $mission.status }
    if (-not $inVehicle) {
        if (-not $script:WarThunderWasInBattle) { return $null }
        if ($phrase -ne 'Mission failed' -and $phrase -ne 'Mission complete') {
            $phrase = 'Left the battle'
        }
    }

    $vehicle = Select-WarThunderVehicleName $state $indicators
    if ($vehicle) {
        $script:WarThunderLastVehicle = $vehicle
    } elseif ($script:WarThunderLastVehicle -and ($inVehicle -or $script:WarThunderWasInBattle)) {
        # dummy_plane is the spawn/selection placeholder. Keep the last real name.
        $vehicle = [string]$script:WarThunderLastVehicle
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
        $script:WarThunderLastVehicle = ''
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
        $install = ''
        try { if ($game.installDir) { $install = [string]$game.installDir } } catch { $install = '' }
        if (-not $install) {
            try {
                if ($game.exePath) { $install = [System.IO.Path]::GetDirectoryName([string]$game.exePath) }
            } catch { $install = '' }
        }
        $script:WarThunderInstallDir = $install
        try { $detail = Get-WarThunderBattleDetail } catch { $detail = $null }
    } else {
        Reset-WarThunderBattleMemory
        $script:WarThunderInstallDir = ''
    }

    $script:ActiveGameDetail = $detail
    $script:ActiveGameDetailId = $gameId
    $script:ActiveGameDetailAt = Get-Date
}

function Get-ActiveGameDetailText {
    if ($null -eq $script:ActiveGameDetail) { return '' }
    return [string]$script:ActiveGameDetail
}
