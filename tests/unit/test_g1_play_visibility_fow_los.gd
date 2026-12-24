extends GutTest

## End-to-end G1 Play Dynamic Visibility, Fog of War & 3D LOS / Cover Sightline verification:
## - Default-OFF backward compatibility and zero idle per-frame recomputation
## - TTVisibilityNative + FowField integration AND pure GDScript fallback parity
## - Occluder extraction (custom, RoomPlan doorways, MapDocument walls/structures, doors)
## - GM vs Player perspective filtering (hides unseen enemies + roster, keeps GM control)
## - Per-token vision radius & darkvision overrides with sparse serialization
## - GM Reveal / Hide manual fog brush, Reveal All, Reset Explored, and P2P sync roundtrip
## - 3D Line-of-Sight & Cover Sightline preview (Clear / Partial Cover / Blocked)
## - FowPane UI width (<= 480 px), ShadowGutter compliance, card exclusivity, clean teardown

const PLAY_SCENE := preload("res://scenes/states/playing/gameplay_menu.tscn")
const SETTLE_S := 3.0

var _saved_connection_state: NetworkManager.ConnectionState = NetworkManager.ConnectionState.OFFLINE
var _saved_role: NetworkManager.PlayerRole = NetworkManager.PlayerRole.PLAYER


func before_each() -> void:
	_saved_connection_state = NetworkManager._connection_state
	_saved_role = NetworkManager.get_local_role()


func _make_board_token(
	token_name: String,
	net_id: String,
	pos: Vector3,
	player_controlled: bool = false,
	vis_to_players: bool = true
) -> BoardToken:
	var token := BoardToken.new()
	token._factory_created = true
	token.token_name = token_name
	token.network_id = net_id
	token.is_player_controlled = player_controlled
	token.is_visible_to_players = vis_to_players
	var body := RigidBody3D.new()
	body.name = "RigidBody3D"
	token.add_child(body)
	token.rigid_body = body
	add_child_autofree(token)
	body.global_position = pos
	return token


func _make_vc() -> VisibilityController:
	var vc := VisibilityController.new()
	add_child_autofree(vc)
	vc.setup(null)
	return vc


func after_each() -> void:
	NetworkManager._connection_state = _saved_connection_state
	NetworkManager.set_player_role(_saved_role)
	GameState.clear_all_tokens()


# =============================================================================
# 1. DEFAULT-OFF BACKWARD COMPATIBILITY & ZERO IDLE RECOMPUTE
# =============================================================================


func test_default_off_backward_compatibility_and_zero_idle_recompute() -> void:
	var vc := _make_vc()
	var hero := _make_board_token("Hero", "hero_1", Vector3(-4.0, 0.0, 0.0), true)
	var enemy := _make_board_token("Goblin", "goblin_1", Vector3(6.0, 0.0, 0.0), false)
	vc.on_map_loaded(LevelData.new(), null, null)

	assert_false(vc.enabled, "Fog of War defaults to OFF on every map")
	assert_false(vc.preview_as_player, "Preview as Player defaults to OFF")
	assert_false(vc.is_processing(), "Idle disabled VisibilityController does not tick _process")
	assert_eq(vc.recompute_count(), 0, "Zero recomputes while FoW is OFF")
	assert_false(hero.is_hidden_by_fow(), "Hero stays visible when FoW is OFF")
	assert_false(enemy.is_hidden_by_fow(), "Enemy stays visible when FoW is OFF")
	assert_true(enemy.rigid_body.visible, "Enemy RigidBody stays visible when FoW is OFF")

	# Moving a token while FoW is OFF must never trigger recomputation.
	hero.rigid_body.global_position = Vector3(-2.0, 0.0, 0.0)
	hero.transform_changed.emit()
	await wait_process_frames(3)
	assert_eq(vc.recompute_count(), 0, "Token move with FoW OFF triggers 0 recomputes")

	# Enabling FoW computes once, then stops processing at rest (0 idle CPU).
	vc.set_enabled(true, false)
	var count_after_enable := vc.recompute_count()
	assert_eq(count_after_enable, 1, "Enabling FoW runs one recompute")
	await wait_process_frames(4)
	assert_eq(vc.recompute_count(), count_after_enable, "Idle frames run 0 extra recomputes")
	assert_false(vc.is_processing(), "Controller stops _process() once clean at rest")

	# Moving an observer marks dirty and triggers one coalesced recompute on the next frame.
	hero.rigid_body.global_position = Vector3(-1.0, 0.0, 1.0)
	hero.transform_changed.emit()
	hero.transform_updated.emit()
	await wait_process_frames(2)
	assert_eq(
		vc.recompute_count(), count_after_enable + 1, "Multiple same-frame moves coalesce into 1"
	)


# =============================================================================
# 2. NATIVE ENGINE + GDSCRIPT FALLBACK PARITY
# =============================================================================


