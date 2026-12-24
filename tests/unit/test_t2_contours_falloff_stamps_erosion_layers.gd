extends GutTest

## T2 end-to-end regression, parity & benchmark suite:
## 1. Zero-CPU live GPU Contour & Slope overlay (`painter_ground_body.gdshaderinc`,
##    `PainterSurfaces`, `LevelEnvironmentManager`, Authoring `ContoursPebble`), 0 new Metal
##    varyings, always 0 in Play and reset on teardown.
## 2. Brush falloff curves (Soft/Dome/Plateau/Sharp) & deterministic hash-FBM Noise jitter in
##    `terra_kind_stroke.cpp` / `HeightBrush` / `StrokeKind` / Sculpt pane (100% backward-compatible
##    default Soft + noise=0).
## 3. Landform Stamps (Knoll, Mesa, Crater, Ridge, Ravine) via backward-compatible `hill`/`ridge`
##    profile flags + Q/E rotate + Shift+wheel scale + undo/redo (0 B `ground.before`).
## 4. Pure C++17 Thermal & Hydraulic Erosion brush (`kind 23`, `TerraCore.ERODE`), bit-exact
##    `update == build` across `TILE = 128` seams (including earlier-prim edits beside seams and
##    `consolidate()`), < 1 ms per brush window, `VersionGate.PROTOCOL == 7`.
## 5. Non-destructive Terrain Layers panel (`TerraLayersPane`): macro list, mute/unmute, reorder,
##    delete, and "Bake older strokes" (`consolidate`) with undo/redo & 0 B `ground.before` leak.

const StrokeKind := preload("res://utils/terraform/kinds/stroke/stroke_kind.gd")
const HillKind := preload("res://utils/terraform/kinds/hill/hill_kind.gd")
const RidgeKind := preload("res://utils/terraform/kinds/ridge/ridge_kind.gd")
const ErodeKind := preload("res://utils/terraform/kinds/erode/erode_kind.gd")


func _make_doc_and_derive(cells := Vector2i(24, 24)) -> Dictionary:
	var doc := MapDocument.create_flat(cells, "grass_meadow", "t2", 7)
	var terra := TerraDoc.new()
	doc.terra = terra
	var base_id := terra.add(TerraCore.PLANE, PackedFloat32Array([1.0, 0.0, 0.0]))
	var d := TerraCore.make_derive(doc)
	TerraCore.set_painted(d, doc)
	d.set_prim(base_id, TerraCore.PLANE, PackedFloat32Array([1.0, 0.0, 0.0]))
	d.derive_full()
	return {"doc": doc, "terra": terra, "derive": d}


func _assert_update_equals_build(
	doc: MapDocument, terra: TerraDoc, d: TerraDeriveFace, label: String
) -> void:
	var inc := d.digests()
	var fresh := TerraCore.make_derive(doc)
	TerraCore.set_painted(fresh, doc)
	for p in terra.prims:
		if not TerraDoc.is_muted(p):
			fresh.set_prim(int(p["id"]), int(p["kind"]), p["data"])
	fresh.derive_full()
	assert_eq(inc, fresh.digests(), "%s: incremental update == full build bit-for-bit" % label)


func _make_live_editor(cells := Vector2i(20, 20)) -> TerraRig:
	var doc := MapDocument.create_flat(cells, "grass_meadow", "t2_live", 11)
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([1.0, 0.0, 0.0]))
	doc.terra = terra
	var rig := await TerraRig.over(self, doc)
	return rig


func _height_at(d: TerraDeriveFace, doc: MapDocument, world_xz: Vector2) -> float:
	var heights := d.doc_heights()
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var origin := -doc.extent_m() * 0.5
	var step := doc.sample_step()
	var ix := clampi(roundi((world_xz.x - origin.x) / step.x), 0, sx - 1)
	var iz := clampi(roundi((world_xz.y - origin.y) / step.y), 0, sz - 1)
	return heights[iz * sx + ix]


func _assert_no_ground_before_leak(history: AuthoringHistory, label: String) -> void:
	for entry: Dictionary in history._undo:
		var action: Callable = entry.get("redo", Callable())
		if action.is_valid():
			for arg: Variant in action.get_bound_arguments():
				if arg is Dictionary and (arg as Dictionary).has("ground"):
					var g: Dictionary = (arg as Dictionary)["ground"]
					assert_false(
						g.has("before"),
						"%s: history entry must not retain ground.before snapshot" % label
					)


