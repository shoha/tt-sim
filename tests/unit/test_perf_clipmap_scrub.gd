extends GutTest

## PERF-2 regression tests:
## 1. Atmosphere/sun scrubs skip redundant _bind_wet() rebuilds, PainterTrees.sync(), and
##    PainterOcclusion.queue(), and reuse ImageTextures in place (while live water field_updated
##    still refreshes water_level_map).
## 2. GroundClipmapStrips creates 0 MeshInstance3D clones on make(), shares 1 World3D per pass,
##    and pools only tiles intersecting the framed strip rect (including union under hold_drawing).
## 3. GroundClipmap._watch_ground() caches ground nodes with zero per-frame dict allocation and
##    preserves _chunk_steep across sun/mood scrubs (0 rect_min_normal_y calls), invalidating
##    only touched chunks on local height edits.
## 4. Painted-owned GroundClipmap runs in Authoring mode (respecting GroundClipmapSetting.OFF),
##    opens clip_hole immediately on ground_edited / GroundGrid.shade_changed / pour_changed,
##    defers patching while stroke_held, and keeps contour_overlay_mode live on lean & combined.

const BIOME := "temperate_forest_summer_s1"
const OAK := BIOME + "/Tree_Oak_v0"
const GRASS := BIOME + "/Grass_Grass_v0_temperate_forest"
const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}


func _make_river_doc(cells: int = 24) -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(cells, cells), "grass_meadow", "perf2", 17)
	doc.biome_ids = PackedStringArray([BIOME])
	var line := PackedVector2Array([Vector2(-14.0, 0.0), Vector2(0.0, 0.0), Vector2(14.0, 0.0)])
	var widths := PackedFloat32Array([3.0, 3.0, 3.0])
	var river := WaterBody.river(1, line, widths, WaterBody.Depth.WAIST, -0.2, 0.8)
	var course := WaterGeometry.river_course(river)
	var heights := doc.heights.duplicate()
	var sx := doc.samples_x()
	for idx in WaterGeometry.body_area(doc, river):
		var p := doc.sample_to_world(Vector2(idx % sx, int(idx / sx)))
		if WaterGeometry.nearest_on_polyline(course[0], p).x <= 3.0:
			heights[idx] = -1.2
	doc.heights = heights
	doc.water_bodies.append(river)
	WaterDressing.refresh(doc)
	return doc


func _raise_cliff_quadrant(doc: MapDocument, height_m: float = 4.0) -> void:
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var heights := doc.heights
	for z in range(sz / 2 + 4, sz - 3):
		for x in range(sx / 2 + 4, sx - 3):
			heights[z * sx + x] = height_m
	doc.heights = heights


func _mark_top_baked(cm: GroundClipmap, px_per_m: float = 60.0) -> void:
	var ext := cm.terrain.document.extent_m()
	cm._map_extent = maxf(ext.x, ext.y)
	cm._top = GroundClipmapPlan.top_level(cm._map_extent)
	cm._finest = GroundClipmapPlan.finest_level(px_per_m, cm._top)
	cm._px_per_m = px_per_m
	cm._settle = 0.0
	cm._stage = 0
	var top := cm._top
	var lv := cm._make_level(top)
	lv.is_static = true
	lv.target = GroundClipmapPlan.static_block(top, Vector2.ZERO)
	lv.valid = lv.target
	cm._levels[top] = lv
	cm._bind()
	cm._sync_chunk_materials()


