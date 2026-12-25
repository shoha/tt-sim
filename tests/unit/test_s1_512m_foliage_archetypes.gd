extends GutTest

## S1 512 m Foliage Scaling verification suite:
## 1. Bounded Tree Archetype Pool (<= 16 archetypes/species, FORMAT_RGBAF mass_tex <= 16 MB flat
##    at 5,000-10,000 trees, per-instance yaw/scale/lean/tint preserved).
## 2. Pure C++17 tree_tables_core / TTTreeTablesNative exact parity, < 5 ms @ 5,000 trees,
##    version() validation & fallback, and zero synchronous main-thread _build_now() on _tree_cap
##    growth.
## 3. Adaptive 20-30 m render MultiMesh chunks on large maps >= 160 m (keeping 10 m regen intact),
##    64 m frustum-cullable PainterTreeImpostor cells, single settled rebuild (not O(N^2)), and
##    FoliageDensityController speedup.
## 4. Compact ScatterMass parallel PackedFloat32Array (dx, dz) storage per (cell, asset) parity.
## 5. ForestFall, FireSweep, ToppleMode, and ScatterHide compatibility.

const OAK := "temperate_forest_summer_s1/Tree_Oak_v0"
const SPRUCE := "boreal_taiga_summer_s1/Tree_Spruce_v0"
const BIRCH := "birch_woodland_summer_s1/Tree_Birch_v0"
const BUSH := "temperate_forest_summer_s1/Bush_Bush_v0_temperate_forest"
const GRASS := "temperate_forest_summer_s1/Grass_Grass_v0_temperate_forest"
const BOULDER := "temperate_forest_summer_s1/Rock_Boulder_summer_08_temperate_forest"
const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}

var _container: Node3D = null
var _map: Node3D = null


func before_each() -> void:
	PainterSheet.clear_cache()
	PainterTreeImpostor.clear_cache()
	PainterTreeArchetypes.clear_cache()
	_container = Node3D.new()
	add_child_autofree(_container)
	_map = Node3D.new()
	_map.name = "LevelMap"
	_container.add_child(_map)


func after_each() -> void:
	PainterTreeTablesNative.force_gdscript = false
	PainterTreeTablesNative.version_override_for_tests = ""
	FoliageDensityController.fraction = 1.0


static func _make_rows(
	points: Array, scale_base: float = 1.0, spread: float = 0.0
) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(points.size() * MapDocument.ROW_STRIDE)
	for i in points.size():
		var p: Vector2 = points[i]
		var s := scale_base + (float(i % 7) - 3.0) * spread
		var b := i * MapDocument.ROW_STRIDE
		out[b] = p.x
		out[b + 1] = 0.0
		out[b + 2] = p.y
		out[b + 6] = 1.0
		out[b + 7] = s
		out[b + 8] = s
		out[b + 9] = s
	return out


static func _synthetic_impostor_record(species: String, bare: bool = false) -> Dictionary:
	var px := PainterTreeImpostorBake.ATLAS_PX
	return {
		"species": species,
		"bare": bare,
		"atlas_a": Image.create(px, px, false, Image.FORMAT_RGBA8),
		"atlas_b": Image.create(px, px, false, Image.FORMAT_RGBA8),
		"aabb": AABB(Vector3(-3, 0, -3), Vector3(6, 10, 6)),
		"center": Vector3(0, 5, 0),
		"radius": 6.5,
		"bake_ms": 1.0,
	}


static func _doc_512m() -> MapDocument:
	var doc := MapDocument.new()
	doc.size_cells = Vector2i(336, 336)
	return doc


func _scatter(extent_m: float = 96.0) -> AuthoredScatter:
	var scatter := AuthoredScatter.create()
	scatter.grow_seconds = 0.0
	scatter.configure_for_extent(extent_m)
	_map.add_child(scatter)
	return scatter


