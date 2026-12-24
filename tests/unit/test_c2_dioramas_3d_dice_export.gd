extends GutTest

## Comprehensive verification suite for C2:
##   1. One-Click Encounter Diorama & 5-Room Dungeon Generators (`EncounterDioramaGenerator`,
##      `DungeonGenerator`, `NewMapDialog`, `AuthoringTemplatesCard`, `AuthoringTemplateApplier`)
##   2. Terrain-Colliding 3D Painted Dice Tray (`Dice3DMeshes`, `Dice3DTray`, `VttDicePane`,
##      `VttHudController`, `WaterRippleRegistry` splash integration)
##   3. Universal VTT (`.dd2vtt`, format 0.3) Battlemap & Diorama Postcard Exporter
##      (`Dd2vttExporter`, `MapExportDialog`, `RoomDrawer` integration, security & 4096 px clamp)

const ScratchDir := preload("res://tests/unit/scratch_dir.gd")
const NEW_MAP_SCENE := preload("res://scenes/states/authoring/new_map_dialog.tscn")
const PLAY_SCENE := preload("res://scenes/states/playing/gameplay_menu.tscn")
const EXPORT_ROOT := "user://test_c2_exports"
const PREFS_FILE := "user://test_c2_exports/prefs.cfg"

var _saved_prefs_path: String = ""


func before_each() -> void:
	ScratchDir.clear(EXPORT_ROOT)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(EXPORT_ROOT))
	_saved_prefs_path = UiPreferences.settings_path
	UiPreferences.settings_path = PREFS_FILE
	WaterRippleRegistry.clear()


func after_each() -> void:
	WaterRippleRegistry.clear()
	UiPreferences.settings_path = _saved_prefs_path
	ScratchDir.clear(EXPORT_ROOT)


# =============================================================================
# 1. ENCOUNTER DIORAMA & 5-ROOM DUNGEON GENERATORS
# =============================================================================


func test_all_five_encounter_presets_generate_valid_serializable_maps() -> void:
	assert_eq(EncounterDioramaGenerator.PRESETS.size(), 5, "all 5 presets registered")
	for preset_id in EncounterDioramaGenerator.PRESETS:
		var doc := EncounterDioramaGenerator.generate(preset_id, 150, 4242)
		assert_not_null(doc, "%s generated a MapDocument" % preset_id)
		assert_eq(doc.heights.size(), doc.sample_count(), "%s height grid populated" % preset_id)
		var ser := MapDocumentIO.serialize(doc)
		assert_eq(String(ser.get("error", "")), "", "%s serializes cleanly" % preset_id)

		match preset_id:
			EncounterDioramaGenerator.ROADSIDE_AMBUSH:
				var span := _height_span(doc.heights)
				assert_gt(span, 1.5, "Roadside Ambush has flanking ridge relief")
				assert_false(doc.surface_ids.is_empty(), "Roadside Ambush paints road surface")
				assert_gt(doc.walls.size(), 0, "Roadside Ambush places flanking stone wall")
				assert_gt(doc.lights.size(), 0, "Roadside Ambush places campfire/torch lights")
				assert_true(_has_nonzero_byte(doc.fire_mask), "Roadside Ambush lights campfire")
			EncounterDioramaGenerator.RIVERSIDE_HAMLET:
				assert_gt(doc.water_bodies.size(), 0, "Riverside Hamlet carves a river")
				assert_gt(doc.crossings.size(), 0, "Riverside Hamlet spans a stone arch crossing")
				assert_gt(doc.lights.size(), 0, "Riverside Hamlet places bridgehead lanterns")
				assert_gt(doc.walls.size(), 0, "Riverside Hamlet places paddock fence")
			EncounterDioramaGenerator.RUINED_WATCHTOWER:
				assert_gt(
					_height_span(doc.heights), 2.5, "Ruined Watchtower builds hilltop plateau"
				)
				assert_eq(doc.buildings.size(), 1, "Ruined Watchtower mounts W2 2-Story Watchtower")
				assert_eq(
					String(doc.buildings[0].get("blueprint", "")),
					BuildingCatalog.BLUEPRINT_WATCHTOWER,
					"Watchtower uses W2 Watchtower blueprint"
				)
				assert_eq(BuildingPlanIO.problem(doc), "", "Watchtower passes BuildingPlanIO check")
				assert_gt(doc.walls.size(), 0, "Ruined Watchtower adds broken curtain wall arcs")
				assert_true(_has_nonzero_byte(doc.fire_mask), "Ruined Watchtower lights beacon")
			EncounterDioramaGenerator.CAMPFIRE_CLEARING:
				assert_false(doc.biome_ids.is_empty(), "Campfire Clearing paints woodland cover")
				assert_true(_has_nonzero_byte(doc.fire_mask), "Campfire Clearing lights campfire")
				assert_gt(doc.lights.size(), 0, "Campfire Clearing places hearth & torch lights")
				assert_gt(doc.walls.size(), 0, "Campfire Clearing builds low stone fire ring")
			EncounterDioramaGenerator.FIVE_ROOM_DUNGEON:
				assert_true(doc.rooms is RoomPlan, "5-Room Dungeon builds a RoomPlan")
				var plan := doc.rooms as RoomPlan
				assert_eq(plan.rooms.size(), 5, "5-Room Dungeon has exactly 5 chambers")
				assert_gte(plan.corridors.size(), 4, "5-Room Dungeon connects rooms with corridors")
				assert_true(
					DungeonGenerator.is_plan_connected(plan),
					"all 5 dungeon chambers are connected via corridors"
				)
				var derived := plan.derive()
				assert_gt((derived["runs"] as Array).size(), 0, "dungeon derives wall runs")
				assert_gte(doc.lights.size(), 6, "dungeon places torches, lamps & boss hearth")
				assert_eq(MapRoomIO.problem(doc), "", "dungeon passes MapRoomIO validation")
				assert_eq(MapLightIO.problem(doc), "", "dungeon passes MapLightIO validation")


