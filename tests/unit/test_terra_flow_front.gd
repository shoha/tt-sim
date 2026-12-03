extends GutTest
## The held flow front (card fall-handover-ground round 7; TerraFlowFront) and the held carve's
## ratchet (GroundGrid.ratchet_min): pure logic, no derive.


func test_front_advances_monotone_and_capped() -> void:
	var front := 0.0
	var seen := PackedFloat32Array()
	# A line that grows faster than the front, then stops: the front never steps back, never passes
	# the line, and reaches it.
	for i in 40:
		var length := minf(1.0 + 0.5 * i, 12.0)
		var next := TerraFlowFront.advance(front, length, 4.0, 0.02)
		assert_true(next >= front - 1e-6 or next == length, "forward only (frame %d)" % i)
		assert_true(next <= length + 1e-6, "never past the line (frame %d)" % i)
		assert_true(next - front <= 4.0 * 0.02 + 1e-5, "capped speed (frame %d)" % i)
		front = next
		seen.append(front)
	for i in 200:
		front = TerraFlowFront.advance(front, 12.0, 4.0, 0.02)
	assert_almost_eq(front, 12.0, 1e-4, "the front reaches the pen")
	assert_almost_eq(seen[0], 0.08, 1e-5, "one frame from the press")


func test_front_with_a_lag_follows_a_fast_hand_a_bounded_gap_behind() -> void:
	# Round 11: a hand at 6 m/s (faster than the 4 m/s floor) for 4 s at 60 fps. Without the lag the
	# front falls 8 m behind; with 0.2 s it trails by about 6 * 0.2 m and never jumps a reach.
	var dt := 1.0 / 60.0
	var slow := 0.0
	var fast := 0.0
	var most_step := 0.0
	for i in 240:
		var length := 6.0 * dt * (i + 1)
		slow = TerraFlowFront.advance(slow, length, 4.0, dt)
		var next := TerraFlowFront.advance(fast, length, 4.0, dt, 0.2)
		assert_true(next >= fast - 1e-6 and next <= length + 1e-6, "forward, capped (frame %d)" % i)
		most_step = maxf(most_step, next - fast)
		fast = next
	var length_end := 6.0 * dt * 240
	assert_almost_eq(length_end - slow, 8.0, 0.05, "the floor alone trails by 2 m a second")
	assert_true(length_end - fast < 1.35, "the lag trails by about 1.2 m: %.2f" % (length_end - fast))
	assert_true(most_step < 0.15, "no frame moves a reach: %.3f m" % most_step)
	# A 10 m jump of the pen closes over many frames, not one.
	var front := TerraFlowFront.advance(2.0, 12.0, 4.0, dt, 0.2)
	assert_true(front < 3.0, "a jump closes in steps: %.2f" % front)
	assert_almost_eq(TerraFlowFront.advance(2.0, 12.0, 4.0, dt, 0.0), 2.0 + 4.0 * dt, 1e-5, "lag 0")


func test_a_held_pond_grows_its_capsules_radii() -> void:
	# Round 11: TerraWaterLive.grown_dabs scales only the radius of each capsule (ax, az, bx, bz, r).
	var dabs := PackedFloat32Array([1, 2, 3, 4, 2.0, 5, 6, 7, 8, 1.5])
	var out := TerraWaterLive.grown_dabs(dabs, 0.5)
	assert_eq(out, PackedFloat32Array([1, 2, 3, 4, 1.0, 5, 6, 7, 8, 0.75]), "radii halved")
	assert_eq(dabs[4], 2.0, "the input untouched")
	assert_almost_eq(TerraWaterLive.pool_share(0.0), TerraWaterLive.POOL_GROW_MIN, 1e-6, "from min")
	assert_almost_eq(TerraWaterLive.pool_share(TerraWaterLive.POOL_GROW_S), 1.0, 1e-6, "to whole")


func test_front_follows_a_shortened_line_and_off_is_the_line() -> void:
	assert_almost_eq(TerraFlowFront.advance(9.0, 5.0, 4.0, 0.02), 5.0, 1e-6, "takes the line back")
	assert_almost_eq(TerraFlowFront.advance(0.0, 7.0, 0.0, 0.02), 7.0, 1e-6, "speed 0: the line")
	assert_almost_eq(TerraFlowFront.advance(-1.0, 7.0, 4.0, 0.0), 0.0, 1e-6, "dt 0: no move")


func test_cut_is_the_head_of_the_line() -> void:
	var line := PackedVector2Array([Vector2(0, 0), Vector2(4, 0), Vector2(4, 3)])
	assert_eq(TerraFlowFront.cut(line, 0.0), PackedVector2Array([Vector2(0, 0)]), "at the press")
	var half := TerraFlowFront.cut(line, 2.0)
	assert_eq(half.size(), 2)
	assert_almost_eq(half[1].x, 2.0, 1e-5, "interpolated on the first segment")
	var bend := TerraFlowFront.cut(line, 5.5)
	assert_eq(bend.size(), 3)
	assert_almost_eq(bend[2].y, 1.5, 1e-5, "past the bend")
	assert_eq(TerraFlowFront.cut(line, 99.0), line, "the whole line past its end")
	assert_almost_eq(StrokePath.line_length(TerraFlowFront.cut(line, 3.0)), 3.0, 1e-5)


func test_held_carve_ratchet_keeps_the_deepest() -> void:
	var shown := PackedFloat32Array([1.0, -1.7, 0.5, 2.0])
	var fresh := PackedFloat32Array([1.0, -0.55, -0.2, 2.5])
	var low := GroundGrid.ratchet_min(shown, fresh)
	assert_eq(low, PackedFloat32Array([1.0, -1.7, -0.2, 2.0]), "the deepest carve seen stays")
	var again := GroundGrid.ratchet_min(low, PackedFloat32Array([1.0, -1.04, 0.0, 2.0]))
	assert_eq(again, low, "a carve flip never lifts the shown ground")
	assert_eq(GroundGrid.ratchet_min(PackedFloat32Array([0.0]), fresh), fresh, "sizes differ: fresh")
	# Its cost on one tile's layer (GroundGrid.APRON squared), printed for the held frame's budget.
	var a := PackedFloat32Array()
	a.resize(GroundGrid.APRON * GroundGrid.APRON)
	var b := a.duplicate()
	for i in a.size():
		a[i] = sin(i * 0.1)
		b[i] = cos(i * 0.1)
	var best := 1 << 30
	for k in 7:
		var t0 := Time.get_ticks_usec()
		GroundGrid.ratchet_min(a, b)
		best = mini(best, Time.get_ticks_usec() - t0)
	gut.p("ratchet_min, one tile layer: best of 7 %d us" % best)
