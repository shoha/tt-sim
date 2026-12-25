extends GutTest

## P0a — Wave 2 Integration Seams, 512 m Safety Caps & Occlusion-Gated Grass Stencil Toggle:
## Verifies:
##   1. PerspectiveOrbitView publishing/clearing eye_air_reach & eye_air_offset (incl. direct
##      PerspectiveOrbitView <-> EyeView transitions) and painter_mote offset far-fade.
##   2. AT1/SK1 parity on painter_water_layer, painter_ballistic_waterfall, and PainterWater
##      (Fresnel sky gradient, storm reflection darkening, cloud shadows, winter ice, light pools,
##      and perspective-only aerial recession).
##   3. Cave rock light_pool.gdshaderinc integration and CaveView live painted_look_changed refresh.
##   4. PainterOcclusion MAX_SIDE = 1024 cap at 512 m & WeatherRenderer ground-Y / box clamping.
##   5. Occlusion-gated painter_grass_mark stencil toggle state transitions via TokenGhost.

const GAME_MAP_SCENE := preload("res://scenes/states/playing/game_map.tscn")
const BIOME := "temperate_forest_summer_s1"
const GRASS := BIOME + "/Grass_Grass_v0_temperate_forest"
const SUMMER_STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}

var _play: LevelPlayController = null
var _game_map: GameMap = null
var _controller: CameraController = null


func before_each() -> void:
	_play = LevelPlayController.new()
	add_child_autofree(_play)
	_game_map = GAME_MAP_SCENE.instantiate()
	var stand_in := Node.new()
	get_tree().root.add_child(stand_in)
	get_tree().current_scene = stand_in
	add_child_autofree(_game_map)
	get_tree().current_scene = null
	stand_in.free()
	_play.setup(_game_map)
	_game_map.setup(_play)
	_controller = _game_map.get_camera_controller()


func after_each() -> void:
	PainterAir.clear_globals()
	TokenGhost.set_enabled(TokenGhost.DEFAULT_ENABLED, get_tree())
	TokenGhost.set_low_tier(false, get_tree())
	TokenGhost.reset_budget_state()
	UIManager.set_street_hints(false)
	UIManager.clear_hints()
	CanopyFade.reset_windows()
	FoliageLight.last_sun = PainterStateReset.LAST_SUN_FRESH
	FoliageDensityController.fraction = 1.0


# =============================================================================
# 1. S1 & S3 — PerspectiveOrbitView <-> PainterAir & PainterLife Motes
# =============================================================================


