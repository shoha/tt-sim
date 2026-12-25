extends GutTest

## PERF-10 regression, parity & contract tests for:
## - Pure C++17 bit-exact TerraDerive compose (KIND_LEVEL flatten/tier, KIND_HILL, KIND_RIDGE) &
##   rules_rect_fast + run_rect constant-fill diff optimization
## - Single-pass TerraSession.attach(doc, painted_plan) parity with attach() + set_painted()
## - TerraDerive.doc_water_levels_wet() / TerraSession.water_levels_wet() exactness
## - MapSourceLoader.defer_water_mesh (skipping discarded Classic WaterMeshBuilder/Flow on Painted
##   TerraSession loads, speculative AuthoredLoadPrep overlap, and on-demand set_drawn(true))

const LANDFORM_PRIMS := preload("res://utils/terraform/landform_prims.gd")
const BIOME := "temperate_forest_summer_s1"
const SEED := 1234
const DIR := "user://test_perf_open_sheet_compose"
const MAX_WAIT_FRAMES := 600

var _roots: Array[Node] = []


func before_all() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)


func after_each() -> void:
	for node in _roots:
		if is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.free()
	_roots.clear()


func after_all() -> void:
	var d := DirAccess.open(DIR)
	if d != null:
		for f in d.get_files():
			d.remove(f)
	DirAccess.remove_absolute(DIR)


func _track(node: Node) -> Node:
	_roots.append(node)
	return node


func _wait_session(session: TerraSession) -> bool:
	for _i in MAX_WAIT_FRAMES:
		session.poll()
		if session.is_ready():
			return true
		await get_tree().process_frame
	return session.is_ready()


func test_compose_and_rules_determinism_across_thread_counts() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	for landform: String in ["valley", "terraces", "hilltop", "gorge"]:
		var doc := NewMap.create(
			200, BIOME, SEED, PaletteLibrary.DEFAULT_ROOT, landform, 200, LANDFORM_PRIMS
		)
		assert_not_null(doc, "%s: created" % landform)
		assert_not_null(doc.terra, "%s: has terrain section" % landform)
		var d_single := TerraCache.prepare(doc.terra, doc)
		d_single.set_threads(0)
		TerraCore.set_painted(d_single, doc)
		d_single.derive_full()
		var dig_single: Dictionary = d_single.digests()

		var d_multi := TerraCache.prepare(doc.terra, doc)
		d_multi.set_threads(8)
		TerraCore.set_painted(d_multi, doc)
		d_multi.derive_full()
		var dig_multi: Dictionary = d_multi.digests()

		assert_eq(
			dig_multi, dig_single, "%s: 0-thread and 8-thread digests must be bit-exact" % landform
		)


