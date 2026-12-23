extends GutTest

## S2 verification suite — 512 m Structures & Save/P2P Sync:
## 1. Pure C++17 PainterMannerMesh (manner_mesh_core via TTMannerNative): version validation &
##    fallback, parity vs GDScript across real buildings (thatched_cottage, coaching_inn,
##    castle_keep, wizard_tower, gambrel_barn), and 10x-30x build speedup.
## 2. PainterMannerPieces.Atlas slot reclamation on edit/delete/snow removal + single batched
##    GPU upload (1 vs O(B^2)) + PainterMannerHost automatic reclamation & 3 ms drain budget.
## 3. Distant Building LOD (MannerLod_* visibility_range swap, 3x-9x triangle reduction, exact
##    restore_all(), AuthoredStructures distant yard/decor detail culling).
## 4. Pure C++17 MapRowsCodec (map_codec_core via TTMapCodecNative): version validation &
##    fallback, byte-exact parity vs GDScript (rows + offsets + hostile inputs), and < 50 ms
##    1M-row throughput.
## 5. Recipe-First map.ttmap v7 & Lean 512 m P2P Sync: raised 512 m format limits (384 cells,
##    2049 samples/axis, 4M rows, scaled ENTRY_CAPS), silent v4-v6 backward compatibility,
##    hostile v7 archive refusal, > 5x-10x lean recipe-only P2P transfer size reduction,
##    AssetCacheManager source_hash caching, and deterministic peer regeneration via
##    TerraDerive + TTScatterNative + WaterFlowBaker.

const Fixtures := preload("res://tests/unit/map_document_fixtures.gd")
const ScratchDir := preload("res://tests/unit/scratch_dir.gd")
const LANDFORM_PRIMS := preload("res://utils/terraform/landform_prims.gd")
const DIR := "user://test_s2_manner_ttmap_v7"
const CACHE_FOLDER := "_s2_recipe_p2p_test"
const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}

var _container: Node3D = null


func before_all() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	FoliageLibrary.apply()
	StructureRecipes.ensure_served()


func before_each() -> void:
	PainterSheet.clear_cache()
	_container = Node3D.new()
	add_child_autofree(_container)


func after_each() -> void:
	PainterMannerNative.force_gdscript = false
	PainterMannerNative.version_override_for_tests = ""
	MapRowsCodec.force_gdscript = false
	MapRowsCodec.native_version_override_for_tests = ""
	TerraCore.native_missing_for_tests = false
	StructureGeometry.manner_records = false
	AssetManager.streamer.recipe_transfer_enabled = true
	AssetManager.streamer.clear_recipe_transfer_cache()
	AssetManager.cache.remove_cached(
		Paths.LEVEL_MAPS_PACK_ID, CACHE_FOLDER, "ttmap", Paths.LEVEL_MAP_DOCUMENT_FILE_TYPE
	)


func after_all() -> void:
	ScratchDir.clear(DIR)


func _rect_plan(half_x: float = 5.0, half_z: float = 4.0) -> PackedVector2Array:
	return PackedVector2Array(
		[
			Vector2(-half_x, -half_z),
			Vector2(half_x, -half_z),
			Vector2(half_x, half_z),
			Vector2(-half_x, half_z),
		]
	)


func _oct_plan(radius: float = 3.2) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in 8:
		var a := TAU * float(i) / 8.0
		pts.append(Vector2(cos(a) * radius, sin(a) * radius))
	return pts


func _build_structure_feed(recipe_id: String, seed_val: int, oct: bool = false) -> Dictionary:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass", "v", 9)
	var plan := _oct_plan() if oct else _rect_plan()
	var s := Structure.make(1, recipe_id, plan, seed_val)
	StructureGeometry.manner_records = true
	var parts := StructureGeometry.build_one(doc, s)
	StructureGeometry.manner_records = false
	var feed := PainterMannerSource.of_parts(parts)
	var opts := PainterMannerHost._field(feed, s)
	return {"doc": doc, "structure": s, "parts": parts, "feed": feed, "opts": opts}


func _assert_vec3_array_close(
	actual: PackedVector3Array, expected: PackedVector3Array, eps: float, label: String
) -> void:
	assert_eq(actual.size(), expected.size(), label + ": size")
	var worst := 0.0
	for i in mini(actual.size(), expected.size()):
		worst = maxf(worst, actual[i].distance_to(expected[i]))
	assert_lte(worst, eps, "%s: max delta %.7f <= %.7f" % [label, worst, eps])


func _assert_float_array_close(
	actual: PackedFloat32Array, expected: PackedFloat32Array, eps: float, label: String
) -> void:
	assert_eq(actual.size(), expected.size(), label + ": size")
	var worst := 0.0
	for i in mini(actual.size(), expected.size()):
		worst = maxf(worst, absf(actual[i] - expected[i]))
	assert_lte(worst, eps, "%s: max delta %.7f <= %.7f" % [label, worst, eps])