func test_visibility_native_and_gdscript_fallback_clip_walls_and_3d_los() -> void:
	var segs := PackedVector2Array([Vector2(3.0, -6.0), Vector2(3.0, 6.0)])
	var origin := Vector2(-2.0, 0.0)
	var radius := 18.0

	# Active path (TTVisibilityNative when loaded, else GDScript fallback).
	var poly := VisibilityNative.visibility_polygon_2d(origin, radius, segs)
	assert_gte(poly.size(), 8, "2D visibility polygon generated")
	assert_true(
		VisibilityNative.point_in_polygon_2d(Vector2(1.0, 0.0), poly, true),
		"point in front of wall is visible"
	)
	assert_false(
		VisibilityNative.point_in_polygon_2d(Vector2(6.0, 0.0), poly, false),
		"point behind wall is blocked"
	)

	# Explicit pure GDScript fallback verification (runs even when native IS loaded!).
	var fb_poly := VisibilityNative.fallback_visibility_polygon_2d(origin, radius, segs)
	assert_gte(fb_poly.size(), 8, "GDScript fallback polygon generated")
	assert_true(
		Geometry2D.is_point_in_polygon(Vector2(1.0, 0.0), fb_poly),
		"GDScript fallback sees point in front of wall"
	)
	assert_false(
		Geometry2D.is_point_in_polygon(Vector2(6.0, 0.0), fb_poly),
		"GDScript fallback blocks point behind wall"
	)

	# 3D wall quad & horizontal slab fallback parity with native.
	var quads := PackedFloat32Array([3.0, -6.0, 3.0, 6.0, 0.0, 3.0, 7.0])
	var slabs := [
		{
			"y": 3.0,
			"thickness": 0.25,
			"outline":
			PackedVector2Array(
				[Vector2(-5.0, -5.0), Vector2(5.0, -5.0), Vector2(5.0, 5.0), Vector2(-5.0, 5.0)]
			),
			"openings": [],
			"id": 9,
		}
	]
	var eye := Vector3(-2.0, 1.5, 0.0)
	var behind := Vector3(6.0, 1.5, 0.0)
	var above_clear := Vector3(6.0, 4.5, 0.0)
	var under_slab := Vector3(0.0, 1.0, 0.0)
	var over_slab := Vector3(0.0, 4.5, 0.0)

	var fb_wall := VisibilityNative.fallback_test_los_3d(eye, behind, quads, [])
	assert_false(bool(fb_wall["visible"]), "GDScript 3D fallback blocks through vertical wall")
	assert_eq(int(fb_wall["hit_kind"]), VisibilityNative.HIT_WALL)
	assert_almost_eq((fb_wall["hit_point"] as Vector3).x, 3.0, 0.05)

	var fb_over := VisibilityNative.fallback_test_los_3d(
		Vector3(-2.0, 4.5, 0.0), above_clear, quads, []
	)
	assert_true(bool(fb_over["visible"]), "GDScript 3D fallback clears above wall height")

	var fb_slab := VisibilityNative.fallback_test_los_3d(
		over_slab, under_slab, PackedFloat32Array(), slabs
	)
	assert_false(
		bool(fb_slab["visible"]), "GDScript 3D fallback blocks through solid horizontal slab"
	)
	assert_eq(int(fb_slab["hit_kind"]), VisibilityNative.HIT_SLAB)

	if VisibilityNative.is_available():
		var nat_wall := VisibilityNative.test_los_3d(eye, behind, quads, [])
		assert_eq(
			bool(nat_wall["visible"]), bool(fb_wall["visible"]), "native/fallback wall parity"
		)
		assert_almost_eq(
			(nat_wall["hit_point"] as Vector3).x, (fb_wall["hit_point"] as Vector3).x, 0.05
		)
		var nat_slab := VisibilityNative.test_los_3d(
			over_slab, under_slab, PackedFloat32Array(), slabs
		)
		assert_eq(
			bool(nat_slab["visible"]), bool(fb_slab["visible"]), "native/fallback slab parity"
		)


# =============================================================================
# 3. WALL OCCLUSION + GM VS PLAYER PERSPECTIVE FILTERING
# =============================================================================


func test_occluder_walls_block_vision_and_hide_unseen_enemies_for_players() -> void:
	var vc := _make_vc()
	var hero := _make_board_token("Hero", "hero_p", Vector3(-4.0, 0.0, 0.0), true)
	var goblin_near := _make_board_token("Goblin Near", "gob_near", Vector3(0.5, 0.0, 0.0), false)
	var goblin_behind := _make_board_token(
		"Goblin Behind", "gob_far", Vector3(6.0, 0.0, 0.0), false
	)
	vc.on_map_loaded(LevelData.new(), null, null)

	# Solid wall at x = 3, z in [-6, 6], height 3.0 m.
	vc.set_custom_occluders(
		PackedVector2Array([Vector2(3.0, -6.0), Vector2(3.0, 6.0)]),
		PackedFloat32Array([3.0, -6.0, 3.0, 6.0, 0.0, 3.0, 1.0])
	)
	vc.set_enabled(true, false)

	assert_true(vc.fow.is_visible_2d(0, Vector2(0.5, 0.0)), "open cell in front of wall visible")
	assert_false(vc.fow.is_visible_2d(0, Vector2(6.0, 0.0)), "cell behind wall occluded")
	assert_true(vc.fow.is_explored_2d(0, Vector2(0.5, 0.0)), "open cell marked explored")
	assert_false(vc.fow.is_explored_2d(0, Vector2(6.0, 0.0)), "occluded cell remains unexplored")

	# GM perspective: sees every token (unseen enemy stays visible & pickable, softly dimmed).
	assert_false(vc.is_player_perspective(), "GM view active by default")
	assert_true(goblin_near.rigid_body.visible, "GM sees visible enemy")
	assert_true(goblin_behind.rigid_body.visible, "GM retains full visibility of unseen enemy")
	assert_false(goblin_behind.is_hidden_by_fow(), "GM does not hide unseen enemy")

	# Preview as Player: unseen non-allied enemy is strictly hidden (body, picking, roster).
	vc.set_preview_as_player(true)
	assert_true(vc.is_player_perspective(), "Preview as Player activates Player perspective")
	assert_true(hero.rigid_body.visible, "Allied hero stays visible")
	assert_true(goblin_near.rigid_body.visible, "Visible enemy stays shown to Player")
	assert_false(goblin_behind.rigid_body.visible, "Unseen enemy behind wall is hidden to Player")
	assert_false(goblin_behind.rigid_body.input_ray_pickable, "Hidden enemy is unpickable")
	assert_true(goblin_behind.is_hidden_by_fow(), "Unseen enemy flagged hidden by FoW")

	var player_rows := TokenRosterModel.rows([hero, goblin_near, goblin_behind], false, Callable())
	assert_eq(player_rows.size(), 2, "Player roster hides FoW-occluded enemy")
	var gm_rows := TokenRosterModel.rows([hero, goblin_near, goblin_behind], true, Callable())
	assert_eq(gm_rows.size(), 3, "GM roster keeps all tokens")

	# Moving hero around the end of the wall reveals the enemy to Players!
	hero.rigid_body.global_position = Vector3(5.0, 0.0, 8.0)
	vc.recompute_now()
	assert_true(goblin_behind.rigid_body.visible, "Enemy revealed once hero flanks wall")
	assert_false(goblin_behind.is_hidden_by_fow(), "FoW-hidden flag cleared when revealed")

	# Disabling FoW restores everything cleanly.
	hero.rigid_body.global_position = Vector3(-4.0, 0.0, 0.0)
	vc.recompute_now()
	assert_true(goblin_behind.is_hidden_by_fow(), "Hidden again behind wall")
	vc.set_enabled(false, false)
	assert_false(goblin_behind.is_hidden_by_fow(), "Disabling FoW clears FoW-hidden state")
	assert_true(goblin_behind.rigid_body.visible, "Disabling FoW restores token visibility")


