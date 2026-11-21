#Requires -Version 7.0
<#
.SYNOPSIS
  Shows how much of the weekly limit each 5-hour window cost, grouped by how fast it was spent.
.DESCRIPTION
  Reads state\usage-log.jsonl (one line per successful probe). For each 5-hour window it reports
  the 5-hour points used, the weekly points used over the same span, the burn speed, and the
  ratio "weekly points per 5-hour point". If fast windows have a clearly higher ratio than slow
  ones, pacing saves weekly budget; if the ratios match, pacing only spreads work out.
  Readings have 1-point resolution, so windows with fewer than MinFiveHourPoints are skipped.
#>
param(
    [double]$FastPercentPerHour = 40,
    [double]$MinFiveHourPoints = 10,
    [switch]$Json
)
Import-Module (Join-Path $PSScriptRoot 'ClaudeUsageManager.psm1') -Force

$log = @(Read-CumHistory 'usage-log.jsonl' | Where-Object { $null -ne $_.Week })
if ($log.Count -lt 2) {
    Write-Host "Not enough data yet in $(Get-CumPath 'usage-log.jsonl'). It fills up as the gate probes during normal work."
    exit 0
}

$rows = foreach ($w in ($log | Group-Object Resets)) {
    $pts = @($w.Group | Sort-Object T)
    # A weekly reset inside the window would make the weekly delta meaningless.
    if (@($pts.WeekResets | Sort-Object -Unique).Count -gt 1) { continue }
    $d5 = $pts[-1].Used - $pts[0].Used
    $dw = $pts[-1].Week - $pts[0].Week
    $hours = ($pts[-1].T - $pts[0].T).TotalHours
    if ($d5 -lt $MinFiveHourPoints -or $hours -le 0) { continue }
    [pscustomobject]@{
        WindowEnds     = [datetimeoffset]::FromUnixTimeSeconds([long]$w.Name).ToLocalTime().ToString('yyyy-MM-dd HH:mm')
        FiveHourPoints = [math]::Round($d5, 1)
        WeeklyPoints   = [math]::Round($dw, 1)
        Hours          = [math]::Round($hours, 2)
        PctPerHour     = [math]::Round($d5 / $hours, 1)
        WeeklyPer5h    = [math]::Round($dw / $d5, 3)
        Speed          = if ($d5 / $hours -ge $FastPercentPerHour) { 'fast' } else { 'slow' }
    }
}
$rows = @($rows)

$summary = foreach ($g in ($rows | Group-Object Speed)) {
    $sum5 = ($g.Group | Measure-Object FiveHourPoints -Sum).Sum
    $sumW = ($g.Group | Measure-Object WeeklyPoints -Sum).Sum
    [pscustomobject]@{ Speed = $g.Name; Windows = $g.Count; WeeklyPer5h = if ($sum5) { [math]::Round($sumW / $sum5, 3) } else { $null } }
}

if ($Json) { @{ Windows = $rows; Summary = @($summary) } | ConvertTo-Json -Depth 4; exit 0 }
if (-not $rows.Count) {
    Write-Host "No window has $MinFiveHourPoints+ points of 5-hour usage with weekly data yet ($($log.Count) readings logged)."
    exit 0
}
$rows | Format-Table -AutoSize
$summary | Format-Table -AutoSize
Write-Host "WeeklyPer5h = weekly points spent per 5-hour point. 'fast' = at least $FastPercentPerHour %/h."
Write-Host 'Readings have 1-point resolution: trust the summary only after several windows of each speed.'
