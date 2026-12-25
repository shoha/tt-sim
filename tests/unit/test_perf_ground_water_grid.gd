extends GutTest

## PERF-4 verification:
## 1. Shared edge-stitched geometric LOD meshes (LOD 0..3, all 16 stitch masks) are strictly
##    +Y front-facing, manifold, and crack-free (zero T-junctions across LOD L / L+1 borders).
## 2. Camera LOD selection preserves 6% hysteresis, 100% LOD 0 across visible 18-60 m tabletop,
##    hole-tile + 4-neighbor LOD 0 locking, wet/high-relief LOD <= 2 capping, and 1-level
##    cardinal neighbor clamping.
## 3. GroundGrid eliminates steady-state CPU Image mirrors (mirror_memory_bytes() == 0), keeps
##    copy_shade_bytes() bit-exact via TerraDerive.painted_bytes("SHD"), syncs TerrainBackCaster
##    twins (mesh, custom_aabb, grid_tile), preserves wet_changed(rect), and builds 512 m grids
##    with 1 shared ArrayMesh well within budget.
## 4. Sparse WaterGrid allocates GPU layers, CPU depth images, and MeshInstance3D nodes ONLY for
##    wet tiles, shares one unit ArrayMesh per tile shape, grows cleanly when needed, and
##    reclaims both nodes and GPU slots when tiles dry out.


func after_each() -> void:
	WaterGrid.release_plants()
	WaterGrid.reset_shared()
	GroundGrid.reset_plant_wet()


## Verifies every triangle faces +Y (clockwise from above in Godot: cross.y < 0), every interior
## edge is shared by exactly 2 triangles in opposite orientation, and every outer boundary side
## visits ONLY the exact expected stride (full stride unstitched, 2*stride stitched).
func _assert_mesh_topology(dx: int, dz: int, lod: int, mask: int) -> void:
	var arrays := GroundGridLod.build_unit_arrays(dx, dz, Vector2(0.125, 0.125), lod, mask)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	assert_gt(indices.size(), 0, "lod=%d mask=%d has triangles" % [lod, mask])
	assert_eq(indices.size() % 3, 0, "triangle index count divisible by 3")

	var directed := {}
	var bad_winding := 0
	for k in range(0, indices.size(), 3):
		var a := indices[k]
		var b := indices[k + 1]
		var c := indices[k + 2]
		if (verts[b] - verts[a]).cross(verts[c] - verts[a]).y >= 0.0:
			bad_winding += 1
		for edge: Vector2i in [Vector2i(a, b), Vector2i(b, c), Vector2i(c, a)]:
			directed[edge] = int(directed.get(edge, 0)) + 1
	assert_eq(bad_winding, 0, "lod=%d mask=%d: every triangle faces +Y" % [lod, mask])

	var boundary_n: Array[int] = []
	var boundary_e: Array[int] = []
	var boundary_s: Array[int] = []
	var boundary_w: Array[int] = []
	var interior_unmatched := 0
	for edge: Vector2i in directed:
		assert_eq(
			int(directed[edge]), 1, "lod=%d mask=%d: no duplicate directed edge" % [lod, mask]
		)
		var rev := Vector2i(edge.y, edge.x)
		if directed.has(rev):
			continue
		var ua := uvs[edge.x]
		var ub := uvs[edge.y]
		if ua.y == 0.0 and ub.y == 0.0:
			boundary_n.append(int(round(ua.x)))
			boundary_n.append(int(round(ub.x)))
		elif ua.x == float(dx) and ub.x == float(dx):
			boundary_e.append(int(round(ua.y)))
			boundary_e.append(int(round(ub.y)))
		elif ua.y == float(dz) and ub.y == float(dz):
			boundary_s.append(int(round(ua.x)))
			boundary_s.append(int(round(ub.x)))
		elif ua.x == 0.0 and ub.x == 0.0:
			boundary_w.append(int(round(ua.y)))
			boundary_w.append(int(round(ub.y)))
		else:
			interior_unmatched += 1
	assert_eq(
		interior_unmatched,
		0,
		"lod=%d mask=%d: zero unmatched interior edges (manifold)" % [lod, mask]
	)

	var full := dx == GroundGridLod.TILE and dz == GroundGridLod.TILE
	var stride := GroundGridLod.stride_for_lod(lod if full else 0)
	var use_mask := mask if full and lod < GroundGridLod.MAX_LOD else 0
	_assert_side_samples(
		boundary_n, dx, stride * (2 if (use_mask & GroundGridLod.STITCH_N) != 0 else 1), "N"
	)
	_assert_side_samples(
		boundary_e, dz, stride * (2 if (use_mask & GroundGridLod.STITCH_E) != 0 else 1), "E"
	)
	_assert_side_samples(
		boundary_s, dx, stride * (2 if (use_mask & GroundGridLod.STITCH_S) != 0 else 1), "S"
	)
	_assert_side_samples(
		boundary_w, dz, stride * (2 if (use_mask & GroundGridLod.STITCH_W) != 0 else 1), "W"
	)


