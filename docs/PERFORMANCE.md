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

## Performance audit 2026-11

A three-wave audit (topic perfaudit) of everything that populates and renders a map: the frame
on the GPU, scatter and foliage, in-game authoring, tokens, hosting and transfer, and the system
(boot, loads, memory). Wave 1 measured in six streams and changed no production code; wave 2 ran
one card per top finding, each A/B'd against its stream's harness; wave 3 added the regression
guard below. The plan, the ranked register and the raw findings are gitignored plan space
(`docs/plans/2026-11-09-perfaudit/`); this section is the durable summary, and the card sections
further down ("Ground pre-pass", "Ground skirt shadows", "Occlusion fade tiles", "Ground-cover
lighting", "Worker saves", "Collision tiles", "Render scale", "Token sync bytes") hold the method
and the full tables. Numbers below are copied from those sections, the cards' commit messages and
their handoffs; none was re-measured for this summary.

**How it was measured.** GPU: RTX 3080 with `nvidia-smi` idle (P8) before every run, Vulkan
Forward+, Godot 4.7.2 debug, a real 1920x1080 window, vsync off, `max_fps` 0, the player's
settings (SSAO on, MSAA off, lo-fi on, shadows High), launched with `--gpu-profile` for the
engine's per-pass timestamps; an in-run A/B (6 rounds, the first discarded, order rotated and
reversed, median of the round medians with their range); the reference scene a new 100 ft
`temperate_forest_summer_s1` map, valley, seed 1234 (320 ft filled for foliage); 1440p and 4K as
the world viewport resized in-run. Probes: `tools/render_jobs/probes/perfaudit_gpu.gd`,
`perfaudit_tokens.gd`, `perfaudit_authoring.gd`, `foliage_perf.gd` and the system harness
(`perfaudit_boot.gd`). Authoring and loads: real-window render jobs logging every frame with
named main-thread parts, plus headless micro probes. Network: `tests/net/perfaudit_net.gd`, a
counting peer that names every packet by its RPC, exact application bytes host to one client on
ENet loopback (Steam was not driven). The base frame at home, 1080p, before the audit: 4.0 ms GPU
= opaque 2.1 + depth pre-pass 1.45 + the rest 0.45. The machine was shared with other cards, so CPU
numbers are pessimistic, and at the 60 Hz vsync cap every one of these GPU frames is under 16.7
ms: the deltas are the honest number, and they scale with the pixel count and inversely with the
GPU.

### Wins

| Area | Change (finding) | Before -> after | Commit |
|---|---|---|---|
| GPU | Ground shades through light(); the pre-pass sees the interpolated normal, ground sorts after foliage (F-gpu-2) | home 1080p frame 3.94 -> 3.27 ms (pre-pass 1.41 -> 0.72); 4K-sized 13.61 -> 11.11; eye view, MSAA 4x 5.14 -> 4.33 | 23805b34 (merge) |
| GPU | Skirt receives no shadows (groundskirt) | full zoom-out 2.43 -> 1.94 ms, zoom 4 on an edge 2.16 -> 1.89, home 3.07 -> 2.94 | 33647fd0 |
| GPU | Lean ground-cover light (F-foliage-1) | 320 ft filled map: -0.18 ms at home, -0.54 ms at zoom 20 | 304bf738 |
| GPU | Global shader uniform buffer 65,536 -> 262,144 slots (F-foliage-5) | overflowed at 4,000-4,500 wind instances; 16,000 draw clean | aa499807 |
| GPU | Render scale setting, default 100 % (renderscale) | home 3.93 ms at 100 %, FSR 75 % 2.62, FSR 50 % 1.54 | 892d28c0 |
| GPU | Shadow quality default High instead of Ultra (shadowtier, same week) | home 4.22 -> 3.59 ms | "Shadow quality tiers" |
| Tokens | Occlusion fade binned into 32x18 screen tiles, cap 32 -> 256 (F-tokens-1) | pack 32 9.28 -> 5.24 ms, pack 100 9.24 -> 5.91, avatar 32 9.54 -> 4.87 | 823f69a0 |
| Tokens | Avatar figure baked into one static mesh (F-tokens-2) | 500 avatars: frame 36.57 -> 5.84 ms, render CPU 23.79 -> 1.05 ms, draws 8,124 -> 449 | 663b7c33 |
| Tokens | TokenSpawnQueue, 4 ms a frame (F-tokens-4) | 500 placed at once: worst frame 2,617-2,804 -> 29.7-36.2 ms; 100: 495-608 -> 15-17 ms; despawn of 100 13.2-23.9 -> 6.6-7.6 ms; pop-in cascade at most 1.5 s (was 0.05 s per token) | 3355e42c |
| Tokens | board_token.tscn is one node (F-tokens-8) | 5.9 MB placeholder -> 250 B; uncached load 481 -> 0.4 ms; boot -0.74 s (paired median) | 71ba9a9e |
| Tokens | Ghost budget pass skipped when nothing changed (F-tokens-6) | unchanged pass 46 / 106 / 207 us at 100 / 250 / 500 tokens, against 529 / 1,263 / 2,817 us for a pass that runs | 8ed75680 |
| Tokens | A pack token leaves its model's shared idle clip alone once it loops: writing loop_mode emitted `changed` and every same-model mixer rebuilt its caches (tokenscale) | headless load token phase, 500 pack (8 models) 3,030-3,094 -> 2,611-2,681 ms, 500 of one model 4,181 -> 2,892 ms; frame after one spawn at 500 a quiet frame +3.4 -> +1.2 ms | d632d66f |
| Tokens | A token's controller joins the unhandled input dispatch only while hovered or mid-gesture (F-tokens-5) | per event at 500 tokens: motion 221 -> 3.4 us, button 969 -> 3.4 us; flat at every count | 18e8e1b8 |
| Authoring | Saves and autosave encode and write on a worker from a copy-on-write snapshot (F-authoring-1) | main thread 46.4 / 162.6 / 440.8 -> 1.25 / 3.35 / 7.91 ms at 100 / 200 / 320 ft; worst frame near an autosave 54-490 -> 15-27 ms | cbda254e |
| Authoring | Collision in 32-quad tiles, a stroke rebuilds its own (F-authoring-4) | sculpt stroke end 0.71 / 2.86 / 6.87 -> 0.56 / 0.50 / 0.61 ms at 100 / 200 / 320 ft | 0ebb674c |
| Authoring | Painted look: the zone maps redo an edit's rectangle, one shared texture updated in place; the path slot map only on a surface change (painter-zone-dirty-rect) | torture map zone work per sculpt step 43.1 -> 2.7 ms (90.6 -> 3.9 painted); held sculpt stroke frames median / worst 48.8 / 78.2 -> 14.0 / 37.2 ms | painter-zone-dirty-rect |
| Authoring | Paint stroke end re-plans the tables only (F-authoring-3, part) | broad tint 2.84 / 6.53 / 7.07 -> 0.53 / 0.71 / 0.73 ms | 1582c096 |
| Authoring | A picked surface, biome, Water tool or street binds its layers ahead of use (F-authoring-2) | first-use ground update at 320 ft: cobble 41.1 -> 20.0 ms, biome 84.1 -> 30.3, river 81.1 -> 17.8, Dress ground 57.9 -> 27.6; the arrays' sync 19-63 -> 0.01 ms | 412f0af6, 33307a25 |
| Network | A placement sends that token alone; states zstd in 64 KB chunks (F-net-1) | one placement at 200 tokens 96,448 -> 423 B; late-join state 153,664 -> 4,715 B; placing tokens 51-200 14,467,200 -> 63,438 B | 7dd96e6c |
| Network | Reconciliation sends only tokens that moved, full state every 30 s (F-net-2) | idle at 200 tokens 12,800 B/s per client -> 0 between heartbeats (157 B/s averaged); 7 clients 89.6 -> 1.1 KB/s | 7a96ccd4 |
| Network | A single drag update travels packed (F-net-7) | 128 -> 63 B per token per update; a 5 s drag of 10 tokens 55,040 -> 27,047 B | 835d75b7, 00f944dd |
| System | Loads covered by the loading sheet: vsync off, 240 fps cap, 12 ms slices (F-system-3) | 100 ft + 100 pack tokens 2,429 -> 1,435 ms; 320 ft + 500 tokens 14,867 -> 8,832 ms; 100 ft play 422 -> 350 ms | 42a1dfe9 |
| System | Surface maps bake on one priority-ordered worker lane, the same maps as a main-thread bake (sysbake, authbake; equal once decompressed, bytes can differ in a few BC7 blocks: bakedet); the authoring drawer's biome tiles and Paint swatches take theirs from it (`SurfaceWait`) | cold 200 ft play: worst frame 2,437-2,500 -> 84-123 ms, wall unchanged; cold new 200 ft map: entry frame 2,805-3,136 -> 207-215 ms, wall 14,192-15,545 -> 11,719-11,781 ms | 817a0f1e, authbake |
| System | Start-up compiles only what the title needs: play, authoring, procgen and the table load on first use, and a worker compiles the 13 door scripts while the title idles (boot, boot2) | scripts before the first frame 812 -> 341; title interactive from a pack 5,536 -> 2,790 ms (alternated, n 6); first play load after 10 s at the title 1,008 -> 705 ms, first authoring map 2,076 -> 1,790 ms; clicking at once costs +0.1 s (authoring) to +0.35 s (play) | 4a82f4e3, ffc17c43 |
| System | The new-map recipe's accessors hoisted out of the per-cell loops, bit-identical (sysopen); play drawer panes build on first open | recipe 2.3-2.9 times faster | 7af7c793 |
| Load | Scatter rows to buffers in native `chunk()` (scatterload) | 320 ft filled load 426 -> 165 ms | 8341d790 |
| Authoring | Rule fields sampled natively, `ttscatter 8` (terrainrules) | fields part of a stroke end 5.8-9.3 -> 0.8-1.3 ms | 7e36ddbf |
| Network | A level save at rest sends 0 bytes; a client's join spawns through the queue (netjoin) | 500 avatars, late joiner worst frame 657 -> 90 ms | 52d9bbfa |
| GPU | Options, defaults unchanged (gpuoptions): Shadow cascades Unblended / Single, Foliage edges Fast | Unblended -0.31 ms home, -0.48 eye (pixel-identical at the table views); Single -0.35 / -0.97; Fast -0.59 home with MSAA 4x, -0.65 eye | 110ae84f |
| GPU | World viewport output-sized, Render scale as the player's lever (rendersize, board perf-render-scale) | home GPU ms at 100 % / FSR 75 / FSR 50: 1080p 2.70 / 1.83 / 1.09, 1440p 4.68 / 3.07 / 1.72, 4K 11.65 / 7.05 / 3.81 | rendersize |
| GPU | Ground clipmap bake, ON in play mode (clipmap1-4; boards perf-ground-bake, perf-look-clipmap: keep) | valley home 2.99 -> 2.39 ms (-0.67), zoom 4 -0.78, zoom 20 -0.55, far -0.23; badlands terraces home -0.70, zoom 4 -0.92; with a 4 m cliff home -0.44. 96 / 128 / 160 MB at rest on 100 / 200 / 320 ft; a 20-dab Paint stroke rebakes 15.7M texels (was 50.3M) with no whole rebake | 1b0f84cc, 0de57479, 6a7c52d1 |
| GPU | Zoom-keyed ground thinning, then a gentler far end (foliagelod, tweaks; board perf-ground-thin: gentler) | -0.64 to -0.67 ms at zoom 20 at half kept; the gentler 2/3 keep is unmeasured (estimate about 0.4) | foliagelod, d711bfb3 |
| GPU | Foliage and rock mipmaps (foliagelod; board perf-foliage-mips) | -0.20 home, -0.25 eye, -0.42 zoom-out for +5.9 MB | foliagelod |
| GPU | Skirt shadow ring instead of a shadowless skirt (skirtring; look kept) | costs +0.12 ms home, +0.31 zoom 4 at an edge, +0.29 full zoom-out over the shadowless skirt (the original full skirt: +0.15-0.19, +0.30, +0.55) | skirtring |
| System | Idle throttle: 15 fps unfocused, 5 fps minimized (sysidle; board perf-idle-throttle) | minimized 0.20-0.22 -> 0.005-0.016 cores | sysidle |
| System | A new map's first open: swatches and biome colors from the decoded maps (never baked), dialog bakes ahead, strips paint over frames (coldopen) | sheet 8,165-8,188 -> 2,556-2,630 ms; cover settled and lane idle 11,481-11,496 -> 5,885-5,952 ms; dialog first frame 2,790-2,836 -> 158-160 ms; main-thread bakes 10 (about 8.4 s of BC7) -> 0 | f2ba68aa |
| System | First launch: the title shows at once and the graphics warm-up runs behind it; Host / Join / Resume / play / authoring wait under a progress bar; the warm-up's materials are kept for the session instead of freed (firstlaunch, S6) | exported debug, true cold, n 4: title on screen 22,982 -> 4,646 ms; worst launch frame 3,641 -> 228 ms; time in frames over 100 ms 6,737 -> 1,293 ms; warm-up done 19.3 -> 19.7 s (behind the title); same pixels (mean abs diff 0.248) | afb69e94 |
| Look | Boot splash: a sharp painted d20 rendered from the model instead of the 400 px icon stretched 2.7x by the engine's default `stretch_mode` (splash; board perf-look-splash-d20) | 2160x2160 PNG, 1.06 MB, 1:1 at 4K; title interactive in an export +70 ms (3,325 -> 3,393 ms median), about 30 ms of it the PNG decode | c8f538d6 |
| Tokens | Pack idle animation at 30 Hz on screen, none off screen (tokenmesh; board perf-token-anim: 30) | 500 tokens 8.09 -> 0.67 ms headless | tokenmesh |
| Network | Map document format 4 and 5: scatter rows in a binary codec (mapformat; board perf-map-format: binary) | 320 ft `map.ttmap` 3.60 -> 1.44 MB; late-join state 3.62 -> 1.46 MB; join to table 3.12 -> 2.12 s | mapformat |
| Download | Surface maps shipped as lossless WebP, the loader reads WebP or PNG (texwebp; board perf-texture-shipping: webp) | surfaces in the zip 150.4 -> 45.1 MB (deflate 6, about -105 MB of the 269 MB); pixel-identical (156 of 156 maps; a home frame byte-identical); cold open +78 ms inside the spread | 57f62b34, core-library c67e39f, plantgen baa95df |
| System | The doors during the warm-up: the pool's queued compiles drain before a door runs, so Play / Edit / New map no longer freeze the hand-over (firstlaunch2) | hand-over frame 3,992-4,107 -> 180-385 ms; worst door frames are the map's own first view (395-458 ms) | firstlaunch2 |
| Authoring | The Structure pane's first open: its pictures decode on workers and its planks bake on the prebake lane as the open begins (structopen) | first open 685-721 ms plus a 256-304 ms bake -> one 54-58 ms frame | f12e08fa |
| System | A map's first-view pipelines compiled in the warm-up instead of at draw (firstview) | draw-time compiles gone on the new 100 ft, Play and 200 ft lakeshore maps; the first view's 400-440 ms frame is unchanged, so they were not its cost | c381eacf |
| Download | Exported games ship core's BC7/BC5/BC1 surface maps in the pack, because an export has no texture compressor (exportbake; board perf-export-size: keep) | export texture memory 988.9 -> 782.3 MB (= the editor), 27 compress errors per open -> 0, cache hits 8 -> 32 of 32 and no writes on a second launch, cold sheet 1.42-1.47 -> 1.25 s; zip 161 -> 228 MB (+67 MB) | 437164eb |
| System | A map's first-view frame: the warm-up also draws the ground look bakes' canvas pipelines, and a later launch compiles the covered shaders on a low-priority thread behind the title (viewdraw) | exported true-cold, n 4 alternated: first view 394.7 -> 113.1 ms on a first launch (draw 287-295 -> 8-9 ms) and 384.0 -> 96.1 ms on a second; same pixels (mean change -0.000, 0.010 % of pixels moved); the cost moved behind the title (warm-up draw frame 217-224 -> 315-326 ms; later launches' title frames 81-91 ms for about 1.3 s) | 9b9586cb |
| GPU | Quality presets (High = the defaults, Low, Lowest) and a measured first-run pick behind the title, shipped on; a weak GPU's first run no longer gets the project defaults (minspec2, autoquality; board perf-weak-gpu-defaults: auto, perf-look-quality-low: ship) | RTX 3080: Low saves 19-25 % of the frame (filled 200 ft home 4.54 -> 3.56 ms), Lowest 34-48 %; estimated on a GTX 1060 at 1080p: filled maps 14.5-17.5 ms home at defaults, 10.4-12.9 at Low, 7.4-9.4 at Low + FSR 75 %; launch watch unchanged (title 4.49-4.73 s); the pick is emulation-validated only | 9da5d7af, 4abd0b16 |

Correctness found on the way: a client's GameState never took transforms, so after per-token adds
it lagged up to the heartbeat (fixed, three ENet consistency scenarios, 8fd3af5e); two dev builds
with different wire formats now refuse each other (protocol number, c7f14580); a save waits out a
reader holding its file (4c56da38); the title leaked six orphan nodes per visit (387808ab); Godot's
BC7 compressor is not bit-reproducible (about 1 block in 100 differs, thread-dependent: bakedet), so
tests compare baked maps by decompressed pixels within a tolerance; the sculpt re-bed test was random
per run (a random prop yaw against the row quaternion's 2^-10 rounding; the product was right,
gateflakes); wall-time budget tests fail under heavy load by design (`test_live_map_edits`); the
idle throttle held a focused window at 15 fps from launch until an alt-tab, because a launch sends no
application focus-in (fixed: the windows' focus is read every frame, arrivalchop, "Idle throttle");
an exported game has no texture compressor at all, so exports ran the ground uncompressed and
dev-run texture numbers did not describe them (fixed by shipping the baked maps, exportbake).

### Found false

- **Render scale's premise.** The world viewport was 1920x1080 on every 16:9 window (a stretched
  SubViewportContainer on a 1920x1080 canvas), so a 4K player paid about 4 ms and saw a softer
  upscaled board. The register's "4K 14.1 ms" and "FSR 0.5 at 4K: 14.1 -> 4.7 ms" were
  output-sized renders the game did not draw. Card rendersize (2026-11-09, board
  perf-render-scale: output-sized) made them real: the viewport is now output-sized, so a 4K
  window pays about 11.7 ms at home and Render scale is the player's lever ("Render scale").
- **The ground's half of the frame.** The flat-material floor (2.0 of 4.0 ms) shrank after the
  pre-pass change (`ground_flat` saves 0.23 ms at home now); a full bake of the composited ground
  saves 0.85-1.12 ms at 1080p on the near views (home 3.18 -> 2.27) and 0.45 at full zoom-out,
  not 1.5-2 (card groundbake, a probe, nothing merged).
- **Texture work in the skirt.** Its layer blend was under a tenth of its cost (no texture work at
  all -0.20 of 1.19 ms at full zoom-out); half was the shadow filter, the rest the engine's lighting.
- **Foliage fetches in the pre-pass.** The ORM and normal-map fetches in the normal-roughness
  pre-pass cost nothing measurable (1.385 -> 1.377 ms).
- **The shadow tier and casters.** The sun's shadow-map render is 0.06 ms at every tier; the tier
  is a per-pixel cost of the opaque pass.
- **Boot as a dev-run artifact.** An exported pack reaches the title in 6.4-7.7 s (median 7.4)
  against the dev run's 9.9 s: boot is a real player cost.
- **Vsync-bound token loads.** Token loads are frame-bound: with hundreds of tokens alive a frame
  costs 20-25 ms besides the spawn, vsync or not.
- **A spawn path that grows with the token count** (tokenscale, headless). `_place_new_token` is
  flat (pack 3.4-3.6 ms at 22, 283 and 478 live tokens, avatars 0.28-0.31), and so is each step of
  a load job (create, add_child, reground, track, connect, pop-in). What grew was the frame after
  a pack spawn (the shared idle clip's cache rebuild, fixed) and every live token's idle animation
  (6.7 of 7.3 ms a frame at 500 pack tokens; everything else 0.59 ms, the occlusion fade, ghost
  budget and markers within noise), which a covered load pays every frame.
- `Performance.TIME_PROCESS` is a one-second maximum, so the older `process_time_avg_ms` columns
  in this file are suspect.

### Dead ends

Vertex lighting for ground cover (no cheaper than per-pixel Lambert: a 12-triangle card has as
many vertices as lit fragments at zoom 20); unshaded ground cover (loses every cast shadow); bent
normals in the ground (mean 0.89 levels of ambient change); bilinear instead of FSR at 50 % (edges
smear for 0.02-0.06 ms); FSR sharpness 0 and a mip bias of +0.5 (indistinguishable); a full-map
ground bake at the density the look needs (99 MB at 100 ft, 1,015 MB at 320 ft) and its two-level
detail variant (worse at every view); `shadow_blur` 3.0 (free, but the hatch stays) and PCSS at 0.5
degrees (costs as much as Low to High); screen tiles for 500 densely packed tokens (the cost follows
the overlap, not the count); collision as one body of many shapes (Jolt rebuilds the compound: 2.92
against 1.37 ms) or oblong tiles (Jolt's triangle-mesh fallback, which also leaked rays).

### Open

From the register's rows that are not merged, with their measured size:

- **Weak GPUs.** No weak GPU was ever measured: the 1060 and Iris Xe numbers are estimates from an
  RTX 3080 proxy ("Minimum-spec estimate"), and the first-run pick is validated by emulation only.
  The exported benchmark reads 17-21 % above the editor's (the driver holds an exported frame at two
  refreshes, so the GPU idles at low clocks; residual cause unknown), so a card near a threshold may
  land one preset low (the shipped constant keeps that error toward Low). One real capture on a
  borrowed machine ("Measuring on a real weak GPU", one command, one file) would replace every
  estimate and should be the next step on this line. Unbuilt: the ground material that reads only
  the baked composite (about 0.25 ms on the 3080, about 0.9 on a 1060; needs camera-dependent
  per-chunk material swaps).
- **GPU.** The ground clipmap is merged and on (see Wins); not measured: 1440p/4K with it on, the skirt on a 320 ft map, and the clipmap's regrowth patch in play or over
  the network. A skirt clipmap was evaluated and not built (at the far view the plain ground shader
  saves nothing, +0.084 ms; hiding the skirt saves 0.369 ms but that is its geometry and shadows).
  The baked-only material for fully covered flat chunks (about 0.24 ms at home) is unbuilt, and
  `authored_terrain.gd` (941 of 1000 lines) needs its skirt and chunk code split out first (84
  private-field references across 9 files). 71 % of drawn instances off screen at home: a
  GPU-driven or finer cull was probed and dropped (cullprobe: the best cull with shadows kept saves
  0.32-0.34 ms on a filled 320 ft map; finer chunks lose). FoliageBudget still counts triangles
  instead of the cost. Built ground-cover materials run 0.13 / 0.36 ms slower than copies of
  themselves (cause not found). A lean ground-cover shader variant saves 0.04-0.16 ms and was
  skipped (board perf-flower-lean: skip; branch foliagefix keeps it). Every audit board question
  is answered.
- **First view and exports.** A map's first-view frame is now 96-117 ms (viewdraw: it was the
  main thread compiling at first use; what is left is the map install, the weather particles and
  biome preparation). The worst frame on a first launch is now the hand-over, 306-319 ms, with
  four canvas-pipeline compiles not yet identified. The first street and Dress take about
  566-604 ms. `Shader.get_rid()` from the compile thread is not checked against the engine
  source (the door stops the thread, limiting any overlap to one shader). Not verified in an export: macOS (Metal), a minimum-spec GPU, a release
  template, CI's headless Linux export running the surface-bake plugin, and a user-imported
  library in a real export (the uncompressed fallback is unit-tested only). Dropping the core WebP
  sources from the pack would win back about 34 MB (they are still read at runtime).
- **Tokens.** The shadow pass's plain fade loop, 0.47 ms from 32 tokens (a light-space grid).
  Shared helper meshes (a pack token is still 29.2 nodes in the census). The avatar system is
  likely to be reworked (user, 2026-11-09), so avatar-side work waits.
- **Authoring.** `_sync_document` stays on the main thread, 1 / 3 / 7.6 ms at save. At 320 ft a new
  painted surface's retable still costs 12-20 ms, the first looked biome 30 ms, the Dress 21
  pipeline compiles. The clipmap's regrowth rectangle can be large (one clear run's patch took 16
  strips): several smaller rectangles instead of one union is the next saving.
- **Network.** Steam not driven (ENet loopback only); a join runs in series behind main-thread
  blocks (about 1.4 s to overlap, N4, after `root.gd` settles).
- **System.** Boot reaches the title in 2.8 s from a pack (was 4.8 s after boot part 1, 6.4-7.7 s at
  the start of the audit; the library serve in `Root._ready`, about 245 ms, is the next lever, and
  no non-editor export-template build was measured, nor one of boot2's worker precompile); a cold
  first open of a new 100 ft map is 5.9 s with the lane idle (was 11.5 s): next levers are the
  470-490 ms panel and asset-load frame (one run in six hit 2,363 ms there, cause not found), moving
  the lane's decode, hash and cache write (about 0.5 s) off its serial path, and the sheet,
  entry and "ground created" frames (about 290 / 280 / 260 ms); about 620 MB of texture memory
  stays at the title after a map (526 MB unattributed, engine-side); the first-launch warm-up
  (done; a first launch still has 8 frames over 100 ms, the worst 228 ms: the warm-up's first draws, a 214 ms
  wind-shader build on the main thread, the 156 ms first title frame; Host / Join / Resume clicked
  during the warm-up are tested in units only; the structure tool's first open is fixed, 54-58 ms
  by structopen; a first launch's worst frame is now the hand-over, 306-319 ms); about 80 pipeline compiles per load;
  1,500 Controls rebuilt per play load; process memory creeps 2.7 MB per map cycle. Real motion in
  the boot splash needs the autoload scripts compiled off the main thread (a rotating die measured:
  0.4 s of turning in an export, then a 450 ms freeze in `Root._ready`; not built).
- **Look-pending** (the user's look is the gate): none; every audit board question is answered
  (the last, perf-look-quality-low, on 2026-11-10). Texture shipping is lossless, so it has no look
  to judge.
- **Test hygiene found on the way.** GUT silently dropped two test scripts that did not parse
  (14 tests, for days); `tools/gut_shards.gd` now fails a shard whose log says "Ignoring script",
  and keeps and prints a crashed shard's log (an access violation in `test_authoring_open` was seen
  once in five gates and did not reproduce in about 41 tries).
- **Test hygiene found on the way.** GUT silently dropped two test scripts that did not parse
  (14 tests, for days); `tools/gut_shards.gd` now fails a shard whose log says "Ignoring script".

### The guard

The wins are held by deterministic counters, not timings: a headless run draws nothing (the dummy
renderer reports 0 draw calls and 0 objects, checked), CI's runners have no stable GPU and the dev
machine is shared, so a timing assertion would be noise. Each counter is a quantity the audit found
to drive a cost, read from the real code path: bytes a client receives, mesh surfaces and nodes a
token adds, collision tiles a stroke rebuilds, what the ground and ground-cover shaders write and
fetch in their shipped variants (the includes inlined and the defines resolved), and the settings
the wins rest on. `tests/unit/test_perf_budget.gd` asserts every row in the gate and on CI (about
0.5 s; it also checks the shader reader finds the old pre-pass writes and the canopy's ORM fetch, so
a zero is never vacuous); `godot --headless --path <project> --script res://tools/perf_budget.gd`
prints the table and exits 1 when a row is over. Counters and limits live in
`tools/perf_budget_counters.gd`. Limits sit at about 1.5 times the value read when the guard was set
where a count may grow a little, and at the value itself where any growth is the regression. A
failure names the counter, the value, the limit and the finding and commit it holds; raising a limit
is a decision to measure first.

| Counter | Value | Limit | Holds |
|---|---|---|---|
| One placement's message, 200 tokens on the table | 395 B | 600 | F-net-1 |
| Table state at 200 tokens (late join, heartbeat) | 3,399 B | 5,100 | F-net-1 |
| Reconciliation bytes for a table at rest | 0 B | 0 | F-net-2 |
| One token's drag update | 60 B | 90 | F-net-7 |
| Mesh surfaces an avatar token draws | 3 | 4 | F-tokens-2 |
| Nodes an avatar token adds to the tree | 14 | 21 | F-tokens-2 |
| Nodes a pack token (beasts/cow) adds to the tree | 21 | 31 | F-tokens-8 |
| board_token.tscn on disk | 250 B | 375 | F-tokens-8 |
| TokenSpawnQueue frame budget | 4 ms | 4 | F-tokens-4 |
| Last pop-in delay of a 500-token load | 1.5 s | 1.5 | F-tokens-4 |
| Occlusion fade token cap (collect and publish CPU) | 256 | 256 | F-tokens-1 |
| Frame cap while the loading sheet covers the table | 240 | 240 | F-system-3 |
| Collision tiles a 20 m x 8 m stroke rebuilds (320 ft, of 169) | 8 | 12 | F-authoring-4 |
| Collision tiles a 4 m dab rebuilds (320 ft) | 4 | 6 | F-authoring-4 |
| NORMAL / NORMAL_MAP writes in the ground's fragment() | 0 | 0 | F-gpu-2 |
| ROUGHNESS writes from the ground's layer blend | 0 | 0 | F-gpu-2 |
| Skirt shaders that receive shadows | 0 | 0 | groundskirt |
| ORM / normal-map fetches in the ground-cover shaders | 0 | 0 | F-foliage-1 |
| Ground and skirt render_priority | 1 | at least 1 | F-gpu-2 |
| Global shader uniform buffer slots | 262,144 | at least 262,144 | F-foliage-5 |
| Default shadow quality tier | High | at most High | shadowtier |
| Default Shadow cascades / Foliage edges | Blended / Smooth | the shipped look | gpuoptions |
| Frame cap while the window is unfocused / minimized (idle throttle) | 15 / 5 | 15 / 5 | S4, sysidle |
| Deflated bytes per scatter row in `map.ttmap` | 7.45 | 11 | mapformat |
| Inner-ring skirt shaders without shadow reception | 0 | 0 | skirtring |
| Width of the skirt's shadow-receiving inner ring | 10.48 m | 10.5 | skirtring |
| Share of ground cover drawn at camera size 20 / at the 100 ft home zoom (13.85) | 0.66 / 1 | at most 0.66 / at least 1 | F-foliage-4, foliagelod |
| Scripts compiled before the first frame (`tests/unit/test_boot_graph.gd`) | 344 | 344 | boot, boot2; the limit rose 342 -> 344 with the clipmap's setting and warm-up, so it now has no headroom: a new start-up script needs a reason or a first-use load |

What it cannot see: milliseconds. A shader that gets dearer without writing a new output, a frame
slowed by work no counter reads, or a hitch in a path these counters do not drive passes here; the
pinned procedure in "How to measure without fooling yourself" stays the judge of those. Not guarded
for that reason: the map document snapshot's copy-on-write cost (a packed array's sharing is not
observable from GDScript, only its time), the ghost pass skip and the load pacing's effect on load
time.

## Where the frame goes

Dense forest map ("Sandy Clearing"), 1920x1080, vsync disabled, deterministic camera
pose (Home), RTX 3080. Isolated with the in-game render toggles (F3, then digits 1-9).

| Isolation | frame_ms | Delta |
| --- | --- | --- |
| Baseline | 14.46 | -- |
| Foliage hidden | 3.46 | -16.3M primitives, -11.00 ms (-76%) |
| Sun shadows off | 8.58 | -5.88 ms (-41%) |
| Grass not casting | 11.93 | -2.53 ms (-17%) |
| Trees not casting | 12.17 | -2.29 ms (-16%) |
| Trivial foliage shader | 12.77 | -1.69 ms (-12%) |
| Terrain not casting | 14.43 | -0.03 ms (free) |

Foliage is 76% of the frame and 16.3M of 19.36M visible-pass primitives. A bare-terrain
map renders in 1.58 ms with 46K primitives.

A `MultiMeshInstance3D` is frustum-culled as a **single AABB**, and foliage is one
MultiMesh per species spanning the whole map. If any part of a species is on screen,
every instance is vertex-processed: visible-pass primitives read an identical 19,361,510
at every camera pose tried, and panning changed nothing. **Total instance count per map
is the cost driver, not density per unit area and not what is in frame.**
**Superseded by spatial chunking (see "Spatial foliage chunking" below): this was true for
every map before chunking landed, and is now only the worst case, reached at full
zoom-out.**

## The foliage primitive budget

`utils/foliage_budget.gd` defines `PRIMITIVE_BUDGET` (8,000,000) as the DEFAULT of a
per-user setting, `graphics/foliage_budget` in `user://settings.cfg`, ranging 2,000,000 to
24,000,000 and adjustable in Settings > Graphics. Import
(`ScatterGlbUtils.process_scatter_instances()`) no longer thins anything -- it builds every
scatter instance and shuffles each chunk so any prefix of it is a spatially even sample.
The budget is applied at runtime, live in both directions with no map reload, by
`FoliageDensityController.apply()`, which writes `MultiMesh.visible_instance_count` on
every scatter chunk to keep the visible total within the player's configured value.
Allocation keeps an equal instance fraction per species, not equal visual weight -- see
"Real-map validation" below for what that costs the map's landmark trees in practice.

The default is derived from one scene on one GPU. The frame-time table above (16.3M
foliage primitives, -76%) used the in-game debug toggle's definition of "foliage", which
excludes rock scatter -- but the budget covers scatter of every kind, rock included. The
real total the budget has to bound, measured by running the actual pipeline against the
real GLB, is **19,170,768 primitives** (see below). Both figures are correct for what they
measure: 16.3M is still the right number for the frame-time table, captured with that
toggle; 19.17M is the right number for what `PRIMITIVE_BUDGET` bounds. 8M is **41.7%** of
19.17M, not "roughly half" as an earlier estimate against the narrower toggle figure put
it. Whether 8M suits hardware weaker than the RTX 3080 it was measured on is no longer an
open question the default has to answer alone -- the per-user setting resolves it: each
player raises or lowers their own budget in Settings > Graphics to fit their own machine.
The budget is still deliberately not overridable per level: a map cannot opt out of the
cap, only the player's own setting moves it, the same way for every map.

Only `user://` imported maps are affected. `load_map()`'s `res://` branch never calls
the scatter pipeline, so built-in maps are untouched. **Known gap:**
`MeshInstancingUtils.process_duplicate_mesh_instancing()` (`utils/glb_utils.gd`, called
after every scatter-pipeline call site) runs AFTER `ScatterGlbUtils.process_scatter_instances()`,
so any foliage arriving through the duplicate-collapse path is not bounded by this budget
at all -- not yet addressed.

### The budget as a per-user runtime setting

Measured on the reference map (Sandy Clearing), building every scatter instance at import
instead of thinning to `PRIMITIVE_BUDGET` there costs **+6.8 ms and +1.4 MB** of import
time and memory, for only **37 extra nodes** (1,335 to 1,372) -- the additional instances
mostly land in cells that already exist, rather than creating new ones. That is the price
of moving the budget from an import-time, one-shot decision to a runtime dial: every
instance has to exist so the dial can reveal or hide any of them without a reimport.

The setting is per-user and deliberately **not networked** -- a host and its clients may
run different densities to suit their own hardware. This is safe because scatter foliage
carries no collision, so peers disagreeing about how much of it is visible cannot desync
anything.

Verified in-game: with the setting at its minimum (2,000,000), loading the reference map
gave **162,587 visible primitives and 844 visible draw calls**. This is a functional
confirmation that the setting is applied end to end, from the config value through
`visible_instance_count` to what the renderer actually draws -- **not a timing
measurement**: it was read at a 1920x2043 viewport (not the pinned 1920x1080 used
elsewhere in this document) with the GPU contended by an unrelated application, so no
frame-time or FPS number from this sample would be comparable to anything else here.

### Real-map validation (Sandy Clearing, 112 MB)

Ran the real pipeline against the actual Sandy Clearing GLB, not a synthetic test fixture.
This predates the per-user density setting and exercised `plan()`/thinning as it ran at
import at the time; the allocation arithmetic is unchanged, but
`FoliageDensityController.apply()` now invokes it at runtime instead (see above) -- the
instance-count and primitive-count findings below remain accurate.

- **Real scatter load: 19,170,768 primitives across 52,154 instances in 57 species.** (The
  16.3M figure above is the in-game debug toggle's narrower "foliage" definition, which
  excludes rock scatter; this total is what the budget itself actually bounds.)
- **Three tree species hold 12,511,854 primitives -- 65% of all scatter cost -- in just
  225 instances (0.4% of all scattered instances)**, at 37,382 / 54,865 / 76,856
  primitives per instance. A typical game tree is 2,000-10,000 primitives. This is the
  single most actionable performance finding in this document, and it points at content,
  not code: three authored assets are one to two orders of magnitude heavier than they
  need to be.
- Consequence: 225 trees alone are **156% of the 8M budget** by themselves. The ceiling
  for trees at 8M is 144 instances (64% of 225), reachable only by deleting every other
  scattered instance on the map to leave the entire budget for trees. Keeping all 225
  needs ~19.2M, i.e. no thinning at all. **This map cannot be made cheap by any budget
  policy at any threshold; only lighter tree assets can fix it.**
- End-to-end pipeline verification: the budget fired, 21,736 instances were built exactly
  matching what `plan()` promised, totaling 7,957,006 primitives (under the 8M cap), the
  `FOLIAGE_BUDGET_REPORT_META` report was set on the scene, and zero template nodes were
  left unfreed.

**Unverified: the frame-time effect of the budget on this map.** The validator MCP bridge
could not activate the title screen's buttons to get from title into a loaded level --
clicks in both screen and viewport coordinate spaces, and Enter on the focused button,
all failed, and this was confirmed not to be an artifact of the measurement harness
itself. This is the second time this bridge limitation has cost a measurement. Do not
treat any frame-time number for this budget as measured until that path is fixed -- the
primitive-count and pipeline-correctness numbers above are measured; the frame-time
consequence of applying them is not.

**Update (2026-09-14): that blocker is gone.** `game_click_control` targets a Control by
name and converts viewport space to window space itself, which is what the raw-coordinate
attempts above were failing to do. This measurement can now be retaken.

## Spatial foliage chunking

A `MultiMeshInstance3D` is frustum-culled as a single AABB. Foliage was one map-wide
MultiMesh per species, so every instance was vertex-processed whenever any part of that
species was on screen. All the figures below come from a probe that replays the real
allocation and chunking logic -- `FoliageBudget.plan`, the allocator that
`FoliageDensityController.apply()` now runs at runtime, and
`ScatterChunker.bucket_by_cell`, which `process_scatter_instances` still runs
at import to split each species into cells -- against the real map, then counts per camera
zoom which chunk AABBs intersect the view.
At the unchunked baseline (one bucket per species) that probe puts every camera zoom at
the same **57 nodes and 7,957,006 primitives** -- the number does not move, because one
AABB per species is always drawn regardless of what the camera can actually see. That is
the premise the whole sub-project rests on.

Why chunking can help at all: the camera is orthographic, so `camera.size` is the
vertical world extent of what it sees, and the scatter footprint is a 50 x 50 world-unit
square. At a 16:9 screen aspect, visible ground area is a small and shrinking fraction of
that footprint as the player zooms in -- these are lower bounds, since the 45-degree
isometric view makes the true visible ground footprint deeper than the vertical extent
alone suggests:

| `camera.size` | Visible ground | % of the 50x50 footprint |
| --- | --- | --- |
| 2.0 (max zoom in) | 3.6 x 2.0 | 0.3% |
| 5.0 | 8.9 x 5.0 | 1.8% |
| 10.0 | 17.8 x 10.0 | 7.1% |
| 20.0 (max zoom out) | 35.6 x 20.0 | 28.4% |

One map-wide AABB per species cannot exploit any of that headroom; splitting into chunks
is what lets frustum culling discard the part of the footprint the player cannot see.

The map has a literal clearing at its center: zero surviving scatter instances within
plus or minus 10 units of the origin (16% of the map area), and only 4.8% of instances
within plus or minus 15 units. The Home camera pose sits in that clearing. So at close
zoom, chunking culls 100% of foliage where the unchunked build processes all 7,957,006
primitives. A coarse per-species AABB covers the clearing even though nothing is in it;
fine chunks around an empty clearing are culled outright.

The sweep (nodes, then visible draws/primitives per camera zoom, across the 50 x 50
reference map). **This is the exploratory chunk-size comparison -- geometric figures,
counts of which chunk AABBs the probe found intersecting the view, NOT rendered output
from a GPU.** It is not evidence that chunking helps; it is only a way to compare chunk
sizes against each other (see the rendered measurements below for whether chunking helps
at all):

| chunk size | nodes | zoom 2 | zoom 5 | zoom 10 | zoom 20 |
| --- | --- | --- | --- | --- | --- |
| unchunked | 57 | 57 / 7,957,006 | 57 / 7,957,006 | 57 / 7,957,006 | 57 / 7,957,006 |
| 25 | 199 | 137 / 4,094,814 | 150 / 6,283,242 | 174 / 7,610,722 | 176 / 7,843,338 |
| 15 | 656 | 0 / 0 | 2 / 4,320 | 14 / 1,151,794 | 284 / 6,222,732 |
| 10 | 1335 | 0 / 0 | 0 / 0 | 17 / 431,868 | 731 / 5,932,752 |
| 8 | 1885 | 0 / 0 | 0 / 0 | 3 / 586,032 | 831 / 6,143,696 |
| 5 | 2747 | 0 / 0 | 0 / 0 | 4 / 147,376 | 1193 / 5,310,072 |

The chosen value is **10.0**. The geometric sweep above first favored it over 25 (barely
better than unchunked while tripling node count) and over 15 (10 saves 62% more primitives
at typical play zoom for three more draw calls, which is where players spend their time;
15 only wins at full zoom-out, where the primitive budget rather than chunking is the
binding constraint). Size 5 was originally passed over on a fear that its extra draw calls
at full zoom-out would cost more than they bought. Chunk sizes 10 and 5 have since been
rendered (see below), and 10 is confirmed as the right value -- but not for the originally
feared reason; see the rendered comparison for the nuance. 25 and 15 remain geometric-only.

**The geometric figures above are not accurate in absolute terms, and must not be read as
predictions of rendered numbers.** The geometric sweep predicted 431,868 visible
primitives at zoom 10 for chunk size 10; the rendered measurement below shows 5,242,617
visible primitives at the comparable Home pose -- over 12x higher. Two reasons: the
geometric probe counted only foliage chunk AABBs, while the rendered `visible_primitives`
column includes terrain, tokens, water and everything else on screen; and the probe's
view-box model was too small for the isometric projection, which sees further than the
vertical `camera.size` extent alone suggests. The sweep remains useful for what it was
built for -- comparing chunk sizes against each other, where this systematic error
largely cancels out -- and that comparison is how size 10 was chosen. It is not useful,
and was never validated, as an absolute prediction of rendered primitive counts, draw
calls, or frame time.

### Rendered measurement: chunking vs. unchunked (Sandy Clearing, real render)

The validator bridge's title-screen click blocker, which previously prevented any
rendered measurement here, is fixed. This is a real render, on the real Sandy Clearing
map, 1920x1080 viewport pinned via `override.cfg` with `aspect="keep"` (confirmed via the
perf log's `viewport_width`/`viewport_height` columns), vsync disabled, RTX 3080, debug
build via the validator bridge. Both configurations were measured at two camera poses,
Home and full zoom-out, each pose sampled within a single run and segmented by the log's
`camera_zoom` column.

**Unchunked**, obtained through the real code path by setting the chunk size to 0, which
`bucket_by_cell` maps to a single bucket per species (this is byte-for-byte the
pre-chunking one-MultiMesh-per-species behavior, not a simulation of it):

| pose | frame_ms | FPS | visible prims | visible draws | shadow prims | shadow draws |
| --- | --- | --- | --- | --- | --- | --- |
| Home, zoom 13.85 | 9.62 | 104.5 | 8,147,748 | 88 | 6,591,594 | 47 |
| max zoom out, zoom 20 | 13.42 | 75.8 | 8,159,600 | 89 | 6,603,446 | 48 |

**Chunked at 10 world units** (the shipped value):

| pose | frame_ms | FPS | visible prims | visible draws | shadow prims | shadow draws |
| --- | --- | --- | --- | --- | --- | --- |
| Home, zoom 13.85 | 8.41 | 119.6 | 5,242,617 | 767 | 4,421,617 | 264 |
| max zoom out, zoom 20 | 11.12 | 91.7 | 7,273,964 | 1,145 | 5,980,046 | 370 |

What this confirms:

1. **The premise is confirmed in a rendered build.** Unchunked visible primitives are
   8,147,748 at Home and 8,159,600 at full zoom-out -- essentially identical despite a
   large change in what is on screen. That is "one AABB per species is always drawn",
   now measured rather than argued.
2. **Chunking is a win at both poses.** Home goes 9.62 -> 8.41 ms, a 1.21 ms / 12.6%
   improvement (104.5 -> 119.6 FPS). Full zoom-out goes 13.42 -> 11.12 ms, a 2.30 ms /
   17.1% improvement (75.8 -> 91.7 FPS).
3. **The draw-call risk did not materialize, and this reverses the previously stated
   open risk.** The worry was that roughly 731 extra draw calls at full zoom-out might
   cost more than the primitives they save. Measured, full zoom-out goes from 89 to 1,145
   visible draw calls -- 13x more -- and still gets 2.30 ms FASTER, the LARGER of the two
   improvements. The risk was tested and disproven.
4. **Chunking enables shadow-cascade frustum culling.** Shadow-pass primitives fall from
   6,591,594 to 4,421,617 at Home, a 33% reduction, while shadow draw calls rise 47 ->
   264. Chunking lets whole chunk AABBs be discarded from the shadow cascades by frustum
   culling -- a different mechanism from the `directional_shadow_max_distance` knob, which
   was re-tested against this chunked build and remains inert (byte-identical shadow
   primitives at 30 and 100 units). See the "Known dead ends" entry for
   `directional_shadow_max_distance` below.

### Rendered measurement: chunk size 5 vs. 10 (Sandy Clearing, real render)

Same conditions as above, Home pose only. Each configuration sampled its own
foliage-hidden reference within the same run, so configurations are compared by foliage
cost (foliage-on frame time minus the reference) rather than by absolute frame time -- see
"How to measure without fooling yourself" below for why absolute frame time is not
comparable across sessions; the 5.27 ms figure for chunk 10 here is from a later session
than the 8.41 ms figure above and the two must not be compared directly, only the
within-session deltas below are meaningful:

| config | frame_ms (foliage on) | reference (foliage off) | foliage cost | visible prims | visible draws | shadow prims | shadow draws |
| --- | --- | --- | --- | --- | --- | --- | --- |
| chunk 10 (shipped) | 5.27 | 2.47 | 2.80 ms | 5,242,617 | 767 | 4,421,617 | 264 |
| chunk 5 | 5.20 | 2.43 | 2.77 ms | 4,683,736 | 1,361 | 4,011,580 | 411 |

Chunk 5 cuts visible primitives by 11% and adds 77% more draw calls, and the two effects
cancel: foliage cost differs by 0.03 ms, about 1%, within noise. Combined with chunk 5
costing 2,747 nodes against 1,335 and more processing time at load (see "Map load cost"
below), **10 is confirmed as the right value on measured grounds.**

The nuance matters: the earlier reasoning for preferring 10 was that size 5's extra draw
calls would cost more than they bought. That specific fear was wrong -- the draw calls did
not hurt, consistent with the unchunked-vs-10 comparison above already showing chunk 10's
own extra draw calls costing nothing. But the conclusion holds anyway, for a different
measured reason: size 5's primitive saving simply does not convert into frame time. Both
things are true at once, and only the second one still argues for 10.

### Map load cost (Sandy Clearing, headless)

**Measured.** The design that proposed chunking named load time as a user-visible cost a
frame-time win does not excuse. Timed headless (so unaffected by GPU state), instrumenting
`ScatterGlbUtils.process_scatter_instances` against the same map with a fresh scene each
time, minimum of three repetitions per configuration (the robust estimator here -- run
times are noisy run to run; one outlier hit 542 ms):

| chunk | nodes | scatter processing |
| --- | --- | --- |
| unchunked | 57 | 88.1 ms |
| 25 | 199 | 89.5 ms |
| 10 (shipped) | 1335 | 101.7 ms |
| 5 | 2747 | 112.6 ms |

Chunking at 10 costs **+13.6 ms** against a GLB parse of roughly 2,474 ms for this 112 MB
map -- about **0.5% of map load time**. Negligible.

## Occlusion fade: token data as a shared texture (2026-09-14)

Before: `OcclusionFadeManager._update_token_uniforms()` pushed three uniform arrays
(`token_count`, `token_positions[32]`, `token_radii[32]`) to every converted
ShaderMaterial -- one per map surface plus every tree species material -- every second
physics frame, and every surface got its own ShaderMaterial even when several surfaces
shared one source StandardMaterial3D.

(Since 2026-11-08 the same texture also carries screen tiles and their token lists, and the
fragment tests only its tile's tokens: "Occlusion fade tiles (topic perfaudit, card occfade)"
below. The rest of this section describes the 2026-09-14 state.)

After: token data is packed into one 32x1 RGBAF `ImageTexture` (pixel i = world x, y, z,
fade radius) bound once per material as `occlusion_tokens`, updated with
`ImageTexture.update()` once per tick; the count is the global shader parameter
`occlusion_token_count` (declared in `project.godot`) -- Godot global shader parameters
have no array types, which is why the data is a texture and only the count is a global.
Converted materials are deduplicated by source StandardMaterial3D. Ticks where no token
moved skip the GPU update entirely. Collision AABBs are cached per shape. `enable_occlusion`
now defaults to `false` and is set explicitly, per material, by `OcclusionFadeManager` on
every material it converts or registers -- see the gate-fix note below and the "Known dead
ends" bullet on process-global shader parameters.

Measured (coordinator, 2026-09-14, re-measured after the gate fix in ec2e24e): Sandy
Clearing via `tests/test_play_level.tscn`, 1920x1080 pinned with override.cfg, vsync off,
Home camera pose, 2 static tokens, 14 converted materials, samples with elapsed_s > 5,
primitives identical in every run (24,543,623 with foliage, 3,725,814 with foliage hidden):

| Run | Build | foliage on frame_ms | foliage off frame_ms (in-run reference) | foliage cost (delta) | occlusion tick ms (foliage on) | draw_calls (on/off) |
| --- | --- | --- | --- | --- | --- | --- |
| A1 | before (9c96f04) | 10.72 | 8.37 | 2.35 | 0.0609 | 1191 / 474 |
| B1 | texture, before gate fix (1730e08) | 10.91 | 8.37 | 2.54 | 0.0375 | 1189 / 472 |
| A2 | before (9c96f04), repeat | 10.79 | 8.36 | 2.43 | 0.0609 | 1191 / 474 |
| B2 | texture + opt-in gate (9268723) | 10.81 | 8.37 | 2.44 | 0.0391 | 1189 / 472 |

The A-A spread (two runs of the same build) is 0.08 ms of foliage cost; that is this
session's noise floor for the delta. B1's +0.19 ms over A1 was outside that spread and was
a real regression: moving the token count to a process-global left `enable_occlusion`
(default true) as the only gate on grass foliage materials the manager never registers, so
every grass fragment ran the fade loop. The first draft of this section called that
difference noise by citing the cross-session absolute-frame-time drift figure instead of
comparing deltas against the in-run reference -- exactly the mistake rule 4 below warns
against; it is recorded here so the next reader does not repeat it.

B2, with the opt-in gate, sits inside the A spread: the per-fragment `texelFetch` on
registered tree materials is not measurable on this scene. The CPU-side occlusion tick
fell from 0.061 to 0.039 ms; on static tokens nearly all of that is the skip-if-unchanged
path (entries are still collected each tick), so roughly a third off is the static-token best case. The
texture's own benefit (one upload instead of three uniform-array uploads per converted
material) applies on ticks where tokens move and scales with the number of converted
materials; it was not isolated on this 14-material scene. Draw calls fell by 2 from
material sharing.

Related change, same session: the sky-preset cache and the 100 ms live-broadcast
throttle (`VisualBroadcastThrottle`) were verified behaviorally at runtime rather than
frame-time measured, since the cost they remove was a one-off re-bake/RPC per edit tick,
not a steady-state cost.

### Close-zoom canopy fade (Polish, 2026-10-05)

(History: the view-center window described here was removed on 2026-11-16, "Canopy window removed".)

The cause of "the camera cuts into tree canopies at close zoom" was both candidates. The
camera's offset scaled with the zoom (`_update_camera_offset`), so its near plane (0.001 in
front of a camera 3.5 m above the ground at zoom 6, 1.4 m at zoom 2) sliced every canopy
near the bottom of the frame flat: crowns cut off birch trunks, round bushes shown hollow.
It already does this at the home zoom for the tallest trees at the bottom edge (a 15 m pine
there is culled whole; `pol_trees` `f_a_z13` against `f_a_z13_back`). Moving the camera
back along its view axis (`probes/close_zoom.gd back`, same frame) removes the cut and shows
the second cause: below about zoom 10 the canopies between the camera and the view center
fill the frame with leaf cards (`f_a_z6_nofade`).

The fix:

- `CameraController._hold_near_plane_over_canopies` pulls the near plane back behind the
  camera (a negative `near`; the camera stays where it was) until the bottom corners' ray
  origins, which lie on it, stand `CANOPY_CLEARANCE` (24 m) above the highest ground, at
  every zoom. Nothing is sliced or culled any more, including at the home zoom and above
  (the 15 m pine is back in `f_a_z13`; in a dense forest the home frame now shows the trees
  standing near its bottom edge, which the old cut had removed so that the frame read as a
  clearing). A first version backed the camera itself off along
  its view axis instead; that is not free here, because the sun's shadows (fixed 100 m max
  distance in play, fade from 80 m, cascade splits measured from the camera) and the
  presets' exponential fog are measured from the camera: frozen-clock captures at home
  (scratch job, `falls.gd clock 0`) showed the top of the frame up to 11 levels brighter
  with the camera 50 m back, and within 1-2 levels of the old frame with `near` at -50.
  Rays from `project_ray_origin` now start on that plane, behind the camera:
  `is_mouse_over_token`'s ray and the measure tool's grew to 1000 m (the play camera's top
  edge at zoom 20 is now about 116 m from its ray origin; it was 57 m). Measured near values:
  -61 m at home, -59 at zoom 20, -63 at zoom 6, -64 at zoom 2, -53 at a 150 ft map's full
  authoring zoom-out (size 39.3), far 1000 throughout. A token drag through DragController
  resolves to the same ground cell with the old and the new near, and `is_mouse_over_token`
  finds the same token.
- The foliage shader dissolves the canopies in front of the view-center ground over a soft
  round window in the middle of the screen (`apply_canopy_fade` in
  `wind_foliage_include.gdshaderinc`, globals from `CanopyFade`), at every play zoom (the
  user approved the fade at home, 2026-10-05): a depth band from 0.5 m in front of the
  center ground over 0.35 x size; at play zooms (home to 20) strength 0.9 and a small window,
  full inside 0.2 x size of the center ray and gone past 0.55 x size; below home it ramps to
  the close-zoom clearing (strength 1, 0.3 to 0.75 x size) by 0.55 of the home size; past
  zoom 20 it fades away, gone by 30 (authoring's whole-map views show no fade). Chosen by
  eye on the forest and taiga maps against strength 0.55 to 1 and windows from 0.1/0.42 to
  0.25/0.65 x size (`close_zoom.gd play`): the smaller ones left the taiga's home a wall of
  pines with a few gaps, 0.25/0.65 began to show a field of bare trunks. At the home zoom the
  taiga now opens a soft window onto the ground and its boulder, a handful of trunks
  standing in it, with whole pines framing it; the forest's home reads its floor and river;
  a sparse grassland map looks as before.
  Leaf cards drop out card by card and limbs limb by limb (key: the authored phase,
  COLOR.b); the trunk (authored flutter 0) always stays, and the shadow pass is left alone,
  so the forest floor keeps its dappled light. Trees at the frame's edges stay whole and
  frame the clearing. `WindFoliage.canopy_part` tells bark from leaf cards by the source
  material's transparency.

Cost, indicative (user's RTX 3080, in-run A/B with `close_zoom.gd fade` / `near` / `hold`,
`pol_trees --only f_gpu`, not the pinned procedure, GPU contended, p90 noisy): the trees the
near plane used to cut away are now drawn, so the hold itself costs what they cost: at the
home zoom 4.38 ms GPU median with the hold against 4.21 with the old near (+0.17 ms); at zoom
6 in a temperate forest grove 2.08 ms with the old near and no fade, 2.40 / 2.43 with the
hold and no fade, 2.58 / 2.62 with the hold and the fade. The fade itself is +0.05 to +0.2 ms
where it is on (an earlier run: 2.16 / 2.26 against 2.12 / 2.14) and nothing at the home zoom
(4.38 against 4.34, before the play-zoom fade). With the play-zoom window, at home in the
taiga the fade saves GPU time (on 4.26 / 4.41 ms against off 4.57 / 4.51: fewer leaf cards
shaded). The CPU side is one layer-1 ray per frame up to zoom 30 and three global parameter
writes only when a value changes.

## Per-frame idle and drag work removed (2026-09-15)

What changed (branch `review/perf-medium`): the invisible tilt-shift quad under the camera
and its per-frame raycast plus DoF write are deleted; `handle_zoom()` skips its size lerp,
cursor correction and offset update when the camera is already at its target; drag-and-drop
and the measure tool record the latest pointer position on input and raycast at most once
per frame in `_process` (drag-and-drop's `_process` now runs only while dragging);
`WaterRippleRegistry.flush_disturbances()` is the single owner of the water uniform push
(once per frame while anything is submerged, one cleared push after the last exit, silent
otherwise, freed bodies pruned); weather and volume-overlay `_process` loops run only while
they have work; the grid drag highlight writes its parameters only on change; the token
input gate checks hover and event type before the permission lookup; the drop indicator
poses a prebuilt landing circle and rebuilds its dotted line only when the token moved more
than 1 mm.

Measured (coordinator, 2026-09-15): Sandy Clearing via `tests/test_play_level.tscn`,
1920x1080 pinned with override.cfg (which also disables vsync; `root.gd` does not run in the
test scene, so `settings.cfg`'s vsync flag is not applied there), Home pose, 2 static
tokens, B/A/B in one session (branch, main, branch), samples with `elapsed_s` 6-44 (idle)
and 49-78 (a held drag started through the bridge with edge pan disabled), primitives
identical across runs (24,543,623 idle, 24,546,111 drag). The GPU was shared with desktop
applications at 40-70% utilization throughout, so wall-clock frame time drifted by more
than the changes could move it:

| Run | idle frame_ms | idle process_ms | idle camera_update_ms | drag frame_ms | drag camera_update_ms | drag grid_overlay_ms |
|---|---|---|---|---|---|---|
| B1 branch | 15.38 | 17.13 | 0.024 | 14.79 | 0.013 | 0.013 |
| A1 main | 13.15 | 15.89 | 0.035 | 13.85 | 0.027 | 0.011 |
| B2 branch | 12.88 | 15.43 | 0.025 | 12.98 | 0.015 | 0.016 |

Reading: B1 versus B2 (same build) differ by 2.5 ms, which is the session's drift, so the
wall-clock columns cannot resolve sub-millisecond CPU savings on this GPU-bound scene, and
this section claims no frame-time win from them. The camera monitor is the one stable
signal: 0.035 -> 0.024/0.025 ms idle and 0.027 -> 0.013/0.015 ms during a drag, consistent
across both branch runs, which is the idle-zoom skip. The other changes remove work that
was demonstrably redundant (per-event raycasts collapsing into one per frame, uniform
pushes with nothing submerged, ImmediateMesh rebuilds with nothing moved) and were verified
behaviorally at runtime (drag, drop indicator, water, undo) rather than by frame time.
Method note: the log now carries a `process_time_avg_ms` column (main-thread
`Performance.TIME_PROCESS`, no GPU or vsync wait) appended after the toggle columns; it is
the column to compare for CPU-side changes when the frame is GPU-bound or vsync-capped.
`Performance.TIME_PROCESS` covers `_process` callbacks only -- not `_input`/
`_unhandled_input`, `_physics_process`, tweens, or signal handlers -- so input-gate changes
need a different probe.

## Foliage backlight (2026-09-16)

Task 7 (commit af68909) added a `backlight` uniform to the wind foliage shaders, written
to Godot's `BACKLIGHT` built-in, and shipped it with `WindFoliage.PRESETS["tree"]["backlight"]
== 0.3` and the same for `"grass"` (`utils/wind_foliage.gd`); this section's decision then
changed both presets to 0.0. This section measures its frame-time cost and records the
shipped-value decision.

Setup: Sandy Clearing via `tests/test_play_level.tscn`, 1920x1080 pinned with
`override.cfg` (`aspect="keep"`, plus `display/window/vsync/vsync_mode=0` -- `root.gd`
does not run in the test scene, so `user://settings.cfg`'s vsync flag, which was `true`,
is never applied there; the project has no vsync override of its own, so the override.cfg
key was the only way to get vsync off for this scene), Home camera pose (zoom 13.85), F3
overlay open, GPU idle before the run (6% utilization, 47 C, 210 MHz) and then fully
occupied by this same Godot instance throughout (99%, 76 C, 1560 MHz) -- a single-process
load, not contention from another application. Two probe scripts written to
`user://` (`_bl_on.gd` / `_bl_off.gd`), each setting `backlight` to 0.3 / 0.0 on all 47
materials from `WindFoliage.collect_foliage_shader_materials(...)`, confirmed by their
return count every time. Sequence within one run: off, wait ~25 s, on, wait ~25 s, off,
wait ~25 s, on (held for the rest of the run while screenshots/logs were read). One
screenshot captured in each state, both at Home pose and again after zooming toward the
tree canopy (zoom 10.85).

`primitives` (24,671,017), `visible_primitives` (13,306,433), `visible_draw_calls` (849),
`shadow_primitives` (11,360,848), and `shadow_draw_calls` (311) were identical across
every sample in the entire run -- expected, since flipping a shader uniform does not
change geometry, and confirming the camera pose never drifted.

Samples (median `frame_time_avg_ms`, rows with `elapsed_s > 5` within each window,
excluding the transition frame at each toggle):

| Window | elapsed_s range | n samples | median frame_time_avg_ms |
| --- | --- | --- | --- |
| off (1st) | 5-24 | 74 | 9.855 |
| on (1st) | 27-49 | 86 | 9.805 |
| off (2nd) | 53-75 | 86 | 9.810 |
| on (2nd) | 78-160 | 322 | 9.800 |

Off average: 9.8325 ms. On average: 9.8025 ms. **Delta (on minus off): -0.03 ms** -- on
was marginally faster than off, i.e. the cost is not distinguishable from this session's
noise floor and is well under the 0.3 ms decision threshold.

Screenshots: at the Home pose, and again zoomed toward the canopy (zoom 10.85), the
off/on pairs were visually indistinguishable -- no perceptible rim-light/backlit-leaves
effect and no washed-out look either. The Home pose's foreground is dominated by two
large boulders with the canopy small and distant, and the sun angle at this pose does not
put much foliage into backlit silhouette, so 0.3 has no visible payoff here even though it
also costs nothing measurable.

**Decision: ship `backlight` at 0.0 for both presets.** The frame-time half of the rule
passed (delta far under 0.3 ms) but the visual half did not (no perceptible improvement at
the Home pose in either framing tried), and the rule requires both. `utils/wind_foliage.gd`
now sets `PRESETS["tree"]["backlight"]` and `PRESETS["grass"]["backlight"]` to 0.0; the
`BACKLIGHT` shader wiring, the uniform, and the existing tests (which only assert the
value is within 0..1) are unchanged, so a future re-measurement at a pose/sun angle where
the effect reads better can revisit the value with no code changes needed beyond the
constant.

**Addendum: a later verification at a canopy framing did find a visible effect.** A
follow-up measurement at zoom 14.85 (closer to the canopy than either framing tried above)
with `backlight` set back to 0.3 measured +2.2% foliage-band mean luminance from frames
saved to disk; frame time was not re-measured in that pass. The shipped constant stays 0.0
-- this result did not reopen the decision above -- but it is the number to start from if
this value is revisited: a real effect exists at close canopy framing, it was just too
small to see at the two poses this section originally tried.

## Tree trunk and rock decimation in the asset catalog (2026-09-18)

The "Real-map validation" finding above -- three tree species at 37k / 55k / 77k
primitives per instance are 65% of the map's scatter cost, and only lighter assets can
fix it -- was acted on in terrain-paint, not here: `tools/decimate_baked_catalog.py`
gained a `--material-pattern` flag, the FloraPaint catalog's `Wood_material_*` surfaces
were decimated toward 3,000 and `Rock_material_*` toward 300, and Sandy Clearing was
refreshed and re-exported. Leaf cards are untouched. The trunks floor out well above
3,000 (they are thousands of tiny twig islands that Collapse cannot merge): the three
trees are now 9,012 / 19,148 / 31,740 per instance, and the map's scatter load went from
19,170,768 to 9,473,704 primitives across the same 52,154 instances.

Measured in one session, `tests/test_play_level.tscn` through the validation bridge,
1920x1080 pinned via `override.cfg`, vsync off, RTX 3080 idle beforehand (1% utilization,
44 C), Home pose (zoom 13.85), 40 s windows, old and new `map.glb` swapped on disk and
reloaded with R in the same process, A/B/A order:

| Map | Budget | frame_ms | primitives | visible | shadow | visible draws |
| --- | --- | --- | --- | --- | --- | --- |
| Old | 24M (all instances) | 10.83 | 24,549,059 | 13,306,433 | 11,238,892 | 849 |
| New | 24M (all instances) | 8.90 then 8.66 | 10,776,490 | 6,527,062 | 4,245,698 | 849 |
| Old | 8M (default) | 5.71 / 5.86 | 9,877,485 | 5,314,192 | 4,559,565 | 805 |
| New | 8M (default) | 7.79 | 9,122,526 | 5,510,620 | 3,608,178 | 840 |

Two readings, and they are not in tension:
- **Same content, all instances shown: 2.0 ms faster (-18%)**, with visible primitives
  halved and shadow-pass primitives down 62%. This is the like-for-like effect of the
  lighter assets; the two New@24M samples bracket the Old sample in time, so it is not
  drift.
- **At the default 8M budget the new map is 2 ms slower**, because the budget is spent
  differently: the old map could only show 42% of its instances under 8M, the new one
  shows about 84%. Twice the grass and leaf-litter instances on screen is more
  alpha-tested fill (see "Grass no longer casts shadows" for why fill, not primitive
  count, is what dense card foliage costs). That is the fidelity the budget was meant to
  buy; a player who wants the old frame time gets it by lowering the slider, now with
  the trees intact.

Screenshots at the Home pose and two focused poses showed intact leaf cards, smooth
decimated branches and no double-applied displacement (the catalog trees carry
`DISPLACE` + `SIMPLE_DEFORM` modifiers, which the first version of the decimator would
have baked in twice). The old export is kept beside the level as
`map.glb.pre-decimate-2026-09-18`.

### Correction: the first decimation pass had deleted the trunks

The tree numbers in the section above (9,012 / 19,148 / 31,740 per instance, 8.90 ms)
were measured on broken assets. A plain Collapse toward 3,000 triangles on these
twig-heavy trunks spends its whole budget on the few large smooth islands: the trunk
island was crushed to nothing, two thirds of the twig islands were deleted, and the
wood surface area went UP (folded geometry) -- all while the triangle total looked like
a sensible result. Reported by the user as "the trunks are not visible at all, the
branches are". terrain-paint's `decimate_object_mesh` now prunes sub-pixel twig islands
(`--min-island-area 0.02`) and clamps the Collapse ratio (`--min-ratio 0.5`); the
catalog was restored from its pristine backups and re-run. Corrected assets: 18,635 /
25,554 / 22,713 triangles per tree, trunks intact (verified by island analysis against
the backup and by screenshots in-game), scatter total 9,499,495 primitives. Home pose
with every instance drawn, same setup as above but a separate session so not directly
comparable in absolute terms: **8.09 ms**, 11,267,232 primitives, 6,563,904 visible,
4,699,598 shadow. The thinning A/B below was run on the broken trees; its delta is a
fill effect on grass and is unaffected, but its absolute numbers carry the missing
trunks. The pre-fix export is kept beside the level as
`map.glb.pre-trunkfix-2026-09-18`.

### Final assets vs. original export, same session (2026-09-18)

The like-for-like number for the finished catalog work (rocks to 300, trunks pruned and
clamped, the three 99-card grass clumps thinned), against the untouched export from the
same morning, in ONE session: final map loaded first, original swapped in and reloaded
with R, final swapped back and reloaded, 24M budget applied through a probe after each
load so every instance is drawn, 1920x1080, vsync off, GPU idle beforehand.

| Pose | Original export | Final export (A, then A again) |
| --- | --- | --- |
| Home (zoom 13.85) | 10.63 ms, 24.5M prims, 13.3M visible, 11.2M shadow | 8.06 / 8.10 ms, 11.3M prims, 6.6M visible, 4.7M shadow |
| Grass field (12, 0, 16) | 10.22 ms, 27.2M prims, 13.1M visible, 14.2M shadow | 7.26 / 7.28 ms, 11.9M prims, 6.0M visible, 5.9M shadow |

**-2.5 ms at Home (-24%) and -2.9 ms at the grass field (-29%)**, with the two final-map
legs agreeing within 0.04 ms, so none of it is drift. Identical instance sets in every
row (52,154), so the difference is the assets alone. At the default 8M budget the final
map now shows about 90% of its instances instead of 42%, so a player on defaults sees
denser foliage at a similar frame time rather than the same foliage faster.

## Grass card thinning in the asset catalog (2026-09-18)

Follow-up to the decimation above, aimed at fill rather than primitives. Measured from
the glb's real triangle areas, Sandy Clearing's grass amounted to 63 "layers" of
alpha-tested card area per unit of ground, and three species (`FP_Grass_043/044/045`,
99 single-quad cards per clump, ~1,400 instances each at 2x scale) were 33 of those
layers from 12% of the grass instances. terrain-paint's catalog tool gained
`--max-cards`, which keeps an evenly spaced subset of a clump's cards; those three
species went 99 -> 33 cards, the map's grass card area 63 -> 42 layers, and scatter
primitives 9.47M -> 8.91M. Same measurement setup as the section above (one session,
old/new `map.glb` swapped and reloaded with R, 1920x1080, vsync off, 24M budget applied
through a probe so every instance is drawn), A/B/A order, plus a second pose focused on
the grass field at (12, 0, 16):

| Pose | Map | frame_ms | visible primitives | shadow primitives |
| --- | --- | --- | --- | --- |
| Home (zoom 13.85) | pre-thin | 8.98 | 6,527,062 | 4,245,698 |
| Home | thinned | 7.85 then 7.86 | 6,116,410 | 4,245,698 |
| Grass field (zoom 13.85) | pre-thin | 8.12 | 4,295,662 | 5,199,686 |
| Grass field | thinned | 6.95 then 6.94 | 4,016,614 | 5,199,686 |

**1.1 to 1.2 ms faster at both poses (-13% / -14%)** for a 6% drop in visible
primitives, which is the fill signature: the saving is card area, not geometry. Grass
already casts no shadows, so shadow primitives are byte-identical. Screenshots at the
grass-field pose before and after are near-identical at play zoom; the thinned clumps
read very slightly sparser. `FP_Grass_039` (50 cards) is the next candidate if grass
fill needs to come down further. The pre-thin export is kept beside the level as
`map.glb.pre-thin-2026-09-18`.

Two observations from this session that are not about the assets:
- The first attempt hung the game: ~26 s into logging at the Home pose, the process
  stopped responding to Windows messages and to the bridge, spun two cores with the GPU
  at 0%, and the perf log stopped. No error was printed. Killed and relaunched, the
  identical map, pose and budget then ran clean for 90 s at the default budget, 90 s at
  24M, and through the whole A/B/A after that. Not reproduced, so not diagnosed; noted
  here so a second occurrence is recognized as a pattern rather than a one-off.
- After an R reload in `test_play_level.tscn`, the default-budget density came up lower
  than on the initial load (3.6M visible primitives at the Home pose after reload vs
  5.5M on first load, same map, same budget), for both maps alike. It did not affect
  the 24M comparisons above, which re-apply the budget explicitly, but it means
  default-budget numbers taken after an R reload are not comparable with first-load
  ones.

## Authored scatter rebuilds (2026-09-26)

`AuthoredScatter` rebuilds single 10 m cells while a brush paints (see
`docs/ARCHITECTURE.md` "Authored scatter"). Measured on temperate forest, the densest
biome, on a 200 ft map; CPU numbers headless unless marked, render numbers from a real
Vulkan window while another application held the GPU at 80-99% (so frame times are not
usable, and the GPU figure is an in-run ratio, not an absolute).

| What | Cost |
| --- | --- |
| Worker: regenerate one fully painted cell, all species (`ScatterRegen.run`, 790-850 rows) | 48-57 ms, one thread (T2 measured about 36 ms on a quieter machine) |
| Worker: one halo-only cell (relation species only) | 2-7 ms |
| Four-cell dab (radius 3.5 m at a cell corner) | 16 one-cell jobs, 360-400 ms serial; at most 4 run at once |
| Main thread: apply one dense cell (821 rows) into a fully painted map, with grow-in split | 2.5-3.8 ms |
| Main thread: full budget re-plan over the map (999 nodes), skipped while under budget | 5.9 ms |
| Main thread: `build_all` of the whole painted map (30,763 rows, 999 nodes), species resolved | 95-100 ms (real render and headless alike) |
| Main thread: resolve one species after its scene loaded (duplicate + wind material) | up to 10 ms (resolved one per frame) |
| Main thread: resolve a whole biome synchronously, cold (25 asset GLBs) | 0.9-2.1 s (real render; why species load on threads) |
| End to end, real render, species warm: four-cell dab request -> first cell applied / last / grown in | 20 ms / 155 ms / 373 ms |
| End to end, real render, first dab right after the biome is registered (loads in flight) | first apply 254 ms, settled 1.25 s |
| GPU: `grow` instance uniform in the wind shader, fully painted map, interleaved A/B (n=145 each) | 5.079 ms with, 5.109 ms without: no measurable cost |

The main-thread apply stays a few milliseconds because only the rebuilt cells' nodes are
built and the density budget is re-planned map-wide only when the map is (or becomes) over
budget; `FoliageBudget.plan` thins every species by one ratio, so over budget there is no
cheaper correct update than the full re-plan. A cell painted exactly edge to edge also
regenerates its eight neighbors in full: their instances within one sample step of the
edge read the repainted samples through the bilinear lookup. A brush dab rarely lines up
with cell edges, so this only matters for rectangular fills.

Refuted while measuring: a fresh MultiMesh filled with `set_instance_transform()` does not
stall on a GPU readback in the real renderer (200 MultiMeshes x 30 instances: 1.7-2.8 ms
per-instance calls, 1.8-3.0 ms through `MultiMesh.buffer`, real render; 0.9-1.4 ms and
1.1 ms headless). An early 7.4 s `build_all` was the probe waiting on 25 threaded GLB loads
it had just started, not the build.

## First-use pipeline compilation in authoring (2026-09-26)

The first forest stroke on a fresh map stalled for three frames. The pipeline monitors
(`Performance.PIPELINE_COMPILATIONS_*`, logged per frame) located it: MESH compilations
jumped 3 -> 21 -> 33 in the frames right after the biome was picked, before any species had
resolved or been drawn. They are load-time compilations: the first palette GLB to load
compiles the pipelines of its imported materials, and all 180 built-in species share the
same 30 (preparing the whole palette afterwards compiled none). SURFACE compilations
(14 -> 26, the wind shader's) followed at the first draw of the new cells.

Fix: authoring loads the whole palette from the moment a map opens
(`AuthoredScatter.prepare_biome()` for every palette biome in
`AuthoringController._open_async`), and the loading screen waits for the first species
(at most 2 s) plus three frames, so the one-time mesh compilations land under it; every
resolved species is drawn once, invisibly, for two frames (`PipelineWarmer`: one instance
at a thousandth of its size just under the ground at the view center, a real chunk node so
the shadow and cull settings match), which moves the surface compilations to resolve time,
one species per frame. The rest of the palette resolves in about 4 s at one species per
frame with no frame over 25 ms after the first two. Real render, 1920x1080, vsync on, GPU
not contended in these runs (median 14 ms), the same session order for before and after:

| First stroke on a new bare map | Before: worst frames | After: worst frame |
| --- | --- | --- |
| Temperate forest, stroke starts with the pick (worst case) | 115, 46, 49 ms | 23 ms, no compilations |
| Same, Godot shader and pipeline caches disabled via `override.cfg` | 103, 71, 93 ms | 27 ms |
| Alpine meadow right after (pipelines already shared) | 44 ms | 36 ms |
| Opening the map (loading screen up) | not recorded | 130, 36, 50, 103 ms compile frames under the loading screen |

The NVIDIA driver's own shader cache stayed on (it cannot be disabled per process without
touching the user's system), so a first-ever run on a clean machine is slower than the
"caches disabled" row; the earlier ~550 ms report was not reproduced. The alpine stroke's
remaining 36-44 ms frames are species resolution and cell rebuilds, not pipelines.

## First-launch graphics warm-up (2026-09-29)

On a cold shader and pipeline cache (first launch, a new engine, a GPU driver update), a
map's first load compiled the wind, ground and water shaders and their pipelines on the main
thread: single frames of 3.45 s and 4.3 s on Metal, long enough for macOS to mark the window
"Not Responding". Remeasured here (no warm-up, all caches cleared, forest map): 4635.1 and
4574.1 ms worst frame.

The fix is a "Preparing graphics" screen before the title screen (`GraphicsWarmupScreen`,
`Root.State.WARMING_UP`; policy and helpers in `utils/graphics_warmup.gd`). (Since 2026-11-09 it
runs behind the title instead and the state is gone: "First launch behind the title" below.) It
does the compile work once, in three phases, each arranged so the main thread never waits on it:

- **COMPILE**: one covered shader per frame, `load()` plus `get_rid()`. Spatial and
  canvas_item shaders start their compile on the WorkerThreadPool; starting all of them in
  one frame cost a 510 ms frame, so it is one per frame. A `texture_blit` shader
  (`texel_copy_blit`) compiles synchronously on whichever thread asks: 475-490 ms of main
  thread in every run, so COMPILE only loads it and the BUILD worker compiles it
  (`GraphicsWarmup.compiles_on_worker`).
- **BUILD**: one `Thread` collects the samples (terrain, water and foliage representatives,
  from the real builders: asset loads and material builds included) and creates a
  RenderingServer mesh for each. `mesh_create_from_surfaces` waits for the mesh's pipelines on
  the calling thread, so those waits happen on the worker. (Since 2026-10-31 the sources and the
  samples run on several threads: "Structure shaders in the first-launch warm-up" below.)
- **DRAW**: each built sample drawn for a frame, invisibly, in a SubViewport set up like the
  game world (camera, light, environment, MSAA, debanding), through `PipelineWarmer`, which
  covers the draw-time variants. A pipeline is keyed by the framebuffer format as well as the
  shader and vertex layout, hence the matching setup.

**Skip rules** (`GraphicsWarmup.should_run_for`): `--warm-graphics` after `--` forces it.
Otherwise it never runs headless, in the editor binary, or on the Compatibility renderer, and
it runs when the key in `user://graphics_warmup.cfg` differs from `GraphicsWarmup.cache_key()`.
The key hashes the engine version, the rendering method, the OS version, the GPU and (on
Windows and Linux) its driver, and the source of every covered shader and every file it
includes. On macOS Godot reports no driver information; the Metal compiler and its caches
belong to the OS, so the OS version stands in for the driver there, and a macOS update re-runs
the warm-up. On Windows and Linux an OS update also re-runs it, one extra warm-up that costs
time only. A new shader must be listed as
covered or excluded (AGENTS.md "Adding Features", **New shader**; a test enforces it).

### Measured (Apple M1 Max, macOS 26, Godot 4.7.2, Metal 4.0, Forward Mobile)

Vsync on, all caches cleared before each cold run: `user://shader_cache` plus
`com.apple.metal`, `com.apple.metalfe` and `com.apple.gpuarchiver` under
`$(getconf DARWIN_USER_CACHE_DIR)org.godotengine.godot`. Every launch opened a 1280x720 window.
Plain launches stay at that size. The render-job harness (`tools/render_jobs/run.gd`, run with
`--warm-graphics`) resizes the window to 1920x1080 at `RJ| started`, during BUILD. So in harness
runs, COMPILE ran at 1280x720, and DRAW and every map load ran at 1920x1080.

Machine state, all on 2026-09-30 EDT. "In use" means the user was using the machine (video
playback); those runs were taken before 20:30. "Idle" means it was left alone: 20:30-20:46 and
21:10-21:11. "Unrecorded" marks the first runs (19:53-19:57), whose state was not noted and
which are treated as in use. "Instrumented" marks runs with temporary per-frame prints and
timers in the screen (since reverted); they are diagnostics, not budget measurements. Every
number is a worst frame (ms) per run. The budgets were 250 ms per warm-up phase and 600 ms per
map load.

| What | Worst frames (ms) | Machine |
| --- | --- | --- |
| COMPILE, harness, before the fix | 487, 480; instrumented 489, 479 | unrecorded |
| COMPILE, harness | 18, 19, 27, 24, 23, 28 | in use |
| COMPILE, harness | 15, 25, 14, 15, 33, 19, 14, 15, 22, 18, 13, 13 (last 3 with weather disabled) | idle |
| COMPILE, plain launch (no harness) | 1588, 666, 1257 | in use |
| COMPILE, plain launch (no harness) | 888, 942, 1317, 748, 937 | idle |
| First frame, plain launch, warm-up skipped (not forced, editor binary) | 828.4, 808.8 | idle |
| First frame, same timer, warm-up forced | 785.1 | idle |
| BUILD, harness, before | 214, 305; instrumented 565, 400 | unrecorded |
| BUILD, harness | 492, 308, 94 | in use |
| BUILD, harness | 160, 456, 412, 342, 212, 45 | idle |
| BUILD, harness, window resize disabled | 39, 41, 41 | in use |
| BUILD, harness, window resize disabled | 40, 39, 40 | idle |
| BUILD, plain launch (no harness) | 18, 18, 19 | in use |
| BUILD, plain launch (no harness) | 9, 16, 10, 11, 28 | idle |
| DRAW, harness, before | 22, 22; instrumented 24, 24 | unrecorded |
| DRAW, harness | 21-27 (n=18) | in use and idle |
| DRAW, harness, weather warmed (reverted) | 905, 815, 699 | unrecorded |
| load_bare after the warm-up, before | 560.4; instrumented 839.0, 577.2 | unrecorded |
| load_bare after the warm-up | 706.8, 693.2, 739.3, 690.9, 784.8, 677.1 | in use |
| load_bare after the warm-up | 708.5, 706.8, 674.7 | idle |
| load_forest after the warm-up, before | 724.4 | unrecorded |
| load_forest after the warm-up | 768.5, 892.7, 505.0, 898.8, 725.1, 904.5, 800.6 | idle |
| load_forest after the warm-up, weather disabled | 566.6, 681.8, 683.7, 769.8 | idle |
| load_forest after the warm-up, weather warmed (reverted) | 1069.8, 647.2, 646.4 | unrecorded |
| load_forest, no warm-up (cold) | 4635.1, 4574.1 | idle |
| load_bare, warm caches | 422.0 | unrecorded |
| load_bare, warm caches | 418.6, 422.1, 419.8 | idle |
| load_forest, warm caches | 419.4, 419.3, 416.4 | idle |
| load_forest, warm caches, weather disabled | 408.8, 410.6 | idle |

The "first frame" rows come from a scratch SceneTree script, not committed. It loads the main
scene and times every main-loop frame from the first, so the title screen is up when the
warm-up is skipped. Two load_forest runs (800.6, and weather-disabled 769.8) ran their warm-up
in a separate plain launch before the harness load. All the others warmed in the same process.
The 769.8 run's log does not record the weather flag. Its pipeline totals do: 21 surface and 0
draw compiles, the same as both warm runs with weather disabled. Every run with weather on had
2 draw compiles.

The whole warm-up takes 9.7-10.9 s through the harness (n=18; BUILD is almost all of it) and
9.2-12.1 s in a plain launch (n=8).

What the rows mean:

- **COMPILE** met its budget **under the harness only**, once `texel_copy_blit` moved to the
  worker. The worker then spent 700-750 ms on that shader with no main frame over 30 ms. Every
  plain launch, which is what a player gets, misses 250 ms in COMPILE (666-1588 ms in use,
  748-1317 ms idle). The cause is the cold first window frame (below), not shader work.
- **BUILD**'s spike was the harness, not the warm-up. It came right after `RJ| started`, every
  time, which is when `run.gd` resizes the window to 1920x1080 and repositions it, and BUILD
  happens to be running at that moment. With those three lines disabled, BUILD is 39-41 ms; with
  no harness, 9-19 ms. Nothing was changed for it.
- **Quitting during BUILD hung for good** (found while measuring: still alive 60 s after
  `--quit-after`, with the main thread in `pthread_join` and the worker waiting on the
  RenderingServer). The worker's RenderingServer calls wait for the main thread to flush them,
  so `_exit_tree` now calls `RenderingServer.force_sync()` until the thread is done. Such a
  quit now exits. The worker checks for the cancel after the texture_blit compile and between
  samples, but not inside the sample collection itself. A quit in the middle of collecting
  still waits for it to finish: 17 s wall clock for the whole run in the one measured case,
  which was before the post-compile check was added.
- **DRAW** never came near its budget, so the planned mitigation for it was not needed.
- **A plain launch's first window frame costs about 0.8 s on a cold cache, with or without the
  warm-up.** With the warm-up skipped (editor binary, not forced) and every cache cleared,
  frame 1 is 828.4 and 808.8 ms, while the title screen comes up. That frame compiles 1 canvas,
  2 surface and 1 specialization pipeline. The same timer with the warm-up forced gives
  785.1 ms (2 canvas). In a normal launch the warm-up screen's own tracker counts that frame as
  COMPILE's worst (666-1588 ms in use, 748-1317 ms idle; 2 canvas and 2 mesh compiles). With
  the warm-up's 3D viewport disabled it is still 716 and 757 ms (in use; the screen's 2D overlay
  still drew). So the warm-up does not cause it. It is the first draw on a cold Metal cache,
  and it is over 250 ms either way. It hides from the screen's tracker when a SceneTree
  script drives the launch, as the harness and the scratch timer both do. In the forced
  scratch run, the timer saw 785.1 ms in frame 1, but the tracker reported a COMPILE worst of
  33 ms.
- **Map loads after the warm-up miss the 600 ms budget**: 675-785 ms bare and 505-905 ms
  forest, against 4.6 s without the warm-up and a ~420 ms floor with warm caches (that floor is
  the load itself, not compiles). Part of the gap above the floor is attributed. First, the
  weather: `WeatherRenderer` builds rain, snow and wind `GPUParticles3D` on every map load,
  and none of their shaders is warmed. With weather disabled, cold-after-warm-up load_forest is
  566.6-769.8 ms, still over 600 in 3 of 4 runs (warm 408.8, 410.6), and the load adds 3
  `ParticlesShaderRD` entries to `user://shader_cache`. Second, two `SceneForwardMobileShaderRD`
  entries appear even without weather. They are not identified yet (the cache files are
  binary). The rest is spread over the load's first frames: frame 2 is 682 ms cold against
  228 ms warm with only +1 canvas and +2 surface pipelines, so on Metal some of the cost is
  not counted by the pipeline monitors.
- **Warming the weather in DRAW was tried and reverted.** The screen instanced a
  `WeatherRenderer` in `%WarmupViewport`, called `setup()` and `apply_weather()` with rain,
  snow and wind at 1.0, and held DRAW for 8 drawn frames. It did move the weather out of the
  load: the load then added 0 draw compiles, against 2 before. But DRAW gained two main-thread
  frames of 452-905 ms in every run (worst 905, 815, 699 ms; DRAW 1375-1416 ms in total, against
  a 21-27 ms worst before). The load's worst frame did not improve (1069.8, 647.2, 646.4 ms).
  Its time in frames over 100 ms fell from 1583-2037 ms (the idle runs before) to 1151-1368 ms,
  saving 0.4-0.7 s, while DRAW's two stalls cost 1.3-1.4 s. That is a net loss, and it freezes
  a screen that has to stay responsive. The stalls are most likely the particle process shaders
  compiling on the main thread (not confirmed). Building the weather on BUILD's worker was not
  tried. It may not help, because the worker's RenderingServer calls only run when the main
  thread flushes them. The machine state for these 3 runs was not recorded.
- **load_bare before and after the fixes are not an A/B.** The before values (560.4, 577.2,
  plus 839.0 instrumented) and the after values (675-785) come from different sessions with
  different instrumentation and machine load. The ranges overlap, and no in-run A/B was done,
  so they show neither a regression nor an improvement.
- **"7 RIDs of type Texture were leaked"** at exit comes from the harness's map-load runs, on
  `main` as well as on this branch, with the warm-up or without it. It is not from the
  warm-up.

Not measured: an exported build (no export templates installed locally; the skip rules differ
there, since the editor rule no longer applies), Windows and Linux. The relaunch check
(`load_bare` 422.0 ms with the caches kept, no `GraphicsWarmup:` lines) proves the editor-binary
skip only. The marker skip is covered by `test_graphics_warmup.gd` and has not been seen in a
real launch.

## Structure shaders in the first-launch warm-up (topic warmstruct, 2026-10-31)

Opening the Structure or Village tool compiled the structure shaders' pipelines in the frames that
followed (`StructureWarmup`, hitches2 and hitches3), and a player's first run has no Godot shader
or pipeline cache yet. `StructureWarmup.warmup_samples()` is now a fourth source of the graphics
warm-up's samples (`GraphicsWarmup.sample_sources()`): one triangle per structure shader (wall,
roof, style wall, style roof, pane, ornament, lantern, glow, water; a bare `ShaderMaterial`, since a
pipeline does not depend on uniform values), the modeled stone (an `ORMMaterial3D` with albedo,
normal and ORM textures, triplanar) and the two yard materials (`StructureMaterials.dressing_*`).
They are built on the BUILD worker, which waits for their pipelines, and drawn in DRAW. The
vertex layout is the real one: the triangle is made by `StructureGeometry.surface_arrays` (the
function a building's surfaces use, now public) and the yard layout is vertex, normal, color,
index; `test_structure_samples_have_the_real_layouts` compares both with a built inn. The
session's own `StructureWarmup` now draws that triangle too: it had no tangent, so the layout it
warmed was not a building's.

Procedure. `jobs/warmstruct_profile.json` (new; `hitches3_profile` cut to the tool open and the
first two places) run with `--warm-graphics`, after `wait_title`, in a fresh user folder each
time (`%APPDATA%/TTSim_warmstruct` deleted, so Godot's shader and pipeline caches start empty;
the NVIDIA driver's own cache stays on, as in the 2026-09-26 pass). 1920x1080, vsync off after
the load, wind frozen, RTX 3080 shared at 35 to 42 percent, P3 before each run; idle worst 10.5 to
11.1 ms in every run (the noise floor), no drift. `hitches.gd` now also prints the count of
frames over 25 ms. Warm-up times come from the screen's own `GraphicsWarmup:` lines.

| Fresh folder (first launch) | Before (2 runs) | After (3 runs) |
|---|---|---|
| Tool open, worst frame | 1041.7, 931.4 ms | 71.0, 68.3, 67.3 ms |
| Tool open, frames over 25 ms (over 33) | 18 (11) in the run that printed it, 16 over 33 in the other | 1 (1), 1 (1), 2 (1) |
| Tool open, jank | 5360 ms in one run | 69 to 77 ms |
| First building placed, worst frame | 1351.8, 1127.8 ms | 53.5, 55.2, 53.0 ms |
| Warm-up screen, total | 9470 ms (COMPILE 1048, BUILD 8397, DRAW 21) | 16855, 17071, 16785 ms (COMPILE 994 to 1041, BUILD 15741 to 15977, DRAW 46 to 49) |
| Warm-up screen, worst frame | 3 frames over 100 ms | 2 to 4 frames over 100 ms (worst 86 to 110 in BUILD) |
| Second place (warm) | 16.3, 16.4 ms | 15.9, 15.8, 16.0 ms (no change) |

What the before frames were: five tool-open frames of 875 to 931 ms, one per first draw of the wall,
roof, ornament, style-wall and style-roof shaders (the units' logs put them in the frames after
`masonry:wall`, `tile:roof`, `leaf:ornament`, `plaster:wall` and `thatch:roof` were drawn; the
make units cost 0 to 2 ms, so it was the pipelines of the draw), and a 1.1 to 1.35 s frame four frames
after the first place (a building's tangent layout, which the session warm-up did not draw). All of
it is gone. What is left in the open is one frame of 64 to 71 ms: the make unit of
`boards:wall`, the planks surface baked on the main thread in a fresh user folder (64 ms; 8.5 ms
with the bake cache a used folder holds). Not moved: it is texture work, not a pipeline.
The remaining first-place frame of 53 ms (it was 91.4 ms with everything warm) is the one
round 3 left unidentified.

The price was the screen: 17 s instead of 9.5 s on a first launch (BUILD on one worker: the ground
0.4 s, water 1.4, plants 4.9, buildings 8.1, collecting the samples 1.8; the worker waited for each
heavy shader about 0.7 s, one after another). The main thread was not blocked: its worst frame in
BUILD was 86 to 131 ms.

**Concurrent BUILD (warmstruct2, 2026-10-31).** The sources and the samples now run on several
threads (`GraphicsWarmupScreen._build`): the texture_blit compile and each sample source start at
once, a thread each (the plants source is the long one, 1.4 s; the others are done in 0.2 s), then
`build_workers` threads (a thread per two logical processors, 2 to 8) take the samples from one
queue and call `mesh_create_from_surfaces`, so the driver compiles several pipelines side by side.
The rendering server accepts that (no errors, 26 of 26 built, every run), except the dummy renderer
of a headless run, whose storage is not safe to allocate in from several threads
("Initializing already initialized RID"); headless runs (the tests) go one after another.
Fresh folder, `-- --warm-graphics`, same machine and procedure as above, the screen's own lines:

| Fresh folder | 467514a3 (1 thread, 2 runs) | Concurrent, 8 threads (3 runs) |
|---|---|---|
| Warm-up screen, total | 16361, 16855, 17071, 16785 ms (4 runs) | 5571, 5642, 5714 ms |
| COMPILE | 994 to 1041 ms | 979, 1007, 1000 ms |
| BUILD (collecting, then building) | 15290 to 15977 ms (1687 + about 13500) | 4540, 4583, 4662 ms (1434 to 1459 + 3105 to 3183) |
| BUILD, main thread's worst frame | 86 to 110 ms | 103, 100, 107 ms |
| DRAW | 46 to 49 ms | 49, 49, 49 ms |
| Tool open, worst frame | 71.0, 68.3, 67.3 ms | 69.0, 67.8, 67.3 ms |
| Tool open, frames over 25 ms (over 33) | 1 (1), 1 (1), 2 (1) | 2 (1), 1 (1), 1 (1) |
| First building placed, worst frame | 53.5, 55.2, 53.0 ms | 47.8, 51.3, 50.5 ms |
| Second place (warm) | 15.9, 15.8, 16.0 ms | 15.7, 16.0, 16.4 ms |

The screen takes 5.6 to 5.7 s instead of 16.4 to 17.1 s, below the 9.5 s it took before the
structure shaders were added. Nothing in the tool-open or first-place frames moved (the same 67 to
69 ms make unit of `boards:wall`). Sweep of the thread count, one run each (screen total): 2 threads
9.8 s, 4 threads 7.0 s, 8 threads 5.7 s, 16 threads 4.9 s, but 16 gave a 211 ms main-thread frame
in BUILD (87 ms at 8), so the cap is 8. What is left is COMPILE (1.0 s), the plants source's
collecting (1.4 s, nothing else runs then) and the compiles.

Dropping samples (idea 2) was probed by taking the whole structure source out at 8 threads:
4.35 s against 5.7 s, so all 12 structure samples together cost 1.3 s now, and the 12 are 12
different pipelines (9 shaders, the modeled stone, two yard materials that differ in transparency),
so none is a duplicate, and five of the shaders were measured above to cost a 875 to 931 ms frame
each when left out. Not pursued.

Warm start (the shared `TTSim` user folder, every cache filled, one run each): the tool open is
unchanged, 37.1 ms and five frames over 25 ms before, 37.6 and five after (31.6 to 37.6), and the first
place 91.4 ms before and 56.3 after. So with warm caches the shader work was already cheap and
the 31 to 37 ms frames are something the screen's draw does not cover; they are not in the fresh-folder
runs, whose user settings are the defaults, and the difference between the two folders was
not isolated (a settings-dependent pipeline variant is the first suspect).
The gain is for the first-ever launch, which is the case the warm-up exists for.

The screen's feedback. It already showed a bar (`LoadingOverlay`, `PHASE_WEIGHTS`); the line
under it was one fixed sentence. It now says what is happening (`GraphicsWarmupScreen.status_for`):
"Starting shaders: 12 of 40", then "Gathering plants", then "Compiling buildings: 5 of 26" (the
group is the sample source: the ground, water, plants, buildings), then "Drawing a first frame".
The bar's weights were 0.2, 0.7 and 0.1 against measured shares of 6, 92 and 0.3 percent; with the
concurrent BUILD (5.7 s: COMPILE 1.0, BUILD 4.6, DRAW 0.05) they are 0.18, 0.80 and 0.02, and the
collect share of BUILD 0.3 (collecting took 1.4 s of 4.6). The build threads share one queue, so the
built count tracks time; collecting is almost all the plants source, so the bar sits at 0.75 of the
collect share for about a second, with "Gathering plants" under it, and then moves on. A capture during BUILD (`jobs/warmstruct_boot.json`) shows the title, the bar a third
full and "Gathering plants".

## First launch behind the title (topic firstlaunch, 2026-11-09)

Audit S6: a first launch spent about 17 s on the warm-up screen before the title and ended it
with a 3.8 s frozen frame. Procedure: exported debug builds (ttscatter has no release DLL, so no
release export), RTX 3080, 1920x1080 windowed, vsync on, lane held; each run in a fresh user
folder (named by an `override.cfg` beside the exe, which an exported build reads) with a fresh
NVIDIA driver cache (`__GL_SHADER_DISK_CACHE_PATH` set for the child; the driver wrote its files
there), so every run is a true first launch; four runs per arm, alternated. Times are the boot
trace's (since the engine started). The trace's launch watch (`--boot-trace`, `launch` in
`boot_trace.jsonl`) records every frame from Root's first with the mark before it, its draw time
(`frame_pre_draw` to `frame_post_draw`) and the pipeline compiles in it.

Where the time went before (probe run, n 1): a 2.1 s frame before the warm-up's first frame
(the screen's scene load: its scripts reach the play web, so the main thread compiled them while
BootPrecompile had done 2 of its 13 roots); the warm-up, 14.1 s (COMPILE 1.8, BUILD 12.3 = collect
4.3 + build 7.9 on 8 threads, DRAW 0.05); then 3.78 s between the screen leaving the tree and the
title's first frame, whose own draw took 46 ms. Freeing the 46 samples' materials waited for the
engine's background pipeline specializations (94 over a launch): a probe that kept the materials
handed over in 18 ms. The warm-up's 5.6 s in the section above was taken with the NVIDIA cache
warm; with it empty the same work takes 14 s.

The change:

- **The title comes first.** Root decides the warm-up (`_warmup_pending`), shows the title,
  and BootPrecompile loads the warm-up scene first on its worker (`BootPrecompile.first`,
  `first_loaded`) before the play web; then `_start_warmup` adds the screen with its bar hidden
  (`background`). `Root.State.WARMING_UP` (6) is gone.
- **Doors that need warm caches wait.** `change_state` to PLAYING or AUTHORING off the network
  (`Root.waits_for_warmup`), host, join and resume go through `Root._when_warm`: the bar shows
  over the title (`show_progress`) until the warm-up is done, then the latest asked action runs.
  If a door had stopped BootPrecompile (the new-map dialog does), the wait restarts it, else the
  main thread compiled the rest on entering authoring (a 5042 ms frame in a dev probe; the fix is
  not re-measured in a window).
- **The samples' materials are kept** (`GraphicsWarmup.keep_materials`) for the session and
  released in `Root._exit_tree`; freeing them with the script statics at exit hung the quit.
- **`IdleThrottle.busy`** holds the 15 fps unfocused cap off during the warm-up. Its collect and
  build phases flush RenderingServer calls once a frame, so behind an unfocused window COMPILE
  and collect took twice as long (3.6 and 8.7 s against 1.8 and 4.3 s, dev probes, n 1).

| True cold launch, n 4 each, median (range) | Before (main d5839419 + trace) | After |
|---|---|---|
| Title drawn | 22982 ms (22684-23088) | 4646 ms (4467-4650) |
| Warm-up done | 19341 ms (19066-19465) | 19668 ms (19520-19781), behind the title |
| Worst frame of the launch | 3641 ms (3618-3647) | 228 ms (225-233) |
| Frames over 100 ms | 9 (7-9) | 8 (7-9) |
| Time in frames over 100 ms | 6737 ms (6609-6919) | 1293 ms (1186-1446) |
| Pipeline compiles, launch | canvas 3, mesh 126, specialization 94 | canvas 7, mesh 126, specialization 94 |
| Second launch, title drawn | 3410 ms | 3327 ms |

The title is on screen 18 s sooner and the window never freezes for more than a quarter
second. What is left over 100 ms: four COMPILE frames of 131 to 225 ms (the warm-up viewport's
first draws, 69 to 129 ms of draw), the BUILD-start frame of 214 ms
(`WindFoliage.wind_shaders` on the main thread), the title's first frame (156 ms) and one or two
BUILD frames of about 105 ms. A first launch's engine start is also about 1.2 s slower than a
second's (first autoload at 3257 against 2077 ms: the engine's own shaders into an empty shader
cache, inferred).

Same look: a home-view capture pair (`--warm-graphics --full`, fresh folders, the same
`settings.cfg` in both) has the same mean level (66.322), a mean absolute difference of 0.248 and
no pixel over 8 levels. First use after the warm-up, one run each, before and after: structure
tool open 679.0 and 698.2 ms worst frame (second worst 255.5 and 272.7), first building placed
36.8 and 34.8 ms. The tool-open frame was 67 to 71 ms on 2026-10-31 (table above): a regression
from elsewhere, the same in both arms. A first map open right after the title is not comparable
between the arms (after, it includes the wait under the bar). A dev probe's first map view after
the warm-up drew a 525 ms frame with 2 canvas, 17 surface, 3 draw and 13 specialization compiles:
some draw-time variants are still uncovered, with no before pair.

Not verified: macOS (Metal, Forward Mobile, where the warm-up began), a minimum-spec GPU, AMD or
Intel drivers, a release export, the water, fire and weather first-use hitches on their own, and
a host, join or resume clicked during the warm-up in a real window (unit tests only). The 80
pipeline compiles per map load and the 1,500 Controls rebuilt per play load (audit S7 and S8)
are untouched.

### The doors during the warm-up, and the drain (topic firstlaunch2, 2026-11-09)

The doors were clicked in a real window during a true first launch: exported debug builds, a
fresh user folder and NVIDIA cache per run (the driver wrote its two files there every run),
1920x1080 windowed, RTX 3080 idle before each run, lane held, one run per case. The clicks are
`DoorTrace` (`utils/door_trace.gd`, off unless `--boot-trace-doors=<plan>`; loaded only then):
real mouse events at each control's center through the window's input path, so the bar's sheet
takes a click as it would. Steam was not running, so Host, Join and Resume end in the "Steam is
not running" answer on the title, which is what a player without Steam sees.

**A defect: the hand-over froze for 4 s.** A door that waited ran at the end of DRAW, and the map's
entry froze: 3992, 4107 and 4083 ms frames (Play, Edit map, New map). Marks put the whole wait in
`_level_play_controller.setup` and `_game_map.setup` (3837 ms from "table in the tree" to "table
set up"; 11 ms when the same click came 10 s after the warm-up). It is the engine's background
pipeline compiles: DRAW's draws ask for about 94 specialized pipelines, which compile on the
WorkerThreadPool after the draw, and the first main-thread call that waits for one of the pool's
tasks waits behind all of them (the same queue the old hand-over's material frees waited for).
The compile counters move when a compile is asked for, not when it ends (no change after DONE in
a probe), so no monitor shows the queue. The fix (`GraphicsWarmupScreen._drained`): after the
last draw DRAW posts a probe task to the pool and finishes only once it has run (the pool runs
tasks in the order posted), then waits DRAIN_SETTLE_MS (400 ms) and posts a second one for what
was still running; it never blocks and gives up after 20 s. The drain takes 3.9 to 4.1 s on a true
first launch, so the warm-up is done at about 23.5 s instead of 19.5 s, still behind the title.
The bar moves through it ("Finishing shaders"; DRAW's share by time, PHASE_WEIGHTS now 0.11, 0.66,
0.23 from the cold shares). A waiting door now runs before the screen is freed, and the screen
goes a frame later, so its free and the map's entry are not one frame.

| Door (clicked 1.5 s after the title unless said) | End | After the click | Worst frame from the click | Over 250 ms |
|---|---|---|---|---|
| Host | title, "Steam is not running" | 20.1 s (3.0 s after done) | 232 ms | 0 |
| Join (a code no room has) | the card's answer | 17.7 s (1.0 s after done) | 218 ms | 0 |
| Resume (a saved session over test_map) | title, "Steam is not running" | 19.6 s | 217 ms | 0 |
| Play test_map | the table loaded | 19.8 s (2.3 s after done) | 428 ms (the map's first view) | 2 |
| Edit map test_map | authoring open | 20.1 s | 457 ms (the map's first view) | 3 |
| New map (Generate, Create a second later) | authoring open | 20.0 s | 701 ms (the dialog's load at the click) | 4 |
| Play twice, 0.2 s apart | the table, once | 19.8 s | 424 ms | 2 |
| Host, then Play 1 s later | Host's answer: the bar's sheet took the second click | | | |
| New map, then the window closed 4.5 s later | quit | 1.76 s from the close to the exit | | |
| Play at DRAW's start (the race before the end) | the table | 6.7 s | 424 ms | 2 |
| Play the frame after done (the race after) | the table | 2.7 s | 429 ms | 3 |

Before the fix the Play, Edit map and New map rows were 3992, 4107 and 4083 ms. The hand-over
frame itself is now 180 to 385 ms against 261 to 308 ms for the same entry 25 s after the title.
What is left over 250 ms in those runs is the map's own first view (the scatter's or the
swatches' frame, 395 to 458 ms, 3 to 7 draw-time compiles in it, the same with no warm-up wait)
and, for New map clicked that early, the dialog's load waiting for BootPrecompile's in-flight
script (663 to 729 ms; boot2's known immediate-click cost, 4 s before). The bar showed 0.1 to
0.66 s after the click (0.66 s when the click came before the warm-up's screen was loaded) and
moved 285 to 331 times; its longest still stretch is the plants gathering, 3.5 to 3.8 s. No error
in any log (each map's load prints the 24 known `_image_compress_bc_func` lines of an exported
debug build).

**First map open after the warm-up, before and after (true cold, n 2 alternated).** The before
arm is main d5839419 with the launch watch added (its warm-up ran before the title); both open a
new 100 ft temperate forest map (valley, seed 1234) through the dialog 25 s after the title
(`--boot-trace-idle=25 --boot-trace-cold=...`):

| | Before | After |
|---|---|---|
| Sheet dropped after Create | 1330.9, 1330.5 ms | 1337.6, 1328.2 ms |
| Cover settled | 4478.8, 4477.1 ms | 4476.9, 4466.9 ms |
| Worst frame of the open | 396, 398 ms | 395, 399 ms |
| Frames over 100 ms (time in them) | 4 (1116, 1106 ms) | 4 (1149, 1130 ms) |
| The entry frame | 275, 276 ms | 309, 308 ms |
| Compiles over the whole launch | cv16+me141+su61+dr3+sp132 | the same |
| Worst frame of the whole launch | 3584, 3621 ms | 395, 399 ms |

No new pop-in: the same compiles land in the same first-view frames in both arms (cv2+su14+dr3+sp10
in the swatches frame). The entry frame is 33 ms longer after (draw 175 against 138 ms), not
explained. Water, fire, weather and the structure shaders' first uses were not compared here.

A final run of the doors on the shipped code (the screen freed a frame after the door ran, n 1
each) measured the hand-over frame ("title left the tree") at 187 ms for Play, 248 ms for Edit
and 268 ms for New map, against 3992 to 4107 ms before the drain. The worst frames were 427,
452, 678 and 220 ms for Play, Edit, New map and Host. For New map the worst is still the dialog
load at 1.5 s, which waits for BootPrecompile's script in flight.

**The structure tool's open regression (bisected, not fixed).** The worst frame when the tool
opens, from the warmstruct_profile job with `--warm-graphics` and a fresh user folder each step,
was 68.4 ms at 5ace9494 (2026-10-31) and 707.6 ms at c6d842e0. A first-parent bisect over 120
commits (9 steps) lands on the merge 92f6a036 ("Merge main into tokenmesh"): 65.9 ms at its
first parent a6da2175, 698.9 ms at the merge itself. The 699 to 843 ms frame is always frame 0
of the open. On the merge's main side, boot2's 55e8cdd3 ("the first structure build loads
procgen's evaluator, settlement, props and ornaments") moved those scripts off the start-up
graph. BootPrecompile (57b1e363) lists them last in its ROOTS and compiles them only while the
title idles. The job opens its map soon after the warm-up, so they most likely compile on the
main thread when the tool opens. This has not been bisected inside the merge, and the open was
not timed after a long title idle. A fix would precompile those scripts on a worker once an
authoring map opens, if BootPrecompile has not finished them; it needs its own card and has to
be measured with this job. (It was not the scripts: see the next section.)

### The structure tool's first open (topic structopen, 2026-11-09)

The regression above was not a script compile. Measured in the warmstruct_profile procedure (a
real window, `--warm-graphics`, a fresh user folder per run named by a project-root
`override.cfg`, 1920x1080 pinned, vsync off after the load, RTX 3080 idle before each batch, lane
held), with probes added around the open: at main 5f2c32bf BootPrecompile had passed all 14 of
its paths by the time the map was asked for (1 s after the title), 173 procgen scripts were
cached before the tool opened, and not one `.gd` became cached during the open (a snapshot of
`ResourceLoader.has_cached` over every project script before and after). The same 692 to 716 ms
frame came with a 45 s title idle. Timing the rail click's parts put 666 to 700 ms in
`PaneStack.show_pane`, the Structure pane's first build, with no pipeline compile in it or in the
eight frames after. A headless split of that build: 649 ms is `StructureThumbnail.of` for the 100
served structures (a JPG decode, a square crop and a Lanczos scale to 80 px each, 3 to 9 ms), the
rest of the pane 22 to 46 ms. The cause is sysload's d12969c5 ("a tool's own pane ... built on
first show"), which reached tokenmesh in the merge 92f6a036: it moved the pane, decodes and all,
from the authoring open's loading into the tool's first open (inferred from the ancestry; a run of
d12969c5^ against d12969c5 was not made). The open's second long frame (256 to 304 ms, about 110
frames in) was StructureWarmup's `boards:wall` MAKE unit, 250 to 295 ms against 64 ms on
2026-10-31: the planks surface's three maps baked on the main thread in a fresh folder.

The change (`StructureTool.warm_ahead`, called beside the Paint swatches as an authoring open
begins): `StructureToolPane.warm_pictures()` makes every tile's picture at the pane's size, and the
first pick's place-strip picture, on a WorkerThreadPool group task (`StructureThumbnail.picture`,
the one maker of the image on either thread); the open collects them into the cache within the
load's frame budget before its sheet drops (`collect_ahead_async`). `StructureWarmup.
prebake_surfaces()` puts the planks on the prebake lane at `PRIORITY_AHEAD`, behind the maps the
load waits for. Nothing in the start-up script graph moved (test_boot_graph unchanged).
`StructureWarmup.ahead_enabled` is the in-run A/B switch the numbers below use (false is main's
behavior). Alternated runs, worst frame in ms:

| When the tool is first opened | Before | After |
|---|---|---|
| a: the map asked for 1 s after the title (it waits for the warm-up), tool 4 s after the map (n 4) | 720.8, 697.3, 693.6, 684.8 | 55.4, 56.6, 57.9, 53.8 |
| a: second worst frame of the open | 304.0, 269.7, 255.6, 261.1 | 20.9, 22.8, 22.0, 21.4 |
| a: the pane's first build | 700.5, 679.4, 675.8, 666.0 | 37.1, 37.4, 38.0, 36.6 |
| a: the `boards:wall` MAKE unit | 294.5, 264.4, 250.3, 255.6 | 1.0, 1.1, 1.0, 1.0 |
| b: 45 s at the title first, BootPrecompile long done (n 2) | 716.0, 703.8 | 55.5, 55.1 |
| c: the frame the map is ready, before the prebake lane could be idle (n 4) | 681.0, 684.5, 678.3, 685.3 | 55.7, 48.1, 43.0, 42.3 |
| c: second worst (frame 1 of the open in both arms; before also the 261 to 286 ms MAKE frame) | 267.6, 264.1, 261.3, 285.9 | 39.1, 36.6, 35.7, 36.8 |
| First building placed (case a) | 22.3, 19.0, 18.6, 18.6 | 20.2, 18.5, 20.4, 18.2 |
| First street and Dress (case a) | 604.5, 571.8, 576.4, 593.8 | 575.7, 569.9, 566.1, 576.9 |

The open is one frame of 54 to 58 ms (the pane's 37 ms build and the frame), against 67 to 71 ms
on 2026-10-31, and the rest of it stays under 23 ms. The first street and Dress keep their two
frames of 494 to 604 ms (the dress call itself, about 410 ms, then its bake): a separate cost,
not touched here. Same output: a digest of every mesh under the map after the street and Dress
(114 meshes, 295,468 vertices) has the same MD5 in all 12 runs of both arms, and the pictures a
worker makes are byte-identical to the main thread's (`test_structure_tool.gd`
`test_warmed_pictures_cover_the_panes_first_build`, which also pins that the pane's first build
after the warm makes no picture on the main thread: `StructureThumbnail.made_on_main`, a count,
not a time). The price: every authoring open decodes 101 pictures on workers (about 650 ms of CPU
spread over the pool while the map builds) and bakes the planks once per user folder (the bake
cache then holds them), and keeps about 2.5 MB of 80 px textures. Not verified: macOS (Metal) and
a minimum-spec machine, the Small tiles preference (48 px; warmed the same way, not timed), and an
open whose library serves more structures.

### Exported games and the surface bake (topic exportbake, 2026-11-09)

Every surface-bake number above came from editor-binary runs. An exported game cannot compress:
a scratch project exported with the 4.7.2 debug template gets `ERR_UNAVAILABLE` from
`Image.compress` for S3TC, ETC, ETC2, BPTC and ASTC, headless and windowed (RenderingDevice
present), while decompression of all of them works; this RTX 3080 samples BC (s3tc, bptc, rgtc)
but not ETC2 or ASTC. So before this card an export drew core's surfaces as the decoded RGB8 with
mips (normal RGB8 too), logged 27 errors per forest open, and the cache rejected those files on
the next launch. Measured with real exports (job run through an override.cfg autoload, since an
exported exe ignores `--script`), RTX 3080, 1920x1080, same settings.cfg (vsync off,
`idle_throttle=false`: an unfocused export is capped at 15 fps and its GPU clocks down, which
first read as 21 ms GPU frames), GPU idle (P8) before each batch; logs in
`docs/plans/handoffs/exportbake_files/`.

| 100 ft forest, valley 1234 | dev (editor) | export before | export after |
|---|---|---|---|
| ground arrays (16 layers, 1024) | BC7 / BC5 / BC1 / L8 | RGB8 / RGB8 / RGB8 / L8 | BC7 / BC5 / BC1 / L8 |
| texture memory (monitor) | 782.3 MB | 988.9 MB | 782.3 MB |
| video memory (monitor) | 895.6 MB | 1097.5 MB | 891.3 MB |
| cold open, sheet (n 3) | 2236-2290 ms | 1418-1471 ms | 1249-1306 ms |
| cold open, settled | 4091-4161 ms | 3341-3459 ms | 3168-3298 ms |
| second launch, sheet | 1247-1260 ms | 1436-1543 ms | 1242-1280 ms |
| second launch, worst frame | 243-247 ms (ground created) | 428-491 ms (ground created) | 375-390 ms (swatches) |
| maps re-baked per open | 0 (cache) | 24 of 32, every open | 8 heights once, then 0 |

The before export's cold open is faster than dev's cold one because it skips BC7 (2.1 s of lane
bake), but it pays that open on every launch, rewrites about 100 MB of cache each time and builds
its arrays from RGB8 in the "ground created" frame (+200 ms). test_map (played) shows the same
+206.6 MB of texture memory before and the dev figure after (911.7 vs 905.0 MB). GPU cost of the
uncompressed arrays, in-run A/B with the scatter hidden: dev BC 3.23-3.27 ms against RGBA8
3.37 ms; the before export RGB8 3.00-3.05 against BC 2.98 and RGBA8 3.08: +0.05 to +0.17 ms (2-5 %)
on this GPU, more where bandwidth is short (not measurable here). Look: export after against dev,
whole frame, mean abs 0.327 levels with 0.052 % of pixels over 2/255 (forest) and 0.277 / 0.027 %
(test_map), against 0.362 / 0.663 % and 0.335 / 1.024 % for the before export; read by eye the
same forest.

The fix: the export plugin `addons/surface_bake_export` bakes core's albedo, normal and ORM maps in
the exporting editor and adds them to the pack (`res://library_bake/`, 117 maps, 130 MB, 8 s
with a partly warm editor cache); `SurfaceStore.load_map` reads them first; a binary without a
compressor bakes an uncompressed fallback that its cache keeps (docs/systems/library.md). Price: the
Windows export grows from 247.5 to 383.8 MB, the zip (deflate) from 161.0 to 228.1 MB (+67 MB);
the pack still carries the albedo, normal and ORM WebP sources (about 34 MB, read today for the
cache key, the header checks and the pictures), which a pack-only key could drop (not done). Alternatives weighed: a Godot texture import of the core maps ships the same bytes
but breaks Route K's one loader path and adds about 150 maps to every fresh import; ETC2/ASTC
cannot be produced either and do not sample on desktop NVIDIA; a native BC encoder in ttscatter
would serve user libraries too but bakes different bytes from cvtt (a look change) and needs the
native build on three platforms. Not verified: macOS (Metal BC support; a GPU without it gets
Godot's decompress-on-upload, so no worse than before), a minimum-spec GPU, a release template,
CI's headless Linux export running the plugin (it ran in a headless Windows export here).

### The first view's draw-time compiles (topic firstview, 2026-11-09)

Audit S7: after the warm-up, a map's first view still compiled pipelines at draw time, on the
main thread, in the frame the player first sees the map: 3 in a new map (100 ft temperate
forest, valley, seed 1234) and 7 in a played one (test_map), inside its 395 to 458 ms frame.
They were not variants the warm-up's samples miss. They were the weather's rain collision.

**How it was found.** Dev runs in a real window (editor binary, `--warm-graphics`, RTX 3080,
1920x1080, caches warm, which changes compile times but not compile counts), a render-job probe
counting the pipeline compiles of each draw (`frame_pre_draw` to `frame_post_draw`) from after
the warm-up to the map's settled state. The counts matched the exported true-cold runs above:
cv8+me15+su61+dr3+sp38 for the new map, cv9+me12+su82+dr7+sp45 for the play load, and every draw
compile landed in one frame ("open: paint swatches warmed" and "load: scatter built"). The
attribution, step by step:

- Hiding every world mesh at the RenderingServer level and letting one new mesh signature
  (viewport, class, shadow, mirror, surface formats, material identity) through per frame: no
  draw compile at all (dr0, su62). The hiding itself removed them, so the frame mattered.
- Hiding everything but the ground (chunks, skirt, ring): dr3 again, in that frame. The ground's
  shaders and vertex format were the ones the warm-up had drawn (same Shader RIDs, format
  0x800001037 in both); drawing the warm-up's terrain samples again after the warm-up, in a fresh
  viewport set up like the warm-up's at 256x144 and at 1920x1080, compiled nothing.
- The level reflection probe's cull mask held at 0: still dr3.
- A dump of the world's render state against the warm-up viewport's showed the same viewport,
  environment and sun settings, plus two things the warm-up has not: the reflection probe and
  WeatherRenderer's `GPUParticlesCollisionHeightField3D` (follows the camera, renders whenever it
  moves, every visual layer). With its `heightfield_mask` held at 0: dr0 in both cases (new map
  cv8+me15+su62+sp35, play cv9+me12+su87+sp36).
- The same heightfield added later compiled nothing: rain started 2 s after the play load
  settled (the collision going in with it) and a level saved with rain (collision in from the
  load, two frames late) both gave dr0. So the heightfield's render, in the frame the map's meshes
  first drew, met surfaces whose pipelines were not compiled yet and compiled them itself (an
  inference from these runs; the engine's order inside a frame was not read).

**The change.** The heightfield exists only while rain or snow falls, the only particles that
collide with it (`WeatherRenderer._sync_rain_collision`): it goes in COLLISION_DELAY_FRAMES (2)
drawn frames after they start and leaves one particle lifetime after they stop. Without weather
the map's first view compiles nothing at draw time (both maps above, dev runs), and the
heightfield no longer renders the scene under it on every camera move. Same pixels: the
heightfield draws nothing and only stops rain and snow. Rain or snow starting adds it again
(dr0 in both runs above). Nothing was added to the warm-up, so its time and pixels are unchanged.

**The play load's Controls (audit S8).** A headless play of test_map, timed with node_added
and the boot trace's marks: 222 Controls enter the tree, 220 of them in the hand-over frame (80
ms headless), not about 1,500. The table's add_child (159 Controls, 158 of them the
GameplayMenu) takes 55.7 ms with everything else the table's nodes do in their _ready, its setup
(61: the HintBar's 36, an unnamed VBoxContainer's 15, the camera compass and a few small
panels) 11.2 ms. A lazy build cannot cut 50 ms, so nothing was changed. The 1,500 may count a
window run's or another path's Controls; this run had no tokens and drew nothing.

**Exported true-cold A/B.** Debug exports of main 5f2c32bf's WeatherRenderer (before) and the
change (after), each run with a fresh user folder (override.cfg beside the exe) and a fresh
NVIDIA shader cache (`__GL_SHADER_DISK_CACHE_PATH` with backslashes: with forward slashes the
driver ignored it and kept its warm cache), 1920x1080 window, n 4 per arm, arms alternated,
lane held. The new map opens 25 s after start (`--boot-trace-cold`, after the warm-up), Play
clicks at 25 s (`--boot-trace-doors=play@25`). "First view" is the frame the map first draws
("open: paint swatches warmed", "load: scatter built"); it was the worst frame of the open or
load in every run.

| Case | Arm | Draw compiles | First view, ms (mean) | Its draw, ms | Frames over 100 ms |
|---|---|---|---|---|---|
| New 100 ft forest | before | dr3 every run | 404.7, 404.0, 398.9, 408.9 (404.1) | 282 to 304 | 4, 4, 4, 3 |
| | after | dr0 | 395.6, 391.2, 414.0, 415.1 (404.0) | 281 to 297 | 4, 4, 3, 4 |
| Play test_map | before | dr7 every run | 445.9, 438.1, 428.4, 445.3 (439.4) | 300 to 319 | 4 each (2, 3, 2, 3 over 250) |
| | after | dr0 | 434.5, 432.5, 426.9, 432.3 (431.6) | 296 to 306 | 4 each (3, 3, 2, 2 over 250) |
| New 200 ft lakeshore | before | dr3 (3 runs) | 444.1, 439.9, 436.6 (440.2) | 294 to 297 | 3, 4, 3 |
| | after | dr0 | 437.9, 467.3, 422.2, 432.6 (440.0) | 284 to 297 | 3, 3, 3, 4 |

The draw-time compiles are gone on all three maps (the lakeshore map with water had the same
dr3 and needed nothing more), but the first view's frame did not get shorter: unchanged on new
maps, about 8 ms shorter in Play with overlapping ranges. The dr compiles were not that frame's
cost. Its draw takes 280 to 320 ms with or without them; the compiles left in it (su14+sp7 new
map, su32+sp23 Play) are surface and specialization compiles, which do not block the draw. What
the draw spends that time on is not attributed; it is the next lead for this frame. One before run of the lakeshore
map hung after "Applied map default environment" and was killed at 150 s (main's code, not this
change; log kept with the card's handoff). Every exported run logs 24 to 30 "_image_compress_bc_func
is null" errors from `SurfaceBake.bake` (the export has no BC or BPTC compressor), before and
after alike.

**Look and rain.** Home-view pairs, before and after, one user folder (so one settings.cfg),
dev runs: the new 100 ft forest map's mean level moved -0.000 of 255 (mean absolute difference
0.085, 0.011% of pixels by more than 2 of 255): same pixels. A level saved with rain moved +0.060
and a close view of rain started after load +0.021, the rest being where the random rain streaks
and the unfrozen wind put things; both read the same by eye. Rain started after load found no
heightfield before it and the RainCollision after it; its first 3 s had a worst frame of 21.1 ms
against 21.2 ms before (median 14.0 and 13.9 ms, warm caches), so the lazy heightfield costs no
hitch and needs no pre-warm. Whether the drops stop on contact cannot be seen in a near-top-down
still; the node and its settings are the same as before.

Not verified here: macOS (Metal, Forward Mobile), a minimum-spec GPU, AMD or Intel drivers, a
release export (no ttscatter release DLL), rain starting on a cold shader cache in an export, a
camera pan during rain while new meshes appear (the heightfield renders on every move then, as
before).

### The first view's frame, attributed (topic viewdraw, 2026-11-10)

The 400 ms frame firstview left unattributed is two different costs, one per kind of launch. Both
are the main thread compiling something the map needs the moment it first shows; neither is the
driver's own fixed cost.

**How it was found.** Debug exports of main 90685261 with the render-job tools packed (`tools/*`
dropped from the export filter for the measurement only) and a probe autoload added by the
override.cfg beside the exe (loaded from the worktree by absolute path, so probe changes need no
re-export). Per frame: wall, draw (`frame_pre_draw` to `frame_post_draw`), compiles, new
viewports, and with `--gpu-profile` the RenderingDevice's captured timestamps, CPU and GPU, every
viewport's render time measured so the `vp_begin_<rid>` stamps name the viewport; for the worst
frames a timeline of node_added events, phase points and BootTrace marks. Each run had a fresh user
folder and a fresh NVIDIA cache; a second launch in the same folder and cache is a player's later
launch (warm caches, and no warm-up: its key has not changed). New 100 ft temperate forest, valley,
seed 1234, through the dialog, RTX 3080, 1920x1080. Dev runs (editor binary, warm caches) do not
show it: their first view drew in 10.3 ms.

- **First launch** (first view 391.5 to 408.0 ms, draw 286 to 294): the draw is the first draw of
  GroundLookBake's two transparent 2D SubViewports, `LookBake0` 197.3 ms and `SteepBake` 82.4 ms
  CPU in "Render CanvasItems": their canvas pipelines (cv2) compiled at draw on the cold driver
  cache. The world's 3D passes took about 5 ms CPU. The warm-up compiles the bake shaders
  (COVERED_SHADERS), but a canvas pipeline is per render-target format, and the warm-up never drew
  into a transparent 2D viewport.
- **Later launches** (first view 375 to 403 ms, draw only about 30): the shaders compile again in
  every process, on the main thread, at first use (`Shader.get_rid()`; `load()` alone does not
  compile: loading all 52 covered shaders early changed nothing). The first view's 220 ms after its
  draw is GroundLookBake's `_on_baked` on `frame_post_draw` swapping in the looked shader twins
  (85, 65 and 68 ms); "load: ground created" (235 to 253 ms) is the plain ground, skirt and ring
  shaders (64, 44, 48 ms); the sheet frame (250 to 281 ms) the wind foliage shaders (25 to 30 ms
  each). The engine's own pipeline cache off changed nothing.
- Measured alternatives on a later launch: the full warm-up forced (`--warm-graphics`) gave a first
  view of 79.2 ms but runs 4 s behind the title every launch; `get_rid()` of every covered shader,
  one per frame on the main thread, 100.0 ms, costing 1272 ms over 52 title frames (worst about
  85 ms); the same on one thread, 94.7 ms (ground 45, sheet 140.5), 1304 ms on the thread with title
  frames of 34 to 70 ms meanwhile (their draw waits on the compile).

**The change.**

1. The warm-up's draw phase also draws `GroundLookBake.warm_viewport()`: a 16x16 viewport with the
   bakes' own flags (`bake_viewport()`, which the bakes now build through too, so the two cannot
   drift), a rect per bake shader and one per mass-stamp blend (multiply and add). The bakes'
   canvas pipelines compile there, behind the title.
2. A launch that does not warm compiles the covered shaders behind the idle title:
   `GraphicsWarmup.compile_behind()` (Root, once BootPrecompile leaves the tree) loads and holds
   them on the main thread and calls `get_rid()` on each on a low-priority thread. A door into a
   map stops it after its current shader (`stop_behind()` in `Root._ensure_table`); what is left
   compiles at first use, as before. Root's exit waits at most 1 s for it.

Not read from the engine source: that `Shader.get_rid()` may run on two threads at once (a lazily
made RID). The door stop keeps any overlap to one shader.

**Exported true-cold A/B.** Debug exports of main 90685261 (before) and the change (after), each
round a fresh user folder and NVIDIA cache launched twice (a: first launch, b: second launch, same
folder and cache), n 4 per arm, arms alternated, lane held, GPU at idle clocks, probe in both arms
with the idle throttle held off (a run's window may not have the focus), no `--gpu-profile`.
Milliseconds; "Open over 100" is the open's frames over 100 ms and their summed time.

| Launch | Arm | First view (mean) | Its draw | Ground created | Hand-over | Open over 100 | Sheet |
|---|---|---|---|---|---|---|---|
| First | before | 390.8, 391.8, 397.2, 398.8 (394.7) | 287 to 295 | 70.8 | 320.2 | 2, 709 to 723 | 1099 to 1143 |
| | after | 113.0, 113.2, 117.2, 109.1 (113.1) | 7.7 to 8.9 | 59.6 | 315.3 | 2, 420 to 435 | 806 to 859 |
| Second | before | 388.4, 380.7, 389.4, 377.6 (384.0) | 29 to 30 | 238.0 | 218.3 | 4, 1093 to 1111 | 1272 to 1315 |
| | after | 96.8, 95.5, 97.7, 94.5 (96.1) | 27 to 31 | 45.3 | 181.5 | 2, 312 to 324 | 760 to 797 |

The first view's frame is down from 384 to 395 ms to 96 to 117 ms on both launches (target under
150), with the same compiles in it except the two canvas ones. What is left in it is the process
part (the map install, WeatherRenderer and its particles, biome preparation, about 65 ms on a
second launch and 105 on a first) and on a second launch about 30 ms of draw.

The cost moved behind the title: on a first launch the warm-up's draw frame grew from 217 to 224
ms to 315 to 326 ms (the bakes' canvas compiles), and on a later launch the title's worst frame
while the shaders compile behind it is 81 to 91 ms (22 to 26 before), for about 1.3 s. Neither
blocks a door. Drawing the warm viewport a frame after the warm-up's samples would split the first
of these; not done.

**Look.** Home view of the new 100 ft forest map, before and after exports, first launch, full
size: the mean level moved -0.000 of 255 (mean absolute difference 0.082, 0.010% of pixels by
more than 2 of 255; the world viewport's own capture 0.000): same pixels, the looked ground bound.

**Left.** The hand-over frame ("title left the tree": the world viewport's first draw, 1920x1080)
is now the worst of a first launch, 306 to 319 ms with draw 167 to 179 ms and cv4+su2; on a second
launch 180 to 183 ms, draw about 40, cv4. Which four canvas pipelines compile there is not
attributed (the frame had no timestamp set in the probe). Not verified here: macOS (Metal), other
GPUs and drivers, a release export, Play of a saved map (the open path only).

## Mobile renderer hang (2026-09-26): one occurrence, not reproduced

macOS runs the Mobile renderer (`rendering_method.macos="mobile"`), so a load that hangs
under `--rendering-method mobile` would hang Mac players. One run did: `dressing_look`
under Mobile on `authoring-phase3` (working tree between 2e0401e and a8ea4bd, shader
include already final) stopped at its first map, a new 200 ft alpine meadow map, after
"Applied map default environment" and before `wait_ready` finished. The process was "Not
Responding" with its CPU time flat at about 20 s for 26 minutes: the main thread was
blocked in a wait (not spinning, not compiling). It survived because stopping the shell
task does not stop Godot on Windows; the render-job watchdog (`hang_s`) now kills such a
run and logs the step it hung in.

It was not reproduced. Same machine, RTX 3080, Mobile, all with plants:

| Branch | Runs | Result |
| --- | --- | --- |
| `authoring-phase3` d8e9064 | about 55 authored map opens (8 biomes, 100 and 200 ft, fresh process and repeated in one process), 9 Blender-map loads in play, 2 opened for dressing; `dressing_look` twice in full; Godot shader and pipeline caches disabled; window minimized during the load; three instances at once; the 2e0401e ground include swapped in | all loaded and drew |
| `main` 18c25b4 (the `testing` build) | 17 authored map opens, 4 Blender-map loads in play, 1 dressing | all loaded and drew |
| `authoring-phase3`, Forward+ | 17 opens, 4 plays, 1 dressing (one run alongside two Mobile runs) | all loaded |

Ruled out by those runs: the wind foliage shaders and `PipelineWarmer` under Mobile
(every run compiles and warms them), cold shader and pipeline caches, the ground shader's
dynamic `layer_count` loops (the P3-4 probe drew them under Mobile), MultiMesh counts at
full 200 ft density, GPU contention between instances. Not ruled out: a rare deadlock
between the main thread and the threaded palette loads (`load_threaded_get` in
`AuthoredScatter`, `WorkerThreadPool` waits) or a driver wait, which the flat CPU time
fits; a stack of the hung process would decide it, and no debugger was on the machine.
Not tested: real Mac hardware (Metal). `jobs/mobile_maps.json` is the regression check.

## In-game authoring: pinned performance pass (2026-09-26)

The pass owed before merging `in-game-authoring`: play-time cost of authored maps against
Blender maps, the ground shader and its parts, brush strokes and regeneration, the
authoring loading screen and palette memory, and load times.

**How.** RTX 3080 idle before the session (4 %, P8, 44 C, only desktop processes). Every
number comes from the render-job harness (`tools/render_jobs/run.gd`, a real 1920x1080
window, viewport 1920x1080 confirmed in every sample) with `override.cfg` pinning the
viewport (`aspect="keep"`, removed by the job at startup), vsync off at runtime
(`vsync_off`) for frame-time windows, default graphics settings (`shadow_quality` at its
default Soft Ultra for the session; the user's own settings file restored afterwards) and
the default 8M foliage budget. The new probe `tools/render_jobs/probes/perf.gd` samples
every frame between `start` and `stop`: wall-clock CPU frame time and the world
viewport's GPU time, reported as n / median / p95 / worst; `info` reads the world
viewport's render info and counts scatter MultiMesh instances; `mem` reads the engine
monitors plus the process working set; `play`, `author` and `dress` time a load. Debug
build. Test levels: `_perf_forest` (temperate forest painted at full density over a
whole 200 ft map, seed 1234, 31,305 rows) and `_perf_densest` (grassland meadow the same
way, 43,433 rows; the densest biome by rows: wetland 39,896, birch 31,894, alpine 30,992,
temperate 31,305, savanna 21,856, boreal 19,413, badlands 8,873); both deleted afterwards.

### Play-time frame time

Each level loaded in one process in the order forest, densest, deciduous, river, then
again in reverse; 8 s windows at the camera home (zoom 13.85) and at max play zoom (20).
GPU ms, median / p95 / worst (n), both rounds:

| Level | Instances (nodes) | Home: draws, prims | Home GPU r1 / r2 | Zoom 20: draws, prims | Zoom 20 GPU r1 / r2 |
| --- | --- | --- | --- | --- | --- |
| `_perf_forest` (authored) | 31,305 (1,015) | 717, 1.79M (shadow 438, 0.58M) | 5.12 / 5.66 / 6.27 (1398); 5.47 / 5.99 / 6.58 (1294) | 1,111, 2.66M (shadow 594, 0.75M) | 6.36 / 6.85 / 7.42 (1134); 6.50 / 7.04 / 7.63 (1104) |
| `_perf_densest` (authored) | 43,433 (1,002) | 595, 3.29M (shadow 146, 0.16M) | 5.32 / 5.82 / 6.44 (1329); 5.34 / 5.92 / 6.49 (1318) | 930, 4.77M (shadow 191, 0.20M) | 6.65 / 7.15 / 7.67 (1082); 6.67 / 7.16 / 7.70 (1075) |
| `deciduous_clusters` (Blender) | 11,267 (469) | 384, 0.81M (shadow 170, 0.49M) | 2.68 / 3.16 / 3.51 (2424); 2.71 / 3.19 / 3.58 (2407) | 559, 1.21M (shadow 227, 0.59M) | 4.36 / 4.85 / 5.46 (1591); 4.42 / 4.90 / 5.53 (1572) |
| `river` (Blender) | no scatter MultiMesh | 22, 46K | 1.24 / 1.67 / 1.86 (4493); 1.25 / 1.68 / 2.02 (4476) | 22, 46K | 0.93 / 0.94 / 0.95 (5517); 0.93 / 0.94 / 0.94 (5484) |

CPU frame time tracks GPU plus about 0.55 ms (forest home 5.67 / 6.21 / 9.03 ms, zoom 20
6.92 / 7.40 / 8.03 ms). Drift between rounds is 0.01-0.06 ms on every level but the forest
at home (+0.36 ms, same geometry), so read the forest's two rounds as its range. Both
authored maps sit under the 8M budget, so every instance is drawn (3.15M and 5.94M
instance primitives).

**Verdict: no authored-map overhead; cost follows content.** A fully painted 200 ft map
carries 2.8x (forest) to 3.9x (grassland) the instances of the Blender deciduous map and
costs about 2x its GPU time at home and 1.5x at zoom 20, i.e. somewhat less per instance.
The heaviest authored case is 6.7 ms GPU at max play zoom, 150 fps with vsync off. The
river level has no MultiMesh scatter, so it is a ground-and-water reference, not like
content.

### Ground shader

A new bare 200 ft map in authoring (grass base, no scatter), all toggles in-run and
interleaved (two repetitions), 5 s windows. The StandardMaterial3D is built from the ground
material's own albedo, normal and ORM textures at the same tile size and set as
`material_override` on the 64 chunks. Biome layers are painted straight into the document
masks and pushed with `update_biome_region`: 1 = the whole map one forest layer, 4 = four
surfaces (forest floor, pine duff, red sand, alpine grass) in quadrants meeting at the view
center, mix = the four in a 1 m checker at half density (the synthetic worst case), 0 = the
layer count forced to 0 (the bare-map path). Broad edge off = the shader hot-swapped
without its `apply_broad_edge()` call. Two runs of the same job (the StandardMaterial3D and
0-layer rows from the first, the layer and broad-edge rows from the second, whose 0-layer
reading, 2.00 ms home and 2.48 ms zoomed out, matches the first's within 0.02 ms). GPU ms,
median / p95 / worst (n), second repetition of each run (the first repetition ran up to
0.15 ms lower across its rows while clocks settled):

| Configuration | Home (zoom 13.85) | vs L0 | Full authoring zoom-out (52.4) | vs L0 |
| --- | --- | --- | --- | --- |
| StandardMaterial3D ground | 1.46 / 1.95 / 2.13 (2478) | -0.56 ms | 2.18 / 2.67 / 2.84 (1821) | -0.31 ms |
| Ground shader, 0 layers | 2.02 / 2.50 / 2.68 (1921) | -- | 2.49 / 2.98 / 3.46 (1631) | -- |
| 1 layer, whole view | 2.52 / 3.03 / 3.47 (1602) | +0.52 ms | 2.52 / 3.02 / 3.51 (1606) | +0.04 ms |
| 4 layers, quadrants | 2.45 / 2.96 / 3.43 (1637) | +0.45 ms | 2.54 / 3.03 / 3.54 (1599) | +0.05 ms |
| 4 layers, 1 m checker at half density | 3.74 / 4.28 / 4.90 (1140) | +1.74 ms | 3.25 / 3.75 / 4.23 (1294) | +0.77 ms |
| 4 layers quadrants, broad edge off / on | 2.36 / 2.47 (n 1698 / 1634) | broad +0.11 ms | 2.50 / 2.54 (n 1621 / 1593) | broad +0.04 ms |
| checker, broad edge off / on | 3.52 / 3.71 (n 1204 / 1147) | broad +0.19 ms | 3.13 / 3.23 (n 1330 / 1296) | broad +0.10 ms |

The ground shader is **1.38x** a StandardMaterial3D with the same textures at home, +0.56
ms (first repetition 1.31x, +0.43 ms), which confirms T3's ~1.4x on an idle GPU. A painted
layer adds about 0.5 ms at home whether one or four are bound; the checker worst case is
1.9x. The broad edge costs 0.04-0.11 ms on real paint (0.19 ms on the checker): cheap for
what it does to the look, keep. At full zoom-out the whole map is a small part of the
screen, so layers barely register there.

### Ground skirt, and a fix

At home the skirt is off screen (on/off identical within 0.02 ms). At full authoring
zoom-out it covered most of the frame and cost more than the whole map: GPU 2.48 ms with it,
1.24 ms without (three interleaved repetitions each, n about 1,620 and 2,830 per window).
More than half of the ring lies past the noise-stretched fade (alpha exactly 0) and still
ran every texture fetch. **Fix:** under `GROUND_SKIRT` the fragment computes the skirt alpha
first and discards pixels at 0 before any texture work; every fetch after it uses the
explicit gradients taken above it, so no helper lanes are needed. Measured in-run by
hot-swapping the shader, three interleaved repetitions of original / discard / off:

| Skirt at zoom 52.4 | GPU median / p95 / worst (n) |
| --- | --- |
| Original | 2.487 / 2.970 / 3.467 (1622); 2.484 / 2.970 / 3.477 (1622); 2.483 / 2.968 / 3.445 (1630) |
| Discard past the fade | 2.153 / 2.612 / 3.065 (1838); 2.169 / 2.628 / 3.092 (1820); 2.170 / 2.628 / 3.078 (1826) |
| Skirt hidden | 1.232 / 1.664 / 1.741 (2842); 1.247 / 1.677 / 1.752 (2836); 1.242 / 1.666 / 1.771 (2828) |

-0.32 ms, a quarter of the skirt's cost, and the two captures are bit-identical (every
pixel of the raw SubViewport equal). In play (fixed shader, painted forest, zoom 20) the
skirt costs nothing with the camera centered and 0.63 ms (edge, 4.14 vs 3.50 ms) to 0.70 ms
(corner, 3.31 vs 2.61 ms) panned to the map's edge. What remains is the full ground shader
over the faded part of the ring; cheaper shading there would change the look, so it stays.

### Authoring: strokes, regeneration, opening

Zoom 26, vsync off, 4 m brush at 6 m/s along a 156 m serpentine (26 s), each followed by its
regeneration tail (until nothing regenerates or grows). CPU frame time, median / p95 /
worst (n):

| What | CPU frame ms | GPU ms median |
| --- | --- | --- |
| Idle, bare map | 2.84 / 3.34 / 3.89 (1373) | 2.37 |
| Biome stroke (temperate forest) on the bare map | 3.76 / 4.46 / 6.09 (6895) | 3.22 |
| Its regeneration tail | 4.34 / 4.89 / 5.41 (105) | 3.82 |
| Idle, `_perf_forest` opened in authoring | 7.80 / 8.29 / 8.90 (508) | 7.10 |
| Thin stroke over the full forest | 7.51 / 8.18 / 12.32 (3453) | 6.95 |
| Its regeneration tail | 6.87 / 7.52 / 9.67 (62) | 6.29 |
| Biome stroke (grassland) over the full forest | 6.88 / 7.60 / 10.56 (3712) | 6.29 |
| Its regeneration tail | 7.03 / 8.00 / 18.33 (62) | 6.41 |

No stroke frame over 12.3 ms and no tail frame over 18.3 ms: strokes and their
regeneration stay smooth. Whole-map regeneration (a new temperate forest map growing its
starting cover while the palette resolves, vsync on): done 1.05 s after the loading screen
drops, frames 14.7 / 22.1 / 30.3 ms (176).

Opening a new 200 ft map (vsync on): loading screen 1.15-1.37 s over five opens, one frame
of 770-955 ms under it (the first frame of the new GameMap and the palette's shared
pipelines), then all 180 palette species resolve in 2.93-2.94 s at one per frame with no
frame over 30 ms. Opening `_perf_forest` for dressing (vsync off): loading screen 0.73 s,
palette resolved 1.24 s later.

### Memory

Separate processes, readings after the load settled. Static is Godot's allocator, video is
`RENDER_VIDEO_MEM_USED` (textures include render targets and the shadow atlas), working set
and private bytes from the OS:

| State | Static (peak) | Video (textures) | Working set (peak) | Private |
| --- | --- | --- | --- | --- |
| Title, fresh process | 173 MB (185) | 152 MB (92) | 628 MB (632) | 1,306 MB |
| Authoring open, all 180 species resolved | 218 MB (361) | 1,604 MB (1,474) | 897 MB (904) | 2,804 MB |
| Playing `_perf_forest` | 217 MB (481) | 1,481 MB (1,374) | 885 MB (949) | 2,793 MB |
| Playing `deciduous_clusters` | 208 MB (488) | 1,504 MB (1,419) | 778 MB (956) | 2,687 MB |

Resolving the whole palette costs about 100 MB of video memory over playing an authored map
with 25 species, and the same working set: not a concern. The authored map loads with a
lower static peak than the Blender map. Back at the title after any map (authored or
Blender alike) 750-870 MB of video memory stays allocated; not specific to authoring and
not investigated here.

### Load times

From the title, vsync on (as a player loads), first load in a fresh process, then four
warm loads in the same process, interleaved across the four levels:

| Level | Cold | Warm (4) | Worst frame, cold / warm |
| --- | --- | --- | --- |
| `_perf_forest` | 1,780 ms (1,676-1,783 over five fresh processes) | 1,260 / 1,264 / 1,279 / 1,281 ms | 611 / 167-173 ms |
| `_perf_densest` | 1,320 ms (first in process) | 1,307 / 1,318 / 1,320 / 1,346 ms | 250 / 243-248 ms |
| `deciduous_clusters` | 748 ms | 733 / 733 / 736 / 739 ms | 170 / 167-187 ms |
| `river` | 1,971 ms | 1,862 / 1,886 / 1,920 / 1,925 ms | 443 / 246-259 ms |

The one 580-630 ms frame on the first load of a process happens for Blender maps too
(627 ms on deciduous in its own process). Reloading while playing with vsync off takes
447 ms for the forest (356-368 ms deciduous, 1.5 s river), so most of the authored map's
1.27 s from the title is frames waited at 60 Hz: the loader polls threaded loads once per
frame and builds within `MapSourceLoader.FRAME_BUDGET_USEC` (8 ms) per frame, about 66
frames against deciduous's 29. **Verdict:** between the two Blender maps; acceptable. If it
matters later, a larger per-frame budget while the loading screen is up would cut roughly
0.3-0.5 s (not tried: it trades loading-screen smoothness and needs an A/B across runs).

## Sculpting (2026-09-26, P3-3a)

The height pipeline behind the Sculpt tool (no UI yet; see `docs/ARCHITECTURE.md`
"Authored terrain" and "Authoring Flow"). **How:** the render-job harness
(`tools/render_jobs/jobs/sculpt_pipeline.json`, probe `probes/sculpt.gd`), a real
1920x1080 window with a 1920x1080 viewport, vsync off, debug build, strokes driven through
`AuthoringEditor` over real frames on a new 200 ft temperate forest map (seed 1234, its
starting cover: 8.5k rows, the densest 10 m cell 424). The GPU was not checked for other
load, so absolute frame times are indicative; every comparison below was made in one run.
Frame times are CPU wall clock between frames; the per-part numbers are
`AuthoringEditor.last_*_usec`.

**Terrain: in place, not rebuilt.** 9 chunks under a 12 m brush, every sample nudged,
alternating one per frame (12 each, one run):

| Update | Call, median / p95 | Frame it lands in, median |
| --- | --- | --- |
| `rebuild_chunks` (new ArrayMesh per chunk) | 7.10 / 7.33 ms | 13.89 ms |
| In place (`queue_heights` + `process_heights`, `surface_update_vertex_region` of the edited rows) | 5.03 / 5.11 ms | 11.74 ms |

A 12 m brush covers whole chunks, so that is the smallest gain; the in-place cost follows
the edited samples (about 0.5 us each, normals and tangent included), a rebuild the chunks
touched (0.8 ms each). Per-frame terrain part during strokes, median: 3 m flatten 0.40 ms,
4 m raise 0.63 ms (rebuild: about 3.2 ms for its 4 chunks), 5 m 0.91 ms, 6 m smooth 1.20
ms, 8 m 2.33 ms, 12 m 4.26 ms (the 4 ms budget; the rest carries to the next frame). A 5 m
stroke on the map edge costs 3.95 ms instead of 0.91: the skirt refresh rebuilds the whole
ring every frame (about 3 ms, `build_skirt_arrays`); an in-place ring update would remove
it if edge sculpting turns out common.

**Collision: not per frame.** In the running game (not headless, where the same update is
0.4 ms):

| What | Median |
| --- | --- |
| `update_collision()`: the whole 245 x 245 `HeightMapShape3D` | 2.30 ms |
| One 41 x 41 chunk-sized shape on its own body (probe) | 0.07 ms |
| Per-chunk shapes, 64 in one body: the chunks under a 4 m / 8 m / 12 m brush | 1.86 / 3.89 / 3.89 ms |
| Per-chunk shapes, one body per chunk: same | 1.85 / 3.78 / 3.79 ms |
| `TerrainMeshBuilder.raycast` (CPU walk of the triangles), camera rays | 0.02 ms; 0.08-0.23 ms per stroke frame |

Per-chunk collision was rejected: an edited chunk cost about 0.45 ms whichever way the
shapes were grouped (six times the lone test shape; not explained further). The brush's
ray marches the document instead and agrees with the physics ray (200 random rays: same
point within 5 mm, same facet normal); the collision is rebuilt once when the stroke ends,
inside `end_stroke` (2.9-3.8 ms for 3-8 m strokes, 9.5 ms for 12 m, which also finishes
the leftover terrain and snapping work).

**Plants and props on the moving ground.** Snapping the densest cell (424 rows, every row
moved: Y, and the arc turn of normal-aligned species) takes 2.1 ms, about 5 us per row
with the transform upload (`move_rows`, no rebuild). Per stroke frame, median / p95: 4 m
1.22 / 1.68 ms (103 rows), 8 m 1.33 / 1.41 ms, 12 m 2.73 / 3.65 ms (352 rows; the 2.5 ms
budget, at least one cell per frame).

**Strokes.** Frame time median / p95 / worst (n), and the whole `flush()` median:

| Stroke | Frames | flush |
| --- | --- | --- |
| Raise, 4 m brush at 6 m/s, 43 m serpentine | 3.29 / 3.81 / 7.23 ms (2592) | 1.88 ms |
| Raise, 12 m brush at 4 m/s, 44 m | 11.60 / 12.70 / 15.88 ms (921) | 7.13 ms |
| Raise, 8 m, a 7 m hill (a capture fell mid-stroke) | 6.45 / 6.73 ms (720) | 3.73 ms |
| Lower, 5 m, a 3.5 m hollow | 3.95 / 5.51 / 7.67 ms (518) | 1.46 ms |
| Smooth, 6 m | 5.00 / 5.29 / 5.77 ms (1224) | 2.04 ms |
| Flatten, 3 m | 4.25 / 5.53 / 5.94 ms (623) | 0.78 ms |
| Tier stub, 5 m | 4.95 / 5.33 / 6.84 ms (605) | 2.56 ms |
| Raise, 5 m on the map edge (skirt refresh) | 7.63 / 8.01 / 9.09 ms (392) | 5.72 ms |

**Worst stroke frame: 15.88 ms** (12 m brush over the forest): dab 2.79, terrain 4.01 (16
chunks), snap 2.82 (350 rows), ray 0.14 ms, collision 0; the rest is the frame itself
(the forest renders in about 2-4 ms here). With the collision in the frame the same stroke
ran 13.4 ms median, 14.8 ms p95 (whole map rebuilt every frame, 2.4 ms) and 15.5 ms
median, 18.8 ms worst (per-chunk shapes, 4.3 ms). A capture during
a stroke costs about 1 s (the PNG save) and lands in that stroke's worst frame, so the
job measures strokes without one.

**Regeneration after a stroke** (reach + 2 steps, on workers): every stroke grew exactly
the instances it added and shrank exactly those it removed (the 7 m hill: 10 removed by
the slope rule, 0 regrown; smooth: 6 added; the tier stub: 31 removed), so no unchanged
plant pops. Tail frames median 2-5 ms, worst 20-27 ms for 3-8 m strokes and 38.7 ms after
the 12 m one (its 16 regenerated cells landing: the existing per-cell apply cost, see
"Authored scatter rebuilds").

**Camera.** Raising the ground top by 8 m used to move the picture 130 px at the home zoom
(69 px at zoom 26) because the near-plane guard scaled the camera's base offset, which is
not its view axis; it now moves back along the view axis: 0 px.

## Ground shader: 8 layers, rules, steep faces (2026-09-26, P3-4)

The layer table (8 slots), the automatic cliff and scree rules and the side projections on
steep faces (`docs/ARCHITECTURE.md` "Authored terrain"). **How:** render-job harness,
`jobs/perf_ground_layers.json` with the probes `ground_perf.gd` and `perf.gd`: 1920x1080
window, viewport pinned by a temporary `override.cfg` (removed by the job), vsync off, home
view (zoom 13.85), a new bare 200 ft map (no scatter), every configuration interleaved in
one run, 4 s windows, two repetitions. `std` is the StandardMaterial3D ground with the
base surface's textures (the reference: 0.84-0.95 ms in every window of the run, so no
drift), `old` the ground shader before P3-4 hot-swapped in (it reads none of the new
uniforms and draws the base alone), `new` the current shader. RTX 3080; the GPU was not
checked for other load beyond the stable reference. GPU ms, median of each window:

| Scene | std | old | new | new - old |
| --- | --- | --- | --- | --- |
| Flat bare map (0 layers on screen) | 0.84 / 0.92 | 1.40 / 1.44 | 1.67 / 1.69 | +0.26 ms |
| 4 biome grounds in quadrants (4 layers) | 0.91 / 0.94 | (1.40, base only) | 2.40 / 2.43 | +0.73 over flat |
| 8 painted surfaces in 3 m strips (8 layers) | 0.91 / 0.93 | | 2.13 / 2.14 | +0.46 over flat |
| 8 painted, 1 m checker at half weight over 4 biomes (worst) | 0.93 / 0.94 | | 3.24 / 3.25 | +1.57 over flat |
| 6 concentric tiers, 48 % of ground rays steeper than the side threshold | 0.93 / 0.95 | 1.53 / 1.55 | 2.25 / 2.26 | +0.72 ms |

**The trade.** The fixed cost of the machinery (rule check, per-vertex fields, the 8-slot
blend) is +0.26 ms at 1080p on flat, unpainted ground, the ground shader going from 1.6x to
1.9x the StandardMaterial3D. Real paint costs what the old shader's layers cost (a layer
present at a pixel costs its own fetches; the old 4-layer shader measured +0.45-0.52 ms for
1-4 layers in the pinned pass above). Cliff faces cost +0.72 ms when they fill half the
screen, which no real map does at the game camera; a typical tier or hill is a few percent
of the pixels. What that buys: rock faces with level beds instead of 4x stretched streaks,
scree, lips, and paint over all of it, with no toggle. Kept.

**What was measured on the way.** The first version stored all nine surface samples per
pixel (plus three per-projection samples each, and a large projection struct), as the
4-layer shader stored five: flat 2.26-2.31 ms (+0.85 over old), 4 layers 3.0, the checker
4.3-4.4, terraces 2.54. Register pressure, not fetches, since flat ground samples one
surface either way. The fix: a single-surface fast path, two passes for blends (heights
only to find the top score, then full samples of the surfaces in the band accumulated
directly), side-plane frames built lazily, and constant-index rule routing (a dynamically
indexed local array spills). Flat 1.76, 4 layers 2.46, checker 3.32, terraces 2.33. Then the
slot loops bounded by the `layer_count` uniform instead of unrolled to 8
(`SLOT_LOOP_END`; the sampler array index stays dynamically uniform): flat -0.02 to -0.07
ms, terraces -0.1, the rest equal (`jobs/perf_ground_ab.json`, `ground_perf.gd variant`).

**Sculpting with the rule fields and the sloped skirt** (`jobs/sculpt_pipeline.json`, same
procedure as "Sculpting" below; CPU frame time median, strokes as there). Recomputing the
curvature and steepness fields on every dab (a box mean 1.5 m around each dab rect) put 5-10
ms into each stroke frame (8 m hill 13.2 ms, 12 m 21.8), and the skirt, now 9 rings, cost
about 11 ms to rebuild per frame of an edge stroke (edge 5 m 19.7 ms). Now the fields are
recomputed once in `settle_heights()` (stroke end, undo, cancel) and the skirt is updated in
place for the boundary samples touched: 8 m hill 6.46 ms, 5 m hollow 3.98, 6 m smooth
4.94, 3 m flatten 4.04, 5 m tier stub 4.74, 5 m on the map edge 6.45 (terrain part 2.63),
continuous 4 m 3.63 (P3-3a: 3.3), continuous 12 m 11.89 (worst 32.9: the first edit of
the edge builds the skirt's vertex copy, about 20 ms, once per map). `end_stroke` now
carries the field pass: 6-20 ms for 3-8 m strokes, 44 ms after a 43 m long 12 m stroke; the
settling rebuild of the chunks it changed then spreads over the following frames within the
4 ms budget. Mid-stroke the cliff follows the live normals; scree and lip appear at the
settle, with the regenerated plants.

## Ground accents (2026-09-27)

Setup: RTX 3080, GPU checked idle first (`nvidia-smi`: 0 %, P8, 40 C), 1920x1080 window and
SubViewport through the render harness, vsync off, world-viewport GPU time
(`gpu` op, 3 s per sample, medians), in-run interleaved. A new 150 ft temperate forest map
(seed 1234) at the home view with two accents injected into the palette (moss 0.22 at 7 m,
grass 0.14 at 5 m; palette v5 was not installed yet), toggled with `accent_components` 0 / on
(scratchpad jobs `p37d/accents_perf*.json`).

| Configuration | Off (ms) | On (ms) | Delta |
|---|---|---|---|
| Home view with plants | 2.69 / 2.86 | 3.14 / 3.25 | +0.45 / +0.38 |
| Home view, scatter hidden (bare full-screen ground) | 2.03 / 2.07 | 2.61 / 2.63 | +0.58 / +0.56 |

- The shader with accents off costs what the pre-accent shader did (bare view 2.031 against
  2.034 for the previous commit's include swapped in, `ground_perf.gd shader`, second pair;
  the first pair sat in warm-up drift): nothing is paid until a biome lists accents.
- Most of the cost is drawing a second surface where patches meet the ground (the two-pass
  height blend at every edge pixel), not the mask: a variant whose mask draws a coarser
  pattern with more edge (one fetch, 50 % coverage) cost more (+0.73 / +0.75), and one whose
  loop runs without the mask (`share = 0`) cost +0.05.
- The noise was first the ground's hashed `value_noise` (four pcg2d hashes per octave):
  +0.68 / +0.64 / +0.65 on the bare view. The 32 x 32 lattice texture read with one bilinear
  fetch per octave took it to +0.56 / +0.58. Fetching all three octaves unconditionally
  instead of skipping the finer ones where the result is already decided measured the same
  or slightly slower (+0.60 / +0.60), so the early-outs stay. Dynamic indexing of the
  per-component weights was checked too (a constant-index variant: same cost).

## Ground shader: index layers (2026-10-13, ground layers G3)

The authored ground moved from eight weight-map slots to per-map Texture2DArrays read through
the document's own index maps (docs/systems/authored_terrain.md "Ground layers"). Measured
against the commit before it (09ec4bf, a `git worktree`), because the two shaders bind
different uniforms and cannot be hot-swapped in one run.

Setup: RTX 3080 (`nvidia-smi` at the start of each run: 26-42 %, P5-P8, 40-42 C), 1920x1080
window and SubViewport through the render harness, vsync off, world-viewport GPU time
(`perf.gd start` / `stop`, 4 s per sample, medians), scatter hidden (bare ground, the case the
shader owns). Runs alternated today, G3, today, G3, two samples each; every run also measured
the same view with the terrain hidden as its in-run reference (0.333-0.343 ms in all four
runs: no clock drift between them). Maps: a new 200 ft temperate forest (seed 1234), and
`_g3_multi`: forest with boreal taiga east of x = 0 and 14 surfaces painted in 5 m Voronoi
cells (scratch jobs `docs/plans/2026-10-11-ground-layers/_g3_perf.json`).

| Map, view | Today (ms) | G3 (ms) | Delta |
|---|---|---|---|
| One biome, home | 2.093 / 2.287 / 2.098 / 2.262 | 2.310 / 2.504 / 2.331 / 2.530 | +0.23 |
| One biome, zoom 5 | 1.948 / 1.943 / 1.929 / 1.954 | 2.217 / 2.220 / 2.224 / 2.238 | +0.28 |
| Two biomes + 14 painted, home | 2.811 / 2.809 / 2.843 / 2.831 | 3.503 / 3.481 / 3.519 / 3.501 | +0.68 |
| Two biomes + 14 painted, zoom 5 | 2.292 / 2.286 / 2.304 / 2.317 | 2.695 / 2.699 / 2.703 / 2.720 | +0.40 |

- The one-biome map is within the card's +0.3 ms target at both views (the probe measured
  +0.28 at home).
- The crowded map is not like for like: today drew 8 of its 14 painted surfaces and fell
  back cliff, gravel, pine_duff and cliff_basalt to other slots (warnings in its log); G3 draws
  every surface, so it samples more of them at the many multi-surface pixels.
- Hot spots for G3b (not optimized in G3): the candidate loops are unrolled over four entries
  with dynamic `layer_tile_m[cl[k]]` and `layer_flags[...]` reads and a compare-and-select merge
  per contribution (five per ground component, up to five components); the two ground
  gathers and the paint gather run at every pixel even where one biome and no paint cover
  the whole 2x2 (an early-out when the four corners agree); the accent loop now reads its
  layers and parameters by biome row (dynamic uniform indexing) instead of a bitmask over
  constant slots; the broad edge reads `biome_rules` again for its fine weights; and
  `update_ground_region` uploads all four index maps whole on every dab (a native copy, 0.6 MB
  on a 200 ft map; region blits would do on the largest maps).

### Broad edge: one tint map (2026-10-13, ground layers G4)

G4 replaced the broad edge's two RGBA8 slot maps (two B-spline fetches, then per slot a
`textureLod` of its layer's last mip) with one RGBA half-float tint map (one B-spline fetch)
and a per-layer color uniform. Indicative, same session, same harness as above (RTX 3080, 1920x1080, vsync off,
scatter hidden), on `_g4_multi` (the `_g3_multi` recipe: forest + taiga + 14 painted
surfaces) at home zoom, G3 (df389b1, a `git worktree`) against G4, two samples per run, runs
alternated G3, G4, G3, G4 (scratch job `docs/plans/2026-10-11-ground-layers/_g4_perf.json`):

| Run | Multi home GPU median (ms) | Ground hidden (ms) |
|---|---|---|
| G3 #1 | 3.248 / 3.514 | 0.339 / 0.343 |
| G4 #1 | 3.087 / 3.317 | 0.337 / 0.340 |
| G3 #2 | 19.754 / 20.296 (GPU contended: discarded) | 0.343 / 0.319 |
| G4 #2 | 3.234 / 3.334 | 0.328 / 0.339 |

- In the clean pair G4 is 0.16-0.20 ms cheaper; G4's second run (CPU times 20 % higher than
  its first, so partly contended) still sits at or under G3's first. Not slower, as the card
  required; a pinned measurement belongs to G3b.
- The CPU side of a stroke is unchanged in shape: the tint plane is recomputed over the dab's
  rectangle in GDScript (as the slot weights were) and the mirror refiltered whole in native
  code; the mirror is RGBAF (16 bytes per sample, 10 MB on a 200 ft map, against the two
  RGBA8 mirrors' 5 MB). The refilter of an 801 x 801 mirror measured 0.08 ms headless (RGBAF
  resize plus the half-float convert) against 0.06 ms for each of the two RGBA8 maps.

## In-game authoring phase 3: pinned performance pass (2026-09-27)

The phase 3 pass: authored maps with relief in play, the ground shader with the whole phase 3
feature set on screen, Sculpt and Paint strokes and their stroke-end work, and loading and
memory for a relief map against a flat one.

**How.** RTX 3080 checked idle before every job (`nvidia-smi`: 17 %, P8, 39-43 C, desktop
processes only). Render-job harness (`tools/render_jobs/run.gd`, a real 1920x1080 window,
viewport 1920x1080 in every sample) with `override.cfg` pinning the viewport (removed by each
job at startup), vsync off at runtime (`vsync_off`) for frame-time windows and on for load
times, the user's graphics settings unchanged (shadow quality 2, SSAO on, 8M foliage budget),
debug build. `perf.gd` samples every frame (CPU wall clock, world-viewport GPU time) and
reports median / p95 / worst (n). Test levels built with the real Sculpt and Paint tools at
human speed exactly as `jobs/phase3_judgment_set.json` builds them (150 ft, seed 1234: a
raised hill, a two-tier plateau with a Shift-smoothed ramp, a sunken hollow cut with Ctrl, a
track up the ramp in the biome's first path surface, a stone path across a tier edge and a
courtyard on the top tier, three props) and saved: `_p39_forest` (temperate forest, 4,503
instances in 515 nodes) and `_p39_badlands` (rocky badlands, 1,363 in 381); and flat twins,
`_p39_forest_flat` (4,689 in 527) and `_p39_badlands_flat` (1,418 in 386): the same new map,
paint and props with no sculpting. All four deleted afterwards. Jobs in the session
scratchpad (`p39/*.json`); `probes/sculpt.gd` now also reports end_stroke and the stroke's
tail by part.

### Play-time frame time

Each level played in one process in the order forest, forest flat, badlands, badlands flat,
deciduous, then in reverse; 8 s windows at the camera home (zoom 13.85) and at max play zoom
(20). GPU ms, median / p95 / worst (n), both rounds; CPU frame median:

| Level | Home: draws, prims (shadow) | Home GPU r1 / r2 | CPU | Zoom 20: draws, prims (shadow) | Zoom 20 GPU r1 / r2 | CPU |
| --- | --- | --- | --- | --- | --- | --- |
| `_p39_forest` (relief) | 491, 426K (217, 262K) | 3.17 / 3.76 / 4.14 (2088); 3.57 / 3.83 / 4.22 (1961) | 3.80 / 4.15 | 675, 574K (269, 299K) | 3.90 / 4.28 / 4.57 (1841); 3.93 / 4.31 / 4.63 (1817) | 4.39 / 4.45 |
| `_p39_forest_flat` | 512, 477K (219, 257K) | 3.81 / 4.21 / 4.49 (1875); 3.84 / 4.25 / 4.54 (1869) | 4.32 / 4.34 | 700, 632K (274, 294K) | 4.04 / 4.44 / 4.70 (1770); 4.08 / 4.48 / 4.76 (1755) | 4.57 / 4.62 |
| `_p39_badlands` (relief) | 233, 264K (129, 290K) | 2.83 / 3.41 / 3.77 (2234); 2.85 / 3.43 / 3.89 (2222) | 3.52 / 3.54 | 336, 348K (171, 360K) | 2.78 / 3.33 / 3.73 (2269); 2.80 / 3.36 / 3.71 (2251) | 3.46 / 3.50 |
| `_p39_badlands_flat` | 236, 270K (119, 253K) | 2.60 / 3.26 / 3.54 (2390); 2.63 / 3.27 / 3.55 (2373) | 3.22 / 3.25 | 342, 365K (162, 330K) | 2.50 / 3.04 / 3.41 (2465); 2.53 / 3.10 / 3.51 (2445) | 3.11 / 3.14 |
| `deciduous_clusters` (Blender, 11,267 instances) | 384, 805K (170, 486K) | 2.17 / 2.69 / 3.13 (2768); 2.19 / 2.72 / 3.13 (2755) | 2.72 / 2.74 | 559, 1.21M (227, 593K) | 4.06 / 4.47 / 4.75 (1755); 4.15 / 4.53 / 4.82 (1731) | 4.61 / 4.67 |

Drift between rounds is +0.02 to +0.09 ms everywhere except the relief forest at home (+0.40
ms, identical draws and primitives), the same pattern as the phase 2 pass's forest at home;
read its two rounds as its range.

**Verdict: relief costs little, and cost still follows content.** The badlands relief map is
+0.23 ms at home and +0.28 ms at zoom 20 over its flat twin while drawing 4 % fewer
instances: that is the ground shader's rock faces, scree and lips (below). The forest relief
map is cheaper than its flat twin (-0.27 to -0.64 ms at home, -0.14 at zoom 20): the face
and footing rules keep large trees off the tier faces and rims (186 fewer instances, 51K
fewer primitives at home), so the canopy fill that dominates a forest frame goes down. The
heaviest authored case here is 4.1 ms GPU median at zoom 20 (245 fps). Against phase 2: these 150 ft
judgment maps carry 4.5K and 1.4K instances where phase 2's fully painted 200 ft maps
carried 31K to 43K (6.4-6.7 ms at zoom 20 in that session), so absolute times are not
comparable; `deciduous_clusters` is the cross-session anchor and ran 5-19 % faster in this
session (2.17-2.19 against 2.68-2.71 ms at home, 4.06-4.15 against 4.36-4.42 at zoom 20).
Per instance an authored map costs more than the Blender map at home (the relief forest at
3.2-3.6 ms for 4.5K instances against deciduous at 2.2 ms for 11.3K): most of that is the
ground shader, which on these lightly scattered maps is the largest single cost.

### Ground shader

The relief maps opened in authoring, all configurations interleaved in one run, two
repetitions, 4 s windows. Views: the plateau (home zoom looking at the two tiers, courtyard,
track and ramp: 14.7 % of the ground rays steeper than the side-projection threshold), the
flat view (home zoom on the map's south-east corner: accents, biome ground, a tier face at
the top edge and the skirt; 11.0 % steep) and the whole map at zoom 20 (10.1 %). `std` is the
StandardMaterial3D ground with the base surface's textures (`perf.gd ground_std`), `old` the
ground include from before P3-4 (`user://p34_old_ground.zip`: phase 2's shader, which reads
none of the phase 3 uniforms and draws the base surface alone), `new` the current shader;
`bare` hides the scatter. GPU ms, median of each window, rep 1 / rep 2 (n about 2,300-2,600
std, 1,700-1,800 old, 1,000-1,300 new):

| Map, view | bare std | bare old | bare new | new - old | full frame old / new | new - old |
| --- | --- | --- | --- | --- | --- | --- |
| Forest, plateau | 0.98 / 1.05 | 1.64 / 1.66 | 3.12 / 3.44 | +1.48 / +1.78 | 2.15 / 3.74; 2.16 / 3.78 | +1.59 / +1.62 |
| Forest, flat view | 1.16 / 1.17 | 1.61 / 1.60 | 2.58 / 2.59 | +0.98 / +0.99 | 2.05 / 2.81; 2.05 / 2.81 | +0.76 |
| Forest, zoom 20 | 1.11 / 1.13 | 1.59 / 1.60 | 2.97 / 2.97 | +1.39 / +1.37 | 2.60 / 3.86; 2.60 / 3.87 | +1.26 / +1.27 |
| Badlands, plateau | 1.03 / 1.05 | 1.66 / 1.68 | 2.97 / 2.97 | +1.30 / +1.30 | 1.67 / 2.91; 1.68 / 2.91 | +1.24 / +1.23 |
| Badlands, flat view | 1.12 / 1.14 | 1.57 / 1.57 | 2.54 / 2.41 | +0.97 / +0.84 | 1.57 / 2.36; 1.59 / 2.38 | +0.79 |
| Badlands, zoom 20 | 1.11 / 1.12 | 1.57 / 1.58 | 2.83 / 2.84 | +1.26 / +1.26 | 1.69 / 2.86; 1.69 / 2.85 | +1.17 / +1.16 |

Where the phase 3 part goes, plateau view, scatter hidden, a second run (`ground_perf.gd
variant`: accents off = the accent loop compiled out, sides off = the side projections'
weight forced to 0; both change the look, they only attribute the cost):

| Map | new | accents off | sides off | both off | old |
| --- | --- | --- | --- | --- | --- |
| Forest | 2.96 / 3.14 | 2.55 / 2.65 | 2.77 / 2.82 | 2.44 / 2.48 | 1.66 / 1.66 |
| Badlands | 2.95 / 2.97 | 2.59 / 2.60 | 2.65 / 2.67 | 2.44 / 2.42 | 1.66 / 1.66 |

Against phase 2's numbers: its pinned pass measured the base-only shader at std +0.56 ms at
home and a painted biome layer at +0.45-0.52 ms more; here the base-only shader is std
+0.43-0.66 ms (the same) and the full phase 3 ground is old +0.84-0.99 ms on a mostly flat
view and +1.26-1.78 ms on relief, so phase 3 adds roughly +0.3-0.5 ms over a phase 2 painted
map where the ground is flat and +0.8-1.3 ms where tiers fill the view. On the plateau that
extra splits into the ground accents 0.36-0.50 ms (the two-surface blend along patch edges,
see "Ground accents"), the side projections on faces 0.19-0.32 ms (15 % of the pixels), and
about 0.8 ms for the 8-slot table with its biome grounds, the cliff and scree rules, the
painted paths and the broad edge. **Verdict: kept, no fix.** The ground's phase 3 part alone
is 27-43 % of the frame on these lightly scattered maps, but the whole frame stays under 4 ms
at 1080p; no part of it has a
look-neutral saving left (the accent and layer passes were already tuned in P3-4 and the
accents pass). If a lower quality tier is ever needed, accents and side projections are the
two separable costs.

### Authoring: strokes and stroke-end work

The real tools at human speed while building the test levels (150 ft, zoom 20, vsync off;
`record`), CPU frame ms median / worst (n); the stroke's worst frame is its release frame
(end_stroke) unless noted:

| Stroke | Frames | Its tail (regeneration, rocks) |
| --- | --- | --- |
| Forest idle | 3.9 / 4.8 (771) | |
| Forest, Raise hill, 5 m | 4.6 / 10.3 (1011) | 4.4 / 6.2 (162) |
| Forest, Tier, 3.5 m, 36 m path | 4.5 / 22.8 (2838) | 4.4 / 13.0 (204) |
| Forest, Tier on top, 2.2 m | 4.4 / 11.9 (1014) | 4.4 / 6.9 (153) |
| Forest, Shift ramp, 2.5 m | 4.4 / 9.1 (3143) | 4.3 / 6.8 (215) |
| Forest, Ctrl cut tier, 3.5 m | 4.4 / 17.8 (763) | 4.3 / 6.9 (168) |
| Forest, Paint track, 1.3 m | 4.4 / 14.6 (2910), worst at the first dab | 4.3 / 7.4 (225) |
| Forest, Paint path and courtyard, 1.1 / 1.6 m | 4.4 / 12.2 (1445); 4.4 / 7.2 (1547) | 4.4 / 5.7; 4.4 / 6.1 |
| Badlands, Raise hill, 5 m | 3.5 / 9.4 (1317) | 2.8 / 11.2 (324) |
| Badlands, Tier, 3.5 m | 3.1 / 20.7 (4061) | 3.0 / 12.2 (326) |
| Badlands, Paint track, 1.3 m | 3.4 / 13.2 (3575), first dab | 3.3 / 5.4 (185) |

Continuous strokes through `AuthoringEditor` on a new 200 ft temperate forest map (seed 1234,
its starting cover: 8,563 rows) at home zoom (`probes/sculpt.gd`, the same strokes as
"Sculpting" and P3-4). Frames median / p95 / worst (n); end_stroke and its parts (the rest of
end_stroke is the rock keeping's start: two height snapshots and the species lists); the
tail's rock keeping on the main thread:

| Stroke | Frames | end_stroke | Tail |
| --- | --- | --- | --- |
| Raise, 4 m at 6 m/s, 156 m serpentine | 4.06 / 4.55 / 8.05 (2113); flush 1.89 | 19.5 ms: fields 15.2, collision 2.5 | median 4.05 (195); cells applied 39.5 ms in all |
| Raise, 12 m at 4 m/s, 44 m (first stroke reaching the edge) | 11.59 / 12.72 / 65.77 (912); 11.58 / 12.77 / 67.29 (916) | 35.2-55.0 ms: fields 25.1-25.7, terrain 0-21.0 (the last dab's chunks), snap 3.6-5.0, collision 2.4-2.6 | median 3.4-3.6; cells applied 50-53 ms in all |
| Same after the fix below | 11.59 / 12.79 / 20.91 (917) | 56.3 ms (same parts) | median 3.34 |
| Tier, 3.5 m along a 40 m path | 4.17 / 4.65 / 8.92 (3238) | 24.4 ms: fields 7.8, terrain 3.2, snap 2.8, collision 2.4, rock start about 8 | 4 rocks kept (worker 339 ms, main 12.2 ms); 165 instances removed, 2 added |
| Tier stub, 5 m | 4.72 / 5.78 / 10.75 (631) | 12.1 ms: fields 3.4, collision 2.4, snap 1.6, terrain 1.2 | 2 rocks kept (worker 195 ms, main 4.8 ms) |
| Raise hill, 8 m | 6.28 / 6.80 / 7.77 (755) | 10.5 ms: fields 6.4, collision 2.5 | |
| Paint (real tool), 4 m, road / moss | 4.4 / 14.5 (2046); 4.4 / 11.8 (2058) | | 4.4 / 7.0; 4.4 / 5.0 |
| Paint (real tool), 12 m, cobblestone | 10.3 / 22.6 (1039), first dab 18.9 | | 4.0 / 7.1 (356) |

The tail's own worst frame in the `sculpt.gd` rows is the release frame inflated by the
probe (it snapshots every row's key in that frame, 17-20 ms for 8.5K rows); the release
frames measured with the real tool are the ones above: 10-23 ms. Continuous strokes match the
earlier passes (4 m 3.6-4.1 ms, 12 m 11.6-11.9 ms median). **Where stroke-end time goes:**
the rule-field recompute over the stroke's bounding rectangle (3-8 ms for local strokes,
15 ms for a 156 m serpentine, 25 ms for a 12 m brush over half the map), the collision
rebuild (2.4-2.6 ms, every stroke), the last frame's leftover chunks and snapping, and the
rock keeping's start (up to about 8 ms for a long tier through rocks); the rock keeping's
finish (5-12 ms) and the regenerated cells (40-53 ms spread over the tail, no tail frame over
13 ms with the real tool) land over the following frames. The one stroke-end frame over
33 ms is the 12 m brush's (40-60 ms); spreading the field pass over frames would fix it
but is not a small change, so it stays (P3-4 recorded the same, 44 ms).

**Fix: the skirt's vertex copy at open.** The first stroke frame that reached the map edge on
a map built the skirt's CPU vertex copy (`TerrainMeshBuilder.skirt_vertex_mirror`), measured
directly at 45.3-46.6 ms on a 200 ft map (976 boundary samples, 10 rings), and it made the 12
m stroke's worst frame 65.8-67.3 ms (terrain part 58-59 ms). `AuthoringController._install`
now builds it (`AuthoredTerrain.refresh_skirt()` with nothing queued) under the loading screen
for any sculptable map. Same run order, before / after: the first edge stroke's worst frame
67.29 -> 20.91 ms (terrain part 58.94 -> 12.41 ms), medians unchanged (11.58 / 11.59), the
skirt's geometry untouched (the copy is built from the same heights the mesh was); the
loading screen takes the 45 ms instead.

### Load time and memory

From the title, vsync on (as a player loads). One process: the relief forest first (cold),
then three interleaved warm rounds; plus the first load of a fresh process for each level in
its own process (the memory runs):

| Level | Cold, own process | Warm (3) | Worst frame, warm |
| --- | --- | --- | --- |
| `_p39_forest` (relief) | 1,591 ms (1,532 first in the load run) | 1,108 / 1,111 / 1,135 ms | 228-247 ms |
| `_p39_forest_flat` | 1,589 ms | 1,091 / 1,115 / 1,127 ms | 185-271 ms |
| `_p39_badlands` (relief) | 1,471 ms | 952 / 996 / 1,008 ms | 183-245 ms |
| `_p39_badlands_flat` | | 964 / 983 / 997 ms | 233-259 ms |
| `deciduous_clusters` | 1,332 ms | 937 / 967 / 969 ms | 229-258 ms |

Memory after the load settled, one process per level (static is Godot's allocator, video is
`RENDER_VIDEO_MEM_USED`, working set and private bytes from the OS):

| State | Static (peak) | Video (textures) | Working set (peak) | Private |
| --- | --- | --- | --- | --- |
| Title, fresh process | 224 MB (250) | 150 MB (94) | 730 MB (736) | 1,091 MB |
| Playing `_p39_forest` | 255 MB (563) | 1,523 MB (1,403) | 987 MB (1,085) | 2,853 MB |
| Playing `_p39_forest_flat` | 256 MB (535) | 1,523 MB (1,403) | 984 MB (1,058) | 2,911 MB |
| Playing `_p39_badlands` | 252 MB (541) | 1,500 MB (1,380) | 976 MB (1,061) | 2,911 MB |
| Playing `deciduous_clusters` | 258 MB (530) | 1,502 MB (1,420) | 873 MB (1,052) | 2,783 MB |

**Verdict: relief adds nothing measurable to loading or memory** (relief against flat twin:
warm loads within 2 %, video memory identical, static and working set within 3 MB; the
heights were in the document either way). An authored 150 ft map loads in 0.95-1.14 s warm,
0-21 % over the Blender deciduous map in this session (whose warm load took 937-969 ms here
against 733-739 ms in the phase 2 session: cross-session, not a regression finding). The
first load in a process still has one 590-660 ms frame, Blender maps too.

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
  the foliage primitive budget (`utils/foliage_budget.gd`), which roughly halved foliage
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

## Water flow map (2026-09-23)

The flow-map advection added to `shaders/water.gdshader` (ripples, caustics and foam
now cross-fade two displaced evaluations of each noise field when a plane carries a
baked flow map) needed its GPU cost measured against the pre-change shader across all
three Water Quality tiers, per the "measure, never estimate" rule.

Setup: River level (its `Lake-water` plane carries a flow map) via the validator bridge,
1920x1080 window and viewport (from `game_state`), vsync disabled
(`DisplayServer.window_set_vsync_mode`), zoom 7.0 so the water fills the screen, RTX
3080. `RenderingServer.viewport_get_measured_render_time_gpu()` on the game's single
SubViewport gives the whole viewport's GPU time; with the water filling the screen the
delta between the pre- and post-change shader isolates the water's own cost. The
pre-change shader text was saved to `user://water_before.gdshader`
(`WaterGlbUtils._get_water_material().shader.code` was hot-swapped between it and
`res://shaders/water.gdshader` in place, avoiding a scene reload between samples). Per
tier: two old/new swap pairs, five GPU readings per swap, the first reading after each
swap discarded (it carries the shader recompile hitch), leaving 8 kept readings per
side; the table reports the median of those 8.

| Tier | Old median GPU ms | New median GPU ms | Delta |
| --- | --- | --- | --- |
| High | 1.2135 | 1.3045 | +0.091 ms |
| Medium | 1.2025 | 1.2465 | +0.044 ms |
| Low | 1.1665 | 1.2645 | +0.098 ms |

**Gate: pass on every tier, no code change needed.** `scenes/ui/settings_menu.gd` derives
both `water_quality_skip_*` globals from `quality == WaterQuality.LOW` alone, so Medium
and High run the exact same water shader configuration (the fine-detail octave and
caustics run on both) and only Low skips anything; the default tier is Medium. The
0.044 ms (Medium) vs 0.091 ms (High) spread between two shader-identical configurations
is therefore measurement noise, not a real difference -- both are compared against the
same 0.3 ms threshold. The default tier costs +0.044 ms; quoting the worst-case reading
across tiers, High's +0.091 ms, it is still well inside the threshold, so the
`water_ripple()` coarse-second-phase mitigation described in the flow-map design doc was
not applied. Low reads slightly higher again despite skipping the most code, another
noise-level difference between sampling sessions -- all three deltas are under a tenth
of a millisecond, an order of magnitude under the gate.

## Authored water surface (2026-09-27, P4-2)

The merged authored water mesh (`AuthoredWater`, ARCHITECTURE.md "Authored water at
runtime") over a sculpted authored map in play: its whole GPU cost, water shown against
water hidden in one run.

**How.** RTX 3080 idle before the job (`nvidia-smi`: 1 %, P8, 39 C, 210 MHz). Render-job
harness, 1920x1080 window and viewport, `override.cfg` pinning the viewport (removed by the
job at startup), vsync off (`vsync_off`), debug build, the user's graphics settings
(Water Quality default). Test level `_p42_water` (deleted afterwards): a 200 ft grassland
meadow (10,285 scatter instances) on a slope, a river of three flat reaches (ankle, waist,
deep; 3.6-5.6 m wide), a deep pond (12 m across) and a waist-deep basin, built by
`probes/water.gd build` (10,026 vertices, 18,784 triangles, one flow map of 244 x 244).
`probes/water.gd water` hides and shows every water mesh; `perf.gd start / stop` 4 s windows,
on / off / on / off at each view. GPU ms, median (p95):

| View | Water on #1 | off #1 | on #2 | off #2 | Delta |
| --- | --- | --- | --- | --- | --- |
| Home (zoom 13.85; river and pond in a corner) | 2.90 (3.31) | 2.77 (3.22) | 3.08 (3.53) | 2.81 (3.27) | +0.13 / +0.27 |
| Zoom 9 over the river (water across the screen) | 3.17 (3.88) | 2.80 (3.26) | 3.19 (3.66) | 2.80 (3.27) | +0.38 / +0.39 |
| Zoom 20 (whole map) | 3.70 (4.19) | 3.44 (3.93) | 3.71 (4.55) | 3.45 (3.94) | +0.26 / +0.26 |

**Verdict: kept.** The water costs what its screen coverage costs, as the Blender plane
does: every water pixel pays the shader's depth and screen prepass reads, 0.13-0.27 ms at
home where a corner of the view is water, 0.26 ms for the whole map at zoom 20 and 0.38 ms
with a river across the screen at zoom 9 (the 0.3 ms flow-map gate was for the flow
advection alone, measured above; this is the whole surface). The tucked margin under the
banks costs nothing visible: those fragments fail the depth test before shading. The
per-body collision and zones add no frame cost (static bodies, one Area3D per body). Main
thread outside the frame: the authoring refresh's swap (mesh, concave shapes, zones) took
26 ms; the build (84 ms) and the flow bake (183 ms) run on a worker.

## Water tool: carve on a worker (2026-09-27, P4-4)

Main-thread cost of a water edit, before and after moving its heavy, pure half onto a worker
(`WaterEditor.compute()`; `systems/water.md` Authoring, "Worker carve"). Indicative
render-job numbers (1920x1080 window, vsync on, debug build, not the pinned procedure): the
question is how long the view freezes, not a GPU delta.

**Before (P4-3, synchronous, 200 ft temperate forest map tilted 2.5 %, `WaterEditor.timings`
per part, `probes/water.gd`):**

| Edit | Main thread | Largest parts |
| --- | --- | --- |
| 60 m waist river, 3 reaches | 308 ms | goals 106, dressing 112, terrain work 30, dressing upload 34, settle 20 |
| 25 m deep river, 2 reaches | 274 ms | dressing 165, goals 50, rock rule (sample owners) 34 |
| 4.5 m waist pond | 259 ms | dressing 175, rock rule 41, goals 27 |
| erase across a river | 662 ms | dressing 172, rock rule 37, the rest in the erase's own dabs and cuts |

**After (the Water tool at human speed through the harness, `jobs/water_tool.json`, 150 ft
maps tilted 2 %; `record` around each release; worst frame, median 7.6-8.4 ms):**

| Edit | Grassland | Badlands | Forest |
| --- | --- | --- | --- |
| 45 m waist river (release to landed) | 41.6 ms | 21.0 ms | 27.2 ms |
| ankle stream joining it (drawing and landing) | 23.4 ms | 17.1 ms | 12.2 ms |
| deep pool and a two-stroke pond | 30.3 ms | 17.2 ms | 16.9 ms |
| erase one river | 22.0 ms | 9.8 ms | 9.4 ms |

The river lands over three frames (grassland: 24.7, 22.0 and 41.6 ms): the document and
ground (lower_to, terrain chunks, collision, snap), the terrain settle (rule fields), then the
dressing texture, rocks, regeneration request and history. The 41.6 ms is the first water on
the map: the ground re-plans its layers and refreshes every chunk's weights for the new bed
and shore surfaces, once per map; later edits' last frame is under 25 ms. The water surface's
own swap (26 ms, P4-2) lands a few frames later. Undo and redo no longer recompute the
dressing (it is stored compressed in the entry). A sculpt stroke on a map with water
recomputed the dressing on the main thread at its release (about 110-175 ms on a 200 ft map,
`WaterEditor.refresh`); since P4-5 it runs on the same worker (below).

## The painted look after a water or height edit (card painter-edit-hitch, 2026-11-21)

Every river and every sculpt stroke on a map with water was followed by one or two 85-129 ms
frames in the painted look. Cause (attributed by scoped timers and an A/B, handoff
`painter-edit-hitch.md`): `AuthoredTerrain.refresh_water_dressing()` emitted `ground_edited`
over the WHOLE grid after every dressing refresh (a raise reaches it through
`WaterEditor.refresh` -> `_land_dressing`), so the zone maps rebuilt whole (62-65 ms, the deferred
`PainterSurfaces._rebuild_zone`) and the water field redid the whole grid (17-38 ms, its
`process_frame` flush). Now it emits only the samples whose dressing bytes changed
(`WaterDressing.changed_rect`: row slices compared, a changed row's ends found by halving),
nothing when none did (a raise away from water), and the whole grid only after a layer re-table
(the first water on a map). The water field keeps its copy of the heights current for edits away
from water (it used to be healed by the whole-grid redo), so every update still equals a full
build (`test_dressing_edit_rect.gd`).

Windowed render job (`local/painter-edit-hitch/hitch2.json`: 200 ft forest map, painted, vsync
off, the real-pointer river probe; worst frame of the 120 after each release; three runs each,
main twice in the same session):

| Stroke | main | after |
| --- | --- | --- |
| river, first on the map | 84.6, 84.0 | 85.9, 81.8, 85.0 |
| river, no rise (2nd, 3rd) | 88.8-97.0 | 32.5-37.8 |
| river through a 3 m wall (3 strokes) | 104.0-123.4 | 28.1-42.0 |
| terrain raise (3 strokes) | 111.3-114.4 | 11.1-31.6 |
| paint (3 strokes) | 11.5-13.4 | 10.3-12.5 |
| placed boulder (3) | 15.3-20.1 | 15.9-21.4 |
| torture map: river / raise beside its pond (one run) | 72.1 / 66.6 | 41.8 / 14.7 |

Left over 33 ms, separate causes: the river landing's zone rect update (Dq 10-15 ms) and the
water field's rect flush (B 15-16 ms) fall in one frame (34-40 ms); a scatter landing's
`PainterTrees.sync` (14.6-15.5 ms a batch) with the rock keeper's landing (`rocks` 22 ms) in one
frame (37-42 ms); the first river on a map rebuilds the zone maps whole twice (+11 and +13
frames, 65-72 ms: the plan's wet flag changes on the carve's frame, then the re-table marks the
whole grid), and the session's first release costs 60 ms in `_process` (first use). Results are
unchanged: heights, water bodies, dressing, zone maps and the scatter's rows match main after
every API-driven edit (`ident.json`), the water field from the second river on (before it main's
field held a stale copy of the heights a shape edit changed, which the branch keeps current); the
branch's captures differ from main's by fewer pixels (318-732, scattered) than main's own two runs
do (1250-1462), so a 0 px check needs a capture that is deterministic on main first.

### Round 2 (card painter-edit-hitch2, 2026-11-21)

Three of the causes left over above, fixed without changing a result:

- **The first water's two whole zone builds.** The carve's frame changed the plan's wet flag (a
  whole build) and the re-table then marked the whole grid (a second). `PainterSurfaces._rebuild_zone`
  now keeps its dirty mark while `AuthoredTerrain.water_dressing_pending()` is true (the document's
  dressing and the bound one differ in size: the re-table has not landed), so the refresh's whole
  mark makes the one build. `PainterZoneMaps.builds` counts them: one per first river (was two).
- **The water field's flush in every landing frame.** A river landing edits the ground three frames
  running (carve, settle, dressing refresh), each frame already holding the zone maps' rect update.
  `PainterWaterField` merges the edits' rects and redoes them once, in the first frame after one
  with no edit, at most `FLUSH_WAIT` (4) frames after the first. A held sculpt stroke beside water
  pays the redo every fourth frame instead of every frame (torture map: 6.5-7 ms frames with a
  12 ms one every fourth, main 12-13 ms every frame).
- **The whole tree sync on every scatter landing.** `PainterTrees.sync_cells(scatter, cells)`
  (bound per scatter to its `cells_applied`) lists only the landed cells' rows, erases by a per-cell
  key index built by every whole sync, and hides only those cells' GLB chunk nodes; the listing
  and the tables moved to `painter/trees/tree_rows.gd` (`PainterTreeRows`). A landing's tree work:
  15-16 ms on main, 10-12 ms here (the tables are still rebuilt whole when a tree goes: 8-10 ms
  for about 130 trees).

Same session, windowed `hitch.json` (200 ft forest map, a 3 m wall, painted, vsync off, the
real-pointer river probe; worst of the 120 frames after each release), main e0531ce7 in a
worktree of its own against the branch twice; `torture.json` and `ident.json` once each:

| Stroke | main | branch (two runs) |
| --- | --- | --- |
| river, first on the map | 86.2 (3 frames over 33) | 83.0, 83.4 (2 over) |
| river 2, 3 | 34.5, 42.4 | 36.6, 22.6; 35.0, 24.5 |
| river through the wall 1-3 | 31.1, 38.9, 40.9 | 29.3, 36.9, 41.4; 29.8, 35.9, 41.0 |
| raise (3 strokes) | 30.1, 30.7, 17.3 | 33.2, 24.5, 13.1; 25.5, 25.4, 11.2 |
| paint (3 strokes) | 11.7-12.6 | 11.8-14.5; 12.4-12.5 |
| placed boulder (3) | 21.9, 17.1, 16.3 | 19.6, 15.4, 17.6; 16.7, 11.5, 12.5 |
| boulder by the API after raises (`ident.json`) | 47.2, 49.0 | 41.3 |
| torture map: river / raise beside its pond | 46.6 / 14.6 | 32.5 / 21.3 |

Frames over 33 ms in the hitch job: main 13, branch 6 and 5. Those left, by cause:

- River 1, release frame: 58-64 ms of node processing (`C`), no pipeline compile; later releases
  stay under 35. First use of something in the release path, not attributed.
- River 1, +13: the single whole zone build (D 63 ms), once per map.
- River through the wall, release frame: 29-34 ms of node processing, the same on main.
- River 2, about +79: the water surface's refresh (`_on_water_refreshed`, field 13 ms) and an
  untagged 15-19 ms node job land in one frame; on main they land in one frame or two by chance
  (main's river 3 at +83, 39.1 ms, is the same pair).
- Raise 1 (one run of two): a landing that erased trees rebuilt the tree tables (16.1 ms; 9.9 ms
  in the other run).

The torture raise's release frame (21.3 against 14.6) took the stroke's last deferred field redo;
it is the fourth-frame cadence's phase, under 33 ms. Results are unchanged: `ident.json`'s
digests (heights, water bodies, dressing, zone maps, the water field's arrays and the scatter's
rows) equal main's after every step. Its captures are no longer pixel-deterministic on main
itself since the painted ground change merged with this card (main against main 450-462 k
pixels differ, the branch against the two main runs 397-731 k), and read the same by eye.

### Round 3 (card painter-edit-hitch3, 2026-11-21)

Attributed with section timers (`Time.get_ticks_usec` around the release path's callees, kept
in Engine metas the recorder reads) and tree-order marker nodes (the node-process time between
two subtrees), both temporary:

- **River 1's release frame was GDScript compiles.** `WaterEdit.plan_river` loads parts of the
  conditioner by path on first use (named as classes they would join the start-up graph):
  `water_ports.gd` 33.5 ms and `water_course_fit.gd` 19.6 ms compiled inside the release (the
  conditioner and the hints were already loaded); `water_refit.gd` (23.5 ms) and
  `water_pond_fit.gd` (24.1 ms, on the edit's worker) would compile at their own first use. They
  are now `BootPrecompile.ROOTS` (compiled behind the title) and `WaterWarm.warm()` loads what that
  left at a map's opening (authoring, and the play side that plans live water edits), under the
  loading screen: 125 ms there when the title was skipped at once (the render job), nothing after
  an idle title. River 1's release frame: 70.4 and 71.6 ms on main, 9.5 and 9.0 here.
- **River 2's "untagged 15-19 ms node job" was the probe.** The render job driver
  (`process_priority` -100) ran the river probe's result step (a copy of the heights and a loop
  over every sample) inside the recorded window, 60 quiet frames after the landing. The job now
  ends the recording first. The real neighbor, the water surface's refresh (field 12-14 ms),
  stays under 33 alone.

Same session, windowed `hitch.json` (as round 2, with the probe fix in both arms), main ba9fe9a5
in its own worktree against the branch, twice each (worst of 120 frames; frames over 33):

| Stroke | main | branch |
| --- | --- | --- |
| river, first on the map | 98.2 (2), 94.4 (2) | 83.8 (1), 92.3 (2) |
| river 2, 3 | 21.1, 25.6; 21.0, 22.6 | 22.3, 21.7; 21.1, 23.0 |
| river through the wall 1-3 | 49.8, 39.2, 50.5; 30.2, 39.0, 50.5 | 30.9, 38.8, 50.6; 29.8, 37.6, 48.0 |
| raise (3) | 12.1-13.9; 11.7-13.6 | 12.8-13.3; 11.2-14.9 |
| paint (3) | 11.0-13.6; 12.5-13.4 | 11.6-12.8; 11.5-12.4 |
| placed boulder (3) | 15.3, 11.0, 11.6; 17.5, 12.9, 11.5 | 14.9, 12.6, 11.6; 15.7, 11.8, 11.3 |

Frames over 33 ms: main 5 and 4, branch 3 and 4. Left: river 1's single whole zone build (D
64-65 ms, `PainterZoneMaps.build` from `_rebuild_zone`, deferred, once per map: the next
candidate for a worker or a split over frames), once a 33.3 ms landing ground frame, and the
river-through-the-wall release (31-43 ms of node time: the plan 17-21 ms and `through_rises`
6-9 ms, synchronous, as on main). `ident.json`'s digests equal main's at every step.

### Round 4 (card painter-edit-hitch4, 2026-11-21)

Attributed with temporary section timers. River 1's whole zone build (D 64 ms;
`PainterSurfaces._rebuild_zone` -> `PainterZoneMaps.update`, whose plan changed: the shore reads
the first dressing -> `build`) is all `zone_region` over the 245-sample grid, about 59 ms: the
per-sample loop about 36, `PainterFieldBlur.box` of the one touched channel 12, `_write` 8, the
flat channels' byte fill 3; plan and upload under 1 ms. It now runs on workers (`build_async`, 8
row bands in one group task; docs/systems/painter.md "Zone maps") and lands 2 frames later (one
task: 20 frames). The river-through-the-wall release (C 24/33/43 ms for w1/w2/w3) is
`WaterEditor.carve_river`'s `WaterEdit.plan_river`, 15/18/21 ms, nearly all its first `_plan`
(water_edit.gd:211: join, course fit, fall plan, reach fit), plus `WaterBrush.through_rises`
3.5/6.4/9.9 ms (water_brush.gd:263), synchronous; not moved (its ids and hints return in the
call).

Same session, windowed `hitch.json` (the pixel captures dropped), main 8e15f88d in its own
worktree against the branch (worst of 120 frames; frames over 33):

| Stroke | main | branch (one task; 8 bands) |
| --- | --- | --- |
| river, first on the map | 84.5 (1), 124.8 (2) | 25.6, 24.6; 26.7 |
| river 2, 3 | 21.7, 23.4; 34.7 (1), 32.7 | 21.1, 23.0; 29.0, 23.3; 25.2, 23.8 |
| river through the wall 1-3 | 31.4, 41.9, 50.5; 30.6, 39.6, 48.5 | 31.2, 38.8, 50.3; 30.7, 42.9, 51.5; 29.8, 40.3, 48.9 |
| raise (3) | 11.3-15.8; 12.0-13.3 | 12.3-14.1; 11.3-13.6; 11.6-14.6 |
| paint (3) | 12.3-13.0; 13.1-13.4 | 12.2-12.7; 11.9-12.9; 11.9-13.0 |
| placed boulder (3) | 16.0, 13.4, 12.2; 15.6, 12.0, 10.9 | 16.3, 13.3, 11.6; 15.6, 11.3, 11.2; 16.3, 12.3, 12.4 |

Frames over 33 ms: main 3 and 5, branch 2, 2, 2 (the wall rivers 2 and 3). `ident.json`'s
digests equal main's at every step. A strip of the first river's frames (rec "shots", clock
frozen, each shot frame about 600 ms by the readback) shows main's banks turn sand and gray in
the frame the water appears, the one-task branch's a frame later (green banks for that frame);
at real frame times the 8-band landing is 2 frames (about 10 ms) after the start.

### Plant landing (card painter-plant-landing, 2026-11-22)

The terraform spike's round 8 (`D:/dev/tabletop/docs/research/2026-11-22-terraform-audit/s8_landing/s8.md`)
named the game's own landing costs; three are now the default (docs/systems/painter.md
"Surfaces"): the painted trees' row map and occluder tables on a worker (`PainterTreeTables`;
`PainterTreeRows.tables` was 19-48 ms a landing or install frame), one shared copy of each biome's
rules per job with the deep copy on the worker (`ScatterRegen._new_work` / `own_rules`; 5-7 ms a
dispatch frame), and the stand-in and grass-mark passes only when a species is new (2-3 ms a
landing frame). The painted trees' mass array is also sized from the wanted trees. Not ported:
the spike's hold of wet landings while a stroke is held (today's game already regrows only after
the release) and its species loads at build (a spike-only headless cost).

Windowed, quiet (lane held), the card's worktree, the s6 bench job (`today_job.json` with a
recorder that adds the tables' lag): 320 ft hilltop forest, seed 1234, 250-298 painted trees.
Main thread from the frame's first callback to `frame_pre_draw`, ms; held strokes median / p95 /
max while pressed; releases summed above idle (worst frame). Before = main 926d1eba (the code
stashed), after = the branch, one run each.

| | before | after |
| --- | --- | --- |
| held raise, dry | 10.2 / 25.4 / 32.0 | 10.3 / 25.6 / 29.0 |
| held raise over a river | 10.3 / 30.0 / 34.5 | 10.2 / 29.5 / 31.4 |
| first river, release | 1672 (256) | 1365 (226) |
| second river, release | 2068 (305) | 1824 (303) |
| stone wall across it | 154 (27.6) | 104 (10.7) |
| path, release | 202 (25.5) | 162 (20.6) |

Neighbor shading lags the trees by 3 to 8 frames after each edit. The held strokes and the
river release's worst frame (about 300 ms) are not in the plant landing path and did not move;
they are the next thing to attribute. A forest-edge capture after the river and the wall is the
same by eye before and after (every crown toned).

### River release (card painter-river-release, 2026-11-22)

The stroke attribution (`D:/dev/tabletop/docs/research/2026-11-22-terraform-audit/today_attrib/attrib.md`)
named the river release's two largest costs; both are fixed with results unchanged:

- `WaterCourseFit.condition` took 188.6 ms on the second river (1.1 on the first, a straight line
  the smoothing leaves alone). The first river on the map plays no part: the cap checks (`hold_cap`, `max_excess`,
  `deviation`) sample the fitted line every 5 cm and measured each sample against all of the
  302 drawn pointer samples, about 0.5 M segment tests for a 90 m bent line. `nearest_from()`
  answers the same query, bit for bit, from the segments near the point (an arc-length bound
  skips the rest): 12.4 ms headless on the bench's own dumped input, the same result bytes
  (`tests/fixtures/course_fit_bent_river.json`).
- A water swap with river exits re-adds the terrain's skirt (`apply_river_exits`), and
  `PainterSurfaces` took the skirt for a new document and rebuilt the zone maps whole on the
  main thread (144.5 ms on the swap frame, and the 180 ms frame of the held raise's regrow). On
  the document the maps already show, that build now runs on the worker (`build_async`) and
  lands the same bytes a few frames later; a new document still builds at once.

Windowed, quiet (lane held), the card's worktree, the attrib job (320 ft hilltop forest, seed
1234; rec cpu, ms). Before = main 573fe57e, after = the branch, one run each:

| | before | after |
| --- | --- | --- |
| first river: release, land, swap | 88.8, 155.1, 228.4 | 90.0, 153.8, 81.0 |
| first river, frames over 33 ms (sum) | 4 (523.7) | 4 (378.2) |
| second river: release, land, flush, swap | 302.9, 155.6, 106.8, 286.8 | 116.1, 153.2, 111.7, 147.7 |
| second river, frames over 33 ms (sum) | 6 (953.5) | 6 (629.3) |
| held raise over a river, pressed p95 / max | 30.9 / 31.9 | 29.8 / 34.6 |
| held raise over a river, regrow swap | 182.6 | 34.9 |

`ident.json`'s digests (heights, water bodies, dressing, zone maps, the water field, the
scatter's rows) equal main's at every step. Left: the land frame (unbudgeted chunk rebuild,
shade field and zone rect, about 155 ms), the water field's two updates per landing (about 100
ms each), the second swap's `_finish_task` (about 130 ms: the field update and a StaticBody per
body), `join_line` and `through_rises` (about 33 ms each) and the river preview (17 ms on the
release frame).

Landing (card painter-river-landing, 2026-11-22). The second water field update was redundant:
`WaterEditor._land` puts the new bodies and the carve in the document in one frame, so the ground
flush that follows already reads the new bodies, and the swap's `refreshed` redid the changed
bodies' rect over the same inputs (about 95 ms on the second river). The flush now also redoes the
changed bodies' rect and notes their signatures, so `refreshed` finds nothing to redo; and a flush
or water edit of 4096 samples or more (`PainterWaterField.ASYNC_SAMPLES`) runs on the held stroke's
worker path and lands a few frames later with the same bytes. A whole-grid shade field update on
unchanged heights (the skirt re-add) is one native compare. Interleaved A/B, bench job (the attrib
job plus wall and path), main 15a65acf against the branch, three runs each, `game` ms:

| | main | branch |
| --- | --- | --- |
| first river, frames over 33 ms (sum) | 5 (442.3), 5 (436.1), 5 (432.8) | 3 (293.5), 3 (294.9), 3 (296.5) |
| first river, worst frame (the land frame) | 158.7, 154.0, 154.3 | 153.0, 151.7, 155.9 |
| second river, frames over 33 ms (sum) | 6 (624.8), 6 (605.4), 6 (607.9) | 5 (397.3), 5 (399.3), 5 (403.3) |
| second river, worst frame (the land frame) | 156.1, 150.0, 149.9 | 152.3, 152.7, 156.2 |
| second river, flush frame | 107.1, 105.3, 107.7 | none over 33 |
| second river, swap frame | 140.1, 138.0, 137.6 | 33.3, 33.4, 33.9 |
| held raise dry, pressed cpu median / p95 | 4.02 / 10.60, 3.80 / 10.52, 3.72 / 10.21 | 4.05 / 10.64, 3.65 / 10.03, 3.75 / 10.30 |
| held raise over a river, median / p95 | 3.87 / 10.26, 4.21 / 10.78, 3.98 / 10.37 | 3.84 / 10.39, 3.75 / 10.45, 3.99 / 10.14 |
| wall placement frame | 183.3, 194.8, 193.1 | 186.0, 204.6, 199.8 |
| path, pressed median / max | 47.8 / 371.6, 46.3 / 92.1, 46.6 / 91.2 | 47.1 / 89.3, 46.5 / 90.7, 47.6 / 97.4 |

`ident.json`'s digests equal main's at every step. The land frame (about 153 ms: 30 chunks in
place, shade field and zone rects, the snap) is left: its zone rect is about a fifth of a 320 ft
map's grid, under `PainterZoneMaps.WORKER_SHARE`, and budgeting the chunks would leave chunks
edited in place after the landing's `settle_heights`. Evidence:
`D:/dev/tabletop/docs/research/2026-11-22-terraform-audit/today_attrib/river_landing/`.

Land frame (card painter-land-frame, 2026-11-22). Three costs left the frame, results unchanged:
`WaterEditor._land` now does the carve's height work within the sculpt budgets (`work(false)`;
`finish_work` still lands at once), and `settle_heights` sends the chunks still queued for an
in-place update straight to their settling rebuild (the same geometry from the document; their stale
vertex copies are dropped), so none misses it; `_finish` waits for the plants' snap, whose start
rows its history entry records (`HeightEditor.snapping`). The zone maps' update of a rect of 4096
samples or more runs on the band worker (`PainterZoneMaps.update_async`, landing by a blit), and the
shading field's on a WorkerThreadPool task over a copy-on-write clone (`PainterGroundField`, the
same abandon-never-wait rules). The carve's chunks now arrive over the frames after the landing, the
shading and zone maps a frame or two after it (not checked by eye). Interleaved A/B, bench job,
main 923e3795 against the branch, three runs each, `game` ms:

| | main | branch |
| --- | --- | --- |
| first river, land frame | 154.9, 155.6, 153.5 | 33.4, 34.0, 33.3 |
| first river, settle frame | 52.5, 51.6, 51.9 | 34.4, 34.0, 35.5 |
| first river, frames over 33 ms (sum) | 3 (297.3), 3 (298.3), 3 (296.3) | 3 (156.8), 3 (157.9), 3 (158.6) |
| second river, land frame | 153.8, 152.9, 153.1 | 34.2, 33.8, 36.4 |
| second river, frames over 33 ms (sum) | 5 (406.3), 5 (402.4), 5 (402.4) | 3 (183.8), 3 (183.8), 3 (187.9) |
| held raise dry, pressed median / p95 | 3.90 / 10.28, 3.96 / 10.05, 3.76 / 10.02 | 3.69 / 10.16, 3.69 / 10.41, 3.70 / 10.04 |
| held raise over a river, median / p95 | 3.90 / 10.09, 3.85 / 10.09, 3.74 / 10.16 | 3.72 / 10.65, 3.83 / 10.46, 3.91 / 10.67 |
| wall placement frame | 190.8, 200.0, 192.0 | 176.6, 187.5, 188.6 |
| path, pressed median / max | 46.9 / 366.8, 45.9 / 88.6, 45.6 / 89.5 | 45.9 / 88.2, 47.6 / 100.8, 45.8 / 88.3 |

The frames over 33 ms left per river are the release (89-90 and 115-116 ms: the plan and the
river preview) and frames of 33-36 ms after it, where the preview (17 ms) meets a budgeted share of
the height work. `ident.json`'s digests, now with the shading field's bytes, equal main's at every
step. Evidence: `D:/dev/tabletop/docs/research/2026-11-22-terraform-audit/today_attrib/land_frame/`.

Release frame (card painter-release-frame, 2026-11-22). Measured again with named timers, the
second river's release (115-116 ms) was `WaterEdit.join_line` 34.3, `WaterBrush.through_rises` 34.4,
`WaterCourseFit.condition` 13.1, `WaterFallPlan.fine_profile` 8.3, the end decisions 2.9, the rest
of the plan 2.6 and the river preview 16.5; the first river's (89-90) the same parts, its plan run
twice (a joined end). Two causes, neither an algorithm: `join_line` (`is_wet_at`) and the brush's
ground reader (`water_ground_at`) asked `level_at` with no `courses`, so every point of the line
Chaikin-smoothed every river of the map again and scanned its whole course; and the preview's 2288
ground points a frame each went through `AuthoringEditor.ground_height_at`, about twenty GDScript
calls and two `global_transform` reads per point. Now `WaterGeometry.level_reader` (with
`wet_reader`, `ground_reader`, `water_ground_reader`) smooths each river once per reader and cuts
the courses once per 8 m tile to the segments near it (`_course_near`, exact: a point of the tile is
nearer a kept segment than any dropped one, or in none of that river's area), reading the pond mask
and `fed_ponds` once; `join_line`, the brush and the fall profile ask through it. The preview reads
the ground through `LineRibbon.height_reader` (the transforms, heights and grid read once). Every
reader returns its original's value bit for bit (`test_water_release_readers.gd`, on the bench's
dumped second river: 17,400 points, `join_line`, `through_rises`, `fine_profile`). Per part, second
river: `join_line` 34.3 to 6.4, `through_rises` 34.4 to 6.3, preview 16.5 to 6.6, `fine_profile`
8.3 to 7.0 (instrumented run; headless on the dump, after the inlined pond read, join 42 to 3.2 and
the ground reads 44 to 2.0). Interleaved A/B, bench job, main cffa6899 against the branch, `game` ms:

| | main | branch |
| --- | --- | --- |
| first river, release frame | 90.5, 90.4, 88.4 | 29.2, 28.9, 27.3 |
| first river, frames over 33 ms (sum) | 3 (162.9), 3 (159.4), 2 (132.1) | 0, 0, 0 |
| second river, release frame | 118.8, 115.4, 118.3 | 38.0, 38.3, 37.7 |
| second river, frames over 33 ms (sum) | 3 (192.0), 3 (183.5), 3 (189.0) | 2 (71.7), 2 (72.1), 2 (71.8) |
| river held, pressed median / p95 | 6.92 / 16.35, 7.19 / 16.58, 6.83 / 15.63 | 3.75 / 7.40, 3.69 / 7.41, 3.93 / 7.16 |
| held raise dry, pressed median / p95 | 4.03 / 10.56, 3.76 / 10.27, 3.92 / 10.56 | 3.63 / 10.08, 3.74 / 10.48, 3.82 / 10.34 |
| held raise over a river, median / p95 | 3.96 / 10.28, 3.77 / 10.44, 3.81 / 10.24 | 3.74 / 10.92, 3.96 / 10.36, 3.89 / 10.25 |
| wall placement frame | 189.5, 191.8, 192.6 | 200.0, 191.6, 203.0 |
| path, pressed median / max | 47.2 / 358.2, 45.5 / 87.8, 45.9 / 103.0 | 46.3 / 88.4, 46.1 / 87.9, 45.6 / 88.5 |

The river preview costs half per held frame (the same reader). What is drawn is unchanged: the same
heights and the same plan, so no look pair was taken. The wall frame is within the spread earlier
cards measured on main (177-208). The second release's 38 ms is now the course fit (13), the fall
profile (7), the two readers (6 each) and the preview (7). `ident.json`'s digests equal main's at
every step. Evidence: `D:/dev/tabletop/docs/research/2026-11-22-terraform-audit/today_attrib/release_frame/`.

### Held strokes (card painter-held-stroke, 2026-11-22)

A held sculpt stroke paid two followers every frame: the water field's update (any ground edit
within reach of water flushes it, so even the "dry" raise beside the hilltop's generated stream did,
14 to 20 ms every fourth frame) and the ground's shading field and zone maps (6 ms). While a stroke is
held (`AuthoredTerrain.stroke_held`, set by `HeightEditor.begin`, cleared before the stroke's last
edits), `PainterWaterField` runs its update, mesh arrays and texture images on a WorkerThreadPool task
over a clone of the field and a copy-on-write snapshot of the document and lands the result a frame
or two later, and `PainterSurfaces` rebuilds the shading field and zone maps every third frame
(`ZONE_HELD_EVERY`). The stroke's end redoes its whole rect at once, so what lands after a stroke
is the synchronous result: the `ident.json` digests equal main's at every step.

Windowed, quiet (lane held), the bench job (320 ft hilltop forest, seed 1234), main 1043fd73 in a
worktree of its own and the branch, interleaved, three runs each (rec cpu, pressed frames, ms;
`D:/dev/tabletop/docs/research/2026-11-22-terraform-audit/today_attrib/held_stroke/ab/`):

| | main (3 runs) | branch (3 runs) |
| --- | --- | --- |
| held raise dry, median / p95 / max | 9.68-10.11 / 24.57-25.65 / 27.10-29.82 | 3.68-3.92 / 10.00-10.65 / 15.44-25.19 |
| held raise over a river, median / p95 / max | 9.99-10.19 / 28.87-30.74 / 29.90-35.94 | 3.74-3.97 / 10.28-10.31 / 11.33-14.58 |
| wall placement frame (game) | 190.9, 193.2, 207.8 | 193.4, 198.2, 189.2 |

The wall frame is the `walls.place` call itself and runs none of this card's code; the 128.2 ms of
the card's first main run was an outlier, not the baseline. The dry stroke's one slow frame (about
17 ms of a 20-27 ms frame, once per stroke, about frame 96 of 210) is the deferred zone rebuild over
a 78 x 78-sample rect where the stroke's other rebuilds take 46 x 46 (shading field sync 9.2 ms, zone
maps 7.2): the stroke's own edit rect grows there for a frame (what makes it grow, and main's cost
on that frame, are not checked; main's held frames run that rebuild every frame and are slower
throughout).
A per-handler timer on every `process_frame` connection put every handler at 0.01 ms in that frame.
Left: the water field's check rect still includes the rule-field reach (7 samples) that the field does
not read; the worker takes the cost off the frame, so it was not narrowed.

#### The held river on the terrain core (card perf-held-river, 2026-12-02)

The water audit (water-audit-1202) found the held river's pressed frames at 8.97-9.10 ms median
against this section's 3.69-3.93, and a 65-117 ms frame after the second river's release and a 79-83
ms one after the dry raise. Those recorded numbers were taken with the terrain core OFF: it flipped on
on 2026-11-30 (terraform-flip), and since water-data-model and water-tiles-build a held river is a live
water stroke whose derive lands every frame. Attributed in one process with the switches interleaved
per map (A core on, B core on with `TerraWaterLive.join` off, C core off through
`TerraCore.switch_override`; A B C A B C, two runs, the audit's bench at 320 ft hilltop seed 1234,
windowed, quiet, lane held; rec cpu ms, pressed median / p95):

| | A: core, join (W2b) | B: core, no join | C: core off |
| --- | --- | --- | --- |
| first river | 9.05 / 10.96, 9.53 / 11.60, 9.54 / 12.11, 9.15 / 11.06 | 4.83 / 6.77, 4.83 / 6.54, 4.96 / 6.89, 4.98 / 6.89 | 4.35 / 7.89, 4.32 / 7.76, 4.33 / 7.79, 4.00 / 7.95 |
| second river | 6.91 / 13.21, 6.68 / 13.61, 7.30 / 13.75, 6.87 / 13.12 | 4.83 / 7.53, 4.86 / 7.70, 5.25 / 8.28, 4.70 / 7.51 | 4.13 / 8.10, 4.48 / 8.21, 4.43 / 8.07, 4.27 / 7.73 |
| second river, release frame (game) | 39.8, 46.2, 42.6, 43.9 | 45.6, 43.8, 43.5, 43.9 | 68.8, 58.0, 55.2, 54.6 |
| second river, slow frame after it | +5: 65.2, +3: 89.2, +5: 68.7, +5: 72.1 | +2: 112.6, +2: 116.8, +2: 116.0, +4: 79.7 | none over 33 before +170 |
| held raise dry, frame +2 | 79.2, -, 79.7, - | -, -, 79.9, - | none (max 23-36) |
| idle (drift reference) | 0.38, 0.32, 0.42, 0.37 | 0.41, 0.32, 0.39, 0.40 | 0.36, 0.30, 0.40, 0.29 |

- **Pressed frame: the same-frame join.** The Joiner's landing (`TerraWaterLive.join_usec`) takes
  4.96-5.16 ms median a frame on the first river and 6.78-7.17 on the second, of which 3.35-5.29 is
  the wait for the frame's own derive; it is W2b's choice (one frame less pen to pixel, "a river's
  3 ms: 9.6 ms frames against 6.7"; water-tiles-build measured 9.63-9.84 then, before any give-way
  work). Without it the live river costs 0.4-0.8 ms median more than the core-off river and its p95 is
  lower (the session's `_process` lands the derive a frame later, 1.7-2.0 ms). The plants', solids'
  and ring's give-way add nothing measurable on the CPU: every other per-frame part is under 0.5 ms
  except the brush mode's frame (0.6, 2.0 on the second river) and the pointer hit (0.5-0.6).
- **The slow frame after a release: `HeightEditor._end_release`.** Named timers put 60.6-106.2 ms of
  the second river's slow frame and 76.0-76.6 of the dry raise's in it: the external stroke's ground
  record (`_fill_record`: the props copies, the crossings', walls' and structures' `follow`, and
  `water.refresh`, whose callback starts the rock keeper or the regeneration), run on the frame the
  release's snap drains. Not split further. Without the join it comes 2 frames after the release
  rather than 3 to 5. The first river's +7/+8 frame (32-37 ms) is the conversion's landing
  (`TerraBridge.step` 10.2-10.5, `TerraWaterLive.step` 12.7-14.3, height work 2.8-3.4).

No code changed. Proposals: time `_fill_record`'s parts and move the dear one off the frame (as the
river release cards did with the course fit and the readers); and an owner decision on the join (off:
-4.2 to -4.7 ms median a held frame, one frame more to the pixel; or join only while the frame has the
headroom). Evidence: `aud_rec_run1.txt`, `aud_detail_run1.txt` (run 1) and `aud_rec.txt`,
`aud_detail.txt` (run 2, with the height-work split), with the bench and its recorder, in
`D:/dev/tabletop/docs/research/2026-12-02-perf-held-river/`.

Round 2 (same bench and machine, quiet, lane held). **The release hitch was a wait for a worker.**
Timers inside `_fill_record` (2 maps x 3 strokes, core on, join on): the props copies, the area and
the three `follow` calls are all under 0.5 ms; `water.refresh` is 36.7-77.2 ms, and in it
`WaterEditor.finish_work()` waits 57.5-70.0 ms for a water worker still computing (the release's own
water edit, just started) and then lands its follow-up parts at once (6.8-7.0 ms). With no edit in
flight the same frame was 3.5 ms. The fix (`_fill_record`'s `defer`, from `_end_release` only): the
record is filled at the same moment as before, and only the refresh waits, in `_release_water`, until
the water editor is idle; `work()` then starts it, so the in-flight edit lands on its own frames
first, as `finish_work()` would have landed it, and `has_work()` holds meanwhile. Before (split run,
today): frames after the release 62.5-86.2 ms (second river, +5/+6) and 78.4 (dry raise, +2, 2 of 4
strokes). After (6 maps, 18 strokes): no frame over 33 ms from `_end_release` in any stroke; the dry
raise's worst frame 19.2 ms (6 of 6).

What remains over 33 ms after a release, and why: the second river's release frame itself (+0,
43.1-46.9 ms quiet, 64.1 on one map that was loaded throughout: `TerraWaterLive._release`'s step,
the session's 15 ms, in every switch alike) and the first river's conversion landing (+5 to +8, 32-37
ms; `TerraBridge.step` and `TerraWaterLive.step`, see above). Neither is `_end_release`; both are for
a later card.

**The join no longer waits** (`TerraBridgeLive.join`: a derive still busy at the Joiner's turn stays
for the next frame's held send; `TerraWaterLive.join_wait` keeps W2b's waiting join for this A/B).
Pressed cpu ms, median / p95, in one run (W waiting join, N the new join, B join off):

| | W: join waits | N: join, no wait | B: no join |
| --- | --- | --- | --- |
| first river | 9.09 / 11.26, 9.37 / 11.53 | 5.45 / 10.69 (loaded map), 4.92 / 6.89 | 5.06 / 7.05, 5.08 / 6.97 |
| second river | 7.28 / 13.15, 7.08 / 13.81 | 8.22 / 12.59 (loaded map), 4.92 / 7.79 | 5.05 / 8.12, 4.83 / 7.59 |

The same-frame share is **0**: the new join landed 0 of 1452 held derives in their own frame (three
strokes read: 547, 667 and 238 skipped), since the derive (about 3 ms on its thread) is never done by
the Joiner's turn right after the brush starts it; the waiting join landed every one (497 of 497 and
245 of 245 on its first map, waits 3.33 and 4.89 ms median). So the non-waiting join is the join switched off in practice: -4.2 to -4.5 ms a held
frame, and one frame more from pen to pixel. Keeping that frame needs the derive started earlier in
the frame (at the input event) or a bounded wait with headroom: an owner decision. Evidence:
`aud_rec_r2.txt`, `aud_detail_r2.txt` in the research folder (the split run, then the after run).

Round 3 (card perf-release-step, 2026-12-03; main at acca1ce9, the same bench at 2 maps x 3 strokes, core
on, join on, windowed, vsync off, lane held, no gate running). **Both frames named above had moved; one
remained, and it was two CPU passes over the scatter in one frame.** Timers inside `TerraEditor.step`
(its parts) and `end_river`:

- The second river's release frame is no longer dear: 6.7-6.9 ms (2 of 2), 7.0-10.5 in the A/B below.
  Since the front catches up after the pen lifts (`_catch`), `end_river` sends nothing at the release
  (0.2-0.4 ms) and the deferred release's steps cost 1-11 ms each over the next 18-24 frames.
- The conversion's landing (`_finish`, about +22 to +24) costs 4.6-7.1 ms (`gesture` the most).
- The slow frame is the water grid's drop, 3 to 6 frames after it (+25 to +29): `TerraWaterLive.step`
  8.5-11.3 ms, all of it `TerraBridgeLive.drop`'s `_hide_wet` (the drowned rows collapsed on the CPU by
  the grid's rule, `last_hide_usec` 8.5-11.2), and then `TerraBridge.step` 8.6-15.0 ms in the same frame,
  all of it `_show_hidden`'s `ScatterHide.drop_all` (the cells rebuilt without those rows). These were
  round 1's "`TerraBridge.step` 10.2-10.5, `TerraWaterLive.step` 12.7-14.3".

The fix (`ScatterHide.hid_now`, `hid_frame`; `ScatterHide.show_next_frame` false is the old way, for
A/B): `TerraBridge._show_hidden` never runs in the frame a `hide_wet` hid rows, so the drop's rows leave the scatter one frame later. They are collapsed
meanwhile (and the painted trees left them on the hide's frame), so nothing changes on screen; the
order is the same; an undo between the two waits as before (`_show_hidden` waits for any landing or
regeneration). In-run A/B, interleaved per map (A same frame, B next frame; A B A B), game ms of the
drop frames, worst frame after the release, pressed cpu median / p95:

| | A: same frame | B: next frame |
| --- | --- | --- |
| first river, drop frames | 30.8; 34.1 | 20.8 + 25.5; 20.8 + 25.0 |
| second river, drop frames | 20.1; 29.7 | 18.7 + 18.3; 18.4 + 18.2 |
| frames over 33 ms after a release (6 strokes) | 1 (34.1) | 0 |
| worst frame after a release (first, dry raise, second) | 30.8, 19.8, 21.3; 34.1, 21.7, 29.7 | 25.5, 20.1, 20.4; 25.0, 24.9, 23.8 |
| pressed, first river | 5.38 / 7.84; 6.67 / 9.79 | 6.16 / 8.77; 6.10 / 8.78 |
| pressed, second river | 5.72 / 9.20; 6.25 / 9.85 | 6.54 / 10.36; 6.56 / 10.58 |

The pressed frames do not run the changed code; their spread is drift (A1 to A2 on the first river:
+1.29 ms median). The B frame after the drop is 18-25 ms against its 9-13 ms of `drop_all` and a 5-7 ms
base; the other 3-8 ms were not attributed. Not filmed (the card's budget ran out first): the film of a
release, main against the branch, is the open check. Evidence: `aud_rec_r3.txt`, `aud_detail_r3.txt`,
`aud_r3.gd`, `ab_r3.json` in the research folder.

#### The lockstep join's wait (card river-perf, 2026-12-09)

Lockstep (card river-lockstep) joins the held follow's painted-water job before the draw. Per-stage log of
every installed follow (`PainterWaterLockstep.record`, `stages`), the river test bed's films (320 ft
meadow, 1920x1080 window, vsync off, a viewport readback every frame; NOT pinned: no override.cfg, the
film's readback is in every frame, other cards' headless runs may have overlapped; arms in one run are
comparable), held frames, ms median / p95, case c (perp, wig and long alike):

| | update | arrival | tiles | pack | job | land to join | join | textures (main) | held frame |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| before (whole-grid pack) | 2.40/3.20 | 1.84/2.21 | 0.34/0.47 | 1.74/2.23 | 6.45/7.52 | 0.90/1.15 | 6.59/7.82 | 0.72/0.84 | 19.49/22.85 |
| after (band pack, early landing) | 2.45/3.13 | 1.82/2.25 | 0.34/0.48 | 0.56/1.85 | 5.41/7.07 | 1.35/1.77 | 4.60/6.60 | 0.58/0.80 | 18.11/21.83 |
| after, early landing off | 2.43/3.10 | 1.82/2.27 | 0.34/0.45 | 0.53/1.90 | 5.24/7.09 | 0.89/1.12 | 5.01/7.18 | 0.58/0.79 | 18.09/22.69 |
| after, lockstep off | 3.44/4.84 | 3.11/3.97 | 0.51/0.71 | 1.57/2.62 | 9.00/11.36 | - | - | 0.67/0.86 | 17.57/30.60 (154 unpaired frames) |

- **Band pack** (`PainterWaterPack`): the worker packs only the rows its change reaches
  (`WaterFieldNative.pack_rows`) and the main thread blits them into the kept CPU images before the
  whole upload: pack 1.74 to 0.56 ms. Bit-identical: with `PainterWaterPack.verify` the film compared
  153 merged images with the worker's whole pack of the same field, 0 differed;
  `test_terra_water_follow` checks it on every follow.
- **Early landing** (`PainterWaterLockstep.early`, TerraWaterLive.Joiner `_after_draw`): a held derive done
  by the frame's post-draw lands then, not at the next held send; its job starts about 0.45 ms earlier and
  the join is about 0.4 ms shorter. Same frame on screen as before.
- Held frames against the 190 line in the same run (median / p95): c 18.1/22.3 vs 17.9/22.7, perp
  17.3/21.4 vs 17.4/20.9, wig 16.3/20.2 vs 16.7/19.4, long 19.1/24.1 vs 19.0/21.6.
- What remains: the join still waits about 3.3 ms of a 5.4 ms job, since the next frame's process before
  the Joiner is only about 1.3 ms. The job's dear parts are `update_from` (2.4 ms) and the arrival's
  held easing (1.8 ms, a GDScript loop over the changed rect; its image is 0.15 ms). Taking the wait off
  needs the job started before the previous frame's draw (chained after the derive on its thread) or
  those two parts native.

### Walls and paths (card painter-wall-path, 2026-11-22)

Attributed with named timers on the bench map (320 ft hilltop forest, seed 1234, two rivers drawn first):

- **The wall's place frame** (177-208 ms in the earlier cards' bench) was two things. About 95 ms was
  the render job loading the `walls.gd` probe script in that frame (a bench artifact: the bench now
  loads it before recording). The rest, 103-106 ms, was a first wall's first use inside
  `AuthoredWalls._wall_node`: `MasonryTextures.textures()` decoding and mipmapping the baked masonry
  on the main thread (55.6 ms) and the stone, moss and masonry materials building their shaders as the
  mesh took them (about 28 ms). The wall's own work is small: `WallGeometry.build_one` 2.7-3.0 ms, the
  editor's `edited` fan-out 3.4, the scatter request 1.0, the painter's dressing 0.4. `WallWarmup`
  (started by `WallTool.prepare`, once per map) now decodes the masonry on a worker (polled, never
  waited on unfinished) and then asks each wall material of the map's styles for its RID, one a frame
  (`AuthoredWalls.warm_list`: the same cached objects the wall then takes). Those frames cost 15.5-17.3
  ms each at tool open, under the tool open's own 19-21 ms frame.
- **A path stroke's pressed frame** (46-48 ms median) was `PainterGroundPaths.bind` -> `_planes`
  (42 ms): a GDScript pass over every sample's four entries on every frame of a paint stroke, only to
  learn which slots are painted (with one path surface there is no slot map, only `path_only`).
  `PainterPathPresence` keeps a count of painted pairs per index byte: each bind compares the weights
  with its last copy row by row, finds each changed row's span by halving slices, and recounts that
  span. With fewer than two path slots painted, bind skips the planes (about 1 ms in all); two or more
  still take the full pass and the slot image (not on this bench).

Windowed, quiet (lane held), interleaved, main 1c1f8aae and the branch, three runs each (game ms;
`D:/dev/tabletop/docs/research/2026-11-22-terraform-audit/today_attrib/wall_path/bench2_*ab*_frames.jsonl`):

| | main 1/2/3 | branch 1/2/3 |
| --- | --- | --- |
| wall place frame | 86.7 / 105.4 / 103.7 | 16.8 / 17.3 / 15.6 |
| frames over 33 ms after it | 0 / 0 / 0 | 0 / 0 / 0 |
| Wall tool open, worst frame | 20.4 / 20.9 / 20.1 | 19.2 / 20.3 / 20.5 |
| path pressed median / p95 | 48.1 / 62.8, 45.8 / 60.6, 46.0 / 60.3 | 4.01 / 7.43, 3.94 / 7.41, 4.00 / 7.72 |
| path pressed max (its first frame) | 370.5 / 88.6 / 92.5 | 49.8 / 47.9 / 50.1 |
| path release frame | 17.0 / 16.3 / 16.7 | 15.6 / 15.5 / 16.2 |
| held raise dry, median / p95 (rec cpu) | 4.08 / 10.65, 3.96 / 10.90, 3.82 / 10.00 | 3.75 / 10.52, 4.09 / 10.60, 4.02 / 10.42 |
| first river release | 29.4 / 28.8 / 29.7 | 28.0 / 27.8 / 28.6 |
| second river, frames over 33 ms (sum) | 2 (73.4) / 2 (73.3) / 2 (74.3) | 2 (72.2) / 2 (71.0) / 2 (74.3) |

The path's first frame is left: the first dab of a surface new to the map re-tables the ground layers
(`AuthoredTerrain.update_ground_region`, 25 ms of layer binding, 35 ms in all). Same bytes: the
`ident.json` digests equal main's at every step, and `test_painter_wall_path.gd` checks the painted
slots and every bound path parameter against the full pass through random edits, and a warmed wall's
meshes and materials against a cold one's.

**Several path surfaces (card painter-path-many, 2026-11-22).** With two or more path slots painted
the full pass ran every frame: `_planes` (each slot's weight plane), a box blur of each painted plane
and the largest slot per texel, 97-120 ms a pressed frame with two to four path surfaces on the
bench (more than the 42 ms of `_planes` alone, since the blur and pick run too). `PainterPathSlotMap`
(kept by `PainterPathPresence`) keeps the planes, the blur's horizontal pass, the blurred planes and
the slot bytes, and redoes them over the rows the presence update found changed: the planes over the
spans, the horizontal pass one sample wider, the vertical pass and the bytes one row up and down,
each value by the full pass's own expression, so the bytes are the same. A new surface appended
keeps the planes (no painted entry changes slot); a new document, a reordered list or the first
frame with two slots starts from zero, from the painted spans when they cover under an eighth of
the grid, else whole (`_planes` and every stage over the grid; spans of broad paint cost about
500 ms here). `bench3.json` (the bench above, then four path strokes: dirt, cobblestone picked as
the stroke starts, gravel picked a second before, dirt again), interleaved, main a912061b and the
branch, three runs each (game ms; `today_attrib/path_many/bench3_*ab*_frames.jsonl`):

| | main 1/2/3 | branch 1/2/3 |
| --- | --- | --- |
| one surface (dirt): pressed median / p95 | 4.03 / 7.65, 4.08 / 7.42, 4.08 / 7.93 | 4.04 / 7.62, 4.49 / 8.42, 4.01 / 7.49 |
| one surface: first frame | 321.5 / 47.1 / 50.4 | 49.9 / 52.5 / 48.2 |
| second (cobble): pressed median / p95 | 96.5 / 106.4, 99.1 / 110.7, 97.7 / 108.5 | 4.34 / 5.15, 4.77 / 5.69, 4.27 / 6.50 |
| second: first frame | 395.0 / 143.8 / 143.0 | 159.7 / 165.5 / 159.6 |
| third (gravel, picked ahead): median / first frame | 119.1 / 134.9, 119.8 / 136.4, 120.4 / 138.0 | 4.25 / 25.8, 4.57 / 27.6, 4.45 / 30.8 |
| dirt again: median / first frame | 118.3 / 132.4, 119.7 / 133.4, 118.7 / 132.5 | 4.29 / 15.7, 4.73 / 16.0, 4.38 / 15.3 |
| held raise dry / over river, median | 4.68, 4.78, 4.54 / 5.57, 5.34, 5.18 | 4.57, 4.72, 4.75 / 5.23, 5.47, 5.36 |
| river landing, frames over 33 ms (sum) | 2 (74.7) / 2 (74.0) / 2 (72.7) | 2 (73.2) / 2 (75.3) / 2 (73.0) |
| wall place frame | 17.4 / 16.6 / 15.5 | 16.1 / 17.0 / 16.6 |

The second surface's first frame is the one place the branch costs more (160-166 against 143-144):
the start builds every stage whole (planes, blur and pick over the grid) on top of the new layer's
re-table and upload (the one-surface first frame, about 50 ms). A surface picked a moment before its
first dab has its layer prepared (`AuthoredTerrain.prepare_surfaces`) and its first frame is 26-31 ms.
Same bytes: `ident.json` gained deterministic paint edits (dirt, then cobblestone, then gravel and
dirt) with the bound path map and `path_only` in the digest, all equal to main's;
`test_painter_wall_path.gd` checks the slot map bytes against the full pass through dabs, erasing,
scatter, an appended surface, a reordered list, a path base, a new document and a resize.

**The first dab of a new surface (card painter-path-first, 2026-11-22).** Named timers on the bench
split the second surface's first frame (177 ms picked as the stroke starts, 142 ms picked a second
before) into: the slot map's whole build, 105-111 ms; the ground layers' re-table, 13-26 ms (the new
layer's four maps uploaded, 12.5-14.6 ms, unless the pick prepared them; `GroundBroadTint.mean_color`
of a built surface, 8.8-11.8 ms: a read back and decompress of its albedo for the broad tint's
table); and the skirt's `TerrainSkirt.edge_surface`, 9-20 ms and growing with the map's surface list
(a walk over the edge per surface). Three changes, each giving the same values:

- `PainterPathSlotMap.follow`: with fewer than two path slots painted the bind still binds no slot
  map, but the planes take every update's spans, and on a map with no path painted they start at no
  cost (every plane 0 and every byte NONE, whatever else is painted). The second surface's first dab
  then costs its spans. A map opened with one path already painted builds its planes on a worker
  (card painter-path-open, below).
- `TerrainSkirt.edge_surface` sums every slot in one walk over the edge (1.7 ms).
- `GroundLayerBinding.prepare` (a picked Paint tile, a biome, the Water tool, a Dress kit) also warms
  a built surface's mean color, one step after its uploads, so the retable reads it from the cache.

`bench3.json` and `bench4.json` (`tools/render_jobs/local/painter-path-first/`: the same map, dirt,
then cobblestone picked a second before, gravel picked as the stroke starts, dirt again), interleaved
bench3 and bench4 per round, main 6aa6fddb and the branch, three runs each, lane held (game ms;
`today_attrib/path_first/bench{3,4}_*ab*_frames.jsonl`; another card's headless run started
during round 3, so its numbers are the least clean):

| | main 1/2/3 | branch 1/2/3 |
| --- | --- | --- |
| first surface (dirt), first frame (bench3) | 49.5 / 53.0 / 53.8 | 39.9 / 39.4 / 42.4 |
| second (cobble) picked as the stroke starts, first frame (bench3) | 180.7 / 176.5 / 189.7 | 44.0 / 48.3 / 42.9 |
| second (cobble) picked a second before, first frame (bench4) | 152.4 / 156.5 / 145.3 | 10.1 / 14.9 / 14.2 |
| third (gravel) picked a second before, first frame (bench3) | 26.9 / 26.9 / 30.0 | 10.7 / 13.3 / 11.7 |
| third (gravel) picked as the stroke starts, first frame (bench4) | 26.9 / 31.0 / 26.8 | 12.5 / 13.3 / 10.8 |
| one surface (dirt), pressed median / p95 (bench3) | 4.38 / 8.76, 4.34 / 8.46, 4.77 / 8.96 | 4.24 / 8.04, 4.47 / 8.50, 4.05 / 7.66 |
| three surfaces (gravel), pressed median / p95 (bench3) | 4.44 / 5.58, 4.45 / 6.95, 5.01 / 7.80 | 4.16 / 5.42, 5.38 / 8.67, 4.67 / 7.34 |
| held raise dry, median | 4.81 / 4.46 / 5.31 | 4.70 / 4.66 / 4.71 |
| held raise over river, median | 5.40 / 5.31 / 6.24 | 5.63 / 5.42 / 5.40 |
| river landing, frames over 33 ms (sum) | 2 (74.4) / 2 (72.1) / 2 (107.5) | 2 (72.2) / 2 (79.3) / 2 (72.3) |
| wall place frame | 16.8 / 16.3 / 17.6 | 17.4 / 16.4 / 16.1 |

A surface picked a moment before its first dab now costs a frame like any other. Picked in the
stroke's own frame (the bench driver does this; a hand on the mouse cannot), the first frame still
pays the new layer's upload and its mean color (about 22 ms) and the pick's own tool switch, 40-48
ms. Same bytes: the ten `ident.json` digests equal main's (`today_attrib/path_first/ident_*.txt`);
`test_painter_path_first.gd` checks the followed slot map against the full pass from no path through
one, two and three and back, the one-walk edge surface against the walk per slot, and a warmed built
surface's tables, tints and layers against a cold one's.

A map opened with a path (card painter-path-open, 2026-11-22). Nothing followed the loaded path, so
the second surface's first dab built the planes whole in its frame: 107 ms headless on the 320 ft
bench level (391 x 391 samples, dirt and cobble): the weight planes (`PainterGroundPaths._planes`)
42.7, the horizontal blur pass 26.4, the vertical 16.9, the slot pick 18.0, the zero spans 3.6, the
rest under 1. Now `follow()` starts that build on a low-priority WorkerThreadPool task over a snapshot
(`build_async`); a frame poll collects it and the next bind's `keeps()` adopts it, with the rows any
update changed since applied, so the planes are the presence's own, bit for bit. The main thread never
waits: a bind that needs the planes before the task lands builds them itself as before, and a task let
go (a map closed, another surface list) is reaped once it completes. Bench (`local/painter-path-open/`:
the level saved with one dirt road, opened with `dress`, cobblestone picked a second ahead and painted,
then gravel; main 601cf135 | branch, interleaved, lane held, game ms; `today_attrib/path_open/`):

| | main 1/2/3 | branch 1/2/3 |
| --- | --- | --- |
| second surface, first dab frame | 133.8 / 141.9 / 127.6 | 13.7 / 13.4 / 11.5 |
| second surface stroke, worst frame (wall ms) | 138.9 / 146.3 / 131.4 | 73.0 / 73.0 / 71.8 |
| open to ready (ms) | 2577 / 2515 / 2587 | 3081 / 2522 / 2531 |
| load window (to ready + 3 s), worst frame | 778.8 / 826.6 / 788.9 | 763.9 / 754.3 / 779.5 |
| pressed cpu median, cobble / gravel | 5.2/5.3, 4.9/5.1, 5.0/5.0 | 5.0/5.0, 4.8/5.3, 4.8/4.7 |

The 67-73 ms frame left in the second stroke is its release frame, on both sides alike.

**That frame (card painter-path-release, 2026-11-22)** was not the release: the release frame
itself is 19-24 ms (`SurfaceStroke.finish` 8-10 ms, `edited` 4 ms, the scatter request 1.3). It came
180-200 frames later, in `GroundLookBake._restamp` once the scatter settled: `GroundMassStamps.collect`
took 69-79 ms, 54-64 ms of it the first read of two `PainterBush` MultiMeshes the stroke had rebuilt
(a GPU readback, about 27 ms a node: PainterTrees sets a buffer only). The painted trees' custom data
is never anchored (.a 0), so `collect` now skips their nodes: the same sums, and every restamp is
9.8-10.9 ms (13-14 before). Bench `local/painter-path-release/` (main 597767de | branch, interleaved,
lane held, windowed, vsync off; `today_attrib/path_release/`): second-surface stroke worst frame
75.3/73.6/71.5 | 21.6/19.5/18.9, frames over 33 ms 1/1/1 | 0/0/0; first surface on a fresh map,
release frame 19.8/19.3/20.0 | 21.2/19.0/19.0, worst 26.9-27.6 on both; pressed medians 4.1-4.7 on both.

### Never read a MultiMesh back on the main thread (card painter-mm-readback, 2026-11-22)

**The rule.** A MultiMesh given only a buffer (`multimesh.buffer = ...`) keeps its instances on the
GPU alone, so the first later main-thread read of it (`buffer`, `get_instance_transform`,
`get_instance_custom_data`) is a GPU readback that stalls the frame. Code that builds a MultiMesh
other code reads assigns its buffer through `MultiMeshCpu.set_buffer` (one per-instance write before
the buffer: the RenderingServer then keeps a CPU copy that the buffer fills, and the reads cost
about 0.01 ms and return the same floats), or a reader keeps the rows its builder assembled; nothing
on the main thread reads a buffer-only MultiMesh. Built per instance (`set_instance_transform`) a
MultiMesh keeps its CPU copy anyway. The headless dummy renderer keeps no per-instance data, so a
test of a per-instance read needs a window (`test_scatter_multimesh_cpu.gd`,
`test_painter_trees_cpu.gd`).

**The audit.** Every shipping reader, with when it runs and its cold cost on the bench map (320 ft
hilltop forest, 983 painted-tree nodes, 1783 scatter nodes; windowed; `local/painter-mm-readback/`
`mmprobe.gd scan` times the first read of each MultiMesh):
- `AvatarShadeCache.build` (and the uncached walk `AvatarShade.canopy_hit`, used only by probes):
  the first avatar shade ray after a map load (and every ray while the scatter grows). It reads
  every visible MultiMesh whose mesh is at least 1.25 m tall, the painted trees' nodes included
  (their meshes carry a 45 m `custom_aabb`; none of their instances counts as a crown, but each is
  read to find that out). Cold 11.5-19 ms in one frame, all of it the painted nodes (PainterTrees
  set a buffer only). Fixed: PainterTrees' `_make_nodes` and `_restroke` assign through
  `MultiMeshCpu.set_buffer`. 0.3 MB more RAM for that map (5322 instances).
- `GroundMassStamps.collect`: each ground look restamp. Skips the painted nodes (card
  painter-path-release); the scatter nodes keep a CPU copy (`multimesh_from_chunk`, or built per
  instance). Cold 0.1 ms. Left.
- `PainterOcclusion._add_solids`: each contact-field rebuild after an edit. Reads scatter nodes only
  (CPU copy since card painter-terrain-edge). Cold 0.0 ms. Left.
- `PainterGlbMap._add_tree_rows`: a GLB map's first paint. GLB chunk nodes are built per instance
  (`ScatterGlbUtils.build_multimesh`), so they keep a CPU copy. Not timed (no GLB map on the bench).
- Buffer-only MultiMeshes no shipping reader was seen reading on the bench: the fire field's flame
  chunks (`FireLook.fill_chunk`) and smoke billows (`FireFieldSmoke.place`). `collect` would read
  the flame chunks (custom data) in a restamp during a fire; unmeasured, left.

No path stroke on the bench rebuilt a painted cell, so no stroke paid a readback on main either.
Bench (main 80f2c3b0 | branch, interleaved, lane held, windowed 1920x1080, vsync off, 3 runs;
`today_attrib/mm_readback/`): the first avatar token placed after a play load, its frame's process
time 23.4/23.7/25.0 | 11.5/11.2/11.3 ms, worst frame 31.8/35.5/35.0 | 70.7/19.9/20.3 (branch run 1's
70.7 is draw-side, its process time 11.5), frames over 33 ms 0/1/1 | 1/0/0; token moves after it
(cache warm) worst 13.2-14.8 | 13.1-13.9; the cobble and gravel strokes worst 19.1-27.2 | 18.7-22.7, none
over 33 ms on either side; the play load's frames over 33 ms 7/8/7 | 7/7/8 (their sum 1.15-1.23 |
1.13-1.24 s); the authoring load's 28/26/26 | 28/31/29 (sum 2.89-2.97 | 2.99-3.20 s, the first map
of each run, within its run-to-run spread). The readers' outputs are byte-equal across main and
branch in every run: MD5 of every painted node's buffer and of each instance's transform and custom
data, of the shade cache's crowns and of the mass sums.

## In-game authoring phase 4 (water): pinned performance pass (2026-09-27)

The phase 4 pass: authored maps with water in play against the same maps without it, the
water shader's cost with the merged authored mesh, frame times of every water gesture and of
a sculpt stroke by the water, loading and memory.

**How.** RTX 3080 checked idle before each measuring job (`nvidia-smi`: 0-2 %, 48-51 C).
Render-job harness (a real 1920x1080 window, viewport 1920x1080 in every sample),
`override.cfg` pinning the viewport for the play pass (removed by the job at startup), vsync
off at runtime for frame-time windows (`vsync_off`) and on for load times, the user's graphics
settings, debug build. Test levels built with the real tools at human speed as
`jobs/phase4_judgment_set.json` builds them (150 ft, seed 1234, tilted 2 %: a two-step tier, a
winding waist river of 2 reaches, an ankle stream joining it, a deep pool, a pond in two
strokes, a path across the river, three props), each saved twice: before any water
(`_p45_forest_dry`, `_p45_wetland_dry`) and after (`_p45_forest_wet`, `_p45_wetland_wet`:
5 bodies; the wetland's reeds stand in the water). All four deleted afterwards. Jobs in the
session scratchpad (`p45/perf_*.json`, using the harness's new `expand` op over level
folders).

### Play-time frame time

Each level played in one process in the order forest wet, forest dry, wetland wet, wetland
dry, `river` (Blender, read-only), then in reverse; 8 s windows at the camera home (zoom
13.85) and at max play zoom (20). GPU ms, median / p95 (n) round 1; round 2 median:

| Level | Instances (home prims) | Home GPU r1 | r2 | Zoom 20 GPU r1 | r2 |
| --- | --- | --- | --- | --- | --- |
| `_p45_forest_wet` | 4,194 (383K) | 4.56 / 5.67 (1579) | 4.52 | 4.62 / 5.62 (1560) | 4.52 |
| `_p45_forest_dry` | 4,689 (470K) | 3.71 / 5.19 (1703) | 4.25 | 4.37 / 5.45 (1641) | 4.44 |
| `_p45_wetland_wet` | 6,122 (396K) | 3.98 / 5.38 (1614) | 4.48 | 4.82 / 5.76 (1478) | 4.85 |
| `_p45_wetland_dry` | 6,007 (470K) | 4.35 / 4.75 (1661) | 4.33 | 4.78 / 5.76 (1497) | 4.75 |
| `river` (Blender) | 0 scatter (46K) | 0.93 / 1.80 (4782) | | 0.75 / 1.17 (5667) | |

CPU frame medians 4.7-5.6 ms on the authored maps. The GPU series in this session are
bimodal (medians of the same configuration move by up to 0.5 ms between rounds while p95
barely moves), so read each pair of rounds as a range. **Verdict: water costs about what its
pixels cost, and nothing else.** The wet maps draw fewer instances and primitives than their
dry twins (the channels clear plants) and still run 0.1-0.3 ms slower where the rounds agree
(forest zoom 20 +0.08-0.25 ms, wetland zoom 20 +0.04-0.10 ms); every map stays under 4.9 ms
GPU median at max play zoom.

### Water shader with the merged authored mesh

The wet levels in play, every water mesh shown and hidden in one run (`probes/water.gd
water`), on / off / on / off, 4 s windows. GPU median ms:

| Level, view | On #1 | Off #1 | On #2 | Off #2 | Delta |
| --- | --- | --- | --- | --- | --- |
| Forest, home (river, stream, pool, pond in view) | 4.61 | 4.45 | 4.73 | 4.46 | +0.16 / +0.27 |
| Forest, zoom 9 over the river | 4.45 | 4.17 | 4.43 | 4.18 | +0.27 / +0.25 |
| Forest, zoom 20 (whole map) | 4.65 | 4.45 | 4.65 | 4.44 | +0.20 / +0.21 |
| Wetland, zoom 9 over the river | 3.65 | 3.43 | 3.63 | 3.43 | +0.22 / +0.20 |
| Wetland, home | 3.99 | 4.22 | 4.02 | 3.77 | bimodal (means +0.15 / +0.24) |
| Wetland, zoom 20 | 4.35 | 4.74 | 4.42 | 4.70 | bimodal (means +0.09 / +0.08) |

**Verdict: kept.** The whole authored water, flow advection, refraction, the P4-5 refraction
fade and shoreline gate included, is 0.2-0.3 ms at 1080p wherever it is in view, the same as
P4-2 measured before the tool existed (0.13-0.39 ms). The shader's P4-5 additions are a
screen-derivative normal and two smoothsteps per water pixel, with no extra texture reads.

### Authoring: water gestures and sculpt by the water

The real tools at human speed while building the test levels (150 ft, zoom 20, vsync off;
`record` from the press to the landed edit and its regeneration), CPU frame ms median / worst
(n). The worst frame is the landing (P4-4's three-frame land) or the water surface's swap:

| Gesture | Forest | Wetland |
| --- | --- | --- |
| Idle | 5.1 / 9.1 (588) | 5.3 / 6.7 (568) |
| Waist river, 45 m, 2 reaches (the map's first water) | 5.1 / 27.3 (2688) | 5.4 / 29.3 (2575) |
| Ankle stream joining it | 5.2 / 21.4 (1588) | 5.4 / 28.0 (1501) |
| Deep pool | 5.3 / 23.7 (555) | 5.4 / 28.6 (496) |
| Pond in two strokes | 5.3 / 25.5 (1269) | 5.4 / 27.3 (1198) |
| Erase (Ctrl, the stream) | 5.3 / 28.8 (327) | 5.6 / 24.6 (309) |
| Raise stroke on the river's bank (dressing on the worker) | 5.6 / 27.6 (638) | 5.4 / 24.1 (551) |

Sculpt by the water, before / after the P4-5 move (grassland, 150 ft, the same editor with
`use_worker` off and on alternately, Raise and Smooth strokes by the river): worst frame
118.6 / 119.1 ms synchronous, 28.0 / 30.3 ms on the worker, medians 8.0-8.2 ms either way
(vsync on). **No water gesture's frame now exceeds 30 ms**; the medians sit within 0.5 ms of
idle.

### Load time and memory

From the title, vsync on, one process: forest wet first (cold in the process), then three
interleaved warm rounds:

| Level | First in process | Warm (3) | Worst frame, warm |
| --- | --- | --- | --- |
| `_p45_forest_wet` | 1,295 ms | 987 / 964 / 966 ms | 193-194 ms |
| `_p45_forest_dry` | | 707 / 706 / 713 ms | 170-173 ms |
| `_p45_wetland_wet` | | 956 / 962 / 931 ms | 193-196 ms |
| `_p45_wetland_dry` | | 729 / 737 / 723 ms | 168-174 ms |
| `river` (Blender) | | 1,868 / 1,831 / 1,847 ms | 169-177 ms |

Memory after the load settled, one fresh process per level:

| State | Static (peak) | Video (textures) | Working set (peak) | Private |
| --- | --- | --- | --- | --- |
| Title, fresh process | 238 MB (266) | 141 MB (92) | 749 MB (757) | 1,111 MB |
| Playing `_p45_forest_wet` | 271 MB (335) | 1,525 MB (1,403) | 1,027 MB (1,039) | 2,889 MB |
| Playing `_p45_forest_dry` | 269 MB (337) | 1,519 MB (1,398) | 1,012 MB (1,022) | 2,872 MB |
| Playing `_p45_wetland_wet` | 271 MB (343) | 1,511 MB (1,398) | 1,025 MB (1,040) | 2,894 MB |
| Playing `_p45_wetland_dry` | 270 MB (341) | 1,505 MB (1,393) | 1,014 MB (1,028) | 2,883 MB |

**Verdict: water adds about 0.23-0.26 s to a warm load and nothing that matters to memory**
(+1-2 MB static, +5-6 MB video, +11-15 MB working set). The load delta is main-thread work
under the loading screen, two frames of about 100 and 190 ms in the wet loads' tail
(p95 104 ms against 34 ms dry): by the code path, `AuthoredTerrain` computing the wet
dressing (`WaterDressing.refresh`, a derived cache the document never saves; 110-175 ms
measured in authoring) and `AuthoredWater.create` building the merged mesh, collision and
zones synchronously. Not split further here; moving both onto the loader's worker (the
dressing could also ship in the document) is the follow-up if loads matter. An authored
150 ft map with water still loads faster than the Blender `river` level. (Done in P4b-0,
next section.)

## P4b-0: authored map load on workers (2026-09-27)

Profile first, then move. `jobs/p4b_load.json` builds a 150 ft rocky badlands map (seed
1234, tilted 2 %) with the real tools, saves it before any water (`_p4b_dry`) and after a
waist river, an ankle stream, a deep pool and a two-stroke pond (`_p4b_wet`: 5 bodies, 6,677
surface vertices), then from the title runs `probes/p4b.gd load_profile` (each part of the
load's main-thread work on that document, 7 runs, median) and plays wet first (warm-up),
then wet / dry interleaved three times (`perf.gd play`: title to loading screen gone, vsync
on). RTX 3080, 1920x1080 window, debug build, the user's settings; the GPU may have been
shared, but these are CPU-side numbers. Both levels deleted by the job.

**Where the time went (before).** Main thread, one frame each unless noted:

| Part | ms |
| --- | --- |
| `AuthoredTerrain.create` (no chunks), wet map | 224 |
| of it: the wet dressing (`WaterDressing.refresh`) | 114 |
| `AuthoredTerrain.create`, same map without water | 107 |
| of it: skirt arrays 33, rule fields 24, layer plan and weights 8, collision 0.2 | |
| `AuthoredWater.create` | 100 |
| of it: the merged mesh and bodies (`WaterMeshBuilder.build`) | 85 |
| of it: the nodes (surface mesh, collision faces, zones) | 15 |
| flow texture; `process_water_meshes`; the grid's ground field | 0.0; 0.3; 2.6 |
| chunk meshes (arrays and `ArrayMesh`), spread over frames within the 8 ms budget | about 16 |

So water's share was the dressing and the water mesh build, 199 ms of pure data work, plus
15 ms of nodes; the dry terrain spent 57 ms on pure arrays too.

**Change.** `AuthoredLoadPrep` runs the pure parts on worker threads while the ground
textures load (ARCHITECTURE.md Map Loading Flow): the dressing, the water geometry, the rule
fields with every chunk's arrays, and the skirt arrays, one task each; the main thread keeps
node and resource creation (no texture is made on a worker: safe headless too).

**After.** `load_profile`: the workers take 119-121 ms wall (the dressing is the longest
task); the main thread's terrain build is 48 ms (224 before) and the chunks from prepared
arrays add 3 ms for the whole map (16 before); the water's nodes are 14 ms (100 before).

| Warm load from the title | Before (two runs) | After |
| --- | --- | --- |
| `_p4b_wet` | 862 / 855 / 855, 857 / 856 / 859 ms | 692 / 703 / 685 ms |
| `_p4b_dry` | 623 / 656 / 620, 663 / 672 / 648 ms | 588 / 615 / 605 ms |
| Water's share | +210-235 ms | +85-100 ms |
| Load frames p95, wet | 102-114 ms | 21-25 ms |
| Worst load frame, wet / dry | 190-196 / 167-181 ms | 166-174 / 167-169 ms (first wet 214) |

**Verdict: kept.** Water's main-thread load work is down from about 214 ms to 14 ms and its
wall-clock cost from 0.21-0.24 s to 0.09-0.10 s (the rest is the loading screen waiting for
the dressing worker); dry authored maps load 30-50 ms faster too. The 165-175 ms worst frame
that remains is in every load, dry and Blender maps included (PERFORMANCE phase 4 pass:
`river` 169-177 ms), so it is not water's; not investigated here. Numbers from one session;
treat the wall times as indicative, the main-thread parts as solid (7-run medians, spread
under 2 %).

## Phase 4b (crossings): pinned performance pass (2026-09-27)

What crossings cost in play (GPU with them shown and hidden in one run), on loading, and in
authoring (the Bridge tool's preview per pointer move, a placement's release, a sculpt that
makes a bridge follow).

**How.** Render jobs `jobs/p4b3_perf_build.json` and `jobs/p4b3_perf_play.json`. The build job
makes a 150 ft temperate forest map (seed 1234) with a waist river, a deep pond and a packed
dirt path, saves it as `_p4b3_perf_water`, then places four crossings through the real Bridge
tool (input events: a plank bridge where the path meets the river, stepping stones, a 7.2 m
bridge over the pond with pile bents, a second plank bridge) and saves `_p4b3_perf_cross`. The
play job ran with a temporary pinned `override.cfg` (viewport 1920x1080 in every sample,
`aspect="keep"`, removed by the job at startup), vsync off at runtime for frame windows and on
for loads, the user's graphics settings, a debug build. RTX 3080. `perf.gd gpu_state` logs
`nvidia-smi` from inside the run: 15-16 % at the title with vsync on (the game's own title
screen; no other heavy GPU load), 58-85 % once vsync was off (the game itself). The in-run A/B
is drift-immune; absolute milliseconds from this session are indicative only. Both levels
deleted by the job.

### Play: crossings shown and hidden in one run

`_p4b3_perf_cross` in play with seven tokens (on both decks, the stones, the long bridge,
wading), every crossing's meshes hidden and shown (`crossing.gd visible`, collision kept), on /
off / on / off, 6 s windows each. GPU median ms:

| View | On #1 | Off #1 | On #2 | Off #2 | Crossings |
| --- | --- | --- | --- | --- | --- |
| Home (zoom 13.85, all four in view; 512 draws, 448K prims) | 4.591 | 4.666 | 4.627 | 4.679 | -0.05 to -0.08 ms |
| Zoom 20 (whole map) | 4.937 | 4.924 | 4.917 | 4.954 | +0.01 / -0.04 ms (noise) |
| Zoom 8 on the path bridge | 4.294 | 4.375 | 4.296 | 4.374 | -0.08 ms |

CPU medians moved the same way (4.63-5.43 ms). **Verdict: crossings cost nothing measurable
in play; showing them is slightly cheaper**, because a deck covers water, whose shader costs
more per pixel than the planks' `ORMMaterial3D`. Four crossings add four draw calls and a few
thousand triangles (1,320-2,160 vertices per plank bridge, 729 for three stones).

The two levels played one after the other, same camera, 8 s windows, GPU median ms: home 4.692
without crossings, 4.604 with; zoom 20 4.992 without, 4.888 with (the crossing level has 35
fewer scatter instances, cleared at the landings; same draw count).

### Load time

From the title, vsync on, one process: `_p4b3_perf_cross` first (cold in the process: 1,053
ms, worst frame 319 ms), then three interleaved warm rounds:

| Level | Warm (3) | Worst frame, warm |
| --- | --- | --- |
| `_p4b3_perf_water` | 742 / 717 / 716 ms | 166-175 ms |
| `_p4b3_perf_cross` | 785 / 760 / 785 ms | 173-181 ms |

**Four crossings add 45-69 ms to a warm load** (mean 52 ms): their geometry is built on the
load's worker (`AuthoredLoadPrep`), their three textures (planks, cliff rock, moss) are
requested with the ground's, and their nodes are made in a frame of their own; the worst frame
is the same 165-180 ms frame every authored and Blender load has (P4b-0). Memory in play with
crossings: static 298 MB, video 1,559 MB, working set 1,214 MB, in line with the phase 4 wet
maps.

### Authoring: the Bridge tool

The build job's `record` windows at zoom 10-14, vsync off, CPU frame ms median / worst (n):

| Gesture | Frames |
| --- | --- |
| Idle | 5.0 / 6.8 (776) |
| Drawing a plank line across the river (preview re-planned every 8 cm) | 4.8 / 8.7 (524) |
| Its release (placed) | 4.8 / 12.7 (308) |
| Drawing stepping stones / release | 4.7 / 6.5 (483); 4.6 / 13.8 (317) |
| Drawing the 12 m line over the pond / release (3rd crossing) | 4.7 / 7.1 (616); 4.7 / 17.0 (311) |
| A 4th crossing, drawn and released | 4.2 / 19.0 (896) |
| A Raise stroke on a bridge's bank (the bridge follows) | 4.6 / 23.6 (754) |

A plan (the preview per pointer move) costs 3.0-3.7 ms on this map (river, pond and path;
`bench`: plank 3.08 median, stones 3.52 over 20 runs), so drawing a line never shows in the
frame times. **A placement's cost grows with the crossings already on the map:** every crossing
edit rebuilds all of them on the main thread (`AuthoredCrossings.refresh`), about 2.4 ms per
crossing: the refresh took 3.05 ms with one crossing, 4.3 with two, 8.6 with three, 10.9 with
four and 12.8-13.3 with five (a whole `place` 17-18 ms, its undo 11 ms). Fine at a handful;
a map near the 64-crossing cap would hitch about 150 ms per placement. Rebuilding only the
changed crossing needs a key that includes the ground under it (a sculpt can change a bridge's
piles and a stone's root without changing its fields), so it is left as open work
(MAP_AUTHORING.md).

## Phase 4c (waterfalls): pinned performance pass (2026-10-04)

What falls cost in play (the falls mesh shown and hidden in one run, Water Quality Low against
High), on loading (a map with falls against a twin without), and in authoring (the stream
strokes that make falls, an erase).

**How.** Render jobs `jobs/p4c_perf_build.json` and `jobs/p4c_perf_play.json`. The build job
makes a 150 ft temperate forest map (seed 1234) with the judgment set's two-tier step and 13 m
Raise hill, then a waist river over the step facing the camera, an ankle tributary off the
step's west shelf, two ankle streams down the hill's near flank (real Water tool strokes at
human speed, `record` windows around the hill strokes and an erase) and a deep river off the
step's far edge (`water.gd carve`, the synchronous editor API): six falls (`falls.gd`: the
tier fall 3.05 m of drop, the tributary 1.52 m, three on the hill of 3.5, 3.4 and 6.5 m, the
away-facing one 3.0 m; faces 64-74 degrees), saved as `_p4c_perf_falls` (11 bodies). Then the
same sculpt with the same five waters drawn on the flat ground south of the step, saved as
`_p4c_perf_riffles` (5 bodies, no falls). The play job ran with the pinned `override.cfg`
(viewport 1920x1080 in every sample, removed by the job at startup), vsync off at runtime for
frame windows and on for loads, the user's graphics settings (Water Quality High), a debug
build. RTX 3080, idle before the build (`nvidia-smi`: 0 %, 41 C, P8). Both levels are kept
for `--saved` reruns; `jobs/cleanup_levels.json` deletes them.

### Play: the falls mesh shown and hidden in one run

`_p4c_perf_falls` in play with four tokens (in the tier fall's plunge pool, on its lip, in a
hill stream, in the away-facing river), the one `AuthoredWater-falls` mesh hidden and shown
(`falls.gd falls_visible`; the water stays), on / off / on / off, 6 s windows. GPU median ms:

| View | On #1 | Off #1 | On #2 | Off #2 | Falls mesh |
| --- | --- | --- | --- | --- | --- |
| Home (zoom 13.85, all six in view; 464 draws, 380K prims) | 3.858 | 3.930 | 3.973 | 3.981 | -0.07 / -0.01 (noise: the CPU median drifted 4.40 to 4.63 over the four windows) |
| Zoom 8 on the hill (three falls; 177 draws, 162K prims) | 2.438 | 2.414 | 2.439 | 2.413 | +0.024 / +0.026 |
| Zoom 8 on the tier fall (247 draws, 237K prims) | 3.430 | 3.378 | 3.434 | 3.384 | +0.052 / +0.050 |
| Zoom 20 (whole map; 623 draws, 493K prims) | 3.893 | 3.884 | 3.900 | 3.883 | +0.009 / +0.017 |

**Verdict: the curtains, foam rings and mist cost 0.05 ms at most, at zoom 8 on the widest
fall, and nothing measurable at home or at zoom 20**, against the plan's targets of 0.1 ms
per fall in view at zoom 8 and 0.3 ms at home. The whole falls mesh is one draw call.

Water Quality Low (the shader's second octave, the mist and the pool's refraction off;
`falls.gd quality`) against High, high / low / high / low in the same run, GPU median ms:

| View | High #1 | Low #1 | High #2 | Low #2 | Low saves |
| --- | --- | --- | --- | --- | --- |
| Home | 4.047 | 4.020 | 4.057 | 4.014 | 0.03-0.04 ms |
| Zoom 8 on the tier fall | 3.437 | 3.423 | 3.436 | 3.430 | 0.01 ms |

Low is a visual tier here, not a performance one, as it was for the water shader in phase 4:
the cost is the pixels, and there are few of them.

The two levels played one after the other (8 s windows, no tokens), GPU median ms:
`_p4c_perf_riffles` home 3.661 (484 draws, 411K prims), zoom 20 3.698; `_p4c_perf_falls` home
3.987 (451 draws, 368K prims), zoom 20 3.925. The falls level reads 0.23-0.33 ms slower with
fewer primitives. The in-run A/B puts at most 0.05 ms of that on the falls mesh; the rest is
the water itself (eleven bodies against five, 2,869 bed samples against 2,164, so more water
surface in view, and the water shader is the dearest pixel on the map) plus drift (the falls
level was measured last, the GPU at 72 C, P0, 83 % utilization at the end). Not separated
further.

### Load time and memory

From the title, vsync on, one process: `_p4c_perf_falls` opened in authoring first
(`perf.gd dress`, for `falls.gd`'s `found:` names: loading screen 2,826 ms, worst frame
857 ms, the process's first open with the palette resolve), then three interleaved warm play
rounds:

| Level | Warm (3) | Worst frame, warm |
| --- | --- | --- |
| `_p4c_perf_riffles` (5 bodies, no falls) | 1,137 / 1,108 / 1,113 ms | 165-170 ms |
| `_p4c_perf_falls` (11 bodies, 6 falls) | 1,281 / 1,287 / 1,286 ms | 164-166 ms |

**Six falls and six more reaches add about 170 ms to a warm load** (mean 1,285 against
1,119 ms); the worst frame is the same 165-175 ms frame every authored load has (P4b-0). The
falls' own share is not separated from the extra bodies' here: the curtain mesh is built on
the load's worker (`AuthoredLoadPrep`'s WATER part) with the water surface, and
`WaterFalls.falls()` is O(bodies^2) with about 20 height reads per pair, so the main-thread
share should be small. A twin with the same eleven bodies on gentle ground would settle it,
if loads come to matter. Memory in play: static 300.9 MB, video 1,649 MB, working set
1,249 MB (peak 1,370) with the falls; 300.3 / 1,649 / 1,295 MB without. Nothing to see.

### Authoring: strokes that make falls, and an erase

The build job's `record` windows at zoom 20, vsync off, CPU frame ms median / worst (n):

| Gesture | Falls map (hill flank) | Twin (flat ground) |
| --- | --- | --- |
| Idle | 4.0 / 6.9 (994) | |
| An ankle stream 13 m down the flank (two falls) / the same length on the flat | 4.4 / 22.6 (1266) | 4.3 / 20.2 (1370) |
| Its erase (Ctrl at the press) | 4.4 / 22.1 (1172) | 4.4 / 18.0 (1285) |
| A second ankle stream down the flank (one 6.5 m fall) | 4.4 / 22.2 (1320) | |
| A deep 13 m river through `water.gd carve` (synchronous editor API, not the tool) | 4.4 / 628 (328) | 4.3 / 356 (358) |

**A stroke that makes falls lands in the same frame budget as one that does not** (worst
22-23 ms against 18-20 ms, inside phase 4's 21-29 ms): the fall plan (the fine profile, the
lips, the set-back) runs in `plan_river` on the main thread at release, the carve on the
worker, as before. The probe carve is the synchronous path (the whole plan, carve, refresh
and regeneration in one frame), so its 356 and 628 ms are not what the tool costs; the 270 ms
between them is the fall profile, plunge pool and gorge walls over 13 m of deep river against
a flat channel, an upper bound on the worker's extra work. The map's first falls (the tier
river and the tributary) were drawn before the record windows, so the first use of the fall
material (warmed when the Water tool opens, P4c-4) is not in these numbers.

## Phase 4d (arch and ford): pinned performance pass (2026-10-04)

What the two new crossing kinds cost in play (GPU with every crossing shown and hidden in one
run), on loading (a level with six crossings against the same level without), and in
authoring (an arch and a ford drawn through the Bridge tool, the per-placement rebuild with
one to seven crossings on the map, a sculpt that makes them all follow).

**How.** Render jobs `jobs/p4d_perf_build.json` and `jobs/p4d_perf_play.json`. The build job
makes the P4b-3 map (150 ft temperate forest, seed 1234: a curved waist river at radius 1.8,
a deep pond, a packed dirt path), saves it as `_p4d_perf_water`, then with the UI hidden and
vsync off draws an arch through the real Bridge tool where the path meets the river
(`bridge_kind arch`, a held gesture, a recorded release; 5.4 m span) and a ford across the
river 21 m downstream (4.3 m), and places through `crossing.gd place` a plank bridge (4.6 m),
stepping stones (three), an arch along the pond's long axis (14.8 m, so a pier) and a second
ford, `crossing.gd timing` after each; `bench` for plank and arch plans; a Raise stroke on
the arch's bank; saved as `_p4d_perf_cross` (six crossings). The play job ran with the pinned
`override.cfg` (viewport 1920x1080 in every sample, removed by the job at startup), vsync off
at runtime for frame windows and on for loads, the user's graphics settings, a debug build.
RTX 3080. `perf.gd gpu_state` at each run's start read 34 % (build) and 29 % (play) at the
title with vsync on, more than the earlier passes' 15-26 %, but at idle clocks (P5 495 MHz,
P8 420 MHz; 41-46 C), so the percentage is the game's own title frame at a low clock rather
than another load; 82 %, 70 C, P0 at the play run's end (the game itself). The in-run A/B is
drift-immune; absolute milliseconds are indicative. Both levels are kept for `--saved` reruns
(`cleanup_levels.json` deletes them).

### Play: crossings shown and hidden in one run

`_p4d_perf_cross` in play with four tokens (on the arch's deck, wading in the ford, on the
plank deck, on a stone), every crossing's meshes hidden and shown (`crossing.gd visible`,
collision kept), on / off / on / off, 6 s windows. GPU median ms:

| View | On #1 | Off #1 | On #2 | Off #2 | Crossings |
| --- | --- | --- | --- | --- | --- |
| Home (zoom 13.85, all six in view; 498 draws, 430K prims) | 3.374 | 3.643 | 3.531 | 3.665 | -0.13 to -0.27 ms (the CPU median drifted 4.02 to 4.46 over the four windows, so the smaller figure is the honest one) |
| Zoom 8 on the arch (279 draws, 273K prims) | 3.314 | 3.417 | 3.324 | 3.420 | -0.10 / -0.10 ms |
| Zoom 8 on the ford (225 draws, 219K prims) | 3.153 | 3.195 | 3.153 | 3.211 | -0.04 / -0.06 ms |
| Zoom 20 (whole map; 565 draws, 454K prims) | 3.177 | 3.231 | 3.168 | 3.250 | -0.05 / -0.08 ms |

**Verdict: the arch and the ford cost nothing measurable in play; showing the crossings is
0.05-0.13 ms cheaper than hiding them**, as in phase 4b, because a deck or an arch covers
water pixels, and the water shader is the dearest pixel on the map. The ford shows the
smallest delta because its bar lies under the surface and hides no water. Six crossings are
six draw calls; surface 0 of each (`crossing.gd report`): the 5.4 m arch 1,696 vertices of
stone, the pier arch 3,604, a ford 196-203 of gravel, the plank bridge 1,320, the stones 729.

The two levels played one after the other, same camera and tokens, 8 s windows, GPU median
ms: home 3.766 without crossings (493 draws, 431K prims), 3.626 with (498 draws, 430K); zoom
20 3.959 without (694 draws, 591K), 3.866 with (698 draws, 590K). The crossing level reads
0.09-0.14 ms cheaper with 60 fewer scatter instances (cleared at the landings); it was
measured second, the GPU at P0 and 70 C by the end.

### Load time and memory

From the title, vsync on, one process: `_p4d_perf_cross` first (cold in the process: 1,629
ms, worst frame 561 ms), then three interleaved warm rounds:

| Level | Warm (3) | Worst frame, warm |
| --- | --- | --- |
| `_p4d_perf_water` | 1,142 / 1,154 / 1,147 ms | 175-191 ms |
| `_p4d_perf_cross` (two arches, two fords, planks, stones) | 1,185 / 1,174 / 1,144 ms | 176-186 ms |

**Six crossings, two of them arches, add about 20 ms to a warm load** (mean 1,168 against
1,148 ms; per round -3 to +43 ms, so inside the round-to-round spread), less than the 52 ms
four plank-and-stone crossings cost in phase 4b against a 720 ms base. Their geometry is
built on the load's worker (`AuthoredLoadPrep`); in play `crossing.gd report` shows build
0 ms and a 32.4 ms swap, the six nodes entering the tree in one frame, inside the same
165-190 ms worst frame every authored load has (P4b-0). Memory in play with the crossings:
static 307.3 MB, video 1,580.5 MB, working set 1,245 MB (peak 1,394); at the end of the run
static 307.6 / video 1,573.2 / working set 1,288 MB without, 308.8 / 1,580.7 / 1,306 MB with.
The arch's and ford's textures are about 7 MB of video memory.

### Authoring: the Bridge tool with four kinds

The build job's `record` windows at zoom 10, vsync off, CPU frame ms median / worst (n):

| Gesture | Frames |
| --- | --- |
| Idle | 4.2 / 7.1 (934) |
| Drawing an arch across the river (preview re-planned per move) | 4.3 / 5.9 (590) |
| Its release (placed; the map's first crossing) | 4.2 / 12.5 (356) |
| Drawing a ford across the river / release (second crossing) | 4.0 / 5.8 (587); 3.6 / 20.2 (397) |
| A Raise stroke on the arch's bank (six crossings follow) | 4.0 / 53.5 (859) |

A plan costs the same for every kind (`bench`, 20 runs: plank 3.11 ms median, 3.04-3.54;
arch 3.46, 3.04-4.66; phase 4b: plank 3.08, stones 3.52), so drawing an arch or a ford never
shows in the frame times. **The placement is where the new kinds cost: every crossing edit
rebuilds all of them on the main thread (`AuthoredCrossings.refresh`), and an arch or a ford
costs two to four times a plank bridge.** The refresh (build + swap) by crossing count, each
row adding the named crossing:

| Crossings on the map | Refresh ms | Build | Swap | Whole `place` |
| --- | --- | --- | --- | --- |
| 1: the 5.4 m arch | 6.0 | 4.8 | 1.2 | (tool release, worst frame 12.5) |
| 2: + a ford | 12.4 | 10.3 | 2.1 | (tool release, worst frame 20.2) |
| 3: + a plank bridge | 14.9 | 12.6 | 2.3 | 20.8 |
| 4: + stepping stones | 15.9 | 13.1 | 2.8 | 21.4 |
| 5: + the 14.8 m pier arch | 26.2 | 21.8 | 4.3 | 31.9 |
| 6: + a second ford | 33.8 | 28.6 | 5.2 | 40.7 |
| 7: + a bench plank / arch (then undone) | 37.0 / 38.9 | 31.2 / 32.4 | 5.8 / 6.4 | 42.2 / 43.0; undo 37.0 / 33.5 |

Build increments per kind: the short arch 4.8 ms, the pier arch 8.7, a ford 5.5-6.7, a plank
bridge 2.3, three stones 0.5; the swap grows about 0.9 ms per crossing. A ford's build costs
more than a plank bridge's for a tenth of the vertices; where that goes was not profiled here.
The Raise stroke by the arch's bank refreshed all six in 32.3 ms (build 26.9) on top of the
sculpt's own regeneration, the 53.5 ms frame above (phase 4b: 23.6 ms with four plank-and-stone
crossings).

**Cache decision: the per-crossing geometry cache (open since P4b-3) is due now.** The line
set for this pass was 25 ms of main-thread work for a placement with six crossings on the
map; the sixth placement's refresh took 33.8 ms (40.7 ms for the whole place), a seventh 37-39
ms, an undo 34-37 ms, and a sculpt beside one crossing 53.5 ms in a frame. The mean is now
5.6 ms per crossing against phase 4b's 2.4, so the 64-crossing cap would hitch about 360 ms
per placement. The cache is keyed on each crossing's fields and the ground under it (a sculpt
moves piles, abutments, stones and a ford's bar without changing the fields), rebuilds only
the crossings whose key changed, and is not built in this pass (MAP_AUTHORING.md "Open work").

### Per-crossing rebuild cache (P4d-5b)

Built the same day (`CrossingCache`, `utils/crossing_cache.gd`; `AuthoredCrossings.refresh`).
Per crossing a 32-bit key over its fields, the document's seed and grid, the heights over
`CrossingGeometry.clear_bounds` plus one sample, and the water that can reach the bounds (the
rivers near them by id, level, points and half-widths; the pond mask over the bounds and the
ponds marked in it). A refresh builds only the crossings whose key differs from the one their
node holds, frees the nodes of crossings that left, and recomputes the deck field and `top_y`
only when some node changed. A load seeds the keys from the document its worker built from, so
the first edit after a load rebuilds nothing it need not. The keys for six crossings cost
0.07-0.30 ms per refresh on the 150 ft map (0.147 ms for six arches on the 100 ft test map,
`test_crossing_cache.gd`). Same job (`jobs/p4d_perf_build.json`), same machine, one run; the
refresh is keys + build + swap:

| Crossings on the map | Refresh ms before | Refresh ms after (keys / build / swap) | Whole `place` before -> after |
| --- | --- | --- | --- |
| 1: the 5.4 m arch | 6.0 | 6.0 (0.07 / 3.8 / 2.1) | tool release, worst frame 12.5 -> 16.2 |
| 2: + a ford | 12.4 | 6.9 (0.12 / 5.0 / 1.9) | tool release, worst frame 20.2 -> 14.2 |
| 3: + a plank bridge | 14.9 | 3.8 (0.18 / 1.8 / 1.8) | 20.8 -> 9.2 |
| 4: + stepping stones | 15.9 | 3.2 (0.25 / 0.7 / 2.3) | 21.4 -> 8.8 |
| 5: + the 14.8 m pier arch | 26.2 | 13.3 (0.26 / 7.6 / 5.4) | 31.9 -> 19.3 |
| 6: + a second ford | 33.8 | 9.8 (0.30 / 5.2 / 4.4) | 40.7 -> 15.4 |
| 7: + a bench plank / arch (then undone) | 37.0 / 38.9 | 6.4 / 10.7 (build 1.8 / 4.0, swap 4.3 / 6.3) | 42.2 / 43.0 -> 11.5 / 15.0; undo 37.0 / 33.5 -> 4.4 / 4.5 |

Every placement rebuilt one crossing of the map's count (`rebuilt 1 of N` in the probe's
`timing` line); an undo of a placement rebuilt none (the freed node and the deck field only).
The Raise stroke by the arch's bank rebuilt 3 of 6 (the arch, whose anchors followed, and the
plank bridge and near ford, whose ground rectangles the stroke's changed samples reached):
18.7 ms (keys 0.30, build 12.4, swap 6.0) against 32.3 before, and the window's worst frame
40.4 ms against 53.5. Record windows, CPU frame ms median / worst (n): idle 4.1 / 7.8 (964),
arch drag 4.1 / 5.5 (611), arch release 4.1 / 16.2 (365), ford drag 3.9 / 5.4 (602), ford
release 3.6 / 14.2 (409), sculpt by the arch 4.0 / 40.4 (895).

**Verdict: met.** A placement with six crossings on the map is 9.8 ms of refresh (15.4 ms for
the whole place) against the 12 ms line and 33.8 before; a placement's cost no longer grows
with the map's crossing count, only with the kind placed (a ford 5-7 ms, the pier arch 13).
What remains is the one crossing's own build (the ford's 5 ms for 200 vertices is still
unprofiled) and the swap, which is now the larger share for stone meshes (4.4-6.3 ms for one
arch or ford node: `moss_split` walks every facet in GDScript, then the mesh and concave shape
upload); both are the next targets if a placement needs to go under a frame.

### Swap and ford build (2026-10-05)

Profiled headless first (the `_p4d_` forest level's five crossings, medians of 15): the swap's
largest share was not `moss_split` but the deck field, re-rasterized over every deck on the map
for every placement whatever its kind (3.05 ms for five crossings, a `local_of` and a
`sample_to_world` through the document's methods per sample); then `moss_split` (0.52 ms for
the 5.4 m arch, 1.06 for the pier arch). The ford's build was its 280 bar samples' `level_at`
(10 us each against the river course) and `ground_at` (3 us). Fixes, all byte-identical (the
parts' and the moss split's digests before and after): the deck field changes only with a deck
(a placed deck added onto it, `CrossingGeometry.deck_field_add`; re-rasterized when one left or
was rebuilt; untouched for a ford or stones) and reads the grid once (3.05 -> 0.60 ms; adding
the pier arch 0.35); `moss_split` inline (0.52 -> 0.16, 1.06 -> 0.34); the ford's samples read
in two batches (`WaterGeometry.grounds_at`, `levels_along`: rivers cut per run of four rows) and
the facet, face and quad loops without per-item arrays (a waist ford 4.46 -> 1.60 ms headless).

`jobs/p4d_perf_build.json`, same settings as the P4d-5b table, one run (the second, after both
commits); refresh = keys / build / swap:

| Crossings on the map | P4d-5b | After |
| --- | --- | --- |
| 1: the 5.4 m arch | 6.0 (0.07 / 3.8 / 2.1) | 5.14 (0.08 / 3.90 / 1.15) |
| 2: + a ford | 6.9 (0.12 / 5.0 / 1.9) | 2.80 (0.16 / 1.84 / 0.80) |
| 3: + a plank bridge | 3.8 (0.18 / 1.8 / 1.8) | 2.68 (0.19 / 2.08 / 0.40) |
| 4: + stepping stones | 3.2 (0.25 / 0.7 / 2.3) | 1.21 (0.23 / 0.29 / 0.68) |
| 5: + the 14.8 m pier arch | 13.3 (0.26 / 7.6 / 5.4) | 9.95 (0.27 / 8.20 / 1.47) |
| 6: + a second ford | 9.8 (0.30 / 5.2 / 4.4) | 3.00 (0.32 / 1.84 / 0.83) |
| 7: bench plank / arch | 6.4 / 10.7 (swap 4.3 / 6.3) | 2.56 / 5.34 (swap 0.35 / 0.99); undo 4.4 / 4.5 -> 1.37 / 1.20 |

The sculpt by the arch (3 of 6 rebuilt): 18.7 -> 10.2 ms (swap 6.0 -> 2.4), its window's worst
frame 40.4 -> 28.6-30.2 ms (two runs). Release windows' worst frames: arch 16.2 -> 16.1 (32.1 in
the first run, its first crossing), ford 14.2 -> 10.9-11.0. **Verdict: met.** Every placement's
swap is 0.35-1.5 ms (target 2) and a ford's build 1.84 ms in game (target 2). An arch's own
build (3.9 ms, the pier arch 7.5-8.2) is now most of a placement and the next target: the
refresh's builds onto a worker, as the water refresh does.

## Phase 5 (starting landforms): pinned performance pass (2026-10-04)

What a starting landform costs: the open time of a new map per landform against Flat (the
recipe runs on the main thread before the map is built), the first strokes on a shaped map
against a flat one, and a landform map in play.

**How.** Render jobs `jobs/p5_perf_open.json`, `jobs/p5_perf_strokes.json` and
`jobs/p5_perf_play.json`, one process each, run in that order with the pinned `override.cfg`
(viewport 1920x1080 in every sample; the play job removed it at startup), the user's graphics
settings, a debug build, RTX 3080. Opens and loads with vsync on (timed by the probe's
`Watch`), stroke and GPU windows with vsync off. The open job uses `perf.gd author` (now
taking `landform`) and the new `perf.gd recipe`, which times `NewMap.create` with the landform
against Flat on the main thread three times each, from the title between opens so it never
lands in a timed frame. `perf.gd gpu_state` at each run's start, at the title with vsync on:
38 % P8 255 MHz (open), 33 % P8 240 MHz (strokes), 36 % P8 270 MHz (play); idle clocks, the
same title-frame reading as phase 4d's 29-34 %, not another load. At the ends: 26 % P5 (open),
82 % and 84 % P0 1935 MHz (strokes and play, the game itself with vsync off). In-run
comparisons hold; absolute milliseconds are indicative.

### Opening a new map

Temperate forest, seed 7 (wet draws for the valley, hilltop and gorge, a dry terraces, a lake
without a stream), from the title, three rounds of the six landforms interleaved (Flat first
in each round). Loading screen is `perf.gd author`'s Create-to-drop time; the worst frame is
the worst under the loading screen; the recipe is `perf.gd recipe`'s median difference
(create with the landform minus create with Flat, both on the main thread):

| 150 ft | Loading screen ms (rounds 1 / 2 / 3) | Worst frame ms | Recipe ms | Warm mean against Flat |
| --- | --- | --- | --- | --- |
| Flat | 2,005 (cold, first in process) / 771 / 658 | 905 / 448 / 335 | 0 (create 86) | 715 |
| Valley | 1,093 / 961 / 939 | 618 / 596 / 588 | 298 | +235 |
| Hilltop | 1,089 / 906 / 854 | 855 / 546 / 542 | 210 | +165 |
| Terraces | 893 / 799 / 799 | 609 / 504 / 500 | 154 | +84 |
| Lakeshore | 1,099 / 1,037 / 1,041 | 700 / 700 / 695 | 297 | +324 |
| Gorge | 1,167 / 972 / 1,051 | 924 / 621 / 629 | 306 | +297 |

Once each at the other sizes (warm, the same process, after the three rounds):

| Size | Flat | Valley | Gorge |
| --- | --- | --- | --- |
| 100 ft: loading screen / worst frame / recipe | 584 / 285 / 0 (create 38) | 846 / 493 / 162 | 891 / 542 / 177 |
| 200 ft: loading screen / worst frame / recipe | 787 / 526 / 0 (create 152) | 1,372 / 846 / 453 | 1,538 / 1,183 / 501 |

**Verdict: a landform adds 85-325 ms to a 150 ft open of about 0.7 s, and the recipe accounts
for all of it.** The open grows by roughly the recipe's own time (the terraces' dry draw is
the cheapest at 154 ms; the valley, lake and gorge cost about 300 ms each, in line with P5-0's
pure timings of 180-340 ms), and the worst frame under the
loading screen grows with it (500-700 ms against Flat's 335-448 warm), because the recipe runs
in the frame that starts the open. The recipe grows with the map's area a little slower than
the area (150 to 200 ft is 1.78x the area; the valley 1.52x, the gorge 1.64x), so at 200 ft a
gorge opens in 1.5 s with one 1.2 s frame. The loading screen is up and names the landform
("Shaping the gorge..."), so it reads as a pause, not a hitch; if 200 ft opens matter, the
recipe can move onto the loader's worker (it writes only the document). Flat's own
`NewMap.create` (the starting cover paint) is 38 / 86 / 152 ms by size. Round 1's Flat was
the process's first open (2.0 s, a 905 ms frame), so the warm comparison uses rounds 2 and 3;
Flat's two warm opens differ by 113 ms, which bounds the noise in the table's last column.
`perf.gd author`'s second line (palette resolved and regeneration done) did not log in this
run: the job leaves for the title 1 s after `wait_ready` settles, before the whole palette has
resolved, so the starting cover's regeneration was not timed separately here.

Memory in authoring after each open (static / video): Flat 304-309 / 1,641-1,644 MB, the
landforms 305-313 / 1,644-1,654 MB (the lake and gorge highest by 5-10 MB of buffers and
textures); static creeps about 9 MB over the run's 24 opens whatever the landform. Working set
on round 1: 1,098 MB after Flat (the first open) rising to 1,198 MB after the gorge, the
process growing rather than a per-landform cost.

**P5-8 (2026-10-05): the document on a worker.** `NewMapBuild` now runs `NewMap.from_spec`
(the recipe and the starting cover) on a `WorkerThreadPool` task once the loading screen is up,
and the controller waits for it a frame at a time. The same job re-run, the same settings
(no `override.cfg` this time; the window's 1920x1080 viewport); `gpu_state` 35 % P8 300 MHz at
the start, 28 % P5 at the end. Worst frame under the loading screen, before (P5-5) and after:

| 150 ft | Worst frame ms before (rounds 1 / 2 / 3) | After | Loading screen ms after |
| --- | --- | --- | --- |
| Flat | 905 / 448 / 335 | 900 (cold) / 521 / 225 | 2,064 / 796 / 677 |
| Valley | 618 / 596 / 588 | 278 / 225 / 244 | 1,025 / 952 / 976 |
| Hilltop | 855 / 546 / 542 | 277 / 223 / 227 | 812 / 779 / 751 |
| Terraces | 609 / 504 / 500 | 288 / 226 / 230 | 731 / 674 / 689 |
| Lakeshore | 700 / 700 / 695 | 285 / 277 / 226 | 831 / 808 / 803 |
| Gorge | 924 / 621 / 629 | 289 / 226 / 225 | 988 / 918 / 869 |

| Size: worst frame before -> after (loading screen after) | Flat | Valley | Gorge |
| --- | --- | --- | --- |
| 100 ft | 285 -> 237 (605) | 493 -> 282 (764) | 542 -> 281 (758) |
| 200 ft | 526 -> 282 (740) | 846 -> 276 (1,292) | 1,183 -> 517 (1,229) |

The recipe timings match P5-5's (`perf.gd recipe` still times `NewMap.create` on the main
thread: 200 ft valley 536 ms, gorge 495 ms). **Verdict: the recipe no longer lands in a frame,
but the open still has one 220-290 ms frame, and the 200 ft gorge one of 517 ms; the 150 ms
target is not met by this change.** The 220-290 ms frame is the load's own main-thread work
after the document (a warm Flat open has it too, at 225 ms, now that its starting-cover paint
of 86-152 ms is off the main thread as well), so it is the next target, not the landform. The
200 ft gorge's 517 ms is one sample; P5-5's gorge-minus-recipe frame (about 680 ms against
Flat's 526) had the same excess, so it is most likely the gorge's larger water and crossing
install on the main thread rather than noise. Opens are 100-300 ms shorter end to end, mostly
from the overlap of the worker with the loading screen's own frames.

### The first strokes on a shaped map

Forest seed 3 at 150 ft: Terraces (three tiers stepping down along z, faces near z = -8 and
z = +7, the stage at (-0.5, 0) on the middle tier, the recipe's river with two falls at
x = -6) and the Flat map, the same strokes on both. UI hidden, zoom 20, vsync off: a Raise on
the stage (radius 4, held 2 s), a Smooth across the north step at x = 1 (on Flat the same
spot), a waist river from (6, -12) to (6, 8) (on the terraces it falls once, at (6.0, -8.27):
`falls.gd falls` lists it after the recipe's two), then its erase. `record` windows, CPU frame
ms median / worst (n), each including its `wait_ready` tail:

| Stroke | Terraces | Flat |
| --- | --- | --- |
| Idle 4 s | 3.9 / 5.1 (1017) | 4.1 / 5.4 (947) |
| Raise on the stage | 4.2 / 9.4 (705) | 4.2 / 8.3 (670) |
| Smooth across a tier face | 4.3 / 15.1 (926) | 4.2 / 7.4 (919) |
| Waist river across a step (one fall) | 4.3 / 12.3 (1505) | 4.2 / 21.4 (1425) |
| Its erase | 4.4 / 10.9 (1410) | 4.4 / 8.9 (1352) |

**Verdict: a shaped map strokes like a flat one.** Medians match within 0.1 ms; the worst
frames are one-off stroke-end frames (regeneration and the carve's swap) of 9-21 ms on either
map, the Smooth over a tier face the only one clearly dearer on the terraces (15.1 against
7.4 ms; one sample each, and where the frame goes was not profiled), and
the river's worst frame lower on the terraces (12.3 against 21.4), so stroke-end variance is
larger than the landform's effect. Memory after the strokes: static 307.6 / video 1,654.2 MB /
working set 1,198 MB (terraces), 307.3 / 1,650.0 / 1,200 MB (flat).

### Play

The two saved levels (`_p5_perf_terraces`, `_p5_perf_flat`, each with the stroke results and
the river erased). Loads from the title with vsync on: terraces first (cold in the process,
1,671 ms, worst frame 656 ms), then three warm rounds interleaved:

| Level | Warm (3) | Worst frame, warm |
| --- | --- | --- |
| `_p5_perf_flat` | 1,058 / 1,062 / 1,054 ms | 407 / 198 / 199 ms |
| `_p5_perf_terraces` | 1,155 / 1,133 / 1,136 ms | 270 / 285 / 288 ms |

Then each level twice, interleaved (flat, terraces, flat, terraces), home and zoom 20, 8 s
windows, vsync off. GPU median ms (CPU median):

| View | Flat #1 | Terraces #1 | Flat #2 | Terraces #2 | Terraces against Flat |
| --- | --- | --- | --- | --- | --- |
| Home (flat 500 draws, 476K prims; terraces 437, 386K) | 3.204 (3.70) | 3.545 (4.08) | 3.356 (3.87) | 3.567 (4.09) | +0.21 to +0.34 ms |
| Zoom 20 (flat 676 draws, 628K; terraces 648, 551K) | 3.637 (4.17) | 3.865 (4.41) | 3.708 (4.25) | 3.885 (4.51) | +0.18 to +0.23 ms |

**Verdict: the terraces level costs about 0.2 ms of GPU in play and 80 ms on a warm load,
small, and most likely the recipe's water rather than the shape.** It draws fewer objects and
primitives than the flat level (the tiers' faces and the river's footprint carry 516 fewer
scatter instances), so the extra GPU time is most likely pixels: the recipe's river and two
falls, whose water shader is the dearest pixel on the map (phase 4b and 4d), against a flat
map with no water. The flat level drifted up 0.07-0.15 ms between its two windows while the
terraces held, so the smaller deltas are the honest ones. The warm load's +80 ms and its
worst frame (270-288 ms against 198 ms) were not broken down; the water and falls are the
level's only extra content. Memory in play:
static 293.5-294.5 / video 1,527.2 MB / working set 1,254-1,276 MB (flat), 295.2-296.0 /
1,536.1 / 1,283-1,291 MB (terraces; 9 MB of textures more, the water and falls).

## Phase 6 (rivers past the map edge): pinned performance pass (2026-10-05)

What phase 6 costs: the ground skirt made opaque with a color fade (it was transparent),
the per-exit channel patch and water ribbon, `SkirtBackdrop` polling the environment every
frame, the exit geometry built on the load and refresh workers, and the main thread's
`apply_river_exits` after a water edit. See `docs/systems/water.md` "Past the map edge".

**How.** Render jobs `jobs/p6_perf_build.json`, `jobs/p6_perf_play.json` and
`jobs/p6_perf_band.json`, one process each, run in that order, with the new probe
`probes/p6_perf.gd`. The build job makes two 150 ft temperate forest maps (seed 1234) with
the same two rivers: on `_p6_perf_exits` a waist river drawn on past the near edge with a
bend and an ankle stream drawn past the right edge (two drawn exits: patch 14,875 and
13,125 vertices, ribbon 711 and 387; the skirt itself 6,588), on `_p6_perf_short` the same
strokes stopping about 2.4 m short of the edges (no exit); then, on the first, `record`
windows around a waist river drawn to the left edge and its erase against one stopping
short. The play and band jobs ran with the pinned `override.cfg` (viewport 1920x1080 in every
sample, removed by the job at startup), vsync on for loads and off for frame windows, the
user's graphics settings, a debug build, RTX 3080. The skirt A/B hot-swaps the skirt
material's shader in the run (`p6_perf.gd shader`): `opaque` is the game's, `transparent`
the skirt before phase 6 (the wrapper and ground include of 7bde99a, read from a `git
archive` zip, the include inlined); the material is shared with the channel patch, so the
patch swaps with it. `perf.gd gpu_state` at each run's start, at the title with vsync on: 34
% P8 300 MHz (build), 35 % P8 225 MHz (play), 37 % P8 255 MHz (band): idle clocks, the game's
own title frame as in phases 4d and 5, not another load. At the ends 85-98 % P0 1605-1935 MHz,
the game itself with vsync off. In-run comparisons hold; absolute milliseconds are indicative.
Both levels are kept (`cleanup_levels.json` deletes them).

### The skirt: opaque against transparent in one run

`_p6_perf_exits` in play, 5 s windows, opaque / transparent / opaque / transparent, then
the skirt hidden as the reference. GPU median ms (n 1,240-2,160 per window):

| View | Opaque #1 | Transparent #1 | Opaque #2 | Transparent #2 | Skirt hidden | Opaque against transparent |
| --- | --- | --- | --- | --- | --- | --- |
| Home (zoom 13.85; 496 draws, 492K prims) | 3.339 | 3.405 | 3.386 | 3.399 | 3.405 | -0.01 to -0.07 ms (the skirt is off screen) |
| Zoom 20 panned to the waist river's exit (385 draws, 368K) | 2.914 | 2.553 | 2.921 | 2.556 | 1.769 | +0.36 ms |
| Zoom 20 panned to the left edge, no exit (363 draws, 374K) | 2.994 | 2.673 | 2.990 | 2.679 | 2.300 | +0.31 / +0.32 ms |
| Full authoring zoom-out (zoom 39.28, the 150 ft map's; 841 draws, 709K) | 3.656 | 3.150 | 3.668 | 3.156 | 2.316 | +0.51 ms |

**Verdict: the opaque skirt costs 0.31-0.36 ms of GPU at max play zoom panned to an edge,
on frames of about 3 ms, and 0.51 ms at full authoring zoom-out; nothing at home.** It
roughly doubles the skirt's own cost: at the plain edge the skirt is 0.37 ms transparent and
0.69 ms opaque, at full zoom-out 0.83 against 1.35 ms. How the difference splits between the
pass (the opaque ring goes through the depth prepass and the opaque pass, the transparent one
drew once after them with no depth write) and the shader's own extra work (the backdrop, the
fog, the channel dressing) was not measured. The P6-0 probe's indicative +0.3-0.45 ms panned
to an edge holds.

**The band variant (the probe's suggestion: opaque only around the exits).** Measured
without a code change: `p6_perf.gd shader band` keeps the opaque material on the channel
patch and draws the rest of the ring with the transparent shader through a surface
override. Its own run, the same views, GPU median ms:

| View | Opaque #1 / #2 | Band #1 / #2 | Transparent #1 / #2 |
| --- | --- | --- | --- |
| Zoom 20 on the exit | 2.732 / 2.927 | 2.827 / 2.857 | 2.559 / 2.557 |
| Zoom 20 on the left edge, no exit | 2.972 / 2.977 | 2.647 / 2.644 | (2.673 / 2.679 in the play run) |
| Full authoring zoom-out | 3.677 / 3.680 | 3.420 / 3.424 | (3.150 / 3.156 in the play run) |

(The exit view's first opaque window, the first after `vsync_off`, read 0.2 ms below the
second; the second is the comparable one.) The band gives back all of the opaque cost at a
plain edge (0.33 ms), half at full zoom-out (0.26 ms) and 0.07 ms at an exit, where the
patch is most of the visible ring. **Decision: keep the opaque skirt everywhere.** The
threshold set for trying the band was about 0.3 ms at an edge without an exit, and the
skirt is at it (0.31-0.33 ms in two runs), not clearly past it; the band would put two
blend modes side by side around every exit, and the fade's match under depth fog, sky
backdrops and the dither fallback was tuned for the opaque one alone (P6-1), so the seam
risk is a look cost paid near every river, for a third of a millisecond on 3 ms frames.
If a lower-end target needs the time back, the band is measured and its probe is in place.

### The exits' own draw

At zoom 20 on the waist river's exit, opaque skirt, the channel patch and the ribbon shown
and hidden (`p6.gd show`), on / off / on / off: 2.921 / 2.006 / 2.928 / 2.015 ms GPU, and the
ribbon alone hidden 2.873 ms. **The ribbon costs about 0.05 ms; the patch and ribbon 0.91
ms**, but hiding the patch leaves its columns out of the skirt (they are cut from the ring
and redrawn by the patch), so that figure is the whole cost of drawing that part of the
ring, not the extra over a plain skirt. The upper bound on the extra: the whole skirt costs
1.15 ms at the exit view (2.92 against 1.77 hidden) and 0.69 ms at the plain edge view, so
an exit in view adds at most about 0.45 ms at max play zoom, less what the framing differs.
Draw calls: the patch and the ribbon are one each per map, whatever the exit count.

### SkirtBackdrop

CPU frame median at zoom 20 on the exit with its per-frame sync on / off / on / off: 3.441 /
3.441 / 3.440 / 3.440 ms (GPU 2.926-2.931). Timed directly (`p6_perf.gd backdrop_bench`, 5,000
calls on the play map's node, two materials): **3.6 microseconds per frame** when nothing
changed (the steady state: the uniforms dictionary built and compared), 7.0 when every
uniform is set. Nothing to fix.

### Load time and memory

From the title, vsync on, one process: `_p6_perf_exits` first (cold in the process: 2,050
ms, worst frame 643 ms), then three interleaved warm rounds:

| Level | Warm (3) | Worst frame, warm |
| --- | --- | --- |
| `_p6_perf_short` (no exit) | 1,076 / 1,095 / 1,080 ms | 207 / 200 / 201 ms |
| `_p6_perf_exits` (two exits) | 1,650 / 1,631 / 1,632 ms | 310 / 200 / 206 ms |

**Two exits add about 550 ms to a warm load (1,638 against 1,084 ms mean), all of it on a
worker: the worst frame does not move.** `RiverExitMesh.skirt_parts` (`p6_perf.gd
exits_build`, run on the main thread to time it): 33.3 ms for the skirt alone on the short
map, 335.8 ms with the waist exit alone, 593-599 ms with both, so about 280 ms per exit,
and it is the load's longest worker task, so the loading screen waits for it. The exits do
not reach a frame (P4b-0's worker load holds), but the time is high for 14K vertices per
exit and is the first target if loads matter (MAP_AUTHORING.md "Open work", edge
follow-ups). Memory in play: static 307.4-309.2 / video 1,522.4 MB (buffers 46.7) without
exits, 310.4-312.2 / 1,523.7 MB (buffers 48.0) with them: about 3 MB of static memory and
1.3 MB of vertex buffers; the working set (1,166-1,230 against 1,201-1,222 MB) is inside
its drift.

### Authoring: a river drawn to the edge, and its erase

The build job's `record` windows on `_p6_perf_exits` at zoom 24, vsync off, CPU frame ms
median / worst (n), two runs of the job (the first run's map had one exit, the ankle
stream's stroke stopping short of the edge; the second, the table's, two):

| Gesture | Run 2 | Run 1 |
| --- | --- | --- |
| Idle 4 s | 3.8 / 4.6 (1044) | 3.8 / 4.5 (1044) |
| A waist river stopping 3.4 m short of the left edge | 4.0 / 23.9 (997) | 4.1 / 28.1 (985) |
| Its erase | 4.3 / 22.1 (950) | 4.1 / 20.5 (948) |
| The same river drawn past the left edge (a third exit) | 4.2 / 45.3 (1478) | 4.2 / 45.3 (1494) |
| Its erase (the exit goes) | 4.2 / 21.7 (977) | 4.3 / 23.0 (960) |

The refresh after each (`p6_perf.gd water_timing`): the worker's build (water mesh and skirt
parts) 697 / 692 ms for the short stroke and its erase with two exits on the map, 913 ms after
the stroke to the edge (three exits), 699 ms after its erase; 408 ms after the first stroke
of the map (one exit); the main-thread swap 18.0-22.3 ms in every case. `apply_river_exits`
timed alone (`apply_bench`, the skirt rebuilt with the map's parts): 1.5 ms with one exit,
2.3 ms with two. **Verdict: the exits cost the main thread about 2 ms per refresh, inside a
swap that did not change (18-22 ms); their worker time, about 280 ms per exit on the map,
is rebuilt on every water edit while any exit exists, so a water edit on a map with exits
lands 0.3-0.6 s later than on one without, under no frame.** The one dearer frame is the
stroke that reaches the edge: 45.3 ms in both runs against 24-28 ms for the stroke that stops
short. Its main-thread parts put it in the carve's ground step (`ground` 41.8 ms, 48.2 for
the ankle stream to the right edge, against 5.6-14.3 ms for strokes inside the map), which
also updates the skirt's edge in place when the carve reaches the boundary; that is the
likely cause and was not profiled further.

### Edge follow-ups (P6-3, 2026-10-05)

Two fixes, measured with `jobs/p6_perf_build.json` (now also `cache_check` and
`mirror_bench`; `water_timing` adds the terrain's last in-place skirt refresh), the same
settings as above, one process per run, `gpu_state` 31-36 % P8 270-315 MHz at the start and
84-85 % P0 1920-1935 MHz at the end. "Before" is a run of this job at the start of P6-3 (the
look fixes in, neither of these): its numbers match P6-2's.

**The 45 ms frame of a stroke carved to the edge** was the skirt's CPU vertex mirror:
`refresh_skirt()` made it from the document (`TerrainMeshBuilder.skirt_vertex_mirror`, 34.0 ms
on the main thread) on the first edge edit after every skirt rebuild, and a water refresh
with exits rebuilds the skirt. The mirror now comes with the skirt parts, read off the built
arrays on the worker (`skirt_mirror_of`, 3.4 ms); the in-place refresh itself is 1.7-2.1 ms.

**The exits rebuilt on every water edit** are now cached per window and per mouth
(`RiverExitMesh.build`; `systems/water.md` "Past the map edge"). Its first in-game run missed
every piece: the ring distances, hashed as doubles, gave different keys on the worker and
the main thread though equal to nine decimals (`cache_check`); they enter the key in whole
micrometers now, and `cache_check` finds 0 of 4 pieces to rebuild.

| `_p6_perf_exits`, zoom 24 | Before: CPU ms median / worst (n) | After | Worker build, before -> after |
| --- | --- | --- | --- |
| Idle 4 s | 3.8 / 4.9 (1029) | 3.8 / 4.7 (1037) | - |
| Waist river stopping 3.4 m short of the left edge | 4.2 / 23.3 (968) | 4.1 / 23.6 (988) | 669 -> 105 ms |
| Its erase | 4.3 / 22.0 (935) | 4.2 / 29.3 (944) | 704 -> 99 ms |
| The same river drawn past the left edge (a third exit) | 4.2 / 46.3 (1470) | 4.2 / 30.9 (1465) | 885 -> 300 ms |
| Its erase | 4.2 / 22.8 (968) | 4.2 / 29.5 (963) | 694 -> 106 ms |

The carve's ground step for the stroke to the left edge: 42.5 -> 7.3 ms (8.1 in the run with
the mirror fix alone, whose worst frame was 26.1 ms); for the ankle stream to the right edge
48.5 -> 14.0-15.3 ms. The worker build is the water mesh plus the skirt parts; the bake
(113-163 ms) and the main-thread swap (18-22 ms) did not change. `skirt_parts` on the
two-exit map: 593-605 ms built from nothing (a load), 51.5 ms with the skirt's own exits lent
and nothing changed (0 pieces built): the skirt ring and its mirror. **Verdict: an edit away
from the exits lands its water 0.55-0.6 s sooner, one that adds an exit builds only that
exit, and the stroke to the edge's worst frame is back with the others'.** The two erases'
worst frames rose from 22-23 to 29-30 ms in the after run (one sample each); the refresh now
lands about 0.6 s sooner, inside the stroke's other end-of-stroke work rather than after it,
which is the likely reason; not profiled. The exit geometry after P6-3's look fixes: patch
27,625 and ribbon 1,179 vertices for the two exits (P6-2: 28,000 and 1,098; the ribbon runs
on to a fade of 0). A load still builds every exit (the cache helps refreshes only).

### Ponds past the edge (P6-4, 2026-10-05)

`jobs/p6_perf_build.json` now ends with a third map, `_p6_perf_ponds`: `_p6_perf_exits`'s two
rivers and a wide deep pond painted against the near edge (radius 4 m, a 14.5 m wet span; its
lobe, by the seed, an open lake: 50.9 m). `jobs/p6_perf_ponds_play.json` (new, about 2.5
minutes, the pinned `override.cfg`, which it deletes) loads `_p6_perf_exits` and
`_p6_perf_ponds` in turn and measures both at zoom 20 panned to the pond's edge (look_at
-13.5, 27). `gpu_state` 38-39 % P8 255 MHz at each start, 85-96 % P0 1665-1950 MHz at the ends.
Measured before the lobe's end got its own rounding (P6-4's last look fix, which changes only
the half-width table; not re-run).

- **Build (worker):** `skirt_parts` 866-872 ms against 611 ms for the two rivers alone, so
  **about 260 ms per pond exit**, a river exit's cost (the patch is the cost: 12,625 more patch
  vertices, 986 more water vertices). Cached with nothing changed: 57.9 ms (51.4 without the
  pond), 0 pieces built; `cache_check` 0 of 5 across threads. `apply_river_exits` 3.2 ms
  (2.2). Painting the pond to the edge: worst frame 25.4 ms over 1,389 (the rivers' strokes
  24-30 ms in the same run), its refresh's worker build 709 ms (the new exit built), the swap
  22.9 ms.
- **Load:** warm, three interleaved rounds, 1,665 / 1,681 / 1,687 ms without the pond and
  1,901 / 1,883 / 1,955 ms with it: **about +235 ms, on the worker; the worst frame does not
  move** (198-208 against 203-206 ms). Static memory +2.7 MB, vertex buffers +0.7 MB.
- **Draw at the edge:** zoom 20 on the pond's edge, GPU median, two loads of each map in turn:
  2.738 / 2.846 ms without the pond, 3.016 / 3.035 ms with it (the view's own draw count fell,
  299 to 258, where the pond replaced plants): **about +0.23 ms**. The pond's water shown /
  hidden / shown / hidden: 3.038 / 2.907 / 3.068 / 2.910 ms, so the water past the edge (the
  one ribbon surface, the rivers' water in it) is about 0.14 ms of it; the whole skirt hidden
  1.556 ms.

### Erase frame and the stroke's patch (2026-10-05)

**The erase's 29-30 ms frame held.** `jobs/p6_perf_build.json`, two clean runs before the fix
(one more, run while another session rendered, idle median 35 ms, discarded): the short river's
erase 29.7 / 29.7 ms worst, the edge river's erase 24.9 / 30.4, the strokes 23.2-27.3 and
32.1-33.7. `water_timing` now splits the main-thread swap (`AuthoredWater.last_swap_parts`):
18-24 ms of it was `mesh`, 13.7-16.1 ms, all of it `surface_set_material` on the carrier
material that hands the flow texture to `process_water_meshes`. A BaseMaterial3D's generated
shader is shared by the materials with its feature set and freed with the last of them; each
swap freed the old carrier and so the shader, and the new carrier built it again. The same
level loaded from disk paid 0.3 ms (a carrier from the load kept it alive), which is why a
dressed session (`jobs/pol_p6_erase.json`) never showed it and a new map
(`jobs/pol_p6_newmap.json`) always did. One carrier is now kept for the session
(`AuthoredWater._keep_carrier_shader`), warmed as the Water tool opens (`warm_flow_carrier`).

| `_p6_perf_exits`, zoom 24, CPU worst ms | Before (two runs) | After (two runs) |
| --- | --- | --- |
| Waist river stopping 3.4 m short of the left edge | 23.2 / 27.3 | 11.6 / 10.5 |
| Its erase | 29.7 / 29.7 | 9.0 / 11.7 |
| The same river drawn past the left edge | 33.7 / 32.1 | 15.4 / 13.3 |
| Its erase | 24.9 / 30.4 | 10.0 / 12.7 |
| A deep pond painted to the near edge | 28.8 / 25.9 | 20.9 / 21.9 |

The swap 18.3-25.7 -> 4.6-10.2 ms (`mesh` 0.3-0.6; what is left is the surfaces' concave
shapes, 2-5 ms, and `apply_river_exits`, 1.6-3.2). Medians 4.8-5.3 ms in every window of both
(idle 4.8-5.1, against 3.8 in the P6-3 runs; the close-zoom canopy work landed in between). The
first stroke of a new map still has one 22-23 ms frame, the carve's own ground and dressing
upload (`ground` 9-15, `dressing_upload` 18-20 ms), not the swap.

**The stroke's patch.** During a sculpt stroke on the edge the exits' patch now moves with the
in-place skirt (`SkirtExits.update_channel_in_place`, `systems/water.md` "Past the map edge"):
1.8 ms headless for the 18 columns of a 4.5 m strip in one call (normals re-encoded only where
they change: an inner column's ring 0), so a dab's own few columns cost well under that.

## Map size sweep (2026-10-09)

What a bigger authored map costs, to set the custom-size range: the worst-case look (forest
Terraces seed 3: a river with two falls and a plank crossing at every size; every sample
painted with two of eight ground surfaces; the forest filled to density 255) at 200, 250,
300, 350, 400 and 400 x 200 ft. Tooling and commands: `tools/map_size/README.md`. Sizes over
320 ft and the non-square map needed two patches that were reverted afterwards
(`MapDocument.MAX_SIZE_CELLS` 64 -> 80, a `depth_ft` key in `NewMap.from_spec`). Debug
build, RTX 3080, window 1920x1080 (the play job with the pinned `override.cfg`), vsync off for
frame windows. **The GPU was not idle**: `perf.gd gpu_state` read 89-91 % at P3 780 MHz on the
title at the start of both jobs (earlier passes read 29-38 % at P8), so absolute times are
indicative; compare rows within the table.

| Size (ft) | Samples | Document build ms | Open ms | Fill regen ms | ttmap MB (sent) | 4 peers s | Static / video / WS MB, authoring |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 200 | 245 x 245 | 794 | 3,658 (cold) | 5,698 | 1.10 | 4.4 | 370 / 1,674 / 1,480 |
| 250 | 306 x 306 | 1,129 | 2,437 | 7,036 | 1.73 | 6.9 | 382 / 1,678 / 1,564 |
| 300 | 367 x 367 | 1,524 | 3,124 | 8,863 | 2.48 | 9.9 | 395 / 1,681 / 1,589 |
| 350 | 428 x 428 | 2,001 | 3,493 | 10,772 | 3.38 | 13.5 | 411 / 1,687 / 1,635 |
| 400 | 489 x 489 | 2,567 | 4,067 | 14,331 | 4.44 | 17.7 | 430 / 1,702 / 1,640 |
| 400 x 200 | 489 x 245 | 1,261 | 2,707 | 8,678 | 2.22 | 8.9 | 389 / 1,680 / 1,544 |

Document build: `gen.gd time`, `NewMap.from_spec` headless on one thread, median of three (it
runs on a worker under the loading screen in the game; Flat alone is 197-754 ms). Open: the
loading screen from Create to drop (`perf.gd author`). Fill regen: `paint` and `fill` to
`wait_ready` (the whole scatter regenerated at full density). ttmap: the saved level's
`map.ttmap`; zstd gains nothing on it, so it is also what `AssetStreamer` sends, and "4 peers"
is four sends in turn at 1 MiB/s. Everything grows close to linearly with the area. Rows at
400 ft: 120,360, the largest asset 21,926, far from the 1M / 200K caps.

Play and authoring, GPU median ms (CPU median), one run, levels interleaved, 200 ft again at
the end; whole-map zoom in play via `dump.gd fit_zoom`:

| Size (ft) | Warm load ms | Home | Zoom 20 | Play whole map | Authoring whole map | Whole-map prims / draws | Foliage shown |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 200 | 2,638 / 2,799 | 11.0 (12.7) | 14.2 (15.1) | 11.2 (12.4) | 17.1 (18.0) | 3.0M / 1,555 | 100 % |
| 250 | 2,754 / 2,941 | 11.7 (12.7) | 13.8 (14.6) | 12.8 (13.6) | 34.4 (38.2) | 4.8M / 2,052 | 100 % |
| 300 | 3,324 / 3,547 | 12.7 (13.4) | 15.1 (15.9) | 14.3 (15.0) | 45.9 (65.9) | 6.9M / 3,137 | 100 % |
| 350 | 3,741 / 3,888 | 6.1 (11.9) | 12.7 (13.3) | 13.9 (14.7) | 44.3 (65.5) | 8.4M / 4,403 | 89 % |
| 400 | 4,329 / 4,292 | 5.4 (11.4) | 12.4 (13.3) | 13.1 (16.6) | 51.1 (69.0) | 8.6M / 5,736 | 67 % |
| 400 x 200 | 3,306 / 3,567 | 11.6 (12.4) | 13.8 (14.6) | 14.5 (15.2) | 38.3 (65.1) | 6.2M / 3,004 | 100 % |
| 200 again | | 6.0 (6.8) | 13.5 (14.3) | 7.9 (12.0) | 17.9 (18.7) | | |

**Verdict: in play at the table camera a bigger map costs nothing measurable; the builder's
whole-map view and the foliage budget are what grow.** Home and zoom 20 draw 1.3-1.8M and
2.1-3.0M primitives at every size (chunked foliage, the play view capped at 20), and their
times show no trend; the 200 ft drift check held at zoom 20 (14.2 -> 13.5) but not at Home
(11.0 -> 6.0), so Home differences here are contention noise. Loads stay under 4.5 s and
memory grows by about 56 MB static from 200 to 400 ft. The whole-map view grows with the
area until the default 8M foliage budget caps it (from about 330 ft a full forest is thinned
map-wide: 89 % shown at 350, 67 % at 400). Authoring at that view costs 2-3x play at the same
primitives and is CPU-bound from 300 ft (65-69 ms), unprofiled. Above 320 ft the document
format refuses the map (64 cells), and an older peer would too. The recommendation drawn
from this (custom sizes up to 250 ft recommended, 320 ft hard) is in the v0.2 evaluation's
size probe.

## Painted backdrop (2026-10-10, indicative)

The full-screen backdrop shader the title, the room and a map load stand on
(`PaintedBackdrop`, `shaders/ui_backdrop.gdshader`; UI_SYSTEMS.md "Painted backdrop"). The
title at a 1920x1080 window, the real library, the backdrop shown / hidden / shown in one run
(`probes/backdrop.gd gpu_start` / `gpu_stop` / `shown`, sampling the window viewport's own GPU
time every frame for 2.5 s, vsync off; the `gpu` op samples the 3D world's viewport, which the
title has not got). RTX 3080, debug build, other sessions running net tests on the CPU at the
time, so absolute times are indicative. GPU median ms (p10 / p90, frames):

| Backdrop | Shown #1 | Hidden | Shown #2 |
| --- | --- | --- | --- |
| Title, 1920x1080 | 0.259 (0.258 / 0.281, 3,483) | 0.123 (0.122 / 0.124, 5,018) | 0.260 (0.258 / 0.261, 3,913) |
| Title, 1920x1080, round 2 shapes | 0.283 (0.282 / 0.285, 3,586) | 0.128 (0.127 / 0.129, 4,816) | 0.284 (0.283 / 0.285, 3,533) |

**About 0.14 ms of GPU for the whole screen at 1080p**, steady across the two shown windows;
**about 0.16 ms** with round 2's shapes (the distant range, the halo's bloom and three poplars,
the legibility zones gone; same procedure, 2026-10-10). Since card calm-gradients (2026-10-10)
the backdrop is a plain three-stop gradient with no scenery, so these numbers are an upper
bound; it has not been re-measured.
It draws only outside play (a hidden backdrop draws nothing), so it never costs the table a
frame; during a map load the loading overlay's backdrop and the title's under it both draw
until the title is freed.

## Broadleaf clump crowns (A2, 2026-10-11)

treecube f03e63f made the A2 crowns the broadleaf default: fewer, larger clump-painted cards,
folded along a diagonal, with per-limb shading. Oak, birch, poplar and bush lose 11-17 % of
their triangles, but each crown carries about 1.3x (bush) to 1.65x (oak) more alpha-tested
card area, so the question was whether fill outweighs the triangles saved. The palette went in
as `palette_version` `0e0b6d6-dirty` (the f03e63f crowns, built before that commit).

**How.** The pinned procedure ("How to measure without fooling yourself"): RTX 3080, render-job
harness at a real 1920x1080 window, `override.cfg` pinning the viewport (deleted by each job at
startup), `vsync_off`, `perf.gd` sampling every frame, the user's graphics settings unchanged,
debug build. Before every job no other Godot or Blender was running (one wait of about 15
minutes for another session's two full GUT runs) and `nvidia-smi` read 7-38 %, P5-P8, 40-44 C,
desktop processes only; `gpu_state` in each run read P3 before the frames. Two 200 ft new maps
at seed 1234, saved once on the old palette and played on each palette: `_looks_a2_forest`
(temperate forest, 4,901 instances in 582 nodes) and `_looks_a2_birch` (birch woodland, 5,032
in 554). Each run plays the levels in the order forest, birch, birch, forest; per level 8 s
windows at home (zoom 13.85) and zoom 20, each with scatter shown and then hidden (`perf.gd
scatter`), so every window has an in-run reference. Foliage cost = shown minus hidden GPU
median. Runs: old palette (old 1), new palette, old palette again by `git checkout` (old 2,
the drift check), new palette again (new 3, the quiet run the verdict uses). All levels
deleted afterwards.

**The birch level could not be replayed on the new palette.** The A2 palette is not the same
asset set: alpine meadow and birch woodland each lose and gain ground-cover ids (birch loses
six Grass_Short, two Fern_Small, a daisy, a litter and a stone cluster and gains bluebells, a
daisy, litter and stones; 20 ids each way, 199 assets as before), apparently because the
crown change shifts each package's later random variant draws. A saved document keeps asset
ids, so `_looks_a2_birch` played on the new palette with 1,234 of its 5,032 instances. Birch
was measured on a twin built on the new palette (`_looks_a2_birch_new`, same size and seed,
4,935 instances in 544 nodes, whole-map scatter 1.25M primitives against 0.65M), so its
numbers mix the crowns with a different ground cover. Temperate forest keeps every id and is
the clean comparison.

GPU ms, median / p95, both rounds of a run (r1; r2):

| Level, zoom | Palette (run) | Draws, prims (shadow draws, prims) | Shown | Hidden median | Foliage |
| --- | --- | --- | --- | --- | --- |
| forest, home | old (1) | 509, 454,870 (238, 316,405) | 3.258 / 4.560; 3.469 / 5.030 | 2.300; 2.339 | 0.958; 1.130 |
| forest, home | old (2) | same | 3.286 / 4.581; 3.488 / 4.355 | 2.315; 2.362 | 0.971; 1.126 |
| forest, home | new (3) | 509, 435,942 (240, 295,929) | 3.511 / 4.302; 3.674 / 4.564 | 2.343; 2.384 | 1.168; 1.290 |
| forest, home | new (first run) | same | 3.463 / 5.163; 3.922 / 5.538 | 2.317; 2.370 | 1.146; 1.552 |
| forest, zoom 20 | old (1) | 744, 677,148 (302, 363,313) | 4.169 / 5.624; 4.194 / 5.738 | 2.837; 2.879 | 1.332; 1.315 |
| forest, zoom 20 | old (2) | same | 4.133 / 5.675; 4.200 / 5.128 | 2.861; 2.907 | 1.272; 1.293 |
| forest, zoom 20 | new (3) | 746, 655,472 (302, 335,713) | 4.364 / 5.586; 4.422 / 5.428 | 2.910; 2.922 | 1.454; 1.500 |
| forest, zoom 20 | new (first run) | same | 4.766 / 6.321; 4.868 / 6.353 | 2.865; 2.891 | 1.901; 1.977 |
| birch, home | old (1) | 430, 412,644 (226, 312,616) | 3.157 / 4.573; 3.137 / 4.542 | 2.324; 2.338 | 0.833; 0.799 |
| birch, home | old (2) | same | 3.189 / 4.027; 3.143 / 3.967 | 2.344; 2.349 | 0.845; 0.794 |
| birch twin, home | new (3) | 483, 702,782 (234, 331,362) | 3.465 / 4.318; 3.454 / 4.306 | 2.366; 2.367 | 1.099; 1.087 |
| birch, zoom 20 | old (1) | 601 / 630, 581,608 / 624,176 | 3.917 / 5.422; 3.983 / 5.455 | 2.637; 2.690 | 1.280; 1.293 |
| birch, zoom 20 | old (2) | 630, 624,176 (270, 384,574) | 3.991 / 4.998; 3.948 / 4.884 | 2.687; 2.714 | 1.304; 1.234 |
| birch twin, zoom 20 | new (3) | 712, 1,093,816 (290, 396,981) | 4.391 / 5.340; 4.434 / 5.381 | 2.723; 2.717 | 1.668; 1.717 |

The first new-palette run's birch numbers are left out: it played the old birch level with
three quarters of its instances gone, then the twin with the 20 new GLBs imported under
Godot's defaults (extracted textures, LODs, shadow meshes; corrected before new 3). Old 1's
birch zoom 20 framed two different views (601 and 630 draws) in its two rounds.

**Primitives and draws as expected.** On the same forest level primitives fall 4.2 % at home
(454,870 to 435,942), 3.2 % at zoom 20 and 6.5 % in the shadow pass (316,405 to 295,929);
the whole-map scatter falls 736,726 to 706,058. Draws stay at 509 at home and move 744 to 746
at zoom 20. The fall is small because grass and flowers carry most of a forest's primitives.

**Drift check.** Old 1 and old 2 agree on the forest's foliage cost within 0.013 ms at home
and 0.06 ms at zoom 20; the hidden references of all runs sit within 0.09 ms. The old/new
difference in the quiet run is 0.18 ms at home and 0.17 ms at zoom 20, larger than the
drift, so the result stands, though not by a wide margin.

**Verdict: the clump crowns cost a little more GPU than they save, about 15 % of the
forest's foliage cost.** In the quiet run temperate forest's foliage cost rises from 1.05 to
1.23 ms at home (+17.5 %) and from 1.30 to 1.48 ms at zoom 20 (+13 %): about 0.2 ms, while
drawing 3-4 % fewer primitives, so the larger alpha-tested card area costs more fill than
the triangles saved. The first new-palette run read higher (+29 % and +48 %, the zoom 20 shown
window 0.4 ms slower than in run 3 with the same hidden reference), so the new palette's
run-to-run spread is wider than the old one's; read +13 to +48 % as the range and +15 % as
the likely value. Birch woodland's twin reads +33 % at both zooms, but with 70 % more visible
primitives from its changed ground cover that is not the crowns' cost. Absolute frame times
stay small: the forest at zoom 20 at 4.4 ms GPU median (about 225 fps).

**Foliage shadow caster push (stable palette install, 2026-10-11).** The clump crowns' large
lit cards showed a fine regular dot pattern at home zoom. Toggled one suspect at a time on the
same crown (temperate forest new map, seed 1234, home): it stayed with the lo-fi pass out (the
raw SubViewport), with alpha to coverage off (the no_aa variant; the game SubViewport runs
MSAA 0), with backlight 0 (already 0), with the canopy fade off, without normal maps (the
crowns carry none) and with mipmapped textures (the embedded atlases carry none); it went
with sun shadows off and faded with the sun's bias doubled and quadrupled. It is shadow acne:
the crown's cards shadowing themselves on the shadow map's texel grid (sun bias 0.02, normal
bias 0.1, four splits, 4096 atlas). `wind_foliage_include.gdshaderinc`
`shadow_caster_offset()` now pushes every foliage vertex except bark `shadow_caster_push`
(0.6 m) away from the light in any pass whose view axis is not the camera's, a shadow bias
for foliage alone (0.15 m still dotted, 0.3 m left patches, 0.6 m as clean as shadows off).
Shadows land where they did, since a directional light's push runs along its own rays; only
casters within 0.6 m of a receiver along the ray stop shadowing it. Cost: one branch and a
3x3 inverse per vertex in the shadow pass only, not measured.

## Painted foliage light and round 5 crowns (2026-10-12)

Treecube's round 5 palette (clump crowns with each clump's cards painted one flat tone) went in
together with the painted foliage light that shades them: `shaders/wind_foliage_painted.gdshader`
and its no-AA twin, picked per leaf material by the glTF extra `tt_foliage_light: "painted"`
(`docs/ASSET_PIPELINE.md` section 6, `utils/foliage_light.gd`). The variant adds a sun-ward
albedo ramp, an edge-on cut and silhouette ink in the fragment, replaces the engine's diffuse
and specular with a two-tone `light()`, and cuts the cards' ambient by the sun's weight. The
round 5 palette keeps every asset id, so saved levels replay on it unchanged. Every tree's
alpha-scissor leaf cards, painted or not, also take `FoliageLight.LEAF_SHADOW_PUSH` (2 m
instead of the shader's 0.6 m), which costs nothing measurable.

**How.** The pinned procedure, as for the A2 crowns above: RTX 3080, a real 1920x1080 window,
`override.cfg` pinning the viewport (deleted by each job at startup), `vsync_off`, `perf.gd`
sampling every frame, debug build, no other Godot or Blender running, `nvidia-smi` at 21-27 %,
P8, 41-43 C before each run. Two 200 ft new maps at seed 1234, saved once: `_looks_r5_forest`
(temperate forest, 4,893 instances in 586 nodes) and `_looks_r5_birch` (birch woodland, 4,917
in 543), played in the order forest, birch, birch, forest with 8 s windows at home (zoom 13.85)
and zoom 20, scatter shown then hidden. Foliage cost = shown minus hidden GPU median. Runs: old
1 (HEAD 4b62cdf: the previous palette and the previous shaders), new (round 5 palette and the
painted light), old 3 (HEAD again, from a clean git worktree, the drift check). The levels were
deleted afterwards.

GPU ms, median, both rounds of a run (r1; r2):

| Level, zoom | Run | Draws, prims (shadow draws, prims) | Shown | Hidden | Foliage |
| --- | --- | --- | --- | --- | --- |
| forest, home | old 1 | 491, 414,731 (271, 289,374) | 3.789; 3.840 | 2.294; 2.307 | 1.495; 1.533 |
| forest, home | old 3 | same | 3.880; 3.889 | 2.322; 2.336 | 1.558; 1.553 |
| forest, home | new | 493, 413,121 (261, 270,606) | 3.154; 3.238 | 2.299; 2.323 | 0.855; 0.915 |
| forest, zoom 20 | old 1 | 706, 616,932 (342, 326,732) | 4.693; 4.781 | 2.818; 2.829 | 1.875; 1.952 |
| forest, zoom 20 | old 3 | same | 4.694; 4.625 | 2.856; 2.868 | 1.838; 1.757 |
| forest, zoom 20 | new | 706, 610,054 (342, 316,982) | 3.815; 3.768 | 2.838; 2.844 | 0.977; 0.924 |
| birch, home | old 1 | 476, 639,835 (225, 271,618) | 3.296; 3.266 | 2.295; 2.304 | 1.001; 0.962 |
| birch, home | old 3 | same | 3.327; 3.336 | 2.325; 2.334 | 1.002; 1.002 |
| birch, home | new | 480, 657,549 (223, 280,374) | 3.040; 3.014 | 2.304; 2.304 | 0.736; 0.710 |
| birch, zoom 20 | old 1 | 711, 1,017,965 (283, 329,435) | 4.263; 4.276 | 2.627; 2.629 | 1.636; 1.647 |
| birch, zoom 20 | old 3 | same | 4.252; 4.319 | 2.670; 2.673 | 1.582; 1.646 |
| birch, zoom 20 | new | 705, 1,022,953 (281, 339,073) | 3.790; 3.819 | 2.646; 2.654 | 1.144; 1.165 |

**Drift check.** Old 1 and old 3 agree on foliage cost within 0.06 ms at forest home, 0.12 ms
at forest zoom 20 and 0.03 ms on birch; every hidden reference sits within 0.05 ms of its
counterparts. The old/new differences (0.27 to 0.90 ms) are several times the drift.

**Primitives** barely move: -0.4 % (forest home) to +2.8 % (birch home) in the camera pass, -6.5
% to +3.2 % in the shadow pass, draws within 6. So the saving is per-pixel: the round 5 cards
cover less alpha-tested area than the A2 cards, and the painted `light()` is cheaper than
Burley plus GGX. These runs change both at once and do not separate the two.

**Verdict: the round 5 crowns with the painted light cost about 40 % less foliage GPU time than
the A2 crowns they replace.** Forest foliage falls from 1.53 to 0.89 ms at home (-42 %) and
from 1.86 to 0.95 ms at zoom 20 (-49 %); birch from 0.99 to 0.72 ms (-27 %) and 1.63 to 1.15 ms
(-29 %); the forest at zoom 20 now draws in 3.8 ms GPU median against 4.7, more than paying
back the A2 crowns' +15 %.

**A burning broadleaf tree loses the painted light** (for the fire work). `FireSweep` swaps a
burning tree's materials to `wind_foliage_burn.gdshader`, which keeps its own `vertex()` and
`fragment()`, does not define `FOLIAGE_PAINTED_LIGHT` and was left untouched by this change
(its output is unchanged: the shared include's new uniforms and functions sit inside
`#ifdef FOLIAGE_PAINTED_LIGHT` blocks). So when a painted crown catches, it switches from the
lime-to-teal painted shading to the ordinary Burley shading of its flat-toned cards in the same
frame, a visible step in its color. Giving the burn shader a painted twin (or the define) is
the fire owner's call.

**Low sun.** `FoliageLight.sun_value()` scales the sun's weight (`foliage_sun.w`, which sets how
much ambient the painted cards give up) by `smoothstep(0, 0.5, height)`, so a sun near the
horizon no longer starves the crowns: under the `outdoor_sunset` look at 18:30 (3.8 degrees up,
energy 0.47) the crowns read dark olive and muddy before (weight 0.47) and teal-green after
(weight 0.02). Noon and the overcast look at 13:00 are unchanged (the sun stands above 30
degrees).

**Tiered pines (treecube 12fee28, 2026-10-12; indicative, not the pinned procedure).** The
pines' frond crowns (about 80 % fewer triangles per pine) now carry the painted extra, so they
take the painted variant as well as the 2 m shadow push they already had. One quick same-session
comparison on a 200 ft boreal taiga new map at seed 1234 (3,176 instances in 536 nodes), home
zoom, `vsync_off`, 8 s `perf.gd` windows, scatter shown then hidden, twice, the old palette and
then the new one installed: camera primitives 525,662 to 274,532 and shadow primitives 559,150
to 258,322 (-48 % and -54 %); GPU median 3.37 and 3.68 ms shown before, 2.18 and 2.39 ms after
(about -1.2 ms, -35 %), with the hidden reference at 2.40/2.46 before and 2.46/2.49 after (drift
under 0.06 ms). With the new pines the shown frame is cheaper than the hidden one, because the
crowns cover ground whose shader costs more per pixel than theirs, so a "foliage cost"
subtraction no longer means much on this map.

**Grass variety (treecube 958dbbe, 2026-10-12; indicative, not the pinned procedure).** The new
grass card styles raise the grassland's card area by about 10 % (19.3 m2 of card per m2 of
ground, was 17.5; treecube `docs/looks/grass.md`) at about the same instance count. One
same-session sample on a 200 ft grassland meadow new map at seed 1234 (6,515 instances in 583
nodes, 717,025 camera primitives), home zoom, canopy fade off, `vsync_off`, 5 s `perf.gd`
windows: GPU median 2.457 ms shown, 2.312 ms with the scatter hidden, 2.666 ms shown again
(p95 3.209 / 3.075 / 3.460). Foliage over the hidden reference is 0.15 / 0.35 ms, against the
maker's 0.10 / 0.37 for the same palette and today's 0.13 / 0.30 in their own sessions; the two
shown samples differ by 0.21 ms, so no change is measurable at this frame time.

**Flowers (treecube e30c00a, 2026-10-12; indicative, not the pinned procedure).** The new
stemless `flower_carpet` cards have the largest alpha-tested area per plant of any ground species
(a grassland carpet is about 1.1 to 1.6 m across). One same-session sample on a 200 ft grassland
meadow new map at seed 1234 (6,429 scatter instances in 582 nodes; `perf.gd info`: 245,309 camera
primitives in 476 draws, 73,074 shadow primitives), home zoom, canopy fade off, `vsync_off`, 5 s
`perf.gd` windows: GPU median 2.400 ms shown, 2.342 ms with the scatter hidden, 2.478 ms shown
again (p95 2.838 / 2.796 / 2.913). Foliage over the hidden reference is 0.06 / 0.14 ms, below the
grass-variety sample's 0.15 / 0.35 and within its 0.2 ms run-to-run spread: the carpets add no
measurable cost at this frame time.

**The edge-on cut and the canopy fade from the rest pose (treewind, 2026-11-08): not measured.**
Leaf cards popped in and out as the crowns swayed, and zooming in on a pine cut whole wedges out
of it. Both came from the edge-on cut: it took the card's face from the swayed position, so a
card whose facing sat at `foliage_edge_on_band` crossed it with the flutter, and it used the
perspective ray `normalize(-VERTEX)` under the orthographic orbit camera, whose origin moves in
with the zoom to a few meters from a tall crown (or behind it, past the canopy near-plane hold).
Measured on a 100 ft temperate forest new map, wind frozen, share of the half-size frame the cut
removes: home 1.95%, zoom 5 4.10% (0.25% for the same frame with the camera 60 m back along its
axis), zoom 3 0.99%. Now every wind variant writes a `rest_view` varying (the vertex's view-space
position before the wind, one `MODELVIEW_MATRIX` multiply in `vertex()`, for grass too); the cut
(`card_facing`) and the canopy fade read it, and the cut's ray is the camera axis for an
orthographic camera: home 0.44%, zoom 5 0.25% (the same with the camera 60 m back), zoom 3
0.23%, and the cut set no longer moves with the wind. The extra vec3 varying and multiply were
not timed with the pinned procedure; time them before calling the change free.

## Ground look and grass masses (ground ship, 2026-10-15)

The round 20 ground look (`GroundLookBake`, the zoned ground and the tuft shading) and the grass
masses shipped with the ground ship palette (treecube 020bbdc, ASSET_PIPELINE section 9) untimed;
this is their timing, against main before the ship (94e18825), on grassland and savanna.
**Verdict: the ship costs 0.6-0.9 ms GPU per frame on a looked map (+23-26 %), 4.4 ms GPU median
at its heaviest view, inside every play figure of the pinned passes. Most of it is the ground
shader, and a third to three fifths of that is paid with the look gated off, so by every
authored map.** Per stroke, each restamp of the masses compiles two canvas pipelines (a 19 ms frame);
a new map's scatter takes 1.5 s longer to grow.

**How.** RTX 3080; `perf.gd gpu_state` (`nvidia-smi`) at the start of every job: 34-43 %, P8,
42-46 C (desktop only). A real 1920x1080 window, `override.cfg` pinning the viewport (deleted by
each job at startup), vsync off at runtime (`vsync_off`; `user://settings.cfg` untouched), the
user's graphics settings, debug build, nothing else running. Each build made its own levels with
its own code (new 200 ft flat maps, seed 1234: `grassland_meadow_summer_s1`, 7,018 instances in
540 nodes on the ship, 8,926 in 560 on main; `savanna_summer_s1`, 7,313 in 437 on the ship) and
played them (play mode) after one warm-up load each, in the order grassland, savanna, savanna,
grassland. Each visit swept configurations at home (zoom 13.85) and at zoom 26: per
configuration a 1.5 s settle, `perf.gd info` and 4 s of per-frame samples (world viewport GPU
time, 790-2,950 samples per window; the medians below). Camera primitives and draws matched per
configuration across visits and runs. Runs: ship (r1), main, ship again (r2). The in-run
reference `std` (scatter and skirt hidden, every terrain chunk drawn with one
StandardMaterial3D) read 0.836-0.879 ms in every valid window of all three runs, so the
ship-against-main difference is not drift. (`perf.gd ground_std` throws at the removed `tile_m`
uniform on its first call and leaves a half-built StandardMaterial3D, uv scale 1, that the later
calls apply in both builds: each run's first `std` window is void.) The pre-ship code was
hot-swapped in through `Shader.code` (`authored_ground.gdshaderinc` and
`wind_foliage_main.gdshaderinc` read from a 94e18825 checkout); the probe confirmed that all 25
(grassland) and 19 (savanna) scatter materials and the terrain draw the swapped shaders. Jobs
`tools/render_jobs/jobs/ground_timing_{build,play,cleanup}.json`, probe
`probes/ground_timing.gd` (JOBS.md); the levels were deleted afterwards.

**Noise.** The first window of each run reads low (the clock coming up; dropped below), two
`full` windows of one sweep differ by up to 0.17 ms, and the grassland zoom 26 `bare` window read
0.35-0.4 ms higher in r1 than in r2, both visits, with identical primitives (every other
configuration agreed within 0.1 ms). Differences under about 0.1 ms are not measurable here, and
the grassland zoom 26 rows that use `bare` are indicative (their ranges show it).

GPU ms, median: the full frame (every `full` and `full_again` window), the scatter hidden (`bare`:
ground and skirt) and the reference. Main, two visits; ship, r1 and r2, two visits each:

| View | Main: full; bare | Ship: full; bare | Ship - main, full | Full / std, main -> ship |
| --- | --- | --- | --- | --- |
| grassland, home | 2.60-2.67; 2.44-2.54 | 3.21-3.27; 3.16-3.36 | +0.60 | 3.08 -> 3.77 |
| grassland, z26 | 3.30-3.44; 3.05-3.15 | 4.04-4.24; 3.54-3.95 | +0.79 | 3.92 -> 4.89 |
| savanna, home | 2.65-2.67; 2.38-2.39 | 3.26-3.36; 2.92-3.05 | +0.64 | 3.09 -> 3.84 |
| savanna, z26 | 3.45-3.49; 2.94 | 4.32-4.41; 3.53-3.63 | +0.90 | 4.08 -> 5.11 |

Primitives barely move: grassland home draws 184,303 camera primitives in 416 draws on the ship
against 182,659 in 408 on main, shadow 73,074 on both; the masses cast no shadow (shadow
primitives are the same with them hidden). With the scatter hidden the ship's ground costs more
than its grass saves: at grassland home `bare` is dearer than `full`.

**Where it sits.** Ship toggles inside one sweep (configuration pairs, GPU ms, the four visits of
r1 and r2 as a range):

| Item (toggle pair) | grassland home | grassland z26 | savanna home | savanna z26 |
| --- | --- | --- | --- | --- |
| Ground, all the ship added, scatter hidden (`bare` - `bare_oldground`) | 0.81-0.99 | 0.62-1.06 | 0.53-0.65 | 0.54-0.66 |
| of it, the look path gated off (`bare_off` - `bare_oldground`) | 0.30-0.34 | 0.33-0.44 | 0.32-0.36 | 0.39-0.44 |
| of it, the look on (`bare` - `bare_off`) | 0.51-0.65 | 0.26-0.63 | 0.20-0.29 | 0.15-0.24 |
| within the look, the rims (`bare` - `bare_norim`) | 0.32-0.54 | 0.12-0.51 | 0.00-0.02 | 0.02-0.05 |
| within the look, the accent shape (`bare` - `bare_plain`) | 0.29-0.39 | 0.05-0.38 | 0.02-0.06 | 0.00-0.08 |
| Ship shaders in the full frame (`full_again` - `all_oldcode`) | 0.62-0.67 | 0.49-0.60 | 0.45-0.52 | 0.38-0.42 |
| of it, the gated-off ground code (`full_off` - `all_oldcode`) | 0.22-0.23 | 0.23-0.26 | 0.26-0.32 | 0.23-0.27 |
| of it, the look and tuft gates on (`full_again` - `full_off`) | 0.40-0.45 | 0.25-0.36 | 0.13-0.26 | 0.15-0.17 |
| the tuft gate alone (`full_again` - `tuft_off`) | 0.00-0.06 | -0.06-0.15 | -0.04-0.12 | -0.03-0.02 |
| the foliage include's look code (`full_again` - `grass_oldcode`) | 0.02-0.04 | 0.02-0.03 | 0.00-0.02 | 0.02-0.04 |
| Masses (`full_again` - `nomass`: every massed asset hidden) | -0.18-0.00 | 0.15-0.50 | 0.09-0.28 | 0.62-0.71 |
| Scatter content against main (ship rows, pre-ship shaders, `all_oldcode` - main `full`; cross-run) | -0.04 | +0.24 | +0.18 | +0.51 |

The parts add up: ship shaders plus scatter content give the ship-minus-main column of the first
table within 0.03 ms. `bare_off` sets look_present 0 on the ground and skirt (what a map with no
looked biome binds); `bare_oldground` swaps in the pre-ship ground include; `norim` zeroes the
accent and path rim widths and the wet core (the rim path is skipped); `plain` sets every slot's
accent shape to no stretch and no break; `tuft_off` sets zone_tuft_strength 0 (a Blender map's
grass); `nomass` hides every MultiMesh with custom data (the massed assets, their unanchored rows
included).

**Ranked, largest first.**

1. **The ground shader's look code: 0.38-0.67 ms of the full frame** (0.5-1.1 ms with the
   scatter hidden). Two parts, each isolated by a toggle:
   - *The look path gated off: 0.22-0.32 ms of the full frame, 0.30-0.44 ms bare*
     (`full_off` / `bare_off` against the pre-ship include). It is paid with look_present 0, so
     by every authored map, a map of taiga, badlands or burnt forest included, and by a looked
     map's unlooked pixels. The gate is a uniform branch, so the cost is the code's presence
     (registers, the reshaped accent and blend loops), not its work.
   - *The look on: 0.13-0.45 ms of the full frame* (grassland 0.25-0.45, savanna 0.13-0.26),
     0.15-0.65 bare (`full_again` / `bare` against the gate off). On grassland mostly the rims
     (0.32-0.54 ms bare at home) and the accent shape's warp (0.29-0.39); the two overlap, since a
     rim-listed accent's field runs through the warp three times (center and two
     finite-difference probes), so they do not add. The savanna draws no rims (its rims stay off),
     so its 0.15-0.3 ms bare is the zones, the brush and the light.
2. **Scatter content: up to 0.51 ms** (savanna z26; +0.24 grassland z26, +0.18 savanna home, none
   at grassland home): the masses and round 20's grass drawn with the pre-ship shaders against
   main's rows, cross-run against the matching reference. The masses toggle alone: 0.62-0.71 ms
   at savanna z26, 0.09-0.5 elsewhere, below zero at grassland home (hiding them uncovers ground
   that costs more than they do). Content, not code: nothing here is separable without changing
   what is drawn. 3.3-3.5 % of the foliage primitive budget (below).
3. **The restamp after each stroke: one 18.4-19.0 ms frame** (authoring, vsync off, median 3.7
   ms), about 0.5 s after a stroke's regeneration lands (`DEBOUNCE_S`); main's worst frame in the
   same windows is 12.2-12.8 ms. That frame compiles two canvas pipelines every time (the
   recorder's pipeline counter goes 29, 31, 33, 35 over three strokes), because
   `GroundMassStamps._stamp_node` makes new CanvasItemMaterials (multiply and add) on every
   restamp, so their shaders are made anew; plus the CPU of collecting and drawing the stamps
   (a forced `rebake`, which also re-plans, takes 5.4-7.5 ms in `sync`) and the bake's
   re-render. A forced `rebake` shows the same, worst frame 25.4-28.6 ms.
4. **A new map grows its scatter 1.5-1.65 s later** (authoring, `perf.gd author`, two or three
   opens each): regeneration and growth done 5.28-5.42 s after the loading screen on the ship
   against 3.80-3.81 s on main (grassland), 4.21-4.36 against 2.57-2.65 s (savanna); the loading
   screen (805-856 ms) and the palette resolve (3.27-3.34 s) are equal. This is card 4b's scatter
   generation (below), on workers.
5. **A grassland brush dab: +0.4 s to land.** A 3 m dab at (2, 2) on the saved grassland, painted
   with badlands and then grassland again, twice: applied 1.56-1.63 s after the release on the
   ship against 1.15-1.18 s on main; the last worker job 360-394 ms against 325-335 ms; the worst
   frame while it lands 12.7-13.0 ms against 12.2-12.8, so the regeneration adds no hitch of its
   own (the restamp in item 3 is the hitch). Card 4b's headless slowest job (0.79 s against
   0.40 s) is one job of nine run serially; in game they run in parallel.
6. **The bake, once per map open (and per resize, restamp and sun turn).** GPU 0.43-0.54 ms per
   slot at 1090 px (a 200 ft map: 61 m plus 48 m of margin at 10 texels per meter), 1.42-1.77 ms
   at the 2048 px cap (maps over about 500 ft), measured by rendering the slot every frame with
   measurement on (an UPDATE_ONCE viewport reads 0). CPU: `sync` 0.5-0.7 ms in a play load
   (21-22 ms on a session's first new map); the session's first grass bind 22-49 ms (each grass
   albedo read back once for `zone_tuft_ref`; 0.45 ms once cached). A play load takes 853-881 ms
   on the ship against 784 ms on main (grassland) and 861-910 against 735-749 ms (savanna), worst
   frame 215-231 ms in both builds: +70-175 ms, of which the bake and bind are under 55 ms.
7. **The tuft shading: not measurable.** Its gate is 0.02 ms on average (-0.06 to 0.15 across
   windows) and the foliage include's look code 0.00-0.04 ms, every foliage material included.

**Shader warm-up.** A salted copy of `ground_light_field_bake.gdshader` (no cache holds it):
`get_rid()` 5.5-5.8 ms on the main thread, then one 225 ms frame when first drawn (217-219 ms
from `get_rid()` to drawn, one canvas pipeline). The bake shader stays in `COVERED_SHADERS`: in the
warm-up it costs one COMPILE frame with a 6 ms `get_rid()`, while uncovered its cold compile
would land in the first map open, whose worst frame is already 215-231 ms. How the 220 ms
splits between the shader compile the warm-up does and the pipeline it never draws was not
measured.

**Memory.** Texture memory +4.9 MB per looked biome at 200 ft (1090 px RGBA8; `bake_free` returns
exactly that, 1,455.6 to 1,450.7 MB, main's figure), buffers +2.0 MB (48.3-48.6 against
46.3-46.4 MB: the masses' custom data); at the 2048 px cap 16 MB per slot, 64 MB with four looked
biomes. Static memory about +2-3 MB.

**Against the budgets.** The heaviest view, savanna at zoom 26, draws in 4.32-4.41 ms GPU median
(CPU frame 4.9 ms, about 200 fps), at the top of the pinned passes' play range (2.5-4.6 ms) and
far inside 16.7 ms. The foliage is 7,018 and 7,313 instances, 260K and 277K primitives if every
instance drew, 3.3-3.5 % of the default 8M budget; camera primitives 184K-360K.

**Exact or pixel-identical leads for the optimization card,** in the order above:

1. Compile the look path behind a `#define` (a looked and a plain variant of the ground and
   skirt shaders) and bind the looked one only when a biome on the map carries a look. A map
   without a look then runs the pre-ship code exactly (0.22-0.44 ms back on every such map); a
   looked map draws the same pixels with the same code.
2. In the look itself: give `accent_mask_rim_m` the coarse-octave early exits `accent_mask`
   already has (exact, since the ramp clamps), so the three-octave field and its two
   finite-difference probes run only within reach of a patch edge, and evaluate the accent
   shape's warp once per sample where a rim-listed and a plain accent read the same point.
3. Keep the two stamp CanvasItemMaterials (or the stamp nodes) alive across restamps, so no
   canvas pipeline compiles after the first; the stamps draw the same pixels.

Scatter generation (CPU, one thread) was measured at the install, because the mass placement first
ran on real palette data there and broke the calibration guard (card 4b, 3608b429, exact
speed-up: no row moved). Whole flat 200 ft map, two runs each, spread under 1.5 %, after the
speed-up [main's old-palette code]: savanna 9.6 s [3.7], grassland 8.3 s [3.3], wetland 5.7 s
[5.3], alpine 4.3 s [3.0], birch 2.5 s [1.7], temperate 2.2 s [1.15], taiga 1.06 s [0.91],
badlands 0.56 s [0.47], burnt 0.21 s [0.17]. A grassland brush dab (3 m on a fully painted 200 ft
map, nine one-cell jobs): slowest job 0.79 s [0.40], serial 3.8 s [3.1]. The massed biomes stay
about 2.5x main's (remaining exact gains: each parent's cos and sin in `ScatterMass.membership`,
the fine octave in `bare_keep`, the 2-8 % residual on the unmassed biomes).

### Optimizations (2026-10-15)

Three exact changes on the leads above, one commit each (f2fff8ef stamps, 2981a398 variants,
bf3a1bb4 rims), and the `ground_std` reference repaired.

**How.** Same machine; jobs `ground_opt_{build,parity,parity_bare,timing}.json` (JOBS.md) on
`_timing_head_` levels of grassland, road (grassland plus round 20's road), savanna, taiga and
mixed (taiga with a grassland stroke through the center), seed 1234. The old code is the
401bbf9e include swapped in through `Shader.code` from a checkout of that one file, inside the
same run. Timing: no pinned `override.cfg` this time (the job deletes one), vsync off, GPU at P0
and 97-98 % during the sweeps; the `std` reference read 0.928-0.949 ms in every window of the run,
the first one included (the repaired `ground_std`: layer 0 of the layer arrays, built whole).
Grassland and taiga were each played twice (G, T, G, T); figures are the two visits.

**Exactness.** Captures of two runs are not comparable (two runs of the same levels and code
differed in 37 of 40 views), and with the scatter shown two captures of one code in one run
differ in 3-69 scattered pixels, so exactness is read off scatter-hidden captures of the raw 3D
viewport (`_sub`), new against old in one run: zoom 26 and 45 (the skirt) on all five levels with
the committed code, byte-identical; home on all five, byte-identical, with a first version of the
rim exits that reused the field's partial sums, which moved one pixel by one level at zoom 26 and
45 on grassland and road. Home was recaptured with the committed code (2026-10-16, scatter
hidden, raw viewport, full size, clock frozen, one run, the 401bbf9e include swapped in for the
old side): grassland, road, savanna, taiga and mixed all max channel diff 0, 0 changed pixels
(`png_parity.gd`: 5 pairs, 0 differ). Variants bound: `authored_ground_looked` on grassland,
road, savanna and mixed, plain `authored_ground` on taiga, and the swap recompiled 4 shaders each
way. The bake: the same two dabs on the grassland level with the stamp materials kept and with them made
anew before each stroke (the old behavior) leave the same MD5 after each dab.

| Item | View | Old -> new, GPU ms median (two visits) | Gain |
| --- | --- | --- | --- |
| Plain variant (no look code; every map without a looked biome) | taiga home, full | 2.785 -> 2.620, 2.805 -> 2.634 | 0.17 |
| | taiga home, scatter hidden | 3.241 -> 2.871, 3.256 -> 2.884 | 0.37 |
| | taiga z26, full | 3.164 -> 2.998, 3.261 -> 3.037 | 0.17-0.22 |
| | taiga z26, scatter hidden | 3.465 -> 3.011, 3.545 -> 3.091 | 0.45 |
| Rim early exits (a looked map with rim-listed accents) | grassland home, full | 2.769 -> 2.670, 2.808 -> 2.702 | 0.10 |
| | grassland home, scatter hidden | 3.323 -> 3.157, 3.403 -> 3.081 | 0.17-0.32 |
| | grassland z26, full | 3.565 -> 3.477, 3.571 -> 3.567 | 0.00-0.09 (not measurable) |
| | grassland z26, scatter hidden | 3.603 -> 3.590, 3.664 -> 3.708 | none |

The variant gives back the whole gated-off cost the timing card measured (0.22-0.32 ms full,
0.30-0.44 bare) on maps without a look. On a looked map it changes nothing (the looked twin is
the old code), so grassland's gain is the rim exits alone. Those skip only the finer octaves
outside a rim-listed patch: inside it, out to RIM_REACH past the ramp, which is most of every
patch, the field and its two probes still run, and that is where the rims' 0.3-0.5 ms is. The
card's other lead, the accent warp once per sample where two accents read the same point, was not
taken: a row's accents each have their own scale and offset, so within a row no two read the same
point; only a base row and a biome row carrying the same accents would, at partial density
(not measured, and not found on the levels above by reading the shader).

**Restamp.** The worst frame of a 3 m dab's window (authoring, vsync off): badlands dab then
grassland dab, kept materials 28.7 and 12.6 ms, made anew (old) 19.8 and 20.1 ms. The 12.6 ms
equals main's worst in such windows (12.2-12.8 ms): the two canvas pipeline compiles are gone.
The 28.7 ms was the session's first badlands dab (the kept pass ran first, so its first
badlands content drew there); its cause was not isolated.

**Found, then fixed (restamp-fixed, 2026-10-16).** The first restamp after a level opens reads
back without its mass stamps (the bake's MD5 equals the bake with no stamps) in both the old and
the new code, whether its materials are fresh or kept; the next restamp draws them. Seen with
`ground_timing.gd restamp` and after a real dab.

Cause, from evidence. `ground_timing.gd stamp_info` showed every restamp receiving the same
input on the fresh and the reopened map (540 MultiMeshes, 163 with custom data, 4622 anchored
tufts, 55 anchors, 47 masses drawn). Restamps alternate on both maps, not only after a load:
fresh `7ca4361d` (stamped), `restamp_none` `a4b9ee7b`, `restamp` `a4b9ee7b` (none), `restamp`
`7ca4361d`; reopened as loaded `e6d5a7ab`, `restamp` `a4b9ee7b`, then `rerender` (nothing
changed) `e6d5a7ab`. So the draw commands were there and the render right after a restamp
dropped them every other time; a load only shifts the phase so that the first dab lands on the
dropping one. Each restamp freed the slot's `MassShade` / `MassLift` nodes and added new ones;
with the nodes kept and their canvas items cleared and refilled, four restamps in a row drew
the masses on both maps, and with kept nodes but new gradient textures every time as well, so
it is the node churn, not the textures. Why Godot drops the new canvas items' first render was
not traced into the engine. `GroundMassStamps` now keeps both nodes per slot (textures re-made
only when the shade strength changes).

After the fix (`restamp_verify`, same job and level both ways, `--full`, raw viewport, clock
frozen, scatter hidden): the reopened level's first dab changes 26,357 pixels by 3 or more
(was 493,231), mean +0.009 (was -0.490, 122.38 -> 121.89), max 7.7, all inside the dab's box
(695, 690)..(1235, 808), as on the fresh map (27,686 pixels, +0.010). The fresh map's first dab
bake equals, in the same run, the bake the pre-fix path (stamp nodes freed and remade, then
`rerender`) draws from the same scatter (`b785...` both; a second run `dd40...` both, the value
the pre-fix code gave too: the dab's regrown scatter varies between runs). Captures:
`user://render_jobs/restamp_verify/` (fixed) and `restamp_verify_prefix/` (pre-fix), each with
`diff_sheet.png` (fresh dab 1, reopened dab 1, reopened dab 2, each against its before frame).

Checked 2026-10-16 (scatter-hidden raw viewport, home, full size, clock frozen, one run, a
grassland dab of radius 3 at (2, 2) each time): a frame shows it, faintly. On the reopened
grassland level the frame after the first dab is darker than the one before any dab by 0.49 mean
level (122.37 -> 121.88), 495 k pixels by 3 or more levels, max channel diff 14, across the whole
frame; after the second dab it is back within 0.01 of the first (122.38, 35 k pixels by 3 or
more, the dab's own region). On a freshly built map the first dab changes only the dab region
(26 k pixels by 3 or more, mean change 0.01). At half size the three reopened captures look the
same. Bake MD5s, reopened: as loaded `e6d5a7ab`, after dab 1 `a4b9ee7b`, after dab 2 `d86d69fd`;
a second run: after dab 1 `a4b9ee7b`, the same after `restamp_none` (no stamps) and after a
direct `restamp`, then after dab 2 `0078142d` (the dab also regrows the scatter, so MD5s of two
runs' later states differ). So the dab-1 bake equals the no-stamps bake and the rendered ground
is the one with the mass shading missing; that the 0.49 darkening is exactly the mass shading
was not isolated (no frame with stamps forced on at that state was taken). Captures:
`user://render_jobs/ground_opt_restamp/{reopen,fresh}_{0_before,1_dab1,2_dab2}{,_h}[_sub].png`;
the home parity set is `user://render_jobs/ground_opt_home_bare/`. Fixed: see the cause above.

**Harness guard (restamp-fixed).** `ground_timing.gd state` with an `old_*` code now fails the
job (an error, and the driver stops after the step) when `base` is not an absolute path, the
checkout or its include is missing, or the include is the same as the res:// one. It used to
keep the new code with only a log line, so a parity check compared the new code with itself.

**Scatter generation, CPU (ground-opt-cpu, 2026-10-16).** Four exact commits (cfedc6c2 zone
share, afbc9727 bare openings, 9354c247 clump scan, and the evaluate commit after them): every row
MD5 of the nine biomes at seed 1 on the whole flat 200 ft map unchanged after each, and the scatter
golden rows pass. Located with an instrumented inclusive profile (call counts, us per call; savanna
and grassland, then taiga and badlands), never committed:

- *Zone share* (1.6-1.8 s of either massed biome instrumented): `GroundZones.share_reaches`
  bounds the family's share after each mask and stops once the bound clears zone_share, so
  grassland (families 0, 0, 2, 2) never finds its lowest mask. The masks themselves stay dear
  (11-12 us each, 131 k of 138 k on grassland past the saturated-shape exit into the edge noise
  and the strokes).
- *Bare openings* (1.0 s grassland, 2.4-2.5 s savanna, 8.5-8.9 us per call): most of it was the
  accent shape's warp (two value noises of four pcg2d hashes each), now memoized per lattice cell
  (`TerrainRules.value_noise_memo`). The card's lead, the fine octave skipped where it cannot
  cross the ramp, decides only about 3 % of the call: it is taken (exact) but is not the gain.
- *Clump scan*: the per-bucket `kept_parents` call was most of an unmassed clumped species'
  18-25 us per child bucket.
- *Evaluate*: the pattern noise asked only past the density response, the response inlined with
  `ScatterMass.off_bare` asked only with openings, a non-mass row's scale appended directly,
  `ctx.anchor` written once per membership, and each kept parent's cosine and sine found once
  (`ScatterClumps.PARENT_STRIDE` 6; the card's lead, worth about 1 %).

Headless, one thread, whole flat 200 ft map, seed 1, ms; each state run twice in one session in
the order after, 3, 2, 1, before, before, 1, 2, 3, after (state k: the first k commits):

| Biome | Before (head 8c5f2202) | After 1 | After 2 | After 3 | After all four | Gain | Main [card 4b] |
| --- | --- | --- | --- | --- | --- | --- | --- |
| savanna | 9569, 9740 | 9578, 9517 | 8935, 8977 | 8851, 9047 | 8958, 8917 | -7.4 % | 3,700 |
| grassland | 8188, 8225 | 7959, 7988 | 7598, 7716 | 7686, 7670 | 7551, 7543 | -8.0 % | 3,300 |
| wetland | 5769, 5814 | 5791, 5785 | 5796, 5870 | 5635, 5713 | 5589, 5573 | -3.6 % | 5,300 |
| alpine | 4246, 4250 | 4304, 4307 | 4265, 4264 | 4138, 4174 | 4006, 4021 | -5.5 % | 3,000 |
| birch | 2497, 2511 | 2511, 2522 | 2517, 2507 | 2414, 2437 | 2376, 2391 | -4.8 % | 1,700 |
| temperate | 2208, 2230 | 2218, 2229 | 2231, 2242 | 2158, 2150 | 2087, 2109 | -5.5 % | 1,150 |
| taiga | 1052, 1065 | 1066, 1074 | 1065, 1073 | 1023, 1024 | 993, 992 | -6.2 % | 910 |
| badlands | 551, 566 | 562, 557 | 548, 560 | 546, 538 | 516, 519 | -7.4 % | 470 |
| burnt | 204.5, 208.6 | 210.7, 207.6 | 206.9, 209.2 | 194.3, 194.9 | 189.0, 190.7 | -8.1 % | 170 |

Two runs of one state differ by up to 1.8 %; alpine's +57 ms after commit 1 is noise (commit 1
never runs for it). The unmassed residual against main is now 9-12 % (taiga, badlands, burnt),
from 16-24 %.

In game (RTX 3080, debug build, `ground_timing_build.json`, the optimized and the head code
alternated A B A B in one session; per run three new maps of each biome and four 3 m dabs on the
saved grassland): a new map's scatter grows in **grassland 5.01-5.15 s against 5.30-5.51 s
(-0.34 s), savanna 3.98-4.06 against 4.17-4.26 (-0.21 s)**; main's were 3.80-3.81 and 2.57-2.65
(item 4 above), so the ship's extra shrinks from about 1.5-1.65 s to 1.2-1.4 s. A dab is applied
**1.42-1.47 s after the release against 1.54-1.63 s (-0.14 s)**, last worker job 332-356 ms
against 353-397 (main 1.15-1.18 s and 325-335 ms). The loading screen (805-856 ms) and the palette
resolve (about 3.3 s) do not move: a play load reads its rows from the level and generates
nothing, so these commits do not touch it (its 70-175 ms ship cost: item 6; not timed here).

**What is left** (the profile before the last two commits; per-call costs barely moved since):
the massed biomes stay about 2.4x main's. Per massed grass candidate: the membership with its
parents (3.4 s grassland instrumented, of it 2.2 s the child-bucket misses), the zone masks of the
zone share (each mask 11-12 us), the spacing of mass children (1.1 s savanna) and the row (8 us).
Most of it is GDScript's per-call cost (dictionary lookups, static calls), so the next exact step
is structural: per-entry constants hoisted out of the per-candidate calls, or the per-candidate
loop moved to native code. **Inexact, not committed:** the zone weights asked once per 0.23 m child
bucket instead of per child (the zones vary over meters; it would move some rows, so no).

**Scatter generation, wall clock (ground-opt-cpu2, 2026-10-16).** Two approaches probed against
each other. *A, the schedule:* in game a new map is 64 one-cell jobs (36 with rows; the edge ring is
0.48 m strips) and a 3 m dab nine (four with every species, five halo cells with the six
relation-driven ones), run at most `clampi(cores / 2, 1, AuthoredScatter.MAX_JOBS)` at once: 4 on
the 24-thread Ryzen 9 5900X. Run one after another on one thread (a scratch harness taking the
game's jobs from a real new-map document, `ScatterRegen.run` per job), grassland's 64 jobs sum to
15.5 s (slowest 0.48 s) and the dab's nine to 3.0-3.1 s (slowest 0.41 s), so the new map's 5.0 s
was the sum over 4 slots plus the 0.35 s growth, and the dab three rounds of jobs: both bound by
the slot count, not by a slowest job. One-cell jobs also redo their neighbors' work (against one
whole-map job: mass parents 5.1x, other species' candidates 2.3x, spacing misses 4.3x), and a
stroke re-requests its cells every frame, so the jobs it started hold their slots until they
finish and are then dropped. *B, the candidate:* counted per rejection stage, 140 k of the
grassland dab's 157 k candidates (carpet alone 98 k) are rejected at the first test, the painted
density's response: the starting cover paints 0.14 (center) to 0.6, and ground cover's response
lags. Each such reject paid one `ScatterGround` sampler call (normal, rule fields, heights, the
rule weights, painted surfaces, water, crossings), which the headless bench (density 1, flat)
never pays. Hoisting and inlining in the mass path (the round's original B) target the bench's
per-candidate costs, a few percent each. Both paid; three exact commits:

- *Density ceiling.* `ScatterGround.density_ceiling` bounds what `species_density` can give from
  the bilinear painted density alone (the sampler's open share is at most 1 except a flower's verge
  with a fringe and an edge species' shore with wet dressing; scree 0..1), and
  `document_fields.density_ceiling_at` asks it first: a candidate whose uniform clears the response
  to the ceiling (plus 1e-9) is rejected without the sampler. On the dab every reject moved there
  except some rock ones; temperate's flowers keep a third (built paint in the window, verge x6).
  The bound is pinned by `test_density_ceiling_bounds_the_sampler_on_painted_wet_and_tiered_ground`
  (4,000 random points x 25 roles, random wet bytes, a path and a tier face).
- *Six jobs.* `MAX_JOBS` 4 -> 6. Godot runs low-priority pool tasks on at most
  `low_priority_thread_ratio` (0.3) of its threads, 7 of 24 here (a probe: 16 low-priority tasks
  peaked at 7, high-priority at 16), so 6 leaves one for GLB loads; a 4-core machine stays at 2.
- *Stale jobs stop.* `ScatterRegen.cancel_stale` posts a running job's `Semaphore` once a newer
  request has touched all its cells (its rows would be dropped by `accept` anyway);
  `ScatterGenerator.canceled` is checked per species and per bucket row.

Exact: the bench's row MD5s of the nine biomes (generate path) unchanged, every cell's rows of a
new map of each of the nine biomes (one whole-map job, and the 64 one-cell jobs for grassland) and
of a 3 m dab on each (9-25 jobs) unchanged with the ceiling, scatter golden rows pass. CPU, the
harness, one thread, two runs each: grassland new map 64 jobs 15.5, 15.6 -> 12.5, 12.5 s, dab
3.02, 3.09 -> 2.22, 2.23 s; savanna 11.7, 11.7 -> 9.9, 9.9 s, dab 1.47, 1.47 -> 1.26, 1.26 s.

In game (`ground_timing_build.json`, one session, runs in the order head, all three, ceiling,
ceiling and six jobs; three new maps of each biome and four dabs per run), regen and growth done
after the loading screen, and a dab applied after the release, ms:

| State | Grassland new map | Savanna new map | Dabs (badlands, grassland, x2) | Last job |
| --- | --- | --- | --- | --- |
| Head (44f22520 + bace3d11) | 4949, 5078, 5238 | 4000, 3991, 4039 | 1436, 1422, 1424, 1402 | 336-361 |
| Ceiling | 4208, 4358, 4420 | 3506, 3575, 3506 | 1045, 1019, 1009, 1008 | 256-267 |
| Ceiling, six jobs | 2936, 3073, 3091 | 2541, 2546, 2553 | 819, 767, 772, 790 | 272-313 |
| All three | 2989, 3090, 3075 | 2586, 2594, 2586 | 688, 665, 663, 695 | 267-296 |
| Main before the ship (item 4) | 3800-3810 | 2570-2650 | 1150-1180 | 325-335 |

Frames while generating barely moved (median 14.2-16.0 ms over a new map's growth, worst 24-41 ms
in every state; dab windows median 2.8-3.2 ms, worst 12.3-13.1 ms on the head and 12.2-14.5 with
all three, two of its four windows at 14.0 and 14.5). The new maps now grow in
0.7-0.8 s sooner than main's (grassland) and as fast (savanna); a dab lands in 0.66-0.70 s, about
half main's. Not run: a second head run after the others (the states differ by 0.4-2.0 s, run to
run spread is 0.1-0.3 s).

**What is left.** A new map is still the job sum over the slots: 12.5 s of grassland CPU, of it
the cross-job redundancy (a whole-map job does the same cells in about half; the mass parents'
kept decisions are a pure function of biome and seed, so a per-biome cache handed to every job
would remove most of it, exactly) and the per-job window decode (`document_fields` 25-32 ms per
job, 64 times). The bench's per-candidate costs (zone masks, membership, rows) are unchanged:
headless grassland and savanna stay about 2.4x main's. Native code: the bench's hot loop is
dictionary and static-call bound in GDScript, which a GDExtension would run perhaps 10-30x faster
(an estimate, not measured), the in-game wall clock now about half of that per-candidate work and
half scheduling and window decode, so a port of `_evaluate` with the mass path would cut the new
map perhaps to 1-1.5 s; it is a dependency and build decision, not taken.

## Fire (F4): pinned performance pass (2026-10-16)

**These sections measured the previous look** (note of 2026-10-18). The Fire (F4) sections below,
through "Bakes and a worker (F4b-4)", timed the fire before its production port to round 6 of the
reference fit (branch `fire-sim`, cards fire-prod-c1 to c6; [systems/fire.md](systems/fire.md)):
the banded-tongue flames with their LOD past zoom 24, the static and fine ground bakes with the
per-pixel bed, the per-pixel smoke plume and lights of range 15 m. Their numbers stay as measured;
the production fire's pinned numbers are in "Fire, production port (C7, 2026-10-18)" below.
The first-burn hitch's surface binding (F4b-2, below) is unchanged by the port.

What the persistent ground fire (FireField: flames, the ground's fire term, smoke, lights) costs
in play, against the design's targets (docs/plans/2026-10-11-fire-features/design.md section 4:
0.5 ms GPU at home and 0.3 ms at zoom 20 with the field at its cap, CPU under 0.1 ms a frame),
and what a brush stroke's refresh costs. Card F4b-2; the look is F4a round 4 and F4b-1 round 5.

**How.** Render job `jobs/fire_perf_play.json` (`probes/fire_perf.gd`), the pinned procedure:
`override.cfg` 1920x1080 (removed by the job at startup), vsync off at runtime, the user's
graphics settings, a debug build, RTX 3080, Forward+. `perf.gd gpu_state` at the start read
36 %, 46 C, P8 at 345 MHz (the title at idle clocks; no Blender or other Godot process ran); 96 %,
78 C, P0 at the end (the game). It builds `_firefeat_perf`: a 200 ft temperate forest (seed
1234), three `flames` passes of radius 4 across about a third of the map and a curved `blaze`
line across the view ("third": 579 shown, 53 sparks, 416 flames, 110 blaze, 18 blocks), then
burns the rest with five more passes ("whole": 1,729 shown, 164 / 1,455 / 110, 43 blocks). A
200 ft map cannot reach the cap of 4,096: the 0.9 m lattice and the clumps' gaps hold about 1,800
on the whole map, so "whole" is the densest a view can hold (a larger map past the cap thins every
block to its share and shows fewer per view). In-run A/B, 6 s windows: the fire on and off (off
hides the flames, smoke and lights and sets the ground's `fire_present` 0) on / off / on / off,
and at home and zoom 20 each part off in turn in a palindrome, by day (the level's sky at 14:00,
the lights gated off) and under `outdoor_night` (23:00, the lights shown). Viewport 1920x1080 in
every window but the last view (see the table). GPU median ms:

| View | On | Off | Fire |
| --- | --- | --- | --- |
| Third, day, home (zoom 13.85; 471 draws, 305K prims) | 4.419 / 4.579 | 2.946 / 2.971 | +1.47 / +1.61 |
| Third, day, zoom 8 over the blaze | 4.448 / 4.364 | 2.698 / 2.705 | +1.75 / +1.66 |
| Third, day, zoom 20 (750 draws) | 5.094 / 5.116 | 3.705 / 3.708 | +1.39 / +1.41 |
| Third, day, widest zoom (52.37, past the LOD) | 3.483 / 3.478 | 3.045 / 3.042 | +0.44 / +0.44 |
| Third, day, zoom 30 (past the LOD) | 4.520 / 4.487 | 3.699 / 3.691 | +0.82 / +0.80 |
| Third, night, home (3 lights) | 4.932 / 4.932 | 3.123 / 3.144 | +1.81 / +1.79 |
| Third, night, zoom 8 | 4.770 / 4.830 | 2.829 / 2.804 | +1.94 / +2.03 |
| Third, night, zoom 20 | 5.505 / 5.499 | 3.903 / 3.896 | +1.60 / +1.60 |
| Third, night, widest zoom | 3.770 / 3.758 | 3.246 / 3.254 | +0.52 / +0.50 |
| Third, night, zoom 30 | 4.834 / 4.818 | 3.880 / 3.888 | +0.95 / +0.93 |
| Whole, day, home | 5.061 / 5.121 | 3.031 / 3.065 | +2.03 / +2.06 |
| Whole, day, zoom 20 | 6.124 / 6.149 | 4.045 / 4.050 | +2.08 / +2.10 |
| Whole, day, zoom 30 | 5.504 / 5.519 | 3.952 / 3.962 | +1.55 / +1.56 |
| Whole, night, home (4 lights) | 5.605 / 5.600 | 3.248 / 3.255 | +2.36 / +2.35 |
| Whole, night, zoom 20 | 6.605 | 4.205 | +2.40 (the second pair was disturbed: a CPU worst of 499 ms) |
| Whole, night, zoom 30 (viewport 1745x981: the window changed size; indicative) | 6.111 / 6.117 | 4.538 / 4.519 | +1.57 / +1.60 |

Split (each part off, two windows each, against the mean of the two "on" windows), GPU ms:

| Third | Flames | Ground term | Smoke | Lights |
| --- | --- | --- | --- | --- |
| Day, home | 0.40 | 0.87 | 0.08 | (gated off) |
| Day, zoom 20 | 0.34 | 0.89 | 0.17 | (gated off) |
| Night, home | 0.46 | 0.95 | 0.15 | 0.15 |
| Night, zoom 20 | 0.34 | 0.92 | 0.15 | 0.17 |

The lights' cost includes the painted foliage's omni path (they are one light pass). CPU: the
field's own script per frame is 0.30 us (the LOD check) plus the lights' flicker, 1.59 us with
three lit and 2.07 us with four: 0.002 ms. The frame's CPU median tracks the GPU's plus about
0.5 ms in every window, so the render thread's share of the fire cannot be separated from these
windows. A brush dab's refresh (a 4 m square at the blaze, four blocks re-planned, median of
nine): 19.98 ms on "third" (re-plan 14.90, heat re-splat and upload 3.41, the rest: budget,
drawing, glow, lights 1.66) and 23.39 ms on "whole" (15.26 / 4.25 / 3.88).

**Verdict: the fire misses every target, by about 3x at home and 5x at zoom 20 with well under
half the cap, and a stroke frame's refresh is a 20-23 ms hitch.** No fix shipped in this card.
The largest part is the ground's fire term (`fire_glow.gdshaderinc`, 0.87-0.95 ms): a burning
pixel evaluates about thirteen warped two-octave value noises (each three to five noises) and
three B-spline reads, and every ground pixel of the map pays the early-out's nine mask taps. Next
the flames (0.34-0.46 ms for 579), then the smoke and lights (about 0.15 ms each). Directions
for the next card, look-preserving first: bake the static noise fields of `fire_glow` (all but
the bed's drift and the breathing) into a world-space texture on the heat grid or finer when the
field refreshes, and read them with one or two fetches; a dilated mask for the early-out (one tap
instead of nine); the flames' per-fragment cost (tongue layouts, bands, depth melt) measured per
term the same way; for the refresh, the re-plan (15 ms for four blocks of 10 m) is GDScript per
lattice point and would move to a worker or native code.

### Cost pass (F4b-3, 2026-10-16): about 40 % off, targets still missed

**Where the cost was.** A same-run A/B of shader variants (`probes/fire_ab.gd patch`, main's
shaders, "third" by day, 6 s windows twice each; JOBS.md "Per-term and before/after shader A/B")
found the ground term at 1.48 ms at home, not F4b-2's 0.87: F4b-2's shards fix (the integer
`glow_hash`) made it about 1.7x dearer after that pass was measured. Of it the value noise was
0.95 ms (the noise cut to one `fract`), the rest of the burning path 0.48, the nine-tap early-out
about 0.05 (so a dilated mask would save at most that; not done), the B-splines 0.06, the specks
0.01. The flames' 0.45 ms: the noise (sways, erosion cloud, rim) 0.18, the extra tongues 0.07, the
licks 0.08, the depth melt 0. At zoom 20: ground 0.70 (noise 0.43), flames 0.32.

**What changed (look-neutral).** The ground term's broad fields (the mask read's warp, the char's
edge, the dried band's width, the char's drift and blotches, the ash, the breathing's phase:
about 27 of its 45 value noises) are a pure function of map XZ, so `FireNoiseBake` renders them
once per map into an RGBA8 texture (`fire_glow_bake.gdshader`, 8 texels a meter, two halves), and
`fire_glow` reads them with two fetches; the noises left (tufts, lobes, coal lumps, cracks, the
drifting bed) run only where their result shows. The flames work out each drawing's tongues,
bands, lick life, heat and age once per flame in `vertex()`, skip the noise where a noise-free
upper bound of the field stays under -1.5 (most of a quad is the lean's and the lick's room), and
discard every pixel the shape leaves empty before the depth read and the blend. Pixel diffs at
firefeat_look's views (day zs, sunset zs, night home, sunset z20) with the clock held, main
against the tree: mean 0.07-0.16 of 255, 0.3-0.6 % of pixels over 8; the ground shows no
difference at 4x gain, and the rest is a handful of single flames on a different held drawing
(a per-drawing roll now rounds in the vertex stage). The Mobile renderer draws it without errors.

**Measured.** `fire_perf_play` before and after in one session (pinned `override.cfg`; GPU idle
at both starts: 44 % P8 315 MHz, 37 % P8 420 MHz). The after run's "off" windows were uniformly
slower, about 12 % on "third" and 4 % on "whole" (drift: identical scenes); the last column
divides the after delta by that factor. GPU median ms, fire on minus off, two pairs each:

| View | Before | After | After, drift-corrected | Target |
| --- | --- | --- | --- | --- |
| Third, day, home | +2.09 / +2.17 | +1.29 / +1.38 | +1.19 | 0.5 (at the cap) |
| Third, day, zoom 20 | +1.16 / +1.17 | +0.81 / +0.82 | +0.73 | 0.3 (at the cap) |
| Third, night, home | +2.49 / +2.44 | +1.66 / +1.65 | +1.47 | |
| Third, night, zoom 20 | +1.34 / +1.33 | +1.30 / +1.32 | +1.17 | |
| Whole, day, home (1,729 shown) | +3.00 / +3.06 | +1.78 / +1.80 | +1.70 | 0.5 |
| Whole, day, zoom 20 | +3.02 / +2.97 | +1.52 / +1.54 | +1.49 | 0.3 |
| Whole, night, home | +3.37 / +3.36 | +2.23 / +2.23 | +2.14 | |
| Whole, night, zoom 20 | +3.31 / +3.35 | +2.00 / +2.01 | +1.92 | |

Split after (third, each part off): day home ground 0.78, flames 0.31, smoke 0.10; day zoom 20
ground 0.37, flames 0.26, smoke 0.18; night home ground 0.67, flames 0.36, smoke 0.16, lights
0.26; night zoom 20 ground 0.75, flames 0.25, smoke 0.15, lights 0.52 (the parts overlap at
night: their sum exceeds the whole). CPU unchanged (0.002 ms a frame); a 4 m dab's refresh
unchanged (19.9 / 23.2 ms; re-plan 15.0 / 15.2: not moved off the main thread).

**Verdict: the fire costs about 40 % less and still misses the targets by 2.5-5x.** Next, in
order of measured cost: the ground's remaining burning path (about 0.4 ms of non-noise work and
the lobe, lump and crack noises: bake the lobe noise too, it is the next broadest), the lights at
night (0.26-0.52 ms), the flames' remaining fill (0.25-0.36 ms), then the re-plan off the main
thread (deterministic per block; the save-reload parity test guards it).

### Bakes and a worker (F4b-4, 2026-10-16): the ground term a third of what it was

**What changed (look-neutral).** Everything in the ground's fire term that does not change
with time is baked (`FireNoiseBake`): a static bake (`fire_ground_bake.gdshader`, three RGBA8
tiles at 8 texels a meter, worked out from the mask, the flames' heat and pool rasters and the
broad noise: the burn, the dried band, the char's color weights, the ash, the pools, the
crowding, the cracks' strength, the breathing's phase), redrawn on each refresh only over the
region its blocks reach (the viewport is never cleared; a ColorRect per tile covers the dirty
texels), and a fine noise bake (`fire_glow_bake.gdshader`, 16 texels a meter, once per map: the
tufts, lobes, coal lumps and cracks). Both hold the thresholds' arguments, not their results,
so every edge keeps its width; the ground does one fetch where nothing burns and four where it
does, then the thresholds, the drifting bed (one warped noise), the breathing and the specks.
Memory on a 200 ft map: 6.8 MB (F4b-3's bake 2.0 MB). A refresh's re-plan, cluster sums and
rasters (`FirePlanJob`) run on a WorkerThreadPool task from a snapshot of the document when
`FireField.use_worker` is set (the authoring and play-time editors set it), landing on a later
frame; the same function runs at once without it, and `test_live_map_edits` now runs the fire
on the worker for the host, the peer and the reload.

**Look.** `fire_ab.gd` with the clock held, F4b-3's term patched in as "before" (its bake drawn
by `bake_before`), at firefeat_look's views, full frames (`--full`), main against the tree:

| View | Mean | RMS | Max | Over 8 | Over 24 |
| --- | --- | --- | --- | --- | --- |
| Day zs | 0.027 | 0.307 | 47 | 0.082 % | 0.006 % |
| Sunset zs | 0.023 | 0.283 | 50 | 0.057 % | 0.004 % |
| Night home | 0.053 | 0.355 | 47 | 0.065 % | 0.002 % |
| Sunset z20 | 0.042 | 0.301 | 47 | 0.043 % | 0.002 % |

The fine bake's spacing, pixels over 8: 8 a meter (3.9 MB) 0.12-0.26 %, max 91-127; 12 (5.1 MB)
0.07-0.12 %; 16 (6.8 MB, chosen) above; the static bake at 16 too (15.5 MB) 0.02-0.04 %. The
diffs that remain are single-pixel traces along crack and coal-lump edges; at 4x gain the
ground shows nothing else. The stroke-time partial redraws against a whole re-bake, and two
re-bakes against each other: identical. Mobile draws it without shader errors (the same diffs).

**Measured.** `fire_perf_play` before (main 3bf3ea59) and after in one session, pinned
`override.cfg`, nothing else on the GPU (start 38 % P8 300 MHz and 25 % P5 435 MHz). The after
run's "off" windows were 4-13 % slower (drift: identical scenes); the corrected column divides
by that factor. GPU median ms, fire on minus off, two pairs each:

| View | Before | After | After, drift-corrected | Target |
| --- | --- | --- | --- | --- |
| Third, day, home | +1.34 / +1.42 | +0.88 / +0.99 | +0.89 | 0.5 (at the cap) |
| Third, day, zoom 20 | +0.79 / +0.78 | +0.56 / +0.57 | +0.54 | 0.3 (at the cap) |
| Third, night, home | +1.75 / +1.70 | +1.00 / +1.02 | +0.89 | |
| Third, night, zoom 20 | +0.91 / +0.88 | +0.67 / +0.72 | +0.67 | |
| Whole, day, home (1,729 shown) | +1.84 / +1.85 | +1.27 / +1.30 | +1.22 | 0.5 |
| Whole, day, zoom 20 | +1.11 / +1.10 | +0.72 / +0.71 | +0.68 | 0.3 |
| Whole, night, home | +2.28 / +2.27 | +1.72 / +1.70 | +1.62 | |
| Whole, night, zoom 20 | +1.66 / +1.64 | +0.88 / +0.81 | +0.80 | |

Split (third, each part off): the ground term day home 0.83 -> 0.39, day zoom 20 0.34 -> 0.11,
night home 0.70 -> 0.24, night zoom 20 0.30 -> 0.09; after, the flames 0.25-0.35, the smoke
0.09-0.17, the lights at night 0.20 (home) and 0.12 (zoom 20). F4b-3's 0.52 ms for the lights at
night zoom 20 did not reproduce (0.12 before and after, two windows each), so no light change
was made. A 4 m dab's refresh at once: 19.6 / 23.1 ms (re-plan 14.6 / 14.7, heat re-splat 2.0 /
2.7); on the worker the main thread spends 1.95 / 4.0 ms (launch 0.03, landing 1.9 / 4.0:
drawing the touched chunks, the two texture uploads, the lights) and the worker 19.0 / 20.4.

**Verdict: the targets are still missed, now by about 1.8x at home and zoom 20 on the third
(0.89 against 0.5, 0.54 against 0.3).** What remains is the flames (0.25-0.35 ms) and the
ground's leftover (0.09-0.39: the four fetches, the bed's noise, the thresholds), then the smoke
(0.1-0.17). Options that would trade look for cost, not shipped: the flames' noise (0.18 ms in
F4b-3's measure) baked into a per-drawing atlas; the bed's drift dropped so its noise can be
baked too (the last per-pixel noise of the ground; its share not measured); the smoke's columns
capped lower than eight.

### First-burn hitch (F4b-2)

The first burnt-forest op on a map read the burnt biome's and the ash's ground textures back in
one frame on every peer (a peer arms nothing). Job `jobs/fire_first_burn.json`, real renderer,
a fresh 200 ft temperate map, the burnt biome painted over a 4 m disc: before, the dab 78 ms with
the layer arrays' sync 55 ms (three new surfaces: ash, dirt_peat, dirt), 40-49 ms with the Fire
tool's warm-up first (sync 27-36 ms: the GPU readback, `Texture2D.get_image`). Now every load
binds them ahead (`AuthoredTerrain.fire_surfaces`, the layer binding's reserve, only within the
arrays' capacity step, its textures loaded on the loader's threads): the dab 24 ms on the
process's first map and 13 ms on the second (a plain biome paint's cost), the sync 0.0 ms. The
load's arrays sync grew 8-9 ms (44 / 67 ms against 36 / 58), the loading screen did not move
beyond its noise (3,761 / 1,307 ms against 3,909 and 3,648 / 1,343 and 1,307), video memory is
unchanged.

## Fire, production port (C7, 2026-10-18)

The persistent fire after its production port to round 6 of the reference fit (branch `fire-sim`,
cards fire-prod-c1 to c6; [systems/fire.md](systems/fire.md)) and the game's re-tuned glow (card
fire-prod-c5b, [lighting-and-environment.md](lighting-and-environment.md) "Glow/Bloom"), against
the design's targets: 0.5 ms GPU at home and 0.3 ms at zoom 20 (night held to the same numbers),
CPU under 0.1 ms a frame. Card C7a measured the port before the glow re-tune (59aeb514) and main
(f4ac41b9); card C7b re-ran the fire's on/off with the new glow and timed the glow itself.

**How.** The pinned procedure: `override.cfg` 1920x1080 with `aspect="keep"` (each job removes it
at startup), vsync off at runtime, the user's graphics settings (shadow quality 2, SSAO on, MSAA
off, foliage budget 8M), a debug build, RTX 3080, Forward+, `perf.gd gpu_state` at the start and
end. Jobs (JOBS.md): `fire_c7a_aba` (the fire on / off / off / on per view), `fire_c7a_parts` and
`fire_c7a_parts2` (each part off in a palindrome, zoom 8, the widest zoom, the stroke, the book,
memory) and `fire_c7b_glow` (the glow old / new / off in a palindrome). Each window is 6 s after
1.5 s of settle; the numbers are GPU medians. The map: a new 200 ft temperate forest (seed 1234);
"third" three `flames` passes and a `blaze` line (223 shown: 54 sparks, 58 flames, 111 blaze; 18
blocks), "whole" five more passes (439 shown: 166 / 162 / 111; 42 blocks). The fire "off" hides the
flames, the smoke and the lights and sets the ground's `fire_present` 0, which also drops the
char's albedo, roughness, specular and normal flattening (`authored_ground.gdshaderinc`, the
`charred` lines). The glow does not toggle with the fire.

**The camera pose depends on the previous view.** Compare each view's `info` line (objects and
primitives) before trusting a number. Two mechanisms, from the code:
- Home after the widest zoom lands south of the fire (429 objects against 471). The game's
  `CameraController._reset_camera_to_home()` clamps the home position with
  `_clamp_position_to_bounds()` at the camera's size when Home is pressed; from 0.6 of the
  map-fitting size (`RECENTER_START`; about 31 on 200 ft) `recenter_weight` narrows the pan range
  onto the map center, so at the widest zoom the tween goes to the center and the zoom then eases
  back to home's size there. Pressing Home from the whole-map view does not return to the home
  framing in play either. Game camera code; reported, not changed. From home's own size, zoom 8,
  20 or 30 the clamp is a no-op.
- Zoom 20 after zoom 8 lands elsewhere (712 objects against 732). The probe (`fire.gd _view`) sets
  `_target_zoom` and places the holder at once from `_get_view_center_ground_offset()` at the
  current size, but the camera's offset scales with its size (`_update_camera_offset`, along a base
  offset that is not exactly the view axis), so the screen center's ground point moves while the
  zoom eases in, by an amount that depends on the size it started from. The cursor sits at the
  SubViewport's center (960, 540 of 1920x1080, logged), so zoom-toward-cursor adds nothing.
  Logged holder positions repeat exactly: home (0, 0, 0) at 13.85, zoom 20 after home (3.20, 0,
  0.20) at 20.0, on both maps and under both skies.
The timing jobs now take home and zoom 20 first and zoom 8 and the widest last (`fire_perf_play`
takes zoom 20 straight after home); zoom 8 and the widest have no target, so their own poses only
need to repeat.

**Fire on minus off (GPU ms).** C7a runs 2 and 5, C7b one run of `fire_c7a_aba` in the same order
(home, zoom 20, night home, night zoom 20; the poses equal C7a's within 24 primitives):

| View | C7a run 2 | C7a run 5 | C7b (new glow) | Target |
| --- | --- | --- | --- | --- |
| Third, day, home | 0.210 | 0.296 | 0.153 | 0.5: meets |
| Third, day, zoom 20 | 0.152 | 0.157 | 0.161 | 0.3: meets |
| Third, night, home | 0.436 | 0.351 | 0.353 | 0.5: meets |
| Third, night, zoom 20 | 0.381 | 0.382 | 0.231 | 0.3: missed by 0.08 in C7a, meets in C7b |
| Whole, day, home | 0.156 | 0.161 | 0.401 (off windows 3.559 / 3.417) | 0.5: meets |
| Whole, day, zoom 20 | 0.195 | 0.206 | 0.180 | 0.3: meets |
| Whole, night, home | 0.633 | 0.673 | 0.365 | 0.5: missed by 0.15 in C7a, meets in C7b |
| Whole, night, zoom 20 | 0.208 | 0.280 | 0.231 | 0.3: meets |

The glow is not the difference between C7a and C7b: it costs the same with the fire on and off
(below), so it cancels in every row. The rows move by up to 0.3 ms between processes at the same
pose while the windows inside a run agree within about 0.01 (whole night home, C7b: on 4.299 /
4.304, off 3.931 / 3.943), as C7a saw on main (0.01-0.43 between processes). The whole-day-home
row of C7b had an unsteady off pair (the pairs read 0.31 and 0.50); it follows the five burning
strokes by about 5 s.

**Per part (C7a run 5; on minus that part off, GPU ms).** Run 4's value in brackets where it
differed:

| View | Flames | Ground term | Smoke | Lights | Sum | Whole fire |
| --- | --- | --- | --- | --- | --- | --- |
| Third, day, home | 0.080 (0.074) | 0.190 (0.064) | -0.017 (0.018) | gated | 0.25 | 0.296 |
| Third, day, zoom 20 | 0.095 | 0.050 | 0.025 | gated | 0.17 | 0.157 |
| Third, night, home | 0.117 | 0.076 | 0.011 | 0.150 | 0.35 | 0.351 |
| Third, night, zoom 20 | 0.094 | 0.200 | 0.018 | 0.173 | 0.49 | 0.382 |
| Whole, night, home | 0.125 | 0.469 | 0.004 | 0.146 | 0.74 | 0.673 |
| Whole, night, zoom 20 | 0.122 | 0.020 | 0.017 | 0.109 | 0.27 | 0.280 |

The ground term is the irregular part: 0.02-0.47 ms, not tracking the burning area (whole night
zoom 20 sees more burning ground than home and costs 0.02). Inside a run it is steady (run 5,
whole night home: on 3.974 / 3.981, ground off 3.508 / 3.509); between runs the same view and
pose differs (third day home 0.064 and 0.190), so the cause is per process, not window noise.
Not explained: the sim bake's SubViewport is `UPDATE_DISABLED` outside a refresh by design, but
whether it redraws during the windows and how much the ground overdraws were not checked; a
per-process pipeline state (Godot's ubershader fallback before a specialized pipeline compiles)
is a candidate, unverified. A per-term profile at whole night home (`fire_ab.gd patch`) is the next
step.

**Zoom 8 and the widest zoom (52.37), C7a run 4.** The flames' quads fill the frame at zoom 8;
nothing has an LOD since the port.

| View | Third, day | Third, night | Whole, day | Whole, night |
| --- | --- | --- | --- | --- |
| Zoom 8 | 0.156 | 0.407 | 0.181 | 0.345 |
| Widest | 0.056 | 0.116 | 0.093 | 0.130 |

**Main against production (C7a, A-B-A across processes).** Main f4ac41b9 runs 1 and 3 around
production's run 2; main's own fire delta moved by up to 0.43 ms between its two runs and its off
windows drifted 4-17 %:

| View | Main run 1 | Production run 2 | Main run 3 | Production / main |
| --- | --- | --- | --- | --- |
| Third, day, home | 0.933 | 0.210 | 0.693 | 23-30 % |
| Third, day, zoom 20 | 0.536 | 0.152 | 0.526 | 28-29 % |
| Third, night, home | 1.038 | 0.436 | 1.005 | 42-43 % |
| Third, night, zoom 20 | 0.990 | 0.381 | 0.677 | 38-56 % |
| Whole, day, home | 1.059 | 0.156 | 1.294 | 12-15 % |
| Whole, day, zoom 20 | 0.712 | 0.195 | 0.688 | 27-28 % |
| Whole, night, home | 1.588 | 0.633 | 1.375 | 40-46 % |
| Whole, night, zoom 20 | 1.263 | 0.208 | 0.835 | 16-25 % |

Main showed 579 fires on "third" and 1,721 on "whole" against production's 223 and 439.

**The glow (C7b, in run, no fire and burning).** `glow.gd variant` switches the live Environment's
glow alone: old (main's before C5b: the preset's intensity, strength and bloom, Godot's screen
blend, threshold 1.0, scale 2.0, levels [0, 0.8, 0.4, 0.1, 0, 0, 0]; on day and night 0.3 / 0.05),
new (`EnvironmentGlow`: additive, 1.05, 1.5, levels [0, 0, 0.6, 1, 1, 0.5, 0], 0.5 / 0.03) and off.
No fire: the firefeat_glow map (150 m forest, a river and a pond); burning: the 200 ft "third"
built in the same process after it (181 shown, 16 blocks: fewer than the A-B-A's 223, the strokes
being screen gestures from a camera the first map left elsewhere). Means of two windows, GPU ms:

| View | Old | New | Off | New - off | Old - off | New - old |
| --- | --- | --- | --- | --- | --- | --- |
| No fire, day, home | 3.545 | 3.597 | 3.382 | 0.215 | 0.163 | +0.051 |
| No fire, day, zoom 20 | 3.815 | 3.829 | 3.633 | 0.196 | 0.182 | +0.014 |
| No fire, night, home | 3.729 | 3.753 | 3.527 | 0.226 | 0.202 | +0.024 |
| No fire, night, zoom 20 | 4.010 | 4.020 | 3.820 | 0.199 | 0.189 | +0.010 |
| Burning, night, home | 4.571 | 4.587 | 4.385 | 0.202 | 0.186 | +0.016 |
| Burning, night, zoom 20 | 4.671 | 4.693 | 4.472 | 0.221 | 0.199 | +0.022 |

The glow is a full-frame cost of about 0.2 ms whatever the frame holds; the re-tune's wider levels
(mips 3-6) add 0.01-0.05 ms over the old. It is not part of the fire's budget.

**CPU, stroke, book, memory.**
- CPU: the field and its lights 0.002 ms a frame (field 0.39-0.48 us, lights 1.59-2.03 us with 3-4
  lit; C7b 0.42 / 1.80 and 0.39 / 1.97); target 0.1 ms: meets. The frame's CPU median is the GPU's
  plus about 0.5 ms (GPU-bound).
- A 4 m dab at the blaze (16 blocks, median of 9): the worker 166.5 / 170.2 ms (third / whole); the
  main thread 0.04 at launch and 1.75 / 3.56 ms at landing; at once 168.0 / 173.1 (re-plan 166.6 /
  170.6, heat re-splat 2.6 / 4.0). The sim bake's redraw on the GPU: the dab's region 0.20 / 0.31
  ms, the whole bake 0.23 / 0.38 ms (`bake_gpu`, the SubViewport held at `UPDATE_ALWAYS` while
  measured: a one-off `UPDATE_ONCE` never returns its render time).
- The flame book: a cold load 70.1-79.5 ms on a loader thread plus 4.9-5.0 ms of upload on the main
  thread; warm 57.3-59.1 ms plus 4.7-4.8 (the file always in the OS cache).
- Texture memory: no fire 873.0 MB; production third 918.7 (+45.7: the books 33.1, the sim bake
  8.1, the rest about 4.5; C7b +45.7 again); main third 884.7 (+11.7). A later +37.8 MB in every
  run comes with the first `outdoor_night` view, not the fire.

**Verdict.** The production fire meets every target by day in every run (0.15-0.40 ms at home,
0.15-0.21 at zoom 20 against 0.5 and 0.3) and costs 12-56 % of main's with fewer, bigger fires.
At night the lights and the ground term put two views at the edge: whole night home (0.63 / 0.67
in C7a, 0.37 in C7b, against 0.5) and third night zoom 20 (0.38 / 0.38, then 0.23, against 0.3);
they meet in the latest run and miss in the two before, with the ground term's per-process swing
as the open cause. CPU 0.002 ms against 0.1. A stroke's re-plan stays off the main thread (1.8-3.6
ms there); a peer sees it about 170 ms later. The game's glow is 0.2 ms a frame of its own.

## Brush latency: lead jobs (2026-10-19, card brush-latency)

Plants appeared only after a biome brush lifted: the first grow-in came 0.95-1.10 s after a dab's
press (held 0.5 s) and 1.41-1.65 s after a 1 s stroke's. Cause, from per-cell timelines
(`tools/render_jobs/probes/brush_latency.gd`): the brush re-requests its cells every frame, so
latest-wins canceled every job under it, and only the jobs taken at release landed; those take
500-800 ms of worker time in a painted cell (a grassland cell under a forest dab: 780 ms
single-threaded, of which the grassland's ground cover is 750 and every large, medium and small
species 1-3 ms). The fix (`ScatterRegen` "Live cells", `docs/systems/scatter.md`): a stroke's
cells also get lead jobs, the non-ground species only, shown provisionally while the brush is on
them; the full job still decides the final rows (`test_scatter_regen_live.gd` checks a simulated
stroke ends on exactly latest-wins' rows).

Latency from the press, in one run with `AuthoredScatter.live_applies` off then on (fresh 200 ft
grassland, seed 1234, home zoom 13.85, vsync on; job `brush_latency.json`), first grow-in:

| Site | Off | On |
| --- | --- | --- |
| Forest dab (tree brush), held 0.5 s | 962 ms | 233 ms |
| Alpine meadow dab (flower brush) | 1096 | 312 |
| Badlands dab (rock brush; grows no rocks there) | 1033 | 1042 |
| Forest stroke, 6 m in 1 s | 1408-1470 (earlier runs) | 373 |
| Alpine meadow stroke | 1625 | 103 |
| Badlands stroke | 1588 | 710 |

Settling (nothing regenerating or growing) moved by -20 to +170 ms. No row was added by one
apply and removed by a later one in any site (churn 0).

Main-thread cost, same run style on a fresh 200 ft temperate forest (zoom 26, vsync off,
grassland strokes of 4 m radius at 6 m/s along 24 m, alternating off, on, off, on; job
`brush_latency_perf.json`). Frame ms median / p95 / worst while pressed:

| Stroke | Off | On |
| --- | --- | --- |
| Pair a | 4.53 / 5.63 / 32.58 (856) | 4.91 / 7.66 / 12.14 (755) |
| Pair b | 5.18 / 6.26 / 11.07 (758) | 5.39 / 10.11 / 13.97 (672) |

On costs +0.2 to +0.4 ms median and +2 to +4 ms at p95: about one lead apply a frame
(`set_cells` 1.3-1.6 ms median, 2.9-4.4 p95), throttled to one per cell per 100 ms. No stroke
frame over 14 ms with it on (the 32.6 ms frame was off). The baseline above ("Authoring: strokes,
regeneration, opening") measured a grassland stroke over the full forest at 6.88 / 7.60 / 10.56
in 2026-09; these runs are faster overall, so compare within the pairs. Indicative: one run, the
GPU shared.

## Native scatter generator (2026-10-20, card native-scatter)

ScatterRegen's jobs run in the C++ GDExtension (`native/`, docs/systems/scatter.md "Native
path") with rows bit-equal to GDScript's. Headless, CPU only, Windows, template_debug build
(-O2), machine quiet (no other Godot or Blender process for 90 s before, none after), all in-run
A/B through `ScatterNative.force_gdscript` (`tools/native_scatter_bench.gd`).

| Measurement | GDScript | Native |
|---|---|---|
| Probe cell's job (fresh 200 ft grassland, seed 1234, cell (0, 0) painted full; 3052 rows), one thread | 740 ms median (15 runs, 738-753) | 44.1 ms median (75 runs, 43.3-46.8): pack 24.6 + library 18.1 |
| 1 job at once, per job | 740 ms | 44.6 ms |
| 6 jobs at once, per job / batch | 941 / 1017 ms | 56.9 / 57.6 ms |
| 12 jobs at once, per job / batch | 991 / 1899 ms | 58.2 / 113 ms |
| Whole new map's scatter build (flat grassland, 64 jobs at min(cores / 2, 6), apply left out) | 2895 ms | 279 ms |
| Same, gorge landform (wet) | 3085 ms | 284 ms |

- The job is 16.8x faster whole and the generation itself about 41x (740 ms against 18.1 ms in
  the library, the gen-native probe's 14-18 ms estimate with the noise counted). What is left is
  `ScatterNative.pack()`: 24.6 ms of GDScript building the window's grids (the density decode,
  `TerrainRules.sample_fields`, `face_proximity`, the painted fields) and the plan, the same work
  document_fields did. Porting that decode is the next step: a job would fall to about 20 ms.
- Threads scale now: GDScript generation stopped scaling past about 5 threads (6 at once cost
  1.27x one, 12 at once 2.6x per batch); native jobs cost 1.3x at 6 and the 12-job batch takes
  2 rounds of the pool, 113 ms.
- Brush latency (`brush_latency_native` render job, lead jobs on, one window run, GDScript forced
  then native). First grow-in from the press, GDScript -> native: forest dab 216 -> 213 ms, forest
  stroke 376 -> 378, alpine dab 300 -> 310, alpine stroke 116 -> 116, badlands dab 1208 -> 708,
  badlands stroke 672 -> 619. Settled (every cell final): forest dab 1373 -> 902, forest stroke
  1939 -> 1501, alpine dab 1595 -> 1103, alpine stroke 2275 -> 1609, badlands dab 1655 -> 1124,
  badlands stroke 2237 -> 1800. Frame median / p95 while pressed (vsync on, so bound at 16 ms):
  GDScript 15.5-17.0 / 24.4-28.8 ms, native 13.9-16.3 / 23.8-31.2 ms, no consistent change.
  Not quiet: another agent's render job started 8:50:54, during this run; redo before quoting.
- The lead jobs still matter at native speed, for their first reason rather than their cost: a
  brush re-requests its cells every frame, so under latest-wins no job is current until the
  brush moves on, however fast. The first grow-in is set by lead jobs and their 100 ms throttle,
  not by generation (tree and flower first grow-ins are unchanged). What native speed changes is
  the lead jobs' restriction: a whole cell now costs about 45 ms instead of 780, so a lead job
  could carry the ground cover too and show the cell's full provisional rows while the brush is
  down. Not changed in this card.

## Ground cover under the brush (2026-10-20, card native-cover)

Native jobs build their grids in the library (`native/src/scatter_grids.cpp`, byte-equal to
`ScatterNative.grids_for`): the probe cell's job, quiet machine, one thread, GDScript 743.8 ms
median against native 20.26 ms (pack 0.90 + library 18.21; was 44.1 with 24.6 of GDScript
grids). Lead jobs are whole where jobs run natively (docs/systems/scatter.md "Authoring").

Latency from the press, one window run (render job `cover_latency`, quiet, vsync on, fresh
200 ft maps at seed 1234; meadow sites on a fresh badlands map; GDScript forced, then native
with native-scatter's lead jobs, then whole leads; before the apply cap below):

| Site | first grow-in | first ground row | ground 90 % | settled |
| --- | --- | --- | --- | --- |
| Forest dab | 212 / 137 / 167 | - / - / 162 | - | 1352 / 840 / 909 |
| Forest stroke | 395 / 263 / 166 | 1463 / 1055 / 161 | 1547 / 1055 / 948 | 1905 / 1418 / 1440 |
| Alpine dab | 303 / 148 / 173 | none added | - | 1547 / 873 / 852 |
| Alpine stroke | 105 / 25 / 48 | 1620 / 1042 / 172 | 1669 / 1042 / 908 | 2173 / 1403 / 1403 |
| Badlands dab | 1116 / 484 / 183 | none added | - | 1579 / 844 / 907 |
| Badlands stroke | 685 / 393 / 182 | 1743 / 1077 / 175 | 1810 / 1077 / 836 | 2191 / 1437 / 1430 |
| Meadow dab | 1206 / 537 / 49 | 1204 / 530 / 42 | 1239 / 578 / 578 | 1740 / 937 / 930 |
| Meadow stroke | 1775 / 1074 / 32 | 1774 / 1072 / 27 | 1843 / 1099 / 991 | 2294 / 1451 / 1451 |

"Ground 90 %": when 90 % of the ground rows the watch added and kept had appeared; a held dab
raises its density until the release, so most of its final rows exist only after it. Churn
(rows one apply added and a later one removed) 0 with restricted leads; with whole leads 15 of
146 ground rows in the meadow dab, 7 of 105 in the stroke, about 1 % in the long strokes below
(mostly displaced, a few re-scaled in place); they shrink out.

Main thread (`cover_perf`: fresh 200 ft temperate forest, zoom 26, vsync off, grassland strokes
r 4 m at 6 m/s along 24 m, alternating). Without a cap whole leads cost +0 to +3 ms median and
+3.1 to +3.5 ms p95 while pressed (set_cells 2.5-4.9 ms median, 5.9-9.1 p95, up to 11.9 ms; 2.7
cells per apply), interval 50 ms twice that, 200 ms cheaper but the cover half-grown 1.3 s later.
With `LEAD_APPLIES_PER_FRAME` 1 (second run), frame ms median / p95 / worst while pressed: lead
8.44 / 11.74 / 36.92 and 9.16 / 11.29 / 19.85, whole leads 7.68 / 11.52 / 13.49 and 7.15 / 11.47 /
14.51; set_cells per apply 1.10-1.58 ms median, 2.59-3.52 p95. Ground cover half-grown at +2.2 to
+2.3 s into the 4 s stroke against +4.0 s (at the release) with restricted leads. Under the
filmer's 20 ms frames the cap backs up and the cover stroke trails restricted leads (first
ground row +346 against +212): the cap needs to follow cost, not count. LIVE_INTERVAL_MSEC stays
100 and LIVE_HOLD_MSEC 50. Indicative: one run each, the GPU shared.

### Round 2: landing by cost (card native-cover round 2)

Where `set_cells` went, per landing (probe `apply_profile.gd`, job `cover_profile`, the densest
cell after one cover stroke on the forest map: 564 rows in 29 assets, median of 7): a landing
3.6-3.9 ms, the grow-in merges after it 2.2-2.4 ms, and a landing that changes no row 3.0-3.2
ms. So most of the cost was rebuilding assets whose rows had not changed. Per-row pieces over
all 29 assets once: `row_keys` 0.67 ms (run twice a landing and again at every merge),
`instance_order` 0.27, `transforms_from_rows` 0.27, `ScatterMass.custom_data` 0.25,
`build_multimesh` 0.50; one packed buffer built in GDScript instead of per-instance calls 0.62-0.66,
slower, so a packed copy would only pay natively. Cut: unchanged assets are left alone, row keys
are kept with the rows, grow-ins merge in batches, and landings are coalesced, skipped when they
change nothing and spent within a frame budget (`ScatterApply`, docs/systems/scatter.md
"Authoring").

Main thread, in-run A/B (`cover_perf2`: a fresh 200 ft temperate forest per variant, zoom 26,
vsync off, the same grassland stroke r 4 m at 6 m/s along 24 m). Frame ms median / p95 / worst
while pressed; landing ms per frame median / p95 / worst; ground cover first row / 50 % / 90 %
from the press:

| Variant | Frame | Landing | Ground cover |
| --- | --- | --- | --- |
| Restricted leads (round 2 landing) | 5.63 / 6.93 / 36.41 | 0.34 / 3.28 / 3.52 | +3469 / +3994 / +4002 |
| Whole leads, round 1 uncapped | 6.98 / 14.84 / 20.12 | 2.36 / 6.50 / 9.65 | +142 / +2142 / +3643 |
| Whole leads, round 1 cap (1 a frame) | 5.95 / 7.76 / 14.51 | 1.15 / 2.42 / 6.71 | +160 / +2181 / +3754 |
| Whole leads, round 2 (2 ms budget) | 5.59 / 7.89 / 11.82 | 1.06 / 2.57 / 2.84 | +131 / +2189 / +3688 |
| Round 2, 1 ms budget | 5.56 / 7.68 / 10.20 | 0.91 / 2.43 / 2.86 | +130 / +2188 / +3656 |
| Round 2, no budget | 5.66 / 7.87 / 11.17 | 1.07 / 2.72 / 2.90 | +133 / +2198 / +3676 |

773 of the 888 whole-lead landings in that stroke changed no rows (halo cells, and cells whose
density had not moved since their last landing); round 1 rebuilt every one (866 rebuilds against
115). Round 2 grows the cover as fast as round 1 uncapped (its 50 % and 90 % are when the 4 s
stroke reaches the cells, not a backlog) at round 1's capped frame times, and its worst landing
is under 3 ms. The budget rarely binds at these frame rates (35 deferrals at 2 ms, 57 at 1 ms),
and 1 ms measured the same as 2 within noise, so 2 ms stays as the guard for bursts (the release,
slow frames).

Latency (`cover_latency2`, vsync on, the eight sites of the table above, round 1 whole leads
uncapped / round 2): first ground row forest dab 162 / 141, forest stroke 161 / 155, alpine dab
- / 152, alpine stroke 172 / 169, badlands dab - / 157, badlands stroke 175 / 173, meadow dab
42 / 21, meadow stroke 27 / 28 ms; ground 90 % 948 / 1005, 908 / 991, 836 / 890, 578 / 570,
991 / 897 on the strokes and the meadow dab; settled within 70 ms of round 1 everywhere (909 /
924 to 1451 / 1430). (Round 1's probe missed the ground rows of the alpine and badlands dabs; they
add 184 and 21.) Pressed landing per frame 0.4-2.0 ms median, worst 2.9, against 3.3-5.9 ms
median and up to 10.6 for native-scatter's restricted leads under round 1's landing in the same
run. Churn unchanged (meadow dab 15 ground rows of 140, the strokes 0-9). Indicative: one run
each, the GPU shared.

## Arrival motion (2026-10-20, card motion)

The STAGED + LIFE arrival (systems/scatter.md "Arrival motion") against the motion before it,
in-run A/B through `ScatterArrival.classic` (probe `brush_latency` action `motion`). Extra work:
per animating plant node one uniform write a frame as before, plus one loop over its new rows
when it starts (the ripple span); per dropping rock one transform write a frame until it rests;
in the shader one compare per wind vertex on a settled node, a distance, a clamp and a cubic on an
animating one. Grow-ins last longer (about 0.8 s), so more grow nodes live at once and finished
ones wait longer for their `MERGE_BATCH`.

Main thread (`motion_perf`, quiet, vsync off, a fresh 200 ft forest per variant, the grassland
stroke of `cover_perf2`, order today, new, today, new), pressed frame ms median / p95 / worst,
landing (`set_cells`) ms median / p95 / worst, settled from the press:

| Variant | Frame | Landing | Settled |
| --- | --- | --- | --- |
| Today (a) | 9.29 / 16.57 / 46.80 | 1.01 / 2.58 / 2.85 | +4397 |
| STAGED + LIFE (a) | 6.78 / 11.40 / 18.53 | 1.28 / 3.41 / 3.66 | +5122 |
| Today (b) | 7.14 / 14.19 / 19.96 | 1.07 / 2.94 / 3.72 | +4390 |
| STAGED + LIFE (b) | 8.70 / 13.66 / 20.10 | 0.83 / 2.98 / 3.69 | +5103 |

No difference beyond the run-to-day spread (today's own two runs differ more than either pair);
the frames after release (the grow-ins finishing) measured 4.68 / 7.09 and 6.26 / 13.15 ms median
/ p95 against 6.76 / 9.83 and 5.70 / 12.88. MERGE_BATCH unchanged. Caveat: a Blender process
another session started at 15:30:49 may have overlapped the last variant (b); the latency run
below was clean.

Latency (`motion_latency`, the six grassland sites of `cover_latency2`, vsync on, quiet), today /
STAGED + LIFE, ms from the press: first grow-in landed tree dab 224 / 147, tree stroke 140 / 165,
flower dab 223 / 166, flower stroke 33 / 34, rock dab 163 / 172, rock stroke 173 / 173; first
ground row landed 219 / 141, 136 / 161, 217 / 162, 162 / 151, 155 / 164, 167 / 166; ground 90 %
landed 521 / 529, 904 / 898, 505 / 450, 947 / 953, 520 / 532, 869 / 851; settled 872 / 1478, 1404
/ 1943, 855 / 1485, 1446 / 1959, 874 / 1472, 1368 / 1923. Landing is unchanged; what moves is when
rows show: ground cover starts growing 0.36 s after it lands (its stage) plus up to 0.35 s of
ripple, on purpose, and an edit settles 0.5-0.6 s later. Filming (`motion_film`, the same sites
with the frame read-back) ran 27-37 ms frames median on both sides.

## Token ghost (2026-10-24, topic tokenvis)

What it is and why: `TokenGhost` draws a token that foliage, trunks, rocks or walls cover a second
time as a translucent silhouette (`shaders/token_ghost.gdshader`, a `material_overlay` on every mesh
of the token, depth test off, kept where the depth buffer says something stands at least 0.5 m in
front). It replaced the screen-center canopy window as the way to see tokens in heavy foliage:
the window (`CanopyFade`, now Settings > Canopy fade, default off) follows the camera, which
players found disruptive. Settings > Graphics > Token ghost, default on.

Opacity: the prototype filled the covered part at 0.78 (rim boost 0.4). Judged from render-job
captures (taiga and temperate forest, home and zoom 5, selected and unselected tokens;
`jobs/token_ghost.json`) the fill is now `TokenGhost.FILL_ALPHA` 0.54 (31 percent less) with
`RIM_ALPHA` 0.5 so the ink line stays as solid as before; 0.46 was legible but too faint on dark
conifers.

Cost, measured at the token cap (32 avatar tokens all on screen, 1920x1080, vsync off, in-run A/B
with a repeat, shared GPU so indicative): taiga 5.27 and 5.82 ms without the ghost, 5.74 and 5.91
with it; temperate forest 9.73 and 9.96 without, 10.03 and 10.05 with: +0.1 to 0.45 ms. Draw
calls: +576 for 32 tokens (18 each, 5 meshes), 930 to 1506 on taiga and 1162 to 1738 on
temperate forest; primitives +178k. The draw-call plan: the frustum already culls the overlays of
off-screen tokens; above `TokenGhost.BUDGET_TOKENS` (16) on-screen tokens the extra ones go
undressed, the selected or hovered first, then those nearest the screen center (checked every
0.5 s by `VisualEffectsController`, no per-frame cost within the budget): +288 draw calls at 32
tokens (1218 and 1450), GPU time within noise of the uncapped run. Not done: dressing only
tokens a CPU ray finds under a crown (saved nothing in forests; the ghost also serves rocks and
walls) and dropping the foliage half of the occlusion fade (it stays; its setting is its own).

Rules: no ghost on a token hidden from players, on one the water hides (its SubmergedMarker is
the cue) or on a loading placeholder; a dragged token keeps it; a multi-material pack token ghosts
in its first material's color. The shader is in `GraphicsWarmup.COVERED_SHADERS`. Only Forward+
was run; `hint_depth_texture` is also available on Mobile, not checked.

### Token ghost: self-occlusion fix (2026-10-24, topic ghostself)

Bug (user, with a large creature token, Venusaur): the ghost drew on the token itself. The shader
compared the depth buffer with the fragment's own depth and called any surface 0.5 m or more in
front an occluder, but the buffer cannot say whose surface it is: a large token's body, in front
of its own far legs by more than 0.5 m, counted. (A 0.5 m avatar never reached the threshold.)

Fix, the analytic bound (no extra pass, no extra draw call): `TokenGhost.body_bounds` takes the
token body's bounding cylinder (center, horizontal radius to the farthest corner so a turn does
not change it, half height; the union of every mesh AABB in the body's frame) and `_set_bounds`
hands it to each mesh's overlay in that mesh's own space (`bound_center`, `bound_extent`,
`bound_up`: the body's up axis in mesh space, whose length through MODEL_MATRIX is the body's
world scale, exact under any mesh scale). The shader reads the cylinder through MODEL_MATRIX, so
it follows moves, turns and token scale with no per-frame work, and measures how far the fragment's
view ray runs inside it toward the camera (`chord_out`, times the ray's view-depth factor, so
perspective and orthographic alike): every part of the token that can be in front of the fragment
lies in that stretch. A surface counts as an occluder only when it is nearer than the stretch plus
`bound_gap` (0.15 m; `min_gap` 0.5 still applies to a token without bounds, and the
ramp is unchanged). So the ghost shows only where something that is not the token is in front:
foliage, trunks, rocks, walls, other tokens (a nearer token counts: it stands outside the bound).
A token made off the tree (the factories) is dressed again, once, when its body enters it
(`PENDING_META`), because bounds need world transforms; a recipe or model change re-dresses as
before. Cost: three uniforms and a few ALU per ghost fragment; draw calls identical (+576 at 32
tokens uncapped, +288 capped; taiga 930 to 1506 and 1218, temperate 1162 to 1738 and 1450);
GPU median `token_ghost_perf` 5.32 / 5.70 / 5.81 ms (none / full / capped) taiga and 9.88 /
10.07 / 10.06 temperate, the same band as before the fix. The opacity constants are untouched.

Slack: a surface of another object that lies inside the token's bounding cylinder, in front of the
fragment, is not an occluder either (a bush touching a large token's flank). The cylinder is loose
for a long or flat creature seen end on, which only shortens the ghost near the silhouette.

Alternatives, not taken: (a) stencil: the token's opaque materials would write a mark and the
ghost would draw only where it is absent; it needs every token material changed (avatar shader,
arbitrary pack StandardMaterial3D), and the mark is order dependent: a crown drawn after the token
leaves the mark where the token drew first, so a covered token would not ghost. (c) a token-only
depth buffer: a second viewport or a prepass per token, the opposite of the draw-call budget.
(b), the per-token slab, needs neither.

Evidence (`jobs/token_ghost_self.json` taiga, `_grass` open meadow, `_temperate`, each with a
large multi-part quadruped pack token from the probe's `spawn_big`, and `ghost_params
bound_extent [0, 0]` as the "before" in the same run): in the open the far legs drew over the
body before and nothing draws now; a token behind a bush or a trunk still ghosts exactly the
covered legs; the eight avatars at home zoom differ by 17 pixels at 3 percent fuzz between
before and after (the one sampled head behind a crown kept its ghost once `bound_gap` replaced
`min_gap`; with the full 0.5 m margin added to the stretch it had faded). Tests:
`tests/unit/test_token_ghost.gd` (bounds, mesh space, scale, late dressing, margin). Mobile and
Compatibility: only built-ins (MODEL_MATRIX, INV_VIEW_MATRIX, VIEW) are added; `hint_depth_texture`
is the unchanged requirement. MSAA 4x and the lo-fi pass are unaffected (no new texture reads).

## Terrain response in the scatter generator (2026-10-24, steps S12a and S12b)

A rule's `slope_min_deg` and `response` curves (docs/systems/scatter.md "Terrain response") run in
the native library too since S12b (`version()` carries `curves`). A library built before S12b
lacks the word, and `ScatterNative._refusal(species)` then sends a curved job to GDScript, which
is about 36 times slower for the probe cell (the "17x" of S12a predates the native grid decode;
see the native numbers below). Measured headless on the debug build, quiet machine,
`tools/native_scatter_run.gd -- --task=curves` (the probe cell of the native section, one thread,
GDScript forced, 9 runs interleaved, medians):

| Variant (every rule of the probe biome carries it; identity curves, so the rows are unchanged) | Job | Delta |
|---|---|---|
| legacy (no field) | 736 ms | 0 |
| identity `slope` curve | 753 ms | +17 ms (+2.3%) |
| identity `height` curve | 756 ms | +20 ms (+2.7%) |
| identity `wet` curve | 750 ms | +14 ms (+1.9%) |
| all three curves | 764 ms | +28 ms (+3.8%) |

- Per call, `ScatterGenerator._terrain_keep` alone on the document's fields (20 000 points,
  GDScript): 405 ns of call and dictionary-read overhead with no field, 2.6 us with `slope_min_deg`
  (one `normal_at`, an `acos`), 2.7 us for a slope curve, 1.3 us for a height curve, 0.8 us for a
  wet curve, 4.1 us for all three. A legacy rule never calls it (`entry.has_response` is false), so
  legacy rows, plans and times are unchanged; the golden digests (`test_scatter_mass.gd`) and
  `test_scatter_native.gd` pass with no edit.
- `slope_min_deg` 20 on every rule of the (mostly flat) probe cell cut the job to 217 ms because
  it removes most rows; that is a smaller job, not a faster evaluation.

### Native (S12b)

Same task, same run, the library's `generate` and the whole `ScatterRegen.run` (pack included)
alternated with the GDScript runs, 45 native runs per variant, medians, debug build (-O2):

| Variant (identity curves, rows unchanged) | Native job | Delta | Library alone | Delta |
|---|---|---|---|---|
| legacy (no field) | 20.67 ms | 0 | 18.25 ms | 0 |
| identity `slope` | 20.68 ms | +0.01 ms (+0.1%) | 18.32 ms | +0.08 ms (+0.4%) |
| identity `height` | 20.60 ms | -0.07 ms (-0.3%, noise) | 18.36 ms | +0.11 ms (+0.6%) |
| identity `wet` | 20.62 ms | -0.05 ms (-0.2%, noise) | 18.27 ms | +0.02 ms (+0.1%) |
| all three | 20.71 ms | +0.04 ms (+0.2%) | 18.41 ms | +0.16 ms (+0.9%) |

- The evaluation costs under 1 percent of the library's time, inside the run-to-run noise of the
  job (the estimate was "a few percent"). The GDScript delta of the all-three variant (+30 ms)
  over its 4.0 us a call implies about 7.5 thousand candidates reach the block in this cell, so
  the native cost is about 20 ns a candidate (0.16 ms over 7.5 thousand), the design's "tens of
  nanoseconds" (this count is derived, not instrumented).
- The whole probe-cell job, `--task=job`: GDScript 735 ms, native 20.5 ms (pack 1.1 ms plus
  library 18.2 ms), 35.8 times; with all three identity curves 768 ms against 20.7 ms (37 times).
  `ScatterNative.pack` now takes 1.1 ms (the grid decode is native), so the "44 ms" and "17x" of
  the 2026-10-20 native section are superseded for this cell; the curved job is as fast as a
  legacy one. No warning is needed for a built library, only for a missing or stale one (a stale
  library fails `test_scatter_native`, docs/systems/scatter.md "Native path").

### The water_dist axis (S12c, 2026-10-25)

Same task, debug build, headless, shared machine (indicative). The axis needs the distance grid
(`ScatterTerrain.water_distance_grid`): an exact `DistanceField` transform over the water's
bounding rect grown by 64 m, in GDScript, built lazily on the first lookup of a job that has a
`water_dist` curve and cached by the dressing's content, so it is paid once per water change, not
per job and never by a legacy rule:

| Map | Samples | Grid build | Cached lookup | Sampler (GDScript) |
|---|---|---|---|---|
| 24 m (16 cells) | 99 x 99 | 5.8 ms | 0.01 ms | 0.82 us a call |
| 61 m (200 ft) | 245 x 245 | 31 ms (30 ms in the bench) | 0.02 ms | 0.84 us a call |
| 97 m (64 cells, 0.153 m spacing, the sample maximum) | 638 x 638 | 201 ms | 0.10 ms | 0.83 us a call |

- A lookup (`water_dist_at`, one bilinear read) costs 0.8 us in GDScript; `ScatterTerrain.keep`
  alone with an identity `water_dist` curve is 1.6 us a call (the call and dictionary overhead
  is 0.5 us), against 1.4 to 2.7 us for the other axes.
- The probe cell's job with every rule carrying an identity `water_dist` curve (rows unchanged,
  a lake beside the cell so the grid is real): GDScript 803 ms against 783 ms legacy (+20 ms,
  +2.5%); all four identity curves 843 ms (+7.7%). Native: identity `water_dist` 21.30 ms against
  21.28 ms legacy (+0.1%; library alone +0.14 ms, +0.7%), all four 21.95 ms (+3.2%, one noisy
  median among the four), within the run-to-run noise of the earlier S12b table. The grid itself
  adds one array to the job's source (`ScatterNative.pack` shares it by reference), no copy.
- Probe: `godot --headless --path <project> --script res://tools/native_scatter_run.gd --
  --task=curves` (it now dresses a lake first and prints the grid build time).

## Structures: the painterly look (card S6, 2026-10-28)

**Indicative, not the full pinned pass.** The GPU was shared (`nvidia-smi` read 39 % and P3 before the
run; the user was using it), so every number is a median over about 1,200 to 1,550 frames of one
8 s window and the p95 and worst values swing with other work (a window's p95 went from 3.1 to
9 ms between two identical states). Render job `structures_s6_perf` (a real 1920x1080 window, vsync
off, debug build, new unsaved 300 ft temperate forest, seed 1234, home zoom 60), 20 structures laid
by probe `structures.gd many` (the four starter recipes in turn, a 5 by 4 grid 14 m apart, each its
own seed and yaw; 27,565 triangles over the 20 structures).

| State | World GPU median (ms) | CPU median (ms) | Visible prims | Shadow prims | Scatter instances |
|---|---|---|---|---|---|
| No structures (first window) | 4.65 | 5.16 | 1.47M | 435k | 13,315 |
| 20 structures, painterly materials | 4.41 | 4.97 | 1.35M | 392k | 12,050 |
| The same, every mesh one plain `StandardMaterial3D` (control) | 4.16 | 4.89 | | | |
| 20 structures, painterly again | 4.50 | 5.07 | | | |
| No structures again (last window) | 4.91 | 5.47 | | | |

Reading it: the structures' footprints clear scatter (1,265 fewer plant instances, 120k fewer
visible primitives), which pays for the structures' own 28k triangles and shadow casting, so the
town costs no more than the map without it (the two no-structure windows differ by 0.26 ms, which is the
noise floor). Against the plain-material control the painterly shaders cost about 0.25 to 0.35 ms
GPU median at this view (the whole town fills about a fifth of the screen), which is the price of the
two custom `light()` functions and the noise; two of the three windows say so, the third (p95 9 ms) is
contaminated. Cost follows how much screen the buildings fill. Per structure: a cottage 1,1k and a
townhouse 0.9 to 2.5k triangles, within the 12k soft budget; a street of lots is about 1,000 each.
Shader terms: no extra texture read over the old ORM materials (masonry samples the same three
textures, a roof none), one 3D value noise (8 hashes) per fragment, no uniform branch, specular off.
Not run on the Compatibility or Mobile renderers; both support the built-ins used and a `light()`
function, as the foliage shaders do.

### Structures: ink and clump patches (card structures-ink, 2026-10-28)

Indicative (GPU shared, 37 to 38 % busy and P3 before both runs; the second run's whole map drifted
0.8 ms slower, so compare within a run). Job `structures_s6_perf`, run on main then on the branch, back
to back. GPU median ms over about 1,400 to 1,700 frames per 8 s window:

| State | main | with ink and clump patches |
|---|---|---|
| No structures (first) | 4.45 | 5.26 |
| 20 structures, painterly | 4.32 | 5.07 |
| Same, plain material (control) | 4.04 | 5.04 |
| 20 structures, painterly again | 4.42 | 5.07 |
| No structures (last) | 4.80 | 5.54 |

Painterly minus plain control: 0.28 and 0.38 ms on main, 0.03 ms on the branch, so the new terms
(one more 3D value noise per wall and roof fragment, one `fwidth` of the normal, a fresnel) add no
cost the noise floor shows; the old fine-mottle noise on walls was replaced, so walls evaluate the
same two noises as before. No new texture reads.

## Structure decor plants: one baked mesh (polish3, 2026-10-30)

Ivy and flower-box plants of a decorated building were one MultiMesh per decor asset (about 8 nodes,
14 or more draws each). They are now one baked `MeshInstance3D` with 2 to 4 surfaces. Render job
`polish3_decor` (probe `decor.gd`, shared GPU, indicative; new 320 m map, home zoom 60 for 30
buildings, zoom 30 for 12): draws 4,530 to 3,798 for 30 decorated buildings, 2,548 to 2,378 for 12;
CPU frame median unchanged (5.8 and 5.3 ms); `_add_decor` 3.8-4.3 ms to 1.2-1.8 ms per building;
baked mesh memory 10.8 MB for 30 buildings. Decision line was 40 MB.

## Wind (wind_a, 2026-10-30)

The global wind ([systems/wind.md](systems/wind.md) phase (a)): the `Wind` autoload publishes three
global `vec4` uniforms and the foliage include reads them in place of its per-material gust vector
and `TIME`. Shared GPU, indicative numbers, not a pinned pass.

- **Autoload CPU.** Render job `wind_a_look`, probe `wind.gd cost`: `Wind.publish` (the model for
  the three vec4s, the change check, and the sets that did change; the clock moving so the phases
  change every call) 2.87 microseconds per call, `Wind.wind_at` 3.37 microseconds per call, 20,000
  calls each. A frame costs one `publish` (about 0.003 ms against the 0.1 ms budget) plus the 1 s
  reduce-motion poll. Uniform sets are pushed only for the vec4s whose value changed: with a pinned
  clock and a settled state a frame makes zero sets (unit test `test_wind_autoload.gd`).
- **Draw calls.** Unchanged: no new material, node or pass; the globals are one uniform buffer
  the renderer already uploads.
- **Shader (GPU).** Same job on main and on the branch, forest map (`temperate_forest_summer_s1`,
  150 ft), 1920x1080, vsync off, 4 s samples of the world viewport's GPU time: close zoom 3.72 ms
  median on both (main 3.717, 3.719, 3.727, 3.723; branch 3.715, 3.713, 3.736, 3.727), home zoom
  3.27 to 3.68 on main and 3.28 to 3.63 on the branch (the clock drifted the same way on both
  runs). The vertex stage gained one `sin` (the storm ripple, evaluated also at ripple 0) and a few
  multiplies and lost a `normalize`; the difference is below the noise floor.
- **Why TIME stays for sway.** Each plant's own oscillation still reads `TIME` (a per-plant jitter
  that does not need to agree between peers), so it keeps its hourly wrap; only the gust fronts
  moved to the wind clock.
- **Look A/B at calm.** Main against the branch, wind frozen (clock 0), the wind's direction set to
  the old gust direction: the mean channel difference over 1920x1080 is 0.007 at home zoom (410
  pixels over 8) and 0.15 to 0.26 at close zoom, against 0.12 to 0.24 between two runs of the same
  code (the scatter and shadows differ a little run to run).

### Weather particles follow the wind (wind_b, 2026-10-30)

Phase (b): the weather renderer samples the wind and writes the particle materials a few times a
second. Render job `wind_b_look`, probe `wind.gd particle_cost` (20,000 calls, shared GPU,
indicative; CPU microseconds are less affected by the GPU than frame times):

- **`wind_due` (every frame, the common case)** 0.16 to 0.17 microseconds per call.
- **Sample plus smoothing plus change check plus material write** (`gust_at`, `wind_at`, `step_wind`
  with 63 percent of the calls writing, because the test moves the sample position and clock
  hard) 9.6 microseconds per call; in play one frame in six at most (the 0.1 s interval) and a
  steady wind writes nothing.
- **Amortized cost per frame** about 1.8 microseconds (0.0018 ms), against the 0.05 ms aim.
  The whole `_process` (emitter positions, extents and AABBs, which existed before) is about
  6 microseconds.
- **Counts and draws.** Rain 1000, snow 600 and streaks 200 particles as before; no node, mesh,
  material or pass was added, so the draw calls are unchanged by construction (not re-counted).
  The streaks' `visible` flag changes only when the wind sample crosses zero (reduce-motion).

### Mills, vanes and cloth follow the wind (wind_c, 2026-10-30)

Phase (c). CPU measured by `tests/unit/test_structure_wind.gd`
(`test_cost_of_ten_mills_and_thirty_vanes_per_frame`: headless on the editor binary, 2000 frames of
`step(0.016)` on nodes outside the tree, so a release build is faster); the card's aim is 0.05 ms:

- **Mills** 2.8 microseconds each per frame, so 10 mills 0.028 ms. Before the 0.1 s wind sample it
  was 5.5 each (0.055 ms): the sample (`Wind.wind_at`: direction, gust, three phases) was most of
  it; the rest is two exponential eases and two `Basis` writes.
- **Weathervanes** 2.7 microseconds each (7.4 before sampling every 0.1 s), so 30 vanes 0.08 ms.
  Only nodes whose `VisibleOnScreenNotifier3D` is on screen run: 5 on screen cost 0.014 ms, and
  30 at once is the extreme, over the aim. All 40 together: 0.107 ms.
- **Cloth** costs the CPU nothing per frame (a vertex shader branch; `StructureCloth.attach` runs
  once per build on the worker). The GPU work is one gust field (three sines) plus three sines and a
  few multiplies per vertex of the `cloth` surface only (16 to 40 vertices a building); not
  separable from noise on the shared GPU.
- **Draw calls**: cloth and windmills unchanged (one `ornament_cloth` surface per building as
  before). A building with a weathervane gains one draw: its arrow, shaft and tail leave the
  `ornament_metal` mesh for one `vane_ornament_metal` mesh under the `Vane` node (32 triangles
  of the 56 the metal held on the cottage of the render job).

## Settlement furnishings (card settlement, 2026-10-31)

Indicative (shared GPU, `jobs/settlement_perf.json`, a 250 ft map, three 52 m two-sided guild-house streets
dressed market_town at density 1.5): 154 furnishings in 14 baked cells, 62 draw surfaces (4 to 5 per cell),
29.7k triangles, 89k vertices (about 10 MB of arrays). Cold first dress (four variants of every prop used,
4 cells): 74 ms bake after a 25 ms plan; a re-dress with warm variants 48 ms; static memory +1.9 MB for the
first dress. No collision. The design's estimate (18 to 27 draws per 150 props) is exceeded about 2.5 times
because 24 m cells cut a street into 4 to 5 cells of 4 to 5 materials; a 48 m cell would roughly halve it
(not tried). Probe: `probes/settlements.gd` action `perf`.

Look pass (topic settlement_look, 2026-10-31), headless count of the same three streets (152 placements after
the slope and wet-ground skips, 28.2k triangles, unchanged): 24 m cells with one surface per kind 13 cells and
64 surfaces; kinds that share a material merged (`SettlementBake.look_kind`: wood, accent, thatch, boards and
trim are one surface; stone, cloth, glass, metal and leaf stay apart) and 48 m cells (`CELL_M`) 8 cells and 34
surfaces, 47 percent fewer draws, a cell holding 3 to 5 surfaces. A cell spans at most about 27 m of street
along its axis (the grid cuts a street at x = 0 and 48 m), 3 m high and 12 to 27 m across, so a distant cell
still culls on its AABB. Triangles do not move. The measuring script is a few lines over `AuthoringEditor`
(place three row walls, `settlements.dress`, `flush`, read each cell's surface count).

## Settlement ground (topic villages2, 2026-10-31)

Indicative (shared GPU; in-run A/B inside `jobs/villages2_perf.json`: a 250 ft temperate forest map, three
52 m two-sided market_town streets dressed bare then with the ground, undone, twice; vsync off, home
zoom 60, wind frozen; `probes/settlements.gd` `dress` with `ground` false or true). Per street the ground is
22 strokes (2 road capsules, 20 door-path strokes), 1 painted slot (2 with a plaza, 3 for two villages with
plazas of different kits), one history group. Main-thread cost of the `dress` call: bare 36.7, 47.6 and 58.8
ms (streets 1 to 3), with ground 88.2, 101.3 and 90.1 ms (second round; first round 109.5, 89.0, 101.0),
so about 40 to 55 ms more: plan 3 to 13 ms, paint 30 to 70 ms (stroke begin and dabs about 15 ms, ending
the stroke 2 ms, `apply_surface_diff` 14 to 53 ms: the ground update of the changed rectangle and the
scatter request that clears plants, the first of a run the dearest). It is a one-off click hitch: the
worst CPU frame while three streets were dressed was 124 to 148 ms with the ground and 77 to 162 ms bare
(the bare record covered 7 frames only). Settled GPU render time (3 s, median): bare 2.60 and 2.82 ms,
ground 2.86 and 2.89 ms: +0.07 to +0.26 ms, inside the run's own drift (the two bare runs differ by 0.22).
Stroke merging (nearly straight road runs into one capsule) took the road from 35 strokes to 2 and the
`paint` figure from 49 to about 30 ms for the second and third street. Adding a structure pays one more
`StructureDoorPaint.joined` read (two array reads) in its key.

Villages3 (2026-10-31): the record keeps its strokes and Clear, a re-dress, a change of character and `pave` take the
previous strokes back (`SettlementUnpaint`) before laying the new plan. The take-back replays the list on a scratch
grid through the same `SurfaceStroke` dabs (so it costs about what laying costs) and then walks the samples the
strokes reach once in GDScript; it is one more click hitch of the same kind, one history entry with no new draws
or memory in the frame. The wider road (`0.77 x setback`, 2.31 m a side at the default) paints about a third more
samples under the same 2 road capsules and the same door strokes. Numbers (indicative, shared GPU, one run of
`jobs/villages3_clear.json`, the same 52 m two-sided streets with a plaza, 23 strokes): the take-back of a Clear
or re-dress call took 113.3, 112.9 and 119.0 ms (replay on the scratch grid, the per-sample walk in GDScript, then
`apply_surface_diff`, whose ground update and scatter request are the shared cost), against 37 to 86 ms for the
paint of a dress in the same run. So a re-dress is a one-off hitch of about 200 ms (take-back plus lay) where it
was about 50 to 100 ms, and a Clear is about 115 ms; neither touches the frame cost afterwards. The per-sample
walk (`SettlementUnpaint._unpaint_sample`, a few thousand samples) is the obvious thing to move native or to
skip faster if it ever matters; no GPU or draw-call numbers changed (the paint is the same surfaces).

## Build hitches, round 1 (topic hitches, 2026-10-31)

Owner decision 2026-10-31: cut the main-thread hitches of building (place a building, place 32, Dress a street,
re-dress, Clear, load a map with 44 structures) without changing the look or determinism (saves, digests and
live-edit peers byte-identical). Goal: the top three hitches fall by a third, or show why they cannot.

Procedure. `jobs/hitches_profile.json` (about 90 s) and `jobs/hitches_load.json` with `probes/hitches.gd`: a 300 ft
temperate forest map (seed 1234), 1920x1080, vsync off after the map is ready, home zoom 60, wind frozen, debug build,
shared RTX 3080 (33 to 43 percent busy and P3 before each run). `rec` records every frame time between `begin` and
`end` and prints the worst frames with their frame index; `place` lays N buildings (per_frame 1 or all in one frame),
`dress`, `redress` and `clear` time the call and the settlement layer refresh, `paint_split` times the lay and
take-back stages, `split` times the install of one structure. Same code run twice before the change (runs 1 and 2) and
once after; idle median 4.7 ms at the start and 4.2 ms at the end in every run (no drift between runs), idle worst
frame 10.6 to 12.7 ms (the noise floor, about 11). Worst-frame figures are indicative; the table gives before (runs 1/2)
and after.

| Action | Before | After |
|--------|--------|-------|
| Place 1 building, first of the session (cold) | worst 218/193 ms, 2nd frame 97/94 | 170 ms, 83 (not changed) |
| Place 1 building, warm | worst 28 ms | 17 ms |
| Place 32, one per frame | worst 94/43/42/40, 14 to 17 frames over 33 ms, jank 537 to 640 ms | worst 71.5 (the one cold style install), then 20; 1 frame over 33 ms; jank 67 ms |
| Place 32 in one frame (burst) | worst 461/396 ms, jank 547 to 635 | worst 110 ms, jank 108 |
| Per structure add, main thread | 14.5 to 15.3 ms | 4.2 ms |
| Dress street 1 (first: ground retable) | call 123 to 126 ms, worst frames 139 to 143 and 75 to 87 | call 122.8, frames 139 and 76 |
| Dress street 2 | call 86 to 88, worst 102 to 105 | call 76.9, worst 95 |
| Re-dress | call 155 to 168, worst frame 170 to 186 | call 144, worst 161 |
| Clear | call 82 to 86, worst frame 97 to 105 | call 69, worst 86 |
| Load a map with 44 structures (39 laid, 5 refused) | worst 297/101/90/83/82/77, jank 638 to 654 | worst 310/99/95/87/84/73, jank 657 and 634 |

What moved. Placement: `StructureDecor.triangles_of` copied every surface's arrays (`surface_get_arrays`) of the
25 decor rows on every `StructureLoadInfo.info_of`, which runs once per refresh and again per `_process` launch:
9.5 to 11.7 ms per call. It now reads `ArrayMesh.surface_get_array_index_len / 3` (the same 5636 triangles, 0.01 ms).
That alone took the per-add cost from about 15 to 4 ms; the burst of 32 went from 461 to 110 ms and the one-per-frame
jank from about 590 to 67 ms. What is left per add: the `edited` listeners (about 2.5 ms, the authoring controller's
tool refresh) and the key hash (about 1.2 ms, grows with N). Clear: the settlement layer refresh re-stood every plan
on every ground change; it now keeps a plan's rows when its `sig` and the `StructureGeometry.ground_fingerprint` it was
stood on are unchanged and nothing was missing (16.9 to 3.1 ms in a Clear; the stand output is identical). The
unpaint walk skips samples whose replay weight is all zero, and the exposure tables of `SurfaceStroke` are cached by
(seconds, erasing) instead of rebuilt per dab (about 1 ms per lay). All outputs byte-identical
(`tests/unit/test_build_hitches.gd` pins the triangle count, the cached tables and the keep-or-re-stand rule).

What did not reach a third, and why. Of the top three, only placement (burst or sequence) fell by far more than a
third. Clear fell about 18 percent, re-dress about 6 to 10, Dress 0 to 8. The remaining cost is GDScript per-sample
work: `SurfaceStroke.dab` about 17 ms and the per-painted-sample `_unpaint_sample` loop about 33 ms of the 63 ms
take-back (replay about 15, finish 7, apply and ground update about 13); `ProcgenSettlement.place` 21 to 25 ms on the
main thread (pure, but the layer refresh is synchronous: a worker means an async refresh, not attempted); the first
Dress retables the ground layers (32 ms plus 12 ms broad); each stroke diff finishes with a zstd pass of about 7 ms
twice. Not fixed, with the idea for each: a native `dab` and unpaint walk (a DLL rebuild and float-exactness risk); an
`_unpaint_sample` with inline byte reads and no per-sample arrays (estimated 25 of the 63 ms); skipping unlay and lay
when a re-dress plan equals the record (changes Pave and erased-road semantics, so rejected); one ground refresh
across unlay and lay (about 10 ms); the cold first-use costs (first `info_of` loads the decor GLBs on the main thread,
70 to 95 ms; the first install of a style creates its materials, 60 to 90 ms), which a warm-up on opening the tool
would hide; the map-open frame of 300 ms; and a second 75 to 85 ms frame about 15 frames after the first Dress, whose
cause was not identified. Map load installs nodes cheaply (0.4 to 0.6 ms per structure), so its spikes are elsewhere
(the open itself and the settlement layers), unchanged.

## Build hitches, round 2 (topic hitches2, 2026-10-31)

Same goal and rules as round 1: main-thread cost only, output byte-identical. Procedure:
`jobs/hitches2_profile.json` (about 63 s; round 1's map, pose, vsync off, wind frozen, 1920x1080, debug
build, shared RTX 3080 at 37 percent and P3 before each run), adding a recorded Structure tool open before the
cold place, a re-dress of street 2 and a Clear of street 2 (the map's last dressing). One run before the change
and one after, back to back; idle median 4.8/4.1 ms before and 4.7/4.2 after, idle worst 11.2/11.1 and
10.8/10.5 (no drift; noise floor about 11 ms). Each call figure is one sample; call times of the same action
repeat within about 3 ms in a run (the two re-dresses of street 1). `jobs/hitches2_cold.json` timed the cold
costs one by one: decor `info_of` 68 ms, the masonry images 56 ms, and the first material of each structure
shader 6 to 26 ms (a second material of the same shader 0 to 0.4 ms: the cost is the shader, not the material).

| Action | Before | After |
|--------|--------|-------|
| Open the Structure tool | worst 19 ms, jank 2 | worst 49 ms, 5 frames of 44 to 49, jank 205 (the warm-up) |
| Place 1 building, first of the session | worst 168 and 79 ms, jank 214 | worst 75 ms, jank 60 |
| Place 1 building, warm | worst 16 ms | 18 ms (unchanged) |
| Dress street 1 (first) | call 125.0, frames 142 and 79 (frame 15) | call 113.2, frame 129; the 79 ms frame is gone |
| Dress street 2 | call 77.3, worst 94 | call 74.4, worst 92 |
| Re-dress street 1 (twice) | call 143.6 / 146.5 (take-back 63.3 / 64.6), worst 161 / 165 | call 109.0 / 115.5 (take-back 33.6 / 35.4), worst 126 / 134 |
| Re-dress street 2 | call 124.6 (take-back 54.3), worst 141 | call 102.6 (take-back 31.6), worst 120 |
| Clear street 1 | call 70.4, worst 86 | call 52.6, worst 68 |
| Clear street 2 (the last dressing) | call 149.6, worst 167 | call 132.0, worst 150 |

What moved. (1) `SettlementUnpaint._unpaint_sample` reads and writes the weight bytes in place with one
reused 16-int buffer (no `read_sample` arrays, no per-sample allocation, `real_of` a PackedInt32Array): the
take-back fell from 63 to 34 ms. `tests/unit/test_build_hitches2.gd` runs the old array version beside it on
4000 random samples (canonical and not, full and not, give-back cases) and compares every byte. (2)
`SurfaceStroke.write_block` skips a row that already holds its bytes after one native compare: the redo every
fresh diff gets through `apply_surface_diff` (the document holds the result already) wrote 12.8k bytes a block
one by one. (3) `AuthoringEditor.hold_ground` / `release_ground`: a Dress, re-dress, `pave` or plaza edit
applies the take-back's and every lay run's diffs at once and makes one ground update and one scatter request
over their union (the same document bytes; the ground and scatter recompute the union from the document). (2)
and (3) together are the rest of the re-dress and Clear drop (each 3 to 18 ms; not split per item). (4)
`StructureWarmup` (Structure and Village tools' `prepare`, once per map): a worker parses the decor GLBs and
decodes the masonry images, then one material of each of 12 structure shaders a frame through
`AuthoredStructures.shared_material` (the cache an install reads) drawn once by a `PipelineWarmer`. It moved
the cold first place from 168 + 79 ms to 75 ms and removed the 79 ms frame 15 frames after the first Dress
(round 1's unidentified frame: first-use furnishing shaders). The cost went to the tool open instead, as five
44 to 49 ms frames (the shader compiles, including their first draw): more total jank than before (265 against
216 ms over open plus place), but no frame over 50 ms, at a moment that is not a click on the map.

Not done or not explained. Async `ProcgenSettlement.place` (21 to 25 ms) was not attempted (budget). The
remaining 75 ms frame of a cold place is not identified (every warmed cost is paid before it; the install
itself is 0.7 ms in `split`). Clearing the map's last dressing costs about 80 ms more than another Clear
(take-back 129 against 47 ms), in both runs; its cause (the trim of the emptied slot, or a whole-map ground
update when the weights go) was not measured. The warm-up's open frames could be halved by warming fewer
shaders (a first building uses about five), at the price of a compile at first use for the others.
Round 3 (below) found and fixed the last-dressing Clear and reshaped the warm-up.

## Build hitches, round 3 (topic hitches3, 2026-10-31)

Same rules: main-thread cost only, output byte-identical. Procedure: `jobs/hitches3_profile.json` (about
60 s; round 2's job with `paint_split` before each Clear, which times the take-back's phases and reports
whether the ground re-tables, and `warm_report`, which prints `StructureWarmup.last_log`: each warm-up
unit's process frame and main-thread ms). Round 2's map, pose and settings; shared RTX 3080 at 35 to 40
percent and P3 before each run. One run of the round-2 code (with the logging added) and three after it,
back to back; idle median 4.7/4.2 ms (start/end) in all four runs and idle worst 9 to 12.6 (the noise
floor, about 11), so no drift. Run 2 split each draw into a color pass and a shadow-only pass (worse:
worst 36 ms, jank 178; reverted); the table's after is run 3. The warm-up cannot be A/B'd in one run (a
shader compiles once per process), so the before and after are separate runs; the Clear fix was also
seen in-run (`paint_split` against the real Clear, below).

| Action | Before | After |
|--------|--------|-------|
| Open the Structure tool | worst 52.7 ms, frames over 25 ms: 10, over 33: 5, jank 205 | worst 34.5, over 25: 6, over 33: 1, jank 131 |
| Place 1 building, first of the session | worst 82 ms, jank 66 | worst 72 ms, jank 57 (not changed) |
| Open plus first place, jank | 271 ms (round 2's figure 265; before any warm-up 216) | 188 ms |
| Clear street 1 | call 54.7, worst 73 | call 52.8, worst 70 (not changed) |
| Clear street 2 (the last dressing) | call 137.1, worst 157, ground update 83.5 (broad tint 68.7) | call 70.9, worst 91, ground update 21.7 (broad 6.2) |
| Dress street 1 / street 2 / re-dress, call | 116 / 72 / 110 ms | 114 to 124 / 73 to 79 / 110 to 115 over the three after runs (the run-to-run spread; nothing on that path changed) |

The last-dressing Clear. Clearing the map's last dressing empties its paving surface, so the take-back
trims that slot off the document's list (`MapDocument.trim_unused_surfaces`), the ground re-tables, and
`GroundLayerBinding._plan_tints` compared the new paint tints, one shorter, against the old with
`paints.slice(0, old size)`: never equal, so it marked the broad tint stale and rebuilt the mirror over the
whole map (68.7 ms on the 300 ft map) instead of the dressing's rectangle (6.2 ms). A trimmed slot weighs
nothing anywhere (the trim drops only trailing slots without paint), so every tint the mirror holds is
unchanged; the check now compares the common prefix. `tests/unit/test_build_hitches3.gd` trims a slot and
checks the mirror is the same image, updated in place, with the bytes and tint table a fresh terrain
builds; a recolored kept slot still rebuilds. What is left of the gap to another Clear (71 against 53 ms)
is the re-table itself (ground update 21.7 against 11 ms) and the trim's whole-map slot count (take-back
45 against 34 ms).

The warm-up. Round 2 made one material and drew it in the same frame, 12 times. Measured per unit: making
a material costs 6 to 30 ms of main-thread time (the shader compile; 0 to 1 ms for a second material of a
compiled shader, and the `StandardMaterial3D` trim's own shader is generated at its RID, so `MAKE` now
takes the RID), its first draw about 20 to 25 ms more in that frame's render (the pipelines), and
`ArrayMesh.duplicate` of the one-triangle warm mesh 5 ms a draw, a GPU read-back of its buffers. Now the
make and the draw are separate units in separate frames, the warm mesh is built from cached arrays (0.1 ms),
a frame takes units until 8 ms of its own time has gone (a draw ends it), a frame after a slow one (over 20
ms, at most 4 in a row) takes none, and the order puts a common first building's surfaces first (masonry,
tile, trim stone, panes, ivy). The Structure and Village brushes pause it on `leave` and resume it on their
next frame or the next `prepare`. The open now has no frame over 35 ms and one over 33, but the 25 ms
target is not met: what is left is one unit per frame, the compile of one shader (plaster 29.7 ms, thatch
20, masonry 16.7) or the first draw of one (26 to 32 ms frames), and neither can be split on the main
thread in Godot 4.7's renderer (the shadow-only split showed the shadow pipelines are cheap: the cost is
the color and depth pipelines of the first draw).

Not done. The 72 ms frame of a cold first place (5 frames after the add; still not identified) and an
async `ProcgenSettlement.place` (21 to 25 ms) were not attempted (budget).

## Eye view frame cost (topic eyeperf, 2026-11-03)

Measured overnight with the GPU otherwise idle (nvidia-smi before each run: 16 to 19 percent, 44 to 46 C,
P0), debug build, everything landed: painted sky and edge fog, the near-eye canopy fade, MSAA 4x at the
eye, the eye shadow fit (`EyeShadow`, below). Procedure: the pinned one above (1920x1080 window and world
viewport, vsync off, in-run A/B, medians of 4 rounds of 90 frames after 30 settle frames, order rotated
and reversed on odd rounds, home measured again after each round for the drift check), through the real
`EyeView` (`tools/render_jobs/probes/eye_perf.gd`, jobs `ep_perf_wild`, `ep_perf_hamlet`). Pitch is
positive looking down. "x home" is GPU time over the home ortho pose in the same run.

| map, pose (yaw 45 / 165 / 285) | GPU ms (wall ms) | x home | primitives |
|---|---|---|---|
| wild 150 ft valley, home | 2.99 (3.49) | 1.00 | 445,000 |
| wild, eye pitch 0 | 3.36 / 2.81 / 2.33 (3.78 / 3.30 / 2.82) | 1.12 / 0.94 / 0.78 | 526k / 288k / 223k |
| wild, eye pitch 10 | 3.69 / 2.99 / 2.51 (4.19 / 3.48 / 2.98) | 1.23 / 1.00 / 0.84 | 534k / 307k / 238k |
| wild, eye pitch -20 | 2.28 / 1.84 / 1.91 (2.72 / 2.31 / 2.38) | 0.76 / 0.62 / 0.64 | 444k / 234k / 228k |
| dressed hamlet (76 m), home | 2.68 (3.17) | 1.00 | 526,000 |
| hamlet, eye pitch 0 | 2.21 / 2.85 / 2.29 (2.68 / 3.33 / 2.80) | 0.82 / 1.06 / 0.86 | 312k / 814k / 567k |
| hamlet, eye pitch 10 | 2.39 / 3.07 / 2.55 (2.90 / 3.55 / 3.03) | 0.89 / 1.14 / 0.95 | 325k / 815k / 549k |
| hamlet, eye pitch -20 | 1.56 / 2.15 / 1.94 (2.03 / 2.63 / 2.42) | 0.58 / 0.80 / 0.72 | 299k / 771k / 566k |

Drift: home measured after each round against home before it, GPU ratio over all rounds 0.996 (wild),
1.007 (hamlet), 1.005 and 1.008 in the A/B runs; single rounds scatter 0.91 to 1.25, so only the medians
over four rounds mean anything. The eyeprobe numbers (one spot, forced camera, no sky, no MSAA: home 2.66
GPU, eye pitch 0 1.71, pitch 10 1.90, at a different yaw: its yaw 45 looked another way than
`EyeView`'s) say the same thing: the eye was cheaper than home there, and it still is on every pose
except the wild map looking at yaw 45 (the denser direction: 526k primitives against 445k at home).

Over the home budget by more than 15 percent: only the wild map at yaw 45, pitch 10 (1.23 x; 1.32 x in the
A/B run, which ran hotter at 70 C), and pitch 0 at 1.12 to 1.19 x. In-run A/B at that pose (yaw 45, GPU ms,
wild; hamlet in parentheses, same variants):

| variant | pitch 0 | pitch 10 |
|---|---|---|
| shipped | 3.51 (2.30) | 3.89 (2.51) |
| no painted sky and fog | 3.33 (2.20) | 3.71 (2.44) |
| no near-eye fade | 3.41 (2.25) | 3.79 (2.47) |
| no MSAA 4x (the shipped setting 0) | 2.51 (1.88) | 2.82 (2.08) |
| shadow distance 100 m | 3.52 (2.32) | 3.89 (2.55) |
| all four off | 2.26 (1.73) | 2.60 (1.97) |

The cause is MSAA 4x at the eye: +1.0 ms (+40 percent of the frame) on the wild map and +0.4 ms on the
hamlet; the painted sky costs 0.1 to 0.2 ms and the fade 0.05 to 0.1. A longer shadow distance costs
nothing: forcing 120 / 160 / 200 m on the wild map gave 3.48 / 3.45 / 3.37 ms at pitch 0 against 3.51 for
the fit (the 100 m floor there), so longer is, if anything, slightly cheaper. Proposed smallest fixes,
NOT applied (each changes the look, and the owner judges clips): MSAA 2x at the eye
(`VisualEffectsController.effective_antialiasing_level`, one line, not measured) or FXAA (cheaper, read
clean in the eyeprobe stills, needs the foliage variant logic). The eye is at most 1.23 x home on the
densest pose measured and 1.14 x on the dressed hamlet, which is far under any frame budget (3.7 ms).
Not covered: a forest interior, other spots, release builds, and the map sizes below.

Shadow distance at the eye (`EyeShadow`, `MapViewFit.follow()` under a perspective camera): the fit is
the distance that keeps the fade band beyond the map's farthest corner from where the eye stands
(horizontal, so it does not move when the eye turns), rounded up to 10 m, between the 100 m floor and
200 m x map scale. Map "sizes" in the new-map dialog are feet: the 150 map is 45.7 m, the 250 map 76 m, so
on every map under about 300 ft the fit is the 100 m floor and nothing changes; it takes effect on larger
maps. A 600 ft build did not finish in 15 minutes and was dropped, so the fit above the floor was not
measured in a real level (unit tests cover the maths).

## Eye token pins and edge arrows (card eyepin2, 2026-11-04)

The eye's far-token pins (one MultiMesh draw, `TokenMarkers`) and screen-edge arrows (`TokenEdgeArrows`, a
Control drawing polygons and text per arrow) measured in-run against themselves switched off
(`eye_perf.gd` with `tokens` and variant key `markers`; job `eyepin2_perf`; the pinned procedure above:
vsync off, 1920x1080 window and world viewport, 4 rounds of 90 frames, medians, order rotated and reversed,
debug build). The street map (250 ft hamlet, 27 bulky props), eye at (-18, -17), pitch 3, 8 avatar tokens
12 to 47 m away, so some pose always has pins in frame and several arrows at the edges. GPU ms, ship / off:

| yaw 0 | yaw 90 | yaw 180 | yaw 270 |
|---|---|---|---|
| 4.550 / 4.543 | 3.442 / 3.467 | 5.488 / 5.460 | 5.922 / 5.927 |

Home (orbit) 6.134 GPU; drift home_end over home 1.000 overall (single rounds 0.85 to 1.22: the GPU was
shared, so only the in-run pairs count). Every pair is within 0.03 ms GPU (noise). CPU render time is
0.02 to 0.04 ms higher with the markers and the draw calls 21 to 39 higher (the arrows' canvas items),
primitives about 240 higher. Net: no measurable cost with 8 tokens; the orbit view takes the same early
return as before (a perspective-camera check), not measured separately.

## Eye foliage light (card eyefoliage, 2026-11-03)

The eye view's foliage light (`EyeCanopy` "eye light": a raised painted shade floor, full ambient and a
back glow on painted cards in `light()`, a small emission lift on bark, tree surfaces only) costs nothing
measurable. In-run A/B through `eye_perf.gd` (variant `light: false` sets `foliage_eye_light` 0 on every
wind material; job `eyefoliage_perf`), the pinned procedure, 4 rounds of 90 frames, 150 ft valley seed 3,
eye at (10, 10), debug build, GPU 20 percent and 47 C before. GPU ms, ship / no light:

| map | p0 y45 | p0 y225 | p0 y315 | p10 y45 | p10 y225 | p10 y315 |
|---|---|---|---|---|---|---|
| boreal taiga (home 2.78) | 4.20 / 4.25 | 2.34 / 2.33 | 3.08 / 3.05 | 4.36 / 4.37 | 2.55 / 2.57 | 3.28 / 3.26 |
| temperate forest (home 3.12) | 3.65 / 3.67 | 2.50 / 2.50 | 2.82 / 2.82 | 4.07 / 4.06 | 2.81 / 2.80 | 2.93 / 2.93 |

Every pair is within 0.06 ms (noise; drift 0.99 to 1.01). The orbit view takes one uniform branch that
returns 0 (`eye_light_weight`), not measured separately. The same card widened the near-eye fade from
0.7 / 2.6 m to 1.2 / 4.0 m, which discards more fragments near the eye; not A/B'd against the old radii.

### Near grass at the eye (topic eyegrass, 2026-11-03)

The near-grass term (`docs/lighting-and-environment.md` "The eye view's near grass": thinning by
shrinking tufts into their foot, color, taper; vertex and fragment work on grass only, eye pass
only) measured in-run against itself switched off (`CanopyFade.eye_grass_enabled`, `eye_perf.gd`
variant `grass`; job `eyegrass_perf`, the pinned procedure above, 4 rounds of 90 frames, debug
build, GPU shared with nothing else known running). GPU ms, ship / off:

| map, pose | yaw 45 | yaw 165 | yaw 285 |
|---|---|---|---|
| dressed hamlet, pitch 0 | 4.21 / 4.31 | 2.28 / 2.23 | 2.95 / 3.09 |
| hamlet, pitch 12 | 4.44 / 4.69 | 2.53 / 2.51 | 3.15 / 3.36 |
| savanna 150 ft valley, pitch 0 | 3.34 / 3.28 | 2.29 / 2.29 | 2.17 / 2.11 |
| savanna, pitch 12 | 3.76 / 3.65 | 2.58 / 2.49 | 2.40 / 2.31 |

Home 3.50 (hamlet) and 3.40 (savanna); drift home_end over home 1.011 (hamlet; single rounds 1.00 to
1.14). Primitives are identical either way (a thinned tuft is still drawn, as degenerate triangles).
On the meadow's dense grass the thinning pays for itself: 2 to 6 percent cheaper looking into the
grass (yaw 45 and 285), 1 to 2 percent dearer (within noise) where there is little. On the savanna's
sparser tufts it costs 0 to 4 percent, at most 0.11 ms. Net: within about 0.1 ms either way at every
pose measured; the hamlet's worst pose (pitch 12, yaw 45) is 0.25 ms cheaper.

Round two (eyegrass2, 2026-11-03: warm path keyed on red over green, thinning 0.85 on a 0.7
power curve; same job, GPU shared and noisier, hamlet drift per round 0.29 / 1.01 / 0.97 / 1.24, so
indicative only). GPU ms, ship / off: hamlet pitch 0 yaw 45 5.90 / 5.07 (the slow first round),
yaw 165 2.60 / 2.30, yaw 285 2.94 / 3.14; pitch 12 yaw 45 4.92 / 5.01, yaw 165 2.68 / 2.50, yaw 285
3.12 / 3.55. Savanna pitch 0: 3.50 / 3.39, 2.56 / 2.29, 2.16 / 2.10; pitch 12: 3.86 / 3.65, 2.73 /
2.47, 2.45 / 2.30. Savanna ship is 0.07 to 0.27 ms dearer than off (mean about 0.18 ms), the hamlet
swings both ways by up to 0.4 ms with no pattern beyond the noise. The extra work is one `pow` per
tuft in the vertex stage and a few mixes in the fragment: expect it to stay within noise (about
0.2 ms on a sparse map).

Flowers exempt from the term (eyeflowers, 2026-11-03): in-run A/B of the flower exemption on versus
off (`eye_perf.gd` variant `flowers`, job `eyeflowers_perf`, dressed hamlet, pitch 12, four yaws, 4
rounds of 90 frames, a headless Godot from another session running beside it, so indicative only).
GPU ms, flowers kept / flowers thinned / grass off: yaw 45 4.659 / 4.651 / 4.888, yaw 135 3.867 /
3.876 / 3.846, yaw 225 3.060 / 3.106 / 3.159, yaw 315 3.739 / 3.728 / 4.061. Primitives and draw calls
are identical in every pair (a thinned flower is still drawn as degenerate triangles, so a surviving
one adds no draw and no triangle); drift home_end over home 1.016 (per round 1.063 / 1.024 / 1.005 /
1.020). Kept versus thinned is within 0.05 ms at every pose, i.e. noise. On the hamlet (eye at 0, 30):
1348 flower instances in all, 103 within 9 m of the eye, about 60 of which the near grass term would
have thinned (530 other grass tufts lie within that radius).

## Ground pre-pass (topic perfaudit, card gpuprepass, 2026-11-08)

With SSAO on, Forward+ draws the depth pre-pass in its normal-roughness mode, and the ground's
NORMAL and ROUGHNESS needed its whole layer blend, so the ground shader ran twice per pixel. Two
changes (`docs/ARCHITECTURE.md` "Ground lighting through light()"): the ground shades through a
`light()` fed by fragment-to-light varyings (the pre-pass sees the interpolated normal and a
wet-line roughness), and the ground and skirt materials sort after the foliage
(`render_priority` 1), so the pre-pass runs the ground's fragment only where no card covers it.

**How.** RTX 3080, nvidia-smi idle before each run (0-5 %, P8, 42-43 C), Vulkan Forward+, 4.7.2
debug, the perfaudit_gpu render-job probe (`tools/render_jobs/probes/perfaudit_gpu.gd`) with
`--gpu-profile`: in-run A/B, 6 rounds (first discarded), order rotated and reversed, 20 settle +
60 measured frames per configuration, median of the round medians [range]; 100 ft
temperate_forest_summer_s1, valley, seed 1234; SSAO on, lo-fi on, shadows High, MSAA off; 1440p
and 4K = the world viewport resized in-run. "Before" is the old path rebuilt in-run
(`gshader` spec `authored_ground.gdshaderinc#GROUND_LOOK,GROUND_PREPASS_FULL`, `gprio` -1 for the
old order). Noise floor: the same configuration twice in a run, 0.002 ms; drift 0.99-1.07.

Engine behavior (probe shader: a 192-step hash loop feeding one output, swapped onto the
ground; pre-pass ms at home with SSAO): none 0.57, ALBEDO 0.58, AO 0.57, light() varying 0.57,
BENT_NORMAL_MAP 0.56, NORMAL 1.00, ROUGHNESS 0.99, NORMAL_MAP 0.99; SSAO off all 0.44. The loop
cost 0.30 ms in the opaque pass in every case.

| Committed vs before, home | 1080p | 1440p | 4K |
|---|---|---|---|
| Total, SSAO on | 3.94 [3.60-4.02] -> 3.27 [2.96-3.28] (-0.68) | 6.69 -> 5.42 (-1.27) | 13.61 -> 11.11 (-2.51) |
| Depth pre-pass | 1.41 -> 0.72 | 2.50 -> 1.21 | 5.00 -> 2.55 |
| Opaque pass | 2.06 -> 2.07 | 3.43 -> 3.49 | 6.79 -> 6.82 |
| Total, SSAO off | 2.81 -> 2.82 (noise) | | |

The two parts, each in-run against its own control (shader varyings: both arms rebuilt in-run;
priority: both on the shipped shader):

| Part | View | 1080p | 1440p | 4K |
|---|---|---|---|---|
| light() varyings | home | 3.67 -> 3.30 (-0.38) | 6.29 -> 5.50 (-0.79) | 12.80 -> 11.31 (-1.49) |
| light() varyings | close (zoom 4) | 2.80 -> 2.38 (-0.41) | 4.57 -> 3.85 (-0.72) | 9.72 -> 8.06 (-1.66) |
| light() varyings | steep face (zoom 8) | 3.55 -> 3.13 (-0.42) | 6.43 -> 5.47 (-0.97) | 12.74 -> 11.13 (-1.61) |
| light() varyings, SSAO off | all three | -0.02 to +0.05 (noise) | -0.04 to -0.05 | -0.17 to +0.01 |
| render_priority 1 | home | 3.87 -> 3.56 (-0.33; pre-pass 1.39 -> 1.09) | | |

Look (8-bit levels, 1920x1080, foliage hidden so wind does not count): the light() replica with
the detailed NORMAL still written differs from the engine's lighting by at most 1 level (mean
0.02-0.06). The committed change: home max 12, mean 0.31, 0.6 % of channels over 2 levels; zoom 4
max 2, mean 0.08; steep face max 25, mean 0.40-0.48, 0.5 % over 4 (the sky fill on rock-ledge lips,
in blue). SSAO's part is nil (the same diff with SSAO off); about two thirds of the mean is the
constant ambient roughness (0.85 in that run; the full roughness in the pre-pass gives mean 0.10
home, 0.18 steep), the max is the ambient on the interpolated normal. Half-size before/after pairs
at home and the steep face show no difference to the eye. render_priority is pixel-identical (max 0).

Verification run (a blaze laid across the map center; flames, foliage and particles hidden;
`Engine.time_scale` 0 and the fire lights frozen, so the same configuration twice differs by 0 on
every view). The light() replica with the normal still written is within 1 level under the fire's
omni lights, the low sunset sun and the set night sun as under the day sun, so fire light needs no
change. Mean levels [max] of the shipped path against the old one, by AMBIENT_ROUGHNESS:

| View | 0.85 | 0.90 (shipped) | 0.95 | 1.0 |
|---|---|---|---|---|
| day, home | 0.32 [12] | 0.19 [12] | 0.30 [13] | 0.57 [13] |
| outdoor_sunset, sun 19 h, home | 0.93 [15] | 0.61 [16] | 0.74 [17] | 1.22 [17] |
| outdoor_night, sun 23 h, home | 0.40 [12] | 0.23 [13] | 0.35 [14] | 0.67 [14] |
| outdoor_night, zoom 8 on the fire | 0.53 [12] | 0.35 [10] | 0.50 [11] | 0.94 [12] |
| steep face, zoom 8 | 0.43 [25] | 0.30 [24] | 0.41 [23] | 0.65 [23] |
| eye view, MSAA 4x | 0.26 [11] | | 0.21 [13] | |

0.90 has the lowest mean everywhere; its share over 2 levels is within 1 point of 0.85's (steep
2.6 % against 1.7 %, sunset 3.6 % against 6.4 %). The eye view (MSAA 4x, the shipped eye path):
the ground draws correctly, and the pre-pass goes 1.42 -> 0.63 ms, the frame 5.14 [4.76-5.24] ->
4.33 [4.06-4.51] (-0.80; SSAO off 3.90 -> 3.91, unchanged; the transparent pass 0.80 either way).

Structure shaders: only `structure_wall.gdshader` has the pattern (NORMAL_MAP and ROUGHNESS from two
texture fetches, so they run in the pre-pass); the painterly, style and roof shaders write NORMAL in
vertex() or a constant ROUGHNESS. Left alone: two fetches on a small share of the screen.

Negative: the foliage's ORM and normal-map fetches in the normal-roughness pre-pass cost nothing
measurable (a probe variant without them: pre-pass 1.385 -> 1.377 ms, within noise); its alpha
fetch is needed for the cutout. Bent normals (BENT_NORMAL_MAP from the blended normal) widen the
ambient change (mean 0.89 at home), so they are not used.

## Ground skirt shadows (topic perfaudit, card groundskirt, 2026-11-08)

The skirt (the ring of ground round the map, `authored_ground_skirt*.gdshader`) receives no
shadows: both skirt shaders declare `shadows_disabled`. Its directional shadow filter was about
half its cost at full zoom-out; its layer blend was under a tenth.

**How.** As "Ground pre-pass" (RTX 3080, nvidia-smi idle, Vulkan Forward+, 4.7.2, perfaudit_gpu
`perf`, 6 rounds, the first discarded, median of round medians, 1080p, SSAO on, lo-fi on, shadows
High, MSAA off; 100 ft temperate_forest_summer_s1, valley, seed 1234). "Before" is the skirt
rebuilt in-run without the render mode (`gshader` `authored_ground.gdshaderinc#GROUND_LOOK`).
Noise floor: the same configuration twice 0.00-0.05 ms. Views: home; zoom 4 framed on the middle
of an edge; full zoom-out (the skirt rasterizes 83 % of the screen, 30 % at home, 5 % in the
eye view); the eye view at the map center.

| View | Before | After | Saved | Skirt cost before -> after (vs hidden) |
|---|---|---|---|---|
| home | 3.07 | 2.94 | -0.13 | 0.30 -> 0.17 |
| zoom 4 on an edge | 2.16 | 1.89 | -0.26 | 0.68 -> 0.42 |
| full zoom-out | 2.43 | 1.94 | -0.49 | 1.08 -> 0.59 |
| eye | 4.19 | 4.16 | noise | about 0 |

What the skirt's cost is, at full zoom-out in a first run (probe defines on the include, since
removed): the skirt 1.19 ms; its texture work with the normal and ORM fetches dropped -0.04 to
-0.10; no texture work at all (the layer's mean color) -0.20; every fragment discarded right after
the fade -1.18 (rasterizing the ring and the fade's noise cost 0.03); shadows off -0.58, and -0.61
with the albedo-only blend too. So a baked or simplified skirt blend buys little: the rest of the
skirt's cost is the engine's per-pixel lighting (ambient, SSAO, light loop) on a lit material. An
unshaded skirt lit by hand would be the next step, at a look risk.

Look (8-bit levels against before, foliage and particles hidden): max 0 at zoom 4, full zoom-out
and the eye view, max 2 (mean 0.000) at home: the terrain casts nothing onto the skirt. With the
foliage shown the only differences in the skirt's area are the trees' wind sway (the
same-configuration control differs as much), also under a sun lowered to 12 degrees. A shadow cast
across the map edge would stop at the edge line; none did on this map.

### Inner ring (card skirtring, 2026-11-09)

The user's board answer: keep edge shadows, so the skirt's first rings receive shadows again as a
second surface and the rest stays shadowless. `TerrainMeshBuilder.SKIRT_SHADOW_RINGS` = 3 ring
steps (10.4 m on the shipped 45.6 m width, `TerrainSkirt.ring_edge_m`; 5.7 m at 2 rings, 16.1 m at
4) are the skirt mesh's second surface, drawn with `authored_ground_skirt_ring*.gdshader` (the skirt shaders
without `shadows_disabled`, `GROUND_SKIRT_RING` in the include). Surface 0 keeps the shadowless
`_skirt_material`; the ring material is a copy kept in step uniform for uniform
(`TerrainSkirt.sync_ring`, called by the terrain's syncs and the look bake; `SkirtBackdrop` lists
both materials). The channel patch of a river exit uses the ring material too. No seam: the
shader gives the sun's shadow back over the ring (`light()`: directional `ATTENUATION` mixed
toward 1 by `v_ring_fade`, a smoothstep of the distance to the map rectangle from 0.3 to 1.0 of
`skirt_shadow_m`, the ring's outer edge), so the shadow thins to nothing exactly where the
shadowless surface begins. Perf budget counters: `skirt_shadowed` (outer shaders with reception, 0),
`skirt_ring_unshadowed` (ring shaders without it, 0), `skirt_ring_m` (ring width, at most 10.5).

**Cost.** As "Ground skirt shadows" above (RTX 3080, idle, `perfaudit_gpu` `perf`, 6 rounds, the
first discarded, 1080p, SSAO and lo-fi on, shadows High, `--gpu-profile`; in-run variants `ring`,
`ring2` (the noise floor), `none` (the shadowless skirt of card groundskirt, knob `skirt: none`),
`full` (the pre-audit skirt, knob `skirt: full`), `noskirt`). GPU ms, median of round medians,
three runs at 4, 3 and 2 rings (the 4-ring run's tables were overwritten; its numbers are from
the run log); noise floor `ring` vs `ring2` 0.00-0.04:

| View | none | ring 2 | ring 3 | ring 4 | full |
|---|---|---|---|---|---|
| home | 2.85 to 2.90 | 3.02 (+0.14) | 3.01 (+0.12) | 3.03 (+0.18) | 3.03 to 3.07 |
| zoom 4 on an edge | 1.97 to 1.98 | 2.26 (+0.29) | 2.28 (+0.31) | 2.28 (+0.30) | 2.27 to 2.28 |
| full zoom-out | 2.03 to 2.06 | 2.21 (+0.16) | 2.34 (+0.29) | 2.44 (+0.42) | 2.57 to 2.62 |
| eye | 4.23 to 4.30 | within 0.03 | within 0.03 | within 0.03 | within 0.03 |

So in the close views the ring costs as much as the whole shadow filter did (the ring covers what
the camera sees of the skirt: ring 2 already equals `full` at the edge), and the ring gives back
most of what card groundskirt saved at home and at an edge; only at full zoom-out does its width
matter, about 0.13 ms per 5 m of ring. 3 rings keep the saving of 0.27 ms against the
old skirt at full zoom-out (4 rings: 0.13, 2 rings: 0.39) and shadows that reach about 7 m of
visible ground past the edge (the fade starts at 3.1 m).

**Look** (1080p captures, foliage and particles hidden, a sun pitched to -12 and -25 degrees
traveling across the +X edge, three 13 m tree-like casters 1.5 m inside the edge; the casters'
shadows are 61 m and 28 m long). Levels of 255, ring against `full` (the pre-audit skirt), 3 rings:
edge views at three yaws max 4 to 6, mean 0.013 to 0.021; full zoom-out at two yaws max 8, mean 0.017;
sun -25 full zoom-out max 14, mean 0.095 (the tips of the long shadows beyond 10 m, where the
skirt's fade has made them faint). `none` (card groundskirt) against `full`: max 38 to 65, 4.3 to
5.4 % of the pixels over 8 levels at an edge: the shadow of each caster stops dead at the edge
line. 1:1 crops (`docs/plans/handoffs/skirtring/r3_p12_edge4.png`, `r3_p25_far.png`: none | ring |
full, and the x16 differences): the ring continues the shadow past the edge exactly as the full
skirt, and no seam shows where the ring ends (10.4 m), including at full zoom-out where the ring's
copy of a long shadow fades into the haze a little before the full skirt's.

## Occlusion fade tiles (topic perfaudit, card occfade)

The occlusion fade (`occlusion_fade_include.gdshaderinc`) tested every token in every tree and
converted map fragment, covered or not: the tokens stream measured 1.3-1.6 ms GPU at 10 tokens and
4-5.5 ms at 32 or more (F-tokens-1), and the manager fed it only the first 32 tokens in scene order
(F-tokens-9). Now `OcclusionFadeManager` bins the tokens into 32x18 screen tiles for the camera that
draws (`OcclusionTiles`, as Forward+ bins lights): a tile lists every token whose projected fade zone
(padded 2 px) touches it, and a fragment of the camera's passes tests only its tile's tokens with the
unchanged per-token test. The zone lies in a plane at the token's view depth, so its screen rectangle
is exact for the orthographic play camera and the perspective eye alike. The tiles are rebuilt at
`RenderingServer.frame_pre_draw` when the tokens (collected at 30 Hz as before) or the camera changed,
never at physics time: tiles a frame old would clip a moving hole. A pass from another view (the sun's
shadow pass, another viewport: its `VIEW_MATRIX` translation or `PROJECTION_MATRIX[0][0]` differs from
the published `occlusion_tile_view`) keeps the plain loop over the first 32 tokens (on-screen ones
first). Everything lives in the one shared texture (layout in `OcclusionTiles`' header); the cap went
from 32 to 256 tokens (`OcclusionFadeManager.MAX_TOKENS`, a CPU bound, see below).

**How.** RTX 3080, idle before the run (P8, 4 %); the `perfaudit-tokens` harness map (new map,
`temperate_forest_summer_s1`, 100 ft, seed 1234, home pose), 1920x1080 world viewport, vsync off,
`max_fps` 0, default graphics (SSAO on, lo-fi on, shadow quality High), wind frozen, launched with
`--gpu-profile`. Tokens on the harness's 1.25 m grid round the center (pack = Beasts pack animals,
avatar = AvatarPresets figures). One run, an in-run A/B by hot-swapping the include's
`ShaderInclude.code` (and re-setting each dependent `Shader.code`): `old` (the include before the
tiles), `new` and `new2` (the tiles; two windows of one configuration = the noise floor), `new_noshadow`
(the tiles with the plain loop emptied: what the shadow pass's loop costs), `no_fade` (the manager
cleared). 6 rounds, the first discarded, order rotated each round and reversed on odd rounds; 30
frames plus 0.6 s of settle after each swap, then 60 measured frames; median of the 5 round medians
[range]. Another stream's GUT shards ran on the CPU from the 500-token pack block on.

| Tokens | old | new | new2 | new_noshadow | no_fade | old - no_fade | new - no_fade |
|---|---|---|---|---|---|---|---|
| none | 3.823 [3.536-3.958] | 3.768 | 3.765 | 3.790 | 3.767 | 0.06 | 0.00 |
| pack 10 | 5.322 [5.204-5.992] | 4.512 [4.423-4.667] | 4.480 | 4.402 | 3.918 | 1.40 | 0.59 |
| pack 32 | 9.277 [9.018-9.312] | 5.237 [5.194-5.588] | 5.238 | 4.696 | 3.950 | 5.33 | 1.29 |
| pack 100 | 9.239 [9.050-9.297] | 5.912 [5.836-6.001] | 5.959 | 5.449 | 3.976 | 5.26 | 1.94 |
| pack 100, 2560x1440 | 15.243 [15.103-15.404] | 9.807 [9.668-9.956] | | | 6.541 | 8.70 | 3.27 |
| pack 500 | 8.918 [7.837-10.650] | 8.597 [8.322-10.062] | 8.855 | 9.022 | 6.442 | 2.48 | 2.16 |
| avatar 10 | 5.299 [5.044-5.372] | 4.282 [4.267-4.388] | 4.286 | 4.145 | 3.863 | 1.44 | 0.42 |
| avatar 32 | 9.539 [9.363-9.715] | 4.869 [4.816-4.939] | 4.892 | 4.365 | 3.955 | 5.58 | 0.91 |
| avatar 100 | 9.641 [9.546-9.893] | 5.340 [5.279-5.530] | 5.460 | 4.793 | 4.002 | 5.64 | 1.34 |

Avatar 500 ran while the gate's GUT shards loaded the CPU: totals are not usable (no_fade 16.6
[9.2-18.2] above old 16.2 [13.0-23.1]); its depth pre-pass alone read old 8.86, new 4.81, no_fade 4.69 ms.

- **Where it went (per pass, old / new / no_fade).** The loop ran in the depth pre-pass, the opaque
  pass and the shadow pass. Pack 32: depth pre-pass 5.41 / 2.01 / 1.49 ms, opaque 2.34 / 2.10 / 1.84,
  directional shadows 0.58 / 0.60 / 0.12. The depth pre-pass carried most of the old cost (leaf-card
  overdraw runs the fragment shader per layer); the tiles take 3.4 ms off it at 32 tokens.
- **What is left.** The shadow pass's plain loop: 0.13 ms at 10 tokens, 0.47 ms from 32 (`new` against
  `new_noshadow`), unchanged from before. It cannot use screen tiles, and its fade is visible: at 10
  pack tokens 34,823 pixels change (up to 0.18) without it, the sunlit patch through the canopy onto a
  covered token. So it stays; a light-space grid (the sun's view axes are known) would remove it.
  The rest of `new`'s increment at 100 is partly the look fix: `new` opens holes for all 90 tokens
  collected, `old` for 32, and every hole lets the depth and opaque passes shade what is behind it.
- **Dense crowds.** At 500 pack tokens on the 1.25 m grid the zones overlap: 8,470 list entries, a
  tile lists 14.7 tokens on average and 26 at most, so the fragment still tests many tokens and the
  tiles win nothing measurable (8.60 against 8.92, ranges overlapping; frames partly CPU-bound). The
  cost follows the overlap, not the count. Measured before the 256 cap, which halves those lists.
- **CPU.** Per publish (bin, image, upload, globals), paid on each frame whose camera or tokens
  changed: pack 10 0.15 ms, pack 32 0.25, pack 100 0.63, pack 500 2.40 (a token's zone covers about 17
  tiles at home zoom; avatar figures about 6, avatar 10 0.20 ms). The collect at the 30 Hz tick,
  uncapped in this run: 0.024 ms at 10, 0.26 at 100, 1.21 at 500 (2.4 us a token; it stopped at 32
  before). The 256 cap bounds both (about 0.6 ms collect, 1.2 ms publish, inferred). Debug build.
- **Look parity** (`parity` action: frozen clock, the same camera and tokens, the world viewport read
  back): with the same 32 tokens the tile path is pixel-identical to the old loop (0 differing pixels
  at pack 10, avatar 10, pack 100 and avatar 100, `old` against `new32`; two `new` frames also 0 apart).
  The only change is the look fix: at 100 tokens the 33rd and later now open their holes too (pack 100:
  636,483 pixels differ old against new; the mask shows solid holes over the canopies in front of
  those tokens plus a low-amplitude speckle round them). Outside the zones of the tokens past 32 the
  differences stay under 0.008 (pack 100) and 0.024 (avatar 100) and none passes 0.1: screen-space
  passes (SSAO) reacting to the new holes.
- **Next.** A light-space tile grid for the sun's shadow pass (0.47 ms at 32+ tokens); a grid
  anchored to the orthographic camera's view plane in world units, so pans and zooms need no rebuild
  (only rotation and token moves); and a cached per-token collect.

## Ground-cover lighting (topic perfaudit, card foliagelight)

Ground cover (the wind category "grass" except flowers: grass cards, sprig clumps, litter) draws
on its own lean variant, `shaders/wind_foliage_ground.gdshader` and its no-AA twin
(`FOLIAGE_GROUND_LEAN` in `wind_foliage_main.gdshaderinc`; picked by `WindFoliage.is_ground_cover`
in `apply_material`, kept across the antialiasing swap by `META_GROUND`). Lambert, no specular
lobe, no ORM or normal map fetch, no backlight, and none of the canopy fades' inputs (rest
position, authored wind phase, eye light). Kept: the sun and its cast shadow, the ambient and SSAO,
the base darkening, the ground look's tuft color and the eye view's near grass. The cards'
normals all point up and they carry no ORM or normal map, so the dropped terms showed nothing.
Painted ground cover (`FoliageLight.is_painted`) keeps the painted shader: in
`_build_shader_material` painted wins over ground.

Correction (card matcopy, below): every `swap` in the tables of this section used the class key
"ground", which is a size class and also takes the flowers (size class ground) and the painted
ground cover. On the measured map that is 26 materials (8 plain ground cover, 6 painted ground
cover, 12 flowers), against the 8 the shipped change moves. So rounds 1 to 4 priced the lean light
on all 26; "D on flowers too" is the same set as D; and the shipped change saves less than the
round 4 figures below: 0.14 ms at home and 0.12 ms at zoom 20 (card matcopy's `lean_to_old`).

Measured on a filled 320 ft map (temperate forest, seed 1234, valley), RTX 3080, 1920x1080,
the player's settings (MSAA off, SSAO on, lo-fi on, shadow High), in-run A/B, 6 rounds (first
dropped), `--gpu-profile`, medians [range] of the world viewport's GPU ms, delta against ref.
Variants applied to the ground class only through the foliage probe's `swap` key
(`tools/render_jobs/probes/foliage_perf.gd`: each material copied onto the variant shader):

| Variant (round 2) | Home (ref 5.35) | Zoom 20 (ref 6.93) | Look at 1:1 |
|---|---|---|---|
| ref again (noise) | +0.015 | -0.014 | - |
| unshaded albedo only (floor) | -0.445 | -0.839 | - |
| A: Lambert, no specular, no ORM / normal map | -0.213 | -0.305 | same as current |
| B: A with `vertex_lighting` | -0.103 | -0.230 | same as current |
| C: unshaded, one tone per tuft from the sun | -0.262 | -0.446 | fails: loses every cast shadow, flat lime |
| D: A plus no canopy-fade inputs (shipped) | -0.267 | -0.521 | same as current |
| D on flowers too | -0.263 | -0.508 | - |

Round 1 split the lean light: received shadows off saved 0.007 / 0.05 ms more than A, the
ambient off 0.012 / 0.04 more, so the light itself is cheap; the saving is the ORM fetch (it feeds
the prepass's normal-roughness buffer for SSAO: A's prepass is 0.08 / 0.18 ms shorter), the
specular lobe and, for D, the varyings and vertex work the canopy fades need. Vertex lighting
(B) loses to A: its opaque pass is no cheaper than the current one at zoom 20 (2.075 vs 2.064
ms), since a 12-triangle card has as many vertices as it has lit fragments at that zoom.

The swap itself carries an offset, so the shipped number comes from a run with copies on both
sides (round 4, after merging main with the occlusion fade tiles; ref is the shipped build):

| Round 4 | Home (ref 5.06) | Zoom 20 (ref 6.63) |
|---|---|---|
| ref again (noise) | +0.019 | +0.009 |
| copies on the old shader | +0.054 | +0.178 |
| copies on the ground shader | -0.126 | -0.363 |

Read with the correction above: "copies on the ground shader" also moved the painted ground
cover and the flowers onto the lean shader, which is why they ran 0.13 / 0.36 ms faster than the
built materials; that was not a cost of the built materials (section "Material copies" below).
The 0.18 / 0.54 ms between the two rows is the lean light on all 26 materials. Raw tables and the
contact sheets (columns current, A, B, C, D; rows home, zoom 4, a sun 12 degrees up, the eye
view) are in the card's handoff folder.

The global shader uniform buffer (`rendering/limits/global_shader_variables/buffer_size`) is
262,144 slots (4 MB): every instance whose material has an instance uniform (the wind shaders'
`grow`) takes 16, so the default 65,536 overflowed between 4,000 and 4,500 such instances
("Too many instances using shader instance variables", measured with MeshInstance3D nodes in a
SubViewport, as the game draws its world), and a filled 320 ft map has 2,824 scatter nodes.
At 262,144, 16,000 instances drew with a clean log. `test_project_limits.gd` pins it.

### Material copies (topic perfaudit, card matcopy, 2026-11-08)

The lead from foliagelight (copies of the built materials drawing 0.13 / 0.36 ms faster than
the built materials on the same shader) is a probe artifact, not a cost in the game. A copy on
the material's own shader costs what the built material costs, for every class; the offset came
from the swap's class key, which moved 18 more materials than the shipped change onto the lean
shader. No game change follows; nothing is free here.

**How.** RTX 3080, nvidia-smi idle before each run (0-3 %, P8, 40-43 C), Vulkan Forward+, 4.7.2
debug, default graphics (MSAA off, so every wind material is on its no-AA shader; SSAO on, lo-fi
on, shadow High), the filled 320 ft map of foliagelight (temperate forest, seed 1234, valley),
1920x1080, the foliage probe's in-run A/B (6 rounds, first dropped, 30 settle + 90 measured
frames), world viewport GPU ms, delta against the built materials. New probe keys:
`remat` {class: mode} (`tools/render_jobs/probes/foliage_perf_remat.gd`: `copy` a new
ShaderMaterial on the material's own shader with every uniform carried over, `dup`
`duplicate()`, `lean_old` the lean ground cover back on the plain shader), and the probe now logs
what each variant redraws, per class and shader.

What a built material and its copy hold (the remat `dump` action, the first material of each
class): the same shader, the same uniforms on the material and on the RenderingServer, render
priority 0 and no next pass on both; they differ only in metadata (`wind_category`,
`foliage_painted`). No uniform of the built materials changed value over 60 frames. On this map
the classes are large (9 plain, 9 painted), medium (6 plain, 7 painted, 1 standard), small (3
painted, 15 standard: rocks keep their imported material), ground (8 lean, 6 painted) and flower
(size class ground: 4 plain, 8 painted).

| Variant (round m2) | Home (ref 4.84) | Zoom 20 (ref 6.05) |
|---|---|---|
| ref again (noise) | -0.011 | -0.026 |
| every wind material a same-shader copy | +0.003 | +0.001 |
| same-shader copies, one class: ground / flower / large / medium / small | (m1: -0.016 / +0.010 / +0.058 / -0.051 / +0.004, ref again +0.043) | +0.010 / +0.002 / +0.021 / -0.072 / -0.056 |
| foliagelight's swap, "ground" onto the lean shader (26 materials) | -0.134 | -0.311 |
| painted ground cover onto the lean shader (6) | -0.031 | -0.139 |
| flowers onto the lean shader (12) | -0.085 | -0.219 |
| the shipped lean ground cover back on the plain shader (8) | +0.140 | +0.124 |

Round m1 (home only, a separate run) had `duplicate()` of the ground class +0.031 and of every
class +0.068 against ref again +0.043: duplicates are no different either. The two parts of the
swap's offset add up to about the whole (-0.12 / -0.36 against -0.13 / -0.31). So the shipped
lean shader saves 0.14 ms at home and 0.12 ms at zoom 20, and the open saving is a look
question: the painted ground cover (0.03 / 0.14 ms) and the flowers (0.09 / 0.22 ms) on a lean
light would drop the painted light and the petals' normal maps, which a look card would have to
judge. Look: the frozen-clock pixel diff (ground_parity `freeze`) did not hold the frame still
(two frames of the built materials differ on about half the pixels, max 234 levels), so copy
against built was not proven by pixels; it is the same shader with the same uniforms. Tables and
the jobs: `docs/plans/handoffs/matcopy/`.

## Flowers in shade (topic foliagefix, 2026-11-09, look-pending)

The report "flowers don't seem to be in shadow anymore" was not an audit regression: a white
daisy's luminance under a cast shadow (a hidden slab or the trees' shadows, same camera) is the same
on a6efb6c1 (11-07), 31d08dbd (before the audit) and main to three digits (slab frame 0.971 / 0.971
/ 0.970). Flowers are on the painted shader, not the lean one. The cause is the painted light:
a shadow pulls the sun tone only `foliage_paint_shadow` (0.7) of the way to the shade floor, and the
core library authors the flowers' floors (`tt_foliage_shade`) at luminance 0.30 to 0.45 against the
shader default's 0.15 (Daisy 0.431, 0.42, 0.513; BellCluster 0.307, 0.3, 0.551), so pale petals tone-map
back to near white in shade. A floor cap alone moved a daisy's in-shade luminance from 0.85 to 0.79
of its lit value; the pull is the larger lever.

`FoliageLight.FLOWER_SHADE_STRENGTH` (0.65, the one number to change) drives both for painted
flowers only (`WindFoliage._cap_flower_shade`, at build): the floor's luminance eases to
`SHADE_DEFAULT`'s keeping its hue with the saturation pushed (`FLOWER_SHADE_SATURATION` 1.8, so a
shaded bluebell stays a cool deep blue), and the cast-shadow pull rises from 0.7 to 1.0. Painted
grass, trees and the lit side of a flower are untouched, and it is a uniform write at build: the home
GPU A/B (6 rounds) read 3.907 capped against 3.986 authored (ref again 3.964, noise).

Daisy pixels that stand in a shadow (the ground around them dark), luminance in shade over lit, by
strength (0 authored, 0.35, 0.65, 1.0): close view 0.85, 0.79, 0.72, 0.60; home view 0.86, 0.79,
0.72, 0.60; slab frame 0.84, 0.77, 0.69, 0.56. Share of them below 0.75: 0, 12-29, 75-92, 78-90 %.
0.65 reads clearly shaded and keeps a cool lilac; at 1.0 the petals dull to a gray-lilac.

## Painted forest cost (card painter-perf-forest, 2026-11-14)

Pinned procedure (1920x1080 windowed, vsync off after each level load, GPU median of 3 s, states
switched by uniforms in one run and interleaved, the first sample after vsync_off dropped). Forest:
temperate forest seed 1234 with two houses, tokens view = size 8 at elevation 20, sun 20 summer.
Logs and tables: `D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final11/notes.md`.

Cost by part (Painted full minus the part switched off, ms; m1, before the card's changes):

| part | forest tokens | forest home | taiga home |
|---|---|---|---|
| strokes | 2.24 | 0.76 | 1.19 |
| block-in (masses, limbs) | 0.73 | 1.25 | 1.79 |
| block-in shadow cast | 0.40 | 0.62 | 0.63 |
| token window | 0.36 | 0.17 | 0.27 |
| bushes, plants | 0.18 | 0.22 | 0.02 |
| Painted full, Classic | 4.60, 3.05 | 3.79, 3.74 | 4.53, 2.57 |

Painted is vertex-bound: stroke_scale 0.5 (a quarter of the area) costs the same, half the pixels
saves 0.17-0.47 ms against Classic's 0.77-0.91. Camera-pass primitives at tokens: 1.39 M Painted, 0.22 M
Classic; 21 of 58 cells drawn for 14 trees in view (the engine culls a cell whole).

After (m6, e0b14831 = "old"; committed = back10 -0.5 and the token pre-test, view cull off):

| view | committed | old | Classic | committed - Classic |
|---|---|---|---|---|
| forest tokens summer | 4.47 | 4.75 | 3.07 | +1.40 |
| forest tokens winter | 3.28 (cull on at 2.5 m) | 3.45 | 3.06 | +0.22 (cull off: not measured) |
| forest home summer | 3.82 (cull on at 2.5 m) | 3.85 | 3.70 | +0.12 |
| forest home winter | 2.96 | 2.97 | 3.69 | -0.73 |
| taiga home summer (m4) | 4.52 (cull on at 1.5 m) | 4.65 | 2.56 | +1.96 |

The target (+0.3 ms at forest tokens and home in summer, no worse than Classic in winter) is met
only at the home views. The per-tree view cull (`tree_view_box`) was worth 0.6 ms at tokens with a
1.5 m margin but dropped a crown edge's strokes there, and still did at 2.5 m (worth 0.15 ms), so
it shipped off; the "dropped" strokes were the painted trees' own sway, not the cull (see "Painted
perf round" below, where it ships on). The cheapest look, stroke level 2
hidden at tokens (lod1), costs 2.64 ms (-0.45 against Classic) but thins every crown: coarser,
sparser strokes, the block-in showing through at the edges. Next: find the cull's fault (view_cull
2 draws only the culled trees), then the block-in and its shadow pass at the home views.

## Painted perf round (cards painter-perf-cull, -shadow, -strokes, -cpu, 2026-11-14)

Same pinned procedure and levels as "Painted forest cost" (1920x1080, vsync off after each level
load, GPU median of 2.5 to 3 s, states interleaved in one run, the first sample after vsync_off
dropped); village is 12 houses, home view summer. Frames, jobs and logs: `compare/painter_final12_*`
under `D:/dev/tabletop/docs/research/2026-11-09-prototypes/`.

Painted minus Classic at main (the strokes card's final run on the merged tree, cull on; each Painted
cell is the median of its samples, Classic is that run's in-run anchor; ms):

| view | Painted | Classic | Painted - Classic | before the round |
|---|---|---|---|---|
| forest tokens summer | 3.40 | 2.90 | +0.50 | +1.40 |
| forest tokens winter | 2.74 | 2.90 | -0.16 | +0.22 |
| forest home summer | 3.30 | 3.43 | -0.13 | +0.12 |
| taiga home summer | 3.84 | 2.56 | +1.28 | +1.96 |
| village home summer | 3.08 | 3.22 | -0.14 | -0.10 (3 houses) |

"Before" is the committed row of "Painted forest cost" (the village one from painter-perf-cpu's
3-house run). The remaining excess is the tokens summer view (+0.5) and the taiga (+1.3, all conifers:
the block-in's shadow cast and the strokes' own placement).

What each card moved (Painted ms, same run, on versus off or old versus new):

| card | change | tokens summer | tokens winter | forest home | taiga home | village |
|---|---|---|---|---|---|---|
| cull | per-tree view cull on (`view_cull` 1) | -0.78 | -0.40 | -0.11 summer, -0.05 winter | -0.16 | -0.10 |
| shadow | mass spheres 8x5 -> 6x3 (80 -> 36 triangles) | -0.13 | -0.06 | -0.28 summer, -0.10 winter | -0.38 | -0.22 |
| strokes | dropped marks build nothing, one triangle a stroke | -0.11 | -0.16 | -0.10 | -0.19 | -0.12 |

The cull is on with `view_margin` 1.0 m plus 8 px of the stroke's pixel size past the masses' own
box (`tree_tex` texels 5 and 6; the margin sweep at tokens summer cost about 0.4 ms a meter). Its
margin is not a proven bound on stroke reach; it rests on cull-on equal to cull-off at 0.5 m in five
forest views and the village. `view_cull` 2 draws only the culled trees (a diagnostic).
The shadow card's 6x3 spheres (`PainterTreePack.ELL_SEGS` x `ELL_RINGS`, inflated by `ELL_FIT` 1.146
on x and z to keep the volume) cut both passes: the block-in's cost follows its triangles and
overdraw, not its vertex ALU. Silhouette edges change a little (largest at tokens_45, about three
times the noise floor of two identical frames, not visible).

Cost by part at forest tokens summer, ms over an empty floor, measured by exit points that return the
stroke vertex stage early (taken on the quad block, before the hoist and the triangle):

| part of the stroke vertex stage | ms |
|---|---|
| derive from the data textures | 0.70 |
| tone and color | 0.34 |
| token window | 0.28 |
| wind and placement | 0.22 |
| quad placement | 0.22 |
| keep chain (density, thinning, season) | 0.15 |
| limb and bough sizes | 0.14 |
| header | 0.11 |
| role params | 0.04 |

The derive is the big one because every vertex of a primitive repeats the whole decode. The lesson: a
vertex stage that derives per vertex pays N times for an N-vertex primitive, so use the smallest
primitive (one triangle, UV 0..2, the fragment discards outside the unit square: 3x, not 4x), and
let a dropped mark build nothing (the keep chain runs right after the role params and the rest is
skipped). Camera-pass primitives in the village fell 14 % (1,156,143 -> 996,213); the shadow pass is
unchanged (613,614, the stroke levels draw in the camera pass only).

CPU: Painted adds no per-frame CPU beyond the trees' GPU work. Script 0.24 to 0.31 ms and render CPU
0.6 to 0.86 ms in both looks; wall minus GPU is 0.49 ms in both; all of P - C is GPU (camera-pass
primitives 1.39 M against 0.22 M at tokens). Draw calls are the same within 41 (446 against 410 at
tokens, 722 against 725 at forest home); each tree cell is five multimesh nodes (two block-in, three
stroke levels), 365 more nodes than Classic at tokens (merging cells would cut nodes, not primitives).
One-offs: the zone map (`PainterSurfaces.zone_image`) is 144 -> 43 ms on a 245x245 forest level
(identical bytes) and ran on every Painted level load and ground edit; the brush masks and tuft
layouts (about 470 ms and 126 ms on the first Painted level of a session) are baked into
`painter/baked/` (`PainterBaked`), and the first Painted forest load in a fresh windowed process went
from 3.33 to 3.36 s down to 2.83 to 3.11 s (the first install's look call 1398 -> 533 ms headless).
House builds with manner records cost +27 to 45 % (procgen's recording; not attacked).

Painted warm-up (card painter-perf-warmup; `PainterWarmup` compiles the painter's surface pipelines on
worker threads). Debug build (the editor binary), forest level, 1920x1080, a fresh process per
sample; warm means Godot's shader and pipeline caches on, cold means them off (`override.cfg`);
"covered" is a frame under the loading overlay:

| measurement | before | after |
|---|---|---|
| Classic -> Painted switch, warm, worst frame | 764 to 831 ms | 161 to 206 ms |
| first Painted level load (overlay up to lift), warm | 3.22 to 3.29 s | 2.10 to 2.17 s (2.90 s without the early start) |
| first Painted level, worst covered frame, warm | 1117 to 1135 ms | 349 to 362 ms (392 without the early start) |
| winter switch after, warm | 228 to 1583 ms | 44 to 52 ms |
| Classic -> Painted switch, cold, worst frame | 1539 ms | not measured |
| first Painted level, worst covered frame, cold | 1454 ms | 1084 to 1508 ms (not fixed; fixed by painter-perf-cold, see Round 2: 237 to 251 ms) |

Cold, frames 163 to 165 of a load still hold 0.9 to 1.1 s with 57 surface pipelines compiled on the
main thread, although the warm-up built the same shader and layout pairs: the engine compiles a
mesh's pipelines for the lights, environment and framebuffer features it knows of, and the
one-triangle samples miss what a level's real instances need (the multimesh layout, pass variants).
Under the overlay that is 1.0 to 1.4 s of overlay time, not a window freeze. A run over compiled
work costs 50 to 60 ms, and an exported release build was not measured. (Round 2 below fixed this by
order, not by new draws: one full run over the level's own world before the Painted apply; no
`PipelineWarmer` was needed.)

Dead ends (each measured side by side; do not retry without new evidence):

- Strokes in the alpha pass (no depth prepass): +1.5 to +2.5 ms.
- View cull on the block-in: cost what it saved; in the sun pass it gave 0.
- Skipping the form-occlusion ray: 0.007 ms.
- Point sprites for strokes (`POINT_SIZE`, `POINT_COORD`): slower than the triangle on its own (tokens
  9.8 against 7.6), and merely declaring `POINT_SIZE` slowed the whole shader to 13 ms.
- A shadow-only caster node: splitting it costs +0.03 to 0.1; low-poly casters -0.07 to -0.16; not worth
  the nodes. Per-tree shadow cull and a 40 m shadow distance: 0 (the engine's cell cull already
  covers it). Wind early-out for dead slots: 0 (7 % of slots). `shadow_simple`: -0.06 to -0.1 but
  changes the dapple. Limb ribbons of 2 or 3 pieces and a 6 cm limb minimum radius in the sun pass:
  -0.03 to -0.14, winter look risk.
- A single cascade or unblended cascades: -0.6 to -0.8 and -0.4 to -0.5, but Classic gains the same
  and the look changes; Settings already exposes them. Nothing changed.
- `thin2` (thin level-2 foliage strokes with growth): no saving, no visible change.
- No burial test: 0.00 to -0.10, not separable from noise.

Harness: the render jobs' `wind freeze` used not to stop painted trees. It zeroed `sway_speed` and
`flutter_speed`, which only the plant materials have; the painted tree shaders read the engine's TIME
and the global wind through `wind_strength`. Two frames of one state differed along every crown edge
(209,181 pixels over 24/255, the edge moved 20 px at tokens_20), which is what painter-perf-forest read
as the cull dropping strokes. Since painter-perf-cold (67835d3b) `Steady.freeze_wind`
(`tools/render_jobs/steady.gd`, `WIND_SPEEDS`) also zeroes `wind_strength` on every material whose shader
declares it, so a job's `wind freeze` is enough: two frames of one Painted state differ over 24/255 only
in the animated tokens (about 2157 px at tokens_20, half size). The old per-material `uniform` probe
step is not needed (the driver freezes again before every capture, so a look change's new materials are
held too).

### Round 2 (cards painter-perf-derive, -taiga, -cold, -buried, then painter-perf-final, 2026-11-14)

Same pinned procedure as above. One scene per render job: the `gpu` op reads 0.000 after a second `play`
in one run (a taiga after a forest, and the reverse), so each level is measured in its own job.

What the stroke cost is. The strokes' cost sits in the VERTEX stage (a version of the shader whose
fragment stage discards everything costs the same as the full one), and it is wave-divergence bound: a
wave (32 vertices, about 10 strokes) runs the whole long path when any lane in it is alive. Killing half
the strokes AT RANDOM saved 0.01 ms; killing half in contiguous blocks saved 0.24 ms of a possible 0.4
(taiga home). So only a change that makes the dead set contiguous in the instance vertex index, or
removes whole waves, pays: early-outs, fetch scheduling, constant folding and per-vertex tone savings do
not. Lesson: dead strokes pay when they are contiguous, so make the pack put them together and let the
draw skip the run.

What shipped:

| change | where | cost (Painted ms, same-run A/B) |
|---|---|---|
| no bark slots: `PainterTreePack.BARK_STROKES` false, tied to the stroke uniform `wood19` = 1 (every bark stroke died in the shader after its derive; 40 % of a forest tree's instance vertices, 60 % of a taiga tree's) | `tree_pack.gd` | taiga home -0.28, forest tokens summer -0.24, winter -0.25, forest home -0.15, village -0.15 |
| a spruce packs no bough inside its crown: `PainterTreePack.BOUGH_R` 0.1 (a strand that starts inside the frond crown with a first radius under 10 cm, the stem apart) | `tree_pack.gd` | taiga home -0.49 summer, -0.64 winter |
| buried roots last: the roots the stroke shader's own burial test kills are listed at pack time (`PainterTreeBurial.dead_roots`, `tree_burial.gd`), their slots go last in the table, and a leaf draw runs only the live prefix (`n_live` of `n_slots`) | `tree_pack.gd`, `tree_burial.gd`, `painter_trees.gd` | taiga home -0.04, forest tokens summer -0.08, forest home and village -0.03 |

Spruce boughs and bark were invisible (the fronds hide them: the pixel diff at taiga_20 was 1281 px over
24/255 of 2.07 M); the burial move is pixel-equal (village_20 0 px over 24/255). Cell gains from the burial
move are smaller than the 9 to 13 % slot cut because a dead slot costs only its derive up to the burial
test. Winter draws the whole table (a kept clump of a bare season has no burial test), so the winter cost
does not move. The digest fixture `tests/fixtures/painter_tree_digests.json` was re-pinned for each of the
three (a changed slot table moves every texel); flipping `BARK_STROKES` back on or changing `BOUGH_R` or
`BURY_MARGIN` needs a re-pin too.

Dead ends (each measured; do not retry without new evidence):

- The stroke body's `lam` early-out, tone computed only at the provoking vertex, the token window only
  at the provoking vertex, constant-folded shader variants and a one-round prefetch of the derive's fetch
  chain: -0.00 to -0.09 ms, inside noise at forest tokens, forest home and taiga home. The provoking
  vertex is NOT the first one (UV 0,0) on this GPU and driver: do not rely on a vertex index for flat
  varyings without testing (the colored-vertex trial showed the strokes red).
- Compacting by rank (rows coherent for the level, density and thin tests, the roots' per-root
  back-face and burial tests incoherent): net +0.10 ms.
- CPU-baking the burial bits before the pack-time list existed (about 0.1 to 0.7 s a tree by estimate for
  at most 0.1 ms): dropped unbuilt.
- The wider burial drop (a root inside ANY leaf clump, `BURY_MARGIN` 0.15 or 0.0 instead of -1): -0.07 and
  -0.14 ms at taiga home, but those roots DO draw in the shader today and the wind and stroke reach move them
  about 0.2 to 0.3 m, so a safe margin leaves almost nothing beyond the exact drop. It changes the look; not
  shipped (see the open items).
- Taiga cost trials: depth prepass off (8.7 ms Painted, 5.87 Classic: the prepass is essential), half the
  pixels (not fill-bound), `min_roots` 3 on foliage (look change, no gain), dropping built twigs (-0.02),
  regrow A/B variants (noise). Mass spheres 5x3, 4x3 and 4x2 gave about -0.1 at best (an open item below).

Warm-up (card painter-perf-cold, debug build, forest level, caches off, a fresh process per sample): the
title run is LITE (scripts, the default sheet and the shader compiles; no sample meshes, `lite_title`), and
the one full run is made over the level's own world, before the Painted apply. This supersedes the "cold,
not fixed" row of the table above:

| | worst covered frame (ms) | frames over 33 ms | load until the overlay lifts (ms) |
|---|---|---|---|
| before (6 runs, caches off) | 1459, 1429, 1437, 1488, 1521, 1438 | 11 to 12 | 5336 to 5550 |
| after (3 runs, caches off) | 243, 251, 237 | 16 (0 after the overlay lifts) | 4905 to 5002 |
| Classic to Painted toggle in a level, caches off | 243 (1539 before) | 11 | n/a |
| winter switch after, caches off | 56 (1466 before) | 1 | n/a |
| warm caches, first Painted level (2 runs) | 207, 213 (349 to 362 before) | 14 | 2343, 2398 (2104 to 2167 before) |

Limits: a second level in one session with the caches off recompiles (nothing is reused) and shows 1.7 s;
an exported release build and an enabled-but-empty cache were not measured. These numbers were not re-run
at main 472259bc (a cold run needs a fresh process with `override.cfg`).

Final cost table at main 472259bc (card painter-perf-final; 1920x1080, vsync off, GPU median of 2.5 s,
Painted and Classic interleaved six times in a run, each row the median of 3 samples, wind frozen by the
harness; logs and frames: `D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final15_main/`).
Painted minus Classic, ms:

| view | Painted | Classic | Painted - Classic | before the perf work |
|---|---|---|---|---|
| forest tokens summer | 3.13 | 3.10 | +0.03 | +1.40 |
| forest tokens winter | 2.56 | 3.10 | -0.54 | +0.22 |
| forest home summer | 3.20 | 3.76 | -0.55 | +0.12 |
| forest home winter | 2.63 | 3.79 | -1.16 | -0.73 |
| taiga home summer | 3.26 | 2.61 | +0.65 | +1.96 |
| taiga home winter | 2.84 | 2.63 | +0.21 | not in the first table (+0.92 at the taiga card's start) |
| village home, 3 houses, summer | 3.25 | 3.71 | -0.47 | -0.10 |
| village home, 3 houses, winter | 2.88 | 3.75 | -0.87 | -0.33 |
| village home, 12 houses, summer | 3.01 | 3.28 | -0.27 | n/a |
| village home, 12 houses, winter | 2.55 | 3.29 | -0.74 | n/a |
| village eye summer | 2.83 | 4.09 | -1.26 | -0.70 |
| village eye winter | 2.19 | 4.07 | -1.88 | -1.70 |

"Before the perf work" is the "Painted forest cost" row above (the village rows are painter-perf-cpu's
3-house run). Painted is at or below Classic in ten of twelve views; the two that trail are the taiga
(+0.65 summer, +0.21 winter) and forest tokens summer is level (+0.03; noise is about 0.05). Painted taiga
drifts up across a run (3.22, 3.26, 3.31 in one state) while Classic stays put, so read that row as
+0.62 to +0.69. Frame info (the cpu card's sampler): at forest tokens summer Painted draws 446 calls and
0.61 M camera primitives against Classic's 410 and 0.22 M (1.39 M before round 1 and 2), and 0.58 M shadow
primitives against 0.32 M; at taiga home summer 502 calls and 0.54 M against 460 and 0.34 M camera, 0.78 M
against 0.56 M shadow. The Painted shadow pass at the taiga is now the larger share of what is left.

Open items (none is a bug; each needs an owner or look decision or a card):

- Mass sphere 4x3 or 4x2 (now 6x3, `ELL_SEGS` x `ELL_RINGS`): about -0.1 ms at the taiga and forest
  views, but angular spruce masses. Owner decision; frames `compare/painter_final13_taiga/mass_mesh_sheet_full.png`.
- A coherent alive set (the compaction idea): order the roots of a clump by position (azimuth and
  latitude bands) so the view-dependent back-face test and the static burial test kill whole runs of waves,
  or a compute pass that derives the alive strokes once a frame into a compact list. It changes which
  strokes are kept, a look decision (statistically equal, not pixel-identical); one-to-two-day cards, with the
  `BURY_MARGIN` 0.0 to 0.15 drop (-0.07 to -0.14 ms at taiga home, a look change) as the cheap end of it.
- House builds with manner records cost +4 to 30 ms each in procgen (`gen/manner_fit.gd`, `inputs.manner`;
  +27 to 45 % of a build); not attacked.
- 'Invalid Task ID' (`worker_thread_pool.cpp:408`) prints once at the first play in a render job, from
  `painter_warmup.gd`'s `_work` in the engine's own `mesh_create_from_surfaces` off the main thread. It is
  engine-internal, the renders are fine; if it ever matters, build the warm-up meshes on the main thread.
- An eye-level near-crown render: a crown's block-in about 4 m from the eye (forest eye at (3, -2), yaw
  45) reads as one flat dark mass. A look card (the same flat dark masses show at the upper left of
  tokens_20 and tokens_45 in the verdict frames).

### Painted token fade (card painter-look-fade, 2026-11-15, look-pending)

The owner disliked the token window's artifacts (a floating trunk with a limb tail, detached stubs,
a ragged rim) and asked for partial fading of blocking geometry and its cost against the window.
Three mechanisms were built and measured against main's window (pinned procedure above: 1920x1080,
vsync off, in-run Classic anchor, interleaved P0/C, GPU 2.5 s median, 3 samples, one scene per job;
cell = Painted minus Classic, GPU ms):

| view | main (window) | A fragment dither | B vertex thin + fragment | C (final) |
|------|---------------|-------------------|--------------------------|-----------|
| forest tokens summer | +0.30 | +0.59 | +0.29 | +0.07 |
| forest tokens winter | -0.42 | -0.38 | -0.41 | -0.49 |
| forest home summer | -0.44 | -0.28 | -0.41 | -0.57 |
| taiga home summer | +0.67 | not run | not run | +0.60 |
| village home summer | -0.29 | not run | not run | -0.31 |

A, B and the first C row are the exploration build (thinning test run on every stroke, whether live or
not); the final C column runs the test only for strokes that survive the other kills (back-face,
burial, view cull, canopy), which is where the saving came from. The main and final columns are
separate runs each with its own Classic anchor, so their difference carries the run-to-run noise
(about 0.05 ms). Answer to "is partial fading more or less costly than the window": mechanism A (a
per-fragment tile loop on stroke fragments, the plants' way) is dearer, +0.17 to +0.29 ms over the
window at forest tokens summer, because stroke cost is vertex-stage and wave-divergence bound and a
loop in the fragment stage over every dab's overdraw is not free; B costs the window; C, which
shrinks strokes in the vertex stage, is 0.23 ms cheaper than the window at forest tokens summer
(within budget: the card allowed +0.10), and level or cheaper everywhere else.

Dead ends: A (fragment fade of everything, `discard` by a dither) costs most and its dither reads as
halftone over a token; B with a hash-only key left dark clots of shaded dabs over the token (C keys
on light so shaded dabs go first, and its masses clear to 1.0 in a 0.8-radius core). Frames and notes:
`D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final18_fade/` (`Notes.md`).

#### Thin wood taper (card painter-look-fade2, 2026-11-15, look-pending)

Round 1 left twigs whole, so a birch crown between the camera and a token scribbled dark and straw
twigs across it. The block-in's vertex stage now narrows a ribbon under 0.05 m of half width by the
token thinning at its own point (docs/systems/painter.md "THIN WOOD"). Same procedure as above
(1920x1080, vsync off, in-run Classic, interleaved P/C, GPU 2.5 s median, 3 samples), main (370231c8)
and the taper measured back to back in one session; cell = Painted minus Classic, GPU ms:

| view | main 370231c8 | thin wood taper |
|------|---------------|-----------------|
| forest tokens summer | +0.055 | +0.052 |
| forest tokens winter | -0.511 | -0.527 |
| forest home summer | -0.528 | -0.530 |
| taiga home summer | +0.621 | +0.617 |
| village home summer | -0.283 | -0.273 |

Budget was at most +0.05 ms over main at forest tokens summer: the change is -0.003. The test runs only
for live ribbon vertices under 0.05 m wide and the tile lookup rejects a vertex far from every token
with one fetch, so it is free at these views. Raw logs: `compare/painter_final19_fade/cost_main_*` and
`cost_new_*`. (The taiga row's Painted samples drift up 3.15 to 3.24 within each run, in both runs.)

## Painted water (card painter-water, 2026-11-15, look-pending)

The painted look's water (`painter_water.gdshader`, `painter_waterfall.gdshader`) against Classic's
on the same painted ground. Pinned procedure: lane held, no other Godot, vsync off, `gpu` windows of
3 s (about 850 to 1130 samples each) of `viewport_get_measured_render_time_gpu`, the two water
shaders swapped in-run on the shared materials, interleaved Classic, Painted, Classic, Painted per
view, debug build, RTX 3080 (P0, 55 C at the start and 77 C at the end, which is a little warm: the
pairs are in-run so the drift cancels, and the two Classic windows of every view agree within 0.05
ms). One 150 m forest map with a fall, a river, a pond of 3.5 m radius, a long river along the
south edge, Eevee and Venusaur in the river (the card asked for a river map, a lake map and the
forest with a pond: one map holding all three shapes was measured, not three maps).

| View | Classic (median ms, two windows) | Painted | Difference |
|---|---|---|---|
| summer zoom 8 | 2.208, 2.254 | 2.151, 2.176 | -0.07 |
| summer zoom 20 | 2.788, 2.808 | 2.678, 2.697 | -0.11 |
| summer eye | 2.961, 2.987 | 2.857, 2.873 | -0.11 |
| winter zoom 8 | 2.181, 2.184 | 2.118, 2.110 | -0.07 |
| winter zoom 20 | 2.701, 2.694 | 2.595, 2.596 | -0.10 |

Painted water is 0.07 to 0.11 ms cheaper than Classic in every view, under the card's +0.3 ms
bound and in line with the research report's estimate (no normal-map reads, no screen texture; the
wash is alpha-blended over the ground). The Low water quality (second layer, glints and cracks
off) was not measured separately.

## Occlusion fade removed (card painter-look-ghost, 2026-11-15, look-pending)

The per-token occlusion fade (`OcclusionFadeManager`, `shaders/occlusion_fade.gdshader`,
`occlusion_fade_include.gdshaderinc`, `OcclusionTiles`, the token texture and tile globals, the
Settings row and the Painted token thinning) is gone from both looks. Owner verdict 2026-11-15: the
hole it opens in the canopy is disorienting; a covered token is found and selected through the
Token ghost ("Token ghost", above). The sections about it in this file ("Occlusion fade: token data
as a shared texture", "Occlusion fade tiles", "Painted token fade") are history: they describe code
that no longer exists. The foliage shaders' dither helpers (`bayer16`, `world_px_cell`) moved to
`shaders/screen_dither_include.gdshaderinc`; `CanopyFade` (the close-zoom window, default off) was
a separate mechanism and stayed until it too was removed (next section).

## Canopy window removed (card painter-canopy-remove, 2026-11-16, look-pending)

Owner decision 2026-11-16 (review board `d_canopy`, "Remove it"): the view-center canopy window
(Settings > Canopy fade, default off, `CanopyFade.enabled`, `strength`, `shape`, the globals
`canopy_fade_center` and `canopy_fade_shape`, the per-frame ground ray, the eye view's focus window,
the `apply_canopy_fade` and `tree_fades` window branches in both looks) is gone. The brush window,
the Village tool's cut and the eye view's near fade (all separate, authoring or eye-view only) stay,
so `CanopyFade.live()` stays for them: a play view never raises one, so the painted trees' crown
masses always draw with the discard-free fast shader in play. Cost: the window was off in every
measured view, so removing it costs 0 by construction; the ground ray it cast each frame only while
on is gone. See "Canopy window cost" in `docs/research/2026-11-09-prototypes/compare/painter_final31_canopy_remove/notes.md`
for the measured numbers.

Gate: removing it had to cost nothing. Same pinned procedure (1920x1080, vsync off, in-run
interleaved A/B, GPU 2.5 s median, 3 samples per cell, a warm-up drop first; 11 to 16 avatar tokens
spread over the screen, 476 draw calls and 54 token meshes in the forest tokens view). "Fade" is the
old build with the fade on (Painted at strength 1, Classic as shipped); "ghost only" is the same
build with it off (ghost alone: what main now is). GPU ms, median of 3:

| view | Painted fade | Painted ghost only | delta | Classic fade | Classic ghost only | delta |
|------|--------------|--------------------|-------|--------------|--------------------|-------|
| forest tokens summer | 3.137 | 3.027 | -0.110 | 3.492 | 2.599 | -0.893 |
| forest home summer | 3.284 | 3.161 | -0.123 | 4.205 | 3.138 | -1.067 |
| taiga home summer | 3.306 | 3.182 | -0.124 | 2.913 | 2.286 | -0.627 |
| village (walls) 16 tokens | 3.237 | 3.154 | -0.083 | 4.035 | 3.382 | -0.653 |

Ghost only is cheaper everywhere: Painted by 0.08 to 0.12 ms, Classic by 0.63 to 1.07 ms (Classic paid
the fade on every foliage and map fragment). Beside the GPU: the per-frame token collect, tile bin and
texture upload on the CPU (the `fade_token_cap` row of the perf budget counters and the
`perf/occlusion_fade_ms` monitor went with it; the log column `perf_occlusion_fade_ms` is gone, so
older CSVs have one more column). Raw logs: `D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final20_ghost/cost_all/log.txt`.

## Token ghost outline and pins at every pitch (card painter-look-ghost2, 2026-11-15, look-pending)

The ghost is one line round the outer silhouette of the covered part (owner: no fill, no part
edges, no translucent model). Candidates for the union of a token's many meshes: a per-mesh normal
rim or inverted hull draws a line wherever one part lies over another (tried: a scribble of fold
and petal contours on Venusaur); stencil is not available (spatial shaders here reject
`stencil_write` and `stencil_read`: only BaseMaterial3D has stencil properties, and it cannot read
the depth buffer for the covered test); a mask SubViewport with a screen-space edge pass would
work but needs a second camera, duplicate instances and a full-screen draw (not built). Built: a
depth mask. Every mesh keeps its overlay (the line pass) and gains the shared mask material as its
`next_pass` (`shaders/token_ghost_mark.gdshader`, priority 7, writes the nearest depth, alpha 0);
the line pass (priority 8) pushes its vertices out along their normals by the line width in screen
pixels, writes a depth just short of the nearest, and so fails the depth test on every pixel the
mask marked: only the ring outside the union of the meshes survives. The covered test, the
self-occlusion bounds and the budget are unchanged. Cost: TWO draw calls per mesh of a dressed
token instead of one (about 36 for an avatar; at the cap of 16 dressed avatars about 576 extra
draw calls against about 288 before); the vertex work doubles with them, the fragment work is smaller than
before (a thin ring instead of a filled silhouette).

Measured (2026-11-15, lane, in-run interleaved A/B, vsync off, 1920x1080 window, painted look,
forest level, 18 tokens so the 16-token cap is hit, pitch 25, 3 rounds, each state 1.5 s settle
plus 2.5 s measured, order new/old/off/new-top-down/off-top-down; median of the 3 round medians,
rounds agree within 0.03 ms; raw: `compare/painter_final24_ghost2/cost/log.txt`, job copy in
`.../jobs/cost.json`). Old = the pre-card ghost shader, one draw per mesh; off = no ghost.

| State | Framed (zoom 8) GPU ms | draw calls | Home GPU ms | draw calls |
|---|---|---|---|---|
| Ghost off, pins Always | 2.875 | 394 | 3.033 | 626 |
| Ghost off, pins Top-down only | 2.873 | 393 | 3.031 | 625 |
| Old ghost, pins Always | 2.945 | 465 | 3.066 | 695 |
| New ghost, pins Always | 2.942 | 535 | 3.079 | 764 |
| New ghost, pins Top-down only | 2.934 | 534 | 3.079 | 763 |

The new ghost costs -0.003 ms (framed) and +0.013 ms (home) over the old one, and +0.07 / +0.05
ms over no ghost, for +70 draw calls over the old ghost (141 over none; 54 token meshes on screen,
the dressed ones at most 16 tokens). The two-pass doubling of draws is real but small in
GPU time here because the ring is thin and the meshes are few triangles. Pins Always against
Top-down only: no GPU difference (0.002 ms off, 0.008 ms with the ghost, both inside the noise)
and one draw call. The pins' per-frame CPU (all tokens read and sorted) was not timed
separately: the frame is GPU bound at these numbers and 18 tokens is a small loop, but no
CPU millisecond figure exists for it, nor for a 100-token map.

The mask leaves the nearest depth under a token's pixels for the transparent passes drawn after
it: checked with alpacas wading a river (the water draws over their submerged bodies as before);
a rapid is the tallest step the test map had, no waterfall was checked.

The line: the whole ring the push-out leaves is the line (an earlier version cut it with a
distance estimate and came out dashed and half as wide). The default style, DOUBLE, is 1.5 px
dark of the token's hue outside and 2.7 px light inside (of a 1080-line view, scaled by the
viewport's height; 1.35 times wider while selected, gold); OUTLINE is one 3.2 px line.

Pins at every pitch: the pin was already one MultiMesh draw call; showing it at low pitch changes
no draw count. The portrait atlas is now made on the first frame instead of at the first steep
view, and each pin is read and sorted every frame as before (a CPU cost per token, unmeasured).
Frames: `compare/painter_final24_ghost2/` (`notes.md`; `r6` the final constants).

## Painted vs Classic after the 2026-11-15 night merges (card painter-perf-recheck, 2026-11-16)

Painted minus Classic on main `91d67bc2` (painted water, grounding contact AO, coverage grounds, painted
fire, ghost single outline with always-on pins, the HUD and settings work). Pinned procedure:
1920x1080 window, vsync off, one scene per render job, in-run interleaved Painted/Classic (P C P C P C),
GPU 2.5 s median per window after a warm-up drop, debug build, RTX 3080, the lane held. Cell = median of
the three Painted windows minus median of the three Classic windows, GPU ms, Painted look (sun elevation
in degrees where it is not 20); "pairs" = the range of the three P_i minus the C that follows it.
Raw logs and jobs: `D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final23_perf/`
(`notes.md`, one folder per job). The forest, taiga and village levels were built once at 472259bc
(`_painter-perf-buried_*`); the river level is the ghost2 card's `_painter-look-ghost_g2_water` (two rivers,
alpacas wading), the savanna and badlands levels are the coverage card's, the fire level a 200 m forest
with three flames strokes and one blaze stroke, in play.

| Cell | Painted | Classic | Painted minus Classic | pairs |
|------|---------|---------|-----------------------|-------|
| forest tokens summer (zoom 8, 5 tokens) | 2.942 | 2.445 | +0.50 | +0.49 .. +0.50 |
| forest tokens summer, 21 tokens (ghost cap of 16 hit) | 3.094 | 2.599 | +0.49 | +0.48 .. +0.50 |
| forest eye (pitch 6) summer | 2.571 | 2.744 | -0.17 | -0.18 .. -0.16 |
| taiga home summer | 3.111 | 2.201 | +0.91 | +0.85 .. +0.94 |
| village home winter, sun 12 degrees (12 houses) | 2.260 | 3.437 | -1.18 | -1.20 .. -1.16 |
| village home summer, sun 20 | 2.666 | 3.441 | -0.78 | -0.79 .. -0.77 |
| river zoom 8 summer | 3.583 | 2.854 | +0.73 | +0.66 .. +0.74 |
| river zoom 20 summer | 3.860 | 3.707 | +0.15 | +0.15 .. +0.16 |
| river eye summer | 3.594 | 4.878 | -1.28 | -1.33 .. -1.27 |
| savanna home | 2.222 | 2.563 | -0.34 | -0.39 .. -0.34 |
| savanna zoom 8 | 1.936 | 2.082 | -0.15 | -0.15 .. -0.14 |
| badlands home | 2.190 | 2.086 | +0.10 | +0.11 .. +0.13 |
| badlands zoom 8 | 1.885 | 1.872 | +0.01 | +0.00 .. +0.01 |
| fire (live) home | 2.871 | 2.732 | +0.14 | +0.11 .. +0.14 |
| fire (live) zoom 8 | 2.660 | 2.350 | +0.31 | +0.30 .. +0.32 |

Over the 0.3 ms default criterion: forest tokens summer (+0.50, and +0.47 in a second run with a 21-token
cap), taiga home summer (+0.91; its Painted windows climb 3.05, 3.11, 3.14 within a run as before), river
zoom 8 (+0.73, +0.66 in the second run) and, on the line, fire zoom 8 (+0.31). Painted is cheaper than
Classic at every eye view, in the village (12 houses) and on the savanna, and level at badlands.

What moved forest tokens summer (same scene, same level, the card's bisect; Painted minus Classic):
472259bc +0.026, 160a36a0 +0.041 (fade still on in both looks), 8c5ff401 +0.438 (the occlusion fade
removed), 91d67bc2 +0.47 to +0.50. The step is the fade removal: Painted fell 3.098 -> 2.931 ms, Classic
fell 3.057 -> 2.493 ms (Classic paid the fade on every foliage and map fragment), so the gap widened by
Classic getting cheaper. The 0.03 to 0.06 ms after it is not bisected (wood, taiga, eyebush, roofs, water,
grounding, coverage and fire all landed in between). Bushes r2 and r3 and fade r1 and r2 did not move it
measurably (160a36a0 is inside the +0.05 bound of the old +0.026), so no bush dab constant is involved.

Contributors at the three over-bound cells, by hiding the vegetation of each look in-run (`Ps` = Painted
with the painted tree layer and every scatter node hidden, `Cs` = Classic with every scatter node hidden;
"vegetation" = trees, bushes, plants and grass; "rest" = ground, water, tokens, structures, sky, shadows):

| Cell | Painted | Classic | gap | Painted vegetation (P - Ps) | Classic vegetation (C - Cs) | vegetation delta | rest (Ps - Cs) |
|------|---------|---------|-----|-----------------------------|-----------------------------|------------------|----------------|
| forest tokens summer | 2.984 | 2.512 | +0.47 | 1.085 | 0.322 | +0.76 | -0.29 |
| taiga home summer | 3.087 | 2.177 | +0.91 | 0.939 | 0.251 | +0.69 | +0.22 |
| river zoom 8 | 3.516 | 2.852 | +0.66 | 1.294 | 0.348 | +0.95 | -0.28 |

The whole gap is vegetation: Painted foliage (stroke trees and bushes, painted plants and grass) costs
0.94 to 1.29 ms where Classic's costs 0.25 to 0.35. Everything else in the frame is 0.28 to 0.29 ms
cheaper than Classic on the forest and the river (painted water, ground, tokens) and 0.22 ms dearer in
taiga (the moss floor and its contact AO are heavier than Classic's ground). The painted tree layer alone
is 0.17 to 1.92 ms across the cells (hiding it: forest 1.18, taiga 1.07, river zoom 8 1.39, forest eye 1.50,
river eye 1.92, village 0.46, fire zoom 8 0.84, savanna 0.17); it is the biggest single cost in the
Painted frame, and the eye views are cheap against Classic only because Classic's near foliage is
dearer there still. Ghost: with 21 tokens (16 at the cap, 69 token meshes, 593 draw calls) the ghost
costs +0.040 ms (new ghost, pins Always 3.064 against ghost off 3.024); pins Top-down only 3.082
(+0.018 over Always, inside the noise). Pins at every pitch cost nothing measurable on the GPU.

Not isolated: buildings (the `_wall_layers` switch found no layers in these levels, so "Pb" changed
nothing), the water shader on its own (the 2026-11-15 water card measured it at -0.07 to -0.11 ms
against Classic) and the ground. Fire was verified live by one half-size capture (flames, ash rings and
smoke over a forest floor); its Painted-only cost over a burning Classic frame was not split further.
The Classic vegetation figure is Classic with every scatter node hidden, which also drops its grass and
plants; Painted's `Ps` hides the same scatter nodes and the stroke layer. The eye framing and the
river pose were set by hand (a forest eye at (-4.5, -6.5), the river at (-3.5, 1.5)); they match no
earlier card's pose.

## Painted vegetation cost round (card painter-perf-veg, 2026-11-16)

Goal: bring the three cells over the 0.3 ms criterion (forest tokens summer, taiga home summer, river zoom 8)
under it without a worse look. Pinned procedure as above (1920x1080, vsync off, in-run P C P C P C, GPU 2.5 s
median, the lane held, noise about 0.05). Evidence: `D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final27_perf_veg/`
(`notes.md`, one folder per job); probe `tools/render_jobs/local/painter-perf-veg/` (local, not committed).

Profile (hiding parts in-run): the whole tree layer costs 1.18 ms at forest tokens summer, 1.07 at taiga home,
1.39 at river zoom 8; at taiga the block-in (masses and limb ribbons, camera and sun passes) is about 1.02 and the
strokes about 0.42 (per-pass detail in the evidence folder). Strokes are vertex-bound and paid twice (depth
prepass and opaque). Painted without the tree layer is already under Classic. Strokes cost by vertices launched: a random kill saves nothing, only fewer
vertices or contiguous dead runs do. At zoom 8 (lod 1.79) levels 1 and 2 draw; level 2 (16 strokes a root) is
the bigger share (a child costs 0.036 ms at the forest view).

Levers, ms are Painted GPU at forest tokens summer unless noted (noise 0.05):

| Lever | ms | Look | Verdict |
|-------|----|------|---------|
| Level 2 children 16 -> 12 (size x sqrt(16/12)) | -0.12 forest, -0.17 river zoom 8 | none visible at full size (same masses, silhouettes, tones) | kept |
| Level 2 children 16 -> 8 | -0.27 forest | crown interiors read blotchier, edges coarser | rejected |
| Cells 5 m -> 2.5 m | -0.02 | none | rejected, no gain |
| `min_r10` (drop thin limbs from the block-in) 0.02 to 0.08 | -0.03 to -0.1 | limbs vanish in crowns | rejected |
| `stroke_scale` 0.8, 0.6 | about 0 | strokes smaller | rejected |
| `back10` -0.3 / 0.0 | 0 / -0.07 | silhouette risk at 0.0 | rejected |
| Limb ribbon subdivision 4 -> 3 or 2 | 0 to -0.06 (prims -4 to -12 %) | none | rejected, inside the noise |
| Sun-pass thin-limb kill (block-in `sun_min_r` 0.15 to 0.5, taiga) | 0 to -0.05 | shadow edges change | rejected |
| Masses cast no shadow (`nocast0`, taiga) | -0.14 | shadows lose the crown shape | rejected, look |

Final cells (Painted minus Classic, three interleaved pairs, ms; before from `painter-perf-recheck` and this
card's own baseline run):

| Cell | before | after |
|------|--------|-------|
| forest tokens summer | +0.42 .. +0.46 (card: +0.50) | +0.30 .. +0.34 |
| river zoom 8 summer | +0.56 .. +0.70 (card: +0.73) | +0.41 .. +0.49 |
| taiga home summer | +0.85 .. +0.91 | +0.82 .. +0.86 |

Still over: river zoom 8 and taiga home summer, and the forest sits on the line. Taiga is at the home size
(lod 1), where only level 1 draws, so the level-2 lever does not touch it; its gap is the block-in (about
1.0 ms) plus level 1 strokes (about 0.4). No look-neutral lever remained for it. The 0.3 ms criterion is a
guardrail; the remaining gap is the painted trees' crown masses, which are the look.

## Exported build and Linux check, 2026-11-16 (card painter-default-gate)

Three facts that block making the Painted look the default. Evidence and logs:
`D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final30_default_gate/` (`notes.md`, one folder per
run). Main `64e84f3f`, RTX 3080, pinned procedure (1920x1080, in-run interleaved P C x3, GPU 2.5 s median, the
lane held), levels built fresh on main (`_painter-default-gate_*`, same recipes as the recheck's) and the recheck's
river level.

### Editor build, main 64e84f3f (Painted minus Classic, GPU ms)

| Cell | Painted | Classic | P - C | pairs |
|------|---------|---------|-------|-------|
| forest tokens summer, zoom 8 | 2.593 | 2.512 | +0.08 | +0.06 .. +0.10 |
| river zoom 8 summer | 3.065 | 2.867 | +0.20 | +0.19 .. +0.22 |
| taiga home summer | 2.612 | 2.219 | +0.39 | +0.37 .. +0.43 |
| village home winter, sun 12 | 2.199 | 3.412 | -1.21 | -1.21 .. -1.20 |
| village home summer, sun 20 | 2.472 | 3.436 | -0.96 | -0.97 .. -0.96 |
| fire (live) home | 2.644 | 2.749 | -0.11 | -0.15 .. -0.10 |
| fire (live) zoom 8 | 2.287 | 2.484 | -0.20 | -0.20 .. -0.19 |
| fire event mid-burn (forest, fire at 2.0 of 4.0 s, zoom 8, one pair) | 3.326 | 5.358 | -2.03 | - |

Fire zoom 8 was +0.31 before the block-in discard-free change and is now -0.20: both the Painted frame (2.660 ->
2.287) and the Classic one (2.350 -> 2.484, a different run) moved. Only taiga home is over the 0.3 ms bar (+0.39;
the blockin card's +0.35).

### Exported release build

Built the CI way (`--export-release "Windows Desktop"`, 4.7.2 templates in `%APPDATA%/Godot/export_templates`),
with `tools/*` dropped from the preset's exclude filter (uncommitted) so `tools/render_jobs` is in the pack, plus
the gitignored probe scripts and a release `libttscatter` built in the worktree (`scons target=template_release`).
An exported exe ignores `--script`, so the harness runs through an `override.cfg` autoload (`export_runner.gd`,
from the exportbake card: `RJExport` autoload, `-- --rj-job=<json> --rj-out=<dir>`), with its own user folder
named in the same `override.cfg`. Cold folder: fresh (no pipeline cache, `settings.cfg` look=1 so the Painted
warm-up runs behind the title). The NVIDIA driver's own shader cache is global and was not cleared. The
exported exe ran at the display's refresh rate (frame pairs 13.9 / 20.8 ms: vsync stayed on, `settings.cfg`'s
`vsync=false` is not applied in the exe; the in-job `vsync_off` op handles the GPU cells).

First Painted level in a fresh export (`g_cold.json`, `record` op, CPU frame times with vsync on, so medians are
the refresh interval; the worst frame is the figure):

| Window | Frames | Worst frame | Pipelines compiled in the window |
|--------|--------|-------------|----------------------------------|
| first play of the forest (title to settled, 6 s) | 553 | 284.1 ms (two such frames: 206 and 374, 200-284 ms) | surface 0 -> 116, spec 0 -> 160 |
| 8 s settled, Painted | 480 | 24.3 ms | 0 |
| Classic to Painted switch (5 s) | 301 | 87.4 ms (frame 2) | 0 new (all warm) |
| Painted to Classic switch (4 s) | 243 | 22.2 ms | 0 |
| second level play (taiga, title to settled) | 330 | 708.6 ms (frame 30; surface 211 -> 295) | surface +84, spec +39 |

The editor figures from `docs/systems/painter.md` "Warm-up" (debug, 2026-11-14, a different machine state): first
Painted level worst covered frame 237-251 ms cold and 207-213 ms warm, toggle 243 ms. The export's first level
is 284 ms (same order; it does not beat the editor), its switch 87 ms (much smaller than the editor's 243 ms), but a
second level loaded in the same session hitches once at 708 ms with 84 more surface pipelines compiled in that
window. The window starts at the title, so it includes the load; the per-frame files
(`export_cold/*_frames.txt`) carry the counters.

#### Round 2 (main with the canopy window removed, crossing stone and edge fixes; export rebuilt)

Editor build, re-measured on the new main (same procedure, `r2_editor_*` folders; Painted minus Classic, GPU ms):

| Cell | Painted | Classic | P - C | pairs |
|------|---------|---------|-------|-------|
| forest tokens summer z8 | 2.524 | 2.432 | +0.09 | +0.08 .. +0.10 |
| river z8 | 3.077 | 2.848 | +0.23 | +0.17 .. +0.23 |
| taiga home summer | 2.565 | 2.163 | +0.40 | +0.39 .. +0.42 |
| village home winter 12 | 2.185 | 3.408 | -1.22 | -1.21 .. -1.20 |
| village home summer 20 | 2.428 | 3.437 | -1.01 | -1.01 .. -1.00 |
| fire (live) home | 2.734 | 2.746 | -0.01 | -0.03 .. +0.01 |
| fire (live) zoom 8 | 2.224 | 2.412 | -0.19 | -0.22 .. -0.17 |

Both readings of the owner's criterion: per cell, only taiga home is over the 0.3 ms bar (+0.40), and it sits on
the "up to +0.4" allowance. Whole-frame average over these seven standard views (equal weight): -0.24 ms, so
Painted is at or below Classic overall (-0.6 ms if the mid-burn fire frame, -2.0, is counted as a view).

Exported per-cell GPU table: NOT OBTAINABLE on this machine, and why. The exported exe (release and debug template,
windowed and exclusive fullscreen, vsync mode 0 from `settings.cfg`, from `override.cfg` `window/vsync/vsync_mode=0` and
from the harness's `vsync_off` op, and under a second exe name, so not an NVIDIA per-exe profile) runs at exactly 60 fps
(the display's refresh rate) in every scene, the title screen included (103 draw calls), with 17 to 21 ms of
`TIME_PROCESS` per frame, while the editor binary on the same project, look and level runs at 320 to 418 fps with
2.8 ms (`r2_export_diag*`, `r2_editor_diag`, `jobs/diag.gd`: the editor reports vsync 1 until `vsync_off` and then
uncapped; the exe stays at 60 either way). With the GPU at about 4 ms of a 16.7 ms frame it downclocks, and the GPU
medians scatter by +-0.3 ms and more (taiga Classic 5.09, 5.01, 3.21 in one run), so no Painted-minus-Classic figure
from the exe is meaningful. The cause was not found (not vsync, `Engine.max_fps` 0, not focus, not the display mode);
it is a harness blocker for exported GPU numbers, and it also means the exe never ran uncapped, so whether the
shipped game itself is capped to the refresh rate with vsync disabled in Settings is a question for the owner (the
exe reported mode 0 and presented at 60 Hz). Cause found 2026-11-19: the executable's NAME, a driver setting on this
machine, not the game; see "Exported build timing" below.

#### The second-level hitch and the editor segfault (round 2)

Per-frame logging in the exe (`jobs/frames.gd`: frame time, pipeline counters, PainterWarmup phase, whether the
loader's overlay is up; `r2_export_hitch0..2`, three cold runs, fresh user folder, vsync on):
- The warm-up has always finished (phase ALL_DONE) before the first play. Pipelines still compile at each level: the
  surface counter grows by 151 (forest, first), 124 (taiga) and 176 (village) per level, with frames of 100 to 220 ms
  while the overlay is up (the cover hides them).
- `hitch1` (the first completed run): after the cover lifted, one frame of 1236 ms (forest, 1.3 s after the
  reveal) and one of 763 ms (taiga, 0.8 s after), each with only +2 surface and +1 specialization pipelines, a tree-cell
  count unchanged: not the painted trees' install, and a stall far larger than the compile counters explain, so
  most likely the driver compiling a shader the engine had never asked it for before. `hitch2` (a fresh folder again,
  the NVIDIA driver cache now warm) had no frame above 207 ms, all of them under the cover. So the 700 ms hitch is not
  reproducible on demand here: it needs a cold driver cache, which was not cleared (not ours to delete).
- No code change was made: the warm-up compiles one triangle per shader and vertex layout, not a MultiMesh draw, and
  that is the likely hole (each new level adds 124 to 176 pipelines), but a fix that draws every level's real
  instances before the reveal is not small; the least invasive candidate is to hold the cover a few more frames after the
  Painted apply so the first draws' compiles happen under it. Not implemented, not measured.
- The editor segfaults (exit 139) on the first run of a freshly built level and a crash of one cold exported run (exit
  0xC0000005) are the same family: the Windows event log for the exe names the faulting module `nvgpucomp64.dll`
  (the NVIDIA driver's shader compiler, 32.0.16.2124), offset 0x1745ac. Repro: a fresh user folder, first play of a
  Painted level in a new process (1 of 4 cold exported runs; 2 of about 8 first runs in the editor); intermittent. It
  looks like an NVIDIA driver crash under concurrent pipeline compiles (the warm-up's six threads against the
  engine's own), not a script fault.

### Linux (WSL2 Ubuntu 24.04, Godot 4.7.2 Linux editor binary, Mesa llvmpipe Vulkan 1.4, Forward+)

No GPU path in WSL (`/dev/dxg` exists but there is no dzn or NVIDIA Vulkan ICD; only lavapipe), so this is software
Vulkan: correctness, not speed (the first Painted level took 126 s of warm-up and a worst frame of 85 s).
Project copied to the WSL disk, `--headless --import` (2 min; the expected font/theme errors on the first pass),
a clean second pass, then the render-job harness windowed on WSLg with the Painted taiga level, the first-launch
graphics warm-up forced (`--warm-graphics`) and the Look setting Painted (so `PainterWarmup` ran behind the title).
Result: the Painted taiga frame draws (pines, birches, boulders, a log, soft cast shadows; the look reads as it
does on Windows), `GraphicsWarmup` finished (46 samples built, 0 skipped), and the log has no `SHADER ERROR`, no
script error and no pipeline error: the only `ERROR` lines are ALSA's "no sound card". Not proved: speed or
hitching on a real Linux GPU, the water, fire-burn and building shaders at draw time (the taiga level has none of
them; `PainterWarmup` compiles them in its groups and printed no error), Linux native scatter (no `.so` built, the
GDScript generator ran). macOS cannot be checked here.

## Exported build timing (card export-60fps-probe, 2026-11-19)

The exported exe's exact 60 fps (above) is pinned by the executable's NAME: a driver setting on this machine, not
the game, the engine, the template or any project or export setting. The same exported binary runs uncapped when it
is named like the editor binary.

A stock Godot 4.7.2 export of an empty scratch project (a camera, a box, a sun; the Windows preset's options, built
outside the suite) reproduces it: one process per run steps through vsync modes, `Engine.max_fps` and window modes
(2.5 s each, windowed 1152x648 unless named), RTX 3080, lane held.

| Exe (empty project) | Template, API | vsync off, windowed | Other phases |
|---------------------|---------------|---------------------|--------------|
| editor binary, `Godot_v4.7.2-stable_win64.exe` | editor, Vulkan | 2621 fps | mailbox 2650, `max_fps` 1000 -> 1000, borderless and exclusive fullscreen 2100 |
| `Empty60.exe` | release, Vulkan | 59 | 59 with mailbox, adaptive, `max_fps` 0 or 1000, borderless and exclusive fullscreen, either monitor; `max_fps` 30 -> 30 |
| `Empty60.exe` | debug, Vulkan | 59 | 59 in every phase |
| `Empty60.exe --rendering-driver d3d12` | release, D3D12 | 59 | 59 fullscreen; mailbox 118 |
| the same release exe as `Godot_v4.7.2-stable_win64.exe` | release, Vulkan | 2656, 2727 | mailbox 2745; vsync on 59 |
| as `godot.exe` | release, Vulkan | 2722 | borderless fullscreen on the 144 Hz monitor 2121; vsync on there 59 |
| as `TTSim.exe` (the shipped name) | release, Vulkan | 59 (one 980 ms frame) | |
| as `Godot_v4.6.1-stable_win64.exe` | release, Vulkan | 59 | |

- Only an application profile keys on an exe's name, so this is the NVIDIA driver's program profiles: no RTSS or other
  limiter runs, and Windows' per-app graphics settings key on the full path (the uncapped copies sat in a scratch
  folder). The match is exact (`Godot_v4.6.1-stable_win64.exe` is capped). Which setting was not read (the profile
  database needs NVIDIA Profile Inspector; the card did not touch the driver). Likely the Global profile forces Vertical
  sync or a 60 Max Frame Rate and `godot.exe` and `Godot_v4.7.2-stable_win64.exe` have Program Settings entries that do
  not. Owner check: NVIDIA Control Panel > Manage 3D settings, Global and Program Settings.
- The capped frames are vsync frames: they alternate 13.8 and 20.9 ms (median 13.9, mean 16.95), exactly as vsync-on
  frames do, and vsync on gives 59 fps here on every screen and mode, the 143.91 Hz portrait monitor in borderless
  fullscreen included (the primary, 2560x1440, reports 59.95 Hz). Forced vsync and a 60 limiter cannot be told apart
  on this machine. `TIME_PROCESS` holds the wait (21 ms): Godot's process time includes `RenderingServer.draw`.
- For players: a machine without that driver setting should run the exported game uncapped with vsync off in Settings
  (not checked on another machine). The cold-cache first-frame question (owner, 2026-11-18) is unaffected.

The lever on a tt-sim export (main 55a81284, debug template since the worktree had only the debug `libttscatter`; one
process per row, the same job, lane held, 1920x1080 window, `aspect="keep"`): a new map (boreal_taiga_summer_s1,
200 ft, seed 1234, `place_seed` 1234), Home, wind frozen, UI hidden, the default look (Painted, fresh user folder), no
tokens, then the job's `vsync_off` and three 2.5 s `gpu` medians. Not the gate tables' cell (no token lineup, default
sun): compare within this table only.

| Run | fps, vsync off | World viewport GPU ms (three medians) | Frames per 2.5 s |
|-----|----------------|----------------------------------------|------------------|
| export as `TTSim.exe` | 59 | 5.537 / 5.508 / 5.500 | 149 |
| the same export as `godot.exe` | 359-370 | 2.275 / 2.299 / 2.335 | 922 / 909 / 897 |
| editor binary, render job in the worktree | 340-368 | 2.293 / 2.374 / 2.434 | 912 / 885 / 861 |

The frame is the same in all three (1015 draw calls, 1,143,605 primitives). Capped at 59 the GPU clocks down and
the same frame reads 5.5 ms, so every exported GPU figure taken under a capped name (the 2026-11-16 tables) measured
the downclocked GPU. Uncapped, the exported frame matches the editor's within the run-to-run drift.

How to time an exported build on this machine:

1. Export to a scratch folder, never over a release folder: `godot --headless --path <worktree> --export-release
   "Windows Desktop" <scratch>/TTSim/TTSim.exe` (a release export needs the release `libttscatter` built in the
   worktree, `scons target=template_release`; `--export-debug` uses the debug one), with `tools/*` dropped from the
   preset's exclude filter (uncommitted) so the render-job driver and the probes are in the pack.
2. Copy the folder's files with the exe and its console wrapper renamed `godot.exe` and `godot.console.exe` (the DLLs
   stay beside them).
3. Beside the exe, an `override.cfg` with the runner autoload and the pinned display: `[autoload]`
   `RJExport="*res://tools/render_jobs/local/<topic>/export_runner.gd"` (a copy of
   `D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final30_default_gate/jobs/export_runner.gd`),
   and the `[display]` block from "How to measure without fooling yourself".
4. Take the lane and run `<scratch>/godot/godot.console.exe -- --rj-job=<absolute job path> --rj-out=<absolute
   dir>`. The job's `vsync_off` op works as in the editor. Log the fps (a `diag` call) before trusting a GPU number:
   59 means the name is capped. The exe uses the project's user folder, the worktree's own when its `project.godot`
   names one.

## Shadow quality tiers (topic shadowtier, 2026-11-08)

What each Shadow quality tier (`directional_soft_shadow_filter_set_quality`) costs, and a "blur"
candidate, in GPU milliseconds of the world viewport. Measured to pick the default for a player with
no saved choice (now High, `SettingsMenu.DEFAULT_SHADOW_QUALITY`; it was Ultra) after the player's
screenshot at Low showed the soft-shadow tap hatch (`docs/lighting-and-environment.md`).

**How.** RTX 3080 idle before the runs (0 %, P8, 40 C), Vulkan Forward+, the render-job harness in a
real 1920x1080 window (world viewport 1920x1080 logged in every run), vsync off and `max_fps` 0 at
runtime, the player's graphics settings (SSAO on, MSAA off, lo-fi on, 8M foliage budget). Map: a new
map, `temperate_forest_summer_s1`, 100 ft, seed 1234, valley. Two poses: home (zoom 13.85) and zoom 4
centered on the computed crown shadow of an 11.7 m tree. An in-run A/B per pose: 6 rounds (the first
discarded), each round the reference (Low), the ten configurations (order rotated each round,
reversed on odd rounds) and the reference again; 30 settle plus 90 measured frames per
configuration. Each number is the median of the 5 round medians, with their range. Drift
(reference end over start) 0.97-1.08 per round. Two runs: run 1 with the engine's per-pass
timestamps on, run 2 without (they agree within 0.03-0.12 ms, so the timestamps cost nothing
measurable). The table gives run 2's totals and run 1's opaque pass.

| Configuration | Home GPU ms | Home opaque pass | Tree GPU ms | Tree opaque pass |
|---|---|---|---|---|
| Sun shadows off | 2.870 [2.863-2.903] | 1.152 | 2.819 [2.800-2.878] | 1.194 |
| Hard | 2.988 [2.978-3.014] | 1.171 | 2.874 [2.838-2.935] | 1.137 |
| Very Low | 2.996 [2.981-3.005] | 1.200 | 2.883 [2.863-2.958] | 1.173 |
| Low (the player's) | 3.125 [3.100-3.158] | 1.301 | 3.003 [2.988-3.073] | 1.319 |
| Medium | 3.332 [3.275-3.356] | 1.493 | 3.188 [3.122-3.282] | 1.504 |
| High (the new default) | 3.589 [3.563-3.621] | 1.783 | 3.450 [3.379-3.536] | 1.726 |
| Ultra (the old default) | 4.223 [4.179-4.291] | 2.409 | 3.978 [3.866-4.041] | 2.192 |
| Low, `shadow_blur` 3.0 | 3.131 [3.100-3.184] | 1.311 | 3.040 [2.995-3.045] | 1.324 |
| Low, angular distance 0.5 deg | 3.560 [3.498-3.610] | 1.803 | 3.453 [3.320-3.510] | 1.864 |
| High, angular distance 0.5 deg | 4.228 [4.194-4.246] | 2.448 | 4.001 [3.926-4.035] | 2.331 |

- **Where the frame goes at Low** (home, run 1, 3.13 ms): depth pre-pass 1.34 ms, opaque pass 1.30,
  glow 0.13, SSAO 0.10, tonemap 0.10, canvas 0.08, the sun's shadow map render ("Render
  Directional/SpotLight Shadows") 0.06; every other pass under 0.03. The sun's shadows in all
  (Low minus off) are 0.26 ms, 8 % of the frame; at Ultra 1.35 ms, 32 %.
- **The tier changes only the opaque pass.** The shadow map render is 0.06 ms (home) and 0.05 ms
  (tree) at every tier: the tier sets the PCF taps each shaded pixel takes, so its cost scales with
  the resolution and not with the casters. Casters in the cascades (4 PSSM splits, 4096 atlas, max
  distance 100): home 108 objects, 148,320 primitives, 108 draw calls; tree 76, 115,040, 76 (the
  visible pass: 237 objects and 81,832 primitives at home, 82 and 32,047 at the tree). A dense map
  has a much heavier shadow map pass (Sandy Clearing, "Where the frame goes": shadows off saved
  5.9 ms), but the tier's increment stays a per-pixel cost.
- **The default.** Low to High is +0.42-0.46 ms; Low to Medium +0.19-0.21; High to Ultra another
  +0.53-0.63. High is the cheapest tier that removes most of the hatch (the shadow term's dither at
  about 45 % of Low's against Medium's 60-72 % and Ultra's 32-51 %), and a 1:1 crop sheet of the tree
  pose (Low, Medium, High, Ultra) shows the rock penumbra cross-hatched at Low, a finer stipple at
  Medium and no difference between High and Ultra. Ultra costs about 1.4 times High's increment for
  no visible gain, so the default became High, about 0.55 ms under the old Ultra default.
- **The blur candidates.** `shadow_blur` 3.0 (a wider kernel, the same taps) is free (+0.01-0.04 ms)
  but does not touch the hatch (groundband found 0.5-1.0 leave it unchanged). A light angular
  distance of 0.5 deg (Godot's PCSS: a blocker search before the filter) costs as much as moving
  Low to High (+0.43-0.45 ms) and High to Ultra (+0.6-0.64 ms); not adopted.
- **At the frame cap.** The whole world viewport is 3-4 ms here and the wall frame 3.4-4.7 ms; with
  vsync at 60 Hz (16.7 ms) every tier sits at the cap on this GPU, so frame rate cannot show any of
  these differences. The ms deltas are the honest number, and they scale with the pixel count (about
  4 times at 4K) and inversely with the GPU.

**Per-pass GPU timestamps.** A plain run exposes only the viewport total
(`viewport_get_measured_render_time_gpu`): the RenderingDevice's captured timestamps hold just the
viewport's `vp_begin_<id>` and `vp_end_<id>`, no frame-profiling switch is bound to scripts, and
EngineDebugger's visual profiler is absent without a debugger. Launching Godot with the engine flag
`--gpu-profile` (before `--script`) makes the RenderingDevice capture every engine pass timestamp;
a probe then reads them each frame with `get_captured_timestamps_count`,
`get_captured_timestamp_name` and `get_captured_timestamp_gpu_time` (nanoseconds), summing the
interval to the next timestamp by name. The flag also prints a one-second GPU PROFILE to stdout. The
probe was a one-use job (not in the repo); `probes/eye_perf.gd`'s `perf` action is the committed
neighbor with the same in-run A/B loop, to which the timestamp read adds about 30 lines.

## Shadow cascades and foliage edges (topic perfaudit, card gpuoptions, 2026-11-09)

Two Settings > Graphics options for slower GPUs, each defaulting to the shipped look (the board
judges the pairs first; `ShadowCascades.DEFAULT` and `FoliageEdges.DEFAULT` are pinned in
`tests/unit/test_perf_budget.gd`). Method: RTX 3080, 1920x1080 world viewport, Godot 4.7.2 render
jobs with `--gpu-profile`, `probes/perfaudit_gpu.gd` (knobs `blend`, `cascades`, `noaa` and `a2c`
from `perfaudit_gpu_knobs.gd`), 6 rounds, first discarded, 20 + 60 frames, wind frozen, nvidia-smi
idle before each run; median of round medians against the mean of the two base readings (drift
0.97-1.05). Map: new 100 ft temperate_forest_summer_s1, valley, seed 1234; shadow tier High, SSAO
on. Home = zoom 13.85 orbit, MSAA off; eye = map center, yaw 45, MSAA 4x (shipped).

**Shadow cascades** (`ShadowCascades`, beside Shadow quality): Blended (four splits, blended: the
shipped sun), Unblended (four splits, `directional_shadow_blend_splits` off), Single
(`SHADOW_ORTHOGONAL`).

| View | Base | Unblended | Single | 2 splits | Shadows off |
|---|---|---|---|---|---|
| Home | 2.81 | -0.31 | -0.35 | -0.04 | -0.63 |
| Zoom 4 | 1.82 | -0.14 | -0.17 | | |
| Zoom 20 | 2.54 | -0.19 | -0.25 | | |
| Eye | 4.14 | -0.48 (run 1: -0.49) | -0.97 (run 1: -0.96) | -0.14 (run 1) | -1.46 (run 1) |

- Why the blend costs: with it on, the engine shades every lit pixel from two cascades, not only
  the pixels near a split. Unblended was pixel-identical (max 0 levels) at home, zoom 4, zoom 20 and
  at pitch 21.6 on this map, and at the eye within the noise floor (5.5 % of channels over 1 level
  against 5.9 % for the base taken twice; the eye's clouds move). It halves the shadow casters
  (98 to 49 at home), which is what brings back the far-tree pop as the orbit camera tilts that
  the blend was adopted to fix (docs/lighting-and-environment.md); not reproduced on this map.
- Single draws shadows (the old note that SHADOW_ORTHOGONAL drew none no longer holds) but its texels
  cover the whole shadow distance: at zoom 20 far shadows go soft and faint, at the eye the crowns
  lose their self-shadow; home 16.6 % of channels over 1 level (max 103), zoom 4 33.9 %, zoom 20 11 %.
  At the eye it also renders a cheaper shadow map (0.56 to 0.08 ms).
- Two splits instead of four buy nothing at the table (-0.04 home) and are not offered.

**Foliage edges** (`FoliageEdges`, beside Antialiasing): Smooth (shipped) or Fast. With MSAA on (an
Antialiasing setting, or the eye's 4x) the wind materials take their antialiased twins, which write
`ALPHA_ANTIALIASING_EDGE`; Godot then classes them as transparent, so the foliage draws in the depth
pre-pass and the transparent pass (0.89-1.03 ms) instead of the opaque pass (where it costs
0.40-0.48 ms more). It is drawn once for color, not twice; the transparent draw is the dearer one.
Fast keeps MSAA and puts the foliage on its plain-cutout twin.

| View | Base | Fast | Trees only plain | Cover only plain |
|---|---|---|---|---|
| Eye, MSAA 4x | 4.14 | -0.65 (run 1: -0.59) | -0.48 (run 1) | -0.07 (run 1) |
| Home, MSAA 4x | 4.28 | -0.59 (three runs: -0.58 to -0.60) | -0.44 (run 1) | -0.09 (run 1) |

- MSAA 4x itself costs 1.21 ms at home (4.28 against 3.07 with MSAA off); Fast removes half of it.
  Fast and Unblended together at the eye: -0.98.
- Look: crisper and very slightly thinner leaf edges. At the eye 12.4 % of channels over 1 level
  (noise 5.9 %); at home with MSAA 3.7 %, and a 1:1 crop of the worst place reads the same.
- No cheaper soft edge in the stock engine: `alpha_to_coverage` with the edge built-ins dropped is
  pixel-identical to the plain cutout (max 0 levels) and costs the same, since the engine sets
  alpha to 1 after the scissor unless the edge is written.

## Library transfer quote on the host (card quote-perf, 2026-12-07)

When a guest asks the host for a partial collection, `LibraryTransferChannel.decide` runs
`LibraryPartialThumbs.quote_async`, which ran `LibraryTransfer.quote` twice on the main thread (a
pass that collects the picture files, the worker encodes, then the real pass). Every pass read the
whole library folder again: the listing, every JSON text (`LibraryRegistry.read_sources`), the
parse (`LibraryReader.read`) and a file open per sent file for its size. card thumbs-timing measured
50 to 60 ms a pass on a smaller library; on core-sized text it is about 150 ms.

**How.** Headless probe (not committed), worktree `tt-sim-quote-perf`, 24 threads, no lane: core
copied to `user://_quoteperf_/qpcore` with its id changed (core itself is never sent), served as a
user library; picture cache warm; 5 runs a row, median, ms. Whole = all 293 assets, 9 biomes, 127
structures; partial = 42 assets, 2 biomes, 3 structures (a map's use); delta = 5 assets, surfaces
held. "Not scanned" is the folder read from disk, today's path for every quote before the change.

| request | one quote, before | quote_async main thread, before | one quote, after | quote_async main thread, after |
|---|---|---|---|---|
| whole | 237 | 478 | 20.8 | 38.4 |
| partial | 171 | 332 | 3.0 | 4.9 |
| delta | 152 | 302 | 1.1 | 1.4 |

Before, a pass split as: `read_sources` 60 to 66, `LibraryReader.read` 85 to 92, a size per file
0.7 (delta) to 32 (whole: 293 GLB opens), structures 13 (whole), JSON 0.1 to 7, select and the
cached pictures under 3. All of it but the pictures was the same in the second pass.

**Fix.** The registry already reads every folder at its scan (`_entry_of`): it now also keeps each
file's size and a stamp (modified times of library.json, the catalog and the biome-defs,
`LibraryScanStamp`), and `LibraryRegistry.scanned(folder)` hands the quote that read, listing and
sizes while the stamp matches (11 stats for core). A folder the registry did not scan is read
once per `memo`, which quote_async's two passes share (`LibraryTransfer.disk_reads` counts
reads; 1 per quote_async for an unscanned folder, 0 for a scanned one). The reply is unchanged:
the probe and `test_library_partial_thumbs` compare the scanned, async and disk-read replies for
a whole, a partial and a delta request. `trim_catalog` looks ids up in a dictionary (it was
quadratic). **Left:** a whole-collection request still spends about 20 ms a pass (JSON of the
trimmed catalog and library, 127 structure entries copied, picture lookups), 38 ms over the two
passes; a map's partial or a delta is under 5 ms. A first quote after a library changed on disk
without a rescan reads the folder (about 150 ms on core-sized text) once.

## Worker saves (topic perfaudit, card authsave, 2026-11-09)

Every save and the 30 s autosave serialized, deflated and wrote the whole map on the main thread
(finding F-authoring-1). Now the frame pays only the scene sync and a copy-on-write snapshot
(`MapDocumentSnapshot.capture`); `MapDocumentWriter` encodes and writes on a pool task
(`docs/systems/map_document.md`, `docs/systems/authoring.md`). No pixel changes.

**How.** Real-window render job, one process, A and B interleaved, 7 rounds: a new
`temperate_forest_summer_s1` map, seed 1234, at 320, 100 and 200 ft, one sculpt stroke, then
`perfaudit_authoring.gd` action `saves` (mode `micro`): old = `_sync_document()` + the synchronous
`MapDocumentIO.write` (what the autosave did on its frame), new = `_sync_document()` + capture +
task start; then the worker's own time, and both files' ZIP entries compared. Then four 1.8 s
`rec` windows per size, old tick / new tick / old / new, each logging every frame. The machine was
shared with other perfaudit cards (CPU load), so absolute ms are pessimistic; old and new ran under
the same load. Headless cross-check on synthetic documents (`tools/render_jobs/local/authsave/`,
not committed): the base commit's `MapDocumentIO` against the new path in one process.

| Map | Old, main thread ms | New, main thread ms (capture alone) | Worker ms | Old tick worst frame | New tick worst frame |
|---|---|---|---|---|---|
| 100 ft | 46.4 [35.9..47.9] | 1.25 [0.89..1.40] (0.29) | 36.1 [35.5..46.0] | 53.9, 65.1 | 15.6, 17.0 |
| 200 ft | 162.6 [149.1..184.5] | 3.35 [2.29..4.05] (0.29) | 146.4 [135.5..155.5] | 172.1, 158.4 | 19.8, 14.7 |
| 320 ft | 440.8 [370.2..478.0] | 7.91 [5.35..8.53] (0.26) | 460.1 [378.4..484.4] | 470.6, 490.0 | 23.1, 26.6 |

Medians [min..max] of 7 rounds; the worst-frame columns are the two windows of each kind (idle p99
in the same windows 5.6-9.1 ms). The new main-thread share is almost all `_sync_document`
(`AuthoredScatter.rows_by_asset` and the grass-mass anchors: about 1 / 3 / 7.6 ms); the snapshot
itself is 0.2-0.3 ms at every size. The written entries were identical old and new at every size
(real maps and synthetic), and on synthetic 100 / 200 / 320 ft documents the new serialize is
byte-identical to the old one entry by entry.

Consistency: a stress loop (headless, synthetic) saved six times in a row per size while a "stroke"
(a 17x17 dab of heights, biome density and erase, plus a row appended) landed every 16 ms: 25 / 93 /
220 strokes during the writes, 0 torn files (each file equal, entry by entry, to the document at its
capture) and the last save equal to the live document. Peak extra memory over the old path is one
copy of each array a stroke touches during the write (copy-on-write: at 320 ft heights 0.6 MB, each
mask 0.15 MB, each touched asset's rows); the encode's own buffers are the old path's, now on the
worker. The static-memory counter could not isolate the copies (it read 0.0 MB), so that figure is
reasoned, not measured.

Where the old time went (headless, synthetic 320 ft document of 40k rows, 5 rounds, median): rows
JSON 246 ms (`String.num` per float), surfaces 108 ms (`SurfaceEntries.canonical`, a GDScript loop
per sample), the writer's checks 64 ms (`row_ok` per row, the height scan), biomes 10 ms, deflate and
write 184 ms. All of it is on the worker now. Format-neutral speedups were not taken: the frame no
longer pays any of it, and the big one (binary rows) is a format change (board question
perf-map-format; done by the card below).

## Map document format 4 (topic perfaudit, card mapformat, 2026-11-09)

Scatter, props and mass anchors are binary integer columns on a 2^-10 m grid (`MapRowsCodec`,
`docs/systems/map_document.md` "Rows as binary"); the board answered "binary". Lossless for the
rows the generator makes (they were already snapped; the grid moved from 6 decimals to 2^-10 so
every value is an exact float32), at most 0.49 mm and 0.2 degree for a row built by hand. No look
changes intended: the instance transforms move by under a millimeter and 0.1 degree, and the
generated row count shifts by a few instances per 85,000 (84,919 to 84,911 at 320 ft; the
coarser grid changes a few rejection decisions, cause not isolated further).

**How.** `tools/map_size/doc_probe.tscn` (headless, in this worktree and in a worktree of the base
commit `92f6a036`, same probe, same seed): the perfaudit net forest valley (seed 3) at full paint,
scattered to the end, then `capture`, `encode`, `write_snapshot` and 3 `read` runs (best). Late join:
`perfaudit_net` (`net_launcher`, 3 peers, `size=320,fill=1`, ENet loopback), the map file's payload
in the host's `late_join_200_tokens` window and client2's `to_table` window. Both under the lane,
but the machine was shared with other agents (their gate shards ran at times), so ms are
indicative; bytes are exact.

| Map | File before | File after | Scatter entry (deflated) before / after | Worker encode before / after | `write_snapshot` before / after | `read` before / after |
|---|---|---|---|---|---|---|
| 100 ft, light | 58,024 B | 47,220 B | 16,139 / 5,896 B | 18 / 28 ms | 22 / 19 ms | 17 / 16 ms |
| 100 ft, full | 337,017 B | 139,228 B | 273,507 / 83,657 B | 83 / 47 ms | 130 / 55 ms | 48 / 38 ms |
| 200 ft, full | 1,424,784 B | 569,634 B | 1,165,496 / 340,478 B | 360 / 198 ms | 555 / 225 ms | 184 / 145 ms |
| 320 ft, full | 3,595,339 B | 1,444,132 B | 2,915,751 / 837,483 B | 813 / 500 ms | 1,314 / 564 ms | 455 / 370 ms |

The mass anchors shrink too (320 ft: 282,279 to 209,341 B deflated). `height.bin` (369,684 B at
320 ft) is now the largest single entry after the rows; it is the next candidate. The main-thread
save share is unchanged (capture 0.3-0.45 ms at every size; the file format only moves worker
time). The file is sent as is (zstd gains 0.0-0.5 percent over the ZIP).

Late join at 320 ft, full paint, 200 tokens (loopback, one run each): the map payload the host
sent was 3,620,288 B before and 1,461,942 B after (the whole window, tokens included), client2's
`received_ttmap_ms` 865 before and 335 after, and its join-to-table 3,120 ms before and 2,115 ms
after (no bandwidth cap, so a real link gains more: at 1 MiB/s the file alone is 3.4 s before and
1.4 s after). Not measured: 100 and 200 ft late joins (the payload is the file's size by
construction, rows above) and the load's scatter phase on its own (`read` above is the document
parse; the native `chunk()` path is unchanged and still receives the same flat rows).

The guard: `perf_budget` counter `doc_row_bytes` (`tools/perf_budget_counters.gd`), the deflated
bytes per row of a fixed 19,600-row field, 7.45 now, limit 11 (JSON was about 34).

## Collision tiles (topic perfaudit, card authcollide, 2026-11-08)

Every sculpt stroke end, carve, undo and redo rebuilt the terrain's one `HeightMapShape3D` over the
whole grid (finding F-authoring-4). The collision is now square tiles of 32 quads (8 m), one
`StaticBody3D` each (`TerrainCollision`, `docs/systems/authored_terrain.md`); a height edit marks
the tiles holding its changed samples and `HeightEditor.work()` refills only those, once per frame
as before. No pixel changes; rays hit the tiles where they hit the whole shape (within 0.2 mm,
`test_terrain_collision.gd`).

**Tile size.** Headless probe (Jolt, `map_data` set plus one ray, 7 rounds, median): the whole grid
1.06 / 4.26 / 11.39 ms at 123^2 / 245^2 / 391^2 samples; one square tile of 32 / 48 / 64 / 96 / 128
quads 0.10 / 0.19-0.24 / 0.35-0.37 / 0.65-0.71 / 1.32-1.35 ms whatever the map size. The cost
follows the samples rebuilt, so the smallest tile wastes least past a stroke's edge (169 bodies at
320 ft, 16 at 100 ft). Tiles are square because Jolt builds a heightfield only for a square shape
(anything else becomes a triangle mesh, slower to build and, as the test found, leaky: an oblong
map's old whole shape let vertical rays through on two whole sample rows). One body per tile: in one
body of many shapes Jolt rebuilds the compound on every change, so four tile updates in a 49-tile
body cost 2.92 ms against 1.37 ms in four bodies.

**Strokes.** Real-window render job (`tools/render_jobs/local/authcollide/strokes.json`, not
committed; one process per run, the before run on the base commit), a new
`temperate_forest_summer_s1` map, seed 1234, at 320, 100 and 200 ft: five raise and two smooth
strokes (r 4 m, 12 m at 4 m/s), three cobblestone paint strokes, three rivers (20 m), each in a
`perfaudit_authoring.gd` `rec`. The collision part at the stroke end, median [min..max]:

| Map | Sculpt before (7) | Sculpt after (7) | River before (3) | River after (3) | Paint |
|---|---|---|---|---|---|
| 100 ft | 0.71 [0.71..0.73] | 0.56 [0.31..0.61] | 0.75 [0.73..0.79] | 0.29 [0.29..0.56] | no collision work |
| 200 ft | 2.86 [2.67..4.11] | 0.50 [0.30..0.57] | 3.26 [2.71..3.62] | 0.57 [0.39..0.59] | no collision work |
| 320 ft | 6.87 [6.72..7.18] | 0.61 [0.60..0.95] | 6.84 [6.71..6.85] | 0.48 [0.31..0.56] | no collision work |

The sculpt release frame carried the rule fields (4.5-4.7 ms) and the collision: its worst frame was
19.9-21.4 ms at 320 ft and 15.5-21.5 ms at 200 ft; after, the 200 ft worst is 12.6-14.8 ms, and at
320 ft the release frame is no longer the stroke's worst (19.4-20.1 ms tail frames that name no part
remain, process 13-17 ms). In place on the open map (7 rounds, call plus one ray): a 4 m dab's tiles
(4) 0.26 ms and a 20 m x 8 m stroke's (10) 0.50 ms at every size; `update_collision()` over all tiles
0.97 / 3.84 / 10.4 ms (map open and tests only). That is 0.05-0.07 ms per tile, where "Sculpting"
(P3-3a, 2026-09-26) measured 0.45 ms per 41 x 41 chunk shape and rejected per-chunk collision; the
gap was not re-investigated (that pass also tiled finer, 64 shapes at 200 ft).

### Paint stroke end: no second tint pass (card authcollide)

A Paint stroke's end refreshed the ground over the whole stroke's rectangle (finding
F-authoring-3: the broad tint, `GroundBroadTint.tint_plane` in GDScript per sample), although every
frame's flush had already refreshed the samples its dabs changed; `SurfaceStroke.finish()` changes no
weights, only trims unused trailing slots. The end now only re-plans the tables
(`update_ground_region(Rect2i())`; a drawn tint that changed still rebuilds the broad map whole, as
before). Real window, same map and recorder as above, the `broad` part's largest value per stroke
(the release before, a dab frame after) and the stroke's worst frame:

| Map | Broad before (6 cobblestone strokes, 2 runs) | Broad after (5: 3 cobblestone, 2 gravel) | Worst frame before | Worst frame after |
|---|---|---|---|---|
| 100 ft | 2.84 [2.52..4.47] | 0.53 [0.48..0.61] | 11.3-13.8 | 8.8-10.8 |
| 200 ft | 6.53 [3.52..7.75] | 0.71 [0.69..0.80] | 17.8-23.4 | 14.1-17.8 |
| 320 ft | 7.07 [3.71..8.55] | 0.73 [0.69..0.79] | 22.4-34.9 | 18.8-19.9 |

The sculpt and carve stroke end still ran the rule fields (`TerrainRules.sample_fields`, 4.5-4.7 ms
at every size for a 12 m stroke) until card terrainrules (below). The machine was shared with other
perfaudit cards; before and after ran under similar load, minutes apart.

### Sculpt stroke end: native rule fields (card terrainrules, 2026-11-08)

`TerrainRules.sample_fields` runs in the native library (`ScatterNative.rule_fields`,
`native/src/terrain_fields.cpp`, version `ttscatter 8 curves water chunk fields` after the merge
with scatterload's chunk call), bit for bit with the
GDScript (`test_terrain_fields_native`: 4941 asserts on random grids and rects), which stays the
fallback without the library. Every caller gains: the stroke end (`AuthoredTerrain.settle_heights`),
the map open's whole-grid fields and the scatter's GDScript fallbacks. In-run A/B in a real window
(`ScatterNative.force_gdscript_fields` flipped stroke by stroke; job `local/terrainrules/ab.json`,
temperate forest seed 1234, a 20 m sculpt stroke of r 4 m, 3 raise and 3 smooth per side per size),
the `fields` part of the release (`last_fields_usec`: sample_fields, store_fields, the mirrors' UV2
copy) in ms, median [min..max] of 6 releases:

| Map | GDScript | Native | sample_fields alone, GDScript / native (7 rounds, ~6000 samples) | store_fields | mirrors (8) |
|---|---|---|---|---|---|
| 100 ft | 7.15 [5.80..10.03] | 1.20 [0.85..1.29] | 8.24 / 0.141 | 0.48 | 0.70 |
| 200 ft | 9.28 [9.22..9.84] | 1.32 [1.00..1.43] | 8.57 / 0.147 | 0.50 | 0.74 |
| 320 ft | 5.76 [5.54..6.04] | 0.83 [0.80..0.86] | 5.13 / 0.073 | 0.30 | 0.43 |

The pass itself is 58-70 times faster; what is left of the part (0.8-1.3 ms) is the GDScript copy
into the whole-grid arrays and the vertex mirrors, which a native call cannot do in place (a packed
array crosses the Variant call as a copy-on-write copy). The worst tail frames of these strokes
(17-27 ms) name no part either way, as in the collision card's runs.

## Render scale (topic perfaudit, card renderscale)

Settings > Graphics > Render scale (`RenderScale`, `utils/render_scale.gd`): Auto, 100 % (the
default), 85, 75, 67 or 50 % of the board's full render, upscaled with FSR 1.0. Added because the
frame is fill-bound (1440p-sized render 1.72 times, 4K-sized 3.5 times the 1080p time).

**Before rendersize the board rendered at 1920x1080 on every screen.** The world SubViewport sat in
a stretched SubViewportContainer on the 1920x1080 base canvas, so the viewport was sized in canvas
units: 1920x1080 at every 16:9 window from 720p to 4K (headless probe, 2026-11-08), enlarged
bilinearly on 1440p and 4K screens (the pixel count of FSR 0.75 and 0.5 of the output) and
supersampled below 1080p. Card rendersize replaced that (next section); the numbers and look notes
below were measured with the old sizing, and their "output-sized" rows are now the real cost.

**The setting.** A percent scales the full render (`scaling_3d_scale` = percent / 100; the viewport
is already output-sized), FSR 1.0 under 1 and bilinear at 1 (FSR cannot downsample). 100 % is the
full render. Auto draws no more pixels than the screen shows: the full render at 1080p and up and the
window's own size below 1080p, snapped to the viewport's size within 0.9 to 1 (an upscale pass over a
nearly equal size costs more than it saves). GameMap re-applies it on every window resize. FSR sharpness stays at the engine's 0.2; the texture mip
bias stays 0, since the engine already lowers it by log2(scale) for a scaled render.

**Cost.** `perfaudit_gpu.gd` `perf` (renderscale job), `--gpu-profile`, RTX 3080 idle before (3 %,
P8, 42 C), real 1920x1080 window, vsync off, `max_fps` 0, SSAO on, MSAA off, lo-fi on, shadow High; map
`temperate_forest_summer_s1`, 100 ft, seed 1234, valley; 6 rounds, the first discarded, 20 settle and
60 measured frames per configuration; median of the 5 round medians [range]. Noise floor (the base
measured twice per round) 0.06 ms; drift 0.98-1.07. "Output-sized" rows resize the viewport in-run to
what native rendering at that output would cost; the game does not run them.

| Configuration | Home GPU ms | Close (zoom 4) GPU ms |
|---|---|---|
| 100 % (1920x1080, every screen today) | 3.93 [3.60-3.98] | 3.48 [3.29-3.54] |
| FSR 85 % | 3.18 [3.10-3.20] | |
| FSR 75 % | 2.62 [2.56-2.67] | 2.27 [2.23-2.30] |
| FSR 67 % | 2.27 [2.18-2.28] | |
| FSR 50 % | 1.54 [1.50-1.55] | 1.27 [1.25-1.28] |
| Bilinear 75 % | 2.59 [2.50-2.82] | 2.20 [2.17-2.23] |
| Bilinear 50 % | 1.52 [1.46-1.60] | 1.24 [1.23-1.25] |
| Output-sized 1440p, native | 6.76 [6.56-6.82] | 5.70 [5.67-5.75] |
| Output-sized 1440p, FSR 0.75 | 4.38 [4.26-4.41] | 3.70 [3.65-3.74] |
| Output-sized 1440p, FSR 0.5 | 2.44 [2.36-2.46] | 1.98 [1.94-1.99] |
| Output-sized 4K, native | 13.68 [13.09-13.80] | 12.32 [12.02-12.40] |
| Output-sized 4K, FSR 0.75 | 8.86 [8.10-8.97] | 7.50 [7.25-7.73] |
| Output-sized 4K, FSR 0.5 | 4.54 [4.27-4.58] | 3.87 [3.79-3.98] |
| Output-sized 4K, bilinear 0.5 | 4.39 [4.14-4.49] | 3.74 [3.64-3.87] |

- FSR 1.0's own pass is in the Tonemap timestamp: 0.16 ms against bilinear's 0.10 at a 1920x1080
  output, 0.49-0.52 against 0.39 at 4K. Every other pass scales with the render's pixels.
- A GPU three times slower (about 12 ms at 100 %) gets about 8 ms at 75 % and 4.6 ms at 50 %.
- **Look** (contact sheet and 1:1 crops of home, zoom 4 and the eye; the lo-fi pass and the UI are
  untouched, they draw at the window's resolution). FSR 75 % is hard to tell from 100 % (flower
  petals a little simpler). FSR 50 % keeps the bold painted masses and clean cutout edges, but small
  things simplify: flowers lose their petals, berries shrink, grass blades thicken, the ground's
  brush streaks smooth out. No ringing or halo round the alpha-tested cards. Bilinear 50 % smears the
  same edges for 0.02-0.06 ms less, so the setting offers FSR only. FSR sharpness 0 and a mip bias
  of +0.5 were indistinguishable from the defaults at 50 %.
- **Picking.** The camera rays and the engine's physics picking read world-viewport coordinates,
  which the 3D scale does not change: a probe pushed mouse motions through the root window onto a
  pickable stand-in at its projected pixel and 40 px beside it, at 100, 75, 67 and 50 %, with the
  same hits every time. The occlusion fade works in view space; its Bayer dither (and the ground
  skirt's and the avatar fade's) is in render pixels, so at 50 % its cells are twice as large.
  Grid line widths are in render pixels too and enlarge with the render.

## Output-sized world viewport (topic rendersize, 2026-11-09)

Board perf-render-scale, user: "it is expected that moving up to higher resolutions would have a
performance hit; if someone is at 4k but can't hit the framerate they want, they can adjust the
render scale themselves." So the world viewport follows the window's pixels, Render scale stays
the lever, the default stays 100 % and there is no Auto default.

**The rule** (`WorldView`, `utils/world_view.gd`, tests `test_world_view.gd`): the canvas is
V = window / (window_scale x Interface size factor) units (1920x1080 on any 16:9 window at factor
1). The viewport is P = V x density pixels, density = factor x clamp(window_scale, 1, 2): the
window's own pixels from 1080p up to 4K (1440p 2560x1440, 4K 3840x2160, a 3440x1440 ultrawide
3440x1440), clamped at 4K (5K and 8K windows render 3840x2160 and the canvas upscales), and the
old 1080p-class size below 1080p (supersample kept; Auto covers it). Render scale is a share of P
(FSR 50 % at 4K draws 1920x1080: the cost the game had before).

**Coordinates stay in canvas units.** The viewport's `size_2d_override` (with the stretch flag) is
V, and the container is P wide, scaled by V / P, not stretched. Viewport.get_visible_rect(), the
mouse position, `Camera3D.unproject_position` and `project_ray_*`, physics picking and forwarded
events then all stay in canvas units whatever P is (probe on a 2560x1440 window, then in the game at
1440p and 4K: viewport mouse and ground ray exact to 0.003 m, the pixel rounding of the cursor warp).
So camera picking, the occlusion tiles (view space), token markers and edge arrows, drags and the
authoring brush needed no change. Only reads of `world_viewport.size` as a screen extent did: they
now read `WorldView.canvas_size()` (session_party, drag place, gameplay menu, eye view, orbit view,
map view fit, sun gizmo, view ground, weather, token markers, edge arrows, biome designer compare).
`world_viewport.size` is output pixels (the performance overlay shows it). Render-job probes under
`tools/render_jobs/probes` still read it as a screen extent: they run at 1080p, where the two are
equal.

**Pixel-authored effects** multiply by the `world_px_scale` global (P.y / 1080, set by
`WorldView.apply_layout`): the grid line width, the submerged marker's pixel floors, and the Bayer
dither cells of the occlusion fade, the canopy fade and the avatar hidden fade (whole cells,
max(1, round(scale)) render pixels: 1 at 1080p and 1440p, 2 at 4K). At 1080p the factor is 1 and the
maths is unchanged. Derivative-based edge widths (fwidth anti-aliasing, detail fades) follow the
pixels on their own; the lo-fi pass, grain and its dither run on the window's pixels as before.
Left alone: the ground skirt's per-pixel hash dither (noise, finer at 4K) and SSAO (world-space
radius).

**1080p check** (`rs_pixels` job: temperate forest 100 ft, valley, seed 1234, wind frozen,
`--full`; raw `_sub` captures, the composited ones carry time-varying lo-fi grain): before (base
commit 92f6a036) against after, home 0.044 % of pixels differ (max 22 levels), zoom 5 with three
tokens under the canopy 1.5 % (max 85); two runs of the base against each other differ by 0.064 %
(max 20) and 1.4 % (max 175). The differences are the run-to-run noise of the harness (README
"Repeatable captures"), not a pass-by-pass zero; no systematic change.

**Cost** (`perfaudit_gpu.gd perf`, in-run A/B, RTX 3080 at 30 % utilization before the runs, real
windows, vsync off, SSAO on, MSAA off, lo-fi on, shadow High, temperate forest 100 ft, valley,
home, 6 rounds, first discarded, 20 settle and 60 frames; GPU ms median [range]; drift 0.995-1.035
except one 4K round 1.098):

| Window | 100 % | FSR 75 % | FSR 50 % |
|---|---|---|---|
| 1920x1080 | 2.70 [2.67-2.74] | 1.83 [1.82-1.85] | 1.09 [1.09-1.12] |
| 2560x1440 | 4.68 [4.50-4.87] | 3.07 [2.97-3.16] | 1.72 [1.66-1.77] |
| 3840x2160 | 11.65 [10.60-11.84] | 7.05 [6.47-7.40] | 3.81 [3.67-3.93] |

The 100 % row is 1.73 times (1440p) and 4.3 times (4K) the 1080p cost. FSR 50 % at 4K (3.8 ms)
draws the 1920x1080 render the game drew before this card at 4K, plus the FSR pass. These are not
comparable with the renderscale table above (a different run, session and GPU clock state: its
1080p 100 % row read 3.93 ms).

**Picking** (render job with events through `Input.parse_input_event` at window pixels, the real
cursor warped there, the real drag path): at 1920x1080, 2560x1440 and 3840x2160 a token is picked
and dragged by the same amount (-0.786, -0.534 m in all three), and the viewport mouse position
and ground ray under 2 points are exact (0.000 m at 1080p and 4K, 0.003 m at 1440p from the
cursor's whole-pixel warp). A window larger than the screen (4K on this 1440p monitor) needs the
cursor inside the screen: the probe centers the window on it.

## Token sync bytes (topic perfaudit, card netspawn, 2026-11-08)

What changed (NETWORKING.md "Token adds and the table state on the wire", "Periodic
Reconciliation"): a placement sends that token alone (`TokenStateWire` ADD) instead of the whole
state; every state message is zstd-compressed and cut into 64 KB chunks; the 2 s reconciliation
sends only tokens that moved (`TokenTransformPack`, packed, reliable) with the full state every
30 s as the heartbeat; a drag's batch is packed under the MTU.

Method: the perfaudit net harness (`tests/net/perfaudit_net.gd`, branch perfaudit-net), 100 ft
map, `--peers=3`, ENet on loopback, avatar tokens with identical recipes; bytes are the
application payload the host hands the transport for ONE client, exact and repeatable (the
placement counts matched the wave 1 runs to the byte). Host upload is that times the clients
(`rpc()` sends one copy per peer). Steam itself was not driven.

| Scenario (host to one client) | Before | After |
| --- | --- | --- |
| One placement at 200 tokens | 96,448 B | 423 B (228x) |
| Placing tokens 51 to 200 (state messages) | 14,467,200 B | 63,438 B |
| Spawn window to 1 / 10 / 50 / 200 tokens (all messages) | 1,088 / 45,760 / 951,040 / 14,537,600 B | 609 / 5,455 / 23,570 / 99,247 B |
| Late join, the state at 200 tokens | 153,664 B | 4,715 B (33x) |
| Late join window, 200 tokens (map, state, transforms) | 328,842 B | 71,516 B |
| Idle 10 s at 1 / 10 / 50 / 200 tokens | 640 / 6,400 / 32,000 / 128,000 B | 0 / 0 / 0 / 0 B (plus the heartbeat) |
| Heartbeat at 200 tokens | none | 4,715 B every 30 s (157 B/s) |
| Drag 10 tokens 5 s, 200 on the board | 107,304 B in 812 msgs | 56,188 B in 432 msgs |
| Drop tail 1 s | 27,412 B | 5,289 B (of it the heartbeat 4,715) |

Idle host upload at 200 tokens: 12,800 B/s and 100 messages/s per client before, so 12.8 / 38.4 /
89.6 KB/s and 100 / 300 / 700 messages/s for 1 / 3 / 7 clients; after, 0 between heartbeats and
157 B/s averaged (one 4.7 KB message per client per 30 s): 0.16 / 0.47 / 1.1 KB/s. The drag
itself sent one 128 B transform RPC per dragged token per 0.1 s until card netverify (below).

Single drag transforms packed (card netverify, F-net-7, 2026-11-08): the host's immediate send
and its relay of a client's drag go as a one-token `TokenTransformPack` message through
`_rpc_receive_transform_batch` (63 B with the RPC header, for a factory id) instead of the Variant
`_rpc_receive_token_transform` (128 B). Same harness, `--peers=3 --opts=size=100,max_tokens=10`,
drag of 10 tokens for 5 s with 10 on the board, host to one client: 430 messages 55,040 -> 27,047 B;
the window (with one heartbeat chunk and one reconcile) 56,327 -> 28,340 B; ENet's own count with
its headers 60,819 -> 32,824 B in 451 / 450 packets. Per dragged token per client: 1.28 -> 0.63
KB/s. Message count unchanged (one per token per emit; folding a frame's tokens into one message
would save only the per-message header).

State size by token kind (`TokenStateWire`, a pure probe with random positions, so less
compressible than the harness grid): 200 tokens 8.1 KB (identical avatars), 9.2 KB (pack
tokens), 19.3 KB (avatars with distinct full recipes); 670 tokens 26.9 / 30.2 / 63.1 KB, all one
chunk (the Variant was 512 KB to 1 MB, past Steam's 512 KB queue). zstd beat deflate from 10
tokens up (200 distinct avatars: 19.3 against 24.6 KB); deflate is 40 B smaller for one token.
Largest single message after: an AssetStreamer map chunk (32 KB); the largest token message
measured was a 16.6 KB reliable reconcile pair as 150 freshly placed tokens settled.
`TokenStateWire.SEND_BUDGET_BYTES` (192 KB) is reached at 2,000 to 4,900 tokens.

## Scatter load: native instance buffers (topic perfaudit, card scatterload, 2026-11-09)

What changed (`docs/systems/scatter.md` "Native path"): a settled authored-scatter node (every
node of a map load, and the settled part of a rebuild) is built from one native call per chunk,
`TTScatterNative.chunk` through `ScatterRows.chunk`: the row keys, the instance order and the
whole MultiMesh buffer (transforms and grass-mass custom data) come back together and the
MultiMesh takes the buffer in one assignment (`ScatterGlbUtils.multimesh_from_chunk`). The bytes
are the per-instance path's: on the real renderer every chunk's native buffer equals what
`build_multimesh` (instance_order, transforms, custom data, `set_instance_transform`) leaves in
the MultiMesh, read back through `MultiMesh.buffer`: 364 of 364, 1,329 of 1,329 and 2,727 of
2,727 chunks byte-identical at 100, 200 and 320 ft (93, 340 and 594 with custom data). Without
the library (or `ScatterNative.force_gdscript_chunks`) the GDScript path is the old one.

Method: the foliage perf probe's `load` action (`tools/render_jobs/probes/foliage_perf_load.gd`),
render job, real window, new map `temperate_forest_summer_s1` valley seed 1234 filled to density
255 (`tools/map_size/dump.gd fill`), 6 reps, median [range], ms. "Spread load" replays
MapSourceLoader's build synchronously: begin_build, one build_cells per cell while the frame is
under the 8 ms budget, end_build; its frames are the frames the load takes, its longest frame the
hitch. Baseline main ff8bed88, after the branch; both runs quiet (the lane held, no other gate
running).

| Filled map | 100 ft | 200 ft | 320 ft |
| --- | --- | --- | --- |
| chunks / instances / anchors | 364 / 9,254 / 5,952 | 1,329 / 38,111 / 24,005 | 2,727 / 95,825 / 60,270 |
| spread load before | 58.9 [47.1-68.8] | 190.0 [184.5-201.1] | 425.9 [393.1-458.8] |
| spread load after | 17.9 [17.5-19.4] | 73.9 [69.8-76.1] | 164.8 [155.1-245.2] |
| frames before / after | 5 / 2 | 17 / 6 | 35 / 13 |
| longest frame before / after | 11.3 / 8.3 | 12.3 / 9.0 | 12.5 / 9.1 |
| longest cell before / after | 4.9 / 1.0 | 5.9 / 1.2 | 4.9 / 1.4 |
| per-chunk steps before: keys / order / transforms / MultiMesh | 11.5 / 4.3 / 5.2 / 7.4 | 42.5 / 13.7 / 19.7 / 28.3 | 103.4 / 32.5 / 47.6 / 65.2 |
| after: native call / call plus MultiMesh | 2.4 / 4.8 | 10.1 / 19.7 | 24.6 / 43.0 |

The 245 ms top of the 320 ft range is one rep with an 89 ms frame (outside the build loop's
cells). end_build (the density budget's map-wide apply, unchanged) is 1.5 / 5.5 / 12.4 ms and is
now the load's longest single step at 320 ft. A later run under CPU contention (two other agents'
sharded gates) read 1.9 times slower across every line, and there the forced-GDScript load was
722 ms against the native 294 ms, the same ratio as the quiet baseline against the quiet native
run. Not moved to workers: the remaining main-thread time is mostly node creation and tree
insertion (165 ms of load at 320 ft against a 25 ms native call and about 15 ms of buffer
assignment), so threading the call would save at most about 25 ms. Grow-ins, shrinks and the GLB
path still use the per-instance path (they hold transforms for their animation).

## Zoom-keyed ground thinning (topic foliagelod, 2026-11-09)

Replaces "The foliage primitive budget" (board perf-ground-thin, answer "thin"). The budget
counted triangles, which are not what foliage costs, and never engaged on a reference map; its
Settings slider is gone (an old `graphics/foliage_budget` key is tolerated and erased on the next
save). `FoliageDensityController` (`scenes/states/playing/`) writes
`MultiMesh.visible_instance_count` on every ground-cover chunk (wind category "grass": cards, sprig
clumps, litter and flowers; trees, bushes, rocks and structure decor are never thinned) from the
camera size: 1.0 up to 14 (a map whose home is further out keeps its own home), a smoothstep
to 0.5 at 20 (scaled with the home; since topic tweaks the far end is two thirds, 21/32, see "Gentler
far end" below), quantized to 1/32, so a step drops about 3 percent of the
ground cover while the zoom moves. `GroundThinner` (a child of the play map) reads the camera and
calls `set_fraction`; the eye view never thins. Every chunk is already shuffled (seeded by its
name), so a prefix is a spatially even sample and a thinner draw keeps the instances of a fuller
one: nothing moves, so there is no shimmer. No per-instance fade: a step is one instance in
thirty-two, scattered over every chunk at once, below what the eye resolves while the camera is
moving; a fade would need a shader edit (the foliagefix card owns them). `perf_budget` holds
`ground_keep_far` (21/32 = 0.656 at camera size 20; it was 0.5) and `ground_keep_home` (1.0 at the 100 ft home).

Direction note: the card says "zoomed in"; the thinning is for the far end of the zoom (camera
size 14 and up). At zoom 4 and 10 and at home (13.85) nothing is thinned, as intended.

Measured (render jobs `ab_thin2.json` and `ab_thin3.json` under `tools/render_jobs/local/foliagelod/`,
probe `foliage_perf.gd`, keys `thin` and `cards_only`, six-round in-run A/B, real window, lane held,
a new `temperate_forest_summer_s1` valley map of 320 ft filled to density 255, seed 1234, home view
and zoom 4, 10 and 20). Arms: full (ref), thinned as shipped (cards, sprigs, litter and flowers),
cards only (the flowers kept in full, `cards_only`), full again:

| View | full | thinned (flowers too) | cards only | visible primitives full / thinned |
| --- | --- | --- | --- | --- |
| home | 4.56 | 4.61 (+0.04, nothing thinned) | 4.60 | 1,386,158 both |
| zoom 4 | 3.35 | 3.34 | 3.36 | 458,410 both |
| zoom 10 | 4.35 | 4.31 | 4.37 | 1,026,215 both |
| zoom 20, run 1 | 5.82 | 5.18 (-0.64, -10.9 percent) | (arm not working in this run, see below) | 2,648,390 / 1,572,098 |
| zoom 20, run 2 | 5.77 (mean of three) | 5.10 (-0.67, -11.6 percent) | 5.65 (-0.12) | 2,648,390 / 1,572,098; cards only 2,491,814 |

At zoom 20 the flowers are most of the saving: thinning the cards alone is -0.07 to -0.12 ms
(visible primitives -5.9 percent), the same rule with the flowers is -0.64 and -0.67 ms (-40.6
percent of the visible primitives). A flower is about four cards of cost (352-400 triangles, three
surfaces, the full shader). The first run's `cards_only` arm tested the node class "flower", which
authored scatter does not set, so it equaled the shipped arm; run 2 tests the ground material
(`WindFoliage.META_GROUND`) and matches the earlier cards-only run (zoom 20 5.724 to 5.656, -0.071).
Home, zoom 4 and zoom 10 are unchanged, as intended (thinning starts at camera size 14; this
map's home is within it, a map with a further-out home keeps its own home). Zoom 17 (earlier run,
cards only) -0.04. The 1:1 pairs (full left, thinned right): zoom 4 and 10 are identical (zoom 4's
crop is a canopy blob, uninformative); at zoom 20 the right frame is visibly sparser in the
ground layer: fewer white and blue flower clumps, grass and moss beds thinner with the brown soil
and rock showing through, but the meadow and the canopy read the same and nothing pops (the same
instances stay). The decision: ship, since the saving is well over the 0.2 ms bar.

### Gentler far end (topic tweaks, 2026-11-09; look-pending)

Board perf-look-thin, answer "gentler": `GROUND_KEEP` is 2/3 instead of 1/2, which the 1/32
quantization makes 21/32 = 0.656 from camera size 20 out; the onset (14, scaled with the home), the
smoothstep, the deterministic order and the eye view (never thinned) are unchanged. At the old
numbers the saving at zoom 20 was -0.64 and -0.67 ms for 0.5 (drawn instances at zoom 20 down 40.6
percent of the visible primitives); the draw cost follows the drawn ground cover almost linearly, so
two thirds kept should save roughly 0.4 ms there on that map (inferred from the linear cost, not
measured). NOT re-measured on the reference scene: the old filled map (render jobs
`ab_thin2.json`/`ab_thin3.json`, 2.65 million visible primitives at zoom 20) was not rebuildable (the
jobs were deleted with their worktree, and a 320 ft new map or a 100 ft map painted with forest
strokes holds only 311,000 visible primitives and 5,000 instances at zoom 20). On that lighter 100 ft
valley, forest strokes, home 13.85, camera 20.00, keep 0.6563, six-round in-run A/B (probe
`foliage_perf.gd` key `thin`, the `tweaks.gd` job `thin.json`): full 3.168 / 3.206 (the two
reference arms) and gentler 3.203 ms GPU, drift 1.000 to 1.012: no difference at this load (and the
render info logged the same primitive count for both arms, 310,987, so the arm may not have thinned
the counted nodes; the thinned count was not independently verified). Treat the gentler saving as
unmeasured until the filled-map jobs are rebuilt. 1:1 pair at zoom 20 on that scene, full left,
gentler right (`thin_gentler_z20.jpg`): the two read the same; at most a few fewer flower clumps
and grass tufts on the right.

## Foliage mipmaps (topic foliagelod, 2026-11-09)

Board perf-foliage-mips, "yes". The runtime glTF parse (`AssetStore._parse`) builds textures
with no mipmaps, while the foliage and rock shaders sample mipmapped, so a minified texture
sampled the base level: aliasing and a poor cache hit rate. `FoliageMips` (`utils/foliage_mips.gd`)
rebuilds each parsed mesh's textures with a mip chain: level 0 bytes are untouched; for an
alpha-cutout texture each level's alpha is rescaled (a quantile of a strided sample, against the
128 cutoff) so a leaf keeps its coverage when minified; color edges are bled
(`fix_alpha_edges`). It is done at the consumer (tt-sim), in `AssetStore`, on every parse
(`AssetStore.mips_enabled` turns it off for measurement); the cache of parsed assets is unchanged.
plantgen and core-library were not edited. Producer side, if wanted: ship the textures as
KTX2 with BC7 and a mip chain at library build, which cuts VRAM by about 4x and removes the
runtime work; the loader would then keep the file's mips (this change skips a texture that
already has them).

Measured (render job `ab_mips.json`, probe `foliage_perf_mips.gd`, key `mips`, six-round in-run
A/B, ref_start / mipped / flat_again / ref_end, GPU ms, the flat runs about 4.7, 3.3 and 8.6):

| View | flat (mean of the three) | mipped | change |
| --- | --- | --- | --- |
| home (13.85) | 4.72 | 4.52 | -0.20 (-4 percent) |
| zoom 4 | 3.33 | 3.29 | -0.04 (inside the noise) |
| full zoom-out (83.8) | 8.57 | 8.15 | -0.42 (-5 percent) |

Eye view (`ab_thin2.json`, eye at (5, 5), yaw 225, pitch 0): flat 7.764 / 7.795 / 7.826, mipped
7.543, so -0.25 ms (-3.2 percent); visible primitives 1,917,452 in all arms. The drift of the
reference across a table is up to 6 percent per round, so home and zoom 4 are indicative; the
zoom-out, home and eye gains are consistent in sign across the flat runs.

Shimmer (the probe's `shimmer` action: the same view shifted by a fraction of a pixel, the mean
and rms of the difference, `Image.compute_image_metrics`; lower is steadier), 41 meshes: at
camera size 83.8, 0.25 px shift rms 8.74 flat, 8.35 mipped (-4.4 percent), 0.5 px 11.15 / 10.87
(-2.6), 0.75 px 12.79 / 12.60 (-1.5); at home 4.03 / 3.86, 5.46 / 5.25, 6.43 / 6.24 (-3 to -4
percent). A small gain: the foliage is mostly large, flat color shapes.

VRAM: the reference map's 98 foliage and rock textures: 17,629,184 bytes flat, 23,505,448
bytes mipped, +5,876,264 bytes (+33.3 percent: a full chain adds a third), raw RGBA8.

1:1 pairs (flat left, mipped right): at home and full zoom-out the two frames are
indistinguishable at a glance; the mipped zoom-out has slightly cleaner leaf edges. The "home"
capture's framing is an upside-down terrain edge (a camera orientation of the shot, not of
the change) and so says little. The eye pair shows no visible difference either.

## Idle throttle (topic sysidle, card sysidle, 2026-11-09)

Register S4 (board perf-idle-throttle, answered "cap"). An idle game ran at full rate and a
minimized one drew nothing but still spun its main loop at 145 iterations a second (the 6.9 ms
low-processor sleep), 0.20-0.22 of a core. `IdleThrottle` (`utils/idle_throttle.gd`, a Node Root
adds once the title is up) caps `Engine.max_fps` at 15 while the window has lost the focus and at
5 while it is minimized; Settings > Graphics > "Idle throttle" (`graphics/idle_throttle`, default
on) turns it off for second-monitor use. Details in the class header; the rules that matter:

- A load behind the sheet is never slowed: `LoadPacing.cover` calls `IdleThrottle.release()` before
  it saves `Engine.max_fps` (so the player's cap is the one saved, not the throttled one) and
  `uncover` calls `reapply()` after it restores. The throttle never touches vsync.
- A host with a connected peer keeps 30 fps in either state (the network poll and the physics steps
  run once a frame; the engine catches up at most 8 physics steps a frame, so 5 fps would run a
  host's physics at two thirds speed). Not driven by a net scenario here: the peer test is the
  tree's `SceneMultiplayer` (`is_server()` with a non-empty peer list), covered by the policy test
  only.
- Headless, scripted (render jobs, probes, GUT) and `--validation-bridge` runs get no node
  (`IdleThrottle.runs_here()`): an agent's window is rarely focused and its timings must not
  change. A probe that wants the real throttle sets `IdleThrottle.allow_scripted` (the
  `perfaudit_system.gd` `throttle` action).
- A window minimized by a script reported `focused true` throughout (measured), so the node reads
  the window mode every frame (a few microseconds) and the minimized cap does not wait for a focus
  loss.

Measured 2026-11-09, the title screen of a dev run, a real 1280x720 or 1920x1080 window, process
CPU time over 10 s (render job `cpu` action and a PowerShell driver that took the foreground away
with a second window and minimized with `ShowWindow`; another agent's headless shards ran on the
machine for part of the session, so absolute CPU is pessimistic, the ratios are the point):

| State | Throttle off | Throttle on |
|---|---|---|
| Focused (title, vsync) | 0.058-0.092 cores, 60 fps | unchanged (0.058-0.069, 60 fps) |
| Unfocused, visible | 0.053 cores, 60 fps | 0.030 cores, 15 fps |
| Minimized | 0.200-0.217 cores, loop 145/s | 0.005-0.016 cores, loop 5.1/s |

The title is cheap to draw, so the unfocused saving here is the small end: a loaded map costs a
frame several times more (the audit's 3-4 ms GPU frame at home), and the 15 fps cap removes three
quarters of those frames. The perf budget holds the two caps (`idle_unfocused_fps`,
`idle_minimized_fps`). The boot graph limit rose by one script (343).

### A focused window held at 15 fps (card arrivalchop, 2026-11-10)

The user: the first map of a session ran at about 15 fps while the window had the focus (zooming
and panning), then 60 for the rest of the session. Cause: the throttle took its focus from the
application notifications alone, and a launch never sends the first one. Root installs the node in
`_ready`, before the first main-loop iteration has handled the window's activation, so
`window_is_focused()` reads false at the install; the activation then sends the window a focus-in
(`NOTIFICATION_WM_WINDOW_FOCUS_IN`) but the application no `NOTIFICATION_APPLICATION_FOCUS_IN` (every
probe launch below logged `window_focus_in` 1.3 to 2.1 s after the probe's init and no application
focus-in at all; an application focus-out does arrive when another window takes the foreground). So
`focused` stayed false and the cap stood at 15 from the title on: invisible on the still title, the
sheet's own 240 fps cap hid it during the load, and `LoadPacing.uncover` put it back on the revealed
table. It lasted until an alt-tab sent the application pair, which is why only the first map of a
session showed it. The measurement in the section above installed the throttle from a render job 3 s
into the run, after the activation, so it never saw the launch.

Fix: `IdleThrottle._refresh()` reads the windows' own focus every frame and on every window or
application focus notification (`read_focus()`: any of the app's windows focused), as it already
read the window mode; the application notifications still set it where no window can be read
(headless). Test `test_a_window_focused_after_the_install_is_uncapped_without_a_notification`.

Measured with an autoload probe added through an untracked `override.cfg` (so the game runs its own
main loop and Root installs the throttle as for a player; dev run, `godot --path`, no warm-up), the
player's `settings.cfg` (vsync on, SSAO, shadows High, lo-fi), a maximized window on the 1440p
monitor (world viewport 2560x1369), three play loads in one process, frames in the 3 s after
`level_loading_completed`, wall ms mean / median / p95 / worst, `Engine.max_fps` read every frame.
test_map is the 200 ft valley (format 4); "old map" is the same biome, landform, size and seed made
by bfc8adc0 (format 3), since commits before mapformat cannot read format 4:

| Build | Map | Loads 1 / 2 / 3: ms to loaded | Frames in 3 s | Wall ms | max_fps after the sheet |
|---|---|---|---|---|---|
| bfc8adc0 (before sysidle) | old map | 1,591 / 482 / 484 | 180 / 179 / 179 | 16.8-16.9 / 14.0 / 20.9-21.0 / 51-56 | 0 |
| 9025ca23 (sysidle merged) | old map | 1,696 / 483 / 494 | 46 / 46 / 46 | 65.4-65.8 / 66.7 / 66.7 / 66.7-66.9 | 15 |
| main f12e08fa | test_map | 7,001 (cold user folder) / 573 / 642 | 45 / 46 / 46 | 65.5-73.1 / 66.7 / 66.7-66.8 / 67-308 | 15 |
| fix | test_map | 1,888 / 521 / 503 | 179 / 178 / 178 | 16.9-17.4 / 14.3-14.4 / 21.2-21.4 / 56-127 | 0 |

In the capped frames the process part was 0.5 ms, the draw 2 ms and the rest (the frame cap's sleep)
64 ms; the world viewport's GPU time read 4 ms right after the reveal and 13 to 20 ms later, the
GPU clocking down under the cap (the note in "Ground clipmap"). With the fix, a second window taking
the foreground still caps the game at 15 fps at once (app focus-out, window focus-out, max_fps 15,
a load behind the sheet at 240), so the unfocused saving above stands.

Two things in these traces that are not this regression: the 60 fps frames alternate 13.9 and 20.8
ms, two and three refreshes of the 144 Hz display averaging 16.67 ms, in every build including
bfc8adc0 (so "frames over 20 ms" counts about 40 percent of any steady second); and a session's first
load takes 1.6 to 1.9 s against 0.5 s later, with one long main-thread frame on test_map (91 ms of
process in the fixed build), also before sysidle. Not measured: a game embedded in the editor's Game
workspace (the fix reads the embedded window's focus as Godot reports it), an exported build (the
same install order, so it had the bug too), authoring (the cap is global: the title was already at
15 fps).

## Boot splash (topic sysidle, card sysidle, 2026-11-09)

Register S1 (board perf-boot-splash, answered "yes"). A launch waits about 3.5 s from a pack (7 s
wall with the quit) before the first title frame with nothing on screen. The project now shows the
orange d20 (`assets/icons/ui/ttsim-icon.png`, the app icon, the only logo the repo has: no new art)
centered on the splash color it already had (`application/boot_splash/bg_color`, which the icon's
own background matches), `show_image` on, `fullsize` off. The image is a plain file in the pack
(checked in an exported `--export-pack`: `res://assets/icons/ui/ttsim-icon.png` is stored as is, 0
bytes of pack growth because the window icon already needed it), and the editor binary running the
pack prints no splash error. Cost at the title, `tools/boot_rounds.gd --window`, packs with and
without the splash alternated, n 5, same code otherwise: first title frame median 3,498 ms
(3,443-3,606) without and 3,568 ms (3,347-3,613) with; process wall 7,091 without and 7,185 ms
with (the pair's order alternated, ranges overlap), so the cost is inside the run-to-run noise
(+70 ms median, the with-splash minimum is the lowest of all ten). What the player sees is not
measurable headless: only a real window shows the splash.

### The d20 splash (topic splash, 2026-11-09; look-pending)

The user: the icon splash is "very low quality (meant for an icon)". Cause: Godot 4.7's
`application/boot_splash/stretch_mode` defaults to 1, Keep (fit the window, keep the aspect; the
others are Disabled, Keep Width, Keep Height, Cover, Ignore; read from ProjectSettings), and the
project never set it, so the 400 px icon was scaled up 2.7x to the full window height, not shown at
its native size as the note above assumed. A real 1920x1080 window of an exported debug build shows
the die from y 35 to 1045 with soft, stair-stepped edges.

Now `assets/splash/boot_splash.png` (2160 x 2160 RGB, 1.06 MB) is rendered by `tools/render_splash.gd`
from the real d20 model (`assets/models/dice/d20.glb`, the die of the old title screen): a custom
unshaded shader (warm key ramp from rose shadow to pale gold, violet fill, a wash across each face,
light worn edges from per-corner barycentrics) over an amber glow in a dusk-indigo haze with three
gold glints, 2x supersampled with 4x MSAA and Lanczos-downsampled. Keep (the default, no key) fits
the square to the window height: 1:1 at 2160 rows, halved at 1080p, so it is never upscaled up to
4K; the die is 34 % of the height and the haze fades to exactly `bg_color` inside the square, so the
bars beside it are seamless. The file is `importer="keep"` (no texture import) and `assets/splash/*`
is in every preset's exclude filter: the exporter stores the splash image raw by itself, bypassing
the filters, and without the exclusion the pack held it twice (+2.12 MB measured, now one copy).
Nothing at start-up loads it from a script, so the boot graph is unchanged.

Timeline of a launch (exported debug build, RTX 3080, warm user folder, outside clock from
Process.Start through screen reads, inside from the boot trace; two runs): window 649-650 ms, the
window painted `bg_color` 753-785 ms, splash image on screen 1,072-1,098 ms, first autoload loaded
2,126-2,185 (the start-up graph compiles on the main thread), last autoload 2,571-2,605, main scene
loaded 3,001-3,016, library serve +193-208, title `_ready` 3,442-3,449, title interactive 3,459-3,466
(on screen 3,509-3,526 outside). The first launch in a user folder ran GraphicsWarmup (14.2 s) and
showed the title at 10.7 s. So the splash is on screen about 2.4 s of a warm launch.

Before and after, exported debug builds of main d5839419 (icon splash) and c8f538d6 (this splash), real
1920x1080 window, four rounds, each round the icon build first (not alternated in order; round 1 of
the icon build was cold, title 3,979 ms, dropped):

| | icon splash (n 3) | d20 splash (n 4) |
|---|---|---|
| window appears (outside) | 597-609 | 648-735 |
| splash on screen (outside) | 1,018-1,035 | 1,100-1,237 |
| window to splash | 421-426 | 442-502 |
| title interactive (inside), median (range) | 3,325 (3,298-3,429) | 3,393 (3,368-3,455) |

The d20 build's title comes about 70 ms later at the median; about 30 ms of it shows as a longer
window-to-splash step, decoding the 2160 px PNG (1.06 MB) against the 400 px icon. A 1440 px image
would decode faster but blur at 4K. The real capture of the new splash (`docs/plans/handoffs/splash/`,
gitignored) shows the die sharp, 34 % of the height, no seam at the square's edge, no banding. These
timings predate the first-launch warm-up change (branch firstlaunch, which shows the title at once and
runs the warm-up behind it), so the title times after that merge will differ.

Motion: the engine draws the splash once in Main::setup2 and has no animation setting; no project
code runs a frame before every autoload is loaded. A probe first scene (a turning d20 on the splash
color that loads root.tscn with `load_threaded_request`, then `change_scene_to_packed`; dev run,
windowed, three runs alternated with plain runs) drew its first frame only after the last autoload,
then 48-52 frames over 751-830 ms (worst 22-23 ms) while root.tscn loaded on the worker, then froze
about 450 ms in Root's `_ready` (library serve, title build) before the title; title interactive
5,146-5,459 against 5,187-5,345 plain (no regression). In an exported build the same stretch is the
main scene load, 401-431 ms by the boot trace in eight export runs (the probe itself cannot run in an
export: a release or debug template refuses a scene path on the command line, "compiled without
support for path overrides"), so a turning die would show for about 0.4 s of the
2.4 s, after 1.5 s of still splash, and stop dead for 0.45 s before the title. Not built: it reads as
a stutter more than as progress, and it would move the main scene. Real motion during the wait needs
the start-up graph compiled off the main thread behind a light first scene (the boot2 BootPrecompile
pattern applied to the autoloads), which is boot work, not splash work.

## Doubling pop-in (topic sysidle, card sysidle, 2026-11-09; look-pending)

Board perf-popin-cap: the user kept the 1.5 s cap and asked, "maybe an exponential pop-in? like 1,
then the next 2, then 4, then 8, etc?". `TokenSpawnQueue.pop_in_doubling` (default true) pops a
load's tokens in beats of 1, 2, 4, 8, ... tokens in placement order (`pop_in_batch`), a beat every
`POP_IN_BEAT_S` = 0.2 s, squeezed to fit `POP_IN_SPAN_S` = 1.5 s from first beat to last
(`pop_in_delay`: 10 tokens 4 beats, last 0.6 s; 100 tokens 7 beats, 1.2 s; 500 tokens 9 beats at
0.1875 s, 1.5 s). Two changes make the beats visible. (1) The loader builds every token held at
near-zero scale (`BoardToken.hold_for_pop_in`, which `get_logical_scale` reports as the target so
state snapshots stay right) and starts the beats when the load completes, on the revealed table: the
old cascade was timed from the first token built, so at 500 tokens every pop had already played
behind the loading sheet (see the table) and at 100 half of them had. (2) Each pop is a job on the
shared `TokenSpawnQueue`, so the 4 ms frame budget holds for a beat of 244 tokens; the measured
post-reveal worst frame is the same as the linear cascade's, so no beat needed splitting across
frames in practice. `pop_in_doubling = false` is the old linear cascade (kept for the A/B and as
the way back).

Real load of a saved level with N pack tokens (Beasts pack), 1920x1080 window, 3 runs each (warm-up
plus two rounds, alternated modes), a probe logging every frame, ms after the load completed
(`level_loading_completed`, which starts the sheet's fade):

| Tokens | Mode | First pop | Last pop | Worst frame after completion |
|---|---|---|---|---|
| 10 | doubling | 21-23 | 631-644 | 21.3-21.6 |
| 10 | linear | -155 to -106 | 232-279 | 23.4-28.1 |
| 100 | doubling | 23-28 | 1,236-1,244 | 22.2-22.4 |
| 100 | linear | -743 to -672 | 660-750 | 21.7-23.5 |
| 500 | doubling | 73-88 | 1,558-1,569 | 41.0-59.7 |
| 500 | linear | -6,136 to -5,559 | -27 to -25 (all behind the sheet) | 43.8-55.8 |

The whole load's worst frame (the table's entry frame, 103-154 ms) is the same in both modes. The
machine was shared (another agent's headless shards ran during the 500-token rounds), so frame
numbers are pessimistic. Frame strips of a 100-token load, a capture every 100 ms from the
completion (21 frames, half size), contact sheets `sheet_old.png` and `sheet_new.png` in
`%APPDATA%/TTSim_sysidle/render_jobs/sysidle_pop_strip/` (copied beside the handoff): old, about half
the crowd is already up at the reveal and the rest dribbles in over 0.7 s; new, the reveal shows the
bare table, then one animal, three, seven, fifteen, thirty-one, sixty-three, the rest, each beat
0.2 s after the last. The doubling mode costs the load nothing and shows the whole 1.5 s; the cost
to the player is that the table is bare for the first beat or two.

### Ripple inside each beat (topic tweaks, 2026-11-09; look-pending)

Board perf-look-popin, answer "ripple": the doubling beat stays, but each token after the first beat
pops up to `POP_IN_RIPPLE` = 0.3 of a beat (0.06 s at the 0.2 s beat) before or after its beat's
time, so a beat reads as a soft wave. The offset is `pop_in_jitter(index)`, an integer hash of the
placement index in [-1, 1] (no RNG state: every peer and every run gets the same times). The first
beat (token 0) is not rippled, so the first token still pops at the reveal. The cap holds because
`pop_in_beat_s` fits `(beats - 1 + ripple)` beats in `POP_IN_SPAN_S`: 10 and 100 tokens keep the 0.2 s
beat (the last pop can now land up to 0.06 s later than its beat, at most 0.66 and 1.26 s), 500 tokens
squeeze to 0.1807 s (was 0.1875) so the latest ripple lands at or before 1.5 s. The loader pops in
time order of the rippled delays (`_pop_in_beats`), each pop still a `TokenSpawnQueue` job, so the 4 ms
frame budget holds. `TokenSpawnQueue.pop_in_ripple` (static, 0 = the hard beat) is there for the A/B.

Real load of a saved level with N Beasts-pack tokens (render job `popin.json`, probe `tweaks.gd`,
`tools/render_jobs/local/tweaks/`, copied beside the handoff), 1920x1080 window, four loads per size
alternated ripple, hard, hard, ripple, ms after the load landed:

| Tokens | Mode | First pop | Last pop | Worst frame after landing |
|---|---|---|---|---|
| 10 | ripple | 18, 25 | 639, 644 | 21.7, 24.5 |
| 10 | hard | 19, 19 | 633, 626 | 21.5, 21.2 |
| 100 | ripple | 19, 18 | 1,274, 1,292 | 22.1, 21.5 |
| 100 | hard | 24, 19 | 1,229, 1,228 | 23.7, 22.4 |
| 500 | ripple | 56, 57 | 1,517, 1,544 | 55.7, 56.5 |
| 500 | hard | 52, 55 | 1,525, 1,522 | 52.1, 55.1 |

The worst frame is the same inside the noise (a 500-token beat is a few tens of ms either way; the
table's entry frame is 4-30 ms here), and the last pop moves by at most the ripple (+45 to +60 ms at
100 tokens, nothing at 500). Tokens popped per 100 ms at 100 tokens: hard 1, 1, 1, 3, 3, 7, 7, 15,
15, 31, 31, 63, 63, 100; ripple 1, 1, 2, 3, 5, 7, 11, 15, 24, 31, 45, 63, 81, 100, so the hard
beat's 16/32 token steps become ramps of 8 to 20 over two samples. Frame strip, ripple, 21 frames at
100 ms of a 100-token load (`popin_ripple.jpg`; `popin_hardbeat.jpg` is the hard beat): the animals
now come up as a thickening spray from 600 ms to 1,400 ms, not in blocks; no pop is visible as a
jump. Capturing the strip costs a frame readback (the strip runs' worst frame, 89 and 95 ms, is the
capture, not the pops).

## Ground clipmap (topic clipmap1, cards clipmap1 and clipmap2, 2026-11-09)

The model and switches are in `docs/systems/ground_clipmap.md`. Measured on an RTX 3080 at 1080p,
q4, SSAO and lofi on, six in-run rounds with a plain-second control (drift 0.98 to 1.05), render jobs
`tools/render_jobs/local/clipmap1/` (gitignored; probe `probes/clipmap.gd`):

| Map and view | Per pixel | Clipmap | Delta |
|---|---|---|---|
| Valley 100 ft home | 2.82 to 2.99 | 2.28 to 2.39 | -0.57 to -0.67 |
| Valley zoom 4 / steepest view / zoom 20 | 2.59 to 2.96 | 1.91 to 2.50 | -0.69 / -0.82 / -0.55 |
| Valley full zoom-out, eye view | 0.83, 4.65 | 0.84, 4.62 | 0 (per pixel by design) |
| Valley with a 4 m cliff, home / zoom 4 | 2.92, 3.21 | 2.52, 2.77 | -0.44, -0.52 |
| Badlands terraces 200 ft home / zoom 4 / steepest | 2.63, 2.29, 2.48 | 1.93, 1.38, 1.68 | -0.70, -0.92, -0.85 |

- Memory 32 MB a level (two 2048^2 RGBA8): 64 to 128 MB on 100 and 200 ft maps, up to 160 MB on a
  320 ft map at zoom 4. The compiled-in fallback branch costs 0.24 ms of the ceiling (a baked-only
  material per covered chunk would regain it); the octave rule (a level more than one octave coarser than
  the pixel wants is not used) costs 0.02 ms; anisotropic filtering and the crossfade cost nothing.
- Look against the per-pixel path (mean levels, home to far): 0.1 to 0.45 at the table views, 0.0001
  at full zoom-out and 0.03 at the eye view (both per pixel by design); the largest differences are 1-texel
  shifts on accent rims and pebbles. 1:1 pairs: `docs/plans/handoffs/clipmap1/clipmap_*.jpg`.
- A strip (both passes of 256 x 2048) costs 0.56 to 1.04 ms of GPU when it lies over ground
  (L0 to L3, column and row; the same strip mostly off the map 0.07 ms), all windows' copies 0.1 ms.
  Frame time on a 45 m pan at 6 m/s, vsync off, same path both reads, badlands map: mean 3.11 ms per
  pixel, 2.49 ms clipmap; p99 5.56 and 2.78; max 52 (a hitch in the first run) and 4.33. A trace
  with vsync on showed 2 ms steps in the world viewport's GPU time with nothing changing: the GPU's
  clocks follow its load under a frame cap, so a pan timing needs vsync off.
- Edits: a 6 m cobblestone dab on the 200 ft map is correct in the next frame (the hole; the live blend
  inside it) while the stale windows alone show none of it; the patch rebake finishes 324 to 542 ms
  after the edit (250 ms of that is the quiet wait). The rebaked cobble reads a little softer than the
  per-pixel one at home (L1 and L2 are 100 and 50 texels per meter).

### Patches, parts and idle strips (card clipmap4, 2026-11-09)

200 ft badlands terraces map with a meadow band (looked), clipmap forced on in authoring, home view,
wind frozen, vsync off; the same job before and after (`tools/render_jobs/local/clipmap4/`, gitignored).
Each event is a stroke of 20 dabs (one a frame) through the AuthoringEditor, watched until the
clipmap, scatter and look are quiet; the world viewport's GPU ms per frame (strip GPU is separate).

| Event | Strips (texels rendered) | Whole rebakes | World GPU mean / p95 / max |
|---|---|---|---|
| Paint 20 dabs (cobble), before | 48 (50.3 M) | 2 (stroke end, regrowth restamp) | 3.46 / 4.21 / 4.82 |
| Paint 20 dabs, after | 17 (15.7 M) | 0 (2 patches) | 3.34 / 3.87 / 4.17 |
| Clear 20 dabs (regrowth restamp), before | 30 (31.5 M) | 1 (restamp) | 3.34 / 4.01 / 4.63 |
| Clear 20 dabs, after | 22 (19.9 M) | 0 (2 patches) | 3.38 / 4.21 / 4.34 |

Baselines (settled, before each event) 3.17 to 3.48. Strip GPU per frame: a part (4 tiles, both
passes) 0.34 to 0.63 ms, against 0.56 to 1.04 ms for a whole strip in clipmap1 (another session). The
settled clipmap against the per-pixel truth (on/off/on2 grabs, STILL mean): 0.224 and 0.227 levels after
both events, the same as before; mid-patch 0.226 and 0.227 (the hole shows the live ground, no stale
patch). Memory at zoom 4: windows only at rest (96, 128, 160 MB on 100, 200, 320 ft maps), plus 24 MB of
strip viewports while drawing, freed 2 s after the last strip (before: 48 MB held for the map's life;
a full-length 3D strip viewport is 12 MB alone, 2 MB of it the render target). A remake costs 2.7 to
4.3 ms of CPU with no frame-time step.

Skirt clipmap (item 3, not built): same map, six rounds, first discarded, drift 0.996 to 1.056. Home:
skirt hidden +0.01 ms, skirt on a flat lit material +0.01 (the skirt costs nothing measurable there).
Full zoom-out: base 1.63 ms; skirt hidden -0.37 (its whole cost, depth and color, the ceiling); skirt
on a flat lit StandardMaterial3D +0.08 (dearer than its own shader, whose outer part is shadowless);
map chunks on the flat material -0.36; clipmap read off -0.02. A baked read still draws the skirt's
geometry and lights it, so it cannot reach the 0.3 ms bar there; a coarse level for the map at far
zoom would save at most part of the 0.36 (the clip read cost about half of the per-pixel premium over
flat at home). Not built.

## Cold first open of a new map (topic coldopen, 2026-11-09)

The first open of a new 100 ft temperate forest map with core's baked surface maps deleted.
Measured with the open trace (`utils/open_trace.gd`, off unless `--boot-trace-cold=<biome,size,
landform,seed>` is passed with `--boot-trace`): a fresh process per run, windowed 1920x1080 on an
RTX 3080, the title idles 10 s, `--boot-trace-clear-cache` deletes core's cached maps at the title
(`SurfaceCache.remove_library`), the dialog opens, 1 s on it, Create with
temperate_forest_summer_s1, valley, seed 1234. Two worktrees in their own user folders, arms
alternated per round, round 1 of each arm dropped (a dev run skips GraphicsWarmup, so the first
windowed run in a user folder is shader-cold: 9.1 s to the sheet, frames up to 4 s). Times are ms
after Create, three measured rounds per arm (over six runs of the new arm, including two from an
earlier round: sheet 2480 to 2630 in five, settled 5807 to 5952; the over-100 ms row leaves out
the outlier run).

| Stage | Before | After |
|---|---|---|
| Dialog's first frame (after the request) | 2790 to 2836 | 158 to 160 |
| Authoring scene built (the entry frame) | 784 to 801 (a 928 to 944 ms frame) | 205 to 224 (a 274 to 296 ms frame) |
| Ground's surface maps ready | 3154 to 3177 | 1601 to 1691 |
| Map built | 3493 to 3515 | 1864 to 1958 |
| Paint swatches warmed | 8135 to 8158 | 1982 to 2075 (at once) |
| Sheet dropped | 8165 to 8188 | 2556 to 2630; one run 4363 |
| Cover settled, lane idle | 11481 to 11496 | 5885 to 5952; one run 7712 |
| Frames over 100 ms in the open | 6 to 7, 2548 to 2629 ms | 5 to 6, 1490 to 1570 ms |
| Bakes (lane, main thread) | 53 (6.4 s), 10 (2.0 s) | 32 (2.1 s), 0 |

What was cut:

- **Pictures never bake.** The 31 Paint swatches and the biome pictures' ground colors were made
  from baked albedos: the sheet waited about 4.4 s for 31 BC7 bakes on the serial lane, and the
  dialog's first frame baked 10 albedos on the main thread (about 2 s). They now come from the
  map's decoded file (`SurfaceStore.picture_image`, `decode_picture`), within the compression's
  error: a swatch at most 3 levels apart (39 core albedos), a mean color at most 0.002.
- **Swatches decode on workers** (`SwatchTextures.warm_start`, a WorkerThreadPool group task
  started at the open's start; `warm_finish_async` polls it, never blocks).
- **The dialog bakes its place's ground ahead** (`NewMapDialog._prebake_ground`, PRIORITY_AHEAD,
  a frame after it is built and again on each pick): the 1 s on the dialog is 1 s of the ground's
  bakes done before Create.
- **The dialog's biome pictures paint deferred** (`BiomeThumbnail.strip(deferred)`, through
  `SurfaceWait.later`), so the first frame shows the dialog.

What is left, worst first (main-thread frames of the final code):

- 470 to 490 ms: the frame after "open: biomes prepared", the authoring panel and the palette's
  asset loads (47 ms headless, so mostly GPU-side uploads). One run of six had 2363 ms here,
  cause not found (no bakes on the main thread in that run; the lane's numbers were normal).
- 281 to 315 ms the sheet's own frame, 274 to 296 ms the entry frame, 257 to 272 ms "load: ground
  created".
- The lane after the sheet: 3.3 s to the cover with the remaining 32-map lane (2.1 s of
  compression, plus decode 270, hash 37, write 185 ms that could run beside the compression on
  another worker; the compression holds `compress_lock`).
- The recipe step took 417 to 439 ms in the final runs against 143 to 177 ms in two earlier runs
  where the swatch workers started later: the workers overlap the recipe. The sheet came out the same
  (2480 to 2567 ms then), so the start point is a wash; untried: starting them after the recipe.
- Not measured here: an exported build (GraphicsWarmup runs there), and the library serve at boot
  (368 ms headless, before the title).

## Cold driver cache, the intermittent compiler crash and the level-entry frame (card painter-compile-crash, 2026-11-16)

Evidence: `D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final33_compile_crash/` (`notes.md`,
`runs/summary.csv`, one folder per run, `jobs/run_cold.ps1`). RTX 3080, NVIDIA 32.0.16.2124, the exported release
build (Vulkan 1.4, Forward+; it is NOT D3D12), lane held, one process at a time.

**Making a cold run on demand without deleting anything.** The NVIDIA driver cache is global and keyed by shader
content, not by exe path: 50 copies of one export at new paths were warm after the first runs. The driver reads
`__GL_SHADER_DISK_CACHE_PATH` for Vulkan on Windows: pointing it at an empty folder per run (and
`__GL_SHADER_DISK_CACHE_SKIP_CLEANUP=1`) gives a truly cold driver cache (42 to 62 MB of entries written per run), the
shared cache untouched. A fresh Godot user folder per run (a levels + `settings.cfg` template) makes Godot's own
caches cold. `jobs/run_cold.ps1` does both, runs the job through the `override.cfg` autoload and records exit codes.

**The crash.** Not reproducible on demand. Painted 2 of 51 on the shared driver cache, Classic 0 of 38, cold or
seeded private driver cache 0 of 66; both crashes were in the first ten runs of a new build, in the first-launch
GraphicsWarmup's COMPILE phase 8 to 10 s after launch (before PainterWarmup starts), and 47 clean Painted runs followed on the shared cache. The
Painted-only reading is not supported (Fisher p about 0.3). WER keeps one bucket per fault module and offset, so only
the earlier campaign's crashes are in the event log. Raising `threading/worker_pool/max_threads` to 64 did not raise the rate.
No speculative change was made. If it returns: the probable cause is a driver race in concurrent pipeline compiles
(the engine's pipeline compiles on the WorkerThreadPool, also the family of the `Invalid Task ID` race in
painter.md "Warm-up"); first try fewer WorkerThreadPool threads (`threading/worker_pool/max_threads`) with the
harness on a build whose shaders changed (the first runs of a new build are where both crashes sat).

**The level-entry frame.** On a cold driver cache the first play of a level has one frame of 1.1 to 1.5 s: the frame
the loader's last step ends in (trees installed, +72 surface and +40 specialization pipelines compiled). Painted
(n = 41 fresh and seeded-by-title runs) 1143 to 1548 ms; Classic (13) 1075 to 1141 ms; on a warm driver cache Painted
199 to 226 ms (51 runs) and Classic 178 to 203 ms (38). The frame is the engine compiling the real level's draws,
which the warm-ups' one-triangle samples do not cover, in both looks; it ends under the loading overlay's last
image. A driver cache that has seen any level removes it (seeded from a Classic level run: 197 to 218 ms). The
earlier "700 to 1200 ms after the cover lifted" was not reproduced in any of the 66 cold runs. Fixed by card
painter-level-entry, below.

**The level-entry frame, found and fixed (card painter-level-entry, 2026-11-18).** Evidence:
`D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final34_level_entry/` (`notes.md`, `runs/summary.csv`,
`jobs/`). The earlier reading (the frame the loader ends in, "the engine compiling the level's real draws") was wrong
on both counts. A per-frame log with the draw span (`RenderingServer.frame_pre_draw` to `frame_post_draw`) and a diff
of the visible geometry signatures placed it: one DRAW frame of 1.2 s (forest) and 0.7 s (taiga) about 0.28 s AFTER the
cover lifted (the loader flag is false from the lift), with only +2 surface and +1 specialization pipelines in the
counters, in both levels, in the editor binary with `--warm-graphics` and in the export. What first drew in that frame
was the ground clipmap's strip bake: `GroundClipmapStrips.make` copies the chunks onto the bake shaders
(`authored_ground_bake.gdshader`, `_looked`) in strip viewports of their own, a third of a second after the painted
look landed (the ground's rebake), and the first draw compiles those large shaders' pipelines for the strip's
framebuffer. The first-launch warm-up compiled the two shaders (`get_rid`) but never drew them in a strip-format
viewport. Not the occlusion rebuild (delayed 30 s: unchanged), not the overlay's reveal (2.5 s: unchanged), not the sun
shadows (off: unchanged), not tokens (taiga has none). The fix: `GroundClipmapStrips.warm_viewports()` (four tiny
viewports, a bake shader and pass each, a chunk's vertex layout) drawn by the warm-up's DRAW phase one a frame, so on a
true first launch the compile happens behind the progress bar (DRAW worst frame 323 to 495 ms, the whole warm-up +0.1
s) instead of at the first level's reveal. Exported release build, cold driver cache (private empty
`__GL_SHADER_DISK_CACHE_PATH` per run), a fresh Godot user folder, Painted (before n = 9, after n = 9): the worst frame
after the lift 1226-1335 ms to 40-57 ms; the taiga level in the same session 688-870 ms to 45-63 ms; Classic (3 each)
1112-1279 to 23-28 and 699-773 to 22-24. Cover time (first loading frame to lift) is unchanged: Painted forest
3.40-3.67 s before and 3.37-3.62 s after, taiga 0.53-0.63 s both. Warm driver cache (4 pairs): worst after-lift frame
31-33 and 23-25 ms, cover 3.57-3.65 s and 3.48-3.66 s, nothing changed. Cost: on a cold cache one frame at the start of the
first level's load (behind the loading overlay) grew from about 130 to 480-750 ms (Painted and Classic alike); warm it
is absent. Its cause was not found (not the strip viewports' freeing, not their materials, which the session keeps).

**The exported 60 fps lock** (unexplained): at the title the exe shows vsync mode 0 and `max_fps` 0 and runs at 59 to
60 fps with 21 to 24 ms of process time under vsync modes 0, 1 and 3 alike, while the editor binary runs 320 to 418 fps.
Not D3D12; nothing in the game's scripts differs between editor and export. Next probe: a stock Godot export of an empty project.

## Minimum-spec estimate (topic minspec2, 2026-11-10)

The target (board answer perf-minspec, "1060"): a GTX 1060 / RX 580 / Iris Xe class GPU at 1080p,
60 fps (16.7 ms), with the Low settings and render scale as the levers. Every number below is an
ESTIMATE built from an RTX 3080 (Ryzen 9 5900X); no weak GPU was measured. Treat it as a ranking of
views and levers with honest error bars, not a guarantee. The steps to replace it with a real
capture are in "Measuring on a real weak GPU" below.

**The proxy.** Pinned clocks (`nvidia-smi -lgc/-lmc`) need an elevated shell, which the session did
not have, and the machine has no second GPU (the 5900X has no iGPU), so the proxy is a split instead:
the GPU audit's in-run A/B (`perfaudit_gpu.gd perf`, per-pass timestamps with `--gpu-profile`) at
960x540, 1920x1080, 2560x1440 and 3840x2160 in one run. The 540p row against the 1080p row splits
each view into a fixed part F = t540 - (t1080 - t540) / 3 (vertex, raster, draws, shadow-map
rendering: it does not grow with pixels) and a pixel part P = t1080 - F. The 1060 estimate is
3.5 F + 3.7 P; the Iris Xe estimate 8 F + 9 P. The factors are from memory of public figures, not
checked here (no web access): Time Spy graphics about 17,500 (3080), 4,200 (1060 6 GB), 4,400
(RX 580), 1,400 to 1,900 (Iris Xe 96 EU); 3080 over 1060 is 3.96x in bandwidth, 3.4x in texture
rate, 2.0x in ROP rate, 6.8x in nominal FP32 (about half of Ampere's doubled FP32 is usable), about
3x in raster rate (6 GPCs against 2). Ranges: the pixel factor 3.2 to 4.4 and the fixed one 2.5 to 5
for the 1060; 7 to 12 and 5 to 12 for the Iris Xe, whose shared LPDDR4x memory (about 68 GB/s) and
power limit make it the least certain. AMD and Intel drivers were not seen at all. At 540p small
triangles overshade, so F also holds some raster cost that a weak GPU pays at its fill rate.

**Not texture-bound.** A mip bias of +1 and anisotropic 0 move every view by -0.07 to +0.04 ms,
inside the noise. The frame is pixel shading (the opaque pass: the ground's composite and the sun's
PCF) plus, on filled maps, foliage geometry (the depth pre-pass and the shadow-map render).

Measured (RTX 3080, world viewport GPU ms, defaults: shadows Soft High, Blended cascades, SSAO on,
glow on, lo-fi on, MSAA off, render scale 100 %; drift 0.97 to 1.06 except where noted):

| View | 540p | 1080p | F | P | render CPU | dominating passes at 1080p |
|---|---|---|---|---|---|---|
| f100 home (new 100 ft map) | 0.93 | 2.57 | 0.38 | 2.19 | 0.35 | opaque 1.51, pre-pass 0.59 |
| f100f home (100 ft, filled to 255) | 1.61 | 3.95 | 0.83 | 3.12 | | |
| f200f home | 2.16 | 4.79 | 1.28 | 3.51 | | |
| f320f home | 2.19 | 4.52 | 1.41 | 3.11 | | opaque 1.76, pre-pass 1.63, sun shadows 0.43 |
| f100 zoom 4 / zoom 20 / full zoom-out | 0.70 / 1.20 / 0.96 | 2.09 / 2.68 / 2.24 | 0.24 / 0.71 / 0.53 | | | |
| f320f zoom 4 / zoom 20 | 1.39 / 2.74 | 3.61 / 5.35 | 0.65 / 1.87 | | 1.73 at zoom 20 | |
| f200f full zoom-out (drift up to 1.15) | 2.60 | 5.00 | 1.80 | 3.20 | 2.11 | opaque 2.45, pre-pass 1.52, shadows 0.34 |
| f320f full zoom-out | 4.65 | 7.28 | 3.77 | 3.51 | 4.31 | opaque 3.48, pre-pass 2.46, shadows 0.73 |
| f100 eye view (forced MSAA 4x) | 1.77 | 3.79 | 1.10 | 2.69 | 0.41 | opaque 0.96, transparent 0.92, pre-pass 0.61, shadows 0.56 |
| f100 home, rain 1.0 and wind | 0.93 | 2.62 | | | | as dry (2.63): rain costs nothing measurable |

At the f320f full zoom-out 5.45 M primitives in 4,942 foliage chunks are visible and 2.44 M cast;
hiding the foliage takes the view from 7.28 to 3.09 ms and its render CPU from 4.31 to 0.35 ms.

Estimated 1080p GPU ms (1060 class, with the range from the factor ranges; Low here is Shadows Soft
Low (q2), Unblended cascades and SSAO off, the cheapest set that keeps the look's structure):

| View | 1060, defaults | 1060, Low | 1060, Low + FSR 75 % | Iris Xe, defaults | Iris Xe, Low + FSR 75 % |
|---|---|---|---|---|---|
| f100 home | 9.4 [8.0-11.5] | 6.1 | 4.4 | 23 [17-31] | 10.5 |
| f100f home | 14.5 [12.1-17.9] | 10.4 | 7.4 | 35 | 17 |
| f200f home | 17.5 [14.4-21.9] | 12.9 | 9.4 | 42 | 22 |
| f320f home | 16.4 [13.5-20.7] | 11.4 | 8.7 | 39 | 20 |
| f100 zoom 4 / zoom 20 / full zoom-out | 7.7 / 9.8 / 8.2 | 4.8 / 6.6 / 6.2 | | 19 / 23 / 20 | |
| f320f zoom 4 / zoom 20 | 13.2 / 19.4 [15.8-24.7] | 9.5 / 13.4 | | 32 / 46 | |
| f200f full zoom-out | 18.1 [14.7-23.1] | 13.6 | 10.6 | 43 | 25 |
| f320f full zoom-out | 26.2 [20.6-34.3] | 20.4 | about 17 | 62 | about 40 |
| f100 eye view | 13.8 [11.4-17.3] | 8.4 (with Foliage edges Fast) | | 33 | |
| f100 home in rain | 9.6 | 6.3 | | 23 | |
| f100 home, 100 tokens | 12 to 14 | 8.7 to 10.7 | | 30 to 34 | |

- **A 1060 holds 60 fps at the shipped defaults only on standard maps.** Filled maps at home and
  every filled full zoom-out miss at defaults (14 to 26 ms). Low brings every view under 16.7 ms
  except the filled 320 ft full zoom-out (20 ms), which with FSR 75 % reaches about 17 ms (Low and
  FSR 75 % summed there, 7 % taken off as the f200f pair measured): the worst case on the list. The
  RX 580 should land near the 1060 (Time Spy within 5 %), unverified.
- **Iris Xe misses 60 fps everywhere at defaults** (19 to 62 ms) and reaches it only on standard
  maps at Low with FSR 75 %; filled maps need Low and FSR 50 % (about 15 ms at f200f home, Low and
  FSR 50 % not measured as one configuration) and the filled full zoom-out stays near 30 fps.
- **Tokens:** 100 pack tokens on the f100 home view cost 0.73 to 1.25 ms of GPU on the 3080 (the
  token sweep, `perfaudit_tokens.gd`, ran under vsync, so its absolute GPU ms may sit at lower
  clocks; the low end is its ratio applied to the pinned base) and 0.83 ms of render CPU; 100 avatars
  0.62 to 1.08 ms and 0.16 ms. On a 1060 that is about 2.6 to 4.6 ms.
- **CPU:** the render CPU (draw-list build) is 0.35 ms at the f100 home and 4.31 ms at the f320f
  full zoom-out on the 5900X; a min-spec CPU at 1.6 to 1.8 times that is 7 to 8 ms at the worst
  view, under the GPU's 20 to 26 ms, so the GPU binds first. Game-logic CPU was not measured here.
- **VRAM fits:** Godot's counters read 949 to 1,085 MB in play (textures 833 to 947, buffers 47 to
  68; 703 MB at the title), plus what the driver keeps, which they do not count. A 3 GB card fits
  with room, and the Iris Xe needs it from shared system memory (8 GB dual-channel laptops are fine).

**Levers** (delta ms against the defaults in the same run; the 1060 column is the 3080 delta times
3.7, the pixel factor, since every lever below acts on shaded pixels except where noted):

| Lever (player setting) | f100 home | f320f home | f320f full zoom-out | f100 eye | 1060 weight at home | Visible? |
|---|---|---|---|---|---|---|
| Shadow quality Soft Low (q2) | -0.51 | -0.61 | -0.54 | -0.60 | -1.9 to -2.3 | softer penumbra steps |
| Hard shadows (q0) | -0.67 | -0.72 | | | -2.5 to -2.7 | hard edges |
| Unblended cascades | -0.35 | -0.58 | -0.62 (casters 4,012 to 1,876) | -0.44 | -1.3 to -2.1 | seams; far-tree shadows drop at low pitch (camerarig-3) |
| Single cascade | -0.41 | -0.70 | | -0.96 | -1.5 to -2.6 | blurrier near shadows |
| Sun shadows off | -0.77 | -1.21 | -1.49 | | -2.8 to -4.5 | yes, strongly |
| SSAO off | -0.29 | -0.55 | -0.82 | -0.32 | -1.1 to -2.0 | contact darkening goes |
| Glow off | -0.20 | -0.22 | | | -0.7 to -0.8 | the bloom on lit water and highlights |
| Render scale FSR 85 % | -0.47 | -0.71 | | | -1.7 to -2.6 | slight softening |
| Render scale FSR 75 % | -0.82 | -1.19 | -1.23 | -1.04 | -3.0 to -4.4 | soft at 1080p |
| Render scale FSR 50 % | -1.50 | -2.21 | | | -5.6 to -8.2 | blurry |
| Foliage edges Fast (eye view) | | | | -0.61 | -2.3 | cutout edges in the eye view |
| Low (q2 + Unblended + SSAO off) | -0.89 | -1.36 | -1.56 | | -3.3 to -5.0 | as its parts |
| Low + FSR 75 % | -1.37 | -2.10 | | | -5.1 to -7.8 | as its parts |
| MSAA (Settings) | | | | +0.02 | 0 | the eye view forces 4x anyway |
| Ground clipmap off (per-pixel ground) | +0.65 | +0.28 | | | the clipmap saves 1.0 to 2.4 | none (pixel-identical bake) |
| Mip bias +1, anisotropic 0 | -0.07 to +0.04 | | | | none | |
| Lo-fi off | +0.02 | -0.02 | | | none | |

- **SSAO costs more than its own pass.** The SSAO pass is 0.10 ms, but with SSAO on the depth
  pre-pass also writes the normal-roughness buffer: SSAO off takes the pre-pass from 0.57 to 0.45 ms
  at the f100 home and from 2.46 to 1.91 ms at the f320f full zoom-out. That part is bandwidth, where
  the 1060 is 4x slower.
- **The sun's PCF is the largest single default cost** (Soft High against Soft Low: about 2 ms on a
  1060 at home); its shadow-map render is geometry and only matters on filled maps (0.43 ms on the
  3080 at the f320f home, 0.73 ms at its full zoom-out).
- **Foliage geometry rules the full zoom-out** of filled maps: F is half the frame there, so render
  scale buys less (FSR 75 % saves 17 % at the f320f full zoom-out against 26 % at home).

**What a weak-GPU player gets by default.** No quality tier and no detection exist: nothing reads
the adapter (`RenderingServer.get_video_adapter_name` has no caller), and without a `settings.cfg`
`apply_startup_graphics_settings` returns early, so the first run uses the project defaults listed
above (plus the ground clipmap at 5 levels, water Medium, anisotropic 2x). That is the 9 to 26 ms
column on a 1060 and 19 to 62 ms on an Iris Xe. Every lever in the table is a separate Settings row;
a player must know to pick four of them. Board questions (open): an automatic first-run pick (a GPU
name list, or a short measured benchmark reusing `minspec.gd`'s machinery), what a Low preset holds
(Unblended cascades drop far-tree shadows), the eye view's forced MSAA 4x, and a render scale default
below 100 % for weak GPUs.

**Fix not made, next card.** No change here is both invisible and worth its risk. The best invisible
lever is a baked-only ground material: the clipmap's composite read compiled without the per-pixel
layer blend (the `CLIP_ONLY` measurement define) saves 0.23 to 0.31 ms on the 3080 at the f100
views and 0.19 to 0.26 at the f320f ones (about 0.8 to 1.1 ms on a 1060), the blend's registers
alone, since every pixel at those views already reads the bake. Shipping it needs a twin material per
terrain chunk, swapped per chunk only where the bake covers the whole chunk (the window's valid
rect, steep faces, the hole, octave and far rules) and kept in step with the shared material's
uniforms; the `clip_ctrl` twin with the blend kept measured -0.02 to +0.07, so the twin itself is
free.


## Quality presets and the first-run pick (topic autoquality, 2026-11-10)

The board answer perf-weak-gpu-defaults ("auto"): a weak-GPU player who never opens Settings should
still get about 60 fps. Built: a Quality row in Settings > Graphics (High, Low, Lowest over four
existing rows; Custom when they match none), a first-run pick that measures the GPU behind the title
and chooses the preset, a Re-detect button, and an Eye view smoothing row. The pick was built behind a
project setting (`tt_sim/graphics/auto_quality`, default false) and is SHIPPED ON since 2026-11-10 (board
perf-look-quality-low: ship; `[tt_sim] graphics/auto_quality=true` in `project.godot`). Model:
`docs/systems/graphics_quality.md`. All numbers from an RTX 3080 at 1920x1080 (editor binary, lane
held, `perfaudit_gpu.gd perf` in-run A/B, drift 0.97 to 1.06); no weak GPU was measured.

**What Low holds, chosen by measurement** (delta GPU ms against the defaults in the same run; look:
mean absolute difference over the frame against High, then the share of pixels moved by more than 8
of 255, `aq_imgdiff.gd`):

| Lever set | f100 home | f200f home | f200f full zoom-out | look at home (f100 / f200f) |
|---|---|---|---|---|
| SSAO off | -0.27 | -0.67 | -0.57 | 0.19 / 0.30, 0.1 / 0.7 % |
| SSAO + Unblended (Low) | -0.61 | -1.07 | -0.97 | same as SSAO alone at home and at pitch 25 |
| SSAO + Soft Low (q2) | -0.81 | -1.07 | -0.98 | 0.48 / 0.70, 1.7 / 2.2 %: a fine hatch in the penumbrae |
| SSAO + Hard | -0.91 | -1.13 | | 1.03 / 1.67, 5.3 / 10.2 %: hard edges |
| minspec2 Low (q2 + Unblended + SSAO) | -0.87 | -1.29 | -1.14 | as q2 |
| FSR 75 % alone | -0.79 | -1.32 | -0.90 | |
| minspec2 Low + FSR 75 % | | -2.19 | | |
| SSAO + q2 + FSR 75 % / SSAO + FSR 75 % | | -2.04 / -1.78 | -1.61 / | |

Unblended cascades halve the shadow casters (954 to 465 at the f200f home) and were pixel-identical
to Blended at the home pitch and at pitch 25 on both maps: the far-tree shadow drop of 2026-11-02
(lighting-and-environment.md) did not show. So Low keeps Soft High shadows and drops the cascade
blend and SSAO; Soft Low buys another 4 to 6 % for a visible hatch and Hard for 5 to 10 % of the
pixels, neither worth it.

The verdict run (full-size captures, same run, delta against High):

| View | High | Low | Lowest | Low look | Lowest look |
|---|---|---|---|---|---|
| f100 home | 2.269 | 1.705 (-24.9 %) | 1.183 (-47.9 %) | 0.18, 0.15 % | 1.84, 6.5 % (1.4 % > 24) |
| f100 full zoom-out | 1.951 | 1.578 (-19 %) | 1.255 (-36 %) | 0.85, 2.7 % | 1.96 |
| f200f home | 4.541 (two reads 4.483 / 4.599) | 3.558 (-22.6 %) | 2.567 (-44 %) | 0.30, 0.8 % | 3.09, 13.4 % (3.4 % > 24) |
| f200f full zoom-out | 4.470 | 3.564 (-20.4 %) | 2.938 (-34 %) | 1.49, 7.0 % (3.1 % > 24; +1.1 brighter) | 4.20, 16.7 % |
| f200f pitch 35 / 55 | | | | 0.43 / 0.44, 1.4 / 1.5 % | |

Read: Low is indistinguishable from High at the home views; at the full zoom-out of the filled map
some forest floor between trees reads a little brighter and flatter (the AO's contact darkening goes),
the one place the board should judge. Lowest keeps the painterly masses and has no artifacts; flowers,
grass and the dirt slope are a little softer at 1:1. Captures (downscaled for the board):
`D:/dev/tabletop/docs/review_board/decisions/img/autoquality_{f100_home,f100_far,f200f_home,f200f_far}.jpg`
(High | Low | Lowest, half size) and `autoquality_{f200f_home,f200f_far}_crop.jpg` (1:1 center crops).

**On a 1060** (minspec2's factors on these deltas): Low takes the f200f home from about 17.5 to 13.6
ms and Lowest to about 10; the filled 320 ft full zoom-out stays the worst view (about 17 at Lowest).

**The bench and its calibration.** `QualityBench` (a fixed forest at the window's size, median GPU
ms of at least 30 frames after a 500 ms ramp, vsync off) at the title:

| Scale (pixels per axis) | runs (ms) | predicted f200f home (x 2.28) | pick |
|---|---|---|---|
| 1 (1920x1080) | 2.056 / 2.152 / 2.208; 2.084 / 2.097 / 2.071 cold; 2.114 / 2.328 / 2.336 after 150 s of load | 4.7 to 5.3 | High |
| 1.9 | 6.449 / 6.713 / 7.070 | 14.7 to 16.1 | Low |
| 2 (3840x2160) | 6.992 / 7.261 / 7.181 cold; 8.0 to 8.4 warm | 15.9 to 19.1 | Low |
| 3 | 14.767 / 14.891 / 16.478 | 33.7 to 37.6 | Lowest |

Run-to-run noise 3 to 7 %, heat up to +15 %. `GAME_PER_BENCH` = 4.757 / 2.084 = 2.28 (f200f home and
the bench in one run); at 4K the game measured 14.49 against a prediction of 15.9 to 16.6, so the
prediction errs toward a lower preset. The emulation (`--quality-bench-scale`) picks High, Low and
Lowest at 1, 2 and 3, as a card 1x, about 3.5x and about 7x slower than the 3080 should get. The first
bench of a launch takes 2.9 s of wall time (meshes built on a thread), later ones about 1.5 s.

**Eye view smoothing** (minspec2's open question 3). The eye view's forced MSAA 4x costs 0.90 of 3.65
ms at the f100 eye view (25 %; about 3 ms on a 1060), more than Foliage edges Fast (0.61). Off moves
2.2 % of the pixels by more than 8 (stepped edges on trunks, conifers and leaves; acceptable, not
invisible). It is now a row, default on, and not part of the presets: Low alone brings the eye view
near 8.4 ms on the 1060 estimate. Capture: `autoquality_eye_aa_crop.jpg` (on | off, 1:1).

**Launch cost** (exported debug builds, true cold: a fresh user folder and a fresh NVIDIA shader
cache per run, `--boot-trace-idle=34` so the trace covers the pick; before = main 8e943a57, after =
this branch with the flag on, off = this branch as committed). Two sessions, arms alternated, n 4
each:

| Session, arm | title drawn (ms) | worst frame (ms) | frames over 100 ms (their total) |
|---|---|---|---|
| 1, before | 4608 / 4784 / 4569 / 4664 | 317.8 / 331.1 / 320.1 / 319.0 | 7 / 8 / 9 / 9 (1369 to 1583) |
| 1, after | 4718 / 4563 / 4597 / 4513 | 320.5 / 319.8 / 318.2 / 328.2 | 9 / 7 / 9 / 8 (1365 to 1583) |
| 1, off | 4658 / 4687 / 4559 / 4527 | 319.9 / 308.3 / 315.0 / 333.2 | 9 / 9 / 8 / 8 (1447 to 1630) |
| 2, before | 4551 / 4548 / 4569 / 4572 | 315.5 / 329.4 / 322.3 / 326.4 | 9 / 9 / 7 / 8 (1351 to 1668) |
| 2, after (compile-quiet bench) | 4576 / 4520 / 4562 / 4609 | 336.2 / 317.4 / 321.8 / 327.8 | 8 / 8 / 9 / 7 (1340 to 1562) |

No difference: the worst frame is the warm-up's DRAW (about 320 ms) in every arm, and no bench
frame is among any run's 12 worst (the 12th is 67 to 78 ms). The pick starts 1.5 s after the
warm-up ends (about 25 s after the process start on a first launch) and takes about 2.5 s. It picked
High in all 8 runs. Flag off loads nothing (771 of 962 scripts at the end, as main's 771 of 957;
with the flag on 775).

**The first-run bench read high, and the fix (autoquality round 2).** In those launches the bench
read 2.74 to 3.09 ms against 2.06 to 2.34 in the editor-run render jobs (about +35 %). Logged per
run (the pick's `quality: pacing` mark, nvidia-smi every 250 ms from the runner):

- The sampled frames take 14.0 ms (two refreshes of the 144 Hz display) in every exported run,
  with vsync reported off (0), the frame cap 240 or 0, the idle throttle released, focused or not,
  and also with `display/window/vsync/vsync_mode=0` set from the start in an override.cfg. The
  editor binary's render jobs run the same bench at about 4 ms frames. So the pacing comes from
  outside the game (the driver or the compositor for this exe); the game cannot turn it off.
- With 2.5 to 3 ms of GPU work per 14 ms frame the GPU sits at 21 to 40 % load; its clock was 210
  to 675 MHz through most of a bench (the 3080's working clock is about 1785 to 1900 MHz).
- No pipeline compiled while it sampled (0 restarts of the compile-quiet gate).

Fix in `QualityBench`: the frame cap is lifted (`Engine.max_fps` 0, put back after), the ramp lasts
until its GPU times stop falling (`settled()`), and after 20 ramp frames, when the frame time is at
least 1.5 times the fastest GPU time seen, it adds up to 5 viewports drawing the same world so the
GPU's work fills the paced frame (`extra_load()`; none on an unpaced frame or a GPU that already
fills it, one more on a GPU about 3.5 times slower). The bench takes about 0.3 s longer.

Bench ms at 1920x1080, RTX 3080 (exported debug build, true cold, n 4 each):

| Run | before the fix | after the fix | load viewports |
|---|---|---|---|
| exported first launch (where the pick runs) | 2.74 / 2.83 / 2.88 / 2.91 / 2.92 / 3.06 / 3.08 / 3.09 | 2.46 / 2.47 / 2.50 / 2.51 | 4 to 5 |
| exported second launch (warm caches) | 2.89 / 2.89 / 2.92 / 2.92 | 2.54 / 2.57 / 2.57 / 2.60 | 5 |
| editor render job (unpaced, about 4 ms frames) | 2.06 to 2.34 (median about 2.1) | | 0 |

The fix takes 12 to 15 % off the exported reading. It is still 17 % (first launch) to 21 % (second)
above the editor's, not inside the 10 % target. The rest is not explained by the graphics clock
alone: one logged second launch sampled at 1785 MHz and still read 2.89. With the extra viewports the
GPU's work is about 90 % of the frame. A memory clock held below P0, or the extra viewports sharing
caches, are guesses that were not checked.

`GAME_PER_BENCH` stays 2.28, calibrated against the editor's unpaced bench. A card near a threshold
has no idle time in its frame (its GPU fills the paced frame without help), so it reads near the
unpaced cost; recalibrating to the exported 3080 reading (4.757 / 2.49 = 1.91) would predict such a
card 17 % fast and hand it High when it cannot hold 60 fps. On a fast card the residual only leans
the pick toward Low, which is the cheap error: Low looks like High at the home views. The one
constant flips if the board prefers the other error.

Emulation on the export (before the last change to the load probe; `--quality-bench-scale`): scale
1 read 2.60 / 2.84 and picked High, scale 2 read 7.18 / 7.28 and picked Low, scale 3 read 14.48 /
14.72 and picked Lowest. The final code was not re-run at scales 2 and 3, where it now adds one
load viewport.

The bench's first frame takes 77 to 93 ms in exported launches: 8 surface and 6 specialization
pipelines compile at its first draw on the main thread despite the threaded precompile. With the
load viewports, frames are about 38 ms. All of this is behind the static title and under 100 ms.
Launch watch with the final code (n 4, alternated): before, the title was drawn at 4506 to 4697 ms,
the worst frame was 316.5 to 330.8 ms and 8 to 10 frames went over 100 ms. After: 4490 to 4732,
313.1 to 332.1 and 8 to 9. No regression.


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

## Terrain core in authoring (card terraform-p2-parity, 2026-11-23)

The phase 2 bar bench with the switch `tt_sim/terrain/core` off (today's tools) against on (the tools on
primitives), main dc0c9783 ("terra 11 path seams"), before the flip. Windowed 1920x1080, vsync off, lane
held, after the quiet check (no other Godot or Blender process at 07:38). One process, six arms interleaved
off 1, on 1, on 2, off 2, off 3, on 3, each a new 320 ft temperate forest hilltop (seed 1234) driven through
the real tools (job `bench.json` and probe `bench.gd`, copied to
`D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/terraform_p2_parity/job/`). Frame = the main
thread from post_draw to the next pre_draw (the bars' "game ms"); held = the frames with the brush pressed;
core = `TerraBridge.last_held_usec` (the held edit and its synchronous derive), bridge = its diff, row writes
and queue. Per row the three runs, off then on.

| Row | Off (runs 1 / 2 / 3) | On (runs 1 / 2 / 3) | On against off |
|---|---|---|---|
| Held raise dry, frame median / p95 | 5.59 / 14.5, 5.82 / 15.6, 4.38 / 10.3 | 6.51 / 14.7, 6.03 / 14.7, 5.45 / 11.1 | worse: +0.2 to +1.1 ms median, p95 equal within 0.8 |
| Held raise dry, held frames over 16.7 ms | 0, 4, 0 | 5, 5, 2 | worse |
| Held raise over a river, frame median / p95 | 6.13 / 13.7, 5.90 / 14.7, 5.23 / 10.9 | 6.89 / 13.7, 6.89 / 13.6, 6.02 / 11.9 | worse: +0.8 to +1.0 median, p95 equal |
| Held core, median / p95 (dry; over a river) | | 1.69 / 2.21, 1.73 / 2.12, 1.37 / 1.70; 1.75 / 2.44, 1.84 / 2.39, 1.45 / 2.05 | design 6 met: under 2 ms median, 3 p95 |
| Held bridge (diff, writes, queue), median | | dry 2.18, 2.00, 1.77; river 1.96, 1.94, 1.79 | core plus bridge 3.1 to 3.9 ms: the plan's 2 ms for both is missed |
| First river release, worst frame (over 33: n) | 32.5 (0), 34.0 (1), 27.8 (0) | 39.6 (1), 36.5 (2), 30.9 (0) | worse by 3 to 7 ms; the release frame itself better (23.2-23.9 against 27.8-31.5) |
| Second river release, worst (n, summed) | 43.9 (2, 85), 55.7 (2, 93), 38.7 (2, 74) | 41.3 (2, 82), 49.5 (2, 86), 38.5 (1, 39) | same or better |
| Ground landed after a release (session ready) | | 22.9 to 28.0 ms | design 6 met (under 0.25 s) |
| Held paint, frame median / p95 | 5.38 / 13.4, 4.96 / 11.4, 4.12 / 7.9 | 7.52 / 14.6, 5.40 / 12.8, 5.19 / 13.0 | worse: +0.4 to +2.1 median, p95 +1.4 to +5.1; on's worst held frame 72-99 ms (off 20-69) |
| Held paint, core median | | 0.54, 0.47, 0.44 | the paint cache holds |
| Path release frame (worst after) | 25.8 (32.2), 22.4 (22.9), 23.7 (24.0) | 11.3 (32.7), 10.9 (29.1), 10.0 (25.3) | release frame better; worst equal |
| Wall placed across the second river, worst (over 33: n, summed) | 155.4 (1, 155), 17.5 (0), 17.5 (0) | 128.1 (4, 489), 151.1 (4, 537), 116.0 (4, 429) | worse: the pad's landing over the river costs four frames of 34-151 ms |

Warm load at 200 ft (a new temperate forest valley, seed 1234, saved per arm, then played from the title five
times per arm interleaved, `load.json`; `perf.gd play`, root to loaded map): off 1,106 / 911 / 1,097 / 915 ms
(the first, cold, 3,229 ms, left out), on 974 / 903 / 979 / 944 / 1,110 ms. Both under today's 1.27 s bar; on
is no slower (median 974 against 1,006). The session's `derive_and_check` overlaps the chunk build.

The press bench (`tools/bench/noblock_bench.json`, three runs, each off then on; min-max over the runs).
After a river release, every press's call is 0-4 ms in both arms; the press's result comes 0.30-0.35 s later
on (save 0.59-0.60) against 0.67-0.88 s off (save 1.06-1.07), and the worst frame is 21-61 ms on against
35-167 off (structure 34-35 against 158-167, settlement 43-44 against 113-120; undo and redo run at once on,
2.5-4.2 ms). After a 20-frame held raise nothing queues: on's worst frames are 10-28 ms for none, structure,
crossing, put out, table, undo and redo (off 3.5-46), settlement 48-55 (off 82-86), fire 45-46 (off 44-47),
save 52-53 (off 52-55). On is better after a river and within a few ms (all under 33) after a raise.

**Verdict.** Not yet no worse than off on every row: the held raise (about +0.8 ms median and two to five
frames over 16.7 ms a stroke against zero to four), the held paint (+0.4 to +2.1 ms median, worst frames
72-99 ms) and the wall placed across a river (four frames over 33 ms, about 0.5 s summed, against one or
none) are worse; the releases of rivers and paths are equal or better, the warm load equal, and the core's own
parts meet design.md 6. The bridge's held work (about 2 ms a frame, mostly the GDScript row writes and the
chunk queue) is the largest single cost to cut.

### The held Smooth by part (card terraform-p3-held-path, 2026-11-29)

The 320 ft meadow hilltop (seed 1234), windowed 1920x1080, vsync off, lane held, six arms interleaved off 1,
on 1, on 2, off 2, off 3, on 3 in one process; each arm a held Raise (radius 4 m, 10 m at 1 m/s, held 3 s)
then a held Smooth over it (radius 4 m, three legs at 2 m/s, held 1 s). Job and probe in
`D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/terraform_p3_held_path/`. Medians per run; parts
are held frames only: core = `TerraBridge.last_held_usec`, its stages `TerraSession.last_held_stages`, snap =
`HeightEditor.last_snap_usec`, sculpt = `TerraSculpt.last_frame_usec`. Other cards shared the machine.

| Row | Off | On, terra 18 (main 6de3279b) | On, terra 19 held tail |
|---|---|---|---|
| Held Smooth frame | 5.61, 5.39, 5.50 (before run); 5.60, 6.10, 6.24 (after run) | 13.89, 14.07, 14.24 | 11.86, 11.93, 12.20 |
| Held Smooth core / derive / compose | | 6.2-6.3 / 5.9-6.0 / 3.04-3.09 | 3.5-3.6 / 3.1-3.2 / 0.06 |
| Held Smooth smooth stage, rules, look | | 1.39-1.41, 0.52-0.53, 0.21-0.22 | 1.51-1.53, 0.53-0.57, 0.25-0.28 |
| Held Smooth snap / sculpt | snap 1.73-1.99 | 2.9-3.3 / 9.9-10.2 | 3.1-3.5 / 7.5-8.0 |
| Held Raise frame | 7.09, 6.58, 6.86; 6.44, 7.54, 7.38 | 9.47, 9.27, 9.41 | 8.98, 8.56, 8.62 |
| Held Raise core / compose / snap | snap 2.4-3.0 | 2.75-2.79 / 1.29-1.34 / 2.4 | 1.71-1.83 / 0.06 / 2.7 |

No held frame over 33 ms in any arm. The held tail took about 2.1 ms off a held Smooth and 0.7 off a held
Raise; the held Smooth is still about 6 ms over off: the snap (about 3.3 ms, budget-bound at
`SNAP_BUDGET_USEC` because every frame's written rect is the bit-changed rect, about 96 by 108 derive
samples, most of it moved by under 0.1 mm), the smooth stage (1.5 ms, each of 25 tiles recomputing the four
passes over its own grown rect), the downstream stages over that wide rect (about 1 ms) and the rest of the
frame (about 4.3 ms on against off's whole 5.6).

Round 2 (terra 20 held snap, same map and strokes plus a held Paint and a river, arms off 1, sync 1, pipe 1,
pipe 2, sync 2, off 2 in one process; job `tools/render_jobs/local/terraform-p3-held-path/bench.json`, kept
beside the round 1 job). Both on arms have the snap filter (`HeightEditor.snap_eps_m` 1 mm, the release
queueing every sample whose bits still differ) and the smooth stage's one set of passes over the region's
bounding rect; "sync" derives each held frame on the main thread (`TerraSession.pipeline_held` false), "pipe"
starts it on the derive's thread and lands it on the next frame (one frame of latency).

| Row (medians) | Off | On, sync | On, pipe |
|---|---|---|---|
| Held Smooth frame | 5.35, 5.32 | 7.38, 7.59 | 5.75, 5.71 |
| Held Smooth core / derive / smooth stage | | 2.73-2.78 / 2.26-2.32 / 0.84-0.87 | 0.54-0.56 / 2.43-2.47 (its thread) / 0.99-1.01 |
| Held Smooth snap / sculpt | 1.67 / | 1.33 / 4.89-5.02 | 1.39-1.40 / 0.56-0.58 |
| Held Raise frame | 6.53, 6.46 | 7.27, 7.16 | 6.62, 6.60 |
| Held Paint frame | 4.18, 3.74 | 4.98, 4.71 | 5.15, 4.75 |
| River held / release frame | 2.05, 1.96 / 10.42, 10.58 | 2.06, 1.96 / 17.01, 15.74 | 2.13, 2.03 / 17.26, 16.45 |
| Smooth / Raise release frame | 11.0, 6.86 / 14.08, 11.69 | 13.75, 14.35 / 14.73, 16.98 | 20.47, 21.69 / 28.89, 23.53 |

No held frame over 33 ms. A held Smooth on is 0.4 ms over off (was about 6.5), a held Raise 0.1. The pipe
arm's release frames are the cost.

Re-bench after one landing took both at the release (`TerraBridge.held` without `lag`) and main's
terraform-p3-arrival merge (arms sync 1, pipe 1, off 1, pipe 2, sync 2): held Smooth off 5.89, sync 7.61 /
7.41, pipe 5.42 / 5.69; held Raise off 7.21, sync 7.14 / 7.27, pipe 6.06 / 6.34; held Paint off 4.51, sync
5.08 / 4.75, pipe 4.67 / 4.60. Release frames: Smooth sync 13.9 / 17.2, pipe 20.0 / 22.6; Raise sync 16.7 /
15.3, pipe 21.6 / 23.4 (round 1, on: 12.2-13.8); river sync 15.8 / 16.9, pipe 16.6 / 16.8 (worst after 16.6-18.9
both); the stone wall across the river's worst frame 49-50 ms in every warm arm, off 47. The single landing
did not move the pipe arm's release. Attribution (a second run with the release frame's parts): the residual
snap drain is 4.8-6.3 ms of the release frame in both arms (`last_release_queued` about 60 x 62 samples),
which is what holds the sync arm over round 1; the pipe arm's release frame spends less in `_process`
(TIME_PROCESS 9.7-11.4 against sync 11.5-13.5) but 9.5-12.3 ms outside it (sync 2.1-6.2), not yet pinned.
(Card terraform-p3-release: that split was wrong. `Performance.TIME_PROCESS` is the longest process time of
the last second, not the frame's; timed per frame, the release frame is all inside `_process`.)

### The sculpt release frame (card terraform-p3-release, 2026-11-30)

Same map, strokes and procedure as above (main 0b211412, terra 20), arms pipe 1, sync 1, off 1, sync 2,
pipe 2 in one process, three runs (job `tools/render_jobs/local/terraform-p3-release/bench.json` in the
topic's worktree, gitignored; rows `%APPDATA%/TTSim_terraform-p3-release/terraform-p3-release_bench.jsonl`).
Each frame is split by marker nodes at process and physics priority -1e6 and +1e6: pre (before the first
callback), phys (the physics ticks), proc (every `_process`), post (deferred calls, frees, server sync), and
the release's code by part (`TerraSculpt.last_end_usec`, `HeightEditor.last_end_usec`,
`TerraEditor.last_land_usec`, `TerraBridge.last_take_usec`).

Attribution, before (ms, two runs): the release frame is 18.9-20.9 of proc in the pipe arm (13.1-14.5 sync),
phys 0-2.5, post 1.2-1.4. Inside it: `end_external` 5.6-8.0, of which the snap drain 4.8-6.9 (17-106 rows
moved: the cost is visiting every row of the queued cells, not moving them); `end_gesture` 5.1-8.8, of which
`compact()` of one edit per held frame plus freeing them about 3 (1300-2000 frames), `edited` (the tools'
refresh) 2.0-2.8 and the document digest 0.15-0.35; and, pipe only, `finish_held` 0.8-5.0 (the take never
waited, 25-80 us: it is the landing of the last pipelined derive, whose snap share the drain then repeats).
The gesture's landing (`doc_heights_diff` 0.15-0.4, `checked_digests` 5.4-5.6) waits for the ground and runs
on a later frame, as before.

Fixes: the release's snap drains on the frames after within `SNAP_BUDGET_USEC` and the ground record is
filled once it has (`HeightEditor.spread_release`); the release's own landings queue without a snap share
(`ending_external`); a gesture folds a held stroke's appends into one edit as they come
(`TerraEditor._fold_append`). Same bits: the plants land where a one-frame drain left them and the derive
is untouched (`test_terra_held_pipeline.gd`).

| Release frame (ms) | Round 1 (on, terra 19) | Before (two runs) | After (two runs) |
|---|---|---|---|
| Smooth, pipe | 12.2-13.6 | 22.6, 22.1; 21.1, 21.0 | 9.4, 9.9 |
| Raise, pipe | | 24.6, 24.0; 20.8, 24.9 | 9.3, 11.2 |
| Smooth, sync | | 15.6, 15.1; 17.1, 17.6 | 7.9, 5.7 |
| Raise, sync | | 15.9, 14.4; 18.8, 15.5 | 8.4, 8.4 |
| Off: Smooth / Raise | | 6.5 / 7.2; 11.5 / 13.1 | 6.5 / 12.3 |

The two frames after the release carry the drain: 7.3-9.1 and 2.8-7.7 ms (the first also lands the
collision tiles, phys about 3). The worst frame after a release is 14.0-15.6 ms in every on arm (the gesture's
landing with its digests, a few frames on; off 18.9-19.2); no frame over 33 ms in any arm. Held frames
unchanged: Smooth pipe 5.59 / 5.37 against off 5.62, sync 7.25 / 7.60; Raise pipe 6.38 / 6.09 against off
6.85, sync 7.11 / 7.36. Still in the release: `edited` 2.1-2.6 ms (`AuthoringController._refresh_tools`,
off pays it too). Seen, not chased: a held frame's physics tick is 2.2-2.3 ms median in some on arms (others
and off 0.33-0.5).

### The stone wall across the river (card perf-wall-river, 2026-11-30)

The held-path bench's wall step (320 ft meadow hilltop, seed 1234, a raise, a smooth, a path and a river
at x = -7 m first; a 10 m stone wall from (-12, 0) to (-2, 0) through `walls.gd place`), windowed, vsync
off, lane held. Every frame recorded post_draw to pre_draw with marker nodes first and last in process and
physics order; the place itself split by part (the same calls as `WallEditor.place`, each timed; arms "1"
timed, "2" the real call). Jobs, helper and rows: `docs/plans/handoffs/perf-wall-river_jobs/` (gitignored,
run from `tools/render_jobs/local/perf-wall-river/`). Not a regression:

- The older "stone wall across it" row (10.7 ms, "Plant landing" above) never held the place frame: its
  recorder (`rec.gd`) skips the first two frames after `begin`, and the wall was placed in the second.
- The place frame is the only one over 33 ms, all of it in `_process`. Of off's 44.9 and on's 49.7-50.0
  ms, 32-33 was `AuthoredWalls.refresh` building the map's wall materials' shaders: the bench placed its
  wall without opening the Wall tool, whose `WallWarmup` builds them (painter-wall-path above), and the
  shaders are freed with each map's materials, so every map builds them again. The rest: the wall's own
  build 3.2-3.6 (`build_one` about 2, the nodes about 1), the editor's `edited` fan-out 4-4.7 off (the
  tools' refresh 1.1, Paint's 1.1-1.8 of it), the scatter request 0.5-1.7, and on the core's wall sync
  8.4-11.8 (`checked_digests` 5.3-5.5 of it: `TerraSession.digests()` hashing every derived array to keep
  the CHECKED six, in `begin_gesture`; the record's `edited` fan-out 2.3-2.9; `digest_for` 0.5 twice);
  about 7 ms of the frame's other process work is not attributed. The frames after it: at most 13.8-15.8
  ms (the pads landing on).
- Fix: the warm-up now starts on the map's first tool refresh (`WallTool.refresh` -> `warm`, under the
  loading screen of the install), so a first wall laid without the tool, or soon after opening it, finds
  its materials made. Nothing a wall looks like changes (`test_painter_wall_path`).

| Place frame, ms (worst frame of the step) | Off | On |
|---|---|---|
| Before (main 46659a51), no Wall tool (the held-path bench) | 44.9 | 50.0, 49.7 |
| Before, the old bench's forest wall (16, 10) to (34, 11), no tool | | 49.6, 48.8 |
| Before, the Wall tool opened first (the user's path) | 16.6 | 20.3 (28.1 timed) |
| After (branch), no Wall tool | 15.3 | 21.2 (20.6 timed) |

Not fixed here. A session's first stone wall still has a 0.96-1.42 s place frame in every run (the first
arm, with or without the tool): the masonry decode is only 55 ms (headless probe), so it is a first use
elsewhere in `WallGeometry.build_one` (the procgen recipe and registry load first, by the headless probe;
not pinned in the game). The core's wall sync could drop most of `checked_digests` (5.3 ms) if the derive's
thread hashed the CHECKED arrays as it settles, so `begin_gesture` reads them (done: card terraform-digests,
under "The flip check" below).

**The session's first wall (card perf-first-use, 2026-11-30).** The procgen structure doors. A headless
probe in a fresh process: `load("res://procgen/graph/structure_registry.gd")` 2,007 ms (its whole web),
`settlement.gd` 33.5 more, then `recipe_for` 0.6, the evaluator 0.0 and `build_one` 3.2-3.3 ms every
time. `BootPrecompile` compiles those doors behind the title, but a door taken soon after it (a render job,
or an author who opens a map at once) stops the worker before it reaches them (they come late in ROOTS), so
the first wall, building or crossing compiled them in its frame. Fix: `BootPrecompile.resume()` starts a
second precompile over the script roots left (`left()`) once the map is in (`WallTool.warm`, the map's first
tool refresh, under the loading screen; not headless). A wall placed while it runs waits only for the door
in flight. Job `wall.json` (a new 320 ft forest hilltop, switch on, the Wall tool opened, a stone wall
(16, 10) to (34, 11); then a second map and its first wall), frames post_draw to pre_draw:

| ms | First map: worst frame of the 4 s after the open | First map: the wall | Second map: the wall |
|---|---|---|---|
| Before | 18.5 | **1,174.8** | 22.1 |
| After (resume at the controller's install) | 31.7 | 124.1 | 24.6 |
| After (resume in `WallTool.warm`, committed) | 18.3 | 133.1 | 21.5 |

So the open costs nothing under the loading screen (the compile is on a worker; one run had a 31.7 ms frame
during it) and the first wall is about 9 times shorter, but **still over 33**: 132.4 of its 133.1 ms is in
`_process` of the place frame (the scatter regenerating), while `WallEditor.place` itself, timed part by
part in the same session state, took 14.4 ms (`walls_refresh` 4.5, `sync_walls` 9.0). The rest is another
first use in that frame, outside the place call; not attributed yet (handoff
`docs/plans/handoffs/perf-first-use.md`).

**Attributed: a bench artifact (card perf-first-wall, 2026-11-30).** The rest was the render job's own
`walls.gd` probe script compiling in the place frame (its first `call`), not the game: loaded alone in the
same session state (a step before the Wall tool opens), `load("res://tools/render_jobs/probes/walls.gd")`
took 107.1 ms. `wall.json` rerun unchanged on main 03d16951 gave the first wall 121.8 ms (in `_process`,
stage "regen", as before); with the probe loaded a step earlier, 20.8 ms and no frame over 25 ms in the
second after. A probe that places the wall itself, loaded at the job's start (`prof.gd`, a marker node after
every scripted `_process`), three fresh processes: 22.3, 22.0 and 21.5 ms, of which `WallEditor.place`
14.7, 14.1 and 13.7 and the frame's other work 7-8 (the second wall 21.1-26.7, place 13.0-13.8; the precompile
had loaded every root by the time the map was ready, in the two runs that checked). So the session's first wall is under 33
with nothing left to warm; the place frame's floor is the place itself (the core's wall sync, about 9 of it
on: perf-wall-river above). The same artifact is the flip check's off "107.5 (the session's first stone
wall)" below and painter-wall-path's 95 ms. The driver now notes a `call` step's first load of its script
on that step's line when it takes 5 ms or more ("[first load of the script: ... ms, in this frame]"): call a
probe once before a recording starts.

### The flip check (card terraform-flip-check, 2026-11-30)

Phase 2's bar bench (top of this section) re-run on main d5bf4929 ("terra 20 held snap", with
perf-wall-river), every flip prerequisite merged, the switch still off by default. Same job, map and
procedure: windowed 1920x1080, vsync off, lane held, no other Godot or Blender process at the start; one
process, six arms interleaved off 1, on 1, on 2, off 2, off 3, on 3, each a new 320 ft temperate forest
hilltop (seed 1234); GPU P8 at the start, P0 1920 MHz at the end. Two rows added after the wall: the release
card's held Raise (10 m at 1 m/s, held 3 s) and held Smooth over it (four legs at 2 m/s, held 1 s), moved to
x -12..0, z -42..-34, clear of the bench's rivers. The on arms run the held path pipelined (the default); the
bridge's held timers (diff, writes, queue) read 0 on that path, and "core" is the main thread's hand-off.
Job, probes and rows: `D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/terraform_flip/job/`.
Before = phase 2's table (main dc0c9783, terra 11), runs 1 / 2 / 3.

| Row | Before, off; on | Now, off | Now, on | On against off now |
|---|---|---|---|---|
| Held raise dry, median / p95 | 5.59 / 14.5, 5.82 / 15.6, 4.38 / 10.3; 6.51 / 14.7, 6.03 / 14.7, 5.45 / 11.1 | 4.71 / 10.6, 4.37 / 10.5, 4.48 / 10.4 | 4.11 / 5.9, 3.92 / 5.9, 4.24 / 6.0 | better: median -0.2 to -0.6, p95 -4.4 to -4.7 |
| Held raise dry, held frames over 16.7 | 0, 4, 0; 5, 5, 2 | 0, 0, 1 | 0, 0, 0 | better |
| Held raise dry, worst frame from the release on | | 16.2, 15.7, 16.7 | **365.5, 372.7, 388.3** | **worse: one frame, the first sculpt of the map (below)** |
| Held raise over a river, median / p95 | 6.13 / 13.7, 5.90 / 14.7, 5.23 / 10.9; 6.89 / 13.7, 6.89 / 13.6, 6.02 / 11.9 | 5.32 / 10.8, 5.20 / 10.5, 5.09 / 10.8 | 4.46 / 6.2, 3.97 / 6.0, 4.52 / 6.2 | better: median -0.6 to -1.2, p95 -4.6 |
| Held raise over a river, worst from the release on | | 32.1, 28.0, 27.6 | 11.3, 10.8, 12.2 | better |
| Held core median / p95 (dry; river) | on 1.37-1.73 / 1.70-2.21; 1.45-1.84 / 2.05-2.44 | | 0.15-0.16 / 0.21-0.22; 0.15 / 0.21-0.24 | the derive is off the main thread |
| First river release frame; worst (over 33) | worst 32.5 (0), 34.0 (1), 27.8 (0); 39.6 (1), 36.5 (2), 30.9 (0) | 29.0, 27.3, 27.4; 29.0, 27.9, 27.9 (0) | 23.9, 24.1, 24.7; 27.4, 26.9, 28.0 (0) | release frame 3-5 ms better, worst equal |
| Second river release, worst (over 33: n, summed) | 43.9 (2, 85), 55.7 (2, 93), 38.7 (2, 74); 41.3 (2, 82), 49.5 (2, 86), 38.5 (1, 39) | 39.6 (2, 75), 37.5 (2, 72), 37.4 (2, 72) | 37.6 (1, 38), 41.6 (1, 42), 37.8 (1, 38) | same; one frame over 33 against two |
| Ground landed after a river release | on 22.9-28.0 | | 31.2-33.1 | under design.md 6's 0.25 s |
| Held paint, median / p95 (worst held; held over 16.7) | 5.38 / 13.4, 4.96 / 11.4, 4.12 / 7.9; 7.52 / 14.6, 5.40 / 12.8, 5.19 / 13.0 (on's worst 72-99) | 4.19 / 8.0 (305; 4), 4.10 / 8.1 (20.1; 4), 4.16 / 7.9 (20.7; 4) | 4.52 / 7.5 (19.2; 1), 4.61 / 7.5 (18.9; 1), 4.64 / 7.6 (18.8; 1) | median +0.3 to +0.5, p95 equal, fewer and smaller spikes |
| Held paint, core median | 0.54, 0.47, 0.44 | | 0.74, 0.73, 0.75 | |
| Path release frame (worst after) | 25.8 (32.2), 22.4 (22.9), 23.7 (24.0); 11.3 (32.7), 10.9 (29.1), 10.0 (25.3) | 28.2 (28.2), 28.0 (28.0), 23.4 (23.8) | 11.0 (16.5), 10.1 (16.4), 10.4 (16.6) | better |
| Wall across the second river, worst (over 33) | 155.4 (1), 17.5, 17.5; 128.1 (4), 151.1 (4), 116.0 (4) | 107.5 (1; the session's first stone wall), 16.0, 17.7 | 21.2, 21.7, 20.6 (0) | no frame over 33; place frame 3-5 ms over a warm off (the core's wall sync) |
| Held Raise 3 s, median / p95; release frame | | 3.96 / 10.1, 3.86 / 9.9, 3.86 / 10.0; 8.7, 12.5, 12.2 | 4.30 / 7.0, 4.30 / 7.0, 4.37 / 7.2; 12.6, 10.5, 10.7 | median +0.3 to +0.5, p95 -3; release equal |
| Held Smooth, median / p95 / max | | 4.29 / 10.3 / 42.1, 4.16 / 10.3 / 42.2, 4.19 / 10.2 / 44.4 | 4.35 / 7.0 / 14.6, 4.35 / 7.0 / 14.7, 4.40 / 7.1 / 14.9 | median +0.1 to +0.2, p95 -3.2, no spike |
| Smooth release frame; worst after | | 6.3, 7.1, 7.0; 34.0, 34.3, 34.9 | 12.7, 10.6, 10.5; 12.7, 10.6, 11.0 | release frame +3.5 to +6 (under 16.7), worst better |

Warm load at 200 ft (phase 2's `load.json`: a temperate forest valley, seed 1234, saved per arm, played five
times per arm interleaved, root to loaded map): off 693 / 656 / 734 / 641 ms (the first, cold, 2,989, left
out), on 712 / 632 / 728 / 629 / 714. Equal: mean 681 off against 683 on, ranges overlapping; both about a
third under phase 2's (off median 1,006, on 974) and under the 1.27 s bar.

The long frame after the first sculpt (job `attr.json`, the same map; every frame split by marker nodes at
process priority -1e6 and +1e6, with the busy authoring stages): one frame of 380-389 ms (on, two runs) at
5 frames after the release, 376-385 of it in `_process`, on the frame where the bridge's water conversion
lands (the frame before shows `water_pending` with the water editor computing and working; this one the
editor alone). Without a river first: 174 ms (170 in `_process`) at 7 frames after. A second sculpt on the
same map: no frame over 33. Off: none. So it is once per map, on the first sculpt release with the switch on,
and larger with a river on the map. Not seen by the release card's bench (meadow hilltop through `new_map`,
worst after a release 14.0-15.6), not attributed further here (no code change on this card).

**Attributed and fixed (card perf-first-use, 2026-11-30).** Not a first use. Timers inside the frame (job
`attr.json` again, temporary): of a 368.7 ms frame, 363.1 was `TerraBridge._land_water` calling
`WaterEditor.finish_work()`, which waited 361.4 ms for the water editor's own worker: the wet dressing
refresh the sculpt release starts (`HeightEditor._fill_record` -> `WaterEditor.refresh`; its compute is 389
ms at 320 ft). The bridge's conversion (about 30 ms) finishes first and its landing waited for the refresh.
The rest of that landing is small: the dressing upload 1.0, the refresh's follow-up 0.6, `_draw_bed` 0.9,
`land_external` 0.05 ms. "Once per map" because only the first raise moved the derive's water (a region of
88 x 96 samples beside the stroke), so only it converted; the second raise converted nothing and the
refresh landed from `WaterEditor.step` with a 20 us wait. Fix: `TerraBridge.step()` lands a done
conversion only once the water editor computes nothing (`_water_computing`), on the first frame after,
as TerraEditor already does for its landings. Nothing drawn changes (the same landings in the same
order); the water and its bed arrive up to the refresh's remainder later after such a release.
`test_terra_release_spread::test_a_conversion_waits_for_the_water_editors_worker` (fails on the old step).

Bench (the flip bench's rows above without paint, path, wall and smooth, plus the release card's meadow
rows, one process, arms off 1, on 1, on 2, off 2, off 3, on 3, then meadow off 1, on 1, on 2, off 2; before
and after in two runs on the branch, GPU P8 at the start, P0 1920 MHz at the end of both; jobs in the
branch's `tools/render_jobs/local/perf-first-use/`, gitignored):

| Row (worst frame from the release on, ms) | Before, off; on | After, off; on |
|---|---|---|
| Held raise dry (the first sculpt release of the map) | 17.7, 16.6, 16.4; **372.0, 377.8, 370.0** | 16.1, 16.5, 16.0; **16.5, 20.7, 16.8** |
| Held raise over a river | 29.2, 27.6, 27.8; 11.6, 11.3, 11.3 | 33.2, 27.8, 28.1; 11.2, 11.0, 11.1 |
| First river release | 29.9, 28.3, 29.1; 29.1, 29.1, 32.4 | 27.9, 28.6, 29.7; 28.9, 29.1, 28.8 |
| Second river release (frames over 33) | 38.0, 37.3, 38.6 (2 each); 38.5, 38.2, 38.4 (1 each) | 37.1, 37.5, 38.7 (2 each); 41.5, 38.1, 38.0 (1 each) |
| Held Raise 3 s, release | 10.1, 10.4, 10.7; 16.8, 13.0, 11.5 | 10.5, 12.3, 11.9; 12.5, 11.6, 11.2 |
| Meadow held Raise 3 s (release card's row) | 19.9, 19.3; 14.3, 15.0 | 18.4, 18.7; 14.7, 14.9 |
| Meadow held Smooth | 19.0, 19.9; 14.9, 14.5 | 19.5, 19.0; 14.3, 14.2 |

The held medians and p95 are unchanged (within 0.3 ms). Off's 33.2 over a river (after, run 1) is one frame
off the bridge's path (TerraBridge runs only with the switch on), read as noise; the other two off runs
are 27.8-28.1.

**A sculpt right after another on a map with water (card perf-first-wall, 2026-11-30; measured, not
fixed).** The same 320 ft forest hilltop with the attr bench's river and first raise, then two cases, each
recorded with a marker node after every scripted `_process` (so a long frame names the node it was in) and
a temporary timer around `WaterEditor._land`'s wait: two short raises (0.25 s each) back to back, and a
short river then a short raise over it. One process, arms off 1, on 1 (before), then off 1, on 1, on 2 and
on 1 again (after the change below was tried). Job and probe: `docs/plans/handoffs/perf-first-wall_jobs/`
(gitignored).

| Worst frame, ms (the wait in it) | Off | On |
|---|---|---|
| Raise then raise | 475.9, 459.0 (313.5, 302.9 for the first raise's dressing refresh) | 299.5, 247.4, 252.8, 294.1 (201.5, 166.1, 171.0, 200.9) |
| River then raise | 746.8, 722.2 (483.1, 471.8 for the river edit's compute) | 25.5, 27.2, 21.9, 25.6 (none) |

Where each wait is (a stack taken in the timer): off, the second stroke's press, `HeightEditor.begin` ->
`finish_work()` lands the water editor's work at once, waiting for its worker, in the press frame (468 and
744 ms of `BrushTool._process`). On, the release: the press could not begin the external stroke while the
refresh computed (`begin_external(false)`), the 0.25 s stroke ended before it landed, and
`TerraSculpt.end_stroke`'s one wait (`begin_external(true)` -> `HeightEditor.finish_work` ->
`WaterEditor.finish_work`) waited for it in the release frame. Not in `WaterEditor.refresh()`: queuing a
refresh asked while other water work is in flight (behind it, one refresh for every queued follow-up) left
these frames as they were (on 247-294 after against 299 before) and was dropped; its diff is beside the
handoff (`perf-first-wall_refresh_queue.diff`). A river then a raise on is fine: the core's river leaves
the water editor idle. The fix belongs where the waits are: a release whose external stroke never began
could wait for the ground as a queued press does (GroundPresses) instead of finishing it, and the off
press likewise; handoff `docs/plans/handoffs/perf-first-wall.md`.

#### The checked digests off the main thread (card terraform-digests, 2026-11-30)

`TerraEditor.checked_digests` hashed every derived array (`TerraDerive.digests()`, about 30) on the main
thread to keep the CHECKED six, at each gesture's press (`begin_gesture`, also inside the wall sync), at
each landing and in a peer's check. Now `TerraDerive.checked_digests()` ("terra 21 digests") returns a
copy hashed as the derive settled: an async derive hashes H2, WL and CT (three FNV chains, one thread
each), falls, walls and the water records (SHA-256 now native, `terra_sha256.h`) on its own thread before
it reports done; a derive on the caller's thread that is not held (catch_up, set_painted, a load's
derive_full) starts a hash thread that any later writer cancels and joins; a held frame's derive hashes
nothing, and a read after one hashes on the caller (none in the bench below). The same bits
(`test_terra_digests.gd`). Design B, a native digests of the named arrays alone on the main thread, was
probed and dropped: 2.36 ms at 320 ft even with the three chains on three threads (an FNV chain cannot
split), against the 0.3 ms bar.

Headless probe (320 ft temperate forest hilltop, seed 1234, derive grid 781 x 781, median of 9; job folder
`tools/render_jobs/local/terraform-digests/` in the topic's worktree, gitignored): full `digests()` 4.82 ms,
`TerraCache.digests_of` (the old checked path) 4.89 ms; Design B 2.36 ms; Design A's read 2 us, or 2.44 ms
when read at once after a synchronous derive (it joins the hash thread), 18 us 20 ms later. The async
derive's thread spends 2.5 ms more per settle on the hash (its settle lands that much later; held frames
skip it).

Windowed bench (the flip bench's job cut to its rivers, held dry raise, wall and the release rows; arms on 0
(warm-up: the session's first stone wall), on 1, on 2 in one process; main 26dac5ec before, the branch
after; rows `%APPDATA%/TTSim_terraform-digests/terraform-digests_bench*.jsonl`):

| Row (ms; on 1, on 2) | Before | After |
|---|---|---|
| `begin_gesture` (press or wall sync), all rows | 5.35-5.86 | 0.10-0.30 (the document digest and heights copy; the digests read is microseconds) |
| A landing's digests (`last_land_usec.digests`), all rows | 5.41-5.60 | 0.006-0.023 |
| Wall across the second river, worst frame | 22.55, 21.8 | 16.85, 16.77 |
| Second river release frame (over 33) | 41.34 (1), 37.42 (1) | 32.65 (0), 32.14 (0) |
| First river release frame | 29.78, 25.63 | 20.06, 22.56 |
| Held Raise 3 s, release frame; worst after | 12.03, 12.88; 12.03, 12.88 | 12.23, 10.17; 12.23, 10.53 |
| Held Smooth, release frame; worst after | 9.52, 10.78; 10.84, 10.78 | 10.51, 9.96; 10.75, 11.91 |
| Held raise dry, release frame | 9.69, 8.86 | 10.6, 11.31 |
| River ground landed after release | 34.7 / 35.1, 34.5 / 33.0 | 35.7 / 35.4, 34.2 / 35.7 |

The press and the wall sync lose their 5.5 ms; the sculpt release frames do not move (their landing runs on
a later frame, which now carries 0.01 ms of digests instead of 5.5); the dry raise's release frame is 1-2.5
ms over before in this run but the same release in the Raise and Smooth rows is not, so it reads as noise;
the river's ground lands about 1 ms later (the hash on the derive's thread).

### The pond release frame (card perf-pond-release, 2026-11-30)

Found by the arrival-preview card's bench: releasing a pond stroke made one frame of about 47 ms with the
switch on (46.6 on main). Same bench (320 ft meadow hilltop, seed 1234, Painted, zoom 40, vsync off,
windowed 1920x1080, lane held): a waist river from (-4, -2) to (-28, 6) released and settled, then a waist
pond with a 3 m brush at 4 m/s through (-12, 13), (-9, 15), (-7, 13), held 0.2 s and released. Every frame
from the release on recorded post_draw to pre_draw, split by marker nodes first and last in process and
physics order, with the editors' own timers per frame and temporary timers inside the release (removed).
Arms off, on, on, off in one process, two runs (main's code, then the branch), and a third round off, on
before (`use_worker` false, main's path), on after, off. Jobs, recorder and rows (lines 1-4 before, 5-8
after, 9-12 the third round): `docs/plans/handoffs/perf-pond-release_jobs/` (gitignored; run from
`tools/render_jobs/local/perf-pond-release/`).

Attribution, before: of a 45.3-45.8 ms release frame (proc 43.6-44.5), the release call is 35.7-37.9 ms:
`PondOutline.trace` of the stroke's 317-320 dabs 33.0-34.0 (`pond_changes`: a capsule-distance field over
each dab's reach in GDScript, about 900 corners per dab), `end_gesture` 2.3-2.5 (the `edited` fan-out 2.2-2.3),
`begin_gesture` and the `add` 0.1 each. Nothing else of the release is in that frame: the derive, the
bridge's conversion and provisional bed (`_draw_bed`, 30 ms on the conversion's worker), the hiding of the
plants in new water (1.7 ms, one frame later) and the water editor's landing all fall on later frames of
at most 12 ms. Off pays 0.15-0.27 ms at its release (its pond is computed per dab).

Fix: with `TerraWaterTools.use_worker` (on in the game: `AuthoringEditor.create` with `spread_presses`)
the release traces on a worker and opens its gesture on the first frame after it is done (`step()`); an
erase reads its rivers at the release and traces the same way. Meanwhile `TerraEditor.has_work()` holds
(the stroke's preview stays, presses wait), and a press (`prepare_gesture`, `begin_gesture`), an undo or
a redo (`TerraEditor.finish_water`) or `finish_work` opens it first. Same bits:
`test_terra_water_tools::test_a_traced_release_lands_as_one_traced_in_its_frame` (a pond, a press inside it
at once, an erase; the document and every derived digest, the dressing, the pond mask, the fingerprints
and the history equal the same strokes traced in their frames, and after an undo).

| Pond release (ms) | Off | On |
|---|---|---|
| Before: release frame | 8.97, 9.97, 9.43 | **45.32, 45.57, 45.79** |
| Before: worst frame of the 2 s after (over 33) | 26.11, 26.83, 27.44 (0) | **45.32, 45.57, 45.79 (1 each)** |
| After: release frame | 9.88, 8.88, 8.04 | 8.59, 8.81, 7.82 |
| After: the gesture's frame (5-6 frames on) | | 4.32, 4.01, 3.77 (its landing 2.5-3.0) |
| After: worst frame of the 2 s after (over 33) | 27.64, 26.20, 25.39 (0) | 15.19, 14.83, 16.15 (0) |

Off's code path is unchanged (TerraWaterTools runs only with the switch on), so its rows are one sample of
six runs. The pond's water now starts deriving 5-6 frames later (about 35 ms: the trace on its worker).
Seen, not chased: off's worst frame, 25.4-27.6 ms at 225-243 frames (about 1.7 s) after the release, all of
it `_process`, with no editor timer moving on it (not the water editor's landing, the height queue nor the
scatter's `set_cells`); and in every arm a 14.5-17 ms frame about 1.3 s after it, likewise unattributed.

### A sculpt stroke right after another on a map with water (card perf-stroke-waits, 2026-11-30)

Found by card perf-first-wall (its handoff's "Part 2"). A raise's release refreshes the wet dressing on a
worker (`WaterEditor.refresh`, 200-300 ms at 320 ft); a short stroke pressed meanwhile cannot begin the
external stroke (`HeightEditor.begin_external(false)` refuses while that worker runs), and when it was
released before the refresh landed, `TerraSculpt.end_stroke` waited for it in the release frame
(`begin_external(true)` -> `HeightEditor.finish_work` -> `WaterEditor._land`). Bench: perf-first-wall's
`water_wait.json` (320 ft forest hilltop, seed 1234, zoom 40, vsync off, windowed 1920x1080, lane held: a
waist river, a raise, then two 0.25 s raises back to back; then a short river and a 0.25 s raise over it),
per-frame marker recorder, temporary timers in `WaterEditor._land`'s wait and the sculpt's end (removed).
Arms in one process: on with main's release (`defer_end` false), on deferred, the two again, off. Jobs,
recorder and rows: `docs/plans/handoffs/perf-stroke-waits_jobs/` (gitignored).

Fix: with `TerraSculpt.defer_end` (on in the game: `AuthoringEditor.create` with `spread_presses`) such a
release defers its end: `TerraEditor.has_work()` holds and `TerraSculpt.step()` runs the end on the first
frame the external stroke begins without waiting, once the height work before it has drained; a press, an
undo or a redo, `finish_work` and the map closing run it first (docs/systems/terraform.md "Never blocking").
Same bits: `test_terra_sculpt_defer` (stepped, a press, an undo and redo, `finish_work` and the map
closing during the deferral; the document, every derived digest, the heights, the dressing, the
fingerprints and the history equal the release that waited).

| Worst frame, ms (the wait in it) | On, main (release waits) | On, deferred | Off |
|---|---|---|---|
| Raise then raise | **330.69, 301.71** (238.8, 210.7 water landing; the end 328.0, 299.3) | 20.02, 18.92 | **481.89** (306.3, at the press) |
| River then raise | 22.51, 20.39 | 18.70, 19.68 | **765.19** (488.0, at the press) |

Deferred: the second release's frame is 1.57 and 1.95 ms; its end runs 50 and 47 frames later (after the
dressing's landing, 14-16 frames before it) in an 8.00 and 8.85 ms frame (the end 5.7 and 6.3 ms: the
stroke's add 2.0 and 2.3, `end_gesture` 3.7 and 3.9). No frame over 33 ms with the core on. The stroke
shows when its end runs, about as late as the frozen release used to show it.

Off is unchanged: its second press waits in `HeightEditor.begin` -> `finish_work()` for the same refresh
(and for a river edit's compute). A press that refuses and retries there needs a dab buffer and a deferred
begin across AuthoringEditor's five stroke routes; not done, since the off path retires in phase 7. Seen
in the off arm, not chased: 28-30 ms `AuthoredWater` frames after each water landing, and one 52.87 ms
frame outside `_process` (pre_draw 42.9).