func test_generators_are_deterministic_and_seed_distinct() -> void:
	for preset_id in EncounterDioramaGenerator.PRESETS:
		var a := EncounterDioramaGenerator.generate(preset_id, 100, 777)
		var b := EncounterDioramaGenerator.generate(preset_id, 100, 777)
		var c := EncounterDioramaGenerator.generate(preset_id, 100, 888999)
		assert_eq(
			_doc_digest(a), _doc_digest(b), "%s same seed produces identical digest" % preset_id
		)
		assert_ne(
			_doc_digest(a), _doc_digest(c), "%s distinct seed produces distinct layout" % preset_id
		)


func test_new_map_dialog_and_from_spec_wire_templates_with_clean_shadow_gutter() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child_autofree(vp)

	var dialog := NEW_MAP_SCENE.instantiate() as NewMapDialog
	vp.add_child(dialog)
	await wait_process_frames(3)

	assert_not_null(dialog.template_picker, "NewMapDialog exposes template_picker")
	assert_eq(dialog.template_picker.item_count, 6, "Custom + 5 encounter presets")
	assert_false(dialog.current_spec().has("template"), "Custom omits template key")

	dialog.select_template(EncounterDioramaGenerator.FIVE_ROOM_DUNGEON)
	var spec := dialog.current_spec()
	assert_eq(
		String(spec.get("template", "")),
		EncounterDioramaGenerator.FIVE_ROOM_DUNGEON,
		"current_spec carries selected template"
	)
	assert_true(NewMap.is_enclosed_spec(spec), "5-Room Dungeon spec is enclosed")
	assert_string_contains(
		NewMap.opening_status(spec), "5-Room Dungeon", "opening_status names preset"
	)

	var built := NewMap.from_spec(spec)
	assert_not_null(built, "NewMap.from_spec generates 5-Room Dungeon")
	assert_true(built.rooms is RoomPlan, "NewMap.from_spec populated RoomPlan")
	assert_eq((built.rooms as RoomPlan).rooms.size(), 5, "5 chambers built via NewMap.from_spec")
	# Manually switching back to Bare ground resets the template picker cleanly to Custom.
	dialog._on_biome_selected(NewMapDialog.BARE_TILE)
	assert_false(
		dialog.current_spec().has("template"), "manual biome pick resets template to Custom"
	)
	assert_eq(ShadowGutter.violations(dialog), [], "NewMapDialog keeps ShadowGutter clean")