func _assert_side_samples(
	endpoints: Array[int], span: int, expected_step: int, side: String
) -> void:
	var unique := {}
	for v in endpoints:
		unique[v] = true
	var want := {}
	var at := 0
	while at < span:
		want[at] = true
		at += expected_step
	want[span] = true
	assert_eq(unique.size(), want.size(), "side %s exact boundary vertex count" % side)
	for v in want:
		assert_true(unique.has(v), "side %s includes boundary sample %d" % [side, v])


func test_ground_grid_lod_stitched_meshes_are_manifold_up_facing_and_crack_free() -> void:
	for lod in GroundGridLod.MAX_LOD:
		for mask in 16:
			_assert_mesh_topology(GroundGridLod.TILE, GroundGridLod.TILE, lod, mask)
	_assert_mesh_topology(GroundGridLod.TILE, GroundGridLod.TILE, GroundGridLod.MAX_LOD, 0)
	# Clipped non-square edge tiles stay LOD 0 manifold.
	_assert_mesh_topology(38, GroundGridLod.TILE, 2, 15)
	_assert_mesh_topology(GroundGridLod.TILE, 26, 2, 15)
	_assert_mesh_topology(38, 26, 3, 15)


func test_ground_grid_lod_selection_hysteresis_holes_relief_and_1level_clamping() -> void:
	# 6% hysteresis around ORTHO_ZOOM_L1 (85.0 m): +/-5% oscillation must not flip LOD.
	assert_eq(GroundGridLod.base_ortho_lod(18.0, -1), 0, "18 m -> base LOD 0")
	assert_eq(GroundGridLod.base_ortho_lod(60.0, -1), 0, "60 m -> base LOD 0")
	assert_eq(GroundGridLod.base_ortho_lod(150.0, -1), 1, "150 m -> base LOD 1")
	assert_eq(GroundGridLod.base_ortho_lod(320.0, -1), 3, "320 m -> base LOD 3")
	assert_eq(GroundGridLod.base_ortho_lod(85.0 * 1.05, 0), 0, "+5% stays at LOD 0")
	assert_eq(GroundGridLod.base_ortho_lod(85.0 * 1.07, 0), 1, "+7% steps up to LOD 1")
	assert_eq(GroundGridLod.base_ortho_lod(85.0 * 0.95, 1), 1, "-5% stays at LOD 1")
	assert_eq(GroundGridLod.base_ortho_lod(85.0 * 0.93, 1), 0, "-7% steps down to LOD 0")

	# Build a synthetic 16 x 16 full-tile map (256 m) with one hole tile, one wet tile, and one
	# high-relief hill tile.
	var tx := 16
	var ty := 16
	var n := tx * ty
	var present := PackedByteArray()
	present.resize(n)
	present.fill(1)
	var ranges := PackedVector2Array()
	ranges.resize(n)
	ranges.fill(Vector2.ZERO)
	var wet := PackedByteArray()
	wet.resize(n)
	var holes := PackedByteArray()
	holes.resize(n)
	var hole_t := 8 * tx + 8
	var wet_t := 2 * tx + 2
	var hill_t := 13 * tx + 13
	holes[hole_t] = 1
	wet[wet_t] = 1
	ranges[hill_t] = Vector2(0.0, 6.0)

	var base_params := {
		"tx": tx,
		"ty": ty,
		"w": tx * GroundGridLod.TILE + 1,
		"h": ty * GroundGridLod.TILE + 1,
		"origin": Vector2(-128.0, -128.0),
		"step": Vector2(0.125, 0.125),
		"present": present,
		"ranges": ranges,
		"wet_tiles": wet,
		"hole_tiles": holes,
		"focus": Vector2.ZERO,
		"is_ortho": true,
	}

	# Tabletop 18 m and tactical 60 m keep center visible tiles 100% LOD 0.
	for sz: float in [18.0, 60.0]:
		var p := base_params.duplicate()
		p["cam_size"] = sz
		var r := GroundGridLod.select_lods(p)
		var lods: PackedByteArray = r["lods"]
		assert_eq(int(lods[7 * tx + 7]), 0, "%.0fm center tile is LOD 0" % sz)
		assert_eq(int(lods[8 * tx + 8]), 0, "%.0fm focus tile is LOD 0" % sz)

	# Overview 320 m coarsens distant flat tiles to LOD 3 while honoring all constraints.
	var ov := base_params.duplicate()
	ov["cam_size"] = 320.0
	var ov_res := GroundGridLod.select_lods(ov)
	var ov_lods: PackedByteArray = ov_res["lods"]
	var ov_masks: PackedByteArray = ov_res["masks"]
	assert_eq(int(ov_lods[hole_t]), 0, "hole tile locked to LOD 0 at 320 m")
	assert_eq(int(ov_masks[hole_t]), 0, "hole tile keeps stitch_mask 0 (exact hole diagonal)")
	for nb: int in [hole_t - tx, hole_t + tx, hole_t - 1, hole_t + 1]:
		assert_eq(int(ov_lods[nb]), 0, "hole tile cardinal neighbor locked to LOD 0")
	assert_lte(int(ov_lods[wet_t]), 2, "wet tile capped at <= LOD 2 at 320 m")
	assert_lte(int(ov_lods[hill_t]), 2, "high-relief tile capped at <= LOD 2 at 320 m")
	assert_eq(int(ov_lods[0]), 3, "far flat dry corner reaches LOD 3 at 320 m")

	# Verify |lod(A) - lod(B)| <= 1 and exact stitch mask consistency on every cardinal pair.
	for t in n:
		var cx := t % tx
		var cz := t / tx
		var cur := int(ov_lods[t])
		var m := int(ov_masks[t])
		if cz > 0:
			assert_lte(absi(cur - int(ov_lods[t - tx])), 1, "N neighbor delta <= 1")
			assert_eq((m & GroundGridLod.STITCH_N) != 0, int(ov_lods[t - tx]) > cur, "N stitch bit")
		if cx + 1 < tx:
			assert_lte(absi(cur - int(ov_lods[t + 1])), 1, "E neighbor delta <= 1")
			assert_eq((m & GroundGridLod.STITCH_E) != 0, int(ov_lods[t + 1]) > cur, "E stitch bit")
		if cz + 1 < ty:
			assert_lte(absi(cur - int(ov_lods[t + tx])), 1, "S neighbor delta <= 1")
			assert_eq((m & GroundGridLod.STITCH_S) != 0, int(ov_lods[t + tx]) > cur, "S stitch bit")
		if cx > 0:
			assert_lte(absi(cur - int(ov_lods[t - 1])), 1, "W neighbor delta <= 1")
			assert_eq((m & GroundGridLod.STITCH_W) != 0, int(ov_lods[t - 1]) > cur, "W stitch bit")

	# Perspective (EyeView) mode selects finer near focus and coarser far away.
	var pv := base_params.duplicate()
	pv["is_ortho"] = false
	pv["cam_size"] = 0.0
	pv["focus"] = Vector2(-120.0, -120.0)
	var pv_lods: PackedByteArray = GroundGridLod.select_lods(pv)["lods"]
	assert_eq(int(pv_lods[0]), 0, "EyeView tile under camera is LOD 0")
	assert_gte(int(pv_lods[n - 1]), 2, "EyeView far corner coarsens to LOD >= 2")


