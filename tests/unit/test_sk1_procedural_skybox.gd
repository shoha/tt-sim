extends GutTest

## SK1: Multi-Style Procedural Skybox unit tests.
## Verifies seamless 256x256 RGBA8 cloud noise LUT determinism/tileability/speed,
## zero TIME tokens in painter_sky.gdshader, AT_CUBEMAP_PASS ordered first,
## Sky.PROCESS_MODE_INCREMENTAL, 10-bit RGB quarter-res packing, all 4 style profiles
## (Painted, Illustrated, Realistic, Dark Fantasy), weather reactivity (rain/snow/wind),
## unclamped sky_sun_dir/sky_moon_dir across dawn/noon/dusk/night, and sky_cloud_drift global
## updates without dirtying sky ShaderMaterial uniforms.

const SKY_SHADER_PATH := "res://painter/shaders/painter_sky.gdshader"
const STYLE_UNIFORMS: Array[StringName] = [
	&"sky_style_step",
	&"sky_cloud_softness",
	&"sky_cloud_coverage",
	&"sky_cirrus_amount",
	&"sky_horizon_glow",
	&"sky_palette_tint",
	&"sky_star_strength",
]

var _root: Node3D = null


func before_each() -> void:
	_root = Node3D.new()
	add_child(_root)


func after_each() -> void:
	if is_instance_valid(_root):
		_root.free()
	Wind.publish(Wind.clock())


func _manager(preset: String = "outdoor_day", elevation: float = 50.0) -> LevelEnvironmentManager:
	var level := LevelData.new()
	level.environment_preset = preset
	level.visual_settings.sun.mode = "on"
	level.visual_settings.sun.elevation_degrees = elevation
	level.visual_settings.sun.azimuth_degrees = 120.0
	var manager := LevelEnvironmentManager.new()
	manager.apply_level_environment(level, _root)
	return manager


func test_cloud_noise_lut_is_deterministic_seamless_rgba8_256_and_fast() -> void:
	SkyNoiseLut.clear_cache()
	var img_a := SkyNoiseLut.build_image()
	var build_ms := float(SkyNoiseLut.last_build_usec()) / 1000.0
	gut.p("SkyNoiseLut 256x256 RGBA8 build: %.2f ms" % build_ms)
	assert_eq(img_a.get_size(), Vector2i(256, 256), "256x256 dimensions")
	assert_eq(img_a.get_format(), Image.FORMAT_RGBA8, "RGBA8 format")
	assert_true(img_a.has_mipmaps(), "mipmaps generated for horizon antialiasing")
	assert_lt(
		build_ms, TimingBudget.limit(25.0), "LUT init stays fast (%s)" % TimingBudget.describe(25.0)
	)

	var img_b := SkyNoiseLut.build_image()
	assert_eq(img_a.get_data(), img_b.get_data(), "LUT generation is byte-for-byte deterministic")

	# Every channel carries real variance (no dead/constant channel).
	var mins := [1.0, 1.0, 1.0, 1.0]
	var maxs := [0.0, 0.0, 0.0, 0.0]
	for y in range(0, 256, 4):
		for x in range(0, 256, 4):
			var c := img_a.get_pixel(x, y)
			for k in 4:
				mins[k] = minf(mins[k], c[k])
				maxs[k] = maxf(maxs[k], c[k])
	for k in 4:
		assert_gt(maxs[k] - mins[k], 0.45, "channel %d carries full dynamic range" % k)

	# Seamless tileability: X and Y wrap deltas match interior adjacent-pixel gradients.
	var seam_x := 0.0
	var inner_x := 0.0
	var seam_y := 0.0
	var inner_y := 0.0
	for y in 256:
		var a := img_a.get_pixel(0, y)
		var b := img_a.get_pixel(255, y)
		var c := img_a.get_pixel(127, y)
		var d := img_a.get_pixel(128, y)
		for k in 4:
			seam_x += absf(a[k] - b[k]) * 255.0
			inner_x += absf(c[k] - d[k]) * 255.0
	for x in 256:
		var a := img_a.get_pixel(x, 0)
		var b := img_a.get_pixel(x, 255)
		var c := img_a.get_pixel(x, 127)
		var d := img_a.get_pixel(x, 128)
		for k in 4:
			seam_y += absf(a[k] - b[k]) * 255.0
			inner_y += absf(c[k] - d[k]) * 255.0
	var mx := seam_x / 1024.0
	var ix := inner_x / 1024.0
	var my := seam_y / 1024.0
	var iy := inner_y / 1024.0
	gut.p("SkyNoiseLut seam X=%.2f (inner=%.2f), Y=%.2f (inner=%.2f)" % [mx, ix, my, iy])
	assert_lt(mx, maxf(ix * 2.0, 12.0), "X wrap edge is seamless")
	assert_lt(my, maxf(iy * 2.0, 12.0), "Y wrap edge is seamless")

	var tex := SkyNoiseLut.texture()
	assert_not_null(tex)
	assert_eq(SkyNoiseLut.texture(), tex, "cached ImageTexture reused")


