extends GutTest

## Terrain hole cutouts: 1-bit hole mask in TerraDerive + GroundGrid + static chunk cutout parity
## + Jolt HeightMapShape3D NaN-hole collision + snap-fitted CaveOverhangCollar dual-level walk +
## held sculpt & dirty-tile collision flush latency.

const CELLS := Vector2i(40, 40)
const HOLE_OVERHEAD_RATIO := 1.5
const HOLE_OVERHEAD_SLACK_MS := 0.75
const HELD_SCULPT_BUDGET_MS := 6.0
const HELD_UPLOAD_BUDGET_MS := 1.5
const COLLISION_FLUSH_BUDGET_MS := 2.0


func _make_hillside_doc_and_derive(with_hole: bool = true) -> Dictionary:
	var doc := MapDocument.create_flat(CELLS, "grass_meadow", "p2a", 42)
	var terra := TerraDoc.new()
	doc.terra = terra
	# Base flat meadow at Y = 0.0 m.
	terra.add(TerraCore.PLANE, PackedFloat32Array([0.0, 0.0, 0.0]))
	# Raised plateau behind Z <= -2.0 m: ridge centered at Z = -9.5 m with half-width 11.5 m so
	# Z >= +2.5 m stays flat meadow (Y = 0.0 m) while Z <= -1.0 m rises cleanly to Y = 4.5 m.
	var ridge := PackedFloat32Array([4.5, 11.5, 1.35, -22.0, -9.5, 0.0, -9.5, 22.0, -9.5])
	terra.add(TerraCore.RIDGE, ridge)
	var spec := CaveOverhangCollar.merged_spec({"center": Vector2(0.0, -0.5), "roof_y": 4.45})
	var hole_id := -1
	if with_hole:
		hole_id = terra.add(TerraCore.HOLE, CaveOverhangCollar.hole_polygon(spec))

	var derive := TerraCore.make_derive(doc)
	for p in terra.prims:
		derive.set_prim(int(p["id"]), int(p["kind"]), p["data"])
	TerraCore.set_painted(derive, doc)
	derive.derive_full()
	doc.heights = derive.doc_heights()
	doc.hole_mask = derive.doc_hole_bits()
	return {"doc": doc, "terra": terra, "derive": derive, "spec": spec, "hole_id": hole_id}


func _ray(
	space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, mask: int = 1
) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, mask)
	q.hit_from_inside = false
	return space.intersect_ray(q)


func test_hole_kind_cut_and_restore_and_1bit_packing() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "p2a", 1)
	var d := TerraCore.make_derive(doc)
	d.set_prim(1, TerraCore.PLANE, PackedFloat32Array([1.5, 0.0, 0.0]))
	# Cut a 6x6 m square hole around origin.
	d.set_prim(
		2, TerraCore.HOLE, PackedFloat32Array([0.0, -3.0, -3.0, 3.0, -3.0, 3.0, 3.0, -3.0, 3.0])
	)
	d.derive_full()
	assert_true(d.hole_at(0.0, 0.0), "center inside hole")
	assert_false(d.hole_at(5.0, 5.0), "outside hole stays solid")

	# Verify 1-bit packed doc_hole_bits() density and exact parity with doc_holes().
	var bits := d.doc_hole_bits()
	var bytes := d.doc_holes()
	var expected_bytes := (doc.sample_count() + 7) >> 3
	assert_eq(bits.size(), expected_bytes, "1-bit per document sample packed size")
	var hole_count := 0
	for i in bytes.size():
		var bit_on := ((bits[i >> 3] >> (i & 7)) & 1) != 0
		assert_eq(bit_on, bytes[i] != 0, "bit %d matches byte mask" % i)
		if bit_on:
			hole_count += 1
	assert_gt(hole_count, 400, "6x6 m hole cuts >400 doc samples at 0.25 m step")

	# Verify grid_h2 alpha channel (tile_bytes kind 4) carries the hole bit.
	var g := d.grid()
	var tx := d.tiles_x()
	var ci := int(roundi((0.0 - float(g.origin.x)) / float(g.step.x)))
	var cj := int(roundi((0.0 - float(g.origin.y)) / float(g.step.y)))
	var tile := (cj / GroundGrid.TILE) * tx + (ci / GroundGrid.TILE)
	var lx := ci % GroundGrid.TILE + 1
	var ly := cj % GroundGrid.TILE + 1
	var tb := d.tile_bytes(tile, 4)
	var alpha := tb.decode_float((ly * GroundGrid.APRON + lx) * 16 + 12)
	assert_eq(alpha, 1.0, "grid_h2.a == 1.0 at hole center")

	# Restore a 2x2 m island in the center (erase_flag = 1.0) in document order.
	d.set_prim(
		3, TerraCore.HOLE, PackedFloat32Array([1.0, -1.0, -1.0, 1.0, -1.0, 1.0, 1.0, -1.0, 1.0])
	)
	var inc_res := d.derive()
	assert_false(d.hole_at(0.0, 0.0), "restored island is solid again")
	assert_true(d.hole_at(2.0, 0.0), "outer ring remains cut")
	assert_true((inc_res["hole_rect"] as Rect2i).has_area(), "incremental derive reports hole_rect")

	# Verify incremental update equals full build bit-for-bit.
	var inc_digests := d.digests()
	d.derive_full()
	assert_eq(d.digests(), inc_digests, "incremental hole edit equals full derive")

	# Verify TerraDerive.raycast skips holes and hits solid ground.
	var r_hole := d.raycast(Vector3(2.0, 10.0, 0.0), Vector3.DOWN, 20.0)
	var r_solid := d.raycast(Vector3(0.0, 10.0, 0.0), Vector3.DOWN, 20.0)
	assert_false(bool(r_hole["hit"]), "ray passes cleanly through hole")
	assert_true(bool(r_solid["hit"]), "ray hits restored solid island")
	assert_almost_eq(float((r_solid["pos"] as Vector3).y), 1.5, 0.01)


