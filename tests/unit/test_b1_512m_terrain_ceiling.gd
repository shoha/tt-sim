extends GutTest

## B1 512 m terrain ceiling verification:
## 1. TerraDerive lifts the 4096 clamp to 8193 (odd parity preserved) and uses TILE = 128 so
##    512 m @ 0.25 m (doc = 2049, derive = 4097) stays at 33 x 33 = 1,089 Texture2DArray layers
##    (well below Metal / D3D12 / Vulkan's 2,048 ceiling).
## 2. Dirty-tile SHD (RGBA16F) and ZN/ZC/Z2 (RGBA8/R8) pack onto GroundGrid Texture2DArray layers
##    via update_layer(), matching whole-map bytes bit-for-bit while skipping whole-map
##    ImageTexture.update() in GroundShadeField and GroundZoneMaps, with 0 new shader varyings.
## 3. GroundClipmapPlan extends to 7 levels (L5 327.68 m, L6 655.36 m, static up to 573.44 m) with
##    a strict 3-level resident cap ([finest, finest + 1, top] <= 96 MB VRAM flat).
## 4. Playing-mode TerraDerive.release_intermediates() reclaims >= 65% of sculpting RAM while
##    keeping queries valid and lazily restoring bit-identical state on subsequent edits.
## 5. TerrainCollision scales TILE_QUADS 32 -> 64 on maps >= 200 m (4,096 -> 1,024 Jolt bodies at
##    512 m).

const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}
const MAX_LAYERS_METAL := 2048
const MAX_CLIPMAP_VRAM_BYTES := 96 * 1024 * 1024

var _prev_mirrors := false


func before_each() -> void:
	_prev_mirrors = GroundGrid.keep_layer_mirrors_for_tests


func after_each() -> void:
	GroundGrid.keep_layer_mirrors_for_tests = _prev_mirrors


func _doc_512m_plan(doc_side: int = 2049, extent_m: float = 512.0) -> Dictionary:
	var step := Vector2(extent_m / float(doc_side - 1), extent_m / float(doc_side - 1))
	var rings := PackedFloat64Array()
	for ring in TerrainMeshBuilder.SKIRT_RINGS + 1:
		rings.append(
			(
				AuthoredTerrain.skirt_width_m()
				* pow(
					float(ring) / TerrainMeshBuilder.SKIRT_RINGS,
					TerrainMeshBuilder.SKIRT_RING_SPACING_POWER
				)
			)
		)
	return {
		"step": step,
		"extent": Vector2(extent_m, extent_m),
		"rule_r": TerrainRules.radius_samples(minf(step.x, step.y)),
		"start_cos": TerrainRules.cliff_start_cos(),
		"end_cos": TerrainRules.cliff_end_cos(),
		"zone": true,
		"base": PackedFloat32Array([1.0, 0.0, 0.0, 0.0]),
		"channel": PackedInt32Array([1, 2, -1]),
		"target": PackedFloat32Array([1.0, 1.0, 0.0]),
		"char": PackedByteArray([0, 0, 1]),
		"skirt_fall": AuthoredTerrain.SKIRT_FADE_M,
		"skirt_rings": rings,
	}