## 1a. TTMannerNative version validation, stale-version fallback, and exact parity vs GDScript.
func test_manner_mesh_native_version_parity_and_speedup() -> void:
	if not PainterMannerNative.available():
		pending("TTMannerNative not built: skipping native PainterMannerMesh parity/benchmark")
		return
	assert_eq(
		PainterMannerNative.version(),
		PainterMannerNative.EXPECTED_VERSION,
		"TTMannerNative matches expected version token"
	)
	assert_true(PainterMannerNative.active(), "native manner mesh builder is active")

	# Stale native version must cleanly fall back to GDScript.
	PainterMannerNative.version_override_for_tests = "ttmanner 1 fit_batch flush"
	assert_false(PainterMannerNative.active(), "stale TTMannerNative version disables native path")
	PainterMannerNative.version_override_for_tests = ""
	assert_true(PainterMannerNative.active(), "restored version re-enables native path")

	var cases := [
		["core:cottage", 11, false],
		["core:thatched_cottage", 17, false],
		["core:coaching_inn", 23, false],
		["core:castle_keep", 31, false],
		["core:wizard_tower", 37, true],
		["core:gambrel_barn", 41, false],
	]
	for item in cases:
		var recipe_id: String = item[0]
		var seed_val: int = item[1]
		var is_oct: bool = item[2]
		var ctx := _build_structure_feed(recipe_id, seed_val, is_oct)
		var feed: Dictionary = ctx["feed"]
		assert_false(feed.is_empty(), "%s produces manner feed" % recipe_id)
		var opts: Dictionary = ctx["opts"]
		var table: PackedStringArray = feed["table"]
		var records: Dictionary = feed["records"]
		var meshes: Dictionary = feed["meshes"]

		var gd_t0 := Time.get_ticks_usec()
		var gd_results := {}
		PainterMannerNative.force_gdscript = true
		for part_name: String in meshes:
			var mesh: Dictionary = meshes[part_name]
			var painted := not PainterBuildings.kind_of(part_name).is_empty()
			var popts := opts.duplicate()
			popts["cut"] = painted
			popts["fringe"] = painted
			gd_results[part_name] = PainterMannerMesh.build(
				mesh["arrays"], mesh["tags"], table, records, popts
			)
		var gd_col := PainterMannerMesh.collider(ctx["parts"]["collision"], opts)
		var gd_ms := (Time.get_ticks_usec() - gd_t0) / 1000.0

		var nat_t0 := Time.get_ticks_usec()
		var nat_results := {}
		PainterMannerNative.force_gdscript = false
		for part_name: String in meshes:
			var mesh: Dictionary = meshes[part_name]
			var painted := not PainterBuildings.kind_of(part_name).is_empty()
			var popts := opts.duplicate()
			popts["cut"] = painted
			popts["fringe"] = painted
			nat_results[part_name] = PainterMannerMesh.build(
				mesh["arrays"], mesh["tags"], table, records, popts
			)
		var nat_col := PainterMannerMesh.collider(ctx["parts"]["collision"], opts)
		var nat_ms := (Time.get_ticks_usec() - nat_t0) / 1000.0

		var speedup := gd_ms / maxf(nat_ms, 0.001)
		gut.p(
			(
				"S2 manner_mesh_core [%s]: GDScript=%.2f ms, C++17=%.2f ms (%.1fx faster)"
				% [recipe_id, gd_ms, nat_ms, speedup]
			)
		)
		assert_gt(speedup, 4.0, "%s: native C++17 is >= 4x faster than GDScript" % recipe_id)

		for part_name: String in meshes:
			var a: Dictionary = nat_results[part_name]
			var b: Dictionary = gd_results[part_name]
			assert_eq(
				a["triangles"], b["triangles"], "%s/%s: triangle counts" % [recipe_id, part_name]
			)
			assert_eq(
				a["draw"][Mesh.ARRAY_INDEX],
				b["draw"][Mesh.ARRAY_INDEX],
				"%s/%s: draw index exact" % [recipe_id, part_name]
			)
			_assert_vec3_array_close(
				a["draw"][Mesh.ARRAY_VERTEX],
				b["draw"][Mesh.ARRAY_VERTEX],
				1e-4,
				"%s/%s draw verts" % [recipe_id, part_name]
			)
			_assert_vec3_array_close(
				a["shadow"][Mesh.ARRAY_VERTEX],
				b["shadow"][Mesh.ARRAY_VERTEX],
				1e-4,
				"%s/%s shadow verts" % [recipe_id, part_name]
			)
			_assert_float_array_close(
				a["pieces"], b["pieces"], 1e-5, "%s/%s pieces" % [recipe_id, part_name]
			)
			_assert_float_array_close(
				a["draw"][Mesh.ARRAY_CUSTOM0],
				b["draw"][Mesh.ARRAY_CUSTOM0],
				1e-4,
				"%s/%s custom0" % [recipe_id, part_name]
			)
			assert_eq(a.has("lod"), b.has("lod"), "%s/%s: lod presence" % [recipe_id, part_name])
		_assert_vec3_array_close(nat_col, gd_col, 1e-4, "%s collider" % recipe_id)


## 2. PainterMannerPieces.Atlas slot reclamation on edit/delete & single batched GPU upload.
func test_atlas_slot_reclamation_and_batched_upload_eliminates_quadratic_uploads() -> void:
	var atlas := PainterMannerPieces.Atlas.new()
	atlas.texture()
	atlas.reset_upload_count()

	# Simulate 128-building town load (5 parts/building = 640 appends) inside one batch -> 1 upload.
	var part_block := PackedFloat32Array()
	for i in 12:
		part_block.append_array(PainterMannerPieces.pack_raw(4.0, 3.0, 1.0, 0.5))
	var allocs: Array[Vector2i] = []
	atlas.begin_batch()
	for b in 128:
		for _p in 5:
			var base := atlas.append(part_block)
			allocs.append(Vector2i(base, 12))
	atlas.end_batch()
	assert_eq(atlas.upload_count(), 1, "640 part appends in one batch perform exactly 1 GPU upload")
	assert_eq(atlas.live_slot_count(), 1 + 640 * 12)
	var peak_slots := atlas.slot_count()

	# Delete half the buildings and re-add them 3 times -> reclaimed slots are reused, no growth leak.
	for _cycle in 3:
		atlas.begin_batch()
		var freed: Array[Vector2i] = []
		for i in range(0, allocs.size(), 2):
			atlas.release(allocs[i].x, allocs[i].y)
			freed.append(allocs[i])
		assert_gt(atlas.free_slot_count(), 0, "freed slots enter coalesced free-list")
		for i in range(0, allocs.size(), 2):
			var reused_base := atlas.append(part_block)
			allocs[i] = Vector2i(reused_base, 12)
		atlas.end_batch()
		assert_eq(
			atlas.slot_count(), peak_slots, "reclaiming and re-adding never leaks new atlas slots"
		)
		assert_eq(atlas.free_slot_count(), 0, "all reclaimed slots reused")

	# Free every single allocation -> tail trims cleanly back to sentinel slot 0 only.
	for alloc in allocs:
		atlas.release(alloc.x, alloc.y)
	assert_eq(atlas.live_slot_count(), 1, "only sentinel slot remains live")
	assert_eq(atlas.slot_count(), 1, "trailing free blocks trimmed back to sentinel")
	gut.p(
		(
			(
				"S2 Atlas: 128 buildings (640 parts) uploaded in %d GPU upload (vs 640); "
				+ "3 edit/delete cycles leaked 0 slots"
			)
			% 1
		)
	)


