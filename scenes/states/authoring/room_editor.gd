class_name RoomEditor
extends RefCounted

## AuthoringEditor's edits of the map's enclosed floor (`AuthoringEditor.rooms`; the model is
## docs/systems/rooms.md): making and removing the floor, filling it with rock and carving the
## rock, and adding, changing and deleting its rooms, corridors and doorways. Map XZ in and out.
##
## Two kinds of edit, each one history entry with an exact undo:
## - A plan edit (the floor, fill, rooms, corridors, openings) replaces the plan record whole:
##   the history part holds its JSON form before and after (MapRoomIO.plan_json), and apply_plan()
##   is both its undo and redo and the live "rooms" edit a peer applies. With the terrain core
##   active, RoomGround.mirror_change's splice (the rock, the room cut and the floors' paint coats
##   the new plan wants, after the surface table its floors need) is a terrain gesture in the same
##   history group, so one undo takes back the record and its ground.
## - A rock edit (carve_box, carve_cave, with `fill_back` the rock put back) is a terrain gesture
##   alone: the rock rasters it touches and the room cut over them are replaced in place under
##   their ids, so the plan record does not change; it reaches a peer as the "terra" op it is.
## A rock edit needs the terrain core and a filled floor; a plan edit on a map without the core
## changes the record alone (there is no ground to carve).
##
## The held drag (the Rooms tool's gestures): begin_held(), then hold() once per pointer step with
## the plan the hand makes now, then release_held() or cancel_held(). A step puts its plan in the
## document and the room cut's splice into the terrain session inside one open terrain gesture,
## outside the history, so the walls, the ink's hole and the floor follow the hand. The release
## takes the steps back inside the final edit's own terrain gesture (the session's inverse of every
## step, applied before the final splice in the same stage, so the ground never shows the plan
## before the drag) and records the final plan as an ordinary plan edit: one history group, one
## "rooms" live op and one "terra" op, whatever the steps. A cancel, or a release whose plan is
## refused, applies the same inverse and puts the plan object from before the drag back, so the
## document ends byte-equal to before the press. The view skips its rock outline while held
## (RoomView.hold).

## Why the last edit made nothing (last_refusal).
const REFUSED_NO_FLOOR := &"no_floor"
const REFUSED_HAS_FLOOR := &"has_floor"
const REFUSED_NO_CORE := &"no_core"
const REFUSED_NO_ROCK := &"no_rock"
const REFUSED_MISSING := &"missing"
const REFUSED_INVALID := &"invalid"
const REFUSED_SESSION := &"session"

## Why the last edit made nothing, or &"".
var last_refusal: StringName = &""
## Why MapRoomIO refused the last invalid plan, or "".
var last_problem: String = ""
## Microseconds the last hold() took (the plan check, the splice and the session's edit).
var last_hold_usec := 0
## The editor (weak: it owns this object).
var _owner: WeakRef = null
## True between begin_held() and its release or cancel.
var _held := false
## The document's plan object as the held drag began.
var _held_before: RoomPlan = null
## The floor's rock as the held drag began (read once: a drag cannot change it).
var _held_rock: RoomCarve = null


static func create(editor: AuthoringEditor) -> RoomEditor:
	var rooms := RoomEditor.new()
	rooms._owner = weakref(editor)
	return rooms


func _editor() -> AuthoringEditor:
	return _owner.get_ref() as AuthoringEditor


## A copy of the document's plan with its board set to the map, or null when the map has no
## floor.
func plan() -> RoomPlan:
	var doc := _editor().document
	var current := doc.rooms as RoomPlan
	if current == null:
		return null
	var out := current.copy()
	out.board = Rect2(-doc.extent_m() * 0.5, doc.extent_m())
	return out


# ============================================================================
# The floor and its rock
# ============================================================================


## Makes the map's floor: a plan with no rooms, its base at world Y `base_y` and its rock `ceiling`
## tall once filled. Refused when the map has a floor.
func make_floor(base_y: float, ceiling := RoomPlan.CEILING_M) -> bool:
	if _editor().document.rooms != null:
		return _refuse(REFUSED_HAS_FLOOR)
	var p := RoomPlan.new()
	p.base_y = base_y
	p.ceiling_m = ceiling
	return _change("Make floor", p)