func test_ground_grid_shared_meshes_zero_cpu_mirrors_copy_shade_and_back_caster_parity() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(Vector2i(64, 64), "grass", "perf4", 9)
	doc.set_hole(doc.samples_x() / 2, doc.samples_z() / 2, true)
	var derive := TerraCore.make_derive(doc)
	derive.set_prim(1, TerraCore.PLANE, PackedFloat32Array([0.0]))
	derive.set_prim(2, TerraCore.HILL, PackedFloat32Array([-20.0, -20.0, 4.0, 12.0, 1.5]))
	TerraCore.set_painted(derive, doc)
	derive.derive_full()

	var terrain := AuthoredTerrain.new()
	add_child_autofree(terrain)
	terrain.document = doc
	terrain._material = ShaderMaterial.new()
	var grid := GroundGrid.attach(terrain, derive)

	assert_eq(grid.mirror_memory_bytes(), 0, "default GroundGrid holds 0 B of CPU Image mirrors")
	assert_lte(grid.shared_mesh_count(), 4, "all tiles share <= 4 unit meshes (not 1 per tile)")
	assert_gt(grid.tiles().size(), 9, "test map has multiple tiles")
	# Full interior tiles share the exact same ArrayMesh reference.
	assert_eq(grid.tiles()[0].mesh, grid.tiles()[1].mesh, "full tiles share one ArrayMesh")
	assert_ne(grid.tiles()[0].custom_aabb, AABB(), "tile sets per-instance custom_aabb")

	# copy_shade_bytes() matches derive.painted_bytes("SHD") bit-for-bit with zero _shade_images.
	var want_shd := derive.painted_bytes("SHD", Rect2i())
	assert_eq(
		grid.copy_shade_bytes(doc.samples_x(), doc.samples_z()),
		want_shd,
		"copy_shade_bytes matches TerraDerive SHD bit-for-bit without CPU mirror"
	)

	# BackCaster twins mirror mesh, custom_aabb, and grid_tile instance uniform.
	grid.set_back_caster(true)
	var checked_twins := 0
	for t: int in grid.tiles():
		var tile: MeshInstance3D = grid.tiles()[t]
		var twin := tile.get_node_or_null(TerrainBackCaster.NAME) as MeshInstance3D
		if twin != null and twin.visible:
			checked_twins += 1
			assert_eq(twin.mesh, tile.mesh, "twin shares tile mesh")
			assert_eq(twin.custom_aabb, tile.custom_aabb, "twin shares tile custom_aabb")
			assert_eq(
				twin.get_instance_shader_parameter(GroundGridLod.TILE_UNIFORM),
				tile.get_instance_shader_parameter(GroundGridLod.TILE_UNIFORM),
				"twin shares tile grid_tile instance uniform"
			)
	assert_gt(checked_twins, 0, "hill tiles create visible back-face shadow twins")

	# Overview LOD update swaps non-hole tiles and keeps shadow twins synchronized.
	var swapped := grid.update_lod_for_view(Vector2.ZERO, 320.0, true, true)
	assert_gt(swapped, 0, "overview zoom swaps tiles to coarser shared LOD meshes")
	var tx := grid.tile_counts().x
	var doc_tile := GroundGrid.TILE / 2
	var hole_tile := ((doc.samples_z() / 2) / doc_tile) * tx + ((doc.samples_x() / 2) / doc_tile)
	assert_eq(grid.tile_lod(hole_tile), 0, "hole tile stays locked to LOD 0")
	assert_eq(grid.tile_stitch_mask(hole_tile), 0, "hole tile stitch mask stays 0")
	for t: int in grid.tiles():
		var tile: MeshInstance3D = grid.tiles()[t]
		var twin := tile.get_node_or_null(TerrainBackCaster.NAME) as MeshInstance3D
		if twin != null and twin.visible:
			assert_eq(twin.mesh, tile.mesh, "twin mesh updates alongside tile LOD swap")

	# wet_changed(rect) signal remains intact on dirty upload_wet().
	var wet_events: Array[Rect2i] = []
	grid.wet_changed.connect(func(r: Rect2i) -> void: wet_events.append(r))
	grid.prime_wet(derive)
	assert_eq(wet_events.size(), 0, "prime_wet(empty rect) stays silent")
	var dirty_r := Rect2i(10, 10, 8, 8)
	assert_gt(grid.upload_wet(dirty_r, derive), 0, "dirty upload_wet uploads touched tiles")
	assert_eq(wet_events, [dirty_r] as Array[Rect2i], "upload_wet emits wet_changed(rect)")


