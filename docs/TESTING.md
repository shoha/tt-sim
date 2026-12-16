# Testing

The detail behind `AGENTS.md` "Testing": the GUT runs and their subsets, how a run keeps away from
the player's data, the import step, the GDScript warnings collector, the native library build and
what headless runs cannot verify. The pre-push gate and its sharded runner are in `CLAUDE.md`
"Pre-Push Gate"; the bridge is [VALIDATION_BRIDGE.md](VALIDATION_BRIDGE.md).

## GUT

- GUT is vendored at `addons/gut/`; the full run is configured in `tests/.gutconfig.json`. Test
  files live in `tests/unit/` with a `test_` prefix.
- Integration test scenes run with F6 in the Godot editor: `tests/test_glb_lights.tscn`,
  `tests/test_play_level.tscn`, `tests/test_client_waiting.tscn`.

### Running the suite

`godot` must be on PATH (a wrapper that picks the newest install; `CLAUDE.md` "Environment").

The sharded runner is the pre-push gate's test run (about 81 s at 8 shards against about 600 s
serial when it was adopted, 2026-10-22; `-n=<shards>` and `-gconfig=<config>` are optional):

```
godot --headless --path . --script res://tools/gut_shards.gd
```

The serial form runs one ordered process, for debugging an order-dependent failure, not as the gate:

```
godot --headless --path . --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig.json
```

### Running one script or a few

One script, by part of its name, with the full run's configuration and hooks:

```
godot --headless --path . --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig.json -gselect=test_terra_editor
```

Several named scripts in one process. The empty `-gconfig=` matters: with a configuration that
lists a folder, `-gtest` adds to the folder and the whole suite runs (about ten minutes). An empty
configuration carries no hooks and no exit, so name them: without the pre-run hook the scripts do
not start from the state the suite gives them and unrelated tests fail, and without `-gexit` the
process never ends.

```
godot --headless --path . --script res://addons/gut/gut_cmdln.gd -- -gconfig= -gtest=res://tests/unit/test_a.gd,res://tests/unit/test_b.gd -gexit -gpre_run_script=res://tests/gut_pre_run.gd -gpost_run_script=res://tests/gut_post_run.gd
```

### Named subsets

Each subset is a config under `tests/` that lists script paths, chosen by what the script exercises
(a script can sit in several). They are for iterating; the full run is still required before a
commit. Agents type them in the fixed form below so each is approved once:

```
godot --headless --path D:/dev/tabletop/tt-sim --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig_avatar.json
godot --headless --path D:/dev/tabletop/tt-sim --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig_authoring.json
godot --headless --path D:/dev/tabletop/tt-sim --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig_net.json
godot --headless --path D:/dev/tabletop/tt-sim --script res://addons/gut/gut_cmdln.gd -- -gconfig=tests/.gutconfig_ui.json
```

- `avatar` (`tests/.gutconfig_avatar.json`): the avatar and token tests (`test_avatar_*`,
  `test_board_token_*`, `test_draggable_token_*`, `test_token_placement_*`,
  `test_token_state_serialization`, `test_water_zone`); a few seconds.
- `authoring` (`tests/.gutconfig_authoring.json`): in-game authoring and the map pipeline it feeds:
  the map document and its IO, the editor and its tools, terrain, ground, scatter, water,
  crossings, landforms, new maps, the palette, and loading or streaming a map into a level. It holds
  most of the full run's time (the landform recipe scripts and the scatter parity and calibration
  scripts dominate), so narrow it with GUT's `-gselect=<part of a script name>` while iterating, or
  shard it.
- `net` (`tests/.gutconfig_net.json`): NetworkManager, AssetStreamer and its flow control, map
  download and hashing, lobby, state sync, token network tracking, version gate; under a second.
- `ui` (`tests/.gutconfig_ui.json`): menu and panel controls, the Visuals drawer panes, level cards
  and pickers, title screen, lobby screens, dialogs; about ten seconds.
- `tests/.gutconfig_terra_off.json` is not an inner-loop subset: it runs the suite with the
  terraforming core off (`tests/gut_pre_run_terra_off.gd`; `docs/systems/terraform.md` "Tests").

Add a new test script to every subset it belongs to when you create it.
`tests/unit/test_gut_subsets.gd` fails the full run if any subset lists a script that no longer
exists, so a rename has to update the lists.

### A GUT run never touches the real user's data

