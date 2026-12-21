<#
.SYNOPSIS
  Desktop control panel for Watch-PcAccess.ps1.

.DESCRIPTION
  Starts and stops the PC access watcher, runs a one-cycle scan, opens the
  configuration and log files, and displays watcher, alert, and SMS logs.
#>
[CmdletBinding()]
param(
    [string]$ConfigPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$script:GuiScriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($script:GuiScriptDir)) {
    if ($PSCommandPath) { $script:GuiScriptDir = Split-Path -Parent $PSCommandPath }
    elseif ($MyInvocation.MyCommand.Path) { $script:GuiScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
    else { $script:GuiScriptDir = (Get-Location).Path }
}

if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path $script:GuiScriptDir 'Config.psd1'
}

$script:WatcherScript = Join-Path $script:GuiScriptDir 'Watch-PcAccess.ps1'
$script:WatcherProcess = $null
$script:LogRoot = $null
$script:SelectedLog = 'watcher.log'

function Get-HcGuiConfig {
    if (-not (Test-Path -LiteralPath $ConfigPath)) {
        return $null
    }
    try {
        $config = Import-PowerShellDataFile -LiteralPath $ConfigPath
        $root = [Environment]::ExpandEnvironmentVariables([string]$config.Monitoring.LogRoot)
        if ([string]::IsNullOrWhiteSpace($root)) {
            $root = Join-Path $env:LOCALAPPDATA 'HomeCompliance\pc-access-monitor'
        }
        $script:LogRoot = $root
        return $config
    } catch {
        return $null
    }
}

function Get-HcGuiLogTail {
    param(
        [string]$Name,
        [int]$Tail = 500
    )

    if ([string]::IsNullOrWhiteSpace($script:LogRoot)) {
        Get-HcGuiConfig | Out-Null
    }
    $path = Join-Path $script:LogRoot $Name
    if (-not (Test-Path -LiteralPath $path)) {
        return "Log not found: $path"
    }

    try {
        $lines = @(Get-Content -LiteralPath $path -Tail $Tail -Encoding UTF8 -ErrorAction Stop)
        if ($lines.Count -eq 0) { return "No entries in $Name." }
        return ($lines -join [Environment]::NewLine)
    } catch {
        return "Unable to read $path`: $($_.Exception.Message)"
    }
}

function Update-HcGuiStatus {
    $config = Get-HcGuiConfig
    $machineLabel = if ($config) { [string]$config.MachineLabel } else { 'Unknown' }
    $LabMachine.Text = "Machine: $machineLabel"
    $LabConfig.Text = "Config: $ConfigPath"

    $processRunning = $false
    if ($null -ne $script:WatcherProcess) {
        try {
            $script:WatcherProcess.Refresh()
            $processRunning = -not $script:WatcherProcess.HasExited
        } catch {
            $processRunning = $false
        }
    }

    if ($processRunning) {
        $LabStatus.Text = 'Status: Running'
        $LabStatus.ForeColor = [System.Drawing.Color]::FromArgb(25, 135, 84)
        $BtnStop.Enabled = $true
        $BtnStart.Enabled = $false
    } else {
        $LabStatus.Text = 'Status: Stopped'
        $LabStatus.ForeColor = [System.Drawing.Color]::FromArgb(220, 53, 69)
        $BtnStop.Enabled = $false
        $BtnStart.Enabled = $true
    }

    $statePath = if ($script:LogRoot) { Join-Path $script:LogRoot 'state.json' } else { $null }
    if ($statePath -and (Test-Path -LiteralPath $statePath)) {
        try {
            $state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
            if ($state.ActiveUntil) {
                $until = [datetime]::Parse(
                    [string]$state.ActiveUntil,
                    $null,
                    [System.Globalization.DateTimeStyles]::RoundtripKind
                )
                if ($until.ToUniversalTime() -gt (Get-Date).ToUniversalTime()) {
                    $LabActive.Text = "Active monitoring: until $($until.ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss'))"
                    $LabActive.ForeColor = [System.Drawing.Color]::FromArgb(13, 110, 253)
                } else {
                    $LabActive.Text = 'Active monitoring: inactive'
                    $LabActive.ForeColor = [System.Drawing.Color]::DimGray
                }
            } else {
                $LabActive.Text = 'Active monitoring: inactive'
                $LabActive.ForeColor = [System.Drawing.Color]::DimGray
            }
        } catch {
            $LabActive.Text = 'Active monitoring: unavailable'
            $LabActive.ForeColor = [System.Drawing.Color]::DimGray
        }
    } else {
        $LabActive.Text = 'Active monitoring: unavailable'
        $LabActive.ForeColor = [System.Drawing.Color]::DimGray
    }

    $TxtWatcher.Text = Get-HcGuiLogTail -Name 'watcher.log'
    $TxtAlerts.Text = Get-HcGuiLogTail -Name 'alerts.log'
    $TxtSms.Text = Get-HcGuiLogTail -Name 'sms.log'
}