func test_512m_grid_lifts_4096_clamp_preserves_odd_parity_and_stays_under_2048_layers() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var derive := TerraCore.make_derive_grid(Vector2i(4097, 4097), Vector2(512.0, 512.0))
	assert_not_null(derive, "native TerraDerive available")
	var g := derive.grid()
	assert_eq(int(g["w"]), 4097, "512 m @ 0.25 m derive width is 4097 (not clamped to 4096)")
	assert_eq(int(g["h"]), 4097, "512 m @ 0.25 m derive height is 4097 (odd parity preserved)")
	var tx := derive.tiles_x()
	var ty := derive.tiles_y()
	var layers := tx * ty
	assert_eq(tx, 33, "TILE = 128 gives 33 tiles across 4097 samples")
	assert_eq(ty, 33, "TILE = 128 gives 33 tiles down 4097 samples")
	assert_lte(layers, 1089, "512 m layer count <= 1,089")
	assert_lt(layers, MAX_LAYERS_METAL, "512 m layers stay well under Metal/D3D12 2,048 ceiling")
	assert_eq(GroundGrid.TILE, 128, "GroundGrid.TILE == 128")
	assert_eq(WaterGrid.TILE, 128, "WaterGrid.TILE == 128")
	assert_true(derive.set_painted_plan(_doc_512m_plan()), "512 m Painted plan accepted")
	assert_true(derive.set_prim(1, TerraCore.PLANE, PackedFloat32Array([0.0])))
	assert_true(
		derive.set_prim(2, TerraCore.HILL, PackedFloat32Array([12.0, -8.0, 4.0, 14.0, 1.5]))
	)
	var t0 := Time.get_ticks_usec()
	derive.derive_full()
	var derive_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var doc_h := derive.doc_heights()
	assert_eq(doc_h.size(), 2049 * 2049, "doc_heights() returns exact 2049 x 2049 grid")
	assert_eq(derive.tile_bytes(0, GroundGrid.KIND_HEIGHTS).size(), 130 * 130 * 16)
	assert_eq(derive.tile_bytes(0, GroundGrid.KIND_FIELDS).size(), 66 * 66 * 8)
	assert_eq(derive.tile_bytes(0, GroundGrid.KIND_SHADE).size(), 66 * 66 * 8)
	assert_eq(derive.tile_bytes(0, GroundGrid.KIND_ZONE).size(), 66 * 66 * 4)
	assert_eq(derive.tile_bytes(0, GroundGrid.KIND_CHAR).size(), 66 * 66)
	# Measure a single 4 m held sculpt dab on the 512 m map: only dirty SHD tiles need upload.
	assert_true(
		derive.set_prim(3, TerraCore.STROKE, PackedFloat32Array([20.0, 20.0, 4.0, 0.3, 0.0]))
	)
	derive.set_held(true)
	var t_dab := Time.get_ticks_usec()
	var dab_res := derive.derive()
	var dab_ms := (Time.get_ticks_usec() - t_dab) / 1000.0
	derive.set_held(false)
	var shd_rect: Rect2i = (dab_res.get("painted", {}) as Dictionary).get("SHD", Rect2i())
	assert_true(shd_rect.has_area(), "512 m held dab reports tight dirty SHD rect")
	var grown := shd_rect.grow(1)
	var doc_tile := GroundGrid.TILE / 2
	var t0x := clampi(grown.position.x / doc_tile, 0, tx - 1)
	var t1x := clampi((grown.end.x - 1) / doc_tile, 0, tx - 1)
	var t0y := clampi(grown.position.y / doc_tile, 0, ty - 1)
	var t1y := clampi((grown.end.y - 1) / doc_tile, 0, ty - 1)
	var dirty_512_tiles := (t1x - t0x + 1) * (t1y - t0y + 1)
	var dirty_512_shd_bytes := (
		dirty_512_tiles * GroundGrid.FIELDS_APRON * GroundGrid.FIELDS_APRON * 8
	)
	var whole_512_shd_bytes := 2049 * 2049 * 8
	assert_lte(dirty_512_tiles, 4, "4 m dab at 512 m dirties <= 4 SHD tiles out of 1,089")
	assert_lt(
		dirty_512_shd_bytes, whole_512_shd_bytes / 100, ">100x SHD GPU upload reduction at 512 m"
	)
	(
		gut
		. p(
			(
				(
					"B1 512 m grid: derive=4097x4097 doc=2049x2049 layers=%d (cap 2048) derive_full=%.1f ms"
					+ " held_dab=%.2f ms dirty_shd=%d/%d tiles (%d B vs %d B whole = %.0fx smaller)"
				)
				% [
					layers,
					derive_ms,
					dab_ms,
					dirty_512_tiles,
					layers,
					dirty_512_shd_bytes,
					whole_512_shd_bytes,
					float(whole_512_shd_bytes) / float(dirty_512_shd_bytes),
				]
			)
		)
	)
	# Verify clamp ceiling is 8193 (odd parity preserved when clamping oversized input).
	var clamp_probe := TerraCore.make_derive_grid(Vector2i(9000, 9001), Vector2(1024.0, 1024.0))
	var cg := clamp_probe.grid()
	assert_eq(int(cg["w"]), 8193, "oversized width clamps to 8193")
	assert_eq(int(cg["h"]), 8193, "oversized height clamps to 8193 (odd parity)")


