# Water

## Current path

**What runs** (a map with a terrain section, the core on; [terraform.md](terraform.md)):

1. A Water press: `WaterBrush.begin` calls `TerraWaterLive.begin`, so the river or pond is carved
   and filled under the pen each frame; `TerraBridgeLive` draws each held landing's water on
   `WaterGrid` (in the painted water's material) where the painted field has not caught up.
2. A settled landing: `TerraBridge.land` writes the derive's water into `MapDocument.water_bodies`
   and `pond_mask` through `TerraWaterBridge.bodies`; `TerraWaterBodies` builds the collision
   (`WaterSurface`) and the `WaterZone`s from the derive's water level, in either look.
3. Drawing, Painted: `PainterWater.paint` binds `PainterWaterField`, whose source is a
   `TerraWaterField` (the derive's tiles); `TerraBridge.land` calls `PainterWaterField.follow()`.
   `AuthoredWater.set_drawn(false)` hides its own surface and falls meshes meanwhile.

**Fallbacks**

- Classic look: `AuthoredWater` draws its `WaterMeshBuilder` surface and falls meshes from the
  bodies, and `WaterGrid` takes `shaders/water_grid.gdshader`'s flat wash. Selected by
  `RenderStyle.resolve` ([painter.md](painter.md)); `PainterWater.release` restores the Classic
  shaders and `PainterWaterField.detach` sets `AuthoredWater` drawn again. Stays until the owner
  declares the Painted look at parity with Classic.
- Release route for a stroke (`TerraEditor.carve_river`, `paint_pond_begin`, then
  `TerraWaterTools`): `TerraWaterLive.on` false, set by `AuthoringEditor.create` with
  `spread_presses` false (the play side's `LiveEdits`, most tests).
- A map without a terrain section, or no native library: its water is read-only. `AuthoredWater`
  builds the per-body collision and zones from the document's bodies, and `PainterWaterField`'s
  source is a `WaterField` of them (tested in `PainterWaterField._bind_session`: no `TerraSession`
  on the map). River, Pond and Ctrl's erase refuse their presses (`TerraEditor.refusal()`,
  [terraform.md](terraform.md) "Current path"); `WaterEditor`'s planning and carving
  (`WaterEdit`, `WaterCarve`) is still in the tree but no tool press reaches it. On a map saved
  without a section and on a dressed Blender map, River and Pond are disabled with the reason as
  their tooltip (`WaterTool.works_on`); the Water hub stays open for its Crossing tab while the map
  has water to cross, and is disabled when it has none.

**Switches that stay:** none of the water's own. The look is `RenderStyle.choice`
([painter.md](painter.md)); the core runs wherever a map has a terrain section and the native
library is built ([terraform.md](terraform.md)).
`TerraWaterBridge` is a seam, not a switch: it feeds the readers of `MapDocument.water_bodies`
(`AuthoredWater`, the flow bake, the wet dressing, crossings) and stays until the owner decides.

**Not current:** "Authoring" and "Conditioning a drawn river" describe `WaterEditor` and
`WaterEdit.plan_river`, which run only on the fallback above.

Authored water (phase 4): rivers and ponds drawn in-game live in the map document as a few
bodies, each flat at one level; the surface, the carve that shapes the ground under them, the
wet dressing on the banks and the flow map are all derived from those bodies and the heights, so
every peer builds the same water from the same few numbers. The authoring bar is one gesture: a
river drawn in one stroke splits itself into flat reaches joined by small rapids, carves its
channel, closes its ends in rounded heads, joins the water it meets and dresses its banks, with
no further control. The visual bar is the water shader's painterly read: luminous shallows, white
water on the riffles and a soft waterline, never a crisp, slightly opaque plane.

Waterfalls (the fall-or-riffle rule, the fall carve, the curtain) are in
[waterfalls.md](waterfalls.md); plank bridges and stepping stones in [crossings.md](crossings.md).
The document entries (`splines.json`, `ponds.png`, `water_flow.png`, their caps and the reader's
rules) are in [../ARCHITECTURE.md](../ARCHITECTURE.md) "Map document (map.ttmap)", Water bullet.
The Water tool's gestures and pane are in [../UI_SYSTEMS.md](../UI_SYSTEMS.md) (authoring
drawer, Water; "Brushes and gestures").

## Map

| File | Class | Role |
|------|-------|------|
| `resources/water_body.gd` | `WaterBody` | One body: stable id, kind (river or pond), depth class, `level_m`; a river's control line, half-widths and speed |
| `resources/map_document.gd` | `MapDocument` | `water_bodies`, `pond_mask`, `water_flow` / `water_flow_size`, `water_dressing` (a derived cache), `next_water_id()` |
| `utils/map_water_io.gd` | `MapWaterIO` | Writes and validates the water entries for `MapDocumentIO` |
| `utils/water_geometry.gd` | `WaterGeometry` | Pure: smoothed courses, areas, levels, wet samples, `reach_ranges`, `nearest_field`, `river_courses` |
| `utils/water_flow_baker.gd` | `WaterFlowBaker` | The flow map bake |
| `utils/water_mesh_builder.gd` | `WaterMeshBuilder` | Pure: the merged surface mesh, `sample_owners`, cascades, zone tiles, `snapshot` |
| `scenes/terrain/authored_water.gd` | `AuthoredWater` | The node under the map root: mesh, surface bodies, zones, `refresh_map()`, the shared fall material |
| `utils/water_field.gd` | `WaterField` | One water height per sample derived from the document's bodies ([water_field.md](water_field.md)) |
| `painter/painter_water_field.gd` | `PainterWaterField` | The Painted look's water surface: one field drawn as one mesh, from a `WaterField` or the derive's `TerraWaterField` ([painter.md](painter.md) "Water") |
| `scenes/terrain/water_grid.gd` | `WaterGrid` | A live Water stroke's water, drawn from the derive's tiles while the painted field catches up |
| `utils/terraform/terra_water_bodies.gd` | `TerraWaterBodies` | The water to play on (collision and zones) from the derive's water level, on a terrain-section map |
| `utils/water_ports.gd` | `WaterPorts` | Pure: a stroke end's snap or flag near other water, the river and pond graph, the document's hydrology audit, the dig-aware re-fit |
| `utils/water_surface.gd` | `WaterSurface` | Water as ground: its collision layer, `landing_y`, `floats_at`, `is_submerged`, `surface_below` |
| `scenes/effects/water_zone.gd` | `WaterZone` | Per-body detection slabs for splashes, wakes and the visual sink |
| `utils/water_glb_utils.gd` | `WaterGlbUtils` | `process_water_meshes()`, `apply_water_settings()`, the shared water material and the flow map plane |
| `shaders/water.gdshader` | | The surface shader: `water_flow()`, shallows, foam, the waterline, the wind's chop (wind.md phase f: the ripples' slope times `WindDrift.chop_factor`, 1 at calm and at motion 0, up to 1.75 under a storm's gust front; the gust field only worked out above calm) |
| `utils/water_carve.gd` | `WaterCarve` | Pure: cross-section goals, `section`, `fall_shape`, reach steps, the pond basin, `keeps_rock`, `min_half_width` |
| `utils/water_edit.gd` | `WaterEdit` | Pure model edits: `plan_river`, `join_line`, `touch_rivers`, `erased_bodies`, `model_of` |
| `utils/water_dressing.gd` | `WaterDressing` | The wet dressing rule layer (bed, shore, depth, wet line); on a map whose terrain session runs the Painted stages the derive's wet stage writes the same layout instead (`docs/systems/terraform.md`, the wet stage) |
| `scenes/states/authoring/water_editor.gd` | `WaterEditor` | `AuthoringEditor.water`: the editor API, the worker carve, `refresh`, one history entry per edit |
| `utils/distance_field.gd` | `DistanceField` | Exact Euclidean transform for the basin carve and the dressing |
| `utils/ground_height_field.gd` | `GroundHeightField` | The grid's ground field with the water levels composed in (`raise_to_water`) |
| `utils/scatter_ground.gd` | `ScatterGround` | `wet_factor`: what grows in and by the water |
| `scenes/states/authoring/rock_keeper.gd` | `RockKeeper` | Rocks kept as props through a carve |
| `scenes/states/authoring/water_brush.gd`, `water_tool_pane.gd` | `WaterBrush` | The Water tool (`UI_SYSTEMS.md`) |
| `utils/river_exits.gd` | `RiverExits` | Pure: which river ends leave the map, their course past the edge (drawn or derived), the drawn line's split |
| `utils/river_exit_mesh.gd` | `RiverExitMesh` | Pure: the skirt's channel patch and the water ribbon past the edge |
| `scenes/terrain/skirt_exits.gd`, `skirt_backdrop.gd` | `SkirtExits`, `SkirtBackdrop` | The skirt's channel and ribbon nodes; the opaque skirt's backdrop and fog |

## Model

Phase 4, P4-1 is data and algorithms only; the surface, carve and tool follow. Plan:
`docs/superpowers/plans/2026-09-27-phase4-water.md` (local).

- **Bodies** (`WaterBody`, `resources/water_body.gd`): a river is a control polyline in
  map XZ (first point upstream, so it flows toward the last) with a half-width per point,
  a flow speed and a depth class; a pond is an area painted on the sample grid
  (`MapDocument.pond_mask`, byte = pond id, like the biome masks, so a brush paints,
  erases and undoes it with the existing byte-mask machinery; a polygon would need its
  own editing and boolean operations). Every body is flat: one `level_m`. Depth classes
  map to meters of water below the level (`WaterBody.DEPTH_M`: ankle 0.3, waist 0.9,
  deep 2.0); tokens stand on the bed in ankle and waist water and float in deep water.
  Ids are stable (`MapDocument.next_water_id()` never renumbers).
- **Areas and wet samples** (`WaterGeometry`, `utils/water_geometry.gd`): everything
  derived from a river follows its course, the control line Chaikin-smoothed twice (as
  terrain-paint does). A river's area is within its half-width (at the nearest point of
  the course) plus `RIVER_BANK_M` (1 m) of it; a pond's is its mask samples. A sample is
  wet when it is in a body's area and its ground is below that body's level; overlaps
  take the highest level (`levels()`, `wet_mask()`, `body_area()`, `wet_samples()`), except
  that a river whose last point lies on a LOWER pond's mask feeds it (`fed_ponds()`) and the
  pond owns its mask (`levels()`, `level_at()`, `WaterMeshBuilder.sample_owners()`); the mesh
  lays a sheet from the river's level down to the pond's where it enters (`_inflow()`, card
  painter-fall-continuity: before, the river stood over the pond as a slab and the bed showed
  under its edge as a tan band; past the channel that sheet falls to the sides at
  `RUN_OUT_SLOPE`). Perched water (card painter-fall-round2): where later digging took a river's
  ground away (a sculpt dig, or a pond painted under it; a pond dug beside it no longer does,
  since its banks yield to the river's since card painter-river-profile, "Ponds" under
  Authoring), a wet sample the river owns alone that lost its
  bank (`BANK_MARGIN_M` past the half-width and `BANK_HOLD_M` under the level) or its bed (deeper
  than `WaterMeshBuilder.hold_depth()`: the depth and `HOLD_SLACK_M`, plus the deepest plunge pool
  below a fall; never for a river with an end in other water, whose basin may have deepened it)
  is drawn by a sheet that falls from the held water at `PERCHED_SLOPE` and runs on as a film
  (`_perched()`), not by the flat, and is not wet (no collision, no zone); a free end that is
  itself perched gets no run-out. Before, the flat hung over the dug ground cut square along the
  river's area (the tall ankle fall of the round-2 map: a 3 m wide slab up to 3.4 m in the air).
  `nearest_field()` is the shared per-segment rasterizer (distance, half-width and
  tangent of the nearest segment on any regular grid). Since P4-3 a river's area stops
  flush at an end another river continues from (the next reach of one stroke: its first
  point is this one's last, `flush_ends()`): the half-plane beyond the shared point is cut
  off, so a reach's flat water ends at the crest the carve leaves there instead of hanging
  round it over the riffle below.
- **Level rules:** a river's level is the lowest ground along its centerline minus
  `FREEBOARD_M` (0.15 m), so the surface stays below its banks all along. A stroke over
  sloped ground is split into flat reaches (`reach_ranges()`: no reach spans more than
  `REACH_DROP_M`, 0.5 m, of centerline ground; consecutive reaches share their boundary
  point), each its own river body; a step of 0.75 m or more between reaches is a waterfall
  ([waterfalls.md](waterfalls.md)). A pond's level is the lowest ground on the rim of its
  area minus the freeboard (`pond_rim_level()`).
- **From the terraforming core** (card terraform-p2-bridge-water; switch `tt_sim/terrain/core` on,
  a map with a terrain section): the bodies and the pond mask are not authored here but derived,
  written by `TerraBridge` from the core's solved water (`TerraWaterBridge`: one river body per
  flat reach, reaches sharing the step's midpoint, ponds from their outlines, ids in document
  order), so everything in this section reads them unchanged. Rules and numbers:
  [terraform.md](terraform.md) "The bridge".
- **Waterfalls:** the fall-or-riffle rule (`WaterFalls`, `WaterFallPlan`), the lips the plan
  inserts as forced reach boundaries, the face points freed of the reach rule
  (`WaterGeometry.reach_ranges(ground, max_drop, forced, free)`) and everything derived from
  a fall are in [waterfalls.md](waterfalls.md). Nothing about a fall is persisted; it derives
  from `water_bodies` and the heights.
- **Flow bake** (`WaterFlowBaker`, `utils/water_flow_baker.gd`): terrain-paint's
  `flow_bake.py` field ported exactly (nearest-segment tangent per river, inverse-square
  weights within half-width plus bank, speed per body, not renormalized, box mean over
  0.75 m, |F| clamped to 1, then the bank fade: the wet mask box-blurred 3x3
  `max(1, round(3N / 512))` times), with the wet mask read from document heights below
  the per-sample level instead of ray casts. Ponds add no flow. One map-wide flow map per
  map, because the water shader has one flow sampler per level. Resolution: about 4
  texels per meter (`TEXEL_M` 0.25, the default sample spacing), 244 x 244 on a 200 ft
  map; measured ~0.3 s there with three rivers of 40 points (128: 0.12 s, 256: 0.33 s,
  512: 1.2 s), so a bake on stroke release stays interactive. Deterministic; it ships in
  the document, so a peer bakes only a flow that arrives missing or stale. A fall's face samples
  (`WaterFalls.footprint()`) count as wet, so the bank fade does not cut the flow at a lip.