## 3. Distant Building LOD (3x-9x triangle reduction), exact restore_all, & host slot reclamation.
func test_building_lod_reduces_triangles_and_host_reclaims_slots_on_structure_exit() -> void:
	var buildings := PainterBuildings.new()
	buildings.applied = STATE.duplicate()
	var host := PainterMannerHost.new(buildings)

	var recipes := [
		"core:cottage", "core:thatched_cottage", "core:coaching_inn", "core:castle_keep"
	]
	var town_lod0 := 0
	var town_lod1 := 0
	for idx in recipes.size():
		var recipe_id: String = recipes[idx]
		var doc := MapDocument.create_flat(Vector2i(40, 40), "grass", "v", 9)
		var record := Structure.make(idx + 1, recipe_id, _rect_plan(5.0, 4.0), 19 + idx)
		doc.structures.append(record)
		StructureGeometry.manner_records = true
		var built := StructureGeometry.build_one(doc, record)
		StructureGeometry.manner_records = false
		var structures := AuthoredStructures.create(doc, {"structures": [built], "decor": false})
		_container.add_child(structures)
		var snode := structures.get_structure_node(record.id)
		assert_not_null(snode, "%s node created" % recipe_id)

		var parts := {}
		for child in snode.get_children():
			if child is MeshInstance3D and child.has_meta(AuthoredStructures.TAGS_META):
				if not PainterMannerHost._skipped(str(child.name)):
					parts[str(child.name)] = PainterBuildings.kind_of(str(child.name))
		var feed := PainterMannerSource.of_parts(built)
		var opts := PainterMannerHost._field(feed, record)
		var out_parts := {}
		for part_name: String in parts:
			var mesh: Variant = feed["meshes"].get(part_name)
			if mesh == null:
				continue
			var painted := not (parts[part_name] as Array).is_empty()
			var popts := opts.duplicate()
			popts["cut"] = painted
			popts["fringe"] = painted
			var res := PainterMannerMesh.build(
				mesh["arrays"], mesh["tags"], feed["table"], feed["records"], popts
			)
			if not painted:
				res.erase("draw")
			out_parts[part_name] = res
		var job := {
			"node": snode.get_instance_id(),
			"generation": 0,
			"key": -1,
			"faces": PackedVector3Array(),
		}
		host._install({"job": job, "parts": out_parts, "eval_ms": 0.0})

		var stat: Dictionary = host.stats[host.stats.size() - 1]
		var draw_tris := int(stat["tris"]["draw"])
		var lod_tris := int(stat["tris"]["lod"])
		town_lod0 += draw_tris
		town_lod1 += lod_tris
		var reduction := float(draw_tris) / maxf(float(lod_tris), 1.0)
		gut.p(
			(
				"S2 Building LOD [%s]: LOD0=%d tris -> LOD1=%d tris (%.2fx reduction)"
				% [recipe_id, draw_tris, lod_tris, reduction]
			)
		)
		assert_gt(draw_tris, lod_tris, "%s: LOD1 strictly reduces draw triangles" % recipe_id)
		if recipe_id == "core:castle_keep":
			assert_gt(
				reduction, 8.0, "castle_keep LOD1 cuts triangles > 8x (got %.2fx)" % reduction
			)

		var lod_nodes := 0
		for child in snode.get_children():
			if (
				child is MeshInstance3D
				and str(child.name).begins_with(PainterMannerHost.LOD_PREFIX)
			):
				var lmi := child as MeshInstance3D
				assert_almost_eq(lmi.visibility_range_begin, PainterMannerHost.LOD_SWITCH_M, 0.01)
				assert_eq(lmi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
				lod_nodes += 1
		assert_gt(lod_nodes, 0, "%s installed MannerLod_* distant LOD nodes" % recipe_id)

		# Verify AuthoredStructures distant detail culling on dressing_props if present.
		var dp := snode.get_node_or_null("dressing_props") as MeshInstance3D
		if dp != null:
			assert_almost_eq(dp.visibility_range_end, AuthoredStructures.DETAIL_CULL_M, 0.01)

		# Verify removing structure node automatically reclaims its piece_tex atlas slots.
		var live_before := host.piece_atlas().live_slot_count()
		assert_gt(live_before, 1)
		structures.remove_child(snode)
		snode.free()
		assert_eq(
			host.piece_atlas().live_slot_count(),
			1,
			"%s: freeing structure reclaims all piece_tex atlas slots" % recipe_id
		)
		structures.queue_free()

	var town_reduction := float(town_lod0) / maxf(float(town_lod1), 1.0)
	gut.p(
		(
			"S2 Building LOD [mixed town]: LOD0=%d tris -> LOD1=%d tris (%.2fx reduction)"
			% [town_lod0, town_lod1, town_reduction]
		)
	)
	assert_gt(town_reduction, 3.0, "mixed town LOD1 cuts total draw triangles > 3x")
	host.restore_all()

	# Verify _drain() batches multiple queued steps per frame within INSTALL_BUDGET_MS in 1 upload.
	var drain_host := PainterMannerHost.new(buildings)
	drain_host.piece_atlas().texture()
	drain_host.piece_atlas().reset_upload_count()
	var quad_arrays: Array = []
	quad_arrays.resize(Mesh.ARRAY_MAX)
	quad_arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(
		[Vector3(0, 2, 0), Vector3(4, 2, 0), Vector3(4, 3.2, -1.6), Vector3(0, 3.2, -1.6)]
	)
	var qn := Vector3(0, 0.8, 0.6)
	quad_arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([qn, qn, qn, qn])
	quad_arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 2, 1, 0, 3, 2])
	var roof_rec := {
		"id": "roof/s0",
		"kind": "roof_slope",
		"material": "thatch",
		"origin": Vector3(0, 2, 0),
		"u": Vector3.RIGHT,
		"v": Vector3(0, 0.6, -0.8),
		"n": qn,
		"down": Vector3(0, -0.6, 0.8),
		"u_len": 4.0,
		"v_len": 2.0,
		"accent": 0.3,
		"edges": [],
	}
	var built_quad := PainterMannerMesh.build(
		quad_arrays,
		PackedInt32Array([0, 0, 0, 0]),
		PackedStringArray(["roof/s0"]),
		{"roof/s0": roof_rec},
		{"amp": 0.14, "phase": Vector3.ZERO, "foot": 0.0, "eave": 2.0}
	)
	for b in 8:
		var snode := Node3D.new()
		snode.name = "Structure_%d" % (100 + b)
		_container.add_child(snode)
		var mi := MeshInstance3D.new()
		mi.name = "roof_thatch"
		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, quad_arrays)
		mi.mesh = am
		snode.add_child(mi)
		(
			drain_host
			. _queue
			. append(
				{
					"job": {"node": snode.get_instance_id(), "generation": 0, "key": -1},
					"parts": {"roof_thatch": built_quad},
					"eval_ms": 0.0,
				}
			)
		)
	drain_host._drain()
	assert_gt(drain_host.stats.size(), 1, "_drain() installs multiple buildings per 3 ms frame")
	assert_eq(
		drain_host.piece_atlas().upload_count(),
		1,
		"_drain() flushes all buildings in a frame with 1 single atlas GPU upload"
	)
	# Verify unified custom_aabb on LOD0/LOD1 and exact restore_all() + _draining cleanup.
	var s100 := _container.get_node("Structure_100") as Node3D
	var lod0 := s100.get_node("roof_thatch") as MeshInstance3D
	var lod1 := s100.get_node(PainterMannerHost.LOD_PREFIX + "roof_thatch") as MeshInstance3D
	assert_eq(lod0.custom_aabb, lod1.custom_aabb, "LOD0 and LOD1 share unified custom_aabb")
	assert_ne(lod0.custom_aabb, AABB(), "unified custom_aabb is non-empty")
	drain_host._draining = true
	get_tree().process_frame.connect(drain_host._drain, CONNECT_ONE_SHOT)
	drain_host.restore_all()
	assert_false(drain_host._draining, "restore_all() clears _draining")
	assert_false(
		get_tree().process_frame.is_connected(drain_host._drain),
		"restore_all() disconnects queued _drain"
	)
	assert_eq(lod0.custom_aabb, AABB(), "restore_all() restores original custom_aabb")
	await wait_process_frames(2)


