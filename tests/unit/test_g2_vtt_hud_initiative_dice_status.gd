extends GutTest

## G2 — Live VTT HUD integration & unit suite:
##   1. TokenStatus rules, painted on-board HP arcs/badges (respecting FoW, GM-hidden, and
##      Preview-as-Player privacy without leaking enemy exact HP), and TokenContextMenu conditions.
##   2. Synced Initiative / Turn Tracker model, player-safe filtering, hardened P2P codec, UI width
##      & collapse, click-to-focus, and late_joiner_connected lifecycle.
##   3. Dice Roller RPG expression parser/evaluator (kh/kl/dh/dl, adv/dis, d100, crit/fumble,
##      strict bounds), bounded roll log (<= 50), GM secret roll privacy, hardened P2P codec &
##      client anti-spoofing/rate-limiting, and text-input hotkey safety.
##   4. Play drag undo via GameplayActionHistory (position restore + GameState/P2P sync) and
##      Shift+Click / Shift-marquee multi-token selection + relative-offset group drag + single
##      atomic undo/redo.

const PLAY_SCENE := preload("res://scenes/states/playing/gameplay_menu.tscn")
const CONTEXT_MENU_SCENE := preload("res://scenes/states/playing/token_context_menu.tscn")
const CANVAS := Vector2i(1371, 771)

var _saved_conn_state: NetworkManager.ConnectionState
var _saved_role: NetworkManager.PlayerRole
var _saved_players: Dictionary = {}
var _created_token_ids: Array[String] = []


func before_each() -> void:
	_saved_conn_state = NetworkManager._connection_state
	_saved_role = NetworkManager.get_local_role()
	_saved_players = (NetworkManager.get("_players") as Dictionary).duplicate(true)
	_created_token_ids.clear()


func after_each() -> void:
	FoliageDensityController.fraction = 1.0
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


## Builds a minimal live BoardToken (RigidBody3D + CollisionShape3D + DraggableToken) suitable
## for headless marker, drag, and undo tests without loading external GLB assets.
func _make_live_token(
	nid: String,
	tname: String,
	pos: Vector3,
	hp: int = 100,
	max_hp: int = 100,
	visible_to_players: bool = true,
	parent: Node = null,
) -> BoardToken:
	var token := BoardToken.new()
	token._factory_created = true
	token.network_id = nid
	token.token_name = tname
	token.max_health = max_hp
	token.current_health = hp
	token.is_alive = hp > 0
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

	if parent != null:
		parent.add_child(token)
	else:
		add_child_autofree(token)
	body.global_position = pos
	token.global_position = pos
	body.position = Vector3.ZERO
	token.set_interactive(true)

	var st := TokenState.from_board_token(token)
	GameState.register_token(st)
	_created_token_ids.append(nid)
	return token


# =============================================================================
# 1. STATUS EFFECTS, PAINTED HP ARCS & CONTEXT MENU
# =============================================================================


func test_token_status_normalization_bloodied_and_qualitative_rules() -> void:
	var raw: Array = [
		"  Poisoned\t",
		"poisoned",
		"",
		42,
		"   ",
		"Burning\n\r",
		"A_Very_Long_Custom_Condition_Name_Exceeding_Limit",
	]
	var norm := TokenStatus.normalize_list(raw)
	assert_eq(norm.size(), 3, "dedupes case-insensitively and drops empty/non-string")
	assert_eq(norm[0], "Poisoned")
	assert_eq(norm[1], "Burning")
	assert_lte(norm[2].length(), TokenStatus.MAX_EFFECT_LEN, "clamps condition length")

	var huge: Array = []
	for i in 40:
		huge.append("Cond%d" % i)
	assert_eq(
		TokenStatus.normalize_list(huge).size(),
		TokenStatus.MAX_EFFECTS_PER_TOKEN,
		"caps max conditions per token"
	)

	assert_eq(TokenStatus.short_tag("Poisoned"), "PSN")
	assert_eq(TokenStatus.short_tag("Concentration"), "CON")
	assert_eq(TokenStatus.short_tag("Hexed"), "HEX")
	assert_eq(TokenStatus.badge_role("Burning"), ThemeColors.DANGER)
	assert_eq(TokenStatus.badge_role("Blessed"), ThemeColors.ACCENT)

	assert_false(TokenStatus.is_bloodied(51, 100))
	assert_true(TokenStatus.is_bloodied(50, 100), "50% HP is bloodied")
	assert_true(TokenStatus.is_bloodied(1, 100))
	assert_false(TokenStatus.is_bloodied(0, 100), "0 HP is Down, not Bloodied")
	assert_eq(TokenStatus.health_cue_text(50, 100), "BLOODIED")
	assert_eq(TokenStatus.health_cue_text(0, 100), "DOWN")
	assert_eq(TokenStatus.health_cue_text(80, 100), "")
	assert_almost_eq(TokenStatus.qualitative_ratio(37, 100), 0.4, 0.001, "quantized bloodied tier")
	assert_almost_eq(TokenStatus.qualitative_ratio(83, 100), 0.75, 0.001, "quantized healthy tier")


func test_token_state_from_dict_sanitizes_hostile_status_effects_and_emits_signals() -> void:
	var hostile_effects: Array = []
	for i in 200:
		hostile_effects.append("Effect_%03d_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX" % i)
	var st := TokenState.from_dict({"network_id": "g2_hostile", "status_effects": hostile_effects})
	assert_eq(st.status_effects.size(), 12, "from_dict caps status_effects at 12")
	for eff in st.status_effects:
		assert_lte(eff.length(), 28, "from_dict caps each status_effect at 28 chars")

	var non_array := TokenState.from_dict({"network_id": "g2_bad", "status_effects": "not_array"})
	assert_eq(non_array.status_effects.size(), 0, "non-array status_effects safely ignored")

	var token := _make_live_token("g2_sig_tok", "Wren", Vector3.ZERO)
	watch_signals(token)
	assert_true(token.add_status_effect("Poisoned"))
	assert_false(token.add_status_effect("poisoned"), "duplicate ignored")
	assert_signal_emitted_with_parameters(token, "status_effect_added", ["Poisoned"])
	assert_true(token.remove_status_effect("POISONED"))
	assert_signal_emitted_with_parameters(token, "status_effect_removed", ["Poisoned"])

	var sync_state := TokenState.from_board_token(token)
	sync_state.status_effects = ["Stunned", "Burning"] as Array[String]
	sync_state.apply_to_token(token, false)
	assert_eq(token.status_effects, ["Stunned", "Burning"] as Array[String])


