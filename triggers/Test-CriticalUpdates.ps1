<#
.SYNOPSIS
  Extra trigger: critical/security Windows Updates pending (best-effort).
#>

function Invoke-HcTrigger_UpdatesPendingCritical {
    [CmdletBinding()]
    param(
        [hashtable]$Config,
        [hashtable]$Context
    )

    if (-not $Config.Triggers.OnUpdatesPendingCritical) { return $null }

    try {
        # Prefer PSWindowsUpdate if present
        if (Get-Command Get-WindowsUpdate -ErrorAction SilentlyContinue) {
            $crit = @(Get-WindowsUpdate -MicrosoftUpdate -ErrorAction Stop |
                Where-Object {
                    $_.IsDownloaded -eq $false -or $_.IsInstalled -eq $false
                } |
                Where-Object {
                    $_.MsrcSeverity -eq 'Critical' -or
                    $_.Title -match 'Security|Critical' -or
                    ($_.Categories -and ($_.Categories -match 'Security Updates|Critical Updates'))
                })
            if ($crit.Count -gt 0) {
                $titles = ($crit | Select-Object -First 5 -ExpandProperty Title) -join '; '
                return @{
                    TriggerKey = 'OnUpdatesPendingCritical'
                    Severity   = 'Medium'
                    Summary    = "$($crit.Count) critical/security update(s) pending"
                    Detail     = $titles
                }
            }
            return $null
        }

        # Fallback: Microsoft Update COM API
        $session  = New-Object -ComObject Microsoft.Update.Session
        $searcher = $session.CreateUpdateSearcher()
        $result   = $searcher.Search('IsInstalled=0 and Type=''Software''')
        $critical = @()
        foreach ($u in @($result.Updates)) {
            $isCrit = $false
            if ($u.MsrcSeverity -eq 'Critical') { $isCrit = $true }
            foreach ($cat in @($u.Categories)) {
                if ($cat.Name -match 'Security Updates|Critical Updates') { $isCrit = $true }
            }
            if ($u.Title -match '(?i)security|critical') { $isCrit = $true }
            if ($isCrit) { $critical += $u }
        }
        if ($critical.Count -gt 0) {
            $titles = ($critical | Select-Object -First 5 | ForEach-Object { $_.Title }) -join '; '
            return @{
                TriggerKey = 'OnUpdatesPendingCritical'
                Severity   = 'Medium'
                Summary    = "$($critical.Count) critical/security update(s) pending"
                Detail     = $titles
            }
        }
    } catch {
        Write-HcWatcherLog -Level 'WARN' -Message "Windows Update check skipped/failed: $($_.Exception.Message). Install PSWindowsUpdate or allow COM search."
    }
    return $null
}
