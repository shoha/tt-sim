extends GutTest

## P5-C regression tests:
## 1. GroundClipmap cold settle: static out-of-bounds culling, full 8-tile strip parts,
##    double-buffered ping-pong strip banks, initial Play attach skipping SETTLE_S while live
##    rebakes and Authoring keep it, and 1-frame/strip cross-job pipelining with retarget safety.
## 2. Live river water settle: region-scoped WaterMeshBuilder.sample_owners() bit-for-bit parity,
##    ID-agnostic WaterMeshBuilder.changed_water_region() ignoring untouched pond renumbering and
##    splitting diagonal rivers into tight corridor chunks, and WaterEditor skipping full
##    AuthoredWater.refresh_map() when undrawn on a TerraSession map.
## 3. Fast Play load: LoadPacing.COVERED_BUDGET_USEC raised cleanly, and MapSourceLoader Play
##    loads covering/uncovering LoadPacing safely (including superseded abort) with overlapped
##    scatter prebuild parity.

const Plan := preload("res://utils/terrain/ground_clipmap_plan.gd")
const PLAIN_SHADER := "res://painter/shaders/painter_ground.gdshader"
const BAKE_SHADER := "res://painter/shaders/painter_ground_bake.gdshader"
const CLIP_SHADER := "res://painter/shaders/painter_ground_clip.gdshader"
const BIOME := "grassland_meadow_summer_s1"
const GRASS := "temperate_forest_summer_s1/Grass_Grass_v0_temperate_forest"


func _flat_terrain(cells: int = 20) -> AuthoredTerrain:
	var biome := PaletteLibrary.biome(BIOME)
	var doc := MapDocument.create_flat(Vector2i(cells, cells), String(biome.ground_surface), "", 71)
	doc.biome_ids = PackedStringArray([BIOME])
	var root := Node3D.new()
	add_child_autofree(root)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {})
	root.add_child(terrain)
	return terrain


func _painted_clipmap(terrain: AuthoredTerrain, authoring: bool = false) -> GroundClipmap:
	if authoring:
		var gm_script := GDScript.new()
		gm_script.source_code = (
			"extends Node3D\n"
			+ "var authoring_mode := true\n"
			+ "func setup_authoring() -> void:\n\tpass\n"
		)
		gm_script.reload()
		var gm := Node3D.new()
		gm.set_script(gm_script)
		add_child_autofree(gm)
		var old_parent := terrain.get_parent()
		if old_parent != null:
			old_parent.remove_child(terrain)
		gm.add_child(terrain)
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	cm.forced = true
	terrain.add_child(cm)
	var plain := load(PLAIN_SHADER) as Shader
	var mat := ShaderMaterial.new()
	mat.shader = plain
	cm.set_target(mat, load(BAKE_SHADER) as Shader, load(CLIP_SHADER) as Shader, plain)
	return cm


func test_static_active_block_culls_out_of_bounds_columns_and_rows() -> void:
	# 400 m map on L6 (655.36 m window, 81.92 m/tile): half=200 m fits inside [-245.76, +245.76]
	# -> 6x6 active tiles instead of 8x8.
	var b400 := Rect2(-200.0, -200.0, 400.0, 400.0)
	var act400 := Plan.static_active_block(6, Vector2.ZERO, b400)
	assert_eq(act400, Rect2i(-3, -3, 6, 6), "400 m map culls empty L6 border columns and rows")

	# 320 ft (~97.54 m) map on L4 (163.84 m window, 20.48 m/tile): culls to 6x6.
	var b320 := Rect2(-48.77, -48.77, 97.54, 97.54)
	assert_eq(
		Plan.static_active_block(4, Vector2.ZERO, b320),
		Rect2i(-3, -3, 6, 6),
		"320 ft map culls empty L4 border columns and rows"
	)

	# 512.06 m map on L6 (half=256.03 m > 245.76 m): touches outer border tiles -> keeps 8x8.
	var b512 := Rect2(-256.032, -256.032, 512.064, 512.064)
	assert_eq(
		Plan.static_active_block(6, Vector2.ZERO, b512),
		Rect2i(-4, -4, 8, 8),
		"512 m map keeps border L6 columns that overlap the map"
	)

	# next_job fills a culled 6x6 static block in exactly 6 column strips of height 6.
	var valid := Rect2i()
	var strips := 0
	while true:
		var job := Plan.next_job(valid, act400)
		if job.is_empty():
			break
		strips += 1
		assert_eq(job.kind, Plan.Kind.COLUMN)
		assert_eq(int(job.get("from", job.span)), -3, "culled strip starts at active row min")
		assert_eq(int(job.get("count", Plan.TILES)), 6, "culled strip spans only active rows")
		valid = Plan.clip_valid(job.after, act400)
	assert_eq(strips, 6, "culled 6x6 static block bakes in 6 strips instead of 8")
	assert_eq(valid, act400, "culled static block settles to full active target")


