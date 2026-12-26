extends GutTest

## P5-A Windows Vulkan PERF-9 compute hardening, 2-frame deferred RD RID teardown,
## async failure -> C++17 fallback recovery, compute warmup, static cache teardown,
## and collector/dabs fast-path tests.

const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}


func before_each() -> void:
	PainterOcclusionGpu.force_cpu = false
	PainterOcclusionGpu._reset_shutdown_for_test()
	WaterBodiesNative.force_gdscript = false


func after_each() -> void:
	PainterOcclusionGpu.force_cpu = false
	PainterOcclusionGpu._reset_shutdown_for_test()
	WaterBodiesNative.force_gdscript = false
	PainterOcclusionGpu.flush_deferred_frees()
	for _i in 4:
		await get_tree().process_frame


# --- 1. Vulkan GLSL Portability Hygiene --------------------------------------------


func test_compute_shaders_have_vulkan_barriers_and_clamped_float_to_int() -> void:
	var raster_src := FileAccess.get_file_as_string(PainterOcclusionGpu.RASTER_SHADER)
	var raster_lines := raster_src.split("\n")
	var barrier_count := 0
	for i in raster_lines.size():
		if raster_lines[i].strip_edges() == "barrier();":
			barrier_count += 1
			var prev := raster_lines[i - 1].strip_edges() if i > 0 else ""
			assert_eq(
				prev,
				"memoryBarrierShared();",
				"raster barrier() at line %d preceded by explicit memoryBarrierShared()" % (i + 1)
			)
	assert_eq(barrier_count, 5, "all 5 workgroup barriers in painter_occ_raster.glsl audited")

	var bin_src := FileAccess.get_file_as_string(PainterOcclusionGpu.BIN_SHADER)
	assert_true(
		bin_src.contains("int(clamp(floor(fx0), 0.0, max_fx))"),
		"fx0 clamped before int() cast to avoid Vulkan GLSL float-to-int UB"
	)
	assert_true(
		bin_src.contains("int(clamp(floor(fx1), 0.0, max_fx))"), "fx1 clamped before int() cast"
	)
	assert_true(
		bin_src.contains("int(clamp(floor(fz0), 0.0, max_fz))"), "fz0 clamped before int() cast"
	)
	assert_true(
		bin_src.contains("int(clamp(floor(fz1), 0.0, max_fz))"), "fz1 clamped before int() cast"
	)
	assert_true(
		bin_src.contains("!(fx1 >= 0.0 && fx0 <= max_fx && fz1 >= 0.0 && fz0 <= max_fz)"),
		"NaN-safe range guard rejects NaN/out-of-bounds footprints"
	)

	var info := PainterOcclusionGpu.validate_shaders()
	for key: String in ["bin", "raster"]:
		var row: Dictionary = info[key]
		assert_eq(String(row["base_error"]), "", "%s base_error clean" % key)
		assert_eq(String(row["compile_error"]), "", "%s SPIR-V compile clean" % key)
		assert_gt(int(row["spirv_bytes"]), 1000, "%s SPIR-V bytecode present" % key)


func test_graphics_warmup_registers_compute_shaders_and_clears_held_shaders() -> void:
	assert_has(GraphicsWarmup.COMPUTE_SHADERS, PainterOcclusionGpu.BIN_SHADER)
	assert_has(GraphicsWarmup.COMPUTE_SHADERS, PainterOcclusionGpu.RASTER_SHADER)
	var sources := GraphicsWarmup.shader_sources()
	for path: String in GraphicsWarmup.COMPUTE_SHADERS:
		var sf := load(path) as RDShaderFile
		assert_not_null(sf, "%s loads via ResourceLoader (PCK-safe)" % path)
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_SHA256)
		ctx.update(sf.get_spirv().bytecode_compute)
		var expected_entry := path + "\n" + ctx.finish().hex_encode()
		assert_has(
			sources,
			expected_entry,
			"%s hashed from RDShaderFile SPIR-V bytecode rather than raw FileAccess" % path
		)

	var shader := load("res://shaders/fire_ground_bake.gdshader") as Shader
	GraphicsWarmup.hold(shader)
	assert_true(GraphicsWarmup._held.has(shader), "hold() retains shader")
	GraphicsWarmup.release_materials()
	assert_eq(GraphicsWarmup._held.size(), 0, "release_materials() clears held shaders")
	assert_eq(GraphicsWarmup.kept_material_count(), 0, "release_materials() clears held materials")

	if DisplayServer.get_name() == "headless":
		assert_false(GraphicsWarmup.warm_compute_pipelines(), "headless compute warmup is a no-op")
	else:
		assert_true(
			GraphicsWarmup.warm_compute_pipelines(), "windowed compute warmup schedules cleanly"
		)
		await get_tree().process_frame
		assert_true(PainterOcclusionGpu.is_warmed(), "compute pipelines compiled on Main RD")