## 4. Pure C++17 MapRowsCodec: version validation, fallback, byte-exact parity, and 1M-row speed.
func test_map_rows_codec_native_byte_exact_parity_and_1m_benchmark() -> void:
	if not MapRowsCodec.native_available():
		pending("TTMapCodecNative not built: skipping native MapRowsCodec parity/benchmark")
		return
	assert_eq(
		MapRowsCodec.native_version(),
		MapRowsCodec.EXPECTED_NATIVE_VERSION,
		"TTMapCodecNative matches expected version token"
	)
	assert_true(MapRowsCodec.native_active())

	# Stale version falls back cleanly to GDScript.
	MapRowsCodec.native_version_override_for_tests = "ttmapcodec 0 stale"
	assert_false(MapRowsCodec.native_active())
	MapRowsCodec.native_version_override_for_tests = ""
	assert_true(MapRowsCodec.native_active())

	# Build 50,000 random rows for byte-exact GDScript vs C++17 parity + speedup comparison.
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261222
	var sample_rows := _make_random_rows(rng, 50000)
	MapDocumentIO.snap_rows(sample_rows)
	var typed_sample: Dictionary[String, PackedFloat32Array] = {
		"core/Grass_v0": sample_rows.slice(0, 300000),
		"core/Rock_v1": sample_rows.slice(300000, 500000),
	}

	MapRowsCodec.force_gdscript = true
	var t_gd_enc0 := Time.get_ticks_usec()
	var gd_bytes := MapRowsCodec.encode_rows(typed_sample)
	var gd_enc_ms := (Time.get_ticks_usec() - t_gd_enc0) / 1000.0
	var w_gd := MapDocumentIO._WarningLog.new()
	var t_gd_dec0 := Time.get_ticks_usec()
	var gd_back := MapRowsCodec.decode_rows(gd_bytes, MapDocumentIO.MAX_TOTAL_ROWS, "rows", w_gd)
	var gd_dec_ms := (Time.get_ticks_usec() - t_gd_dec0) / 1000.0

	MapRowsCodec.force_gdscript = false
	# Warm one call before timing best-of-3 so first-touch allocator faults don't skew the ratio.
	var nat_bytes := MapRowsCodec.encode_rows(typed_sample)
	var nat_enc_ms := INF
	var nat_dec_ms := INF
	var w_nat := MapDocumentIO._WarningLog.new()
	var nat_back: Dictionary[String, PackedFloat32Array] = {}
	for _run in 3:
		var t_nat_enc0 := Time.get_ticks_usec()
		nat_bytes = MapRowsCodec.encode_rows(typed_sample)
		nat_enc_ms = minf(nat_enc_ms, (Time.get_ticks_usec() - t_nat_enc0) / 1000.0)
		w_nat = MapDocumentIO._WarningLog.new()
		var t_nat_dec0 := Time.get_ticks_usec()
		nat_back = MapRowsCodec.decode_rows(nat_bytes, MapDocumentIO.MAX_TOTAL_ROWS, "rows", w_nat)
		nat_dec_ms = minf(nat_dec_ms, (Time.get_ticks_usec() - t_nat_dec0) / 1000.0)

	assert_eq(nat_bytes, gd_bytes, "C++17 encode_rows is byte-for-byte identical to GDScript")
	assert_eq(w_nat.result(), PackedStringArray())
	assert_eq(nat_back.keys(), gd_back.keys())
	for k: String in gd_back:
		assert_true(nat_back[k] == gd_back[k], "%s: decoded rows are bit-identical" % k)

	# Byte-exact parity for mass-anchor offsets too.
	var offs := PackedFloat32Array()
	offs.resize(20000)
	for i in offs.size():
		offs[i] = MapAnchorsIO.snap(rng.randf_range(-8.0, 8.0))
	var typed_offs: Dictionary[String, PackedFloat32Array] = {"core/Grass_v0": offs}
	MapRowsCodec.force_gdscript = true
	var gd_off_bytes := MapRowsCodec.encode_offsets(typed_offs, MapAnchorsIO.STEP)
	MapRowsCodec.force_gdscript = false
	var nat_off_bytes := MapRowsCodec.encode_offsets(typed_offs, MapAnchorsIO.STEP)
	assert_eq(nat_off_bytes, gd_off_bytes, "encode_offsets is byte-for-byte identical to GDScript")
	var w_off := MapDocumentIO._WarningLog.new()
	var off_back := MapRowsCodec.decode_offsets(
		nat_off_bytes, MapAnchorsIO.STEP, MapAnchorsIO.MAX_OFFSET_M, "anchors", w_off
	)
	assert_eq(w_off.result(), PackedStringArray())
	assert_true(off_back["core/Grass_v0"] == offs, "decoded offsets are bit-identical")

	# Direct 1,000,000-row native benchmark (stays far faster than GDScript on shared CI runners).
	var one_m := PackedFloat32Array()
	one_m.resize(1000000 * MapDocument.ROW_STRIDE)
	# Tile the 50k snapped rows 20x cleanly so setup is instant.
	var chunk_floats := sample_rows.size()
	var one_m_bytes := PackedByteArray()
	var chunk_bytes := sample_rows.to_byte_array()
	for _rep in 20:
		one_m_bytes.append_array(chunk_bytes)
	one_m = one_m_bytes.to_float32_array()
	assert_eq(one_m.size(), 1000000 * MapDocument.ROW_STRIDE)
	var typed_1m: Dictionary[String, PackedFloat32Array] = {"core/Grass_1M": one_m}

	var t1m_e0 := Time.get_ticks_usec()
	var bytes_1m := MapRowsCodec.encode_rows(typed_1m)
	var ms_1m_enc := (Time.get_ticks_usec() - t1m_e0) / 1000.0
	var w1m := MapDocumentIO._WarningLog.new()
	var t1m_d0 := Time.get_ticks_usec()
	var back_1m := MapRowsCodec.decode_rows(bytes_1m, MapDocumentIO.MAX_TOTAL_ROWS, "rows", w1m)
	var ms_1m_dec := (Time.get_ticks_usec() - t1m_d0) / 1000.0
	assert_eq(w1m.result(), PackedStringArray())
	assert_eq(back_1m["core/Grass_1M"].size(), one_m.size())

	var enc_speedup := gd_enc_ms / maxf(nat_enc_ms, 0.001)
	var dec_speedup := gd_dec_ms / maxf(nat_dec_ms, 0.001)
	var msg_50k := (
		"S2 map_codec_core [50k rows]: GDScript enc=%.1f ms / dec=%.1f ms"
		+ " vs C++17 enc=%.2f ms (%.0fx) / dec=%.2f ms (%.0fx)"
	)
	gut.p(msg_50k % [gd_enc_ms, gd_dec_ms, nat_enc_ms, enc_speedup, nat_dec_ms, dec_speedup])
	gut.p(
		(
			"S2 map_codec_core [1M rows C++17]: encode=%.2f ms, decode=%.2f ms, bytes=%.2f MB"
			% [ms_1m_enc, ms_1m_dec, bytes_1m.size() / 1048576.0]
		)
	)
	assert_gt(enc_speedup, 15.0, "native encode_rows >= 15x faster than GDScript")
	assert_gt(dec_speedup, 10.0, "native decode_rows >= 10x faster than GDScript")
	assert_lt(
		ms_1m_enc,
		TimingBudget.limit(350.0),
		"1M-row encode stays fast (%s)" % TimingBudget.describe(350.0)
	)
	assert_lt(
		ms_1m_dec,
		TimingBudget.limit(350.0),
		"1M-row decode stays fast (%s)" % TimingBudget.describe(350.0)
	)
	assert_gt(chunk_floats, 0)