## 1. Bounded Tree Archetype Pool: 5,000+ trees quantize into <= 16 archetypes per species,
##    mass_tex remains FORMAT_RGBAF and <= 16 MB flat, and instances keep distinct transforms/tint.
func test_archetype_pool_bounds_mass_tex_rgbaf_vram_and_preserves_instance_variation() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 202612
	var oak_pts: Array = []
	var spruce_pts: Array = []
	for i in 2500:
		oak_pts.append(Vector2(rng.randf_range(-240.0, 240.0), rng.randf_range(-240.0, 240.0)))
		spruce_pts.append(Vector2(rng.randf_range(-240.0, 240.0), rng.randf_range(-240.0, 240.0)))
	var doc := _doc_512m()
	assert_gt(doc.extent_m().x, 500.0, "512 m document")

	var scatter := _scatter(512.0)
	(
		scatter
		. build_all(
			{
				OAK: _make_rows(oak_pts, 1.0, 0.12),
				SPRUCE: _make_rows(spruce_pts, 1.0, 0.12),
			}
		)
	)
	var trees := PainterTrees.new()
	trees.paint(_map, [scatter], doc, STATE)
	trees.complete()

	assert_eq(trees.trees.size(), 5000, "all 5,000 trees installed")
	assert_lte(
		trees.archetype_count(),
		PainterTreeArchetypes.MAX_ARCHETYPES_PER_SPECIES * 2,
		"at most 16 archetypes per species across 5,000 trees"
	)
	assert_lte(
		trees.mass_tex_vram_mb(),
		16.0,
		(
			"mass_tex VRAM stays <= 16 MB flat at 5,000 trees (measured %.1f MB)"
			% trees.mass_tex_vram_mb()
		)
	)
	var img0: Image = trees.call("_layer_image", 0)
	assert_eq(img0.get_format(), Image.FORMAT_RGBAF, "mass_tex MUST stay FORMAT_RGBAF")

	# Two instances sharing one archetype keep distinct yaw/scale/lean Basis and tree_tex rows.
	var by_arch := {}
	var verified_variation := false
	for key: Vector3i in trees.trees:
		var t: Dictionary = trees.trees[key]
		var ak: String = t["arch_key"]
		if by_arch.has(ak):
			var other: Dictionary = by_arch[ak]
			assert_true(is_same(t["d"], other["d"]), "instances share packed archetype dict")
			assert_ne(t["row"], other["row"], "each instance owns its own tree_tex row")
			if (t["basis"] as Basis) != (other["basis"] as Basis):
				verified_variation = true
				break
		else:
			by_arch[ak] = t
	assert_true(verified_variation, "shared-archetype instances preserve distinct yaw/scale/lean")
	gut.p(
		(
			"S1 5k trees: arches=%d mass_tex=%.1fMB(RGBAF) cells=%d(%.0fm)"
			% [
				trees.archetype_count(),
				trees.mass_tex_vram_mb(),
				trees.cells.size(),
				trees.cell_size_m()
			]
		)
	)
	trees.release()


