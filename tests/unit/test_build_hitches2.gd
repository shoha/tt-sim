extends GutTest

## Build hitches (docs/history/performance_log.md "Build hitches, round 2"): the structure warm-up
## runs once
## per map, and the editor's held ground (hold_ground, release_ground) makes one update for a run of
## mask diffs, leaving the bytes the separate updates would.


func test_warmup_runs_once_per_map_and_fills_the_material_cache() -> void:
	StructureRecipes.ensure_served()
	var map := Node3D.new()
	add_child_autofree(map)
	var structures := AuthoredStructures.of_map(map)
	var styles := PackedStringArray(["temperate_forest_summer_s1"])
	var root := PaletteLibrary.DEFAULT_ROOT
	var first := StructureWarmup.warm(structures, styles, root)
	assert_not_null(first, "the first open starts it")
	assert_eq(StructureWarmup.warm(structures, styles, root), first, "one at a time")
	# A unit or two a frame (hitches3); a busy test runner must not hold it back.
	first.idle_frame_ms = INF
	for frame in StructureWarmup.unit_count() * 2 + 8:
		if not is_instance_valid(first):
			break
		await get_tree().process_frame
	assert_false(is_instance_valid(first), "it frees itself when done")
	assert_null(StructureWarmup.warm(structures, styles, root), "never again on this map")
	assert_eq(structures.get_node_or_null(StructureWarmup.NODE_NAME), null)
	var key := "masonry:%s:%s" % [StructureLook.WALL, styles[0]]
	assert_true(structures._materials.has(key), "an install takes the warmed material")
	var made: Material = structures._materials[key]
	var again := structures.shared_material("masonry", StructureLook.WALL, styles[0])
	assert_eq(again, made, "the same object")


func test_held_ground_updates_once_and_leaves_the_same_bytes() -> void:
	var map := Node3D.new()
	add_child_autofree(map)
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	map.add_child(AuthoredTerrain.create(doc))
	var editor := AuthoringEditor.create(doc, map, AuthoringHistory.new())
	var other := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	var diffs: Array[Dictionary] = []
	for at in [Vector2(-6, 0), Vector2(5, 2), Vector2(0, -4)]:
		var stroke := MaskStroke.begin(other, MaskBrush.PAINT, "temperate_forest_summer_s1")
		stroke.dab(at, at + Vector2(3, 1), 2.0, 2.0)
		diffs.append(stroke.finish())
	var updates := editor.ground_updates
	editor.hold_ground()
	editor.hold_ground()
	for diff in diffs:
		editor.apply_mask_diff(diff, true)
	assert_eq(editor.release_ground(), Rect2i(), "an inner release waits for the outer")
	assert_eq(editor.ground_updates, updates, "nothing updated while held")
	var rect := editor.release_ground()
	assert_eq(editor.ground_updates, updates + 1, "one update for three diffs")
	for diff in diffs:
		assert_true(rect.encloses(diff.rect), "the update covers every diff")
	assert_eq(doc.biome_slots, other.biome_slots, "the bytes as painted")
	assert_eq(doc.biome_ids, other.biome_ids)
	assert_eq(editor.release_ground(), Rect2i(), "a release with nothing held updates nothing")
	assert_eq(editor.ground_updates, updates + 1)