## Removes the floor, its rooms and its rock.
func remove_floor() -> bool:
	if _editor().document.rooms == null:
		return _refuse(REFUSED_NO_FLOOR)
	return _change("Remove floor", null)


## Fills the whole floor with rock up to its ceiling, all but the board's rim
## (RoomGround.RIM_M, where the ink draws the map's edge): the starting block. The rooms drawn on
## it stay open. Needs the terrain core.
func fill_rock() -> bool:
	var p := plan()
	if p == null:
		return _refuse(REFUSED_NO_FLOOR)
	if not _editor().terra.active():
		return _refuse(REFUSED_NO_CORE)
	var carve := RoomGround.grid_of(_editor().document)
	carve.fill(p.ceiling_m)
	carve.clear_rim(RoomGround.RIM_M)
	return _change("Fill rock", p, carve)


## A square-brush dab: the box of half size `half` around `at` carved to the floor (with
## `fill_back`, rock put back up to the ceiling).
func carve_box(at: Vector2, half: Vector2, fill_back := false) -> bool:
	var p := _rock_plan()
	if p == null:
		return false
	var carve := RoomGround.rock_of(_editor().document, p)
	var r := carve.carve_box(at, half, 0.0, fill_back, p.ceiling_m)
	return _rock_edit("Carve rock" if not fill_back else "Fill rock", p, carve, r)


## A cave-brush dab of radius `radius` around `at` (with `fill_back`, a dome of rock put back),
## its facets from `seed`.
func carve_cave(at: Vector2, radius: float, seed: int, fill_back := false) -> bool:
	var p := _rock_plan()
	if p == null:
		return false
	var carve := RoomGround.rock_of(_editor().document, p)
	var r := carve.carve_soft(at, radius, 0.0, fill_back, p.ceiling_m, seed)
	return _rock_edit("Carve cave" if not fill_back else "Fill cave", p, carve, r)


# ============================================================================
# Rooms, corridors and openings
# ============================================================================


## Adds room `record` (RoomPlan.rect_room's form; its id is replaced by a free one). Returns the
## id, or -1 with last_refusal set.
func add_room(record: Dictionary) -> int:
	var p := plan()
	if p == null:
		_refuse(REFUSED_NO_FLOOR)
		return -1
	var r := record.duplicate(true)
	r["id"] = p.next_id()
	p.rooms.append(r)
	return int(r["id"]) if _change("Add room", p) else -1


## Replaces room `id` with `record` (its id kept): a move, resize, restyle or new height.
func change_room(id: int, record: Dictionary) -> bool:
	var p := plan()
	var i := p.room_index(id) if p != null else -1
	if i < 0:
		return _refuse(REFUSED_MISSING)
	var r := record.duplicate(true)
	r["id"] = id
	p.rooms[i] = r
	return _change("Change room", p)


## Moves room `id` by `delta` (map meters), its doorways with it.
func move_room(id: int, delta: Vector2) -> bool:
	var p := plan()
	var i := p.room_index(id) if p != null else -1
	if i < 0:
		return _refuse(REFUSED_MISSING)
	var r: Dictionary = p.rooms[i]
	var outline: PackedVector2Array = r["outline"]
	for k in outline.size():
		outline[k] += delta
	r["outline"] = outline
	for o: Dictionary in r["openings"]:
		o["at_xz"] = (o["at_xz"] as Vector2) + delta
	return _change("Move room", p)


## Deletes room `id`.
func delete_room(id: int) -> bool:
	var p := plan()
	var i := p.room_index(id) if p != null else -1
	if i < 0:
		return _refuse(REFUSED_MISSING)
	p.rooms.remove_at(i)
	return _change("Delete room", p)


## Adds corridor `record` (RoomPlan.corridor's form; its id is replaced by a free one). Returns
## the id, or -1 with last_refusal set.
func add_corridor(record: Dictionary) -> int:
	var p := plan()
	if p == null:
		_refuse(REFUSED_NO_FLOOR)
		return -1
	var c := record.duplicate(true)
	c["id"] = p.next_id()
	p.corridors.append(c)
	return int(c["id"]) if _change("Add corridor", p) else -1


