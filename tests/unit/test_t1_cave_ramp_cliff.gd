extends GutTest

## T1 end-to-end verification:
## - Pure C++17 kind 21 (Ramp) & kind 22 (Cliff) bit-exact `update == build` across TILE=128 seams
## - Linear vs S-curve ramp geometry, Cliff Q/E drop-side flip, rock-band slope (>50 deg) & scree
## - Serialization round-trip (MapTerrainIO, MapCaveIO / MapDocumentIO, LiveEditCodec)
## - Authoring UI gestures, Sculpt pane controls, undo/redo, and 0.00 MB `ground.before` undo leak
## - Cave authoring tool placement, live mid-sculpt `resnap(doc, false)`, remove & undo/redo
## - Non-destructive Cutaway View toggle across Authoring & Playing HUDs + GameMap
## - VersionGate.PROTOCOL == 6 and TerraCore.NATIVE_VERSION match

const GAME_MAP_SCENE := preload("res://scenes/states/playing/game_map.tscn")
const RampKind := preload("res://utils/terraform/kinds/ramp/ramp_kind.gd")
const CliffKind := preload("res://utils/terraform/kinds/cliff/cliff_kind.gd")

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	for rig in _rigs:
		if is_instance_valid(rig.root):
			rig.root.free()
	_rigs.clear()


func _make_doc_and_derive(cells: Vector2i) -> Dictionary:
	var doc := MapDocument.create_flat(cells, "grass_meadow", "t1", 7)
	var terra := TerraDoc.new()
	doc.terra = terra
	terra.add(TerraCore.PLANE, PackedFloat32Array([1.0, 0.0, 0.0]))
	var d := TerraCore.make_derive(doc)
	for p in terra.prims:
		d.set_prim(int(p["id"]), int(p["kind"]), p["data"])
	TerraCore.set_painted(d, doc)
	d.derive_full()
	return {"doc": doc, "terra": terra, "derive": d}


func _check_update_equals_build(d: TerraDeriveFace, doc: MapDocument, label: String) -> void:
	var inc := d.digests()
	var fresh := TerraCore.make_derive(doc)
	for p in (doc.terra as TerraDoc).prims:
		if not TerraDoc.is_muted(p):
			fresh.set_prim(int(p["id"]), int(p["kind"]), p["data"])
	TerraCore.set_painted(fresh, doc)
	fresh.derive_full()
	assert_eq(inc, fresh.digests(), "%s: incremental update == full build bit-for-bit" % label)


func test_version_gate_protocol_is_6_and_native_version_matches() -> void:
	assert_eq(VersionGate.PROTOCOL, 6, "VersionGate.PROTOCOL bumped to 6 for kind 21/22 + caves")
	assert_eq(TerraCore.NATIVE_VERSION, "terra 55 ramp cliff")
	assert_eq(TerraCore.RAMP, 21)
	assert_eq(TerraCore.CLIFF, 22)
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	assert_eq(TerraCore.native_version(), TerraCore.NATIVE_VERSION)