func test_token_markers_status_overlay_respects_fow_gm_hidden_and_player_hp_privacy() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(800, 600)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child_autofree(vp)

	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 10.0, 10.0)
	vp.add_child(cam)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	cam.make_current()

	var visible_enemy := _make_live_token(
		"g2_vis_enemy", "Orc", Vector3(0.0, 0.0, 0.0), 37, 100, true, vp
	)
	visible_enemy.add_status_effect("Poisoned")
	visible_enemy.add_status_effect("Burning")

	var gm_hidden := _make_live_token(
		"g2_gm_hid", "Assassin", Vector3(2.0, 0.0, 0.0), 20, 80, false, vp
	)
	gm_hidden.add_status_effect("Invisible")

	var fow_hidden := _make_live_token(
		"g2_fow_hid", "Lurker", Vector3(-2.0, 0.0, 0.0), 15, 60, true, vp
	)
	fow_hidden.add_status_effect("Stunned")
	fow_hidden.set_fow_visibility(false, false)

	var markers := TokenMarkers.attach(vp, cam)
	markers.active_turn_token_id = "g2_vis_enemy"
	await wait_process_frames(1)

	# GM view: sees exact HP ratio, status badges, and GM-hidden token
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	markers.is_gm_view = func() -> bool: return true
	markers.refresh_status_overlay()
	var gm_entries := markers.status_overlay().get_drawn_entries()
	var gm_by_id := {}
	for e in gm_entries:
		gm_by_id[String(e["token_id"])] = e
	assert_true(gm_by_id.has("g2_vis_enemy"), "GM sees visible enemy overlay")
	assert_true(bool(gm_by_id["g2_vis_enemy"]["show_exact"]), "GM sees exact HP")
	assert_almost_eq(float(gm_by_id["g2_vis_enemy"]["ratio"]), 0.37, 0.001)
	assert_eq(String(gm_by_id["g2_vis_enemy"]["cue_text"]), "BLOODIED")
	assert_true(bool(gm_by_id["g2_vis_enemy"]["active_turn"]))
	assert_eq(gm_by_id["g2_vis_enemy"]["badges"], ["Poisoned", "Burning"] as Array[String])
	assert_true(gm_by_id.has("g2_gm_hid"), "GM still sees GM-hidden token overlay")

	# Player view (networked client without CONTROL): hides GM-hidden and FoW-hidden tokens
	# completely and never exposes exact enemy HP ratio (37/100 -> quantized 0.40)
	NetworkManager._connection_state = NetworkManager.ConnectionState.JOINED
	NetworkManager.set_player_role(NetworkManager.PlayerRole.PLAYER)
	markers.is_gm_view = func() -> bool: return false
	markers.refresh_status_overlay()
	var pl_entries := markers.status_overlay().get_drawn_entries()
	var pl_by_id := {}
	for e in pl_entries:
		pl_by_id[String(e["token_id"])] = e
	assert_false(pl_by_id.has("g2_gm_hid"), "Player never sees GM-hidden token badges/HP")
	assert_false(pl_by_id.has("g2_fow_hid"), "Player never sees FoW-hidden token badges/HP")
	assert_true(pl_by_id.has("g2_vis_enemy"), "Player sees visible enemy qualitative overlay")
	assert_false(bool(pl_by_id["g2_vis_enemy"]["show_exact"]), "Player never gets exact enemy HP")
	assert_almost_eq(
		float(pl_by_id["g2_vis_enemy"]["ratio"]), 0.4, 0.001, "Player bar is quantized"
	)
	assert_eq(String(pl_by_id["g2_vis_enemy"]["cue_text"]), "BLOODIED")

	# GM-configurable toggle: hiding enemy HP bars keeps qualitative bloodied cue
	markers.show_enemy_hp_bars = false
	markers.refresh_status_overlay()
	var pl_no_bar := markers.status_overlay().get_drawn_entries()
	assert_eq(pl_no_bar.size(), 1)
	assert_false(bool(pl_no_bar[0]["show_bar"]), "enemy bar disabled when toggle off")
	assert_eq(String(pl_no_bar[0]["cue_text"]), "BLOODIED", "bloodied cue remains")


func test_token_context_menu_condition_toggles_custom_tags_and_undo() -> void:
	var menu := CONTEXT_MENU_SCENE.instantiate() as TokenContextMenu
	add_child_autofree(menu)
	var token := _make_live_token("g2_ctx_tok", "Goblin", Vector3.ZERO, 37, 100, true)

	var history := GameplayActionHistory.new()
	add_child_autofree(history)
	history.set_token_lookup(
		func(nid: String) -> BoardToken: return token if nid == token.network_id else null
	)
	menu.status_effects_changed.connect(
		func(t: BoardToken, effs: Array[String]) -> void:
			history.record_property_change(
				t.network_id, "status_effects", t.status_effects.duplicate(), effs
			)
			t.set_status_effects(effs)
	)

	# GM opens menu, toggles Poisoned, adds custom Hexed, then undoes
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	menu.target_token = token
	menu._update_menu_content()
	var poisoned_check := menu.find_child("Cond_Poisoned", true, false) as CheckBox
	assert_not_null(poisoned_check, "standard condition checkbox exists")
	poisoned_check.button_pressed = true
	assert_true(token.has_status_effect("Poisoned"), "toggling Poisoned updates token")

	var custom_input := menu.find_child("CustomConditionInput", true, false) as LineEdit
	assert_not_null(custom_input)
	custom_input.text = "Hexed"
	menu._on_custom_condition_added()
	assert_true(token.has_status_effect("Hexed"), "custom condition added")
	assert_eq(history.get_count(), 2)

	history.undo()
	assert_false(token.has_status_effect("Hexed"), "undo removes custom condition")
	assert_true(token.has_status_effect("Poisoned"))
	history.undo()
	assert_eq(token.status_effects.size(), 0, "second undo clears Poisoned")

	# Player view without CONTROL: hides exact HP, shows qualitative Bloodied + read-only status
	token.set_status_effects(["Burning"])
	NetworkManager._connection_state = NetworkManager.ConnectionState.JOINED
	NetworkManager.set_player_role(NetworkManager.PlayerRole.PLAYER)
	menu._update_menu_content()
	var hp_lbl := menu.get_node("MenuPanel/VBoxContainer/HealthLabel") as Label
	assert_false(hp_lbl.text.contains("37"), "Player never sees exact enemy HP in context menu")
	assert_string_contains(hp_lbl.text, "Bloodied")
	var fold := menu.find_child("ConditionsFoldout", true, false) as Foldout
	assert_false(fold.visible, "GM condition editor hidden from Player")
	var ro := menu.find_child("ConditionsReadonlyLabel", true, false) as Label
	assert_true(ro.visible)
	assert_string_contains(ro.text, "Burning")


