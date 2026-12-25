extends GutTest

## Overview shadow-cascade budget and quantized weather heightfield collision:
##   1. WeatherRenderer quantized-snap heightfield collision (UPDATE_MODE_WHEN_MOVED,
##      follow_camera_enabled = false, RESOLUTION_256, PROBE_CULL_MASK, >= 12 m XZ snap,
##      >= 4 m Y snap, mark_collision_dirty()) -> zero per-frame depth passes during normal pan.
##   2. ShadowCascades & LevelEnvironmentManager overview cascade scaling on large maps (>= 250 m)
##      with 6% hysteresis at 95 m (2-split unblended) and 140 m (single orthogonal), tightened
##      overview shadow distance cap, EyeView reset, and untouched table/small-map defaults.
##   3. PainterTreeFast & PainterTreeImpostor overview shadow-caster gating (>= 140 m discard-free
##      crown twins + bush drop; >= 220 m solitary-cell thinning; visible=false leak guard).

const OAK := "temperate_forest_summer_s1/Tree_Oak_v0"
const BUSH := "temperate_forest_summer_s1/Bush_Bush_v0_temperate_forest"
const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}
const MAP_512 := AABB(Vector3(-256.0, -3.0, -256.0), Vector3(512.0, 22.0, 512.0))
const MAP_200 := AABB(Vector3(-100.0, 0.0, -100.0), Vector3(200.0, 12.0, 200.0))

var _saved_cascades: int = ShadowCascades.DEFAULT


func before_each() -> void:
	_saved_cascades = ShadowCascades.current
	ShadowCascades.current = ShadowCascades.BLENDED
	PainterSheet.clear_cache()
	PainterTreeImpostor.clear_cache()


func after_each() -> void:
	ShadowCascades.current = _saved_cascades
	WeatherRenderer.reset_surface_global()
	FoliageLight.last_sun = PainterStateReset.LAST_SUN_FRESH


func _make_weather(cam_size: float = 40.0) -> Array:
	var vp := Node3D.new()
	add_child_autofree(vp)
	var holder := Node3D.new()
	vp.add_child(holder)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = cam_size
	holder.add_child(cam)
	var env_mgr := LevelEnvironmentManager.new()
	var weather := WeatherRenderer.new()
	vp.add_child(weather)
	weather.setup(cam, env_mgr)
	weather.apply_weather({"rain_intensity": 0.8})
	if weather._collision_due_frame >= 0:
		weather._collision_due_frame = Engine.get_frames_drawn()
	weather._add_rain_collision_when_due()
	return [holder, cam, weather]


func _make_ortho_camera(zoom_m: float) -> Camera3D:
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = zoom_m
	# Match tabletop isometric pitch (~35 deg) backed off proportionally to camera.size.
	var offset := Vector3(1.0, 1.0, 1.0).normalized() * (zoom_m * 1.45)
	cam.position = offset
	add_child_autofree(cam)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	return cam


