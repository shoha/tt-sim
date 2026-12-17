class_name RoomGesture
extends RefCounted

## One gesture of the Rooms tool (RoomBrush; docs/systems/rooms.md "The tool"): what a press
## starts, told by what lies under it, and the plan the hand makes as it moves. No mode buttons;
## each gesture starts on a visibly different thing:
##
## - On rock: a drag draws a new room, the rectangle from the press to the pointer (NEW_ROOM); a
##   click lets the selection go.
## - On a room's edge (within EDGE_REACH_M of its outline): a drag moves that edge along its normal
##   (RESIZE); a click opens a doorway there, or closes the one there (DOOR).
## - On a room's grip (the disc of GRIP_RADIUS_M at the middle of its box): a drag moves the room,
##   doorways with it (MOVE); a click picks it. No pick is needed first.
## - On the floor of a room or a corridor: a drag draws a corridor from the press, axis-snapped
##   (NEW_CORRIDOR); a click picks the room or corridor.
##
## Every point snaps to SNAP_M. A corridor's doorways are the plan's own derive (where it meets a
## room's wall).
##
## The map's edge clamps: a drawn room, a resized wall, a moved room and a corridor's end stop
## inset() inside the plan's board, so every wall's outer face keeps ROCK_MARGIN_M of rock to the
## block's side and a drag past the edge yields the room at the edge rather than a refusal
## (`clamped` says the last plan_at() was stopped there).
##
## A gesture is made at the press (begin(), which pick()s) over the plan as it stood then, and
## plan_at() builds, for any pointer point, that plan changed by the gesture: a fresh copy, never
## the press's plan itself, so a step can always be refused and the next one starts from the press
## again.

## What lies under a point (pick()).
const ROCK := &"rock"
const EDGE := &"edge"
const ROOM := &"room"
const GRIP := &"grip"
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
## The move grip's radius at a room's middle (map meters), and the least room side that has one
## (a smaller room's middle is all wall reach).
const GRIP_RADIUS_M := 0.7
const GRIP_MIN_SIDE_M := 2.5
## How far inside the board's edge the rock block's side face stands (the block's rim), and the
## rock a carve keeps between its wall's outer face and that side, so no wall hangs down the
## block's side: a room's outline stops BLOCK_RIM_M + ROCK_MARGIN_M + its wall's half thickness
## inside the board (inner()).
const BLOCK_RIM_M := 0.5
const ROCK_MARGIN_M := 1.0

## The gesture this press makes (a kind above) once dragged, and once clicked.
var kind: StringName = NEW_ROOM
var click: StringName = DESELECT
## True when the last plan_at() was stopped at the board's edge.
var clamped := false
## The room or corridor under the press, or -1, and the room edge's index for RESIZE and DOOR.
var id := -1
var edge := -1
## The press point, snapped.
var start := Vector2.ZERO
## The wall style a new room or corridor takes.
var style := "masonry"
## The floor surface a new room or corridor takes: the place's own floor (the document's base
## surface), so a drawn room and the seed room read as one stone.
var floor_surface := "flagstone"

var _base: RoomPlan = null


## What lies under map point `xz` of `plan`: {"under": ROCK, EDGE, GRIP, ROOM or CORRIDOR, "id":
## the room or corridor's id (-1 on rock), "edge": the room edge's index (-1 unless EDGE)}. An edge
## wins over a grip, a grip over the floor around it, a room over a corridor, the last drawn over
## the ones before. Pure.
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
	for r: Dictionary in plan.rooms:
		var g := grip_of(r)
		if g.is_finite() and g.distance_to(xz) <= GRIP_RADIUS_M:
			return {"under": GRIP, "id": int(r["id"]), "edge": -1}
	var i := plan.room_at(xz)
	if i >= 0:
		return {"under": ROOM, "id": int(plan.rooms[i]["id"]), "edge": -1}
	for k in range(plan.corridors.size() - 1, -1, -1):
		var c: Dictionary = plan.corridors[k]
		if Geometry2D.is_point_in_polygon(xz, RoomPlan.corridor_polygon(c)):
			return {"under": CORRIDOR, "id": int(c["id"]), "edge": -1}
	return out


## The middle of room record `room`'s box, where its move grip sits, or Vector2.INF for a room
## smaller than GRIP_MIN_SIDE_M a side. Pure.
static func grip_of(room: Dictionary) -> Vector2:
	var box := box_of(room["outline"])
	if minf(box.size.x, box.size.y) < GRIP_MIN_SIDE_M:
		return Vector2.INF
	return box.get_center()


## The box of outline `o`. Pure.
static func box_of(o: PackedVector2Array) -> Rect2:
	if o.is_empty():
		return Rect2()
	var box := Rect2(o[0], Vector2.ZERO)
	for p in o:
		box = box.expand(p)
	return box


