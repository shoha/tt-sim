class_name RoomPlan
extends RefCounted
## One enclosed floor of a map (docs/systems/rooms.md): its base and ceiling, the rooms and
## corridors drawn on it as shapes, and the ids of the terrain rasters that hold its rock and its
## room cut. MapDocument.rooms holds it (null for a map without one); MapRoomIO saves it as
## rooms.json.
##
## The model. A room record is {"id": int, "outline": PackedVector2Array (map XZ, at least three
## corners), "surface" (a floor surface name), "wall" ("masonry" or "plaster"), "height" (m over
## the floor's base), "openings": [{"at_xz": Vector2, "width", "height", "target"}]}. A corridor
## record is {"id": int, "points": PackedVector2Array (its centre line), "width", "surface",
## "wall", "height"}. Every height is relative to `base_y`, the floor's base in world Y, and the
## rock between the rooms stands `ceiling_m` over it. An opening's `target` is empty or names
## where a doorway leads.
##
## The rock and the cut are terrain primitives (sculpt rasters, kind 9) of the map's terrain
## document; `rock_ids` and `cut_ids` map a derive tile index to the id of the raster that holds
## that tile's rock, or the room cut over it; `floor_ids` maps a floor of floors() to the paint
## coat that lays its surface on the ground. RoomGround keeps them true (docs/systems/rooms.md
## "Rock and cut").
##
## derive() turns the records into what is built:
## - rooms that overlap join into one group (their union), its wall style and height from the
##   first room in it; each group's outline is one closed wall run;
## - each corridor (the union of corridors, less the room groups) gives open wall runs along its
##   sides; where a corridor's body crosses a group's outline a doorway opens in that run, sized to
##   the mouth (the corridor's width less MOUTH_PIERS_M, clamped to DOOR_WIDTH);
## - a doorway the author placed is stored on its room as a map point and found on the run nearest
##   to it, so it follows its room;
## - the ink is the board less every room and corridor grown by its wall's half thickness (its
##   edge is the walls' outer face), as triangles, plus the edge segments, and the grown outlines
##   themselves are the holes the room cut lowers to the floor.
## Pure: no scene tree and no document.

## The wall generator's thickness per style (procgen recipes room_wall_masonry and
## room_wall_plaster).
const THICKNESS := {"masonry": 0.6, "plaster": 0.32}
const WALLS: Array[String] = ["masonry", "plaster"]
## A doorway's width is its corridor mouth less this (room for the piers on each side), clamped to
## the generator's range.
const MOUTH_PIERS_M := 0.9
const DOOR_WIDTH := Vector2(0.6, 3.0)
const DOOR_HEIGHT_M := 2.1
## Points closer than this to a group's outline lie on it (a corridor's mouth edge).
const ON_EDGE_M := 0.05
## The ceiling a new floor takes: the cut stands at the ceiling, 3 m over the base.
const CEILING_M := 3.0

## The floor's base in world Y. Nothing else in the plan is a world height.
var base_y := 0.0
## The rock block's top over the base (m).
var ceiling_m := CEILING_M
## The board the ink covers (map XZ): the map's rect, set by whoever reads the plan; not saved.
var board := Rect2(-32.0, -14.0, 46.0, 28.0)
var rooms: Array[Dictionary] = []
var corridors: Array[Dictionary] = []
## Derive tile index -> terrain primitive id of the rock raster, and of the room cut raster.
var rock_ids: Dictionary[int, int] = {}
var cut_ids: Dictionary[int, int] = {}
## Floor index (floors()'s order) -> terrain primitive id of the paint coat that lays that floor's
## surface on the ground (RoomGround.floor_coats).
var floor_ids: Dictionary[int, int] = {}


## A rectangular room record.
static func rect_room(
	id: int, r: Rect2, surface: String = "flagstone", wall: String = "masonry"
) -> Dictionary:
	return {
		"id": id,
		"outline": rect_outline(r),
		"surface": surface,
		"wall": wall,
		"height": 3.0,
		"openings": [],
	}


## A corridor record along `points`.
static func corridor(id: int, points: PackedVector2Array, width: float = 3.0) -> Dictionary:
	return {
		"id": id,
		"points": points,
		"width": width,
		"surface": "flagstone",
		"wall": "masonry",
		"height": 3.0,
	}


## An opening record at map point `at`.
static func opening(at: Vector2, width := 1.2, height := DOOR_HEIGHT_M) -> Dictionary:
	return {"at_xz": at, "width": width, "height": height, "target": ""}


## A deep copy: no array or record is shared with this plan.
func copy() -> RoomPlan:
	var out := RoomPlan.new()
	out.base_y = base_y
	out.ceiling_m = ceiling_m
	out.board = board
	for r in rooms:
		out.rooms.append(r.duplicate(true))
	for c in corridors:
		out.corridors.append(c.duplicate(true))
	out.rock_ids = rock_ids.duplicate()
	out.cut_ids = cut_ids.duplicate()
	out.floor_ids = floor_ids.duplicate()
	return out


