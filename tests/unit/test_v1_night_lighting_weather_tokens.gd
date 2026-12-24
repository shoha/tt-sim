extends GutTest

## Verification suite for V1:
##   1. Shared open-sky dusk/night LightPoolField additive warm-lift mode (mode 2), deterministic
##      GPU flicker pinning, and the critical V2 glow_em preservation contract.
##   2. Sun-driven flickering village windows & street lanterns + bounded VillageLightPools cleanup.
##   3. Weather surface response (weather_surface wetness/snow/lightning + Reduce Motion gating)
##      and WaterRippleRegistry procedural raindrop ripples behind wading tokens.
##   4. Token visual unity (token_toon, avatar_figure, depth-projected SelectionGlowRenderer,
##      mood-tinted MPFB2 contact shadows, and persistent resting altitude stem + height badge).

const ROOM_RECT := Rect2(-16.0, -16.0, 32.0, 32.0)
const BASE_PLINTH_SCRIPT := preload("res://utils/mpfb2/mpfb2_base_plinth.gd")


class _StubWaterLayer:
	extends Node3D
	var level_y: float = 3.0
	var last_points: Array[Vector4] = []

	func contains_xz(_local_xz: Vector2, _margin: float = 0.0) -> bool:
		return true

	func set_disturbances(points: Array[Vector4]) -> void:
		last_points = points.duplicate()


func after_each() -> void:
	Wind.clear_clock_override()
	WaterRippleRegistry.clear()
	WeatherRenderer.reset_surface_global()
	VillageLightPools.clear()
	LightPoolField.shared().set_mode(LightPoolField.Mode.OFF)


# ---------------------------------------------------------------------------
# 1. Shared Open-Sky Dusk/Night LightPoolField Mode 2 Contract
# ---------------------------------------------------------------------------


func test_light_pool_mode_2_activates_at_dusk_night_and_attenuates_by_day() -> void:
	assert_almost_eq(
		LightPoolField.outdoor_weight_for_sun(0.0), 1.0, 1e-4, "full warm-lift at night"
	)
	assert_gt(LightPoolField.outdoor_weight_for_sun(0.15), 0.3, "warm-lift smoothly active at dusk")
	assert_almost_eq(
		LightPoolField.outdoor_weight_for_sun(0.35), 0.0, 1e-4, "fades out cleanly by sun_w 0.35"
	)
	assert_almost_eq(
		LightPoolField.outdoor_weight_for_sun(1.0), 0.0, 1e-4, "zero warm-lift at midday"
	)

	var field := LightPoolField.new()
	field.set_bounds(ROOM_RECT)
	field.set_light(
		"doc:1",
		{"position": Vector2.ZERO, "radius": 6.0, "color": Color(1.0, 0.7, 0.34), "strength": 1.0}
	)
	field.set_mode(LightPoolField.Mode.OUTDOOR, 0.85, false, 0.0)
	field.flush()
	assert_true(field.is_active(), "mode 2 marks field active")
	assert_true(field.is_outdoor(), "mode 2 reports outdoor")
	assert_false(field.is_enclosed(), "mode 2 is not enclosed")
	assert_eq(int(field.published["mode"]), LightPoolField.Mode.OUTDOOR, "publishes mode 2")
	assert_true(bool(field.published["on"]), "published on with sources")
	var out_vec: Vector4 = field.published["outdoor"]
	assert_almost_eq(out_vec.x, 0.85, 1e-4, "outdoor strength published in x")

	# Continuous dusk -> night sun scrub updates light_pool_outdoor with zero CPU re-raster.
	field.set_mode(LightPoolField.Mode.OUTDOOR, 1.0, false, 0.0)
	field.flush()
	assert_eq(
		int(field.stats()["texels"]),
		0,
		"scrubbing outdoor strength must not re-raster CPU light pools"
	)
	assert_almost_eq((field.published["outdoor"] as Vector4).x, 1.0, 1e-4)

	# Daytime attenuation switches cleanly back to Mode.OFF.
	field.set_mode(LightPoolField.Mode.OUTDOOR, 0.0)
	assert_false(field.is_active(), "0 outdoor strength turns field off")
	assert_eq(field.mode(), LightPoolField.Mode.OFF)


