extends GutTest

## PERF-9 regression, parity, and lifecycle tests:
## 1. Production Main-RD GPU occ_map compute shaders (`painter/shaders/painter_occ_*.glsl`) SPIR-V
##    compilation, >= 99.99% <= 1 FP16 ULP parity vs C++17 occlusion_core, reverse-dependency RID
##    teardown across map switches, and automatic headless/non-RD C++17 fallback.
## 2. PainterOcclusionCollector dirty-cell spatial indexing (skipping non-solid children, mapping
##    render_cell_factor & solid_render_cell_factor, preserving 100% accuracy on ScatterHide
##    in-place MultiMesh.buffer mutations) and per-tree caching.
## 3. PainterGroundField.update_water_level_grid() sparse frontier dilation & incremental
##    dirty-rect bit-exactness vs naive full-grid reference + 512 m incremental speed guard.
## 4. PainterGroundField.retone_plants() bit-exact parity vs PainterPlantTone.tone() plus
##    coalesced async tree-tone & throttled building/village elevation scrubbing.

const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}
const BIOME := "temperate_forest_summer_s1"
const OAK := BIOME + "/Tree_Oak_v0"
const GRASS := BIOME + "/Grass_Grass_v0_temperate_forest"
const BOULDER := BIOME + "/Rock_Boulder_summer_08_temperate_forest"


func before_each() -> void:
	PainterOcclusionGpu.force_cpu = false
	WaterBodiesNative.force_gdscript = false


func after_each() -> void:
	PainterOcclusionGpu.force_cpu = false
	WaterBodiesNative.force_gdscript = false
	for _i in 300:
		if (
			PainterOcclusion.abandoned_count() == 0
			and PainterGroundField.abandoned_count() == 0
			and PainterWaterField.abandoned_count() == 0
		):
			break
		await get_tree().process_frame


# --- Helpers ------------------------------------------------------------------------


static func _naive_water_level_ref(
	sx: int,
	sz: int,
	step: Vector2,
	levels: PackedFloat32Array,
	wf_w: PackedFloat32Array,
	heights: PackedFloat32Array
) -> Dictionary:
	var n := sx * sz
	var stride := maxi(1, ceili(float(maxi(sx, sz)) / 256.0))
	var nx := maxi(2, ceili(float(sx) / float(stride)))
	var nz := maxi(2, ceili(float(sz) / float(stride)))
	var grid := PackedFloat32Array()
	grid.resize(nx * nz)
	grid.fill(-1000.0)
	var has_h := heights.size() == n
	var has_wf_w := wf_w.size() == n
	var dry_cut := WaterGeometry.DRY * 0.5
	var any := false
	for j in nz:
		var src_row := mini(j * stride, sz - 1) * sx
		var dst_row := j * nx
		for i in nx:
			var at := src_row + mini(i * stride, sx - 1)
			if (wf_w[at] if has_wf_w else levels[at]) > dry_cut:
				var lv := levels[at]
				if not has_h or lv > heights[at] - 0.05:
					grid[dst_row + i] = lv
					any = true
	if not any:
		return {"any": false}
	var dilate_passes := maxi(4, ceili(1.5 / maxf(minf(step.x, step.y) * float(stride), 0.25)))
	var tmp := grid.duplicate()
	for _p in dilate_passes:
		for j in nz:
			var row := j * nx
			for i in nx:
				var best := grid[row + i]
				if best <= -900.0:
					var nb := maxf(grid[row + maxi(i - 1, 0)], grid[row + mini(i + 1, nx - 1)])
					best = maxf(best, nb)
				tmp[row + i] = best
		for j in nz:
			var row := j * nx
			for i in nx:
				var best := tmp[row + i]
				if best <= -900.0:
					var ua := tmp[maxi(j - 1, 0) * nx + i]
					var ub := tmp[mini(j + 1, nz - 1) * nx + i]
					best = maxf(best, maxf(ua, ub))
				grid[row + i] = best
	return {"any": true, "nx": nx, "nz": nz, "grid": grid}