## Replaces corridor `id` with `record` (its id kept).
func change_corridor(id: int, record: Dictionary) -> bool:
	var p := plan()
	var i := p.corridor_index(id) if p != null else -1
	if i < 0:
		return _refuse(REFUSED_MISSING)
	var c := record.duplicate(true)
	c["id"] = id
	p.corridors[i] = c
	return _change("Change corridor", p)


## Deletes corridor `id`.
func delete_corridor(id: int) -> bool:
	var p := plan()
	var i := p.corridor_index(id) if p != null else -1
	if i < 0:
		return _refuse(REFUSED_MISSING)
	p.corridors.remove_at(i)
	return _change("Delete corridor", p)


## Adds doorway `record` (RoomPlan.opening's form) to room `room_id`.
func add_opening(room_id: int, record: Dictionary) -> bool:
	var p := plan()
	var i := p.room_index(room_id) if p != null else -1
	if i < 0:
		return _refuse(REFUSED_MISSING)
	(p.rooms[i]["openings"] as Array).append(record.duplicate(true))
	return _change("Add doorway", p)


## Replaces doorway `index` of room `room_id` with `record`.
func change_opening(room_id: int, index: int, record: Dictionary) -> bool:
	var p := plan()
	var i := p.room_index(room_id) if p != null else -1
	if i < 0 or index < 0 or index >= (p.rooms[i]["openings"] as Array).size():
		return _refuse(REFUSED_MISSING)
	p.rooms[i]["openings"][index] = record.duplicate(true)
	return _change("Change doorway", p)


## Deletes doorway `index` of room `room_id`.
func delete_opening(room_id: int, index: int) -> bool:
	var p := plan()
	var i := p.room_index(room_id) if p != null else -1
	if i < 0 or index < 0 or index >= (p.rooms[i]["openings"] as Array).size():
		return _refuse(REFUSED_MISSING)
	(p.rooms[i]["openings"] as Array).remove_at(index)
	return _change("Delete doorway", p)


## Makes the floor at world Y `base_y` and fills it with rock, as one history entry: the Rooms
## tool's "Fill the map with rock". Refused, with nothing changed, when the map has a floor or
## the rock cannot be filled (no terrain core).
func start_floor(base_y: float) -> bool:
	var e := _editor()
	if e.document.rooms != null:
		return _refuse(REFUSED_HAS_FLOOR)
	if not e.terra.active():
		return _refuse(REFUSED_NO_CORE)
	var opened := not e.history.is_grouping()
	if opened:
		e.history.begin_group()
	var ok := make_floor(base_y) and fill_rock()
	if opened:
		e.history.end_group("Start enclosed floor")
	return ok


# ============================================================================
# The held drag
# ============================================================================


## True between begin_held() and its release or cancel.
func is_held() -> bool:
	return _held


## Opens a held drag over the document's plan (see the header). Refused on a map without a floor.
func begin_held() -> bool:
	last_refusal = &""
	last_problem = ""
	var e := _editor()
	if e.document.rooms == null:
		return _refuse(REFUSED_NO_FLOOR)
	if _held:
		cancel_held()
	e.commit_prop_edit()
	if e.is_stroking():
		e.end_stroke()
	_held = true
	_held_before = e.document.rooms as RoomPlan
	if e.terra.active():
		e.terra.prepare_gesture()
		e.terra.begin_gesture()
		_held_rock = RoomGround.rock_of(e.document, _held_before)
	_view_hold(true)
	return true


## One step of the held drag: the document shows plan `after` (a copy of plan() changed by the
## gesture) and the room cut follows it. False, with last_problem saying why, when MapRoomIO
## refuses it: the document keeps the last step it took.
func hold(after: RoomPlan) -> bool:
	last_refusal = &""
	last_problem = ""
	if not _held:
		return false
	var started := Time.get_ticks_usec()
	var e := _editor()
	var doc := e.document
	var problem: Variant = MapRoomIO.plan_from(json_of(after), doc.extent_m())
	if problem is String:
		last_problem = problem
		last_hold_usec = Time.get_ticks_usec() - started
		return _refuse(REFUSED_INVALID)
	var shown := after.copy()
	if e.terra.is_open():
		var m := RoomGround.mirror_change(doc, after, _held_rock, true)
		var change: Dictionary = m["change"]
		if not _set_surfaces(m) or (not change.is_empty() and e.terra.edit(change) < 0):
			last_hold_usec = Time.get_ticks_usec() - started
			return _refuse(REFUSED_SESSION)
		shown = m["plan"]
	doc.rooms = shown
	last_hold_usec = Time.get_ticks_usec() - started
	return true