## The next free record id (rooms and corridors share one id space).
func next_id() -> int:
	var top := 0
	for r in rooms:
		top = maxi(top, int(r["id"]))
	for c in corridors:
		top = maxi(top, int(c["id"]))
	return top + 1


## The index of the room with `id` in `rooms`, or -1.
func room_index(id: int) -> int:
	for i in rooms.size():
		if int(rooms[i]["id"]) == id:
			return i
	return -1


## The index of the corridor with `id` in `corridors`, or -1.
func corridor_index(id: int) -> int:
	for i in corridors.size():
		if int(corridors[i]["id"]) == id:
			return i
	return -1


## The floor's base and ceiling in world Y: Vector2(base, base + ceiling).
func floor_span() -> Vector2:
	return Vector2(base_y, base_y + ceiling_m)


## The four corners of `r`, counter-clockwise seen from above (+Y), starting at its min corner.
static func rect_outline(r: Rect2) -> PackedVector2Array:
	var a := r.position
	var b := r.end
	return PackedVector2Array([a, Vector2(b.x, a.y), b, Vector2(a.x, b.y)])


## A corridor's body: a box per segment, grown by half the width at the joints, unioned.
static func corridor_polygon(c: Dictionary) -> PackedVector2Array:
	var pts: PackedVector2Array = c["points"]
	var hw := float(c["width"]) * 0.5
	var body := PackedVector2Array()
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var d := (b - a).normalized()
		var n := Vector2(-d.y, d.x) * hw
		# The ends run to the centre of a joint only, so a straight corridor stops at its points.
		var ea := a - d * (hw if i > 0 else 0.0)
		var eb := b + d * (hw if i < pts.size() - 2 else 0.0)
		var seg := PackedVector2Array([ea - n, eb - n, eb + n, ea + n])
		body = seg if body.is_empty() else _outer(Geometry2D.merge_polygons(body, seg))
	return body


## The largest polygon of `polys` (a union's outline; holes and slivers dropped).
static func _outer(polys: Array) -> PackedVector2Array:
	var best := PackedVector2Array()
	var best_a := -1.0
	for p: PackedVector2Array in polys:
		var a := absf(area(p))
		if a > best_a:
			best_a = a
			best = p
	return best


## The signed area of `p`.
static func area(p: PackedVector2Array) -> float:
	var s := 0.0
	for i in p.size():
		var a := p[i]
		var b := p[(i + 1) % p.size()]
		s += a.x * b.y - b.x * a.y
	return s * 0.5


## The room groups: overlapping rooms joined, each {"outline", "rooms": [records], "wall",
## "height", "surface"}.
func groups() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r in rooms:
		var poly: PackedVector2Array = r["outline"]
		var members: Array = [r]
		var k := 0
		while k < out.size():
			var g: Dictionary = out[k]
			if Geometry2D.intersect_polygons(poly, g["outline"]).is_empty():
				k += 1
				continue
			poly = _outer(Geometry2D.merge_polygons(g["outline"], poly))
			members = (g["rooms"] as Array) + members
			out.remove_at(k)
			k = 0
		var first: Dictionary = members[0]
		out.append(
			{
				"outline": poly,
				"rooms": members,
				"wall": first["wall"],
				"height": first["height"],
				"surface": first["surface"],
			}
		)
	return out


## Builds the plan's walls, floors and ink (see the header). Returns {"runs": [{"key", "points",
## "closed", "wall", "height", "openings": [{"at", "width", "height", "target"}]}], "floors":
## [{"polygon", "surface"}], "ink": PackedVector2Array (three points a triangle), "edges":
## PackedVector4Array (the ink's edge segments), "holes": the ink's outlines}.
func derive() -> Dictionary:
	var gs := groups()
	var bodies: Array[PackedVector2Array] = []
	for c in corridors:
		bodies.append(corridor_polygon(c))
	var runs: Array[Dictionary] = []
	var floors: Array[Dictionary] = []
	for g in gs:
		var outline: PackedVector2Array = g["outline"]
		var openings: Array = []
		for body in bodies:
			# Grown a little, so a corridor that ends on a wall (not through it) still opens it.
			for grown: PackedVector2Array in Geometry2D.offset_polygon(
				body, 0.1, Geometry2D.JOIN_MITER
			):
				openings.append_array(_mouths(outline, grown))
		for r: Dictionary in g["rooms"]:
			for o: Dictionary in r["openings"]:
				var at := at_along(outline, true, o["at_xz"])
				openings.append(
					{"at": at, "width": o["width"], "height": o["height"], "target": o["target"]}
				)
		openings.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["at"] < b["at"])
		runs.append(
			{
				"points": outline,
				"closed": true,
				"wall": g["wall"],
				"height": g["height"],
				"openings": openings,
			}
		)
		floors.append({"polygon": outline, "surface": g["surface"]})
	# The corridors' own walls: each body less every group, its sides only (not its mouths).
	for ci in corridors.size():
		for p in _corridor_pieces(bodies[ci], gs):
			floors.append({"polygon": p, "surface": corridors[ci]["surface"]})
			for line in _sides(p, gs):
				runs.append(
					{
						"points": line,
						"closed": false,
						"wall": corridors[ci]["wall"],
						"height": corridors[ci]["height"],
						"openings": [],
					}
				)
	for run in runs:
		run["key"] = run_key(run)
	var holes := _holes(gs, bodies)
	return {
		"runs": runs,
		"floors": floors,
		"ink": _ink(holes),
		"edges": _edges(holes),
		"holes": holes,
	}


