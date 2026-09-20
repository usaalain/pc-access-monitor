<#
.SYNOPSIS
  Extra trigger: Windows Firewall disabled on any active profile.
#>

function Invoke-HcTrigger_FirewallOff {
    [CmdletBinding()]
    param(
        [hashtable]$Config,
        [hashtable]$Context
    )

    if (-not $Config.Triggers.OnFirewallOff) { return $null }

    try {
        if (-not (Get-Command Get-NetFirewallProfile -ErrorAction SilentlyContinue)) {
            Write-HcWatcherLog -Level 'WARN' -Message 'Get-NetFirewallProfile unavailable; skipping firewall trigger.'
            return $null
        }
        $off = @(Get-NetFirewallProfile -ErrorAction Stop | Where-Object { $_.Enabled -eq $false })
        if ($off.Count -gt 0) {
            $names = ($off | ForEach-Object { $_.Name }) -join ', '
            return @{
                TriggerKey = 'OnFirewallOff'
                Severity   = 'High'
                Summary    = "Firewall disabled on profile(s): $names"
                Detail     = $names
            }
        }
    } catch {
        Write-HcWatcherLog -Level 'WARN' -Message "Firewall check failed: $($_.Exception.Message)"
    }
    return $null
}
