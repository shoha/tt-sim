extends GutTest

## End-to-end W2 verification: Enterable Multi-Story Buildings (`BuildingView` + `cutaway_floor`)
## and Clickable Synced Swinging Doors:
##   1. BuildingPlan & buildings.json serialization roundtrip + backward-compatible empty-map load
##   2. Hostile payload rejection (> 16 buildings, > 4 stories, NaN/Inf/OOB/non-bool, bad P2P)
##   3. All 3 multi-story blueprints (Tavern, Watchtower, Manor) + oriented footprint converter
##   4. Authoring place / move / rotate / delete / convert + AuthoringHistory undo/redo + UI pane
##   5. Play Floor Switcher (`Roof` / `2F` / `1F`), GridOverlay deck stack, upper-floor token
##      cutaway hiding, FoW decoupling, and root-Window LineEdit/TextEdit focus guard
##   6. Clickable doors (ray-pick + E), smooth swing, live FloorLightPools + FowField FoW,
##      P2P sync, late_joiner_connected catch-up, GM-lock refusal, and clean teardown

const SAVE_EMPTY_PATH := "user://test_w2_empty.ttmap"
const SAVE_FULL_PATH := "user://test_w2_buildings.ttmap"
const SETTLE_S := 3.0

var _saved_conn_state: NetworkManager.ConnectionState = NetworkManager.ConnectionState.OFFLINE
var _saved_role: NetworkManager.PlayerRole = NetworkManager.PlayerRole.PLAYER
var _saved_players: Dictionary = {}


func before_each() -> void:
	_saved_conn_state = NetworkManager._connection_state
	_saved_role = NetworkManager.get_local_role()
	_saved_players = NetworkManager._players.duplicate(true)


func after_each() -> void:
	NetworkManager._connection_state = _saved_conn_state
	NetworkManager.set_player_role(_saved_role)
	NetworkManager._players = _saved_players.duplicate(true)
	GameState.clear_all_tokens()
	for p: String in [SAVE_EMPTY_PATH, SAVE_FULL_PATH]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))


func _make_token(tname: String, net_id: String, pos: Vector3, player_ctrl := false) -> BoardToken:
	var tok := BoardToken.new()
	tok._factory_created = true
	tok.token_name = tname
	tok.network_id = net_id
	tok.is_player_controlled = player_ctrl
	tok.is_visible_to_players = true
	var body := RigidBody3D.new()
	body.name = "RigidBody3D"
	tok.add_child(body)
	tok.rigid_body = body
	add_child_autofree(tok)
	body.global_position = pos
	tok.set_interactive(true)
	return tok


func _make_play_map_with_tavern() -> Dictionary:
	var root := Node3D.new()
	root.name = "LevelMap"
	add_child_autofree(root)
	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass", "v", 7)
	doc.buildings.append(
		BuildingCatalog.record(1, BuildingCatalog.BLUEPRINT_TAVERN, Vector2.ZERO, 0.0, 0.0)
	)
	var mgr := BuildingManager.create(doc)
	root.add_child(mgr)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.position = Vector3(14.0, 14.0, 14.0)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	var grid := GridOverlay.create(cam)
	var flat := PackedFloat32Array()
	var cols := doc.samples_x()
	var rows := doc.samples_z()
	flat.resize(cols * rows)
	flat.fill(0.0)
	var ground := GroundHeightField.from_samples(
		root, flat, cols, rows, -doc.extent_m() * 0.5, doc.sample_step()
	)
	grid.set_ground(ground)
	return {
		"root": root,
		"doc": doc,
		"mgr": mgr,
		"view": mgr.view_of(1),
		"cam": cam,
		"grid": grid,
		"ground": ground,
	}


# =============================================================================
# 1. SERIALIZATION ROUNDTRIP & BACKWARD-COMPATIBLE EMPTY MAP LOAD
# =============================================================================


func test_building_plan_serialization_roundtrip_and_backward_compatible_empty_map() -> void:
	# 1. Pure BuildingPlan serialization roundtrip across all 3 blueprints.
	for bp: Dictionary in BuildingCatalog.BLUEPRINTS:
		var bid := String(bp["id"])
		var plan := BuildingCatalog.build_blueprint(bid)
		assert_not_null(plan, "%s builds" % bid)
		plan.set_door_open(String(plan.door_portals()[0]["id"]), true)
		plan.set_door_locked(String(plan.door_portals()[0]["id"]), true)
		var encoded := BuildingCatalog.serialize_plan(plan)
		var decoded: Variant = BuildingCatalog.deserialize_plan(encoded)
		assert_true(decoded is BuildingPlan, "%s deserializes cleanly" % bid)
		var rp := decoded as BuildingPlan
		assert_eq(rp.floor_count(), plan.floor_count(), "%s floor count preserved" % bid)
		assert_eq(rp.portals.size(), plan.portals.size(), "%s portal count preserved" % bid)
		var first_pid := String(plan.door_portals()[0]["id"])
		assert_true(rp.is_door_open(first_pid), "%s door open preserved" % bid)
		assert_true(rp.is_door_locked(first_pid), "%s door lock preserved" % bid)

	# 2. Backward-compatible empty map (no enterable buildings -> 0 bytes / no buildings.json).
	var empty_doc := MapDocument.create_flat(Vector2i(16, 16), "grass", "v", 11)
	var empty_ser := MapDocumentIO.serialize(empty_doc)
	assert_eq(empty_ser["error"], "", "empty map serializes cleanly")
	assert_false(
		(empty_ser["entries"] as Dictionary).has(MapDocumentIO.BUILDINGS_ENTRY),
		"map without enterable buildings omits buildings.json completely"
	)
	assert_eq(MapDocumentIO.write(empty_doc, SAVE_EMPTY_PATH), OK)
	var read_empty := MapDocumentIO.read(SAVE_EMPTY_PATH)
	assert_not_null(read_empty["document"], "empty map reads back")
	assert_eq((read_empty["document"] as MapDocument).buildings.size(), 0)
	assert_eq((read_empty["warnings"] as PackedStringArray).size(), 0)

	# 3. Full roundtrip with all 3 blueprints + converted custom footprint + door states.
	var doc := MapDocument.create_flat(Vector2i(32, 32), "grass", "v", 42)
	doc.buildings.append(
		BuildingCatalog.record(
			1,
			BuildingCatalog.BLUEPRINT_TAVERN,
			Vector2(-10.0, -4.0),
			deg_to_rad(15.0),
			0.5,
			"Old Tavern",
			null,
			{
				"door_front": {"open": true, "locked": false},
				"door_storeroom": {"open": false, "locked": true}
			}
		)
	)
	doc.buildings.append(
		BuildingCatalog.record(
			2, BuildingCatalog.BLUEPRINT_WATCHTOWER, Vector2(10.0, -8.0), 0.0, 1.0
		)
	)
	doc.buildings.append(
		BuildingCatalog.record(3, BuildingCatalog.BLUEPRINT_MANOR, Vector2(8.0, 10.0), -0.5, 0.0)
	)
	var custom_fp := StructurePlacement.rect_plan(Vector2(-8.0, 10.0), Vector2(9.0, 7.0), 0.4)
	var conv := BuildingCatalog.from_footprint(custom_fp, 3, "Guild Hall")
	assert_false(conv.is_empty(), "footprint converts cleanly")
	doc.buildings.append(
		BuildingCatalog.record(
			4,
			BuildingCatalog.BLUEPRINT_CUSTOM,
			conv["center"],
			float(conv["yaw"]),
			0.25,
			"Guild Hall",
			conv["plan"] as BuildingPlan
		)
	)
	assert_eq(MapDocumentIO.write(doc, SAVE_FULL_PATH), OK)
	var loaded := MapDocumentIO.read(SAVE_FULL_PATH)
	assert_eq((loaded["warnings"] as PackedStringArray).size(), 0, "zero read warnings")
	var rdoc: MapDocument = loaded["document"]
	assert_not_null(rdoc)
	assert_eq(rdoc.buildings.size(), 4, "all 4 enterable buildings roundtripped")
	var r_tavern := BuildingCatalog.plan_for_record(rdoc.building(1))
	assert_true(r_tavern.is_door_open("door_front"), "door_front open restored")
	assert_true(r_tavern.is_door_locked("door_storeroom"), "door_storeroom GM lock restored")
	var r_custom := BuildingCatalog.plan_for_record(rdoc.building(4))
	assert_eq(r_custom.floor_count(), 3, "3-story custom converted building roundtripped")


