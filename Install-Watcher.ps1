<#
.SYNOPSIS
  Install or uninstall the PC access monitor as a Windows Scheduled Task.

.DESCRIPTION
  Creates task "HomeCompliance-PcAccessMonitor" that:
  - Runs at user logon
  - Also runs every N minutes (default 5) so monitoring continues after reboot/logoff recovery
  Uses the current user by default (Security log often needs Admin / "Manage auditing").

.PARAMETER ConfigPath
  Config.psd1 to use (copied/referenced by the task action).

.PARAMETER IntervalMinutes
  Repeat interval for the scheduled task (in addition to AtLogon).

.PARAMETER Uninstall
  Remove the scheduled task.

.PARAMETER RunAsSystem
  Register the task as SYSTEM (requires elevation). Note: SYSTEM may not see interactive
  session context the same way; prefer running as the interactive user with admin rights
  for Security event log access.

.EXAMPLE
  # Elevated PowerShell recommended:
  .\Install-Watcher.ps1
  .\Install-Watcher.ps1 -Uninstall
#>
[CmdletBinding()]
param(
    [string]$ConfigPath,
    [int]$IntervalMinutes = 5,
    [switch]$Uninstall,
    [switch]$RunAsSystem,
    [switch]$DryRunSms,
    [string]$TaskUser
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptDir = $scriptDir
if ([string]::IsNullOrWhiteSpace($scriptDir)) {
    if ($PSCommandPath) { $scriptDir = Split-Path -Parent $PSCommandPath }
    elseif ($MyInvocation.MyCommand.Path) { $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
    else { $scriptDir = (Get-Location).Path }
}
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path $scriptDir 'Config.psd1'
}

$TaskName = 'HomeCompliance-PcAccessMonitor'
$WatchScript = Join-Path $scriptDir 'Watch-PcAccess.ps1'

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if ($Uninstall) {
    foreach ($n in @($TaskName, "$TaskName-Poll")) {
        if (Get-ScheduledTask -TaskName $n -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName $n -Confirm:$false
            Write-Output "Removed scheduled task '$n'."
        } else {
            Write-Output "Task '$n' not found."
        }
    }
    return
}

if (-not (Test-Path -LiteralPath $WatchScript)) {
    throw "Missing $WatchScript"
}
if (-not (Test-Path -LiteralPath $ConfigPath)) {
    $exampleJson = Join-Path $scriptDir 'config.example.json'
    Write-Warning "Config.psd1 not found at $ConfigPath. A default Config.psd1 should ship with the toolkit; copy/edit before relying on SMS."
    if (-not (Test-Path -LiteralPath (Join-Path $scriptDir 'Config.psd1'))) {
        throw "Create Config.psd1 (see config.example.json) before installing."
    }
}

$admin = Test-IsAdmin
if (-not $admin) {
    Write-Warning @"
Not running elevated. Reading the Security event log (4624/4625/4800/4801) typically requires
Administrator rights or specific audit privileges. Install from an elevated PowerShell, or
grant the user 'Manage auditing and security log'. The task will still be registered but
may log warnings until elevated.
"@
}

$dryArg = if ($DryRunSms) { ' -DryRun' } else { '' }
# Continuous-ish: each launch runs until killed; interval restarts if crashed.
# Prefer a long-running instance: use -Once for interval-only polling, or omit -Once for continuous.
# Here we use continuous mode started at logon + a short-interval safety restart with -Once as backup.
$argContinuous = "-NoProfile -ExecutionPolicy Bypass -File `"$WatchScript`" -ConfigPath `"$ConfigPath`"$dryArg"
$argOnce       = "-NoProfile -ExecutionPolicy Bypass -File `"$WatchScript`" -ConfigPath `"$ConfigPath`" -Once$dryArg"

$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

$actionLogon = New-ScheduledTaskAction -Execute $psExe -Argument $argContinuous -WorkingDirectory $scriptDir
$actionPoll  = New-ScheduledTaskAction -Execute $psExe -Argument $argOnce -WorkingDirectory $scriptDir

$triggerLogon = New-ScheduledTaskTrigger -AtLogOn
$triggerPoll  = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes $IntervalMinutes) -RepetitionDuration (New-TimeSpan -Days 3650)

# Combine: one task with two triggers / two actions is awkward on older schtasks;
# register primary continuous-at-logon task, plus a helper -Once poller.
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -StartWhenAvailable -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
    -ExecutionTimeLimit (New-TimeSpan -Hours 0)  # no limit for continuous

if ($RunAsSystem) {
    if (-not $admin) { throw '-RunAsSystem requires an elevated PowerShell.' }
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
} else {
    $runLevel = if ($admin) { 'Highest' } else { 'Limited' }
    $taskUserId = if ($TaskUser) { $TaskUser } else { $env:USERNAME }
    $principal = New-ScheduledTaskPrincipal -UserId $taskUserId -LogonType Interactive -RunLevel $runLevel
    Write-Output "Registering tasks for user '$taskUserId' (RunLevel=$runLevel)."
}

# Primary: at logon, continuous watcher
Register-ScheduledTask -TaskName $TaskName -Action $actionLogon -Trigger $triggerLogon `
    -Settings $settings -Principal $principal -Force | Out-Null

# Helper: periodic -Once scan (recovers if continuous instance died)
$helperName = "$TaskName-Poll"
Register-ScheduledTask -TaskName $helperName -Action $actionPoll -Trigger $triggerPoll `
    -Settings $settings -Principal $principal -Force | Out-Null

Write-Output @"

Installed:
  - Scheduled Task: $TaskName          (AtLogon, continuous Watch-PcAccess.ps1)
  - Scheduled Task: $helperName     (every $IntervalMinutes min, -Once)

Config: $ConfigPath
Script: $WatchScript

IMPORTANT - Security event log:
  Reading Microsoft-Windows-Security-Auditing events requires Administrator
  (or SeSecurityPrivilege). Re-run this installer from elevated PowerShell if needed.

SMS secrets (User or Machine env vars - do not put tokens in Config.psd1):
  TWILIO_ACCOUNT_SID
  TWILIO_AUTH_TOKEN
  TWILIO_FROM          (E.164, e.g. +15551234567)
  ALERT_TO             (E.164 destination)

Test:
  powershell -NoProfile -File `"$WatchScript`" -DryRun -Once
  powershell -NoProfile -File `"$(Join-Path $scriptDir 'Send-SmsAlert.ps1')`" -Body 'sms_account_alerts' -DryRun

Uninstall:
  powershell -NoProfile -File `"$PSCommandPath`" -Uninstall
  Unregister-ScheduledTask -TaskName '$helperName' -Confirm:`$false

"@

# Also remove helper on -Uninstall of main - handle both here if user only passes -Uninstall above.
# (Uninstall branch already returned; document helper removal.)