func test_kind_21_ramp_update_equals_build_across_tile_seams_and_profiles() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	# 24 cells @ 1.524 m -> ~36.6 m -> 147 doc samples -> 293 derive samples (3x3 TILE=128 seams).
	var env := _make_doc_and_derive(Vector2i(24, 24))
	var doc: MapDocument = env["doc"]
	var terra: TerraDoc = env["terra"]
	var d: TerraDeriveFace = env["derive"]
	assert_gte(d.tiles_x(), 3, "grid crosses TILE=128 seams on X")
	assert_gte(d.tiles_y(), 3, "grid crosses TILE=128 seams on Z")

	# Add a Linear ramp spanning across the central TILE=128 seam.
	var lin_data := RampKind.pack(
		Vector3(-6.0, 1.0, 0.0), Vector3(6.0, 5.0, 0.0), 3.0, 2.0, RampKind.CURVE_LINEAR
	)
	var id := terra.add(TerraCore.RAMP, lin_data)
	d.set_prim(id, TerraCore.RAMP, lin_data)
	d.derive()
	_check_update_equals_build(d, doc, "linear ramp across TILE=128 seam")
	assert_almost_eq(d.height_at(-6.0, 0.0), 1.0, 0.02, "start elevation == y0")
	assert_almost_eq(d.height_at(0.0, 0.0), 3.0, 0.02, "midpoint elevation == (y0+y1)/2")
	assert_almost_eq(d.height_at(6.0, 0.0), 5.0, 0.02, "end elevation == y1")
	assert_almost_eq(d.height_at(-3.0, 0.0), 2.0, 0.02, "linear quarter-point == 2.0")
	assert_almost_eq(d.height_at(0.0, 1.0), 3.0, 0.02, "flat cross-section inside ramp width")
	assert_almost_eq(d.height_at(0.0, 6.0), 1.0, 0.01, "ground outside embankment untouched")

	# Switch the same primitive to S-curve and verify smoothstep profile + bit-exactness.
	var sc_data := RampKind.pack(
		Vector3(-6.0, 1.0, 0.0), Vector3(6.0, 5.0, 0.0), 3.0, 2.0, RampKind.CURVE_SCURVE
	)
	terra.replace(id, sc_data)
	d.set_prim(id, TerraCore.RAMP, sc_data)
	d.derive()
	_check_update_equals_build(d, doc, "S-curve ramp replace across TILE=128 seam")
	assert_almost_eq(d.height_at(-3.0, 0.0), 1.625, 0.02, "S-curve quarter-point == 1.625")

	# Remove primitive and verify exact return to base plane.
	terra.remove(id)
	d.remove_prim(id)
	d.derive()
	_check_update_equals_build(d, doc, "ramp remove across TILE=128 seam")


func test_kind_22_cliff_update_equals_build_drop_side_flip_rock_slope_and_scree() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var env := _make_doc_and_derive(Vector2i(24, 24))
	var doc: MapDocument = env["doc"]
	var terra: TerraDoc = env["terra"]
	var d: TerraDeriveFace = env["derive"]

	var pts := PackedVector2Array([Vector2(-8.0, -6.0), Vector2(0.0, 0.0), Vector2(8.0, 6.0)])
	var pos_data := CliffKind.pack(pts, 5.0, 3.5, 5.0, 1.0, 0.8, 0.6)
	var id := terra.add(TerraCore.CLIFF, pos_data)
	d.set_prim(id, TerraCore.CLIFF, pos_data)
	d.derive()
	_check_update_equals_build(d, doc, "cliff drop_side=+1 across TILE=128 seam")

	# Travel (+0.8, +0.6) -> left normal (-0.6, +0.8).
	var left_n := Vector2(-0.6, 0.8)
	var h_high := d.height_at(-2.5 * left_n.x, -2.5 * left_n.y)
	var h_drop := d.height_at(2.5 * left_n.x, 2.5 * left_n.y)
	assert_gt(h_high, 4.8, "high side holds high_y elevation")
	assert_lt(h_drop, 2.2, "drop side falls toward high_y - drop_height")

	# Verify steep rock-band slope (> tan(50 deg) ~= 1.192).
	var h_lip := d.height_at(0.1 * left_n.x, 0.1 * left_n.y)
	var h_face := d.height_at(0.7 * left_n.x, 0.7 * left_n.y)
	var face_slope := (h_lip - h_face) / 0.6
	assert_gt(face_slope, 1.5, "cliff scarp slope triggers rock band (>56 deg)")

	# Verify concave scree foot curvature (second difference > 0).
	var s0 := d.height_at(1.3 * left_n.x, 1.3 * left_n.y)
	var s1 := d.height_at(1.8 * left_n.x, 1.8 * left_n.y)
	var s2 := d.height_at(2.3 * left_n.x, 2.3 * left_n.y)
	assert_gt(s0 - 2.0 * s1 + s2, 0.01, "cliff foot exhibits concave scree curvature")

	# Flip drop_side (+1 -> -1, matching Q/E) and verify mirrored elevation + bit-exactness.
	var neg_data := CliffKind.pack(pts, 5.0, 3.5, 5.0, -1.0, 0.8, 0.6)
	terra.replace(id, neg_data)
	d.set_prim(id, TerraCore.CLIFF, neg_data)
	d.derive()
	_check_update_equals_build(d, doc, "cliff drop_side=-1 flip across TILE=128 seam")
	assert_gt(d.height_at(2.5 * left_n.x, 2.5 * left_n.y), 4.8, "flipped high side holds")
	assert_lt(d.height_at(-2.5 * left_n.x, -2.5 * left_n.y), 2.2, "flipped drop side drops")

	# Narrow cliff (width = 0.5 m < 0.35 / 0.55): must derive cleanly without clamp UB.
	var narrow_data := CliffKind.pack(pts, 5.0, 3.5, 0.5, 1.0, 0.8, 0.6)
	terra.replace(id, narrow_data)
	d.set_prim(id, TerraCore.CLIFF, narrow_data)
	d.derive()
	_check_update_equals_build(d, doc, "narrow 0.5 m cliff across TILE=128 seam")