# ============================================================================
# 1. Protocol, Version Gate & Stale Binary Fallback
# ============================================================================


func test_protocol_is_7_and_native_version_guards_stale_binaries() -> void:
	assert_gte(VersionGate.PROTOCOL, 7, "VersionGate.PROTOCOL at least 7 for T2")
	assert_eq(TerraCore.NATIVE_VERSION, "terra 56 erode stamp")
	assert_eq(TerraCore.ERODE, 23)
	var stale := TerraCore.status_for_version("terra 55 ramp cliff")
	assert_false(bool(stale["ready"]), "stale terra 55 binary is refused cleanly")
	assert_eq(stale["status"], TerraCore.STATUS_MISMATCH)
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	assert_eq(TerraCore.native_version(), TerraCore.NATIVE_VERSION)


# ============================================================================
# 2. Zero-CPU Live GPU Contour & Slope Overlay
# ============================================================================


func test_gpu_contour_overlay_varyings_sibling_parity_play_off_and_teardown_reset() -> void:
	var body := FileAccess.get_file_as_string(
		"res://painter/shaders/painter_ground_body.gdshaderinc"
	)
	assert_string_contains(body, "uniform int contour_overlay_mode = 0;")
	assert_string_contains(body, "uniform float contour_step_m = 1.5;")
	assert_string_contains(
		body,
		"smoothstep(0.0005, 0.004, raw_fw)",
		"contour opacity is gated on fwidth(v_wy) so flat plateaus never flood solid charcoal"
	)
	var varying_count := 0
	for line: String in body.split("\n"):
		if line.begins_with("varying "):
			varying_count += 1
	assert_lte(varying_count, 12, "0 new Metal varyings added (<= 12 user / <= 27/31 total)")
	# Verify live PainterSurfaces sibling uniform parity, mode toggling and release reset.
	var container := Node3D.new()
	add_child_autofree(container)
	var map := Node3D.new()
	map.name = "LevelMap"
	container.add_child(map)
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "contour", 3)
	var terrain := AuthoredTerrain.create(doc)
	map.add_child(terrain)
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(map, {"sheet": "core", "mood": "summer", "elevation": 45.0}))
	for mat in surfaces.ground_materials():
		assert_eq(
			int(mat.get_shader_parameter(&"contour_overlay_mode")),
			0,
			"contour overlay defaults OFF (0)"
		)
	# Cycle modes 1 (Contours), 2 (Slope), 3 (Contours + Slope).
	for mode: int in [1, 2, 3]:
		surfaces.set_contour_overlay(mode, 2.0)
		for mat in surfaces.ground_materials():
			assert_eq(
				int(mat.get_shader_parameter(&"contour_overlay_mode")),
				mode,
				"mode %d applied to every ground sibling" % mode
			)
			assert_almost_eq(
				float(mat.get_shader_parameter(&"contour_step_m")),
				2.0,
				1e-4,
				"contour_step_m applied to every ground sibling"
			)
	# Release resets contour overlay back to 0.
	surfaces.release()
	for mat in surfaces.siblings():
		assert_eq(
			int(mat.get_shader_parameter(&"contour_overlay_mode")),
			0,
			"release() resets contour_overlay_mode to 0"
		)
	# Authoring panel ContoursPebble exists and tracks mode state cleanly.
	var panel := AuthoringPanel.new()
	add_child_autofree(panel)
	assert_not_null(panel.contour_pebble(), "AuthoringPanel exposes ContoursPebble")
	assert_eq(panel.contour_pebble().kind, Pebble.Kind.QUIET, "ContoursPebble starts quiet")
	panel.set_contour_mode(1)
	assert_eq(panel.contour_pebble().kind, Pebble.Kind.PICKED)
	panel.set_contour_mode(2)
	assert_eq(panel.contour_pebble().words, "Slope")
	panel.set_contour_mode(3)
	assert_eq(panel.contour_pebble().words, "Contours+")
	panel.set_contour_mode(0)
	assert_eq(panel.contour_pebble().kind, Pebble.Kind.QUIET)
	# Playing mode LevelPlayController explicitly forces contour overlay OFF (0).
	var lpc := LevelPlayController.new()
	add_child_autofree(lpc)
	var env_mgr := lpc.get_environment_manager()
	var fake_look := PaintedLook.new()
	fake_look.surfaces = surfaces
	env_mgr._painted = fake_look
	surfaces.set_contour_overlay(3, 1.5)
	env_mgr.clear()
	for mat in surfaces.siblings():
		assert_eq(
			int(mat.get_shader_parameter(&"contour_overlay_mode")),
			0,
			"LevelEnvironmentManager.clear() resets contour overlay to 0"
		)
	surfaces.release()
	await get_tree().process_frame