# =============================================================================
# 2. SYNCED INITIATIVE / TURN TRACKER
# =============================================================================


func test_initiative_tracker_ordering_turns_round_wrap_and_remove() -> void:
	var tracker := InitiativeTracker.new()
	tracker.add_entry("t1", "Goblin 2", 14, 1, false)
	tracker.add_entry("t2", "Wren", 18, 3, false)
	tracker.add_entry("t3", "Goblin 1", 14, 5, false)
	tracker.add_entry("t1", "Goblin 2", 14, 1, false)  # dedupe by token_id
	assert_eq(tracker.entries.size(), 3)

	tracker.sort_desc()
	assert_eq(String(tracker.entries[0]["label"]), "Wren", "18 sorts first")
	assert_eq(String(tracker.entries[1]["label"]), "Goblin 1", "tiebreak 5 beats 1")
	assert_eq(String(tracker.entries[2]["label"]), "Goblin 2")

	tracker.start()
	assert_true(tracker.started)
	assert_eq(tracker.round_number, 1)
	assert_eq(String(tracker.active_entry()["label"]), "Wren")

	assert_eq(String(tracker.next_turn()["label"]), "Goblin 1")
	assert_eq(String(tracker.next_turn()["label"]), "Goblin 2")
	assert_eq(String(tracker.next_turn()["label"]), "Wren", "wraps to top")
	assert_eq(tracker.round_number, 2, "round increments on wrap")

	assert_eq(String(tracker.prev_turn()["label"]), "Goblin 2", "prev wraps back")
	assert_eq(tracker.round_number, 1, "round decrements on backward wrap")

	# Removing entry before active keeps same combatant active
	assert_true(tracker.remove_entry(0))
	assert_eq(String(tracker.active_entry()["label"]), "Goblin 2")

	var rng := RandomNumberGenerator.new()
	rng.seed = 424242
	tracker.roll_all(rng)
	assert_eq(tracker.round_number, 1)
	assert_eq(tracker.active_index, 0)
	assert_gte(int(tracker.entries[0]["initiative"]), int(tracker.entries[1]["initiative"]))

	tracker.clear()
	assert_false(tracker.started)
	assert_eq(tracker.entries.size(), 0)
	assert_eq(tracker.active_index, -1)


func test_initiative_tracker_hides_gm_and_fow_hidden_combatants_from_players() -> void:
	var tracker := InitiativeTracker.new()
	tracker.add_entry("hero", "Wren", 20, 0, false)
	tracker.add_entry("ambush", "Shadow", 18, 0, true)
	tracker.add_entry("fow_orc", "Orc", 15, 0, false)
	tracker.add_entry("ally", "Bramble", 10, 0, false)
	tracker.sort_desc()
	tracker.start()
	tracker.next_turn()  # Active is now GM-hidden "Shadow" (index 1)

	var gm_view := tracker.visible_view(true, {"fow_orc": true})
	assert_eq((gm_view["entries"] as Array).size(), 4, "GM sees all combatants")
	assert_eq(int(gm_view["active_index"]), 1)

	var player_view := tracker.visible_view(false, {"fow_orc": true})
	var p_entries: Array = player_view["entries"]
	assert_eq(p_entries.size(), 2, "Player sees only Wren and Bramble")
	assert_eq(String(p_entries[0]["token_id"]), "hero")
	assert_eq(String(p_entries[1]["token_id"]), "ally")
	assert_eq(int(player_view["active_index"]), -1, "Hidden active turn never leaks index")

	# Host wire broadcast strips GM-hidden entries completely
	var wire := tracker.encode_sync(true)
	var client_tracker := InitiativeTracker.new()
	assert_true(client_tracker.apply_sync_bytes(wire))
	for e in client_tracker.entries:
		assert_ne(String(e["token_id"]), "ambush", "GM-hidden entry stripped on wire")


func test_initiative_p2p_codec_roundtrip_and_hostile_payload_rejection() -> void:
	var src := InitiativeTracker.new()
	src.add_entry("t1", "Wren", 19, 4, false)
	src.add_entry("t2", "Goblin", 12, 2, true)
	src.sort_desc()
	src.start()
	src.next_turn()

	var bytes := src.encode_sync(false)
	var dst := InitiativeTracker.new()
	assert_true(dst.apply_sync_bytes(bytes))
	assert_true(dst.started)
	assert_eq(dst.round_number, 1)
	assert_eq(dst.active_index, 1)
	assert_eq(dst.entries.size(), 2)
	assert_eq(String(dst.entries[1]["label"]), "Goblin")
	assert_true(bool(dst.entries[1]["hidden_from_players"]))

	# Hostile packets rejected cleanly without mutating dst
	var bad_packets: Array[PackedByteArray] = [
		PackedByteArray(),
		PackedByteArray([1, 0, 1]),
		_pack_raw_init({"started": "yes", "round_number": 1, "active_index": -1, "entries": []}),
		_pack_raw_init({"started": true, "round_number": 0, "active_index": -1, "entries": []}),
		_pack_raw_init({"started": true, "round_number": 1, "active_index": 5, "entries": []}),
		_pack_raw_init(
			{
				"started": true,
				"round_number": 1,
				"active_index": 0,
				"entries":
				[
					{
						"token_id": "x",
						"label": "BadFloat",
						"initiative": NAN,
						"tiebreak": 0,
						"hidden_from_players": false,
					}
				],
			}
		),
		_pack_raw_init(
			{
				"started": true,
				"round_number": 1,
				"active_index": 0,
				"entries":
				[
					{
						"token_id": "x",
						"label": "Huge",
						"initiative": 99999,
						"tiebreak": 0,
						"hidden_from_players": false,
					}
				],
			}
		),
	]
	for bad in bad_packets:
		var dec := InitiativeTracker.decode_sync(bad)
		assert_false(bool(dec["ok"]), "hostile initiative packet rejected")
		assert_ne(String(dec["problem"]), "")

	# Also verify oversized compressed packet rejected
	var giant := PackedByteArray()
	giant.resize(InitiativeTracker.MAX_COMPRESSED_BYTES + 16)
	assert_false(bool(InitiativeTracker.decode_sync(giant)["ok"]))
	assert_eq(dst.entries.size(), 2, "dst untouched after hostile decode checks")


