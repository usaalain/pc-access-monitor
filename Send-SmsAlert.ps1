<#
.SYNOPSIS
  Send an SMS alert via Twilio REST API (or dry-run / log only).

.PARAMETER Body
  Message text.

.PARAMETER DryRun
  Log the message without calling Twilio.

.PARAMETER ConfigPath
  Optional path to Config.psd1 (env vars always win for secrets).

.EXAMPLE
  .\Send-SmsAlert.ps1 -Body "Test from xps" -DryRun
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Body,

    [switch]$DryRun,

    [string]$ConfigPath = (Join-Path $PSScriptRoot 'Config.psd1'),

    [string]$To,
    [string]$From
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-HcLogRoot {
    param([hashtable]$Cfg)
    $root = if ($Cfg -and $Cfg.Monitoring -and $Cfg.Monitoring.LogRoot) {
        [Environment]::ExpandEnvironmentVariables($Cfg.Monitoring.LogRoot)
    } else {
        Join-Path $env:LOCALAPPDATA 'HomeCompliance\pc-access-monitor'
    }
    if (-not (Test-Path -LiteralPath $root)) {
        New-Item -ItemType Directory -Path $root -Force | Out-Null
    }
    return $root
}

function Write-HcLog {
    param([string]$Message, [string]$Level = 'INFO', [string]$LogRoot)
    $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f (Get-Date), $Level, $Message
    $logFile = Join-Path $LogRoot 'sms.log'
    Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8
    Write-Verbose $line
}

$config = $null
if (Test-Path -LiteralPath $ConfigPath) {
    try {
        $config = Import-PowerShellDataFile -Path $ConfigPath
    } catch {
        Write-Warning "Could not load config: $($_.Exception.Message)"
    }
}

$logRoot = Get-HcLogRoot -Cfg $config
if ($DryRun -or ($config -and $config.Sms -and $config.Sms.DryRunDefault -eq $true -and -not $PSBoundParameters.ContainsKey('DryRun'))) {
    # Only force DryRun from config when caller did not pass -DryRun:$false explicitly via switch quirks;
    # treat config DryRunDefault as advisory if -DryRun not set.
}
$useDryRun = [bool]$DryRun
if (-not $PSBoundParameters.ContainsKey('DryRun') -and $config -and $config.Sms -and $config.Sms.DryRunDefault) {
    $useDryRun = $true
}

$sidEnv   = if ($config -and $config.Sms.AccountSidEnv) { $config.Sms.AccountSidEnv } else { 'TWILIO_ACCOUNT_SID' }
$tokenEnv = if ($config -and $config.Sms.AuthTokenEnv)  { $config.Sms.AuthTokenEnv }  else { 'TWILIO_AUTH_TOKEN' }
$fromEnv  = if ($config -and $config.Sms.FromEnv)       { $config.Sms.FromEnv }       else { 'TWILIO_FROM' }
$toEnv    = if ($config -and $config.Sms.ToEnv)         { $config.Sms.ToEnv }         else { 'ALERT_TO' }

$accountSid = [Environment]::GetEnvironmentVariable($sidEnv, 'Process')
if (-not $accountSid) { $accountSid = [Environment]::GetEnvironmentVariable($sidEnv, 'User') }
if (-not $accountSid) { $accountSid = [Environment]::GetEnvironmentVariable($sidEnv, 'Machine') }

$authToken = [Environment]::GetEnvironmentVariable($tokenEnv, 'Process')
if (-not $authToken) { $authToken = [Environment]::GetEnvironmentVariable($tokenEnv, 'User') }
if (-not $authToken) { $authToken = [Environment]::GetEnvironmentVariable($tokenEnv, 'Machine') }

if (-not $From) {
    $From = [Environment]::GetEnvironmentVariable($fromEnv, 'Process')
    if (-not $From) { $From = [Environment]::GetEnvironmentVariable($fromEnv, 'User') }
    if (-not $From) { $From = [Environment]::GetEnvironmentVariable($fromEnv, 'Machine') }
    if (-not $From -and $config -and $config.Sms.FromNumber) { $From = $config.Sms.FromNumber }
}
if (-not $To) {
    $To = [Environment]::GetEnvironmentVariable($toEnv, 'Process')
    if (-not $To) { $To = [Environment]::GetEnvironmentVariable($toEnv, 'User') }
    if (-not $To) { $To = [Environment]::GetEnvironmentVariable($toEnv, 'Machine') }
    if (-not $To -and $config -and $config.Sms.ToNumber) { $To = $config.Sms.ToNumber }
}

if ($useDryRun) {
    Write-HcLog -LogRoot $logRoot -Level 'DRYRUN' -Message "To=$To From=$From Body=$Body"
    Write-Output "[DryRun] SMS would send To=$To Body=$Body"
    return
}

if (-not $accountSid -or -not $authToken -or -not $From -or -not $To) {
    Write-HcLog -LogRoot $logRoot -Level 'ERROR' -Message 'Missing Twilio credentials or From/To. Set TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, TWILIO_FROM, ALERT_TO.'
    throw 'SMS not sent: missing TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, TWILIO_FROM, and/or ALERT_TO (or config FromNumber/ToNumber).'
}

$uri = "https://api.twilio.com/2010-04-01/Accounts/$accountSid/Messages.json"
$pair = "${accountSid}:${authToken}"
$bytes = [System.Text.Encoding]::ASCII.GetBytes($pair)
$basic = [Convert]::ToBase64String($bytes)

$headers = @{
    Authorization = "Basic $basic"
}
$form = @{
    To   = $To
    From = $From
    Body = $Body
}

try {
    $resp = Invoke-RestMethod -Uri $uri -Method Post -Headers $headers -Body $form -ContentType 'application/x-www-form-urlencoded'
    $sid = $resp.sid
    Write-HcLog -LogRoot $logRoot -Level 'INFO' -Message "Sent SMS sid=$sid To=$To"
    Write-Output $resp
} catch {
    Write-HcLog -LogRoot $logRoot -Level 'ERROR' -Message "Twilio send failed: $($_.Exception.Message)"
    throw
}
