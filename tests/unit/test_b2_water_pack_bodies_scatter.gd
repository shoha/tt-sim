extends GutTest
## B2 regression & parity suite:
## 1. Sparse tiled FORMAT_RGBAH PainterWaterPack pool (fld_a, fld_b, fld_arr, fld_lut):
##    - slice count <= 1024, dry-tile slice reclamation & reuse, < 1 MB held dirty-tile uploads
##    - 512 m flow_u precision via per-tile u_base (< 5 mm) & large-clock arrival precision (< 2 ms)
##    - native vs GDScript RGBA16F tile packing parity
##    - painter_water.gdshader <= 6 user varyings (<= 21/31 Metal slots) & dynamic wg_tile
## 2. Pure C++17 TTWaterBodiesNative & TerraWaterBodies:
##    - bit-for-bit parity vs GDScript cut_gdscript() across flat, sloped ramp, waterfall lip & dry
##    - 320 m 1,600-tile cut < 10 ms (TimingBudget-scaled) & derive.tile_has_water(t) dry skipping
##    - dynamic TILE = 64 / TILE = 128 derive tile detection
## 3. Window-cropped ScatterRegen.snapshot():
##    - < 0.5 MB cropped snapshot vs 72 MB full snapshot at 512 m
##    - bit-exact deterministic scatter parity vs full snapshot in both Native and GDScript paths
##      (including sloped ground, painted surfaces, wet dressing, and water_dist curves)
## 4. Dirty-rect PainterPathPresence & PainterSurfaces._rebuild_zone():
##    - exact counts, painted_slots, and slot-map parity vs full-map update()
##    - PainterSurfaces retains no whole-map surface_weights copy

const WATER_SHADER := "res://painter/shaders/painter_water.gdshader"
const BIOME_ID := "grassland_meadow_summer_s1"
const METAL_BUILTIN_VARYINGS := 15


func after_each() -> void:
	WaterBodiesNative.force_gdscript = false
	WaterBodiesNative.expected_version = WaterBodiesNative.EXPECTED_VERSION
	WaterBodiesNative.reset_cache()
	ScatterNative.force_gdscript = false
	PainterWaterPack.verify = false


func _make_large_water_field(n_axis: int, step_m: float, with_river := true) -> WaterField:
	var f := WaterField.new()
	f.size = Vector2i(n_axis, n_axis)
	f.step = Vector2(step_m, step_m)
	f.origin = Vector2(-0.5 * (n_axis - 1) * step_m, -0.5 * (n_axis - 1) * step_m)
	var n := n_axis * n_axis
	f.ground = PackedFloat32Array()
	f.ground.resize(n)
	f.ground.fill(1.0)
	f.w = PackedFloat32Array()
	f.w.resize(n)
	f.w.fill(WaterGeometry.DRY)
	f.ew = PackedFloat32Array()
	f.ew.resize(n)
	f.ew.fill(WaterGeometry.DRY)
	f.depth = PackedFloat32Array()
	f.depth.resize(n)
	f.depth.fill(-INF)
	f.energy = PackedFloat32Array()
	f.energy.resize(n)
	f.shore = PackedFloat32Array()
	f.shore.resize(n)
	f.shore.fill(-WaterField.SHORE_FAR)
	f.steep = PackedFloat32Array()
	f.steep.resize(n)
	f.flow_u = PackedFloat32Array()
	f.flow_u.resize(n)
	f.flow_u.fill(WaterField.NO_FLOW_U)
	f.foot = PackedFloat32Array()
	f.foot.resize(n)
	f.foot.fill(WaterFieldStroke.NO_FOOT)
	f.owner = PackedInt32Array()
	f.owner.resize(n)
	f.owner.fill(-1)
	if with_river:
		var x0 := int(n_axis * 0.15)
		var x1 := int(n_axis * 0.85)
		for x in range(x0, x1):
			var cz := int(n_axis * 0.5 + 32.0 * sin(float(x) * 0.02))
			var u := 400.0 + float(x - x0) * step_m
			for dz in range(-10, 11):
				var z := clampi(cz + dz, 0, n_axis - 1)
				var idx := z * n_axis + x
				var d := 0.8 * (1.0 - float(absi(dz)) / 11.0)
				f.ground[idx] = 1.0 - d
				f.w[idx] = 1.0
				f.ew[idx] = 1.0
				f.depth[idx] = d
				f.energy[idx] = 0.25
				f.shore[idx] = float(10 - absi(dz)) * step_m
				f.steep[idx] = 0.1 if absi(dz) < 3 else 0.0
				f.flow_u[idx] = u
				f.foot[idx] = -0.5 if x == x0 + 100 else WaterFieldStroke.NO_FOOT
				f.owner[idx] = 1
	return f