func test_authoring_template_applier_undo_redo_and_templates_card_ui() -> void:
	var doc := MapDocument.create_flat(Vector2i(30, 30), "grass", "", 101)
	var history := AuthoringHistory.new()
	var orig_digest := _doc_digest(doc)

	var res1 := AuthoringTemplateApplier.apply_with_history(
		doc, history, EncounterDioramaGenerator.RIVERSIDE_HAMLET, 202
	)
	assert_true(bool(res1.get("ok", false)), "apply Riverside Hamlet succeeded")
	var hamlet_digest := _doc_digest(doc)
	assert_ne(hamlet_digest, orig_digest, "Riverside Hamlet mutated document")
	assert_gt(doc.water_bodies.size(), 0, "Riverside Hamlet has river")

	var res2 := AuthoringTemplateApplier.apply_with_history(
		doc, history, EncounterDioramaGenerator.FIVE_ROOM_DUNGEON, 303
	)
	assert_true(bool(res2.get("ok", false)), "apply 5-Room Dungeon succeeded")
	var dungeon_digest := _doc_digest(doc)
	assert_true(doc.rooms is RoomPlan, "5-Room Dungeon replaced document with RoomPlan")
	assert_eq(doc.water_bodies.size(), 0, "5-Room Dungeon cleared river")

	# Undo twice -> returns cleanly to Riverside Hamlet, then exact original flat map.
	assert_ne(history.undo(), "", "undo 5-Room Dungeon")
	assert_eq(_doc_digest(doc), hamlet_digest, "first undo restored Riverside Hamlet exactly")
	assert_ne(history.undo(), "", "undo Riverside Hamlet")
	assert_eq(_doc_digest(doc), orig_digest, "second undo restored original flat map exactly")

	# Redo twice -> replays both templates cleanly.
	assert_ne(history.redo(), "", "redo Riverside Hamlet")
	assert_eq(_doc_digest(doc), hamlet_digest, "first redo restored Riverside Hamlet")
	assert_ne(history.redo(), "", "redo 5-Room Dungeon")
	assert_eq(_doc_digest(doc), dungeon_digest, "second redo restored 5-Room Dungeon")

	# Verify AuthoringTemplatesCard bounds (<= 480 px) & ShadowGutter compliance.
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child_autofree(vp)
	var card := AuthoringTemplatesCard.new()
	card.theme = ThemeColors.glass_theme()
	vp.add_child(card)
	card.open()
	await wait_process_frames(3)
	assert_lte(card.size.x, 480.0, "AuthoringTemplatesCard width <= 480 px")
	assert_eq(card.preset_buttons.size(), 5, "Templates card exposes all 5 presets")
	assert_eq(ShadowGutter.violations(card), [], "AuthoringTemplatesCard ShadowGutter clean")


# =============================================================================
# 2. TERRAIN-COLLIDING 3D PAINTED DICE TRAY
# =============================================================================


func test_dice_3d_meshes_builds_all_six_polyhedra_with_exact_face_alignment_and_no_glbs() -> void:
	# Verify ZERO binary .glb assets in scenes/effects/dice_3d/.
	var dir := DirAccess.open("res://scenes/effects/dice_3d")
	assert_not_null(dir, "scenes/effects/dice_3d directory exists")
	if dir != null:
		for fname in dir.get_files():
			assert_false(
				fname.to_lower().ends_with(".glb") or fname.to_lower().ends_with(".gltf"),
				"zero binary 3D dice assets (%s)" % fname
			)

	var test_normals: Array[Vector3] = [
		Vector3.UP,
		Vector3(0.35, 0.9, -0.25).normalized(),
	]
	for sides in Dice3DMeshes.SUPPORTED_SIDES:
		var mesh := Dice3DMeshes.get_mesh(sides)
		assert_not_null(mesh, "d%d ArrayMesh constructed" % sides)
		assert_gt(mesh.get_surface_count(), 0, "d%d mesh has geometry surface" % sides)
		var arrays := mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		assert_gt(verts.size(), 0, "d%d has vertices" % sides)
		assert_eq(verts.size() % 3, 0, "d%d triangle count divisible by 3" % sides)
		assert_eq(norms.size(), verts.size(), "d%d per-vertex normals present" % sides)
		assert_eq(uvs.size(), verts.size(), "d%d UVs mapped to numeral atlas" % sides)

		var ups := Dice3DMeshes.up_directions(sides)
		assert_eq(ups.size(), sides, "d%d exposes exactly %d face directions" % [sides, sides])
		for val in range(1, sides + 1):
			for gn in test_normals:
				var basis := Dice3DMeshes.basis_for_rolled_value(sides, val, gn, 0.73)
				var aligned := (
					(basis * Dice3DMeshes.up_direction_for_value(sides, val)).normalized()
				)
				assert_gt(
					aligned.dot(gn),
					0.999,
					"d%d value %d aligns cleanly to terrain normal %s" % [sides, val, gn]
				)


