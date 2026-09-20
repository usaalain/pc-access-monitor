<#
.SYNOPSIS
  Monitor Windows PC access events, enter active monitoring, fire modular SMS triggers.

.DESCRIPTION
  Subscribes/polls Security log for interactive logon (4624 types 2/10/11), unlock (4801),
  failed logon (4625), optional lock (4800). On access: log + active monitoring window.
  During active mode, polls Defender / updates / firewall and other trigger modules.

.PARAMETER ConfigPath
  Path to Config.psd1

.PARAMETER DryRun
  Pass through to SMS (log only, no Twilio call)

.PARAMETER Once
  Process current backlog / one poll cycle then exit (useful for scheduled short runs)

.EXAMPLE
  .\Watch-PcAccess.ps1 -DryRun
  .\Watch-PcAccess.ps1 -Once
#>
[CmdletBinding()]
param(
    [string]$ConfigPath,
    [switch]$DryRun,
    [switch]$Once,
    [int]$MaxCycles = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

# Resolve script directory even when $PSScriptRoot is empty (some hosts / task launches)
$script:HcScriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($script:HcScriptDir)) {
    if ($PSCommandPath) { $script:HcScriptDir = Split-Path -Parent $PSCommandPath }
    elseif ($MyInvocation.MyCommand.Path) { $script:HcScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
    else { $script:HcScriptDir = (Get-Location).Path }
}
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path $script:HcScriptDir 'Config.psd1'
}

# --- state (script scope) ---
$script:HcConfig        = $null
$script:HcLogRoot       = $null
$script:HcActiveUntil   = $null
$script:HcLastEventTime = [datetime]::MinValue
$script:HcCooldownMap   = @{}   # TriggerKey -> last fire UTC
$script:HcFailedLogons  = [System.Collections.Generic.List[datetime]]::new()
$script:HcSmsScript     = Join-Path $script:HcScriptDir 'Send-SmsAlert.ps1'

function Write-HcWatcherLog {
    param(
        [string]$Message,
        [ValidateSet('INFO','WARN','ERROR','DEBUG','ALERT')]
        [string]$Level = 'INFO'
    )
    try {
        if (-not $script:HcLogRoot) {
            $fallback = Join-Path $env:LOCALAPPDATA 'HomeCompliance\pc-access-monitor'
            if (-not (Test-Path -LiteralPath $fallback)) {
                New-Item -ItemType Directory -Path $fallback -Force | Out-Null
            }
            $script:HcLogRoot = $fallback
        }
        $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f (Get-Date), $Level, $Message
        $logFile = Join-Path $script:HcLogRoot 'watcher.log'
        Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
        if ($Level -eq 'ERROR') { Write-Error $Message -ErrorAction Continue }
        elseif ($Level -eq 'WARN') { Write-Warning $Message }
        else { Write-Verbose $line }
    } catch {
        # never throw from logger
    }
}

function Initialize-HcEnvironment {
    if (-not (Test-Path -LiteralPath $ConfigPath)) {
        throw "Config not found: $ConfigPath. Copy Config.psd1 from the example and edit."
    }
    $script:HcConfig = Import-PowerShellDataFile -Path $ConfigPath

    $rootExpr = $script:HcConfig.Monitoring.LogRoot
    $root = [Environment]::ExpandEnvironmentVariables($rootExpr)
    try {
        if (-not (Test-Path -LiteralPath $root)) {
            New-Item -ItemType Directory -Path $root -Force -ErrorAction Stop | Out-Null
        }
    } catch {
        $root = Join-Path $env:LOCALAPPDATA 'HomeCompliance\pc-access-monitor'
        if (-not (Test-Path -LiteralPath $root)) {
            New-Item -ItemType Directory -Path $root -Force | Out-Null
        }
        Write-Warning "ProgramData log path unavailable; using $root"
    }
    $script:HcLogRoot = $root

    $stateFile = Join-Path $script:HcLogRoot 'state.json'
    if (Test-Path -LiteralPath $stateFile) {
        try {
            $st = Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json
            if ($st.LastEventTime) {
                $script:HcLastEventTime = [datetime]::Parse($st.LastEventTime, $null, [System.Globalization.DateTimeStyles]::RoundtripKind)
            }
            if ($st.ActiveUntil) {
                $until = [datetime]::Parse($st.ActiveUntil, $null, [System.Globalization.DateTimeStyles]::RoundtripKind)
                if ($until -gt (Get-Date).ToUniversalTime()) { $script:HcActiveUntil = $until }
            }
        } catch {
            Write-HcWatcherLog -Level 'WARN' -Message "Could not restore state: $($_.Exception.Message)"
        }
    }

    $triggersDir = Join-Path $PSScriptRoot 'triggers'
    if (Test-Path -LiteralPath $triggersDir) {
        Get-ChildItem -LiteralPath $triggersDir -Filter '*.ps1' | ForEach-Object {
            . $_.FullName
            Write-HcWatcherLog -Message "Loaded trigger module $($_.Name)"
        }
    }

    Write-HcWatcherLog -Message "Watcher started. MachineLabel=$($script:HcConfig.MachineLabel) LogRoot=$script:HcLogRoot DryRun=$DryRun"
}

