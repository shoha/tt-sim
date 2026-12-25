extends GutTest

## PERF-3A: C++17 GroundZoneMaps, StartingLandform/NewMap/LandformPlacement cover & paint loops,
## and single-derive fast open handoff. Verifies 100% bit-exact parity between native C++17 and
## GDScript fallback across all landforms and GroundZoneMaps paths, zero redundant TerraDerive
## builds on New Map + Open, compact COW-free incremental zone snapshots, and 512 m speed budgets.

const BIOME := "temperate_forest_summer_s1"
const BIOMES_MIX := ["temperate_forest_summer_s1", "savanna_summer_s1", "rocky_badlands_summer_s1"]
const SURFACES_MIX := ["dirt_road_packed", "cliff_rock", "sand_beach", "ash"]


func after_each() -> void:
	TerraCore.open_core_fallback_for_tests = false
	TerraCore.native_missing_for_tests = false
	TerraCore.native_version_override_for_tests = null


static func _doc_digest(doc: MapDocument) -> String:
	var written := MapDocumentIO.serialize(doc)
	var keys := written.keys()
	keys.sort()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for key in keys:
		ctx.update(String(key).to_utf8_buffer())
		ctx.update(var_to_bytes(written[key]))
	return ctx.finish().hex_encode()


static func _zone_doc(cells: Vector2i, seed_val: int, dominant_dry := false) -> MapDocument:
	var doc := MapDocument.create_flat(cells, "grass_meadow", "test", seed_val)
	var n := doc.samples_x() * doc.samples_z()
	doc.biome_ids = PackedStringArray(BIOMES_MIX)
	doc.surface_ids = PackedStringArray(SURFACES_MIX)
	doc.biome_slots.resize(n)
	doc.biome_density.resize(n)
	doc.surface_weights.resize(n * MapDocument.SURFACE_BYTES)
	doc.water_dressing.resize(n * 4)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var slots := doc.biome_slots
	var density := doc.biome_density
	var weights := doc.surface_weights
	var wet := doc.water_dressing
	for i in n:
		if dominant_dry:
			slots[i] = 2 if rng.randf() < 0.7 else (3 if rng.randf() < 0.5 else 0)
		else:
			var r := rng.randf()
			slots[i] = 1 if r < 0.5 else (2 if r < 0.65 else (3 if r < 0.8 else 0))
		density[i] = rng.randi_range(0, 255)
		wet[i * 4] = rng.randi_range(0, 255) if rng.randf() < 0.1 else 0
		wet[i * 4 + 1] = rng.randi_range(0, 255) if rng.randf() < 0.05 else 0
		for e in 4:
			weights[i * 4 + e] = rng.randi_range(0, SURFACES_MIX.size() - 1)
			weights[n * 4 + i * 4 + e] = rng.randi_range(0, 255) * (rng.randi() % 2)
	doc.biome_slots = slots
	doc.biome_density = density
	doc.surface_weights = weights
	doc.water_dressing = wet
	return doc


func _maps_bytes(maps: GroundZoneMaps) -> Array:
	var z_bytes: Variant = null
	var c_bytes: Variant = null
	var b_bytes: Variant = null
	if maps.zone != null:
		z_bytes = maps.zone.get_data()
	if maps.char_map != null:
		c_bytes = maps.char_map.get_data()
	if maps.biome != null:
		b_bytes = maps.biome.get_data()
	return [z_bytes, c_bytes, b_bytes]


func test_open_core_capabilities_advertised_when_native_available() -> void:
	if not TerraCore.native_available():
		pending("no terraforming library")
		return
	assert_true(TerraCore.open_core_available(), "open_core_available() true with fresh library")
	var caps := TerraCore.open_core_capabilities()
	for req in TerraCore.OPEN_CORE_CAPS:
		assert_true(caps.has(req), "TerraDerive advertises capability '%s'" % req)
	TerraCore.open_core_fallback_for_tests = true
	assert_false(TerraCore.open_core_available(), "fallback switch disables native open core")
	TerraCore.open_core_fallback_for_tests = false
	TerraCore.native_version_override_for_tests = "terra 52 stale"
	assert_false(
		TerraCore.open_core_available(), "stale version override disables open_core_available"
	)
	assert_true(
		TerraCore.open_core_capabilities().is_empty(),
		"stale version override disables _open_core() / open_core_capabilities()"
	)
	TerraCore.native_version_override_for_tests = null
	assert_true(TerraCore.open_core_available(), "restored")


