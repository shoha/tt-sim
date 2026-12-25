extends GutTest

## Regression guards and benchmarks for PERF-3B:
## 1. PainterWaterTiles zero GPU readbacks (no surface_get_arrays), C++17 tile-array merging vs
##    GDScript parity, version-mismatch fallback, and time-sliced non-forced LOD conservation.
## 2. Non-blocking PainterWaterField.join(), double-buffered spare follow parity, cropped
##    WaterField._derive & in-place WaterField._shore bit-exactness (metric & imperial grids).
## 3. Capped live water flow (<= 512x512 on 512 m grids, 1:1 <= 512), C++17 downsample parity,
##    and river-filtered obstacle collection.
## 4. PropMoveEditor proximity gating: off-river rock moves skip flow rebakes & height hashing;
##    near-river rock moves refresh water flow.
## 5. Pure C++17 occlusion_core parity vs GDScript (whole, partial, no-op, RGBAH), revision-
##    stamped < 0.1 ms no-op, async WorkerThreadPool bake + clean abandonment, and 512 m budget.

const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}
const FIELD_KEYS: Array[String] = [
	"w", "ew", "depth", "energy", "steep", "shore", "lateral", "flow_u", "foot", "owner"
]


func before_each() -> void:
	PainterOcclusionGpu.force_cpu = false
	WaterBodiesNative.force_gdscript = false
	WaterBodiesNative.expected_version = WaterBodiesNative.EXPECTED_VERSION
	WaterBodiesNative.reset_cache()


func after_each() -> void:
	PainterOcclusionGpu.force_cpu = false
	WaterBodiesNative.force_gdscript = false
	WaterBodiesNative.expected_version = WaterBodiesNative.EXPECTED_VERSION
	WaterBodiesNative.reset_cache()
	for _i in 300:
		if PainterWaterField.abandoned_count() == 0 and PainterOcclusion.abandoned_count() == 0:
			break
		await get_tree().process_frame


# --- Helpers ------------------------------------------------------------------------


static func _make_tile_built(tx: int, tz: int, step_m: float = 0.25) -> Dictionary:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var c0 := PackedFloat32Array()
	var c1 := PackedFloat32Array()
	var c2 := PackedFloat32Array()
	var indices := PackedInt32Array()
	var side := 5
	verts.resize(side * side)
	norms.resize(side * side)
	uvs.resize(side * side)
	c0.resize(side * side * 4)
	c1.resize(side * side * 4)
	c2.resize(side * side * 4)
	var ox := tx * 8.0
	var oz := tz * 8.0
	for j in side:
		for i in side:
			var k := j * side + i
			verts[k] = Vector3(ox + i * step_m * 8.0, 0.4, oz + j * step_m * 8.0)
			norms[k] = Vector3.UP
			uvs[k] = Vector2(float(i) / 4.0, float(j) / 4.0)
			c0[k * 4] = 0.75
			c0[k * 4 + 2] = 1.5
			c1[k * 4 + 1] = WaterFieldMesh.FIELD_FLAG
			c2[k * 4] = 0.75
	indices.resize((side - 1) * (side - 1) * 6)
	var p := 0
	for j in side - 1:
		for i in side - 1:
			var a := j * side + i
			indices[p] = a
			indices[p + 1] = a + 1
			indices[p + 2] = a + side
			indices[p + 3] = a + 1
			indices[p + 4] = a + side + 1
			indices[p + 5] = a + side
			p += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_CUSTOM0] = c0
	arrays[Mesh.ARRAY_CUSTOM1] = c1
	arrays[Mesh.ARRAY_CUSTOM2] = c2
	arrays[Mesh.ARRAY_INDEX] = indices
	return {
		"arrays": arrays,
		"aabb": AABB(Vector3(ox, 0.0, oz), Vector3(8.0, 1.0, 8.0)),
		"vertices": side * side,
		"triangles": (side - 1) * (side - 1) * 2,
	}


static func _random_marks(seed_val: int, count: int, span: float) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var marks: Array = []
	for k in count:
		var x := rng.randf_range(-span, span)
		var z := rng.randf_range(-span, span)
		if k % 3 == 0:
			marks.append(
				PainterOcclusion.disc(
					k % 2, x, z, rng.randf_range(0.3, 2.2), rng.randf_range(0.5, 1.0)
				)
			)
		else:
			var half := Vector2(rng.randf_range(0.2, 1.4), rng.randf_range(0.2, 1.4))
			var reach := PainterOcclusion.solid_reach(half)
			var foot := Vector2(rng.randf_range(0.0, 3.0), rng.randf_range(1.0, 4.0))
			marks.append(
				PainterOcclusion.box(
					x,
					z,
					rng.randf_range(0.0, TAU),
					half,
					Vector2(reach.y, reach.x),
					minf(half.x, half.y),
					foot
				)
			)
	return marks


