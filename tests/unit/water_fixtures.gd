extends RefCounted

## Shared ground and water builders for the water tests (test_water_falls.gd, test_water_tool.gd,
## test_river_profile.gd, the corpus cases and more; not a test file itself: GUT only collects
## test_*.gd). Preload it as a const. The shapes are built with the project's own tools (the tier
## profile through HeightStroke) or as plain functions of the map XZ. Rivers come from the terrain
## core as a player's do: the document gets a terrain section holding its ground as it is
## (ground_section()), a drawn river primitive is added the way the River tool adds one, and the
## derive's heights and water land in the document (river(), river_line(), core_pond()); those need
## the native library, so their callers mark a test pending without it. A pond or a straight river
## can also be dug by hand into a document with no section (pond(), dug_river()), for tests of the
## readers that need no core or a waterline at a known place.

## A line a test draws is sampled this often (m), about as densely as a pointer records a stroke.
const DRAWN_STEP_M := 0.5
## The edge of a ground section's sculpt raster tile (derive samples): the kind's largest.
const TILE_SAMPLES := 64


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


## A hillside of two 35 degree pitches (slope 0.7) along +X, each losing 3.5 m over 5 m, with a
## 6 m shelf between them: flat at 7 m up to x -3, the shelf at 3.5 m from x 2 to 8, flat at 0
## from x 13. The core makes a fall of each pitch; a 4 m shelf, or one 7 m pitch, makes one fall.
static func hillside(doc: MapDocument) -> void:
	shape(
		doc,
		func(p: Vector2) -> float:
			var upper := clampf(3.5 - 0.7 * (p.x + 3.0), 0.0, 3.5)
			return upper + clampf(3.5 - 0.7 * (p.x - 8.0), 0.0, 3.5)
	)


## A straight river from `from` to `to` (half-width `half`, depth class `depth`, level `level`)
## written and dug by hand, with no terrain core: one reach, its channel a rounded bed the class's
## depth under the level that meets the level exactly at the half-width (the waterline), then a
## bank rising over 0.6 m to the ground as it was. For tests of the readers of a river (the
## scatter's wet term) that need a known waterline.
static func dug_river(
	doc: MapDocument, from: Vector2, to: Vector2, half: float, depth: WaterBody.Depth, level: float
) -> WaterBody:
	var body := WaterBody.river(
		doc.next_water_id(),
		PackedVector2Array([from, to]),
		PackedFloat32Array([half, half]),
		depth,
		level
	)
	var bed := level - body.depth_m()
	var heights := doc.heights.duplicate()
	for z in doc.samples_z():
		for x in doc.samples_x():
			var p := doc.sample_to_world(Vector2(x, z))
			var d := p.distance_to(Geometry2D.get_closest_point_to_segment(p, from, to))
			var i := doc.sample_index(x, z)
			if d <= half:
				heights[i] = minf(heights[i], lerpf(bed, level, (d / half) * (d / half)))
			elif d < half + 0.6:
				heights[i] = minf(heights[i], lerpf(level, heights[i], (d - half) / 0.6))
	doc.heights = heights
	var bodies := doc.water_bodies.duplicate()
	bodies.append(body)
	doc.water_bodies = bodies
	return body


## A straight river from `from` to `to` (one half-width `half`, depth class `depth`) made by the
## terrain core: river_line() as the Water tool's River stroke adds it. Returns the river's reaches
## (empty without the native library: a caller marks its test pending first,
## TerraCore.native_available()).
static func river(
	doc: MapDocument,
	from: Vector2,
	to: Vector2,
	half: float,
	depth: WaterBody.Depth = WaterBody.Depth.WAIST
) -> Array[WaterBody]:
	return river_line(doc, drawn([from, to]), half, depth)


## The polyline through `corners` (map XZ) sampled every DRAWN_STEP_M along each segment, its
## corners kept, as a pointer records a stroke.
static func drawn(corners: Array) -> PackedVector2Array:
	var line := PackedVector2Array()
	for p: Vector2 in corners:
		if not line.is_empty():
			var from := line[-1]
			var steps := ceili(from.distance_to(p) / DRAWN_STEP_M)
			for k in range(1, steps):
				line.append(from.lerp(p, float(k) / steps))
		line.append(p)
	return line


## A river along `line` (map XZ as drawn, downstream unless it climbs: the core turns a line drawn
## uphill round) of half-width `half` and depth class `depth`, added to `doc`'s terrain section as
## the Water tool's River stroke adds one (a drawn river primitive,
## TerraWaterTools.drawn_river_data) and derived (core_derive()): the core conditions, plans and
## carves it, the heights are the derive's, and the water is every body the derive makes. A
## document without a section first gets one that holds its heights as they are
## (ground_section()). A line drawn past the map edge runs on into the skirt (the derive's exit,
## TerraWaterBridge). Returns the river's reaches downstream (empty without the native library or
## when the core makes no water of it).
static func river_line(
	doc: MapDocument, line: PackedVector2Array, half: float, depth: WaterBody.Depth
) -> Array[WaterBody]:
	var none: Array[WaterBody] = []
	if not TerraCore.native_available():
		return none
	var terra := section_of(doc)
	var widths := PackedFloat32Array([half])
	var id := terra.add(
		TerraCore.RIVER_DRAWN,
		TerraWaterTools.drawn_river_data(line, widths, WaterBody.DEPTH_M[depth])
	)
	var derive := core_derive(doc)
	if derive == null:
		return none
	return reaches_of(doc, derive, id)


