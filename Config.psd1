@{
    # Prefer env vars for secrets (TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, TWILIO_FROM, ALERT_TO).
    # Leave AccountSid/AuthToken empty; they are never required in this file.
    Sms = @{
        Provider        = 'Twilio'
        AccountSidEnv   = 'TWILIO_ACCOUNT_SID'
        AuthTokenEnv    = 'TWILIO_AUTH_TOKEN'
        FromEnv         = 'TWILIO_FROM'
        ToEnv           = 'ALERT_TO'
        FromNumber      = ''   # E.164 fallback if TWILIO_FROM unset
        ToNumber        = ''   # E.164 fallback if ALERT_TO unset
        DryRunDefault   = $false
        # Trial accounts cannot send custom Body text — only Twilio template names.
        # Set TrialMode = $false after upgrading the Twilio account.
        TrialMode       = $true
        TrialTemplate   = 'sms_account_alerts'
        # Optional per-trigger overrides (TriggerKey -> template name)
        TrialTemplates  = @{
            OnLogon                  = 'sms_account_alerts'
            OnUnlock                 = 'sms_account_alerts'
            OnRdp                    = 'sms_account_alerts'
            OnFailedLogonBurst       = 'sms_internal_alerts'
            OnDefenderDisabled       = 'sms_internal_alerts'
            OnUpdatesPendingCritical = 'sms_account_alerts'
            OnFirewallOff            = 'sms_internal_alerts'
            OnLock                   = 'sms_account_alerts'
        }
    }

    Monitoring = @{
        ActiveDurationMinutes = 45
        PollIntervalSeconds   = 120
        EventPollSeconds      = 30
        IncludeLockEvents     = $true
        LogRoot               = '%ProgramData%\HomeCompliance\pc-access-monitor'
    }

    Dedupe = @{
        CooldownMinutes               = 15
        FailedLogonBurstThreshold     = 5
        FailedLogonBurstWindowMinutes = 10
    }

    Triggers = @{
        OnLogon                  = $true
        OnUnlock                 = $true
        OnRdp                    = $true
        OnFailedLogonBurst       = $true
        OnDefenderDisabled       = $true
        OnUpdatesPendingCritical = $true
        OnFirewallOff            = $true
        OnLock                   = $false
    }

    MachineLabel = 'xps'
}
