class_name TerraRiverMerge
extends RefCounted
## A river drawn along a river already there merges into it (card river-gesture item 3, made the
## default by card river-merge). Drawn twice along one line, the document held two drawn rivers
## (kind 18) over each other: the derive solved both, the upper pool swelled, the fall doubled in
## width and a dark carved patch stayed at its foot.
##
## Where it happens: in the document, as edits of the stroke's own gesture, so the merge is one
## history entry with the stroke (undo takes it back) and a peer applies the same edits as the host
## (nothing is decided in the derive, which stays a pure function of the document). Two ways in:
## - pressed inside a river (river_at), the stroke edits that river from its first held frame
##   (TerraWaterLive._merged): every frame sends the river with the line so far spliced in, so no
##   second river is ever drawn, held or settled. A line that leaves the river puts it back and
##   goes on as a river of its own (a branch drawn out of a river).
## - pressed outside and run along a river (merge_of, at the release, TerraWaterLive._merge): the
##   stroke's primitive is removed and the old river's line replaced by the merged line.
## Card river-merge found why the spike's film still showed two falls: its merge ran only at the
## release, so the held stroke was a second river all the way down, and the testbed's screen
## driver drew the second stroke 2-3 m off the first (it lays the stroke on the plane of the
## press's ground, which the first river had carved), so the reversed redraw was never merged.
##
## The rule (pure, map XZ): the new line merges into the drawn river it runs along, the one with the
## largest share of its points within reach (reach_of: the two half-widths, the bands overlap), at
## least SHARE_MIN. Its direction is read against the old line's (the sum of its segments along
## the old tangent) and a reversed stroke is turned round, so the old river's flow is kept. The
## merged line is the old line up to the stroke's start, the stroke, and the old line on from its
## end, the old points within a half-width of each splice dropped so the joins do not kink; a stroke
## that runs
## past either end of the old river extends it there. The width is the wider of the two, the depth
## the old river's. A tributary that only touches the river at its end has a small share and stays
## its own river.

## The least share of the new line's points within the old river's reach that merges it.
const SHARE_MIN := 0.6

## The most projections _project remembers before it starts over.
const MEMO_MAX := 8192

## The switch (the film's A/B; off: a stroke along a river adds a second river, as before).
static var on := true
## _project's memo: the line it was made for and its projections by point. Main thread only (the
## live stroke and the release).
static var _memo_line := PackedVector2Array()
static var _memo := {}


## The merge of a drawn river `new_points` (map XZ, flow order as drawn) of half-width `new_hw`
## into `terra`'s drawn rivers, the primitive `skip` aside (the stroke's own): {"id": the river it
## merges into, "data": that river's merged data (kind 18)}, or {} when it runs along none. Pure.
static func merge_of(
	terra: TerraDoc, new_points: PackedVector2Array, new_hw: float, skip: int
) -> Dictionary:
	if new_points.size() < 2:
		return {}
	var best := {}
	var best_share := SHARE_MIN
	for p: Dictionary in terra.prims:
		if int(p.kind) != TerraCore.RIVER_DRAWN or int(p.id) == skip or TerraDoc.is_muted(p):
			continue
		var data: PackedFloat32Array = p.data
		var old := points_of(data)
		if old.size() < 2:
			continue
		var share := share_within(new_points, old, reach_of(data, new_hw))
		if share >= best_share:
			best_share = share
			best = {"id": int(p.id), "data": data}
	if best.is_empty():
		return {}
	var out := merge_into(best.data, new_points, new_hw)
	return {} if out.is_empty() else {"id": int(best.id), "data": out}


## The drawn river (kind 18) of `terra` whose band holds map point `p`, for a stroke of half-width
## `new_hw` pressed there (the nearest by distance less reach), or -1. A stroke pressed inside a
## river edits that river from its first frame (TerraWaterLive). Pure.
static func river_at(terra: TerraDoc, p: Vector2, new_hw: float) -> int:
	var best := -1
	var best_gap := 0.0
	for prim: Dictionary in terra.prims:
		if int(prim.kind) != TerraCore.RIVER_DRAWN or TerraDoc.is_muted(prim):
			continue
		var data: PackedFloat32Array = prim.data
		var line := points_of(data)
		if line.size() < 2:
			continue
		var gap := _project(line, p).y - reach_of(data, new_hw)
		if gap <= best_gap:
			best_gap = gap
			best = int(prim.id)
	return best


## The reach within which a stroke of half-width `new_hw` runs along the river `data`: the two
## half-widths added, so the stroke's band overlaps the river's (overlapping bands are what drew
## the double river). A hand tracing a river wobbles and the pointer meets the bed under the
## water, so the stroke's centre line is often a metre off the river's. Pure.
static func reach_of(data: PackedFloat32Array, new_hw: float) -> float:
	return data[0] * 0.5 + new_hw