# =============================================================================
# 2. HOSTILE PAYLOAD REJECTION (BUILDINGPLAN, MAP IO & P2P DOOR SYNC)
# =============================================================================


func test_hostile_building_plan_and_door_sync_payloads_rejected() -> void:
	var extent := Vector2(40.0, 40.0)
	# > 16 buildings rejected.
	var too_many: Array = []
	for i in range(1, BuildingCatalog.MAX_BUILDINGS + 2):
		(
			too_many
			. append(
				{
					"id": i,
					"blueprint": BuildingCatalog.BLUEPRINT_WATCHTOWER,
					"name": "T%d" % i,
					"center": [0.0, 0.0],
					"yaw": 0.0,
					"base_y": 0.0,
				}
			)
		)
	assert_true(
		BuildingCatalog.list_from({"version": 1, "buildings": too_many}, extent) is String,
		"> 16 buildings rejected"
	)

	# > 4 stories rejected.
	var base_plan := BuildingCatalog.serialize_plan(TavernFixture.build())
	var five_floors: Array = []
	for fi in 5:
		var fcopy: Dictionary = (base_plan["floors"][0] as Dictionary).duplicate(true)
		fcopy["index"] = fi
		fcopy["floor_y"] = float(fi) * 3.0
		five_floors.append(fcopy)
	var bad_stories := base_plan.duplicate(true)
	bad_stories["floors"] = five_floors
	assert_true(BuildingCatalog.deserialize_plan(bad_stories) is String, "> 4 stories rejected")

	# Hostile NaN / Inf / bool-as-number / OOB floor / non-bool door fields rejected.
	for bad_num: Variant in [NAN, INF, -INF, true, "12", null]:
		var bad_rec := {
			"version": 1,
			"buildings":
			[
				{
					"id": 1,
					"blueprint": BuildingCatalog.BLUEPRINT_TAVERN,
					"name": "Bad",
					"center": [bad_num, 0.0],
					"yaw": 0.0,
					"base_y": 0.0,
				}
			],
		}
		assert_true(
			BuildingCatalog.list_from(bad_rec, extent) is String,
			"rejects hostile center %s" % str(bad_num)
		)

	# Off-map center rejected.
	assert_true(
		(
			(
				BuildingCatalog
				. list_from(
					{
						"version": 1,
						"buildings":
						[
							{
								"id": 1,
								"blueprint": BuildingCatalog.BLUEPRINT_TAVERN,
								"name": "Far",
								"center": [500.0, 0.0],
								"yaw": 0.0,
								"base_y": 0.0,
							}
						],
					},
					extent
				)
			)
			is String
		),
		"off-map center rejected"
	)

	# OOB portal floor index rejected.
	var bad_portal := base_plan.duplicate(true)
	(bad_portal["portals"][0] as Dictionary)["floor"] = 99
	assert_true(BuildingCatalog.deserialize_plan(bad_portal) is String, "OOB portal floor rejected")

	# Non-bool door open flag rejected.
	var bad_bool := base_plan.duplicate(true)
	(bad_bool["portals"][0] as Dictionary)["open"] = 1
	assert_true(
		BuildingCatalog.deserialize_plan(bad_bool) is String, "non-bool portal open rejected"
	)

	# Custom building without plan rejected.
	assert_true(
		(
			(
				BuildingCatalog
				. list_from(
					{
						"version": 1,
						"buildings":
						[
							{
								"id": 1,
								"blueprint": BuildingCatalog.BLUEPRINT_CUSTOM,
								"name": "NoPlan",
								"center": [0.0, 0.0],
								"yaw": 0.0,
								"base_y": 0.0,
							}
						],
					},
					extent
				)
			)
			is String
		),
		"custom building missing plan rejected"
	)

	# Hostile P2P door sync packets rejected.
	assert_false(BuildingCatalog.decode_door_sync(PackedByteArray([1, 2, 3]))["ok"])
	var bad_magic := BuildingCatalog.encode_door_sync(
		[{"b": 1, "p": "door_front", "o": true, "l": false}]
	)
	bad_magic[0] = 0x58
	assert_false(BuildingCatalog.decode_door_sync(bad_magic)["ok"], "bad magic rejected")
	var huge := PackedByteArray()
	huge.resize(BuildingCatalog.DOOR_SYNC_MAX_COMPRESSED + 8)
	assert_false(BuildingCatalog.decode_door_sync(huge)["ok"], "oversized packet rejected")


# =============================================================================
# 3. THREE BLUEPRINTS & FOOTPRINT CONVERTER BUILD + MOUNT CLEANLY
# =============================================================================