## 2a. C++17 tree_tables_core / TTTreeTablesNative: exact parity vs GDScript, < 5 ms @ 5,000 trees,
##     and clean version-mismatch fallback.
func test_native_tree_tables_parity_speed_and_version_fallback() -> void:
	if not PainterTreeTablesNative.available():
		pending("native library not built")
		return
	assert_eq(
		PainterTreeTablesNative.version(),
		PainterTreeTablesNative.EXPECTED_VERSION,
		"native TTTreeTablesNative matches expected version"
	)

	var oak_pack := (
		PainterTreeArchetypes
		. grow_and_pack(
			{
				"species": "oak",
				"bush": false,
				"cx": {"age": 0.76, "openness": 0.28},
				"box": {},
				"arch_seed": 11,
			}
		)
	)
	var bush_pack := (
		PainterTreeArchetypes
		. grow_and_pack(
			{
				"species": "bush",
				"bush": true,
				"cx": {},
				"box": {"c": 0.6, "r": Vector3(0.65, 0.58, 0.65)},
				"arch_seed": 23,
			}
		)
	)

	# Build a mixed parity set (regular grid ties + random oaks, spruces, bushes, non-identity Basis).
	var small := {}
	var row := 0
	for gz in 5:
		for gx in 5:
			var p := Vector3(float(gx) * 3.0, 0.0, float(gz) * 3.0)
			var k := PainterTreeSpecies.key_of(p)
			var sp := "spruce" if ((gx + gz) % 2 == 0) else "oak"
			small[k] = {
				"row": row,
				"d": oak_pack,
				"pos": p,
				"basis":
				Basis.from_euler(Vector3(0.02, float(row) * 0.7, -0.02)).scaled(Vector3.ONE * 1.05),
				"species": sp,
				"bush": false,
				"seed": PainterTreeSpecies.seed_of(k),
			}
			row += 1
	var rng := RandomNumberGenerator.new()
	rng.seed = 998877
	for i in 220:
		var p := Vector3(
			rng.randf_range(-40.0, 40.0), rng.randf_range(-1.0, 2.0), rng.randf_range(-40.0, 40.0)
		)
		var k := PainterTreeSpecies.key_of(p)
		if small.has(k):
			continue
		var is_b := i % 8 == 0
		var sp := "bush" if is_b else ("spruce" if (i % 3 == 0) else "oak")
		small[k] = {
			"row": row,
			"d": bush_pack if is_b else oak_pack,
			"pos": p,
			"basis": Basis(Vector3.UP, float(i) * 0.5).scaled(Vector3.ONE * 0.92),
			"species": sp,
			"bush": is_b,
			"seed": PainterTreeSpecies.seed_of(k),
		}
		row += 1

	var lines := 512
	var native_res := PainterTreeRows.tables(small, lines, PainterTrees.MAP_W, PainterTrees.NEAR_M)
	var gd_res := PainterTreeRows.tables_gdscript(
		small, lines, PainterTrees.MAP_W, PainterTrees.NEAR_M
	)
	assert_eq(
		native_res["rows"], gd_res["rows"], "native rows bit-exact vs GDScript (ties & bushes)"
	)
	assert_eq(native_res["occ"], gd_res["occ"], "native occ bit-exact vs GDScript (rotated Basis)")

	# Version mismatch must cleanly disable native and fall back to identical GDScript output.
	PainterTreeTablesNative.version_override_for_tests = "tttrees 0 stale"
	assert_false(PainterTreeTablesNative.active(), "stale version rejected")
	var fallback_res := PainterTreeRows.tables(
		small, lines, PainterTrees.MAP_W, PainterTrees.NEAR_M
	)
	assert_eq(fallback_res["rows"], gd_res["rows"], "version-mismatch fallback matches GDScript")
	assert_eq(fallback_res["occ"], gd_res["occ"], "version-mismatch occ matches GDScript")
	PainterTreeTablesNative.version_override_for_tests = ""
	assert_true(PainterTreeTablesNative.active(), "native restored")

	# 5,000-tree speed check via flat build_tables (core < 5 ms budget, TimingBudget-scaled).
	var p_keys := PackedInt32Array()
	var p_pos := PackedFloat32Array()
	var p_rows := PackedInt32Array()
	var p_sp := PackedInt32Array()
	var p_fl := PackedByteArray()
	var p_forms := PackedFloat32Array()
	var meta := PainterTreeTablesNative._species_meta()
	var sp_map: Dictionary = meta["species_map"]
	var f7: PackedFloat32Array = oak_pack["form7"]
	rng.seed = 424242
	for i in 5000:
		var px := rng.randf_range(-250.0, 250.0)
		var pz := rng.randf_range(-250.0, 250.0)
		var key := PainterTreeSpecies.key_of(Vector3(px, 0.0, pz))
		var is_spruce := i % 3 == 0
		p_keys.append_array(PackedInt32Array([key.x, key.y, key.z]))
		p_pos.append_array(PackedFloat32Array([px, 0.0, pz]))
		p_rows.append(i)
		p_sp.append(int(sp_map["spruce" if is_spruce else "oak"]))
		p_fl.append(4 | (2 if is_spruce else 0))
		p_forms.append_array(f7)
	var flat_args := {
		"keys": p_keys,
		"pos": p_pos,
		"rows": p_rows,
		"species": p_sp,
		"flags": p_fl,
		"forms": p_forms,
		"role_table": meta["role_table"],
		"species_count": (meta["species_has_variants"] as PackedByteArray).size(),
		"variant_count": int(meta["variant_count"]),
		"lines": 8192,
		"map_w": PainterTrees.MAP_W,
		"near_m": PainterTrees.NEAR_M,
	}
	PainterTreeTablesNative.build_tables(flat_args)
	var best_ms := INF
	for rep in 5:
		var ts := Time.get_ticks_usec()
		var out := PainterTreeTablesNative.build_tables(flat_args)
		var ms := (Time.get_ticks_usec() - ts) / 1000.0
		assert_false(out.is_empty())
		best_ms = minf(best_ms, ms)
	gut.p("S1 native tree_tables_core @ 5,000 trees: best=%.2f ms" % best_ms)
	assert_lt(best_ms, TimingBudget.limit(5.0), "5,000-tree native table build stays under 5 ms")


## 2b. Zero synchronous main-thread _build_now() stalls when _tree_cap grows past 256 -> 512.
func test_tree_cap_growth_never_runs_synchronous_build_now_on_main_thread() -> void:
	var pts: Array = []
	for gz in 18:
		for gx in 18:
			pts.append(Vector2(float(gx) * 3.5, float(gz) * 3.5))
	var scatter := _scatter(96.0)
	scatter.build_all({OAK: _make_rows(pts)})
	var surfaces := PainterSurfaces.new()
	surfaces.paint(_map, STATE)
	var trees := surfaces.trees() as PainterTrees
	# Install all 324 trees via _wait_all + _install_some(INF) WITHOUT calling finish()!
	trees._wait_all()
	trees._install_some(INF)
	var host := trees.tables_host()
	assert_eq(trees.trees.size(), 324, "324 trees cross initial _tree_cap=256 to 512")
	assert_eq(host.lines, 512, "tables resized asynchronously to 512 lines")
	assert_eq(host.sync_builds, 0, "zero synchronous _build_now() stalls during _tree_cap growth")
	assert_true(host.is_busy(), "full pass queued on WorkerThreadPool")
	var frames := 0
	while trees.is_growing() and frames < 300:
		await get_tree().process_frame
		frames += 1
	assert_false(trees.is_growing(), "worker tables settled cleanly")
	assert_eq(host.sync_builds, 0, "still zero synchronous builds after settling")
	var ref := PainterTreeRows.tables(
		trees.trees, host.lines, PainterTrees.MAP_W, PainterTrees.NEAR_M
	)
	assert_eq(host._rows, ref["rows"], "async settled rows match whole build")
	assert_eq(host._occ, ref["occ"], "async settled occ matches whole build")
	surfaces.release()