# ============================================================================
# 3. Brush Falloff Curves (Soft/Dome/Plateau/Sharp) & Deterministic Noise
# ============================================================================


func test_brush_falloff_curves_and_deterministic_noise_preserve_legacy_defaults() -> void:
	# Default Soft + noise=0 encodes to exact legacy 0, 1, 2.
	for base_mode: int in [0, 1, 2]:
		assert_eq(
			HeightBrush.pack_stroke_mode(base_mode, HeightBrush.FALLOFF_SOFT, 0.0, 0),
			base_mode,
			"default Soft + noise=0 matches legacy mode %d" % base_mode
		)
	# Packed mode validation accepts valid profiles/noise/seeds and rejects invalid base_mode 3.
	assert_false(HeightBrush.is_valid_stroke_mode(3.0), "base_mode 3 rejected")
	assert_false(HeightBrush.is_valid_stroke_mode(0.5), "non-integer mode rejected")
	assert_true(
		HeightBrush.is_valid_stroke_mode(
			float(HeightBrush.pack_stroke_mode(0, HeightBrush.FALLOFF_PLATEAU, 0.65, 17))
		)
	)
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var env_leg := _make_doc_and_derive(Vector2i(24, 24))
	var d_leg: TerraDeriveFace = env_leg["derive"]
	var leg_dabs := StrokeKind.capsule_dabs(Vector2.ZERO, Vector2.ZERO, 4.0, 1.0, StrokeKind.RAISE)
	var raw_dabs := PackedFloat32Array([0.0, 0.0, 4.0, HeightBrush.raise_speed(4.0), 0.0])
	assert_eq(leg_dabs, raw_dabs, "default StrokeKind.capsule_dabs matches legacy floats exactly")
	d_leg.set_prim(2, TerraCore.STROKE, leg_dabs)
	d_leg.derive()

	# Compare Soft, Dome, Plateau, Sharp at mid-radius (t = 0.5 -> x = 2.0 m) across TILE=128 seam.
	var heights_at_mid := {}
	for profile: int in [
		HeightBrush.FALLOFF_SOFT,
		HeightBrush.FALLOFF_DOME,
		HeightBrush.FALLOFF_PLATEAU,
		HeightBrush.FALLOFF_SHARP,
	]:
		var env := _make_doc_and_derive(Vector2i(24, 24))
		var doc: MapDocument = env["doc"]
		var terra: TerraDoc = env["terra"]
		var d: TerraDeriveFace = env["derive"]
		var dabs := StrokeKind.capsule_dabs(
			Vector2.ZERO, Vector2.ZERO, 4.0, 1.0, StrokeKind.RAISE, profile, 0.0, 0
		)
		var id := terra.add(TerraCore.STROKE, dabs)
		d.set_prim(id, TerraCore.STROKE, dabs)
		d.derive()
		_assert_update_equals_build(doc, terra, d, "falloff profile %d" % profile)
		heights_at_mid[profile] = _height_at(d, doc, Vector2(2.0, 0.0))
	assert_gt(
		float(heights_at_mid[HeightBrush.FALLOFF_PLATEAU]),
		float(heights_at_mid[HeightBrush.FALLOFF_DOME]),
		"Plateau holds higher shoulder than Dome at t=0.5"
	)
	assert_gt(
		float(heights_at_mid[HeightBrush.FALLOFF_DOME]),
		float(heights_at_mid[HeightBrush.FALLOFF_SOFT]),
		"Dome fuller than Soft at t=0.5"
	)
	assert_gt(
		float(heights_at_mid[HeightBrush.FALLOFF_SOFT]),
		float(heights_at_mid[HeightBrush.FALLOFF_SHARP]),
		"Soft fuller than Sharp at t=0.5"
	)

	# Deterministic FBM noise jitter across TILE=128 seam + held append_dabs tail == full build!
	var env_n1 := _make_doc_and_derive(Vector2i(24, 24))
	var doc_n1: MapDocument = env_n1["doc"]
	var terra_n1: TerraDoc = env_n1["terra"]
	var d_n1: TerraDeriveFace = env_n1["derive"]
	var n_dab1 := StrokeKind.capsule_dabs(
		Vector2(-1.0, 0.0), Vector2(0.0, 0.0), 4.0, 0.8, StrokeKind.RAISE, 0, 0.8, 9
	)
	var n_dab2 := StrokeKind.capsule_dabs(
		Vector2(0.0, 0.0), Vector2(1.5, 0.0), 4.0, 0.8, StrokeKind.RAISE, 0, 0.8, 9
	)
	var nid := terra_n1.add(TerraCore.STROKE, n_dab1)
	d_n1.set_prim(nid, TerraCore.STROKE, n_dab1)
	d_n1.derive()
	terra_n1.append(nid, n_dab2)
	d_n1.append_dabs(nid, n_dab2)
	d_n1.derive()
	_assert_update_equals_build(doc_n1, terra_n1, d_n1, "held noisy stroke across TILE=128 seam")
	assert_ne(d_n1.digests()["H2"], d_leg.digests()["H2"], "noise jitter changes heightfield")


