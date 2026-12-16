extends GutTest

## Waterfalls: the curtain, foam ring and mist geometry (WaterFallMesh) over a tier fall and the
## two falls down a hillside's pitches, rivers the terrain core makes (water_fixtures.tier_fall(),
## ramp_falls()), and what the falls add to the wet dressing (WaterDressing) and the flow bake
## (WaterFlowBaker) over their footprint. The script needs the native library.

const Fixtures := preload("res://tests/unit/water_fixtures.gd")
const EPSILON := 1e-3
## water.gdshader: FLOW_DEAD_ZONE and FLOW_MAX_VALID (test_water_flow_baker.gd).
const DEAD_ZONE := 0.02
const MAX_VALID := 1.1


## A 20 x 20 cell map (30.48 m, 123 samples a side, tier 1.524 m).
func _doc() -> MapDocument:
	return MapDocument.create_flat(Vector2i(20, 20), "grass", "test", 5)


func _tier_doc() -> MapDocument:
	var doc := _doc()
	Fixtures.tier_fall(doc)
	return doc


func _ramp_doc() -> MapDocument:
	var doc := _doc()
	Fixtures.ramp_falls(doc)
	return doc


func should_skip_script():
	return false if TerraCore.native_available() else TerraCorpus.NO_LIBRARY


## The fall mesh of `falls` on `doc`, as the water drawer builds it: their frames, then the mesh.
func _built(doc: MapDocument, falls: Array[Dictionary]) -> Dictionary:
	return WaterFallMesh.from_frames(WaterFallFrames.frames(doc, falls))


func _falls_of(doc: MapDocument) -> Dictionary:
	return _built(doc, WaterFalls.falls(doc))