func test_new_map_native_vs_gdscript_bit_exact_parity_all_landforms() -> void:
	if not TerraCore.native_available():
		pending("no terraforming library")
		return
	# Covers all 6 landforms, dry wash (valley 1234, gorge 2), wet river/stream/lake, and big room.
	var cases: Array = [
		[100, StartingLandform.FLAT, 1234],
		[100, StartingLandform.VALLEY, 1234],
		[100, StartingLandform.VALLEY, 1],
		[100, StartingLandform.HILLTOP, 1234],
		[100, StartingLandform.TERRACES, 1234],
		[100, StartingLandform.LAKESHORE, 1234],
		[100, StartingLandform.GORGE, 1234],
		[100, StartingLandform.GORGE, 2],
		[320, StartingLandform.VALLEY, 1234],
		[320, StartingLandform.VALLEY, 1],
	]
	for c: Array in cases:
		var size_ft: int = c[0]
		var kind: String = c[1]
		var seed_val: int = c[2]
		var label := "%d ft %s seed %d" % [size_ft, kind, seed_val]
		TerraCore.open_core_fallback_for_tests = false
		var native_doc := NewMap.create(size_ft, BIOME, seed_val, PaletteLibrary.DEFAULT_ROOT, kind)
		TerraCore.open_core_fallback_for_tests = true
		var gd_doc := NewMap.create(size_ft, BIOME, seed_val, PaletteLibrary.DEFAULT_ROOT, kind)
		TerraCore.open_core_fallback_for_tests = false

		assert_eq(native_doc.heights, gd_doc.heights, "%s heights" % label)
		assert_eq(native_doc.biome_ids, gd_doc.biome_ids, "%s biome_ids" % label)
		assert_eq(native_doc.biome_slots, gd_doc.biome_slots, "%s biome_slots" % label)
		assert_eq(native_doc.biome_density, gd_doc.biome_density, "%s biome_density" % label)
		assert_eq(native_doc.surface_ids, gd_doc.surface_ids, "%s surface_ids" % label)
		assert_eq(native_doc.surface_weights, gd_doc.surface_weights, "%s surface_weights" % label)
		assert_eq(
			_doc_digest(native_doc), _doc_digest(gd_doc), "%s serialized digest bit-exact" % label
		)