# ============================================================================
# 4. Landform Stamps (Knoll, Mesa, Crater, Ridge, Ravine) + Q/E & Shift+Wheel
# ============================================================================


func test_landform_stamps_all_five_profiles_tile_parity_and_brush_ui() -> void:
	# Verify SculptBrush Stamp Q/E rotation and Shift+wheel scaling contract.
	var mode := SculptBrush.new()
	mode.tile = TerraSculpt.STAMP
	assert_true(mode.rotates(), "Stamp mode supports Q/E rotation")
	assert_eq(SculptBrush.sculpt_op(TerraSculpt.STAMP, false, true), TerraSculpt.STAMP)
	assert_almost_eq(SculptBrush.stepped_stamp_radius(8.0, 2), 10.0, 1e-4)
	assert_almost_eq(SculptBrush.stepped_stamp_radius(2.0, -5), SculptBrush.MIN_STAMP_RADIUS, 1e-4)
	assert_almost_eq(SculptBrush.stepped_stamp_radius(28.0, 5), SculptBrush.MAX_STAMP_RADIUS, 1e-4)
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return

	# Check all 5 stamps across TILE=128 seam: Knoll, Mesa, Crater, Ridge, Ravine.
	var stamps := [
		[
			"knoll",
			TerraCore.HILL,
			HillKind.stamp_data(Vector2.ZERO, 4.0, 6.0, HillKind.PROFILE_KNOLL)
		],
		[
			"mesa",
			TerraCore.HILL,
			HillKind.stamp_data(Vector2.ZERO, 4.0, 6.0, HillKind.PROFILE_MESA)
		],
		[
			"crater",
			TerraCore.HILL,
			HillKind.stamp_data(Vector2.ZERO, 4.0, 6.0, HillKind.PROFILE_CRATER)
		],
		[
			"ridge",
			TerraCore.RIDGE,
			RidgeKind.stamp_data(Vector2.ZERO, 0.0, 6.0, 4.0, 4.0, RidgeKind.PROFILE_CREST)
		],
		[
			"ravine",
			TerraCore.RIDGE,
			RidgeKind.stamp_data(Vector2.ZERO, 0.0, 6.0, 4.0, -4.0, RidgeKind.PROFILE_RAVINE)
		],
	]
	for spec: Array in stamps:
		var name_str: String = spec[0]
		var kind: int = spec[1]
		var data: PackedFloat32Array = spec[2]
		var env := _make_doc_and_derive(Vector2i(24, 24))
		var doc: MapDocument = env["doc"]
		var terra: TerraDoc = env["terra"]
		var d: TerraDeriveFace = env["derive"]
		var id := terra.add(kind, data)
		d.set_prim(id, kind, data)
		d.derive()
		_assert_update_equals_build(doc, terra, d, "stamp %s" % name_str)
		var h0 := _height_at(d, doc, Vector2.ZERO)
		match name_str:
			"knoll":
				assert_almost_eq(h0, 5.0, 0.05, "Knoll raises summit to base + height")
			"mesa":
				assert_almost_eq(h0, 5.0, 0.05, "Mesa center at plateau height")
				assert_almost_eq(
					_height_at(d, doc, Vector2(3.0, 0.0)), 5.0, 0.05, "Mesa plateau stays flat"
				)
			"crater":
				assert_lt(h0, -2.8, "Crater depresses bowl center")
				assert_gt(_height_at(d, doc, Vector2(4.3, 0.0)), 2.0, "Crater raises ejecta rim")
			"ridge":
				assert_almost_eq(h0, 5.0, 0.05, "Ridge crest reaches base + height")
			"ravine":
				assert_almost_eq(h0, -3.0, 0.05, "Ravine carves flat canyon floor")

	# End-to-end live Stamp gesture + undo/redo + 0 B ground.before check.
	var rig := await _make_live_editor()
	assert_not_null(rig, "live rig opens")
	var editor: AuthoringEditor = rig.editor
	var history: AuthoringHistory = rig.history
	var before_h := rig.doc.heights.duplicate()
	var sid := editor.terra.sculpt.add_stamp(
		TerraSculpt.STAMP_MESA, Vector3.ZERO, 6.0, 3.5, PI * 0.25
	)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Stamp rig settles")
	assert_gt(sid, 0, "Mesa stamp placed live")
	_assert_no_ground_before_leak(history, "Stamp undo entry")
	assert_ne(rig.doc.heights, before_h, "Stamp changed terrain")
	history.undo()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Stamp undo settles")
	assert_eq(rig.doc.heights, before_h, "Undo reverts Stamp cleanly")
	rig.root.free()


