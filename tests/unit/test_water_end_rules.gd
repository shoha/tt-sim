extends GutTest

## The two rules a stored river obeys at its ends and along its length, pure and static:
##  - WaterPorts.end_decision(), the snap-or-flag table for a river end near other water, which
##    TerraWaterTools reads for every river the terrain core carves (its end hints);
##  - WaterConditioner.climbs(), the test the painted field runs on every stored stroke
##    (WaterFieldStroke.climb_events): the stretches whose levels stand over the lowest level
##    upstream of them by more than a band.
## The end table runs on a flat map with one pond dug by hand (water_fixtures.pond()), so it needs
## neither the native library nor any river planner.

const Fixtures := preload("res://tests/unit/water_fixtures.gd")
const POND_ID := 1
const GROUND_M := 6.0
## The pond: a disk around (0, -4) whose edge stands 1.5 m from the river end at (0, -9).
const POND_CENTER := Vector2(0, -4)
const POND_RADIUS_M := 3.5
const END_AT := Vector2(0, -9)


## A flat map at GROUND_M with the pond dug into it and no rivers.
func _pond_doc() -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 3)
	Fixtures.shape(doc, func(_p: Vector2) -> float: return GROUND_M)
	var mask := PackedByteArray()
	mask.resize(doc.sample_count())
	for z in doc.samples_z():
		for x in doc.samples_x():
			var p := doc.sample_to_world(Vector2(x, z))
			if p.distance_to(POND_CENTER) <= POND_RADIUS_M:
				mask[doc.sample_index(x, z)] = POND_ID
	doc.pond_mask = mask
	Fixtures.pond(doc, POND_ID, WaterBody.Depth.WAIST, false)
	return doc


func test_end_decision_table_beside_a_pond() -> void:
	var doc := _pond_doc()
	var pond := doc.water_body(POND_ID)
	assert_not_null(pond, "the pond is dug")
	if pond == null:
		return
	var none := PackedInt32Array()
	var high := pond.level_m + 3.9
	var fall := WaterPorts.end_decision(doc, END_AT, high, 1.6, false, none)
	assert_eq(fall.action, &"fall_into", "an end in reach of a lower pond becomes a fall into it")
	assert_eq(fall.other_body, POND_ID, "into the pond")
	assert_gt(fall.displacement, 0.0, "the end moved onto the pond")
	assert_true(WaterGeometry.is_wet_at(doc, fall.target), "to a point in its water")
	var riffle := WaterPorts.end_decision(doc, END_AT, pond.level_m + 0.5, 1.6, false, none)
	assert_eq(riffle.action, &"inflow", "a drop under a fall's height is an inflow")
	var far := WaterPorts.end_decision(doc, END_AT, high, 0.5, false, none)
	assert_eq(far.action, &"flag", "a narrow stream is farther than its snap distance: flagged")
	assert_eq(far.kind, &"end_near_water_below", "with a kind")
	assert_true((far.fixes as Array).has(&"carve_fall"), "and the fixes an author can take")
	assert_eq(far.target, END_AT, "a flagged end is not moved")
	var up := WaterPorts.end_decision(doc, END_AT, pond.level_m - 1.0, 1.6, false, none)
	assert_eq(up.action, &"flag", "a pond above the end cannot be drained into")
	assert_eq(up.kind, &"end_below_water", "kind")
	var head := WaterPorts.end_decision(doc, END_AT, high, 1.6, true, none)
	assert_eq(head.action, &"flag", "a head perched over a pond is never changed")
	assert_eq(head.kind, &"head_above_water", "kind")
	var equal := WaterPorts.end_decision(doc, END_AT, pond.level_m + 0.1, 1.6, false, none)
	assert_eq(equal.action, &"join", "levels within the dead band join")
	var spring := WaterPorts.end_decision(doc, END_AT, pond.level_m - 1.0, 1.6, true, none)
	assert_eq(spring.action, &"outlet", "a head at a pond that can feed it snaps as its outlet")
	var out := WaterPorts.end_decision(doc, Vector2(12, 12), 0.0, 1.6, false, none)
	assert_eq(out.action, &"none", "far from water, nothing")
	var inside := WaterPorts.end_decision(doc, POND_CENTER, high, 1.6, false, none)
	assert_eq(inside.action, &"none", "an end already inside other water has nothing to decide")
	var own := WaterPorts.end_decision(doc, END_AT, high, 1.6, false, PackedInt32Array([POND_ID]))
	assert_eq(own.action, &"none", "a stroke's own water is ignored")


func test_climbs_is_empty_for_water_that_only_descends() -> void:
	var down := PackedFloat64Array([9.0, 9.0, 8.5, 8.5, 6.0, 5.95, 5.0])
	assert_eq(WaterConditioner.climbs(down).size(), 0, "a descending stroke has no climb")
	assert_eq(WaterConditioner.climbs(PackedFloat64Array()).size(), 0, "nor has an empty one")
	var kink := PackedFloat64Array([5.0, 5.2, 4.0])
	assert_eq(WaterConditioner.climbs(kink).size(), 0, "a rise inside the dead band is no climb")
	assert_eq(WaterConditioner.climbs(kink, 0.1).size(), 1, "but is one over a tighter band")


func test_climbs_reports_each_stretch_over_its_low() -> void:
	# 0..1 descend to 4.0; 2..3 stand over it (a 1.5 m climb at 3); 4 drops back; 5 climbs again.
	var levels := PackedFloat64Array([5.0, 4.0, 5.0, 5.5, 3.0, 4.0, 2.0])
	var got := WaterConditioner.climbs(levels)
	assert_eq(got.size(), 2, "two climbing stretches")
	if got.size() != 2:
		return
	assert_eq(got[0].from, 2, "the first starts at the reach that rose")
	assert_eq(got[0].to, 3, "and ends at the last reach over the low")
	assert_eq(got[0].low, 1, "it rose from reach 1")
	assert_almost_eq(float(got[0].rise), 1.5, 1e-9, "the highest of the stretch over the low")
	assert_eq(got[1].from, 5, "the second is the lone reach 5")
	assert_eq(got[1].to, 5, "alone")
	assert_eq(got[1].low, 4, "over reach 4")
	assert_almost_eq(float(got[1].rise), 1.0, 1e-9, "a 1 m climb")


func test_climbs_measures_against_the_lowest_level_upstream() -> void:
	# A stretch that falls back under its start but stays over the earlier low is still a climb.
	var levels := PackedFloat64Array([3.0, 6.0, 4.0, 3.2])
	var got := WaterConditioner.climbs(levels)
	assert_eq(got.size(), 1, "one stretch")
	if got.is_empty():
		return
	assert_eq(got[0].from, 1, "from the first reach over 3.0")
	assert_eq(got[0].to, 2, "through 4.0, still over the low by more than the band")
	assert_almost_eq(float(got[0].rise), 3.0, 1e-9, "the crest's height over the low")
