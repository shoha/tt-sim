# Rooms and rock

An enclosed place (a dungeon, a cellar, a cave) is one system on the ordinary ground: a block of
rock standing on the map's terrain, rooms and corridors drawn as shapes that carve it (and that
later cards line with built walls), and a cave brush that carves the rest. There is no second
solid: the rock is terrain, so drop, grid, measure, collision, paint and scatter keep working on
it, and one height per spot means no overhangs.

This page holds the data model, its storage, its edits and its sync. The look (the ink top, the
rock walls, the built walls, the cut at the ceiling) and the tools come later; until then a
filled floor simply draws as ordinary ground 3 m higher, and nothing reads a cut.

## Current path

- One floor per map, `MapDocument.rooms` (a `RoomPlan`, or null for a map without one). No switch.
- The room cut is derived terrain primitives mirrored from the plan (below); there is no
  derive-time mask and no other route.

## The records

| Record | Class | Stored in | Authored or derived |
|---|---|---|---|
| The floor: `base_y` (world Y) and `ceiling_m` (the rock's height over the base, default 3 m: the cut stands at the ceiling) | `RoomPlan` | `rooms.json` in `map.ttmap` (`MapRoomIO`) | authored |
| Rooms `{id, outline (map XZ), surface, wall ("masonry" or "plaster"), height, openings [{at_xz, width, height, target}]}` and corridors `{id, points, width, surface, wall, height}` | `RoomPlan.rooms`, `.corridors` | `rooms.json` | authored |
| The rock: one sculpt raster (terrain kind 9) per 64-sample derive tile, each sample the rock's height over the base | `RoomCarve` (the kernel), `RoomGround` (the terrain side) | `terrain/prims.bin`, named by `RoomPlan.rock_ids` (tile -> primitive id) | authored: fill and the carve kernels bake into it |
| The room cut: one sculpt raster per tile the plan's holes reach, each sample minus the rock's height inside a hole, 0 outside | `RoomGround.cut_rasters` | `terrain/prims.bin`, named by `RoomPlan.cut_ids` | derived from the plan and the rock |
| Walls, floors, doorways and the ink (`RoomPlan.derive()`: groups, wall runs with openings, corridor floors, the ink triangles and edges, the holes) | `RoomPlan` | never stored | derived |

A map without a floor writes no `rooms.json` and behaves exactly as before. Every height in the
plan is relative to `base_y`, so a floor can later sit under another.

## Rock and cut

The terrain derive adds a sculpt raster's samples to the ground composed under it. The floor's
ground stands at its base; the rock rasters stand the rock on it; the cut rasters take the rock
away inside the plan's holes (rooms and corridors grown by their wall's half thickness, the walls'
outer face). So inside a room the ground is at the base, elsewhere at the rock's top, and:

- moving, resizing or deleting a room re-derives the cut, and the rock comes back where the room
  was, because the rock rasters never held the room;
- a cave carved under a later room stays carved when the room goes, because the carve is baked
  into the rock.

Why derived primitives and not a derive-time mask: the derive key, the derived cache and the
peers' digest agreement are all keyed on the terrain document alone, and no existing kind sets the
ground to a height inside a polygon exactly (a new kind needs a native kernel). This is the walls'
model (`TerraWallSync`: wall records mirrored as pad primitives).

The plan names its rasters by id (`rock_ids`, `cut_ids`), so they are never confused with folded
sculpt rasters of the same kind, and no flag bit or format change is needed. Which tiles carry a
cut depends on the plan alone, so a rock edit replaces the cut tiles it touches in place (ids
kept); a plan edit re-derives the set as one splice (`RoomGround.mirror_change`): rasters that
already hold the wanted floats keep their ids, the rest are removed and the new ones inserted at the
end of the document under ids taken from `next_id`, which the new plan records.

At load (`MapSourceLoader.add_terra_session`), `RoomGround.mirror` applies the same splice outside
any history, so a map whose cut does not match its plan opens on the cut the next plan edit would
make; a named rock raster that is missing is dropped from the plan.

The floor assumes the map's ground under it stands at `base_y` (a flat map, or ground levelled
there): the rock adds to whatever lies beneath.

## Operations (`RoomEditor`, `AuthoringEditor.rooms`)

| Operation | History | Reaches a peer as |
|---|---|---|
| `make_floor`, `remove_floor`, `fill_rock`; `add_room`, `change_room`, `move_room` (its doorways move with it), `delete_room`; `add_corridor`, `change_corridor`, `delete_corridor`; `add_opening`, `change_opening`, `delete_opening` | one entry: a group of the plan record (its JSON form before and after; `apply_plan` is undo and redo) and, with the terrain core, the terrain gesture of the mirror splice | a `"rooms"` live op (`LiveEditCodec`; `LiveEditReader` reads it through `MapRoomIO.plan_from`) and the gesture's `"terra"` op |
| `carve_box` and `carve_cave` (with `fill_back`, rock put back) | one terrain gesture of replace edits; the plan does not change | the `"terra"` op |

Every plan edit is checked against `MapRoomIO`'s rules first and refused whole (`last_refusal`,
`last_problem`). Rock edits need the terrain core and a filled floor. On a map without the core a
plan edit changes the record alone.

## Queries

- `RoomPlan.derive()`, `groups()`, `holes()`: what is built (see the class header).
- `RoomPlan.is_inside(xz)`, `room_at(xz)`, `floor_below(xz)` (the base, or NAN in the rock),
  `floor_span()` (base and ceiling in world Y).
- `RoomGround.rock_of(doc, plan)` (the rock as a `RoomCarve`, `height_at(xz)` over the base) and
  `standing_at(doc, xz)` (the rock less the cut).

## Kernels (`RoomCarve`)

- `fill(top)`: every sample at the top, the starting block.
- `carve_box(at, half, floor, fill_back, top)`: an axis-aligned box; walls as steep as one grid step.
- `carve_soft(at, radius, floor, fill_back, top, seed)`: the cave brush, a faceted round of 7 planes
  (radii 0.82 to 1.08 of the dab's, from the seed), its wall sloping over the outer 40% of the
  radius, its floor uneven by 0.12 m; filling back makes a dome.

## Tests

`tests/unit/test_room_plan.gd` (pure: derive cases, queries, the JSON round trip and refusals, the
live op's reader, the kernels and rasters, the cut) and `tests/unit/test_room_floor.gd` (on the
core: every operation's undo and redo restore the plan and every digest exactly, a moved room
leaves rock behind, a cave under a removed room stays carved, save and reopen, a peer following
through bytes).

## Files

`utils/rooms/room_plan.gd`, `utils/rooms/room_carve.gd`, `utils/rooms/room_ground.gd`,
`utils/map/map_room_io.gd`, `scenes/states/authoring/room_editor.gd`.
