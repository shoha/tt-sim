# Glossary

The words this project uses in its code, comments and docs, with the class or file where each
lives. Three groups: the product (what players and the GM see), the world and its generators
(maps, terrain, water, plants, buildings), and the workflow (how changes are made and checked).
Terms are alphabetical inside each group. For where a whole system lives, see
[systems/README.md](systems/README.md).

## The product

- **Classic, Painted**: see "Painted" in the next group.
- **Collections**: the player-facing name for content libraries, shown in the Collections manager
  on the title screen. Code, files and docs say "library", because "library" in the UI already
  means the list of saved maps. The word is one constant, `LibraryNames.TITLE_SINGULAR` /
  `TITLE_PLURAL`; the manager is `LibraryManager` (`scenes/ui/library_manager/`). See
  `docs/UI_SYSTEMS.md` "Collections Manager".
- **Eye view**: the street-level view in play. V or F9 (or tilting past home) glides the camera
  down to a walking eye at 1.6 m; WASD walks. `EyeView` (`scenes/states/playing/eye_view.gd`) with
  `EyeSky`, `EyeRim`, `EyeCanopy` and `EyeGlide`; `docs/systems/eye_view.md`.
- **Game**: in code, the play side of a session. `GameState` (autoload) is the authoritative state
  of tokens and permissions at the table; `host_game()` and `join_game()` on `NetworkManager` start
  a session.
- **GM**: the game master. The host is always the GM (`PlayerRole.GM`); other peers join as
  players. See `docs/NETWORKING.md` "Player Roles".
- **Keeper**: `SessionKeeper` (`scenes/session_keeper.gd`), which saves a hosted session to its
  session file (`SessionFile`) so the GM can end it and resume it later with the same shelf, each
  map's kept state, the party and the live terrain edits. Host only.
- **Level**: a saved map as the code knows it: a folder under `user://levels/` holding
  `level.json` (`LevelData`) and `map.glb`, `map.ttmap` or both. `LevelManager` (autoload) reads
  and writes them. Players see levels as maps.
- **Library**: (1) a content library, a data-only folder of GLBs, a catalog, biome-defs and
  surfaces that compiles to the palette (`LibraryRegistry`, `LibraryReader`, `utils/library/`;
  `docs/systems/library.md`); (2) in the UI, the list of saved maps on the title screen. Players
  call (1) Collections.
- **Live edit**: a GM's change to the map during play (terrain, water, fire, a bridge), sent to
  every peer as one encoded op and applied through the same editor call the host's redo uses, so
  every peer's document ends identical. `LiveEditCodec`.
- **Lobby**: the Steam lobby a hosted session runs in (`NetworkManager._on_lobby_joined()`). The
  room replaced the older lobby screens; the word now means only the Steam object.
- **Party**: the players' avatars and the control grants that make each one a player's, kept by
  session rather than by map, so they follow the table from map to map. `SessionParty`
  (`autoloads/session_party.gd`, a child of `SessionChannel`).
- **Proving ground**: the fixed 150 ft test map the biome designer judges a biome on (a slope dome,
  a ridge, a path band and other features at full density with one seed). `ProvingGround`
  (`utils/proving_ground.gd`); `docs/systems/biome_designer.md`.
- **Room**: a hosted session with no map out: everyone is connected and the GM picks the next map.
  Root's `State.ROOM`, drawn by `RoomScreen`; during play the same panel is the room drawer
  (`RoomDrawer`, Tab). The session itself is `SessionChannel` (`NetworkManager.session`).
- **Set out**: to put a shelf map on the table, from the room or by moving the table.
  `TableMover.set_out(key)` and `request_move(key)` (`scenes/table_mover.gd`).
- **Shelf**: the session's list of maps, each a MapRef keyed by `SessionChannel.ref_key()`. The GM
  adds maps with Add a map; clients prefetch shelf maps in the background (`SessionPrefetch`).
- **Table**: the map currently out in a session, and the play scene that shows it.
  `LevelPlayController` (`scenes/states/playing/level_play_controller.gd`) loads and runs it inside
  `GameMap`; Root's `State.PLAYING`. Each map's session state (tokens, look) is kept per shelf key in
  `TableStates` when the table moves on.

## The world and its generators

- **Biome**: a kind of place (savanna, forest and so on) defined by a library's biome-def: which
  plants scatter where, and the ground look. Painted onto a map with the biome brush.
- **Biome-def**: a library's JSON definition of one biome (scatter rules, seasons, ground),
  compiled into the palette by `BiomeCompiler` and read by `LibraryReader`; edited in the biome
  designer (`BiomeDesignerModel`). `docs/systems/library.md`, `docs/systems/biome_designer.md`.
- **Clipmap**: the camera-following bake of the composited ground into nested texture levels, so
  near ground is sharp and far ground is cheap. `GroundClipmap` (`scenes/terrain/ground_clipmap.gd`)
  and `GroundClipmapPlan`; `docs/systems/ground_clipmap.md`.