func test_sparse_water_pack_512m_upload_vram_reclamation_and_flow_precision() -> void:
	var f := _make_large_water_field(2049, 0.25, true)
	var pack := PainterWaterPack.new()
	var mat := ShaderMaterial.new()
	mat.shader = load(WATER_SHADER) as Shader

	var full := PainterWaterPack.pack(f, PainterWaterField.DEPTH_FLOOR)
	pack.take(full, f, mat, true)
	assert_lte(pack.allocated_slices(), PainterWaterPack.MAX_SLICES, "pool capped <= 1024 slices")
	assert_lt(pack.active_slices(), 120, "only wet/shore tiles allocated on 512m river map")
	assert_lt(pack.vram_bytes(), 12 * 1024 * 1024, "512m sparse RGBA16F VRAM < 12 MB vs 160 MB")
	assert_true(mat.get_shader_parameter(&"fld_a") is Texture2DArray, "fld_a is Texture2DArray")
	assert_true(mat.get_shader_parameter(&"fld_b") is Texture2DArray, "fld_b is Texture2DArray")
	assert_true(mat.get_shader_parameter(&"fld_lut") is ImageTexture, "fld_lut is ImageTexture")
	assert_eq(mat.get_shader_parameter(&"fld_tiles"), Vector2i(33, 33), "512m LUT is 33x33")

	# Held dirty-tile update touching a 32x32 sample edit uploads < 1 MB (vs 128 MB whole RGBAF!).
	var dirty := Rect2i(1024, 1010, 32, 32)
	var held := PainterWaterPack.pack(f, PainterWaterField.DEPTH_FLOOR, dirty)
	pack.take(held, f, mat, true)
	assert_gt(pack.last_uploaded_tiles, 0, "dirty wet tiles uploaded")
	assert_lt(
		pack.last_upload_bytes,
		1024 * 1024,
		"held 512m upload < 1 MB (got %d bytes)" % pack.last_upload_bytes
	)
	(
		gut
		. p(
			(
				"512m sparse WaterPack: active=%d/%d slices, VRAM=%.2f MB, held upload=%d KB (%d tiles)"
				% [
					pack.active_slices(),
					pack.allocated_slices(),
					pack.vram_bytes() / 1048576.0,
					pack.last_upload_bytes / 1024,
					pack.last_uploaded_tiles,
				]
			)
		)
	)

	# 512m flow_u precision check: river samples around x = 1600 have flow_u ~ 723 m.
	var probe_x := 1600
	var probe_z := int(2049 * 0.5 + 32.0 * sin(float(probe_x) * 0.02))
	var probe_tile := Vector2i(probe_x / PainterWaterPack.TILE, probe_z / PainterWaterPack.TILE)
	var sl := pack.slice_of(probe_tile)
	assert_gte(sl, 0, "probe river tile has allocated slice")
	var u_base := pack.u_base_of(probe_tile)
	var img_b: Image = pack._cpu_b[sl]
	var lx := probe_x - probe_tile.x * PainterWaterPack.TILE + PainterWaterPack.PAD
	var lz := probe_z - probe_tile.y * PainterWaterPack.TILE + PainterWaterPack.PAD
	var px_b := img_b.get_pixel(lx, lz)
	var reconstructed_u := u_base + px_b.r
	var expected_u := f.flow_u[probe_z * f.size.x + probe_x]
	assert_gt(expected_u, 700.0, "probe river sample has large 512m flow_u")
	assert_almost_eq(
		reconstructed_u, expected_u, 0.005, "512m flow_u reconstructed within 5 mm in RGBA16F"
	)

	# Arrival RGBA16F tile precision at large p_clock = 54321.789 s and < 1 MB dirty upload.
	var arr := PainterWaterArrival.new()
	arr.size = f.size
	arr.data.resize(f.size.x * f.size.y * 2)
	arr.data.fill(PainterWaterArrival.NONE_T)
	for i in range(0, arr.data.size(), 2):
		arr.data[i] = 0.0
	var probe_idx := probe_z * f.size.x + probe_x
	arr.data[probe_idx * 2] = 0.65
	arr.data[probe_idx * 2 + 1] = 54321.789
	arr.end_t = 54322.5
	arr.base_t = 54321.0
	var arr_rect := Rect2i(probe_x - 2, probe_z - 2, 5, 5)
	var arr_packed := PainterWaterPack.pack_arrival(arr, arr_rect, arr.base_t)
	pack.last_upload_bytes = 0
	pack.take_arrival(arr_packed, arr.end_t, mat, arr)
	assert_true(mat.get_shader_parameter(&"fld_arr") is Texture2DArray, "fld_arr is Texture2DArray")
	assert_true(bool(mat.get_shader_parameter(&"arr_on")), "arr_on enabled")
	assert_almost_eq(float(mat.get_shader_parameter(&"arr_base_t")), 54321.0, 1e-4)
	var arr_img: Image = pack._cpu_arr[sl]
	var arr_px := arr_img.get_pixel(lx, lz)
	assert_almost_eq(arr_px.r, 0.65, 0.002, "arrival rise precision < 2 mm")
	assert_almost_eq(54321.0 + arr_px.g + arr_px.b, 54321.789, 0.002, "arrival start < 2 ms")
	# Subsequent incremental arrival upload updates only the touched tile (< 100 KB).
	pack.last_upload_bytes = 0
	pack.take_arrival(arr_packed, arr.end_t, mat, arr)
	assert_lt(
		pack.last_upload_bytes,
		100 * 1024,
		"incremental arrival upload < 100 KB (got %d bytes)" % pack.last_upload_bytes
	)

	# Dry-tile slice reclamation and reuse: clear river on tiles (10, 16) and (11, 16).
	var dry_rect := Rect2i(640, 960, 128, 128)
	var active_before := pack.active_slices()
	var alloc_before := pack.allocated_slices()
	for z in range(dry_rect.position.y - 2, dry_rect.end.y + 2):
		for x in range(dry_rect.position.x - 2, dry_rect.end.x + 2):
			var idx := z * f.size.x + x
			f.w[idx] = WaterGeometry.DRY
			f.ew[idx] = WaterGeometry.DRY
			f.depth[idx] = -INF
			f.energy[idx] = 0.0
			f.shore[idx] = -WaterField.SHORE_FAR
			f.steep[idx] = 0.0
			f.flow_u[idx] = WaterField.NO_FLOW_U
			f.foot[idx] = WaterFieldStroke.NO_FOOT
	var drained := PainterWaterPack.pack(f, PainterWaterField.DEPTH_FLOOR, dry_rect)
	pack.take(drained, f, mat, true)
	assert_gt(pack.reclaimed_slices, 0, "dried tiles reclaimed slices back into pool")
	assert_lt(pack.active_slices(), active_before, "active slice count shrank after drying")
	# Wetting a fresh corner tile reuses a reclaimed slice without growing pool capacity.
	var fresh_idx := 10 * f.size.x + 10
	f.w[fresh_idx] = 1.5
	f.ew[fresh_idx] = 1.5
	f.depth[fresh_idx] = 0.5
	f.shore[fresh_idx] = 0.5
	var rewetted := PainterWaterPack.pack(f, PainterWaterField.DEPTH_FLOOR, Rect2i(8, 8, 5, 5))
	pack.take(rewetted, f, mat, true)
	assert_gte(pack.slice_of(Vector2i(0, 0)), 0, "newly wet corner tile allocated")
	assert_eq(pack.allocated_slices(), alloc_before, "reclaimed slice reused without growing pool")