func test_static_chunk_mesh_omits_hole_triangles_and_snapshot_copies_mask() -> void:
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "p2a", 3)
	var cell := TerrainMeshBuilder.chunk_cells(doc)[0]
	var full_arrays := TerrainMeshBuilder.build_chunk_arrays(doc, cell)
	var full_tris := (full_arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	var rect := TerrainMeshBuilder.chunk_sample_rect(doc, cell)
	var cx := rect.position.x + rect.size.x / 2
	var cz := rect.position.y + rect.size.y / 2

	doc.set_hole(cx, cz, true)
	var cut_arrays := TerrainMeshBuilder.build_chunk_arrays(doc, cell)
	var cut_tris := (cut_arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	assert_eq(
		full_tris - cut_tris,
		6,
		"single interior hole sample omits exactly 6 incident triangles (1:1 with Jolt & GroundGrid)"
	)
	var center_wp := doc.sample_to_world(Vector2(cx, cz))
	assert_true(
		TerrainMeshBuilder.rect_has_holes(
			doc, Rect2(center_wp.x - 0.5, center_wp.y - 0.5, 1.0, 1.0)
		),
		"rect_has_holes detects hole inside query rect"
	)
	var snap := MapDocumentSnapshot.copy_document(doc)
	assert_eq(snap.hole_mask, doc.hole_mask, "MapDocumentSnapshot preserves hole_mask")
	assert_true(snap.is_hole(cx, cz), "copied document reports hole sample")

	# Verify CaveOverhangCollar visual-only build skips allocating collision_faces.
	var vis_only := CaveOverhangCollar.build_arrays(doc, {}, false)
	assert_true(
		(vis_only["collision_faces"] as PackedVector3Array).is_empty(),
		"include_collision=false skips populating collision_faces"
	)


func test_hole_at_and_polygons_handle_non_finite_and_huge_coords() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "p2a", 5)
	var d := TerraCore.make_derive(doc)
	d.set_prim(1, TerraCore.PLANE, PackedFloat32Array([1.0, 0.0, 0.0]))
	d.set_prim(
		2, TerraCore.HOLE, PackedFloat32Array([0.0, -2.0, -2.0, 2.0, -2.0, 2.0, 2.0, -2.0, 2.0])
	)
	d.derive_full()

	# Non-finite coordinates must return false safely.
	for bad: Vector2 in [
		Vector2(NAN, 0.0),
		Vector2(0.0, NAN),
		Vector2(INF, 0.0),
		Vector2(-INF, 0.0),
		Vector2(0.0, INF),
		Vector2(0.0, -INF),
	]:
		assert_false(d.hole_at(bad.x, bad.y), "hole_at rejects non-finite (%s)" % str(bad))

	# Huge finite coordinates clamp cleanly to grid edge without 64->32 truncation UB.
	assert_false(d.hole_at(1.0e15, -1.0e15), "hole_at handles 1e15 safely")
	assert_false(d.hole_at(-1.0e30, 1.0e30), "hole_at handles 1e30 safely")

	# Non-finite polygon vertices and huge far-away polygons must not corrupt HM or overflow.
	var before := d.doc_hole_bits()
	d.set_prim(3, TerraCore.HOLE, PackedFloat32Array([0.0, NAN, 0.0, 1.0, 0.0, 0.0, 1.0]))
	d.set_prim(
		4,
		TerraCore.HOLE,
		PackedFloat32Array([0.0, 1.0e30, 1.0e30, 1.0e30 + 5.0, 1.0e30, 1.0e30, 1.0e30 + 5.0])
	)
	d.derive()
	assert_eq(d.doc_hole_bits(), before, "non-finite and far-off huge polygons leave HM unchanged")

	# Huge finite polygon spanning the entire map clamps cleanly to grid bounds without int UB.
	d.set_prim(
		5,
		TerraCore.HOLE,
		PackedFloat32Array(
			[0.0, -1.0e30, -1.0e30, 1.0e30, -1.0e30, 1.0e30, 1.0e30, -1.0e30, 1.0e30]
		)
	)
	d.derive()
	assert_true(d.hole_at(0.0, 0.0), "clamped huge enclosing polygon cuts grid")

	# TerrainCollision.cut() bounds-checks truncated hole_mask safely without OOB access.
	var short_mask := PackedByteArray([255])
	var tile_h := TerrainCollision.cut(doc.heights, doc.samples_x(), 0, 0, 8, short_mask)
	assert_eq(tile_h.size(), 81, "truncated hole_mask falls back safely to unmasked tile")
	assert_false(is_nan(tile_h[0]), "truncated hole_mask does not read past buffer")


func test_terrain_mesh_builder_raycast_respects_hole_mask_with_ground_override() -> void:
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "p2a", 9)
	doc.heights.fill(2.0)
	var center := doc.world_to_sample(Vector2.ZERO)
	var cx := roundi(center.x)
	var cz := roundi(center.y)
	for dz in range(-3, 4):
		for dx in range(-3, 4):
			doc.set_hole(cx + dx, cz + dz, true)

	# AuthoringEditor.raycast_ground() passes unmasked finite doc.heights as `ground`.
	var hit_hole_with_ground := TerrainMeshBuilder.raycast(
		doc, Vector3(0.0, 10.0, 0.0), Vector3.DOWN, 20.0, Vector2(-1.0, 5.0), doc.heights
	)
	assert_true(
		hit_hole_with_ground.is_empty(), "raycast with unmasked ground override skips hole samples"
	)
	var hit_solid_with_ground := TerrainMeshBuilder.raycast(
		doc, Vector3(5.0, 10.0, 5.0), Vector3.DOWN, 20.0, Vector2(-1.0, 5.0), doc.heights
	)
	assert_false(
		hit_solid_with_ground.is_empty(),
		"raycast with ground override still hits solid terrain outside hole"
	)
	assert_almost_eq(float((hit_solid_with_ground["position"] as Vector3).y), 2.0, 1e-3)

	# Same behavior when `ground` is omitted (zero whole-map copy).
	var hit_hole_default := TerrainMeshBuilder.raycast(
		doc, Vector3(0.0, 10.0, 0.0), Vector3.DOWN, 20.0, Vector2(-1.0, 5.0)
	)
	assert_true(hit_hole_default.is_empty(), "default raycast skips hole samples")


