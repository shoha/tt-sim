class_name LightBrush
extends BrushMode

## The Light tool's gestures (LightTool; docs/systems/lights.md "The tool"). What a press does is
## told by what lies under it, never by a mode chip:
##   a light's mark (within MARK_PX of its light on screen, or PICK_M of its foot on the ground):
##     a click picks it; a drag moves it
##   the reach ring's edge of the picked or last hovered light (within ring_grab() on the ground):
##     a drag sets its radius, clamped to its kind's bounds
##   empty ground or floor: place a light of the chosen kind there; while the button is held it
##     follows the hand, its pool live
## A torch carried within SNAP_M of a drawn room's wall face is set on the face, turned to it.
## Escape or a right click during a hold drops it and writes nothing; Escape with a light picked
## lets it go; Delete (or the pane's Delete) removes the picked light. Nothing deletes on a right
## click.
##
## A hold writes nothing until its release: each step shows the light through LightView.preview
## (one source re-rastered in the pool field, its mark moved), and the release is one LightEditor
## edit, one history entry and one live op. The hint row says what a press will do here
## (hint_rows), and under an open-sky mood, where the pools are not read, it says once that lights
## show under an enclosed mood.

## The picked light changed (its id, or -1): the pane's Delete button follows it.
signal picked_changed(id: int)

enum Hold { NONE, PLACE, MOVE, RESIZE }
enum Over { GROUND, MARK, RING }

## A mark is under the pointer within this many screen pixels of its light.
const MARK_PX := 22.0
## Or the pointer's ground point lies within this of the light's foot (map m).
const PICK_M := 0.6
## A torch whose point comes within this of a wall's face is set on it (map m).
const SNAP_M := 0.6
## Where a snapped torch stands off the wall's face (map m): inside LightPoolField.NEAR_M, so the
## wall does not cut its own torch's pool.
const FACE_GAP_M := 0.06
## A press that moves less than this (map m) before its release is a click.
const CLICK_M := 0.08
## The hint chip under an open-sky mood.
const OPEN_SKY := {"key": "Open sky", "action": "Lights show under an enclosed mood"}
## Each kind's word in the hint row.
const WORDS := {"torch": "torch", "lamp": "lamp", "hearth": "hearth", "shaft": "daylight"}
## The calm ring of a hovered light (the place tint paled, at this alpha), and of the reach a click
## would give (fainter).
const CALM_ALPHA := 0.55
const REACH_ALPHA := 0.18

## The kind a press on empty ground places (MapLightIO.KINDS).
var kind: String = "torch"
## The picked light's id, or -1.
var picked: int = -1
## What the pointer is over, and the light it belongs to (-1 on ground).
var over: Over = Over.GROUND
var over_id: int = -1
## The hold in progress, and the record it shows.
var hold: Hold = Hold.NONE
var held: Dictionary = {}
## The hint rows last laid on the bar.
var rows: Array = []

## The light hovered last: its ring stays grabbable while the pointer is inside its reach.
var _last_hover := -1
var _hold_id := -1
var _grab := Vector2.ZERO
var _press_at := Vector2.INF
var _moved := false
var _took := false


func _init() -> void:
	deletes_selected = true


## The rows the hint bar shows for what a press does now (see the header). Pure of the scene.
func hint_rows(pools_read: bool) -> Array:
	var out: Array = []
	match hold:
		Hold.PLACE:
			out = [{"key": "Release", "action": "Place " + String(WORDS.get(kind, kind))}]
		Hold.MOVE:
			out = [{"key": "Release", "action": "Drop"}]
		Hold.RESIZE:
			out = [{"key": "Release", "action": "Set reach"}]
		_:
			match over:
				Over.MARK:
					out = [{"key": "Drag", "action": "Move"}]
				Over.RING:
					out = [{"key": "Drag", "action": "Resize"}]
				_:
					out = [{"key": "Click", "action": "Place " + String(WORDS.get(kind, kind))}]
			if picked >= 0:
				out.append({"key": "Del", "action": "Remove"})
	if hold != Hold.NONE or picked >= 0:
		out.append({"key": "Esc", "action": "Cancel" if hold != Hold.NONE else "Let go"})
	if not pools_read:
		out.append(OPEN_SKY)
	return out


func has_selection() -> bool:
	return picked >= 0


func took_press() -> bool:
	return _took


## The light under the pointer, and the ring under it, are read each frame (see the header);
## during a hold the held light follows the hand.
func frame(brush: BrushTool) -> void:
	var view := _view(brush)
	if view == null:
		return
	if picked >= 0 and not view.marks.has(picked) and hold == Hold.NONE:
		_pick(-1)
	if hold == Hold.NONE:
		_hover(brush, view)
	elif brush.hit != Vector3.INF:
		_follow(brush, view)
	_lay_hints()