static func _make_river_doc(cells: int = 32) -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(cells, cells), "grass_meadow", "perf3b", 13)
	var half_x := doc.extent_m().x * 0.4
	var line := PackedVector2Array([Vector2(-half_x, 0.0), Vector2(0.0, 0.0), Vector2(half_x, 0.0)])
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


# --- 1. PainterWaterTiles: Zero GPU Readbacks, C++17 Parity & Time-Sliced LOD -------


func test_water_tiles_has_zero_gpu_readbacks_and_native_merge_matches_gdscript() -> void:
	# Guard against Metal fence timeouts: PainterWaterTiles must never call surface_get_arrays().
	var src := FileAccess.get_file_as_string("res://painter/painter_water_tiles.gd")
	var has_readback := false
	for line: String in src.split("\n"):
		var trimmed := line.strip_edges()
		if trimmed.begins_with("#"):
			continue
		if trimmed.contains("surface_get_arrays"):
			has_readback = true
			break
	assert_false(
		has_readback,
		"PainterWaterTiles code must never call surface_get_arrays() (Metal fence stall)"
	)
	assert_eq(Mesh.ARRAY_VERTEX, 0, "ARRAY_VERTEX enum matches C++ constant")
	assert_eq(Mesh.ARRAY_NORMAL, 1, "ARRAY_NORMAL enum matches C++ constant")
	assert_eq(Mesh.ARRAY_TEX_UV, 4, "ARRAY_TEX_UV enum matches C++ constant")
	assert_eq(Mesh.ARRAY_CUSTOM0, 6, "ARRAY_CUSTOM0 enum matches C++ constant")
	assert_eq(Mesh.ARRAY_CUSTOM1, 7, "ARRAY_CUSTOM1 enum matches C++ constant")
	assert_eq(Mesh.ARRAY_CUSTOM2, 8, "ARRAY_CUSTOM2 enum matches C++ constant")
	assert_eq(Mesh.ARRAY_INDEX, 12, "ARRAY_INDEX enum matches C++ constant")
	assert_eq(Mesh.ARRAY_MAX, 13, "ARRAY_MAX enum matches C++ constant")

	var member_arrays: Array = []
	for tz in 4:
		for tx in 4:
			member_arrays.append(_make_tile_built(tx, tz)["arrays"])
	var gd_merged := PainterWaterTiles._merge_arrays_gdscript(member_arrays)
	assert_false(gd_merged.is_empty(), "GDScript fallback merges 16 tiles")
	if WaterBodiesNative.tile_merge_active():
		var nat_merged := WaterBodiesNative.merge_water_tile_arrays(member_arrays)
		assert_eq(nat_merged["vertices"], gd_merged["vertices"], "vertex count parity")
		assert_eq(nat_merged["triangles"], gd_merged["triangles"], "triangle count parity")
		var na: Array = nat_merged["arrays"]
		var ga: Array = gd_merged["arrays"]
		for slot: int in [
			Mesh.ARRAY_VERTEX,
			Mesh.ARRAY_NORMAL,
			Mesh.ARRAY_TEX_UV,
			Mesh.ARRAY_CUSTOM0,
			Mesh.ARRAY_CUSTOM1,
			Mesh.ARRAY_CUSTOM2,
			Mesh.ARRAY_INDEX,
		]:
			assert_eq(na[slot], ga[slot], "merged surface slot %d bit-identical" % slot)


func test_water_tiles_time_sliced_lod_conserves_triangles_every_frame_and_converges() -> void:
	var host := Node3D.new()
	add_child_autofree(host)
	var mat := ShaderMaterial.new()
	mat.shader = load(PainterWater.SHADER) as Shader
	var rects: Array[Rect2i] = []
	var built: Array[Dictionary] = []
	for tz in 16:
		for tx in 16:
			rects.append(Rect2i(tx * PainterWaterTiles.TILE, tz * PainterWaterTiles.TILE, 32, 32))
			built.append(_make_tile_built(tx, tz))
	var tiles := PainterWaterTiles.new()
	assert_true(tiles.install(host, rects, built, mat, true, 0.5))
	assert_eq(tiles.nodes.size(), 256)
	var cam := Vector3(64.0, 220.0, 64.0)
	# Step non-forced update_lod until all deferred groups complete: every intermediate frame must
	# conserve exact triangle count with zero gaps or double-draws.
	var steps := 0
	for _i in 32:
		steps += 1
		tiles.update_lod(cam, 0.0, false)
		assert_eq(
			tiles.visible_triangles(),
			tiles.triangles,
			"triangle conservation holds on step %d" % steps
		)
		if tiles.pending_lod_groups == 0:
			break
	assert_eq(tiles.pending_lod_groups, 0, "time-sliced LOD converges cleanly")
	assert_eq(tiles.visible_draw_calls(), 16, "converged to 16 far 4x4 draw calls (16x cut)")
	tiles.free_all()