func test_parts_and_next_job_for_levels_support_pipelined_cold_fill() -> void:
	assert_eq(
		Plan.parts(-4, Plan.TILES),
		[Vector2i(-4, 4), Vector2i(0, 4)] as Array[Vector2i],
		"default parts() keeps PART_TILES = 4"
	)
	assert_eq(
		Plan.parts(-4, Plan.TILES, Plan.TILES),
		[Vector2i(-4, 8)] as Array[Vector2i],
		"full-strip cold fill emits a single 8-tile part"
	)
	var lv6 := {"valid": Rect2i(), "target": Rect2i(-4, -4, 8, 8)}
	var lv2 := {"valid": Rect2i(), "target": Rect2i(-4, -4, 8, 8)}
	var levels: Array = [null, null, lv2, null, null, null, lv6]
	var first := Plan.next_job_for_levels(levels)
	assert_eq(int(first.level), 6, "coarsest incomplete level picked first")
	var second := Plan.next_job_for_levels(levels, 6, first.job.after)
	assert_eq(int(second.level), 6, "projects in-flight blit onto next column of L6")
	assert_ne(int(second.job.tile), int(first.job.tile), "next column differs from in-flight")

	# Projecting the final column of L6 immediately advances to L2 on the same frame.
	lv6.valid = Rect2i(-3, -4, 7, 8)
	var last_l6 := Plan.next_job(lv6.valid, lv6.target)
	assert_eq(last_l6.after, lv6.target)
	var cross_level := Plan.next_job_for_levels(levels, 6, last_l6.after)
	assert_eq(int(cross_level.level), 2, "cross-level pipeline starts L2 while L6's last col blits")

	# job_matches_target rejects stale jobs after a camera jump.
	assert_true(Plan.job_matches_target(first.job, lv6.target))
	assert_false(Plan.job_matches_target(first.job, Rect2i(20, 20, 8, 8)))


func test_strips_pipeline_allocates_alt_column_bank_and_frees_cleanly() -> void:
	var terrain := _flat_terrain(20)
	var host := Node.new()
	add_child_autofree(host)
	var strips := GroundClipmapStrips.new()
	var mat := ShaderMaterial.new()
	mat.shader = load(PLAIN_SHADER) as Shader
	var bake := load(BAKE_SHADER) as Shader
	strips.make(host, terrain, false, mat, bake, Plan.TILES, true)
	assert_true(strips.is_made())
	assert_eq(strips.part_tiles, Plan.TILES, "cold-fill strips span all 8 tiles")
	assert_eq(strips.viewport_count(), 6, "4 standard viewports + 2 ping-pong column viewports")
	assert_true(strips.can_pipeline(Plan.Kind.COLUMN), "COLUMN supports double-buffered pipeline")
	assert_false(strips.can_pipeline(Plan.Kind.ROW), "ROW stays single-buffered")
	for p in 2:
		var t0 := strips.texture(Plan.Kind.COLUMN, p, 0)
		var t1 := strips.texture(Plan.Kind.COLUMN, p, 1)
		assert_not_null(t0)
		assert_not_null(t1)
		assert_ne(t0, t1, "bank 0 and bank 1 expose distinct render target textures")
		var vp0: SubViewport = strips.viewports[Plan.Kind.COLUMN][p]
		var vp1: SubViewport = strips._alt_column[p]
		assert_same(vp0.world_3d, vp1.world_3d, "ping-pong banks share pass World3D")
		assert_eq(vp0.size, Vector2i(Plan.TILE_PX * 2, Plan.TILE_PX * Plan.TILES))
		assert_eq(vp1.size, Vector2i(Plan.TILE_PX * 2, Plan.TILE_PX * Plan.TILES))
	strips.free_all()
	assert_false(strips.is_made())
	assert_eq(strips.viewport_count(), 0, "free_all releases all standard and ping-pong viewports")
	assert_eq(strips.part_tiles, Plan.PART_TILES, "part_tiles resets to PART_TILES after free")
	assert_eq(strips.col_tiles, 1, "col_tiles resets to 1 after free")