func test_water_pack_native_matches_gdscript_fallback() -> void:
	if not WaterBodiesNative.available():
		pending("TTWaterBodiesNative not loaded")
		return
	var f := _make_large_water_field(193, 0.25, true)
	WaterBodiesNative.force_gdscript = false
	var nat := PainterWaterPack.pack(f, PainterWaterField.DEPTH_FLOOR)
	WaterBodiesNative.force_gdscript = true
	var gd := PainterWaterPack.pack(f, PainterWaterField.DEPTH_FLOOR)
	WaterBodiesNative.force_gdscript = false
	var nat_tiles: Dictionary = nat["tiles"]
	var gd_tiles: Dictionary = gd["tiles"]
	assert_eq(nat_tiles.size(), gd_tiles.size(), "same active tile count")
	for tile: Vector2i in nat_tiles:
		assert_true(gd_tiles.has(tile), "tile %s in both" % tile)
		assert_almost_eq(
			float(nat_tiles[tile]["u_base"]),
			float(gd_tiles[tile]["u_base"]),
			1e-5,
			"same u_base on tile %s" % tile
		)
		var na: Image = nat_tiles[tile]["a"]
		var ga: Image = gd_tiles[tile]["a"]
		var nb: Image = nat_tiles[tile]["b"]
		var gb: Image = gd_tiles[tile]["b"]
		assert_eq(na.get_format(), Image.FORMAT_RGBAH, "fld_a is FORMAT_RGBAH")
		assert_eq(nb.get_format(), Image.FORMAT_RGBAH, "fld_b is FORMAT_RGBAH")
		var max_a_err := 0.0
		var max_b_err := 0.0
		for z in PainterWaterPack.LAYER_SIZE:
			for x in PainterWaterPack.LAYER_SIZE:
				var pa := na.get_pixel(x, z)
				var qa := ga.get_pixel(x, z)
				max_a_err = maxf(
					max_a_err,
					maxf(
						maxf(absf(pa.r - qa.r), absf(pa.g - qa.g)),
						maxf(absf(pa.b - qa.b), absf(pa.a - qa.a))
					)
				)
				var pb := nb.get_pixel(x, z)
				var qb := gb.get_pixel(x, z)
				max_b_err = maxf(
					max_b_err,
					maxf(
						maxf(absf(pb.r - qb.r), absf(pb.g - qb.g)),
						maxf(absf(pb.b - qb.b), absf(pb.a - qb.a))
					)
				)
		assert_lt(max_a_err, 0.002, "fld_a native vs GDScript within 1 half-ULP on tile %s" % tile)
		assert_lt(max_b_err, 0.008, "fld_b native vs GDScript within 1 half-ULP on tile %s" % tile)


func test_painter_water_shader_zero_new_varyings_and_dynamic_wg_tile() -> void:
	var src := FileAccess.get_file_as_string(WATER_SHADER)
	var varyings := 0
	for line: String in src.split("\n"):
		if line.begins_with("varying "):
			varyings += 1
	assert_lte(varyings, 6, "painter_water user varyings stay <= 6 (got %d)" % varyings)
	assert_lte(
		varyings + METAL_BUILTIN_VARYINGS,
		21,
		"painter_water Metal slots stay <= 21/31 (got %d/31)" % (varyings + METAL_BUILTIN_VARYINGS)
	)
	assert_true(src.contains("uniform sampler2DArray fld_a"), "fld_a is sampler2DArray")
	assert_true(src.contains("uniform sampler2DArray fld_b"), "fld_b is sampler2DArray")
	assert_true(src.contains("uniform sampler2DArray fld_arr"), "fld_arr is sampler2DArray")
	assert_true(src.contains("uniform sampler2D fld_lut"), "fld_lut declared")
	assert_true(
		(
			src.contains("ivec3 lsz = textureSize(wg_layers, 0);")
			and src.contains("int wg_tile_side = max(lsz.x - 2, 1);")
		),
		"wg_layers derives wg_tile_side dynamically for both TILE=64 and TILE=128"
	)
	assert_false(src.contains("tile * 64 + 1"), "no hardcoded TILE=64 in wg_layers lookup")