static func _make_occ_marks(ext_m: float, count: int, side: int, seed_val: int) -> Dictionary:
	var span := ext_m + 16.0
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var flat := PackedFloat32Array()
	flat.resize(count * 12)
	var he := ext_m * 0.48
	for k in count:
		var b := k * 12
		flat[b + 2] = rng.randf_range(-he, he)
		flat[b + 3] = rng.randf_range(-he, he)
		if k % 2 == 0:
			flat[b + 1] = 0.0 if k % 4 == 0 else 1.0
			flat[b + 7] = rng.randf_range(0.4, 3.2)
			flat[b + 9] = 0.62 if k % 4 == 0 else 1.0
		else:
			var hx := rng.randf_range(0.4, 2.4)
			var hz := rng.randf_range(0.4, 2.2)
			var ih := 0.0 if k % 6 == 1 else 1.0 / rng.randf_range(0.8, 2.0)
			flat[b] = 1.0
			flat[b + 4] = rng.randf_range(-PI, PI)
			flat[b + 5] = hx
			flat[b + 6] = hz
			flat[b + 7] = rng.randf_range(0.5, 1.8)
			flat[b + 8] = rng.randf_range(0.18, 0.45)
			flat[b + 9] = rng.randf_range(0.08, minf(hx, hz) * 0.6)
			flat[b + 10] = 0.0 if ih == 0.0 else rng.randf_range(-1.5, 6.0) * ih
			flat[b + 11] = ih
	return {
		"marks_flat": flat,
		"origin": Vector2(-span * 0.5, -span * 0.5),
		"size": Vector2i(side, side),
		"step_m": maxf(0.25, span / float(side)),
	}


static func _compare_rgbah(
	ref_b: PackedByteArray, test_b: PackedByteArray, w: int, h: int, region := Rect2i()
) -> Dictionary:
	if ref_b.size() != w * h * 8 or test_b.size() != w * h * 8:
		return {"ok": false}
	var full := Rect2i(0, 0, w, h)
	var r := region.intersection(full) if region.has_area() else full
	var max_ch := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
	var ulp1 := 0
	var bad := 0
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			var o := (y * w + x) * 8
			for c in 4:
				var co := o + c * 2
				var ru := ref_b.decode_u16(co)
				var tu := test_b.decode_u16(co)
				var rv := ref_b.decode_half(co)
				var tv := test_b.decode_half(co)
				if not is_finite(rv) or not is_finite(tv):
					bad += 1
					continue
				if ru == tu or (rv == 0.0 and tv == 0.0):
					ulp1 += 1
				elif (ru & 0x8000) == (tu & 0x8000) and absi(ru - tu) <= 1:
					ulp1 += 1
				max_ch[c] = maxf(max_ch[c], absf(rv - tv))
	var denom := maxf(float(r.get_area() * 4), 1.0)
	return {
		"ok": bad == 0,
		"non_finite": bad,
		"within_1_ulp_pct": 100.0 * float(ulp1) / denom,
		"max_err_rgba": Array(max_ch),
	}


# --- 1. Production GPU occ_map Shaders, Parity, Teardown & Headless Fallback --------


func test_production_occ_compute_shaders_compile_to_valid_spirv() -> void:
	var info := PainterOcclusionGpu.validate_shaders()
	for key: String in ["bin", "raster"]:
		var row: Dictionary = info[key]
		assert_true(bool(row["exists"]), "%s exists on disk" % row["path"])
		assert_true(bool(row["has_compute_tag"]), "%s starts with #[compute]" % row["path"])
		assert_true(bool(row["has_version_450"]), "%s targets #version 450" % row["path"])
		assert_true(bool(row["rd_shader_loaded"]), "%s loads as RDShaderFile" % row["path"])
		assert_eq(String(row["base_error"]), "", "%s has no RDShaderFile base error" % row["path"])
		assert_eq(
			String(row["compile_error"]), "", "%s compiles without SPIR-V errors" % row["path"]
		)
		assert_gt(
			int(row["spirv_bytes"]), 1000, "%s emits non-trivial SPIR-V bytecode" % row["path"]
		)


