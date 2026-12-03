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
