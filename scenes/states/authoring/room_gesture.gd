class_name RoomGesture
extends RefCounted

## One gesture of the Rooms tool (RoomBrush; docs/systems/rooms.md "The tool"): what a press
## starts, told by what lies under it, and the plan the hand makes as it moves. No mode buttons:
##
## - On rock: a drag draws a new room, the rectangle from the press to the pointer (NEW_ROOM); a
##   click lets the selection go.
## - On a room's edge (within EDGE_REACH_M of its outline): a drag moves that edge along its normal
##   (RESIZE); a click opens a doorway there, or closes the one there (DOOR).
## - Inside the selected room: a drag moves it, doorways with it (MOVE); a click keeps it selected.
## - Inside another room, or a corridor: a drag draws a corridor from the press, axis-snapped
##   (NEW_CORRIDOR); a click selects it.
##
## A drag from inside a room is a move only once the room is selected (a click first), so a move
## and a corridor never share a press: the hint line says which a press will make. Every point snaps
## to SNAP_M. A corridor's doorways are the plan's own derive (where it meets a room's wall).
##
## A gesture is made at the press (begin(), which pick()s) over the plan as it stood then, and
## plan_at() builds, for any pointer point, that plan changed by the gesture: a fresh copy, never
## the press's plan itself, so a step can always be refused and the next one starts from the press
## again.

## What lies under a point (pick()).
const ROCK := &"rock"
const EDGE := &"edge"
const ROOM := &"room"
const CORRIDOR := &"corridor"
## What a press starts (kind).
const NEW_ROOM := &"new_room"
const NEW_CORRIDOR := &"new_corridor"
const RESIZE := &"resize"
const MOVE := &"move"
const DOOR := &"door"
const SELECT := &"select"
const DESELECT := &"deselect"

const SNAP_M := 0.5
## A press this close to a room's outline (map meters) takes its edge.
const EDGE_REACH_M := 0.6
## The least side of a drawn or resized room.
const MIN_ROOM_M := 2.0
## A corridor's width, and the least length a drag draws one at.
const CORRIDOR_WIDTH_M := 3.0
const MIN_CORRIDOR_M := 1.0
const DOOR_WIDTH_M := 1.2
## A doorway keeps this far from its wall's corners (the wall's piers).
const DOOR_CORNER_M := RoomPlan.MOUTH_PIERS_M + 0.6

## The gesture this press makes (a kind above) once dragged, and once clicked.
var kind: StringName = NEW_ROOM
var click: StringName = DESELECT
## The room or corridor under the press, or -1, and the room edge's index for RESIZE and DOOR.
var id := -1
var edge := -1
## The press point, snapped.
var start := Vector2.ZERO
## The wall style a new room or corridor takes.
var style := "masonry"

var _base: RoomPlan = null


## What lies under map point `xz` of `plan`: {"under": ROCK, EDGE, ROOM or CORRIDOR, "id": the
## room or corridor's id (-1 on rock), "edge": the room edge's index (-1 unless EDGE)}. An edge
## wins over the floor inside it, a room over a corridor, the last drawn over the ones before. Pure.
static func pick(plan: RoomPlan, xz: Vector2) -> Dictionary:
	var out := {"under": ROCK, "id": -1, "edge": -1}
	if plan == null:
		return out
	var best := EDGE_REACH_M
	for r: Dictionary in plan.rooms:
		var o: PackedVector2Array = r["outline"]
		for e in o.size():
			var d := Geometry2D.get_closest_point_to_segment(xz, o[e], o[(e + 1) % o.size()]).distance_to(xz)
			if d < best:
				best = d
				out = {"under": EDGE, "id": int(r["id"]), "edge": e}
	if out["under"] == EDGE:
		return out
	var i := plan.room_at(xz)
	if i >= 0:
		return {"under": ROOM, "id": int(plan.rooms[i]["id"]), "edge": -1}
	for k in range(plan.corridors.size() - 1, -1, -1):
		var c: Dictionary = plan.corridors[k]
		if Geometry2D.is_point_in_polygon(xz, RoomPlan.corridor_polygon(c)):
			return {"under": CORRIDOR, "id": int(c["id"]), "edge": -1}
	return out


