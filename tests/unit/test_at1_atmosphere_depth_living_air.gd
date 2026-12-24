extends GutTest

## AT1: Zero-Cost Atmosphere, Depth & Living Air (Perspective + Ortho) verification suite.
## Covers Q1 (core.sheet moods), Q2 (tree haze17 zero + sync), Q3 (perspective skirt hold),
## H1 (perspective PainterAir radial OKLab aerial perspective + valley mist + sunward scatter),
## H2 (broadened ortho PainterAir compute+inline recession), H3 (backlit foliage translucency),
## H4 (authored canopy macro-AO shade domes), L1 (perspective PainterLife motes & mist with
## near-eye fade), L2 (deterministic drifting cloud shadows), and L4 (water zenith/horizon
## sky-gradient Fresnel).

const NEWLY_POPULATED_MOODS: Array[String] = ["autumn", "winter", "dusk", "grimdark"]
const CLOUD_SHADOW_SHADERS: Array[String] = [
	"res://painter/shaders/painter_ground_body.gdshaderinc",
	"res://painter/shaders/painter_tree_blockin_body.gdshaderinc",
	"res://painter/shaders/painter_tree_stroke_body.gdshaderinc",
	"res://painter/shaders/painter_tree_impostor.gdshader",
	"res://painter/shaders/painter_structure.gdshader",
	"res://painter/shaders/painter_structure_manner.gdshader",
	"res://painter/shaders/painter_water.gdshader",
]


func after_each() -> void:
	PainterAir.clear_globals()
	PainterScene.clear_cloud_shadow()
	PainterLife.clock_override = -1.0
	Wind.clear_clock_override()


func test_q1_core_sheet_populates_air_and_life_for_all_four_moods() -> void:
	var raw := FileAccess.get_file_as_string("res://painter/sheets/core.sheet")
	assert_eq(PainterSheet.lint(PainterSheet.parse(raw)), PackedStringArray(), "core.sheet lints")
	var sheet := PainterSheet.load_sheet("core")
	for mood: String in NEWLY_POPULATED_MOODS:
		for el: float in [6.0, 24.0]:
			var tag := "%s @ %.0f deg" % [mood, el]
			var v_amt := PainterScene.valley_air_amount(sheet, mood, el)
			var f_amt := PainterScene.far_air_amount(sheet, mood, el)
			var life_am := PainterLife.life_amounts(sheet, mood, el, true)
			var life_pm := PainterLife.life_amounts(sheet, mood, el, false)
			var v_col := PainterScene.valley_air_color(sheet, mood, el)
			assert_gt(v_amt, 0.05, "%s valley-air-amount populated" % tag)
			assert_gt(f_amt, 0.1, "%s far-air-amount populated" % tag)
			assert_gt(life_am.x, 0.1, "%s mote-amount populated" % tag)
			assert_gt(life_am.y, 0.05, "%s mist-amount populated" % tag)
			assert_gt(life_pm.y, 0.01, "%s dusk-mist-amount populated" % tag)
			assert_gt(
				PainterSheet.lch_of_color(v_col).y,
				PainterScene.VALLEY_MIN_CHROMA - 0.005,
				"%s valley-air keeps chroma" % tag
			)
	# Enclosed and editing moods keep zero outdoor air/life.
	for still_mood: String in ["enclosed_provisional", "editing"]:
		assert_eq(PainterScene.valley_air_amount(sheet, still_mood, 50.0), 0.0, still_mood)
		assert_eq(PainterScene.far_air_amount(sheet, still_mood, 50.0), 0.0, still_mood)
		assert_eq(PainterLife.life_amounts(sheet, still_mood, 50.0, true), Vector2.ZERO, still_mood)