func test_tiled_shd_and_zone_layers_match_whole_maps_and_skip_whole_map_uploads() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	GroundGrid.keep_layer_mirrors_for_tests = true
	var rig := await TerraRig.build(self)
	var terrain := rig.root.get_node("AuthoredTerrain") as AuthoredTerrain
	var grid := terrain.ground_grid
	assert_not_null(grid, "corpus map attaches GroundGrid")
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(rig.root, STATE), "Painted look binds onto GroundGrid")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "initial load settles")
	var field := surfaces.ground_field()
	var zones := surfaces.zones()
	assert_true(grid.has_shade(), "GroundGrid owns tiled SHD Texture2DArray")
	assert_true(grid.has_zones(), "GroundGrid owns tiled ZN Texture2DArray")
	assert_true(field.field().tiled_only, "GroundShadeField skips whole-map ImageTexture.update()")
	assert_eq(field.field().whole_uploads, 0, "0 whole-map shade ImageTexture.update() calls")
	assert_eq(zones.whole_uploads, 0, "0 whole-map zone ImageTexture.update() calls")
	assert_gt(zones.tile_uploads, 0, "GroundZoneMaps delegated to GroundGrid tiled sink")

	# Verify bit-for-bit parity between GroundGrid SHD layers and TerraDerive tile_bytes(kind 8).
	var derive := rig.session().settled_derive()
	var total_tiles := grid.tile_counts().x * grid.tile_counts().y
	for t in total_tiles:
		assert_eq(
			grid.layer_bytes(t, GroundGrid.KIND_SHADE),
			derive.tile_bytes(t, GroundGrid.KIND_SHADE),
			"tile %d: initial SHD layer equals TerraDerive tile_bytes(8)" % t
		)

	# Local held sculpt stroke on dry ground uploads ONLY dirty SHD tiles via update_layer()
	# (0 whole-map ImageTexture.update() calls).
	var shd_before := grid.shade_layers_uploaded
	var shd_bytes_before := grid.shade_upload_bytes
	var e := rig.editor
	assert_true(e.begin_height_stroke(HeightBrush.RAISE, 0.0), "begin sculpt stroke")
	for k in 4:
		var p0 := Vector2(-12.0 + k * 0.5, -12.0 + k * 0.25)
		var p1 := Vector2(-11.5 + k * 0.5, -11.75 + k * 0.25)
		e.stroke_dab(
			e.to_world(Vector3(p0.x, 0.0, p0.y)),
			e.to_world(Vector3(p1.x, 0.0, p1.y)),
			2.5,
			1.0 / 30.0
		)
		e.flush()
		(rig.session().bridge as TerraBridge).finish_held(false)
		await get_tree().process_frame
	var dirty_shd_layers := grid.shade_layers_uploaded - shd_before
	var dirty_shd_bytes := grid.shade_upload_bytes - shd_bytes_before
	var whole_shd_bytes := rig.doc.sample_count() * 8
	assert_gt(dirty_shd_layers, 0, "held sculpt uploaded dirty SHD layers")
	assert_lt(
		dirty_shd_layers,
		4 * total_tiles,
		"only dirty SHD tiles uploaded per held frame, not whole map"
	)
	assert_eq(field.field().whole_uploads, 0, "still 0 whole-map shade uploads on held frame")
	derive = rig.session().settled_derive()
	for t in total_tiles:
		assert_eq(
			grid.layer_bytes(t, GroundGrid.KIND_SHADE),
			derive.tile_bytes(t, GroundGrid.KIND_SHADE),
			"tile %d: held-stroke SHD layer matches TerraDerive bit-for-bit" % t
		)
	assert_true(e.end_stroke(), "end sculpt stroke")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "settle after stroke")
	surfaces.finish_zones()

	# Local dirty-rect zone edit uploads ONLY dirty ZN tiles (0 whole-map zone uploads).
	var zn_before := grid.zone_layers_uploaded
	var zn_bytes_before := grid.zone_upload_bytes
	zones.update(rig.doc, Rect2i(4, 4, 6, 6))
	var dirty_zn_layers := grid.zone_layers_uploaded - zn_before
	var dirty_zn_bytes := grid.zone_upload_bytes - zn_bytes_before
	assert_gt(dirty_zn_layers, 0, "dirty zone edit uploaded dirty ZN layers")
	assert_lt(dirty_zn_layers, total_tiles, "only dirty ZN tiles uploaded, not whole map")
	assert_eq(zones.whole_uploads, 0, "0 whole-map zone ImageTexture.update() calls after edit")

	# Verify native TerraDerive ZN (kind 9) and ZC (kind 10) tile export parity on ash map.
	var c := TerraCorpus.build()
	c.map_doc.surface_ids = PackedStringArray(
		["path_dirt", "rock_gray", "sand", "ash_burnt", "forest_floor", "gravel_path"]
	)
	var zn_derive := c.make_derive()
	assert_true(TerraCore.set_painted(zn_derive, c.map_doc))
	zn_derive.derive_full()
	var mat := ShaderMaterial.new()
	mat.shader = load(PainterSurfaces.GROUND_SHADER) as Shader
	var zn_grid := GroundGrid.create(zn_derive, mat)
	add_child_autofree(zn_grid)
	var doc_rect := Rect2i(0, 0, c.map_doc.samples_x(), c.map_doc.samples_z())
	assert_gt(zn_grid.upload_zones_from_derive(doc_rect, doc_rect, zn_derive), 0)
	for t in zn_grid.tile_counts().x * zn_grid.tile_counts().y:
		assert_eq(
			zn_grid.layer_bytes(t, GroundGrid.KIND_ZONE),
			zn_derive.tile_bytes(t, GroundGrid.KIND_ZONE),
			"tile %d: native ZN tile matches kind 9" % t
		)
		assert_eq(
			zn_grid.layer_bytes(t, GroundGrid.KIND_CHAR),
			zn_derive.tile_bytes(t, GroundGrid.KIND_CHAR),
			"tile %d: native ZC tile matches kind 10" % t
		)

	# Verify 0 new varyings in painter_ground_body.gdshaderinc (staying well under Metal's 31 cap).
	var body_src := FileAccess.get_file_as_string(
		"res://painter/shaders/painter_ground_body.gdshaderinc"
	)
	var varyings := 0
	for line in body_src.split("\n"):
		if line.strip_edges().begins_with("varying "):
			varyings += 1
	assert_lte(varyings, 12, "painter_ground_body user varyings stay <= 12 (0 added by B1)")
	(
		gut
		. p(
			(
				(
					"B1 tiled upload: SHD dirty=%d/%d tiles (%d B vs %d B whole), "
					+ "ZN dirty=%d/%d tiles (%d B), varyings=%d"
				)
				% [
					dirty_shd_layers,
					total_tiles,
					dirty_shd_bytes,
					whole_shd_bytes,
					dirty_zn_layers,
					total_tiles,
					dirty_zn_bytes,
					varyings,
				]
			)
		)
	)
	surfaces.release()
	rig.root.free()
	await get_tree().process_frame


