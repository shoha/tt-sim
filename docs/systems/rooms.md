# Rooms and rock

An enclosed place (a dungeon, a cellar, a cave) is one system on the ordinary ground: a block of
rock standing on the map's terrain, rooms and corridors drawn as shapes that carve it (and that
later cards line with built walls), and a cave brush that carves the rest. There is no second
solid: the rock is terrain, so drop, grid, measure, collision, paint and scatter keep working on
it, and one height per spot means no overhangs.

This page holds the data model, its storage, its edits, its sync and its look (the ink top, the
built walls, the cut at the ceiling, the light's occluders) and the Rooms tool. The rock walls' own
look (bold planes) and the carve brushes come later.

## Current path

- One floor per map, `MapDocument.rooms` (a `RoomPlan`, or null for a map without one). No switch.
- The room cut is derived terrain primitives mirrored from the plan (below); there is no
  derive-time mask and no other route.
- The look: one `RoomView` per map root (`MapSourceLoader.add_room_view`), the ink drawn by the
  Painted ground itself (`painter/shaders/room_ink.gdshaderinc`), driven by the `room_cut` shader
  global. No switch: a map without a floor sets `room_cut` to zero and draws as without rooms.
- Floors: every room's and corridor's floor is drawn by the Painted ground as its record's
  `surface`, laid by derived paint coats mirrored from the plan with the room cut (below). There is
  no floor mesh and no other route.
- The ink is the Painted ground's alone: the Classic ground does not read `room_cut`.
- The tool: the Rooms tab of the Build hub (`RoomsTool`), one set of gestures with no mode chips; a
  held drag applies the real edit per step (below). No switch.

## The records

| Record | Class | Stored in | Authored or derived |
|---|---|---|---|
| The floor: `base_y` (world Y) and `ceiling_m` (the rock's height over the base, default 3 m: the cut stands at the ceiling) | `RoomPlan` | `rooms.json` in `map.ttmap` (`MapRoomIO`) | authored |
| Rooms `{id, outline (map XZ), surface, wall ("masonry" or "plaster"), height, openings [{at_xz, width, height, target}]}` and corridors `{id, points, width, surface, wall, height}` | `RoomPlan.rooms`, `.corridors` | `rooms.json` | authored |
| The rock: one sculpt raster (terrain kind 9) per 64-sample derive tile, each sample the rock's height over the base | `RoomCarve` (the kernel), `RoomGround` (the terrain side) | `terrain/prims.bin`, named by `RoomPlan.rock_ids` (tile -> primitive id) | authored: fill and the carve kernels bake into it |
| The room cut: one sculpt raster per tile the plan's holes reach, each sample minus the rock's height inside a hole, 0 outside | `RoomGround.cut_rasters` | `terrain/prims.bin`, named by `RoomPlan.cut_ids` | derived from the plan and the rock |
| The floors' paint: one paint coat (terrain kind 8) per floor of `RoomPlan.floors()`, its record's surface at full weight on the samples inside the floor's polygon (one capsule dab per sample row) | `RoomGround.floor_coats` | `terrain/prims.bin`, named by `RoomPlan.floor_ids` (`floor_paint` in `rooms.json`) | derived from the plan |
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

The floors' paint coats are a third set in the same splice, keyed by floor index. A floor surface
the terrain document's surface table lacks is appended to it first (a `"surfaces"` edit in the same
terrain gesture, so an undo takes it back with the coats). The coats are separate primitives from
the author's own Paint strokes: adding, moving or deleting a room never changes the author's coats,
and a stroke the author paints over a floor later stays on top until the next plan edit re-lays
that floor's coat at the end of the document. A floor of the map's own ground surface is painted
too: the path slot map keeps a base surface painted where it lies in its own slot
(`PainterGroundPaths._planes`, `PainterPathSlotMap._sample`), so it draws exactly as the open
ground. A held drag's step re-derives the coats with the cut: measured on ten rooms
(`test_room_tool.gd`, headless), a step's median 7.9 to 9.8 ms against about 6.7 ms with the cut
alone.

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

## The look (`RoomView`, `RoomLook`)

The owner's bar: a drawn dungeon reads as a drawn dungeon map. The rock's top is a flat ink cap
with a black edge line; rooms are lined with built walls; at the table the walls on the far side of
each floor stand whole and frame it, and whatever stands between the camera and a floor (the walls
toward the camera, and the rock) is cut down to a stub, so the floors, the doorways and the tokens
read from every view; light flows radially from a source and stops at walls and rock.

Current path: one stub height, `RoomLook.STUB_M` = 1.0 m (two courses and a cap; 0.6 m read as a
kerb, 1.4 m hid the corridors), for the rock's cap and every cut wall. Two temporary switches wait
for the owner's pick: `RoomView.ghost_strength` (`RoomView.GHOST_LOOKS`; default 3, D: one flat
tone, 12% just above the stub, dissolving to nothing 2 m over the floor; 0, A: the wall's own colour
whole at 10%, its top 30%; 1, B: 22%; 2, C: the top only over a 3% fill) and `RoomView.fade_s`
(default 0.2 s; 0.12 s the other). The card that records the pick deletes the other values and the
shader's branch for them.