## 3a. Adaptive 20-30 m render MultiMesh chunks cut foliage scene nodes 4x-9x on maps >= 160 m
##     while preserving exact 10 m brush regen granularity and FoliageDensityController speedup.
func test_adaptive_render_chunks_reduce_nodes_and_preserve_10m_regen() -> void:
	assert_eq(ScatterChunker.render_chunk_size_for_extent(97.5), 10.0, "< 160 m stays 10 m")
	assert_eq(ScatterChunker.render_chunk_size_for_extent(160.0), 20.0, "160 m uses 20 m (2x2)")
	assert_eq(ScatterChunker.render_chunk_size_for_extent(320.0), 30.0, "320 m uses 30 m (3x3)")
	assert_eq(ScatterChunker.render_chunk_size_for_extent(512.0), 30.0, "512 m uses 30 m (3x3)")

	# 9x9 grid of 10 m cells (81 cells) -> 81 nodes at 10 m vs 9 nodes at 30 m (exact 9x reduction).
	var pts: Array = []
	for cz in 9:
		for cx in 9:
			for k in 4:
				pts.append(Vector2(float(cx) * 10.0 + 1.5 + float(k) * 1.8, float(cz) * 10.0 + 2.5))
	var rows := _make_rows(pts)

	var small_s := _scatter(96.0)
	small_s.build_all({GRASS: rows})
	var small_nodes := small_s.find_children("*", "MultiMeshInstance3D", false, false).size()

	var large_s := _scatter(512.0)
	large_s.build_all({GRASS: rows})
	var large_nodes := large_s.find_children("*", "MultiMeshInstance3D", false, false).size()

	assert_eq(small_nodes, 81, "small map builds 81 10 m grass nodes")
	assert_eq(
		large_nodes, 9, "512 m map merges 3x3 regen cells into 9 30 m render nodes (9x fewer)"
	)
	assert_eq(large_s.cell_keys().size(), 81, "10 m brush regen cell table stays 81 cells intact")
	assert_eq(
		large_s.rows_by_asset()[GRASS].size(),
		rows.size(),
		"total rows preserved across macro chunks"
	)

	# Editing ONE 10 m regen cell updates only that sub-cell while keeping its 8 macro siblings intact.
	var edited_cell := Vector2i(1, 1)
	var before_sibling: PackedFloat32Array = (
		(large_s.cell_rows(Vector2i(0, 0))[GRASS] as PackedFloat32Array).duplicate()
	)
	large_s.set_cells({edited_cell: {}}, false)
	assert_eq(
		large_s.cell_rows(Vector2i(0, 0))[GRASS], before_sibling, "sibling 10 m cell untouched"
	)
	assert_false(large_s.cell_rows(edited_cell).has(GRASS), "edited 10 m cell cleared")
	assert_eq(
		large_s.get_cell_node(Vector2i(0, 0), GRASS).multimesh.instance_count,
		8 * 4,
		"30 m render node now holds the remaining 8 sub-cells (32 instances)"
	)

	# FoliageDensityController only walks the reduced render chunks (and skips unchanged counts).
	small_s.queue_free()
	await get_tree().process_frame
	var written := FoliageDensityController.set_fraction(get_tree(), 0.5)
	assert_eq(written, 9, "density thinning touches only the 9 30 m macro chunks")