## Ends the held drag keeping the plan its last step showed, as one plan edit labeled `label`
## (see the header). False when no step changed the plan (nothing is recorded) or the final plan
## is refused (the document goes back as cancel_held() leaves it).
func release_held(label: String) -> bool:
	if not _held:
		return false
	var e := _editor()
	var after := e.document.rooms as RoomPlan
	var same := (
		after == _held_before
		or (after.rooms == _held_before.rooms and after.corridors == _held_before.corridors)
	)
	if same:
		cancel_held()
		return false
	_held = false
	var revert: Array = e.terra.abandon_gesture() if e.terra.is_open() else []
	e.document.rooms = _held_before
	_held_before = null
	_held_rock = null
	_view_hold(false)
	var ok := _change(label, after, null, revert)
	# Refused before its gesture opened: the steps are still in the session.
	if not ok and last_refusal == REFUSED_INVALID:
		for edit: Dictionary in revert:
			e.terra.edit(edit)
	return ok


## Drops the held drag: the session takes every step back and the plan from before the press is
## the document's again, so the document ends as it was.
func cancel_held() -> void:
	if not _held:
		return
	var e := _editor()
	_held = false
	if e.terra.is_open():
		for edit: Dictionary in e.terra.abandon_gesture():
			e.terra.edit(edit)
	e.document.rooms = _held_before
	_held_before = null
	_held_rock = null
	_view_hold(false)


## Tells the map's RoomView a held drag began or ended (RoomView.hold).
func _view_hold(on: bool) -> void:
	var root := _editor().map_root
	if not is_instance_valid(root):
		return
	var view := root.get_node_or_null(NodePath(RoomView.NODE_NAME)) as RoomView
	if view != null:
		view.hold(on)


# ============================================================================
# Records and history
# ============================================================================


## Puts the plan of JSON form `json` (MapRoomIO.plan_json; {} for no floor) into the document:
## the undo and redo of a plan edit, and a live rooms edit. A form MapRoomIO refuses leaves the
## document as it is (a live edit was checked before it got here).
## The scatter regrows over what the plan change uncovered or covered (regrow_area), so plants are
## cleared from the rock wherever it stands (RoomGround.off_rock).
func apply_plan(json: Dictionary) -> void:
	var doc := _editor().document
	var before := doc.rooms as RoomPlan
	if json.is_empty():
		doc.rooms = null
	else:
		var read: Variant = MapRoomIO.plan_from(json, doc.extent_m())
		if not read is RoomPlan:
			push_warning("RoomEditor: refused a plan: %s" % read)
			return
		doc.rooms = read
	var area := regrow_area(before, doc.rooms as RoomPlan, doc.extent_m())
	var scatter := _editor().scatter
	if is_instance_valid(scatter) and area.has_area():
		scatter.request_region(area)


## The map rect whose plants a plan change from `before` to `after` can change: the whole map when
## the floor or its rock appears or goes, else the boxes of the holes either plan has that the
## other lacks; empty when they match. Pure.
static func regrow_area(before: RoomPlan, after: RoomPlan, extent: Vector2) -> Rect2:
	var whole := Rect2(-extent * 0.5, extent)
	if (before == null) != (after == null):
		return whole
	if before == null:
		return Rect2()
	if before.rock_ids != after.rock_ids and (before.rock_ids.is_empty() or after.rock_ids.is_empty()):
		return whole
	var a := before.holes()
	var b := after.holes()
	var area := Rect2()
	for pair: Array in [[a, b], [b, a]]:
		for h: PackedVector2Array in pair[0]:
			if h in pair[1]:
				continue
			var box := RoomGesture.box_of(h)
			area = box if not area.has_area() else area.merge(box)
	return area


