extends GutTest

## Regression guards and benchmarks for W1:
## 1. Pure C++17 Bridson curl-free SDF obstacle-wrapping flow + bow-wave (B) & V-wake (A) RGBA8
##    map, exact native vs GDScript parity, version() capability validation & mismatch fallback,
##    and live PainterWaterField RGBA8 upload when obstacles exist.
## 2. painter_water.gdshader spatial phase jitter (ph_off), gentle-shore (slope < 0.5) directional
##    lapping, analytical bow-wave/wake foam, and <= 6 user / <= 21/31 Metal varying ceiling.
## 3. painter_ground_body.gdshaderinc shallow bed caustics (depth 0.05..1.5 m, shadow-faded, gated
##    off on Low quality, excluded from PAINTER_BAKE_OUT, 0 new varyings, no hint_screen_texture).
## 4. Wet-bank darkening within 0.35 m above waterline on structures & props
##    (painter_structure_common, painter_structure, painter_structure_manner, painter_yard,
##    painter_prop, PainterSurfaces._bind_wet(), 0 new varyings).
## 5. PainterWaterDebris lazy-loaded single-MultiMeshInstance3D (64..256 instances), flow advection,
##    shore SDF bank bounce, season tinting from core.sheet, Low-quality & dry-map gating, and
##    < 0.04 ms CPU step budget.

const WATER_SHADER := "res://painter/shaders/painter_water.gdshader"
const GROUND_BODY := "res://painter/shaders/painter_ground_body.gdshaderinc"
const GROUND_SHADERS: Array[String] = [
	"res://painter/shaders/painter_ground.gdshader",
	"res://painter/shaders/painter_ground_dab.gdshader",
	"res://painter/shaders/painter_ground_clip.gdshader",
	"res://painter/shaders/painter_ground_clip_fast.gdshader",
	"res://painter/shaders/painter_ground_bake.gdshader",
]
const STRUCTURE_COMMON := "res://painter/shaders/painter_structure_common.gdshaderinc"
const STRUCTURE_SHADER := "res://painter/shaders/painter_structure.gdshader"
const MANNER_SHADER := "res://painter/shaders/painter_structure_manner.gdshader"
const YARD_SHADER := "res://painter/shaders/painter_yard.gdshader"
const PROP_SHADER := "res://painter/shaders/painter_prop.gdshader"
const METAL_BUILTIN_VARYINGS := 15


func before_each() -> void:
	WaterBodiesNative.force_gdscript = false
	WaterBodiesNative.expected_version = WaterBodiesNative.EXPECTED_VERSION
	WaterBodiesNative.reset_cache()
	RenderingServer.global_shader_parameter_set(&"water_quality_skip_fine_detail", false)
	Engine.set_meta(&"water_quality_skip_fine_detail", false)


func after_each() -> void:
	WaterBodiesNative.force_gdscript = false
	WaterBodiesNative.expected_version = WaterBodiesNative.EXPECTED_VERSION
	WaterBodiesNative.reset_cache()
	RenderingServer.global_shader_parameter_set(&"water_quality_skip_fine_detail", false)
	Engine.set_meta(&"water_quality_skip_fine_detail", false)


func _count_varyings(path: String) -> int:
	var count := 0
	for line: String in FileAccess.get_file_as_string(path).split("\n"):
		if line.begins_with("varying "):
			count += 1
	return count


func _decode_rgba(rgba: PackedByteArray, nx: int, i: int, j: int) -> Vector4:
	var k := (j * nx + i) * 4
	var vx := (float(rgba[k]) / 255.0) * 2.0 - 1.0
	var vz := -((float(rgba[k + 1]) / 255.0) * 2.0 - 1.0)
	var bow := float(rgba[k + 2]) / 255.0
	var wake := float(rgba[k + 3]) / 255.0
	return Vector4(vx, vz, bow, wake)


func _make_uniform_flow_rg(nx: int, nz: int, vx_val: float, vz_val: float) -> PackedByteArray:
	var rg := PackedByteArray()
	rg.resize(nx * nz * 2)
	var rb := clampi(roundi((vx_val * 0.5 + 0.5) * 255.0), 0, 255)
	var gb := clampi(roundi((-vz_val * 0.5 + 0.5) * 255.0), 0, 255)
	for k in nx * nz:
		rg[k * 2] = rb
		rg[k * 2 + 1] = gb
	return rg


func _make_river_doc(cells: int = 24) -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(cells, cells), "grass_meadow", "w1_test", 17)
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
	return doc