func test_ground_grid_512m_shared_build_speed_and_triangle_reduction() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(Vector2i(336, 336), "grass", "perf4_512", 42)
	var derive := TerraCore.make_derive_grid(Vector2i(4097, 4097), Vector2(512.0, 512.0))
	TerraCore.set_painted(derive, doc)
	derive.set_prim(1, TerraCore.PLANE, PackedFloat32Array([0.0]))
	derive.set_prim(2, TerraCore.HILL, PackedFloat32Array([40.0, -30.0, 8.0, 28.0, 1.5]))
	derive.derive_full()

	var t0 := Time.get_ticks_usec()
	var grid := GroundGrid.create(derive, ShaderMaterial.new())
	var build_ms := (Time.get_ticks_usec() - t0) / 1000.0
	add_child_autofree(grid)

	assert_eq(grid.tiles().size(), 1024, "512 m map builds 32x32 = 1,024 tiles")
	assert_eq(
		grid.shared_mesh_count(),
		1,
		"all 1,024 full 512 m tiles share ONE ArrayMesh at initial build"
	)
	assert_eq(grid.mirror_memory_bytes(), 0, "512 m GroundGrid keeps 0 B of CPU Image mirrors")
	var tris_lod0 := _total_ground_tris(grid)
	assert_eq(tris_lod0, 1024 * 8192, "initial LOD 0 ground triangle baseline is 8.39M")

	grid.update_lod_for_view(Vector2.ZERO, 320.0, true, true)
	var tris_320 := _total_ground_tris(grid)
	var ratio := float(tris_lod0) / maxf(float(tris_320), 1.0)
	(
		gut
		. p(
			(
				"PERF-4 512 m GroundGrid: build=%.1f ms (budget %s), meshes=%d, tris 8.39M -> %.2fM (%.1fx)"
				% [
					build_ms,
					TimingBudget.describe(350.0),
					grid.shared_mesh_count(),
					tris_320 / 1e6,
					ratio,
				]
			)
		)
	)
	assert_lt(
		build_ms,
		TimingBudget.limit(350.0),
		"512 m GroundGrid build stays well under budget (< 350 ms scaled)"
	)
	assert_gt(ratio, 10.0, "overview 320 m reduces 512 m ground triangles by > 10x")


