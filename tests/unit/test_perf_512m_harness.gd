extends GutTest

## Fast deterministic unit tests for the PERF-0 512 m benchmark harness (tools/bench/perf_512m.gd).
## Runs on a small 50 ft map for smoke verification so CI stays fast while verifying spec geometry,
## quantile math, JSON schema validation, bottleneck ranking, and end-to-end CPU measurement.

const Bench := preload("res://tools/bench/perf_512m.gd")
const Report := preload("res://tools/bench/perf_512m_report.gd")
const ScratchDir := preload("res://tests/unit/scratch_dir.gd")


func test_parse_args_defaults_and_overrides() -> void:
	var defaults := Bench.parse_args(PackedStringArray())
	assert_eq(int(defaults["size_ft"]), 1680)
	assert_eq(int(defaults["seed"]), 1234)
	assert_eq(String(defaults["biome_id"]), "temperate_forest_summer_s1")
	assert_eq(String(defaults["landform"]), "valley")
	assert_eq(String(defaults["mode"]), "both")
	assert_false(bool(defaults["cpu_only"]))
	assert_eq(defaults["resolution"], Vector2i(1920, 1080))

	var custom := (
		Bench
		. parse_args(
			PackedStringArray(
				[
					"--size-ft=200",
					"--seed",
					"4242",
					"--biome=boreal_taiga_summer_s1",
					"--landform=hilltop",
					"--mode=play",
					"--gpu-frames=30",
					"--settle=8",
					"--resolution=1280x720",
					"--out=user://bench/custom.json",
					"--cpu-only",
					"--skip-edits",
				]
			)
		)
	)
	assert_eq(int(custom["size_ft"]), 200)
	assert_eq(int(custom["seed"]), 4242)
	assert_eq(String(custom["biome_id"]), "boreal_taiga_summer_s1")
	assert_eq(String(custom["landform"]), "hilltop")
	assert_eq(String(custom["mode"]), "play")
	assert_eq(int(custom["gpu_frames"]), 30)
	assert_eq(int(custom["settle_frames"]), 8)
	assert_eq(custom["resolution"], Vector2i(1280, 720))
	assert_eq(String(custom["out_path"]), "user://bench/custom.json")
	assert_true(bool(custom["cpu_only"]))
	assert_true(bool(custom["skip_edits"]))


func test_build_spec_512m_dimensions() -> void:
	var spec := Bench.build_spec(Bench.parse_args(PackedStringArray()))
	assert_eq(int(spec["size_ft"]), 1680)
	assert_eq(int(spec["cells_x"]), 336)
	assert_eq(int(spec["cells_z"]), 336)
	assert_almost_eq(float(spec["extent_m"]), 512.06, 0.02)
	assert_eq(int(spec["samples_x"]), 2049)
	assert_eq(int(spec["samples_z"]), 2049)
	assert_eq(int(spec["derive_samples_x"]), 4097)
	assert_eq(int(spec["derive_samples_z"]), 4097)
	var views: Array = spec["camera_views"]
	assert_eq(views.size(), 4)
	assert_almost_eq(float(views[0]["size_m"]), 18.0, 0.001)
	assert_almost_eq(float(views[1]["size_m"]), 60.0, 0.001)
	assert_almost_eq(float(views[2]["size_m"]), 150.0, 0.001)
	assert_almost_eq(float(views[3]["size_m"]), 320.0, 0.001)


func test_stats_of_deterministic_quantiles() -> void:
	var empty := Bench.stats_of(PackedFloat64Array())
	assert_eq(int(empty["n"]), 0)
	assert_almost_eq(float(empty["median_ms"]), 0.0, 1e-6)

	var series := PackedFloat64Array([10.0, 2.0, 8.0, 4.0, 6.0, 12.0, 14.0, 16.0, 18.0, 20.0])
	var st := Bench.stats_of(series)
	assert_eq(int(st["n"]), 10)
	assert_almost_eq(float(st["min_ms"]), 2.0, 1e-3)
	assert_almost_eq(float(st["mean_ms"]), 11.0, 1e-3)
	assert_almost_eq(float(st["median_ms"]), 12.0, 1e-3)
	assert_almost_eq(float(st["p95_ms"]), 20.0, 1e-3)
	assert_almost_eq(float(st["worst_ms"]), 20.0, 1e-3)


