# Lazy loading and static types

How tt-sim keeps scripts out of its start-up compile without giving up static types. The short
version: a reference is untyped only when typing it would grow the start-up graph, and even then
an abstract seam base keeps it typed. Everything else is typed directly.

## Why the start-up graph is budgeted

GDScript compiles every script a script names before that script can run: a global `class_name`
anywhere in its code (type hints, `is` and `as` included), a `preload`, an `extends` path, and every
script a preloaded scene or resource refers to. The autoloads and the main scene load before the
first frame, so their whole closure compiles at start-up, on the main thread, whether or not the
title screen needs it. Each script costs about 7.7 ms in an exported pack, so one careless type hint
from start-up code to a play, authoring or procgen class can add seconds to every launch: typing
`MapDocument.terra` as `TerraDoc` would add 459 scripts.

`tests/unit/test_boot_graph.gd` walks that graph from the sources and fails when it passes
`LIMIT_SCRIPTS`. Its header lists what each step of the limit paid for.

## Is a script in the graph?

Run the tool in your worktree (headless, no lane needed):

```
godot --headless --path <worktree> --script res://tools/boot_graph.gd -- --top=0 --show=res://path/to/caller.gd
```

`--show` prints `named by:` and a `chain:` from a root. Both empty: the script is outside the
graph. Other flags: `--deps=<path>` lists a script's direct dependencies with how many scripts
each one alone would add; `--cut=a.gd>b.gd` shows the graph without an edge before you change
code; `--fence=<folder>,...` lists every edge that crosses into the fenced folders.

To price a type before committing to it, make the edit and run the tool: the first line's count
is the answer.

## The decision rule

1. **The calling script is outside the graph:** type the reference directly with the class
   name. Naming a class from a script that is itself loaded lazily costs nothing at start-up.
   Most untyped seams in the authoring and terraform code are of this kind: the field they read
   was typed loosely once (`var bridge: RefCounted`), and every caller after it inherited
   `call("...")` and `get("...")`.
2. **The calling script is inside the graph and the target is not:** give the target an abstract
   seam base (below) and type the field or variable with the base.
3. **The target is a native class that may be absent** (`TerraDerive`, when `native/` is not
   built): GDScript cannot name it, since every script must parse without the library. Keep the
   by-string calls inside one GDScript owner (the session, or a facade that wraps the instance)
   and give that owner typed methods, so its callers are typed. The owner is only created after
   `TerraCore.native_available()` has checked the class and its version, so a missing or stale
   library never reaches a call.

   `TerraDeriveFace` (`utils/terraform/terra_derive_face.gd`) is the example. It holds the native
   `TerraDerive` in one `Object` member and has one typed method per native method, each a
   one-line forward (`return _d.call(&"height_at", x, z)`), with no state, caching or defaults of
   its own. `TerraCore.make_derive_grid()` makes it after the availability check, `TerraSession`
   and every consumer (`GroundGrid`, `WaterGrid`, `TerraBridge`, `TerraWaterField`, ...) hold and
   take a `TerraDeriveFace`, and the only by-string calls on the derive are the face's own. A new
   native method gets a method there in the same change. `TerraCore`'s class-level probes
   (`version()`) and `TerraRiverProfile.active()` (a class check) stay outside it, since they use a
   throwaway instance or none rather than a session's derive.

## The seam base pattern

A seam base is a small `@abstract` script on the start-up graph that the lazily loaded class
extends. It declares what start-up code uses: fields with built-in or start-up types, and
abstract methods whose bodies live in the subclass. It names no class outside the graph, so it
costs exactly one entry in the start-up graph.

```gdscript
# utils/terraform/terra_doc_base.gd: on the start-up graph, names only MapDocument
@abstract
class_name TerraDocBase
extends RefCounted

var prims: Array[Dictionary] = []
var before_save := Callable()

@abstract func duplicate() -> TerraDocBase
@abstract func digest_for(doc: MapDocument) -> String
```

```gdscript
# utils/terraform/terra_doc.gd: loaded on first use, names the terraform scripts freely
class_name TerraDoc
extends TerraDocBase

func duplicate() -> TerraDoc:  # a narrower return type overrides the abstract one
	...
```

`MapDocument.terra` is a `TerraDocBase`. Start-up code (`MapDocumentSnapshot`, `LiveEditCodec`,
`MapFingerprint`) calls `doc.terra.digest_for(doc)` and reads `doc.terra.prims` with full checks
and find-usages. Code outside the graph casts once, `doc.terra as TerraDoc`, for the rest.

