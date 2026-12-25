extends GutTest

## Unit tests for the PERF-6 RenderingDevice GPU compute spike (tools/bench/gpu_derive_spike.gd
## and tools/bench/shaders/spike_*.glsl).
##
## Headless-safe: validates real glslang SPIR-V bytecode compilation via RDShaderFile, pure
## halo/parity/corpus helpers, and CPU C++17 reference parity under --headless, and cleanly
## skips live RenderingDevice dispatch when no GPU RenderingDevice is available (while verifying
## full & dirty-rect GPU-vs-CPU parity whenever a windowed RenderingDevice is present).

const Spike := preload("res://tools/bench/gpu_derive_spike.gd")


func test_all_spike_compute_shaders_compile_to_valid_spirv() -> void:
	assert_eq(Spike.SHADER_PATHS.size(), 4, "four spike GLSL compute shaders registered")
	for key: String in Spike.SHADER_PATHS:
		var path: String = Spike.SHADER_PATHS[key]
		var info := Spike.validate_shader_file(path)
		assert_true(bool(info["exists"]), "%s exists on disk" % path)
		assert_true(bool(info["has_compute_tag"]), "%s starts with #[compute]" % path)
		assert_true(bool(info["has_version_450"]), "%s targets #version 450" % path)
		assert_true(bool(info["rd_shader_loaded"]), "%s loads as RDShaderFile" % path)
		assert_eq(String(info["base_error"]), "", "%s has no RDShaderFile base error" % path)
		assert_eq(String(info["compile_error"]), "", "%s compiles without SPIR-V errors" % path)
		assert_gt(int(info["spirv_bytes"]), 1000, "%s emits non-trivial SPIR-V bytecode" % path)


func test_parse_args_stats_and_safe_mem_guard() -> void:
	var defaults := Spike.parse_args(PackedStringArray())
	assert_false(bool(defaults["quick"]))
	assert_false(bool(defaults["cpu_only"]))
	assert_eq(int(defaults["iters"]), 10)
	assert_eq(String(defaults["out_path"]), "")

	var custom := Spike.parse_args(
		PackedStringArray(["--quick", "--cpu-only", "--out=/tmp/a.json", "--iters=7"])
	)
	assert_true(bool(custom["quick"]))
	assert_true(bool(custom["cpu_only"]))
	assert_eq(int(custom["iters"]), 7)
	assert_eq(String(custom["out_path"]), "/tmp/a.json")

	var empty_st := Spike.stats_of(PackedFloat64Array())
	assert_eq(int(empty_st["n"]), 0)
	var st := Spike.stats_of(PackedFloat64Array([9.0, 1.0, 5.0, 3.0, 7.0]))
	assert_eq(int(st["n"]), 5)
	assert_almost_eq(float(st["min_ms"]), 1.0, 1e-3)
	assert_almost_eq(float(st["median_ms"]), 5.0, 1e-3)
	assert_almost_eq(float(st["mean_ms"]), 5.0, 1e-3)
	assert_almost_eq(float(st["worst_ms"]), 9.0, 1e-3)

	assert_almost_eq(Spike.safe_mem_mb(10485760.0), 10.0, 1e-3)
	assert_almost_eq(Spike.safe_mem_mb(-1.0), -1.0, 1e-6, "rejects negative VRAM counter")
	assert_almost_eq(Spike.safe_mem_mb(1.8e19), -1.0, 1e-6, "rejects Metal uint64 underflow")


func test_shd_dirty_halos_and_heightfield_determinism() -> void:
	var hl := Spike.shd_dirty_halos(Rect2i(20, 30, 16, 16), 129, 129)
	assert_eq(hl["pack"], Rect2i(20, 30, 16, 16))
	assert_eq(hl["smooth"], Rect2i(18, 28, 20, 20))
	assert_eq(hl["blur1"], Rect2i(16, 26, 24, 24))

	var edge := Spike.shd_dirty_halos(Rect2i(0, 0, 8, 8), 65, 65)
	assert_eq(edge["blur1"], Rect2i(0, 0, 12, 12), "halo clamps cleanly to map origin")

	var h0 := Spike.make_heightfield(33, 33, 0.25, 1234)
	var h1 := Spike.make_heightfield(33, 33, 0.25, 1234)
	assert_eq(h0.size(), 33 * 33)
	assert_eq(h0, h1, "synthetic heightfield is deterministic")
	var lo := 1.0e9
	var hi := -1.0e9
	for v: float in h0:
		assert_true(is_finite(v), "height sample is finite")
		lo = minf(lo, v)
		hi = maxf(hi, v)
	assert_gt(hi - lo, 1.0, "heightfield has non-trivial relief")