func _make_synthetic_field(nx: int, nz: int, origin: Vector2, step: Vector2) -> WaterField:
	var f := WaterField.new()
	f.size = Vector2i(nx, nz)
	f.origin = origin
	f.step = step
	var n := nx * nz
	f.w = PackedFloat32Array()
	f.ew = PackedFloat32Array()
	f.shore = PackedFloat32Array()
	f.w.resize(n)
	f.ew.resize(n)
	f.shore.resize(n)
	# Straight channel along X (z in [-4, 4] wet, banks at |z| = 4).
	for j in nz:
		var wz := origin.y + float(j) * step.y
		var d_bank := 4.0 - absf(wz)
		var row := j * nx
		for i in nx:
			if d_bank > 0.0:
				f.w[row + i] = 0.0
				f.ew[row + i] = 0.0
				f.shore[row + i] = d_bank
			else:
				f.w[row + i] = WaterGeometry.DRY
				f.ew[row + i] = WaterGeometry.DRY
				f.shore[row + i] = d_bank
	return f


# --- 1. Bridson SDF obstacle-wrapping flow, version fallback & benchmark --------------


func test_bridson_flow_wrapping_circle_and_obb_native_vs_gdscript_parity() -> void:
	var nx := 97
	var nz := 97
	var step := Vector2(0.25, 0.25)
	var origin := Vector2(-12.0, -12.0)
	var rg := _make_uniform_flow_rg(nx, nz, 0.65, 0.0)
	var wet := PackedByteArray()
	wet.resize(nx * nz)
	wet.fill(1)
	var obs := WaterFlowBaker.pack_circle(0.0, 0.0, 1.0)
	obs.append_array(WaterFlowBaker.pack_obb(4.5, -2.5, 0.9, 0.5, 0.4))

	WaterBodiesNative.force_gdscript = false
	var native_rgba := WaterFlowBaker.wrap_flow_rgba8(
		rg, Vector2i(nx, nz), origin, step, obs, PackedFloat32Array(), wet
	)
	WaterBodiesNative.force_gdscript = true
	var gd_rgba := WaterFlowBaker.wrap_flow_rgba8(
		rg, Vector2i(nx, nz), origin, step, obs, PackedFloat32Array(), wet
	)
	WaterBodiesNative.force_gdscript = false

	assert_eq(native_rgba.size(), nx * nz * 4, "RGBA8 output size")
	assert_eq(gd_rgba.size(), nx * nz * 4, "GDScript fallback RGBA8 output size")

	# Exact parity (<= 1 byte quantization difference) between native C++17 and GDScript fallback.
	var max_byte_diff := 0
	for k in native_rgba.size():
		var diff := absi(int(native_rgba[k]) - int(gd_rgba[k]))
		if diff > max_byte_diff:
			max_byte_diff = diff
	assert_lte(max_byte_diff, 1, "native vs GDScript Bridson RGBA8 parity <= 1 LSB")

	# Check physical flow wrapping around the circular obstacle at (0, 0), radius 1.0:
	var ci := 48
	var cj := 48
	var nose := _decode_rgba(native_rgba, nx, ci - 5, cj)  # (-1.25, 0)
	var part_pos := _decode_rgba(native_rgba, nx, ci - 5, cj + 3)  # (-1.25, +0.75)
	var part_neg := _decode_rgba(native_rgba, nx, ci - 5, cj - 3)  # (-1.25, -0.75)
	var flank_pos := _decode_rgba(native_rgba, nx, ci, cj + 5)  # (0, +1.25)
	var flank_neg := _decode_rgba(native_rgba, nx, ci, cj - 5)  # (0, -1.25)
	var lee := _decode_rgba(native_rgba, nx, ci + 10, cj)  # (+2.5, 0)
	var wake_arm := _decode_rgba(native_rgba, nx, ci + 10, cj + 6)  # (+2.5, +1.5)
	var wake_up := _decode_rgba(native_rgba, nx, ci - 10, cj + 6)  # (-2.5, +1.5)

	assert_lt(nose.x, 0.35, "upstream stagnation slows flow at pier nose")
	assert_gt(part_pos.y, 0.08, "flow parts toward +Z around upper shoulder")
	assert_lt(part_neg.y, -0.08, "flow parts toward -Z around lower shoulder")
	assert_gt(flank_pos.x, 0.72, "flank +Z accelerates tangentially past ambient 0.65")
	assert_gt(flank_neg.x, 0.72, "flank -Z accelerates tangentially past ambient 0.65")
	assert_lt(lee.x, 0.55, "downstream lee wake decelerates behind pier")
	assert_gt(nose.z, 0.5, "upstream bow-wave B channel peaks on upstream nose")
	assert_gt(wake_arm.w, 0.3, "downstream V-wake A channel active behind pier")
	assert_lt(wake_up.w, 0.02, "V-wake A channel is zero upstream")