func test_initiative_bar_ui_width_collapse_and_late_joiner_lifecycle() -> void:
	var vp := SubViewport.new()
	vp.size = CANVAS
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child_autofree(vp)

	var play := PLAY_SCENE.instantiate()
	vp.add_child(play)
	var menu := play.get_node("GameplayMenu")
	var hud := menu.get("hud") as PlayHud
	hud.show()
	hud.set_gm(true)
	await wait_process_frames(2)

	assert_false(hud.initiative_bar.visible, "Initiative bar hidden until started/opened")
	menu.call(&"_on_initiative_pressed")
	await wait_process_frames(2)
	assert_true(hud.initiative_bar.visible)
	assert_lte(hud.initiative_bar.size.x, 480.0, "Initiative bar width strictly <= 480 px")
	assert_eq(hud.initiative_pebble.kind, Pebble.Kind.PICKED)

	hud.initiative_bar.toggle_collapsed()
	assert_true(hud.initiative_bar.collapsed)
	hud.initiative_bar.toggle_collapsed()
	assert_false(hud.initiative_bar.collapsed)

	# Verify VttHudController connects and cleanly disconnects late_joiner_connected
	var before_conns := NetworkManager.late_joiner_connected.get_connections().size()
	var ctrl := VttHudController.new()
	add_child(ctrl)
	ctrl.setup(null)
	assert_true(
		NetworkManager.late_joiner_connected.is_connected(ctrl._on_late_joiner_connected),
		"VttHudController listens to late_joiner_connected"
	)
	assert_eq(
		NetworkManager.late_joiner_connected.get_connections().size(),
		before_conns + 1,
		"exactly one late_joiner_connected listener added"
	)
	remove_child(ctrl)
	ctrl.free()
	assert_eq(
		NetworkManager.late_joiner_connected.get_connections().size(),
		before_conns,
		"teardown disconnects late_joiner_connected cleanly"
	)


# =============================================================================
# 3. DICE ROLLER & TABLE ROLL LOG
# =============================================================================


func test_dice_roller_standard_notation_keep_drop_adv_dis_and_crit_fumble() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345

	var r_basic := DiceRoller.roll("2d6 + 3", "Wren", false, rng)
	assert_true(bool(r_basic["ok"]))
	assert_eq(String(r_basic["expression"]), "2d6+3")
	assert_between(int(r_basic["total"]), 5, 15)

	var r_4d6 := DiceRoller.roll("4d6kh3", "Wren", false, rng)
	assert_true(bool(r_4d6["ok"]))
	var t0: Dictionary = (r_4d6["terms"] as Array)[0]
	var kept_count := 0
	var rolls_4: Array = t0["rolls"]
	var kept_4: Array = t0["kept"]
	var min_kept := 999
	var max_dropped := -1
	for i in rolls_4.size():
		if bool(kept_4[i]):
			kept_count += 1
			min_kept = mini(min_kept, int(rolls_4[i]))
		else:
			max_dropped = maxi(max_dropped, int(rolls_4[i]))
	assert_eq(kept_count, 3, "4d6kh3 keeps exactly 3 dice")
	assert_gte(min_kept, max_dropped, "kept dice >= dropped die")

	var r_adv := DiceRoller.roll("2d20kh1+4", "Wren", false, rng)
	assert_true(bool(r_adv["ok"]))
	var adv_t: Dictionary = (r_adv["terms"] as Array)[0]
	assert_eq(int(adv_t["subtotal"]), maxi(int(adv_t["rolls"][0]), int(adv_t["rolls"][1])))

	var r_dis := DiceRoller.roll("2d20kl1-2", "Wren", false, rng)
	assert_true(bool(r_dis["ok"]))
	var dis_t: Dictionary = (r_dis["terms"] as Array)[0]
	assert_eq(int(dis_t["subtotal"]), mini(int(dis_t["rolls"][0]), int(dis_t["rolls"][1])))

	var r_multi := DiceRoller.roll("1d8+1d6+4", "Wren", false, rng)
	assert_true(bool(r_multi["ok"]))
	assert_between(int(r_multi["total"]), 6, 18)

	var r_d100 := DiceRoller.roll("d100", "Wren", false, rng)
	assert_true(bool(r_d100["ok"]))
	assert_between(int(r_d100["total"]), 1, 100)

	var r_neg := DiceRoller.roll("-2", "Wren", false, rng)
	assert_true(bool(r_neg["ok"]))
	assert_eq(int(r_neg["total"]), -2)

	# Verify deterministic crit & fumble detection on d20
	var saw_crit := false
	var saw_fumble := false
	for s in 300:
		var g := RandomNumberGenerator.new()
		g.seed = s + 1
		var r20 := DiceRoller.roll("d20+5", "Wren", false, g)
		var rolled_val := int((r20["terms"] as Array)[0]["rolls"][0])
		if rolled_val == 20:
			assert_true(bool(r20["is_crit"]), "nat 20 triggers crit")
			assert_false(bool(r20["is_fumble"]))
			saw_crit = true
		elif rolled_val == 1:
			assert_true(bool(r20["is_fumble"]), "nat 1 triggers fumble")
			assert_false(bool(r20["is_crit"]))
			saw_fumble = true
		if saw_crit and saw_fumble:
			break
	assert_true(saw_crit and saw_fumble, "observed both nat 20 crit and nat 1 fumble")


func test_dice_roller_rejects_invalid_syntax_and_hostile_bounds() -> void:
	var bad_exprs: Array[String] = [
		"",
		"   ",
		"101d6",
		"0d6",
		"1d1001",
		"1d1",
		"1d0",
		"2d6kh5",
		"2d6kl0",
		"2d6xx1",
		"2d6+",
		"2d6++3",
		"2d6;drop",
		"100d6+100d6+1d6",
		"1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1",
		"d20+" + "1".repeat(130),
	]
	for expr in bad_exprs:
		var res := DiceRoller.parse(expr)
		assert_false(bool(res["ok"]), "expected error for '%s'" % expr.left(32))
		assert_ne(String(res["error"]), "", "clean error message for '%s'" % expr.left(32))