## The gesture a press at `xz` of `plan` starts, with room or corridor `selected` (-1 for none)
## selected: the table in the header. Pure.
static func begin(plan: RoomPlan, xz: Vector2, selected: int, wall_style: String) -> RoomGesture:
	var g := RoomGesture.new()
	var hit := pick(plan, xz)
	g._base = plan
	g.start = snap(xz)
	g.style = wall_style
	g.id = int(hit["id"])
	g.edge = int(hit["edge"])
	match hit["under"]:
		EDGE:
			g.kind = RESIZE
			g.click = DOOR
		ROOM:
			g.kind = MOVE if g.id == selected else NEW_CORRIDOR
			g.click = SELECT
		CORRIDOR:
			g.kind = NEW_CORRIDOR
			g.click = SELECT
		_:
			g.kind = NEW_ROOM
			g.click = DESELECT
	return g


static func snap(p: Vector2) -> Vector2:
	return p.snapped(Vector2(SNAP_M, SNAP_M))


## The press's plan changed by dragging the gesture to map point `now`: a fresh copy (see the
## header). A drag too short to make anything returns the copy unchanged.
func plan_at(now: Vector2) -> RoomPlan:
	var p := _base.copy()
	var to := snap(now)
	match kind:
		NEW_ROOM:
			var r := drawn_rect(start, to)
			if r.size != Vector2.ZERO:
				p.rooms.append(RoomPlan.rect_room(p.next_id(), r, "flagstone", style))
		NEW_CORRIDOR:
			var line := corridor_line(start, to)
			if not line.is_empty():
				var c := RoomPlan.corridor(p.next_id(), line, CORRIDOR_WIDTH_M)
				c["wall"] = style
				p.corridors.append(c)
		RESIZE:
			var i := p.room_index(id)
			if i >= 0:
				p.rooms[i] = resized(p.rooms[i], edge, to - start)
		MOVE:
			var i := p.room_index(id)
			if i >= 0:
				p.rooms[i] = moved(p.rooms[i], to - start)
	return p


## The plan a click of this gesture makes (DOOR: a doorway opened or closed; anything else changes
## no plan and returns null), and why not in `why` [0] when the wall is too short.
func plan_of_click(why: Array) -> RoomPlan:
	if click != DOOR:
		return null
	var p := _base.copy()
	var i := p.room_index(id)
	if i < 0:
		return null
	var room := toggled_door(p.rooms[i], edge, start)
	if room.is_empty():
		why.append("This wall is too short for a doorway.")
		return null
	p.rooms[i] = room
	return p


## The history label of the drag.
func label() -> String:
	match kind:
		NEW_ROOM:
			return "Draw room"
		NEW_CORRIDOR:
			return "Draw corridor"
		RESIZE:
			return "Resize room"
		MOVE:
			return "Move room"
	return "Change rooms"


## The rectangle a drag from `a` to `b` (snapped) draws: at least MIN_ROOM_M a side, grown in the
## drag's direction; zero while the drag has not left the press's snap cell. Pure.
static func drawn_rect(a: Vector2, b: Vector2) -> Rect2:
	if a == b:
		return Rect2()
	var d := b - a
	var w := maxf(absf(d.x), MIN_ROOM_M) * (1.0 if d.x >= 0.0 else -1.0)
	var h := maxf(absf(d.y), MIN_ROOM_M) * (1.0 if d.y >= 0.0 else -1.0)
	return Rect2(a, Vector2(w, h)).abs()


## The corridor line a drag from `a` to `b` draws: straight along the nearer axis, or empty while
## shorter than MIN_CORRIDOR_M. Pure.
static func corridor_line(a: Vector2, b: Vector2) -> PackedVector2Array:
	var d := b - a
	var end := a + (Vector2(d.x, 0.0) if absf(d.x) >= absf(d.y) else Vector2(0.0, d.y))
	if end.distance_to(a) < MIN_CORRIDOR_M:
		return PackedVector2Array()
	return PackedVector2Array([a, end])


