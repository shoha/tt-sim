class_name RoomLook
extends RefCounted

## What the enclosed floor's look is made of, worked out from the plan and the rock (docs/systems/
## rooms.md "The look"). Pure: no scene tree and no document; RoomView draws what it returns.
##
## The model.
## - The cut: one shader global, `room_cut` (x the rock's top, y the cut, z on), set from the
##   floor's span. The cut stands STUB_M over the floor's base; the ground above it flattens onto
##   it and draws as ink (painter/shaders/room_ink.gdshaderinc).
## - The walls: each side of a wall run of RoomPlan.derive() stands whole or as a stub for the
##   current view (RoomCutaway). Both are built by procgen's room wall generator, whole at the run's
##   height and the stub at the lower of it and STUB_M, so a stub is the generator's own with its
##   cap, never a sliced mesh. A run is broken where the rock under its line has been
##   carved away (a cave carved through a corridor's side opens it), so a wall stands only where
##   rock stands behind it. A built mesh is cached under cache_key(): its points, openings, style
##   and the height it was built at.
## - The light's occluders: every wall run's line less its doorways, and the standing rock's
##   outline (a contour of the rock less the room cut at half the ceiling), each as two-point
##   segments, so a torch's pool stops at a wall or a cave's rock face.

## The shortest wall the generator builds, and the tallest a cut leaves standing (meters).
const MIN_WALL_M := 0.5
const MAX_WALL_M := 4.0
## The stub's height over the floor's base (meters): the rock's ink cap and every near wall stand
## at it. A stub of h still hides about 1.7 h of floor behind it at the home pitch.
const STUB_M := 1.0
## Rock lower than this share of the ceiling counts as carved away.
const CARVED_SHARE := 0.5
## Meters between the reads along a wall run that find where the rock was carved.
const BREAK_STEP_M := 0.25
## A piece of wall shorter than this (meters) between two breaks is dropped.
const MIN_PIECE_M := 0.6
## Meters between the samples the rock's outline is traced on.
const OUTLINE_STEP_M := 0.25
## Marching squares: a cell's edge midpoints (top, right, bottom, left) in cells, and per corner
## code (bit 0 the min corner, bit 1 +x, bit 2 +x +z, bit 3 +z) the pairs of midpoints joined.
const MIDS: Array[Vector2] = [
	Vector2(0.5, 0.0), Vector2(1.0, 0.5), Vector2(0.5, 1.0), Vector2(0.0, 0.5)
]
const CASES := [
	[], [3, 0], [0, 1], [3, 1], [1, 2], [3, 0, 1, 2], [0, 2], [3, 2],
	[2, 3], [0, 2], [0, 1, 2, 3], [1, 2], [1, 3], [0, 1], [3, 0], [],
]


## The room cut for a floor spanning `span` (RoomPlan.floor_span(): base and ceiling in world Y)
## with stubs `stub_m` meters tall: Vector4(top, cut, 1, 0), the cut at the base plus the stub (at
## most the ceiling). A map without a floor takes Vector4.ZERO (off).
static func cut_of(span: Vector2, stub_m: float = STUB_M) -> Vector4:
	return Vector4(span.y, minf(span.y, span.x + stub_m), 1.0, 0.0)


## The height a wall of `height` over a floor at `base_y` is built at under the cut at world
## `cut_y`: the lower of the two, in 5 cm steps, between MIN_WALL_M and MAX_WALL_M.
static func wall_height(height: float, base_y: float, cut_y: float) -> float:
	var h := minf(height, cut_y - base_y)
	return clampf(snappedf(h, 0.05), MIN_WALL_M, MAX_WALL_M)


## The cache key of wall run `run` (RoomPlan.derive()'s, its "key" set) built at `height`: a
## node name (no dot; the height in centimetres).
static func cache_key(run: Dictionary, height: float) -> String:
	return "w%d_%d" % [absi(int(run["key"])), roundi(height * 100.0)]


