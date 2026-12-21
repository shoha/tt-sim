extends GutTest

## Painted-native GroundClipmap unit tests: shader contracts (bake, combined, lean + O(1) 255-token
## grid), TerrainMeshBuilder.rect_min_normal_y steepness detection, per-chunk lean vs combined
## routing (flat vs steep cliffs, coverage, edit-hole partial fallback & recovery, zoom band),
## PainterSurfaces._ground_fast uniform mirroring, and live Painted <-> Classic toggle compatibility
## with P0's Classic gate.

const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}
const GROUND_BAKE := "res://painter/shaders/painter_ground_bake.gdshader"
const GROUND_CLIP := "res://painter/shaders/painter_ground_clip.gdshader"
const GROUND_CLIP_FAST := "res://painter/shaders/painter_ground_clip_fast.gdshader"


func _uniform_names(shader_path: String) -> PackedStringArray:
	var sh := load(shader_path) as Shader
	var out := PackedStringArray()
	if sh == null:
		return out
	for u: Dictionary in sh.get_shader_uniform_list():
		out.append(String(u.name))
	return out


## Raises a steep plateau in the positive-X / positive-Z quadrant of `doc` so chunks there cross
## below GroundClipmap.LEAN_STEEP_COS while the negative-X / negative-Z quadrant remains flat.
func _raise_cliff_quadrant(doc: MapDocument, height_m: float = 4.0) -> void:
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var heights := doc.heights
	for z in range(sz / 2 + 6, sz - 4):
		for x in range(sx / 2 + 6, sx - 4):
			heights[z * sx + x] = height_m
	doc.heights = heights


## Marks static top level as fully baked on `cm` so headless tests can exercise per-chunk routing
## without a GPU renderer.
func _mark_top_level_baked(cm: GroundClipmap, px_per_m: float = 60.0) -> void:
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


func test_painted_clipmap_shaders_compile_and_expose_expected_uniforms() -> void:
	for path: String in [GROUND_BAKE, GROUND_CLIP, GROUND_CLIP_FAST]:
		var sh := load(path) as Shader
		assert_not_null(sh, "%s loads" % path)
		assert_true(sh.get_rid().is_valid(), "%s compiles" % path)

	var bake_u := _uniform_names(GROUND_BAKE)
	assert_true(bake_u.has("bake_pass"), "bake shader exposes bake_pass")

	var clip_u := _uniform_names(GROUND_CLIP)
	for need: String in [
		"clip_a0",
		"clip_b4",
		"clip_valid",
		"clip_info",
		"clip_hole",
		"tok_grid",
		"tok_data",
		"tok_grid_present",
	]:
		assert_true(clip_u.has(need), "combined clip shader exposes %s" % need)

	var fast_u := _uniform_names(GROUND_CLIP_FAST)
	for need: String in [
		"clip_a0",
		"clip_b4",
		"clip_valid",
		"clip_info",
		"tok_grid",
		"tok_data",
		"tok_grid_present",
	]:
		assert_true(fast_u.has(need), "lean clip shader exposes %s" % need)
	assert_false(fast_u.has("brushes"), "lean clip shader strips static brush array")
	assert_false(fast_u.has("zone_map"), "lean clip shader strips static zone_map")
	assert_false(fast_u.has("path_map"), "lean clip shader strips static path_map")
	assert_false(fast_u.has("g_lit"), "lean clip shader strips static g_lit palette")

	var warmed := PainterWarmup.base_shaders()
	assert_true(warmed.has(GROUND_BAKE), "warmup covers painted ground bake")
	assert_true(warmed.has(GROUND_CLIP), "warmup covers combined clip")
	assert_true(warmed.has(GROUND_CLIP_FAST), "warmup covers lean clip")


