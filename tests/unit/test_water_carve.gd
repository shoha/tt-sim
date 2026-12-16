extends GutTest

## The water shape rules the river profile and the dressing read (WaterCarve): the fall profile, its
## full crest and a small step's bar; the gorge share of a fall's side walls along a river profile
## (RiverProfile.at); the wet dressing field over a river; the paint shares under water
## (TerrainRules.compose_water); and the rock policy. The channel a river cuts is the terrain
## core's (test_river_profile.gd, test_water_fall_mesh.gd).

const Fixtures := preload("res://tests/unit/water_fixtures.gd")

var _doc: MapDocument = null


func before_each() -> void:
	_doc = MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)


# --- falls -----------------------------------------------------------------------------------


func test_fall_profile_is_the_tier_face_with_a_harder_lip() -> void:
	var drop := 1.524
	var run := WaterCarve.fall_run(drop)
	assert_eq(WaterCarve.fall_profile(0.0, drop), 0.0, "nothing lost at the lip")
	assert_eq(WaterCarve.fall_profile(-1.0, drop), 0.0, "nor above it")
	assert_almost_eq(WaterCarve.fall_profile(run, drop), drop, 1e-6, "the whole drop at the foot")
	assert_almost_eq(WaterCarve.fall_profile(run + 2.0, drop), drop, 1e-6, "and beyond it")
	assert_lt(run, HeightBrush.tier_span(drop), "a harder lip: the face stands nearer the lip")
	assert_lt(
		WaterCarve.fall_profile(HeightBrush.TIER_SOFTEN_M, drop),
		WaterCarve.FALL_LIP_M,
		"the brink holds up to where the sharp lip begins"
	)
	# Monotonic and smooth (no kink between neighboring 1 cm slopes), the face at the tier
	# angle after the tent.
	var last := 0.0
	var last_slope := 0.0
	var steepest := 0.0
	var step := 0.01
	for i in range(1, int(run / step) + 10):
		var x := i * step
		var d := WaterCarve.fall_profile(x, drop)
		assert_true(d >= last - 1e-9, "never rises again at %.2f m" % x)
		var slope := (d - last) / step
		assert_lt(absf(slope - last_slope), 0.2, "no kink at %.2f m" % x)
		steepest = maxf(steepest, slope)
		last = d
		last_slope = slope
	assert_between(rad_to_deg(atan(steepest)), 62.0, 70.0, "a steep face")
	# The step shape of a fall is the full crest whatever the depth; a small step keeps its bar.
	var full := WaterCarve.step_shape(0.0, -0.8, 2.0, true)
	assert_almost_eq(
		full.x, -WaterCarve.fall_crest_depth(2.0), 1e-6, "a fall's crest is the full one"
	)
	assert_almost_eq(full.x, -WaterCarve.FALL_CREST_DEPTH_M, 1e-6, "FALL_CREST_DEPTH_M under it")
	var small := WaterCarve.step_shape(0.0, -0.1, 2.0)
	assert_lt(small.x, -0.5, "a small step in deep water is a low bar")


func test_fall_walls_steepen_down_the_face_and_relax_past_the_pool() -> void:
	# The side-wall rule (the profile's gorge share): 0 along a flat reach, rising over the pool
	# tail to 1 at the lip, 1 down the face to the carved foot, back to 0 over the plunge length;
	# a riffle step never has it.
	var depth := WaterBody.depth_for(WaterBody.Depth.ANKLE)
	var drop := 3.0
	var fall := PackedByteArray([1])
	var riffle := PackedByteArray([0])
	var tail := WaterCarve.step_shape(drop, 0.0, depth, true).y
	var foot := WaterCarve.fall_foot(drop, depth)
	var length := WaterFalls.plunge_length(drop)
	var at := func(s: float, flags: PackedByteArray) -> float:
		var profile := RiverProfile.new()
		profile.bounds = PackedFloat32Array([10.0])
		profile.levels = PackedFloat32Array([drop, 0.0])
		profile.depth = depth
		profile.total = 20.0
		profile.flags = flags
		return profile.at(s).z
	assert_eq(at.call(10.0 - tail - 0.5, fall), 0.0, "the flat reach above the pool tail")
	assert_between(at.call(10.0 - tail * 0.5, fall), 0.3, 0.7, "rising over the pool tail")
	assert_almost_eq(at.call(10.0, fall), 1.0, 1e-6, "at the lip")
	assert_almost_eq(at.call(10.0 + foot * 0.5, fall), 1.0, 1e-6, "down the face")
	assert_almost_eq(at.call(10.0 + foot, fall), 1.0, 1e-6, "at the foot")
	assert_between(at.call(10.0 + foot + length * 0.5, fall), 0.3, 0.7, "fading over the pool")
	assert_eq(at.call(10.0 + foot + length + 0.1, fall), 0.0, "the pool's ordinary banks")
	assert_almost_eq(WaterCarve.fall_gorge(foot + length * 0.5, drop, depth), 0.5, 1e-6)
	for s in [2.0, 10.0 - tail * 0.5, 10.0, 11.0, 14.0]:
		assert_eq(at.call(s, riffle), 0.0, "a riffle at %.1f m" % s)


# --- dressing and paint ------------------------------------------------------------------------


