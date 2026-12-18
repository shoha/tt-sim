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
## One point. The pointer's point (hit_surface) is the light's foot, aimed by Place's one rule
## (LightFloor.aim): the floor under the hand, also through a near stub or the ink cap (`through`),
## so the mark, the reach ring's centre and the pool all stand where the hand is. Where that floor
## is hidden behind a stub the wall stays whole under PlaceBrush.stub_look's STUB_DASHED, and
## the foot's dot draws over it with the reach ring only where its floor is seen; under STUB_PEEK
## the stub opens round the line of sight to the foot as it does for Place (wall_peek, the same
## room_peek). The foot and its dot draw over the world. A point that lands in rock comes in to a
## floor within LightFloor.AIM_REACH_M; with none that near, or on another light's stand
## (`on_stand`), the cursor is the refused ring at the hand
## (Place's own refused mark, BrushCursor.draw_refused_ring, the size of the light's footprint and
## never smaller than Place's marker: refused_radius), the hint row's Click chip stands off in place
## (on a stand saying why, PlaceBrush.STAND_TEXT) and a press places nothing (`refused`).
##
## The reach ring is the shared ring stroke (BrushCursor.ring_strokes), drawn only where the reach
## lands on floor or open ground seen over the stubs (LightFloor.is_seen_over_cut) and never under
## the hint row: faint at rest and on hover, the place tint when its light is picked or the pointer
## is on its edge.
##
## A hold writes nothing until its release: each step shows the light through LightView.preview
## (one source set in the pool field, its mark moved; the field rasters once a frame for the
## newest step), and the release is one LightEditor edit, one history entry and one live op. The
## hint row says what a press will do here (hint_rows), in key chips only.

## The picked light changed (its id, or -1): the pane's Delete button and the tiles' caption
## follow it.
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
## Each kind's word in the hint row.
const WORDS := {"torch": "torch", "lamp": "lamp", "hearth": "hearth", "shaft": "daylight"}
## The faint ring of a hovered light, and of the reach a click would give: the shared stroke at
## this share of its weight.
const CALM_ALPHA := 0.5
const REACH_ALPHA := 0.32
## The ring's points, and the band over the window's bottom edge it never enters (the hint row's).
const RING_POINTS := 72
const HINT_CLEAR_PX := 64.0
## The shortest piece of a reach ring drawn (screen px): a shorter piece reads as a stray dash.
const MIN_RUN_PX := 60.0
## The refused mark's tint (over rock with no floor near): the board's refusal red, as Place's.
const REFUSED_TINT := BrushCursor.REFUSED_TINT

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
## True while the pointer is over rock with no floor near or on another light's stand (see the
## header): nothing is placed.
var refused := false
## True while the point is refused because it lies on another light's stand (LightMarks.on_stand).
var on_stand := false
## True while the foot is a floor hidden behind a stub or the ink cap (LightFloor.aim's `through`).
var through := false

## How open the stub in front of a hidden foot stands (0..1), and where (wall_peek).
var _peek := 0.0
var _peek_at := Vector3.ZERO
## The light hovered last: its ring stays grabbable while the pointer is inside its reach.
var _last_hover := -1
var _hold_id := -1
var _grab := Vector2.ZERO
var _press_at := Vector2.INF
var _moved := false
var _took := false
var _floor: LightFloor = null
## The last foot a hold had (map XZ): over rock with no floor near, the held light stays there.
var _last_foot := Vector2.INF


func _init() -> void:
	deletes_selected = true


## The rows the hint bar shows for what a press does now (see the header), key chips only. Pure of
## the scene.
func hint_rows() -> Array:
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
					# Refused, the Click chip stands off in place, as Place's, and on another
					# light's stand says why.
					out = [{"key": "Click", "action": "Place " + String(WORDS.get(kind, kind))}]
					if refused:
						out[0]["off"] = true
						if on_stand:
							out[0]["action"] = PlaceBrush.STAND_TEXT
			if picked >= 0:
				out.append({"key": "Del", "action": "Delete"})
	if hold != Hold.NONE or picked >= 0:
		out.append({"key": "Esc", "action": "Cancel" if hold != Hold.NONE else "Let go"})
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
	_open_peek(brush)
	_lay_hints()


func press(brush: BrushTool) -> bool:
	_took = false
	var view := _view(brush)
	if view == null or brush.editor == null:
		return false
	_hover(brush, view)
	if brush.hit == Vector3.INF or (refused and over == Over.GROUND):
		return false
	var at := brush.editor.to_map_xz(brush.hit)
	_press_at = at
	_last_foot = at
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
	_peek = 0.0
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