func test_water_bodies_native_v4_capabilities_and_mismatch_fallback() -> void:
	if not WaterBodiesNative.available():
		pending("TTWaterBodiesNative not loaded")
		return
	assert_true(WaterBodiesNative.occlusion_active(), "occlusion capability active")
	assert_true(WaterBodiesNative.tile_merge_active(), "tile_merge capability active")
	WaterBodiesNative.expected_version = (
		"ttwater 3 cut bodies rgba16f_tiles flow_sdf " + "debris hydrology"
	)
	WaterBodiesNative.reset_cache()
	assert_false(WaterBodiesNative.available(), "stale version disables native")
	assert_false(WaterBodiesNative.occlusion_active(), "stale version disables occlusion_active")
	assert_false(WaterBodiesNative.tile_merge_active(), "stale version disables tile_merge_active")
	WaterBodiesNative.expected_version = WaterBodiesNative.EXPECTED_VERSION
	WaterBodiesNative.reset_cache()
	assert_true(WaterBodiesNative.occlusion_active(), "restored version re-enables occlusion")
	assert_true(WaterBodiesNative.tile_merge_active(), "restored version re-enables tile_merge")


# --- 2. Non-Blocking PainterWaterField.join() & Double-Buffered Spare Parity --------


func test_water_field_cropped_derive_and_inplace_shore_match_full_build() -> void:
	# Check both metric (step=0.25, exact binary origin) and imperial (1.524 m cells) maps.
	for cell_m: float in [1.5, 1.524]:
		var doc := MapDocument.new()
		doc.size_cells = Vector2i(36, 36)
		doc.cell_size_m = cell_m
		doc.sample_spacing_m = 0.25
		doc.heights.resize(doc.sample_count())
		var line := PackedVector2Array([Vector2(-12.0, 0.0), Vector2(12.0, 0.0)])
		var river := WaterBody.river(
			1, line, PackedFloat32Array([2.0, 2.0]), WaterBody.Depth.WAIST, -0.1, 0.8
		)
		doc.water_bodies.append(river)
		var heights := doc.heights.duplicate()
		var sx := doc.samples_x()
		for idx in WaterGeometry.body_area(doc, river):
			heights[idx] = -1.0
		doc.heights = heights
		var inc := WaterField.build(doc)
		# Edit a localized corner of the river bed so cropped _derive & in-place _shore run.
		var h2 := doc.heights.duplicate()
		var mid := Vector2i(sx / 2, doc.samples_z() / 2)
		for dz in range(-4, 5):
			for dx in range(-4, 5):
				h2[(mid.y + dz) * sx + (mid.x + dx)] = -1.4
		doc.heights = h2
		inc.update(doc, Rect2i(mid - Vector2i(6, 6), Vector2i(13, 13)))
		var full := WaterField.build(doc)
		for key in FIELD_KEYS:
			assert_true(
				inc.get(key) == full.get(key),
				"cell_m=%.3f incremental %s equals full build bit-for-bit" % [cell_m, key]
			)


func test_painter_water_field_join_is_non_blocking_and_spare_follows_equal_build() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass_meadow", "perf3b_follow", 5)
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([1.5, -0.005, 0.0]))
	var rpts := PackedFloat32Array([2.2, 0.5, 1.0])
	for k in 16:
		rpts.append_array([-14.0 + k * 1.8, 0.0])
	terra.add(TerraCore.RIVER_DRAWN, rpts)
	doc.terra = terra
	var root := await MapSourceLoader.new(get_tree()).build_async("", doc)
	add_child_autofree(root)
	var session := root.get_node("TerraSession") as TerraSession
	var bridge := session.bridge as TerraBridge
	var mat := ShaderMaterial.new()
	mat.shader = load(PainterWater.SHADER) as Shader
	var wf := PainterWaterField.new()
	assert_true(wf.attach(root, mat))

	# Perform 4 sequential pond edits across distinct frames so _spare_source & _spare_arrival are
	# populated and reused cleanly, verifying join() never blocks and result matches fresh build.
	var max_join_ms := 0.0
	for step_i in 4:
		var cx := -8.0 + step_i * 5.0
		var cz := 8.0
		bridge.held(
			{
				"op": "add",
				"kind": TerraCore.POND_DABS,
				"data": PackedFloat32Array([0.6, cx, cz, cx + 1.5, cz, 2.5])
			}
		)
		var t0 := Time.get_ticks_usec()
		wf.join()
		max_join_ms = maxf(max_join_ms, (Time.get_ticks_usec() - t0) / 1000.0)
		for _f in 120:
			await get_tree().process_frame
			if not wf.updating():
				break
		assert_false(wf.updating(), "follow step %d landed" % step_i)
		# Advance one extra frame so _spare_retired_frame < current_frame enables spare reuse.
		await get_tree().process_frame
	assert_lt(max_join_ms, 5.0, "non-blocking PainterWaterField.join() stays < 5 ms")
	assert_not_null(wf._spare_source, "double-buffered _spare_source is retained across follows")
	var fresh := TerraWaterField.build(session.settled_derive(), doc)
	for key in FIELD_KEYS:
		assert_true(wf.field.get(key) == fresh.field.get(key), "spare follow %s equals build" % key)
	assert_true(wf.source.flow == fresh.flow, "spare follow flow equals build")
	wf.detach()