func test_three_blueprints_and_footprint_converter_build_cleanly() -> void:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass", "v", 3)
	doc.buildings.append(
		BuildingCatalog.record(1, BuildingCatalog.BLUEPRINT_TAVERN, Vector2(-12.0, -8.0), 0.0, 0.0)
	)
	doc.buildings.append(
		BuildingCatalog.record(
			2, BuildingCatalog.BLUEPRINT_WATCHTOWER, Vector2(12.0, -8.0), deg_to_rad(90.0), 0.5
		)
	)
	doc.buildings.append(
		BuildingCatalog.record(3, BuildingCatalog.BLUEPRINT_MANOR, Vector2(0.0, 10.0), 0.0, 0.0)
	)
	var fp := StructurePlacement.rect_plan(
		Vector2(-12.0, 12.0), Vector2(8.0, 6.0), deg_to_rad(35.0)
	)
	var conv := BuildingCatalog.from_footprint(fp, 9, "Capped Keep")  # 9 -> clamped to MAX_STORIES (4)
	assert_eq((conv["plan"] as BuildingPlan).floor_count(), BuildingCatalog.MAX_STORIES)
	doc.buildings.append(
		BuildingCatalog.record(
			4,
			BuildingCatalog.BLUEPRINT_CUSTOM,
			conv["center"],
			float(conv["yaw"]),
			0.0,
			"Capped Keep",
			conv["plan"] as BuildingPlan
		)
	)

	var root := Node3D.new()
	add_child_autofree(root)
	var mgr := BuildingManager.create(doc)
	root.add_child(mgr)
	assert_eq(mgr.building_count(), 4, "all 4 buildings mounted")
	assert_eq(mgr.max_floor_count(), 4, "max_floor_count reports 4")
	for bid: int in [1, 2, 3, 4]:
		var bv := mgr.view_of(bid)
		assert_not_null(bv, "BuildingView %d mounted" % bid)
		assert_null(bv.get_node_or_null("SummerYard"), "outdoor mount omits fake SummerYard")
		assert_gt(bv.plan.door_portals().size(), 0, "Building %d has toggleable doors" % bid)
		assert_gt(
			bv.plan.window_daylight_shafts(0).size(),
			0,
			"Building %d spawns Floor 0 daylight shafts" % bid
		)


# =============================================================================
# 4. AUTHORING PLACE / MOVE / ROTATE / DELETE / CONVERT + UNDO / REDO + PANE UI
# =============================================================================


func test_authoring_place_move_rotate_delete_convert_and_undo_redo() -> void:
	StructureRecipes.ensure_served()
	var map_root := Node3D.new()
	map_root.name = "LevelMap"
	add_child_autofree(map_root)
	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass", "v", 5)
	map_root.add_child(AuthoredTerrain.create(doc))
	var history := AuthoringHistory.new()
	var editor := AuthoringEditor.create(doc, map_root, history)

	# Stamp 2-Story Watchtower.
	var bid := editor.buildings.place_building(
		BuildingCatalog.BLUEPRINT_WATCHTOWER, Vector3(2.0, 0.0, -3.0), 0.0
	)
	assert_gt(bid, 0, "Watchtower stamped")
	assert_eq(doc.buildings.size(), 1)
	var mgr := BuildingManager.of_map(map_root)
	assert_not_null(mgr, "BuildingManager created on map_root")
	assert_eq(mgr.building_count(), 1)

	# Rotate + Move + Preview Cutaway.
	assert_true(editor.buildings.rotate_building(bid, deg_to_rad(30.0)))
	assert_almost_eq(float(doc.building(bid)["yaw"]), deg_to_rad(30.0), 0.001)
	assert_true(editor.buildings.move_building(bid, Vector3(-4.0, 0.0, 5.0)))
	assert_almost_eq((doc.building(bid)["center"] as Vector2).x, -4.0, 0.01)

	editor.buildings.set_preview_floor(0)
	assert_true(mgr.view_of(bid).is_floor_node_visible(0))
	assert_false(mgr.view_of(bid).is_floor_node_visible(1))
	assert_false(mgr.view_of(bid).is_roof_node_visible())
	editor.buildings.set_preview_floor(2)
	assert_true(mgr.view_of(bid).is_roof_node_visible())

	# Delete + Undo/Redo full chain.
	assert_true(editor.buildings.remove_building(bid))
	assert_eq(doc.buildings.size(), 0)
	assert_eq(mgr.building_count(), 0)

	history.undo()  # undo remove
	assert_eq(doc.buildings.size(), 1, "undo restores deleted enterable building")
	assert_eq(mgr.building_count(), 1)
	history.undo()  # undo move
	assert_almost_eq((doc.building(bid)["center"] as Vector2).x, 2.0, 0.01, "undo restores pos")
	history.undo()  # undo rotate
	assert_almost_eq(float(doc.building(bid)["yaw"]), 0.0, 0.001, "undo restores yaw")
	history.undo()  # undo place
	assert_eq(doc.buildings.size(), 0, "undo removes stamped building")
	history.redo()  # redo place
	assert_eq(doc.buildings.size(), 1, "redo re-stamps building")

	# Convert an exterior Structure footprint into an enterable 2-story interior in 1 undo group.
	var ext_plan := StructurePlacement.rect_plan(Vector2(6.0, 6.0), Vector2(8.0, 6.0), 0.25)
	var sid := editor.structures.add(editor.structures.lot("core:cottage", ext_plan, 77))
	assert_gt(sid, 0, "exterior cottage placed")
	assert_eq(doc.structures.size(), 1)
	var conv_id := editor.buildings.convert_structure_to_enterable(sid, 2)
	assert_gt(conv_id, 0, "exterior cottage converted to enterable interior")
	assert_eq(doc.structures.size(), 0, "exterior shell removed on conversion")
	assert_eq(doc.buildings.size(), 2, "enterable interior added on conversion")
	history.undo()
	assert_eq(doc.structures.size(), 1, "single undo restores exterior shell")
	assert_eq(doc.buildings.size(), 1, "single undo removes converted interior")
	history.redo()
	assert_eq(doc.structures.size(), 0, "single redo re-applies conversion")
	assert_eq(doc.buildings.size(), 2)

	# Verify StructureToolPane hides enterable controls by default (Play Events drawer)
	# and exposes them cleanly with 0 ShadowGutter violations once enabled in Authoring.
	var pane := StructureToolPane.new()
	pane.custom_minimum_size = Vector2(240.0, 0.0)
	add_child_autofree(pane)
	assert_false(
		pane.interiors_foldout.visible, "Enterable foldout stays hidden in Play Events drawer"
	)
	assert_false(
		pane.make_enterable_button.visible, "Make enterable stays hidden in Play Events drawer"
	)
	pane.set_enterable_available(true)
	assert_true(pane.interiors_foldout.visible, "Enterable foldout shown in Authoring")
	assert_true(pane.make_enterable_button.visible, "Make enterable shown in Authoring")
	pane.interiors_foldout.expanded = true
	await wait_process_frames(2)
	for tw in get_tree().get_processed_tweens():
		tw.custom_step(SETTLE_S)
	await wait_process_frames(2)
	assert_not_null(pane.enterable_toggle)
	assert_eq(pane.blueprint_buttons.size(), 3, "3 enterable blueprint chips")
	assert_eq(pane.cutaway_tabs.tab_ids().size(), 3, "1F / 2F / Roof cutaway preview tabs")
	var emitted_floors: Array[int] = []
	pane.cutaway_preview_changed.connect(func(fi: int) -> void: emitted_floors.append(fi))
	pane.cutaway_tabs.tab_selected.emit(&"roof")
	assert_eq(
		emitted_floors,
		[BuildingCatalog.MAX_STORIES],
		"Roof tab emits BuildingCatalog.MAX_STORIES so 3F/4F buildings show full roof"
	)
	assert_lte(pane.size.x, 480.0, "StructureToolPane stays strictly <= 480 px")
	assert_eq(
		ShadowGutter.violations(pane.interiors_foldout),
		[],
		"Enterable Interiors foldout has 0 ShadowGutter violations"
	)


