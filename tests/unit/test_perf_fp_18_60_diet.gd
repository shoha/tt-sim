extends GutTest

## Wave P5-B regression & contract tests (Forward+ 18 m / 60 m Depth-Prepass & Overdraw Diet):
## 1. Discard-free PAINTER_DAB via vertex-collapsed NaN cull (0 fragment discards in
##    painter_ground_dab.gdshader) and uniform-control-flow contact_at noise fast-skip.
## 2. Apple7 Metal vertex register-spill elimination in painter_tree_stroke_body.gdshaderinc
##    (dead pass==3 shadow strokes and dead wood19 bark-strand paths removed; brushes 14/15 gated
##    under TREE_BARE while preserving Metal <= 31 varying headroom and v_col pre-pass DCE).
## 3. Discard-free TREE_FAST wood limb path (`nodes[1]`) in painter_tree_blockin_body.gdshaderinc,
##    PainterTreeFast, and PainterTreeImpostor (active in-leaf ortho; cleanly restored on bare
##    winter, canopy fade, perspective EyeView, and disable/release).
## 4. Smooth tactical > 50 m ground-cover thinning in GroundThinner preserving <= 50 m tabletop
##    floor (1.0 at home, 21/32 at 20..50 m), 6% Schmitt hysteresis, EyeView restoration, and zero
##    steady-frame write churn.
## 5. PainterAir Forward+ MSAA 0x COMPOSITOR retention (verified faster than inline on Forward+).

const PerfCounters := preload("res://tools/perf_budget_counters.gd")
const BIOME := "temperate_forest_summer_s1"
const OAK := BIOME + "/Tree_Oak_v0"
const GRASS := BIOME + "/Grass_Grass_v0_temperate_forest"
const DAISY := BIOME + "/Flower_Daisy_v0_temperate_forest"
const PEBBLE := BIOME + "/Stone_Small_summer_11_temperate_forest"
const BOULDER := BIOME + "/Rock_Boulder_summer_08_temperate_forest"
const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}

const DAB_SHADER := "res://painter/shaders/painter_ground_dab.gdshader"
const CLIP_FAST_SHADER := "res://painter/shaders/painter_ground_clip_fast.gdshader"
const GROUND_BODY := "res://painter/shaders/painter_ground_body.gdshaderinc"
const STROKE_BODY := "res://painter/shaders/painter_tree_stroke_body.gdshaderinc"
const BLOCKIN_BODY := "res://painter/shaders/painter_tree_blockin_body.gdshaderinc"


func before_each() -> void:
	FoliageDensityController.reset()
	PainterSheet.clear_cache()
	PainterTreeImpostor.clear_cache()


func after_each() -> void:
	FoliageDensityController.reset()
	PainterAir.clear_globals()


