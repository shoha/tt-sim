extends GutTest
## A held stroke's shown water (card fall-handover-ground round 8; docs/systems/terraform.md "Live
## water"): TerraWaterField's held levels (the head pool held, other falls eased), the riffle white
## read from the eased level, the white's grow-in, and the press pool's growth (TerraWaterLive).


func test_a_held_level_holds_the_head_and_eases_other_falls() -> void:
	assert_eq(TerraWaterField.held_level(1.5, 1.35, true, true, 0.12), 1.5, "a rise shows at once")
	assert_eq(TerraWaterField.held_level(0.7, 1.35, true, true, 0.12), 1.35, "the head pool holds")
	assert_almost_eq(
		TerraWaterField.held_level(0.35, 1.35, true, false, 0.12), 1.23, 1e-5, "a fall eases"
	)
	assert_eq(TerraWaterField.held_level(0.2, 1.35, false, true, 0.12), 0.2, "dry water shows")


func test_a_fall_drains_over_half_a_second_not_one_frame() -> void:
	var shown := 1.35
	var frames := 0
	while shown - 0.35 > 0.05 * 1.0 and frames < 200:
		shown = TerraWaterField.held_level(0.35, shown, true, false, TerraWaterField.HELD_EASE)
		frames += 1
	assert_between(frames, 20, 30, "95 % of a 1 m fall in 20 to 30 frames (0.4 to 0.6 s)")


func test_held_levels_extend_the_stub_over_the_head_pool() -> void:
	var lev := PackedFloat32Array([1.35, 1.2, 1.0, 0.8, 0.6, 0.4, 0.2])
	var out := TerraWaterField.held_levels(lev, PackedFloat32Array([1.35, 1.35]), 4, 0.12)
	for t in 4:
		assert_almost_eq(out[t], 1.35, 1e-5, "head entry %d held at the pool's level" % t)
	assert_almost_eq(out[4], 0.6, 1e-5, "past the head and the last table, the derive's level")
	assert_eq(out.size(), lev.size())
	assert_almost_eq(lev[1], 1.2, 1e-5, "the derive's table is not written")


func test_a_held_pool_stays_blue_where_the_switch_drew_a_chute() -> void:
	var ts := WaterFieldStroke.TABLE_STEP
	var n := int(ceil(2.0 / ts)) + 1
	var arc := PackedFloat32Array()
	var line := PackedFloat32Array()
	for k in n:
		arc.append(minf(k * ts, 2.0))
		line.append(lerpf(1.35, -0.1, minf(k * ts, 2.0) / 2.0))
	var river := {"arc": arc, "total": 2.0, "depth": 0.5, "hw": 1.0}
	var steps: Array[Vector4] = []
	var raw := TerraWaterField.table(river, line, steps)
	var held := TerraWaterField.table(river, line, steps, PackedFloat32Array([1.35, 1.35]))
	assert_gt(raw["energy"][1], 0.5, "the chute from the pool is riffle white")
	assert_lt(held["energy"][1], 0.01, "held, the head pool is flat and blue")
	assert_almost_eq(held["level"][1], 1.35, 1e-5)


func test_white_grows_in_over_eight_frames() -> void:
	var was := PackedFloat32Array([0.0, 0.0, 0.5, 0.9])
	var now := PackedFloat32Array([0.9, 0.05, 0.9, 0.1])
	var out := TerraWaterField.grown(was, now, Rect2i(0, 0, 4, 1), 4, TerraWaterField.WHITE_GROW)
	assert_almost_eq(out[0], TerraWaterField.WHITE_GROW, 1e-6, "a new white rises a step")
	assert_almost_eq(out[1], 0.05, 1e-6, "a small rise shows")
	assert_almost_eq(out[3], 0.1, 1e-6, "white that goes shows at once")
	assert_gte(ceili(1.0 / TerraWaterField.WHITE_GROW), 8, "full white takes 8 or more frames")


func test_the_press_pool_grows_in_over_eight_frames() -> void:
	assert_almost_eq(TerraWaterLive.pool_share(0.0), TerraWaterLive.POOL_GROW_MIN, 1e-6)
	assert_lt(TerraWaterLive.pool_share(8.0 / 50.0), 1.0, "not whole by the eighth frame")
	assert_almost_eq(TerraWaterLive.pool_share(TerraWaterLive.POOL_GROW_S), 1.0, 1e-6)
	var last := 0.0
	for k in 20:
		var s := TerraWaterLive.pool_share(k / 50.0)
		assert_true(s >= last, "monotone")
		last = s


# Round 9: the held rules and the coherent ease ship on; the main thread's wait for the held follow
# (15 ms a held frame, measured) ships off. An A/B run that leaves a switch flipped fails here.
func test_the_held_switches_ship_with_the_wait_off() -> void:
	assert_true(TerraWaterField.held_rules, "the held level rules on")
	assert_true(PainterWaterField.held_coherent, "the coherent held follow on")
	assert_false(PainterWaterField.held_wait, "no main-thread wait for the held follow")


# Spike fall-driver: the render jobs' screen driver moves the pointer as a hand does.
func test_the_screen_driver_never_moves_back_up_the_screen() -> void:
	var driver: Script = load("res://tools/render_jobs/driver.gd")
	var last := -INF
	var shown := []
	for x: float in [0.0, 10.0, 20.0, 15.0, 12.0, 25.0, 24.0, 30.0]:
		var along: float = driver.hand_along(Vector2(x, 5.0), Vector2.ZERO, Vector2(1, 0), last)
		if not is_nan(along):
			last = along
			shown.append(along)
	assert_eq(shown, [0.0, 10.0, 20.0, 25.0, 30.0], "held where the path goes back")
	# A projected world line that runs down the screen and back up it where it climbs a bank the
	# camera cannot see: every pointer the driver shows lies on along the stroke from the last.
	var dir := Vector2(0.6, 0.8)
	var prev := -INF
	var held := 0
	for i in 40:
		var screen := Vector2(i * 6.0, i * 8.0 - 120.0 * sin(i * 0.4))
		var along: float = driver.hand_along(screen, Vector2(100, 50), dir, prev)
		if is_nan(along):
			held += 1
			continue
		assert_gte(along, prev, "the pointer never moves back along the stroke")
		prev = along
	assert_gt(held, 0, "the climbs back up the screen are held")
	assert_gt(prev, 100.0, "and the pointer still runs on down the screen")