func press(brush: BrushTool) -> bool:
	_took = false
	var view := _view(brush)
	if view == null or brush.editor == null:
		return false
	_hover(brush, view)
	var at := brush.editor.to_map_xz(brush.hit)
	_press_at = at
	_moved = false
	match over:
		Over.MARK:
			_pick(over_id)
			_hold_id = over_id
			held = brush.editor.lights.record(over_id)
			_grab = held["at"] - at
			hold = Hold.MOVE
		Over.RING:
			_hold_id = over_id
			held = brush.editor.lights.record(over_id)
			hold = Hold.RESIZE
		_:
			_hold_id = -1
			held = MapLightIO.record(-1, kind, snap_for(view,kind, at))
			hold = Hold.PLACE
			view.preview(-1, held)
	_took = true
	return false


func end(brush: BrushTool) -> void:
	if hold == Hold.NONE:
		return
	var view := _view(brush)
	var lights := brush.editor.lights if brush.editor != null else null
	var was := hold
	hold = Hold.NONE
	if view != null:
		view.end_preview()
	if lights == null:
		return
	match was:
		Hold.PLACE:
			var id := lights.add_light(kind, held["at"])
			if id >= 0:
				_pick(id)
		Hold.MOVE:
			if _moved:
				lights.change_light(_hold_id, {"at": held["at"]})
		Hold.RESIZE:
			lights.change_light(_hold_id, {"radius": held["radius"]})
	held = {}


func cancel(brush: BrushTool) -> void:
	if hold == Hold.NONE:
		_pick(-1)
		return
	hold = Hold.NONE
	held = {}
	var view := _view(brush)
	if view != null:
		view.end_preview()


func leave(brush: BrushTool) -> void:
	over = Over.GROUND
	over_id = -1
	rows = []
	if hold != Hold.NONE:
		cancel(brush)


## Delete with a light picked: removes it.
func remove_target(brush: BrushTool) -> void:
	delete_picked(brush.editor)


## Removes the picked light (Delete, the pane's Delete button). True when one was removed.
func delete_picked(editor: AuthoringEditor) -> bool:
	if picked < 0 or editor == null:
		return false
	var ok := editor.lights.delete_light(picked)
	_pick(-1)
	return ok


## `at` (map XZ) where a light of `kind` set there stands: a torch within SNAP_M of a drawn wall's
## face is set on the face (see the header).
static func snap_for(view: LightView, of_kind: String, at: Vector2) -> Vector2:
	if of_kind != "torch" or view == null:
		return at
	return snap_to_wall(view.wall_runs(), at)


## `at` set on the face of the nearest wall among `runs` when it lies within SNAP_M of that face,
## else `at`. Pure.
static func snap_to_wall(runs: Array, at: Vector2) -> Vector2:
	var wall := LightView.nearest_wall(runs, at)
	if wall.is_empty() or float(wall["face"]) > SNAP_M:
		return at
	var p: Vector2 = wall["point"]
	var n: Vector2 = wall["normal"]
	return p + n * (float(wall["half"]) + FACE_GAP_M)


## Over a drawn room or corridor the pointer meets its floor, not the rock in front of it: the rock
## stands to the ceiling while the board shows it cut to the ink, so a floor point near a wall's
## foot would otherwise be hidden behind the rock's collision and a light land on the rock.
func hit_surface(
	editor: AuthoringEditor, origin: Vector3, direction: Vector3, ground: Vector3
) -> Vector3:
	var plan := editor.document.rooms as RoomPlan if editor != null else null
	if plan == null or absf(direction.y) < 1e-4:
		return ground
	# The floor's base is a world height (RoomPlan.base_y).
	var t := (plan.base_y - origin.y) / direction.y
	if t <= 0.0:
		return ground
	var p := origin + direction * t
	return p if plan.is_inside(editor.to_map_xz(p)) else ground


## How near the ring's edge a press grabs it (map m) for a light of `radius`.
static func ring_grab(radius: float) -> float:
	return maxf(0.35, radius * 0.07)


func cursor_tint(_brush: BrushTool) -> Color:
	return BrushCursor.PLACE_TINT


func draw_cursor(brush: BrushTool, cursor: BrushCursor) -> void:
	var view := _view(brush)
	if view == null or brush.editor == null:
		return
	var scale := brush.editor.map_scale()
	if hold != Hold.NONE:
		var center := _ground_of(brush, view, _hold_id, held["at"])
		var tint := BrushCursor.PLACE_TINT
		cursor.draw_flat_ring(center, float(held["radius"]) * scale, tint)
		return
	var ring_id := over_id if over != Over.GROUND else picked
	if ring_id >= 0 and view.marks.has(ring_id):
		var r := brush.editor.lights.record(ring_id)
		var center := view.ground_point(ring_id)
		var strong := over == Over.RING or ring_id == picked
		var tint := BrushCursor.PLACE_TINT if strong else _calm(CALM_ALPHA)
		if center != Vector3.INF and not r.is_empty():
			cursor.draw_flat_ring(center, float(r["radius"]) * scale, tint)
		var dot := cursor.camera.unproject_position(view.light_point(ring_id))
		cursor.canvas.draw_arc(dot, 11.0, 0.0, TAU, 32, BrushCursor.SHADOW_COLOR, 5.0, true)
		cursor.canvas.draw_arc(dot, 11.0, 0.0, TAU, 32, tint, 2.0, true)
		if ring_id == picked:
			cursor.canvas.draw_circle(dot, 4.0, tint)
	if over == Over.GROUND and brush.hit != Vector3.INF:
		# The reach a click here would give, faint, and the point it stands on.
		var p: Dictionary = MapLightIO.PRESETS.get(kind, MapLightIO.PRESETS["torch"])
		var at := snap_for(view,kind, brush.editor.to_map_xz(brush.hit))
		var ground := brush.editor.to_world(Vector3(at.x, brush.editor.to_map(brush.hit).y, at.y))
		cursor.draw_flat_ring(ground, float(p["radius"]) * scale, _calm(REACH_ALPHA))
		var dot := cursor.camera.unproject_position(ground)
		cursor.canvas.draw_circle(dot, 3.5, BrushCursor.SHADOW_COLOR)
		cursor.canvas.draw_circle(dot, 2.5, BrushCursor.PLACE_TINT)