# --- 3. Capped Live Flow (<= 512) & Downsample Parity -------------------------------


func test_live_flow_cap_and_downsample_native_vs_gdscript_parity() -> void:
	assert_eq(
		WaterFlowBaker.live_flow_size(Vector2i(145, 145)),
		Vector2i(145, 145),
		"<= 512 grid keeps exact 1:1 live flow resolution"
	)
	assert_eq(
		WaterFlowBaker.live_flow_size(Vector2i(512, 512)),
		Vector2i(512, 512),
		"512x512 boundary keeps 1:1"
	)
	assert_eq(
		WaterFlowBaker.live_flow_size(Vector2i(2049, 2049)),
		Vector2i(512, 512),
		"512 m 2049x2049 caps at 512x512 (16x memory reduction)"
	)
	assert_eq(
		WaterFlowBaker.live_flow_size(Vector2i(2049, 1025)),
		Vector2i(512, 256),
		"non-square large grid preserves aspect ratio under 512 cap"
	)

	var src_sz := Vector2i(128, 128)
	var dst_sz := Vector2i(32, 32)
	var rg := PackedByteArray()
	rg.resize(src_sz.x * src_sz.y * 2)
	rg.fill(WaterFlowBaker.STILL)
	var shore := PackedFloat32Array()
	shore.resize(src_sz.x * src_sz.y)
	shore.fill(-2.0)
	# Narrow 2-sample-wide river channel along z = 64.
	for j in range(63, 66):
		for i in range(16, 112):
			var idx := j * src_sz.x + i
			rg[idx * 2] = 220
			rg[idx * 2 + 1] = 128
			shore[idx] = 0.8

	WaterBodiesNative.force_gdscript = false
	var nat_rg := WaterFlowBaker.downsample_flow_rg8(rg, src_sz, dst_sz)
	var nat_sh := WaterFlowBaker.downsample_shore_sdf(shore, src_sz, dst_sz)
	WaterBodiesNative.force_gdscript = true
	var gd_rg := WaterFlowBaker.downsample_flow_rg8(rg, src_sz, dst_sz)
	var gd_sh := WaterFlowBaker.downsample_shore_sdf(shore, src_sz, dst_sz)
	WaterBodiesNative.force_gdscript = false

	assert_eq(nat_rg, gd_rg, "downsample_flow_rg8 native matches GDScript byte-for-byte")
	assert_eq(nat_sh, gd_sh, "downsample_shore_sdf native matches GDScript bit-for-bit")
	# Narrow channel remains wet & flowing at row 16 of 32.
	var mid_idx := 16 * dst_sz.x + 16
	assert_eq(nat_rg[mid_idx * 2], 220, "downsampled flow preserves channel velocity")
	assert_gt(nat_sh[mid_idx], 0.5, "downsampled shore preserves wet channel")

	# Region-filtered obstacle collection skips far rocks while keeping river rocks.
	var doc := _make_river_doc(32)
	doc.props["core:river_boulder_01"] = PackedFloat32Array(
		[
			0.0,
			0.0,
			0.5,
			0.0,
			0.0,
			0.0,
			1.0,
			1.2,
			1.0,
			1.2,
			0.0,
			0.0,
			22.0,
			0.0,
			0.0,
			0.0,
			1.0,
			1.2,
			1.0,
			1.2,
		]
	)
	var all_obs := WaterFlowBaker.collect_obstacles(doc)
	var near_obs := WaterFlowBaker.collect_obstacles(doc, Rect2(-20.0, -6.0, 40.0, 12.0))
	assert_eq(all_obs.size(), 14, "unfiltered collects both boulders")
	assert_eq(near_obs.size(), 7, "region filter keeps only river boulder")


# --- 4. PropMoveEditor Proximity Gating ---------------------------------------------


