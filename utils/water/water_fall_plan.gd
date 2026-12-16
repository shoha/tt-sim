class_name WaterFallPlan
extends RefCounted

## The ground profile along a river line, pure: which way a drawn line runs (is_uphill(),
## orient(): water runs downhill, so a line drawn up a slope is turned round, and its falls face
## downstream), and the ground sampled every sample step along it (fine_profile(), the "fine
## profile") with the arc-length helpers it and WaterFalls share (arcs(), point_at(), slope()).
## The Water tool's preview and TerraWaterTools orient a stroke with it before the terrain core
## plans the river; WaterFalls reads the fine profile to find a fall's face on the ground as it
## is. The fall rule's constants live in WaterFalls. Summary: docs/systems/waterfalls.md.


## True when a stroke whose ground along it is `ground` was drawn uphill: its last point
## stands FALL_MIN_DROP_M or more above its first. Flat and gently rising strokes keep their
## drawn direction.
static func is_uphill(ground: PackedFloat32Array) -> bool:
	return ground.size() >= 2 and ground[-1] - ground[0] >= WaterFalls.FALL_MIN_DROP_M


## `points`, `widths` and `ground` reversed when the stroke is uphill (is_uphill()), as
## they are otherwise: [PackedVector2Array, PackedFloat32Array, PackedFloat32Array], copies.
static func orient(
	points: PackedVector2Array, widths: PackedFloat32Array, ground: PackedFloat32Array
) -> Array:
	var line := points.duplicate()
	var sizes := widths.duplicate()
	var heights := ground.duplicate()
	if is_uphill(ground):
		line.reverse()
		sizes.reverse()
		heights.reverse()
	return [line, sizes, heights]


## The ground along the polyline `points` every `step` meters of arc length (a little less,
## so both ends are samples): {"arc": PackedFloat32Array, "points": PackedVector2Array,
## "ground": PackedFloat32Array of `ground_of`(point)}; empty arrays for fewer than two
## points.
static func fine_profile(
	points: PackedVector2Array, step: float, ground_of: Callable
) -> Dictionary:
	var arc := PackedFloat32Array()
	var at := PackedVector2Array()
	var ground := PackedFloat32Array()
	var arc_lengths := arcs(points)
	if points.size() >= 2 and arc_lengths[-1] > 1e-9:
		var total := arc_lengths[-1]
		var count := maxi(1, ceili(total / maxf(step, 1e-3) - 1e-6))
		var interval := total / count
		for n in count + 1:
			var s := minf(n * interval, total)
			arc.append(s)
			at.append(point_at(points, arc_lengths, s))
	for p in at:
		ground.append(ground_of.call(p))
	return {"arc": arc, "points": at, "ground": ground}


## The fall per meter of step `k` of a fine profile (positive where the ground falls).
static func slope(arc: PackedFloat32Array, ground: PackedFloat32Array, k: int) -> float:
	return (ground[k] - ground[k + 1]) / maxf(arc[k + 1] - arc[k], 1e-6)


## Arc length at each point of `points`.
static func arcs(points: PackedVector2Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var total := 0.0
	for i in points.size():
		if i > 0:
			total += points[i - 1].distance_to(points[i])
		out.append(total)
	return out


## The point of `points` (arcs `arc_lengths`, arcs()) at arc `s`.
static func point_at(
	points: PackedVector2Array, arc_lengths: PackedFloat32Array, s: float
) -> Vector2:
	var where := _locate(arc_lengths, s)
	var k := int(where.x)
	return points[k].lerp(points[k + 1], where.y)


## Where arc `s` falls on a line with point arcs `arc_lengths`: Vector2(segment, t along it
## 0..1).
static func _locate(arc_lengths: PackedFloat32Array, s: float) -> Vector2:
	var k := 0
	while k < arc_lengths.size() - 2 and arc_lengths[k + 1] < s:
		k += 1
	var span := arc_lengths[k + 1] - arc_lengths[k]
	var t := clampf((s - arc_lengths[k]) / span, 0.0, 1.0) if span > 1e-9 else 0.0
	return Vector2(k, t)
