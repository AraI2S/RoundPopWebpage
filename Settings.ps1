# Configuration parser and one-time migration. No UI or native calls.
function Get-RcwField {
    param($Object, [string]$Name, $Default)
    $prop = $Object.PSObject.Properties[$Name]
    if ($null -eq $prop) { return ,$Default }
    return ,$prop.Value
}
function Assert-RcwObject {
    param($Object, [string[]]$Allowed, [string]$Label)
    if ($null -eq $Object -or $Object -isnot [pscustomobject]) { throw "$Label 必须是 JSON 对象。" }
    foreach ($prop in $Object.PSObject.Properties) {
        if ($Allowed -notcontains $prop.Name) { throw "$Label 含未知字段：$($prop.Name)。" }
    }
}
function Convert-RcwMinutes {
    param($Value, [string]$Label, [bool]$AllowBlank = $false)
    if ($AllowBlank -and ($null -eq $Value -or ($Value -is [string] -and [string]::IsNullOrWhiteSpace($Value)))) { return 0 }
    $parsed = 0
    if ($null -eq $Value -or $Value -is [bool] -or $Value -is [array] -or $Value -is [pscustomobject] -or
        [string]$Value -notmatch '^[0-9]+$' -or -not [int]::TryParse([string]$Value, [ref]$parsed) -or
        $parsed -lt 0 -or $parsed -gt 43200) { throw "$Label 必须是 0 至 43200 的整数分钟。" }
    return $parsed
}
function Convert-RcwUrl {
    param($Value, [string]$Label, [bool]$Enabled)
    if ($null -eq $Value) { $Value = '' }
    if ($Value -isnot [string]) { throw "$Label 必须是字符串。" }
    $url = $Value.Trim()
    if (-not $Enabled) {
        # Disabled rows may retain drafts or empty URLs; normalize recognizable bare domains.
        if ($url -match '^(www\.|[a-z0-9-]+\.[a-z0-9.-]+(?:[/:?#]|$))' -and $url -notmatch '://') { return "https://$url" }
        return $url
    }
    if ($url -notmatch '^[a-z][a-z0-9+.-]*://' -and $url -match '^(www\.|[a-z0-9-]+\.[a-z0-9.-]+(?:[/:?#]|$)|localhost(?:[/:?#]|$))') { $url = 'https://' + $url }
    $uri = $null
    if ($url -notmatch '^https?://' -or $url -match '[\s\x00-\x1f\x7f]' -or
        -not [uri]::TryCreate($url, [UriKind]::Absolute, [ref]$uri) -or
        ($uri.Scheme -ne 'http' -and $uri.Scheme -ne 'https') -or [string]::IsNullOrWhiteSpace($uri.Host)) {
        throw "$Label 不是有效的 HTTP(S) 网址：$url"
    }
    return $url
}
function Read-RcwSettings {
    param([string]$Path)
    if (-not [IO.File]::Exists($Path)) { throw "找不到配置：$Path" }
    $raw = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    # In PS 5.1 ConvertFrom-Json can unwrap a one-element root array; reject it explicitly.
    if (-not $raw.TrimStart().StartsWith('{')) { throw 'Configuration.json 根节点必须是对象。' }
    $data = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
    Assert-RcwObject $data @('OpenOnStart','IdleMinutes','Pages') '根节点'
    $start = Get-RcwField $data 'OpenOnStart' $true
    if ($start -isnot [bool]) { throw 'OpenOnStart 必须是 true 或 false（不带引号）。' }
    $idle = Convert-RcwMinutes (Get-RcwField $data 'IdleMinutes' 5) 'IdleMinutes'
    $rows = Get-RcwField $data 'Pages' $null
    if ($null -eq $rows -or $rows -isnot [array]) { throw 'Pages 必须是 JSON 数组（允许 []）。' }
    $list = New-Object 'System.Collections.Generic.List[RoundCheckWebpage.PageSpec]'
    $index = 0
    foreach ($row in $rows) {
        $index++
        Assert-RcwObject $row @('PeriodMinutes','URL') "Pages[$index]"
        $period = Convert-RcwMinutes (Get-RcwField $row 'PeriodMinutes' $null) "第 $index 条 PeriodMinutes" $true
        $url = Convert-RcwUrl (Get-RcwField $row 'URL' '') "第 $index 条 URL" ($period -gt 0)
        $list.Add([RoundCheckWebpage.PageSpec]::new($url, $period))
    }
    return [pscustomobject]@{ OpenOnStart = $start; IdleMinutes = $idle; Pages = $list.ToArray() }
}
function Convert-RcwLegacyBoolean {
    param([string]$Value, [string]$Name)
    if ($Value -ieq 'true' -or $Value -eq '1') { return $true }
    if ($Value -ieq 'false' -or $Value -eq '0') { return $false }
    throw "旧配置的 $Name 必须是 true 或 false。"
}
function Import-RcwLegacyConfig {
    param([string]$Path)
    if ([IO.File]::Exists($Path)) { return }
    $root = Split-Path -Parent $Path
    $txt = Join-Path $root 'Configuration.txt'
    $ini = Join-Path $root 'Config.ini'
    $rows = New-Object 'System.Collections.Generic.List[object]'
    $values = @{}
    $addresses = New-Object 'System.Collections.Generic.List[object]'
    if ([IO.File]::Exists($txt)) {
        foreach ($raw in [IO.File]::ReadAllLines($txt, [Text.Encoding]::UTF8)) {
            $line = $raw.Trim()
            if (-not $line) { continue }
            if ($line -match '^[#;]\s*(https?://\S+)\s*$') { $addresses.Add(@{ URL = $Matches[1]; Enabled = $false }); continue }
            if ($line -match '^[#;]') { continue }
            if ($line -match '^https?://') { $addresses.Add(@{ URL = $line; Enabled = $true }); continue }
            if ($line -notmatch '^(IntervalMinutes|OpenOnStart)\s*=\s*(.*)$') { throw "旧 Configuration.txt 行无法迁移：$line" }
            $key = $Matches[1]; $value = $Matches[2].Trim()
            if ($values.ContainsKey($key)) { throw "旧配置重复字段：$key" }; $values[$key] = $value
        }
    } elseif ([IO.File]::Exists($ini)) {
        foreach ($raw in [IO.File]::ReadAllLines($ini, [Text.Encoding]::UTF8)) {
            $line = $raw.Trim()
            if (-not $line -or $line -match '^[#;]') { continue }
            if ($line -notmatch '^(IntervalMinutes|OpenOnStart|Url[12](?:Enabled)?)\s*=\s*(.*)$') { throw "旧 Config.ini 行无法迁移：$line" }
            $key = $Matches[1]; $value = $Matches[2].Trim()
            if ($values.ContainsKey($key)) { throw "旧配置重复字段：$key" }; $values[$key] = $value
        }
        foreach ($n in 1,2) {
            if (-not $values.ContainsKey("Url$n") -or -not $values.ContainsKey("Url${n}Enabled")) { throw "旧 Config.ini 缺少 Url$n 或其开关。" }
            $addresses.Add(@{ URL = $values["Url$n"]; Enabled = (Convert-RcwLegacyBoolean $values["Url${n}Enabled"] "Url${n}Enabled") })
        }
    } else { throw '找不到 Configuration.json；同目录也没有可迁移的 Configuration.txt 或 Config.ini。' }
    $period = Convert-RcwMinutes $values['IntervalMinutes'] '旧 IntervalMinutes'
    if ($period -eq 0) { throw '旧 IntervalMinutes 必须大于 0。' }
    $start = $true
    if ($values.ContainsKey('OpenOnStart')) { $start = Convert-RcwLegacyBoolean $values['OpenOnStart'] 'OpenOnStart' }
    foreach ($item in $addresses) {
        $url = Convert-RcwUrl $item.URL '旧 URL' $item.Enabled
        $minutes = if ($item.Enabled) { $period } else { 0 }
        $rows.Add([ordered]@{ PeriodMinutes = $minutes; URL = $url })
    }
    $new = [ordered]@{ OpenOnStart = $start; IdleMinutes = 5; Pages = $rows.ToArray() }
    $tmp = $Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllText($tmp, (ConvertTo-Json -InputObject $new -Depth 5), [Text.UTF8Encoding]::new($false))
        [void](Read-RcwSettings $tmp)
        try { [IO.File]::Move($tmp, $Path) }
        catch { if (-not [IO.File]::Exists($Path)) { throw } }
    } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
}
