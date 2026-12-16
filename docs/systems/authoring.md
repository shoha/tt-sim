# Authoring mode and brushes

The in-game state in which an author builds a new map or dresses an existing one, and the
brushes that edit the map document. The long form is
[../ARCHITECTURE.md](../ARCHITECTURE.md) "Authoring Flow" (its Brushes part for the tools) and
[../UI_SYSTEMS.md](../UI_SYSTEMS.md) "Authoring Mode"; the hub with decisions and open work is
[../MAP_AUTHORING.md](../MAP_AUTHORING.md). This doc holds the system's map and the rules the
code keeps (moved from `AGENTS.md` Key Conventions on 2026-10-09). A recipe for adding a tool
stays in `AGENTS.md` "Adding Features" ("New authoring tool").

## Map

| File | Class | Role |
|------|-------|------|
| `scenes/root.gd` | | The root state machine: `State.AUTHORING`, `request_authoring(level, return_to)` |
| `scenes/states/authoring/authoring_controller.gd` | `AuthoringController` | Owns the state: its own `LevelEnvironmentManager`, the load, `write_level()` |
| `scenes/states/playing/map_source_loader.gd` | `MapSourceLoader` | The load shared with `LevelPlayLoader`; `separate_props`, `install()` |
| `scenes/states/authoring/new_map_dialog.gd` | `NewMapDialog` | The new-map dialog |
| `utils/new_map.gd` | `NewMap` | Size, base surface from the biome, starting cover; `create_dressing` |
| `scenes/states/authoring/authoring_session.gd` | `AuthoringSession` | The dirty state |
| `scenes/states/authoring/authoring_autosave.gd` | `AuthoringAutosave` | The autosave slot; `job()` for a worker write |
| `scenes/states/authoring/authoring_saving.gd` | `AuthoringSaving` | Save and autosave on a worker: snapshot, coalescing, waits, errors; `write_level()` |
| `scenes/states/authoring/authoring_history.gd` | `AuthoringHistory` | The undo seam |
| `scenes/states/authoring/authoring_tokens.gd` | `AuthoringTokens` | The level's tokens, spawned as play does, saved back as placements |
| `utils/token_grounding.gd` | `TokenGrounding` | Sets saved tokens down on ground that moved (authoring and play load) |
| `scenes/states/authoring/tool_registry.gd` | `ToolRegistry` | Every map tool in rail order; the panel, the controller and F1 help read it |
| `scenes/states/authoring/tools/tool_descriptor.gd` | `ToolDescriptor` | One tool's declaration and its hooks; `BiomeTool` ... `BridgeTool` beside it |
| `scenes/states/authoring/authoring_panel.gd` | `AuthoringPanel` | The tool drawer: rail, panes, the session footer, Escape |
| `scenes/states/authoring/authoring_hubs.gd` | `AuthoringHubs` | The rail's navigation for the panel: which pane a rail press, a tool key or a pane's button shows, the hubs' top tabs and the title row |
| `scenes/states/authoring/authoring_paint_tiles.gd` | `AuthoringPaintTiles` | The Paint pane's tiles for the panel: swatches, the map's path order, the one selection across groups, the paint slot limits |
| `scenes/states/authoring/brush_tool.gd` | `BrushTool` | The host every tool's gestures share: pointer, ground ray, size, dab stroke, `decide()`; dispatches to the tool's mode |
| `scenes/states/authoring/brush_mode.gd` | `BrushMode` | One tool's gestures and cursor; `BiomeBrush`, `ThinBrush`, `PlaceBrush`, `SculptBrush` (`sculpt_op()`), `PaintBrush`, `WaterBrush`, `BridgeBrush` beside it |
| `scenes/states/authoring/brush_cursor.gd` | `BrushCursor` | The cursor overlay and the ring every mode can draw |
| `scenes/states/authoring/authoring_editor.gd` | `AuthoringEditor` | One per opened map; owns the edits |
| `scenes/states/authoring/height_editor.gd` | `HeightEditor` | `AuthoringEditor.heights`: sculpt strokes and the height work they, water edits and live edits share |
| `utils/live_edit_codec.gd`, `utils/live_edit_reader.gd` | `LiveEditCodec`, `LiveEditReader` | Live edits: a history entry's redo or undo side as bytes, the decode checks, the peer's queue, chunks and the sender's pacing |
| `scenes/states/playing/live_edits.gd` | `LiveEdits` | A table's live edits on every peer: the play-side editor, the op log, sending (GM) and catching up (clients) |
| `utils/mask_stroke.gd`, `utils/mask_brush.gd` | `MaskStroke`, `MaskBrush` | Mask strokes and their pure rules |
| `utils/surface_stroke.gd` | `SurfaceStroke` | The Paint tool's stroke |
| `utils/height_brush.gd` | `HeightBrush` | Sculpt rules: `tier_target_level`, `tier_goal()` |
| `utils/base_scatter_eraser.gd` | `BaseScatterEraser` | A dressed GLB's own scatter, re-filtered live |
| `utils/prop_rows.gd` | `PropRows` | Prop rows in `AuthoredProps` |
| `utils/scatter_shrink.gd` | `ScatterShrink` | Removed scatter shrinks out |

## Model

- `Root.State.AUTHORING` is appended to the state enum and is offline only:
  `Root.request_authoring(level, return_to)` is the one entry, refused while networked. It
  builds or dresses a map inside the real `GameMap` (`setup_authoring()`: GameplayMenu hidden
  and disabled; token drag stays on while no brush is active).
- Authoring is a faithful preview of play (2026-10-09; there is no "Try" step). The level's
  tokens spawn as play spawns them (`AuthoringTokens`: models preloaded, then
  `BoardTokenFactory.create_from_placement_async` into the same DragController), so occlusion
  fade, drag landing, the float rule and grid snap come from `GameMap` as in play. A move,
  turn or resize is one `AuthoringHistory` entry and marks the session unsaved; a save
  copies every token back into its placement (`write_placements`). Authoring adds and
  removes no tokens. F3 opens play's `PerformanceOverlay` and `DebugRenderToggles`
  (`AuthoringController.setup`; log rows are tagged map "unknown").
- Tokens follow their ground (`TokenGrounding`): a token that no longer stands where a drop
  at its spot would land (ground sculpted, carved or filled under it, a dressed GLB
  re-exported) is set straight down there, from its own top, or from above the map when
  raised ground buried it. Authoring re-grounds after each edit settles (one physics frame
  on) and before each save; a play-time load re-grounds every placement as it spawns
  (`LevelPlayLoader`, before tracking, so GameState and peers get the grounded position).
  The bulky village props (crate stack, hay stack, barrel, woodpile, cart, wagon) have a standing
  surface (`PropStand`, villages.md 3f), so a token on one stays on it; the other props have no
  collision, and a token inside one stays there (authoring shows it).
- Save equals reload. `ScatterGenerator` snaps the rows it generates to the saved precision
  (`MapDocumentIO.snap_rows`, `ROW_STEP` 2^-10 m, an exact float32 grid since format 4), as
  do the hand-placed prop producers (`PropRows`, `GroundSnap`, `RockKeep.kept_row`), so a
  regenerated cell and the same cell read back are bit-equal. A save replans the ground layers from scratch when the session's
  plan ran out of slots (`AuthoredTerrain.replan_ground_layers`), as every load plans.
  `test_authoring_save_reload.gd` edits through `AuthoringEditor` (sculpt, Paint, a biome
  stroke, a prop), saves, reloads through `MapSourceLoader` and compares every
  `MapFingerprint` key; the fingerprint sorts each asset's rows, since play merges props
  into the scatter node.
- `AuthoringController` (`scenes/states/authoring/`) owns its own `LevelEnvironmentManager`,
  loads through `MapSourceLoader` (shared with `LevelPlayLoader`; `separate_props` keeps props
  in `AuthoredProps`) and `MapSourceLoader.install()`, and treats the `MapDocument` as the
  source of truth: rows are copied back from the AuthoredScatter nodes before each write.
