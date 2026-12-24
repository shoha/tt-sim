extends GutTest

## W1 — Director's Cut Camera Bookmarks, Synced Eye-View Reveals & Encounter Scene Beats suite:
##   1. CameraBookmarks CRUD, <= 32 cap, all 3 Play lenses (OrbitView, PerspectiveOrbitView,
##      EyeView + EyeGlide) capture & smooth/instant restore, and "Return to Tabletop".
##   2. GM "Show Table" P2P pull codec & RPC hardening: strict GM-only sender_id == 1 authority,
##      finite float / 4096 m bounds / pitch / zoom / duration / raw string caps, rejecting all
##      spoofed Player pulls and malformed packets cleanly.
##   3. Player comfort: Escape & manual input glide interruption (consuming Esc so Pause does not
##      also open) and persisted "Allow GM Camera Pull" opt-out preference.
##   4. Encounter Scene Beats: 4 built-in presets (Golden Noon, Blood Moon Ambush, Stormy
##      Midnight, Misty Dawn), <= 24 cap, Capture Current Table as Beat, and one-click Play Beat
##      atomically applying visuals + weather + V3 AudioManager/AmbienceDirector music/thunder +
##      revealing hidden ambush tokens (updating FoW & G2 Initiative cleanly) + camera glide.
##   5. LevelData sparse persistence roundtrip, wire stripping of GM bookmarks/beats in
##      NetworkManager.with_map_hashes(), DirectorPane width/role gating, and 1-9 hotkey guards
##      against root-Window LineEdit/TextEdit focus and AnimatedCanvasLayerPanel.any_open().

const GAME_MAP_SCENE := preload("res://scenes/states/playing/game_map.tscn")
const PLAY_SCENE := preload("res://scenes/states/playing/gameplay_menu.tscn")
const HELP_SCENE := preload("res://scenes/ui/help_overlay.tscn")
const NETWORK_MANAGER_SCRIPT := preload("res://autoloads/network_manager.gd")
const CANVAS := Vector2i(1371, 771)

var _saved_conn_state: NetworkManager.ConnectionState
var _saved_role: NetworkManager.PlayerRole
var _saved_players: Dictionary = {}
var _created_token_ids: Array[String] = []
var _old_scene: Node = null


func before_all() -> void:
	# Headless dummy renderer emits a one-time FSR1 warning on the first GameMap._ready(); trigger
	# it outside individual test error counters so every test asserts strictly 0 unexpected errors.
	var probe := GAME_MAP_SCENE.instantiate()
	add_child(probe)
	probe.free()


func before_each() -> void:
	_saved_conn_state = NetworkManager._connection_state
	_saved_role = NetworkManager.get_local_role()
	_saved_players = (NetworkManager.get("_players") as Dictionary).duplicate(true)
	_created_token_ids.clear()
	_old_scene = get_tree().current_scene
	NetworkManager._connection_state = NetworkManager.ConnectionState.OFFLINE
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)


func after_each() -> void:
	FoliageDensityController.fraction = 1.0
	if AudioManager != null:
		AudioManager.stop_music(0.0)
		AudioManager.clear_procedural_cooldowns()
	NetworkManager._connection_state = _saved_conn_state
	NetworkManager.set_player_role(_saved_role)
	var players_ref: Dictionary = NetworkManager.get("_players")
	players_ref.clear()
	for k in _saved_players:
		players_ref[k] = _saved_players[k]
	for tid in _created_token_ids:
		GameState.remove_token_state(tid)
	GameState.clear_all_drag_locks()
	UIManager.clear_hints()
	UIManager.set_street_hints(false)
	if is_instance_valid(_old_scene):
		get_tree().current_scene = _old_scene
	await wait_process_frames(1)
	FoliageDensityController.fraction = 1.0


func _make_game_map_rig() -> Dictionary:
	var root := Node.new()
	root.name = "W1MapRig"
	add_child_autofree(root)
	var map := GAME_MAP_SCENE.instantiate() as GameMap
	root.add_child(map)
	var lpc := LevelPlayController.new()
	lpc.name = "LevelPlayController"
	root.add_child(lpc)
	lpc.setup(map)
	map.setup(lpc)
	var ld := LevelData.new()
	ld.level_name = "W1 Test Map"
	lpc.active_level_data = ld
	map.set_map_bounds(AABB(Vector3(-40.0, 0.0, -40.0), Vector3(80.0, 12.0, 80.0)))
	map.set_zoom_limits(2.0, 40.0)
	map.director_controller.on_map_loaded(ld)
	return {"root": root, "map": map, "lpc": lpc, "level": ld, "director": map.director_controller}


func _make_live_token(
	nid: String, tname: String, pos: Vector3, visible_to_players: bool, parent: Node
) -> BoardToken:
	var token := BoardToken.new()
	token._factory_created = true
	token.network_id = nid
	token.token_name = tname
	token.max_health = 30
	token.current_health = 30
	token.is_alive = true
	token.is_visible_to_players = visible_to_players

	var draggable := DraggableToken.new()
	draggable.name = "Draggable3D"
	var body := RigidBody3D.new()
	body.name = "RigidBody3D"
	body.gravity_scale = 0.0
	var shape_node := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.8, 1.4, 0.8)
	shape_node.shape = box
	shape_node.position = Vector3(0.0, 0.7, 0.0)
	body.add_child(shape_node)
	draggable.add_child(body)
	draggable.rigid_body = body
	draggable.collision_shape = shape_node
	token.add_child(draggable)
	token.rigid_body = body
	token._dragging_object = draggable

	parent.add_child(token)
	body.global_position = pos
	token.global_position = pos
	body.position = Vector3.ZERO
	token.set_interactive(true)

	var st := TokenState.from_board_token(token)
	GameState.register_token(st)
	_created_token_ids.append(nid)
	return token


func _raw_packet_for(
	payload: Variant, kind: int = CameraBookmarks.PACKET_KIND_PULL
) -> PackedByteArray:
	var raw := var_to_bytes(payload)
	var compressed := raw.compress(CameraBookmarks.COMPRESSION)
	var out := PackedByteArray()
	out.resize(CameraBookmarks.HEADER_BYTES)
	out[0] = CameraBookmarks.FORMAT
	out[1] = kind
	out.encode_u32(2, raw.size())
	out.append_array(compressed)
	return out