## A pond of depth class `depth` made by the terrain core: a dabbed pond primitive (as the Water
## tool's Pond brush lays one) of capsules of `radius` along `path` (map XZ), added to `doc`'s
## section (section_of()) and derived. Returns the pond's body, or null (no library, or the core
## made no pond).
static func core_pond(
	doc: MapDocument, path: PackedVector2Array, radius: float, depth: WaterBody.Depth
) -> WaterBody:
	if not TerraCore.native_available():
		return null
	var terra := section_of(doc)
	var data := PackedFloat32Array([WaterBody.DEPTH_M[depth]])
	for i in path.size():
		var a := path[maxi(i - 1, 0)]
		data.append_array([a.x, a.y, path[i].x, path[i].y, radius])
	var before := doc.water_bodies.size()
	terra.add(TerraCore.POND_DABS, data)
	if core_derive(doc) == null:
		return null
	# Ponds follow every river in the derive's ids, in document order: the new one is the last.
	var last: WaterBody = doc.water_bodies[-1] if doc.water_bodies.size() > before else null
	return last if last != null and not last.is_river() else null


## `doc`'s terrain section, made first (ground_section()) when it has none.
static func section_of(doc: MapDocument) -> TerraDoc:
	if doc.terra == null:
		doc.terra = ground_section(doc)
	return doc.terra as TerraDoc


## A terrain section whose ground is `doc`'s heights as they stand: a level plane at 0 and folded
## sculpt rasters (kind 9, at most a 64-sample tile each, the tiles disjoint) over the whole derive
## grid, each derive sample the doc heights read bilinearly there, so the derive's ground at every
## document sample is the document's own height (every second derive sample is a document sample).
## Any shape a test builds on a plain document (tier(), ramp(), shape()) is the core's ground.
static func ground_section(doc: MapDocument) -> TerraDoc:
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([0.0, 0.0, 0.0]))
	var gd := TerraCore.grid_for(doc)
	var size: Vector2i = gd["size"]
	var ext: Vector2 = gd["extent"]
	var step := Vector2(ext.x / (size.x - 1), ext.y / (size.y - 1))
	var edge: int = TILE_SAMPLES
	for j0 in range(0, size.y, edge):
		for i0 in range(0, size.x, edge):
			var nx := mini(edge, size.x - i0)
			var nz := mini(edge, size.y - j0)
			var data := PackedFloat32Array(
				[-ext.x * 0.5 + i0 * step.x, -ext.y * 0.5 + j0 * step.y, step.x, step.y, nx, nz, 1]
			)
			for j in nz:
				for i in nx:
					data.append(_doc_height(doc, Vector2(i0 + i, j0 + j) * 0.5))
			terra.add(TerraCore.SCULPT, data)
	return terra


## `doc`'s height at continuous document sample `s`, bilinear.
static func _doc_height(doc: MapDocument, s: Vector2) -> float:
	var x0 := clampi(floori(s.x), 0, doc.samples_x() - 1)
	var z0 := clampi(floori(s.y), 0, doc.samples_z() - 1)
	var x1 := mini(x0 + 1, doc.samples_x() - 1)
	var z1 := mini(z0 + 1, doc.samples_z() - 1)
	var fx := s.x - x0
	var fz := s.y - z0
	var top := lerpf(doc.heights[doc.sample_index(x0, z0)], doc.heights[doc.sample_index(x1, z0)], fx)
	var bottom := lerpf(
		doc.heights[doc.sample_index(x0, z1)], doc.heights[doc.sample_index(x1, z1)], fx
	)
	return lerpf(top, bottom, fz)


## Derives `doc`'s terrain section in full and lands it as a map's session lands a derive: the
## heights are the derive's, the water is every body and the pond mask the derive makes
## (TerraBridge.water_of), and the derived record is made so a load's check matches. Returns the
## derive, or null (no library, or the water passed a cap).
static func core_derive(doc: MapDocument) -> TerraDeriveFace:
	var terra := doc.terra as TerraDoc
	var derive := TerraCache.derive_for(terra, doc)
	if derive == null:
		return null
	doc.heights = derive.doc_heights()
	terra.derived = TerraCache.make_record(terra, doc, derive)
	var water := TerraBridge.water_of(derive, doc)
	if water.has("error"):
		return null
	doc.water_bodies = water["bodies"]
	doc.pond_mask = water["pond_mask"]
	return derive


## The reaches `derive` made of river primitive `id` of `doc`'s section, downstream: the bodies'
## ids are rivers in document order, each one's reaches downstream (TerraWaterBridge), so the
## river's are the run after every earlier river's.
static func reaches_of(doc: MapDocument, derive: TerraDeriveFace, id: int) -> Array[WaterBody]:
	var out: Array[WaterBody] = []
	var first := 1
	var count := 0
	var falls := derive.falls()
	for r: Dictionary in derive.water_records().get("rivers", []):
		var n := TerraWaterBridge.river_reaches(r, falls, doc, 0, first).size()
		if int(r["id"]) == id:
			count = n
			break
		first += n
	for body in doc.water_bodies:
		if body.is_river() and body.id >= first and body.id < first + count:
			out.append(body)
	return out


## tier_band() with a river over it along Z (one fall at the brink): river() from
## (0, -12) to (0, 12).
static func tier_fall(
	doc: MapDocument, half: float = 1.0, depth: WaterBody.Depth = WaterBody.Depth.WAIST
) -> Array[WaterBody]:
	tier_band(doc)
	return river(doc, Vector2(0, -12), Vector2(0, 12), half, depth)


## hillside() with a river down it along X (a fall down each pitch): river() from (-14, 0) to
## (14, 0).
static func ramp_falls(
	doc: MapDocument, half: float = 0.55, depth: WaterBody.Depth = WaterBody.Depth.ANKLE
) -> Array[WaterBody]:
	hillside(doc)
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
