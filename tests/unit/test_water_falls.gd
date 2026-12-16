extends GutTest

## Waterfalls: the fall-or-riffle rule (WaterFalls): a step between two reaches of fall size is a
## drop by its levels, and a fall only where the ground under it is cliff-steep; and the uphill
## test a drawn stroke is turned round by (WaterFallPlan.is_uphill). The reaches are written by
## hand over ground built with the project's own tier profile, so the cases need no river planner
## and no native library; the falls of rivers the terrain core makes are test_water_fall_mesh's.

const GRASS := "grass"
const Fixtures := preload("res://tests/unit/water_fixtures.gd")
const FREEBOARD := WaterGeometry.FREEBOARD_M


## A 150 ft map at the default 0.25 m spacing (183 samples a side, tier 1.524 m).
func _doc() -> MapDocument:
	return MapDocument.create_flat(Vector2i(30, 30), GRASS, "test", 5)


## Two waist reaches of half-width 1 m along X or Z through `step` (the shared point): the upper
## from `from` at `upper`, the lower to `to` at `lower`.
func _two_reaches(
	from: Vector2, step: Vector2, to: Vector2, upper: float, lower: float
) -> Array[WaterBody]:
	var widths := PackedFloat32Array([1.0, 1.0])
	var waist := WaterBody.Depth.WAIST
	return [
		WaterBody.river(1, PackedVector2Array([from, step]), widths, waist, upper),
		WaterBody.river(2, PackedVector2Array([step, to]), widths, waist, lower),
	] as Array[WaterBody]


func test_a_step_is_a_fall_only_over_cliff_steep_ground() -> void:
	# Over a tier's face (cliff-steep) a fall-sized step between two reaches is a fall.
	var tiered := _doc()
	Fixtures.tier_band(tiered)
	var top := tiered.tier_height_m
	tiered.water_bodies = _two_reaches(
		Vector2(0, -12), Vector2(0, -0.5), Vector2(0, 12), top - FREEBOARD, -FREEBOARD
	)
	assert_eq(WaterFalls.drops(tiered.water_bodies).size(), 1, "a tier-sized step is a drop")
	assert_eq(WaterFalls.falls(tiered).size(), 1, "the tier face makes it a fall")
	# Over a 0.8 slope (39 degrees, under the cliff rule's 44) the same sized step is a drop by its
	# levels but keeps its draped riffle sheet.
	var ramp := _doc()
	Fixtures.shape(ramp, func(p: Vector2) -> float: return clampf(0.4 - 0.8 * p.x, 0.0, 0.8))
	ramp.water_bodies = _two_reaches(
		Vector2(-9, 0), Vector2(0, 0), Vector2(9, 0), 0.8 - FREEBOARD, -FREEBOARD
	)
	assert_eq(WaterFalls.drops(ramp.water_bodies).size(), 1, "an 0.8 m step by the levels")
	assert_eq(WaterFalls.falls(ramp).size(), 0, "but no cliff-steep ground: a riffle sheet")
	# A step under the fall drop is no drop wherever it stands.
	tiered.water_bodies = _two_reaches(
		Vector2(0, -12), Vector2(0, -0.5), Vector2(0, 12), 0.5, 0.0
	)
	assert_eq(WaterFalls.drops(tiered.water_bodies).size(), 0, "a 0.5 m step is a riffle")
	assert_eq(WaterFalls.falls(tiered).size(), 0)


func test_the_cliff_rule_and_the_uphill_test() -> void:
	assert_almost_eq(
		WaterFalls.FALL_FACE_SLOPE, tan(deg_to_rad(44.0)), 1e-6, "the cliff rule's start"
	)
	assert_true(WaterFallPlan.is_uphill(PackedFloat32Array([0.0, 0.5, 0.8])))
	assert_false(
		WaterFallPlan.is_uphill(PackedFloat32Array([0.0, 0.9, 0.7])), "a hump is not uphill"
	)
	assert_false(WaterFallPlan.is_uphill(PackedFloat32Array([0.8, 0.5, 0.0])), "downhill")