# =============================================================================
# 1. CAMERA BOOKMARKS CRUD, CAP & ALL 3 CAMERA MODES
# =============================================================================


func test_camera_bookmarks_crud_and_32_cap() -> void:
	var store := CameraBookmarks.new()
	var added := (
		store
		. add_bookmark(
			{
				"label": "Tavern Entrance",
				"mode": CameraBookmarks.MODE_ORTHO,
				"target": Vector3(4.0, 0.0, -6.0),
				"yaw": 135.0,
				"pitch": 35.0,
				"ortho_size": 12.0,
			}
		)
	)
	assert_false(added.is_empty(), "adds valid bookmark")
	var bid := String(added["id"])
	assert_eq(store.count(), 1)
	assert_true(store.rename_bookmark(bid, "Cliff Overlook"), "renames bookmark")
	assert_eq(String(store.get_bookmark(bid)["label"]), "Cliff Overlook")
	var updated := store.update_bookmark(
		bid, {"mode": CameraBookmarks.MODE_EYE, "pitch": -12.0, "fov": 52.0}
	)
	assert_eq(String(updated["mode"]), CameraBookmarks.MODE_EYE)
	assert_almost_eq(float(updated["pitch"]), -12.0, 0.01)
	assert_almost_eq(float(updated["fov"]), 52.0, 0.01)
	assert_true(store.remove_bookmark(bid), "deletes bookmark")
	assert_eq(store.count(), 0)

	for i in CameraBookmarks.MAX_BOOKMARKS:
		var res := store.add_bookmark({"label": "Shot %d" % i, "mode": CameraBookmarks.MODE_ORTHO})
		assert_false(res.is_empty(), "slot %d fits under 32 cap" % i)
	assert_true(store.is_full())
	assert_true(
		store.add_bookmark({"label": "Overflow"}).is_empty(), "33rd bookmark strictly refused"
	)
	assert_eq(store.count(), CameraBookmarks.MAX_BOOKMARKS)


func test_capture_and_restore_across_all_three_camera_modes_and_eye_glide() -> void:
	var rig := _make_game_map_rig()
	var map: GameMap = rig["map"]
	var director: DirectorController = rig["director"]
	var cam := map.get_camera_controller()
	await wait_process_frames(2)

	# 1. Ortho (OrbitView) capture
	cam.set_view_mode(cam.orbit_view())
	cam.set_yaw_now(135.0)
	cam.set_pitch_now(42.0)
	cam.frame_ground(Vector2(6.0, -5.0), 16.0)
	cam.finish_zoom()
	var bm_ortho := director.capture_bookmark("Ortho Overlook", 0.5)
	assert_eq(String(bm_ortho["mode"]), CameraBookmarks.MODE_ORTHO)
	assert_almost_eq(float(bm_ortho["yaw"]), 135.0, 0.1)
	assert_almost_eq(float(bm_ortho["pitch"]), 42.0, 0.1)
	assert_almost_eq(float(bm_ortho["ortho_size"]), 16.0, 0.1)

	# 2. Elevated Perspective (PerspectiveOrbitView) capture
	cam.set_view_mode(cam.perspective_orbit_view())
	cam.set_yaw_now(225.0)
	cam.set_pitch_now(32.0)
	cam.frame_ground(Vector2(-7.0, 4.0), 11.0)
	cam.finish_zoom()
	var bm_persp := director.capture_bookmark("Perspective Cliff", 0.5)
	assert_eq(String(bm_persp["mode"]), CameraBookmarks.MODE_PERSPECTIVE)
	assert_almost_eq(float(bm_persp["yaw"]), 225.0, 0.1)
	assert_almost_eq(float(bm_persp["pitch"]), 32.0, 0.1)
	assert_almost_eq(float(bm_persp["ortho_size"]), 11.0, 0.1)

	# 3. Street EyeView capture
	cam.set_view_mode(cam.eye)
	cam.eye.set_pose_immediate(Vector2(3.5, 4.5), 310.0, -10.0, 54.0)
	var bm_eye := director.capture_bookmark("Street Boss Reveal", 0.8)
	assert_eq(String(bm_eye["mode"]), CameraBookmarks.MODE_EYE)
	assert_almost_eq((bm_eye["eye_pos"] as Vector3).x, 3.5, 0.1)
	assert_almost_eq((bm_eye["eye_pos"] as Vector3).z, 4.5, 0.1)
	assert_almost_eq(float(bm_eye["yaw"]), 310.0, 0.1)
	assert_almost_eq(float(bm_eye["pitch"]), -10.0, 0.1)
	assert_almost_eq(float(bm_eye["fov"]), 54.0, 0.1)

	# Restore Ortho smoothly and step transition deterministically to completion
	assert_true(director.jump_to_bookmark(String(bm_ortho["id"]), true))
	assert_eq(cam.view_mode(), cam.orbit_view())
	assert_true(director.is_transitioning())
	director.advance_transition(0.25)
	assert_true(director.is_transitioning())
	director.advance_transition(0.30)
	assert_false(director.is_transitioning())
	assert_almost_eq(CameraRig.wrap_deg(cam.current_yaw()), 135.0, 0.25)
	assert_almost_eq(cam.current_pitch(), 42.0, 0.25)
	assert_almost_eq(cam.orbit_view().target_zoom, 16.0, 0.25)

	# Restore Perspective Tabletop smoothly
	assert_true(director.jump_to_bookmark(String(bm_persp["id"]), true))
	assert_eq(cam.view_mode(), cam.perspective_orbit_view())
	director.advance_transition(0.6)
	assert_false(director.is_transitioning())
	assert_almost_eq(CameraRig.wrap_deg(cam.current_yaw()), 225.0, 0.25)
	assert_almost_eq(cam.current_pitch(), 32.0, 0.25)

	# Descent from Tabletop into EyeView triggers EyeGlide cleanly
	assert_true(director.jump_to_bookmark(String(bm_eye["id"]), true))
	assert_eq(cam.view_mode(), cam.eye)
	if EyeGlide.allowed():
		assert_true(cam.eye.is_view_gliding(), "Tabletop -> EyeView uses EyeGlide")
		assert_true(director.is_transitioning())
		for _step in 25:
			cam.eye.process(0.05)
			director.advance_transition(0.05)
		assert_false(cam.eye.is_view_gliding())
		assert_false(director.is_transitioning())
	assert_almost_eq(cam.eye.foot().x, 3.5, 0.15)
	assert_almost_eq(cam.eye.foot().y, 4.5, 0.15)
	assert_almost_eq(CameraRig.wrap_deg(cam.current_yaw()), 310.0, 0.25)
	assert_almost_eq(cam.current_pitch(), -10.0, 0.25)

	# "Return to Tabletop" leaves EyeView back to tabletop cleanly
	assert_true(director.return_to_tabletop(false))
	assert_true(cam.is_tabletop_mode(), "Return to Tabletop exits EyeView")


