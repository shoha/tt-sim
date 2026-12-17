# Placed lights

The light sources an author places on a map: torches, lamps, hearths and shafts of daylight. Under an
enclosed mood the painted board lights its rooms with pools (`LightPoolField`, `painter.md` "Light pools
and enclosed moods") over a dim fixed key, so nothing is ever black; this page is where those pools'
sources come from: one record per light in the map document, the tool that places them, and the view
that sets them into the field and stands a mark at each.

## Current path

- One list per map, `MapDocument.lights`, saved as `lights.json` in `map.ttmap`. No switch.
- The pools are read only under an enclosed mood (`PaintedLook.pools_read`). Under an open-sky mood a
  placed light keeps its record and its mark and lays no pool; the tool says so in the hint row and never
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

The marks are stand-ins, built in code with flat unshaded tones: a torch is a dark post with a flame
(on a wall, a bracket out of the face, the flame at its end), a lamp a taller post with a glowing lantern
under a dark cap, a hearth a ring of dark stones round three flame tongues, a shaft a faint pale column
falling from above. A prop replaces `LightMarks.build`'s output and nothing else.

## The tool (`LightTool`, `LightBrush`, `LightToolPane`)

The pane holds four picture tiles (Torch, Lamp, Hearth, Daylight: each its pool drawn on a dark
floor) and Delete, enabled while a light is picked. What a press does is told by what lies under it:

- a light's mark (within 22 px of its light on screen, or 0.6 m of its foot on the ground): a click
  picks it, a drag moves it;
- the reach ring's edge of the picked or last hovered light: a drag sets its radius, clamped to the
  kind's bounds;
- empty ground or floor: place the chosen kind there; while the button is held the light follows the
  hand with its pool live, so the author sees it before letting go.

Over a drawn room the pointer meets its floor, not the rock in front of it (`LightBrush.hit_surface`).
A torch carried within 0.6 m of a room's wall face is set on the face (0.06 m off it, inside the field's
0.3 m near reach, so its own wall does not cut its pool) and its mark turns to the wall. Hover or pick
shows the light's reach as a ring on the ground. Escape or a right click during a hold drops it and
writes nothing; Escape with a light picked lets it go; Delete or the pane's button removes the picked
light; a right click never deletes.

A hold writes nothing until its release: each step calls `LightView.preview`, which sets that one
source in the field and moves its mark, so a step costs one source's raster at the next frame (measured
in the windowed job: 10 to 40 ms for a 4000 to 6000 texel rect, GDScript), and the release is one edit,
one history entry and one live op.

The hint row names what a press does here, one or two words a chip: Click Place torch, Drag Move, Drag
Resize, Del Remove, Esc Let go or Cancel, Release Place or Drop. Under an open-sky mood it adds one chip,
"Open sky: Lights show under an enclosed mood".

## Tests

`tests/unit/test_light_records.gd`: the presets and the byte-for-byte round trip, the reader's
refusals, one history entry per edit with exact undo and redo, a peer receiving place, move and delete
as live ops, the field holding exactly the document's lights after each edit, a preview and an undo,
the wall snap, the radius clamp and the hint rows.

## Files

`utils/map/map_light_io.gd`, `scenes/states/authoring/light_editor.gd`, `light_brush.gd`,
`light_tool_pane.gd`, `tools/light_tool.gd`, `scenes/terrain/light_view.gd`, `light_marks.gd`.