func test_gpu_occ_parity_99_99_within_1_ulp_and_headless_cpp17_fallback() -> void:
	# 1. Verify automatic C++17 fallback when GPU RD is unavailable or disabled via force_cpu.
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "perf9_occ_fb", 3)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc))
	PainterOcclusionGpu.force_cpu = true
	assert_false(PainterOcclusionGpu.available(), "force_cpu disables GPU Main-RD path")
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var occ := surfaces.occlusion()
	occ.rebuild()
	assert_false(occ.uses_gpu(), "CPU fallback leaves uses_gpu() false")
	assert_true(
		surfaces.ground_material().get_shader_parameter(&"occ_map") is ImageTexture,
		"CPU fallback binds ImageTexture"
	)
	assert_true(bool(surfaces.ground_material().get_shader_parameter(&"occ_present")))
	surfaces.release()
	assert_null(
		surfaces.ground_material().get_shader_parameter(&"occ_map"),
		"release() unbinds occ_map cleanly"
	)
	assert_false(bool(surfaces.ground_material().get_shader_parameter(&"occ_present")))
	PainterOcclusionGpu.force_cpu = false

	# 2. Headless CI: RenderingServer.get_rendering_device() is null -> auto fallback stays clean.
	if not PainterOcclusionGpu.available():
		assert_eq(
			DisplayServer.get_name(), "headless", "no RenderingDevice only expected under headless"
		)
		var local_skip := PainterOcclusionGpu.run_local_once(
			PackedFloat32Array(), Vector2.ZERO, Vector2i(32, 32), 0.25
		)
		assert_false(bool(local_skip["available"]), "local RD cleanly reports unavailable headless")
		pass_test("Verified SPIR-V + headless C++17 fallback; skipped GPU dispatch under headless")
		return

	# 3. Real GPU RenderingDevice (Metal 4.0 / Vulkan): verify >= 99.99% <= 1 ULP parity + Main RD.
	var corpus := _make_occ_marks(128.0, 260, 256, 991)
	var orig: Vector2 = corpus["origin"]
	var sz: Vector2i = corpus["size"]
	var step_m: float = corpus["step_m"]
	var data := PackedFloat32Array()
	data.resize(sz.x * sz.y * 4)
	var cpu_res := (
		WaterBodiesNative
		. bake_occlusion(
			{
				"origin": orig,
				"size": sz,
				"texel_m": step_m,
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
	var sorted_flat: PackedFloat32Array = cpu_res["sorted_marks"]
	var ref_rgbah: PackedByteArray = cpu_res["rgbah"]

	var local_gpu := PainterOcclusionGpu.run_local_once(sorted_flat, orig, sz, step_m)
	assert_true(bool(local_gpu["ok"]), "Local-RD production shader run succeeded")
	assert_eq(int(local_gpu["overflow"]), 0, "zero tile overflows")
	var par := _compare_rgbah(ref_rgbah, local_gpu["bytes"], sz.x, sz.y)
	assert_true(bool(par["ok"]), "zero NaN/Inf texels")
	assert_gte(float(par["within_1_ulp_pct"]), 99.99, ">= 99.99% texels within 1 FP16 ULP")
	assert_lt(float(par["max_err_rgba"][0]), 0.002, "POOL (R) max error < 0.002")
	assert_lt(float(par["max_err_rgba"][1]), 0.002, "CORE (G) max error < 0.002")

	# Dirty sub-rect GPU parity.
	var dr := Rect2i(64, 64, 64, 64)
	var dirty_gpu := PainterOcclusionGpu.run_local_once(sorted_flat, orig, sz, step_m, dr)
	assert_true(bool(dirty_gpu["ok"]))
	var dr_par := _compare_rgbah(ref_rgbah, dirty_gpu["bytes"], sz.x, sz.y, dr)
	assert_gte(float(dr_par["within_1_ulp_pct"]), 99.99, "dirty rect >= 99.99% <= 1 FP16 ULP")

	# Main-RD live Texture2DRD + map-switch RID teardown cycles (0 leaks).
	var gpu_host := PainterOcclusionGpu.new()
	assert_true(gpu_host.dispatch(orig, sz, step_m, sorted_flat))
	await get_tree().process_frame
	var main_bytes := gpu_host.readback_bytes_sync()
	assert_eq(main_bytes.size(), ref_rgbah.size(), "Main-RD readback size matches")
	var main_par := _compare_rgbah(ref_rgbah, main_bytes, sz.x, sz.y)
	assert_gte(float(main_par["within_1_ulp_pct"]), 99.99, "Main-RD >= 99.99% <= 1 FP16 ULP")
	# Resize + release cycles.
	assert_true(gpu_host.dispatch(orig, Vector2i(128, 128), step_m * 2.0, sorted_flat))
	await get_tree().process_frame
	gpu_host.release()
	assert_null(gpu_host.texture(), "release drops Texture2DRD")
	assert_false(gpu_host.is_ready(), "release marks host not ready")
	await get_tree().process_frame


# --- 2. Dirty-Cell Collect & ScatterHide In-Place MultiMesh Accuracy ----------------


func test_dirty_cell_collect_skips_clean_cells_and_tracks_scatter_hide_inplace_mutations() -> void:
	assert_eq(
		PainterOcclusionCollector.cell_from_name("Rock_Boulder_MultiMesh_c-3_4"),
		Vector2i(-3, 4),
		"parses settled negative/positive cell coords"
	)
	assert_eq(
		PainterOcclusionCollector.cell_from_name("Rock_Boulder_MultiMesh_c2_-5_grow12"),
		Vector2i(2, -5),
		"parses growing node cell coords"
	)
	assert_null(
		PainterOcclusionCollector.cell_from_name("CustomUnkeyedNode"),
		"returns null for unkeyed node name"
	)

	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass_meadow", "perf9_dirty_cell", 19)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc))
	var scatter := AuthoredScatter.create()
	scatter.name = MapSourceLoader.SCATTER_NODE
	scatter.render_cell_factor = 1
	scatter.solid_render_cell_factor = 1
	map.add_child(scatter)

	var solid_mesh := BoxMesh.new()
	solid_mesh.size = Vector3(1.6, 0.8, 1.6)
	var grass_mesh := BoxMesh.new()
	grass_mesh.size = Vector3(0.4, 0.4, 0.4)

	# 80 non-solid grass children + 25 solid children across cells (0..4, 0..4).
	for g in 80:
		var gmmi := MultiMeshInstance3D.new()
		gmmi.name = "Grass_MultiMesh_c%d_%d" % [g % 10, g / 10]
		var gmm := MultiMesh.new()
		gmm.transform_format = MultiMesh.TRANSFORM_3D
		gmm.mesh = grass_mesh
		gmm.instance_count = 4
		gmmi.multimesh = gmm
		scatter.add_child(gmmi)

	var solid_by_cell: Dictionary = {}
	for cz in 5:
		for cx in 5:
			var smmi := MultiMeshInstance3D.new()
			smmi.name = "Boulder_MultiMesh_c%d_%d" % [cx, cz]
			var smm := MultiMesh.new()
			smm.transform_format = MultiMesh.TRANSFORM_3D
			smm.mesh = solid_mesh
			smm.instance_count = 1
			smm.buffer = PackedFloat32Array(
				[1.0, 0.0, 0.0, float(cx * 3), 0.0, 1.0, 0.0, 0.4, 0.0, 0.0, 1.0, float(cz * 3)]
			)
			smmi.multimesh = smm
			scatter.add_child(smmi)
			solid_by_cell[Vector2i(cx, cz)] = smmi

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var smat := ShaderMaterial.new()
	surfaces._swapped.append(
		[solid_mesh, 0, null, smat, {"kind": PainterPlantRoles.KIND_SOLID, "role": "stone"}]
	)
	var occ := surfaces.occlusion()
	occ.rebuild()
	var col := occ.collector()
	assert_eq(col.registered_solid_count(), 25, "indexes only the 25 solid MMIs, skipping 80 grass")

	# Simulate ScatterHide in-place MultiMesh.buffer mutation on cell (2, 3) ONLY.
	var target_mmi: MultiMeshInstance3D = solid_by_cell[Vector2i(2, 3)]
	var target_nid := target_mmi.get_instance_id()
	var untouched_mmi: MultiMeshInstance3D = solid_by_cell[Vector2i(0, 0)]
	var untouched_nid := untouched_mmi.get_instance_id()
	var moved_buf := PackedFloat32Array(
		[0.0, 0.0, 0.0, 6.0, 0.0, 0.0, 0.0, -5.0, 0.0, 0.0, 0.0, 9.0]
	)
	target_mmi.multimesh.buffer = moved_buf
	scatter.cells_applied.emit([Vector2i(2, 3)] as Array[Vector2i])

	assert_eq(col.dirty_solid_count(), 1, "only the 1 touched solid cell is queued dirty")
	assert_false(occ._solids_check_buffers, "non-empty cells_applied avoids full buffer sweep")
	var untouched_entry_before: Array = occ._held[untouched_nid]
	occ.rebuild()
	assert_eq(
		(occ._held[target_nid] as Array)[6],
		moved_buf,
		"in-place ScatterHide mutation in dirty cell updates cached buffer"
	)
	assert_same(
		occ._held[untouched_nid],
		untouched_entry_before,
		"untouched clean cell entry is reused with zero recomputation"
	)

	# Macro solid_render_cell_factor = 6 mapping: regen cell (7, 13) maps to render cell (1, 2).
	scatter.solid_render_cell_factor = 6
	scatter.cells_applied.emit([Vector2i(7, 13)] as Array[Vector2i])
	assert_eq(
		col.dirty_solid_count(), 1, "macro solid_render_cell_factor maps regen cell (7,13) -> (1,2)"
	)
	occ.rebuild()

	# Empty cells_applied fallback still catches any unindexed in-place mutation cleanly.
	var empty_buf := PackedFloat32Array(
		[1.0, 0.0, 0.0, -9.0, 0.0, 1.0, 0.0, 0.4, 0.0, 0.0, 1.0, -9.0]
	)
	untouched_mmi.multimesh.buffer = empty_buf
	scatter.cells_applied.emit([] as Array[Vector2i])
	assert_true(occ._solids_check_buffers, "empty cells_applied triggers full solid buffer check")
	occ.rebuild()
	assert_eq((occ._held[untouched_nid] as Array)[6], empty_buf, "empty cells_applied caught edit")

	surfaces.release()


# --- 3. Bit-Exact Water-Level Frontier & Incremental Dirty-Rect Parity --------------


func test_water_level_frontier_and_dirty_rect_equal_full_reference_bit_for_bit() -> void:
	var sx := 320
	var sz := 320
	var step := Vector2(0.25, 0.25)
	var n := sx * sz
	var heights := PackedFloat32Array()
	heights.resize(n)
	var levels := PackedFloat32Array()
	levels.resize(n)
	levels.fill(WaterGeometry.DRY)
	var wf_w := PackedFloat32Array()
	wf_w.resize(n)
	wf_w.fill(WaterGeometry.DRY)

	# Initial diagonal river + map-edge pond.
	for j in range(40, 260):
		var cx := clampi(j, 10, sx - 10)
		for dx in range(-6, 7):
			var idx := j * sx + clampi(cx + dx, 0, sx - 1)
			heights[idx] = -1.0
			levels[idx] = 0.25 + float(j) * 0.002
			wf_w[idx] = levels[idx]
	for j in range(0, 12):
		for i in range(0, 12):
			var idx := j * sx + i
			heights[idx] = -0.8
			levels[idx] = 0.6
			wf_w[idx] = 0.6

	var cache := {}
	var full_got := PainterGroundField.update_water_level_grid(
		cache, sx, sz, step, levels, wf_w, heights
	)
	var full_ref := _naive_water_level_ref(sx, sz, step, levels, wf_w, heights)
	assert_true(bool(full_got["any"]))
	assert_eq(full_got["nx"], full_ref["nx"])
	assert_eq(full_got["nz"], full_ref["nz"])
	assert_true(
		(full_got["grid"] as PackedFloat32Array) == (full_ref["grid"] as PackedFloat32Array),
		"full sparse frontier dilation is bit-for-bit identical to naive 4-pass H+V loop"
	)

	# Incremental dirty-rect #1: add a new pond far from the river.
	var r1 := Rect2i(220, 40, 32, 32)
	for j in range(r1.position.y, r1.end.y):
		for i in range(r1.position.x, r1.end.x):
			var idx := j * sx + i
			heights[idx] = -1.2
			levels[idx] = 1.4
			wf_w[idx] = 1.4
	var inc1 := PainterGroundField.update_water_level_grid(
		cache, sx, sz, step, levels, wf_w, heights, r1
	)
	var ref1 := _naive_water_level_ref(sx, sz, step, levels, wf_w, heights)
	assert_true(
		(inc1["grid"] as PackedFloat32Array) == (ref1["grid"] as PackedFloat32Array),
		"incremental pond add matches naive full reference bit-for-bit"
	)

	# Incremental dirty-rect #2: drain the edge pond completely (verifies halo retraction).
	var r2 := Rect2i(0, 0, 14, 14)
	for j in range(r2.position.y, r2.end.y):
		for i in range(r2.position.x, r2.end.x):
			var idx := j * sx + i
			levels[idx] = WaterGeometry.DRY
			wf_w[idx] = WaterGeometry.DRY
	var inc2 := PainterGroundField.update_water_level_grid(
		cache, sx, sz, step, levels, wf_w, heights, r2
	)
	var ref2 := _naive_water_level_ref(sx, sz, step, levels, wf_w, heights)
	assert_true(
		(inc2["grid"] as PackedFloat32Array) == (ref2["grid"] as PackedFloat32Array),
		"incremental map-border pond drain matches naive full reference bit-for-bit"
	)

	# 512 m incremental speed guard (2049x2049 -> 228x228): river stroke rect must stay < 5 ms.
	var big_s := 2049
	var big_n := big_s * big_s
	var big_h := PackedFloat32Array()
	big_h.resize(big_n)
	var big_lv := PackedFloat32Array()
	big_lv.resize(big_n)
	big_lv.fill(WaterGeometry.DRY)
	for j in range(900, 1100):
		var row := j * big_s
		for i in range(900, 1100):
			big_h[row + i] = -1.0
			big_lv[row + i] = 0.5
	var big_cache := {}
	PainterGroundField.update_water_level_grid(big_cache, big_s, big_s, step, big_lv, big_lv, big_h)
	var edit_r := Rect2i(950, 950, 128, 128)
	for j in range(edit_r.position.y, edit_r.end.y):
		var row := j * big_s
		for i in range(edit_r.position.x, edit_r.end.x):
			big_lv[row + i] = 0.85
	var t0 := Time.get_ticks_usec()
	var inc_big := PainterGroundField.update_water_level_grid(
		big_cache, big_s, big_s, step, big_lv, big_lv, big_h, edit_r
	)
	var inc_ms := (Time.get_ticks_usec() - t0) / 1000.0
	assert_true(bool(inc_big["any"]))
	gut.p("512m incremental water_level_grid (128x128 river edit): %.3f ms" % inc_ms)
	assert_lt(inc_ms, TimingBudget.limit(5.0), "512 m incremental water_level_grid < 5 ms")


# --- 4. Batched Plant Retone Parity & Async Tree / Throttled Aux Scrub --------------


func test_batched_plant_retone_bit_exact_and_async_tree_scrub_settles_and_cleans_up() -> void:
	var entries: Array[Dictionary] = [
		{"kind": PainterPlantRoles.KIND_GRASS, "role": "grass", "ground_cover": true},
		{"kind": PainterPlantRoles.KIND_GRASS, "role": "dry-grass", "ground_cover": true},
		{
			"kind": PainterPlantRoles.KIND_GRASS,
			"role": "grass",
			"crop": true,
			"own": Vector3(0.7, 0.12, 95.0),
			"ground_cover": false,
		},
		{
			"kind": PainterPlantRoles.KIND_FLOWER,
			"role": "grass",
			"petal": 2,
			"dab": true,
			"dab_box": Vector4(0.1, 0.2, 0.8, 0.9),
			"ground_cover": true,
		},
		{"kind": PainterPlantRoles.KIND_CROWN, "role": "leaf", "ground_cover": false},
		{"kind": PainterPlantRoles.KIND_SOLID, "role": "stone", "ground_cover": false},
		{"kind": PainterPlantRoles.KIND_SOLID, "role": "bark", "ground_cover": false},
		{
			"kind": PainterPlantRoles.KIND_SOLID,
			"role": PainterPlantTone.LITTER_ROLE,
			"ground_cover": true
		},
	]
	var plant_sh := load(PainterSurfaces.PLANT_SHADER) as Shader
	var solid_sh := load(PainterSurfaces.SOLID_SHADER) as Shader
	var params_to_check: Array[StringName] = [
		&"tuft_blades",
		&"c_shade0",
		&"c_mid0",
		&"c_lit0",
		&"c_shade1",
		&"c_mid1",
		&"c_lit1",
		&"accent",
		&"petal_role",
		&"petal_dab",
		&"dab_box",
		&"fl_head",
		&"fl_floor",
		&"fl_clump",
		&"fl_far",
		&"key_lit",
		&"tone_lo",
		&"tone_hi",
		&"solid_pull",
		&"group_freq",
		&"keep",
		&"keep_freq",
		&"frost",
		&"c_frost_lit",
		&"c_frost_shd",
	]
	var sheet := PainterSheet.load_sheet("core")
	for pair: Array in [["summer", 45.0], ["dusk", 4.0], ["winter", 20.0]]:
		var mood: String = pair[0]
		var elev: float = pair[1]
		var swaps: Array = []
		var ref_mats: Array[ShaderMaterial] = []
		for e: Dictionary in entries:
			var sh := solid_sh if int(e["kind"]) == PainterPlantRoles.KIND_SOLID else plant_sh
			var m_batch := ShaderMaterial.new()
			m_batch.shader = sh
			var m_ref := ShaderMaterial.new()
			m_ref.shader = sh
			swaps.append([null, 0, null, m_batch, e])
			ref_mats.append(m_ref)
			PainterPlantTone.tone(m_ref, e, sheet, mood, elev)
		PainterGroundField.retone_plants(swaps, sheet, mood, elev)
		for k in entries.size():
			var mb: ShaderMaterial = swaps[k][3]
			var mr: ShaderMaterial = ref_mats[k]
			for p: StringName in params_to_check:
				assert_eq(
					mb.get_shader_parameter(p),
					mr.get_shader_parameter(p),
					"%s %.1f entry %d param %s matches PainterPlantTone.tone" % [mood, elev, k, p]
				)

	# Live elevation scrub: async tree tone + throttled building/village aux settle cleanly.
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "perf9_scrub", 29)
	doc.biome_ids = PackedStringArray([BIOME])
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {}))
	var scatter := AuthoredScatter.create()
	scatter.budget = 1_000_000_000
	scatter.grow_seconds = 0.0
	map.add_child(scatter)
	(
		scatter
		. build_all(
			{
				OAK: PackedFloat32Array([-3.0, 0.0, -3.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]),
				GRASS: PackedFloat32Array([2.0, 0.0, 2.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]),
				BOULDER: PackedFloat32Array([4.0, 0.0, -2.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]),
			}
		)
	)
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	surfaces.trees().complete()
	var pal_tex: ImageTexture = surfaces.trees()._tone_tex[0]
	var prm_tex: ImageTexture = surfaces.trees()._tone_tex[1]

	# Scrub elevations rapidly on same frame/consecutive frames.
	for el: float in [24.0, 12.0, 4.0, -4.0]:
		assert_true(surfaces.paint(map, {"sheet": "core", "mood": "summer", "elevation": el}))
	assert_same(surfaces.trees()._tone_tex[0], pal_tex, "reuses tree palette texture in place")
	assert_same(surfaces.trees()._tone_tex[1], prm_tex, "reuses tree params texture in place")
	surfaces.finish_tree_tone()
	surfaces.ground_field().finish_scrub_aux()
	assert_almost_eq(
		float(surfaces.buildings().applied.get("elevation", 0.0)),
		-4.0,
		1e-4,
		"throttled building aux flushes to exact final elevation"
	)

	# Mood change (summer -> winter) flushes synchronously with zero throttle.
	assert_true(surfaces.paint(map, {"sheet": "core", "mood": "winter", "elevation": 20.0}))
	assert_eq(
		String(surfaces.buildings().applied.get("mood", "")),
		"winter",
		"mood switch paints buildings synchronously"
	)
	surfaces.release()


