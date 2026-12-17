# System docs

One document per system, each the single home for that system's map (which files and classes
make it up) and its model (the rules, constants and invariants the code keeps). `ARCHITECTURE.md`
keeps one paragraph and a link per system, so a reader coming from the architecture overview
finds the system by name and follows the link; `AGENTS.md` holds rules and pointers and never a
system's map. When a change touches one of these systems, the system doc is what gets updated;
the paragraph in `ARCHITECTURE.md` changes only when the system's one-paragraph description or
its main classes change.

Every system doc follows the same headings, in this order:

1. `# <System>`, then one paragraph of purpose that states the visual or authoring bar the
   system is judged against.
2. `## Map`: a table of file, class and role. Every file the system owns or materially extends.
3. `## Model`: the rules, constants and invariants, with the measured numbers that justify them.
4. `## Runtime`: nodes, meshes, shaders and the load path; what every peer builds from the
   document.
5. `## Authoring`: the editor API, the tools that call it, undo and erase.
6. `## Verification`: unit tests by file, render jobs by name, and the `PERFORMANCE.md` sections
   that pin the system's numbers, as relative links (`../PERFORMANCE.md`).
7. `## Open work`: one line pointing at `../MAP_AUTHORING.md` "Open work". The hub owns the
   list; a system doc never duplicates it.
8. `## History`: one line per phase, with the commit hashes.

A system with more than one route through the code (a live route, a fallback, a switch) opens
with a `## Current path` block directly under its title: what runs, in call order; each fallback
and where its condition is tested; the switches that stay, with their defaults; and what the page
describes further down that no longer runs.

Documents here:

- [water.md](water.md): the water model and flow bake, authored water at runtime, carving and
  wet dressing, rivers and ponds past the map edge.
- [water_field.md](water_field.md): the water field, one water height per 0.25 m sample derived
  from the document (rules mode), its dirty-rect rebuild, its events for validation. The Painted
  look draws its water surface from it (`PainterWaterField`, [water.md](water.md) "Current path").
- [wind.md](wind.md): the global wind every moving thing reads: the `WindState` model, shader
  globals, weather and structure consumers, play-together sync, and the design it was built from.
- [waterfalls.md](waterfalls.md): the fall-or-riffle rule, the plan-time lips and set-back, the
  fall carve, the curtain / foam ring / mist mesh and shader, the fall material.
- [crossings.md](crossings.md): plank bridges, stepping stones, stone arches and fords,
  including the refusal by a waterfall and the per-crossing rebuild cache.
- [structures.md](structures.md): buildings as a library recipe plus footprint, seed and params
  (`Structure`, the `structures.json` entry, validation, the live edit, the fingerprint key), the
  build through the procgen module, the recipes as a library kind, the Building tool and editing a
  building. Walls and fences are in `walls.md`.
- [villages.md](villages.md): the design for lived-in villages and streets (props, settlement kits, the
  derived `Settlement` layer, dressing gestures, phases) and, in sections 7 to 14, what is built: the
  Village tool, plazas, fields, bridges, boundary walls and gates, and touchable furnishings (piece
  homes, the Swap / Back / Remove buttons, the canopy cut).
- [settlements.md](settlements.md): the as-built settlement record, the derived layer, Dress and the
  ground (villages phases 1 and 2).
- [walls.md](walls.md): walls, fences and the street `row` kind: `Wall`, `WallGeometry`, `AuthoredWalls`
  and the Wall tool.
- [rooms.md](rooms.md): the enclosed floor: the rock block, the room plan (rooms, corridors,
  doorways) and the room cut, `RoomPlan`, `RoomCarve`, `RoomGround`, `MapRoomIO` and `RoomEditor`.
- [procgen.md](procgen.md): the shared procgen module (a git submodule shared with plantgen): the
  node-graph document, evaluator, generator nodes and meshers, and how tt-sim uses them.
- [structure_performance.md](structure_performance.md): what building, placing and drawing structures
  costs, measured 2026-10-30.