# =============================================================================
# 4. PER-TOKEN VISION RADIUS & DARKVISION + SPARSE SERIALIZATION
# =============================================================================


func test_per_token_vision_radius_darkvision_and_sparse_serialization() -> void:
	var vc := _make_vc()
	var hero := _make_board_token("Elf", "elf_1", Vector3(0.0, 0.0, 0.0), true)
	var enemy := _make_board_token("Orc", "orc_1", Vector3(9.0, 0.0, 0.0), false)
	vc.on_map_loaded(LevelData.new(), null, null)
	vc.set_enabled(true, false)
	vc.set_preview_as_player(true)

	# Narrow per-token vision radius hides enemy at 9 m.
	hero.set_vision_radius(5.0)
	vc.recompute_now()
	assert_almost_eq(vc.effective_vision_radius(hero), 5.0, 0.001)
	assert_true(enemy.is_hidden_by_fow(), "Enemy outside 5 m vision radius is hidden")

	# Darkvision override of 12 m extends reach to see enemy at 9 m.
	hero.set_darkvision_radius(12.0)
	vc.recompute_now()
	assert_almost_eq(vc.effective_vision_radius(hero), 12.0, 0.001)
	assert_false(enemy.is_hidden_by_fow(), "12 m darkvision reveals enemy at 9 m")

	# Sparse serialization: default tokens omit vision keys (0 wire-byte overhead).
	var default_state := TokenState.new()
	var default_dict := default_state.to_dict()
	assert_false(default_dict.has("vision_radius_m"), "Default TokenState omits vision_radius_m")
	assert_false(
		default_dict.has("darkvision_radius_m"), "Default TokenState omits darkvision_radius_m"
	)

	var custom_state := TokenState.from_board_token(hero)
	var custom_dict := custom_state.to_dict()
	assert_eq(float(custom_dict["vision_radius_m"]), 5.0)
	assert_eq(float(custom_dict["darkvision_radius_m"]), 12.0)
	var restored := TokenState.from_dict(custom_dict)
	assert_almost_eq(restored.vision_radius_m, 5.0, 0.001)
	assert_almost_eq(restored.darkvision_radius_m, 12.0, 0.001)

	var placement := TokenPlacement.from_board_token(hero, "core", "elf")
	var restored_pl := TokenPlacement.from_dict(placement.to_dict())
	assert_almost_eq(restored_pl.vision_radius_m, 5.0, 0.001)
	assert_almost_eq(restored_pl.darkvision_radius_m, 12.0, 0.001)


# =============================================================================
# 5. MAP DOCUMENT / ROOMPLAN / BUILDINGVIEW DOOR OCCLUDER EXTRACTION
# =============================================================================


func test_map_document_walls_structures_and_building_doors_drive_fow() -> void:
	var vc := _make_vc()
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 1)
	# Tall stone wall (blocks 2D + 3D) and a structure footprint.
	doc.walls.append(
		Wall.make(
			1,
			Wall.Kind.STONE,
			PackedVector2Array([Vector2(4.0, -5.0), Vector2(4.0, 5.0)]),
			false,
			2.0
		)
	)
	doc.structures.append(
		Structure.make(
			1,
			"core:cottage",
			PackedVector2Array(
				[Vector2(-8.0, -8.0), Vector2(-4.0, -8.0), Vector2(-4.0, -4.0), Vector2(-8.0, -4.0)]
			)
		)
	)
	var hero := _make_board_token("Scout", "scout_1", Vector3(0.0, 0.0, 0.0), true)
	vc.on_map_loaded(LevelData.new(), null, doc)
	vc.set_enabled(true, false)
	assert_true(vc.fow.is_visible_2d(0, Vector2(2.0, 0.0)), "in front of stone wall visible")
	assert_false(vc.fow.is_visible_2d(0, Vector2(7.0, 0.0)), "behind tall stone wall occluded")
	assert_false(vc.fow.is_visible_2d(0, Vector2(-10.0, -10.0)), "behind structure occluded")
	assert_not_null(hero)

	# Enterable BuildingView door toggle reveals hidden enemy in storeroom.
	var map_root := Node3D.new()
	add_child_autofree(map_root)
	var plan := TavernFixture.build()
	var bv := BuildingView.new()
	map_root.add_child(bv)
	bv.setup(plan, Rect2(-16.0, -16.0, 32.0, 32.0), null, true)
	hero.rigid_body.global_position = TavernFixture.HALL_OBSERVER_POS
	var store_enemy := _make_board_token(
		"Bandit", "bandit_1", TavernFixture.TARGET_STOREROOM_FLOOR0, false
	)
	vc.on_map_loaded(LevelData.new(), map_root, null)
	vc.set_enabled(true, false)
	vc.set_preview_as_player(true)
	assert_true(store_enemy.is_hidden_by_fow(), "Enemy behind closed storeroom door is hidden")
	vc.toggle_door("door_storeroom")
	assert_false(store_enemy.is_hidden_by_fow(), "Opening storeroom door reveals enemy live")