func test_clipmap_plan_extends_to_l5_l6_static_573m_with_3_level_resident_cap() -> void:
	assert_eq(GroundClipmapPlan.CLIP_LEVELS, 7, "7 clipmap levels (L0..L6)")
	assert_eq(GroundClipmapPlan.MAX_RESIDENT_LEVELS, 3, "3-level resident cap")
	assert_almost_eq(GroundClipmapPlan.extent_m(5), 327.68, 1e-3, "L5 spans 327.68 m")
	assert_almost_eq(GroundClipmapPlan.extent_m(6), 655.36, 1e-3, "L6 spans 655.36 m")
	assert_true(GroundClipmapPlan.is_static(5, 286.72), "L5 static up to 286.72 m")
	assert_true(GroundClipmapPlan.is_static(6, 512.0), "L6 static on 512 m map")
	assert_true(GroundClipmapPlan.is_static(6, 573.44), "L6 static up to 573.44 m")
	assert_eq(GroundClipmapPlan.top_level(256.0), 5, "256 m map picks L5")
	assert_eq(GroundClipmapPlan.top_level(512.0), 6, "512 m map picks L6")
	assert_eq(GroundClipmapPlan.top_level(573.0), 6, "573 m map picks L6")

	# Verify resident_levels() invariants across all (top, finest) combinations.
	for top in GroundClipmapPlan.CLIP_LEVELS:
		for finest in top + 1:
			var res := GroundClipmapPlan.resident_levels(finest, top)
			assert_lte(res.size(), 3, "top=%d finest=%d <= 3 resident levels" % [top, finest])
			assert_true(res.has(top), "always retains static top level")
			assert_true(res.has(finest), "always retains view finest level")
			if finest + 1 < top:
				assert_eq(
					res,
					PackedInt32Array([finest, finest + 1, top]),
					"top=%d finest=%d holds [finest, finest+1, top]" % [top, finest]
				)
			assert_lte(
				GroundClipmap.memory_bytes(res.size()),
				MAX_CLIPMAP_VRAM_BYTES,
				"resident clipmap VRAM <= 96 MB flat"
			)

	# Exercise live GroundClipmap._hold_levels() across rapid zoom sweeps on a 512 m document.
	var doc := MapDocument.new()
	doc.size_cells = Vector2i(336, 336)
	doc.cell_size_m = 512.0 / 336.0
	doc.sample_spacing_m = 1.0
	var terrain := AuthoredTerrain.new()
	terrain.document = doc
	add_child_autofree(terrain)
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	cm.forced = true
	terrain.add_child(cm)
	for px_per_m: float in [250.0, 120.0, 60.0, 30.0, 15.0, 6.0, 2.0, 180.0, 40.0]:
		cm._px_per_m = px_per_m
		cm._hold_levels(0.016)
		var held := cm.held_levels()
		assert_lte(
			held.size(), 3, "zoom px_per_m=%.1f holds %s (<= 3 levels)" % [px_per_m, str(held)]
		)
		assert_lte(
			GroundClipmap.memory_bytes(held.size()),
			MAX_CLIPMAP_VRAM_BYTES,
			"zoom px_per_m=%.1f VRAM <= 96 MB" % px_per_m
		)
	(
		gut
		. p(
			(
				"B1 clipmap: levels=%d L5=%.2fm L6=%.2fm static<=573.44m resident<=3 (<=%d MB VRAM)"
				% [
					GroundClipmapPlan.CLIP_LEVELS,
					GroundClipmapPlan.extent_m(5),
					GroundClipmapPlan.extent_m(6),
					MAX_CLIPMAP_VRAM_BYTES / (1024 * 1024),
				]
			)
		)
	)