- New maps come from `NewMapDialog` + `NewMap` (size, base surface from the biome, starting
  cover). A GLB-only level opens as a dressing layer (`NewMap.create_dressing`).
- Save writes `map.ttmap` first, then `level.json`, then the thumbnail. Dirty is
  `AuthoringSession` (revision counters). Autosave is `AuthoringAutosave` (`_autosave/map.ttmap` +
  `map_level.json`, both replaced atomically, the level after the document). The undo seam is
  `AuthoringHistory` (`record({label, undo, redo, bytes})`, capped at 100 entries and 64 MB).
- Saves run on a worker (2026-11-09, perfaudit card authsave; `AuthoringSaving`, a child of the
  controller, which is its duck-typed host). Save and the 30 s autosave sync the scene into the
  document, freeze it (`MapDocumentSnapshot.capture`, about 0.3 ms) with the session's revision
  and hand it to a `MapDocumentWriter` task; the frame pays the scene sync and the capture (1.3 /
  3.4 / 7.9 ms at 100 / 200 / 320 ft, where the whole write was 46 / 163 / 441 ms). A stroke during
  the write belongs to the next save: `mark_saved(at)` and `mark_autosaved(at)` record the
  snapshot's revision, so the session stays dirty. One write at a time: autosave ticks during a
  write or a save run once afterwards if still needed; Save pressed during a save makes it go round
  once more (every caller gets the last result); a Save during an autosave waits for it. The
  manual save and save-and-leave await their write (a "Saving" toast after 0.4 s);
  `discard_autosave()` (Discard and leave) and `teardown()` block on a write in flight, so a late
  autosave never lands after its discard, and freeing the writer at quit blocks too. A worker
  error comes back in the job: the manual save shows "The map could not be saved." with the reason
  as a warning; a failed autosave shows one warning toast until one succeeds. Synchronous
  `AuthoringController.write_level()` stays for render jobs and tests.
- One camera model (`MapViewFit`, 2026-10-09), owned by `AuthoringController` and
  `LevelPlayController` alike: zoom-out reaches the whole map, never less than 20
  (`GameMap.set_zoom_limits`, `fit_zoom_for_extent`, margin 1.08, 12 m of canopy above the
  highest ground); an authored map without a GLB pans within its own extent; every frame the
  near plane follows the highest ground and the sun's shadow distance follows the view
  (`LevelEnvironmentManager.fit_shadow_distance_to_view`). The extent is the document's, or a
  Blender map's mesh bounds when it has none. Authoring refits when a sculpt moved the ground's
  range, play when the GM changes the map scale. Play at whole-map zoom measured 11.2 to 14.5
  ms GPU median from 200 to 400 ft maps (size_probe, 2026-10-09).
- Packed arrays are shared by reference in GDScript: duplicate before handing one to a worker
  or keeping it for undo ([../CONVENTIONS.md](../CONVENTIONS.md) Threading Gotchas).

## Authoring

- `BrushTool` (created by `GameMap.setup_brush_tool()`) hosts the gestures; its input table is
  the pure `BrushTool.decide()`, and each tool's own gestures are its `BrushMode` (Tools
  below).
- `AuthoringEditor` (one per opened map) owns the edits. `MaskStroke` writes the document's
  masks, with its rules in the pure `MaskBrush`: `(1 - t^2)^2` falloff, exposure
  `1 - exp(-3 w s)` toward the target, the biome replacement contest, and the erase mask's
  thin-then-erase noise rule.
- `flush()`, once per frame, sends the changed sample rectangle to
  `AuthoredTerrain.update_biome_region()`, `AuthoredScatter.request_region()` and
  `BaseScatterEraser.refresh()` (a dressed GLB's own scatter, re-filtered live with the
  loader's rule).
- Props are `PropRows` rows in `AuthoredProps`.
- History stores per-block (40 x 40 samples) ZSTD mask diffs and per-cell prop rows, never
  whole documents.
- Removed scatter shrinks out (`ScatterShrink`).
- The Paint tool's mode is `PaintBrush`:
  `AuthoringEditor.begin_surface_stroke(surface, erase)` runs a `SurfaceStroke` (the
  MaskStroke pattern on `MapDocument.surface_weights`, the format 2 entries of
  [map_document.md](map_document.md) "Painted surfaces": slot claim through `ensure_surface()`,
  a fifth surface over a sample dropping its weakest entry, trailing empty slots trimmed at
  stroke end, per-block diffs), blits the ground per frame,
  and regenerates scatter at stroke end only for built or cliff-role surfaces.
- The Sculpt tool's mode is `SculptBrush`: the press's operation is the pure
  `SculptBrush.sculpt_op(tile, ctrl, shift)`; Tier's target is `AuthoringEditor.tier_target()`
  (a whole tier, `HeightBrush.tier_target_level`) and its cliff profile `HeightBrush.tier_goal()`
  (tops exactly on `k * tier_height_m`). Height edits and their refresh calls are in
  [authored_terrain.md](authored_terrain.md). `HeightEditor` (`AuthoringEditor.heights`, split
  out like `WaterEditor` and `CrossingEditor`) runs the strokes and owns the
  height work: chunks within `TERRAIN_BUDGET_USEC` (4 ms) and plant and prop snapping within
  `SNAP_BUDGET_USEC` (2.5 ms) a frame, the collision, rock keeping, the regeneration;
  `AuthoringEditor`'s height entry points (`begin_height_stroke`, `has_height_work`,
  `step_height_work`, `finish_height_work`) forward to it. A sculpt diff carries the samples
  it changed (`HeightStroke.finish`, "changed"), and undo and redo redo only those, not the
  diff's whole 40-sample blocks (a block reaching the grid's edge also refreshed the skirt).

## Tools

- Rail and hubs (2026-11-16, card ui-authoring3): the registry still holds twelve descriptors, but
  only seven are on the rail (`on_rail`; `ToolRegistry.rail_tools`): Biome (B), Place (P), Sculpt
  (T), Paint (K), Water (H), Build (U), Fire (F); the letters are the only keys (the digit binding
  went in ui-authoring5). Add and Thin / Clear are the tabs of Place, Bridge a tab of
  Water (Crossing), Wall, Structure and Village are tabs of Build (a hub with no brush of its
  own, `BuildTool`). A tab is a `hub` / `tabs` entry on the descriptor; `AuthoringPanel` shows the
  hub's `SegmentedTabs` over the tab tool's pane, and a tab selects its brush exactly as its rail
  item did, so `tool_selected`, `BrushTool.mode_for` and every tool id are unchanged. The play
  context's Events pane is unchanged. Details: `docs/UI_SYSTEMS.md` "Map building chrome".
- One registry (2026-10-09): `ToolRegistry` lists one `ToolDescriptor` per tool, in rail
  order (Biome, Thin / Clear, Place, Sculpt, Paint, Water, Bridge), and nothing else lists
  tools. `AuthoringPanel` builds its rail items (`ToolRegistry.rail_items`) and one pane per
  tool from it; `AuthoringController._select_tool` goes through it (and hands the brush the
  descriptor, `BrushTool.use_tool`); the F1 help overlay puts each tool's rows between the
  shared Map building rows.
- A descriptor declares the id, label (rail tooltip and pane title), summary (pane caption
  and help row), rail icon, an optional shortcut (a bare `Key`; none of the seven has one,
  so a key is still free to give), its `brush_mode` (the `BrushMode` class its gestures run
  in), its own help rows, an unavailable tooltip, and its contexts
  (`ToolDescriptor.AUTHORING`, `PLAY`; every query takes one). Play lists Biome, Thin /
  Clear, Sculpt, Paint, Fire, Water and Bridge, the GM's Events pane (see "Live edits"); Place
  is authoring's alone. `works_on(editor)` is the map half of `can_select`, asked of an editor
  alone, so play asks it of the live editor.
  A tool whose pane sets what its mode paints has a static `of(brush)` returning that mode,
  typed (`SculptTool.of(brush).tile`, `WaterTool.of(brush).depth`).