- **Crossing**: an authored way over water between two bank anchors: a plank footbridge, stepping
  stones, a stone arch or a ford. Stored as a small record (`Crossing`, `resources/crossing.gd`) and
  built by every peer. `docs/systems/crossings.md`.
- **Derive**: the terraforming core's computation of every per-sample array of a map (heights,
  water levels, slope, distances, ground classes) from its ordered list of primitives, by a fixed
  chain of stages. `derive()` covers what pending edits dirtied, `derive_full()` the whole map;
  both give the same bits. `TerraDerive` (C++, `native/src/terra_derive.h`).
- **Dressing**: detail the world adds by rule rather than by hand. The wet dressing (water bed and
  wet shore along water, `WaterDressing`), a settlement's props (`SettlementPlan`, Dress), and a
  building's props (`StructureDressing`).
- **Fingerprint**: a comparable summary of a built map, rounded to 1 mm, that two peers compare to
  prove they built the same map from the same `map.ttmap`. `MapFingerprint`
  (`tests/unit/map_fingerprint.gd`, a test oracle: only tests and the net scenarios use it).
- **Hang**: water that stands over lower ground before a fall forms there; the water field reads
  the drop from the wet surface to the neighbor's ground as a steep face. `WaterFieldHang`
  (`utils/water/water_field_hang.gd`). In render jobs, HANG is a run the frame watchdog killed.
- **Held**: the state of a gesture while the mouse button is still down (a stroke, a river being
  drawn). The terraforming core derives held frames as a preview with rules of their own, and the
  release lands the final edit. `TerraBridge.held`, `docs/systems/terraform.md`.
- **Kind**: a registered type of terrain primitive (plane, hill, ridge, stroke, river, pond, path,
  wall, paint, sculpt, terrace, level), each with an id, a stage and a data layout, declared once in C++
  (`native/src/kinds/`) and once in GDScript (`utils/terraform/kinds/`). Library assets and
  structures also have kinds, and a wall's `row` kind is a street.
- **Landform**: the starting shape a new map opens with (Valley, Hilltop, Terraces, Lakeshore,
  Gorge), built from seeded recipes. `StartingLandform`, `LandformRecipes`
  (`utils/landform_*.gd`); `docs/systems/landforms.md`.
- **Landing**: the moment an edit's derive finishes and its result is applied to the ground,
  water and collision. Do, undo, redo and a peer's live op share one queue of landings, each
  applied in order. `TerraEditor` (`scenes/states/authoring/terra_editor.gd`). A waterfall also
  "lands" when its foot settles (`painter/painter_fall_landing.gd`).
- **Map document**: everything authored for one level, saved as `map.ttmap` (a ZIP beside
  `level.json`): heights, masks, scatter rows, water, crossings, walls, structures, settlements and
  the terrain section. `MapDocument` (`resources/map_document.gd`) and `MapDocumentIO`;
  `docs/systems/map_document.md`.
- **Marks**: per-sample channels of the water field that tell the Painted water shader how to draw
  a sample (film water a dug bed no longer holds, the thin water a bank sheds). `WaterFieldMarks`
  (`utils/water/water_field_marks.gd`); `docs/systems/water_field.md`.
- **Mood, sheet**: a sheet is the Painted look's set of colors and light for a map; a mood is one
  variant of a sheet keyed by sun elevation and environment preset. `PainterSheet`
  (`painter/sheet.gd`), `RenderStyle.MOOD_FOR_PRESET`; `docs/systems/painter.md`.
- **Painted, Classic, painter**: the two looks a map can be drawn in. Painted is the default: the
  painter (`painter/`, `PainterScene`) owns the light and draws ground, water, plants and buildings
  in a painterly style. Classic is the older look and stays selectable in Settings > Graphics >
  Look. A peer's choice is local; only a level's `look` field travels. `RenderStyle`
  (`painter/render_style.gd`).
- **Palette**: the compiled, validated form of the enabled libraries that scatter, ground, water
  and fire read: assets, biomes and surfaces by id. `PaletteLibrary` (`utils/palette/palette_library.gd`);
  `docs/systems/palette.md`.
- **Ports**: the decisions at a drawn river's ends near other water (join, inflow, fall into, or a
  flagged hint). `WaterPorts.end_decision` (`utils/water/water_ports.gd`).
- **Primitive**: one typed item of a map's terrain list (a plane, a hill, a ridge, a sculpt
  stroke, a river, a pond, a path, a wall, a paint coat). The terrain is the ordered list; erasing
  removes the primitive. `TerraDoc`, `docs/systems/terraform.md` "Primitives".