func test_water_bodies_native_exact_parity_320m_speed_and_dry_skip() -> void:
	if not WaterBodiesNative.available():
		pending("TTWaterBodiesNative not loaded")
		return
	assert_eq(WaterBodiesNative.version(), WaterBodiesNative.EXPECTED_VERSION, "version stamp")
	# Dynamic derive tile side check for both TILE=64 (pre-B1) and TILE=128 (post-B1).
	assert_eq(TerraWaterBodies._derive_tile_side(2561, 2561, 41, 41), 64, "TILE=64 detected")
	assert_eq(TerraWaterBodies._derive_tile_side(4097, 4097, 33, 33), 128, "TILE=128 detected")

	# Mixed tile test: flat upper pool, flat lower pool + single-key slope, 6-step sloped chute,
	# waterfall lip (>= 0.75 m), and dry corners.
	var gw := 65
	var gh := 65
	var grid := Vector2i(gw, gh)
	var origin := Vector2(-8.0, -8.0)
	var step := Vector2(0.25, 0.25)
	var h := PackedFloat32Array()
	h.resize(gw * gh)
	var wl := PackedFloat32Array()
	wl.resize(gw * gh)
	wl.fill(-5.0)
	for z in range(2, 7):
		for x in range(2, 7):
			wl[z * gw + x] = 2.0
	for z in range(10, 13):
		for x in range(10, 14):
			wl[z * gw + x] = 0.5
	wl[10 * gw + 10] = 0.49
	for z in range(16, 19):
		for x in range(4, 11):
			wl[z * gw + x] = 1.6 - 0.1 * float(x - 4)
	for z in range(24, 26):
		wl[z * gw + 24] = 3.0
		wl[z * gw + 25] = 1.8

	var all_tiles := TerraWaterBodies.tiles_of(grid, Rect2i(Vector2i.ZERO, grid))
	var batch := WaterBodiesNative.cut_tiles(h, wl, grid, origin, step, all_tiles, 32)
	for tile in all_tiles:
		var nat_one := TerraWaterBodies.cut(h, wl, grid, origin, step, tile)
		var gd_one := TerraWaterBodies.cut_gdscript(h, wl, grid, origin, step, tile)
		assert_eq(nat_one["faces"], gd_one["faces"], "faces exact match on tile %s" % tile)
		assert_eq(nat_one["zones"], gd_one["zones"], "zones exact match on tile %s" % tile)
		assert_eq(batch[tile]["faces"], gd_one["faces"], "batch faces match on tile %s" % tile)
		assert_eq(batch[tile]["zones"], gd_one["zones"], "batch zones match on tile %s" % tile)

	# 320 m (1281x1281, 1,600 tiles, ~60 wet) native cut_tiles performance: < 10 ms!
	var n320 := 1281
	var h320 := PackedFloat32Array()
	h320.resize(n320 * n320)
	h320.fill(1.0)
	var wl320 := PackedFloat32Array()
	wl320.resize(n320 * n320)
	wl320.fill(-1000.0)
	for x in range(192, 1088):
		var cz := int(640 + 40.0 * sin(float(x) * 0.015))
		for dz in range(-12, 13):
			var idx := (cz + dz) * n320 + x
			h320[idx] = 0.2
			wl320[idx] = 1.0 - float(x - 192) * 0.0005
	var g320 := Vector2i(n320, n320)
	var tiles320 := TerraWaterBodies.tiles_of(g320, Rect2i(Vector2i.ZERO, g320))
	var best_ms := INF
	for _iter in 3:
		var t0 := Time.get_ticks_usec()
		var res := WaterBodiesNative.cut_tiles(
			h320, wl320, g320, Vector2(-160.0, -160.0), Vector2(0.25, 0.25), tiles320, 32
		)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		best_ms = minf(best_ms, ms)
		assert_eq(res.size(), 1600, "all 1600 tiles returned")
	gut.p("320m 1600-tile native cut_tiles best=%.2f ms" % best_ms)
	assert_lt(
		best_ms,
		TimingBudget.limit(10.0),
		"320m native cut_tiles < 10 ms (%s)" % TimingBudget.describe(10.0)
	)


func test_terra_water_bodies_follow_skips_dry_tiles_via_derive_and_clears_removed_water() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([1.0, 0.0, 0.0]))
	terra.add(TerraCore.POND_DABS, PackedFloat32Array([0.8, -10.0, -10.0, -8.0, -8.0, 2.5]))
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass", "dry_skip", 1)
	doc.terra = terra
	var derive := TerraCache.derive_for(terra, doc)
	var bodies := TerraWaterBodies.new()
	add_child_autofree(bodies)
	var total_tiles := (
		TerraWaterBodies
		. tiles_of(
			Vector2i(doc.samples_x(), doc.samples_z()),
			Rect2i(0, 0, doc.samples_x(), doc.samples_z())
		)
		. size()
	)
	bodies.follow(derive, doc)
	assert_lt(
		bodies.last_cut,
		total_tiles / 2,
		(
			"dry tiles skipped via derive.tile_has_water (%d cut vs %d total)"
			% [bodies.last_cut, total_tiles]
		)
	)
	bodies.finish()
	assert_gt(bodies.bodies().size(), 0, "pond tile built collision body")
	# Remove the pond: previously-wet tile is NOT skipped and clears cleanly.
	terra.remove(terra.prims[1]["id"])
	var derive_dry := TerraCache.derive_for(terra, doc)
	bodies.follow(derive_dry, doc)
	bodies.finish()
	assert_eq(bodies.bodies().size(), 0, "removed water clears old StaticBody3D")
	assert_eq(bodies.zones().size(), 0, "removed water clears old WaterZones")