function Start-HcGuiWatcher {
    if ($null -ne $script:WatcherProcess) {
        try {
            $script:WatcherProcess.Refresh()
            if (-not $script:WatcherProcess.HasExited) { return }
        } catch {}
    }
    if (-not (Test-Path -LiteralPath $WatcherScript)) {
        [System.Windows.Forms.MessageBox]::Show(
            "Watcher script not found:`n$WatcherScript",
            'PC Access Monitor',
            'OK',
            'Error'
        ) | Out-Null
        return
    }

    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$WatcherScript`" -ConfigPath `"$ConfigPath`""
    if ($ChkDryRun.Checked) { $arguments += ' -DryRun' }

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $psExe
    $startInfo.Arguments = $arguments
    $startInfo.WorkingDirectory = $script:GuiScriptDir
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true

    try {
        $script:WatcherProcess = [System.Diagnostics.Process]::Start($startInfo)
        Update-HcGuiStatus
    } catch {
        [System.Windows.Forms.MessageBox]::Show(
            "Could not start the watcher:`n$($_.Exception.Message)",
            'PC Access Monitor',
            'OK',
            'Error'
        ) | Out-Null
    }
}

function Stop-HcGuiWatcher {
    if ($null -eq $script:WatcherProcess) { return }
    try {
        $script:WatcherProcess.Refresh()
        if (-not $script:WatcherProcess.HasExited) {
            $script:WatcherProcess.Kill()
            $script:WatcherProcess.WaitForExit(5000)
        }
    } catch {}
    $script:WatcherProcess = $null
    Update-HcGuiStatus
}

function Invoke-HcGuiOnce {
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$WatcherScript`" -ConfigPath `"$ConfigPath`" -Once"
    if ($ChkDryRun.Checked) { $arguments += ' -DryRun' }

    try {
        $process = Start-Process -FilePath $psExe -ArgumentList $arguments `
            -WorkingDirectory $script:GuiScriptDir -Wait -PassThru -WindowStyle Hidden
        if ($process.ExitCode -ne 0) {
            [System.Windows.Forms.MessageBox]::Show(
                "The one-cycle scan exited with code $($process.ExitCode). Check watcher.log.",
                'PC Access Monitor',
                'OK',
                'Warning'
            ) | Out-Null
        }
        Update-HcGuiStatus
    } catch {
        [System.Windows.Forms.MessageBox]::Show(
            "Could not run the one-cycle scan:`n$($_.Exception.Message)",
            'PC Access Monitor',
            'OK',
            'Error'
        ) | Out-Null
    }
}

$Form = New-Object System.Windows.Forms.Form
$Form.Text = 'PC Access Monitor'
$Form.Size = New-Object System.Drawing.Size(940, 620)
$Form.StartPosition = 'CenterScreen'
$Form.MinimumSize = New-Object System.Drawing.Size(760, 500)
$Form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$Form.Icon = [System.Drawing.SystemIcons]::Shield

