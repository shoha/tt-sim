class_name VttHudController
extends Node

## Coordinates Live VTT HUD state (InitiativeTracker + DiceRoller), UI binding
## (VttInitiativeBar + VttDicePane), active-turn board highlights, late-joiner catch-up, and
## hardened bidirectional P2P sync.
##
## Sync transport (additive, zero VersionGate.PROTOCOL / NetworkGameSync changes):
##   - Host -> Clients: compact zstd packets over `broadcast_visual_settings`:
##       {"vtt_initiative": PackedByteArray}
##       {"vtt_dice": PackedByteArray}
##       {"vtt_dice_log": PackedByteArray} (public log catch-up on late_joiner_connected)
##   - Client -> Host (player dice rolls): self-contained `_rpc_client_dice_roll` on this Node
##     (fixed scene path `/root/.../GameMap/VttHudController`), per-peer rate-limited and strictly
##     validated by `DiceRoller.decode_roll_packet()` with authoritative roller-name stamping and
##     secret-flag stripping before Host re-broadcast.

signal initiative_view_updated(view: Dictionary)
signal dice_log_updated(entries: Array[Dictionary])
signal focus_token_requested(token: BoardToken)

const CLIENT_ROLL_MIN_INTERVAL_S := 0.2

var initiative: InitiativeTracker = InitiativeTracker.new()
var dice: DiceRoller = DiceRoller.new()
var board_dice_enabled: bool = true

var _game_map: GameMap = null
var _initiative_bar: VttInitiativeBar = null
var _dice_pane: VttDicePane = null
var _client_roll_times: Dictionary = {}  # peer_id -> last roll time (s)
var _visibility_controller: VisibilityController = null
var _last_broadcast_hidden_ids: Dictionary = {}
var _replaying_dice_log: bool = false


func _exit_tree() -> void:
	_disconnect_autoload_signals()
	_disconnect_visibility_signals()


## Wires this controller to `game_map` and connects autoload & model listeners.
func setup(game_map: GameMap) -> void:
	_game_map = game_map
	board_dice_enabled = UiPreferences.load_dice_3d_enabled()
	if not initiative.changed.is_connected(_on_initiative_changed):
		initiative.changed.connect(_on_initiative_changed)
	if not initiative.turn_changed.is_connected(_on_turn_changed):
		initiative.turn_changed.connect(_on_turn_changed)
	if not dice.roll_logged.is_connected(_on_dice_roll_logged):
		dice.roll_logged.connect(_on_dice_roll_logged)
	if not dice.log_cleared.is_connected(_on_dice_changed):
		dice.log_cleared.connect(_on_dice_changed)
	_connect_autoload_signals()
	_bind_visibility_controller()


## Attaches the Initiative ribbon UI and wires all user actions.
func attach_initiative_bar(bar: VttInitiativeBar) -> void:
	_initiative_bar = bar
	if bar == null:
		return
	if not bar.next_turn_requested.is_connected(_on_next_turn):
		bar.next_turn_requested.connect(_on_next_turn)
	if not bar.prev_turn_requested.is_connected(_on_prev_turn):
		bar.prev_turn_requested.connect(_on_prev_turn)
	if not bar.roll_all_requested.is_connected(_on_roll_all):
		bar.roll_all_requested.connect(_on_roll_all)
	if not bar.add_board_tokens_requested.is_connected(add_all_board_tokens):
		bar.add_board_tokens_requested.connect(add_all_board_tokens)
	if not bar.add_custom_entry_requested.is_connected(_on_add_custom_entry):
		bar.add_custom_entry_requested.connect(_on_add_custom_entry)
	if not bar.remove_entry_requested.is_connected(_on_remove_entry):
		bar.remove_entry_requested.connect(_on_remove_entry)
	if not bar.initiative_edited.is_connected(_on_initiative_edited):
		bar.initiative_edited.connect(_on_initiative_edited)
	if not bar.clear_requested.is_connected(_on_clear_initiative):
		bar.clear_requested.connect(_on_clear_initiative)
	if not bar.focus_token_requested.is_connected(_on_focus_token_id):
		bar.focus_token_requested.connect(_on_focus_token_id)
	refresh_ui()