- **The flow is derived data with a stamp** (card painter-water-flowbake, 2026-11-21): every bake
  records `WaterFlowBaker.stamp()` of its inputs (grid, tier height, seed, heights, pond mask, the
  bodies in their saved form, `BAKE_VERSION`) in `MapDocument.water_flow_stamp`, saved in
  `splines.json`'s `flow` object. Every load checks it on a worker (`AuthoredLoadPrep.FLOW`,
  `WaterFlowBaker.refreshed()`; `MapSourceLoader` stores the result before the water's nodes, and
  `AuthoredWater.create()` without prepared geometry, a dressed GLB's, runs `ensure()` in place):
  a level written without a flow, saved before the stamp, edited outside the editor or baked by
  an older `BAKE_VERSION` loads with its flow baked again, so no level draws its rivers as still
  water by mistake. Before this, `water_corpus.gd build` wrote every corpus level without a flow
  and nothing rebaked it. Cost on the corpus maps (headless, 2026-11-21): a fresh flow costs only
  the stamp, 1 to 4 ms (200 ft: 0.9 to 2.2 ms; 320 ft with 27 bodies: 2.6 to 4.2 ms); a rebake
  0.23 to 0.46 s at 200 ft and 0.87 to 1.06 s at 320 ft, in parallel with the other prep parts
  (whose threaded total was 0.16 to 1.0 s there), once per load until the level is saved again.
  Always deriving the flow at load was the alternative; at up to 1 s on a large map it would
  have lengthened every load, so the cached flow stays. Bump `BAKE_VERSION` with any change to
  the bake's output.