# =============================================================================
# 6. GM REVEAL / HIDE BRUSH & COMPACT BITSET SYNC ROUNDTRIP
# =============================================================================


func test_gm_brush_reveal_hide_and_compact_bitset_sync_roundtrip() -> void:
	var host_vc := _make_vc()
	var client_vc := _make_vc()
	var hero := _make_board_token("Hero", "h_sync", Vector3(-12.0, 0.0, -12.0), true)
	hero.set_vision_radius(4.0)
	host_vc.on_map_loaded(LevelData.new(), null, null)
	client_vc.on_map_loaded(LevelData.new(), null, null)
	host_vc.set_enabled(true, false)

	var target_spot := Vector2(10.0, 10.0)
	assert_false(host_vc.fow.is_explored_2d(0, target_spot), "far corner starts unexplored")

	# Full snapshot sync to client (late joiner).
	var full_bytes := host_vc.encode_sync_full()
	assert_gt(full_bytes.size(), FowSyncCodec.HEADER_BYTES)
	assert_lt(full_bytes.size(), 2048, "full compressed FoW snapshot is compact")
	assert_true(client_vc.apply_sync_bytes(full_bytes), "client applies full FoW snapshot")
	assert_true(client_vc.enabled, "client mirrors enabled state")
	assert_eq(
		client_vc.fow.explored_cell_count(0),
		host_vc.fow.explored_cell_count(0),
		"client explored bitset matches host bit-for-bit"
	)

	# GM Reveal brush paints circle at (10, 10) + compact XOR delta sync.
	var prev_bits := host_vc.fow.get_explored_bitset(0)
	host_vc.set_brush_radius(3.0)
	assert_true(
		host_vc.apply_brush_at(Vector3(10.0, 0.0, 10.0), true, false), "Reveal brush mutates"
	)
	assert_true(host_vc.fow.is_explored_2d(0, target_spot), "Brushed spot is now explored")

	var delta_bytes := host_vc.encode_sync_delta(0, prev_bits)
	assert_gt(delta_bytes.size(), FowSyncCodec.HEADER_BYTES)
	assert_lt(delta_bytes.size(), 512, "XOR zstd brush delta is ultra-compact")
	assert_true(client_vc.apply_sync_bytes(delta_bytes), "client applies XOR delta")
	assert_true(client_vc.fow.is_explored_2d(0, target_spot), "client sees revealed brush spot")
	assert_eq(
		client_vc.fow.get_explored_bitset(0),
		host_vc.fow.get_explored_bitset(0),
		"delta-synced bitset matches host bit-for-bit"
	)

	# GM Hide brush shrouds (10, 10) back to unexplored.
	var before_hide := host_vc.fow.get_explored_bitset(0)
	assert_true(
		host_vc.apply_brush_at(Vector3(10.0, 0.0, 10.0), false, false), "Hide brush mutates"
	)
	assert_false(host_vc.fow.is_explored_2d(0, target_spot), "Hidden spot returns to unexplored")
	var hide_delta := host_vc.encode_sync_delta(0, before_hide, false)
	assert_true(client_vc.apply_sync_bytes(hide_delta), "client applies hide XOR delta")
	assert_false(client_vc.fow.is_explored_2d(0, target_spot), "client shrouds hidden spot")

	# Directional idempotence: applying a Reveal delta twice or over already-explored client cells
	# must never flip explored bits back to unexplored (unlike XOR).
	assert_true(client_vc.apply_sync_bytes(delta_bytes), "first reveal delta applies")
	assert_true(client_vc.fow.is_explored_2d(0, target_spot), "explored after reveal delta")
	assert_true(client_vc.apply_sync_bytes(delta_bytes), "re-applying reveal delta is idempotent")
	assert_true(
		client_vc.fow.is_explored_2d(0, target_spot),
		"directional OR never inverts already-explored texels"
	)

	# Reveal All & Reset Explored.
	host_vc.reveal_all(false)
	assert_eq(
		host_vc.fow.explored_cell_count(0),
		host_vc.fow.resolution * host_vc.fow.resolution,
		"Reveal All marks every bit explored"
	)
	host_vc.reset_explored(false)
	assert_false(host_vc.fow.is_explored_2d(0, target_spot), "Reset clears far spot")
	assert_true(
		host_vc.fow.is_explored_2d(0, Vector2(-12.0, -12.0)),
		"Reset immediately re-explores live observer vision"
	)

	# Untrusted / malformed sync bytes rejected cleanly.
	assert_false(client_vc.apply_sync_bytes(PackedByteArray([1, 2])), "short bytes rejected")
	assert_engine_error(1, "refused sync packet warning")


