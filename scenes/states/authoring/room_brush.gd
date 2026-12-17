class_name RoomBrush
extends BrushMode

## The Rooms tool's mode (RoomsTool; docs/systems/rooms.md "The tool"): the pointer on the floor,
## the hover, the selection, the held drag and the cursor's drawing. Which gesture a press makes
## is RoomGesture's (by what is under it); the edits are RoomEditor's (`AuthoringEditor.rooms`): a
## drag is its held drag (begin_held, hold per step, release_held), a click a doorway, a selection
## or nothing.
##
## Pointer. The ray meets the plane of the walls' tops (the plan's base plus its ceiling, where the
## cut draws the rock's ink cap and the walls' caps: what the author sees of the plan from above),
## whatever ground it crosses first, so a room's drawn outline runs under the hand.
##
## Steps. While a drag is held, each frame whose snapped pointer differs from the last step's makes
## one hold() of the gesture's plan; while the terrain session is still deriving the last step, the
## newest point waits a frame (the session never queues more than one step). A step the model
## refuses leaves the last one shown and says why (message()); a release then leaves the map as it
## was before the press.
##
## Drawing. A soft outline on the hovered room or corridor, a stronger one on the selected, and a
## bright ribbon on the hovered wall (and on the wall a resize holds), all at the wall tops; a ring
## at the snapped point, eased towards it so the cursor never jumps between snap points.

## The pane's state changed: the hint, the selection, the style or whether the map has a floor.
signal changed

const TINT := Color(1.0, 0.86, 0.5)
const SELECT_TINT := Color(1.0, 0.94, 0.78)
const HOVER_TINT := Color(0.92, 0.9, 1.0)
const SHADOW := Color(0.05, 0.04, 0.07, 0.6)
const REFUSED_COLOR := Color(1.0, 0.72, 0.62)
## A press that moves this far on screen (pixels) before its release is a drag, else a click.
const DRAG_PX := 6.0
## The ring's easing rate towards the snapped point (per second).
const EASE_RATE := 28.0

const HINT_NO_FLOOR := "Start an enclosed floor to draw rooms in it."
const HINT_ROCK := "Drag on the rock to draw a room."
const HINT_EDGE := "Drag the wall to resize the room. Click it to open or close a doorway."
const HINT_SELECTED := "Drag to move the room. Delete removes it; Escape lets it go."
const HINT_ROOM := "Drag out of the room to draw a corridor. Click to pick the room."
const HINT_CORRIDOR := "Drag out of the corridor to draw another. Click to pick it."
const HINT_SELECTED_CORRIDOR := "Delete removes the corridor; Escape lets it go."
const HINT_DRAG := "Release to keep it; Escape or a right click drops it."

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
var _ring := Vector3.INF
var _ring_ms := 0
var _hint := ""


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


## The hint line: what the hovered gesture does, or during a drag how to end it, or why the last
## edit was refused.
func hint() -> String:
	return _hint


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
	_refresh_hint()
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
		_refuse(HINT_NO_FLOOR)
		return false
	gesture = RoomGesture.begin(plan, xz, selected, style)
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
			_refuse(HINT_NO_FLOOR)
			gesture = null
			return
		dragging = true
		_refresh_hint()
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
	_refresh_hint()


## Ends the held press: a drag keeps its last step as one edit (a refused one leaves the map as it
## was), a click opens or closes a doorway, picks or lets go. True when the map changed.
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
		else:
			changed_map = editor.rooms.release_held(g.label())
			if not changed_map and editor.rooms.last_refusal != &"":
				refusal = RoomGesture.refusal_text(editor.rooms.last_problem)
	else:
		changed_map = _click(editor, g, xz)
	_refresh_hint()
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
	_refresh_hint()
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
	_refresh_hint()
	changed.emit()


## Follows the pointer with no press held: what is under it and the hint that goes with it.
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
		_refresh_hint()


func _refresh_hint() -> void:
	var text := _hint_text()
	if text != _hint:
		_hint = text
		changed.emit()


func _hint_text() -> String:
	if refusal != "":
		return refusal
	var editor := _editor()
	if editor != null and editor.document.rooms == null:
		return HINT_NO_FLOOR
	if dragging:
		return HINT_DRAG
	var id := int(hover["id"])
	match hover["under"]:
		RoomGesture.EDGE:
			return HINT_EDGE
		RoomGesture.ROOM:
			return HINT_SELECTED if id == selected else HINT_ROOM
		RoomGesture.CORRIDOR:
			return HINT_SELECTED_CORRIDOR if id == selected else HINT_CORRIDOR
	return HINT_ROCK