# =============================================================================
# 2. P2P SECURITY, CODEC VALIDATION & GM-ONLY AUTHORITY
# =============================================================================


func test_camera_pull_codec_and_gm_authority_reject_hostile_and_spoofed_packets() -> void:
	var rig := _make_game_map_rig()
	var director: DirectorController = rig["director"]

	var valid_pose := {
		"id": "bm_reveal",
		"label": "Dragon Lair",
		"mode": CameraBookmarks.MODE_EYE,
		"target": Vector3(5.0, 0.0, 6.0),
		"eye_pos": Vector3(5.0, 1.6, 6.0),
		"yaw": 180.0,
		"pitch": -8.0,
		"ortho_size": 14.0,
		"distance": 12.0,
		"fov": 58.0,
		"transition_sec": 1.0,
	}
	var valid_bytes := CameraBookmarks.encode_pull_packet(valid_pose)
	assert_false(valid_bytes.is_empty())
	var decoded := CameraBookmarks.decode_pull_packet(valid_bytes)
	assert_true(bool(decoded["ok"]))
	assert_eq(String(decoded["pose"]["label"]), "Dragon Lair")

	# Truncated, oversized, bad format, bad kind, zstd bomb header
	assert_false(bool(CameraBookmarks.decode_pull_packet(PackedByteArray([1, 1])).get("ok")))
	var bad_ver := valid_bytes.duplicate()
	bad_ver[0] = 99
	assert_false(bool(CameraBookmarks.decode_pull_packet(bad_ver).get("ok")))
	var bad_kind := valid_bytes.duplicate()
	bad_kind[1] = 77
	assert_false(bool(CameraBookmarks.decode_pull_packet(bad_kind).get("ok")))
	var bomb := valid_bytes.duplicate()
	bomb.encode_u32(2, CameraBookmarks.MAX_RAW_BYTES + 1)
	assert_false(bool(CameraBookmarks.decode_pull_packet(bomb).get("ok")))

	# Non-finite floats, out-of-bounds coords, invalid mode, oversized raw strings, bad types
	var hostile_payloads: Array[Dictionary] = [
		{"id": "ok", "label": "NaN", "mode": "ortho", "target": {"x": NAN, "y": 0.0, "z": 0.0}},
		{"id": "ok", "label": "Inf", "mode": "ortho", "target": {"x": INF, "y": 0.0, "z": 0.0}},
		{
			"id": "ok",
			"label": "Far",
			"mode": "ortho",
			"target": {"x": 4097.0, "y": 0.0, "z": 0.0},
		},
		{
			"id": "ok",
			"label": "FarEye",
			"mode": "eye",
			"target": {"x": 0.0, "y": 0.0, "z": 0.0},
			"eye_pos": {"x": -5000.0, "y": 1.6, "z": 0.0},
		},
		{
			"id": "ok",
			"label": "BadMode",
			"mode": "noclip",
			"target": {"x": 0.0, "y": 0.0, "z": 0.0}
		},
		{
			"id": "ok",
			"label": "BadPitch",
			"mode": "ortho",
			"target": {"x": 0.0, "y": 0.0, "z": 0.0},
			"pitch": -20.0,
		},
		{
			"id": "ok",
			"label": "BadDur",
			"mode": "ortho",
			"target": {"x": 0.0, "y": 0.0, "z": 0.0},
			"transition_sec": 30.0,
		},
		{
			"id": " " + "padded",
			"label": "Pad",
			"mode": "ortho",
			"target": {"x": 0.0, "y": 0.0, "z": 0.0},
		},
		{
			"id": "x".repeat(CameraBookmarks.MAX_ID_LEN + 5),
			"label": "LongId",
			"mode": "ortho",
			"target": {"x": 0.0, "y": 0.0, "z": 0.0},
		},
		{
			"id": "ok",
			"label": "L".repeat(CameraBookmarks.MAX_LABEL_LEN + 5),
			"mode": "ortho",
			"target": {"x": 0.0, "y": 0.0, "z": 0.0},
		},
		{
			"id": "ok",
			"label": "BadType",
			"mode": "ortho",
			"target": {"x": "0", "y": 0.0, "z": 0.0},
		},
	]
	for bad in hostile_payloads:
		var pkt := _raw_packet_for(bad, CameraBookmarks.PACKET_KIND_PULL)
		var res := CameraBookmarks.decode_pull_packet(pkt)
		assert_false(bool(res["ok"]), "hostile pull rejected: %s" % String(bad.get("label", "")))

	# Simulate connected Player client: only sender_id == 1 accepted; non-GM spoofs rejected!
	NetworkManager._connection_state = NetworkManager.ConnectionState.JOINED
	NetworkManager.set_player_role(NetworkManager.PlayerRole.PLAYER)
	assert_false(director.handle_camera_pull_rpc(2, valid_bytes), "non-GM peer 2 rejected")
	assert_engine_error("refused camera pull from non-GM peer 2")
	assert_false(director.handle_camera_pull_rpc(0, valid_bytes), "peer 0 rejected")
	assert_engine_error("refused camera pull from non-GM peer 0")
	assert_false(director.handle_camera_pull_rpc(-1, valid_bytes), "negative peer rejected")
	assert_engine_error("refused camera pull from non-GM peer -1")
	assert_false(director.broadcast_pull(valid_pose), "Player cannot call broadcast_pull")
	assert_false(
		bool(director.play_beat(SceneBeats.BUILTIN_GOLDEN_NOON)["ok"]),
		"Player cannot trigger Play Beat"
	)
	assert_true(director.capture_bookmark("Hack").is_empty(), "Player cannot capture GM bookmarks")
	assert_true(director.capture_beat("Hack").is_empty(), "Player cannot capture GM beats")
	assert_true(director.handle_camera_pull_rpc(1, valid_bytes), "GM peer 1 pull accepted")
	(rig["map"] as GameMap).get_camera_controller().leave_eye()

	# Host must NEVER accept incoming remote camera pull or scene beat cue (anti-hijack!)
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	assert_false(
		director.handle_camera_pull_rpc(1, valid_bytes), "Host rejects incoming remote pull"
	)
	assert_engine_error("host refused incoming remote camera pull")
	var cue_bytes := SceneBeats.encode_cue_packet("Blood Moon", SceneBeats.MUSIC_STORM)
	assert_false(
		director.handle_scene_beat_cue_rpc(2, cue_bytes), "non-GM peer 2 beat cue rejected"
	)
	assert_engine_error("refused scene beat cue from non-GM peer 2")
	assert_false(
		director.handle_scene_beat_cue_rpc(1, cue_bytes), "Host rejects incoming remote beat cue"
	)
	assert_engine_error("host refused incoming remote scene beat cue")


