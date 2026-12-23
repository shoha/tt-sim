# Terraforming core

## Current path

**What runs** (a map with a terrain section and the native library built). Every river and pond a
player draws is planned and carved by the terrain core; there is no other water planner.

1. `MapSourceLoader.add_terra_session(root, doc)` makes a `TerraSession` and calls `attach(doc)`;
   the session owns the native `TerraDerive`.
2. `AuthoringEditor.create` builds `TerraEditor` (`editor.terra`). Every ground tool asks
   `TerraEditor.active()` and edits primitives: `TerraSculpt`, `TerraPaint`, and for water
   `TerraWaterLive` (the game: the river or pond is carved and filled under the pen each frame).
3. `TerraSession.apply` / `apply_held` derive on the derive's thread; `TerraBridge.land` writes the
   ground, water (`TerraWaterBridge.bodies`) and surfaces into `MapDocument`, and `TerraBridge.follow`
   draws held landings on `GroundGrid` and `WaterGrid`.
4. A new map's landform is primitives: `NewMapBuild` passes `LandformPrims` to `NewMap.create`.

**Fallbacks**

- Release route for water strokes (`TerraWaterTools`): built on release, not under the pen. Taken
  when `AuthoringEditor.create` is called with `spread_presses` false, which sets
  `TerraWaterLive.on` false: the play side's editor (`LiveEdits`) and most tests.
- No session, for exactly two reasons: a map saved without a terrain section, or no native
  library at its version (`TerraCore.native_available()`, tested in
  `MapSourceLoader.add_terra_session`): the map loads, draws (chunks, `AuthoredWater` from the
  document's bodies) and plays from its saved arrays, read-only for its ground and water. Every
  ground and water press is refused by `TerraEditor.refusal()`: Sculpt, Paint, Path, River, Pond,
  water erase, wall pads and a village's paving. Its reasons: `NO_SECTION` (a map saved without a
  section, whatever the core's state), `NO_CORE` (a section map whose library is missing). Biome, Place, Fire and the Build tools still
  work; a wall on a map without a section stands without a pad. A Blender map's dressing
  (`has_base_map`) has no ground or water tool at all (`can_sculpt()`, `WaterTool.works_on`), so
  `refusal()` answers "" there.
- An older map (no section) never offers a tool that cannot work: `TerraEditor.fixed_reason()`
  (refusal() on a map without a section, else "") is asked by the `works_on()` of every tool with
  `ToolDescriptor.edits_ground` (Sculpt, Paint, Path, Water) through `ground_editable()`. The rail
  disables Sculpt, Paint and Water (a hollow disc) with `NO_SECTION` as the tooltip
  (`ToolDescriptor.unavailable_reason`), their keys pick nothing (`AuthoringHubs.pick_rail_tool`
  ignores a disabled item), and the GM's Events pane disables the same play brushes with that
  reason. Water's hub stays open for its Crossing tab while the map has water to cross (River and
  Pond disabled with the reason), on an older map and on a Blender map alike. The map's note
  (`AuthoringWelcome.show_for`, title "An older map") shows on every open; for a newcomer it
  carries the first-strokes lines with only the keys that work. A village's paving is still
  refused at the press (`SettlementPaint.lay` returns 0): the Villages tab stays, since its
  plazas and fields work.
- Sculpt, Paint, Path, Water, a village's paving and a wall's pad have one route, the core's: they
  write no height or surface array of the document themselves, and a peer receives every ground
  edit as a `terra` live op (the codec has no "height" or "surface" kind). `HeightStroke` and
  `SurfaceStroke` are unreachable from a tool press: they are the reference strokes the core's
  sculpt and paint kinds are tested against, and `SurfaceStroke`'s block reads and writes are
  what `TerraBridge` lands paint with. Tests that need the ground tools build their map with
  `TerraRig.over` (a flat document given a section).
- New map needs the core: the New map card refuses Generate with `NewMapCard.NO_CORE` while the
  library is missing. Every new map and the biome designer's proving ground are built on
  primitives and open with a terrain section (`LandformPrims.apply` and `shape`); the recipes
  return their shape, river lines and crossing placers and write no heights or water.

**Switches that stay**

| Name | Default | Set by | Other side |
|---|---|---|---|
| `TerraCore.native_missing_for_tests` (fallback switch) | false; production never sets it | a test that simulates a missing native library, restored by that test | `native_available()` is false: the no-session fallback above, and no new map |
| `AuthoringEditor.create(..., spread_presses)` (sets `TerraWaterLive.on`, `defer`, `TerraWaterTools.use_worker`, `TerraSculpt.defer_end`) | true from `AuthoringController` | the caller | the release route, all work in the release frame |

## The model

A map's terrain is an ordered list of typed primitives (a plane, hills, a ridge, sculpt strokes,
rivers, ponds, paths, walls, paint coats), and every array the map shows or plays on is derived
from that list by a fixed chain of stages in C++ (`native/src`; design:
`D:/dev/tabletop/docs/research/2026-11-22-terraform-audit/design.md`). Erase is "remove the
primitive", nothing is ever frozen, and two peers holding the same list derive the same bits. The
terrain section of `map.ttmap` stores the list; `TerraSession` attaches the core to a loaded map
("The session"); every ground tool edits primitives ("The editor", "Tools"); the bridge writes the
derive into `MapDocument` ("The bridge"); a new map's landform is made of primitives. Erasing a
river, pond, path or wall removes its carve, bench or pad; a pond's level re-solves after Ctrl;
steps of 0.75 to 2.5 m are chutes, not falls; walls and fences stand on a level pad; river levels
are flat reaches.

## Files