func test_atmosphere_scrub_skips_wet_tree_sync_occlusion_and_reuses_textures() -> void:
	var doc := _make_river_doc(20)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {})
	map.add_child(terrain)
	terrain.refresh_water_dressing()

	var scatter := AuthoredScatter.create()
	scatter.budget = 1_000_000_000
	scatter.grow_seconds = 0.0
	map.add_child(scatter)
	var oak_rows := PackedFloat32Array(
		[
			-5.0,
			0.0,
			-5.0,
			0.0,
			0.0,
			0.0,
			1.0,
			1.0,
			1.0,
			1.0,
			5.0,
			0.0,
			5.0,
			0.0,
			0.0,
			0.0,
			1.0,
			1.0,
			1.0,
			1.0,
		]
	)
	var grass_rows := PackedFloat32Array([2.0, 0.0, -2.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0])
	scatter.build_all({OAK: oak_rows, GRASS: grass_rows})

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	surfaces.trees().complete()

	var wl_before: ImageTexture = surfaces._water_level_tex
	var pal_before: ImageTexture = surfaces._trees._tone_tex[0]
	var prm_before: ImageTexture = surfaces._trees._tone_tex[1]
	assert_not_null(wl_before, "wet map builds initial water_level_tex")
	assert_not_null(pal_before, "PainterTrees builds initial palette texture")
	assert_not_null(prm_before, "PainterTrees builds initial role_params texture")

	# Verify _wet_key and _wet_bind_key store full 64-bit int ObjectIDs (never truncated Vector*i).
	assert_eq(typeof(surfaces._wet_key[0]), TYPE_INT, "_wet_key stores 64-bit int doc ID")
	assert_eq(surfaces._wet_key[0], doc.get_instance_id(), "doc ObjectID matches full 64-bit value")
	assert_eq(typeof(surfaces._wet_key[1]), TYPE_INT, "_wet_key stores 64-bit int wet tex ID")
	assert_eq(
		surfaces._wet_key[1],
		terrain.get_water_texture().get_instance_id(),
		"wet texture ObjectID matches full 64-bit value"
	)
	assert_eq(typeof(surfaces._wet_bind_key[1]), TYPE_INT, "_wet_bind_key stores 64-bit wl tex ID")
	assert_eq(
		surfaces._wet_bind_key[1],
		wl_before.get_instance_id(),
		"water_level_tex ObjectID matches full 64-bit value"
	)

	var lit_before: PackedVector3Array = surfaces.ground_material().get_shader_parameter(&"g_lit")
	var tree_haze_before: Variant = surfaces.trees().materials()[0].get_shader_parameter(
		&"haze_col17"
	)

	# Clear queued flag on occlusion & sentinel on trees.last_listed so any spurious sync/queue trips.
	surfaces.trees().last_listed = -1
	surfaces.occlusion()._queued = false

	for elev: float in [28.0, 14.0, 4.0, -4.0, 8.0]:
		assert_true(surfaces.paint(map, {"sheet": "core", "mood": "summer", "elevation": elev}))
		assert_same(
			surfaces._water_level_tex, wl_before, "sun scrub reuses water_level_tex without rebuild"
		)
		assert_same(
			surfaces._trees._tone_tex[0], pal_before, "PainterTrees.retone reuses palette tex"
		)
		assert_same(
			surfaces._trees._tone_tex[1], prm_before, "PainterTrees.retone reuses params tex"
		)
		assert_eq(surfaces.trees().last_listed, -1, "sun scrub never triggers PainterTrees.sync()")
		assert_false(
			surfaces.occlusion()._queued, "sun scrub never triggers PainterOcclusion.queue()"
		)

	var lit_after: PackedVector3Array = surfaces.ground_material().get_shader_parameter(&"g_lit")
	var tree_haze_after: Variant = surfaces.trees().materials()[0].get_shader_parameter(
		&"haze_col17"
	)
	assert_ne(lit_after, lit_before, "ground tones still update during sun scrub")
	assert_ne(tree_haze_after, tree_haze_before, "tree tones still update during sun scrub")

	# Live water change MUST still refresh water_level_map via field_updated.
	var wf := surfaces.water().field()
	assert_not_null(wf, "PainterWaterField bound")
	var ew := wf.field.ew.duplicate()
	ew.fill(1.75)
	wf.field.ew = ew
	wf.field_updated.emit()
	var wall_mat: ShaderMaterial = surfaces.buildings()._material("wall_stone")
	var refreshed := wall_mat.get_shader_parameter(&"water_level_map") as ImageTexture
	assert_not_null(refreshed, "water_level_map stays bound after field_updated")
	var mid_lv := (
		refreshed.get_image().get_pixel(refreshed.get_width() / 2, refreshed.get_height() / 2).r
	)
	assert_almost_eq(mid_lv, 1.75, 1e-3, "field_updated refreshes water_level_map values")

	surfaces.release()


