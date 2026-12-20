extends GutTest

## Unit coverage for RGBA32F piece_tex packing & atlas growth, watercolor cavity/wash-edge vertex
## masks, manner shader varying budget (<= 12 user varyings / 27/31 Metal slots), cylindrical and
## profile procgen frames with mesh digest parity, and native C++ TTMannerNative MD5 parity.


func after_each() -> void:
	ProcgenMannerFit.force_gdscript = false
	PlantGeometry.force_gdscript_flush = false


func test_piece_tex_packing_and_atlas_growth() -> void:
	var wall := {
		"id": "wall/side0",
		"kind": "wall_face",
		"u_len": 6.0,
		"v_len": 3.0,
		"course": 0.3,
		"accent": 0.4,
	}
	var cyl := {
		"id": "wall/cyl0",
		"kind": "wall_face",
		"frame": "cylindrical",
		"u_len": 12.5,
		"v_len": 8.0,
		"course": 0.25,
		"accent": 0.6,
	}
	var packed := PackedFloat32Array()
	packed.append_array(
		PainterMannerPieces.pack_record(wall, PainterMannerMesh.code_and_accent(wall))
	)
	packed.append_array(
		PainterMannerPieces.pack_record(cyl, PainterMannerMesh.code_and_accent(cyl))
	)
	assert_eq(PainterMannerPieces.piece_code(packed, 0), 0, "sentinel 0 is unrecorded")
	assert_eq(PainterMannerPieces.piece_code(packed, 1), PainterMannerMesh.CODE_WALL)
	assert_eq(PainterMannerPieces.piece_code(packed, 2), PainterMannerMesh.CODE_WALL)
	assert_gt(packed[0], 0.0, "planar piece encodes positive u_len")
	assert_lt(packed[8], 0.0, "cylindrical wrap_u piece encodes negative u_len")

	var tex := PainterMannerPieces.make_texture(packed)
	var img := tex.get_image()
	assert_eq(img.get_width(), PainterMannerPieces.TEX_WIDTH)
	assert_eq(img.get_format(), Image.FORMAT_RGBAF)
	var sentinel := img.get_pixel(0, 0)
	assert_almost_eq(sentinel.b, 0.0, 1e-5, "slot 0 sentinel code is 0")
	var t_wall := img.get_pixel(2, 0)
	assert_almost_eq(t_wall.r, 6.0, 1e-5, "slot 1 u_len")
	assert_almost_eq(t_wall.g, 3.0, 1e-5, "slot 1 v_len")
	assert_almost_eq(t_wall.b, 1.3, 1e-4, "slot 1 code + course")
	var t_cyl := img.get_pixel(4, 0)
	assert_almost_eq(t_cyl.r, -12.5, 1e-4, "slot 2 cylindrical signed u_len")

	var atlas := PainterMannerPieces.Atlas.new()
	assert_eq(atlas.slot_count(), 1, "atlas starts with sentinel slot 0")
	var b1 := atlas.append(packed)
	assert_eq(b1, 0, "first append has piece_base 0 (pid 1 -> slot 1)")
	var b2 := atlas.append(packed)
	assert_eq(b2, 2, "second append has piece_base 2 (pid 1 -> slot 3)")
	assert_eq(atlas.slot_count(), 5)
	# Force growth past 1 row (256 pieces per row) on the same ImageTexture reference.
	var tex_ref := atlas.texture()
	var big := PackedFloat32Array()
	for i in 300:
		big.append_array(PainterMannerPieces.pack_raw(2.0, 2.0, 1.0, 0.5))
	var b3 := atlas.append(big)
	assert_eq(b3, 4)
	assert_eq(atlas.texture(), tex_ref, "growing rows preserves the bound ImageTexture object")
	assert_gt(tex_ref.get_height(), 1, "atlas grew past 1 row")
	atlas.clear()
	assert_eq(atlas.slot_count(), 1)


func test_manner_shader_varying_budget_and_piece_tex_uniforms() -> void:
	var code := FileAccess.get_file_as_string(PainterMannerHost.SHADER)
	var user_varyings := 0
	for raw_line: String in code.split("\n"):
		var line := raw_line.strip_edges()
		if line.begins_with("varying "):
			user_varyings += 1
	assert_lte(user_varyings, 12, "user varyings <= 12 (measured %d)" % user_varyings)
	assert_true(code.contains("uniform sampler2D piece_tex"), "binds piece_tex")
	assert_true(code.contains("instance uniform int piece_base"), "binds piece_base")
	assert_true(code.contains("texelFetch(piece_tex"), "reads piece_tex via texelFetch")
	assert_true(code.contains("uniform float wash_rim"), "exposes wash_rim mask headroom")
	assert_true(code.contains("uniform float cavity_pool"), "exposes cavity_pool mask headroom")
	assert_true(code.contains("uniform float cutaway_floor"), "exposes multi-floor cutaway_floor")


