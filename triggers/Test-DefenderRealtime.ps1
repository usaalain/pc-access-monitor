<#
.SYNOPSIS
  Extra trigger: Defender real-time protection disabled.
  Dot-sourced by Watch-PcAccess.ps1; must define Invoke-HcTrigger_* functions.
#>

function Invoke-HcTrigger_DefenderDisabled {
    <#
    .SYNOPSIS
      Returns alert hashtable if Defender RTP is off; otherwise $null.
    #>
    [CmdletBinding()]
    param(
        [hashtable]$Config,
        [hashtable]$Context
    )

    if (-not $Config.Triggers.OnDefenderDisabled) { return $null }

    try {
        if (-not (Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue)) {
            Write-HcWatcherLog -Level 'WARN' -Message 'Get-MpComputerStatus unavailable; skipping Defender trigger.'
            return $null
        }
        $status = Get-MpComputerStatus -ErrorAction Stop
        $rtp = $status.RealTimeProtectionEnabled
        if ($rtp -eq $false) {
            return @{
                TriggerKey = 'OnDefenderDisabled'
                Severity   = 'High'
                Summary    = 'Defender real-time protection is OFF'
                Detail     = "AntivirusEnabled=$($status.AntivirusEnabled); AMServiceEnabled=$($status.AMServiceEnabled)"
            }
        }
    } catch {
        Write-HcWatcherLog -Level 'WARN' -Message "Defender check failed: $($_.Exception.Message)"
    }
    return $null
}