## The pointer's point is the light's foot, the hand's aim through the near wall (LightFloor.aim,
## Place's rule; see the header "One point"), with `through` set where that floor is hidden behind a
## stub or the ink cap. Over rock with no floor within reach it is the ray's point on the cut's
## plane, where the refused ring is drawn, and `refused` is set; on another light's stand (any light
## but the one held) `refused` and `on_stand` are set. On a map without a floor, or over open
## ground, it is the terrain hit.
func hit_surface(
	editor: AuthoringEditor, origin: Vector3, direction: Vector3, ground: Vector3
) -> Vector3:
	refused = false
	on_stand = false
	through = false
	var f := _floor_of(editor)
	if f == null:
		return ground
	var o := editor.to_map(origin)
	var d := editor.to_map(origin + direction) - o
	var aimed := f.aim(o, d)
	if aimed.is_empty():
		refused = true
		var cut := RoomLook.cut_of(f.plan.floor_span()).y
		var t := (cut - o.y) / d.y if absf(d.y) > 1e-5 else -1.0
		return editor.to_world(o + d * t) if t > 0.0 else ground
	if bool(aimed["open"]):
		return ground
	through = bool(aimed["through"])
	var at: Vector3 = aimed["at"]
	on_stand = LightMarks.on_stand(_others(editor), Vector2(at.x, at.z))
	refused = on_stand
	return editor.to_world(at)


## The map's lights but the one a hold carries (a light moved over its own stand is not refused).
func _others(editor: AuthoringEditor) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for l: Dictionary in editor.document.lights:
		if hold == Hold.NONE or int(l.get("id", -1)) != _hold_id:
			out.append(l)
	return out


## The patch the stub in front of a hidden foot opens (PlaceBrush.STUB_PEEK, the same room_peek as
## Place's): world centre in xyz, how open in w (0 closed).
func wall_peek(_brush: BrushTool) -> Vector4:
	if _peek <= 0.0:
		return Vector4.ZERO
	return Vector4(_peek_at.x, _peek_at.y, _peek_at.z, _peek)


## Opens the stub in front of the foot while the foot is a floor hidden behind it and the hand
## places or carries a light there (see wall_peek), closing it over PlaceBrush.PEEK_S otherwise.
func _open_peek(brush: BrushTool) -> void:
	var carrying := hold == Hold.PLACE or hold == Hold.MOVE
	var open := (
		PlaceBrush.stub_look == PlaceBrush.STUB_PEEK
		and _floor != null
		and through
		and not refused
		and brush.hit != Vector3.INF
		and (carrying or (hold == Hold.NONE and over == Over.GROUND))
	)
	if open:
		_peek_at = brush.hit
	var still := UiMotion.reduced()
	var dt := brush.get_process_delta_time()
	var rate := 1.0 if still else minf(dt, PlaceBrush.GLIDE_FRAME_S) / PlaceBrush.PEEK_S
	_peek = move_toward(_peek, 1.0 if open else 0.0, rate)


## The floor of `editor`'s plan, rebuilt when the plan changes (each edit replaces it).
func _floor_of(editor: AuthoringEditor) -> LightFloor:
	var plan := editor.document.rooms as RoomPlan if editor != null else null
	if plan == null:
		_floor = null
	elif _floor == null or _floor.plan != plan:
		_floor = LightFloor.of(editor.document)
	return _floor


## How near the ring's edge a press grabs it (map m) for a light of `radius`.
static func ring_grab(radius: float) -> float:
	return maxf(0.35, radius * 0.07)


func cursor_tint(_brush: BrushTool) -> Color:
	return BrushCursor.PLACE_TINT


func draw_cursor(brush: BrushTool, cursor: BrushCursor) -> void:
	var view := _view(brush)
	if view == null or brush.editor == null:
		return
	if hold != Hold.NONE:
		var foot := _ground_of(brush, view, _hold_id, held["at"])
		_draw_reach(brush, cursor, foot, float(held["radius"]), BrushCursor.PLACE_TINT)
		_draw_foot(cursor, foot, BrushCursor.PLACE_TINT, true)
		return
	var ring_id := over_id if over != Over.GROUND else picked
	if ring_id >= 0 and view.marks.has(ring_id):
		var r := brush.editor.lights.record(ring_id)
		var foot := view.ground_point(ring_id)
		var strong := over == Over.RING or ring_id == picked
		var tint := BrushCursor.PLACE_TINT if strong else _faint(CALM_ALPHA)
		if foot != Vector3.INF and not r.is_empty():
			_draw_reach(brush, cursor, foot, float(r["radius"]), tint)
			_draw_foot(cursor, foot, tint, ring_id == picked)
	if over != Over.GROUND or brush.hit == Vector3.INF:
		return
	if refused:
		# Over rock with no floor near, or on another light's stand: the refused ring at the hand.
		cursor.draw_refused_ring(brush.hit, refused_radius(kind))
		return
	# The reach a click here would give, faint, on the point it stands on.
	var p: Dictionary = MapLightIO.PRESETS.get(kind, MapLightIO.PRESETS["torch"])
	var at := snap_for(view, kind, brush.editor.to_map_xz(brush.hit))
	var foot := brush.editor.to_world(Vector3(at.x, brush.editor.to_map(brush.hit).y, at.y))
	_draw_reach(brush, cursor, foot, float(p["radius"]), _faint(REACH_ALPHA))
	_draw_dot(cursor, cursor.camera.unproject_position(foot), 3.5, BrushCursor.PLACE_TINT)


