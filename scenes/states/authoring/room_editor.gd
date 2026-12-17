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
##   active, RoomGround.mirror_change's splice (the rock and the room cut the new plan wants) is a
##   terrain gesture in the same history group, so one undo takes back the record and its ground.
## - A rock edit (carve_box, carve_cave, with `fill_back` the rock put back) is a terrain gesture
##   alone: the rock rasters it touches and the room cut over them are replaced in place under
##   their ids, so the plan record does not change; it reaches a peer as the "terra" op it is.
## A rock edit needs the terrain core and a filled floor; a plan edit on a map without the core
## changes the record alone (there is no ground to carve).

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
## The editor (weak: it owns this object).
var _owner: WeakRef = null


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


## Fills the whole floor with rock up to its ceiling: the starting block. The rooms drawn on it
## stay open. Needs the terrain core.
func fill_rock() -> bool:
	var p := plan()
	if p == null:
		return _refuse(REFUSED_NO_FLOOR)
	if not _editor().terra.active():
		return _refuse(REFUSED_NO_CORE)
	var carve := RoomGround.grid_of(_editor().document)
	carve.fill(p.ceiling_m)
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


# ============================================================================
# Records and history
# ============================================================================


## Puts the plan of JSON form `json` (MapRoomIO.plan_json; {} for no floor) into the document:
## the undo and redo of a plan edit, and a live rooms edit. A form MapRoomIO refuses leaves the
## document as it is (a live edit was checked before it got here).
func apply_plan(json: Dictionary) -> void:
	var doc := _editor().document
	if json.is_empty():
		doc.rooms = null
		return
	var read: Variant = MapRoomIO.plan_from(json, doc.extent_m())
	if read is RoomPlan:
		doc.rooms = read
	else:
		push_warning("RoomEditor: refused a plan: %s" % read)


## The JSON form of `p`, or {} for null.
static func json_of(p: RoomPlan) -> Dictionary:
	return MapRoomIO.plan_json(p) if p != null else {}


## Records the document's plan becoming `after` (null: no floor), with `carve` the rock it holds
## (null: the rock as it stands): one history group of the record and, with the core active, the
## terrain gesture of the mirror splice (see the header). False with last_refusal set when the
## plan breaks a rule MapRoomIO holds or the session refuses the splice.
func _change(label: String, after: RoomPlan, carve: RoomCarve = null) -> bool:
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
	var m := RoomGround.mirror_change(doc, after, carve) if core else {"change": {}, "plan": after}
	var change: Dictionary = m["change"]
	var before := json_of(doc.rooms as RoomPlan)
	var wanted := json_of(m["plan"] as RoomPlan)
	if not change.is_empty() and e.terra.edit(change) < 0:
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