func _make_tree_rows(pts: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for p: Vector2 in pts:
		out.append_array(PackedFloat32Array([p.x, 0.0, p.y, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]))
	return out


func _synthetic_impostor_record(species: String) -> Dictionary:
	var px := PainterTreeImpostorBake.ATLAS_PX
	return {
		"species": species,
		"bare": false,
		"atlas_a": Image.create(px, px, false, Image.FORMAT_RGBA8),
		"atlas_b": Image.create(px, px, false, Image.FORMAT_RGBA8),
		"aabb": AABB(Vector3(-3, 0, -3), Vector3(6, 10, 6)),
		"center": Vector3(0, 5, 0),
		"radius": 6.5,
		"bake_ms": 1.0,
	}


# =============================================================================
# 1. WeatherRenderer Quantized Heightfield Collision
# =============================================================================


func test_weather_heightfield_disables_per_frame_follow_and_masks_scatter() -> void:
	var made := _make_weather(40.0)
	var weather: WeatherRenderer = made[2]
	var col := weather.rain_collision()
	assert_not_null(col)
	assert_false(col.follow_camera_enabled, "follow_camera_enabled off (no per-frame depth pass)")
	assert_eq(col.update_mode, GPUParticlesCollisionHeightField3D.UPDATE_MODE_WHEN_MOVED)
	assert_eq(col.resolution, GPUParticlesCollisionHeightField3D.RESOLUTION_256)
	assert_eq(col.heightfield_mask, LevelEnvironmentManager.PROBE_CULL_MASK)
	assert_eq(
		col.heightfield_mask & LevelEnvironmentManager.SCATTER_RENDER_LAYER,
		0,
		"scatter/grass layer excluded from rain depth pass"
	)
	assert_ne(
		col.heightfield_mask & 1,
		0,
		"layer 1 (terrain, buildings, roofs, bridges, GLB maps) remains in rain depth pass"
	)


func test_weather_heightfield_quantized_pan_snap_and_dirty_invalidation() -> void:
	var made := _make_weather(40.0)
	var holder: Node3D = made[0]
	var weather: WeatherRenderer = made[2]
	var col := weather.rain_collision()
	weather.set_ground_height_fn(func(_xz: Vector2) -> float: return 2.0)

	# Initial position snaps onto the 12 m grid once.
	holder.position = Vector3(1.0, 0.0, -2.0)
	weather._update_emitter_positions()
	assert_eq(weather.collision_snap_count, 1, "first update snaps once")
	assert_eq(col.global_position, Vector3(0.0, 2.0, 0.0), "snapped to nearest 12 m grid cell")

	# Smooth camera pan across 22 frames within < 12 m of snapped center: ZERO re-snaps!
	for step in range(1, 23):
		holder.position = Vector3(float(step) * 0.5, 0.0, float(step) * 0.25)
		weather._update_emitter_positions()
	assert_eq(
		weather.collision_snap_count,
		1,
		"sub-12 m panning across 22 frames triggers 0 extra heightfield depth passes"
	)
	assert_eq(col.global_position, Vector3(0.0, 2.0, 0.0), "heightfield stayed still during pan")

	# Crossing >= 12 m triggers one quantized snap to X = 12 m.
	holder.position = Vector3(12.2, 0.0, 5.5)
	weather._update_emitter_positions()
	assert_eq(weather.collision_snap_count, 2, "crossing 12 m triggers exactly one re-snap")
	assert_eq(col.global_position, Vector3(12.0, 2.0, 0.0), "snapped to 12 m integer grid")

	# Gentle ground variation < 4 m does not re-snap; climbing a >= 4 m hill does.
	weather.set_ground_height_fn(func(_xz: Vector2) -> float: return 5.0)
	weather._update_emitter_positions()
	assert_eq(weather.collision_snap_count, 2, "< 4 m elevation shift does not re-snap")
	weather.set_ground_height_fn(func(_xz: Vector2) -> float: return 8.0)
	weather._update_emitter_positions()
	assert_eq(weather.collision_snap_count, 3, ">= 4 m hill triggers vertical re-snap")
	assert_almost_eq(col.global_position.y, 8.0, 1e-4)

	# Terrain/building edit invalidation forces one recapture even without camera movement.
	weather.mark_collision_dirty()
	weather._update_emitter_positions()
	assert_eq(weather.collision_snap_count, 4, "mark_collision_dirty forces one-shot recapture")
	weather._update_emitter_positions()
	assert_eq(weather.collision_snap_count, 4, "dirty flag clears immediately after recapture")


func test_weather_collision_box_extent_pads_normal_zoom_and_caps_wide_zoom() -> void:
	var normal_half := 20.0
	assert_almost_eq(
		WeatherRenderer.collision_box_extent(normal_half),
		(normal_half + WeatherRenderer.COLLISION_SNAP_STEP_M) * 2.0,
		1e-4,
		"normal zoom pads heightfield by snap step so rain stays covered across pan window"
	)
	assert_almost_eq(
		WeatherRenderer.collision_box_extent(WeatherRenderer.MAX_HALF_EXTENT),
		WeatherRenderer.MAX_HALF_EXTENT * 2.0,
		1e-4,
		"wide zoom caps heightfield at MAX_HALF_EXTENT * 2.0"
	)


# =============================================================================
# 2. ShadowCascades Overview Tiers, 6% Hysteresis & Player Setting Parity
# =============================================================================


func test_shadow_cascades_preserves_defaults_and_small_maps() -> void:
	assert_eq(ShadowCascades.DEFAULT, ShadowCascades.BLENDED, "perf_budget default preserved")
	# Small and medium maps (< 250 m) never leave TIER_TABLE even at wide spans.
	for ext: float in [0.0, 60.0, 100.0, 200.0, 249.9]:
		for span: float in [14.0, 80.0, 100.0, 160.0, 320.0]:
			assert_eq(
				ShadowCascades.resolve_overview_tier(ext, span, ShadowCascades.TIER_TABLE),
				ShadowCascades.TIER_TABLE,
				"map %.1f m at span %.1f m stays TIER_TABLE" % [ext, span]
			)


func test_shadow_cascades_large_map_hysteresis_and_modes() -> void:
	var ext := 512.0
	var tier := ShadowCascades.TIER_TABLE

	# Normal play / table zoom stays TIER_TABLE.
	for span: float in [14.0, 40.0, 80.0, 94.9]:
		tier = ShadowCascades.resolve_overview_tier(ext, span, tier)
		assert_eq(tier, ShadowCascades.TIER_TABLE, "span %.1f stays table" % span)

	# Crossing >= 95 m enters TIER_WIDE_2SPLIT.
	tier = ShadowCascades.resolve_overview_tier(ext, 95.0, tier)
	assert_eq(tier, ShadowCascades.TIER_WIDE_2SPLIT, "95 m enters 2-split")

	# Zooming slightly back in within 6% band (> 89.3 m) holds TIER_WIDE_2SPLIT.
	tier = ShadowCascades.resolve_overview_tier(ext, 90.0, tier)
	assert_eq(tier, ShadowCascades.TIER_WIDE_2SPLIT, "90 m holds 2-split (6% hysteresis)")
	assert_eq(
		ShadowCascades.resolve_overview_tier(ext, ShadowCascades.OVERVIEW_WIDE_EXIT_M, tier),
		ShadowCascades.TIER_TABLE,
		"at exit threshold (89.3 m) drops cleanly to TIER_TABLE"
	)

	# Crossing >= 140 m enters TIER_FAR_SINGLE.
	tier = ShadowCascades.resolve_overview_tier(ext, 140.0, tier)
	assert_eq(tier, ShadowCascades.TIER_FAR_SINGLE, "140 m enters single cascade")

	# Zooming back within 6% band (> 131.6 m) holds TIER_FAR_SINGLE.
	tier = ShadowCascades.resolve_overview_tier(ext, 132.0, tier)
	assert_eq(tier, ShadowCascades.TIER_FAR_SINGLE, "132 m holds single cascade (6% hysteresis)")

	# Dropping below 131.6 m steps back to TIER_WIDE_2SPLIT; jumping to 20 m drops to TIER_TABLE.
	tier = ShadowCascades.resolve_overview_tier(ext, 131.0, tier)
	assert_eq(tier, ShadowCascades.TIER_WIDE_2SPLIT, "131 m steps back to 2-split")
	tier = ShadowCascades.resolve_overview_tier(ext, 20.0, ShadowCascades.TIER_FAR_SINGLE)
	assert_eq(tier, ShadowCascades.TIER_TABLE, "jumping straight to 20 m restores TIER_TABLE")

	# Player who chose SINGLE is never upgraded in any tier.
	for t: int in [
		ShadowCascades.TIER_TABLE, ShadowCascades.TIER_WIDE_2SPLIT, ShadowCascades.TIER_FAR_SINGLE
	]:
		assert_eq(
			ShadowCascades.overview_mode_for(ShadowCascades.SINGLE, t),
			DirectionalLight3D.SHADOW_ORTHOGONAL,
			"SINGLE stays orthogonal in tier %d" % t
		)
		assert_false(ShadowCascades.overview_blends(ShadowCascades.SINGLE, t))


# =============================================================================
# 3. LevelEnvironmentManager Overview Shadow Fit, Distance Cap & EyeView Reset
# =============================================================================


func test_environment_manager_steps_cascades_caps_distance_and_resets_for_eye() -> void:
	var vp := Node3D.new()
	add_child_autofree(vp)
	var env_mgr := LevelEnvironmentManager.new()
	env_mgr.apply_level_environment(LevelData.new(), vp)
	var sun := env_mgr.get_sun_light()
	var vp_size := Vector2(1920.0, 1080.0)

	# 1. Table zoom (20 m) on 512 m map -> 4-split blended, default fade_start & split_1.
	var cam20 := _make_ortho_camera(20.0)
	env_mgr.fit_shadow_distance_to_view(cam20, vp_size, MAP_512, -3.0)
	assert_eq(env_mgr.overview_shadow_tier(), ShadowCascades.TIER_TABLE)
	assert_eq(sun.directional_shadow_mode, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
	assert_true(sun.directional_shadow_blend_splits)
	assert_almost_eq(sun.directional_shadow_split_1, ShadowCascades.DEFAULT_SPLIT_1, 1e-4)
	assert_almost_eq(
		sun.directional_shadow_fade_start, LevelEnvironmentManager.SUN_SHADOW_FADE_START, 1e-4
	)

	# 2. Wide zoom (100 m) on 512 m map -> 2-split unblended, split_1 = 0.5, tighter distance.
	var cam100 := _make_ortho_camera(100.0)
	var dist100 := env_mgr.fit_shadow_distance_to_view(cam100, vp_size, MAP_512, -3.0)
	var far100 := minf(
		LevelEnvironmentManager.far_ground_depth(cam100, vp_size, -3.0),
		LevelEnvironmentManager.far_bounds_depth(cam100, MAP_512)
	)
	assert_eq(env_mgr.overview_shadow_tier(), ShadowCascades.TIER_WIDE_2SPLIT)
	assert_eq(sun.directional_shadow_mode, DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS)
	assert_false(sun.directional_shadow_blend_splits)
	assert_almost_eq(sun.directional_shadow_split_1, ShadowCascades.OVERVIEW_TWO_SPLIT_RATIO, 1e-4)
	assert_almost_eq(
		sun.directional_shadow_fade_start, LevelEnvironmentManager.OVERVIEW_SHADOW_FADE_START, 1e-4
	)
	assert_gte(dist100, far100, "100 m overview shadows still reach farthest visible ground")
	assert_lt(
		dist100,
		LevelEnvironmentManager.shadow_distance_for_depth(far100),
		"100 m overview tightens wasted +25% shadow tail"
	)

	# 3. Full overview (320 m) on 512 m map -> single orthogonal, distance capped <= 880 m.
	var cam320 := _make_ortho_camera(320.0)
	var dist320 := env_mgr.fit_shadow_distance_to_view(cam320, vp_size, MAP_512, -3.0)
	assert_eq(env_mgr.overview_shadow_tier(), ShadowCascades.TIER_FAR_SINGLE)
	assert_eq(sun.directional_shadow_mode, DirectionalLight3D.SHADOW_ORTHOGONAL)
	assert_false(sun.directional_shadow_blend_splits)
	assert_lte(
		dist320,
		LevelEnvironmentManager.OVERVIEW_SHADOW_MAX_DISTANCE,
		"full 512 m overview respects OVERVIEW_SHADOW_MAX_DISTANCE cap"
	)
	var far_g320 := LevelEnvironmentManager.far_ground_depth(cam320, vp_size, -3.0)
	var far_b320 := LevelEnvironmentManager.far_bounds_depth(cam320, MAP_512)
	var vis_depth320 := far_b320 if far_g320 <= 0.0 else minf(far_g320, far_b320)
	assert_gte(dist320, minf(vis_depth320, LevelEnvironmentManager.OVERVIEW_SHADOW_MAX_DISTANCE))

	# 4. Small/medium map (200 m) even at zoom 160 m resets cleanly to TIER_TABLE.
	var cam160 := _make_ortho_camera(160.0)
	env_mgr.fit_shadow_distance_to_view(cam160, vp_size, MAP_200, 0.0)
	assert_eq(env_mgr.overview_shadow_tier(), ShadowCascades.TIER_TABLE)
	assert_eq(sun.directional_shadow_mode, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
	assert_true(sun.directional_shadow_blend_splits)

	# 5. Entering EyeView from overview immediately restores TIER_TABLE and user cascades.
	env_mgr.fit_shadow_distance_to_view(cam320, vp_size, MAP_512, -3.0)
	assert_eq(env_mgr.overview_shadow_tier(), ShadowCascades.TIER_FAR_SINGLE)
	env_mgr.fit_shadow_distance_for_eye(Vector3(0.0, 1.6, 0.0), MAP_512, 1.0)
	assert_eq(env_mgr.overview_shadow_tier(), ShadowCascades.TIER_TABLE)
	assert_eq(sun.directional_shadow_mode, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
	assert_true(sun.directional_shadow_blend_splits)
	assert_almost_eq(
		sun.directional_shadow_fade_start, LevelEnvironmentManager.SUN_SHADOW_FADE_START, 1e-4
	)

	env_mgr.clear()
	assert_eq(env_mgr.overview_shadow_tier(), ShadowCascades.TIER_TABLE)


# =============================================================================
# 4. PainterTreeFast & PainterTreeImpostor Overview Shadow-Caster Gating
# =============================================================================


func test_overview_tree_shadow_gating_hysteresis_fast_shader_and_no_visible_leak() -> void:
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var doc := MapDocument.create_flat(Vector2i(100, 100), "forest_floor", "shadow_weather", 17)
	var scatter := AuthoredScatter.create()
	scatter.budget = 1_000_000_000
	scatter.grow_seconds = 0.0
	map.add_child(scatter)
	# Two tree cells: grove cell (0,0) with 3 oaks, solitary cell (3,0) with 1 oak; plus 2 bushes.
	var oak_rows := _make_tree_rows(
		[Vector2(2.0, 2.0), Vector2(5.0, 3.0), Vector2(7.0, 4.0), Vector2(65.0, 2.0)]
	)
	var bush_rows := _make_tree_rows([Vector2(3.0, 6.0), Vector2(64.0, 5.0)])
	scatter.build_all({OAK: oak_rows, BUSH: bush_rows})

	var trees := PainterTrees.new()
	trees.paint(map, [scatter], doc, STATE)
	trees.complete()
	trees.impostor.add_baked(_synthetic_impostor_record("oak"))
	trees.impostor.upload_atlases()
	trees.sync_impostor()

	assert_eq(trees.cells.size(), 2, "grove cell and solitary cell")
	assert_gt(trees.bush_cells.size(), 0, "bush cells created")
	var grove_cell := Vector2i.ZERO
	var solo_cell := Vector2i.ZERO
	for cell: Vector2i in trees.cells:
		if (trees.cells[cell]["keys"] as Dictionary).size() >= 2:
			grove_cell = cell
		else:
			solo_cell = cell
	assert_ne(grove_cell, solo_cell, "distinct grove and solitary cells")

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	add_child_autofree(cam)

	# 1. At 80 m (>= 64 m limb cutoff, < 140 m overview gating):
	#    limbs drop BOTH cast_shadow AND visible (no camera-pass leak!); crowns & bushes keep full.
	cam.size = 80.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.overview_shadows_gated)
	for cell: Vector2i in trees.cells:
		var ns: Array = trees.cells[cell]["nodes"]
		var limb := ns[1] as GeometryInstance3D
		assert_eq(limb.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		assert_false(limb.visible, "dropped limb shadow caster stays hidden from camera pass")
		var twin := ns[PainterTreeFast.SHADOW_NODE] as GeometryInstance3D
		assert_eq(twin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
		assert_true(twin.visible)
		assert_eq(twin.material_override, trees.materials()[0], "80 m keeps full eroded twin")
	for bcell: Vector2i in trees.bush_cells:
		var btwin := (
			trees.bush_cells[bcell]["nodes"][PainterTreeFast.SHADOW_NODE] as GeometryInstance3D
		)
		assert_eq(btwin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
		assert_true(btwin.visible)

	# 2. At 150 m (>= 140 m): tree twins swap to discard-free fast_material; bush twins drop cleanly.
	cam.size = 150.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.overview_shadows_gated)
	assert_false(trees.impostor.sparse_shadows_thinned)
	for cell: Vector2i in trees.cells:
		var twin := trees.cells[cell]["nodes"][PainterTreeFast.SHADOW_NODE] as GeometryInstance3D
		assert_eq(twin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
		assert_true(twin.visible)
		assert_eq(
			twin.material_override, trees.fast_material, "150 m uses discard-free fast_material"
		)
	for bcell: Vector2i in trees.bush_cells:
		var btwin := (
			trees.bush_cells[bcell]["nodes"][PainterTreeFast.SHADOW_NODE] as GeometryInstance3D
		)
		assert_eq(btwin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		assert_false(btwin.visible, "dropped bush twin stays hidden from camera pass (zero leak)")

	# 3. Hysteresis inside [131.6, 140): 135 m stays gated.
	cam.size = 135.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(
		trees.impostor.overview_shadows_gated, "135 m holds overview gating (6% hysteresis)"
	)

	# 4. At 240 m (>= 220 m): solitary 1-tree cell drops shadows; grove keeps fast_material twin.
	cam.size = 240.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.sparse_shadows_thinned)
	var grove_twin := (
		trees.cells[grove_cell]["nodes"][PainterTreeFast.SHADOW_NODE] as GeometryInstance3D
	)
	var solo_twin := (
		trees.cells[solo_cell]["nodes"][PainterTreeFast.SHADOW_NODE] as GeometryInstance3D
	)
	assert_eq(grove_twin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
	assert_true(grove_twin.visible, "multi-tree grove keeps canopy shadows")
	assert_eq(solo_twin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assert_false(solo_twin.visible, "solitary sparse cell shadow twin hidden without leak")

	# 5. Authoring canopy fade suspends overview gating and restores full eroded shadows.
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), true)
	assert_false(trees.impostor.overview_shadows_gated)
	assert_false(trees.impostor.sparse_shadows_thinned)
	assert_eq(solo_twin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
	assert_true(solo_twin.visible)
	assert_eq(solo_twin.material_override, trees.materials()[0], "fade restores full shader")

	# 6. Zooming back below 131.6 m restores full shadows & bushes cleanly.
	cam.size = 130.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.overview_shadows_gated)
	for bcell: Vector2i in trees.bush_cells:
		var btwin := (
			trees.bush_cells[bcell]["nodes"][PainterTreeFast.SHADOW_NODE] as GeometryInstance3D
		)
		assert_eq(btwin.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
		assert_true(btwin.visible)

	trees.release()
	await get_tree().process_frame