func test_authored_terrain_clears_stale_chunk_when_all_triangles_cut() -> void:
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "p2a", 13)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {})
	add_child_autofree(terrain)
	terrain.set_back_caster(true)

	var cell := TerrainMeshBuilder.chunk_cells(doc)[0]
	var orig_chunk := terrain.get_chunk(cell)
	assert_not_null(orig_chunk, "initial solid chunk exists")

	# Cut every sample belonging to `cell` so build_chunk_arrays returns [] (mesh == null).
	var rect := TerrainMeshBuilder.chunk_sample_rect(doc, cell)
	for sz in range(rect.position.y, rect.position.y + rect.size.y + 1):
		for sx in range(rect.position.x, rect.position.x + rect.size.x + 1):
			doc.set_hole(sx, sz, true)

	terrain.rebuild_chunks([cell])
	assert_null(terrain.get_chunk(cell), "100%-hole chunk is removed instead of leaving stale mesh")
	assert_true(orig_chunk.is_queued_for_deletion(), "stale solid chunk queued for free")
	assert_false(
		(terrain.get("_chunk_heights") as Dictionary).has(cell),
		"removed chunk cleared from _chunk_heights"
	)

	# Restoring solid ground rebuilds the chunk cleanly.
	for sz in range(rect.position.y, rect.position.y + rect.size.y + 1):
		for sx in range(rect.position.x, rect.position.x + rect.size.x + 1):
			doc.set_hole(sx, sz, false)
	terrain.rebuild_chunks([cell])
	assert_not_null(terrain.get_chunk(cell), "chunk rebuilds cleanly after holes are restored")