# =============================================================================
# 5. PLAY FLOOR SWITCHER, GRID DECKS, TOKEN CUTAWAY & ROOT-WINDOW FOCUS GUARD
# =============================================================================


func test_play_floor_switcher_grid_decks_token_hiding_and_root_window_focus_guard() -> void:
	var ctx := _make_play_map_with_tavern()
	var bv: BuildingView = ctx["view"]
	var grid: GridOverlay = ctx["grid"]
	var ground: GroundHeightField = ctx["ground"]

	var tok_f0 := _make_token("Innkeeper", "t_f0", Vector3(-1.0, 0.0, 0.5), true)
	var tok_f1 := _make_token("Bard", "t_f1", Vector3(-0.5, 3.2, 3.2), false)
	var tok_out := _make_token("Guard", "t_out", Vector3(0.0, 0.0, 9.0), false)

	var bpc := BuildingPlayController.new()
	add_child_autofree(bpc)
	bpc.setup(null, ctx["cam"], null)
	bpc.on_map_loaded(LevelData.new(), ctx["root"], ctx["doc"])

	assert_true(bpc.has_buildings(), "controller discovered mounted Tavern")
	assert_true(bpc.floor_pill.visible, "Floor Switcher HUD pill shown automatically")
	assert_lte(bpc.floor_pill.size.x, 480.0, "Floor Switcher pill width <= 480 px")
	assert_eq(
		ShadowGutter.violations(bpc.floor_pill),
		[],
		"Floor Switcher pill has 0 ShadowGutter violations"
	)

	assert_null(
		bv.fow, "Outdoor BuildingManager mount skips FowField SubViewports while FoW is OFF"
	)
	bv.ensure_fow()
	var fow_updates_before := bv.fow.update_count()

	# Roof view (2): roof visible, all tokens unhidden by cutaway, 0 deck layers.
	bpc.set_cutaway_floor(2)
	ctx["mgr"].sync_grid_decks(grid, ground)
	assert_true(bv.is_roof_node_visible(), "Roof visible at cutaway_floor = 2")
	assert_false(tok_f0.is_hidden_by_cutaway())
	assert_false(tok_f1.is_hidden_by_cutaway())
	assert_false(tok_out.is_hidden_by_cutaway())
	assert_eq(grid.deck_stack_count(), 0, "Roof view clears multi-deck stack")

	# 2F view (1): roof hidden, Floor 0 + Floor 1 visible, 2 deck layers, Floor 1 token visible.
	bpc.set_cutaway_floor(1)
	ctx["mgr"].sync_grid_decks(grid, ground)
	assert_false(bv.is_roof_node_visible(), "Roof hidden on 2F")
	assert_true(bv.is_floor_node_visible(0), "Floor 0 visible through atrium on 2F")
	assert_true(bv.is_floor_node_visible(1), "Floor 1 visible on 2F")
	assert_false(tok_f1.is_hidden_by_cutaway(), "Floor 1 token visible on 2F")
	assert_eq(grid.deck_stack_count(), 2, "2F binds 2 GridOverlay deck layers")

	# 1F view (0): Floor 1 + Roof hidden, Floor 1 token cleanly hidden, Floor 0 + outdoor visible!
	bpc.set_cutaway_floor(0)
	ctx["mgr"].sync_grid_decks(grid, ground)
	assert_true(bv.is_floor_node_visible(0), "Floor 0 visible on 1F")
	assert_false(bv.is_floor_node_visible(1), "Floor 1 hidden on 1F")
	assert_false(bv.is_roof_node_visible(), "Roof hidden on 1F")
	assert_true(tok_f1.is_hidden_by_cutaway(), "Floor 1 token hidden on 1F cutaway")
	assert_false(tok_f1.rigid_body.visible, "Floor 1 token body hidden on 1F cutaway")
	assert_false(tok_f1.rigid_body.input_ray_pickable, "Floor 1 token unpickable when cut away")
	assert_false(tok_f0.is_hidden_by_cutaway(), "Floor 0 token stays visible on 1F")
	assert_false(tok_out.is_hidden_by_cutaway(), "Outdoor token stays visible on 1F")
	assert_eq(grid.deck_stack_count(), 1, "1F binds 1 GridOverlay deck layer")

	# Strict FoW decoupling: floor switching never triggers FowField recompute.
	assert_eq(
		bv.fow.update_count(),
		fow_updates_before,
		"Floor cutaway switching triggers 0 FowField recomputes"
	)

	# Root-Window LineEdit & TextEdit focus guard for PageUp / PageDown!
	var root_edit := LineEdit.new()
	get_tree().root.add_child(root_edit)
	root_edit.grab_focus()
	await wait_process_frames(1)
	var pgup := InputEventKey.new()
	pgup.keycode = KEY_PAGEUP
	pgup.pressed = true
	assert_false(
		bpc.handle_input(pgup), "PageUp MUST NOT fire while root-Window LineEdit holds focus"
	)
	assert_eq(bpc.cutaway_floor, 0, "cutaway_floor unchanged while root LineEdit focused")
	root_edit.release_focus()
	root_edit.queue_free()

	var root_text := TextEdit.new()
	get_tree().root.add_child(root_text)
	root_text.grab_focus()
	await wait_process_frames(1)
	assert_false(
		bpc.handle_input(pgup), "PageUp MUST NOT fire while root-Window TextEdit holds focus"
	)
	root_text.release_focus()
	root_text.queue_free()
	await wait_process_frames(1)

	# Once focus is cleared, PageUp steps 1F -> 2F and PageDown steps 2F -> 1F!
	assert_true(bpc.handle_input(pgup), "PageUp steps floor when no text input focused")
	assert_eq(bpc.cutaway_floor, 1, "PageUp advanced from 1F to 2F")
	var pgdn := InputEventKey.new()
	pgdn.keycode = KEY_PAGEDOWN
	pgdn.pressed = true
	assert_true(bpc.handle_input(pgdn), "PageDown steps floor when no text input focused")
	assert_eq(bpc.cutaway_floor, 0, "PageDown stepped back to 1F")

	# Clean teardown restores upper-floor token cutaway state and hides HUD pill.
	bpc.on_map_clearing()
	assert_false(bpc.floor_pill.visible, "HUD pill hidden on map clear")
	assert_false(bpc.is_processing(), "controller stops _process on map clear")
	assert_false(tok_f1.is_hidden_by_cutaway(), "upper-floor token restored on map clear")
	assert_true(tok_f1.rigid_body.visible, "upper-floor token body restored on map clear")