- Hooks, which read the controller's public state only: `can_select` refuses a pick the open
  map cannot take (Sculpt, Paint: the document's own ground; Water, Bridge:
  `WaterTool.has_water_work`), `armed` leaves the brush put down while it has nothing to
  work with (Biome before a biome is picked, Paint without a surface), `prepare` warms what
  the first stroke would wait on (Paint's textures, Water's falls and flow materials,
  Bridge's crossings), and `refresh` sets the rail item's state after the map opens and after
  every edit, undo and redo (`_refresh_tools`).
- Panes: the seven tools' panes are `AuthoringPanel`'s own (`_build_pane`: five inline, plus
  `WaterToolPane` and `BridgeToolPane`, whose signals the panel relays to the controller). A
  new tool returns its pane class from `build_pane` and wires it in `connect_pane`, so it
  edits neither hub.
- Gestures (2026-10-10): `BrushTool` is a host that knows no tool by name. It keeps the
  pointer and its ground ray, the press and its modifiers, the brush size and flow, and the
  dab stroke with its dwell gain, and routes the current tool's press, frames, release,
  cancel, size step, target removal and cursor to its `BrushMode`. `BrushTool.mode_for`
  makes one mode per tool and keeps it, so a tile picked survives switching tools.
- A mode's hooks (`brush_mode.gd` has the contract): `press` returns true when it began an
  editor stroke the host is to dab (Biome, Thin, Sculpt, Paint, a pond or a water erase);
  otherwise the mode does its own work in `frame`, `end` and `cancel` (Place's prop,
  Water's river line, Bridge's line). `step` is the Shift+wheel and bracket gesture,
  `picks` / `has_target` / `remove_target` the Place-style target under the pointer,
  `sees_crossings` lets the ray pick crossings (Bridge), `fades` and `fade_focus` the canopy
  fade, `min_radius` and `stroke_radius` the ring's size, `hit_past_edge` a mode's own ground
  past the map edge (a river). A refused press or release emits the host's one `refused`
  signal with the reason, which the controller toasts.
- Cursor: `draw_cursor(brush, cursor)` draws on `BrushCursor`'s overlay; the default is the
  conformed ring (`BrushCursor.draw_ring`, in `cursor_tint` with `cursor_text` under it).
  Sculpt conforms it to the document's heights every frame, Water draws its previews under
  it, and Place and Bridge draw cursors of their own.
- Shapes (card F5, 2026-10-18): a mode with a line shape and an area shape (`has_shapes`:
  Water's River / Pond, Fire's Line / Area) switches on Tab. `BrushTool.decide` maps a bare
  Tab with no press held to `Action.SHAPE` (mid-press it is swallowed; with a modifier it is
  focus navigation's), the brush calls `toggle_shape` and emits `shape_toggled`, and the panes
  follow without re-emitting (`select_shape`; the controller for Water, `FireTool.connect_pane`
  for Fire, `PlayEvents` in play, which also redraws the hint bar). GameMap's `_input` reaches
  the brush before GUI focus navigation, so the handled Tab never moves focus; the room drawer,
  whose `_input` runs first at a table, counts `BrushTool.takes_tab()` as busy, so a two-shape
  brush's Tab is never the drawer's. Every such pane builds its Shape field with
  `ShapeField.build` (`scenes/ui/primitives/shape_field.gd`: captioned "Shape", two tiles at
  64x56, the line shape first with the river's `ripple` icon, the area second with the pond's
  `circle-dashed`). The hint bar (`PlayEvents.hints_for(tool, sculpt, shape)`) gives Tab the
  slot the other brushes give Ctrl and names the shape it switches to ("Tab Line", "Tab Pond");
  the pane's gesture line says what Ctrl does. `InputProfile` label `brush_shape`; one Help row.
- The line tool (card F5e, 2026-10-18; user: "let's be sure that all of the shapes and
  iconography are consistent with the river tool"): Water's River and Fire's Line are one
  line tool in two tints, built from two shared parts so they cannot drift.
  `LineGesture` (`line_gesture.gd`) is what both do while a line is drawn: the press begins it,
  each frame records the pointer a capture spacing from the last point (0.6 m, or 0.6
  half-widths for a wide line; `StrokePath`), the release's line is the recorded points ended
  at the pointer and Chaikin-smoothed, the preview draws that same line out to the pointer,
  a release under 2 m makes nothing, Esc or RMB drops the line with the tool still armed, and
  the chip reads "<shape>  <setting>  N <unit>" ("River  Waist  40 ft", "Line of fire  Blaze
  40 ft"; an erase "<erase>  N <unit>", "Put out fire  40 ft", "Erase water  40 ft" with N
  the length of the rivers it will remove; the label alone at rest). What the
  release does is each mode's own (`WaterBrush.carve`, `FireBrush.lay_line`). `LineRibbon`
  (`line_ribbon.gd`) is the preview: a band at the line's width with round caps, one closed
  edge (2.5 px) over an ink outline on a soft glow, chalk chevrons on ink every 2.5 m (one
  glyph at any zoom: their strokes scale with their size on screen, and closer in than the
  reference zoom 22 a chevron keeps that zoom's size and weight, `LineRibbon.CHEVRON_PX` across
  in a 720 px view, scaled to the view's height, F5g), the fill
  on the cursor's premultiplied glow layer (`BrushCursor.glow_item`, `LineRibbon.lit_fill`),
  every color in the scene's light (0.75 of itself under a sun 6 degrees or more below the
  horizon, full from the horizon up). The river and the fire line are one look in two hues
  (card F5h; user, 2026-10-18): each passes only its hue (`LineRibbon.TINT_KEYS`: the river's
  `WaterBrush.RIBBON_HUE` lake with a light lake glow, the fire's `FireBrush.LAY_HUE` persimmon
  with an ember glow) over one of `LineRibbon.FILLS`, the same for both (`LineRibbon.lay_style`;
  `fill` on each brush, `"rails"` by default): `rails` is card F5d's variant C, the coverage
  high at both edges, lit (gain 1.7), held out to 0.62 radii and falling to clear within 0.08
  radii, so the hue stays solid and the ground shows unmixed down the middle; `even` is the
  river's old even translucent band, faint upstream. Every line is the brush ring's stroke
  (`BrushCursor.ring_strokes`: the color 2.5 px over INK at 0.85 and 5.5 px on a glow of
  it), the edge and the chevrons, lay and erase alike. Both erases pass the one
  `LineRibbon.ERASE_STYLE`: the erase salmon (`BrushCursor.CLEAR_TINT`, #FFB6A8 since F5h, 3:1
  on its ink over flames, ash, night water and bright grass) on the edge, glow and chevrons,
  every weight the lay's, full color at night as the erase ring, and no wash, so what goes
  shows through untouched (a wash at half
  coverage hid the water and grayed the flames to mud, F5f; even at 0.08 to 0.14 a salmon wash
  pulled the river's blue toward gray and a light lake cooled the flames, F5g). The pane's Shape tiles
  (`ShapeField`), their icons and the hint
  bar's keys ("Draw a river" / "Draw a line of fire", Tab naming the other shape, Width) read
  alike. Comparison job: `firefeat_line_tool`.
- Modes reach the editor and the host only, never `AuthoringController`, so a play-side host
  (the GM's Events pane over `LiveEdits.editor`) can run the same modes. A new tool with
  gestures adds its `BrushMode` subclass beside `water_brush.gd` and names it in its
  descriptor; it edits no brush code.
- Fire (2026-10-11, card F1; design `docs/plans/2026-10-11-fire-features/design.md`): the
  first tool added through the registry alone. `FireTool` (rail after Paint, Tabler
  `campfire` icon; the document's own ground, as Paint; a play brush too since card F2,
  2026-10-16, see "Live edits"),
  `FireBrush` (two shapes since card F5, 2026-10-18: Area paints with Paint's falloff and
  dwell; Line is the line tool the river is, see "The line tool" below, in the fire line's
  hue `FireBrush.LAY_HUE`) at the width its fire will stand in, which the ring
  shows too (`FireBrush.line_reach`: where the soft falloff's mask passes the flames band,
  about 0.73 of the brush radius at Blaze and full strength, 0.81 at strength 2), and on
  release lays it with `FireBrush.lay_line`: resampled every 0.25 brush radii and dabbed as
  capsules at 0.22 s per segment (times the flow), so the exposure per meter, and the mask,
  do not depend on the drawing speed (center about 97 % of the intensity); a release under
  2 m lays nothing, Esc or RMB drops the line), `FireToolPane` (the Shape field, Embers 96,
  Flames 176, Blaze 255, and the panel's `build_advanced` rows), and `FireEditor` behind
  `AuthoringEditor.begin_fire_stroke(target, erase)`. A lay is a `MaskStroke` in
  `MaskBrush.FIRE` writing only `fire_mask`; its dabs are recorded, and at release they are
  replayed inside one history group, so one entry "Lay fire" holds three parts: the fire,
  the burnt forest biome (`FireSweep.plan_for`) painted only over forest (`MaskStroke.only_slots`
  from `FireEditor.forest_slots`: biomes with at least 0.04 trees per square meter, never the
  burnt biome itself), and ash at 1.1x the radius (fallback `dirt_peat`). A part with nothing
  to change is left out; ash refused (every paint slot holds paint) still lays the fire. Ctrl
  puts fire out: one plain entry "Put out fire", the ash and snags stay. The ash burns away
  the small plants under it (user, 2026-10-11): `ScatterGround` reads painted ash
  (`SCORCHED_SURFACES`) through Paint's paved response, as built paint, but clears only ground
  cover, tall cover and shrubs (`ScatterGround.scorches`): rocks and trees stay, and the burnt
  forest's charred species (`CHARRED_KEYS`) live on it. So the clearing has the ash's
  footprint (1.1x the fire's radius, its faint rim keeping plants), is undone with the ash
  part, and putting fire out brings nothing back. Start a fire's ash clears the same way. The burnt-biome and
  ash parts mirror `TerrainEvents._burn` (which is not called: its dabs are one circle, these
  follow the stroke). `FireField` draws the mask on every peer from the document: round 6's
  fewer, bigger fires drawn from the shipped fire book, dark char with a soft pool of light under
  each fire, a plume from the smoke book over the largest blazes and short lights at dusk and
  night; its plan, stroke path, books, shaders and numbers are in [fire.md](fire.md). It is
  refreshed by `AuthoringEditor.refresh_fire`, which `apply_mask_diff` calls for any diff that
  writes `fire_mask` (the fire part records through it as every mask stroke does; a diff of
  `fire_mask` alone regenerates no scatter), so a stroke, an undo, a redo and a live op take one
  path. The refresh's re-plan runs on a worker (`FireField.use_worker`, which the authoring and
  play-time editors set, as they do the water's) and lands on a later frame: a 4 m dab's fires
  appear about 0.17 s after it (fire.md "The stroke path"). Arming the tool asks for the fire
  book (`FireLook.request_book`), so the first stroke's fires have their drawings. Render jobs
  `tools/render_jobs/jobs/fire_mask.json`, and for the look `firefeat_build`, `firefeat_look`
  and `firefeat_cleanup` (JOBS.md).

## Live edits

The GM's terrain events during play (a bridge collapsing, a forest falling, fire, biome and
terrain changes with the authoring brushes; user decision, 2026-10-09) replicate as one side
of authoring history entries. The codec, the apply side and the transport exist
(2026-10-09), and the GM's UI, the Events pane, with its first two presets (2026-10-10).
Probe and numbers:
`docs/plans/2026-10-09-v0.2-evaluation/probes/live_edits_probe.md` (gitignored). Transport:
[../NETWORKING.md](../NETWORKING.md) "Live map edits".

- **The Events pane** (`EventsPane`, `PlayEvents`, `scenes/states/playing/events/`): the
  Visuals drawer's last rail item (wand), so the GM's alone. It lists the play brushes
  (`ToolRegistry.tools(PLAY)`) as toggling tiles, then the picked brush's controls built from
  the authoring panes' parts (Sculpt's shape tiles, the palette biome and surface tiles,
  `FireToolPane` (its Embers, Flames and Blaze tiles), `WaterToolPane` and `BridgeToolPane`
  with their headers hidden, one Advanced foldout with size and strength); the presets with spectacle (Drop bridge, Topple trees, Start a fire)
  take a field headed "Happenings" (`EventPresets.HEADING`), one row of three, above the
  brushes. The
  picked tool's controls stand directly under its own field (`show_tool` moves them), and a
  preset put away takes its line and Advanced with it (`PlayEvents` forgets the pick), so the
  pane is as fresh. The look's foot (Revert look, Save look) steps out under it. A map
  that takes no live edits says why in the pane (`PlayEvents.refusal_for`: a player, a Blender
  map without a document, the table still setting out, a client's side); a brush the map
  cannot take is a disabled tile with its descriptor's unavailable tooltip (set through
  `TileRow.set_tile_tooltip`, so a refit on the drawer opening keeps it).
- **Arming** (`PlayEvents`): a pick arms GameMap's own `BrushTool` (`setup_brush_tool`, made
  on first use) with `editor` the live editor and the level's units, the mode set from the
  pane as `AuthoringController` sets it. The brush's tile again, Esc or a right click puts it
  away; Biome waits for a biome, and Paint takes the surface its pane opens on. While it is
  out its keys lead the hint bar (`PlayEvents.hints_for`, at most five, one line at 720p with
  the drawer open: the gestures, then for every brush `[ ]` Size or Width, Ctrl+Z Undo and Esc
  "Put away Sculpt", which names it), token drag and the right-button pan are off (GameMap's
  modal-tool rules), Ctrl+Z and Ctrl+Y undo and redo through `live_edits.history` (GameMap
  leaves Ctrl+Z to the brush's owner while one is out; their toasts read "Raise undone"), and
  an edit that changed a lot (`PlayEvents.is_large`: a river, pond or crossing edit, or a
  stroke whose entry holds 12 KB or more; one 4 m mound is about 4 KB, a 9 m Clear sweep 15
  KB) offers Undo in a toast while it is still the newest entry (`AuthoringHistory.is_newest`):
  "Cleared for everyone at the table" (`PlayEvents.done_phrase`; a large Fire lay's reads "Fire
  laid for everyone at the table", `DONE_PHRASES`), one line at 720p (a toast
  hugs its line, up to 360 px, 520 with an action, `ToastContainer.ACTION_MAX_WIDTH`). A click
  that never leaves its spot (within `DWELL_RADIUS`) gets at least `PLAY_CLICK_SECONDS` (0.6 s)
  of exposure, topped up when the stroke ends (`BrushTool.min_stroke_seconds`, set on a pick
  and cleared when the brush is put away; authoring keeps `CLICK_SECONDS`), so a GM's quick
  Sculpt click raises a visible mound (over 0.12 m at radius 4; `CLICK_SECONDS` alone gives
  about 0.05 m).
- **Presets with spectacle** (`EventPresets`, play-only `ToolDescriptor`s outside
  `ToolRegistry`; `CollapseMode`, `ToppleMode`, BrushModes with a `fired(event)` signal). Tile
  labels say what the cursor pills say, and the icons show the break (`bridge-broken`,
  `tree-falling`) so no preset repeats a brush's picture. Both events undo, so both cursors
  wear one warm ochre (`ToppleMode.TINT`, `ThemeColors.OCHRE_LIGHT`; madder is the danger
  confirm's alone). Drop bridge outlines the deck under the pointer, with a thin chalk edge
  0.1 m inside the ochre (`CollapseMode.EDGE`: the ochre alone vanished over a sunlit plank
  deck) and "Drop bridge" in a chip under the outline's lowest point
  (`BrushCursor.draw_readout`, as Topple's), and fires on a click; it is a disabled tile on a
  map with no deck crossing (`PlayEvents.has_bridge`; tooltip
  `EventPresets.NO_BRIDGE_TOOLTIP`, and the caption "No bridge on this map" under the preset
  tiles, `EventsPane.preset_note`, since a disabled tile alone read as one at rest), and
  stepping stones or a ford draw the small ring in chalk_soft (`CollapseMode.REFUSED_TINT`:
  nothing happens there, so not the "do" ochre), say "Only a bridge falls" and refuse a click.
  Topple trees fires on a click within its ring ("Topple trees"; a drag widens the ring,
  Advanced shows its size alone) and marks each tree that will fall with a small ochre spot
  on the ground at its foot, inside the ring (`ToppleMode.base_marks`: exactly
  `ForestFall.trees_near`, each spot 3 % of its tree's height in radius and 9 to 36 px
  across, searched again when the ring moves 0.3 m or every 0.5 s; a blaze across the trunk
  before it floated over undergrowth where no trunk showed); a spot with no tree is refused by
  toast (`TerrainEvents.NO_TREES`). The cursor pills and the brush readouts are glass chips
  (`MapOverlayUtils.draw_chip`: the hint bar's Chip, chalk caption 14). Hint rows: Drop bridge
  Click, Ctrl+Z, Esc "Put away"; Topple trees Click, Drag "Wider stand", `[ ]`, Ctrl+Z, Esc
  "Put away" (the first key names the preset). Start a fire (`IgniteMode`, a ToppleMode:
  the same ring, click and drag; icon Tabler `flame`) draws the ochre ring with "Start a
  fire" and no marks (the whole forest in the ring burns); where no tree stands in the ring
  (the burnt forest's own snags do not count, `FireSweep.burnable`) the ring is chalk_soft
  with "Only a forest burns" (`IgniteMode.ring_look`) and a release is refused through the
  brush's `refused` (`TerrainEvents.NO_FOREST`). Start a fire has two shapes, Tab switching
  them (card F6; `IgniteMode.Shape`, the pane's Shape field through `ShapeField`, Path first,
  Circle the default): Circle is the ring above; Path draws the line the fire runs along
  through the line tools' `LineGesture` and `LineRibbon` (`IgniteMode.lay_style`: `PATH_HUE`,
  `ThemeColors.AMBER_DEEP` on its ring's light ochre glow, every other key the river's and
  the fire line's; a deep tint because the rails lift their tint 1.36 to 1.53 times, where
  ochre itself clipped to lemon, card F6b; amber is the user's pick, 2026-10-19, of card
  F6c's three in `IgniteMode.PATH_HUES`: A `OCHRE_DEEP` merged with the golden meadow and
  read lightest of the line tools, B `OCHRE_DEEPER` read olive by day and bronze at night), its
  half-width the brush size within 1-6 m (`path_radius`; Advanced reads Width), drawn as one
  ribbon (`IgniteMode.path_style`) whose stretches follow what a release does there
  (`IgniteMode.Stretch`, `FirePath.forest_spans` of the live line, refreshed every 200 ms):
  the forest spans, where trees catch, in the full rails; the ground between them, where only
  the ground burns, the same with the rails narrowed (LineRibbon's `quiet_spans` in
  `QUIET_PROFILE`, the rails easing in and out over one half-width along the arc,
  `LineRibbon.quiet_at`, so the change is a soft narrowing, never a notch, card F6c);
  a line with no forest anywhere along it in chalk_soft with no fill, ring and all, as the
  refused circle (no start mark: the chevrons say which way it runs), and the chip
  "Fire along a path", "Fire along a path  48 ft" while drawn, "Longest fire path" at 64 m,
  "Only a forest burns" while no forest stands along it. At rest the ring at the half-width
  alone, as the River's and the Line of fire's (the chip's words tell the shapes apart; the
  dash across it read as a no-entry sign, card F6c). Esc or a right click drops the line and stays armed; a release under
  2 m says "Draw the fire's path"; one with no forest along it `NO_FOREST_PATH`. Hint rows:
  Circle Click "Start a fire", Tab "Path", Drag "Wider fire", Ctrl+Z, Esc; Path Left-drag
  "Draw a fire path", Tab "Circle", `[ ]` "Width", Ctrl+Z, Esc. A fired event goes to
  `TerrainEvents.start`;
  the drawer steps aside as it starts (`stroke_started`) and the preset stays armed for the
  next one, until Drop bridge has no bridge left and puts itself away.
- **Terrain events** (`TerrainEvent`, `utils/terrain_event.gd`; `TerrainEvents`,
  `scenes/states/playing/events/terrain_events.gd`, a child of `LiveEdits` made in
  `LiveEdits.create`, `LiveEdits.events`): an event is a few parameters (kind, table key,
  center, radius or crossing id, duration, the host's lead, a seed; 32 bytes, and a fire along
  a path its points after them, 32 + 8n up to 544; NETWORKING.md), never document state. A
  path fire (`FireSweep`'s path flavor, `FirePath`) burns the trees within its half-width,
  each catching as the front reaches its arc (length / 12 m/s held to 1.0-3.5 s; the event
  lasts that plus 2 s), at most 96 animated spread along it; the ground fire runs along the
  arc (`GroundBurn.setup_path`); its change paints the burnt biome only over the forest spans
  and the ash along the whole path, as capsules whose seconds are shared out
  (`FirePath.capsule_seconds`) so the center line and the rim match a circle's. The GM's side checks it (`refusal_for`: at most `MAX_ACTIVE` 4 at once, the bridge
  still there and not already falling, a tree in the circle), stamps the table key and the
  lead (0.1 s hosting, 0 solo), broadcasts it (NETWORKING.md "Live map edits") and plays it
  after the lead; a client plays it on receipt. One clock, `advance(delta)` (`_process`, tests
  and the render probe call it). Once the motion has played, the GM's side makes the change on
  the live editor as one history entry labeled as its tile, "Drop bridge" or "Topple trees"
  (`TerrainEvents.label_for`, `EventPresets.for_kind`; so Ctrl+Z says "Topple trees undone"),
  with `entry.preset` its kind (`_on_recorded` is connected before PlayEvents hears the
  history, so the label is set first): the crossing removed (`crossings.remove`), or one CLEAR
  dab of 2 s at 1.3x the radius (99.8 % of the density at the fall's radius), or for a fire
  ("Start a fire", 4 s) a group of two strokes (`TerrainEvents._burn`,
  `AuthoringHistory.begin_group`/`end_group`: one entry whose `parts` redo in order and undo
  in reverse): the burnt biome painted over the forest (one dab at 1.2x the radius for 3 s:
  MaskStroke's contest hands the ground to it out to about the radius and thins the forest
  past it), then ash laid over it (one Paint dab at 1.25x for 2.5 s), as
  ASSET_PIPELINE.md "Fire" says (`FireSweep.plan_for`: the palette biome whose `biome` is
  `burnt_forest`, else a Clear as a fall's, which a map with a full biome list gets too; the
  surface `ash`, else `dirt_peat`, else none). LiveEdits sends an entry as its ops
  (`LiveEditCodec.ops_of`: one, or one per part, reversed for an undo), so a late joiner gets
  only the ops (a fire's two) and an undo restores the map without replaying anything. A fire
  or a fall refuses a circle where either is already under way, and a fire one with no tree
  but the burnt forest's snags. The GM's toast for the entry always offers Undo
  (`PlayEvents.PRESET_DONE`: "The bridge fell for everyone at the table", "The trees fell
  ...", "The forest burned ..."); a client's side shows its players a chip without Undo as
  the event starts playing (`TerrainEvents.show_notice`, `NOTICES`: "The bridge fell", "Trees
  fell in the forest", "A fire swept through the forest", 5 s; UI_TASTE G13, G14). Each wears
  the event's own icon (`icon_for`: `bridge-broken`, `tree-falling`, `flame`) in the info
  tint. An effect stays, drawing nothing, until
  its change lands (the crossing node freed, every held cell's scatter rebuilt) or
  `RELEASE_AFTER_S` (8 s), then lets go of what it hid (`release()`).
- **The effects** (`scenes/states/playing/events/`), bounded so a frame only sets transforms:
  `BridgeCollapse` cuts the crossing node's own meshes into at most 10 pieces by triangle
  centroid along the span (index-only per piece, sharing the vertex arrays and materials; the
  cut runs once), hides the crossing, shudders it 0.35 s, breaks it from the middle out over
  0.55 s, tips and drops each piece under gravity, throws spray where a piece meets the water
  (`WaterGeometry.level_at`), and sinks and shrinks the pieces in the last 0.3 s (2.2 s).
  `ForestFall` finds the drawn trees from AuthoredScatter's public API (`trees_near`:
  `cell_rows`, `get_cell_node`, `get_growing_nodes`, `row_keys`,
  `ScatterRows.instance_order`, the node's `visible_instance_count`), hides up to 48 instances
  by a zero-scale transform in their chunk and animates stand-in MultiMeshes of the same
  meshes: a ripple from the center (0.6 s, 0.15 s jitter), a lean then an accelerating fall
  (0.8-1.0 s) to a rest angle propped on the crown (`rest_angle`, 62-88 deg from the mesh's
  bounds), a 5 deg rebound, then they settle into the ground (2.8 s). A falling tree goes
  still: the stand-in's instance colors multiply the mesh's authored wind weights (vertex
  COLOR R sway, G flutter) and `calm_weight` takes both to 0 over the first 40 % of its fall,
  so it stops swaying and the canopy fade, which always keeps a trunk (flutter under
  `CANOPY_LIMB_FLUTTER`), keeps its whole crown. Before, a crown lying toward the camera near
  the view center sat in the fade's depth band (about 70 % of its cards gone at zoom 16) and
  read as a bare log; the render job's `fall_3_nofade` A/B shows the fallen crowns now match
  with the fade off. `ScatterShrink.hold` keeps the Clear's rebuild from standing the held
  instances up to shrink them. Puffs (`EventPuffs`, one pooled MultiMesh of 96 puffs, no
  allocation while they play; `shaders/event_puff.gdshader`: an unshaded lobed soft shape lit
  from above over a cool shade, melting into what it touches by a depth proximity fade, drawn
  after the water's transparent pass at render priority 2, in the graphics warm-up) come in
  three kinds: a blob faces the camera with its length along a world axis as it falls on
  screen (upright, along a trunk, or along a drop's flight), drawn a little toward the camera
  so a fallen crown does not swallow it; a plume is a column standing on its point that
  shoots up and falls back into a mound (`plume_rise`), upright or leaning out; a ring lies
  flat on the water and spreads, thinning. Dust is golden ochre at alpha 0.5, two puffs per
  tree as its crown lands: a squat billow there, rolling on the way it fell, and a long roll
  along the trunk sliding to one side (three small puffs at 0.4 all but vanished). A splash
  is sized to its piece (1.1-1.8 m): a crown column, three tongues leaning out, three drops
  on arcs, and a foam ring spreading to twice the piece's size over about 1.5 s, white on top
  over a pale blue shade and a bluer clear rim (eight tongues a fifth of a plank wide read as
  confetti at tabletop zoom; round puffs as cotton or steam). Eight puffs a splash, so all
  ten pieces fit the pool. `FireSweep` (a ForestFall: the same search, stand-ins, holds and
  release through its hooks `_find`, `_make_puffs`, `_tree_entry`, `_stand_in_mesh`) runs a
  front out from the click (the nearest tree catches at once, the farthest 2.0 s later,
  0.25 s jitter), and the fire reads through the trees themselves: each stand-in draws a copy
  of its tree's mesh whose surfaces use `wind_foliage_burn.gdshader` (the wind material
  duplicated, its shader swapped), and over its 1.2-1.5 s burn the instance's custom data
  (`burn_progress`) takes its crown through the burn in bold patches about a meter across
  (height plus slow noise): hot yellow only along the leading edge (at 0.7 of HOT), then
  three bold patches a second noise lays about a meter across (fire-look-5): glowing ember
  red-orange, burnt autumn orange and deep red lit by the sun as the leaves were (a low ember
  under it), and char that comes early, each times the leaf's own painted tone so the crown's
  light and dark cards, and its lit and shade sides, still read while it burns (one flat
  emission read as an orange cut-out crown and a bush as an orange ball with holes); dimming
  as it goes to charcoal, the leaf cards burning away from a glowing edge until a bare
  charred snag stands. A small crown (a bush: treecube's round bushes are 2.6-2.8 m tall, its
  trees 10-15 m; `SMALL` 4-7 m on `mesh_height`) gets patches twice as fine, its char patches
  lose their cards sooner and its rim is bitten in by char and lost cards in a few bold bites
  (fire-look-6), so it no longer burns as a round orange ball. Bark
  never glows, it only chars (a glowing trunk read as a thin orange beam). User verdict
  (2026-10-11): "the smoke effect after a tree burns is pretty bad and does not match the
  style of our plants; we probably want some fire on the ground as well while the trees
  burn", widened the same day: the crown flames, the ground fire and the smoke should be one
  consistent set built from the same technique family. So (card fire-look-3) they share one
  noise and one erosion rule (`shaders/fire_noise.gdshaderinc`: a shape eaten by bold value
  noise as it ages, its edge a crisp step a pixel wide, never an alpha fade; the ground's
  scorch draws the same noise on `fire_glow_noise.gdshaderinc`'s integer hash since card F4b-5,
  as the persistent fire's smoke book is baked, because `fire_hash`'s float rounding broke its
  thresholds into straight-edged cells) and one palette
  (stepped flame bands, the ember glow, warm charcoal smoke going pale as it rises). A banded
  tongue (EventPuffs' flame with `band_flames`: three tongues swaying on the noise, cut into
  flat rim, amber, gold and core bands, eroded from 45 % of its life; the `FlameAtlas`
  flipbook stays as the other branch) rises on the ground ring. On a crown (fire-look-5) seven
  small ones (`CROWN_TONGUES`, EventPuffs' crown flame) rise among the leaf cards as the burn
  climbs it (up 0.4-0.74 of the height, its tip held under 0.84, `TONGUE_TOP`: tongues at a
  crown's narrow top stood against the sky as flame icons, fire-look-6; out to 0.38 of the
  crown's width round the trunk,
  each once the burn's patches there glow, `tongue_at`: a tongue on a pine still green there
  stood as a sticker; 0.25 of the crown's width, within 0.06-0.11 of the tree's height),
  drawn only a quarter as far toward the camera as a flame, so the cards in front
  hide part of each, and banded red, orange and a narrow amber heart with no pale core, so
  nothing on a crown is brighter than the ring's hot band; a spark on a third of the trees.
  One big cream-cored tongue on a crown's flank read as a clip-art sticker (fire-look-4). On
  the ground `GroundBurn` (fire-look-7; it was a Decal whose painted ring could only scale, and
  read as a neon circle) is a box drawn with `shaders/ground_burn.gdshader`, which rebuilds the
  ground's position from the depth buffer and reworks the opaque frame under it (render priority
  -1, before the water). Its front is a level line of a lobe field (the fire's noise, painted
  once into a 64 px wrapping L8 texture): a point burns once the front's radius, running from
  the nearest tree's distance to the rim over `SPREAD_S`, passes its `reach` (its distance moved
  by up to 0.55 of the rim by the field), and `GroundBurn.reach` reads the same bytes, so the
  trees' catching (`front_reaches` of the reach) and the ground tongues follow the line the
  ground shows. Ahead of it the grass dries in a mottled band (olive, straw, brown; the frame's
  brightness times a tint), on it a hot band 0.3-1.1 m wide in red, orange and gold patches,
  broken into crawling segments, behind it char with ash blotches, a red smoulder and pulsing
  specks; steep faces under 1 m (the grass tufts) take the same paint, so the tufts go straw,
  flame-lit, then black. Its glow dies 0.35-1.15 s after the front reaches the rim and its char
  goes from 0.2 s before the ash lands to 0.6 s after; 28 small banded tongues
  (`FRONT_TONGUES`, places drawn in setup on `WaterGeometry.ground_at`) rise on it as it passes. Smoke (`SmokePuffs`,
  `shaders/fire_smoke.gdshader`) rises from half the trees over 2.5 m and in a two-billow
  column over the middle (fire-look-4): smoke crowns, built as the trees' crowns are. A billow
  is one shared mesh of 44 small puff cards in a low dome (`SmokePuffs.crown_mesh`, large
  cards in the middle, small at the rim, so the outline breaks), each card turned to face the
  camera in the shader (`skip_vertex_transform`), drawing a lobed painted puff cut out with
  alpha scissor and alpha to coverage, carrying the crown's volume normal rounded over the
  puff, lit by the sun through a two-tone step (the sun's color at 0.4, its brightness in
  full: a warm afternoon sun on a gray smoke showed mauve-pink in the raw frame; 0.2 since
  fire-look-5). Charcoal-brown (0.05, 0.036, 0.026) paling to a pale neutral gray (0.6, 0.6,
  0.58; at 0.47 the lit side read as muted gray paper), the sky's blue fill on its shade side
  held to half (AO 0.5) and a warm fill of its own color added (emission ALBEDO * (0.2, 0.185,
  0.16)), so the shade reads warm gray, not slate (fire_5_smoke raw: lit about 203, 200, 197,
  shade about 149, 144, 141 at half size). Each card is painted in three tones (0.64, 0.92 and
  1.12 of its color, soft-edged shapes stepped by one broad noise, fire-look-6; two tones
  read as smooth gray discs), and the fire's warm underlight touches only the lowest cards'
  undersides of a young billow, gone by 0.18 of its life (whole tan cards read as orange
  leaves beside a burning crown). Born about a crown
  across (tree billows at the crown's width, the column's at 0.45 of the trees' mean height;
  round 3's column at 0.8 hung as balloons four crowns wide), spreading to about twice that;
  the fire's erosion rule eats the cards' edges with one noise across the billow and each
  card's rank (the rim's first) takes whole cards, done by 0.8 of its life, so no piece
  lingers. One instance a billow: the pool's CPU cost is a transform a billow, its GPU cost 44
  cards a billow (`SmokePuffs.new(50)`: 2200 cards at most). Probed against lumpy low-poly
  meshes (four flat-shaded 9x5 spheres, stepped light, painted noise, same erosion) on the
  same stand: their facets read as stones, the cards as part of the forest. Verdict
  (fire-look-4, --full): in build and scale the smoke matches the crowns; its lit side is
  still muted (a slight mauve cast, not as luminous as the foliage's) and the crown flames'
  big banded tongues read as flat stickers beside the painterly trees, while the ground ring
  with its small tongues reads well. Round 3 probed spherical-normal ball billboards (smooth
  mauve plastic balloons whose last pieces lingered as lone spheres) and curling columns. The snags
  shrink away about their feet over the last 0.6 s (`snag_transform`) as the change lands.
  Two pools sized so one fire's every flame and billow fits at once (`SmokePuffs.new(50)`;
  `EventPuffs.new(412, priority 4)`: seven tongues and a spark a tree and the ground's 28).
  Puff and shader colors are linear and the scene's filmic tonemap (white 1.0) shows a low
  value lighter still than raising it to 1/2.2 does, so each is picked through that curve
  (measured in a capture: linear 0.147, 0.124, 0.172 shows 0.54, 0.5, 0.57; 0.85, 0.58, 0.265
  shows 0.96, 0.88, 0.68): the first look's amber (0.7 green) and lilac smoke (0.6-0.8)
  showed as cream and pink mist, and a plum body lit rust underneath as salmon. The
  fire-look card (2026-10-10) probed three approaches side by side (bold opaque tongues, the
  trees burning, a painted flipbook): the burning trees read as a fire at tabletop zoom and
  the sprites alone did not, and the painted flame read as a flame where the procedural
  tongue read as an egg, so it was the trees plus painted flames until fire-look-3 banded
  them. Fire's kinds hold their alpha to 65 % of their life (`fire_fade`). Headless,
  `surface_get_arrays` may return nothing and MultiMesh transforms read identity, so the
  effects compute from the document's rows and tolerate empty meshes; tests check behavior,
  not pixels (the render job `terrain_events` checks the look).
- **The board is the GM's while they work** (UI_TASTE G11): the drawer stays open while a
  brush and its settings are picked, and the first press on the board sends it aside
  (`BrushTool.gesture_started` -> `PlayEvents.stroke_started`; GameplayMenuController closes
  it, keeping any look changes), so no ring works on ground under the glass. Chosen over a
  compact brush strip because the brushes' controls (biome and surface tiles, Water's shape,
  depth and flow) do not fit a strip, and because the board, not the panel, is where the work
  is judged. The brush stays out, named in the hint bar; the Events rail item stays tinted and
  opens the pane again. The canopy over the ring opens only while a press is held
  (`BrushTool.fade_held_only`, set by PlayEvents and cleared when it puts the brush away), so
  the GM sees the result whole once they let go. Add token and Save map fade out while an
  open drawer covers them (`GameplayMenuController.on_drawers_moved`).
- **The ground follows** (`LiveEditGround`, a child of the service on every peer): once the
  edits have settled it refits the camera, pan and shadow bounds and the reflection probe
  (`LevelPlayController.refit_view_to_ground`), samples a Blender map's grid ground again when
  its water or crossings changed (an authored map's grid follows the terrain by itself), and on
  the GM's side sets every token down on the new ground and sends the moved ones to every peer
  (NETWORKING.md "Live map edits").

- **The table's service** (`LiveEdits`, `scenes/states/playing/live_edits.gd`): every peer
  of a table set out from a map document has one, a play-side `AuthoringEditor` (no UI,
  `water.use_worker` on) over its own loaded copy (`LevelPlayController.live_edits`, made by
  `start_live_edits()` once the map is installed, freed with it). The GM's side runs the
  brushes on `live_edits.editor`, which records into `live_edits.history`; the history's
  `recorded`, `undone` and `redone` signals turn each entry into one op once the editor's
  height work has drained, appended to `op_log` (plain bytes, the table's events for a session
  file). A client checks and applies ops in order through a `LiveEditCodec.Queue`; a catch-up
  (a late joiner's) is applied at once (`Queue.drain()`), and its fire drawn again from the
  whole document (`FireField.rebuild()`). A Blender map with no document takes
  none (`LiveEdits.refusal()`). Live edits change the session's copy, never `map.ttmap`; a
  later "Save into map" would.
- **Op format** (`LiveEditCodec`): `{"v": 1, "kind", "args", "redo"}`, one op per history
  entry's redo or undo, at most `MAX_BYTES` (4 MB, crossing in 64 KB chunks). The kinds
  (`LiveEditCodec.KINDS`) and the public methods they go through, which are the methods history
  binds: `mask` `AuthoringEditor.apply_mask_diff`, `surface` `apply_surface_diff`, `props`
  `set_prop_cell`, `height` `HeightEditor.apply_diff`, `crossings` `CrossingEditor.apply_list`,
  `walls` `WallEditor.apply_list`, `structures` `StructureEditor.apply_list`, `settlements`
  `SettlementEditor.apply_list`, `terra` `TerraEditor.apply_edits` and `terra_check`
  `TerraEditor.apply_check`. There is no water kind: water is made only by the terrain core, so it
  travels inside the `terra` op and a peer derives it; a `water` op is refused at decode as an
  unknown kind. One side travels: a record or redo its after side, an undo its
  before side (`"redo": false`: diffs with their before blocks, records with their `*_before`
  fields, applied with `redo` false, so a kept rock goes back into the scatter and a mask the
  stroke allocated is dropped as the host's undo does); both id lists of a diff travel either
  way (`SurfaceStroke.changes_plants` reads both). A props or crossings undo is the same method
  with the before rows or list. Crossings travel as the document's JSON
  (`MapCrossingIO.crossing_json`). `op_of(entry, editor, undo)` reads
  the entry's redo or undo Callable; it finishes the host's height work first, since a
  sculpt's record is complete only once its kept rocks land. Payloads on a 200 ft map: 0.1 to
  10 KB. A Fire lay (card F2) is a group, so three ops: its fire (`mask`, `fire_mask` only,
  which redraws the peer's `FireField`), its burnt forest (`mask`, `biome_slots`) and its ash
  (`surface`); a put-out is one `mask` op. Measured in `test_live_map_edits.gd` (headless, one
  run): a 3 m lay over 8 m held 8.7 KB of ops, its fire op applied in 1.2 ms (77 flames), the
  burnt forest's in 58.6 ms and the ash's in 18.7 ms; a put-out 2.0 KB, 1.1 ms. The burnt
  forest's cost was its surfaces' first use (the ground's layer arrays appended in one frame,
  on every peer, since a peer arms nothing): since card F4b-2 every map binds the fire's
  surfaces at load (`AuthoredTerrain.fire_surfaces`, the layer binding's reserve, within the
  arrays' capacity step), and the first burn's dab in the real renderer dropped from 78 ms
  (arrays sync 55 ms) to 13-24 ms (sync 0; job `fire_first_burn`).
- **Checks** (`LiveEditReader`, run by `decode(bytes, doc, palette_root)`): the byte cap
  before `bytes_to_var` (which refuses objects); version and kind; rectangles inside the grid;
  mask names whitelisted (`LiveEditReader.MASKS`: `biome_slots`, `biome_density`,
  `erase_mask`, `fire_mask`; `MaskStroke.apply_diff` sets the property a diff names); every block
  decompressed to exactly its rectangle's size; slot bytes within the op's biome list; finite
  heights within `MAX_ABS_HEIGHT_M`; a pond mask of 0 or the grid's samples whose bytes all
  name ponds; a wet dressing of 0 or 4 bytes a sample; bodies and crossings through
  `MapWaterIO.parse_bodies` and `MapCrossingIO.parse_list`; rows `MapDocumentIO.row_ok`
  accepts, in their own cell, that cell on the map, at most 200k an op; palette biome, surface
  and asset ids (tables cached per palette, `palette_ids`). A fresh op is built from the
  checked values. Malformed bytes and over-inflating ZSTD are refused but print an engine
  error first, so a client's `LiveEdits` stops taking ops after the first refusal (the map is
  out of step from there; `problem` says why) and only the host sends.
- **Order and frame cost:** `apply(op, editor)` finishes whatever height work an earlier op
  left first (a props op must see the rocks a sculpt kept; a later op's regeneration must not
  be snapped twice), so order holds whoever calls it. A `height` op passes `spread`:
  its heights go into the document and the queue and the call returns (about 1 ms); the
  editor's `step_height_work()` drains the chunks and the snap within the budgets above, the
  collision on a frame of its own, then the rest on the next (`HeightEditor.after_work`:
  props, kept rocks, the settle, the wet dressing, the regeneration). `LiveEditCodec.Queue` is
  the peer's driver: `push(bytes)` as payloads arrive, `step()` once a frame, which steps the
  height work and applies the next op only on a frame that began with none, at most one a
  frame. Worst frames measured headless on the probe's 200 ft map (indicative, a shared
  machine): sculpt raise 49 to 16-23 ms (the apply 0.9 ms; what remains is the water
  surface's swap after the wet dressing refresh, 13-15 ms, that every sculpt on a map with
  water pays in authoring too), sculpt lower 27 to 13, crater 19 to 7, river erase 66 to 8
  (the skirt build moved to the water's worker, [water.md](water.md) "Past the map edge");
  paint, clear, bridge and pond ops 7-12 ms as before.
- **Identity** (`test_live_map_edits.gd`): nine ops on a saved 200 ft level reach a peer, and
  a reload of the host's saved document, with every `MapFingerprint` key equal (rows exactly:
  generated rows snap to the saved precision) and the documents equal. Hostile payloads, the
  undo side, chunks and pacing: `test_live_edit_codec.gd`. The table's service (a forest
  clear, a sculpt, a bridge removal and its undo reaching a client and a late joiner; dropped
  repeats, gaps and foreign tables): `test_live_edits_table.gd`. Terrain events: the wire form
  and its bounds and the RPC's checks `test_terrain_event.gd`; a collapse and a fall on a GM
  and a client copy, the labeled entry, the undo and a late joiner `test_terrain_events.gd`;
  the presets in the pane and the click minimum `test_play_events.gd`. Over ENet with three
  processes: `tests/net/enet_live_edits` ([../NETWORKING.md](../NETWORKING.md) "ENet
  scenarios").

## Verification

Unit tests in `tests/unit/`: `test_authoring_open.gd`, `test_authoring_session.gd`,
`test_authoring_save.gd`, `test_authoring_history_cap.gd`, `test_authoring_editor.gd`,
`test_authoring_sculpt.gd`, `test_brush_tool_input.gd`, `test_mask_brush.gd`,
`test_mask_stroke.gd`, `test_prop_rows.gd`, `test_new_map.gd`, `test_new_map_build.gd`,
`test_live_edit_codec.gd`, `test_live_edits_table.gd`, `test_live_map_edits.gd`,
`test_tool_registry.gd` (every
registered tool on the rail, with a pane and in help; unique ids, shortcuts and brush modes).
`test_brush_tool_input.gd` also checks that the brush runs each registered tool's own mode
and keeps it across switches. The render job `tool_panes` captures the rail, each tool's pane
and the help rows. The 2026-10-10 split was checked with a before and after run of a cursor
job (every tool's cursor, Ctrl variants, a held river and a held bridge line on a bare
100 ft map; 16 full-size captures): no pixel moved by more than 8 levels outside two stray
3D pixels that also differ in the raw SubViewport captures.

## Open work

See [../MAP_AUTHORING.md](../MAP_AUTHORING.md) "Open work".

## History

- 2026-10-09: map and rules moved here from `AGENTS.md` Key Conventions.
- 2026-10-09: `HeightEditor` split out of `AuthoringEditor`; live edits (`LiveEditCodec`,
  public apply entry points, spread height work, the peer's queue).
- 2026-10-09: live edits transport: `AuthoringHistory` signals, undo as the before side, the
  table's `LiveEdits` service, chunked and paced over `NetworkGameSync` with a catch-up log
  for late joiners; play keeps a document's props apart (`keep_props_apart`).
- 2026-10-09: the tool registry (`ToolRegistry`, one `ToolDescriptor` per tool); the panel's
  `RAIL_ITEMS` and the controller's per-tool select and mode tables are gone.
- 2026-10-10: brush modes: `BrushTool` (980 lines) split into a host (about 500), the
  cursor (`BrushCursor`) and one `BrushMode` per tool, named by its descriptor's
  `brush_mode`; the `BrushTool.Mode` enum, `ToolRegistry.for_mode` and the three
  per-tool refusal signals are gone (one `refused`).
- 2026-10-18: the persistent fire's look, plan and books moved to [fire.md](fire.md) with the
  production port of round 6 (card fire-prod-c6); the Fire tool's part stays here.