func test_outdoor_flicker_pins_cleanly_under_clock_override_or_reduce_motion() -> void:
	var live := LightPoolField.outdoor_flicker_vector(0.9, false, false, 0.0)
	assert_almost_eq(live.x, 0.9, 1e-4)
	assert_gt(live.y, 0.01, "live outdoor pools carry subtle GPU flicker")
	assert_almost_eq(live.z, 1.0, 1e-4, "live flag = 1")

	var pinned := LightPoolField.outdoor_flicker_vector(0.9, true, false, 42.5)
	assert_almost_eq(pinned.x, 0.9, 1e-4)
	assert_almost_eq(pinned.y, 0.0, 1e-4, "pinned steady capture disables flicker")
	assert_almost_eq(pinned.z, 0.0, 1e-4, "pinned live flag = 0")
	assert_almost_eq(pinned.w, 42.5, 1e-4, "pinned clock recorded")

	var reduced := LightPoolField.outdoor_flicker_vector(0.9, false, true, 0.0)
	assert_almost_eq(reduced.y, 0.0, 1e-4, "Reduce Motion disables GPU flicker")
	assert_almost_eq(reduced.z, 0.0, 1e-4)


func test_painted_look_outdoor_pool_strength_and_glow_em_v2_contract() -> void:
	assert_almost_eq(
		PaintedLook.outdoor_pool_strength(true, "core", "summer", 45.0),
		0.0,
		1e-4,
		"midday summer has 0 outdoor pool lift"
	)
	assert_gt(
		PaintedLook.outdoor_pool_strength(true, "core", "summer", 2.0),
		0.85,
		"low dusk summer activates outdoor warm-lift"
	)
	assert_almost_eq(
		PaintedLook.outdoor_pool_strength(true, "core", "summer", -8.0),
		1.0,
		1e-4,
		"night summer runs full outdoor warm-lift"
	)
	assert_almost_eq(
		PaintedLook.outdoor_pool_strength(true, "core", "enclosed_provisional", -8.0),
		0.0,
		1e-4,
		"enclosed moods use Mode.ENCLOSED, not Mode.OUTDOOR"
	)
	assert_almost_eq(
		PaintedLook.outdoor_pool_strength(false, "core", "summer", -8.0),
		0.0,
		1e-4,
		"Classic never activates outdoor pools"
	)

	# Critical V2 Fire contract: glow_em suppressed ONLY in enclosed mode 1, NEVER mode 2.
	var ground_src := FileAccess.get_file_as_string(
		"res://painter/shaders/painter_ground_body.gdshaderinc"
	)
	assert_true(
		ground_src.contains("EMISSION = lp_is_enclosed() ? vec3(0.0) : glow_em;"),
		"painter_ground_body must suppress glow_em ONLY in enclosed mode 1 (preserve for mode 2)"
	)
	assert_false(
		ground_src.contains("EMISSION = light_pool_on > 0.0 ? vec3(0.0) : glow_em;"),
		"legacy light_pool_on > 0.0 glow_em suppression must be removed"
	)
	assert_true(
		(
			LightToolPane.OPEN_SKY.to_lower().contains("dusk")
			or LightToolPane.OPEN_SKY.to_lower().contains("night")
		),
		"LightToolPane open-sky hint explains outdoor dusk/night lights"
	)


# ---------------------------------------------------------------------------
# 2. Sun-Driven Village Windows, Street Lanterns & Bounded VillageLightPools
# ---------------------------------------------------------------------------


func test_village_window_and_lantern_shaders_compile_and_gate_on_sun() -> void:
	var paths: Array[String] = [
		"res://shaders/structure_pane.gdshader",
		"res://shaders/structure_lantern.gdshader",
		"res://shaders/structure_glow.gdshader",
		"res://painter/shaders/painter_glow.gdshader",
	]
	for path: String in paths:
		var sh := load(path) as Shader
		assert_not_null(sh, "%s loads" % path)
		assert_true(sh.get_rid().is_valid(), "%s compiles" % path)
		var src := FileAccess.get_file_as_string(path)
		assert_true(src.contains("foliage_sun"), "%s gates on foliage_sun" % path)
		assert_true(src.contains("painter_air_apply"), "%s applies PainterAir haze" % path)