func test_dice_3d_tray_deterministic_terrain_collision_settle_and_zero_idle_cost() -> void:
	var slope_fn := func(xz: Vector2) -> float: return 1.0 + 0.22 * xz.x - 0.14 * xz.y
	var expected_normal := Vector3(-0.22, 1.0, 0.14).normalized()

	var specs: Array[Dictionary] = [
		{"sides": 4, "value": 3},
		{"sides": 6, "value": 6},
		{"sides": 8, "value": 5},
		{"sides": 10, "value": 9},
		{"sides": 12, "value": 11},
		{"sides": 20, "value": 20, "crit": true},
	]

	var tray_a := Dice3DTray.new()
	tray_a.height_fn = slope_fn
	add_child_autofree(tray_a)
	assert_true(tray_a.is_idle(), "fresh tray starts idle")
	assert_false(tray_a.is_processing(), "idle tray has zero _process cost")

	var tray_b := Dice3DTray.new()
	tray_b.height_fn = slope_fn
	add_child_autofree(tray_b)

	assert_eq(tray_a.launch_specs(specs, Vector3.ZERO, 9001), 6, "launched all 6 polyhedra")
	assert_eq(tray_b.launch_specs(specs, Vector3.ZERO, 9001), 6, "launched identical twin roll")
	assert_true(tray_a.is_processing(), "active tray ticks while dice roll")

	# Step both trays deterministically until all dice settle.
	for _step in 160:
		tray_a.step(0.025)
		tray_b.step(0.025)

	var info_a := tray_a.active_dice_info()
	var info_b := tray_b.active_dice_info()
	assert_eq(info_a.size(), 6, "all 6 dice remain visible during settle hold")
	for i in 6:
		var da := info_a[i]
		var db := info_b[i]
		assert_eq(int(da["state"]), Dice3DTray.DieState.SETTLED, "die %d settled cleanly" % i)
		assert_gte(int(da["bounces"]), 1, "die %d collided with terrain heightfield" % i)
		var pos_a: Vector3 = da["pos"]
		var pos_b: Vector3 = db["pos"]
		assert_almost_eq(pos_a.distance_to(pos_b), 0.0, 1e-4, "seeded roll trajectory is identical")
		var expected_y := (
			float(slope_fn.call(Vector2(pos_a.x, pos_a.z)))
			+ Dice3DMeshes.die_radius(int(da["sides"]))
		)
		assert_almost_eq(pos_a.y, expected_y, 0.05, "die %d rests accurately on sloped terrain" % i)
		var world_up: Vector3 = da["world_up"]
		assert_gt(
			world_up.dot(expected_normal),
			0.995,
			(
				"die %d authoritative rolled face %d points up along slope normal"
				% [i, int(da["value"])]
			)
		)

	# Step past SETTLE_HOLD_S + FADE_OUT_S -> smooth fade-out & zero idle cost!
	for _step in 260:
		tray_a.step(0.025)
	assert_eq(tray_a.active_dice_count(), 0, "all dice faded out and freed")
	assert_true(tray_a.is_idle(), "tray returned to idle")
	assert_false(tray_a.is_processing(), "tray shut off _process after fade-out")
	tray_b.clear()


