# Waterfalls

A river drawn across a steep drop falls there by itself, a small drop stays a riffle, and there
is no control: that is the authoring bar. The terrain core decides and carves every fall when it
plans a river; the readers derive the falls again from the bodies' levels and the ground as it
is. Nothing about a fall is persisted; the curtain,
the plunge pool, the wet rock, the flow and the crossing refusal all derive from `WaterFalls`
on every peer. The visual bar is a painterly fall at tabletop zoom: a white roll at the brink, a
curtain of streaks that fall with the water, glowing froth at the foot and one soft cloud of mist
hugging the pool; a thin hillside stream reads as a white ribbon, never as glass, and the rock it
falls over reads wet from the lip to the pool.

The water it belongs to is [water.md](water.md); the bridge refusal is in
[crossings.md](crossings.md). The Water tool's ribbon (an uphill stroke reversed as it is drawn,
`WaterBrush.flow_line`) is in [../UI_SYSTEMS.md](../UI_SYSTEMS.md) (authoring drawer, Water).

## Map

| File | Class | Role |
|------|-------|------|
| `utils/water/water_falls.gd` | `WaterFalls` | Pure: the rule and the runtime derivation: `is_drop`, `is_fall`, `falls`, `drops`, `fall_flags`, `footprint`, `footprint_of`, `face_foot`, `steepest_within`, `face_search`, `plunge_length`, `plunge_depth`; `FALL_MIN_DROP_M`, `FALL_FACE_SLOPE`, the `PLUNGE_*` depth and length constants |
| `utils/water/water_fall_plan.gd` | `WaterFallPlan` | Pure: the ground profile along a line: `is_uphill`, `orient` (a line drawn uphill is turned round), `fine_profile`, `slope`, `arcs`, `point_at` |
| `utils/water/water_carve.gd` | `WaterCarve` | `step_shape(..., full)`, `fall_crest_depth`, `fall_shape`, `fall_profile`, `fall_foot`, `fall_gorge`; `CREST_M`, `FALL_LIP_M`, `FALL_LIP_WIDTH_M` (the core's carve ports `fall_profile` and `fall_shape`) |
| `utils/water/river_profile.gd` | `RiverProfile` | The along-river profile the field and the meshes read: `for_doc`, `build`, `at(s)` (bank, bed, gorge and sill shares at arc length s), `fall_at`, `field`, `stations` |
| `utils/water/water_fall_mesh.gd` | `WaterFallMesh` | Pure: every fall's curtain, foam ring and mist in one mesh: `from_frames`, `crest_widths`, `trajectory`, `width_code`, `ring_radius`, `ring_center`, `MESH_NAME`; the vertex contract is its header |
| `utils/water/water_fall_frames.gd` | `WaterFallFrames` | Pure: one frame per fall (lip, direction, crest widths, `x_pool`, drop, and the traced columns the curtain is built from): `frames`, `frame`, `channels`, `window_distance`, `vertex_frame`, `vertex_channels`, `FORMAT`; the CUSTOM0/CUSTOM1 vertex contract is its header |
| `utils/water/water_mesh_builder.gd` | `WaterMeshBuilder` | `cascades()` skips a fall, `fall_cells()` tucks the lip cells, `build()`'s `"falls"` and `"falls_aabb"` keys |
| `scenes/terrain/authored_water.gd` | `AuthoredWater` | The `AuthoredWater-falls` instance, `fall_material()`, `warm_fall_material()`, `get_falls_instance()`, `FALLS_RENDER_PRIORITY`, `warmup_falls_document()`, `warmup_samples()` |
| `shaders/waterfall.gdshader` | | The curtain / ring / mist shader, branching on COLOR.g |
| `utils/water/water_glb_utils.gd` | `WaterGlbUtils` | `apply_water_settings()` forwards `FALL_SETTINGS_KEYS` onto the fall material |
| `utils/water/water_dressing.gd`, `utils/water/water_flow_baker.gd` | `WaterDressing`, `WaterFlowBaker` | The face footprint as channel and wet samples |
| `utils/crossing_placement.gd` | `CrossingPlacement` | `REFUSED_FALL`, `fall_near()` ([crossings.md](crossings.md)) |
| `utils/graphics_warmup.gd` | `GraphicsWarmup` | The fall shader is in `COVERED_SHADERS` (the `"falls"` warm-up sample itself is `AuthoredWater.warmup_samples()`) |

## Model

- **The terraforming core's rule (card straight-falls, 2026-12-06, `terra 31 steep steps fall`):**
  the derive's water (`WaterBody.chutes`) makes a fall record of every step of 2.5 m
  (`CHUTE_MAX_M`) or more and of every step of 0.75 m up to it whose ground is steep: it falls 0.8
  per meter or more over some 0.5 m of arc within 1.5 m of the step (`STEEP_STEP_SLOPE`,
  `STEEP_STEP_WINDOW_M`, `FALL_RUN` in `native/src/terra_stages.h`; a Sculpt Tier face). Any other
  step of 0.75 m up to 2.5 m is a chute (a ramp of fast water drawn as a riffle), so a river off a
  lone ledge falls straight down and one down an even slope runs its chutes. The bridge marks the
  reach above a fall record `chutes = false`, so `is_drop` is true for it; past the lip the carve
  never raises the ground beside the curtain. The numbers and the before/after profiles are in
  [terraform.md](terraform.md) ("A steep step falls straight down").
- **A drawn river's falls** (`native/src/terra_river_profile.cpp`; [terraform.md](terraform.md)
  "Drawn water"): the drawn order is the flow and the level is a running minimum of the ground
  under the line, so a line drawn down off a ledge falls and one drawn up into high ground is
  carved through it. On an even slope the level eases down in small steps with no fall. A fall is
  a weighted record: its weight reads the level's drop over `FALL_HALF_M` (0.75 m) either side, 0
  at a drop of `FALL_W0_M` (0.45 m) and 1 at `FALL_W1_M` (1.05 m), and its plunge pool reaches
  `POOL_RUN_M` (1.5 m) plus `POOL_RUN_PER_DROP` (0.4) of the drop past the run, deepens the bed by
  `PLUNGE_PER_DROP` (0.3) of the drop (0.2 to 0.9 m) and widens the half-width by `POOL_WIDEN`
  (0.6). The snapped fall decides a fall as the pen nears a ledge, from the settled line and the
  ground only: the brink on the ledge's edge line, the run square down the cliff, one fall per
  ledge. A tributary dropping off a tier into a river falls into the main water, which is its
  plunge pool.