## The JSON form of `p`, or {} for null.
static func json_of(p: RoomPlan) -> Dictionary:
	return MapRoomIO.plan_json(p) if p != null else {}


## Records the document's plan becoming `after` (null: no floor), with `carve` the rock it holds
## (null: the rock as it stands): one history group of the record and, with the core active, the
## terrain gesture of the mirror splice (see the header). False with last_refusal set when the
## plan breaks a rule MapRoomIO holds or the session refuses the splice. `revert` (a held drag's
## steps taken back, newest first) is applied to the session once the gesture is open, before the
## splice is built: the ground goes from the last step to the final plan in one stage.
func _change(label: String, after: RoomPlan, carve: RoomCarve = null, revert: Array = []) -> bool:
	last_refusal = &""
	last_problem = ""
	var e := _editor()
	var doc := e.document
	if after != null:
		var problem: Variant = MapRoomIO.plan_from(json_of(after), doc.extent_m())
		if problem is String:
			last_problem = problem
			return _refuse(REFUSED_INVALID)
	e.commit_prop_edit()
	if e.is_stroking():
		e.end_stroke()
	var core := e.terra.active()
	e.terra.prepare_gesture()
	if core:
		# Opened first: an undo still queued reaches the document before the mirror reads it.
		e.terra.begin_gesture()
		var s := e.terra.session()
		for edit: Dictionary in revert:
			s.apply(edit)
	var m := RoomGround.mirror_change(doc, after, carve) if core else {"change": {}, "plan": after}
	var change: Dictionary = m["change"]
	var before := json_of(doc.rooms as RoomPlan)
	var wanted := json_of(m["plan"] as RoomPlan)
	if (core and not _set_surfaces(m)) or (not change.is_empty() and e.terra.edit(change) < 0):
		e.terra.abandon_gesture()
		push_warning("RoomEditor: the session refused the floor's splice")
		return _refuse(REFUSED_SESSION)
	var grouped := not change.is_empty() and not e.history.is_grouping()
	if grouped:
		e.history.begin_group()
	apply_plan(wanted)
	var entry := {
		"label": label,
		"undo": apply_plan.bind(before),
		"redo": apply_plan.bind(wanted),
		"bytes": var_to_bytes(before).size() + var_to_bytes(wanted).size(),
	}
	e.history.record(entry)
	if change.is_empty():
		if core:
			e.terra.abandon_gesture()
		e.edited.emit()
		return true
	e.terra.end_gesture(label, {})
	if grouped:
		e.history.end_group(label)
	return true


## Sends the surface table a mirror_change() result `m` asks for (its floors' surfaces) as a
## "surfaces" edit of the open terrain gesture, before its splice, so an undo restores the table
## with the coats that name it. True when there is none or the session took it.
func _set_surfaces(m: Dictionary) -> bool:
	var names: PackedStringArray = m.get("surfaces", PackedStringArray())
	return names.is_empty() or _editor().terra.edit({"op": "surfaces", "names": names}) >= 0


## The rock edit of `carve` over sample rect `r`: one terrain gesture of the replace edits
## (RoomGround.carve_edits). True when it changed the ground.
func _rock_edit(label: String, p: RoomPlan, carve: RoomCarve, r: Rect2i) -> bool:
	var e := _editor()
	e.commit_prop_edit()
	if e.is_stroking():
		e.end_stroke()
	e.terra.prepare_gesture()
	e.terra.begin_gesture()
	for change: Dictionary in RoomGround.carve_edits(p, carve, r):
		if e.terra.edit(change) < 0:
			push_warning("RoomEditor: the session refused a rock edit")
	return not e.terra.end_gesture(label, {}).is_empty()


## The plan when a rock edit may go on (a floor filled with rock and the core active), else null
## with last_refusal set.
func _rock_plan() -> RoomPlan:
	last_refusal = &""
	var p := plan()
	if p == null:
		_refuse(REFUSED_NO_FLOOR)
		return null
	if not _editor().terra.active():
		_refuse(REFUSED_NO_CORE)
		return null
	if p.rock_ids.is_empty():
		_refuse(REFUSED_NO_ROCK)
		return null
	return p


func _refuse(why: StringName) -> bool:
	last_refusal = why
	return false