# =============================================================================
# 7. 3D LINE-OF-SIGHT & COVER SIGHTLINE PREVIEW
# =============================================================================


func test_3d_los_preview_distinguishes_clear_partial_cover_and_blocked() -> void:
	var vc := _make_vc()
	vc.on_map_loaded(LevelData.new(), null, null)
	var los := LosPreviewOverlay.new()
	add_child_autofree(los)
	los.setup(null, null, null, vc)

	# 1. Open space -> Clear (emerald).
	var open_res := los.evaluate_target_cover(Vector3(-4.0, 0.0, 0.0), Vector3(4.0, 0.0, 0.0))
	assert_eq(open_res["status"], LosPreviewOverlay.Status.CLEAR, "open sightline is Clear")
	assert_eq(String(open_res["label"]), "Clear")
	assert_eq(LosPreviewOverlay.status_color(open_res["status"]), ThemeColors.MINT)
	assert_almost_eq(float(open_res["horizontal_m"]), 8.0, 0.01)

	# 2. Low 1.0 m parapet wall -> lower body blocked, head/chest clear -> Partial Cover (amber).
	vc.set_custom_occluders(
		PackedVector2Array(), PackedFloat32Array([0.0, -5.0, 0.0, 5.0, 0.0, 1.05, 1.0])
	)
	var cover_res := los.evaluate_target_cover(Vector3(-4.0, 0.0, 0.0), Vector3(4.0, 0.0, 0.0))
	assert_eq(
		cover_res["status"],
		LosPreviewOverlay.Status.PARTIAL_COVER,
		"low parapet produces Partial Cover"
	)
	assert_eq(String(cover_res["label"]), "Partial Cover")
	assert_eq(LosPreviewOverlay.status_color(cover_res["status"]), ThemeColors.OCHRE_LIGHT)
	assert_almost_eq((cover_res["hit_point"] as Vector3).x, 0.0, 0.05)

	# 3. Full 3.0 m wall -> all rays blocked -> Blocked (crimson) with exact obstruction point.
	vc.set_custom_occluders(
		PackedVector2Array([Vector2(1.0, -5.0), Vector2(1.0, 5.0)]),
		PackedFloat32Array([1.0, -5.0, 1.0, 5.0, 0.0, 3.0, 2.0])
	)
	var blocked_res := los.evaluate_target_cover(Vector3(-4.0, 0.0, 0.0), Vector3(5.0, 0.0, 0.0))
	assert_eq(blocked_res["status"], LosPreviewOverlay.Status.BLOCKED, "tall wall is Blocked")
	assert_eq(String(blocked_res["label"]), "Blocked")
	assert_eq(LosPreviewOverlay.status_color(blocked_res["status"]), ThemeColors.REFUSAL_RED)
	assert_eq(int(blocked_res["hit_kind"]), VisibilityNative.HIT_WALL)
	assert_almost_eq((blocked_res["hit_point"] as Vector3).x, 1.0, 0.05)

	# 4. Terrain ridge hill blocks 3D sightline across valleys.
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass", "v", 3)
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	for iz in sz:
		for ix in sx:
			var world_p := doc.sample_to_world(Vector2(ix, iz))
			if absf(world_p.x) < 2.0:
				doc.heights[iz * sx + ix] = 5.0
	vc.set_custom_occluders(PackedVector2Array(), PackedFloat32Array())
	vc.on_map_loaded(LevelData.new(), null, doc)
	var hill_res := los.evaluate_los(Vector3(-6.0, 1.5, 0.0), Vector3(6.0, 1.5, 0.0))
	assert_eq(hill_res["status"], LosPreviewOverlay.Status.BLOCKED, "5 m ridge blocks 3D LOS")
	assert_eq(int(hill_res["hit_kind"]), VisibilityController.HIT_TERRAIN)
	assert_lt(absf((hill_res["hit_point"] as Vector3).x), 2.5, "hit point sits on terrain ridge")


# =============================================================================
# 8. FOW PANE UI WIDTH (<= 480 PX), SHADOW GUTTER & CONTROLS WIRING
# =============================================================================