- **Frame (the contract with `water.gdshader` `water_flow()`):** the authored water mesh
  sits at the map origin with an identity transform and map-normalized UVs,
  u = (x + W/2) / W, v = (z + H/2) / H. Texel (i, j) is Image column i, row j (row 0 is
  the Image's first row, which Godot samples at v near 0); its center is at
  u = (i + 0.5) / nx, v = (j + 0.5) / nz. R, G = (flow x, -flow z) * 0.5 + 0.5, because
  the shader reads f = rg * 2 - 1 as Blender-style local (x, y) and rotates local
  (f.x, 0, -f.y) through the model matrix. Border texels repeat the flow of the texel just
  inside them (they were still (128, 128) until painter-water-edge3: the in-map water's last
  quarter meter read as still water, a pale hairline across a river at the map edge).
  `test_water_flow_baker.gd` decodes bakes through a mirror of `water_flow()`.

## Runtime

Phase 4, P4-2: the document's water as a surface in play and in authoring, and water as
ground for tokens, the grid, the measure tool and the drag ruler, on authored and Blender
maps.

- **One merged mesh** (`WaterMeshBuilder`, `utils/water_mesh_builder.gd`, pure): every body
  in one `MeshInstance3D` named `AuthoredWater-water`, because the water shader has one flow
  sampler per level. Identity transform at the map origin, map-normalized UVs (the flow
  map's frame, above). Coverage is on the document's sample grid: each sample belongs to
  the highest body whose area holds it (`sample_owners()`, WaterGeometry's rule), a cell
  (the quad between four samples) is water when any corner is wet, flat at the level of its
  highest wet corner's body, and one more ring of cells is added where all four corners
  stand at or above that level (`MARGIN_CELLS`, tucked under the banks: the edge stays
  buried when the shader's vertex bob lifts it or a bank meets the surface exactly at a
  sample; a cell with a corner below the level outside the body's area is never added, it
  would show an edge in the air). The shader's depth-based shallows and foam draw the
  waterline where ground meets the surface. The sample grid is the resolution because
  coverage is decided per sample. No shadow; `Constants.BOUNDS_EXEMPT_META` like the skirt,
  so camera bounds and the reflection probe measure the ground. A 200 ft map with a three-
  reach river and two ponds: 10,026 vertices, 18,784 triangles.
- **Node** (`AuthoredWater`, `scenes/terrain/authored_water.gd`, under the map root): the
  mesh, whose surface material is a `StandardMaterial3D` carrying the document's flow map
  (`MapDocument.water_flow`) as its emission texture, exactly where
  `WaterGlbUtils.process_water_meshes()` looks for a Blender plane's; per body a surface
  body and a WaterZone (below); `levels` / `wet` per sample and a `version` for the grid.
  On a section map under the terrain core's switch (`derived`) it makes no surface body or
  zone: the derive's `TerraWaterBodies` plays instead, and while the painted field draws
  (`drawn` false) it makes no mesh either (docs/systems/terraform.md "Water from the derive").
  `MapSourceLoader.add_authored_water()` builds it in `_build_async` for any document with
  water (authored root or a dressed GLB's root), always in authoring (so the tools and the
  grid have it from the start), then runs `process_water_meshes(root)`.
- **Refresh (authoring):** `AuthoredWater.refresh_map(map_root, doc)` is the entry the carve
  and the Water tool (P4-3, P4-4) call after an edit: the geometry and the flow bake run on
  a `WorkerThreadPool` task from a snapshot of the document (`WaterMeshBuilder.snapshot`),
  the result is swapped in on a later frame (`refreshed`), and the bake is written into the
  document, which ships it. A request while one runs queues; only the newest queued runs.
  Measured on that map: worker build 84 ms, bake 183 ms, main-thread swap 26 ms (mesh,
  concave shapes, zones, material pass). Most of that swap, 14 ms, was the carrier material
  (the StandardMaterial3D on the mesh that hands the flow texture to `process_water_meshes`):
  freeing the old carrier freed the generated shader the carriers share, and the new one built
  it again. One carrier is kept for the session and warmed as the Water tool opens
  (`warm_flow_carrier`, 2026-10-05), and the swap is 5-10 ms on the `_p6_perf_` map
  (`last_swap_parts` splits it; `PERFORMANCE.md` "Erase frame and the stroke's patch").
- **Dressed maps (GLB plus a document with water):** both kinds of mesh share the one water
  material. The flow map comes from the authored mesh whenever it carries one (the document
  has a river), whatever its size; the GLB's planes then render still water. The author drew
  those rivers on top of the Blender map, the newer and explicit intent, and a GLB plane
  covers the whole map, so the old largest-footprint rule would always silence them. A
  document with only ponds carries no flow map and the GLB's river keeps flowing
  (`WaterGlbUtils._flow_map_plane`). `process_water_meshes()` is safe to run twice over one
  tree (`PROCESSED_META`), as a dressed map does (the GLB's load, then the authored water).
- **WaterZone per body:** `WaterZone.create_for_footprint(name, level, tiles)`: the zone's
  origin on the body's surface (so splashes spawn at it) and one slab box per 5 m tile of
  the body's water (`WaterMeshBuilder.ZONE_TILE_M`, the tile's bounds of the body's wet
  cells), hanging below the surface as a Blender plane's zone does. Bodies at different
  levels (river reaches) each detect tokens under their own surface. Splashes, wakes and
  the visual sink are unchanged. A rebuild releases the tokens a replaced zone held
  (`WaterZone.release_bodies`: a freed Area3D does not report its bodies leaving).
- **Water as ground** (`WaterSurface`, `utils/water_surface.gd`): water stays off the terrain
  layer, so brushes, sculpt and paint rays and a wading token's landing see the bed. Its
  surface is collision on its own layer (`WaterSurface.LAYER`, physics layer 3, bit 4): a
  `StaticBody3D` per authored body (its triangles; `FLOATS_META` says whether it floats
  tokens) and one per Blender `-water` plane (`_attach_surface_body`, no float flag). A
  downward ray on `WALKABLE_MASK` (terrain and water) finds max(ground, water surface). A
  ray exactly through a vertex the surface triangles share can slip between them (seen at
  the map origin); `water_below()` retries a millimeter aside and grid sampling is nudged.
- **Float rule** (`WaterSurface.landing_y` / `landing_below`): a token stands on the bed in
  wadeable water and floats in deep water, its base `DRAFT_M` (0.2 m) below the surface,
  never below the bed (walking out onto a bank is continuous). Authored bodies float when
  their depth class is deep (`WaterBody.is_wadeable`); a Blender plane has no class, so it
  floats a token where the water is at least `FLOAT_DEPTH_M` (1.4 m, between waist and deep)
  deep. River (0.59 m) is wadeable. An avatar figure swims instead (`draft_for`, the swim
  rule): its draft is `SWIM_DEPTH_SHARE` (0.68) of its height, so the surface crosses its
  chest, and it counts as submerged (the cue shows) while less than `SWIM_SUBMERGED_SHARE`
  (0.4) of it is out (`submerged_share_for`); in wadeable water it stands on the bed like any
  token. Used by `TokenWater.landing_position` (the
  water cast starts `CAST_CLEARANCE_M` above the token's top, which can be under deep water)
  and `GameMap._resolve_drag_ground` (authored terrain; on a Blender map it answers only
  over water and keeps the cursor-hit height elsewhere). A floating token bobs its visuals
  (`BOB_M` 0.03 m over 2.6 s, a looping tween), decided locally after a landing or a synced
  move (`WaterSurface.floats_at`), so every peer bobs its own copy; the synced position is
  untouched. Network sync is unchanged (the dragging peer is authoritative). A token the
  water hides (`WaterSurface.is_submerged`: base under the surface, less than 10 cm or a
  fifth of its height above it) shows a `SubmergedMarker` ring on the surface over it, also
  decided locally (P4b-0; UI_SYSTEMS.md "Submerged Token Marker").
- **Grid, measure, ruler, cursor:** the ground field is max(ground, water level) on wet
  samples. Authored: `GroundHeightField.from_terrain()` finds the terrain's sibling
  `AuthoredWater` and composes `raise_to_water(heights, levels)` into an RGF texture (R the
  height, G the water flag), recomposed in place when `AuthoredTerrain.height_version` or
  `AuthoredWater.version` changes; without water the terrain's own R32F texture as before.
  GLB: the grid sampling rays hit the surface bodies (Ground field, above). The grid shader
  lifts a pixel it sees under a flagged surface (the bed, a wading token's legs) onto the
  surface along its view ray (`ground_water_at`, a few fixed-point steps; the facet test is
  skipped there) and draws after the water (`GridOverlay.RENDER_PRIORITY`), so squares stay
  continuous across a river. The measure tool, the drop indicator and the drag cursor ray
  use `WALKABLE_MASK`; the drag ruler measures surface to surface
  (`WaterSurface.surface_below`).
- **Draw order:** the water material is at render priority 0 and draws with
  `depth_draw_opaque`, so at an equal priority it erases any transparent mesh behind or under
  it entirely, above the waterline too (P4c-0 probe a). A transparent mesh drawn with the water
  sits at a priority above it: the falls 1, `SubmergedMarker` 2, `GridOverlay` 10
  ([waterfalls.md](waterfalls.md), Runtime, "Ordering").
- **Cascades (P4-3):** the steps between reaches and free river ends over a channel carved
  lower carry a sheet of water too (`WaterMeshBuilder.cascades()`, see "Reach steps" under
  Authoring).
- **Waterfalls:** a step that is a fall (`WaterFalls.is_fall`) gets no cascade sheet; the
  lip tuck, the curtain / foam ring / mist mesh (`AuthoredWater-falls`), its shader and the
  shared fall material are in [waterfalls.md](waterfalls.md) (Runtime). Under the Painted look
  only the mist of that mesh is drawn, on the painted water's one clock
  ([water_field.md](water_field.md), "the master clock").
- **Shallows in the shader (P4-5):** the refraction offset grows from nothing at the
  waterline over `refraction_depth_fade` (0.3 m of view depth): at full strength in
  millimeters of water it smeared the lit bed dressing of a steep bank facing the camera (an
  ankle stream's far bank) into a pale glassy band. Deeper water refracts as before, on
  Blender water too. The shore foam and the waterline fade apply only where the surface under
  the water is ground (`shore_ground_gate`: its normal from the depth buffer's screen
  derivatives within about 50-70 degrees of up): reeds standing in the water brought the bed
  depth to zero wherever a blade passed under the surface and drew pale foam and see-through
  shards around every clump (wetland renders). The depth-slope foam that wraps rocks and
  tokens (`fwidth` of the bed depth) fires only where the near side of the depth jump comes
  within `EDGE_FOAM_REACH` (0.3 view units, fading from half of it) of the surface (P4b-0):
  it used to trace every underwater silhouette against the bed behind it, so a boulder
  standing in a deep pool drew a thin straight light line down the water from its waterline
  to the bed (the side of its submerged flank, seen on the forest and badlands pools), and
  submerged reed blades and a wading token's legs were outlined the same way. The near side
  is the shallowest of the pixel and its neighbors across the derivative pair (by
  `FRAGCOORD` parity), so both pixels of a silhouette agree.
  The painted shader also ignores a jump whose far side is an opaque object IN FRONT of the
  surface (`EDGE_FRONT_MIN_M`, card painter-water-fringe 2026-11-20): the clamped bed depth of
  a canopy, trunk, bank or boulder pixel in the same quad read 0, so the wrap drew a 1 to 2 px
  white outline round everything that overlaps water on screen. The unclamped depth gap
  (negative where the scene is nearer than the surface) is read across the same derivative
  pair; past 0.12 m (or three pixels' footprint, if larger) the wrap fades out, fully at three
  times that. A waterline (a gap of a few pixels) keeps its wrap.
- **Clear shallows (2026-10-05, the ford follow-up):** where the vertical water column over
  ground (the bed's world position from the depth buffer against the surface's) is under
  `CLEAR_END` 0.3 m, full from `CLEAR_FULL` 0.12 m, the bed shows through as a clear
  shallow: the absorption keeps `CLEAR_PATH` 0.15 of its path, the tint stays the shallows
  color, the bed is saturated as wet stone (`CLEAR_SATURATE`), the caustics keep the bed's
  hue (no white lift), shimmer and sky blend keep `CLEAR_GLOSS` 0.45 and the specular
  `CLEAR_SPECULAR` 0.35 (the sky's reflection outshone a dark bed). `CLEAR_EMIT` 0.85 of the
  color goes out as emission instead of albedo: the bed is the screen prepass, already lit,
  and lit a second time a sunlit bar took the sky's blue and read as teal-gray water. A ford's
  crest (0.15 m) now reads as a paler, warmer band of gravel across the channel with the
  stones' foam on its downstream lip, and every shore shows its bed along a thin margin. Water
  deeper than 0.3 m renders exactly as before (the deep pond and the waist river's body are
  unchanged in the phase 4d judgment set); the foam terms are untouched.
- **Not yet:** water on a dressed map is only drawn and floated, and the authoring grid of
  a dressed map is sampled once at open.

## Authoring

Phase 4, P4-3: what a river or pond does to the ground, the plants and the rocks, as an
editor API the Water tool (P4-4) calls.

- **API** (`AuthoringEditor.water`, a `WaterEditor`, `scenes/states/authoring/
  water_editor.gd`, part of the editor that shares its ground machinery; world frame):
  `carve_river(points: PackedVector2Array of
  world XZ, upstream first; half_widths (one per point, or one for all); depth_class;
  speed) -> id of the first reach or -1`; `paint_pond_begin(depth_class, press point) ->
  bool`, `paint_pond_dab(from, to, radius)`, `paint_pond_end() -> bool` (a press inside a
  pond extends it); `erase_water_begin() -> bool`, `erase_water_dab(from, to, radius)`,
  `erase_water_end() -> bool`; `cancel_stroke()`. Pond and erase strokes also answer the
  editor's generic `stroke_dab()` / `end_stroke()` / `cancel_stroke()`. `can_carve()` is
  `can_sculpt()` (no carving on a dressed GLB); erasing works on any map with water. A
  refused carve or pond press says why in `last_refusal` (`REFUSED_NO_CARVE`, `_SHORT`,
  `_FULL`, `_IN_WATER`). Each operation is one history entry: the heights diff
  (`HeightStroke.lower_to`, a one-shot carve recorded like a dab), the water model before and
  after (`WaterEdit.model_of`: body copies and the ZSTD pond mask), the wet dressing before and
  after (ZSTD; undo sets it back instead of recomputing it), the props cells it changed and
  the rocks it kept; undo and redo put both sides back exactly. The scatter then regrows over
  the area grown by the shore band. A sculpt stroke (and its undo or redo) on a map with water
  recomputes the dressing (`WaterEditor.refresh(then)`, P4-5): with `use_worker` on a worker
  from a snapshot, like an edit's compute, landing on a later frame (the field, the ground's
  texture, the surface's refresh), and the stroke's rock keeping and regeneration, which read
  the dressing, run as `then` once it lands; `finish_height_work()` lands it at once. In the
  running game a sculpt release by a river went from 118-119 ms to 28-30 ms worst frame.
- **Worker carve (P4-4):** the heavy, pure half of an edit, `WaterEditor.compute(snapshot,
  spec, out)`, runs on a snapshot of the document (`snapshot_of`: grid, heights, seed, bodies,
  pond mask): the carve goals (`WaterCarve`), the heights lowered to them (`lower()`, exactly
  `lower_to`'s rule), the dressing of the result (`WaterDressing.refresh`) and the owner of
  each sample (`WaterMeshBuilder.sample_owners`, for the rock rule). With `use_worker` (set by
  `AuthoringController` for the Water tool) it is a `WorkerThreadPool` task and the document
  is untouched until it lands; without (tests, probes) it runs at once. `_land()` applies it
  over three frames: the water model, `lower_to` with the computed goals, the terrain's
  chunks, collision and plant snap, and the water surface's rebuild (on its own worker); then
  the terrain settle (`_settle()`: its rule fields over the carve); then (`_finish()`) the
  dressing texture (the first water on a map re-plans the ground's layers and refreshes the
  whole ground), rocks, the regeneration request and the history entry. While an edit computes or lands `is_working()` is true, which
  `AuthoringEditor.has_height_work()` includes (a save or an autosave waits);
  `AuthoringEditor.finish_height_work()` (called before any other edit, undo and save) lands
  it at once via `finish_work()`. The same function computes both paths, so the worker result
  is identical to the synchronous one (`test_water_tool.gd`). Measured on a 150 ft map in the
  render job (frames recorded around the release): worst frame 21-42 ms landing a 45 m waist
  river (42 ms only for a map's first water), 12-23 ms for a stream, 17-30 ms for ponds,
  9-22 ms for an erase, against 0.26-0.66 s
  of main thread per edit before (P4-3, 200 ft; `docs/PERFORMANCE.md` "Water tool").
- **Rivers** (`WaterEdit.plan_river`): the line is resampled every 2 m (`RESAMPLE_M`), each
  half-width clamped to at least `WaterCarve.min_half_width()` of its depth class (ankle
  0.44 m, waist 1.33 m, deep 2.96 m: a narrower channel cannot reach its depth without a
  rock-steep shore), split into flat reaches by the ground under the line (P4-1's
  `reach_ranges`, levels by `reach_level`), each a river body with its own id. The order in
  `plan_river`, with the waterfall steps: join (`join_line`), resample, ground (with the
  level-plus-freeboard override under existing water), orient, fine profile, lips, shape,
  reach split ([waterfalls.md](waterfalls.md), Model).
- **Confluences (P4-4, `WaterEdit.join_line`):** a line that starts or ends in existing
  water (`WaterGeometry.is_wet_at`: ground under `level_at()`, the highest level of the
  bodies whose area holds the point) is cut at that water's edge, found by bisection, and
  ends `JOIN_INSET_M` (0.6 m) into it; points in water between dry stretches stay. Under
  existing water `plan_river` reads that water's level plus the freeboard as the ground, so
  the reach that meets it is at its level (an inflow joins flush) or below it (an outflow
  never stands above the pond it leaves), never down on its bed. The carve leaves such an end
  open (no taper, full width into the other water) and the mesh gives it no run-out sheet
  (`WaterMeshBuilder._run_out` skips an end in other water). A line lying all in water makes
  nothing (`REFUSED_IN_WATER`).
- **Cross-section** (`WaterCarve`): every sample within `BANK_REACH_M` (6 m) of the
  waterline gets a goal from its edge offset e (distance to the course minus the
  half-width; a pond: its signed distance to the edge of its painted area): the waterline
  at e = 0 on the level, into the water the shore slope of the depth class (ankle 1:4,
  waist 0.4, deep 0.65; steepened for a narrow channel up to `MAX_SHORE_SLOPE` 0.9, 42
  degrees, so at least `BED_SHARE` of the width is flat bed) down to the bed at level -
  depth, away from it the bank slope (0.33 / 0.45 / 0.6) until it meets the ground. The
  toe is a smooth maximum (0.25 m); the top of the bank eases the cut in over
  `TOP_SOFT_M` (0.3 m: lowered by d^2 (2 - d / k) / k for a wanted cut d, never more than
  asked), so a crest or waterline is never dug below its goal; the last 2 m of the reach fade
  back to the ground. The carve only lowers (`min(start, goal)`). The steepest bank (31
  degrees) and shore (42) stay below the cliff rule's 44, so a channel is never a rock
  trench unless the ground was rock.
- **The river profile** (card painter-river-profile, `RiverProfile`, `utils/river_profile.gd`,
  pure): one profile per stroke, the one description of a carved river the carve reads. It
  holds the joined course (`WaterCarve.joined_course`), the reaches' levels and the steps' fall
  flags, gives along the arc length the bank level, the bed, the gorge share and the sill share
  (`at()`), the rounded heads (`head()`) and the course rasterized on the sample grid
  (`field()`), and lists every fall as an entry of its own (`falls`: lip, carved foot and plunge
  pool end as arcs, with the two levels). `stations(doc, spacing)` samples it over a document's
  ground with an undermined flag per station (a bank point `WaterMeshBuilder.BANK_MARGIN_M` past
  the half-width more than `BANK_HOLD_M` under the level, or the center more than `HOLD_SLACK_M`
  under the bed: the perched rule's tests per station; never on a fall's face or near an end
  in other water). `RiverProfile.strokes(bodies)` groups a document's river reaches into
  ordered strokes. Each fall's drop also sets the scale of the painted field's foot coordinate
  (`WaterFieldStroke.table`: arc to the foot divided by `clamp(drop / 3 m, 0.45, 1)`), so the
  shader's foot rules shrink on a low fall (docs/systems/water_field.md "The exact waterline and the
  foot rules", look-pending).
- **Reach steps:** the stroke's reaches are carved as one course (their courses joined,
  exactly the lines their areas come from) with a bed line along its arc length
  (`RiverProfile.at`): each reach flat at level - depth; toward a shared point the bed rises over a
  pool tail to a crest (`step_shape`: just under the upper level for a full step,
  `CREST_RISE_PER_DROP` x the drop over the bed for a small one, so a 10 cm step in a deep
  river is a low bar, not a weir), and below it a riffle falls at `RIFFLE_SLOPE` 0.3 to the
  lower bed while the bank level follows. The upper reach's area stops flush at the shared
  point, so its pool runs shallow to that line; the riffle carries a cascade sheet
  (`WaterMeshBuilder.cascades()`: 6 cm over the riffle's ground, clamped between the two
  levels, never below a surface falling at 0.3 from the upper level to the lower, over the
  channel from 1 m above the shared point to the riffle's foot). So shallow, the water
  shader draws it as white water, and the flow bake counts it as wet, so it runs
  downstream: a small rapid, not a rock lip. Across its banks (P4-5) the sheet thins to
  nothing at the carve's waterline and sinks under the bank past it
  (`WaterMeshBuilder.CASCADE_EDGE_SLOPE`, over about a sample each side); since the sheet's
  triangles are the ground's own, its visible edge is where the two interpolated surfaces
  cross, a smooth curve whatever the grid. Cut off at the half-width sample by sample, it drew
  the grid's staircase as 0.25 m teeth on any river not along a grid axis. The buried corners
  (`cascades(doc, buried)`) are for the mesh only; the dressing and the flow see the sheet
  where it stands over the ground. River ends inside the map taper their depth
  from zero over a few meters (a spring, a sink), and (P4-4) their width to a rounded head
  (`WaterCarve.head_width`: a quarter ellipse over the longer of the depth taper and 2.2
  half-widths, with at least a 14 cm film of water toward the tip, `RiverProfile._end_depth`), so the
  water closes round the end instead of stopping in a straight shallow line across the
  channel.
- **Falls:** a step `WaterFalls.fall_flags()` marks (the upper reach 0.75 m or more over the
  lower) is carved as a waterfall, not a riffle (the profile's fall entries): the fall
  profile, the sill through the lip, the plunge pool and the gorge walls are in
  [waterfalls.md](waterfalls.md) (Authoring).
- **Erase** (P4-4, `WaterEdit.touch_rivers`, `erased_bodies`): a river whose water the
  eraser touches (its course within the eraser's radius plus the half-width) goes whole: every
  reach of its stroke (`river_chain`: the reaches joined end to end). A reach is never cut
  mid-channel, which left two ends draining into a dry channel (P4-3), and one reach is never
  erased alone: tried first, the reach above then spilled over its crest into the dry riffle
  as a jagged run-out sheet (render `rocky_badlands_summer_s1_k_erased`, first pass). To
  shorten a river, erase it and draw it again. A stream that flows into an erased river (an
  end in its water, `_touch_tributaries`) goes with it: kept, it spilled from its junction
  into the dry channel as a jagged run-out sheet (same render, second pass). A pond loses the mask samples under the eraser (`stamp` reports which
  ponds shrank), is dropped when it has none, and otherwise settles to the lowest ground on
  its new rim (`pond_rim_level`, never higher than before), so its water never stands against
  the erased, still-carved part of its basin. The ground stays carved: Sculpt's Smooth is the
  way to fill a dry channel (the Water pane's hint and the F1 help say so). An end left free
  over a carve lower than its level runs out as before (`_run_out`: the surface falls down
  the channel at `RUN_OUT_SLOPE` 1.2 and trickles on as a 6 cm film for 1.5 m).
- **Ponds:** a pond stroke marks mask samples of no other pond with the pond's id; at the
  end its level is the lowest rim ground less the freeboard (P4-1), the basin carve takes
  the signed distance to the painted area (`DistanceField`, an exact Euclidean transform)
  box-smoothed over 0.5 m twice (the shoreline follows the outline, not the samples'
  staircase), deepens toward the middle by up to 25 % of the depth, and never lowers ground
  outside the painted area below the level (water there would not be the pond's). Its banks
  yield to existing rivers (card painter-river-profile, `WaterCarve._yield_to_rivers`, seam
  class C7): every body keeps the level its plan gave it and is wet only where the ground under
  that level lies in its area, so a river's water is only as real as the ground that holds it,
  while a pond's banks outside its mask are only ground eased back from its basin. Outside the
  pond's mask its goal stays at least a river's own cross-section (the profile's bed and banks)
  and its crown (the level plus `BANK_HOLD_M` over the river's whole area, `RIVER_BANK_M` past
  the half-width, then falling at the pond's bank slope but never over a rock slope,
  `FALL_BANK_SLOPE`, off the pond's waterline, so the pond keeps a shore everywhere but right
  under the river's area: falling at the pond's slope alone the ridge stood 3 m over the water
  along 15 m of the shore, cut straight like a dam), for every stroke with no end on the
  pond's mask (one that feeds or leaves the pond yields to it instead). Inside the mask the pond
  digs as painted. Before, a deep pond painted 1.5 m from the head of an ankle stream on a tier
  cut the stream's bed and banks up to 3.5 m deep (its 31 degree bank reached 6 m into the
  plateau) and the stream above the lip was a 3-5 cm film nobody saw; now its upper reach
  holds 8 of 9 stations (the ninth the rounded head's dry tip) and its head stands on a narrow
  spur into the pond's shore (its waterline there steps with the 0.25 m grid on the steep rock).
  A pond painted under a river's middle, or a sculpt dig, still leaves
  perched water for the mesh's perched rule. P4-4: the
  shore is a beach (`WaterCarve.pond_section`): the ground runs at `BEACH_SLOPE` (0.12) for
  a meter above the waterline and 0.6 m below it, then the class's shore slope through a
  rounded brink (`smooth_min` over 0.12 m). P4-3's shore met the water at a 15 cm cut bank
  (the freeboard) and read, on badlands sand, as a crisp elliptical edge standing on the
  ground; a steeper underwater drop after the beach was tried and dropped, because the water
  shader's depth-slope foam draws a slope facing away from the camera as a white line across
  the water. With it the water shader fades the surface in over the first 4 cm of depth
  (`shore_fade_depth`), so the plane never ends in a crisp, slightly opaque edge (the vertex
  bob lifted it through the shore). A pond extended by a second stroke is carved again over
  its whole area as one basin (P4-5): its level is the new rim's, except that rim ground its
  own basin carved (within `BANK_REACH_M` of the old area) counts as at least the old level
  plus the freeboard, and it never rises (`WaterEditor.extended_pond_level`; read from that
  carved ground, every extension sank the pond by the freeboard); and under the water the
  top-of-bank easing fades out over `POND_UNDER_EASE_M` (1.2 m) from the waterline, so the
  old basin's shore is cut away rather than left as a ledge under the new water. Extending a
  pond downhill still lowers it to the new rim.
- **Wet dressing** (`WaterDressing`, a rule layer like cliff and scree, no paint slot,
  following the water wherever it is carved, painted or erased): per sample RGBA8 (`MapDocument
  .water_dressing`, a derived cache the document never saves; the ground shader's
  `water_weights`, bilinear, so the CPU reads exactly what the shader draws): R the bed weight
  (a smoothstep of the depth from 4 cm above the waterline to 10 cm under it, the edge moved
  by noise; 1 on a cascade's riffle); G the shore weight (a core band along the waterline,
  gone by 0.8 m, and noise-driven drifts reaching 2.4 m, both fading with the height over
  the water between 0.3 and 0.8 m, so a high cut bank keeps its ground); B the depth in cm
  (for the plants and a path's ford); A the wet line (1 under the water, falling to 0 over 0.8 m above it and
  with height), which the shader darkens (35 %) and glosses whatever the surface. Distances
  and the level of the nearest water come from `DistanceField` over the water's bounding box
  grown by the shore band. The shader and `TerrainRules.compose_water` (the CPU twin,
  `test_terrain_rules.gd` checks the lines) compose after the cliff: the bed takes its share of
  everything but painted rock, painted ground and built surfaces included as the water
  deepens (`PAINT_WATER_YIELD` 1 times a smoothstep of the depth, B, from `PAINT_FORD_START_M`
  0.05 to `PAINT_FORD_END_M` 0.35: a path runs on into the shallows like a ford and the bed
  shows under it further out; P4-3 yielded at the bed's own edge, a few centimeters above the
  waterline, and on a badlands gravel bank the path read as stopping short of the water),
  then the shore takes its share of the kept ground (paint on a bank stays paint). Each
  ground component hands the bed and shore shares to its dominant biome's
  `water_bed_surface` / `shore_surface` (`GroundLayerTable` `bed_of` / `shore_of`, slots only
  on a map with water; `PaletteLibrary` defaults per biome, contract section 9). A fall's
  face samples are channel samples here too (bed weight 1, wet line 1; the cliff rule still
  wins on the face itself: [waterfalls.md](waterfalls.md)).
- **Plants** (`ScatterGround.wet_factor`, the plan's `ground_role` carrying water bits from
  `ScatterGround.plan_role`): nothing roots in the water (the bed weight clears everything,
  rocks included), except emergent species (reeds, rushes: `habit.water` "emergent"), which
  stand in water up to 0.2-0.4 m and gather at the waterline; on the shore, bank species
  (willow, poplar, ferns: `habit.water` "bank") gather (x 1 + 1.5 shore, density capped at 1), trees
  keep off the waterline, shrubs keep 30 %, tall cover (the grass clumps of
  `GRASS_TALL_COVER_M` among it, as before the grass rework) thins to short cover, flowers thin
  by half, cacti (`habit.water` "arid") keep out of the whole band, and short grass, ground cover
  and rocks stay. The habit is the rule's own `habit` field when the palette carries one (a
  content-library rule gets it from its role, [library.md](library.md)); treecube's palette and
  plantgen's package carry none, so `ScatterGround.habit_of` falls back to the legacy key lists
  (`LegacyHabit`: `EMERGENT_KEYS`, `BANK_KEYS`, `CHARRED_KEYS`, kind `cactus`), which give the
  same plans (`test_legacy_habit.gd`). P4-4: a bank
  species' boost above 1 on the shore reaches the generator (`ScatterGround.species_density`
  leaves it uncapped for `EDGE_BANK`), which lets a clumped one (the forest's ferns) grow along
  the water beyond its clumps (`ScatterGenerator._evaluate`: the clump keep becomes at least
  the excess); forest biomes' shore surface is moss (`PaletteLibrary.WATER_SURFACE_DEFAULTS`:
  temperate forest, birch woodland, boreal taiga), since bare mud under a canopy read as a
  scar.
- **Rocks** (`WaterCarve.keeps_rock`): a rock breaking the surface stays (the water's edge
  foam wraps it, which reads well); one whose top is under the surface goes, and so does one
  wider than half the channel (it would dam it); one out of the water stays (rocks survive
  terrain changes). Generated rocks the carve's regeneration would remove are kept as props
  as after a sculpt stroke (`RockKeeper.start(..., dressing_before, keep)`, the rule deciding
  which), and placed rock props in the area are re-bedded by the snap and then dropped by the
  same rule (`WaterWetRocks.drop`); undo brings them all back.
- **The Water tool** (`WaterBrush`, its `BrushMode`: River and Pond tiles, the depth
  tiles, the ribbon preview and Ctrl erase) is documented in `UI_SYSTEMS.md` (authoring
  drawer, Water; "Brushes and gestures").

## Past the map edge

Phase 6, P6-1 (user, 2026-10-05: a river constrained to the play area looks unnatural). A
river that reaches the map edge carries on into the ground skirt as scenery: a channel carved
into the skirt along its continued course with the real water flowing in it, both dissolving
into the backdrop with the skirt. Decoration only, like the skirt: no collision, no grid, no
tokens past the edge. The probe that chose the rendering is P6-0
(`user://render_jobs/p6_probe/VERDICT.md`, `tools/render_jobs/probes/skirt.gd`).

- **Exits** (`RiverExits.exits`): a river body's end within `WaterCarve.EDGE_MARGIN_M` (1 m)
  of the edge (the end the carve already leaves open and untapered), not shared with another
  river's end (the next reach of one stroke). Both ends count: an upstream end at the edge
  comes from somewhere too. Landform recipes' rivers, which end at the edge, get them with no
  change. A drawn line ends where the pointer was let go (`WaterBrush.with_tip`, P6-3): the
  decimation recorded a point only 0.6 m from the last, so the release point was usually
  dropped, and a stroke released 0.36 m inside the edge ended over 1 m inside it with no exit.
  An end at the edge is carved with the river's own cross-section straight on to the edge
  (`WaterCarve.river_goals`): the round cap past the end left the bed on the edge up to 0.1 m
  shallower than the river's.
- **The course past the edge:** the author's when drawn, else derived. The Water tool keeps a
  river stroke going past the edge (`WaterBrush.hit_past_edge`: where the ray finds no ground,
  the pointer meets the height of the last point the line recorded), and
  `WaterEditor.carve_river` splits the line at the map rectangle (`RiverExits.split_line`):
  the part on the map is planned and carved as before, and the points past it (cut at the
  skirt's width and resampled to at most 16) go on the reach whose end met the edge
  (`RiverExits.attach`, by position, whichever way `plan_river` oriented the water), as
  `WaterBody.beyond` (after its last point) or `beyond_up` (before its first), saved in
  `splines.json` (`MapWaterIO`; optional, older builds ignore them). An end with none gets a
  derived continuation (`RiverExits.continuation`): 36 m along the heading of the river's
  smoothed course at its end (turned out of the map to at least 0.45 of the edge's normal
  when it met the edge at a glancing angle) with one smooth bend of 0.4 to 0.7 rad over its
  first half and a gentler one back the other way (0.45 to 0.8 of the first) over its second,
  a meander like a hand-drawn river's (a single bend read as a straight canal on the Valley;
  at 0.2 rad, P6-1's least bend, a seed near it swung the course under 2 m off its heading
  and the Valley's upper-left exit read straight between its walls; now every course swings
  more than 3 m),
  their sides and sizes from the map seed and the body id. Every course, drawn or derived, is then
  carried on along its last heading until it is 43.7 m past the map, where the skirt has
  faded however far its noise stretches the fade (`carried_on`): a drawn course that stopped
  short ended in the open while the skirt still showed. Derived, never saved.
- **The channel** (`RiverExitMesh`): the skirt's 8 rings are too coarse to carry a channel that
  bends, so the skirt columns whose radial lines pass within the channel's footprint (padded
  three columns) are cut out of the skirt (`skip_columns`) and redrawn as a patch with a ring
  every 0.25 m out to 24 m (the sample step, so the cells are square), every 0.5 m to 32 m and
  every meter beyond, out to the course's reach, the skirt's own 8 rings included. Coarser
  rings past 8 m (the first build) drew the waterline as sawtooth teeth with a pale band along
  the banks: the banks shaded smooth (smooth normals) but the water's depth-read shoreline
  traced the long triangles' true contour. That keeps the
  skirt's cost what it was everywhere else (more rings everywhere would multiply the vertices
  of the whole ring for a few meters of river). The patch's outer columns carry no channel and
  their extra vertices lie on the skirt's own edges, so there is no crack. Ring 0 is the map's
  boundary vertices (with the map's normals), so the channel meets the carve at the edge with
  no step. Past it the ground is the river's own cross-section on the edge (the map's boundary
  heights at each offset across the course, `RiverExitMesh.edge_point`; bed and banks, out to
  the half-width plus 3.5 m), carried along the course by the offset across it, lowered with
  the skirt where the skirt falls back to the map floor, eased back to the skirt over its outer
  1.2 m and as the skirt's fade falls from 0.1 to 0.02 (`RiverExits.skirt_alpha`, the shader's
  CPU twin; late, so the river keeps its width into the haze, and settled before the fade
  ends), never above the skirt. P6-1 read the section 0.3 m inside the edge, up to 0.12 m
  deeper than the edge itself: the waterline stepped at the seam (the Valley's right exit, far
  bank) and the ankle stream read deeper and greener past the edge. Beside the mouth the skirt itself eases from the
  carve's height at the edge to the bank's over 2 m (`_unghosted`): a skirt column starting in
  the channel would otherwise roll back up from the bed straight out from the edge, a ghost
  trench beside a river that leaves at an angle. Quads split along the diagonal whose ends
  are closer in height, so the banks follow the channel instead of zigzagging across the
  grid (they drew 0.5 m teeth along the waterline before). Its UV2 carries the wet dressing by height over
  the water (bed from 4 cm above to 10 cm under it, shore up to 0.8 m), routed to the base's
  bed and shore surfaces; within 2 m of the edge the skirt reads the map's own dressing
  texture instead, so the two meet without a seam.
- **The water** (the ribbon): a strip along the course at the reach's level (lowered with the
  skirt like the channel), 0.6 m wider than the waterline either side so the banks cross it in
  the depth texture and the water shader's own shoreline fade and foam draw its edge. Its first
  row lies on the edge, across the course as the channel's section is, at the river's level
  exactly: the in-map mesh's last row there is flat at the level (`_run_out`), so the two meet
  bit for bit. It runs on until a row whose every vertex has a fade of 0 (the fade's noise is
  not monotonic along the course). It draws with the shared water material and fades by the
  skirt's own law (`water.gdshader` `water_skirt_fade`, the same function and seed as the
  skirt, `shaders/skirt_fade.gdshaderinc`): lit water times the fade plus the backdrop times
  the rest, its color set so that Godot's fog over it gives the skirt's fog times the fade
  (writing FOG would take fog off every water surface); `SkirtBackdrop` keeps the backdrop and
  fog uniforms on the water material too. P6-1 faded its alpha by the share of lit ground left
  in the skirt's blend instead (`skirt_lit_share`, kept in the include): the river's own dark
  color then outlasted the pale faded ground, and the waist river's tail read as a darker
  stub ending in a point at full zoom-out (P6-3, captured with the ribbon and the channel
  hidden in turn: the water, not the channel). The skirt under it is lit ground
  times the fade plus the backdrop, so the refracted bed went darker, grayer and streaky as
  the skirt faded: the water now takes the backdrop back out of what it refracts and refracts
  less as the fade falls, so it keeps the in-map river's color and luminosity and dissolves
  by its own alpha alone. Under a low sun the water past the edge glittered white beside an
  in-map river in shade: the cause was the reflection probe, which covered the map plus 10 %,
  so the water past it reflected the open sky's radiance; on an authored map the probe now
  reaches over the skirt (`LevelEnvironmentManager.compute_probe_box`). Shadows were not it:
  the skirt receives them like the map, and making it cast them changed nothing. The in-map water of an end at the
  edge stays at its level out to the edge (`WaterMeshBuilder._run_out`) instead of falling
  away as a run-out sheet, which drew a step against the ribbon. Its flow UVs are the flow map's texels
  just inside the edge at the mouth (the border texels repeat the flow inside them), across the channel by
  the offset, so the edge's flow carries on; in a bend the ripples keep the edge's direction.
- **Ponds and lakes** (P6-4, `PondExits`): a pond painted against the edge was cut off there,
  the look rivers had. An exit is a run of at least two boundary samples on one side of the
  map that are in a pond's mask and wet (under its level): the wet span on the edge. Its basin
  continues as a lobe, derived, never saved. Across, it starts as the edge's own waterline
  offsets either side of the span's middle (the cross-section read on the edge as a river's
  is, `RiverExitMesh.section`); each side runs on along the shoreline's direction at the edge
  (the pond mask's run 2 m inside against its run on the edge, clamped to -0.6..0.8 per meter,
  followed for about 4 m and saturating at 40 % narrower or 60 % wider: a converging shore
  carried on straight met its other side in a point, which the narrow pond's first capture
  showed as a teardrop) and then closes into a rounded end over its last 0.7 half-spans (the
  width times sqrt(1 - t^2) there; an ellipse over the whole length drew the narrow cove's end
  as a point). The length runs from the half-span toward the skirt's fade
  (24 m) by (half-span / 8 m) squared times a seeded factor of 0.5 to 1.5 (map seed, pond id,
  side, run): a narrow touch makes a small cove, a wide one a long bay, and when the share
  reaches 1 an open lake running on past the fade (43.7 m plus the half-span). The first rule,
  1 to 2.5 half-spans, ended the look map's 15 m-wide lake as a 10.7 m cove that never reached
  the haze. The shore
  wobbles by up to 15 % with the seeded value noise (TerrainRules.value_noise) every 7 m, none
  on the edge. Each side stays in its own side's sector of the skirt (the diagonal from the
  corner), so a pond across a corner gets two lobes that meet at the diagonal. In the lobe the
  ground is the edge's cross-section scaled to the lobe's width there, its depth under the
  level shallowing toward the end (times sqrt(1 - (s / length)^2)); past the shore, the edge's banks by the
  distance to the shore (the half-width table searched within the bank's reach), eased to the
  skirt over the outer 1.2 m; lowered with the skirt and eased out with its fade as a river's
  channel is, never above the skirt. It draws in the rivers' patch (the windows, rings, wet
  dressing and normals are theirs; a window may hold a pond and a river). The water is a grid
  over the lobe at the pond's level (lowered with the skirt), its rows every 0.5 m across the
  lobe's width plus the ribbon's 0.6 m margin, a vertex about every meter across (9 to 65), the
  first row on the edge at the level exactly (the in-map pond's water is flat at its level out
  to the boundary samples, so the two meet bit for bit), the last the first past which the
  fade is 0 everywhere or past the lobe's end; it is part of the ribbon surface, with the same
  material, fade and fog. **A pond and a river leaving together:** the river's water is cut
  back where the pond's covers it (`PondExits.clip`: each ribbon triangle clipped against the
  pond water's outline, heights and flow UVs interpolated), so no two water surfaces overlap.
  **Cache:** a pond's water is a piece keyed on the lobe (its id and level through the span,
  the mouth, the cross-section, the half-width tables) and the fade; the window key adds the
  lobe's wet span, length and tables to the boundary heights it already hashes; a river's
  water adds the outlines of the ponds that cut it. An edit away rebuilds nothing.
- **Where it is built:** with the skirt, on AuthoredLoadPrep's worker at load
  (`RiverExitMesh.skirt_parts`) and on AuthoredWater's refresh worker after any water edit,
  which hands the skirt to `AuthoredTerrain.apply_river_exits()` (a rebuild of the skirt mesh
  keeping its material; nothing when no exit was or is there; `RiverExitMesh.has_exits` counts
  a pond on the edge). The worker builds the skirt whenever exits are there now or were before
  the edit: the plain skirt that replaces the last exits (a river erased whole) used to be
  built in the swap, 60-90 ms of main thread on a 200 ft map (live edits probe, 2026-10-09);
  now the swap's "exits" part is 1.5 ms there. The skirt's vertex mirror for
  in-place edge updates comes with the parts (`TerrainMeshBuilder.skirt_mirror_of`, read off
  the built arrays on the worker): made from the document on the first edge edit after every
  rebuild, it cost a stroke carved to the edge 34 ms of its ground step (P6-3). **The cache**
  (P6-3): each window's patch and each mouth's ribbon is a piece keyed on what it reads (the
  near mouths' course, section, level and bank, the boundary heights around the window's
  columns, the ring distances in whole micrometers, the fade), and AuthoredWater lends the
  skirt's current exits to its refresh worker, so a water edit rebuilds only the pieces it
  touched (`RiverExitMesh.build`, `p6_perf.gd cache_check`). A sculpt on the edge updates the
  skirt in place during the stroke; its stroke-end water refresh (`WaterEditor.refresh`)
  rebuilds the touched exit alone. During the stroke the patch follows too (2026-10-05, the
  edge follow-up; before, its columns kept the stroke's start heights and a raise beside a
  mouth opened a hole onto the backdrop between it and the in-place skirt):
  `AuthoredTerrain.refresh_skirt` moves the patch's columns over the same boundary samples
  (`SkirtExits.update_channel_in_place`, `RiverExitMesh.move_column`, a CPU copy of the
  patch's positions and normals made on the first edge edit after each rebuild): ring 0 to
  the map's boundary vertex, an outer column back onto the skirt's own edges exactly, an
  inner column's rings by the skirt's change at their distance where they are skirt, a carved
  vertex keeping its depth (never above the new skirt; shifted straight out with its column,
  the carve raised a ridge across the channel that hid the water). Within 1 m of the edge the
  moved patch is within 0.1 m of a rebuild for a 0.6 m raise by a mouth; further out, where the
  rebuild carries the new bank along the course, up to 0.35 m until the stroke ends. 1.8 ms
  for 18 touched columns (headless). Probe: `jobs/pol_edge_sculpt.json` (a Raise held on the
  bank beside `_p6_perf_exits`'s mouth, captured mid-stroke and after).
- **The skirt is opaque** (`authored_ground.gdshaderinc` SKIRT): the probe found any
  transparent skirt out of the depth and screen textures, so water over it read the backdrop.
  The rule is general: water reads its bed from the depth and screen textures, which hold only
  opaque surfaces, so anything water lies over must be opaque. The fade is in color; the backdrop and the fog are matched to the environment by
  `SkirtBackdrop` (ARCHITECTURE.md "Ground skirt").

## Verification

- **Unit tests** (`tests/unit/`): `test_water_model.gd` and `test_map_document_water.gd`
  (the bodies and the document entries), `test_water_flow_baker.gd` (bakes decoded through a
  mirror of `water_flow()`), `test_authored_water.gd` and `test_water_zone.gd` (the surface,
  zones, water as ground), `test_glb_utils_water.gd` (the shared material and the forwarded
  settings), `test_water_carve.gd` and `test_water_scatter.gd` (the carve, the dressing, the
  plants and rocks), `test_water_tool.gd` (the worker result identical to the synchronous one,
  undo exact), `test_terrain_rules.gd` (`compose_water` against the shader's lines), shared
  ground builders in `water_fixtures.gd`.
- **Render jobs** (`tools/render_jobs/jobs/`): `water_look.json` (probe `probes/water.gd`:
  `carve`, `pond`, `erase`, `check`, `profile`), `water_tool.json`, and the phase 4 judgment
  set `phase4_judgment_set.json`; past the map edge (phase 6) `p6_probe.json` (P6-0, probe
  `probes/skirt.gd`: water over the skirt, the skirt's blend modes) and `p6_look.json` (P6-1,
  probe `probes/p6.gd`: every exit at home, zoom 20 and zoom 8, fog and sky backdrops, the
  patch, ribbon and skirt hidden in turn); captures and verdicts are indexed in
  [../MAP_AUTHORING.md](../MAP_AUTHORING.md) "Verification status".
- **Performance** ([../PERFORMANCE.md](../PERFORMANCE.md)): "Water flow map (2026-09-23)",
  "Authored water surface (2026-09-27, P4-2)", "Water tool: carve on a worker (2026-09-27,
  P4-4)", "In-game authoring phase 4 (water): pinned performance pass (2026-09-27)" and "Phase
  6 (rivers past the map edge): pinned performance pass (2026-10-05)" (jobs `p6_perf_build`,
  `p6_perf_play` and `p6_perf_band`, probe `probes/p6_perf.gd`: the opaque skirt against the
  transparent one, the exits' draw, the load and the refresh). The numbers quoted above from
  render jobs are indicative; the pinned passes are the reference.

### The water corpus (run it before a water change merges)

The Painted water broke in a new way in each new place the owner looked (a sideways foam curl, a
white outline round trees, cut foam at pond mouths), so there is a fixed set of places to look
at instead (card painter-water-robust, 2026-11-20). `tests/unit/water_corpus_cases.gd` holds it
as data: five maps (two flat ones of 320 ft, a tilted, a terraced, a wood) with 48 layouts, the situations an
author draws and the ones that broke: straight and meandering streams, tight bends, a hairpin, a
Y join, a split, crossings and a self-crossing, a loop, streams into, out of and through a
pond, two inflows, a stream ending short, a pond dug over a stream, falls into a pool and into
a pond over 1.0, 1.6 and 2.5 m cliffs, stacked falls, water along a cliff's foot, a stroke
drawn uphill, the narrowest and the widest stroke, a very short and a 90 m stroke, a river past
the map edge, the same pond with its streams at the origin and 54 m from it, and tokens in
water (the wood map has no trees yet: a headless-built map has no scatter rows, so water under
trees is not covered). It is built with no pointer, no frame and no worker (the Water tool's own
steps at a fixed 5 cm sampling), so two builds are the same document (`digest()`); the render
driver's `stroke` op is not used, because it moves the pointer by frame time and the stored
line then differs run to run.

- **In the gate:** `test_water_corpus.gd` builds every map and reads its `WaterField`: no NaN,
  the lateral coordinate inside the channel, and ratchets on the discontinuities the corpus
  holds today (the flow and lateral coordinates jumping inside one stroke, deep water beside
  dry ground). A change that adds one fails; lower the numbers when a change removes some.
- **Frames:** build the levels (headless, about 50 s: `probes/water_corpus.gd` `build` at the
  title screen), render them (a window, the lane, about 5 minutes for 48 layouts), score them
  (headless, about 3 minutes):

  ```
  godot --headless --path D:/dev/tabletop/tt-sim --script res://tools/render_jobs/water_corpus_detect.gd -- <the render's output folder>
  ```

  The build and render jobs are not under `jobs/` yet: the card's own (`build.json`, `look.json`,
  written before the flat map was split in two, so they lack `flat2`) are kept beside its
  evidence, `D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final102_water_robust/jobs/`.
  Detector state (2026-11-20): `ticks` (count at joined mouths 11, 7, 5 against 0 on a pond alone)
  and `holes` separate bad from good on the first render; `ring_gaps` also fires on a closed ring
  at another clock phase; `tone_seams` fires on almost every stroke's end caps and is not a usable
  guardrail yet; `xflow_white` missed its planted bar in both selftests (so `--selftest` reports
  FAILED today, and a 0 there proves nothing); `occ_white`, `slivers`, `pale` and `flat` have not
  met a real bad frame.

  Each layout is captured from above and at 45 degrees with the water's clock pinned, with the
  water hidden (the dry frame: what differs is drawn water), and with the field projected
  through the camera (`probes/water_corpus.gd` `aux`: where the model holds water, its flow
  direction on screen, the shore distance, pond or river). `water_corpus_detect.gd` scores
  every view (`scores.tsv`), lists what it flagged (`flags.md`) and tiles numbered contact
  sheets with the flagged places boxed (`sheet_<n>.png`, `sheets.md`): white ticks where a
  stream meets a pond, gaps in a pond's foam ring, white marks and tone steps lying across a
  river's flow, white along an occluder's silhouette, holes where the field holds water,
  detached slivers, pale or mark-less bodies. `--selftest <view>` plants each defect in a good
  view and checks it is found. The detectors cover many layouts cheaply; the verdict is still
  the sheets, read by a person. Compare a change's `scores.tsv` and sheets with main's.
  The mouth marks (`ticks`) came from rules laid over the lap (a cut on a per-sample enum, then a
  fade by the distance to a mouth line). The lap is now a function of the field's shore distance
  alone, which is to the waterline of all the water together and so opens at a mouth by itself
  (card painter-water-shoreline, `water_field.md` "Marks and the one shoreline").

## Painted look

Under the Painted look the shared water material draws with `painter/shaders/painter_water.gdshader`
(a depth-banded wash, a stroke lattice, a shore lap ribbon in a fall's zone, token arcs, winter ice
on still water) instead of `shaders/water.gdshader`; `PainterWater` swaps the shader and puts
Classic's back. Everything above (the surface, the flow map, the disturbance points, the skirt, the
Motion keys) keeps its names and its meaning: the painted shader declares the same uniforms, and the
shared material keeps its parameters across the swap. Classic's shader is unchanged. Details and cost:
[painter.md](painter.md) "Water".

**The painted body** (card water-painted-body, 2026-11-29; owner, board item 51: "Round 3 is better:
use it"). Still water on the field reads as a painted body sitting in the ground, not a sheet with a
white frosted rim: outside a fall's zone there is no lap ribbon (white only where energy breaks or a
wrap fires). On wide water (half-width over about 1.6 m, from one inward tap of the shore distance)
the sand meets the water on a crisp waterline (`BODY_EDGE_M`), then one flat light turquoise shallow
band (`BODY_RIM_M` 0.1 m plus up to 0.3 m of noise, alpha `BODY_RIM_ALPHA`), then one step into the
mid and deep blue body. Narrow streams and fords keep their depth bands, the bed (`p_bed`) under a
light glaze at the waterline. The ground's wet band beside the water is a warm umber
([painter.md](painter.md) "The wet band"). `DBG_BODY` (a compile-time define) shows what the body
reads. A far-bank reflection band was tried (the bank's height from the depth buffer, its color from
the screen) and dropped: it showed on no shore of the test maps and cost a screen copy.

**The outer dabs** (card painter-water-lap-2, 2026-11-21). Beyond the lap ribbon, on a gently
sloped shore only (`dash_gate`: whole under a slope of 0.25, gone by 0.7), the painted shader
puts a few slender pale strokes that lie along the shoreline: each widest in its middle and
tapering to a point at both ends, uneven in length and spacing, most of the shore between them
empty. A value noise is the stroke's half-width, not a cut: `DAB_HALF_M` (0.05 m) times how far
the noise stands over `DAB_THR` (0.65), across the line `DAB_OUT` (1.75) lap widths from the
waterline, measured in the smoothed shore distance without the lap's wobble (with it a slender
stroke is a squiggle). The noise's lattice is turned 35 degrees off the world axes, has
`DAB_FREQ` (1.6) cells a meter, and is re-drawn place by place on the dashes' 0.4 Hz ("The
shore's white in motion" below). A stroke stands only beside a thin stretch of the lap (the
lap's own reach noise under 0.6, gone by 0.85): beside a thick stretch it read as a doubled rim
line. What it
replaces is the cause of the "square white blocks" on pond banks: a band 0.4 m wide cut along
the shore by a thresholded noise on the world's axes (`water_field.md` "What the sample grid
shows through" has the capture that settled it). Inside a fall's zone (`fz`) the old band still
draws, by the zone's share, so the approved falls keep their foot. The switches `ABL_NODASH`
and `ABL_NORIBBON` (render-job probe `water_field.gd` `defs`) zero the dabs or the lap alone.

**The shore's white in motion** (card painter-water-shore, 2026-11-21, look-pending). The lap's
reach (`bite_n`), the dabs (and a fall zone's band) and the wrap's break are held drawings: each
keeps a shape for a while and then takes another. They read one noise, `wn_live(q, salt, u)`: a
value noise whose lattice corners each hold a value for one unit of `u` (the clock times the
term's rate: 0.5, 0.4 and 0.6 Hz) and ease to their next over the last `LIVE_FADE` (0.35) of
it, every corner at a phase of its own taken from its hash. So each 0.4 m of shore changes in
its own time, softly, and no frame re-draws a shoreline. A corner's values are a triangle wave
of an irrational walk from that same hash (its own start and stride, `LIVE_STRIDE` 0.15 to
0.23 a step): uniform and independent from corner to corner, so a single frame is the value
noise it replaces, a step is at most 0.46 of the range, and the value a corner eases to costs
no second hash: four hashes a call as before, no texture fetch. Each place swells and thins on
a rhythm and phase of its own. The corner hash is an integer hash, on purpose: the four cells
round a lattice corner compute its hash in separate inlined copies, and the float `p_hash`
differs between copies in its last bits (about 5e-4). A noise that uses the hash as its value
never shows that; a phase, a start and a stride taken from it multiply it, and the card's first
builds drew straight steps along the lattice's rows on f3_t (up to 12 levels with the stride
from the float hash, growing with the clock; 2 levels with a constant stride). Integer
arithmetic is the same in every copy.
What stood there was `wn_xz(q, seed + floor(clock * rate))`: a new seed for the whole map on a
clock step. Measured with the switches below, clock 9.99 against 10.0 at 1920x1080: the bite's
step alone changed 1.6 % of pond_z8's pixels and 2.9 % of f1_o's by up to 89 levels (every bank
at once, every 2 s), the dabs' 0.3 and 0.4 % by up to 126 (every 2.5 s). A cross-fade of two
seeds was not available in one call: `wn_xz` hashes its seed, so a fractional seed is a fresh
noise every frame.
The stepped terms, for the next card that hunts a pop: global steps are the two copies of the
flat's blobs (`flow_blobs_t`, each re-seeded every `CARRY_PERIOD_S` under the other copy: 0
pixels in both views) and the fall's blobs (2.4 s, the same hand-over). The mist's sway in
`painter_waterfall.gdshader` stepped for every puff at once on `floor(p_clock * 2)`; since card
painter-water-edges it steps with the puff's own rise (below). Per place already: the stroke
lattice's cycle (per cell), a token's rings, a mist puff's rise. The switches `FRZ_BITE`, `FRZ_DAB`, `FRZ_WRAP`, `FRZ_BLOB` and `FRZ_STROKE` hold
one term's clock at `FRZ_CLOCK` (9.99), so a pair of captures across clock 10.0 shows the
terms left running alone; all five frozen at 9.99 is 0 pixels from the shipped frame.

**The brink's mist starts by the foot's weight** (card painter-water-shore). Seen straight down
on the stepped stream (st_t) a straight pale line lay on a sample row just above a fall's lip,
at the end of the gap the foot-seam pass clears. The field was not at fault: the foot's weight
in the texture ramps over the cell (bilinear). The brink's wide soft edge (`edge_w`, the term
`1 - smoothstep(-2, -1, fd)`) read the foot coordinate alone, which is whole from the first
fragment that fetches it (`v_f1.z > 0.02`): the pale mist began on that line at full width
while the zone's weight was still 0. The term is now times `foot_near`, which is 1 wherever the
field holds a foot, so a fall draws as before (0 pixels at f1_o, f5_o and f3_t with the lap
off). Proof by switch: `ABL_NOWHITE` and, with the seam pass skipped, the raw coordinate
each remove the line, `ABL_BRINKLINE` puts it back.

**Straight marks, attributed by switch (cards painter-water-edges and painter-water-edges-2,
2026-11-21, look-pending).** Each white or pale term has a switch that zeroes it alone (the list
is at `FRZ_CLOCK` in the shader; new: `NORINGCOV`, `NOWAKE`, `NOPOOLFLOOR`, `NOFILMA`, `NOVEIL`,
`NOSMOOTH`, `NOSTEEP`). Five rules changed in the water shader and one in the fall's, and a switch
puts each of the water's back as it was (`ABL_WAKEBANDS ABL_RINGSEAM ABL_LAPNOTCH ABL_NOROOM
ABL_POOLRULED`). The second card finished and verified what the first built; where the two
differ, the bullets below are the second card's.

- *A token's wake* (`ABL_WAKEBANDS`). The pale vertical bands below a rock in a pond were not the
  rock's wrap: `ABL_NOWAKE` removed them and `ABL_NOEDGE`, `ABL_NORINGCOV` did not. They were the
  wake of the token standing upstream: a thresholded noise, `be_n2(across * 6.0, along * 1.4)`,
  pulsed on a phase hashed from `floor(across * 5.0)`. Making the phase smooth (the first card)
  left a pale bar with straight sides at clock 10.0; with the noise made isotropic (`along * 6.0`)
  the bar was gone, with only the threshold softened it stayed. So the cause was the 4:1 stretch:
  a noise cell 0.7 m long is longer than the wake, and a dash kept one width from end to end.
  The wake is now drawn, not cut from a noise: `WAKE_LANES` (3) lanes fanning from the token
  (`WAKE_FAN_NEAR` to `WAKE_FAN_FAR` of its region wide), in each a lens whose half-width is a
  parabola along the lane (a point at each end), drifting downstream over its life and fading in
  and out by its cover (`WAKE_RATE` lives a second, the lanes a third of a life apart, so two
  stand at any time). At clocks 9.99, 10.0, 11.7 and 13.3, below an Eevee in flowing water and
  beside a rock in a Venusaur's wake, it reads as two or three soft pale leaves that lean
  outwards; main draws rectangles there at every clock.
- *A token's ring arcs* (`ABL_RINGSEAM`), found while looking at the wake: the arcs' gap noise
  was read on `atan(to_point.y, to_point.x)`, which wraps on the token's -x axis, so every arc
  crossing that line ended square on it. The noise is now read round a circle (the direction
  times 1.7). Since card painter-water-rings the arcs of nearby tokens are drawn once, on the
  smooth minimum of their distances (`ABL_RINGSTACK` puts each token's own rings back; painter.md
  Water "Tokens"), and the gap noise reads the weighted mean direction, unnormalized, so it stays
  continuous through the saddle between two tokens.
- *The pool floor's rim* (`ABL_POOLRULED`). The mark the first card's item 2 meant: on a straight
  pond shore a pale-teal band of one width under the waterline, with a ruled lower edge, a block
  with square corners where a swell of the lap ended it, holding still. `ABL_NOPOOLFLOOR` moved
  the edge out into the pond and `ABL_NOFILMA` changed nothing: the edge is where the pool floor
  comes on, `smoothstep(0.04, 0.3, fa.z)`, a function of the shore distance alone that the wash
  then posterizes, so it is a contour of the shore distance (not a 0.25 m sample, not a clamp).
  The distance is now stretched by a slow noise fixed in the world (`POOL_RIM_FREQ` cells a
  meter, `POOL_RIM_LO` to `POOL_RIM_LO + POOL_RIM_VAR` times, read within `POOL_RIM_FAR_M` of the
  shore), so the pale shallows are lobes of uneven width. The stretch only shortens the rim: at
  0.55 times a bridge of pale teal crossed a pool a meter wide. A fall's zone keeps the plain
  distance. A blend of two washes by the ramp (a soft gradient, a second wash evaluation) was
  compared and not taken.
- *The lap's start* (`ABL_LAPNOTCH`). On a steep bank the lap's distance is broken by a noise of
  up to 0.25 m (`steep_n`), and the lap's start (`smoothstep(0.0, 0.03, d + 0.02)`) was cut on
  that broken distance: where the break pushed it under zero the lap stopped on a hard 3 cm edge
  and left a notch of bare thin water between the straight waterline and itself. `ABL_NOSTEEP`
  repainted 453 of the 504 pixels of one such notch on the corpus pond; no other switch touched
  it. The start now reads the distance before the break; a fall's zone keeps the old cut. Its own
  before and after on the corpus pond: with the switch two slits of bare bank-gray stand between
  the white waterline and the swell's white, without it the white runs through. An averaging of
  the steep share along the shore was tried first and removed: it did not touch the notch.
- *The rim follows the room* (`ABL_NOROOM`). The lap's full width (reach up to 0.27 m, a steep
  bank's soft edge 0.35 m and break 0.25 m, on a distance the smoothing lowers where the far bank
  is inside its taps) is more than the half-width of a pool a meter across, which drew white from
  bank to bank (`ABL_NORIBBON` removed all of it, `ABL_NOWHITE` none). `room` is the largest shore
  distance at the fragment, at the smoothing's four taps and at one more tap `ROOM_FAR_M` (0.9 m)
  towards the open water, fetched only by a fragment that draws some lap and has found less than
  `ROOM_FULL_M` (0.8 m); `room / ROOM_FULL_M` (at least `ROOM_MIN`) scales the reach, the soft edge
  and the break and takes the distance back to the exact one. An open shore finds its own
  distance plus 0.9 m and draws as before (0 pixels on the corpus pond). The side pool at trib_z8
  now shows blue along its whole length. One rule for all narrow water (owner's decision: a rim
  always leaves blue in the middle): a stream about 1.3 m across has its rim about a third
  narrower (f3_t). The rim never thins below a firm line: full white over the first `RIM_FLOOR_M`
  (0.035 m) from the waterline (less where the water is narrower than that leaves blue in), gone
  that far again beyond, and the steep bank's soft edge and break shrink with the square of the
  room share. Scaled alone, at `ROOM_MIN` the lap never reached full white (its soft edge began
  behind the waterline): a pale halo. The floor is MIXED in by the room share, never a `max`
  against a floor scaled towards zero: the lap's inner edge is negative on a steep bank, and such
  a floor cut it to zero the moment the rule engaged, a ruled line across a stream on the row
  where a fall's zone leaves 1.0 (seen at f3_t, 28 levels in one pixel row; fixed).
- *The mist's sway* steps on `floor((p_clock / MIST_CYCLE_S + COLOR.b) * MIST_STEPS)`, the count
  of the puff's own rise steps, in place of `floor(p_clock * 2.0)`. Counted at f1_o inside a mask
  of the mist alone (62808 px), mist pixels changing over 8/255 between frames 0.125 s apart: on
  the two frames that cross a half second main changes 7458 and 13059, the build 0 and 228. Both
  still change in bulk in the eighth after each half second (main 14837 and 12568, the build
  17021 and 20487): that is the puffs' own stepped rise, by design, and at 0.02 s steps it is two
  puffs stepping 0.08 s apart, not one shared step.

The gates, as measured on the second card's build (1920x1080, clock 10.0, pixels over 8/255
against main). Falls, the mist change off, inside a mask of the fall's own white (every pixel
`ABL_NOWHITE` changes, plus the curtain share of `DBG_DATA`: the curtain, the foot and the pool's
white): f1_o 0 of 502894, f5_o 0 of 187882, f3_t 0 of 64910; outside it 1795, 21030 and 21964, on
the banks beside the falls and the streams' rims. The other nine verdict views, looked at in a
mask: every differing region is a bank or a small pool's rim, or the mist at a fall. Cost, in-run
A/B against main, two runs: f1_o +0.009 and -0.005 ms, f1_o8 -0.015 and +0.004 ms, wide +0.002
and -0.001 ms. Evidence:
`D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final122_water_edges/round2/`.

**One frame, one velocity (card painter-water-frames, look-pending).** On the field surface every
pattern is in the world frame, and what moves is carried by one vector: the flow map's
(`WaterFlowBaker`: the inverse-distance mean of the strokes' tangents over all the water, not
renormalized, box-averaged over 0.75 m, so it is zero in a pond and where two flows cancel, which
is simply still water). The strokes and glints drift by it; the flat's white (riffles, ramps,
inflows) is two world copies of one noise cross-faded in time along it (`flow_blobs`), at
`FLOW_CARRY` times the flow (0.8 m/s at full speed, each copy for `CARRY_PERIOD_S` = 4 s), so the
white now follows a river's own speed and the level's flow strength. No term multiplies a direction by a map position and no coordinate
of one frame is blended with another's. Before, the white read the owning stroke's arc and lateral
coordinate, blended by the stroke's weight with a world projection on the flow direction: between
two strokes the texture holds the MEAN of two arcs, which drew the white as a thin squiggle at a
join and a tick at a crossing (t_y_join, t_cross), and the fallback depended on the distance from
the map origin. The rules that went: the coordinate blend, both world-projection fallbacks
(`dot(p, dir) - 0.5 y`, `dot(p, across_dir)`), the per-fragment fetch of the stroke frame on flat
white. The stroke's lie (`dir`, the wind blended into the flow direction) is used only relative to
a mark's own center and carries its own definedness (`dir_k`): where flow and wind cancel a stroke
shrinks to nothing instead of flipping across a contour. One exception stays, on purpose: **a
fall's zone** (card painter-water-frames-finish). The owner approved the falls as main draws them,
so inside the zone every term is main's, unchanged, the old frame included (the stroke's arc and
lateral coordinate blended by the stroke's weight with the world projection, the foot's bend on
the world fallback, the white traveling along the arc at `FLOW_C`). The zone weight `fz` is 1 on
a face (the steep share) and, in the foot coordinate, from `FALL_UP_M` = 6 above the foot (the face
and the brink) to `FALL_DOWN_M` = 1.5 below it (the veil's reach), and fades to 0 over
`FALL_FADE_M` = 1 either side; it cross-fades the two blob PATTERNS (the fall's and the world's),
never a coordinate, and switches the stroke-length rule (`dir_k`) off. Checked by pixel diff with
the clocks matched (native 1920x1080, main's shader text against the branch's in one run): f1_o,
f1_o8, f1_t, f3_t and f5_o are identical over the whole frame at two clocks (0 pixels differ), and
st_o is identical over its fall, foot and upper pool. Inside a fall's foot range but outside its
zone (the plunge pool past the veil, the reach above a brink) the flat keeps `POOL_WHITE_K` = 0.55
of its white: at full strength the world pattern stood below the stepped stream's second lip as
one fixed bold slab, cut straight by the edge of the upper water's mesh. The field's `flow_u` and
`lateral` are therefore read only inside a fall's zone; their jumps at joins and self-crossings
(`junction_seams`) are still in the data but nothing on flat water reads them. Compared and
rejected: cross-fading per-stroke patterns (needs each sample's own frame as new field data and
2 to 4 pattern evaluations in every band; with today's data the squiggle stays), and a world
pattern that is not carried at all (no seam either, but a stream's white would not travel).
Still open: a stroke reads the flow direction per fragment, so where the flow turns inside one
stroke (a plunge pool below a step, a join) the stroke bends into a hook or shears along an edge.
Reading the flow once at the stroke's own center makes it rigid and removes that, but costs one
flow map fetch per stroke cell: +0.04 ms at the fall view f1_o in the in-run A/B, over the card's
+0.03 ms, and the code path cost about as much switched off, so it was taken out again (captures
`a_*_rigid`, `strip_*_nwrigid` in the evidence). The finish card tried a cheaper rule (a stroke
shortens by the turn of the direction across its own length, read from the direction's screen
derivatives: +0.004 / -0.017 / +0.002 ms at f1_o8 / f1_o / wide): it removed the hooked light arc
below the stepped stream's lip but cut a straight stroke flat across where the derivative steps,
and it cannot act inside a fall's zone, where the dark wedge below st_o's foot is. Not taken: the
strokes are main's. Also open: the flat's white does not visibly travel where its energy patch is
smaller than a blob (0.9 m), as at the t_y_join join and below the st_o lip: the white stands in
the patch and changes shape over seconds (finish evidence `c_travel_strip.png`); and one hard
0.15 m white tick stays below the st_o lip, on the stair-stepped edge of the upper water's mesh
(a field data matter, with the teal steps there).
Evidence: `D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final111_water_frames/`.

**Stroke frames probed, nothing taken (card painter-water-strokes, 2026-11-21).** Three structurally
different stroke frames were probed side by side against main, the look at native crops (st_o's pool,
t_y_join, t_meander, t_straight) with 6-frame strips over 2 s, the cost in one in-run A/B each (f1_o,
f1_o8, wide, st_o):

- (a) a curvature-limited frame as DATA: the flow box-smoothed on the CPU (2 passes of radius 1 m)
  and read for the strokes' direction, drift, jitter, share and length rule, and for the flat
  white's carry. Cost +0.003 / -0.014 / +0.003 / +0.006 ms even with a second fetch (a channel of
  the flow map would make it free); CPU about 55 ms in GDScript per 244 x 244 map (135 ms at 391).
  Look: nearly the same strokes as main at every view; with a 2 m radius the strokes in a tight
  bend no longer follow the channel and lie across the neck (a new artifact).
- (b) the two-phase technique for the strokes (two lattices advected 1.6 s each, a fresh seed per
  phase, cross-faded): +0.088 / +0.091 / +0.055 / +0.086 ms (twice the stroke layers) and
  translucent doubled strokes in every hand-over. Rejected.
- (c) rigid strokes that travel (the look of strokes as instances on streamlines, probed as the
  flow read once at each stroke's center): +0.045 / +0.102 / +0.038 / +0.068 ms, over budget as
  on the earlier card; instances would add a sorted transparent pass and a streamline placement per
  edit on top. Look: no different from main at these views.

What the probe found instead: (1) the corpus test levels (`water_corpus.gd build`, so t_y_join,
t_meander, t_straight and the other corpus views) carry NO flow map: the corpus document is written
without `water_flow`, and a level load never rebakes it, so their rivers draw as still water (strokes
along the wind, the white boiling in place). Built with the flow baked (the card's local
`build_corpus.gd`), t_y_join's strokes lie along the current and its white travels downstream at
about 0.6 m/s across the 2 s strip; the "white stands at the join" note above came from that
flowless level. The corpus build should bake the flow before any further look work reads those
views. (2) The dark wedge below st_o's foot is the wash's deep band over the plunge pool's dug bed:
the same in every stroke variant and at every clock, so no stroke frame can remove it. (3) With the
flow present, main showed no hooked or sheared stroke at the probe views in the strips. Evidence:
`D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final133_water_strokes/`
(sheets, strips, `perf/`, the jobs and `jobs/probe_variants.diff`).

Fixed by card painter-water-flowbake (2026-11-21): the corpus build bakes the flow, and every load
rebakes a missing or stale one (Model, "The flow is derived data with a stamp"). Its retake with the
flow (6 frames over 2 s, clock frozen; evidence
`D:/dev/tabletop/docs/research/2026-11-09-prototypes/compare/painter_final135_water_flowbake/`):
strokes now lie along the current at t_y_join, t_meander, t_straight and below st_o's foot, and
travel downstream (t_straight, st_o). Real flow artifacts left for the next card: white at t_y_join
arrives in bursts (blobs and an S streak that pop and grow between frames 0.4 s apart) more than it
travels; white bank crests curl into the channel at the join and at t_meander's inner shelf
(hook-like), with a few small hooked ticks; the teal shallow shelves end in a crisp two-tone step
(t_y_join, t_meander); dark oval glints at a join's bank corner and on t_straight; golden dashes in
st_o's pool lie across the current; white blobs pop at st_o's lip. The owner frames f1_o, f5_o,
st_o and bank_z3 loaded fresh and loaded rebaked match within 3 of 255 per channel (0 px over 8).

## The water field (the Painted look's one water surface)

`WaterField` ([water_field.md](water_field.md)) derives one water height per sample from the
document. The Painted look draws rivers, ponds, riffles and falls from it as
ONE surface (`PainterWaterField`, `WaterFieldMesh`, the field branch of `painter_water.gdshader`):
the shore is the exact waterline of the field (marching triangles over the depth), a fall's foot has
its own coordinate and shader rules (blue glass, white columns, drifting tongues, a calm pool), the
field's per-edit passes run in the native library (`wfield`, with the GDScript twin as the fallback,
bit for bit) and a river stroke is conditioned at plan time (next section). Gameplay (`WaterSurface`,
zones, walkability, ripples) and Classic still read the path described above, unchanged; they move to
the field in stage 4 of the staged plan in water_field.md. Main has only stage 1 (the data model).

## Conditioning a drawn river

A committed river stroke is cleaned once, at plan time, before the carve, so the document stores a
legal river and Painted, Classic and every peer draw the same one (water_field.md "Conditioning"
has the rules and numbers). `WaterEdit.plan_river` (switch `WaterEdit.conditioning_enabled`,
default true; `condition` false plans as drawn) smooths the course within half a half-width
of the drawn line (`WaterCourseFit`, the cap below), fits the reach levels so the water never climbs and steps only by whole
falls (`WaterConditioner`: 5 cm lattice, water only lowered, dead band 0.25 m, reaches of at least
2 m), joins an end that stops near other water (`WaterPorts.end_decision`: join, inflow, fall
into, outlet), and keeps the stroke as drawn when conditioning would cut deeper than 1.5 m. The
result is the same WaterBody list: no format change, nothing recomputed on load or by peers.
The conditioner's parts load by path (`WaterEdit.*_PATH`, kept out of the start-up script graph);
`BootPrecompile.ROOTS` compiles them behind the title and `WaterWarm.warm()` loads what is left
when a map opens for authoring (or for live water edits on the planning side), because their
first compile inside the plan cost the first river's release frame about 53 ms (card
painter-edit-hitch3; `test_boot_graph.gd` checks every path is warmed and a root).
What it could not fix comes back as hint records (`WaterHints`: `{kind, pos, fixes, detail}`,
`WaterEditor.last_hints`) and the Water tool toasts the first one worth saying through
`BrushTool.refused` ("The river crosses a hill and was kept as drawn ... You can cut the ridge
with the Sculpt tool, route the line around the hill or keep it as drawn."); a hint never blocks
a stroke. Documents load as drawn; `WaterEdit.refit_document` (`WaterRefit`: strokes that climb
downstream reversed by slope sign, the river and pond tree solved, the strokes carved again) and
`WaterEditor.refit_water()` (one undoable history entry) clean a stored map. Starting landforms
plan unconditioned (their digests are frozen).

**The cap is a guarantee.** The stored course never strays further than half the stroke's
half-width (`WaterCourseFit.MAX_DISP_PER_HALF_WIDTH`) from the line the Water tool handed
`carve_river` (the pointer path after decimation and two Chaikin passes), measured one-sided as
`WaterCourseFit.deviation()` (stored polyline to drawn polyline, sampled every 0.25 m) and
reported as `max_disp`. Each stage can move the line (thinning, loop trimming, the smoothing
solve, the resample to 2 m stations), so the cap is enforced last: stations are pulled back to it
(`_clamp_to_drawn`) and then the chords between stations are held too (`hold_cap`: where a chord
cuts a corner of the drawn line further than the cap, a station is added there, at 95 percent of
the cap, until none does). Before this a hard zigzag (half-width 1.2 m, 5 m swings) stored 1.06 m
against a 0.6 m cap, because the 2 m chord between two stations that each held the cap cut the
corner between them. A hard zigzag now stays a zigzag (the swings are rounded, never straightened
past the cap); a line that already holds is returned bit for bit. The cap is measured against the
drawn half-width, not the carve's minimum (waist 1.33 m), so a thin stroke on a deep class is held
tighter than the channel it digs.

**Several strokes: conditioning is per stroke and never worse than off.** Each stroke is
conditioned alone at plan time against the document as it is (the strokes before it, their
ponds); stored levels are never revisited, so one stroke cannot make an earlier one climb. The
rules that keep a map no worse than conditioning off: (1) a conditioned stroke's levels never
climb downstream (`WaterConditioner.fit_levels`), so conditioning adds no audit rise
(`WaterPorts.audit().rises`); (2) a stroke whose conditioning is blocked (it would cut a gorge,
`WaterEdit.cut_limit_m`, 1.5 m), at the first plan or after an end was joined, is exactly the
unconditioned plan (`_kept_as_drawn`): no smoothed course and no joined end ride along with levels
as drawn, so its rises are the drawn ground's, equal to off; (3) end joins only snap within
`WaterPorts.SNAP_PER_HALF_WIDTH` half-widths. Measured by `test_water_condition_multi.gd`
(headless, no pixels): the verdict map of the integration run rebuilt through the same gesture
path (new map seed 1234, the 11 tier strokes, 9 river strokes, 2 ponds, in order and reversed)
and 20 random multi-stroke maps in both orders (tributaries that end in earlier water,
continuations from an earlier end, runs out of and into ponds): rises 47 off, 0 on over the 40
random maps (never more on any map), 9 and 15 on the verdict map both ways, equal to off, all on
the one blocked stroke (a river drawn over three stacked tiers stays as drawn, flagged
`over_hill`); bodies 354 off, 261 on. Field events are not a guarantee: over the 40 random maps
film_run 46 -> 43, bridged_run 54 -> 60, end_near_water 3 -> 7 (a seed trades one for another, 14
single increases, the largest bridged_run 3 -> 9), the test bounds the total within 10 percent of
off's. A stroke noisier than its own cap can hold (hairpins and jitter at half-widths under 1 m)
is kept as drawn, planned as with conditioning off.

A river cuts through a rise (card painter-water-cut, the owner's rule of 2026-11-22;
`docs/systems/water_field.md` "A river cuts through a rise"). This replaces rule (2) above and the
split described in the next paragraph, which remain only behind switches: with
`WaterEdit.cut_through` (on in every build) no plan is blocked. A line over a wall, a mound or a
hill is ONE river along the drawn line whose levels are the conditioner's running minimum (flat
through the rise at the level of the water above it, the ground's own drops after it still steps
and falls), and the carve cuts the rise down to it with a cut's banks (`WaterCarve.cut_stations`:
the bank slope rises from the class's to 1.1 with the depth of the cut, the reach grows with it up
to 16 m so no bank ends in a slot wall, and the banks wander by the map's value noise so no edge is
ruled). A stroke that crosses no rise over 0.75 m is carved exactly as before, and one with no
rise over 0.25 m is planned exactly as before; over a higher rise the falls and the reach
boundaries are planned on the ground the cut leaves (`WaterEdit.plan_on_cut`, card
painter-water-cutband: no fall on a rise's face, so no pale crest bar and no plunge widening
below it; `water_field.md`). A cut is not said (the owner found the hint unwanted, 2026-11-22);
`report.cut` records it. An end is not joined to
water beside it when the joined line would dig through a rise the drawn line does not cross
(`WaterEdit.JOIN_CUT_M`: a head on a plateau beside the pond at its foot stays as drawn,
`perched_head`). `WaterRefit` resolves a stored climb the same way and never turns a stream round.
The Water tool moves the points the pointer met on top of a rise to where its ray meets the ground
the cut leaves (`WaterBrush.through_rises`, `BrushTool.ray_slant`).

Water does not climb (card painter-water-climb, 2026-11-21; `docs/systems/water_field.md` "Water does
not climb"; since painter-water-cut only with `WaterEdit.cut_through = false` and
`stop_at_rise = true`). A blocked stroke kept as drawn used to store levels that climb the ridge it crosses
(the verdict map's river over three walls: 1.30 m, drawn as a wall of water in each pool). Now a
blocked plan that climbs as drawn is split at its troughs and crests: every part lands as its own
stream running downhill (a climbing part is turned round so it runs down from its crest), all in
ONE history entry (card painter-water-climb-2: `WaterEditor.carve_river` plans the longest part,
its worker lands the rest, `_compute_rest`); a part too short to hold water is dropped, no ground
is cut past the conditioner's limit, and the hint `stopped_at_rise` ("Water cannot climb: the line
was split so each part runs downhill.") replaces `over_hill`. A blocked plan that only descends is
kept as drawn as before. `WaterEdit.stop_at_rise = false` gives the old plan for an A/B. The field
reports a stored climb as a `climb` event. The verdict recipe keeps the line over the walls (view
`walls_w`: it lands in parts) and has a stepped stream that is true: three filled tiers along +z
at x = 23, a fall at each lip. The stepped-stream views `st_o`, `st_t`, `st_w` and `stpool_z3`
frame it (the `st2_*` names of the first card are retired). The white hairline that crossed its
pools was the foot coordinate's seam between two falls, cleared in the field's data
(`docs/systems/water_field.md` "Foot seams").

**The pond tool (card painter-water-pond).** A pond is dug after the streams beside it as often as
before them, so `WaterEditor.compute` ("pond", `spec.condition` = `WaterEdit.conditioning_enabled`,
off is the pond as dug) calls `WaterPondFit` (`utils/water_pond_fit.gd`, loaded by path) once, on
the authoring peer, and stores the result in the same WaterBody list (no format change, one history
entry; the stroke's `last_hints` carry what was only said). Rules, each bounded: (1) the pond never
rises, and sinks by at most `WaterPondFit.LEVEL_BAND_M` (0.6 m) to the level of a stream tail
standing beside it below it (the stream would have to climb); (2) a stream end within
`WaterPorts.SEARCH_M` (2 m) of the pond and within its snap reach (2 half-widths, at least 1 m),
that WaterPorts says can meet it (a tail at or above the pond: join, inflow, a fall into it; a head
at or below it: an outlet) gains a stepped connector to a point inside the pond (at most about 3 m
long, see below), starting at the end's own point so the two chain as one stroke, its channel cut
through the bank; the stream's points and levels and the pond's outline (mask) never move; (3) a
head above the pond (water does not climb: `perched_head`) and an end out of reach or whose joins
were dropped (`end_near_water_below`) are only said. The joins are all-or-nothing per pond: the field's events
(film_run, bridged_run, end_near_water) and perched samples are counted before and after (two
`WaterField` builds on the worker's snapshot) and the joins are dropped unless no kind got worse,
no perched sample was added and, when the counted bodies report any event, at least one was removed
(a join that changes nothing the field reports could still change what a later pond finds: seed
10). The count is LOCAL since card painter-water-paths (`WaterPondFit.scoped_counts`): the pond, the
joined strokes, their connectors, and whatever lies in the rectangles the connectors' carve lowered
(a meter round them), never the whole map. Before, the same pond and three streams joined 3 ends
alone on a map and 0 beside unrelated crossings elsewhere on it (their film and bridged runs made
"the map reports an event" true, and the join removed none); counting only the joined bodies was
tried first and let joins through that undermined a neighbor (pond fuzz perched 47 off, 54 on, 2
of 8 maps with more events), hence the carve rectangles. Dropped joins are always said
(`end_near_water_below`). A join the document has no room for (`MapDocument.MAX_RIVERS`, 32) is
said (`no_room`, card painter-water-junctions; it was skipped silently).

**Junctions: where water meets water (card painter-water-junctions, 2026-11-20).** A stroke
crossing another or itself, a tributary's end in a stream, a fork, a pond dug over a stream, a
stream's mouth in a pond and a ring that closes on itself are one thing: two waters that are ONE
bed at ONE level. Before, each stroke was carved and tested alone, so the later one cut the
earlier one's bank away, the field called both undermined (film_run, bridged_run on flat ground)
and drew the place as a film, the pale flat slab. The model, one rule for all of them:

- A junction is derived from the bodies, never stored (no format change): a station's bank or
  bed that lies in other water standing at the station's level (no lower than
  `WaterMeshBuilder.BANK_HOLD_M`, 0.1 m, under it and no higher than `RiverProfile.JUNCTION_OVER_M`,
  0.3 m, over it) is held by that water, not lost (`RiverProfile.stations`, GDScript; no native
  pass changed). Other water is another body (`other_level_at`) or another pass of the same
  stroke (`own_level_at`: a point inside the stroke's own channel, no wider than the station's
  own half-width, so the channel beside a bank never counts however the width varies; a bend
  tighter than the channel is wide, a self-crossing, a closure). Held stations raise no event and
  no film. `stations()` marks them (`junction`: `JUNCTION_OTHER`, `JUNCTION_OWN`) and
  `WaterJunctions.find(doc)` lists the places (`{pos, radius, level, bodies, own}`, runs of marked
  stations merged where their circles overlap, so three bodies meeting are one record), for
  tests, hints and the renderer's later use. An erased or edited body needs no bookkeeping.
- One level: the plan reads crossed water as ground a freeboard over its level
  (`WaterEdit.water_ground`), so a reach is at or below it; `WaterEdit._meet_crossed_water` raises
  a reach that fell short by `JUNCTION_RAISE_M` (0.1 m) or less to exactly that level (crossing
  strokes on the 5 percent tilt stood at -1.45 and -1.50). A tributary's end takes the main
  stream's level (the existing `pin_last`). A conditioned pond reads a rim sample in a stream's
  area as that stream's level plus the freeboard (`WaterGeometry.pond_rim_level`'s `water`), so a
  pond dug over a stream stands at the stream's level; it stood a bed's depth under it (-1.20
  against -0.15 on flat ground: the stream's stretch through the pond was a 6.25 m film).
- One bed: the carve is unchanged. It only lowers, so two beds at one level are one bed.
- A stroke end inside the stroke's own channel (a part of the course further than
  `OWN_END_SKIP_PER_HALF_WIDTH`, 4, half-widths of arc away: a drawn ring) is an open end
  (`RiverProfile.own_end`): no taper, full width and depth. A closed ring was a C with a gap.
- Not a junction: waters whose levels differ by more than the band. The higher one is not held,
  the field's events say so, and a stream above a pond is the stepped connector's (below).
- `WaterPorts.SNAP_PER_HALF_WIDTH` is 2 again (the brush's whole width): the fuzz bound that sent
  it back to 1.5 holds now that a join raises no film or bridged run, and a stream ending 2.0 m
  short of a pond is joined (f_end_short).

Corpus ratchets `[u_jumps, lat_jumps, perched, film, bridged, end_near_water]` before and after:
flat `[43, 20, 0, 6, 13, 0]` to `[0, 0, 0, 0, 0, 0]`, flat2 `[0, 0, 0, 1, 0, 0]` to all 0, tilt
`[1, 14, 0, 3, 4, 0]` to `[0, 14, 0, 0, 0, 0]`, steps and steps_wide unchanged. The flow and
lateral coordinate jumps where a stroke meets ITSELF are counted apart (`junction_seams`: flat 43,
flat2 14, tilt 1): two passes of one stroke meet as two strokes do (two frames at one place); the
count did not fall, it moved, and a closed ring adds its closure (14). Since card
painter-water-frames the Painted shader reads these coordinates only on and under a fall ("Painted
look"), so on flat water the jumps are data nothing draws from; the counts stay as ratchets. On the canonical field fixture two of the st stroke's three film runs were the
insides of its hairpins (the bank test found the stroke's own channel): they are held now, and
the transect goldens were regenerated. Not solved: a stream a riffle or a fall above its pond
(t_end_short, s0_fall_pond). The connector's water stands over 0.3 m above the dry ground beside
it (2 samples each, by the guard's count and by the corpus's stricter one), so the guard drops
the join and says the end; the step would have to sit where the upper level's banks still hold.
A very wide stroke's end can read as an open end because its own other reach covers it
(`for_doc` excludes only the end's own reach): s_fall_wide lists a junction there, as before.

**Path rules of card painter-water-paths (2026-11-20).** (1) `WaterPorts.snap_reach`: an end's
reach is 1.5 of its half-widths (at least 1 m) and the search follows it; it was cut off by a
constant 2 m search, so the widest stroke reached no further than a waist stream. Two half-widths
was tried and put back (fuzz events 110 to 122 against 103 off: every extra join is a junction the
field reports). (2) `WaterCourseFit.trim_loops` trims only pointer curls (a self-loop within 4
half-widths of its crossing, which cannot enclose dry ground); a larger loop is kept, the stroke
crosses itself as one body (a 32 m stroke with one crossing was stored as its first 8 m). Its
crossing raises what two crossing strokes raise (film_run, bridged_run, coordinate jumps). (3)
`WaterFallPlan.END_CLEAR_SHARE`: a lip keeps half the fall spacing from a free end, but at most a
quarter of the stroke's length; the spacing is 30 m at the widest brush, so a 14 m wide stroke
over a cliff could host no lip, was blocked (cut 2.30 m) and kept as drawn as six reaches down the
face. (4) `WaterEdit.min_river_length`: a line shorter than half a pool tail per tapered end
(ankle 1.5 m, waist 2.7 m, deep 5 m with two free ends) is refused whole with the `too_short` hint
(`WaterEditor.REFUSED_PLAN`, the brush toast) and nothing is carved; measured, a 0.9 m stroke
carved 15 to 17 samples and landed 1 or 2 wet ones. Off (`conditioning_enabled` false) stores every
stroke as drawn. Not solved: a 2 m ankle stroke still lands about 1 m of water (every stroke's
water is about 0.5 m shorter than its line at each tapered end; the taper would have to scale with
a short stroke), and a stream a riffle or a fall above a pond is still left as drawn and said (the
stepped connector stands proud of its bank: t_end_short, s0_fall_pond in the corpus). The corpus
(`water_corpus_cases.gd`) was respaced for these rules: cells 24 m apart, the widest strokes first
on their map or alone on one (`steps_wide`), six maps.
Idempotent (an end inside the pond's water has nothing to decide) and deterministic (no
randomness, no time). The connector is `WaterPondFit._stepped`: two reaches meeting at the pond's
edge, the stream's side at the stream's level, the pond's side at the pond's, so the drop is a
riffle or a fall that `WaterCarve` and `WaterFalls` cut from the step as for any stroke (for a fall
the lip is the stream's end). Why not the river conditioner's tree solver: `WaterConditioner.
solve_tree` and `WaterPorts.condition_doc` change levels only; falls and reaches come from
`WaterFallPlan` at plan time from the ground, and replanning a stored stroke re-reads the bed it
already carved (a freeboard deeper each pass). A planned connector (`WaterEdit.plan_line`, the fall
planner and level fit of a drawn river) was built and compared: over the fuzz it added bridged runs
and film runs on every case with a fall, so the guard dropped it, which equals off. Measured in
`test_water_pond.gd` (cases from `water_pond_cases.gd`, which run the very `compute()` the worker
runs; a fuzz of random ground, free runs and tributaries with one to three ponds dug a little
beyond stroke ends): over 40 maps (20 seeds, both pond orders) end_near_water 26 -> 20, bridged_run
60 -> 60, film_run 70 -> 70, perched 300 -> 300, audit rises 0 -> 0, no map worse, 14 joins and 13
ponds whose joins the guard dropped. Not solved: a head above a pond (water does not climb), and an
end a fall above the pond whose fall into it would stand proud of the bank (perched samples rise:
the square-corner case): both are said and left as drawn.

## Open work

The list is [../MAP_AUTHORING.md](../MAP_AUTHORING.md) "Open work"; this doc does not repeat it.

## History

- P4-1 (2026-09-27): the model and the flow bake (bodies, areas, levels, reaches, the
  terrain-paint field ported).
- P4-2 (2026-09-27): the merged surface, zones per body, water as ground, the float rule, the
  grid on the water.
- P4-3 (2026-09-27): the carve (cross-section, reach steps and riffles, cascades, basins), the
  wet dressing, plants and rocks, the editor API.
- P4-4 (2026-09-27): the Water tool, the worker carve, confluences, rounded heads, beach
  shores, whole-river erase.
- P4-5: the dressing refresh on a worker, cascade edges across the banks, extended ponds, the
  shallows in the shader.
- P4b-0: the submerged token marker, the edge foam reach, the authored map load on workers.
- Phase 4c (2026-10-04): waterfalls, in [waterfalls.md](waterfalls.md).
- Phase 6 (2026-10-05): rivers past the map edge (P6-0 probe, P6-1 build, P6-2 pinned pass,
  P6-3 edge follow-ups: the release point, the seam and depth at the mouth, the tail's fade,
  the meander, the mirror on the worker and the exit cache).
- P6-4 (3699972, 03d3157, c3e3aec, e48c32b): ponds and lakes touching the edge continue past
  it (`PondExits`); the skirt's material, mesh and in-place updates moved to `TerrainSkirt`.
- Follow-ups (2026-10-05): the clear shallows (8e8a496), the exits' patch following a sculpt
  stroke on the edge (4d825e5), one flow carrier kept for the session so a swap no longer
  rebuilds its shader (75ed5f5).