func test_serialization_round_trip_map_terrain_io_and_caves_io() -> void:
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "t1", 19)
	var terra := TerraDoc.new()
	doc.terra = terra
	terra.add(TerraCore.PLANE, PackedFloat32Array([0.5, 0.0, 0.0]))
	var r_id := terra.add(
		TerraCore.RAMP, RampKind.pack(Vector3(-4.0, 0.5, 0.0), Vector3(4.0, 3.5, 0.0), 3.2, 1.5, 1)
	)
	var c_id := terra.add(
		TerraCore.CLIFF,
		CliffKind.pack(
			PackedVector2Array([Vector2(-5.0, -3.0), Vector2(5.0, -3.0)]),
			4.0,
			3.0,
			4.5,
			-1.0,
			0.75,
			0.5
		)
	)
	var cave_rec := MapCaveIO.record(1, 0, Vector2(0.0, 2.0), 0.5, 4.6, 6.4, 0.5, 2.9, 4.5)
	var h_id := terra.add(
		TerraCore.HOLE, CaveOverhangCollar.hole_polygon(MapCaveIO.collar_spec(cave_rec))
	)
	cave_rec["hole_id"] = h_id
	doc.caves = [cave_rec]

	# MapTerrainIO direct round-trip.
	var encoded := MapTerrainIO.encode(terra)
	var decoded := MapTerrainIO.decode(encoded)
	assert_not_null(decoded["terra"], "MapTerrainIO decodes ramp, cliff, and hole cleanly")
	assert_eq((decoded["warnings"] as PackedStringArray).size(), 0)
	var back_terra := decoded["terra"] as TerraDoc
	assert_eq(back_terra.find(r_id)["kind"], TerraCore.RAMP)
	assert_eq(back_terra.find(c_id)["kind"], TerraCore.CLIFF)
	assert_eq(back_terra.find(h_id)["kind"], TerraCore.HOLE)
	assert_eq(MapTerrainIO.encode(back_terra), encoded, "MapTerrainIO round-trip is byte-exact")

	# Full MapDocumentSnapshot / MapDocumentIO round-trip including caves.json.
	var snap := MapDocumentSnapshot.capture(doc)
	assert_eq(snap.error, "", "MapDocumentSnapshot captures ramp + cliff + caves cleanly")
	var packed := snap.encode()
	assert_eq(packed["error"], "", "MapDocumentSnapshot encodes cleanly")
	var entries: Dictionary = packed["entries"]
	assert_true(entries.has(MapDocumentIO.CAVES_ENTRY), "caves.json written when doc has caves")
	var parsed := MapDocumentIO.parse(entries)
	assert_not_null(parsed["document"], "MapDocumentIO parses ramp + cliff + caves cleanly")
	var back_doc := parsed["document"] as MapDocument
	assert_eq(back_doc.caves.size(), 1, "cave record preserved across save/reload")
	assert_almost_eq(float(back_doc.caves[0]["yaw"]), 0.5, 1e-4, "cave yaw preserved")
	assert_eq(int(back_doc.caves[0]["hole_id"]), h_id, "cave hole_id preserved")