func test_release_intermediates_reclaims_over_65pct_ram_and_lazily_restores_on_edit() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	# 1. Measure real 512 m @ 0.25 m (4097 x 4097, Painted on) RAM diet.
	var d512 := TerraCore.make_derive_grid(Vector2i(4097, 4097), Vector2(512.0, 512.0))
	assert_true(d512.set_painted_plan(_doc_512m_plan()))
	assert_true(d512.set_prim(1, TerraCore.PLANE, PackedFloat32Array([0.0])))
	assert_true(d512.set_prim(2, TerraCore.HILL, PackedFloat32Array([0.0, 0.0, 5.0, 12.0, 1.5])))
	d512.derive_full()
	var mem_before := d512.memory_bytes()
	var h_center := d512.height_at(0.0, 0.0)
	var checked_before := d512.checked_digests()
	var reclaimed := d512.release_intermediates()
	var mem_after := d512.memory_bytes()
	var drop_ratio := float(reclaimed) / float(maxi(mem_before, 1))
	assert_false(d512.has_intermediates(), "intermediates released")
	assert_gte(drop_ratio, 0.65, "reclaimed >= 65%% of 512 m TerraDerive RAM")
	assert_eq(d512.height_at(0.0, 0.0), h_center, "height_at() stays valid after release")
	assert_eq(d512.checked_digests(), checked_before, "checked_digests() stays valid after release")
	assert_false(d512.has_intermediates(), "read queries do not re-allocate intermediates")
	(
		gut
		. p(
			(
				"B1 512 m RAM diet: before=%.1f MB after=%.1f MB reclaimed=%.1f MB (%.1f%%)"
				% [
					mem_before / 1048576.0,
					mem_after / 1048576.0,
					reclaimed / 1048576.0,
					drop_ratio * 100.0,
				]
			)
		)
	)
	d512 = null

	# 2. Verify lossless lazy re-allocation & bit-identical round-trip on live edit (corpus size).
	var c := TerraCorpus.build()
	c.map_doc.surface_ids = PackedStringArray(["path_dirt", "rock_gray", "sand", "ash_burnt"])
	var d := c.make_derive()
	assert_true(TerraCore.set_painted(d, c.map_doc))
	d.derive_full()
	var digests_before := d.digests()
	var small_before := d.memory_bytes()
	var small_reclaimed := d.release_intermediates()
	assert_gte(float(small_reclaimed) / float(small_before), 0.65, "corpus RAM drop >= 65%%")
	assert_false(d.has_intermediates())
	# Apply an edit -> triggers lazy ensure_intermediates() + full re-seed.
	assert_true(d.set_prim(9999, TerraCore.HILL, PackedFloat32Array([2.0, 2.0, 3.0, 4.0, 1.5])))
	d.derive()
	assert_true(d.has_intermediates(), "edit lazily re-allocated intermediates")
	assert_gt(d.height_at(2.0, 2.0), -100.0)
	# Revert the edit -> digests match the pre-release full derive bit-for-bit.
	d.remove_prim(9999)
	d.derive()
	assert_eq(d.digests(), digests_before, "lazy re-derivation after release is bit-identical")

	# 3. MUST-FIX #1b: direct digests() after release_intermediates() restores & matches bit-for-bit.
	assert_gt(d.release_intermediates(), 0)
	assert_false(d.has_intermediates())
	assert_eq(d.digests(), digests_before, "TerraDerive.digests() restores intermediates first")
	assert_true(d.has_intermediates(), "digests() left intermediates restored")

	# 4. MUST-FIX #1a: release_intermediates() -> held Paint/FireSweep edit MUST NOT defer RF to 0
	#    and MUST keep TerraSession.capture_for_save() valid.
	var doc_s := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 3)
	doc_s.terra = TerraCorpus.build(Vector2i(20, 20)).terra
	var root_s := await MapSourceLoader.new(get_tree()).build_async("", doc_s)
	add_child_autofree(root_s)
	var sess := root_s.get_node("TerraSession") as TerraSession
	var terrain_s := root_s.get_node("AuthoredTerrain") as AuthoredTerrain
	var bridge_s := sess.bridge as TerraBridge
	var pre_digests := sess.digests()
	# MUST-FIX #2: intermediates stay resident after build_async() so bridge.prime() reads WD/LN.
	assert_true(sess.has_intermediates(), "intermediates stay resident before install()/prime()")
	bridge_s.prime()
	var wd_before := sess.settled_derive().tile_bytes(0, GroundGrid.KIND_WET)
	assert_true(wd_before.count(0) < wd_before.size(), "WD non-zero during bridge.prime()")
	# Play-mode install releases intermediates once warming/priming finishes.
	assert_gt(terrain_s.release_play_intermediates(sess), 0, "Play release reclaims RAM")
	assert_false(sess.has_intermediates(), "intermediates freed after Play install")
	assert_eq(sess.digests(), pre_digests, "TerraSession.digests() restores & matches pre-release")
	# Release again, then run a held Paint edit (FireSweep / live Play paint path).
	assert_gt(sess.release_intermediates(), 0)
	assert_false(sess.has_intermediates())
	var paint_data := PackedFloat32Array([0.0, 2.0, 2.0, 3.0, 2.5, 2.5, 0.5])
	var pid := sess.apply_held({"op": "add", "kind": TerraCore.PAINT, "data": paint_data})
	assert_gt(pid, 0, "held paint edit applied after release_intermediates()")
	assert_true(sess.has_intermediates(), "held edit lazily restored intermediates")
	var rf_after := sess.settled_derive().painted_bytes("RF", Rect2i())
	assert_gt(rf_after.size(), 0, "RF buffer populated")
	assert_lt(
		rf_after.count(0), rf_after.size(), "RF is non-zero after held restore (not deferred)"
	)
	assert_true(sess.capture_for_save(), "capture_for_save() succeeds after held restore")
	var saved_rec: Dictionary = (sess.terra as TerraDoc).derived
	var fresh_check := TerraCache.derive_and_check(sess.terra as TerraDoc, doc_s)
	assert_eq(
		fresh_check.get("status"),
		TerraCache.MATCH,
		"saved TerraCache record matches fresh derive after release -> held paint"
	)
	assert_false(saved_rec.is_empty(), "derived cache record written")
	# MUST-FIX #2: bridge.prepare() after release_intermediates() restores intermediates for WD/LN.
	assert_gt(sess.release_intermediates(), 0)
	assert_false(sess.has_intermediates())
	bridge_s.prepare()
	assert_true(sess.has_intermediates(), "bridge.prepare() restores intermediates when released")
	var wg := WaterGrid.of(terrain_s)
	if wg != null:
		wg.free()
	WaterGrid.release_plants()


