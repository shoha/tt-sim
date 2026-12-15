# TTSim

TTSim is a multiplayer virtual tabletop for role-playing games, built in Godot 4.7 with GDScript
and a small C++ GDExtension. A game master hosts a session over Steam, sets out maps, and moves
tokens with the players; maps come either from Blender (`map.glb`) or from the game's own
authoring mode, which builds terrain, water, plants and villages from a content library.
Everything is drawn in a painterly style by default (the Painted look).

## Prerequisites

- **Godot 4.7.2** (standard build, not .NET). CI uses the same version. Put a `godot` command on
  your PATH; every command below assumes it.
- **Git LFS.** The shipped content library (`libraries/core/`: GLB, PNG, WebP, JPG), the built-in
  token packs (`builtin_packs/`), the avatar kit (`assets/avatar_kit/`) and the fire's baked
  books (`assets/fire/`) are LFS objects (`.gitattributes`). Without them, maps have no plants and
  many tests fail.
- **Read access to the `procgen` submodule.** `procgen/` is a git submodule of a private
  repository (`.gitmodules`). It is the shared procedural-generation module for structures,
  walls and bridges. Ask the owner for access.
- **gdtoolkit** (`pip install gdtoolkit`) for `gdlint` and `gdformat`.
- **Steam** (running, logged in) only to host or join a session. Steam starts lazily on the first
  host or join, so solo play and authoring work without it. Copy `steam_appid.txt.example` to
  `steam_appid.txt` (app id 480, Valve's test app); see `docs/NETWORKING.md` "Development Setup".
- **Optional: the native library** in `native/` (C++, SCons, godot-cpp). It runs the scatter
  generator and the terraforming core natively. Without it the game runs on the GDScript paths
  and the tests that need it show as pending. Build steps are below.

## Clone and first import

```
git lfs install
git clone --recurse-submodules git@github.com:shoha/tt-sim.git tt-sim
git -C tt-sim lfs pull
godot --headless --import --path tt-sim
```

If you cloned without `--recurse-submodules`, run `git -C tt-sim submodule update --init procgen`.
The import builds the `.godot/` cache; run it again after pulling new `class_name` scripts or after
renaming or deleting files, or the editor reports stale UIDs.

### Building the native library (optional)

From `AGENTS.md` "Testing" (no Godot process of the project may be running, since a loaded DLL is
locked):

```
git -C <repo> submodule update --init native/godot-cpp
scons -C <repo>/native -j8                                                  # Linux, macOS
scons -C <repo>/native -j8 use_mingw=yes use_llvm=yes mingw_prefix=<llvm-mingw root>   # Windows
godot --headless --import --path <repo>
```

On Windows the toolchain is llvm-mingw on msvcrt, with its `bin` first on PATH. The library's
`version()` must match what the tests expect; after pulling a change to `native/src`, rebuild.

## Run the game

```
godot --path <repo>
```

This opens the main scene (`scenes/root.tscn`) in a window. A run of the editor binary, which is
what this is, turns on features still in development (`DevFeatures`, for example avatars); exported
builds hide them. To let tools drive the running game, add the validation bridge:
`godot --path <repo> -- --validation-bridge` (a TCP server on 127.0.0.1:7777, see below).

Saved levels, settings and caches live in Godot's user folder for the project (`user://`, under
`app_userdata/TTSim`).

## Run the tests

Tests use GUT 9.5.0 (`addons/gut/`); unit tests are `tests/unit/test_*.gd`.

One script:

```
godot --headless --path <repo> --script res://addons/gut/gut_cmdln.gd -- -gtest=res://tests/unit/test_map_document_io.gd
```

`-gselect=<part of a file name>` runs every script whose name contains the text.

A named subset (`tests/.gutconfig_avatar.json`, `_authoring`, `_net`, `_ui`):

```
godot --headless --path <repo> --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig_net.json
```

The full gate, the same checks CI runs, from the repo root (`gdlint` reads `.gdlintrc` only from
the current directory):

```
gdlint autoloads/ scenes/ utils/ resources/ painter/ themes/ tools/ tests/unit/
godot --headless --path <repo> --quit-after 1
godot --headless --path <repo> --script res://tools/gut_shards.gd
```

The second line is a compile check of every script. The third runs the whole suite split across
processes (`tools/gut_shards.gd`, several minutes); it prints one line per shard, every failure and
the totals, and keeps each shard's log under `user://gut_shards/`. Every GUT run prints one
harmless `SCRIPT ERROR` from `addons/gut/gut_loader.gd`. A sixth config,
`tests/.gutconfig_terra_off.json`, runs the suite with the terraforming core switched off
(`docs/systems/terraform.md` "Tests").

## Check the running game

- **Render jobs** (`tools/render_jobs/README.md`): one `godot` command runs a JSON job (open a map,
  paint, move the camera) in a real window, saves PNG captures and quits. Use them for anything
  visual or repeatable.
- **The validation bridge** (`addons/validation_bridge/`, the MCP server in `tools/mcp/`): a TCP
  server inside the game for clicks, keys, screenshots and expression evaluation, for checks a job
  cannot script. `AGENTS.md` "Validation Bridge (MCP)" has the tools.