func test_s1_perspective_orbit_publishes_and_clears_eye_air_metadata_across_transitions() -> void:
	var game_map := _game_map
	var controller := _controller
	var vp := game_map.world_viewport
	var persp := controller.perspective_orbit_view()

	# Give the tabletop a known 512 m map extent so reach and distant zooms are realistic.
	var bounds := AABB(Vector3(-256.0, 0.0, -256.0), Vector3(512.0, 8.0, 512.0))
	controller.orbit_view().has_map_bounds = true
	controller.orbit_view().map_bounds = bounds
	controller.orbit_view().max_zoom = 300.0
	controller.orbit_view().target_zoom = 40.0

	controller.set_view_mode(persp)
	assert_true(vp.has_meta(PainterAir.EYE_REACH_META), "PerspectiveOrbitView sets eye_air_reach")
	assert_true(vp.has_meta(PainterAir.EYE_OFFSET_META), "PerspectiveOrbitView sets eye_air_offset")
	var expected_dist := persp.current_distance()
	var published_offset := float(vp.get_meta(PainterAir.EYE_OFFSET_META))
	var published_reach := float(vp.get_meta(PainterAir.EYE_REACH_META))
	assert_almost_eq(
		published_offset,
		expected_dist,
		0.5,
		"eye_air_offset matches camera-to-pivot distance (keeps tabletop center crisp)"
	)
	assert_gt(published_reach, 300.0, "eye_air_reach scales with 512 m map bounds")

	# PainterAir._pre_draw() shifts painter_air_band.x by eye_air_offset so foreground stays clear.
	var air := PainterAir.new()
	air.viewport = vp
	air.share = 0.35
	air.darks = 0.55
	air._pre_draw()
	var band: Vector4 = PainterAir.published[PainterAir.GLOBAL_BAND]
	assert_almost_eq(
		band.x,
		PainterAir.PERSP_BEGIN_M + published_offset,
		1e-3,
		"painter_air_band.x begins 12 m past the ground pivot, not 12 m from the elevated camera"
	)

	# Direct transition PerspectiveOrbitView -> EyeView keeps EyeView's own metadata intact.
	controller.set_view_mode(controller.eye)
	assert_true(vp.has_meta(PainterAir.EYE_REACH_META), "EyeView owns eye_air_reach after switch")
	assert_true(vp.has_meta(PainterAir.EYE_OFFSET_META), "EyeView owns eye_air_offset after switch")
	assert_almost_eq(
		float(vp.get_meta(PainterAir.EYE_OFFSET_META)),
		0.0,
		1e-4,
		"EyeView at street level publishes 0 offset"
	)

	# Direct transition EyeView -> PerspectiveOrbitView restores elevated pivot offset cleanly.
	controller.set_view_mode(persp)
	assert_true(vp.has_meta(PainterAir.EYE_REACH_META), "PerspectiveOrbitView restores reach")
	assert_true(vp.has_meta(PainterAir.EYE_OFFSET_META), "PerspectiveOrbitView restores offset")
	assert_almost_eq(
		float(vp.get_meta(PainterAir.EYE_OFFSET_META)),
		persp.current_distance(),
		0.5,
		"returning from EyeView restores camera-to-pivot eye_air_offset"
	)

	# Switching back to Orthographic OrbitView clears both metadata keys.
	controller.set_view_mode(controller.orbit_view())
	assert_false(vp.has_meta(PainterAir.EYE_REACH_META), "OrbitView clears eye_air_reach")
	assert_false(vp.has_meta(PainterAir.EYE_OFFSET_META), "OrbitView clears eye_air_offset")


func test_s3_painter_mote_anchors_perspective_far_fade_to_painter_air_band() -> void:
	var path := "res://painter/shaders/painter_mote.gdshader"
	var src := FileAccess.get_file_as_string(path)
	assert_string_contains(
		src, "global uniform vec4 painter_air_band;", "mote shader reads painter_air_band"
	)
	assert_string_contains(
		src,
		"max(painter_air_band.x - 12.0, 0.0)",
		"mote far-fade offset vanishes in EyeView (band.x == 12) and shifts in PerspectiveOrbitView"
	)
	assert_string_contains(src, "32.0 + air_offset", "far-fade start shifts by air_offset")
	assert_string_contains(src, "55.0 + air_offset", "far-fade end shifts by air_offset")
	var sh := load(path) as Shader
	assert_not_null(sh, "painter_mote.gdshader loads")
	assert_true(sh.get_rid().is_valid(), "painter_mote.gdshader compiles")


# =============================================================================
# 2. S4 & S5 — Elevated Water Parity & Storm Darkening on PainterWater
# =============================================================================


func test_s4_elevated_water_and_ballistic_waterfall_shaders_have_at1_sk1_parity() -> void:
	var layer_path := "res://painter/shaders/painter_water_layer.gdshader"
	var layer_src := FileAccess.get_file_as_string(layer_path)
	for needle: String in [
		"light_pool.gdshaderinc",
		"painter_cloud_shadow.gdshaderinc",
		"painter_air.gdshaderinc",
		"uniform vec3 p_sky",
		"uniform vec3 p_zenith",
		"uniform vec3 p_ice",
		"uniform float p_ice_amt",
		"uniform float p_storm_dark",
		"cloud_shadow_factor(",
		"lp_room(",
		"painter_air_apply_perspective(",
	]:
		assert_string_contains(layer_src, needle, "painter_water_layer has %s" % needle)
	var layer_sh := load(layer_path) as Shader
	assert_not_null(layer_sh)
	assert_true(layer_sh.get_rid().is_valid(), "painter_water_layer compiles")

	var fall_path := "res://painter/shaders/painter_ballistic_waterfall.gdshader"
	var fall_src := FileAccess.get_file_as_string(fall_path)
	for needle: String in [
		"light_pool.gdshaderinc",
		"painter_cloud_shadow.gdshaderinc",
		"painter_air.gdshaderinc",
		"uniform vec3 p_zenith",
		"uniform float p_storm_dark",
		"cloud_shadow_factor(",
		"lp_room(",
		"painter_air_apply_perspective(",
	]:
		assert_string_contains(fall_src, needle, "painter_ballistic_waterfall has %s" % needle)
	var fall_sh := load(fall_path) as Shader
	assert_not_null(fall_sh)
	assert_true(fall_sh.get_rid().is_valid(), "painter_ballistic_waterfall compiles")