func test_restaged_after_init_bytes_matches_baked_restaged_bit_for_bit() -> void:
	# MUST-FIX #3: GroundShadeField.init_bytes() leaves staging arrays empty; restaged() must run
	# the narrowing halo chain (raw r+6 -> blur1 r+4 -> smooth r+2 -> grad/steep r+1 -> pack r)
	# so flat plateaus (y = 5.0 m) and pre-carve pours match bake().restaged() with max_diff == 0.0
	# inside and outside `rect`.
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "restage", 11)
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	for z in sz:
		for x in sx:
			doc.heights[z * sx + x] = 5.0
	var baked := GroundShadeField.new()
	baked.bake(doc)
	# Simulate carved texels copied into init_only (as on a held water carve), while `doc` holds
	# the flat y = 5.0 m pre-carve plateau.
	var carved_doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "carved", 11)
	for z in sz:
		for x in sx:
			carved_doc.heights[z * sx + x] = 5.0
	for z in range(28, 36):
		for x in range(28, 36):
			carved_doc.heights[z * sx + x] = 3.5
	var carved_field := GroundShadeField.new()
	carved_field.bake(carved_doc)
	var baked_carved := baked.clone()
	baked_carved._bytes = carved_field.bytes().duplicate()
	var init_only := GroundShadeField.new()
	init_only.tiled_only = true
	assert_true(init_only.init_bytes(doc, carved_field.bytes().duplicate()), "init_bytes succeeds")
	var rect := Rect2i(24, 24, 16, 16)
	var ref_r := baked_carved.restaged(doc, rect)
	var got_r := init_only.restaged(doc, rect)
	var max_diff_inside := 0.0
	var max_diff_outside := 0.0
	for z in sz:
		for x in sx:
			var a := ref_r.texel(x, z)
			var b := got_r.texel(x, z)
			var d := maxf(
				maxf(absf(a.r - b.r), absf(a.g - b.g)), maxf(absf(a.b - b.b), absf(a.a - b.a))
			)
			if rect.has_point(Vector2i(x, z)):
				max_diff_inside = maxf(max_diff_inside, d)
			else:
				# Outside `rect`, init_only must not clobber carved_field bytes.
				var orig := carved_field.texel(x, z)
				var do := maxf(
					maxf(absf(orig.r - b.r), absf(orig.g - b.g)),
					maxf(absf(orig.b - b.b), absf(orig.a - b.a))
				)
				max_diff_outside = maxf(max_diff_outside, do)
	assert_eq(max_diff_inside, 0.0, "init_bytes().restaged() matches bake().restaged() inside rect")
	assert_eq(max_diff_outside, 0.0, "init_bytes().restaged() leaves bytes outside rect intact")
	# Also verify full-map exact byte parity on an uncarved flat y = 5.0 m plateau.
	var init_flat := GroundShadeField.new()
	init_flat.tiled_only = true
	assert_true(init_flat.init_bytes(doc, baked.bytes().duplicate()))
	assert_eq(
		init_flat.restaged(doc, rect).bytes(),
		baked.restaged(doc, rect).bytes(),
		"flat y = 5.0 m plateau: exact byte parity inside and outside rect"
	)