func test_painter_sky_shader_guardrails_and_uniforms() -> void:
	var src := FileAccess.get_file_as_string(SKY_SHADER_PATH)
	assert_false(src.is_empty(), "painter_sky.gdshader readable")

	# ZERO TIME tokens anywhere in painter_sky.gdshader (prevents per-frame radiance rebuilds).
	var time_rx := RegEx.create_from_string("\\bTIME\\b")
	assert_null(time_rx.search(src), "ZERO TIME references anywhere in painter_sky.gdshader")

	assert_true(src.contains("render_mode use_quarter_res_pass;"), "quarter-res cloud pass enabled")
	assert_true(
		src.contains("global uniform vec4 sky_cloud_drift;"), "cloud drift driven by global uniform"
	)

	# AT_CUBEMAP_PASS MUST be ordered first inside void sky(), before AT_QUARTER_RES_PASS.
	var sky_idx := src.find("void sky()")
	assert_gt(sky_idx, 0, "void sky() present")
	var sky_body := src.substr(sky_idx)
	var cubemap_idx := sky_body.find("if (AT_CUBEMAP_PASS)")
	var quarter_idx := sky_body.find("if (AT_QUARTER_RES_PASS)")
	var qcolor_idx := sky_body.find("QUARTER_RES_COLOR")
	assert_gt(cubemap_idx, 0, "AT_CUBEMAP_PASS branch present")
	assert_gt(quarter_idx, cubemap_idx, "AT_CUBEMAP_PASS ordered before AT_QUARTER_RES_PASS")
	assert_gt(qcolor_idx, quarter_idx, "QUARTER_RES_COLOR read only in full-res composite")

	var cubemap_block := sky_body.substr(cubemap_idx, quarter_idx - cubemap_idx)
	assert_false(cubemap_block.contains("fwidth("), "no fwidth() in AT_CUBEMAP_PASS")
	assert_false(
		cubemap_block.contains("QUARTER_RES_COLOR"), "no QUARTER_RES_COLOR in AT_CUBEMAP_PASS"
	)

	# Quarter-res branch gates cumulus evaluation on eye_on >= 0.5 and sky() writes ALPHA = 1.0.
	var quarter_block := sky_body.substr(quarter_idx, qcolor_idx - quarter_idx)
	assert_true(quarter_block.contains("eye_on >= 0.5"), "quarter-res skips clouds in OrbitView")
	assert_true(sky_body.contains("ALPHA = 1.0;"), "sky writes ALPHA = 1.0 for RGB10A2 safety")

	# Shader compiles and exposes all required SK1 uniforms.
	var shader := load(SKY_SHADER_PATH) as Shader
	assert_not_null(shader)
	assert_true(shader.get_rid().is_valid(), "painter_sky.gdshader compiles")
	var uniforms := {}
	for entry in shader.get_shader_uniform_list():
		uniforms[StringName(entry["name"])] = true
	for req: StringName in (
		STYLE_UNIFORMS
		+ [
			&"cloud_noise_lut",
			&"sky_sun_dir",
			&"sky_moon_dir",
			&"sky_sun_valid",
			&"cloud_storm_darkness",
		]
	):
		assert_true(uniforms.has(req), "uniform %s exists on painter_sky.gdshader" % req)