`Paths` sees that the engine's script is `gut_cmdln.gd` and points every per-user store (levels,
settings, the asset cache and its index, user packs, avatars, updates) at
`user://_test_roots/gut_<process id>/` before any autoload loads, so the command stays the fixed
form above and tests can store, evict and delete freely. `tests/gut_post_run.gd`, the
`post_run_script` of every `tests/.gutconfig*.json` (a new config must name it;
`test_gut_subsets.gd` checks), deletes that root when the run ends. A test that calls
`Paths.use_data_root()` puts back the root it found (`Paths.DATA_ROOT` before the call), never
`SHIPPED_DATA_ROOT`. Not moved: the Level Editor's autosave (`LevelEditorHistory`, fixed at
`user://levels/_autosave/`) and the update installer's restart scripts, which only an interactive
session writes.

### Painter state is reset between scripts, by the runner

Painted is the default look, so a script that applies a level environment leaves the shared water
materials, `FireLook.glow_mirrors`, the fire and ghost painted flags and the like painted for
whatever runs after it in the same process (shard count and order decide who that is).
`tests/gut_pre_run.gd`, the `pre_run_script` of every `tests/.gutconfig*.json` (a new config must
name it; `test_gut_subsets.gd` checks), connects to GUT's `start_script` signal and calls
`PainterStateReset.classic()` (`tests/unit/painter_state_reset.gd`, which lists what it restores)
before each script, so a test never calls it. A test that needs Painted sets it itself
(`RenderStyle.choice`, `FireVariants.set_painted`); one that needs Classic needs nothing. New
painter-related process-wide state goes into `PainterStateReset` (both `classic()` and `dirty()`).
`test_painter_test_isolation.gd` proves the hook in a child GUT process;
`gut_shards.gd --order=reverse|rotated` runs each shard's scripts in a hostile order.

A test that changes a static restores it itself: save it in `before_all` or `before_each`, restore
it in `after_all` or `after_each`. The state guard proves it for the statics only tests change
(A/B paths, test hooks, caps, scratch roots), listed in `PainterStateReset.switches`: the pre-run
hook remembers them before the first script, and a script that leaves one changed gets a
`[state guard]` line naming the script and the switch, the switch is put back, and the post-run hook
fails the run (the sharded runner prints the line with the failures). When a test starts setting a
new such static, add one row to that list.

### The import step

After a fresh clone or when new `class_name` scripts are added, run the import step first:

```
godot --headless --import --path .
```

After any batch of file renames or deletions (for example an agent-driven refactor moving code
between files), run the import step again before reopening the editor, even if nothing new needs
registering. `.godot/` (gitignored, local-only) caches UIDs and editor session state; if it drifts
from what is on disk you see spurious `Unrecognized UID` or `Cannot load shader/script` errors on the
next editor launch for files that were renamed or deleted. These are cache staleness, not real bugs:
reimporting resyncs the cache. If they persist, delete the `.godot/` folder entirely (safe, fully
regenerated) and reimport. Prefer closing the GUI editor before a large agent-driven restructuring
pass and reopening it after, rather than leaving it open while files change underneath it.

### Compile check and lint

```
godot --headless --path . --quit-after 1
gdlint path/to/file.gd
```

The first loads the project, reports all parse and compile errors and exits; filter its output
through `grep -E "ERROR:|SCRIPT ERROR:"` for just the errors.

## GDScript warnings

The editor's warnings come from the analyzer, which sends them to an attached debugger only
(headless runs and `--check-only` print none).
`python D:/dev/tabletop/tt-sim/tools/gdscript_warnings/collect.py --project <project dir> --out <file.tsv>`
is a minimal debugger: it recompiles every script and prints counts by code and file (about a
minute, exit 1 when any are seen; add `override.cfg` with
`[network] limits/debugger/max_errors_per_second=1000000` beside `project.godot` if the count looks
capped). Keep it at zero outside addons. `integer_division` is off in `project.godot` on purpose
(index and pixel arithmetic such as `rows.size() / ROW_STRIDE` is everywhere and audited);
`unused_signal` is off too. Fix the rest by renaming (a local named `name`, `log`, `seed`,
`snapped`, `range` shadows a base property or builtin), never by blanket ignores.

## The native library

