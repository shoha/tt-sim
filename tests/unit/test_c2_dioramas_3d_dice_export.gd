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
const GAME_MAP_SCENE := preload("res://scenes/states/playing/game_map.tscn")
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
				if TerraCore.native_available():
					assert_not_null(doc.terra, "Ruined Watchtower populates native TerraDoc")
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

	# Empty allowed_root must be unconditionally rejected (prevents absolute path bypass).
	var empty_root_res := Dd2vttExporter.validate_export_path(
		"/etc/passwd.png", Dd2vttExporter.EXT_PNG, ""
	)
	assert_false(
		bool(empty_root_res.get("ok", false)), "empty allowed_root rejected unconditionally"
	)


func test_review_dice_meshes_cw_outward_winding_coplanarity_and_d4_apex_labels() -> void:
	for sides in Dice3DMeshes.SUPPORTED_SIDES:
		var mesh := Dice3DMeshes.get_mesh(sides)
		var arrays := mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var tri_count := verts.size() / 3
		assert_gt(tri_count, 0, "d%d has triangles" % sides)
		for t in tri_count:
			var v0 := verts[t * 3]
			var v1 := verts[t * 3 + 1]
			var v2 := verts[t * 3 + 2]
			var n := norms[t * 3].normalized()
			var centroid := (v0 + v1 + v2) / 3.0
			assert_gt(n.dot(centroid), 0.0, "d%d tri %d normal points outward" % [sides, t])
			var cross := (v1 - v0).cross(v2 - v0)
			# Godot front-face winding is CW seen from outside -> (v1-v0)x(v2-v0) opposes +normal.
			assert_lt(
				cross.dot(n), -1e-6, "d%d tri %d uses CW outward front-face winding" % [sides, t]
			)
		if sides == 12:
			# Every d12 pentagon (3 fan triangles = 9 vertices per face) must be strictly coplanar.
			assert_eq(tri_count, 36, "d12 has 12 pentagons * 3 triangles")
			for f in 12:
				var base := f * 9
				var fn := norms[base].normalized()
				var plane_d := verts[base].dot(fn)
				for k in 9:
					assert_almost_eq(
						verts[base + k].dot(fn),
						plane_d,
						1e-4,
						"d12 face %d vert %d strictly coplanar" % [f, k]
					)
		elif sides == 4:
			# Each of d4's 4 faces has 3 apex-labeled quads -> 24 triangles total; when value 1..4
			# points UP, the 3 visible sloping faces all carry that rolled value's atlas UV cell.
			assert_eq(tri_count, 24, "d4 has 4 faces * 3 corner quads * 2 triangles")
			for val in range(1, 5):
				var b := Dice3DMeshes.basis_for_rolled_value(4, val, Vector3.UP, 0.0)
				var cell := Dice3DMeshes._atlas_uv_rect(val)
				var visible_val_tris := 0
				for t in tri_count:
					var world_n := (b * norms[t * 3]).normalized()
					if world_n.y > 0.0:
						var uv_mid := (uvs[t * 3] + uvs[t * 3 + 1] + uvs[t * 3 + 2]) / 3.0
						if cell.has_point(uv_mid):
							visible_val_tris += 1
				assert_eq(
					visible_val_tris,
					6,
					"d4 value %d sits upright on all 3 visible sloping faces (6 tris)" % val
				)


func test_review_splash_burst_position_and_cleanup_and_topdown_camera_basis_and_ppg() -> void:
	# 1. Water SplashBurst spawns at exact world impact position (never 0,0,0) and frees on clear().
	var tray := Dice3DTray.new()
	tray.height_fn = func(_xz: Vector2) -> float: return -0.8
	tray.water_fn = func(_xz: Vector2) -> Dictionary: return {"wet": true, "level_y": 0.0}
	add_child_autofree(tray)
	var impact_origin := Vector3(5.0, 0.0, -4.0)
	tray.launch_specs([{"sides": 6, "value": 4}], impact_origin, 4242)
	for _s in 60:
		tray.step(0.025)
	assert_gt(tray.splash_count, 0, "die splashed into water")
	var found_burst: SplashBurst = null
	for child in tray.get_children():
		if child is SplashBurst:
			found_burst = child as SplashBurst
			break
	assert_not_null(found_burst, "SplashBurst child spawned on water impact")
	assert_gt(
		found_burst.global_position.length(),
		0.5,
		"SplashBurst spawned at real impact world_pos, not Vector3.ZERO"
	)
	tray.clear()
	await wait_process_frames(2)
	var bursts_left := 0
	for child in tray.get_children():
		if child is SplashBurst and not child.is_queued_for_deletion():
			bursts_left += 1
	assert_eq(bursts_left, 0, "clear() frees all active SplashBursts without leaking")

	# 2. Top-down orthographic camera basis is right-handed (det == +1) with -Z North at image top.
	var cam_basis := Dd2vttExporter.topdown_camera_basis()
	assert_almost_eq(cam_basis.determinant(), 1.0, 1e-5, "top-down basis is right-handed (+1)")
	assert_almost_eq(
		(cam_basis * Vector3.FORWARD).dot(Vector3.DOWN), 1.0, 1e-5, "camera looks straight down -Y"
	)
	assert_almost_eq(
		(cam_basis * Vector3.UP).dot(Vector3.FORWARD), 1.0, 1e-5, "image top aligns to North (-Z)"
	)
	assert_almost_eq(
		(cam_basis * Vector3.RIGHT).dot(Vector3.RIGHT), 1.0, 1e-5, "image right aligns to East (+X)"
	)

	# 3. Explicit override image updates resolution.pixels_per_grid from actual encoded PNG width.
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "", 7)
	var custom_img := Image.create(400, 400, false, Image.FORMAT_RGB8)
	var dd := Dd2vttExporter.build_dd2vtt_dict(doc, custom_img, 140)
	var res: Dictionary = dd["resolution"]
	assert_eq(
		int(res["pixels_per_grid"]),
		20,
		"pixels_per_grid matches explicit 400px image / 20 cells (not stale 140)"
	)