func test_village_light_pools_prioritizes_lanterns_bounds_count_and_cleans_up() -> void:
	var lanterns: Array[Vector2] = []
	var windows: Array[Vector2] = []
	for i in 30:
		lanterns.append(Vector2(float(i) * 6.0, 0.0))
	# Duplicate close lantern that should be deduplicated against index 0.
	lanterns.append(Vector2(1.0, 1.0))
	for j in 20:
		windows.append(Vector2(float(j) * 6.0, 10.0))

	var packed := VillageLightPools.pack_records(lanterns, windows, VillageLightPools.MAX_POOLS)
	assert_eq(
		packed.size(),
		VillageLightPools.MAX_POOLS,
		"village pools strictly capped at MAX_POOLS (%d)" % VillageLightPools.MAX_POOLS
	)
	for key: String in packed.keys():
		assert_true(key.begins_with(VillageLightPools.POOL_PREFIX + "l"), "lanterns take priority")

	# Mixed scene extraction + clean teardown via PainterVillage.release().
	var map_root := Node3D.new()
	add_child_autofree(map_root)
	var settlements := Node3D.new()
	settlements.name = PainterVillage.SETTLEMENTS
	map_root.add_child(settlements)
	var structures := Node3D.new()
	structures.name = PainterVillage.STRUCTURES
	map_root.add_child(structures)

	var glow_mi := MeshInstance3D.new()
	glow_mi.name = "cell_0"
	glow_mi.set_meta(AuthoredSettlements.META, 1)
	var glow_mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(
		[
			Vector3(4.0, 2.0, -3.0),
			Vector3(4.0, 2.0, -3.0),
			Vector3(4.0, 2.0, -3.0),
			Vector3(4.0, 2.0, -3.0),
		]
	)
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	glow_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var glow_mat := ShaderMaterial.new()
	glow_mat.shader = load("res://shaders/structure_glow.gdshader") as Shader
	glow_mat.set_meta(AuthoredSettlements.PART_META, VillageLightPools.GLOW_PART_KEY)
	glow_mesh.surface_set_material(0, glow_mat)
	glow_mi.mesh = glow_mesh
	settlements.add_child(glow_mi)

	var building := Node3D.new()
	building.name = "Structure_1"
	structures.add_child(building)
	var win_mi := MeshInstance3D.new()
	win_mi.name = VillageLightPools.OPENING_GLASS_NAME
	var win_box := BoxMesh.new()
	win_box.size = Vector3(1.2, 1.4, 0.2)
	win_mi.mesh = win_box
	win_mi.position = Vector3(-6.0, 1.8, 5.0)
	building.add_child(win_mi)

	var shared := LightPoolField.shared()
	shared.set_light(
		"doc:keep",
		{"position": Vector2(0.0, 0.0), "radius": 5.0, "color": Color.ORANGE, "strength": 1.0}
	)
	var placed := VillageLightPools.sync(settlements, structures, map_root, shared)
	assert_eq(placed, 2, "extracted 1 street lantern + 1 building window cluster")
	assert_true(shared._lights.has("village:l0"), "street lantern registered")
	assert_true(shared._lights.has("village:w0"), "building window registered")

	var pv := PainterVillage.new()
	assert_true(pv.paint(map_root, {"sheet": "core", "mood": "summer", "elevation": -8.0}))
	pv.release()
	for id: String in shared._lights.keys():
		assert_false(
			id.begins_with(VillageLightPools.POOL_PREFIX),
			"PainterVillage.release must remove all village: light pools (%s leaked)" % id
		)
	assert_true(shared._lights.has("doc:keep"), "non-village doc: lights remain untouched")
	shared.remove_light("doc:keep")


# ---------------------------------------------------------------------------
# 3. Weather Surface Response, Storm Lightning & Raindrop Ripples
# ---------------------------------------------------------------------------