func test_q2_tree_uniforms_zero_haze17_and_retone_syncs_haze_col17() -> void:
	var uniforms: Dictionary = JSON.parse_string(
		FileAccess.get_file_as_string("res://painter/trees/tree_uniforms.json")
	)
	for group: String in ["block", "stroke"]:
		assert_almost_eq(
			float(str_to_var(uniforms[group]["haze_amt17"])),
			0.0,
			1e-6,
			"%s haze_amt17 zeroed in tree_uniforms.json" % group
		)
	var host := PainterTrees.new()
	host.call("_make_materials")
	var sheet := PainterSheet.load_sheet("core")
	host.retone(sheet, "dusk", 12.0)
	var dusk_haze := PainterSheet.tone(sheet, "dusk", "haze", 12.0)
	for m: ShaderMaterial in host.materials():
		assert_almost_eq(float(m.get_shader_parameter(&"haze_amt17")), 0.0, 1e-6, "haze_amt17 = 0")
		var got: Color = m.get_shader_parameter(&"haze_col17")
		assert_true(got.is_equal_approx(dusk_haze), "haze_col17 synced to dusk haze")
	host.retone(sheet, "autumn", 30.0)
	var autumn_haze := PainterSheet.tone(sheet, "autumn", "haze", 30.0)
	var mat0 := host.materials()[0]
	assert_true(
		(mat0.get_shader_parameter(&"haze_col17") as Color).is_equal_approx(autumn_haze),
		"haze_col17 re-syncs to autumn haze"
	)
	assert_false(dusk_haze.is_equal_approx(autumn_haze), "moods have distinct haze colors")


func test_q3_ground_skirt_honors_eye_hold_in_perspective() -> void:
	var body := FileAccess.get_file_as_string(
		"res://painter/shaders/painter_ground_body.gdshaderinc"
	)
	assert_string_contains(body, "PROJECTION_MATRIX[3][3] < 0.5", "checks perspective projection")
	assert_string_contains(body, "12.0 : 2.0", "shifts skirt fade start to 12 m in perspective")
	assert_string_contains(body, "30.0 : 26.0", "shifts skirt fade end to 30 m in perspective")
	var sh := load("res://painter/shaders/painter_ground.gdshader") as Shader
	assert_not_null(sh)
	assert_true(sh.get_rid().is_valid(), "painter_ground compiles cleanly")


func test_h1_perspective_painter_air_routes_inline_with_radial_reach_band() -> void:
	assert_eq(
		PainterAir.resolve_mode("forward_plus", Viewport.MSAA_DISABLED, true),
		PainterAir.AirMode.INLINE_FALLBACK,
		"Forward+ MSAA 0x perspective -> INLINE_FALLBACK"
	)
	assert_eq(
		PainterAir.resolve_mode("mobile", Viewport.MSAA_4X, true),
		PainterAir.AirMode.INLINE_FALLBACK,
		"Mobile MSAA 4x perspective -> INLINE_FALLBACK"
	)
	var small_band := PainterAir.perspective_band(30.0)
	assert_almost_eq(small_band.x, 12.0, 1e-5, "foreground kept crisp < 12 m")
	assert_almost_eq(small_band.y, 75.0, 1e-5, "small map honors 75 m minimum far reach")
	var large_band := PainterAir.perspective_band(120.0)
	assert_almost_eq(large_band.x, 12.0, 1e-5)
	assert_almost_eq(large_band.y, 120.0 * 1.15, 1e-4, "large map scales far band by reach * 1.15")

	var bounds := AABB(Vector3(-60.0, 0.0, -60.0), Vector3(120.0, 10.0, 120.0))
	var expected_reach := StreetSkyLook.map_reach(Vector2(10.0, 20.0), bounds)
	assert_almost_eq(
		PainterAir.resolve_reach(Vector3(10.0, 1.6, 20.0), bounds),
		expected_reach,
		1e-4,
		"resolve_reach matches StreetSkyLook.map_reach"
	)

	var vp := SubViewport.new()
	vp.size = Vector2i(640, 360)
	vp.msaa_3d = Viewport.MSAA_DISABLED
	vp.set_meta(PainterAir.EYE_REACH_META, 96.0)
	add_child_autofree(vp)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.position = Vector3(0.0, 1.6, 20.0)
	vp.add_child(cam)
	cam.current = true

	var air := PainterAir.new()
	air.viewport = vp
	air.share = 0.25
	air.darks = 0.65
	air.haze = Vector3(0.88, -0.02, -0.04)
	air.sun_scatter = 0.95
	air._pre_draw()

	assert_true(air.uses_inline_fallback(), "perspective camera selects inline fallback")
	assert_false(air.enabled, "perspective never dispatches ortho compute compositor")
	var look: Vector4 = PainterAir.published[PainterAir.GLOBAL_LOOK]
	var band: Vector4 = PainterAir.published[PainterAir.GLOBAL_BAND]
	var haze_g: Vector4 = PainterAir.published[PainterAir.GLOBAL_HAZE]
	assert_almost_eq(look.w, 1.0, 1e-5, "inline active bit = 1 in perspective")
	assert_almost_eq(band.x, 12.0, 1e-5, "band begin = 12 m")
	assert_almost_eq(band.y, 96.0 * 1.15, 1e-4, "band end scales from viewport eye_air_reach")
	assert_almost_eq(haze_g.x, 0.88, 1e-5, "mood haze OKLab published")
	assert_almost_eq(haze_g.w, 0.95, 1e-5, "sun scatter weight published")

	var inc_src := FileAccess.get_file_as_string("res://painter/shaders/painter_air.gdshaderinc")
	assert_string_contains(inc_src, "length(to_px)", "perspective uses radial Euclidean distance")
	assert_string_contains(inc_src, "painter_air_sun", "uses sun direction for sunward in-scatter")
	assert_string_contains(
		inc_src,
		"max(painter_air_band.x - 4.0, 0.0), painter_air_band.x + 12.0",
		"perspective valley mist shifts cleanly with painter_air_band.x (EyeGlide fog_offset)"
	)
	assert_false(
		inc_src.contains("proj[3][3] < 0.5)\n\t{\n\t\treturn rgb"),
		"no perspective early-return bailout"
	)