- **Shared GDScript:** `WaterFallPlan` holds the ground profile along a line (`fine_profile`,
  `slope`, `arcs`, `point_at`) and `is_uphill`, which the river
  add's end hints read to put a line's ends in flow order (`TerraWaterTools.end_hints`).
- **Falls at runtime:** reaches joined end to end (the upper's last point is the lower's
  first, as `WaterMeshBuilder.cascades()` pairs them) are a drop when the upper level stands
  0.75 m or more over the lower (`is_drop()`, from the levels alone; `fall_flags(bodies)` gives
  the carve one byte per shared point, since the ground is not carved yet) and a fall when,
  besides, the ground along the lower course within `face_search()` of the joint (drop /
  `FALL_FACE_SLOPE` + 1 m + half-width + `RIVER_BANK_M`, since a set-back lip can sit a reach
  upstream of the tier edge) has a stretch at `FALL_FACE_SLOPE` or steeper (tan 44 degrees,
  `TerrainRules.CLIFF_START_DEG`, the cliff rule's start, so every fall face reads as rock;
  `is_fall()`). New carves pass both; on a hill `is_fall` is false until the carve steepens the
  face; a v0.1.29 document gets a curtain only where its carved ground is cliff-steep and
  keeps its draped riffle sheet elsewhere, its stored flow bake used as it is. `falls(doc)`
  lists every fall ({upper_index, lower_index, lip, dir, half_width, top, bottom, face_run,
  plunge}; `face_run` is drop / `FALL_FACE_SLOPE`, not the carved foot: use
  `WaterCarve.fall_foot`) and `footprint(doc)` the face samples within the half-width of the
  lower course from the lip to `face_foot()` (where the centerline ground first reaches the
  lower level); the mesh, dressing, flow bake and crossings all derive from these. Nothing is
  persisted: falls derive from `water_bodies` (the inserted lip, foot and plunge points are
  ordinary points and half-widths) and the heights, so there is no `KNOWN_ENTRIES` change and
  no format bump, `map.ttmap` travels and is hashed as before, and every peer derives
  identical falls. Erasing a river removes its primitive, so its carve and its falls go with
  it. A sculpt stroke is a primitive too: the core derives the river again on the new ground,
  and the readers re-evaluate `is_fall` on what lands.