func test_weather_surface_clamping_pinned_snap_and_reduce_motion_lightning_gate() -> void:
	var vec := WeatherRenderer.surface_vector(1.4, -0.2, 0.99)
	assert_almost_eq(vec.x, 1.0, 1e-4, "wetness clamped to [0, 1]")
	assert_almost_eq(vec.y, 0.0, 1e-4, "snow_dust clamped to [0, 1]")
	assert_almost_eq(
		vec.z, WeatherRenderer.LIGHTNING_PEAK, 1e-4, "lightning capped at soft LIGHTNING_PEAK"
	)

	assert_true(
		WeatherRenderer.lightning_allowed(0.85, 0.75, false, false),
		"heavy rain + high wind enables distant storm lightning"
	)
	assert_false(
		WeatherRenderer.lightning_allowed(0.85, 0.75, true, false),
		"Reduce Motion strictly disables storm lightning"
	)
	assert_false(
		WeatherRenderer.lightning_allowed(0.85, 0.75, false, true),
		"pinned capture clock strictly disables storm lightning"
	)
	assert_false(
		WeatherRenderer.lightning_allowed(0.4, 0.8, false, false),
		"light rain does not trigger lightning"
	)
	assert_gt(WeatherRenderer.lightning_envelope(0.08), 0.1, "first lightning pulse rises")
	assert_almost_eq(
		WeatherRenderer.lightning_envelope(WeatherRenderer.LIGHTNING_DURATION_S + 0.05),
		0.0,
		1e-4,
		"lightning envelope decays cleanly to 0"
	)

	Wind.set_clock_override(12.0)
	var wr := WeatherRenderer.new()
	add_child_autofree(wr)
	wr.apply_weather({"rain_intensity": 0.75, "snow_intensity": 0.5, "wind_intensity": 0.8})
	assert_almost_eq(
		WeatherRenderer.published_surface.x, 0.75, 1e-4, "pinned clock snaps rain_wetness"
	)
	assert_almost_eq(WeatherRenderer.published_surface.y, 0.5, 1e-4, "pinned clock snaps snow_dust")
	assert_almost_eq(
		WeatherRenderer.published_surface.z, 0.0, 1e-4, "pinned clock suppresses lightning"
	)
	wr.clear()
	assert_eq(WeatherRenderer.published_surface, Vector4.ZERO, "clear() resets weather_surface")


func test_water_ripple_registry_raindrops_yield_to_wading_tokens() -> void:
	WaterRippleRegistry.clear()
	assert_true(
		WaterRippleRegistry.rain_ripples_at(0.2, Vector2.ZERO, 10.0, 5.0, 4).is_empty(),
		"light drizzle produces no heavy raindrop ripples"
	)
	var drops := WaterRippleRegistry.rain_ripples_at(0.9, Vector2(3.0, -2.0), 12.0, 5.0, 4)
	assert_eq(drops.size(), 4, "heavy rain emits 4 deterministic raindrop slots")
	for d: Vector4 in drops:
		assert_gt(d.z, 0.001, "raindrop slots encode normalized life > 0 in z")
		assert_almost_eq(d.w, 1.0, 1e-4, "raindrop slot active")

	# Wading tokens always keep priority; raindrops only fill remaining free slots.
	var token_body := Node3D.new()
	token_body.position = Vector3(1.5, 0.0, 2.5)
	add_child_autofree(token_body)
	WaterRippleRegistry.register(token_body.get_instance_id(), token_body)
	WaterRippleRegistry.set_rain_state(0.9, Vector3.ZERO, 12.0, 7.2)
	var arr := WaterRippleRegistry.build_disturbance_array()
	assert_eq(arr.size(), WaterRippleRegistry.MAX_DISTURBANCE_POINTS)
	var first := arr[0] as Vector4
	assert_almost_eq(first.x, 1.5, 1e-4, "wading token keeps slot 0")
	assert_almost_eq(first.z, 0.0, 1e-4, "wading token keeps z == 0")
	var rain_count := 0
	for i in range(1, arr.size()):
		var pt := arr[i] as Vector4
		if pt.w > 0.5 and pt.z > 0.001:
			rain_count += 1
	assert_eq(rain_count, WaterRippleRegistry.MAX_RAIN_RIPPLES, "4 raindrop slots follow token")

	WaterRippleRegistry.clear_rain_state()
	var after_clear := WaterRippleRegistry.build_disturbance_array()
	for i in range(1, after_clear.size()):
		assert_almost_eq((after_clear[i] as Vector4).w, 0.0, 1e-4, "cleared rain slots inactive")


# ---------------------------------------------------------------------------
# 4. Token Visual Unity, Selection Decal, Mood Contact Shadows & Altitude Stem
# ---------------------------------------------------------------------------