func test_water_bodies_native_flow_capability_validation_and_fallback() -> void:
	if not WaterBodiesNative.available():
		pending("TTWaterBodiesNative not loaded")
		return
	assert_true(WaterBodiesNative.flow_active(), "flow_sdf capability active when version matches")
	assert_true(
		WaterBodiesNative.version().contains(WaterBodiesNative.CAPABILITY_FLOW_SDF),
		"version stamp exposes flow_sdf capability"
	)
	# Simulate stale binary without flow_sdf capability -> falls back cleanly to GDScript.
	WaterBodiesNative.expected_version = "ttwater 1 cut bodies rgba16f_tiles"
	WaterBodiesNative.reset_cache()
	assert_false(WaterBodiesNative.available(), "mismatched version disables native")
	assert_false(WaterBodiesNative.flow_active(), "mismatched version disables flow_active()")
	var doc := _make_river_doc(16)
	var obs := WaterFlowBaker.pack_circle(0.0, 0.0, 0.8)
	var fallback := WaterFlowBaker.bake_rgba8(doc, Vector2i(32, 32), obs)
	assert_eq(fallback.size(), 32 * 32 * 4, "GDScript fallback bakes full RGBA8 cleanly")
	WaterBodiesNative.expected_version = WaterBodiesNative.EXPECTED_VERSION
	WaterBodiesNative.reset_cache()
	assert_true(WaterBodiesNative.flow_active(), "restored version re-enables flow_active()")


func test_collect_obstacles_and_native_flow_bake_speed_benchmark() -> void:
	var doc := _make_river_doc(40)
	doc.crossings.append(
		Crossing.make(
			1, Crossing.Kind.PLANK, Vector2(-4.0, -4.5), Vector2(-4.0, 4.5), Vector3.ZERO, 1.8
		)
	)
	doc.crossings.append(
		Crossing.make(
			2, Crossing.Kind.ARCH, Vector2(6.0, -4.5), Vector2(6.0, 4.5), Vector3.ZERO, 2.0
		)
	)
	doc.structures.append(
		Structure.make(
			1,
			"core:cottage",
			PackedVector2Array(
				[Vector2(-1.0, 2.2), Vector2(1.5, 2.2), Vector2(1.5, 4.2), Vector2(-1.0, 4.2)]
			)
		)
	)
	doc.props["core:river_boulder_01"] = PackedFloat32Array(
		[2.0, 0.0, 0.3, 0.0, 0.0, 0.0, 1.0, 1.4, 1.0, 1.2]
	)

	var obs := WaterFlowBaker.collect_obstacles(doc)
	assert_gt(obs.size(), 0, "obstacles collected from crossings, structures, and rock props")
	assert_eq(obs.size() % WaterFlowBaker.OBSTACLE_STRIDE, 0, "obstacles packed in 7-float stride")

	var size := Vector2i(256, 256)
	var rg := _make_uniform_flow_rg(size.x, size.y, 0.8, 0.0)
	var wet := PackedByteArray()
	wet.resize(size.x * size.y)
	wet.fill(1)
	var extent := doc.extent_m()
	var step := extent / Vector2(size)
	var origin := -extent * 0.5 + step * 0.5

	if WaterBodiesNative.flow_active():
		var best_native_ms := INF
		for _i in 3:
			var t0 := Time.get_ticks_usec()
			var res := WaterFlowBaker.wrap_flow_rgba8(
				rg, size, origin, step, obs, PackedFloat32Array(), wet
			)
			var ms := (Time.get_ticks_usec() - t0) / 1000.0
			best_native_ms = minf(best_native_ms, ms)
			assert_eq(res.size(), size.x * size.y * 4)
		WaterBodiesNative.force_gdscript = true
		var t_gd := Time.get_ticks_usec()
		var gd_res := WaterFlowBaker.wrap_flow_rgba8(
			rg, size, origin, step, obs, PackedFloat32Array(), wet
		)
		var gd_ms := (Time.get_ticks_usec() - t_gd) / 1000.0
		WaterBodiesNative.force_gdscript = false
		assert_eq(gd_res.size(), size.x * size.y * 4)
		gut.p(
			(
				"256x256 Bridson obstacle wrap (%d obstacles): C++17=%.2f ms vs GDScript=%.2f ms"
				% [obs.size() / WaterFlowBaker.OBSTACLE_STRIDE, best_native_ms, gd_ms]
			)
		)
		assert_lt(
			best_native_ms, TimingBudget.limit(3.0), "256x256 native Bridson obstacle wrap < 3.0 ms"
		)