func test_painted_sky_uses_incremental_process_mode_and_binds_noise_lut() -> void:
	var manager := _manager()
	var env := manager.get_world_environment().environment
	assert_not_null(env.sky)
	assert_eq(
		env.sky.process_mode, Sky.PROCESS_MODE_INCREMENTAL, "Sky.PROCESS_MODE_INCREMENTAL active"
	)
	assert_eq(env.sky.radiance_size, Sky.RADIANCE_SIZE_128, "RADIANCE_SIZE_128 kept")
	var mat := env.sky.sky_material as ShaderMaterial
	assert_eq(
		mat.get_shader_parameter(&"cloud_noise_lut"),
		SkyNoiseLut.texture(),
		"procedural 256x256 LUT bound to sky material"
	)
	manager.clear()


func test_all_four_sky_style_profiles_are_valid_distinct_and_apply_live() -> void:
	assert_eq(
		RenderStyle.SKY_STYLES,
		["painted", "illustrated", "realistic", "dark_fantasy"],
		"all 4 required sky styles defined"
	)
	var seen_profiles: Array[Dictionary] = []
	for style_id: String in RenderStyle.SKY_STYLES:
		assert_true(RenderStyle.SKY_STYLE_LABELS.has(style_id), "%s has label" % style_id)
		assert_true(
			RenderStyle.SKY_STYLE_DESCRIPTIONS.has(style_id), "%s has description" % style_id
		)
		var profile := RenderStyle.sky_style_uniforms(style_id)
		assert_eq(profile.size(), 7, "%s has 7 style uniforms" % style_id)
		for key: StringName in STYLE_UNIFORMS:
			assert_true(profile.has(key), "%s defines %s" % [style_id, key])
		for prev: Dictionary in seen_profiles:
			assert_ne(profile, prev, "%s profile is distinct" % style_id)
		seen_profiles.append(profile)

	# Default style collapses cleanly in look dict; non-default persists & broadcasts.
	assert_eq(RenderStyle.with_sky_style({}, RenderStyle.SKY_STYLE_PAINTED), {})
	var real_look := RenderStyle.with_sky_style(
		RenderStyle.season_look(RenderStyle.SEASON_AUTUMN), RenderStyle.SKY_STYLE_REALISTIC
	)
	assert_eq(real_look, {"sheet": "", "mood": "autumn", "sky_style": "realistic"})
	assert_eq(RenderStyle.sky_style_of(real_look), RenderStyle.SKY_STYLE_REALISTIC)
	assert_eq(RenderStyle.resolve(real_look, "outdoor_day")["sky_style"], "realistic")

	var level := LevelData.new()
	level.look = real_look
	var roundtrip := LevelData.from_dict(level.to_dict())
	assert_eq(roundtrip.look, real_look, "sky_style survives LevelData codec")
	var visual := LevelVisualState.from_level_data(level)
	var patched := LevelVisualState.patch_level_dict(
		LevelData.new().to_dict(), visual.to_broadcast_dict()
	)
	assert_eq(patched["look"], real_look, "sky_style survives late-join patch_level_dict")

	# Live switching through LevelEnvironmentManager updates all 7 shader uniforms.
	var manager := _manager()
	var mat := manager.get_world_environment().environment.sky.sky_material as ShaderMaterial
	for style_id: String in RenderStyle.SKY_STYLES:
		manager.set_look(RenderStyle.with_sky_style({}, style_id))
		var expected := RenderStyle.sky_style_uniforms(style_id)
		for key: StringName in STYLE_UNIFORMS:
			assert_almost_eq(
				float(mat.get_shader_parameter(key)),
				float(expected[key]),
				1e-5,
				"%s -> %s" % [style_id, key]
			)
	manager.clear()