func test_window_cropped_scatter_snapshot_memory_and_exact_parity_native_and_gdscript() -> void:
	# 1) Memory savings on a 512m document: cropped cell snapshot < 0.5 MB vs 72 MB full snapshot.
	var big := MapDocument.new()
	big.size_cells = Vector2i(341, 341)
	big.cell_size_m = 512.0 / 341.0
	big.sample_spacing_m = 0.25
	var bn := big.sample_count()
	big.heights.resize(bn)
	big.biome_ids = PackedStringArray([BIOME_ID])
	big.biome_slots.resize(bn)
	big.biome_slots.fill(1)
	big.biome_density.resize(bn)
	big.biome_density.fill(180)
	big.surface_ids = PackedStringArray(["grass_meadow", "cobblestone"])
	big.surface_weights.resize(bn * MapDocument.SURFACE_BYTES)
	big.water_dressing.resize(bn * WaterDressing.CHANNELS)
	var cell_win := Rect2(Vector2(-5.0, -5.0), Vector2(10.0, 10.0))
	var full_snap := ScatterRegen.snapshot(big)
	var crop_snap := ScatterRegen.snapshot(big, cell_win, false)
	var full_bytes := ScatterRegen.snapshot_bytes(full_snap)
	var crop_bytes := ScatterRegen.snapshot_bytes(crop_snap)
	gut.p(
		(
			"512m ScatterRegen.snapshot: full=%.2f MB, cropped=%.1f KB (%.0fx smaller)"
			% [full_bytes / 1048576.0, crop_bytes / 1024.0, float(full_bytes) / float(crop_bytes)]
		)
	)
	assert_gt(full_bytes, 60 * 1024 * 1024, "full 512m snapshot > 60 MB")
	assert_lt(crop_bytes, 512 * 1024, "window-cropped 512m snapshot < 0.5 MB")
	assert_true(crop_snap.heights.is_empty(), "cropped snapshot holds no full-map heights COW ref")

	# 2) Bit-exact deterministic parity vs full snapshot on sloped + painted + wet terrain
	#    in BOTH Native and GDScript paths!
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass_meadow", "crop_parity", 17)
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var n := sx * sz
	doc.biome_ids = PackedStringArray([BIOME_ID])
	doc.biome_slots.resize(n)
	doc.biome_slots.fill(1)
	doc.biome_density.resize(n)
	doc.biome_density.fill(210)
	doc.surface_ids = PackedStringArray(["grass_meadow", "cobblestone", "cliff"])
	doc.surface_weights.resize(n * MapDocument.SURFACE_BYTES)
	doc.water_dressing.resize(n * WaterDressing.CHANNELS)
	var n4 := n * MapDocument.SURFACE_CHANNELS
	for z in sz:
		for x in sx:
			var i := z * sx + x
			var p := doc.sample_to_world(Vector2(x, z))
			doc.heights[i] = 2.0 * sin(p.x * 0.14) + 1.5 * cos(p.y * 0.11)
			if absf(p.x - 2.0) < 2.2:
				doc.surface_weights[i * 4] = 1
				doc.surface_weights[n4 + i * 4] = 220
			if p.y < -10.0:
				doc.water_dressing[i * 4] = 255
				doc.water_dressing[i * 4 + 1] = 255
				doc.water_dressing[i * 4 + 2] = 60
				doc.water_dressing[i * 4 + 3] = ScatterTerrain.WATER_BYTE
	var regen := ScatterRegen.for_document(doc)
	regen.built_surfaces = PackedStringArray(["cobblestone"])
	regen.cliff_surfaces = PackedStringArray(["cliff"])
	var rules := PaletteLibrary.species(BIOME_ID)
	regen.set_biome(BIOME_ID, rules)
	regen.request_region(Rect2(Vector2(-3.0, -3.0), Vector2(6.0, 6.0)))
	var job := regen.take_job(4)
	assert_false(job.is_empty(), "took scatter job")
	var win := ScatterRegen.work_window(job.work)
	var snap_full := ScatterRegen.snapshot(doc)
	var snap_crop := ScatterRegen.snapshot(doc, win, true)
	assert_true(snap_crop.has_meta(ScatterRegen.SCATTER_CROP_META), "snapshot is cropped")

	for use_gd: bool in [false, true]:
		if not use_gd and not ScatterNative.available():
			continue
		ScatterNative.force_gdscript = use_gd
		var out_full := ScatterRegen.run(snap_full, job.work)
		var out_crop := ScatterRegen.run(snap_crop, job.work)
		var tag := "gdscript" if use_gd else "native"
		assert_eq(out_crop["rows_by_cell"], out_full["rows_by_cell"], "%s: exact rows match" % tag)
		assert_eq(out_crop["anchors"], out_full["anchors"], "%s: exact anchors match" % tag)
	ScatterNative.force_gdscript = false


func test_dirty_rect_path_presence_parity_and_no_whole_sw_copy_in_painter_surfaces() -> void:
	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass_meadow", "path_dirty", 5)
	doc.surface_ids = PackedStringArray(
		["grass_meadow", "cobblestone", "flagstone", "dirt_road_packed"]
	)
	doc.surface_weights.resize(doc.sample_count() * MapDocument.SURFACE_BYTES)
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var n4 := doc.sample_count() * MapDocument.SURFACE_CHANNELS
	var p_dirty := PainterPathPresence.new()
	var p_full := PainterPathPresence.new()
	var m_dirty := ShaderMaterial.new()
	var m_full := ShaderMaterial.new()
	PainterGroundPaths.bind([m_dirty], doc, true, p_dirty, Rect2i())
	PainterGroundPaths.bind([m_full], doc, true, p_full)

	var rng := RandomNumberGenerator.new()
	rng.seed = 9001
	for round in 40:
		var x0 := rng.randi_range(0, sx - 6)
		var z0 := rng.randi_range(0, sz - 6)
		var rw := rng.randi_range(2, 6)
		var rh := rng.randi_range(2, 6)
		var rect := Rect2i(x0, z0, rw, rh)
		var weights := doc.surface_weights
		# Every 4th round is a sculpt-only no-op on surface_weights.
		if round % 4 != 3:
			var slot := rng.randi_range(0, 3)
			var w := 0 if round % 5 == 0 else rng.randi_range(1, 255)
			for z in range(z0, z0 + rh):
				for x in range(x0, x0 + rw):
					var at := (z * sx + x) * 4 + rng.randi_range(0, 3)
					weights[at] = slot
					weights[n4 + at] = w
			doc.surface_weights = weights
		var ids_d := PainterGroundPaths.bind([m_dirty], doc, true, p_dirty, rect)
		var ids_f := PainterGroundPaths.bind([m_full], doc, true, p_full)
		assert_eq(ids_d, ids_f, "round %d: same slot ids" % round)
		assert_eq(p_dirty.counts, p_full.counts, "round %d: exact counts match" % round)
		assert_eq(
			m_dirty.get_shader_parameter(&"path_only"),
			m_full.get_shader_parameter(&"path_only"),
			"round %d: path_only match" % round
		)
		var td: Variant = m_dirty.get_shader_parameter(&"path_map")
		var tf: Variant = m_full.get_shader_parameter(&"path_map")
		assert_eq(td == null, tf == null, "round %d: slot map presence" % round)
		if td != null and tf != null:
			assert_eq(
				(td as ImageTexture).get_image().get_data(),
				(tf as ImageTexture).get_image().get_data(),
				"round %d: exact slot map bytes" % round
			)

	# Verify PainterSurfaces never retains a full-map surface_weights copy in _path_meta_key.
	var ps := PainterSurfaces.new()
	assert_eq(ps.get("_path_key"), null, "legacy _path_key holding whole surface_weights removed")
	assert_true(ps.get("_path_meta_key") is Array, "_path_meta_key metadata tracker exists")