func test_dice_3d_tray_water_ripples_12_cap_and_vtt_dice_pane_toggle() -> void:
	var tray := Dice3DTray.new()
	tray.height_fn = func(_xz: Vector2) -> float: return -0.8
	tray.water_fn = func(_xz: Vector2) -> Dictionary: return {"wet": true, "level_y": 0.0}
	add_child_autofree(tray)

	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var entry_big := DiceRoller.roll("20d6", "Hero", false, rng)
	var launched := tray.launch_roll_entry(entry_big, Vector3.ZERO, 1234)
	assert_eq(
		launched, Dice3DTray.MAX_CONCURRENT_DICE, "single big roll capped at <= 12 concurrent dice"
	)
	assert_lte(tray.active_dice_count(), 12, "active dice strictly <= 12")

	# Launch another rapid roll -> evicts oldest dice cleanly while staying <= 12.
	var entry_rapid := DiceRoller.roll("8d20", "Hero", false, rng)
	tray.launch_roll_entry(entry_rapid, Vector3.ZERO, 5678)
	assert_lte(tray.active_dice_count(), 12, "rapid rolls still strictly <= 12")

	# Step until dice hit the water surface -> WaterRippleRegistry receives splashes!
	for _step in 60:
		tray.step(0.025)
	assert_gt(tray.splash_count, 0, "dice impacting water trigger WaterRippleRegistry splashes")
	assert_gt(tray.active_splash_count(), 0, "transient ripple emitters registered")
	var dists := WaterRippleRegistry.build_disturbance_array()
	var active_pts := 0
	for pt: Vector4 in dists:
		if pt.w > 0.5:
			active_pts += 1
	assert_gt(active_pts, 0, "WaterRippleRegistry exposes live dice splash disturbance points")

	# Clear tears down all dice and unregisters every splash cleanly with zero leaks.
	tray.clear()
	assert_eq(tray.active_dice_count(), 0, "clear removes all dice")
	assert_eq(tray.active_splash_count(), 0, "clear unregisters all water ripple nodes")
	assert_false(tray.is_processing(), "clear disables _process")

	# Verify VttDicePane exposes the "3D Board Dice" toggle and persists preference cleanly.
	var pane := VttDicePane.new()
	add_child_autofree(pane)
	await wait_process_frames(2)
	assert_not_null(pane.board_dice_check, "VttDicePane exposes 3D Board Dice toggle")
	var vtt := VttHudController.new()
	add_child_autofree(vtt)
	vtt.attach_dice_pane(pane)
	vtt.set_board_dice_enabled(false)
	assert_false(UiPreferences.load_dice_3d_enabled(), "3D Board Dice OFF persisted")
	assert_false(pane.board_dice_check.button_pressed, "pane checkbox mirrors OFF")
	vtt.set_board_dice_enabled(true)
	assert_true(UiPreferences.load_dice_3d_enabled(), "3D Board Dice ON persisted")
	assert_true(pane.board_dice_check.button_pressed, "pane checkbox mirrors ON")


# =============================================================================
# 3. UNIVERSAL VTT (.dd2vtt) BATTLEMAP & DIORAMA POSTCARD EXPORTER
# =============================================================================