func test_sky_pane_exposes_sky_style_selector_and_respects_enclosed() -> void:
	var model := EnvironmentEditModel.new()
	model.load_from("outdoor_day", {}, {})
	var pane := SkyPane.new()
	pane.set_model(model)
	add_child_autofree(pane)
	pane.load_state(LevelVisualState.new())
	assert_not_null(pane._sky_style_dropdown, "SkyPane exposes Sky style dropdown")
	assert_eq(pane._sky_style_dropdown.item_count, 4, "4 sky styles in dropdown")
	assert_false(pane._sky_style_dropdown.fit_to_longest_item, "never widens drawer")

	watch_signals(pane)
	pane._on_sky_style_selected(2)  # Realistic
	assert_eq(RenderStyle.sky_style_of(pane._look), RenderStyle.SKY_STYLE_REALISTIC)
	assert_signal_emitted(pane, "look_changed")
	assert_signal_emitted(pane, "changed")

	# Enclosed look disables Sky style selection.
	var enc_state := LevelVisualState.new()
	enc_state.look = RenderStyle.enclosed_look()
	pane.load_state(enc_state)
	assert_true(pane._sky_style_dropdown.disabled, "enclosed map disables sky style selector")


func test_weather_reactivity_modulates_cloud_cover_and_storm_darkness() -> void:
	var clear := PainterScene.weather_cloud_params(0.50, {})
	assert_almost_eq(float(clear["effective_cloud_cover"]), 0.50, 1e-6, "clear keeps base cover")
	assert_almost_eq(float(clear["cloud_storm_darkness"]), 0.0, 1e-6, "clear has 0 darkness")

	var rainy := PainterScene.weather_cloud_params(0.50, {"rain_intensity": 0.8})
	var snowy := PainterScene.weather_cloud_params(0.50, {"snow_intensity": 0.8})
	var windy := PainterScene.weather_cloud_params(0.50, {"wind_intensity": 1.0})
	var storm := PainterScene.weather_cloud_params(
		0.50, {"rain_intensity": 1.0, "snow_intensity": 0.5, "wind_intensity": 1.0}
	)
	assert_gt(float(rainy["effective_cloud_cover"]), 0.80, "rain thickens clouds")
	assert_gt(float(rainy["cloud_storm_darkness"]), 0.45, "rain darkens storm undersides")
	assert_gt(float(snowy["effective_cloud_cover"]), 0.80, "snow thickens clouds")
	assert_gt(float(snowy["cloud_storm_darkness"]), 0.20, "snow adds overcast darkness")
	assert_gt(float(windy["effective_cloud_cover"]), 0.60, "wind adds scud cover")
	assert_lte(float(storm["effective_cloud_cover"]), 0.98, "cover capped <= 0.98")
	assert_lte(float(storm["cloud_storm_darkness"]), 0.85, "darkness capped <= 0.85")

	# Live LevelEnvironmentManager.apply_weather_settings() updates sky material immediately.
	var manager := _manager("outdoor_day", 50.0)
	var mat := manager.get_world_environment().environment.sky.sky_material as ShaderMaterial
	var base_cover := float(mat.get_shader_parameter(&"cloud_cover"))
	assert_almost_eq(float(mat.get_shader_parameter(&"cloud_storm_darkness")), 0.0, 1e-5)

	manager.apply_weather_settings({"rain_intensity": 0.9, "wind_intensity": 0.7})
	assert_gt(float(mat.get_shader_parameter(&"cloud_cover")), base_cover + 0.35)
	assert_gt(float(mat.get_shader_parameter(&"cloud_storm_darkness")), 0.55)

	# Enclosed look keeps weather calm via MapOffer.
	manager.apply_weather_settings(
		{"rain_intensity": 1.0, "snow_intensity": 1.0, "wind_intensity": 1.0},
		RenderStyle.enclosed_look()
	)
	assert_almost_eq(float(mat.get_shader_parameter(&"cloud_cover")), base_cover, 1e-5)
	assert_almost_eq(float(mat.get_shader_parameter(&"cloud_storm_darkness")), 0.0, 1e-5)
	manager.clear()