func test_vertex_cavity_and_wash_edge_sd_masks() -> void:
	var wall := {
		"id": "wall/side0",
		"kind": "wall_face",
		"origin": Vector3.ZERO,
		"u": Vector3.RIGHT,
		"v": Vector3.UP,
		"n": Vector3.BACK,
		"u_len": 6.0,
		"v_len": 3.0,
		"holes": [{"u0": 2.0, "u1": 3.0, "v0": 1.0, "v1": 2.0, "door": false}],
	}
	var sd_center := PainterMannerMesh.wash_edge_sd(Vector2(1.0, 1.5), wall)
	var sd_edge := PainterMannerMesh.wash_edge_sd(Vector2(0.05, 1.5), wall)
	var sd_hole := PainterMannerMesh.wash_edge_sd(Vector2(2.0, 1.5), wall)
	assert_gt(sd_center, 0.9, "center is far from wash edges")
	assert_almost_eq(sd_edge, 0.05, 1e-5, "near corner edge")
	assert_almost_eq(sd_hole, 0.0, 1e-5, "opening edge is a wash boundary")

	var cav_mid := PainterMannerMesh.vertex_cavity(
		Vector3(1.0, 1.5, 0.0), Vector3.BACK, Vector2(1.0, 1.5), sd_center, wall
	)
	var cav_foot := PainterMannerMesh.vertex_cavity(
		Vector3(1.0, 0.02, 0.0), Vector3.BACK, Vector2(1.0, 0.02), 0.02, wall
	)
	var cav_reveal := PainterMannerMesh.vertex_cavity(
		Vector3(2.0, 1.5, 0.0), Vector3.RIGHT, Vector2(2.0, 1.5), 0.0, wall
	)
	assert_gt(cav_foot, cav_mid, "wall foot pools higher cavity than wall center")
	assert_gt(cav_reveal, cav_mid, "recessed reveal pools higher cavity than flat wall")


func test_cylindrical_and_profile_frames_cover_taper_and_curved_roofs_with_mesh_parity() -> void:
	var reg := ProcgenStructureRegistry.new()
	var rect := PackedVector3Array(
		[Vector3(-3.5, 0, -2.5), Vector3(3.5, 0, -2.5), Vector3(3.5, 0, 2.5), Vector3(-3.5, 0, 2.5)]
	)
	var oct := PackedVector3Array()
	for i in 8:
		var a := TAU * float(i) / 8.0
		oct.append(Vector3(cos(a) * 3.0, 0.0, sin(a) * 3.0))
	var cases := [
		["wizard_tower", oct],
		["windmill_tower", oct],
		["windmill_dutch", oct],
		["roundhouse", oct],
		["pagoda_tower", rect],
		["minka", rect],
		["stave_church", rect],
		["gambrel_barn", rect],
		["mansard_townhouse", rect],
	]
	for item in cases:
		var id: String = item[0]
		var pts: PackedVector3Array = item[1]
		var txt := FileAccess.get_file_as_string(
			"res://libraries/core/structures/%s.structure.json" % id
		)
		var doc := PlantGraphDocument.from_json(txt)
		doc.registry = reg
		var i_off := ProcgenStructureInputs.new()
		i_off.guide = ProcgenGuide.polyline(pts, true)
		i_off.env = ProcgenEnvironment.new()
		i_off.seed_value = 11
		i_off.manner = false
		var g_off: PlantGeometry = (
			PlantGraphEvaluator.new(reg).evaluate_structure(doc, i_off, true)["lods"][0]
		)
		var i_on := ProcgenStructureInputs.new()
		i_on.guide = ProcgenGuide.polyline(pts, true)
		i_on.env = ProcgenEnvironment.new()
		i_on.seed_value = 11
		i_on.manner = true
		var g_on: PlantGeometry = (
			PlantGraphEvaluator.new(reg).evaluate_structure(doc, i_on, true)["lods"][0]
		)
		assert_eq(
			ProcgenBuildingCases.digest(g_off),
			ProcgenBuildingCases.digest(g_on),
			"%s: manner preserves mesh digest" % id
		)
		var owned := 0
		for list: Array in ProcgenManner.triangles_by_piece(g_on).values():
			owned += list.size()
		var pct := 100.0 * float(owned) / maxf(float(g_on.triangle_count()), 1.0)
		assert_gte(pct, 99.9, "%s: 100%% manner coverage (got %.1f%%)" % [id, pct])


func test_native_manner_fit_matches_gdscript_byte_for_byte() -> void:
	if not ProcgenMannerFit.native_available():
		pending("native library not built: skipping TTMannerNative parity check")
		return
	var reg := ProcgenStructureRegistry.new()
	var rect := PackedVector3Array(
		[Vector3(0, 0, 0), Vector3(7, 0, 0), Vector3(7, 0, 5), Vector3(0, 0, 5)]
	)
	for style in ["half_timber", "castle_keep"]:
		var doc := ProcgenBuildingStyles.document(style, 5)
		doc.registry = reg
		var inp := ProcgenStructureInputs.new()
		inp.guide = ProcgenGuide.polyline(rect, true)
		inp.env = ProcgenEnvironment.new()
		inp.seed_value = 5
		inp.manner = true
		ProcgenMannerFit.force_gdscript = true
		PlantGeometry.force_gdscript_flush = true
		var g_gd: PlantGeometry = (
			PlantGraphEvaluator.new(reg).evaluate_structure(doc, inp, true)["lods"][0]
		)
		ProcgenMannerFit.force_gdscript = false
		PlantGeometry.force_gdscript_flush = false
		var g_nat: PlantGeometry = (
			PlantGraphEvaluator.new(reg).evaluate_structure(doc, inp, true)["lods"][0]
		)
		assert_eq(
			var_to_bytes(g_nat.manner),
			var_to_bytes(g_gd.manner),
			"%s: TTMannerNative records are byte-identical to GDScript" % style
		)
		assert_eq(
			ProcgenBuildingCases.digest(g_nat),
			ProcgenBuildingCases.digest(g_gd),
			"%s: mesh digest matches" % style
		)
