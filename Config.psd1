@{
    # Prefer env vars for secrets (TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, TWILIO_FROM, ALERT_TO).
    # Leave AccountSid/AuthToken empty; they are never required in this file.
    Sms = @{
        Provider        = 'Twilio'
        AccountSidEnv   = 'TWILIO_ACCOUNT_SID'
        AuthTokenEnv    = 'TWILIO_AUTH_TOKEN'
        FromEnv         = 'TWILIO_FROM'
        ToEnv           = 'ALERT_TO'
        FromNumber      = ''   # E.164 fallback if TWILIO_FROM unset, e.g. +15551234567
        ToNumber        = ''   # E.164 fallback if ALERT_TO unset
        DryRunDefault   = $false
    }

    Monitoring = @{
        ActiveDurationMinutes = 45   # 30–60 recommended
        PollIntervalSeconds   = 120  # security signal checks while active
        EventPollSeconds      = 30   # how often to pull new Security events
        IncludeLockEvents     = $true
        LogRoot               = '%ProgramData%\HomeCompliance\pc-access-monitor'
    }

    Dedupe = @{
        CooldownMinutes               = 15
        FailedLogonBurstThreshold     = 5
        FailedLogonBurstWindowMinutes = 10
    }

    Triggers = @{
        OnLogon                 = $true
        OnUnlock                = $true
        OnRdp                   = $true
        OnFailedLogonBurst      = $true
        OnDefenderDisabled      = $true
        OnUpdatesPendingCritical = $true
        OnFirewallOff           = $true
        OnLock                  = $false
    }

    MachineLabel = 'xps'
}