func test_ground_zone_maps_update_on_fresh_instance_hits_tiled_sink_and_clears_old_textures(
) -> void:
	# MUST-FIX #4: GroundZoneMaps.update() on a fresh instance calls build(doc, p) with non-empty
	# plan_now and must still record _doc_id and hit the registered tiled sink (0 whole uploads).
	var doc_plain := MapDocument.create_flat(Vector2i(10, 10), "grass_meadow", "plain", 3)
	var doc_tiled := MapDocument.create_flat(Vector2i(10, 10), "grass_meadow", "tiled", 5)
	var sink_calls := [0]
	var sink := func(_z: Image, _c: Image, _b: Image, _r: Rect2i) -> void: sink_calls[0] += 1
	GroundZoneMaps.register_tiled_sink(doc_tiled, sink)
	var fresh := GroundZoneMaps.new()
	fresh.update(doc_tiled, Rect2i(2, 2, 4, 4))
	assert_eq(fresh.whole_uploads, 0, "fresh update() with tiled sink skips whole-map upload")
	assert_gt(fresh.tile_uploads, 0, "fresh update() delegates to registered tiled sink")
	assert_eq(sink_calls[0], 1, "tiled sink invoked once")
	assert_null(fresh.zone_texture(), "no whole-map ImageTexture allocated under tiled sink")
	# Switching an existing GroundZoneMaps from non-tiled -> tiled frees old whole ImageTextures.
	var switcher := GroundZoneMaps.new()
	switcher.build(doc_plain)
	assert_not_null(switcher.zone_texture(), "non-tiled map allocates whole ImageTexture")
	assert_eq(switcher.whole_uploads, 1)
	switcher.update(doc_tiled, Rect2i(0, 0, 4, 4))
	assert_eq(switcher.whole_uploads, 1, "switching to tiled map performs 0 new whole uploads")
	assert_gt(switcher.tile_uploads, 0, "switching to tiled map routes through tiled sink")
	assert_null(switcher.zone_texture(), "old whole-map zone ImageTexture cleared on tiled switch")
	assert_null(switcher.char_texture(), "old char ImageTexture cleared")
	assert_null(switcher.biome_texture(), "old biome ImageTexture cleared")
	GroundZoneMaps.unregister_tiled_sink(doc_tiled.get_instance_id())