## Runtime

Phase 4c, P4c-3 and P4c-4, 2026-10-04: a step that is a fall (`WaterFalls.is_fall`) gets no
cascade sheet, because a height field cannot stand forward of a face; the curtain is separate
geometry with its own shader and one shared material.

- **Lip tuck:** `cascades()` skips the pair, and the flat cells straddling the lip line, which
  would stick one sample out over the face at the upper level, become sheet cells whose dry
  samples within `LIP_TUCK_SAMPLES` 1.5 samples downstream of the lip line sink
  `CASCADE_TUCK_M` 5 cm under the ground (`fall_cells()`; the curtain's lip roll hides the
  tucked quad).
- **Curtain, foam ring and mist geometry:** `WaterFallMesh` (`utils/water/water_fall_mesh.gd`, pure)
  builds every fall's curtain, foam ring and mist into one mesh at the map origin
  (`WaterMeshBuilder.build()`'s `"falls"` and `"falls_aabb"` keys, on the same refresh worker
  and covered on load by `AuthoredLoadPrep`'s WATER part). Layout, in brief: one ribbon per
  fall across the wetted width at the crest (`crest_widths()`: the ground read outward along
  the lip line every 5 cm until it stands at the upper level, each side its own; a dry,
  uncarved crest takes half the half-width; a carved fall's wetted width at the lip is the
  channel's, because the carve's crest is `WaterCarve.fall_crest_depth()` under the level),
  a column every 0.2 m and shared rows at 0, 0.03,
  0.06 and 0.09 m of fall, then every 0.12 m, plus the pool level and 3 cm below it (a strip
  the foam ring covers). Each column (`trajectory()`) runs level over the brink for
  `LIP_ROLL_M` 0.3 m, then falls ballistically with a horizontal speed of 0.8 + 0.6 x the
  river's speed, floored `FALL_CLEARANCE_M` 8 cm in front of the higher of the carved face
  (`WaterCarve.fall_shape` along the lower course) and the document's ground under it, so it
  hugs a curved face and never cuts rock, and never rises above the upper level; it meets the
  lower level about 1.1-1.7 m from the lip, before the carved foot. The foam ring is a flat
  disc of 64 rim vertices and a center, `RING_WIDTH_FACTOR` 1.1 x the crest width across (at
  1.4 the disc stood over a waist river's banks), `RING_LIFT_M` 1 cm over the pool (the shader
  adds only the bob), centered where the middle column meets the pool plus `RING_FORWARD` 0.3
  radii downstream. The mist is 3 to 5 packed billboard quads (all four vertices at the
  center, the corner offset in UV2), half-size 0.35 to 1.2 m by width and drop, placed by a
  golden-ratio sequence (no RNG, so every peer and every rebuild gets the same mesh) over the
  lowest third of the face and the pool, plus one high puff on falls of 1.2 m or more whose
  top clears the brink (the cue an away-facing fall keeps); the mesh's `custom_aabb` grows by
  the largest puff x 1.3 + 0.9 m for the shader's rise and growth. The vertex contract (UV,
  UV2, COLOR.r edge fade, COLOR.g kind 0 curtain / 0.5 ring / 1 mist, COLOR.b puff seed,
  CUSTOM0/CUSTOM1 the curtain's fall frame, outward normals, clockwise from the front) is the
  class header.
- **Fall frames** (card painter-fall-frame-foam): `WaterFallFrames` (`utils/water/water_fall_frames.gd`,
  pure) derives one frame per fall once per build (lip, direction, the crest's wetted half-widths,
  `x_pool` where the curtain's middle column meets the pool, the drop; plus the traced columns,
  so `WaterFallMesh.from_frames` traces nothing again). Both meshes carry it as two RGBA float
  channels, CUSTOM0 (lip x, lip z, dir x, dir z) and CUSTOM1 (left and right half-width, x_pool,
  drop), added with `WaterFallFrames.FORMAT`: the curtain's vertices their own fall's, every
  vertex of the water surface the frame whose window holds it (1.2 m upstream of the lip to
  2.5 m past `x_pool`, 1.5 x the wider half-width plus 0.6 m across; the nearer fall where two
  overlap), zeros elsewhere and on the ring and the mist. Classic's shaders ignore the channels.
  The frame's pseudo-arc (meters along the water from the lip: `along` upstream, `along + drop`
  on the pool, `max(along, 0) + meters fallen` on the curtain) is 0 at the lip and
  `x_pool + drop` at the foot on both sides of each join, which is what the painted white keys on.
