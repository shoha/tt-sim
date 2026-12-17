class_name RoomBrush
extends BrushMode

## The Rooms tool's mode (RoomsTool; docs/systems/rooms.md "The tool"): the pointer on the floor,
## the hover, the selection, the held drag and the cursor's drawing. Which gesture a press makes
## is RoomGesture's (by what is under it); the edits are RoomEditor's (`AuthoringEditor.rooms`): a
## drag is its held drag (begin_held, hold per step, release_held), a click a doorway, a pick or
## nothing.
##
## Pointer. The ray meets the plane of the walls' tops (the plan's base plus its ceiling, where the
## cut draws the rock's ink cap and the walls' caps: what the author sees of the plan from above),
## whatever ground it crosses first, so a room's drawn outline runs under the hand.
##
## Steps. While a drag is held, each frame whose snapped pointer differs from the last step's makes
## one hold() of the gesture's plan; while the terrain session is still deriving the last step, the
## newest point waits a frame (the session never queues more than one step). A step the model
## refuses leaves the last one shown and turns the cursor's dot to the refusal tint; a release then
## leaves the map as it was and the reason goes to the glass toast (`refused`). The map's edge never
## refuses: the gesture clamps there (RoomGesture) and the board's edge lights as the hand nears it.
##
## Guidance at the hand. What a press will do is in the bottom hint row as short chips
## (key_chips(): "Drag Carve" over rock, "Drag Resize" and "Click Doorway" over a wall, "Drag
## Corridor" over floor, "Drag Move" over a grip, "Esc Cancel" mid-drag), and the cursor itself
## says it: a small dot over rock; over a wall a ribbon along it with a door-width notch where a
## click would open; over floor a ring at the corridor's width; over a room's grip the grip disc
## lit. Hover is a hairline; the picked room or corridor takes the line tools' one stroke. A drawn
## corridor shows the line tools' ribbon (LineRibbon) along its line, and a drawn or resized room
## its size in the brush's readout chip.
##
## Right click and Escape let the selection go or drop a held drag; they never delete
## (right_click_removes). Delete, or the pane's button, removes the picked room or corridor.

## The pane's state or the hint chips changed: the selection, the style, the hover or the floor.
signal changed
## An edit was refused; `reason` in plain words (the controller shows it in the glass toast).
signal refused(reason: String)

const TINT := Color(1.0, 0.86, 0.5)
const SELECT_TINT := Color(1.0, 0.94, 0.78)
const HOVER_TINT := Color(0.92, 0.9, 1.0)
const SHADOW := Color(0.05, 0.04, 0.07, 0.6)
const REFUSED_COLOR := BrushCursor.CLEAR_TINT
## A press that moves this far on screen (pixels) before its release is a drag, else a click.
const DRAG_PX := 6.0
## The dot's easing rate towards the snapped point (per second of game time).
const EASE_RATE := 28.0
## The board's edge starts to light this far (map meters) from the hand during a drag.
const EDGE_GLOW_M := 3.0
## The ribbon style of a corridor being drawn: the line tools' look in the walls' sunflower.
const CORRIDOR_HUE := {"tint": TINT, "glow": SELECT_TINT}

const NO_FLOOR := "Fill the map with rock to draw rooms in it."

## The wall style a new room or corridor takes ("masonry" or "plaster").
var style := "masonry"
## The picked room or corridor's id, or -1.
var selected := -1
## What the pointer is over (RoomGesture.pick), while no press is held.
var hover: Dictionary = {"under": RoomGesture.ROCK, "id": -1, "edge": -1}
## The gesture of the press held, or null.
var gesture: RoomGesture = null
## True once the held press moved far enough to be a drag (the held drag is open).
var dragging := false
## Why the last step or edit was refused, in plain words, or "".
var refusal := ""

var _editor_ref: WeakRef = null
## The screen point of the held press (a drag once the pointer leaves it by DRAG_PX).
var _press_screen := Vector2.INF
var _last_step := Vector2.INF
var _pending := Vector2.INF
## The dot's eased map point (XZ) and the pointer's own (unsnapped), for the notch and the edge.
var _dot := Vector2.INF
var _pointer := Vector2.INF
var _chips: Array = []


