extends GutTest

## Save equals reload: a map with a terrain section edited through AuthoringEditor (a sculpted
## hill, a Paint stroke, a biome stroke whose plants generate, a fire laid over its edge, a placed
## prop), written to map.ttmap and loaded back through MapSourceLoader the way play loads it,
## matches the session on every MapFingerprint key. Generated rows are snapped to the saved
## precision (MapDocumentIO.snap_rows), so a regenerated cell and the same cell read back are
## bit-equal. Uses the built-in palette's temperate forest, like test_authoring_sculpt.gd.

const BIOME := "temperate_forest_summer_s1"
const FOLDER := "user://_authparity_save_reload/"
const PATH := FOLDER + "map.ttmap"
## How long the biome stroke's regeneration may take before the test gives up, in wall time.
## Not a frame count: the frames regeneration takes (WorkerThreadPool jobs) grow with a slower,
## narrower machine, so a frame cap fails a slow CI runner (the measurements are at
## test_live_map_edits.gd's SETTLE_S).
const REGEN_S := 45.0


var _rigs: Array[TerraRig] = []


func after_each() -> void:
	TerraRig.free_all(_rigs)


func after_all() -> void:
	if FileAccess.file_exists(PATH):
		DirAccess.remove_absolute(PATH)
	DirAccess.remove_absolute(FOLDER.trim_suffix("/"))


## A stroke from `from` to `to` held for `seconds` at 30 frames a second, then released.
func _held(
	editor: AuthoringEditor, from: Vector3, to: Vector3, radius: float, seconds: float
) -> void:
	var frames := int(ceilf(seconds * 30.0))
	for k in frames:
		var at := from.lerp(to, float(k + 1) / float(frames))
		editor.stroke_dab(from.lerp(to, float(k) / float(frames)), at, radius, 1.0 / 30.0)
		editor.flush()
	assert_true(editor.end_stroke(), "the stroke changed the map")


func test_a_saved_map_reloads_as_the_session_showed_it() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	var rig := await TerraRig.over(self, doc)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), _rigs), "the load settles")
	var root := rig.root
	var editor := rig.editor
	assert_true(editor.begin_height_stroke(HeightBrush.RAISE))
	_held(editor, Vector3(-4, 0, 3), Vector3(-3, 0, 3), 4.0, 4.0)
	assert_true(await TerraRig.settle(get_tree(), _rigs), "the raise lands")
	assert_true(editor.begin_surface_stroke("cobblestone", false))
	_held(editor, Vector3(3, 0, -4), Vector3(7, 0, -3), 2.0, 1.0)
	assert_true(await TerraRig.settle(get_tree(), _rigs), "the paint lands")
	assert_true(editor.begin_stroke(MaskBrush.PAINT, BIOME))
	editor.stroke_dab(Vector3(-6, 0, 0), Vector3(2, 0, 4), 5.0, 1.0)
	editor.flush()
	editor.end_stroke()
	# A fire laid across the forest's edge: the fire, the burnt forest under it, the ash.
	assert_true(editor.begin_fire_stroke(1.0, false))
	editor.stroke_dab(Vector3(-2, 0, 2), Vector3(6, 0, 2), 3.0, 2.0)
	editor.flush()
	assert_true(editor.end_stroke())
	assert_true(await TerraRig.settle(get_tree(), _rigs), "the fire's ash lands")
	assert_gt(editor.fire_field.flame_count(), 0, "the session draws the fire")
	var begin := Time.get_ticks_msec()
	var frames := 0
	while editor.scatter.is_regenerating() and Time.get_ticks_msec() - begin < REGEN_S * 1000.0:
		await get_tree().process_frame
		frames += 1
	var took := "%d frames, %d ms" % [frames, Time.get_ticks_msec() - begin]
	var regenerated := not editor.scatter.is_regenerating()
	assert_true(regenerated, "the biome's plants generated within %.0f s (%s)" % [REGEN_S, took])
	if not regenerated:
		return
	var rule := editor.species_rule(BIOME, "boulder")
	assert_false(editor.place_prop(rule, Vector3(-4, 0, 3), Vector3.UP).is_empty())
	editor.commit_prop_edit()
	doc.scatter = editor.scatter.rows_by_asset()
	doc.props = editor.props.rows_by_asset()
	assert_false(doc.scatter.is_empty(), "plants to compare")
	DirAccess.make_dir_recursive_absolute(FOLDER)
	assert_eq(MapDocumentIO.write(doc, PATH), OK)
	var session := MapFingerprint.of(root, doc)

	var loader := MapSourceLoader.new(get_tree())
	var loaded := await loader.load_async("", PATH)
	assert_not_null(loaded, "the saved map loads")
	if loaded == null:
		return
	add_child_autofree(loaded)
	var reloaded := MapFingerprint.of(loaded, loader.document)
	assert_eq(MapFingerprint.diff(session, reloaded), [] as Array[String], "every key matches")
	assert_eq(session.scatter_hash, reloaded.scatter_hash)
	assert_ne(session.fire, "", "the fire is in the fingerprint")
	var field := loaded.get_node_or_null(FireField.NODE_NAME) as FireField
	assert_not_null(field, "the reloaded map draws its fire")
	if field != null:
		assert_eq(field.flame_count(), editor.fire_field.flame_count(), "the same flames")
	# The burnt forest and the ash push the forest's ground accents out of the eight ground
	# layers; AuthoredTerrain warns and draws them as their neighbors (test_ground_layers.gd).
	for e in get_errors():
		if "did not fit the layers" in str(e.code) + str(e.rationale):
			e.handled = true