# =============================================================================
# 6. CLICKABLE SWINGING DOORS, LIGHT + FOW LIVE UPDATE, P2P SYNC & GM LOCK
# =============================================================================


func test_clickable_doors_light_fow_p2p_sync_late_joiner_and_gm_lock() -> void:
	var host_ctx := _make_play_map_with_tavern()
	var host_bv: BuildingView = host_ctx["view"]

	var hero := _make_token("Hero", "w2_hero", TavernFixture.HALL_OBSERVER_POS, true)
	var bandit := _make_token("Bandit", "w2_bandit", TavernFixture.TARGET_STOREROOM_FLOOR0, false)
	assert_not_null(hero)

	var vc := VisibilityController.new()
	add_child_autofree(vc)
	vc.setup(null)
	vc.on_map_loaded(LevelData.new(), host_ctx["root"], host_ctx["doc"])
	vc.set_enabled(true, false)
	vc.set_preview_as_player(true)

	var host_bpc := BuildingPlayController.new()
	add_child_autofree(host_bpc)
	host_bpc.visibility_controller = vc
	host_bpc.setup(null, host_ctx["cam"], null)
	host_bpc.on_map_loaded(LevelData.new(), host_ctx["root"], host_ctx["doc"])
	host_bpc.set_cutaway_floor(0)

	# 1. Analytical 3D ray picking hits the closed Floor 0 storeroom door at (3.0, 1.1, 0.0).
	var pick := host_bpc.pick_door_from_ray(Vector3(0.0, 1.1, 0.0), Vector3(1.0, 0.0, 0.0))
	assert_false(pick.is_empty(), "ray hits closed storeroom door")
	assert_eq(int(pick["building_id"]), 1)
	assert_eq(String(pick["portal_id"]), "door_storeroom")

	# Nearest door query for E-key interaction near storeroom doorway.
	var near := host_bpc.find_nearest_door(Vector3(2.0, 0.0, 0.0))
	assert_eq(String(near.get("portal_id", "")), "door_storeroom")

	# Before opening: bandit behind closed storeroom door is FoW-hidden; dark inside doorway.
	assert_true(bandit.is_hidden_by_fow(), "Bandit hidden behind closed storeroom door")
	var f1_light_before := host_bv.light_pools._floor_rgba[1].duplicate()
	var probe := Vector2(3.6, 0.0)
	var closed_a := host_bv.light_pools.sample(0, probe).a

	# 2. Toggle door open with smooth animation -> live-updates FloorLightPools & FowField!
	var stats := host_bpc.request_toggle_door(1, "door_storeroom", true)
	assert_true(host_bv.plan.is_door_open("door_storeroom"), "storeroom door opened")
	for tw in get_tree().get_processed_tweens():
		tw.custom_step(1.0)
	assert_almost_eq(
		host_bv.get_door_pivot("door_storeroom").rotation.y,
		host_bv.door_target_yaw("door_storeroom"),
		0.001,
		"door pivot animated smoothly to open swing angle"
	)
	assert_gt(
		host_bv.light_pools.sample(0, probe).a,
		closed_a + 0.08,
		"opening door spills Main Hall light into storeroom"
	)
	assert_eq(
		host_bv.light_pools._floor_rgba[1],
		f1_light_before,
		"0 bytes cross-floor light bleed on Floor 1"
	)
	assert_false(bandit.is_hidden_by_fow(), "opening door reveals Bandit through FowField FoW")
	(
		gut
		. p(
			(
				"W2 door toggle CPU: light=%.3f ms, fow=%.3f ms, total=%.3f ms"
				% [
					float(stats.get("light_cpu_ms", 0.0)),
					float(stats.get("los_fow_cpu_ms", 0.0)),
					float(stats.get("total_cpu_ms", 0.0)),
				]
			)
		)
	)

	# 3. GM locks front door and encodes compact P2P sync packet to a second client map.
	assert_true(host_bpc.set_door_locked(1, "door_front", true, false), "GM locks front door")
	assert_true(host_bv.plan.is_door_locked("door_front"))
	var sync_pkt := host_bpc.encode_doors_sync()
	assert_gt(sync_pkt.size(), BuildingCatalog.DOOR_SYNC_HEADER_BYTES)
	assert_lt(sync_pkt.size(), 512, "door sync packet is ultra-compact")

	var client_ctx := _make_play_map_with_tavern()
	var client_bv: BuildingView = client_ctx["view"]
	var client_bpc := BuildingPlayController.new()
	add_child_autofree(client_bpc)
	client_bpc.setup(null, client_ctx["cam"], null)
	client_bpc.on_map_loaded(LevelData.new(), client_ctx["root"], client_ctx["doc"])
	assert_false(client_bv.plan.is_door_open("door_storeroom"), "client starts closed")
	assert_true(
		client_bpc.apply_visual_settings_sync({"building_doors": sync_pkt}),
		"client applies host door sync cleanly"
	)
	assert_true(client_bv.plan.is_door_open("door_storeroom"), "client mirrored open storeroom")
	assert_true(client_bv.plan.is_door_locked("door_front"), "client mirrored GM-locked front")

	# 4. Player CANNOT open or unlock a GM-locked door (both client-side and host-side RPC!).
	NetworkManager._connection_state = NetworkManager.ConnectionState.JOINED
	NetworkManager.set_player_role(NetworkManager.PlayerRole.PLAYER)
	var refused := client_bpc.request_toggle_door(1, "door_front", false)
	assert_true(bool(refused.get("refused", false)), "Player refused locally on GM-locked door")
	assert_false(client_bv.plan.is_door_open("door_front"), "GM-locked door stays closed")
	assert_false(
		client_bpc.set_door_locked(1, "door_front", false, false),
		"Player cannot unlock GM-locked door"
	)

	# Host-side RPC enforcement:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	NetworkManager._players[42] = {"name": "Rogue", "role": NetworkManager.PlayerRole.PLAYER}
	assert_false(
		host_bpc.handle_client_door_toggle(42, 1, "door_front"),
		"Host refuses client toggle on GM-locked door"
	)
	assert_false(host_bv.plan.is_door_open("door_front"), "Host GM-locked door stays closed")
	assert_false(
		host_bpc.handle_client_door_lock(42, 1, "door_front", false),
		"Host refuses client door lock mutation"
	)
	assert_false(
		host_bpc.handle_client_door_toggle(999, 1, "door_storeroom"), "Host refuses unknown peer id"
	)
	assert_false(
		host_bpc.handle_client_door_toggle(42, -1, "door_storeroom"),
		"Host refuses negative building id"
	)
	assert_false(
		host_bpc.handle_client_door_toggle(42, 1, "no_such_door"), "Host refuses unknown portal id"
	)
	assert_true(
		host_bpc.handle_client_door_toggle(42, 1, "door_storeroom"),
		"Host accepts valid client toggle on unlocked door"
	)
	assert_false(host_bv.plan.is_door_open("door_storeroom"), "storeroom toggled closed")

	# 5. Late-joiner signal connected & disconnected cleanly on _exit_tree.
	var probe_bpc := BuildingPlayController.new()
	add_child(probe_bpc)
	probe_bpc.setup(null)
	assert_true(
		NetworkManager.late_joiner_connected.is_connected(probe_bpc._on_late_joiner_connected),
		"BuildingPlayController listens to late_joiner_connected"
	)
	probe_bpc.queue_free()
	await wait_process_frames(2)
	assert_false(
		NetworkManager.late_joiner_connected.is_connected(
			Callable(probe_bpc, &"_on_late_joiner_connected")
		),
		"late_joiner_connected disconnected cleanly on _exit_tree"
	)