func _init() -> void:
	picks = true


## The editor this mode last worked with, or null.
func _editor() -> AuthoringEditor:
	return _editor_ref.get_ref() as AuthoringEditor if _editor_ref != null else null


## The map's floor plan (a copy with its board), or null.
static func plan_of(editor: AuthoringEditor) -> RoomPlan:
	return editor.rooms.plan() if editor != null else null


## The pointer's point: the ray to the walls' tops' plane (see the header), else `ground`.
func hit_surface(
	editor: AuthoringEditor, origin: Vector3, direction: Vector3, ground: Vector3
) -> Vector3:
	var plan := editor.document.rooms as RoomPlan if editor != null else null
	if plan == null or absf(direction.y) < 1e-5:
		return ground
	var y := editor.to_world(Vector3(0.0, plane_y(plan), 0.0)).y
	var t := (y - origin.y) / direction.y
	return origin + direction * t if t > 0.0 else ground


## The map height of the plane the pointer meets on `plan`'s floor: the walls' tops.
static func plane_y(plan: RoomPlan) -> float:
	return plan.base_y + plan.ceiling_m


## The map point (XZ) of world point `world`.
static func map_xz(editor: AuthoringEditor, world: Vector3) -> Vector2:
	var local := editor.to_map(world)
	return Vector2(local.x, local.z)


## The hint row's chips for what a press does now, each {"key", "action"} (see the header); none
## on a map without a floor (the pane's one button says what to do). Before the pointer has
## hovered anything they are the chips over rock, so a fresh map's row says what a drag does.
func key_chips() -> Array:
	return _chips if not _chips.is_empty() else _chips_now()


## The chips for the state now (key_chips caches them).
func _chips_now() -> Array:
	var editor := _editor()
	if editor != null and editor.document.rooms == null:
		return []
	if dragging:
		return [{"key": "Esc", "action": "Cancel"}]
	var out: Array = []
	match hover["under"]:
		RoomGesture.EDGE:
			out = [{"key": "Drag", "action": "Resize"}, {"key": "Click", "action": "Doorway"}]
		RoomGesture.GRIP:
			out = [{"key": "Drag", "action": "Move"}, {"key": "Click", "action": "Pick"}]
		RoomGesture.ROOM, RoomGesture.CORRIDOR:
			out = [{"key": "Drag", "action": "Corridor"}, {"key": "Click", "action": "Pick"}]
		_:
			out = [{"key": "Drag", "action": "Carve"}]
	if selected >= 0:
		out.append({"key": "Del", "action": "Delete"})
	return out


## The selected room's record, or {} (none, or a corridor is selected).
func selected_room(editor: AuthoringEditor) -> Dictionary:
	var plan := plan_of(editor)
	var i := plan.room_index(selected) if plan != null and selected >= 0 else -1
	return plan.rooms[i] if i >= 0 else {}


## True while the selection is a corridor.
func selected_is_corridor(editor: AuthoringEditor) -> bool:
	var plan := plan_of(editor)
	return plan != null and selected >= 0 and plan.corridor_index(selected) >= 0


## Picks room or corridor `id` (-1: none). A picked room's wall style becomes the pane's.
func select(id: int) -> void:
	if id == selected:
		return
	selected = id
	var room := selected_room(_editor())
	if not room.is_empty():
		style = String(room["wall"])
	_refresh_chips()
	changed.emit()


## Sets the style for the next room and restyles the selected room at once (one history entry).
## False when a selected room's restyle was refused.
func set_style(editor: AuthoringEditor, wall: String) -> bool:
	style = wall
	var room := selected_room(editor)
	var ok := true
	if not room.is_empty() and String(room["wall"]) != wall:
		var r := room.duplicate(true)
		r["wall"] = wall
		ok = editor.rooms.change_room(selected, r)
		if not ok:
			_refuse(RoomGesture.refusal_text(editor.rooms.last_problem))
	changed.emit()
	return ok