$MainPanel = New-Object System.Windows.Forms.TableLayoutPanel
$MainPanel.Dock = 'Fill'
$MainPanel.RowCount = 3
$MainPanel.ColumnCount = 1
$MainPanel.Padding = New-Object System.Windows.Forms.Padding -ArgumentList 12
$MainPanel.RowStyles.Add((New-Object System.Windows.Forms.RowStyle -ArgumentList @([System.Windows.Forms.SizeType]::Absolute, 92))) | Out-Null
$MainPanel.RowStyles.Add((New-Object System.Windows.Forms.RowStyle -ArgumentList @([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
$MainPanel.RowStyles.Add((New-Object System.Windows.Forms.RowStyle -ArgumentList @([System.Windows.Forms.SizeType]::Absolute, 28))) | Out-Null

$Header = New-Object System.Windows.Forms.Panel
$Header.Dock = 'Fill'

$LabStatus = New-Object System.Windows.Forms.Label
$LabStatus.Location = New-Object System.Drawing.Point(0, 4)
$LabStatus.AutoSize = $true
$LabStatus.Font = New-Object System.Drawing.Font('Segoe UI', 12, [System.Drawing.FontStyle]::Bold)

$LabActive = New-Object System.Windows.Forms.Label
$LabActive.Location = New-Object System.Drawing.Point(0, 32)
$LabActive.AutoSize = $true

$LabMachine = New-Object System.Windows.Forms.Label
$LabMachine.Location = New-Object System.Drawing.Point(300, 32)
$LabMachine.AutoSize = $true

$LabConfig = New-Object System.Windows.Forms.Label
$LabConfig.Location = New-Object System.Drawing.Point(0, 60)
$LabConfig.AutoSize = $true

$ChkDryRun = New-Object System.Windows.Forms.CheckBox
$ChkDryRun.Text = 'Dry run (do not send SMS)'
$ChkDryRun.Location = New-Object System.Drawing.Point(650, 4)
$ChkDryRun.Size = New-Object System.Drawing.Size(210, 25)

$Header.Controls.AddRange(@($LabStatus, $LabActive, $LabMachine, $LabConfig, $ChkDryRun))

$Content = New-Object System.Windows.Forms.TableLayoutPanel
$Content.Dock = 'Fill'
$Content.RowCount = 2
$Content.ColumnCount = 1
$Content.RowStyles.Add((New-Object System.Windows.Forms.RowStyle -ArgumentList @([System.Windows.Forms.SizeType]::Absolute, 44))) | Out-Null
$Content.RowStyles.Add((New-Object System.Windows.Forms.RowStyle -ArgumentList @([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null

$Toolbar = New-Object System.Windows.Forms.FlowLayoutPanel
$Toolbar.Dock = 'Fill'
$Toolbar.FlowDirection = 'LeftToRight'
$Toolbar.WrapContents = $false

function New-HcGuiButton {
    param([string]$Text, [int]$Width)
    $button = New-Object System.Windows.Forms.Button
    $button.Text = $Text
    $button.Size = New-Object System.Drawing.Size($Width, 30)
    $button.Margin = New-Object System.Windows.Forms.Padding -ArgumentList @(0, 3, 8, 3)
    return $button
}

$BtnStart = New-HcGuiButton 'Start Watcher' 110
$BtnStop = New-HcGuiButton 'Stop Watcher' 110
$BtnOnce = New-HcGuiButton 'Run One Scan' 110
$BtnEdit = New-HcGuiButton 'Edit Config' 100
$BtnLogs = New-HcGuiButton 'Open Logs Folder' 130
$BtnRefresh = New-HcGuiButton 'Refresh' 80

$Toolbar.Controls.AddRange(@($BtnStart, $BtnStop, $BtnOnce, $BtnEdit, $BtnLogs, $BtnRefresh))

$Tabs = New-Object System.Windows.Forms.TabControl
$Tabs.Dock = 'Fill'

function New-HcGuiLogTab {
    param([string]$Name)
    $tab = New-Object System.Windows.Forms.TabPage
    $tab.Text = $Name
    $box = New-Object System.Windows.Forms.TextBox
    $box.Dock = 'Fill'
    $box.Multiline = $true
    $box.ScrollBars = 'Vertical'
    $box.WordWrap = $false
    $box.ReadOnly = $true
    $box.BackColor = [System.Drawing.Color]::White
    $box.Font = New-Object System.Drawing.Font('Consolas', 9)
    $tab.Controls.Add($box)
    return $tab, $box
}

$watcherTab, $TxtWatcher = New-HcGuiLogTab 'Watcher Log'
$alertTab, $TxtAlerts = New-HcGuiLogTab 'Alerts'
$smsTab, $TxtSms = New-HcGuiLogTab 'SMS Log'
$Tabs.TabPages.AddRange(@($watcherTab, $alertTab, $smsTab))

$Content.Controls.Add($Toolbar, 0, 0)
$Content.Controls.Add($Tabs, 0, 1)

$StatusStrip = New-Object System.Windows.Forms.StatusStrip
$StatusStrip.SizingGrip = $false
$StatusLabel = New-Object System.Windows.Forms.ToolStripStatusLabel
$StatusLabel.Text = 'Ready'
$StatusStrip.Items.Add($StatusLabel) | Out-Null

$MainPanel.Controls.Add($Header, 0, 0)
$MainPanel.Controls.Add($Content, 0, 1)
$MainPanel.Controls.Add($StatusStrip, 0, 2)
$Form.Controls.Add($MainPanel)

$BtnStart.Add_Click({ Start-HcGuiWatcher })
$BtnStop.Add_Click({ Stop-HcGuiWatcher })
$BtnOnce.Add_Click({ Invoke-HcGuiOnce })
$BtnRefresh.Add_Click({
    Update-HcGuiStatus
    $StatusLabel.Text = "Refreshed $([datetime]::Now.ToString('HH:mm:ss'))"
})
$BtnEdit.Add_Click({
    if (Test-Path -LiteralPath $ConfigPath) {
        Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$ConfigPath`""
    } else {
        [System.Windows.Forms.MessageBox]::Show(
            "Config not found:`n$ConfigPath",
            'PC Access Monitor',
            'OK',
            'Error'
        ) | Out-Null
    }
})
$BtnLogs.Add_Click({
    Get-HcGuiConfig | Out-Null
    if (-not (Test-Path -LiteralPath $script:LogRoot)) {
        New-Item -ItemType Directory -Path $script:LogRoot -Force | Out-Null
    }
    Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$($script:LogRoot)`""
})

$Timer = New-Object System.Windows.Forms.Timer
$Timer.Interval = 3000
$Timer.Add_Tick({ Update-HcGuiStatus })

$Form.Add_FormClosing({
    $Timer.Stop()
    if ($null -ne $script:WatcherProcess) {
        try {
            $script:WatcherProcess.Refresh()
            if (-not $script:WatcherProcess.HasExited) {
                $script:WatcherProcess.Kill()
            }
        } catch {}
    }
})

$ChkDryRun.Checked = $false
Get-HcGuiConfig | Out-Null
Update-HcGuiStatus
$Timer.Start()

[void]$Form.ShowDialog()
