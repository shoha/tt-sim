# TTSim – Agent Quick Reference

**TTSim** is a Godot 4.7 tabletop simulator (GDScript). This file is the quick reference: each rule
in a sentence or two, with a pointer to the page that holds the detail.

**Before editing or committing, read [CLAUDE.md](CLAUDE.md)** (any harness, not only Claude Code): the
file editing rules (CRLF working copies, `.uid` sidecars), the Godot CLI forms and the
**Pre-Push Gate**, which is required before every push.

## Essential Reading

| Document | Purpose |
|----------|---------|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Project structure, state management, autoloads, systems |
| [docs/README.md](docs/README.md) | Quick start, common API usage |
| [docs/CONVENTIONS.md](docs/CONVENTIONS.md) | Project-wide rules, RPC patterns, signal cleanup, token hierarchy, camera, settings, threading, gotchas |
| [docs/THEME_GUIDE.md](docs/THEME_GUIDE.md) | UI theme variants, typography, colors, UI primitives |
| [docs/UI_SYSTEMS.md](docs/UI_SYSTEMS.md) | UIManager, dialogs, toasts, overlays, menu design language |
| [docs/UI_TASTE.md](docs/UI_TASTE.md) | The bar UI looks are judged against: rule ids, anti-patterns, the owner's verdicts |
| [docs/ASSET_MANAGEMENT.md](docs/ASSET_MANAGEMENT.md) | Asset packs, model loading, caching |
| [docs/ASSET_PIPELINE.md](docs/ASSET_PIPELINE.md) | Contract with the producers (plantgen's core library, terrain-paint): GLB names, extras, attributes, materials, budgets, round-trip checks |
| [docs/MAP_AUTHORING.md](docs/MAP_AUTHORING.md) | In-game map authoring hub: decisions, where each system is documented, verification status, open work |
| [docs/systems/](docs/systems/README.md) | One doc per system (water, terrain, scatter, palette, library, map document, authoring, painter, structures and more): the single home for its map, model, runtime and history |
| [docs/NETWORKING.md](docs/NETWORKING.md) | Multiplayer, Steam networking, sessions, state sync, version gate |
| [docs/lighting-and-environment.md](docs/lighting-and-environment.md) | Environment presets, map defaults, sky, sun, water look, weather, in-game editing |
| [docs/PERFORMANCE.md](docs/PERFORMANCE.md) | What costs what, measured wins, and how to measure without fooling yourself |
| [docs/history/performance_log.md](docs/history/performance_log.md) | The performance build log, in the order it was written (history: the reference is `docs/PERFORMANCE.md`) |
| [docs/SOUND_EFFECTS.md](docs/SOUND_EFFECTS.md) | Audio files, wiring, normalization, adding new sounds |
| [docs/TESTING.md](docs/TESTING.md) | GUT runs and subsets, test data isolation, import step, warnings, native library build, headless limits |
| [docs/VALIDATION_BRIDGE.md](docs/VALIDATION_BRIDGE.md) | The MCP bridge's tools, response shapes and troubleshooting |
| [docs/CI.md](docs/CI.md) | Workflows, build tiers, native jobs, caches, determinism, CI-only failures, what ships |
| [docs/RELEASE_CHECKLIST.md](docs/RELEASE_CHECKLIST.md) | The release steps in order |

## Tech Stack

- **Engine**: Godot 4.7
- **Language**: GDScript (plus a C++ GDExtension in `native/`)
- **Physics**: Jolt Physics
- **Renderer**: Forward Plus
- **Networking**: GodotSteam (SteamMultiplayerPeer, Steam Lobbies)

## Key Conventions

### Code and project rules

- **American English** – code, comments, docs and UI text use American spelling; saved-data IDs, procgen names and third-party texts keep theirs, and renamed save keys are still read under the old spelling. The list: `docs/CONVENTIONS.md` "American English"
- **Comments state the present** – a comment says what the code does and why it must be so: no card names, dates, quoted verdicts or what the code used to do; that history goes in the commit message. A measurement that justifies a constant stays, with its number
- **A settled switch is deleted** – a flag or A/B path added to compare options goes, with its losing side, tests and docs, in the change that records the choice. A switch that must stay is listed in its system doc's "Current path" block (`docs/systems/README.md`)
- **File size** – at most 1000 code lines a script (comments and blanks do not count; `tests/unit/test_code_lines.gd`, which covers the whole gdlint line's folders), about 400 as a target. Split by responsibility into a piece that owns part of the model, never into a satellite of static functions that take their parent
- **Types across lazy loading** – type a reference with its class unless that would grow the start-up script graph (`tests/unit/test_boot_graph.gd`); then use an abstract seam base, and keep by-string calls to a native class inside one owner. `docs/systems/lazy_loading.md`
- **Static classes** – `Constants`, `Paths`, `NodeUtils`, `TokenPermissions`, `SerializationUtils`, `EnvironmentPresets`, `ScaleUtils` and `MapOverlayUtils` are `class_name` scripts, not autoloads: global constants and static utilities without a Node in the tree
- **Autoloads** – UIManager, LevelManager, AssetManager, NetworkManager, EventBus, GameState, NetworkStateSync, AudioManager, UpdateManager, InputProfile, PerformanceMonitor, Wind, ValidationBridge (`project.godot`; what each does and how they depend on each other: `docs/ARCHITECTURE.md` "Start here"). Reference them directly (`AssetManager.method()`), never via `has_node("/root/X")` or `get_node("/root/X")`
- **EventBus** – a small autoload for signals that genuinely span systems (`pause_requested`, `resume_requested`, `state_changed`, `open_editor_requested`, `foliage_library_changed`, `biome_designer_requested`). A player's leave is `NetworkManager.player_left`, not an EventBus signal (`docs/NETWORKING.md` "Disconnecting"). Prefer direct signals parent to child
- **Shared constants** – values shared across files live in `Constants` (`LOFI_DEFAULTS`, `NETWORK_TRANSFORM_UPDATE_INTERVAL`, ...); the settings path is `Paths.SETTINGS_PATH`, never a literal `"user://settings.cfg"`. Single-file magic numbers get file-local constants
- **State stack** – Root manages states: `change_state()`, `push_state()`, `pop_state()` (`docs/ARCHITECTURE.md`)
- **UIDs** – `.uid` files are generated; never edit them. A new `.gd` gets its sidecar from `godot --headless --import --path .`; `git add` it before committing
- **@onready references** – use the unique-name form `%NodeName` (`unique_name_in_owner = true` in the `.tscn`), not `$Full/Path`; every existing scene does this
- **Signal cleanup** – disconnect autoload signals in `_exit_tree()` for non-autoload nodes, guard with `is_connected()`, use `CONNECT_ONE_SHOT` for transient signals, and guard `call_deferred()` callbacks with `is_instance_valid(self)`. Patterns: `docs/CONVENTIONS.md` "Signal Disconnection"
- **Process optimization** – call `set_process(false)` / `set_physics_process(false)` in `_ready()` unless the node must tick at once; turn it on when work begins and off when idle
- **Pool tasks never wait for low-priority work** – the pool runs low-priority tasks on few threads (one on CI's runners), so a low-priority task that waits on low-priority work can hang for good. Dispatch from the main thread and poll instead: `docs/CONVENTIONS.md` "Threading Gotchas"
- **Settings persistence** – each system reads and writes its own section of `Paths.SETTINGS_PATH`; check `ConfigFile.load()`'s result before overwriting (ignore `ERR_FILE_NOT_FOUND`, warn on others). `docs/CONVENTIONS.md` "Settings Persistence"
- **Destructive file operations** – never write a recursive delete (or a delete of a folder given by a configurable string) outside `SafeDelete` (`utils/library/safe_delete.gd`), because `""` and `"."` mean the project folder in a developer run and a bad root once emptied a whole worktree (2026-10-24).
  Roots come from `LibraryPaths.resolve`, new deletable folders get `SafeDelete.mark`, tests clean up with `ScratchDir.clear`, and destructive probes run only in a scratch project. `docs/systems/library.md` "Destructive operations"
- **`--script` tools are launchers** – a `--script` main script compiles before the autoloads exist, so game classes that name an autoload compile broken and skip their `static var` initializers. A tool that builds game content loads its `*_run.gd` implementation in `_initialize`. `docs/systems/structures.md` "Determinism"

### Camera, input and map tools

- **Camera rig** – the view is each viewer's own and never synced: `CameraController` holds the home basis, `CameraView` owns snap yaw and pitch, the sun stays fixed in the world, and the pure maths is `CameraRig` / `CameraYaw` / `CameraPitch`. Keys, rules and the foliage-shadow traps: `docs/CONVENTIONS.md` "Camera System"; token pins at top-down pitch: `docs/UI_SYSTEMS.md`
- **Eye view** – `EyeView` (V, F9, or tilting past home) glides down to a walking eye at 1.6 m; a play view only, authoring is orbit-only. `docs/systems/eye_view.md`
- **Scale convention** – 1 world unit = 1 meter (glTF). `LevelData.grid_cell_size` adapts meters to game units; use `ScaleUtils` for every distance conversion and format
- **Modal map tools** – `MeasureTool`, `SunGizmoTool` and authoring's `BrushTool` share one contract (`is_active`, `activate`, `deactivate`, `toggle`, `handle_input`, `toggled`); `GameMap` owns them and keeps them mutually exclusive. `docs/CONVENTIONS.md` "Modal map tools"
- **Deferred pointer raycasts** – drag-and-drop and measure raycasts run at most once per frame in `_process`; input handlers only record the pointer. `docs/CONVENTIONS.md` "Deferred pointer raycasts"
- **Measure tool, grid overlay, grid snap, drag ruler** – `MeasureTool` (M; Tab cycles Line, Sphere, Cylinder), `GridOverlay` (G, a depth-projected cell tint), `DragController` snap (Shift for free move) and `DragRuler`, all owned by `GameMap`, with overlays built by `MapOverlayUtils`. `docs/ARCHITECTURE.md` (Scale & Measurement, Grid Overlay, Drag Ruler) and `docs/UI_SYSTEMS.md`

### UI

- **CanvasLayer ordering** – layer numbers live in `Constants` (`LAYER_*`); toasts draw on `LAYER_TOAST` above every scrim and a sheet over a dialog uses `LAYER_SUBDIALOG`. Check the screen-region comments before adding UI. `.cursor/rules/canvas-layers.mdc`
- **mouse_filter** – set `mouse_filter = IGNORE` on pure layout containers; only interactive controls and modal backdrops keep `STOP`
- **Button shadows and scrolls (`ShadowGutter`)** – a scroll or clipping control cuts the shadow and focus ring of a button at its edge, so wrap every scroll that hosts buttons with `ShadowGutter.wrap(scroll, kind)`; `test_shadow_gutter.gd` fails on a clipped shadow and a new panel adds itself there. `docs/THEME_GUIDE.md`, `docs/UI_SYSTEMS.md`
- **Level list flow** – `TitleScreen`'s `LevelGrid.provider` supplies the cards; Host, Join and Play Solo load the level through `Root` and `SessionFlow` (a session is a room first), and the table moves between shelf maps through `TableMover`. `docs/NETWORKING.md` "Sessions: the room and the table" and "Table moves", `docs/UI_SYSTEMS.md`
- **In-game editing** – `LevelEditPanel` (a rail-mode `DrawerContainer` of `LevelEditPane`s) edits map, lighting, environment, post-processing and weather live; `LevelVisualState` is the snapshot Cancel and Save restore, `LevelPlayController.apply_visual_state()` the one apply path, and `VisualBroadcastThrottle` merges broadcasts. `docs/lighting-and-environment.md` "In-Game Edit Panel"

### Networking

- **Same-version gate** – joining requires exactly the host's game version and network protocol (`VersionGate`, `utils/version_gate.gd`). Bump `VersionGate.PROTOCOL` in any change to an RPC or a message layout, since two dev builds of one version can differ on the wire. `docs/NETWORKING.md` "Same-version gate"
- **Library transfer** – a client missing a map's collection asks the host for a partial library (only the used assets), after the player agrees once per collection; everything a peer sends is checked before it is written, and core, official and the player's own ids are never replaced. `docs/systems/library.md` "Multiplayer", `docs/NETWORKING.md` "Library Transfer"

### Maps, loading and rendering

- **Map loading** – `GlbUtils.load_map_async()` (or `load_map()`) for maps, with full post-processing from `res://` or `user://`; `GlbUtils.load_glb_with_processing_async()` for other GLBs; `AssetManager.get_model_instance()` for tokens and cached models
- **Duplicate mesh instancing** – `MeshInstancingUtils.process_duplicate_mesh_instancing()` runs last in the map pipeline and collapses 25+ small nodes sharing one Mesh into a MultiMesh. Read its limits in `docs/ARCHITECTURE.md` "Map Loading Flow" before extending it
- **Environment system** – layers: `PROPERTY_DEFAULTS`, then map defaults (extracted at load, never saved), then the named preset, then user overrides; apply with `EnvironmentPresets.apply_to_world_environment()` and its `map_defaults`. Sun and shadow are a separate `SunSettings` in `LevelData.visual_settings.sun`. `docs/lighting-and-environment.md`
- **Weather effects** – `WeatherRenderer` draws combinable rain, snow, wind particles and fog from `LevelData.weather` (`WeatherSettings`), created and freed per level by `GameMap`. `docs/lighting-and-environment.md` "Weather Effects"
- **Water look and ripples** – per-level water tuning is `WaterSettings` (`water_overrides`) with `WaterPresets`' three groups; `WaterRippleRegistry.flush_disturbances()` is the only writer of the shared disturbance uniform. `docs/lighting-and-environment.md` "Water Look"
- **Foliage wind sway** – per-level tree and grass sway overrides are `FoliageSettings` (`foliage_overrides`), baked at load and re-tunable live. `docs/lighting-and-environment.md` "Data Storage", `docs/systems/wind.md`
- **Zoom-keyed ground thinning** – ground cover thins as the camera zooms out (`FoliageDensityController`, `GroundThinner`), per user and never networked; trees, rocks and decor draw in full. Instances are built in a shuffled order so any prefix is an even sample. `docs/PERFORMANCE.md`, read before any rendering optimization
- **Spatial foliage chunking** – `ScatterChunker` splits scatter species into world-space cells at import so culling can drop off-screen foliage; a split species gets a `_c<x>_<z>` suffix. `docs/PERFORMANCE.md`
- **Painted look** – `RenderStyle` (the sole look: Painted mood/sheet/enclosed resolver) with the `PainterSheet` and `PainterScene` in `painter/`. Tones live in the sheet, never in code, and the sun's direction is always the level's. `docs/systems/painter.md` (its build log, history only: `docs/history/painter_log.md`)

### Content libraries and palette

- **Content library** – a data-only folder (GLBs, catalog, biomes, surfaces) compiled into the palette; `LibraryRegistry` is the only module that lists or reads folders, a library mesh comes only from `AssetStore`, a surface only from `SurfaceStore`, and code-named surfaces and biomes from `LibraryBindings`. `docs/systems/library.md`
- **Palette** – `PaletteLibrary` serves the libraries behind the virtual root `PaletteLibrary.DEFAULT_ROOT`; `validate_palette` is a whitelist, so a new rule field the scatter reads must be added to it. `docs/systems/palette.md`
- **Foliage library** – change the served libraries through `FoliageLibrary.apply()` / `refresh_libraries()`, never `PaletteLibrary.clear_cache` alone (the wind representatives go stale). `docs/systems/palette.md` "Serving the palette"
- **Collections manager** – the player calls libraries "Collections": every label goes through `LibraryNames` (a test scans for the word in literals) and every failure reason through `LibraryReasons`; changes end in `LibraryImportFlow.refresh_all()`. `docs/systems/library.md` "Collections manager UX pass"
- **Biome designer** – `BiomeDesignerModel` (pure, patch ops with inverses) behind the designer scenes, opened onto the `ProvingGround` map and never autosaved; an edit regenerates only the rows whose rule changed. Official and `core` libraries are read-only. `docs/systems/biome_designer.md`

### Authored maps

- **Map document** – `map.ttmap` (`MapDocument`, `MapDocumentIO`) beside or instead of `map.glb`. It is untrusted network input: read `docs/systems/map_document.md` before extending it
- **Authoring mode and brushes** – `Root.State.AUTHORING`, `AuthoringController`, `BrushTool`, `AuthoringEditor`, save, autosave and undo: `docs/systems/authoring.md`
- **Terrain, scatter, water** – `docs/systems/authored_terrain.md` and `terraform.md` (the ground), `scatter.md` (`ScatterGenerator`, `AuthoredScatter`), and `water.md`, `waterfalls.md`, `crossings.md`; read the one you touch before editing its code
- **Walls, settlements, structures** – `docs/systems/walls.md`, `settlements.md` and `villages.md` (the Village tool), `structures.md` (buildings rebuilt by every peer from a recipe; contract in `docs/ASSET_PIPELINE.md`)
- **procgen module** – `procgen/` is a submodule shared with plantgen: pure GDScript that may never reference a game class. Change it in its own repo and move the pin here. `docs/systems/procgen.md`
- **Character figures** – rebuilt from a recipe on one driver body (`utils/driver_slice/`), built by `tools/character_pipeline/`. Never hand-edit `assets/driver_slice`; rebuild it. `docs/systems/characters.md`

## Adding Features

- **New state**: add it to the `Root.State` enum and implement `_enter_*_state()` / `_exit_*_state()`
- **New shader** (`.gdshader` under `shaders/`): list it in `GraphicsWarmup.COVERED_SHADERS` (`utils/graphics_warmup.gd`) if a map load or the title uses it, or in `EXCLUDED_SHADERS` with a reason; `test_graphics_warmup.gd` fails until you do
  - A covered shader that draws new geometry also needs a sample from its owner's `warmup_samples()` (a new owner goes in `GraphicsWarmup.sample_sources()` with a label in `sample_labels()`; a structure shader goes in `StructureWarmup.SAMPLE_SHADERS`)
  - Editing a covered shader or anything it `#include`s re-runs the players' first-launch warm-up, by design. Shaders built in code (`Shader.new()`) are invisible to the test: move one to a `.gdshader` file to list it, or leave it out on purpose
- **New autoload**: only for a true service with runtime state; pure constants and utilities are `class_name` static classes, and implementation details of existing systems should be facade sub-components. Decision flowchart: `.cursor/rules/autoloads-and-globals.mdc`
- **New UI panel (in-scene)**: extend `AnimatedVisibilityContainer` and register with `UIManager.register_overlay()` for ESC handling; compose `scenes/ui/primitives/` (IconButton, IconRail, TileRow, Foldout, PropertyRow) rather than raw Buttons. `docs/THEME_GUIDE.md` "UI Primitives"
- **New UI overlay (full-screen dialog)**: extend `AnimatedCanvasLayerPanel` and override `_on_panel_ready()`
- **New menu screen**: a `MenuHeader` (`setup(title, caption, closable)`, sentence case), exactly one accent primary from `UiActions.primary()` and every other action `UiActions.secondary()` with an icon, the footer right-aligned (secondary first, primary last), and the body staggered in with `UiMotion.stagger_in`.
  `Success` / `Danger` fills belong only to `ConfirmationDialogUI`'s confirm. `docs/UI_SYSTEMS.md` "Menu Design Language"
- **New slide-out drawer**: extend `DrawerContainer` and set `edge`, `drawer_width`, `tab_text` in `_on_ready()`; a drawer with unsaved edits overrides `_can_close_from_tab()` and uses `set_tab_badge()`, and a multi-pane drawer sets `rail_items` (see `LevelEditPanel`)
- **New title action**: add it in `TitleScreen._build_left_column()` with `UiActions.secondary()` (or `primary()` for a tall captioned action like Host or Join)
- **New level/token logic**: see LevelPlayController, BoardTokenFactory (tokens MUST be created by the factory), GameState and TokenPermissions. Removal, rename and duplicate go through `TokenSpawner`, the single owner of token storage, `TokenPlacement` and `GameState`; never `queue_free()` a token outside it
- **New RPC**: `@rpc` with an `_rpc_` prefix, `Array` rather than `Vector3` parameters, and signals emitted from the RPC method (`docs/CONVENTIONS.md` "RPC Patterns"); bump `VersionGate.PROTOCOL`
- **New lighting preset**: add it to `EnvironmentPresets.PRESETS` and to a group in `PRESET_GROUPS` (the Tone picker is built from the groups; `test_environment_presets_groups.gd` checks) and map it in `RenderStyle.MOOD_FOR_PRESET`
- **First-class Season & shared Atmosphere UI**: `Season` (`Summer` / `Autumn` / `Winter`) writes `LevelData.look["mood"]` directly (`RenderStyle.SEASONS`, `SeasonPicker`), shared across `NewMapDialog`, Level Creator (`AuthoringAtmosphereCard`), and Gameplay (`LevelEditPanel` / `SkyPane`, `SunPane`, `WeatherPane`)
- **New third-party asset, addon or library that ships**: add it to `THIRD_PARTY_LICENSES.md` and `data/third_party.json` (the Licenses page reads it; notice texts inline or under `data/licenses/`, and a notice elsewhere needs a pattern in every export preset's `include_filter`). `test_third_party_licenses.gd` fails when they differ; an addon the export leaves out goes in `not_shipped`
- **New environment property**: add it to `PROPERTY_DEFAULTS`, `_apply_config_to_environment()`, `extract_from_environment()` and the `LevelEditPanel` controls. Sun and shadow properties go on `SunSettings` instead (field, `to_dict()`, `from_dict()`, `DefaultSun.apply()`, the Sun pane). `copy_settings()` needs a line only for a nested `Resource` field
- **New level schema field**: add the `@export` and update `to_dict()` / `from_dict()` / `duplicate_level()`. If an existing field's shape changes, bump `LevelData.FORMAT_VERSION`, add a migration branch in `from_dict()` and a test that old payloads still load
- **New live-synced visual property**: about six edits: the `LevelData` field (with `to_dict` / `from_dict` / `duplicate_level`), the field and one-liners in `LevelVisualState` (`from_level_data`, `apply_to_level_data`, `copy`, `to_broadcast_dict`, `patch_from_broadcast_dict`),
  one line in `LevelPlayController.apply_visual_state()`, and a `PropertyRow` in its pane with `load_state` / `write_state` lines (hints and a formatter when the unit is not obvious). For a late join also add its key to `LevelVisualState.LEVEL_DICT_MIRROR_KEYS`. The recipe in code: `resources/level_visual_state.gd`'s header
- **Level editor**: undo and redo (`Ctrl+Z` / `Ctrl+Y`) and autosave (every 30 s, recovered on startup); "Build map in game" hands the level to authoring mode
- **New authoring tool**: one descriptor, its handler, its pane and a test. The `ToolDescriptor` subclass in `scenes/states/authoring/tools/` is added to `ToolRegistry._make()`, which the rail, drawer, pick and F1 help read
  - The pane is its own class, returned from `build_pane` and wired in `connect_pane`; put gestures in a wrapped hint label, never in the `MenuHeader` caption, which does not wrap
  - The handler is a `BrushMode` subclass (contract in `brush_mode.gd`) named in the descriptor's `brush_mode`; a line tool uses the shared `LineGesture` and `LineRibbon`. The mode reaches only the editor and the host `BrushTool`, never `AuthoringController`, so a play-side tool can host it
  - The edit goes in `AuthoringEditor` or an editor beside it: replace `document` arrays (never resize in place), refresh through `_refresh(sample_rect)`, record one `AuthoringHistory` entry with `bytes`, emit `edited`. `test_tool_registry.gd` checks the rail, pane and help; add the tool's own test. Details: `docs/systems/authoring.md` "Tools"

## Documentation

After architectural or API changes, update the doc that covers the area (the **Essential Reading** table).
A system doc under `docs/systems/` is the single home for that system's map and model; `docs/ARCHITECTURE.md` keeps one paragraph and a link per system, and this file holds rules and pointers, never a system's map.
Reference docs describe the system as it is; history goes in commit messages and each doc's log. Common triggers:

- **New or changed API** (functions, signals, autoloads) – `docs/ARCHITECTURE.md` and this file's Key Conventions (or the system doc, for a system that has one)
- **Changes to a system with a doc in `docs/systems/`** – that doc; `ARCHITECTURE.md` keeps only its paragraph and link
- **Scene tree changes** (new nodes, reparenting) – the Scene Hierarchy in `docs/ARCHITECTURE.md`
- **Asset/model loading changes** – `docs/ASSET_MANAGEMENT.md`
- **UI system changes** – `docs/UI_SYSTEMS.md`
- **UI look changes** – judge against `docs/UI_TASTE.md` (rule ids, anti-patterns, the owner's verdicts; `tt-sim-ui-critic` reviews the `ui_tour` captures) and add each new verdict there
- **Environment/lighting/weather changes** – `docs/lighting-and-environment.md`
- **New conventions or patterns** – this file (a short rule and a pointer) and `.cursor/rules/project-overview.mdc`; the detail goes in `docs/CONVENTIONS.md` or the system doc
- **New gotchas or coding patterns** – `docs/CONVENTIONS.md`
- **New RPC or network patterns** – `docs/CONVENTIONS.md` and `docs/NETWORKING.md`
- **Measure, grid or other gameplay tool changes** – `docs/ARCHITECTURE.md` (Scale & Measurement, Measure Tool, Grid Overlay, Grid-Snapped Movement, Drag Ruler) and `docs/UI_SYSTEMS.md` (the same tools)
- **Testing, bridge or CI changes** – `docs/TESTING.md`, `docs/VALIDATION_BRIDGE.md`, `docs/CI.md`
- **Performance work** – start from `docs/history/performance_log.md` "Performance audit 2026-11" and add a measured section there.
  Its wins are held by deterministic counters (`tests/unit/test_perf_budget.gd`, limits in `tools/perf_budget_counters.gd`; `godot --headless --path <project> --script res://tools/perf_budget.gd` prints the table): a change that trips one either undoes a win or must measure and justify a new limit

## Formatting

After editing files, format them so output matches project style (`.cursor/rules/formatting.mdc`).

- **GDScript**: `gdformat path/to/file.gd` (from `pip install gdtoolkit`). In Claude Code a hook runs it after every `.gd` edit, so agents there skip this step
- **Lint GDScript**: `gdlint path/to/file.gd`

## Testing

Detail for everything below: [docs/TESTING.md](docs/TESTING.md).

- **Unit tests** – GUT (`addons/gut/`), configured in `tests/.gutconfig.json`; test files in `tests/unit/` with a `test_` prefix. Integration scenes run with F6 in the editor (`tests/test_glb_lights.tscn`, `tests/test_play_level.tscn`, `tests/test_client_waiting.tscn`)
- **GDScript warnings** – the analyzer only sends warnings to an attached debugger, so headless runs print none; `tools/gdscript_warnings/collect.py` counts them. Keep the count at zero outside addons, and fix by renaming, never by blanket ignores. `docs/TESTING.md` "GDScript warnings"
- **Native library** (`native/`: the scatter generator, `TerraDerive`, and sibling native classes) – optional locally; CI builds, tests and ships it. Without it everything runs on GDScript and the native tests are pending. Prefer `tools/native_sync.py` (uses `scons`, falling back to `uvx --from scons scons` or `pipx run scons`, and stamps `native/bin/.build_stamp`) and install the chained local git hooks once so `pull`/`merge`/`checkout`/`rebase` keep `native/bin/` fresh automatically (preserving any global `core.hookspath`):
  ```
  python3 tools/hooks/install.py          # one-time local hook install (opt-outs: TT_NATIVE_HOOK_MODE=warn, TT_SKIP_NATIVE_SYNC=1)
  python3 tools/native_sync.py --build    # build or rebuild native/ when missing or stale (--check to verify)
  godot --headless --import --path .
  ```
  Direct SCons form (build with no Godot process of the project running — a loaded DLL is locked):
  ```
  git submodule update --init native/godot-cpp
  scons -C native -j8 use_mingw=yes use_llvm=yes mingw_prefix=<llvm-mingw root>   # Windows, llvm-mingw on msvcrt
  scons -C native -j8                                                              # Linux, macOS
  ```
  All 8 native classes (`tests/unit/test_native_versions.gd`) must match their GDScript versions when the extension is loaded (`TTScatterNative`, `TerraDerive`, `TTMannerNative`, `TTMapCodecNative`, `TTVisibilityNative`, `TTWaterBodiesNative`, `TTTreeTablesNative`, `TTFireNative`), or `test_native_versions`, `test_scatter_native`, and the terra tests fail.
  The exact local command, worktree builds and going back to GDScript only: `docs/TESTING.md` "The native library"; version history: `docs/systems/scatter.md` and `docs/systems/terraform.md` "Versions and the library"

### Running tests from the CLI

```
godot --headless --path . --script res://tools/gut_shards.gd                                        # the gate's sharded run
godot --headless --path . --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig.json   # serial, for order-dependent failures
godot --headless --path . --quit-after 1                                                             # compile check
godot --headless --import --path .                                                                   # import step
```

- **Named subsets** for the inner loop (the full run is still required before a commit), each a config under `tests/` listing script paths:
  `avatar` (`.gutconfig_avatar.json`: avatars and tokens), `authoring` (`.gutconfig_authoring.json`: the map document, editor and tools, terrain, scatter, water, crossings, landforms, palette, map loading; most of the full run's time, so narrow it with `-gselect=`),
  `net` (`.gutconfig_net.json`: NetworkManager, streaming, lobby, sync, version gate) and `ui` (`.gutconfig_ui.json`: menus, panes, cards, dialogs). Commands: `CLAUDE.md` "Godot CLI"
- Add a new test script to every subset it belongs to; `test_gut_subsets.gd` fails when a subset lists a missing script
- **A GUT run never touches the real user's data**: `Paths` points every per-user store at `user://_test_roots/gut_<pid>/` and `tests/gut_post_run.gd` deletes it; a new config must name both run hooks. `docs/TESTING.md`
- **Painter state is reset between scripts** by `tests/gut_pre_run.gd`; new painter process-wide state goes into `PainterStateReset`. A test restores every static it changes; a script that leaves a watched switch (`PainterStateReset.switches`) changed fails the run, named. `docs/TESTING.md`
- **Run the import step** after a fresh clone, new `class_name` scripts, or any batch of renames or deletions: a stale `.godot/` cache gives spurious `Unrecognized UID` or `Cannot load shader/script` errors (delete `.godot/` if they persist)

### Headless testing cannot verify real rendering output

`--headless` uses a dummy renderer: it cannot produce pixels, and `MultiMesh.get_instance_transform()` reads back identity whatever was set.
Test pure transform logic directly (`ScatterGlbUtils._row_to_transform`, `MeshInstancingUtils.transform_relative_to`), and check that something is actually visible with a render job or a real-window screenshot probe.
A test that only checks nodes exist proves the pipeline is wired, not that anything renders. Probe pattern and the case that taught it: `docs/TESTING.md` "Headless testing cannot verify real rendering output".

## Validation Bridge (MCP)

An MCP server (`tt-sim-validator`) that launches the game, drives it, captures screenshots and queries state. For visuals and anything a script can repeat, use a render job first (`tools/render_jobs/README.md`). Full tool reference, response shapes and troubleshooting: [docs/VALIDATION_BRIDGE.md](docs/VALIDATION_BRIDGE.md).

### When to Use

For interactive checks a job cannot script (driving a dialog, probing live state, reproducing a reported bug). The workflow:

1. **After a code edit**: `game_reload`
2. **Check for errors**: `game_state`, then its `console_errors`
3. **Freeze the clock**: `game_time` with `freeze` before driving anything, so the game cannot race you
4. **Find what to click**: `game_controls`, then `game_click_control` by name; raw `game_click` only for 3D world clicks
5. **Advance deliberately**: `game_time` with `step_until` (the condition you wait for) or `step`; `game_wait` only for real-time waits
6. **Evaluate**: `game_screenshot`, `game_state`, and `game_eval` for anything the snapshot does not report
7. **Resume and stop**: `game_time` with `resume`, then `game_stop` as soon as the check is done

### Available Tools

`game_launch`, `game_stop`, `game_reload`, `game_screenshot` (optional `path` writes a file instead of returning an image), `game_state`, `game_click`, `game_drag`, `game_key`, `game_type`, `game_scroll`, `game_wait`,
`game_interact` (a batch of steps in one call; preferred for multi-step checks), `game_time` (`freeze`, `step`, `step_until`, `resume`), `game_eval` (an expression, or `@run user://probe.gd`), `game_controls` and `game_click_control`. Each tool's parameters: `docs/VALIDATION_BRIDGE.md` "Tools".

### Troubleshooting

The traps that cost the most time (the full list is `docs/VALIDATION_BRIDGE.md` "Troubleshooting"):

- **Clicks land on nothing**: almost always canvas versus window coordinates. Prefer `game_click_control`, and check `game_state`'s `viewport.hovered_control` after a click
- **The viewport is not a fixed size** (`aspect="expand"`), so a tall window quietly inflates fill cost and invalidates FPS numbers
- **A dialog is invisible to `game_state`**: dialogs parented to the window root show only in `game_controls`
- **`game_state` token positions do not move offline**: verify a drag with `game_eval` on the live body or a screenshot
- **Brush strokes need real frames**, and `OptionButton` popups need `game_key`, not clicks
- **`game_eval` runs against the current scene**: reach autoloads with `get_node("/root/<Name>")`; engine singletons are unreachable, so use a `@run` probe
- **`Bridge did not connect within <n>s`**: `game_launch` waits up to 45 s for port 7777 (`BRIDGE_START_TIMEOUT_MS` in `tools/mcp/src/process-manager.ts`) and fails at once if Godot exits; the message gives the time actually waited. A windowed start opens the port after about 5 s. The bridge script must not name game classes as types (`TokenState`, `CameraController`, `DrawerContainer`): loading it compiles each named class's script graph, which held the port back to about 12 s. After editing `process-manager.ts`, rebuild with `npm run build` in `tools/mcp` (`dist/` is not tracked)
- **`CONNECTION_CLOSED` at session start**: `node` is not on the PATH Claude Code inherits; `tools/mcp/run-server.cmd` resolves it, and the doc has a no-MCP fallback over TCP 7777

## CI/CD

Detail for everything below: [docs/CI.md](docs/CI.md).

- **GitHub Actions** – `.github/workflows/build.yml` tests and exports Windows, macOS and Linux builds on the `barichello/godot-ci:4.7.2` container, the same engine as local testing (`GODOT_VERSION` and both job images kept in step)
- **Native library** – `native.yml` builds `native/` for every platform under strict reproducibility checks, `native-parity.yml` checks it against GDScript on Windows and macOS, and the exports ship it. `docs/CI.md` "The native library"
- **Build tiers** – build.yml's `plan` job picks **verify** (a push to `main`: native, tests, lint, parity; publishes nothing),
  **full** (the nightly and a manual dispatch: also macOS, exports, signing and notarization; publishes nothing) or **publish** (a `v*` tag or `tier=publish`: also the GitHub release and the Steam `testing` upload). A newer `main` push cancels a running verify run, so watch the newest push's run. `docs/CI.md` "Build tiers"
- **Testing CI changes without publishing** – dispatch build.yml from a branch with `-f tier=verify` or `full`, never `tier=publish`, or push a `ci/<topic>` branch to run native.yml's branch check. `docs/CI.md`
- **CI runs the sharded GUT runner** (`-n=2` on 4-core runners, split in two legs); do not raise `-n` past half the cores without rechecking the wall-time budget tests. `docs/CI.md` "Tests in CI", `CLAUDE.md` "Pre-Push Gate"
- **Caches** – `.github/actions/import-cache` restores `.godot/imported` per OS and the LFS objects come from one cross-OS cache that must never be evicted. `docs/CI.md` "Import cache"
- **procgen is private** – CI fetches the `procgen/` submodule with the `PROCGEN_READ_TOKEN` secret through `.github/actions/procgen-submodule`; the token expires, so renew it before then. `docs/CI.md`
- **Determinism workflow** – `determinism.yml` compares every pinned structure digest across Linux, Windows and macOS; it does not gate a release, so look at the tag's run before pushing a tag. `docs/CI.md`, `docs/systems/structures.md` "Determinism"
- **CI-only failures** – LFS pointer files, dot-names that only Windows lists, and per-frame caches have each made CI red with a green local gate. Read failures with `gh run view <id> --log-failed` through a filter, never saved to a file. `docs/CI.md` "CI-only failures"
- **Releases** – tagged pushes (`v*`) create GitHub releases with build artifacts; `UpdateManager` checks for new releases and prompts in-app updates.
- **Versioning rule** – `project.godot config/version` is the single source of truth. It always holds the version being worked *toward*, not the one last shipped. CI reads it for every build; for tagged builds it validates the tag matches and fails the build if not.
- **Cutting a release** – Ensure `project.godot config/version` is set to the intended release version (e.g. `0.1.2`).
  Tag: `git tag v0.1.2 && git push origin v0.1.2`. CI validates tag == project.godot version. **Immediately after**: bump `project.godot` to the next version (e.g. `0.1.3`) and push — this ensures subsequent builds are correctly versioned as pre-releases of `0.1.3`.
  Cutting a version needs the owner's OK; the steps in order: `docs/RELEASE_CHECKLIST.md`.
- **What publishes** – only the publish tier: a GitHub release (a prerelease `v<version>-build.<sha>` for a non-tag dispatch) with all three platform zips, and the Steam app's **`testing`** branch. The default Steam branch changes only on a release you set live. `docs/CI.md` "What publishes"
- **What a release contains** – all three export presets share one `exclude_filter` (`tests/`, `tools/`, `docs/`, the dev-only addons, the theme generator); a new dev-only folder goes in it on all three, and runtime code never loads from an excluded path. `docs/CI.md` "What a release contains"
- **Hotfixes** – Branch from the release tag, apply the fix, tag a patch release (e.g. `v0.1.2.1`), then merge the fix back to main if applicable.

## File Layout

```
autoloads/                  # Singletons, static class_name scripts, and facade sub-components
resources/                  # Custom Resource classes (LevelData, TokenState, TokenPlacement, AssetPack, settings)
scenes/                     # States (incl. states/authoring), board_token, effects, level_editor, terrain, ui
utils/                      # Classes without a scene (GlbUtils, SerializationUtils, EnvironmentPresets, ...). A family of five or
                            #   more scripts with one prefix has a folder named for it (water/, structure/, map/, scatter/,
                            #   terrain/, village/, ...); the tree is in docs/ARCHITECTURE.md "File Organization"
painter/                    # The painted look: PainterScene, the sheets, painter shaders and baked data (docs/systems/painter.md)
native/                     # C++ GDExtension: the scatter generator and the terrain derive (TerraDerive); bin/ and the .gdextension are built, gitignored
procgen/                    # Git submodule: the generator module shared with plantgen (docs/systems/procgen.md)
libraries/core/             # The shipped core content library (plantgen's output, Git LFS; keep-importer sidecars; docs/systems/library.md)
assets/                     # Audio, icons, models, maps; assets/fire/ holds the fire's baked books (Git LFS)
shaders/                    # Shaders (lo-fi, water, foliage, token ghost, selection glow, ...)
themes/                     # painted_theme_base.gd + paper/glass leaves -> generated/*.tres
data/                       # Shipped data files (third-party license list and notices)
tests/                      # GUT unit tests, subset configs, net scenarios, fixtures, runnable test scenes (F6 in editor)
tools/                      # Headless tools and scripts (render jobs, GUT shard runner, audio normalization, manifests)
tools/render_jobs/          # Scripted render jobs for look judgments (README inside)
tools/mcp/                  # TypeScript MCP server for the validation bridge
addons/validation_bridge/   # In-game validation TCP server, started by autoloads/validation_bridge_loader.gd
scripts/                    # Repo scripts (cut-release.ps1)
docs/                       # Authoritative documentation
.github/                    # CI/CD workflows and actions
.cursor/rules/              # Cursor IDE rules for AI agent guidance
```