func test_s5_painter_water_syncs_sk1_storm_darkness_and_clears_on_release() -> void:
	var map_root := Node3D.new()
	add_child_autofree(map_root)
	var look := PaintedLook.new()
	var manager := LevelEnvironmentManager.new()
	look.set_weather({"rain_intensity": 1.0, "snow_intensity": 0.0, "wind_intensity": 0.5})
	look.attach_surfaces(manager, map_root)
	look.surfaces.paint(map_root, SUMMER_STATE)

	var water := look.surfaces.water()
	assert_not_null(water, "PainterWater created")
	var expected_storm := float(
		PainterScene.weather_cloud_params(0.0, {"rain_intensity": 1.0})["cloud_storm_darkness"]
	)
	assert_almost_eq(
		float(water.water_material().get_shader_parameter(PainterWater.STORM_DARK_UNIFORM)),
		expected_storm,
		1e-4,
		"initial weather storm darkness propagates to Layer 0 water material"
	)

	# Live clear-weather update resets storm darkness back to 0.
	look.set_weather({"rain_intensity": 0.0, "snow_intensity": 0.0, "wind_intensity": 0.0})
	assert_almost_eq(
		float(water.water_material().get_shader_parameter(PainterWater.STORM_DARK_UNIFORM)),
		0.0,
		1e-4,
		"clearing weather resets water p_storm_dark to 0"
	)

	# Releasing surfaces clears p_storm_dark on the shared water material.
	var shared_water := WaterGlbUtils.water_material()
	look.surfaces.release()
	assert_null(
		shared_water.get_shader_parameter(PainterWater.STORM_DARK_UNIFORM),
		"release() clears p_storm_dark from shared water material"
	)


# =============================================================================
# 3. S6 — Cave Rock Light Pools & Live CaveView Look Refresh
# =============================================================================


func test_s6_cave_rock_includes_light_pool_and_cave_view_refreshes_on_live_look_changes() -> void:
	var cave_path := "res://painter/shaders/painter_cave_rock.gdshader"
	var cave_src := FileAccess.get_file_as_string(cave_path)
	assert_string_contains(cave_src, "light_pool.gdshaderinc", "cave rock includes light_pool")
	assert_string_contains(cave_src, "lp_rock(", "cave walls/vault use lp_rock under pools")
	assert_string_contains(cave_src, "lp_room(", "cave floor uses lp_room under pools")
	var cave_sh := load(cave_path) as Shader
	assert_not_null(cave_sh)
	assert_true(cave_sh.get_rid().is_valid(), "painter_cave_rock compiles cleanly")

	# Build a map with a cave collar and subscribe CaveView to LevelEnvironmentManager.
	var doc := MapDocument.create_flat(Vector2i(64, 64), "grass", "p0a_cave", 7)
	doc.caves = [MapCaveIO.record(1, 1, Vector2.ZERO, 0.0, 4.6, 6.4, 0.0, 2.9, 4.3)]
	var view := CaveView.create(doc)
	add_child_autofree(view)
	var collar := view.collar(1)
	assert_not_null(collar, "CaveView created collar")

	var env_mgr := LevelEnvironmentManager.new()
	view.connect_environment(env_mgr)
	assert_true(
		env_mgr.painted_look_changed.is_connected(view._on_painted_look_changed),
		"CaveView subscribes to painted_look_changed"
	)

	# Simulate live Play season & time-of-day updates via painted_look_changed.
	env_mgr.painted_look_changed.emit({"sheet": "core", "mood": "winter", "elevation": 18.0})
	assert_eq(view.mood, "winter", "CaveView updates mood on painted_look_changed")
	assert_almost_eq(
		view.elevation, 18.0, 1e-4, "CaveView captures live sun elevation on painted_look_changed"
	)
	var winter_lit: Vector3 = collar.material.get_shader_parameter(&"rock_lit")

	env_mgr.painted_look_changed.emit({"sheet": "core", "mood": "summer", "elevation": 62.0})
	assert_eq(view.mood, "summer", "CaveView switches back to summer live")
	assert_almost_eq(view.elevation, 62.0, 1e-4, "CaveView tracks updated sun elevation live")
	var summer_lit: Vector3 = collar.material.get_shader_parameter(&"rock_lit")
	assert_ne(winter_lit, summer_lit, "live season/elevation edit re-tones collar shader uniforms")

	# Clean disconnect removes the signal listener.
	view.disconnect_environment()
	assert_false(
		env_mgr.painted_look_changed.is_connected(view._on_painted_look_changed),
		"disconnect_environment cleanly unsubscribes"
	)