## Attaches the Dice Roller pane UI and wires roll & clear requests.
func attach_dice_pane(pane: VttDicePane) -> void:
	_dice_pane = pane
	if pane == null:
		return
	if not pane.roll_requested.is_connected(_on_pane_roll_requested):
		pane.roll_requested.connect(_on_pane_roll_requested)
	if not pane.clear_log_requested.is_connected(_on_clear_dice_log):
		pane.clear_log_requested.connect(_on_clear_dice_log)
	if not pane.board_dice_toggled.is_connected(_on_board_dice_toggled):
		pane.board_dice_toggled.connect(_on_board_dice_toggled)
	pane.set_board_dice_enabled(board_dice_enabled)
	refresh_ui()


## Resets combat & roll state cleanly when the map unloads.
func on_map_clearing() -> void:
	initiative.clear()
	dice.clear_log()
	_client_roll_times.clear()
	_last_broadcast_hidden_ids.clear()
	_set_marker_active_turn("")
	if is_instance_valid(_initiative_bar):
		_initiative_bar.visible = false
	if is_instance_valid(_game_map) and is_instance_valid(_game_map.dice_tray):
		_game_map.dice_tray.clear()
	refresh_ui()


## Evaluates a dice expression locally, logs it, and broadcasts/sends over P2P (unless GM secret).
func roll_expression(
	expression: String, secret: bool = false, rng: RandomNumberGenerator = null
) -> Dictionary:
	var is_gm := NetworkManager.has_gm_access()
	var effective_secret := secret and is_gm
	var result := DiceRoller.roll(expression, _local_roller_name(), effective_secret, rng)
	if not bool(result.get("ok", false)):
		if is_instance_valid(_dice_pane):
			_dice_pane.show_error(String(result.get("error", "Invalid dice expression.")))
		return result
	if is_instance_valid(_dice_pane):
		_dice_pane.show_error("")
	dice.append_entry(result)
	if NetworkManager.is_networked() and not effective_secret:
		var packet := DiceRoller.encode_roll_packet(result)
		if NetworkManager.is_host():
			NetworkManager.game_sync.broadcast_visual_settings({"vtt_dice": packet})
		elif NetworkManager.is_client() and multiplayer.multiplayer_peer != null:
			_rpc_client_dice_roll.rpc_id(1, packet)
	return result


## Host: adds every live BoardToken currently on the board into the Initiative tracker.
func add_all_board_tokens() -> void:
	if not NetworkManager.has_gm_access() or not is_inside_tree():
		return
	for node in get_tree().get_nodes_in_group(BoardToken.GROUP_NAME):
		var token := node as BoardToken
		if token == null or not is_instance_valid(token) or token.is_queued_for_deletion():
			continue
		initiative.add_entry(
			token.network_id, token.token_name, 0, 0, not token.is_visible_to_players
		)
	broadcast_initiative()


## Encodes the Player-safe initiative packet (stripping both GM-hidden and FoW-unseen enemies).
func encode_initiative_for_players() -> PackedByteArray:
	return initiative.encode_sync(true, _player_hidden_token_ids())


## Host: encodes and broadcasts the Player-filtered initiative state to all clients.
func broadcast_initiative() -> void:
	if not NetworkManager.is_networked() or not NetworkManager.is_host():
		return
	var hidden_ids := _player_hidden_token_ids()
	_last_broadcast_hidden_ids = _hidden_combatant_ids(hidden_ids)
	var packet := initiative.encode_sync(true, hidden_ids)
	if not packet.is_empty():
		NetworkManager.game_sync.broadcast_visual_settings({"vtt_initiative": packet})