## The merged data of the river `old_data` (kind 18) and a stroke `new_points` of half-width
## `new_hw` (see the header), or an empty array when the stroke does not run along it (a share
## under SHARE_MIN) or doubles back on itself along it. Pure.
static func merge_into(
	old_data: PackedFloat32Array, new_points: PackedVector2Array, new_hw: float
) -> PackedFloat32Array:
	var old := points_of(old_data)
	if old.size() < 2 or new_points.size() < 2:
		return PackedFloat32Array()
	if share_along(new_points, old, reach_of(old_data, new_hw)) < SHARE_MIN:
		return PackedFloat32Array()
	var hw := maxf(old_data[0] * 0.5, new_hw)
	var line := merged_line(old, new_points, hw)
	if line.size() < 2:
		return PackedFloat32Array()
	var out := PackedFloat32Array([2.0 * hw, old_data[1], old_data[2]])
	for q in line:
		out.append_array([q.x, q.y])
	return out


## The share of `points` within `reach` of the polyline `line`. Pure.
static func share_within(
	points: PackedVector2Array, line: PackedVector2Array, reach: float
) -> float:
	var n := 0
	for q in points:
		if _project(line, q).y <= reach:
			n += 1
	return float(n) / float(maxi(points.size(), 1))


## The share of `points` that run along the polyline `line`: within `reach` of it, or past one of
## its ends (a stroke that carries a river on past its end extends it; only points beside the
## river's run, a branch, count against). Pure.
static func share_along(
	points: PackedVector2Array, line: PackedVector2Array, reach: float
) -> float:
	var total := _arcs(line)[line.size() - 1]
	var n := 0
	for q in points:
		var at := _project(line, q)
		if at.y <= reach or at.x <= 1e-3 or at.x >= total - 1e-3:
			n += 1
	return float(n) / float(maxi(points.size(), 1))


## The old line `old` with the stroke `stroke` spliced in (see the header), `hw` the merged
## half-width. Pure.
static func merged_line(
	old: PackedVector2Array, stroke: PackedVector2Array, hw: float
) -> PackedVector2Array:
	var s := stroke.duplicate()
	if _along(old, s) < 0.0:
		s.reverse()
	var a := _project(old, s[0]).x
	var b := _project(old, s[s.size() - 1]).x
	if b < a:
		# The stroke doubles back on itself along the river: no clean splice.
		return PackedVector2Array()
	var arc := _arcs(old)
	var out := PackedVector2Array()
	for i in old.size():
		if arc[i] < a - hw:
			out.append(old[i])
	out.append_array(s)
	for i in old.size():
		if arc[i] > b + hw:
			out.append(old[i])
	return out


## The sum of `stroke`'s segments along `old`'s tangent at each segment's middle: under 0 when the
## stroke runs against the old river's flow. Pure.
static func _along(old: PackedVector2Array, stroke: PackedVector2Array) -> float:
	var sum := 0.0
	for i in range(1, stroke.size()):
		var seg := stroke[i] - stroke[i - 1]
		var k := int(_project(old, (stroke[i] + stroke[i - 1]) * 0.5).z)
		sum += seg.dot((old[k + 1] - old[k]).normalized())
	return sum


## The projection of `q` onto polyline `line`: (arc length along it, distance to it, the segment's
## index). Pure; remembered per point for the last line (_memo), since a merging stroke projects
## its whole line onto the same river every held frame (card river-speed: 1.4 ms a frame).
static func _project(line: PackedVector2Array, q: Vector2) -> Vector3:
	if line != _memo_line or _memo.size() > MEMO_MAX:
		_memo_line = line
		_memo = {}
	var hit: Variant = _memo.get(q)
	if hit != null:
		return hit
	var at := _project_now(line, q)
	_memo[q] = at
	return at


static func _project_now(line: PackedVector2Array, q: Vector2) -> Vector3:
	var best := Vector3(0.0, INF, 0.0)
	var run := 0.0
	for i in range(line.size() - 1):
		var p0 := line[i]
		var p1 := line[i + 1]
		var c := Geometry2D.get_closest_point_to_segment(q, p0, p1)
		var d := c.distance_to(q)
		if d < best.y:
			best = Vector3(run + p0.distance_to(c), d, float(i))
		run += p0.distance_to(p1)
	return best


## The arc length at each point of `line`. Pure.
static func _arcs(line: PackedVector2Array) -> PackedFloat32Array:
	var out := PackedFloat32Array([0.0])
	for i in range(1, line.size()):
		out.append(out[i - 1] + line[i - 1].distance_to(line[i]))
	return out


## A drawn river's points (kind 18 data: width, depth, flow, then x, z pairs). Pure.
static func points_of(data: PackedFloat32Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for k in range(3, data.size() - 1, 2):
		out.append(Vector2(data[k], data[k + 1]))
	return out