# =============================================================================
# 7. REWORK ROUND 1 REGRESSION TESTS (OUTDOOR FOW, ROOF/FOW DOOR GATES, DRAG/REMOTE
#    CUTAWAY, TOKEN CLICK PRIORITY, SCALED WORLD_TOP, FAST PREVIEW & RIDGE BOUNDS)
# =============================================================================


func test_outdoor_fow_overlay_active_with_skip_mask_and_clears_stale_occluders() -> void:
	var ctx := _make_play_map_with_tavern()
	var bv: BuildingView = ctx["view"]
	var hero := _make_token("OutdoorScout", "rw_scout", TavernFixture.HALL_OBSERVER_POS, true)
	assert_not_null(hero)

	# Outdoor BuildingView does NOT own a SummerYard -> FowOverlay stays active for outdoor
	# terrain with fow_skip_mask masking out the building footprint (0 double-glazing).
	assert_false(bv.has_yard(), "outdoor mounted BuildingView has_yard() == false")
	assert_null(bv.fow, "outdoor mounted BuildingView starts with 0 FowField SubViewports")

	var vc := VisibilityController.new()
	add_child_autofree(vc)
	vc.setup(null, ctx["cam"], null)
	vc.on_map_loaded(LevelData.new(), ctx["root"], ctx["doc"])
	vc.set_enabled(true, false)

	assert_not_null(bv.fow, "enabling FoW lazily allocates BuildingView FowField")
	assert_eq(vc.fow, bv.fow, "single-building map binds BuildingView FowField")
	assert_not_null(vc._overlay_mesh, "FowOverlay mesh created for outdoor terrain")
	assert_true(vc._overlay_mesh.visible, "FowOverlay stays VISIBLE on outdoor authored maps")
	assert_almost_eq(
		float(vc._overlay_mat.get_shader_parameter("fow_skip_on")),
		1.0,
		0.001,
		"FowOverlay enables building footprint skip mask to avoid double-glazing"
	)
	assert_not_null(
		vc._overlay_mat.get_shader_parameter("fow_skip_mask"), "fow_skip_mask texture bound"
	)

	# Outdoor custom occluders apply AND clear cleanly when emptied (no stale wall retained).
	vc.set_custom_occluders(
		PackedVector2Array([Vector2(0.0, 6.0), Vector2(4.0, 6.0)]),
		PackedFloat32Array([0.0, 6.0, 4.0, 6.0, 0.0, 3.0, 55.0])
	)
	vc.recompute_now()
	assert_false(vc.fow._ext_segments_2d[0].is_empty(), "custom outdoor occluder injected")
	vc.set_custom_occluders(PackedVector2Array(), PackedFloat32Array())
	vc.recompute_now()
	assert_true(
		vc.fow._ext_segments_2d[0].is_empty(),
		"clearing custom occluders clears single-building FowField external occluders"
	)

	# Standalone fixture WITH SummerYard still suppresses FowOverlay as before.
	var stand_root := Node3D.new()
	add_child_autofree(stand_root)
	var stand_bv := BuildingView.new()
	stand_root.add_child(stand_bv)
	stand_bv.setup(TavernFixture.build(), Rect2(-16.0, -16.0, 32.0, 32.0), null, true, true)
	assert_true(stand_bv.has_yard(), "standalone fixture owns SummerYard")
	vc.on_map_loaded(LevelData.new(), stand_root, null)
	vc.set_enabled(true, false)
	assert_false(vc._overlay_mesh.visible, "standalone SummerYard BuildingView hides FowOverlay")


