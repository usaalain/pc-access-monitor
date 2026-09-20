# Sets Twilio User env vars with length checks. Run in PowerShell on xps.
# Do not paste secrets into chat with Grok Bot.
$ErrorActionPreference = "Stop"
Write-Host ""
Write-Host "From Twilio Console dashboard: Account SID (~34 chars) and Auth Token (~32)." -ForegroundColor Cyan
Write-Host "Paste works best with normal Read-Host (not SecureString) for the SID." -ForegroundColor DarkGray
Write-Host ""

function Read-Checked([string]$Label, [int]$MinLen, [string]$MustStart, [switch]$Secret) {
  while ($true) {
    if ($Secret) {
      $secure = Read-Host -AsSecureString $Label
      $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
      try { $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
      finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    } else {
      $plain = Read-Host $Label
    }
    if ($null -eq $plain) { $plain = "" }
    $plain = $plain.Trim().Trim("'").Trim('"')
    if ($plain.Length -lt $MinLen) {
      Write-Host ("Too short: got {0} chars, need >= {1}. Tip: paste the FULL value from Console." -f $plain.Length, $MinLen) -ForegroundColor Yellow
      continue
    }
    if ($MustStart -and -not $plain.StartsWith($MustStart)) {
      Write-Host ("Must start with {0} (got length {1})." -f $MustStart, $plain.Length) -ForegroundColor Yellow
      continue
    }
    return $plain
  }
}

$sid = Read-Checked "TWILIO_ACCOUNT_SID" 30 "AC"
$token = Read-Checked "TWILIO_AUTH_TOKEN (paste may need right-click)" 30 $null -Secret
$from = Read-Checked "TWILIO_FROM (+1...)" 10 "+"
$to = Read-Checked "ALERT_TO (+1...)" 10 "+"

foreach ($scope in @("User", "Process")) {
  [Environment]::SetEnvironmentVariable("TWILIO_ACCOUNT_SID", $sid, $scope)
  [Environment]::SetEnvironmentVariable("TWILIO_AUTH_TOKEN", $token, $scope)
  [Environment]::SetEnvironmentVariable("TWILIO_FROM", $from, $scope)
  [Environment]::SetEnvironmentVariable("ALERT_TO", $to, $scope)
}

# Verify from registry
$regSid = (Get-ItemProperty HKCU:\Environment -Name TWILIO_ACCOUNT_SID).TWILIO_ACCOUNT_SID
$regTok = (Get-ItemProperty HKCU:\Environment -Name TWILIO_AUTH_TOKEN).TWILIO_AUTH_TOKEN
Write-Host ""
Write-Host ("SAVED OK - SID len={0} Token len={1} From len={2} ALERT_TO len={3}" -f $sid.Length, $token.Length, $from.Length, $to.Length) -ForegroundColor Green
Write-Host ("Registry check - SID len={0} Token len={1}" -f $regSid.Length, $regTok.Length) -ForegroundColor Green
if ($regSid.Length -lt 30 -or $regTok.Length -lt 30) {
  Write-Host "Registry still short - something blocked the save." -ForegroundColor Red
  exit 1
}
Write-Host 'Then tell Home Compliance to retry, or run: .\Send-SmsAlert.ps1 -Body "live test from xps"'