func test_dd2vtt_export_dungeon_and_watchtower_schema_walls_portals_lights_and_png() -> void:
	# A) 5-Room Dungeon (RoomPlan walls, doorway portals, LightEditor torches/lamps/hearth).
	var dungeon := EncounterDioramaGenerator.generate(
		EncounterDioramaGenerator.FIVE_ROOM_DUNGEON, 100, 1111
	)
	var dun_res := Dd2vttExporter.export_dd2vtt_to_file(
		dungeon, "five_room_dungeon", null, 70, EXPORT_ROOT
	)
	assert_true(bool(dun_res.get("ok", false)), "dungeon .dd2vtt exported: %s" % str(dun_res))
	var dun_json: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(String(dun_res["path"]))
	)
	assert_true(dun_json is Dictionary, "dungeon .dd2vtt is valid JSON object")
	var dd: Dictionary = dun_json
	assert_almost_eq(float(dd["format"]), 0.3, 1e-4, "Universal VTT format is 0.3")
	var res_d: Dictionary = dd["resolution"]
	assert_eq(float((res_d["map_size"] as Dictionary)["x"]), float(dungeon.size_cells.x))
	assert_eq(float((res_d["map_size"] as Dictionary)["y"]), float(dungeon.size_cells.y))
	assert_eq(int(res_d["pixels_per_grid"]), 70)
	assert_gt((dd["line_of_sight"] as Array).size(), 8, "RoomPlan wall polylines exported")
	assert_gt((dd["portals"] as Array).size(), 0, "RoomPlan doorway portals exported")
	assert_gte((dd["lights"] as Array).size(), 6, "RoomPlan torches/lamps/hearth exported")
	for l_item: Dictionary in dd["lights"]:
		assert_eq(String(l_item["color"]).length(), 8, "light color is 8-hex RRGGBBAA")
		assert_gt(float(l_item["range"]), 0.0, "light range in grid squares > 0")
	var dun_png := Marshalls.base64_to_raw(String(dd["image"]))
	var dec_img := Image.new()
	assert_eq(dec_img.load_png_from_buffer(dun_png), OK, "base64 image decodes as valid PNG")
	assert_lte(dec_img.get_width(), Dd2vttExporter.MAX_EXPORT_PX, "PNG width <= 4096 px")
	assert_lte(dec_img.get_height(), Dd2vttExporter.MAX_EXPORT_PX, "PNG height <= 4096 px")

	# B) Ruined Watchtower (W2 BuildingPlan walls + swinging door portals + FireLights/fire_mask).
	var tower := EncounterDioramaGenerator.generate(
		EncounterDioramaGenerator.RUINED_WATCHTOWER, 150, 2222
	)
	var twr_res := Dd2vttExporter.export_dd2vtt_to_file(
		tower, "ruined_watchtower.dd2vtt", null, 70, EXPORT_ROOT, 0
	)
	assert_true(bool(twr_res.get("ok", false)), "watchtower .dd2vtt exported")
	var twr_json: Dictionary = JSON.parse_string(
		FileAccess.get_file_as_string(String(twr_res["path"]))
	)
	assert_gt(
		(twr_json["line_of_sight"] as Array).size(), 4, "W2 BuildingPlan + stone walls exported"
	)
	assert_gt((twr_json["portals"] as Array).size(), 0, "W2 BuildingPlan doors exported as portals")
	assert_gt(
		(twr_json["lights"] as Array).size(), 0, "Watchtower interior + beacon fire lights exported"
	)

	# C) Explicit live FireLights cluster list exports cleanly alongside MapDocument lights.
	var fire_clusters := [{"at": Vector3(2.0, 0.0, -3.0), "size": 4.5, "top": 1.2}]
	var fire_geom := Dd2vttExporter.extract_geometry(
		MapDocument.create_flat(Vector2i(20, 20), "grass", "", 5), 0, fire_clusters
	)
	assert_eq((fire_geom["lights"] as Array).size(), 1, "live FireLights cluster exported")


func test_export_clamps_4096_standalone_png_postcard_and_dialog_ui() -> void:
	# 512 m map (336x336 cells) requested at 256 px/grid -> strictly clamped <= 4096 px!
	var huge := MapDocument.create_flat(Vector2i(336, 336), "grass", "", 7)
	var clamped_res := Dd2vttExporter.compute_resolution(huge, 256)
	var clamped_sz: Vector2i = clamped_res["image_size"]
	assert_true(bool(clamped_res["clamped"]), "512 m map resolution flagged as clamped")
	assert_lte(clamped_sz.x, Dd2vttExporter.MAX_EXPORT_PX, "clamped width <= 4096 px")
	assert_lte(clamped_sz.y, Dd2vttExporter.MAX_EXPORT_PX, "clamped height <= 4096 px")

	# Standalone battlemap PNG export.
	var doc := EncounterDioramaGenerator.generate(
		EncounterDioramaGenerator.CAMPFIRE_CLEARING, 100, 3333
	)
	var png_res := Dd2vttExporter.export_battlemap_png(
		doc, "campfire_topdown", null, 70, EXPORT_ROOT
	)
	assert_true(bool(png_res.get("ok", false)), "standalone battlemap PNG written")
	assert_true(FileAccess.file_exists(String(png_res["path"])), "PNG file exists on disk")
	assert_lte(int(png_res["width"]), Dd2vttExporter.MAX_EXPORT_PX)

	# Oversized postcard frame (5000x3000) -> clamped <= 4096 px with painted parchment border!
	var big_frame := Image.create(5000, 3000, false, Image.FORMAT_RGB8)
	big_frame.fill(Color(0.35, 0.55, 0.42))
	var pc_res := Dd2vttExporter.export_postcard_png(
		big_frame, "diorama_postcard", "Campfire Clearing", true, EXPORT_ROOT
	)
	assert_true(bool(pc_res.get("ok", false)), "diorama postcard PNG written")
	assert_lte(int(pc_res["width"]), Dd2vttExporter.MAX_EXPORT_PX, "postcard width <= 4096 px")
	assert_lte(int(pc_res["height"]), Dd2vttExporter.MAX_EXPORT_PX, "postcard height <= 4096 px")
	var loaded_pc := Image.new()
	assert_eq(loaded_pc.load(String(pc_res["path"])), OK, "saved postcard PNG loads back cleanly")
	# Top-left corner carries the warm parchment border color, not the raw green frame color.
	assert_gt(loaded_pc.get_pixel(2, 2).r, 0.85, "postcard border framed in warm parchment")

	# MapExportDialog UI, mode switching, live export, and ShadowGutter compliance.
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child_autofree(vp)
	var dlg := MapExportDialog.new()
	dlg.document = doc
	dlg.map_name = "Campfire Clearing"
	dlg.export_root = EXPORT_ROOT
	dlg.override_image = Image.create(320, 320, false, Image.FORMAT_RGB8)
	vp.add_child(dlg)
	await wait_process_frames(3)
	assert_eq(ShadowGutter.violations(dlg), [], "MapExportDialog keeps ShadowGutter clean")
	dlg.select_mode(MapExportDialog.MODE_DD2VTT)
	var dlg_res := await dlg.run_export_async()
	assert_true(bool(dlg_res.get("ok", false)), "MapExportDialog exports .dd2vtt cleanly")
	assert_true(FileAccess.file_exists(String(dlg_res["path"])), "dialog output file exists")

	# Verify RoomDrawer wires Export button cleanly into GameplayMenuController.
	var play := PLAY_SCENE.instantiate()
	vp.add_child(play)
	var menu: Node = play.get_node("GameplayMenu")
	var room := menu.get("room_drawer") as RoomDrawer
	assert_not_null(room.export_pebble, "RoomDrawer exposes ExportMapPebble")
	assert_true(room.has_signal("export_requested"), "RoomDrawer emits export_requested")


