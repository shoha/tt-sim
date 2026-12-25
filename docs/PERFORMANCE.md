# Performance

Measured findings for tt-sim's renderer, and the procedure that produced them. Read
this before attempting any rendering optimization -- several obvious-looking ideas are
already known dead ends, with numbers.

## Read this first

This file has two parts. The four sections starting here are a reference front: the rules, the
measuring procedure in brief, the budgets and decisions a change is judged against, and an index
of the log. Everything after "Index of the log" is the measurement log, in the order it was
written. Each log section records one round with its date, machine and method, and later sections
often re-measure, replace or revert earlier ones; the index says which ones still describe the game.

Who reads what:

- Changing rendering, shaders, foliage, the ground, loading or an authoring hot path: this front,
  then "How to measure without fooling yourself" in full and "Known dead ends -- do not revisit
  without new evidence".
- Setting or judging a budget: "Budgets and decisions in force" and the log section each row names.
- Checking whether an idea was already tried: "Known dead ends -- do not revisit without new
  evidence", the audit's "Dead ends" and "Found false", then the index.

Three rules every change respects:

1. Never claim a change is performance-neutral from reading code; measure it (the rule in the
   repo's `CLAUDE.md`). The regression guard ("The guard") counts bytes, nodes and shader writes
   but cannot see milliseconds: the pinned procedure is the judge of those.
2. Measure with the pinned procedure (below): a pinned viewport, vsync off, an in-run A/B against a
   reference, and a drift check. Absolute numbers from different runs or sessions do not compare.
3. The GPU is shared. Check it is idle before measuring (one run read 15 times slower while a game
   held the GPU), quiesce other Godot work, stop the game as soon as a measurement ends, and mark
   numbers taken on a busy GPU as indicative, as the log does.

Almost every number here is from one RTX 3080 (Ryzen 9 5900X) on a debug build. No weak GPU has
been measured; the minimum-spec figures are estimates.

## The procedure in brief

The full text, with the four instrument failures behind it, is "How to measure without fooling
yourself"; its subsection "In-run shader A/B by hot-swapping `Shader.code`" gives a same-run
shader A/B without restarts.

1. Pin the viewport: an untracked `override.cfg` in the project root sets the viewport to
   1920x1080 with `window/stretch/mode="canvas_items"` and `window/stretch/aspect="keep"`. Record
   the viewport size with every number and never compare across sizes.
2. Disable vsync in `user://settings.cfg` (`scenes/root.gd` applies it over `override.cfg`).
   `tests/test_play_level.tscn` never runs `root.gd`: there, add `display/window/vsync/vsync_mode=0`
   to `override.cfg`.
3. Check GPU utilization (`nvidia-smi`) and stop background `godot --headless` runs.
4. Per run: load the level, press Home (deterministic pose), press F3 (logging starts with the
   overlay), wait about 30 s, read `user://perf_logs/` with `elapsed_s > 5`. Pair samples only when
   `primitives` and `draw_calls` match.
5. A/B inside one run (the F3 digit toggles, grouped by the `toggle_*` columns). When a change
   cannot be toggled, measure a stable reference ("foliage hidden") in every run and compare
   deltas or ratios. A uniform offset across every configuration is drift, not a regression.
6. Afterwards delete `override.cfg`, restore `user://settings.cfg` and stop the game.

Later rounds run the same A/B through render jobs and `perfaudit_gpu.gd perf` (6 rounds, the first
discarded, order rotated; median of the round medians with a drift ratio): "Performance audit
2026-11". To time an exported build on the dev machine, see "Exported build timing (card
export-60fps-probe, 2026-11-19)": the driver caps an exe named `TTSim.exe` at 60 fps.

## Budgets and decisions in force

| Budget or decision | Value | Set in |
|---|---|---|
| Frame budget | 16.7 ms (60 fps) at 1080p on the minimum spec | "Minimum-spec estimate (topic minspec2, 2026-11-10)" |
| Minimum spec | GTX 1060 / RX 580 / Iris Xe class GPU at 1080p, 60 fps, with the Low settings and render scale as the levers. Estimated: a 1060 holds 60 fps at the defaults on standard maps, not on filled ones | "Minimum-spec estimate (topic minspec2, 2026-11-10)" |
| Quality presets | High (the defaults), Low (SSAO off and Unblended cascades, Soft High shadows kept), Lowest; Custom when the rows match none | "Quality presets and the first-run pick (topic autoquality, 2026-11-10)" |
| First-run pick | On (`tt_sim/graphics/auto_quality=true`): a GPU bench behind the title picks the preset; its error leans toward Low | "Quality presets and the first-run pick (topic autoquality, 2026-11-10)" |
| Default shadow quality | High (was Ultra); the guard allows at most High | "Shadow quality tiers (topic shadowtier, 2026-11-08)" |
| Shadow cascades, Foliage edges | Defaults Blended and Smooth (the shipped look); Unblended, Single and Fast are player options | "Shadow cascades and foliage edges (topic perfaudit, card gpuoptions, 2026-11-09)" |
| World resolution | The world viewport renders at the window's pixels, clamped at 4K (the 1080p-class size below 1080p) | "Output-sized world viewport (topic rendersize, 2026-11-09)" |
| Render scale | The player's lever: default 100 %, no Auto default, FSR 1.0 below 100 % | "Output-sized world viewport (topic rendersize, 2026-11-09)" |
| Ground clipmap | On in play mode; 96 / 128 / 160 MB at rest on 100 / 200 / 320 ft maps | "Ground clipmap (topic clipmap1, cards clipmap1 and clipmap2, 2026-11-09)", "Wins" |
| Default look | Painted | "Exported build timing (card export-60fps-probe, 2026-11-19)" |
| Painted against Classic | At most 0.3 ms GPU more per view (the owner's criterion, with an "up to +0.4" allowance) | "Exported build and Linux check, 2026-11-16 (card painter-default-gate)" |
| Fire | 0.5 ms GPU at home, 0.3 ms at zoom 20 (night too), CPU under 0.1 ms a frame | "Fire, production port (C7, 2026-10-18)" |
| Token spawning | `TokenSpawnQueue` spends 4 ms a frame; the last pop-in of a 500-token load comes within 1.5 s | "The guard", "Doubling pop-in (topic sysidle, card sysidle, 2026-11-09; look-pending)" |
| Start-up scripts | The scripts compiled before the first frame are capped by `LIMIT_SCRIPTS` in `tests/unit/test_boot_graph.gd` (each costs about 7.7 ms in an exported pack): a new start-up script needs a reason or a first-use load | "The guard" |
| Regression counters | Bytes, nodes, surfaces, collision tiles and shader writes in `tools/perf_budget_counters.gd`; raising a limit is a decision to measure first | "The guard" |
| Authoring hitches | The benches count frames over 33 ms (and held frames over 16.7 ms); the terrain core's held work under 2 ms median and 3 ms p95; ground landed under 0.25 s after a release | "Terrain core in authoring (card terraform-p2-parity, 2026-11-23)" |
| Warm load | A 200 ft map from the title under 1.27 s | "Terrain core in authoring (card terraform-p2-parity, 2026-11-23)", "The flip check (card terraform-flip-check, 2026-11-30)" |
| Map size | 320 ft hard cap (the document format refuses more than 64 cells); up to 250 ft recommended | "Map size sweep (2026-10-09)" |
| Idle frame caps | 15 fps unfocused, 5 fps minimized | "Idle throttle (topic sysidle, card sysidle, 2026-11-09)" |
| Memory | No budget stated. Measured: 949 to 1,085 MB of video memory in play by Godot's counters; a 3 GB card fits | "Minimum-spec estimate (topic minspec2, 2026-11-10)" |

## Index of the log

The sections this index lists are in `docs/history/performance_log.md`, except `How to measure without fooling yourself`, `Known dead ends -- do not revisit without new evidence`, `Measuring on a real weak GPU`, `512 m Baseline (3d449e2d, Apple M1 Max Metal 4.0 mobile & forward_plus)`, `Cumulative Campaign Scorecard (3d449e2d Baseline -> c03575d4 Post-Campaign)` and `Wave P4 Grand Finale Scorecard (3d449e2d -> c03575d4 -> 3f4c7c66)`, which stay in this file after the index.

Every log section of level two, with its level-three sections indented, grouped by subsystem and
in file order within each group. Status: `current` (its conclusion still describes the game),
`superseded by "<title>"` (a later section re-measures or replaces it), `historical` (the code it
measured was replaced or removed), `unclear` (the file does not say).

### Measurement method and overviews

- "Performance audit 2026-11": the November audit's method, wins, false leads, dead ends, open work and guard. `current`
  - "Wins": merged savings with before, after and commit; the best list of what the game does today. `current`
  - "Found false": premises the audit disproved, among them the 1080p-only viewport and boot as a dev-run artifact. `current`
  - "Dead ends": vertex-lit ground cover, bent normals, a full-map ground bake, PCSS, compound collision. `current`
  - "Open": unmerged findings with their sizes; weak GPUs never measured; first-view and boot levers remain. `current`
  - "The guard": deterministic counters in `test_perf_budget.gd` hold the wins; they cannot see milliseconds. `current`
- "Known dead ends -- do not revisit without new evidence": distance LOD, occlusion culling, shadow distance, buffer uploads, with numbers. `current`
- "How to measure without fooling yourself": the pinned procedure; pinned viewport, vsync off, in-run A/B, drift checks. `current`
  - "In-run shader A/B by hot-swapping `Shader.code`": same-run shader A/B through probes, with runtime vsync off. `current`
- "Exported build timing (card export-60fps-probe, 2026-11-19)": the export's 60 fps cap is the NVIDIA driver keyed on the exe name. `current`
- "Measuring on a real weak GPU": one command and one report file that would replace every weak-GPU estimate. `current`
- "512 m Baseline (3d449e2d, Apple M1 Max Metal 4.0 mobile & forward_plus)": repeatable 512 m (`336x336` cells) CPU/GPU harness (`tools/bench/perf_512m.gd`), full authoring/play measurements across `18/60/150/320 m`, in-run GPU ablations, and top 10 ranked bottlenecks. `superseded by "Cumulative Campaign Scorecard (3d449e2d Baseline -> c03575d4 Post-Campaign)"`
- "Cumulative Campaign Scorecard (3d449e2d Baseline -> c03575d4 Post-Campaign)": post-campaign (`PERF-0` through `PERF-7`, PRs #52–#62) side-by-side 512 m Metal 4.0 `mobile` and `forward_plus` scorecard, steady-state memory & teardown hygiene, create/open and live-edit timings, overview ablations/inventory, and remaining bottlenecks > 3 ms. `superseded by "Wave P4 Grand Finale Scorecard (3d449e2d -> c03575d4 -> 3f4c7c66)"`
- "Wave P4 Grand Finale Scorecard (3d449e2d -> c03575d4 -> 3f4c7c66)": final post-Wave-P4 (`PERF-8` #66, `PERF-9` #67, `PERF-10` #68) 3-stage 512 m Metal 4.0 `mobile` and `forward_plus` scorecard across all 4 zoom levels, steady-state VRAM/RAM, create/open, live edits, and post-P4 ablations. `current`

### Rendering, shadows and looks

- "Where the frame goes": Sandy Clearing: foliage 76 % of the frame, culled as one box per species. `superseded by "Spatial foliage chunking"`
- "Per-frame idle and drag work removed (2026-09-15)": the tilt-shift quad, idle zoom work and per-frame drag work are gone. `current`
- "Painted backdrop (2026-10-10, indicative)": the title backdrop costs at most 0.14 to 0.16 ms at 1080p, never in play. `current`
- "Eye view frame cost (topic eyeperf, 2026-11-03)": the eye view costs 0.6 to 1.25 times the home view's GPU time. `current`
- "Eye foliage light (card eyefoliage, 2026-11-03)": the eye view's foliage light costs nothing measurable. `current`
  - "Near grass at the eye (topic eyegrass, 2026-11-03)": the eye's near-grass term, measured in-run against itself switched off. `current`
- "Painted forest cost (card painter-perf-forest, 2026-11-14)": the first Painted-against-Classic cost on forest views. `superseded by "Painted vs Classic after the 2026-11-15 night merges (card painter-perf-recheck, 2026-11-16)"`
- "Painted perf round (cards painter-perf-cull, -shadow, -strokes, -cpu, 2026-11-14)": Painted culling, shadow, stroke and CPU savings. `superseded by "Painted vs Classic after the 2026-11-15 night merges (card painter-perf-recheck, 2026-11-16)"`
  - "Round 2 (cards painter-perf-derive, -taiga, -cold, -buried, then painter-perf-final, 2026-11-14)": the second Painted savings round, one scene per job. `superseded by "Painted vs Classic after the 2026-11-15 night merges (card painter-perf-recheck, 2026-11-16)"`
  - "Painted token fade (card painter-look-fade, 2026-11-15, look-pending)": partial fading of geometry that blocks tokens; the fades were removed. `historical`
- "Canopy window removed (card painter-canopy-remove, 2026-11-16, look-pending)": the view-center canopy window is deleted; it cost 0, being off everywhere. `current`
- "Painted vs Classic after the 2026-11-15 night merges (card painter-perf-recheck, 2026-11-16)": four cells over 0.3 ms, the step being the fade removal. `superseded by "Exported build and Linux check, 2026-11-16 (card painter-default-gate)"`
- "Painted vegetation cost round (card painter-perf-veg, 2026-11-16)": vegetation savings; taiga and river stayed over 0.3 ms (the crowns are the look). `superseded by "Exported build and Linux check, 2026-11-16 (card painter-default-gate)"`
- "Exported build and Linux check, 2026-11-16 (card painter-default-gate)": the facts checked before Painted became the default. `current`
  - "Editor build, main 64e84f3f (Painted minus Classic, GPU ms)": only taiga home is over 0.3 ms (+0.40); seven-view mean -0.24 ms. `current`
  - "Exported release build": its exported GPU numbers ran under the driver's 60 fps cap, downclocked. `superseded by "Exported build timing (card export-60fps-probe, 2026-11-19)"`
  - "Linux (WSL2 Ubuntu 24.04, Godot 4.7.2 Linux editor binary, Mesa llvmpipe Vulkan 1.4, Forward+)": Painted draws correctly on software Vulkan; speed unproven. `current`
- "Shadow quality tiers (topic shadowtier, 2026-11-08)": the tier is a per-pixel cost; default High, Ultra 0.55 ms more for nothing visible. `current`
- "Shadow cascades and foliage edges (topic perfaudit, card gpuoptions, 2026-11-09)": Unblended, Single and Fast save 0.3 to 1 ms; defaults unchanged. `current`
- "Render scale (topic perfaudit, card renderscale)": the FSR Render scale setting; its cost table predates the output-sized viewport. `current`
- "Output-sized world viewport (topic rendersize, 2026-11-09)": world renders at window pixels to 4K; home 2.70 / 4.68 / 11.65 ms. `current`
- "Minimum-spec estimate (topic minspec2, 2026-11-10)": GTX 1060 and Iris Xe estimates from an RTX 3080 split; levers ranked. `current`
- "Quality presets and the first-run pick (topic autoquality, 2026-11-10)": High, Low, Lowest and a measured first-run pick, shipped on. `current`

### Foliage and ground

- "The foliage primitive budget": an 8M-primitive per-player budget; its slider is gone. `superseded by "Zoom-keyed ground thinning (topic foliagelod, 2026-11-09)"`
  - "The budget as a per-user runtime setting": building every instance at import and thinning at runtime. `superseded by "Zoom-keyed ground thinning (topic foliagelod, 2026-11-09)"`
  - "Real-map validation (Sandy Clearing, 112 MB)": the budget's allocation on the real map; landmark trees thinned. `superseded by "Zoom-keyed ground thinning (topic foliagelod, 2026-11-09)"`
- "Spatial foliage chunking": foliage split into spatial chunks culled one by one; behind every later foliage number. `current`
  - "Rendered measurement: chunking vs. unchunked (Sandy Clearing, real render)": chunking's frame-time win in a real render. `current`
  - "Rendered measurement: chunk size 5 vs. 10 (Sandy Clearing, real render)": chunk size compared by foliage cost; size 10 shipped. `current`
  - "Map load cost (Sandy Clearing, headless)": chunking's load cost on the imported-GLB path. `unclear`
- "Foliage backlight (2026-09-16)": decision: backlight ships at 0.0 for trees and grass. `current`
- "Tree trunk and rock decimation in the asset catalog (2026-09-18)": decimated trunks and rocks; its first numbers came from broken assets. `superseded by "Final assets vs. original export, same session (2026-09-18)"`
  - "Correction: the first decimation pass had deleted the trunks": the first pass emptied the trunks; redone. `unclear`
  - "Final assets vs. original export, same session (2026-09-18)": finished catalog against the untouched export in one session. `unclear`
- "Grass card thinning in the asset catalog (2026-09-18)": thinned three grass clumps' cards to cut alpha fill. `unclear`
- "Authored scatter rebuilds (2026-09-26)": GDScript cell rebuilds: 48 to 57 ms a dense cell on a worker. `superseded by "Native scatter generator (2026-10-20, card native-scatter)"`
- "Ground shader: 8 layers, rules, steep faces (2026-09-26, P3-4)": cost of the 8-slot layer table, cliff rules, side projections. `superseded by "Ground shader: index layers (2026-10-13, ground layers G3)"`
- "Ground accents (2026-09-27)": accents cost 0.4 to 0.6 ms at home, nothing until a biome lists them. `current`
- "Ground shader: index layers (2026-10-13, ground layers G3)": the ground reads per-map texture arrays through index maps. `current`
  - "Broad edge: one tint map (2026-10-13, ground layers G4)": the broad edge reads one tint map instead of two slot maps. `current`
- "Broadleaf clump crowns (A2, 2026-10-11)": A2 crowns: fewer triangles, more alpha fill. `superseded by "Painted foliage light and round 5 crowns (2026-10-12)"`
- "Painted foliage light and round 5 crowns (2026-10-12)": cost of the painted foliage light and the round 5 crowns. `current`
- "Ground look and grass masses (ground ship, 2026-10-15)": timing of the round 20 ground look and grass masses. `current`
  - "Optimizations (2026-10-15)": three exact optimizations (stamps, variants, rims). `current`
- "Native scatter generator (2026-10-20, card native-scatter)": scatter jobs run in the C++ extension with bit-equal rows. `current`
- "Ground cover under the brush (2026-10-20, card native-cover)": native grids: the probe cell 743.8 ms in GDScript, 20.3 ms native. `current`
  - "Round 2: landing by cost (card native-cover round 2)": where a landing's time goes, and landing within a frame budget. `current`
- "Arrival motion (2026-10-20, card motion)": the staged arrival motion against the motion before it, in-run A/B. `current`
- "Terrain response in the scatter generator (2026-10-24, steps S12a and S12b)": cost of slope and response curves. `current`
  - "Native (S12b)": curves in the native library; replaces the earlier native numbers for curved cells. `current`
  - "The water_dist axis (S12c, 2026-10-25)": cost of the lazily built water-distance grid. `current`
- "Wind (wind_a, 2026-10-30)": global wind uniforms replace per-material gusts; indicative. `current`
  - "Weather particles follow the wind (wind_b, 2026-10-30)": the particles' wind sampling cost, CPU microseconds. `current`
  - "Mills, vanes and cloth follow the wind (wind_c, 2026-10-30)": ten mills and thirty vanes against a 0.05 ms aim. `current`
- "Ground pre-pass (topic perfaudit, card gpuprepass, 2026-11-08)": the ground shades through light(): home 3.94 to 3.27 ms. `current`
- "Ground skirt shadows (topic perfaudit, card groundskirt, 2026-11-08)": a shadowless skirt: full zoom-out 2.43 to 1.94 ms. `superseded by "Inner ring (card skirtring, 2026-11-09)"`
  - "Inner ring (card skirtring, 2026-11-09)": the skirt's inner 10.4 m receives shadows again for about 0.12 ms at home. `current`
- "Ground-cover lighting (topic perfaudit, card foliagelight)": a lean ground-cover light: -0.18 ms home, -0.54 at zoom 20. `current`
  - "Material copies (topic perfaudit, card matcopy, 2026-11-08)": copies drawing faster was a probe artifact, not a game cost. `current`
- "Flowers in shade (topic foliagefix, 2026-11-09, look-pending)": flowers in shadow are unchanged since before the audit; no regression. `current`
- "Scatter load: native instance buffers (topic perfaudit, card scatterload, 2026-11-09)": 320 ft filled load 426 to 165 ms. `current`
- "Zoom-keyed ground thinning (topic foliagelod, 2026-11-09)": ground cover thins with camera size; -0.64 ms at zoom 20. `current`
  - "Gentler far end (topic tweaks, 2026-11-09; look-pending)": the far end keeps 21/32; its saving is estimated, not measured. `current`
- "Foliage mipmaps (topic foliagelod, 2026-11-09)": mipmapped foliage and rock textures: -0.20 to -0.42 ms for 5.9 MB. `current`
- "Ground clipmap (topic clipmap1, cards clipmap1 and clipmap2, 2026-11-09)": baked ground windows save 0.44 to 0.92 ms at table views. `current`
  - "Patches, parts and idle strips (card clipmap4, 2026-11-09)": edits rebake patches, not whole windows; idle strips are freed. `current`

### Water

- "Water flow map (2026-09-23)": the flow-map advection's GPU cost against the water shader before it. `current`
- "Authored water surface (2026-09-27, P4-2)": the merged water costs what its screen coverage costs; kept. `current`
- "Water tool: carve on a worker (2026-09-27, P4-4)": a water edit's heavy half runs on a worker. `current`
- "In-game authoring phase 4 (water): pinned performance pass (2026-09-27)": water in play, its shader, gestures, load and memory. `current`
  - "Play-time frame time": wet against dry maps in play at home and zoom 20. `current`
  - "Water shader with the merged authored mesh": the whole authored water's cost; kept. `current`
  - "Authoring: water gestures and sculpt by the water": every water gesture's frames; the worst is the landing. `current`
  - "Load time and memory": water adds about 0.23 to 0.26 s to a warm load. `current`
- "Phase 4b (crossings): pinned performance pass (2026-09-27)": crossings in play, on load and in the Bridge tool. `superseded by "Phase 4d (arch and ford): pinned performance pass (2026-10-04)"`
  - "Play: crossings shown and hidden in one run": crossings' GPU cost in play. `superseded by "Phase 4d (arch and ford): pinned performance pass (2026-10-04)"`
  - "Load time": a crossings map's load against warm rounds. `superseded by "Phase 4d (arch and ford): pinned performance pass (2026-10-04)"`
  - "Authoring: the Bridge tool": preview and placement frames. `superseded by "Authoring: the Bridge tool with four kinds"`
- "Phase 4c (waterfalls): pinned performance pass (2026-10-04)": falls in play, on load and in authoring. `current`
  - "Play: the falls mesh shown and hidden in one run": falls cost nothing measurable at home or zoom 20. `current`
  - "Load time and memory": a map with falls against its twin without. `current`
  - "Authoring: strokes that make falls, and an erase": a stroke that makes falls lands in the same frame budget. `current`
- "Phase 4d (arch and ford): pinned performance pass (2026-10-04)": arches and fords in play, on load and in authoring. `current`
  - "Play: crossings shown and hidden in one run": every crossing shown and hidden in one run. `current`
  - "Load time and memory": six crossings against none. `current`
  - "Authoring: the Bridge tool with four kinds": the Bridge tool's frames with four kinds. `current`
  - "Per-crossing rebuild cache (P4d-5b)": a placement's refresh no longer grows with the crossing count: 9.8 ms with six. `current`
  - "Swap and ford build (2026-10-05)": the deck field's re-rasterization was the swap's largest share. `current`
- "Phase 6 (rivers past the map edge): pinned performance pass (2026-10-05)": the opaque skirt, river exits, `SkirtBackdrop`, loads. `current`
  - "The skirt: opaque against transparent in one run": the opaque skirt against the transparent one. `current`
  - "The exits' own draw": an exit's patch and ribbon cost about 0.91 ms at zoom 20; the ribbon 0.05. `current`
  - "SkirtBackdrop": 3.6 microseconds a frame when nothing changes. `current`
  - "Load time and memory": the exits map's cold and warm loads. `current`
  - "Authoring: a river drawn to the edge, and its erase": frames of a river stroke to the edge and its erase. `current`
  - "Edge follow-ups (P6-3, 2026-10-05)": two fixes measured with the build job. `current`
  - "Ponds past the edge (P6-4, 2026-10-05)": a pond against the near edge, built and played. `current`
  - "Erase frame and the stroke's patch (2026-10-05)": the erase's 29 to 30 ms frame and the stroke's patch, attributed. `current`
- "Painted water (card painter-water, 2026-11-15, look-pending)": the Painted water shaders against Classic's on painted ground. `current`

### Terrain and sculpting

- "Sculpting (2026-09-26, P3-3a)": the height pipeline behind Sculpt; its stroke end was later cut (see "Collision tiles"). `current`
- "Phase 5 (starting landforms): pinned performance pass (2026-10-04)": landform open times, first strokes and play. `current`
  - "Opening a new map": the landform recipe ran on the main thread (about 0.5 s at 200 ft). `superseded by "Cold first open of a new map (topic coldopen, 2026-11-09)"`
  - "The first strokes on a shaped map": a shaped map strokes like a flat one. `current`
  - "Play": a terraces map against a flat one in play. `current`
- "Collision tiles (topic perfaudit, card authcollide, 2026-11-08)": 8 m collision tiles: 320 ft stroke end 6.87 to 0.61 ms. `current`
  - "Paint stroke end: no second tint pass (card authcollide)": broad tint at stroke end 7.07 to 0.73 ms. `current`
  - "Sculpt stroke end: native rule fields (card terrainrules, 2026-11-08)": rule fields 5.8-9.3 to 0.8-1.3 ms. `current`
- "Terrain core in authoring (card terraform-p2-parity, 2026-11-23)": the terrain core switch on against off; core met design, some rows worse. `superseded by "The flip check (card terraform-flip-check, 2026-11-30)"`
  - "The held Smooth by part (card terraform-p3-held-path, 2026-11-29)": a held Smooth's frame split by part. `current`
  - "The sculpt release frame (card terraform-p3-release, 2026-11-30)": release frames of the synchronous and pipelined paths. `current`
  - "The stone wall across the river (card perf-wall-river, 2026-11-30)": the wall across a river, every frame attributed. `current`
  - "The flip check (card terraform-flip-check, 2026-11-30)": the phase 2 bench re-run; the first-sculpt long frame found and fixed. `current`
  - "The pond release frame (card perf-pond-release, 2026-11-30)": the pond trace moved to a worker: 45 ms to under 10 ms. `current`
  - "A sculpt stroke right after another on a map with water (card perf-stroke-waits, 2026-11-30)": a deferred end: worst 300+ ms to about 20. `current`

### Authoring hitches

- "First-use pipeline compilation in authoring (2026-09-26)": palette preload and an invisible first draw: first stroke 115 to 23 ms. `current`
- "In-game authoring: pinned performance pass (2026-09-26)": authored maps against Blender maps: play, ground, strokes, memory, loads. `current`
  - "Play-time frame time": no authored-map overhead; cost follows content. `current`
  - "Ground shader": the first ground shader's parts. `superseded by "Ground shader: index layers (2026-10-13, ground layers G3)"`
  - "Ground skirt, and a fix": the skirt cost more than the map at full zoom-out; fixed. `superseded by "Ground skirt shadows (topic perfaudit, card groundskirt, 2026-11-08)"`
  - "Authoring: strokes, regeneration, opening": stroke, regeneration and opening frames. `current`
  - "Memory": static, video and process memory per level. `current`
  - "Load times": cold and warm loads from the title. `current`
- "In-game authoring phase 3: pinned performance pass (2026-09-27)": relief maps in play, the ground, strokes, loads. `current`
  - "Play-time frame time": relief costs little; cost follows content. `current`
  - "Ground shader": the whole phase 3 ground on screen. `superseded by "Ground shader: index layers (2026-10-13, ground layers G3)"`
  - "Authoring: strokes and stroke-end work": Sculpt and Paint stroke-end work at the time. `superseded by "Collision tiles (topic perfaudit, card authcollide, 2026-11-08)"`
  - "Load time and memory": relief adds nothing measurable to loading or memory. `current`
- "The painted look after a water or height edit (card painter-edit-hitch, 2026-11-21)": 85 to 129 ms frames after edits; first causes fixed. `current`
  - "Round 2 (card painter-edit-hitch2, 2026-11-21)": three more causes fixed, results unchanged. `current`
  - "Round 3 (card painter-edit-hitch3, 2026-11-21)": the release path attributed with section timers. `current`
  - "Round 4 (card painter-edit-hitch4, 2026-11-21)": the river's zone build moved to workers. `current`
  - "Plant landing (card painter-plant-landing, 2026-11-22)": the painted trees' tables and other landing costs on workers. `current`
  - "River release (card painter-river-release, 2026-11-22)": the river release's two largest costs fixed. `current`
  - "Held strokes (card painter-held-stroke, 2026-11-22)": a held stroke no longer pays the water field and shading every frame. `current`
  - "Walls and paths (card painter-wall-path, 2026-11-22)": the wall's place frame and path costs attributed and cut. `current`
  - "Never read a MultiMesh back on the main thread (card painter-mm-readback, 2026-11-22)": rule: reading a buffer-only MultiMesh stalls on a GPU readback. `current`
- "Brush latency: lead jobs (2026-10-19, card brush-latency)": plants grew in only after the brush lifted; lead jobs fix it. `current`
- "Worker saves (topic perfaudit, card authsave, 2026-11-09)": saves encode and write on a worker: 320 ft 440.8 to 7.91 ms. `current`

### Tokens and networking

- "Occlusion fade: token data as a shared texture (2026-09-14)": token fade data as one texture; the fade was removed. `historical`
  - "Close-zoom canopy fade (Polish, 2026-10-05)": the view-center canopy window; removed 2026-11-16. `historical`
- "Token ghost (2026-10-24, topic tokenvis)": a translucent silhouette for covered tokens; +0.1 to 0.45 ms at 32 tokens. `superseded by "Token ghost outline and pins at every pitch (card painter-look-ghost2, 2026-11-15, look-pending)"`
  - "Token ghost: self-occlusion fix (2026-10-24, topic ghostself)": the ghost no longer draws on its own token. `current`
- "Eye token pins and edge arrows (card eyepin2, 2026-11-04)": the eye view's far-token pins and edge arrows against them off. `current`
- "Occlusion fade tiles (topic perfaudit, card occfade)": the fade binned into screen tiles; the fade was removed. `historical`
- "Occlusion fade removed (card painter-look-ghost, 2026-11-15, look-pending)": the fade is gone; ghost only is cheaper in both looks. `current`
- "Token ghost outline and pins at every pitch (card painter-look-ghost2, 2026-11-15, look-pending)": an outline-only ghost: two draws per dressed mesh. `current`
- "Library transfer quote on the host (card quote-perf, 2026-12-07)": the host's quote for a partial collection, cut to under 5 ms. `current`
- "Token sync bytes (topic perfaudit, card netspawn, 2026-11-08)": per-token adds and zstd chunks: one placement 96,448 to 423 B. `current`
- "Doubling pop-in (topic sysidle, card sysidle, 2026-11-09; look-pending)": a load's tokens pop in beats of 1, 2, 4, 8 within 1.5 s. `current`
  - "Ripple inside each beat (topic tweaks, 2026-11-09; look-pending)": each token pops up to 0.3 of a beat off its time. `current`

### Loading, boot and system

- "First-launch graphics warm-up (2026-09-29)": the warm-up screen before the title; it now runs behind the title. `superseded by "First launch behind the title (topic firstlaunch, 2026-11-09)"`
  - "Measured (Apple M1 Max, macOS 26, Godot 4.7.2, Metal 4.0, Forward Mobile)": the old warm-up screen on Metal. `historical`
- "Structure shaders in the first-launch warm-up (topic warmstruct, 2026-10-31)": structure shaders join the first-launch warm-up. `current`
- "First launch behind the title (topic firstlaunch, 2026-11-09)": true cold first launch: title at 4.6 s instead of 23 s. `current`
  - "The doors during the warm-up, and the drain (topic firstlaunch2, 2026-11-09)": the hand-over frame 4 s to 180-385 ms. `current`
  - "The structure tool's first open (topic structopen, 2026-11-09)": 685-721 ms plus a bake to one 54-58 ms frame. `current`
  - "Exported games and the surface bake (topic exportbake, 2026-11-09)": exports cannot compress textures, so the pack ships baked maps. `current`
  - "The first view's draw-time compiles (topic firstview, 2026-11-09)": first-view pipelines moved into the warm-up; not the 400 ms frame's cost. `current`
  - "The first view's frame, attributed (topic viewdraw, 2026-11-10)": first view 395 to 113 ms; the cost moved behind the title. `current`
- "Mobile renderer hang (2026-09-26): one occurrence, not reproduced": one hung Mobile load; `jobs/mobile_maps.json` is the regression check. `current`
- "P4b-0: authored map load on workers (2026-09-27)": water's main-thread load work 214 to 14 ms; kept. `current`
- "Map size sweep (2026-10-09)": play cost flat with size; 320 ft hard cap, 250 ft recommended. `current`
- "Map document format 4 (topic perfaudit, card mapformat, 2026-11-09)": binary rows: a 320 ft `map.ttmap` 3.60 to 1.44 MB. `current`
- "Idle throttle (topic sysidle, card sysidle, 2026-11-09)": 15 fps unfocused, 5 minimized: a minimized game uses about 0.01 cores. `current`
  - "A focused window held at 15 fps (card arrivalchop, 2026-11-10)": focus is read every frame, since a launch sends no focus-in. `current`
- "Boot splash (topic sysidle, card sysidle, 2026-11-09)": the d20 icon shown during boot. `superseded by "The d20 splash (topic splash, 2026-11-09; look-pending)"`
  - "The d20 splash (topic splash, 2026-11-09; look-pending)": a sharp painted d20 for +70 ms to the title in an export. `current`
- "Cold first open of a new map (topic coldopen, 2026-11-09)": the cold first open's sheet 8.2 to 2.6 s; no main-thread bakes. `current`
- "Cold driver cache, the intermittent compiler crash and the level-entry frame (card painter-compile-crash, 2026-11-16)": cold-cache method, the driver crash, the level-entry frame fixed. `current`

### Fire

- "Fire (F4): pinned performance pass (2026-10-16)": the fire before its production port (the previous look). `historical`
  - "Cost pass (F4b-3, 2026-10-16): about 40 % off, targets still missed": the previous fire's cost pass. `historical`
  - "Bakes and a worker (F4b-4, 2026-10-16): the ground term a third of what it was": the previous fire's bakes. `historical`
  - "First-burn hitch (F4b-2)": the first burn's texture binding; unchanged by the port. `current`
- "Fire, production port (C7, 2026-10-18)": the production fire meets every target by day. `current`

### Structures and settlements

- "Structures: the painterly look (card S6, 2026-10-28)": the painterly structures' cost; indicative, shared GPU. `current`
  - "Structures: ink and clump patches (card structures-ink, 2026-10-28)": ink and clump patches, main against the branch; indicative. `current`
- "Structure decor plants: one baked mesh (polish3, 2026-10-30)": a building's decor plants are one baked mesh of 2 to 4 surfaces. `current`
- "Settlement furnishings (card settlement, 2026-10-31)": 154 furnishings in 14 baked cells, 62 draw surfaces; indicative. `current`
- "Settlement ground (topic villages2, 2026-10-31)": a street's ground dressing, in-run A/B; indicative. `current`
- "Build hitches, round 1 (topic hitches, 2026-10-31)": owner goal: cut building's top three hitches by a third, output byte-identical. `current`
- "Build hitches, round 2 (topic hitches2, 2026-10-31)": the second round under the same rules. `current`
- "Build hitches, round 3 (topic hitches3, 2026-10-31)": the third round; one shader compile per frame remains. `current`

## How to measure without fooling yourself

Four separate instrument failures produced four wrong conclusions during this work.
All four are avoidable:

1. **Pin the viewport.** `project.godot` sets `window/stretch/aspect="expand"`, so a
   window taller than 16:9 inflates the SubViewport (height = 1920 / window_aspect). A
   0.94-aspect window gave 1920x2043 = 3.92 MP and turned a healthy 58.8 FPS into 3.7.
   Identical primitives and draw calls at both sizes -- the cliff is pure fill cost.
   Always record `viewport_width`/`viewport_height` (CSV columns 20/21) alongside any
   FPS number, and never compare across different viewports.
2. **Disable vsync.** It is on by default, so healthy runs sit at ~17 ms with unknown
   headroom. A comparison at the cap cannot detect a regression, and neither can one at
   a fill-bound floor.
3. **Compare only within a single run.** GPU clock throttling drifts absolute frame
   times badly across a session: the same scene and pose read 1.48x slower after a few
   hours, cleanly multiplicative across three configurations. A cross-run A/B shows
   several ms of pure drift. An unexplained uniform offset across every configuration is
   drift, not a regression -- check that before blaming the change.
4. **Absolute frame times are not comparable across sessions.** The identical shipped
   configuration, same map, same pose, byte-identical geometry (5,242,617 visible
   primitives every time), measured 8.41 ms in one session, 5.27 ms in a later session
   with the GPU verified idle (10% utilization, 47 C, P8), and 123.98 ms while an
   unrelated game held the GPU at 99% utilization. The 15x case was caught only because
   the foliage-hidden reference sample also collapsed (2.47 ms -> 59.58 ms) with
   primitive counts unchanged -- a uniform slowdown across all content with identical
   geometry means the device, not the code, changed. Practical rule: check GPU
   utilization (`nvidia-smi` or equivalent) before measuring, always capture an in-run
   reference configuration, and compare configurations by their delta against that
   reference rather than by absolute milliseconds.

Working procedure. Write an untracked `override.cfg` in the project root (Godot reads it
at runtime and it survives `git checkout`, so both branches measure identically):

```
[display]

window/size/viewport_width=1920
window/size/viewport_height=1080
window/stretch/mode="canvas_items"
window/stretch/aspect="keep"
```

`aspect="keep"` pins the SubViewport regardless of window shape. Disabling vsync must
happen in `user://settings.cfg`, not here: `scenes/root.gd` applies saved graphics
settings at boot and overrides `override.cfg`. **Exception:** `tests/test_play_level.tscn`
never runs `root.gd`, so `user://settings.cfg`'s vsync flag is never applied there --
measuring through that scene needs vsync disabled in `override.cfg` itself, with
`display/window/vsync/vsync_mode=0` added to the `[display]` block above (see "Foliage
backlight (2026-09-16)" for a worked example). Then per run: load the level, press
**Home** for a deterministic camera pose, press **F3** (perf logging only starts when
the overlay is open), wait ~30 s, and read `user://perf_logs/` filtering `elapsed_s > 5`.
Confirm `primitives` and `draw_calls` match between samples before comparing them; if
they differ, the camera differed and the pair is invalid.

The validator bridge can now drive this end to end, including the title-screen navigation
that previously blocked it: `game_state` reports `viewport.window_size`,
`viewport.viewport_size` and `viewport.hovered_control`; and `hovered_control` is how you
confirm a click landed where intended. Prefer `game_click_control`, which targets a named
Control and converts coordinate spaces itself, over raw `game_click`. See `AGENTS.md`'s
Validation Bridge troubleshooting list for the coordinate-space detail rather than
duplicating it here -- an earlier version of this paragraph duplicated it and got it
backwards, which is why it now only points.

Prefer the F3 digit toggles to A/B *inside* one run, then group the CSV by the
`toggle_*` columns -- that is immune to drift. When a change cannot be toggled at
runtime (a const, a project setting, another branch), measure a stable reference
configuration in every run ("foliage hidden" works well) and compare ratios rather than
absolute numbers.

**Delete `override.cfg` and restore `user://settings.cfg` afterwards.** Stop the game as
soon as a measurement finishes -- an idle instance throttles the next run.

Caveats that apply to every number here: these come from a debug build driven through
the validator bridge, not an exported release build, and background `godot --headless`
test runs contend for CPU. Quiesce other work before measuring.

### In-run shader A/B by hot-swapping `Shader.code`

For a shader or material change, the `override.cfg` procedure above still needs a
restart per build and is exposed to clock drift between runs. A handful of
`@run user://*.gd` probes (static `run(base)`, driven through `game_interact`) give a
same-run, same-camera A/B in one batch instead. Used for the water shader rework on
2026-09-23:

- **Hot-swap the shader.** Export the old source with `git show HEAD:shaders/x.gdshader`
  to `user://`, then from a probe set
  `<shared material>.shader.code = FileAccess.get_file_as_string("user://x_old.gdshader")`
  and swap back with the `res://` file. The shared material recompiles in place and global
  uniforms keep working. The first sample after a swap can carry the recompile hitch
  (10 ms seen once), so take a second reading.
- **Vsync and GPU time at runtime.** `DisplayServer.window_set_vsync_mode(VSYNC_DISABLED)`
  and `RenderingServer.viewport_set_measure_render_time(sub.get_viewport_rid(), true)`, then
  read `viewport_get_measured_render_time_gpu(rid)` on the SubViewport. That is a
  single-frame sample, not an average, so read it several times.
- **Quality tiers.** `RenderingServer.global_shader_parameter_set("water_quality_skip_*",
  true)` from a probe flips Low quality without touching Settings.
- **Zoom for fill-cost cases.** `find_child("CameraController", true, false).set("_target_zoom", 7.0)`
  from plain `game_eval`; setting `camera_node.size` directly is overwritten by the
  controller's smoothing.
- Probes live in the user data dir (`%APPDATA%/Godot/app_userdata/TTSim/`), never in the
  repo; delete them afterwards. Alternate old/new at least twice.

## Known dead ends -- do not revisit without new evidence

- **Uploading scatter MultiMesh transforms through `MultiMesh.buffer`** instead of one
  `set_instance_transform()` per instance (2026-09-15). Headless, timing
  `ScatterGlbUtils.process_scatter_instances` on the real Sandy Clearing map, two process
  launches x five reps each: loop 119.7 ms median, buffer 144.8 ms median, medians
  non-overlapping across both launches (raw samples overlap: loop max 148.3 ms, buffer min
  137.9 ms). Twelve GDScript `PackedFloat32Array` writes per instance cost more than one native call;
  the per-call RenderingServer overhead the idea was meant to avoid is not where the time
  goes. Reverted in cfec47c. If the 52k-instance build ever needs to shrink, move the whole
  build onto the worker thread that already parses the GLB rather than changing the upload.
  Still true for a buffer filled in GDScript (perfaudit 2026-11-09: 66.8 against 66.3 ms at 320
  ft filled), but a buffer filled natively is the new evidence that overturns it for authored
  scatter: "Scatter load: native instance buffers" (card scatterload).

- **General triangle budgets.** 420x the geometry cost only 9.2x the frame time. Raw
  triangle count is not the binding constraint; foliage instance count is.
- **Terrain decimation.** Terrain not casting shadows saved 0.03 ms. Terrain is free.
- **Distance-based LOD, billboards, impostors keyed on camera distance.** The camera is
  orthographic, so apparent size does not shrink with depth -- degrading distant foliage
  is *more* visible here than in a perspective game. The orthographic-correct
  reformulation would be zoom-based, driven by `camera.size` (zoom-based foliage density
  and orthographic billboards/impostors, tracked as sub-projects C2 and C3). Neither is
  being pursued: chunking delivered the win they were intended to chase -- without the
  visual-fidelity trade either would have required -- and did so most strongly at full
  zoom-out, precisely the regime C2 targeted. Frame time on the reference map is now
  5.27 ms at the Home pose. The remaining open risk this section used to name -- whether
  `FoliageBudget.PRIMITIVE_BUDGET` suits weaker hardware -- is resolved by the per-user
  `graphics/foliage_budget` setting rather than by further validation here (see "The
  foliage primitive budget" above): each player tunes their own value instead of the
  project needing one default to fit every machine.
- **Automatic mesh LOD.** Godot picks one LOD per MultiMesh node, not per instance, and
  orthographic screen coverage does not vary with distance.
- **Occlusion culling.** A `MultiMeshInstance3D` cannot be an occludee in the bake
  workflow, and all foliage here is MultiMesh.
- **PCF shadow filter tuning.** Measured at 0.6 ms. Not worth touching.
- **Shortening `directional_shadow_max_distance`.** Swept 100/50/30 twice, once before
  chunking and once after, and both sweeps found shadow-pass primitives byte-identical
  across all values tested -- 15,586,440 unchunked (pre-chunking build) and 4,421,617
  chunked (30 vs. 100, this session's re-test on the shipped chunk-10 build; frame time
  5.30 ms vs. 5.27 ms, within noise; shadow draw calls 264 in both cases). **Every caster
  really is already inside 30 units, and the lever does nothing. This is now verified
  twice.** An earlier version of this entry hypothesized that the first null result was an
  artifact of unchunked geometry -- one map-wide AABB per species intersecting every
  shadow cascade regardless of distance -- and that chunking would unblock the lever. That
  hypothesis was tested directly and is WRONG, not merely unconfirmed: chunking changed
  nothing about the distance lever's effect. What chunking DOES do -- cut shadow-pass
  primitives 33% (6,591,594 -> 4,421,617 at the Home pose, see "Spatial foliage chunking"
  above) -- is a separate mechanism, frustum culling of whole chunk AABBs out of the
  cascades, and must not be conflated with the distance knob; that reduction happens with
  `directional_shadow_max_distance` untouched. Caveat: the old 15,586,440 figure predates
  the foliage primitive budget (`utils/foliage/foliage_budget.gd`), which roughly halved foliage
  primitives in between, so it is NOT directly comparable to the 6,591,594 unchunked figure
  measured here. Recorded in `level_environment_manager.gd`.
- **`alpha_to_coverage` for the shadow pass.** Does not help (godotengine/godot#84242).
- **`visibility_range` to skip distant foliage.** Hidden instances stop casting
  directional shadows entirely (godotengine/godot#98993), which changes lighting.
- **A process-global shader parameter cannot gate per material.** Moving
  `occlusion_token_count` to a global shader parameter left `enable_occlusion` (default
  true) as the only per-material gate, and every grass material the manager never
  registers ran the fade loop unconditionally. Anything that used to rely on a
  per-material default of zero needs an explicit per-material opt-in; fixed in ec2e24e by
  defaulting `enable_occlusion` to false and having `OcclusionFadeManager` set it true on
  every material it converts or registers.

Grass no longer casts shadows (measured -16% of frame time): Godot runs the shadow
pass's `fragment()` with the same code as the color pass (godot-proposals#4443), and
the foliage shader's alpha-cutout `discard` disables early-Z for that draw, so dense
overlapping grass pays full fragment cost per covered sample. A base-dark/tip-light
albedo gradient in `WindFoliage.apply_material` replaces the contact darkening the real
shadow used to provide.

## Measuring on a real weak GPU

Every estimate above comes from an RTX 3080. A real capture on a weak machine beats all of them, and
takes one command, one job and one file. It runs from the source tree (an exported game holds none
of the tools), so it needs no build, only a copy.

What to copy to the borrowed machine (Windows; Linux works the same with its Godot binary):

1. The Godot 4.7.2 editor binary (`Godot_v4.7.2-stable_win64.exe`, the official build in
   `D:/Apps/Godot/`; a single file).
2. A tt-sim checkout at the commit to measure, with what a clone does not bring: the Git LFS
   content (`libraries/core`, `git lfs pull`), the `procgen/` submodule's files, and
   `native/bin/` and `native/tt_scatter.gdextension` (gitignored: copy them from the dev machine).
   Copying the `.godot/` folder as well skips the import; without it, run
   `Godot_v4.7.2-stable_win64.exe --headless --import --path <folder>` once (about 2 minutes).

Then, with games and other GPU work closed and a laptop on mains power:

```
Godot_v4.7.2-stable_win64.exe --path <folder> --windowed --resolution 1920x1080 --position 0,0 --gpu-profile --script res://tools/render_jobs/run.gd -- minspec_capture
```

It builds two maps (a new 100 ft temperate forest valley, seed 1234, and the same at 200 ft filled to
density 255), plays each and runs the in-run A/B of the GPU audit (`perfaudit_gpu.gd perf`, 5 rounds,
the first discarded) at home, at the eye view and at the 200 ft map's full zoom-out: the shipped
defaults against each Low lever and render scale, at 960x540 and 1920x1080 (2560x1440 at home too).
It quits by itself (94 s on the RTX 3080 and Ryzen 9 5900X; the timed parts are frame counts, so
expect 3 to 10 minutes on a weak machine) and deletes its `_minspec_` levels; an interrupted run
leaves them, and `-- minspec_cleanup` removes them.

Send back one file: `%APPDATA%/TTSim/render_jobs/minspec_capture/minspec_report.txt` (Linux:
`~/.local/share/TTSim/render_jobs/minspec_capture/`). Its head names the GPU, driver, API, CPU,
memory, OS and video memory in use; each table gives per configuration the world viewport's GPU ms
(median of the round medians, with their range), the root viewport, render CPU and wall ms, every
engine pass, and the drift of the base across each round. Compare it table by table with the RTX 3080
run of the same job (the f100 home, f200f full zoom-out and eye rows of "Minimum-spec estimate"
above; this job's 2026-11-10 bases: f100 home 2.49, f100 eye 3.95, f200f home 4.96 and f200f full
zoom-out 5.00 ms, within 4 % of the audit runs; rerun the job on the dev machine to
refresh them): the base's ratio is the machine's real slowdown at that view,
the 960x540 row against the 1920x1080 row splits the fixed from the per-pixel cost, and the levers'
deltas say which setting a weak GPU needs. A drift outside 0.95 to 1.05 means something else used the
GPU during the run. The window must fit the screen at 1920x1080: on a smaller screen the tables'
`world (w, h)` shows the size that was really drawn.

## 512 m Baseline (`3d449e2d`, Apple M1 Max Metal 4.0 `mobile` & `forward_plus`)

Authoritative `main` (`3d449e2d`) baseline for 512 m maps (`1,680 ft` = `336x336` cells = `512.06 m`,
`2,049x2,049` document samples, `4,097x4,097` native `TerraDerive` samples), captured with the
automated harness `tools/bench/perf_512m.gd` and its reporting module
`tools/bench/perf_512m_report.gd` (`tests/unit/test_perf_512m_harness.gd` validates CLI parsing,
spec geometry, quantile math, uint64 memory underflow guards, scene inventory separation, small-map
CPU smoke, and JSON schema).

### Machine, Scene & Procedure

- **Hardware / Engine**: Apple M1 Max (`Apple7`, 10-core CPU, 32-core GPU), macOS, Godot `4.7.2-stable`,
  native GDExtension `terra 56 erode stamp` (all 8 native classes fresh), base commit `3d449e2d`.
- **Renderers**: Metal 4.0 `mobile` (Forward Mobile) and Metal 4.0 `forward_plus` (Forward+), pinned
  `1920x1080` `world_viewport` (`stretch=false`, `scaling_3d_scale=1.0`), vsync off, `Engine.max_fps=0`.
- **Hygiene**: Full `AuthoringController.teardown()` + `AssetManager.clear_model_cache()` + static
  `GroundGrid`/`WaterGrid` texture release runs between Authoring and Play so Authoring VRAM/RAM never
  leaks into Play mode. Play waits for `GroundClipmap.of(terrain).is_settled()` (logged separately as
  `play_clipmap_settle_ms`) before sweeping viewpoints, and each viewpoint settles clipmap before
  measuring. `scene_inventory` is captured at `overview_320m` (`camera_size_m=320.0`).
- **Scene (`seed=1234`)**: `temperate_forest_summer_s1` Valley (`477,024` scatter rows across
  26 species; at `overview_320m`: `10,909` visible draw nodes / `99.20M` visible tris + `1,313`
  `SHADOWS_ONLY` nodes / `19.55M` shadow-only tris) + carved river + pond + 24 m village ROW street
  (`farming_hamlet` settlement + 4 cottages) + 6 dusk placed lights (`time_of_day=19.2`, activating
  `LightPoolField` `Mode.OUTDOOR`) + rain (`0.7`) and wind (`0.4`).
- **Metal 4.0 engine counter notes**:
  - Godot 4.7.2's Metal 4.0 backend reports `0.00 ms` from
    `RenderingServer.viewport_get_measured_render_time_gpu()` and `--gpu-profile` timestamps; frame
    cost is measured by unthrottled wall-clock `frame_ms` (median / p95) paired with
    `viewport_get_measured_render_time_cpu()`, render-info counters, and five in-run GPU ablations at
    `overview_320m`.
  - On Metal 4.0, `Performance.RENDER_TEXTURE_MEM_USED` can underflow its uint64 counter (~`1.84e19` B)
    when `GroundClipmap` frees idle bake strips (observed in Play at `150 m` / `320 m`). `safe_mem_mb()`
    guards values `< 0` or `> 1e14 B` to `-1.0` and sets `vram_counters_valid=false`; total
    `RENDER_VIDEO_MEM_USED` and `RENDER_BUFFER_MEM_USED` remain valid.

```
/Applications/Godot.app/Contents/MacOS/Godot --path . --windowed --resolution 1920x1080 --position 80,60 --rendering-method mobile --script res://tools/bench/perf_512m.gd -- --gpu-frames=20 --settle=8 --out=/tmp/perf0_512m_mobile.json
/Applications/Godot.app/Contents/MacOS/Godot --path . --windowed --resolution 1920x1080 --position 80,60 --rendering-method forward_plus --script res://tools/bench/perf_512m.gd -- --gpu-frames=20 --settle=8 --out=/tmp/perf0_512m_forward_plus.json
```

### 1. Map Creation & Open Breakdown (`336x336` cells = `512.06 m`)

| Phase / Metric | Metal `mobile` | Metal `forward_plus` | Notes |
|---|---:|---:|---|
| `doc_alloc_ms` (`MapDocument.create_flat`) | 1.58 ms | 1.20 ms | `2049x2049` sample grid |
| `starting_landform_ms` (`StartingLandform.apply`) | **39,026.2 ms** | **39,183.4 ms** | Dry-wash `paint_line()` O(samples x segs) in GDScript |
| `terra_derive_full_ms` (native `derive_full()`) | **5,123.6 ms** | **4,392.6 ms** | `4097x4097` derive grid; **1,350.2 MB** RAM (`terra_derive_memory_mb`) |
| `paint_starting_cover_ms` | **8,949.6 ms** | **8,941.6 ms** | Pure GDScript loop over 4.20M samples |
| `paint_sparse_ms` (`LandformPlacement`) | **3,137.9 ms** | **3,116.3 ms** | Pure GDScript loop over 4.20M samples |
| `new_map_ms` (`NewMap.create` full recipe) | **70,649.5 ms** | **69,879.8 ms** | Includes 2x native derive (`LandformGrowth`) + cover + sparse |
| `terrain_collision_build_ms` | 420.8 ms | 413.3 ms | 1,024 Jolt 64-quad `HeightMapShape3D` tiles |
| `ground_grid_build_ms` (`GroundGrid.attach`) | **1,807.5 ms** | **1,604.0 ms** | 1,024 tiles + 529.8 MB of 1,089-layer `Texture2DArray`s |
| `painter_surfaces_zones_ms` (`_rebuild_zone`) | **4,813.7 ms** | **4,706.2 ms** | `painter_zone_ms` 4,706–4,814 ms; `painter_paths_ms` 1.1–1.7 ms |
| `water_warm_ms` (scripts + `PainterWaterField`) | 301.5 ms | 327.8 ms | Scripts 11.0–18.3 ms; `water_field_build_ms` 283.9–303.2 ms |
| `open_sheet_ms` (`AuthoringController` sheet) | 106,983.7 ms | 113,269.9 ms | Worker `NewMapBuild` + palette/shader warm-up |
| `scatter_regen_ms` (477k rows, 26 species) | **209,407.8 ms** | **186,930.2 ms** | 2,704 10 m cells merged at `render_cell_factor=3` |
| `village_lights_rain_ms` | 9,512.5 ms | 11,987.0 ms | River + pond + 24 m hamlet + 4 cottages + 6 dusk lights + rain |
| **`total_open_ms` (Authoring open -> settled)** | **341,142.7 ms** | **326,882.0 ms** | **5.4–5.7 minutes** end-to-end |
| **`play_load_ms` (warm reload of `15.22 MB` `.ttmap`)** | **33,195.1 ms** | **30,267.9 ms** | `map.ttmap` v7 on disk: `15.22 MB` |
| **`play_clipmap_settle_ms` (`GroundClipmap` initial bake)** | **10,749.7 ms** | **9,498.1 ms** | Separate post-load bake time until `GroundClipmap.is_settled()` |

Native `TerraDerive.derive_full()` exact stage breakdown (`4097x4097`, top 8 of 21 stages; `mobile` / `forward_plus`):
`compose` **4,153.7 / 3,665.3 ms (81–83% of derive)**, `rules` 432.1 / 339.9 ms, `look` 107.2 / 79.8 ms,
`distance` 101.3 / 73.1 ms, `slope` 68.3 / 46.9 ms, `carve` 54.7 / 46.4 ms, `paint` 48.0 / 29.9 ms, `pads` 35.6 / 28.1 ms.

### 2. Live Authoring Edit Latencies (512 m Populated Map)

| Edit Benchmark | Metal `mobile` | Metal `forward_plus` | Notes |
|---|---:|---:|---|
| Held sculpt stroke (20 frames Raise) | mean **53.22**, med **68.59**, p95 **71.58**, worst **72.28** ms; settle **2,350.4 ms** (34 f) | mean **59.95**, med **68.77**, p95 **86.39**, worst **89.23** ms; settle **2,373.9 ms** (33 f) | Native held derive is only **3.29 ms**; rest is main-thread GDScript/follow overhead |
| Held paint stroke (15 frames surface) | first dab **50.52**, mean **10.45**, med **4.38**, worst **50.52** ms; end 23.6 ms; settle **1,409.3 ms** | first dab **60.00**, mean **8.16**, med **3.82**, worst **60.00** ms; end 22.6 ms; settle **1,330.5 ms** | First dab spikes 3.0–3.6x over 16.7 ms |
| Live river stroke (15 frames `TerraWaterLive`) | mean **1.13**, med **0.18**, worst **14.41** ms; flow upload **84.48 ms**; settle **16,759.3 ms** | mean **1.11**, med **0.19**, worst **13.94** ms; flow upload **78.63 ms**; settle **17,523.3 ms** | Uploads `16.02 MB` `water_flow_map` (`water_field_worker` ~13.7 ms) |
| Atmosphere / time-of-day scrub (5 ticks) | mean **421.37**, med **419.74**, worst **430.88 ms** | mean **423.79**, med **420.63**, worst **431.82 ms** | **2.4 FPS** while dragging Sun slider (`PainterSurfaces.paint()` re-walks all trees/marks/scatter) |
| `PainterOcclusion.rebuild()` (full / no-op) | full **168.44 ms** (collect 68.6, bake 85.9, upload 6.7, dabs 7.2); no-op inc **40.51 ms** | full **169.05 ms** (collect 69.1, bake 87.1, upload 6.7, dabs 6.0); no-op inc **40.25 ms** | `2,444` marks, `16,790` sites, `1024x1024` (`texel_m=0.516`, `8.0 MB` `occ_map`) |
| Obstacle prop move far from water (`PropMoveEditor`) | **10.77 ms** (move 4.00, commit 6.77 ms); `water_flow_refreshed=false` | **11.06 ms** (move 4.30, commit 6.77 ms); `water_flow_refreshed=false` | `AuthoredWater.drawn=false` skips `refresh_flow()`, but `commit()` copies full prop tables |

### 3. Live Windowed GPU & Memory Sweep (`1920x1080`, vsync off, Clean Teardown & Settled Clipmap)

#### Metal 4.0 `mobile` (Forward Mobile)

| Mode | Viewpoint | Wall med (p95) | Render CPU | Draw Calls (vis / sh) | Primitives (vis / sh) | VRAM (tex / buf) | Static RAM | Nodes |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Authoring | Table `18 m` | 49.90 (69.11) ms | 1.11 ms | 390 (246 / 0) | 14.90M (2.07M / 12.81M) | 2,339.8 MB (1,578 / 378) | 2,494 MB | 19,138 |
| Authoring | Tactical `60 m` | 65.70 (66.80) ms | 2.49 ms | 1,653 (1,089 / 420) | 35.90M (7.21M / 28.67M) | 2,382.1 MB (1,618 / 381) | 2,572 MB | 19,214 |
| Authoring | Wide `150 m` | 158.36 (161.40) ms | 7.07 ms | 6,576 (5,187 / 1,245) | 94.40M (49.74M / 44.65M) | 2,385.8 MB (1,618 / 383) | 2,540 MB | 19,221 |
| Authoring | Overview `320 m` | **227.78 (242.77) ms** | 22.50 ms | **13,798** (10,435 / 3,219) | **155.48M** (96.14M / 59.33M) | 2,389.3 MB (1,618 / 385) | 2,546 MB | 19,221 |
| Play | Table `18 m` | **36.02 (36.49) ms** | 1.17 ms | 257 (246 / 0) | 14.89M (2.07M / 12.81M) | 2,541.9 MB (606 / 399) | 2,377 MB | 21,826 |
| Play | Tactical `60 m` | 53.41 (54.22) ms | 2.34 ms | 1,520 (1,089 / 420) | 35.89M (7.21M / 28.67M) | 2,584.2 MB (116 / 402) | 2,380 MB | 21,902 |
| Play | Wide `150 m` | 138.08 (139.15) ms | 7.05 ms | 6,443 (5,187 / 1,245) | 94.39M (49.74M / 44.65M) | 2,577.6 MB (n/a\* / 403) | 2,362 MB | 17,805 |
| Play | Overview `320 m` | **202.85 (203.94) ms** | 14.07 ms | **13,665** (10,435 / 3,219) | **155.47M** (96.14M / 59.33M) | **2,545.6 MB** (n/a\* / 403) | 2,363 MB | 17,799 |

#### Metal 4.0 `forward_plus` (Forward+)

| Mode | Viewpoint | Wall med (p95) | Render CPU | Draw Calls (vis / sh) | Primitives (vis / sh) | VRAM (tex / buf) | Static RAM | Nodes |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Authoring | Table `18 m` | 58.22 (61.29) ms | 1.41 ms | 1,928 (298 / 1,486) | 14.90M (2.07M / 12.81M) | 2,610.5 MB (1,837 / 400) | 2,492 MB | 19,138 |
| Authoring | Tactical `60 m` | 69.20 (70.11) ms | 2.94 ms | 5,401 (1,489 / 3,768) | 35.90M (7.21M / 28.67M) | 2,652.8 MB (1,877 / 403) | 2,534 MB | 19,214 |
| Authoring | Wide `150 m` | 177.99 (179.39) ms | 10.41 ms | 15,948 (7,223 / 8,581) | 94.40M (49.74M / 44.65M) | 2,656.1 MB (1,877 / 405) | 2,539 MB | 19,221 |
| Authoring | Overview `320 m` | **264.99 (266.69) ms** | 20.49 ms | **27,633** (14,631 / 12,858) | **155.48M** (96.14M / 59.33M) | 2,658.8 MB (1,877 / 406) | 2,550 MB | 19,221 |
| Play | Table `18 m` | **46.61 (47.16) ms** | 1.28 ms | 1,795 (298 / 1,486) | 14.89M (2.07M / 12.81M) | 2,820.1 MB (721 / 422) | 2,381 MB | 21,826 |
| Play | Tactical `60 m` | 60.16 (60.81) ms | 2.58 ms | 5,268 (1,489 / 3,768) | 35.89M (7.21M / 28.67M) | 2,862.5 MB (232 / 424) | 2,383 MB | 21,902 |
| Play | Wide `150 m` | 162.39 (163.56) ms | 9.62 ms | 15,815 (7,223 / 8,581) | 94.39M (49.74M / 44.65M) | 2,845.8 MB (n/a\* / 420) | 2,365 MB | 17,805 |
| Play | Overview `320 m` | **257.42 (259.20) ms** | 20.37 ms | **27,500** (14,631 / 12,858) | **155.47M** (96.14M / 59.33M) | **2,813.8 MB** (n/a\* / 420) | 2,366 MB | 17,799 |

*\*`RENDER_TEXTURE_MEM_USED` underflowed uint64 on Metal 4.0 after `GroundClipmap` freed idle strips (`safe_mem_mb()` reported `-1.0`, `vram_counters_valid=false`). Clean Play `RENDER_VIDEO_MEM_USED` is `2.54–2.58 GB` (`mobile`) / `2.81–2.86 GB` (`forward_plus`), only `+156–204 MB` above Authoring — fitting inside a 3 GB card once Authoring is properly torn down.*

#### In-Run GPU Ablations at Overview `320 m` (Delta vs Full Overview)

| Ablation (hidden/disabled) | `mobile` Auth delta | `mobile` Play delta | `forward_plus` Auth delta | `forward_plus` Play delta | Draw Calls Saved (`mob` / `fp`) | Primitives Saved |
|---|---:|---:|---:|---:|---:|---:|
| `no_scatter` (all trees + grass + plants + dabs) | **-165.63 ms** | **-163.97 ms** | **-190.03 ms** | **-203.51 ms** | -7,911 / -11,334 | **-120.5M** |
| `no_grass_dabs` (`PainterGrassMarks` + `PainterDabs` + `PainterPlant`) | **-78.34 ms** | **-69.16 ms** | **-94.87 ms** | **-100.26 ms** | -6,328 / -8,704 | **-70.5M** |
| `no_trees` (`PainterTrees` + `PainterBush` + twins) | **-88.84 ms** | **-88.69 ms** | **-89.53 ms** | **-94.07 ms** | -1,583 / -2,630 | **-50.0M** |
| `no_shadows` (`DirectionalLight3D.shadow_enabled=false`) | **-61.79 ms** | **-55.08 ms** | **-51.49 ms** | **-49.59 ms** | -3,219 / **-12,858** | **-59.3M** |
| `no_weather` (`GPUParticles3D` rain hidden) | -9.80 ms\* | +0.22 ms | -0.26 ms | -0.50 ms | -5 / -44 | -0.10M |

*\*Authoring `mobile` `no_weather` reflects frame-rate variance on the last sample (`overview_320m` p95 was 242.8 ms); steady-state Play and `forward_plus` confirm rain draw cost is `< 0.5 ms`.*

#### Scene Geometry & Texture Inventory at `overview_320m` (`camera_size_m=320.0`)

`10,909` visible draw nodes (`99.20M` visible tris) + `1,313` `SHADOWS_ONLY` caster nodes (`19.55M` shadow-only tris):

- **Visible draw classes**: `mm:painter_grass_mark_nostencil:grass` (2,910 nodes, 223,627 inst, **59.04M tris**),
  `mm:painter_plant:grass` (2,682 nodes, 77,728 inst, **11.96M tris**),
  `mm:painter_tree_blockin` (323 live trunk/limb nodes, 38,378 inst, **9.82M tris**, `sh=0`),
  `painter_ground` (1,025 nodes, **8.52M tris**),
  `mm:painter_solid` (2,140 nodes / **all 2,140 shadow casters**, 9,269 inst, **3.97M tris**),
  `mm:painter_tree_blockin_fast` (321 un-impostored `PainterBush` nodes, 3,861 inst, **3.95M tris**),
  `painter_ground_dab` (1,022 nodes, **1.72M tris**),
  `painter_water` (23 nodes, 101k tris),
  `mm:painter_tree_stroke` (321 un-impostored `PainterBush` stroke nodes, 3,861 inst, 77k tris),
  `mm:painter_tree_impostor` (64 impostor nodes, **5,171 impostor instances**, 10k tris).
- **`SHADOWS_ONLY` caster classes**: `mm:painter_tree_blockin:shadows_only` (**644** crown shadow twin nodes,
  30,206 inst, **14.07M tris**), `painter_terrain_caster:shadows_only` (**669** tiles, **5.48M tris**).
- **Top GPU textures**: `GroundGrid` 1,089-layer `Texture2DArray`s total **529.8 MB** (`grid_h2` 280.8 MB,
  `wg_layers` 140.4 MB, `grid_shd` 36.2 MB, `grid_rf` 36.2 MB, `grid_zn` 18.1 MB, `grid_wd` 18.1 MB), plus
  `water_weights` 16.0 MB, `water_flow_map` 16.0 MB, `occ_map` 8.0 MB, and `fld_a/b/arr` 12.8 MB.

### 4. Top 10 Ranked 512 m Bottlenecks & Newly Discovered Surprises

1. **Overview `320 m` `PainterTrees` + `PainterBush` + Shadow Twins — `88.7–94.1 ms` / `50.0M` prims `[NEW SURPRISE]`**:
   Post-zoom inventory at `320 m` confirms P1b impostors *do* activate (`64` nodes, `5,171` instances, `10k` tris),
   yet the tree subsystem still costs `89–94 ms` from three distinct sources:
   (a) **`644` `mm:painter_tree_blockin:shadows_only` crown shadow twin nodes** (`30,206` inst, `14.07M` tris -> `36.6M` shadow prims across cascades),
   (b) **`323` live trunk/limb `mm:painter_tree_blockin` nodes** (`38,378` inst, `9.82M` tris): `TreeImpostor.update_zoom()` (`painter/trees/tree_impostor.gd:389-396`) turns `nodes[1].cast_shadow = OFF` at wide zoom but **never sets `nodes[1].visible = false`**, so 38k trunk/limb meshes still render in the visible pass behind every impostor, and
   (c) **`642` un-impostored `PainterBush` nodes** (`321` `_fast` + `321` `_stroke`, `7,722` inst, `4.03M` tris).
2. **Overview `320 m` `PainterGrassMarks` + `PainterDabs` + `PainterPlant` — `69.2–100.3 ms` / `70.5M` prims / `6,328–8,704` draws** *(PERF-1 target)*:
   6,614 ground-cover MultiMesh/dab nodes (`72.7M` visible tris at `320 m`) draw sub-pixel blades and stone dabs
   across the entire 512 m board at `150–320 m` overview zoom.
3. **Directional Shadow Cascade Fanout — `49.6–61.8 ms` / `59.3M` shadow prims / `12,858` shadow draws on `forward_plus`** *(PERF-5 target)*:
   `forward_plus` submits **4x** as many shadow draw calls as `mobile` (`12,858` vs `3,219`, and `1,486` vs `0`
   even at `table_18m`) because `2,140` `mm:painter_solid` rock/stump chunks + `644` tree shadow twins + `669`
   `painter_terrain_caster` tiles render into 4 shadow cascades.
4. **Non-Scatter 512 m Overview Floor — `38.9–75.0 ms` / `5,754–16,299` draws / `35.0M` prims `[NEW SURPRISE]`**:
   Even with ALL scatter, grass, dabs, and trees hidden (`no_scatter`), `overview_320m` still takes
   `38.9–62.2 ms` (`mobile`) / `53.9–75.0 ms` (`forward_plus`) due to `1,025` `painter_ground` GroundGrid tiles,
   `669` `painter_terrain_caster` tiles, and `2,140` shadow-casting `mm:painter_solid` chunks (still `11,219`
   shadow draws on `forward_plus`).
5. **Live Atmosphere / Time-of-Day Scrub — `421.4–423.8 ms` mean / `431.8 ms` worst (`2.4 FPS`) `[NEW SURPRISE]`**:
   Every sun-slider tick invokes `PainterSurfaces.paint()`, synchronously walking all 2,910 grass mark nodes,
   all tree/bush nodes, scatter nodes (`PainterPlantTone.mark_placed`), buildings, water, and `_bind_wet()` on
   the main thread (`58 ms` even on 100 ft maps; `421–424 ms` at 512 m).
6. **512 m Starting-Cover Scatter Regeneration — `186.9–209.4 s` (3.1–3.5 min) `[NEW SURPRISE]`**:
   Opening a new 512 m forest map spends ~60% of total open time (`326.9–341.1 s`) regenerating and landing
   `477,024` scatter rows across 2,704 10 m cells (Play reload of the saved `15.22 MB` `.ttmap` takes `30.3–33.2 s`
   plus `9.5–10.7 s` `play_clipmap_settle_ms`).
7. **Dead Pure-GDScript `StartingLandform.paint_line()` + Cover Loops — `51.1–51.2 s` of `new_map_ms` (`69.9–70.6 s`) `[NEW SURPRISE]`**:
   On dry-wash valley/gorge seeds (`seed=1234`), `StartingLandform.paint_line()` (`utils/starting_landform.gd:416`)
   runs an O(`4.20M samples x 175 segments`) pure-GDScript loop for **39.0–39.2 s**, whose result `LandformPrims`
   immediately overwrites via `TerraBridge.swap_surfaces()`. `NewMap.paint_starting_cover()` (`8.9 s`) and
   `LandformPlacement.paint_sparse()` (`3.1 s`) add another **12.1 s** of pure-GDScript 4.2M-sample loops, plus
   `TerraDerive.derive_full()` (`4.39–5.12 s`, 81–83% in `compose`, **1,350 MB** RAM, invoked twice by `LandformGrowth`).
8. **Held 512 m Sculpt Frame Overhead — `68.6–68.8 ms` med / `72.3–89.2 ms` worst (settle `2.35–2.37 s`) `[NEW SURPRISE]`**:
   Native `TerraDerive` held work takes only `3.29 ms`; the remaining `65–85 ms` per held frame comes from
   main-thread GDScript/update work around the held stroke, alongside `50.5–60.0 ms` first Paint dab and
   `4.71–4.81 s` `PainterSurfaces` whole-map zone rebuild.
9. **Play Initial `GroundClipmap` Bake (`9.5–10.7 s`) & Steady-State Table Cost (`36.0 / 46.6 ms`)**:
   Once settled, `GroundClipmap` cuts `table_18m` by `-13.9 ms` (`mobile`) / `-11.6 ms` (`forward_plus`)
   against Authoring (`49.9 / 58.2 ms`), and clean Play VRAM is `2.54–2.58 GB` (`mobile`) / `2.81–2.86 GB`
   (`forward_plus`) — but the initial post-load clipmap bake takes `9.5–10.7 s` across 512 m and table-view
   frame times remain 2.2–2.8x over the `16.7 ms` 60 FPS target (with `12.8M` shadow primitives even at `18 m`).
10. **Live River Settle (`16.8–17.5 s`), `16 MB` Flow Upload (`78.6–84.5 ms`) & `PainterOcclusion` (`168.4–169.0 ms` full / `40.3–40.5 ms` no-op)**:
    Live river strokes upload a full `16.02 MB` `water_flow_map` (`79–84 ms`) and take `16.8–17.5 s` to settle.
    `PainterOcclusion.rebuild()` costs `168–169 ms` full (`collect 68.6–69.1 ms`, `bake 85.9–87.1 ms`) and
    `40.3–40.5 ms` even on a no-op incremental pass.

## Cumulative Campaign Scorecard (`3d449e2d` Baseline -> `c03575d4` Post-Campaign)

Post-campaign 512 m scorecard on `origin/main` (`c03575d4`) after merging all 9 tracks of the
Large-Map Performance Campaign (`PERF-0` #54, `PERF-1` #52, `PERF-2` #58, `PERF-3A` #55, `PERF-3B`
#56, `PERF-4` #61, `PERF-5` #53, `PERF-6` #60, `PERF-7` #59, plus CI/parity fixes #57 & #62).

### Machine, Scene & Procedure

- **Hardware / Engine**: Identical Apple M1 Max (`Apple7`), macOS, Godot `4.7.2-stable`, fresh
  worktree GDExtension (`python3 tools/native_sync.py --build`, all 8 native classes passing
  `tests/unit/test_native_versions.gd`), commit `c03575d4`.
- **Exact Harness & Flags**: Same `tools/bench/perf_512m.gd` scene (`1,680 ft` = `336x336` cells =
  `512.06 m`, `temperate_forest_summer_s1` Valley `seed=1234`, `474,063` scatter rows across 26
  species + carved river + pond + 24 m `farming_hamlet` + 4 cottages + 6 dusk lights at `19.2 h` +
  rain `0.7` / wind `0.4`), pinned `1920x1080` `world_viewport`, vsync off, `Engine.max_fps=0`,
  `--gpu-frames=20 --settle=8` on both Metal 4.0 `mobile` and `forward_plus`.
- **Headline Result**: `overview_320m` dropped **12.6–14.0x** (`202.9–265.0 ms -> 15.88–20.66 ms`,
  reaching **61.5–63.0 FPS** on `mobile` and **48.4–49.0 FPS** on `forward_plus`), `wide_150m`
  dropped **8.1–10.1x** (`138.1–178.0 ms -> 15.62–20.36 ms`), end-to-end 512 m create/open dropped
  **5.8–7.2x** (`5.4–5.7 min -> 47–57 s`), Play steady-state VRAM dropped **`-525 to -615 MB`**
  (`1.94–2.01 GB` `mobile` / `2.21–2.29 GB` `forward_plus`), and Play Static RAM dropped
  **`-525 to -552 MB`** (`1.83–1.84 GB`).

```
/Applications/Godot.app/Contents/MacOS/Godot --path . --windowed --resolution 1920x1080 --position 80,60 --rendering-method mobile --script res://tools/bench/perf_512m.gd -- --gpu-frames=20 --settle=8 --out=/tmp/perf_final_mobile.json
/Applications/Godot.app/Contents/MacOS/Godot --path . --windowed --resolution 1920x1080 --position 80,60 --rendering-method forward_plus --script res://tools/bench/perf_512m.gd -- --gpu-frames=20 --settle=8 --out=/tmp/perf_final_fp.json
```

### 1. Authoring & Play GPU Sweep (`18 / 60 / 150 / 320 m`, `1920x1080`, vsync off)

#### Metal 4.0 `mobile` (Forward Mobile)

| Mode | Viewpoint | Wall med (p95): Base -> Post | Speedup | Render CPU | Draw Calls (Base -> Post) | Shadow Draws (Base -> Post) | Primitives (Base -> Post) |
|---|---|---:|---:|---:|---:|---:|---:|
| Authoring | Table `18 m` | 49.90 (69.11) -> **30.85 (31.81) ms** | 1.6x (-38.2%) | 1.11 -> 0.93 ms | 390 -> 390 (0.0%) | 0 -> 0 | 14.90M -> 14.43M (-3.2%) |
| Authoring | Tactical `60 m` | 65.70 (66.80) -> **49.85 (50.44) ms** | 1.3x (-24.1%) | 2.49 -> 1.52 ms | 1,653 -> 1,406 (-14.9%) | 420 -> 285 | 35.90M -> 34.49M (-3.9%) |
| Authoring | Wide `150 m` | 158.36 (161.40) -> **15.68 (15.92) ms** | **10.1x (-90.1%)** | 7.07 -> 0.71 ms | 6,576 -> 1,490 (-77.3%) | 1,245 -> 650 | 94.40M -> 9.41M (-90.0%) |
| Authoring | Overview `320 m` | 227.78 (242.77) -> **16.27 (16.38) ms** | **14.0x (-92.9%)** | 22.50 -> 0.81 ms | 13,798 -> 2,204 (-84.0%) | 3,219 -> 755 | 155.48M -> 2.24M (-98.6%) |
| Play | Table `18 m` | 36.02 (36.49) -> **31.93 (32.88) ms** | 1.1x (-11.3%) | 1.17 -> 0.91 ms | 257 -> 257 (0.0%) | 0 -> 0 | 14.89M -> 14.42M (-3.1%) |
| Play | Tactical `60 m` | 53.41 (54.22) -> **49.90 (50.78) ms** | 1.1x (-6.6%) | 2.34 -> 2.26 ms | 1,520 -> 1,273 (-16.2%) | 420 -> 285 | 35.89M -> 34.47M (-4.0%) |
| Play | Wide `150 m` | 138.08 (139.15) -> **15.62 (16.02) ms** | **8.8x (-88.7%)** | 7.05 -> 0.73 ms | 6,443 -> 1,357 (-78.9%) | 1,245 -> 650 | 94.39M -> 9.39M (-90.0%) |
| Play | Overview `320 m` | 202.85 (203.94) -> **15.88 (16.24) ms** | **12.8x (-92.2%)** | 14.07 -> 0.89 ms | 13,665 -> 2,071 (-84.8%) | 3,219 -> 755 | 155.47M -> 2.22M (-98.6%) |

#### Metal 4.0 `forward_plus` (Forward+)

| Mode | Viewpoint | Wall med (p95): Base -> Post | Speedup | Render CPU | Draw Calls (Base -> Post) | Shadow Draws (Base -> Post) | Primitives (Base -> Post) |
|---|---|---:|---:|---:|---:|---:|---:|
| Authoring | Table `18 m` | 58.22 (61.29) -> **42.82 (44.35) ms** | 1.4x (-26.5%) | 1.41 -> 1.05 ms | 1,928 -> 1,380 (-28.4%) | 1,486 -> 934 | 14.90M -> 14.43M (-3.2%) |
| Authoring | Tactical `60 m` | 69.20 (70.11) -> **56.62 (57.62) ms** | 1.2x (-18.2%) | 2.94 -> 2.11 ms | 5,401 -> 3,402 (-37.0%) | 3,768 -> 2,003 | 35.90M -> 34.49M (-3.9%) |
| Authoring | Wide `150 m` | 177.99 (179.39) -> **20.36 (20.86) ms** | **8.7x (-88.6%)** | 10.41 -> 0.79 ms | 15,948 -> 673 (-95.8%) | 8,581 -> 257 | 94.40M -> 9.41M (-90.0%) |
| Authoring | Overview `320 m` | 264.99 (266.69) -> **20.66 (21.33) ms** | **12.8x (-92.2%)** | 20.49 -> 0.77 ms | 27,633 -> **673 (-97.6%)** | 12,858 -> **145** | 155.48M -> 2.24M (-98.6%) |
| Play | Table `18 m` | 46.61 (47.16) -> **43.12 (45.00) ms** | 1.1x (-7.5%) | 1.28 -> 1.38 ms | 1,795 -> 1,244 (-30.7%) | 1,486 -> 929 | 14.89M -> 14.42M (-3.1%) |
| Play | Tactical `60 m` | 60.16 (60.81) -> **56.25 (56.86) ms** | 1.1x (-6.5%) | 2.58 -> 2.35 ms | 5,268 -> 3,269 (-37.9%) | 3,768 -> 2,003 | 35.89M -> 34.47M (-4.0%) |
| Play | Wide `150 m` | 162.39 (163.56) -> **20.10 (20.55) ms** | **8.1x (-87.6%)** | 9.62 -> 0.78 ms | 15,815 -> 540 (-96.6%) | 8,581 -> 257 | 94.39M -> 9.39M (-90.0%) |
| Play | Overview `320 m` | 257.42 (259.20) -> **20.39 (21.38) ms** | **12.6x (-92.1%)** | 20.37 -> 0.84 ms | 27,500 -> **540 (-98.0%)** | 12,858 -> **145** | 155.47M -> 2.22M (-98.6%) |

*Visible/shadow primitive split post-campaign (identical across renderers): `table_18m` `2.19M / 12.22–12.23M`, `tactical_60m` `7.19M / 27.28M`, `wide_150m` `1.87M / 7.52M`, `overview_320m` `1.96M / 0.26M`. Enabling `GroundClipmap` in Authoring (`PERF-2`) brought Authoring `table_18m` and `tactical_60m` into parity with Play (`30.85` vs `31.93 ms` `mobile`; `42.82` vs `43.12 ms` `forward_plus`).*

### 2. Steady-State Memory (VRAM & Static RAM) & Teardown Leak Check

| Renderer & Mode | Viewpoint | VRAM MB: Base -> Post (Delta) | Buffer MB: Base -> Post | Static RAM MB: Base -> Post (Delta) | Nodes: Base -> Post |
|---|---|---:|---:|---:|---:|
| `mobile` Authoring | `18 m` / `320 m` | 2,339.8 / 2,389.3 -> **1,970.7 / 2,060.8** (`-369 / -329 MB`) | 378 / 385 -> **185 / 193** | 2,494 / 2,546 -> **2,227 / 2,300** (`-267 / -246 MB`) | 19,138 / 19,221 -> **17,523 / 17,734** |
| `mobile` Play | `18 m` / `320 m` | 2,541.9 / 2,545.6 -> **1,936.9 / 2,010.9** (**`-605 / -535 MB`**) | 399 / 403 -> **185 / 190** | 2,377 / 2,363 -> **1,832 / 1,837** (**`-545 / -526 MB`**) | 21,826 / 17,799 -> **16,062 / 16,273** |
| `forward_plus` Authoring | `18 m` / `320 m` | 2,610.5 / 2,658.8 -> **2,276.4 / 2,346.0** (`-334 / -313 MB`) | 400 / 406 -> **219 / 224** | 2,492 / 2,550 -> **2,225 / 2,297** (`-267 / -253 MB`) | 19,138 / 19,221 -> **17,523 / 17,734** |
| `forward_plus` Play | `18 m` / `320 m` | 2,820.1 / 2,813.8 -> **2,205.4 / 2,289.3** (**`-615 / -525 MB`**) | 422 / 420 -> **211 / 222** | 2,381 / 2,366 -> **1,829 / 1,834** (**`-552 / -532 MB`**) | 21,826 / 17,799 -> **16,062 / 16,273** |

- **Peak Static RAM**: `2,795.5 MB` (`mobile`) / `2,788.0 MB` (`forward_plus`). Godot 4.7.2 Metal 4.0 `RENDER_TEXTURE_MEM_USED` still underflows uint64 in Play after `GroundClipmap` frees idle strips (`vram_counters_valid=false`), while `RENDER_VIDEO_MEM_USED` and `RENDER_BUFFER_MEM_USED` remain valid.
- **Teardown Leaks Check**:
  - **Authoring -> Play transition (`0` VRAM/RAM carry-over)**: Clean Play VRAM is **`-34 to -50 MB` (`mobile`) / `-57 to -71 MB` (`forward_plus`) lower** than Authoring (vs `+156 to +204 MB` above Authoring at `3d449e2d`), and Play Static RAM drops **`-463 MB`** (`2,300 -> 1,837 MB` `mobile`; `2,297 -> 1,834 MB` `forward_plus`). `PERF-4`'s `WaterGrid.reset_shared()`, `GroundGrid.reset_plant_wet()`, dropped CPU mirror arrays, and shared LOD meshes cut buffer VRAM in half (`~385–422 -> 185–224 MB`) and shrink `wg_layers` from `140.4 MB -> 8.25 MB` (Authoring sparse pool) / `0 MB` (Play).
  - **Process-exit sanitizer**: Both benchmark runs exited cleanly (`exit_code=0`, `0` schema errors, `0` harness run errors). At `--script` process exit, Godot prints `7` `Texture` RIDs and `2` `ObjectDB` (`RefCounted`) warnings from process-wide GDScript `static var` caches not enumerated in `tools/bench/perf_512m.gd`'s `_shutdown_caches()` (constant across map sizes: a `50 ft` run prints the same `7` `Texture` RIDs and `1` `RefCounted`, confirming `0` per-map or per-tile teardown leaks).

### 3. Map Creation & Open Breakdown (`336x336` cells = `512.06 m`)

| Phase / Metric | `mobile`: Base -> Post | Speedup | `forward_plus`: Base -> Post | Speedup | Primary Track(s) |
|---|---:|---:|---:|---:|---|
| `doc_alloc_ms` | 1.6 -> 1.3 ms | 1.2x | 1.2 -> 1.2 ms | 1.0x | — |
| `starting_landform_ms` | 39,026.2 -> **93.6 ms** | **417.2x** | 39,183.4 -> **93.2 ms** | **420.5x** | `PERF-3A` (skip dead `paint_line` + C++17) |
| `paint_starting_cover_ms` | 8,949.6 -> **67.3 ms** | **133.1x** | 8,941.6 -> **67.4 ms** | **132.7x** | `PERF-3A` (`terra_open_core` C++17) |
| `paint_sparse_ms` | 3,137.9 -> **33.4 ms** | **94.0x** | 3,116.3 -> **33.5 ms** | **93.1x** | `PERF-3A` (`terra_open_core` C++17) |
| `terra_derive_full_ms` (`1,350.2 MB` RAM) | 5,123.6 -> 4,147.2 ms | 1.2x | 4,392.6 -> 3,920.7 ms | 1.1x | `compose` still `3,230–3,238 ms` (78–83%) |
| **`new_map_ms` (`NewMap.create`)** | 70,649.5 -> **4,443.0 ms** | **15.9x** | 69,879.8 -> **4,586.6 ms** | **15.2x** | `PERF-3A` (single-derive handoff + C++17) |
| `terrain_collision_build_ms` | 420.8 -> 409.5 ms | 1.0x | 413.3 -> 407.6 ms | 1.0x | 1,024 Jolt `HeightMapShape3D` tiles |
| **`ground_grid_build_ms`** | 1,807.5 -> **263.6 ms** | **6.9x** | 1,604.0 -> **210.8 ms** | **7.6x** | `PERF-4` (shared stitched LOD meshes) |
| **`painter_surfaces_zones_ms`** | 4,813.7 -> **94.5 ms** | **50.9x** | 4,706.2 -> **76.2 ms** | **61.7x** | `PERF-3A` (C++17 `GroundZoneMaps`) |
| `water_warm_ms` | 301.5 -> 221.0 ms | 1.4x | 327.8 -> 196.6 ms | 1.7x | `PERF-3B` (field `178–203 ms`, tex `1.1–1.7 ms`) |
| `open_sheet_ms` | 106,983.7 -> **26,349.6 ms** | **4.1x** | 113,269.9 -> **31,938.9 ms** | **3.5x** | `PERF-3A` / `PERF-4` / `PERF-7` |
| **`scatter_regen_ms`** (`474k` rows, 26 sp) | 209,407.8 -> **10,470.6 ms** | **20.0x** | 186,930.2 -> **12,234.7 ms** | **15.3x** | `PERF-7` + #62 (2x2 parity multi-cell + parallel) |
| `village_lights_rain_ms` | 9,512.5 -> 7,531.4 ms | 1.3x | 11,987.0 -> 9,866.5 ms | 1.2x | River + pond + hamlet + 4 cottages + 6 lights |
| **`total_open_ms` (end-to-end)** | 341,142.7 -> **47,113.6 ms** | **7.2x** | 326,882.0 -> **56,637.5 ms** | **5.8x** | **5.4–5.7 min -> 47–57 s** |
| **`play_load_ms`** (`15.22 MB` `.ttmap`) | 33,195.1 -> **16,972.0 ms** | **2.0x** | 30,267.9 -> **17,277.2 ms** | **1.8x** | `PERF-3A` / `PERF-4` / `PERF-7` (`ttmapcodec 2`) |
| **`play_clipmap_settle_ms`** | 10,749.7 -> **5,197.7 ms** | **2.1x** | 9,498.1 -> **5,376.2 ms** | **1.8x** | `PERF-2` (pooled strips + worker steepness) |

### 4. Live Authoring Edit Latencies (512 m Populated Map)

| Edit Benchmark | `mobile`: Base -> Post | `forward_plus`: Base -> Post | Key Delta & Notes |
|---|---:|---:|---|
| **`held_sculpt`** (20 f Raise) | med 68.59 -> **9.63 ms** (mean 53.22 -> 18.45, p95 71.58 -> 67.50, worst 72.28 -> 74.73); settle 2,350 -> **1,240 ms** (24 f) | med 68.77 -> **9.38 ms** (mean 59.95 -> 9.91, p95 86.39 -> **15.96**, worst 89.23 -> **21.19**); settle 2,374 -> **1,328 ms** (21 f) | Median **7.1–7.3x faster** (`< 16.7 ms`, native held derive `4.75–4.93 ms`); `mobile` had 1–2 background-landing tail spikes |
| `paint_stroke` (15 f surface) | first 50.52 -> **11.36 ms**, med 4.38 -> 4.46, end 23.6 -> 17.7, settle 1,409 -> **308 ms** | first 60.00 -> **13.42 ms**, med 3.82 -> 4.74, end 22.6 -> 22.4, settle 1,331 -> **329 ms** | First dab **4.4–4.5x faster** (`< 16.7 ms`); settle **4.0–4.6x faster** |
| **`water_stroke`** (live river) | med 0.18 -> 0.19, worst 14.41 -> 20.39; **`flow_upload`** 84.48 -> **57.71 ms**; **`water_settle`** 16,759 -> **5,799 ms** | med 0.19 -> 0.18, worst 13.94 -> 22.90; **`flow_upload`** 78.63 -> **59.29 ms**; **`water_settle`** 17,523 -> **5,917 ms** | `PERF-3B`: settle **2.9–3.0x faster**; `flow_upload` `-25% to -32%` (`water_field_worker` `12.8–17.3 ms`) |
| **`atmosphere_scrub`** (5 ticks) | mean 421.37 -> **22.59**, med 419.74 -> **22.64**, worst 430.88 -> **23.22 ms** | mean 423.79 -> **22.71**, med 420.63 -> **22.80**, worst 431.82 -> **23.53 ms** | `PERF-2`: **18.5x faster** (`2.4 -> ~44 FPS`) |
| **`painter_occlusion`** (full / no-op) | full 168.44 -> **0.085 ms\***; **no-op 40.51 -> 0.031 ms** | full 169.05 -> **70.16 ms** (collect 58.15, bake+dabs 10.45 [dabs 5.09, 289 dirty texels], up 1.19); **no-op 40.25 -> 0.080 ms** | `PERF-3B`: no-op **503–1,307x faster**; standalone `1024x1024` C++17 `occlusion_core` sync bake `85.9–87.1 -> 9.2–9.3 ms` (`0.60 ms` async main stall) |
| `prop_move_far_from_water` | 10.77 -> **8.37 ms** (move 1.09, commit 7.29, settle 0.03 ms); `flow_ref=false` | 11.06 -> **9.34 ms** (move 2.67, commit 6.68, settle 0.02 ms); `flow_ref=false` | `PERF-3B`: proximity-gated off-river (`touches_river`), settle eliminated |

*\*`_bench_occlusion()` in `tools/bench/perf_512m.gd` clears `_marks` and `_held` (from `PERF-0`), not `PERF-3B`'s `_last_sig` revision signature. On `mobile`, the prior debounced `rebuild_async()` had already settled so the first `rebuild()` hit the `< 0.1 ms` revision fast path; on `forward_plus`, a dirty contributor triggered collection + dirty C++17 bake (`70.16 ms`, where reported `bake_ms` `10.45 ms` includes `dabs_ms` `5.09 ms` plus `289` dirty texels), followed by `0.080 ms` on the no-op pass. Standalone cold `1024x1024` C++17 sync bake is `9.2–9.3 ms` (`9.18–9.28 ms` in `docs/GPU_COMPUTE_SPIKE.md`).*

### 5. Post-Campaign Ablations & Scene Inventory at `overview_320m`

#### In-Run GPU Ablations at `overview_320m` (Delta vs Full Overview: Base -> Post)

| Ablation (hidden/disabled) | `mobile` Auth delta | `mobile` Play delta | `forward_plus` Auth delta | `forward_plus` Play delta | Post Draws / Prims Saved (`mob` / `fp`) |
|---|---:|---:|---:|---:|---:|
| `no_scatter` | -165.63 -> **-1.46 ms** | -163.97 -> **-1.74 ms** | -190.03 -> **-0.44 ms** | -203.51 -> **-0.56 ms** | -128 / -128 dc; -0.02M prims |
| `no_grass_dabs` | -78.34 -> **-0.05 ms** | -69.16 -> **-0.29 ms** | -94.87 -> **-0.02 ms** | -100.26 -> **-0.24 ms** | 0 / 0 dc; 0.00M prims (`100%` culled by `PERF-1`) |
| `no_trees` | -88.84 -> **-1.55 ms** | -88.69 -> **-1.84 ms** | -89.53 -> **-0.58 ms** | -94.07 -> **-0.32 ms** | -128 / -128 dc; -0.02M prims (impostors only) |
| `no_shadows` | -61.79 -> **-1.21 ms** | -55.08 -> **-1.43 ms** | -51.49 -> **-1.40 ms** | -49.59 -> **-1.30 ms** | -755 / -145 dc; -0.26M prims |
| `no_weather` | -9.80 -> **-0.43 ms** | +0.22 -> **-0.22 ms** | -0.26 -> **-0.14 ms** | -0.50 -> **+0.15 ms** | -5 / -2 dc; -0.04M prims |

#### Scene Geometry & Texture Inventory at `overview_320m` (Geometry Identical Authoring & Play)

- **Totals**: `10,909` visible draw nodes (`99.20M` tris) -> **`1,393` nodes (`1.95M` tris, `-98.0%`)**;
  `1,313` `SHADOWS_ONLY` nodes (`19.55M` tris) -> **`733` nodes (`0.226M` tris, `-98.8%`)**.
- **Visible draw classes**:
  - `mm:painter_solid`: `2,140` nodes (`2,140` shadow casters, `3.97M` tris) -> **`97` macro-chunked boulder nodes (`0` shadow casters, `1,308` inst, `1.452M` tris)** (`PERF-7`).
  - `painter_ground_clip_fast` + `painter_ground`: `1,025` tiles (`8.52M` tris) -> **`1,023` LOD clip tiles (`0.229M` tris) + `1` skirt (`0.131M` tris) = `0.360M` tris (`-95.8%`)** (`PERF-4` + `PERF-2`).
  - `painter_water`: `23` nodes (`0.101M` tris, unchanged).
  - `mm:painter_tree_impostor`: `64` nodes (`5,171` inst, `10k` tris) -> **`128` nodes (`9,032` tree + bush impostor instances, `0.018M` tris)**; live `PainterTrees` nodes (`323` / `9.82M` tris) -> **`0`**, live `PainterBush` nodes (`642` / `4.03M` tris) -> **`0`** (`PERF-7`).
  - `mm:painter_grass_mark_nostencil` (`2,910` / `59.04M`), `mm:painter_plant` (`2,682` / `11.96M`), `painter_ground_dab` (`1,022` / `1.72M`) -> **`0` visible at `320 m`** (`PERF-1`).
- **`SHADOWS_ONLY` caster classes**:
  - `painter_terrain_caster:shadows_only`: `669` tiles, `5.48M` -> **`0.184M` tris (`-96.6%`)** (`PERF-4`).
  - Tree crown shadow casters: `644` heavy twins (`14.07M` tris) -> **`64` `mm:std:shadows_only` 8-triangle octahedron proxy cells (`5,171` inst, `0.041M` tris, `-99.7%`)** (`PERF-7`).
- **Top GPU textures**: `GroundGrid` `Texture2DArray`s `389.4 MB` in Authoring (`grid_h2` `280.8`, `grid_rf` `36.2`, `grid_shd` `36.2`, `grid_zn` `18.1`, `grid_wd` `18.1`; Play unbinds `grid_wd` -> `371.3 MB`), `GroundClipmap` 6 active strips `96.0 MB` (`clip_a4..6` + `clip_b4..6` @ `16 MB`), `impostor_atlas_a/b` `64.0 MB` (8 layers each), `water_weights` `16.0 MB`, and `wg_layers` **`8.25 MB`** (64-layer sparse Authoring pool, down from `140.4 MB`; `0 MB` in Play).

### 6. Remaining Bottlenecks (`> 3 ms`) & Next-Wave Targets

Every item below exceeds `3 ms` on the post-campaign `c03575d4` 512 m Metal 4.0 run:

1. **Table & Tactical Zoom GPU Cost (`tactical_60m`: `49.9 ms` `mobile` / `56.3–56.6 ms` `forward_plus`; `table_18m`: `30.9–31.9 ms` `mobile` / `42.8–43.1 ms` `forward_plus`) — `[NEW #1 GPU BOTTLENECK]`**:
   Overview optimizations inverted the zoom curve: `wide_150m` (`15.6–20.4 ms`) and `overview_320m`
   (`15.9–20.7 ms`) are now **2.5–3.2x faster** than `tactical_60m` and **1.9–2.1x faster** than
   `table_18m`. Because `PERF-1`/`PERF-5`/`PERF-7` thresholds engage at `>= 65–140 m` to keep
   tabletop `18–60 m` untouched, `table_18m` still submits **`12.22M` shadow primitives** for only
   `2.19M` visible primitives (`5.6:1`; `929–934` shadow draws on `forward_plus`), and `tactical_60m`
   submits **`27.28M` shadow primitives** (`34.49M` total; `2,003` shadow draws on `forward_plus`)
   across 4 blended PSSM cascades. Cutting mid-zoom shadow-caster reach/LOD (earlier crown proxy
   swap in far cascades, tighter directional shadow frustum at `18–60 m`) is the #1 GPU lever to
   bring tabletop play toward `16.7 ms`.
2. **Overview/Wide Fixed Pixel & Tile Floor (`14.1–14.8 ms` `mobile` / `19.8–20.2 ms` `forward_plus`)**:
   Every `overview_320m` ablation now saves `< 1.9 ms`, and cutting primitives 4.2x (`wide_150m`
   `9.41M` -> `overview_320m` `2.24M`) saves `0 ms` (`15.68 -> 16.27 ms` `mobile`; `20.36 -> 20.66 ms`
   `forward_plus`). `mobile` already hits **60+ FPS (`15.88–16.27 ms`)**, while `forward_plus` sits
   `~4.4 ms` higher (`20.39–20.66 ms`) despite batching down to `540–673` draws (vs `2,071–2,204` on
   `mobile`), pointing to full-screen 1080p Forward+ prepass / SSAO / screen-space fill + `1,023`
   `painter_ground_clip_fast` tile objects (unbatched draws on `mobile`, instanced/batched on
   `forward_plus`) as the floor.
3. **512 m Create/Open (`47.1–56.6 s`) & Play Reload (`17.0–17.3 s` + `5.2–5.4 s` clipmap settle)**:
   - `open_sheet_ms` (`26.3–31.9 s`): worker `NewMapBuild` + palette/shader/impostor atlas bake.
   - `scatter_regen_ms` (`10.5–12.2 s`): `474,063` rows across 26 species (down 15–20x, still the
     #2 open component).
   - `TerraDerive.derive_full()` (`3.92–4.15 s`, `1,350.2 MB` RAM): native `compose` alone remains
     **`3.23–3.24 s` (`78–83%` of derive)** and is the next C++17 parallelization/tiling target.
   - `play_load_ms` (`17.0–17.3 s`) + `play_clipmap_settle_ms` (`5.2–5.4 s`): tree/scatter buffer
     rebuild and initial 6-level clipmap strip bakes.
4. **Live River Flow Upload (`57.7–59.3 ms`), River Settle (`5.80–5.92 s`) & Live River p95 (`20.4–22.9 ms`)**:
   Largest remaining authoring release hitch despite `PERF-3B`'s 3x settle win.
5. **`PainterOcclusion` Cold `collect_ms` (`58.1 ms`) & `PERF-6` `occ_map` Main-RD GPU Compute (`> 3 ms` sync bake)**:
   `PERF-3B` cut no-op rebuilds to `0.03–0.08 ms` and async main-thread bake stall to `0.60 ms`,
   leaving cold scene collection (`58.1 ms`) and standalone `1024x1024` sync C++17 bake (`9.2–9.3 ms`;
   `30.9–32.7 ms` with `33–36 ms` p95 upload hitch at `2048x2048`) as the remaining cost. `PERF-6`
   (`docs/GPU_COMPUTE_SPIKE.md`) validated **Main-RD `Texture2DRD` GPU compute for `occ_map` as GO**
   (`0.146 ms` at `1024`, `0.264 ms` at `2048`, `0.014–0.032 ms` main stall, `-24 to -96 MB` CPU
   RAM; `SHD` deferred, `form_map`/`light_pool_tex` hard NO-GO) — best landed alongside incremental
   contributor collection and upgrading 512 m `occ_map` to `2048x2048` (`0.25 m`).
6. **Remaining Authoring Edit Hitches (`> 3 ms`)**:
   - **Atmosphere scrub**: `22.6–22.8 ms` med / `23.5 ms` worst (`~6 ms` over 60 FPS; down 18.5x).
   - **Held sculpt**: `9.4–9.6 ms` med (native held derive `4.75–4.93 ms`: `water_solve` `1.9–2.0 ms`,
     `rules` `1.0 ms`), `1.24–1.33 s` settle, with `67.5 / 74.7 ms` background-landing tail spikes
     observed on `mobile` (`16.0 / 21.2 ms` on `forward_plus`).
   - **Held paint stroke**: `4.5–4.7 ms` med, `11.4–13.4 ms` first dab, `17.7–22.4 ms` `end_stroke_ms`,
     `308–329 ms` settle.
   - **Obstacle prop move**: `8.4–9.3 ms` total (`commit_ms` `6.7–7.3 ms` prop-table copy).

## Wave P4 Grand Finale Scorecard (`3d449e2d` -> `c03575d4` -> `3f4c7c66`)

Final 512 m Metal 4.0 scorecard on `origin/main` (`3f4c7c66`) after merging all three Wave P4
tracks on top of Wave P1–P3 (`c03575d4`): **`PERF-8`** (`b644a117` #66 — tactical/tabletop shadow
diet), **`PERF-9`** (`14bcef57` #67 — Main-RD GPU `occ_map` compute, dirty-cell collect,
incremental `water_level`, fast atmosphere scrub), and **`PERF-10`** (`3f4c7c66` #68 — bit-exact
C++17 `compose`/`rules` acceleration & lean `open_sheet`/`play_load`).

### Machine, Scene & Procedure

- **Hardware / Engine**: Identical Apple M1 Max (`Apple7`), macOS, Godot `4.7.2-stable`, fresh
  worktree GDExtension (`python3 tools/native_sync.py --build`, `sha256=5e8aa8b713de`, all 8 native
  classes passing `tests/unit/test_native_versions.gd`), commit `3f4c7c66`.
- **Exact Harness & Flags**: Unchanged `tools/bench/perf_512m.gd` scene (`1,680 ft` = `336x336`
  cells = `512.06 m`, `temperate_forest_summer_s1` Valley `seed=1234`, `474,063` scatter rows
  across 26 species + river + pond + 24 m hamlet + 4 cottages + 6 dusk lights at `19.2 h` + rain
  `0.7` / wind `0.4`), pinned `1920x1080` `world_viewport`, vsync off, `Engine.max_fps=0`,
  `--gpu-frames=20 --settle=8` on both Metal 4.0 `mobile` and `forward_plus` (warm shader cache per
  renderer; see `open_sheet_ms` footnote for renderer-switch warm-up cost).
- **Grand Finale Headlines (`3d449e2d` -> `3f4c7c66`)**:
  - **Inverted zoom curve eliminated**: on `mobile`, every zoom level from `18 m` to `320 m` now
    runs at **`53.5–68.3 FPS`** (`table_18m` `16.92 / 16.54 ms`, `tactical_60m` `18.70 / 18.62 ms`,
    `wide_150m` `14.67 / 14.64 ms`, `overview_320m` `16.15 / 15.73 ms`); on `forward_plus`,
    `tactical_60m` dropped **2.4–2.7x** (`69.2 / 60.2 -> 25.7 / 25.4 ms`) and `table_18m` dropped
    **1.6–2.2x** (`58.2 / 46.6 -> 26.7 / 29.0 ms`).
  - **Create / Open**: `total_open_ms` dropped **14.4–15.6x** (`5.4–5.7 min -> 21.9–22.6 s` warm),
    `new_map_ms` **52.0–56.8x** (`69.9–70.6 s -> 1.24–1.34 s`), `terra_derive_full_ms` **6.0–6.8x**
    (`4.39–5.12 s -> 734–751 ms`; `compose` `9.6–10.9x` to `381 ms`), and `play_load_ms` **3.0–3.1x**
    (`30.3–33.2 s -> 10.2–10.7 s`).
  - **Live Edits**: `atmosphere_scrub` **57.2–58.6x** (`420 -> 7.16–7.35 ms`, `136–140 FPS`),
    `flow_upload_ms` **132–145x** (`78.6–84.5 -> 0.58–0.59 ms`), `held_sculpt` **7.2x** median
    (`68.6–68.8 -> 9.47–9.59 ms`, **p95 `14.3–15.2 ms`**, zero `> 17 ms` spikes), and
    `painter_occlusion` Main-RD GPU compute bake **`0.012–0.053 ms`** (`upload` `0.08–0.09 ms`,
    no-op `0.065–0.067 ms`).
  - **Memory**: Play VRAM **`1,950–2,024 MB`** (`mobile`, `-522 to -592 MB`) / **`2,212–2,296 MB`**
    (`forward_plus`, `-518 to -609 MB`); Play Static RAM **`1,784–1,790 MB`** (`mobile`,
    `-573 to -593 MB`) / **`1,819–1,825 MB`** (`forward_plus`, `-541 to -562 MB`).

```
/Applications/Godot.app/Contents/MacOS/Godot --path . --windowed --resolution 1920x1080 --position 80,60 --rendering-method mobile --script res://tools/bench/perf_512m.gd -- --gpu-frames=20 --settle=8 --out=/tmp/perf_p4_final_mobile.json
/Applications/Godot.app/Contents/MacOS/Godot --path . --windowed --resolution 1920x1080 --position 80,60 --rendering-method forward_plus --script res://tools/bench/perf_512m.gd -- --gpu-frames=20 --settle=8 --out=/tmp/perf_p4_final_fp.json
```

### 1. Authoring & Play GPU Sweep (`18 / 60 / 150 / 320 m`, `1920x1080`, vsync off)

#### Metal 4.0 `mobile` (Forward Mobile)

| Mode | Viewpoint | Wall med ms: Base -> P1–P3 -> **P1–P4** (p95) | Post FPS | Total Speedup | Draws (Base -> Post) | Shadow Draws (Base -> Post)\* | Shadow Prims (Base -> Post) |
|---|---|---:|---:|---:|---:|---:|---:|
| Authoring | Table `18 m` | 49.90 -> 30.85 -> **16.92** (17.14) | **59.1** | **2.9x (-66.1%)** | 390 -> 762 | 0\* -> 372 | 12.81M -> **1.89M (-85.2%)** |
| Authoring | Tactical `60 m` | 65.70 -> 49.85 -> **18.70** (18.91) | **53.5** | **3.5x (-71.5%)** | 1,653 -> 1,572 | 420 -> 451 | 28.67M -> **2.48M (-91.4%)** |
| Authoring | Wide `150 m` | 158.36 -> 15.68 -> **14.67** (15.30) | **68.2** | **10.8x (-90.7%)** | 6,576 -> 1,490 | 1,245 -> 650 | 44.65M -> **2.96M (-93.4%)** |
| Authoring | Overview `320 m` | 227.78 -> 16.27 -> **16.15** (16.55) | **61.9** | **14.1x (-92.9%)** | 13,798 -> 2,204 | 3,219 -> 755 | 59.33M -> **0.26M (-99.6%)** |
| Play | Table `18 m` | 36.02 -> 31.93 -> **16.54** (16.82) | **60.5** | **2.2x (-54.1%)** | 257 -> 629 | 0\* -> 372 | 12.81M -> **1.90M (-85.2%)** |
| Play | Tactical `60 m` | 53.41 -> 49.90 -> **18.62** (18.95) | **53.7** | **2.9x (-65.1%)** | 1,520 -> 1,439 | 420 -> 451 | 28.67M -> **2.48M (-91.4%)** |
| Play | Wide `150 m` | 138.08 -> 15.62 -> **14.64** (14.96) | **68.3** | **9.4x (-89.4%)** | 6,443 -> 1,357 | 1,245 -> 650 | 44.65M -> **2.96M (-93.4%)** |
| Play | Overview `320 m` | 202.85 -> 15.88 -> **15.73** (16.11) | **63.6** | **12.9x (-92.2%)** | 13,665 -> 2,071 | 3,219 -> 755 | 59.33M -> **0.26M (-99.6%)** |

#### Metal 4.0 `forward_plus` (Forward+)

| Mode | Viewpoint | Wall med ms: Base -> P1–P3 -> **P1–P4** (p95) | Post FPS | Total Speedup | Draws (Base -> Post) | Shadow Draws (Base -> Post) | Shadow Prims (Base -> Post) |
|---|---|---:|---:|---:|---:|---:|---:|
| Authoring | Table `18 m` | 58.22 -> 42.82 -> **26.68** (27.13) | **37.5** | **2.2x (-54.2%)** | 1,928 -> **863** | 1,486 -> **417** | 12.81M -> **1.89M (-85.2%)** |
| Authoring | Tactical `60 m` | 69.20 -> 56.62 -> **25.67** (26.20) | **38.9** | **2.7x (-62.9%)** | 5,401 -> **1,694** | 3,768 -> **295** | 28.67M -> **2.48M (-91.4%)** |
| Authoring | Wide `150 m` | 177.99 -> 20.36 -> **19.32** (19.69) | **51.8** | **9.2x (-89.1%)** | 15,948 -> **673** | 8,581 -> **257** | 44.65M -> **2.96M (-93.4%)** |
| Authoring | Overview `320 m` | 264.99 -> 20.66 -> **20.83** (21.82) | **48.0** | **12.7x (-92.1%)** | 27,633 -> **673** | 12,858 -> **145** | 59.33M -> **0.26M (-99.6%)** |
| Play | Table `18 m` | 46.61 -> 43.12 -> **29.03** (29.84) | **34.4** | **1.6x (-37.7%)** | 1,795 -> **731** | 1,486 -> **416** | 12.81M -> **1.90M (-85.2%)** |
| Play | Tactical `60 m` | 60.16 -> 56.25 -> **25.43** (26.02) | **39.3** | **2.4x (-57.7%)** | 5,268 -> **1,561** | 3,768 -> **295** | 28.67M -> **2.48M (-91.4%)** |
| Play | Wide `150 m` | 162.39 -> 20.10 -> **19.18** (19.87) | **52.1** | **8.5x (-88.2%)** | 15,815 -> **540** | 8,581 -> **257** | 44.65M -> **2.96M (-93.4%)** |
| Play | Overview `320 m` | 257.42 -> 20.39 -> **20.63** (21.98) | **48.5** | **12.5x (-92.0%)** | 27,500 -> **540** | 12,858 -> **145** | 59.33M -> **0.26M (-99.6%)** |

*\*On Forward Mobile, Godot's `VIEWPORT_RENDER_INFO_TYPE_SHADOW` draw-call counter reported `0` at `18 m` under 4-split PSSM (`3d449e2d` and `c03575d4`); switching to `PERF-8`'s single-cascade `SHADOW_ORTHOGONAL` reports the real `372` orthogonal shadow draws while cutting `18 m` shadow primitives by `-85.2%` (`12.81M -> 1.89–1.90M`). Total primitives post-P4 (identical across renderers): `table_18m` `4.10M / 4.09M` (`2.19M` vis), `tactical_60m` `9.68M / 9.67M` (`7.19M` vis), `wide_150m` `4.85M / 4.84M` (`1.87M` vis), `overview_320m` `2.24M / 2.22M` (`1.96M` vis). Render CPU stays `0.62–1.12 ms` (`mobile`) / `0.72–1.46 ms` (`forward_plus`).*

### 2. Steady-State Memory (VRAM & Static RAM) & Teardown Hygiene

| Renderer & Mode | Viewpoint | VRAM MB: Base -> P1–P3 -> **P1–P4** (Total Delta) | Buffer MB: Base -> Post | Static RAM MB: Base -> **P1–P4** (Total Delta) | Nodes: Base -> Post |
|---|---|---:|---:|---:|---:|
| `mobile` Authoring | `18 m` / `320 m` | 2,339.8 / 2,389.3 -> 1,970.7 / 2,060.8 -> **1,978.1 / 2,047.8** (`-362 / -342 MB`) | 378 / 385 -> **192 / 197** | 2,494 / 2,546 -> **2,226 / 2,296** (`-268 / -250 MB`) | 19,138 / 19,221 -> **17,631 / 17,842** |
| `mobile` Play | `18 m` / `320 m` | 2,541.9 / 2,545.6 -> 1,936.9 / 2,010.9 -> **1,949.6 / 2,023.7** (**`-592 / -522 MB`**) | 399 / 403 -> **185 / 190** | 2,377 / 2,363 -> **1,784 / 1,790** (**`-593 / -573 MB`**) | 21,826 / 17,799 -> **16,126 / 16,337** |
| `forward_plus` Authoring | `18 m` / `320 m` | 2,610.5 / 2,658.8 -> 2,276.4 / 2,346.0 -> **2,283.1 / 2,352.7** (`-327 / -306 MB`) | 400 / 406 -> **225 / 231** | 2,492 / 2,550 -> **2,224 / 2,294** (`-268 / -256 MB`) | 19,138 / 19,221 -> **17,631 / 17,842** |
| `forward_plus` Play | `18 m` / `320 m` | 2,820.1 / 2,813.8 -> 2,205.4 / 2,289.3 -> **2,211.6 / 2,295.5** (**`-609 / -518 MB`**) | 422 / 420 -> **217 / 228** | 2,381 / 2,366 -> **1,819 / 1,825** (**`-562 / -541 MB`**) | 21,826 / 17,799 -> **16,126 / 16,337** |

- **Peak Static RAM**: `2,789.0 MB` (`mobile`) / `2,780.8 MB` (`forward_plus`). `PERF-9`'s zero-readback Main-RD `occ_map` dropped Play Static RAM by another `-48 MB` on `mobile` (`1,832–1,837 -> 1,784–1,790 MB`) and `-10 MB` on `forward_plus` (`1,829–1,834 -> 1,819–1,825 MB`).
- **Teardown & Texture Audit**: Clean Play VRAM sits **`-24.1 to -28.5 MB` (`mobile`) / `-57.2 to -71.5 MB` (`forward_plus`) below Authoring** (`-405 to -506 MB` lower Static RAM), confirming `0` Authoring -> Play leak (`exit_code=0`, `0` schema/run errors; `--script` exit logs `7` static `Texture` RIDs and `1–2` `RefCounted` `ObjectDB` caches not listed in `_shutdown_caches()`). Overview `GroundGrid` `Texture2DArray`s total **`389.4 MB`** in Authoring (`280.824 + 36.191 + 36.191 + 18.096 + 18.096`) and **`371.3 MB`** in Play (`grid_wd` unbound), plus `96.0 MB` `GroundClipmap` strips, `64.0 MB` `impostor_atlas_a/b`, `16.0 MB` `water_weights`, `8.25 MB` Authoring `wg_layers` (`0 MB` Play), and `8.0 MB` `occ_map`.

### 3. Map Creation & Open Breakdown (`336x336` cells = `512.06 m`)

| Phase / Metric | `mobile`: Base -> P1–P3 -> **P1–P4** | Total | `forward_plus`: Base -> P1–P3 -> **P1–P4** | Total | Key Wave P4 Win |
|---|---:|---:|---:|---:|---|
| `starting_landform_ms` | 39,026.2 -> 93.6 -> **98.6 ms** | **395.9x** | 39,183.4 -> 93.2 -> **96.3 ms** | **406.8x** | `PERF-3A` held |
| `paint_starting_cover_ms` | 8,949.6 -> 67.3 -> **67.3 ms** | **132.9x** | 8,941.6 -> 67.4 -> **67.5 ms** | **132.4x** | `PERF-3A` held |
| `paint_sparse_ms` | 3,137.9 -> 33.4 -> **33.4 ms** | **94.0x** | 3,116.3 -> 33.5 -> **33.5 ms** | **93.0x** | `PERF-3A` held |
| **`terra_derive_full_ms`** (`1,350.2 MB` RAM) | 5,123.6 -> 4,147.2 -> **751.3 ms** | **6.8x** | 4,392.6 -> 3,920.7 -> **733.8 ms** | **6.0x** | `PERF-10`: `compose` **`380.8 / 381.0 ms`** (`9.6–10.9x`), `rules` **`87.3 / 85.4 ms`** (`4.0–5.0x`) |
| **`new_map_ms` (`NewMap.create`)** | 70,649.5 -> 4,443.0 -> **1,243.0 ms** | **56.8x** | 69,879.8 -> 4,586.6 -> **1,344.0 ms** | **52.0x** | `PERF-10` C++17 `compose`/`rules` |
| `terrain_collision_build_ms` | 420.8 -> 409.5 -> 413.5 ms | 1.0x | 413.3 -> 407.6 -> 410.4 ms | 1.0x | 1,024 Jolt tiles |
| **`ground_grid_build_ms`** | 1,807.5 -> 263.6 -> **207.8 ms** | **8.7x** | 1,604.0 -> 210.8 -> **210.4 ms** | **7.6x** | `PERF-4` + `PERF-10` bulk `tile_bytes` |
| **`painter_surfaces_zones_ms`** | 4,813.7 -> 94.5 -> **23.1 ms** | **208.0x** | 4,706.2 -> 76.2 -> **22.8 ms** | **206.4x** | `PERF-3A` + `PERF-9` incremental `water_level` |
| `water_warm_ms` | 301.5 -> 221.0 -> **170.2 ms** | **1.8x** | 327.8 -> 196.6 -> **167.9 ms** | **2.0x** | `PERF-3B` + `PERF-9` |
| **`open_sheet_ms`** (warm)\* | 106,983.7 -> 26,349.6 -> **5,170.4 ms** | **20.7x** | 113,269.9 -> 31,938.9 -> **5,189.4 ms** | **21.8x** | `PERF-10` single-pass attach + deferred preload |
| **`scatter_regen_ms`** (`474k` rows) | 209,407.8 -> 10,470.6 -> **7,911.8 ms** | **26.5x** | 186,930.2 -> 12,234.7 -> **8,143.0 ms** | **23.0x** | `PERF-7` + `PERF-10` less preload contention |
| `village_lights_rain_ms` | 9,512.5 -> 7,531.4 -> **6,014.6 ms** | **1.6x** | 11,987.0 -> 9,866.5 -> **6,612.5 ms** | **1.8x** | `PERF-9` + `PERF-10` |
| **`total_open_ms`** (end-to-end, warm)\* | 341,142.7 -> 47,113.6 -> **21,926.2 ms** | **15.6x** | 326,882.0 -> 56,637.5 -> **22,635.4 ms** | **14.4x** | **5.4–5.7 min -> 21.9–22.6 s** |
| **`play_load_ms`** (`14.1–15.2 MB` `.ttmap`) | 33,195.1 -> 16,972.0 -> **10,734.5 ms** | **3.1x** | 30,267.9 -> 17,277.2 -> **10,241.1 ms** | **3.0x** | `PERF-10` overlapped load + skipped Classic water |
| **`play_clipmap_settle_ms`** | 10,749.7 -> 5,197.7 -> **4,812.8 ms** | **2.2x** | 9,498.1 -> 5,376.2 -> **5,128.8 ms** | **1.9x** | `PERF-2` held |

*\*Warm same-renderer runs (`open_sheet_ms` `5.17 / 5.19 s`, `total_open_ms` `21.9 / 22.6 s`). Switching `--rendering-method` between `mobile` and `forward_plus` invalidates `GraphicsWarmup`'s renderer-keyed shader stamp once (`open_sheet_ms` `23.0 s` `mobile` / `30.6 s` `forward_plus`, `total_open_ms` `41.8 / 51.1 s`).*

### 4. Live Authoring Edit Latencies (512 m Populated Map)

| Edit Benchmark | `mobile`: Base -> P1–P3 -> **P1–P4** | `forward_plus`: Base -> P1–P3 -> **P1–P4** | Total Win & Wave P4 Notes |
|---|---:|---:|---|
| **`held_sculpt`** (20 f Raise) | med 68.59 -> 9.63 -> **9.47 ms** (p95 **14.34**, worst **16.74**); settle 2,350 -> 1,240 -> **1,136 ms** | med 68.77 -> 9.38 -> **9.59 ms** (p95 **15.15**, worst **16.03**); settle 2,374 -> 1,328 -> **1,181 ms** | **7.2x** median, **2.0–2.1x** settle; native held derive **`4.00 / 3.91 ms`** (`rules` `1.00 -> 0.30 ms`), zero 70 ms spikes |
| `paint_stroke` (15 f surface) | first 50.52 -> 11.36 -> **11.16 ms**, med **3.70**, end **18.0**, settle 1,409 -> 308 -> **301 ms** | first 60.00 -> 13.42 -> **11.30 ms**, med **3.84**, end **16.9**, settle 1,331 -> 329 -> **352 ms** | First dab **4.5–5.3x**, settle **3.8–4.7x** |
| **`water_stroke`** (live river) | med **0.20**, worst **19.17**; **`flow_upload`** 84.48 -> 57.71 -> **0.58 ms**; **`water_settle`** 16,759 -> 5,799 -> **5,616 ms** | med **0.19**, worst **19.68**; **`flow_upload`** 78.63 -> 59.29 -> **0.59 ms**; **`water_settle`** 17,523 -> 5,917 -> **5,973 ms** | `PERF-9`: **`flow_upload` 132–145x faster** (sub-ms incremental `water_level`); settle **2.9–3.0x** |
| **`atmosphere_scrub`** (5 ticks) | med 419.74 -> 22.64 -> **7.16 ms** (mean **7.82**, worst **10.55 ms**) | med 420.63 -> 22.80 -> **7.35 ms** (mean **7.54**, worst **9.37 ms**) | `PERF-9`: **57.2–58.6x faster** (`2.4 -> ~136–140 FPS`, all ticks `< 11 ms`) |
| **`painter_occlusion`** (GPU & dirty-cell) | dirty full 168.44 -> **17.98 ms** (collect **14.52**, dabs **3.29**, GPU bake **0.012**, up **0.085**); **no-op 40.51 -> 0.065 ms** | full `1024x1024` 169.05 -> **49.79 ms** (collect **31.34**, dabs **18.24**, GPU bake **0.053**, up **0.082**, `1,048,576` texels); **no-op 40.25 -> 0.067 ms** | `PERF-9`: Main-RD GPU compute bake **`0.012–0.053 ms`** (separate from `dabs_ms`), SSBO upload **`0.08–0.09 ms`**, dirty-cell collect **`14.5–31.3 ms`** (`2.2–4.7x` vs `69 ms`), no-op **601–623x** |
| `prop_move_far_from_water` | 10.77 -> 8.37 -> **8.74 ms** (move 2.65, commit 6.09, settle 0.03 ms); `flow_ref=false` | 11.06 -> 9.34 -> **11.02 ms** (move 4.67, commit 6.35, settle 0.03 ms); `flow_ref=false` | Off-river proximity gate held |

### 5. Post-Wave-P4 Ablations (`overview_320m`) & Remaining Landscape

| Ablation (hidden/disabled) | `mobile` Auth / Play delta | `forward_plus` Auth / Play delta | Draws / Prims Saved (`mob` / `fp`) |
|---|---:|---:|---:|
| `no_scatter` | **-1.32 / -1.29 ms** | **-0.64 / -0.57 ms** | -128 / -128 dc; -0.02M prims |
| `no_grass_dabs` | **-0.22 / -0.05 ms** | **-0.15 / -0.25 ms** | 0 / 0 dc; 0.00M prims |
| `no_trees` | **-1.14 / -1.49 ms** | **-0.55 / -0.96 ms** | -128 / -128 dc; -0.02M prims |
| `no_shadows` | **-1.31 / -1.08 ms** | **-1.54 / -1.72 ms** | -755 / -145 dc; -0.26M prims |
| `no_weather` | **-0.12 / -0.24 ms** | **-0.09 / -0.25 ms** | -5 / -2 dc; -0.04M prims |

- **Overview geometry inventory** (identical Authoring & Play, unchanged from Wave P1–P3): `1,393`
  visible draw nodes (`1.95M` tris, `-98.0%`) and `733` `SHADOWS_ONLY` nodes (`0.226M` tris,
  `-98.8%`; `669` LOD terrain casters + `64` 8-tri octahedron crown shadow proxy cells), `0` live
  trees/bushes/grass/dabs (`128` impostor cells / `9,032` instances).
- **What remains above `16.7 ms` (60 FPS) after Wave P4**:
  1. **Forward+ screen-space / tabletop floor (`19.2–29.0 ms`)** and **`mobile` `tactical_60m` (`18.6–18.7 ms`, `53.5–53.7 FPS`, `7.19M` visible prims)**: `mobile` hits `>= 59 FPS` at `18 m`, `150 m`, and `320 m` (within `2 ms` of 60 FPS at `60 m`); closing the remaining `~4–12 ms` on `forward_plus` is Forward+ depth prepass / SSAO / clustered lighting fill and `18–60 m` visible foliage overdraw.
  2. **512 m Warm Open (`21.9–22.6 s`) & Play Load (`10.2–10.7 s` + `4.8–5.1 s` clipmap settle)**: Now dominated by `scatter_regen_ms` (`7.9–8.1 s`), `village_lights_rain_ms` (`6.0–6.6 s`), and `open_sheet_ms` (`5.2 s`).
  3. **Authoring release/cold paths**: Live river settle (`5.6–6.0 s`, p95 live dab `19.2–19.7 ms`), cold `PainterOcclusion` solid collection + dab sync (`14.5–31.3 ms` collect + `3.3–18.2 ms` dabs; GPU bake itself is `< 0.06 ms`), and `paint_stroke` `end_stroke_ms` (`16.9–18.0 ms`).