func test_initial_play_attach_skips_settle_while_live_rebake_and_authoring_keep_it() -> void:
	var play_terrain := _flat_terrain(20)
	var play_cm := _painted_clipmap(play_terrain, false)
	play_cm._watch_ground(0.016)
	assert_eq(play_cm._settle, 0.0, "initial Play attach skips SETTLE_S delay")
	assert_eq(play_cm.rebakes, 1, "initial Play attach arms first bake immediately")

	# Subsequent ground signature change (e.g. live sun scrub) keeps SETTLE_S debounce.
	play_cm._target_material().set_shader_parameter(&"stroke_dir", Vector2(0.3, 0.7))
	play_cm._watch_ground(0.016)
	assert_eq(play_cm._settle, GroundClipmap.SETTLE_S, "live rebake keeps SETTLE_S debounce")
	assert_false(play_cm._cold_fill, "live rebake disables cold-fill mode")

	# Authoring map keeps SETTLE_S on initial attach too.
	var auth_terrain := _flat_terrain(20)
	var auth_cm := _painted_clipmap(auth_terrain, true)
	auth_cm._watch_ground(0.016)
	assert_eq(auth_cm._settle, GroundClipmap.SETTLE_S, "Authoring attach keeps SETTLE_S delay")
	assert_eq(auth_cm.rebakes, 0)


func test_pipelined_cold_fill_settles_in_one_frame_per_strip_and_drops_stale_retarget() -> void:
	var terrain := _flat_terrain(20)
	var cm := _painted_clipmap(terrain, false)
	var lv := cm._make_level(2)
	lv.is_static = true
	lv.target = Rect2i(-4, -4, 8, 8)
	cm._levels[2] = lv
	cm._settle = 0.0
	cm._cold_fill = true

	# Step 0: kick off 2-column strip 0 in bank 0.
	cm._start_job()
	assert_eq(cm._render_bank, 0)
	assert_eq(cm.strip_viewport_count(), 6, "cold fill makes pipelined 2x8-tile strips")
	assert_eq(cm._parts.size(), 1, "full 8-tile strip runs in 1 part")
	assert_eq(int(cm._job.get("cols", 1)), 2, "cold fill pairs 2 adjacent non-wrapping columns")

	# Frames 1..4: each frame blits strip K-1 from bank A and starts strip K in bank B.
	var banks_seen := PackedInt32Array([cm._render_bank])
	for _step in 4:
		if cm._commit_level >= 0:
			cm._finish_window()
		if not cm._job.is_empty() and cm._commit_level < 0:
			cm._blit()
		cm._start_job()
		if not cm._job.is_empty():
			banks_seen.append(cm._render_bank)
	# Frame 5: finish the final window blit.
	assert_eq(cm._commit_level, 2, "final wide strip blitting on frame 4")
	cm._finish_window()
	assert_eq(cm.jobs_done, 4, "all 8 columns committed via 4 wide strips in 5 frames")
	assert_eq(lv.valid, lv.target, "entire 8x8 block baked cleanly")
	assert_true(cm.is_settled(), "clipmap settles after final blit")
	for i in range(1, banks_seen.size()):
		assert_ne(banks_seen[i], banks_seen[i - 1], "consecutive pipelined strips alternate banks")

	# Odd-aligned block (-3..4): splits cleanly around torus slot wrap 7->0 with zero X-wrap.
	var odd_target := Rect2i(-3, -4, 8, 8)
	var odd_valid := Rect2i()
	var odd_jobs := 0
	while true:
		var oj := Plan.next_job(odd_valid, odd_target, 2)
		if oj.is_empty():
			break
		odd_jobs += 1
		var c := int(oj.get("cols", 1))
		assert_lte(posmod(int(oj.tile), Plan.TILES) + c, Plan.TILES, "never wraps torus on X")
		odd_valid = Plan.clip_valid(oj.after, odd_target)
	assert_eq(odd_valid, odd_target, "odd-aligned 8x8 block fills completely")
	assert_eq(odd_jobs, 5, "odd-aligned 8x8 block fills in 5 non-wrapping strips")

	# Rapid camera jump mid-pipeline: a stale in-flight strip for the old target is dropped safely.
	lv.is_static = false
	lv.valid = Rect2i()
	lv.target = Rect2i(-4, -4, 8, 8)
	cm._start_job()
	assert_false(cm._job.is_empty())
	lv.target = Rect2i(20, 20, 8, 8)
	cm._blit()
	assert_eq(cm._commit_level, -1, "stale strip after retarget is dropped without blitting")
	assert_true(cm._job.is_empty())
	assert_eq(lv.valid, Rect2i(), "valid remains empty until new target strips bake")