## The reach ring of a light at world point `foot` with map `radius`, in the shared ring stroke
## (BrushCursor.ring_strokes) in `tint`, drawn only over the floor region the light stands on (its
## room, corridor or cave floor: LightFloor.body_at) where the camera sees it (not floor hidden
## behind a near wall's rock top), above the hint row, and only in pieces at least MIN_RUN_PX
## long on screen, so no stray dash lands on a wall line (see the header).
func _draw_reach(
	brush: BrushTool, cursor: BrushCursor, foot: Vector3, radius: float, tint: Color
) -> void:
	var centre := brush.editor.to_map(foot)
	var f := _floor_of(brush.editor)
	var region := f.body_at(Vector2(centre.x, centre.z)) if f != null else -1
	var bottom := cursor.canvas.size.y - HINT_CLEAR_PX
	var run := PackedVector2Array()
	var run_px := 0.0
	var strokes := BrushCursor.ring_strokes(tint)
	# Toward the camera in the map frame: a floor point hidden by a near wall's rock top is skipped.
	var toward := brush.editor.to_map(foot + cursor.camera.global_transform.basis.z) - centre
	for i in RING_POINTS + 1:
		var a := TAU * float(i) / float(RING_POINTS)
		var xz := Vector2(centre.x + cos(a) * radius, centre.z + sin(a) * radius)
		var screen := cursor.camera.unproject_position(
			brush.editor.to_world(Vector3(xz.x, centre.y + 0.05, xz.y))
		)
		var keep := (
			screen.y < bottom
			and (
				f == null
				or (
					f.in_region(region, xz)
					and f.is_seen_over_cut(Vector3(xz.x, centre.y, xz.y), toward)
				)
			)
		)
		if keep:
			if not run.is_empty():
				run_px += run[run.size() - 1].distance_to(screen)
			run.append(screen)
		if (not keep or i == RING_POINTS) and run.size() > 1 and run_px >= MIN_RUN_PX:
			for stroke: Array in strokes:
				cursor.canvas.draw_polyline(run, stroke[0], stroke[1], true)
		if not keep:
			run = PackedVector2Array()
			run_px = 0.0


## The refused ring's world radius for a light of `kind`: its footprint (LightMarks.STAND_M), never
## smaller than Place's marker (PlaceBrush.PLACE_MARKER_M), so the two tools refuse with one mark.
## Pure.
static func refused_radius(light_kind: String) -> float:
	return maxf(float(LightMarks.STAND_M.get(light_kind, 0.0)), PlaceBrush.PLACE_MARKER_M)


## The light's foot on screen: a ring of the tint, filled when its light is picked or held.
static func _draw_foot(cursor: BrushCursor, foot: Vector3, tint: Color, filled: bool) -> void:
	var dot := cursor.camera.unproject_position(foot)
	cursor.canvas.draw_arc(dot, 9.0, 0.0, TAU, 32, BrushCursor.SHADOW_COLOR, 5.0, true)
	cursor.canvas.draw_arc(dot, 9.0, 0.0, TAU, 32, tint, 2.0, true)
	if filled:
		cursor.canvas.draw_circle(dot, 3.5, tint)


## The small dot at screen point `at`, `r` px, in `tint` over its shadow.
static func _draw_dot(cursor: BrushCursor, at: Vector2, r: float, tint: Color) -> void:
	cursor.canvas.draw_circle(at, r + 1.0, BrushCursor.SHADOW_COLOR)
	cursor.canvas.draw_circle(at, r, tint)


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
		if id == picked:
			# The picked light's filled foot ring is a handle too: over it a press moves the light.
			var g := view.ground_point(id)
			if g != Vector3.INF:
				d = minf(d, cam.unproject_position(g).distance_to(brush.pointer))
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
	if refused and hold != Hold.RESIZE:
		# Over rock with no floor near, or on another light's stand: the held light stays at its
		# last foot.
		return
	_last_foot = at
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


## The faint ring's tint: the place tint at `alpha`, so the shared stroke's ink and glow fade with
## it.
static func _faint(alpha: float) -> Color:
	var c := BrushCursor.PLACE_TINT
	c.a = alpha
	return c


func _pick(id: int) -> void:
	if id == picked:
		return
	picked = id
	picked_changed.emit(id)


func _lay_hints() -> void:
	var next := hint_rows()
	if next == rows:
		return
	rows = next
	UIManager.set_tool_hints(rows)


func _view(brush: BrushTool) -> LightView:
	if brush.editor == null or not is_instance_valid(brush.editor.map_root):
		return null
	return brush.editor.map_root.get_node_or_null(NodePath(LightView.NODE_NAME)) as LightView