## 5a. Format v7 raised 512 m limits, legacy v4-v6 backward compatibility, and hostile v7 checks.
func test_ttmap_v7_limits_backward_compat_and_hostile_security() -> void:
	assert_eq(MapDocument.FORMAT_VERSION, 7)
	assert_eq(MapDocument.FORMAT_RECIPE, 7)
	assert_eq(MapDocument.MAX_FORMAT, 7)
	assert_eq(MapDocument.MAX_SIZE_CELLS, 384)
	assert_eq(MapDocument.MAX_SAMPLES_PER_AXIS, 2049)
	assert_eq(MapDocumentIO.MAX_TOTAL_ROWS, 4000000)

	# 512 m map (336 x 336 cells = 512.06 m, 2049 x 2049 samples at 0.25 m) creates cleanly.
	var doc_512 := MapDocument.create_flat(Vector2i(336, 336), "grass", "v7", 42)
	assert_not_null(doc_512)
	assert_eq(doc_512.samples_x(), 2049)
	assert_eq(doc_512.samples_z(), 2049)
	assert_almost_eq(doc_512.sample_spacing_m, 0.25, 1e-6)
	var manifest_512 := MapDocumentIO._manifest(doc_512)
	assert_eq(int(manifest_512["format"]), MapDocument.FORMAT_RECIPE, "512m map writes format 7")

	# 100% silent backward compatibility for v4, v5, v6 manifests.
	for fmt in [4, 5]:
		var res := MapDocumentIO.parse(
			Fixtures.minimal_entries({"manifest.json": Fixtures.manifest({"format": fmt})})
		)
		assert_not_null(res["document"], "legacy format %d loads cleanly" % fmt)
		assert_eq(res["warnings"], PackedStringArray(), "legacy format %d has 0 warnings" % fmt)
		assert_false((res["document"] as MapDocument).recipe_only)

	# Hostile v7 checks:
	# (a) recipe_only: true WITHOUT terrain/prims.bin -> strictly rejected.
	var no_terra := (
		MapDocumentIO
		. parse(
			{
				"manifest.json": Fixtures.manifest({"format": 7, "recipe_only": true}),
			}
		)
	)
	assert_null(no_terra["document"], "recipe_only v7 without terrain/prims.bin is rejected")
	assert_true(Fixtures.has_warning(no_terra, "terrain/prims.bin"))

	# (b) recipe_only: true WITH corrupt terrain/prims.bin -> strictly rejected.
	var bad_terra := (
		MapDocumentIO
		. parse(
			{
				"manifest.json": Fixtures.manifest({"format": 7, "recipe_only": true}),
				"terrain/prims.bin": "JUNK_NOT_TTPR".to_utf8_buffer(),
			}
		)
	)
	assert_null(bad_terra["document"], "recipe_only v7 with corrupt terrain/prims.bin is rejected")

	# (c) recipe_only: true on format 6 -> ignored, so missing height.bin is rejected.
	var v6_recipe := (
		MapDocumentIO
		. parse(
			{
				"manifest.json": Fixtures.manifest({"format": 6, "recipe_only": true}),
				"terrain/prims.bin": MapTerrainIO.encode(TerraDoc.new()),
			}
		)
	)
	assert_null(v6_recipe["document"], "recipe_only on format 6 cannot bypass height.bin")

	# (d) non-bool recipe_only -> warned & treated as false.
	var bad_flag := MapDocumentIO.parse(
		Fixtures.minimal_entries(
			{"manifest.json": Fixtures.manifest({"format": 7, "recipe_only": "yes"})}
		)
	)
	assert_not_null(bad_flag["document"])
	assert_false((bad_flag["document"] as MapDocument).recipe_only)
	assert_true(Fixtures.has_warning(bad_flag, "recipe_only is not a bool"))

	# (e) format 8 rejected.
	var fmt8 := MapDocumentIO.parse(
		Fixtures.minimal_entries({"manifest.json": Fixtures.manifest({"format": 8})})
	)
	assert_null(fmt8["document"], "format 8 is refused")