func test_validate_report_rejects_bad_schema() -> void:
	var bad_errs := Bench.validate_report({})
	assert_gt(bad_errs.size(), 5, "empty report fails multiple schema checks")

	var neg := {
		"schema_version": Bench.SCHEMA_VERSION,
		"meta": {"rendering_method": "mobile", "headless": true, "native_available": true},
		"spec": {"cells_x": 10, "extent_m": 15.24},
		"creation_open":
		{
			"new_map_ms": -1.0,
			"ground_grid_build_ms": 0.0,
			"terrain_collision_build_ms": 0.0,
			"painter_surfaces_zones_ms": 0.0,
			"water_warm_ms": 0.0,
			"total_open_ms": 0.0,
		},
		"authoring_edits": {},
		"gpu_sweep": {},
		"scene_inventory": {},
		"bottlenecks": [],
	}
	var neg_errs := Bench.validate_report(neg)
	assert_eq(neg_errs.size(), 1)
	assert_true(neg_errs[0].contains("new_map_ms"))


func test_rank_bottlenecks_orders_and_tags_surprises() -> void:
	var sample := {
		"creation_open":
		{
			"total_open_ms": 4200.0,
			"new_map_ms": 1800.0,
			"terra_derive_full_ms": 300.0,
			"paint_starting_cover_ms": 950.0,
			"paint_sparse_ms": 620.0,
			"terrain_collision_build_ms": 280.0,
			"ground_grid_build_ms": 150.0,
			"painter_surfaces_zones_ms": 190.0,
			"scatter_regen_ms": 2400.0,
		},
		"authoring_edits":
		{
			"sculpt_stroke": {"worst_ms": 22.5, "settle_ms": 45.0},
			"paint_stroke": {"first_dab_ms": 19.0, "mean_ms": 4.0},
			"water_stroke": {"worst_ms": 28.0, "flow_upload_ms": 12.0},
			"atmosphere_scrub": {"worst_ms": 9.5, "mean_ms": 6.0},
			"painter_occlusion":
			{
				"full_total_ms": 120.0,
				"collect_ms": 40.0,
				"bake_ms": 60.0,
				"upload_ms": 5.0,
				"dabs_ms": 15.0,
			},
			"prop_move_far_from_water": {"total_ms": 14.0, "water_flow_refreshed": true},
		},
		"gpu_sweep":
		{
			"play":
			{
				"overview_320m":
				{
					"gpu_ms": {"median_ms": 34.0},
					"draw_calls": 1800,
					"primitives": 4500000,
					"video_mem_mb": 1450.0,
				},
			},
		},
	}
	var ranked := Bench.rank_bottlenecks(sample)
	assert_eq(ranked.size(), 10, "capped at Top 10")
	assert_eq(int(ranked[0]["rank"]), 1)
	assert_eq(int(ranked[9]["rank"]), 10)
	var has_gpu := false
	var has_surprise := false
	for row: Dictionary in ranked:
		if String(row["category"]) == "gpu_frame":
			has_gpu = true
		if bool(row["is_surprise"]):
			has_surprise = true
	assert_true(has_gpu, "GPU frame bottleneck appears in Top 10")
	assert_true(has_surprise, "surprises above threshold are flagged")


func test_small_cpu_smoke_produces_valid_json_report() -> void:
	var report := Bench.run_small_cpu_smoke(self, 50, 1234)
	var errs := Bench.validate_report(report)
	assert_eq(errs.size(), 0, "schema valid: %s" % ", ".join(errs))

	var spec: Dictionary = report["spec"]
	assert_eq(int(spec["cells_x"]), 10)
	assert_eq(int(spec["size_ft"]), 50)

	var open_d: Dictionary = report["creation_open"]
	assert_gt(float(open_d["new_map_ms"]), 0.0, "new_map_ms measured")
	assert_gte(float(open_d["paint_starting_cover_ms"]), 0.0)
	assert_gte(float(open_d["paint_sparse_ms"]), 0.0)

	if TerraCore.native_available():
		assert_gt(float(open_d["terra_derive_full_ms"]), 0.0, "native derive_full measured")
		var stages: Dictionary = open_d["terra_derive_stages_usec"]
		assert_gt(stages.size(), 0, "native stage breakdown recorded")
		assert_gt(float(open_d["terra_derive_memory_mb"]), 0.0, "native derive memory recorded")
		assert_gte(float(open_d["ground_grid_build_ms"]), 0.0)
		assert_gte(float(open_d["terrain_collision_build_ms"]), 0.0)

	var encoded := JSON.stringify(report)
	var decoded: Variant = JSON.parse_string(encoded)
	assert_true(decoded is Dictionary, "JSON round-trips to Dictionary")
	assert_eq(int((decoded as Dictionary)["schema_version"]), Bench.SCHEMA_VERSION)