func test_paint_line_and_paint_open_native_vs_gdscript_bit_exact_parity() -> void:
	if not TerraCore.native_available():
		pending("no terraforming library")
		return
	var line := PackedVector2Array(
		[Vector2(-14.0, -10.0), Vector2(-2.0, 1.5), Vector2(6.0, -3.0), Vector2(15.0, 12.0)]
	)
	var doc_n := MapDocument.create_flat(Vector2i(20, 20), "grass_meadow", "v", 7)
	var doc_g := MapDocument.create_flat(Vector2i(20, 20), "grass_meadow", "v", 7)
	# Pre-populate 4 overlapping surfaces so canonical 4-slot eviction/scaling is exercised.
	for doc: MapDocument in [doc_n, doc_g]:
		for s in ["dirt_road_packed", "cliff_rock", "sand_beach", "ash"]:
			doc.ensure_surface(s)
		var rng := RandomNumberGenerator.new()
		rng.seed = 42
		var n := doc.sample_count()
		for i in n:
			if rng.randf() < 0.35:
				doc.set_surface_weight_in(i, rng.randi_range(0, 3), rng.randi_range(40, 220), n)

	TerraCore.open_core_fallback_for_tests = false
	var count_n := StartingLandform.paint_line(doc_n, "dirt_road_packed", line, 4.2, 1.5)
	TerraCore.open_core_fallback_for_tests = true
	var count_g := StartingLandform.paint_line(doc_g, "dirt_road_packed", line, 4.2, 1.5)
	TerraCore.open_core_fallback_for_tests = false
	assert_gt(count_n, 0, "paint_line painted samples")
	assert_eq(count_n, count_g, "paint_line sample count matches")
	assert_eq(doc_n.surface_weights, doc_g.surface_weights, "paint_line weights bit-exact")

	# paint_open: both disc and polyline band, checking RNG stream + surface weights.
	var rng_n := RandomNumberGenerator.new()
	var rng_g := RandomNumberGenerator.new()
	rng_n.seed = 99
	rng_g.seed = 99
	var features: Array = [
		{"at": Vector2(3.5, -4.0), "radius": 7.5},
		{"line": line, "radius": 5.0},
	]
	for feat: Dictionary in features:
		TerraCore.open_core_fallback_for_tests = false
		LandformPlacement.paint_open(doc_n, "sand_beach", feat, rng_n)
		TerraCore.open_core_fallback_for_tests = true
		LandformPlacement.paint_open(doc_g, "sand_beach", feat, rng_g)
		TerraCore.open_core_fallback_for_tests = false
	assert_eq(rng_n.randi(), rng_g.randi(), "paint_open advances RNG identically")
	assert_eq(doc_n.surface_weights, doc_g.surface_weights, "paint_open weights bit-exact")


func test_ground_zone_maps_native_vs_gdscript_parity_and_compact_cow_snapshot() -> void:
	if not TerraCore.native_available():
		pending("no terraforming library")
		return
	for dominant_dry in [false, true]:
		var doc := _zone_doc(Vector2i(14, 12), 17 if not dominant_dry else 31, dominant_dry)
		TerraCore.open_core_fallback_for_tests = false
		var m_n := GroundZoneMaps.new()
		m_n.build(doc)
		TerraCore.open_core_fallback_for_tests = true
		var m_g := GroundZoneMaps.new()
		m_g.build(doc)
		TerraCore.open_core_fallback_for_tests = false
		assert_eq(
			_maps_bytes(m_n),
			_maps_bytes(m_g),
			"GroundZoneMaps.build native == gdscript (dominant=%s)" % dominant_dry
		)

		# Partial updates (center, edge, corner) + local_weights block path.
		var doc_sx := doc.samples_x()
		var doc_sz := doc.samples_z()
		var rects: Array[Rect2i] = [
			Rect2i(0, 0, 5, 4),
			Rect2i(doc_sx - 4, doc_sz - 5, 4, 5),
			Rect2i(10, 8, 12, 9),
		]
		for r in rects:
			var p := GroundZoneMaps.plan(doc)
			TerraCore.open_core_fallback_for_tests = false
			var zn := GroundZoneMaps.zone_region(doc, p, r)
			var cn := GroundZoneMaps.char_region(doc, p, r)
			var bn := GroundZoneMaps.biome_region(doc, p, r)
			TerraCore.open_core_fallback_for_tests = true
			var zg := GroundZoneMaps.zone_region(doc, p, r)
			var cg := GroundZoneMaps.char_region(doc, p, r)
			var bg := GroundZoneMaps.biome_region(doc, p, r)
			TerraCore.open_core_fallback_for_tests = false
			assert_eq(zn, zg, "zone_region parity rect=%s" % r)
			assert_eq(cn, cg, "char_region parity rect=%s" % r)
			assert_eq(bn, bg, "biome_region parity rect=%s" % r)

			# Explicit local_weights=true (`block` parameter, SurfaceStroke.read_block layout).
			var src_rect := r.grow(GroundZoneMaps.ZONE_BLUR).intersection(
				Rect2i(0, 0, doc_sx, doc_sz)
			)
			var block := SurfaceStroke.read_block(doc, doc.surface_weights, src_rect)
			TerraCore.open_core_fallback_for_tests = false
			var zn_blk := GroundZoneMaps.zone_region(doc, p, r, block)
			var cn_blk := GroundZoneMaps.char_region(doc, p, r, block)
			TerraCore.open_core_fallback_for_tests = true
			var zg_blk := GroundZoneMaps.zone_region(doc, p, r, block)
			var cg_blk := GroundZoneMaps.char_region(doc, p, r, block)
			TerraCore.open_core_fallback_for_tests = false
			assert_eq(zn_blk, zg_blk, "zone_region block (local_weights=true) parity rect=%s" % r)
			assert_eq(zn_blk, zg, "zone_region block matches whole-array weights rect=%s" % r)
			assert_eq(cn_blk, cg_blk, "char_region block (local_weights=true) parity rect=%s" % r)
			assert_eq(cn_blk, cg, "char_region block matches whole-array weights rect=%s" % r)

	# Verify compact COW-free incremental update_async snapshot on a larger grid (160x160 cells ->
	# ~978x978 samples? Use 64x64 cells = 391x391 samples -> full ~2.14 MB vs small rect ~160 KB).
	var big := _zone_doc(Vector2i(64, 64), 77, false)
	var full_array_bytes := (
		big.biome_slots.size()
		+ big.biome_density.size()
		+ big.surface_weights.size()
		+ big.water_dressing.size()
	)
	var maps := GroundZoneMaps.new()
	maps.build(big)
	var dirty := Rect2i(80, 90, 70, 70)
	var sx := big.samples_x()
	var n := sx * big.samples_z()
	for z in range(dirty.position.y, dirty.end.y):
		for x in range(dirty.position.x, dirty.end.x):
			var i := z * sx + x
			big.biome_density[i] = (i * 37) & 255
			big.surface_weights[i * 4] = 0
			big.surface_weights[n * 4 + i * 4] = 200
	maps.update_async(big, dirty)
	assert_lt(
		maps.last_snapshot_bytes,
		full_array_bytes / 10,
		(
			"compact update_async snapshot (%d B) avoids whole-map COW (%d B)"
			% [maps.last_snapshot_bytes, full_array_bytes]
		)
	)
	assert_true(maps.finish(), "update_async landed")
	var ref_maps := GroundZoneMaps.new()
	ref_maps.build(big)
	assert_eq(_maps_bytes(maps), _maps_bytes(ref_maps), "compact update_async == whole rebuild")


