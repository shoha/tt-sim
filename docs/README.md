# Documentation

This folder holds tt-sim's technical documentation. New to the repository? Start with the root
[README.md](../README.md) (setup, running the game and the tests, where things live), and keep
the [GLOSSARY.md](GLOSSARY.md) open for the project's vocabulary.

## Guides

| Document | Description |
| --- | --- |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Project structure, state management, autoloads, one section per subsystem |
| [CONVENTIONS.md](CONVENTIONS.md) | RPC patterns, signal cleanup, token hierarchy, camera, settings, gotchas |
| [GLOSSARY.md](GLOSSARY.md) | The project's words (table, shelf, derive, held, gate, ...) and the class behind each |
| [NETWORKING.md](NETWORKING.md) | Steam networking, sessions (the room and the table), state sync, development setup |
| [ASSET_MANAGEMENT.md](ASSET_MANAGEMENT.md) | Asset packs, downloading, caching, P2P streaming, built-in packs |
| [ASSET_PIPELINE.md](ASSET_PIPELINE.md) | The contract with external producers: GLB names, extras, attributes, materials, budgets, the palette form |
| [MAP_AUTHORING.md](MAP_AUTHORING.md) | The hub for in-game map building: decisions, where each system is documented, open work |
| [systems/](systems/README.md) | One document per system: its map (files and classes), model, runtime, authoring and verification |
| [UI_SYSTEMS.md](UI_SYSTEMS.md) | UIManager, dialogs, toasts, transitions, settings, the room, the Collections manager |
| [UI_TASTE.md](UI_TASTE.md) | The standard the interface is judged against: rule ids and the owner's verdicts |
| [THEME_GUIDE.md](THEME_GUIDE.md) | Theme variants, typography, styling |
| [lighting-and-environment.md](lighting-and-environment.md) | Environment presets, map defaults, sky, weather, in-game editing |
| [SOUND_EFFECTS.md](SOUND_EFFECTS.md) | Audio files, wiring, normalization, adding sounds |
| [PERFORMANCE.md](PERFORMANCE.md) | Measured renderer findings and the procedure for valid measurements; read before rendering work |
| [history/performance_log.md](history/performance_log.md) | The performance build log, in the order it was written (history; PERFORMANCE.md is the reference) |
| [TESTING.md](TESTING.md) | GUT runs and subsets, test data isolation, the import step, warnings, the native library build, what headless runs cannot verify |
| [VALIDATION_BRIDGE.md](VALIDATION_BRIDGE.md) | The MCP bridge that drives the running game: tools, response shapes, troubleshooting |
| [CI.md](CI.md) | Workflows, build tiers, native jobs, caches, determinism, CI-only failures, what ships |
| [painter-coverage-audit.md](painter-coverage-audit.md) | Which asset classes have no Painted form, read from code |
| [painter-coverage-sweep.md](painter-coverage-sweep.md) | The rendered follow-up to the audit: a ranked worklist |
| [CODE_SIGNING.md](CODE_SIGNING.md) | Windows and macOS signing of release builds |
| [RELEASE_CHECKLIST.md](RELEASE_CHECKLIST.md) | Draft checklist for preparing a release (a release needs the owner's OK) |
| [RELEASE_NOTES_DRAFT.md](RELEASE_NOTES_DRAFT.md) | Draft release notes collected since the last release |
| [licenses/](licenses/) | Credits and licenses of the built-in token packs (beasts, folk); the rest are in `THIRD_PARTY_LICENSES.md` at the root |

Two more places hold documentation: `tools/render_jobs/README.md` (scripted captures of the
running game) and the READMEs beside other tools in `tools/`. `AGENTS.md` and `CLAUDE.md` at the
repository root hold the rules for AI agents. Plans and design specs under `docs/plans/`,
`docs/superpowers/plans/` and `docs/superpowers/specs/` are local working files and are ignored by
git; the few committed there (the validation bridge, foliage sway and occlusion fade designs) are
historical.

## Systems

Each page follows the template in [systems/README.md](systems/README.md) (Map, Model, Runtime,
Authoring, Verification).

| Page | What it covers |
| --- | --- |
| [authored_terrain.md](systems/authored_terrain.md) | The ground of a map built without `map.glb`: chunked meshes, collision, the ground shader that blends the palette's surfaces |
| [authoring.md](systems/authoring.md) | Authoring mode (entry, controller, new maps, save, autosave, undo) and the brushes |
| [biome_designer.md](systems/biome_designer.md) | The biome designer: the draft model with undo, the asset query, the proving ground, partial scatter regeneration |
| [characters.md](systems/characters.md) | Token figures rebuilt from a recipe on one driver body, and the garment pipeline (a spike branch, not shipped) |
| [crossings.md](systems/crossings.md) | Plank bridges, stepping stones, stone arches and fords |
| [eye_view.md](systems/eye_view.md) | The street-level eye view: the walking camera, its sky and fog, the rim past the map edge, the canopy |
| [fire.md](systems/fire.md) | The persistent ground fire: the plan, the stroke path, the baked fire and smoke books, flames, smoke and lights |
| [graphics_quality.md](systems/graphics_quality.md) | The Quality presets in Settings > Graphics and the first-run pick |
| [ground_clipmap.md](systems/ground_clipmap.md) | The camera-following bake of the composited ground: levels, windows, strips, edits, costs |
| [landforms.md](systems/landforms.md) | The starting landforms of a new map (Valley, Hilltop, Terraces, Lakeshore, Gorge) |
| [library.md](systems/library.md) | Content libraries: ids, reader, compiler, registry, importer, the shipped `core` library |
| [map_document.md](systems/map_document.md) | `map.ttmap` (`MapDocument`, `MapDocumentIO`), levels with `map.glb`, `map.ttmap` or both, map downloads |
| [painter.md](systems/painter.md) | The Painted look: `RenderStyle`, sheets and moods, the scene host that owns the light |
| [history/painter_log.md](history/painter_log.md) | The Painted look's build log, in the order it was written (history; painter.md is the reference) |
| [palette.md](systems/palette.md) | The palette the libraries serve (`PaletteLibrary`): validation, read access, `resolve()` |
| [procgen.md](systems/procgen.md) | The shared procgen submodule (graphs, evaluator, generator nodes, meshers) and how tt-sim uses it |
| [scatter.md](systems/scatter.md) | The scatter generator, its native path, and authored scatter (per-cell builds, regeneration, warm-up) |
| [settlements.md](systems/settlements.md) | The as-built settlement record, the derived layer, Dress and the ground |
| [structure_performance.md](systems/structure_performance.md) | What building, placing and drawing structures costs |
| [structures.md](systems/structures.md) | Buildings as a library recipe plus the author's inputs, rebuilt by every peer; the Building tool |
| [terraform.md](systems/terraform.md) | The terraforming core: terrain as an ordered list of primitives, derived in C++ by a fixed chain of stages |
| [token_toon.md](systems/token_toon.md) | The painted look of pack tokens (`TokenToon`): bands, shade tint, ghost, warm-up |
| [villages.md](systems/villages.md) | Villages and streets: the design, and the Village tool, plazas, fields, bridges, walls and furnishings as built |
| [walls.md](systems/walls.md) | Walls, fences and the street `row` kind, and the Wall tool |
| [water.md](systems/water.md) | The water model and flow bake, authored water at runtime, carving and wet dressing |
| [water_field.md](systems/water_field.md) | The water field: per-sample water from which one mesh and shader draw rivers, ponds and falls |
| [waterfalls.md](systems/waterfalls.md) | The fall-or-riffle rule, lips and set-back, the fall carve, curtain, foam and mist |
| [wind.md](systems/wind.md) | The one global wind (`Wind` autoload, `WindState`), its shader globals and consumers |

## Quick Start

### Showing a Toast

```gdscript
UIManager.show_success("Operation completed!")
```

### Showing a Confirmation Dialog

```gdscript
var dialog = UIManager.show_confirmation("Are you sure?", "This action cannot be undone.")
if await dialog.closed:
    # User confirmed
    perform_action()
```

### Scene Transition

```gdscript
await UIManager.transition(func():
    # This runs while screen is black
    change_to_new_scene()
)
```

### Opening Settings

```gdscript
UIManager.open_settings()
```

### Hosting a Multiplayer Game

```gdscript
NetworkManager.host_game()
NetworkManager.room_code_received.connect(func(code):
    print("Share this code: ", code)
)
```

### Joining a Multiplayer Game

```gdscript
NetworkManager.join_game("ABC123")
```

### Loading an Asset

```gdscript
# Async (recommended - non-blocking, uses cache)
var model = await AssetManager.get_model_instance("my_pack", "dragon", "default")

# Sync (blocks if not cached)
var model = AssetManager.get_model_instance_sync("my_pack", "dragon", "default")
```

### Creating a Token from Asset

```gdscript
# Returns {"token": BoardToken, "is_placeholder": bool}; a placeholder upgrades itself
# once its model has loaded or downloaded.
var result: Dictionary = await BoardTokenFactory.create_from_asset_async(
    "my_pack", "dragon", "default"
)
add_child(result.token)
```

## Architecture Overview

```
Root (scenes/root.gd, manages a state stack)
├── TITLE_SCREEN state → TitleScreen scene
├── ROOM state         → RoomScreen (a hosted session between maps)
├── PLAYING state      → GameMap scene (the table, run by LevelPlayController)
├── PAUSED state       → PauseOverlay scene (pushed over PLAYING)
└── AUTHORING state    → AuthoringController (building or dressing a map, offline)

Autoloads (project.godot [autoload], in registration order):
├── LevelManager       - Level file I/O
├── InputProfile       - Mouse or trackpad profile, profile-aware key labels
├── UIManager          - UI systems (dialogs, toasts, transitions)
├── AudioManager       - Sound playback and buses
├── GameState          - Authoritative game state
├── NetworkManager     - Multiplayer connections and the session (SessionChannel)
├── NetworkStateSync   - State broadcasting
├── UpdateManager      - GitHub release checking and updates
├── EventBus           - Cross-system signals
├── AssetManager       - Asset pipeline facade (pack management, resolution, model cache)
│   ├── cache          - Disk cache with LRU eviction
│   ├── downloader     - HTTP download queue
│   ├── streamer       - P2P chunked streaming
│   └── resolver       - Resolution pipeline (local → cache → HTTP → P2P)
├── ValidationBridge   - Loader that starts the validation bridge with -- --validation-bridge
├── PerformanceMonitor - Per-frame subsystem timers exposed as custom monitors
└── Wind               - The one global wind and its shader globals

Static classes (class_name, no autoload), among others:
├── Constants          - Shared constants (layers, lo-fi defaults, network intervals)
├── Paths              - Path constants and utilities
├── NodeUtils          - Node manipulation utilities
├── TokenPermissions   - Per-token, per-player permission management
├── SerializationUtils - Vector3/Color serialization helpers
├── EnvironmentPresets - Environment presets and layered configuration
├── ScaleUtils         - World meters to game units (feet, squares)
└── MapOverlayUtils    - Shared helpers for 2D overlay tools (measure, drag ruler)
```

## Contributing

When adding new features:

1. Follow existing patterns documented in ARCHITECTURE.md
2. Use theme variants from THEME_GUIDE.md
3. Register overlays with UIManager for ESC handling
4. Update relevant documentation: the system's page in `systems/` first

### Audio Setup

If you're working with audio files, run the one-time hook install:

```bash
python tools/hooks/install.py
```

This installs a pre-commit hook that auto-normalizes audio files in `assets/audio/` to consistent loudness. Requires `ffmpeg` on PATH:

```bash
winget install ffmpeg        # Windows
brew install ffmpeg          # macOS
sudo apt install ffmpeg      # Ubuntu / Debian
```

See [SOUND_EFFECTS.md](SOUND_EFFECTS.md) for the full audio reference.