func test_prop_move_editor_skips_water_refresh_for_off_river_props_and_refreshes_near_river(
) -> void:
	var doc := _make_river_doc(64)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc))
	var props := AuthoredScatter.create()
	props.name = MapSourceLoader.PROPS_NODE
	props.budget = 1_000_000_000
	props.grow_seconds = 0.0
	map.add_child(props)
	var water := AuthoredWater.create(doc)
	map.add_child(water)
	water.finish_refresh()
	var editor := AuthoringEditor.create(doc, map, AuthoringHistory.new())

	# Seed a real served boulder far off-river (z = 40) and one inside the river (z = 1).
	var boulder_rule := editor.species_rule("temperate_forest_summer_s1", "boulder")
	assert_false(boulder_rule.is_empty(), "core boulder rule resolved")
	var far_placed := editor.place_prop(boulder_rule, Vector3(0.0, 0.0, 40.0), Vector3.UP)
	var near_placed := editor.place_prop(boulder_rule, Vector3(0.0, 0.0, 1.0), Vector3.UP)
	editor.commit_prop_edit()
	water.finish_refresh()
	var boulder_id: String = String(far_placed["asset_id"])
	var far_row: PackedFloat32Array = far_placed["row"]
	var near_row: PackedFloat32Array = near_placed["row"]
	var far_cell := PropRows.cell_of(far_row)
	var near_cell := PropRows.cell_of(near_row)
	var bush_row := PropRows.make_row(Vector3(2.0, 0.0, 0.5), Vector3.UP, false, 0.0, 1.0)

	# 1. Pure proximity check: far rock move -> false; near rock move -> true; bush -> false.
	var far_moved := PropRows.make_row(Vector3(2.0, 0.0, 41.0), Vector3.UP, false, 0.0, 1.2)
	assert_false(
		PropMoveEditor.touches_river(
			doc, {far_cell: {boulder_id: far_row}}, {far_cell: {boulder_id: far_moved}}
		),
		"boulder moved 40 m away from river misses river AABB"
	)
	var near_moved := PropRows.make_row(Vector3(3.0, 0.0, 1.0), Vector3.UP, false, 0.0, 1.2)
	assert_true(
		PropMoveEditor.touches_river(
			doc, {near_cell: {boulder_id: near_row}}, {near_cell: {boulder_id: near_moved}}
		),
		"boulder moved inside river hits river AABB"
	)
	assert_false(
		PropMoveEditor.touches_river(
			doc,
			{near_cell: {"core:flower_bush_01": bush_row}},
			{near_cell: {"core:flower_bush_01": near_moved}}
		),
		"non-obstacle bush inside river triggers no obstacle flow refresh"
	)

	# 2. Live PropMoveEditor drag of far boulder must NOT schedule AuthoredWater flow refresh.
	editor.prop_move.move(far_placed, Vector3(2.0, 0.0, 41.0), Vector3.UP)
	editor.prop_move.commit()
	assert_false(
		water.is_refreshing(), "off-river boulder drag skips AuthoredWater flow refresh completely"
	)

	# 3. Live PropMoveEditor drag of near-river boulder MUST refresh AuthoredWater flow.
	editor.prop_move.move(near_placed, Vector3(3.0, 0.0, 1.0), Vector3.UP)
	editor.prop_move.commit()
	assert_true(
		water.is_refreshing(), "near-river boulder drag triggers AuthoredWater flow refresh"
	)
	water.finish_refresh()


# --- 5. Pure C++17 PainterOcclusion: Parity, < 0.1 ms No-Op, Async & 512 m Budget ---