func test_clipmap_strips_pools_visible_tiles_and_shares_pass_worlds() -> void:
	var doc := MapDocument.create_flat(Vector2i(60, 60), "grass_meadow", "pool", 23)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {})
	map.add_child(terrain)
	var total_chunks := terrain.chunk_cells().size()
	assert_gt(total_chunks, 16, "multi-chunk map for pooling check")

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var host := Node.new()
	add_child_autofree(host)
	var strips := GroundClipmapStrips.new()
	strips.make(
		host,
		terrain,
		false,
		surfaces.ground_material(),
		load(PainterSurfaces.GROUND_BAKE_SHADER) as Shader
	)
	assert_true(strips.is_made())
	assert_eq(strips.viewports.size(), 2, "column and row viewport pairs")
	assert_eq(strips.copies.size(), 0, "make() instantiates 0 chunk copies up front")
	assert_eq(strips.active_copy_count(), 0, "0 active copies before first frame()")

	# Column and row viewports of each pass share one World3D (2 worlds total, MapFingerprint-safe).
	for p in 2:
		var vp_col: SubViewport = strips.viewports[GroundClipmapPlan.Kind.COLUMN][p]
		var vp_row: SubViewport = strips.viewports[GroundClipmapPlan.Kind.ROW][p]
		assert_not_null(vp_col.world_3d, "pass %d column viewport has explicit World3D" % p)
		assert_same(vp_col.world_3d, vp_row.world_3d, "pass %d column & row share one World3D" % p)
	assert_ne(
		(strips.viewports[0][0] as SubViewport).world_3d,
		(strips.viewports[0][1] as SubViewport).world_3d,
		"pass 0 and pass 1 keep distinct World3Ds"
	)

	# Framing a small L0 strip activates only intersecting chunks (far fewer than 4 * total_chunks).
	var l0_rect := GroundClipmapPlan.strip_rect(0, GroundClipmapPlan.Kind.COLUMN, 0, -2)
	strips.frame(GroundClipmapPlan.Kind.COLUMN, l0_rect, 80.0, false)
	var l0_active := strips.active_copy_count()
	assert_gt(l0_active, 0, "L0 strip activates intersecting chunks")
	assert_lt(l0_active, total_chunks * 2, "L0 strip pools only local intersecting chunks")
	assert_eq(strips.copies.size(), l0_active, "pool grows only to peak visible count")

	# Framing an empty off-map strip hides pooled nodes without freeing or growing the pool.
	strips.frame(GroundClipmapPlan.Kind.ROW, Rect2(500.0, 500.0, 2.0, 2.0), 80.0, false)
	assert_eq(strips.active_copy_count(), 0, "off-map strip deactivates all pooled nodes")
	assert_eq(strips.copies.size(), l0_active, "pool retains nodes for reuse with zero churn")
	for mi: MeshInstance3D in strips.copies:
		assert_false(mi.visible, "inactive pooled nodes are hidden")

	# Under hold_drawing (UPDATE_ALWAYS), pool covers union of both COLUMN and ROW rects.
	strips.set_update(SubViewport.UPDATE_ALWAYS)
	strips.frame(GroundClipmapPlan.Kind.COLUMN, Rect2(-20.0, -20.0, 2.0, 8.0), 80.0, false)
	var col_only := strips.active_copy_count()
	strips.frame(GroundClipmapPlan.Kind.ROW, Rect2(10.0, 10.0, 8.0, 2.0), 80.0, false)
	assert_gt(
		strips.active_copy_count(), col_only, "hold_drawing pools union of column and row rects"
	)

	strips.free_all()
	assert_false(strips.is_made())
	assert_eq(strips.copies.size(), 0)
	surfaces.release()