func test_token_shaders_unify_painted_globals_air_and_light_pool() -> void:
	var paths: Array[String] = [
		"res://shaders/token_toon.gdshader",
		"res://shaders/avatar_figure.gdshader",
		"res://shaders/avatar_figure_double_sided.gdshader",
		"res://shaders/selection_glow.gdshader",
		"res://shaders/mpfb2_contact_shadow.gdshader",
	]
	for path: String in paths:
		var sh := load(path) as Shader
		assert_not_null(sh, "%s loads" % path)
		assert_true(sh.get_rid().is_valid(), "%s compiles" % path)

	var toon_src := FileAccess.get_file_as_string("res://shaders/token_toon.gdshader")
	assert_true(toon_src.contains("painted_token_shade"), "token_toon reads painted_token_shade")
	assert_true(toon_src.contains("painter_air_apply"), "token_toon applies painter_air_apply")
	assert_true(toon_src.contains("lp_outdoor_lift"), "token_toon supports outdoor light pools")

	var fig_src := FileAccess.get_file_as_string("res://shaders/avatar_figure.gdshaderinc")
	assert_true(fig_src.contains("painted_token_shade"), "avatar_figure reads painted_token_shade")
	assert_true(fig_src.contains("painter_air_apply"), "avatar_figure applies painter_air_apply")
	assert_true(fig_src.contains("lp_outdoor_lift"), "avatar_figure supports outdoor light pools")

	assert_true(
		GraphicsWarmup.COVERED_SHADERS.has("res://shaders/mpfb2_contact_shadow.gdshader"),
		"mpfb2_contact_shadow.gdshader registered in GraphicsWarmup.COVERED_SHADERS"
	)


func test_selection_glow_uses_depth_projected_decal_box_and_mood_contact_shadow() -> void:
	var glow := SelectionGlowRenderer.new()
	add_child_autofree(glow)
	var mi := glow.get_child(0) as MeshInstance3D
	assert_not_null(mi)
	assert_true(mi.mesh is BoxMesh, "SelectionGlowRenderer uses depth-projected BoxMesh decal")
	assert_eq(glow.get_child_count(), 1, "SelectionGlowRenderer adds 0 extra nodes")

	var col_shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.0, 1.8, 1.0)
	col_shape.shape = box
	add_child_autofree(col_shape)
	glow.update_size_from_collision(col_shape)
	assert_gt(mi.scale.y, 0.5, "decal box spans vertical height to conform to slopes/stairs")

	var mat: Variant = BASE_PLINTH_SCRIPT.contact_shadow_material()
	assert_true(mat is ShaderMaterial, "MPFB2 contact shadow uses analytic mood ShaderMaterial")
	var day_c: Color = BASE_PLINTH_SCRIPT.mood_shadow_color(
		Vector4(0.28, 0.36, 0.78, 0.5), Vector4(0.48, 1.0, 1.0, 1.0)
	)
	var dusk_c: Color = BASE_PLINTH_SCRIPT.mood_shadow_color(
		Vector4(0.68, 0.24, 0.44, 0.5), Vector4(0.48, 0.0, 1.0, 1.0)
	)
	assert_gt(dusk_c.r, day_c.r, "warm dusk shade shifts contact shadow hue warmer")
	assert_lt(dusk_c.a, day_c.a, "blue-hour low key_lit softens contact shadow alpha")