- **Node:** `AuthoredWater-falls` (`WaterFallMesh.MESH_NAME`), a sibling `MeshInstance3D`
  whose name deliberately does not end in `-water`, so `WaterGlbUtils.process_water_meshes()`
  leaves it alone; no shadow, no collision (a token dropped on it lands by the downward ray on
  the face, the lip pool or the plunge pool, as on a Tier face: P4c-0 probe e found Jolt
  treats carved 63-75 degree faces and the tier profile alike), `BOUNDS_EXEMPT_META`; built
  in `refresh_work`, swapped in by `apply()`, `get_falls_instance()`.
- **Shader** (`shaders/waterfall.gdshader`: `blend_mix`, `depth_draw_opaque`,
  `cull_disabled`, no screen texture) branches on COLOR.g. Curtain: aeration from a solid
  white roll over the first 0.6 m of fall, whitening over the lowest 35 %, a base air share of
  0.25 plus air entrained on the way down, and streaks of gradient noise sampled in (across,
  fall time) space, t_fall = sqrt(2 v / g), scrolled by the clock, so a feature falls with the
  water, accelerating and lengthening; translucent glass between the streaks (the shore and
  water tints lifted 30 % toward the foam, alpha `glass_alpha` 0.6 up to the foam color's),
  ragged side edges eating into COLOR.r, alpha fading to nothing over the 0.1 m above the pool
  level (UV2.y against the world height), the streaks' analytic derivative tilting the normal,
  roughness 0.45 on the glass to 0.85 on the foam, and `foam_glow` emission 0.18 (the tier
  face shadows itself and the froth read gray without it). P4c-6b/6c (commits 6f7f810,
  3d7c80e): the lip is scalloped (`lip_run`, `LIP_SCALLOP_*`), the sides and bottom torn
  (`EDGE_BITE` 0.5, `BOTTOM_TAPER` 0.2, `BOTTOM_TEAR_M` 0.3), the foam glows through
  `foam_glow_color()` with `FOAM_SHADOW_TINT`, the ring's arcs follow a bounded two-phase flow
  map, the mist is one soft-rimmed cloud hugging the pool (`MIST_RISE_MAX_M` 0.6), and the
  mesh writes the wetted crest width into the curtain's COLOR.a (`WaterFallMesh.width_code`,
  width / 8) so the shader blends narrow falls (1 - smoothstep(`NARROW_WIDTH_M` 1.2,
  `WIDE_WIDTH_M` 3.0, width)) toward `NARROW_BASE_AIR` 0.55, an alpha floor and a shallower
  bite, so a thin hillside stream reads as a white ribbon, not glass. No `FRONT_FACING` flip:
  Godot already flips a `cull_disabled` back face's normal before `fragment()` (probe d), so
  an away-facing fall is lit from the viewer's side like a facing one; a flip inverts it.
  Ring: polar churn advected outward from the foot (0.3 radii upstream of the center), density
  1 there to 0 by 0.9 radii, a slow pulse, riding the water shader's exact bob. Mist: a vertex
  billboard from UV2 (the probe c form), each puff rising 0.9 m and growing 1.3 x over a 4 s
  cycle at its own phase (COLOR.b), soft noise puffs at `mist_alpha` 0.35, faded where the
  scene is within 0.25 m behind them (`hint_depth_texture`; a second depth-reading material
  adds nothing measurable while the water is present, probe c), and discarded at Water
  Quality Low (`water_quality_skip_fine_detail`, which also drops the fine noise octave of
  the streaks and the churn).
