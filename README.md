# PC Access Monitor (Home Compliance)

Windows PowerShell toolkit for **xps** (and other home PCs) that watches legitimate access/security events, keeps monitoring for a configurable window after access, and sends **SMS alerts** via Twilio when triggers fire.

**Not** a keylogger, clipboard monitor, or credential stealer — only Security/System-style access signals and host health checks the machine owner enables.

## Files

| File | Role |
|------|------|
| `Watch-PcAccess.ps1` | Main watcher: Security events + active monitoring + triggers |
| `Send-SmsAlert.ps1` | Isolated Twilio REST SMS sender (`-DryRun` supported) |
| `Install-Watcher.ps1` | Registers Scheduled Tasks (logon + interval) |
| `Config.psd1` | Live config (edit toggles; **no secrets**) |
| `config.example.json` | Same settings documented as JSON |
| `triggers/*.ps1` | Extra modular triggers (Defender, updates, firewall) |

Logs default to `%ProgramData%\HomeCompliance\pc-access-monitor\` (falls back to `%LOCALAPPDATA%\...`).

## Requirements

- Windows PowerShell **5.1+** (built-in)
- **Administrator** (or equivalent) to read the **Security** event log (`4624`, `4625`, `4800`, `4801`)
- Twilio account + SMS-capable number (for real SMS)
- Optional: `PSWindowsUpdate` module for richer update checks (COM fallback included)

## Quick install (home PC)

1. Copy this folder somewhere stable, e.g. `C:\Tools\HomeCompliance\pc-access-monitor\`.
2. Edit `Config.psd1`: set `MachineLabel` (e.g. `xps`), trigger toggles, `ActiveDurationMinutes` (30–60), cooldowns.
3. Set **User** or **Machine** environment variables (never commit tokens):

   ```text
   TWILIO_ACCOUNT_SID=ACxxxxxxxx
   TWILIO_AUTH_TOKEN=your_token
   TWILIO_FROM=+1xxxxxxxxxx
   ALERT_TO=+1yyyyyyyyyy
   ```

   PowerShell (current user):

   ```powershell
   [Environment]::SetEnvironmentVariable('TWILIO_ACCOUNT_SID','ACxxx','User')
   [Environment]::SetEnvironmentVariable('TWILIO_AUTH_TOKEN','secret','User')
   [Environment]::SetEnvironmentVariable('TWILIO_FROM','+15551234567','User')
   [Environment]::SetEnvironmentVariable('ALERT_TO','+15557654321','User')
   ```

   Sign out/in (or reboot) so Scheduled Tasks see User env vars; Machine-level vars apply system-wide.

4. **Elevated** PowerShell:

   ```powershell
   cd C:\Tools\HomeCompliance\pc-access-monitor
   .\Install-Watcher.ps1
   ```

5. Confirm tasks: `HomeCompliance-PcAccessMonitor` (AtLogon, continuous) and `HomeCompliance-PcAccessMonitor-Poll` (interval `-Once`).

## How it works

1. **Access detection** — polls Security log for interactive logon (`4624` types 2/11), RDP (`4624` type 10), unlock (`4801`), failed logons (`4625`), optional lock (`4800`).
2. **Active monitoring** — on access (or burst failures), enters a timer window (default 45 minutes).
3. **While active** — on a poll interval, runs modular triggers (Defender RTP off, critical updates pending, firewall off).
4. **SMS** — `Send-SmsAlert.ps1` via Twilio; per-trigger cooldown avoids spam. All alerts also append to `alerts.log`.

### Adding a trigger

1. Add a toggle under `Triggers` in `Config.psd1`.
2. Create `triggers\Test-Something.ps1` defining `Invoke-HcTrigger_Something` that returns `$null` or:

   ```powershell
   @{ TriggerKey='OnSomething'; Severity='High'; Summary='...'; Detail='...' }
   ```

3. Name the function `Invoke-HcTrigger_*` — the watcher auto-discovers and runs all such functions during active monitoring.

## Test with DryRun (no SMS charge)

```powershell
cd C:\Tools\HomeCompliance\pc-access-monitor
.\Send-SmsAlert.ps1 -Body "hello from xps" -DryRun
.\Watch-PcAccess.ps1 -DryRun -Once
```

Check `%ProgramData%\HomeCompliance\pc-access-monitor\sms.log` and `watcher.log`.

Live SMS (after env vars set):

```powershell
.\Send-SmsAlert.ps1 -Body "live test from xps"
```

## Uninstall

```powershell
.\Install-Watcher.ps1 -Uninstall
```

Or manually remove tasks `HomeCompliance-PcAccessMonitor` and `HomeCompliance-PcAccessMonitor-Poll`.

## Limits / notes

- Without admin rights, Security log reads fail — watcher logs a warning and keeps running (signal triggers may still work while “active” if entered manually / prior state).
- Windows Update trigger is **best-effort**; if COM/module search fails, it skips and logs.
- Continuous task + interval `-Once` helper: if two instances overlap briefly, cooldown/dedupe reduces duplicate SMS.
- Secrets must stay in environment variables (or OS secret store); `Config.psd1` only holds non-secret placeholders.

## Owner

Home Compliance agent toolkit for Jared Libert — machine label **xps**.