func test_fow_pane_ui_width_shadow_gutter_and_card_exclusivity() -> void:
	var old_scene := get_tree().current_scene
	var scene := Node.new()
	scene.name = "G1UiTestScene"
	get_tree().root.add_child(scene)
	get_tree().current_scene = scene
	var host := SubViewport.new()
	host.size = Vector2i(1280, 720)
	host.render_target_update_mode = SubViewport.UPDATE_DISABLED
	scene.add_child(host)

	var play := PLAY_SCENE.instantiate()
	host.add_child(play)
	var menu: Node = play.get_node("GameplayMenu")
	var hud := menu.get("hud") as PlayHud
	hud.show()
	hud.set_gm(true)

	# Open Fog card via controller handler.
	menu.call(&"_on_fow_pressed")
	await wait_process_frames(3)
	for tw in get_tree().get_processed_tweens():
		tw.custom_step(SETTLE_S)
	await wait_process_frames(2)

	assert_true(hud.fow_card.visible, "Fog card opens")
	assert_lte(hud.fow_card.size.x, 480.0, "Fog card width stays strictly <= 480.0 px")
	assert_eq(hud.fow_pebble.kind, Pebble.Kind.PICKED, "Fog pebble reads picked while card open")

	var pane := hud.fow_body.get_child(0) as FowPane
	assert_not_null(pane, "FowPane instantiated lazily inside fow_body")
	assert_false(pane.enable_check.button_pressed, "Enable FoW toggle defaults OFF")

	var pads := hud.fow_card.get_theme_stylebox(&"panel")
	var right_edge := hud.fow_card.get_global_rect().end.x - pads.get_margin(SIDE_RIGHT) + 0.5
	for node in pane.find_children("*", "Control", true, false):
		var c := node as Control
		if c.is_visible_in_tree():
			assert_lte(
				c.get_global_rect().end.x,
				right_edge,
				"FowPane control %s fits within card edge" % c.name
			)

	var gutter_violations := ShadowGutter.violations(hud.fow_card)
	assert_eq(
		gutter_violations.size(),
		0,
		"FowCard has 0 ShadowGutter violations: %s" % "\n".join(gutter_violations)
	)

	# Card exclusivity: opening Events closes Fog card.
	menu.call(&"_on_events_pressed")
	await wait_process_frames(2)
	assert_false(hud.fow_card.visible, "Opening Events closes Fog card")
	assert_true(hud.events_card.visible, "Events card opens cleanly")

	# Opening Fog closes Events card.
	menu.call(&"_on_fow_pressed")
	await wait_process_frames(2)
	assert_true(hud.fow_card.visible, "Fog card reopens")
	assert_false(hud.events_card.visible, "Opening Fog closes Events card")

	get_tree().current_scene = old_scene
	scene.queue_free()
	await wait_process_frames(2)


# =============================================================================
# 9. CLEAN TEARDOWN ON MAP UNLOAD (ZERO LEAKS / ORPHANS)
# =============================================================================


func test_clean_teardown_on_map_unload_restores_state_and_frees_cleanly() -> void:
	var vc := _make_vc()
	var los := LosPreviewOverlay.new()
	add_child_autofree(los)
	los.setup(null, null, null, vc)
	var hero := _make_board_token("Hero", "tear_h", Vector3(-3.0, 0.0, 0.0), true)
	var enemy := _make_board_token("Orc", "tear_e", Vector3(6.0, 0.0, 0.0), false)
	vc.on_map_loaded(LevelData.new(), null, null)
	vc.set_custom_occluders(
		PackedVector2Array([Vector2(2.0, -5.0), Vector2(2.0, 5.0)]),
		PackedFloat32Array([2.0, -5.0, 2.0, 5.0, 0.0, 3.0, 1.0])
	)
	vc.set_enabled(true, false)
	vc.set_preview_as_player(true)
	vc.set_brush_mode(VisibilityController.BrushMode.REVEAL)
	los.activate(hero)

	assert_true(enemy.is_hidden_by_fow(), "Setup: enemy hidden before unload")
	los.deactivate()
	vc.on_map_clearing()

	assert_false(vc.enabled, "FoW disabled on map clear")
	assert_false(vc.preview_as_player, "Preview reset on map clear")
	assert_false(vc.is_brush_active(), "Brush disarmed on map clear")
	assert_false(vc.is_processing(), "Controller stops processing on map clear")
	assert_false(los.is_active(), "LOS preview deactivated")
	assert_false(enemy.is_hidden_by_fow(), "Enemy FoW visibility restored on map clear")
	assert_true(enemy.rigid_body.visible, "Enemy RigidBody restored on map clear")
	assert_eq(
		vc._own_fow.explored_cell_count(0), 0, "Map unload resets _own_fow explored cells to 0"
	)


# =============================================================================
# 10. REWORK REGRESSION TESTS (P2P SECURITY, LATE JOINER, LOS LEAKS, PICKABILITY, PARTY, GHOSTS)
# =============================================================================


static func _craft_raw_fow_packet(kind: int, payload: Dictionary) -> PackedByteArray:
	var raw := var_to_bytes(payload)
	var out := PackedByteArray()
	out.resize(FowSyncCodec.HEADER_BYTES)
	out.encode_u8(0, FowSyncCodec.FORMAT)
	out.encode_u8(1, kind)
	out.encode_u32(2, raw.size())
	out.append_array(raw.compress(FowSyncCodec.COMPRESSION))
	return out