func test_watch_ground_preserves_steep_cache_on_scrub_and_caches_nodes() -> void:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass_meadow", "steep_cache", 29)
	_raise_cliff_quadrant(doc, 4.0)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {})
	map.add_child(terrain)

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	cm.forced = true
	terrain.add_child(cm)
	cm._watch_ground(0.0)
	_mark_top_baked(cm, 60.0)

	var initial_evals := cm.steep_evals
	var initial_cached := cm._chunk_steep.size()
	assert_gt(initial_evals, 0, "initial cold sync evaluates chunk steepness")
	assert_eq(initial_cached, terrain.chunk_cells().size(), "all chunks cached in _chunk_steep")
	assert_false(cm._nodes_dirty, "ground node cache is clean after sync")

	# Repeated steady-state _watch_ground frames keep node cache clean.
	for _f in 10:
		cm._watch_ground(0.016)
		assert_false(cm._nodes_dirty, "steady-state _watch_ground never dirties node cache")

	# Sun/atmosphere scrubs bump _paint_version and rebake windows, but NEVER wipe _chunk_steep.
	for elev: float in [24.0, 10.0, -3.0]:
		assert_true(surfaces.paint(map, {"sheet": "core", "mood": "summer", "elevation": elev}))
		cm._watch_ground(0.016)
		cm._watch_ground(GroundClipmap.SETTLE_S + 0.05)
		cm._levels[cm._top].valid = cm._levels[cm._top].target
		cm._sync_chunk_materials()
	assert_eq(cm._chunk_steep.size(), initial_cached, "sun scrub preserves _chunk_steep cache")
	assert_eq(cm.steep_evals, initial_evals, "sun scrub triggers 0 rect_min_normal_y calls")

	# Local height edit invalidates ONLY touched chunks, leaving untouched chunks cached.
	var tiny_rect := Rect2i(2, 2, 2, 2)
	terrain.ground_edited.emit(tiny_rect)
	assert_lt(cm._chunk_steep.size(), initial_cached, "local edit invalidates touched chunk")
	assert_gt(cm._chunk_steep.size(), 0, "local edit keeps untouched chunks cached")

	surfaces.release()