func test_s6_authoring_first_cave_inherits_non_summer_mood_and_preset_changes() -> void:
	# Verify AuthoringController wires editor.edited -> _sync_cave_view_look().
	var ac_src := FileAccess.get_file_as_string(
		"res://scenes/states/authoring/authoring_controller.gd"
	)
	assert_string_contains(
		ac_src,
		"editor.edited.connect(_sync_cave_view_look)",
		"AuthoringController hooks editor.edited to sync newly created CaveView"
	)

	# Start on a cave-less map under an arctic (winter) preset with low 20 deg sun.
	var doc := MapDocument.create_flat(Vector2i(64, 64), "grass", "p0a_first_cave", 11)
	var map_root := Node3D.new()
	map_root.name = "LevelMap"
	_game_map.map_container.add_child(map_root)
	var env_mgr := LevelEnvironmentManager.new()
	var lvl := LevelData.new()
	lvl.environment_preset = "arctic"
	lvl.visual_settings.sun.elevation_degrees = 20.0
	env_mgr.apply_level_environment(lvl, _game_map.world_viewport)

	var ac := AuthoringController.new()
	add_child_autofree(ac)
	ac.level = lvl
	ac.map_root = map_root
	ac._environment = env_mgr

	# Place the FIRST cave onto the cave-less map (CaveView.ensure_on initializes to summer/45).
	doc.caves = [MapCaveIO.record(1, 1, Vector2.ZERO, 0.0, 4.6, 6.4, 0.0, 2.9, 4.3)]
	var view := CaveView.ensure_on(map_root, doc)
	assert_eq(view.mood, RenderStyle.SEASON_SUMMER, "fresh CaveView starts on default summer")

	# AuthoringController's edited handler connects and immediately re-tones to winter / 20 deg.
	ac._sync_cave_view_look()
	assert_true(
		env_mgr.painted_look_changed.is_connected(view._on_painted_look_changed),
		"first cave subscribes to AuthoringController's LevelEnvironmentManager"
	)
	assert_eq(view.mood, "winter", "first cave inherits non-summer winter mood immediately")
	assert_almost_eq(view.elevation, 20.0, 1e-4, "first cave inherits live 20 deg sun elevation")
	var winter_lit: Vector3 = view.collar(1).material.get_shader_parameter(&"rock_lit")

	# Calling connect_environment() again on the same env is an idempotent no-op.
	view.collar(1).material.set_shader_parameter(&"rock_lit", Vector3(0.11, 0.22, 0.33))
	view.connect_environment(env_mgr)
	assert_eq(
		view.collar(1).material.get_shader_parameter(&"rock_lit"),
		Vector3(0.11, 0.22, 0.33),
		"connect_environment() is idempotent when already connected to env"
	)

	# Changing atmosphere environment preset via _on_atmosphere_environment_changed updates CaveView.
	ac._on_atmosphere_environment_changed("outdoor_sunset", {})
	assert_eq(view.mood, "dusk", "preset change to outdoor_sunset updates CaveView to dusk")
	var dusk_lit: Vector3 = view.collar(1).material.get_shader_parameter(&"rock_lit")
	assert_ne(dusk_lit, winter_lit, "preset change re-tones cave collar uniforms")
	assert_ne(
		dusk_lit, Vector3(0.11, 0.22, 0.33), "preset change pushes fresh tones over old material"
	)
	env_mgr.clear()
	map_root.free()


