# Runs actual scheduler, input-age tracker and JSON parser; opens no browser pages.
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$script:Tests = 0
function Check($Actual, $Expected, [string]$Name) {
    if ($Actual -ne $Expected) { throw "FAIL: $Name (expected $Expected, got $Actual)" }
    $script:Tests++
    Write-Host "PASS: $Name"
}
function Reject([scriptblock]$Action, [string]$Name) {
    $caught = $false
    try { & $Action | Out-Null } catch { $caught = $true }
    Check $caught $true $Name
}
function Spec([string]$Url, [int]$Minutes) { return [RoundCheckWebpage.PageSpec]::new($Url, $Minutes) }
function Plan($Specs, [long]$Now, [bool]$Immediate, $Old = $null) {
    return [RoundCheckWebpage.Scheduler]::new([RoundCheckWebpage.PageSpec[]]$Specs, $Now, $Immediate, $Old)
}
$temp = $null
try {
    foreach ($name in @('RoundCheckWebpage.ps1','Settings.ps1','Start-Background.ps1','Test.ps1')) {
        $tokens = $null; $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $name), [ref]$tokens, [ref]$errors)
        Check $errors.Count 0 "PS 5.1 syntax: $name"
    }
    Add-Type -Path @((Join-Path $PSScriptRoot 'Scheduler.cs'), (Join-Path $PSScriptRoot 'WindowsActivity.cs')) -ErrorAction Stop
    Add-Type -AssemblyName System.Drawing -ErrorAction Stop
    Add-Type -Path (Join-Path $PSScriptRoot 'TrayIcon.cs') -ReferencedAssemblies @('System.dll','System.Drawing.dll') -ErrorAction Stop
    . (Join-Path $PSScriptRoot 'Settings.ps1')
    $a = Spec 'https://a.example/' 120
    $b = Spec 'https://b.example/' 60
    $c = Spec 'https://c.example/' 0
    $s = Plan @($a,$b,$c) 0 $true
    Check $s.EnabledCount 2 'disabled row excluded'
    Check ($s.DueCount(0)) 2 'startup immediate creates due tasks'
    Check ($s.Select(0,$false,$false,$false).Count) 0 'inactive startup held'
    $first = $s.Select(0,$true,$false,$false)
    Check $first.Count 2 'active startup both enabled'
    foreach ($page in $first) { $s.Complete($page,0) }
    Check ($s.Select(3599999,$true,$false,$false).Count) 0 'no early open'
    Check ($s.Select(3600000,$true,$false,$false).Count) 1 '60-minute page only'
    Check ($s.Select(3600000,$false,$false,$false).Count) 0 'idle holds due page'
    Check ($s.DueCount(3600000)) 1 'one pending, 120-minute page not due'
    $returnAt = 5400000L
    $due = $s.Select($returnAt,$true,$false,$false)
    Check $due.Count 1 'return before other page due opens only overdue page'
    Check $due[0].Spec.Url $b.Url 'correct due URL'
    $s.Complete($due[0],$returnAt)
    Check $s.Pages[0].DueMs 7200000 'unaffected page keeps deadline'
    Check $s.Pages[1].DueMs 9000000 'return resets only executed page'
    $late = 36000000L
    Check ($s.Select($late,$false,$false,$false).Count) 0 'many hours away still no requests'
    Check ($s.DueCount($late)) 2 'overdue count bounded by number of pages'
    foreach ($page in $s.Select($late,$true,$false,$false)) { $s.Complete($page,$late) }
    Check ($s.DueCount($late)) 0 'no burst or backlog after return'
    Check $s.Pages[0].DueMs ($late+7200000) '120-minute rebase'
    Check $s.Pages[1].DueMs ($late+3600000) '60-minute rebase'
    Check ($s.Select(($late+9000000),$true,$true,$false).Count) 0 'manual pause blocks auto'
    Check ($s.Select($late,$false,$true,$true).Count) 2 'manual allowed while paused'
    $s.Reset($late+1000)
    Check ($s.DueCount($late+1000)) 0 'manual resume resets, no catch-up'
    $r = Plan @($b,$a,$c) ($late+2000) $false $s
    Check $r.Pages[0].DueMs $s.Pages[1].DueMs 'reorder preserves unchanged schedule'
    $changed = Spec $b.Url 15
    $r2 = Plan @($changed,$a,(Spec $c.Url 5)) ($late+3000) $false $r
    Check $r2.Pages[0].DueMs ($late+3000+900000) 'period change rebases only that row'
    Check $r2.Pages[1].DueMs $r.Pages[1].DueMs 'unmodified row retained on reload'
    Check $r2.Pages[2].DueMs ($late+3000+300000) 're-enabled row starts full period'
    $r3 = Plan @((Spec $a.Url 0)) ($late+4000) $false $r2
    Check $r3.EnabledCount 0 'all rows can be disabled'
    Check ($r3.Select(($late+99999999),$true,$false,$true).Count) 0 'disabled row never opens even manual'
    $empty = Plan @() 0 $true
    Check $empty.Pages.Count 0 'empty Pages supported'
    $dup = Plan @($a,$a) 0 $true
    Check ($dup.Select(0,$true,$false,$false).Count) 2 'duplicate URLs keep separate rows'
    $noStart = Plan @($a,$b) 0 $false
    Check ($noStart.DueCount(0)) 0 'OpenOnStart=false waits full period'
    # Deterministic tests of exact activity tracker (no real waiting or input).
    $t = [RoundCheckWebpage.ActivityTracker]::new()
    Check ($t.Observe(10000,10000,10000,5)) $true 'initial user present'
    Check ($t.Observe(309999,309999,10000,5)) $true 'just below idle threshold'
    Check ($t.Observe(310000,310000,10000,5)) $false 'idle threshold inclusive'
    Check ($t.Observe(900000,900000,900000,5)) $true 'fresh input resumes'
    $t = [RoundCheckWebpage.ActivityTracker]::new()
    Check ($t.Observe(10000,10000,10000,5)) $true 'before sleep'
    Check ($t.Observe(70000,10010,10000,5)) $false 'auto wake without fresh input held even under threshold'
    Check ($t.Observe(71000,11010,71000,5)) $true 'fresh input after wake releases gate'
    $t = [RoundCheckWebpage.ActivityTracker]::new()
    Check ($t.Observe(10000,10000,10000,5)) $true 'before user wake'
    Check ($t.Observe(70000,10010,70000,5)) $true 'wake accompanied by fresh input allowed'
    $t = [RoundCheckWebpage.ActivityTracker]::new()
    Check ($t.Observe(10000,10000,10000,5)) $true 'before sleep with pre-suspend input'
    Check ($t.Observe(70000,10010,10005,5)) $false 'pre-suspend input does not count as wake activity'
    Check ($t.Observe(71000,11010,71000,5)) $true 'input after pre-suspend race releases gate'
    $t = [RoundCheckWebpage.ActivityTracker]::new()
    Check ($t.Observe(4294967280L,4294967280L,[uint32]4294967280L,1)) $true 'pre-wrap'
    Check ($t.Observe(4294967310L,4294967310L,[uint32]4294967280L,1)) $true '32-bit tick wraps safely'
    Check ($t.Observe(4295027280L,4295027280L,[uint32]4294967280L,1)) $false 'idle threshold survives wrap'
    Check ($t.Observe(4295027281L,4295027281L,[uint32]59985,1)) $true 'new input after wrap'
    $t = [RoundCheckWebpage.ActivityTracker]::new()
    Check ($t.Observe(600000,600000,0,0)) $true 'IdleMinutes=0 disables inactivity timeout'
    # Real JSON parser and one-time migration tests, with isolated temp files.
    $temp = Join-Path ([IO.Path]::GetTempPath()) ('RoundCheckWebpage-test-' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($temp)
    $path = Join-Path $temp 'Configuration.json'
    function Write-TestJson([string]$Text) { [IO.File]::WriteAllText($path,$Text,[Text.UTF8Encoding]::new($false)) }
    Write-TestJson '{"OpenOnStart":false,"IdleMinutes":5,"Pages":[{"PeriodMinutes":120,"URL":"www.example.com/a?x=1&y=2#frag"},{"PeriodMinutes":0,"URL":""},{"PeriodMinutes":null,"URL":"draft"},{"PeriodMinutes":"","URL":"https://b.example/"},{"URL":"https://c.example/"}]}'
    $cfg = Read-RcwSettings $path
    Check $cfg.OpenOnStart $false 'boolean preserved'
    Check $cfg.Pages.Count 5 'all rows retained'
    Check $cfg.Pages[0].Url 'https://www.example.com/a?x=1&y=2#frag' 'bare URL normalized, query/fragment preserved'
    Check $cfg.Pages[0].Minutes 120 'period read'
    foreach ($i in 1..4) { Check $cfg.Pages[$i].Minutes 0 "disabled syntax row $i" }
    Write-TestJson '{"Pages":[]}'
    $cfg = Read-RcwSettings $path
    Check $cfg.Pages.Count 0 'empty JSON array'
    Check $cfg.IdleMinutes 5 'default idle minutes'
    Check $cfg.OpenOnStart $true 'default immediate startup'
    Write-TestJson '{"Pages":[{"PeriodMinutes":1,"URL":"https://example.com/"}]}'
    Check (Read-RcwSettings $path).Pages.Count 1 'single JSON array row'
    foreach ($bad in @('{"Pages":null}','{"Pages":{}}','{"Pages":[] ,"IdleMinutes":-1}','{"Pages":[],"OpenOnStart":"false"}','{"Pages":[{"PeriodMinutes":1.5,"URL":"https://example.com/"}]}','{"Pages":[{"PeriodMinutes":1,"URL":"file:///C:/test"}]}','{"Pages":[{"PeriodMinutes":1,"URL":""}]}','{"Pages":[],"IdleMinute":5}','{"Pages":[', '[{"Pages":[]}]')) {
        Write-TestJson $bad
        Reject { Read-RcwSettings $path } "reject malformed settings: $bad"
    }
    [IO.File]::Delete($path)
    $legacy = Join-Path $temp 'Configuration.txt'
    [IO.File]::WriteAllText($legacy,"IntervalMinutes=60`nOpenOnStart=false`nhttps://a.example/?x=1&y=2`n# https://b.example/`n")
    $hash = (Get-FileHash -LiteralPath $legacy).Hash
    Import-RcwLegacyConfig $path
    $cfg = Read-RcwSettings $path
    Check $cfg.Pages[0].Minutes 60 'v2 period migrated'
    Check $cfg.Pages[1].Minutes 0 'v2 commented URL retained disabled'
    Check $cfg.OpenOnStart $false 'v2 startup flag migrated'
    Check (Get-FileHash -LiteralPath $legacy).Hash $hash 'v2 original untouched'
    [IO.File]::Delete($path); [IO.File]::Delete($legacy)
    $ini = Join-Path $temp 'Config.ini'
    [IO.File]::WriteAllText($ini,"IntervalMinutes=30`nOpenOnStart=true`nUrl1Enabled=true`nUrl1=https://a.example/`nUrl2Enabled=false`nUrl2=https://b.example/`n")
    Import-RcwLegacyConfig $path
    $cfg = Read-RcwSettings $path
    Check $cfg.Pages[0].Minutes 30 'v1 migrated'
    Check $cfg.Pages[1].Minutes 0 'v1 disabled row retained'
    # Native image-loader tests use only generated files in the test temp directory.
    $iconDir = Join-Path $temp 'icons'
    [void][IO.Directory]::CreateDirectory($iconDir)
    Check ($null -eq [RoundCheckWebpage.TrayIconSource]::Read($iconDir)) $true 'missing image permits fallback'
    $pngPath = Join-Path $iconDir 'Icon.png'
    $rawPath = Join-Path $iconDir 'Icon'
    $bmp = [System.Drawing.Bitmap]::new(128,64,[System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $g.Clear([System.Drawing.Color]::Transparent)
            $g.FillRectangle([System.Drawing.Brushes]::Red, 16, 0, 96, 64)
        } finally { $g.Dispose() }
        $bmp.Save($pngPath,[System.Drawing.Imaging.ImageFormat]::Png)
    } finally { $bmp.Dispose() }
    [IO.File]::Copy($pngPath,$rawPath)
    $source = [RoundCheckWebpage.TrayIconSource]::Read($iconDir)
    Check $source.FileName 'Icon.png' 'PNG takes priority over extensionless file'
    # Rename/delete before creating icons; tests that source is cached and file not locked.
    [IO.File]::Move($pngPath,(Join-Path $iconDir 'original.png'))
    foreach ($size in @(16,24,32,48,64)) {
        $icon = $source.CreateIcon($size)
        try {
            Check $icon.Width $size "icon width $size"
            Check $icon.Height $size "icon height $size"
            $render = $icon.ToBitmap()
            try {
                Check ($render.GetPixel(0,0).A) 0 "transparent outer padding $size"
                Check ($render.GetPixel(0,[int]($size/2)).A) 0 "transparent source area $size"
                Check ($render.GetPixel([int]($size/2),[int]($size/2)).A) 255 "opaque center $size"
                Check ($render.GetPixel([int]($size/2),[int]($size/2)).R -ge 240) $true "red center preserved $size"
            } finally { $render.Dispose() }
        } finally { $icon.Dispose() }
    }
    $source = [RoundCheckWebpage.TrayIconSource]::Read($iconDir)
    Check $source.FileName 'Icon' 'extensionless PNG recognized'
    $icon = $source.CreateIcon(32)
    try {
        Check $icon.Width 32 'extensionless PNG decoded'
        $icoPath = Join-Path $iconDir 'Icon.ico'
        $stream = [IO.File]::Create($icoPath)
        try { $icon.Save($stream) } finally { $stream.Dispose() }
    } finally { $icon.Dispose() }
    $nativeIcon = [RoundCheckWebpage.TrayIconSource]::Read($iconDir)
    Check $nativeIcon.FileName 'Icon.ico' 'native ICO priority'
    $icon = $nativeIcon.CreateIcon(32)
    try { Check $icon.Width 32 'native ICO decodes' } finally { $icon.Dispose() }
    [IO.File]::Delete($icoPath)
    [IO.File]::WriteAllText($rawPath,'not an image')
    $broken = [RoundCheckWebpage.TrayIconSource]::Read($iconDir)
    Reject { $broken.CreateIcon(32) } 'broken image rejected'
    [IO.File]::Delete($rawPath)
    Check ($null -eq [RoundCheckWebpage.TrayIconSource]::Read($iconDir)) $true 'deleted image permits fallback'
    $preferred = [RoundCheckWebpage.TrayIconSource]::PreferredSize()
    Check ($preferred -ge 16 -and $preferred -le 256) $true 'native tray size in supported range'
    $native = [RoundCheckWebpage.WindowsActivity]::new()
    $sample = $native.Sample(5)
    Write-Host "Native probe: $($sample.State); idle ms=$($sample.IdleMs) (interpret in current desktop; not a lock/sleep test)"
    Write-Host "ALL $script:Tests ASSERTIONS PASSED. Browser and tray still require manual acceptance." -ForegroundColor Green
} catch {
    Write-Host $_.Exception.ToString() -ForegroundColor Red
    exit 1
} finally {
    if ($null -ne $temp -and [IO.Directory]::Exists($temp)) { [IO.Directory]::Delete($temp,$true) }
}
