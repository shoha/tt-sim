extends GutTest
## A3 terraforming performance invariants:
## 1. Sculpt undo entries never retain full-map `ground.before` height snapshots, keep RAM bounded
##    across repeated strokes and restore exact heights on undo/redo.
## 2. Dry-hill sculpts far from water skip WaterEditor.refresh() and TerraWaterBodies worker cuts,
##    while strokes near rivers or ponds still rebuild water accurately.
## 3. Incremental per-tile checked_digests() agrees with fresh full rebuilds across local edits,
##    debug_set_sample and undo; per-primitive TerraDoc.digest() agrees with fresh docs across all
##    mutators and direct data replacement.
## 4. MaskStroke allocates sparse per-block working buffers (< 50 KB for a local stroke even on a
##    511 m map) while producing exact paint/thin/clear/fire results and undo/redo diffs.

const FOREST := "temperate_forest_summer_s1"
const MEADOW := "alpine_meadow_summer_s1"

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	TerraRig.free_all(_rigs)


func _rig() -> TerraRig:
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the corpus map loads")
	return rig


func _raise(rig: TerraRig, a: Vector2, b: Vector2, radius := 2.0, frames := 4) -> bool:
	var e := rig.editor
	if not e.begin_height_stroke(HeightBrush.RAISE, 0.0):
		return false
	for k in frames:
		var p0 := a.lerp(b, float(k) / float(frames))
		var p1 := a.lerp(b, float(k + 1) / float(frames))
		e.stroke_dab(
			e.to_world(Vector3(p0.x, 0.0, p0.y)),
			e.to_world(Vector3(p1.x, 0.0, p1.y)),
			radius,
			1.0 / 30.0
		)
		e.flush()
	return e.end_stroke()


func test_sculpt_undo_strips_ground_before_stays_bounded_and_restores_exact_heights() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig()
	var snapshots: Array[PackedFloat32Array] = [rig.doc.heights.duplicate()]
	const STROKES := 24
	for s in STROKES:
		var x := -10.0 + float(s % 6) * 3.0
		@warning_ignore("integer_division")
		var z := -10.0 + float(s / 6) * 3.0
		assert_true(_raise(rig, Vector2(x, z), Vector2(x + 0.6, z), 1.8, 3), "stroke %d" % s)
		assert_true(await TerraRig.settle(get_tree(), [rig]), "settle %d" % s)
		snapshots.append(rig.doc.heights.duplicate())
	assert_eq(rig.history.undo_count(), STROKES, "all strokes recorded")
	var undo_stack: Array = rig.history.get("_undo")
	for entry: Dictionary in undo_stack:
		var args := (entry.redo as Callable).get_bound_arguments()
		assert_false(args.is_empty(), "gesture bound")
		var g: Dictionary = args[0]
		var ground: Dictionary = g.get("ground", {})
		assert_false(ground.has("before"), "ground record never retains full-map heights")
	# Bounded accounting: 24 small strokes hold a few KB of dab floats, never full-map heights.
	var one_height_map_bytes := rig.doc.sample_count() * 4
	assert_lt(rig.history.held_bytes(), one_height_map_bytes, "undo bytes far below one height map")
	# Lossless undo/redo round-trip back to the initial heights and forward again.
	for step_back in 6:
		rig.history.undo()
		assert_true(await TerraRig.settle(get_tree(), [rig]), "undo %d" % step_back)
		var want: PackedFloat32Array = snapshots[STROKES - 1 - step_back]
		assert_eq(rig.doc.heights, want, "exact heights after undo %d" % step_back)
	for step_fwd in 6:
		rig.history.redo()
		assert_true(await TerraRig.settle(get_tree(), [rig]), "redo %d" % step_fwd)
		var want: PackedFloat32Array = snapshots[STROKES - 5 + step_fwd]
		assert_eq(rig.doc.heights, want, "exact heights after redo %d" % step_fwd)


