class_name TokenContextMenuController
extends Node

## Manages the token right-click context menu for GameMap: instantiates the
## TokenContextMenu scene, wires its signals, and handles the HP adjustment,
## visibility toggle, transform reset, and control-permission requests it
## emits.
##
## Created as a child Node of GameMap in _ready() (mirrors the AssetManager
## facade/sub-component pattern). Reads _action_history off the injected
## GameMap reference at call time -- ownership of _action_history stays on
## GameMap since other sub-components also need it.

const MPFB2_CREATOR_PATH := "res://scenes/ui/mpfb2_character_creator.gd"

var _game_map: GameMap = null
var _context_menu = null  # TokenContextMenu - dynamically typed to avoid load order issues


## Wire this controller to its owning GameMap and instantiate the context menu.
func setup(game_map: GameMap) -> void:
	_game_map = game_map
	_setup_context_menu()


func _setup_context_menu() -> void:
	# Load and add the context menu to the UI layer
	var context_menu_scene = load("uid://bh84knb3smm3y")
	if context_menu_scene:
		_context_menu = context_menu_scene.instantiate()
		# Find the GameplayMenu canvas layer to add the menu to
		var menu_control = (
			_game_map.gameplay_menu.get_node_or_null("GameplayMenu")
			if _game_map.gameplay_menu
			else null
		)
		if menu_control:
			menu_control.add_child(_context_menu)
		else:
			# Fallback: add to the scene root if GameplayMenu not found
			_game_map.add_child(_context_menu)

		# Connect context menu signals
		_context_menu.hp_adjustment_requested.connect(_on_context_menu_hp_adjustment_requested)
		_context_menu.max_hp_changed.connect(_on_context_menu_max_hp_changed)
		_context_menu.visibility_toggled.connect(_on_context_menu_visibility_toggled)
		_context_menu.reset_transform_requested.connect(_on_context_menu_reset_transform)
		_context_menu.control_requested.connect(_on_context_menu_control_requested)
		_context_menu.control_revoked.connect(_on_context_menu_control_revoked)
		_context_menu.control_assign_requested.connect(_on_context_menu_control_assign_requested)
		_context_menu.remove_requested.connect(_on_context_menu_remove_requested)
		_context_menu.duplicate_requested.connect(_on_context_menu_duplicate_requested)
		_context_menu.rename_requested.connect(_on_context_menu_rename_requested)
		_context_menu.edit_avatar_requested.connect(_on_context_menu_edit_avatar_requested)
		_context_menu.sightline_requested.connect(_on_context_menu_sightline_requested)
		_context_menu.vision_changed.connect(_on_context_menu_vision_changed)
		_context_menu.status_effects_changed.connect(_on_context_menu_status_effects_changed)


## Open the context menu for a token at the given screen position.
## Called from GameMap's _on_token_context_menu_requested() forward, which
## LevelPlayController connects directly to each token's own
## context_menu_requested signal.
func open_for_token(token: BoardToken, menu_position: Vector2) -> void:
	if _context_menu:
		_context_menu.open_for_token(token, menu_position)


func _on_context_menu_hp_adjustment_requested(amount: int) -> void:
	if not _context_menu or not _context_menu.target_token:
		return
	var token: BoardToken = _context_menu.target_token
	if _game_map._action_history and NetworkManager.has_gm_access():
		(
			_game_map
			. _action_history
			. record_property_change(
				token.network_id,
				"current_health",
				token.current_health,
				clamp(token.current_health + amount, 0, token.max_health),
			)
		)
	if amount > 0:
		token.heal(amount)
	else:
		token.take_damage(amount)


func _on_context_menu_max_hp_changed(new_max: int) -> void:
	if not _context_menu or not _context_menu.target_token:
		return
	var token: BoardToken = _context_menu.target_token
	if _game_map._action_history and NetworkManager.has_gm_access():
		var was_full: bool = token.current_health == token.max_health
		var changes: Array[Dictionary] = []
		(
			changes
			. append(
				{
					"network_id": token.network_id,
					"property": "max_health",
					"old_value": token.max_health,
					"new_value": new_max,
					"description": "max HP %d -> %d" % [token.max_health, new_max],
				}
			)
		)
		if was_full and new_max != token.max_health:
			(
				changes
				. append(
					{
						"network_id": token.network_id,
						"property": "current_health",
						"old_value": token.current_health,
						"new_value": new_max,
						"description": "HP adjusted with max",
					}
				)
			)
		_game_map._action_history.record_compound_property_change(changes)
	token.set_max_health(new_max)


func _on_context_menu_visibility_toggled() -> void:
	if not _context_menu or not _context_menu.target_token:
		return
	var token: BoardToken = _context_menu.target_token
	if _game_map._action_history and NetworkManager.has_gm_access():
		(
			_game_map
			. _action_history
			. record_property_change(
				token.network_id,
				"is_visible_to_players",
				token.is_visible_to_players,
				not token.is_visible_to_players,
			)
		)
	token.toggle_visibility()