func _make_rows(points: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for p: Vector2 in points:
		out.append_array([p.x, 0.0, p.y, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0])
	return out


# =============================================================================
# 1. Discard-Free PAINTER_DAB & Uniform contact_at Noise Fast-Skip
# =============================================================================


func test_painter_dab_has_zero_fragment_discards_and_vertex_nan_cull() -> void:
	var active := PerfCounters.active_code(DAB_SHADER)
	assert_false(
		active.contains("discard;"),
		"painter_ground_dab.gdshader must contain zero fragment discards for Forward+ early-Z"
	)
	var vert := PerfCounters.function_body(active, "vertex")
	assert_string_contains(
		vert,
		"uintBitsToFloat(0x7fc00000u)",
		"enclosed-room dab cut collapses above-ink vertices to NaN in vertex()"
	)
	assert_string_contains(vert, "room_cut.z > 0.0 && wp.y > ink_y() - 0.05")

	for path: String in [DAB_SHADER, CLIP_FAST_SHADER]:
		var sh := load(path) as Shader
		assert_not_null(sh, "%s loads" % path)
		assert_true(sh.get_rid().is_valid(), "%s compiles cleanly" % path)

	var ground_src := FileAccess.get_file_as_string(GROUND_BODY)
	assert_string_contains(
		ground_src,
		"if (max(s.x, s.y) > 0.10)",
		"non-dab contact_at gates 3D noise fetches outside occlusion footprints"
	)


# =============================================================================
# 2. Tree Stroke Dead-Code Elimination & Bare-Gated Twig Brushes
# =============================================================================


func test_tree_stroke_body_drops_dead_shadow_and_bark_paths_and_gates_twig_brushes() -> void:
	var src := FileAccess.get_file_as_string(STROKE_BODY)
	for dead_sym: String in [
		"strand_proj", "is_shadow", "limb_q", "limb_tg", "sh_sv18", "e_lift_at"
	]:
		assert_false(
			src.contains(dead_sym),
			"dead prototype symbol %s removed from painter_tree_stroke_body" % dead_sym
		)

	var leaf_code := PerfCounters.active_code(PainterTrees.STROKE_SHADER)
	var bare_code := PerfCounters.active_code(PainterTrees.STROKE_BARE_SHADER)
	assert_false(
		leaf_code.contains("abs(v_brush - 14.0)"),
		"in-leaf stroke shader compiles out bare twig brush 14"
	)
	assert_false(
		leaf_code.contains("abs(v_brush - 15.0)"),
		"in-leaf stroke shader compiles out bare twig brush 15"
	)
	assert_true(
		bare_code.contains("abs(v_brush - 14.0)") and bare_code.contains("abs(v_brush - 15.0)"),
		"bare stroke shader preserves twig brushes 14 and 15"
	)


# =============================================================================
# 3. Discard-Free TREE_FAST Wood Limb Path & Lifecycle Restores
# =============================================================================


func test_tree_fast_blockin_supports_discard_free_wood_limbs() -> void:
	var fast_code := PerfCounters.active_code(PainterTreeFast.SHADER)
	assert_false(
		fast_code.contains("discard;"),
		"TREE_FAST shader remains 100% discard-free with wood limb support"
	)
	var frag := PerfCounters.function_body(fast_code, "fragment")
	assert_string_contains(
		frag, "if (wood)", "TREE_FAST fragment computes cylindrical limb shading"
	)
	assert_string_contains(
		frag, "w_n = normalize(w_lat * an", "TREE_FAST computes cylindrical wood normal"
	)
	var vert := PerfCounters.function_body(fast_code, "vertex")
	assert_string_contains(
		vert, "float marg = 1.0;", "TREE_FAST limbs draw exact radius width without margin discard"
	)
	var blockin_src := FileAccess.get_file_as_string(BLOCKIN_BODY)
	assert_false(
		blockin_src.contains("float rr18 = pc.w;"),
		"dead pre-wood19 cylinder limb vertex branch removed"
	)

	# Pure gate contract
	assert_true(PainterTreeFast.should_use_fast_limbs(true, true, false, false))
	assert_false(PainterTreeFast.should_use_fast_limbs(false, true, false, false))
	assert_false(PainterTreeFast.should_use_fast_limbs(true, false, false, false))
	assert_false(PainterTreeFast.should_use_fast_limbs(true, true, true, false))
	assert_false(PainterTreeFast.should_use_fast_limbs(true, true, false, true))


func test_live_tree_limbs_use_fast_material_in_leaf_ortho_and_restore_cleanly() -> void:
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	var doc := MapDocument.create_flat(Vector2i(100, 100), "forest_floor", "p5b_limbs", 29)
	var scatter := AuthoredScatter.create()
	scatter.budget = 1_000_000_000
	scatter.grow_seconds = 0.0
	map.add_child(scatter)
	scatter.build_all({OAK: _make_rows([Vector2(2.0, 2.0), Vector2(8.0, 4.0)])})

	var trees := PainterTrees.new()
	trees.paint(map, [scatter], doc, STATE)
	trees.complete()

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 18.0
	map.add_child(cam)
	cam.make_current()

	# 1. Orthographic in-leaf 18 m tabletop engages discard-free TREE_FAST limbs with synced uniforms.
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.fast_limbs_active, "fast limbs active at 18 m in-leaf ortho")
	var full_limb: ShaderMaterial = trees.materials()[1]
	for c: Dictionary in trees.cells.values():
		var limb := c["nodes"][1] as GeometryInstance3D
		var mat := limb.material_override as ShaderMaterial
		assert_ne(mat, full_limb, "limb uses dedicated TREE_FAST material")
		assert_eq(mat.shader.resource_path, PainterTreeFast.SHADER)
		assert_eq(mat.get_shader_parameter(&"kind10"), 1.0, "limb keeps kind10 = 1.0")
		assert_eq(
			mat.get_shader_parameter(&"cast_tint"),
			PainterTrees.BARK_CAST_TINT,
			"limb keeps BARK_CAST_TINT"
		)
		assert_eq(
			mat.get_shader_parameter(&"palette"),
			full_limb.get_shader_parameter(&"palette"),
			"limb mirrors palette texture"
		)

	# 2. Updating a dynamic uniform on materials()[1] mirrors cleanly via prepare_for_camera().
	full_limb.set_shader_parameter(&"water_clock", 12.5)
	trees.impostor.prepare_for_camera(trees, map, cam, false, false)
	var limb_mat := (
		(trees.cells.values()[0]["nodes"][1] as GeometryInstance3D).material_override
		as ShaderMaterial
	)
	assert_almost_eq(float(limb_mat.get_shader_parameter(&"water_clock")), 12.5, 1e-5)

	# 3. Bare winter restores full limb shader (snow overhangs & twig breaks).
	trees.set("_bare", true)
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.fast_limbs_active, "bare winter disables fast limbs")
	for c: Dictionary in trees.cells.values():
		assert_eq((c["nodes"][1] as GeometryInstance3D).material_override, full_limb)
	trees.set("_bare", false)

	# 4. Canopy fade suspends fast limbs and restores full shader.
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.fast_limbs_active)
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), true)
	assert_false(trees.impostor.fast_limbs_active, "canopy fade restores full limb shader")
	for c: Dictionary in trees.cells.values():
		assert_eq((c["nodes"][1] as GeometryInstance3D).material_override, full_limb)

	# 5. Perspective EyeView restores full limb shader.
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.fast_limbs_active)
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.fast_limbs_active, "EyeView restores full limb shader")
	for c: Dictionary in trees.cells.values():
		assert_eq((c["nodes"][1] as GeometryInstance3D).material_override, full_limb)

	# 6. Disabling impostor cleans up fast_limbs_active without busy-looping needs_zoom_update().
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.fast_limbs_active)
	trees.impostor.enabled = false
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.fast_limbs_active)
	assert_false(trees.impostor.needs_zoom_update(cam, false), "zero busy-loop after disable")

	trees.release()
	await get_tree().process_frame