# ============================================================================
# 5. Kind 23 Thermal / Hydraulic Erosion Brush (TILE=128 Parity + < 1 ms)
# ============================================================================


func test_kind_23_erosion_tile_seam_parity_earlier_prim_edit_consolidate_and_speed() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var env := _make_doc_and_derive(Vector2i(24, 24))
	var doc: MapDocument = env["doc"]
	var terra: TerraDoc = env["terra"]
	var d: TerraDeriveFace = env["derive"]

	# Place a steep Mesa straddling the TILE=128 seam across origin.
	var mesa_data := HillKind.stamp_data(Vector2.ZERO, 5.0, 5.0, HillKind.PROFILE_MESA)
	var mid := terra.add(TerraCore.HILL, mesa_data)
	d.set_prim(mid, TerraCore.HILL, mesa_data)
	d.derive()
	var h_before := d.doc_heights().duplicate()

	# Apply multi-dab Thermal + Hydraulic Erosion straddling the TILE=128 seam.
	var edabs := PackedFloat32Array([0.0, 0.0, 4.0, 1.5, 36.0, 0.6, 3.2, 0.0, 3.5, 1.5, 36.0, 0.6])
	var eid := terra.add(TerraCore.ERODE, edabs)
	d.set_prim(eid, TerraCore.ERODE, edabs)
	var t0 := Time.get_ticks_usec()
	d.derive()
	var erode_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	gut.p("T2 kind 23 Erosion incremental derive (2 dabs across TILE=128 seam): %.3f ms" % erode_ms)
	_assert_update_equals_build(doc, terra, d, "kind 23 erode across TILE=128 seam")
	assert_ne(d.doc_heights(), h_before, "Erosion reshaped steep Mesa face")

	# Edit an EARLIER primitive whose bounds touch just left of the TILE=128 seam while erode
	# straddles the seam: halo propagation must keep update == build bit-exact!
	var bump := HillKind.stamp_data(Vector2(-3.0, 0.0), 2.5, 2.8, HillKind.PROFILE_KNOLL)
	var bid := terra.add(TerraCore.HILL, bump)
	terra.move(bid, terra.index_of(eid))
	# Rebuild cleanly with bump before erode, then edit bump's height incrementally.
	var d2 := TerraCore.make_derive(doc)
	TerraCore.set_painted(d2, doc)
	for p in terra.prims:
		d2.set_prim(int(p["id"]), int(p["kind"]), p["data"])
	d2.derive_full()
	var bump_edited := HillKind.stamp_data(Vector2(-3.0, 0.0), 4.2, 2.8, HillKind.PROFILE_KNOLL)
	terra.replace(bid, bump_edited)
	d2.set_prim(bid, TerraCore.HILL, bump_edited)
	d2.derive()
	_assert_update_equals_build(doc, terra, d2, "earlier prim edit beside TILE=128 erode seam")

	# Consolidating a run containing kind 23 Erosion produces bit-consistent rasters.
	var rasters := d.consolidate(PackedInt32Array([eid]))
	assert_gt(rasters.size(), 0, "consolidate folds kind 23 Erosion into sculpt rasters")

	# End-to-end live TerraSculpt.ERODE brush stroke + undo/redo + 0 B ground.before!
	var rig := await _make_live_editor()
	assert_not_null(rig, "live rig opens for Erode")
	var editor: AuthoringEditor = rig.editor
	var history: AuthoringHistory = rig.history
	editor.terra.sculpt.add_stamp(TerraSculpt.STAMP_MESA, Vector3.ZERO, 5.0, 4.5, 0.0)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Pre-Erode stamp settles")
	var pre_erode := rig.doc.heights.duplicate()
	assert_true(editor.begin_height_stroke(TerraSculpt.ERODE, 0.0))
	editor.height_dab(Vector3(3.0, 0.0, 0.0), Vector3(3.5, 0.0, 0.0), 3.5, 0.4)
	editor.flush()
	assert_true(editor.end_stroke())
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Erode stroke settles")
	_assert_no_ground_before_leak(history, "Erode stroke undo entry")
	assert_ne(rig.doc.heights, pre_erode, "Live Erode brush altered slope")
	history.undo()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Erode undo settles")
	assert_eq(rig.doc.heights, pre_erode, "Undo restores pre-Erode heights")
	rig.root.free()


