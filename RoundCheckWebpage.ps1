# RoundCheckWebpage v3.0.0
# Windows PowerShell 5.1 / .NET Framework / WinForms / Win32 API
# Source-only, no EXE, no AutoHotkey dependency.
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$script:Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:ConfigPath = Join-Path $script:Root 'Configuration.json'
$script:LogPath = Join-Path (Join-Path $script:Root '_Logs') 'error.log'
$script:RunMutex = $null
$script:StopRequest = $null
$script:LockOwned = $false
$script:AppContext = $null
$script:Tray = $null
$script:TrayMenu = $null
$script:PulseTimer = $null
$script:Settings = $null
$script:Schedule = $null
$script:Activity = $null
$script:LastManualMs = -5000L
$script:Presence = 'Unknown'
$script:LastPulseError = ''
$script:Opening = $false
$script:Paused = $false
$script:DpiStatus = 'Unknown'
$script:ExitCode = 0

function Write-Diagnostic {
    param([string]$Text)
    try {
        [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $script:LogPath))
        $record = '[' + [DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss') + '] ' + $Text + [Environment]::NewLine
        [System.IO.File]::AppendAllText($script:LogPath, $record, [System.Text.Encoding]::UTF8)
    }
    catch {
        # Logging is best-effort; UI errors also notify the user.
    }
}

function Enable-PerMonitorV2Dpi {
    # Must execute on the STA thread before WinForms creates any HWND.
    Add-Type -Language CSharp -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class RoundCheckWebpageDpi {
    private static readonly IntPtr Pmv2 = new IntPtr(-4);
    [DllImport("user32.dll", SetLastError=true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll", SetLastError=true)]
    private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")]
    private static extern IntPtr GetThreadDpiAwarenessContext();
    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool AreDpiAwarenessContextsEqual(IntPtr first, IntPtr second);

    public static string Enable() {
        try {
            bool processSet = SetProcessDpiAwarenessContext(Pmv2);
            if (!processSet) {
                // The powershell.exe manifest may have already set process-wide DPI.
                // Set the tray UI thread to PMv2 when process-level change is denied.
                SetThreadDpiAwarenessContext(Pmv2);
            }
            return AreDpiAwarenessContextsEqual(GetThreadDpiAwarenessContext(), Pmv2)
                ? "PerMonitorV2" : "Unavailable";
        }
        catch (EntryPointNotFoundException) { return "Unavailable (older Windows)"; }
        catch (DllNotFoundException) { return "Unavailable (user32.dll)"; }
    }
}
'@
    return [RoundCheckWebpageDpi]::Enable()
}

function Get-InstanceNames {
    param([string]$ScriptFile, [string]$Prefix)
    $fullPath = [System.IO.Path]::GetFullPath((Join-Path $script:Root $ScriptFile)).ToLowerInvariant()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $hashBytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($fullPath)) }
    finally { $sha.Dispose() }
    $hex = [BitConverter]::ToString($hashBytes).Replace('-', '').Substring(0, 24)
    $mutexName = 'Local\' + $Prefix + '_' + $hex
    $stopName = 'Local\' + $Prefix + '_Stop_' + $hex
    return @($mutexName, $stopName)
}

function Acquire-SingleInstance {
    $names = Get-InstanceNames 'RoundCheckWebpage.ps1' 'RoundCheckWebpage'
    $script:RunMutex = [System.Threading.Mutex]::new($false, [string]$names[0])
    $script:StopRequest = [System.Threading.EventWaitHandle]::new($false, [System.Threading.EventResetMode]::AutoReset, [string]$names[1])
    try { $script:LockOwned = $script:RunMutex.WaitOne(0) }
    catch [System.Threading.AbandonedMutexException] { $script:LockOwned = $true }
    if (-not $script:LockOwned) {
        [void]$script:StopRequest.Set()
        try { $script:LockOwned = $script:RunMutex.WaitOne(8000) }
        catch [System.Threading.AbandonedMutexException] { $script:LockOwned = $true }
        if (-not $script:LockOwned) {
            throw '旧版 RoundCheckWebpage 实例在 8 秒内没有退出。本次启动已取消，以防出现多个定时器。'
        }
    }
    # Consume any stale auto-reset stop signal after taking ownership.
    [void]$script:StopRequest.WaitOne(0)
}