func test_sample_owners_region_matches_full_scan_bit_for_bit() -> void:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass_meadow", "", 83)
	var r1 := WaterBody.river(
		1,
		PackedVector2Array([Vector2(-22.0, -10.0), Vector2(4.0, -10.0)]),
		PackedFloat32Array([2.0, 2.0]),
		WaterBody.Depth.WAIST,
		-0.2
	)
	var r2 := WaterBody.river(
		2,
		PackedVector2Array([Vector2(-10.0, 14.0), Vector2(20.0, 14.0)]),
		PackedFloat32Array([2.5, 2.5]),
		WaterBody.Depth.WAIST,
		-0.5
	)
	# Pond at same level as r1 (tests tie-breaking parity) and a second pond in another quadrant.
	var p1 := WaterBody.pond(3, WaterBody.Depth.WAIST, -0.2)
	var p2 := WaterBody.pond(4, WaterBody.Depth.DEEP, -0.1)
	doc.water_bodies = [r1, r2, p1, p2]
	var mask := PackedByteArray()
	mask.resize(doc.sample_count())
	var nx := doc.samples_x()
	for z in range(45, 75):
		for x in range(45, 75):
			mask[z * nx + x] = 3
	for z in range(120, 150):
		for x in range(120, 150):
			mask[z * nx + x] = 4
	doc.pond_mask = mask

	var full := WaterMeshBuilder.sample_owners(doc)
	var reg := Rect2i(35, 35, 55, 55)
	var scoped := WaterMeshBuilder.sample_owners(doc, reg)
	assert_eq(scoped.size(), full.size())
	var inside_water := 0
	for z in doc.samples_z():
		for x in nx:
			var idx := z * nx + x
			if reg.has_point(Vector2i(x, z)):
				assert_eq(
					scoped[idx],
					full[idx],
					"scoped sample_owners matches full scan at (%d, %d)" % [x, z]
				)
				if scoped[idx] >= 0:
					inside_water += 1
			else:
				assert_eq(scoped[idx], -1, "samples outside region remain -1")
	assert_gt(inside_water, 100, "test region covered river and pond samples")