## Meters along each segment of `pts` from its start (closing segment included when `closed`).
static func _lengths(pts: PackedVector2Array, closed: bool) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var count := pts.size() if closed else pts.size() - 1
	for i in count:
		out.append(pts[i].distance_to(pts[(i + 1) % pts.size()]))
	return out


## The point `s` meters along `pts` (closed or not).
static func point_at(pts: PackedVector2Array, closed: bool, s: float) -> Vector2:
	var lens := _lengths(pts, closed)
	var left := s
	for i in lens.size():
		if left <= lens[i] or i == lens.size() - 1:
			var t := clampf(left / maxf(lens[i], 1e-6), 0.0, 1.0)
			return pts[i].lerp(pts[(i + 1) % pts.size()], t)
		left -= lens[i]
	return pts[0]


## The part of `pts` between `s0` and `s1` meters along it, as an open polyline (for a closed run
## `s1` may pass its length and wrap).
static func slice(
	pts: PackedVector2Array, closed: bool, s0: float, s1: float
) -> PackedVector2Array:
	var lens := _lengths(pts, closed)
	var total := 0.0
	for l in lens:
		total += l
	var out := PackedVector2Array([point_at(pts, closed, fposmod(s0, total) if closed else s0)])
	# The corners passed between s0 and s1, over up to three laps of a closed run (s0 may lie in
	# its second lap, s1 less than a lap past it).
	var at := 0.0
	var laps := 3 if closed else 1
	for lap in laps:
		for i in lens.size():
			at += lens[i]
			var corner := pts[(i + 1) % pts.size()]
			if at > s0 + 1e-4 and at < s1 - 1e-4:
				out.append(corner)
	var end := point_at(pts, closed, fposmod(s1, total) if closed else s1)
	if out[out.size() - 1].distance_to(end) > 1e-4:
		out.append(end)
	return out


## Run `run` broken where `carved` (a Callable(Vector2) -> bool: is the rock under this map point
## carved away) holds along its line: the run itself when nothing is carved, else one open run per
## standing piece at least MIN_PIECE_M long, each with the openings that fall inside it moved to
## its own measure. [] when the whole run is carved.
static func break_run(run: Dictionary, carved: Callable) -> Array[Dictionary]:
	var pts: PackedVector2Array = run["points"]
	var closed: bool = run["closed"]
	var total := 0.0
	for l in _lengths(pts, closed):
		total += l
	var n := maxi(1, ceili(total / BREAK_STEP_M))
	# A closed run's last read is its first.
	var count := n if closed else n + 1
	var cut := PackedByteArray()
	cut.resize(count)
	var any := false
	for k in count:
		var on := bool(carved.call(point_at(pts, closed, total * k / n)))
		cut[k] = 1 if on else 0
		any = any or on
	if not any:
		return [run]
	# Standing intervals in meters along the run; a closed run is walked from its first carved
	# read once round, so a piece across its start is one piece.
	var start := 0
	if closed:
		while cut[start] == 0:
			start += 1
	var pieces: Array[Vector2] = []
	var open_at := -1.0
	for step in n + 1:
		var k := (start + step) % n if closed else step
		var s := total * float(start + step) / n
		if cut[k] == 0 and open_at < 0.0:
			open_at = s
		elif cut[k] == 1 and open_at >= 0.0:
			pieces.append(Vector2(open_at, s - total / n))
			open_at = -1.0
	if open_at >= 0.0:
		pieces.append(Vector2(open_at, total))
	var out: Array[Dictionary] = []
	for p in pieces:
		if p.y - p.x < MIN_PIECE_M:
			continue
		var piece := run.duplicate()
		piece["points"] = slice(pts, closed, p.x, p.y)
		piece["closed"] = false
		var openings: Array = []
		for o: Dictionary in run["openings"]:
			for shift: float in [0.0, total, 2.0 * total] if closed else [0.0]:
				var at := float(o["at"]) + shift
				if at - float(o["width"]) * 0.5 > p.x and at + float(o["width"]) * 0.5 < p.y:
					var moved := o.duplicate()
					moved["at"] = at - p.x
					openings.append(moved)
		piece["openings"] = openings
		piece["key"] = RoomPlan.run_key(piece)
		out.append(piece)
	return out