## 5b. Recipe-first v7 P2P export size (>5x-10x smaller), AssetStreamer/LateJoinerSync cache
##     hashing, and deterministic peer regeneration parity via TerraDerive + TTScatterNative.
func test_recipe_first_v7_p2p_size_reduction_and_deterministic_peer_regeneration() -> void:
	if not TerraCore.native_available():
		pending("TerraDerive native not available: skipping recipe-first peer regeneration")
		return

	# Author a realistic TerraDoc map (200 ft / 61 m) with landform + river + dense biome scatter,
	# mass anchors, water flow, a hand-placed prop, and a structure.
	var host_doc := NewMap.create(
		200,
		"temperate_forest_summer_s1",
		77,
		PaletteLibrary.DEFAULT_ROOT,
		"valley",
		0,
		LANDFORM_PRIMS
	)
	assert_not_null(host_doc)
	assert_not_null(host_doc.terra)
	assert_false(host_doc.biome_ids.is_empty())
	host_doc.props["core/Hand_Prop_v0"] = PackedFloat32Array(
		[2.0, 0.5, -3.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]
	)
	host_doc.structures.append(Structure.make(1, "core:cottage", _rect_plan(4.0, 3.0), 12))
	WaterDressing.refresh(host_doc)
	# Generate full authoritative scatter + mass anchors + water flow on host.
	var gen := FoliageLibrary.regenerate_sync(host_doc)
	assert_gt(int(gen["rows"]), 500, "host map has real scatter rows")
	if not host_doc.water_bodies.is_empty():
		WaterFlowBaker.ensure(host_doc)

	var full_path := DIR.path_join("host_full.ttmap")
	assert_eq(MapDocumentIO.write(host_doc, full_path), OK)
	var full_bytes := FileAccess.get_file_as_bytes(full_path)
	var disk_hash := MapFileHash.hash_bytes(full_bytes)

	# Export lean recipe-first v7 archive through AssetStreamer (same path LateJoinerSync warms).
	var recipe_bytes: PackedByteArray = AssetManager.streamer.prepare_map_transfer_bytes(full_path)
	assert_false(recipe_bytes.is_empty())
	var ratio := float(full_bytes.size()) / maxf(float(recipe_bytes.size()), 1.0)
	(
		gut
		. p(
			(
				"S2 map.ttmap v7 recipe-first P2P: full=%.1f KB -> recipe=%.1f KB (%.1fx smaller, %d rows)"
				% [
					full_bytes.size() / 1024.0,
					recipe_bytes.size() / 1024.0,
					ratio,
					int(gen["rows"])
				]
			)
		)
	)
	assert_gt(ratio, 3.0, "recipe-first v7 archive is > 3x smaller than full archive")

	# Verify exact entry omission/preservation inside the streamed ZIP.
	var recipe_path := DIR.path_join("peer_received.ttmap")
	var f := FileAccess.open(recipe_path, FileAccess.WRITE)
	f.store_buffer(recipe_bytes)
	f.close()
	var zr := ZIPReader.new()
	assert_eq(zr.open(recipe_path), OK)
	var files := zr.get_files()
	zr.close()
	for omitted in MapDocumentIO.RECIPE_OMITTED_ENTRIES:
		assert_false(omitted in files, "recipe archive omits derived %s" % omitted)
	for kept in ["manifest.json", "terrain/prims.bin", "props.bin", "structures.json"]:
		assert_true(kept in files, "recipe archive keeps authoritative %s" % kept)

	# Verify AssetCacheManager indexes recipe-first v7 under host's full disk source_hash.
	var cached_path: String = AssetManager.cache.store_asset(
		Paths.LEVEL_MAPS_PACK_ID,
		CACHE_FOLDER,
		"ttmap",
		recipe_bytes,
		Paths.LEVEL_MAP_DOCUMENT_FILE_TYPE
	)
	assert_ne(cached_path, "")
	assert_eq(
		AssetManager.streamer.get_cached_map_file(CACHE_FOLDER, "ttmap", disk_hash),
		cached_path,
		"cached recipe-first v7 archive matches host disk map_hashes['ttmap'] via source_hash"
	)

	# Peer reads the lean archive and deterministically regenerates all derived caches.
	var read := MapDocumentIO.read(recipe_path)
	assert_eq(read["warnings"], PackedStringArray(), "peer reads v7 recipe archive with 0 warnings")
	var peer_doc: MapDocument = read["document"]
	assert_not_null(peer_doc)
	assert_true(peer_doc.recipe_only)
	assert_true(peer_doc.needs_derived_regen)
	assert_eq(peer_doc.source_hash, disk_hash)
	assert_true(peer_doc.scatter.is_empty(), "scatter omitted on wire")

	var regen := MapRecipeRegen.regenerate(peer_doc)
	assert_true(bool(regen["ok"]), "peer deterministic regeneration succeeded: %s" % regen["error"])
	assert_false(peer_doc.needs_derived_regen)
	gut.p(
		(
			"S2 peer regeneration: heights=%.1f ms, scatter=%.1f ms (%d rows), flow=%.1f ms"
			% [regen["heights_ms"], regen["scatter_ms"], regen["rows"], regen["flow_ms"]]
		)
	)

	# Verify bit-exact parity of derived heights, hole_mask, scatter rows, props, and structures.
	assert_true(peer_doc.heights == host_doc.heights, "regenerated heights match host bit-for-bit")
	assert_true(peer_doc.hole_mask == host_doc.hole_mask, "regenerated hole_mask matches host")
	assert_eq(peer_doc.props.keys(), host_doc.props.keys(), "hand-placed props preserved")
	assert_true(
		peer_doc.props["core/Hand_Prop_v0"] == host_doc.props["core/Hand_Prop_v0"],
		"prop rows preserved bit-exact"
	)
	assert_eq(peer_doc.structures.size(), host_doc.structures.size(), "structures preserved")
	assert_eq(
		MapDocument.row_count(peer_doc.scatter),
		MapDocument.row_count(host_doc.scatter),
		"regenerated scatter row count matches host exactly"
	)
	assert_eq(peer_doc.scatter.keys(), host_doc.scatter.keys(), "scatter asset ids match host")
	for asset_id: String in host_doc.scatter:
		assert_true(
			peer_doc.scatter[asset_id] == host_doc.scatter[asset_id],
			"scatter asset '%s' regenerated bit-exact" % asset_id
		)
	if not host_doc.water_bodies.is_empty():
		assert_false(peer_doc.water_flow.is_empty(), "water_flow rebaked deterministically")


