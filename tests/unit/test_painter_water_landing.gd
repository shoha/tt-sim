extends GutTest
## The held fall landing's options (card water-draw round 2, PainterWaterLanding; a probe for the
## owner's choice). Off by default: no follow lands on the main thread and held frames still stop
## rises (TODAY). Only a held follow whose derive holds more falls than the one before lands now.
## UNROLL's arrival (PainterWaterArrival.unroll) times only the landing's new water, the highest
## surface (the lip's) first and the lowest (the foot pool) UNROLL_S later, each rising from under
## its bed, so nothing of it draws at the landing.

const NOW := 50.0
## A strip of samples along +x: the lip's level at x 0, down a 2 m face to a flat pool.
const N := 12


func after_each() -> void:
	PainterWaterLanding.mode = PainterWaterLanding.TODAY


func _took(falls: int) -> Dictionary:
	var f := PackedFloat32Array()
	f.resize(falls * PainterWaterLanding.FALL_STRIDE)
	return {"snap": {"falls": f}}


func test_off_by_default_and_held_only() -> void:
	assert_eq(PainterWaterLanding.mode, PainterWaterLanding.TODAY)
	assert_false(PainterWaterLanding.decide(_took(1), true, 0)[0], "off: never now")
	assert_false(PainterWaterLanding.keeps_rises())
	PainterWaterLanding.mode = PainterWaterLanding.CONSISTENT
	assert_true(PainterWaterLanding.decide(_took(1), true, 0)[0], "a new fall, held")
	assert_false(PainterWaterLanding.decide(_took(1), false, 0)[0], "settled: never")
	assert_false(PainterWaterLanding.decide(_took(1), true, 1)[0], "no new fall")
	assert_eq(PainterWaterLanding.decide(_took(2), true, 1)[1], 2, "the count it saw")
	assert_false(PainterWaterLanding.keeps_rises(), "CONSISTENT stops rises as today")


func _strip() -> WaterField:
	var f := WaterField.new()
	f.size = Vector2i(N, 1)
	f.step = Vector2(0.25, 0.25)
	for arr: String in ["ground", "w", "ew", "depth", "flow_u"]:
		var a := PackedFloat32Array()
		a.resize(N)
		f.set(arr, a)
	for x in N:
		var level := 2.0 - clampf(float(x - 2) / 4.0, 0.0, 1.0) * 2.0
		f.ground[x] = level - 0.3
		f.ew[x] = level
		f.w[x] = level
		f.depth[x] = 0.3
		f.flow_u[x] = x * 0.25
	return f


func test_unroll_runs_down_the_drop_and_skips_old_water() -> void:
	var f := _strip()
	var old := PackedFloat32Array()
	old.resize(N)
	old.fill(-1.0)
	old[0] = 0.3  # The lip's sample stood before: not timed.
	var a := PainterWaterArrival.new()
	var timed := a.unroll(old, f, Rect2i(0, 0, N, 1), NOW)
	assert_eq(timed, N - 1)
	assert_eq(a.start_of(0), PainterWaterArrival.NONE_T, "old water shows at once")
	var prev := -INF
	for x in range(1, N):
		var t := a.start_of(x)
		assert_true(t >= prev - 1.0e-5, "x %d starts no earlier than the sample above it" % x)
		prev = t
		assert_false(
			PainterWaterArrival.drawn(f.depth[x], a.left(x, NOW)), "x %d not drawn at once" % x
		)
	assert_almost_eq(a.start_of(N - 1) - a.start_of(1), PainterWaterLanding.UNROLL_S, 1.0e-4)
	var done := NOW + PainterWaterLanding.UNROLL_S + PainterWaterArrival.RISE_S
	for x in N:
		assert_almost_eq(a.left(x, done), 0.0, 1.0e-6, "x %d at its level once over" % x)
	assert_true(a.end_t >= done - 1.0e-4)