func test_record_gesture_defensively_strips_ground_before_and_counts_splice_inserts() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig()
	var fake_ground := {"rect": Rect2i(0, 0, 4, 4), "before": rig.doc.heights.duplicate()}
	var insert_data := PackedFloat32Array([1.0, 2.0, 3.0, 4.0, 5.0])
	var splice_edit := {
		"op": "splice",
		"remove": [],
		"insert": [{"id": 999, "kind": TerraCore.HILL, "flags": 0, "data": insert_data}],
		"at": 0,
		"next_id": 1000,
	}
	var before_bytes := rig.history.held_bytes()
	var g := rig.editor.terra.record_gesture("Test", [splice_edit], [], fake_ground)
	assert_false(fake_ground.has("before"), "ground.before erased in place")
	assert_same(g.ground, fake_ground, "ground dictionary identity preserved for deferred fill")
	assert_eq(
		rig.history.held_bytes() - before_bytes,
		insert_data.size() * 4,
		"splice insert floats accounted in AuthoringHistory bytes"
	)


func test_dry_hill_sculpt_skips_water_refresh_and_bodies_cut_while_wet_sculpt_updates() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(Vector2i(32, 32), "grass", "v", 7)
	var rig := await TerraRig.over(self, doc)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "flat map settles")
	# Place one river near z = -14 m so the opposite side (z = +14 m) is well outside water reach.
	var river_line := PackedVector2Array([Vector2(-10.0, -14.0), Vector2(10.0, -14.0)])
	assert_gt(
		rig.editor.terra.carve_river(river_line, PackedFloat32Array([1.2]), WaterBody.Depth.WAIST),
		0,
		"river carved"
	)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "river settles")
	var bodies := rig.root.get_node(TerraWaterBodies.NODE_NAME) as TerraWaterBodies
	assert_not_null(bodies)
	bodies.finish()
	var landed_before := bodies.landed
	var far_rect := MaskBrush.capsule_rect(doc, Vector2(0.0, 14.0), Vector2(2.0, 14.0), 2.0)
	var near_rect := MaskBrush.capsule_rect(doc, Vector2(0.0, -14.0), Vector2(2.0, -14.0), 2.0)
	assert_false(WaterEditor.touches_water(doc, far_rect), "far hill misses river reach + shore")
	assert_true(WaterEditor.touches_water(doc, near_rect), "near bank hits river reach + shore")
	assert_true(WaterEditor.touches_water(doc, Rect2i()), "empty rect conservatively refreshes")
	# Dry-hill sculpt with worker water editor: WaterEditor.refresh skips and TerraWaterBodies cuts 0.
	rig.editor.water.use_worker = true
	assert_true(_raise(rig, Vector2(0.0, 14.0), Vector2(2.0, 14.0), 2.0, 4), "dry hill raise")
	assert_false(rig.editor.water.is_working(), "dry-hill sculpt starts no WaterEditor worker")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "dry hill settles")
	bodies.finish()
	assert_eq(bodies.landed, landed_before, "dry-hill sculpt cuts no water body tiles")
	# Near-water sculpt: WaterEditor.touches_water is true and TerraWaterBodies follows accurately.
	assert_true(_raise(rig, Vector2(0.0, -14.0), Vector2(2.0, -14.0), 2.0, 6), "bank raise")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "bank raise settles")
	bodies.finish()
	assert_gt(bodies.landed, landed_before, "near-water sculpt updates water body tiles")
	var fresh := TerraWaterBodies.new()
	fresh.follow(rig.session().settled_derive(), doc)
	fresh.finish()
	assert_eq(bodies.bodies().size(), fresh.bodies().size(), "same tile count as fresh cut")
	fresh.free()