func test_ramp_and_cliff_undo_redo_zero_ground_before_leak_and_live_edit_sync() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var host := await TerraRig.build(self)
	var peer := await TerraRig.build(self)
	_rigs.append_array([host, peer])
	assert_true(await TerraRig.settle(get_tree(), [host, peer]))

	var entries: Array[Dictionary] = []
	host.history.recorded.connect(func(entry: Dictionary) -> void: entries.append(entry))
	var queue := LiveEditCodec.Queue.new(peer.editor)

	var digest_start := host.session().settled_derive().checked_digests()

	# Place Ramp + Cliff via TerraSculpt (the exact paths SculptBrush calls on release).
	var a := host.corpus.at(12.0, 12.0)
	var b := host.corpus.at(22.0, 12.0)
	var ramp_id := host.editor.terra.sculpt.add_ramp(
		Vector3(a.x, 1.0, a.y), Vector3(b.x, 4.5, b.y), 3.0, 2.0, RampKind.CURVE_SCURVE
	)
	assert_gt(ramp_id, 0, "add_ramp succeeded")
	assert_true(await TerraRig.settle(get_tree(), [host]))

	var c0 := host.corpus.at(14.0, 24.0)
	var c1 := host.corpus.at(26.0, 28.0)
	var cliff_id := host.editor.terra.sculpt.add_cliff(
		PackedVector2Array([c0, c1]), 5.0, 3.0, 5.0, -1.0, 0.75, 0.5
	)
	assert_gt(cliff_id, 0, "add_cliff succeeded")
	assert_true(await TerraRig.settle(get_tree(), [host]))
	assert_eq(entries.size(), 2, "one history entry per Ramp / Cliff gesture")

	# Verify 0.00 MB `ground.before` leak on every recorded undo entry!
	for entry in entries:
		var args: Array = (entry["redo"] as Callable).get_bound_arguments()
		var gesture: Dictionary = args[0]
		var ground: Dictionary = gesture.get("ground", {})
		assert_false(ground.has("before"), "zero ground.before height array leak in undo entry")
		assert_lt(int(entry["bytes"]), 4096, "parametric gesture undo entry stays compact (<4 KB)")

	# Stream both ops to peer via LiveEditCodec and verify bit-exact agreement.
	for entry in entries:
		for op in LiveEditCodec.ops_of(entry, host.editor, false):
			assert_eq(queue.push(LiveEditCodec.encode(op)), "", "peer accepts ramp/cliff op")
	assert_true(await TerraRig.settle(get_tree(), [host, peer], queue))
	assert_eq(
		peer.session().settled_derive().checked_digests(),
		host.session().settled_derive().checked_digests(),
		"peer matches host bit-for-bit after ramp & cliff live edits"
	)

	# Undo both gestures and verify exact digest return, then redo and verify match.
	var digest_after := host.session().settled_derive().checked_digests()
	host.history.undo()
	host.history.undo()
	assert_true(await TerraRig.settle(get_tree(), [host]))
	assert_eq(
		host.session().settled_derive().checked_digests(),
		digest_start,
		"undoing ramp & cliff restores exact starting terrain digests"
	)
	host.history.redo()
	host.history.redo()
	assert_true(await TerraRig.settle(get_tree(), [host]))
	assert_eq(
		host.session().settled_derive().checked_digests(),
		digest_after,
		"redoing ramp & cliff restores exact sculpted digests"
	)