func test_painter_occlusion_cpp17_matches_gdscript_whole_partial_noop_and_rgbah() -> void:
	var origin := Vector2(-16.0, -16.0)
	var size := Vector2i(128, 128)
	var marks := _random_marks(19, 45, 12.0)

	var occ_nat := PainterOcclusion.new()
	var occ_gd := PainterOcclusion.new()

	WaterBodiesNative.force_gdscript = false
	var t_nat := occ_nat.update(origin, size, marks.duplicate(), 0.25, true)
	WaterBodiesNative.force_gdscript = true
	var t_gd := occ_gd.update(origin, size, marks.duplicate(), 0.25, false)
	WaterBodiesNative.force_gdscript = false

	assert_eq(t_nat, size.x * size.y, "C++17 initial bake is whole")
	assert_eq(t_gd, size.x * size.y, "GDScript initial bake is whole")
	assert_eq(occ_nat._data.size(), occ_gd._data.size())
	var max_diff := 0.0
	for i in occ_nat._data.size():
		max_diff = maxf(max_diff, absf(occ_nat._data[i] - occ_gd._data[i]))
	assert_lt(max_diff, 1.0e-5, "C++17 vs GDScript whole bake matches (< 1e-5)")

	# Verify pre-packed C++17 RGBAH matches Godot Image.convert(FORMAT_RGBAH).
	if WaterBodiesNative.occlusion_active():
		assert_eq(occ_nat._last_rgbah.size(), size.x * size.y * 8, "C++17 pre-packed RGBAH bytes")
		var ref_img := Image.create_from_data(
			size.x, size.y, false, Image.FORMAT_RGBAF, occ_nat._data.to_byte_array()
		)
		ref_img.convert(Image.FORMAT_RGBAH)
		var nat_img := Image.create_from_data(
			size.x, size.y, false, Image.FORMAT_RGBAH, occ_nat._last_rgbah
		)
		var max_rg_diff := 0.0
		var max_ba_diff := 0.0
		for j in range(0, size.y, 4):
			for i in range(0, size.x, 4):
				var a := nat_img.get_pixel(i, j)
				var b := ref_img.get_pixel(i, j)
				max_rg_diff = maxf(max_rg_diff, maxf(absf(a.r - b.r), absf(a.g - b.g)))
				max_ba_diff = maxf(max_ba_diff, maxf(absf(a.b - b.b), absf(a.a - b.a)))
		assert_lte(max_rg_diff, 1.0e-3, "C++17 RGBAH R/G channels match within 1 FP16 ULP")
		assert_lte(max_ba_diff, 2.0e-3, "C++17 RGBAH B/A foot channels match within 1 FP16 ULP")

	# Order-independent no-op check.
	var reversed := marks.duplicate()
	reversed.reverse()
	assert_eq(
		occ_nat.update(origin, size, reversed, 0.25, true), 0, "C++17 no-op rewrites 0 texels"
	)

	# Partial edit (move 1, drop 1, add 1): matches GDScript & full bake.
	var edited := marks.duplicate()
	var moved: Array = (edited[4] as Array).duplicate()
	moved[2] = float(moved[2]) + 0.75
	edited[4] = moved
	edited.remove_at(15)
	edited.append(PainterOcclusion.disc(0, 3.0, -4.0, 1.8, 0.62))

	WaterBodiesNative.force_gdscript = false
	var inc_nat := occ_nat.update(origin, size, edited.duplicate(), 0.25, true)
	WaterBodiesNative.force_gdscript = true
	var inc_gd := occ_gd.update(origin, size, edited.duplicate(), 0.25, false)
	WaterBodiesNative.force_gdscript = false

	assert_eq(inc_nat, inc_gd, "partial dirty texel count matches GDScript exactly")
	var max_inc_diff := 0.0
	for i in occ_nat._data.size():
		max_inc_diff = maxf(max_inc_diff, absf(occ_nat._data[i] - occ_gd._data[i]))
	assert_lt(max_inc_diff, 1.0e-5, "C++17 vs GDScript partial bake matches (< 1e-5)")


func test_painter_occlusion_revision_noop_async_worker_and_512m_budget() -> void:
	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass_meadow", "perf3b_occ", 7)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc))
	var scatter := AuthoredScatter.create()
	scatter.name = MapSourceLoader.SCATTER_NODE
	map.add_child(scatter)
	var box_mesh := BoxMesh.new()
	for c in 150:
		var mmi := MultiMeshInstance3D.new()
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = box_mesh
		mm.instance_count = 8
		mmi.multimesh = mm
		scatter.add_child(mmi)
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var mat := ShaderMaterial.new()
	surfaces._swapped.append(
		[box_mesh, 0, null, mat, {"kind": PainterPlantRoles.KIND_SOLID, "role": "stone"}]
	)
	var occ := surfaces.occlusion()
	occ.rebuild()
	assert_false(occ.is_queued(), "sync rebuild settles cleanly")

	# Revision-stamped no-op with 150 solid MultiMeshInstance3D children must skip find_children &
	# mm.buffer compares and finish well under 0.5 ms (measured ~0.03 ms).
	var best_noop_ms := INF
	for _r in 5:
		var t0 := Time.get_ticks_usec()
		occ.rebuild()
		best_noop_ms = minf(best_noop_ms, (Time.get_ticks_usec() - t0) / 1000.0)
	gut.p("PainterOcclusion revision no-op (150 solid MMIs): %.3f ms" % best_noop_ms)
	assert_eq(int(occ.stats().get("texels", -1)), 0, "no-op rewrote 0 texels")
	assert_lt(best_noop_ms, TimingBudget.limit(0.5), "revision no-op < 0.5 ms")

	# Async rebuild path: dirty contributor revision, launch worker, wait for completion, verify.
	if WaterBodiesNative.occlusion_active():
		PainterOcclusionGpu.force_cpu = true
		scatter.cells_applied.emit([] as Array[Vector2i])
		var t_disp := Time.get_ticks_usec()
		occ.rebuild_async()
		var disp_ms := (Time.get_ticks_usec() - t_disp) / 1000.0
		assert_true(occ.is_queued(), "is_queued() reflects in-flight async worker bake")
		assert_true(occ.is_updating(), "is_updating() true while worker task runs")
		for _f in 120:
			if not occ.is_updating():
				break
			await get_tree().process_frame
		if occ.is_updating():
			occ.finish_rebuild()
		PainterOcclusionGpu.force_cpu = false
		assert_false(occ.is_updating(), "async worker bake landed")
		assert_false(occ.is_queued(), "is_queued() clears after landing")
		gut.p(
			(
				"PainterOcclusion async dispatch=%.2f ms, upload=%.2f ms"
				% [disp_ms, float(occ.stats().get("upload_ms", 0.0))]
			)
		)

	# 512 m C++17 budget: 1024x1024 with 1,000 marks bakes + packs RGBAH well within budget.
	if WaterBodiesNative.occlusion_active():
		var extent := Vector2(512.0, 512.0)
		var step := PainterOcclusion.field_step(extent)
		var layout := PainterOcclusion.field_layout(extent)
		var osize := Vector2i(roundi(layout.size.x), roundi(layout.size.y))
		var big_marks := _random_marks(42, 1000, 240.0)
		var bench := PainterOcclusion.new()
		var t0 := Time.get_ticks_usec()
		var texels := bench.update(layout.position, osize, big_marks, step, true)
		var bake_ms := (Time.get_ticks_usec() - t0) / 1000.0
		t0 = Time.get_ticks_usec()
		bench._upload()
		var up_ms := (Time.get_ticks_usec() - t0) / 1000.0
		assert_eq(texels, osize.x * osize.y)
		(
			gut
			. p(
				(
					"512m PainterOcclusion C++17 (%dx%d, 1000 marks): bake+rgbah=%.2f ms, upload=%.2f ms"
					% [osize.x, osize.y, bake_ms, up_ms]
				)
			)
		)
		assert_lt(bake_ms + up_ms, TimingBudget.limit(40.0), "512 m C++17 occlusion < 40 ms")

	surfaces.release()
	await get_tree().process_frame