func test_live_painter_water_field_uploads_rgba8_flow_when_obstacles_present() -> void:
	var doc := _make_river_doc(20)
	doc.props["core:river_boulder_01"] = PackedFloat32Array(
		[0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 1.6, 1.0, 1.6]
	)
	var root := Node3D.new()
	add_child_autofree(root)
	var terrain := AuthoredTerrain.create(doc)
	root.add_child(terrain)
	var mat := ShaderMaterial.new()
	mat.shader = load(WATER_SHADER) as Shader
	var wf := PainterWaterField.new()
	assert_true(wf.attach(root, mat), "PainterWaterField attaches to river + boulder map")
	var flow_tex := mat.get_shader_parameter(WaterGlbUtils.FLOW_MAP_PARAM) as ImageTexture
	assert_not_null(flow_tex, "flow texture uploaded on river + boulder map")
	assert_eq(flow_tex.get_format(), Image.FORMAT_RGBA8, "flow texture uses RGBA8 with obstacles")
	assert_true(
		bool(mat.get_shader_parameter(WaterGlbUtils.FLOW_HAS_OBSTACLES_PARAM)),
		"water_flow_has_obstacles enabled for RGBA8 obstacle flow"
	)
	var img := flow_tex.get_image()
	var non_zero_bow := 0
	var non_zero_wake := 0
	var data := img.get_data()
	for k in range(0, data.size(), 4):
		if data[k + 2] > 16:
			non_zero_bow += 1
		if data[k + 3] > 16:
			non_zero_wake += 1
	assert_gt(non_zero_bow, 4, "uploaded RGBA8 flow carries bow-wave proximity in B")
	assert_gt(non_zero_wake, 4, "uploaded RGBA8 flow carries downstream wake in A")
	wf.detach()


# --- 2, 3, 4. Shaders, zero new Metal varyings & wet-bank binding ---------------------


func test_w1_shaders_compile_features_and_preserve_zero_new_metal_varyings() -> void:
	# Water shader: <= 6 user / <= 21 Metal slots, ph_off, gentle-shore lap, bow/wake, no copy.
	var water_src := FileAccess.get_file_as_string(WATER_SHADER)
	var water_var := _count_varyings(WATER_SHADER)
	assert_lte(water_var, 6, "painter_water user varyings <= 6 (got %d)" % water_var)
	assert_lte(water_var + METAL_BUILTIN_VARYINGS, 21, "painter_water Metal slots <= 21/31")
	assert_true(
		water_src.contains("float ph_off = be_n2(p * 0.15);"), "ph_off jitter in flow_blobs_t"
	)
	assert_true(water_src.contains("shore_slope_est < 0.5"), "gentle-shore (slope < 0.5) lapping")
	assert_true(
		water_src.contains("uniform bool water_flow_has_obstacles"),
		"water_flow_has_obstacles guards RG8 vs RGBA8 bow/wake reads"
	)
	assert_true(water_src.contains("flow_tex.b"), "analytical bow-wave reads flow.b")
	assert_true(water_src.contains("flow_tex.a"), "analytical V-wake reads flow.a")
	assert_false(water_src.contains("hint_screen_texture"), "water shader uses zero screen copies")

	# Ground shaders: shallow caustics, Low-quality gate, excluded from bake, <= 12 user / <= 27 Metal.
	var ground_src := FileAccess.get_file_as_string(GROUND_BODY)
	var ground_var := _count_varyings(GROUND_BODY)
	assert_lte(ground_var, 12, "painter_ground_body user varyings <= 12 (got %d)" % ground_var)
	assert_lte(ground_var + METAL_BUILTIN_VARYINGS, 27, "ground Metal slots <= 27/31")
	assert_true(ground_src.contains("float shallow_caustics("), "2-octave shallow_caustics defined")
	assert_true(
		ground_src.contains("!water_quality_skip_fine_detail"),
		"shallow caustics gated off on Low quality"
	)
	assert_false(
		ground_src.contains("hint_screen_texture"), "ground shader uses zero screen copies"
	)
	for path in GROUND_SHADERS:
		var sh := load(path) as Shader
		assert_not_null(sh, "%s loads" % path)
		assert_true(sh.get_rid().is_valid(), "%s compiles" % path)

	# Structure & prop shaders: 0.35 m wet-bank darkening, 0 new varyings.
	var common_src := FileAccess.get_file_as_string(STRUCTURE_COMMON)
	var prop_src := FileAccess.get_file_as_string(PROP_SHADER)
	assert_true(
		common_src.contains("const float WET_BANK_HEIGHT_M = 0.35;"), "0.35m wet-bank height"
	)
	assert_true(
		common_src.contains("void wet_bank_apply("), "shared wet_bank_apply in structure common"
	)
	assert_true(
		prop_src.contains("const float WET_BANK_HEIGHT_M = 0.35;"), "0.35m wet-bank in prop"
	)
	assert_lte(_count_varyings(STRUCTURE_SHADER), 14, "painter_structure <= 14 user (29/31 Metal)")
	assert_lte(
		_count_varyings(MANNER_SHADER), 12, "painter_structure_manner <= 12 user (27/31 Metal)"
	)
	assert_lte(_count_varyings(YARD_SHADER), 8, "painter_yard <= 8 user (23/31 Metal)")
	assert_lte(_count_varyings(PROP_SHADER), 10, "painter_prop <= 10 user (25/31 Metal)")
	for path in [STRUCTURE_SHADER, MANNER_SHADER, YARD_SHADER, PROP_SHADER]:
		var sh := load(path) as Shader
		assert_not_null(sh, "%s loads" % path)
		assert_true(sh.get_rid().is_valid(), "%s compiles" % path)