func test_compare_rgbah_bytes_metrics_and_region_mask() -> void:
	var w := 4
	var h := 4
	var ref_b := PackedByteArray()
	ref_b.resize(w * h * 8)
	for i in w * h:
		ref_b.encode_half(i * 8, 0.5)
		ref_b.encode_half(i * 8 + 2, -0.25)
		ref_b.encode_half(i * 8 + 4, 0.125)
		ref_b.encode_half(i * 8 + 6, 0.75)

	var same := Spike.compare_rgbah_bytes(ref_b, ref_b, w, h)
	assert_true(bool(same["ok"]))
	assert_almost_eq(float(same["max_err"]), 0.0, 1e-6)
	assert_almost_eq(float(same["exact_half_match_pct"]), 100.0, 1e-3)
	assert_almost_eq(float(same["psnr_db"]), 999.0, 1e-3)

	var pert := ref_b.duplicate()
	pert.encode_half(0, 0.75)
	var diff_all := Spike.compare_rgbah_bytes(ref_b, pert, w, h)
	assert_almost_eq(float(diff_all["max_err"]), 0.25, 1e-3)
	assert_lt(float(diff_all["psnr_db"]), 60.0)

	var diff_sub := Spike.compare_rgbah_bytes(ref_b, pert, w, h, Rect2i(1, 1, 3, 3))
	assert_almost_eq(float(diff_sub["max_err"]), 0.0, 1e-6, "region mask excludes (0,0)")

	var bad_sz := Spike.compare_rgbah_bytes(ref_b, PackedByteArray([0, 1]), w, h)
	assert_false(bool(bad_sz["ok"]))


func test_shd_cpu_reference_native_vs_gdscript_parity() -> void:
	var doc := MapDocument.new()
	doc.size_cells = Vector2i(16, 16)
	var w := doc.samples_x()
	var d := doc.samples_z()
	doc.heights = Spike.make_heightfield(w, d, doc.sample_step().x, 1234)

	var gsf := GroundShadeField.new()
	gsf.bake(doc)
	assert_eq(gsf.bytes().size(), w * d * 8)

	if not TerraCore.native_available():
		pass_test("TerraDerive unavailable; verified GDScript GroundShadeField reference")
		return

	var drv := TerraCore.make_derive(doc)
	assert_not_null(drv)
	drv.set_prim(1, TerraCore.PLANE, PackedFloat32Array([2.0, 0.01, -0.02]))
	drv.set_prim(2, TerraCore.HILL, PackedFloat32Array([0.0, 0.0, 4.5, 6.0, 2.2]))
	assert_true(TerraCore.set_painted(drv, doc))
	drv.derive_full()
	doc.heights = drv.doc_heights()
	gsf.bake(doc)
	var native_shd := drv.painted_bytes("SHD", Rect2i())
	var par := Spike.compare_rgbah_bytes(native_shd, gsf.bytes(), w, d)
	assert_true(bool(par["ok"]))
	assert_almost_eq(float(par["max_err"]), 0.0, 1e-6, "C++17 TerraDerive SHD matches GDScript")
	assert_almost_eq(float(par["exact_half_match_pct"]), 100.0, 1e-3)


func test_occ_corpus_perturbation_and_cpu_reference() -> void:
	var corpus := Spike.make_occ_marks(64.0, 120, 128, 1234)
	var flat: PackedFloat32Array = corpus["marks_flat"]
	var orig: Vector2 = corpus["origin"]
	var sz: Vector2i = corpus["size"]
	var st: float = corpus["step_m"]
	assert_eq(flat.size(), 120 * 12)
	assert_eq(sz, Vector2i(128, 128))

	var pert := Spike.perturb_occ_marks(flat, orig, sz, st, 2, 2.0)
	assert_eq(int(pert["moved_count"]), 2)
	assert_true((pert["dirty_rect"] as Rect2i).has_area())
	assert_ne(pert["marks_flat"], flat)

	if not WaterBodiesNative.occlusion_active():
		pass_test("TTWaterBodiesNative occlusion unavailable; corpus & perturbation verified")
		return

	var data := PackedFloat32Array()
	data.resize(sz.x * sz.y * 4)
	var res := (
		WaterBodiesNative
		. bake_occlusion(
			{
				"origin": orig,
				"size": sz,
				"texel_m": st,
				"prev_origin": orig,
				"prev_size": Vector2i.ZERO,
				"prev_texel_m": 0.0,
				"prev_marks": PackedFloat32Array(),
				"new_marks": flat,
				"pack_rgbah": true,
				"force_pack_rgbah": true,
			},
			data
		)
	)
	var rgbah: PackedByteArray = res["rgbah"]
	assert_eq(rgbah.size(), sz.x * sz.y * 8)
	var self_par := Spike.compare_rgbah_bytes(rgbah, rgbah, sz.x, sz.y)
	assert_true(bool(self_par["ok"]))
	assert_eq(int(self_par["non_finite"]), 0)