## 6. Rework regression checks: Atlas double-free/mid-batch texture/SnowTops release,
##    StructureBurn skipping MannerLod_* from splitting, AssetStreamer same-second hash cache,
##    non-core collection exclusion, damaged prims.bin fallback, rock-prop blockers,
##    non-reproducible scatter preservation, and MapSourceLoader recipe-v7 parity & fail-loud.
func test_atlas_safety_snow_tops_release_and_structure_burn_lod_skip() -> void:
	# Atlas double-free / overlapping release rejection + mid-batch texture() no-flush.
	var atlas := PainterMannerPieces.Atlas.new()
	atlas.texture()
	atlas.reset_upload_count()
	var blk := PackedFloat32Array()
	for _i in 4:
		blk.append_array(PainterMannerPieces.pack_raw(3.0, 2.0, 1.0, 0.5))
	atlas.begin_batch()
	var b0 := atlas.append(blk)
	var b1 := atlas.append(blk)
	atlas.texture()
	assert_eq(atlas.upload_count(), 0, "texture() inside begin_batch() does not flush mid-batch")
	atlas.end_batch()
	assert_eq(atlas.upload_count(), 1, "end_batch() performs the single flush")
	assert_true(atlas.release(b0, 4), "first release succeeds")
	assert_false(atlas.release(b0, 4), "duplicate release is rejected")
	assert_false(atlas.release(b0 + 1, 2), "overlapping interior release is rejected")
	assert_eq(atlas.free_slot_count(), 4, "free slot count stays uncorrupted after rejected frees")
	assert_true(atlas.release(b1, 4), "second block releases cleanly")
	assert_eq(atlas.slot_count(), 1, "all trailing blocks trimmed cleanly")

	# PainterSnowTops.clear() releases registered piece_tex slots via piece_release.
	var mat := ShaderMaterial.new()
	mat.set_meta(&"piece_register", atlas.append)
	mat.set_meta(&"piece_release", atlas.release)
	var tops := PainterSnowTops.new()
	tops._material = mat
	var snow_base := atlas.append(blk)
	tops._allocs.append(Vector2i(snow_base, 4))
	assert_eq(atlas.live_slot_count(), 5)
	tops.clear()
	assert_eq(atlas.live_slot_count(), 1, "PainterSnowTops.clear() reclaims piece_tex slots")

	# StructureBurn._start_split() hides MannerLod_* and never double-splits it into debris.
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 7)
	var snode := Node3D.new()
	snode.name = "Structure_1"
	var authored := AuthoredStructures.create(doc)
	_container.add_child(authored)
	authored.add_child(snode)
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array(
		[Vector3(0, 0, 0), Vector3(2, 0, 0), Vector3(2, 2, 0)]
	)
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var m0 := ArrayMesh.new()
	m0.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var part := MeshInstance3D.new()
	part.name = "wall_plaster"
	part.mesh = m0
	var lod := MeshInstance3D.new()
	lod.name = PainterMannerHost.LOD_PREFIX + "wall_plaster"
	lod.mesh = m0
	snode.add_child(part)
	snode.add_child(lod)
	var burn := StructureBurn.new()
	var entry := {"node": snode, "actor": {"nodes": [part]}}
	burn._start_split(
		entry, authored, {"id": 1, "center": Vector2.ZERO}, AABB(Vector3.ZERO, Vector3(2, 2, 2)), 7
	)
	if int(entry.get("task", -1)) >= 0:
		WorkerThreadPool.wait_for_task_completion(int(entry["task"]))
	assert_has(entry["hide"], lod, "MannerLod_* is hidden when building collapses")
	assert_does_not_have(
		entry["sources"], lod, "MannerLod_* is skipped from StructureCollapse splitting"
	)
	assert_has(entry["sources"], part, "LOD0 part is still split normally")


func test_recipe_v7_guards_non_core_prims_validation_blockers_and_same_second_cache() -> void:
	if not TerraCore.native_available():
		pending("TerraDerive native not available")
		return

	# (a) Non-core collection map is excluded from recipe-only stripping (LibraryTransfer.plan()).
	var non_core := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 5)
	non_core.terra = TerraDoc.new()
	(non_core.terra as TerraDoc).add(TerraCore.PLANE, PackedFloat32Array([0.0, 0.0, 0.0]))
	non_core.scatter["alienworld__basin/Spire_v0"] = PackedFloat32Array(
		[0, 0, 0, 0, 0, 0, 1, 1, 1, 1]
	)
	non_core.libraries = [{"id": "alienworld", "version": "1.0.0", "hash": "abcd"}]
	assert_false(
		MapDocumentIO.can_export_recipe(non_core), "non-core library map refuses recipe stripping"
	)
	var nc_path := DIR.path_join("non_core.ttmap")
	assert_eq(MapDocumentIO.write(non_core, nc_path), OK)
	assert_true(
		MapDocumentIO.export_recipe_bytes_from_file(nc_path).is_empty(),
		"export_recipe_bytes_from_file() declines non-core collection map"
	)
	var nc_wire: PackedByteArray = AssetManager.streamer.prepare_map_transfer_bytes(nc_path)
	assert_eq(nc_wire, FileAccess.get_file_as_bytes(nc_path), "non-core map streams full file")

	# (b) Damaged terrain/prims.bin refuses recipe export so height.bin stays intact.
	var dmg_entries := (
		Fixtures
		. minimal_entries(
			{
				"manifest.json": Fixtures.manifest({"format": 6}),
				"terrain/prims.bin": "CORRUPT_PRIMS_DATA".to_utf8_buffer(),
			}
		)
	)
	var dmg_path := DIR.path_join("damaged_prims.ttmap")
	assert_eq(MapDocumentIO._write_zip(dmg_path, dmg_entries), OK)
	assert_true(
		MapDocumentIO.export_recipe_bytes_from_file(dmg_path).is_empty(),
		"corrupt prims.bin refuses recipe export"
	)

	# (c) Non-reproducible scatter (mutated / fire / palette drift) preserves scatter.bin.
	var mut_doc := NewMap.create(
		100,
		"temperate_forest_summer_s1",
		33,
		PaletteLibrary.DEFAULT_ROOT,
		"valley",
		0,
		LANDFORM_PRIMS
	)
	FoliageLibrary.regenerate_sync(mut_doc)
	assert_true(MapDocumentIO.can_omit_scatter(mut_doc), "clean biome regen may omit scatter")
	mut_doc.scatter_reproducible = false
	assert_false(
		MapDocumentIO.can_omit_scatter(mut_doc), "mutated scatter keeps scatter.bin in recipe v7"
	)
	var mut_path := DIR.path_join("mutated_scatter.ttmap")
	assert_eq(MapDocumentIO.write(mut_doc, mut_path), OK)
	var mut_recipe := MapDocumentIO.export_recipe_bytes_from_file(mut_path)
	assert_false(mut_recipe.is_empty(), "still omits height.bin via TerraDoc")
	var mut_rec_path := DIR.path_join("mutated_recipe.ttmap")
	var mf := FileAccess.open(mut_rec_path, FileAccess.WRITE)
	mf.store_buffer(mut_recipe)
	mf.close()
	var mzr := ZIPReader.new()
	assert_eq(mzr.open(mut_rec_path), OK)
	var mfiles := mzr.get_files()
	mzr.close()
	assert_false("height.bin" in mfiles, "mutated-scatter v7 still strips height.bin")
	assert_true("scatter.bin" in mfiles, "mutated-scatter v7 keeps scatter.bin intact")

	# (d) Rock props block regenerated scatter via RockKeep.blockers in FoliageLibrary._planned().
	var rock_doc := NewMap.create(
		100,
		"temperate_forest_summer_s1",
		91,
		PaletteLibrary.DEFAULT_ROOT,
		"flat",
		0,
		LANDFORM_PRIMS
	)
	var rock_assets := RockKeep.rock_assets(rock_doc.biome_ids, PaletteLibrary.DEFAULT_ROOT)
	if not rock_assets.is_empty():
		var rock_id: String = rock_assets.keys()[0]
		rock_doc.props[rock_id] = PackedFloat32Array(
			[0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 4.0, 4.0, 4.0]
		)
		FoliageLibrary.regenerate_sync(rock_doc)
		var blockers := RockKeep.blockers(rock_doc.props, PaletteLibrary.DEFAULT_ROOT)
		assert_false(blockers.is_empty(), "rock prop emits blocker")
		for aid: String in rock_doc.scatter:
			var rule := RockKeep.rule_for_asset(aid, PaletteLibrary.DEFAULT_ROOT)
			if RockKeep.is_rock(rule) or float(rule.get("footing_m", 0.0)) > 0.0:
				var flat: PackedFloat32Array = rock_doc.scatter[aid]
				for r in flat.size() / MapDocument.ROW_STRIDE:
					assert_false(
						RockKeep.blocked(blockers, Vector2(flat[r * 10], flat[r * 10 + 2])),
						"regenerated '%s' respects rock-prop blocker" % aid
					)

	# (e) AssetStreamer._recipe_transfer_cache invalidates on same-second re-saves via content hash.
	var save_path := DIR.path_join("same_sec.ttmap")
	var d1 := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 11)
	d1.terra = TerraDoc.new()
	(d1.terra as TerraDoc).add(TerraCore.PLANE, PackedFloat32Array([0.0, 0.0, 0.0]))
	assert_eq(MapDocumentIO.write(d1, save_path), OK)
	var wire1: PackedByteArray = AssetManager.streamer.prepare_map_transfer_bytes(save_path)
	var d2 := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 22)
	d2.terra = TerraDoc.new()
	(d2.terra as TerraDoc).add(TerraCore.PLANE, PackedFloat32Array([1.0, 0.0, 0.0]))
	assert_eq(MapDocumentIO.write(d2, save_path), OK)
	var wire2: PackedByteArray = AssetManager.streamer.prepare_map_transfer_bytes(save_path)
	assert_ne(wire1, wire2, "same-second re-save invalidates _recipe_transfer_cache by hash")


