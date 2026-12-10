extends GutTest
## TerraRiverMerge (card river-gesture): a stroke along a drawn river merges into it, a reversed
## one keeps the old flow, a tributary stays its own; and PainterWaterArrival.at_once, the history
## step's landing with no arrival.


func _river(points: Array, hw := 1.5) -> PackedFloat32Array:
	var data := PackedFloat32Array([2.0 * hw, 0.8, 1.0])
	for q: Vector2 in points:
		data.append_array([q.x, q.y])
	return data


func _line(from: Vector2, to: Vector2, n: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in n:
		out.append(from.lerp(to, float(i) / float(n - 1)))
	return out


func _terra_with(data: PackedFloat32Array) -> TerraDoc:
	var terra := TerraDoc.new()
	terra.add(TerraCore.RIVER_DRAWN, data)
	return terra


func test_a_stroke_along_the_river_merges_into_it() -> void:
	var old := _line(Vector2(0, -20), Vector2(0, 20), 21)
	var terra := _terra_with(_river(Array(old)))
	var id := int(terra.prims[0].id)
	var stroke := _line(Vector2(0.4, -6), Vector2(0.4, 6), 7)
	var m := TerraRiverMerge.merge_of(terra, stroke, 1.5, -1)
	assert_eq(int(m.get("id", -1)), id, "merges into the river it runs along")
	var line := TerraRiverMerge.points_of(m.data)
	assert_eq(line[0], Vector2(0, -20), "the old head is kept")
	assert_eq(line[line.size() - 1], Vector2(0, 20), "the old tail is kept")
	for k in range(1, line.size()):
		assert_gt(line[k].y, line[k - 1].y, "the merged line runs one way (no doubling back)")
	assert_true(line.has(Vector2(0.4, 0)), "the stroke is spliced in")


func test_a_reversed_stroke_keeps_the_old_flow() -> void:
	var old := _line(Vector2(0, -20), Vector2(0, 20), 21)
	var terra := _terra_with(_river(Array(old)))
	var stroke := _line(Vector2(0.3, 8), Vector2(0.3, -8), 9)
	var m := TerraRiverMerge.merge_of(terra, stroke, 1.5, -1)
	var line := TerraRiverMerge.points_of(m.data)
	assert_eq(line[0], Vector2(0, -20))
	for k in range(1, line.size()):
		assert_gt(line[k].y, line[k - 1].y, "turned round to the old flow")


func test_a_stroke_past_the_end_extends_the_river() -> void:
	var old := _line(Vector2(0, -20), Vector2(0, 0), 11)
	var terra := _terra_with(_river(Array(old)))
	var stroke := _line(Vector2(0, -6), Vector2(0, 2), 9)
	var m := TerraRiverMerge.merge_of(terra, stroke, 1.5, -1)
	var line := TerraRiverMerge.points_of(m.data)
	assert_eq(line[line.size() - 1], Vector2(0, 2), "extended past its old tail")


func test_a_tributary_stays_its_own_river() -> void:
	var old := _line(Vector2(0, -20), Vector2(0, 20), 21)
	var terra := _terra_with(_river(Array(old)))
	var stroke := _line(Vector2(-15, 0), Vector2(0, 0), 16)
	assert_eq(TerraRiverMerge.merge_of(terra, stroke, 1.5, -1), {}, "a join is not a redraw")


func test_the_stroke_itself_is_skipped() -> void:
	var old := _line(Vector2(0, -20), Vector2(0, 20), 21)
	var terra := _terra_with(_river(Array(old)))
	assert_eq(TerraRiverMerge.merge_of(terra, old, 1.5, int(terra.prims[0].id)), {})


func test_a_press_inside_a_river_finds_it() -> void:
	var terra := _terra_with(_river(Array(_line(Vector2(0, -20), Vector2(0, 20), 21))))
	var id := int(terra.prims[0].id)
	assert_eq(TerraRiverMerge.river_at(terra, Vector2(1.0, 3.0), 0.5), id, "inside the band")
	assert_eq(TerraRiverMerge.river_at(terra, Vector2(1.9, 3.0), 0.5), id, "within the reach")
	assert_eq(TerraRiverMerge.river_at(terra, Vector2(4.0, 3.0), 0.5), -1, "beside it")


func test_a_stroke_a_metre_off_still_merges() -> void:
	# A hand tracing a river meets the bed under the water: its line runs a metre or so off.
	var old := _river(Array(_line(Vector2(0, -20), Vector2(0, 20), 21)))
	var out := TerraRiverMerge.merge_into(old, _line(Vector2(2.2, -8), Vector2(2.2, 8), 9), 1.5)
	assert_false(out.is_empty(), "the two bands overlap: one river")
	assert_eq(out[0], 3.0, "the width kept")


func test_a_stroke_on_past_the_end_stays_merged() -> void:
	var old := _river(Array(_line(Vector2(0, -20), Vector2(0, 0), 11)))
	var out := TerraRiverMerge.merge_into(old, _line(Vector2(0, -3), Vector2(0, 15), 19), 1.5)
	assert_false(out.is_empty(), "carrying the river on is an extension, not a branch")
	var line := TerraRiverMerge.points_of(out)
	assert_eq(line[0], Vector2(0, -20))
	assert_eq(line[line.size() - 1], Vector2(0, 15))


func test_a_branch_out_of_the_river_leaves_it() -> void:
	var old := _river(Array(_line(Vector2(0, -20), Vector2(0, 20), 21)))
	var branch := _line(Vector2(0, 0), Vector2(-12, 2), 13)
	assert_true(TerraRiverMerge.merge_into(old, branch, 1.5).is_empty(), "a branch is its own")


func test_at_once_ends_every_rise_in_the_rect() -> void:
	var arr := PainterWaterArrival.new()
	var grid := Vector2i(8, 8)
	arr.at_once(grid, Rect2i())
	for i in 64:
		arr.data[2 * i] = 0.2
		arr.data[2 * i + 1] = 5.0
	arr.ghosts[9] = -1.0
	arr.ghosts[63] = -1.0
	assert_true(arr.at_once(grid, Rect2i(0, 0, 3, 3)))
	assert_eq(arr.start_of(0), PainterWaterArrival.NONE_T, "inside: at its level")
	assert_eq(arr.start_of(3 * 8 + 3), PainterWaterArrival.NONE_T, "the ring too")
	assert_eq(arr.start_of(7 * 8 + 7), 5.0, "outside: untouched")
	assert_false(arr.ghosts.has(9), "a ghost inside goes")
	assert_true(arr.ghosts.has(63), "a ghost outside stays")