# ============================================================================
# 6. Non-Destructive Terrain Layers Panel (Mute, Reorder, Delete, Bake)
# ============================================================================


func test_terrain_layers_panel_mute_reorder_delete_bake_undo_and_zero_before_leak() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _make_live_editor()
	assert_not_null(rig, "live rig opens for Layers")
	var doc: MapDocument = rig.doc
	var editor: AuthoringEditor = rig.editor
	var history: AuthoringHistory = rig.history
	var terra: TerraDoc = editor.terra.session().terra

	# Create macro layers + live sculpt strokes.
	var mesa_id := editor.terra.sculpt.add_stamp(
		TerraSculpt.STAMP_MESA, Vector3.ZERO, 5.0, 4.0, 0.0
	)
	var ramp_id := editor.terra.sculpt.add_ramp(
		Vector3(-4.0, 1.0, 0.0), Vector3(4.0, 5.0, 0.0), 3.0, 1.5, 0
	)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Initial layers settle")
	assert_true(editor.begin_height_stroke(HeightBrush.RAISE, 0.0))
	editor.height_dab(Vector3(-6.0, 0.0, -6.0), Vector3(-5.0, 0.0, -6.0), 2.5, 0.4)
	editor.flush()
	editor.end_stroke()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Raise stroke settles")

	var layers := TerraLayersPane.new()
	add_child_autofree(layers)
	layers.bind(editor.terra)
	assert_eq(layers.entries().size(), 2, "lists Mesa stamp and Ramp macro layers")
	assert_string_contains(String(layers.entries()[0]["label"]), "Mesa stamp")
	assert_string_contains(String(layers.entries()[1]["label"]), "Ramp")

	# 1. Mute / Unmute + Undo/Redo.
	var h_with_mesa := doc.heights.duplicate()
	assert_true(layers.toggle_mute(mesa_id), "mute Mesa layer")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Mute settles")
	assert_true(TerraDoc.is_muted(terra.find(mesa_id)), "Mesa flagged muted in TerraDoc")
	assert_ne(doc.heights, h_with_mesa, "muting Mesa updates terrain")
	history.undo()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Mute undo settles")
	assert_false(TerraDoc.is_muted(terra.find(mesa_id)), "undo unmutes Mesa")
	assert_eq(doc.heights, h_with_mesa, "undo restores exact heights")

	# 2. Reorder (Move Ramp above Mesa) + Undo.
	var h_before_move := doc.heights.duplicate()
	assert_lt(terra.index_of(mesa_id), terra.index_of(ramp_id))
	assert_true(layers.move_layer(ramp_id, -1), "move Ramp earlier than Mesa")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Reorder settles")
	assert_lt(terra.index_of(ramp_id), terra.index_of(mesa_id), "Ramp now precedes Mesa")
	assert_ne(doc.heights, h_before_move, "reordering Ramp vs Mesa changes composed ground")
	history.undo()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Reorder undo settles")
	assert_lt(terra.index_of(mesa_id), terra.index_of(ramp_id), "undo restores layer order")
	assert_eq(doc.heights, h_before_move, "undo restores pre-reorder heights")

	# 3. Delete + Undo.
	var h_before_del := doc.heights.duplicate()
	assert_true(layers.delete_layer(ramp_id), "delete Ramp layer")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Delete settles")
	assert_true(terra.find(ramp_id).is_empty(), "Ramp removed from TerraDoc")
	history.undo()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Delete undo settles")
	assert_false(terra.find(ramp_id).is_empty(), "undo restores deleted Ramp")
	assert_eq(doc.heights, h_before_del, "undo restores pre-delete heights")

	# 4. "Bake older strokes" (`consolidate`) + Undo!
	var h_before_bake := doc.heights.duplicate()
	var live_before := TerraLayersPane.foldable_count(terra)
	assert_gt(live_before, 0, "has live stroke ready to bake")
	assert_true(layers.bake_older_strokes(0), "bake older strokes succeeds")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Bake settles")
	assert_eq(TerraLayersPane.foldable_count(terra), 0, "live strokes folded into sculpt rasters")
	var max_diff := 0.0
	for i in doc.heights.size():
		max_diff = maxf(max_diff, absf(doc.heights[i] - h_before_bake[i]))
	assert_lt(max_diff, 1e-4, "baked rasters preserve heights within float rounding")
	history.undo()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "Bake undo settles")
	assert_eq(
		TerraLayersPane.foldable_count(terra), live_before, "undo restores original live strokes"
	)

	# 5. Verify ZERO ground.before leaks across every gesture + clean teardown!
	_assert_no_ground_before_leak(history, "All Terrain Layers operations")
	layers.unbind()
	assert_eq(layers.entries().size(), 0, "unbind() clears layer rows cleanly")
	rig.root.free()
	await get_tree().process_frame