func test_persistent_resting_altitude_stem_and_lazy_badge() -> void:
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(10.0, 1.0, 10.0)
	shape.shape = box
	floor_body.add_child(shape)
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	floor_body.collision_layer = 1
	add_child_autofree(floor_body)

	var ind := DropIndicatorRenderer.new()
	add_child_autofree(ind)
	await get_tree().physics_frame

	# Grounded token creates 0 extra Label3D nodes and keeps resting stem hidden.
	var ground_alt := ind.update_resting_elevation(Vector3(0.0, 0.05, 0.0))
	assert_almost_eq(ground_alt, 0.0, 1e-4, "grounded token below threshold reports 0 altitude")
	assert_false(ind.is_resting_stem_visible(), "grounded token hides resting altitude stem")
	assert_null(ind.get_node_or_null("AltitudeBadge"), "no Label3D node allocated while grounded")

	# Elevated / flying token at 3.048 m (+10 ft) shows slim stem + formatted height badge.
	var fly_alt := ind.update_resting_elevation(Vector3(0.0, 3.048, 0.0), 1.524, 5.0, "ft", true)
	assert_almost_eq(fly_alt, 3.048, 0.02, "measures 3.048 m resting altitude")
	assert_true(ind.is_resting_stem_visible(), "flying token shows resting altitude stem")
	assert_eq(ind.resting_badge_text(), "+10 ft", "formats altitude badge via ScaleUtils")
	var badge := ind.get_node_or_null("AltitudeBadge") as Label3D
	assert_not_null(badge, "lazy Label3D created for flying token")
	assert_true(badge.visible, "altitude badge visible at rest")

	# Hidden from players hides resting stem & badge cleanly.
	ind.update_resting_elevation(Vector3(0.0, 3.048, 0.0), 1.524, 5.0, "ft", false)
	assert_false(ind.is_resting_stem_visible(), "hidden flying token hides stem from players")
	assert_false(badge.visible, "hidden flying token hides badge from players")


# ---------------------------------------------------------------------------
# 5. Rework Round 1 Regressions (Elevated Rain, Teardown Flush, Windows, Shadows, Clipmap)
# ---------------------------------------------------------------------------


func test_elevated_water_layer_encodes_raindrops_with_negative_z() -> void:
	WaterRippleRegistry.clear()
	var layer := _StubWaterLayer.new()
	add_child_autofree(layer)
	WaterRippleRegistry.register_layer(layer)

	var wading := Node3D.new()
	wading.position = Vector3(1.0, 3.0, 2.0)
	add_child_autofree(wading)
	WaterRippleRegistry.register(wading.get_instance_id(), wading)
	WaterRippleRegistry.set_rain_state(0.9, Vector3.ZERO, 12.0, 4.5)

	var pts := WaterRippleRegistry.build_disturbance_array_for_layer(layer)
	assert_eq(pts.size(), WaterRippleRegistry.MAX_LAYER_DISTURBANCE_POINTS)
	assert_gt(pts[0].z, 0.0, "wading token on elevated layer keeps positive radius in z")
	assert_almost_eq(pts[0].w, 1.0, 1e-4)
	var neg_rain := 0
	for i in range(1, pts.size()):
		if pts[i].w > 0.5:
			assert_lt(pts[i].z, -0.001, "elevated raindrop slot %d encodes negative life in z" % i)
			neg_rain += 1
	assert_eq(neg_rain, 2, "up to 2 negative-z raindrop slots fill behind wading token")

	var layer_src := FileAccess.get_file_as_string(
		"res://painter/shaders/painter_water_layer.gdshader"
	)
	assert_true(
		layer_src.contains("if (dp.z < -0.001)"),
		"painter_water_layer.gdshader branches early on negative-z raindrop slots"
	)
	WaterRippleRegistry.unregister_layer(layer)


func test_weather_same_frame_clear_and_exit_tree_flush_raindrop_slots_to_zero() -> void:
	WaterRippleRegistry.clear()
	var layer := _StubWaterLayer.new()
	add_child_autofree(layer)
	WaterRippleRegistry.register_layer(layer)

	# Same-frame clear(): flush active rain, then clear() in the exact same process frame.
	Wind.set_clock_override(8.0)
	var wr := WeatherRenderer.new()
	add_child_autofree(wr)
	wr.apply_weather({"rain_intensity": 0.9, "snow_intensity": 0.4, "wind_intensity": 0.5})
	var mat := WaterGlbUtils.water_material()
	var active_before: Array = mat.get_shader_parameter(&"water_disturbance_points")
	var count_before := 0
	for v: Variant in active_before:
		if (v as Vector4).w > 0.5:
			count_before += 1
	assert_gt(count_before, 0, "active rain populates shared water material disturbance slots")

	wr.clear()
	assert_false(
		wr.is_processing(), "clear() zeroes surface state before apply_weather and stops _process"
	)
	var after_clear: Array = mat.get_shader_parameter(&"water_disturbance_points")
	for v: Variant in after_clear:
		assert_almost_eq(
			(v as Vector4).w, 0.0, 1e-4, "same-frame clear() flushes 0 active Layer 0 slots"
		)
	for v: Vector4 in layer.last_points:
		assert_almost_eq(v.w, 0.0, 1e-4, "same-frame clear() flushes 0 active elevated layer slots")

	# _exit_tree() teardown (map unload while raining in the same frame) also flushes to 0.
	wr.apply_weather({"rain_intensity": 0.9, "snow_intensity": 0.0, "wind_intensity": 0.5})
	remove_child(wr)
	wr.free()
	var after_exit: Array = mat.get_shader_parameter(&"water_disturbance_points")
	for v: Variant in after_exit:
		assert_almost_eq(
			(v as Vector4).w, 0.0, 1e-4, "_exit_tree() flushes 0 active Layer 0 raindrop slots"
		)
	for v: Vector4 in layer.last_points:
		assert_almost_eq(v.w, 0.0, 1e-4, "_exit_tree() flushes 0 active elevated layer slots")
	WaterRippleRegistry.unregister_layer(layer)


