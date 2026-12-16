extends GutTest

## The river profile: one profile per stroke (RiverProfile) with the falls as entries of their
## own, over rivers the terrain core makes (water_fixtures.river()). A stroke without falls has no
## sill; a fall is an entry with its lip, foot and plunge pool in order, its sill running through
## the lip and down the face; the level never rises and the width never steps; stations flag water
## whose ground was dug away. Every case needs the native library.

const GRASS := "grass"
const Fixtures := preload("res://tests/unit/water_fixtures.gd")


## A 150 ft map at the default 0.25 m spacing (tier 1.524 m).
func _doc() -> MapDocument:
	return MapDocument.create_flat(Vector2i(30, 30), GRASS, "test", 5)


func _profile(doc: MapDocument, bodies: Array[WaterBody]) -> RiverProfile:
	return RiverProfile.for_doc(doc, bodies)


func test_a_stroke_without_falls_has_no_sill_and_no_fall_entries() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := _doc()
	var bodies := Fixtures.river(doc, Vector2(-10, 0), Vector2(10, 0), 1.0)
	var profile := _profile(doc, bodies)
	assert_true(profile.falls.is_empty(), "no fall entries on flat ground")
	var s := 0.0
	while s <= profile.total:
		assert_eq(profile.at(s).w, 0.0, "no sill at %.2f" % s)
		assert_eq(profile.at(s).z, 0.0, "no gorge at %.2f" % s)
		s += 0.5


func test_a_fall_is_an_entry_lip_foot_plunge_in_order() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := _doc()
	var bodies := Fixtures.tier_fall(doc, 0.55, WaterBody.Depth.ANKLE)
	var profile := _profile(doc, bodies)
	assert_eq(profile.falls.size(), 1, "one fall over the tier")
	if profile.falls.is_empty():
		return
	var fall: Dictionary = profile.falls[0]
	assert_almost_eq(float(fall.lip), profile.bounds[int(fall.step)], 1e-6, "the lip is the step")
	assert_lt(float(fall.lip), float(fall.foot), "the foot below the lip")
	assert_lt(float(fall.foot), float(fall.plunge), "the plunge pool past the foot")
	assert_gt(float(fall.drop), WaterFalls.FALL_MIN_DROP_M, "a fall's drop")
	assert_eq(profile.fall_at(float(fall.lip) + 0.1), fall, "the face belongs to the fall")
	assert_true(profile.fall_at(float(fall.lip) - 0.1).is_empty(), "above the lip is not the face")


func test_the_level_never_rises_and_the_width_never_steps() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := _doc()
	var bodies := Fixtures.tier_fall(doc, 1.0)
	var profile := _profile(doc, bodies)
	var stations := profile.stations(doc, 0.25)
	var level: PackedFloat32Array = stations.level
	var widths: PackedFloat32Array = stations.half_width
	var arcs: PackedFloat32Array = stations.arc
	assert_gt(level.size(), 40, "stations every 0.25 m")
	# The rounded heads at the tapered ends (WaterCarve.head_width) open from nothing.
	var head := maxf(WaterCarve.pool_tail(profile.depth), 1.0 * WaterCarve.HEAD_PER_WIDTH)
	for n in range(1, level.size()):
		assert_true(level[n] <= level[n - 1] + 1e-5, "level monotone at station %d" % n)
		if arcs[n - 1] < head or arcs[n] > profile.total - head:
			continue
		var step := absf(widths[n] - widths[n - 1])
		assert_true(step <= 0.15 * maxf(widths[n], 0.3), "no width step at station %d" % n)


func test_the_sill_runs_through_the_lip_and_down_the_face() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := _doc()
	var bodies := Fixtures.tier_fall(doc, 0.55, WaterBody.Depth.ANKLE)
	var profile := _profile(doc, bodies)
	if profile.falls.is_empty():
		fail_test("no fall")
		return
	var fall: Dictionary = profile.falls[0]
	var lip := float(fall.lip)
	var tail := WaterCarve.step_shape(float(fall.upper), float(fall.lower), profile.depth, true).y
	assert_eq(profile.at(lip - tail - 0.5).w, 0.0, "the flat reach above the pool tail")
	assert_almost_eq(profile.at(lip).w, 1.0, 1e-6, "the sill at the lip")
	# The row past the lip must not take the lower reach's rounded section (a pinch).
	assert_almost_eq(profile.at(lip + 0.1).w, 1.0, 1e-6, "the sill just past the lip")
	assert_almost_eq(profile.at(lip + 0.25).w, 1.0, 1e-6, "the sill a sample past the lip")
	assert_eq(profile.at(float(fall.foot) + 0.2).w, 0.0, "no sill in the plunge pool")
	var line := profile.at(lip + 0.1)
	assert_almost_eq(
		line.x - line.y, WaterCarve.fall_crest_depth(profile.depth), 1e-4, "a crest's water"
	)


func test_stations_flag_water_whose_ground_was_dug_away() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := _doc()
	Fixtures.shape(doc, func(_p: Vector2) -> float: return 2.0)
	# Drawn off both map edges, so the channel has no rounded heads: the stations read the core's
	# channel along its whole length.
	var bodies := Fixtures.river(doc, Vector2(-30, 0), Vector2(30, 0), 1.0)
	var profile := _profile(doc, bodies)
	var clean: PackedByteArray = profile.stations(doc, 0.5).undermined
	assert_eq(clean.count(1), 0, "a fresh channel holds everywhere")
	# Dig the south bank away from x 0 to 4 (a sculpt brush or a later dig).
	var heights := doc.heights.duplicate()
	for z in doc.samples_z():
		for x in doc.samples_x():
			var p := doc.sample_to_world(Vector2(x, z))
			if p.x > 0.0 and p.x < 4.0 and p.y > 1.0:
				heights[doc.sample_index(x, z)] = 0.0
	doc.heights = heights
	var dug := profile.stations(doc, 0.5)
	var flags: PackedByteArray = dug.undermined
	var centers: PackedVector2Array = dug.center
	for n in flags.size():
		var inside := centers[n].x > 0.5 and centers[n].x < 3.5
		var outside := centers[n].x < -1.0 or centers[n].x > 5.0
		if inside:
			assert_eq(flags[n], 1, "undermined at x %.1f" % centers[n].x)
		elif outside:
			assert_eq(flags[n], 0, "held at x %.1f" % centers[n].x)