function Save-HcState {
    try {
        $obj = @{
            LastEventTime = $script:HcLastEventTime.ToUniversalTime().ToString('o')
            ActiveUntil   = if ($script:HcActiveUntil) { $script:HcActiveUntil.ToUniversalTime().ToString('o') } else { $null }
            SavedAt       = (Get-Date).ToUniversalTime().ToString('o')
        }
        $path = Join-Path $script:HcLogRoot 'state.json'
        ($obj | ConvertTo-Json) | Set-Content -LiteralPath $path -Encoding UTF8
    } catch {
        Write-HcWatcherLog -Level 'WARN' -Message "Save state failed: $($_.Exception.Message)"
    }
}

function Test-HcCooldown {
    param([string]$TriggerKey)
    $mins = [int]$script:HcConfig.Dedupe.CooldownMinutes
    if ($script:HcCooldownMap.ContainsKey($TriggerKey)) {
        $last = $script:HcCooldownMap[$TriggerKey]
        if (((Get-Date).ToUniversalTime() - $last).TotalMinutes -lt $mins) {
            return $true
        }
    }
    return $false
}

function Set-HcCooldown {
    param([string]$TriggerKey)
    $script:HcCooldownMap[$TriggerKey] = (Get-Date).ToUniversalTime()
}

function Send-HcAlert {
    param(
        [string]$TriggerKey,
        [string]$Summary,
        [string]$Detail = '',
        [string]$Severity = 'Info'
    )

    if (Test-HcCooldown -TriggerKey $TriggerKey) {
        Write-HcWatcherLog -Message "Suppressed (cooldown): $TriggerKey - $Summary"
        return
    }

    $label = $script:HcConfig.MachineLabel
    $hostName = $env:COMPUTERNAME
    $body = "[$label/$hostName][$Severity] $TriggerKey`: $Summary"
    if ($Detail) {
        $trim = if ($Detail.Length -gt 280) { $Detail.Substring(0, 280) + '...' } else { $Detail }
        $body = ($body + ' | ' + $trim)
    }

    Write-HcWatcherLog -Level 'ALERT' -Message $body
    $alertLog = Join-Path $script:HcLogRoot 'alerts.log'
    Add-Content -LiteralPath $alertLog -Value ("{0:yyyy-MM-dd HH:mm:ss} {1}" -f (Get-Date), $body) -Encoding UTF8

    try {
        $smsArgs = @{
            Body       = $body
            TriggerKey = $TriggerKey
            ConfigPath = $ConfigPath
        }
        if ($DryRun) { $smsArgs['DryRun'] = $true }
        # Full detail stays in alerts.log / watcher.log. On TrialMode, Send-SmsAlert
        # maps TriggerKey to a Twilio template name for the API Body.
        & $script:HcSmsScript @smsArgs
        Set-HcCooldown -TriggerKey $TriggerKey
    } catch {
        Write-HcWatcherLog -Level 'ERROR' -Message "SMS failed for $TriggerKey`: $($_.Exception.Message)"
    }
}