func test_authoring_mode_keeps_painted_clipmap_active_with_live_hole_and_contours() -> void:
	var saved_setting := GroundClipmapSetting.current
	GroundClipmapSetting.current = GroundClipmapSetting.DEFAULT

	var owner_script := GDScript.new()
	owner_script.source_code = (
		"extends Node3D\n"
		+ "var authoring_mode := true\n"
		+ "func setup_authoring() -> void:\n\tpass\n"
	)
	owner_script.reload()
	var game_map := Node3D.new()
	game_map.set_script(owner_script)
	add_child_autofree(game_map)

	var map := Node3D.new()
	map.name = "LevelMap"
	game_map.add_child(map)
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass_meadow", "auth_clip", 31)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {})
	map.add_child(terrain)

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	terrain.add_child(cm)
	assert_true(cm.has_override_target(), "Painted targets clipmap inside Authoring GameMap")
	assert_false(cm._suppressed(), "Painted-owned clipmap is NOT suppressed in Authoring")
	cm._process(0.016)
	assert_false(cm.is_queued_for_deletion(), "Painted clipmap stays alive in Authoring")

	# Ground detail Off still suppresses the clipmap in Authoring.
	GroundClipmapSetting.current = GroundClipmapSetting.OFF
	assert_true(cm._suppressed(), "GroundClipmapSetting.OFF still suppresses in Authoring")
	GroundClipmapSetting.current = GroundClipmapSetting.DEFAULT

	# Live contour overlay propagates cleanly to both combined and lean materials.
	_mark_top_baked(cm, 60.0)
	surfaces.set_contour_overlay(3, 2.0)
	assert_eq(
		int(surfaces.ground_material().get_shader_parameter(&"contour_overlay_mode")),
		3,
		"contour mode bound on combined clipmap material"
	)
	assert_eq(
		int(surfaces.ground_fast_material().get_shader_parameter(&"contour_overlay_mode")),
		3,
		"contour mode bound on lean clipmap material"
	)

	# Held stroke opens clip_hole immediately and defers patching until release.
	var target_chunk := terrain.get_chunk(Vector2i(-2, -2))
	assert_eq(target_chunk.material_override, surfaces.ground_fast_material(), "flat starts lean")
	terrain.stroke_held = true
	var edit_sample := doc.world_to_sample(Vector2(-15.0, -15.0))
	terrain.ground_edited.emit(Rect2i(roundi(edit_sample.x) - 2, roundi(edit_sample.y) - 2, 5, 5))
	assert_eq(
		target_chunk.material_override,
		surfaces.ground_material(),
		"held stroke drops touched chunk to combined live clip_hole immediately"
	)
	cm._tick_edit(1.0)
	assert_false(cm._patching, "clipmap never starts patching while terrain.stroke_held is true")

	terrain.stroke_held = false
	surfaces._rebuild_zone()
	surfaces.finish_zones()
	cm._tick_edit(GroundClipmap.EDIT_QUIET_S + 0.05)
	assert_true(cm._patching, "clipmap plans patch jobs once stroke releases and quiets")
	cm._end_patch()
	assert_eq(
		target_chunk.material_override,
		surfaces.ground_fast_material(),
		"chunk returns to lean once patch closes"
	)

	surfaces.release()
	GroundClipmapSetting.current = saved_setting


func test_ground_grid_shade_changed_opens_clip_hole_and_flat_bound_skips_steep_eval() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass_meadow", "grid_hole", 37)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, false, {})
	map.add_child(terrain)
	var derive := TerraCore.make_derive(doc)
	TerraCore.set_painted(derive, doc)
	derive.derive_full()
	var grid := GroundGrid.attach(terrain, derive)

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	cm.forced = true
	terrain.add_child(cm)
	_mark_top_baked(cm, 60.0)

	# Flat GroundGrid tiles resolve via O(1) 3x3 tile_span bound with 0 rect_min_normal_y calls.
	assert_eq(cm.steep_evals, 0, "flat GroundGrid tiles skip rect_min_normal_y via O(1) bound")
	assert_gt(cm.chunk_routing_stats()["lean"], 0, "flat GroundGrid tiles route to lean")

	# Mid-stroke GroundGrid.shade_changed opens clip_hole immediately without waiting for release.
	terrain.stroke_held = true
	var center_s := doc.world_to_sample(Vector2.ZERO)
	grid.shade_changed.emit(Rect2i(roundi(center_s.x) - 2, roundi(center_s.y) - 2, 5, 5), derive)
	assert_true(cm._has_dirty, "GroundGrid.shade_changed opens clip_hole immediately")
	var hole: Vector4 = surfaces.ground_material().get_shader_parameter("clip_hole")
	assert_lt(hole.x, hole.z, "clip_hole uniform active during held GroundGrid stroke")
	assert_gt(cm.chunk_routing_stats()["combined"], 0, "touched tile drops to combined mid-stroke")

	# Pouring waterfall reveal opens clip_hole over reveal disc.
	cm._clear_edit()
	assert_false(cm._has_dirty)
	grid.pour_changed.emit(true, Vector2(3.0, -3.0), 2.0)
	assert_true(cm._has_dirty, "GroundGrid.pour_changed opens clip_hole over reveal disc")

	# Live held water stroke wet-shore apron: prime_wet() (empty rect) leaves clip_hole closed,
	# while dirty GroundGrid.upload_wet(rect, derive) emits wet_changed and opens clip_hole.
	cm._clear_edit()
	assert_false(cm._has_dirty, "clip_hole closed before prime_wet")
	grid.prime_wet(derive)
	assert_false(cm._has_dirty, "prime_wet(empty rect) does not falsely open clip_hole")
	var wet_emitted: Array[Rect2i] = []
	grid.wet_changed.connect(func(r: Rect2i) -> void: wet_emitted.append(r))
	var wet_rect := Rect2i(roundi(center_s.x) - 2, roundi(center_s.y) - 2, 5, 5)
	assert_gt(grid.upload_wet(wet_rect, derive), 0, "upload_wet uploads dirty wet tile layers")
	assert_eq(wet_emitted, [wet_rect] as Array[Rect2i], "upload_wet emits wet_changed(rect)")
	assert_true(cm._has_dirty, "wet_changed opens clip_hole immediately for non-carving water")
	assert_gt(
		cm.chunk_routing_stats()["combined"], 0, "wet-shore tile drops to combined mid-stroke"
	)

	# Height snapshot isolation: GroundClipmapStrips.snapshot_heights() detaches from doc.heights
	# so in-place native TerraDerive.write_doc("H2", ..., doc.heights) never races worker reads.
	_raise_cliff_quadrant(doc, 4.0)
	var snap := GroundClipmapStrips.snapshot_heights(doc)
	var cliff_idx := (doc.samples_z() / 2 + 6) * doc.samples_x() + (doc.samples_x() / 2 + 6)
	assert_almost_eq(snap[cliff_idx], 4.0, 1e-4, "snapshot captures raised cliff height")
	derive.write_doc("H2", Rect2i(0, 0, doc.samples_x(), doc.samples_z()), doc.heights)
	assert_almost_eq(doc.heights[cliff_idx], 0.0, 1e-4, "native write_doc mutated doc.heights")
	assert_almost_eq(
		snap[cliff_idx], 4.0, 1e-4, "detached worker snapshot stays isolated from in-place writes"
	)

	terrain.stroke_held = false
	surfaces.release()