# =============================================================================
# 3. PLAYER GLIDE INTERRUPTION & OPT-OUT PREFERENCE
# =============================================================================


func test_player_interrupts_pull_with_escape_and_manual_input_and_can_opt_out() -> void:
	var rig := _make_game_map_rig()
	var map: GameMap = rig["map"]
	var director: DirectorController = rig["director"]
	var cam := map.get_camera_controller()
	await wait_process_frames(2)

	NetworkManager._connection_state = NetworkManager.ConnectionState.JOINED
	NetworkManager.set_player_role(NetworkManager.PlayerRole.PLAYER)

	# 1. Start a smooth Ortho pull from GM (peer 1), interrupt mid-glide with Escape
	var ortho_pull := (
		CameraBookmarks
		. encode_pull_packet(
			{
				"id": "bm_pull",
				"label": "Bridge",
				"mode": CameraBookmarks.MODE_ORTHO,
				"target": Vector3(12.0, 0.0, 8.0),
				"yaw": 225.0,
				"pitch": 50.0,
				"ortho_size": 10.0,
				"transition_sec": 1.5,
			}
		)
	)
	var interrupted := [0]
	director.transition_interrupted.connect(func() -> void: interrupted[0] += 1)
	assert_true(director.handle_camera_pull_rpc(1, ortho_pull))
	assert_true(director.is_transitioning())
	director.advance_transition(0.3)

	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	assert_true(
		director.handle_interrupt_input(esc),
		"Escape consumes event during pull so Pause does not open"
	)
	assert_false(director.is_transitioning(), "Escape stops transition immediately")
	assert_eq(interrupted[0], 1)

	# 2. Start another pull, interrupt with manual mouse wheel zoom (passes event through)
	assert_true(director.handle_camera_pull_rpc(1, ortho_pull))
	assert_true(director.is_transitioning())
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	assert_false(
		director.handle_interrupt_input(wheel, false),
		"Manual zoom interrupts pull and passes control through"
	)
	assert_false(director.is_transitioning())
	assert_eq(interrupted[0], 2)

	# 3. Opt-out preference declines incoming pulls & persists to Paths.SETTINGS_PATH
	var declined := [0]
	director.camera_pull_declined.connect(func(_p: Dictionary) -> void: declined[0] += 1)
	var before_yaw := cam.current_yaw()
	director.set_allow_gm_camera_pull(false, true)
	assert_false(director.allow_gm_camera_pull)
	assert_false(director.handle_camera_pull_rpc(1, ortho_pull), "Opted-out player declines pull")
	assert_eq(declined[0], 1)
	assert_almost_eq(cam.current_yaw(), before_yaw, 0.01, "Camera untouched when opted out")

	# Verify persisted preference reloads cleanly
	var fresh := DirectorController.new()
	add_child_autofree(fresh)
	assert_false(fresh.allow_gm_camera_pull, "Opt-out preference persisted in settings.cfg")
	director.set_allow_gm_camera_pull(true, true)


# =============================================================================
# 4. ENCOUNTER SCENE BEATS (4 PRESETS, CAPTURE, PLAY BEAT, AUDIO, FOW, INITIATIVE)
# =============================================================================