func test_review_dungeon_boundary_sizes_50ft_disjoint_and_512m_serializable() -> void:
	# 50 ft (10x10 cells) across 10 seeds: 0 overlapping room pairs, connected, serializable.
	for seed_i in 10:
		var small := DungeonGenerator.generate(50, 1000 + seed_i * 7919)
		assert_not_null(small, "50 ft dungeon seed %d created" % seed_i)
		var plan := small.rooms as RoomPlan
		assert_eq(plan.rooms.size(), 5, "50 ft dungeon has 5 rooms")
		assert_true(
			DungeonGenerator.is_plan_connected(plan), "50 ft dungeon seed %d connected" % seed_i
		)
		for a in plan.rooms.size():
			var poly_a: PackedVector2Array = plan.rooms[a]["outline"]
			for b in range(a + 1, plan.rooms.size()):
				var poly_b: PackedVector2Array = plan.rooms[b]["outline"]
				assert_true(
					Geometry2D.intersect_polygons(poly_a, poly_b).is_empty(),
					"50 ft seed %d rooms %d and %d do not overlap" % [seed_i, a, b]
				)
		assert_eq(MapRoomIO.problem(small), "", "50 ft seed %d passes MapRoomIO" % seed_i)
		assert_eq(
			String(MapDocumentIO.serialize(small).get("error", "")),
			"",
			"50 ft seed %d serializes cleanly" % seed_i
		)

	# 512 m preset via generate() clamps safely within MAX_DUNGEON_SIDE_FT and serializes cleanly.
	var huge_gen := DungeonGenerator.generate(NewMapSpec.SIZE_512M_FT, 4242)
	assert_not_null(huge_gen, "512 m dungeon generate() succeeds safely")
	assert_eq(MapRoomIO.problem(huge_gen), "", "512 m generate() passes MapRoomIO")
	assert_eq(
		String(MapDocumentIO.serialize(huge_gen).get("error", "")),
		"",
		"512 m generate() serializes cleanly"
	)

	# populate() onto an already-existing 512 m MapDocument never overflows MAX_TILES / MAX_TERRA.
	var existing_512 := MapDocument.create_flat(Vector2i(336, 336), "flagstone", "", 7)
	var pop_res := DungeonGenerator.populate(existing_512, 4242)
	assert_true(bool(pop_res.get("ok", false)), "512 m populate() succeeded")
	assert_eq(MapRoomIO.problem(existing_512), "", "512 m populate() passes MapRoomIO")
	assert_eq(
		String(MapDocumentIO.serialize(existing_512).get("error", "")),
		"",
		"512 m populate() serializes cleanly"
	)


func test_review_vtt_hud_suppresses_3d_dice_on_late_joiner_snapshot_and_secret_rolls() -> void:
	var game_map := GAME_MAP_SCENE.instantiate() as GameMap
	add_child_autofree(game_map)
	await wait_process_frames(2)

	var vtt := game_map.vtt_hud
	assert_not_null(vtt, "GameMap owns VttHudController")
	vtt.setup(game_map)
	vtt.set_board_dice_enabled(true)

	# 1. Late-joiner snapshot replay must NOT spawn 3D board dice.
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var e1 := DiceRoller.roll("2d6+1", "Ranger", false, rng)
	var e2 := DiceRoller.roll("1d20", "Wizard", false, rng)
	var snap_bytes := DiceRoller.encode_log_snapshot([e1, e2])
	assert_true(vtt.apply_visual_settings_sync({"vtt_dice_log": snap_bytes}))
	assert_eq(vtt.dice.roll_history.size(), 2, "late-joiner snapshot populated roll log")
	var tray_count_after_snap := (
		game_map.dice_tray.active_dice_count() if is_instance_valid(game_map.dice_tray) else 0
	)
	assert_eq(tray_count_after_snap, 0, "late-joiner dice snapshot spawns 0 3D board dice")

	# 2. GM secret roll must NOT spawn 3D board dice on shared screens.
	vtt.roll_expression("1d20", true, rng)
	var tray_count_after_secret := (
		game_map.dice_tray.active_dice_count() if is_instance_valid(game_map.dice_tray) else 0
	)
	assert_eq(tray_count_after_secret, 0, "secret GM roll spawns 0 3D board dice")

	# 3. Normal public roll DOES spawn 3D board dice cleanly.
	vtt.roll_expression("2d6", false, rng)
	assert_not_null(game_map.dice_tray, "public roll lazily mounted Dice3DTray")
	assert_eq(game_map.dice_tray.active_dice_count(), 2, "public 2d6 roll spawned 2 3D dice")
	game_map.dice_tray.clear()