func test_sculpt_brush_ramp_and_cliff_gestures_controls_and_flip() -> void:
	var mode := SculptBrush.new()
	var brush := BrushTool.new()
	add_child_autofree(brush)

	# Ramp Shift+wheel width stepping & Linear/S-curve readout.
	mode.tile = TerraSculpt.RAMP
	var w0 := mode.ramp_width
	mode.step(brush, 2)
	assert_gt(mode.ramp_width, w0, "Shift+wheel grows Ramp width")
	mode.ramp_curve = 0
	var lin_text := SculptBrush.ramp_readout(
		Vector3(0, 0, 0), Vector3(10, 2, 0), 0, true, 3.0, 1.524, 5.0, "ft"
	)
	assert_string_contains(lin_text, "Linear")
	assert_string_contains(lin_text, "20%")
	var sc_text := SculptBrush.ramp_readout(
		Vector3(0, 0, 0), Vector3(10, 2, 0), 1, true, 3.0, 1.524, 5.0, "ft"
	)
	assert_string_contains(sc_text, "S-curve")

	# Cliff Q/E drop-side flip & readout.
	mode.tile = TerraSculpt.CLIFF
	assert_true(mode.rotates(), "Cliff claims Q/E for drop-side flip")
	assert_eq(mode.cliff_drop_side, 1.0)
	mode.rotate(brush, 1)
	assert_eq(mode.cliff_drop_side, -1.0, "E flips drop side to right (-1)")
	assert_string_contains(
		SculptBrush.cliff_readout(3.0, mode.cliff_drop_side, 10.0, 1.524, 5.0, "ft"), "Right"
	)
	mode.rotate(brush, -1)
	assert_eq(mode.cliff_drop_side, 1.0, "Q flips drop side back to left (+1)")
	assert_string_contains(
		SculptBrush.cliff_readout(3.0, mode.cliff_drop_side, 10.0, 1.524, 5.0, "ft"), "Left"
	)


func test_cave_tool_placement_resnap_remove_and_undo_redo() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]))

	var digest_before := rig.session().settled_derive().checked_digests()
	var spot := rig.corpus.at(16.0, 18.0)
	var cave_id := rig.editor.caves.place_cave(Vector3(spot.x, 0.0, spot.y), 0.25, 4.6, 6.4, 2.9)
	assert_gt(cave_id, 0, "CaveEditor.place_cave creates cave record + hole primitive")
	assert_true(await TerraRig.settle(get_tree(), [rig]))

	assert_eq(rig.doc.caves.size(), 1)
	var hole_id := int(rig.doc.caves[0]["hole_id"])
	assert_gt(hole_id, 0, "cave pairs with TerraCore.HOLE primitive")
	assert_true(
		rig.session().settled_derive().hole_at(spot.x, spot.y),
		"TerraCore.HOLE cuts terrain heightfield at cave center"
	)
	assert_true(rig.doc.has_holes(), "MapDocument.hole_mask synced after cave placement")

	var view := CaveView.of_map(rig.root)
	assert_not_null(view, "CaveView created on map_root")
	assert_eq(view.collar_count(), 1, "CaveView spawned one CaveOverhangCollar")
	var col := view.collar(cave_id)
	assert_not_null(col)

	# Exercise mid-sculpt visual-only resnap(doc, false) via CaveEditor.resnap_region.
	var sample_pt := rig.doc.world_to_sample(spot).round()
	var rect := Rect2i(int(sample_pt.x) - 4, int(sample_pt.y) - 4, 9, 9)
	var resnapped := rig.editor.caves.resnap_region(rect, false, rig.doc.heights)
	assert_eq(resnapped, 1, "mid-sculpt resnap_region updates intersecting collar visually")

	# Undo placement: removes BOTH the CaveOverhangCollar AND the kind-20 hole!
	rig.history.undo()
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	assert_eq(rig.doc.caves.size(), 0, "undo removes cave record")
	assert_eq(view.collar_count(), 0, "undo removes CaveOverhangCollar node")
	assert_false(
		rig.session().settled_derive().hole_at(spot.x, spot.y),
		"undo restores solid terrain over cave footprint"
	)
	assert_eq(
		rig.session().settled_derive().checked_digests(),
		digest_before,
		"undo returns terrain digests bit-for-bit"
	)

	# Redo restores both cave collar and hole.
	rig.history.redo()
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	assert_eq(rig.doc.caves.size(), 1, "redo restores cave record")
	assert_eq(view.collar_count(), 1, "redo restores CaveOverhangCollar node")
	assert_true(rig.session().settled_derive().hole_at(spot.x, spot.y), "redo re-cuts terrain hole")

	# Explicit removal + undo.
	assert_true(rig.editor.caves.remove_cave(cave_id))
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	assert_eq(rig.doc.caves.size(), 0)
	assert_eq(view.collar_count(), 0)
	assert_false(rig.session().settled_derive().hole_at(spot.x, spot.y))


