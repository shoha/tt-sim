class_name LightFloor
extends RefCounted

## Where a placed light can stand on a map with an enclosed floor (docs/systems/lights.md "One
## point"): the point of the surface SEEN under the pointer, and whether a light may stand there.
## Map frame throughout (map XZ, map heights).
##
## The board shows two surfaces. The rock is drawn as its ink top, at the walls' tops' plane
## (RoomPlan.base_y + ceiling_m); the rooms, corridors and carved caves open in it down to the floor
## at base_y. So a pointer ray first meets the walls' tops' plane: where the rock stands there
## (RoomGround.standing_at's rule) the seen surface is the rock's top, and a light cannot stand on
## it; elsewhere the ray goes on down to the floor's plane. A floor point is inside a room's or a
## corridor's body (RoomPlan.is_inside) or on a carved cave's floor (no rock, outside every hole).
## Where the ray meets rock or a wall the foot slides to the nearest floor point within SLIDE_M,
## INSET_M in from the room's outline so it clears the wall standing on it; with none that near
## there is no foot (foot_under returns Vector3.INF) and nothing is placed.
##
## Open ground (no rock and no hole: a map whose rock does not cover it) is not this class's: there
## the ray's own terrain hit is the foot (`open` in foot_under's result).
##
## Built once per plan (of()): the rock's raster cache and the holes are read here, never per ray.

## How far the foot may slide from the seen point to a floor (m).
const SLIDE_M := 2.0
## How far in from a room's or corridor's outline a slid foot lands (m): past a masonry wall's
## half thickness (0.3 m), so the foot is on the floor in front of the wall, not under it.
const INSET_M := 0.45

## The plan this floor was built from (its identity tells a stale cache).
var plan: RoomPlan = null

var _holes: Array[PackedVector2Array] = []
var _carve: RoomCarve = null
var _bodies: Array[PackedVector2Array] = []


## The floor of `doc`'s plan, or null on a map without one.
static func of(doc: MapDocument) -> LightFloor:
	var p := doc.rooms as RoomPlan if doc != null else null
	if p == null:
		return null
	return from(p, RoomGround.rock_of(doc, p))


## The floor of plan `p` over rock `carve` (a RoomCarve of the map's grid).
static func from(p: RoomPlan, carve: RoomCarve) -> LightFloor:
	var f := LightFloor.new()
	f.plan = p
	f._carve = carve
	f._holes = p.holes()
	for r in p.rooms:
		f._bodies.append(r["outline"])
	for c in p.corridors:
		f._bodies.append(RoomPlan.corridor_polygon(c))
	return f


## True where rock stands at map point `xz` (above RoomGround.STANDING_M).
func is_rock(xz: Vector2) -> bool:
	if _in(_holes, xz):
		return false
	return _carve.height_at(xz) > RoomGround.STANDING_M


## True where a light may stand at `xz`: a room's or corridor's body, or a carved cave's floor.
func is_floor(xz: Vector2) -> bool:
	if _in(_bodies, xz):
		return true
	return not _in(_holes, xz) and not is_rock(xz)


## True on a cave's floor or open ground: no rock and no room or wall (see the header).
func is_open(xz: Vector2) -> bool:
	return not _in(_holes, xz) and not is_rock(xz)


## The index of the room's or corridor's body that holds `xz`, or -1 (a cave's floor, open ground or
## rock): the floor region a light standing there lights.
func body_at(xz: Vector2) -> int:
	for i in _bodies.size():
		if Geometry2D.is_point_in_polygon(xz, _bodies[i]):
			return i
	return -1


## True where `xz` is on the floor region `body` (body_at's index; -1: any floor outside the bodies,
## a cave's floor or open ground).
func in_region(body: int, xz: Vector2) -> bool:
	if body < 0:
		return not _in(_bodies, xz) and is_floor(xz)
	return Geometry2D.is_point_in_polygon(xz, _bodies[body])