func test_unclamped_sky_sun_and_moon_dirs_across_dawn_noon_dusk_and_night() -> void:
	var manager := _manager("outdoor_day", 50.0)
	var mat := manager.get_world_environment().environment.sky.sky_material as ShaderMaterial
	var sun := manager.get_sun_light()

	for hour: float in [5.5, 12.0, 18.5, 19.8, 0.0]:
		var settings := DefaultSun.settings_for_time(hour)
		settings.mode = "on"
		manager.apply_sun_settings(settings)

		var sky_sun: Vector3 = mat.get_shader_parameter(&"sky_sun_dir")
		var sky_moon: Vector3 = mat.get_shader_parameter(&"sky_moon_dir")
		var got_sun_el := rad_to_deg(asin(clampf(sky_sun.y, -1.0, 1.0)))
		assert_almost_eq(sky_sun.length(), 1.0, 1e-4, "sky_sun_dir unit at %.1fh" % hour)
		assert_almost_eq(sky_moon.length(), 1.0, 1e-4, "sky_moon_dir unit at %.1fh" % hour)
		assert_almost_eq(
			got_sun_el,
			settings.elevation_degrees,
			0.05,
			"sky_sun_dir keeps unclamped elevation at %.1fh" % hour
		)

		# Verify LIGHT0 IS clamped at dusk/night while sky_sun_dir stays unclamped.
		if hour == 18.5:
			var light0_el := rad_to_deg(asin(clampf(Basis.from_euler(sun.rotation).z.y, -1.0, 1.0)))
			assert_gt(light0_el, got_sun_el + 4.0, "LIGHT0 clamped above true dusk sun")
		if hour == 0.0:
			assert_lt(sky_sun.y, -0.15, "sun below horizon at midnight")
			assert_gt(sky_moon.y, 0.50, "moon rises high in night sky")
			# Opposite azimuth check on horizontal plane.
			var sun_xz := Vector2(sky_sun.x, sky_sun.z).normalized()
			var moon_xz := Vector2(sky_moon.x, sky_moon.z).normalized()
			assert_almost_eq(sun_xz.dot(moon_xz), -1.0, 1e-3, "moon sits opposite sun azimuth")
		if hour == 12.0:
			assert_gt(sky_sun.y, 0.90, "noon sun high overhead")
			assert_lt(sky_moon.y, 0.0, "moon below horizon at noon")
	manager.clear()