func test_rect_min_normal_y_distinguishes_flat_and_steep_terrain() -> void:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass_meadow", "steep", 7)
	assert_almost_eq(
		TerrainMeshBuilder.rect_min_normal_y(doc, Rect2(-18.0, -18.0, 10.0, 10.0)),
		1.0,
		1e-4,
		"flat terrain has min_normal_y == 1.0"
	)
	_raise_cliff_quadrant(doc, 4.0)
	var flat_ny := TerrainMeshBuilder.rect_min_normal_y(doc, Rect2(-18.0, -18.0, 10.0, 10.0))
	var cliff_ny := TerrainMeshBuilder.rect_min_normal_y(doc, Rect2(0.0, 0.0, 10.0, 10.0))
	assert_almost_eq(flat_ny, 1.0, 1e-4, "unaffected quadrant stays flat")
	assert_lt(cliff_ny, GroundClipmap.LEAN_STEEP_COS, "cliff quadrant drops below LEAN_STEEP_COS")


func test_per_chunk_lean_routing_handles_cliffs_coverage_holes_and_zoom_band() -> void:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass_meadow", "routing", 11)
	_raise_cliff_quadrant(doc, 4.0)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}, true)
	map.add_child(terrain)

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	cm.forced = true
	terrain.add_child(cm)
	assert_true(cm.has_override_target(), "Painted owns attached GroundClipmap")
	assert_eq(
		surfaces.ground_material().shader.resource_path,
		GROUND_CLIP,
		"combined clip shader bound on primary ground material"
	)

	# Before levels are baked, zero chunks may take the lean shader.
	cm._sync_chunk_materials()
	var before := cm.chunk_routing_stats()
	assert_eq(before["lean"], 0, "unbaked map routes 0 chunks to lean")
	assert_gt(before["combined"], 0, "unbaked map keeps all chunks on combined")

	# Once covered by static top level, flat chunks switch to lean while steep cliff chunks stay
	# on combined.
	_mark_top_level_baked(cm, 60.0)
	var flat_chunk := terrain.get_chunk(Vector2i(-2, -2))
	var cliff_chunk := terrain.get_chunk(Vector2i(0, 0))
	assert_not_null(flat_chunk)
	assert_not_null(cliff_chunk)
	assert_eq(
		flat_chunk.material_override,
		surfaces.ground_fast_material(),
		"flat settled chunk uses lean clipmap material"
	)
	assert_eq(
		cliff_chunk.material_override,
		surfaces.ground_material(),
		"steep cliff chunk stays on combined fallback material"
	)
	var settled := cm.chunk_routing_stats()
	assert_gt(settled["lean"], 0, "flat chunks active on lean")
	assert_gt(settled["combined"], 0, "cliff chunks kept on combined")

	# Opening an edit hole over flat_chunk drops ONLY touched chunks to combined; untouched flat
	# chunks keep lean.
	var hole_rect := Rect2(-16.0, -16.0, 2.0, 2.0)
	cm._mark(hole_rect)
	assert_eq(
		flat_chunk.material_override,
		surfaces.ground_material(),
		"chunk intersecting clip_hole drops to combined immediately"
	)
	var other_flat := terrain.get_chunk(Vector2i(-2, 0))
	assert_not_null(other_flat)
	assert_eq(
		other_flat.material_override,
		surfaces.ground_fast_material(),
		"untouched flat chunk stays on lean during local edit"
	)

	# Closing the edit patch restores flat_chunk back to lean.
	cm._end_patch()
	assert_eq(
		flat_chunk.material_override,
		surfaces.ground_fast_material(),
		"flat chunk returns to lean after patch closes"
	)

	# Close zoom (Eye View / past clip_near) and far zoom drop all chunks back to combined.
	cm._px_per_m = GroundClipmap.LEAN_NEAR_PX_PER_M + 20.0
	cm._sync_chunk_materials()
	assert_eq(cm.chunk_routing_stats()["lean"], 0, "close zoom past clip_near uses combined")
	cm._px_per_m = 60.0
	cm._sync_chunk_materials()
	assert_gt(cm.chunk_routing_stats()["lean"], 0, "mid zoom restores lean")

	# Toggling fast_read = false or read = false restores combined / plain cleanly.
	cm.fast_read = false
	assert_eq(cm.chunk_routing_stats()["lean"], 0, "fast_read=false disables lean routing")
	cm.fast_read = true
	assert_gt(cm.chunk_routing_stats()["lean"], 0, "fast_read=true re-enables lean routing")
	cm.read = false
	assert_eq(cm.chunk_routing_stats()["lean"], 0, "read=false restores all chunks off lean")
	assert_eq(
		surfaces.ground_material().shader.resource_path,
		PainterSurfaces.GROUND_SHADER,
		"read=false restores plain live ground shader"
	)
	surfaces.release()