## Room record `room` with edge `e` pushed along its outward normal by `delta`'s share of it,
## never closer than MIN_ROOM_M to the far side; the doorways on that edge move with it. Pure.
static func resized(room: Dictionary, e: int, delta: Vector2) -> Dictionary:
	var out := room.duplicate(true)
	var o: PackedVector2Array = out["outline"]
	var a := o[e]
	var b := o[(e + 1) % o.size()]
	var n := outward(o, e)
	var depth := 0.0
	for v in o:
		depth = maxf(depth, (a - v).dot(n))
	var push := maxf(delta.dot(n), MIN_ROOM_M - depth)
	var shift := n * push
	for op: Dictionary in out["openings"]:
		var at: Vector2 = op["at_xz"]
		if Geometry2D.get_closest_point_to_segment(at, a, b).distance_to(at) < RoomPlan.ON_EDGE_M:
			op["at_xz"] = at + shift
	o[e] = a + shift
	o[(e + 1) % o.size()] = b + shift
	out["outline"] = o
	return out


## Room record `room` moved by `delta`, its doorways with it. Pure.
static func moved(room: Dictionary, delta: Vector2) -> Dictionary:
	var out := room.duplicate(true)
	var o: PackedVector2Array = out["outline"]
	for k in o.size():
		o[k] += delta
	out["outline"] = o
	for op: Dictionary in out["openings"]:
		op["at_xz"] = (op["at_xz"] as Vector2) + delta
	return out


## Room record `room` with a doorway opened on edge `e` at the point nearest `at` (snapped along
## the wall, kept DOOR_CORNER_M from its corners), or, when a doorway already stands there, without
## it. {} when the wall is too short for one. Pure.
static func toggled_door(room: Dictionary, e: int, at: Vector2) -> Dictionary:
	var out := room.duplicate(true)
	var o: PackedVector2Array = out["outline"]
	var a := o[e]
	var b := o[(e + 1) % o.size()]
	var openings: Array = out["openings"]
	var q := Geometry2D.get_closest_point_to_segment(at, a, b)
	for k in openings.size():
		var near: Vector2 = openings[k]["at_xz"]
		if near.distance_to(q) <= float(openings[k]["width"]) * 0.5 + 0.3:
			openings.remove_at(k)
			return out
	var length := a.distance_to(b)
	if length < DOOR_CORNER_M * 2.0:
		return {}
	var along := clampf(snappedf(a.distance_to(q), SNAP_M), DOOR_CORNER_M, length - DOOR_CORNER_M)
	openings.append(RoomPlan.opening(a + (b - a) / length * along, DOOR_WIDTH_M))
	return out


## The unit normal of outline `o`'s edge `e` pointing out of the room. Pure.
static func outward(o: PackedVector2Array, e: int) -> Vector2:
	var a := o[e]
	var b := o[(e + 1) % o.size()]
	var dir := (b - a).normalized()
	var n := Vector2(-dir.y, dir.x)
	var mid := (a + b) * 0.5
	return -n if Geometry2D.is_point_in_polygon(mid + n * 0.05, o) else n


## A refused plan's reason (MapRoomIO's problem text) in plain words for the hint line. Pure.
static func refusal_text(problem: String) -> String:
	if problem.contains("off the map"):
		return "A room has to stay on the map. Move it back inside the edge."
	if problem.begins_with("rooms is not a list"):
		return "This floor holds as many rooms as it can (%d)." % MapRoomIO.MAX_ROOMS
	if problem.begins_with("corridors is not a list"):
		return "This floor holds as many corridors as it can (%d)." % MapRoomIO.MAX_CORRIDORS
	if problem.contains("openings is not a list"):
		return "A room takes at most %d doorways." % MapRoomIO.MAX_OPENINGS
	if problem.contains("segment is shorter"):
		return "Drag a little further to make a corridor."
	if problem == "":
		return ""
	return "That cannot be built here (%s)." % problem
