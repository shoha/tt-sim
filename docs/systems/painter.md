# The painted look

## Current path

**What runs** (the default: Settings > Graphics > Look on Painted, a preset with a mood):

1. Every environment apply ends in `LevelEnvironmentManager._apply_render_style()`, which takes
   `get_render_style()`: `RenderStyle.resolve(look, preset, choice)`.
2. `_painter_warm()` waits on `PainterWarmup` (through `PaintedWarmupBase`); then the painted look
   (`PaintedLookBase`, a `PaintedLook`) takes the light with `PainterScene.take(...)`,
   `_attach_air()` installs `PainterAir` and `_draw_life()` places `PainterLife`.
3. `_publish_painted(state)` sets `TokenGhost` and `FireVariants` painted, attaches
   `PainterSurfaces` (the look's `attach_surfaces`) and emits `painted_look_changed`.
4. `PainterSurfaces` paints the ground and scatter and drives `PainterTrees`, `PainterBuildings`,
   `PainterVillage`, `PainterOcclusion`, `PainterGlbMap` and `PainterWater` ("Runtime").

**Fallbacks**

- Classic, the base renderer the painter swaps its shaders over: every host's `release()` puts
  Classic's materials and light back. `RenderStyle.resolve` selects it when the Settings choice is
  Classic, when Map's choice meets a level whose `look` is Classic or unset, and always on the
  five presets `MOOD_FOR_PRESET` maps to "" (`indoor_neutral`, `dungeon_dark`, `dungeon_crypt`,
  `cave`, `tavern`). Classic stays until the owner declares the Painted look at
  parity. The utility presets paint: `none` (the map's own lighting, which the painter cannot keep)
  as `summer`, `bright_editor` as `editing`; `hell` and `ethereal` paint as the Otherworld
  family's two realms, `otherworld.ember` and `otherworld.fey` ("Families and tints" under Model).

**Switches that stay** (the measurement and A/B flags are under "Switches" below)

| Name | Default | Set by | Other side |
|---|---|---|---|
| `RenderStyle.choice` | `CHOICE_PAINTED` (`DEFAULT_CHOICE`) | Settings > Graphics > Look (`graphics/look`, `look_v`) | `CHOICE_CLASSIC` draws every map Classic; `CHOICE_MAP` follows `LevelData.look` |
| `LevelData.look` | `{}` (Classic, read only under Map's choice) | the level data; a new map carries `{"style": "painted"}` | `{"style": "painted", "sheet", "mood"}` paints the level |
| `TokenToon.painted` | Painted | Settings > Graphics > Token shading ([token_toon.md](token_toon.md)) | the tokens' original shading |
| `TokenGhost.painted`, `FireVariants.painted` | false until a level is painted | `_publish_painted` | Classic's ghost and fire; go with Classic |
| `StructureGeometry.manner_records` | false | `PainterBuildings` (on while it dresses) | Classic builds no manner records; goes with Classic |
| `enclosed` (a sheet number, per mood) | 0 (open sky) | the mood's `:world` block in the sheet | 1: no sun, no clock, one `high` keyframe, a dim fixed key at `key-el`/`key-az` ("Light pools and enclosed moods"). Only `enclosed_provisional` sets it, a stand-in mapped from no preset |
| `held`, `cast-shadow` (sheet numbers, per mood) | 0, 1 (a clocked open sky that casts the level's shadows) | the mood's `:world` block in the sheet | `held: 1` keeps the open sky but holds the light still: one `high` keyframe at every hour and the key fixed at `key-el`/`key-az` (`PainterSheet.is_still`). `cast-shadow` scales the level's shadow opacity (0: no cast shadows). `editing` sets `held: 1`, `cast-shadow: 0` (the `bright_editor` preset's editing light) and is the only held mood; the Otherworld realms follow the clock (Fey sets `cast-shadow: 0.45`) |
| `key-max` (a sheet number, per mood) | 90 (the key follows the sun to the top of the sky) | the sheet's `:world`, a mood or a tint | Less: `PainterScene.key_rotation` holds the key at most `key-max` degrees up while the sun is up, on the sun's azimuth, while the tones still follow the true sun. Ember sets 24: its sun keeps to the lower sky and rakes long shadows at every hour |
| `fog-density` (a sheet number, per mood) | -1 (the level's fog density stands) | the mood's `:world` block or a tint | 0 or more: `PainterScene` writes the Environment's `fog_density` while it holds it (restored on release). Only the Otherworld family sets it (0.003; Ember 0.0012, Fey 0.0015): the hell and ethereal presets' Classic fog (0.02, 0.01) buried the painted board under one flat sheet of haze |
| `fog-sky` (a sheet number, per mood) | -1 (the level's fog_sky_affect stands) | the mood's `:world` block or a tint | 0 to 1: `PainterScene` writes the Environment's `fog_sky_affect` (restored on release). A fully fogged sky at the eye is one flat field of the haze color; the Otherworld family sets 0.12 so a realm's sky keeps its horizon-to-zenith gradient |
| `mote` (a sheet role), `mote-size` (a sheet number) | `#ffd699` (the shader's own gold), 1 | the sheet's `:world`, a mood or a tint | `PainterLife` sets the motes' `tint` from the role (the key light's color multiplies it) and scales the shader's `small` and `large` discs (0.11 and 0.28 m) by `mote-size`. Ember's sparks are a hot gold under a vermilion key; Fey shows few large glows (`mote-amount` 0.4, `mote-size` 3.2) |
| `smoke`, `smoke-shade`, `flame-core` (roles), `smoke-tint`, `flame-core-tint` (numbers) | the fire shaders' own tones (`#eee8e2`, `#b1b6ce`, `#fff2c4`), shares 0 | the sheet's `:world`, a mood or a tint | `PainterFireTint` writes three global uniforms (`fire_smoke_lit`, `fire_smoke_shade`, `fire_flame_core`: linear rgb and the share) at every `PainterScene.take()` and zeroes them on release; `fire_smoke_book.gdshader` mixes its day smoke's lit and shade sides and `fire_flames.gdshader` its cream heart toward them by the share, so a share of 0 draws the constants exactly. Ember: an ash-gold smoke over a warm ash shade and a pale gold heart; Fey: a lilac smoke over a lavender shade |
| `paint-turn` (a number, 0 to 1) | 1 | the sheet's `:world`, a mood or a tint | `PainterBuildings.paint_turn_share` sets the structure shaders' `paint_turn_share`: the share of a recipe roof paint's hue turn from its role's summer tone (`paint_turn`, the short way round). Under 1 two paints far apart in hue stay inside a narrow palette, and the roof takes the same share of the paint's chroma ratio and at least half of its lightness ratio, so a role's saturated realm tone stays saturated (at the full ratios a gray-green paint drew Ember's roles gray-mauve and a strong red paint one flat bright red roof). Ember takes 0.15 (at 1 its teal roofs drew olive-khaki); Fey 0.2 at night |
| `bush-turn` (a sheet number) | 0 | the sheet's `:world`, a mood or a tint | Turns a bush's leaf hue from the sheet's `leaf` (degrees; `PainterTreeTones._bush_lch`), so a mood whose crowns are a flower color can part its bushes from them. Fey sets 45 (rose bushes under lilac crowns) |
| `LightPoolField` `light_pool_on` | 0 (no source, Classic, or an open-sky mood) | `LightPoolField._publish` (sources set, `PaintedLook.pools_read` at take/release) | 1, only under an enclosed mood: the painted shaders and TokenToon read the pool field and the fire's clusters are pools. Under every open-sky mood the pools are never read and nothing is rastered; fires and lanterns light by their omni lights and glow as in Classic |
| `pool-token-contact`, `pool-token-cast` (sheet numbers) | 0.85, 1.0 | the sheet's root or a mood | `PainterOcclusion._apply` (`tok_pool`): the strengths of a token's contact shadow and of its cast shadow away from the brightest source under the pools (`PoolTokenShadows`) |
| `token-seat` (a sheet number) | 0; the `editing` mood 1 | the sheet's root or a mood's `:world` | `PainterOcclusion._apply` (`tok_seat`): under an open sky, the strength of the soft cool mark a token's body sits on (`TOK_SEAT_EDGE` 0.75 to 1.5 of its collision box, `TOK_SEAT_TONE` (0.68, 0.72, 0.84) of the ground's colour at full strength; no cast). The shadowless editing light sets it so a small token is seated; a mood with cast shadows leaves it 0 |

**Who may name the painter.** Code outside `painter/` reaches the look through seam bases
([lazy_loading.md](lazy_loading.md) "The seam base pattern"): `PaintedLookBase` and
`PaintedWarmupBase` (the level environment), `TerraWaterView` (the terrain model's water),
`PaintedTreesView` (the model's held water and the terrain events' trees; `PainterTrees` extends it)
and `PaintedBuildingsView` (a fire's buildings; `PainterBuildings` extends it). The painted sky is
found by `EyeSky.PAINTED_LOOK_SKY_META`, which `PainterScene` sets. Only the look's entry points
name a painter class: `LevelEnvironmentManager` (it makes the look by path) and the two look bases,
plus `RenderStyle`, the player's look setting. `test_boot_graph.gd`
(`test_the_model_and_play_code_name_no_painter_class`) holds this under `utils/`, `scenes/states/`
`authoring/`, `scenes/states/playing/` and `scenes/terrain/`.

**Not current:** "Reading the log below" and every section after it are the build log; where they
disagree with this block or the sections above "Reading the log below", the code and those
sections are right.

The Painted look is the default renderer of a map in the table view and the eye view: it draws the
ground, water, scatter plants and rocks, trees, structures, village props, sky and air as a
painting rather than as lit PBR materials. Every color comes from one sheet
(`painter/sheets/core.sheet`, read by `PainterSheet`): five open-sky moods (summer, dusk, grimdark,
winter, autumn) and the provisional enclosed one, each a few keyframes of tones keyed by the sun's elevation, so the light, the ground, the
plants and the roofs are chosen together and move together with the sun. `RenderStyle` decides per
player which look a level is drawn in; Classic, the earlier look, stays selectable in Settings >
Graphics > Look and still draws every level whose environment preset has no mood (the indoor and
effect presets). Painted is visual only: it changes nothing that play, collision or the network
read, so two peers on different looks share one map. The bar it is judged against is the suite's
painterly reference: a few bold, soft-edged shapes, luminous color, nothing gray or fussy at
tabletop zoom.

The idea is that light picks a tone and never computes a color. Each surface is lit by a selector:
N.L and the sun's shadow only choose one of a sheet role's three steps (shade, middle, lit;
`PainterTones`), and the tonemap is linear at exposure 1, so the sheet's colors reach the screen as
written. What varies slowly over the map (which ground role a place paints in, where paths, rock
and shore lie, what stands on the ground, the water's depth and flow) is baked on the CPU into
small textures the shaders read with one fetch. What has a silhouette is geometry: trees are grown
by the painter itself as colorless masses and drawn as a block-in (one flat solid shape per mass,
the first pass of a painting) with brush strokes over it, both built in the vertex stage from
packed data; meadow grass is blade-stroke ribbons; buildings are their recipe meshes re-cut from
procgen's manner data so strokes follow each piece. Painted works as a set of swaps over Classic's
scene: every host remembers what it replaced and puts it back exactly when the look is left.

## Map

All 71 scripts of `painter/`, by role. "Pure" means static functions with no scene tree, safe on a
worker thread once their data is loaded.

**Entry, sheet and orchestration**

| File | Class | Role |
|------|-------|------|
| `render_style.gd` | `RenderStyle` | The effective style: the Settings choice, the level's `look` field, the preset-to-mood table (`MOOD_FOR_PRESET`); starts and stops `PainterWarmup`. The only painter script the start-up compiles |
| `sheet.gd`, `sheets/core.sheet` | `PainterSheet` | Parses, lints and compiles a `.sheet`; the pure resolver `tone()`, `number()`, `tones()` that blends the keyframes either side of the sun's elevation in OKLCH |
| `painter_tones.gd` | `PainterTones` | Pure: a role's shade, middle and lit steps and its two variants, from the sheet's numbers |
| `painter_scene.gd` | `PainterScene` | The scene host: takes the level's Environment and sun (sky, ambient, tonemap, key light, fog color, shadow filter) and restores them exactly; makes the air pass |
| `painter_surfaces.gd` | `PainterSurfaces` | The map host: follows `painted_look_changed`, paints the ground and the scatter, and creates and drives every other map host (trees, buildings, village, water, GLB map, contact field) |
| `painter_warmup.gd` | `PainterWarmup` | Compiles the painter's shaders and pipelines on worker threads before the first Painted draw; names no painter script |
| `painter_baked.gd`, `baked/*.res` | `PainterBaked` | Loads the generated brush masks and tuft layouts as saved images (`tools/bake_painter.gd` writes them) |

**Sky, air and life**

| File | Class | Role |
|------|-------|------|
| `painter_air.gd` | `PainterAir` | A `CompositorEffect` after the opaque pass: valley air (a glaze in the map's hollows) and far darks (distant shadows turned toward the sky's hue); table camera only |
| `painter_life.gd` | `PainterLife` | Node3D of sunlit motes and a morning mist on the water, table view only |
| `painter_backdrop.gd` | `PainterBackdrop` | Pure: the eye view's far hills, tree-line and cloud tones from the mood |

**Ground and surfaces**

| File | Class | Role |
|------|-------|------|
| `utils/terrain/ground_roles.gd` | `GroundRoles` | The terrain model's: surface id and biome id to one of the ground roles (meadow, floor, path, rock, shore), and a path surface's pattern kind: dirt, cobble, plates, tiles, gravel, planks, and the indoor floors' ashlar (coursed blocks), slabs (tomb slabs, a few cracked or sunken), earth (a cave's bare ground: broad patches and pebbles, no joints) and chequer (two-tone square tiles on the map's axes). A surface that states its paint (`SurfacePaint`, a `paint` block in its `surface.json`: the five indoor floors) is a `floor` drawn in a path slot with its stated kind, scale (`path_zoom`) and tones, which `PainterGroundPaths.stated_ramp` takes as the middle tone without pulling it toward the sheet's path; every other surface resolves by the words of its id. Under the light pools a path pattern's own step (a stone's value and its joint's shade) is laid on after the room's palette, so a stated day tone above the palette's value ceiling still shows its joints |
| `utils/library/surface_paint.gd` | `SurfacePaint` | Pure: the shape of a surface's stated paint (`role` floor, `kind`, one or two linear `tones`, `scale_m`), checked when a `surface.json` is read and when a palette is validated (`docs/systems/library.md` "A surface's stated paint") |
| `painter_ground_field.gd` | `PainterGroundField` | Keeps the shading field (normal, slope, convexity, nearest steep face from the document's heights) current per edit, and the terrain's back-face shadow caster |
| `painter_ground_paths.gd` | `PainterGroundPaths` | Pure: the ground's path surfaces and cliff stone; `bind()` sets them on the ground materials. A map's path base surface takes the first slot, so an indoor biome's map (dungeon, crypt, cave: each ground surface is a path) draws its whole floor in that surface's own tone and kind; a surface whose hue is far from the path's (the dungeon's blue-gray) moves its tone in OKLab (`toward`), gives its two variants one hue and keeps that hue in its lit step (`slot_ramp`, `lit_own_hue`) |
| `painter_path_presence.gd` | `PainterPathPresence` | Which painted surfaces appear anywhere, kept current without a pass over every sample |
| `painter_path_slot_map.gd` | `PainterPathSlotMap` | The path slot map (which path surface wins each texel) updated over the changed rows only |
| `painter_meadow_swathes.gd` | `PainterMeadowSwathes` | The meadow's broad gold and moss swathes in the ground's own tone |
| `painter_bank_map.gd` | `PainterBankMap` | An R8 texture on the zone grid marking where a graded path moved the ground (earth banks) |
| `painter_brushes.gd` | `PainterBrushes` | The ground's three brush masks (round dab, dry dab, flat stroke) in one Texture2DArray |
| `painter_tuft_atlas.gd` | `PainterTuftAtlas` | The grass tufts' dab layouts in a texture array |
| `painter_grass_marks.gd` | `PainterGrassMarks` | Draws every wide grass tuft of the authored scatter as blade strokes made of geometry |
| `utils/terrain/field_blur.gd` | `FieldBlur` | Pure, the terrain model's: the separable box blur of a float field the zone maps use |

**Zone and contact fields**

| File | Class | Role |
|------|-------|------|
| `utils/terrain/ground_zone_maps.gd` | `GroundZoneMaps` | The terrain model's zone map, char map and biome zone map of one document, rebuilt by dirty rect or on a worker (see Model) |
| `painter_occlusion.gd` | `PainterOcclusion` | The contact field: the shade pool and the seam where things stand on the ground (see Model) |
| `utils/light/light_pool_field.gd` | `LightPoolField` | The light pools: the placed sources rastered into one shader-global field (see "Light pools and enclosed moods"); in `utils/` because the fire and the map document set its sources and name no painter class |
| `utils/light/pool_token_shadows.gd` | `PoolTokenShadows` | Pure: each token's cast shadow under the pools, from the field's gradient and strength |
| `light_pool_occluders.gd` | `LightPoolOccluders` | Pure: what stops a pool, the walls' upright faces and the buildings' plans |
| `painter_footprint.gd` | `PainterFootprint` | The plan shapes a structure's pool is drawn from (its walls' feet, not its yard or eaves) |
| `painter_bodies.gd` | `PainterBodies` | What the contact field reads off a scatter mesh once: its separate bodies and their triangles |
| `painter_sites.gd` | `PainterSites` | Which body is a small stone or a site, the outline of its dab and the flat geometry it is drawn with |
| `painter_dabs.gd` | `PainterDabs` | The meshes of those dabs, in 16 m cells |

**Scatter plants, props and GLB maps**

| File | Class | Role |
|------|-------|------|
| `plant_roles.gd` | `PainterPlantRoles` | Pure: asset id to a selector kind and a sheet role, or nothing for an asset left Classic |
| `painter_plant_tone.gd` | `PainterPlantTone` | Pure: tones a plant stand-in (its ramp, accents and numbers) for one mood and sun |
| `painter_flower_hue.gd` | `PainterFlowerHue` | Which surfaces of a flower asset are blooms, which of the six flower roles each takes, and the bloom's dab, read from the asset's own material |
| `glb_roles.gd` | `PainterGlbRoles` | Pure: how the look reads a Blender-made `map.glb` (node and material names, mesh shape, the optional `tt_paint_role` and `tt_ground` extras) |
| `painter_glb_map.gd` | `PainterGlbMap` | The host for a GLB map's ground meshes, scatter, trees and props that `PainterSurfaces` does not reach through the authored nodes |

**Water**

| File | Class | Role |
|------|-------|------|
| `painter_water.gd` | `PainterWater` | Swaps the shader of the two shared materials (water, waterfall) and back; makes the field surface |
| `painter_water_field.gd` | `PainterWaterField` | The water surface as one `WaterField` of the document drawn as one mesh, falls included, updated by dirty rect or on a worker; on a terraforming-core map the session's `TerraWaterView`, with the lockstep that lands a held stroke's water in the same frame as the ground of the same derive |
| `painter_water_pack.gd` | `PainterWaterPack` | The field's two RGBA float textures over the sample grid, packed whole or by band |
| `painter_water_tiles.gd` | `PainterWaterTiles` | The field surface as one mesh per 32-cell tile when the field comes from the terraforming core |
| `painter_water_arrival.gd` | `PainterWaterArrival` | New water rises from the level it showed before over a set time instead of popping in |
| `painter_fall_landing.gd` | `PainterFallLanding` | Node that eases how a new waterfall's pour appears on screen (the picture only) |
| `painter_water_warm.gd` | `PainterWaterWarm` | Compiles the painted water's pipelines when the field attaches to a dry map |

**Trees and bushes** (`painter/trees/`)

| File | Class | Role |
|------|-------|------|
| `painter_trees.gd` | `PainterTrees` | The host: grows, installs and draws the mapped tree and bush rows, hides their GLB chunk nodes and shows exactly those again; lends a tree to a terrain event (fire, a fall) as an actor |
| `tree_rows.gd` | `PainterTreeRows` | Pure: which rows a sync draws (whole or one landed cell) and the tables of the drawn trees |
| `tree_tables.gd` | `PainterTreeTables` | The row map (each tree's role rows and eight nearest crowns) and occluder table as textures, rebuilt on a worker |
| `tree_species.gd`, `species.json` | `PainterTreeSpecies` | Pure: which scatter assets are grown, and each row's species, age, openness and seed |
| `tree_skeleton.gd` | `PainterTreeSkeleton` | Pure: the species architecture and branch system |
| `tree_crown.gd` | `PainterTreeCrown` | Pure, extends the skeleton: the foliage masses hung on it |
| `tree_growth.gd` | `PainterTreeGrowth` | Pure, extends the crown: `tree(species, context, seed, conifer)`, the generator entry |
| `tree_base.gd` | `PainterTreeBase` | Pure: the species dictionary, the stem line, and the strand, leaf-pad and tier mass helpers and wind weights the crown and bushes build with |
| `tree_mass.gd` | `PainterTreeMass` | One semantic mass (shape, transform, role); no color |
| `tree_pack.gd` | `PainterTreePack` | Pure: a tree's masses as texels of a data texture the tree shaders read |
| `tree_meshes.gd` | `PainterTreeMeshes` | The shared instanced blocks (spheres, stroke and quad blocks, limb ribbon); no mesh belongs to one tree |
| `tree_tones.gd`, `tree_roles.json` | `PainterTreeTones` | Pure: the trees' colors and stroke manner as the two textures the tree shaders read |
| `tree_brushes.gd` | `PainterTreeBrushes` | The trees' 14 brush mask layers |
| `tree_burial.gd` | `PainterTreeBurial` | Pure: the stroke roots buried inside neighboring clumps, which the stroke shader drops |
| `tree_bush.gd` | `PainterTreeBush` | A card-built bush drawn as a crown with no skeleton (a few leaf pads in the asset's box) |
| `tree_fast.gd` | `PainterTreeFast` | The discard-free block-in the camera draws, with a shadow-only twin on the full shader |
| `tree_impostor.gd` | `PainterTreeImpostor` | Wide-zoom (camera.size >= 24 m, exit <= 22.5 m) 8x8 hemispherical octahedral G-buffer impostor MultiMesh host shaded live through `PainterTreeTones` while keeping directional shadow casters active |
| `tree_impostor_bake.gd` | `PainterTreeImpostorBake` | 8x8 (128x128/cell) linear HDR SubViewport G-buffer atlas baker with BFS edge dilation and lossless ZSTD disk caching under `Paths.DATA_ROOT` |
| `tree_settle.gd` | `PainterTreeSettle` | Eased changes: no tree swaps, appears or vanishes in one frame; the brush window's ghost and cutaway |
| `conifer_variants.gd` | `PainterConiferVariants` | A conifer's needle color families and the neighbor-aware pick of one per tree |
| `tree_uniforms.json` | | The tree materials' uniform sets: in leaf (block and stroke) and what a bare season sets |

**Structures, villages and snow**

| File | Class | Role |
|------|-------|------|
| `painter_buildings.gd` | `PainterBuildings` | The buildings' host: walls, roofs, timber and stone get a sheet-toned stand-in (`material_override`, restored), the yard its own two shaders |
| `buildings/manner_host.gd` | `PainterMannerHost` | Puts the hand-drawn manner on a structure procgen gives manner records for |
| `buildings/manner_mesh.gd` | `PainterMannerMesh` | The recipe mesh redrawn from procgen's manner data for the stroke pass |
| `buildings/manner_source.gd` | `PainterMannerSource` | procgen's manner records for one built structure, as the manner's feed |
| `buildings/manner_snow.gd` | `PainterMannerSnow` | The body of a winter roof's snow: thin strips with a visible edge |
| `buildings/manner_blanket.gd` | `PainterMannerBlanket` | Winter's continuous snow blanket over one roof slope |
| `snow/snow_tops.gd` | `PainterSnowTops` | The snow bodies of wall layers and settlement cells in a mood with roof snow |
| `snow/snow_forms.gd` | `PainterSnowForms` | The snow forms for snow-top records that are not roof planes |
| `painter_village.gd` | `PainterVillage` | The dressed streets' props and the decor plants baked onto structures, in painted materials |
| `painter_fields.gd` | `PainterFields` | The village crop fields: soil bed and rows in the ground, the crops' own tone, hedge species |
| `painter_ivy_contact.gd` | `PainterIvyContact` | A second pass on a structure's baked ivy that shades it where it meets the wall |

**Shaders** (`painter/shaders/`)

| Files | Drawn for |
|-------|-----------|
| `painter_ground.gdshader`, `painter_ground_body.gdshaderinc`, `painter_ground_dab.gdshader`, `painter_field.gdshaderinc` | The authored ground (chunks and skirt), the small stones' dabs, the crop fields |
| `painter_terrain_caster.gdshader` | The terrain's shadow caster while painted (named by `GroundGrid`) |
| `painter_plant.gdshader`, `painter_solid.gdshader`, `painter_selector.gdshaderinc`, `painter_flower_marks.gdshaderinc`, `painter_grass_mark.gdshader` | Scatter stand-ins (swaying and still), flower blooms, grass marks |
| `painter_noise.gdshaderinc`, `painter_snow.gdshaderinc`, `painter_snow_law.gdshaderinc` | Shared noises; the shared snow layer and the snow rule for faces with no record |
| `painter_tree.gdshaderinc`, `painter_tree_{stroke,blockin}*.gdshader`, `painter_tree_{stroke,blockin}_body.gdshaderinc`, `painter_tree_burn.gdshaderinc`, `painter_tree_impostor*.gdshader` | Trees: the stroke and block-in passes, with `_bare` (leaf drop), `_burn` (an event burns it), `_glass` (the ghost), `_fast` camera masses, and wide-zoom octahedral G-buffer impostor + bake variants |
| `painter_structure.gdshader`, `painter_structure_manner.gdshader`, `painter_structure_common.gdshaderinc`, `painter_building_burn.gdshaderinc`, `painter_yard.gdshader`, `painter_yard_ground.gdshader` | Buildings (plain stand-in and hand-drawn manner), a burning building, the yard's planting and ground skirt |
| `painter_prop.gdshader`, `painter_glow.gdshader`, `painter_ivy_contact.gdshader` | Village props, lantern halos, the ivy's contact shade |
| `painter_water.gdshader`, `painter_waterfall.gdshader` | The water (field branch and depth-buffer branch) and the fall's mist |
| `painter_sky.gdshader`, `painter_mote.gdshader`, `painter_mist_probe.gdshader` | The sky and eye backdrop; the life's motes and mist |

**Outside `painter/`**

| File | Class | Role |
|------|-------|------|
| `scenes/states/playing/level_environment_manager.gd` | `LevelEnvironmentManager` | The driver: resolves the style on every environment apply, owns `PainterScene`, `PainterLife` and `PainterSurfaces` (all loaded by path), installs `PainterAir`, emits `painted_look_changed`, holds the draw for `PainterWarmup` |
| `scenes/root.gd` | | Starts the title's warm-up (`RenderStyle.start_warmup`) unless the choice is Classic |
| `scenes/ui/settings_gpu_options.gd` | | The Look row: `RenderStyle.stored`, `sanitize`, `choice`, and the warm-up on Apply |
| `resources/level_data.gd` | `LevelData` | Carries the level's `look` field |
| `scenes/states/playing/level_loader.gd` | | Keeps the loading overlay up while `painter_pending()` |
| `scenes/states/playing/map_view_fit.gd`, `eye_sky.gd` | `MapViewFit`, `EyeSky` | The ground range for the valley air (`set_valley_ground`); the eye backdrop's switch |
| `scenes/terrain/authored_terrain.gd` | `AuthoredTerrain` | Holds the `MapDocument` every map host reads; `ground_edited(rect)` and `child_entered_tree` drive the ground's updates |
| `utils/authored_scatter.gd` | `AuthoredScatter` | `cells_applied` and `species_added` drive the stand-ins and the trees |
| `scenes/terrain/authored_water.gd`, `scenes/terrain/authored_structures.gd` | `AuthoredWater`, `AuthoredStructures` | `refreshed` drives the water field; a new structure node is dressed on arrival |
| `utils/terraform/terra_bridge.gd` | `TerraBridge` | On a terraforming-core map, calls its water view's `follow` on every landing, held or settled |
| `utils/terraform/terra_water_view.gd` | `TerraWaterView` | The seam base `PainterWaterField` implements: what the terrain model asks of its water view (`follow`, `waiting`, `updating`, `join`, `grid_material`) |
| `tools/bake_painter.gd` | | Rebakes `painter/baked/*.res` |
| `tests/unit/painter_state_reset.gd`, `tests/gut_pre_run.gd` | `PainterStateReset` | Puts painter process-wide state (the shared water materials, painted flags, most A/B switches) back before every test script |

## Model

- **The sheet.** A mood holds keyframes `night`, `low` and `high` (required) and `blue`, `dusk`
  (optional), each a complete set of color roles and numbers for one sun height. The resolver
  blends the two keyframes either side of the level's sun elevation; the sun's direction is never
  in the sheet. `RenderStyle.MOOD_FOR_PRESET` maps each environment preset to a mood or to "",
  which draws Classic; a look's own mood wins over the preset's. An enclosed or held mood
  (`PainterSheet.is_still`) has one `high` keyframe, held at every hour with the key fixed at
  `key-el`/`key-az`. The held `editing` mood is the `bright_editor` preset's editing light: summer's
  midday roles under a key 60 degrees up, `cast-shadow: 0`, a shallow shade (`shade-depth` 0.88,
  `ground-shade-depth` 0.9, pulls 0.3), a near-white warm ambient at 0.7, no air, motes or mist and
  a pale sky; it is offered in the Sky pane's preset list (group "Other").
- **Families and tints.** A mood may be a family of tinted members:
  `@mood otherworld { :world {...} @key high 40 {...} @tint ember { :world {...} @key high {...} } }`.
  The family states what its members share; each `@tint` is one member mood, named
  `<family>.<tint>` (`PainterSheet.TINT_MARK`), whose `:world` declarations override the family's
  `:world` and every family keyframe, and whose `@key <name> { ... }` (no elevation) overrides that
  keyframe alone; a tint's `dusk` and `blue` keys start from its own `low` and `night` keys, as a
  mood's do (`PainterSheet.INHERITS`). A family with tints is no mood itself; its members are listed in
  `PainterSheet.MOODS` and every reader (RenderStyle, the scene host, every painter) takes the
  member id as it takes any mood's, so the tint travels wherever the mood does. The lint reads each
  member as a whole mood and also reports an unknown tint, a tint key the family lacks and a tint
  declaration that names no role, number or `--` token. The family Otherworld holds the two open-sky
  realms, and both follow the clock through five keyframes the family places (high 58 degrees, 13:00
  under DefaultSun; low 16, 17:00; dusk 1.25; blue 0; night -8). Each tint's `:world` is its
  signature hour and its `@key` blocks repaint the others. **Ember** (`hell`), whose signature hour is
  the low sun and whose key never stands above 24 degrees (`key-max`), so it rakes at every hour: a
  vermilion key over a violet
  shade (shade hue 302, depth 0.52; the ground's shade keeps a quarter of its own orange under a
  double pull, so cast shadows are violet pools), vermilion clay roofs and every roof role inside
  the realm's palette, crimson crowns with a vermilion lit mass, an orange ground broken by broad
  ash-gold and violet swathes, an ash-gold haze, a violet-black zenith over a red horizon, a river
  of molten gold (a yellow-white deep band in a hot orange rim), gold sparks (`mote-amount` 1); its
  high sun is a paler ash-gold noon under a smoky crimson zenith, its dusk a crimson sinking, its
  night a dark ember-orange moon over a red earth that glows with gold swathes and the molten river.
  **Fey** (`ethereal`), whose signature hour is the high sun: a pale rose-gold key, a shallow lavender shade (depth 0.84),
  mint ground and grass, lilac crowns over rose bushes, pastel roofs, a peach path, a lavender sky
  over a rose-gold horizon, a mint-to-lilac river under a light mist, few large pale glows; its low
  sun a rose afternoon under a rose horizon, its dusk a rose twilight under a lilac sky, its blue
  hour a light mint meadow under a lilac hush, its night a luminous moonlit mint meadow with a
  glowing mint river and the most motes (its roofs turn by `paint-turn` 0.2 after dark). Ember's
  slate role is a saturated plum (L0.38 C0.13 h335). The layer
  is general: any family, open-sky, held or enclosed, may hold tints.
- **The hand-over from sun to moon.** A mood that aims the key (`moon-el` or `key-min` set:
  `PainterScene.key_lit_in`) lights the board from the sun while it is up and from a moon on the
  far side of the sky while it is down, and swings between them through the blue hour
  (`PainterScene.key_swing()`: from `SWING_FROM` el 0.3 to `SWING_TO` el -0.55, 19:53 to 20:13
  and 03:47 to 04:07 under DefaultSun): its azimuth turns half round, continuing the sun's way,
  while its height goes from `key-min` to `moon-el`, at most about 13.5 degrees a clock minute.
  Tree crowns read the key's aim alone, so their lit side travels round them through the swing
  and a crown shows a lit side and a shade side at every minute. Everything else that draws a lit
  side reads the lit amount `PainterScene.key_lit()` as `key_lit`: it fades from 1 to 0 as the true
  sun sinks to the horizon, holds 0 through the blue hour, and fades back in under the moon,
  showing the shade tone at 0. That is the painted ground, plants, grass marks and yard ground (set
  by `PainterSurfaces`, `PainterPlantTone` and `PainterGrassMarks`) and the flat-faced things:
  structures and manner pieces, yards and props (set by `PainterBuildings` and `PainterVillage`).
  The split follows the shapes. A crown is round, so the swinging key moves its terminator across
  it a little at a time; a roof plane or wall is flat, so the terminator crosses the whole face at
  once and it would pop from shade to lit in a few frames (measured on the seed village: 7495 px
  changed in one film frame against the fade's largest 394), and a lit roof over the faded ground
  reads as glowing. At the swing's two ends the lit amount is about 0.15, so a flat face shows at
  most that share of its lit step while the aim turns. The key's cast shadows fade with the
  ground's lit amount (`PainterScene.key_shadow()`) and stay under half opacity through the swing,
  which the painted cast step draws as no shadow, so no shadow is seen sweeping. Summer and both
  realms take the same swing.
- **Tones, never colors in code.** Every color a painter shader shows is a sheet role's step
  (`PainterTones`, `PainterPlantTone`, `PainterTreeTones`); a flower's bloom role and the crop's
  tone are measured from the asset's own material. A new mood or sun elevation re-tones the same
  materials; nothing is rebuilt.
- **The lit step's hue mixes as a vector.** A role's lit step turns toward the sheet's `lit-hue`
  by its lit pull (`PainterTones.lit_turn`) by mixing the two hues as unit vectors in the OKLab ab
  plane, never as angles, so a `lit-hue` keyed past the point opposite a role's hue moves the lit
  colour continuously: the hue swings through the role's own and the chroma dips there (an angle
  turned the short way round flipped Fey's lilac crowns from sky blue to salmon in one clock minute
  at dawn). Up to 90 degrees apart the chroma is whole and the hue within a few degrees of an angle
  turn. Building roles add a fixed chroma vector instead (`PainterBuildings.lit_step`).
- **The valley air adds its colour.** `PainterAir`'s glaze adds the air's OKLab ab to the ground's,
  so the ground turns toward the hue BETWEEN its own and the air's: a rose air over a mint meadow
  sums to yellow-ochre and a violet one to teal. A realm whose air and ground are far apart in hue
  keeps the air thin (Fey's low sun at 0.03), or keys an air near the ground's hue that lifts it
  (Fey's mint-silver night air). The key light and the ambient change no painted pixel: the painted
  surfaces draw their palette, so a mood's warmth lives in its sheet tones and its air.
- **Zone maps.** A zone map is a texture on the document's height-sample grid (one texel per
  sample, blurred one sample) that tells the ground shader which role a place paints in:
  `GroundZoneMaps` keeps the zone map (RGBA8: meadow share, path, rock, shore), the char map (R8,
  only when the document has an ash surface) and the biome zone map (RGBA8: dry, ash, earth, only
  when a biome paints in those roles). One `ImageTexture` per map is shared by the chunks, the
  skirt and the dabs.
- **Partial updates equal whole builds, bit for bit.** A zone texel is a pure function of the
  whole-map plan and the samples within the blur radius, so `update(rect)` recomputes the rect
  grown by the blur with the same functions `build()` uses; a changed plan (a new surface or biome,
  a new size) rebuilds whole. The same rule holds for the path slot map, the shading field
  (`GroundShadeField`) and the water field (`WaterField.update`).
- **Worker results equal synchronous ones.** Large rects (`ASYNC_SAMPLES` = 4096 samples or more)
  and whole builds after an edit run on `WorkerThreadPool` over a snapshot of the document; edits
  that arrive meanwhile wait in the dirty rect and follow at the landing, so the settled result is
  the synchronous one. The tree tables patch new trees at once and converge to a whole build.
- **The main thread never waits on an unfinished task.** A host that must finish now redoes the
  job itself (`finish()`); one that lets go abandons the task, and each class's `_abandoned` list
  is waited on only once the task has completed.
- **The contact field.** The contact field is the texture of what stands on the ground,
  `PainterOcclusion`, at 0.25 m a texel over the map: r is the pool (broad shade under and around
  a crown, rock or house, shown only where the ground is already in shade), g the core (the tight
  seam at a foot). It is rebuilt on the CPU per change (trees installed, cells applied, a structure
  added or removed, a ground edit), never per frame, `REBUILD_DELAY_S` (0.3 s) after the change. A
  rebuild that finds a scatter instance in motion (a grow-in, a shrink-out, a rock sinking away)
  asks for the next one, since nothing else asks when the motion ends: a dab built on a rock caught
  half under the ground would otherwise stay until an unrelated change, and two peers that caught
  the motion at different moments would draw different ground. On an authored terrain only structures and
  tokens write into it; every scatter body and trunk is a site drawn as a dab of its own foot
  (`PainterSites`, `PainterDabs`). Tokens' feet go in a small uniform array instead.
- **The shading field.** `PainterGroundField` gives the ground shader a normal, slope, convexity and
  nearest steep face baked from the document's heights, so the painted ground's form is lit from
  the heights, not from the chunk mesh's normals.
- **Trees are data.** `PainterTreeGrowth.tree()` turns a row's species, age (0 whip to 1 old),
  openness (0 forest-grown to 1 open-grown) and seed into `PainterTreeMass` lists; the same
  arguments always give the same masses, so every peer grows the same tree. `PainterTreePack`
  writes them into a mass texture (256 x 256 RGBA float layers, one tree a layer). Trees are
  grouped in 5 m cells; each cell has five `MultiMeshInstance3D` nodes over the shared blocks of
  `PainterTreeMeshes`: the block-in's ellipsoids and limb ribbons (they cast the sun's shadow) and
  three stroke levels chosen by camera size.
- **The water field.** The water field is the painted water surface: one `WaterField` of the
  document (a water height per 0.25 m sample, `water_field.md`) drawn as one mesh, or one mesh per
  32-cell tile on a terraforming-core map, with two RGBA float textures (`fld_a`: depth, energy,
  shore, steep; `fld_b`: flow) sampled bicubic per fragment. The field only draws: play reads
  `AuthoredWater`'s data, or the derive's (`TerraWaterBodies`) on a terraforming-core map.
- **Exact restore.** `PainterScene.take` records each Environment and sun property it writes and
  `release_env` / `release_sun` put them back; the manager releases before each Classic write and
  takes again after it. The map hosts keep each replaced `material_override` per node or each
  replaced surface material per mesh, `PainterWater` swaps only the shared materials' shader and
  clears its own `p_` uniforms, and `PainterTrees` shows exactly the GLB nodes it hid.
- **Loaded on first use.** Only `render_style.gd` of `painter/` is in the start-up script graph
  (`test_boot_graph.gd`); everything else is loaded by path (`PAINTED_LOOK`, `PAINTED_WARMUP`,
  `TREES`, `BUILDINGS`, ...) on the first Painted draw. The terrain model (`TerraCore`,
  `GroundZoneMaps`, the ground bake's `GroundMassStamps`, the bridge and the live water) names no
  painter class: it reaches the water surface through the seam base `TerraWaterView`
  (`utils/terraform/terra_water_view.gd`), which `PainterWaterField` implements, so a cold load of
  `terra_bridge.gd` or `authored_terrain.gd` compiles no painter script but `render_style.gd`.
  `PainterScene` is named by `map_view_fit.gd` alone. `LevelEnvironmentManager` reaches the painter through two typed seam bases beside it
  (`scenes/states/playing/`): `PaintedLookBase`, the look a level asks for (the scene host's take
  and releases, the valley air's ground, the life in the air, the surfaces' attach), which
  `PaintedLook` (`painter/painted_look.gd`) implements over `PainterScene`, `PainterLife` and
  `PainterSurfaces`; and `PaintedWarmupBase`, the warm-up check, which `PainterWarmupFace` forwards
  to `PainterWarmup`. The warm-up has its own face because it is process-wide (started at the title)
  and must be ready before the look is made: making `PaintedLook` compiles the painter's scripts,
  which the warm-up loads on its worker. The map hosts reach each other through `Object.call` and
  `get`; two scripts outside `painter/` name painter classes in code (`map_view_fit.gd`,
  `structure_burn.gd`).

### Light pools and enclosed moods

Godot's own lights do nothing on a painted surface (its `light()` reads only the key's direction
and shadow), so a light source is paint. `LightPoolField` (`utils/light/light_pool_field.gd`, one shared
per process) holds the map's sources, each a record `{position, radius, color, strength, kind}` under
an id whose prefix names its owner (`fire:` for `FireLights`, `doc:` for the lights the author placed in
the map document, set by `LightView`: [lights.md](lights.md)), and rasters
them on the CPU into one map-wide RGBA8 field: alpha the pool strength (the screen sum of each
source's weight, a cone from the source to its edge, shaped by its kind: a `shaft` of
daylight is a firm patch), rgb the pools' colour mixed by squared weight. Light flows radially from
its source: a pool is the same in every direction, so on open floor its steps are concentric soft
rings, cut only where a wall or a rock blocks it, and no reader moves a step's edge. Only a fire
breathes: a `fire` or `hearth` source's edge swells and shrinks by 5% of its radius in two and three
broad lobes (`KINDS` `breathe`, `LightPoolField.lobes`, a phase per source); torches, lamps and a
daylight shaft are round. `LightPoolOccluders`
gives what stops a pool: each upright face of a drawn wall's collision as a segment, and each
building's plan as a closed rectangle; per source a depth map of 256 angles cuts the pool behind
them (each texel averages the cuts of the nine bins around its angle, so the shadow beside a
wall's end is a soft, wandering wedge, not a straight notch), and an outline that holds the source
(a lamp in a hall) or an edge within 0.3 m of it (a torch on a wall's face) does not. `PainterOcclusion` points the field at each map's rect and
occluders at every rebuild; the occluders are collected only once there are sources. A set, moved
or removed source re-rasters only its rect at the next frame (`flush`), and the field is published
as shader globals (`light_pool_tex`, `light_pool_rect`, `light_pool_on`). The pools are read under an
enclosed mood only (`PaintedLook.pools_read`, the field's `set_active`): with no source, while the
board is Classic, or under any open-sky mood, `light_pool_on` is 0, the field rasters nothing, and
every reader skips the pools on one uniform branch, so an open-sky board draws as without pools.
Measured: outdoor day, no sources, main 2.565/2.796/2.830 ms against the branch 2.571/2.801/2.824 ms
(GPU medians, three painted samples interleaved with Classic in one run each; 2 of 129600 sampled
pixels differ); the stand-in room 2.89 to 3.12 ms with the fire's pool alone, 3.07 to 3.19 with five
sources (a and b samples; the drift between them is about 0.2 ms). A raster of the stand-in room's
sources (a torch, a torch, a hearth and a shaft, 12577 texels) takes 38 to 54 ms (GDScript; only on
a change).

`painter/shaders/light_pool.gdshaderinc` turns the field into the painted step. Under pools every
surface is repainted in the enclosed mood's ROOM PALETTE, the sheet roles `pool-shade`,
`pool-mid`, `pool-lit` and `pool-core` (`PaintedLook.palette_of`, published by
`LightPoolField.set_palette` as `light_pool_shade`, `_mid`, `_lit`, `_core`), and keeps only its
own value: the palette's step at the pool strength times the surface's value against a reference
(a flagstone's joints stay darker than its stones). The directional key gives nothing under pools.
The steps are soft edges on the strength (shade to middle at 0.16 with the widest edge, so a pool's
outer edge against the dark reads as soft as its inner steps; middle to lit at 0.53; lit to a small
gold core at 0.80). The middle is
the palette's middle warmed toward the pool's colour, the lit step the palette's cream tinted by the
pool (never below a value of 0.8, so a dark ground's lit step stays orange, not tan), the core the
palette's gold, nearer full value than the surface but never past the palette's own (the source's
own glow, gold and not cream). Daylight is told from a flame by the pool's colour (its blue over
its red), since the field carries colour and not kind: a `shaft` pool's lit step is its own colour
moved toward the palette's middle, a cool blue-grey (#8a9ac1 on the stand-in floor), below a flame's
lit step in value with the stones' joints showing, and its core only a little paler, never gold or
white, and without the core's glow. Under pools the ground drops the fire's baked glow (its EMISSION): the
fire's own pool in the field is its light, and the glow, thresholded on the coarse fire-sim grid,
would print stairs into the pool's bright heart. One palette for every
surface makes the room one place; `pool-own-hue` (0.35 in the core sheet) is the share of a surface's own hue
the shade and middle steps keep, so a honey tavern floor and a blue dungeon floor can differ. On
the stand-in room under the approved picture's sources the floor reads unlit #131347, middle
#512e4d, hearth lit #b2632d (the picture: #141546, #512f50, #ac5f2f). The field is read by hand,
four texels eased by a smoothstep, so outlines curve at every zoom. A side face reads the field a
meter in front of itself; a rock's plane is also scaled by how it turns to the pool's source (the
field's gradient points at it; a plane turned away keeps 0.4 of the strength, and a plane facing up
also reads a meter toward the source and takes the stronger), so a rock shows planes and never a
dark hole, while a wall's face beside a torch on that wall is not (it looks away along the
gradient). A rock's value is its plane's (`lp_rock`: a lighter top over darker sides), so
outside every pool it still has a top and does not read as a hole. Walls and props take their value
from the key's steps without the key's cast shadow, a wall twice the floor's, so the room's walls
read against its floor. A structure's face (`lp_wall`) also multiplies the paint by its texture's
value over its plain tone, so courses and joints read as soft value steps inside a pool, and reads
the pool as an arch (`lp_wall_read`): its foot reads the field 0.3 m in front of the face, where
the floor beside it reads it, and higher up the read moves along the wall away from the source
(0.7 m times the square of the height) and loses 0.1 of strength a meter, so each band closes
toward the top as a torch's light on a wall does. A read that does not change with height draws
every band's end as a vertical line. Which way is away comes from the field's slope along the wall
over 1.5 m either way, so a fire's lobe never flips it (a flipped read raises a band's far end as
pointed teeth). The height is the part's height above its foot:
`PainterBuildings` sets each wall layer part's foot as an instance uniform (`lp_foot_y`), since
their vertex colours carry no height; a structure's comes from its vertex colour. Its steps are
as soft as the floor's, so the arch shows the floor's nested steps. Readers: the ground, both structure shaders,
the yard and yard ground, props, rocks (`painter_selector`, `lp_rock`), grass marks (each tuft's
tone steps its value), and plants: the tree block-in (crowns and limbs), the tree strokes, and the
scatter's bushes and leaf masses (`lp_plant`, `lp_plant_source`, `lp_plant_paint`). A plant reads the
field ONCE for the whole plant, around its foot, never where each leaf lies (read per leaf, a crown
showed the floor's ring straight up through the canopy as an orange column with vertical edges), and
from it finds its pool's SOURCE (`lp_plant_source`): the field's slope across 1.5 m either side of
the foot gives the direction; the field at the foot and 1.5 and 3 m toward the source, the strongest
of them and the slope there (a source's fall is close to linear from 1 at the source to 0 at its
reach) give the source's place and reach, 0.8 m above the foot (`LP_PLANT_REACH`, `LP_SRC_Y`,
`LP_PLANT_SLOPE`). The field holds no source list, and this needs none. A plant whose foot finds no
pool stays in the room's shade, as the ground under it does: plants and ground share one reach, and
no plant past it takes any warm colour (a tree between the eye and a fire, outside its reach, is a
shade-tone silhouette). Each point of the form then takes the light by its own 3D
distance d from that source, its height counted 1 / 1.6 (`LP_PLANT_RISE`), full inside 0.8 R and gone
by 1.4 R, R the source's reach (`LP_PLANT_FALL`): light flows radially up into a canopy as across the
floor, so the warmest masses sit low over the pool, a canopy top two crown-heights up is in the room's
shade, and a crown whose foot is outside the pool still lights where it overhangs it. How the
CROWN's normal turns to the source sets where on the paint's ramp it sits: the direction from the
centre of the crown's bounding ellipsoid (the tree row's texels 3 and 4, `crown_c` and `crown_r` in
`tree_pack.gd`; for a scatter bush its form centre, half its height over its foot) to the point, one
smooth normal for the whole crown, block-in and strokes alike, so each crown is one lit mass with
one soft terminator curving round it; a limb keeps its surface normal. Lit by each puff's own
normal, every puff carried its own terminator and overlapping puffs interleaved into a torn
patchwork; per lobe (a mass's form group) the lobes stood as separate warm islands; a quarter of the
puff's normal mixed into the crown's broke the one terminator again (home view, warm share 12.1 %
crown, 17.8 % lobe, 10.6 % mixed). The ramp's input is wrapped so a face side-on to a low fire stays warm: lit over a
cosine of -0.35..0.5, a narrow dusk band below it, the room's shade beyond (`LP_PLANT_WRAP`). Near the
source (inside 0.35..0.9 R) the far side keeps the dusk and the near side reaches the cream
(`LP_PLANT_NEAR`). No plant takes a rim: a rim reaching past the light lit bush edges 4 to 8 m out
over unlit ground. The paint (`lp_plant_paint`) is a ramp of four soft steps over that
light (`LP_PLANT_RAMP`): the room's shade on the plant's own colour with 0.4 of its chroma (the night
palettes paint foliage a deep blue that read royal blue at full chroma) so pool-own-hue keeps its share
of the hue; a blue-violet dusk, the palette's middle 0.18 toward the pool's lit colour (`LP_PLANT_DUSK`,
#6E528F under a campfire: the floor's pool-warmed middle read magenta on foliage); the pool's lit
colour as the floor's lit step takes it; and a cream nearest the flame (`LP_PLANT_CREAM`). Its value
moves the shade and dusk only a little and never below the room's shade, and a lighter top over an
underside at the room's shade gives a canopy outside every pool a form. The trees read it in their vertex
stage, where `MODEL_MATRIX` is the multimesh instance's transform (in light() it is the multimesh
node's, so every tree read the map origin): the block-in carries it to the fragment stage in one
`v_pool` varying (its instance and row share one flat vec2 to free the slot: the block-in sits at
the renderer's 32), and a stroke folds the paint into its flat colour. The bush reads it per
fragment from its instance origin (`f_lpo`). Under pools a plant's fragment holds the paint and
light() adds 1 for the key. Water
(room water, `painter/shaders/room_water.gdshaderinc`, the one path under `light_pool_on`: a dark
mirror, deep indigo-black glass darker than the shaded floor round it (OKLab L about 0.175 against
the shaded flagstones' 0.21 to 0.23), one flat plane with no darker centre; a thin lighter band along
its far shore mirrors the room's shade so the glass reads as a surface, never a hole; each light
source in reach shows in two parts: a short stroke of the source's own colour at full chroma, gold at
its root, rooted at the flame's mirror image when that falls on the water and else on the shore on
the source's side, pointing toward the viewer and gone within a third of the water's width; and where
the source's pool reaches the water, a soft glow in the pool's lit colour broken across the view into
two or three broad shapes stretched toward the viewer, fading with the pool across the water. With
the source off both are gone. The stroke's width and both parts' brightness sway on slow sines of 4.3
to 6 s; no outline moves. A thin wet line follows the shore, bright where a pool lights it and dim
elsewhere. The edge is the field's shore distance averaged over a ring of eight taps 0.45 m out,
starting 0.1 m inside the contour, a translucent wet band to 0.3 m and opaque past it, never the
depth buffer's cut with the coarse ground mesh, which draws a polygon. The sources are the light-pool
field's own (`LightPoolField.mirror_sources`, the eight largest, with a flame height per kind),
handed to the shared water material as `room_src` and `room_src_col` by PainterWater whenever the
field's `revision` moves; the water's heart and half-width come per fragment from its chords across
and along the view, since one material draws every body) and TokenToon read it too. A token on the painted ground under pools stands on a
soft contact ellipse on its collision box (as its pin's: a skinned model's mesh bounds are its rest
pose's and can sit metres off its body), turned with its body by the box's two half extents and its
yaw (`tok_body`), full inside 0.8 of the box and gone by 1.6 of it, so a long body is covered from
its front feet to its rear, and drawn on a box scaled to 0.7 for a small figure (`LP_TOK_SMALL`),
whose box is wider than its body; its centre leans 0.15 of the footprint radius (the box's smaller half
extent) away from the source that gives the most light at its feet, in pools and in shade. In a pool
it also casts a tongue about one footprint wide that starts at the contact's outer edge and runs 1.25
to 1.5 footprints beyond it away from that source (`LightPoolField.brightest`, not the nearest source
and not the field's summed slope; longer the farther it stands from the source), fading to nothing at
its tip (`PoolTokenShadows`, drawn in the ground's pools branch from `tok_cast`; the sheet's
`pool-token-contact` 0.85 and `pool-token-cast` 1.0 are their strengths, which a mood may soften).
Both take the floor toward one violet, the room's shade tone moved toward the hue
of the pool's own outer ring (`LP_TOK_VIOLET`), so a shadow reads as the pool's cool side, not flat
indigo; how far follows the floor's own light (`LP_TOK_DEPTH`): all the way to a step below the violet
in shade, half way in a bright pool, so the pool's colour glows through as a dusky rose and the
shadow is never the darkest mark in the pool. The engine's SSAO was tried on the room (radius 1, intensity 1.5) and changed nothing
visible: the painted shaders take no ambient light. A token is not repainted: light multiplies its
albedo, so it keeps its own hue (a red flower stays red, green leaves green). Outside every pool it
takes a dim key (0.3, a little indigo, lighter on top); in a pool a face turned toward the source
(the field's gradient, 37 degrees up) crosses one soft terminator into a lit step (1.15, warmed a
little toward the pool's colour) with a thin warm rim on its silhouette, and a face turned away
sinks toward the room's indigo; the palette's steps painted over the albedo would recolour a
token's identity colours and leave its form unlit. Under Painted and an enclosed mood the fire's clusters are pools of
kind `fire` and their omni lights stay hidden; under an open-sky mood the omni lights burn as in
Classic and no pool is laid (`FireLights.pools_wanted`). The fire's ember glow on the ground stays
its own either way.

An enclosed mood (`enclosed: 1` in the mood's `:world`) has no sun and no clock: the lint requires
exactly one `high` keyframe, `PainterSheet.clock_elevation` gives every reader its `key-el`,
`PainterScene` aims the key at `key-el` and `key-az` whatever the time of day and publishes a sun
weight of 0, so the fire's gate is open. `enclosed_provisional` is a provisional stand-in (a walled
stone room's dim indigo palette) for tests and captures, mapped from no preset.

**How a map is enclosed.** A level records it in its saved look: New map writes
`RenderStyle.enclosed_look()` (Painted, mood `RenderStyle.ENCLOSED_MOOD`, today
`enclosed_provisional`, the one name the real Interior and Underground moods replace) when the
picked biome is tagged `enclosed` (`AuthoringController._open_request`, `NewMap.is_enclosed_spec`).
`RenderStyle.resolve` keeps Painted in that mood whatever the preset and the Settings choice; an open
map's look is untouched. Play hides the time pebble (`PlayHud.set_time_shown`), the one control
that opens the Sun pane, so an enclosed map offers no clock and no sun.

**The void.** Under an enclosed mood there is no sky, no far ground and no backdrop, in the table
view and at the eye: `PainterScene._apply_env` sets `void_on` on `painter_sky.gdshader`, whose
background is then `void_color` (`PainterScene.VOID_COLOR`, sRGB (40, 32, 80): a deep indigo a step
LIGHTER than the rock's ink, so the ink slab is the darkest shape on screen and the board has a
silhouette; the mood's `sky` tone read as a black, 1.03:1 against the slab's side, and hid the
vignette) under a soft screen vignette: `VOID_VIGNETTE` (0.85, linear) of it taken away from 0.9 to
1.32 of the half diagonal (a smoothstep; the table view's board covers the frame out to about 1.0, so
a ramp from 0.45 had spent itself where the void shows, sRGB (13, 9, 30)), dithered by `VOID_DITHER`
against banding. The terrain's
skirt (TerrainSkirt) is hidden while the mood is enclosed and shown again under an open one
(`PainterSurfaces._sync_skirt`).

**The block's dark side.** Past the rock's top edge an enclosed map shows only ink and void: the rock
fill leaves a 0.5 m rim, so the block has an outer side face (about 3 m, at 14.5 to 14.74 m on a
15.24 m half extent) that the ground shader would draw as floor ground, a band of day-coloured
ashlar past the board's edge. `painter_ground_body`'s room branch draws that face (steep, facing out,
within `SIDE_REACH_M` 1.5 m of the edge) and the rim at its foot as `INK_COL * SIDE_DARK` (0.55),
a step darker than the top, on every side.

## Runtime

**Start-up.** `Root` calls `RenderStyle.start_warmup()` behind the title unless the Settings choice
is Classic. `PainterWarmup.start()` runs a lite pass on one coordinator thread: it loads the painter
scripts and the default sheet and compiles the shaders, with no sample meshes. Headless runs skip it
(`available()` is false).

**A level loads with the Painted style.** Every environment apply (level load, preset, sun,
rendering toggles, the Settings Look row) ends in `LevelEnvironmentManager._apply_render_style()`:

1. `get_render_style()` calls `RenderStyle.resolve(look, preset)` and gets `{"style", "sheet",
   "mood"}`. Under Classic it releases anything painted and publishes `{}`.
2. `_painter_warm()` asks `PainterWarmup.request()` for a full run over the level's world: one tiny
   mesh per shader and vertex layout, built on worker threads so the pipelines compile there. Until
   `is_ready()`, `_hold_for_warmup()` polls once a frame and `painter_pending()` keeps the level
   loader's overlay up; the look does not change meanwhile.
3. `PainterScene.take(env, sun, sheet, mood, elevation)` takes the light; `_attach_air()` installs
   `PainterAir` in the WorldEnvironment's compositor; `_draw_life()` places `PainterLife`.
4. `_publish_painted({"sheet", "mood", "elevation"})` sets the painted flags of `TokenGhost` and
   `FireVariants`, points `PainterSurfaces.attach()` at the current map container and emits
   `painted_look_changed`.
5. `PainterSurfaces._on_look_changed` calls `paint(LevelMap, state)`. On a new map it binds the
   terrain's and the scatters' signals and builds the zone maps whole; then, every time, it swaps the
   scatter's materials for stand-ins (`_paint_species`), re-tones (`_retone`), paints the trees
   (`PainterTrees`), syncs the grass marks, and calls `paint` on `PainterGlbMap`, `PainterBuildings`,
   `PainterVillage`, the contact field (`PainterOcclusion.bind`, `retone`) and `PainterWater`.
   On a map whose base ground states its paint (an indoor floor), the sheet it hands on is the
   floor's own (`PainterSheet.floor_id`, `core@<surface>`): its `stone` role is pulled most of the
   way to a darker, grayer stone of the floor's tone, so the scatter's rocks on that map, and every
   other reader of the role, follow the floor; an outdoor map keeps the
   sheet as it is.
6. `PainterTrees` lists the wanted rows (`PainterTreeRows`), grows them on `WorkerThreadPool` in
   chunks of 12 nearest the camera first, and installs them on the main thread about 2 ms a frame.
   The tree tables follow on a worker; the contact field is rebuilt once the trees report `changed`.

A new sun elevation or mood takes the same path: the state changes, `paint()` finds the map already
painted and re-tones. Leaving Painted publishes `{}`: `PainterSurfaces.release()` releases every host
and restores every material, and `PainterScene.release()` restores the light.

**The author edits the terrain.** `AuthoredTerrain.ground_edited(rect)` merges the rect into a dirty
rect and queues one `_rebuild_zone()` a frame (every third frame while a stroke is held,
`ZONE_HELD_EVERY`). That call:

- syncs the shading field (`PainterGroundField.sync`) and the bank map;
- updates the zone maps: the rect at once when small, on a worker when it reaches
  `ASYNC_SAMPLES`, a whole build on a worker when the plan changed or the rect covers half the grid;
  a held paint stroke on the terraforming core reads the derive's held surfaces;
- rebinds the path surfaces and slot map (`PainterGroundPaths.bind`) only when the painted surfaces
  changed, and re-tones the ground when the path or cliff surfaces did.

The same signal tells the contact field and, within 8 samples of water, `PainterWaterField`, which
merges a burst of edits and redoes its rect once the burst pauses (at most every four frames). A
chunk or skirt built later is dressed on `child_entered_tree`.

**The author edits water.** On a document map `AuthoredWater.refreshed` makes `PainterWaterField`
compare each body's signature and redo the rects of changed bodies, then rebuild its mesh; rects of
4096 samples or more, and every flush during a held stroke, run on a worker and land a few frames
later. On a terraforming-core map `TerraBridge.land` calls `follow()` on its water view instead
(`TerraWaterView`, which `PainterWaterField` implements): the moved tiles are redone on a worker; a
held landing lands in its own frame with the ground (the lockstep: `TerraWaterLive`'s Joiner calls
the view's `join()`); new water rises over time (`PainterWaterArrival`) and a new fall's pour
is eased on screen (`PainterFallLanding`).

**Scatter and structures change.** `AuthoredScatter.cells_applied` re-runs the stand-in and grass
passes only when the resolved species changed, and hands the landed cells to
`PainterTrees.sync_cells`; a moved tree keeps its old drawing until its replacement has grown
(`PainterTreeSettle` eases the change). A structure node added under `AuthoredStructures` is dressed
by `PainterBuildings` (with `PainterMannerHost` when procgen has manner records for it) and queues
the contact field.

## Switches

Static flags (process-wide) and instance flags in `painter/` that render jobs, measurements and
tests set; nothing in a shipped build sets them. The look's own switches, which stay, are in
"Current path" at the top. A host reads these when it dresses or makes a material, so change one,
then `release()` and `paint()` again. `PainterStateReset` restores the shared water materials, the
fire and token flags, `RenderStyle.choice` and the other process-wide state before every test script.

| Switch | Default | When off (or the other value) |
|--------|---------|-------------------------------|
| `PainterLife.clock_override` | -1.0 | A value of 0 or more pins the life's clock (films) |
| `PainterWarmup.worker_count` | 0 | 0 picks from the processor count; probes set a count |
| `PainterOcclusion.ground_on`, `base_on` (instance) | true | No contact pools and seams; no darker base on trunks, rocks and logs |
| `PainterWaterPack.verify` | false | True compares every band with a whole pack (`checked`, `mismatches`) |
| `PainterFallLanding.pour_s` | 0.45 | Seconds from a fall's landing to the front reaching its foot |
| `PainterFallLanding.lip_speed` | `LIP_SPEED` (0.75) | The pour front's speed at the lip |

## Verification

- **Unit tests** (`tests/unit/`). Look and light: `test_render_style.gd`, `test_painter_sheet.gd`, `test_painter_realm_clock.gd`,
  `test_painter_scene.gd`, `test_painter_life.gd`, `test_painter_warmup.gd`, `test_painter_baked.gd`,
  `test_painter_test_isolation.gd`, `test_boot_graph.gd`.
- Ground and surfaces: `test_painter_surfaces.gd`, `test_painter_ground_siblings.gd`,
  `test_painter_ground_paths.gd`, `test_painter_path_first.gd`, `test_painter_wall_path.gd`,
  `test_ground_zone_maps.gd` (partial equals whole), `test_ground_zone_worker.gd`,
  `test_painter_bank_map.gd`, `test_painter_grass_marks.gd`, `test_painter_flowers.gd`,
  `test_painter_fields.gd`, `test_painter_coverage.gd`, `test_painter_edit_hitch2.gd`,
  `test_painter_land_frame.gd`.
- Contact field: `test_painter_occlusion.gd`, `test_painter_dabs.gd`, `test_painter_bush_contact.gd`.
- Light pools and enclosed moods: `test_light_pool_field.gd` (the raster, partial updates, what is
  published, every reading shader compiles), `test_painter_enclosed.gd` (the fixed key, no clock).
- Trees: `test_painter_trees.gd`, `test_painter_trees_cpu.gd`, `test_painter_trees_cull.gd`,
  `test_painter_trees_draw.gd`, `test_painter_tree_fast.gd`, `test_painter_tree_wood.gd`,
  `test_painter_conifer_variants.gd`, `test_painter_fire.gd` (terrain events).
- Structures and villages: `test_painter_buildings.gd`, `test_painter_manner.gd`,
  `test_painter_snow_tops.gd`, `test_painter_village.gd`.
- Water: `test_painter_water.gd`, `test_painter_water_landing.gd`, `test_painter_held_stroke.gd`,
  with `test_water_tiles.gd`, `test_terra_water_follow.gd` and `test_terra_water_arrival.gd` for the
  terraforming-core path. GLB maps: `test_painter_glb_map.gd`, `test_painter_glb_roles.gd`.
- **Render jobs and probes** (`tools/render_jobs/`): `jobs/water_field_falls.json` (the field
  surface at five falls, with a seam metric; `JOBS.md`); the probes `probes/water_field.gd` and
  `probes/water.gd` (painted water), `probes/atmo.gd` (the air pass against other atmospheres).
- **Numbers:** [../history/performance_log.md](../history/performance_log.md) "Painted vs Classic after the 2026-11-15 night
  merges", "Painted forest cost", "Painted water" and "The painted look after a water or height edit".
- **Lint:** `painter/` is in the gate's `gdlint` line (`autoloads/ scenes/ utils/ resources/
  painter/ themes/ tools/ tests/unit/`), and `painter/` is under the 1000-code-line cap.

## History

The build log of the Painted look, in the order it was written, is in `docs/history/painter_log.md`. It records each round's work, including choices later replaced; where it disagrees with this page or the code, they are right.