## Deletes the selected room or corridor (one history entry). False when nothing is selected.
func delete_selected(editor: AuthoringEditor) -> bool:
	if editor == null or selected < 0:
		return false
	var plan := plan_of(editor)
	if plan == null:
		return false
	var ok := (
		editor.rooms.delete_corridor(selected)
		if plan.corridor_index(selected) >= 0
		else editor.rooms.delete_room(selected)
	)
	if ok:
		select(-1)
	return ok


# ============================================================================
# The press, its drag and its release
# ============================================================================


## Starts the gesture under map point `xz` (RoomGesture.begin). False on a map without a floor.
func begin_at(editor: AuthoringEditor, xz: Vector2) -> bool:
	_editor_ref = weakref(editor)
	refusal = ""
	var plan := plan_of(editor)
	if plan == null:
		_refuse(NO_FLOOR)
		return false
	gesture = RoomGesture.begin(plan, xz, style, editor.document.base_surface)
	dragging = false
	_last_step = Vector2.INF
	_pending = Vector2.INF
	return true


## The held press reached map point `xz`; `moved` is true once it is a drag (DRAG_PX). Opens the
## held drag on the first such call and steps it when the snapped point changed and the session is
## free (see the header).
func drag_to(editor: AuthoringEditor, xz: Vector2, moved: bool) -> void:
	if gesture == null or not moved:
		return
	if not dragging:
		if not editor.rooms.begin_held():
			_refuse(NO_FLOOR)
			gesture = null
			return
		dragging = true
		_refresh_chips()
	var to := RoomGesture.snap(xz)
	if to == _last_step:
		_pending = Vector2.INF
		return
	var s := editor.terra.session() if editor.terra.active() else null
	if s != null and not s.is_ready():
		_pending = to
		return
	_pending = Vector2.INF
	_last_step = to
	if editor.rooms.hold(gesture.plan_at(to)):
		refusal = ""
	else:
		refusal = RoomGesture.refusal_text(editor.rooms.last_problem)


## Ends the held press: a drag keeps its last step as one edit (a refused one leaves the map as it
## was and says why through `refused`), a click opens or closes a doorway, picks or lets go. True
## when the map changed.
func finish_at(editor: AuthoringEditor, xz: Vector2) -> bool:
	if gesture == null:
		return false
	var g := gesture
	gesture = null
	var changed_map := false
	if dragging:
		dragging = false
		if _pending != Vector2.INF:
			_last_step = _pending
			if not editor.rooms.hold(g.plan_at(_pending)):
				refusal = RoomGesture.refusal_text(editor.rooms.last_problem)
		if refusal != "":
			editor.rooms.cancel_held()
			_refuse(refusal)
		else:
			changed_map = editor.rooms.release_held(g.label())
			if not changed_map and editor.rooms.last_refusal != &"":
				_refuse(RoomGesture.refusal_text(editor.rooms.last_problem))
	else:
		changed_map = _click(editor, g, xz)
	_refresh_chips()
	changed.emit()
	return changed_map


## Drops the held press: a drag's steps are taken back; with no press held, the selection goes.
func cancel_press(editor: AuthoringEditor) -> void:
	if gesture == null:
		select(-1)
		return
	gesture = null
	if dragging and editor != null:
		editor.rooms.cancel_held()
	dragging = false
	refusal = ""
	_refresh_chips()
	changed.emit()


func _click(editor: AuthoringEditor, g: RoomGesture, _xz: Vector2) -> bool:
	match g.click:
		RoomGesture.DOOR:
			var why: Array = []
			var p := g.plan_of_click(why)
			if p == null:
				_refuse(String(why[0]) if not why.is_empty() else "")
				return false
			var i := p.room_index(g.id)
			if not editor.rooms.change_room(g.id, p.rooms[i]):
				_refuse(RoomGesture.refusal_text(editor.rooms.last_problem))
				return false
			return true
		RoomGesture.SELECT:
			select(g.id)
		_:
			select(-1)
	return false


func _refuse(text: String) -> void:
	refusal = text
	if text != "":
		refused.emit(text)
	changed.emit()