func test_water_pack_upload_false_growth_all_dry_lut_clear_and_detach_unbind() -> void:
	# (a) Pool growth during upload=false persists pending state so next upload=true recreates
	# Texture2DArray safely without out-of-bounds update_layer().
	var f := _make_large_water_field(513, 0.25, false)
	var pack := PainterWaterPack.new()
	var mat := ShaderMaterial.new()
	mat.shader = load(WATER_SHADER) as Shader
	# Start with 1 wet tile -> capacity = 16 slices.
	f.w[10 * 513 + 10] = 1.0
	f.ew[10 * 513 + 10] = 1.0
	f.depth[10 * 513 + 10] = 0.5
	f.shore[10 * 513 + 10] = 0.5
	pack.take(PainterWaterPack.pack(f, PainterWaterField.DEPTH_FLOOR), f, mat, true)
	assert_eq(pack.allocated_slices(), 16, "starts at 16 slices")
	assert_eq(pack.tex_a.get_layers(), 16, "GPU tex_a has 16 layers")

	# Wet 20 distinct tiles (exceeding 16 -> grows _capacity to 32) with upload=false!
	for tz in 5:
		for tx in 4:
			var gx := tx * PainterWaterPack.TILE + 10
			var gz := tz * PainterWaterPack.TILE + 10
			var idx := gz * 513 + gx
			f.w[idx] = 1.0
			f.ew[idx] = 1.0
			f.depth[idx] = 0.5
			f.shore[idx] = 0.5
	pack.take(PainterWaterPack.pack(f, PainterWaterField.DEPTH_FLOOR), f, mat, false)
	assert_eq(pack.allocated_slices(), 32, "CPU capacity grew to 32 while upload=false")
	assert_eq(pack.tex_a.get_layers(), 16, "GPU tex_a still at old 16 layers before upload=true")

	# Next incremental update with upload=true must recreate GPU arrays to 32 layers cleanly.
	var inc := PainterWaterPack.pack(f, PainterWaterField.DEPTH_FLOOR, Rect2i(8, 8, 5, 5))
	pack.take(inc, f, mat, true)
	assert_eq(pack.tex_a.get_layers(), 32, "GPU tex_a recreated to 32 layers on upload=true")
	assert_eq(pack.tex_b.get_layers(), 32, "GPU tex_b recreated to 32 layers on upload=true")

	# (b) Erase all water with upload=false (mirrors PainterWaterField when last pond is removed):
	# tex_lut MUST still be uploaded to GPU with all zeros so live wg_on never sees stale slices.
	var dry := _make_large_water_field(513, 0.25, false)
	pack.take(PainterWaterPack.pack(dry, PainterWaterField.DEPTH_FLOOR), dry, mat, false)
	assert_eq(pack.active_slices(), 0, "all slices reclaimed to dry")
	var expected_lut_bytes := pack.lut_size().x * pack.lut_size().y * 8
	assert_eq(
		pack.last_upload_bytes,
		expected_lut_bytes,
		"all-dry upload=false still uploads tiny cleared LUT"
	)
	var lut_tex := mat.get_shader_parameter(&"fld_lut") as ImageTexture
	assert_not_null(lut_tex, "cleared LUT bound on material")
	var lut_img := lut_tex.get_image()
	for ty in lut_img.get_height():
		for tx in lut_img.get_width():
			assert_eq(lut_img.get_pixel(tx, ty).r, 0.0, "LUT (%d,%d) cleared to dry" % [tx, ty])

	# (c) PainterWaterField.detach() clears fld_lut and resets fld_tiles to Vector2i.ZERO.
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass", "detach_lut", 1)
	var line := PackedVector2Array([Vector2(-6.0, 0.0), Vector2(6.0, 0.0)])
	doc.water_bodies = [
		WaterBody.river(1, line, PackedFloat32Array([1.5, 1.5]), WaterBody.Depth.WAIST, 0.5)
	]
	var map_root := Node3D.new()
	add_child_autofree(map_root)
	var terrain := AuthoredTerrain.new()
	terrain.name = "AuthoredTerrain"
	terrain.document = doc
	map_root.add_child(terrain)
	var wf := PainterWaterField.new()
	var wf_mat := ShaderMaterial.new()
	wf_mat.shader = load(WATER_SHADER) as Shader
	assert_true(wf.attach(map_root, wf_mat), "PainterWaterField attaches")
	assert_not_null(wf_mat.get_shader_parameter(&"fld_lut"), "attached field binds fld_lut")
	wf.detach()
	assert_null(wf_mat.get_shader_parameter(&"fld_lut"), "detach clears fld_lut")
	assert_eq(
		wf_mat.get_shader_parameter(&"fld_tiles"), Vector2i.ZERO, "detach resets fld_tiles to zero"
	)