func _on_context_menu_reset_transform() -> void:
	if not _context_menu or not _context_menu.target_token:
		return
	var token: BoardToken = _context_menu.target_token
	if _game_map._action_history and NetworkManager.has_gm_access():
		var rigid_body := token.get_rigid_body()
		if rigid_body:
			(
				_game_map
				. _action_history
				. record_compound_property_change(
					(
						[
							{
								"network_id": token.network_id,
								"property": "rotation",
								"old_value": rigid_body.global_rotation,
								"new_value": Vector3.ZERO,
								"description": "reset transform",
							},
							{
								"network_id": token.network_id,
								"property": "scale",
								"old_value": rigid_body.scale,
								"new_value": Vector3.ONE,
								"description": "reset transform",
							},
						]
						as Array[Dictionary]
					)
				)
			)
	var controller := token.get_node_or_null("BoardTokenController") as BoardTokenController
	if controller:
		controller._reset_rotation_and_scale()


func _on_context_menu_control_requested(token: BoardToken) -> void:
	# Player requests CONTROL permission — send RPC to host
	if NetworkManager.is_client() and is_instance_valid(token):
		NetworkManager.permissions.request_token_permission(
			token.network_id, TokenPermissions.Permission.CONTROL
		)


func _on_context_menu_control_revoked(token: BoardToken) -> void:
	# DM revokes CONTROL permission for all players on this token
	if GameState.has_authority() and is_instance_valid(token):
		var controlling_peers = GameState.get_peers_with_permission(
			token.network_id, TokenPermissions.Permission.CONTROL
		)
		for peer_id in controlling_peers:
			GameState.revoke_token_permission(
				token.network_id, peer_id, TokenPermissions.Permission.CONTROL
			)
		# Players who are away lose it too: the session keeps grants by session id.
		NetworkManager.session.party.revoke_all(token.network_id)
		# Broadcast updated permissions
		if NetworkManager.is_host():
			NetworkManager.permissions.broadcast_token_permissions(
				TokenPermissions.to_dict(GameState.get_token_permissions())
			)
			UIManager.show_info("Token control revoked")


func _on_context_menu_control_assign_requested(token: BoardToken) -> void:
	# DM assigns CONTROL permission — show player selection popup
	if not GameState.has_authority() or not is_instance_valid(token):
		return

	var players = NetworkManager.get_players()
	if players.size() <= 1:
		UIManager.show_warning("No players connected")
		return

	var dialog_scene = load("res://scenes/ui/player_selection_dialog.tscn")
	var dialog = dialog_scene.instantiate()
	get_tree().root.add_child(dialog)

	# Exclude host (peer_id 1) from the list
	var exclude: Array[int] = [1]
	var token_name: String = ""
	var token_state = GameState.get_token_state(token.network_id)
	if token_state:
		token_name = token_state.token_name

	dialog.setup("Assign control: “%s”" % token_name, players, exclude)
	dialog.player_selected.connect(
		func(peer_id: int): _grant_token_control(token, peer_id),
		CONNECT_ONE_SHOT,
	)


func _grant_token_control(token: BoardToken, peer_id: int) -> void:
	if not is_instance_valid(token):
		return
	if not NetworkManager.get_players().has(peer_id):
		UIManager.show_warning("Player disconnected")
		return

	GameState.grant_token_permission(token.network_id, peer_id, TokenPermissions.Permission.CONTROL)

	if NetworkManager.is_host():
		# Broadcast updated permissions to all clients
		NetworkManager.permissions.broadcast_token_permissions(
			TokenPermissions.to_dict(GameState.get_token_permissions())
		)

		# Notify the assigned player
		NetworkManager.permissions.send_permission_response(
			peer_id, token.network_id, TokenPermissions.Permission.CONTROL, true
		)

		# Toast on host
		var token_state = GameState.get_token_state(token.network_id)
		var token_name: String = token_state.token_name if token_state else "token"
		var players = NetworkManager.get_players()
		var player_name: String = (
			players[peer_id].get("name", "Player") if players.has(peer_id) else "Player"
		)
		UIManager.show_success("%s can now control “%s”" % [player_name, token_name])


## Remove at once, no confirm (UI_TASTE I4: recovery is safe): the toast that reports the
## removal offers Undo, which brings this token back even after other actions (Ctrl+Z still
## undoes the latest).
func _on_context_menu_remove_requested(token: BoardToken) -> void:
	if not is_instance_valid(token):
		return
	if _context_menu:
		_context_menu.close_menu()
	_remove_token(token)


func _remove_token(token: BoardToken) -> void:
	if not is_instance_valid(token):
		return
	var removed_name: String = token.token_name
	# The TokenState has to be captured before the removal (it reads the live
	# token, which remove_token() untracks and animates away), but recorded only
	# once the removal actually happened: remove_token() returns false without
	# authority, and an undo entry for a token still on the board would re-create
	# a duplicate of it. Same reason the toast waits for the true return.
	var can_record: bool = _game_map._action_history != null and NetworkManager.has_gm_access()
	var token_state: TokenState = TokenState.from_board_token(token) if can_record else null
	var lpc := _game_map.get_level_play_controller()
	if not lpc or not lpc.remove_token(token):
		return
	var message := "Removed “%s”" % removed_name
	if token_state == null:
		UIManager.show_info(message)
		return
	var history: GameplayActionHistory = _game_map._action_history
	var entry := history.record_token_removal(token, token_state)
	UIManager.show_undo_toast(message, _undo_removal.bind(history, entry))