func test_structure_pane_uses_per_window_id_and_coarse_fallback_cells() -> void:
	var src := FileAccess.get_file_as_string("res://shaders/structure_pane.gdshader")
	assert_true(
		src.contains("float win_h = fract(id * 17.31 + 0.13);"),
		"interior_pane derives occupancy & flicker uniformly from procgen per-window id"
	)
	assert_true(
		src.contains("floor(wp.xz * 0.25"),
		"unflagged fallback panes use coarse 4 m world cell so single windows never split"
	)
	assert_false(
		src.contains("floor(wp.xz * 1.4"),
		"legacy 0.71 m grid hash must not remain in structure_pane.gdshader"
	)


func test_pool_token_shadows_skips_outdoor_mode_and_runs_in_enclosed_mode() -> void:
	var field := LightPoolField.new()
	field.set_bounds(ROOM_RECT)
	field.set_light(
		"doc:1",
		{"position": Vector2.ZERO, "radius": 6.0, "color": Color(1.0, 0.7, 0.34), "strength": 1.0}
	)
	var tokens := PackedVector4Array([Vector4(2.0, 0.0, 0.4, 0.0)])
	var none := PackedVector4Array()

	field.set_mode(LightPoolField.Mode.OUTDOOR, 1.0, true, 0.0)
	field.flush()
	var outdoor_casts := PoolTokenShadows.casts(tokens, none, field)
	assert_eq(
		outdoor_casts[0],
		Vector4.ZERO,
		"PoolTokenShadows.casts() skips outdoor Mode.OUTDOOR (zero per-frame raycast cost)"
	)

	field.set_mode(LightPoolField.Mode.ENCLOSED)
	field.flush()
	var enclosed_casts := PoolTokenShadows.casts(tokens, none, field)
	assert_gt(
		enclosed_casts[0].w, 0.5, "PoolTokenShadows.casts() still computes shadows in Mode.ENCLOSED"
	)


func test_clipmap_version_stays_stable_across_outdoor_light_pool_toggles() -> void:
	var surfaces := PainterSurfaces.new()
	var field := LightPoolField.shared()
	var saved_mode := field.mode()
	var saved_strength := field.outdoor_strength()
	var saved_pub := field.published.duplicate(true)

	field.set_mode(LightPoolField.Mode.OFF)
	var v_off: Array = surfaces._clipmap_version()

	field.set_bounds(ROOM_RECT)
	field.set_light(
		"village:l0",
		{"position": Vector2.ZERO, "radius": 5.5, "color": Color(1.0, 0.68, 0.28), "strength": 0.9}
	)
	field.set_mode(LightPoolField.Mode.OUTDOOR, 1.0, true, 0.0)
	field.flush()
	var v_outdoor: Array = surfaces._clipmap_version()
	assert_eq(
		v_outdoor,
		v_off,
		"Mode.OUTDOOR dusk/night pools must not trigger spurious GroundClipmap rebakes"
	)

	field.set_mode(LightPoolField.Mode.ENCLOSED)
	field.flush()
	var v_enclosed: Array = surfaces._clipmap_version()
	assert_ne(
		v_enclosed, v_off, "Mode.ENCLOSED with lights still invalidates GroundClipmap version"
	)

	field.set_lights("village:", {})
	field.set_mode(saved_mode, saved_strength)
	field.published = saved_pub
	surfaces.release()