## The gesture a press at `xz` of `plan` starts: the table in the header. A new room or corridor
## takes walls of `wall_style` and a floor of `floor` ("" keeps "flagstone"). Pure.
static func begin(
	plan: RoomPlan, xz: Vector2, wall_style: String, floor: String = ""
) -> RoomGesture:
	var g := RoomGesture.new()
	var hit := pick(plan, xz)
	g._base = plan
	g.start = snap(xz)
	g.style = wall_style
	if floor != "":
		g.floor_surface = floor
	g.id = int(hit["id"])
	g.edge = int(hit["edge"])
	match hit["under"]:
		EDGE:
			g.kind = RESIZE
			g.click = DOOR
		GRIP:
			g.kind = MOVE
			g.click = SELECT
		ROOM, CORRIDOR:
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
	var area := inner(_base.board, style)
	clamped = false
	match kind:
		NEW_ROOM:
			var r := drawn_rect(start, to)
			if r.size != Vector2.ZERO:
				var kept := clamp_rect(r, area)
				clamped = kept != r
				p.rooms.append(RoomPlan.rect_room(p.next_id(), kept, floor_surface, style))
		NEW_CORRIDOR:
			var end := clamp_point(to, area.grow(-CORRIDOR_WIDTH_M * 0.5))
			clamped = end != to
			var line := corridor_line(start, end)
			if not line.is_empty():
				var c := RoomPlan.corridor(p.next_id(), line, CORRIDOR_WIDTH_M)
				c["wall"] = style
				c["surface"] = floor_surface
				p.corridors.append(c)
		RESIZE:
			var i := p.room_index(id)
			if i >= 0:
				area = inner(_base.board, String(p.rooms[i]["wall"]))
				var o: PackedVector2Array = p.rooms[i]["outline"]
				var n := outward(o, edge)
				var reach := minf(
					reach_along(o[edge], n, area), reach_along(o[(edge + 1) % o.size()], n, area)
				)
				var push := (to - start).dot(n)
				clamped = push > reach
				p.rooms[i] = resized(p.rooms[i], edge, n * minf(push, reach))
		MOVE:
			var i := p.room_index(id)
			if i >= 0:
				area = inner(_base.board, String(p.rooms[i]["wall"]))
				var box := box_of(p.rooms[i]["outline"])
				var d := to - start
				var kept := Vector2(
					clampf(d.x, area.position.x - box.position.x, area.end.x - box.end.x),
					clampf(d.y, area.position.y - box.position.y, area.end.y - box.end.y)
				)
				clamped = kept != d
				p.rooms[i] = moved(p.rooms[i], kept)
	return p


## The rect the outline of a room walled in `wall` may use on board `board`: inset() inside it.
## Pure.
static func inner(board: Rect2, wall: String = "masonry") -> Rect2:
	return board.grow(-inset(wall))


## How far inside the board's edge the outline of a room walled in `wall` stops: the block's rim,
## the rock margin and the wall's half thickness (the wall stands centred on the outline). Pure.
static func inset(wall: String = "masonry") -> float:
	return BLOCK_RIM_M + ROCK_MARGIN_M + float(RoomPlan.THICKNESS.get(wall, 0.6)) * 0.5


## Point `p` held inside `area`. Pure.
static func clamp_point(p: Vector2, area: Rect2) -> Vector2:
	return p.clamp(area.position, area.end)


## Rect `r` cut to `area`, then, where the cut left it under MIN_ROOM_M a side, slid back inside
## at that size: a room drawn past the edge stops at it. Pure.
static func clamp_rect(r: Rect2, area: Rect2) -> Rect2:
	var cut := r.intersection(area)
	if not cut.has_area():
		cut = Rect2(clamp_point(r.position, area), Vector2.ZERO)
	var size := cut.size.max(Vector2(MIN_ROOM_M, MIN_ROOM_M))
	var at := cut.position.clamp(area.position, area.end - size)
	return Rect2(at, size)


## How far point `p` may go along unit direction `n` before it leaves `area` (0 when it is out
## already). Pure.
static func reach_along(p: Vector2, n: Vector2, area: Rect2) -> float:
	var reach := INF
	if n.x > 1e-6:
		reach = minf(reach, (area.end.x - p.x) / n.x)
	elif n.x < -1e-6:
		reach = minf(reach, (area.position.x - p.x) / n.x)
	if n.y > 1e-6:
		reach = minf(reach, (area.end.y - p.y) / n.y)
	elif n.y < -1e-6:
		reach = minf(reach, (area.position.y - p.y) / n.y)
	return maxf(reach, 0.0)


## The size of the room this gesture draws or resizes in `plan` (its box, map meters), or
## Vector2.ZERO for another gesture or none yet.
func size_in(plan: RoomPlan) -> Vector2:
	if plan == null:
		return Vector2.ZERO
	match kind:
		NEW_ROOM:
			if plan.rooms.size() > _base.rooms.size():
				return box_of(plan.rooms[-1]["outline"]).size
		RESIZE:
			var i := plan.room_index(id)
			if i >= 0:
				return box_of(plan.rooms[i]["outline"]).size
	return Vector2.ZERO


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