func test_jolt_heightmap_nan_hole_edge_cases() -> void:
	# Empirical audit of Godot 4.7 Jolt HeightMapShape3D NaN-hole semantics:
	# 1. Single-sample NaN exact footprint across the 8 surrounding triangles (4 quads)
	# 2. INF / -INF behavior vs NAN
	# 3. Shared tile border & 4-way corner NaN samples across TerrainCollision tiles
	# 4. Quantization precision of finite samples adjacent to NaN holes
	# 5. All-NaN tile stability
	var doc := MapDocument.create_flat(Vector2i(18, 18), "grass_meadow", "p2a", 7)
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	for z in sz:
		for x in sx:
			var p := doc.sample_to_world(Vector2(x, z))
			doc.heights[doc.sample_index(x, z)] = 1.2 + 0.6 * sin(p.x * 0.5) + 0.4 * cos(p.y * 0.4)

	var tc := TerrainCollision.new()
	add_child_autofree(tc)
	tc.build(doc)
	await wait_physics_frames(2)
	var space := tc.get_world_3d().direct_space_state

	var cx := 10
	var cz := 10
	var probe_pts: Array[Vector2] = []
	for ox in [-3, -2, 2, 3]:
		for oz in [-3, -2, 2, 3]:
			probe_pts.append(doc.sample_to_world(Vector2(cx + ox, cz + oz)))
	var before_y: Array[float] = []
	for pt in probe_pts:
		var hit := _ray(space, Vector3(pt.x, 10.0, pt.y), Vector3(pt.x, -5.0, pt.y))
		assert_false(hit.is_empty(), "baseline solid hit")
		before_y.append(float((hit["position"] as Vector3).y))

	doc.set_hole(cx, cz, true)
	tc.mark(Rect2i(cx, cz, 1, 1))
	tc.flush(doc)
	await wait_physics_frames(2)

	var dropped_tris := 0
	var kept_tris := 0
	for qz in [cz - 1, cz]:
		for qx in [cx - 1, cx]:
			for uv: Vector2 in [
				Vector2(0.20, 0.20), Vector2(0.70, 0.15), Vector2(0.30, 0.85), Vector2(0.80, 0.80)
			]:
				var wp := doc.sample_to_world(Vector2(qx, qz) + uv)
				var h := _ray(space, Vector3(wp.x, 10.0, wp.y), Vector3(wp.x, -5.0, wp.y))
				if not h.is_empty():
					kept_tris += 1
				else:
					dropped_tris += 1
	assert_eq(
		dropped_tris,
		12,
		"Jolt drops exactly the 6 incident triangles (12/16 off-diagonal sub-probes)"
	)
	assert_eq(
		kept_tris, 4, "Jolt preserves the 2 opposite non-incident triangles (4/16 sub-probes)"
	)

	var max_quant_delta := 0.0
	for idx in probe_pts.size():
		var pt := probe_pts[idx]
		var hit := _ray(space, Vector3(pt.x, 10.0, pt.y), Vector3(pt.x, -5.0, pt.y))
		assert_false(hit.is_empty(), "neighboring finite sample still solid")
		max_quant_delta = maxf(
			max_quant_delta, absf(float((hit["position"] as Vector3).y) - before_y[idx])
		)
	assert_lt(max_quant_delta, 0.002, "NaN sample does not corrupt finite neighbor quantization")

	# Shared 4-way tile corner NaN at (32, 32).
	var tile_sz := TerrainCollision.tile_size(sx, sz)
	doc.set_hole(tile_sz, tile_sz, true)
	tc.mark(Rect2i(tile_sz, tile_sz, 1, 1))
	var flushed := tc.flush(doc)
	assert_eq(flushed, 4, "corner hole flushes all 4 sharing tiles")
	await wait_physics_frames(2)
	var corner_wp := doc.sample_to_world(Vector2(tile_sz, tile_sz))
	var corner_hit := _ray(
		space, Vector3(corner_wp.x, 10.0, corner_wp.y), Vector3(corner_wp.x, -5.0, corner_wp.y)
	)
	assert_true(corner_hit.is_empty(), "4-way shared tile corner NaN leaves zero phantom wall")

	# All-NaN HeightMapShape3D on physics layer 8.
	var all_nan_body := StaticBody3D.new()
	all_nan_body.collision_layer = 8
	all_nan_body.collision_mask = 0
	var all_nan_col := CollisionShape3D.new()
	var all_nan_shape := HeightMapShape3D.new()
	all_nan_shape.map_width = 33
	all_nan_shape.map_depth = 33
	var all_nan_data := PackedFloat32Array()
	all_nan_data.resize(33 * 33)
	all_nan_data.fill(NAN)
	all_nan_shape.map_data = all_nan_data
	all_nan_col.shape = all_nan_shape
	all_nan_body.add_child(all_nan_col)
	add_child_autofree(all_nan_body)
	await wait_physics_frames(2)
	var all_nan_hit := _ray(space, Vector3(0.0, 10.0, 0.0), Vector3(0.0, -5.0, 0.0), 8)
	assert_true(all_nan_hit.is_empty(), "all-NaN 33x33 tile produces zero ghost collision")


