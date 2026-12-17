class_name RoomCutaway
extends RefCounted

## Which sides of a floor's walls stand whole for a view, and which are cut down to the stub
## (docs/systems/rooms.md "The look"). Pure: built from the plan's floor outlines, asked with the
## camera's forward vector; RoomView draws what it answers.
##
## The model. From the camera's side a wall hides the ground behind it for its height over the
## tangent of the view's elevation (a 3 m wall about 5 m at the home pitch). A side of a wall run
## (one segment of its polyline) is near, and cut to the stub, when floor lies in that strip behind
## it: a room's walls toward the camera, a wall between two rooms, a corridor wall with a room
## behind it. A side seen edge-on is cut too: whole, it stands as a tall fin across the view, and
## each side wall would rise for a moment as the view turned past its line. Every other side stands
## whole and frames the floor in front of it: the far walls. Straight down nothing is hidden and
## every side stands whole. The floor is read from a raster of the floor's outlines
## (RoomPlan.derive()'s "holes") at MASK_M, made once per plan.
##
## Consecutive sides in one state are drawn as one piece (pieces()), so a room's far corner is one
## mesh with its corner whole; a piece carries the openings whose middle falls in it, moved to its
## own measure.

## The raster's cell (meters).
const MASK_M := 0.25
## A side whose normal is this close to square with the view's ground direction (|n . d| below
## it) is edge-on and is cut to the stub.
const EDGE_ON := 0.2
## How far past a wall's line the hidden strip starts (meters across the wall): past its far face
## (the generator's walls are 0.6 m thick).
const PAST_FACE_M := 0.45
## Meters between the reads along a side and along the hidden strip.
const ALONG_M := 0.5
const DEPTH_M := 0.3

var _origin := Vector2.ZERO
var _w := 0
var _h := 0
var _bits := PackedByteArray()


## A cutaway over the floor outlines `holes` (map XZ polygons).
func _init(holes: Array = []) -> void:
	var box := Rect2()
	var first := true
	for poly: PackedVector2Array in holes:
		for p in poly:
			if first:
				box = Rect2(p, Vector2.ZERO)
				first = false
			else:
				box = box.expand(p)
	if first:
		return
	_origin = box.position - Vector2.ONE * MASK_M
	_w = ceili(box.size.x / MASK_M) + 3
	_h = ceili(box.size.y / MASK_M) + 3
	_bits.resize(_w * _h)
	for poly: PackedVector2Array in holes:
		var r := Rect2(poly[0], Vector2.ZERO)
		for p in poly:
			r = r.expand(p)
		var i0 := floori((r.position.x - _origin.x) / MASK_M)
		var j0 := floori((r.position.y - _origin.y) / MASK_M)
		var i1 := ceili((r.end.x - _origin.x) / MASK_M)
		var j1 := ceili((r.end.y - _origin.y) / MASK_M)
		for j in range(maxi(j0, 0), mini(j1 + 1, _h)):
			for i in range(maxi(i0, 0), mini(i1 + 1, _w)):
				var c := _origin + (Vector2(i, j) + Vector2(0.5, 0.5)) * MASK_M
				if _bits[j * _w + i] == 0 and Geometry2D.is_point_in_polygon(c, poly):
					_bits[j * _w + i] = 1


## True when map point `p` lies on the floor (inside one of the outlines, to MASK_M).
func floor_at(p: Vector2) -> bool:
	var i := floori((p.x - _origin.x) / MASK_M)
	var j := floori((p.y - _origin.y) / MASK_M)
	if i < 0 or j < 0 or i >= _w or j >= _h:
		return false
	return _bits[j * _w + i] == 1


## The view a camera looking along world `forward` gives: xy its unit direction on the ground, z
## the meters of ground a meter of height hides behind it (1 / tan of the elevation). Zero when
## the camera looks straight down (nothing is hidden).
static func view_of(forward: Vector3) -> Vector3:
	var g := Vector2(forward.x, forward.z)
	var flat := g.length()
	var down := -forward.y
	if flat < 1.0e-3 or down <= 0.0:
		return Vector3.ZERO
	return Vector3(g.x / flat, g.y / flat, flat / down)