function Stop-LegacyInSameFolder {
    # v1 uses a different mutex prefix and filename. We can safely signal it only
    # when it belongs to the SAME physical directory. Different folders need manual exit.
    $names = Get-InstanceNames 'Round_Check_GT_Ticket.ps1' 'RoundCheckGT'
    $oldMutex = $null
    $oldStop = $null
    $ownedOld = $false
    try {
        try { $oldMutex = [System.Threading.Mutex]::OpenExisting([string]$names[0]) }
        catch [System.Threading.WaitHandleCannotBeOpenedException] { return }
        try { $ownedOld = $oldMutex.WaitOne(0) }
        catch [System.Threading.AbandonedMutexException] { $ownedOld = $true }
        if ($ownedOld) { return } # Legacy mutex exists but is no longer owned.
        try { $oldStop = [System.Threading.EventWaitHandle]::OpenExisting([string]$names[1]) }
        catch [System.Threading.WaitHandleCannotBeOpenedException] {
            throw '检测到旧 v1 进程，但找不到其退出事件。请手动退出旧版后重试。'
        }
        [void]$oldStop.Set()
        try { $ownedOld = $oldMutex.WaitOne(8000) }
        catch [System.Threading.AbandonedMutexException] { $ownedOld = $true }
        if (-not $ownedOld) {
            throw '同目录旧版 v1.0.0 在 8 秒内没有退出。请先从旧版托盘退出。'
        }
    }
    finally {
        if ($ownedOld -and $null -ne $oldMutex) {
            try { $oldMutex.ReleaseMutex() } catch { }
        }
        if ($null -ne $oldStop) { $oldStop.Dispose() }
        if ($null -ne $oldMutex) { $oldMutex.Dispose() }
    }
}

function Show-TrayError {
    param([string]$Summary, [string]$Details)
    Write-Diagnostic ($Summary + ' | ' + $Details)
    if ($null -ne $script:Tray) {
        try {
            $message = $Details
            if ($message.Length -gt 230) { $message = $message.Substring(0, 230) + '...' }
            $script:Tray.ShowBalloonTip(6000, $Summary, $message, [System.Windows.Forms.ToolTipIcon]::Error)
        }
        catch { }
    }
}