func test_touches_water_detects_pond_within_shore_reach() -> void:
	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass", "v", 3)
	doc.water_bodies = [WaterBody.pond(1, WaterBody.Depth.WAIST, 0.0)]
	doc.pond_mask.resize(doc.sample_count())
	var cx := doc.samples_x() / 2
	var cz := doc.samples_z() / 2
	doc.pond_mask[doc.sample_index(cx, cz)] = 1
	assert_true(
		WaterEditor.touches_water(doc, Rect2i(cx + 4, cz, 2, 2)), "within shore pad of pond sample"
	)
	assert_false(
		WaterEditor.touches_water(doc, Rect2i(0, 0, 4, 4)), "far corner misses pond sample"
	)


func test_incremental_checked_digests_and_per_prim_doc_digest_match_fresh_builds() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var c := TerraCorpus.build(TerraRig.CELLS)
	var derive := TerraCache.derive_for(c.terra, c.map_doc)
	var d0 := derive.checked_digests()
	# Add, append, replace, debug_set_sample, remove: each must equal a fresh rebuild.
	var p := c.at(20.0, 20.0)
	var id := c.terra.add(TerraCore.STROKE, PackedFloat32Array([p.x, p.y, 2.5, 0.2, 0.0]))
	assert_true(derive.set_prim(id, TerraCore.STROKE, c.terra.find(id)["data"]))
	derive.derive()
	assert_eq(
		derive.checked_digests(),
		TerraCache.derive_for(c.terra, c.map_doc).checked_digests(),
		"after add"
	)
	var extra := PackedFloat32Array([p.x + 1.0, p.y, 2.5, 0.2, 0.0])
	assert_true(c.terra.append(id, extra))
	derive.append_dabs(id, extra)
	derive.derive()
	assert_eq(
		derive.checked_digests(),
		TerraCache.derive_for(c.terra, c.map_doc).checked_digests(),
		"after append"
	)
	# debug_set_sample invalidates that tile in checked_digests immediately.
	var before_dbg := derive.checked_digests()
	derive.call("debug_set_sample", "H2", 10, 10, 12.345, false)
	var after_dbg := derive.checked_digests()
	assert_ne(after_dbg.H2, before_dbg.H2, "debug_set_sample moves incremental H2 checked digest")
	# Remove and derive_full returns to exact initial checked_digests.
	c.terra.remove(id)
	derive.remove_prim(id)
	derive.derive_full()
	assert_eq(derive.checked_digests(), d0, "after remove + full derive")

	# Per-prim TerraDoc.digest(): cached digest equals fresh uncached copy across every mutator
	# and direct p["data"] replacement.
	var grid := TerraCore.grid_for(c.map_doc)
	var sz: Vector2i = grid["size"]
	var ext: Vector2 = grid["extent"]
	var fresh_doc := MapTerrainIO.decode(MapTerrainIO.encode(c.terra))["terra"] as TerraDoc
	assert_eq(c.terra.digest(sz, ext), fresh_doc.digest(sz, ext), "cached matches fresh decoded")
	var mutated := c.terra.duplicate()
	var d_before := mutated.digest(sz, ext)
	var raw: PackedFloat32Array = mutated.prims[1]["data"].duplicate()
	raw[0] += 0.125
	mutated.prims[1]["data"] = raw
	var decoded_mut := MapTerrainIO.decode(MapTerrainIO.encode(mutated))["terra"] as TerraDoc
	assert_ne(mutated.digest(sz, ext), d_before, "direct data replacement invalidates cache")
	assert_eq(mutated.digest(sz, ext), decoded_mut.digest(sz, ext), "matches uncached decode")
	# In-place PackedFloat32Array mutation (and via an alias or across duplicate()) must never
	# return a stale cached digest.
	var d_after_rep := mutated.digest(sz, ext)
	mutated.prims[1]["data"][0] += 0.125
	var decoded_inplace := MapTerrainIO.decode(MapTerrainIO.encode(mutated))["terra"] as TerraDoc
	assert_ne(mutated.digest(sz, ext), d_after_rep, "in-place element write invalidates cache")
	assert_eq(
		mutated.digest(sz, ext),
		decoded_inplace.digest(sz, ext),
		"in-place mutation matches uncached decode"
	)
	# Mutate in place via alias before duplicate() without re-digesting first.
	var alias: PackedFloat32Array = mutated.prims[1]["data"]
	var d_before_alias := mutated.digest(sz, ext)
	alias[0] += 0.25
	var dup_after_alias := mutated.duplicate()
	var decoded_alias := MapTerrainIO.decode(MapTerrainIO.encode(mutated))["terra"] as TerraDoc
	assert_ne(mutated.digest(sz, ext), d_before_alias, "alias write invalidates original cache")
	assert_eq(
		dup_after_alias.digest(sz, ext),
		decoded_alias.digest(sz, ext),
		"duplicate taken after in-place mutation never serves stale hash"
	)
	# Prune stale cache entries if prims is shrunk directly.
	var before_pop := mutated.prims.size()
	mutated.prims.pop_back()
	mutated.digest(sz, ext)
	assert_eq((mutated.get("_prim_hashes") as Dictionary).size(), before_pop - 1, "cache pruned")