func test_painter_surfaces_binds_wet_bank_uniforms_to_structures_and_props() -> void:
	var doc := _make_river_doc(20)
	var map := Node3D.new()
	add_child_autofree(map)
	var terrain := AuthoredTerrain.create(doc)
	map.add_child(terrain)
	terrain.refresh_water_dressing()
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, {"sheet": "core", "mood": "summer", "elevation": 50.0}))
	var bld := surfaces.buildings()
	var vil: PainterVillage = surfaces._village
	assert_not_null(bld, "PainterBuildings created")
	assert_not_null(vil, "PainterVillage created")
	var wall_mat: ShaderMaterial = bld._material("wall_stone")
	var prop_mat: ShaderMaterial = vil._prop_material("stone")
	assert_true(
		bool(wall_mat.get_shader_parameter(&"water_present")), "structure gets water_present"
	)
	assert_not_null(
		wall_mat.get_shader_parameter(&"water_weights"), "structure gets water_weights texture"
	)
	assert_true(
		bool(wall_mat.get_shader_parameter(&"water_level_map_present")),
		"structure gets water_level_map_present"
	)
	assert_true(bool(prop_mat.get_shader_parameter(&"water_present")), "prop gets water_present")
	assert_not_null(prop_mat.get_shader_parameter(&"water_weights"), "prop gets water_weights")
	assert_true(
		bool(prop_mat.get_shader_parameter(&"water_level_map_present")),
		"prop gets water_level_map_present"
	)
	surfaces.release()
	await get_tree().process_frame
	assert_false(
		bool(wall_mat.get_shader_parameter(&"water_present")),
		"structure water_present cleared on release"
	)
	assert_false(
		bool(prop_mat.get_shader_parameter(&"water_present")),
		"prop water_present cleared on release"
	)


# --- 5. PainterWaterDebris advection, bank bounce, season tinting & CPU budget --------


