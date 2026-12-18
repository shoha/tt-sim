class_name BrushMode
extends RefCounted

## One tool's gestures on the brush: what a press, the frames after it, the end and a cancel
## do, what the size gesture steps, and how the cursor looks. BrushTool hosts the tool's mode
## and routes its input and frames to it; the mode does the tool's work through the editor.
## A ToolDescriptor names its mode's class in `brush_mode`; BrushTool.mode_for() makes one per
## tool and keeps it for the brush's life, so what a pane picked (a tile, a depth, a surface)
## survives switching tools. The base class starts nothing and draws a plain ring: the brush's
## mode before a tool is picked.
##
## Host. Every hook takes the BrushTool (`brush`): the pointer's ground point (`hit`,
## `hit_normal`), the press and its modifiers (`pressed`, `press_ctrl`, `press_shift`, `ctrl`,
## `shift`), the dab stroke (`stroking`, `dwell`), the brush size, `editor`, the level's units,
## and the `refused` signal for a toast. A mode never reaches AuthoringController, so a play
## side can host the same modes over LiveEdits.editor.
##
## Dab strokes. press() returns true when it began an editor stroke (begin_stroke,
## begin_height_stroke, begin_surface_stroke, a pond or a water erase); BrushTool then dabs
## it every frame along the pointer's path at stroke_radius(), with the dwell gain, calls
## dabbed() after each dab, and ends or cancels it with the editor. A mode whose press returns
## false does its own work in frame(), end() and cancel() (a river's line, a crossing's line,
## a prop being turned); took_press() says when such a press began something, so the brush's
## sound (StrokeSound) answers it as it answers a dab stroke.
##
## Shapes. A mode with a line shape and an area shape (has_shapes()) switches between them on
## Tab (toggle_shape()); every such brush shows them in one ShapeField, line first.
##
## Cursor. draw_cursor() draws on BrushCursor's overlay; the default is the brush ring in
## cursor_tint() with cursor_text() under it. A mode with a cursor of its own overrides it.

## The mode works on a target under the pointer (Place: a prop) as well as the ground:
## Shift+wheel then scales the target, and only over one; RMB and Delete remove it
## (BrushTool.decide).
var picks: bool = false
## The brush's rays see crossings (the Bridge tool picks a deck where it is drawn); every
## other mode edits the ground under a deck or a stone.
var sees_crossings: bool = false
## The canopy over the cursor fades (the canopy fade's brush window, at fade_focus()), so the ground
## being worked stays in view under a forest.
var fades: bool = false
## Delete or Backspace removes the mode's selection (has_selection) wherever the pointer is, through
## remove_target() (the Light tool's picked light); a right click never does.
var deletes_selected: bool = false


## The smallest brush radius the mode takes (BrushTool.set_radius).
func min_radius() -> float:
	return BrushTool.MIN_RADIUS


## The radius the ring shows and a dab paints with. Default: the brush size.
func stroke_radius(brush: BrushTool) -> float:
	return brush.get_radius()


## True while a target the mode picks is under the pointer (see `picks`).
func has_target() -> bool:
	return false


## A press at `brush.hit` (the editor is set and the hit is on the ground). True when it began
## a dab stroke the brush is to paint; false when the mode took the press itself or refused
## it (emitting `brush.refused` with the reason when the author should hear why).
func press(_brush: BrushTool) -> bool:
	return false


## True when the press() just made, which returned false, began a gesture of the mode's own (a
## prop placed, a river's or a crossing's line begun) rather than refusing the press or erasing
## with it. Default: false, a mode with no gesture of its own.
func took_press() -> bool:
	return false


## One frame while the brush is active, before the stroke's dab: follow the pointer.
func frame(_brush: BrushTool) -> void:
	pass


## After each dab of the mode's stroke (BrushTool flushed it).
func dabbed(_brush: BrushTool) -> void:
	pass


## Ends whatever the mode has in progress, keeping its result: on release, and before an
## undo, a tool switch or putting the brush down. The brush ends its dab stroke itself.
func end(_brush: BrushTool) -> void:
	pass


## Drops whatever the mode has in progress (RMB or Escape during a press). The brush cancels
## its dab stroke itself.
func cancel(_brush: BrushTool) -> void:
	pass