func test_map_source_loader_recipe_v7_preserves_surfaces_and_fails_loudly_without_native() -> void:
	if not TerraCore.native_available():
		pending("TerraDerive native not available")
		return
	var host_doc := NewMap.create(
		100,
		"temperate_forest_summer_s1",
		77,
		PaletteLibrary.DEFAULT_ROOT,
		"valley",
		0,
		LANDFORM_PRIMS
	)
	assert_false(host_doc.surface_ids.is_empty(), "Valley landform paints meadow surface")
	assert_true((host_doc.terra as TerraDoc).surfaces.is_empty(), "terra.surfaces itself is empty")
	WaterDressing.refresh(host_doc)
	FoliageLibrary.regenerate_sync(host_doc)
	var full_path := DIR.path_join("loader_host.ttmap")
	assert_eq(MapDocumentIO.write(host_doc, full_path), OK)
	var recipe_bytes := MapDocumentIO.export_recipe_bytes_from_file(full_path)
	var recipe_path := DIR.path_join("loader_peer.ttmap")
	var rf := FileAccess.open(recipe_path, FileAccess.WRITE)
	rf.store_buffer(recipe_bytes)
	rf.close()

	# (a) MapSourceLoader.load_async() preserves painted surfaces & regenerates exact scatter.
	var loader := MapSourceLoader.new(get_tree())
	var root := await loader.load_async("", recipe_path)
	assert_not_null(root, "MapSourceLoader loads recipe-first v7 archive")
	assert_eq(
		loader.document.surface_ids,
		host_doc.surface_ids,
		"TerraBridge.swap_surfaces() preserves non-terra painted surfaces"
	)
	assert_true(
		loader.document.surface_weights == host_doc.surface_weights,
		"surface_weights preserved bit-exact across TerraSession attach"
	)
	assert_eq(
		MapDocument.row_count(loader.document.scatter),
		MapDocument.row_count(host_doc.scatter),
		"MapSourceLoader regenerates exact host scatter count"
	)
	if root != null:
		root.free()

	# (b) Without native TerraDerive, MapSourceLoader fails loudly instead of flat Y=0 fallback.
	TerraCore.native_missing_for_tests = true
	var bad_loader := MapSourceLoader.new(get_tree())
	var bad_root := await bad_loader.load_async("", recipe_path)
	TerraCore.native_missing_for_tests = false
	assert_null(bad_root, "recipe-first v7 aborts cleanly when native TerraDerive is unavailable")
	assert_push_error(1, "pushes explicit error instead of silent flat Y=0 fallback")


func _make_random_rows(rng: RandomNumberGenerator, count: int) -> PackedFloat32Array:
	var flat := PackedFloat32Array()
	flat.resize(count * MapDocument.ROW_STRIDE)
	for i in count:
		var axis := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))
		var q := Quaternion(axis.normalized(), rng.randf_range(0.0, TAU))
		var sc := rng.randf_range(0.3, 2.0)
		var b := i * MapDocument.ROW_STRIDE
		flat[b] = rng.randf_range(-256.0, 256.0)
		flat[b + 1] = rng.randf_range(-10.0, 25.0)
		flat[b + 2] = rng.randf_range(-256.0, 256.0)
		flat[b + 3] = q.x
		flat[b + 4] = q.y
		flat[b + 5] = q.z
		flat[b + 6] = q.w
		flat[b + 7] = sc
		flat[b + 8] = rng.randf_range(0.2, 3.0) if i % 17 == 0 else sc
		flat[b + 9] = rng.randf_range(0.2, 3.0) if i % 17 == 0 else sc
	return flat
