extends RefCounted

## Shared ground-building helpers for the water tests (test_water_carve.gd,
## test_water_falls.gd, test_water_tool.gd, the corpus cases; not a test file itself: GUT only
## collects test_*.gd). Preload it as a const. The shapes are built with the project's own tools
## (the tier profile through HeightStroke) or as plain functions of the map XZ, the carve is
## applied as a carve is (min with the ground), rivers are planned with the document river planner
## (WaterEdit.plan_river, WaterCarve.river_goals) and ponds dug by hand (pond()).


## Heights set by `shape_of` (Callable(Vector2 map XZ) -> float) at every sample of `doc`.
static func shape(doc: MapDocument, shape_of: Callable) -> void:
	var heights := PackedFloat32Array()
	heights.resize(doc.sample_count())
	for z in doc.samples_z():
		for x in doc.samples_x():
			heights[doc.sample_index(x, z)] = shape_of.call(doc.sample_to_world(Vector2(x, z)))
	doc.heights = heights


## A Tier stroke to `target` along the capsule `from`-`to` of `radius`, run to rest: the
## real tier profile (HeightBrush.tier_goal through HeightStroke), face, rounded lip and all.
static func tier(
	doc: MapDocument, from: Vector2, to: Vector2, radius: float, target: float
) -> void:
	var stroke := HeightStroke.begin(doc, HeightBrush.TIER, target)
	for _frame in 4:
		stroke.dab(from, to, radius, 0.05)
	stroke.complete()


## A straight tier one tier high whose top covers z < 0 (the face stands around
## z = -1.4..0.5, running along X).
static func tier_band(doc: MapDocument) -> void:
	tier(doc, Vector2(-30, -10), Vector2(30, -10), 10.0, doc.tier_height_m)


## A 35 degree ramp (slope 0.7) losing 7 m over 10 m along `along` (unit; +X by default):
## flat at 7 m up to 5 m before the origin, flat at 0 from 5 m past it.
static func ramp(doc: MapDocument, along: Vector2 = Vector2.RIGHT) -> void:
	shape(doc, func(p: Vector2) -> float: return clampf(7.0 - 0.7 * (p.dot(along) + 5.0), 0.0, 7.0))


## A straight river from `from` to `to` (one half-width `half`, depth class `depth`) planned
## and carved into `doc` with the document river planner, and set as its water: the stroke's
## reaches. A line drawn past the map edge keeps the part on the map, and the points past it
## become the river's course into the skirt (RiverExits).
static func river(
	doc: MapDocument,
	from: Vector2,
	to: Vector2,
	half: float,
	depth: WaterBody.Depth = WaterBody.Depth.WAIST
) -> Array[WaterBody]:
	var start := doc.heights.duplicate()
	# A line on the map is its two ends; one past the edge is sampled every half meter, as a drawn
	# line is, so the split falls at the edge.
	var half_extent := doc.extent_m() * 0.5
	var on_map := func(p: Vector2) -> bool:
		return absf(p.x) < half_extent.x and absf(p.y) < half_extent.y
	var count := 2
	if not (on_map.call(from) and on_map.call(to)):
		count = maxi(2, ceili(from.distance_to(to) / 0.5) + 1)
	var line := PackedVector2Array()
	var widths := PackedFloat32Array()
	for i in count:
		line.append(from.lerp(to, float(i) / float(count - 1)))
		widths.append(half)
	var split := RiverExits.split_line(
		line,
		widths,
		half_extent,
		AuthoredTerrain.skirt_width_m()
	)
	var bodies := WaterEdit.plan_river(doc, split.inside, split.widths, depth)
	if bodies.is_empty():
		return bodies
	RiverExits.attach(bodies, split)
	carve(doc, WaterCarve.river_goals(doc, bodies, start))
	doc.water_bodies = WaterEdit.with_bodies(doc, bodies)
	return bodies


## tier_band() with a river over it along Z (one fall at the brink): river() from
## (0, -12) to (0, 12).
static func tier_fall(
	doc: MapDocument, half: float = 1.0, depth: WaterBody.Depth = WaterBody.Depth.WAIST
) -> Array[WaterBody]:
	tier_band(doc)
	return river(doc, Vector2(0, -12), Vector2(0, 12), half, depth)