func test_review_live_authoring_controller_template_apply_refresh_undo_redo_and_base_map_guard(
) -> void:
	var prev_sun := FoliageLight.last_sun
	var game_map := GAME_MAP_SCENE.instantiate() as GameMap
	add_child_autofree(game_map)
	var controller := AuthoringController.new()
	add_child_autofree(controller)
	controller.setup(game_map)
	await wait_process_frames(2)

	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "", 55)
	var lvl := LevelData.new()
	lvl.level_name = "Live Template Test"
	controller.level = lvl
	controller.offer = MapOffer.of_look(lvl.look)
	var map_root := Node3D.new()
	map_root.name = "LevelMap"
	game_map.map_container.add_child(map_root)
	var terrain := AuthoredTerrain.create(doc)
	map_root.add_child(terrain)
	var scatter := AuthoredScatter.create()
	scatter.name = MapSourceLoader.SCATTER_NODE
	scatter.grow_seconds = 0.0
	map_root.add_child(scatter)
	var props := AuthoredScatter.create()
	props.name = MapSourceLoader.PROPS_NODE
	props.grow_seconds = 0.0
	map_root.add_child(props)
	MapSourceLoader.add_room_view(map_root, doc)
	MapSourceLoader.add_light_view(map_root, doc)
	MapSourceLoader.add_fire_field(map_root, doc)
	MapSourceLoader.add_building_manager(map_root, doc)
	controller.map_root = map_root
	controller.document = doc
	controller.scatter = scatter
	controller.props = props
	controller.editor = AuthoringEditor.create(doc, map_root, controller.history)

	var orig_digest := _doc_digest(doc)

	# Guard: has_base_map refuses template apply without mutating document.
	doc.has_base_map = true
	AuthoringTemplateApplier._on_apply_requested(
		EncounterDioramaGenerator.RUINED_WATCHTOWER, 99, controller
	)
	assert_eq(doc.buildings.size(), 0, "has_base_map map refused template apply")
	doc.has_base_map = false

	# Apply Ruined Watchtower live -> exercises env.set_look(), terrain collision, BuildingManager,
	# TerraSession rebind, panel.apply_offer, set_remix_available, _refresh_tools!
	AuthoringTemplateApplier._on_apply_requested(
		EncounterDioramaGenerator.RUINED_WATCHTOWER, 101, controller
	)
	assert_eq(doc.buildings.size(), 1, "live Watchtower mounted enterable building")
	assert_gt(terrain.get_collision_bodies().size(), 0, "terrain collision rebuilt live")
	var watchtower_digest := _doc_digest(doc)

	# Apply 5-Room Dungeon live -> switches offer to enclosed look & rebuilds RoomView!
	AuthoringTemplateApplier._on_apply_requested(
		EncounterDioramaGenerator.FIVE_ROOM_DUNGEON, 202, controller
	)
	assert_true(RenderStyle.is_enclosed_look(controller.level.look), "live look switched enclosed")
	assert_true(doc.rooms is RoomPlan, "live dungeon populated RoomPlan")
	var dungeon_digest := _doc_digest(doc)

	# Undo twice -> restores Watchtower then exact original flat map cleanly.
	assert_ne(controller.history.undo(), "", "live undo 5-Room Dungeon")
	assert_eq(_doc_digest(doc), watchtower_digest, "live undo restored Watchtower")
	assert_false(
		RenderStyle.is_enclosed_look(controller.level.look), "live undo restored open look"
	)
	assert_ne(controller.history.undo(), "", "live undo Watchtower")
	assert_eq(_doc_digest(doc), orig_digest, "live undo restored original flat map")

	# Redo twice -> replays cleanly.
	assert_ne(controller.history.redo(), "", "live redo Watchtower")
	assert_eq(_doc_digest(doc), watchtower_digest, "live redo restored Watchtower")
	assert_ne(controller.history.redo(), "", "live redo 5-Room Dungeon")
	assert_eq(_doc_digest(doc), dungeon_digest, "live redo restored 5-Room Dungeon")
	var env := controller.get_environment_manager()
	if env != null:
		env.clear()
	await wait_process_frames(2)
	PainterStateReset.reset()
	FoliageLight.last_sun = prev_sun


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