func test_changed_water_region_ignores_pond_id_renumbering_and_chunks_diagonal_river() -> void:
	var doc := MapDocument.create_flat(Vector2i(100, 100), "grass_meadow", "", 89)
	var nx := doc.samples_x()
	var count := doc.sample_count()
	var existing_river := WaterBody.river(
		1,
		PackedVector2Array([Vector2(-55.0, -55.0), Vector2(-15.0, -45.0)]),
		PackedFloat32Array([2.5, 2.5]),
		WaterBody.Depth.WAIST,
		-0.2
	)
	var pond_a_old := WaterBody.pond(2, WaterBody.Depth.WAIST, -0.4)
	var pond_b_old := WaterBody.pond(3, WaterBody.Depth.DEEP, -0.1)
	var old_bodies: Array[WaterBody] = [existing_river, pond_a_old, pond_b_old]
	var old_mask := PackedByteArray()
	old_mask.resize(count)
	for z in range(40, 70):
		for x in range(40, 70):
			old_mask[z * nx + x] = 2
	for z in range(80, 110):
		for x in range(480, 510):
			old_mask[z * nx + x] = 3

	# Add a new diagonal river in the SE corner (id=2), shifting untouched ponds to ids 3 and 4.
	var new_river_pts := PackedVector2Array()
	var new_river_hw := PackedFloat32Array()
	for i in 21:
		var t := float(i) / 20.0
		new_river_pts.append(Vector2(20.0, 20.0).lerp(Vector2(65.0, 65.0), t))
		new_river_hw.append(1.8)
	var new_river := WaterBody.river(2, new_river_pts, new_river_hw, WaterBody.Depth.WAIST, -0.3)
	var pond_a_new := WaterBody.pond(3, WaterBody.Depth.WAIST, -0.4)
	var pond_b_new := WaterBody.pond(4, WaterBody.Depth.DEEP, -0.1)
	var new_bodies: Array[WaterBody] = [existing_river.copy(), new_river, pond_a_new, pond_b_new]
	var new_mask := PackedByteArray()
	new_mask.resize(count)
	for k in count:
		if old_mask[k] == 2:
			new_mask[k] = 3
		elif old_mask[k] == 3:
			new_mask[k] = 4

	var diff := WaterMeshBuilder.changed_water_region(
		doc, old_bodies, old_mask, new_bodies, new_mask
	)
	var region: Rect2i = diff["region"]
	var rects: Array[Rect2i] = diff["rects"]
	assert_true(region.has_area(), "new river produces a non-empty changed region")
	assert_false(
		region.intersects(Rect2i(40, 40, 30, 30)),
		"untouched renumbered pond A is excluded from changed region"
	)
	assert_false(
		region.intersects(Rect2i(480, 80, 30, 30)),
		"untouched renumbered pond B is excluded from changed region"
	)
	assert_gt(rects.size(), 2, "64 m diagonal river splits into multiple tight corridor chunks")
	var chunk_area := 0
	for r: Rect2i in rects:
		chunk_area += r.get_area()
	assert_lt(
		chunk_area,
		region.get_area(),
		"tight corridor chunks cover less area than the diagonal AABB"
	)

	# Genuine pond level change MUST still be detected even when pond IDs match.
	var pond_a_raised := WaterBody.pond(3, WaterBody.Depth.WAIST, 0.25)
	var raised_bodies: Array[WaterBody] = [
		existing_river.copy(), new_river.copy(), pond_a_raised, pond_b_new.copy()
	]
	var level_diff := WaterMeshBuilder.changed_water_region(
		doc, new_bodies, new_mask, raised_bodies, new_mask
	)
	assert_true(
		(level_diff["region"] as Rect2i).encloses(Rect2i(40, 40, 30, 30)),
		"pond level change is detected accurately"
	)


func test_water_editor_skips_authored_water_refresh_when_undrawn_and_derived() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass_meadow", "", 97)
	doc.terra = TerraDoc.new()
	var pond_data := PackedFloat32Array([0.8, -4.0, -4.0, 4.0, 4.0, 3.0])
	doc.terra.add(TerraCore.POND_DABS, pond_data)
	var loader := MapSourceLoader.new(get_tree())
	loader.defer_water_mesh = true
	var root := await loader.build_async("", doc)
	assert_not_null(root)
	add_child_autofree(root)

	var water := root.get_node_or_null(AuthoredWater.NODE_NAME) as AuthoredWater
	assert_not_null(water, "derived map has AuthoredWater node")
	water.drawn = false
	water.derived = true
	var ver_before := water.version

	WaterEditor.refresh_authored_water(root, doc)
	assert_false(
		water.is_refreshing(),
		"undrawn derived AuthoredWater skips spawning slow GDScript refresh worker"
	)
	assert_eq(water.version, ver_before + 1, "version bumps for GroundHeightField consumers")
	var session := root.get_node(^"TerraSession") as TerraSession
	var lw := session.water_levels_wet()
	assert_eq(water.levels, lw["levels"], "levels synced from native TerraSession")
	assert_eq(water.wet, lw["wet"], "wet mask synced from native TerraSession")