func test_doors_blocked_through_closed_roof_unexplored_fow_and_token_clicks() -> void:
	var ctx := _make_play_map_with_tavern()
	var bv: BuildingView = ctx["view"]
	var hero := _make_token("Hero", "rw_h", TavernFixture.HALL_OBSERVER_POS, true)
	assert_not_null(hero)

	var vc := VisibilityController.new()
	add_child_autofree(vc)
	vc.setup(null, ctx["cam"], null)
	vc.on_map_loaded(LevelData.new(), ctx["root"], ctx["doc"])
	vc.set_enabled(true, false)
	vc.set_preview_as_player(true)

	var bpc := BuildingPlayController.new()
	add_child_autofree(bpc)
	bpc.visibility_controller = vc
	bpc.setup(null, ctx["cam"], null)
	bpc.on_map_loaded(LevelData.new(), ctx["root"], ctx["doc"])

	# 1. Closed Roof (cutaway_floor = 2): interior storeroom door is NOT pickable or E-reachable,
	#    while exterior front door remains pickable!
	bpc.set_cutaway_floor(2)
	assert_false(bv.roof_hidden, "Roof is closed")
	assert_true(
		bpc.pick_door_from_ray(Vector3(0.0, 1.1, 0.0), Vector3(1.0, 0.0, 0.0)).is_empty(),
		"Interior storeroom door cannot be ray-picked through a closed roof"
	)
	assert_true(
		bpc.find_nearest_door(Vector3(2.5, 0.0, 0.0), 1.5).is_empty(),
		"Interior storeroom door cannot be E-interacted through a closed roof"
	)
	var ext_pick := bpc.pick_door_from_ray(Vector3(0.0, 1.1, 8.0), Vector3(0.0, 0.0, -1.0))
	assert_eq(
		String(ext_pick.get("portal_id", "")),
		"door_front",
		"Exterior front door stays clickable even with Roof shown"
	)

	# 2. Unexplored FoW door (Floor 1 door_guest_north with observer only on Floor 0):
	#    never picked, never toggled locally in Player view, and refused by Host RPC!
	bpc.set_cutaway_floor(1)
	assert_true(
		bpc.pick_door_from_ray(Vector3(1.0, 4.3, -4.3), Vector3(1.0, 0.0, 0.0)).is_empty(),
		"Unexplored Floor 1 interior door is invisible to Player ray-pick"
	)
	assert_true(
		bpc.find_nearest_door(Vector3(2.5, 3.2, -4.3), 2.0).is_empty(),
		"Unexplored Floor 1 interior door is invisible to Player E-interact"
	)
	var unexp := bpc.request_toggle_door(1, "door_guest_north", false)
	assert_eq(
		String(unexp.get("reason", "")),
		"unexplored",
		"Player request_toggle_door refuses unexplored door"
	)
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	NetworkManager._players[42] = {"name": "Rogue", "role": NetworkManager.PlayerRole.PLAYER}
	assert_false(
		bpc.handle_client_door_toggle(42, 1, "door_guest_north"),
		"Host refuses client RPC toggling an unexplored interior door"
	)
	assert_false(bv.plan.is_door_open("door_guest_north"), "Unexplored door stays closed")

	# 3. Visible token standing in doorway yields click to token selection instead of toggling door.
	bpc.set_cutaway_floor(0)
	bpc.token_under_pointer = func(_pos: Vector2) -> bool: return true
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = ctx["cam"].unproject_position(Vector3(3.0, 1.1, 0.0))
	assert_false(
		bpc.handle_input(click), "Door click yields when pointer is over a visible board token"
	)
	assert_false(bv.plan.is_door_open("door_storeroom"), "Door stayed closed under token click")
	bpc.token_under_pointer = Callable()

	# Cutaway-hidden token never blocks visibility hit checks.
	var cut_tok := _make_token("Upstairs", "rw_cut", Vector3(0.0, 3.2, 3.0), false)
	cut_tok.set_cutaway_hidden(true)
	assert_false(
		GameMap._is_token_visible_to_viewer(cut_tok, false),
		"Cutaway-hidden token is treated as non-blocking even in GM view"
	)


func test_drag_remote_token_cutaway_scaled_world_top_fast_preview_and_ridge_bounds() -> void:
	# 1. Mid-drag transform_updated & remote network interpolation update upper-floor cutaway.
	var ctx := _make_play_map_with_tavern()
	var mgr: BuildingManager = ctx["mgr"]
	var mover := _make_token("Climber", "rw_climb", Vector3(-0.5, 0.0, 3.2), false)
	var bpc := BuildingPlayController.new()
	add_child_autofree(bpc)
	bpc.setup(null, ctx["cam"], null)
	bpc.on_map_loaded(LevelData.new(), ctx["root"], ctx["doc"])
	bpc.set_cutaway_floor(0)
	assert_false(mover.is_hidden_by_cutaway(), "Token on Floor 0 starts visible on 1F cutaway")

	# Mid-drag transform_updated moving token onto Floor 1 balcony hides it immediately.
	mover.rigid_body.global_position = Vector3(-0.5, 3.2, 3.2)
	mover.transform_updated.emit()
	assert_true(
		mover.is_hidden_by_cutaway(), "Mid-drag transform_updated hides token moved to Floor 1"
	)

	# Remote network interpolation moving token back to Floor 0 without signals updates via _process.
	mover.rigid_body.global_position = Vector3(-0.5, 0.0, 3.2)
	await wait_process_frames(2)
	assert_false(
		mover.is_hidden_by_cutaway(),
		"Remote network interpolation moving token to Floor 0 restores visibility"
	)

	# 2. BuildingManager.world_top() respects scaled/offset map transforms.
	var unscaled_top := mgr.world_top()
	mgr.scale = Vector3(2.0, 2.0, 2.0)
	mgr.position = Vector3(0.0, 3.0, 0.0)
	assert_almost_eq(
		mgr.world_top(),
		unscaled_top * 2.0 + 3.0,
		0.01,
		"BuildingManager.world_top() transforms through global_transform on scaled/offset maps"
	)
	mgr.scale = Vector3.ONE
	mgr.position = Vector3.ZERO

	# 3. Authoring preview_building() moves existing BuildingView directly without rebuilding!
	var map_root := Node3D.new()
	map_root.name = "LevelMap"
	add_child_autofree(map_root)
	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass", "v", 9)
	map_root.add_child(AuthoredTerrain.create(doc))
	var history := AuthoringHistory.new()
	var editor := AuthoringEditor.create(doc, map_root, history)
	var bid := editor.buildings.place_building(
		BuildingCatalog.BLUEPRINT_WATCHTOWER, Vector3(0.0, 0.0, 0.0), 0.0
	)
	var emgr := BuildingManager.of_map(map_root)
	var bv_before := emgr.view_of(bid)
	assert_true(editor.buildings.preview_building(bid, Vector2(4.0, -2.0), 0.5))
	assert_same(
		emgr.view_of(bid), bv_before, "preview_building() reuses existing BuildingView (0 rebuild)"
	)
	assert_almost_eq(bv_before.position.x, 4.0, 0.01, "preview_building() updates position live")
	assert_almost_eq(bv_before.rotation.y, 0.5, 0.01, "preview_building() updates rotation live")
	editor.buildings.end_preview(bid)
	assert_same(emgr.view_of(bid), bv_before, "end_preview() restores transform without rebuild")
	assert_almost_eq(bv_before.position.x, 0.0, 0.01, "end_preview() restored original position")

	# Rejected off-map drag after preview_building() snaps mesh back to original transform.
	assert_true(editor.buildings.preview_building(bid, Vector2(5.0, -3.0), 0.7))
	assert_almost_eq(bv_before.position.x, 5.0, 0.01, "preview shifted mesh before off-map drop")
	assert_false(
		editor.buildings.move_building(bid, Vector3(999.0, 0.0, 0.0)),
		"off-map move_building() rejected"
	)
	assert_almost_eq(
		bv_before.position.x, 0.0, 0.01, "rejected off-map drag snapped X back to origin"
	)
	assert_almost_eq(
		bv_before.position.z, 0.0, 0.01, "rejected off-map drag snapped Z back to origin"
	)
	assert_almost_eq(
		bv_before.rotation.y, 0.0, 0.01, "rejected off-map drag snapped yaw back to original"
	)

	# 4. BuildingPlanIO rejects excessive ridge_y / roof rise bounds.
	var bad_ridge := BuildingCatalog.serialize_plan(TavernFixture.build())
	(bad_ridge["roof"] as Dictionary)["ridge_y"] = 5000.0
	assert_true(
		BuildingCatalog.deserialize_plan(bad_ridge) is String, "ridge_y > MAX_ABS_HEIGHT_M rejected"
	)
	var bad_rise := BuildingCatalog.serialize_plan(TavernFixture.build())
	(bad_rise["roof"] as Dictionary)["ridge_y"] = 60.0
	assert_true(
		BuildingCatalog.deserialize_plan(bad_rise) is String,
		"ridge_y - base_y > MAX_ROOF_RISE_M rejected"
	)