func test_h1_eye_glide_fog_offset_shifts_perspective_band_and_cleans_up() -> void:
	# Pure band math: dolly-zoom offset shifts both endpoints equally; negative clamps to 0.
	var shifted := PainterAir.perspective_band(96.0, 974.0)
	assert_almost_eq(shifted.x, 12.0 + 974.0, 1e-4, "near endpoint shifts by glide offset")
	assert_almost_eq(shifted.y, 96.0 * 1.15 + 974.0, 1e-3, "far endpoint shifts by glide offset")
	var clamped := PainterAir.perspective_band(40.0, -50.0)
	assert_almost_eq(clamped.x, 12.0, 1e-5, "negative offset clamps to 0")
	assert_almost_eq(clamped.y, 75.0, 1e-5)

	# Viewport metadata: non-zero eye_air_offset propagates through PainterAir._pre_draw().
	var vp := SubViewport.new()
	vp.size = Vector2i(640, 360)
	vp.set_meta(PainterAir.EYE_REACH_META, 96.0)
	vp.set_meta(PainterAir.EYE_OFFSET_META, 974.0)
	add_child_autofree(vp)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	vp.add_child(cam)
	cam.current = true

	var air := PainterAir.new()
	air.viewport = vp
	air.share = 0.25
	air.darks = 0.65
	air._pre_draw()

	var band: Vector4 = PainterAir.published[PainterAir.GLOBAL_BAND]
	assert_almost_eq(band.x, 986.0, 1e-3, "GLOBAL_BAND.x includes EyeGlide fog_offset")
	assert_almost_eq(
		band.y, 96.0 * 1.15 + 974.0, 1e-3, "GLOBAL_BAND.y includes EyeGlide fog_offset"
	)

	# EyeView publishes eye_air_reach & eye_air_offset on _sync_painted_sky() and clears on leave.
	var stub_map: GameMap = autofree(GameMap.new())
	var holder := Node3D.new()
	vp.add_child(holder)
	stub_map.world_viewport = vp
	stub_map.camera_node = cam
	stub_map.cameraholder_node = holder

	var eye := EyeView.new()
	eye.game_map = stub_map
	eye._entered = true
	eye._bounds = AABB(Vector3(-40.0, 0.0, -40.0), Vector3(80.0, 10.0, 80.0))
	eye.sky.fog_offset = 420.0
	eye.call("_sync_painted_sky", Environment.new())
	assert_true(vp.has_meta(PainterAir.EYE_REACH_META), "EyeView sets eye_air_reach")
	assert_true(vp.has_meta(PainterAir.EYE_OFFSET_META), "EyeView sets eye_air_offset")
	assert_almost_eq(
		float(vp.get_meta(PainterAir.EYE_OFFSET_META)), 420.0, 1e-4, "publishes sky.fog_offset"
	)

	var stub_ctrl: CameraController = autofree(CameraController.new())
	stub_ctrl._game_map = stub_map
	stub_ctrl._view = CameraView.new(stub_ctrl, stub_map)
	eye.controller = stub_ctrl
	eye.deactivate()
	UIManager.set_street_hints(false)
	assert_false(vp.has_meta(PainterAir.EYE_REACH_META), "deactivate clears eye_air_reach")
	assert_false(vp.has_meta(PainterAir.EYE_OFFSET_META), "deactivate clears eye_air_offset")