## Follows the pointer with no press held: what is under it and the chips that go with it.
func hover_at(editor: AuthoringEditor, xz: Vector2) -> void:
	_editor_ref = weakref(editor)
	var plan := plan_of(editor)
	if selected >= 0 and (
		plan == null or (plan.room_index(selected) < 0 and plan.corridor_index(selected) < 0)
	):
		select(-1)
	var now := RoomGesture.pick(plan, xz) if plan != null else hover
	if now != hover:
		hover = now
		refusal = ""
	_refresh_chips()


func _refresh_chips() -> void:
	var now := _chips_now()
	if now != _chips:
		_chips = now
		changed.emit()


# ============================================================================
# BrushMode hooks
# ============================================================================


func press(brush: BrushTool) -> bool:
	if brush.editor == null:
		return false
	_press_screen = brush.pointer
	begin_at(brush.editor, map_xz(brush.editor, brush.hit))
	return false


func took_press() -> bool:
	return gesture != null


func frame(brush: BrushTool) -> void:
	var editor := brush.editor
	if editor == null:
		return
	_editor_ref = weakref(editor)
	_ease_dot(brush)
	if brush.hit == Vector3.INF:
		return
	var xz := map_xz(editor, brush.hit)
	if gesture != null and brush.pressed:
		var moved := dragging or brush.pointer.distance_to(_press_screen) >= DRAG_PX
		drag_to(editor, xz, moved)
	elif gesture == null:
		hover_at(editor, xz)


func end(brush: BrushTool) -> void:
	if brush.editor == null or gesture == null:
		return
	var at := map_xz(brush.editor, brush.hit) if brush.hit != Vector3.INF else gesture.start
	finish_at(brush.editor, at)


func cancel(brush: BrushTool) -> void:
	cancel_press(brush.editor)


func leave(brush: BrushTool) -> void:
	cancel_press(brush.editor)
	hover = {"under": RoomGesture.ROCK, "id": -1, "edge": -1}


func has_selection() -> bool:
	return selected >= 0


## The picked room or corridor, with no press held: Delete removes it wherever the pointer is.
func has_target() -> bool:
	return selected >= 0 and gesture == null


func remove_target(brush: BrushTool) -> void:
	delete_selected(brush.editor)


## A right click lets the selection go; only Delete removes (see the header).
func right_click_removes() -> bool:
	return false


## The brush has no size here.
func step(_brush: BrushTool, _steps: int) -> void:
	pass


# ============================================================================
# Drawing
# ============================================================================


func _ease_dot(brush: BrushTool) -> void:
	if brush.hit == Vector3.INF or brush.editor == null:
		return
	_pointer = map_xz(brush.editor, brush.hit)
	var target := RoomGesture.snap(_pointer)
	if _dot == Vector2.INF:
		_dot = target
		return
	var dt := clampf(brush.get_process_delta_time(), 0.0, 0.1)
	_dot = _dot.lerp(target, 1.0 - exp(-dt * EASE_RATE))


func draw_cursor(brush: BrushTool, cursor: BrushCursor) -> void:
	var editor := brush.editor
	if editor == null:
		return
	var plan := editor.document.rooms as RoomPlan
	var canvas := cursor.canvas
	var camera := cursor.camera
	if plan == null:
		if brush.hit != Vector3.INF:
			_dot_at(canvas, camera.unproject_position(brush.hit), TINT)
		return
	var top := plan.base_y + plan.ceiling_m + 0.05
	# Every stroke and grip lies on the walls' tops' plane, which reads as the plan only from
	# above: from a camera under it (the street view inside a room) the lines cross the frame.
	if camera.global_position.y < editor.to_world(Vector3(0.0, top, 0.0)).y:
		return
	var at := func(p: Vector2) -> Vector2:
		return camera.unproject_position(editor.to_world(Vector3(p.x, top, p.y)))
	if gesture == null:
		var id := int(hover["id"])
		if id >= 0 and id != selected:
			_hairline(canvas, at, _shape(plan, id))
	if selected >= 0:
		_stroke(canvas, _closed(at, _shape(plan, selected)), SELECT_TINT)
	if dragging:
		_draw_edge(canvas, at, plan)
	_draw_hand(cursor, at, plan)
	if dragging and gesture != null:
		var size := gesture.size_in(plan)
		if size != Vector2.ZERO:
			var ring := PackedVector2Array()
			var c: Vector2 = at.call(_dot)
			for k in 9:
				ring.append(c + Vector2.from_angle(TAU * k / 8.0) * 10.0)
			cursor.draw_readout("%s x %s m" % [_meters(size.x), _meters(size.y)], ring)