func test_plan_pure_helpers_cover_eviction_and_lean_band() -> void:
	var lv0 := {
		"unused_s": 0.5,
		"valid": Rect2i(-4, -4, 8, 8),
		"target": Rect2i(-4, -4, 8, 8),
		"is_static": false
	}
	var lv1 := {
		"unused_s": 2.0,
		"valid": Rect2i(-4, -4, 8, 8),
		"target": Rect2i(-4, -4, 8, 8),
		"is_static": false
	}
	var lv4 := {
		"unused_s": 0.0,
		"valid": Rect2i(-4, -4, 8, 8),
		"target": Rect2i(-4, -4, 8, 8),
		"is_static": true
	}
	var levels: Array = [lv0, lv1, null, null, lv4, null, null]
	assert_eq(
		GroundClipmapPlan.pick_eviction(levels, PackedInt32Array([0, 4]), 0),
		1,
		"evicts highest unused_s non-wanted level"
	)
	assert_true(
		GroundClipmapPlan.view_allows_lean(
			60.0, 1, 4, GroundClipmap.LEAN_NEAR_PX_PER_M, GroundClipmap.LEAN_FAR_FACTOR
		),
		"mid-zoom density allows lean"
	)
	assert_false(
		GroundClipmapPlan.view_allows_lean(
			GroundClipmap.LEAN_NEAR_PX_PER_M + 5.0,
			0,
			4,
			GroundClipmap.LEAN_NEAR_PX_PER_M,
			GroundClipmap.LEAN_FAR_FACTOR
		),
		"near close-up disables lean"
	)
	var bounds := Rect2(-50.0, -50.0, 100.0, 100.0)
	assert_true(
		GroundClipmapPlan.chunk_covered(levels, 0, 4, Rect2(-5.0, -5.0, 10.0, 10.0), bounds),
		"static top level covers center chunk"
	)
	var rects: Array[Rect2] = [
		Rect2(80.0, 80.0, 16.0, 16.0),
		Rect2(-4.0, -4.0, 16.0, 16.0),
		Rect2(20.0, 20.0, 16.0, 16.0),
	]
	var order: Array[int] = [0, 1, 2]
	GroundClipmapPlan.order_by_focus(order, rects, Vector2.ZERO)
	assert_eq(order, [1, 2, 0] as Array[int], "order_by_focus puts nearest camera tiles first")

	# Worker-thread steepness task matches TerrainMeshBuilder.rect_min_normal_y bit-for-bit.
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass_meadow", "wsteep", 43)
	_raise_cliff_quadrant(doc, 4.0)
	var flat_r := Rect2(-18.0, -18.0, 10.0, 10.0)
	var cliff_r := Rect2(0.0, 0.0, 10.0, 10.0)
	var cfg := {
		"dims": Vector2i(doc.samples_x(), doc.samples_z()),
		"step": doc.sample_step(),
		"half": doc.extent_m() * 0.5,
		"span": TerrainMeshBuilder.NORMAL_SPAN,
		"eps": TerrainMeshBuilder.EDGE_EPSILON_SAMPLES,
	}
	var job := GroundClipmapPlan.start_steep_task(
		TerrainMeshBuilder.collision_heights(doc),
		cfg,
		["flat", "cliff"],
		[flat_r, cliff_r] as Array[Rect2],
		1
	)
	var dest := {}
	assert_eq(
		GroundClipmapPlan.poll_steep_task(job, true, 1, dest), 2, "worker task populates both keys"
	)
	assert_true(job.is_empty(), "completed job state cleared")
	assert_almost_eq(
		float(dest["flat"]),
		TerrainMeshBuilder.rect_min_normal_y(doc, flat_r),
		1e-6,
		"flat tile matches rect_min_normal_y"
	)
	assert_almost_eq(
		float(dest["cliff"]),
		TerrainMeshBuilder.rect_min_normal_y(doc, cliff_r),
		1e-6,
		"cliff tile matches rect_min_normal_y"
	)
	# Stale generation is silently discarded without poisoning the cache.
	var stale := GroundClipmapPlan.start_steep_task(
		TerrainMeshBuilder.collision_heights(doc), cfg, ["stale"], [flat_r] as Array[Rect2], 1
	)
	assert_eq(
		GroundClipmapPlan.poll_steep_task(stale, true, 2, dest),
		0,
		"stale generation writes 0 entries"
	)
	assert_false(dest.has("stale"), "stale worker result never written to cache")