## The removal toast's Undo. A history freed with its table, or an entry already undone or
## cleared by a map change, leaves nothing to bring back.
## `history` is untyped so a freed one arrives as a value is_instance_valid can test.
static func _undo_removal(history: Variant, entry: Dictionary) -> void:
	if is_instance_valid(history):
		(history as GameplayActionHistory).undo_action(entry)


func _on_context_menu_duplicate_requested(token: BoardToken) -> void:
	if not is_instance_valid(token):
		return
	var lpc := _game_map.get_level_play_controller()
	if lpc:
		var copy := lpc.duplicate_token(token)
		if not copy:
			UIManager.show_warning("Could not duplicate token")
		# Recorded AFTER the spawn, unlike every other action here: the undo entry
		# needs the copy's network_id, which only exists once it has been created.
		elif _game_map._action_history and NetworkManager.has_gm_access():
			_game_map._action_history.record_token_spawn(copy.network_id, copy.token_name)
	if _context_menu:
		_context_menu.close_menu()


## "Edit Avatar": opens the matching creator on the token (MPFB2 character creator for
## engine "mpfb2" tokens, legacy AvatarBuilder for format-1 tokens), previewing every pick
## on the token itself and restoring the original on cancel; the confirmed edit commits here.
func _on_context_menu_edit_avatar_requested(token: BoardToken) -> void:
	if not is_instance_valid(token) or not token.is_avatar():
		return
	# Closed first, as for Remove: the menu's click-outside handler would otherwise
	# swallow the first click on the builder.
	if _context_menu:
		_context_menu.close_menu()
	if AvatarTokenFactory.is_mpfb2(token.avatar_recipe):
		var creator_script: Variant = load(MPFB2_CREATOR_PATH)
		var creator: Node = creator_script.open_for_token(get_tree().root, token)
		creator.edit_confirmed.connect(_on_avatar_edit_confirmed)
		return
	var builder := AvatarBuilder.open_for_token(get_tree().root, token)
	builder.edit_confirmed.connect(_on_avatar_edit_confirmed)


## Commits a builder edit: with authority, one undo entry (the recipe, and the name when
## it changed) and the synced change (LevelPlayController.set_avatar_recipe); a client
## sends the edit to the host, which checks CONTROL and applies it
## (NetworkTokenSync._on_client_avatar_recipe_received).
func _on_avatar_edit_confirmed(
	token: BoardToken,
	original: Dictionary,
	recipe: Dictionary,
	original_name: String,
	token_name: String,
) -> void:
	if not is_instance_valid(token):
		return
	var was_renamed := not token_name.is_empty() and token_name != original_name
	if not GameState.has_authority():
		NetworkManager.permissions.send_avatar_recipe(
			token.network_id, recipe, token_name if was_renamed else ""
		)
		return
	var lpc := _game_map.get_level_play_controller()
	if not lpc:
		return
	if _game_map._action_history and NetworkManager.has_gm_access():
		var changes := AvatarBuilder.undo_changes(
			token.network_id, original, recipe, original_name, token_name
		)
		if not changes.is_empty():
			_game_map._action_history.record_compound_property_change(changes)
	lpc.set_avatar_recipe(token, recipe)
	if was_renamed:
		lpc.rename_token(token, token_name)


func _on_context_menu_rename_requested(token: BoardToken, new_name: String) -> void:
	if not is_instance_valid(token):
		return
	var trimmed_name: String = new_name.strip_edges()
	if trimmed_name.is_empty() or trimmed_name == token.token_name:
		return
	if _game_map._action_history and NetworkManager.has_gm_access():
		_game_map._action_history.record_property_change(
			token.network_id, "token_name", token.token_name, trimmed_name
		)
	var lpc := _game_map.get_level_play_controller()
	if lpc:
		lpc.rename_token(token, trimmed_name)
	if _context_menu:
		_context_menu.close_menu()


func _on_context_menu_sightline_requested(token: BoardToken) -> void:
	if not is_instance_valid(token) or _game_map == null:
		return
	var los := _game_map.los_preview
	if los != null:
		los.activate(token)


func _on_context_menu_vision_changed(
	token: BoardToken, vision_radius_m: float, darkvision_radius_m: float
) -> void:
	if not is_instance_valid(token) or not NetworkManager.has_gm_access():
		return
	token.set_vision_radius(vision_radius_m)
	token.set_darkvision_radius(darkvision_radius_m)


func _on_context_menu_status_effects_changed(token: BoardToken, effects: Array[String]) -> void:
	if not is_instance_valid(token) or not NetworkManager.has_gm_access():
		return
	var old_effects := token.status_effects.duplicate()
	var next_effects := TokenStatus.normalize_list(effects)
	if old_effects == next_effects:
		return
	if _game_map._action_history:
		_game_map._action_history.record_property_change(
			token.network_id, "status_effects", old_effects, next_effects
		)
	token.set_status_effects(next_effects)
