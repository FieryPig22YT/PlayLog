function Open-PlaylogWindow {
    $exe = Join-Path $script:Root 'Playlog.exe'
    if (Test-Path -LiteralPath $exe) {
        Start-Process -FilePath $exe -WorkingDirectory $script:Root | Out-Null
        return
    }
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show('Playlog.exe is missing. Reinstall Playlog, then open it again.', 'Playlog') | Out-Null
}

function Close-PlaylogWindow {
    $profile = Join-Path $script:Root 'data\app-window'
    Get-CimInstance Win32_Process -Filter "Name = 'msedge.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.CommandLine -and $_.CommandLine.Contains($profile)) {
            Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-StartupLink {
    Join-Path ([Environment]::GetFolderPath('Startup')) 'Playlog.lnk'
}

function Set-PlaylogStartup {
    param([bool]$Enabled)
    $link = Get-StartupLink
    if (-not $Enabled) {
        if (Test-Path -LiteralPath $link) { Remove-Item -LiteralPath $link -Force }
        return
    }
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($link)
    $exe = Join-Path $script:Root 'Playlog.exe'
    if (Test-Path -LiteralPath $exe) {
        $shortcut.TargetPath = $exe
        $shortcut.Arguments = '--background'
    } else {
        $shortcut.TargetPath = Join-Path $env:SystemRoot 'System32\wscript.exe'
        $shortcut.Arguments = "//nologo `"$(Join-Path $script:Root 'Start-Playlog.vbs')`""
    }
    $shortcut.WorkingDirectory = $script:Root
    $shortcut.WindowStyle = 7
    $shortcut.Description = 'Playlog'
    $shortcut.Save()
}

function Wait-PlaylogPort {
    param([int]$Tries = 160)
    for ($i = 0; $i -lt $Tries; $i++) {
        $client = $null
        try {
            $client = New-Object System.Net.Sockets.TcpClient
            $client.Connect('127.0.0.1', 48123)
            return $true
        } catch {
            Start-Sleep -Milliseconds 250
        } finally {
            if ($client) { $client.Close() }
        }
    }
    return $false
}

function Start-PlaylogServerProcess {
    $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arg = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$(Join-Path $script:Root 'Start-Playlog.ps1')`" -server"
    $script:ServerProcess = Start-Process -FilePath $exe -ArgumentList $arg -WindowStyle Hidden -PassThru
}

function Stop-PlaylogServerProcess {
    try {
        Invoke-RestMethod -Uri 'http://127.0.0.1:48123/api/shutdown' -Method POST -TimeoutSec 5 | Out-Null
    } catch {}
    if ($script:ServerProcess -and -not $script:ServerProcess.HasExited) {
        if (-not $script:ServerProcess.WaitForExit(4000)) {
            Stop-Process -Id $script:ServerProcess.Id -Force -ErrorAction SilentlyContinue
        }
    }
}

function Start-PlaylogTray {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $created = $false
    $mutex = New-Object System.Threading.Mutex($true, 'Local\PlaylogTray', [ref]$created)
    if (-not $created) {
        if (Wait-PlaylogPort 8) {
            Open-PlaylogWindow
            return
        }
        # Mutex held but tracker dead — reclaim so tray/host is not a silent no-op.
        Get-Process -Name Playlog -ErrorAction SilentlyContinue | ForEach-Object {
            try { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue } catch {}
        }
        Start-Sleep -Milliseconds 500
        try { $mutex.Dispose() } catch {}
        $created = $false
        $mutex = New-Object System.Threading.Mutex($true, 'Local\PlaylogTray', [ref]$created)
        if (-not $created) {
            [System.Windows.Forms.MessageBox]::Show('Playlog is already starting. If the window stays blank, quit it from the tray and open Playlog again.', 'Playlog') | Out-Null
            return
        }
    }

    $already = Wait-PlaylogPort 2
    if (-not $already) { Start-PlaylogServerProcess }
    if (-not (Wait-PlaylogPort 160)) {
        if ($script:ServerProcess -and $script:ServerProcess.HasExited) {
            Start-PlaylogServerProcess
            if (Wait-PlaylogPort 160) { $already = $true }
        }
        if (-not (Wait-PlaylogPort 1)) {
            [System.Windows.Forms.MessageBox]::Show('Playlog could not start its tracker. Close any other Playlog window and try again. See data\tracker-start.log.', 'Playlog') | Out-Null
            return
        }
    }

    $wantStartup = $true
    $library = Join-Path $script:Root 'data\library.json'
    if (Test-Path -LiteralPath $library) {
        try {
            $saved = Get-Content -LiteralPath $library -Raw -Encoding UTF8 | ConvertFrom-Json
            $names = @($saved.settings.PSObject.Properties.Name)
            if ($names -contains 'launchAtLogin') { $wantStartup = [bool]$saved.settings.launchAtLogin }
        } catch {}
    }
    Set-PlaylogStartup $wantStartup
    $flag = $(if ($wantStartup) { 'true' } else { 'false' })
    try {
        Invoke-RestMethod -Uri 'http://127.0.0.1:48123/api/startup' -Method POST -ContentType 'application/json' -Body ("{`"enabled`":$flag}") -TimeoutSec 4 | Out-Null
    } catch {}

    $iconPath = Join-Path $script:Root 'web\icon.png'
    if (Test-Path -LiteralPath $iconPath) {
        $bitmap = New-Object System.Drawing.Bitmap $iconPath
    } else {
        $bitmap = New-Object System.Drawing.Bitmap 32, 32
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.SmoothingMode = 'AntiAlias'
        $graphics.Clear([System.Drawing.Color]::FromArgb(255, 223, 242, 90))
        $graphics.Dispose()
    }
    $small = New-Object System.Drawing.Bitmap 32, 32
    $draw = [System.Drawing.Graphics]::FromImage($small)
    $draw.SmoothingMode = 'AntiAlias'
    $draw.InterpolationMode = 'HighQualityBicubic'
    $draw.DrawImage($bitmap, 0, 0, 32, 32)
    $draw.Dispose()
    $icon = [System.Drawing.Icon]::FromHandle($small.GetHicon())

    $notify = New-Object System.Windows.Forms.NotifyIcon
    $notify.Icon = $icon
    $notify.Text = 'Playlog'
    $notify.Visible = $true

    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $openItem = $menu.Items.Add('Open Playlog')
    $openItem.Add_Click({ Open-PlaylogWindow }.GetNewClosure())
    $restartItem = $menu.Items.Add('Restart Playlog')
    $restartItem.Add_Click({
        try {
            Invoke-RestMethod -Uri 'http://127.0.0.1:48123/api/restart' -Method POST -TimeoutSec 4 | Out-Null
        } catch {}
    }.GetNewClosure())
    $bootItem = New-Object System.Windows.Forms.ToolStripMenuItem 'Start with Windows'
    $bootItem.CheckOnClick = $true
    $bootItem.Checked = $wantStartup
    $bootItem.Add_Click({
        Set-PlaylogStartup $bootItem.Checked
        $flag = $(if ($bootItem.Checked) { 'true' } else { 'false' })
        try {
            Invoke-RestMethod -Uri 'http://127.0.0.1:48123/api/startup' -Method POST -ContentType 'application/json' -Body ("{`"enabled`":$flag}") -TimeoutSec 4 | Out-Null
        } catch {}
    }.GetNewClosure())
    [void]$menu.Items.Add($bootItem)
    $quitItem = $menu.Items.Add('Quit')
    $context = New-Object System.Windows.Forms.ApplicationContext
    $quitItem.Add_Click({
        $notify.Visible = $false
        Close-PlaylogWindow
        Stop-PlaylogServerProcess
        $context.ExitThread()
    }.GetNewClosure())
    $sessionItem = New-Object System.Windows.Forms.ToolStripMenuItem
    $sessionItem.Enabled = $false
    $sessionItem.Visible = $false
    $sessionSeparator = New-Object System.Windows.Forms.ToolStripSeparator
    $sessionSeparator.Visible = $false
    $menu.Items.Insert(0, $sessionItem)
    $menu.Items.Insert(1, $sessionSeparator)

    $trayState = @{ Request = $null; Pending = $null; Started = [datetime]::MinValue }
    $trayTimer = New-Object System.Windows.Forms.Timer
    $trayTimer.Interval = 3000
    $trayTimer.Add_Tick({
        try {
            if ($trayState.Request) {
                $request = $trayState.Request
                if (-not $trayState.Pending.IsCompleted) {
                    if (((Get-Date) - $trayState.Started).TotalSeconds -lt 5) { return }
                    $request.Abort()
                }
                $tooltip = 'Playlog'
                $session = ''
                try {
                    if ($trayState.Pending.IsCompleted) {
                        $response = $request.EndGetResponse($trayState.Pending)
                        try {
                            $reader = New-Object System.IO.StreamReader($response.GetResponseStream(), [System.Text.Encoding]::UTF8)
                            try { $data = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Close() }
                        } finally { $response.Close() }
                        if ($data.playing) {
                            $tooltip = [string]$data.tooltip
                            $session = [string]$data.menu
                        }
                    }
                } catch {}
                $trayState.Request = $null
                $trayState.Pending = $null
                if (-not $tooltip) { $tooltip = 'Playlog' }
                if ($tooltip.Length -gt 63) { $tooltip = $tooltip.Substring(0, 63) }
                if ($notify.Text -ne $tooltip) { $notify.Text = $tooltip }
                $sessionItem.Text = 'Session: ' + $session.Replace('&', '&&')
                $sessionItem.Visible = [bool]$session
                $sessionSeparator.Visible = [bool]$session
                return
            }
            if (((Get-Date) - $trayState.Started).TotalSeconds -lt 15) { return }
            $request = [System.Net.HttpWebRequest]::Create('http://127.0.0.1:48123/api/tray')
            $request.Proxy = $null
            $request.Timeout = 3000
            $request.ReadWriteTimeout = 3000
            $trayState.Started = Get-Date
            $trayState.Pending = $request.BeginGetResponse($null, $null)
            $trayState.Request = $request
        } catch {
            try { if ($trayState.Request) { $trayState.Request.Abort() } } catch {}
            $trayState.Request = $null
            $trayState.Pending = $null
        }
    }.GetNewClosure())
    $trayTimer.Start()

    $notify.ContextMenuStrip = $menu
    $notify.Add_DoubleClick({ Open-PlaylogWindow }.GetNewClosure())

    [System.Windows.Forms.Application]::Run($context)
    $trayTimer.Stop()
    $trayTimer.Dispose()
    try { if ($trayState.Request) { $trayState.Request.Abort() } } catch {}
    $notify.Visible = $false
    $notify.Dispose()
    $mutex.ReleaseMutex() | Out-Null
}