func test_scene_beats_builtins_cap_and_atomic_play_beat() -> void:
	var rig := _make_game_map_rig()
	var map: GameMap = rig["map"]
	var ld: LevelData = rig["level"]
	var director: DirectorController = rig["director"]
	await wait_process_frames(2)

	# Verify all 4 built-in instant starter presets exist and are protected from deletion
	var presets := SceneBeats.builtin_presets()
	assert_eq(presets.size(), 4, "4 built-in instant starter presets")
	var names: Array[String] = []
	for p in presets:
		names.append(String(p["label"]))
	assert_has(names, "Golden Noon")
	assert_has(names, "Blood Moon Ambush")
	assert_has(names, "Stormy Midnight")
	assert_has(names, "Misty Dawn")
	assert_false(
		director.delete_beat(SceneBeats.BUILTIN_BLOOD_MOON), "Built-in presets cannot be deleted"
	)

	# Stage hidden ambush tokens + active Initiative + AmbienceDirector + Bookmark
	var ambush_a := _make_live_token("ambush_1", "Cultist A", Vector3(2.0, 0.0, 2.0), false, map)
	var ambush_b := _make_live_token("ambush_2", "Cultist B", Vector3(4.0, 0.0, 2.0), false, map)
	var hero := _make_live_token("hero_1", "Wren", Vector3(0.0, 0.0, 0.0), true, map)
	map.vtt_hud.add_all_board_tokens()
	map.vtt_hud.initiative.start()
	var player_view_before := map.vtt_hud.initiative.visible_view(false)
	assert_eq(
		(player_view_before["entries"] as Array).size(),
		1,
		"Only visible hero shown to Players before ambush reveal"
	)

	var env_mgr: LevelEnvironmentManager = rig["lpc"].get_environment_manager()
	env_mgr.apply_level_environment(ld, map.world_viewport)
	var ambience := AmbienceDirector.attach(map, env_mgr, null, ld)
	assert_not_null(ambience)

	# Capture bookmark + custom ambush beat bundling Blood Moon visuals + Storm music + hidden tokens
	var bm := director.capture_bookmark("Ambush Frame", 0.0)
	ld.environment_preset = "outdoor_sunset"
	ld.look = {"mood": "dusk", "sky_style": RenderStyle.SKY_STYLE_DARK_FANTASY}
	ld.weather.rain_intensity = 0.75
	ld.weather.fog_intensity = 0.5
	var custom := director.capture_beat(
		"Cultist Ambush", SceneBeats.MUSIC_STORM, String(bm["id"]), true, SceneBeats.SFX_THUNDER
	)
	assert_false(custom.is_empty())
	assert_eq((custom["reveal_token_ids"] as Array).size(), 2, "Captured both GM-hidden tokens")

	# Switch level away to sunny clear day first so Play Beat proves full atomic transition
	var noon_res := director.play_beat(SceneBeats.BUILTIN_GOLDEN_NOON, false)
	assert_true(bool(noon_res["ok"]))
	assert_eq(ld.environment_preset, "outdoor_day")
	assert_almost_eq(ld.weather.rain_intensity, 0.0, 0.01)
	assert_eq(AudioManager.get_music_mood(), &"day", "Golden Noon switches V3 music to day")

	# Verify FoW recomputes cleanly when enabled during ambush reveal
	map.visibility_controller.set_enabled(true, false)
	var fow_recomputes_before := map.visibility_controller.recompute_count()

	# Fire custom Ambush Beat!
	var played := director.play_beat(String(custom["id"]), false)
	assert_true(bool(played["ok"]))
	assert_gt(
		map.visibility_controller.recompute_count(),
		fow_recomputes_before,
		"FoW recomputed after ambush token reveal"
	)
	assert_eq(ld.environment_preset, "outdoor_sunset", "Visual preset applied")
	assert_almost_eq(ld.weather.rain_intensity, 0.75, 0.01, "Weather rain applied")
	assert_almost_eq(ld.weather.fog_intensity, 0.5, 0.01, "Weather fog applied")
	assert_eq(ambience.get_music_mood_override(), &"storm", "AmbienceDirector music locked")
	assert_eq(AudioManager.get_music_mood(), &"storm", "AudioManager crossfaded to storm")
	assert_true(ambush_a.is_visible_to_players, "Hidden ambush token A revealed")
	assert_true(ambush_b.is_visible_to_players, "Hidden ambush token B revealed")
	assert_eq((played["revealed_token_ids"] as Array).size(), 2)
	assert_true(GameState.get_token_state("ambush_1").is_visible_to_players)
	assert_true(GameState.get_token_state("ambush_2").is_visible_to_players)
	assert_true(hero.is_visible_to_players)

	# Verify G2 Initiative updated player-visible combatants cleanly
	var player_view_after := map.vtt_hud.initiative.visible_view(false)
	assert_eq(
		(player_view_after["entries"] as Array).size(),
		3,
		"Revealed ambush tokens now visible in Player initiative view"
	)

	# Enforce <= 24 total Scene Beats cap (4 built-ins + 20 custom)
	var beat_store := SceneBeats.new()
	var max_custom := SceneBeats.MAX_BEATS - SceneBeats.builtin_presets().size()
	for i in max_custom:
		var added := beat_store.add_beat({"label": "Beat %d" % i})
		assert_false(added.is_empty(), "custom beat %d fits under 24 cap" % i)
	assert_true(beat_store.is_full())
	assert_true(beat_store.add_beat({"label": "Overflow"}).is_empty(), "25th beat refused")
	assert_eq(beat_store.total_count(), SceneBeats.MAX_BEATS)
	AmbienceDirector.detach(map)
	await wait_process_frames(1)


func test_scene_beat_cue_codec_rejects_hostile_payloads() -> void:
	var good := SceneBeats.encode_cue_packet(
		"Stormy Midnight", SceneBeats.MUSIC_STORM, "sfx_thunder"
	)
	var ok_res := SceneBeats.decode_cue_packet(good)
	assert_true(bool(ok_res["ok"]))
	assert_eq(String(ok_res["cue"]["music_track"]), SceneBeats.MUSIC_STORM)

	for bad_payload: Dictionary in [
		{"label": "", "music_track": "day", "sfx_cue": "", "play_sfx": true},
		{
			"label": "X".repeat(SceneBeats.MAX_LABEL_LEN + 4),
			"music_track": "day",
			"sfx_cue": "",
			"play_sfx": true,
		},
		{"label": "BadMusic", "music_track": "../evil", "sfx_cue": "", "play_sfx": true},
		{"label": "BadSfx", "music_track": "day", "sfx_cue": "evil_sfx", "play_sfx": true},
		{"label": "BadFlag", "music_track": "day", "sfx_cue": "", "play_sfx": "yes"},
	]:
		var pkt := _raw_packet_for(bad_payload, SceneBeats.PACKET_KIND_BEAT_CUE)
		assert_false(bool(SceneBeats.decode_cue_packet(pkt)["ok"]))


# =============================================================================
# 5. PERSISTENCE ROUNDTRIP, WIRE STRIPPING, UI & 1-9 HOTKEY GUARDS
# =============================================================================