func test_fow_explored_preserved_across_toggle_and_full_sync() -> void:
	# 1. Zero-building map: GM disable/re-enable AND client FULL sync preserve explored fog.
	var hero := _make_token("Scout", "rw2_h0", Vector3(-12.0, 0.0, -12.0), true)
	hero.set_vision_radius(3.0)
	var host_vc0 := VisibilityController.new()
	add_child_autofree(host_vc0)
	host_vc0.setup(null)
	host_vc0.on_map_loaded(LevelData.new(), null, null)
	host_vc0.set_enabled(true, false)
	var brushed := Vector2(10.0, 10.0)
	host_vc0.set_brush_radius(3.0)
	assert_true(host_vc0.apply_brush_at(Vector3(10.0, 0.0, 10.0), true, false))
	assert_true(host_vc0.fow.is_explored_2d(0, brushed), "0-building spot brushed explored")

	host_vc0.set_enabled(false, false)
	host_vc0.set_enabled(true, false)
	assert_true(
		host_vc0.fow.is_explored_2d(0, brushed),
		"0-building map preserves explored fog across set_enabled(false -> true)"
	)

	var client_vc0 := VisibilityController.new()
	add_child_autofree(client_vc0)
	client_vc0.setup(null)
	client_vc0.on_map_loaded(LevelData.new(), null, null)
	var full0 := host_vc0.encode_sync_full()
	assert_true(client_vc0.apply_sync_bytes(full0), "0-building client applies FULL sync")
	assert_true(
		client_vc0.fow.is_explored_2d(0, brushed),
		"0-building client preserves FULL-synced explored fog after set_enabled(true)"
	)

	# 2. Multi-building (2-building) map: GM disable/re-enable AND client FULL sync preserve
	#    explored fog on both Floor 0 and Floor 1!
	var map2 := Node3D.new()
	add_child_autofree(map2)
	var doc2 := MapDocument.create_flat(Vector2i(32, 32), "grass", "v", 13)
	doc2.buildings.append(
		BuildingCatalog.record(1, BuildingCatalog.BLUEPRINT_TAVERN, Vector2(-10.0, 0.0), 0.0, 0.0)
	)
	doc2.buildings.append(
		BuildingCatalog.record(
			2, BuildingCatalog.BLUEPRINT_WATCHTOWER, Vector2(12.0, 0.0), 0.0, 0.0
		)
	)
	map2.add_child(BuildingManager.create(doc2))

	var host_vc2 := VisibilityController.new()
	add_child_autofree(host_vc2)
	host_vc2.setup(null)
	host_vc2.on_map_loaded(LevelData.new(), map2, doc2)
	host_vc2.set_enabled(true, false)
	assert_eq(host_vc2.fow.floor_count, 2, "2-building map configures 2-floor FowField")
	var spot_f0 := Vector2(12.0, 0.0)
	var spot_f1 := Vector2(-10.0, 3.0)
	assert_true(host_vc2.fow.paint_explored_circle(0, spot_f0, 2.5, true))
	assert_true(host_vc2.fow.paint_explored_circle(1, spot_f1, 2.5, true))

	host_vc2.set_enabled(false, false)
	host_vc2.set_enabled(true, false)
	assert_true(
		host_vc2.fow.is_explored_2d(0, spot_f0),
		"2-building map preserves Floor 0 explored fog across set_enabled(false -> true)"
	)
	assert_true(
		host_vc2.fow.is_explored_2d(1, spot_f1),
		"2-building map preserves Floor 1 explored fog across set_enabled(false -> true)"
	)

	var client_vc2 := VisibilityController.new()
	add_child_autofree(client_vc2)
	client_vc2.setup(null)
	client_vc2.on_map_loaded(LevelData.new(), map2, doc2)
	var full2 := host_vc2.encode_sync_full()
	assert_true(client_vc2.apply_sync_bytes(full2), "2-building client applies FULL sync")
	assert_true(
		client_vc2.fow.is_explored_2d(0, spot_f0),
		"2-building client preserves FULL-synced Floor 0 explored fog"
	)
	assert_true(
		client_vc2.fow.is_explored_2d(1, spot_f1),
		"2-building client preserves FULL-synced Floor 1 explored fog"
	)