## True where the floor point `at` (map frame) is seen by a camera that lies along `toward` from
## it (map frame, any length): the line from `at` toward the camera rises to the walls' tops' plane
## outside the rock. A floor point behind a near wall is hidden by the rock's top, and a mark drawn
## there would sit on the rock (see the header).
func is_seen(at: Vector3, toward: Vector3) -> bool:
	if toward.y <= 1e-5:
		return true
	var top := at + toward * ((plan.base_y + plan.ceiling_m - at.y) / toward.y)
	return not is_rock(Vector2(top.x, top.z))


## The foot under a pointer ray from `origin` along `dir` (map frame): {"at": the foot (Vector3,
## map frame), "open": true when the ray met no rock or room and the terrain hit is the foot}, or
## {} when the seen surface is rock or a wall with no floor within SLIDE_M (see the header).
func foot_under(origin: Vector3, dir: Vector3) -> Dictionary:
	if absf(dir.y) < 1e-5:
		return {}
	var top_t := (plan.base_y + plan.ceiling_m - origin.y) / dir.y
	if top_t <= 0.0:
		return {}
	var top := origin + dir * top_t
	var top_xz := Vector2(top.x, top.z)
	if is_rock(top_xz):
		return _slid(top_xz)
	var floor_t := (plan.base_y - origin.y) / dir.y
	var low := origin + dir * floor_t
	var low_xz := Vector2(low.x, low.z)
	if _in(_bodies, low_xz):
		return {"at": low, "open": false}
	if is_open(low_xz):
		return {"at": low, "open": true}
	return _slid(low_xz)


## The nearest floor point to `xz` within `reach` (INSET_M in from the nearest outline), or
## Vector2.INF.
func nearest_floor(xz: Vector2, reach: float = SLIDE_M) -> Vector2:
	if _in(_bodies, xz):
		return xz
	var best := Vector2.INF
	var best_d := reach
	for body in _bodies:
		var n := body.size()
		for i in n:
			var p := Geometry2D.get_closest_point_to_segment(xz, body[i], body[(i + 1) % n])
			var d := p.distance_to(xz)
			if d > best_d:
				continue
			# Into the body past the wall: along the way from `xz` to the edge, else the edge's
			# inward normal.
			var inward := (p - xz).normalized() if d > 1e-4 else Vector2.ZERO
			var q := p + inward * INSET_M
			if not Geometry2D.is_point_in_polygon(q, body):
				var edge := (body[(i + 1) % n] - body[i]).orthogonal().normalized()
				q = p + edge * INSET_M
				if not Geometry2D.is_point_in_polygon(q, body):
					q = p - edge * INSET_M
			if Geometry2D.is_point_in_polygon(q, body):
				best = q
				best_d = d
	return best


## `xz` moved in from the outline of the room's or corridor's body that holds it to INSET_M, so
## something set there clears the wall standing on the outline; `xz` itself where it is that far in
## already or outside every body. Two passes, so a corner pushes it off both walls.
func clear_of_walls(xz: Vector2) -> Vector2:
	var i := body_at(xz)
	if i < 0:
		return xz
	var body := _bodies[i]
	var n := body.size()
	var out := xz
	for _pass in 2:
		var best_d := INSET_M - 1e-4
		var moved := out
		for j in n:
			var p := Geometry2D.get_closest_point_to_segment(out, body[j], body[(j + 1) % n])
			var d := p.distance_to(out)
			if d >= best_d:
				continue
			var edge := (body[(j + 1) % n] - body[j]).orthogonal().normalized()
			if not Geometry2D.is_point_in_polygon(p + edge * 0.01, body):
				edge = -edge
			var q := p + edge * INSET_M
			if Geometry2D.is_point_in_polygon(q, body):
				moved = q
				best_d = d
		out = moved
	return out


func _slid(xz: Vector2) -> Dictionary:
	var q := nearest_floor(xz)
	if q == Vector2.INF:
		return {}
	return {"at": Vector3(q.x, plan.base_y, q.y), "open": false}


static func _in(polys: Array[PackedVector2Array], xz: Vector2) -> bool:
	for p in polys:
		if Geometry2D.is_point_in_polygon(xz, p):
			return true
	return false