## Processes additive VTT keys inside `LevelPlayController._on_visual_settings_received()`.
## Returns true when any VTT sync key was handled.
func apply_visual_settings_sync(settings: Dictionary) -> bool:
	var handled := false
	if settings.has("vtt_initiative") and settings["vtt_initiative"] is PackedByteArray:
		handled = true
		if initiative.apply_sync_bytes(settings["vtt_initiative"] as PackedByteArray):
			if initiative.started and is_instance_valid(_initiative_bar):
				_initiative_bar.visible = true
	if settings.has("vtt_dice") and settings["vtt_dice"] is PackedByteArray:
		handled = true
		var decoded := DiceRoller.decode_roll_packet(settings["vtt_dice"] as PackedByteArray)
		if bool(decoded["ok"]):
			var entry: Dictionary = decoded["entry"]
			entry["secret"] = false
			dice.append_entry(entry)
		else:
			push_warning("VttHudController: refused dice packet: %s" % String(decoded["problem"]))
	if settings.has("vtt_dice_log") and settings["vtt_dice_log"] is PackedByteArray:
		handled = true
		var snap := DiceRoller.decode_log_snapshot(settings["vtt_dice_log"] as PackedByteArray)
		if bool(snap["ok"]):
			_replaying_dice_log = true
			for entry: Dictionary in snap["entries"]:
				dice.append_entry(entry)
			_replaying_dice_log = false
		else:
			push_warning("VttHudController: refused dice snapshot: %s" % String(snap["problem"]))
	return handled


## Host-side validation and relay of a client-submitted dice roll packet.
## Exposed publicly so unit tests can verify hostile packets, rate limiting, name-spoofing
## protection, and secret-flag stripping directly.
func handle_client_dice_roll(sender_id: int, bytes: PackedByteArray) -> bool:
	if not NetworkManager.is_host():
		return false
	var players := NetworkManager.get_players()
	if not players.has(sender_id):
		return false
	var now := Time.get_ticks_msec() / 1000.0
	var last := float(_client_roll_times.get(sender_id, -10.0))
	if now - last < CLIENT_ROLL_MIN_INTERVAL_S:
		return false
	_client_roll_times[sender_id] = now

	var decoded := DiceRoller.decode_roll_packet(bytes)
	if not bool(decoded["ok"]):
		push_warning(
			(
				"VttHudController: refused client %d dice roll: %s"
				% [sender_id, String(decoded["problem"])]
			)
		)
		return false
	var entry: Dictionary = decoded["entry"]
	entry["secret"] = false
	var player_info: Variant = players[sender_id]
	var auth_name := (
		String((player_info as Dictionary).get("name", "Player"))
		if player_info is Dictionary
		else "Player"
	)
	entry["roller"] = auth_name.strip_edges().substr(0, DiceRoller.MAX_ROLLER_NAME_LEN)
	if String(entry["roller"]).is_empty():
		entry["roller"] = "Player"

	if not dice.append_entry(entry):
		return false
	var out_bytes := DiceRoller.encode_roll_packet(entry)
	NetworkManager.game_sync.broadcast_visual_settings({"vtt_dice": out_bytes})
	return true


## Rebuilds both UI widgets and the on-board active-turn highlight for the current perspective.
func refresh_ui() -> void:
	var is_gm := _effective_gm_view()
	var hidden_ids := _fow_and_gm_hidden_token_ids()
	var view := initiative.visible_view(is_gm, hidden_ids)
	if is_instance_valid(_initiative_bar):
		_initiative_bar.render_view(view, is_gm)
	var active_idx := int(view.get("active_index", -1))
	var rows: Array = view.get("entries", [])
	var active_tid := ""
	if bool(view.get("started", false)) and active_idx >= 0 and active_idx < rows.size():
		active_tid = String((rows[active_idx] as Dictionary).get("token_id", ""))
	_set_marker_active_turn(active_tid)
	initiative_view_updated.emit(view)
	if is_instance_valid(_dice_pane):
		_dice_pane.set_gm(NetworkManager.has_gm_access())
		_dice_pane.render_log(dice.roll_history)
	dice_log_updated.emit(dice.roll_history.duplicate(true))


@rpc("any_peer", "reliable")
func _rpc_client_dice_roll(bytes: PackedByteArray) -> void:
	handle_client_dice_roll(multiplayer.get_remote_sender_id(), bytes)


# =============================================================================
# INTERNALS & SIGNAL HANDLERS
# =============================================================================


func _effective_gm_view() -> bool:
	if not NetworkManager.has_gm_access():
		return false
	if is_instance_valid(_visibility_controller) and _visibility_controller.preview_as_player:
		return false
	return true


func _fow_and_gm_hidden_token_ids() -> Dictionary:
	return _player_hidden_token_ids()


func _player_hidden_token_ids() -> Dictionary:
	var hidden := {}
	if not is_inside_tree():
		return hidden
	for node in get_tree().get_nodes_in_group(BoardToken.GROUP_NAME):
		var token := node as BoardToken
		if token == null or not is_instance_valid(token):
			continue
		if not token.is_visible_to_players or token.is_fow_unseen_by_players():
			hidden[token.network_id] = true
	return hidden


