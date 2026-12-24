# Placed lights

The light sources an author places on a map: torches, lamps, hearths and shafts of daylight. Under an
enclosed mood the painted board lights its rooms with pools (`LightPoolField`, `painter.md` "Light pools
and enclosed moods") over a dim fixed key, so nothing is ever black; this page is where those pools'
sources come from: one record per light in the map document, the tool that places them, and the view
that sets them into the field and stands a mark at each.

## Current path

- One list per map, `MapDocument.lights`, saved as `lights.json` in `map.ttmap`. No switch.
- The pools are read in two modes: enclosed room repaint under an enclosed mood
  (`PaintedLook.pools_read`, `LightPoolField.Mode.ENCLOSED`), and open-sky dusk/night additive
  warm-lift when the sun drops low outdoors (`PaintedLook.outdoor_pool_strength`,
  `LightPoolField.Mode.OUTDOOR`). In bright daytime outdoors a placed light keeps its record and
  its mark and lays no pool until dusk or night; the tool says so in the hint row and never
  changes the mood.
- The marks are stand-ins built in code (`LightMarks`) until the light-source props exist.
- The Light tool is its own rail entry (key L) in the Make run, after Fire.

## The record

| Field | Meaning |
|---|---|
| `id` | 1..65535, unique in the map |
| `kind` | `torch`, `lamp`, `hearth` or `shaft` (daylight); sets the pool's fall (`LightPoolField.KINDS`: only a hearth breathes, a shaft is a firm patch) and the mark |
| `at` | map XZ of the source |
| `height` | meters over the ground or floor under it (where the mark holds its light) |
| `radius` | meters the pool reaches, within the kind's bounds (`MapLightIO.RADIUS`) |
| `color`, `strength` | the pool's colour (sRGB, 0..1) and strength (0..1) |

A new light takes its kind's preset whole (`MapLightIO.PRESETS`, the values the drawn-room studies
lit their rooms with):

| Kind | Radius (bounds) | Colour | Strength | Height |
|---|---|---|---|---|
| torch | 5.0 m (2 to 8) | (1.0, 0.70, 0.34) | 1.0 | 1.35 m |
| lamp | 5.0 m (2 to 9) | (1.0, 0.78, 0.45) | 1.0 | 1.6 m |
| hearth | 6.2 m (3 to 10) | (1.0, 0.50, 0.19) | 0.95 | 0 |
| shaft | 3.8 m (1.5 to 7) | (0.70, 0.83, 1.0) | 0.95 | 0 |

`lights.json` is `{"version": 1, "lights": [{"id", "kind", "at": [x, z], "height", "radius", "color":
[r, g, b], "strength"}]}`; a map without lights writes none. `MapLightIO` reads it whole and drops it
with a warning on any problem (a field out of range, an id repeated, a point off the map, more than
128 lights); the writer refuses a document whose list breaks a rule.

## Operations (`LightEditor`, `AuthoringEditor.lights`)

| Operation | History | Reaches a peer as |
|---|---|---|
| `add_light(kind, at, changes)`, `change_light(id, changes)` (any of `at`, `height`, `radius`, `color`, `strength`, `kind`), `delete_light(id)` | one entry: the list's JSON form before and after; `apply_list` is the undo and the redo | a `"lights"` live op (`LiveEditCodec`; `LiveEditReader` checks it through `MapLightIO.list_from`) |

Every edit replaces the list whole, is checked against `MapLightIO`'s rules first and is refused whole
(`last_refusal`, `last_problem`).

## The view (`LightView`, `LightMarks`)