func test_animated_grow_in_merge_refreshes_settled_sibling_solid() -> void:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass_meadow", "perf9_grow_merge", 37)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc))
	var scatter := AuthoredScatter.create()
	scatter.name = MapSourceLoader.SCATTER_NODE
	map.add_child(scatter)

	var solid_mesh := BoxMesh.new()
	solid_mesh.size = Vector3(1.6, 0.8, 1.6)
	var settled := MultiMeshInstance3D.new()
	settled.name = "Boulder_MultiMesh_c2_3"
	var mm_one := MultiMesh.new()
	mm_one.transform_format = MultiMesh.TRANSFORM_3D
	mm_one.mesh = solid_mesh
	mm_one.instance_count = 1
	mm_one.buffer = PackedFloat32Array([1.0, 0.0, 0.0, 2.0, 0.0, 1.0, 0.0, 0.4, 0.0, 0.0, 1.0, 3.0])
	settled.multimesh = mm_one
	scatter.add_child(settled)

	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	surfaces._swapped.append(
		[
			solid_mesh,
			0,
			null,
			ShaderMaterial.new(),
			{"kind": PainterPlantRoles.KIND_SOLID, "role": "stone"}
		]
	)
	var occ := surfaces.occlusion()
	occ.rebuild()
	assert_eq(occ.footprints(), 1, "initial settled boulder counted")
	assert_eq(int(occ.stats().get("sites", 0)), 1, "initial settled boulder site counted")

	# Simulate animated grow-in: a temporary _grow0 sibling enters the same cell.
	var growing := MultiMeshInstance3D.new()
	growing.name = "Boulder_MultiMesh_c2_3_grow0"
	var mm_grow := MultiMesh.new()
	mm_grow.transform_format = MultiMesh.TRANSFORM_3D
	mm_grow.mesh = solid_mesh
	mm_grow.instance_count = 1
	mm_grow.buffer = PackedFloat32Array(
		[1.0, 0.0, 0.0, 5.0, 0.0, 1.0, 0.0, 0.4, 0.0, 0.0, 1.0, 6.0]
	)
	growing.multimesh = mm_grow
	scatter.add_child(growing)
	occ.rebuild()
	assert_eq(occ.footprints(), 2, "settled + growing sibling both counted")

	# Simulate AuthoredScatter._finish_growth(): replace settled.multimesh with the merged 2-instance
	# MultiMesh and remove/free the temporary _grow0 node (child_exiting_tree, no cells_applied).
	var mm_merged := MultiMesh.new()
	mm_merged.transform_format = MultiMesh.TRANSFORM_3D
	mm_merged.mesh = solid_mesh
	mm_merged.instance_count = 2
	mm_merged.buffer = PackedFloat32Array(
		[
			1.0,
			0.0,
			0.0,
			2.0,
			0.0,
			1.0,
			0.0,
			0.4,
			0.0,
			0.0,
			1.0,
			3.0,
			1.0,
			0.0,
			0.0,
			5.0,
			0.0,
			1.0,
			0.0,
			0.4,
			0.0,
			0.0,
			1.0,
			6.0,
		]
	)
	settled.multimesh = mm_merged
	scatter.remove_child(growing)
	growing.free()

	assert_eq(
		occ.collector().dirty_solid_count(),
		1,
		"exiting _grow0 marks remaining settled sibling in cell (2,3) dirty"
	)
	occ.rebuild()
	assert_eq(occ.footprints(), 2, "merged settled node preserves both boulders after grow-in")
	assert_eq(
		int(occ.stats().get("sites", 0)), 2, "merged settled node preserves both boulder sites"
	)
	assert_eq(
		int((occ._held[settled.get_instance_id()] as Array)[4]),
		2,
		"held cache for settled sibling updated to merged instance count"
	)
	surfaces.release()