func test_dice_roller_bounded_log_secret_rolls_and_hostile_p2p_packets() -> void:
	var roller := DiceRoller.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	for i in 65:
		var is_sec := i % 5 == 0
		var entry := DiceRoller.roll("1d20+%d" % i, "GM", is_sec, rng)
		assert_true(roller.append_entry(entry))
	assert_eq(roller.roll_history.size(), DiceRoller.MAX_LOG_ENTRIES, "log strictly capped at 50")

	# Duplicate roll id ignored
	assert_false(roller.append_entry(roller.roll_history[0]), "dedupes by roll id")

	# Secret rolls stripped from public_entries and log snapshot
	var pub := roller.public_entries()
	for e in pub:
		assert_false(bool(e["secret"]), "public_entries never includes secret GM rolls")
	var snap_bytes := DiceRoller.encode_log_snapshot(roller.roll_history)
	var snap_dec := DiceRoller.decode_log_snapshot(snap_bytes)
	assert_true(bool(snap_dec["ok"]))
	for e in snap_dec["entries"] as Array:
		assert_false(bool(e["secret"]), "wire snapshot strips secret GM rolls")

	# Single roll P2P round-trip + tamper detection
	var valid_roll := DiceRoller.roll("2d20kh1+3", "Wren", false, rng)
	var valid_bytes := DiceRoller.encode_roll_packet(valid_roll)
	var dec_ok := DiceRoller.decode_roll_packet(valid_bytes)
	assert_true(bool(dec_ok["ok"]))
	assert_eq(int(dec_ok["entry"]["total"]), int(valid_roll["total"]))

	# Tampered total rejected
	var forged_total := valid_roll.duplicate(true)
	forged_total["total"] = int(valid_roll["total"]) + 50
	assert_false(
		bool(DiceRoller.decode_roll_packet(DiceRoller.encode_roll_packet(forged_total))["ok"]),
		"forged total rejected"
	)

	# Forged kept mask (claiming both dice kept on 2d20kh1) rejected
	var forged_kept := valid_roll.duplicate(true)
	var fk_term: Dictionary = (forged_kept["terms"] as Array)[0]
	fk_term["rolls"] = [20, 19] as Array[int]
	fk_term["kept"] = [true, true] as Array[bool]
	fk_term["subtotal"] = 39
	forged_kept["total"] = 42
	assert_false(
		bool(DiceRoller.decode_roll_packet(DiceRoller.encode_roll_packet(forged_kept))["ok"]),
		"forged kept mask rejected"
	)

	# Host client-roll validation: strips secret, stamps authoritative name, enforces rate limit
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	var players_ref: Dictionary = NetworkManager.get("_players")
	players_ref[42] = {"name": "RealAlice", "role": NetworkManager.PlayerRole.PLAYER}

	var ctrl := VttHudController.new()
	add_child_autofree(ctrl)
	var spoofed := DiceRoller.roll("1d20", "FakeGM", true, rng)
	var spoof_bytes := DiceRoller.encode_roll_packet(spoofed)

	assert_false(ctrl.handle_client_dice_roll(999, spoof_bytes), "unknown peer rejected")
	assert_true(ctrl.handle_client_dice_roll(42, spoof_bytes), "valid client roll accepted")
	assert_eq(ctrl.dice.roll_history.size(), 1)
	assert_eq(String(ctrl.dice.roll_history[0]["roller"]), "RealAlice", "name stamped by host")
	assert_false(bool(ctrl.dice.roll_history[0]["secret"]), "client secret flag stripped")
	assert_false(
		ctrl.handle_client_dice_roll(42, spoof_bytes), "rapid second roll within rate limit dropped"
	)


func test_dice_pane_ui_width_secret_toggle_and_text_input_no_hotkey_hijack() -> void:
	var vp := SubViewport.new()
	vp.size = CANVAS
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child_autofree(vp)

	var play := PLAY_SCENE.instantiate()
	vp.add_child(play)
	var menu := play.get_node("GameplayMenu")
	var hud := menu.get("hud") as PlayHud
	hud.show()
	hud.set_gm(true)
	await wait_process_frames(2)

	menu.call(&"_on_dice_pressed")
	await wait_process_frames(2)
	assert_true(hud.dice_card.visible)
	assert_lte(hud.dice_card.size.x, 480.0, "Dice card width strictly <= 480 px")
	assert_eq(hud.dice_pebble.kind, Pebble.Kind.PICKED)

	var pane := hud.dice_body.get_child(0) as VttDicePane
	assert_not_null(pane)
	pane.set_gm(true)
	assert_true(pane.secret_check.visible, "GM sees secret roll toggle")
	pane.set_gm(false)
	assert_false(pane.secret_check.visible, "Player cannot see secret roll toggle")

	# Verify DiceExpressionInput is a LineEdit that acquires viewport focus (guarded by
	# GameMap._is_text_input_focused() so M / L / G / Ctrl+Z never hijack typing)
	pane.expression_input.grab_focus()
	await wait_process_frames(1)
	assert_true(
		vp.gui_get_focus_owner() is LineEdit,
		"DiceExpressionInput takes LineEdit focus so GameMap hotkeys yield while typing"
	)
	pane.show_error("Bad syntax")
	assert_true(pane.error_label.visible)
	assert_eq(pane.error_label.text, "Bad syntax")
	pane.show_error("")
	assert_false(pane.error_label.visible)

	# Opening Events closes Dice card (one bottom card at a time)
	menu.call(&"_on_events_pressed")
	await wait_process_frames(1)
	assert_false(hud.dice_card.visible, "opening Events closes Dice card")


# =============================================================================
# 4. PLAY DRAG UNDO & MULTI-TOKEN SELECT / GROUP MOVE
# =============================================================================


func test_play_drag_undo_and_redo_restores_position_and_syncs_game_state() -> void:
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 12.0, 12.0)
	add_child_autofree(cam)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	cam.make_current()

	var controller := DragController.new()
	add_child_autofree(controller)

	var start_pos := Vector3(1.5, 0.0, 1.5)
	var end_pos := Vector3(4.5, 0.0, 3.0)
	var token := _make_live_token("g2_drag_1", "Wren", start_pos, 100, 100, true, controller)

	var history := GameplayActionHistory.new()
	add_child_autofree(history)
	history.set_token_lookup(
		func(nid: String) -> BoardToken: return token if nid == token.network_id else null
	)
	controller.drag_committed.connect(
		func(moves: Array[Dictionary]) -> void: history.record_token_moves(moves)
	)

	# Simulate completed drag (non-canceled)
	controller.begin_drag(token.get_dragging_object())
	controller._target_ground_position = end_pos
	controller._target_drag_position = end_pos
	controller._has_target_position = true
	controller.stop_drag()

	assert_eq(history.get_count(), 1, "completed drag pushes 1 undo entry")
	assert_almost_eq(token.rigid_body.global_position.x, end_pos.x, 0.01)
	assert_almost_eq(token.rigid_body.global_position.z, end_pos.z, 0.01)

	# Undo restores original position, updates GameState, and emits transform_changed (P2P sync)
	watch_signals(token)
	var desc := history.undo()
	assert_string_contains(desc, "Wren")
	assert_almost_eq(token.rigid_body.global_position.x, start_pos.x, 0.01)
	assert_almost_eq(token.rigid_body.global_position.z, start_pos.z, 0.01)
	assert_almost_eq(token.global_position.x, start_pos.x, 0.01)
	assert_almost_eq(GameState.get_token_state("g2_drag_1").position.x, start_pos.x, 0.01)
	assert_signal_emitted(token, "transform_changed")

	# Redo restores moved position
	history.redo()
	assert_almost_eq(token.rigid_body.global_position.x, end_pos.x, 0.01)
	assert_almost_eq(token.rigid_body.global_position.z, end_pos.z, 0.01)

	# Canceled drag pushes ZERO undo entries
	var before_cancel := history.get_count()
	controller.begin_drag(token.get_dragging_object())
	controller._target_ground_position = Vector3(9.0, 0.0, 9.0)
	controller._target_drag_position = Vector3(9.0, 0.0, 9.0)
	controller._has_target_position = true
	controller.cancel_drag()
	assert_eq(history.get_count(), before_cancel, "canceled drag records no undo entry")
	await wait_process_frames(1)