`native/` (`docs/systems/scatter.md` "Native path", `docs/systems/terraform.md` "Versions and the
library") is optional locally; CI builds it for every platform, tests with it and ships it
([CI.md](CI.md)). Without it everything runs (start, lint, tests, exports) on the GDScript
generator and the native tests show as pending; with it, scatter jobs run natively and
`test_scatter_native` checks them against GDScript bit for bit. Build it with no Godot process of
the project running (a loaded DLL is locked), then re-import:

```
git submodule update --init native/godot-cpp
scons -C native -j8 use_mingw=yes use_llvm=yes mingw_prefix=<llvm-mingw root>   # Windows, llvm-mingw on msvcrt
scons -C native -j8                                                              # Linux, macOS
godot --headless --import --path .
```

Add `target=template_release` for the library release exports load. On the dev machine the
llvm-mingw root is `C:/Users/hshore/scoop/apps/mingw-mstorsjo-llvm-msvcrt/current` and its `bin`
must lead PATH for the build. The exact local command (PowerShell; an incremental rebuild takes
seconds, a first build with godot-cpp about a minute):

```
$env:PATH = "C:/Users/hshore/scoop/apps/mingw-mstorsjo-llvm-msvcrt/current/bin;" + $env:PATH
scons -C D:/dev/tabletop/tt-sim/native -j8 use_mingw=yes use_llvm=yes mingw_prefix=C:/Users/hshore/scoop/apps/mingw-mstorsjo-llvm-msvcrt/current
godot --headless --import --path D:/dev/tabletop/tt-sim
```

The result is `native/bin/libttscatter.windows.template_debug.x86_64.dll`. Its `version()` must
equal the string `native/src/scatter_native.cpp` returns and `test_scatter_native.gd` expects, and
`TerraDerive.version()` must equal `TerraCore.NATIVE_VERSION` (`utils/terraform/terra_core.gd`), or
`test_scatter_native` and the terra tests fail. The history of both strings is in
`docs/systems/scatter.md` (the `version()` paragraph) and `docs/systems/terraform.md` "Versions and
the library". Rebuild after pulling any change under `native/`.

In a worktree the `native/godot-cpp` submodule is empty: copy the main checkout's folder into it
(`cp -r` the folder, then delete the copied `native/godot-cpp/.git` file so `git status` works)
rather than fetching it, and build there so the main checkout's loaded DLL is never overwritten. To
go back to GDScript only, delete `native/bin/`, `native/tt_scatter.gdextension` and
`.godot/extension_list.cfg`, then re-import (Godot keeps a vanished extension in that list and
errors at every start until it is deleted).

## Headless testing cannot verify real rendering output

`--headless` runs Godot's dummy rendering driver, which accepts rendering-server calls without error
but cannot produce real pixels or reliably round-trip certain GPU-resource state. Confirmed by a
direct probe: `MultiMesh.set_instance_transform()` succeeds with no error under `--headless`, but
`MultiMesh.get_instance_transform()` always reads back an identity transform afterward, whatever was
set, with no scene tree involved at all, so caller code cannot work around it. If a GUT test needs to
assert on a `MultiMesh`'s per-instance transform values, do not round-trip through the `MultiMesh`
API: isolate the pure transform-computing logic into its own function and test that directly (see
`ScatterGlbUtils._row_to_transform` and its tests in
`tests/unit/test_glb_utils_scatter_instances.gd` for the pattern, and
`MeshInstancingUtils.transform_relative_to`, which is public for exactly this reason).

More generally, if a bug report describes something that should be visible not rendering
(invisible geometry, wrong material), a headless GUT test that only checks node or resource
existence (right node type, instance count, mesh) can pass while the rendered result is still
broken: it proves the data pipeline is wired, not that anything is visible. To see whether
something renders, use a render job (`tools/render_jobs/README.md`) or run a real scene
non-headlessly and capture a screenshot:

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

This is how a "textures baked correctly but scattered instances render invisible in game" bug was
root-caused (2026-08-05; terrain-paint's `CLAUDE.md` "Scatter Instances" has the Blender-side half):
headless checks confirmed the `MultiMeshInstance3D` had the right instance count and mesh, but only a
real Vulkan Forward+ render, comparing the mesh and material against a forced-opaque copy side by
side, showed the real material rendered nothing, isolating the bug to material and UV handling
rather than the instancing. `Camera3D.look_at()` requires the camera to be `is_inside_tree()`
already; use `look_at_from_position(pos, target, up)` when building a probe scene in code, since it
works immediately after construction.

Screenshots taken this way land under `user://` (Godot's app-data folder for the project,
`%APPDATA%\Godot\app_userdata\TTSim\` on Windows, or the worktree's own user folder), not in the
repo. Delete throwaway probe `.gd` and `.tscn` files (and their `.uid` sidecars) from `tests/unit/`
once done; they are not real tests and are never committed.
