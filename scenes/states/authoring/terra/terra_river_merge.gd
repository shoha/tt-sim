class_name TerraRiverMerge
extends RefCounted
## A river drawn along a river already there merges into it (card river-gesture, item 3; a spike
## behind `on`, default off). Drawn twice along one line, the document held two drawn rivers (kind
## 18) over each other: the derive solved both, the upper pool swelled, the fall doubled in width
## and a dark carved patch stayed at its foot.
##
## Where it happens: at the stroke's commit, in the document, as edits of the stroke's own gesture
## (TerraWaterLive.end_river): the new river's primitive is removed and the old one's line is
## replaced by the merged line. So the merge is one history entry with the stroke (undo takes both
## back), and a peer applies the same edits as the host (nothing is decided in the derive, so the
## derive stays a pure function of the document).
##
## The rule (pure, map XZ): the new line merges into the drawn river it runs along, the one with the
## largest share of its points within that river's half-width (or its own, the wider), at least
## SHARE_MIN. Its direction is read against the old line's (the sum of its segments along the old
## tangent) and a reversed stroke is turned round, so the old river's flow is kept. The merged line
## is the old line up to the stroke's start, the stroke, and the old line on from its end, the old
## points within a half-width of each splice dropped so the joins do not kink; a stroke that runs
## past either end of the old river extends it there. The width is the wider of the two, the depth
## the old river's. A tributary that only touches the river at its end has a small share and stays
## its own river.

## The least share of the new line's points within the old river's reach that merges it.
const SHARE_MIN := 0.6

## The switch (the film's A/B; off: a stroke along a river adds a second river, as before).
static var on := false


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
		var reach := maxf(data[0] * 0.5, new_hw)
		var share := share_within(new_points, old, reach)
		if share >= best_share:
			best_share = share
			best = {"id": int(p.id), "data": data, "old": old}
	if best.is_empty():
		return {}
	var old_data: PackedFloat32Array = best.data
	var hw := maxf(old_data[0] * 0.5, new_hw)
	var line := merged_line(best.old, new_points, hw)
	if line.size() < 2:
		return {}
	var out := PackedFloat32Array([2.0 * hw, old_data[1], old_data[2]])
	for q in line:
		out.append_array([q.x, q.y])
	return {"id": int(best.id), "data": out}


## The share of `points` within `reach` of the polyline `line`. Pure.
static func share_within(
	points: PackedVector2Array, line: PackedVector2Array, reach: float
) -> float:
	var n := 0
	for q in points:
		if _project(line, q).y <= reach:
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
## index). Pure.
static func _project(line: PackedVector2Array, q: Vector2) -> Vector3:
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