func test_multi_token_selection_group_drag_relative_grid_offsets_and_atomic_undo() -> void:
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 14.0, 14.0)
	add_child_autofree(cam)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	cam.make_current()

	var controller := DragController.new()
	controller.grid_snap_enabled = true
	controller.grid_cell_size = 1.5
	add_child_autofree(controller)

	var p0 := Vector3(0.75, 0.0, 0.75)
	var p1 := Vector3(2.25, 0.0, 3.75)  # offset (+1.5, +3.0) = (+1, +2) cells
	var p2 := Vector3(3.75, 0.0, 2.25)  # offset (+3.0, +1.5) = (+2, +1) cells
	var t0 := _make_live_token("g2_grp_0", "Leader", p0, 100, 100, true, controller)
	var t1 := _make_live_token("g2_grp_1", "Guard A", p1, 100, 100, true, controller)
	var t2 := _make_live_token("g2_grp_2", "Guard B", p2, 100, 100, true, controller)

	var by_id := {"g2_grp_0": t0, "g2_grp_1": t1, "g2_grp_2": t2}
	var history := GameplayActionHistory.new()
	add_child_autofree(history)
	history.set_token_lookup(func(nid: String) -> BoardToken: return by_id.get(nid, null))
	controller.drag_committed.connect(
		func(moves: Array[Dictionary]) -> void: history.record_token_moves(moves)
	)

	# Shift+Click toggle selection
	assert_true(controller.toggle_select_token(t0))
	assert_true(controller.toggle_select_token(t1))
	assert_eq(controller.get_selected_tokens().size(), 2)
	assert_false(controller.toggle_select_token(t1), "second toggle deselects")
	assert_eq(controller.get_selected_tokens().size(), 1)

	# Marquee screen-rect additive selection picks all 3 tokens
	var all_rect := Rect2(Vector2(-10000.0, -10000.0), Vector2(20000.0, 20000.0))
	var picked := controller.select_tokens_in_screen_rect(all_rect, true)
	assert_eq(picked.size(), 3)
	assert_eq(controller.get_selected_tokens().size(), 3)

	# Group drag leader t0 by (+3.0, +1.5) = (+2, +1) grid cells
	var delta := Vector3(3.0, 0.0, 1.5)
	var target_ground := p0 + delta
	controller.begin_drag(t0.get_dragging_object())
	controller._target_ground_position = target_ground
	controller._target_drag_position = DragMath.lifted_target(
		target_ground, t0.get_dragging_object().get_height_offset(), 0.0
	)
	controller._has_target_position = true
	controller._update_follower_targets()
	controller.stop_drag()

	# Verify exact relative grid offsets preserved for all 3 tokens
	assert_almost_eq(t0.rigid_body.global_position.x, p0.x + delta.x, 0.01)
	assert_almost_eq(t0.rigid_body.global_position.z, p0.z + delta.z, 0.01)
	assert_almost_eq(t1.rigid_body.global_position.x, p1.x + delta.x, 0.01)
	assert_almost_eq(t1.rigid_body.global_position.z, p1.z + delta.z, 0.01)
	assert_almost_eq(t2.rigid_body.global_position.x, p2.x + delta.x, 0.01)
	assert_almost_eq(t2.rigid_body.global_position.z, p2.z + delta.z, 0.01)

	# Single atomic undo entry for the whole 3-token group move
	assert_eq(history.get_count(), 1, "group move recorded as one atomic undo entry")
	watch_signals(t0)
	watch_signals(t1)
	watch_signals(t2)
	var undo_desc := history.undo()
	assert_string_contains(undo_desc, "3 tokens")
	assert_almost_eq(t0.rigid_body.global_position.x, p0.x, 0.01)
	assert_almost_eq(t1.rigid_body.global_position.x, p1.x, 0.01)
	assert_almost_eq(t1.rigid_body.global_position.z, p1.z, 0.01)
	assert_almost_eq(t2.rigid_body.global_position.x, p2.x, 0.01)
	assert_almost_eq(t2.rigid_body.global_position.z, p2.z, 0.01)
	assert_signal_emitted(t0, "transform_changed")
	assert_signal_emitted(t1, "transform_changed")
	assert_signal_emitted(t2, "transform_changed")

	# Single atomic redo returns all 3 tokens to moved positions
	history.redo()
	assert_almost_eq(t0.rigid_body.global_position.x, p0.x + delta.x, 0.01)
	assert_almost_eq(t1.rigid_body.global_position.x, p1.x + delta.x, 0.01)
	assert_almost_eq(t2.rigid_body.global_position.z, p2.z + delta.z, 0.01)

	# Clear selection removes highlights cleanly
	controller.clear_selection()
	assert_eq(controller.get_selected_tokens().size(), 0)
	await wait_process_frames(1)


# =============================================================================
# 5. REVIEW HARDENING REGRESSIONS
# =============================================================================