func test_water_editor_compute_scopes_sample_owners_to_region() -> void:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass_meadow", "", 101)
	var r_near := WaterBody.river(
		1,
		PackedVector2Array([Vector2(-15.0, -15.0), Vector2(-5.0, -15.0)]),
		PackedFloat32Array([2.0, 2.0]),
		WaterBody.Depth.WAIST,
		-0.2
	)
	var r_far := WaterBody.river(
		2,
		PackedVector2Array([Vector2(12.0, 12.0), Vector2(22.0, 12.0)]),
		PackedFloat32Array([2.0, 2.0]),
		WaterBody.Depth.WAIST,
		-0.2
	)
	doc.water_bodies = [r_near, r_far]
	var s_near := Vector2i(doc.world_to_sample(Vector2(-10.0, -15.0)).round())
	var s_far := Vector2i(doc.world_to_sample(Vector2(17.0, 12.0)).round())
	var req := Rect2i(s_near - Vector2i(4, 4), Vector2i(8, 8))
	var out := {}
	WaterEditor.compute(doc, {"kind": "external", "region": req, "derived": true}, out)
	var owners: PackedInt32Array = out["owners"]
	assert_eq(owners[doc.sample_index(s_near.x, s_near.y)], 0, "near river owned inside region")
	assert_eq(owners[doc.sample_index(s_far.x, s_far.y)], -1, "far river skipped outside region")


func test_load_pacing_covered_budget_and_play_loader_cover_cleanup() -> void:
	assert_gte(LoadPacing.COVERED_BUDGET_USEC, 32000, "covered budget >= 32 ms")
	assert_lte(LoadPacing.COVERED_BUDGET_USEC, 40000, "covered budget <= 40 ms")
	assert_eq(LoadPacing.COVERED_MAX_FPS, 240, "covered FPS cap stays at 240")
	assert_false(LoadPacing.is_covered(), "starts uncovered")
	assert_eq(LoadPacing.budget_usec(8000), 8000, "uncovered budget preserved")

	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "", 107)
	doc.biome_ids = PackedStringArray(["temperate_forest_summer_s1"])
	var grass_rows := PackedFloat32Array(
		[
			-4.0,
			0.0,
			-4.0,
			0.0,
			0.0,
			0.0,
			1.0,
			1.0,
			1.0,
			1.0,
			4.0,
			0.0,
			4.0,
			0.0,
			0.0,
			0.0,
			1.0,
			1.0,
			1.0,
			1.0,
		]
	)
	doc.scatter[GRASS] = grass_rows
	doc.props[GRASS] = PackedFloat32Array([1.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0])

	var loader := MapSourceLoader.new(get_tree())
	loader.keep_props_apart = true
	loader.staged_structures = true
	var root := await loader.build_async("", doc)
	assert_not_null(root, "Play build_async succeeds with overlapped scatter prebuild")
	add_child_autofree(root)
	assert_false(LoadPacing.is_covered(), "LoadPacing cleanly uncovered after Play load completes")
	var sc := root.get_node_or_null(MapSourceLoader.SCATTER_NODE) as AuthoredScatter
	var pr := root.get_node_or_null(MapSourceLoader.PROPS_NODE) as AuthoredScatter
	assert_not_null(sc)
	assert_not_null(pr)
	assert_eq(MapDocument.row_count(sc.rows_by_asset()), 2, "prebuild preserves exact scatter rows")
	assert_eq(MapDocument.row_count(pr.rows_by_asset()), 1, "prebuild preserves exact prop rows")

	# Superseded abort must still uncover LoadPacing and free prebuilt scatter nodes cleanly.
	var aborted := MapSourceLoader.new(get_tree())
	aborted.keep_props_apart = true
	aborted.staged_structures = true
	aborted.is_superseded = func() -> bool: return true
	var null_root := await aborted.build_async("", doc)
	assert_null(null_root)
	assert_false(LoadPacing.is_covered(), "LoadPacing cleanly uncovered after superseded abort")
	assert_true(aborted._prebuild.is_empty(), "aborted prebuild frees all scatter entries")