- **The fall material and its uniforms:** `water_color`, `shore_color`, `foam_color`,
  `wave_speed`, `bob_height`, `flow_strength` and `foam_strength` are declared under exactly
  `water.gdshader`'s names, and `WaterGlbUtils.apply_water_settings()` forwards them
  (`FALL_SETTINGS_KEYS`) onto the one shared material, `AuthoredWater.fall_material()` (made
  on first use, so a level load restyles the falls), so a palette or motion tile restyles
  falls live and over the network with no new LevelData field. The material is shared and
  static: tools never set per-instance parameters on it.
- **Ordering:** `FALLS_RENDER_PRIORITY` 1, between the water material (0) and the
  `SubmergedMarker` (2) and `GridOverlay` (10). P4c-0 probe (a) found that at an equal
  priority the water (alpha 1, `depth_draw_opaque`) does not merely sort unreliably against
  the curtain: it erases it entirely, above the water line too; at priority 1 the curtain
  shows above the surface and, blended over it, below, so the 3 cm overlap under the pool
  level is a strip about 2 px tall under the foam ring, and `render_priority` is the primary
  sort key between separate instances. The curtain is never in `hint_screen_texture` (the
  opaque pass only, probe b), so the pool's refraction cannot double it and the falls shader
  needs no screen copy. The grid draws cells over the curtain wherever the ground behind it is
  within the grid's tolerance (the curtain is not in the depth buffer; the plunge pool, raised
  to the water, qualifies); accepted, since most of a 0.75 m or higher curtain stands in front
  of the steep face where the grid already fades.
- **Dressing and flow bake footprint:** the face samples `WaterFalls.footprint()` (within the
  half-width of the lower course from the lip to `face_foot()`) are channel samples in
  `WaterDressing.field_of` (bed weight 1, wet line 1; the cliff rule still wins on the face
  itself through `TerrainRules.compose_water`, so the rock reads wet from the lip to the pool)
  and count as wet in `WaterFlowBaker`, so the bank fade does not cut the flow at the lip and
  the pool above runs into the pool below; the curtain itself never reads the flow map.
- **Warm-up coverage:** the Water tool warms the material as it is selected
  (`AuthoredWater.warm_fall_material()` from `AuthoringController`, as the Bridge tool warms
  the crossing materials, since a first RID costs about 15 ms), the shader is in
  `GraphicsWarmup.COVERED_SHADERS`, and the first-launch warm-up draws a second "falls"
  sample (`warmup_samples()`) built from `warmup_falls_document()`: a 20 x 20 map with a tier
  one tier high across it, a channel cut along it and two waist reaches joined at the brink,
  built by hand, so the sample carries the real vertex layout. Measured (150 ft map, 9 bodies, 4
  falls): the second river's water build 158 ms, bake 157 ms, swap 18 ms; four falls shown
  against hidden at zoom 8, GPU deltas 0.05-0.2 ms, inside drift (indicative; the pinned pass
  is `PERFORMANCE.md`).
- **The `level_at` leak past the lip:** `WaterGeometry.level_at` has no flush cut at a reach's
  end, so within the half-width plus the bank of a lip the face reads the upper pool's level
  and `is_wet_at` is true on the rock. The workaround: `CrossingPlacement` refuses a
  line across the face as `fall` instead of letting it pass as a crossing of water. If other
  tools start reading the face as wet, a flush cut in `level_at` is the real fix.