## Reads what the pointer is over (MARK, RING or GROUND, and whose).
func _hover(brush: BrushTool, view: LightView) -> void:
	over = Over.GROUND
	over_id = -1
	if not brush.has_pointer or brush.cursor.camera == null:
		return
	var cam := brush.cursor.camera
	var best := MARK_PX
	for id: int in view.marks:
		if id < 0:
			continue
		var p := view.light_point(id)
		if p == Vector3.INF or cam.is_position_behind(p):
			continue
		var d := cam.unproject_position(p).distance_to(brush.pointer)
		if d < best:
			best = d
			over = Over.MARK
			over_id = id
	if over != Over.MARK and brush.hit != Vector3.INF and brush.editor != null:
		# Or the ground at the light's foot, within PICK_M: a mark seen from above is small.
		var foot := brush.editor.to_map_xz(brush.hit)
		var near := PICK_M
		for id: int in view.marks:
			var r := brush.editor.lights.record(id) if id >= 0 else {}
			if not r.is_empty() and (r["at"] as Vector2).distance_to(foot) < near:
				near = (r["at"] as Vector2).distance_to(foot)
				over = Over.MARK
				over_id = id
	if over == Over.MARK:
		_last_hover = over_id
		return
	if brush.hit == Vector3.INF or brush.editor == null:
		return
	var at := brush.editor.to_map_xz(brush.hit)
	for id: int in [picked, _last_hover]:
		if id < 0 or not view.marks.has(id):
			continue
		var r := brush.editor.lights.record(id)
		if r.is_empty():
			continue
		var edge := absf((r["at"] as Vector2).distance_to(at) - float(r["radius"]))
		if edge <= ring_grab(float(r["radius"])):
			over = Over.RING
			over_id = id
			return
	if _last_hover >= 0:
		var r := brush.editor.lights.record(_last_hover)
		var keep := float(r.get("radius", 0.0)) + ring_grab(float(r.get("radius", 0.0)))
		if r.is_empty() or (r["at"] as Vector2).distance_to(at) > keep:
			_last_hover = -1


## One step of a hold: the held light follows the hand (see the header).
func _follow(brush: BrushTool, view: LightView) -> void:
	var at := brush.editor.to_map_xz(brush.hit)
	if _press_at != Vector2.INF and at.distance_to(_press_at) > CLICK_M:
		_moved = true
	match hold:
		Hold.PLACE:
			held["at"] = snap_for(view,kind, at)
		Hold.MOVE:
			if _moved:
				held["at"] = snap_for(view,String(held["kind"]), at + _grab)
		Hold.RESIZE:
			var r := (held["at"] as Vector2).distance_to(at)
			held["radius"] = MapLightIO.clamp_radius(String(held["kind"]), r)
	view.preview(_hold_id, held)


## The world point on the ground under map point `at`: light `id`'s mark's ground when it has one,
## else the map point at the hit's height.
func _ground_of(brush: BrushTool, view: LightView, id: int, at: Vector2) -> Vector3:
	var g := view.ground_point(id)
	if g != Vector3.INF:
		return g
	var y := brush.editor.to_map(brush.hit).y if brush.hit != Vector3.INF else 0.0
	return brush.editor.to_world(Vector3(at.x, y, at.y))


## The calm ring's tint at `alpha`: the place tint paled toward chalk.
static func _calm(alpha: float) -> Color:
	var c := BrushCursor.PLACE_TINT.lightened(0.6)
	c.a = alpha
	return c


func _pick(id: int) -> void:
	if id == picked:
		return
	picked = id
	picked_changed.emit(id)


func _lay_hints() -> void:
	var next := hint_rows(LightPoolField.shared().is_active())
	if next == rows:
		return
	rows = next
	UIManager.set_tool_hints(rows)


func _view(brush: BrushTool) -> LightView:
	if brush.editor == null or not is_instance_valid(brush.editor.map_root):
		return null
	return brush.editor.map_root.get_node_or_null(NodePath(LightView.NODE_NAME)) as LightView