## Every run of `runs` broken by `carved` (break_run).
static func break_runs(runs: Array, carved: Callable) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for run: Dictionary in runs:
		out.append_array(break_run(run, carved))
	return out


## The light's occluders of wall runs `runs`: each run's line less its doorways, as two-point
## segments in map XZ.
static func wall_occluders(runs: Array) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	for run: Dictionary in runs:
		var pts: PackedVector2Array = run["points"]
		var closed: bool = run["closed"]
		var gaps: Array[Vector2] = []
		for o: Dictionary in run["openings"]:
			var half := float(o["width"]) * 0.5
			gaps.append(Vector2(float(o["at"]) - half, float(o["at"]) + half))
		var lens := _lengths(pts, closed)
		var s0 := 0.0
		for i in lens.size():
			var a := pts[i]
			var b := pts[(i + 1) % pts.size()]
			var pieces: Array[Vector2] = [Vector2(0.0, lens[i])]
			for g in gaps:
				var next: Array[Vector2] = []
				for p in pieces:
					var lo := g.x - s0
					var hi := g.y - s0
					if hi <= p.x or lo >= p.y:
						next.append(p)
						continue
					if lo > p.x:
						next.append(Vector2(p.x, lo))
					if hi < p.y:
						next.append(Vector2(hi, p.y))
				pieces = next
			var d := (b - a) / maxf(lens[i], 1e-6)
			for p in pieces:
				if p.y - p.x > 0.05:
					out.append(PackedVector2Array([a + d * p.x, a + d * p.y]))
			s0 += lens[i]
	return out


## The outline of the standing rock over `rect` (map XZ) as two-point segments: the level set at
## `level` of `height` (a Callable(Vector2) -> float, the rock's standing height over the floor's
## base), traced by marching squares on samples OUTLINE_STEP_M apart. Runs of segments along one
## row or column are joined.
static func rock_outline(rect: Rect2, height: Callable, level: float) -> Array[PackedVector2Array]:
	var step := OUTLINE_STEP_M
	var nx := int(rect.size.x / step) + 1
	var nz := int(rect.size.y / step) + 1
	var inside := PackedByteArray()
	inside.resize(nx * nz)
	for j in nz:
		for i in nx:
			var p := rect.position + Vector2(i, j) * step
			inside[j * nx + i] = 1 if float(height.call(p)) >= level else 0
	var out: Array[PackedVector2Array] = []
	for j in nz - 1:
		for i in nx - 1:
			var a := inside[j * nx + i]
			var b := inside[j * nx + i + 1]
			var c := inside[(j + 1) * nx + i + 1]
			var d := inside[(j + 1) * nx + i]
			var code := a | (b << 1) | (c << 2) | (d << 3)
			if code == 0 or code == 15:
				continue
			var o := rect.position + Vector2(i, j) * step
			var table: Array = CASES[code]
			for e in range(0, table.size(), 2):
				var p0: Vector2 = o + MIDS[int(table[e])] * step
				var p1: Vector2 = o + MIDS[int(table[e + 1])] * step
				out.append(PackedVector2Array([p0, p1]))
	return _joined(out)


## Segments of `segs` that continue one another in a straight line, joined into one.
static func _joined(segs: Array[PackedVector2Array]) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	for s in segs:
		if not out.is_empty():
			var last := out[out.size() - 1]
			var d0 := (last[1] - last[0]).normalized()
			var d1 := (s[1] - s[0]).normalized()
			if last[1].distance_to(s[0]) < 1e-4 and d0.dot(d1) > 0.999:
				out[out.size() - 1] = PackedVector2Array([last[0], s[1]])
				continue
		out.append(s)
	return out