## Authoring

There is no fall tool: a River stroke's falls are the terrain core's ("Model" above) and the
core's carve shapes the face. Erasing the river takes its falls and their carve with it.

- **The fall carve** (the core's river carve, `native/src/terra_water.cpp`; constants in
  `terra_stages.h`): over a fall's face the carve's level line is `fall_level`, the upper level
  at and before the lip, then down `fall_profile` to the plunge bed, never under the lower level.
  `fall_profile` is a port of `WaterCarve.fall_profile`: the tier profile upside down
  (`HeightBrush.soft_tier_offset` with a harder lip, `FALL_LIP_M` 0.1 over `FALL_LIP_WIDTH_M`
  0.25, the tier face angle and its `TIER_SOFTEN_M` tent), so the face reads as rock and does not
  saw on a diagonal. The channel's own cross-section runs under that line, and the plunge pool
  deepens and widens it below ("Model" above). A forming fall (weight under 1) shapes the line by
  its weight, from the ground's running minimum toward the face, so no carved face stands ahead
  of the painted curtain. Below a fall the lower reach's bank never cuts back into the ledge it
  drops from (ground near the fall within `FALL_LEDGE_M`, 0.3 m, of the fall's top or above keeps
  its height), and past the lip the bank's fill holds the lower reach's level, so the ground
  beside the curtain is never raised. A river cut deep into high ground stands in a gorge: its
  bank rises as a wall of `GORGE_SLOPE` (3.5, about 74 degrees), weighted from `GORGE0_M` (0.6 m)
  of ground over the line to `GORGE1_M` (1.3 m). Reading as rock: the face is steeper than the
  cliff rule's 44 degrees, so `TerrainRules.compose_water` gives it full rock over the bed, and
  the wet line darkens and glosses it. The readers describe the same face in GDScript
  (`RiverProfile.at()`: bank, bed, gorge and sill shares; `WaterCarve.fall_shape`, `fall_foot`,
  `fall_gorge`) for the meshes and the field.
- **Crossings:** a bridge or stepping-stone line within 1 m of a fall's face or foam ring is
  refused (`CrossingPlacement.REFUSED_FALL`, P4c-5); the rule and its zone are in
  [crossings.md](crossings.md) (Model, "Falls").

## Verification