func test_sky_cloud_drift_global_updates_without_dirtying_sky_material() -> void:
	# Declared global shader parameter exists.
	var found := false
	for entry in RenderingServer.global_shader_parameter_get_list():
		if String(entry) == Wind.GLOBAL_SKY_DRIFT:
			found = true
			break
	assert_true(found, "sky_cloud_drift declared in [shader_globals]")

	var w: Node = load("res://autoloads/wind.gd").new()
	w.set_clock_override(10.0)
	w.publish(w.clock())
	var drift_a: Vector4 = w.published_sky_drift
	var count_a: int = w.sky_drift_publish_count
	assert_eq(count_a, 1)

	# Same pinned clock: zero redundant updates.
	w.publish(w.clock())
	assert_eq(w.sky_drift_publish_count, count_a, "no redundant sky_cloud_drift update")

	# Advance clock: drifts smoothly; cirrus (zw) moves faster than cumulus (xy).
	w.set_clock_override(20.0)
	w.publish(w.clock())
	var drift_b: Vector4 = w.published_sky_drift
	assert_eq(w.sky_drift_publish_count, count_a + 1)
	var low_delta := Vector2(drift_b.x - drift_a.x, drift_b.y - drift_a.y).length()
	var high_delta := Vector2(drift_b.z - drift_a.z, drift_b.w - drift_a.w).length()
	assert_gt(low_delta, 0.01, "cumulus drifts with wind")
	assert_gt(high_delta, low_delta * 1.4, "cirrus drifts faster than cumulus")

	# Storm wind drifts significantly faster than calm wind.
	w.set_preset("storm")
	w.snap()
	w.set_clock_override(10.0)
	w.publish(w.clock())
	var storm_a: Vector4 = w.published_sky_drift
	w.set_clock_override(20.0)
	w.publish(w.clock())
	var storm_b: Vector4 = w.published_sky_drift
	var storm_delta := Vector2(storm_b.x - storm_a.x, storm_b.y - storm_a.y).length()
	assert_gt(storm_delta, low_delta * 4.0, "storm accelerates cloud drift")

	# Reduce motion / wind_motion = 0 freezes drift completely.
	w.set_wind_motion(0.0)
	var frozen_count: int = w.sky_drift_publish_count
	var frozen_val: Vector4 = w.published_sky_drift
	w.set_clock_override(35.0)
	w.publish(w.clock())
	assert_eq(w.sky_drift_publish_count, frozen_count, "motion_scale 0 stops drift updates")
	assert_eq(w.published_sky_drift, frozen_val, "cloud drift stays frozen")
	w.free()

	# Updating Wind globals does not touch any ShaderMaterial parameter on the sky.
	var manager := _manager()
	var mat := manager.get_world_environment().environment.sky.sky_material as ShaderMaterial
	var before_cover: Variant = mat.get_shader_parameter(&"cloud_cover")
	var before_sun: Variant = mat.get_shader_parameter(&"sky_sun_dir")
	Wind.publish(Wind.clock() + 1.0)
	assert_eq(mat.get_shader_parameter(&"cloud_cover"), before_cover)
	assert_eq(mat.get_shader_parameter(&"sky_sun_dir"), before_sun)
	manager.clear()


func test_hidden_or_repeated_sun_preserves_true_elevation() -> void:
	# 1. Embedded map directional light + mode="auto": LevelSunLight is hidden and unconfigured
	# (rotation Vector3.ZERO), yet sky_sun_dir must still honor true_elevation instead of 0 deg.
	var map_root := Node3D.new()
	var embedded_light := DirectionalLight3D.new()
	embedded_light.light_energy = 1.0
	map_root.add_child(embedded_light)
	_root.add_child(map_root)

	var manager := LevelEnvironmentManager.new()
	manager.store_original_light_energies(map_root)
	var auto_level := LevelData.new()
	auto_level.environment_preset = "outdoor_day"
	auto_level.visual_settings.sun.mode = "auto"
	auto_level.visual_settings.sun.elevation_degrees = 52.0
	auto_level.visual_settings.sun.azimuth_degrees = 140.0
	manager.apply_level_environment(auto_level, _root)
	assert_false(manager.get_sun_light().visible, "auto mode hides sun on map with embedded lights")
	var mat := manager.get_world_environment().environment.sky.sky_material as ShaderMaterial
	var auto_sun: Vector3 = mat.get_shader_parameter(&"sky_sun_dir")
	assert_almost_eq(auto_sun.length(), 1.0, 1e-4, "auto-mode sky_sun_dir unit")
	assert_almost_eq(
		rad_to_deg(asin(clampf(auto_sun.y, -1.0, 1.0))),
		52.0,
		0.05,
		"embedded-lights auto mode keeps true_elevation (not 0 deg horizon)"
	)

	# 2. Explicit mode="off": LevelSunLight hidden, sky_sun_dir still follows true_elevation.
	var off_settings := SunSettings.default()
	off_settings.mode = "off"
	off_settings.elevation_degrees = 38.0
	manager.apply_sun_settings(off_settings)
	assert_false(manager.get_sun_light().visible, "off mode hides sun light")
	var off_sun: Vector3 = mat.get_shader_parameter(&"sky_sun_dir")
	assert_almost_eq(
		rad_to_deg(asin(clampf(off_sun.y, -1.0, 1.0))),
		38.0,
		0.05,
		"mode=off keeps true_elevation (not 0 deg horizon)"
	)
	manager.clear()

	# 3. Repeated PainterScene.take(..., new_elevation) without release_sun() tracks each elevation.
	var scene := PainterScene.new()
	var env := Environment.new()
	var sun := DirectionalLight3D.new()
	sun.visible = true
	sun.rotation_degrees = Vector3(-55.0, 110.0, 0.0)
	_root.add_child(sun)
	for el: float in [55.0, 18.0, -8.0]:
		assert_true(scene.take(env, sun, "core", "summer", el))
		var sdir: Vector3 = scene.sky_material().get_shader_parameter(&"sky_sun_dir")
		assert_almost_eq(
			rad_to_deg(asin(clampf(sdir.y, -1.0, 1.0))),
			el,
			0.05,
			"repeated take() without release_sun() tracks elevation %.1f" % el
		)
	scene.release()