# =============================================================================
# 4. Smooth Tactical > 50 m GroundThinner Curve & Hysteresis
# =============================================================================


func test_ground_thinner_tactical_curve_preserves_tabletop_and_thins_60m_with_hysteresis() -> void:
	# Tabletop band (<= 50 m) is 100% identical to FoliageDensityController.keep_fraction().
	for sz: float in [10.0, 13.85, 14.0, 18.0, 20.0, 35.0, 48.0, 50.0]:
		assert_eq(
			GroundThinner.tactical_keep_fraction(sz),
			FoliageDensityController.keep_fraction(sz),
			"<= 50 m tabletop span %.2f m unchanged" % sz
		)
	assert_eq(GroundThinner.tactical_keep_fraction(20.0), 21.0 / 32.0, "21/32 floor preserved")

	# Smooth monotone ramp across 50..85 m hitting 6/32 at 60 m and 0.0 at >= 85 m.
	var prev := 21.0 / 32.0
	var span := 50.0
	while span <= 85.0:
		var k := GroundThinner.tactical_keep_fraction(span)
		assert_lte(k, prev, "monotone at %.1f m" % span)
		assert_almost_eq(
			k * FoliageDensityController.STEPS,
			roundf(k * FoliageDensityController.STEPS),
			1e-4,
			"quantized to 1/32 at %.1f m" % span
		)
		prev = k
		span += 1.0
	assert_eq(GroundThinner.tactical_keep_fraction(60.0), 6.0 / 32.0, "60 m tactical keep = 6/32")
	assert_eq(GroundThinner.tactical_keep_fraction(85.0), 0.0, "85 m overview grass hides")

	# 6% Schmitt hysteresis prevents boundary flicker when pulling back in.
	assert_eq(
		GroundThinner.tactical_keep_fraction(82.0, 14.0, 0.0), 0.0, "82 m inside 6% band holds 0.0"
	)
	assert_gt(
		GroundThinner.tactical_keep_fraction(79.0, 14.0, 0.0),
		0.0,
		"79 m (< 79.9 m) restores smoothly"
	)
	assert_eq(
		GroundThinner.tactical_keep_fraction(58.0, 14.0, 6.0 / 32.0),
		6.0 / 32.0,
		"58 m pullback holds 6/32 step"
	)
	assert_eq(
		GroundThinner.tactical_keep_fraction(45.0, 14.0, 0.0),
		21.0 / 32.0,
		"jumping back to 45 m restores 21/32 immediately"
	)