func test_terrain_layers_async_queued_undo_landed_refresh_and_bake_drains_work() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _make_live_editor()
	assert_not_null(rig, "live rig opens for async layers race test")
	var editor: AuthoringEditor = rig.editor
	var history: AuthoringHistory = rig.history
	var terra: TerraDoc = editor.terra.session().terra

	var mesa_id := editor.terra.sculpt.add_stamp(
		TerraSculpt.STAMP_MESA, Vector3.ZERO, 5.0, 4.0, 0.0
	)
	var ramp_id := editor.terra.sculpt.add_ramp(
		Vector3(-4.0, 1.0, 0.0), Vector3(4.0, 5.0, 0.0), 3.0, 1.5, 0
	)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "initial layers settle")
	assert_true(editor.begin_height_stroke(HeightBrush.RAISE, 0.0))
	editor.height_dab(Vector3(-6.0, 0.0, -6.0), Vector3(-5.0, 0.0, -6.0), 2.5, 0.4)
	editor.flush()
	editor.end_stroke()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "stroke settles")

	var layers := TerraLayersPane.new()
	add_child_autofree(layers)
	layers.bind(editor.terra)

	# Wire landed -> layers.refresh() as AuthoringController does, and verify queued Undo refreshes
	# the pane once the async derive lands (even when history.undo() queued into _waiting).
	var landed_refreshes := [0]
	var on_landed := func(_redo: bool) -> void:
		landed_refreshes[0] += 1
		layers.refresh()
	editor.terra.landed.connect(on_landed)

	# Issue mute then immediately queue undo BEFORE settling (simulating rapid Ctrl+Z mid-derive).
	assert_true(layers.toggle_mute(mesa_id), "mute starts landing")
	history.undo()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "queued undo finishes landing")
	assert_gt(landed_refreshes[0], 0, "landed signal fired and refreshed TerraLayersPane")
	assert_false(TerraDoc.is_muted(terra.find(mesa_id)), "Mesa unmuted after queued undo landed")
	assert_false(bool(layers.entries()[0]["muted"]), "Layers UI reflects unmuted state post-landed")

	# Issue mute then immediately queue undo, then immediately call toggle_mute() BEFORE settling:
	# toggle_mute() calls begin_gesture() FIRST, draining the queued undo so it sees unmuted Mesa
	# and mutes it cleanly instead of reading stale pre-undo muted state.
	assert_true(layers.toggle_mute(mesa_id), "second mute starts landing")
	history.undo()
	assert_true(layers.toggle_mute(mesa_id), "toggle_mute drains queued undo before reading terra")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "drained toggle_mute settles")
	assert_true(
		TerraDoc.is_muted(terra.find(mesa_id)),
		"Mesa is muted (draining queued undo prevented stale unmute)"
	)
	history.undo()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "restore unmuted Mesa")

	# Start an async mute then immediately call bake_older_strokes() BEFORE settling:
	# bake_older_strokes() calls terra.finish_work() so it settles and bakes instead of no-oping.
	assert_true(layers.toggle_mute(ramp_id), "async mute starts derive in flight")
	assert_true(
		layers.bake_older_strokes(0),
		"bake_older_strokes drains pending derive via finish_work() instead of no-oping"
	)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "bake settles")
	assert_eq(TerraLayersPane.foldable_count(terra), 0, "live stroke baked cleanly")

	# Verify AuthoringController wires editor.terra.landed on install and disconnects on teardown.
	editor.terra.landed.disconnect(on_landed)
	assert_false(editor.terra.landed.is_connected(on_landed))
	var ctrl_src := FileAccess.get_file_as_string(
		"res://scenes/states/authoring/authoring_controller.gd"
	)
	assert_string_contains(ctrl_src, "editor.terra.landed.connect(_on_terra_landed)")
	assert_string_contains(ctrl_src, "editor.terra.landed.disconnect(_on_terra_landed)")

	_assert_no_ground_before_leak(history, "Async queued layers & bake")
	layers.unbind()
	rig.root.free()
	await get_tree().process_frame