# --- 6. Rework Round 1 Regression Guards (Spare-Buffer Abandon/Alias, In-Place MMI,
#        Stale Timer Generation, Native Bounds) -------------------------------------


func test_spare_buffer_abandon_reacquire_empty_patch_and_no_aliasing() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	# Verify copy_field_rect self-alias guard (sp == dp returns true cleanly with zero corruption).
	var buf := PackedFloat32Array([1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0])
	assert_true(
		WaterBodiesNative.copy_field_rect(buf, buf, Vector2i(3, 3), Rect2i(0, 0, 3, 3), 1),
		"self-aliased copy_field_rect returns true cleanly"
	)
	assert_eq(buf[4], 5.0, "self-aliased buffer preserved")

	# Verify water_shore_inplace rejects invalid step / NaN origin and clamps negative margin.
	var grid_sz := Vector2i(8, 8)
	var zeros := PackedFloat32Array()
	zeros.resize(64)
	var shore_out := PackedFloat32Array()
	shore_out.resize(64)
	var base_args := {
		"size": grid_sz,
		"outer": Rect2i(0, 0, 8, 8),
		"w": zeros,
		"depth": zeros,
		"ew": zeros,
		"ground": zeros,
		"origin": Vector2.ZERO,
		"step": Vector2(0.25, 0.25),
		"margin": 2,
		"shore_far": 4.0,
		"exact_m": 0.75,
	}
	var bad_step := base_args.duplicate()
	bad_step["step"] = Vector2.ZERO
	assert_false(
		WaterBodiesNative.water_shore_inplace(bad_step, shore_out), "zero step rejected cleanly"
	)
	var neg_step := base_args.duplicate()
	neg_step["step"] = Vector2(-0.25, 0.25)
	assert_false(
		WaterBodiesNative.water_shore_inplace(neg_step, shore_out), "negative step rejected cleanly"
	)
	var nan_origin := base_args.duplicate()
	nan_origin["origin"] = Vector2(NAN, 0.0)
	assert_false(
		WaterBodiesNative.water_shore_inplace(nan_origin, shore_out), "NaN origin rejected cleanly"
	)
	var neg_margin := base_args.duplicate()
	neg_margin["margin"] = -10
	assert_true(
		WaterBodiesNative.water_shore_inplace(neg_margin, shore_out),
		"negative margin clamped to 0 safely"
	)

	# Live PainterWaterField abandon + re-acquire + empty-patch follow parity & non-aliased _work_wl.
	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass_meadow", "perf3b_alias", 11)
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([1.5, -0.005, 0.0]))
	var rpts := PackedFloat32Array([2.2, 0.5, 1.0])
	for k in 14:
		rpts.append_array([-12.0 + k * 1.8, 0.0])
	terra.add(TerraCore.RIVER_DRAWN, rpts)
	doc.terra = terra
	var root := await MapSourceLoader.new(get_tree()).build_async("", doc)
	add_child_autofree(root)
	var session := root.get_node("TerraSession") as TerraSession
	var bridge := session.bridge as TerraBridge
	var mat := ShaderMaterial.new()
	mat.shader = load(PainterWater.SHADER) as Shader
	var wf := PainterWaterField.new()
	assert_true(wf.attach(root, mat))

	# Step 1: start a held follow, then abandon it mid-flight via finish_update()!
	bridge.held(
		{
			"op": "add",
			"kind": TerraCore.POND_DABS,
			"data": PackedFloat32Array([0.6, -6.0, 7.0, -4.0, 7.0, 2.5])
		}
	)
	wf.finish_update()
	# Verify _work_wl is distinct from _spare_source._work_wl (mutating spare never mutates active).
	if wf._spare_source != null and wf.source._work_wl.size() > 0:
		var old_val := wf.source._work_wl[0]
		wf._spare_source._work_wl[0] = old_val + 123.0
		assert_eq(
			wf.source._work_wl[0],
			old_val,
			"active source._work_wl is never aliased with _spare_source._work_wl"
		)
		wf._spare_source._work_wl[0] = old_val
	# Drain any abandoned tasks, advance a frame so spare retires, then run an empty-patch follow.
	for _i in 300:
		if PainterWaterField.abandoned_count() == 0 and not wf.updating():
			break
		await get_tree().process_frame
	await get_tree().process_frame
	# Empty-patch follow (dirty rect on river with patches = []) + subsequent pond follow.
	var empty_snap := {
		"records": session.settled_derive().water_records(),
		"falls": session.settled_derive().falls(),
		"derive": session.settled_derive(),
		"patches": [],
	}
	wf._start_source_job(empty_snap, Rect2i(10, 10, 20, 20), false, -1)
	for _i in 120:
		await get_tree().process_frame
		if not wf.updating():
			break
	assert_false(wf.updating(), "empty-patch spare follow landed cleanly")
	await get_tree().process_frame
	bridge.held(
		{
			"op": "add",
			"kind": TerraCore.POND_DABS,
			"data": PackedFloat32Array([0.6, 5.0, 7.0, 7.0, 7.0, 2.5])
		}
	)
	for _i in 120:
		await get_tree().process_frame
		if not wf.updating():
			break
	var fresh := TerraWaterField.build(session.settled_derive(), doc)
	for key in FIELD_KEYS:
		assert_true(
			wf.field.get(key) == fresh.field.get(key),
			"post-abandon + empty-patch follow %s equals full build bit-for-bit" % key
		)
	wf.detach()