func test_host_initiative_wire_packet_strips_fow_unseen_enemies_and_rebroadcasts_on_reveal(
) -> void:
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)

	var ally := _make_live_token("g2_fow_ally", "Wren", Vector3(0.0, 0.0, 0.0), 100, 100, true)
	var gm_hid := _make_live_token("g2_fow_gmh", "Ghost", Vector3(2.0, 0.0, 0.0), 80, 80, false)
	var fow_dim := _make_live_token("g2_fow_dim", "Ambusher", Vector3(4.0, 0.0, 0.0), 60, 60, true)
	var fow_hid := _make_live_token("g2_fow_hid2", "Stalker", Vector3(6.0, 0.0, 0.0), 60, 60, true)
	# Host GM sees FoW-unseen enemies as dimmed (_fow_gm_dimmed); Player/Preview sees _fow_hidden.
	fow_dim.set_fow_visibility(true, true)
	fow_hid.set_fow_visibility(false, false)
	assert_true(fow_dim.is_fow_unseen_by_players(), "GM-dimmed FoW token counts as player-unseen")
	assert_true(fow_hid.is_fow_unseen_by_players(), "FoW-hidden token counts as player-unseen")
	assert_false(ally.is_fow_unseen_by_players())

	var ctrl := VttHudController.new()
	add_child_autofree(ctrl)
	ctrl.setup(null)
	ctrl.initiative.add_entry(ally.network_id, ally.token_name, 18, 0, false)
	ctrl.initiative.add_entry(gm_hid.network_id, gm_hid.token_name, 16, 0, true)
	ctrl.initiative.add_entry(fow_dim.network_id, fow_dim.token_name, 15, 0, false)
	ctrl.initiative.add_entry(fow_hid.network_id, fow_hid.token_name, 12, 0, false)
	ctrl.initiative.sort_desc()
	ctrl.initiative.start()
	ctrl.initiative.next_turn()  # Active is GM-hidden Ghost

	var wire := ctrl.encode_initiative_for_players()
	var decoded := InitiativeTracker.decode_sync(wire)
	assert_true(bool(decoded["ok"]))
	var entries: Array = decoded["data"]["entries"]
	assert_eq(entries.size(), 1, "wire packet strips GM-hidden and both FoW-unseen enemies")
	assert_eq(String(entries[0]["token_id"]), "g2_fow_ally")
	assert_eq(int(decoded["data"]["active_index"]), -1, "hidden active turn index masked")

	# Seed last-broadcast hidden set, then reveal Ambusher from FoW and verify change triggers sync
	ctrl.broadcast_initiative()
	assert_true(ctrl._last_broadcast_hidden_ids.has("g2_fow_dim"))
	fow_dim.set_fow_visibility(true, false)
	ctrl._on_visibility_changed()
	assert_false(
		ctrl._last_broadcast_hidden_ids.has("g2_fow_dim"),
		"visibility change refreshes broadcast hidden set on host"
	)
	var wire_after := ctrl.encode_initiative_for_players()
	var dec_after := InitiativeTracker.decode_sync(wire_after)
	var ids_after: Array[String] = []
	for e in dec_after["data"]["entries"] as Array:
		ids_after.append(String(e["token_id"]))
	assert_true(
		ids_after.has("g2_fow_dim"), "newly revealed combatant now enters player wire packet"
	)
	assert_false(ids_after.has("g2_fow_hid2"), "still-shrouded combatant stays stripped")


func test_multi_token_group_drag_preserves_scroll_zoom_hint_bar() -> void:
	UIManager.set_hints(CameraRig.play_hints(false))
	var bar := UIManager._input_hints as InputHints
	var scroll := InputProfile.label(&"drag_height")
	var before := bar.shown_hints().duplicate(true)
	assert_eq(bar.action_for(scroll), "Zoom", "setup: Scroll starts as Zoom")

	var controller := DragController.new()
	add_child_autofree(controller)
	var t0 := _make_live_token("g2_hint_0", "A", Vector3(0.0, 0.0, 0.0), 100, 100, true, controller)
	var t1 := _make_live_token("g2_hint_1", "B", Vector3(2.0, 0.0, 0.0), 100, 100, true, controller)
	var t2 := _make_live_token("g2_hint_2", "C", Vector3(4.0, 0.0, 0.0), 100, 100, true, controller)
	controller.select_tokens([t0, t1, t2])

	# Drop path
	controller.begin_drag(t0.get_dragging_object())
	assert_eq(bar.action_for(scroll), "Height", "Scroll shows Height during group drag")
	assert_false(t0.get_dragging_object().is_group_follower, "leader owns drag hints")
	assert_true(t1.get_dragging_object().is_group_follower, "follower skips drag hints")
	assert_true(t2.get_dragging_object().is_group_follower, "follower skips drag hints")
	controller._target_ground_position = Vector3(1.5, 0.0, 1.5)
	controller._target_drag_position = Vector3(1.5, 0.0, 1.5)
	controller._has_target_position = true
	controller._update_follower_targets()
	controller.stop_drag()
	assert_eq(bar.action_for(scroll), "Zoom", "Scroll restores to Zoom after group drop")
	assert_eq(bar.shown_hints(), before, "full hint row matches pre-drag state after drop")

	# Cancel path
	controller.begin_drag(t0.get_dragging_object())
	assert_eq(bar.action_for(scroll), "Height")
	controller.cancel_drag()
	assert_eq(bar.action_for(scroll), "Zoom", "Scroll restores to Zoom after group cancel")
	assert_eq(bar.shown_hints(), before, "full hint row matches pre-drag state after cancel")
	await wait_process_frames(1)


func test_dice_p2p_recomputes_breakdown_caps_huge_snapshot_and_blocks_duplicate_relay() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026

	# 1. Spoofed breakdown string is ignored and recomputed deterministically from validated terms
	var real_roll := DiceRoller.roll("2d6+3", "Wren", false, rng)
	var spoofed := real_roll.duplicate(true)
	spoofed["breakdown"] = "SPOOFED [20, 20] ADMIN MESSAGE"
	var dec := DiceRoller.decode_roll_packet(DiceRoller.encode_roll_packet(spoofed))
	assert_true(bool(dec["ok"]), "valid terms decode cleanly")
	assert_eq(
		String(dec["entry"]["breakdown"]),
		String(real_roll["breakdown"]),
		"untrusted breakdown string is replaced by canonical recomputation from clean_terms"
	)

	# 2. 50 x 200-dice log snapshot trims oldest entries to stay within raw & wire byte caps
	var huge_log: Array[Dictionary] = []
	for _i in 50:
		huge_log.append(DiceRoller.roll("100d1000+100d1000", "Tester", false, rng))
	var snap := DiceRoller.encode_log_snapshot(huge_log)
	assert_gt(snap.size(), 0, "trimmed snapshot is non-empty")
	assert_lte(snap.size(), DiceRoller.MAX_SNAPSHOT_WIRE_BYTES, "compressed snapshot within cap")
	var dec_snap := DiceRoller.decode_log_snapshot(snap)
	assert_true(bool(dec_snap["ok"]), "trimmed snapshot decodes cleanly without size rejection")
	var kept_entries: Array = dec_snap["entries"]
	assert_gt(kept_entries.size(), 0)
	assert_eq(
		String(kept_entries[kept_entries.size() - 1]["id"]),
		String(huge_log[huge_log.size() - 1]["id"]),
		"newest roll entry is preserved when oldest entries are trimmed"
	)

	# 3. Duplicate / replayed client roll ID is rejected and never re-broadcast
	NetworkManager._connection_state = NetworkManager.ConnectionState.HOSTING
	NetworkManager.set_player_role(NetworkManager.PlayerRole.GM)
	var players_ref: Dictionary = NetworkManager.get("_players")
	players_ref[55] = {"name": "Bob", "role": NetworkManager.PlayerRole.PLAYER}

	var ctrl := VttHudController.new()
	add_child_autofree(ctrl)
	var roll_bytes := DiceRoller.encode_roll_packet(DiceRoller.roll("1d20", "Bob", false, rng))
	assert_true(ctrl.handle_client_dice_roll(55, roll_bytes), "first receipt accepted")
	# Bypass rate-limit timestamp to isolate duplicate roll ID replay check
	ctrl._client_roll_times[55] = -10.0
	assert_false(
		ctrl.handle_client_dice_roll(55, roll_bytes),
		"replayed duplicate roll ID rejected without re-broadcast"
	)
	assert_eq(ctrl.dice.roll_history.size(), 1)