func test_cutaway_view_non_destructive_toggle_in_authoring_and_playing() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var game_map: GameMap = GAME_MAP_SCENE.instantiate()
	var stand_in := Node.new()
	get_tree().root.add_child(stand_in)
	get_tree().current_scene = stand_in
	add_child_autofree(game_map)
	get_tree().current_scene = null
	stand_in.free()

	# Build a hillside doc with a cave collar inside GameMap.map_container and a BuildingView.
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "t1", 31)
	var terra := TerraDoc.new()
	doc.terra = terra
	terra.add(TerraCore.PLANE, PackedFloat32Array([0.0, 0.0, 0.0]))
	var cave_rec := MapCaveIO.record(1, 2, Vector2(0.0, 0.0), 0.0, 4.6, 6.4, 0.0, 2.9, 4.3)
	terra.add(TerraCore.HOLE, CaveOverhangCollar.hole_polygon(MapCaveIO.collar_spec(cave_rec)))
	doc.caves = [cave_rec]
	var d := TerraCore.make_derive(doc)
	for p in terra.prims:
		d.set_prim(int(p["id"]), int(p["kind"]), p["data"])
	d.derive_full()
	doc.heights = d.doc_heights()
	doc.hole_mask = d.doc_hole_bits()

	var map_root := Node3D.new()
	map_root.name = "LevelMap"
	game_map.map_container.add_child(map_root)
	var cave_view := CaveView.create(doc)
	map_root.add_child(cave_view)
	var col := cave_view.collar(1)
	assert_not_null(col)

	var bview := BuildingView.new()
	map_root.add_child(bview)
	bview.setup(TavernFixture.build(), Rect2(-16.0, -16.0, 32.0, 32.0))
	bview.set_view_floor(bview.plan.floor_count())
	assert_false(bview.roof_hidden, "roof/exterior floor shows roof before cutaway")

	# Snapshot immutable terrain & FoW state before toggling Cutaway View.
	var heights_before := doc.heights.duplicate()
	var holes_before := doc.hole_mask.duplicate()
	var caves_before := MapCaveIO.list_json(doc.caves)
	var terra_digest_before := terra.digest_for(doc)
	var fow_updates_before := bview.fow.update_count()

	# Wire AuthoringController to verify Authoring HUD CutawayPebble sync.
	var ctrl := AuthoringController.new()
	add_child_autofree(ctrl)
	ctrl.setup(game_map)
	assert_not_null(ctrl.panel.cutaway_pebble(), "Authoring HUD exposes CutawayPebble")
	assert_false(game_map.cutaway_view, "Cutaway View starts off")
	assert_true(col.roof_mesh.visible, "overhang roof visible before cutaway")
	assert_false(col.roof_collision_shape.disabled, "roof collision active before cutaway")

	# Toggle ON via Authoring CutawayPebble.
	ctrl.panel.cutaway_pebble().pressed.emit()
	assert_true(game_map.cutaway_view, "Authoring CutawayPebble turns Cutaway View on")
	assert_eq(ctrl.panel.cutaway_pebble().kind, Pebble.Kind.PICKED)
	assert_false(col.roof_mesh.visible, "overhang roof mesh hidden in Cutaway View")
	assert_false(
		col.roof_collision_shape.disabled,
		"roof Jolt collision stays intact so tokens on roof stay grounded"
	)
	assert_true(col.visual_mesh.visible, "cave interior floor & cheeks remain visible")
	assert_false(col.collision_shape.disabled, "cave floor collision remains walkable")
	assert_true(bview.roof_hidden, "BuildingView hides roof on exterior floor during Cutaway View")

	# Verify Playing HUD also exposes CutawayPebble and toggles GameMap cleanly.
	var play_hud := PlayHud.new()
	add_child_autofree(play_hud)
	assert_not_null(play_hud.cutaway_pebble, "Playing HUD exposes CutawayPebble")
	play_hud.cutaway_pressed.connect(
		func() -> void: game_map.cutaway_view = not game_map.cutaway_view
	)
	play_hud.cutaway_pebble.pressed.emit()
	assert_false(game_map.cutaway_view, "Playing CutawayPebble turns Cutaway View off")
	assert_eq(ctrl.panel.cutaway_pebble().kind, Pebble.Kind.QUIET)
	assert_true(col.roof_mesh.visible, "overhang roof restored when Cutaway View turns off")
	assert_false(col.roof_collision_shape.disabled, "roof collision remains intact")
	assert_false(bview.roof_hidden, "BuildingView roof restored on exterior floor")

	# BuildingView on Ground Floor (view_floor = 0) must keep roof_hidden == true across toggles!
	bview.set_view_floor(0)
	assert_true(bview.roof_hidden, "Ground Floor hides roof before cutaway")
	game_map.cutaway_view = true
	assert_true(bview.roof_hidden, "Ground Floor stays cut away while Cutaway View is on")
	game_map.cutaway_view = false
	assert_true(bview.roof_hidden, "Ground Floor roof stays hidden when Cutaway View turns off")

	# notify_map_clearing() resets active Cutaway View cleanly.
	game_map.cutaway_view = true
	assert_true(game_map.cutaway_view)
	game_map.notify_map_clearing()
	assert_false(game_map.cutaway_view, "notify_map_clearing resets cutaway_view to false")

	# AuthoringController.teardown() resets cutaway_view and disconnects cutaway_view_changed.
	game_map.cutaway_view = true
	assert_true(game_map.cutaway_view_changed.is_connected(ctrl._on_cutaway_toggled))
	ctrl.teardown()
	assert_false(game_map.cutaway_view, "AuthoringController.teardown resets cutaway_view")
	assert_false(
		game_map.cutaway_view_changed.is_connected(ctrl._on_cutaway_toggled),
		"AuthoringController.teardown disconnects cutaway_view_changed"
	)

	# Confirm ZERO mutation to terrain, holes, caves, TerraDoc, or FoW!
	assert_eq(doc.heights, heights_before, "Cutaway View never mutates MapDocument.heights")
	assert_eq(doc.hole_mask, holes_before, "Cutaway View never mutates MapDocument.hole_mask")
	assert_eq(MapCaveIO.list_json(doc.caves), caves_before, "Cutaway View never mutates doc.caves")
	assert_eq(terra.digest_for(doc), terra_digest_before, "Cutaway View never mutates TerraDoc")
	assert_eq(bview.fow.update_count(), fow_updates_before, "Cutaway View triggers 0 FoW updates")