func test_hostile_fow_sync_packets_rejected_and_building_view_preserved() -> void:
	# 1. Hostile non-numeric / NaN / Inf radius and non-bool enabled in FULL and SETTINGS.
	for bad_rad: Variant in [null, [], {}, "18", NAN, INF, -INF]:
		var s_pkt := _craft_raw_fow_packet(
			FowSyncCodec.Kind.SETTINGS, {"enabled": true, "default_radius_m": bad_rad}
		)
		assert_ne(
			FowSyncCodec.decode(s_pkt)["problem"],
			"",
			"SETTINGS rejects hostile radius %s" % str(bad_rad)
		)
		var f_bits := PackedByteArray()
		f_bits.resize((32 * 32 + 7) >> 3)
		var f_pkt := _craft_raw_fow_packet(
			FowSyncCodec.Kind.FULL,
			{
				"enabled": true,
				"default_radius_m": bad_rad,
				"resolution": 32,
				"bounds": [-16.0, -16.0, 32.0, 32.0],
				"floors": [f_bits],
			}
		)
		assert_ne(
			FowSyncCodec.decode(f_pkt)["problem"],
			"",
			"FULL rejects hostile radius %s" % str(bad_rad)
		)

	for bad_enabled: Variant in [null, 1, "true", []]:
		var s_pkt := _craft_raw_fow_packet(
			FowSyncCodec.Kind.SETTINGS, {"enabled": bad_enabled, "default_radius_m": 18.0}
		)
		assert_ne(
			FowSyncCodec.decode(s_pkt)["problem"],
			"",
			"SETTINGS rejects non-bool enabled %s" % str(bad_enabled)
		)

	# 2. Extreme bounds coordinates / extents rejected.
	var small_bits := PackedByteArray()
	small_bits.resize((32 * 32 + 7) >> 3)
	for bad_bounds: Array in [
		[1e30, 0.0, 32.0, 32.0],
		[-5000.0, 0.0, 32.0, 32.0],
		[0.0, 0.0, 5000.0, 32.0],
		[0.0, 0.0, NAN, 32.0],
	]:
		var b_pkt := _craft_raw_fow_packet(
			FowSyncCodec.Kind.FULL,
			{
				"enabled": true,
				"default_radius_m": 18.0,
				"resolution": 32,
				"bounds": bad_bounds,
				"floors": [small_bits],
			}
		)
		assert_ne(
			FowSyncCodec.decode(b_pkt)["problem"],
			"",
			"FULL rejects out-of-range bounds %s" % str(bad_bounds)
		)

	# 3. 15 x 1024x1024 zstd bomb rejected before decompression/VRAM allocation.
	var bomb_floors: Array[PackedByteArray] = []
	for _i in 15:
		var z := PackedByteArray()
		z.resize((1024 * 1024) >> 3)
		z.fill(0)
		bomb_floors.append(z)
	var bomb_pkt := _craft_raw_fow_packet(
		FowSyncCodec.Kind.FULL,
		{
			"enabled": true,
			"default_radius_m": 18.0,
			"resolution": 1024,
			"bounds": [-16.0, -16.0, 32.0, 32.0],
			"floors": bomb_floors,
		}
	)
	assert_ne(FowSyncCodec.decode(bomb_pkt)["problem"], "", "15x1024 zstd bomb rejected cleanly")

	# 4. Oversized compressed wire packet rejected early.
	var huge_wire := PackedByteArray()
	huge_wire.resize(FowSyncCodec.MAX_COMPRESSED_BYTES + 16)
	huge_wire.fill(1)
	assert_ne(FowSyncCodec.decode(huge_wire)["problem"], "", "Oversized wire packet rejected")

	# 5. Mismatched FULL packet must NEVER call setup_dynamic() or overwrite BuildingView FowField.
	var map_root := Node3D.new()
	add_child_autofree(map_root)
	var plan := TavernFixture.build()
	var bv := BuildingView.new()
	map_root.add_child(bv)
	bv.setup(plan, Rect2(-16.0, -16.0, 32.0, 32.0), null, true)
	var vc := _make_vc()
	vc.on_map_loaded(LevelData.new(), map_root, null)
	assert_eq(vc.fow, bv.fow, "Setup: vc shares BuildingView FowField")
	var orig_res := bv.fow.resolution
	var orig_floors := bv.fow.floor_count
	var mismatch_pkt := _craft_raw_fow_packet(
		FowSyncCodec.Kind.FULL,
		{
			"enabled": true,
			"default_radius_m": 18.0,
			"resolution": 64,
			"bounds": [-16.0, -16.0, 32.0, 32.0],
			"floors": [PackedByteArray()],
		}
	)
	var valid_mismatch_bits := PackedByteArray()
	valid_mismatch_bits.resize((64 * 64 + 7) >> 3)
	mismatch_pkt = _craft_raw_fow_packet(
		FowSyncCodec.Kind.FULL,
		{
			"enabled": true,
			"default_radius_m": 18.0,
			"resolution": 64,
			"bounds": [-16.0, -16.0, 32.0, 32.0],
			"floors": [valid_mismatch_bits],
		}
	)
	assert_false(vc.apply_sync_bytes(mismatch_pkt), "Mismatched FULL packet rejected cleanly")
	assert_engine_error(1, "refused mismatched FULL sync warning")
	assert_eq(bv.fow.resolution, orig_res, "BuildingView FowField resolution untouched")
	assert_eq(bv.fow.floor_count, orig_floors, "BuildingView FowField floor count untouched")
	assert_not_null(bv.fow._plan, "BuildingView FowField BuildingPlan preserved")


func test_late_joiner_connected_and_disconnect_lifecycle() -> void:
	var vc := VisibilityController.new()
	add_child(vc)
	vc.setup(null)
	assert_true(
		NetworkManager.late_joiner_connected.is_connected(vc._on_late_joiner_connected),
		"VisibilityController listens to late_joiner_connected (post table_loaded)"
	)
	assert_false(
		NetworkManager.player_joined.is_connected(Callable(vc, &"_on_player_joined")),
		"VisibilityController no longer sends premature FoW sync on player_joined"
	)
	vc.queue_free()
	await wait_process_frames(2)
	assert_false(
		NetworkManager.late_joiner_connected.is_connected(
			Callable(vc, &"_on_late_joiner_connected")
		),
		"late_joiner_connected disconnected cleanly on _exit_tree"
	)