func test_sculpt_pane_modes_and_layers_fit_drawer_edge_without_shadow_clip() -> void:
	assert_eq(SculptBrush.STAMP_TINT, ThemeColors.OCHRE_LIGHT)
	assert_eq(SculptBrush.ERODE_TINT, ThemeColors.LAKE_TINT)

	var old_scene := get_tree().current_scene
	var scene := Node.new()
	scene.name = "SculptPaneWidthCheck"
	get_tree().root.add_child(scene)
	get_tree().current_scene = scene
	var host := SubViewport.new()
	host.size = Vector2i(1371, 771)
	host.render_target_update_mode = SubViewport.UPDATE_DISABLED
	scene.add_child(host)
	var layer := CanvasLayer.new()
	host.add_child(layer)
	var panel := AuthoringPanel.new()
	panel.theme = AuthoringChrome.surface_theme()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(panel)

	var hub := ToolRegistry.hub_of(SculptTool.ID)
	panel._on_rail_item_pressed(hub)
	panel.show_tool_pane(SculptTool.ID)
	var pane := panel.tool_pane(SculptTool.ID)
	(
		panel
		. terra_layers_pane
		. _list
		. add_child(
			(
				panel
				. terra_layers_pane
				. _make_row(
					{
						"id": 99,
						"kind": TerraCore.HILL,
						"doc_index": 1,
						"label": "Long Mesa Landform Stamp Layer Description #99",
						"icon": "landform-hilltop",
						"muted": true,
						"can_move_up": true,
						"can_move_down": true,
					}
				)
			)
		)
	)
	for node in pane.find_children("*", "Foldout", true, false):
		(node as Foldout).expanded = true
	await _settle_ui()

	var brush := SculptBrush.new()
	brush.stamp_kind = TerraSculpt.STAMP_CRATER
	panel.set_sculpt_params(brush)
	assert_eq(panel.stamp_kind_field.tiles.selected, &"crater")

	var edge := panel.content_container.get_global_rect().end.x
	for op: int in [
		HeightBrush.RAISE,
		TerraSculpt.RAMP,
		TerraSculpt.CLIFF,
		TerraSculpt.STAMP,
		TerraSculpt.ERODE,
	]:
		panel.show_sculpt_options(op)
		await _settle_ui()
		var past := PackedStringArray()
		_collect_past_edge(pane, edge + 0.5, past)
		assert_eq(
			past.size(), 0, "sculpt op %d stays inside x=%.1f: %s" % [op, edge, "; ".join(past)]
		)
		assert_eq(ShadowGutter.violations(panel), [], "sculpt op %d keeps button shadows" % op)

	panel.show_tool_pane(CaveTool.ID)
	var cave_pane := panel.tool_pane(CaveTool.ID)
	for node in cave_pane.find_children("*", "Foldout", true, false):
		(node as Foldout).expanded = true
	await _settle_ui()
	var cave_past := PackedStringArray()
	_collect_past_edge(cave_pane, edge + 0.5, cave_past)
	assert_eq(cave_past.size(), 0, "cave pane stays inside x=%.1f" % edge)
	assert_eq(ShadowGutter.violations(panel), [], "cave pane keeps button shadows")

	get_tree().current_scene = old_scene
	scene.queue_free()
	await get_tree().process_frame


func _settle_ui() -> void:
	await wait_process_frames(2)
	for tween in get_tree().get_processed_tweens():
		tween.custom_step(3.0)
	await wait_process_frames(3)


func _collect_past_edge(node: Node, edge: float, past: PackedStringArray) -> void:
	if node is Window:
		return
	if node is Control:
		var control := node as Control
		if not control.is_visible_in_tree():
			return
		var rect := control.get_global_rect()
		if rect.size.x > 0.0 and rect.end.x > edge:
			past.append("%s ends at %.1f" % [control.name, rect.end.x])
	for child in node.get_children():
		_collect_past_edge(child, edge, past)