## 3b. PainterTreeImpostor 64 m frustum-cullable cells + single settled rebuild (O(N), not O(N^2))
##     + wide overview limb shadow drop.
func test_impostor_64m_cells_single_settled_rebuild_and_wide_shadow_cull() -> void:
	var pts: Array = []
	for gz in 12:
		for gx in 12:
			pts.append(Vector2(float(gx) * 16.0 + 2.0, float(gz) * 16.0 + 2.0))
	var doc := _doc_512m()
	var scatter := _scatter(512.0)
	scatter.build_all({OAK: _make_rows(pts)})

	var trees := PainterTrees.new()
	trees.paint(_map, [scatter], doc, STATE)
	trees.impostor.add_baked(_synthetic_impostor_record("oak", false))
	trees.impostor.upload_atlases()
	trees.impostor.rebuild_count = 0

	# Stream trees across multiple small install ticks (budget 50 us): must NOT rebuild per tick!
	trees._wait_all()
	var ticks := 0
	while not trees._batches.is_empty() and ticks < 500:
		trees._install_some(50.0)
		ticks += 1
	assert_gt(ticks, 1, "trees streamed across multiple ticks (%d ticks)" % ticks)
	assert_eq(
		trees.impostor.rebuild_count,
		1,
		"impostor rebuilt ONCE when batch settled (not O(N^2) on every install tick)"
	)
	assert_eq(
		trees.impostor.instance_count(), pts.size(), "all 144 trees packed into impostor cells"
	)
	assert_gt(trees.impostor.cell_count(), 1, "impostors split into multiple 64 m cells")
	for node: MultiMeshInstance3D in trees.impostor.cell_nodes().values():
		assert_lt(
			node.custom_aabb.size.x,
			PainterTreeImpostor.IMPOSTOR_CELL_M + 30.0,
			"each 64 m impostor cell holds tight frustum-cullable AABB"
		)

	# Wide overview zoom (>= 64 m) drops sub-pixel limb shadows while keeping crown shadow twins.
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	add_child_autofree(cam)
	cam.size = 80.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.active)
	for c: Dictionary in trees.cells.values():
		var ns: Array = c["nodes"]
		assert_eq(
			(ns[1] as GeometryInstance3D).cast_shadow,
			GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
			"wide overview drops sub-pixel limb shadow casters"
		)
		assert_eq(
			(ns[PainterTreeFast.SHADOW_NODE] as GeometryInstance3D).cast_shadow,
			GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY,
			"crown shadow twins stay active"
		)
	cam.size = 26.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(
		trees.impostor.trunk_shadow_active,
		"512 m in-leaf impostor zoom casts trunk shadows through 64 m tapered trunk proxies"
	)
	assert_eq(trees.impostor.trunk_shadow_instance_count(), pts.size())
	for tn: Variant in trees.impostor.trunk_shadow_nodes().values():
		assert_eq(
			(tn as GeometryInstance3D).cast_shadow,
			GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY,
			"trunk shadow proxy cells stay SHADOWS_ONLY at standard impostor zoom"
		)
	for c: Dictionary in trees.cells.values():
		var ns: Array = c["nodes"]
		assert_eq(
			(ns[1] as GeometryInstance3D).cast_shadow,
			GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
			"heavy limb ribbons stay shadow-off while in-leaf trunk proxies cover them"
		)
	# In bare winter (no leaf crown), standard impostor zoom restores full limb ribbon shadows.
	trees.set("_bare", true)
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.trunk_shadow_active)
	for c: Dictionary in trees.cells.values():
		var ns: Array = c["nodes"]
		assert_eq(
			(ns[1] as GeometryInstance3D).cast_shadow,
			GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY,
			"bare-winter standard impostor zoom restores bit-identical limb shadows"
		)
	trees.release()