The same pattern serves a script outside the start-up graph that loads in every session of a kind
while its target belongs to only some: `LevelEnvironmentManager` loads with every level, and the
painter only for Painted ones. It holds the painted look as `PaintedLookBase`
(`scenes/states/playing/painted_look_base.gd`), a base for a group of objects rather than one
class: `PaintedLook` (`painter/painted_look.gd`) implements it by forwarding to the painter's scene
host, life and surfaces, which share its lifetime. The warm-up, which lives for the process and
must be ready before the look is made, has its own base, `PaintedWarmupBase`, whose
`PainterWarmupFace` forwards to `PainterWarmup`'s static functions: a base is per lifetime, not
per painter class. These two are not on the start-up graph, so they are not in `SEAM_BASES`;
`test_the_level_environment_names_no_painted_look_script` walks the manager's names instead.

The terrain model reaches the water it draws by the same pattern, the other way round: the model
calls the view and the view registers itself with the model. `TerraWaterView`
(`utils/terraform/terra_water_view.gd`) declares what the model asks of a water view (`follow`,
`waiting`, `updating`, `join`, `grid_material`); `PainterWaterField` extends it, sets itself on the
session's bridge when it attaches (`TerraBridge.set_water_view`), and `TerraBridge`,
`TerraBridgeLive` and `TerraWaterLive` type the view as the base. The manager names
`AuthoredTerrain`, whose web reaches the bridge and the authoring editors; through the seam that
web names no painter class, so a cold load of `authored_terrain.gd` or `terra_bridge.gd` compiles
`render_style.gd` alone of `painter/` (compiled at start-up anyway). The terrain model (`TerraCore`,
`GroundZoneMaps`, `GroundMassStamps`, the bridge) names no painter class. `TerraWaterView` is not
on the start-up graph, so it is not in `SEAM_BASES`.

The painted trees and buildings follow it too, found by a mark the view sets on the node it draws
rather than registered with a model object:

- `PaintedTreesView` (`utils/painted_trees_view.gd`): what the terrain model and the terrain events
  ask of the painted trees (`take`, `set_burn`, `drop_all`, `water_reached`). `PainterTrees` extends
  it and marks each plant source it draws with `HOST_META`; `PaintedTreesView.of(source)` finds it.
  `TerraBridgeLive` (the held water reaching trees) and `ForestFall` and `FireSweep` (trees toppled
  and burnt) type the view as the base.
- `PaintedBuildingsView` (`scenes/states/playing/events/painted_buildings_view.gd`): what a fire's
  buildings ask (`take`, `set_burn`, `drop`). `PainterBuildings` extends it and marks the
  `AuthoredStructures` node; `StructureBurn` finds it with `PaintedBuildingsView.of`.

Neither view is on the start-up graph, so neither is in `SEAM_BASES`. Under Classic no node is marked and
`of()` returns null. The painted look's sky is marked the same way, with one key,
`EyeSky.PAINTED_LOOK_SKY_META`, which `PainterScene` sets and `EyeSky` and `SkirtBackdrop` read.
`test_the_model_and_play_code_name_no_painter_class` holds the rule: no script under `utils/`,
`scenes/states/authoring/`, `scenes/states/playing/` or `scenes/terrain/` names a painter class but
`RenderStyle`, apart from the look's entry points it lists (`LevelEnvironmentManager` and the two
look bases).

A base also serves where no start-up graph is involved and the caller only needs one typed handle on
several classes: `TerrainEffect` (`scenes/states/playing/events/terrain_effect.gd`, a `Node3D`)
declares the four methods `TerrainEvents` drives on the node it plays for an event (`step`,
`is_played`, `is_removed`, `release`); `BridgeCollapse` and `ForestFall` (and `FireSweep`, a
`ForestFall`) extend it. It is not on the start-up graph either.

Keep a base thin: fields, constants the start-up side reads, and abstract methods. A method that
needs no other class may live in the base; one that needs the lazy web is declared abstract. Add
each new base to `SEAM_BASES` in `test_boot_graph.gd` and raise `LIMIT_SCRIPTS` by one with a
line saying what the base types.

## What stays by string

A call or property read that stays by string has a one-line comment at the site starting "By name:"
or "By method:" that says why (`grep -rn "By name:" scenes utils`).

- Calls into a native class that may be absent (rule 3), confined to its owner.
- `OnDemand` and `StructureProcgen`: start-up code that opens a whole lazily loaded feature (the
  biome designer, the procgen structure build) through one entry point. The call into it is by
  string; its callers name the class in a comment. A seam base fits here too once a caller needs
  more than one entry point.
- Loads by path that exist for their timing, not their types: `BootPrecompile`'s roots and
  `WaterWarm.PATHS` compile a part ahead of its first use. Typing the caller does not change them.
- Duck-typed hooks on nodes of many classes (`has_method` on a node found in the tree), where no
  single class is the target.

## How a violation shows

- `test_the_start_up_script_graph_stays_within_its_limit` fails with the new count and the limit.
  Run `tools/boot_graph.gd` with `--show=<script>` on the newcomers to find the edge that brought
  them in, then type that reference with a seam base or move it to code outside the graph.
- `test_seam_bases_add_only_themselves` fails when a seam base names a class that is not already
  on the graph, and names the base. Move that member down into the class that extends it.
