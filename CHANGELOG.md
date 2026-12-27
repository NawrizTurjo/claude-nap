# Changelog

## 0.4.2 - 2026-12-28

- Fix: a 5-hour or weekly pause whose waiter died (app closed, PC off) no longer blocks every
  session forever. Once the reset time has passed, the gate drops it and checks usage again.
- Fix: with PowerShell from the Microsoft Store, `Install.ps1` now writes the stable `pwsh.exe`
  alias into the hook. The versioned path disappeared on update and silently disabled the gate.
- Fix: the pace nap message no longer rounds the sustainable rate to a whole number.
- Tests: 96 cases (27 usage check, 69 manager).

## 0.4.1 - 2026-11-23

- Default `WeeklyStopPercent` raised from 85 to 99 so the weekly allowance is used instead of wasted.

## 0.4.0 - 2026-11-22

- **Pace naps.** When 5-hour usage is at least 15 points ahead of an even spend (95% over the
  window) and the last 20 minutes burned faster than the rest of the window can sustain, the
  gate pauses for 30–50 minutes (15 points ahead → 30 min, 23+ → 50 min), then resumes on its
  own. Naps stay under an hour so the prompt cache is still warm, need 20 minutes of work in
  between, and are skipped in the last hour before a reset. `PaceEnabled: false` turns them off.
- **Weekly guard.** Reads the `seven_day` window from `rate_limit_event`; at `WeeklyStopPercent`
  (default 85%) the gate pauses until the weekly reset. A missing or odd weekly window never
  makes a reading `UNKNOWN`.
- **ntfy notifications.** Set `NtfyTopic` in `config.local.json` to get pause, nap and resume
  messages on your phone (`NtfyServer` defaults to https://ntfy.sh).
- `Show-PaceStats.ps1`: weekly points spent per 5-hour point, per window, fast vs slow. Data
  comes from the new append-only `state\usage-log.jsonl`.
- `Check-ClaudeUsage.ps1` shows weekly usage, the weekly reset, and how far ahead of an even
  spend you are; `-Json` includes `WeeklyPercent`, `WeeklyResetsAtLocal` and `StopReason`.
- `Install.ps1` warns when Claude Code is older than 2.1.234: older CLIs send
  `rate_limit_event` without `unifiedWindows`, so every reading was `UNKNOWN`.
- Fix: the burn rate is measured back from the newest reading, so a reading taken exactly at
  the window edge is no longer dropped.
- Tests: 91 cases (27 usage check, 64 manager).

## 0.3.0 - 2026-10-20

- Experimental **Linux and macOS** support: the same PowerShell 7 scripts, `setup.sh` one-liner,
  `~/.local/share/claude-nap`, symlinked skill, `notify-send` / `osascript` notifications.
  All 56 tests pass on Ubuntu 24.04 (WSL); live use on Linux/macOS is not verified yet.
- Fix: `Install.ps1` failed on a fresh machine without `~/.claude`.
- `CONTRIBUTING.md`, issue forms for platform test reports and bugs.

## 0.2.1 - 2026-10-20

- One-line install/update: `irm https://raw.githubusercontent.com/NawrizTurjo/claude-nap/main/setup.ps1 | iex`.
  Works from Windows PowerShell 5.1 or 7 and keeps `config.local.json` and `state\` on update.

## 0.2.0 - 2026-10-20

- `Start-NapTest.ps1`: run a real pause/resume cycle in about 2 minutes (temporary threshold =
  current usage, fake reset). Verified end to end in the VS Code extension on a Team plan.
- Demo GIF built from that run's real output.
- Fix: `Time to reset` printed as `0h m s`.
- Personal overrides go in git-ignored `config.local.json`; `Install.ps1 -Enforce` writes there.
- Social preview card: `docs/social-preview.png`.
- Tests: 56 cases.

## 0.1.0 - 2026-10-20

First release.

- `Check-ClaudeUsage.ps1`: 5-hour usage, remaining, reset time, time to reset, data source and
  check time, read from Claude Code's `rate_limit_event`. Unverifiable data is reported as `UNKNOWN`.
- `PreToolUse` gate with a 98% threshold, dynamic polling, predictive stop and a 90% block on
  new subagent spawns. Dry-run by default.
- `Wait-ClaudeReset.ps1`: waits for the reset, confirms it with a fresh probe, retries delayed
  resets, and supports a STOP file and Ctrl+C.
- Windows toast notifications at the threshold, before the reset, and on resume.
- `SKILL.md` with the checkpoint and resume procedure for Claude.
- Simulated tests: 52 cases, with no Claude calls.