function Enter-HcActiveMonitoring {
    param([string]$Reason)
    $mins = [int]$script:HcConfig.Monitoring.ActiveDurationMinutes
    $script:HcActiveUntil = (Get-Date).ToUniversalTime().AddMinutes($mins)
    Write-HcWatcherLog -Message "Active monitoring ON for $mins min (reason: $Reason) until $($script:HcActiveUntil.ToLocalTime())"
    Save-HcState
}

function Test-HcIsActive {
    if ($null -eq $script:HcActiveUntil) { return $false }
    return ((Get-Date).ToUniversalTime() -lt $script:HcActiveUntil)
}

function Get-HcSecurityEvents {
    param([datetime]$SinceLocal)

    $ids = @(4624, 4625, 4800, 4801)
    $filter = @{
        LogName   = 'Security'
        Id        = $ids
        StartTime = $SinceLocal
    }
    try {
        return @(Get-WinEvent -FilterHashtable $filter -ErrorAction Stop)
    } catch {
        # 15007 / no events matching = empty, not fatal
        if ($_.Exception.Message -match 'No events were found|NoMatchingEventsFound') {
            return @()
        }
        Write-HcWatcherLog -Level 'WARN' -Message "Get-WinEvent Security failed (admin rights usually required): $($_.Exception.Message)"
        return @()
    }
}

function Get-HcLogonType {
    param($Event)
    try {
        # Property index 8 is LogonType for 4624/4625 on modern Windows
        if ($Event.Id -in 4624, 4625 -and $Event.Properties.Count -gt 8) {
            return [int]$Event.Properties[8].Value
        }
    } catch {}
    # Fallback: parse Message
    if ($Event.Message -match 'Logon Type:\s+(\d+)') {
        return [int]$Matches[1]
    }
    return -1
}

function Process-HcAccessEvent {
    param($Event)

    $id = $Event.Id
    $time = $Event.TimeCreated
    $logonType = Get-HcLogonType -Event $Event
    $t = $script:HcConfig.Triggers

    switch ($id) {
        4624 {
            # 2=Interactive, 10=RemoteInteractive (RDP), 11=CachedInteractive
            if ($logonType -eq 10 -and $t.OnRdp) {
                Send-HcAlert -TriggerKey 'OnRdp' -Severity 'High' -Summary "RDP logon (type 10) at $time" -Detail $Event.Message
                Enter-HcActiveMonitoring -Reason 'RDP'
            }
            elseif ($logonType -in 2, 11 -and $t.OnLogon) {
                Send-HcAlert -TriggerKey 'OnLogon' -Severity 'Info' -Summary "Interactive logon (type $logonType) at $time" -Detail ("LogonType=$logonType")
                Enter-HcActiveMonitoring -Reason 'Logon'
            }
            elseif ($logonType -eq 10) {
                Enter-HcActiveMonitoring -Reason 'RDP(silent)'
            }
            elseif ($logonType -in 2, 11) {
                Enter-HcActiveMonitoring -Reason 'Logon(silent)'
            }
        }
        4801 {
            if ($t.OnUnlock) {
                Send-HcAlert -TriggerKey 'OnUnlock' -Severity 'Info' -Summary "Workstation unlocked at $time"
            }
            Enter-HcActiveMonitoring -Reason 'Unlock'
        }
        4800 {
            if ($script:HcConfig.Monitoring.IncludeLockEvents -and $t.OnLock) {
                Send-HcAlert -TriggerKey 'OnLock' -Severity 'Info' -Summary "Workstation locked at $time"
            }
        }
        4625 {
            $script:HcFailedLogons.Add($time.ToUniversalTime()) | Out-Null
            $windowMins = [int]$script:HcConfig.Dedupe.FailedLogonBurstWindowMinutes
            $threshold  = [int]$script:HcConfig.Dedupe.FailedLogonBurstThreshold
            $cutoff = (Get-Date).ToUniversalTime().AddMinutes(-$windowMins)
            $recent = @($script:HcFailedLogons | Where-Object { $_ -ge $cutoff })
            $script:HcFailedLogons.Clear()
            foreach ($d in $recent) { $script:HcFailedLogons.Add($d) | Out-Null }

            Write-HcWatcherLog -Message "Failed logon recorded (type=$logonType). Burst count=$($script:HcFailedLogons.Count)/$threshold"
            if ($t.OnFailedLogonBurst -and $script:HcFailedLogons.Count -ge $threshold) {
                Send-HcAlert -TriggerKey 'OnFailedLogonBurst' -Severity 'High' `
                    -Summary "$($script:HcFailedLogons.Count) failed logons in $windowMins min" `
                    -Detail "Last LogonType=$logonType"
                Enter-HcActiveMonitoring -Reason 'FailedLogonBurst'
            }
        }
    }
}