## The floors alone (derive()'s "floors", in its order: each room group's outline with its first
## room's surface, then each corridor's pieces outside every group with the corridor's surface), as
## [{"polygon", "surface"}]: what RoomGround lays on the ground as paint.
func floors() -> Array[Dictionary]:
	var gs := groups()
	var out: Array[Dictionary] = []
	for g in gs:
		out.append({"polygon": g["outline"], "surface": g["surface"]})
	for c in corridors:
		for p in _corridor_pieces(corridor_polygon(c), gs):
			out.append({"polygon": p, "surface": c["surface"]})
	return out


## Corridor body `body` less every room group of `gs`, slivers dropped.
static func _corridor_pieces(
	body: PackedVector2Array, gs: Array[Dictionary]
) -> Array[PackedVector2Array]:
	var pieces: Array[PackedVector2Array] = [body]
	for g in gs:
		var next: Array[PackedVector2Array] = []
		for p in pieces:
			for q: PackedVector2Array in Geometry2D.clip_polygons(p, g["outline"]):
				if absf(area(q)) > 0.01:
					next.append(q)
		pieces = next
	return pieces


## The ink's outlines alone (derive()'s "holes"): what the room cut lowers to the floor.
func holes() -> Array[PackedVector2Array]:
	var bodies: Array[PackedVector2Array] = []
	for c in corridors:
		bodies.append(corridor_polygon(c))
	return _holes(groups(), bodies)


## A run's identity: its points, openings, style and height, so a view rebuilds only the runs an
## edit changed.
static func run_key(run: Dictionary) -> int:
	return hash([run["points"], run["closed"], run["wall"], run["height"], str(run["openings"])])


## The doorways where corridor `body` crosses closed outline `outline`: one per piece of the
## outline inside the body, at its middle, as wide as the mouth less the piers.
static func _mouths(outline: PackedVector2Array, body: PackedVector2Array) -> Array:
	var ring := outline.duplicate()
	ring.append(outline[0])
	var out: Array = []
	for piece: PackedVector2Array in Geometry2D.intersect_polyline_with_polygon(ring, body):
		if piece.size() < 2:
			continue
		var a := at_along(outline, true, piece[0])
		var b := at_along(outline, true, piece[piece.size() - 1])
		var mouth := absf(b - a)
		if mouth < DOOR_WIDTH.x + MOUTH_PIERS_M:
			continue
		out.append(
			{
				"at": (a + b) * 0.5,
				"width": clampf(mouth - MOUTH_PIERS_M, DOOR_WIDTH.x, DOOR_WIDTH.y),
				"height": DOOR_HEIGHT_M,
				"target": "",
			}
		)
	return out


## The open wall lines of corridor piece `p`: its boundary less the edges that lie on a group's
## outline (the mouths), split where those edges were.
static func _sides(p: PackedVector2Array, gs: Array[Dictionary]) -> Array[PackedVector2Array]:
	var n := p.size()
	var open := PackedByteArray()
	open.resize(n)
	var start := -1
	for i in n:
		var mid := (p[i] + p[(i + 1) % n]) * 0.5
		var on := false
		for g in gs:
			if _dist_to_outline(g["outline"], mid) < ON_EDGE_M:
				on = true
				break
		open[i] = 0 if on else 1
		if on and start < 0:
			start = i
	var out: Array[PackedVector2Array] = []
	if start < 0:
		var ring := p.duplicate()
		ring.append(p[0])
		out.append(ring)
		return out
	var line := PackedVector2Array()
	for k in range(1, n + 1):
		var i := (start + k) % n
		if open[i] == 1:
			if line.is_empty():
				line.append(p[i])
			line.append(p[(i + 1) % n])
		elif line.size() >= 2:
			out.append(line)
			line = PackedVector2Array()
	if line.size() >= 2:
		out.append(line)
	return out