## What the hand holds or hovers (see the header): the ribbon and notch on a wall, the grip, the
## corridor ring or ribbon, then the dot.
func _draw_hand(cursor: BrushCursor, at: Callable, plan: RoomPlan) -> void:
	var canvas := cursor.canvas
	var under: StringName = hover["under"] if gesture == null else &""
	var ribbon := _ribbon_edge(plan)
	if ribbon.size() == 2:
		var a: Vector2 = ribbon[0]
		var b: Vector2 = ribbon[1]
		var notch := Vector2.INF
		if gesture == null and under == RoomGesture.EDGE:
			notch = door_point(a, b, _pointer)
		_wall_ribbon(canvas, at, a, b, notch)
	var grip_id := int(hover["id"]) if gesture == null else -1
	if gesture != null and gesture.kind == RoomGesture.MOVE:
		grip_id = gesture.id
	var gi := plan.room_index(grip_id) if grip_id >= 0 else -1
	if gi >= 0 and (under != RoomGesture.EDGE or gesture != null):
		var g := RoomGesture.grip_of(plan.rooms[gi])
		if g.is_finite():
			var lit := under == RoomGesture.GRIP or gesture != null
			_grip(canvas, at, g, lit)
	if gesture != null and dragging and gesture.kind == RoomGesture.NEW_CORRIDOR:
		if plan.corridors.size() > 0 and gesture.start != Vector2.INF:
			var line: PackedVector2Array = plan.corridors[-1]["points"]
			LineRibbon.draw(
				cursor,
				at,
				line,
				RoomGesture.CORRIDOR_WIDTH_M * 0.5,
				LineRibbon.lay_style(CORRIDOR_HUE)
			)
	elif gesture == null and (under == RoomGesture.ROOM or under == RoomGesture.CORRIDOR):
		var ring := PackedVector2Array()
		for k in BrushCursor.RING_SEGMENTS + 1:
			var p := _dot + Vector2.from_angle(TAU * k / BrushCursor.RING_SEGMENTS) * 1.5
			ring.append(at.call(p))
		_stroke(canvas, ring, TINT)
	if _dot != Vector2.INF:
		var tint := REFUSED_COLOR if refusal != "" and dragging else TINT
		_dot_at(canvas, at.call(_dot), tint)


## The point on wall `a`-`b` where a click at `pointer` opens a doorway (RoomGesture.toggled_door's
## rule: snapped along the wall, DOOR_CORNER_M from its corners). Pure.
static func door_point(a: Vector2, b: Vector2, pointer: Vector2) -> Vector2:
	var length := a.distance_to(b)
	if length < RoomGesture.DOOR_CORNER_M * 2.0 or not pointer.is_finite():
		return Vector2.INF
	var q := Geometry2D.get_closest_point_to_segment(pointer, a, b)
	var along := clampf(
		snappedf(a.distance_to(q), RoomGesture.SNAP_M),
		RoomGesture.DOOR_CORNER_M,
		length - RoomGesture.DOOR_CORNER_M
	)
	return a + (b - a) / length * along


## A length in meters for the readout: whole meters bare, halves with one decimal. Pure.
static func _meters(v: float) -> String:
	return str(int(round(v))) if is_equal_approx(v, round(v)) else "%.1f" % v


## The board's edge, lit as the hand nears it during a drag (EDGE_GLOW_M), brightest when the
## gesture is held there.
func _draw_edge(canvas: Control, at: Callable, plan: RoomPlan) -> void:
	if not _pointer.is_finite():
		return
	var area := RoomGesture.inner(plan.board, style)
	var d := minf(
		minf(_pointer.x - area.position.x, area.end.x - _pointer.x),
		minf(_pointer.y - area.position.y, area.end.y - _pointer.y)
	)
	var glow := 1.0 - clampf(d / EDGE_GLOW_M, 0.0, 1.0)
	if gesture != null and gesture.clamped:
		glow = 1.0
	if glow <= 0.0:
		return
	var corners := PackedVector2Array(
		[
			area.position,
			Vector2(area.end.x, area.position.y),
			area.end,
			Vector2(area.position.x, area.end.y),
		]
	)
	_stroke(canvas, _closed(at, corners), _faded(TINT, glow))