func test_mask_stroke_working_buffers_are_sparse_and_exact() -> void:
	# 511 m map: 2045 x 2045 = 4.18M samples (full-map MaskStroke buffers used to be 71.1 MB).
	var doc := MapDocument.new()
	doc.size_cells = Vector2i(335, 335)
	doc.cell_size_m = 511.0 / 335.0
	doc.heights.resize(doc.sample_count())
	doc.biome_ids = PackedStringArray([FOREST])
	doc.biome_slots.resize(doc.sample_count())
	doc.biome_density.resize(doc.sample_count())
	var stroke := MaskStroke.begin(doc, MaskBrush.PAINT, FOREST)
	assert_not_null(stroke)
	assert_eq(stroke.working_bytes(), 0, "begin() allocates zero working arrays")
	assert_true(stroke.dab(Vector2.ZERO, Vector2(1.0, 0.5), 4.0, 0.25))
	assert_lt(stroke.working_bytes(), 50 * 1024, "local 4 m brush stroke stays under 50 KB")
	var diff := stroke.finish()
	assert_false(diff.is_empty(), "diff recorded")
	assert_eq(stroke.working_bytes(), 0, "finish() clears working tiles")
	# Multi-block contest + base-map erase + undo/redo exactness on a smaller map.
	var small := MapDocument.create_flat(Vector2i(24, 24), "grass", "v", 17)
	small.has_base_map = true
	var p1 := MaskStroke.begin(small, MaskBrush.PAINT, FOREST)
	p1.dab(Vector2(-4.0, -4.0), Vector2(4.0, 4.0), 3.0, 1.5)
	p1.finish()
	var snap_before := {
		"ids": small.biome_ids.duplicate(),
		"slots": small.biome_slots.duplicate(),
		"density": small.biome_density.duplicate(),
		"erase": small.erase_mask.duplicate(),
	}
	var p2 := MaskStroke.begin(small, MaskBrush.PAINT, MEADOW)
	for k in 8:
		p2.dab(Vector2(-2.0, -2.0), Vector2(3.0, 2.0), 3.5, 0.15)
	var d2 := p2.finish()
	var snap_after := {
		"ids": small.biome_ids.duplicate(),
		"slots": small.biome_slots.duplicate(),
		"density": small.biome_density.duplicate(),
		"erase": small.erase_mask.duplicate(),
	}
	assert_ne(snap_after.density, snap_before.density)
	MaskStroke.apply_diff(small, d2, false)
	assert_eq(small.biome_slots, snap_before.slots, "undo slots")
	assert_eq(small.biome_density, snap_before.density, "undo density")
	assert_eq(small.erase_mask, snap_before.erase, "undo erase")
	MaskStroke.apply_diff(small, d2, true)
	assert_eq(small.biome_slots, snap_after.slots, "redo slots")
	assert_eq(small.biome_density, snap_after.density, "redo density")
	assert_eq(small.erase_mask, snap_after.erase, "redo erase")