func test_single_derive_handoff_eliminates_redundant_derives_and_guards_mutations() -> void:
	if not TerraCore.native_available():
		pending("no terraforming library")
		return
	# 320 ft Valley (room > 0) previously ran 2 full derives in LandformPrims + 1 in MapSourceLoader.
	var before_create := TerraCore.derives_made
	var doc := NewMap.create(320, BIOME, 1, PaletteLibrary.DEFAULT_ROOT, StartingLandform.VALLEY)
	var after_create := TerraCore.derives_made
	assert_eq(
		after_create - before_create,
		1,
		"NewMap.create (320 ft room > 0) builds exactly 1 TerraDerive, not 2"
	)
	assert_true(
		(doc.terra as TerraDoc).has_meta(TerraSession.PREPARED_DERIVE_META),
		"LandformPrims stashed prepared derive for single-derive Map Open handoff"
	)

	var loader := MapSourceLoader.new(get_tree())
	var root := await loader.build_async("", doc)
	var after_open := TerraCore.derives_made
	assert_not_null(root, "MapSourceLoader built authored root")
	assert_eq(
		after_open - after_create,
		0,
		"MapSourceLoader open adopts prepared derive with 0 redundant TerraDerive instances"
	)
	var s := root.get_node_or_null(TerraSession.NODE_NAME) as TerraSession
	assert_not_null(s, "TerraSession present")
	assert_true(s.is_ready(), "TerraSession ready immediately after handoff")
	assert_true(s.painted_on(), "Painted stages active")
	assert_eq(s.check["status"], TerraCache.MATCH, "derived record matches")
	assert_false(
		(doc.terra as TerraDoc).has_meta(TerraSession.PREPARED_DERIVE_META),
		"prepared derive handoff is one-shot (meta cleared on adoption)"
	)
	var fresh_digests := TerraCache.digests_of(TerraCache.derive_for(doc.terra as TerraDoc, doc))
	assert_eq(s.digests(), fresh_digests, "handed-off session digests == fresh derive_full")

	# Live edit after handoff settles equal to a fresh derive.
	add_child(root)
	var hill_id := s.apply(
		{
			"op": "add",
			"kind": TerraCore.HILL,
			"data": PackedFloat32Array([5.0, -4.0, 2.5, 6.0, 2.0])
		}
	)
	assert_gt(hill_id, 0, "edit applied after handoff")
	for _f in 300:
		if s.is_ready():
			break
		await get_tree().process_frame
	assert_true(s.is_ready(), "post-handoff edit settled")
	var edited_fresh := TerraCache.digests_of(TerraCache.derive_for(doc.terra as TerraDoc, doc))
	assert_eq(s.digests(), edited_fresh, "post-handoff edit digests == fresh derive")
	root.free()

	# Key-invalidation guard: mutating terra after NewMap.create must discard the stashed derive.
	var doc2 := NewMap.create(
		100, BIOME, 1234, PaletteLibrary.DEFAULT_ROOT, StartingLandform.VALLEY
	)
	var terra2 := doc2.terra as TerraDoc
	terra2.add(TerraCore.HILL, PackedFloat32Array([0.0, 0.0, 3.0, 5.0, 2.0]))
	var d_before := TerraCore.derives_made
	var s2 := TerraSession.new()
	add_child_autofree(s2)
	assert_true(s2.attach(doc2), "mutated doc attaches cleanly")
	assert_true(s2.attaching(), "stale prepared derive discarded -> worker re-derive started")
	for _f in 300:
		if s2.is_ready():
			break
		await get_tree().process_frame
	assert_true(s2.is_ready(), "re-derive settled")
	assert_eq(TerraCore.derives_made - d_before, 1, "re-derived once for mutated terra")
	assert_eq(
		s2.digests(),
		TerraCache.digests_of(TerraCache.derive_for(terra2, doc2)),
		"re-derived digests match mutated terra"
	)