function Get-NowMs { return [RoundCheckWebpage.WindowsActivity]::NowMs() }
function Get-Presence {
    $sample = $script:Activity.Sample($script:Settings.IdleMinutes)
    $script:Presence = $sample.State
    return $sample.Active
}
function Update-TrayUi {
    if ($null -eq $script:Tray) { return }
    $status = if ($script:Paused) { '手动暂停' } else {
        switch ($script:Presence) {
            'Active' { '运行中' }
            'Idle' { '自动休眠' }
            'Locked' { '桌面不可用' }
            default { '活动状态未知' }
        }
    }
    $count = $script:Schedule.EnabledCount
    $due = $script:Schedule.DueCount((Get-NowMs))
    $summary = "状态：$status | 启用 $count | 到期 $due"
    if ($script:StatusItem.Text -ne $summary) { $script:StatusItem.Text = $summary }
    $pauseText = if ($script:Paused) { '恢复定时打开' } else { '暂停定时打开' }
    if ($script:PauseItem.Text -ne $pauseText) { $script:PauseItem.Text = $pauseText }
    $icon = if ($script:Paused) { [System.Drawing.SystemIcons]::Warning } elseif ($script:Presence -eq 'Active') { [System.Drawing.SystemIcons]::Application } else { [System.Drawing.SystemIcons]::Information }
    if ($script:Tray.Icon -ne $icon) { $script:Tray.Icon = $icon }
    $tip = "RoundCheckWebpage | $status | $count URL | $due due"
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0,63) }
    if ($script:Tray.Text -ne $tip) { $script:Tray.Text = $tip }
    $script:RunNowItem.Enabled = ($count -gt 0)
}
function Update-PageMenu {
    $items = $script:PageMenu.DropDownItems
    # Clear() alone does not dispose the old ToolStripItem objects.
    while ($items.Count -gt 0) { $item = $items[0]; $items.RemoveAt(0); $item.Dispose() }
    $now = Get-NowMs
    $index = 0
    foreach ($page in $script:Schedule.Pages) {
        $index++
        $label = if ($page.Spec.Minutes -eq 0) { '禁用' }
        elseif ($page.DueMs -le $now) { '已到期 / 待打开' }
        else { '剩余 ' + [Math]::Ceiling(($page.DueMs - $now) / 60000.0) + ' min' }
        $url = $page.Spec.Url
        if ($url.Length -gt 90) { $url = $url.Substring(0,87) + '...' }
        $item = $items.Add("$index. [$label] $url")
        $item.ToolTipText = $page.Spec.Url
        $item.Enabled = $false
    }
    if ($items.Count -eq 0) { $item = $items.Add('没有网页'); $item.Enabled = $false }
}
function Invoke-OpenPages {
    param([bool]$Manual = $false)
    if ($script:Opening) { return }
    if ($Manual) {
        $now = Get-NowMs
        if (($now - $script:LastManualMs) -lt 2000L) { return }
        $script:LastManualMs = $now
    }
    $script:Opening = $true
    try {
        $active = Get-Presence
        # Manual actions remain allowed while manually paused, as in v2.
        $targets = $script:Schedule.Select((Get-NowMs), $active, $script:Paused, $Manual)
        $errors = New-Object 'System.Collections.Generic.List[string]'
        foreach ($page in $targets) {
            if ($script:StopRequest.WaitOne(0)) { $script:AppContext.ExitThread(); break }
            if (-not $Manual -and ($script:Paused -or -not (Get-Presence))) { break }
            try {
                $startInfo = New-Object System.Diagnostics.ProcessStartInfo
                $startInfo.FileName = $page.Spec.Url
                $startInfo.UseShellExecute = $true
                $process = [System.Diagnostics.Process]::Start($startInfo)
                if ($null -ne $process) { $process.Dispose() }
            } catch { $errors.Add("$($page.Spec.Url) ： $($_.Exception.Message)") }
            finally { $script:Schedule.Complete($page, (Get-NowMs)) }
        }
        if ($errors.Count -gt 0) { Show-TrayError '部分网址打开失败' ($errors -join ' | ') }
    } finally { $script:Opening = $false; Update-TrayUi }
}
function Start-TrayApp {
    $script:Activity = [RoundCheckWebpage.WindowsActivity]::new()
    $script:Schedule = [RoundCheckWebpage.Scheduler]::new($script:Settings.Pages, (Get-NowMs), $script:Settings.OpenOnStart, $null)
    $script:AppContext = New-Object System.Windows.Forms.ApplicationContext
    $script:TrayMenu = New-Object System.Windows.Forms.ContextMenuStrip
    $script:StatusItem = $script:TrayMenu.Items.Add('状态：启动中')
    $script:StatusItem.Enabled = $false
    $script:PageMenu = $script:TrayMenu.Items.Add('各网页计时状态')
    $script:PageMenu.add_DropDownOpening({ try { Update-PageMenu } catch { Show-TrayError '读取计时状态失败' $_.Exception.Message } })
    # A placeholder makes the submenu accessible before its first opening.
    [void]$script:PageMenu.DropDownItems.Add('读取中')
    [void]$script:TrayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
    $script:RunNowItem = $script:TrayMenu.Items.Add('立即打开全部启用网址')
    $script:PauseItem = $script:TrayMenu.Items.Add('暂停定时打开')
    [void]$script:TrayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
    $script:ReloadItem = $script:TrayMenu.Items.Add('重新读取 Configuration.json')
    $script:EditItem = $script:TrayMenu.Items.Add('用记事本编辑 Configuration.json')
    [void]$script:TrayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
    $script:ExitItem = $script:TrayMenu.Items.Add('退出 RoundCheckWebpage')
    $script:Tray = New-Object System.Windows.Forms.NotifyIcon
    $script:Tray.ContextMenuStrip = $script:TrayMenu
    [void](Get-Presence)
    Update-TrayUi
    $script:RunNowItem.add_Click({ try { Invoke-OpenPages $true } catch { Show-TrayError '手动打开网页失败' $_.Exception.Message } })
    $script:Tray.add_DoubleClick({ try { Invoke-OpenPages $true } catch { Show-TrayError '双击打开网页失败' $_.Exception.Message } })
    $script:PauseItem.add_Click({
        try {
            $script:Paused = -not $script:Paused
            if (-not $script:Paused) { $script:Schedule.Reset((Get-NowMs)) }
            Update-TrayUi
        } catch { Show-TrayError '暂停或恢复失败' $_.Exception.Message }
    })
    $script:ReloadItem.add_Click({
        try {
            $newSettings = Read-RcwSettings $script:ConfigPath
            $newSchedule = [RoundCheckWebpage.Scheduler]::new($newSettings.Pages, (Get-NowMs), $false, $script:Schedule)
            # Both objects constructed successfully before replacement; invalid JSON changes nothing.
            $script:Settings = $newSettings
            $script:Schedule = $newSchedule
            Update-TrayUi
            $script:Tray.ShowBalloonTip(2500, '配置已更新', '未变更的计时保留；新建或变更周期的网页重新计时。', [System.Windows.Forms.ToolTipIcon]::Info)
        } catch { Show-TrayError '配置更新失败（继续使用原设置）' $_.Exception.Message }
    })
    $script:EditItem.add_Click({
        try {
            $startInfo = New-Object System.Diagnostics.ProcessStartInfo
            $startInfo.FileName = Join-Path $env:WINDIR 'System32\notepad.exe'
            $startInfo.Arguments = '"' + $script:ConfigPath + '"'
            $startInfo.UseShellExecute = $true
            $proc = [System.Diagnostics.Process]::Start($startInfo)
            if ($null -ne $proc) { $proc.Dispose() }
        } catch { Show-TrayError '打开配置文件失败' $_.Exception.Message }
    })
    $script:ExitItem.add_Click({ $script:AppContext.ExitThread() })
    $script:PulseTimer = New-Object System.Windows.Forms.Timer
    $script:PulseTimer.Interval = 500
    $script:PulseTimer.add_Tick({
        try {
            if ($script:StopRequest.WaitOne(0)) { $script:AppContext.ExitThread(); return }
            $active = Get-Presence
            if ($active -and -not $script:Paused -and $script:Schedule.DueCount((Get-NowMs)) -gt 0) { Invoke-OpenPages }
            Update-TrayUi
            $script:LastPulseError = ''
        } catch {
            # A persistent native/API failure must not generate two notifications per second.
            $message = $_.Exception.Message
            $script:Presence = 'Unknown'
            if ($script:LastPulseError -ne $message) { $script:LastPulseError = $message; Show-TrayError '定时检查失败' $message }
            try { Update-TrayUi } catch { }
        }
    })
    $script:Tray.Visible = $true
    Stop-LegacyInSameFolder
    if ($script:DpiStatus -ne 'PerMonitorV2') { Show-TrayError 'DPI 警告' "Per-Monitor V2 未启用：$script:DpiStatus。" }
    # Run first tick via the message loop, including startup when inactive (held until activity).
    $script:PulseTimer.Start()
    [System.Windows.Forms.Application]::Run($script:AppContext)
}
try {
    $script:DpiStatus = Enable-PerMonitorV2Dpi
    # Check configuration BEFORE asking an existing good instance to exit.
    $sources = @((Join-Path $script:Root 'Scheduler.cs'), (Join-Path $script:Root 'WindowsActivity.cs'))
    Add-Type -Path $sources -ErrorAction Stop
    . (Join-Path $script:Root 'Settings.ps1')
    Import-RcwLegacyConfig $script:ConfigPath
    $script:Settings = Read-RcwSettings $script:ConfigPath
    Acquire-SingleInstance
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    Add-Type -AssemblyName System.Drawing -ErrorAction Stop
    Start-TrayApp
}
catch {
    $script:ExitCode = 1
    Write-Diagnostic ('Fatal: ' + $_.Exception.ToString())
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        [void][System.Windows.Forms.MessageBox]::Show(
            "RoundCheckWebpage 启动失败：`r`n`r`n" + $_.Exception.Message + "`r`n`r`n详情：_Logs\error.log",
            'RoundCheckWebpage v3.0.0',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error)
    }
    catch { [Console]::Error.WriteLine($_.Exception.ToString()) }
}
finally {
    if ($null -ne $script:PulseTimer) {
        try { $script:PulseTimer.Stop(); $script:PulseTimer.Dispose() } catch { }
    }
    if ($null -ne $script:Tray) {
        try { $script:Tray.Visible = $false; $script:Tray.Dispose() } catch { }
    }
    if ($null -ne $script:TrayMenu) {
        try { $script:TrayMenu.Dispose() } catch { }
    }
    if ($null -ne $script:AppContext) {
        try { $script:AppContext.Dispose() } catch { }
    }
    if ($null -ne $script:StopRequest) {
        try { $script:StopRequest.Dispose() } catch { }
    }
    if ($null -ne $script:RunMutex) {
        if ($script:LockOwned) { try { $script:RunMutex.ReleaseMutex() } catch { } }
        try { $script:RunMutex.Dispose() } catch { }
    }
}

if ($script:ExitCode -ne 0) { exit $script:ExitCode }