func test_zenith_sun_90_deg_and_dyadic_drift_wrap_are_safe() -> void:
	# Exact zenith sun (elevation_degrees == 90.0): finite unit vectors, no NaN.
	var manager := _manager("outdoor_day", 90.0)
	var mat := manager.get_world_environment().environment.sky.sky_material as ShaderMaterial
	var sdir: Vector3 = mat.get_shader_parameter(&"sky_sun_dir")
	var mdir: Vector3 = mat.get_shader_parameter(&"sky_moon_dir")
	assert_true(sdir.is_finite(), "zenith sky_sun_dir is finite")
	assert_true(mdir.is_finite(), "zenith sky_moon_dir is finite")
	assert_almost_eq(sdir.length(), 1.0, 1e-4, "zenith sky_sun_dir unit")
	assert_almost_eq(sdir.y, 1.0, 1e-4, "zenith sky_sun_dir points straight up")
	assert_almost_eq(mdir.length(), 1.0, 1e-4, "zenith sky_moon_dir unit")
	manager.clear()

	# Static guards: add_ridges avoids undefined atan(0, 0) on sun_dir and every drift multiplier
	# divides Wind.SKY_DRIFT_WRAP cleanly into an exact integer (zero UV wrap pops).
	var src := FileAccess.get_file_as_string(SKY_SHADER_PATH)
	var ridges_idx := src.find("vec3 add_ridges(")
	assert_gt(ridges_idx, 0, "add_ridges present")
	var ridges_body := src.substr(ridges_idx, src.find("void sky()") - ridges_idx)
	assert_false(
		ridges_body.contains("atan(sun_dir"), "add_ridges does not call atan(sun_dir.x, -sun_dir.z)"
	)
	assert_true(
		ridges_body.contains("sun_horiz > 1e-4"),
		"add_ridges guards horizontal dot product near zenith"
	)

	var mult_rx := RegEx.create_from_string("\\bdrift(?:_hi)?\\s*\\*\\s*([0-9]+\\.[0-9]+)")
	var matches := mult_rx.search_all(src)
	assert_gt(matches.size(), 0, "found cloud detail drift multipliers")
	for m in matches:
		var mult := float(m.get_string(1))
		var wrap_cycles := Wind.SKY_DRIFT_WRAP * mult
		assert_almost_eq(
			wrap_cycles,
			roundf(wrap_cycles),
			1e-5,
			"drift multiplier %.4f wraps cleanly on SKY_DRIFT_WRAP (%.4f)" % [mult, wrap_cycles]
		)
