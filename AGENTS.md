# TTSim – Agent Quick Reference

**TTSim** is a Godot 4.7 tabletop simulator (GDScript). This file helps AI agents understand the project quickly.

**Before editing or committing, read [CLAUDE.md](CLAUDE.md)** (any harness, not only Claude Code): the
file editing rules (CRLF working copies, `.uid` sidecars), the Godot CLI forms and the
**Pre-Push Gate**, which is required before every push. This file is long; read the section
you need rather than all of it.

## Essential Reading

| Document | Purpose |
|----------|---------|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Project structure, state management, autoloads, systems |
| [docs/README.md](docs/README.md) | Quick start, common API usage |
| [docs/THEME_GUIDE.md](docs/THEME_GUIDE.md) | UI theme variants, typography, colors |
| [docs/UI_SYSTEMS.md](docs/UI_SYSTEMS.md) | UIManager, dialogs, toasts, overlays |
| [docs/ASSET_MANAGEMENT.md](docs/ASSET_MANAGEMENT.md) | Asset packs, model loading, caching |
| [docs/ASSET_PIPELINE.md](docs/ASSET_PIPELINE.md) | Contract with the Blender producers (terrain-paint; treecube's palette sections are historical since 2026-10-25) and the palette form plantgen's core library is compiled to: GLB names, extras, attributes, materials, budgets, round-trip checks |
| [docs/MAP_AUTHORING.md](docs/MAP_AUTHORING.md) | In-game map authoring hub: decisions, where each system is documented, verification status, open work, roadmap |
| [docs/systems/](docs/systems/README.md) | One doc per system (water, waterfalls, crossings, starting landforms, palette, map document, scatter, authored terrain, authoring): the single home for a system's map and model, runtime, authoring, verification, history |
| [docs/SOUND_EFFECTS.md](docs/SOUND_EFFECTS.md) | Audio files, wiring, normalization, adding new sounds |
| [docs/NETWORKING.md](docs/NETWORKING.md) | Multiplayer, Steam networking, state sync |
| [docs/lighting-and-environment.md](docs/lighting-and-environment.md) | Environment presets, map defaults, sky, in-game editing |
| [docs/CONVENTIONS.md](docs/CONVENTIONS.md) | RPC patterns, signal cleanup, token hierarchy, camera, settings, gotchas |

## Tech Stack

- **Engine**: Godot 4.7
- **Language**: GDScript
- **Physics**: Jolt Physics
- **Renderer**: Forward Plus
- **Networking**: GodotSteam (SteamMultiplayerPeer, Steam Lobbies)

## Key Conventions

- **American English** – Code, comments, docs and UI text are in American English (color, center, meter, gray, license, -ize). The repo was converted on 2026-12-14. These stayed as they were: content IDs and data vocabulary that saved maps and libraries refer to (`labourer_man`, `paving_kerb`, `harbour_town`, `foot_centre`, `id_greyscale`, the stone tone `"grey"`, the ground role `"kerb"`, the rule slot `plaza.centre`), names shared with the procgen submodule, verbatim third-party license texts and third-party add-ons. Keys from saved files that were renamed are still read under their old spelling: an avatar recipe's `colours` (`AvatarRecipe.with_current_keys`), a biome rule's `keep_colour` (`LibraryReader.with_current_keys`), a tree species' `vigour`, and a garment's `colour` property
- **EventBus** – `EventBus` is a small autoload with cross-system signals (`pause_requested`, `state_changed`, `player_disconnected`, etc.). Use it only for signals that genuinely span system boundaries. Prefer direct signal connections for parent-child communication and autoload services for global operations
- **State stack** – Root manages states: `change_state()`, `push_state()`, `pop_state()`
- **Camera rig** – The view is the viewer's own (never synced): `CameraController` holds the home basis, `CameraView` owns snap yaw (45 + 90k, about the ground point under the screen center) and pitch (21.6 home to 90 top-down), the sun stays fixed in the world, and the pure maths is `CameraRig` / `CameraYaw` / `CameraPitch` (`utils/`). Q / E turn the view with no brush out (Alt + Q / E under a brush; `[` `]` are always brush size), Alt + left drag tilts and orbits, O toggles top-down, Home resets. Above 55 degrees pitch every token wears a 44 px picture pin (`TokenMarkers`). Rules, sizes and the foliage-shadow traps (`IN_SHADOW_PASS`, sun cascade blending) are in `docs/CONVENTIONS.md` "Camera System". Street level is built: `EyeView` (V, F9 or a tilt past home glides down to a walking perspective eye at 1.6 m, WASD walks, the wheel is the lens; `EyeSky`, `EyeRim`, `EyeCanopy`, `EyeGlide`), a play view only (authoring is orbit-only); its map and model are `docs/systems/eye_view.md`
- **Same-version gate** – Joining requires exactly the host's game version (`UpdateVersion.get_current()`). The host publishes it as Steam lobby data `"tt_version"`; the client refuses a mismatch in `NetworkManager._on_lobby_joined()` before connecting, and the host re-checks the `"version"` in each client's player info and rejects with `_rpc_version_rejected` plus a delayed disconnect. The network protocol (`VersionGate.PROTOCOL`, lobby `"tt_protocol"`, player info `"protocol"`) is checked beside it, so two dev builds of one version with different wire formats are refused: bump it in any change to an RPC or a message layout. Decisions live in `VersionGate` (`utils/version_gate.gd`); see `docs/NETWORKING.md` Same-version gate
- **Level list flow** – `TitleScreen`'s `LevelGrid.provider` (default `LevelManager.get_saved_levels`) supplies the `level_info` Dictionaries behind every card. Picking one and pressing Host/Join/Play Solo emits `host_game_requested`/`play_solo_requested(level_info)`; `Root` (Host: its `SessionFlow`, `scenes/session_flow.gd`) loads it with `LevelManager.load_level()` into `Root.pending_level` through `SessionFlow.host_session(level)` (ROOM once hosting; a session is a room first, see `docs/NETWORKING.md` "Sessions: the room and the table") or before `change_state(PLAYING)`. There is no Change map in the pause menu or the room: the room's Add a map opens `LevelPickerDialog`, and the table moves between shelf maps through Root's `TableMover` (`set_out(key)`, `request_move(key)`, Root's `return_to_room()`: the notice every peer sees (a move asks nothing and keeps the table), each map's session state laid over it when it is set out again, and Save into map and Discard changes on a changed map's shelf row; NETWORKING.md "Table moves"). `LevelManager.save_thumbnail(level_data, image)` writes a 320x180 PNG beside `level.json` (fit via `LevelThumbnail.fit()`); `rename_level()` and `duplicate_level()` back the card's overflow menu
- **Static classes** – `Constants`, `Paths`, `NodeUtils`, `TokenPermissions`, `SerializationUtils`, `EnvironmentPresets`, `ScaleUtils`, and `MapOverlayUtils` are `class_name` scripts (not autoloads). They provide globally accessible constants and static utility functions without a Node in the tree
- **Autoloads** – UIManager, LevelManager, AssetManager, NetworkManager, EventBus, GameState, NetworkStateSync, AudioManager, UpdateManager, InputProfile, PerformanceMonitor, Wind (see project.godot). Always reference autoloads directly (e.g. `AssetManager.method()`), never via `has_node("/root/X")` or `get_node("/root/X")`
- **Shared constants** – Use `Constants.LOFI_DEFAULTS`, `Constants.NETWORK_TRANSFORM_UPDATE_INTERVAL`, etc. for values shared across files. Use `Paths.SETTINGS_PATH` for the settings file path (never hardcode `"user://settings.cfg"`). Add file-local constants for single-file magic numbers
- **Map loading** – Use `GlbUtils.load_map_async()` (or `load_map()` sync) for maps; handles both `res://` and `user://` paths with full post-processing
- **GLB loading** – Use `GlbUtils.load_glb_with_processing_async()` for non-map GLBs (tokens use `AssetManager` instead)
- **Duplicate mesh instancing** – `MeshInstancingUtils.process_duplicate_mesh_instancing()` runs last in the map pipeline, collapsing groups of 25+ small MeshInstance3D nodes that share one Mesh resource (Blender linked duplicates) into one MultiMeshInstance3D each. Large/skinned/animated/material-overridden nodes are skipped, and source nodes with children keep their place with `mesh = null` so their collision bodies survive. Known limitations and their planned workarounds are listed in `docs/ARCHITECTURE.md` Map Loading Flow — read those before extending it
- **Models** – Use `AssetManager.get_model_instance()` for cached model loading
- **Signal cleanup** – Disconnect autoload signals in `_exit_tree()` for non-autoload nodes. Always guard with `is_connected()` before disconnecting. Use `CONNECT_ONE_SHOT` for transient signals. Guard `call_deferred()` callbacks with `is_instance_valid(self)`. See `docs/CONVENTIONS.md` for full patterns
- **Process optimization** – Call `set_process(false)` / `set_physics_process(false)` in `_ready()` unless the node needs to tick immediately. Toggle on when work begins, off when idle. Same for `_physics_process()`. This avoids unnecessary per-frame overhead
- **Pool tasks never wait for low-priority work** – the pool runs low-priority tasks on only `clamp(0.3 * threads, 1, threads - 1)` threads (one on CI's 4-thread runners, seven on 24), so a low-priority task that waits for a low-priority task or group holds the slot its work queues for and hangs for good (structure loads 2026-10-31, `docs/systems/structure_performance.md`; rock keeping 2026-11-29, `RockKeep.start_removed`). Dispatch the group from the main thread and poll `is_group_task_completed`, let its last item finish the work, or make the waited-for group high priority. Tests hold every low-priority slot but one (`test_rocks_survive.gd`, `test_structure_pool.gd`); reproduce a CI leg with `threading/worker_pool/max_threads=4`
- **UIDs** – Godot `.uid` files are auto-generated; avoid manual edits. New `.gd` files get theirs lazily: run `godot --headless --import --path .` and `git add` the sidecar before committing
- **@onready references** – Use the unique-name form `%NodeName` (set `unique_name_in_owner = true` on the node in the `.tscn`), not `$Full/Path`; every existing scene does this
- **CanvasLayer ordering** – Layer numbers are centralized in `Constants` (`LAYER_*`). Check screen region comments before adding UI to avoid overlaps. See `.cursor/rules/canvas-layers.mdc`
- **mouse_filter** – Set `mouse_filter = IGNORE` on pure layout containers (`Control`, `MarginContainer`, `HBoxContainer`, etc.). Only interactive controls and modal backdrops should keep the default `STOP`
- **Weather effects** – `WeatherRenderer` (`scenes/effects/weather_renderer.gd`) provides combinable visual weather (rain, snow, wind particles + fog overlay). Intensities stored in `LevelData.weather` (a typed `WeatherSettings`, serialized under `weather_overrides`). Created per level load in the SubViewport via `GameMap.setup_weather()`, freed via `GameMap.clear_weather()`. UI sliders in `LevelEditPanel` Weather section. See `docs/lighting-and-environment.md` Weather Effects section
- **Water disturbance uniform** – `WaterRippleRegistry` (`utils/water_ripple_registry.gd`) is the only writer of the shared water material's `water_disturbance_points` uniform (via `flush_disturbances()`, called from every live `WaterZone._process()` but pushed at most once per frame). `WaterZone._process()` must never push the uniform directly -- it only registers/unregisters submerged tokens and calls `flush_disturbances()`
- **Water settings** – Per-level water tuning is a typed `WaterSettings` (`resources/water_settings.gd`; keys are `shaders/water.gdshader` uniform names, colors serialized as hex strings), stored on `LevelData.water` under the `water_overrides` JSON key next to the legacy `water_style` (written as the matching Look, or `custom`; a level without `water_overrides` is seeded from its style). `WaterPresets` holds three independent groups (`LOOKS`, `PALETTES`, `MOTIONS`) that partition the keys; the Water pane derives each tile row by value matching (`WaterSettings.matching_*`). Live apply is `WaterGlbUtils.apply_water_settings()` via `LevelPlayController.apply_water_settings()`, broadcast under `water_overrides`. A flow map baked by terrain-paint arrives as the water plane's `emission_texture`; `WaterGlbUtils.process_water_meshes()` sets it as the shared material's `water_flow_map` and flags the largest-footprint plane with the `water_flow_present` instance uniform (spec: `docs/superpowers/specs/2026-09-23-water-flow-design.md`)
- **Foliage wind-sway tuning** – Per-category wind-sway speed/amplitude for scattered foliage tunes `WindFoliage.PRESETS` (tree/grass). Overrides live in `LevelData.foliage`, a typed `FoliageSettings` (`resources/foliage_settings.gd`; keys: `tree_sway_speed`, `tree_sway_amplitude`, `grass_sway_speed`, `grass_sway_amplitude`), serialized under the unchanged `foliage_overrides` JSON key. Baked into wind `ShaderMaterial`s at map-load time by `GlbUtils`; live-re-tunable without a map reload via `LevelEnvironmentManager.apply_foliage_overrides()` / `LevelPlayController.apply_foliage_overrides()`. See `docs/lighting-and-environment.md` Data Storage section
- **Zoom-keyed ground thinning** (replaced the foliage primitive budget and its Settings slider on 2026-11-09, card foliagelod) – Ground cover (the chunks drawn with the lean ground-cover material, `WindFoliage.META_GROUND`) is thinned when the camera is zoomed out: all of it up to camera size 14 (a map whose Home zoom is further out keeps its own), a smoothstep down to half of it at 20 and beyond, in steps of 1/32. Import and `AuthoredScatter` build every instance in a deterministic shuffled order, so a prefix is a spatially even sample and a thinner draw keeps the instances of a fuller one; `FoliageDensityController` (`scenes/states/playing/foliage_density_controller.gd`) writes `MultiMesh.visible_instance_count` (`apply()` at load, `visible_count()` when a chunk is built) and `GroundThinner` (a child of `GameMap`) moves the fraction with the orbit camera's size. Trees, bushes, flowers, rocks and structure decor are drawn in full; the eye view never thins. It is per-user, not networked (no collision, so peers may differ). An old `graphics/foliage_budget` key in a settings file is ignored and dropped on the next save. Measured attribution, the numbers, known dead ends and the measurement procedure are in `docs/PERFORMANCE.md` – read it before attempting any rendering optimization
- **Palette** – `PaletteLibrary` (`utils/palette_library.gd`) is what the content libraries serve (the shipped core, `res://libraries/core`; treecube's palette and `assets/palette` were removed at step S10); `PaletteLibrary.DEFAULT_ROOT` is a virtual root served on first read; its map and rules (validation, `resolve()`) are in `docs/systems/palette.md`
- **Foliage library** – `FoliageLibrary` (`utils/foliage_library.gd`) serves the content libraries into the palette (`apply()` at start-up, `refresh_libraries()` after one was enabled, disabled, installed or removed). Change the served libraries through `FoliageLibrary.apply()` / `refresh_libraries()`, never by calling `PaletteLibrary.clear_cache` alone (the wind representatives would go stale); the open map rebuilds on `EventBus.foliage_library_changed` and rows no library can resolve (a map saved under retired asset ids) are regenerated from the biome painting. The `[foliage]` settings keys are dead. See `docs/systems/palette.md` "Serving the palette"
- **Content library** – a data-only folder (GLBs, `assets/catalog.json`, `biomes/*.json`) compiled into the palette form behind `PaletteLibrary.DEFAULT_ROOT`: `LibraryContracts`, `LibraryIds`, `LibraryReader`, `BiomeCompiler` (pure, `utils/library/`) and `LibraryRegistry` (the only module that lists or reads folders). Since step S4 the registry is multi-library: it scans `res://libraries/*/` (official, derived from the location; `core` is the folder `res://libraries/core`, whose PNG, GLB and JPG files are `importer="keep"` raw files in the pack: never `ResourceLoader`) and `Paths.LIBRARIES_DIR` (`user://libraries/*/`, the user's) plus the developer override (settings `[library] dev_path`, off by default), `LibraryResolver` decides duplicates, dependency ranges (`LibraryVersions`) and load order, each served library's biomes get `<lib>__` ids (core keeps today's), `FoliageLibrary.apply()` layers them last, `LibraryRegistry.list()` is the manager's data, `set_enabled` persists `[library] disabled`. A library asset's mesh comes only from `AssetStore` (lazy GLTFDocument parse of a file path, sha256 checked for a non-official library, `GlbGuard` texture caps, never `ResourceLoader`); a map names its libraries in `manifest.json` `libraries` (format 3 when any is not core, `MapLibraries`) and `MapLibraryGate` asks before opening a map without a missing library's plants. `validate_palette` is a whitelist: a new compiled rule field must be added to it in the step that makes the scatter code read it. Compile or diff a library with `tools/compile_library_cli.gd`. Surface maps: never `root.path_join(relative)` plus `ResourceLoader` on palette surface data any more, call `SurfaceStore.texture(root, relative)` / `image` / `available` (or `GroundPalette.load_texture`): a library surface (`surfaces/<name>/*.png`, no editor import) is baked to the same formats and cached raw under `user://library_cache`; `lib://<library id>/<name>` is a string convention `SurfaceStore.runtime_name` resolves, not a registered scheme. Surface and biome names that code needs (ash, planks, moss, the Paint default, water bed, the New map default biome, the burnt biome) come from `LibraryBindings`, whose defaults are the legacy values. Terrain response (S12a, S12b, S12c): a rule's `slope_min_deg` and `response` curves (axes slope, height, wet, water_dist: meters to the nearest water, 0 to 64, from the derived grid `ScatterTerrain.water_distance_grid`, scatter.md) are one block in `ScatterGenerator._evaluate` behind `entry.has_response`, ported expression for expression to `native/src/scatter_gen.cpp` (`terrain_keep`, `curve_value`; `version()` is `ttscatter 10 curves water chunk fields wfield2 terra` (`terra` since the library also holds `TerraDerive`, docs/systems/terraform.md; 10 and `wfield2` since the water field's foot seam pass and the mesh call's CUSTOM2, 9 since the water field's passes), 6 since the rule noise went 3D, 7 since the chunk call, 8 since `rule_fields` ported TerrainRules.sample_fields); a library built before S12b is refused to GDScript (`ScatterNative._refusal` reason `curves`, `water` for a water_dist rule and a library from before S12c) and fails `test_scatter_native`, so rebuild `native/` after pulling native changes; a rule without the fields must stay byte-identical. Managing and importing (S6): the player sees libraries as "Collections", ONE constant (`LibraryNames.TITLE_SINGULAR` / `TITLE_PLURAL`; build every label from `LibraryNames`, never write the word in a string literal, `test_library_manager.gd` scans for it); `LibraryImporter` (inspect a zip or folder against the caps BEFORE extracting, `stage` into `user://libraries/.incoming/` only) and `LibraryInstall` (`examine` with a dry-run compile, `install`, `remove`) are scene-free; the UI is `scenes/ui/library_manager/` (`LibraryManager`, opened from the title's tool, the New map dialog's footer link and the missing-library dialog), and every change ends in `LibraryImportFlow.refresh_all()` (`LibraryRegistry.refresh()` plus `FoliageLibrary.refresh_libraries()`). See `docs/systems/library.md`
- **Destructive file operations** – never write a recursive delete (or a delete of a folder given by a configurable string) outside `SafeDelete` (`utils/library/safe_delete.gd`): it needs an absolute path strictly inside a managed root (`LibraryPaths`), the `.tt-owned` marker our code wrote into the folder, no links, a size cap, and it logs the count. `""` and `"."` mean the working directory (the project, in a developer run), so a root that is empty or relative once emptied a whole worktree; resolve every root through `LibraryPaths.resolve` and never `path_join` a library id onto an unchecked string. New folder the game creates and may later delete: write the marker where it is created (`SafeDelete.mark`). Test cleanup: `ScratchDir.clear` or a `LibraryPaths.verify` guard, never a bare `_remove_tree(root)`. Run any destructive probe only in a scratch project, never in a worktree. See `docs/systems/library.md` "Destructive operations"
- **Biome designer** (S8a) – `BiomeDesignerModel` (`utils/library/designer/`, pure: edits are `DesignerPatch` ops with inverses, one undo stack, compile/validate/save) behind `scenes/states/authoring/designer/` (entry, session, host) and `scenes/ui/biome_designer/`; opened from the title's Design tool onto the `ProvingGround` map, never autosaved. An edit compiles the draft, `LibraryRegistry.serve_draft`s it and `ScatterRefresh` regenerates only the rows whose rule changed (`ScatterRegen.replace_biome`; partial equals full, pinned by `test_scatter_refresh`). Rules may carry a `query` (`LibraryQuery`, resolved in the compiler, locks in `biomes/<id>.lock.json`); a rule without one is byte-identical to before. Official and `core` libraries are read-only (Save as makes a user collection). S9: a biome-def is read per season through `BiomeSeasons.effective` (`seasons[].overrides` and a rule's `seasons` are applied, a def without them is returned as is, so nothing shipped changes), the A/B view paints ONE proving ground with two biomes split by a draggable divider (`DesignerSplit`, `BiomeDesignerCompare`; no second map), the ground look is edited in place (`AuthoredTerrain.refresh_ground_look`, no map rebuild), and the designer's pure modules stay under the 45-public-method lint cap by living in `DesignerSeasonEdits`, `DesignerLookEdits`, `DesignerLocks` and friends, not in the model. See `docs/systems/biome_designer.md`
- **Library transfer (multiplayer)** – a client that lacks a content library a map uses asks the host for a PARTIAL library (only the used assets, the biome rules and surfaces they need, `partial` marked in `library.json`) and keeps it as an ordinary user library in `user://libraries/<id>/` marked "from host" by `.tt-from-host.json` (`LibraryFromHost`: a cache, since 2026-10-25 not session-only; there is no Keep step), after the player says Download once per collection and source hash (`LibraryPartial`, `LibraryTransfer`, `LibraryTransferConsent`, `LibraryPartialMerge`, `LibraryTransferInstall` in `utils/library/`; `LibraryTransferChannel` = `AssetManager.library_transfer`; the stream is `AssetStreamer`'s pack `_library_parts`). A later request for the same collection asks for the MISSING items only and merges them (a small delta of an agreed collection needs no question). `MapLibraryGate.run`'s `fetch` runs it before the mismatch dialog; everything a peer sends is checked before anything is written (`LibraryPartial.inspect`, also on the merged result), never core, official or reserved ids, and a host's library never replaces the player's own copy of an id. The cache is capped at 1 GB (least recently used first, never what an open map uses); the manager's `LibraryCacheSection` row clears it (`LibraryFromHost.clear_all` through `SafeDelete`). Every transfer string goes through `LibraryNames` (no "plants", `count_of` for plurals). Messages and rules: `docs/NETWORKING.md` "Library Transfer", the library side: `docs/systems/library.md` "Multiplayer" and "The cache of downloaded collections"
- **procgen module** – `procgen/` is a git submodule (`github.com/shoha/procgen`, shared with plantgen): the node-graph document, evaluator, generator nodes and meshers, pure GDScript with no scene tree, so it is worker-safe like `CrossingGeometry`. Nothing inside it may reference a game class; a host supplies node types and Output rules by subclassing `ProcgenRegistry`. After `git clone` run `git submodule update --init procgen`. Change it in its own repo, the suite clone `D:/dev/tabletop/procgen` (commit and push there first, then `git -C D:/dev/tabletop/tt-sim/procgen pull` and commit the new pin here); `tests/unit/test_procgen_module.gd` runs its self-check and must stay green. Status and plan: `docs/systems/procgen.md`
- **Map document and map sources** – `map.ttmap` (`MapDocument`, `MapDocumentIO`) and levels with `map.glb`, `map.ttmap` or both: `docs/systems/map_document.md`. Read it before extending the document, which is untrusted network input
- **Scatter generator and authored scatter** – `ScatterGenerator`, `ScatterPlan`, `AuthoredScatter`: `docs/systems/scatter.md`
- **Authored terrain** – `AuthoredTerrain`, the ground layers and the terrain's self-dressing rules: `docs/systems/authored_terrain.md`
- **Authoring mode and brushes** – `Root.State.AUTHORING`, `AuthoringController`, `BrushTool`, `AuthoringEditor`, save, autosave and undo: `docs/systems/authoring.md`
- **Authored water, waterfalls and crossings (phases 4, 4b, 4c)** – each has a system doc that is the single home for its map and rules: `docs/systems/water.md`, `docs/systems/waterfalls.md`, `docs/systems/crossings.md`; read the one you touch before editing its code
- **Walls and fences (2026-10-26)** – the Wall tool lays dry-stone walls and post and rail fences along a line, built by the procgen module's recipes (`Wall`, `WallGeometry`, `AuthoredWalls`, `WallEditor`, `walls.json`): `docs/systems/walls.md`
- **Settlements, dressed streets (2026-10-31)** – a street can be dressed with furnishings (barrels, carts, wells, stalls, lamps) of a character; a `Settlement` record plus a derived baked layer (`Settlement`, `MapSettlementIO`, `SettlementFrontage`, `SettlementPlan`, `AuthoredSettlements`, `SettlementEditor`, `settlements.json`, live-edit kind `settlements`; a street's cross-section, strip and road, comes from one place, `StreetProfile`): `docs/systems/settlements.md`, design `docs/systems/villages.md`. The Village tool (a rail tool: click or drag the ground for a plaza, drag its edge to size it, Delete removes it, four character tiles; `VillageTool`, `VillageBrush`, `VillageToolPane`, `VillagePlazas`): `docs/systems/villages.md` section 10
- **Structures (2026-10-28, built, no tool yet)** – buildings recorded as a library recipe, footprint, seed and params, rebuilt by every peer (`Structure`, `MapStructureIO`, `StructureEditor`, `StructureGeometry`, `StructureRecipes`, `AuthoredStructures`, `structures.json`, the live-edit kind `structures`, the `MapFingerprint` key `structures`): `docs/systems/structures.md`; the contract is `docs/ASSET_PIPELINE.md` section 12
- **Painted look (2026-11-12, phase 1: the light only)** – `RenderStyle` (Settings > Graphics > Look, default Painted since card painter-default-flip 2026-11-16, Classic stays selectable, and `LevelData.look`; a stored Classic counts only with its `look_v` marker), the sheet `PainterSheet` (`painter/sheets/core.sheet`, moods keyed by sun elevation) and the scene host `PainterScene`, driven by `LevelEnvironmentManager`'s apply paths: `docs/systems/painter.md`. Tones live in the sheet, never in code; the sun's direction is always the level's
- **Character figures and garment pipeline (driver-slice spike, 2026-12-12)** – figures rebuilt from a recipe on one driver body (`utils/driver_slice/`), fed by the Python pipeline in `tools/character_pipeline/` (run in Blender 5.3: `build_slice.py` exports, runs the QA gate `tools/driver_slice_qa.gd` and installs `assets/driver_slice`; `live.py` and the Blender add-on `blender_addon/tt_garments` (installed by `install_addon.py`) show a garment saved in Blender on every family). Never hand-edit `assets/driver_slice`; rebuild it. `docs/systems/characters.md`
- **Spatial foliage chunking** – Scatter species are split into world-space cells at import by `ScatterChunker` (`utils/scatter_chunker.gd`) so frustum culling can discard off-screen foliage. A species occupying a single cell keeps its unsuffixed `<Species>_MultiMesh` name; a split species gets a `_c<x>_<z>` suffix. See `docs/PERFORMANCE.md`
- **Environment system** – Environment settings use a layering model: `PROPERTY_DEFAULTS` → map defaults → named preset → user overrides. See `docs/lighting-and-environment.md`. Key points:
  - `LevelData.environment_preset` defaults to `""` (empty = use map defaults)
  - Map defaults are extracted at load time, never baked into `level_data`
  - Use `EnvironmentPresets.apply_to_world_environment()` with `map_defaults` parameter
  - Embedded `WorldEnvironment` nodes are stripped from maps after extraction
  - Blender-exported `.glb` maps carry ambient light via glTF scene-level `extras`
    instead (see `GlbUtils.extract_lighting_config()`), since glTF has no
    `WorldEnvironment` equivalent
  - Sun and shadow configuration is a separate axis from this layering model: it
    lives in `LevelData.visual_settings.sun` as a typed `SunSettings`, not in
    `PROPERTY_DEFAULTS`/`environment_overrides`. `LevelData.format_version` gates
    migration of pre-`SunSettings` payloads in `from_dict()`. See
    `docs/lighting-and-environment.md`'s Sun and Shadow section
- **Settings persistence** – Each system reads/writes its own section in `Paths.SETTINGS_PATH` (`user://settings.cfg`). Always check `ConfigFile.load()` return value before overwriting — ignore `ERR_FILE_NOT_FOUND` but warn on other errors. See `docs/CONVENTIONS.md` Settings Persistence
- **In-game editing** – `LevelEditPanel` (extends `DrawerContainer`, right edge) provides real-time editing during gameplay (map, lighting, environment, post-processing, weather). `GameplayMenuController` routes changes to `LevelPlayController`. Cancel reverts; save persists to disk.
  - Visual state and apply path: the drawer snapshots and restores a `LevelVisualState` (`resources/level_visual_state.gd`) — a transient bundle of every live-editable visual field — on open/Cancel/Save; `LevelPlayController.apply_visual_state()` is the single live apply path used by Cancel, Save, and the client receive path alike
  - Sun pane (`visual_panes/sun_pane.gd`): time of day (its hour at the label's end, a full-width slider, Dawn/Noon/Dusk words at their hours), Sunlight mode tiles, aim on map, and the direction/color/energy/shadow rows under Advanced, with Time of Day acting as a generator that can (re)populate direction/color/energy from an hour rather than driving them directly
  - Broadcast throttle: live edits are applied locally at once but broadcast to clients through `VisualBroadcastThrottle` (one merged RPC per 100 ms); Save and Cancel drop any pending batch before sending their full snapshot
  - Dirty state and prompts: the panel tracks unsaved edits (`is_dirty()`/`_mark_dirty()`/`mark_clean()`) — a dirty drawer badges the edited panes' rail items (there is no aggregate handle tooltip any more), and vetoes a rail close or Escape with a "Discard changes" / "Cancel" prompt via `request_close()`; Save clears the flag but leaves the drawer open instead of closing it
  - Override indicators: overridden environment properties get an accent-tinted row label with a tooltip and a right-click per-row reset, and switching presets keeps existing overrides (with a toast) rather than clearing them
  - Panes: the drawer is a `DrawerContainer` in rail mode hosting six `LevelEditPane`s in a `PaneStack` (`scenes/states/playing/visual_panes/`); the Sky and Color panes share an `EnvironmentEditModel`. Adding a live-synced property means a row in the right pane plus that pane's `load_state`/`write_state` lines. Primary controls are tile rows (`TileField`) and hinted sliders; exact numbers live under each pane's Advanced foldout and show only with the rail footer values toggle. Style tiles (Shadows, Film style, Wind) map onto existing fields and show Custom when nothing matches.
- **Scale convention** – 1 world unit = 1 meter (glTF standard). `LevelData.grid_cell_size` adapts meters to game units. Use `ScaleUtils` for all distance conversion and formatting
- **Measure tool** – `MeasureTool` (Node child of GameMap) provides distance measurement. Renders 2D on `LAYER_MEASURE_OVERLAY` (layer 8) to stay crisp above the lo-fi shader. M key toggles. Disables token dragging while active. Input routed through `GameMap._input()` with GUI click guard. Tab cycles mode: Line → Sphere → Cylinder → Line. VolumeOverlay (child of MeasureTool, created in setup()) renders 3D wireframe + transparent fill inside the SubViewport, plus a 2D label. Tabbing from a line waypoint uses that point as the volume center.
- **Grid overlay** – `GridOverlay` (MeshInstance3D child of Camera3D inside SubViewport) projects a procedural grid via depth-buffer shader. Uses cell tint (theme `color_surface1` at 65% with 10% inset) instead of grid lines for readability on bright maps. Height filter (`grid_y_level`/`grid_y_tolerance`) prevents projection onto tokens. Animated fade in/out (0.2s). G key toggles (local per-client). Auto-shows during measure tool and token drag (configurable via `LevelData`). Managed by `GameMap`
- **Grid snap** – `DragController` (`scenes/drag/`; pure rules in `utils/drag_math.gd`, `utils/drag_state.gd`) snaps to grid cell centers when `grid_snap_enabled = true`. Hold Shift for free move override. Configured from `LevelData` via `GameMap.configure_grid()`
- **Deferred pointer raycasts** – Pointer raycasts for token drag-and-drop (`DragController`) and the measure tool are deferred to `_process`, which runs the raycast at most once per frame regardless of how many motion/wheel events arrived that frame; input handlers (`_input`/`_unhandled_input`) only record the latest pointer position, never raycast synchronously
- **Drag ruler** – `DragRuler` (Node child of GameMap) shows movement distance during token drag. Renders 2D on `LAYER_DRAG_RULER` (layer 7). Activates/deactivates via DragController signals. Uses `MapOverlayUtils` for 2D overlay boilerplate
- **MapOverlayUtils** – Shared factory for creating CanvasLayer/Control overlays and styled label panels. Used by `MeasureTool`, `DragRuler`, and `SunGizmoTool`
- **Modal map tools** – `MeasureTool`, `SunGizmoTool` and authoring's `BrushTool` share a contract (the brush also takes the GUI guard's drag exception and keeps RMB for itself) (`is_active()`, `activate()`, `deactivate()`, `toggle()`, `handle_input()`, a `toggled` signal). Both are created and owned by `GameMap` (`setup_measure_tool()`/`setup_sun_gizmo()`), dispatched from the same branch structure in `GameMap._input()`, and wired into `CameraController` (`set_measure_tool()`/`set_sun_gizmo()`) to suppress right-mouse-button pan while either is active. `GameMap` keeps the two mutually exclusive by connecting each tool's `toggled` signal and deactivating the other on activation, so neither tool needs to know the other exists
- **Button shadows and scrolls (`ShadowGutter`)** – A raised button's shadow and its focus ring lie outside its rect, and a `ScrollContainer` (or any `clip_contents` / `clip_children` control) clips to its own rect, so a button flush with the clip's edge lost its shadow there (the Verify button of the collections card, 2026-10-25). Wrap every scroll that hosts buttons with `ShadowGutter.wrap(scroll, kind)` (`scenes/ui/primitives/shadow_gutter.gd`; RING, GLASS_RING, BUTTON or CARD room; `outset()` when the content must keep its edge; `PaneStack` does it for every pane); `tests/unit/test_shadow_gutter.gd` instantiates the screens and sheets and fails on any clipped shadow, so a new panel adds itself there. Toasts draw on `LAYER_TOAST` (108), above every scrim; a sheet opened over a dialog uses `LAYER_SUBDIALOG` (101). `ShadowGutter.wrap` shares its name with GDScript's global `wrap()`: inside the class call it as `ShadowGutter.wrap`
- **`--script` tools are launchers** (2026-10-30, topic `digest_split`) – a `--script` main script compiles before the autoloads exist, so any game class it names whose dependencies name an autoload (`Wind`, `AudioManager`, `UIManager`) fails to compile and runs with its `static var` initializers skipped (`StructureGeometry.textured` read false: nine houses pinned at ten times the triangles). A tool that builds game content (`tools/export_core_structures.gd`, `tools/determinism_report.gd`) is a launcher that loads its `*_run.gd` implementation in `_initialize`, and sets any static switch it depends on itself. `tests/unit/test_core_pin_paths.gd` runs the exporter as a script against `libraries/core/`. Details: `docs/systems/structures.md` "Determinism"
- **Collections manager words and failures** – every player-facing word for the content goes through `LibraryNames` (no "plants" in a dialog, counts through `count_of`, the placeholder license through `license_text`); why a collection fails is told by `LibraryReasons` (one plain sentence, an action, the technical text behind Details); an install that fails stays on the card with Retry and Close (`LibraryInstallCard.show_failure`) and `LibraryInstall.rename_override` / `make_dir_override` are the test seams for it; the manager rescans on open, on window focus and on Refresh behind `LibraryRegistry.disk_signature()`, with no file watcher. Details: `docs/systems/library.md` "Collections manager UX pass"

## Adding Features

- **New state**: Add to `Root.State` enum, implement `_enter_*_state()` / `_exit_*_state()`
- **New shader** (`.gdshader` under `shaders/`): list it in `GraphicsWarmup.COVERED_SHADERS`
  (`utils/graphics_warmup.gd`) if a map load or the title screen uses it, or in
  `EXCLUDED_SHADERS` with a reason; `test_graphics_warmup.gd` fails until you do. A covered
  shader that draws new geometry also needs a sample from its owner's `warmup_samples()`
  (a new owner goes in `GraphicsWarmup.sample_sources()` with a label in `sample_labels()`; a
  structure shader goes in `StructureWarmup.SAMPLE_SHADERS`). Editing a covered shader or anything it
  `#include`s re-runs the first-launch warm-up for players, by design. Shaders built in code
  (`Shader.new()` with `code` set, as in `pause_overlay.gd` and `transition_overlay.gd`) are
  invisible to that test, so the choice is yours to make: move one to a `.gdshader` file to
  list it, or leave it out on purpose.
- **New autoload**: See `.cursor/rules/autoloads-and-globals.mdc` for the decision flowchart. Only create an autoload for a true service with runtime state. Pure constants/utilities should be `class_name` static classes. Implementation details of existing systems should be facade sub-components
- **New UI panel (in-scene)**: Extend `AnimatedVisibilityContainer`, register with `UIManager.register_overlay()` for ESC handling. Compose `scenes/ui/primitives/` (IconButton, IconRail, TileRow, Foldout, PropertyRow) rather than raw Buttons; see `docs/THEME_GUIDE.md` UI Primitives
- **New UI overlay (full-screen dialog)**: Extend `AnimatedCanvasLayerPanel`, override `_on_panel_ready()` for setup
- **New menu screen**: open with a `MenuHeader` (`setup(title, caption, closable)`, sentence case), build actions with `UiActions.primary()` / `UiActions.secondary()` — exactly one accent primary per screen, everything else `Secondary` with an icon — put the footer in an `HBoxContainer` with `alignment = ALIGNMENT_END` (secondary actions first, primary last), and stagger the body in with `UiMotion.stagger_in(UiMotion.visible_children(box), self)`. `Success`/`Danger` fills belong only to `ConfirmationDialogUI`'s confirm button. See `docs/THEME_GUIDE.md` UI Primitives and `docs/UI_SYSTEMS.md` Menu Design Language
- **New slide-out drawer**: Extend `DrawerContainer`, configure `edge`, `drawer_width`, `tab_text` in `_on_ready()`. If the drawer can hold unsaved edits, override `_can_close_from_tab()` to veto a tab close and use `set_tab_badge()` for an unsaved indicator (see `LevelEditPanel`) — set `rail_items` for a multi-pane drawer (see `LevelEditPanel`)
- **New title action**: add it in `TitleScreen._build_left_column()` via `UiActions.secondary()` (or `UiActions.primary()` for a tall, captioned action like Host/Join)
- **New level/token logic**: See LevelPlayController, BoardTokenFactory (tokens MUST be created via factory), GameState, TokenPermissions. Removal, rename, and duplicate go through `TokenSpawner` (`LevelPlayController.remove_token()`/`rename_token()`/`duplicate_token()` forward to it) — it is the single owner of spawned-token storage, the matching `TokenPlacement`, and `GameState` together. Never `queue_free()` a token node directly outside TokenSpawner
- **New RPC**: Follow conventions in `docs/CONVENTIONS.md` — `@rpc` with `_rpc_` prefix, use `Array` not `Vector3` for parameters, emit signals from RPC methods
- **New lighting preset**: Add to `EnvironmentPresets.PRESETS` in `utils/environment_presets.gd`, and list it in `EnvironmentPresets.PRESET_GROUPS` — the Look picker is built from the groups, and `test_environment_presets_groups.gd` fails if a preset is missing from a group
- **New sky preset**: Add a manifest entry to `tools/skies_manifest.json`, run `tools/curate_skies.gd` (headless editor) then `godot --headless --import --path .`, paste the printed entry into `EnvironmentPresets.SKY_PRESETS`, add a tile to `SkyPane.SKY_TILES`, add the license row in `THIRD_PARTY_LICENSES.md`; a sky without a panorama is a gradient-only entry
- **New third-party asset, addon or library that ships**: add it to `THIRD_PARTY_LICENSES.md` and to `data/third_party.json` (the Licenses page, Settings > About, reads that file; the notice text goes inline or in a file under `data/licenses/`, and a notice file elsewhere needs a pattern in every export preset's `include_filter`); `tests/unit/test_third_party_licenses.gd` fails when the two differ or a notice does not reach the export. An addon the export filter leaves out goes in the file's `not_shipped`
- **New environment property**: Add to `PROPERTY_DEFAULTS`, update `_apply_config_to_environment()`, `extract_from_environment()`, and `LevelEditPanel` controls. Sun and shadow properties are the exception: they go on `SunSettings` instead (field, `to_dict()`, `from_dict()`, `DefaultSun.apply()`, and the Sun pane (`visual_panes/sun_pane.gd`)), not on `PROPERTY_DEFAULTS`. `copy_settings()` needs no change for a value-type field — it is `duplicate()`-based, so only a nested `Resource` field would require a new deep-copy line
- **New level schema field**: Add the `@export`, update `to_dict()`/`from_dict()`/`duplicate_level()`. If the shape of an existing field changes, bump `LevelData.FORMAT_VERSION`, add a migration branch in `from_dict()`, and add a test proving old payloads still load correctly
- **New live-synced visual property**: field on `LevelData` (+ `to_dict()`/`from_dict()`/`duplicate_level()`), field + one-liners in `LevelVisualState`'s `from_level_data()`, `apply_to_level_data()`, `copy()`, `to_broadcast_dict()`, and `patch_from_broadcast_dict()` (`resources/level_visual_state.gd`), one apply line in `LevelPlayController.apply_visual_state()`, a `PropertyRow` in the matching pane plus its `load_state`/`write_state` lines; give the row `hint_low`/`hint_high` and a `formatter` when the unit is not obvious. If the property must survive a late join, also add its key to `LevelVisualState.LEVEL_DICT_MIRROR_KEYS` (or a branch in `patch_level_dict()` when the `LevelData` field has another name or place). About 6 edits total — see `resources/level_visual_state.gd`'s header comment for the same recipe in code
- **Level editor**: Supports undo/redo (`Ctrl+Z`/`Ctrl+Y`) and autosave (30s interval, recovery on startup). "Build map in game" hands the level to authoring mode
- **New authoring tool**: one descriptor, its handler, its pane, a test. The descriptor is a `ToolDescriptor` subclass in `scenes/states/authoring/tools/` (id, label, summary, rail icon, optional shortcut key, `brush_mode`, its F1 help rows, `contexts`; override `can_select` / `armed` / `prepare` / `refresh` as needed) added to `ToolRegistry._make()`: the rail, the drawer, the controller's pick and F1 help read it from there. The pane is its own class (like `WaterToolPane`; gestures in a wrapped hint label, never in the MenuHeader caption, which does not wrap), returned from `build_pane` and wired to the controller and brush in `connect_pane`. The handler is a `BrushMode` subclass beside `water_brush.gd` (its press, frames, end, cancel, size step and, if it wants one, its own cursor through `BrushCursor`; `brush_mode.gd` has the contract; a tool that draws a line uses the shared `LineGesture` and `LineRibbon` with a style of its own, as Water's River and Fire's Line do, never a ribbon of its own), named in the descriptor's `brush_mode`, with a static `of(brush)` on the descriptor if its pane sets what the mode paints; `brush_tool.gd` only dispatches, so it is not edited. The mode reaches the editor and the host `BrushTool` only, never `AuthoringController`, so a play-side tool can host it. The edit goes in `AuthoringEditor` or an editor beside it: change `document` in place (new arrays, not in-place resizes), refresh through `_refresh(sample_rect)`, record one `AuthoringHistory` entry with `bytes`, emit `edited`. `test_tool_registry.gd` then checks the rail, pane and help for it; add the tool's own test. Details: `docs/systems/authoring.md` "Tools"

## Documentation

After making architectural or API changes, update the relevant documentation. Check the **Essential Reading** table above for which doc covers each area. A system doc under `docs/systems/` is the single home for that system's map and model; `docs/ARCHITECTURE.md` keeps one paragraph and a link per system, and this file holds rules and pointers, never a system's map. Common triggers:

- **New or changed API** (functions, signals, autoloads) – update `docs/ARCHITECTURE.md` and this file's Key Conventions (or the system doc, for a system that has one)
- **Changes to a system with a doc in `docs/systems/`** (water, waterfalls, crossings, landforms, palette, map document, scatter, authored terrain, authoring) – update that doc; `ARCHITECTURE.md` keeps only its paragraph and link
- **Scene tree changes** (new nodes, reparenting) – update the Scene Hierarchy in `docs/ARCHITECTURE.md`
- **Asset/model loading changes** – update `docs/ASSET_MANAGEMENT.md`
- **UI system changes** – update `docs/UI_SYSTEMS.md`
- **UI look changes** – judge against `docs/UI_TASTE.md` (rule ids, anti-patterns, the user's verdicts; `tt-sim-ui-critic` reviews the `ui_tour` captures) and add each new user verdict there
- **Environment/lighting/weather changes** – update `docs/lighting-and-environment.md`
- **New conventions or patterns** – update this file (`AGENTS.md`) and `.cursor/rules/project-overview.mdc`
- **New gotchas or coding patterns** – update `docs/CONVENTIONS.md`
- **New RPC or network patterns** – update `docs/CONVENTIONS.md` and `docs/NETWORKING.md`
- **Measure tool or gameplay tool changes** – update `docs/ARCHITECTURE.md` (Scale & Measurement / Measure Tool / Grid Overlay / Drag Ruler sections) and `docs/UI_SYSTEMS.md` (Measure Tool / Grid Overlay / Drag Ruler sections)
- **Grid overlay or snap changes** – update `docs/ARCHITECTURE.md` (Grid Overlay / Grid-Snapped Movement sections) and `docs/UI_SYSTEMS.md` (Grid Overlay section)
- **Performance work** – start from `docs/PERFORMANCE.md` "Performance audit 2026-11" (what costs what, the wins with their numbers, what was found false, what is open) and add a measured section there. The audit's wins are held by deterministic counters (`tests/unit/test_perf_budget.gd`, limits and counters in `tools/perf_budget_counters.gd`; `godot --headless --path <project> --script res://tools/perf_budget.gd` prints the table): a change that trips one either undoes a win or has to measure and justify a new limit

## Formatting

After editing files, format them so output matches project style. See `.cursor/rules/formatting.mdc`.

- **GDScript**: `gdformat path/to/file.gd` (from `pip install gdtoolkit`). In Claude Code a hook runs it after every `.gd` edit, so agents there skip this step
- **Lint GDScript**: `gdlint path/to/file.gd`

## Testing

- **Unit tests** – GUT framework (`addons/gut/`), configured in `tests/.gutconfig.json`. Test files in `tests/unit/` with `test_` prefix.
- **GDScript warnings** – the editor's warnings come from the analyzer, which sends them to an attached debugger only (headless runs and `--check-only` print none). `python D:/dev/tabletop/tt-sim/tools/gdscript_warnings/collect.py --project <project dir> --out <file.tsv>` is a minimal debugger: it recompiles every script and prints counts by code and file (about 1 minute, exit 1 when any are seen; add `override.cfg` with `[network] limits/debugger/max_errors_per_second=1000000` beside project.godot if the count looks capped). Keep it at zero outside addons. `integer_division` is off in `project.godot` on purpose (index and pixel arithmetic such as `rows.size() / ROW_STRIDE` is everywhere and audited); `unused_signal` is off too. Fix the rest by renaming (a local named `name`, `log`, `seed`, `snapped`, `range` shadows a base property or builtin), never by blanket ignores.
- **Integration test scenes** – Runnable with F6 in Godot editor: `tests/test_glb_lights.tscn`, `tests/test_play_level.tscn`, `tests/test_client_waiting.tscn`
- **Native scatter library** (`native/`, docs/systems/scatter.md "Native path") – optional locally;
  CI builds it for every platform, tests with it and ships it ("CI/CD" below). Without
  it everything runs (start, lint, tests, exports) on the GDScript generator and
  `test_scatter_native.gd` shows as pending; with it, scatter jobs run natively and that test checks
  them against GDScript bit for bit. Build it with no Godot process of the project running (a
  loaded DLL is locked), then re-import:
  ```
  git submodule update --init native/godot-cpp
  scons -C native -j8 use_mingw=yes use_llvm=yes mingw_prefix=<llvm-mingw root>   # Windows, llvm-mingw on msvcrt
  scons -C native -j8                                                              # Linux, macOS
  godot --headless --import --path .
  ```
  Add `target=template_release` for the library release exports load. On this machine the
  llvm-mingw root is `C:/Users/hshore/scoop/apps/mingw-mstorsjo-llvm-msvcrt/current` and its `bin`
  must lead PATH for the build. The exact local command (PowerShell, verified 2026-10-25, S12c;
  the incremental rebuild takes seconds, a first build with godot-cpp about a minute; the result
  is `native/bin/libttscatter.windows.template_debug.x86_64.dll`, whose `version()` must read
  `ttscatter 11 curves water chunk fields wfield2 terra` (11 since card river-box: water_derive reads
  the hang key) or `test_scatter_native` fails, and `TerraDerive.version()` must read
  `TerraCore.NATIVE_VERSION`, now `terra 51 the river runs whole` (card river-ship: the continuous
  river and the snapped fall, mask 15, are the default; `TT_RIVER_PROFILE=0` and `TT_RIVER_SNAP=0` turn
  them off for A/B), `terra 50 the forming face pours` since card river-pour, `terra 49 the water ends at the brink` since card river-lip, `terra 48 the drape leaves its white to the face` since card river-box, `terra 41 the pool holds` since card
  fall-pool (the held front stops carrying a held line on once the pen is down on the fall's foot
  ground, so no pit opens where a turning stroke never goes), before that `terra 40 the fall faces
  down the ledge` since card fall-face (a fall faces the ground's downhill across its lip, not the drawn
  line, so it no longer swings as the pen crosses), before that `terra 39 the held fall holds`
  since card fall-final (a held river nearing a lip is carried on along the look-ahead ground to past
  the face's foot, so its fall lands as the pen crosses the lip; terra 35 and 36 came from card
  water-bits), before that `terra 34 held lip holds` since card water-draw-polish (a held river's end stays its half width behind a lip until the fall lands,
  so its round end never stands the upper water over the face), before that `terra 33 held foot holds` since
  card held-ease (a held fall's foot no longer flips by a point on float noise in an arc of exactly
  FALL_RUN, so its bottom does not alternate between held derives), before that `terra 32 held looks ahead` since
  card held-today (a held river's gap fill reads 4.5 m past the pen, so a gap the finished river bridges
  never shows a fall while held), before that `terra 31 steep steps fall` since
  card straight-falls (a steep step of 0.75 m up to 2.5 m is a fall record, not a chute; no bank fill
  under a fall's curtain), before that `terra 30 drawn order flows` since
  card river-direction (a drawn river is never flipped, held or settled; a gap under `GAP_M` is filled),
  before that `terra 28 held keeps its line` since card live-fall-steady, before
  that `terra 27 chute water level` since card water-chute-dry (WL follows a chute's ramp in its channel, and a river channel holding a
  sample over the ground wets it even where another river's bank cut controls it), before that
  `terra 26 water layer rect` since card water-held-tiles (`wl_rect` now covers every change kind 7 reads, WL, LN and H2, so a held
  pond's carve inside its old reach uploads its tiles; before it, card water-tiles-build's live
  water tile layers, `tile_bytes` kinds 6 and 7, over water-data-model's drawn river and dabbed pond
  kinds 18 and 19: rebuild `native/` after pulling it), or the terra tests fail):
  ```
  $env:PATH = "C:/Users/hshore/scoop/apps/mingw-mstorsjo-llvm-msvcrt/current/bin;" + $env:PATH
  scons -C D:/dev/tabletop/tt-sim/native -j8 use_mingw=yes use_llvm=yes mingw_prefix=C:/Users/hshore/scoop/apps/mingw-mstorsjo-llvm-msvcrt/current
  godot --headless --import --path D:/dev/tabletop/tt-sim
  ```
  In a worktree the `native/godot-cpp` submodule is empty: copy the main checkout's folder into
  it (`cp -r` the folder, then delete the copied `native/godot-cpp/.git` file so `git status`
  works) rather than fetching it, and build there so the main checkout's loaded DLL is never
  overwritten. To go back to GDScript only, delete `native/bin/`,
  `native/tt_scatter.gdextension` and `.godot/extension_list.cfg`, then re-import (Godot keeps a
  vanished extension in that list and errors at every start until it is deleted).

### Running tests from the CLI

`godot` must be on PATH (bash wrapper at `~/.local/bin/godot` pointing to the local install).

**Run all unit tests (headless)** with the sharded runner, which is the pre-push gate's test run
(user, 2026-10-22; about 81 s against about 600 s serial; `-n=<shards>` and `-gconfig=<config>`
are optional):
```
godot --headless --path . --script res://tools/gut_shards.gd
```
The serial form runs one ordered process, for debugging an order-dependent failure, not as the gate:
```
godot --headless --path . --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig.json
```

**Avatar work's inner loop** runs only the avatar and token tests (`tests/.gutconfig_avatar.json`
lists them by path: `test_avatar_*`, `test_board_token_*`, `test_draggable_token_*`,
`test_token_placement_*`, `test_token_state_serialization`, `test_water_zone`; 17 scripts, about
2.5 s of test time against the full run's minutes). Agents type it in this fixed form so it is
approved once:
```
godot --headless --path D:/dev/tabletop/tt-sim --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig_avatar.json
```
It is for iterating only: the full run above is still required before a commit. Add a new
avatar or token test script to the list when you create it.

**Three more named subsets** work the same way, each a list of script paths chosen by what
the script exercises (a script can sit in several). Times are GUT's own, measured 2026-10-09:
```
godot --headless --path D:/dev/tabletop/tt-sim --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig_authoring.json
godot --headless --path D:/dev/tabletop/tt-sim --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig_net.json
godot --headless --path D:/dev/tabletop/tt-sim --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig_ui.json
```
- `authoring` (73 scripts, about 220 s): in-game authoring and the map pipeline it feeds: the
  map document and its IO, the editor and its tools, terrain, ground, scatter, water,
  crossings, landforms, new maps, the palette, and loading or streaming a map into a level.
  Nearly the whole full run's time: the five landform recipe scripts alone take about 115 s,
  so narrow it with GUT's `-gselect=<part of a script name>` while iterating.
- `net` (27 scripts, under 1 s): NetworkManager, AssetStreamer and its flow control, map
  download and hashing, lobby, state sync, token network tracking, version gate.
- `ui` (49 scripts, about 10 s): menu and panel controls, the Visuals drawer panes, level
  cards and pickers, title screen, lobby screens, dialogs.

Add a new test script to every subset it belongs to when you create it.
`tests/unit/test_gut_subsets.gd` fails the full run if any subset lists a script that no
longer exists, so a rename has to update the lists.

**A GUT run never touches the real user's data.** `Paths` sees that the engine's script is
`gut_cmdln.gd` and points every per-user store (levels, settings, the asset cache and its index,
user packs, avatars, updates) at `user://_test_roots/gut_<process id>/` before any autoload
loads, so the command stays the fixed form above and tests can store, evict and delete freely.
`tests/gut_post_run.gd`, the `post_run_script` of every `tests/.gutconfig*.json` (a new config
must name it; `test_gut_subsets.gd` checks), deletes that root when the run ends. A test that
calls `Paths.use_data_root()` puts back the root it found (`Paths.DATA_ROOT` before the call),
never `SHIPPED_DATA_ROOT`. Not moved: the Level Editor's autosave (`LevelEditorHistory`, fixed
at `user://levels/_autosave/`) and the update installer's restart scripts, which only an
interactive session writes.

**Painter state is reset between scripts, by the runner.** Painted is the default look, so a script
that applies a level environment leaves the shared water materials, `FireLook.glow_mirrors`, the
fire and ghost painted flags and the like painted for whatever runs after it in the same process
(shard count and order decide who that is). `tests/gut_pre_run.gd`, the `pre_run_script` of every
`tests/.gutconfig*.json` (a new config must name it; `test_gut_subsets.gd` checks), connects to
GUT's `start_script` signal and calls `PainterStateReset.classic()` (tests/unit/painter_state_reset.gd,
which lists what it restores) before each script, so a test never calls it. A test that needs
Painted sets it itself (`RenderStyle.choice`, `FireVariants.set_painted`); one that needs Classic
needs nothing. New painter-related process-wide state goes into `PainterStateReset` (both
`classic()` and `dirty()`). `test_painter_test_isolation.gd` proves the hook in a child GUT process;
`gut_shards.gd --order=reverse|rotated` runs each shard's scripts in a hostile order.

**After a fresh clone or when new `class_name` scripts are added**, run the import step first (required once):
```
godot --headless --import --path .
```
Then run tests normally.

**After any batch of file renames/deletions** (e.g. an agent-driven refactor moving code between
files), run the import step again before reopening the editor, even if nothing new needs
registering. `.godot/` (gitignored, local-only) caches UIDs and editor session state; if it drifts
from what's on disk you'll see spurious `Unrecognized UID` or `Cannot load shader/script`
errors on next editor launch for files that were renamed or deleted. These are cache staleness,
not real bugs -- reimporting resyncs the cache. If they persist, delete the `.godot/` folder
entirely (safe, fully regenerated) and reimport. Prefer closing the GUI editor before a large
agent-driven restructuring pass and reopening it after, rather than leaving it open while files
change underneath it.

**Check for GDScript compilation errors** (loads the project, reports all parse/compile errors, exits):
```
godot --headless --path . --quit-after 1
```
Filter to just errors: pipe output through `grep -E "ERROR:|SCRIPT ERROR:"`.

**Lint a file:**
```
gdlint path/to/file.gd
```

### Headless testing cannot verify real rendering output

`--headless` runs Godot's dummy rendering driver, which accepts rendering-server
calls without error but cannot produce real pixels or reliably round-trip certain
GPU-resource state. Confirmed via direct probe: `MultiMesh.set_instance_transform()`
succeeds with no error under `--headless`, but `MultiMesh.get_instance_transform()`
always reads back an *identity* transform afterward, regardless of what was set --
reproduced with zero scene tree involvement at all, so it's not something caller
code can work around. If a GUT test needs to assert on a `MultiMesh`'s actual
per-instance transform values, don't round-trip through the `MultiMesh` API at all
-- isolate the pure transform-computing logic into its own function and test that
directly (see `ScatterGlbUtils._row_to_transform` and its tests in
`tests/unit/test_glb_utils_scatter_instances.gd` for the pattern, and
`MeshInstancingUtils.transform_relative_to`, which is public for exactly this reason).

More generally, if a bug report describes something that *should* be visible not
rendering (invisible geometry, wrong material, etc.), a headless GUT test that only
checks node/resource *existence* (right node type, right instance count, right mesh
assigned) can pass while the actual rendered result is still broken -- it proves the
data pipeline is wired correctly, not that anything is visible. To actually see
whether something renders, run a real scene non-headlessly and capture a screenshot:

```gdscript
# minimal probe pattern -- a Node3D script + matching .tscn, run via:
#   godot --path . res://path/to/probe.tscn
func _ready() -> void:
	# ... build/load the scene under test, add camera/light/WorldEnvironment ...
	pass

func _process(_delta: float) -> void:
	frames_waited += 1
	if frames_waited == 10:  # let a few real frames render first
		get_viewport().get_texture().get_image().save_png("user://probe_render.png")
		get_tree().quit(0)
```

This is how a real "textures baked correctly but scattered instances still render
completely invisible in-game" bug was actually root-caused (2026-08-05, see
terrain-paint's `CLAUDE.md` "Scatter Instances" section for the Blender-side half of
the story): headless checks confirmed the `MultiMeshInstance3D` was built with the
right instance count and mesh, but only a real Vulkan/Forward+ render -- comparing
the exact mesh+material against a forced-opaque copy of the same mesh side by side
-- revealed the real material was rendering nothing at all, isolating the bug to
material/UV handling rather than the instancing mechanism. `Camera3D.look_at()`
requires the camera to already be `is_inside_tree()`; use
`look_at_from_position(pos, target, up)` instead when building a probe scene
programmatically, since it doesn't have that requirement and works immediately
after construction.

Camera-view screenshots taken this way land under `user://` -- Godot's app-data
directory for this project (`%APPDATA%\Godot\app_userdata\TTSim\` on Windows), not
inside the repo -- so they're safe to leave behind but won't show up in `git status`
either way. Delete throwaway probe `.gd`/`.tscn` files (and their `.uid` sidecars)
from `tests/unit/` once done; they're not real tests and shouldn't be committed.

## Validation Bridge (MCP)

An MCP server that lets agents launch the game, interact with it, capture screenshots, query state, and validate code changes without human intervention. Registered as `tt-sim-validator` in Claude Code.

### When to Use

For visuals and anything a scripted run can repeat, use a render job first (`tools/render_jobs/README.md`): one `godot` command, real frames, PNG captures, and it quits by itself. Use the bridge for interactive checks a job cannot script (driving a dialog, probing live state, reproducing a reported bug), and stop the game as soon as each check is done. The workflow:

1. **After a code edit**: call `game_reload` to restart with new code
2. **Check for errors**: call `game_state` — look at `console_errors` for crashes
3. **Freeze the clock**: call `game_time` with `freeze` before driving anything. A frozen game
   cannot race your interaction, and screenshots show a settled world rather than whatever the
   renderer had mid-frame
4. **Find what to click**: call `game_controls`, then `game_click_control` by name. Only fall back
   to `game_click` with raw coordinates for 3D world clicks, which have no Control to name
5. **Advance deliberately**: call `game_time` with `step_until` and the condition you are actually
   waiting for, or `step` for an exact slice. Use `game_wait` only for real-time waits that game
   time cannot express
6. **Evaluate**: `game_screenshot`, `game_state`, and `game_eval` for anything the fixed state
   snapshot does not report
7. **Resume and stop**: `game_time` with `resume`, then `game_stop`. Idle instances waste resources
   and throttle later measurement runs

### Available Tools

| Tool | Purpose |
|------|---------|
| `game_launch` | Start Godot with the validation bridge. Call this first. Optional `scene` parameter for a specific scene |
| `game_stop` | Kill the running Godot instance |
| `game_reload` | Stop and relaunch. Use after code changes |
| `game_screenshot` | Capture the game window as PNG image. Optional `path` (absolute `.png` inside the project's user data folder or the OS temp folder, else rejected): writes the file and returns only `{path, width, height, bytes}`, no image tokens. Example: `{"path": "C:/Users/<you>/AppData/Local/Temp/shots/a.png"}` |
| `game_state` | Query game state: app state, tokens, UI panels, camera, scene tree, console errors, plus `frozen` and `time_scale` |
| `game_click` | Click at (x, y) window coords (same space as `game_screenshot` pixels, and what `game_controls`' `window_point` reports). Optional `button`: "left" (default), "right", "middle" |
| `game_drag` | Drag from (x1, y1) to (x2, y2) with interpolated motion |
| `game_key` | Press a key by name (e.g. "M", "Escape", "Home", "Space", "G"), or a modifier chord (e.g. "Ctrl+Z", "Shift+Alt+F") |
| `game_type` | Type `text` into a `LineEdit` or `TextEdit` the way a keyboard does: the field gets focus and each character goes in as a key event, so the game's handlers run. Optional `control` (node path, node name, the field's text or placeholder, or the text of the label before it; default: the focused field), `clear` (select all and replace, default append at the end) and `submit` (press Enter after). Replies with the field's resulting `text`, `text_changed` and `text_submitted` (and counts; the engine coalesces a frame's edits into one `text_changed`; a `TextEdit` has no `text_submitted`). A newline in `text` is an Enter key. Example: `{"text": "Mossy Hollow", "control": "Map name", "clear": true, "submit": true}`; honors the field's own limits (`max_length` cut `Hello 42 more` to `Hello 42 m` on the title screen's Seed field) |
| `game_scroll` | Mouse wheel at (x, y). Positive delta = zoom in, negative = zoom out |
| `game_wait` | Wait N seconds for animations/transitions to settle |
| `game_interact` | **Preferred for multi-step validation.** Execute a sequence of actions and return collected screenshots + state in one call |
| `game_time` | Deterministic time control: `freeze`, `step`, `step_until`, `resume`. Prefer over `game_wait` |
| `game_eval` | Evaluate a GDScript expression against the current scene and return the value. Prefix an expression with `@run user://probe.gd` to load that script and call its static `run(base)`; use it for anything Expression cannot do (loops, assignment, class_name statics). Godot caches scripts, so rename the probe after editing it. |
| `game_controls` | List Controls (max 200, with a `truncated` flag) with viewport-space rect and center. Sees dialogs parented to the window root. **The reported `center` is canvas space, which is NOT what `game_click` takes** — each entry also carries a `window_point`, the same center converted to window pixels, which `game_click` *can* take directly; or use `game_click_control` instead |
| `game_click_control` | Click a Control by name, path, or button text. The bridge converts canvas space to window space, so the caller does no coordinate math — prefer this over feeding `game_controls`' `window_point` to `game_click` by hand |

### game_interact Example

Instead of making 10 tool calls, send one batch:

```json
{
  "steps": [
    {"action": "click", "x": 960, "y": 540},
    {"action": "wait", "seconds": 0.5},
    {"action": "key", "key": "M"},
    {"action": "wait", "seconds": 0.3},
    {"action": "screenshot"},
    {"action": "state"}
  ]
}
```

Returns all screenshots and the final state in one response. Steps also include `type` (same fields as `game_type`, its report is returned) and `screenshot` with an optional `path` (the step then returns the file report instead of an image):

```json
{
  "steps": [
    {"action": "click_control", "query": "Advanced"},
    {"action": "type", "text": "BridgeTyped", "control": "Seed", "clear": true, "submit": true},
    {"action": "screenshot", "path": "C:/Users/<you>/AppData/Local/Temp/shots/seed.png"}
  ]
}
```

### game_state Response

```json
{
  "ok": true,
  "app_state": "PLAYING",
  "tokens": [
    {"network_id": "abc", "name": "Goblin", "position": {"x": 1, "y": 0, "z": 2}, "visible": true, "health": 30, "max_health": 30, "alive": true}
  ],
  "ui": {
    "RoomDrawer": {"open": false},
    "LevelEditPanel": {"open": true}
  },
  "camera": {"position": {"x": 5, "y": 0, "z": 5}, "zoom": 8.0},
  "scene_tree": {"name": "Root", "type": "Node3D", "children": [...]},
  "console_errors": []
}
```

Use `app_state` to verify scene transitions worked. Use `tokens` to verify token operations. Use `console_errors` to catch runtime errors.

### Validation Levels

1. **Smoke test** (each bridge session starts here): `game_reload` + `game_state` — catches compile errors and crashes
2. **Targeted interaction**: reason about what you changed and exercise that feature
3. **Acceptance criteria**: if the task specifies expected behavior, verify with screenshots + state

### What You Can vs. Cannot Catch

**Can catch**: crashes, missing UI, wrong colors (bold), features not responding to input, state corruption, layout obviously wrong, state that only settles after N frames (via `step_until`)

**Cannot catch reliably**: subtle animation timing, 1px alignment, slight color shades, performance regressions, drag interaction "feel", anything requiring a second game instance (multiplayer sync)

### Architecture

```
Agent → MCP Server (TypeScript, tools/mcp/) → TCP localhost:7777 → Validation Bridge (GDScript, addons/validation_bridge/)
```

The bridge only activates when Godot is launched with `-- --validation-bridge`. Normal gameplay and editor play are unaffected, and release builds do not contain it: the `ValidationBridge` autoload is `autoloads/validation_bridge_loader.gd`, which adds the bridge as its child (`/root/ValidationBridge/Bridge`) only on that flag and only when the script exists, and every export preset excludes `addons/validation_bridge/`. Registering the bridge script itself as the autoload would make an export log `Failed to instantiate an autoload` at startup (measured 2026-10-09).

### Troubleshooting

- **"Game is not running"**: call `game_launch` first
- **Launch timeout**: check that `godot` is on PATH, or set `GODOT_PATH` env var
- **Bridge not connecting**: port 7777 may be in use from a previous session. `game_stop` then `game_launch`
- **MCP server fails with `CONNECTION_CLOSED` at session start**: `node` is not on the PATH Claude Code inherits (fnm only sets it in the interactive PowerShell profile; `node --version` fails in both the Bash and PowerShell tools). `tools/mcp/run-server.cmd` resolves the newest fnm node itself, but only helps once the user-scope registration in `~/.claude.json` has `command` set to that file with no `args`. To run node from a tool call directly, prepend the fnm installation dir to PATH (`~/AppData/Roaming/fnm/node-versions/<version>/installation`). Fallback needing no MCP at all: launch `godot --path /d/dev/tabletop/tt-sim --windowed res://tests/test_play_level.tscn -- --validation-bridge` in the background and talk newline-delimited JSON to `127.0.0.1:7777`, one response per request (`state`, `screenshot`, `wait`, `input`, `freeze`, `step`, `step_until`, `resume`, `eval`, `controls`, `type`; `screenshot` takes an optional `path`)
- **A new or changed MCP tool is missing**: the server runs `tools/mcp/dist/server.js`, which is built (not committed; `dist/` is gitignored) with `npm run build` in `tools/mcp` (plain `tsc`, so `tsc -p tools/mcp/tsconfig.json` is the typecheck), and the MCP client must be restarted to pick it up. The game side (`addons/validation_bridge/`) is live on every `game_launch`. `game_screenshot`'s `path` is compared as spelled with the user data folder and the `TEMP`/`TMP`/`TMPDIR` folders (case-insensitive on Windows, dot segments resolved): if a Windows `TEMP` is an 8.3 short name, write the path in that spelling
- **Stale errors after reload**: `console_errors` accumulates since launch. Check timestamps/context
- **Clicks land on nothing / buttons do not react**: almost always a coordinate-space mismatch, not a broken bridge. `game_state` reports `viewport.window_size`, `viewport.viewport_size` and `viewport.hovered_control` — check `hovered_control` after a click to confirm what you actually hit before concluding anything else. `game_click_control` avoids this problem — the bridge converts the Control's canvas-space center into window space with `get_viewport().get_final_transform()` before injecting, so the caller does no coordinate math — and is the right default; reach for `game_click` with raw coordinates only for 3D world clicks, or with a `game_controls` entry's `window_point` (the same conversion, already applied) when a raw click is still needed. (This conversion was missing until it was measured: `click_control` used to inject the unconverted center, miss the Control, and still answer `{"ok": true}`, because it only ever checked that it had *found* the Control. Verify with `hovered_control` if a named click ever looks wrong.)
- **Controls on an overlay `CanvasLayer` are clickable, including the F3 debug render panel.** This project's code and notes used to say the `DebugRenderToggles` checkbox panel "cannot be driven by the validation bridge's injected mouse clicks" and that the cause was "still unexplained". Both claims were wrong. `game_click_control` on `Baked foliage AO` flips `toggle_baked_foliage_ao` reliably (measured 8/8 at a 1278x1360 window over a 1920x2043 viewport, frozen and running), and `hovered_control` afterwards names the `CheckBox` itself. What actually failed was a raw `game_click` sent at the center `game_controls` reported: canvas `(163, 679)` as a window coordinate lands at canvas `(245, 1020)`, which `hovered_control` shows as the `SubViewportContainer` — the 3D map — while the command still answers `{"ok": true}`. The same click at the converted window point `(108.5, 452)` toggles the checkbox. Three things that look like plausible causes are not: the perf-overlay container's `MOUSE_FILTER_IGNORE` (Godot skips only the IGNORE node itself and still hit-tests its children), the overlay `CanvasLayer`'s transform (identity), and the full-screen `TransitionOverlay`/`ToastContainer` Controls sitting on higher layers (both `MOUSE_FILTER_IGNORE`). The digit-key shortcuts (1-9, 0) remain the faster way to sweep all ten switches, but they are a convenience now, not a workaround
- **World viewport size** (rendersize, 2026-11-09): the 3D world SubViewport is sized in OUTPUT pixels (`WorldView`, `utils/world_view.gd`: the window's pixels from 1080p up to a 4K clamp), while mouse, `Camera3D` unprojection and ray casts stay in 1920x1080-based canvas units through its 2D size override. Read the screen extent from `WorldView.canvas_size(viewport)` (the visible rect), never `world_viewport.size` (output pixels). Pixel-authored shader effects multiply by the `world_px_scale` global (viewport height / 1080).
- **Viewport size**: `project.godot` sets a 1920x1080 base with `window/stretch/aspect="expand"`, so the viewport is NOT a fixed size — its height is `1920 / window_aspect`. A 1278x1360 window gives a 1920x2043 viewport, which quietly quadruples fill cost and invalidates any FPS number taken that way
- **Click coordinates and screenshots are both WINDOW pixels, not VIEWPORT pixels.** Under this project's normal `aspect="expand"` config the two already coincide, so no conversion is needed between a screenshot and a `game_click`/`game_drag`/`game_scroll` call. The exception is an `override.cfg` forcing `aspect="keep"`: a 1920x1080 viewport inside a 1278x1360 window is then letterboxed — scale 0.6656 with ~320px black bars top and bottom, so screenshot `(x, y)` becomes window `(x, y + 320)`. Read both sizes from `game_state` and convert in that case, or you will click empty space and conclude the bridge is broken. `game_click`, `game_drag` and `game_scroll` pass the caller's coordinates to the injector untouched, so that conversion (when needed) is on the caller — but it is no longer the only option: `game_click_control` does the conversion for you for anything that is a named Control, and is the reason to prefer it
- **A click "not working" may have worked**: `app_state` only changes on real state transitions, and `_get_scene_tree()` walks `get_tree().current_scene`, so anything parented to `get_tree().root` (dialogs, including the level browser) is invisible to it. `game_controls` is not blind to the window root, so it is the way to check whether a dialog actually opened; take a screenshot too before concluding a click failed
- **Bridge commands time out after 30 s**, except `step` and `step_until`, which get a budget derived from the frames they may run (the bridge's cap of 6000 frames is ~100 real seconds). A timed-out command is not canceled on the bridge — it finishes and answers late — so the client discards that late reply rather than matching it to whatever request is outstanding by then. The protocol has no request ids; this keeps the stream aligned but is not a substitute for them
- **A freeze does not survive a disconnect.** The bridge resumes normal time when its client goes away, so a crashed or timed-out agent cannot leave the game stopped for the next one. `game_state` reports `frozen` and `time_scale`, so check those first when nothing appears to move
- **The pause menu IS testable.** `Escape` used to appear to hang the bridge, because `scenes/root.gd` sets `get_tree().paused = true` and that stopped `_process` on the bridge autoload. It now runs with `PROCESS_MODE_ALWAYS`, so pressing `Escape` and driving the pause menu and Settings screen works normally. If a future autoload needs to stay live while paused, it needs the same process mode
- **Token drags work (10/10 since 2026-09-14, commits `4f84e92` and `fedc3df`).** They were 0/10 because the old third-party DragAndDrop3D addon (replaced by our own `DragController`, 2026-10-31) gated drag activation on a movement threshold that re-queried `get_viewport().get_mouse_position()` instead of reading the event's own `position`; a synthetic `InputEventMouseMotion` never updates that cached cursor, so the distance stayed 0 and the drag never began (a second instance of the same pattern sat in the drop-target raycast). The general rule: in an event handler compare against `event.position`, never a re-queried cursor. Two things that were tested and refuted, do not re-run them: unflushed input events, and a timing race against the game loop. `Input.warp_mouse` is no cure either, because the 3D world is in a `SubViewport` whose cached mouse position only updates from real OS motion
- **`game_state` token positions are frozen in offline play.** Its `tokens` array reads `GameState`, which `TokenSpawner._on_token_transform_changed` only updates when `NetworkManager.is_host()` is true, and offline it is not. A drag can succeed while `tokens[].position` reads "did not move", which cost three bogus 0/10 runs. Verify a drag with `game_eval` on the live body (`rigid_body.global_position`) or a screenshot; saving still works because `save_level` re-reads live tokens
- **`game_wait` ignores the time scale**, so it still works while the game is frozen — but a frozen game does not advance during it, so nothing happens. Use `game_time` with `step` when game time actually needs to pass
- **`step` only guarantees `_physics_process` state.** A step advances an exact number of physics frames, so anything driven by `_physics_process` advances exactly and repeatably. State driven by `_process` (camera smoothing, `_process`-based tweens) advances by however much wall-clock those frames happened to consume, and is NOT frame-rate independent even under `step`. It is still far more controlled than a bare `game_wait`, just not exact for `_process`-driven state
- **`game_controls` returns at most 200 Controls and says so.** The response carries a `truncated` boolean; when it is `true` the walk hit the cap, and a control you cannot find may be past the cap rather than absent from the scene. Narrow the search (`visibleOnly`) or use `game_click_control`, which matches by name/path/text rather than requiring you to spot the entry
- **`game_scroll` used to freeze every later click.** It injected a wheel press with no release, so the viewport's GUI mouse focus stayed on the Control under the cursor (the 3D view) and all following clicks went there, whatever they hovered. It now sends the release a real wheel sends (fixed 2026-09-26). If clicks stop registering after other synthetic input, look for a press without its release first
- **Brush strokes need real time.** Authoring's brushes deposit by time under the brush, so `game_drag` (11 frames) paints a faint trace and a frozen game paints nothing. Drive strokes from a `@run` probe that injects motion over real frames (the T6 probes did this with a node that sends a press, per-frame motion along a path, and a release)
- **Injected clicks cannot reach `OptionButton` popup menu items.** The popup is a Godot `PopupMenu`, which is a `Window`, not a `Control` — `game_controls` cannot see its entries and `game_click_control` cannot click them. Drive the popup with `game_key` (arrow keys, then Enter) instead. Note also that the popup drops the first keypress and resets to index 0 every time it opens
- **`game_eval` runs against the current scene, not the tree root.** Bare autoload names do not resolve — use `get_node("/root/GameState")` instead of `GameState`. `find_child` also needs `find_child("Name", true, false)` to see nodes added without an owner, which includes `GameMap`
- **`game_eval` cannot reach Godot engine singletons.** It evaluates the expression through `Expression`, which does not resolve global singletons like `Input` — an expression referencing `Input` fails to parse/resolve. Project autoloads are still reachable via `get_node("/root/<Autoload>")` as above; a true engine singleton (`Input`, `Engine`, etc.) is simply unavailable through `game_eval`
- Prefix an expression with `@run user://probe.gd` to load that script and call its static `run(base)`; use it for anything Expression cannot do (loops, assignment, class_name statics). Godot caches scripts, so rename the probe after editing it.

## CI/CD

- **GitHub Actions** – `.github/workflows/build.yml` exports Windows, macOS, and Linux builds on push to `main` or version tags (`v*`). Uses the `barichello/godot-ci:4.7.2` container, the same engine as local testing (`GODOT_VERSION` in the workflow, and both job images, kept in step; 4.7.0 until 2026-10-14).
- **Native scatter library** – build.yml first calls `.github/workflows/native.yml`, which builds `native/` (docs/systems/scatter.md "Native path") debug and release for Linux x86_64 (in `quay.io/pypa/manylinux_2_28_x86_64`, glibc 2.28), Windows x86_64 (cross-built on Linux with llvm-mingw `20261006` on msvcrt, the local toolchain) and macOS universal (minimum 10.12 / 11.0), as artifacts `native-<platform>-<target>` that each carry `native/tt_scatter.gdextension` too. `native-parity.yml` then runs `test_scatter_native` with the official 4.7.2 binary on Windows and on macOS (arm64, and x86_64 under Rosetta), debug and release libraries, beside the test job, which runs Linux's (release library first, then the full suite with the debug one). The three export jobs run beside them too (they need only native) and download every library; Godot puts the release library beside `TTSim.exe` and `TTSim.x86_64` and into `TTSim.app/Contents/Frameworks/`, sign-windows signs the exe, the native library's DLL and GodotSteam's DLL by name (never Valve's `steam_api64.dll`, which keeps Valve's signature), sign-macos signs the Frameworks dylibs before the executable and the app, and the Steam depots take the whole folders. The build fails on a compile command without `-ffp-contract=off`, a DLL importing a C or C++ runtime other than `msvcrt.dll`, a fused multiply-add in either macOS slice, a Linux library needing a newer glibc than the 4.7.2 export template, a parity mismatch, or a parity test left pending. Scripts: `.github/native/` (`build.sh`, `check_glibc.sh`, `parity.sh`).
- **Job graph** – native, then the test job, the Windows and macOS parity jobs and the three exports side by side; sign-windows and sign-macos need the exports, the test job and native-parity, and the release and the Steam upload need signing, so nothing is signed, released or uploaded from a run whose tests or parity failed (its export artifacts expire after a day). The exports ran after the tests until 2026-10-22. That graph is the `full` tier (next bullet).
- **Build tiers** (2026-11-04, user) – a push to `main` no longer publishes. build.yml's `plan` job picks one of three tiers: **verify** (a push to `main`): native Linux and Windows, the test job (tests, lint, Linux parity) and Windows parity, about 14 minutes with the test job (12 minutes) as the long pole, and nothing else (measured on `ci/cisplit`, run 41942937007, 2026-11-05); **full** (the nightly at 10:00 UTC, skipped when `main` has not moved in 25 hours, and a manual dispatch, whose default tier it is): verify plus the macOS library and parity, the three exports, and Windows signing and macOS signing and notarization (so an expired certificate or Apple agreement shows up at night), publishing nothing (about 21 minutes, run 41944687934, the test job slowed to 16 minutes by two other runs at the same time; Windows signing 1 minute, macOS signing and notarization 2.6 minutes); **publish** (a `v*` tag, or a dispatch with `tier=publish`): full plus the GitHub release and the Steam `testing` upload. native.yml and native-parity.yml take a `skip_macos` string input (a string so native.yml's own `ci/**` push trigger, where inputs are empty, still builds macOS). A newer push to `main` cancels a verify run still going (concurrency group `build-<ref>-verify`), so `gh run watch <id> --exit-status` on a superseded push ends canceled, not green: watch the newest push's run. Tag and dispatch runs are never canceled. Why: a push used to run the whole release chain, 18 to 38 minutes with the macOS jobs queueing, and publish a Steam testing build for every merge.
- **Import cache** – every job that imports the project first restores `.godot/imported` through `.github/actions/import-cache` (its header has the model and the probe): key `import-<OS>-<Godot version>-<hash of the git blob ids of every imported asset and its sidecar>`, with `restore-keys` on the prefix so a changed asset imports only itself. Godot skips an asset whose source and imported files still match their md5, whatever the modification times, but it does not notice a sidecar-only change without its filesystem cache, so after a partial restore the action deletes the imports of every asset whose sidecar line changed. The test job (main) or the branch check (branches) saves the Linux entry and each parity job its own OS's, right after the import; the export jobs only restore. Branch entries are scoped to the branch; main cannot read them. Measured on `ci/import-cache` (2026-10-22, runs 39852154818 and 39854620355): a miss imports in 2:44 on Linux and Windows and 5:59 on macOS; an exact hit restores in 2-4 s and imports in 13 s (Linux), 21 s (Windows) and 15 s (macOS). Entries: Linux 177 MB, Windows 23 MB and macOS 26 MB (the parity jobs import only the plain git assets, the LFS ones being pointer files there), so each asset change adds about 230 MB until old entries age out (7 days unused). The LFS entry (`lfs-<hash>`, about 163 MB) must never be evicted, and is read by every run, so least-recently-used eviction at the 10 GB limit takes old import entries first.
- **Testing CI changes without publishing** – a `workflow_dispatch` of build.yml from a branch is safe since 2026-11-04 as long as its tier is not `publish`: `gh workflow run build.yml --ref <branch> -f tier=verify` (or `full`, the default, which also exports, signs and notarizes) publishes nothing; never pass `tier=publish` from a branch. Pushing a `ci/<topic>` branch also runs native.yml (its `push` trigger; `native-ci` was its first) alone with the parity jobs and a branch-only check in the godot-ci container (the glibc check, Linux parity and the full suite with the library, the three presets exported with their files listed). Nothing is signed, released or uploaded; what stays unproven until a `main` push is the signing (it needs the secrets) and the Steam upload. The branch check takes LFS objects from build.yml's Actions cache, restored only and checked out offline (`git lfs checkout`), and the parity jobs need none, so branch runs spend no LFS bandwidth.
- **CI runs the sharded GUT runner** (2026-10-22) – build.yml `test` and native.yml `branch-check` run `tools/gut_shards.gd -n=2`, not the serial run (7.8-11.3 min). The Linux runner has 4 cores and 16 GB (printed in the step). Measured on branch `ci/gut-shards`: 4 shards 4.4 min but three wall-time budget tests failed under the load (sculpt raise per-frame parts, two 200 ft map budgets); 2 shards 5.75 min, green. The step fails if any shard log under `~/.local/share/godot/app_userdata/TTSim/gut_shards/` holds 'the native library is not built' (the old grep, now on the shard logs; a pending count cannot serve, since one golden-rows test is pending on every non-Windows run). Do not raise `-n` past half the cores without rechecking those budgets.
- **CI-only failures (2026-10-25)** – a red CI with a green local gate was three environment differences. (1) The Windows and macOS parity jobs had only LFS pointer files checked out: since the core library moved to `libraries/core` (GLBs and surface PNGs in LFS) `test_scatter_native` needs the real files (without them no biome serves, 0 rows), so the parity jobs restore build.yml's LFS cache (one cross-OS entry, `enableCrossOsArchive: true` on every LFS cache step) and `git lfs pull`. (2) `DirAccess.get_files_at` and `get_directories_at` skip dot-names on Linux and macOS but not on Windows, so a test that looks for a `.git` folder or `.DS_Store` saw it only locally; list with `DirAccess.open` and `include_hidden = true` (`LibraryImporter._listing`). (3) `PaletteLibrary.get_palette` compares the registry configuration once per process frame, and a test script that starts in the frame of the last read believed a scratch world's palette (`unknown asset id` in `test_scatter_apply` on Linux, flaky); `LibraryRegistry`'s root and settings setters now force the recheck. Read a CI failure with `gh run view <id> --log-failed` through a filter (`Failing`, `FAILED res://`, `[Failed]`), never saved to a file. Test CI changes on a `ci/<topic>` branch first (a `main` push runs only the verify tier since 2026-11-04 and publishes nothing, but it is still the shared build).
- **procgen is private, CI reads it with a token** (2026-10-28) – `procgen/` is a git submodule of the private `shoha/procgen`; the default `GITHUB_TOKEN` cannot read another private repo, so with `submodules: true` every run since procgen became a submodule failed in the Native jobs ("repository not found") and skipped test, export, signing, release and Steam. Now only godot-cpp is fetched in native.yml (`git submodule update --init native/godot-cpp`), and every job that imports the project (build.yml `test` and export, native-parity.yml, native.yml `branch-check`) runs `.github/actions/procgen-submodule` after its checkout, which fetches `procgen/` with the repository secret `PROCGEN_READ_TOKEN` (fine-grained personal access token, repository access only `shoha/procgen`, Contents read-only; its header has the creation steps and `gh secret set`). The token reaches git through `GIT_CONFIG_*` env vars, never the command line or the repo config. Callers of native-parity.yml pass `secrets: inherit`. The token expires: renew it before then (a missing or expired token fails the step with a clear message). Test changes on a `ci/<topic>` branch first (see "Testing CI changes without publishing"); only a tag or a `tier=publish` dispatch publishes.
- **Determinism workflow** (2026-10-28, card S9) – `.github/workflows/determinism.yml` is a separate workflow (no `needs` link either way, no release, signing or Steam effect) that runs `tools/determinism_report.gd` on ubuntu, windows and macos (arm64, and x86_64 under Rosetta) with the official 4.7.2 binary and prints MATCH/DIFF for all 79 pinned digests (procgen's building cases, the self-check, the 13 starter structures); all four legs matched the Windows pins on 2026-10-28 (run 40805097469). Which platforms run (2026-11-04): a `main` push touching `procgen`, `libraries/core/structures/`, the structure scripts or the fixture runs Linux and Windows only; macOS (arm64 and Rosetta) runs at night (10:30 UTC) when such a push-triggered run happened in the last 25 hours, on a `v*` tag, and on `workflow_dispatch` (use `gh workflow run Determinism --ref ci/<topic>`), so a macOS-only difference shows within a day and a tag always has all three; the tag run does not gate the release, so look at it before pushing a tag. A `plan` job builds the platform list (a job-level `if` cannot read the matrix); the table in it replaces the old static matrix, and a Godot version bump edits it. The workflow uses the `procgen-submodule` action and the shared LFS cache steps (the core library is not served from pointer files). A red run means a real cross-platform divergence: docs/systems/structures.md "Determinism" says how to read the DIFF lines.
- **Releases** – Tagged pushes (`v*`) create GitHub releases with build artifacts. `UpdateManager` checks for new releases and prompts in-app updates.
- **Versioning rule** – `project.godot config/version` is the single source of truth. It always holds the version being worked *toward*, not the one last shipped. CI reads it for every build; for tagged builds it validates the tag matches and fails the build if not.
- **Cutting a release** – Ensure `project.godot config/version` is set to the intended release version (e.g. `0.1.2`). Tag: `git tag v0.1.2 && git push origin v0.1.2`. CI validates tag == project.godot version. **Immediately after**: bump `project.godot` to the next version (e.g. `0.1.3`) and push — this ensures subsequent builds are correctly versioned as pre-releases of `0.1.3`.
- **What publishes** – only the publish tier (see "Build tiers"): a `v*` tag, or a dispatch with `tier=publish`. It creates the GitHub release (a **prerelease** `v<version>-build.<sha>` for a non-tag dispatch) with all three platform zips, and deploys the build to the Steam app's **`testing`** branch (`releaseBranch: testing` in `.github/workflows/build.yml`). The default Steam branch only changes on a release you set live. Until 2026-11-04 every `main` push published; now a `main` push publishes nothing, so testers get a build when a tag or a publish dispatch says so, not on every merge.
- **What a release contains** – All three presets in `export_presets.cfg` share one `exclude_filter`: `tests/`, `tools/`, `docs/`, `addons/gut/`, `addons/validation_bridge/`, the editor-only addons (`icon_explorer`, `theme_gen`, `theme_gen_save_sync`) and `themes/dark_theme.gd` (the theme generator; the game loads `themes/generated/dark_theme.tres`). Measured on a pack-only export of the Windows preset on 2026-10-09: 3014 files and 106.2 MB before, 1731 files and 83.9 MB after. Without it, `all_resources` also shipped `tools/mcp/node_modules/*.json` and any gitignored PNGs under `docs/plans/`. A new dev-only folder belongs in that filter on all three presets, and runtime code must never load from an excluded path. `godot --headless --path . --export-pack "Windows Desktop" <dir>/x.zip` needs no export templates and lists what ships.
- **Hotfixes** – Branch from the release tag, apply the fix, tag a patch release (e.g. `v0.1.2.1`), then merge the fix back to main if applicable.

## File Layout

```
autoloads/                  # Singletons, static class_name scripts, and facade sub-components
resources/                  # Custom Resource classes (LevelData, TokenState, TokenPlacement, TokenConfig, AssetPack)
scenes/                     # States (incl. states/authoring), board_token, effects, level_editor, level_loader, terrain, ui
utils/                      # GlbUtils, SerializationUtils, EnvironmentPresets, TabUtils; map document, palette, scatter generator
native/                     # C++ GDExtension: the native scatter generator (SConstruct, src/, thirdparty/, godot-cpp submodule; bin/ and the .gdextension are built, gitignored)
libraries/core/             # The shipped core content library (plantgen's output, Git LFS; keep-importer sidecars; docs/systems/library.md)
assets/fire/                # the fire's baked books (Git LFS; tools/fire_sim/README.md)
tools/render_jobs/          # 1920x1080 scripted render jobs for look judgments (README inside)
shaders/                    # GLSL shaders (lo-fi, token ghost, selection glow)
themes/                     # painted_theme_base.gd + paper/glass leaves → generated/*.tres
tests/                      # GUT unit tests + runnable test scenes (F6 in editor)
tools/                      # Python scripts (audio normalization, hooks, manifest generation)
tools/mcp/                  # TypeScript MCP server for agent validation bridge
addons/validation_bridge/   # In-game validation TCP server, started by autoloads/validation_bridge_loader.gd
docs/                       # Authoritative documentation
assets/                     # Audio, icons, models, maps
.github/                    # CI/CD workflows
.cursor/rules/              # Cursor IDE rules for AI agent guidance
```
