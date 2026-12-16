# The river test bed: films every stroke case in cases/ once per arm (an arm is only a label that
# names the film's folder, so the films of two builds can sit side by side), each case the first map
# of its own run, then measures them all (rt_measure.gd: the table and the every-3-frames sheets).
#
#   pwsh -NoProfile -File <tt-sim>/tools/river_testbed/run_suite.ps1 -Worktree <worktree>
#        [-Cases c,perp] [-Arms off,on] [-SkipFilm] [-SkipReplay]
#
# Takes the Godot lane itself for the filming (render jobs need it) and releases it before the
# headless measuring. A worktree that lacks tools/river_testbed gets this folder copied in
# (untracked there). Films and the table go to the worktree's user folder,
# render_jobs/river_testbed/ (table.md, sheet_<case>_<page>.png).
param(
    [Parameter(Mandatory = $true)][string]$Worktree,
    [string[]]$Cases = @(),
    [string[]]$Arms = @("on"),
    [switch]$SkipFilm,
    [switch]$SkipReplay,
    [string]$Lane = "river-testbed"
)
$ErrorActionPreference = "Stop"
$here = $PSScriptRoot
$wt = $Worktree.TrimEnd("/", "\")
$kit = Join-Path $wt "tools/river_testbed"
if (-not (Test-Path (Join-Path $kit "rt_film.gd"))) {
    Copy-Item -Recurse $here $kit
}
# pwsh -File passes "-Cases a,b" as one string: split it.
$Cases = @($Cases | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
$Arms = @($Arms | ForEach-Object { $_ -split "," } | Where-Object { $_ -ne "" })
if ($Cases.Count -eq 0) {
    $Cases = Get-ChildItem (Join-Path $kit "cases") -Filter *.json | ForEach-Object { $_.BaseName }
}
$env:RT_FILMS = "user://render_jobs/river_testbed"
if (-not $SkipFilm) {
    pwsh -NoProfile -File D:/dev/tabletop/tools/lane.ps1 acquire $Lane
    if ($LASTEXITCODE -ne 0) { Write-Output "lane busy"; exit 3 }
    try {
        foreach ($case in $Cases) {
            foreach ($arm in $Arms) {
                $env:RT_ARM = $arm
                $job = (Join-Path $kit "cases/$case.json") -replace "\\", "/"
                Write-Output "== film $arm $case"
                godot --path $wt --windowed --resolution 1920x1080 --position 320,120 --script res://tools/render_jobs/run.gd -- $job 2>&1 |
                    Select-String -Pattern "RJ\|.*(film|rebuild|error|ERROR|TIMEOUT|HANG|done in)" |
                    ForEach-Object { $_.Line }
            }
        }
    }
    finally {
        pwsh -NoProfile -File D:/dev/tabletop/tools/lane.ps1 release $Lane
    }
}
$margs = @("--headless", "--path", $wt, "--script", "res://tools/river_testbed/rt_measure.gd", "--", "--films", $env:RT_FILMS, "--cases", ($Cases -join ","))
if ($SkipReplay) { $margs += "--no-replay" }
godot @margs 2>&1 | Select-String -Pattern "^(RT|\|)" | ForEach-Object { $_.Line }