# --- 2. Main-RD Deferred 2-Frame Free Ring, Extreme Marks & Failure Recovery --------


func test_gpu_deferred_free_ring_resize_extreme_marks_and_failure_fallback() -> void:
	if not PainterOcclusionGpu.available():
		assert_eq(PainterOcclusionGpu.pending_deferred_frees(), 0, "headless deferred ring empty")
		PainterOcclusionGpu.flush_deferred_frees()
		assert_eq(PainterOcclusionGpu.pending_deferred_frees(), 0, "flush no-op headless")
		pass_test("Headless CI verified deferred ring no-op; GPU RD tests run windowed")
		return

	# 1. Extreme & NaN mark resilience on Local RD + Main RD (must produce 0 non-finite texels).
	var marks := PackedFloat32Array()
	# Mark 0: valid disc at origin.
	marks.append_array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 2.0, 0.0, 1.0, 0.0, 0.0])
	# Mark 1: huge radius / extreme negative fx0 (-1e30 -> tests floor clamp before int()).
	marks.append_array([0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0e20, 0.0, 1.0, 0.0, 0.0])
	# Mark 2: NaN position (must be rejected cleanly by NaN-safe guard).
	marks.append_array([0.0, 0.0, NAN, NAN, 0.0, 0.0, 0.0, 2.0, 0.0, 1.0, 0.0, 0.0])
	# Mark 3: INF box (must not cause UB or non-finite output).
	marks.append_array([1.0, 0.0, INF, -INF, 0.0, 1.0, 1.0, 1.0, 0.5, 0.2, 0.0, 0.0])

	var local_res := PainterOcclusionGpu.run_local_once(
		marks, Vector2(-16.0, -16.0), Vector2i(64, 64), 0.5
	)
	assert_true(bool(local_res["ok"]), "extreme/NaN marks succeed on Local RD")
	var lb: PackedByteArray = local_res["bytes"]
	assert_eq(lb.size(), 64 * 64 * 8)
	var non_finite := 0
	for off in range(0, lb.size(), 2):
		if not is_finite(lb.decode_half(off)):
			non_finite += 1
	assert_eq(non_finite, 0, "zero NaN/Inf texels even with NaN/INF/1e20 input marks")

	# 2. Rapid resize, main-thread Texture2DRD RID materialization & 2-frame deferred ring.
	PainterOcclusionGpu.flush_deferred_frees()
	assert_false(PainterOcclusionGpu.is_exiting(), "flush_deferred_frees does not latch shutdown")
	await get_tree().process_frame
	var gpu := PainterOcclusionGpu.new()
	var valid_mark := PackedFloat32Array(
		[0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 2.5, 0.0, 1.0, 0.0, 0.0]
	)
	assert_true(gpu.dispatch(Vector2(-16.0, -16.0), Vector2i(64, 64), 0.5, valid_mark))
	assert_true(
		gpu.texture().get_rid().is_valid(),
		"Texture2DRD texture_rid materialized on main thread before render-thread bind"
	)
	await get_tree().process_frame
	assert_eq(PainterOcclusionGpu.pending_deferred_frees(), 0, "initial alloc retires nothing")

	# Trigger resize (64x64 -> 128x128): old uniform sets + tile buffers + old tex_occ defer >= 2f.
	assert_true(gpu.dispatch(Vector2(-16.0, -16.0), Vector2i(128, 128), 0.25, valid_mark))
	await get_tree().process_frame
	assert_gt(
		PainterOcclusionGpu.pending_deferred_frees(),
		0,
		"resize holds retired RD RIDs in deferred ring instead of freeing same-frame"
	)
	var resized_bytes := gpu.readback_bytes_sync()
	assert_eq(resized_bytes.size(), 128 * 128 * 8, "resized readback succeeds cleanly")
	# Wait 3 more frames so the 2-frame deferred ring drains completely on its own.
	for _i in 3:
		await get_tree().process_frame
	assert_eq(
		PainterOcclusionGpu.pending_deferred_frees(),
		0,
		"deferred ring drains to 0 after >= 2 rendered frames"
	)

	# Release also defers frees by >= 2 frames and flushes cleanly on demand.
	gpu.release()
	assert_null(gpu.texture(), "release clears Texture2DRD handle")
	assert_false(gpu.is_ready(), "release marks host not ready")
	await get_tree().process_frame
	assert_gt(
		PainterOcclusionGpu.pending_deferred_frees(),
		0,
		"release holds retired RD RIDs past frame N+1 before rd.free_rid()"
	)
	PainterOcclusionGpu.flush_deferred_frees()
	assert_false(PainterOcclusionGpu.is_exiting(), "mid-process flush keeps shutdown latch clear")
	await get_tree().process_frame
	assert_eq(PainterOcclusionGpu.pending_deferred_frees(), 0, "explicit flush empties ring")

	# 3. Asynchronous render-thread failure: keeps Texture2DRD intact until main-thread unbind,
	#    recovers cleanly to CPU ImageTexture, and preserves existing token shadow uniforms.
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "p5a_gpu_fail", 11)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc))
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var occ := surfaces.occlusion()
	occ.rebuild()
	await get_tree().process_frame
	assert_true(occ.uses_gpu(), "starts on Main-RD GPU Texture2DRD")
	assert_true(surfaces.ground_material().get_shader_parameter(&"occ_map") is Texture2DRD)
	surfaces.ground_material().set_shader_parameter(&"tok_n", 3)

	occ._gpu._simulate_rt_failure_for_test("simulated vulkan pipeline error")
	assert_eq(
		PainterOcclusionGpu.pending_deferred_frees(),
		0,
		"_fail_host_on_rt does not retire Texture2DRD before main thread unbinds occ_map"
	)
	for _i in 3:
		await get_tree().process_frame
	assert_false(occ.uses_gpu(), "render-thread failure disables GPU and falls back to CPU")
	assert_true(
		surfaces.ground_material().get_shader_parameter(&"occ_map") is ImageTexture,
		"ground material recovers to C++17 CPU ImageTexture automatically"
	)
	assert_true(bool(surfaces.ground_material().get_shader_parameter(&"occ_present")))
	assert_eq(
		int(surfaces.ground_material().get_shader_parameter(&"tok_n")),
		3,
		"GPU failure fallback preserves active token shadow uniforms"
	)
	surfaces.release()
	PainterOcclusionGpu.flush_deferred_frees()
	await get_tree().process_frame
	assert_eq(PainterOcclusionGpu.pending_deferred_frees(), 0, "0 deferred RD RIDs after teardown")

	# 4. Shutdown latch: after begin_shutdown(), retiring a live host frees directly (0 queued).
	var live_gpu := PainterOcclusionGpu.new()
	assert_true(live_gpu.dispatch(Vector2(-16.0, -16.0), Vector2i(64, 64), 0.5, valid_mark))
	await get_tree().process_frame
	PainterOcclusionGpu.begin_shutdown()
	assert_true(PainterOcclusionGpu.is_exiting(), "begin_shutdown latches shutdown mode")
	live_gpu.release()
	await get_tree().process_frame
	assert_eq(
		PainterOcclusionGpu.pending_deferred_frees(),
		0,
		"release() during shutdown frees RD RIDs directly without queuing deferred batches"
	)
	PainterOcclusionGpu._reset_shutdown_for_test()
	assert_false(PainterOcclusionGpu.is_exiting(), "shutdown latch reset cleanly")