func test_painted_fast_material_mirrors_dynamic_and_token_grid_uniforms() -> void:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass_meadow", "mirror", 19)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}, true)
	map.add_child(terrain)

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	surfaces.occlusion().call("rebuild")
	var ground := surfaces.ground_material()
	var fast := surfaces.ground_fast_material()
	assert_not_null(fast, "ground_fast_material created with ground_material")
	assert_true(fast in surfaces.ground_materials(), "ground_fast is in ground_materials()")
	assert_eq(
		surfaces.siblings().size(), 3, "siblings() stays length 3 for sibling parity contract"
	)

	var skip := PackedStringArray(
		[
			"clip_a0",
			"clip_a1",
			"clip_a2",
			"clip_a3",
			"clip_a4",
			"clip_b0",
			"clip_b1",
			"clip_b2",
			"clip_b3",
			"clip_b4",
			"clip_valid",
			"clip_info",
			"clip_hole",
			"clip_d0",
			"clip_top"
		]
	)
	for u: Dictionary in fast.shader.get_shader_uniform_list():
		var key := StringName(u["name"])
		if skip.has(String(key)):
			continue
		var want: Variant = ground.get_shader_parameter(key)
		var have: Variant = fast.get_shader_parameter(key)
		var same: bool = is_same(want, have) if want is Object or have is Object else want == have
		assert_true(same, "lean material mirrors uniform %s" % key)
	surfaces.release()


func test_live_painted_classic_toggle_keeps_single_clipmap_and_classic_gate() -> void:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass_meadow", "toggle", 23)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}, true)
	map.add_child(terrain)

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	terrain.add_child(cm)
	assert_true(cm.has_override_target(), "Painted owns clipmap")
	assert_false(
		cm._suppressed(),
		"Painted-owned clipmap is NOT suppressed while terrain.is_painted_ground() is true"
	)

	# Mirrors LevelEnvironmentManager._apply_render_style: _sync_classic_gate(true) runs right after
	# _publish_painted(state) and must keep the Painted-owned clipmap alive.
	terrain.set_painted_only(true)
	assert_eq(GroundClipmap.of(terrain), cm, "set_painted_only(true) keeps Painted-owned clipmap")
	assert_true(cm.has_override_target(), "clipmap keeps Painted override target")

	# Toggle Painted -> Classic: PainterSurfaces.release() clears target, then set_painted_only(false)
	# materializes Classic ground layers reusing the same GroundClipmap node (0 dual allocation).
	surfaces.release()
	assert_false(cm.has_override_target(), "release() restores clipmap to Classic target")
	assert_eq(
		surfaces.ground_material().shader.resource_path,
		PainterSurfaces.GROUND_SHADER,
		"release() restores plain shader on Painted material"
	)
	terrain.set_painted_only(false)
	assert_false(terrain.is_painted_ground(), "terrain entered Classic mode")
	assert_eq(GroundClipmap.of(terrain), cm, "Classic reuses existing clipmap node")
	assert_gt(terrain.ground_layers().size(), 0, "Classic ground layers lazily built")

	# Toggle Classic -> Painted: PainterSurfaces.paint() retargets the SAME clipmap, then
	# set_painted_only(true) releases Classic layers while keeping the Painted clipmap.
	assert_true(surfaces.paint(map, STATE))
	terrain.set_painted_only(true)
	assert_eq(GroundClipmap.of(terrain), cm, "Painted reuses single clipmap on toggle back")
	assert_true(cm.has_override_target(), "clipmap retargeted onto Painted")
	assert_eq(
		terrain.ground_layers().size(), 0, "Classic layers released on toggle back to Painted"
	)

	# Final release with terrain still painted_only marks Classic clipmap suppressed cleanly.
	surfaces.release()
	assert_true(
		cm._suppressed(),
		"released clipmap without override target is suppressed under painted_only terrain"
	)