func test_h2_ortho_painter_air_raises_darks_knee_and_matches_compute_inline() -> void:
	assert_between(PainterScene.DARKS_KNEE, 0.20, 0.25, "DARKS_KNEE raised from 0.15 to ~0.22")
	var air := PainterAir.new()
	assert_almost_eq(air.knee, PainterScene.DARKS_KNEE, 1e-6, "PainterAir default knee matches")
	var inc_src := FileAccess.get_file_as_string("res://painter/shaders/painter_air.gdshaderinc")
	for term: String in ["far_k * 0.14", "far_k * 0.08 * smoothstep(0.06, 0.28, "]:
		assert_string_contains(PainterAir.GLSL, term, "compute GLSL has H2 recession: %s" % term)
		assert_string_contains(inc_src, term, "inline gdshaderinc matches compute: %s" % term)
	assert_string_contains(PainterAir.GLSL, "vec4 haze;", "compute push constant carries haze")


func test_h3_backlit_foliage_translucency_compiles_with_zero_new_varyings() -> void:
	for path: String in [
		"res://painter/shaders/painter_tree_blockin_body.gdshaderinc",
		"res://painter/shaders/painter_tree_stroke_body.gdshaderinc",
		"res://painter/shaders/painter_selector.gdshaderinc",
		"res://painter/shaders/painter_grass_mark_body.gdshaderinc",
	]:
		var src := FileAccess.get_file_as_string(path)
		assert_string_contains(src, "dot(-VIEW, LIGHT)", "%s evaluates backlit translucency" % path)
		assert_string_contains(
			src,
			"clamp(foliage_sun.w, 0.0, 1.0)",
			"%s gates warm backlit glow on foliage_sun.w (off at night under moonlight)" % path
		)
	var plant_src := FileAccess.get_file_as_string("res://painter/shaders/painter_plant.gdshader")
	assert_string_contains(plant_src, "PAINTER_PLANT_BACKLIGHT", "painter_plant enables backlight")
	for shader_path: String in [
		"res://painter/shaders/painter_tree_blockin.gdshader",
		"res://painter/shaders/painter_tree_stroke.gdshader",
		"res://painter/shaders/painter_plant.gdshader",
		"res://painter/shaders/painter_grass_mark.gdshader",
	]:
		var sh := load(shader_path) as Shader
		assert_not_null(sh, shader_path)
		assert_true(sh.get_rid().is_valid(), "%s compiles cleanly" % shader_path)