func test_water_debris_advection_bank_bounce_season_tinting_and_low_quality_gate() -> void:
	var map := Node3D.new()
	add_child_autofree(map)
	var nx := 65
	var nz := 65
	var origin := Vector2(-8.0, -8.0)
	var step := Vector2(0.25, 0.25)
	var f := _make_synthetic_field(nx, nz, origin, step)
	var rg := _make_uniform_flow_rg(nx, nz, 0.85, 0.0)
	var state := {"sheet": "core", "mood": "summer", "elevation": 55.0}

	var debris := PainterWaterDebris.new()
	debris.sync(map, f, rg, Vector2i(nx, nz), state)
	assert_true(debris.is_active(), "debris active on wet map")
	assert_not_null(debris.node, "single MultiMeshInstance3D attached")
	assert_gte(debris.instance_count, PainterWaterDebris.MIN_INSTANCES, "count >= 64")
	assert_lte(debris.instance_count, PainterWaterDebris.MAX_INSTANCES, "count <= 256")

	# Downstream advection along +X flow.
	debris.set_particle(0, Vector2(-2.0, 0.0), Vector2(0.5, 0.0))
	for _step in 10:
		debris.step(0.05)
	var p_after := debris.particle_xz(0)
	assert_gt(p_after.x, -1.75, "particle advects downstream along +X flow (x=%.3f)" % p_after.x)

	# Shore SDF bank bounce: place particle near +Z bank (z = 3.88 -> shore = 0.12 < 0.25) moving
	# into the bank (+Z); verify it bounces inward toward open water (z decreases).
	debris.set_particle(1, Vector2(0.0, 3.88), Vector2(0.2, 0.6))
	debris.step(0.05)
	var p_bounced := debris.particle_xz(1)
	assert_lt(
		p_bounced.y,
		3.88,
		"particle near bank (shore < 0.25 m) bounces gently inward (z=%.3f)" % p_bounced.y
	)

	# Season tinting from core.sheet: Summer vs Autumn vs Winter palettes differ distinctly.
	var sheet := PainterSheet.load_sheet("core")
	var pal_summer := PainterWaterDebris.season_palette(sheet, "summer", 55.0)
	var pal_autumn := PainterWaterDebris.season_palette(sheet, "autumn", 40.0)
	var pal_winter := PainterWaterDebris.season_palette(sheet, "winter", 30.0)
	assert_gt(pal_summer.size(), 0, "summer palette populated from core.sheet")
	assert_gt(pal_autumn.size(), 0, "autumn palette populated from core.sheet")
	assert_gt(pal_winter.size(), 0, "winter palette populated from core.sheet")
	# Summer leaf is green-dominant (g > r); Autumn leaf is warmer (r > b); Winter ice is bright cool.
	assert_gt(pal_summer[0].g, pal_summer[0].r, "summer leaf tinted green from core.sheet")
	assert_gt(pal_autumn[0].r, pal_autumn[0].b, "autumn leaf tinted amber/warm from core.sheet")
	assert_gt(pal_winter[0].b, 0.7, "winter ice chip tinted pale cool ice from core.sheet")
	assert_ne(pal_summer[0], pal_autumn[0], "summer vs autumn debris tint differs")
	assert_ne(pal_autumn[0], pal_winter[0], "autumn vs winter debris tint differs")

	# Benchmark CPU cost per frame (median of 15 steps).
	var times_us: Array[int] = []
	for _k in 15:
		debris.step(0.016)
		times_us.append(debris.last_step_usec)
	times_us.sort()
	var median_ms := float(times_us[7]) / 1000.0
	gut.p(
		(
			"PainterWaterDebris.step(0.016) (%d instances): median=%.4f ms"
			% [debris.instance_count, median_ms]
		)
	)
	assert_lt(
		median_ms,
		TimingBudget.limit(0.04),
		"PainterWaterDebris CPU step < 0.04 ms (got %.4f ms)" % median_ms
	)

	# Low water quality disables debris cleanly.
	RenderingServer.global_shader_parameter_set(&"water_quality_skip_fine_detail", true)
	Engine.set_meta(&"water_quality_skip_fine_detail", true)
	debris.step(0.016)
	assert_false(debris.is_active(), "debris disables on Low quality")
	assert_false(debris.node.visible, "debris MultiMesh hidden on Low quality")
	RenderingServer.global_shader_parameter_set(&"water_quality_skip_fine_detail", false)
	Engine.set_meta(&"water_quality_skip_fine_detail", false)

	# Dry map disables debris cleanly.
	var dry := WaterField.new()
	dry.size = Vector2i(16, 16)
	dry.origin = Vector2(-4.0, -4.0)
	dry.step = Vector2(0.5, 0.5)
	dry.w = PackedFloat32Array()
	dry.w.resize(256)
	dry.w.fill(WaterGeometry.DRY)
	dry.ew = dry.w.duplicate()
	dry.shore = PackedFloat32Array()
	dry.shore.resize(256)
	dry.shore.fill(-4.0)
	debris.sync(map, dry, PackedByteArray(), Vector2i.ZERO, state)
	assert_false(debris.is_active(), "debris disables cleanly on dry map")
	assert_eq(debris.instance_count, 0, "dry map uses 0 debris instances")

	debris.release()
	assert_null(debris.node, "release() frees MultiMeshInstance3D")