## Per side (segment) of wall run `run` (RoomPlan.derive()'s), 1 where it stands whole and 0 where
## it is cut to the stub, for view `view` (view_of) and the wall's whole height `height` (meters).
func whole_sides(run: Dictionary, view: Vector3, height: float) -> PackedByteArray:
	var pts: PackedVector2Array = run["points"]
	var closed: bool = run["closed"]
	var count := pts.size() if closed else pts.size() - 1
	var out := PackedByteArray()
	out.resize(maxi(count, 0))
	for i in count:
		var hides := _hides_floor(pts[i], pts[(i + 1) % pts.size()], view, height)
		out[i] = 0 if hides else 1
	return out


## True when the side from `a` to `b`, `height` meters tall, hides floor from view `view`.
func _hides_floor(a: Vector2, b: Vector2, view: Vector3, height: float) -> bool:
	var reach := height * view.z
	var d := Vector2(view.x, view.y)
	var seg := b - a
	var length := seg.length()
	if reach <= 0.0 or length < 1.0e-4:
		return false
	var across := absf(Vector2(-seg.y, seg.x).dot(d)) / length
	if across < EDGE_ON:
		return true
	var t0 := PAST_FACE_M / across
	if t0 >= reach:
		return false
	var ns := maxi(1, ceili(length / ALONG_M))
	var nt := maxi(1, ceili((reach - t0) / DEPTH_M))
	for i in ns:
		var p := a + seg * ((i + 0.5) / ns)
		for k in nt + 1:
			if floor_at(p + d * (t0 + (reach - t0) * k / nt)):
				return true
	return false


## Wall run `run` cut into pieces of consecutive sides sharing a label (`labels[i]` for side i),
## as [{"run": a run dictionary with its own points, openings and key, "label"}]. A run whose
## sides share one label comes back as itself. An opening goes to the piece its middle falls in.
static func pieces(run: Dictionary, labels: PackedInt32Array) -> Array[Dictionary]:
	var pts: PackedVector2Array = run["points"]
	var closed: bool = run["closed"]
	var count := labels.size()
	var out: Array[Dictionary] = []
	if count == 0:
		return out
	var same := true
	for l in labels:
		same = same and l == labels[0]
	if same:
		out.append({"run": run, "label": labels[0]})
		return out
	var starts := PackedFloat32Array([0.0])
	for i in count:
		starts.append(starts[i] + pts[i].distance_to(pts[(i + 1) % pts.size()]))
	var total := starts[count]
	# A closed run is walked from a side whose label differs from the one before it, once round.
	var first := 0
	if closed:
		while labels[first] == labels[(first - 1 + count) % count]:
			first += 1
	var i := 0
	while i < count:
		var k := (first + i) % count
		var j := i
		while j + 1 < count and labels[(first + j + 1) % count] == labels[k]:
			j += 1
		var s0 := starts[k]
		var s1 := s0
		for m in range(i, j + 1):
			var side := (first + m) % count
			s1 += starts[side + 1] - starts[side]
		out.append({"run": _piece(run, s0, s1, total), "label": labels[k]})
		i = j + 1
	return out


## The part of run `run` between `s0` and `s1` meters along it (s1 may pass `total` on a closed
## run), with the openings whose middle falls in it.
static func _piece(run: Dictionary, s0: float, s1: float, total: float) -> Dictionary:
	var pts: PackedVector2Array = run["points"]
	var closed: bool = run["closed"]
	var piece := run.duplicate()
	piece["points"] = RoomLook.slice(pts, closed, s0, s1)
	piece["closed"] = false
	var openings: Array = []
	for o: Dictionary in run["openings"]:
		for shift: float in [0.0, total] if closed else [0.0]:
			var at := float(o["at"]) + shift
			if at >= s0 and at < s1:
				var moved := o.duplicate()
				moved["at"] = at - s0
				openings.append(moved)
	piece["openings"] = openings
	piece["key"] = RoomPlan.run_key(piece)
	return piece