func test_clipmap_version_tracks_room_cut_and_sun_without_gpu_readback() -> void:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass_meadow", "ver", 29)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}, true)
	map.add_child(terrain)

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var saved_cut := RoomView.last_cut
	var saved_sun := FoliageLight.last_sun

	var v0: Array = surfaces._clipmap_version()
	RoomView.last_cut = Vector4(3.0, 2.5, 1.0, 0.0)
	var v1: Array = surfaces._clipmap_version()
	assert_ne(v0, v1, "room_cut change invalidates Painted clipmap version")

	FoliageLight.last_sun = Vector4(0.6, 0.5, -0.6, 1.0)
	var v2: Array = surfaces._clipmap_version()
	assert_ne(v1, v2, "sun direction change invalidates Painted clipmap version")

	# MUST-FIX #1: LightPoolField.published["on"] toggling while is_active() stays true
	# (e.g. placing the first torch or extinguishing the last light in an enclosed dungeon).
	var field := LightPoolField.shared()
	var saved_active := field.is_active()
	var saved_published := field.published.duplicate(true)
	field.set_active(true)
	field.published = {"on": false, "rect": Vector4.ZERO}
	var v_off: Array = surfaces._clipmap_version()
	assert_true(field.is_active(), "enclosed field active with 0 lights")
	field.published = {"on": true, "rect": Vector4(0.0, 0.0, 0.1, 0.1)}
	var v_on: Array = surfaces._clipmap_version()
	assert_ne(
		v_off,
		v_on,
		"published['on'] toggle invalidates clipmap version while is_active() stays true"
	)
	field.published = saved_published
	field.set_active(saved_active)

	# _clipmap_busy() must also wait for deferred/dirty zone work before patching strips.
	surfaces._zone_waiting = false
	surfaces._zone_dirty = Rect2i()
	assert_false(surfaces._clipmap_busy(), "idle surfaces report not busy")
	surfaces._zone_waiting = true
	assert_true(surfaces._clipmap_busy(), "_zone_waiting reports busy")
	surfaces._zone_waiting = false
	surfaces._zone_dirty = Rect2i(0, 0, 2, 2)
	assert_true(surfaces._clipmap_busy(), "pending _zone_dirty rect reports busy")
	surfaces._zone_dirty = Rect2i()

	RoomView.last_cut = saved_cut
	FoliageLight.last_sun = saved_sun
	surfaces.release()