# ============================================================================
# BrushMode hooks
# ============================================================================


func press(brush: BrushTool) -> bool:
	if brush.editor == null:
		return false
	_press_screen = brush.pointer
	if not begin_at(brush.editor, map_xz(brush.editor, brush.hit)):
		brush.refused.emit(refusal)
	return false


func took_press() -> bool:
	return gesture != null


func frame(brush: BrushTool) -> void:
	var editor := brush.editor
	if editor == null:
		return
	_ease_ring(brush)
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


## The selected room or corridor under the pointer: Delete or a right click removes it.
func has_target() -> bool:
	return selected >= 0 and gesture == null and int(hover["id"]) == selected


func remove_target(brush: BrushTool) -> void:
	delete_selected(brush.editor)


## The brush has no size here.
func step(_brush: BrushTool, _steps: int) -> void:
	pass


# ============================================================================
# Drawing
# ============================================================================


func _ease_ring(brush: BrushTool) -> void:
	var now := Time.get_ticks_msec()
	var dt := clampf((now - _ring_ms) / 1000.0, 0.0, 0.1)
	_ring_ms = now
	if brush.hit == Vector3.INF or brush.editor == null:
		return
	var xz := RoomGesture.snap(map_xz(brush.editor, brush.hit))
	var plan := brush.editor.document.rooms as RoomPlan
	var y := plane_y(plan) if plan != null else brush.editor.to_map(brush.hit).y
	var target := brush.editor.to_world(Vector3(xz.x, y, xz.y))
	if _ring == Vector3.INF:
		_ring = target
	else:
		_ring = _ring.lerp(target, 1.0 - exp(-dt * EASE_RATE))


func draw_cursor(brush: BrushTool, cursor: BrushCursor) -> void:
	var editor := brush.editor
	if editor == null:
		return
	var plan := editor.document.rooms as RoomPlan
	if plan == null:
		cursor.draw_ring(brush, TINT, "", false)
		return
	var canvas := cursor.canvas
	var camera := cursor.camera
	var top := plan.base_y + plan.ceiling_m + 0.05
	if gesture == null:
		var id := int(hover["id"])
		if id >= 0 and id != selected:
			_outline(canvas, camera, editor, _shape(plan, id), top, HOVER_TINT, 0.55, 2.0)
	if selected >= 0:
		_outline(canvas, camera, editor, _shape(plan, selected), top, SELECT_TINT, 0.95, 3.0)
	var ribbon := _ribbon_edge(plan)
	if ribbon.size() == 2:
		_line(canvas, camera, editor, ribbon[0], ribbon[1], top, TINT, 6.0)
	if _ring != Vector3.INF:
		var at := camera.unproject_position(_ring)
		canvas.draw_circle(at, 6.5, SHADOW)
		canvas.draw_arc(at, 5.0, 0.0, TAU, 24, TINT, 2.0, true)
		if refusal != "" and (dragging or gesture == null):
			BridgeBrush.draw_pill(canvas, at, refusal, REFUSED_COLOR)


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


static func _outline(
	canvas: Control,
	camera: Camera3D,
	editor: AuthoringEditor,
	shape: PackedVector2Array,
	y: float,
	tint: Color,
	alpha: float,
	width: float
) -> void:
	if shape.size() < 3:
		return
	var pts := PackedVector2Array()
	for p in shape:
		pts.append(camera.unproject_position(editor.to_world(Vector3(p.x, y, p.y))))
	pts.append(pts[0])
	canvas.draw_polyline(pts, Color(SHADOW, 0.5 * alpha), width + 3.0, true)
	canvas.draw_polyline(pts, Color(tint, alpha), width, true)


static func _line(
	canvas: Control,
	camera: Camera3D,
	editor: AuthoringEditor,
	a: Vector2,
	b: Vector2,
	y: float,
	tint: Color,
	width: float
) -> void:
	var sa := camera.unproject_position(editor.to_world(Vector3(a.x, y, a.y)))
	var sb := camera.unproject_position(editor.to_world(Vector3(b.x, y, b.y)))
	canvas.draw_line(sa, sb, SHADOW, width + 4.0, true)
	canvas.draw_line(sa, sb, tint, width, true)