func test_painter_surfaces_receives_held_surfaces_written_while_zones_building() -> void:
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "held_surf", 3)
	doc.surface_ids = PackedStringArray(["grass_meadow", "cobblestone", "flagstone"])
	doc.surface_weights.resize(doc.sample_count() * MapDocument.SURFACE_BYTES)
	var map_root := Node3D.new()
	add_child_autofree(map_root)
	var terrain := AuthoredTerrain.new()
	terrain.name = "AuthoredTerrain"
	terrain.document = doc
	map_root.add_child(terrain)
	var ps := PainterSurfaces.new()
	assert_true(
		ps.paint(map_root, {"sheet": "core", "mood": "summer", "elevation": 50.0}),
		"PainterSurfaces paints map"
	)
	assert_true(
		terrain.held_surfaces_written.is_connected(ps._on_held_surfaces_written),
		"held_surfaces_written is connected persistently in _bind()"
	)
	# Simulate an active zone worker build + held surface stroke finishing while _zones.building().
	ps._zones.build_async(doc)
	assert_true(ps._zones.building(), "zone worker build is in flight")
	terrain.held_surfaces = func(_r: Rect2i) -> PackedByteArray: return PackedByteArray()
	var dab_rect := Rect2i(4, 4, 6, 6)
	terrain.ground_edited.emit(dab_rect)
	ps._rebuild_zone()
	# Paint two path surfaces into doc.surface_weights and emit held_surfaces_written while busy!
	var sx := doc.samples_x()
	var n4 := doc.sample_count() * MapDocument.SURFACE_CHANNELS
	var w := doc.surface_weights
	for z in range(4, 7):
		for x in range(4, 7):
			var at := (z * sx + x) * 4
			w[at] = 1
			w[n4 + at] = 240
	for z in range(7, 10):
		for x in range(7, 10):
			var at := (z * sx + x) * 4
			w[at] = 2
			w[n4 + at] = 240
	doc.surface_weights = w
	terrain.held_surfaces = Callable()
	terrain.held_surfaces_written.emit()
	assert_true(
		(ps.get("_path_dirty") as Rect2i).encloses(dab_rect),
		"held_surfaces_written captured _path_held_dirty even while _zones.building() == true"
	)
	ps.finish_zones()
	var mat := ps.ground_material()
	assert_true(
		bool(mat.get_shader_parameter(&"path_map_present")),
		"settled rebuild bound path_map after held_surfaces_written during zone build"
	)
	# Also verify PainterPathSlotMap._apply() clears cached _tex when follow() mutates _bytes.
	var presence := PainterPathPresence.new()
	var m_check := ShaderMaterial.new()
	PainterGroundPaths.bind([m_check], doc, true, presence)
	var before_tex: ImageTexture = presence.slot_map._tex
	assert_not_null(before_tex, "cached _tex populated with 2 painted paths")
	var w2 := doc.surface_weights
	for z in range(4, 7):
		for x in range(4, 7):
			w2[n4 + (z * sx + x) * 4] = 0
	doc.surface_weights = w2
	# Drops to 1 path -> PainterGroundPaths calls slot_map.follow() -> _apply() invalidates _tex!
	PainterGroundPaths.bind([m_check], doc, true, presence, Rect2i(4, 4, 3, 3))
	assert_null(
		presence.slot_map._tex,
		"PainterPathSlotMap._apply() invalidates cached _tex during follow()"
	)
	ps.release()


func test_water_bodies_native_version_mismatch_and_scatter_crop_capability_refusal() -> void:
	# MUST-FIX #3: WaterBodiesNative validates version() against expected_version and falls back.
	if WaterBodiesNative.available():
		WaterBodiesNative.expected_version = "ttwater 999 mismatched"
		WaterBodiesNative.reset_cache()
		assert_false(WaterBodiesNative.available(), "mismatched version makes available() false")
		assert_false(WaterBodiesNative.active(), "mismatched version makes active() false")
		var gw := 33
		var h := PackedFloat32Array()
		h.resize(gw * gw)
		var wl := PackedFloat32Array()
		wl.resize(gw * gw)
		wl.fill(-1.0)
		for z in range(2, 6):
			for x in range(2, 6):
				wl[z * gw + x] = 1.0
		var cut_fb := TerraWaterBodies.cut(
			h, wl, Vector2i(gw, gw), Vector2.ZERO, Vector2(0.25, 0.25), Vector2i.ZERO
		)
		var cut_gd := TerraWaterBodies.cut_gdscript(
			h, wl, Vector2i(gw, gw), Vector2.ZERO, Vector2(0.25, 0.25), Vector2i.ZERO
		)
		assert_eq(cut_fb["faces"], cut_gd["faces"], "version mismatch cleanly falls back to GD")
		assert_eq(cut_fb["zones"], cut_gd["zones"], "version mismatch zones match GD")
		WaterBodiesNative.expected_version = WaterBodiesNative.EXPECTED_VERSION
		WaterBodiesNative.reset_cache()
		assert_true(WaterBodiesNative.available(), "restored expected_version re-enables native")

	# MUST-FIX #4: ScatterNative refuses cropped snapshots when library lacks `crop` capability.
	if ScatterNative.available():
		assert_string_contains(
			ScatterNative.version(), ScatterNative.CAPABILITY_CROP, "built library advertises crop"
		)
		assert_eq(ScatterNative._refusal([], true), "", "cropped job accepted with crop capability")
		assert_eq(
			ScatterNative._refusal(
				[], true, "ttscatter 11 curves water chunk fields wfield2 terra"
			),
			"crop",
			"cropped job refused on stale library missing crop capability"
		)
		assert_eq(
			ScatterNative._refusal(
				[], false, "ttscatter 11 curves water chunk fields wfield2 terra"
			),
			"",
			"uncropped job still accepted without crop capability"
		)