func test_safe_mem_mb_guards_uint64_underflow() -> void:
	assert_almost_eq(Bench.safe_mem_mb(0.0), 0.0, 1e-6)
	assert_almost_eq(Bench.safe_mem_mb(1048576.0 * 256.5), 256.5, 1e-3)
	assert_almost_eq(Bench.safe_mem_mb(-1024.0), -1.0, 1e-6)
	assert_almost_eq(Bench.safe_mem_mb(1.8446744e19), -1.0, 1e-6)
	assert_almost_eq(Bench.safe_mem_mb(INF), -1.0, 1e-6)
	assert_almost_eq(Bench.safe_mem_mb(NAN), -1.0, 1e-6)


func test_write_json_returns_bool_on_success_and_failure() -> void:
	assert_false(Bench.write_json("", {"ok": true}), "empty path fails cleanly")
	var scratch := "user://test_perf_512m_json_%d" % OS.get_process_id()
	var path := scratch.path_join("out.json")
	assert_true(Bench.write_json(path, {"schema_version": 1}), "valid path writes JSON")
	assert_true(FileAccess.file_exists(path))
	ScratchDir.clear(scratch)


func test_scene_inventory_separates_shadows_only_and_bush_vs_tree() -> void:
	var vp := SubViewport.new()
	add_child_autofree(vp)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 320.0
	vp.add_child(cam)

	var blockin_shader := load("res://painter/shaders/painter_tree_blockin.gdshader") as Shader
	var imp_shader := load("res://painter/shaders/painter_tree_impostor.gdshader") as Shader
	var mat_tree := ShaderMaterial.new()
	mat_tree.shader = blockin_shader
	var mat_imp := ShaderMaterial.new()
	mat_imp.shader = imp_shader

	var tri_mesh := ArrayMesh.new()
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
	tri_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)

	for spec_row: Array in [
		["PainterBush_0_0", mat_tree, GeometryInstance3D.SHADOW_CASTING_SETTING_ON, 4],
		["PainterTree_0_0", mat_tree, GeometryInstance3D.SHADOW_CASTING_SETTING_ON, 3],
		["PainterTree_0_0_sh", mat_tree, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY, 5],
		["TreeImpostor_0_0", mat_imp, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, 6],
	]:
		var mmi := MultiMeshInstance3D.new()
		mmi.name = String(spec_row[0])
		mmi.material_override = spec_row[1] as Material
		mmi.cast_shadow = int(spec_row[2]) as GeometryInstance3D.ShadowCastingSetting
		var mm := MultiMesh.new()
		mm.mesh = tri_mesh
		mm.instance_count = int(spec_row[3])
		mmi.multimesh = mm
		vp.add_child(mmi)

	var inv := Report.collect_scene_inventory(vp, cam, vp, null)
	assert_almost_eq(float(inv["camera_size_m"]), 320.0, 1e-3)
	var sub: Dictionary = inv["subsystems"]
	assert_eq(int(sub["visible_draw_nodes"]), 3)
	assert_eq(int(sub["shadows_only_nodes"]), 1)
	assert_eq(int(sub["shadows_only_triangles"]), 5)
	assert_eq(int(sub["painter_bush_nodes"]), 1)
	assert_eq(int(sub["painter_bush_instances"]), 4)
	assert_eq(int(sub["painter_tree_live_nodes"]), 1)
	assert_eq(int(sub["painter_tree_live_instances"]), 3)
	assert_eq(int(sub["painter_tree_impostor_nodes"]), 1)
	assert_eq(int(sub["painter_tree_impostor_instances"]), 6)
	assert_eq(int(sub["painter_tree_shadows_only_nodes"]), 1)
	assert_eq(int(sub["painter_tree_shadows_only_triangles"]), 5)
	var has_sh_cls := false
	for row: Dictionary in inv["shader_classes"]:
		if String(row["name"]).ends_with(":shadows_only"):
			has_sh_cls = true
	assert_true(has_sh_cls, "SHADOWS_ONLY class separated cleanly")
