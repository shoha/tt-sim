# Project Architecture

This document provides an overview of the project's architecture, core systems, and how they interact.

## Start here

Read this section first; the rest of the document is reference. Terms are defined in
[GLOSSARY.md](GLOSSARY.md); building and running the game are in the root [README.md](../README.md).

**The state stack.** `scenes/root.gd` (the main scene's script) holds the `State` enum and the
stack: `change_state()` replaces the whole stack, `push_state()` lays an overlay on top and
`pop_state()` removes it. The states and where their scenes live:

| State | Lives in | What the player sees |
|-------|----------|----------------------|
| `TITLE_SCREEN` | `scenes/states/title_screen/` | The title and level library (Join happens on its card) |
| `ROOM` | `scenes/states/room/` | A hosted session with no map out (`RoomScreen`, opened by `SessionFlow.enter_room()`) |
| `PLAYING` | `scenes/states/playing/` | A table: `GameMap` and the table's `LevelPlayController` |
| `PAUSED` | `scenes/states/paused/` | The pause overlay, pushed over `PLAYING` |
| `AUTHORING` | `scenes/states/authoring/` | Map building: `GameMap` plus an `AuthoringController` |

`scenes/states/warmup/` is not a state: the first-launch graphics warm-up runs behind the title.

**The services.** The 13 autoloads registered in `project.godot`:

| Autoload | One line |
|----------|----------|
| `LevelManager` | Level files: save, load, list, delete, thumbnails |
| `InputProfile` | Mouse or trackpad input profile and key labels |
| `UIManager` | Overlay stack and Escape, dialogs, toasts, input hints |
| `AudioManager` | Sound playback and buses |
| `GameState` | Token states, permissions and drag locks (see "Where state lives" below) |
| `NetworkManager` | Steam lobby and peer, players, level start; children `game_sync`, `permissions`, `session` |
| `NetworkStateSync` | Decides what token state the host sends and when (throttling, batching) |
| `UpdateManager` | GitHub release checks and in-app updates |
| `EventBus` | The few signals that cross systems (pause, state, open editor, library change) |
| `AssetManager` | Asset packs, resolution, download and peer streaming, model cache |
| `ValidationBridge` | Loader that starts the agent validation bridge on `--validation-bridge` |
| `PerformanceMonitor` | Timers for the F3 performance overlay |
| `Wind` | The global wind and its shader globals |

The dependency rule: an autoload's own script names at most two other autoloads, and only
toward the lower layer. `UpdateManager` uses `UIManager`; `UIManager` uses `EventBus` and
`AudioManager`; `NetworkStateSync` uses `NetworkManager` and `GameState`; `GameState` and
`AssetManager` use `NetworkManager` (for `is_host()` and `is_networked()`); `NetworkManager`,
`EventBus`, `LevelManager`, `AudioManager`, `InputProfile`, `PerformanceMonitor`, `Wind` and
`ValidationBridge` use none, so the graph has no cycle. (The rule covers each autoload's main
script; `NetworkManager`'s child nodes also use `GameState`.)

**Flow 1: boot to a playing level** (solo play from the title):

1. `Root._ready()` (`scenes/root.gd`) applies startup settings, builds the helpers
   (`_setup_level_play_controller()` makes `LevelFlow` and `TableMover`, not the table;
   `_setup_session_flow()` makes `SessionFlow`) and calls `push_state(State.TITLE_SCREEN)`.
2. The title emits `play_solo_requested`; `Root._on_play_solo_requested()` reads the level with
   `LevelManager.load_level(path, false)` and calls `Root._on_play_level_requested()`, which sets
   `Root.pending_level` and calls `change_state(State.PLAYING)`.
3. `Root._enter_playing_state()` calls `Root._ensure_table()`, which makes the table
   (`LevelPlayController`, `scenes/states/playing/level_play_controller.gd`) on first need and
   hands it to `LevelFlow.bind_table()` and `TableMover.bind_table()`. It then instances
   `GameMap`, calls `LevelPlayController.setup()` and `GameMap.setup()`, and calls
   `LevelPlayController.play_level(pending_level)`.
4. `LevelPlayController.play_level()` forwards to `LevelPlayLoader.play_level()`
   (`scenes/states/playing/level_loader.gd`), which runs `_play_level_async()`: clear the old
   table, load the map, preload token models, spawn tokens on `TokenSpawnQueue`, then emit
   `level_loading_completed` and `level_loaded`.
5. `LevelPlayController._on_level_loader_level_loaded()` re-emits `level_loaded`;
   `LevelFlow._on_level_play_loaded()` (`scenes/level_flow.gd`) clears `Root.pending_level` and
   sets the session party out, and `LevelFlow._on_level_loading_completed()` hides the overlay.

A host takes the same path from `ROOM` (Set out), and also calls
`NetworkManager.broadcast_level_data()`. A client's `_enter_playing_state()` calls
`LevelFlow.start_client_table()` instead; the level arrives as
`NetworkManager.level_data_received`, and `LevelFlow._on_level_data_received()` sets
`pending_level` and calls `play_level()`.

The `pending_level` protocol: every path into play (host, client, solo, a table move) puts its
level in `Root.pending_level` before the load starts, and `LevelFlow` clears it when the load
completes or fails. While it is set, the `level_cleared` that the load's own clear emits is part
of the load; a `level_cleared` with no pending level sends Root to the title
(`LevelFlow._on_level_cleared()`).

Three signals are named `level_loaded`. `LevelPlayLoader.level_loaded` fires when a table's load
finishes; `LevelPlayController.level_loaded` re-emits it and is the one to listen to (LevelFlow,
TableMover, GameplayMenuController and PlayEvents do). `LevelManager.level_loaded` fires when a
level file is read with `notify` true; Root answers it by changing to `PLAYING`, and every live
caller passes `notify` false.

**Flow 2: a player drags a token and every peer sees it move** (host dragging):

1. `DraggableToken._process()` (`scenes/board_token/draggable_token.gd`) emits the token's
   `transform_updated` every `Constants.NETWORK_TRANSFORM_UPDATE_INTERVAL` during a drag;
   `_sync_parent_position()` emits `transform_changed` on the drop.
2. `TokenSpawner._on_token_transform_changed()` (`scenes/states/playing/token_spawner.gd`,
   connected in `_connect_token_state_signals()`) calls `NetworkStateSync.broadcast_token_transform()`.
3. `NetworkStateSync` (`autoloads/network_state_sync.gd`) copies the node into `GameState`
   (`GameState.sync_from_board_token()`) and sends at most 20 updates a second per token
   (`_send_transform_update()`), queueing the rest for `_flush_pending_transforms()`.
4. `NetworkGameSync.broadcast_token_transform()` or `broadcast_transform_batch()`
   (`autoloads/network_game_sync.gd`) packs the transforms (`TokenTransformPack`) into the
   unreliable `_rpc_receive_transform_batch` RPC. On each client the RPC runs
   `_emit_transform_pack()`, which writes the client's `GameState` copy and emits the typed
   signal `transform_batch_received`.
5. `LevelFlow._on_transform_batch_received()` (connected by
   `RootNetworkHandler.connect_client_signals()`) calls
   `RootNetworkHandler.on_transform_batch_received()` (`scenes/root_network_handler.gd`), which
   calls `BoardToken.set_interpolation_target()` and so `DraggableToken.set_network_target()`;
   the token eases to the pose in `DraggableToken._process()`.

A client dragging a token it has CONTROL on goes through the host:
`NetworkTokenSync._on_client_token_transform_changed()`
(`scenes/states/playing/network_token_sync.gd`) calls
`NetworkGameSync.send_client_token_transform()` (the `_rpc_client_token_transform` RPC to the
host, rate-limited per token). On the host, `client_token_transform_received` reaches
`NetworkTokenSync._on_client_transform_received()`, which drops the move unless the sender
holds CONTROL and every value is finite, then applies it to the host's token and `GameState`
and relays it to the other clients (`NetworkStateSync.broadcast_client_token_transform()`).

**Where state lives.** A token's transform lives on its `BoardToken` node; on the host (or
offline) `GameState` is pulled from the node by `GameState.sync_from_board_token()`, and on a
client `GameState` is written from the host's messages. Only the authority
(`GameState.has_authority()`: the host, or any offline game) changes `GameState`, levels and the
session (`NetworkManager.session`); a client changes nothing shared directly, and asks the host,
which checks the client's permissions (`TokenPermissions`) first. The level being played is
`LevelPlayController.active_level_data`, and in AUTHORING the map's source of truth is its
`MapDocument`.

## Table of Contents

- [Start here](#start-here)
- [Overview](#overview)
- [Scene Hierarchy](#scene-hierarchy)
- [Autoloads (Singletons)](#autoloads-singletons)
- [State Management](#state-management)
- [Networking](#networking)
- [Asset Management](#asset-management)
- [UI Architecture](#ui-architecture)
- [Level System](#level-system)
  - [Scale & Measurement](#scale--measurement)
  - [Measure Tool](#measure-tool)
- [Token System](#token-system)

---

## Overview

The project follows a hierarchical scene structure with centralized state management. Key architectural decisions:

- **State Stack Pattern** - Root manages application state with push/pop semantics
- **Autoload Services** - Global singletons for cross-cutting concerns
- **Dynamic Scene Loading** - Scenes loaded/unloaded based on state
- **Signal-based Communication** - Loose coupling between components

---

## Scene Hierarchy

```
Root (Node3D)
├── [Lazy] LevelPlayController (Node) - the table; made by Root._ensure_table() when a
│                                       session or a map first needs it, then kept
├── LevelFlow (Node) - a table's load; the level and state stream a client receives
│   └── LoadingOverlay (CanvasLayer, LAYER_LOADING) - every map load and the room's wait
├── TableMover (Node) - table moves and each map's session state
│   └── SessionKeeper (Node) - the session file and Resume (host)
├── AppMenu (CanvasLayer) - always-visible UI buttons
│   └── AppMenu (Control) - Level Editor button, etc.
├── SessionFlow (Node) - Host, Join, the room, leaving; the network events that change state
│
├── [Dynamic] TitleScreen (CanvasLayer) - shown in TITLE_SCREEN state; Join happens in place
│                                           on its Play together card
├── [Dynamic] RoomScreen (CanvasLayer) - the room full screen in ROOM state (SessionFlow)
│
├── [Dynamic] GameMap (Node3D) - shown in PLAYING state
│   ├── WorldViewportLayer (CanvasLayer, layer=-1)
│   │   └── SubViewportContainer (lo-fi shader post-process)
│   │       └── SubViewport
│   │           ├── CameraHolder / Camera3D
│   │           │   └── GridOverlay (MeshInstance3D) - depth-projected grid overlay shader
│   │           ├── MapContainer (Node3D) - map geometry added here
│   │           ├── DragController - tokens added here (grid snap support)
│   │           └── [Dynamic] WeatherRenderer (Node3D) - particle weather effects
│   ├── MeasureTool (Node) - distance measurement, 2D overlay on LAYER_MEASURE_OVERLAY
│   ├── DragRuler (Node) - movement distance during token drag, 2D overlay on LAYER_DRAG_RULER
│   ├── [Authoring] BrushTool (Node) - map brushes, ring cursor on LAYER_MEASURE_OVERLAY
│   ├── GameplayMenu (CanvasLayer)
│   │   └── GameplayMenuController - token list, context menus
│   ├── LevelEditPanel (DrawerContainer) - slide-out editing drawer (right edge)
│   └── RoomDrawer (DrawerContainer) - the room over the table: players, shelf (left edge, Tab)
│
├── [Dynamic] PauseOverlay (CanvasLayer) - shown in PAUSED state
│
├── [Dynamic] GameMap (Node3D) - also shown in AUTHORING state, set up with
│   │                            setup_authoring() (GameplayMenu hidden and disabled)
│   └── .../MapContainer/LevelMap - AuthoredTerrain or the GLB, AuthoredScatter, AuthoredProps,
│       [Eye view] EyeRim (AuthoredScatter past the map edge, hidden in the orbit view)
└── [Dynamic] AuthoringController (Node) - AUTHORING state
    ├── AuthoringUI (CanvasLayer, LAYER_AUTHORING)
    │   └── AuthoringPanel (DrawerContainer, left edge rail) - tools, save, leave
    └── AutosaveTimer (Timer, 30 s)
```

### Dynamic vs Static Scenes

| Scene        | Lifecycle          | Managed By                   |
| ------------ | ------------------ | ---------------------------- |
| AppMenu      | Always present     | Root.\_setup_app_menu()      |
| LevelPlayController | From the first session or map on | Root.\_ensure_table() |
| LoadingOverlay | Always present   | LevelFlow.setup()            |
| TitleScreen  | TITLE_SCREEN state | Root.\_enter_state()         |
| RoomScreen   | ROOM state         | SessionFlow.enter_room()     |
| GameMap      | PLAYING state      | Root.\_enter_playing_state() |
| PauseOverlay | PAUSED state       | Root.\_enter_paused_state()  |
| GameMap + AuthoringController | AUTHORING state | Root.\_enter_authoring_state() |

---

## Static Classes

These are `class_name` scripts (not autoloads) that provide globally accessible constants and static utility functions. They do not extend `Node` and are not in the scene tree.

| Class                | File                              | Purpose                              |
| -------------------- | --------------------------------- | ------------------------------------ |
| `Constants`          | `autoloads/constants.gd`         | Shared constants (lo-fi defaults, canvas layers, network intervals, asset priorities) |
| `Paths`              | `autoloads/paths.gd`             | Path constants (`SETTINGS_PATH`, level dirs, the session store) and static path utilities |
| `NodeUtils`          | `autoloads/node_utils.gd`        | Static node manipulation utilities   |
| `TokenPermissions`   | `autoloads/token_permissions.gd` | Per-token, per-player permission management (query, grant, revoke, serialize) |
| `SerializationUtils` | `utils/serialization_utils.gd`   | Vector3/Color/Dictionary conversion helpers for network and file I/O |
| `EnvironmentPresets` | `utils/environment_presets.gd`   | Environment preset definitions, layered config application, sky presets |
| `ScaleUtils`         | `utils/scale_utils.gd`           | World-to-display distance conversion, formatting, scale presets, grid snapping |
| `MapOverlayUtils`    | `utils/map/map_overlay_utils.gd` | Shared CanvasLayer/Control/label panel factory for 2D map overlays |

---

## Autoloads (Singletons)

Autoloads are registered in `project.godot` and available globally.

### Core Autoloads

| Autoload       | File                         | Purpose                              |
| -------------- | ---------------------------- | ------------------------------------ |
| `EventBus`     | `autoloads/event_bus.gd`     | Cross-system signals (pause, resume, state changes, open the level editor, library change, biome designer) |
| `LevelManager` | `autoloads/level_manager.gd` | Level save/load operations           |
| `UIManager`    | `autoloads/ui_manager.gd`    | UI systems (dialogs, toasts, etc.)   |
| `AudioManager` | `autoloads/audio_manager.gd` | Audio playback and bus control       |
| `InputProfile` | `autoloads/input_profile.gd` | Input device profiles (Mouse/Trackpad) and key label lookup |

### Networking Autoloads

| Autoload           | File                              | Purpose                           |
| ------------------ | --------------------------------- | --------------------------------- |
| `NetworkManager`   | `autoloads/network_manager.gd`    | Connection lifecycle, players, level start; owns `game_sync`, `permissions` and `session` |
| `NetworkStateSync` | `autoloads/network_state_sync.gd` | State broadcasting and batching   |
| `GameState`        | `autoloads/game_state.gd`         | Token states, permissions and drag locks (written by the authority) |

### Asset Management

| Autoload            | File                               | Purpose                                    |
| ------------------- | ---------------------------------- | ------------------------------------------ |
| `AssetManager`      | `autoloads/asset_manager.gd`       | Facade: pack management, resolution, model cache |

`AssetManager` is the single entry point for the asset pipeline. It owns four internal sub-components as child nodes (not separate autoloads):

| Sub-component | Access via                    | Purpose                            |
| ------------- | ----------------------------- | ---------------------------------- |
| Cache         | `AssetManager.cache`          | Disk cache with LRU eviction       |
| Downloader    | `AssetManager.downloader`     | HTTP download queue                |
| Streamer      | `AssetManager.streamer`       | P2P chunked streaming              |
| Resolver      | `AssetManager.resolver`       | Resolution pipeline (local → cache → HTTP → P2P) |

### Token Permissions

`TokenPermissions` (`autoloads/token_permissions.gd`) is a **static class** (Tier 1, no autoload) that provides per-token, per-player permission management. The actual permissions data lives in `GameState._token_permissions`.

```gdscript
enum Permission { CONTROL }  # Move, rotate, scale

# Grant/revoke
TokenPermissions.grant(perms, network_id, peer_id, Permission.CONTROL)
TokenPermissions.revoke(perms, network_id, peer_id, Permission.CONTROL)

# Query
TokenPermissions.has_permission(perms, network_id, peer_id, Permission.CONTROL)
TokenPermissions.get_controlled_tokens(perms, peer_id, Permission.CONTROL)
TokenPermissions.get_peers_with_permission(perms, network_id, Permission.CONTROL)

# Cleanup
TokenPermissions.clear_for_peer(perms, peer_id)    # On disconnect
TokenPermissions.clear_for_token(perms, network_id) # On token removal

# Serialization
var dict = TokenPermissions.to_dict(perms)
var restored = TokenPermissions.from_dict(dict)
```

These are keyed by the peer ids at the table. In a hosted session the party
(`NetworkManager.session.party`, `SessionParty`) also keeps every grant by session id (Steam id),
from `GameState.token_permission_granted` and `token_permission_revoked`, so a player who rejoins
with a new peer id gets its grants back and its avatar travels between maps with it
(`docs/NETWORKING.md` "Sessions: the room and the table").

### Other Autoloads

| Autoload              | File                                | Purpose                                       |
| --------------------- | ----------------------------------- | --------------------------------------------- |
| `UpdateManager`       | `autoloads/update_manager.gd`       | GitHub release checking and in-app updates     |
| `PerformanceMonitor`  | `autoloads/performance_monitor.gd`  | Custom timer registration for the F3 performance overlay |
| `Wind`                | `autoloads/wind.gd`                 | The one global wind: eases a `WindState`, publishes the `wind_dir`/`wind_phase`/`wind_gust` shader globals (docs/systems/wind.md) |
| `ValidationBridge`    | `autoloads/validation_bridge_loader.gd` | Adds the agent validation bridge (`addons/validation_bridge/`) when launched with `--validation-bridge`; an inert node in exports |

### UIManager Responsibilities

- Modal and overlay stack management
- ESC key handling prioritization
- Confirmation dialogs
- Toast notifications
- Scene transitions
- Loading screens
- Input hints
- Settings menu

### LevelManager Responsibilities

- Level file I/O (save/load)
- Async level loading (non-blocking for UI responsiveness)
- Level discovery (listing available levels)
- Level data validation

### NetworkManager Responsibilities

- Host and join over Steam: a Steam lobby whose id is the room code (`LobbyCode`, base 36) and
  a `SteamMultiplayerPeer` (Valve's relay network; `SteamNetConfig` raises Steam's send-rate
  defaults). The net scenarios and GUT run the same game over `ENetMultiplayerPeer` on
  127.0.0.1 instead (`tests/net/`)
- Player tracking, roles and the same-version gate (`VersionGate`)
- The level start and the level snapshot served to late joiners (`LateJoinerSync`)
- The rest of the RPCs on three children: `game_sync` (`NetworkGameSync`), `permissions`
  (`NetworkPermissions`) and `session` (`SessionChannel`)

There is no automatic reconnection. When a client's connection drops, `SessionFlow` shows a
"Disconnected" dialog and returns to the title; the player joins again, and the session gives a
player who rejoins its grants and avatar back by Steam id (`SessionParty`).

See [NETWORKING.md](NETWORKING.md) for detailed documentation.

### AssetManager Responsibilities

- Asset pack discovery and registration
- Asset path resolution (local → disk cache → download → P2P)
- **Model instance loading with memory caching**
- Remote pack support
- Batch model preloading for level loading
- HTTP download queue and P2P streaming (via internal sub-components)

**Model Instance API:**

`AssetManager` provides a unified API for getting model instances with automatic caching:

```gdscript
# Get a model instance (async, uses cache)
var model = await AssetManager.get_model_instance(pack_id, asset_id, variant_id)

# Preload multiple models before batch spawning
await AssetManager.preload_models(assets_array, progress_callback)

# Clear cache when switching levels
AssetManager.clear_model_cache()
```

**Sub-component signals** (for download progress UI, etc.):

```gdscript
# HTTP download progress
AssetManager.downloader.download_completed.connect(_on_download_completed)
AssetManager.downloader.download_progress.connect(_on_download_progress)

# P2P streaming progress
AssetManager.streamer.asset_received.connect(_on_p2p_received)
AssetManager.streamer.transfer_progress.connect(_on_p2p_progress)
```

See [ASSET_MANAGEMENT.md](ASSET_MANAGEMENT.md) for detailed documentation.

---

## State Management

### Root State Machine

The `Root` node implements a state stack for flexible state management.

```gdscript
enum State {
    TITLE_SCREEN = 0,  # Main menu (Join happens in place on its card)
    ROOM = 1,          # A hosted session between maps: everyone connected, no table out
    # 2 is unused
    PLAYING = 3,       # Active gameplay
    PAUSED = 4,        # Game paused (overlay state)
    AUTHORING = 5,     # Building or dressing a map in the game view (offline only)
    # 6 is unused; the first-launch graphics warm-up runs behind the title
}
```

A first launch (GraphicsWarmup.should_run()) boots to the title as any launch does and runs the
graphics warm-up behind it (`Root._start_warmup`, once BootPrecompile has loaded the warm-up's
scene on its worker). The doors into a map wait for it under its bar (`Root._when_warm`): the
offline ones in `change_state` (PLAYING and AUTHORING, `Root.waits_for_warmup`), a session's at
the title (Host, Join, Resume), so the network never waits on a state change.

The values are fixed: `UIManager` mirrors `PLAYING` and `PAUSED` as ints, and the validation
bridge and the net scenarios use the numbers. Escape in AUTHORING goes through the overlay
stack (the AuthoringPanel), never the pause menu.

A hosted session is a room first (`NetworkManager.session`, `SessionChannel`): TITLE > ROOM
(Host, once hosting; Join, when the host places the client), ROOM > PLAYING (Set out, refused
with no map), PLAYING > ROOM (`return_to_room()`, host), PLAYING > PLAYING
(`TableMover.request_move()`), ROOM or PLAYING > TITLE (leave). Entering ROOM never connects;
GameMap is torn down on every move. Both table moves are Root's `TableMover`
(`scenes/table_mover.gd`): the notice every peer sees (a move asks nothing and keeps the
table), each map's session state (`TableStates`), laid over the map when it is set out again,
and the shelf rows' Save into map and Discard changes. The table of transitions is in
[NETWORKING.md](NETWORKING.md#sessions-the-room-and-the-table).

Root is the state machine and the wiring; three helpers, each a child Root sets up once in
`_ready()`, carry the flows:

| Helper | File | What it owns |
|--------|------|--------------|
| `SessionFlow` | `scenes/session_flow.gd` | The way into a hosted session and out of it: Host (`host_from_title()`, `host_session()`, the "Opening a room..." wait and its Cancel), Join in place on the title's card (`join_session()`, its progress and failure back to the card through `join_status`, `cancel_join()`), the room full screen (`enter_room()`, `exit_room()`), Set out (`set_out_pending()`, refused with no map), Leave, and the network events that change Root's state (hosting started or failed, `room_opened`, `game_starting`, a lost connection's "Disconnected" dialog). It also opens the room when TableMover moves the table there, and hosts for SessionKeeper's Resume. |
| `TableMover` | `scenes/table_mover.gd` | Table moves (`set_out()`, `request_move()`, `move_now()`), each map's session state, the shelf rows' Save into map and Discard changes, and the session file (`keeper`, SessionKeeper). |
| `LevelFlow` | `scenes/level_flow.gd` | A table's load: the loading overlay (`loading_overlay`) over every map load and AUTHORING's builds (`track_authoring()`), the level a client receives and its state stream (`start_client_table()`, `stop_client_table()`, through `RootNetworkHandler`), the client's `report_table_loaded()`, and the party set out on each loaded table. |

The helpers change state through Root (`change_state()`, `get_current_state()`,
`is_in_state()`, which looks through the whole stack so PAUSED does not hide PLAYING) and share
one slot with it, `Root.pending_level`: the level every path into play (host, client, solo, a
table move) hands over, set until LevelFlow sees its load complete or fail. While it is set, the
table clearing is part of the load; a table cleared without one sends Root to the title. The
helpers add their screens (the room) to Root, as every state's view is, so the
draw order is the order the states open them.

### State Transitions

```gdscript
# Base state change (clears stack)
change_state(State.PLAYING)

# Overlay state (pushes on top)
push_state(State.PAUSED)

# Return to previous state
pop_state()
```

### State Entry/Exit Hooks

Each state has entry and exit handlers:

```gdscript
func _enter_state(state: State) -> void:
    match state:
        State.TITLE_SCREEN:
            # Instantiate title screen
        State.PLAYING:
            # Instantiate GameMap, load level
        State.PAUSED:
            # Pause tree, show pause menu

func _exit_state(state: State) -> void:
    match state:
        State.TITLE_SCREEN:
            # Free title screen
        State.PLAYING:
            # Clear level, free GameMap
        State.PAUSED:
            # Resume tree, hide pause menu
```

### State Signal

```gdscript
signal state_changed(old_state: State, new_state: State)
```

### Authoring Flow

Authoring mode is where a GM builds a map, or dresses a Blender-made one, inside the same
`GameMap` players see (camera, lighting, sky, weather, grid), so every choice is judged at
the game camera. The authoring hub is `docs/MAP_AUTHORING.md`.

**Entry.** `Root.request_authoring(level, return_to)` is the one door, refused with a
toast while hosting or joined (`Root.authoring_refusal()`, pure) and for built-in `res://`
maps. Three callers: the title's **New map** (`TitleScreen.build_map_requested`, a new
level), a level card's **Edit map** (`LevelCard.ACTION_EDIT_MAP` ->
`LevelGrid.level_map_edit_requested` -> `TitleScreen.edit_map_requested`), and the Level
Editor's **Build map in game** (`LevelEditor.build_map_requested` ->
`AppMenuController.build_map_requested`, refused while a chosen map file is not yet saved
into the level folder). A level with a map opens at once; one without shows
`NewMapDialog`, and canceling it changes nothing. `_begin_authoring()` closes the Level
Editor overlay and `change_state(State.AUTHORING)`.

**Enter.** `_enter_authoring_state()` instantiates `GameMap` and an `AuthoringController`,
whose `setup(game_map)` calls `GameMap.setup_authoring()`, `setup_measure_tool()` and
`setup_grid_overlay()` and builds the `AuthoringPanel`. `start(request)` first offers a
leftover autosave (`AuthoringAutosave`), then loads:

- a new map: `NewMap.from_spec(spec)`, that is `NewMap.create(size_ft, biome_id, seed, root,
  landform)` (the landform's recipe shapes the document first; the biome's `ground_surface`
  is the base surface and its masks carry the starting cover), built with
  `MapSourceLoader.build_async("", doc)`; after install the whole map is passed to
  `AuthoredScatter.request_region()` so the cover grows in on worker threads;
- a level with `map.ttmap`: `MapSourceLoader.load_async(glb, document_path)`;
- a GLB-only level: `build_async(glb, null)`, then `NewMap.create_dressing()` makes an
  empty document (`has_base_map`) reaching the GLB's farthest geometry, written on the first
  save.

**Starting landforms.** Phase 5: a new map opens with the landform picked in
`NewMapDialog`'s Landform row (the spec's `landform`): Flat, or one of five pure recipes,
Valley (the default with a biome), Hilltop, Terraces, Lakeshore and Gorge
(`StartingLandform`, `utils/starting_landform.gd`, which holds the kinds, the seeded frame
and the shared steps; the recipes in `LandformRecipes`, `LandformHilltop`,
`LandformTerraces`, `LandformLakeshore` and `LandformGorge`). Each writes heights, carved
water, a crossing where the seed draws one and the stage the glade is centered on, through
the same pure functions the Sculpt, Water and Bridge tools use, and the seed draws each
feature from a small palette so no two maps carry the same set. `NewMap.from_spec` applies
the recipe before the cover is painted and before the controller opens the map (under the
loading line `NewMap.opening_status`, "Shaping the valley..."), so the document reaches
`MapSourceLoader` as ordinary data and nothing at runtime knows a landform made it. See
[docs/systems/landforms.md](systems/landforms.md).

**Dressing ground.** A dressed map's document heights are not a terrain anyone sees (a
dressed map has no AuthoredTerrain: `MapSourceLoader` builds one only without a GLB) but the
ground the scatter generator stands plants on: Y, the normal that tilts normal-aligned
species, and the slope that thins steep ground. Every time a `has_base_map` document opens,
`MapSourceLoader.fit_dressing_ground_async()` waits one physics frame (so the GLB's
collision is in the space), then `DressingGround` casts one layer-1 downward ray per
document sample (`DragPlaceController.raycast_terrain_down`, from 100 m above the map's
mesh bounds) in `MapSourceLoader.FRAME_BUDGET_USEC` slices under the loading screen, in the
map root's frame (level scale and offset). A missed sample (the document's whole cells can
overhang the terrain) takes the nearest hit's height, or 0 when nothing hit. Measured on
Deciduous clusters (43,264 samples, 3,264 misses): 160-165 ms of rays, 239 ms wall. Before
this, dressed heights stayed flat 0 and every painted plant was generated at Y = 0 (up to
1.18 m above the dip on Deciduous clusters). A document saved that way is repaired on open:
`DressingGround.settle()` moves its generated rows onto the sampled ground (Y, and the arc
from the old to the new normal for normal-aligned assets, keeping yaw and lean), rebuilds
the changed cells in place, and the session starts unsaved with a toast, so the author saves
the fix; it is not an undoable history entry. Props are left alone: the Place brush beds
each on the collision under it. A document already on its ground settles nothing and opens
clean. A play-time load of a dressed level runs the same fit under its loading screen
(`LevelPlayLoader._finalize_map_loading`, 2026-10-09), so a document saved before the repair,
or a GLB re-exported since, shows its plants on the ground in play without a save. Play
keeps a dressed document's props in their own `AuthoredProps` node
(`MapSourceLoader.props_apart`; other play loads merge them into the scatter node), so
settling the scatter node leaves them where the Place brush bedded them. The same samples
become the grid overlay's ground, in authoring and play alike (`GroundHeightField.for_glb`,
on the document's grid, see "Grid Overlay"); a play-time load of a GLB with no dressing
document samples its ground for the grid alone (`MapSourceLoader.fit_grid_ground_async`,
the same sampler over a grid on the map's bounds).

The loader runs with `separate_props = true` (scatter in `AuthoredScatter`, props in
`AuthoredProps`, both always present) and `MapSourceLoader.install()` puts the root into
`MapContainer` exactly as a play-time load does. Then the scatter node gets
`attach_document(document)`, and `MapViewFit` fits the camera as it does in play: the
zoom-out limit becomes
`max(20, GameMap.fit_zoom_for_extent(extent, 12 m) * 1.08)` (52.4 for a 200 ft map at
16:9), pan bounds come from the document extent (`GameMap.set_map_bounds`; zoomed out past
`CameraController.RECENTER_START` (0.6) of the size at which those bounds fit, the pan range
narrows onto the map center, reaching it at the fit size, so a full zoom-out frames the whole
map wherever zoom-toward-cursor was heading; `recenter_weight()`), and every frame
`LevelEnvironmentManager.fit_shadow_distance_to_view()` keeps the sun's shadows reaching the
map's far corner (above the fixed 100 m only when zoomed out past 20).

**Source of truth.** The `MapDocument`. Masks and heights are edited in it in place; the
scatter and props rows live in their AuthoredScatter nodes while editing and are copied
back (`_sync_document()`) before every save and autosave. `AuthoringSession` counts
revisions (dirty = the saved revision is not the current one); `AuthoringHistory` is the
undo stack brushes record `{label, undo, redo, bytes}` entries into (at most 100 entries and
64 MB of `bytes`, oldest dropped first, the newest always kept).

**Brushes.** `GameMap.setup_brush_tool()` creates `BrushTool` (modal tool contract, like
`MeasureTool` and `SunGizmoTool`: dispatched from `GameMap._input()` behind the GUI click
guard, exclusive with the other two through their `toggled` signals, and
`CameraController.rmb_can_start_pan()` refuses while it is active). The brush reads
`event.position`, raycasts once per frame on layer 1 (AuthoredTerrain and Blender collision
alike), and turns gestures into calls on an `AuthoringEditor`
(`scenes/states/authoring/authoring_editor.gd`, made per opened map) which does the edits:

- **Mask strokes** (`MaskStroke`, rules in the pure `MaskBrush`): each frame the brush
  exposes the capsule it swept for the frame's seconds times flow times the dwell gain; every
  sample in it moves `1 - exp(-3 * falloff * seconds)` of the way to its target (falloff
  `(1 - t^2)^2`), in floats kept for the stroke and written back as bytes. Paint approaches
  density 1; painting over another biome is a contest (the owner fades as the newcomer
  would grow on bare ground, and the sample changes hands when the newcomer is the denser);
  thin decays density; clear decays it six times faster. On a document with `has_base_map`
  every mode also writes the erase mask as a thin amount (0..127) that becomes 255 (erased)
  once it passes the sample's hashed noise threshold, so Blender instances disappear with a
  probability equal to how thinned their spot is (clear compresses the thresholds below
  0.85). About 1 ms per frame for a 4 m brush and 7 ms for a 12 m one on a dressed 200 ft map
  (headless, worst case writing both biome and erase masks).
- **Per frame** `flush()` takes the rectangle of samples whose bytes changed and makes one
  update each: `AuthoredTerrain.update_ground_region()`, `AuthoredScatter.request_region()`,
  and `BaseScatterEraser.refresh()`, which re-filters a dressed GLB's own scatter chunks in
  the touched cells from the unfiltered rows still in the root's scene extras, with the
  loader's rule (`MapDocument.erase_filter`) and order, keeping each chunk's visible
  fraction and shrinking the removed instances out. Picking a biome warms its assets
  (`AuthoredScatter.prepare_biome`) and its ground surface
  (`AuthoredTerrain.warm_biome_surface`, threaded texture loads).
- **History:** a stroke records the "before" bytes of every 40 x 40 sample block it first
  touches and pairs them with the blocks' final bytes at the end, ZSTD-compressed (a 30 m
  stroke with a 4 m brush: about 5 KB; the scenario session averaged 11 KB per stroke); undo
  and redo put one side back and refresh exactly its rectangle. A stroke that changes nothing
  leaves no entry and no trace (a biome it added and masks it allocated are dropped).
  Canceling (RMB) reverts the blocks. Props (`PropRows`, rows in `AuthoredProps`) record the
  one 10 m cell a gesture changed, before and after: a placement plus its turn is one entry,
  consecutive Shift+wheel notches on one prop are one entry (committed 0.6 s after the last).
  Placed props are bedded with `DragPlaceController.raycast_terrain_down`, oriented like
  generated ones (upright or on the ground normal, then yaw), and scaled within the species'
  spread widened to at least +-25 %.
- **Height strokes (sculpting, P3-3a; the Sculpt tool P3-5, below):** `begin_height_stroke(op,
  target_y)` with a `HeightBrush` operation (raise, lower, smooth, flatten, tier, tier cut),
  `stroke_dab()` (or `height_dab()`), `flush()` once per frame, `end_stroke()` /
  `cancel_stroke()`; `can_sculpt()` is false on a dressed GLB (its ground is the GLB's).
  `HeightBrush` holds the pure rules: raise / lower add `raise_speed(radius)` (0.1 m/s per
  meter of radius, so a hill keeps its proportions at any brush size) x falloff x exposure;
  smooth and flatten approach their goal by `MaskBrush.amount()` (smooth toward a box mean
  over a window 35 % of the radius, `box_mean`); tiers build a shape (`tier_goal`, below);
  results clamp to +-`MapDocument.MAX_ABS_HEIGHT_M`. The strokes run through the terrain
  core (docs/systems/terraform.md); `HeightStroke` is the reference stroke its sculpt kinds are
  tested against: a copy of the heights at the start (`start_heights`), per-frame
  `take_pending()` rectangles, `revert()`. Per frame the editor sends the changed samples to
  `AuthoredTerrain.queue_heights()` / `process_heights()` within `TERRAIN_BUDGET_USEC`
  (4 ms) and snaps the plants and props standing on them within `SNAP_BUDGET_USEC`
  (2.5 ms): `GroundSnap.snap_rows()` (Y from the triangle height, normal-aligned species
  turned by the arc from the old ground normal to the new, keeping yaw and lean) and
  `GroundSnap.rebed_props()` (a prop whose ground changed takes the new Y, and a
  normal-aligned one the new normal with its own yaw), both relative to the rows and
  heights at the stroke's start, applied with `AuthoredScatter.move_rows()`; a frame's
  leftover work carries over through `tick()` / `step_height_work()` (the controller
  calls it every frame, so it drains with the brush put away). The collision is not
  updated mid-stroke; `raycast_ground(origin, direction)` (and `BrushTool._resolve_hit`
  while `is_sculpting()`) marches the document's triangles instead
  (`TerrainMeshBuilder.raycast`, 0.02-0.3 ms). `end_stroke()` finishes the work, updates
  the collision once, queues the settling chunk rebuilds, asks the scatter to regenerate
  the stroke's area grown by one more sample step than `request_region()` adds (normals
  read a sample either side; reach + 2 steps in all), so slope rules add and remove plants
  with the grow / shrink animation, and records one history entry: the terrain core's gesture
  (its edits and their inverse) plus the ground record, the props rows the stroke moved.
  Generated rows are not stored: undo and redo snap them to the restored ground at once and
  regenerate the area, and generation is a pure function of the document.
  `ground_height_at(point)` gives the Flatten target and the height a Tier press reads.
- **Rocks survive terrain changes (P3-7, the user's decision of 2026-09-27):** a sculpt
  stroke never removes the rocks under it; rocks tilted by the moving ground break up the
  edges of height jumps and the flanks of hills. At the stroke's end `RockKeeper`
  (`scenes/states/authoring/rock_keeper.gd`, rules in the pure `RockKeep`,
  `utils/rock_keep.gd`) works out on a worker which drawn rock-role instances
  (`ScatterGround.ROLE_ROCK`: boulders, rocks, stones; not logs, which are deadwood and
  would bridge a drop) the stroke's regeneration would remove, whatever the rule (slope,
  cliff, scree, footing, relations): `RockKeep.start_removed` generates the rock species of
  the affected cells on the start and the end heights and keeps the keys the end lacks (about
  0.15 to 0.35 s of worker time for a tier through a boulder field), one low-priority group item
  per biome and side that waits for nothing, dispatched from the main thread. The stroke's
  regeneration is requested only once that lands, so no rock shrinks meanwhile; the survivors
  then leave the scatter and join the props, both unanimated (10 ms headless, 25 to 40 ms in
  the running game, once per stroke). Props are the store because generation is a pure
  function of the document and a kept rock must persist: props already save, load, undo,
  redo and reach peers. A kept rock stands as the per-frame snap tilted it (the snap and
  rock props' re-bedding cap every rock at `RockKeep.MAX_TILT_RAD`, 55 degrees off vertical,
  keeping yaw and lean, so none points straight out of a 63 to 66 degree tier face) and is
  bedded on its own tilted base (`GroundSnap.bed_under`: the base plane is sunk until it lies
  nowhere above the ground under the footprint; lowest_under for an upright row, no sink on
  an even slope, and the lowest ground would bury a small rock lying on a face). Nothing is
  added: instances the new ground allows follow the normal rules. The stroke's history record
  (`{props_before, props_after, kept}`) is filled when the worker lands, before anything can
  read it (`finish_height_work()`, which undo, the next stroke of any kind, prop gestures and
  save all call first; autosave and the render harness's `wait_ready` wait); undo puts the
  kept rows back into the scatter as they stood at the stroke's start and redo takes them out
  again, in place. No twins: `AuthoredScatter.blocker_source` is the props node, and every
  regeneration job carries the footprints of its rock props (`RockKeep.blockers`, 0.45 of
  the asset's widest dimension times its scale); `ScatterGenerator` drops the row of any
  rock, tree or shrub (a rock role or a footing) whose origin lies inside one, while the
  instance still counts for relations and clearance. A hand-placed rock blocks the same way,
  so a regeneration no longer leaves a generated boulder inside a placed one.
- **Sculpt tool (P3-5):** `BrushTool.Mode.SCULPT` with `sculpt_tile` (the panel's Raise,
  Smooth, Flatten or Tier tile); the press's operation is the pure
  `BrushTool.sculpt_op(tile, ctrl, shift)` (Ctrl: lower / cut; Shift: smooth from any tile),
  started by `_begin_sculpt()` with its target: Flatten the ground height under the press,
  Tier `AuthoringEditor.tier_target(point, radius, down)`, which reads the press height and
  picks a whole tier with `HeightBrush.tier_target_level` (from flat ground or between tiers
  the next tier up, Ctrl the one below; from a tier top that tier when
  `HeightBrush.tier_neighbors` finds lower ground in the ring, so a stroke from a top's edge
  extends it, else the tier above; Ctrl mirrored). The tier profile (the user's rock-cliff
  decision): every sample remembers its inset (how far inside the ring the stroke reached
  it, the largest over the stroke), and `HeightBrush.tier_goal(start, target, inset)` gives
  its height: a face at the ring's edge at `TIER_FACE_DEG` (74 degrees, never narrower than
  `TIER_MIN_FACE_M` 0.3 m), ending `TIER_LIP_M` (0.25 m, at most 30 % of the rise) below the
  target, a convex lip rounding up over `TIER_LIP_WIDTH_M` (0.5 m), then the flat top
  exactly at `k * tier_height_m`; a cut mirrors it with the lip as the rim. That sharp
  profile is averaged over a tent `TIER_SOFTEN_M` (0.5 m) wide on either side before it is
  sampled (P3-7, `HeightBrush.soft_tier_offset`, closed form): sampled sharp, a 0.37 m face on
  the 0.25 m grid broke into a sawtooth up to 0.25 m deep along any face that did not run
  along a grid axis or the drawn quad diagonal (an adaptive diagonal was measured and only
  fixes exact 45 degree faces); soft, the teeth stay under 0.075 m at every angle
  (`test_diagonal_tier_faces_do_not_saw`) and the face is 66 degrees at its steepest.
  `HeightStroke` measures the inset from `TIER_SOFTEN_M` outside the ring, so the face
  stands where the sharp one did and its toe eases out up to half a meter past the ring.
  The shading normals read about 63 degrees on the face at the 0.25 m spacing, past
  `TerrainRules`' full-rock slope, so
  the automatic dressing makes the face the biome's cliff rock, keeps the lip's shoulder
  ground (the lip rule) and gathers scree at the concave foot. TIER only raises samples that
  began below the target and TIER_CUT only cuts, so strokes over existing tiers never climb
  or dig past the press tier. The dab moves samples toward their goal at `TIER_RATE` at full
  weight (the tier rises in a fraction of a second under the brush) and snaps within 2 mm;
  `HeightStroke.complete()` puts every reached sample on its goal when the stroke ends. The
  cursor conforms to the document's heights every frame while sculpting, a still pointer
  keeps its ground point during a stroke, canopies over the ring fade (as for Thin / Clear),
  and Tier / Flatten show their target under the ring (`BrushTool.tier_readout`).
- **Surface strokes (the Paint tool, P3-6):** `BrushTool.Mode.PAINT` with `paint_surface`
  (the panel's tile); a press calls `AuthoringEditor.begin_surface_stroke(surface, erase)`
  (`erase` = Ctrl at the press), which is false on a dressed GLB (`can_paint()`, the same
  rule as `can_sculpt()`), with nothing to erase, or when every slot holds paint (the brush
  then emits `paint_refused` and the controller toasts `surface_refusal()`'s reason).
  `SurfaceStroke` (`utils/surface_stroke.gd`) mirrors `MaskStroke` on the eight weight
  channels: `MaskBrush`'s falloff and exposure at `SURFACE_GAIN` (1.5x the biome rate, so a
  pass at a natural speed covers about 0.75 under the center); paint moves the slot's coverage
  toward 1 and the other slots keep their stroke-start weights while they fit in 255 minus
  it, then scale down together (the newest paint wins, as `set_surface_weight()` says;
  computed from the start bytes every dab, so a long dwell does not erode them by rounding);
  erase multiplies every slot at a sample by one remaining fraction (`ERASE_GAIN` 2x). Slots:
  `begin()` claims the surface's slot with `MapDocument.ensure_surface()` (its slot, a new
  one, or a fully erased one renamed; the list and a first weights array are replaced by
  new arrays, never resized in place) and `finish()` drops trailing slots left without paint
  (`trim_unused_surfaces()`), so erasing a surface completely frees its slot; the slot list
  before and after and whether the weights existed are part of the diff. The Paint tool lays
  these rules as the terrain core's paint coats (`PaintKind`, held to `SurfaceStroke` by
  `test_terra_paint.gd`), and history holds the core's gesture. Per frame `flush()` only calls
  `AuthoredTerrain.update_ground_region()` for the changed samples (a partial blit; the
  layer table re-plans only when a surface enters or leaves the list). Scatter follows at
  stroke end, undo and redo, and only when a built or cliff-role surface is in the diff's
  slot lists (`SurfaceStroke.changes_plants()`): `AuthoredScatter.request_region()` over the
  stroke's area grown by a step and the painted edge warp, so covered plants shrink out and
  uncovered ones grow back. Ground-role paint changes no plants (it yields to the rock on
  faces and is ground elsewhere), so it regenerates nothing. `slot_refusal()` walks the
  entries only when all `MapDocument.PAINT_SURFACE_LIMIT` (8) slots are taken
  (`MapDocument.used_surface_slots`, one pass that stops at each sample's first unused entry).
- **Water (P4-3):** a river, a pond stroke and a water erase are `TerraEditor` gestures
  (`carve_river`, `paint_pond_begin`, `erase_water_begin`; `TerraWaterTools`, `TerraWaterLive`),
  one history entry each; `AuthoringEditor.water` (`WaterEditor`) lands the derived water, with
  the water surface, wet dressing and plants following; see
  [docs/systems/water.md](systems/water.md) (Authoring).
- **Water tool (P4-4):** `BrushTool.Mode.WATER`, its work done by a `WaterBrush`
  (`scenes/states/authoring/water_brush.gd`, `BrushTool.water`: shape, depth and flow the
  panel's `WaterToolPane` sets). River: the line tool Fire's Line shares (card F5e): the press
  starts a line recorded as the pointer moves (`LineGesture`: a point every 0.6 m, or 0.6
  half-widths for a wide river; two Chaikin passes keeping both ends), previewed as the line
  tool's ribbon on the ground at the river's width, a gradient and chevrons pointing downstream
  (`LineRibbon` in `WaterBrush.ribbon_style()`, explicit indices, the inside of a tight bend
  clamped so quads never twist) with the readout "River  Waist  40 ft" in the level's units;
  the release carves it (`TerraEditor.carve_river`, the drawn
  direction is the flow), and the line stays as a veil of water (the pond's, `river_shape`)
  until its water draws; RMB
  or Escape before the release drops it. Pond: a pond stroke dabbed like the Biome brush, the
  dab growing with dwell (up to 1.35x), its dabs previewed as faint discs; a press in a pond
  extends it. Ctrl at the press (either tile): an erase stroke, in the erase ring's salmon with
  the chip "Erase water". The width is the brush size (`WaterBrush.stroke_radius`,
  `WaterBrush.radius_for`: never below the depth class's `WaterCarve.min_half_width`, at most
  `WaterBody.MAX_HALF_WIDTH_M`; the Water mode's brush may go down to 0.2 m, the others keep
  1 m). A refused press or release emits `BrushTool.refused` (the controller toasts it). The
  controller sets `use_worker`, and the rail item is enabled where water can be carved or,
  on a dressed GLB, only when the document has water to cross: the Crossing tab
  (`set_water_available`).
- **Bounds on relief:** the camera's near plane stays above the terrain's top
  (`CameraController.set_ground_top`, set by `MapSourceLoader.install` for any map with an
  `AuthoredTerrain`, play time included, and every frame in authoring; the camera moves back
  along its own view axis, which leaves the picture unchanged; a Blender map keeps 0 and the
  old behavior). On top of that, at every zoom on every map, the near plane is pulled back
  behind the camera (a negative `near`, `_hold_near_plane_over_canopies`, Polish 2026-10-05) so
  no canopy is sliced; the camera is not moved further for it, because shadows and fog measure
  from the camera, and ray origins now start behind it (CONVENTIONS.md "Camera System"). Authoring's zoom fit, pan bounds and shadow bounds span the lowest ground
  to the highest plus `CONTENT_HEIGHT_M` (`fit_size_for_extent(..., floor_m)`,
  `far_ground_depth(..., ground_y)`); once a sculpt edit (or its undo) has settled, the
  controller refits them and resizes the reflection probe when the range changed. A map
  loaded with relief needs nothing extra: its chunks are built before the probe and camera
  bounds are measured.
- **Canopy fade:** while Thin / Clear, Sculpt, Paint or Water is the tool, `BrushTool` makes its
  ring the canopy fade's brush window (`CanopyFade.set_brush(center, 1.35 x radius)`, the
  `canopy_brush` shader global, cleared for other tools and on deactivate), so the crowns
  between the camera and the ring drop out card by card and limb by limb with the trunks kept,
  as in the view-center canopy fade; the window grows from the ring's center in 0.15 s and
  closes back in from its edge in 0.4 s. In play only while a press is held
  (`fade_held_only`). A mode may also ask for the canopy cut (`BrushMode.fade_cut`,
  `CanopyFade.set_cut`, the `canopy_cut` global), the one fade that takes trunks too: only the
  Village tool's picked piece does (villages.md section 14). It was a token entry of the per-token
  occlusion fade until 2026-10-10 (that fade, whose per-pixel screen door dithered whole trees,
  trunks included, was removed 2026-11-15: a covered token shows through the token ghost).

**Save.** `save_async()` waits for scatter regeneration to land, then
`AuthoringController.write_level()`: a new level gets `LevelManager.new_folder_name()`,
`map.ttmap` is written first through `MapDocumentIO.write()` (atomic; invalidates the host
hash cache), then `level.json` with `map_document` set (`LevelManager.save_level_folder`),
then a 320x180 thumbnail of the current view (`LevelManager.save_thumbnail`). The drawer
stays open. Autosave every 30 s while dirty to `user://levels/_autosave/map.ttmap` plus
`map_level.json` (the Level Editor owns `level.json` in that slot; `get_saved_levels()`
never lists `_autosave`).

**Leave.** The rail's leave item, or Escape with the drawer closed, calls
`request_leave()`: at once when clean, else `UIManager.show_choice()` with Cancel /
Discard / Save and leave. `exit_requested(level)` makes Root change to TITLE_SCREEN (whose
grid is rebuilt, so the saved card and thumbnail show) and, when the request came from the
Level Editor, reopen the editor on the saved level (`open_level_editor_with_level`).
`_exit_authoring_state()` calls `teardown()` (drops any load in flight, releases Escape)
and frees both nodes.

---

## Networking

The project uses a **host-authoritative architecture** for multiplayer.

### Key Concepts

- **Host** acts as the server, clients connect via room codes or Steam invite
- **Steam Networking** provides relay transport via Valve's SDR network (no server infrastructure)
- **Who owns what:** a token's transform lives on its `BoardToken` node, and on the host
  `GameState` is pulled from the node (`GameState.sync_from_board_token()`, called by
  `TokenSpawner` and `NetworkStateSync`). Token properties, permissions and drag locks are
  written into `GameState` by the host and sent from it. A client's `GameState` is a copy the
  host's messages write; a client changes shared state only by asking the host
  (`NetworkTokenSync`, `NetworkPermissions`)
- **NetworkStateSync** handles rate-limited state broadcasting

### Connection Flow

```
Host Flow:
1. Initialize Steam → Create Steam lobby
2. Start SteamMultiplayerPeer host → Emit room code (base-36 lobby ID)
3. The session opens in ROOM; a client that connects lands in the room, or, while a map
   is out, gets the level and then the game state (LateJoinerSync)

Client Flow:
1. Enter room code on the title's card (or accept Steam invite) → Join Steam lobby
2. Create SteamMultiplayerPeer client → Connect to host
3. ROOM, or at a table: receive level data → load it → receive game state → Play
```

### State Synchronization

- **Transform updates**: Unreliable, at most 20 a second per token (`TRANSFORM_SEND_INTERVAL`), the rest batched every 33 ms
- **Property updates**: Reliable, immediate
- **Full state sync**: Sent to late joiners

### RootNetworkHandler

`RootNetworkHandler` (`scenes/root_network_handler.gd`) provides static helpers for client-side token state mapping. It bridges the `NetworkStateSync` and `NetworkManager.game_sync` signals to token visuals during the PLAYING state; `LevelFlow` holds the handlers it connects.

| Component | Role |
|-----------|------|
| `NetworkManager` (autoload) | Connection lifecycle, RPC transport, player tracking — always active |
| `RootNetworkHandler` (static helpers) | Client-side state → token visual mapping — active during PLAYING only |

```gdscript
# Root._enter_playing_state() (client) -> LevelFlow.start_client_table()
RootNetworkHandler.connect_client_signals(self)  # self: the LevelFlow

# Root._exit_playing_state() -> LevelFlow.stop_client_table()
RootNetworkHandler.disconnect_client_signals(self)
```

See [NETWORKING.md](NETWORKING.md) and [CONVENTIONS.md](CONVENTIONS.md) for complete documentation.

#### Token tracking API

- `TokenSpawner.track_network_token(token)` / `untrack_network_token(network_id)` register and forget tokens created from network state, keeping the `network_id` reverse index that `find_token_by_network_id()` (drag locks, permissions, undo) depends on. `RootNetworkHandler` calls the `LevelPlayController` forwards of the same names and never writes `spawned_tokens` directly.
- `TokenPlacement.sync_from_board_token(token)` is the single place that copies live token state (transform, stats, `is_alive`, `status_effects`) into a placement; both `from_board_token()` and the in-play Save Level path use it.
- `BoardToken.heal(amount)` on a downed token revives it via `revive(amount)`, so context-menu heals and undo of a killing blow bring the token back.
- In single-player, `TokenSpawner._on_token_transform_changed` syncs moves into `GameState` directly (there is no host broadcast offline).

---

## Asset Management

The asset system supports local and remote asset packs with multiplayer synchronization.

### Key Concepts

- **Asset Packs** contain models and icons with manifest.json
- **Variants** allow multiple versions of an asset (e.g., shiny, fire)
- **Remote packs** specify `base_url` for HTTP downloads
- **P2P streaming** provides fallback when the client has no URL: host redirects to HTTP if it knows a public URL, otherwise streams the file directly
- **Placeholders** shown while assets download
- **Two-level caching** - disk cache for downloads, memory cache for loaded models

### Asset Resolution

```
1. Check local file (user://user_assets/)
2. Check disk cache (user://asset_cache/)
3. Download from URL (if available)
4. Request from host via P2P (host redirects to HTTP if it has a public URL, otherwise streams)
```

### Model Loading Flow (tokens via AssetManager)

```
1. Check memory cache (already loaded this session)
2. If not cached, load from resolved path:
   - res:// paths: Use ResourceLoader (threaded)
   - user:// GLB: Use GlbUtils async loader (full background thread)
     File I/O, GLB parsing, and scene generation all run on a
     WorkerThreadPool thread — zero main-thread blocking.
3. Cache loaded model in memory
4. Return duplicate/instance for caller
```

### Map Loading Flow (via GlbUtils.load_map / load_map_async)

Maps use a unified pipeline that handles both `res://` and `user://` paths:

```
1. GlbUtils.load_map_async(path, create_static_bodies, light_scale)
2. Loads scene (ResourceLoader for res://, GLTFDocument for user:// GLB)
3. Applies post-processing:
   - flatten_non_node3d_parents() — fix transform inheritance chains
   - process_collision_meshes() — create StaticBody3D from naming conventions
   - process_animations() — strip _loop suffix, set loop mode
   - process_lights() — apply intensity scaling
   - WaterGlbUtils.process_water_meshes() — animated water on "-water" meshes
   - ScatterGlbUtils.process_scatter_instances() — user:// GLBs only: chunked
     MultiMeshInstance3D foliage from the tt_scatter_instances scene extras
   - MeshInstancingUtils.process_duplicate_mesh_instancing() — collapse duplicates
     sharing one Mesh into MultiMeshInstance3D nodes (must run last: it depends on
     collision meshes already being hidden and water planes already claimed)
4. validate_transform_chain() — safety assertion after loading
5. Add to GameMap.map_container
```

`load_map` / `load_map_async` (and `load_glb_with_processing(_async)`) take an optional
`scatter_filter`, a keep-predicate `func(origin: Vector3) -> bool` handed to
`process_scatter_instances(..., row_filter)`: a level's `map.ttmap` passes
`MapDocument.erase_filter()` so its erase mask removes the Blender scatter under erased
samples (origins in the GLB-root frame, which is the document's frame). No filter, no
change. A species the filter empties is still resolved so its template is freed.

**Play-time level load** (`LevelPlayLoader._load_level_map_async`): a folder level has a
`map.glb` (`map_path`), a `map.ttmap` (`map_document`), or both.

1. `_resolve_map_sources()`: each named file comes from the level folder, else (a client)
   from the download cache when its content hash matches the host's
   (`LevelData.map_hashes`), else it is missing. A client requests what is missing and
   `MapDownloadCoordinator` resumes the load once every file is here. A host missing its
   GLB fails; a host missing only its document plays the GLB with a warning toast.
2. `load_map_sources_async(glb_path, document_path)` (shared with the client download
   path; a thin wrapper over `MapSourceLoader.load_async`, which authoring mode uses too):
   reads and validates the document and splits its scatter + props rows into
   10 m cells on a worker thread; loads the GLB with the erase filter, or builds a bare
   `LevelMap` root holding an `AuthoredTerrain` (ground textures preloaded on threads,
   chunk meshes built per frame) that carries `AUTHORED_MAP_LIGHTING` as scene extras.
   For that root the pure data runs on worker threads while the textures load
   (`AuthoredLoadPrep`, P4b-0, one task per part, each reading the document only and
   writing its own Dictionary): the wet dressing (`WaterDressing.field_of`), the water
   geometry (`WaterMeshBuilder.build`), the rule fields with every chunk's mesh arrays, and
   the skirt arrays. The main thread then only makes nodes and resources from them
   (`AuthoredTerrain.create(..., prepared)`, `AuthoredWater.create(doc, built)`,
   `TerrainMeshBuilder.mesh_of`): no textures or other renderer resources are made on a
   worker, so it is also safe under the headless dummy renderer
   (`GlbUtils.threaded_loads_safe`). A height edit drops any prepared chunk arrays not yet
   used. New maps (`build_async`) take the same path; a dressed GLB builds its (rare)
   authored water on the main thread as before;
   then, when the document has rows, one `AuthoredScatter` under the root: species load
   on threads (`prepare_assets`) and resolve within an 8 ms frame budget
   (`resolve_prepared`), and cells build within the same budget (`begin_build` /
   `build_cells` / `end_build`). Props are merged into the same rows (the document on
   `LevelPlayController.loaded_map_document` keeps them apart for the authoring tools),
   except over a dressed GLB, whose props get their own `AuthoredProps` node (see
   "Dressing ground").
   An unreadable document beside a GLB loads the GLB alone (warning toast); alone it fails.
3. `_finalize_map_loading(root)` as for any map: `MapSourceLoader.install()` (environment,
   water, weather, `notify_map_loaded`, measure tool and grid, and
   `AuthoredScatter.species_added` wired to `GameMap.adopt_foliage_materials()` and
   `add_wind_materials()`), the camera fit (`MapViewFit`, shared with authoring), then the
   foliage density budget and its toast, then for a GLB map its ground sampled from its
   collision: a dressed one's as authoring opens it (`MapSourceLoader
   .fit_dressing_ground_async`, see "Dressing ground"), any other for the grid alone
   (`fit_grid_ground_async`, time-sliced, 30-290 ms wall on the reference levels; see
   "Grid Overlay").

Measured (headless, main thread only, fully painted 200 ft temperate forest: 30,755 rows,
1,007 nodes): document read 180-540 ms on a worker, terrain about 100 ms spread over
frames, species 56 ms (about 0.3-0.6 s with a real renderer), cells 110-125 ms spread,
budget 7 ms, finalize about 60-70 ms in one frame. Longest load frame 70-84 ms (the last
cell batch + budget + finalize); warm load 0.53 s, cold 1.1 s headless, about 2 s cold
with rendering. With the workers (P4b-0, 150 ft badlands with five water bodies, real
renderer): the main thread's terrain build 224 -> 48 ms and the water 100 -> 14 ms, a warm
load 855-876 -> 685-703 ms; `docs/history/performance_log.md` "P4b-0: authored map load on workers".

Scatter building is split in two. `ScatterGlbUtils.build_scatter(parent, groups,
resolve, foliage_overrides, chunk_size)` takes rows (species key -> Y-up transform rows)
and a resolver, `resolve.call(key) -> {"mesh", "wind_category", optional "name"}` or `{}`
to skip, and builds the chunked, shuffled, wind-shaded MultiMeshInstance3D nodes under
`parent`; it never classifies by name and never frees what the resolver returned.
`process_scatter_instances()` is the GLB wrapper: its resolver finds the template node
by name in the map, classifies its wind category with `WindFoliage.classify_category()`,
and frees the templates afterwards. In-game authored maps do not go through
`build_scatter()`: `AuthoredScatter` (see "Authored scatter" below) resolves each palette
species once, builds each (species, cell) node with `ScatterGlbUtils.build_chunk()`, and
rebuilds single cells while a brush paints. `PaletteLibrary.resolver()` still plugs a
palette into `build_scatter()` for one-shot builds (`utils/palette/palette_library.gd`: the palette the
content libraries serve, the shipped core `res://libraries/core` first, in the form of
`docs/ASSET_PIPELINE.md` section 9), which loads each asset GLB once per palette root
(`AssetStore`: a `GLTFDocument` parse of the raw file, which ships in the pack as an
`importer="keep"` file; never `ResourceLoader`), takes the wind category from the library's
catalog, and hands out a fresh `Mesh.duplicate()` per
call so one map load's wind overrides never leak into the next. The output is the same
nodes either way, so FoliageDensityController and the foliage
budget apply unchanged.

Duplicate mesh instancing is a load-time draw-call optimization: Blender linked
duplicates (Shift+D, or a Place Helper scatter stroke) arrive as N nodes sharing one
Mesh resource, and each group of 25+ small ones becomes a single MultiMeshInstance3D.
It needs nothing from the exporting tool, so it also applies to user-uploaded maps
authored without terrain-paint — unlike `process_scatter_instances()`, whose
Geoscatter instances are not real objects in the file and must be carried as scene
extras. Groups are skipped when instancing would break something else: large meshes
(a prop big enough to hide a token stays a real node), skinned or animated
nodes, and anything with a material override. Source nodes that have children — a
prop's own collision body, typically — are kept with `mesh = null` rather than freed,
so collision survives.

#### Known limitations and future iterations

Recorded from the first pass so a later one doesn't have to rediscover them. None are
bugs; each is a deliberate trade made to keep the first version safe.

1. **Instanced props are not covered-token aware.** (This was "no occlusion fade": the
   per-token occlusion fade was removed 2026-11-15, but the `max_extent` guard (2.0m)
   stays, so a prop big enough to hide a token is still a real node.) The token ghost
   reads the depth buffer, so a MultiMesh prop covers a token and shows its ghost like
   any other surface; `max_extent` could now be raised or dropped on that count, which
   has not been measured.
2. **A MultiMesh is culled as one AABB.** Props spread across a whole map are drawn
   whenever any part of the group is on screen, so this trades per-instance frustum
   culling for the draw-call saving. Fine for the small props it currently accepts.
   *If profiling ever shows fill/vertex cost dominating:* build one MultiMesh per
   spatial grid cell instead of one per mesh, so each has a tight AABB.
3. **No per-instance picking or per-instance state.** Harmless today because map
   StaticBody3D nodes are `input_ray_pickable = false` anyway, but a future
   "click this rock" feature would need instanced props excluded — by name suffix, or
   by keeping their visual node.
4. **Thresholds are constants, not content-tunable.** `DUPLICATE_INSTANCING_MIN_COUNT`
   (25) and `DUPLICATE_INSTANCING_MAX_EXTENT` (2.0) are already parameters on the
   function; if real maps disagree about the right values, surface them through
   `LevelData` alongside `foliage_overrides`.
5. **Only shared-Mesh duplicates group.** Objects duplicated with independent mesh
   data (Blender's full copy, or Place Helper's "Object" duplicate mode rather than
   "Instance") each carry their own Mesh resource and are left alone, even when
   geometrically identical. *Options if that becomes common:* hash surface arrays to
   detect equivalent meshes (expensive at load time), or merge duplicate mesh
   datablocks on the Blender side before export — the authoring-side fix is much
   cheaper than the runtime one.
6. **Retired source nodes stay in the tree** (with `mesh = null`) whenever they have
   children, so node count doesn't drop even though draw calls do. Reparenting those
   children up one level with composed transforms would let the node be freed, but
   that's more scene surgery than the saving justifies.
7. **`cast_shadow` is taken from the group's first node.** Duplicates that disagree
   about shadow casting will all follow the representative. If that ever matters, add
   `cast_shadow` to the grouping key rather than special-casing it.

For mid-game token spawns, `BoardTokenFactory.create_from_asset_async()` shows a
placeholder token instantly when the model isn't cached, then upgrades it
asynchronously once the background load completes.

### Creating Packs

Place in `user://user_assets/` (Windows: `%APPDATA%\Godot\app_userdata\TTSim\user_assets\`):

```
my_pack/
├── manifest.json   ← optional; omit for manifest-free auto-discovery
├── models/*.glb
└── icons/*.png
```

See [ASSET_MANAGEMENT.md](ASSET_MANAGEMENT.md) for complete documentation.

---

## UI Architecture

### Layer System

UI uses CanvasLayers for z-ordering:

| Layer  | Purpose                 |
| ------ | ----------------------- |
| 2      | Persistent UI (AppMenu) |
| 10     | Pause overlay           |
| 80-110 | UIManager components    |

### Overlay System

Overlays are UI panels that respond to ESC key:

1. Register with `UIManager.register_overlay(self)`
2. Implement `animate_out()` or `close()` method
3. Unregister with `UIManager.unregister_overlay(self)`

ESC priority:

1. Close modals (confirmation dialogs)
2. Close overlays (level editor, settings)
3. Toggle pause (if playing)

### AnimatedVisibilityContainer

Base class for in-scene animated UI panels (extends `Control`). Provides:

- `animate_in()` / `animate_out()` methods
- Configurable timing and easing via exports
- Lifecycle callbacks: `_on_before_animate_in()`, `_on_after_animate_out()`, etc.
- Automatic open/close sounds (toggle via `play_open_close_sounds` export)

Used by: `TokenContextMenu`, `AssetBrowserContainer`, `LevelEditor`

### AnimatedCanvasLayerPanel

Base class for full-screen overlay panels (extends `CanvasLayer`). Provides:

- `animate_in()` / `animate_out()` with backdrop + centered panel animation
- Automatic open/close sounds (toggle via `play_sounds` export)
- Lifecycle hooks: `_on_panel_ready()`, `_on_after_animate_in()`, `_on_before_animate_out()`, `_on_after_animate_out()`
- Expects scene structure: `ColorRect` (backdrop) + `CenterContainer/PanelContainer` (content)

Used by: `SettingsMenu`, `PauseOverlay`, `ConfirmationDialogUI`, `UpdateDialogUI`

See `THEME_GUIDE.md` for detailed usage of both base classes.

---

## Level System

### LevelData Resource

```gdscript
class_name LevelData extends Resource

## Metadata
var level_name: String = "Untitled Level"
var level_description: String = ""
var author: String = ""
var created_at: int              # Unix timestamp
var modified_at: int             # Unix timestamp
var level_folder: String = ""    # Folder name within user://levels/ (empty = not saved)

## Map
var map_path: String = ""        # Relative (folder-based) or absolute (legacy res://); "" = no GLB
var map_document: String = ""    # "" or "map.ttmap": the authored map document
var map_scale: Vector3 = Vector3.ONE
var map_hashes: Dictionary       # Not saved: per-file SHA-256 from the host broadcast
var map_offset: Vector3 = Vector3.ZERO

## Scale (1 world unit = 1 meter, per glTF standard)
var grid_cell_size: float = 1.524         # World meters per grid square (default = 5 ft)
var display_unit: String = "ft"           # Unit label for distance display
var display_unit_per_cell: float = 5.0    # Display units per grid cell

## Lighting
var light_intensity_scale: float = 1.0

## Environment
var environment_preset: String = ""          # "" = use map defaults
var environment_overrides: Dictionary = {}   # Fine-tuned property tweaks
var lofi: LofiSettings                       # Typed post-processing shader params; serialized as "lofi_overrides"
var weather: WeatherSettings                 # Typed weather intensities (rain, snow, fog, wind); serialized as "weather_overrides"
var foliage: FoliageSettings                 # Typed wind-sway tuning; serialized as "foliage_overrides"

## Tokens
var token_placements: Array[TokenPlacement] = []
```

Key methods: `get_absolute_map_path()` (resolves relative paths for folder-based levels), `get_absolute_map_document_path()`, `has_map()` (a GLB, a document, or both), `is_folder_based()`, `to_dict()` / `from_dict()` (for network serialization), `duplicate_level()`, `validate()` (accepts a document-only level and checks every named file exists).

`map_document` arrives from the host in the level dict, so `from_dict()` accepts only `""`
or `"map.ttmap"`. `map_hashes` (streaming variant id -> SHA-256, see `MapFileHash`) is
written by `to_dict()` only when non-empty, which only a broadcast level is, and is
sanitized on read (known variants, 64 lowercase hex characters).

`lofi`, `weather`, and `foliage` are typed `Resource` fields (`resources/lofi_settings.gd`,
`resources/weather_settings.gd`, `resources/foliage_settings.gd`), not raw dictionaries. Each has a
`KEYS` array, `default()`, a complete `to_dict()` (every key, every time), a sparse-tolerant
`from_dict()` (older level files with only some keys still load, filling the rest with defaults),
and `copy_settings()`. The JSON keys under which they serialize (`lofi_overrides`,
`weather_overrides`, `foliage_overrides`) are unchanged from the old dictionary-based fields, so
existing level files load without migration; `_set()` also absorbs the legacy dictionary shape from
older `.tres` files.

See [lighting-and-environment.md](lighting-and-environment.md) for the environment configuration layering model and how `environment_preset`, `environment_overrides`, and map defaults interact.

### TokenPlacement Resource

Represents a placed token in a level definition (static, design-time data). Uses the pack-based asset system for model identification.

```gdscript
class_name TokenPlacement extends Resource

## Unique identifier (also used as network_id when spawned)
var placement_id: String

## Asset identification (pack-based system)
var pack_id: String = ""
var asset_id: String = ""
var variant_id: String = "default"

## Transform
var position: Vector3 = Vector3.ZERO
var rotation_y: float = 0.0
var scale: Vector3 = Vector3.ONE

## Token properties
var token_name: String = ""
var is_player_controlled: bool = false
var max_health: int = 100
var current_health: int = 100
var is_alive: bool = true
var is_visible_to_players: bool = true
var status_effects: Array[String] = []
```

### Level Editor Features

- **Undo/Redo** — Snapshot-based (`Ctrl+Z` / `Ctrl+Y`). Captures `LevelData.to_dict()` before each mutation. History capped at 50 entries with deduplication.
- **Autosave** — 30-second timer writes to `user://levels/_autosave/level.json` when unsaved changes exist. On startup, prompts to recover if an autosave file is found. Cleared after manual save.

### Level Storage Formats

**Folder-based (current):**

```
user://levels/{folder_name}/
├── level.json    # LevelData serialized as JSON
├── map.glb       # Bundled Blender-made map (map_path), optional
└── map.ttmap     # Authored map document (map_document), optional
```

A level needs at least one of the two map files. `LevelManager` lists a level with
either, `duplicate_level()` copies whichever exist (dropping a named file that is
missing, refusing a level left with none), and the level editor keeps a level's document
when it saves (it does not create documents).

**Legacy:** `user://levels/*.tres` (Godot Resource format, read-only migration path).

**Autosave:** `user://levels/_autosave/level.json` (cleared after manual save).

See [CONVENTIONS.md](CONVENTIONS.md) for the full `level.json` schema and path resolution details.

### Session store (Resume)

A hosted session is kept beside the levels, never inside them, so the GM can end it tonight
and resume it tomorrow (`Paths.SESSIONS_DIR`, a store of its own in `Paths.store_paths()`):

```
user://sessions/{id}/
├── session.json          # name, times, GM, shelf, table pointer, players, party, grants
└── tables/
    ├── {folder}.json     # one map's kept state: tokens, look, live-edit op log, base
    └── {folder}.ttmap    # its edited map document, when its terrain changed
```

`SessionFile` (`utils/session_file.gd`) owns the shape, the atomic write (each file to
`<name>.tmp`, then renamed over the old one) and reading it back as untrusted; `SessionKeeper`
(`scenes/session_keeper.gd`, a child of Root's `TableMover`) decides what goes in and when, and
restores it on Resume. Nothing in the session store writes into `user://levels/`; a map's
folder is only read, to compare its files with the base its state was kept against. Format,
triggers and the Resume rules: [NETWORKING.md](NETWORKING.md) "Session file and Resume".

### Map document (map.ttmap)

In-game map authoring (in progress) stores everything authored in tt-sim for one level in
`user://levels/{folder_name}/map.ttmap`, beside `level.json` and the optional `map.glb`.
Without a `map.glb` it is a fully in-game map; with one (`has_base_map`) it dresses that
Blender map. The format is tt-sim-internal, not a producer contract, so it lives here
rather than in `ASSET_PIPELINE.md`.

- **Classes:** `MapDocument` (`resources/map_document.gd`) is the in-memory form and owns
  the geometry and domain limits; `MapDocumentIO` (`utils/map/map_document_io.gd`) reads and
  writes the file: `write(doc, path) -> Error`, `read(path) -> {document, warnings}`,
  and the pure `parse(entries)` / `serialize(doc)` pair the tests drive.
- **Container:** one ZIP (`ZIPPacker`/`ZIPReader`), format 4 or 5 (since 2026-11-09; formats
  1 to 3 had JSON rows and are refused). Entries: `manifest.json`
  (format, palette version, map seed, size in cells, cell size, sample spacing, tier
  height, base surface, `has_base_map`), `height.bin` (float32 LE heights), `scatter.bin`
  and `props.bin` (palette asset id -> `[lx, ly, lz, qx, qy, qz, qw, sx, sy, sz]` Y-up
  rows, the `tt_scatter_instances` format, stored as integer byte-plane columns on the
  2^-10 m grid by `MapRowsCodec`; layout in `docs/systems/map_document.md` "Rows as binary"),
  optional `erase.png` (L8, > 127 = erased),
  optional `authoring/biomes.png` (R = biome slot, 0 none / index + 1; G = density) with
  `authoring/biomes.json` (`{"biomes": [palette biome id, ...]}`), optional painted
  surfaces (below), optional water (below), and optional `fire.png` (L8 persistent ground
  fire intensity, 0 none, never all zero; drawn by `FireField`, painted by the Fire tool;
  `docs/systems/map_document.md`, and "Persistent fire" below). Unknown entries are ignored, so later
  phases add entries without a format bump. Every entry carries one fixed modification time
  (`MapDocumentIO.ENTRY_TIME`, a 1980 date) instead of ZIPPacker's wall-clock default, so the
  same document always packs to the same bytes and an unchanged re-save keeps its `MapFileHash`.
- **Size (measured 2026-10-09 with JSON rows, 200 ft maps):** a fresh starting-cover map was
  0.2-0.26 MB (about 3.7K scatter rows); a full-density grassland map 1.37-1.48 MB (43K rows),
  93-99% of it `scatter.json` at about 93 B per row. `height.bin` is 100 KB zipped on a
  sculpted map, 250 B on a flat one. The file is sent zstd-compressed, which gains nothing
  over the ZIP's deflate. For comparison a painted Blender `map.glb` of a small interior sent 12.9 MB.
  Format 4 (2026-11-09) stores the rows binary; the before and after numbers at 100, 200 and
  320 ft are in `docs/history/performance_log.md` "Map document format". uint16 row-delta heights
  (100 KB to 18 KB) remain a candidate for a later bump. The measurement jobs and the
  encoder prototype are kept in `tools/map_size/` (README there).
- **Water (phase 4):** `splines.json` (`{"version": 1, "bodies": [...], "flow": {...}}`):
  each body has a stable `id` (1..255, unique), `kind` `river` or `pond`, `depth`
  (`ankle`, `waist`, `deep`) and `level_m`; a river adds `speed` (0..2) and its control
  line as `points` (`[[x, z], ...]` in map meters, upstream first, 2..512) with one
  `half_widths` entry per point (0.2..10 m), and optionally (phase 6, P6-1) the course the
  author drew on past the map edge as `beyond` (after the last point) and `beyond_up`
  (before the first), each `[[x, z], ...]` ordered outward, 1..16 points within 50 m of the
  map; a malformed one is dropped with a warning and the river kept, and a build before
  phase 6 ignores both keys (it reads only the body keys it knows). `ponds.png` (L8 on the
  sample grid) holds the id of the pond whose area covers each sample, 0 for none. `water_flow.png` is the baked
  flow map (RG8 stored as an RGB PNG), described by `splines.json`'s `"flow": {"frame":
  "map_xz", "size": [nx, nz]}` (up to 1024 per axis). Caps: 64 bodies, 32 rivers, byte
  caps 2 MB (`splines.json`) and 4 MB (each PNG). A malformed body (bad id, kind, depth,
  NaN / Inf, a point off the map, widths not one per point, over a cap, a repeated id)
  is skipped with a warning; mask bytes naming no pond are cleared; a flow map whose
  metadata is missing or does not match its PNG is dropped; the PNGs without
  `splines.json` are ignored. The writer refuses any of these (`MapWaterIO.problem`).
  An older build reads only its own `KNOWN_ENTRIES`, so it loads a map with water as a
  map without it. In memory: `MapDocument.water_bodies` (`WaterBody`), `pond_mask`,
  `water_flow`, `water_flow_size` and `water_flow_stamp` (the flow is derived data: a load
  whose stamp no longer matches the document bakes it again, `WaterFlowBaker.refreshed`, in
  `AuthoredLoadPrep`'s `flow` part); `MapWaterIO` (`utils/map/map_water_io.gd`) writes and
  validates the entries for `MapDocumentIO`. The model is below ("Water model and flow
  bake").
- **Crossings (phases 4b and 4d):** `crossings.json` (`{"version": 1, "crossings": [...]}`): each
  crossing has a stable `id` (1..255, unique), `kind` `plank`, `stones`, `arch` or `ford`,
  `start` and `end` (`[x, z]` bank anchors in map meters, 0.5..24 m apart), `levels`
  (`[start, middle, end]` walking-surface heights; the middle within 4 m of the ends' mean),
  `width_m` (plank 0.8..3 m, stones 0.4..1.2 m, arch 1.2..3 m, ford 1.5..4 m) and `style` (a
  palette biome id or ""). A v0.1.30 build drops an arch or ford entry with a warning and
  keeps the rest. Cap 64 crossings,
  256 KB. A malformed crossing (bad id or kind, NaN / Inf, an anchor off the map, a span,
  level or width out of range, a repeated id, over the cap) is skipped with a warning; a
  wrong version or no list drops them all. The writer refuses any of these
  (`MapCrossingIO.problem`, `utils/map/map_crossing_io.gd`). An older build loads a map with
  crossings as a map without them. The model is in
  [docs/systems/crossings.md](systems/crossings.md) (Model).
- **Painted surfaces (format 2, 2026-10-13):** `surfaces.json` (`{"surfaces": [palette
  surface name, ...]}`, at most 64, distinct) names the slots; `surfaces_index.png` and
  `surfaces_weight.png` (RGBA8 on the sample grid) hold up to four (index, weight) entries
  per sample, the weights high to low and 0 meaning unused. A weight is that surface's
  coverage 0..255 at the sample; the entries of a sample sum to at most 255, and the
  remainder is automatic ground. The renderer (phase 3, P3-4) lets painted surfaces override
  the automatic rules and the biome ground in proportion to their weight; these entries
  render on every peer. The rules, the format 1 migration and the validation are in
  [docs/systems/map_document.md](systems/map_document.md) "Painted surfaces"
  (`MapSurfacesIO`, `SurfaceEntries`).
- **Geometry:** the map is `w * cell_size_m` by `h * cell_size_m`, centered on the origin,
  floor at Y = 0. Heights and masks share one row-major grid (Z rows, X columns) of
  `round(extent / sample_spacing_m) + 1` samples per axis whose outermost samples sit on
  the map edges (the real step is `extent / (samples - 1)`, within half a spacing of the
  nominal one). `MapDocument.world_to_sample()` / `sample_to_world()` convert.
- **In memory:** rows are one flat `PackedFloat32Array` per asset (10 floats a row) and
  masks are `PackedByteArray`s on the sample grid, the forms brushes edit cheaply.
- **Untrusted input:** documents arrive from the host peer, so `parse()` validates like
  `PaletteLibrary`: caps before allocation (1..64 cells per axis, spacing 0.1..1.0 m, at
  most 641 samples per axis, per-entry byte caps and 64 MB in total, 200,000 rows per asset
  and 1,000,000 in all, ids up to 200 characters), NaN/Inf rejected, `height.bin` exactly
  the grid size, PNG sizes read from the IHDR header and matched to the grid before
  decoding, malformed rows and optional entries skipped with a warning (at most 50 kept),
  never raised. A document with no usable manifest or heights is `null`. Unknown asset ids
  are kept; they resolve against the palette at load.
- **ZIP bomb guard:** `ZIPReader` cannot report an entry's size, and `read_file()` sizes
  its buffer from the size the archive declares (measured: a 432-byte archive claiming
  400 MB allocated 400 MB). `read()` therefore parses the ZIP central directory itself
  (`ZipEntrySizes`, `utils/zip_entry_sizes.gd`), picking records the way minizip does and
  refusing Zip64, and reads only entries whose declared size passes the caps.
- **Atomic write:** `write()` refuses a document the reader would reject or trim, packs
  into `map.ttmap.tmp` in the same folder, then renames it over the target. On Windows
  `DirAccess.rename_absolute` replaces an existing file; if the rename fails (for example
  another handle holds the target open) the old file is untouched and the temp removed.

### Water model and flow bake

Authored water (phase 4) as data: rivers are control polylines with a half-width per point, a
speed and a depth class, ponds are areas painted on the sample grid, and every body is flat at
one `level_m` (`WaterBody`, `resources/water_body.gd`). `WaterGeometry`
(`utils/water/water_geometry.gd`) derives courses, areas and wet samples from the bodies, which
`TerraWaterBridge` writes from the terrain core's solved water (one body per run of equal
levels); `WaterFlowBaker` (`utils/water/water_flow_baker.gd`) bakes the one map-wide flow
map the water shader reads, in the frame `water.gdshader`'s `water_flow()` expects; `MapWaterIO`
writes the entries listed under "Map document (map.ttmap)" above. The fall-or-riffle rule
between reaches is a system of its own. See [docs/systems/water.md](systems/water.md) and
[docs/systems/waterfalls.md](systems/waterfalls.md).

### Authored water at runtime

Phase 4, P4-2: the document's water as a surface in play and in authoring, and water as ground
for tokens, the grid, the measure tool and the drag ruler, on authored and Blender maps.
`WaterMeshBuilder` (`utils/water/water_mesh_builder.gd`, pure) builds every body into one merged mesh;
`AuthoredWater` (`scenes/terrain/authored_water.gd`) owns it under the map root with a
`WaterZone` and a surface body per body and `refresh_map()` for the tools; `WaterSurface`
(`utils/water/water_surface.gd`) is water as ground (its own collision layer, the float rule, the
submerged test); `WaterGlbUtils` shares the one water material with a dressed map's Blender
planes. Waterfall curtains are the sibling `AuthoredWater-falls` mesh. See
[docs/systems/water.md](systems/water.md) (Runtime) and
[docs/systems/waterfalls.md](systems/waterfalls.md).

### Carving water

What a river or pond does to the ground, the plants and the rocks. The Water tool's presses are
`TerraEditor` gestures (`carve_river`, `paint_pond_begin`, `erase_water_begin`; `TerraWaterTools`,
`TerraWaterLive`), one history entry each; the terrain core's derive writes the bodies, the
pond mask and the heights. `AuthoringEditor.water` (`WaterEditor`,
`scenes/states/authoring/water_editor.gd`) lands that water (the wet dressing and owners on a
worker, then the surface, the ground's layers, the wet rocks and the regrowth). `WaterEdit`
(`utils/water/water_edit.gd`) holds the model snapshots and the pure document river planner (reaches,
confluences) that tests and probes build rivers with, `WaterCarve` (`utils/water/water_carve.gd`) the
river ground goals (cross-section, reach steps and riffles, the fall profile), and `WaterDressing` (`utils/water/water_dressing.gd`)
the wet dressing the ground shader draws and the scatter reads. See
[docs/systems/water.md](systems/water.md) (Authoring) and, for the fall carve,
[docs/systems/waterfalls.md](systems/waterfalls.md).

### Crossings

Phases 4b and 4d: four kinds of crossing over water, plank footbridges, stepping stones, stone
arches and fords, as document data (`Crossing`, `resources/crossing.gd`;
`MapDocument.crossings`, the `crossings.json` entry above), geometry built from it on every
peer (`CrossingGeometry`, `utils/crossing_geometry.gd`, which builds every kind with its
procgen recipe through `ProcgenCrossing`, `utils/procgen_crossing.gd`), walkable collision and the grid on the deck (`AuthoredCrossings`,
`scenes/terrain/authored_crossings.gd`, which rebuilds only the crossings whose fields, ground
or water changed, keyed by `CrossingCache`, `utils/crossing_cache.gd`), and an editor API
(`CrossingEditor`, `scenes/states/authoring/crossing_editor.gd`) whose `CrossingPlacement`
(`utils/crossing_placement.gd`) snaps a drawn line to the banks and refuses one near a
waterfall or a ford over deep water; crossings follow later sculpt and water edits, and the
Bridge tool (`BridgeBrush`) drives it all. See
[docs/systems/crossings.md](systems/crossings.md).

### Persistent fire

The document's `fire_mask` drawn on every peer (the fire cards F1 to F4b and the production port
of the reference fit's round 6). `FireField` (`scenes/terrain/fire_field.gd`), one per map with a
document under the map root, plans each 10 m block purely from the document: `FireFires`
(`scenes/terrain/fire_fires.gd`) stands a few big fires on a jittered 0.9 m lattice, each with a
per-fire integer seed from the map seed and its lattice point, and the field sums them into heat
and pool rasters in a fixed block order, so a peer that refreshed stroke by stroke and one that
rebuilt hold the same plans and bytes (`plan_digest`). A stroke's re-plan runs on a worker
(`FirePlanJob`). `FireLook` (`scenes/effects/fire_look.gd`) draws the flames from a book of
drawings baked offline by a small fire simulation and shipped as a resource (`FireBook`,
`assets/fire/fire_book.res`, Git LFS; `shaders/fire_flames.gdshader`), loaded on a thread with
the first fire and released with the last field. The ground's char and pools are a term in the
authored ground shader read from one GPU bake (`FireNoiseBake`, `fire_glow.gdshaderinc`);
`FireFieldSmoke` raises plumes from a second offline book (`FireSmokeBook`), `FireLights`
stands up to four short warm lights at dusk and night, and `FireSound` plays a recorded roar loop
on two positional players at the strongest fires in view (the world SubViewport is the game's
only 3D audio listener, `audio_listener_enable_3d` in `game_map.tscn`). See
[docs/systems/fire.md](systems/fire.md).

### The eye view (street level)

`EyeView` (`scenes/states/playing/eye_view.gd`) is the `CameraController`'s second view mode: a perspective
camera at a walker's eye height (1.6 m times the map scale) that takes over the same Camera3D and CameraHolder,
entered with V, F9 or a tilt past home through a 1.3 s dolly-zoom glide (`EyeGlide`, a frozen-frame veil at each
end) and left the same way. While it is the camera, `EyeSky` swaps the level's Environment to the painted street
sky (`shaders/street_sky.gdshader`, the per-biome `StreetSkyLook` table) with a depth fog scaled to the map and
restores every field on leaving; `EyeCanopy` and the `canopy_eye` / `eye_grass` globals thin the foliage near the
eye and lift crown shade; `EyeRim` plants hedgerows and copses past the map edge as an `AuthoredScatter` named
`EyeRim` under `LevelMap` (made on first entry, hidden in the orbit view); `SkirtBackdrop` holds the skirt's fade
14 m past the edge; `UIManager.set_street_hints` swaps the hint bar to the street row. Nothing is saved or
networked; authoring is orbit-only. See [docs/systems/eye_view.md](systems/eye_view.md).

### Authored terrain

`AuthoredTerrain` (`scenes/terrain/authored_terrain.gd`, Node3D, `create(doc)`) is the
ground of a map without `map.glb`, built from the document heights. It goes under (or is)
`LevelMap` and must be in `MapContainer` before `apply_level_environment` and
`notify_map_loaded`, since the reflection probe and camera bounds read chunk AABBs.

- **Chunks:** one `MeshInstance3D` per 10 m `ScatterChunker` cell (`TerrainChunk_c<x>_<z>`),
  vertices in world space. The sample grid is not aligned to the cells, so a chunk owns the
  samples from the first at or past its lower cell edge to the first at or past its upper
  edge; neighbors share that column bit for bit. Normals are smoothed differences (two
  samples each side, [1 2 1] across; `TerrainMeshBuilder.shade_normal`, card
  painter-ground-artifacts) on the whole grid, so shared vertices light identically and the
  Painted ground's slope contours do not zigzag on the 0.25 m triangles. The pure geometry is
  `TerrainMeshBuilder` (`utils/terrain/terrain_mesh_builder.gd`).
- **Collision:** `TerrainCollision` (card authcollide, 2026-11-08): square `HeightMapShape3D`
  tiles of 32 quads, one `StaticBody3D` each (layer 1 / mask 1, `input_ray_pickable = false`,
  like GLB map bodies), under a node scaled by the real sample step on X and Z so every sample
  lands on its document position. Tiles share border samples and the last on an axis ends on
  the edge, overlapping its neighbor; square because Jolt makes a heightfield only of a square
  shape. Jolt triangulates each quad on the same diagonal as the mesh.
- **Sculpting (phase 3, P3-3a; the Sculpt tool and tier profile P3-5):** edit `doc.heights`
  in place (a `HeightStroke`, see "Authoring Flow" Brushes), then `queue_heights(sample_rect)` and `process_heights(budget_usec)`
  each frame. Live, a chunk is updated in place: `TerrainMeshBuilder.chunk_vertex_mirror()`
  keeps a CPU copy of its vertex stream (positions, then octahedral normal and tangent
  pairs: the uncompressed Godot 4.7 layout, bit-identical to the engine's own encoding, a
  test compares them against `RenderingServer.mesh_get_surface`) and only the edited rows
  (the edit grown by one sample, whose normals read it) are rewritten and uploaded with
  `ArrayMesh.surface_update_vertex_region`; the mesh's `custom_aabb` is widened so culling
  sees the new heights and a chunk that stops being flat starts casting shadows. An
  in-place update cannot change the mesh's own AABB, which the bounds walks
  (`compute_map_bounds`, camera bounds) read, so `settle_heights()` (stroke end, undo,
  cancel) queues one rebuild of every edited chunk after the live work; the vertex copies
  stay valid through it. `height_range()` / `world_height_range()` give the ground's
  lowest and highest point from the chunks (never narrower than the truth mid-stroke).
  An edit touching the map edge refreshes the skirt's geometry (`refresh_skirt()`, same
  node and material, no duplicate per call; in place for the boundary samples touched,
  over a CPU copy of its vertex stream, `TerrainMeshBuilder.skirt_vertex_mirror`). The
  collision is not touched mid-stroke: each edit marks the tiles holding its samples
  (`mark_collision`) and the editor refills only those once the stroke ends
  (`flush_collision`, 0.3-0.95 ms at any map size where the whole grid took 6.9 ms at 320 ft);
  mid-stroke the brush finds the ground it is shaping with `TerrainMeshBuilder.raycast()`, a
  CPU walk of the same triangles (see "Authoring Flow"). P3-3a had rejected per-chunk shapes
  at about 0.45 ms per chunk; the 2026-11-08 tiles measured 0.05-0.07 ms each
  (`docs/history/performance_log.md` "Sculpting" and "Collision tiles").
- **Shadows:** a flat chunk (height span <= `FLAT_CHUNK_M`) casts no shadow
  (`chunk_shadow_casting()`); it could only shadow itself, and that self-shadowing darkened
  flat ground about 10 % in steps along the cascade splits (a horizontal line across a
  zoomed-out map). Sculpted chunks cast.
- **Ground skirt:** `TerrainSkirt`, a ring `skirt_width_m()` wide around the map
  (`TerrainMeshBuilder.build_skirt_arrays`: the chunks' boundary vertices stepped out over
  `SKIRT_RINGS` rings, world-XZ UVs; the height rolls back to the map floor over
  `SKIRT_FADE_M`, `skirt_height()`, smoothstep, so a raised or sunken edge settles instead of
  running out into the fog as a shelf; normals follow the fall-off; P3-4) with
  `shaders/authored_ground_skirt.gdshader`, which is the ground
  shader (`authored_ground.gdshaderinc`) with `GROUND_SKIRT`: base surface only, no rules,
  fading from the ground at the edge to the backdrop over `SKIRT_FADE_M` (24 m) with the
  distance stretched +-45 % by noise (`shaders/skirt_fade.gdshaderinc`). It continues the
  ground's exact texture across the edge. Since phase 6 (P6-1) it is opaque, so it is in the
  depth and screen textures and water running on past the edge reads it; the fade is done in
  color (lit ground times the fade plus the backdrop as emission times one minus it), the
  backdrop being what the camera shows (the environment's flat color, a panorama sky's
  color in the view direction, a procedural sky's gradient there; a per-pixel dither for any
  other sky material), fogged as Godot fogs the background, and the skirt writes Godot's fog
  times the fade itself so the edge fogs like the map. `SkirtBackdrop` (a child) keeps those
  uniforms in step with the environment every frame. Rivers that leave the map run on in it
  (`RiverExits`, `RiverExitMesh`, `SkirtExits`; `docs/systems/water.md` "Past the map
  edge"): a finer patch of the skirt around each exit is carved along the river's continued
  course and the water flows in it. Decoration only: no collision, no
  shadow, and `Constants.BOUNDS_EXEMPT_META` keeps it out of the pan bounds and
  `LevelEnvironmentManager.compute_map_bounds` (reflection probe, dressing extent). Present
  in play as well as authoring. Pixels past the fade (more than half the ring) are
  discarded before any texture work. Cost (2026-09-26, `docs/history/performance_log.md` "In-game authoring:
  pinned performance pass", the transparent skirt): nothing at the home view, 0.6-0.7 ms at
  max play zoom panned to the map edge, 0.9 ms at full authoring zoom-out (1.24 ms before the
  discard). The opaque skirt measured +0.3 to 0.45 ms over the transparent one at zoom 20 on
  the edge in the P6-0 probe (indicative, not pinned); a pinned pass is open.
- **Ground material:** `shaders/authored_ground.gdshader` (a two-line wrapper; the shader and
  its documentation are `authored_ground.gdshaderinc`, shared with the skirt), built by
  `GroundPalette.build_ground_material(surface, seed)` (`utils/terrain/ground_palette.gd`, with
  the other palette helpers: texture paths, base rule surfaces) from the palette surface (albedo, normal, ORM,
  height at `tile_m`); a missing surface warns and falls back to a flat earth color.
  Every surface map (the ground's, the arrays', the crossings', the swatches' and thumbnails')
  comes through `SurfaceStore` (`utils/library/surface_store.gd`): a baked PNG set (BC7 / BC5 / BC1
  / L8, raw cache under `user://library_cache`) for a content library's own surfaces (core's too,
  since step S10; only a plain test palette still has editor-imported textures)
  ([systems/library.md](systems/library.md) "Surfaces (S3)").
  Anti-tiling is a triangle-grid tile-and-blend (terrain-paint's mosaic idea done live:
  3 cells per pixel with hashed rotation and offset, sharpened height-weighted blend),
  plus height-map cavity shading and world-space value-noise brightness and dry/lush
  drifts. Normals are written from the planar UV frame, no mesh tangents. The tile frame is
  computed once per pixel so phase 3 splatting adds only per-surface fetches.
- **Cost (measured 2026-09-26):** a 200 ft map (64 chunks) builds in about 35 ms warm,
  80-100 ms on first load with the textures. The ground pass costs 1.31-1.38x a
  StandardMaterial3D ground with the same textures (+0.43-0.56 ms at the home view,
  1920x1080, in-run interleaved on an idle GPU; `docs/history/performance_log.md` "In-game authoring: pinned
  performance pass").
- **Ground layers:** managed by `GroundLayers` (`utils/terrain/ground_layers.gd`) and
  `GroundLayerBinding` (`scenes/terrain/ground_layer_binding.gd`); see
  [systems/authored_terrain.md](systems/authored_terrain.md). A slot
  is PAINTED (a `MapDocument.surface_ids` surface; its channel is the painted weight),
  GROUND (a painted biome's `ground_surface`; its channel is that biome's density, biomes
  sharing a surface share it, the base is the remainder) or RULE (a biome's
  `cliff_surface` / `scree_surface`, and on a map with water its `water_bed_surface` /
  `shore_surface` (P4-3, [systems/water.md](systems/water.md) Authoring), nothing else draws; empty channel, it only
  receives rule weight) or ACCENT (a ground accent's surface, below; empty channel too). Painted and ground stay in separate slots even for one surface, because the
  shader must tell "painted, overrides the rules" from "biome ground, dressed by the rules";
  a rule surface reuses any slot drawing it, or the base. Two RGBA8 weight maps on the sample
  grid (`layer_weights_a` slots 0-3, `_b` 4-7), filtered, so 0.25 m samples give smooth
  ramps; `layer_painted_mask` / `layer_ground_mask` say which slots are which. Weights,
  not slot ids, because an id cannot be filtered. Composition per pixel: painted weight
  first; biome ground and base share `1 - painted`; the automatic rules take their share of
  that. **Cliff faces (P3-6, the user's 2026-09-27 decision):** painted ground and built
  surfaces cover walkable ground only. Each such painted channel is multiplied by
  `1 - PAINT_CLIFF_YIELD * cliff` (the cliff rule's weight at the pixel, `PAINT_CLIFF_YIELD`
  1.0) and what it gives up goes to the automatic rock, so a road painted across a ledge
  stops at the edge and resumes on top (the lip rule keeps a tier's rounded shoulder ground,
  so the road runs right up to it). Scree applies to the unpainted ground only. Painted
  cliff-role surfaces never yield: painting Basalt restyles a face, or bares rock on flat ground. The formula is
  written once more on the CPU (`TerrainRules.compose_paint`, used by `ScatterGround`), and
  `test_terrain_rules.gd` checks the shader's lines and the constant. **Which rock:** each ground component (every GROUND slot and
  the base) carries a rule pair (`rule_cliff_layer` / `rule_scree_layer`, from `cliff_of`
  / `scree_of`): the cliff and scree of the most covered painted biome on that surface (the
  base: of the biomes on the base surface, else the palette's first biome on it,
  `GroundPalette.base_rule_surfaces`). The shader splits the cliff share over the ground
  components by their weights at the pixel, so a sample's rock is its own biome's rock and a
  border between biomes blends their rocks, with no extra texture. Limitation: two biomes
  on one ground surface share the dominant one's pair (never happens in the built-in
  palette, where each ground surface implies one cliff). **Allocation:** existing slots keep
  their index; new ones in priority order: painted (slot order), the base's rule surfaces,
  biome grounds by coverage, the other rule surfaces, then ground accents (below; an accent
  slot is free for any of the others at the next plan). Overflow past 8 is deterministic: a
  ground surface falls back to the nearest GROUND slot or the base by mean albedo, a cliff
  to the nearest cliff-role slot, a scree to the nearest ground-role slot or the base; one
  warning per surface. A painted surface never falls back: it re-plans the table from
  scratch, painted first (at most 8 are painted). Sampler arrays `layer_*[8]` (no default
  hints on arrays, so every entry is bound; solid 1x1 stand-ins for unused slots).
  The shader reads the biome weights through a noise domain warp (`biome_edge_warp_m`), adds
  finer noise to partial totals only (`biome_edge_noise`), multiplies density by
  `biome_weight_gain` so the ground reaches the sparse fringe of the scatter, and
  height-blends (`weight + (height - 0.5) * biome_height_contrast`, surfaces within
  `biome_blend_width` of the top score show), so an edge frays along texture detail
  instead of following the brush. Painted weights get a smaller warp (`PAINT_EDGE_WARP_M`
  0.3 m, a path keeps its line) and the same partial-paint edge noise, no gain. Surfaces
  with zero weight at a pixel are not sampled; one surface is drawn directly, several are
  height-blended in two passes (heights first for the top score, then full samples of the
  surfaces in the band), which keeps register pressure near the old 4-layer shader's.
  The dry/lush tints fade out on unsaturated albedo so snow is not stained.
- **Ground accents (2026-09-27, the user's fix for a temperate forest that read as one flat
  brown field):** broad, soft-edged patches of other ground surfaces (moss and grass in a
  forest's duff) cut out of each biome's ground, from the palette's per-biome
  `ground_accents` (surface, coverage, scale_m; `PaletteLibrary.ground_accents`, contract
  section 9). `GroundAccents` (`utils/terrain/ground_accents.gd`, pure) is the CPU twin of the mask
  and packs the uniforms; `GroundLayers` gives each ground component (a GROUND slot or the
  base) the accents of its dominant biome (the biome that picks its cliff and scree; the
  base: of the biome on the base surface, else the palette's first biome on it,
  `GroundAccents.base_accents`). **Precedence:** painted > automatic cliff and scree >
  accents > biome ground: in the shader an accent takes its share of the component's weight
  after the rules took theirs (`keep`), so paint and rock cover it. **Mask:** three octaves
  of smooth value noise on a lattice of `scale_m` meters, read from a 32 x 32 lattice
  texture (`accent_noise`, one bilinear fetch per octave at the smoothstepped position,
  tiling every 32 cells), domain rotated and offset per surface and map seed (so one surface
  lines up across two biomes; each map has its own patches), thresholded for the coverage
  through the noise's measured quantiles (`COVERAGE_THRESHOLDS`) with a soft ramp
  (`EDGE` 0.045) that the height blend then frays like any other edge. A component's accents
  are drawn in order, each taking its share of what the earlier ones left, with the
  thresholds set so each ends up with its own coverage (`drawn_coverages`).
  `test_ground_accents.gd` measures coverage and patch size on the CPU twin and checks the
  shader's constants. **Slots:** up to `ACCENTS_PER_COMPONENT` (3) per component (the first
  entries), reusing any slot or the base that already draws the surface, else a slot of their
  own after every painted, ground and rule surface; accents never hold a slot against those
  (a later plan frees accent slots first; their channel is empty, so no texel moves) and
  re-claim their old slot when it is still free, so their textures stay bound. When slots run
  out an accent is not drawn (no nearest-color fallback: a patch of the wrong surface is not
  an accent), dropped by entry index, then least coverage, then component (base first), one
  warning per surface. In the map's edge band (`accent_edge_m`, the starting cover's feather
  depth `NewMap.edge_feather_m`, bound by `GroundAccents.bind_edge`) the patches shrink away,
  so none sits on the rim; the skirt draws none (`GroundAccents.sync_skirt`), and continues
  the base or the painted surface covering the map's edge (`TerrainSkirt.edge_surface`,
  `skirt_ground_mask`; 2026-10-09). **Plants:** read accents only where a rule asks: a
  mass rule's clump `bare` keeps a biome's grass off the patches and a species'
  `avoid_bare` keeps that species off them (2026-10-22), both through
  `ScatterMass.bare_params`, the mask's CPU twin; otherwise a moss patch under a forest is
  still forest floor, so there is no `TerrainRules` / `ScatterGround` twin. **Cost:** see `docs/history/performance_log.md` "Ground accents".
- **Automatic dressing (P3-4):** always on, no toggle; the user's decisions are tier edges
  as rock cliffs and hand paint winning, except that ground and built paint yield to the
  rock on faces (P3-6, above). Formulas and defaults live once in
  `TerrainRules` (`utils/terrain/terrain_rules.gd`, pure) and are mirrored as shader constants
  (`tests/unit/test_terrain_rules.gd` fails when they drift): terrain-paint's mask tails
  (`clamp((v - start) / (end - start))`), edge noise, shaping ramp (0.2..0.8, EASE), and
  the shader's score blend as the height blend. Cliff: slope tail on the shading normal's
  y from 44 to 58 degrees (a tier face, shading normal about 63 degrees, is fully rock at
  any noise; a 40 degree slope never is; P3-7 raised it from 38..55, which put rock patches
  and a scree ring on a hill raised with the Raise brush, whose flanks run 35 to 47
  degrees, and left it a bare mound in a forest), edge noise +-0.35 added to the tail before the
  clamp (terrain-paint adds it after, which scatters rock patches on flat ground), and a
  convex-lip rule taking up to 60 % of the rock back on rounded shoulders, fading out on
  sheer faces (tail 1..2) so the face stays rock under a grassy lip. Scree: concave
  curvature tail (0.02..0.12 m) times steepness nearby (0.03..0.1), edge noise, a coarse
  breakup noise that moves the band's reach (+-0.8) and opens gaps, never under the cliff.
  Inputs, identical on CPU and GPU: the interpolated shading normal, the position (the edge
  noise is a 3D value noise, `TerrainRules.layered_noise`: 2D layers one 1.6 m feature apart
  in height, each lattice shifted, smoothstep-blended and rescaled so the spread holds
  between layers; a face of any slope and facing cuts it into patches as round as flat
  ground's, measured 1.01-1.09 against 1.6-130 for the height-sheared 2D domain it
  replaced, rockstretch 2026-11-08; at height 0 it is the old 2D noise bit for bit) and two
  **per-vertex fields in UV2**
  (`TerrainRules.sample_fields`): curvature `(h - mean_R(h)) * n.y` and steepness nearby
  (mean of the slope tail), box means of radius `CURVATURE_RADIUS_M` 1.5 m on the sample
  grid, edges replicated. AuthoredTerrain keeps them for the whole grid
  (`get_rule_fields()`); `queue_heights()` only marks them, and `settle_heights()` (stroke
  end, undo, cancel) recomputes them 1.5 m plus a step around everything edited, updates
  the vertex copies' attribute streams (UV then UV2, 16 bytes a vertex, checked against
  `RenderingServer.mesh_get_surface`) and queues the rebuild of every chunk they changed.
  Recomputing per dab cost 5-10 ms of every stroke frame; mid-stroke the cliff follows the
  live normals and scree and lip catch up at the settle, with the plants. Plants respect it:
  see "Scatter generator".
- **Steep faces (P3-4; slopesmear 2026-11-08):** a planar projection stretches a texture by
  1 / |n . axis| down the slope, so top-down, X-facing and Z-facing are each weighted by
  |n . axis|^8 (`TerrainRules.projection_weights` is the CPU twin), a share under 4 %
  dropped: the least stretched leads (at most 1.41 on a face turned to X or Z, 1.73 turned
  45 degrees between), most steep pixels sample one or two projections, and gentler than
  about 34 degrees (44 on a diagonal face) the weights are exactly top-down and the side code
  is branched over. Each plane has its own tangent frame (+u along the face, image up = map
  up, orthogonalized against the normal). Ground surfaces take the mosaic on their side
  planes too (cells in the plane's uv; without it a grass slope tiled plainly with its
  painted strokes all down the dip); cliff-role surfaces take none (it would rotate a
  cliff's level beds). The projections are height-blended (taller detail wins) instead of
  cross-faded, which double-exposed two rock patterns into a smear. Every surface present uses the
  projections; since P3-6 a painted ground or built surface yields to the rock on a face
  (above), so only painted rock (or the mid-slope band where the cliff rule is partial) draws
  a painted surface on the side planes. The edge noise that outlines the rock and scree
  patches takes no projection: it is a 3D noise (the rules above; rockstretch), isotropic on
  every face, where blending planar projections of it would still stretch it about 1.3 to
  1.45 down a 44 to 51 degree face (measured; a planar projection's limit there).
- **Ground lighting through light() (card gpuprepass 2026-11-08, look-pending):** with SSAO on,
  the depth pre-pass writes normals and roughness, and the driver keeps every fragment line that
  feeds NORMAL, NORMAL_MAP, ROUGHNESS, ALPHA or a discard (measured with a probe shader; ALBEDO,
  AO, BENT_NORMAL_MAP and fragment-to-light varyings stay out). So the ground leaves NORMAL as the
  interpolated normal, writes a ROUGHNESS that needs only the wet line, and passes the layer-blended
  normal and roughness to a `light()` that is the engine's Burley and Schlick-GGX (within 1 level);
  the layer blend no longer runs twice. The ambient and SSAO see the interpolated normal (mean
  0.1-0.5 levels). The ground and skirt materials carry `render_priority` 1
  (`AuthoredTerrain.GROUND_RENDER_PRIORITY`) so they sort after the foliage and the pre-pass
  shades only uncovered ground. `GROUND_PREPASS_FULL` (probe-only) restores the old path.
  Numbers: `docs/history/performance_log.md` "Ground pre-pass".
- **Steep faces, the ground look (steepzones 2026-11-08, look-pending):** the look's zones and
  painted light are baked top-down, so on a face a zone edge ran down the fall line as a stripe
  and the strokes smeared along it (stripe number S, strike over dip luminance gradient on the
  zone-only texel, 1.3 to 1.7 on 40 to 50 degree faces, 2 to 3.2 on a 70 degree cliff). A face
  now reads the look's fields in 3D (`shaders/ground_steep_zones.gdshaderinc`,
  `GroundSteepZones`): `GroundLookBake` also bakes, in one `SteepBake` SubViewport for every slot
  (`ground_steep_bake.gdshader`), each slot's fields before their thresholds (the three zone
  shapes and the light's field, and the zones' ragged-edge octave in a second row) in three
  height layers, each the same fields at a far XZ shift, at 5 texels/m, RGBA8. A fragment blends
  the layers along its height with each field's own layer length, its own scale (`zones.scale_m`
  per zone, `light.scale_m`, `zones.rag_m`), so it varies as fast up a face as across it, with
  half a layer of phase so no field is flat in height at height 0 (without it the savanna valley
  walls read S 1.3 to 3.6), then thresholds and lights them like the bake: no strokes, no edge
  variation, no light streaks or ripples on faces. Three layers, not two: two would mirror the
  pattern at every layer plane. The weight `1 - smoothstep(0.71, 0.87, n.y)` (exactly 0 under
  29.5 degrees, 1 over 44.8) mixes it into the top-down texel, so flat ground takes the old path
  (the flat frame diff is at most 1 level). Measured S: valley walls 0.89 to 1.15, the 50 degree
  mesa 0.84 to 1.09, a 70 degree cliff 0.81 and 1.20; opaque pass +0.06 ms home, +0.08 a valley
  wall view, +0.13 a face-filling mesa view. Memory: per slot 3 x 2 cells of the bake rect at
  5 texels/m, 3.7 MB on a 100 ft map, 7.1 MB on 200 ft, at most 25.2 MB (cells capped at 1024 px;
  100.7 MB for four slots); the look bake beside it is RGBA8 too (measured), 16.8 MB a slot at its
  2048 px cap. The grass's CPU twin (`GroundZones`, read by `ScatterMass` to keep mass swathes by
  zone) and the grass tufts (the top-down bake) stay top-down: on a face over 30 degrees a grass
  mass may sit on a zone color the ground no longer shows there.
- **Two-scale edge (T7):** that frayed edge is decimeters wide and alone read like a decal
  beside a Blender map's layers, which fade over meters. A second, broad scale:
  `GroundBroadTint.broad_image()` box-filters the tint mirror by `BROAD_FACTOR` (14
  samples, 3.5 m per texel at 0.25 m; natively, via `Image.resize` trilinear), bound as
  `layer_broad_a` / `_b` and read with a cubic B-spline for GROUND slots and, since P3-6,
  painted built slots at a lower strength (`layer_trample_mask`, `paint_broad_strength`
  0.35: a faint trodden fringe that seats a path in the grass; other painted surfaces get no
  halo), so each painted biome's mean
  color (last
  albedo mip) recolors the ground around it in a gradient about 7 m wide
  (`biome_broad_strength` 0.8, full at broad weight `biome_broad_full` 0.4), fading out where
  the fine edge already shows the layer. The recolor is luminance-based (layer mean x the
  pixel's luminance over the base mean): a per-channel ratio turned green grass pink at the
  edge of a brown layer. `update_ground_region()` refreshes the broad textures from the whole
  mirror (`ImageTexture.update`) after each blit; 25 us measured on a 200 ft map. A forest
  painted on grass now reads as woodland floor fading into lawn; the duff patches under the
  undergrowth keep their crisp fine edge inside that halo. GPU cost (2026-09-26, idle GPU,
  in-run with and without the call): 0.04-0.11 ms on four painted layers, 0.19 ms on a
  synthetic every-meter checker of four layers; 4 bilinear fetches of a small texture per
  pixel with any layer bound, plus one lowest-mip fetch per layer present. (History: since
  ground layers G4 the broad scale is one premultiplied tint map with no slot limit,
  `GroundBroadTint`; its model is in `docs/systems/authored_terrain.md`, "Broad edge".)
- **Ground layer updates:** a brush edits the masks or painted weights, then calls
  `update_ground_region(sample_rect)` (was `update_biome_region`); that recomputes those
  texels of both planes into CPU mirrors (`get_ground_weights(plane)`) and blits just that
  rectangle into the `DrawableTexture2D`s the material samples
  (`shaders/texel_copy_blit.gdshader`: nearest, blending disabled; the
  default blit mixes by source alpha, which corrupts the fourth weight). Godot 4.7 has no
  sub-rectangle upload for an ImageTexture (`ImageTexture.update`,
  `texture_2d_update` and `RenderingDevice.texture_update` are whole-texture);
  `DrawableTexture2D.blit_rect` is the partial path. A biome appended to `biome_ids` or a
  surface to `surface_ids` gets its slot on the next update by setting uniforms (a
  painted-surface re-plan rewrites every texel); the material is never rebuilt.
- **P3-4 cost:** see `docs/history/performance_log.md` "Ground shader: 8 layers, rules, steep faces".
- **Texture bindings and the Mobile renderer (macOS: `rendering_method.macos="mobile"`):**
  the ground material binds 41 textures in the fragment stage (4 base maps, 2 weight maps,
  2 broad maps, 8 slots x 4 maps as sampler arrays, the accent noise lattice), plus Godot's scene textures (shadow
  atlases, decal atlas, reflection atlas, radiance, lightmap array, screen and depth
  buffers, roughly 15-25). Verified: the shader compiles and draws under
  `--rendering-method mobile` (Vulkan). Inferred, not verified on
  a Mac: Metal allows 128 texture argument-table entries per stage on Mac GPU families
  (Apple Silicon also runs Godot's Metal driver through argument buffers, with far higher
  limits); the 31-entry limit the survey worried about is the old iOS A7-A10 one, so about
  60 fits and the Texture2DArray-per-map-type fallback was not needed. If a Mac ever
  reports "too many textures", that fallback (all palette surfaces are 1024^2) replaces the
  32 slot textures with 4 arrays at 8 x 1024^2 each per map type.
- **Biome ground cost (measured 2026-09-26, GPU held at 99% by another application, so
  ratios only):** 3 m dab update 0.05 ms median (15 x 14 samples, CPU + blit submit);
  whole-map update 4 ms; the first dab of a biome with a new surface 21-25 ms (texture
  loads and binding; T6 should warm the surface when a biome tile is picked); painted
  200 ft map build 41-44 ms. Ground viewport GPU time at the game camera against no
  painted biome, in-run interleaved: one forest disc 1.07x, whole view one layer 1.18x,
  four layer discs 1.11x, a synthetic worst case with every sample a different biome at
  half density (every pixel blends the base and several layers) 2.04x.

### Scatter generator

`ScatterGenerator` (`utils/scatter/scatter_generator.gd`, pure statics) turns a palette biome
(`PaletteLibrary.species()`, rules per `ASSET_PIPELINE.md` section 9) and a painted density
field into document rows: `generate(biome_id, species, density_at, height_at, normal_at,
map_seed, cells, bounds)` returns palette asset id -> flat rows for the instances whose
origin lies in the given 10 m chunk cells and inside the map. The fields are Callables so
tests pass analytic ones; `document_fields(doc, biome_id)` builds them from a `MapDocument`
(bilinear density for that biome's slot; heights and normals on the terrain's own
triangles, see below) and `generate_for_document()` wires both together.

- **Ground coupling (P3-4):** `document_fields(doc, biome, window, built_surfaces)`
  multiplies density by what the ground shader draws there (`ScatterGround`,
  `utils/scatter/scatter_ground.gd`, through `TerrainRules`, the shader's CPU twin): the open share
  is 1 minus the automatic rock (from `TerrainRules.compose_paint`: painted ground and built
  surfaces yield to the rock on a face, painted cliff-role rock holds) minus a steep
  response to paving, `smoothstep(0.05, 0.4, built share + painted rock)`
  (`ScatterGround.PAVED_CLEAR_*`: the shader height-blends a quick pass's 0.75 road as road,
  and a linear response left tall grass standing in it and on its shoulders), so a road
  clears its plants on flat ground, its faintest fringe keeps some, and nothing grows on a
  face even where a path was painted across it; times (1 - 0.5 scree
  share) on scree; rock species (rule kind `rock`) read `rock_density_at` instead, times
  (1 + 0.8 scree share), capped at full, so boulders gather at cliff feet. Painted ground
  surfaces (grass, moss) change no plants. Water (P4-3): the wet dressing thins by role on
  top (nothing in the water but reeds, bank species gathering on the shore; "Carving
  water"). The rule fields are decoded for the window's
  samples on the worker (`ScatterRegen` passes the palette's built and cliff surfaces and
  the snapshot carries the painted weights); a height edit regenerates 1.5 m plus 2 m
  further out.
- **Terraces and paths stay legible (P3-7):** every species has a ground role
  (`ScatterGround.role_of`: rock, tree for size class large, shrub for medium, tall cover,
  ground cover;
  `ScatterPlan` entry `ground_role`) and the generator reads
  `document_fields().species_density_at(p, role)` (its optional `species_density_at`
  argument; `density_at` and `rock_density_at` are its cover and rock roles). Trees keep
  back from tier faces and lips and shrubs a little: the face proximity (the steepness
  nearby box-averaged again over `FACE_NEAR_RADIUS_M` 2 m, `ScatterGround.face_proximity`,
  about 0.14 at a straight face, 0.08 two meters out, 0 by 3.7 m) clears trees over
  `smoothstep(0.02, 0.08)` and shrubs over `smoothstep(0.08, 0.13)`, so the rock step and the
  edge of each top show from the game camera instead of an unbroken canopy (a trunk a meter
  from a lip spread its crown over the whole face). Ground cover still grows to the rock.
  Paths read under tall cover: ground cover other than a flower whose tallest asset is at
  least `TALL_COVER_M` (0.75 m; `PaletteLibrary.species()` adds each rule's `height_m` from
  the manifest's `dimensions_m`), or a grass clump (kind `grass`, size class `ground`) at
  least `GRASS_TALL_COVER_M` (0.34 m), is tall cover, and it and shrubs thin beside built
  paint (the built weight box-averaged over `FRINGE_RADIUS_M` 1.5 m, cleared over
  `smoothstep(0.02, 0.2)`: about a meter clear, thinning out by 1.5 m), so grass rooted on a
  path's shoulder no longer lies over a narrow path from the game camera; sprigs, low grass,
  flowers and trees stay. Grass has its own line since the grass rework (treecube 20d9451)
  halved its height and left the flowers' alone (user, 2026-10-14): the meadow's clumps, tall
  grass and gold drift, the temperate forest's tall grass, the wetland's sedge and reeds, and
  every savanna and badlands grass are tall cover; the sprigs, the alpine turf and the
  woodland and wetland grass (0.23 to 0.33 m) are not. Flowers (kind `flower`) are never tall
  cover, however tall (flowered verges, user 2026-10-14: the meadow's daisy, poppy and
  lavender, 0.75 to 0.82 m, stand right up to a road's edge while its grass thins), so on a
  river bank every flower thins by half (`FLOWER_SHORE_THIN`) rather than the tallest
  clearing as tall cover does. Over the same fringe smoothstep flowers gather: their density
  times 1 + `FLOWER_VERGE_GATHER` (5), the excess over 1 kept up to `FLOWER_VERGE_FILL`
  (0.15; `ScatterGround.species_density`), and since every palette flower is clumped the
  excess lets it grow between its beds (`ScatterGenerator._evaluate`, the bank species' rule),
  so a road gets a loose, broken band of the biome's own flowers where its grass thinned. The
  gather is strong because a new map's cover is light (0.14 at the center) and ground cover
  answers it late (d^1.6): times 1.3 added one poppy, times 9 with a fill of 0.3 made the
  meadow's verge a planted border (`path_shoulder_look`, 2026-10-14). A built-paint stroke
  regenerates 1.5 m further out for both.
- **Footing (P3-7):** a row stands at the ground height under its one origin, so a tree or a
  boulder whose origin lay on a tier's rim hung over the drop. `GroundSnap.footing_radius(rule)`
  gives a base radius (trees 8 % of the widest asset, 0.3..0.6 m; shrubs 15 %, up to 0.5 m;
  rocks and deadwood at least 0.5 m wide 30 %, up to 0.9 m; ground cover and small plants 0,
  they follow the slope; `ScatterPlan` entry `footing_m`, from the rule's `width_m`, which
  `PaletteLibrary.species()` adds). `GroundSnap.footing_sag()` samples the origin and four
  diameters: the convex sag `h(p) - (h(p + r d) + h(p - r d)) / 2` and a one-sided drop beyond
  a 50 degree fall; the generator rejects a candidate whose sag passes `FOOTING_SAG_M` (0.06 m),
  so nothing grows on a rim, while an even hill flank (sag 0) keeps its trees. Props bed at the
  lowest ground under their footprint (`GroundSnap.lowest_under`): `AuthoringEditor.place_prop`
  sinks the press point by `footing_drop()`, `GroundSnap.rebed_props` uses the footprint's
  lowest ground (scaled by the prop's scale) after a sculpt stroke, and the Place cursor turns
  red where the drop passes 0.25 m.
- **Triangle-matched ground (P3-3a):** `triangle_height()` interpolates over the triangle of
  the quad a point is in, each quad split on the same diagonal as the chunk meshes and
  Jolt's `HeightMapShape3D`, (a, a+1, a+cols) and (a+1, a+cols+1, a+cols), so a generated
  instance stands exactly on the ground that is drawn and collided with; bilinear was off
  by up to |h00 + h11 - h10 - h01| / 4 (0.38 m on a tier step). `triangle_normal()` mixes
  that triangle's vertex normals (the one-sample central differences of
  `ScatterGenerator.vertex_normal`; the mesh itself is lit with the smoother
  `TerrainMeshBuilder.shade_normal`)
  barycentrically: the shading normal, smooth across triangles, so slope rules and
  normal-aligned species do not flicker facet by facet. On flat and planar ground both
  equal the old bilinear values. `ScatterPlan`
(`utils/scatter/scatter_plan.gd`) is the pure planning half: `build()` decides per species which
candidate field it draws from and how dense that field must be (packing curve, keep
models, clearance); the generator only evaluates candidates.

- **Region independence:** every species (random species share one field per size class)
  draws from a global candidate field, four hashed candidates per bucket keyed by map
  seed, biome, field and bucket, and each candidate's fate is a pure, memoized function
  of that field. A chunk comes out byte-identical alone, with neighbors or in the whole
  map, which is what lets a brush regenerate only touched chunks. Relation-driven species
  (stones near boulders) can change up to a relation's reach beyond a repainted chunk.
- **Spacing:** Matern III (a candidate survives unless a surviving higher-priority one is
  within spacing), resolved by a memoized explicit-stack recursion. It packs toward the
  random sequential packing limit, so boreal's 0.032 trees per m2 at 4.5 m land at about
  0.93x where Matern II saturates at half that. Candidate intensity inverts a measured
  packing curve (`ScatterPlan.PACKING_TIMES`), capped at `MAX_PACKING_TIME`; the plan
  reports any target past the cap as `reachable < 1`.
- **Thinning after spacing:** painted density, the pattern noise (Geoscatter's
  `dist_influence` with revert, feature size derived from its noise settings), slope with
  a 10 degree falloff (the palette's `slope_max_deg` plus `ScatterPlan.SLOPE_ALLOWANCE_DEG`,
  10: the limits are Geoscatter's for Blender terrains without a rock rule, and in game the
  automatic rock already clears steep ground; unrelaxed they stripped the trees off a
  raised hill), clump membership, near/avoid relations and clearance around larger
  classes multiply into one keep probability tested against a hashed uniform. Painted
  density enters through a per-size-class response (`ScatterPlan.DENSITY_RESPONSE`): trees
  and shrubs lead (`1 - (1 - d)^lead`, 3 for large, 2.5 for medium), ground cover lags
  (`d^1.6`), small species follow the paint. Every class is exactly 1 at full paint, so
  the calibration targets hold; a quick brush pass (which leaves 0.3 to 0.8 across its
  width) stands most of a woodland's trees and shrubs over an open floor instead of a
  ground-cover carpet with a tree in it, and Thin takes the understory before the trees.
  The response holds even for a saturated packing, and spacing always holds.
  Intensities are raised by the modeled keep so delivered density lands on the palette
  target; `tests/unit/test_scatter_generator_calibration.gd` prints the per-species table.
- **Additive clumps (T7):** a clumped child keeps `min(1, summed membership /
  CLUMP_SATURATION)` (3), so overlapping clumps add density as Geoscatter's per-parent
  children do (mass species keep the union). The
  union of clump discs it replaced kept everything any clump covered; dense ground cover
  (alpine daisies: 0.35 parents per m2 of 1.2 m clumps, about 2.5 overlaps on average)
  covered about 97 % of the ground and read as an even speckle, where summed overlaps read
  as drifts. The keep model is the Poisson mean of the capped overlap count, raised by up to
  12 % (`ADDITIVE_REGULARITY_GAIN`) because spaced parents overlap more evenly than Poisson
  ones; ground cover then delivers 0.98 to 1.06x its targets. Cost: about +20 % over all
  eight whole-map generations (7.6 s -> 9.1 s summed, same session), one dense chunk
  39 -> 43 ms.
- **Cost (measured 2026-09-26, headless GDScript):** a whole 200 ft map takes 0.3 to 1.3 s
  depending on the biome, one 10 m chunk of the densest biome about 35 ms. Ground cover
  dominates (about 15 us per candidate). Additive clumps add about 20 % (above).
- **Relation halo:** `species_reach(plan)` gives, per species, how far painted density can
  reach into its instances (relations, clump parents' relations and clearance, chained);
  `generate_species_cells()` takes a cell list per species so a brush regenerates every
  species where it painted and only the relation-driven ones around it.
- **Native path (card native-scatter, 2026-10-20):** `ScatterRegen.run` gives each biome of a
  job to `ScatterNative` (`utils/scatter/scatter_native.gd`) first. Where the C++ GDExtension in
  `native/` is built, the whole biome runs there in one call (the plan, the window's grids, the
  noise settings and the cells packed once; no Callables cross) with rows and anchors bit-equal
  to this generator's, about fifty times faster; where it is not, or `force_gdscript` is set, it
  runs here. This GDScript stays the reference the native rows are tested against. Map, rules
  and building: [systems/scatter.md](systems/scatter.md) "Native path"; numbers:
  [docs/history/performance_log.md](history/performance_log.md) "Native scatter generator".

### Authored scatter

`AuthoredScatter` (`utils/authored_scatter.gd`, Node3D) builds and owns the palette scatter
of an authored map: a direct child of `LevelMap` with an identity transform, so
`store_wind_materials`, `FoliageDensityController` and the other LevelMap walks find it.
Play-time loading calls `build_all(doc.scatter)`; authoring calls `set_cells()` through the
brush scheduler, so both build identical nodes.

- **Species:** each palette asset id is resolved once per instance (`PaletteLibrary.resolve`,
  `WindFoliage.apply_material` with the level's foliage overrides) and kept; rebuilds never
  create materials. A species first painted mid-session emits `species_added(materials)`;
  the owner passes them to `GameMap.adopt_foliage_materials()` (the current Antialiasing shader
  variant, the order load uses) and
  `LevelEnvironmentManager.add_wind_materials()` (cached for re-tuning and tuned to the
  overrides applied last). `prepare_biome()` starts threaded loads of a biome's asset
  scenes; species then resolve one per frame, and a finished brush job waits for its
  species instead of loading them on the main thread. Authoring calls it for every palette biome
  as a map opens and holds the loading screen until the first species
  resolves, because the first palette mesh load compiles the GPU pipelines all palette
  species share; each resolved species is also drawn once, invisibly, for two frames
  (`PipelineWarmer`, `utils/pipeline_warmer.gd`, a child made on first use and never in a
  headless run: `<stem>_PipelineWarm` nodes without the foliage meta, so the density budget
  ignores them) so its draw-time pipelines compile then, not in the
  frame a stroke's cells first appear. `warm_pipelines = false` turns that off for
  measurement. See `docs/history/performance_log.md` "First-use pipeline compilation in authoring".
- **Cells:** one `MultiMeshInstance3D` per (asset id, 10 m cell) named
  `<asset id made node-safe>_MultiMesh_c<x>_<z>`, always suffixed, built by
  `ScatterGlbUtils.build_chunk` (same meta, shadow and cull settings as GLB scatter).
  Instances are ordered by a hash of each instance seeded by that name
  (`ScatterRows.instance_order`), so the density budget's visible prefix keeps the same
  instances when a rebuild adds or removes others. `set_cells(rows_by_cell)` replaces
  exactly the given cells (asset id -> flat rows) and leaves every other node and MultiMesh
  untouched.
- **Identity:** a row is identified by the bits of its X, Z and scale
  (`ScatterRows.row_keys`, forwarded as `AuthoredScatter.row_keys`), never its Y or
  rotation (P3-3a): a height edit moves an instance's Y and tilts a normal-aligned one
  without making it another instance, so the regeneration after a sculpt stroke keeps every
  plant still wanted in place (measured: a 7 m hill regenerated 10 removals and 0
  regrowths, the removals being plants the slope rule now thins). A generated instance's
  X and Z come from its hashed candidate and a prop is its own position, so nothing else
  needed Y in the key. The pure row helpers (`row_keys`, `instance_order`,
  `transforms_from_rows`, `row_transform`) live in `ScatterRows` (`utils/scatter/scatter_rows.gd`).
- **Moving rows in place:** `move_rows(cell, asset_id, rows, moved)` takes the cell's rows
  of one asset with only Y and rotation changed (same rows, same order) and rewrites just
  the moved instances' transforms (`set_instance_transform` through the settled node's
  cached instance order; a growing node is rebuilt, it is small). No regrowth, no shrink, no
  density-budget work; false when the rows do not match, so the caller can fall back to
  `set_cells(..., false)`. Sculpting snaps plants and props with it every frame.
- **Ground thinning:** every node a rebuild builds gets its visible count at `finish_cells()`
  (`FoliageDensityController.visible_count`: all of it, except a ground-cover node at the
  current zoom's fraction); `GroundThinner` re-sizes the ground nodes (group
  `ground_cover_chunk`) when the camera's zoom moves the fraction a step. The triangle budget
  (`FoliageBudget.plan`, the Settings slider) was retired on 2026-11-09.
- **Grow-in:** rows already in a cell stay in its node; new rows go to a temporary
  `..._grow<n>` node that grows in over `GROW_SECONDS` (0.35 s, cubic ease-out) and is
  merged back when its tween ends, carrying its visible count so the budget totals do not
  move. Wind species grow through the `grow` instance uniform that every wind shader
  variant (AA, no-AA, the three debug ones) multiplies `VERTEX` by; other species (rocks)
  rise out of the ground by moving the temporary node. Instances an animated rebuild removes
  shrink away the same two ways on a self-freeing `..._shrink<n>` node (`ScatterShrink`,
  0.3 s); an unanimated rebuild (a prop turned or scaled in place) replaces them at once.
- **Brushes:** `attach_document(doc)`, then `request_region(rect)` with the rectangle of
  changed mask samples. `ScatterRegen` (`utils/scatter/scatter_regen.gd`) marks per cell and biome
  the species to regenerate (the rectangle grown by each species' reach plus one sample
  step), coalesces queued cells, and hands out one-cell jobs of plain data; `run()` executes
  them on `WorkerThreadPool` (at most 4 at once, never more than half the cores) against a
  snapshot of the document, decoding only the mask window the job can read. The snapshot
  duplicates the masks, heights and biome list (one copy per dispatch, about 0.1 ms):
  GDScript packed arrays are shared by reference, not copy-on-write, so without it a worker
  read masks the brush was writing. Each job also carries the footprints of the rock props
  reaching into its window (`blocker_source`, `RockKeep.blockers`), inside which no rock,
  tree or shrub row is generated ("Rocks survive terrain changes" under Authoring Flow).
  The footprints are read when the cell is requested (`ScatterRegen.blocker_reader`), never
  when its job is dispatched: placing a prop requests no regeneration, so a read at dispatch
  made the rows depend on how many worker slots had freed up by then, and a live crater's peer,
  which gets the rim boulders a few frames after its request, grew different plants from the
  host under load (live-crater-scatter, 2026-11-22). Latest wins per cell: every request bumps the cells' generations and a finished job is
  applied only where nobody has requested since; a dropped job's species stay dirty for the
  next one. A stroke's live requests also get lead jobs (the non-ground species only, whose
  rows equal the full job's) shown provisionally while the brush is down; the full job still
  decides the final rows (`docs/systems/scatter.md`). Where jobs run natively a lead job is
  whole (every dirty species, ground cover included, and so the cell's full job, only
  protected; card native-cover). Finished jobs land through `ScatterApply`
  (`utils/scatter/scatter_apply.gd`): a cell lands only its newest waiting result, nearest the brush
  first, within a per-frame rebuild budget (2 ms, at least one a frame), and provisional
  landings that change nothing are skipped; a rebuild leaves unchanged assets alone and merges
  an asset's finished grow-ins together. `rows_by_asset()` returns the current rows for saving.

### Level Flow

1. **Level Editor** creates/edits `LevelData` (with undo/redo and autosave)
2. **LevelManager** saves/loads level files (sync or async)
3. **LevelPlayController** receives level data and:
   - Loads map via `GlbUtils.load_map_async()` (unified pipeline for `res://` and `user://` paths)
   - **Extracts and strips** embedded `WorldEnvironment` nodes from the map (preserves settings as map defaults)
   - Adds map to `GameMap.map_container` (dedicated Node3D inside SubViewport)
   - **Applies environment** via layered config: PROPERTY_DEFAULTS → map defaults → preset → overrides
   - **Sets up weather** via `GameMap.setup_weather()` and applies persisted `weather_overrides`
   - Preloads token models via `AssetManager.preload_models()`
   - Spawns tokens progressively (yields to keep UI responsive)
   - Emits progress signals for loading overlay
   - Manages active gameplay
4. **In-game editing** — `LevelEditPanel` (drawer on right edge) allows real-time adjustments to map scale, lighting, environment, post-processing, and weather. `GameplayMenuController` routes changes to `LevelPlayController` for immediate application. Cancel reverts all changes; save persists to disk. The drawer snapshots and restores a `LevelVisualState` (`resources/level_visual_state.gd`), a transient bundle of every live-editable visual field; `LevelPlayController.apply_visual_state()` is the single live apply path used by Cancel, Save, and the client receive path alike. See "GameplayMenuController" below.
5. **Root** transitions state based on level events

### Scale & Measurement

The project follows the **glTF standard: 1 world unit = 1 meter**. All imported GLB models (maps and tokens) are authored in meters and used at their native scale. There is no `map_scale`-based unit conversion at runtime.

`LevelData` provides three properties in the **Scale** export group that bridge world meters to game-specific display units:

- `grid_cell_size` (float) — World meters per grid square. Default `1.524` (= 5 ft). This is the fundamental adapter between metric world space and the game's logical grid.
- `display_unit` (String) — Label shown to players (e.g. `"ft"`, `"m"`, `"sq"`).
- `display_unit_per_cell` (float) — How many display units fit in one grid cell. Default `5.0` (5 ft per cell).

`ScaleUtils` (`utils/scale_utils.gd`) is a static utility class that performs all conversions:

```gdscript
# Convert world distance (meters) to display units
ScaleUtils.world_to_display(distance_m, grid_cell_size, display_unit_per_cell) -> float

# Format a world distance as a human-readable string (e.g. "25 ft")
ScaleUtils.format_distance(distance_m, level_data) -> String

# Format with elevation delta when height difference is significant
ScaleUtils.format_distance_with_elevation(dist_2d, dist_3d, elev_delta, level_data) -> String
```

GMs configure scale in the `LevelEditPanel` via a preset dropdown and a `grid_cell_size` slider. Changes propagate through `GameplayMenuController` to `LevelPlayController`, which updates `LevelData` and reconfigures the `MeasureTool`, `GridOverlay`, and `DragRuler`.

### Grid Overlay

`GridOverlay` (`scenes/states/playing/grid_overlay.gd`) renders a procedural grid onto all visible 3D geometry using a depth-buffer projection shader. It is a `MeshInstance3D` with a full-screen `QuadMesh` parented to `Camera3D` inside the SubViewport.

**Rendering — Shader Pipeline:**

The grid shader (`shaders/grid_overlay.gdshader`) follows a multi-stage pipeline:

1. **Depth reconstruction** — reads `hint_depth_texture` (reversed-Z) to reconstruct the world-space position of each visible pixel. A full-screen quad (2×2 `QuadMesh`, `flip_faces = true`) is forced to fill the screen via `POSITION = vec4(VERTEX.xy, 1.0, 1.0)` in the vertex shader.
2. **Edge rejection** — discards sky/void pixels (`raw_depth < 0.0001`) and geometry silhouette edges. Samples all 4 depth neighbors with a 2-texel kernel; discards if any neighbor is void. Also rejects pixels with large linear depth discontinuities between neighbors (`depth_threshold = max(0.1 * linear_c, 0.2)`).
3. **Height filter** — keeps only pixels near the ground, so the grid does not project onto board tokens (which extend above the floor) and ceilings. With a ground field (`GroundHeightField`: authored terrain, or a Blender map's ground sampled from its collision) a pixel is kept within 0.2 m of the ground under it (see "Ground field" below). Without one (a Blender map with no layer-1 collision, or whose ground is at Y = 0 already) the fixed band `[grid_y_level ± grid_y_tolerance]` is used: floor Y 0.0 (glTF convention), tolerance `max(cell_size * 0.4, 0.5)`.
4. **Normal filter** — reconstructs surface normals via cross product of depth-buffer neighbors. Discards steep/vertical surfaces where `abs(dot(normal, UP)) < normal_threshold` (default 0.7). Only mostly-horizontal playable surfaces show the grid. With a ground field (P3-7) the slope test reads the field's smooth normal instead (`ground_normal_at`: the vertex normals of the ground's triangle, interpolated, as the terrain is lit and its rock rule reads them) and fades the grid out over `ground_slope_fade` (0.12 of n.y) below the threshold; the facet normal then only rejects near-vertical surfaces standing within the height band (token sides, walls, trunks; `ground_facet_threshold` 0.3). The facet normal flickered triangle by triangle across the threshold on a tier lip, and a hard cut on the interpolated normal traced a fine comb, so the grid's edge sawed along every diagonal or curved tier.
5. **Grid math** — computes grid UVs from world XZ coordinates, applies `fwidth()` anti-aliasing with configurable `line_thickness`.
6. **Distance fade** — `smoothstep` fade based on XZ distance from `grid_center`: the camera look-at point projected onto the `grid_y_level` plane, and with a ground field then onto the ground (`GridOverlay.look_center`, a few fixed-point steps down the view ray).
7. **Three-layer compositing** (bottom to top):
   - **Cell tint** — every cell gets a semi-transparent fill using `cell_tint_color` (theme `color_surface1` at 65% opacity). An inset mask (`cell_tint_inset`, default 10%) fades the tint near cell edges, creating visible gaps between adjacent cells without explicit grid lines.
   - **Drag highlight** — during token drags, the hovered cell and start cell are filled with a brighter color (`cell_fill_color` / `cell_start_fill_color`) with an edge glow effect. Replaces the tint layer on highlighted cells.
   - **Grid lines** — optional white lines on top (`line_color`). Currently set to 0% opacity (lines hidden) since the cell tint inset provides sufficient cell delineation.
8. **Opacity multiplier** — a global `opacity` uniform (0.0–1.0) is applied to `ALPHA`, enabling animated fade in/out from GDScript.

The overlay lives inside the SubViewport, so it naturally receives the lo-fi post-processing effect.

**Animated Visibility:**

`show_grid()` and `hide_grid()` tween the shader's `opacity` uniform over 0.2 seconds. A `_showing` boolean tracks intended state so rapid toggles interrupt cleanly. `hide_grid_immediate()` skips animation for level clear/reset.

**Visibility State Machine:**

Grid visibility combines three sources:

- **Explicit toggle** (G key) — local per-client, persists until toggled or level changes.
- **Auto-show** — temporarily visible while the MeasureTool is active (`grid_show_on_measure`) or a token is being dragged (`grid_show_on_drag`). Reverts when the context ends.
- **LevelData default** (`grid_visible`) — initial state when a level loads.

Logic: `visible = explicit_toggle OR (show_on_measure AND measuring) OR (show_on_drag AND dragging)`

**Floor Level & Token Exclusion:**

The fixed band (`grid_y_level` / `grid_y_tolerance`) prevents the grid from projecting onto token bodies on a map without a ground field. `GameMap.configure_grid()` sets floor Y to 0.0 (GLB maps are authored with floors at the origin). The AABB bottom of the map is NOT used because it includes mesh undersides/foundations which are well below the actual walkable floor. Tolerance is computed as `max(cell_size * 0.4, 0.5)`, covering slight elevation changes (rugs, gentle ramps) while excluding token figures.

**Ground field.** `GridOverlay.set_ground()` takes a `GroundHeightField` (`utils/terrain/ground_height_field.gd`): a one-channel float height texture (one texel per sample), the map-frame XZ of sample (0, 0), the sample step, and the node whose global transform places the map frame in the world (the level's `map_scale` / `map_offset`, followed live). `GameMap.set_grid_ground()` is the one entry point; `set_ground_terrain()` routes authored terrain through it. Two sources:

- **Authored terrain (phase 3, P3-3b):** `GroundHeightField.from_terrain()`, described below.
- **Blender (GLB) maps (P3-3c):** before this, a GLB whose walkable ground is not near Y = 0 got no grid (G, measure and drag auto-show all blank): `deciduous_clusters`' clearing and `river`'s riverbed sit at about Y = -1.18. Now `MapSourceLoader.fit_grid_ground_async()` runs after `install()` on a play-time load (awaited by `LevelPlayLoader._finalize_map_loading` under the loading screen; the client download path calls it without awaiting, so there the band shows for those few frames): it waits one physics frame, then samples the map's layer-1 collision with `DressingGround.begin_grid()` (the dressing ground sampler, generalized to any regular grid; one downward ray per sample from 100 m above the mesh bounds) over the map's mesh bounds, `FRAME_BUDGET_USEC` per frame. Spacing `GroundHeightField.SPACING_M` 0.25 m, widened only past `MAX_SAMPLES` (65,536). Measured against the collision at 4,000 random points with the grid shader's triangle interpolation: worst error 0.025 m on Deciduous clusters and 0.029 m on River at 0.25 m (0.046 / 0.094 m at 0.5 m, 0.08 / 0.24 m at 1 m), so the 0.2 m tolerance is left almost whole. Load cost: Deciduous clusters (50 m, 40,401 samples) 106 ms of rays, 286 ms wall; River (20 m, 6,724 samples) 16 ms, 28 ms wall; a small indoor room map 8 ms, 17 ms wall. In authoring, a GLB base is always a dressing, whose ground `fit_dressing_ground_async()` samples anyway; that grid (`GroundHeightField.for_glb` over the document's samples) is reused at no extra cost.
  - **Misses** (holes in the collision, samples past its edge) take the height of the nearest hit (`DressingGround.fill_misses`, breadth-first in grid steps), so the grid is continuous; past the sampled bounds the shader clamps to the edge samples.
  - **No collision at all, or ground already at Y = 0:** `GroundHeightField.keeps_fixed_band()` returns true when nothing was hit, or when at least `FLAT_SHARE` (80 %) of the hits lie within `FLAT_BAND_M` (0.5 m, the band's smallest tolerance) of world Y = 0. Such a map gets no field and keeps the fixed band exactly as before. An indoor room map is the case this protects: its one collision trimesh includes walls and furniture (87 % of hits within 0.5 m of Y = 0), which the band keeps the grid off and the field would put it on (desk tops). Deciduous clusters is at 63 %, River at 61 %.
  - **What counts as ground:** only layer-1 collision, the surface tokens land on (`DragPlaceController.raycast_terrain_down`). terrain-paint exports each terrain's evaluated mesh as `-colonly` collision, so the sampled surface is the rendered one. Water planes and Geoscatter scatter (trees, rocks, grass) are not collision (checked: the only layer-1 bodies on Deciduous clusters and River are `Terrain_collision` and `Plane_collision`), so the grid stays off plants and rocks. A hand-authored `-col` object (a building, a bridge) is ground where it is the topmost collision, like it is for a dropped token.
  - **Water (phase 4, P4-2):** the sampling rays also hit the water surface bodies (`WaterSurface.WALKABLE_MASK`; every `-water` plane gets one on its own layer), so where the water stands above the bed the field is its surface and the sample is flagged as water (`DressingGround.water`, the texture's second channel). River's grid, which lay on the riverbed seen through the water until P4-2, now lies on the water surface (2,481 of its 6,724 samples). The rays are nudged 1 mm off the planes' vertices, which a ray can slip through. See [systems/water.md](systems/water.md) (Runtime, "Water as ground").
  - Token drags on a GLB map keep the cursor-hit height except over water, where the float rule applies (`GameMap._resolve_drag_ground`; [systems/water.md](systems/water.md) Runtime, "Float rule").

**Authored terrain (phase 3, P3-3b):** a map with an `AuthoredTerrain` (sculpted relief, tiers) replaces the fixed band. `MapSourceLoader.install` hands the terrain to `GameMap.set_ground_terrain()`, which calls `GameMap.set_grid_ground(GroundHeightField.from_terrain(terrain))` (null for a Blender map, which then gets its sampled field or keeps the band). The shader then reads `AuthoredTerrain.get_height_texture()`: the document heights as one R32F texel per sample (`TerrainMeshBuilder.height_image`; sample (0, 0) at map XZ `-extent / 2`, `sample_step()` apart, the same origin and step as the ground shader's layer weight maps). It maps each pixel into the map frame (`ground_world_to_map`, the terrain's inverse global transform, so a level's `map_scale` / `map_offset` are honored), reads the four surrounding samples with `texelFetch` (no float filtering needed, so the Mobile renderer is fine) and interpolates on the terrain's own triangles (the split `ScatterGenerator.triangle_height` uses), so the ground height it compares against is the rendered surface exactly. A pixel is kept when `abs(world_y - ground_y) <= GridOverlay.GROUND_TOLERANCE_M` (0.2 m). Every tier top and slope gets the grid; the normal filter keeps cliff faces clean; tokens, grass blades and flowers above 0.2 m do not catch it (0.1 / 0.2 / 0.35 m compared at zoom 5 on a meadow plateau: 0.35 m starts tinting grass bases, 0.1 m gains nothing visible). Past the map edge the heights clamp to the edge samples. The texture is one object per terrain: built with the terrain (play-time load, authoring open) and updated in place by `AuthoredTerrain.settle_heights()`, which runs at every sculpt stroke end, cancel, undo and redo, so a mid-stroke frame still shows the grid at the last settled heights. `GridOverlay._process` re-pushes the terrain's transform and texture when either changes; a freed terrain (level clear) turns the ground test off. A map with authored water gets a composed texture instead (heights raised to the water level on wet samples, RGF with the water flag; [systems/water.md](systems/water.md) Runtime, "Grid, measure, ruler, cursor"), recomposed in place when either the terrain's heights settle or the water is rebuilt.

**Configuration:**

`LevelData` provides grid properties in the **Grid** export group: `grid_visible`, `grid_snap_enabled`, `grid_show_on_measure`, `grid_show_on_drag`, `grid_color`, `grid_origin`, `grid_type`. The `grid_type` field defaults to `"square"` and is reserved for future hex grid support.

### Grid-Snapped Movement

When `LevelData.grid_snap_enabled` is `true`, dragged tokens snap to the nearest grid cell center on XZ. This is implemented directly in `DragController.update_target_position()` via `DragMath.resolve_target_ground()` and `ScaleUtils.snap_to_grid()`.

On release, `DragController.stop_drag()` (the placement is `DragMath.landing`) writes the last snapped target's X and Z onto the body before emitting `dragging_stopped`, so the token lands on the cell the drag ruler and grid highlight showed rather than wherever the frame-rate-dependent follow lerp happened to leave it. Y is left to `DraggableToken`'s settle tween.

- **Shift modifier**: Hold Shift during drag to bypass grid snap (free move). Shift always means "free move" regardless of settings.
- **Configuration**: `GameMap.configure_grid()` sets `DragController.grid_snap_enabled`, `grid_cell_size`, and `grid_origin` from `LevelData`.

**On relief (P3-3b).** The snap keeps the height the cursor ray hit, which at a tier edge is the wrong tier: the pointer on the low ground at a cliff foot can snap to a cell center on the plateau. On a map with authored terrain, `GameMap.set_ground_terrain()` sets `DragController.ground_resolver` (`GameMap._resolve_drag_ground`: `DragPlaceController.raycast_terrain_down` at the snapped XZ from 1 m above the terrain's highest ground, the same re-resolve a browser drop does). `DragMath.resolve_target_ground()` (pure, tested in `test_relief_gameplay.gd`) snaps, then takes the resolver's ground height; a miss keeps the hit height. `_target_ground_position` keeps that ground point (before the token's height offsets) for the drag ruler. With a resolver, `stop_drag()` also lifts a body still rising toward a higher tier to the target height (`max(body.y, target.y)`), so it never settles from inside the cliff. `TokenWater.landing_position()` (a DraggableToken's `water`) casts from the token's top rather than its bottom, so a token whose bottom ended just below the ground (a scroll-lowered drag, a quick drop) still lands on it; starting at the top, not above the whole map, keeps an overhang above the token (a bridge, a roof on a Blender map) out of the cast. Blender maps have no resolver unless they have water: their drag target and drop are as before (checked on `deciduous_clusters` in play). With water (phase 4) the resolver and the landing apply the float rule and the cursor ray also hits water surfaces ([systems/water.md](systems/water.md) Runtime). Network sync is unchanged: the dragging peer is authoritative, sends throttled transforms while dragging and the settled transform at the end; peers never re-resolve.

### Drag Ruler

`DragRuler` (`scenes/states/playing/drag_ruler.gd`) shows a distance line from a token's start position to its current position during drags. It activates automatically via `DragController.dragging_started` and deactivates on `dragging_stopped`/`dragging_canceled`.

- Renders on `CanvasLayer` at `Constants.LAYER_DRAG_RULER` (layer 7, below the measure overlay).
- Uses `MapOverlayUtils` for overlay and label creation.
- Shows formatted distance (e.g. "30 ft") and cell count when grid snap is active (e.g. "6 cells / 30 ft").
- Shows the elevation change like the measure tool when it passes `MeasureTool.ELEVATION_THRESHOLD` (0.15 m): "2 cells / 11 ft  |  +5 ft elev  |  12 ft direct" (`DragRuler.ruler_text`, through `ScaleUtils.format_distance_with_elevation`). The change is ground to ground: from the walkable surface under the token at drag start to the one under `DragController.get_target_ground_position()` (`WaterSurface.surface_below`: the terrain from 0.5 m above the point, or a water surface above it, so across a river the ruler measures along the surface the grid lies on, not down to a wading token's bed), so the token's pickup lift and scroll height, which the settle undoes, never count.
- Reads `DragController.get_target_position()` (the snapped target) for the endpoint, not the lerping visual position.
- Adds "In fire" after the other parts ("6 cells / 30 ft  |  In fire") while the drop point stands in the map's persistent fire at the flames band or above (`DragRuler.in_fire`: `FireField.mask_at` on this peer's own document, at least `FireField.FLAME_MIN`; embers do not count). The map's `FireField` is found by its group (`FireField.GROUP`) at drag start and the point taken into its frame. Nothing is synced and the token is not changed (fire is a rules matter for the GM). The chip shows for a short step into fire too, and resets its size after each text change so it never keeps a longer label's width.

### Shared Overlay Infrastructure (MapOverlayUtils)

`MapOverlayUtils` (`utils/map/map_overlay_utils.gd`) provides factory methods for creating `CanvasLayer` + `Control` overlays and styled `PanelContainer` + `Label` panels. Both `MeasureTool` and `DragRuler` use these helpers to avoid duplicating boilerplate.

### Measure Tool

`MeasureTool` (`scenes/states/playing/measure_tool.gd`) lets players measure distances on the game map. It is a `Node` (not `Node3D`) child of `GameMap`, initialized via `setup(camera, world_viewport, overlay_parent)`.

**State Machine:**

| State              | Description                                      |
| ------------------ | ------------------------------------------------ |
| `INACTIVE`         | Tool is off. No processing or rendering.         |
| `PLACING_START`    | Activated (M key). Cursor dot follows mouse, waiting for first click. |
| `PLACING_WAYPOINT` | First point placed. Preview segment stretches to cursor. Click to add waypoints, right-click/Escape to finish. |
| `PLACING_VOLUME_CENTER`  | Volume mode active. Cursor dot follows mouse, waiting for center click. |
| `PLACING_VOLUME_RADIUS`  | Center placed. Preview volume (wire + fill) stretches to cursor. Click locks radius. |

**Volume Mode:**

Tab cycles the tool's `Mode` enum (LINE → SPHERE → CYLINDER → LINE). In SPHERE or CYLINDER mode, clicking places a center point and dragging sets the radius; a second click locks the volume. RMB cancels the current step. Switching from SPHERE to CYLINDER preserves the placed center and radius. Tabbing from LINE to a volume mode carries the last placed waypoint as the volume center. The cylinder extends `CYLINDER_HEIGHT` (10 world meters, ~33 ft) above the center Y.

**Rendering Architecture:**

The tool renders entirely in 2D to avoid the lo-fi post-processing shader applied to the 3D SubViewport:

- A `CanvasLayer` at `Constants.LAYER_MEASURE_OVERLAY` (layer 8) hosts all visuals.
- A `Control` node (`_draw_control`) uses `_draw()` to render lines, circles, and the cursor dot by projecting 3D world points to 2D screen coordinates via `Camera3D.unproject_position()`.
- `PanelContainer`-based labels (pooled) display per-segment and total distances.

**Optimizations:**

- `set_process(false)` when inactive; `set_process(true)` on activation.
- Dirty flag (`_needs_redraw`) prevents redundant redraws. Marked dirty by mouse movement, clicks, camera changes, or configuration updates.
- Camera state tracking (`_last_camera_size`, `_last_camera_pos`) detects zoom/pan and triggers redraws to keep 2D projections in sync.
- `process_priority = 1` ensures the tool runs after `GameMap`'s camera updates.
- Segment label pool (`_segment_label_pool`) avoids creating/destroying nodes per frame.

**Input Handling:**

- `GameMap._input()` intercepts M key and mouse events, forwarding them to `MeasureTool.handle_input()`.
- GUI click guard: mouse clicks over UI elements (checked via `_is_mouse_over_gui()`) are not forwarded to the measure tool.
- When the tool consumes an event, `get_viewport().set_input_as_handled()` prevents propagation to `_unhandled_input` (blocking token context menus, etc.).
- Ctrl held during measurement snaps to token base positions instead of terrain.
- The `toggled(active)` signal disables `DragController.dragging_enabled` while measuring to prevent accidental token drags.

**Lifecycle:**

- Created and set up by `GameMap.setup_measure_tool()` during level load.
- Deactivated automatically by `LevelPlayController.clear_level()` on level unload.
- Configured with current scale settings via `configure(grid_cell_size, display_unit, display_unit_per_cell)`.

**Key Files:**

| File | Purpose |
| ---- | ------- |
| `scenes/states/playing/measure_tool.gd` | Tool logic, state machine, 2D rendering, label management |
| `scenes/states/playing/volume_overlay.gd` | 3D sphere/cylinder wireframe + fill + 2D radius label |
| `scenes/states/playing/grid_overlay.gd` | Grid overlay (MeshInstance3D + depth shader uniform management) |
| `utils/terrain/ground_height_field.gd` | The grid overlay's ground: authored terrain heights or a GLB map's sampled collision, as a height texture + sample grid + map transform |
| `shaders/grid_overlay.gdshader` | Depth-projected procedural grid shader |
| `scenes/states/playing/drag_ruler.gd` | Movement distance display during token drags |
| `utils/map/map_overlay_utils.gd` | Shared CanvasLayer/label factory for 2D overlays |
| `scenes/states/playing/game_map.gd` | Input routing, tool setup, grid/ruler lifecycle, G key toggle |
| `scenes/states/playing/level_play_controller.gd` | Lifecycle (deactivation on level clear, grid configuration) |
| `scenes/states/playing/gameplay_menu_controller.gd` | Scale config routing |
| `utils/scale_utils.gd` | Distance conversion, formatting, and grid snapping |
| `scenes/drag/drag_controller.gd`, `utils/drag_math.gd` | Grid snap in drag system (Shift override) |

---

## Token System

### BoardToken Scene

Physical game tokens representing assets from packs. **Must be created via `BoardTokenFactory`** — direct instantiation will fail.

```
BoardToken (Node3D)
├── DraggableToken (Draggable3D)
│   ├── RigidBody3D
│   │   ├── CollisionShape3D
│   │   ├── SelectionGlowRenderer (selection_glow.gdshader on QuadMesh)
│   │   └── Model (Armature/Skeleton3D/Mesh — or PlaceholderToken while loading)
│   └── DropIndicatorRenderer (ImmediateMesh for drop-line and circle)
└── BoardTokenController (input, context menu, rotation, scaling)
```

See [CONVENTIONS.md](CONVENTIONS.md) for the full token transform hierarchy, placeholder upgrade flow, drag-and-drop integration, and animation system details.

### TokenSpawner

`TokenSpawner` (`scenes/states/playing/token_spawner.gd`) is a plain-object sub-component of `LevelPlayController` (not a Node) that owns spawned-token storage — the `placement_id -> BoardToken` map and the `network_id` reverse index — together with the operations that mutate it, the matching `TokenPlacement`, and `GameState`:

- `remove_token(token) -> bool` — disconnects the token's state signals, forgets it in both indices, removes its `TokenPlacement` from the active `LevelData`, removes it from `GameState`, and broadcasts the removal. Requires authority; does not record undo (the caller owns action history, since it knows to record before removing).
- `rename_token(token, new_name)` — trims and ignores blank/whitespace-only names, updates the live token, the matching `TokenPlacement.token_name` if one exists, and calls `notify_token_properties_changed()`.
- `notify_token_properties_changed(token)` — public wrapper around the same property-change handler used for signal-driven changes (health, visibility, status effects), so a rename syncs to `GameState` and broadcasts to clients the same way.
- `_track_token_from_undo()` — re-registers a token re-created by `_on_removal_undo_requested` (Ctrl+Z on a removal), restoring both the spawner's indices and the level placement.

`LevelPlayController.remove_token()` / `rename_token()` are same-named forwards to the `TokenSpawner` methods above (kept as same-named wrappers since the context menu and `GameplayActionHistory`'s undo/redo replay call them on `LevelPlayController`). `LevelPlayController.duplicate_token(token) -> BoardToken` spawns a copy of the same asset one grid cell over in +X (`LevelData.grid_cell_size`, or 1.5 m without an active level), then copies name, max health, and current health onto the new token via `rename_token()` / `set_max_health()` / `heal()` / `take_damage()`, plus the source's rotation and scale (`set_transform_immediate()` followed by an explicit `transform_changed` emit, since that setter emits nothing itself) and its player visibility (`set_visible_to_players()`, so a hidden source produces a hidden copy and the network sees it). Permissions are not copied — the copy starts GM-only. It requires authority (returns `null` otherwise), and the context menu records a `GameplayActionHistory.record_token_spawn()` entry afterwards so Ctrl+Z removes the copy again through `TokenSpawner.remove_token()`.

TokenSpawner is the single place removal and rename touch storage, placement data, and `GameState` together — never `queue_free()` a token node directly outside TokenSpawner.

### Avatar tokens

An avatar token is a `BoardToken` whose model is a figure `AvatarKit` assembles from a recipe (docs/ASSET_PIPELINE.md section 10 "Recipe") and the kit every client ships, so nothing is downloaded. `AvatarTokenFactory` (`scenes/board_token/avatar_token_factory.gd`) builds it on the same rigid body, drag, controller and glow as a pack token (`BoardTokenFactory._assemble_token`), with:

- **The recipe as identity.** `avatar_recipe` (a Dictionary) on `BoardToken`, `TokenPlacement` and `TokenState`; non-empty means avatar (`is_avatar()`), and the pack ids stay empty. It is stored as written, not resolved, so a client with a newer kit shows the parts this one fell back from, and normalized on read (`AvatarRecipe.normalized`: JSON reads every number back as a float). `to_dict()` writes the key only for an avatar, so pack tokens' level entries and network payloads are unchanged and old levels load as they did. Every path that carries a pack token's ids carries the recipe: `BoardTokenFactory.create_from_placement_async` (level load), `RootNetworkHandler.create_token_from_state` (host to client, and undo of a removal), `TokenPlacement.sync_from_board_token` (in-play save; it copies the recipe because, unlike the ids, it can change live), `TokenState.diff` (a changed recipe syncs as a property change) and `TokenState.apply_to_token` (a client rebuilds its figure when the recipe differs).
- **An `AvatarTokenView`** under the rigid body holding the figure. It draws the figure baked (`AvatarFigureBake`: skinned once on the CPU into one static `FigureMesh` with one surface per part and the parts' materials as surface overrides, shared between equal figures; the skinned figure stays off the tree as the bake's source, perf audit F-tokens-2), so an avatar is 3-6 draws, not one per body region. `BoardToken._set_mesh_transparency` hands it the hidden state, and it sets the figure's `hidden_fade` dither (0.5 in the GM's view; a figure's ShaderMaterial has no alpha). It re-takes the figure's shade ray whenever the token has moved 0.2 m or the sun has turned, so drags, synced moves, undo and sun edits all re-shade without a hook in each path; the ray uses the map's `AvatarShadeCache` (canopy crowns collected once per map load; `GameMap.notify_map_loaded` / `notify_map_clearing` drop it).
- **Its own collision capsule** round the figure's posed body core (`AvatarExtent`: spine, head and legs, not the arms; radius clamped to 0.15-0.3 m), a convex hull with its bottom on the token's origin like a pack token's shape, which sizes the selection glow, the drag height and the landing.

- **Water: the swim rule.** `DraggableToken.water_draft()` passes an avatar's draft to the float rule (`WaterSurface.draft_for`): in floating water the figure sinks until the surface is at `SWIM_DEPTH_SHARE` (0.68) of its height, about the chest, and counts as submerged for the cue (`SWIM_SUBMERGED_SHARE`); wadeable water still stands it on the bed. The drag resolver during a drag is token-agnostic (float height); the drop settles to the swim depth.
- **Covered by scenery.** The token ghost draws the figure's silhouette through foliage and walls (the per-token occlusion fade, which cleared an ellipse round an avatar, was removed 2026-11-15).

Spawning: `LevelPlayController.spawn_avatar(recipe, name, position, settle)` (the Add Token browser's "Avatar" tab, `AvatarTab`, opens the builder; `AvatarPresets` holds the recipes a new avatar starts from). Changing a placed avatar: `LevelPlayController.set_avatar_recipe(token, recipe)` updates the figure (`AvatarTokenFactory.set_recipe`), updates the placement and syncs `GameState` and clients. `set_recipe` rebuilds only what changed: colors or face cells swap the parts' materials (`AvatarKit.apply_look`, about 0.1-0.2 ms), a stance re-poses the skeleton and re-sizes the capsule (`apply_stance`, about 0.16 ms), parts or proportions build a new figure (0.3 ms with the proportions seen before, about 1.6 ms for new ones). `AvatarKit.cache` (`AvatarFigureCache`) shares proportion maps, rests and reshaped skins per proportion values, palettes per color picks and materials per part, colors and face between figures; capsule shapes are shared by size (`AvatarExtent.capsule_shape`). `duplicate_token` copies an avatar by its recipe.

**The avatar builder** (`scenes/states/playing/avatar_builder.gd` / `.tscn`, an `AnimatedCanvasLayerPanel`; see UI_SYSTEMS.md "Avatar Builder") is where recipes are made and edited. It holds one working recipe and applies every pick at once to its turntable preview (`AvatarBuilderPreview`, a `SubViewport` with the game camera's basis) and, in edit mode, to the placed token through the local `AvatarTokenFactory.set_recipe`; proportion drags are quantized to `AvatarSurprise.STEP` (0.05) and applied once a frame so a drag never builds more than one new shape per frame. `AvatarSurprise` (`utils/avatar_surprise.gd`) draws whole recipes and per-section rerolls from the kit's curated sets (a hue rule for the outfit, a weighted skin and marks draw, proportions off the ends of their ranges). Committing: a new avatar goes through `GameplayMenuController._on_avatar_created` (`spawn_avatar` plus `record_token_spawn`); an edit through `TokenContextMenuController._on_avatar_edit_confirmed`, which records one compound undo entry (`AvatarBuilder.undo_changes`: the `avatar_recipe` and, when changed, the `token_name`) and calls `set_avatar_recipe` / `rename_token`. `GameplayActionHistory` replays an `avatar_recipe` undo through `set_recipe_callable` (`set_avatar_recipe`). A player without authority (a client with CONTROL on their own avatar) previews locally and sends the edit to the host (`NetworkPermissions.send_avatar_recipe`, `avatar_recipe_requested`); `NetworkTokenSync._on_client_avatar_recipe_received` checks CONTROL and applies it on the host, and the usual property sync carries it back to every client.

### Drag-to-Place (Asset Browser)

`DragPlaceController` (`scenes/states/playing/drag_place_controller.gd`), a child `Node` of `GameMap`, handles dragging an asset out of the asset browser and dropping it on the map to spawn a new token — distinct from `DragController`'s dragging of already-placed tokens on the board.

- `raycast_terrain(camera, space_state, screen_pos)` — a static, independently-testable raycast against physics layer 1 (terrain/board) only, up to 1000 world meters, used to find the terrain surface (including slopes) under the cursor.
- Falls back to the existing Y=0 ground-plane intersection when the terrain raycast misses (e.g. camera pointed off the map).
- Dropping while the mouse is over GUI (`GameMap.is_mouse_over_gui()`) cancels the placement instead of spawning.
- **Snap, then resolve the height.** Grid snap moves X/Z by up to half a cell while preserving Y (`ScaleUtils.snap_to_grid` keeps `y`), so the camera hit's height is only correct for the unsnapped point — on a slope it leaves the token below the surface, where `TokenWater.landing_position()`'s downward ray from the collision bottom cannot recover it. So `_complete_drag_place()` snaps X/Z first and then, when the camera ray actually hit terrain, re-resolves the height with `raycast_terrain_down(space_state, xz)` — a second static helper that casts straight down from `TERRAIN_DOWNCAST_HEIGHT` — spawning at the hit plus `PLACE_CLEARANCE` (0.25). A downcast miss (snapped off the edge of the terrain) keeps the snapped position.
- On a successful drop, calls `LevelPlayController.spawn_asset(..., settle := true)`, which drops the token the remaining clearance onto the ground via `DraggableToken.drop_to_ground()`. `TokenSpawner.spawn_asset()` runs that settle **after** `add_token_to_level()`: the settle clears `input_ray_pickable` for the landing tween and `_on_settle_complete()` restores it, so tracking (which also calls `set_interactive()`) must not run in the middle of the tween.
- The asset browser's double-click/select path (`GameplayMenuController._on_asset_selected()`) resolves its camera-center position the same way — `raycast_terrain_down` plus `settle := true` — so both placement routes land on terrain.

### GameplayMenuController

`GameplayMenuController` (`scenes/states/playing/gameplay_menu_controller.gd`) routes between gameplay UI and `LevelPlayController`:

- **Asset browser** → `LevelPlayController.spawn_asset()` (token spawning)
- **LevelEditPanel** → `LevelPlayController` methods (map scale, lighting, environment, lo-fi, weather)
- **Save/cancel** → `LevelManager.save_level_folder()` / revert
- **Network changes** → Updates visibility of GM-only controls (asset browser, save, edit drawer)

**GM-only controls:** When connected as a client (not host), the asset browser, save button, and level edit drawer are hidden. `GameplayMenuController` listens to `NetworkManager.connection_state_changed` to toggle visibility.

**Edit mode:** When the edit drawer opens, the controller snapshots the live level into one `_original_state: LevelVisualState` (`resources/level_visual_state.gd`) — a transient bundle of every live-editable visual field (light intensity, environment preset + overrides, water style, lo-fi, weather, foliage, sun, and the grid scale fields). Cancel calls `_original_state.apply_to_level_data()` then `LevelPlayController.apply_visual_state(_original_state)` plus `update_measure_tool_scale()` (grid fields aren't part of `apply_visual_state()` itself), drops any pending throttle batch, and re-broadcasts the full snapshot. Save calls `state.apply_to_level_data()`, drops the pending batch, re-broadcasts the full snapshot so the host's late-joiner copy (`NetworkManager._current_level_dict`) reflects it, then persists to disk via `LevelManager`. `LevelEditPanel.save_requested` carries the edited `LevelVisualState` directly. When networked, live edits are applied locally at once but the per-field network broadcast is coalesced by `VisualBroadcastThrottle` (`scenes/states/playing/visual_broadcast_throttle.gd`) into one merged RPC per 100 ms, built from `LevelVisualState.to_broadcast_dict()`; Save and Cancel drop any pending batch before sending their own full snapshot. The client receive path (`LevelPlayController._on_visual_settings_received`) rebuilds a `LevelVisualState` from the current level data, patches it with `patch_from_broadcast_dict()`, writes it back with `apply_to_level_data()`, and applies it with `apply_visual_state()`.

### Token State

Each token has an associated `TokenState` resource (runtime network-sync data, managed by `GameState`):

```gdscript
class_name TokenState extends Resource

## Network ID (matches TokenPlacement.placement_id for level-spawned tokens)
var network_id: String = ""

## Asset identification
var pack_id: String = ""
var asset_id: String = ""
var variant_id: String = "default"

## Transform
var position: Vector3 = Vector3.ZERO
var rotation: Vector3 = Vector3.ZERO
var scale: Vector3 = Vector3.ONE

## Identity
var token_name: String = "Token"
var is_player_controlled: bool = false
var character_id: String = ""

## Health
var max_health: int = 100
var current_health: int = 100
var is_alive: bool = true

## Visibility
var is_visible_to_players: bool = true
var is_hidden_from_gm: bool = false

## Status
var status_effects: Array[String] = []
```

Key methods: `from_board_token()`, `apply_to_token()`, `to_dict()` / `from_dict()`, `diff()`.

### Token Lifecycle

1. **Spawn**: Created from asset pack via `BoardTokenFactory`
2. **Register**: Added to `GameState` with unique `network_id`
3. **Sync**: State changes broadcast via `NetworkStateSync`
4. **Interaction**: Drag/drop, context menu, selection
5. **Cleanup**: Removed from `GameState`, `queue_free()`

### Network Synchronization

All of it goes through `TokenSpawner` (reached through `LevelPlayController`), which keeps the
board, the level's placements and `GameState` together:

```gdscript
# Host (or offline) places a token: TokenSpawner.spawn_asset() calls
# BoardTokenFactory.create_from_asset_async(), adds the token to the board, and
# add_token_to_level() runs GameState.register_token_from_board_token(token) and
# NetworkStateSync.broadcast_token_added(token.network_id)
var token := level_play_controller.spawn_asset(pack_id, asset_id, variant_id, position)

# Token moves: TokenSpawner._on_token_transform_changed() (see "Start here", Flow 2)
NetworkStateSync.broadcast_token_transform(token)

# Token removed: TokenSpawner.remove_token() runs GameState.remove_token(network_id)
# and NetworkStateSync.broadcast_token_removed(network_id)
level_play_controller.remove_token(token)
```

### Token Signals

```gdscript
# BoardToken
signal transform_changed   # a discrete change (drop, rotate, scale complete)
signal transform_updated   # continuous, during a drag, rotate or scale
signal health_changed(new_health: int, max_health: int, old_health: int)
signal token_visibility_changed(is_visible: bool)
signal status_effect_added(effect: String)
signal status_effect_removed(effect: String)

# LevelPlayController (relayed from TokenSpawner and LevelPlayLoader)
signal token_added(token: BoardToken)
signal token_spawned(token: BoardToken, placement: TokenPlacement)
```

---

## Communication Patterns

### Preferred: Direct Signal Connections

```gdscript
# In parent
child.some_signal.connect(_on_child_signal)

# In child
some_signal.emit(data)
```

### For Cross-Cutting Concerns: Autoloads

```gdscript
# Any script can call
UIManager.show_success("Saved!")
AudioManager.play(&"click")
LevelManager.save_level(data)
```

### For Cross-System Signals: EventBus

`EventBus` is a small autoload with signals that span system boundaries (`pause_requested`, `resume_requested`, `state_changed`, `open_editor_requested`, `foliage_library_changed`, `biome_designer_requested`). Use it sparingly -- only for signals where the emitter and listener are in unrelated systems. Prefer direct signal connections for parent-child communication and autoload method calls for global operations.

---

## File Organization

Top-level folders and their main subfolders (the autoload and static-class scripts are listed
in "Autoloads" and "Static Classes" above):

```
tt-sim/
├── autoloads/           # The 13 autoloads, their child sub-components (NetworkGameSync,
│                        #   NetworkPermissions, SessionChannel, SessionPrefetch, LateJoinerSync,
│                        #   LibraryTransferChannel, the asset sub-components) and static classes
├── scenes/
│   ├── root.gd / .tscn  # Root: the state stack; its helpers session_flow.gd, level_flow.gd,
│   │                    #   table_mover.gd (with session_keeper.gd), root_network_handler.gd
│   ├── states/
│   │   ├── title_screen/  # TITLE_SCREEN: title, level library, Join card
│   │   ├── room/          # ROOM: the room screen, and the room drawer used at the table
│   │   ├── playing/       # PLAYING: GameMap, LevelPlayController and its parts, camera, menus
│   │   ├── paused/        # PAUSED: pause overlay
│   │   ├── authoring/     # AUTHORING: AuthoringController, brushes, editors, biome designer
│   │   └── warmup/        # The first-launch graphics warm-up screen (runs behind the title)
│   ├── board_token/     # BoardToken, its factories, controller, drag and look parts
│   ├── drag/            # The drag system (Draggable3D, DragController)
│   ├── terrain/         # Authored map nodes: terrain, water, crossings, walls, structures, fire
│   ├── effects/         # Weather and particle effects, fire look
│   ├── level_editor/    # The Level Editor overlay
│   └── ui/              # Shared UI: app menu, settings, dialogs, loading overlay, toasts
├── resources/           # Resource classes: LevelData, MapDocument, TokenState, TokenPlacement,
│                        #   map parts (water bodies, crossings, walls, structures, settlements)
├── utils/               # Classes without a scene: loaders, codecs, generators, pure rules.
│   │                    #   A family of five or more scripts with one prefix has a folder
│   │                    #   named for it; smaller families and single scripts sit loose
│   ├── library/         # Content libraries: registry, reader, install, transfer, SafeDelete
│   ├── map/             # The map document's file codecs and the map import
│   ├── water/           # The water model and drawing: field, geometry, carve, falls, rivers
│   ├── structure/       # Buildings: recipes, geometry, placement, dressing, look, wind
│   ├── terraform/       # The terrain document and its kinds (TerraDerive bridge)
│   ├── terrain/         # Ground form and shade fields: the ground model, layers and look, terrain rules
│   ├── scatter/         # The scatter generator, its plan, regeneration, apply and native door
│   ├── village/         # Village plazas, fields, bridges, furnishings and boundary
│   ├── settlement/      # The dressed street: plan, frontage, ground paint and bake
│   ├── street/          # Street profile, crowding, split into buildings, the eye view's sky look
│   ├── landform/        # The starting landform recipes (valley, hilltop, terraces, lakeshore, gorge)
│   ├── palette/         # The palette: library reads, validation, surfaces, asset files
│   ├── foliage/         # Foliage libraries, light, edges, mips and the primitive budget
│   ├── wind/            # The global wind: state, presets, model, foliage sway, particles, drift
│   ├── eye/             # The eye view's pure parts: rig, collider, canopy, rim, shadow, glide
│   ├── quality/         # Graphics quality presets and the first-run quality pick
│   └── driver_slice/    # Character driver-slice data and figures (docs/systems/characters.md)
├── painter/             # The Painted look: sheets, roles, baked maps and painter shaders
│                        #   (docs/systems/painter.md)
├── shaders/             # Shaders for ground, water, foliage, tokens, overlays, post-process
├── native/              # The ttscatter GDExtension (C++): scatter and terrain derivation;
│                        #   src/, godot-cpp/, thirdparty/
├── procgen/             # The shared procedural-generation module (git submodule)
├── libraries/core/      # The shipped core content library (Git LFS)
├── builtin_packs/       # Built-in token packs (beasts, folk)
├── assets/              # Audio, fonts, icons, models, skies, textures, the avatar kit, fire
├── themes/              # Theme scripts; generated/ holds the .tres they produce
├── addons/              # godotsteam, gut, validation_bridge, theme_gen, theme_gen_save_sync,
│                        #   surface_bake_export, icon_explorer
├── tests/               # unit/ (GUT), net/ (multi-peer scenarios), fixtures/
├── tools/               # CLI scripts: gut_shards.gd, render_jobs/, benches, MCP server, hooks
├── scripts/             # PowerShell: cut-release.ps1, launch-test-peer.ps1
├── data/licenses/       # License texts shipped with the game
├── build/macos/         # macOS entitlements
├── docs/                # Documentation; systems/ holds one doc per system
└── .github/workflows/   # CI: build.yml (lint, tests, export, release), native, determinism
```

---

## Adding New Features

### New UI Component

1. Create scene extending appropriate base (Control, CanvasLayer)
2. For animated panels, extend `AnimatedVisibilityContainer`
3. Apply theme variants from `THEME_GUIDE.md`
4. Register with UIManager if it should respond to ESC
5. Document in `UI_SYSTEMS.md`

### New State

1. Add to `Root.State` enum
2. Implement `_enter_*_state()` and `_exit_*_state()` functions
3. Update UIManager state constants to match
4. Update documentation

### New Global Class or Autoload

Before creating a new autoload, evaluate which tier fits (see `.cursor/rules/autoloads-and-globals.mdc`):

| Need | Approach | Example |
|------|----------|---------|
| Pure constants or static helpers | `class_name` script, no `extends Node`, `static func` | `Constants`, `Paths`, `NodeUtils` |
| Runtime state, signals, or lifecycle | Autoload singleton (`extends Node`, register in project.godot) | `UIManager`, `NetworkManager` |
| Implementation detail of existing system | Sub-component of a facade autoload (child Node with injected deps) | `AssetManager.cache`, `AssetManager.downloader` |

For a new autoload:
1. Create script in `autoloads/`
2. Register in `project.godot` under `[autoload]`
3. Document purpose, responsibilities, and public API
4. Add to the Autoloads table in this file

For a new sub-component of an existing facade:
1. Create script in `autoloads/`
2. Do NOT register in `project.godot`
3. Add a `setup()` method for dependency injection
4. Have the parent facade create it as a child node and call `setup()`