## The vertex indices of `arrays` whose kind flag (COLOR.g) is `kind`.
func _of_kind(arrays: Array, kind: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	for i in colors.size():
		if absf(colors[i].g - kind) < 0.1:
			out.append(i)
	return out


## The fall of `falls` whose lower level is `bottom` (UV2.y), or {}.
func _fall_at(falls: Array[Dictionary], bottom: float) -> Dictionary:
	for fall in falls:
		if absf(float(fall.bottom) - bottom) < 1e-3:
			return fall
	return {}


func _dir3(fall: Dictionary) -> Vector3:
	var d: Vector2 = fall.dir
	return Vector3(d.x, 0.0, d.y)


# --- the curtain -----------------------------------------------------------------------------


func test_curtain_clears_the_rock_and_never_rises_over_the_upper_level() -> void:
	for doc in [_tier_doc(), _ramp_doc()]:
		var falls := WaterFalls.falls(doc)
		assert_gt(falls.size(), 0, "falls to build")
		var built := _built(doc, falls)
		var arrays: Array = built.arrays
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uv2s: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
		var curtain := _of_kind(arrays, WaterFallMesh.KIND_CURTAIN)
		assert_gt(curtain.size(), 50, "a curtain")
		var worst := INF
		for i in curtain:
			var p := vertices[i]
			var bottom := uv2s[i].y
			var top := bottom + uv2s[i].x
			var ground := WaterGeometry.ground_at(doc, Vector2(p.x, p.z))
			var floor_y := minf(top, ground + WaterFallMesh.FALL_CLEARANCE_M)
			worst = minf(worst, p.y - floor_y)
			assert_true(p.y <= top + EPSILON, "never above the upper level (%s)" % p)
		assert_true(
			worst >= -EPSILON,
			"every vertex the clearance in front of the rock or at the level (worst %.3f)" % worst
		)
		assert_eq(int(built.count), falls.size())


func test_bottom_row_ends_three_centimeters_under_the_pool() -> void:
	var doc := _ramp_doc()
	var falls := WaterFalls.falls(doc)
	assert_eq(falls.size(), 2, "two hillside falls")
	var arrays: Array = _falls_of(doc).arrays
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var uv2s: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var lowest := {}
	var deepest_v := {}
	for i in _of_kind(arrays, WaterFallMesh.KIND_CURTAIN):
		var bottom := snappedf(uv2s[i].y, 1e-4)
		lowest[bottom] = minf(float(lowest.get(bottom, INF)), vertices[i].y)
		deepest_v[bottom] = maxf(float(deepest_v.get(bottom, 0.0)), uvs[i].y)
	assert_eq(lowest.keys().size(), 2, "one curtain per fall")
	for bottom: float in lowest:
		var end := bottom - WaterFallMesh.END_BELOW_M
		assert_almost_eq(float(lowest[bottom]), end, EPSILON, "the lowest row at the end")
		var fall := _fall_at(falls, bottom)
		var drop := float(fall.top) - float(fall.bottom)
		assert_almost_eq(float(deepest_v[bottom]), drop + WaterFallMesh.END_BELOW_M, EPSILON)
		# The last row reaches the pool, but for the outermost pair of columns: the crest's
		# bed stays flat across a narrow channel (WaterCarve.FALL_CREST_TOE_SOFT_M), so
		# the curtain is the channel's width, and on a hillside ankle
		# stream its edge columns land on the plunge pool's bank, held over it, never under the end.
		var held := 0
		for i in _of_kind(arrays, WaterFallMesh.KIND_CURTAIN):
			if absf(uv2s[i].y - bottom) < 1e-4 and absf(uvs[i].y - float(deepest_v[bottom])) < 1e-5:
				assert_true(vertices[i].y >= end - EPSILON, "a last-row vertex never under the end")
				if absf(vertices[i].y - end) > EPSILON:
					held += 1
		assert_lte(held, 2, "only the edge columns rest on the bank")


func test_curtain_covers_the_wetted_crest() -> void:
	var doc := _tier_doc()
	var falls := WaterFalls.falls(doc)
	assert_eq(falls.size(), 1)
	var fall: Dictionary = falls[0]
	var lip: Vector2 = fall.lip
	var dir: Vector2 = fall.dir
	var across := dir.orthogonal()
	var top: float = fall.top
	var hw: float = fall.half_width
	# The wet extent along the lip line from the real ground, each side.
	var wet := Vector2.ZERO
	for side in 2:
		var sign_value := -1.0 if side == 0 else 1.0
		var w := 0.0
		while w < hw + 1.0 and WaterGeometry.ground_at(doc, lip + across * (w * sign_value)) < top:
			wet[side] = w
			w += 0.01
	assert_gt(wet.x, 0.5, "the crest is wet on the left (%.2f m)" % wet.x)
	assert_gt(wet.y, 0.5, "and on the right (%.2f m)" % wet.y)
	var widths := WaterFallMesh.crest_widths(doc, lip, dir, hw, top)
	assert_almost_eq(widths.x, wet.x, WaterFallMesh.WIDTH_SCAN_M, "the left width")
	assert_almost_eq(widths.y, wet.y, WaterFallMesh.WIDTH_SCAN_M, "the right width")
	var arrays: Array = _falls_of(doc).arrays
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var left := INF
	var right := -INF
	var edge_fade := INF
	var middle_fade := 0.0
	for i in _of_kind(arrays, WaterFallMesh.KIND_CURTAIN):
		if uvs[i].y > 1e-6:
			continue
		var p := vertices[i]
		var w := (Vector2(p.x, p.z) - lip).dot(across)
		left = minf(left, w)
		right = maxf(right, w)
		assert_almost_eq(p.y, top, EPSILON, "the lip row rides the upper level")
		assert_almost_eq((Vector2(p.x, p.z) - lip).dot(dir), 0.0, EPSILON, "on the lip line")
		edge_fade = minf(edge_fade, colors[i].r)
		middle_fade = maxf(middle_fade, colors[i].r)
	assert_almost_eq(-left, wet.x, WaterFallMesh.WIDTH_SCAN_M + 1e-3, "covers the left")
	assert_almost_eq(right, wet.y, WaterFallMesh.WIDTH_SCAN_M + 1e-3, "covers the right")
	assert_true(right - left <= 2.0 * hw + 1e-3, "never wider than the channel")
	assert_lt(edge_fade, 0.01, "the side edges fade out")
	assert_gt(middle_fade, 0.99, "the middle is full")
	assert_true(
		WaterFallMesh.column_offsets(widths).size() >= ceili((widths.x + widths.y) / 0.2),
		"a column every 0.2 m"
	)


## COLOR.a carries the fall's wetted crest width (over WIDTH_ENCODE_M) on every
## curtain vertex, so the shader can scale its aeration and bite by it; the ring and the mist
## keep alpha 1.
func test_curtain_alpha_encodes_the_crest_width() -> void:
	assert_almost_eq(WaterFallMesh.width_code(2.0), 0.25, 1e-6, "2 m is a quarter of 8")
	assert_almost_eq(WaterFallMesh.width_code(12.0), 1.0, 1e-6, "clamped at WIDTH_ENCODE_M")
	assert_almost_eq(WaterFallMesh.width_code(0.0), 0.0, 1e-6)
	var doc := _ramp_doc()
	var falls := WaterFalls.falls(doc)
	assert_eq(falls.size(), 2, "two hillside falls")
	var arrays: Array = _falls_of(doc).arrays
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var uv2s: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var checked := 0
	for i in _of_kind(arrays, WaterFallMesh.KIND_CURTAIN):
		var fall := _fall_at(falls, uv2s[i].y)
		assert_false(fall.is_empty())
		var lip: Vector2 = fall.lip
		var dir: Vector2 = fall.dir
		var hw: float = fall.half_width
		var top: float = fall.top
		var widths := WaterFallMesh.crest_widths(doc, lip, dir, hw, top)
		var width := widths.x + widths.y
		assert_gt(width, 0.1, "a wetted crest")
		assert_true(width < WaterFallMesh.WIDTH_ENCODE_M, "an ankle fall is under the cap")
		# Vertex colors are 8-bit once uploaded; the arrays themselves are exact.
		assert_almost_eq(
			colors[i].a * WaterFallMesh.WIDTH_ENCODE_M,
			width,
			1e-4,
			"COLOR.a decodes to the crest width on curtain vertex %d" % i
		)
		checked += 1
	assert_gt(checked, 50)
	for i in _of_kind(arrays, WaterFallMesh.KIND_RING):
		assert_almost_eq(colors[i].a, 1.0, 1e-6, "ring alpha 1")
	for i in _of_kind(arrays, WaterFallMesh.KIND_MIST):
		assert_almost_eq(colors[i].a, 1.0, 1e-6, "mist alpha 1")


func test_curtain_never_runs_out_along_a_shaved_bank() -> void:
	# Another river's ordinary bank cut (BANK_SLOPE over BANK_REACH_M) can shave the
	# ground beside a fall's channel to a hair under the upper level; the curtain still stops
	# at the channel's waterline instead of lying along that bank as a white sheet.
	var doc := _tier_doc()
	var fall: Dictionary = WaterFalls.falls(doc)[0]
	var lip: Vector2 = fall.lip
	var dir: Vector2 = fall.dir
	var across := dir.orthogonal()
	var hw: float = fall.half_width
	var top: float = fall.top
	var heights := doc.heights.duplicate()
	var shaved := 0
	for z in doc.samples_z():
		for x in doc.samples_x():
			var p := doc.sample_to_world(Vector2(x, z))
			var w := -(p - lip).dot(across)
			var along := absf((p - lip).dot(dir))
			if w > hw and w < hw + WaterGeometry.RIVER_BANK_M + 0.5 and along < 1.0:
				var i := doc.sample_index(x, z)
				if heights[i] >= top:
					heights[i] = top - 0.01
					shaved += 1
	assert_gt(shaved, 0, "the left bank is shaved")
	doc.heights = heights
	var widths := WaterFallMesh.crest_widths(doc, lip, dir, hw, top)
	assert_true(widths.x <= hw + 1e-6, "the left width stops at the waterline (%.2f)" % widths.x)
	assert_true(widths.y <= hw + 1e-6, "the right width too (%.2f)" % widths.y)
	var arrays: Array = _falls_of(doc).arrays
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in _of_kind(arrays, WaterFallMesh.KIND_CURTAIN):
		var p := vertices[i]
		var w := absf((Vector2(p.x, p.z) - lip).dot(across))
		assert_true(w <= hw + 1e-3, "no curtain vertex past the waterline (%.2f)" % w)


func test_unreached_rows_stop_just_past_the_carved_foot() -> void:
	# Where the ground past the face never descends to the pool level (the lower course
	# bends away from the lip's direction right after the fall), the rows the trace never
	# reaches sit at most END_PAST_FOOT_M past the carved foot, not along the bank to the end
	# of the plunge pool.
	var doc := _tier_doc()
	var fall: Dictionary = WaterFalls.falls(doc)[0]
	var lip: Vector2 = fall.lip
	var dir: Vector2 = fall.dir
	var lower: WaterBody = doc.water_bodies[fall.lower_index]
	var foot := WaterCarve.fall_foot(float(fall.top) - float(fall.bottom), lower.depth_m())
	var heights := doc.heights.duplicate()
	for z in doc.samples_z():
		for x in doc.samples_x():
			var p := doc.sample_to_world(Vector2(x, z))
			var along := (p - lip).dot(dir)
			if (
				along > foot * 0.5
				and along < foot + 6.0
				and absf((p - lip).dot(dir.orthogonal())) < 4.0
			):
				var i := doc.sample_index(x, z)
				heights[i] = maxf(heights[i], float(fall.bottom) + 0.3)
	doc.heights = heights
	assert_eq(WaterFalls.falls(doc).size(), 1, "still a fall")
	var arrays: Array = _falls_of(doc).arrays
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var furthest := 0.0
	for i in _of_kind(arrays, WaterFallMesh.KIND_CURTAIN):
		var p := vertices[i]
		furthest = maxf(furthest, (Vector2(p.x, p.z) - lip).dot(dir))
	assert_true(
		furthest <= foot + WaterFallMesh.END_PAST_FOOT_M + 1e-3,
		"the curtain stops at the foot (%.2f of %.2f m)" % [furthest, foot]
	)


func test_normals_face_outward_and_triangles_wind_clockwise_from_the_front() -> void:
	var doc := _ramp_doc()
	var falls := WaterFalls.falls(doc)
	var arrays: Array = _falls_of(doc).arrays
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uv2s: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for i in _of_kind(arrays, WaterFallMesh.KIND_CURTAIN):
		var fall := _fall_at(falls, uv2s[i].y)
		assert_false(fall.is_empty())
		assert_gt(normals[i].dot(_dir3(fall)), 0.0, "normal %d faces downstream" % i)
		assert_almost_eq(normals[i].length(), 1.0, 1e-4)
	var curtain_triangles := 0
	for t in range(0, indices.size(), 3):
		var a := indices[t]
		var b := indices[t + 1]
		var c := indices[t + 2]
		if colors[a].g > 0.25:
			continue
		var front := (vertices[c] - vertices[a]).cross(vertices[b] - vertices[a])
		if front.length_squared() < 1e-10:
			continue
		curtain_triangles += 1
		var fall := _fall_at(falls, uv2s[a].y)
		assert_gt(front.dot(_dir3(fall)), 0.0, "triangle %d is clockwise from downstream" % t)
	assert_gt(curtain_triangles, 50)
	for i in _of_kind(arrays, WaterFallMesh.KIND_RING):
		assert_eq(normals[i], Vector3.UP)


func test_output_is_deterministic() -> void:
	var doc := _ramp_doc()
	var first := _falls_of(doc)
	var second := _falls_of(doc)
	var a: Array = first.arrays
	var b: Array = second.arrays
	assert_true((a[Mesh.ARRAY_VERTEX] as PackedVector3Array) == b[Mesh.ARRAY_VERTEX])
	assert_true((a[Mesh.ARRAY_NORMAL] as PackedVector3Array) == b[Mesh.ARRAY_NORMAL])
	assert_true((a[Mesh.ARRAY_TEX_UV] as PackedVector2Array) == b[Mesh.ARRAY_TEX_UV])
	assert_true((a[Mesh.ARRAY_TEX_UV2] as PackedVector2Array) == b[Mesh.ARRAY_TEX_UV2])
	assert_true((a[Mesh.ARRAY_COLOR] as PackedColorArray) == b[Mesh.ARRAY_COLOR])
	assert_true((a[Mesh.ARRAY_INDEX] as PackedInt32Array) == b[Mesh.ARRAY_INDEX])
	assert_eq(first.aabb, second.aabb)
	# And through the merged builder, which snapshots the document for its worker.
	var built := WaterMeshBuilder.build(WaterMeshBuilder.snapshot(doc))
	assert_true((built.falls[Mesh.ARRAY_VERTEX] as PackedVector3Array) == a[Mesh.ARRAY_VERTEX])


func test_rows_and_columns() -> void:
	var rows := WaterFallMesh.row_falls(1.5)
	assert_eq(rows[0], 0.0)
	assert_almost_eq(rows[1], WaterFallMesh.ROLL_ROW_FALL_M, 1e-6, "finer rows over the roll")
	assert_almost_eq(rows[-2], 1.5, 1e-6, "the pool level is a row")
	assert_almost_eq(rows[-1], 1.5 + WaterFallMesh.END_BELOW_M, 1e-6, "the end is the last")
	for k in rows.size() - 1:
		assert_gt(rows[k + 1] - rows[k], 0.01, "rows ascend")
		assert_true(rows[k + 1] - rows[k] <= WaterFallMesh.ROW_FALL_M + 1e-6, "every 0.12 m")
	var merged := WaterFallMesh.row_falls(1.2 + 0.005)
	assert_almost_eq(merged[-2], 1.205, 1e-6, "a row a hair past the pool merges into it")
	var columns := WaterFallMesh.column_offsets(Vector2(0.5, 0.7))
	assert_almost_eq(columns[0], -0.5, 1e-6)
	assert_almost_eq(columns[-1], 0.7, 1e-6)
	for i in columns.size() - 1:
		assert_true(columns[i + 1] - columns[i] <= WaterFallMesh.COLUMN_M + 1e-6)


## The crest widths read at the lip line are the channel's as the core carves it up to the lip,
## within 0.15 m of the widths a meter upstream, so the pool above runs into the curtain with no
## notch. The core keeps the channel's own section to the lip (its banks eased at the waterline),
## which holds water over 76 to 78 percent of each half-width at half-widths 0.55 to 2 m.
func test_the_wetted_width_at_the_lip_is_the_channels() -> void:
	for half in [0.55, 1.0, 1.5, 2.0]:
		var doc := _doc()
		Fixtures.tier_fall(doc, half)
		var fall: Dictionary = WaterFalls.falls(doc)[0]
		var lip: Vector2 = fall.lip
		var dir: Vector2 = fall.dir
		var hw: float = fall.half_width
		var at_lip := WaterFallMesh.crest_widths(doc, lip, dir, hw, fall.top)
		var up := WaterFallMesh.crest_widths(doc, lip - dir * 1.0, dir, hw, fall.top)
		var label := "half-width %.2f: lip %s, a meter up %s" % [hw, at_lip, up]
		assert_gt(at_lip.x, 0.7 * hw, "the left width is the channel's (%s)" % label)
		assert_gt(at_lip.y, 0.7 * hw, "the right width is the channel's (%s)" % label)
		assert_lt(up.x - at_lip.x, 0.15, "no pinch on the left (%s)" % label)
		assert_lt(up.y - at_lip.y, 0.15, "no pinch on the right (%s)" % label)


# --- the ring and the mist -------------------------------------------------------------------


func test_foam_ring_sits_on_the_pool() -> void:
	var doc := _tier_doc()
	var fall: Dictionary = WaterFalls.falls(doc)[0]
	var bottom: float = fall.bottom
	var lip: Vector2 = fall.lip
	var dir: Vector2 = fall.dir
	var arrays: Array = _falls_of(doc).arrays
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uv2s: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var ring := _of_kind(arrays, WaterFallMesh.KIND_RING)
	assert_eq(ring.size(), WaterFallMesh.RING_SEGMENTS + 1, "a center and the rim")
	var center := Vector2.ZERO
	var farthest := 0.0
	for i in ring:
		assert_almost_eq(vertices[i].y, bottom + WaterFallMesh.RING_LIFT_M, 1e-5, "on the pool")
		if colors[i].r > 0.99:
			center = Vector2(vertices[i].x, vertices[i].z)
	for i in ring:
		farthest = maxf(farthest, Vector2(vertices[i].x, vertices[i].z).distance_to(center))
		assert_almost_eq(uv2s[i].y, bottom, 1e-5)
	var widths := WaterFallMesh.crest_widths(doc, lip, dir, fall.half_width, fall.top)
	var radius := WaterFallMesh.RING_WIDTH_FACTOR * (widths.x + widths.y) * 0.5
	assert_almost_eq(farthest, radius, 1e-3, "RING_WIDTH_FACTOR x the fall's width across")
	assert_lt(radius, fall.half_width * 1.2, "inside the widened plunge pool")
	assert_almost_eq(uv2s[ring[0]].x, radius, 1e-5, "UV2.x carries the radius")
	var along := (center - lip).dot(dir)
	assert_gt(along, 0.5, "downstream of the lip")
	assert_lt(along, WaterCarve.fall_foot(fall.top - bottom, 0.9) + radius, "at the plunge")
	assert_almost_eq((center - lip).dot(dir.orthogonal()), 0.0, 1e-3, "on the course")


@warning_ignore("integer_division")
func test_mist_is_three_to_five_packed_billboards_inside_the_grown_bounds() -> void:
	for doc in [_tier_doc(), _ramp_doc()]:
		var falls := WaterFalls.falls(doc)
		var built := _built(doc, falls)
		var arrays: Array = built.arrays
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var uv2s: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		var mist := _of_kind(arrays, WaterFallMesh.KIND_MIST)
		assert_eq(mist.size() % 4, 0, "quads")
		var puffs := mist.size() / 4
		assert_between(
			puffs, WaterFallMesh.MIST_MIN * falls.size(), WaterFallMesh.MIST_MAX * falls.size()
		)
		var largest := 0.0
		var bounds := AABB(vertices[0], Vector3.ZERO)
		for v in vertices:
			bounds = bounds.expand(v)
		for q in puffs:
			var first := mist[q * 4]
			var center := vertices[first]
			var half := absf(uv2s[first].x)
			# Each puff is 0.75..1 of mist_half_size() (its own variation), so the floor is 0.75
			# of the minimum.
			assert_between(
				half, WaterFallMesh.MIST_HALF_MIN_M * 0.75 - 1e-6, WaterFallMesh.MIST_HALF_MAX_M
			)
			largest = maxf(largest, half)
			var seed_value := colors[first].b
			for k in 4:
				var i := mist[q * 4 + k]
				assert_eq(vertices[i], center, "packed at the center")
				assert_almost_eq(absf(uv2s[i].x), half, 1e-5, "a square offset")
				assert_almost_eq(absf(uv2s[i].y), half, 1e-5)
				assert_true(uvs[i].x == 0.0 or uvs[i].x == 1.0, "corner UVs")
				assert_almost_eq(colors[i].b, seed_value, 1e-6, "one seed per puff")
			# Inside the fall's channel, over the pool and under the lip.
			var nearest: Dictionary = {}
			var nearest_d := INF
			for fall in falls:
				var d := Vector2(center.x, center.z).distance_to(fall.lip)
				if d < nearest_d:
					nearest_d = d
					nearest = fall
			var lip: Vector2 = nearest.lip
			var dir: Vector2 = nearest.dir
			var offset := Vector2(center.x, center.z) - lip
			assert_gt(offset.dot(dir), 0.0, "set back from the pool toward the lip, past it")
			assert_lt(
				absf(offset.dot(dir.orthogonal())), float(nearest.half_width), "in the channel"
			)
			assert_gt(center.y, float(nearest.bottom), "over the pool")
			assert_true(center.y <= float(nearest.top) + half, "no higher than the lip")
			if center.y + half <= float(nearest.top):
				# A low puff: never over the mist height cap (the clouds hug the pool).
				assert_true(
					(
						center.y - half * 0.5
						<= float(nearest.bottom) + WaterFallMesh.MIST_RISE_MAX_M + 1e-3
					),
					(
						"a low puff under the height cap (%.2f over the pool)"
						% (center.y - nearest.bottom)
					)
				)
		var margin := WaterFallMesh.mist_bounds_margin(largest)
		assert_gt(margin, largest, "grown for the shader's rise and growth too")
		var grown: AABB = built.aabb
		assert_almost_eq(grown.position, bounds.position - Vector3.ONE * margin, Vector3.ONE * 1e-4)
		assert_almost_eq(grown.end, bounds.end + Vector3.ONE * margin, Vector3.ONE * 1e-4)


## The spray rises from the pool and the lowest third of the face, never higher than
## MIST_RISE_MAX_M over the pool (the clouds hug the pool), and a fall at least
## MIST_HIGH_MIN_DROP_M high gets exactly one puff near the lip whose top clears the brink.
func test_mist_stands_at_the_pool_with_one_high_puff_at_the_lip() -> void:
	var doc := _tier_doc()
	var fall: Dictionary = WaterFalls.falls(doc)[0]
	var lip: Vector2 = fall.lip
	var dir: Vector2 = fall.dir
	var top: float = fall.top
	var bottom: float = fall.bottom
	var drop := top - bottom
	assert_gt(drop, WaterFallMesh.MIST_HIGH_MIN_DROP_M, "a tier fall is high enough")
	var arrays: Array = _falls_of(doc).arrays
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uv2s: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var mist := _of_kind(arrays, WaterFallMesh.KIND_MIST)
	var foot := WaterCarve.fall_foot(drop, 0.9)
	var high := 0
	var low := 0
	for q in mist.size() / 4:
		var first := mist[q * 4]
		var center := vertices[first]
		var half := absf(uv2s[first].x)
		var along := (Vector2(center.x, center.z) - lip).dot(dir)
		# The high puff is the one set back near the lip (a wider crest makes bigger puffs, big
		# enough for a low one's top to pass the brink on a 1.5 m drop, so the height alone
		# cannot tell them apart).
		if along < foot * 0.3:
			high += 1
			assert_gt(center.y + half, top, "the high puff's top clears the brink")
			assert_almost_eq(
				(Vector2(center.x, center.z) - lip).dot(dir.orthogonal()), 0.0, 1e-3, "centered"
			)
		else:
			low += 1
			assert_true(
				center.y - half * 0.5 <= bottom + drop * WaterFallMesh.MIST_LOW_SHARE + 1e-3,
				(
					"a low puff rises from the lowest third of the face (%.2f over the pool)"
					% (center.y - bottom)
				)
			)
			assert_true(
				center.y - half * 0.5 <= bottom + WaterFallMesh.MIST_RISE_MAX_M + 1e-3,
				"and never over the mist height cap (%.2f over the pool)" % (center.y - bottom)
			)
			assert_gt(along, foot * 0.25, "past the face's middle")
	assert_eq(high, 1, "exactly one high puff")
	assert_gt(low, 1, "the rest at the pool")


func test_mist_puffs_are_never_wider_than_the_fall() -> void:
	# On a narrow ankle stream the drop term alone would make puffs wider than the stream, gray
	# discs on the grass beside the notch; the half-size is capped by the wetted width.
	assert_almost_eq(
		WaterFallMesh.mist_half_size(3.5, 1.1), 0.55, 1e-6, "a 3.5 m ankle fall: half the width"
	)
	assert_almost_eq(
		WaterFallMesh.mist_half_size(3.0, 3.0),
		WaterFallMesh.MIST_HALF_BASE_M + WaterFallMesh.MIST_HALF_PER_WIDTH * 1.5 + 0.24,
		1e-6,
		"a waist fall is under its cap and unchanged"
	)
	assert_almost_eq(
		WaterFallMesh.mist_half_size(4.0, 0.3),
		WaterFallMesh.MIST_HALF_MIN_M,
		1e-6,
		"never under the minimum"
	)
	var doc := _ramp_doc()
	var falls := WaterFalls.falls(doc)
	var arrays: Array = _falls_of(doc).arrays
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uv2s: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var mist := _of_kind(arrays, WaterFallMesh.KIND_MIST)
	for q in mist.size() / 4:
		var first := mist[q * 4]
		var center := vertices[first]
		var half := absf(uv2s[first].x)
		var nearest_hw := INF
		for fall in falls:
			var d := Vector2(center.x, center.z).distance_to(fall.lip)
			if d < nearest_hw + 100.0 and d < 6.0:
				nearest_hw = minf(nearest_hw, float(fall.half_width))
		assert_true(half <= nearest_hw + 1e-3, "a puff no wider than its stream (%.2f)" % half)


func test_no_fall_builds_nothing() -> void:
	var doc := _doc()
	Fixtures.river(doc, Vector2(-10, 0), Vector2(10, 0), 1.5)
	assert_eq(WaterFalls.falls(doc).size(), 0)
	var built := WaterMeshBuilder.build(doc)
	assert_true((built.falls as Array).is_empty())
	assert_false((built.arrays as Array).is_empty(), "the flat river is still there")
	var empty := WaterFallMesh.from_frames([] as Array[Dictionary])
	assert_true((empty.arrays as Array).is_empty())
	assert_eq(int(empty.count), 0)


# --- dressing and flow over the footprint ---------------------------------------------------


func test_dressing_is_bed_and_wet_over_the_footprint() -> void:
	var doc := _tier_doc()
	var footprint := WaterFalls.footprint(doc)
	assert_gt(footprint.size(), 10)
	var field := WaterDressing.field_of(doc)
	assert_eq(field.size(), doc.sample_count() * WaterDressing.CHANNELS)
	var fall: Dictionary = WaterFalls.falls(doc)[0]
	var dry_face := 0
	for i in footprint:
		assert_eq(field[i * WaterDressing.CHANNELS], 255, "bed on face sample %d" % i)
		assert_eq(field[i * WaterDressing.CHANNELS + 3], 255, "wet line on face sample %d" % i)
		if doc.heights[i] > float(fall.bottom):
			dry_face += 1
	assert_gt(dry_face, 5, "the footprint has samples above the pool (the face itself)")
	# Without the falls' footprint the face is dry rock between the two pools.
	var channel := PackedByteArray()
	channel.resize(doc.sample_count())
	for i: int in WaterMeshBuilder.cascades(doc):
		channel[i] = 1
	var without := WaterDressing.compute(doc, WaterGeometry.levels(doc), channel)
	var bare := 0
	for i in footprint:
		if doc.heights[i] > float(fall.bottom) and without[i * WaterDressing.CHANNELS] < 128:
			bare += 1
	assert_gt(bare, 0, "the footprint is what dresses the face")


## test_water_flow_baker.gd's mirror of water.gdshader's water_flow() for the authored mesh.
func _shader_flow(rg: PackedByteArray, size: Vector2i, extent: Vector2, xz: Vector2) -> Vector2:
	var uv := (xz + extent * 0.5) / extent
	var at := uv * Vector2(size) - Vector2(0.5, 0.5)
	var i0 := floori(at.x)
	var j0 := floori(at.y)
	var fx := at.x - i0
	var fy := at.y - j0
	var sampled := Vector2.ZERO
	for corner in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
		var i := clampi(i0 + corner.x, 0, size.x - 1)
		var j := clampi(j0 + corner.y, 0, size.y - 1)
		var weight := (fx if corner.x == 1 else 1.0 - fx) * (fy if corner.y == 1 else 1.0 - fy)
		var k := (j * size.x + i) * 2
		sampled += Vector2(rg[k], rg[k + 1]) / 255.0 * weight
	var f := sampled * 2.0 - Vector2.ONE
	var speed := f.length()
	if speed <= DEAD_ZONE or speed > MAX_VALID:
		return Vector2.ZERO
	return Vector2(f.x, -f.y).normalized() * speed


@warning_ignore("integer_division")
func test_flow_runs_through_the_lip_and_down_the_face() -> void:
	var doc := _tier_doc()
	var fall: Dictionary = WaterFalls.falls(doc)[0]
	var lip: Vector2 = fall.lip
	var dir: Vector2 = fall.dir
	var size := WaterFlowBaker.resolution_for(doc.extent_m())
	var rg := WaterFlowBaker.bake(doc, size)
	var foot := WaterCarve.fall_foot(fall.top - fall.bottom, 0.9)
	var weakest := INF
	var s := -1.0
	while s <= foot + 1.0:
		var flow := _shader_flow(rg, size, doc.extent_m(), lip + dir * s)
		weakest = minf(weakest, flow.length())
		assert_gt(flow.normalized().dot(dir), 0.9, "downstream at %.2f m" % s)
		s += 0.1
	assert_gt(weakest, 0.5, "continuous through the lip (weakest %.2f)" % weakest)
	# Wet over the whole footprint: no face sample within the channel is still.
	var still := 0
	var columns := doc.samples_x()
	for i in WaterFalls.footprint(doc):
		var p := doc.sample_to_world(Vector2(i % columns, i / columns))
		if absf((p - lip).dot(dir.orthogonal())) > float(fall.half_width) * 0.5:
			continue
		if _shader_flow(rg, size, doc.extent_m(), p).length() < 0.3:
			still += 1
	assert_eq(still, 0, "the flow bake is wet over the footprint")