func test_wet_new_map_adopt_keeps_painted_off_until_requested_and_dedups_plan() -> void:
	if not TerraCore.native_available():
		pending("no terraforming library")
		return
	# Seed 1 Valley is wet with a starting biome: LandformPrims sets zone=false for WD so
	# TerraSession adopts the derive with painted_on()==false, then set_painted_async() promotes
	# synchronously in 0 extra derives with bit-exact WD/SHD/RF.
	var doc := NewMap.create(150, BIOME, 1, PaletteLibrary.DEFAULT_ROOT, StartingLandform.VALLEY)
	assert_false(doc.water_bodies.is_empty(), "valley seed 1 is wet")
	var s := TerraSession.new()
	add_child_autofree(s)
	assert_true(s.attach(doc), "attaches via prepared handoff")
	assert_false(s.attaching(), "adopted immediately")
	assert_false(s.painted_on(), "painted_on() stays false until set_painted() is requested")
	assert_true(s.set_painted_async(), "set_painted_async() accepts matching prepared plan")
	assert_true(s.painted_on(), "painted_on() promoted on explicit request")
	assert_true(
		s.is_ready(),
		"matching wet NewMap prepared plan hits dedup immediately without spawning a re-derive"
	)
	var d := s.settled_derive()
	var fresh := TerraCache.derive_for(doc.terra as TerraDoc, doc)
	assert_true(TerraCore.set_painted(fresh, doc))
	fresh.derive()
	assert_eq(
		d.painted_bytes("WD", Rect2i()),
		fresh.painted_bytes("WD", Rect2i()),
		"deduped WD matches fresh set_painted()"
	)
	assert_eq(
		d.painted_bytes("SHD", Rect2i()),
		fresh.painted_bytes("SHD", Rect2i()),
		"deduped SHD matches fresh set_painted()"
	)
	assert_eq(
		d.painted_bytes("RF", Rect2i()),
		fresh.painted_bytes("RF", Rect2i()),
		"deduped RF matches fresh set_painted()"
	)