# =============================================================================
# 4. 512 m Safety Caps — PainterOcclusion MAX_SIDE & WeatherRenderer
# =============================================================================


func test_painter_occlusion_caps_at_max_side_1024_on_512m_and_preserves_world_coords() -> void:
	assert_eq(PainterOcclusion.MAX_SIDE, 1024, "MAX_SIDE is 1024")

	# Small/medium maps stay at exact 0.25 m texels.
	var small := Vector2(100.0, 100.0)
	assert_almost_eq(PainterOcclusion.field_step(small), PainterOcclusion.TEXEL_M, 1e-6)
	var small_layout := PainterOcclusion.field_layout(small)
	assert_eq(
		Vector2i(roundi(small_layout.size.x), roundi(small_layout.size.y)), Vector2i(464, 464)
	)

	# 512 m map caps at 1024 x 1024 instead of 2112 x 2112 (~42 MB vs ~178 MB).
	var huge := Vector2(512.0, 512.0)
	var huge_step := PainterOcclusion.field_step(huge)
	var huge_layout := PainterOcclusion.field_layout(huge)
	var huge_size := Vector2i(roundi(huge_layout.size.x), roundi(huge_layout.size.y))
	assert_lte(huge_size.x, PainterOcclusion.MAX_SIDE, "512 m X texels <= MAX_SIDE")
	assert_lte(huge_size.y, PainterOcclusion.MAX_SIDE, "512 m Z texels <= MAX_SIDE")
	assert_eq(huge_size, Vector2i(1024, 1024), "512 m field is exactly 1024 x 1024")
	assert_almost_eq(huge_step, 528.0 / 1024.0, 1e-6, "512 m texel step covers full padded span")

	# Rasterizing a disc at world (120, -80) on a 512 m field lands at the exact scaled texel.
	var host := PainterOcclusion.new()
	var marks := [PainterOcclusion.disc(PainterOcclusion.POOL_CH, 120.0, -80.0, 3.0, 0.8)]
	host.update(huge_layout.position, huge_size, marks, huge_step)
	assert_almost_eq(host.texel_m, huge_step, 1e-6, "host tracks scaled texel_m")
	var ti := floori((120.0 - host._origin.x) / host.texel_m)
	var tj := floori((-80.0 - host._origin.y) / host.texel_m)
	var at := (tj * host._size.x + ti) * PainterOcclusion.CHANNELS + PainterOcclusion.POOL_CH
	assert_almost_eq(host._data[at], 0.8, 1e-4, "disc center peaks at exact world coordinate")
	var far_ti := floori((-120.0 - host._origin.x) / host.texel_m)
	var far_at := (
		(tj * host._size.x + far_ti) * PainterOcclusion.CHANNELS + PainterOcclusion.POOL_CH
	)
	assert_almost_eq(host._data[far_at], 0.0, 1e-4, "distant texel remains clear")