## The brush is put down or switched to another tool (after end()): forget the pointer's
## surroundings.
func leave(_brush: BrushTool) -> void:
	pass


## Shift+wheel or a bracket key, `steps` notches (positive grows). Default: the brush size.
func step(brush: BrushTool, steps: int) -> void:
	brush.set_radius(BrushTool.stepped_radius(brush.get_radius(), steps))


## True while the mode turns something (the Wall tool's building footprint): Q and E are then the
## brush's, `steps` notches of rotate() each.
func rotates() -> bool:
	return false


## Q or E, `steps` notches (positive turns clockwise on screen, E), when rotates() is true.
func rotate(_brush: BrushTool, _steps: int) -> void:
	pass


## True while the mode has something to reroll (the Wall tool's street of buildings): R is then
## the brush's, and reroll() does it.
func rerolls() -> bool:
	return false


## R, when rerolls() is true: vary what is under the pointer, or what is laid next, afresh.
func reroll(_brush: BrushTool) -> void:
	pass


## RMB or Delete over the target under the pointer (see `picks`).
func remove_target(_brush: BrushTool) -> void:
	pass


## True when a right click over the target removes it as Delete does. A mode whose right click
## only lets the selection go (the Rooms tool, where one button that sometimes destroys would be
## pressed to "let go") returns false; Delete still removes.
func right_click_removes() -> bool:
	return true


## True while the mode holds a selected target (the Structure tool's selected building): Escape
## with no press held is then the brush's, and cancel() drops the selection.
func has_selection() -> bool:
	return false


## True while the mode can copy its selected target: Ctrl+D is then the brush's, and duplicate()
## does it.
func duplicates() -> bool:
	return false


## Ctrl+D, when duplicates() is true: copy the selected target.
func duplicate(_brush: BrushTool) -> void:
	pass


## True for a mode with two shapes, a line and an area (Water's River and Pond, Fire's Line
## and Area), which Tab switches between (toggle_shape()): while such a mode is out, Tab is
## the brush's, not the room drawer's.
func has_shapes() -> bool:
	return false


## Tab, with no modifier and no press held: switch to the mode's other shape. True when it
## switched (BrushTool then emits `shape_toggled`, so a pane's tiles and the hint bar follow);
## the default has one shape and leaves Tab alone.
func toggle_shape(_brush: BrushTool) -> bool:
	return false


## Where the pointer ray from `origin` along `direction` meets the mode's ground when it
## meets no collision (a river drawn on past the map edge), or Vector3.INF.
func hit_past_edge(_origin: Vector3, _direction: Vector3) -> Vector3:
	return Vector3.INF


## Where the pointer ray from `origin` along `direction` stops for this mode, given the ground
## point `hit` it met: the default is the ground itself (the Water tool stops at the water
## surface over water: what the author sees).
func hit_surface(
	_editor: AuthoringEditor, _origin: Vector3, _direction: Vector3, ground: Vector3
) -> Vector3:
	return ground


## The canopy fade's focus while `fades`: world center in xyz, reach (meters, before
## BrushTool.fade_radius_factor) in w. Default: the ring.
func fade_focus(brush: BrushTool) -> Vector4:
	return Vector4(brush.hit.x, brush.hit.y, brush.hit.z, stroke_radius(brush))


## The canopy cut while the tool is out (CanopyFade.set_cut): world center in xyz, radius in
## meters in w, every tree part inside it gone, trunks too (the Village tool's picked piece).
## Default: none (w 0).
func fade_cut(_brush: BrushTool) -> Vector4:
	return Vector4.ZERO


## The patch a room's stubs open while the tool is out (BrushTool.PEEK_PARAM): world centre of the
## point seen through it in xyz, how open in w. Default: none (w 0).
func wall_peek(_brush: BrushTool) -> Vector4:
	return Vector4.ZERO


## The ring's tint. Default: the glass accent.
func cursor_tint(_brush: BrushTool) -> Color:
	return BrushCursor.PLACE_TINT


## The readout under the ring, or "" for none.
func cursor_text(_brush: BrushTool) -> String:
	return ""


## Draws the cursor at `brush.hit` on `cursor`. Default: the ring, conformed to the ground's
## collision.
func draw_cursor(brush: BrushTool, cursor: BrushCursor) -> void:
	cursor.draw_ring(brush, cursor_tint(brush), cursor_text(brush), false)