func test_set_painted_async_advances_queued_cut_stages_and_emits_settled() -> void:
	if not TerraCore.native_available():
		pending("no terraforming library")
		return
	# Dry NewMap has no prepared painted plan, so set_painted_async() starts an async Painted pass;
	# a cut() + apply() queued while that pass runs must NOT strand in _stages.
	var doc := NewMap.create(150, BIOME, 1234, PaletteLibrary.DEFAULT_ROOT, StartingLandform.VALLEY)
	assert_true(doc.water_bodies.is_empty(), "valley seed 1234 is dry")
	var s := TerraSession.new()
	add_child_autofree(s)
	assert_true(s.attach(doc), "attaches via prepared handoff")
	assert_true(s.is_ready(), "ready before set_painted_async")
	var settled_count := [0]
	s.settled.connect(func() -> void: settled_count[0] += 1)
	assert_true(s.set_painted_async(), "starts async Painted derive")
	assert_false(s.is_ready(), "async Painted derive in flight")
	s.cut()
	var hill_id := s.apply(
		{
			"op": "add",
			"kind": TerraCore.HILL,
			"data": PackedFloat32Array([4.0, -3.0, 2.0, 5.0, 2.0])
		}
	)
	assert_gt(hill_id, 0, "edit queued into cut stage while set_painted_async runs")
	for _f in 300:
		if s.is_ready() and settled_count[0] > 0:
			break
		await get_tree().process_frame
	assert_true(s.is_ready(), "cut stage after set_painted_async completed")
	assert_eq(settled_count[0], 1, "cut stage emitted settled once")
	assert_eq(
		s.digests(),
		TerraCache.digests_of(TerraCache.derive_for(doc.terra as TerraDoc, doc)),
		"cut stage after set_painted_async matches fresh derive"
	)


func test_512m_cover_sparse_and_ground_zone_maps_speed_budgets() -> void:
	if not TerraCore.native_available():
		pending("no terraforming library")
		return
	var doc := MapDocument.create_flat(
		NewMap.size_cells(NewMap.SIZE_512M_FT),
		PaletteLibrary.biome(BIOME).get("ground_surface", "forest_floor"),
		PaletteLibrary.palette_version(),
		1234
	)
	assert_eq(doc.samples_x(), 2049, "512 m grid is 2049x2049 (4.2M samples)")

	var t0 := Time.get_ticks_usec()
	NewMap.paint_starting_cover(doc, BIOME)
	var t1 := Time.get_ticks_usec()
	LandformPlacement.paint_sparse(doc, BIOME)
	var t2 := Time.get_ticks_usec()
	var maps := GroundZoneMaps.new()
	maps.build(doc)
	var t3 := Time.get_ticks_usec()

	var cover_ms := (t1 - t0) / 1000.0
	var sparse_ms := (t2 - t1) / 1000.0
	var zones_ms := (t3 - t2) / 1000.0
	gut.p(
		(
			"512m (2049x2049): cover=%.1f ms, sparse=%.1f ms, zones_build=%.1f ms"
			% [cover_ms, sparse_ms, zones_ms]
		)
	)
	# Generous TimingBudget-scaled ceilings (baseline was ~11,800 ms, ~9,150 ms, ~5,013 ms).
	assert_lt(cover_ms, TimingBudget.limit(600.0), "512m cover fast in C++17")
	assert_lt(sparse_ms, TimingBudget.limit(400.0), "512m sparse fast in C++17")
	assert_lt(zones_ms, TimingBudget.limit(200.0), "512m GroundZoneMaps.build < 200 ms")

	# Compact COW-free incremental update on 512 m (64x64 dirty rect << 58.8 MB whole arrays).
	maps.update_async(doc, Rect2i(500, 500, 64, 64))
	assert_lt(
		maps.last_snapshot_bytes,
		1_000_000,
		(
			"512m incremental update_async snapshots < 1 MB (%d B vs 58.8 MB)"
			% maps.last_snapshot_bytes
		)
	)
	assert_true(maps.finish(), "512m incremental update_async finished")