function Invoke-HcActivePoll {
    if (-not (Test-HcIsActive)) { return }

    Write-HcWatcherLog -Level 'DEBUG' -Message 'Active poll: running security signal triggers'

    $context = @{
        ActiveUntil = $script:HcActiveUntil
        Machine     = $script:HcConfig.MachineLabel
    }

    # Auto-discover Invoke-HcTrigger_* from triggers/ (and any other loaded modules)
    $funcs = @(Get-Command -Name 'Invoke-HcTrigger_*' -CommandType Function -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty Name -Unique)
    foreach ($name in $funcs) {
        try {
            $result = & $name -Config $script:HcConfig -Context $context
            if ($result -and $result.TriggerKey) {
                Send-HcAlert -TriggerKey $result.TriggerKey -Severity $result.Severity `
                    -Summary $result.Summary -Detail $result.Detail
            }
        } catch {
            Write-HcWatcherLog -Level 'ERROR' -Message "Trigger $name threw: $($_.Exception.Message)"
        }
    }
}

function Invoke-HcEventScan {
    $since = $script:HcLastEventTime
    if ($since -eq [datetime]::MinValue) {
        # First run: look back a short window to avoid flooding
        $since = (Get-Date).AddMinutes(-5)
    } else {
        # Small overlap to avoid missing events at boundary
        $since = $since.AddSeconds(-2)
    }

    $events = Get-HcSecurityEvents -SinceLocal $since
    # Oldest first
    $ordered = $events | Sort-Object TimeCreated
    foreach ($ev in $ordered) {
        if ($ev.TimeCreated -le $script:HcLastEventTime) { continue }
        try {
            Process-HcAccessEvent -Event $ev
        } catch {
            Write-HcWatcherLog -Level 'ERROR' -Message "Event processing error Id=$($ev.Id): $($_.Exception.Message)"
        }
        if ($ev.TimeCreated -gt $script:HcLastEventTime) {
            $script:HcLastEventTime = $ev.TimeCreated
        }
    }
    Save-HcState
}

# --- main ---
try {
    Initialize-HcEnvironment
} catch {
    Write-Error $_
    exit 1
}

$eventSeconds = [int]$script:HcConfig.Monitoring.EventPollSeconds
$pollSeconds  = [int]$script:HcConfig.Monitoring.PollIntervalSeconds
$lastActivePoll = [datetime]::MinValue
$cycle = 0

Write-HcWatcherLog -Message "Entering watch loop (Once=$Once EventPoll=${eventSeconds}s ActivePoll=${pollSeconds}s)"

while ($true) {
    $cycle++
    try {
        Invoke-HcEventScan

        if (Test-HcIsActive) {
            $now = Get-Date
            if (($now - $lastActivePoll).TotalSeconds -ge $pollSeconds) {
                Invoke-HcActivePoll
                $lastActivePoll = $now
            }
        } else {
            if ($script:HcActiveUntil) {
                Write-HcWatcherLog -Message 'Active monitoring window expired.'
                $script:HcActiveUntil = $null
                Save-HcState
            }
        }
    } catch {
        Write-HcWatcherLog -Level 'ERROR' -Message "Watch cycle error: $($_.Exception.Message)"
    }

    if ($Once) { break }
    if ($MaxCycles -gt 0 -and $cycle -ge $MaxCycles) { break }

    Start-Sleep -Seconds $eventSeconds
}

Write-HcWatcherLog -Message "Watcher exiting after $cycle cycle(s)."