func test_ground_thinner_apply_camera_span_idempotence_tiny_hide_and_eye_restore() -> void:
	var scatter := AuthoredScatter.create()
	scatter.grow_seconds = 0.0
	add_child_autofree(scatter)
	var pts := [Vector2(1.0, 1.0), Vector2(2.0, 2.0), Vector2(3.0, 1.5), Vector2(4.0, 3.0)]
	(
		scatter
		. build_all(
			{
				GRASS: _make_rows(pts),
				DAISY: _make_rows(pts),
				PEBBLE: _make_rows(pts),
				BOULDER: _make_rows(pts),
			}
		)
	)
	var cell := Vector2i(0, 0)
	var grass_n := scatter.get_cell_node(cell, GRASS)
	var daisy_n := scatter.get_cell_node(cell, DAISY)
	var pebble_n := scatter.get_cell_node(cell, PEBBLE)
	var boulder_n := scatter.get_cell_node(cell, BOULDER)

	# 48 m tabletop: full 21/32 grass + all tiny flora visible.
	GroundThinner.apply_camera_span(get_tree(), 48.0)
	assert_eq(FoliageDensityController.fraction, 21.0 / 32.0)
	assert_true(grass_n.visible and daisy_n.visible and pebble_n.visible and boulder_n.visible)

	# 60 m tactical: grass thinned to 6/32 (still visible), tiny flora hidden, boulders untouched.
	GroundThinner.apply_camera_span(get_tree(), 60.0)
	assert_eq(FoliageDensityController.fraction, 6.0 / 32.0)
	assert_true(grass_n.visible, "meadow grass remains softly visible at 60 m")
	assert_false(daisy_n.visible, "2 px daisy hidden >= 58 m")
	assert_false(pebble_n.visible, "2 px pebble hidden >= 58 m")
	assert_true(boulder_n.visible, "landmark boulders stay visible at 60 m")

	# Steady-frame idempotence: zero writes on repeated apply at same span.
	assert_eq(
		GroundThinner.apply_camera_span(get_tree(), 60.0),
		0,
		"steady 60 m frame performs zero MultiMesh writes"
	)

	# 6% hysteresis for tiny flora (58 * 0.94 = 54.52 m): 56 m holds hidden, 54 m restores.
	GroundThinner.apply_camera_span(get_tree(), 56.0)
	assert_false(daisy_n.visible and pebble_n.visible, "56 m holds tiny flora hidden")
	GroundThinner.apply_camera_span(get_tree(), 54.0)
	assert_true(daisy_n.visible and pebble_n.visible, "54 m (< 54.52 m) restores tiny flora")

	# Zoom-in continuity across 50 m boundary: 50.1 -> 50.0 -> 49.0 -> 47.0 m rises smoothly
	# through tactical_keep_fraction() with no 1-frame snap to 21/32 at 50.0 m.
	GroundThinner.apply_camera_span(get_tree(), 60.0)
	assert_eq(FoliageDensityController.fraction, 6.0 / 32.0)
	GroundThinner.apply_camera_span(get_tree(), 50.1)
	var f_50_1 := FoliageDensityController.fraction
	assert_lt(f_50_1, 21.0 / 32.0, "50.1 m pullback stays below tabletop floor under 6% hysteresis")
	GroundThinner.apply_camera_span(get_tree(), 50.0)
	var f_50_0 := FoliageDensityController.fraction
	assert_eq(f_50_0, f_50_1, "50.0 m matches 50.1 m smoothly without snapping to 21/32")
	assert_eq(
		f_50_0,
		GroundThinner.tactical_keep_fraction(
			50.0, FoliageDensityController.FULL_UNTIL_SIZE, f_50_1
		),
		"apply_camera_span agrees with tactical_keep_fraction at 50.0 m"
	)
	GroundThinner.apply_camera_span(get_tree(), 49.0)
	var f_49_0 := FoliageDensityController.fraction
	assert_gt(f_49_0, f_50_0, "49.0 m continues ramping smoothly upward")
	assert_lt(f_49_0, 21.0 / 32.0, "49.0 m still inside 6% pullback band")
	GroundThinner.apply_camera_span(get_tree(), 47.0)
	assert_eq(FoliageDensityController.fraction, 21.0 / 32.0, "47.0 m reaches full 21/32 floor")

	# Street EyeView (span = 0.0) restores 1.0 and 100% visibility.
	GroundThinner.apply_camera_span(get_tree(), 90.0)
	assert_false(grass_n.visible)
	GroundThinner.apply_camera_span(get_tree(), 0.0)
	assert_eq(FoliageDensityController.fraction, 1.0)
	assert_true(grass_n.visible and daisy_n.visible and pebble_n.visible and boulder_n.visible)


