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
## RoomView draws the answer per fragment from one whole and one stub mesh per run (the wall
## shaders' side lookup), so a cut side never splits its run's mesh; the part of a cut side above
## the stub draws as a ghost.
##
## Where a whole side meets a cut one, the whole side owns the first CORNER_M of the cut side, so
## it keeps its corner and ends in a closed column. share_at() is that rule at a point and
## whole_spans() the same rule as segments; the wall shaders' side_state (room_wall.gdshaderinc)
## is its copy on the GPU, reading CORNER_M from RoomView, and LightFloor aims against
## whole_spans(), so what is drawn
## and what the hand aims at come from one rule.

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
## How far along a cut side the whole side beside it reaches (meters): past the wall's half
## thickness (0.3 m) and the quoin's lip, so the whole wall ends in a closed column, not at its
## corner's diagonal.
const CORNER_M := 0.55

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


## How much the wall of run `run` stands at map point `p` (1 whole, 0 cut), given each side's
## share standing `shares` (whole_sides, or RoomView's fades): the nearest side's share, or, within
## CORNER_M
## of its corner, its neighbour's when that stands more. The wall shaders' side_state on the GPU.
static func share_at(run: Dictionary, shares: PackedFloat32Array, p: Vector2) -> float:
	var pts: PackedVector2Array = run["points"]
	var closed: bool = run["closed"]
	var n := shares.size()
	if n == 0:
		return 1.0
	var best := INF
	var bi := 0
	var bt := 0.0
	var blen := 1.0
	for i in n:
		var a := pts[i]
		var ab := pts[(i + 1) % pts.size()] - a
		var length := maxf(ab.length(), 1.0e-4)
		var t := (p - a).dot(ab) / length
		var d := p.distance_to(a + ab * clampf(t / length, 0.0, 1.0))
		if d < best:
			best = d
			bi = i
			bt = t
			blen = length
	var st := shares[bi]
	if bt < CORNER_M and (closed or bi > 0):
		st = maxf(st, shares[(bi + n - 1) % n])
	if blen - bt < CORNER_M and (closed or bi < n - 1):
		st = maxf(st, shares[(bi + 1) % n])
	return st


## The wall of run `run` standing whole for the sides `whole` (whole_sides), as map XZ segments
## [a, b]: each whole side, and the first CORNER_M of a cut side from its corner with a whole one
## (share_at's rule).
static func whole_spans(run: Dictionary, whole: PackedByteArray) -> Array[PackedVector2Array]:
	var pts: PackedVector2Array = run["points"]
	var closed: bool = run["closed"]
	var n := whole.size()
	var out: Array[PackedVector2Array] = []
	for i in n:
		var a := pts[i]
		var b := pts[(i + 1) % pts.size()]
		if whole[i] == 1:
			out.append(PackedVector2Array([a, b]))
			continue
		var reach := minf(CORNER_M, a.distance_to(b))
		var dir := (b - a).normalized()
		if (closed or i > 0) and whole[(i + n - 1) % n] == 1:
			out.append(PackedVector2Array([a, a + dir * reach]))
		if (closed or i < n - 1) and whole[(i + 1) % n] == 1:
			out.append(PackedVector2Array([b - dir * reach, b]))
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


