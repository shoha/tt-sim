extends GutTest

## PropRows (utils/prop_rows.gd): hand-placed prop rows for the Place brush.


func _row_transform(row: PackedFloat32Array) -> Transform3D:
	return ScatterRows.row_transform(row, 0)


func test_upright_row_stands_on_y_at_the_point() -> void:
	var row := PropRows.make_row(
		Vector3(1, 0.2, -3), Vector3(0.3, 0.9, 0).normalized(), false, 0.7, 1.1
	)
	assert_eq(row.size(), MapDocument.ROW_STRIDE)
	var xform := _row_transform(row)
	# Rows are on the saved grid (MapDocumentIO.ROW_STEP), so values hold to about a step.
	var step := MapDocumentIO.ROW_STEP
	assert_almost_eq(xform.origin, Vector3(1, 0.2, -3), Vector3.ONE * step)
	assert_almost_eq(PropRows.row_up(row), Vector3.UP, Vector3.ONE * 1e-5, "upright ignores slope")
	assert_almost_eq(xform.basis.get_scale(), Vector3.ONE * 1.1, Vector3.ONE * step)
	assert_almost_eq(PropRows.row_yaw(row), 0.7, 3e-3)


func test_normal_aligned_row_follows_the_ground() -> void:
	var normal := Vector3(0.3, 0.9, 0.1).normalized()
	var row := PropRows.make_row(Vector3.ZERO, normal, true, -1.2, 1.0)
	assert_almost_eq(PropRows.row_up(row), normal, Vector3.ONE * 2e-3)
	assert_almost_eq(PropRows.row_yaw(row), -1.2, 3e-3)


func test_with_yaw_turns_about_the_row_up_axis_only() -> void:
	var normal := Vector3(-0.2, 0.95, 0.2).normalized()
	var row := PropRows.make_row(Vector3(2, 0, 2), normal, true, 0.1, 0.9)
	var turned := PropRows.with_yaw(row, 2.5)
	assert_almost_eq(PropRows.row_up(turned), normal, Vector3.ONE * 2e-3, "tilt kept")
	assert_almost_eq(PropRows.row_yaw(turned), 2.5, 3e-3)
	assert_eq(turned[0], row[0])
	assert_eq(turned[7], row[7], "scale kept")


func test_scale_steps_multiply_evenly_from_half_to_double() -> void:
	var notches := PropRows.NOTCHES_PER_DOUBLING
	assert_almost_eq(PropRows.stepped_scale(1.0, notches), 2.0, 1e-6, "one doubling up")
	assert_almost_eq(PropRows.stepped_scale(1.0, -notches), 0.5, 1e-6, "one halving down")
	assert_almost_eq(PropRows.stepped_scale(1.0, 40.0), PropRows.SCALE_RANGE.y, 1e-6, "clamped")
	assert_almost_eq(PropRows.stepped_scale(1.0, -40.0), PropRows.SCALE_RANGE.x, 1e-6, "clamped")
	var up := PropRows.stepped_scale(1.0, 1.0)
	var down := PropRows.stepped_scale(1.0, -1.0)
	assert_almost_eq(up * down, 1.0, 1e-5, "a notch is the same ratio both ways")
	assert_almost_eq(PropRows.stepped_scale(up, 1.0) / up, up, 1e-5, "even steps")
	assert_almost_eq(PropRows.stepped_scale(up, -1.0), 1.0, 1e-6, "back to 1 exactly")
	assert_almost_eq(PropRows.stepped_scale(1.03, 0.0), 1.0, 1e-6, "snaps to its nearest rung")


func test_pick_finds_the_nearest_prop_whose_footprint_holds_the_point() -> void:
	var rows := PackedFloat32Array()
	rows.append_array(PropRows.make_row(Vector3(0, 0, 0), Vector3.UP, false, 0.0, 1.0))
	rows.append_array(PropRows.make_row(Vector3(3, 0, 0), Vector3.UP, false, 0.0, 2.0))
	var radius_of := func(_asset: String) -> float: return 1.0
	var hit := PropRows.pick({"a": rows}, Vector2(0.4, 0.2), radius_of)
	assert_eq(hit.get("index"), 0)
	var scaled := PropRows.pick({"a": rows}, Vector2(4.8, 0), radius_of)
	assert_eq(scaled.get("index"), 1, "the footprint scales with the prop")
	assert_true(PropRows.pick({"a": rows}, Vector2(0, 1.5), radius_of).is_empty())


func test_a_small_prop_is_picked_within_the_minimum_radius() -> void:
	var rows := PropRows.make_row(Vector3.ZERO, Vector3.UP, false, 0.0, 0.8)
	var pebble := func(_asset: String) -> float: return 0.1
	assert_almost_eq(PropRows.pick_extent(0.1, 0.8), PropRows.PICK_MIN_M, 1e-6)
	assert_almost_eq(PropRows.pick_extent(1.0, 1.5), 1.5, 1e-6, "large props keep their own")
	var near := PropRows.pick({"a": rows}, Vector2(PropRows.PICK_MIN_M - 0.02, 0), pebble)
	assert_eq(near.get("index"), 0, "a click beside a pebble takes it")
	assert_true(
		PropRows.pick({"a": rows}, Vector2(PropRows.PICK_MIN_M + 0.02, 0), pebble).is_empty()
	)


## The palette's own sizes (dimensions_m reads as a Vector3): rocks and shrubs by their
## footprint, trees by their trunk, never the old 0.5 m fallback for everything.
func test_pick_radius_reads_the_palette_sizes() -> void:
	var root := PaletteLibrary.DEFAULT_ROOT
	var seen := {"large": 0, "rock": 0}
	for biome in PaletteLibrary.biomes(root):
		for rule in PaletteLibrary.species(String(biome.get("id", "")), root):
			for asset_id: String in rule.get("assets", []):
				var size: Vector3 = PaletteLibrary.asset(asset_id, root).get("dimensions_m")
				var radius := PropRows.pick_radius(asset_id, root)
				if String(rule.get("size_class", "")) == "large":
					seen.large += 1
					assert_between(radius, 0.3, 0.6, "%s: picked by its trunk" % asset_id)
				elif RockKeep.is_rock(rule):
					seen.rock += 1
					var footprint := maxf(size.x, size.z) * RockKeep.FOOTPRINT_FRACTION
					assert_almost_eq(radius, footprint, 1e-5, "%s: its footprint" % asset_id)
	assert_gt(seen.large, 10, "the palette has trees")
	assert_gt(seen.rock, 10, "and rocks")


func test_replaced_and_removed_leave_other_rows_alone() -> void:
	var rows := PackedFloat32Array()
	for i in 3:
		rows.append_array(PropRows.make_row(Vector3(i, 0, 0), Vector3.UP, false, 0.0, 1.0))
	var fresh := PropRows.make_row(Vector3(9, 0, 9), Vector3.UP, false, 1.0, 1.0)
	var replaced := PropRows.replaced(rows, 1, fresh)
	assert_eq(PropRows.row_at(replaced, 1), fresh)
	assert_eq(PropRows.row_at(replaced, 0), PropRows.row_at(rows, 0))
	assert_eq(PropRows.row_at(rows, 1)[0], 1.0, "input untouched")
	var removed := PropRows.removed(rows, 1)
	assert_eq(removed.size(), 2 * MapDocument.ROW_STRIDE)
	assert_eq(PropRows.row_at(removed, 1), PropRows.row_at(rows, 2))