## 4. Compact ScatterMass parallel PackedFloat32Array (dx, dz) storage matches legacy Dictionary
##    bit-for-bit across collect, table_of, merge_for_cells, custom_data, anchors_entry, and -0.0.
func test_compact_scatter_mass_exact_parity_and_memory_footprint() -> void:
	var n := 2000
	var rows := PackedFloat32Array()
	var parents := PackedFloat32Array()
	rows.resize(n * MapDocument.ROW_STRIDE)
	parents.resize(n * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5150
	for i in n:
		var x := -0.0 if i == 0 else snappedf(rng.randf_range(-40.0, 40.0), 0.0009765625)
		var z := 0.0 if i == 0 else snappedf(rng.randf_range(-40.0, 40.0), 0.0009765625)
		var b := i * MapDocument.ROW_STRIDE
		rows[b] = x
		rows[b + 2] = z
		rows[b + 6] = 1.0
		rows[b + 7] = 1.0
		rows[b + 8] = 1.0
		rows[b + 9] = 1.0
		parents[i * 2] = x + rng.randf_range(-1.5, 1.5)
		parents[i * 2 + 1] = z + rng.randf_range(-1.5, 1.5)

	var flat := {}
	var compact := ScatterMass.new_compact()
	ScatterMass.collect(rows, parents, flat)
	ScatterMass.collect(rows, parents, compact, GRASS)

	assert_true(ScatterMass.is_compact(compact))
	assert_eq(ScatterMass.anchor_count(compact), flat.size(), "exact entry count")
	assert_eq(
		ScatterMass.memory_bytes(compact),
		flat.size() * 16,
		"exact 16 B/anchor payload (8 B key + 4 B dx + 4 B dz)"
	)
	assert_eq(ScatterMass.to_flat_dict(compact), flat, "bit-exact parity vs flat Dictionary")
	assert_eq(
		ScatterMass.anchor_in(compact, Vector3(0.0, 0.0, 0.0), GRASS),
		ScatterMass.anchor_in(flat, Vector3(0.0, 0.0, 0.0)),
		"-0.0 and +0.0 canonicalize identically"
	)

	var entry_flat := ScatterMass.anchors_entry(flat, {GRASS: rows})
	var entry_compact := ScatterMass.anchors_entry(compact, {GRASS: rows})
	assert_eq(entry_compact, entry_flat, "anchors_entry bit-exact")

	var xforms: Array[Transform3D] = []
	for i in 100:
		var b := i * MapDocument.ROW_STRIDE
		xforms.append(Transform3D(Basis.IDENTITY, Vector3(rows[b], 0.0, rows[b + 2])))
	assert_eq(
		ScatterMass.custom_data(compact, xforms, GRASS),
		ScatterMass.custom_data(flat, xforms),
		"custom_data bit-exact"
	)

	# Latest-wins overwrite parity on duplicate key
	var dup_rows := _make_rows([Vector2(1.0, 2.0)])
	ScatterMass.collect(dup_rows, PackedFloat32Array([2.5, 3.5]), flat)
	ScatterMass.collect(dup_rows, PackedFloat32Array([2.5, 3.5]), compact, GRASS)
	assert_eq(
		ScatterMass.anchor_in(compact, Vector3(1.0, 0.0, 2.0), GRASS),
		flat[Vector2(1.0, 2.0)],
		"latest-wins overwrite matches Dictionary"
	)


## 5. ForestFall, FireSweep, ToppleMode, and ScatterHide remain compatible with archetype-pooled
##    trees and 30 m macro-chunked AuthoredScatter on 512 m maps.
func test_events_and_scatter_hide_work_with_archetypes_and_macro_chunks() -> void:
	var doc := _doc_512m()
	var scatter := _scatter(512.0)
	var oak_pts := [Vector2(2.0, 2.0), Vector2(5.0, 3.0), Vector2(14.0, 4.0)]
	var grass_pts := [Vector2(2.0, 2.0), Vector2(14.0, 4.0)]
	scatter.build_all({OAK: _make_rows(oak_pts), GRASS: _make_rows(grass_pts)})

	var trees := PainterTrees.new()
	trees.paint(_map, [scatter], doc, STATE)
	trees.complete()

	# ForestFall.trees_near finds procedural painted trees accurately on 30 m macro-chunked scatter.
	var found := ForestFall.trees_near(scatter, Vector2(3.0, 2.5), 6.0)
	assert_eq(found.size(), 2, "ForestFall finds both oaks within 6 m on macro-chunked scatter")

	# PainterTrees.take() + set_burn() + drop_all() preserves per-instance Basis on event pivot.
	var key0 := PainterTreeSpecies.key_of(Vector3(2.0, 0.0, 2.0))
	var expected_basis: Basis = trees.trees[key0]["basis"]
	var event_parent := Node3D.new()
	_map.add_child(event_parent)
	var actor := trees.take(Vector3(2.0, 0.0, 2.0), event_parent, true)
	assert_false(actor.is_empty(), "archetype-pooled tree taken for FireSweep/ForestFall")
	trees.set_burn(actor, 0.75)
	var pivot: Node3D = actor["pivot"]
	assert_eq(pivot.position, Vector3(2.0, 0.0, 2.0))
	var mm0 := (pivot.get_child(0) as MultiMeshInstance3D).multimesh
	var buf0 := mm0.buffer
	assert_almost_eq(buf0[0], expected_basis.x.x, 1e-5, "event pivot keeps tree yaw/scale/lean")
	assert_almost_eq(buf0[3], 0.0, 1e-5, "event pivot instance origin is local zero")
	trees.drop_all([actor])
	assert_eq(trees.held_count(), 0)

	# ScatterHide collapses and restores grass cleanly across 30 m macro render chunks.
	var hide := ScatterHide.new()
	scatter.hidden = hide
	var wet := {
		"world": Rect2(-2.0, -2.0, 10.0, 10.0),
		"deep": func(at: Vector2) -> bool: return at.x < 8.0,
	}
	var hid := hide.hide_wet(scatter, wet)
	assert_eq(hid, 3, "hides 2 oaks (painted) + 1 grass (collapsed) inside wet rect")
	assert_eq(hide.last_collapsed, 1, "grass row collapsed inside 30 m macro render node")
	assert_eq(hide.last_painted, 2, "two procedural oaks hidden via shown_rows")
	assert_eq(
		ForestFall.trees_near(scatter, Vector2(3.0, 2.5), 6.0).size(),
		0,
		"ForestFall skips ScatterHide-hidden painted trees"
	)
	var shown := hide.show_all(scatter)
	assert_eq(shown, 3, "show_all restores all hidden rows")
	assert_eq(ForestFall.trees_near(scatter, Vector2(3.0, 2.5), 6.0).size(), 2, "oaks restored")

	# ToppleMode + FireSweep class presence & preset wiring stay intact.
	var topple := ToppleMode.new()
	assert_not_null(topple)
	assert_eq(EventPresets.find(EventPresets.TOPPLE).label, ToppleMode.TEXT)
	var sweep := FireSweep.new()
	assert_not_null(sweep)
	sweep.free()
	trees.release()


## MUST-FIX #1 regression: move_rows() at render_cell_factor=3 must not crash on mapped Painted
## trees/bushes, must not duplicate active _growing GLB instances into the settled node, must
## update growing Y, and must not leak _touched.
func test_macro_move_rows_handles_painted_trees_and_active_growing_glb_without_duplication(
) -> void:
	var scatter := _scatter(512.0)
	assert_eq(scatter.render_cell_factor, 3)
	var oak_sub0 := _make_rows([Vector2(2.0, 2.0), Vector2(4.0, 3.0)])
	var grass_sub0 := _make_rows([Vector2(1.5, 1.5), Vector2(3.5, 2.5)])
	var grass_sub1 := _make_rows([Vector2(11.5, 1.5), Vector2(13.5, 2.5)])
	(
		scatter
		. set_cells(
			{
				Vector2i(0, 0): {OAK: oak_sub0, GRASS: grass_sub0},
				Vector2i(1, 0): {GRASS: grass_sub1},
			},
			false
		)
	)
	# Add a fresh grass instance to sub-cell (1, 0) WITH animation so _growing[rcell][GRASS] is live.
	scatter.grow_seconds = 0.5
	var grass_sub1_more := _make_rows([Vector2(11.5, 1.5), Vector2(13.5, 2.5), Vector2(15.5, 3.5)])
	scatter.set_cells({Vector2i(1, 0): {GRASS: grass_sub1_more}}, true)
	var settled_node := scatter.get_cell_node(Vector2i(1, 0), GRASS)
	var growing_nodes := scatter.get_growing_nodes(Vector2i(1, 0), GRASS)
	assert_not_null(settled_node)
	assert_eq(settled_node.multimesh.instance_count, 4, "4 settled grass across sub-cells 0 & 1")
	assert_eq(growing_nodes.size(), 1, "1 active growing node in macro render cell")
	assert_eq(growing_nodes[0].multimesh.instance_count, 1, "1 fresh growing instance")
	assert_eq((scatter.get("_touched") as Array).size(), 0, "_touched starts empty")

	# 1. Moving Painted OAK rows must succeed cleanly without touching _species[OAK].
	var moved_oak := oak_sub0.duplicate()
	moved_oak[1] = 2.25
	assert_true(
		scatter.move_rows(Vector2i(0, 0), OAK, moved_oak, PackedInt32Array([0])),
		"move_rows on mapped Painted tree returns true without crashing"
	)
	assert_almost_eq(
		(scatter.cell_rows(Vector2i(0, 0))[OAK] as PackedFloat32Array)[1],
		2.25,
		1e-5,
		"Painted tree row Y stored"
	)

	# 2. Moving GLB GRASS rows with active sibling _growing updates both settled & growing cleanly.
	var moved_grass_sub1 := grass_sub1_more.duplicate()
	moved_grass_sub1[1] = 1.75
	moved_grass_sub1[2 * MapDocument.ROW_STRIDE + 1] = 3.25
	assert_true(
		scatter.move_rows(Vector2i(1, 0), GRASS, moved_grass_sub1, PackedInt32Array([0, 2])),
		"move_rows on macro GLB asset with active _growing succeeds"
	)
	assert_eq(
		settled_node.multimesh.instance_count,
		4,
		"settled node keeps exact 4 instances (zero growing duplication)"
	)
	var still_growing := scatter.get_growing_nodes(Vector2i(1, 0), GRASS)
	assert_eq(still_growing.size(), 1, "growing node preserved")
	assert_eq(still_growing[0].multimesh.instance_count, 1, "growing instance count intact")
	assert_eq((scatter.get("_touched") as Array).size(), 0, "move_rows does not leak _touched")
	# Complete growth and verify final merged count has zero duplicates (4 + 1 = 5).
	scatter.complete_growth()
	assert_eq(
		scatter.get_cell_node(Vector2i(0, 0), GRASS).multimesh.instance_count,
		5,
		"after growth finishes, macro settled node holds exact 5 unique instances"
	)


## MUST-FIX #2 regression: _rebuild_cells_macro must prune ScatterHide AFTER _rebuild_asset, and
## has_key_in_render_cell must scan all factor x factor sub-cells so emptying drowned sub-cells
## at render_cell_factor=3 spawns ZERO ScatterShrink pop-back nodes (positive & negative coords).
func test_macro_hide_wet_then_animated_removal_spawns_zero_scatter_shrink_nodes() -> void:
	var scatter := _scatter(512.0)
	scatter.grow_seconds = 0.5
	var dry_sub := _make_rows([Vector2(12.0, 2.0), Vector2(14.0, 4.0)])
	var wet_pos_sub := _make_rows([Vector2(2.0, 2.0), Vector2(4.0, 3.0)])
	var wet_neg_sub := _make_rows([Vector2(-3.0, -3.0), Vector2(-6.0, -5.0)])
	(
		scatter
		. set_cells(
			{
				Vector2i(0, 0): {GRASS: wet_pos_sub},
				Vector2i(1, 0): {GRASS: dry_sub},
				Vector2i(-1, -1): {GRASS: wet_neg_sub},
			},
			false
		)
	)
	var hide := ScatterHide.new()
	scatter.hidden = hide
	var wet := {
		"world": Rect2(-10.0, -10.0, 19.0, 19.0),
		"deep": func(at: Vector2) -> bool: return at.x < 9.0,
	}
	var hid := hide.hide_wet(scatter, wet)
	assert_eq(hid, 4, "all 4 grass rows in (0, 0) and (-1, -1) hidden")
	var shrink_before := 0
	for child in scatter.get_children():
		if String(child.name).contains(ScatterShrink.INFIX):
			shrink_before += 1

	# Animated rebuild emptying BOTH drowned sub-cells (positive and negative macro cells).
	scatter.set_cells({Vector2i(0, 0): {}, Vector2i(-1, -1): {}}, true)
	var shrink_after := 0
	for child in scatter.get_children():
		if String(child.name).contains(ScatterShrink.INFIX):
			shrink_after += 1
	assert_eq(
		shrink_after - shrink_before,
		0,
		"removing hidden drowned rows at factor=3 spawns zero ScatterShrink pop-back nodes"
	)
	assert_eq(hide.count(), 0, "hidden rows pruned after macro rebuild")
	assert_eq(
		scatter.get_cell_node(Vector2i(1, 0), GRASS).multimesh.instance_count,
		2,
		"dry sibling sub-cell (1, 0) retains both grass instances"
	)


## MUST-FIX #3 regression: ScatterArrival.reseat() must index _nodes/_orders/rows by rcell and
## skip hidden keys via has_key_in_render_cell across multi-subcell macro props (pos & neg cells).
func test_macro_scatter_arrival_reseat_across_multi_subcell_props_and_hidden_skip() -> void:
	var props := _scatter(512.0)
	assert_eq(props.render_cell_factor, 3)
	var sub0_before := _make_rows([Vector2(2.0, 2.0), Vector2(4.0, 3.0)])
	var sub1_before := _make_rows([Vector2(12.0, 2.0), Vector2(14.0, 4.0)])
	var neg_before := _make_rows([Vector2(-12.0, -3.0), Vector2(-15.0, -5.0)])
	(
		props
		. set_cells(
			{
				Vector2i(0, 0): {BOULDER: sub0_before},
				Vector2i(1, 0): {BOULDER: sub1_before},
				Vector2i(-2, -1): {BOULDER: neg_before},
			},
			false
		)
	)
	# Raise sub-cell (1, 0) boulders by +0.5 m; sub-cell (0, 0) stays unchanged in same macro cell.
	var sub1_after := sub1_before.duplicate()
	sub1_after[1] = 0.5
	sub1_after[MapDocument.ROW_STRIDE + 1] = 0.75
	props.set_cells({Vector2i(1, 0): {BOULDER: sub1_after}}, false)
	var eased := ScatterArrival.reseat(props, Vector2i(1, 0), BOULDER, sub1_before)
	assert_eq(eased, 2, "reseat eases both moved boulders in sub-cell (1, 0) without OOB crash")

	# Hide one boulder in negative sub-cell (-2, -1) and verify reseat skips the hidden boulder.
	var hide := ScatterHide.new()
	props.hidden = hide
	var neg_after := neg_before.duplicate()
	neg_after[1] = 0.4
	neg_after[MapDocument.ROW_STRIDE + 1] = 0.6
	props.set_cells({Vector2i(-2, -1): {BOULDER: neg_after}}, false)
	var hid := hide.hide_wet(
		props,
		{
			"world": Rect2(-20.0, -10.0, 10.0, 10.0),
			"deep": func(at: Vector2) -> bool: return at.x > -13.0,
		}
	)
	assert_eq(hid, 1, "one negative-cell boulder hidden")
	var eased_neg := ScatterArrival.reseat(props, Vector2i(-2, -1), BOULDER, neg_before)
	assert_eq(
		eased_neg,
		1,
		"reseat skips hidden boulder via has_key_in_render_cell and eases only the visible one"
	)