# --- 3. Static Cache Teardown Hooks -------------------------------------------------


func test_static_cache_teardown_hooks_clear_caches_and_recreate_cleanly() -> void:
	# LightPoolField: release_shared() drops _shared and unbinds light_pool_tex global.
	var field := LightPoolField.shared()
	field.set_bounds(Rect2(-8.0, -8.0, 16.0, 16.0))
	field.set_active(true)
	field.set_light("p5a_torch", {"position": Vector2.ZERO, "radius": 4.0, "color": Color.ORANGE})
	field.flush()
	assert_not_null(field._tex, "light pool allocated texture")
	LightPoolField.release_shared()
	assert_null(LightPoolField._shared, "release_shared nulls static singleton")
	var fresh_field := LightPoolField.shared()
	assert_not_null(fresh_field, "shared() recreates cleanly after teardown")
	assert_eq(fresh_field.count(), 0, "recreated LightPoolField starts empty")
	LightPoolField.release_shared()

	# PainterTuftAtlas.clear_cache()
	var atlas := PainterTuftAtlas.atlas(1.0)
	assert_not_null(atlas)
	assert_gt(PainterTuftAtlas._cache.size(), 0)
	PainterTuftAtlas.clear_cache()
	assert_eq(PainterTuftAtlas._cache.size(), 0, "PainterTuftAtlas.clear_cache empties cache")

	# WaterGlbUtils.clear_cache()
	var wmat := WaterGlbUtils.water_material()
	assert_not_null(wmat)
	WaterGlbUtils.clear_cache()
	assert_null(WaterGlbUtils._water_material, "WaterGlbUtils.clear_cache nulls shared material")
	assert_not_null(WaterGlbUtils.water_material(), "recreates water material cleanly on demand")

	# EnvironmentPresets.clear_cache()
	var sky := EnvironmentPresets.get_sky_for_preset("clear_day")
	assert_not_null(sky)
	assert_gt(EnvironmentPresets._sky_cache.size(), 0)
	EnvironmentPresets.clear_cache()
	assert_eq(EnvironmentPresets._sky_cache.size(), 0, "EnvironmentPresets.clear_cache empties sky")

	# SurfaceStore.clear_textures()
	SurfaceStore._textures["__p5a_dummy__"] = ImageTexture.new()
	assert_true(SurfaceStore._textures.has("__p5a_dummy__"))
	SurfaceStore.clear_textures()
	assert_eq(SurfaceStore._textures.size(), 0, "SurfaceStore.clear_textures drops cached textures")

	# TokenSpawnQueue.clear_shared()
	var q := TokenSpawnQueue.shared()
	q.enqueue(func() -> void: pass)
	assert_eq(q.pending(), 1)
	TokenSpawnQueue.clear_shared()
	assert_null(TokenSpawnQueue._shared, "TokenSpawnQueue.clear_shared releases singleton")

	# Root._release_static_caches(): clears PainterSheet (painter/sheet.gd), releases FireLook /
	# FireFieldSmoke cleanly back to Book.NONE so reopens stay valid, and uses no stale paths.
	PainterSheet.load_sheet("core")
	assert_gt(PainterSheet._cache.size(), 0, "PainterSheet cached core sheet")
	FireLook.material()
	FireLook.mesh()
	FireLook.flame_mesh()
	FireFieldSmoke.material()
	FireLook._book = FireLook.Book.READY
	FireFieldSmoke._book = FireLook.Book.READY
	var root_script := load("res://scenes/root.gd") as GDScript
	root_script.call(&"_release_static_caches")
	PainterOcclusionGpu._reset_shutdown_for_test()
	assert_eq(PainterSheet._cache.size(), 0, "Root teardown clears painter/sheet.gd cache")
	assert_eq(FireLook.book_state(), FireLook.Book.NONE, "FireLook resets book state to NONE")
	assert_null(FireLook._material, "FireLook._material nulled")
	assert_null(FireLook._flame_mesh, "FireLook._flame_mesh nulled")
	assert_null(FireLook._mesh, "FireLook._mesh nulled")
	assert_eq(FireFieldSmoke._book, FireLook.Book.NONE, "FireFieldSmoke resets book state to NONE")
	assert_null(FireFieldSmoke._material, "FireFieldSmoke._material nulled")
	assert_not_null(FireLook.material(), "FireLook recreates cleanly after teardown")
	assert_not_null(FireLook.mesh(), "FireLook.mesh recreates cleanly after teardown")
	assert_not_null(FireLook.flame_mesh(), "FireLook.flame_mesh recreates cleanly after teardown")
	assert_not_null(FireFieldSmoke.material(), "FireFieldSmoke recreates cleanly after teardown")
	assert_false(
		FileAccess.get_file_as_string("res://scenes/root.gd").contains("painter_sheet.gd"),
		"scenes/root.gd references painter/sheet.gd, not non-existent painter_sheet.gd"
	)
	assert_false(
		FileAccess.get_file_as_string("res://tools/bench/perf_512m.gd").contains(
			"painter_sheet.gd"
		),
		"tools/bench/perf_512m.gd references painter/sheet.gd, not non-existent painter_sheet.gd"
	)