func _total_ground_tris(grid: GroundGrid) -> int:
	var total := 0
	for tile: MeshInstance3D in grid.tiles().values():
		if tile != null and tile.mesh != null and tile.mesh.get_surface_count() > 0:
			var arr := tile.mesh.surface_get_arrays(0)
			if arr.size() > Mesh.ARRAY_INDEX and arr[Mesh.ARRAY_INDEX] is PackedInt32Array:
				total += (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	return total


func test_sparse_water_grid_dry_wet_erase_reclaim_growth_and_shared_mesh() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	WaterGrid.reset_shared()
	var doc := MapDocument.new()
	doc.size_cells = Vector2i(120, 120)
	var gd := TerraCore.grid_for(doc)
	var derive := TerraCore.make_derive_grid(gd["size"], gd["extent"])
	derive.set_prim(1, TerraCore.PLANE, PackedFloat32Array([2.0, 0.0, -0.02]))
	derive.derive_full()
	var total_tiles := derive.tiles_x() * derive.tiles_y()
	assert_gt(total_tiles, 40, "test grid has > 40 tiles")

	# 1. Dry map: prime() and attach() allocate 0 wet layers, 0 CPU depth bytes, and 0 tile nodes.
	WaterGrid.prime(derive)
	assert_eq(
		WaterGrid.allocated_pool_layers(),
		WaterGrid.INITIAL_POOL_LAYERS,
		"dry map allocates compact initial pool (16 layers), never dense tx*ty"
	)
	assert_eq(WaterGrid.active_wet_layers(), 0, "dry map has 0 active wet layers")
	assert_eq(WaterGrid.mirror_memory_bytes(), 0, "dry map holds 0 B of CPU water images")

	var host := Node3D.new()
	add_child_autofree(host)
	var grid := WaterGrid.attach(host, derive)
	assert_eq(grid.allocated_tile_nodes(), 0, "dry WaterGrid allocates 0 MeshInstance3D nodes")
	assert_eq(grid.shown(), 0, "dry WaterGrid shows 0 tiles")
	assert_eq(grid.depth_at(Vector2.ZERO), 0.0, "dry depth_at returns 0")

	# 2. Carve a river across the map: allocates ONLY wet tiles & shares 1 unit mesh across full tiles.
	derive.set_held(true)
	var line := PackedVector2Array()
	for k in 60:
		line.append(Vector2(-35.0 + k * 1.2, -35.0 + k * 1.2))
	var river := TerraWaterTools.drawn_river_data(line, PackedFloat32Array([2.0]), 0.6)
	derive.set_prim(2, TerraCore.RIVER_DRAWN, river)
	var res: Dictionary = derive.derive()
	var wl_rect: Rect2i = res.get("wl_rect", Rect2i())
	assert_true(wl_rect.has_area(), "river dirties wl_rect")
	assert_gt(grid.upload(wl_rect, derive), 0, "upload syncs wet river tiles")

	var expected_wet := 0
	for t in total_tiles:
		if derive.tile_has_water(t):
			expected_wet += 1
			assert_gt(WaterGrid.slot_of_tile(t), 0, "wet tile %d gets sparse slot" % t)
			assert_not_null(grid.layer(t), "wet tile %d holds layer image" % t)
			assert_eq(
				grid.layer(t).get_data(),
				derive.tile_bytes(t, WaterGrid.KIND_WATER),
				"wet tile %d matches derive kind 7 bit-for-bit" % t
			)
		else:
			assert_eq(WaterGrid.slot_of_tile(t), 0, "dry tile %d has slot 0" % t)
			assert_null(grid.layer(t), "dry tile %d holds no CPU image" % t)
	assert_gt(expected_wet, 0, "river wets tiles")
	assert_lt(expected_wet, total_tiles / 2, "river leaves most tiles dry")
	assert_eq(grid.allocated_tile_nodes(), expected_wet, "only wet tiles allocate MeshInstance3D")
	assert_eq(grid.shown(), expected_wet, "shown() equals wet tile count")
	assert_eq(WaterGrid.active_wet_layers(), expected_wet, "pool holds only wet tiles")
	assert_lte(grid.shared_mesh_count(), 2, "wet tiles share unit ArrayMesh per tile shape")
	assert_gt(grid.depth_at(Vector2(0.0, 0.0)), 0.0, "depth_at reads non-zero depth inside river")
	assert_eq(grid.depth_at(Vector2(60.0, -60.0)), 0.0, "depth_at reads 0 on dry tile")

	# 3. Pool growth past INITIAL_POOL_LAYERS: add a second river wetting > 15 tiles total.
	var line2 := PackedVector2Array()
	for k in 80:
		line2.append(Vector2(-75.0 + k * 1.9, 55.0 - k * 1.3))
	derive.set_prim(
		3,
		TerraCore.RIVER_DRAWN,
		TerraWaterTools.drawn_river_data(line2, PackedFloat32Array([2.5]), 0.6)
	)
	var res2: Dictionary = derive.derive()
	grid.upload(res2.get("wl_rect", Rect2i()), derive)
	var wet_after := 0
	for t in total_tiles:
		if derive.tile_has_water(t):
			wet_after += 1
			assert_eq(
				grid.layer(t).get_data(),
				derive.tile_bytes(t, WaterGrid.KIND_WATER),
				"after pool growth tile %d matches bit-for-bit" % t
			)
	assert_gt(wet_after, WaterGrid.INITIAL_POOL_LAYERS - 1, "triggered sparse pool growth")
	assert_gt(WaterGrid.allocated_pool_layers(), WaterGrid.INITIAL_POOL_LAYERS, "pool grew")
	assert_lt(WaterGrid.allocated_pool_layers(), total_tiles, "grown pool still < dense tx*ty")
	assert_eq(grid.allocated_tile_nodes(), wet_after, "node count tracks grown wet set")

	# 4. Erase / remove all water: every dried tile reclaims BOTH MeshInstance3D and GPU slot!
	derive.remove_prim(2)
	derive.remove_prim(3)
	var res3: Dictionary = derive.derive()
	grid.upload(res3.get("wl_rect", Rect2i()), derive)
	assert_eq(grid.allocated_tile_nodes(), 0, "dried tiles free all MeshInstance3D nodes")
	assert_eq(grid.shown(), 0, "dried map draws 0 water tiles")
	assert_eq(WaterGrid.active_wet_layers(), 0, "dried tiles reclaim all GPU pool slots")
	assert_eq(WaterGrid.mirror_memory_bytes(), 0, "dried tiles drop all CPU water images")

	# 5. Clean teardown.
	grid.free()
	WaterGrid.reset_shared()
	assert_eq(WaterGrid.allocated_pool_layers(), 0, "reset_shared clears pool capacity")
	assert_eq(WaterGrid.active_wet_layers(), 0, "reset_shared clears wet slots")


## Collects the sorted unique global derive coordinates referenced by indexed triangles along one
## border of `tile` (`axis == 0`: constant gx == `border_val`, returns gz; `axis == 1`: constant
## gz == `border_val`, returns gx).
func _shared_edge_samples(tile: MeshInstance3D, axis: int, border_val: int) -> Array[int]:
	var arr := tile.mesh.surface_get_arrays(0)
	var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var gt: Vector4 = tile.get_instance_shader_parameter(GroundGridLod.TILE_UNIFORM)
	var ox := int(round(gt.x))
	var oz := int(round(gt.y))
	var seen := {}
	for idx in indices:
		var uv := uvs[idx]
		var gx := ox + int(round(uv.x))
		var gz := oz + int(round(uv.y))
		if axis == 0 and gx == border_val:
			seen[gz] = true
		elif axis == 1 and gz == border_val:
			seen[gx] = true
	var out: Array[int] = []
	for v: int in seen:
		out.append(v)
	out.sort()
	return out


func test_non_multiple_of_64_map_has_exact_shared_edge_vertex_parity_everywhere() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	# 64 x 64 cells -> 391 x 391 doc -> 781 x 781 derive -> 7 x 7 tiles with partial E/S borders.
	var doc := MapDocument.create_flat(Vector2i(64, 64), "grass", "perf4_partial", 17)
	var derive := TerraCore.make_derive(doc)
	derive.set_prim(1, TerraCore.PLANE, PackedFloat32Array([0.0]))
	derive.set_prim(2, TerraCore.HILL, PackedFloat32Array([-15.0, -15.0, 5.0, 14.0, 1.5]))
	TerraCore.set_painted(derive, doc)
	derive.derive_full()

	var terrain := AuthoredTerrain.new()
	add_child_autofree(terrain)
	terrain.document = doc
	terrain._material = ShaderMaterial.new()
	var grid := GroundGrid.attach(terrain, derive)
	grid.update_lod_for_view(Vector2.ZERO, 320.0, true, true)

	var counts := grid.tile_counts()
	var tx := counts.x
	var ty := counts.y
	var g: Dictionary = derive.grid()
	var gw := int(g.w)
	var gh := int(g.h)
	var partial_checked := 0
	var pairs_checked := 0
	for t: int in grid.tiles():
		var cx := t % tx
		var cz := t / tx
		var dx_s := mini(cx * GroundGrid.TILE + GroundGrid.TILE, gw - 1) - cx * GroundGrid.TILE
		var dz_s := mini(cz * GroundGrid.TILE + GroundGrid.TILE, gh - 1) - cz * GroundGrid.TILE
		if dx_s != GroundGrid.TILE or dz_s != GroundGrid.TILE:
			partial_checked += 1
			assert_eq(grid.tile_lod(t), 0, "partial tile %d stays LOD 0" % t)
			assert_eq(grid.tile_stitch_mask(t), 0, "partial tile %d has stitch_mask 0" % t)
		if cx + 1 < tx and grid.tiles().has(t + 1):
			var border_x := (cx + 1) * GroundGrid.TILE
			var a := _shared_edge_samples(grid.tiles()[t], 0, border_x)
			var b := _shared_edge_samples(grid.tiles()[t + 1], 0, border_x)
			assert_eq(
				a, b, "E/W seam (%d, %d) has bit-identical shared boundary vertices" % [t, t + 1]
			)
			pairs_checked += 1
		if cz + 1 < ty and grid.tiles().has(t + tx):
			var border_z := (cz + 1) * GroundGrid.TILE
			var a := _shared_edge_samples(grid.tiles()[t], 1, border_z)
			var b := _shared_edge_samples(grid.tiles()[t + tx], 1, border_z)
			assert_eq(
				a, b, "N/S seam (%d, %d) has bit-identical shared boundary vertices" % [t, t + tx]
			)
			pairs_checked += 1
	assert_gt(partial_checked, 0, "64x64 map exercises partial border tiles")
	assert_gt(pairs_checked, 30, "verified every adjacent tile pair across 64x64 map")


func test_perspective_eye_view_keeps_player_feet_lod0_at_level_and_upward_gaze() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(Vector2i(120, 120), "grass", "perf4_eye", 23)
	var derive := TerraCore.make_derive(doc)
	derive.set_prim(1, TerraCore.PLANE, PackedFloat32Array([0.0]))
	derive.set_prim(2, TerraCore.HILL, PackedFloat32Array([0.0, 0.0, 6.0, 24.0, 1.5]))
	derive.set_prim(3, TerraCore.HILL, PackedFloat32Array([50.0, 50.0, 10.0, 25.0, 1.5]))
	TerraCore.set_painted(derive, doc)
	derive.derive_full()

	var terrain := AuthoredTerrain.new()
	add_child_autofree(terrain)
	terrain.document = doc
	terrain._material = ShaderMaterial.new()
	var grid := GroundGrid.attach(terrain, derive)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	add_child_autofree(cam)
	var feet_y := derive.height_at(0.0, 0.0)
	cam.position = Vector3(0.0, feet_y + 1.6, 0.0)

	var g: Dictionary = derive.grid()
	var origin: Vector2 = g.origin
	var step: Vector2 = g.step
	var tx := grid.tile_counts().x
	var center_tx := clampi(int(round(-origin.x / step.x)) / GroundGrid.TILE, 0, tx - 1)
	var center_tz := clampi(
		int(round(-origin.y / step.y)) / GroundGrid.TILE, 0, grid.tile_counts().y - 1
	)
	var feet_tile := center_tz * tx + center_tx

	# Level gaze (-0.6 deg): previously ray-intersected y_ref ~160-268 m away, inverting feet LOD.
	cam.rotation_degrees = Vector3(-0.6, 0.0, 0.0)
	grid.update_lod_for_camera(cam, true)
	assert_eq(grid.tile_lod(feet_tile), 0, "EyeView -0.6 deg gaze keeps player-feet tile at LOD 0")
	assert_gte(grid.tile_lod(0), 2, "EyeView -0.6 deg gaze still coarsens distant corner tile")

	# Upward gaze (+3.0 deg): ray misses y_ref entirely; feet must still stay LOD 0.
	cam.rotation_degrees = Vector3(3.0, 45.0, 0.0)
	grid.update_lod_for_camera(cam, true)
	assert_eq(grid.tile_lod(feet_tile), 0, "EyeView +3 deg upward gaze keeps feet tile at LOD 0")
	assert_gte(grid.tile_lod(0), 2, "EyeView +3 deg gaze still coarsens distant corner tile")


func test_flat_tile_hysteresis_does_not_ratchet_on_lateral_pan() -> void:
	# 32 x 32 full tiles (512 m) flat dry map at wide_150m (base = 1, r0 = 172.5 m).
	var tx := 32
	var ty := 32
	var n := tx * ty
	var present := PackedByteArray()
	present.resize(n)
	present.fill(1)
	var ranges := PackedVector2Array()
	ranges.resize(n)
	ranges.fill(Vector2.ZERO)
	var zeros := PackedByteArray()
	zeros.resize(n)

	# Tile (26, 16) spans x=[160, 176], z=[0, 16]. At focus=(-8, 8), dist = 168 m = 0.974 * r0
	# (inside ring 0's 6% hysteresis deadband!). Without subtracting flat_boost from prev_ring,
	# a second tick ratchets this flat tile from LOD 2 -> LOD 3.
	var probe_tile := 16 * tx + 26
	var params := {
		"tx": tx,
		"ty": ty,
		"w": tx * GroundGridLod.TILE + 1,
		"h": ty * GroundGridLod.TILE + 1,
		"origin": Vector2(-256.0, -256.0),
		"step": Vector2(0.125, 0.125),
		"present": present,
		"ranges": ranges,
		"wet_tiles": zeros,
		"hole_tiles": zeros,
		"focus": Vector2(-8.0, 8.0),
		"cam_size": 150.0,
		"is_ortho": true,
	}
	var res := GroundGridLod.select_lods(params)
	var lod0 := int((res["lods"] as PackedByteArray)[probe_tile])
	assert_eq(
		lod0, 2, "initial flat dry tile inside ring 0 at 150 m gets base(1)+ring(0)+flat(1)=2"
	)
	for step_i in 5:
		var p := params.duplicate()
		p["prev_lods"] = res["lods"]
		p["prev_base"] = res["base"]
		p["focus"] = Vector2(-8.0 + float(step_i % 2) * 0.5, 8.0 + float(step_i) * 0.25)
		res = GroundGridLod.select_lods(p)
		assert_eq(
			int((res["lods"] as PackedByteArray)[probe_tile]),
			2,
			"lateral pan step %d must not ratchet flat tile from LOD 2 to LOD 3" % step_i
		)


class _PlayGameMapStub:
	extends Node3D
	var authoring_mode := false

	func setup_authoring() -> void:
		pass


func test_play_mode_water_warm_releases_authoring_static_water_and_wet_vram() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	WaterGrid.reset_shared()
	GroundGrid.reset_plant_wet()
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "perf4_play_rel", 31)
	var derive := TerraCore.make_derive(doc)
	derive.set_prim(1, TerraCore.PLANE, PackedFloat32Array([0.0]))
	TerraCore.set_painted(derive, doc)
	derive.derive_full()

	var mat := ShaderMaterial.new()
	mat.shader = load(WaterGlbUtils.WATER_SHADER_PATH) as Shader
	WaterGrid.prime(derive, mat)
	var grid := GroundGrid.create(derive, ShaderMaterial.new())
	add_child_autofree(grid)
	grid.prime_wet(derive)

	assert_gt(
		WaterGrid.allocated_pool_layers(), 0, "Authoring prime allocated sparse WaterGrid pool"
	)
	assert_not_null(
		mat.get_shader_parameter(WaterGrid.LAYERS_UNIFORM), "wg_layers bound in Authoring"
	)
	assert_not_null(GroundGrid._plant_wet, "GroundGrid._plant_wet bound in Authoring")

	var play_gm := _PlayGameMapStub.new()
	add_child_autofree(play_gm)
	var map_root := Node3D.new()
	play_gm.add_child(map_root)
	PainterWaterWarm.warm(map_root, mat)

	assert_null(mat.get_shader_parameter(WaterGrid.LAYERS_UNIFORM), "Play warm clears wg_layers")
	assert_eq(
		WaterGrid.allocated_pool_layers(), 0, "Play warm frees Authoring WaterGrid static pool"
	)
	assert_null(GroundGrid._plant_wet, "Play warm clears GroundGrid._plant_wet global reference")