func test_subviewport_drag_controller_respects_root_line_edit_focus_and_handles_escape() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(640, 480)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child_autofree(vp)

	var controller := DragController.new()
	vp.add_child(controller)
	var tok := _make_live_token("g2_esc_tok", "Wren", Vector3.ZERO, 100, 100, true, controller)
	assert_true(controller.toggle_select_token(tok))
	assert_eq(controller.get_selected_tokens().size(), 1)

	# Root-window LineEdit holds focus while DragController lives inside a child SubViewport
	var root_edit := LineEdit.new()
	add_child_autofree(root_edit)
	await wait_process_frames(1)
	root_edit.grab_focus()
	assert_true(
		controller._is_text_input_or_modal_focused(),
		"SubViewport DragController detects root-window LineEdit focus"
	)

	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	controller._input(esc)
	assert_eq(
		controller.get_selected_tokens().size(),
		1,
		"Escape while typing in root LineEdit does not clear token selection"
	)

	# Release focus: Escape now clears selection and marks input handled on both viewports
	root_edit.release_focus()
	await wait_process_frames(1)
	assert_false(controller._is_text_input_or_modal_focused())
	controller._input(esc)
	assert_eq(controller.get_selected_tokens().size(), 0, "Escape clears selection")
	assert_true(vp.is_input_handled(), "SubViewport input marked handled so Pause does not open")


func test_deleted_token_drag_undo_and_player_control_permission_denial_on_group_drag() -> void:
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 12.0, 12.0)
	add_child_autofree(cam)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	cam.make_current()

	var controller := DragController.new()
	add_child_autofree(controller)

	# 1. Deleted / missing token Play drag undo is safe and never crashes
	var ephemeral := _make_live_token(
		"g2_del_tok", "Temp", Vector3(1.0, 0.0, 1.0), 50, 50, true, controller
	)
	var live_map := {"g2_del_tok": ephemeral}
	var history := GameplayActionHistory.new()
	add_child_autofree(history)
	history.set_token_lookup(func(nid: String) -> BoardToken: return live_map.get(nid, null))
	assert_true(
		(
			history
			. record_token_moves(
				[
					{
						"network_id": "g2_del_tok",
						"token_name": "Temp",
						"old_position": Vector3(1.0, 0.0, 1.0),
						"new_position": Vector3(4.0, 0.0, 4.0),
					}
				]
			)
		)
	)
	live_map.erase("g2_del_tok")
	ephemeral.free()
	var desc := history.undo()
	assert_string_contains(desc, "Temp", "undo of deleted token completes safely without crash")

	# 2. Player without CONTROL on enemy token cannot multi-select or group-drag it
	var p_owned := Vector3(0.0, 0.0, 0.0)
	var p_unowned := Vector3(2.0, 0.0, 0.0)
	var owned := _make_live_token("g2_pl_own", "Hero", p_owned, 100, 100, true, controller)
	var unowned := _make_live_token("g2_pl_no", "Enemy", p_unowned, 100, 100, true, controller)

	NetworkManager._connection_state = NetworkManager.ConnectionState.JOINED
	NetworkManager.set_player_role(NetworkManager.PlayerRole.PLAYER)
	owned.set_interactive(true)
	unowned.set_interactive(false)

	assert_true(controller.toggle_select_token(owned), "Player can select controlled token")
	assert_false(
		controller.toggle_select_token(unowned), "Player denied selecting uncontrolled token"
	)
	var all_rect := Rect2(Vector2(-10000.0, -10000.0), Vector2(20000.0, 20000.0))
	var hits := controller.select_tokens_in_screen_rect(all_rect, false)
	assert_eq(hits.size(), 1, "marquee skips uncontrolled tokens for Player")
	assert_eq(hits[0], owned)
	assert_false(
		unowned.get_dragging_object().press_at(Vector2(10.0, 10.0)),
		"pressing uncontrolled token refuses to arm drag"
	)

	# Return to offline before triggering local drag (avoids client->self RPC on offline peer 1)
	# while keeping unowned non-draggable (dragging_allowed = false) to verify group drag ignores it.
	NetworkManager._connection_state = NetworkManager.ConnectionState.OFFLINE
	controller.select_tokens([owned, unowned], false)
	assert_eq(controller.get_selected_tokens(), [owned] as Array[BoardToken])
	controller.begin_drag(owned.get_dragging_object())
	controller._target_ground_position = Vector3(3.0, 0.0, 3.0)
	controller._target_drag_position = Vector3(3.0, 0.0, 3.0)
	controller._has_target_position = true
	controller._update_follower_targets()
	controller.stop_drag()
	assert_almost_eq(owned.rigid_body.global_position.x, 3.0, 0.01)
	assert_almost_eq(unowned.rigid_body.global_position.x, p_unowned.x, 0.001, "enemy unmoved")
	assert_almost_eq(unowned.rigid_body.global_position.z, p_unowned.z, 0.001, "enemy unmoved")
	await wait_process_frames(1)


# =============================================================================
# HELPERS
# =============================================================================


func _pack_raw_init(payload: Dictionary) -> PackedByteArray:
	var raw := var_to_bytes(payload)
	var out := PackedByteArray()
	out.resize(InitiativeTracker.HEADER_BYTES)
	out.encode_u8(0, InitiativeTracker.FORMAT)
	out.encode_u8(1, InitiativeTracker.PACKET_KIND_FULL)
	out.encode_u32(2, raw.size())
	out.append_array(raw.compress(InitiativeTracker.COMPRESSION))
	return out