func test_hostile_caves_json_and_live_edit_payloads_are_refused_without_crash() -> void:
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "t1", 41)
	var valid_item := {
		"id": 1,
		"hole_id": 2,
		"center": [0.0, 0.0],
		"yaw": 0.0,
		"width": 4.6,
		"depth": 6.4,
		"floor_y": 0.0,
		"arch_height": 2.9,
		"roof_y": 4.3,
	}
	var bad_payloads: Array = [
		{"version": 1.5, "caves": [valid_item]},
		{"version": "1", "caves": [valid_item]},
		{"version": {}, "caves": [valid_item]},
		{"version": 1, "caves": [valid_item.merged({"id": {}}, true)]},
		{"version": 1, "caves": [valid_item.merged({"id": 1.5}, true)]},
		{"version": 1, "caves": [valid_item.merged({"hole_id": []}, true)]},
		{"version": 1, "caves": [valid_item.merged({"center": [null, 0.0]}, true)]},
		{"version": 1, "caves": [valid_item.merged({"center": ["x", 0.0]}, true)]},
		{"version": 1, "caves": [valid_item.merged({"width": "4.6"}, true)]},
		{"version": 1, "caves": [valid_item.merged({"yaw": NAN}, true)]},
		{"version": 1, "caves": [valid_item.merged({"roof_y": null}, true)]},
	]
	for idx in bad_payloads.size():
		var payload: Dictionary = bad_payloads[idx]
		var res: Variant = MapCaveIO.list_from(payload, doc.extent_m())
		assert_true(res is String, "hostile caves payload %d returns String error" % idx)
		var op := {"v": LiveEditCodec.VERSION, "kind": "caves", "args": [payload], "redo": true}
		var decoded := LiveEditCodec.decode(LiveEditCodec.encode(op), doc)
		assert_ne(decoded["problem"], "", "LiveEditCodec refuses hostile caves payload %d" % idx)