| File | What |
|---|---|
| `native/src/terra_core.h` | `Grid`, `Rect`, `Dirty` (one sub-rect per 64-sample tile), `Prim`, `Line`, resample, Chaikin, block pruning, `reads_hit` |
| `native/src/terra_math.h` | `det_exp`, `det_log`, `det_pow`, `det_atan`: the only transcendentals the derive uses |
| `native/src/terra_stage_table.{h,cpp}` | `STAGES[]` and `ARRAYS[]`: every stage's reads, writes, halo (samples) and reach (meters), the body parameters the halos come from, and `stage_region`; the only place a halo is declared |
| `native/src/terra_stages.h` | the stage functions' declarations and the water rules' constants (meters) |
| `native/src/terra_pool.h` | the worker pool a stage splits its tiles over |
| `native/src/terra_kinds.{h,cpp}` | the kind registry: `KindDef`, the self-registering `TERRA_KIND(...)`, `kind_def(id)` (see "Kinds") |
| `native/src/kinds/terra_kind_<name>.cpp` | one kind each: plane, hill, ridge, stroke, terrace, level, sculpt (compose stamps), paint (the paint stamp), path and wall (the line kinds' geometry, solve and rect) |
| `native/src/terra_compose.cpp` | stages 1, 1b and 5d: `stamp_rect` (a stamp stage's primitives applied by their kinds in document order), `smooth_rect` |
| `native/src/terra_water.cpp` | stage 2 and 3: river and pond geometry, topology, solves, the carve; the two water kinds register here |
| `native/src/terra_paths.cpp` | the line kinds' shared maths: `line_from`, `window_mean`, `grade`, `nearest_seg` |
| `native/src/terra_fields.cpp` | stages 5 and 6: slope, capped distances, the look field, the ground rules |
| `native/src/terra_consolidate.cpp` | `TerraDerive.consolidate(ids)`: a run of sculpt primitives folded into sculpt rasters (see "Sculpt kinds and folding") |
| `native/src/terra_derive.{h,cpp}` | the GDCLASS `TerraDerive`: setup, primitives and their seeds, rules, the stage loop, the three solves and the rect bodies' dispatch, queries, digests |
| `utils/terraform/terra_core.gd` | `TerraCore`: `native_available()`, `NATIVE_VERSION`, the built-in kind ids, `grid_for(doc)`, `make_derive(doc)`, `load_rules()`, `native_missing_for_tests` (the test seam that simulates a missing library) |
| `utils/terraform/terra_cache.gd` | `TerraCache`: the derived record (`terrain/derived.bin`, digests only): `make_record`, `prepare`, `derive_for`, `check`, `derive_and_check`, `encode` / `decode` |
| `utils/terraform/terra_session.gd` | `TerraSession`, a Node: the core attached to a loaded map (see "The session") |
| `utils/terraform/terra_bridge.gd` | `TerraBridge`: the session's derived ground and water written into `MapDocument.heights`, `water_bodies` and `pond_mask` (see "The bridge") |
| `utils/terraform/landform_prims.gd` | `LandformPrims`: a new map's starting landform as primitives (switch on; "The bridge", "New maps") |
| `utils/terraform/terra_water_bridge.gd` | `TerraWaterBridge`: `water_records()` and `falls()` as `WaterBody` reaches and ponds and the pond mask; the signature, the changed region |
| `scenes/states/authoring/terra_editor.gd` | `TerraEditor` (`AuthoringEditor.terra`): gestures as history entries, the inverse builder, the shared landing, the tool routes and the peers' apply (see "The editor") |
| `native/src/terra_bridge.cpp` | `TerraDerive.doc_heights()` and `doc_heights_diff()`: H2 at the document's samples, whole or as the tight differing rect |
| `utils/terraform/terra_kinds.gd` | `TerraKinds`: the GDScript registry, one preload line per kind; `script_for(id)`, `name_of`, `ids()`, `table()`, `problem(id, data)` |
| `utils/terraform/kinds/<name>/<name>_kind.gd` | one script per kind (layout, `validate`, `bounds`, label, defaults); `kinds/kind_layout.gd` holds the checks they share |
| `utils/terraform/rules/ground_rules.json` | the ground table (12 classes, 11 rows) and the look parameters the Painted cards read |

`utils/terraform/` is kept apart from `utils/terrain/` (today's shade field and back caster) so the
old code is easy to delete when the core replaces it.

## The grid

The derive grid is the map document's own frame, doubled. For a document of n samples on an axis
(`MapDocument.samples_x()`), the derive has `2 (n - 1) + 1`, spanning the same extent: sample
(i, j) sits at world `(-W/2 + i sx, -H/2 + j sz)` with `sx = W / (w - 1)` and `sz = H / (h - 1)`
computed in double inside `setup`. Every second derive sample is a document sample, so writing
derived heights into the document (phase 2) and the Painted read are strided copies. A 200 ft map
is 489 squared samples at 0.12492 m, a 320 ft one 781 squared; the document's 641-sample cap means
at most 1281 per axis. The two axes may differ by the document's rounding on a non-square map; the
slope and the distance transform use each axis's own step.

Primitive positions are world meters in that frame (the origin is the map center); a plane's base
is its height at the center. Halos are in samples, constants in meters.

## Primitives

A primitive is an id, a kind and a float list. Kind ids are stable and never reused: 0 to 8 are
built in, 9 is the folded sculpt raster, 10 to 15 reserved, new kinds start at 16.

| Id | Kind | Floats |
|---|---|---|
| 0 | plane | base, slope_x, slope_z |
| 1 | hill | cx, cz, height, radius, profile (the exponent of `(1 - t^2)`) |
| 2 | ridge | height, width, profile, then x, z per point |
| 3 | stroke | per dab cx, cz, radius, strength, mode (0 raise, 1 lower, 2 smooth) |
| 4 | river | width, depth, then x, z per point (drawn uphill is flipped) |
| 5 | pond | depth, then the outline's x, z per point |
| 6 | path | width, surface (a `TerraDoc.surfaces` index, 255 none), then x, z per point |
| 7 | wall | height, thickness, then x, z per point |
| 8 | paint | surface (a `TerraDoc.surfaces` index, 255 erase), then per dab ax, az, bx, bz, radius, seconds: one Paint stroke, `SurfaceStroke.dab`'s rule (four entries a sample, newest wins, a fifth drops the weakest; PI and PW are 4 bytes a sample, equal to `surface_weights` at the document samples). Paths enter the paint stage as coats in document order (the stage reads PM and the path primitives). The coat a held stroke appends to is cached per 64-sample tile (`CoatCache`: the entries under the coat and its per-sample coverage after the dabs seen), so a held frame applies only its new dabs; every edit but an append to that coat drops the cache, and the bytes equal a full replay (`test_terra_paint`) |
| 9 | sculpt | x0, z0, sx, sz, nx, nz, layers, then nx * nz height deltas (and as many smoothing-weight deltas with 2 layers): a folded run (see "Sculpt kinds and folding") |
| 16 | terrace | per dab cx, cz, radius, tier_m, softness (the riser's share of a tier, 0 to 1) |
| 17 | level | per dab ax, az, bx, bz (one frame's capsule), radius, target_y, strength, edge (0 flatten, 1 tier, 2 tier cut) |

Document order is the order compose applies. `append_dabs` grows a stroke, terrace or paint coat
and dirties only the new dabs' bounds. The terrace is not additive: it pulls the height composed so
far toward its tiers, so a terrace after a hill steps that hill.

## Kinds

Every kind is registered twice, once per side, and `test_terra_kinds` fails when the two disagree on
an id, name, stage, shape, header or stride (card terraform-p1-kinds, 2026-11-22).

- **Native:** `native/src/kinds/terra_kind_<name>.cpp` holds the kernel and ends in one line,
  `TERRA_KIND(16, "terrace", STAGE_COMPOSE, 0, 5, terrace_bounds, terrace_apply);`: a static
  registrar that runs when the library loads (SCons links every object file of `src/` and
  `src/kinds/`), so no table names a kind. `bounds` is the world box an edit can change, reaches
  included (a river's carve, a path's bench, a wall's pad), which is what the edit seeds; `apply` is
  a stamp's per-sample kernel (null for a line or water kind). The table is kept sorted by id and
  every lookup is by id, so nothing depends on the order the linker ran the registrars in (tested by
  `debug_kinds_in_order`); a repeated id is counted (`kind_conflicts()`, 0 in a sound build). A kind's
  stage decides its shape (a rect stage: stamp, a line stage: line, the graph stage: water) and the
  input its edits seed. `set_prim` refuses an unregistered id (returns false, nothing changes).
- **GDScript:** `utils/terraform/kinds/<name>/<name>_kind.gd` declares `NAME`, `ID`, `STAGE` (the
  native stage's name), `SHAPE`, `HEADER`, `STRIDE`, `MIN_ITEMS`, `LABEL`, `DEFAULTS` and static
  `validate(data) -> bool`, `bounds(data) -> Rect2` (the native box, empty for the whole map) and
  `describe()`; `TerraKinds.KINDS` lists one preload line per kind. The map reader and writer
  (`MapTerrainIO`) take kind names and validation from it: an unknown id refuses the whole section
  ("made by a newer version"), a primitive its kind's `validate` refuses is dropped.

| Shape | Kinds | How the stage runs it |
|---|---|---|
| stamp | plane, hill, ridge, stroke, terrace (compose); paint (paint) | `stamp_rect`: zero the stage's outputs over the rect, then each primitive whose bounds meet it, in document order |
| line | path (paths), wall (pads) | the stage's solve builds and grades each line, then its rect body |
| water | river, pond (water_solve) | one graph solve over every body (`terra_water.cpp`) |

A new tool is one kind folder, one kernel file and one registry line, plus a rebuild: the terrace
was added that way (its folder, its kernel and the `KINDS` line; the test corpus, the golden case
and the update equals build step are tests). A water kind is the exception: water is one graph
solve, so a new one (a spring, say) is an edit of `terra_water.cpp`. A new rule is one row in
`ground_rules.json`; a new stage is a `StageDef` row and its body.

### Drawn water

Card water-data-model (`terra 24 drawn water`; W1 of the live water build, from the probe
`water-live-data`, `D:/dev/tabletop/docs/research/2026-11-30-live-water-architecture/`). Kinds 4 and 5
stay the shapes a generator writes (a finished course, a closed outline: landforms' rivers and
lakes); kinds 18 and 19 are the shapes a hand draws. New ids rather than 4 and 5 redefined: a lake
as dabs would be lossy, and the generators' rivers keep the outlet sweep whose falls and chutes the
low-falls tests pin.

- **Drawn river (18, `river_drawn`): [width, depth, flow, x, z ...]**, the line as recorded (the flow
  slot is read by nothing). The derive smooths it with a short symmetric window
  (`profile_condition`) and solves it as the continuous profile (next bullet), so a new pen point
  moves only the last 1.5 m of line. The reach grammar below solves the generators' courses (kind 4)
  only.
- **The continuous river and the snapped fall are the drawn river** (owner board 223, 2026-12-10:
  "Merge it into the main game, snap on by default"; one model with no switch since `terra 52 one
  river one snap`).
  A drawn river (18) is solved by `native/src/terra_river_profile.cpp`: its level is the ground under
  the line less the freeboard, closed over gaps under `GAP_M` by a 1D morphological closing (so a
  narrow trough is bridged at the LOWER rim's level, and a source beside one is an ordinary river end,
  card river-gap) and taken as a running minimum, so it never climbs and has no reaches: on an even
  slope it eases down in small steps with no fall record (up to 0.15; on 0.30 light records form),
  and stands about 0.5 m under flat ground. A fall is a weighted record (`fall_w`, 0 at a 0.45 m drop
  over the fall window, 1 at 1.05 m) with a plunge pool (`POOL_*`, `PLUNGE_PER_DROP` 0.3 of the drop).
  The snapped fall (the snap with its edge, pool and freeze rules) decides a fall as soon as the pen comes within the look-ahead of a ledge it heads for, from the stroke's
  settled prefix and the ground only (peers derive the same fall): the brink pinned on the ledge's
  edge line across from the deciding pen point, the run square down the cliff's own downhill whatever
  the stroke's angle, one fall per ledge (a redraw over the same ledge reuses it) with a pool sized by
  its drop, and nothing of a decided fall follows the pen afterwards. The painter reveals it over time
  (`PainterFallLanding`; the carve hidden until its water reaches it, docs/history/painter_log.md "A snapped fall's
  carve arrives with its water"). The model lives in the native library, so every peer runs the same
  one; `TerraRiverProfile.active()` (true wherever the native class is registered) tells the
  painter so. Known open items (river-ship): a press at a tier's foot drawn up stands at the tier's
  level (rule 1 below not met; `test_a_press_at_the_tier_s_foot_drawn_up_carves_too` pending), and on
  the corpus east flank the painted field draws water at samples the derive holds dry
  (`test_a_release_draws_its_preview_or_its_water_on_every_frame`'s lawn check and
  `test_a_chute_s_painted_water_stands_in_the_derive_s_water` pending).
- **The drawn order is the flow** (card river-direction, board item 171, the owner's rules of
  2026-12-06; `terra 30 drawn order flows`). Rule 1: a drawn river is never flipped, held or settled.
  Pressed on low ground and drawn up into high ground, it is carved through the high ground at the
  level it started at (the running minimum: no fall, no reversal); pressed high and drawn down, it
  falls. The flow slot (`data[2]`) is written 1 and read by nothing; the flip of a river drawn uphill,
  its stored sign, `FLOW_GUARD_M`, the held `hold_drawn` case and `anchored_up` are gone. A
  generator's course (kind 4) drawn uphill is still flipped. Rule 2: a gap along the course narrower
  than `GAP_M` (4 m, at its rims) and at least `FALL_MIN` deep, between two raised grounds, is
  filled (`fill_gaps`, which replaced fall-release's `bridge_notches`): the river's ground across it
  is raised to the higher rim's crest (the highest ground within `GAP_M / 2` on either side), so the
  river runs on at the upper level and any step is at the lower rim's edge, and the carve raises the
  ground beside the channel to the gap's top (`River::fill`, `GAP_SHOULDER_M` 1.5 m past the water,
  then falling away at `GAP_SIDE_SLOPE` 0.7) so the water is on raised ground, never an aqueduct.
  The solve reads the ground `GAP_M / 2` behind the source (`gap_lead`): a press in a Sculpt Tier
  outline's gap is on the filled gap (a fall off the tier), a press at the foot of a single rise is
  not (rule 1 carves it). A wider gap follows rule 1. `water_records` gives each river's
  `gap_fill`; `tests/unit/test_terra_river_direction.gd` holds the rules (the c and l strokes, the
  tier's foot, 2 m and 8 m gaps).
- **History: the reach model's held drawn river** (`terra 32` to `terra 34`; the native code went with
  `terra 52`, when the continuous profile became the only drawn river: it bridges a gap from the line
  itself and needs no look-ahead, no face cut and no held memory, and the held frame's `AHEAD_TAG` in
  the flow slot is read by nothing). What it did: a held river looked ahead for the gap fill (card
  held-today, the owner's board 174 note: the held brush never drops at a ledge the finished river
  bridges). While the pen is
  in such a gap its far rim is not on the line yet, so the held solve saw a lone step: a fall at +0.46 s,
  and in the pool phase (line under 2 m) the pool's level sank 1.30 to 0.65 m frame by frame. Each held
  frame's kind 18 data now carries `AHEAD_TAG` (-100) less a reach (`TerraWaterLive.AHEAD_M`, 4.5 m) in
  the old flow slot; the solve reads the ground that far past the tip along the line's last 1.5 m for
  `fill_gaps` only (never carved, never a level; `water_records` `ahead_used`). With no rim ahead
  nothing changes, so a real fall appears when it did. Saved maps' slot is 1, 0 or -1 (no look-ahead),
  and the release sends the untagged line. `test_a_held_tip_in_the_outline_s_gap_looks_ahead_to_its_far_rim`.
  The same tag holds a fall's foot (round 2, `held_face` in `terra_water.cpp`, `FACE_*` in
  `terra_stages.h`): with the pen on a falling face (steps of 0.3 m/m or more, within 4 m behind the tip,
  0.1 m down already, and the ground 1 m ahead still falling or the tip under 1.5 m past the foot) the
  held line ends at the face's lip, so no foot pool is carved or shown at an in-between bottom (the
  film's 0.35, -0.15, then a -0.15 foot deepened to -0.80); the fall lands once, at full height, when
  the pen is 1.5 m past the foot. `water_records` `face_held`; `test_a_held_fall_lands_only_at_the_face_s_foot`.
  Nothing crosses the lip before the fall lands (card water-draw-polish, `terra 34 held lip holds`): the
  held end was the lip's point, but a channel's round end reaches its half width past its last point, so
  over the face the end cap stood the upper reach's water (1.35) over the lower ground (0.00 and 0.29 in
  the film's c stroke: 1.35 m deep in a 0.9 m channel, no fill inside a channel), drawn as the teal ring
  round the pool for the second before the landing; when the smoothing let the line one sample further
  (two landings) it reached further still. The held end is now cut back to the lip less the half width,
  and so is a pen within the half width before a lip (`lip_ahead`: the first step past the tip falling at
  `FACE_SLOPE`, the ground `FACE_PEEK_M` on `FACE_MIN_DROP_M` lower). Held only: settled rivers and the
  corpus digests are unchanged. `test_a_held_river_s_water_never_crosses_the_lip` (27 film sends,
  `tests/fixtures/held_lip_walk.bin`: the water is never deeper than its channel).
  The landing shows in one frame (card water-draw round 2, GDScript): the carve and the live grid land in
  the derive's frame, and the painted curtain used to follow one or two frames later from its worker (a
  jagged grid pool with no curtain for a frame). The held follow whose derive holds more falls than the
  one before (`PainterWaterField.falls_in`) is now updated on the main thread in that frame
  (`_land_now`), so carve, curtain and foot pool appear together. It does not soften the carve itself
  (the frame's 50k changed px): an eased drop shared by the carve and the water would need native held
  work. An unroll of the curtain in the arrival was tried and dropped (0.3 s of bare carved basin).
  `test_painter_water_landing.gd`.
  Once landed the foot holds (card held-ease, `terra 33 held foot holds`): the fall pin's arcs are sums
  of the resampled line's segments, so an arc of exactly `FALL_RUN` (six 0.25 m steps) or
  `FALL_CLIFF_RUN` lands one last bit either side of it, and which side changed with every frame's line.
  The foot flipped by one point (0.00 or -0.15 there), the reach below it by a lattice step (bottom -0.80
  or -0.65), and the carve under the curtain with it, on alternate held derives for the rest of the hold:
  the owner's "jitter" at 3-4 s (board 175b). An arc within 1e-9 of the run counts as within (the rule
  as written, `<=`), held and settled alike, so a release lands the held foot and a settled river no
  longer depends on float noise (or platform). It moved one corpus river (80 of 198 digests: the
  tributary off the west hill in square, wide, terraced and switchback): its fall's lip moves two points
  (0.5 m) upstream, where the sixth point of the run now reaches `FALL_MIN`, and the reach above, freed
  of the face's shoulder samples, stands at 5.80 instead of 5.55 (the fall 5.90 m, was 5.65).
  `test_a_held_fall_s_bottom_does_not_alternate`, `test_the_settled_fall_s_bottom_is_the_held_one`
  (test_terra_river_direction.gd).
- **A steep step falls straight down** (card straight-falls, the owner's note of 2026-12-06; `terra 31
  steep steps fall`). A step of `FALL_MIN` (0.75 m) up to `CHUTE_MAX_M` (2.5 m) is a fall record, not a
  chute, when the ground under the course (after the gap fill, so a ledge with other raised ground
  within `GAP_M` is still rule 2's) falls `STEEP_STEP_SLOPE` (0.8 per meter, 39 degrees) or more over
  some `STEEP_STEP_WINDOW_M` (0.5 m) of arc within `FALL_RUN` (1.5 m) of the step's shared point
  (`steep_step` in `solve_river`). A Sculpt Tier face reads about 1.27 per meter of its height (0.95 for a
  0.75 m tier, 1.96 for 1.5 m); the even slopes the reaches rule gathers into chutes read their own slope
  (0.15 to 0.25), so they stay chutes, as do tall steps' rules (2.5 m or more: a fall either way). Past
  any fall's lip the bank's fill holds the lower reach's level, not the soft lip's curving line, so the
  ground beside the curtain is never raised (`carve_rect`, `face`). Before it the film's scene c (a river
  off a 1.5 m Sculpt Tier outline) stepped 2.15 m as a chute: the meadow beside the channel was raised up
  to 1.33 m and sloped back down over 3.75 m (the "ramp"); now it is one fall record and the ground
  below the lip is not raised at all (0.00 m, on the line and 1.9 m either side; a 3 m ledge's fall had
  raised its banks 0.99 m under the curtain). The bridge marks a reach whose step down has a fall
  record `chutes = false`, so `WaterFalls.is_drop` draws it as a fall. The corpus digests: no river's
  levels, falls or chutes moved (WL, LN, falls the same); the ground beside its tall falls did (H1, H2
  and what reads them). `tests/unit/test_terra_straight_falls.gd` holds it (scene c, lone 1, 1.5, 2.4
  and 3 m ledges, a 0.6 m one under `FALL_MIN`, a 0.25 slope that stays chutes).
- **Its step grammar is kind 4's** (W1b): each reach stands its dead band under its top (a head or
  a fall's foot, with no arc behind it, reads the ground `LEAD_M` 6 m ahead: no brim-full head, a
  plunge pool under a fall); a reach shorter than 6 m runs on as the reach the ground would start
  next, so steep slopes group into fewer, taller steps (0.15: 1.40 m chutes, as kind 4); a short
  reach that a fall or the open end cuts off keeps the level above while the ground holds it with
  0.05 m to spare, else (under `FALL_RUN` above a fall) becomes the fall's face. Only the tip zone
  (`TIP_M` 11 m) is re-decided as the outlet sweep would: a short last group stops at the end's
  ground, and a short joined last reach pulls the one above it down to the join (a 10 m flank into
  the main river is one reach, as kind 4). Where the law wins: kind 4 decides reaches from the
  outlet and merges back 25 m and more, so an open drawn river may keep a riffle 2 to 5 m before its
  end (0.05 and 0.10 slopes: one step more than kind 4), and a 0.30 slope groups in 2.1 to 2.25 m
  chutes where kind 4's merge order makes some 2.70 m falls. `test_terra_reaches` and
  `test_terra_low_falls` run every ground as both kinds.
- **Dabbed pond (19, `pond_dabs`): [depth, ax, az, bx, bz, r ...]**, capsules in the order laid; a
  negative r is a dry dab (the last dab over a point decides it). The derive keeps the pond's signed
  distance per sample between derives, so an append updates only around its dab; an undo is the
  replace with the dabs from before (a truncate), which rebuilds it whole. A pond erased whole holds
  no water and no record. The bridge rasterizes its `pond_mask` from the dabs, holes included.
- **Every river replace** (either kind) marks only from its first changed point (`solve_water`),
  and the bank noise reads the drawn arc, so a growing tip does not slide it.
- **Tools.** The pond brush lays dabbed ponds (a press inside or a stroke touching one appends to
  it; an erase appends dry dabs or removes a pond it covers); a press inside an outline pond still
  merges into its outline. A stroke's frames are kept as few capsules (`TerraWaterTools.with_capsule`:
  one a frame cost the derive and the bridge's mask per capsule, 355 for a 5 m pond stroke, and the
  water landed about 1 s after its carve; merged within 2 % of the radius it is 18, and the water
  lands with the carve); the bridge rasterizes a dabbed pond's mask row by row
  (`TerraWaterBridge.rasterize_dabs`). The river tool adds drawn rivers (kind 18) in the order drawn
  (the drawn order is the flow; there is no flow sign any more).
- **Laws:** `tests/unit/test_water_live_data.gd`. `TerraDerive.river_course(kind, data)` returns a
  river's course; `dab_pond_us()` the last derive's dabbed-pond rim build and raster update.

## Sculpt kinds and folding

Card terraform-p2-sculpt-kinds (2026-11-22) ported today's sculpt (`HeightBrush`, `HeightStroke`)
onto primitives for card 6's tools:

- **Raise, Lower, Smooth: stroke (3).** The falloff is HeightBrush's `(1 - t^2)^2`. A held frame's
  capsule becomes point dabs at most radius / 4 apart (`StrokeKind.capsule_dabs`), sharing the
  frame's exposure so they lay down the capsule's volume (`KindLayout.capsule_points`); raise and
  lower carry `HeightBrush.raise_speed(radius)` x seconds meters. Smooth dabs add seconds of
  exposure times the variance of HeightStroke's box for their radius (`smooth_box_var`: half width
  `HeightBrush.smooth_kernel`, 0.35 of the radius) to SW (m^2 s). HeightStroke's repeated per-dab
  smoothing is diffusion confined to the swept ground, so the smooth stage diffuses by `4 SW` in
  `SMOOTH_PASSES` 4 passes, each moving a sample to the mean of a box of a quarter of that variance
  read from the pass before (half width up to `SMOOTH_R` 24 samples a pass), box sums from an exact
  fixed-point summed-area table. Since terra 17 smooth (card terraform-p3-smooth, GAP-S1): the one
  pass from the raw heights before it reached ground the brush never swept, so a held mound kept
  its crest and stood 3 degrees steeper than HeightStroke's by the smooth path, keeping rock patches
  (`test_terra_smooth_mound`: now 1.5 degrees under off, 227 mm worst and 29 mm mean against
  HeightStroke; what is left is the brush's order, which the passes do not keep). Since terra 18
  smooth bounds: each pass runs only over the bounds of the smooth-weighted samples the next pass
  (or the tile) reads, and builds its table over those bounds grown by a box; the bits are the same
  (no digest moved) and a held Smooth's stage fell from 2.1 to 1.3 ms a frame (headless, 25 tiles;
  the one-pass stage of terra 16 took 0.4).
- **Flatten, Tier, Tier cut: level (17).** Capsule dabs (HeightStroke's distance to the segment):
  flatten approaches `target_y` by `1 - exp(-4 w seconds)` per dab; a run of tier dabs at one target
  is one completed tier stroke, `HeightBrush.tier_goal` ported to C++ (`LevelKind.flatten_dab`,
  `tier_dab`).
- **Against HeightStroke** (`test_terra_sculpt_kinds`, the same 60-frame stroke both ways, 200 ft
  map, radius 3 m, 2 s): raise and lower within 3.0 mm, flatten 17.2 mm, tier and tier cut under
  0.1 mm, smooth 150 mm at worst (1.3 cm mean; the card's bar was 5 cm, missed: one pass cannot
  follow 60 passes where the blur is as wide as the feature; the exact port is open).
- **Folding.** `TerraDerive.consolidate(ids)` (`terra_consolidate.cpp`) takes a run of consecutive
  compose primitives (strokes, levels, terraces) and returns one sculpt raster per 64-sample tile the
  run changed: compose from the same start without and with the run, the difference as heights and,
  where the run smoothed, a second layer of smoothing weight. Put in the run's place by one splice,
  the rasters derive within 2e-7 m of the run; the inverse splice restores every digest. Peers get
  the rasters as data. A fold freezes the run's reading of the ground before it (a level or terrace
  over a hill moved later); a folded smooth stroke's weight stays live. Tiles run on the pool;
  nothing is written; empty while an async derive runs. At 320 ft, 4096 dabs: consolidate 6.9 ms, 124
  rasters, full derive 28.4 ms folded (30.4 live). `TerraSculpt` (when to fold: KEEP_LIVE 8,
  CONSOLIDATE_DABS 4096) is card 6's.

## The stage chain

`derive()` runs the stages over what the pending edits dirtied; `derive_full()` over the whole map.
It is one loop over `STAGES[]` (`terra_stage_table.h`), whose rows declare each stage's shape,
reads, writes and halo; nothing else names a halo. The arrays are inputs (the primitive groups and
the ground table, changed where the pending edits seeded them), per-sample arrays and one solved
record (the water levels). A rect stage's region is the change in its per-sample reads grown by its
halo, plus the change in its input and record reads, plus the seeds its own line solve added. The
loop snapshots each per-sample write per tile, runs the body and diffs each write bit for bit
(memcmp, so -0 and +0 differ), so the next stage sees only real change, array by array. A solve
tests its read points against the change in its per-sample reads, ungrown. Every stage is a
per-sample pure function of whole-map inputs with a fixed summation order, so a rect gives the
same bits as the whole map: update equals build. A `static_assert` (`table_ok`) proves the order:
each read is an input or an earlier stage's write, and each array has one writer.

| # | Stage (`name`) | Shape | Reads | Writes | Halo (samples) |
|---|---|---|---|---|---|
| 1 | compose | rect | compose prims | Hraw, SW | 0 (each kind's bounds seed it) |
| 1b | smooth | rect | Hraw, SW | H0 | `SMOOTH_R` x `SMOOTH_PASSES`, 96 |
| 2 | water_solve | graph | H0 at each body's read points, water prims | levels | exact read hit (`reads_hit`) |
| 3 | carve | rect | H0, levels | H1, WL, LN | 0; a moved level marks its arc bbox + `hw + CARVE_REACH_M` (5.5 m) as changed levels |
| 3b | paths | line + rect | H1, WL, path prims | Hp, PM | 0; a moved profile seeds `hw + PATH_REACH_M` (1.7 m) |
| 4 | pads (footprints) | line + rect | Hp, WL, wall prims | H2, FM, WM | 0; a moved pad seeds `thick + PAD_REACH_M` (2 m) |
| 5a | slope | rect | H2 | SL | `SLOPE_R` 1 |
| 5b | distance | rect | WM, PM, FM | DW, DP, DF | the largest cap, 48 (caps 48 / 24 / 24) |
| 5c | look | rect | H2 | HB, CV | `LOOK_WIDE` 14 |
| 5d | paint | rect | paint prims | PI, PW | 0 |
| 6 | rules | rect | H2 WL LN SL DW DP DF PW PM PI CV, ground table | CT | 0 |
| 7a | shade_blur | rect (doc) | H2, painted plan | SHB | 4 (`SHADE_BLUR_R` 2 doc samples) |
| 7b | shade_smooth | rect (doc) | SHB, plan | SHS | 4 |
| 7c | shade_gradient | rect (doc) | SHS, plan | SHG | 2 (`SHADE_DIFF_R` 1) |
| 7d | shade_steep | rect (doc) | H2, plan | SHT | 2 |
| 7e | shade_pack | rect (doc) | SHG, SHT, plan | SHD | 2 |
| 7f | rule_fields | rect (doc), snapped to tiles, deferred on held frames | H2, plan | RF | 26 (`RULE_R_MAX` 12 + 1 doc samples) |
| 7f2 | wet | rect (doc) | the rules' reads, plan | WD | 0 |
| 7g | zone | rect (doc) | PI, PW, WD, plan | ZN, ZC | 2 (`ZONE_BLUR_R` 1) |
| 7h | skirt | edge | H2, plan | SK (record) | 0 |

The Painted stages (card terraform-p3-painted-native, 2026-11-29; `terra_painted.{h,cpp}`) make the
inputs the Painted ground reads, which the game still makes in GDScript from the bridged document;
phase 3's later cards switch the consumers. They run on the DOCUMENT grid (kind `doc`: one value a
document sample, derive sample (2a, 2b)), read H2, PI and PW there at stride 2, and keep their change
in derive samples, so the loop and the halos are the same; each row's halo is twice its reach in
document samples. Each body is a line-for-line port of the game's pass, bytes equal
(`test_terra_painted_native.gd`): `GroundShadeField` (SHD its texels, the rest its intermediates),
`TerrainRules.sample_fields` (RF, curvature and steep), `GroundZoneMaps.zone_region` and
`char_region` for a map without biomes (ZN RGBA8, ZC R8) and `TerrainMeshBuilder.write_skirt_region`
(SK, the skirt's vertex mirror per boundary sample and ring). The rule fields' sliding sums start at
their rect's corner and are not exact, so their bits depend on the rect: the stage computes each
tile's document block as one `sample_fields` rect (the row is `snap`ped: its region grows to whole
tiles), which equals the GDScript over those blocks bit for bit and the game's whole-grid
`grid_fields` to 1e-10 (about a fifth of the floats differ in their last bits; the game's own
`settle_heights` over a dirty rect differs from its build the same way). Their whole-map inputs are
the painted plan (`TerraCore.painted_plan(doc)`: the document step and extent, the rule constants,
the zone plan, the skirt's fall and ring distances, each the value the game's own pass computes,
`pow` and `cos` included); they wait until a plan is set
(`TerraCore.set_painted`), so a derive without one costs nothing. Cost (200 ft corpus, headless):
1.46 ms for all eight over the whole map; a 41-dab held raise over the rivers 0.18 ms a derive (shade
about 5 us a tile a pass, rule fields 7 us a tile). The ground's chunk streams or H2 tile textures
would be stages here too: phase 3 card 0 chose the displaced grid, whose tile exports are
`tile_bytes` kinds 4 (R32F H2) and 5 (the tile's rule fields) and `tile_range`, not stages.

The wet stage (card terraform-p3-shore-and-rock, `terra 22 shore`, `terra 23 shore gaps`; `wet_rect` in `terra_fields.cpp`)
is the wet dressing, which `WaterDressing.refresh` made in GDScript on the section maps before. Per
document sample it evaluates the ground table's wet rows (`ground_rules.json`: a class with `"wet":
"bed"` or `"wet": "shore"`) over the same fields the rules stage reads, so the shore is painted once,
by the table: R is the union of the bed rows (`1 - prod(1 - w)`), G the union of the shore rows, B the
depth in centimeters and A the wet line (1 under water, falling over `WET_LINE_M` 0.8 m from it and
off as the bank rises 0.12 to 0.45 m above the water). The layout is `WaterDressing`'s, so the
consumers (the Painted shader's `water_weights`, `GroundZoneMaps`, the scatter) read it unchanged.
Two fields serve the shore: `rise` (H2 less LN, the level of the body that carved the sample, which
carve writes; 1000 where no body did) keeps the band off high banks, and `bank` (DW less up to
`BANK_WANDER_M` 3.2 m of a two-octave world-position noise at 4.5 and 1.6 m, `bank_wander`) gives it
broad soft lobes rather than an even ribbon. The shore row's ceiling on `bank` is below zero (-1.0 m),
so the broad apron comes and goes (on the corpus 356 of 755 low samples 1-2 m from the water carry it),
and the `shore strip` row (dist_water <= 0.7, rise <= 0.3) keeps a narrow sand strip at every low
waterline, so the grass reaches the water only where the bank rises (round 3 of the card: with the
wander alone the grass reached low river banks too, and the wet band on grass read as an olive slab).
The strip's width trades against an authored pond's opening: at 0.7 m a pond's apron is a ring again,
uneven in width (open, `notes.md` "Round 5"). One distance field serves every body, so a tributary and its river, or an
authored pond and a generated one, share one bank. Past the water distance's cap a sample is all zero
for one compare. The `scree drift` row (concave `curv`, moderate slope) is CT's scree class at the feet
of steep ground: 416 of the corpus's 440 scree samples lie within 2 m of ground past 40 degrees
(`test_the_scree_row_sits_at_the_feet_of_steep_ground`), so no near-steep field was added. The stage runs on held frames too (not deferred): `TerraBridge.land_wet`
copies it into `MapDocument.water_dressing` at a settled landing, at a stroke's end
(`finish_held`, so the plants its release regrows read the new shore) and at the load, and while it
does the water editor's jobs leave the dressing alone (`WaterEditor.derived_dressing`). A session
without the Painted stages keeps the GDScript dressing. Cost on the 200 ft corpus: 0.47 ms whole map, 0.09 ms a derive of the 41-dab held raise.

`derive()` returns `usec` and `work` (tiles run) per stage name, `work.water_solved` (bodies
solved), and the changed tiles per layer. Card 2 kept every body as it was; the regions follow the
declared reads, so pads no longer re-run where only H1 or PM changed and rules no longer where only
H1 or HB did (their bodies never read them), and CT's change is the samples that changed rather
than the whole tile rect. The golden digests did not move.

A new stage is a row in `STAGES[]` (and an array in `ARRAYS[]` for each new output), a body in
`TerraDerive::rect_body` or a solve, and nothing in the loop.

H2 is the ground, WL the water level (H1 - 1 where dry), CT four control bytes a sample (base
class, overlay class, blend, wetness). The worker pool splits a stage by tile; the bits never
depend on the thread count. `derive_async()` runs a derive on a worker thread (a stroke's release);
poll `take_result()`, and touch nothing else until it returns a result.

## Portable maths

The derive is the authority peers agree on, so its digests must match on Windows, Linux and macOS
(x86_64 and arm64), unlike the scatter library, whose native parity is per platform. libm's `pow`,
`exp` and `atan` differ in their last bits between C runtimes, so the derive never calls them:
`terra_math.h` reduces the range and evaluates a fixed polynomial with `+ - * /` only, which IEEE
754 rounds identically everywhere under the build's `-ffp-contract=off` and no fast-math. `sqrt`,
`floor`, `frexp` and `ldexp` are exact by the standard and stay allowed. A new stage that needs
another transcendental adds it there. Hash noise is integer arithmetic.

## API (GDScript, through `TerraCore`)

`TerraCore.make_derive(doc)` returns a `TerraDerive` on the document's grid with the ground rules
set (null without the library). Then `set_prim(id, kind, floats)`, `append_dabs`, `remove_prim`,
`derive()` or `derive_full()`, and the queries: `height_at`, `water_at`, `raycast`, `falls()` (7
floats a record), `walls()`, `water_records()`, `tile_bytes(tile, kind)`, `tile_collision(tile,
stride)` (heights in meters and their step), `grid()`, `digests()` (FNV-1a of every array and record
list; the arrays hash in parallel on the pool, one chain each, unless an async derive holds it).
C++ stages built on a derive read `derived()`, a view of every array. For tests and this
doc: `stages()` (the table: name, shape, reads, writes, halo, reach_m), `arrays()` (name, kind,
bytes a sample), `array_bytes(name)` (a per-sample array's whole-map bytes) and
`debug_set_sample(name, i, j, value, dirty_all)` (sets one sample outside the chain and marks it,
or the whole array, changed for the next `derive()`). The Painted stages: `set_painted_plan(plan)`,
`painted_bytes(name, doc_rect)` (a document-grid array's bytes over a rect, the
texture's), `painted_fields(doc_rect)` (`sample_fields`' form), `painted_skirt()`
(`skirt_vertex_mirror`'s form) and `derive()`'s `"painted"` (each output's changed document rect);
the displaced grid's `tile_bytes` kinds 4 and 5 and `tile_range(tile, stride)`. The registry: `kinds()` (per kind id, name,
stage, shape, header, stride, ascending id), `kind_bounds(kind, floats)` (a primitive's world box),
`kind_conflicts()` and `debug_kinds_in_order(order)`.

## The derived record

Card terraform-p1-cache (2026-11-22). Digests only, never the arrays (owner, 2026-11-22: "we can go
with teh checksum approach"; plan Q1): a derive takes tens of milliseconds, the arrays would add
megabytes to every map and its late-join transfer, and the three-platform golden shows the derive
agrees everywhere CI builds. `TerraCache` (`utils/terraform/terra_cache.gd`) makes and checks it;
`MapTerrainIO` writes it as `terrain/derived.bin` beside `terrain/prims.bin` (format 6 only; bytes in
map_document.md "Terrain section (format 6)"), and `TerraDoc.derived` holds it in memory (`{}` for
none).

- **The key** is `TerraDoc.derive_key(size, extent)`: SHA-256 over the canonical `prims.bin` bytes with
  `next_id` written as 0, the derive grid (`TerraDoc.grid_bytes`) and `NATIVE_VERSION`. `next_id` is
  left out because the derive never reads it (it reads ids, kinds, flags, floats and order, all still
  covered), so an add and its undo keep the key; `TerraDoc.digest()` keeps `next_id`, because peers
  must agree on the id the next add takes. The record also stores the grid bytes and the core
  version, so `miss_reason` can say which part moved ("version", "grid" or "primitives").
- **The digests** (`TerraCache.DIGESTS`, 22): FNV-1a 64 of each per-sample array (Hraw SW H0 H1 WL
  Hp H2 SL DW DP DF PW HB CV PM FM WM PI CT), of the fall records (`falls`) and of the wall pads and
  openings (`walls`), all from `digests()`; and `water`, the first 8 bytes of SHA-256 over
  `water_records()` (river ids, receivers, half widths, fall counts, levels and lines; pond ids and
  levels), hashed in GDScript since the records are small. The intermediates are kept beside the
  arrays the game reads (H2, WL, CT, the water, falls and pads) because a mismatch that names the
  first diverging stage is the useful report.
- **At load** (`derive_and_check(terra, doc)`, which card 6's session calls): `derive_for` sets every
  primitive that is not muted in document order and runs `derive_full`, then `check` compares. A key
  that misses is quiet (status `miss`: the map simply re-derives); equal digests are `match`; any
  digest that differs is `mismatch`, warned once (one line naming every differing array and the
  count), the cross-machine determinism check peers rely on. The derive is handed back for reuse.
- **At save** `MapTerrainIO.serialize` writes the record only while its key matches the document, so
  an edit after the record was made drops it rather than saving it stale.
- **Size and time** (headless, indicative, 2026-11-22, the terraced corpus): the record is 331 bytes
  at every map size. Derive plus compare: 17.5 ms at 200 ft (489 x 489 samples: derive 15.3 ms,
  compare 2.1 ms) and 37.7 ms at 320 ft (781 x 781: 33.1 ms and 5.2 ms). With `digests()` serial the
  compare was 13.7 ms and 34.8 ms, as much as the derive at 320 ft, which is why it now runs on the
  pool (same values; the golden is unchanged).

## The session

Card terraform-p1-session (2026-11-22). `TerraSession` (`utils/terraform/terra_session.gd`, a Node
named `TerraSession` under the map root) is the core attached to a loaded map. Nothing reads it in
phase 1; phase 2's first card writes its derived heights into `MapDocument` (the S4 bridge).

- **The attach.** `MapSourceLoader.add_terra_session(root,
  doc)` is called from `_create_authored_root_async` right after the root shell is made, and adds a
  session only when the document has a terrain section and the library is built.
  Play and authoring open authored maps through that one function (`AuthoringController` and
  `LevelPlayLoader` both call `build_async` / `load_async`). The loader finds the terraform scripts by
  path, so a map without a section never loads them and the start-up script graph is unchanged.
  Switch off: no node, no `TerraDerive` (`TerraCore.derives_made` counts them), no signal; the built
  map's `MapFingerprint` equals the stripped map's in every key but `terra` (which reports the
  section).
- **Attach.** `attach(doc)` runs `TerraCache.derive_and_check` on a copy of the terrain document on a
  WorkerThreadPool task and keeps the derive it returns, so the full derive (about 33 ms at 320 ft,
  plus 5 ms of digests) overlaps the chunk build. `check` holds the result (status none, miss, match
  or mismatch, warned once).
- **Edits.** `apply(edit)` (`{"op": add | replace | append | remove | mute | unmute | move, ...}`)
  changes `doc.terra` at once and tells the derive the same change (`set_prim`, checked;
  `append_dabs`; `remove_prim`; a muted primitive is left out, since the derive has no flags; unmute
  and move re-set the primitives from that position, since the derive has no move), then starts
  `derive_async()`. An edit while a derive runs is queued and told on the landing; a told add, replace
  or re-set carries a copy of its floats, since `TerraDoc.append` grows the document's array in place
  (shared by reference): before card terraform-p2-sculpt round 3 a held add whose primitive a later
  frame appended to told those floats twice, and the settled derive no longer answered for its
  document (`test_terra_interleave`: shuffled releases, presses, undos and redos). Returns the
  primitive's id, or -1 with nothing changed.
- **Queries.** `is_ready()` (the plan's `ready()`; a Node already has a `ready` signal) is true when a
  derive has landed, none runs and no edit waits; `height_at`, `water_at` (NAN until then) and
  `digests()` (`{}` until then) answer only then, so the derive is never read while it writes.
  `settled` fires when it turns true.
- **Polling.** `_process` runs only while a task or derive is in flight and never waits: work is
  landed only once `is_task_completed` or `not is_busy()`.
- **Closing.** A session freed mid-derive parks its task or busy derive in a static list, let go once
  complete (polled on `process_frame`, `GroundZoneMaps`' pattern): `TerraDerive`'s destructor joins
  its thread, so dropping a busy derive would block.
- **Saving.** `attach` sets `TerraDoc.before_save` to `capture_for_save()`, which
  `MapDocumentSnapshot.capture()` calls first: when the session is ready and the record is not the
  settled derive's, it sets `terra.derived = TerraCache.make_record(...)`. While a derive runs the
  record is left alone and the writer drops it if stale.
- **Load A/B** (headless, indicative, 2026-11-22, another card's gate running beside it): a 320 ft
  flat map with the corpus through `build_async`, 5 rounds after a warm-up. Root ready: switch off
  median 257 ms (218 to 282), on 230 ms (221 to 284): no difference within the noise. The session
  landed one frame after the root in every round, a median of 14 ms later.

## The bridge

Card terraform-p2-bridge (phase 2 card 1, 2026-11-22; plan `phase2_plan.md` section 2). With the
switch on, on a map with a terrain section, the core is the ground truth: `TerraBridge` writes the
session's derived ground H2 into today's `MapDocument.heights` (document sample (a, b) is derive
sample (2a, 2b)) and its water into `water_bodies` and `pond_mask`, and the game's own consumers
build from them unchanged. The bridge law (`test_terra_bridge_law.gd`): after every landing
`doc.heights == derive.doc_heights()` bit for bit, and the bodies and mask equal `water_of(derive)`.

- **Load.** `MapSourceLoader._create_authored_root_async` adds the session first, waits for the
  attach's derive a frame at a time (`TerraSession.attaching()` / `poll()`), makes the bridge and
  swaps the whole height array (`swap_heights`) before `AuthoredLoadPrep` and the terrain build,
  so chunks, collision and skirt are built once, from the derive. A whole swap happens only there
  and in a new map's build: later swaps would strand the references `AuthoredTerrain` keeps.
- **Landings.** `TerraSession.take_changed()` is the union of the H2 rects (derive samples, the
  native `h2_rect` of each derive) since the last call; the bridge halves it (`doc_rect`) and
  `TerraDerive.write_doc("H2", rect, doc.heights)` writes the samples whose bits differ in place,
  natively (through the Variant's own packed array: GDScript shares packed arrays by reference),
  returning their tight rect. The rect goes to the authoring editor's queue
  (`HeightEditor.external_rect` during an external stroke, else `queue_heights` and `work`) or,
  without an editor, to the map's `AuthoredTerrain` (chunks, and the collision and settle on a
  release).
- **Held frames.** `TerraBridge.held(edit)`: `TerraSession.apply_held` tells the derive and runs
  `derive()` synchronously when nothing is in flight (else it queues as `apply` does), with the
  rule-field stage deferred to the next derive (`TerraDerive.set_held`), then `land(true)`.
  Releases, undo and live ops use `apply` (async); `settled` lands them with `land(false)`,
  heights then water. Under the displaced grid (card terraform-p3-held) a held frame of the
  authoring editor's stroke writes nothing into `MapDocument.heights`: the grid takes the changed
  tiles, the painted shade field the derive's shade texels (`GroundGrid.shade`, copied in place by
  `PainterGroundField`), the brush and the snap the stroke's live heights
  (`HeightEditor.external_derived` / `live_heights`, written natively; the brush marches them because
  `AuthoringEditor.is_sculpting()` counts a core stroke too since card terraform-p3-smooth round 2: on
  the collision, which follows only at the release, a held Raise's brush walked away from the camera as
  its mound rose and left a mound up to 3.5 m off HeightStroke's), and `TerraBridge.land_held`
  writes the stroke's heights into the document once, at `end_external`, before the collision,
  the followers and the scatter read them. The derive law (`test_terra_painted_law.gd`) checks it.
  Card terraform-p3-followers: an edge edit's skirt follows each held frame from the derive's own
  mirror (`TerrainSkirt.follow_derive` over `TerraDerive.painted_skirt()`), and the release's
  collision tiles are cut on a worker from a snapshot of the heights just written
  (`TerrainCollision.flush_async`), landing within 1.5 ms a frame with the old tile answering rays
  until replaced (Jolt builds a heightfield on the main thread when its data is set, so the landing
  is spread). The zone maps read no heights and the occlusion field is plan view, so neither has
  anything to follow mid-stroke (`compare/p3_followers/notes.md` in the suite's research folder).
  Card terraform-p3-release: the release's snap (the residual `doc_moved` queues and whatever the
  held frames had not drained, 4.8 to 6.9 ms of one frame at 320 ft) drains on the frames after it
  within `SNAP_BUDGET_USEC` (`HeightEditor.end_external`; the release's own last landings queue
  without snapping, `ending_external`), and the ground record `end_external` returned (props rows,
  followers, the water refresh, kept rocks, the regeneration) is filled in place on the frame the
  snap has drained (`releasing()` meanwhile; `has_work()` holds, so the gesture's landing waits and
  `finish_work()` fills it at once). The plants land where a one-frame drain left them
  (`test_terra_held_pipeline.gd`). A gesture records a held stroke's appends as one edit, folded in
  place as they come (`TerraEditor._fold_append`), not one per frame for `compact()` at the end.
- **Water** (card terraform-p2-bridge-water). `TerraWaterBridge.bodies(records, falls, doc)`
  (`TerraBridge.water_of(derive, doc)`) turns `water_records()` into today's model: one
  `WaterBody.river` per run of equal levels (a flat reach), consecutive reaches sharing the
  midpoint of the segment their level steps across (where WL changes level, and where a fall
  record sits, so `WaterFalls` finds the same lips), every 4th point of the 0.25 m line kept
  (WaterGeometry smooths it again); the record's half-width; the depth class nearest the
  primitive's depth, ties deeper (so `WaterMeshBuilder.hold_depth` never calls the carved bed
  perched); points past the map edge as the first reach's `beyond_up` and the last one's
  `beyond` (`RiverExits.split_line`). Ponds: the record's level, the outline rounded as the derive
  rounds it (Chaikin x3, closed) and rasterized into `pond_mask`. Ids: rivers in document order,
  their reaches downstream, then ponds, from 1, so a reload or a late joiner derives the same.
  Past `MAX_RIVERS` or `MAX_WATER_BODIES` it returns an error and the bridge leaves the water as
  it was (warned), never truncating; the tools check the caps first (card terraform-p2-water).
  Written only when `TerraWaterBridge.signature` (the water digest, the fall records, the water
  primitives' floats) moves, never on a held frame: at load by `swap_water` before
  `AuthoredLoadPrep` (so the dressing, flow and water build from it), and on `settled`, where the
  changed region (`TerraWaterBridge.region`: changed rivers' bounds, changed mask samples) goes to
  `WaterEditor.land_external(rect, record)`: the landing's `_land` / `_settle` / `_finish`
  (dressing, AuthoredWater, wet rocks through `WaterWetRocks`, followers,
  regrowth), filling `record` (`TerraBridge.last_water_record`) instead of the history; without
  an editor the bridge refreshes the dressing and AuthoredWater itself. Measured on the corpus at
  200 ft: 80 of 4677 derive-wet samples differ from today's wet set, all on the shoreline; the
  fall's lip, top and bottom equal the record's. A switch-on new map's water is its landform's
  rivers and ponds as primitives (see "New maps").
- **HeightEditor hooks**: `begin_external` / `external_rect` / `end_external` (a stroke whose
  heights another writer puts in; returns the ground record instead of recording) and
  `apply_ground(rect, before, record, redo, spread)` (the landing of an undo, redo or live `terra`
  op whose heights the core wrote).
- **New maps** (`NewMapBuild`): the starting landform is described once, as primitives.
  `LandformPrims.apply(kind, doc, seed, biome)` (`utils/terraform/landform_prims.gd`, called by
  `NewMap.create` through the spec's `prims` or `NewMapBuild.landform_prims()`, the script loaded
  by path) runs the recipe (`StartingLandform.apply`, which writes no heights and plans or carves
  no water: it returns its seeded draws as `form` hints, the river lines it draws, `rivers`,
  resampled at `WaterEdit.RESAMPLE_M`, and its crossings as placers, `crossings`), and adds: a
  plane; Valley a negative ridge on the bent axis (profile 2, its value at the floor's edge the
  floor's mean depth), flatten level dabs along the floor toward its fall, a bluff as one tier-cut
  run along the bank (a narrow bench under the face where the recipe had the cosine slope), a dry
  wash as paint; Hilltop hills (profile 2.3 for the cosine bump), the crown as one tier run (a disc
  and 12 lobes on its warped outline), the ledge as tier dabs along its arc; Terraces per plateau,
  lowest first, one tier run of capsule spines filling its rounded box (step edge wobbled by the
  recipe's noise); Lakeshore the plane raised by the rise with a negative hill about the lake, the
  lake a pond on the warped shore that goes round an islet hill by a slit; Gorge tier-cut dabs along
  the axis toward the floor's falling height; LandformGrowth's knolls as hills and tarns as ponds;
  each drawn river line as one river (its width, its depth class; an end inside the map reaches 1 m
  on so it joins a lake or the river it meets). On a map with room (`LandformGrowth.room`) the
  recipe's primitives derive first and `LandformGrowth.grow` places its extras on that ground and
  water (the knolls' and tarns' hints join the section). One synchronous derive_full, the heights,
  surfaces and water swapped in, the record made, then the recipe's placers set its crossings on
  the derived water (`place_crossing` where the course runs straightest over water, or an arch's
  `span_crossing` on its anchors). `LandformPrims.shape(doc, form, rivers, extra)` builds any other
  document the same way: the biome designer's proving ground (`ProvingGround.build`: its dome and
  ridge as sculpt rasters, its path as paint, its channel as a river), so every new map, the
  proving ground included, has a terrain section.
- **Flat reaches.** River levels are fitted with a dead band scaled with the slope
  (`native/src/terra_stages.h`, `terra_water.cpp`): the running
  minimum on the 5 cm lattice (`LEVEL_QUANTUM_M`); a sharp drop of `FALL_MIN` (0.75 m) within
  `FALL_RUN` (1.5 m) pinned as one fall step at most every `FALL_GAP` (6 m), running on down a
  cliff while each further `FALL_CLIFF_RUN` (1 m) still drops at `FALL_CLIFF_SLOPE` (0.3) or more,
  so a riser is one tall fall at its lip; the river split into sections at its fall-sized steps
  (the pinned falls, the join); per section a dead band of its mean slope times `REACH_TARGET_M`
  (8 m) within `REACH_DEAD_BAND_M` (0.5 m) and `REACH_DEAD_BAND_MAX_M` (0.7 m, so the sweep makes
  riffles only) swept from the outlet up; reaches under `MIN_REACH_M` (6 m) merged into the
  neighbor they differ from least, across any step but a section's bound, so where the slope
  steepens two riffles become a small fall and two falls a taller one. Every step of 0.75 m or more
  is a fall record; the carve's water stands at the nearer point's reach (the bed eases across the
  step), so WL holds one level per reach and a reach is one flat `WaterBody` (card 2). The law since
  card water-chute-dry (terra 27, 2026-12-02): every wet sample stands at its reach's level, or, on a
  chute's ramp, ON the chute's line (`water_records()` "chute", interpolated from the upper level to
  the lower, never climbing downstream, within the ramp's extent), since the painted water draws the
  chute there; where two rivers' channels hold a sample the higher water wins (a join).
  `TerraCorpus.water_law` checks it within 0.05 m. `TerraWaterBodies` makes a ramp one zone per tile
  whose slabs step down it (corpus square_40: 60 zones per level step -> 34). The spike's
  sloped rapids may return in phase 3. Measured (2026-11-22, before -> after): the corpus main river
  12 reaches of about 5 m with 0.25 m riffles -> 6 of about 10 m with 0.5 m; its tributary 4.8 m
  fall plus four 0.55 m riffles -> a 5.65 m fall and one 1.4 m fall; valley seed 7's river 6
  reaches of 15 m -> 3 of 29 to 43 m; the hilltop crown fall unchanged (5.3 m, then one 0.5 m
  riffle); a straight 40 m flank river off the hilltop crown 11 reaches (a fall and a ladder of
  0.45 to 0.7 m riffles) -> one 5.8 m fall and a calm 36 m reach. On uniform slopes 0.02 / 0.05 /
  0.1 / 0.15 / 0.3 over 52 m: 1 / 4 / 6 / 4 / 5 steps (`test_terra_reaches`).
- **Cost** (headless, indicative, 320 ft corpus, 60 held raise dabs, 2026-11-22): `apply_held`'s
  derive 2.0 ms median (p95 2.2) dry, 2.2 (p95 5.2) across the main river; the bridge's diff
  0.01 ms and row writes 0.01 to 0.09 ms median (0.6 ms p95 over the river). Today's chunk work
  after it is the consumers' cost, not the core's.

### Water from the derive

Card terraform-p3-water. On a section map under the switch the water that draws and the water that
plays both come from the derive's WL; the bridged bodies and pond mask (`TerraWaterBridge`) stay the
document's record (crossings, structures, walls and the save read them).

- **Look.** Painted: `PainterWaterField`, the bridge's `TerraWaterView`, draws `TerraWaterField`
  (below), falls included, and
  `AuthoredWater` makes no surface or falls mesh (`set_drawn(false)`; true again when the field lets
  the map go, so Classic draws its own). Classic: `AuthoredWater`'s meshes from the bridged bodies,
  as with the switch off.
- **Play, in both looks.** `TerraWaterBodies` (`utils/terraform/terra_water_bodies.gd`, a node beside
  the session under the map root, so it lives outside the painter): per 32-cell tile one
  `StaticBody3D` on `WaterSurface.LAYER` whose faces are the tile's wet cells (WL over H2 at all four
  corners) at WL, without a float class, so `WaterSurface`'s depth rule decides (a token floats
  `DRAFT_M` under WL where the water is `FLOAT_DEPTH_M` deep, stands on the bed elsewhere), and one
  `WaterZone` per level the tile's wet cells hold. `TerraBridge` hands it every settled landing and the
  load's `swap_water`: H2 and WL are diffed in place (`write_doc`), the tiles the moved rect reaches
  are cut on a worker and land within 1.5 ms and 4096 triangles a frame, each old tile answering until
  replaced (`TerrainCollision.flush_async`'s pattern). `AuthoredWater.derived` makes no per-body
  collision or zone there; it still makes the levels (the grid's ground), the flow map and the river
  exits. `WaterEditor.land_external` keeps the wet dressing, the followers, the wet rocks and the
  regrowth (`test_terra_water_play`).
- **History steps land at once** (card river-gesture). An undo or a redo (TerraEditor notes its
  stage in the bridge's `TerraBridge.HISTORY_META`; `TerraBridge.settle` reads it in the
  bridge's land()) hands the derive to the painted water in its own landing frame with `at_once`
  (`PainterWaterField.follow`: updated on the main thread, `PainterWaterArrival.at_once` ends every
  rise and ghost in the changed rect, no fall pour), so a redo's water comes with its carve and an
  undo's goes with it: undo and redo are both an instant cut. Before, the redo waited for the
  water's conversion and then replayed the fill from upstream: a bare carved channel with a dark pit
  at the brink for about 0.5 s, then 0.6 s of filling (river-explore's sheet_undo_5). The fill
  belongs to drawing a river, not to stepping through history. A peer's live op (`spread`) still
  arrives as a stroke does.
- **Water arriving** (card terraform-p3-arrival; owner, phase 3 Q2: "Fill from upstream"). A
  settled landing that brings new water or raises a level does not pop it in: `PainterWaterArrival`
  (`painter/painter_water_arrival.gd`, on the follow's worker over the update's changed rect) gives
  each such sample the rise still to come (from its old water's level, or from 5 cm under its bed
  where it was dry) and a start on PainterWater's one water clock (`p_clock`): along a river by the
  flow coordinate per owner (upstream first, the front across the new water in at most 0.6 s),
  through still water outward from where it is fed (a river sample or water already there), by
  straight-line distance to the nearest such source (part 3: a count of grid steps made the front a
  diamond, which the 45-degree camera showed as a hard-edged rectangle growing in the pond), and
  water fed by nothing as its level rises, its deepest sample first, so the front follows the bed's
  contours (card arrival-preview: timed from the lowest sample, a pond's first pool was a bullseye
  whose front cut across the basin as an ellipse), each sample at about the share of the body deeper
  than it (the body's depths at eight even shares, joined by straight lines in depth, so the edge
  stays on a contour), so the pool's area grows evenly (round 7: timed by its depth's share of the
  deepest, a flat-bottomed basin showed half its pool in two frames, then stalled; each sample's own
  rank, a staircase over the grid's uneven rings, bent a round pond's edge); each rises over 0.3 s,
  all within about 1 s. The shader reads the per-sample
  texture (`fld_arr`, RGF) per fragment while `arr_on` and the clock is before `arr_end` (the last
  rise's end): the four samples round the pixel, each's rise left on the clock, blended bilinearly,
  lower the depth it draws, and where that depth is under the bed nothing is drawn (fading in over
  3 cm). So new water's edge is drawn per pixel where its rising level meets the bed and travels
  across the carved bed with the front (round 4: a 2 cm film over the whole extent read "appears,
  then deepens", and the surface lowered per vertex met the ground in a regular zigzag along every
  bank); the wash's bands are soft while water is still to come (round 3's hard-edged deepening
  disc). Only water that stood there before rises as a surface (the vertex stage lowers a sample
  whose rise is under its depth). Look only: the field, zones and collision are final at once. A
  held frame starts nothing and shows the samples it moved at once; a rise elsewhere goes on. A map's
  first fill (the load) shows its water at once. `PainterWaterField.waiting()` is true from a settled
  follow until its first new water has drawn for 0.1 s of the clock, a patch and not a speck
  (`PainterWaterArrival.first_t`, `SHOWN_S`; capped at 1.5 s of real time). A released Water
  stroke keeps its preview (a veil of water: a pond's dabs, or a river's line within its half-width,
  drawn as one soft-edged shape on the ground in the water's luminous shallow blue, 0.75 opaque)
  until its bed (below) draws, then dissolves it over 0.2 s, a pond's from its outline in and a
  river's from its banks in onto its center line, the front wobbled by soft 2 m blobs, so it gathers
  onto the first pool or thins to a thread while the river's water enters at the head
  (`WaterBrush.bed_share`, `pond_shape`, `river_shape`, `pond_cover`, `TerraBridge.bed_frame`; card
  arrival-preview: held to the first water, the ribbon read as a gray film over the new bed and a
  pond's haze as water that drained before the real water came; round 7: a translucent blue over the
  tan bed, and any alpha fade of it, mixed to gray; card arrival-river-preview: the river's faint
  line-tool ribbon, faded by alpha, still showed a gray-blue film, and a veil drawing back from the
  tail toward the head reversed the motion just as the water set out), so
  the carved bed takes over and the water arrives over it; with no bed drawn it waits for the water
  (`WaterBrush.landing`, `TerraEditor.water_waiting`), so no frame shows none of the three. Switch
  off: nothing of this runs (`test_terra_water_arrival`).
  The bed under it (round 5; round 4's critic: the first water sat on uncut lawn, since the ground's
  bed and shore come from the wet dressing the water editor writes 0.3 to 0.5 s later): the
  conversion's worker also computes the dressing of the samples the landing moved, grown by the
  shore's reach, from the derived levels (`WaterDressing.block`, compute()'s bytes for the same
  water); `TerraBridge._draw_bed` writes it into the document's dressing and the ground's texture
  as the conversion lands, the painted water follows the landing only then, and the water editor's
  dressing replaces it (its record keeps the dressing from before: `land_external`'s `prior`). So the
  carved sand bed and beach draw under the held preview and the water arrives over them. Probes of
  the other two structures (the arrival held until the dressing lands; the preview held over the
  unreached bed) are in the card's notes. Plants in new water go on the landing, under the held
  preview (round 5; round 4 waited for the water and a tree in the channel cast a hard teal shadow
  on the carve; part 2's first form): the
  scatter keeps plants out of the document's water, which the spread landing writes 0.5 to 1.5 s
  later, so `TerraBridge.land()`, on the landing that starts a water conversion with an authoring
  editor, keeps the moved rect and, on the frame the painted water's first new sample draws
  (`TerraBridge.water_waiting` false; at once without painted water; round 3 hid them on the
  landing, two frames before any water: a bare bed), hands TerraWaterBodies' H2 and WL over it to
  `ScatterHide.hide_wet` (`utils/scatter/scatter_hide.gd`, made on the
  scatter's `hidden` by path): every row over water at least 5 cm deep has its settled instance
  collapsed in place (the Painted grass marks are those instances) and is listed hidden;
  `cells_applied` names its cells, and the painted trees and bushes read the rows less the hidden
  ones (`PainterTreeRows.drawn_rows`). The rows stay the document's. `TerraBridge.step()` shows the
  rows the regeneration kept once the conversion, the water editor's landing and the scatter's
  regeneration are done; a regeneration that removes a hidden row does not shrink it into view.
  Cost: 1 to 4 ms on the landing frame at 320 ft (release worst frame unchanged in an in-run A/B);
  `TerraBridge.hide_wet` false is the old behavior (`test_terra_wet_hide`).

A held live river keeps its drawn order and lands as held (card live-fall-steady, look-pending, board
170; since card river-direction a drawn river keeps its drawn order held or settled, and
`hold_drawn` is gone: "The drawn order is the flow" above). Until then, while held, `water_topology` takes a drawn river's direction from its stored flow sign, never from the ground (`hold_drawn`, passed by every held
derive): the press stays the source even when the pen climbs a rise. At the release
`TerraWaterLive.end_river` sends no final line once a held edit was sent (`keeps_held`), so the river
lands as it was last held and is not solved again. Why: the mid-stroke flip drained the pool above a
fall to a bare scar, and the release's re-solve of the finished line moved the carve at a fall by up
to 2.35 m, so the ground hid the fall's white for about 0.3 s (c_river_fall: hold frame-diff max
39.7k to 19.4k px, release max 31.6k to 4.9k; b_pond and a_river unchanged). The cost: a held river
gets no final curve fit and no rise routing (`WaterBrush.through_rises`) of its finished line, so a
river drawn over a rise settles where it was held (c_river_fall: a fuller white lip at the top pond
and a bank lump at the fall's foot). The settled derive after the release still decides the
direction as before.

A short river keeps its pool (card river-gesture). Until a held line is `StrokePath.MIN_LENGTH_M`
(map meters) long the live stroke shows a pool at the press (`TerraWaterLive.river_data`'s stub); a
release whose line is under the gesture's own 2 m (world) gate used to cancel the stroke, so the pool
it showed vanished in one frame with no word (river-explore's extend film). Now
`WaterBrush.end` keeps it whenever a held edit was sent (`keeps_held`): what the held stroke showed is
what stays, a small pool or spring, and an undo takes it back. A click with no drag leaves the same
small pool.

Redraw merge (`TerraRiverMerge`). A river drawn along a drawn river already there edits that river instead of
laying a second one over it, as edits of the stroke's own gesture, so undo takes it back whole, the
derive stays a pure function of the document and a peer applies the same edits:
- Pressed inside a river (`TerraRiverMerge.river_at`: within the two half-widths of its line), the
  stroke edits that river from its first held frame (`TerraWaterLive._merged`): each frame sends the
  river with the line so far spliced in (the old line up to the stroke's start, the stroke turned
  round when drawn against the old flow, the old line on from its end; the wider width, the old
  depth). Nothing is sent until the line is `StrokePath.MIN_LENGTH_M` long, so a click in a river
  changes nothing. A line carried on past an end extends the river; one that leaves it sideways
  (under 60 % of its points within reach or past an end, `share_along`) puts the river back and goes
  on as a river of its own, so a branch drawn out of a river still works. No held hold while merging.
- Pressed outside and run along a river (60 % of its points within reach, `merge_of`), the merge
  lands at the release (`TerraWaterLive._merge`): the stroke's primitive removed, the old line
  replaced.
Why the spike still showed two falls (card river-merge, probed with a dump of the document and
fresh derives per primitive): the derive was never doubled; its merge ran only at the release, so
the held stroke was a second river all the way down, and the testbed's screen driver laid the
second stroke on the plane of its press's ground, the first river's carved bed, 2-3 m off the first
stroke on the plateau, so the merged fall moved 1.9 m and the reversed redraw did not merge at all.
The reach is the two half-widths added for the same reason a hand gives: the pointer meets the bed
under the water, a meter off the surface it traces.

A held live water stroke (`TerraWaterLive`, `TerraBridge`'s "Live water") hides plants in
the shaders instead: while `WaterGrid.plants_on`, the wind foliage and the Painted plant and grass
marks collapse every instance on the water grid's water and wet layers (`live_water_give` and
`live_wet_keep` in `shaders/live_water_hide.gdshaderinc`, global `live_water_tex` and `live_wet_tex`).
On a release the grid's drawing goes once the painted water has drawn it all
(`TerraBridge.drop(keep_plants)`), but its layers stay bound to the plants
(`WaterGrid.hand_plants`, `handed()`) until `TerraBridge.hand_over` sees the finished scatter take
over: ScatterShrink nodes seen since the drop (`ScatterShrink.running`) and back to 0, and nothing
landing or regenerating; then `WaterGrid.release_plants(RELEASE_FADE_S)`, the release fade.

The release fade (card water-ring round 3): `live_water_b.y` is the give-way's strength, eased from 1 to 0
over `RELEASE_FADE_S` (0.8 s since tree-settle round 19, `WaterGrid.release_ease`: (1 - u)^3 (1 + 3 u), at
rest at both ends; round 4's quad ease-out started at full speed), on the fade's own clock (`_fade_step`, one step
per frame, at most `RELEASE_MAX_STEP_S` 0.05 s each, timed from `release_plants`; the Tween before it counted the
whole delta of the frame it was made in, so a hitch jumped the first frame and a slow test runner saw a 0.5 s
fade end after 0.32 s; `fade_started_usec()` is its zero), and `live_wet_keep` and
`live_water_give` mix toward 1 by it, so a plant the finished scatter keeps but the hold had partly folded
unfolds over the fade instead of snapping back in one frame (round 2's gate at 0.5 did that 0.2 s after
the hand-over: pond worst box step 20.6, now 7.6; river 21.6, now 11.5). The handed water layers stay
referenced until the fade ends (freed, `live_water_tex` would read empty and let every plant go at once).
Round 19 also eases the painted trees as the give-way lets go: an unstamped tree in the held water
(`live_water_covers`) grows back with the strength instead of popping when it passes half, and the
held-water shrinks grow back by depth, the shallowest at once and the deepest `PainterTreeSettle.REGROW_STAGGER_S`
(0.35 s) later (`regrow_wait`). The round 19 film showed that the visible "regrow" 0.35 s after a release
(the pond's light crown and teal conifer rising, `tree_window_*_v4.mp4`) is neither of these: the strength is
still 1 and no tree grows on a stamp through r+90 (aud.gd's times.txt columns), so its driver is still open.
Round 6's report that this mix left the plants standing through the hold did not reproduce (a diagnostic
film folded them with it; a failed shader compile draws white default cards, so it was not that either);
only an unstamped tree's per-origin collapse (`live_water_keep`) still switches at 0.5.

The painted trees settle on their own clock (cards tree-giveway-ease and tree-settle,
`PainterTreeSettle`, `painter/trees/tree_settle.gd`): each tree's row carries one stamp (tree table
texel 7 w) that `live_tree_keep` reads, never the strength. A tree the held water reaches shrinks into
its foot over 0.45 s, deepest first; once the give-way lets go (the release's fade, an undo, a cancel:
`WaterGrid.plants_on` drops) its stamp turns into a grow from the size it reached, so a kept tree
finishes its grow-back. The finished scatter's landing then changes only what differs: a tree whose row
is in both states is untouched, a dropped row's tree shrinks out over the same ease and is erased after
it, a new row's tree grows out of its foot, and a row a landing brings back while it leaves turns round
from the size it has. The ease is `(1 - t)^3 (1 + 3 t)`: no speed at either end and a long tail (round
1's smoothstep spent its last 40 percent in three frames once the water cut the foot). Only landings
of a live Water stroke or its release ease (`WaterGrid.plants_on` or `handed()`), so a map's build and
an ordinary brush landing are drawn at once. Why the
finished scatter differs at all (film log, 2026-12-02): it re-rolls the rows of the changed region, so
besides the rows the water now excludes, a few trees move a meter or two or change species (a rowan
left at 31.9, 28.2 and one arrived at 33.8, 27.7); those now cross-ease instead of swapping. Rocks and
other GLB rows already grow in and shrink out with `ScatterArrival`.

The brush window (CanopyFade, card tree-settle) no longer opens crowns over kept trunks: a tree whose
crown stands over a fading brush's ring ducks into its foot whole, on its own stamp
(`PainterTreeSettle.brush`, each frame on the CPU: its foot in the ring's disc or a point up its stem in
the column to the camera ducks it, and it grows back once the window leaves it, each over the same
0.45 s ease, in both passes so its shadow goes too). Round 1 ducked by the window's radius in the
shader, so the ring's quick opening sweep, and a hop to a new stroke, still took a bush in one or two
frames (film 2026-12-02: b_pond press 38.9 then 13.3, d_sculpt hop 22.6 then 13.2; with stamps none
above 2.5). Its purpose is unchanged: the author sees the ground under the ring.

Round 3 (2026-12-02) made the window a GHOST, and the ducking went: a tree the same law reaches stays
where it stands and fades in place, trunk and crown together, over `GHOST_EASE_S` (0.2 s, a smoothstep)
on its own ghost stamp (tree table texel 6 w, `PainterTrees.GHOST_TEXEL`, signed as the shrink's;
`live_tree_ghost` in the shaders). Round 5 draws the ghost as true translucency: while a ghost stands,
`PainterTreeSettle.glass` hangs a next pass on the plain block-in and stroke materials (and the
camera's crown masses, which keep the full shader then, `PainterTreeFast.follow_fade`): the wash, a
copy of the material under `painter_tree_*_glass.gdshader` (`TREE_GLASS`), drawn after the water
(`GLASS_PRIORITY`). The camera pass hands a ghosted tree to the wash (`ghost_glass`; the sun pass keeps
it, so its shadow stays) and the wash draws it at `TREE_GLASS_ALPHA` 0.5 in a luminous tint of the tree's
own color (`tree_glass_tint`: more saturated, lifted toward light at the same hue, a little toward
white; round 5's mix toward a pale gray read as gray smoke once washes stacked). Round 5 put a depth
mask pass before the wash so a crown read as one even wash; round 11 dropped it, because from some
frames of a held pond the mask's depth hid a ghosted tree that no wash then drew (a tree gone whole
until the release). Round 13 gets the even wash back through the stencil instead: both glass shaders
carry `stencil_mode read, write, compare_not_equal, 2;` (`PainterTreeSettle.GLASS_STENCIL`) and
`depth_draw_never`, so a screen pixel takes one wash however many strokes and ghosted crowns cover it,
and the wash writes no depth, so it can never hide another tree. Godot's `stencil_mode` has no mask:
the value is the whole stencil byte. The only other user is `TokenGhost.GROUND_STENCIL` (1, written by
the ground in the opaque pass, read by the token ghost's line pass at render priority 8, before the
glass passes overwrite it); `test_tree_settle` checks nothing else uses 2. Where ghosted crowns
overlap, the farthest tree's wash wins (transparent passes draw back to front; the greens are close).
The brush window is the cutaway (round 16 probed it against a crown-open window, the ghost wash and a
parting canopy; the owner picked the cutaway, and the other windows' code is deleted). It
opens only while a press is held (or, for the Water tool, on hover: the lantern) and eases each entry and
exit over 14 frames or more, no frame over a fifth of the change. The ghost wash above stays as the
shaders' stamp-driven fade, which nothing stamps now. The wash's
tint is never darker than the tree as drawn. CUTAWAY (`tree_cutaway`) fades every tree part, trunks
included, inside a soft oval: a disc of 1.3 times the ring (outer 30% soft) round the camera's line
through the brush, the owner's pick ("B, the soft cutaway", 2026-12-03). Its rim thins by one threshold
per screen pixel that every layer on the pixel shares (`cutaway_ign`, interleaved gradient noise, fixed
on the screen), so a pixel opens through the whole crown at once. Round 16 used a one-pixel 4x4 bayer
there, which read as a fine dotted grid at full size; round 17's leaf-clump keys (0.25 m world noise
clumps nudged by each card's stroke key, rim 15%) were dropped on the owner's word ("extra busy visually
and the softer edge is better", card tree-window-soft). It runs in the camera pass only, so the trees'
shadows stay in the window. The cutaway reads one eased
strength (`CanopyFade.step_steady`, published in `canopy_fade_view.w`: in 0.3 s and out 0.45 s,
`STEADY_IN_S`, `STEADY_OUT_S`) over a window at its full radius, which closes where it stands before it opens at a far new
place. The ease moves at most `CanopyFade.STEADY_MAX_STEP` (1/14) a frame: the press costs two or three
long frames (30, 60 and 41 ms in round 16's b_pond film), and fed whole into the ease they opened B half
way in one frame (18.7k px; round 17: at most 5.5k, spread over about 20 frames). Round 18 moves B's
disc EDGE with the strength instead of thresholding the key over the whole disc: the front stands
at `r * sqrt(s)` (`CanopyFade.cutaway_front`), so it grows from the brush outward on the press and shrinks
back in on the release, the open area follows the eased strength, and the pixels thin only in the soft
band behind the front. A global threshold had closed the disc's high-key clumps first everywhere at once
(dark spots floating over the water) and refilled the bulk of the crown in a rush in the middle of the
ease; the key's clamped tails also flipped together on the ease's last frame (a step at each end). At
full strength the disc is round 16's. Round 16's to 18's films, visibility and frame diffs are in the
tree-settle handoff.

Round 14 cross-fades the two passes instead of swapping them in one frame: `tree_glass_pixel(ghost,
frag)`, an ordered screen dither (`bayer16` over the global `world_px_cell`), splits every pixel of a
tree between them by its ghost share, so the camera pass dithers out (it keeps 1 - ghost of the pixels,
opaque and with depth, and discards the rest) while the wash draws exactly the pixels it gave up
(`tree_glass_alpha` discards the others). Over the 0.2 s ease the dots show; a standing ghost (share 1)
is all wash. The wash claims stencil 2 only where it draws, so a nearly faded wash cannot hold back a
nearer ghost's wash and let it pop in, and a nearer tree easing back covers a farther wash pixel by
pixel (round 13 lost up to tens of thousands of pixels in one frame there; round 14's films hold every
after-half frame under 10k changed pixels). The fast block-in masses (`TREE_FAST`) compile all of it
out: they are used only while no ghost stands (`PainterTreeSettle.has_ghosts`).
Every uniform write on a built tree material goes through `PainterTreeSettle.set_param`, which also
writes the material's wash, hung or cached, so the two never disagree. The glass passes collapse
every other tree's vertices, and come off once the last ghost is back. Bare and burning materials have no
glass variant and keep round 3's look: 75% of the pixels dropped by a fine screen dither and the rest
lightened 45% toward a pale tint (a visible fine dot grid at true size). Round 4's world-noise dabs read
as gray smoke and were removed. Nothing moves, so the window no longer reads as trees dying or a
churning hole: in the films the share of pixels changing by more than 40 gray levels per frame during
the hold fell from 0.3-0.6% (mean; bursts to 2.7-3.6%) to 0.02-0.07% (bursts to 0.4%). Ducking the
trees into their feet (round 2, and an ordered version, back trees first) let a tree behind show at full
height as the one in front went.
The held water's give-way keeps its shrink (owner-approved): its 0.45 s law loses at most 6.7% of the
height per frame at 60 fps (the derivative 12 t (1 - t)^2 peaks at t = 1/3), within the 8% rule.

The held mass shoulder (card water-ring round 2): a grass mass's tufts stand back `shoulder_m` (1.2 m on
the meadow and savanna masses, `ScatterMass.shoulder_keep`) from where their ground thins, so the finished
scatter drops a band of tufts beyond the sand ring. `live_wet_keep` folds that band in the hold too: the
instance uniform `live_shoulder_m` (`ScatterGround.shoulder_of`, set with the ring rule by
`ScatterGround.set_live_rules` on every chunk and shrink node) scales a tuft's keep by the least of the wet
rule `live_shoulder_m` away on four axes over its own (CPU twin `ScatterGround.held_shoulder_keep`); without
it the settle's shrinks folded the band about 1.2 s after the release. Its cost, in-run A/B (shoulder reads
on and off in alternating 12-frame blocks, 1920x1080, vsync off, 2026-12-02): held pond GPU 3.69 against
3.27 ms (+0.43 ms), 0.00 ms after the release (3.231 against 3.233), wall unchanged (CPU-bound stroke).

The hand-over inherits the held state (card water-ring round 4): along a river's banks the held twin and the
finished shoulder fold at the same place (a transect probe on the finished document), so what still changes at
the settle is the regeneration's own drops and the fade's unfold, and both now ease per instance. A tuft the
finished scatter drops while the give-way holds the plants (`WaterGrid.plants_on`) shrinks from the size the
held rule gave it with no swell, its drawn area easing out over `ScatterArrival.SETTLE_SHRINK_SECONDS` 0.35
(`grow_clock.y` below `-SETTLE_MARK`, twin `ScatterArrival.settle_out`; the brush's back-ease collapse put the
whole fold in its last two frames), and the grass mark decides its fold at full strength (`live_wet_held`) and
scales the fold by the strength (mixing the keeps first let every folded tuft cross the fold's ease in the same
0.075 s). River worst box step R+0.8..2.0: main 31.5, round 3 23.0, round 4 7.7.
The dropped band recedes from the water outward (card water-ring-recede): each dropped instance waits by its reach
to the held bed (`grow_water_reach`, twin `ScatterArrival.water_reach`, `SETTLE_STAGGER_SECONDS` 0.4 over 4 m)
instead of rippling from the brush center, and a grass mark's sub-tufts sink into their own roots rather than slide
in to the instance's middle, which had dragged the standing dry-side sub-tufts out over the cleared band as a row of
chips (river lip transient dark pixels 249 -> 18, worst box step 7.7 -> 3.3).

The sand ring hides only the species the finished rule clears there: each AuthoredScatter
chunk node carries the instance uniform `live_shore_clear` (`ScatterGround.held_shore_clear`: 1 for
tall cover, shrubs and arid species, 0 for ground cover, flowers, rocks and bank species), so the
ring's flowers no longer come back in one frame at the release. The regeneration that takes the stroke's
plants out starts a few frames after the drop and its shrink nodes hold the old rows at full size for
about a second (card water-giveway-2, 2026-12-01: drop R+0.08 s, regeneration R+0.14 s, shrinks to 0 and
the release at R+1.22 s; a handover on "nothing running" released in the gap and the grass stood over the
new pond until R+1.2 s). A stroke whose regeneration starts no shrink gives the plants back at the 3 s cap
(`HANDOVER_CAP_USEC`, printed). A new press takes the give-way over; a cancel, an undo or a map close
releases it (`test_water_tiles`).

Solids and dabs give way too (card water-solid-hide, 2026-12-02). A scattered rock, log or litter piece
drawn with `painter_solid` (not a `painter_placed` prop) scales by `live_solid_keep` at its instance
origin, the plants' finished-river rule (`live_wet_keep` max `live_water_give`), so a body the finished
scatter drops in the river sinks as the water comes instead of standing until the regeneration. A small
stone's dab (the patch of terrain triangles `PainterDabs` draws round its foot at the heights it was built
on, under `PAINTER_DAB`) draws in to its foot's center by `live_dab_keep`, the riverbed rule alone (no
sand-ring clear) max the give at the foot; the held carve does not move the patch, so without it the dab
stood out of the river as a tan shelf until the regeneration. Both are vertex stage. Placed props stay;
Classic-look rocks keep their imported material and are not covered. Cost, in-run A/B (main's two shaders
against these by material swap, ABBA phases, 1920x1080, vsync off, rocky badlands 320 seed 1234 with 741
solid instances and 36 dabs): world GPU at home idle 2.887 against 2.873 ms (-0.01), mid zoom idle 2.940
against 2.912 (-0.03), mid zoom with a river stroke held over the stones 2.967 against 3.003 (+0.04 ms,
+1.2%, below the held phases' own drift of +0.15 to +0.20 ms). A sharded gate ran in another checkout
through the run, so the wall frame (CPU-bound, about 9.2 ms held) is indicative only.

A map's first water no longer re-tones the whole view (card fall-handover-ground round 2, 2026-12-02).
Painted's valley air (`PainterScene`, the `PainterAir` pass) hangs on the ground's height range, and a
stroke that carves below the lowest ground (any first river, fall or pond on a map) widens it when
`AuthoringController._refresh_bounds_after_edit` refits the view after the settle. The air's top, its
share and the far darks' middle jumped in that frame, a uniform tone step over every cell (ana: fall 223
pops / 126 at R+0.44 s, flat river 158 / 63 at R+0.26 s, pond 265 / 140 at R+0.25 s). That refit now
passes `eased` (`MapViewFit.refit(true)`, `LevelEnvironmentManager.set_valley_ground(..., true)`) and
`PainterScene.set_ground` tweens the drawn range over `GROUND_EASE_S` (0.8 s, sine in-out); a map's fit,
a view turn and Classic stay immediate. In-run A/B (static `PainterScene.ground_ease_on`): all three
whole-screen events gone, the rest unchanged (fall release R+0.03 s 67 / 29.5 against 69 / 29.1; pond's
largest after 38 / 21.5). Cost: one valley-air redraw per frame for the 0.8 s, 23 us on the CPU
(`test_an_edit_eases_the_valley_air_to_its_new_ground`); the pass draws the same either way. The same
round's shadow probe (sun shadows off through the stroke) left the fall's release step as it was (69 /
26.8): the dark bank that goes at the release is the held ground's own color, not a stale caster.

Release events (card release-rock-wet, 2026-12-03; films from the release to +1.5 s, pixels moved over
12 percent at 960 x 540, 70 fps). Main: c_river_fall +0.24 s 8.0k (a crown's outline and two bushes
by the upper bank, one frame) and +0.49 s 5.8k (a sand patch below the boulder redrawn larger and a
sand-tinted sliver gone, one frame, 48 percent of its event); f_confluence +0.32 s 6.2k (the boulder
by the confluence re-seated lower and smaller, one frame, 40 percent) and +0.46 s 3.2k (the water's
edge band over the sand, one frame, 78 percent); b_pond and a_river_hold no single frame over 4k in
the first second (their late 7.5k / 4.0k rises are the shore trees' 0.95 s leave, 20 frames and more).
The card lengthened every scatter arrival and leave to at least 0.5 s (`scatter.md` "Arrival motion")
and the four steps were unchanged (8.0k / 5.8k / 6.2k / 3.2k against 7.5k / 5.7k / 6.3k / 3.2k), so
none is an arrival: they land with the settled landing (the kept rock's re-seat, the dressing's sand
and wet line replacing the held tiles), in GroundGrid's held paths and the water field, which another
card owns. Round 3 (films v2, main | branch): a kept rock now eases from where the scatter drew it to its
bedded seat over 0.6 s (`ScatterArrival.reseat`, called from `RockKeeper._convert` only): f_confluence's
+0.32 s 6.2k step is gone (no frame over 3.4k after the release; the 3.4k is the water's edge band). The
same ease on the scatter's own staying rows (`AuthoredScatter._rebuild_asset`, round 2) was dropped: it
never touched c's crown step (still 6.7k in one frame at +0.25 s, unexplained) and it slid a birch by the
confluence for 0.6 s at 11k to 14k a frame, two trunks showing, since tree_settle already writes those
instances. The ease holds its node by id, so an undo that frees the node mid-ease ends it quietly and lands
exactly. The yellow band round new banks is the valley air (`PainterAir` mode 4, `golden_light` at strength
1.75): a still with the strength at 0 loses it whole. A fresh carve is the lowest lit ground, where the
height share is 1 and the gold is at its full; the fix (cap the gold where the share is near 1, or key it
to the natural low ground) is still open.

The fall-handover-ground branch (rounds 3 to 12: the held line through rises, the coherent held follow,
the held flow front `TerraFlowFront`, held levels and the carve's ratchet) was reverted (card
fall-revert, 2026-12-03) after the owner rejected round 11's film (board item 163): "this is pretty
horrible. neither is good, but the new one is jumpy, glitchy, disorienting, and the end result looks
worse." The held fall is back to the behavior above; its notes are in that merge (8993f81a).

The ease still re-toned the whole map, so the air's range now leaves carved water beds out (card
valley-air-range, 2026-12-02). `MapViewFit.refit` gives the environment `air_range()`
(`GroundGrid.air_range` in world space), not `ground_range()`, which the zoom fit,
the pan bounds and the shadow bounds keep. The high is every tile's; the low is the lowest DRY tile's
(a tile is wet when `TerraDerive.tile_has_water` finds water in it or one sample around it, refreshed
with its `tile_range` at every landing). Water surfaces count only when every tile is wet
(`GroundGrid.lowest_water`, from `water_records`): a waist river's level sits 0.8 m below its banks and
a pond's 0.1 m below its rim (measured), and on the film's 1.5 m-range map taking the river's level
still re-toned the upper map by -16 luma (against main's -17). The tiles NEXT to a wet one are left
out too (`GroundGrid.wet_reach`, the eight neighbors; round 2): the carve lowers its banks past the
tile the water stands in, and on the film's 13 x 13 tile map a dry tile beside a waist river dipped
0.34 m, which still re-toned the upper map by -7.3 luma. With the neighbors out the river leaves the
air's range exactly where it was (8 wet tiles, 24 near water of 169): the upper-left corner changes
-0.02 luma, hue 0.0, against main's -17.1 (+13.3 deg). A 5th-percentile low was the other candidate
(it also gave 0 here) but would ignore a dig smaller than 5% of the map; the neighbor rule leaves a
dry map's air the plain range, so a dig moves it unless it lies within one tile of water. A
chunk-drawn map (terra off) keeps the plain range. Sculpting dry ground still moves the air over the
0.8 s ease (a 13.6 m hill: +5.7 luma over 1 s). In-run A/B switches: static
`MapViewFit.air_skips_water` (false: main's rule), `air_follows` (false: the air holds its range) and `log_range` (prints each refit's two
range reads, 17 to 73 us together, and `GroundGrid.air_report()`: the plain, dry, away-from-water
and 5th-percentile lows).

The first water's whole-frame brightening at a pond's release is not the air either (round 2, unfixed):
at release +0.40 and +0.46 s the frame steps +2.0 luma twice (the upper-left corner +24.8), with
shadows off too, while no ground uniform the film probes changes (zone, shade, form, water weights,
char, biome, `g_lit`, `water_present`). The frames show the trees across the upper map replaced (a
large canopy gives way to a smaller tree and a rock): the first water re-tables the ground's layers
(bed and shore join) and emits `ground_edited` over the whole grid, and by the frames the scatter
re-lands different trees far from the pond (the path from the re-table to the scatter is not traced). Main has the same steps (+1.55, masked by its air retint). The yellow halo on the new banks after a fall's release is not the air: with
the air held (`air_follows` false) it stays, as the bank's own color; main's air retint only washed
it out by +1 s.

On a section map `PainterWaterField` takes a `TerraWaterField` as its source and sets itself as the
bridge's water view. The model addresses it only through the seam base `TerraWaterView`
(`utils/terraform/terra_water_view.gd`: `follow`, `waiting`, `updating`, `join`, `grid_material`;
docs/systems/lazy_loading.md), so the bridge and the live water name no painter class.
`TerraBridge.land()` (settled and held) calls `follow(derive)`, which diffs H2 and WL at the document samples
(`TerraWaterField.take`, `write_doc("WL")`, plus a moved river stretch or fall) and redoes that rect on
a worker with the meshes of the 32-cell tiles it reaches (`PainterWaterTiles`,
`water_mesh_tiles`), so the water follows a held stroke. `TerraWaterField`
(`utils/terraform/terra_water_field.gd`) fills a `WaterField` from the derive instead of from the
bridged bodies: `snapshot(derive)` copies H2 and WL at the document's samples (`doc_heights`,
`doc_water`) and the water and fall records on the main thread; `update_from(snap, doc, rect)` runs
anywhere. The surface is WL where it stands over the ground; each river's arc table follows its
carve's level line (`water_records()` "chute": a chute's ramp, where WL follows the same line) and,
from a fall record's lip (the step segment's middle), `WaterCarve.fall_shape`'s bank, the
soft lip. `TerraDerive.water_fill` (`native/src/terra_water_field.cpp`) writes surface, owner, flow
coordinate, lateral, foot and white over the rect from the snapshots; WaterField's own native passes
finish it. On the corpus it matches WaterField on the bridged document (mean 0.012 m, p95 0.10 m over
shared wet samples) except where the bridged field lays a 3 cm film: its river profile finds the
derive's deeper carve undermined (645 samples), and WL holds water there.
A riffle's white is `TerraWaterField.RIFFLE_WHITE` (0.9; the document path keeps
`WaterFieldStroke.RIFFLE_WHITE` 0.6), card water-data-model W1g: at 0.6 the step's energy after the
shader's power (0.52) sat on its blob noise's median, so whether a step drew one slab or two to four
specks was the noise's phase at that spot, on a straight as on a bend (a clock sweep of one straight 4 %
step: one slab at one phase, two or three pieces at the other three). At 0.9 every step is one bold
white shape across the channel and only its carried tail breaks into blobs.

A pond's level (GAP-P2, same card) is its rim's lowest point as the rivers that do not flow into it
carve it (`pond_carved_level`: their bank cut, or their own water level in the channel), found every
derive; the rivers into a pond whose carved level moved are solved again.

## The editor

Card terraform-p2-editor (phase 2 card 3, 2026-11-22; plan `phase2_plan.md` section 4).
`TerraEditor` (`scenes/states/authoring/terra_editor.gd`, `AuthoringEditor.terra`, part of the editor
like `HeightEditor`) is the spine from a gesture to the primitives. `active()` is true when the switch is
on, the document has a terrain section and the map has its `TerraSession`; `create` connects to the
session's `settled` and sets the bridge's editor (`TerraBridge.set_editor`), so the bridge's written
rects go to the editor's height queue.

- **One entry per gesture.** `begin_gesture()`, `edit(change, held)` per change (applied at once through
  `TerraSession.apply`, or `TerraBridge.held` for a held frame; its inverse built first from the document
  as it stood), `end_gesture(label, ground, land)`; a caller that applied its own edits calls
  `record_gesture(label, edits, inverse, ground)`. The history entry is `{"label", "undo":
  undo_gesture.bind(g), "redo": redo_gesture.bind(g), "bytes"}`; the gesture `g` holds `edits`,
  `inverse`, `ground` (the `HeightEditor` ground record), `doc_digest` and `digest_before`
  (`TerraDoc.digest`), and `digests_after` / `digests_before` (`TerraEditor.CHECKED`: H2, WL, CT, falls,
  walls, water), filled when each side lands. The gesture stays a dictionary because the history entry
  binds it and `LiveEditCodec` reads it; while open it is a `TerraEditor.OpenGesture` (its edits,
  inverse, restored ids, heights before and digests before). `compact()` folds an add's appends into it, and an append
  or replace of a primitive the gesture already added or restored records no inverse, so a held stroke
  is one edit each way.
- **The inverse builder** (`TerraEditor.inverse_of(terra, change)`, pure): add gives a splice that
  removes the new id and puts `next_id` back; append and replace a replace with the floats before;
  remove a splice inserting the primitive back at its position with its id; mute and unmute the other;
  move a move back; a splice a splice removing what it inserted (and `next_id` back), then one splice per
  removed primitive at its old position, ascending. So undo returns `TerraDoc.digest()` and every derived
  digest to their values before (`test_terra_editor`).
- **The splice** (`TerraSession.apply({"op": "splice", "remove", "insert", "at", "next_id"})`,
  `TerraSession.splice`, `TerraDoc.splice`): all or nothing, ids, order, flags and `next_id` restored
  exactly; the derive re-sets the primitives from the first inserted one's position on (it has no
  insert). For undo now, folding (card 4) and the wall sync (card 9).
- **One landing.** Do (with `land`), undo, redo and a peer's op share it: the edits go through the
  session (async); on `settled`, after the bridge wrote the heights (it connects first), the written
  document rect is `doc_heights_diff` of the settled derive against the heights before the apply, and
  `HeightEditor.apply_ground(rect, before, ground, redo, spread)` lands the ground record (props,
  followers, kept rocks, settle, water refresh, regeneration). An apply that arrives while a landing is
  pending waits (a `TerraEditor.WaitingApply` in `_waiting`) and runs on that landing: a redo pressed before its undo lands queues, never
  interleaves (`test_a_redo_before_the_undo_lands_queues`: the undo lands on the digests before, then
  the redo). `has_work()` joins `AuthoringEditor.has_height_work`, so the live-edit sender and a peer's
  queue wait for landings; `finish_work()` (in `finish_height_work`) polls the session until they land.
- **Never blocking** (card terraform-p2-noblock). No press, undo or redo waits for a derive while
  `active()`: `TerraEditor.prepare_gesture()` replaces `finish_height_work` in `WallEditor._change` and
  the Paint press (it still finishes the height work when the core is not active), and
  `AuthoringController`'s and `PlayEvents`' undo and redo do not wait on the water's landing
  (`WaterEditor.finish_work`; the water lands with its gesture). A gesture opened while landings are pending first applies the queued undos and
  redos to the document (it is built on the document as it stands; `sync_walls` opens it before
  reading the walls), and every landing's edits go behind `TerraSession.cut()`: the session holds them
  back until it has settled on the edits before, emitting `settled` once per stage with the derive
  answering exactly for that stage (`stage()`, `settled_stage()`; splice, unmute and move read the
  primitives they re-set when applied, so a held-back tell never sees later edits). The landings
  queue (`_landings`, each a `TerraEditor.Landing`: its heights before, ground record, side, peer
  check, gesture, document digest and stage), each lands on its own stage in order, its heights before
  being the ones the
  landing ahead of it left, and each side's document digest is taken when its edits are applied.
  Only `finish_work()` waits (`op_of`, a save, a peer's catch-up), counted in `waits`
  (`test_terra_noblock`: two walls in one frame, and a wall, its undo and a second wall with the first
  pad deriving, never wait and land on the digests a serial run lands on; final digests equal a fresh
  build and a peer's, `MapFingerprint` too). A landing due while the water's worker still computes
  (`WaterEditor.is_computing`: the wet dressing refresh the landing before started, 400+ ms at 200 ft,
  which `HeightEditor.apply_ground` would wait for) waits for it instead: the session holds its next
  stage (`TerraSession.pause` / `resume`, an edit meanwhile starts a held stage) and `step()` lands it on
  the frame the worker is done. Bench (corpus 200 ft, windowed, two stone walls in consecutive frames, 3
  runs): the second wall's frame 483 ms before, 30.6 ms after (max 31.1), 0 frames over 33; the first
  wall's frame unchanged (16.1 / 15.5 ms medians). The bridge's water conversion follows the same rule
  (card perf-first-use): `TerraBridge.step()` lands a done conversion only once the water editor computes
  nothing (its landing finishes the water editor's work first, and a sculpt release's wet dressing refresh
  takes about 390 ms at 320 ft), so the first sculpt release that moved a forest map's water no longer
  waits 174-389 ms for it in one frame (`test_terra_release_spread`).
- **The other tools' presses.** `GroundPresses`
  (`AuthoringEditor.presses`) queues a press made while ground work is in flight and runs it on the
  first frame after the work lands (and no stroke is held), exactly `finish_height_work()` then the
  press: every public edit of `StructureEditor`, the crossing and settlement
  presses, and a fire's release (its entry, burnt biome and ash; the fire mask itself needs nothing
  landed). A queued press is the edit call bound to its arguments, never a record copied at the
  press: every settlement edit queues itself (`SettlementEditor._waits`, after its refusals are
  checked against the document as it stands) and reads its settlement when it lands, so two quick
  plaza presses, or a change of character behind a plaza, each build on the edit before
  (`test_settlement_quick_presses`). A new building takes its id when its add lands, so two lots
  laid before either lands are two buildings, and a building drag's release replaces that one
  building in the list as it stands when it lands (`test_structure_quick_presses`). A Bridge tool
  release that waits queues the placement call, planned on the banks as they land; when they refuse
  it, the brush's message and the tool's toast say why in the words an at-once refusal uses
  (`BridgeBrush.finish`, `test_a_queued_bridge_refused_as_it_lands_says_why`). A Wall edit is not a
  press: it changes the list at once, its pad is a gesture queued behind the work (`sync_walls`), and
  the landing ahead refreshes the walls on its ground from the list as it stands (`WallEditor.follow`),
  so a wall laid during a sculpt stands on the landed ground. Only the core puts ground work in
  flight (a sculpt or water gesture deriving and landing over frames, its rock keeping and the
  settle after it), so on a map without the core nothing waits. An undo or redo waits behind
  waiting presses and behind the work itself (`defer`; authoring and `PlayEvents`): a terrain
  gesture's undo or redo lands its ground
  record, which writes back whole crossing lists and prop cells, so a crossing's or prop's step run
  before that landing would be overwritten while the history says it stands
  (`test_a_crossing_redone_behind_a_landing_sculpt_redo_stands`,
  `test_a_prop_redone_behind_a_landing_sculpt_redo_stands`). A press inside an open history group (a street split, a
  play event's fire) runs at once in its place. Saves and the table move settle over frames
  (`settle_async`). A structure build reads `StructureGeometry.ground_snapshot`, whose heights and
  pond mask are duplicated: a packed array assigned in GDScript is the same array, and
  `TerraBridge.land` writes `doc.heights` in place (the out-of-bounds read in `WaterGeometry.ground_at`
  that kept structures waiting). Test: `test_terra_noblock_presses`. A peer's late-join catch-up still waits
  (`LiveEditCodec.Queue.drain`, deliberate).
- **Peers.** `LiveEditCodec` kind `"terra"`: `args = [the side's edits (its edits, or for an undo its
  inverse), the ground record's side, TerraDoc.digest after it, its CHECKED digests]`, from
  `op_of` on `TerraEditor.redo_gesture` / `undo_gesture`. The host's digests ride in the op itself:
  `op_of` finishes the height work, the landings included, so the side has settled. A peer applies it
  through `TerraEditor.apply_edits` (spread), and once landed compares (`last_check`; a mismatch warns
  once, naming the arrays; resync is phase 6). `"terra_check"` (`LiveEditCodec.terra_check_op`,
  `TerraEditor.apply_check`) carries the digests alone. `LiveEditReader` checks every edit: the session's
  ops only, ids in 1..`MAX_ID`, finite floats within the caps, each added or inserted primitive against
  `TerraKinds.problem` (loaded by path: the reader is on the start-up graph), no reserved flag, digests
  as 64 hex digits and a short name table; a map without a terrain section refuses both kinds.
- **The refusal.** On a map with a terrain section whose native library is missing,
  `refusal()` refuses Sculpt, River, Pond, Paint and Wall with `NO_CORE`, and nothing changes
  (`test_without_the_library_every_ground_tool_is_refused_and_nothing_changes`:
  the fingerprint before and after are equal, no entry, no derive). A map without a section refuses
  the same presses with `NO_SECTION`, lets a wall stand without a pad, and lays no paving
  (`test_without_a_section_the_ground_and_water_are_read_only`); before any press its rail offers no
  ground or water tool (`fixed_reason()`, `tests/unit/test_old_map_tools.gd`).

### Tools

`AuthoringEditor`'s stroke entry points, and the water and wall hooks on `TerraEditor` itself (the
brushes call them; `AuthoringEditor` is at its public-method cap), route each tool to a `TerraEditor`
op while `active()`; without a session a ground or water press is refused ("Current path"): with
`NO_CORE` (the core's native library is missing) or `NO_SECTION` (a map saved without a terrain
section; "The refusal" above), and a Water press on a Blender map's dressing with
`WaterBrush.NO_CARVE`. Every tool below runs on primitives. A change to a tool's ground behaviour
edits only its op in `terra_editor.gd` (and its row here), never `authoring_editor.gd`.

| Tool | Route | `TerraEditor` op |
|---|---|---|
| Sculpt | `AuthoringEditor.begin_height_stroke`, `height_dab`, `stroke_dab`, `flush`, `end_stroke`, `cancel_stroke` | `begin_sculpt`, `dab`, `flush`, `end_stroke`, `cancel_stroke`, forwarded to `TerraSculpt` (`scenes/states/authoring/terra/terra_sculpt.gd`; see "Sculpt on primitives" below) while no water stroke is open |
| River | `TerraEditor.carve_river` (WaterBrush.carve, after `through_rises`) | `river`: `TerraWaterTools.add_river` (`scenes/states/authoring/terra/terra_water_tools.gd`): the line in map XZ, one `add` of a drawn river (kind 18, `drawn_river_data`: [the widest half-width, `WaterBody.DEPTH_M` of the tile, the flow slot 1, points]); points past the edge kept (the bridge's `beyond`). The caps first: the reaches it can make (`reach_bound`: one per `MIN_REACH_M` 6 m of length plus two, nor more than one per dead band of the running drop plus two) must fit `MAX_RIVERS` beside today's, else `FULL`. The end hints are read before the add (`end_hints`, toasted from `last_hints`). The derive levels (the drawn order is the flow), joins and carves; steps of 0.75 to 2.5 m are chutes unless the ground is steep, 2.5 m or more falls ("Drawn water"). The bridge's `land_external` dresses (wet rocks, crossings, regrowth) and its record becomes the gesture's water side (`g.water`, `TerraEditor.ground_of`: its props rows come back on undo). `test_terra_water_tools`: the reach bound, a river down the flank joins and steps by the rule, uphill runs as drawn, a rise is cut and the edge runs on, an erase takes the tributaries and the carve, a peer follows a river and two releases never wait; `test_terra_low_falls` |
| Pond, Water erase | `TerraEditor.paint_pond_begin`, `erase_water_begin` (WaterBrush.begin), then the stroke routes (`is_stroking`, `dab`, `end_stroke`, `cancel_stroke` forward to `water_tools`) | `begin_pond`, `begin_water_erase`: a stroke's frames are kept as few capsules (`with_capsule`) and laid as a dabbed pond (kind 19): a press inside a dabbed pond, or a stroke that touches one, appends its dabs to it, else one `add` of a new one. A press inside a generator's outline pond (kind 5) traces the dabs on release (`PondOutline.trace`, `utils/terraform/pond_outline.gd`: a capsule-distance field on a 0.25 m grid, marching squares, the largest loop, Douglas-Peucker 5 cm) and merges them into its outline. Erase: rivers whose derived line the stroke touches go whole with every river whose `recv_river` chain ends in one (their carve goes too); a dabbed pond takes the stroke's dabs dry, or is removed when the stroke covers all of it; an outline pond is clipped (`replace`) or removed under `PondOutline.MIN_AREA_M2`; levels re-solve to the new rims. In the game (`TerraWaterTools.use_worker`) a trace runs on a worker and the gesture opens on the frame after it is done (`step`; `has_work` holds meanwhile); a press, an undo or a redo opens it first (`finish_traced`), so the document and history are those of a release traced in its frame (the trace measured 33-34 ms of a 45 ms release frame) |
| Paint | `AuthoringEditor.begin_surface_stroke`, `surface_refusal`, the stroke routes | `begin_paint`, `paint_refusal` (`TerraPaint`: a coat per stroke, frames appended held; a new surface name is a `surfaces` edit in the gesture, taking the first slot no coat or path names (a surface taken back everywhere frees its slot: `with_surfaces`, `test_terra_surface_slots`) or a new one; 64 surfaces a map; the bridge writes `surface_ids` / `surface_weights` and `TerraPaint.land` updates the weight maps, the scatter at the release; fire ash routes through it, plaza paving is `lay_coats` / `unlay_coats`, the landform wash a coat) |
| Path | the Paint hub's Path tab (`PathBrush`, `scenes/states/authoring/path_brush.gd`: a line gesture with an ochre ribbon preview; Ctrl erases paths; switch off: a Paint stroke along the line, ungraded) | `TerraPaint.add_path(line, width, surface)`: one path add on release, landed as one gesture (bench, grade, steps, surface coat; a switchback's stretches blend into one soft bank); `TerraPaint.erase_paths` |
| Wall | `TerraEditor.begin_wall_edit` (WallBrush.press), then `WallEditor._change` (place, extend, reroll, remove, street split) calls `TerraEditor.sync_walls` | `begin_wall`, `sync_walls`: `TerraWallSync.sync(doc)` (`utils/terraform/terra_wall_sync.gd`, pure) is one `splice` making the wall primitives (kind 7) mirror `doc.walls` in list order, stone and fence only (thickness `WallGeometry.thickness_m`: 0.45 and 0.1 m; a closed wall repeats its first point; a street row adds none; a wall primitive with no wall behind it is dropped); it keeps the matching run at the front and rebuilds the rest under new ids in place. The list change and the sync's gesture are one `AuthoringHistory` group (joining a street split's open group); its ground record `{"walls": {"area"}}` refreshes the walls on the landed pad on do, undo and redo. Undo, redo and a live walls op run `apply_list` alone: the group's terra part carries the pads. `test_terra_walls`: level across the footprint 0.0000 m (bar 2 cm; the slope there 0.33 m), the river opens 19 of 45 line points, undo returns every digest, a peer matches |

### Sculpt on primitives

Card terraform-p2-sculpt (phase 2 card 6, 2026-11-22). `TerraSculpt` (`TerraEditor.sculpt`) runs every
Sculpt tile while `active()`; one stroke is one `TerraEditor` gesture and one history entry.

- **Tiles.** Raise / Lower (Ctrl) / Smooth (Shift, any tile): one stroke primitive (kind 3, modes 0, 1,
  2), each frame's capsule as point dabs (`StrokeKind.capsule_dabs`). Flatten, Tier, Tier cut (Ctrl):
  one level primitive (kind 17), a capsule dab per frame toward the press's target (`LevelKind`). With
  the core on (`SculptTool.tiles()`: two rows of three) the pane adds **Terrace** (kind 16;
  `utils/terraform/kinds/terrace/terrace_tool.gd`, the tool half of the kind's folder: treads half a map
  tier high, dabs every radius / 4 along the path traveled, since a terrace dab pulls fully at its
  center) and **Soften** (`TerraSoften`, the erase: each frame the strokes, levels and terraces under
  the ring keep `exp(-3 x seconds x falloff)` of their dabs' strength, a hill wholly inside the ring of
  its height; a dab or hill under 5 % of its strength at the press goes, a tier or terrace dab, which
  has no strength, once half softened; an emptied primitive is removed; one replace or remove per
  touched primitive, `TerraEditor.compact` merging a primitive's replaces). Soften is local: a
  primitive whose footprint reaches past the ring (a landform hill, ridge, river, pond, path, wall, a
  folded raster) is never scaled or removed; where the ring lies over one (`TerraSoften.smooths`) the
  gesture lays a smooth stroke (kind 3, mode 2) along the ring instead (round 3: one drag had removed a
  whole hill and moved water far outside the brush; `test_soften_changes_only_the_ground_under_its_ring`:
  no such primitive changes, the ground moves only within the ring plus 1.5 m). Terrace and Soften refuse on a map without a
  terrain section (`SculptTool.TERRA_ONLY`). Cursor tints: Terrace between Raise and Smooth (golden green), Soften between Flatten and Lower (mauve).
- **Frames.** The first frame with dabs `add`s the primitive, each later one `append`s, through
  `TerraEditor.edit(change, true)` (`TerraBridge.held`: derived at once when the session is free)
  inside `HeightEditor`'s external stroke, whose record (props before and after, kept rocks, crossings,
  walls and structures re-anchored) is the gesture's ground side; `end_gesture(label, record, false)`.
  A cancel takes the edits back as an undo (`TerraEditor.abandon_gesture`, `apply_edits`), recording
  nothing.
- **Never blocking.** `HeightEditor.begin_external(false)` does the edit before's main-thread leftovers
  and refuses, starting nothing, while the water's or the rock keeper's worker still runs (their
  landing reads the snap's start); the stroke keeps its dabs and puts them in on the first frame it can
  (the ground catches up). A release before that (a short stroke pressed while the stroke before
  still refreshes the wet dressing) waited in its frame, 166-201 ms at 320 ft; with
  `TerraSculpt.defer_end` (the game; card perf-stroke-waits) its end is deferred instead: the stroke
  stops taking dabs, keeps its dabs, label and open gesture, `TerraEditor.has_work()` holds (presses
  wait) and `TerraSculpt.step()` runs the rest of the end on the first frame the external stroke begins
  without waiting, after the height work before it has drained. A sculpt press (`TerraSculpt.begin`,
  `SculptBrush.press`), any other ground tool's gesture (`prepare_gesture`, `begin_gesture`), a mask
  stroke, an undo or a redo (`finish_water`), `finish_work` and the map closing (`release_water`) run it
  first with `finish_end()`, which waits if it must, so the document, the derive
  and the history are those of an end in the release frame (`test_terra_sculpt_defer`). Tests and the
  play side keep the wait in the release (`defer_end` false). Waits are counted in `TerraSculpt.waits`.
- **Folding.** At a stroke's end, when the session is idle, `TerraSculpt.fold_run` takes the oldest
  maximal run of consecutive compose primitives (other stages skipped) that are unmuted strokes, levels
  or terraces, older than the newest `KEEP_LIVE` 8 of them; past `CONSOLIDATE_DABS` 4096 dabs
  `consolidate` folds it and `fold_edit`'s splice goes into the stroke's gesture, so its undo restores
  the run. A new map's landform levels fold as part of such a run.

## Versions and the library

`TerraDerive.version()` is `TerraCore.NATIVE_VERSION`, `terra 56 erode stamp`
(`test_terra_golden` checks it). The log below lists the strings newest first.

`terra 56 erode stamp`: adds kind 23 (`erode`, deterministic C++17 thermal talus relaxation and
localized hydraulic rill carving with backward-halo `TILE = 128` seam parity), brush falloff curves
(`Soft`/`Dome`/`Plateau`/`Sharp`) and deterministic hash-FBM noise jitter packed backward-compatibly
in `stroke` `mode`, and backward-compatible Landform Stamp profile flags (`Mesa`/`Crater` on `hill`,
`Crested Ridge`/`Ravine` on `ridge`) in `S_COMPOSE` (`VersionGate.PROTOCOL` bumped `6 -> 7`). Before
it, `terra 55 ramp cliff`: adds kind 21 (`ramp`, two-point linear / S-curve slope with soft embankments)
and kind 22 (`cliff`, directional Chaikin escarpment spline with steep rock face and concave scree
foot) in `S_COMPOSE` (`VersionGate.PROTOCOL` bumped `5 -> 6`). Before it, `terra 54 tile128`: raised
`TILE` from 64 to 128 and lifted the `MAX_GRID_SIDE` clamp to 8193 (`512 m` ceiling, tiled SHD/ZN).
Before it, `terra 53 hole mask`: adds kind 20 (`hole`, `S_HOLES`, `A_HM`) for 1-bit terrain hole cutouts
(caves and overhangs) packed into `grid_h2.a` (`tile_bytes` kind 4) and `doc_hole_bits()` for
per-dirty-tile Jolt `HeightMapShape3D` NaN masking. Zero pre-existing derive arrays change. Before
it, `terra 52 one river one snap` (card legible X7): the drawn river's A/B switches are deleted. Every
drawn river is the continuous profile with the snapped fall's edge, pool and freeze rules; the
environment variables `TT_RIVER_PROFILE` and `TT_RIVER_SNAP`, the `set_river_profile`,
`set_river_snap` and `set_hold` methods, the extra snap rules (`SNAP_EXIT`, `SNAP_TIMED`,
`SNAP_BARE`) and the reach model's drawn-river code (the windowed conditioner, the lip split, the
held face cut and flow extension, the held memory, the look-ahead, `straighten_faces` and
`anchored_down`) went with them. No derive output on the default side moved. Before it, `terra 51
the river runs whole` (card river-ship): the continuous river and the snapped fall (mask 15) became
the default, with `TT_RIVER_PROFILE=0` and `TT_RIVER_SNAP=0` to turn them off for A/B. Before
it, `terra 50 the forming face pours` (card river-pour), `terra 49 the water ends at the brink` (card
river-lip), `terra 48 the drape leaves its white to the face` (card river-box), `terra 41 the pool
holds` (card fall-pool: the held front stops carrying a held line on once the pen is down on the
fall's foot ground, so no pit opens where a turning stroke never goes), `terra 40 the fall faces down
the ledge` (card fall-face: a fall faces the ground's downhill across its lip, not the drawn line, so
it does not swing as the pen crosses), `terra 39 the held fall holds` (card fall-final: a held river
nearing a lip is carried on along the look-ahead ground to past the face's foot, so its fall lands as
the pen crosses the lip; `terra 35` and `36` came from card water-bits), `terra 34 held lip holds`
(card water-draw-polish: a held river's end stays its half width behind a lip until the fall lands,
so its round end never stands the upper water over the face), `terra 33 held foot holds` (card
held-ease: a held fall's foot does not flip by a point on float noise in an arc of exactly
FALL_RUN, so its bottom does not alternate between held derives), `terra 32 held looks ahead` (card
held-today: a held river's gap fill reads 4.5 m past the pen, so a gap the finished river bridges
never shows a fall while held), `terra 31 steep steps fall` (card straight-falls: a steep step of
0.75 m up to 2.5 m is a fall record, not a chute; no bank fill under a fall's curtain), `terra 30
drawn order flows` (card river-direction: a drawn river is never flipped, held or settled; a gap
under `GAP_M` is filled), `terra 28 held keeps its line` (card live-fall-steady), `terra 27 chute
water level` (card water-chute-dry: WL follows a chute's ramp in its channel, and a river channel
holding a sample over the ground wets it even where another river's bank cut controls it), `terra
26 water layer rect` (card water-held-tiles: `wl_rect` covers every change kind 7 reads, WL, LN and
H2, so a held pond's carve inside its old reach uploads its tiles; before it, card
water-tiles-build's live water tile layers, `tile_bytes` kinds 6 and 7, over water-data-model's
drawn river and dabbed pond kinds 18 and 19). Strings between 21 and 51 that are not named here
were not recorded.

`terra 21 digests` (card terraform-digests:
`checked_digests()`, the CHECKED six a gesture side carries and a peer compares, hashed on the derive's
own thread as it settles, so a press, a landing, a peer's check and the wall sync read a cached copy
instead of hashing every array on the main thread, 5.4 ms at 320 ft; the same bits, the "water" digest's
SHA-256 now native too, `terra_sha256.h`; `test_terra_digests.gd`). Before it, `terra 20 held snap` (card
terraform-p3-held-path round 2: `doc_moved`, the held snap's filter, HeightEditor.snap_eps_m; the smooth
stage runs its passes once over the bounding rect of its region, row-parallel, each tile copying from it,
the same bits; and, in GDScript, held sculpt frames pipelined onto the derive's thread, TerraSession
"Pipelined held frames", the ground one frame behind the dabs; `test_terra_held_pipeline.gd`). Before it,
`terra 19 held tail` (card terraform-p3-held-path: while the only compose edits since the last derive are appends to one sculpt
stroke that is the last compose primitive, compose applies only the new dabs over the composed heights it
holds, `work["compose_tail"]` their count, -1 otherwise; a stroke's dabs add one by one in document order,
so the bits are the whole stack's, no digest moved, `test_terra_held_tail.gd`. In game at 320 ft a held
Smooth's compose fell from 3.0 to 0.06 ms a frame and a held Raise's from 1.3). Before it, `terra 18 smooth
bounds` (card terraform-p3-smooth round 2: the smooth passes run over the bounds their reads need; same
bits, no digest moved). Before it, `terra 17 smooth` (card terraform-p3-smooth: the
smooth stage diffuses in four passes by a per-dab variance that follows the brush radius, so Smooth evens a
held mound as HeightStroke does; it moves the digests of a map with a smooth stroke). Before it, `terra 16
falls` (card terraform-p3-falls: the
carve's level line over a fall record is the soft lip, `fall_level`, WaterCarve.fall_profile ported, so the bed
curves over and down as the painted curtain does; it moves the carve digests of a map with a fall). Before it,
`terra 15 water` (card terraform-p3-water: a
pond's level is held by its rim as the rivers beside it carve it, GAP-P2, which moves the water digests of a map
with a pond on a river's bank; `doc_water` and `water_fill`, the water field's inputs from the derive, "Water
from the derive"). Before it, `terra 14 held reads` (card terraform-p3-held: `write_doc` and `set_held`; no
digest moved). Before that, `terra 13 painted stages` (card
terraform-p3-painted-native: the Painted stages, "The stage chain"; they add digests and move none). Before that,
`terra 12 chute banks` (card chute-bank): a chute's
banks hold its water. The ramp stands up to its drop over the lower reach's level, and the carve's smooth minimum,
gated on that level, ran at full strength at the ramp's waterline and cut the bank edge up to `BANK_SOFT` / 4 (0.11 m)
under the chute's surface; beside the top of the corpus ramp the ground also stood up to 0.10 m under it past the
fill's 0.36 m levee. WaterField spilled a calm sheet onto that bank (144 samples up to 0.12 m deep beside the corpus
chute: the owner's "glassy patch"). Beside a ramp the smooth minimum is now gated on the ramp's line, and beside a
ramp and over `CHUTE_SHOULDER_M` (1.25 m) of arc above it the bank's fill holds the line plus 0.08 m out to 1.25 m
past the water (the field's bank reach, `WaterGeometry.RIVER_BANK_M`, and a quarter meter); a moved chute line
dirties that much more arc above it. Bank spill beside the corpus chute, the 0.15 slope's four and the bent
river's four is now at most 0.016 m at the waterline (`test_no_water_lies_on_a_chute_s_banks`,
`test_a_chute_s_bank_shoulder_stands_over_its_water`). H1, Hp, H2, SL, HB, CV and CT moved in all six golden cases
(each holds the corpus chute); H0, WL and falls did not.

`terra 11 path seams` (card terraform-p2-path-seam):
where a path bends back on itself, a sample in reach of two of its stretches no longer takes its height from the
nearest one alone (a ragged seam with a 0.4-0.8 m jump where the two shoulders met). Each stretch is a local
minimum of the distance along the line, counted by its prominence; with two or more in reach their targets blend
by inverse squared distance from each tread's edge, held over the ground by the union of their shoulders, so each
tread stays flat and the ground between is one soft bank (`path_arms`, terra_kind_path.cpp). A sample with one
stretch in reach keeps the old bytes: none of the 105 golden digests moved (the corpus path never comes back
within reach of itself), `test_terra_path` pins a straight path's Hp, H2 and PM digests, and a new golden case,
`switchback_40` (the corpus with a hairpin path on the west hill's flank, 21 digests), carries the blend
through the three-platform parity run. Before it `terra 10 chutes` (card terraform-p2-chutes, from
spike terraform-low-falls-probe, approach C): a step of 0.75 m up to CHUTE_MAX_M (2.5 m) is a chute, not a fall.
The carve's level line (`River::chute`, the record's `chute`, hashed by the water digest) eases it down as a
smoothstep ramp from the step's shared point (the segment's middle, where the bridge splits the reaches) over
`chute_run(drop, room)` = min(drop / 0.3, arc to the next step's shared point or the line's end), so chutes back
to back meet end to start; no fall record, no pool, no lip line. The bridge marks its bodies `WaterBody.chutes`
(saved as "chutes": true), so `WaterFalls.is_drop` is false for such a step and it is drawn as a riffle over the
same run (`WaterFalls.chute_run`: RiverProfile's level easing, WaterMeshBuilder's sheet along the lower course's
arc), with broken white along it (WaterFieldStroke CHUTE_*: a few bold soft lumps of energy 0.3 up to a peak of
0.64-0.8, carried 1 m past the run; each chute draws its own lump length, 0.8-1.4 m, and peak from a hash of the
stroke and its index, so chutes back to back do not repeat). Banks
beside a chute stand at 35-38 degrees where the face carve cut 74-83. Steps of 2.5 m or more are falls as before.
55 of 105 golden digests moved (H1, H2, Hp, WL, SL, CT, CV, DW, HB, WM and falls of every case). It replaced
`terra 9 paint cache` on main (card terraform-p2-paint-cache: the held coat's per-tile cache, no byte moved) and
the branch-only `terra 9 pools` (card terraform-p2-river-polish: pools below low falls, `hws` per point, and
round 3's lip line and soft-fall white, all removed with the chutes). Before them, `terra 8 paint` (card terraform-p2-paint-path:
four-entry paint planes, coats with SurfaceStroke's rule, paths as coats, `doc_surfaces`; regenerated after
merging `terra 7 reaches`, 15 of 105 golden digests moved against it (PI, PW and CT of every case; heights and water
unchanged); before it `terra 7 reaches`, the
slope-scaled flat reaches, and `terra 6 sculpt kinds`: the level and sculpt kinds, `consolidate`, the smooth
stage's exposure model), and the golden fixture's `version` follows it. The scatter library's string carries `terra`
(`ttscatter 12 curves water chunk fields wfield2 terra crop`), so a stale DLL fails
`test_scatter_native`. After pulling a change here, rebuild `native/` (AGENTS.md "Testing").
Without the library every terra test is pending with "the native library is not built", which CI
treats as a failure.

## Tests

| Test | Covers |
|---|---|
| `test_terra_update_equals_build.gd` | the corpus added one primitive at a time, a 40-dab held raise across both rivers, smooth, lower, an undone hill, a moved wall, a 12-dab held terrace, an async river landing: every digest equals a fresh `derive_full` |
| `test_terra_kinds.gd` | the two registries agree; ids and names unique, none in 9 to 15; registration order never changes the table; each kind accepts the corpus (and the terraced corpus) and refuses a short, long, too-few-items, NaN, Inf or out-of-range layout and its own field ranges; GDScript and native bounds agree; `set_prim` and the map reader refuse an unknown id |
| `test_terra_determinism.gd` | two runs of one instance, serial against 1 and 8 workers, two instances deriving at once |
| `test_terra_water_laws.gd` | no level climbs downstream, the tributary joins and falls, the wall opens at the river, the pond holds water |
| `test_terra_golden.gd` | `version()`, and the corpus on a 40 x 40 and a 40 x 48 cell map, plus the terraced corpus on 40 x 40 and the corpus with a switchback path on 40 x 40, against `tests/fixtures/terra_corpus_digests.json` |
| `test_terra_cache.gd` | the derived record: with a matching key a fresh derive gives the recorded digests through the map document (the record reads back bit for bit, under 512 bytes); the snapshot's copy; a stale record is not written; each key change (grid, core version, a mute, a moved float) misses quietly while an add and its undo keep the key; one H2 sample set outside the chain gives `mismatch` naming only H2 with one warning; every truncation, a trailing byte, the entry cap, bad magic, a newer version, too many digests, names out of order or malformed are refused while the terrain still loads; a map without terrain is unaffected |
| `test_terra_session.gd` | the session through `MapSourceLoader`: switch off makes no session and no `TerraDerive` and the fingerprint equals the stripped map's (but `terra`); switch on without a section makes none; the setting's default; switch on, the digests equal a fresh `derive_full`, the save writes the record, and a reload through `load_async` matches it with equal digests; every edit op (one queued during the attach, some back to back) lands equal to a fresh derive; closing mid-attach and mid-`derive_async` parks and later lets go; a refused section is kept and saved back untouched in format 6 |
| `test_terra_bridge.gd` | `doc_rect`; `doc_heights` is H2 at the even samples and `doc_heights_diff` the tight rect (bits, clipping, another grid refused); a load with the switch on swaps in the derived ground and the collision equals `height_at` at 200 random samples; a new map with the switch on has a one-plane section, derived heights and a matching record, with it off none |
| `test_terra_bridge_law.gd` | the bridge law over a 40-dab held raise through `TerraBridge.held` across the corpus rivers, every frame derived at once, then an async release; the collision equals the bridged heights, which equal a build; the water half (bodies with their ids and the pond mask equal `water_of`) after the load, the press and the release, none written on a held frame; a pond added and removed lands through `WaterEditor.land_external` (the record filled, the dressing and AuthoredWater follow) |
| `test_terra_water_bridge.gd` | runs and depth classes; the corpus as one body per run of equal levels and one per pond (ids from 1, valid for the writer); the wet set of `WaterGeometry.levels` against WL > H2 at even samples (only shoreline samples differ: 80 of 4677 at 200 ft); `WaterFalls.falls` against the fall records (exact); a river past the edge keeps its drawn course; the river cap refused, not truncated; ids and mask equal after a reload and a late join (each re-derived); AuthoredWater, the flow and the Painted water field build |
| `test_terra_editor.gd` | a scripted add / append / remove / splice gesture is one entry whose undo and redo return `TerraDoc.digest()` and every derived digest (and the bridged heights) to their before and after values; a redo pressed before the undo lands queues and lands after it; the inverse builder and the splice restore the encoded section exactly, and a refused splice changes nothing; switch off on a map with a section: every ground tool refuses naming the switch and the fingerprint is unchanged; without a section today's routes; switch on, each route refuses until its card |
| `test_terra_live_edits.gd` | host and peer through bytes: after the gesture, a second gesture, both undos and a redo, equal documents, digests and `MapFingerprint`, and the peer's own check agrees; a `terra_check` op agrees, and a wrong digest is reported naming H2; malformed `terra` ops (unknown op, NaN, a short or unknown kind, a reserved flag, bad ids, next_id, digests, arity, direction) and a map without a section are refused |
| `test_terra_noblock.gd` | two walls placed in one frame, and a wall, its undo and a second wall with the first pad deriving: no call waits (`TerraEditor.waits` 0, the derive still in flight on return, each call under 50 ms), each landing lands in order on the digests a serial run lands on, the final digests and heights equal a fresh build, and a peer following the entries through bytes matches every check, the digests and `MapFingerprint` |
| `test_terra_stage_table.gd` | the table's order (each read an input or an earlier write, one writer per array); halo honesty: one H2 sample (then one FM sample) of a built map set outside the chain, every downstream stage re-run over the whole map, and each array changes only within the reach the table declares from it (the halos summed along the way, a tile more past a snapped row; the Painted document-grid arrays too), with the incremental derive giving the same bytes. A halo one sample short fails it (checked 2026-11-22 with the look row at 13) |
| `test_terra_painted_native.gd` | the Painted stages on the bridged corpus document after a build and after a 41-dab held raise over the rivers and a moved wet dressing: the shade texels equal `GroundShadeField.bake`, the rule fields `sample_fields_gdscript` over each tile's document block (and `grid_fields` to 1e-10), the zone and char maps `GroundZoneMaps`, the skirt `skirt_vertex_mirror`, bit for bit; the incremental derive equals a fresh one for every digest; `tile_bytes` kinds 4 and 5 and `tile_range` copy H2, RF and `tile_collision`'s range; no plan, no work |

`tests/unit/terra_corpus.gd` (`TerraCorpus`) is the spike's test scene placed on a map document's
frame; `tests/unit/terra_rig.gd` (`TerraRig`) loads it through `MapSourceLoader` with an editor over it.
The core has no off switch: every test runs with it, and a test of the missing-library fallback
sets `TerraCore.native_missing_for_tests` and restores it. `.github/native/parity.sh` runs `test_terra_golden` on every platform CI builds, debug and
release, and fails if it is pending or does not report its matched digests. A platform that
disagrees is a bug in `terra_math.h`, never in the fixture. A deliberate change to the derive (a
stage, a constant, the ground rules) regenerates the fixture: the failing test prints the new
cases as JSON.