func test_level_data_persistence_roundtrip_and_gm_wire_stripping() -> void:
	# Empty level omits sparse director keys (zero v7/legacy bloat)
	var empty_ld := LevelData.new()
	var empty_dict := empty_ld.to_dict()
	assert_false(empty_dict.has("camera_bookmarks"), "Empty bookmarks omitted from level.json")
	assert_false(empty_dict.has("scene_beats"), "Empty beats omitted from level.json")

	# Populate bookmarks + beats, roundtrip through JSON string, and duplicate_level()
	var bms := CameraBookmarks.new()
	(
		bms
		. add_bookmark(
			{
				"id": "bm_cliff",
				"label": "Cliff Reveal",
				"mode": CameraBookmarks.MODE_EYE,
				"target": Vector3(8.0, 2.0, -4.0),
				"eye_pos": Vector3(8.0, 3.6, -4.0),
				"yaw": 120.0,
				"pitch": -6.0,
				"fov": 55.0,
				"transition_sec": 1.4,
			}
		)
	)
	var beats := SceneBeats.new()
	(
		beats
		. add_beat(
			{
				"id": "beat_ambush",
				"label": "Secret Ambush",
				"mood_preset": "outdoor_night",
				"look": {"mood": "grimdark", "sky_style": "dark_fantasy"},
				"music_track": SceneBeats.MUSIC_STORM,
				"bookmark_id": "bm_cliff",
				"reveal_token_ids": ["goblin_1", "goblin_2"],
			}
		)
	)

	var ld := LevelData.new()
	ld.camera_bookmarks = bms.to_serialized_array()
	ld.scene_beats = beats.to_serialized_array()

	var json_str := JSON.stringify(ld.to_dict())
	var parsed: Dictionary = JSON.parse_string(json_str)
	var restored := LevelData.from_dict(parsed)
	assert_eq(restored.camera_bookmarks.size(), 1)
	assert_eq(String(restored.camera_bookmarks[0]["label"]), "Cliff Reveal")
	assert_eq(String(restored.camera_bookmarks[0]["mode"]), CameraBookmarks.MODE_EYE)
	assert_eq(restored.scene_beats.size(), 1)
	assert_eq(String(restored.scene_beats[0]["label"]), "Secret Ambush")
	assert_eq((restored.scene_beats[0]["reveal_token_ids"] as Array).size(), 2)

	var dup := restored.duplicate_level()
	assert_eq(dup.camera_bookmarks.size(), 1)
	assert_eq(dup.scene_beats.size(), 1)

	# NetworkManager.with_map_hashes() strictly strips GM bookmarks & ambush beats before P2P sync!
	var wire_dict: Dictionary = NETWORK_MANAGER_SCRIPT.with_map_hashes(ld.to_dict())
	assert_false(wire_dict.has("camera_bookmarks"), "GM bookmarks stripped from P2P level_dict")
	assert_false(wire_dict.has("scene_beats"), "GM scene_beats stripped from P2P level_dict")


func test_director_pane_width_role_gating_and_1_to_9_hotkey_focus_guards() -> void:
	assert_lte(PlayHud.DIRECTOR_W, 480.0, "DirectorCard strictly <= 480.0 px")

	# Verify PlayHud + GameplayMenuController integration & role visibility
	var host := SubViewport.new()
	host.size = CANVAS
	host.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child_autofree(host)
	var play := PLAY_SCENE.instantiate()
	host.add_child(play)
	var menu := play.get_node("GameplayMenu") as GameplayMenuController
	var hud := menu.hud
	hud.visible = true
	hud.set_gm(true)
	assert_not_null(hud.director_pebble)
	menu.call(&"_on_director_pressed")
	await wait_process_frames(2)
	assert_true(hud.director_card.visible, "DirectorCard opens on pebble press")
	assert_eq(hud.director_pebble.kind, Pebble.Kind.PICKED)
	assert_lte(hud.director_card.size.x, 480.0, "Rendered DirectorCard width <= 480 px")

	var pane := hud.director_body.get_child(0) as DirectorPane
	assert_not_null(pane)
	assert_true(pane.gm_sections.visible, "GM sees Bookmarks & Scene Beats sections")
	assert_false(pane.allow_pull_check.visible, "GM hides player opt-out checkbox")

	# Opening another play card closes DirectorCard cleanly (one card at a time)
	menu.call(&"_on_pins_pressed")
	assert_true(hud.pins_card.visible)
	assert_false(hud.director_card.visible, "Opening PinsCard closes DirectorCard")
	menu.call(&"_on_director_pressed")
	assert_true(hud.director_card.visible)
	assert_false(hud.pins_card.visible, "Opening DirectorCard closes PinsCard")

	# Switch to Player role: GM sections hidden, Player opt-out + Return to Tabletop shown
	NetworkManager._connection_state = NetworkManager.ConnectionState.JOINED
	NetworkManager.set_player_role(NetworkManager.PlayerRole.PLAYER)
	pane.sync_from_controller()
	assert_false(pane.gm_sections.visible, "Player cannot see GM authoring/trigger sections")
	assert_true(pane.allow_pull_check.visible, "Player sees Allow GM Camera Pull toggle")
	assert_true(pane.return_tabletop_button.visible, "Player sees Return to Tabletop button")

	# Verify 1-9 quick-jump hotkeys & root-Window LineEdit/TextEdit + modal guards
	NetworkManager._connection_state = NetworkManager.ConnectionState.OFFLINE
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	var rig := _make_game_map_rig()
	var director: DirectorController = rig["director"]
	var cam := (rig["map"] as GameMap).get_camera_controller()
	await wait_process_frames(2)

	# Wire DirectorPane to live DirectorController and verify UI capture buttons work end-to-end
	pane.bind_controller(director)
	pane.bookmark_name_edit.text = "UI Saved Shot"
	pane.save_view_button.pressed.emit()
	assert_eq(director.bookmarks.count(), 1, "Save View button captures bookmark")
	assert_eq(String(director.bookmarks.get_at(0)["label"]), "UI Saved Shot")
	pane.beat_name_edit.text = "UI Captured Beat"
	pane.capture_beat_button.pressed.emit()
	assert_eq(director.beats.custom_count(), 1, "Capture Beat button saves custom beat")

	# Replace slot 0 with a known target angle for deterministic hotkey assertion
	director.bookmarks.clear()
	(
		director
		. bookmarks
		. add_bookmark(
			{
				"id": "bm_slot_1",
				"label": "Slot One",
				"mode": CameraBookmarks.MODE_ORTHO,
				"target": Vector3(9.0, 0.0, 9.0),
				"yaw": 315.0,
				"pitch": 60.0,
				"ortho_size": 12.0,
				"transition_sec": 0.0,
			}
		)
	)

	var key_1 := InputEventKey.new()
	key_1.keycode = KEY_1
	key_1.pressed = true

	# Root-Window LineEdit focus blocks 1-9 hotkey cleanly!
	var line_edit := LineEdit.new()
	add_child_autofree(line_edit)
	line_edit.grab_focus()
	await wait_process_frames(1)
	assert_false(director.try_handle_hotkey(key_1), "1-9 blocked when root-Window LineEdit focused")
	line_edit.release_focus()

	# Root-Window TextEdit focus blocks 1-9 hotkey cleanly!
	var text_edit := TextEdit.new()
	add_child_autofree(text_edit)
	text_edit.grab_focus()
	await wait_process_frames(1)
	assert_false(director.try_handle_hotkey(key_1), "1-9 blocked when root-Window TextEdit focused")
	text_edit.release_focus()

	# AnimatedCanvasLayerPanel.any_open() blocks 1-9 hotkeys cleanly!
	var modal := HELP_SCENE.instantiate() as AnimatedCanvasLayerPanel
	add_child(modal)
	await wait_process_frames(1)
	assert_true(AnimatedCanvasLayerPanel.any_open(), "Modal panel registers as open")
	assert_false(
		director.try_handle_hotkey(key_1), "1-9 blocked while AnimatedCanvasLayerPanel is open"
	)
	modal.free()
	await wait_process_frames(1)

	# Modified key (Ctrl+1) ignored; bare 1 triggers jump cleanly!
	var ctrl_1 := InputEventKey.new()
	ctrl_1.keycode = KEY_1
	ctrl_1.ctrl_pressed = true
	ctrl_1.pressed = true
	assert_false(director.try_handle_hotkey(ctrl_1), "Modified Ctrl+1 ignored")

	assert_true(director.try_handle_hotkey(key_1), "Bare 1 jumps to bookmark 0 when unblocked")
	assert_almost_eq(CameraRig.wrap_deg(cam.current_yaw()), 315.0, 0.25)
	assert_almost_eq(cam.current_pitch(), 60.0, 0.25)

	# Out-of-range key (9 with only 1 bookmark) returns false (never swallows unused keys)
	var key_9 := InputEventKey.new()
	key_9.keycode = KEY_9
	key_9.pressed = true
	assert_false(director.try_handle_hotkey(key_9))