- **The cut.** `room_cut` (a vec4 shader global registered in `project.godot`: x the rock's top, y
  the cut, z on) is set by `RoomView` from `RoomPlan.floor_span()` (`RoomLook.cut_of`): the cut
  stands `STUB_M` over the floor's base, so the rock's ink cap is flat at the stub everywhere (the
  rock in front of a near wall would hide the floor as the wall does, and the cap is flat unlit
  ink, so its height shows only at its edge). Nothing but the ground and the walls reads it:
  tokens, props, fire and pins are not cut.
- **The cutaway** (`RoomCutaway`, followed by `RoomView`). Each side (polyline segment) of a wall
  run is near or far for the current view: near, and built as the stub, when floor (a raster of
  the plan's outlines at 0.25 m) lies behind it along the view's ground direction within the
  length the whole wall would hide (its height over the tangent of the view's elevation: 7.6 m for
  a 3 m wall at the home pitch of 21.6 degrees), or when it is seen edge-on (within about 11.5
  degrees of the view's line: whole, it would stand as a fin across the view and rise for a moment
  as the view turned past). Every other side stands whole. So a room's walls toward the camera, a
  wall between two rooms and a corridor wall with a room behind it are stubs; the far walls stand
  whole; straight down every side stands whole and the plan view is the drawn map. `RoomView`
  reads the camera every frame and asks again when the view moved. A dense dungeon has fewer whole walls at the
  shallow home pitch: a room whose far side has corridors or rooms within 7.6 m behind it shows
  stubs there too. What still hides a token: a whole far wall hides one standing behind it (the
  token's outline shows through); a stub hides the lowest 1.7 m of floor behind it at the home
  pitch, so a small token (Eevee) close behind a stub shows only above it, through the ghost.
- **How a cut is drawn** (`RoomView`, `room_wall.gdshaderinc`). Each run is built once as two
  meshes, whole and the stub, and neither changes with the view. Which side a fragment belongs to is
  asked in the wall shaders: a small float texture holds every run's sides (two rows per run: each
  side's ends, and how much it stands, 1 whole, 0 cut), and a fragment takes the side nearest it.
  The stub mesh draws where its side is not whole and the whole mesh where it is, so they never
  overlap and a cut never splits a run into pieces with their own end posts. A whole side owns
  0.55 m of a cut neighbour (`RoomCutaway.CORNER_M`, passed to the shaders as `corner_m`), so it
  keeps its whole corner and ends in a vertical plane
  along the cut side; the solid wall shader draws both faces, and the whole wall's back faces seen
  through that plane are flat in the face shade a step darker, so the end reads as a closed built
  end, with a dark line along its edge on the faces beside it.
  The shaders' side lookup is `RoomCutaway.share_at` on the GPU, and the hand aims against
  `RoomCutaway.whole_spans` (the same rule as segments: each whole side and the corner it owns on a
  cut side), so what is drawn and what Place and Light aim at agree; `test_room_cutaway.gd` compares
  them along every side of three test plans at eight yaws.
- **The ghost.** The part of a cut side above the stub draws as a ghost: the whole mesh again,
  see-through, so the room's shape reads from the home view while the floor, tokens, pieces, pools
  and rings behind it stay clear. Looks A to C draw it whole in the wall's own colour, its top a
  little stronger and darker; D draws one flat tone (the face in shade, no coursing, no top) that is
  strongest just above the stub and gone 2 m over the floor, so nothing of it hangs over the void or
  lies over a lit floor. It
  is two passes (`room_wall_ghost_depth.gdshader` writes the depth of its nearest surface and no
  colour; `room_wall_ghost.gdshader`, its next pass, blends that surface alone), so it is one
  see-through layer with none of its quoins or inner faces showing through; the ghosts sort after the
  scene's other see-through things (`RoomView.GHOST_SORT`), so a flame or ring behind one is drawn
  first. The ghost casts no shadow and has no collision, and nothing reads it: the Place and Light
  tools aim through a cut side to the floor behind it (`LightFloor.aim` asks `RoomCutaway`), and
  the light's occluders are the plan's runs whatever the view.
- **The fade.** A side that changes between whole and cut fades in place over `RoomView.fade_s`
  (a smoothstep on the view's own clock, a frame counting at most 1/30 s): its part above the stub
  goes between solid and the ghost; the stub never moves. A fade is a write of the sides' texture:
  nothing is rebuilt.
- **The ink** (`room_ink.gdshaderinc`, in `painter_ground_body`). The vertex stage flattens
  ground above the cut onto it; the fragment draws ground at or above min(top, cut) as unlit ink,
  with a black line within 0.3 m of where the derive's height drops more than 0.45 m, and beyond it
  short hachure strokes running straight out from the edge (one per 0.42 m along it, each 0.2 to
  0.45 m long). The edge's direction comes from a ring of twelve height reads and its distance from
  a march along it with the crossing interpolated, all in map meters, so the line and the strokes
  are fixed to the ground at every yaw and zoom and a rim is one smooth contour of the derive's
  bilinear height; only how far down a rock face the ink reaches is the mesh's height. It works from
  the terrain as it stands, so rooms, corridors and caves alike get it, and the skirt round the map
  is ink. Measured at the home view of the test place (1920x1080, GPU shared, indicative): the
  ground with the ink 2.50 to 2.70 ms against 2.30 ms with `room_cut` off. Scatter on the rock's top
  is a later card.
- **The floor by day.** Ground under the ink on a floor (below the rock's top less 0.25 m, facing
  up) takes no sun shadow and no occlusion pool or seam: the rock shuts the sun out. Every floor is
  the Painted ground's own drawing of its record's surface (the floors' paint coats): the dungeon
  ashlar in its paint block's blue-slate tone, linear (0.084, 0.158, 0.304), tavern boards as the
  ground's planks pattern in their own tones. Enclosed ground (below the ink's rim) reads its slope and roles from its own mesh normal, not
  the shading field: the field is a low pass of the heights, so beside a room's walls it tilts and
  its steep share is high, and on its read the scree apron (the biome's `scree` surface,
  `gravel_scree`, in lobes up to 2.8 m from the face) would cover the floor along the walls' feet
  as a teal band by day. No scree apron is drawn under the ink, and no relief (the landform map
  sees the pit's walls, and its lit side's warm step lifted the floor to a pale yellow-grey). By
  day the big room's floor of the test place draws the same small mid-blue ashlar as the same map
  with no rooms: slab mean sRGB (123, 144, 167) against (123, 145, 169) at the home view (the
  suite's `docs/handoffs/2026-12-16-moods/r3c/R3C.md`); every shader input the pattern reads (path
  slot, kind, zoom, zone) is the same at both. The visible part of a carved cave is the cave brush's sloping wall (its outer
  40%, 0.3 m and more above the floor, steep on its own mesh normal), so it is the rock role, teal
  by day in the dungeon biome; only a sliver of level cave floor shows from the home view. Rock
  faces keep their form's turn.
- **The floor under the pools.** The ground's room paint, with the floor's own hue moved 0.7 of
  the way to the room's shade hue (its value kept), so an unlit floor keeps the room's indigo.
- **The hachures** are about sRGB (48, 45, 62) on the ink's (22, 21, 28), 42% of their spacing
  wide.
- **The walls.** Each wall run of `RoomPlan.derive()` is evaluated through procgen's
  `recipes/room_wall_masonry.json` or `room_wall_plaster.json` with its height and openings as
  interface values, a whole and a stub mesh per run (`room_wall.gdshader`: unshaded, the generator's vertex
  values, large 1.0 to 1.5 x 0.5 m coursing with joints a clear step darker). Under the pools a
  wall keeps three values apart from the floor's shade: its faces the palette's shade lifted a
  step, kept violet-indigo and greyed to about three quarters of its saturation at the same value
  (about #46406A in shade), its tops (the caps) a pale lilac
  band with no pool light, so from above every wall is a drawn line between the ink and the floor;
  a face takes each source as a soft dome (the field read 0.4 m in front of its foot, softened
  0.7 m either way along the wall, then taken radially: strength 1 - |(1 - field, 0.35 h)| at h
  meters up, so a torch 0.8 m from a wall lights it 1.3 m up and its core 0.5 m up). The masonry,
  the plaster panels, the timbers and the footing all draw through this one shader and its dome. A
  cut side is built at min(height, `STUB_M`), clamped 0.5 to 4 m: the generator's own stub with
  its cap and its doorways cut full height, never a sliced mesh. A run is broken where the rock under its line was carved below half the
  ceiling (`RoomLook.break_run`), so a cave carved through a corridor's side opens it. Meshes are
  cached by `RoomLook.cache_key` (the run's key from its points, openings, style and height, and
  the height built at). The walls have no collision. A lit face's brightest part is rolled off
  (`WALL_KNEE`), so a stub beside a lamp keeps a warm colour instead of reading white.
- **Following.** `RoomView` rebuilds when `doc.rooms` is another plan object than the one it built
  (every plan edit, undo, redo, a peer's live op and a load put a new one), and when the terrain
  session settles with the floor's rock rasters changed (a cave carved or filled back).
- **The light's occluders.** `RoomView.occluders`: every wall run's line less its doorways
  (`RoomLook.wall_occluders`) and the outline of the standing rock at half the ceiling
  (`RoomLook.rock_outline`, marching squares at 0.25 m), as two-point segments.
  `LightPoolOccluders.of_map` adds them, and `LightPoolField.occluders_changed` asks again after a
  rebuild. They come from the plan, not the drawn meshes, so a stub stops light as a whole wall
  does and a view turn never changes them.

Measured on the test place (three rooms, two corridors, a cave; eight runs, 3438 wall triangles;
recorded in the suite's `docs/handoffs/2026-12-16-moods/r3a/R3A.md`): a rebuild from cold about
65 to 130 ms (walls 16 to 66 ms, the rock outline about 40 ms, the derive 11 to 18 ms); a cut change
rebuilding every run about 80 ms; a rebuild with every run cached about 50 ms. A view turn
(`RoomView.look_from`, the test dungeon of the suite's `docs/handoffs/2026-12-16-moods/c1/C1.md`:
three room groups, two corridors, 16 drawn pieces; 2 degree steps over a full turn, GPU shared,
indicative): median 0.6 ms a step, 90th percentile 0.9 to 1.7 ms, worst 9 to 15 ms on the first lap
where a step builds a new piece's mesh, 5.5 ms once every piece is cached.

## The tool (`RoomsTool`, `RoomBrush`, `RoomGesture`, `RoomToolPane`)

The Rooms tab of the Build hub, offered on every map whose ground is the document's. On a map with
no floor its pane is an empty state, "No rooms yet", with one action, "Fill the map with rock"
(`RoomEditor.start_floor`: the floor at the derived ground under the map's middle, filled with rock
to its ceiling, one undo step); after that the gestures are live. The fill leaves a rim of
`RoomGround.RIM_M` (0.5 m) at the base along the board's edge, so the ink's own edge line and
hatching draw where the map ends.

### New map

A new map of an enclosed place (a Start-from picture tile of New map: a biome tagged `enclosed`,
`NewMap.is_enclosed_spec`) needs no such step: `NewMap.create` makes it flat, dry and bare on the
biome's floor surface, and `AuthoringController.start_enclosed` runs `start_floor` as it opens,
carves one seed room (`SEED_ROOM_SIZE_M`, 8 x 7 m at the map's middle, on the place's own floor with
the Rooms tool's default walls) and stands one lamp in it (`LightEditor.add_light`), then
`_fill_enclosed` clears the history: the rock and the seed room are where the map starts, Undo has
nothing to take back, and the room is one Delete away. The map opens with the Rooms tool in hand and its pane showing
(`AuthoringPanel.open_on_tool`, which waits for the rail's slide-in, since a rail press while the
drawer animates is dropped), and the first-strokes card says "Drag across the rock to carve your next
room." (`AuthoringWelcome.ENCLOSED_BODY`).

New map offers the dungeon alone. The cave and crypt biomes stay tagged `enclosed` in the library
but are held back (`NewMapDialog.HELD_BACK_PLACES`): a cave wants a cave brush (a rough rock wall,
an uneven outline), and a crypt a look of its own (under the lamp's pool its floor and walls read as
the dungeon's); carved with this tool and lit as they are, both are a dungeon under another name.
Remove a place from that list, and give it a tile picture in `assets/enclosed_tiles/`, to offer it
again.

Gestures, told apart by what lies under the press (`RoomGesture.begin`; no mode chips, no pick
needed first), each starting on a visibly different thing:

| Under the press | The cursor there | A drag | A click |
|---|---|---|---|
| rock | a small dot | a new room, the rectangle from press to pointer, at least 2 m a side | lets the selection go |
| a room's wall (within 0.6 m of its outline) | a ribbon along the wall with a door-width notch where a click would open | the wall moves along its normal (resize), never closer than 2 m to the far side; its doorways move with it | opens a doorway there (1.2 m, kept 1.5 m from the corners), or closes the one there |
| a room's grip (a 0.7 m disc at the middle of its box; rooms at least 2.5 m a side) | the grip disc lit | moves the room with its doorways | picks it |
| a room's floor, or a corridor | a ring at the corridor's width (3 m) | a corridor from the press, straight along the nearer axis, 3 m wide, drawn with the line tools' ribbon (`LineRibbon`); the derive opens its doorways where it meets rooms | picks it |

A drawn room or corridor takes the place's own floor, the document's base surface (`RoomGesture.begin`'s
`floor`), as the seed room does, so every room of a crypt shows its slabs and every room of a dungeon its
ashlar.

The map's edge clamps rather than refuses: a drawn room, a resized wall, a moved room and a corridor's
end stop `RoomGesture.inset()` inside the board: the rock block's rim (0.5 m, where its side face
stands), 1 m of rock (`ROCK_MARGIN_M`) and the wall's half thickness, so no wall ever hangs down the
block's side. The board's edge lights as the hand nears it during a drag. A refusal that remains (a cap passed) turns the dot to the erase tint and, at
the release, goes to the glass toast in plain words (`RoomGesture.refusal_text`).

Every point snaps to 0.5 m; the dot eases to the snapped point in game time. The pointer meets the
plane of the walls' tops (base plus ceiling), where the author sees the plan from above. Hover is a
hairline; the picked room or corridor takes the line tools' one stroke (`BrushCursor.ring_strokes`).
A drawn or resized room shows its size ("4 x 3 m") in the brush's readout chip. What a press will do
is in the bottom hint row as chips (`RoomBrush.key_chips`, through `RoomsTool.key_hints`): Drag Carve
over rock; Drag Resize, Click Doorway over a wall; Drag Move, Click Pick over a grip; Drag Corridor,
Click Pick over floor; Esc Cancel mid-drag; Del Delete while something is picked. The row shows the chips over rock before the pointer has hovered anything. The tool's
strokes and grips lie on the walls' tops' plane and are not drawn while the camera is below it (the
street view inside a room). A picked room or
corridor goes with Delete or the pane's button; Escape and a right click let it go and never delete
(`BrushMode.right_click_removes`). The pane has a fixed lead and a fixed height: the wall style as
two rounded picture tiles captioned "Next room's walls" with nothing picked and "This room's walls"
with a room picked (restyled at once), and the Delete button, always present and disabled while
nothing is picked.

**Plants and the rock.** No scatter stands on rock: every scatter regeneration clears its rows where
the rock stands at least 0.05 m (`RoomGround.standing_at`'s rule) or on the rim
(`RoomGround.off_rock`, run on the worker over what `ScatterRegen.snapshot` read on the main
thread), and each plan edit, undo and redo regrows the boxes of the holes it changed (the whole map
when the floor or its rock appears or goes; `RoomEditor.regrow_area`). The rows are cleared, not
hidden: the document saves none on rock, a room drawn later grows its own, and a room deleted takes
its plants with it.

**Place on an enclosed map** (`PlaceBrush`, `PlaceTool.lead_biome`, `AuthoringPanel.offer_place`).
The Place pane shows only the enclosed places' groups (biomes tagged `enclosed`: dungeon, crypt,
cave); the map's own place (the one whose floor is the map's base surface) leads, open, with its
first piece picked, so the first click on a floor sets one; the others sit under "Other places". A
one-line note over them says what a click does ("Click a room's floor to place a piece."; the core
library's dungeon offers rock, stones and stone; the crypt stone and stones; the cave
boulder, rock, stones, stone, branches and log). Picking a tile opens its group, and "Other places"
when the group sits under it, so the picked tile is always on show.

The pointer's point is the hand's aim through the near wall (`LightFloor.aim`, the owner's rule
for the Light tool, which Place shares: the point stays under the hand and shows through as an
outline). It reads the board as drawn cut away:

- Over a floor, a near stub or the ink cap, the stub and the cap are glass: the point is the floor
  straight under the hand (the ray carried on to the floor's height). Where that floor is hidden
  behind the stub (`LightFloor.is_seen_over_cut`), the ring (and the footprint ring of a piece being
  set or hovered there) is drawn as `PlaceBrush.stub_look` says, a switch for the owner's pick
  between two looks: `STUB_DASHED` (the default) a dashed outline over the stub (the glow and ink
  underlay whole, only the line dashed), the wall left whole; `STUB_PEEK` the wall makes room: the stub in front of the
  hand's ring opens round the line of sight (`PlaceBrush.wall_peek`, sent by `BrushTool` as the
  global shader parameter `room_peek`; `room_wall.gdshader` cuts the stub on one smooth contour
  1.2 m from the line, twice the ring's radius, with no dither, drops its back faces there, and in
  the opening keeps a 0.08 m sill: the outer face's foot, and where a line of sight entering the
  outer face would come down on the wall's footprint before leaving its inner face (the run's
  thickness, instance parameter `thick_m`) the sill's top in the stub's top tone a step darker, so
  the footprint never shows; round the cut the stub darkens a little, never paler than its top;
  `room_wall_ghost.gdshader` thins the ghost above it to a tenth, feathered in its blend), opening
  and closing over 0.15 s (at once under reduce motion), so the ring is seen whole on the floor.
  Under `STUB_PEEK` the Light tool opens the same stub in front of a hidden foot
  (`LightBrush.wall_peek`); under `STUB_DASHED` it leaves the wall whole. The point never jumps through the
  room to its far side or into another room. While the ring glides (below) it is one whole ring at
  full strength over the world in every frame, in the look of where it left: the refused red, the
  off chips and the stand's reason change when it arrives; under the reduce-motion setting
  (`UiMotion.reduced`) it never glides.
- Over a whole far wall's face (the sides `RoomCutaway` stands whole for the ray's view, asked
  again when the view moves), the point is the floor at that wall's foot in the hand's column, so
  the ring holds still while the hand climbs the wall.
- A point that lands in rock comes in to the nearest floor within 1 m (`LightFloor.AIM_REACH_M`);
  every point holds 0.45 m in from a wall (`LightFloor.clear_of_walls`), so a piece never stands in
  a wall. Farther out the point is refused: the ring is the refused ring
  (`BrushCursor.draw_refused_ring`: the board's refusal red, thinner than a live ring and with no
  glow, so not by hue alone, over a full-strength ink band) at the hand on the ink cap; a press
  places nothing, and the hint row's Click and Drag chips stay in place, stood off (the key cap's
  plate faded, the words in the solid quiet caption, never alpha-dimmed: `InputHints.OFF_WORDS`),
  so the row keeps its width.
- A floor point on a placed light's stand (`LightMarks.on_stand`: within `LightMarks.STAND_M` of
  the light, 0.3 m for a torch, 0.4 m for a lamp's crate, 0.8 m for a hearth's stones; daylight has
  none; its pool is no stand) is refused the same way, the refused ring on the floor there, and the
  Click chip reads "A light stands here" (`PlaceBrush.STAND_TEXT`).
- The drawn ring glides (`PlaceBrush.glide`, a pure function of the last state, the point, the
  hand's level point and the frame time): where the point jumps by more than 0.3 m apart from the
  hand's own point on a level plane (the hand passing a far wall's top, from the wall's foot to the
  ink cap at the hand, a jump of about 156 px at the home view), the ring eases from where it was
  to the live point over 0.12 s (smoothstep; a frame advances it by at most 1/30 s). On the floor
  the point and the hand move together, so there the ring is the point every frame.

Measured on the seed room at the home view (1280x720, zoom 13.85): the ring is under the hand (0 px)
on the floor, over the near stubs and over the near corner; on the far west wall's face it is
43 px below the hand 0.7 m up and 104 px 2 m up, and 85 px at the far corner 1.5 m up (the wall's
own height on screen: the nearest floor the eye can see is its foot).

On a floor the hint row reads "Click Place <piece>, Drag Turn it", over a placed piece "Shift +
Scroll Resize, Del Remove". The hand takes a placed piece only on its body, within half its pick
extent (`PlaceBrush.ON_PIECE_SHARE`); beside it a click places, so pieces heap against a large one
(on an open map a piece's whole pick extent takes it). `AuthoringEditor.place_prop` refuses a point
where rock stands or on a placed light's stand, whatever calls it. A piece's height is the floor's (`base_y`); it is lit by the
pool field as any prop is. Turn (drag while placing), resize and remove work as on an open map; a
placed piece is not moved (neither on an open map). Placed pieces have no outline through a stub
(tokens do): a piece close behind a near stub shows only above it.

**The held drag** (`RoomEditor.begin_held`, `hold`, `release_held`, `cancel_held`). Each pointer step
whose snapped point moved puts the gesture's plan in the document and the room cut's splice into the
terrain session, inside one open terrain gesture and outside the history, so the walls, the ink's
hole and the floor follow the hand; while the session is still deriving the last step, the newest
point waits a frame. The release takes every step back inside the final edit's own terrain gesture
(applied before the final splice, in one stage, so the ground never flashes back) and records the
final plan as an ordinary plan edit: one history group, one `"rooms"` op and one `"terra"` op. A
cancel (Escape, a right click) or a release on a refused step applies the same inverse and puts the
plan object from before the press back: the document ends byte-equal. While held, `RoomView.hold`
reads the rock once and keeps the light's occluders, since the rock outline is the slow part of a
rebuild and a drag cannot change the rock; a step's splice reuses the rock read at the press and
compares only the cut rasters (`RoomGround.mirror_change`, `rock_kept`).

Measured (`tests/unit/test_room_tool.gd`, a map of ten rooms, headless, the step's main-thread
part: plan check, splice and session edit): median 6.7 ms, worst 8.7 ms. In the windowed job on two
rooms a step was 3 to 4 ms plus the view's held rebuild (walls only, under 1 ms when cached); the
release's full rebuild is about 40 ms (the rock outline about 30), once. The cut's rasters are filled
by scanline spans: testing every sample with `Geometry2D.is_point_in_polygon` made the same step
39 ms.

Not built: polygon rooms, bent corridors, the floor surface picker, the cave and room carve brushes,
door leaves, light placing, base, ceiling and cut height controls.

### What an enclosed map offers (`MapOffer`)

One rule, `utils/map_offer.gd`, decides what the rail, the tool keys, Build's tabs, the welcome
card's keys line, the F1 list, play's top-right row and the weather offer on a map. It asks the
level's look (`MapOffer.of_look(level.look)`, `RenderStyle.is_enclosed_look`): a new enclosed map
gets the enclosed look when it is made and saves it, so a reopened map, a recovered autosave and
play ask the same field. An open map offers everything.

| On an enclosed map | Offered as | What the author sees |
|--------------------|------------|----------------------|
| Water (River, Pond, Crossing), Fire | hidden | no rail item; H and F do nothing; not in the keys line or F1 |
| Build: Buildings, Villages | hidden | Build shows Walls and Rooms; U steps between those two |
| Biome, Sculpt | greyed | a soft hollow disc in its place, no key chip; hover, click or B / T shows its one-line reason (an info toast for click and key); F1 lists the name with the reason, its key chip hollow (`KeyChipOff`) |
| Place, Paint, Build (Walls, Rooms), Light | offered | as on an open map; Build's rail tip and F1 row say "Walls and rooms.", Place's "Set stones and rubble on a room's floor." (`MapOffer.ENCLOSED_SUMMARIES`) |
| Play: Sky, Weather, the time pebble | hidden | the top-right row has Color, Water, Film and World |
| Saved weather | calm | `GameMap.apply_weather_overrides` draws no rain, snow, fog or wind on an enclosed look, whatever the level saved |

The greyed entries keep their rail places: each run (land, shape, make) keeps a working tool, and
the keys and the open map's rail stay in the same order. A map saved with water or a building
before the rule still loads and draws them; the rule only takes the tools away.
`AuthoringPanel.apply_offer` runs after every `ToolDescriptor.refresh`, and
`AuthoringController._select_tool` refuses a tool the map does not offer, so a pane's own button
or a render job cannot reach one either. Tests: `tests/unit/test_map_offer.gd`.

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
through bytes). `tests/unit/test_room_look.gd` (pure: the cut from a floor, the walls' height and
cache key, runs broken by carved rock, the occluders from a plan and from the rock).
`tests/unit/test_room_tool.gd` (the tool: gesture picking and the shapes a drag makes, pure; on the
core the held drag as one entry and one live op with an exact undo, Escape and a refused release
byte-equal, click, pick, restyle and delete, starting a floor, a drawn room reaching a peer).
`tests/unit/test_room_floor_paint.gd` (on the core: the surface painted under a floor equals its
record's through add, resize, move, delete, undo, redo, save and reopen and a peer's ops; a plan
without coat ids gets them at load; the author's paint under a room untouched by its add and
delete; the base surface painted over itself keeps its path slot; no view draws a floor mesh).

## Files

`utils/rooms/room_plan.gd`, `utils/rooms/room_carve.gd`, `utils/rooms/room_ground.gd`,
`utils/rooms/room_look.gd`, `utils/map/map_room_io.gd`, `scenes/states/authoring/room_editor.gd`,
`scenes/states/authoring/room_gesture.gd`, `scenes/states/authoring/room_brush.gd`,
`scenes/states/authoring/room_tool_pane.gd`, `scenes/states/authoring/tools/rooms_tool.gd`,
`scenes/terrain/room_view.gd`, `shaders/room_wall.gdshader`,
`painter/shaders/room_ink.gdshaderinc`.