func test_cave_brush_shift_wheel_over_empty_ground_and_rotated_bounds() -> void:
	var mode := CaveBrush.new()
	assert_false(mode.picks, "CaveBrush does not block Shift+wheel over empty ground")
	var wheel_up := InputEventMouseButton.new()
	wheel_up.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel_up.pressed = true
	wheel_up.shift_pressed = true
	assert_eq(
		BrushTool.decide(wheel_up, mode.picks, false, false),
		BrushTool.Action.GROW,
		"Shift+wheel grows CaveBrush width over empty ground"
	)
	var spec := CaveOverhangCollar.merged_spec(
		{"center": Vector2(2.0, -3.0), "yaw": PI * 0.25, "width": 6.0, "depth": 10.0}
	)
	var bounds := CaveOverhangCollar.spec_bounds(spec)
	var poly := CaveOverhangCollar.hole_polygon(spec)
	for k in range(1, poly.size() - 1, 2):
		assert_true(
			bounds.has_point(Vector2(poly[k], poly[k + 1])),
			"rotated spec_bounds encloses every hole vertex at 45 deg yaw"
		)


func test_gameplay_menu_disconnects_cutaway_signal_on_exit_and_cave_view_tracks_look() -> void:
	var game_map: GameMap = GAME_MAP_SCENE.instantiate()
	var stand_in := Node.new()
	get_tree().root.add_child(stand_in)
	get_tree().current_scene = stand_in
	add_child_autofree(game_map)
	get_tree().current_scene = null
	stand_in.free()

	var play_ctrl := LevelPlayController.new()
	add_child_autofree(play_ctrl)
	play_ctrl.set("_game_map", game_map)
	var menu_scene: PackedScene = load("res://scenes/states/playing/gameplay_menu.tscn")
	var menu_layer := menu_scene.instantiate()
	add_child(menu_layer)
	var menu := menu_layer.get_node("GameplayMenu") as GameplayMenuController
	menu.setup(play_ctrl)
	assert_true(
		game_map.cutaway_view_changed.is_connected(menu._sync_picked),
		"GameplayMenuController connects cutaway_view_changed on setup"
	)
	remove_child(menu_layer)
	assert_false(
		game_map.cutaway_view_changed.is_connected(menu._sync_picked),
		"GameplayMenuController disconnects cutaway_view_changed on _exit_tree"
	)
	menu_layer.free()

	var doc := MapDocument.create_flat(Vector2i(12, 12), "grass_meadow", "t1", 55)
	var cave_rec := MapCaveIO.record(1, 0, Vector2.ZERO)
	doc.caves = [cave_rec]
	var view := CaveView.create(doc)
	add_child_autofree(view)
	view.apply_look("core", RenderStyle.SEASON_AUTUMN, 32.0)
	assert_eq(view.sheet_id, "core")
	assert_eq(view.mood, RenderStyle.SEASON_AUTUMN)
	assert_almost_eq(view.elevation, 32.0, 1e-4)