func test_stale_steep_worker_discard_redirties_chunk_routing_without_stalling() -> void:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass_meadow", "stale_redirty", 47)
	_raise_cliff_quadrant(doc, 4.0)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {})
	map.add_child(terrain)

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	cm.forced = true
	terrain.add_child(cm)
	cm._ensure_nodes()
	cm._chunk_steep.clear()

	# Dispatch a worker steepness job, then bump _steep_gen while it is in flight (concurrent edit).
	var all_idx: Array[int] = []
	for i in cm._node_keys.size():
		all_idx.append(i)
	cm._steep_job = GroundClipmapStrips.start_steep_task(
		terrain, cm._node_keys, cm._node_rects, all_idx, cm._steep_gen
	)
	assert_false(cm._steep_job.is_empty(), "worker steepness job dispatched")
	cm._steep_gen += 1
	cm._chunks_dirty = false
	var evals_before := cm.steep_evals
	cm._poll_steep_task(true)
	assert_true(cm._steep_job.is_empty(), "stale worker job joined and cleared")
	assert_eq(cm.steep_evals, evals_before, "stale worker result does not advance steep_evals")
	assert_true(cm._chunk_steep.is_empty(), "stale worker result does not populate _chunk_steep")
	assert_true(
		cm._chunks_dirty,
		"stale worker discard re-marks _chunks_dirty so lean routing re-dispatches"
	)

	surfaces.release()