func test_settle_flushes_empty_clip_valid_immediately_without_stale_windows() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(800, 600)
	vp.own_world_3d = true
	add_child_autofree(vp)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 16.0
	cam.position = Vector3(0.0, 20.0, 20.0)
	cam.look_at_from_position(Vector3(0.0, 20.0, 20.0), Vector3.ZERO)
	cam.current = true
	vp.add_child(cam)

	var map := Node3D.new()
	map.name = "LevelMap"
	vp.add_child(map)
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass_meadow", "settle", 31)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}, true)
	map.add_child(terrain)

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	cm.forced = true
	terrain.add_child(cm)
	cm._watch_ground(0.0)
	_mark_top_level_baked(cm, 60.0)
	var valid_before: PackedVector4Array = surfaces.ground_material().get_shader_parameter(
		"clip_valid"
	)
	assert_lt(
		valid_before[cm._top].x,
		valid_before[cm._top].z,
		"top level clip_valid is non-empty before invalidation"
	)
	assert_gt(cm.chunk_routing_stats()["lean"], 0, "flat chunks use lean before invalidation")

	# Whole-ground invalidation (e.g. sun/mood slider drag): on frame 0 while _settle > 0.0,
	# _process() must flush _bind_dirty immediately so combined does not read stale windows.
	surfaces._paint_version += 1
	cm._process(0.016)
	assert_gt(cm._settle, 0.0, "still in settle debounce window")
	assert_false(cm._bind_dirty, "_bind_dirty flushed immediately during settle")
	var valid_after: PackedVector4Array = surfaces.ground_material().get_shader_parameter(
		"clip_valid"
	)
	assert_gt(
		valid_after[cm._top].x,
		valid_after[cm._top].z,
		"clip_valid cleared to empty sentinel on frame 0 during settle"
	)
	assert_eq(cm.chunk_routing_stats()["lean"], 0, "chunks drop off lean immediately during settle")
	surfaces.release()


func test_view_px_per_m_scales_linearly_with_terrain_scale() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(1000, 1000)
	vp.own_world_3d = true
	add_child_autofree(vp)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 20.0
	cam.position = Vector3(0.0, 20.0, 20.0)
	cam.look_at_from_position(Vector3(0.0, 20.0, 20.0), Vector3.ZERO)
	cam.current = true
	vp.add_child(cam)

	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass_meadow", "scale", 37)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}, true)
	vp.add_child(terrain)
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	cm.forced = true
	terrain.add_child(cm)

	terrain.scale = Vector3.ONE
	assert_true(cm._view(), "_view succeeds at scale 1.0")
	var px_1 := cm._px_per_m
	assert_gt(px_1, 10.0, "positive px/m at scale 1.0")

	terrain.scale = Vector3(2.0, 2.0, 2.0)
	assert_true(cm._view(), "_view succeeds at scale 2.0")
	assert_almost_eq(
		cm._px_per_m, px_1 * 2.0, px_1 * 0.02, "_px_per_m doubles when map_scale is 2.0"
	)

	terrain.scale = Vector3(0.5, 0.5, 0.5)
	assert_true(cm._view(), "_view succeeds at scale 0.5")
	assert_almost_eq(
		cm._px_per_m, px_1 * 0.5, px_1 * 0.02, "_px_per_m halves when map_scale is 0.5"
	)


func test_view_allows_lean_gates_level_cap_and_retarget_marks_chunks_dirty() -> void:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass_meadow", "cap", 41)
	var root := Node3D.new()
	add_child_autofree(root)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}, true)
	root.add_child(terrain)
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	cm.forced = true
	terrain.add_child(cm)

	# View wants L0 (160 px/m) while GroundClipmapSetting capped _finest to L2 -> 2 octaves coarse:
	# _view_allows_lean() must return false so combined falls back to live instead of blurring.
	cm._top = 4
	cm._px_per_m = 160.0
	cm._finest = 2
	assert_false(cm._view_allows_lean(), "lean disabled when level cap forces _finest > wanted + 1")
	cm._finest = 1
	assert_true(
		cm._view_allows_lean(), "lean allowed when _finest is within 1 octave of wanted level"
	)

	# _retarget() must mark _chunks_dirty when target shifts even if valid stays empty.
	var lv := cm._make_level(1)
	lv.is_static = false
	lv.target = Rect2i(0, 0, 8, 8)
	lv.valid = Rect2i()
	cm._levels[1] = lv
	cm._focus = Vector2(20.0, 20.0)
	cm._chunks_dirty = false
	cm._retarget()
	assert_true(cm._chunks_dirty, "_retarget marks _chunks_dirty when level target moves")


