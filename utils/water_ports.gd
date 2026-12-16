class_name WaterPorts
extends RefCounted

## The ports of a stroke: what a river's end does near other water, pure and static, reading a
## MapDocument and never changing it.
##  - end_decision(): the endpoint snap or flag table of 04-input-conditioning 5.1 for one stroke
##    end near other water (a typed transition: join, inflow, fall into, or a flagged hint with the
##    fixes an author could take). TerraWaterTools reads it for a river the terrain core carved
##    (its end hints, WaterHints); WaterEdit.plan_river, the document river planner the tests build
##    their rivers with, snaps its ends by it;
##  - water_within(): whether a point lies in or near water.
## Loaded by path (WaterEdit.PORTS_PATH: naming it would join the start-up script graph,
## test_boot_graph).

## A stroke end within this of other water is looked at (WaterField.END_NEAR_M), or within its
## own snap reach when that is longer.
const SEARCH_M := WaterField.END_NEAR_M
## The snap reach of an end (snap_reach()): this many half-widths of its own stroke (the brush's
## whole width), at least MIN_SNAP_M. 1.5 half-widths was used while a join still raised film and
## bridged runs in the field; with junctions one bed, 2 is the reach.
const SNAP_PER_HALF_WIDTH := 2.0
const MIN_SNAP_M := 1.0


## What to do with the end `at` of a stroke (half-width `half_width`, water level `level` there)
## near other water of `doc`; `head` is true for the stroke's upstream end. Bodies in `own` (ids)
## are the stroke's own and ignored. Returns {"action", "target" (the snapped end, `at` if none),
## "displacement", "other_body" (0 none), "gap" (the other water's level minus the end's),
## "distance" (to its edge), "kind" (the hint kind), "fixes" (what the author may do)}. Actions:
## &"none" (nothing near, or already inside water), &"join" (levels within the dead band: snap and
## join), &"inflow" (the other water is lower by a riffle: snap), &"fall_into" (lower by a fall:
## snap and plan the fall into it), &"outlet" (a head at a pond that can feed it: snap, level =
## the pond's), &"flag" (never changed: uphill, perched head, or too far to snap).
static func end_decision(
	doc: MapDocument,
	at: Vector2,
	level: float,
	half_width: float,
	head: bool,
	own: PackedInt32Array
) -> Dictionary:
	var out := {
		"action": &"none",
		"target": at,
		"displacement": 0.0,
		"other_body": 0,
		"gap": 0.0,
		"distance": INF,
		"kind": &"",
		"fixes": [],
	}
	var reach := snap_reach(half_width)
	var near := _nearest_water(doc, at, own, maxf(SEARCH_M, reach))
	# An end already inside other water (join_line put it there) has nothing to decide.
	if near.is_empty() or float(near.distance) <= 0.0 or _pond_at(doc, at) in _others(doc, own):
		return out
	var other: WaterBody = doc.water_body(near.id)
	var gap := other.level_m - level
	out.other_body = near.id
	out.gap = gap
	out.distance = near.distance
	var inside: Vector2 = near.point + (near.point - at).normalized() * WaterEdit.JOIN_INSET_M
	var in_reach: bool = near.distance <= reach
	if absf(gap) < WaterField.LEVEL_GAP_M:
		if in_reach:
			_snap(out, &"join", inside, at)
		return out
	if head:
		if gap >= -WaterGeometry.FREEBOARD_M and in_reach:
			_snap(out, &"outlet", inside, at)
		elif gap < 0.0:
			out.action = &"flag"
			out.kind = &"head_above_water"
			out.fixes = [&"carve_fall", &"move_head", &"keep_spring"]
		return out
	if gap > 0.0:
		out.action = &"flag"
		out.kind = &"end_below_water"
		out.fixes = [&"raise_end", &"make_outlet", &"keep"]
	elif in_reach:
		_snap(out, &"fall_into" if -gap >= WaterFalls.FALL_MIN_DROP_M else &"inflow", inside, at)
	else:
		out.action = &"flag"
		out.kind = &"end_near_water_below"
		out.fixes = [&"extend_to_water", &"carve_fall", &"keep"]
	return out


## How far the end of a stroke `half_width` wide reaches for other water to join: its own width
## (SNAP_PER_HALF_WIDTH half-widths), at least MIN_SNAP_M.
static func snap_reach(half_width: float) -> float:
	return maxf(SNAP_PER_HALF_WIDTH * half_width, MIN_SNAP_M)


## True when `at` lies in water of `doc` or within `reach` meters of its edge.
static func water_within(doc: MapDocument, at: Vector2, reach: float) -> bool:
	if WaterGeometry.is_wet_at(doc, at):
		return true
	return not _nearest_water(doc, at, PackedInt32Array(), reach).is_empty()


## The ids of the ponds of `doc` that are not in `own`.
static func _others(doc: MapDocument, own: PackedInt32Array) -> Array[int]:
	var ids: Array[int] = []
	for body in doc.water_bodies:
		if not body.is_river() and not own.has(body.id):
			ids.append(body.id)
	return ids


static func _snap(out: Dictionary, action: StringName, target: Vector2, at: Vector2) -> void:
	out.action = action
	out.target = target
	out.displacement = at.distance_to(target)


## The pond id under map point `p` (0 none).
static func _pond_at(doc: MapDocument, p: Vector2) -> int:
	if doc.pond_mask.size() != doc.sample_count():
		return 0
	var s := doc.world_to_sample(p).round()
	var x := clampi(int(s.x), 0, doc.samples_x() - 1)
	var z := clampi(int(s.y), 0, doc.samples_z() - 1)
	return doc.pond_mask[doc.sample_index(x, z)]


## The nearest other water within `search` meters of `at` (outside `own` ids): {"id", "distance"
## to its edge, "point" (the nearest water point)}, or {}.
static func _nearest_water(
	doc: MapDocument, at: Vector2, own: PackedInt32Array, search: float = SEARCH_M
) -> Dictionary:
	var best := {}
	var best_d := search
	var step := doc.sample_step()
	if doc.pond_mask.size() == doc.sample_count():
		var c := doc.world_to_sample(at).round()
		var reach := int(ceil(search / minf(step.x, step.y)))
		for dz in range(-reach, reach + 1):
			for dx in range(-reach, reach + 1):
				var x := int(c.x) + dx
				var z := int(c.y) + dz
				if x < 0 or z < 0 or x >= doc.samples_x() or z >= doc.samples_z():
					continue
				var id := doc.pond_mask[doc.sample_index(x, z)]
				if id == 0 or own.has(id):
					continue
				var point := doc.sample_to_world(Vector2(x, z))
				var d := point.distance_to(at)
				if d < best_d:
					best_d = d
					best = {"id": id, "distance": d, "point": point}
	for body in doc.water_bodies:
		if not body.is_river() or own.has(body.id) or body.points.size() < 2:
			continue
		var near := WaterGeometry.nearest_on_polyline(body.points, at)
		if near.y < 0.0:
			continue
		var edge := near.x - WaterGeometry.width_at(body.half_widths, int(near.y), near.z)
		if edge < best_d:
			var segment := int(near.y)
			var point := body.points[segment].lerp(body.points[segment + 1], near.z)
			best_d = maxf(edge, 0.0)
			best = {"id": body.id, "distance": maxf(edge, 0.0), "point": point}
	return best