- **Unit tests** (`tests/unit/`): `test_water_falls.gd` (a step is a fall only over cliff-steep
  ground; the cliff rule and the uphill test), `test_water_carve.gd` (the fall profile is the tier
  face with a harder lip, the walls steepen down the face and relax past the pool),
  `test_river_profile.gd` (the profile's fall entries,
  level and width continuity, the sill through the lip, the width held through the lip of a
  short, a tall and a diagonal fall, a pond dug beside a stream's head, undermined stations),
  `test_water_tool.gd` (tokens land in the plunge pool and on the lip),
  `test_terra_straight_falls.gd` (the core's fall records), `test_water_fall_mesh.gd` (the curtain, ring and mist
  geometry), `test_water_fall_frames.gd` (one frame per fall with the curtain's numbers, the
  pseudo-arc continuous over the lip and the foot, the window a vertex takes, both meshes'
  CUSTOM0/CUSTOM1), `test_authored_water.gd` (the lip tuck and the falls instance),
  `test_glb_utils_water.gd` (every forwarded key is a uniform; a palette change reaches the
  fall material), `test_graphics_warmup.gd` (the falls sample), `test_crossings.gd` (a
  crossing keeps clear of a waterfall, and is allowed 2 m upstream), `test_bridge_tool.gd` (a
  river falling under a bridge removes it in the carve's entry); shared ground builders in
  `water_fixtures.gd`.
- **Render jobs** (`tools/render_jobs/jobs/`): look pass `falls_look.json` (probe
  `probes/falls.gd`: `falls`, `look`, `falls_visible`, `quality`, `clock`, `palette`),
  `falls_tools.json` (the red refusal and its toast, the upstream bridge placed), and the
  judgment set `phase4c_judgment_set.json`; captures and verdicts are indexed in
  [../MAP_AUTHORING.md](../MAP_AUTHORING.md) "Verification status" (Waterfalls).
- **Performance** ([../history/performance_log.md](../history/performance_log.md)): the P4c-4 numbers above (build,
  bake, swap, the GPU delta of four falls) are indicative render-job readings; the pinned pass
  is "Phase 4c (waterfalls): pinned performance pass" there (`jobs/p4c_perf_build.json`,
  `jobs/p4c_perf_play.json`: the falls mesh costs at most 0.05 ms GPU at zoom 8, Low saves
  0.01-0.04 ms, six falls plus six extra reaches add about 170 ms to a warm load).

## Painted look

Under the Painted look `AuthoredWater.fall_material()` (the one shared fall material) draws with
`painter/shaders/painter_waterfall.gdshader`: the same vertex contract as `waterfall.gdshader`
(the sheet, the skirt, the plunge band), chunky white streaks and sheet-colored shallow and mid
tones instead of Classic's blurred cards. `PainterWater` swaps the shader and restores Classic's;
the mesh and its instance uniforms are untouched. The fall's silhouette (the rounded cap on the
channel above, the tube-shaped plunge pool) is the mesh's, the same under both shaders. The painted
curtain runs 3 cm under the pool and its glass is the river's blue, so the river joins the fall at
both ends. The white over the brink and at the foot is ONE shape
(card painter-fall-frame-foam; since card painter-water-field-painted the Painted look draws a
fall as the steep part of the WaterField's one surface, docs/systems/water_field.md "Drawing it",
and `painter_fall_white.gdshaderinc` and the curtain's white are gone, so this paragraph describes
the Classic-era path and the history): the include drew it from
the fall frame (above) on the river and the pool (`painter_water.gdshader`) and on the curtain
(`painter_waterfall.gdshader`), keyed to the frame's pseudo-arc, so it runs over both joins
without a seam: the river whitens over its last 0.7 m to full white at the lip and gives the
curtain back its streaks by 0.8 m down, and past the foot white the same foam fades to the pool's
wash over about a meter (no edge of its own). The
painted look draws no foam ring and no lip roll of the curtain's own (the ring's vertices
collapse in the painter shader's `vertex()`; Classic still draws the ring, which is why the mesh
keeps it). Details: [painter_log.md](../history/painter_log.md) "Water".

## Open work

The list is [../MAP_AUTHORING.md](../MAP_AUTHORING.md) "Open work"; this doc does not repeat it
(the automatic pond spill, a deck over the lip and the `level_at` flush cut are there or
decided against above).

## History

- P4c-0 (2026-10-04): probes a to e (render priority against the water, the screen texture,
  the mist billboard form, `FRONT_FACING`, Jolt on carved faces).
- P4c-1 (87c64c5): the fall-or-riffle rule and the river plan.
- P4c-2 (ea846eb), P4c-2b (7596f6f): the carve, fall profile and plunge pool; the tight rock
  notch on hillsides and the plunge widening in the pool.
- P4c-3 (a16365f): curtain, foam ring and mist geometry, the lip tuck, dressing and flow.
- P4c-4 (57cc538): the falls shader, warm-up and settings.
- P4c-5 (4673813): the tools and play: the crossing refusal, `join_line` on the face, the
  ribbon reversed for an uphill stroke.
- P4c-6 (c99d1ad), P4c-6b (6f7f810), P4c-6c (3d7c80e): the judgment set and its fixes; the
  scalloped lip, torn edges and cloud mist; width-scaled aeration, soft pool mist, white brink
  bar.
- P4c-7 (1c345ac): the pinned performance pass (`p4c_perf_*` jobs).
- System docs pilot (4c68fb3, bbf842d): the plan-time half of `WaterFalls` split into
  `WaterFallPlan`; this doc.
- p7-water-planners (9d283275): the GDScript fall plan (drop runs, `plan_lips`, the diagonal lip
  set-back, the plunge points) and the GDScript fall carve were deleted with the document river
  planner; the terrain core plans and carves every fall.