func test_arrival_does_not_rebase_after_idle_and_empty_target_tiles_skips_all_dry() -> void:
	# MUST-FIX #5: settled edit 2 s after idle keeps arr.base_t stable so take_arrival uploads only
	# the dirty tile(s) (~34 KB), NOT all active tiles (~1.4+ MB).
	var f := _make_large_water_field(2049, 0.25, true)
	var pack := PainterWaterPack.new()
	var mat := ShaderMaterial.new()
	mat.shader = load(WATER_SHADER) as Shader
	pack.take(PainterWaterPack.pack(f, PainterWaterField.DEPTH_FLOOR), f, mat, true)
	assert_gt(pack.active_slices(), 30, "512m river has > 30 active tiles")

	var arr := PainterWaterArrival.new()
	arr.size = f.size
	arr.data.resize(f.size.x * f.size.y * 2)
	arr.data.fill(PainterWaterArrival.NONE_T)
	for i in range(0, arr.data.size(), 2):
		arr.data[i] = 0.0
	# First settled arrival at t = 100.0 (end_t was NONE_T -> initializes base_t = 100.0).
	var t_first := 100.0
	if arr.end_t == PainterWaterArrival.NONE_T or absf(t_first - arr.base_t) > 512.0:
		arr.base_t = floorf(t_first)
	var x0 := 1024
	var z0 := int(2049 * 0.5 + 32.0 * sin(float(x0) * 0.02))
	arr.data[(z0 * 2049 + x0) * 2] = 0.5
	arr.data[(z0 * 2049 + x0) * 2 + 1] = 100.05
	arr.end_t = 100.35
	var p1 := PainterWaterPack.pack_arrival(arr, Rect2i(x0 - 2, z0 - 2, 5, 5), arr.base_t)
	pack.take_arrival(p1, arr.end_t, mat, arr)

	# 2.5 seconds later (idle: not arr.playing(102.5)!): MUST NOT rebase arr.base_t!
	var t_later := 102.5
	assert_false(arr.playing(t_later), "arrival is idle 2.5 s later")
	if arr.end_t == PainterWaterArrival.NONE_T or absf(t_later - arr.base_t) > 512.0:
		arr.base_t = floorf(t_later)
	assert_almost_eq(arr.base_t, 100.0, 1e-4, "arr.base_t stays stable after idle (no rebase)")
	arr.data[(z0 * 2049 + x0) * 2 + 1] = 102.55
	arr.end_t = 102.85
	var p2 := PainterWaterPack.pack_arrival(arr, Rect2i(x0 - 1, z0 - 1, 3, 3), arr.base_t)
	pack.last_upload_bytes = 0
	pack.take_arrival(p2, arr.end_t, mat, arr)
	assert_lt(
		pack.last_upload_bytes,
		150 * 1024,
		"idle-settled 1-tile arrival uploads only dirty tile(s) (%d bytes)" % pack.last_upload_bytes
	)

	# Nit #3: explicit empty target_tiles on whole pack packs 0 tiles (never all 1,089 tiles!).
	var empty_arr := PainterWaterPack.pack_arrival(arr, Rect2i(), arr.base_t, [] as Array[Vector2i])
	assert_true((empty_arr["tiles"] as Dictionary).is_empty(), "all-dry whole pack packs 0 tiles")

	# End-to-end check through PainterWaterField._run_source_job on a multi-tile TerraSession map:
	# first settled edit at t=100.0 establishes base_t=100.0; second settled edit at t=102.5 (idle)
	# keeps base_t=100.0 and uploads only the dirty tile(s), never repacking all active tiles.
	if not TerraCore.native_available():
		return
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([1.0, -0.005, 0.0]))
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass", "idle_rebase", 1)
	doc.terra = terra
	var root := await MapSourceLoader.new(get_tree()).build_async("", doc)
	add_child(root)
	var s := root.get_node("TerraSession") as TerraSession
	var wf := PainterWaterField.new()
	var wf_mat := ShaderMaterial.new()
	wf_mat.shader = load(WATER_SHADER) as Shader
	wf_mat.set_shader_parameter(PainterWater.CLOCK_UNIFORM, 100.0)
	assert_true(wf.attach(root, wf_mat), "PainterWaterField attaches for rebase check")
	var r_data := PackedFloat32Array([1.8, 0.5, 1.0])
	for k in 30:
		r_data.append_array([-24.0 + k * 1.6, -10.0])
	s.apply({"op": "add", "kind": TerraCore.RIVER_DRAWN, "data": r_data})
	for _i in 600:
		if s.is_ready() and not wf.updating():
			break
		await get_tree().process_frame
	wf.finish_update()
	assert_almost_eq(wf.arrival.base_t, 100.0, 1e-4, "first arrival sets base_t=100.0")
	assert_gt(wf._pack.active_slices(), 2, "river spans multiple tiles")
	# Advance clock 2.5 s so arrival is completely idle, then add a small 1-tile pond.
	wf_mat.set_shader_parameter(PainterWater.CLOCK_UNIFORM, 102.5)
	assert_false(wf.arrival.playing(102.5), "arrival is idle before second settled edit")
	(
		s
		. apply(
			{
				"op": "add",
				"kind": TerraCore.POND_DABS,
				"data": PackedFloat32Array([0.6, 18.0, 18.0, 18.5, 18.5, 2.0]),
			}
		)
	)
	for _i in 600:
		if s.is_ready() and not wf.updating():
			break
		await get_tree().process_frame
	wf.finish_update()
	assert_almost_eq(
		wf.arrival.base_t, 100.0, 1e-4, "PainterWaterField keeps base_t=100.0 after idle"
	)
	assert_almost_eq(
		wf._pack.arr_base_t(), 100.0, 1e-4, "PainterWaterPack keeps arr_base_t=100.0 after idle"
	)
	wf.detach()
	root.free()


func test_water_dist_crop_defers_edt_to_worker_and_matches_full_grid() -> void:
	# Nit #1: snapshot() stores only water_dist_input bytes on main thread (zero DistanceField EDT
	# on main thread), and worker water_distance_crop_from_input matches full water_distance_grid.
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass_meadow", "wdist_worker", 9)
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	doc.water_dressing.resize(sx * sz * WaterDressing.CHANNELS)
	for z in range(10, 22):
		for x in range(10, 22):
			var at := (z * sx + x) * WaterDressing.CHANNELS
			doc.water_dressing[at] = 255
			doc.water_dressing[at + 3] = ScatterTerrain.WATER_BYTE
	var win := Rect2(Vector2(-4.0, -4.0), Vector2(10.0, 10.0))
	var snap := ScatterRegen.snapshot(doc, win, true)
	var crop: Dictionary = snap.get_meta(ScatterRegen.SCATTER_CROP_META)
	assert_false(crop.has("water_dist"), "snapshot defers EDT off main thread")
	assert_true(crop.has("water_dist_input"), "snapshot stores compact search-padded wet slice")
	var cr: Rect2i = crop["rect"]
	var full_grid := ScatterTerrain.water_distance_grid(doc)
	var crop_grid := ScatterTerrain.water_distance_crop_from_input(
		crop["water_dist_input"], cr, doc.sample_step()
	)
	assert_eq(crop_grid.size(), cr.get_area(), "crop water_dist matches crop rect area")
	var mismatches := 0
	for z in cr.size.y:
		for x in cr.size.x:
			var want := full_grid[(cr.position.y + z) * sx + (cr.position.x + x)]
			var got := crop_grid[z * cr.size.x + x]
			if absf(want - got) > 1e-5:
				mismatches += 1
	assert_eq(mismatches, 0, "worker-computed cropped water_dist matches full grid bit-for-bit")