One `LightView` per map root, in authoring and in play (`MapSourceLoader.add_light_view`). It follows
`doc.lights` by identity: a new list (an edit, its undo or redo, a peer's op, a load) sets every record
into the shared field under `doc:<id>` (`LightPoolField.set_lights`, which re-rasters only the sources
that changed) and rebuilds the marks; leaving the tree takes the `doc:` sources out, so a closed map
leaves no pool. A mark stands on the floor's base inside a drawn room, else on the ground cast down.

The marks are stand-ins, built in code with flat unshaded tones, each about a metre tall or more so a
player finds the source of every pool at the home zoom: a torch is a dark post with a big flame (on a
wall, a plate on the face and a bracket out of it, the flame at its end), a lamp a table lantern on a
crate (glowing glass in a dark frame, a peaked cap, a ring handle; no post), a hearth a low fire of
three flame tongues over crossed logs in a ring of pale stones. Daylight has no source: in play it
draws no mark, only its patch; in authoring (`LightView.authoring`, set by `LightEditor.create`) a
small pale ring glyph marks its foot. A prop replaces `LightMarks.build`'s output and nothing else.

## The tool (`LightTool`, `LightBrush`, `LightToolPane`)

The rail glyph is a lantern (`assets/icons/ui/lantern.svg`). The pane holds the lead line, four
picture tiles (Torch, Lamp, Hearth, Daylight: engine crops of each kind lit in the test dungeon under
the dark mood, `assets/light_tiles/<kind>.png`, written by the render probe; a missing crop falls back
to the pool drawn in code) under "Next light", or "This light" while a light is picked, when a tile
changes that light's kind as one history entry; and "Delete light", a pebble that is the tan off pill
while nothing is picked. In bright daytime outdoors one caption under the tiles reads "Lights glow indoors and outdoors at
dusk or night." (it hides once the map is enclosed or dimmed to dusk/night). What a press does is
told by what lies under it:

- a light's mark (within 22 px of its light on screen, or 0.6 m of its foot on the ground): a click
  picks it, a drag moves it;
- the reach ring's edge of the picked or last hovered light: a drag sets its radius, clamped to the
  kind's bounds;
- empty ground or floor: place the chosen kind there; while the button is held the light follows the
  hand with its pool live, so the author sees it before letting go.

One point: the pointer's point is the light's foot, aimed by the Place tool's one rule
(`LightFloor.aim`, docs/systems/rooms.md "Place on an enclosed map"): the floor under the hand, also
through a near stub or the ink cap, where the wall stays whole and the foot's dot draws over it, the
reach ring only where its floor is seen (`PlaceBrush.stub_look` `STUB_DASHED`, the default; under
`STUB_PEEK` the stub opens round the line of sight to the foot as it does for Place,
`LightBrush.wall_peek`, the same `room_peek`); over a far
wall's face, the floor at its foot; a point that lands in rock comes in to a floor within 1 m
(`LightFloor.AIM_REACH_M`), 0.45 m clear of the wall. With no floor that near, or on another light's
stand (`LightMarks.STAND_M`, the held light's own excepted), the cursor is Place's own refused ring
(`BrushCursor.draw_refused_ring`: the refusal red, thin, with no glow, over a full ink band) at the
hand, the light's footprint wide and never smaller than Place's marker (`LightBrush.refused_radius`);
the hint row's Click chip stands off in place, as Place's (on a stand saying "A light stands here"),
and a press places nothing. A placed light's stand is a spot the Place tool refuses too
(docs/systems/rooms.md). A torch within 0.6 m of a wall's face is set on the face. The mark,
the ring's centre and the pool all stand on the foot. The reach ring is the shared ring stroke, drawn
only where the reach lands on floor or open ground seen over the stubs (`LightFloor.is_seen_over_cut`)
and never under the hint row: faint at rest and on
hover, the tint when picked or when the pointer is on its edge. A torch carried within 0.6 m of a room's wall face is set on the face (0.06 m off it, inside the field's
0.3 m near reach, so its own wall does not cut its pool) and its mark turns to the wall. Hover or pick
shows the light's reach as a ring on the ground. Escape or a right click during a hold drops it and
writes nothing; Escape with a light picked lets it go; Delete or the pane's button removes the picked
light; a right click never deletes.

A hold writes nothing until its release: each step calls `LightView.preview`, which sets that one
source in the field and moves its mark. The field rasters once a frame, for the newest step only, and
merges the overlapping rects a frame's steps dirty, so a texel is rastered once a frame. A texel skips
the occluder cut's nine-bin loop where every bin agrees (`LightPoolField.spans_of`). The release is one
edit, one history entry and one live op.

The hint row names what a press does here in key chips only: Click Place torch, Drag Move, Drag Resize,
Del Delete, Esc Let go or Cancel, Release Place or Drop.

## Tests

`tests/unit/test_light_records.gd`: the presets and the byte-for-byte round trip, the reader's
refusals, one history entry per edit with exact undo and redo, a peer receiving place, move and delete
as live ops, the field holding exactly the document's lights after each edit, a preview and an undo,
the wall snap, the radius clamp and the hint rows.

## Files

`utils/map/map_light_io.gd`, `utils/light/light_floor.gd`, `assets/light_tiles/`,
`assets/icons/ui/lantern.svg`, `scenes/states/authoring/light_editor.gd`, `light_brush.gd`,
`light_tool_pane.gd`, `tools/light_tool.gd`, `scenes/terrain/light_view.gd`, `light_marks.gd`.