# =============================================================================
# 6. PR #45 REVIEW REGRESSION TESTS (FINDINGS 1-6)
# =============================================================================


func test_review_active_eye_glide_cleanup_escape_yaw_and_rpc_guards() -> void:
	var rig := _make_game_map_rig()
	var map: GameMap = rig["map"]
	var director: DirectorController = rig["director"]
	var cam := map.get_camera_controller()
	await wait_process_frames(2)

	# Finding #1: active EyeGlide is cleanly terminated when jumping to a second Eye pose,
	# calling set_pose_immediate(), or clearing the map (no fighting glide or stale near/far).
	cam.set_view_mode(cam.orbit_view())
	cam.set_yaw_now(135.0)
	var pose_a := {
		"id": "bm_eye_a",
		"label": "Eye A",
		"mode": CameraBookmarks.MODE_EYE,
		"target": Vector3(2.0, 0.0, 2.0),
		"eye_pos": Vector3(2.0, 1.6, 2.0),
		"yaw": 270.0,
		"pitch": -5.0,
		"fov": 58.0,
		"transition_sec": 1.2,
	}
	var pose_b := {
		"id": "bm_eye_b",
		"label": "Eye B",
		"mode": CameraBookmarks.MODE_EYE,
		"target": Vector3(-5.0, 0.0, 6.0),
		"eye_pos": Vector3(-5.0, 1.6, 6.0),
		"yaw": 90.0,
		"pitch": 12.0,
		"fov": 50.0,
		"transition_sec": 0.4,
	}
	assert_true(director.apply_pose(pose_a, true, false))
	if EyeGlide.allowed():
		assert_true(cam.eye.is_view_gliding(), "Tabletop -> Eye A starts EyeGlide")
	# Immediately jump to Eye B mid-glide: EyeGlide must end cleanly and Eye-to-Eye takes over!
	assert_true(director.apply_pose(pose_b, true, false))
	assert_false(cam.eye.is_view_gliding(), "EyeGlide ended before Eye-to-Eye transition")
	assert_almost_eq(map.camera_node.near, EyeView.NEAR_PLANE, 0.001)
	assert_almost_eq(map.camera_node.far, EyeView.FAR_PLANE, 0.001)
	director.advance_transition(0.5)
	assert_false(director.is_transitioning())
	assert_almost_eq(cam.eye.foot().x, -5.0, 0.15)
	assert_almost_eq(cam.eye.foot().y, 6.0, 0.15)
	assert_almost_eq(CameraRig.wrap_deg(cam.current_yaw()), 90.0, 0.25)

	# Finding #5: Escape mid-EyeGlide pull restores pre-pull tabletop yaw when returning to tabletop!
	cam.set_view_mode(cam.orbit_view())
	cam.set_yaw_now(225.0)
	assert_true(director.apply_pose(pose_a, true, true))
	if EyeGlide.allowed():
		assert_true(cam.eye.is_view_gliding())
		var esc := InputEventKey.new()
		esc.keycode = KEY_ESCAPE
		esc.pressed = true
		assert_true(director.handle_interrupt_input(esc))
		assert_true(cam.is_tabletop_mode(), "Escape during EyeGlide returns to tabletop")
		assert_almost_eq(
			CameraRig.wrap_deg(cam.current_yaw()),
			225.0,
			0.25,
			"Escape mid-EyeGlide preserves exact pre-pull tabletop yaw"
		)

	# Finding #1 (on_map_clearing): active owned EyeGlide ends cleanly on map clear
	assert_true(director.apply_pose(pose_a, true, false))
	director.on_map_clearing()
	assert_false(cam.eye.is_view_gliding(), "on_map_clearing ends owned EyeGlide")
	assert_false(director.is_transitioning())

	# Finding #2: RPC methods require authority & NetPeers.is_live() guards prevent dead-peer RPCs
	var rpc_cfg := (director.get_script() as GDScript).get_rpc_config() as Dictionary
	assert_eq(
		int((rpc_cfg["_rpc_camera_pull"] as Dictionary).get("rpc_mode", -1)),
		MultiplayerAPI.RPC_MODE_AUTHORITY,
		"_rpc_camera_pull enforces authority RPC mode"
	)
	assert_eq(
		int((rpc_cfg["_rpc_scene_beat_cue"] as Dictionary).get("rpc_mode", -1)),
		MultiplayerAPI.RPC_MODE_AUTHORITY,
		"_rpc_scene_beat_cue enforces authority RPC mode"
	)
	var detached := DirectorController.new()
	assert_false(detached.call(&"_can_rpc"), "_can_rpc false when outside scene tree")
	assert_false(detached.call(&"_can_rpc_peer", 2), "_can_rpc_peer false when outside tree")
	detached.free()
	assert_false(director.call(&"_can_rpc_peer", 99), "_can_rpc_peer false for unknown peer")
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	director.set(&"_active_music_override", SceneBeats.MUSIC_STORM)
	director.call(&"_on_late_joiner_connected", 99)
	assert_true(director.broadcast_pull(pose_a, false), "broadcast_pull safe on offline peer")