func test_ablation_probe_rejects_unsafe_reuse_folder_paths() -> void:
	var probe_script: GDScript = load("res://tools/render_jobs/probes/perf_18_60_ablation.gd")
	assert_not_null(probe_script)
	assert_true(bool(probe_script.call("is_valid_reuse_folder", "_p5b_abl_512m")))
	for bad: String in ["", ".", "..", "../escape", "a/b", "a\\b", "foo..bar"]:
		assert_false(
			bool(probe_script.call("is_valid_reuse_folder", bad)),
			"rejects unsafe --reuse-folder '%s'" % bad
		)


# =============================================================================
# 5. PainterAir Forward+ MSAA 0x COMPOSITOR Retention
# =============================================================================


func test_painter_air_retains_compositor_on_forward_plus_msaa_0x() -> void:
	assert_eq(
		PainterAir.resolve_mode("forward_plus", Viewport.MSAA_DISABLED),
		PainterAir.AirMode.COMPOSITOR,
		"Forward+ MSAA 0x keeps POST_OPAQUE compute compositor (faster than inline overdraw)"
	)
	assert_eq(
		PainterAir.resolve_mode("mobile", Viewport.MSAA_DISABLED),
		PainterAir.AirMode.INLINE_FALLBACK,
		"Forward Mobile keeps inline OKLab air"
	)