func test_h4_authored_canopy_macro_ao_pools_respect_bounds_and_size_thresholds() -> void:
	var host := PainterOcclusion.new()
	host.all_sites = true
	var extent := Vector2(40.0, 40.0)
	var layout := PainterOcclusion.field_layout(extent)
	host.lay_out(layout.position, Vector2i(roundi(layout.size.x), roundi(layout.size.y)))
	var field := PackedFloat32Array()
	field.resize(host._size.x * host._size.y * PainterOcclusion.CHANNELS)

	var marks: Array = []
	var sites: Array = []
	# Large canopy near center + large canopy on map edge + small sapling.
	host._tree(marks, sites, Vector3(0.0, 0.0, 0.0), Vector3(0.4, 5.0, 0.2), 3.0, 8.0, 0.28)
	host._tree(
		marks,
		sites,
		Vector3(0.0, 0.0, extent.y * 0.5),
		Vector3(0.0, 5.0, extent.y * 0.5),
		4.0,
		10.0,
		0.32
	)
	host._tree(marks, sites, Vector3(-6.0, 0.0, -6.0), Vector3(-6.0, 2.0, -6.0), 1.0, 2.8, 0.08)
	assert_eq(sites.size(), 3, "all three trunks emit contact sites")
	assert_eq(marks.size(), 2, "only the two large canopies emit macro-AO domes")
	for mark: Array in marks:
		host._draw(field, mark)

	var at := func(x: float, z: float, ch: int) -> float:
		var i := int((x - host._origin.x) / PainterOcclusion.TEXEL_M)
		var j := int((z - host._origin.y) / PainterOcclusion.TEXEL_M)
		return field[(j * host._size.x + i) * PainterOcclusion.CHANNELS + ch]

	assert_almost_eq(
		at.call(0.2, 0.1, PainterOcclusion.POOL_CH),
		PainterOcclusion.CANOPY_POOL_WEIGHT,
		0.01,
		"large canopy center takes reduced-weight macro-AO dome"
	)
	assert_eq(at.call(0.0, 0.0, PainterOcclusion.CORE_CH), 0.0, "no CORE seam written for authored")
	assert_eq(at.call(-6.0, -6.0, PainterOcclusion.POOL_CH), 0.0, "small sapling writes no pool")

	# Clamped field rim remains empty even for a huge canopy standing on the map edge.
	var rim_max := 0.0
	var ch := PainterOcclusion.CHANNELS
	for i in host._size.x:
		rim_max = maxf(rim_max, field[i * ch])
		rim_max = maxf(rim_max, field[((host._size.y - 1) * host._size.x + i) * ch])
	for j in host._size.y:
		rim_max = maxf(rim_max, field[j * host._size.x * ch])
		rim_max = maxf(rim_max, field[(j * host._size.x + host._size.x - 1) * ch])
	assert_eq(rim_max, 0.0, "canopy macro-AO domes stay inside EDGE_PAD_M")


func test_l1_perspective_painter_life_motes_and_mist_near_eye_fade() -> void:
	var mote_src := FileAccess.get_file_as_string("res://painter/shaders/painter_mote.gdshader")
	var mist_src := FileAccess.get_file_as_string(
		"res://painter/shaders/painter_mist_probe.gdshader"
	)
	assert_false(
		mote_src.contains("if (PROJECTION_MATRIX[3][3] < 0.5 ||"),
		"painter_mote removed perspective kill switch"
	)
	assert_string_contains(mote_src, "smoothstep(1.5, 4.5, view_dist)", "motes fade near eye")
	assert_string_contains(mote_src, "max_world", "motes cap perspective screen size")
	assert_false(
		mist_src.contains("if (PROJECTION_MATRIX[3][3] < 0.5) {\n\t\tdiscard;"),
		"painter_mist_probe removed perspective kill switch"
	)
	assert_string_contains(mist_src, "smoothstep(1.5, 4.5, view_dist)", "mist fades near eye")
	for path: String in [PainterLife.MOTE_SHADER, PainterLife.MIST_SHADER]:
		var sh := load(path) as Shader
		assert_not_null(sh, path)
		assert_true(sh.get_rid().is_valid(), "%s compiles cleanly" % path)


