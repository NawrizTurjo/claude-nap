#Requires -Version 7.0
<#
.SYNOPSIS
  Waits out a pause (5-hour reset, weekly reset, or a pace nap), confirms it with a fresh probe, then exits.
.DESCRIPTION
  Meant to be started by Claude as a background shell command after the usage gate
  pauses work. Its exit re-invokes the Claude session that started it, and its last
  lines tell Claude what to do:
    RESUME   - fresh probe confirmed usage is below the threshold (or a pace nap ended); continue from the checkpoint
    STOPPED  - the STOP file was found; do not resume
    GAVE UP  - no confirmed reset within MaxWaitHours; do not resume
  Pause kinds (state\pause.json "Kind"):
    reset  - wait for the 5-hour reset. Never trusts the timer alone: after the expected reset it
             probes, and keeps waiting (with backoff) while the server still reports the old
             window, the limit, or no data.
    weekly - same, but for the weekly window; MaxWaitHours counts from the weekly reset.
    pace   - a short nap that ends at ResumeAtUnix. No reset is needed: at the end one probe
             checks that no hard limit was hit meanwhile (then it turns into a reset wait).
  Also usable in a terminal: Ctrl+C stops it.
  Exit codes: 0 RESUME, 3 STOPPED, 4 GAVE UP.
#>
param(
    [string]$Checkpoint,
    [double]$MaxWaitHours
)
Import-Module (Join-Path $PSScriptRoot 'ClaudeUsageManager.psm1') -Force
$config = Get-CumConfig
if (-not $PSBoundParameters.ContainsKey('MaxWaitHours')) { $MaxWaitHours = $config.MaxWaitHours }

function Say([string]$m) {
    $line = '[{0}] {1}' -f [datetimeoffset]::Now.ToString('HH:mm:ss'), $m
    Write-Output $line
    Write-CumLog "WAITER $m"
}
function FromUnix($u) { [datetimeoffset]::FromUnixTimeSeconds([long]$u).ToLocalTime() }

$deadline = [datetimeoffset]::Now.AddHours($MaxWaitHours)
$pause = Read-CumPause
$kind  = Get-CumPauseKind $pause
if ($pause) {
    $target = if ($kind -eq 'pace') { FromUnix $pause.ResumeAtUnix } else { FromUnix $pause.ResetsAtUnix }
} else {
    $u = Get-ClaudeUsage -Config $config
    if ($u.Action -eq 'CONTINUE') {
        Say "RESUME: usage is $($u.UsedPercent)% (below $($config.StopThresholdPercent)%), no wait needed. Continue the task from checkpoint: $Checkpoint"
        exit 0
    }
    if ($u.StopReason -eq 'weekly') { $kind = 'weekly'; $target = $u.WeeklyResetsAtLocal }
    else { $target = if ($u.ResetsAtLocal) { $u.ResetsAtLocal } else { [datetimeoffset]::Now.AddSeconds($config.RetrySeconds[0]) } }
}
if ($kind -eq 'weekly') { $deadline = $target.AddHours($MaxWaitHours) }

$what = switch ($kind) { 'pace' { 'the end of the pace nap' } 'weekly' { 'the weekly reset' } default { 'the 5-hour reset' } }
Say "Waiting for $what expected at $($target.ToString('yyyy-MM-dd HH:mm:ss zzz')). STOP file: $(Get-CumPath 'STOP')"
$nextProbe   = if ($kind -eq 'pace') { $target } else { $target.AddSeconds($config.ResetGraceSeconds) }
$preNotified = $kind -eq 'pace'
$retryIndex  = 0