# --- 4. Collector Buffer Decode & PainterDabs Unchanged-Sync Fast Path --------------


func test_collector_transform_from_buffer_matches_rotated_scaled_transforms() -> void:
	var xfs: Array[Transform3D] = [
		Transform3D(
			Basis.from_euler(Vector3(0.25, -1.1, 0.4)).scaled(Vector3(1.5, 0.8, 2.2)),
			Vector3(12.5, -3.25, 44.75)
		),
		Transform3D(
			Basis.from_euler(Vector3(-0.6, 2.3, -0.15)).scaled(Vector3(0.7, 1.9, 1.1)),
			Vector3(-88.0, 6.5, -19.25)
		),
	]
	for cfg: Array in [[false, false, 12], [true, false, 16], [false, true, 16], [true, true, 20]]:
		var use_col: bool = cfg[0]
		var use_cust: bool = cfg[1]
		var stride: int = cfg[2]
		var buf := PackedFloat32Array()
		buf.resize(xfs.size() * stride)
		for i in xfs.size():
			var xf := xfs[i]
			var o := i * stride
			buf[o + 0] = xf.basis.x.x
			buf[o + 1] = xf.basis.y.x
			buf[o + 2] = xf.basis.z.x
			buf[o + 3] = xf.origin.x
			buf[o + 4] = xf.basis.x.y
			buf[o + 5] = xf.basis.y.y
			buf[o + 6] = xf.basis.z.y
			buf[o + 7] = xf.origin.y
			buf[o + 8] = xf.basis.x.z
			buf[o + 9] = xf.basis.y.z
			buf[o + 10] = xf.basis.z.z
			buf[o + 11] = xf.origin.z
		for i in xfs.size():
			var decoded := PainterOcclusionCollector.transform_from_buffer(buf, i, stride)
			assert_true(
				decoded.is_equal_approx(xfs[i]),
				(
					"stride=%d (col=%s cust=%s) idx=%d matches Transform3D"
					% [stride, use_col, use_cust, i]
				)
			)


func test_painter_dabs_unchanged_sync_skips_rebuild_and_height_copy() -> void:
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "p5a_dabs_fast", 5)
	var map := Node3D.new()
	add_child_autofree(map)
	var terrain := AuthoredTerrain.create(doc)
	map.add_child(terrain)
	var mat := ShaderMaterial.new()
	var dabs := PainterDabs.new()
	var sites := [PainterSites.site(1.0, -1.0, 0.3, 0.0, 0.2)]
	assert_eq(dabs.sync(map, terrain, mat, sites), 1, "cold sync builds 1 dab")
	var before_counts := dabs.counts()
	assert_eq(before_counts.x, 1)
	assert_eq(dabs.sync(map, terrain, mat, sites), 0, "unchanged sync builds 0 dabs")
	assert_eq(dabs.parts, {}, "unchanged sync takes early fast path")
	assert_eq(dabs.counts(), before_counts, "existing dabs preserved")
	dabs.clear()