func test_l2_drifting_cloud_shadows_deterministic_and_pinnable() -> void:
	assert_true(
		ProjectSettings.has_setting("shader_globals/" + String(PainterScene.CLOUD_SHADOW_GLOBAL)),
		"project.godot declares global uniform cloud_shadow"
	)
	var sheet := PainterSheet.load_sheet("core")
	for mood: String in ["summer", "autumn", "winter", "dusk", "grimdark"]:
		var s := PainterScene.cloud_shadow_strength(sheet, mood, 24.0)
		assert_between(s, 0.08, 0.18, "%s daylight cloud shadow in 8..18%% range" % mood)
	assert_eq(PainterScene.cloud_shadow_strength(sheet, "summer", -8.0), 0.0, "night -> 0")
	assert_eq(PainterScene.cloud_shadow_strength(sheet, "editing", 60.0), 0.0, "editing -> 0")
	assert_eq(
		PainterScene.cloud_shadow_strength(sheet, "enclosed_provisional", 50.0),
		0.0,
		"enclosed -> 0"
	)

	# Determinism: pinning PainterLife.clock_override pins drift bit-for-bit.
	PainterLife.clock_override = 42.0
	var a := PainterScene.publish_cloud_shadow(0.14)
	var b := PainterScene.publish_cloud_shadow(0.14)
	assert_eq(a, b, "pinned clock produces bit-identical cloud_shadow uniform")
	PainterLife.clock_override = 52.0
	var c := PainterScene.publish_cloud_shadow(0.14)
	assert_ne(Vector2(a.z, a.w), Vector2(c.z, c.w), "advancing clock drifts cloud shadow")

	# Reduced motion (motion = 0) holds clouds still.
	var still_0 := PainterScene.cloud_shadow_vector(0.14, 10.0, Vector2(1.0, 0.0), 0.0)
	var still_1 := PainterScene.cloud_shadow_vector(0.14, 100.0, Vector2(1.0, 0.0), 0.0)
	assert_eq(still_0, still_1, "motion = 0 holds cloud shadow still")

	# Release clears cloud_shadow back to strength 0.
	var scene := PainterScene.new()
	var env := Environment.new()
	assert_true(scene.take(env, null, "core", "summer", 45.0))
	assert_gt(PainterScene.published_cloud_shadow.y, 0.05, "take() publishes active cloud shadow")
	scene.release()
	assert_eq(PainterScene.published_cloud_shadow.y, 0.0, "release() clears cloud shadow")

	# Every target shader includes painter_cloud_shadow.gdshaderinc with 0 varyings.
	var inc_src := FileAccess.get_file_as_string(
		"res://painter/shaders/painter_cloud_shadow.gdshaderinc"
	)
	for line in inc_src.split("\n"):
		assert_false(
			line.strip_edges().begins_with("varying "), "cloud shadow include adds zero varyings"
		)
	for path: String in CLOUD_SHADOW_SHADERS:
		assert_string_contains(
			FileAccess.get_file_as_string(path),
			"painter_cloud_shadow.gdshaderinc",
			"%s includes cloud shadows" % path
		)


func test_l4_water_sky_gradient_zenith_horizon_fresnel() -> void:
	assert_eq(
		PainterWater.ROLE_UNIFORMS.get("sky"), &"p_zenith", "PainterWater maps sky -> p_zenith"
	)
	var sheet := PainterSheet.load_sheet("core")
	var host := PainterWater.new()
	assert_true(host.paint(null, {"sheet": "core", "mood": "summer", "elevation": 45.0}))
	var water := host.water_material()
	var want_zenith := PainterTones.linear(PainterSheet.tone(sheet, "summer", "sky", 45.0))
	var want_horizon := PainterTones.linear(PainterSheet.tone(sheet, "summer", "horizon", 45.0))
	assert_eq(water.get_shader_parameter(&"p_zenith"), want_zenith, "p_zenith matches sky tone")
	assert_eq(water.get_shader_parameter(&"p_sky"), want_horizon, "p_sky matches horizon tone")
	assert_ne(want_zenith, want_horizon, "zenith and horizon differ for gradient reflection")
	host.release()
	assert_null(water.get_shader_parameter(&"p_zenith"), "release() clears p_zenith")

	var water_src := FileAccess.get_file_as_string(PainterWater.SHADER)
	assert_string_contains(water_src, "uniform vec3 p_zenith", "water shader declares p_zenith")
	assert_string_contains(water_src, "mix(p_sky, p_zenith", "water blends horizon -> zenith")
	var sh := load(PainterWater.SHADER) as Shader
	assert_not_null(sh)
	assert_true(sh.get_rid().is_valid(), "painter_water compiles cleanly")