- [eye_view.md](eye_view.md): the street-level eye view: the walking camera, its painted sky and
  map-scaled fog (`EyeSky`, `StreetSkyLook`), the rim past the map edge (`EyeRim`), the near-eye canopy
  (`EyeCanopy`), the entry glide (`EyeGlide`), the skirt hold and the street hint row.
- [landforms.md](landforms.md): the starting landforms a new map opens with (Valley, Hilltop,
  Terraces, Lakeshore, Gorge): the seeded frame, the shared steps, each recipe, the stage and
  the open path.
- [palette.md](palette.md): the palette the libraries serve (`PaletteLibrary`): validation, read access,
  `resolve()`, serving and adapting maps.
- [library.md](library.md): the content library (a data-only folder of GLBs, catalog and biome
  definitions compiled into the palette form): ids, reader, compiler, registry, the developer
  path, the parity proof against a plantgen package.
- [biome_designer.md](biome_designer.md): the biome designer (step S8a): the draft model with undo, the
  asset query, the proving ground, partial scatter regeneration, the panels, the title entry and the
  render jobs.
- [ground_clipmap.md](ground_clipmap.md): the camera-following bake of the composited ground
  (`GroundClipmap`, `GroundClipmapPlan`): levels, windows, strips, edits, fallbacks, the Ground
  detail setting and what it costs.
- [graphics_quality.md](graphics_quality.md): the Quality presets in Settings > Graphics
  (`QualityPreset`: High, Low, Lowest over four existing rows, Custom), the first-run pick behind
  the title (`QualityAuto`, `QualityBench`, its flag) and Eye view smoothing.
- [map_document.md](map_document.md): `map.ttmap` (`MapDocument`, `MapDocumentIO`), levels
  with `map.glb`, `map.ttmap` or both, the play-time load and map downloads.
- [scatter.md](scatter.md): the scatter generator (region independence, thinning, density
  response, clumps) and authored scatter (per-cell builds, worker regeneration, warm-up).
- [authored_terrain.md](authored_terrain.md): the ground of a map without `map.glb`: chunks,
  collision, ground layers, the self-dressing rules, height and ground refresh calls.
- [terraform.md](terraform.md): the terraforming core, the ground truth of authoring on every map
  with a terrain section: `TerraDerive`'s primitives, grid, stage chain over dirty tiles, portable
  maths, the session, the bridge into the document, the editor's routes, and the tests that hold
  it to update equals build and one golden on every platform.
- [lazy_loading.md](lazy_loading.md): how a class is loaded on first use without losing its type.
- [authoring.md](authoring.md): authoring mode (entry, controller, new maps, save, autosave,
  undo) and the brushes (mask, Paint and Sculpt strokes, flush, history).
- [fire.md](fire.md): the persistent ground fire: the plan (FireFires, the lattice, the per-fire
  seed, the sorted splat, `plan_digest`), the stroke path and its worker, the shipped fire and
  smoke books and their lifecycle, the flames, the ground's sim bake, the smoke and the lights.
- [token_toon.md](token_toon.md): the painted look of pack tokens (`TokenToon`, Settings >
  Graphics > Token shading): the per-material swap, the bands and per-source shade tint, the
  hidden fade, the ghost, the warm-up, the captures and the numbers.
- [characters.md](characters.md): token figures rebuilt from a recipe on one driver body (the
  `driver-slice` spike), the garment pipeline in `tools/character_pipeline/` (build, QA gate,
  template) and the live loop that shows a Blender save on every body family.
- [painter.md](painter.md): the painted look (`RenderStyle`, Settings > Graphics > Look, the
  level's `look` field): the sheet and its moods keyed by sun elevation (`PainterSheet`), the
  scene host that owns the light under Painted (`PainterScene`), the preset-to-mood table, how to
  add a mood. Its build log, history only, is [../history/painter_log.md](../history/painter_log.md).

The last five were moved out of `AGENTS.md` Key Conventions on 2026-10-09 and are first cuts:
they hold the map and the rules, use only the headings they have content for, and leave the
long form in their `ARCHITECTURE.md` sections until that is migrated here.