func _make_walk_token(start_pos: Vector3) -> CharacterBody3D:
	var body := CharacterBody3D.new()
	body.collision_layer = 2
	body.collision_mask = 1
	body.floor_max_angle = deg_to_rad(50.0)
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.6
	col.shape = cap
	col.position = Vector3(0.0, 0.8, 0.0)
	body.add_child(col)
	body.position = start_pos
	return body


func test_tokens_walk_into_cave_under_terrain_and_over_overhang_roof() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var env := _make_hillside_doc_and_derive(true)
	var doc: MapDocument = env["doc"]
	var spec: Dictionary = env["spec"]

	var tc := TerrainCollision.new()
	add_child_autofree(tc)
	tc.build(doc)

	var collar := CaveOverhangCollar.create(doc, spec)
	add_child_autofree(collar)
	collar.apply_sheet_tones("core", "summer", 45.0)
	await wait_physics_frames(3)

	# 1. Lower token walks from outside meadow into cave mouth beneath hillside.
	var lower := _make_walk_token(Vector3(0.0, 0.05, 6.5))
	add_child_autofree(lower)
	var min_z_reached := 6.5
	var max_y_lower := -INF
	for _step in 200:
		lower.velocity = Vector3(0.0, -9.8 * 0.016, -4.0)
		lower.move_and_slide()
		min_z_reached = minf(min_z_reached, lower.position.z)
		max_y_lower = maxf(max_y_lower, lower.position.y)
		if lower.position.z <= -2.0:
			break
		await wait_physics_frames(1)

	# 2. Upper token walks from upper plateau onto overhang roof deck directly above lower token.
	var upper := _make_walk_token(Vector3(0.0, 5.2, -7.5))
	add_child_autofree(upper)
	for _settle in 15:
		upper.velocity = Vector3(0.0, -9.8 * 0.016, 0.0)
		upper.move_and_slide()
		await wait_physics_frames(1)
	var max_z_upper := -7.5
	var y_at_overhang := 0.0
	for _step in 160:
		upper.velocity = Vector3(0.0, -9.8 * 0.016, 4.0)
		upper.move_and_slide()
		max_z_upper = maxf(max_z_upper, upper.position.z)
		if upper.position.z >= -1.2:
			y_at_overhang = upper.position.y
			break
		await wait_physics_frames(1)

	var terrain_plane_y := (env["derive"] as TerraDeriveFace).height_at(0.0, -2.0)
	(
		gut
		. p(
			(
				(
					"DUAL_LEVEL_WALK: lower_pos=%s (terrain_above=%.2f m)"
					+ " upper_pos=%s (delta_y=%.2f m) collar_build=%.2f ms"
				)
				% [
					str(lower.position),
					terrain_plane_y,
					str(upper.position),
					y_at_overhang - lower.position.y,
					collar.last_build_usec / 1000.0,
				]
			)
		)
	)
	assert_lte(min_z_reached, -1.9, "lower token walked cleanly into cave mouth beneath hillside")
	assert_lt(max_y_lower, 0.35, "lower token stayed on cave floor, not pushed up hillside")
	assert_gt(terrain_plane_y, 2.0, "heightfield plane above cave interior was genuinely elevated")
	assert_gte(max_z_upper, -1.25, "upper token walked onto overhang roof deck")
	assert_gt(
		y_at_overhang - lower.position.y, 4.0, "upper token stands cleanly above cave chamber"
	)