func test_gpu_local_rd_parity_or_clean_headless_skip() -> void:
	var doc := MapDocument.new()
	doc.size_cells = Vector2i(16, 16)
	var w := doc.samples_x()
	var d := doc.samples_z()
	var step := doc.sample_step()
	doc.heights = Spike.make_heightfield(w, d, step.x, 1234)
	var gsf := GroundShadeField.new()
	gsf.bake(doc)

	var shd_gpu := Spike.run_shd_local_once(doc.heights, w, d, step)
	if not bool(shd_gpu["available"]):
		assert_eq(DisplayServer.get_name(), "headless", "no local RD only expected under headless")
		pass_test("Skipped live GPU compute dispatch under --headless (no RenderingDevice)")
		return

	assert_true(bool(shd_gpu["ok"]), "SHD local RD run succeeded: %s" % str(shd_gpu.get("error")))
	var shd_par := Spike.compare_rgbah_bytes(gsf.bytes(), shd_gpu["bytes"], w, d)
	assert_true(bool(shd_par["ok"]))
	assert_gt(float(shd_par["psnr_db"]), 95.0, "SHD GPU vs CPU PSNR > 95 dB")
	assert_lt(float(shd_par["max_err"]), 0.005, "SHD GPU vs CPU max error < 0.005")

	# Verify incremental dirty-rect SHD dispatch matches full CPU reference inside the dirty rect.
	var dr := Rect2i(16, 16, 32, 32)
	var shd_dirty := Spike.run_shd_local_once(doc.heights, w, d, step, dr)
	assert_true(bool(shd_dirty["ok"]))
	var dr_par := Spike.compare_rgbah_bytes(gsf.bytes(), shd_dirty["bytes"], w, d, dr)
	assert_lt(float(dr_par["max_err"]), 0.005, "SHD dirty-rect GPU matches CPU reference")

	if WaterBodiesNative.occlusion_active():
		var corpus := Spike.make_occ_marks(64.0, 120, 128, 1234)
		var sz: Vector2i = corpus["size"]
		var orig: Vector2 = corpus["origin"]
		var st: float = corpus["step_m"]
		var data := PackedFloat32Array()
		data.resize(sz.x * sz.y * 4)
		var cpu_res := (
			WaterBodiesNative
			. bake_occlusion(
				{
					"origin": orig,
					"size": sz,
					"texel_m": st,
					"prev_origin": orig,
					"prev_size": Vector2i.ZERO,
					"prev_texel_m": 0.0,
					"prev_marks": PackedFloat32Array(),
					"new_marks": corpus["marks_flat"],
					"pack_rgbah": true,
					"force_pack_rgbah": true,
				},
				data
			)
		)
		var occ_gpu := Spike.run_occ_local_once(cpu_res["sorted_marks"], orig, sz, st)
		assert_true(bool(occ_gpu["ok"]))
		assert_eq(int(occ_gpu["overflow"]), 0)
		var occ_par := Spike.compare_rgbah_bytes(cpu_res["rgbah"], occ_gpu["bytes"], sz.x, sz.y)
		assert_true(bool(occ_par["ok"]))
		assert_gt(float(occ_par["rg_psnr_db"]), 75.0, "occ_map GPU vs CPU RG PSNR > 75 dB")
		var rgba_err: Array = occ_par["max_err_rgba"]
		assert_lt(float(rgba_err[0]), 0.002, "occ_map R (POOL) max error < 0.002")
		assert_lt(float(rgba_err[1]), 0.002, "occ_map G (CORE) max error < 0.002")