func _set_marker_active_turn(token_id: String) -> void:
	if not is_instance_valid(_game_map):
		return
	var cam_ctrl := _game_map.get_camera_controller()
	if cam_ctrl != null and is_instance_valid(cam_ctrl.markers):
		cam_ctrl.markers.active_turn_token_id = token_id


func _local_roller_name() -> String:
	var n := NetworkManager.get_player_name().strip_edges()
	return n if not n.is_empty() else "Player"


func _on_pane_roll_requested(expression: String, secret: bool) -> void:
	roll_expression(expression, secret)


func _on_clear_dice_log() -> void:
	dice.clear_log()


func _on_next_turn() -> void:
	if not NetworkManager.has_gm_access():
		return
	initiative.next_turn()
	broadcast_initiative()


func _on_prev_turn() -> void:
	if not NetworkManager.has_gm_access():
		return
	initiative.prev_turn()
	broadcast_initiative()


func _on_roll_all() -> void:
	if not NetworkManager.has_gm_access():
		return
	if initiative.entries.is_empty():
		add_all_board_tokens()
	initiative.roll_all()
	broadcast_initiative()


func _on_add_custom_entry(label: String, score: int) -> void:
	if not NetworkManager.has_gm_access():
		return
	initiative.add_entry("", label, score, 0, false)
	initiative.sort_desc()
	broadcast_initiative()


func _on_remove_entry(index: int) -> void:
	if not NetworkManager.has_gm_access():
		return
	if initiative.remove_entry(index):
		broadcast_initiative()


func _on_initiative_edited(index: int, score: int) -> void:
	if not NetworkManager.has_gm_access():
		return
	if initiative.set_entry_initiative(index, score):
		initiative.sort_desc()
		broadcast_initiative()


func _on_clear_initiative() -> void:
	if not NetworkManager.has_gm_access():
		return
	initiative.clear()
	broadcast_initiative()


func _on_focus_token_id(token_id: String) -> void:
	if token_id.is_empty() or not is_instance_valid(_game_map):
		return
	var lpc := _game_map.get_level_play_controller()
	if lpc == null:
		return
	var token := lpc.find_token_by_network_id(token_id)
	if token == null or not is_instance_valid(token):
		return
	if not _effective_gm_view() and (not token.is_visible_to_players or token.is_hidden_by_fow()):
		return
	_game_map.focus_camera_on(token.global_position)
	focus_token_requested.emit(token)


func _on_initiative_changed() -> void:
	refresh_ui()


func _on_turn_changed(_entry: Dictionary, _round: int) -> void:
	refresh_ui()


func _on_dice_changed(_arg: Variant = null) -> void:
	refresh_ui()


func _on_dice_roll_logged(entry: Dictionary) -> void:
	refresh_ui()
	_launch_board_dice(entry)


func _on_board_dice_toggled(enabled: bool) -> void:
	set_board_dice_enabled(enabled)


## Enables or disables 3D board dice launches (persisted in `UiPreferences`).
func set_board_dice_enabled(enabled: bool) -> void:
	board_dice_enabled = enabled
	UiPreferences.save_dice_3d_enabled(enabled)
	if is_instance_valid(_dice_pane):
		_dice_pane.set_board_dice_enabled(enabled)
	if not enabled and is_instance_valid(_game_map) and is_instance_valid(_game_map.dice_tray):
		_game_map.dice_tray.clear()


func _launch_board_dice(entry: Dictionary) -> void:
	if (
		_replaying_dice_log
		or bool(entry.get("secret", false))
		or not board_dice_enabled
		or not is_instance_valid(_game_map)
		or _game_map.authoring_mode
	):
		return
	var tray := _ensure_dice_tray()
	if tray == null:
		return
	var origin := Vector3.ZERO
	if is_instance_valid(_game_map.cameraholder_node):
		origin = _game_map.cameraholder_node.global_position
	tray.launch_roll_entry(entry, origin)


