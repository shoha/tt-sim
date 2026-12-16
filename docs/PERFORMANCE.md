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

The sections this index lists are in `docs/history/performance_log.md`, except `How to measure without fooling yourself`, `Known dead ends -- do not revisit without new evidence` and `Measuring on a real weak GPU`, which stay in this file after the index.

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