func test_weather_renderer_anchors_to_ground_elevation_and_clamps_wide_emission_box() -> void:
	# Wide 200 m+ tabletop zooms clamp cleanly to MAX_HALF_EXTENT (45 m).
	var wide := WeatherRenderer.emission_half_extent(false, 240.0, Vector2i(1920, 1080))
	assert_almost_eq(
		wide, WeatherRenderer.MAX_HALF_EXTENT, 1e-4, "240 m zoom clamps to MAX_HALF_EXTENT"
	)
	# Normal tabletop zoom stays unchanged.
	var normal := WeatherRenderer.emission_half_extent(false, 20.0, Vector2i(1920, 1080))
	assert_almost_eq(normal, 20.0 * 0.5 * (1920.0 / 1080.0) * WeatherRenderer.EMISSION_MARGIN, 1e-3)
	# Pure elevation anchor keeps emitters above > 10 m hills and down into negative-Y valleys
	# in tabletop views, while EyeView stays at or above camera height.
	assert_almost_eq(WeatherRenderer.emitter_base_y(false, 0.0, 18.0), 18.0, 1e-4)
	assert_almost_eq(
		WeatherRenderer.emitter_base_y(false, 0.0, -10.0),
		-10.0,
		1e-4,
		"tabletop view anchors emitters down into negative-Y valleys"
	)
	assert_almost_eq(WeatherRenderer.emitter_base_y(true, 19.6, 18.0), 19.6, 1e-4)
	assert_almost_eq(
		WeatherRenderer.emitter_base_y(true, 1.6, -10.0),
		1.6,
		1e-4,
		"eye view keeps emitters at or above eye camera height"
	)

	# Live WeatherRenderer on a 22 m hill places rain, snow, wind & collision above the hill.
	var holder := Node3D.new()
	holder.position = Vector3(12.0, 0.0, -8.0)
	add_child_autofree(holder)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 260.0
	holder.add_child(cam)
	var env_mgr := LevelEnvironmentManager.new()
	var weather := WeatherRenderer.new()
	holder.add_child(weather)
	weather.setup(cam, env_mgr)
	weather.set_ground_height_fn(func(_xz: Vector2) -> float: return 22.0)
	weather.apply_weather({"rain_intensity": 0.8})
	if weather._collision_due_frame >= 0:
		weather._collision_due_frame = Engine.get_frames_drawn()
	weather._add_rain_collision_when_due()
	weather._update_emitter_positions()

	assert_almost_eq(
		weather._rain_emitter.global_position.y,
		22.0 + WeatherRenderer.RAIN_EMIT_HEIGHT,
		1e-3,
		"rain spawns 10 m above 22 m hill (never underground)"
	)
	assert_almost_eq(
		weather._snow_emitter.global_position.y,
		22.0 + WeatherRenderer.SNOW_EMIT_HEIGHT,
		1e-3,
		"snow spawns 8 m above 22 m hill"
	)
	var rain_mat := weather._rain_emitter.process_material as ParticleProcessMaterial
	assert_almost_eq(
		rain_mat.emission_box_extents.x,
		WeatherRenderer.MAX_HALF_EXTENT,
		1e-3,
		"260 m zoom clamps emission box X to MAX_HALF_EXTENT"
	)
	assert_not_null(weather.rain_collision(), "collision heightfield created")
	assert_almost_eq(
		weather.rain_collision().size.x,
		WeatherRenderer.collision_box_extent(WeatherRenderer.MAX_HALF_EXTENT),
		1e-3,
		"collision heightfield X stays bounded (with snap padding) at wide zoom"
	)
	assert_almost_eq(
		weather.rain_collision().global_position.y,
		22.0,
		1e-3,
		"collision heightfield anchors vertically at hill elevation"
	)

	# Negative-Y valley (-10 m): tabletop emitters and collision follow the valley floor down.
	weather.set_ground_height_fn(func(_xz: Vector2) -> float: return -10.0)
	weather._update_emitter_positions()
	assert_almost_eq(
		weather._rain_emitter.global_position.y,
		-10.0 + WeatherRenderer.RAIN_EMIT_HEIGHT,
		1e-3,
		"rain anchors 10 m above -10 m valley floor"
	)
	assert_almost_eq(
		weather.rain_collision().global_position.y,
		-10.0,
		1e-3,
		"collision heightfield anchors at -10 m valley floor"
	)

	# Without a ground height callback, emitter falls back to camera holder elevation.
	holder.position = Vector3(12.0, 5.0, -8.0)
	weather.set_ground_height_fn(Callable())
	weather._update_emitter_positions()
	assert_almost_eq(
		weather._rain_emitter.global_position.y,
		5.0 + WeatherRenderer.RAIN_EMIT_HEIGHT,
		1e-3,
		"invalid ground callback falls back to holder elevation"
	)


# =============================================================================
# 5. Occlusion-Gated painter_grass_mark Stencil Toggle
# =============================================================================


func _make_grass_scatter(map_root: Node3D) -> AuthoredScatter:
	var scatter := AuthoredScatter.create()
	scatter.budget = 1_000_000_000
	scatter.grow_seconds = 0.0
	map_root.add_child(scatter)
	var rows := PackedFloat32Array([1.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0])
	scatter.build_all({GRASS: rows})
	return scatter


func _make_test_token(parent: Node) -> BoardToken:
	var token := BoardToken.new()
	token._factory_created = true
	token.is_visible_to_players = true
	var body := RigidBody3D.new()
	token.rigid_body = body
	token.add_child(body)
	var mesh := BoxMesh.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.8, 0.25, 0.2)
	mesh.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	body.add_child(mi)
	parent.add_child(token)
	return token