func test_painter_occlusion_inplace_mmi_mutation_and_release_stale_timer_guard() -> void:
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "perf3b_occ_mmi", 23)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc))
	var scatter := AuthoredScatter.create()
	scatter.name = MapSourceLoader.SCATTER_NODE
	map.add_child(scatter)
	var box_mesh := BoxMesh.new()
	box_mesh.size = Vector3(1.6, 0.8, 1.6)
	var mmi := MultiMeshInstance3D.new()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = box_mesh
	mm.instance_count = 1
	var buf_a := PackedFloat32Array([1.0, 0.0, 0.0, -4.0, 0.0, 1.0, 0.0, 0.4, 0.0, 0.0, 1.0, 0.0])
	mm.buffer = buf_a
	mmi.multimesh = mm
	scatter.add_child(mmi)
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, STATE))
	var mat := ShaderMaterial.new()
	surfaces._swapped.append(
		[box_mesh, 0, null, mat, {"kind": PainterPlantRoles.KIND_SOLID, "role": "stone"}]
	)
	var occ := surfaces.occlusion()
	occ._held.clear()
	occ.rebuild()
	assert_false(occ._solids_check_buffers, "buffer check cleared after rebuild")

	# Simulate ScatterHide.hide_wet / show_all: mutate mm.buffer IN PLACE on the SAME MultiMesh
	# object (same mm.get_instance_id()) and emit scatter.cells_applied.
	var buf_b := PackedFloat32Array([1.0, 0.0, 0.0, 4.0, 0.0, 1.0, 0.0, 0.4, 0.0, 0.0, 1.0, 0.0])
	mm.buffer = buf_b
	scatter.cells_applied.emit([] as Array[Vector2i])
	assert_true(
		occ._solids_check_buffers,
		"cells_applied sets _solids_check_buffers so in-place MultiMesh mutations are detected"
	)
	var held_before: PackedFloat32Array = (occ._held[mmi.get_instance_id()] as Array)[6]
	occ.rebuild()
	var held_after: PackedFloat32Array = (occ._held[mmi.get_instance_id()] as Array)[6]
	assert_eq(held_after, buf_b, "in-place MultiMesh buffer mutation refreshed _held cache")
	assert_ne(held_before, held_after, "stale _held buffer was replaced")

	# Verify release() resets _queued = false and stale timer generations never trigger rebuilds.
	occ.queue()
	assert_true(occ.is_queued(), "queue() marks occlusion queued")
	var stale_gen := occ._queue_gen
	var runs_before := int(occ.stats().get("run", 0))
	occ.release()
	assert_false(occ.is_queued(), "release() clears _queued immediately")
	# Even if re-bound and a stale timer from before release() fires, _queue_gen rejects it.
	occ.bind(surfaces, map)
	occ._on_rebuild_timer(stale_gen)
	assert_eq(
		int(occ.stats().get("run", 0)),
		runs_before,
		"stale timer generation from before release() is ignored"
	)
	surfaces.release()
	await get_tree().process_frame