static func _dist_to_outline(o: PackedVector2Array, q: Vector2) -> float:
	var best := INF
	for i in o.size():
		var c := Geometry2D.get_closest_point_to_segment(q, o[i], o[(i + 1) % o.size()])
		best = minf(best, c.distance_to(q))
	return best


## Metres along polyline `pts` (through the closing segment when `closed`) of the point on it
## nearest to `q`.
static func at_along(pts: PackedVector2Array, closed: bool, q: Vector2) -> float:
	var best := INF
	var best_at := 0.0
	var run := 0.0
	var count := pts.size() if closed else pts.size() - 1
	for i in count:
		var a := pts[i]
		var b := pts[(i + 1) % pts.size()]
		var c := Geometry2D.get_closest_point_to_segment(q, a, b)
		var d := c.distance_to(q)
		if d < best:
			best = d
			best_at = run + a.distance_to(c)
		run += a.distance_to(b)
	return best_at


## The ink's outlines: every group and corridor body grown by its wall's half thickness, unioned.
func _holes(gs: Array[Dictionary], bodies: Array[PackedVector2Array]) -> Array[PackedVector2Array]:
	var grown: Array[PackedVector2Array] = []
	for g in gs:
		var half := float(THICKNESS.get(g["wall"], 0.6)) * 0.5
		for q: PackedVector2Array in Geometry2D.offset_polygon(
			g["outline"], half, Geometry2D.JOIN_MITER
		):
			grown.append(q)
	for ci in bodies.size():
		var half := float(THICKNESS.get(corridors[ci]["wall"], 0.6)) * 0.5
		for q: PackedVector2Array in Geometry2D.offset_polygon(
			bodies[ci], half, Geometry2D.JOIN_MITER
		):
			grown.append(q)
	var out: Array[PackedVector2Array] = []
	for q in grown:
		var merged := q
		var k := 0
		while k < out.size():
			if Geometry2D.intersect_polygons(merged, out[k]).is_empty():
				k += 1
				continue
			merged = _outer(Geometry2D.merge_polygons(merged, out[k]))
			out.remove_at(k)
			k = 0
		out.append(merged)
	return out


## The board less `holes`, as triangles. Polygons with holes cannot be triangulated directly, so
## the board is cut into vertical strips at each hole's middle: every hole then touches a strip's
## side and each strip less the holes is a set of simple polygons.
func _ink(hole_list: Array[PackedVector2Array]) -> PackedVector2Array:
	var cuts: Array[float] = [board.position.x, board.end.x]
	for h in hole_list:
		var lo := INF
		var hi := -INF
		for p in h:
			lo = minf(lo, p.x)
			hi = maxf(hi, p.x)
		cuts.append((lo + hi) * 0.5)
	cuts.sort()
	var tris := PackedVector2Array()
	for i in cuts.size() - 1:
		if cuts[i + 1] - cuts[i] < 1e-3:
			continue
		var strip := rect_outline(
			Rect2(cuts[i], board.position.y, cuts[i + 1] - cuts[i], board.size.y)
		)
		var pieces: Array[PackedVector2Array] = [strip]
		for h in hole_list:
			var next: Array[PackedVector2Array] = []
			for p in pieces:
				for q: PackedVector2Array in Geometry2D.clip_polygons(p, h):
					next.append(q)
			pieces = next
		for p in pieces:
			var idx := Geometry2D.triangulate_polygon(p)
			for j in idx:
				tris.append(p[j])
	return tris


## Every outline segment of `hole_list` as (a.x, a.y, b.x, b.y).
static func _edges(hole_list: Array[PackedVector2Array]) -> PackedVector4Array:
	var out := PackedVector4Array()
	for h in hole_list:
		for i in h.size():
			var a := h[i]
			var b := h[(i + 1) % h.size()]
			out.append(Vector4(a.x, a.y, b.x, b.y))
	return out


## True when map point `xz` lies inside a room or a corridor's body (not its walls).
func is_inside(xz: Vector2) -> bool:
	for r in rooms:
		if Geometry2D.is_point_in_polygon(xz, r["outline"]):
			return true
	for c in corridors:
		if Geometry2D.is_point_in_polygon(xz, corridor_polygon(c)):
			return true
	return false


## The floor height (world Y) under map point `xz`, cast down from this floor's ceiling: the base
## inside a room or corridor, NAN in the rock.
func floor_below(xz: Vector2) -> float:
	return base_y if is_inside(xz) else NAN


## The index of the room whose outline holds `xz`, or -1 (the last drawn wins).
func room_at(xz: Vector2) -> int:
	for i in range(rooms.size() - 1, -1, -1):
		if Geometry2D.is_point_in_polygon(xz, rooms[i]["outline"]):
			return i
	return -1