func test_compose_incremental_matches_full_derive_and_fresh_diff() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := NewMap.create(
		150, BIOME, SEED, PaletteLibrary.DEFAULT_ROOT, "valley", 150, LANDFORM_PRIMS
	)
	var d_inc := TerraCache.prepare(doc.terra, doc)
	TerraCore.set_painted(d_inc, doc)
	var r_full: Dictionary = d_inc.derive_full()
	assert_gt(int(r_full.get("changed_samples", 0)), 0, "initial derive_full reports changes")

	# Add a hill, ridge, flatten level run, and tier run incrementally, then compare to fresh full.
	var next_id := 100
	var hill := PackedFloat32Array([4.0, -3.0, 3.2, 11.0, 2.3])
	var ridge := PackedFloat32Array([-2.4, 8.0, 2.0, -14.0, -8.0, 0.0, 2.0, 12.0, 9.0])
	var level := PackedFloat32Array()
	for k in 28:
		var ax := -8.0 + float(k) * 0.6
		var az := -4.0 + float(k) * 0.4
		level.append_array([ax, az, ax + 0.6, az + 0.4, 7.5, -1.75 + float(k) * 0.02, 1.0, 0.0])
	for k in 8:
		var ax := 5.0 + float(k) * 0.7
		level.append_array([ax, 6.0, ax + 0.7, 6.3, 3.0, 2.5, 1.0, 1.0])

	doc.terra.add(1, hill)
	doc.terra.add(2, ridge)
	doc.terra.add(17, level)
	d_inc.set_prim(next_id, 1, hill)
	d_inc.set_prim(next_id + 1, 2, ridge)
	d_inc.set_prim(next_id + 2, 17, level)
	var r_inc: Dictionary = d_inc.derive()
	assert_gt(int(r_inc.get("changed_samples", 0)), 0, "incremental derive reports changes")

	var d_ref := TerraCache.prepare(doc.terra, doc)
	TerraCore.set_painted(d_ref, doc)
	d_ref.derive_full()
	assert_eq(
		d_inc.digests(), d_ref.digests(), "incremental compose+rules must equal fresh derive_full"
	)

	# Verify debug_set_sample clears fresh_init and marks exact sample.
	var d_flat := TerraCore.make_derive(MapDocument.create_flat(Vector2i(12, 12), "grass", "v", 1))
	d_flat.derive_full()
	d_flat.debug_set_sample("H2", 5, 6, 2.25, false)
	var r_dbg: Dictionary = d_flat.derive()
	var h2r: Rect2i = r_dbg.get("h2_rect", Rect2i())
	assert_true(h2r.has_point(Vector2i(5, 6)), "debug_set_sample dirty rect covers (5, 6)")


func test_terra_session_attach_with_painted_plan_matches_two_step() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := NewMap.create(
		100, BIOME, SEED, PaletteLibrary.DEFAULT_ROOT, "valley", 100, LANDFORM_PRIMS
	)
	# Strip one-shot prepared derive so attach() actually runs on the worker.
	if doc.terra.has_meta(TerraSession.PREPARED_DERIVE_META):
		doc.terra.remove_meta(TerraSession.PREPARED_DERIVE_META)

	var s_one := TerraSession.new()
	_track(s_one)
	add_child(s_one)
	var plan := TerraCore.painted_plan(doc)
	assert_true(s_one.attach(doc, plan), "single-pass attach started")
	assert_true(await _wait_session(s_one), "single-pass attach settled")
	assert_true(s_one.set_painted_async(), "set_painted_async adopts immediately")
	assert_true(s_one.is_ready(), "no second worker derive needed after single-pass attach")

	var s_two := TerraSession.new()
	_track(s_two)
	add_child(s_two)
	assert_true(s_two.attach(doc), "two-step attach started")
	assert_true(await _wait_session(s_two), "two-step attach settled")
	assert_true(s_two.set_painted(), "two-step set_painted")

	assert_eq(s_one.digests(), s_two.digests(), "single-pass digests equal two-step")
	var d1 := s_one.settled_derive()
	var d2 := s_two.settled_derive()
	for arr_name: String in ["SHD", "RF", "WD", "ZN", "ZC"]:
		assert_eq(
			d1.painted_bytes(arr_name, Rect2i()),
			d2.painted_bytes(arr_name, Rect2i()),
			"painted array %s matches bit-for-bit" % arr_name
		)


func test_doc_water_levels_wet_matches_derive_grid() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var c := TerraCorpus.build(Vector2i(24, 24))
	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass", "v", 7)
	doc.terra = c.terra
	var session := TerraSession.new()
	_track(session)
	add_child(session)
	assert_true(session.attach(doc, TerraCore.painted_plan(doc)))
	assert_true(await _wait_session(session))
	var lw := session.water_levels_wet()
	assert_true(lw.has("levels") and lw.has("wet"), "native water_levels_wet returned both arrays")
	var levels: PackedFloat32Array = lw["levels"]
	var wet: PackedByteArray = lw["wet"]
	var d := session.settled_derive()
	var h := d.doc_heights()
	var wl := d.doc_water()
	assert_eq(levels.size(), h.size(), "levels length matches doc sample count")
	assert_eq(wet.size(), h.size(), "wet length matches doc sample count")
	var wet_count := 0
	for i in h.size():
		if wl[i] > h[i]:
			wet_count += 1
			assert_eq(wet[i], 1, "wet sample %d" % i)
			assert_eq(levels[i], wl[i], "wet level %d" % i)
		else:
			assert_eq(wet[i], 0, "dry sample %d" % i)
			assert_true(is_inf(levels[i]) and levels[i] < 0.0, "dry level is -inf at %d" % i)
	assert_gt(wet_count, 0, "corpus has wet samples")