func test_per_chunk_lean_routing_works_on_displaced_ground_grid_tiles() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := NewMap.create(
		100, "temperate_forest_summer_s1", 7, PaletteLibrary.DEFAULT_ROOT, StartingLandform.GORGE
	)
	var loader := MapSourceLoader.new(get_tree())
	loader.painted_only = true
	var root := await loader.build_async("", doc)
	add_child_autofree(root)
	var terrain := root.get_node("AuthoredTerrain") as AuthoredTerrain
	assert_not_null(terrain.ground_grid, "Gorge map draws through GroundGrid")
	if terrain.ground_grid == null:
		return

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(root, STATE))
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	cm.forced = true
	terrain.add_child(cm)
	_mark_top_level_baked(cm, 60.0)
	var stats := cm.chunk_routing_stats()
	assert_gt(stats["total"], 0, "GroundGrid exposes tiles to GroundClipmap")
	assert_gt(stats["lean"], 0, "flat plateau GroundGrid tiles route to lean")
	assert_gt(stats["combined"], 0, "steep gorge GroundGrid tiles stay on combined")
	surfaces.release()


func test_painted_clipmap_routes_terrain_hole_chunks_to_combined_and_never_lean() -> void:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass_meadow", "hole_clip", 23)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}, true)
	map.add_child(terrain)

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	cm.forced = true
	terrain.add_child(cm)
	_mark_top_level_baked(cm, 60.0)

	# Flat map with no holes: every chunk takes lean.
	var initial := cm.chunk_routing_stats()
	assert_eq(initial["combined"], 0, "flat hole-free map routes 0 chunks to combined")
	assert_gt(initial["lean"], 0, "flat hole-free map routes all chunks to lean")

	# Cut a terrain hole strictly inside chunk (-2, -2) (around world (-15, -15), away from
	# neighboring chunk borders past LEAN_TERRAIN_HOLE_PAD_M = 1.0 m).
	var hole_sample := doc.world_to_sample(Vector2(-15.0, -15.0))
	var hx := roundi(hole_sample.x)
	var hz := roundi(hole_sample.y)
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			doc.set_hole(hx + dx, hz + dz, true)
	terrain.ground_edited.emit(Rect2i(hx - 2, hz - 2, 5, 5))
	cm._end_patch()

	var hole_chunk := terrain.get_chunk(Vector2i(-2, -2))
	var far_chunk := terrain.get_chunk(Vector2i(1, 1))
	assert_not_null(hole_chunk)
	assert_not_null(far_chunk)
	assert_eq(
		hole_chunk.material_override,
		surfaces.ground_material(),
		"chunk bearing a terrain hole stays on combined (never lean)"
	)
	assert_eq(
		far_chunk.material_override,
		surfaces.ground_fast_material(),
		"unaffected flat chunk stays on lean"
	)

	# Restoring solid ground returns the chunk to lean once re-synced.
	for dz in range(-2, 3):
		for dx in range(-2, 3):
			doc.set_hole(hx + dx, hz + dz, false)
	terrain.ground_edited.emit(Rect2i(hx - 2, hz - 2, 5, 5))
	cm._end_patch()
	assert_eq(
		hole_chunk.material_override,
		surfaces.ground_fast_material(),
		"chunk returns to lean after terrain hole is restored"
	)

	# Verify shader contracts: both lean & combined inherit ground_grid NaN hole collapse,
	# and combined gates baked clipmap sampling on alpha so rim taps never bleed dark hole texels.
	var body_src := FileAccess.get_file_as_string(
		"res://painter/shaders/painter_ground_body.gdshaderinc"
	)
	assert_string_contains(
		body_src,
		"clip_a.a >= clip_w * 0.99",
		"combined clipmap shader falls back to live shading on baked hole-rim alpha bleed"
	)
	var grid_src := FileAccess.get_file_as_string("res://shaders/ground_grid.gdshaderinc")
	assert_string_contains(
		grid_src, "vc.a > 0.5", "ground_grid NaN collapse applies to both lean and combined"
	)
	assert_string_contains(grid_src, "textureSize(grid_h2, 0)", "ground_grid guards grid_h2 bounds")
	surfaces.release()