func test_dressing_beds_the_water_and_fades_the_shore() -> void:
	assert_true(WaterDressing.refresh(_doc).is_empty(), "no water, no dressing")
	var level := _doc.heights[0] - 0.3
	Fixtures.dug_river(_doc, Vector2(-12, 0), Vector2(12, 0), 2.0, WaterBody.Depth.WAIST, level)
	var field := WaterDressing.refresh(_doc)
	assert_eq(field.size(), _doc.sample_count() * WaterDressing.CHANNELS)
	assert_eq(_doc.water_dressing, field)
	var at := func(p: Vector2) -> Vector3:
		return WaterDressing.sample(
			field, _doc.samples_x(), _doc.samples_z(), _doc.world_to_sample(p)
		)
	var middle: Vector3 = at.call(Vector2(0, 0))
	assert_almost_eq(middle.x, 1.0, 0.01, "bed under the water")
	assert_almost_eq(middle.z, WaterBody.depth_for(WaterBody.Depth.WAIST) + 0.0, 0.05, "depth")
	var bank: Vector3 = at.call(Vector2(0, 2.8))
	assert_lt(bank.x, 0.05, "no bed on the bank")
	assert_gt(bank.y, 0.5, "the wet shore just above the water")
	var field_side: Vector3 = at.call(Vector2(0, 6.0))
	assert_eq(field_side, Vector3.ZERO, "the biome ground farther out")
	var fading := [
		at.call(Vector2(0, 2.4)).y, at.call(Vector2(0, 3.4)).y, at.call(Vector2(0, 4.4)).y
	]
	assert_true(fading[0] >= fading[1] and fading[1] >= fading[2], "fading out: %s" % str(fading))


func test_compose_water_shares_and_paths_yield_to_the_bed() -> void:
	for yielding in [0.0, 0.4, 1.0]:
		for held in [0.0, 0.3]:
			if yielding + held > 1.0:
				continue
			for rule in [Vector2.ZERO, Vector2(0.5, 0.1)]:
				for water in [Vector2.ZERO, Vector2(0.6, 0.5), Vector2(1.0, 1.0)]:
					for depth in [0.0, 0.2, 1.0]:
						var s := TerrainRules.compose_water(yielding, held, rule, water, depth)
						var total: float = s[0] + s[1] + s[2] + s[4] + s[5] + yielding * s[3] + held
						assert_almost_eq(total, 1.0, 1e-5, "shares add up")
	var under := TerrainRules.compose_water(1.0, 0.0, Vector2.ZERO, Vector2(1.0, 0.0), 0.5)
	assert_almost_eq(under[3], 0.0, 1e-6, "a path under deeper water keeps nothing")
	assert_almost_eq(under[4], 1.0, 1e-6, "the bed shows")
	# At the waterline the path holds (a ford), fading to the bed with the depth.
	var edge := TerrainRules.compose_water(1.0, 0.0, Vector2.ZERO, Vector2(1.0, 0.0), 0.02)
	assert_almost_eq(edge[3], 1.0, 1e-6, "a path at the waterline stays a path")
	assert_almost_eq(edge[4], 0.0, 1e-6, "no bed over it yet")
	var mid := TerrainRules.compose_water(1.0, 0.0, Vector2.ZERO, Vector2(1.0, 0.0), 0.2)
	assert_almost_eq(mid[3], 0.5, 1e-6, "half way through the ford")
	assert_almost_eq(mid[3] + mid[4], 1.0, 1e-6, "path and bed share it")
	var rock := TerrainRules.compose_water(0.0, 1.0, Vector2.ZERO, Vector2(1.0, 0.0))
	assert_almost_eq(rock[4], 0.0, 1e-6, "painted rock holds under water")
	var dry := TerrainRules.compose_water(0.5, 0.0, Vector2(0.3, 0.1), Vector2.ZERO)
	var paint := TerrainRules.compose_paint(0.5, 0.0, Vector2(0.3, 0.1))
	assert_eq(Vector4(dry[0], dry[1], dry[2], dry[3]), paint, "no water: compose_paint")


# --- rocks -----------------------------------------------------------------------------------


func test_rock_policy_keeps_rocks_breaking_the_surface() -> void:
	var row := func(y: float, scale: float) -> PackedFloat32Array:
		return PackedFloat32Array([0, y, 0, 0, 0, 0, 1, scale, scale, scale])
	var level := 0.0
	assert_true(WaterCarve.keeps_rock(row.call(0.2, 1.0), 0.5, 0.3, level, 4.0), "on the bank")
	assert_true(WaterCarve.keeps_rock(row.call(-0.3, 1.0), 0.6, 0.3, level, 4.0), "edge foam")
	assert_false(WaterCarve.keeps_rock(row.call(-0.9, 1.0), 0.6, 0.3, level, 4.0), "submerged")
	assert_false(WaterCarve.keeps_rock(row.call(-0.3, 1.0), 1.5, 1.2, level, 4.0), "blocking")
	assert_true(WaterCarve.keeps_rock(row.call(-0.3, 1.0), 1.5, 1.2, level, 0.0), "a pond's")
	assert_true(WaterCarve.keeps_rock(row.call(-5.0, 1.0), 0.5, 0.3, WaterGeometry.DRY, 0.0))