func test_held_sculpt_and_dirty_tile_collision_flush_latency() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var env := _make_hillside_doc_and_derive(true)
	var doc: MapDocument = env["doc"]
	var derive: TerraDeriveFace = env["derive"]
	var spec: Dictionary = env["spec"]
	var ref_env := _make_hillside_doc_and_derive(false)
	var ref_derive: TerraDeriveFace = ref_env["derive"]

	# Run stages on the calling thread: on a 3x3-tile map a held dab touches 1-4 partial tiles
	# (~1.2 ms of work), so waking an 8-thread Pool at every stage barrier measures OS scheduler
	# contention against sibling test shards rather than held-sculpt or hole-masking cost.
	derive.set_threads(0)
	ref_derive.set_threads(0)

	var mat := ShaderMaterial.new()
	mat.shader = load("res://painter/shaders/painter_ground.gdshader") as Shader
	var grid := GroundGrid.create(derive, mat)
	add_child_autofree(grid)
	var ref_grid := GroundGrid.create(ref_derive, mat)
	add_child_autofree(ref_grid)

	var tc := TerrainCollision.new()
	add_child_autofree(tc)
	tc.build(doc)

	var collar := CaveOverhangCollar.create(doc, spec)
	add_child_autofree(collar)

	var stroke_id := 900
	var seed_dab := PackedFloat32Array([3.4, -3.0, 2.2, 0.12, 0.0])
	derive.set_prim(stroke_id, TerraCore.STROKE, seed_dab)
	derive.derive()
	ref_derive.set_prim(stroke_id, TerraCore.STROKE, seed_dab)
	ref_derive.derive()

	var held_ms: Array[float] = []
	var ref_held_ms: Array[float] = []
	var flush_ms: Array[float] = []
	var resnap_visual_ms: Array[float] = []
	var resnap_full_ms: Array[float] = []
	var derive_only_ms: Array[float] = []
	var upload_only_ms: Array[float] = []

	for k in 40:
		var wz := -2.8 + float(k) * 0.15
		var dab := PackedFloat32Array([3.4 + 0.3 * sin(float(k) * 0.4), wz, 2.2, 0.08, 0.0])
		derive.set_held(true)
		var t0 := Time.get_ticks_usec()
		derive.append_dabs(stroke_id, dab)
		var res := derive.derive()
		var t1 := Time.get_ticks_usec()
		var gr: Rect2i = res.get("grid_rect", Rect2i())
		grid.upload(gr, Rect2i(), derive)
		var t2 := Time.get_ticks_usec()
		held_ms.append((t2 - t0) / 1000.0)
		derive_only_ms.append((t1 - t0) / 1000.0)
		upload_only_ms.append((t2 - t1) / 1000.0)

		# Alternate with the same hillside without a hole so transient CPU load moves both together.
		ref_derive.set_held(true)
		var rt0 := Time.get_ticks_usec()
		ref_derive.append_dabs(stroke_id, dab)
		var ref_res := ref_derive.derive()
		var ref_gr: Rect2i = ref_res.get("grid_rect", Rect2i())
		ref_grid.upload(ref_gr, Rect2i(), ref_derive)
		var rt2 := Time.get_ticks_usec()
		ref_held_ms.append((rt2 - rt0) / 1000.0)

		if k % 4 == 3:
			var h2_doc := TerraBridge.doc_rect(res.get("h2_rect", Rect2i()))
			derive.write_doc("H2", h2_doc, doc.heights)
			tc.mark(h2_doc)
			var tf0 := Time.get_ticks_usec()
			var ntiles := tc.flush(doc)
			var tf1 := Time.get_ticks_usec()
			flush_ms.append((tf1 - tf0) / 1000.0)
			assert_gt(ntiles, 0, "sculpt flushed at least 1 dirty collision tile")

			var tv0 := Time.get_ticks_usec()
			collar.resnap(doc, false)
			var tv1 := Time.get_ticks_usec()
			resnap_visual_ms.append((tv1 - tv0) / 1000.0)

			var tr0 := Time.get_ticks_usec()
			collar.resnap(doc, true)
			var tr1 := Time.get_ticks_usec()
			resnap_full_ms.append((tr1 - tr0) / 1000.0)

	derive.set_held(false)
	derive.derive()
	ref_derive.set_held(false)
	ref_derive.derive()

	held_ms.sort()
	ref_held_ms.sort()
	derive_only_ms.sort()
	upload_only_ms.sort()
	flush_ms.sort()
	resnap_visual_ms.sort()
	resnap_full_ms.sort()

	var med_held := held_ms[held_ms.size() / 2]
	var med_ref := ref_held_ms[ref_held_ms.size() / 2]
	var p95_held := held_ms[int(held_ms.size() * 0.95)]
	var med_derive := derive_only_ms[derive_only_ms.size() / 2]
	var med_upload := upload_only_ms[upload_only_ms.size() / 2]
	var med_flush := flush_ms[flush_ms.size() / 2]
	var max_flush := flush_ms[flush_ms.size() - 1]
	var med_vis := resnap_visual_ms[resnap_visual_ms.size() / 2]
	var med_full := resnap_full_ms[resnap_full_ms.size() / 2]

	(
		gut
		. p(
			(
				(
					"PART1_PERF: held_total median=%.3f ms (ref=%.3f ms, p95=%.3f ms; "
					+ "derive=%.3f ms, upload=%.3f ms) | collision_flush median=%.3f ms "
					+ "(max=%.3f ms) | collar_resnap vis=%.3f ms full=%.3f ms"
				)
				% [
					med_held,
					med_ref,
					p95_held,
					med_derive,
					med_upload,
					med_flush,
					max_flush,
					med_vis,
					med_full,
				]
			)
		)
	)
	assert_lte(
		med_held,
		med_ref * HOLE_OVERHEAD_RATIO + HOLE_OVERHEAD_SLACK_MS,
		(
			(
				"held sculpt adjacent to hole stays near hole-free reference "
				+ "(%.3f ms vs %.3f ms, allowed %.1f x + %.2f ms)"
			)
			% [med_held, med_ref, HOLE_OVERHEAD_RATIO, HOLE_OVERHEAD_SLACK_MS]
		)
	)
	assert_lt(
		med_held,
		TimingBudget.limit(HELD_SCULPT_BUDGET_MS),
		"held sculpt adjacent to hole median < %s" % TimingBudget.describe(HELD_SCULPT_BUDGET_MS)
	)
	assert_lt(
		med_upload,
		TimingBudget.limit(HELD_UPLOAD_BUDGET_MS),
		"GroundGrid dirty-tile upload median < %s" % TimingBudget.describe(HELD_UPLOAD_BUDGET_MS)
	)
	assert_lt(
		med_flush,
		TimingBudget.limit(COLLISION_FLUSH_BUDGET_MS),
		(
			"TerrainCollision dirty-tile flush median < %s"
			% TimingBudget.describe(COLLISION_FLUSH_BUDGET_MS)
		)
	)