## Where things live

| Folder | What it holds | Read |
|---|---|---|
| `autoloads/` | The 13 autoloads (services) plus static helpers and their sub-components | `docs/ARCHITECTURE.md` |
| `resources/` | Saved data classes: `LevelData`, `MapDocument`, token, water, weather and wall records | `docs/systems/map_document.md` |
| `scenes/` | `root.gd` and its flows; `states/` (title_screen, room, playing, paused, authoring, warmup), `board_token/`, `terrain/`, `ui/`, `effects/`, `level_editor/` | `docs/ARCHITECTURE.md`, `docs/UI_SYSTEMS.md` |
| `scenes/states/authoring/` | Authoring mode: the controller, the editor API, brushes and tool panes | `docs/MAP_AUTHORING.md`, `docs/systems/authoring.md` |
| `utils/` | Mostly pure, static helpers: map document IO, scatter, water, crossings, structures, villages, landforms | the matching page in `docs/systems/` |
| `utils/library/` | Content libraries: reader, compiler, registry, importer, safe deletes | `docs/systems/library.md` |
| `utils/terraform/` | The terraforming core's GDScript side (`TerraCore`, `TerraSession`, kinds) | `docs/systems/terraform.md` |
| `painter/` | The Painted look: sheets, moods, the scene host and the painted ground, water, plants and buildings | `docs/systems/painter.md` |
| `native/` | The C++ GDExtension (scatter generator, `TerraDerive`) | `AGENTS.md` "Testing", `docs/systems/scatter.md` |
| `libraries/core/` | The shipped content library `core` (built by plantgen, Git LFS) | `docs/systems/library.md` |
| `procgen/` | Submodule: the shared procedural module (graphs, meshers, structure recipes) | `docs/systems/procgen.md` |
| `shaders/` | Ground, water, foliage, structure, token and UI shaders | the system page that uses each |
| `themes/` | The UI theme generator and its generated `.tres` themes | `docs/THEME_GUIDE.md` |
| `assets/`, `builtin_packs/` | Audio, icons, fonts, skies, built-in token packs | `docs/SOUND_EFFECTS.md`, `docs/ASSET_MANAGEMENT.md` |
| `tests/` | `unit/` (GUT), `net/` (network scenarios), `fixtures/`, the subset configs | `AGENTS.md` "Testing" |
| `tools/` | The shard runner, render jobs, benches, the MCP server, library and bake tools, audio scripts | `tools/render_jobs/README.md` and each tool's README |
| `addons/` | GUT, GodotSteam, the validation bridge, editor-only theme and icon tools | |
| `docs/` | All project documentation | `docs/README.md` |

## How the code is organized

- `scenes/root.gd` is a state machine with a stack: `change_state()` replaces the stack,
  `push_state()` and `pop_state()` add and remove overlays (PAUSED over PLAYING). The states are
  TITLE_SCREEN, ROOM, PLAYING, PAUSED and AUTHORING. `SessionFlow`, `TableMover` and `LevelFlow`
  are Root's helpers for hosting, moving between maps and loading a map.
- Autoloads are services, called directly (`UIManager.show_success(...)`, `AssetManager`,
  `NetworkManager`, `GameState`). `EventBus` carries only signals that cross systems.
- `resources/` is the saved model: what a level, token or map document holds, and how it
  serializes.
- `utils/` is mostly pure and static, so it is tested headless without a scene tree.
- Authoring mode (`scenes/states/authoring/`) edits a `MapDocument` through `AuthoringEditor`; the
  same calls replay a GM's live edits on every peer, so peers build the same map from the same
  document.
- `painter/` owns the Painted look; Classic is the older look and stays selectable
  (`RenderStyle`).
- Everything a peer can rebuild (scatter, settlements, structures, terrain) is derived from a small
  record, not stored.

## Finding a feature

1. Look the word up in [docs/GLOSSARY.md](docs/GLOSSARY.md): the project has its own vocabulary
   (table, shelf, set out, derive, held, landing) and the glossary names the class for each word.
2. Find the system in [docs/systems/README.md](docs/systems/README.md). Every system page opens with
   a Map table of its files and classes.
3. For anything else, `docs/ARCHITECTURE.md` has one section per subsystem.

## Read next

- [docs/README.md](docs/README.md): the index of every document.
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): structure, state management, autoloads.
- [docs/CONVENTIONS.md](docs/CONVENTIONS.md): RPC patterns, signal cleanup, camera, settings.
- [docs/NETWORKING.md](docs/NETWORKING.md): sessions, the room and the table, state sync.
- [docs/MAP_AUTHORING.md](docs/MAP_AUTHORING.md): the hub for in-game map building.
- [docs/PERFORMANCE.md](docs/PERFORMANCE.md): read before any rendering work.

`AGENTS.md` and `CLAUDE.md` hold the rules for AI agents working in this repository, including the
file-editing rules (CRLF working copies, `.uid` sidecars) that apply to humans too.