func test_grass_mark_stencil_toggle_switches_on_token_ghost_activity() -> void:
	# Stencil-free variant compiles and contains zero stencil_mode directives.
	var nostencil_src := FileAccess.get_file_as_string(PainterGrassMarks.SHADER_NO_STENCIL)
	for line: String in nostencil_src.split("\n"):
		assert_false(
			line.strip_edges().begins_with("stencil_mode"),
			"painter_grass_mark_nostencil.gdshader writes no stencil"
		)
	var nostencil_sh := load(PainterGrassMarks.SHADER_NO_STENCIL) as Shader
	assert_not_null(nostencil_sh)
	assert_true(nostencil_sh.get_rid().is_valid(), "stencil-free grass shader compiles")

	var container := Node3D.new()
	add_child_autofree(container)
	var map_root := Node3D.new()
	map_root.name = "LevelMap"
	container.add_child(map_root)
	_make_grass_scatter(map_root)

	var surfaces := PainterSurfaces.new()
	surfaces.paint(map_root, SUMMER_STATE)
	var marks := surfaces.grass_marks()
	assert_gt(marks.materials().size(), 0, "grass mark species created")

	# 1. Zero active token ghosts -> stencil OFF (fast path) and frame_pre_draw is connected.
	assert_true(
		RenderingServer.frame_pre_draw.is_connected(marks._sync_stencil),
		"PainterGrassMarks connects stencil sync to RenderingServer.frame_pre_draw (0-frame lag)"
	)
	assert_false(TokenGhost.has_active_ghosts(), "empty board has 0 active ghosts")
	assert_false(marks.is_stencil_active(), "grass stencil starts OFF with 0 active ghosts")
	for mat: ShaderMaterial in marks.materials():
		assert_eq(mat.shader.resource_path, PainterGrassMarks.SHADER_NO_STENCIL)
	var saved_lit0: Variant = marks.materials()[0].get_shader_parameter(&"c_lit0")

	# 2. Occluded/dressed token activates ghost -> frame_pre_draw switches stencil ON same frame.
	var token := _make_test_token(container)
	TokenGhost.dress(token)
	assert_true(TokenGhost.has_active_ghosts(), "dressed token activates TokenGhost")
	marks._sync_stencil()
	assert_true(marks.is_stencil_active(), "grass stencil toggles ON in frame_pre_draw")
	for mat: ShaderMaterial in marks.materials():
		assert_eq(mat.shader.resource_path, PainterGrassMarks.SHADER)
	assert_eq(
		marks.materials()[0].get_shader_parameter(&"c_lit0"),
		saved_lit0,
		"switching shader preserves all material tone uniforms"
	)

	# 3. Token returns to open field (UNOCCLUDED_META) -> ghost drops -> grass stencil OFF.
	token.set_meta(TokenGhost.UNOCCLUDED_META, true)
	TokenGhost.dress(token)
	assert_false(TokenGhost.has_active_ghosts(), "unoccluded token clears active ghosts")
	marks._on_frame()
	assert_false(marks.is_stencil_active(), "grass stencil toggles back OFF in open field")
	for mat: ShaderMaterial in marks.materials():
		assert_eq(mat.shader.resource_path, PainterGrassMarks.SHADER_NO_STENCIL)

	# 4. Highlighting the unoccluded token reactivates ghost -> grass stencil ON again.
	token.is_highlighted = true
	TokenGhost.dress(token)
	assert_true(TokenGhost.has_active_ghosts(), "highlighted token activates ghost")
	marks._sync_stencil()
	assert_true(marks.is_stencil_active(), "grass stencil toggles ON for highlighted token")

	# 5. Disabling TokenGhost clears active ghosts -> grass stencil OFF.
	TokenGhost.set_enabled(false, get_tree())
	assert_false(TokenGhost.has_active_ghosts(), "disabled TokenGhost clears active ghosts")
	marks._on_frame()
	assert_false(marks.is_stencil_active(), "grass stencil toggles OFF when TokenGhost disabled")

	surfaces.release()
	assert_false(
		RenderingServer.frame_pre_draw.is_connected(marks._sync_stencil),
		"release() cleanly disconnects RenderingServer.frame_pre_draw"
	)