func _wall_ribbon(canvas: Control, at: Callable, a: Vector2, b: Vector2, notch: Vector2) -> void:
	var runs: Array = [[a, b]]
	if notch.is_finite():
		var dir := (b - a).normalized()
		var half := RoomGesture.DOOR_WIDTH_M * 0.5
		runs = [[a, notch - dir * half], [notch + dir * half, b]]
	for run: Array in runs:
		var sa: Vector2 = at.call(run[0])
		var sb: Vector2 = at.call(run[1])
		canvas.draw_line(sa, sb, SHADOW, 10.0, true)
		canvas.draw_line(sa, sb, TINT, 6.0, true)
	if notch.is_finite():
		_dot_at(canvas, at.call(notch), SELECT_TINT)


func _grip(canvas: Control, at: Callable, centre: Vector2, lit: bool) -> void:
	var ring := PackedVector2Array()
	for k in 25:
		ring.append(at.call(centre + Vector2.from_angle(TAU * k / 24.0) * RoomGesture.GRIP_RADIUS_M))
	var fill := _faded(TINT, 0.9 if lit else 0.35)
	canvas.draw_colored_polygon(ring.slice(0, 24), _faded(SHADOW, 0.5))
	canvas.draw_colored_polygon(ring.slice(0, 24), fill)
	_stroke(canvas, ring, TINT if lit else _faded(TINT, 0.6))


static func _dot_at(canvas: Control, p: Vector2, tint: Color) -> void:
	canvas.draw_circle(p, 6.5, SHADOW)
	canvas.draw_arc(p, 5.0, 0.0, TAU, 24, tint, 2.0, true)


## The outline of room or corridor `id` of `plan`, or empty.
static func _shape(plan: RoomPlan, id: int) -> PackedVector2Array:
	var i := plan.room_index(id)
	if i >= 0:
		return plan.rooms[i]["outline"]
	var k := plan.corridor_index(id)
	return RoomPlan.corridor_polygon(plan.corridors[k]) if k >= 0 else PackedVector2Array()


## The wall the ribbon lights: the one a resize holds, else the hovered one; [a, b] or [].
func _ribbon_edge(plan: RoomPlan) -> Array:
	var id := -1
	var e := -1
	if gesture != null and gesture.kind == RoomGesture.RESIZE:
		id = gesture.id
		e = gesture.edge
	elif gesture == null and hover["under"] == RoomGesture.EDGE:
		id = int(hover["id"])
		e = int(hover["edge"])
	var i := plan.room_index(id) if id >= 0 else -1
	if i < 0:
		return []
	var o: PackedVector2Array = plan.rooms[i]["outline"]
	if e < 0 or e >= o.size():
		return []
	return [o[e], o[(e + 1) % o.size()]]


## Shape `shape` on screen through `at`, closed.
static func _closed(at: Callable, shape: PackedVector2Array) -> PackedVector2Array:
	var pts := PackedVector2Array()
	if shape.size() < 2:
		return pts
	for p in shape:
		pts.append(at.call(p))
	pts.append(pts[0])
	return pts


## The hover's hairline.
static func _hairline(canvas: Control, at: Callable, shape: PackedVector2Array) -> void:
	var pts := _closed(at, shape)
	if pts.size() >= 3:
		canvas.draw_polyline(pts, _faded(HOVER_TINT, 0.7), 1.5, true)


## `c` at alpha `a`. Pure.
static func _faded(c: Color, a: float) -> Color:
	c.a = a
	return c


## The line tools' one stroke (BrushCursor.ring_strokes: glow, ink, tint) along `pts`.
static func _stroke(canvas: Control, pts: PackedVector2Array, tint: Color) -> void:
	if pts.size() < 2:
		return
	for s: Array in BrushCursor.ring_strokes(tint):
		canvas.draw_polyline(pts, s[0], s[1], true)