func _ensure_dice_tray() -> Dice3DTray:
	if not is_instance_valid(_game_map):
		return null
	if is_instance_valid(_game_map.dice_tray):
		return _game_map.dice_tray
	if not is_instance_valid(_game_map.world_viewport):
		return null
	var tray := Dice3DTray.new()
	_game_map.world_viewport.add_child(tray)
	tray.setup(_game_map)
	_game_map.dice_tray = tray
	return tray


func _on_late_joiner_connected(_peer_id: int) -> void:
	if not NetworkManager.is_networked() or not NetworkManager.is_host():
		return
	if initiative.started or not initiative.entries.is_empty():
		broadcast_initiative()
	var pub := dice.public_entries()
	if not pub.is_empty():
		var snap := DiceRoller.encode_log_snapshot(pub)
		if not snap.is_empty():
			NetworkManager.game_sync.broadcast_visual_settings({"vtt_dice_log": snap})


func _on_connection_changed(_old_s: int, new_s: int) -> void:
	if new_s == NetworkManager.ConnectionState.OFFLINE:
		_client_roll_times.clear()
	refresh_ui()


func _on_token_removed(network_id: String) -> void:
	if NetworkManager.has_gm_access() and initiative.remove_by_token_id(network_id):
		broadcast_initiative()


func _on_token_state_changed(
	network_id: String, property: String, _old_v: Variant, new_v: Variant
) -> void:
	if not NetworkManager.has_gm_access():
		return
	if property == "token_name" and initiative.rename_token(network_id, str(new_v)):
		broadcast_initiative()
	elif (
		property == "is_visible_to_players"
		and initiative.set_token_hidden(network_id, not bool(new_v))
	):
		broadcast_initiative()


func _hidden_combatant_ids(all_hidden: Dictionary) -> Dictionary:
	var out := {}
	for entry in initiative.entries:
		var tid := String(entry.get("token_id", ""))
		if not tid.is_empty() and bool(all_hidden.get(tid, false)):
			out[tid] = true
	return out


func _on_visibility_changed(_arg: Variant = null) -> void:
	refresh_ui()
	if (
		NetworkManager.is_networked()
		and NetworkManager.is_host()
		and (initiative.started or not initiative.entries.is_empty())
	):
		var hidden_combatants := _hidden_combatant_ids(_player_hidden_token_ids())
		if hidden_combatants != _last_broadcast_hidden_ids:
			broadcast_initiative()


func _bind_visibility_controller() -> void:
	_disconnect_visibility_signals()
	if not is_instance_valid(_game_map) or not is_instance_valid(_game_map.visibility_controller):
		return
	_visibility_controller = _game_map.visibility_controller
	if not _visibility_controller.fow_updated.is_connected(_on_visibility_changed):
		_visibility_controller.fow_updated.connect(_on_visibility_changed)
	if not _visibility_controller.preview_as_player_changed.is_connected(_on_visibility_changed):
		_visibility_controller.preview_as_player_changed.connect(_on_visibility_changed)


func _disconnect_visibility_signals() -> void:
	if is_instance_valid(_visibility_controller):
		if _visibility_controller.fow_updated.is_connected(_on_visibility_changed):
			_visibility_controller.fow_updated.disconnect(_on_visibility_changed)
		if _visibility_controller.preview_as_player_changed.is_connected(_on_visibility_changed):
			_visibility_controller.preview_as_player_changed.disconnect(_on_visibility_changed)
	_visibility_controller = null


func _connect_autoload_signals() -> void:
	for pair: Array in [
		[NetworkManager.late_joiner_connected, _on_late_joiner_connected],
		[NetworkManager.connection_state_changed, _on_connection_changed],
		[GameState.token_removed, _on_token_removed],
		[GameState.token_state_changed, _on_token_state_changed],
	]:
		var sig := pair[0] as Signal
		var cb := pair[1] as Callable
		if not sig.is_connected(cb):
			sig.connect(cb)


func _disconnect_autoload_signals() -> void:
	for pair: Array in [
		[NetworkManager.late_joiner_connected, _on_late_joiner_connected],
		[NetworkManager.connection_state_changed, _on_connection_changed],
		[GameState.token_removed, _on_token_removed],
		[GameState.token_state_changed, _on_token_state_changed],
	]:
		var sig := pair[0] as Signal
		var cb := pair[1] as Callable
		if sig.is_connected(cb):
			sig.disconnect(cb)