## ramp() with a river down it along X (two falls once carved): river() from (-14, 0)
## to (14, 0).
static func ramp_falls(
	doc: MapDocument, half: float = 0.55, depth: WaterBody.Depth = WaterBody.Depth.ANKLE
) -> Array[WaterBody]:
	ramp(doc)
	return river(doc, Vector2(-14, 0), Vector2(14, 0), half, depth)


## Digs pond `id` of depth class `depth` into `snapshot` (a document whose pond_mask already holds
## the pond's samples, consumed: it ends as the document after the dig) by hand: the level is the
## lowest ground on the rim of its mask minus WaterGeometry.FREEBOARD_M (rim_level(); with
## `with_water`, a rim sample in a stream's water counts at the stream's level plus the freeboard,
## so a pond dug over a stream meets it), and every mask sample is lowered to a flat bed the class's
## depth under that level. Returns {"level", "bodies", "dressing"}.
static func pond(
	snapshot: MapDocument, id: int, depth: WaterBody.Depth, with_water: bool
) -> Dictionary:
	var water := WaterGeometry.levels(snapshot) if with_water else PackedFloat32Array()
	var level := rim_level(snapshot, id, water)
	var body := WaterBody.pond(id, depth, level)
	snapshot.water_bodies = _with_pond(snapshot, body)
	var heights := snapshot.heights.duplicate()
	var bed := level - body.depth_m()
	for i in heights.size():
		if snapshot.pond_mask[i] == id:
			heights[i] = minf(heights[i], bed)
	snapshot.heights = heights
	return {
		"level": level,
		"bodies": snapshot.water_bodies,
		"dressing": WaterDressing.refresh(snapshot),
	}


## The level of pond `id` of `doc`: the lowest ground on the rim of its mask (a mask sample with a
## 4-neighbor outside it or on the map edge) minus WaterGeometry.FREEBOARD_M; a rim sample in
## water of `water` (WaterGeometry.levels(), or empty) counts at least that water's level plus the
## freeboard. NAN when the pond has no area.
static func rim_level(
	doc: MapDocument, id: int, water: PackedFloat32Array = PackedFloat32Array()
) -> float:
	var mask := doc.pond_mask
	if mask.size() != doc.sample_count():
		return NAN
	var width := doc.samples_x()
	var depth := doc.samples_z()
	var low := INF
	for z in depth:
		for x in width:
			var i := z * width + x
			if mask[i] != id:
				continue
			var edge := x == 0 or z == 0 or x == width - 1 or z == depth - 1
			if not edge:
				edge = (
					mask[i - 1] != id
					or mask[i + 1] != id
					or mask[i - width] != id
					or mask[i + width] != id
				)
			if edge:
				var h := doc.heights[i]
				if i < water.size() and water[i] != WaterGeometry.DRY:
					h = maxf(h, water[i] + WaterGeometry.FREEBOARD_M)
				low = minf(low, h)
	return NAN if is_inf(low) else low - WaterGeometry.FREEBOARD_M


## The ground a river plan reads at map point `p` of `doc`, asked per point: the ground, or under
## existing water that water's level plus the freeboard (`courses`, WaterGeometry.river_courses(),
## saves the smoothing). The oracle the batch readers (WaterGeometry.water_ground_reader) match.
static func water_ground_at(doc: MapDocument, p: Vector2, courses: Dictionary = {}) -> float:
	var ground := WaterGeometry.ground_at(doc, p)
	var level := WaterGeometry.level_at(doc, p, -1, courses)
	if level != WaterGeometry.DRY and ground < level:
		return level + WaterGeometry.FREEBOARD_M
	return ground


## `doc`'s bodies with pond `body` in place of any body with its id.
static func _with_pond(doc: MapDocument, body: WaterBody) -> Array[WaterBody]:
	var bodies: Array[WaterBody] = []
	for other in doc.water_bodies:
		if other.id != body.id:
			bodies.append(other)
	bodies.append(body)
	return bodies


## Applies WaterCarve goals to `doc` (min with the ground), as the editor does.
static func carve(doc: MapDocument, goals: Dictionary) -> void:
	var rect: Rect2i = goals.rect
	var values: PackedFloat32Array = goals.goals
	var heights := doc.heights.duplicate()
	for j in rect.size.y:
		for i in rect.size.x:
			var goal := values[j * rect.size.x + i]
			var at := (rect.position.y + j) * doc.samples_x() + rect.position.x + i
			if not is_inf(goal):
				heights[at] = minf(heights[at], goal)
	doc.heights = heights