func test_los_preview_skips_fow_hidden_and_gm_hidden_tokens() -> void:
	var vc := _make_vc()
	var hero := _make_board_token("Hero", "los_h", Vector3(-4.0, 0.0, 0.0), true)
	var fow_hidden := _make_board_token("Ambush", "los_fow", Vector3(6.0, 0.0, 0.0), false)
	var gm_hidden := _make_board_token("Ghost", "los_gm", Vector3(0.0, 0.0, 0.0), false, false)
	vc.on_map_loaded(LevelData.new(), null, null)
	vc.set_custom_occluders(
		PackedVector2Array([Vector2(3.0, -6.0), Vector2(3.0, 6.0)]),
		PackedFloat32Array([3.0, -6.0, 3.0, 6.0, 0.0, 3.0, 1.0])
	)
	vc.set_enabled(true, false)
	vc.set_preview_as_player(true)

	var los := LosPreviewOverlay.new()
	add_child_autofree(los)
	los.setup(null, null, null, vc)

	assert_true(los.is_token_pickable_for_los(hero), "Visible allied hero is LOS-pickable")
	assert_false(
		los.is_token_pickable_for_los(fow_hidden),
		"FoW-hidden enemy is NEVER LOS-pickable in Player view"
	)
	assert_false(
		los.is_token_pickable_for_los(gm_hidden),
		"GM-hidden token is NEVER LOS-pickable in Player view"
	)

	# Even if a hidden token were highlighted, _pick_default_observer must skip it.
	fow_hidden.is_highlighted = true
	gm_hidden.is_highlighted = true
	los.activate()
	assert_eq(los._observer_token, hero, "_pick_default_observer picks visible hero, never hidden")
	los.deactivate()

	# In GM view (not Preview as Player), GM can inspect LOS from GM-hidden tokens.
	vc.set_preview_as_player(false)
	assert_true(
		los.is_token_pickable_for_los(gm_hidden), "GM can still inspect GM-hidden token in GM view"
	)


func test_token_pickability_and_ghost_suppression_across_fow_and_gm_hidden() -> void:
	var gm_hidden := _make_board_token("Trap", "pick_gm", Vector3(2.0, 0.0, 0.0), false, false)
	gm_hidden.set_interactive(true)
	assert_true(gm_hidden.rigid_body.input_ray_pickable, "GM can pick GM-hidden token initially")

	# FoW hides token -> rigid_body hidden & unpickable, even if set_interactive(true) fires.
	gm_hidden.set_fow_visibility(false, false)
	assert_false(gm_hidden.rigid_body.visible, "FoW-hidden token body hidden")
	assert_false(gm_hidden.rigid_body.input_ray_pickable, "FoW-hidden token unpickable")
	gm_hidden.set_interactive(true)
	assert_false(
		gm_hidden.rigid_body.input_ray_pickable,
		"set_interactive(true) never leaks pickability while _fow_hidden"
	)
	assert_true(TokenGhost.suppressed(gm_hidden), "TokenGhost suppresses FoW-hidden tokens")

	# Restoring FoW visibility in GM view must restore GM pickability on GM-hidden token!
	gm_hidden.set_fow_visibility(true, false)
	assert_true(gm_hidden.rigid_body.visible, "GM-hidden token visible again for GM")
	assert_true(
		gm_hidden.rigid_body.input_ray_pickable,
		"GM pickability restored on GM-hidden token after leaving FoW hide"
	)

	# Player client view on GM-hidden token: set_interactive(true) must stay unpickable.
	NetworkManager._connection_state = NetworkManager.ConnectionState.JOINED
	NetworkManager.set_player_role(NetworkManager.PlayerRole.PLAYER)
	gm_hidden.set_visible_to_players(false)
	gm_hidden.set_interactive(true)
	assert_false(
		gm_hidden.rigid_body.input_ray_pickable,
		"Player client never gets pickability on GM-hidden token"
	)


func test_brush_stroke_pins_floor_and_flushes_on_cancel_and_client_shares_party_vision() -> void:
	var map_root := Node3D.new()
	add_child_autofree(map_root)
	var plan := TavernFixture.build()
	var bv := BuildingView.new()
	map_root.add_child(bv)
	bv.setup(plan, Rect2(-16.0, -16.0, 32.0, 32.0), null, true)
	var vc := _make_vc()
	vc.on_map_loaded(LevelData.new(), map_root, null)
	vc.set_enabled(true, false)

	# Start a brush stroke on Floor 0, drag across upper floor Y, then cancel mid-drag.
	vc.set_brush_mode(VisibilityController.BrushMode.REVEAL)
	vc._start_brush_stroke(Vector3(-8.0, 0.0, -8.0))
	assert_eq(vc._brush_stroke_floor, 0, "Brush stroke pins Floor 0 at drag start")
	assert_true(vc.is_brush_dragging(), "Brush stroke dragging active")
	vc.apply_brush_at(Vector3(-6.0, 4.0, -6.0), true, false, vc._brush_stroke_floor)
	assert_true(vc.fow.is_explored_2d(0, Vector2(-6.0, -6.0)), "Pinned Floor 0 painted")
	assert_false(vc.fow.is_explored_2d(1, Vector2(-6.0, -6.0)), "Floor 1 untouched by Floor 0 drag")
	vc.deactivate_brush()
	assert_false(vc.is_brush_dragging(), "Cancel/deactivate flushes and clears brush drag cleanly")
	assert_eq(vc._brush_stroke_floor, -1, "Stroke floor reset after flush")

	# Party allied vision consistency: on a client (JOINED), another peer's CONTROLled party token
	# also contributes to shared party vision so client matches host explored fog.
	var ally_other := _make_board_token("AllyPeer7", "ally_p7", Vector3(-1.0, 0.0, 0.5), false)
	GameState.grant_token_permission("ally_p7", 7, TokenPermissions.Permission.CONTROL)
	NetworkManager._connection_state = NetworkManager.ConnectionState.JOINED
	NetworkManager.set_player_role(NetworkManager.PlayerRole.PLAYER)
	var selected := vc._select_allied_tokens([ally_other])
	assert_eq(selected.size(), 1, "Client shares allied vision of peer-controlled party tokens")
	assert_eq(selected[0], ally_other)