func test_export_security_rejects_path_traversal_bad_extensions_and_res_writes() -> void:
	var bad_cases: Array[Array] = [
		["../escape.dd2vtt", Dd2vttExporter.EXT_DD2VTT],
		["..\\escape.png", Dd2vttExporter.EXT_PNG],
		["nested/sub/map.dd2vtt", Dd2vttExporter.EXT_DD2VTT],
		["res://hack.dd2vtt", Dd2vttExporter.EXT_DD2VTT],
		["/etc/passwd.png", Dd2vttExporter.EXT_PNG],
		["user://other_root/map.dd2vtt", Dd2vttExporter.EXT_DD2VTT],
		["evil.exe", Dd2vttExporter.EXT_PNG],
		["wrong.png", Dd2vttExporter.EXT_DD2VTT],
		["", Dd2vttExporter.EXT_DD2VTT],
		["   ", Dd2vttExporter.EXT_PNG],
		["bad\nname.png", Dd2vttExporter.EXT_PNG],
		[".hidden.png", Dd2vttExporter.EXT_PNG],
		["bad:name.png", Dd2vttExporter.EXT_PNG],
	]
	for pair in bad_cases:
		var raw := String(pair[0])
		var ext := String(pair[1])
		var res := Dd2vttExporter.validate_export_path(raw, ext, EXPORT_ROOT)
		assert_false(
			bool(res.get("ok", false)), "rejected unsafe export path '%s' (ext %s)" % [raw, ext]
		)

	var good := Dd2vttExporter.validate_export_path(
		"ambush_battle", Dd2vttExporter.EXT_DD2VTT, EXPORT_ROOT
	)
	assert_true(bool(good.get("ok", false)), "accepted clean filename stem")
	assert_eq(String(good["path"]), EXPORT_ROOT + "/ambush_battle.dd2vtt")


# =============================================================================
# HELPERS
# =============================================================================


static func _height_span(heights: PackedFloat32Array) -> float:
	if heights.is_empty():
		return 0.0
	var lo := INF
	var hi := -INF
	for h in heights:
		lo = minf(lo, h)
		hi = maxf(hi, h)
	return hi - lo


static func _has_nonzero_byte(buf: PackedByteArray) -> bool:
	for b in buf:
		if b > 0:
			return true
	return false


static func _doc_digest(doc: MapDocument) -> String:
	var ser := MapDocumentIO.serialize(doc)
	var entries: Dictionary = ser.get("entries", {})
	var keys := entries.keys()
	keys.sort()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for k in keys:
		ctx.update(String(k).to_utf8_buffer())
		ctx.update(entries[k] as PackedByteArray)
	return ctx.finish().hex_encode()