func test_review_padded_wire_strings_enclosed_beat_look_and_pane_hidden_refresh() -> void:
	# Finding #3: padded / uppercase wire strings strictly rejected across pull, beat, and cue codecs
	for bad_pull: Dictionary in [
		{
			"id": "ok",
			"label": " padded ",
			"mode": "ortho",
			"target": {"x": 0.0, "y": 0.0, "z": 0.0},
		},
		{
			"id": "ok",
			"label": "Ok",
			"mode": " ortho ",
			"target": {"x": 0.0, "y": 0.0, "z": 0.0},
		},
		{
			"id": "ok",
			"label": "Ok",
			"mode": "ORTHO",
			"target": {"x": 0.0, "y": 0.0, "z": 0.0},
		},
	]:
		var pkt := _raw_packet_for(bad_pull, CameraBookmarks.PACKET_KIND_PULL)
		assert_false(bool(CameraBookmarks.decode_pull_packet(pkt)["ok"]))

	for bad_cue: Dictionary in [
		{"label": " Blood Moon ", "music_track": "storm", "sfx_cue": "", "play_sfx": true},
		{"label": "Ok", "music_track": " storm ", "sfx_cue": "", "play_sfx": true},
		{"label": "Ok", "music_track": "STORM", "sfx_cue": "", "play_sfx": true},
		{"label": "Ok", "music_track": "storm", "sfx_cue": " sfx_thunder ", "play_sfx": true},
		{"label": "Ok", "music_track": "storm", "sfx_cue": "SFX_THUNDER", "play_sfx": true},
	]:
		var pkt := _raw_packet_for(bad_cue, SceneBeats.PACKET_KIND_BEAT_CUE)
		assert_false(bool(SceneBeats.decode_cue_packet(pkt)["ok"]))

	for bad_beat: Dictionary in [
		{"id": "b1", "label": " padded "},
		{"id": "b1", "label": "Ok", "music_track": " dusk "},
		{"id": "b1", "label": "Ok", "music_track": "DUSK"},
		{"id": "b1", "label": "Ok", "sfx_cue": " sfx_thunder "},
		{"id": "b1", "label": "Ok", "bookmark_id": " bm_1 "},
		{"id": "b1", "label": "Ok", "reveal_token_ids": [" tok_1 "]},
	]:
		assert_false(bool(SceneBeats.sanitize_beat(bad_beat, true)["ok"]))

	# Finding #4: built-in outdoor Scene Beat preserves enclosed dungeon/cave look while firing
	# audio, ambush token reveals, and camera pulls cleanly
	var rig := _make_game_map_rig()
	var map: GameMap = rig["map"]
	var ld: LevelData = rig["level"]
	var director: DirectorController = rig["director"]
	await wait_process_frames(2)

	ld.look = RenderStyle.enclosed_look()
	assert_true(RenderStyle.is_enclosed_look(ld.look))
	var env_mgr: LevelEnvironmentManager = rig["lpc"].get_environment_manager()
	env_mgr.apply_level_environment(ld, map.world_viewport)

	var hidden_t := _make_live_token(
		"dungeon_ambush_1", "Mimic", Vector3(3.0, 0.0, 3.0), false, map
	)
	var dungeon_beat := (
		director
		. beats
		. add_beat(
			{
				"label": "Dungeon Ambush",
				"mood_preset": "outdoor_sunset",
				"look": {"mood": "dusk", "sky_style": RenderStyle.SKY_STYLE_DARK_FANTASY},
				"music_track": SceneBeats.MUSIC_STORM,
				"reveal_token_ids": ["dungeon_ambush_1"],
			}
		)
	)

	# Finding #6: DirectorPane refreshes hidden-token count immediately on scene_beat_played
	var pane := DirectorPane.new()
	add_child_autofree(pane)
	pane.bind_controller(director)
	assert_eq(pane.beat_include_hidden_check.text, "Reveal GM-hidden tokens (1)")

	var blood_res := director.play_beat(SceneBeats.BUILTIN_BLOOD_MOON, false)
	assert_true(bool(blood_res["ok"]))
	assert_true(
		RenderStyle.is_enclosed_look(ld.look),
		"Built-in Blood Moon beat preserves enclosed dungeon look"
	)

	var ambush_res := director.play_beat(String(dungeon_beat["id"]), false)
	assert_true(bool(ambush_res["ok"]))
	assert_true(
		RenderStyle.is_enclosed_look(ld.look),
		"Custom beat with outdoor look preserves enclosed dungeon look"
	)
	assert_true(hidden_t.is_visible_to_players, "Hidden ambush token revealed inside dungeon")
	assert_eq(AudioManager.get_music_mood(), &"storm", "Music mood still applied in dungeon")
	assert_eq(
		pane.beat_include_hidden_check.text,
		"Reveal GM-hidden tokens (0)",
		"DirectorPane refreshes hidden token count immediately after Play Beat"
	)