try {
    while ($true) {
        $now = [datetimeoffset]::Now
        if (Test-CumStopFile) {
            Say "STOPPED: STOP file found. Do not resume the task; tell the user it was stopped manually. Checkpoint: $Checkpoint"
            exit 3
        }
        if ($now -gt $deadline) {
            Say "GAVE UP: no confirmed reset within $MaxWaitHours h. Do not resume; tell the user. Checkpoint: $Checkpoint"
            Send-CumNotification 'Claude usage waiter gave up' "No confirmed reset within $MaxWaitHours h." $config
            exit 4
        }
        if (-not $preNotified -and $now -ge $target.AddMinutes(-$config.PreNotifyMinutes)) {
            $preNotified = $true
            Send-CumNotification 'Claude usage resets soon' "Expected reset at $($target.ToString('HH:mm:ss')). Will verify, then resume." $config
        }
        if ($now -ge $nextProbe) {
            $u = Get-ClaudeUsage -Config $config
            if ($kind -eq 'pace') {
                if ($u.Status -eq 'OK' -and $u.Action -eq 'STOP') {
                    # A hard limit was reached meanwhile (for example by another session): wait for its reset.
                    $kind = if ($u.StopReason -eq 'weekly') { 'weekly' } else { 'reset' }
                    $target = if ($kind -eq 'weekly') { $u.WeeklyResetsAtLocal } else { $u.ResetsAtLocal }
                    $resetUnix = if ($kind -eq 'weekly') { $u.WeeklyResetsAtUnix } else { $u.ResetsAtUnix }
                    Set-CumPause $u "Limit reached during a pace nap ($($u.StopReason))." $resetUnix $kind
                    if ($kind -eq 'weekly') { $deadline = $target.AddHours($MaxWaitHours) } else { $deadline = [datetimeoffset]::Now.AddHours($MaxWaitHours) }
                    $nextProbe = $target.AddSeconds($config.ResetGraceSeconds)
                    $preNotified = $false
                    Say "Pace nap over, but the $($u.StopReason) limit is reached ($($u.UsedPercent)% 5-hour, $($u.WeeklyPercent)% weekly). Now waiting for the reset at $($target.ToString('yyyy-MM-dd HH:mm:ss zzz'))."
                    continue
                }
                # CONTINUE, or UNKNOWN: a nap only spreads usage out, so resuming is safe; the gate keeps checking.
                Clear-CumPause
                Set-CumPaceNapEnded
                $state = if ($u.Status -eq 'OK') { "5-hour usage $($u.UsedPercent)%, weekly $($u.WeeklyPercent)%" } else { "usage UNKNOWN ($($u.Problems -join '; ')); the gate keeps checking" }
                Say "RESUME: pace nap over ($state). Continue the previously authorized task from checkpoint: $Checkpoint . Verify completed items before skipping them; do not redo finished work or add new scope."
                Send-CumNotification 'Pace nap over' "Resuming. $state." $config
                exit 0
            }
            if ($u.Status -eq 'OK' -and $u.Action -eq 'CONTINUE') {
                Clear-CumPause
                Clear-CumNapTest
                Say "RESUME: reset confirmed by a fresh probe: $($u.UsedPercent)% used, weekly $($u.WeeklyPercent)%, next reset $($u.ResetsAtLocal.ToString('yyyy-MM-dd HH:mm:ss zzz')). Continue the previously authorized task from checkpoint: $Checkpoint . Verify completed items before skipping them; do not redo finished work or add new scope."
                Send-CumNotification 'Claude work resuming' "Usage $($u.UsedPercent)% after reset. Resuming from checkpoint." $config
                exit 0
            }
            $delay = $config.RetrySeconds[[math]::Min($retryIndex, $config.RetrySeconds.Count - 1)]
            $retryIndex++
            if ($u.Status -eq 'OK' -and $u.StopReason -eq 'weekly' -and $u.WeeklyResetsAtLocal -gt $target) {
                $kind = 'weekly'
                $target = $u.WeeklyResetsAtLocal
                $deadline = $target.AddHours($MaxWaitHours)
                $nextProbe = $target.AddSeconds($config.ResetGraceSeconds)
                $preNotified = $false
                Say "Weekly limit guard: weekly usage $($u.WeeklyPercent)% (stop $($config.WeeklyStopPercent)%). Waiting for the weekly reset at $($target.ToString('yyyy-MM-dd HH:mm:ss zzz'))."
            } elseif ($u.Status -eq 'OK' -and $u.StopReason -ne 'weekly' -and $u.ResetsAtLocal -gt $target) {
                $target = $u.ResetsAtLocal
                $nextProbe = $target.AddSeconds($config.ResetGraceSeconds)
                $preNotified = $false
                Say "Still limited ($($u.UsedPercent)%, server status $($u.LimitStatus)); server now reports reset at $($target.ToString('HH:mm:ss zzz')). Waiting."
            } else {
                $nextProbe = [datetimeoffset]::Now.AddSeconds($delay)
                $state = if ($u.Status -eq 'OK') { "still at $($u.UsedPercent)% (weekly $($u.WeeklyPercent)%)" } else { "UNKNOWN ($($u.Problems -join '; '))" }
                Say "Reset not confirmed yet: $state. Re-checking in $delay s."
            }
        }
        Start-Sleep -Seconds 1
    }
} finally {
    # Reached on Ctrl+C as well as on normal exits.
    Write-CumLog 'WAITER exited'
}