func test_map_source_loader_defer_water_mesh_and_speculative_overlap() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := NewMap.create(
		100, BIOME, SEED, PaletteLibrary.DEFAULT_ROOT, "gorge", 100, LANDFORM_PRIMS
	)
	assert_false(doc.water_bodies.is_empty(), "gorge has water bodies")
	var path := DIR.path_join("gorge_overlap.ttmap")
	assert_eq(MapDocumentIO.write(doc, path), OK, "saved ttmap")

	# Load via load_async with defer_water_mesh = true (exercises speculative overlap + lean prep).
	var loader := MapSourceLoader.new(get_tree())
	loader.keep_props_apart = true
	loader.defer_water_mesh = true
	var root := await loader.load_async("", path)
	assert_not_null(root, "loaded authored root")
	_track(root)
	add_child(root)

	var session := root.get_node_or_null(TerraSession.NODE_NAME) as TerraSession
	assert_not_null(session, "has TerraSession")
	assert_true(session.is_ready(), "session ready after load")
	assert_true(session.painted_on(), "Painted stages active")
	assert_eq(session.check.get("status"), TerraCache.MATCH, "derived record matched")

	var terrain := root.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	assert_not_null(terrain, "has AuthoredTerrain")
	assert_not_null(terrain.ground_grid, "GroundGrid attached")
	assert_not_null(terrain.get_skirt(), "skirt built via overlapped lean prep")

	var water := root.get_node_or_null(AuthoredWater.NODE_NAME) as AuthoredWater
	assert_not_null(water, "has AuthoredWater")
	assert_true(water.derived, "water is derived")
	assert_false(water.drawn, "Classic mesh deferred on Painted TerraSession load")
	assert_null(water.get_mesh_instance(), "no discarded surface mesh built")
	assert_null(water.get_falls_instance(), "no discarded falls mesh built")
	var lw := session.water_levels_wet()
	assert_eq(water.levels, lw["levels"], "AuthoredWater.levels matches derived water")
	assert_eq(water.wet, lw["wet"], "AuthoredWater.wet matches derived water")

	# Switching drawn back on rebuilds the Classic surface mesh on demand.
	water.set_drawn(true)
	water.finish_refresh()
	assert_true(water.drawn, "set_drawn(true) restored drawn")
	assert_not_null(water.get_mesh_instance(), "Classic surface rebuilt on demand")


func test_valley_compose_budget() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := NewMap.create(
		320, BIOME, SEED, PaletteLibrary.DEFAULT_ROOT, "valley", 320, LANDFORM_PRIMS
	)
	var d := TerraCache.prepare(doc.terra, doc)
	TerraCore.set_painted(d, doc)
	var rep: Dictionary = d.derive_full()
	var usec: Dictionary = rep.get("usec", {})
	var compose_ms := float(usec.get("compose", 0)) / 1000.0
	var rules_ms := float(usec.get("rules", 0)) / 1000.0
	var total_ms := float(usec.get("total", 0)) / 1000.0
	gut.p(
		(
			"PERF-10 320ft valley derive_full: compose=%.2fms rules=%.2fms total=%.2fms"
			% [compose_ms, rules_ms, total_ms]
		)
	)
	assert_lt(compose_ms, TimingBudget.limit(120.0), "320ft valley compose stays fast")
	assert_lt(rules_ms, TimingBudget.limit(60.0), "320ft valley rules stays fast")