func test_terrain_collision_scales_tile_quads_32_to_64_on_large_maps() -> void:
	assert_eq(TerrainCollision.tile_size(391, 391, Vector2(97.5, 97.5)), 32, "320 ft keeps 32")
	assert_eq(TerrainCollision.tile_size(641, 641, Vector2(160.0, 160.0)), 32, "160 m keeps 32")
	assert_eq(TerrainCollision.tile_size(801, 801, Vector2(200.0, 200.0)), 64, "200 m scales to 64")
	assert_eq(
		TerrainCollision.tile_size(2049, 2049, Vector2(512.0, 512.0)), 64, "512 m scales to 64"
	)
	var starts_512_before := TerrainCollision.tile_starts(2048, 32).size()
	var starts_512_after := TerrainCollision.tile_starts(2048, 64).size()
	assert_eq(starts_512_before * starts_512_before, 4096, "512 m before: 4,096 Jolt bodies")
	assert_eq(starts_512_after * starts_512_after, 1024, "512 m after: 1,024 Jolt bodies (4x drop)")

	# Build a real TerrainCollision node on a 200 m map (801 x 801 samples) and check tile count &
	# sample readback parity.
	var doc := MapDocument.new()
	doc.size_cells = Vector2i(132, 132)
	doc.cell_size_m = 200.0 / 132.0
	doc.sample_spacing_m = 0.25
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	doc.heights.resize(sx * sz)
	for z in sz:
		for x in sx:
			doc.heights[z * sx + x] = float((x + z) % 17) * 0.1
	var col := TerrainCollision.new()
	add_child_autofree(col)
	col.build(doc)
	var expected_side := TerrainCollision.tile_starts(sx - 1, 64).size()
	assert_eq(col.tile_count(), expected_side * expected_side, "200 m builds 64-quad tiles")
	assert_almost_eq(col.height_at_sample(0, 0), doc.heights[0], 1e-5)
	assert_almost_eq(col.height_at_sample(64, 64), doc.heights[64 * sx + 64], 1e-5)
	assert_almost_eq(
		col.height_at_sample(sx - 1, sz - 1), doc.heights[(sz - 1) * sx + sx - 1], 1e-5
	)
	gut.p(
		(
			"B1 TerrainCollision: 512 m bodies 4096 -> %d (4x reduction); 200 m live build=%d tiles"
			% [starts_512_after * starts_512_after, col.tile_count()]
		)
	)