- **Rows**: flat float arrays, one fixed-size row per instance (position, rotation, scale;
  `MapDocument.ROW_STRIDE`), the form scatter and props are stored and rebuilt in. `ScatterRows`,
  `PropRows`, `MapRowsCodec`.
- **Scatter**: the placement of plants and rocks over a map from the biome rules, per 10 m cell,
  regenerated after edits. `ScatterGenerator` (and its native twin), `AuthoredScatter`;
  `docs/systems/scatter.md`.
- **Settlement**: one dressed street or village: a settlement kit, a seed, richness and busyness,
  and the street it dresses. Its props are never stored; `SettlementPlan` derives them on every
  peer. `Settlement` (`resources/settlement.gd`); `docs/systems/settlements.md`,
  `docs/systems/villages.md`.
- **Surface**: a PBR material set (ground textures) a library ships and the ground paints with.
  `SurfaceStore` (`utils/library/surface_store.gd`).
- **Terra**: short for the terraforming core, which makes a map's terrain an ordered list of
  primitives and derives everything else from it. `TerraCore` (GDScript entry,
  `utils/terraform/terra_core.gd`), `TerraDerive` (C++), `TerraSession` (attaches it to a loaded
  map), `TerraBridge` (writes the derive into the map document). Every map with a terrain
  section runs on it while the native library is present. `docs/systems/terraform.md`.

## The workflow

- **Bridge**: (1) the validation bridge, a TCP server inside a running game for clicks, keys,
  screenshots and `game_eval`, started with `-- --validation-bridge` (`addons/validation_bridge/`,
  loaded by `autoloads/validation_bridge_loader.gd`; the MCP server is `tools/mcp/`); (2) in
  terraforming, `TerraBridge`, which writes the derived terrain into the map document.
- **Card**: a named unit of work, one change with its own branch or commits. Card names appear in
  code comments and docs ("card river-curtain") so a reader can find the commit and its notes; the
  cards themselves are tracked outside this repository.
- **Digest fixture**: a file in `tests/fixtures/` holding hashes of generated output (meshes,
  terrain arrays, tree shapes) that a test compares a fresh build against, for example
  `terra_corpus_digests.json`, `structure_digests.txt`, `painter_tree_digests.json`. A deliberate
  output change regenerates the fixture; an accidental one fails the test.
- **Gate**: the pre-push gate: whole-tree `gdlint`, the compile check (`--quit-after 1`) and the
  full sharded GUT run. All three must pass before a push to main or a tag; CI runs the same
  checks. `CLAUDE.md` "Pre-Push Gate".
- **Golden**: a frozen reference output a test must match exactly, often across platforms:
  `tests/fixtures/library_core_golden.json` (the shipped core library against its package route),
  `test_terra_golden.gd` (the terrain derive on every platform CI builds).
- **Lane**: a lock that lets only one Godot run at a time use a shared machine resource (the GPU,
  fixed ports, the shared user folder): render jobs, the bridge, network scenarios and timing runs
  take it; headless runs in a checkout with its own user folder do not. `CLAUDE.md` "Pre-Push
  Gate".
- **Look-pending**: a marker in a commit message for a change to how something looks that still
  awaits the owner's visual review. Release preparation checks that none is open.
- **Phase**: a numbered stage of a multi-step system plan ("phase 4b", "P4-3", "until phase 7
  removes it"), defined in that system's doc, for example `docs/systems/terraform.md`,
  `docs/systems/wind.md`, `docs/systems/villages.md`.
- **Pin**: the `procgen` submodule commit tt-sim records; moving it updates the shared module, with
  its digest fixtures and the gate. Structure "pins" (`StructurePlacement.pin_plan`, `pins.txt`) are
  related: recorded plans of the starter structures that their digests are checked against.
- **Probe**: a small script that measures or checks one thing in a run, usually a render job's
  probe in `tools/render_jobs/probes/`.
- **Render job**: a JSON job that drives the real game in a window (open a map, paint, move the
  camera), saves PNG captures and quits by itself. `tools/render_jobs/` (`run.gd`, `jobs/`,
  `README.md`).
- **S-steps**: numbered steps of a larger plan, such as the content library's S1 to S12 or the
  structures' S1 to S5, named in each system doc's opening (`docs/systems/library.md`,
  `docs/systems/structures.md`).
- **Shard**: one of the parallel Godot processes the gate's test run is split into.
  `tools/gut_shards.gd` deals scripts longest first by the weights in `tests/gut_times.json` and
  keeps each shard's log under `user://gut_shards/`.
- **Spike**: a throwaway branch or prototype that tests an approach before it is built properly;
  production code often names the spike it came from (`TerraDerive` was moved from a spike).
- **Tier**: in CI, the build tier `.github/workflows/build.yml` picks: verify (a push to main),
  full (nightly or manual) or publish (a `v*` tag). See `AGENTS.md` "CI/CD". The graphics Quality
  presets (`QualityPreset`) are also called tiers.
