class_name TokenContextMenu
extends AnimatedVisibilityContainer

## Context menu for board tokens
## Provides actions like dealing damage, healing, and toggling visibility

signal hp_adjustment_requested(amount: int)
signal max_hp_changed(new_max: int)
signal visibility_toggled
signal reset_transform_requested
signal control_requested(token: BoardToken)
signal control_revoked(token: BoardToken)
signal control_assign_requested(token: BoardToken)
signal menu_closed
signal remove_requested(token: BoardToken)
signal duplicate_requested(token: BoardToken)
signal rename_requested(token: BoardToken, new_name: String)
## An avatar token's owner (CONTROL) or the GM asks to edit its recipe in the builder.
signal edit_avatar_requested(token: BoardToken)
signal sightline_requested(token: BoardToken)
signal vision_changed(token: BoardToken, vision_radius_m: float, darkvision_radius_m: float)

var target_token: BoardToken = null
var _sightline_button: Button = null
var _vision_container: VBoxContainer = null
var _vision_input: SpinBox = null
var _darkvision_input: SpinBox = null

@onready var input_field: LineEdit = get_node(
	"MenuPanel/VBoxContainer/CustomDamageContainer/HPAdjustmentInput"
)
@onready
var heal_hurt_toggle: CheckButton = $MenuPanel/VBoxContainer/CustomDamageContainer/HealHurtToggle
@onready var max_hp_container: HBoxContainer = $MenuPanel/VBoxContainer/MaxHPContainer
@onready var max_hp_input: SpinBox = $MenuPanel/VBoxContainer/MaxHPContainer/MaxHPInput
@onready var request_control_button: Button = $MenuPanel/VBoxContainer/RequestControlButton
@onready var revoke_control_button: Button = $MenuPanel/VBoxContainer/RevokeControlButton
@onready var assign_control_button: Button = $MenuPanel/VBoxContainer/AssignControlButton
@onready var rename_container: HBoxContainer = %RenameContainer
@onready var rename_input: LineEdit = %RenameInput
@onready var duplicate_button: Button = %DuplicateButton
@onready var remove_button: Button = %RemoveButton
@onready var edit_avatar_button: Button = %EditAvatarButton


func _ready() -> void:
	# A small context menu: quick in (feedback band), quicker out, no overshoot (UI_TASTE M2)
	fade_in_duration = UiMotion.FEEDBACK_IN_S
	fade_out_duration = UiMotion.FEEDBACK_OUT_S
	scale_in_from = Vector2(0.92, 0.92)
	scale_out_to = Vector2(0.96, 0.96)
	trans_in_type = UiMotion.ARRIVE_TRANS
	trans_out_type = UiMotion.EXIT_TRANS
	_build_visibility_controls()
	super._ready()


func _build_visibility_controls() -> void:
	var vbox := get_node_or_null("MenuPanel/VBoxContainer") as VBoxContainer
	if vbox == null:
		return
	var insert_at := vbox.get_child_count() - 1
	var close_btn := vbox.get_node_or_null("CloseButton")
	if close_btn != null:
		insert_at = close_btn.get_index()

	_sightline_button = Button.new()
	_sightline_button.name = "CheckSightlineButton"
	_sightline_button.theme_type_variation = &"Secondary"
	_sightline_button.text = "Check Sightline"
	_sightline_button.tooltip_text = "Preview 3D line of sight and cover from this token"
	_sightline_button.pressed.connect(_on_check_sightline_pressed)
	vbox.add_child(_sightline_button)
	vbox.move_child(_sightline_button, insert_at)

	_vision_container = VBoxContainer.new()
	_vision_container.name = "VisionContainer"
	_vision_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vision_container.theme_type_variation = &"BoxContainerSnug"

	var vis_row := HBoxContainer.new()
	vis_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vis_lbl := Label.new()
	vis_lbl.text = "Vision (m)"
	vis_lbl.theme_type_variation = &"Body"
	vis_row.add_child(vis_lbl)
	_vision_input = SpinBox.new()
	_vision_input.name = "VisionRadiusInput"
	_vision_input.min_value = -1.0
	_vision_input.max_value = 100.0
	_vision_input.step = 1.0
	_vision_input.value = -1.0
	_vision_input.tooltip_text = "-1 uses table default, 0 = blind"
	_vision_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vis_row.add_child(_vision_input)
	_vision_container.add_child(vis_row)

	var dv_row := HBoxContainer.new()
	dv_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dv_lbl := Label.new()
	dv_lbl.text = "Darkvision (m)"
	dv_lbl.theme_type_variation = &"Body"
	dv_row.add_child(dv_lbl)
	_darkvision_input = SpinBox.new()
	_darkvision_input.name = "DarkvisionRadiusInput"
	_darkvision_input.min_value = 0.0
	_darkvision_input.max_value = 100.0
	_darkvision_input.step = 1.0
	_darkvision_input.value = 0.0
	_darkvision_input.tooltip_text = "Minimum vision reach override in meters"
	_darkvision_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dv_row.add_child(_darkvision_input)
	_vision_container.add_child(dv_row)

	var apply_vis := Button.new()
	apply_vis.name = "SetVisionButton"
	apply_vis.theme_type_variation = &"Secondary"
	apply_vis.text = "Set Vision"
	apply_vis.pressed.connect(_on_set_vision_pressed)
	_vision_container.add_child(apply_vis)

	vbox.add_child(_vision_container)
	vbox.move_child(_vision_container, insert_at + 1)


func open_for_token(token: BoardToken, at_position: Vector2) -> void:
	target_token = token
	_update_menu_content()
	# Only grab focus on input field if it's visible (DM-only)
	if input_field.visible:
		input_field.grab_focus()

	# Position menu and adjust to stay within viewport bounds
	await get_tree().process_frame  # Wait for size to be calculated
	if not is_instance_valid(self):
		return
	_position_menu_in_viewport(at_position)

	animate_in()


func _update_menu_content() -> void:
	if not target_token or not is_instance_valid(target_token):
		return

	var is_gm: bool = NetworkManager.has_gm_access()
	var is_networked: bool = NetworkManager.is_networked()
	var my_peer_id := NetPeers.local_id(multiplayer)

	# Title shows the token's current name
	var title_label = get_node_or_null("MenuPanel/VBoxContainer/TitleLabel")
	if title_label:
		title_label.text = target_token.token_name

	# Update visibility toggle button text
	var visibility_button = get_node_or_null("MenuPanel/VBoxContainer/ToggleVisibilityButton")
	if visibility_button:
		if target_token.is_visible_to_players:
			visibility_button.text = "Hide Token"
		else:
			visibility_button.text = "Show Token"
		# Only DM can toggle visibility
		visibility_button.visible = is_gm

	# Update health label — visible to DM and players with CONTROL permission
	var health_label = get_node_or_null("MenuPanel/VBoxContainer/HealthLabel")
	var separator1 = get_node_or_null("MenuPanel/VBoxContainer/HSeparator1")
	if health_label:
		var can_see_health: bool = is_gm
		if not can_see_health and is_networked and multiplayer.multiplayer_peer:
			can_see_health = (
				GameState
				. has_token_permission(
					target_token.network_id,
					my_peer_id,
					TokenPermissions.Permission.CONTROL,
				)
			)
		if not can_see_health and not is_networked:
			can_see_health = true
		health_label.visible = can_see_health
		if can_see_health:
			health_label.text = "HP: %d/%d" % [target_token.current_health, target_token.max_health]
	if separator1:
		separator1.visible = health_label.visible if health_label else true

	# Hide DM-only actions for players
	var damage_label = get_node_or_null("MenuPanel/VBoxContainer/DamageLabel")
	var damage_container = get_node_or_null("MenuPanel/VBoxContainer/CustomDamageContainer")
	var separator2 = get_node_or_null("MenuPanel/VBoxContainer/HSeparator2")
	var separator4 = get_node_or_null("MenuPanel/VBoxContainer/HSeparator4")
	var show_gm_actions = is_gm
	if damage_label:
		damage_label.visible = show_gm_actions
	if damage_container:
		damage_container.visible = show_gm_actions
	if max_hp_container:
		max_hp_container.visible = show_gm_actions
		if show_gm_actions and target_token:
			max_hp_input.value = target_token.max_health
	if separator2:
		separator2.visible = show_gm_actions
	if separator4:
		separator4.visible = show_gm_actions

	# Reset Transform button — visible for anyone with input authority
	var reset_transform_button = get_node_or_null("MenuPanel/VBoxContainer/ResetTransformButton")
	if reset_transform_button:
		var has_authority: bool = is_gm
		if not has_authority and is_networked and multiplayer.multiplayer_peer:
			has_authority = (
				GameState
				. has_token_permission(
					target_token.network_id,
					my_peer_id,
					TokenPermissions.Permission.CONTROL,
				)
			)
		reset_transform_button.visible = has_authority

	# Edit Avatar: an avatar token's owner (CONTROL) and the GM
	if edit_avatar_button:
		edit_avatar_button.visible = can_edit_avatar(target_token, is_gm, is_networked, my_peer_id)

	# Rename / Duplicate / Remove rows — GM only
	var separator7 = get_node_or_null("MenuPanel/VBoxContainer/HSeparator7")
	if separator7:
		separator7.visible = is_gm
	if rename_container:
		rename_container.visible = is_gm
		if is_gm:
			rename_input.text = target_token.token_name
	if duplicate_button:
		duplicate_button.visible = is_gm
	if remove_button:
		remove_button.visible = is_gm
	if _vision_container:
		_vision_container.visible = is_gm
		if is_gm:
			_vision_input.value = target_token.vision_radius_m
			_darkvision_input.value = target_token.darkvision_radius_m
	if _sightline_button:
		_sightline_button.visible = true

	# Permission buttons
	_update_permission_buttons(is_gm, is_networked, my_peer_id)


## Whether `token` is an avatar this peer may edit in the builder: the GM (or anyone in a
## single-player game) edits any avatar, a player only one they hold CONTROL on. Never
## while avatars are a dev feature (DevFeatures.avatars).
static func can_edit_avatar(
	token: BoardToken, is_gm: bool, is_networked: bool, my_peer_id: int
) -> bool:
	if not DevFeatures.avatars:
		return false
	if token == null or not is_instance_valid(token) or not token.is_avatar():
		return false
	if is_gm or not is_networked:
		return true
	return GameState.has_token_permission(
		token.network_id, my_peer_id, TokenPermissions.Permission.CONTROL
	)


## Update visibility of Request Control / Revoke Control buttons.
func _update_permission_buttons(is_gm: bool, is_networked: bool, my_peer_id: int) -> void:
	var separator_before = get_node_or_null("MenuPanel/VBoxContainer/HSeparator5")
	var separator_after = get_node_or_null("MenuPanel/VBoxContainer/HSeparator6")

	if not target_token or not is_instance_valid(target_token) or not is_networked:
		# No permission UI in single-player — hide buttons and extra separator
		if request_control_button:
			request_control_button.visible = false
		if revoke_control_button:
			revoke_control_button.visible = false
		if assign_control_button:
			assign_control_button.visible = false
		# HSeparator5 stays visible (original separator before Close)
		# HSeparator6 is hidden (no permission buttons between them)
		if separator_after:
			separator_after.visible = false
		return

	var has_control = GameState.has_token_permission(
		target_token.network_id, my_peer_id, TokenPermissions.Permission.CONTROL
	)

	# "Request Control" — shown for players who don't already control this token
	if request_control_button:
		request_control_button.visible = not is_gm and not has_control
		request_control_button.disabled = false
		request_control_button.text = "Request Control"

	# "Revoke Control" — shown for DM when any player has CONTROL on this token
	if revoke_control_button:
		var controlling_peers = GameState.get_peers_with_permission(
			target_token.network_id, TokenPermissions.Permission.CONTROL
		)
		if is_gm and not controlling_peers.is_empty():
			# Show who has control
			var players = NetworkManager.get_players()
			var names: Array[String] = []
			for pid in controlling_peers:
				names.append(players[pid].get("name", "Player") if players.has(pid) else "Player")
			revoke_control_button.text = "Revoke Control (%s)" % ", ".join(names)
			revoke_control_button.visible = true
		else:
			revoke_control_button.visible = false

	# "Assign Control" — shown for DM in networked games
	if assign_control_button:
		assign_control_button.visible = is_gm

	# Separators: when permission buttons are visible, show both separators
	# (one before buttons, one after). When hidden, keep only the original separator.
	var any_button_visible = (
		(request_control_button and request_control_button.visible)
		or (revoke_control_button and revoke_control_button.visible)
		or (assign_control_button and assign_control_button.visible)
	)
	if separator_before:
		separator_before.visible = true  # Always visible (original separator)
	if separator_after:
		separator_after.visible = any_button_visible


func _position_menu_in_viewport(cursor_position: Vector2) -> void:
	var menu_panel = get_node_or_null("MenuPanel")
	if not menu_panel:
		global_position = cursor_position
		return

	# Get viewport size
	var viewport_size = get_viewport().get_visible_rect().size
	var menu_size = menu_panel.size

	# Add small offset from cursor to avoid blocking it
	var offset = Vector2(10, 10)
	var target_position = cursor_position + offset

	# Check if menu would go off the right edge
	if target_position.x + menu_size.x > viewport_size.x:
		# Position to the left of cursor instead
		target_position.x = cursor_position.x - menu_size.x - offset.x

	# Check if menu would go off the bottom edge
	if target_position.y + menu_size.y > viewport_size.y:
		# Position above cursor instead
		target_position.y = cursor_position.y - menu_size.y - offset.y

	# Ensure menu doesn't go off the left edge
	if target_position.x < 0:
		target_position.x = 0

	# Ensure menu doesn't go off the top edge
	if target_position.y < 0:
		target_position.y = 0

	global_position = target_position


func _on_hp_adjustment_requested(input_amount: String = "") -> void:
	var amount: int = 0

	if input_amount == "":
		amount = int(input_field.text)
	else:
		amount = int(input_amount)

	if !heal_hurt_toggle.button_pressed:
		amount = -amount

	if amount != 0:
		input_field.clear()
		hp_adjustment_requested.emit(amount)
		_update_menu_content()
		# Brief flash on the health label to confirm the change
		_flash_health_label(amount > 0)
		close_menu()


func _on_set_max_hp_pressed() -> void:
	if target_token and is_instance_valid(target_token):
		var new_max: int = int(max_hp_input.value)
		if new_max > 0:
			max_hp_changed.emit(new_max)
			_update_menu_content()
			close_menu()


func _on_toggle_visibility_pressed() -> void:
	if target_token:
		visibility_toggled.emit()
		_update_menu_content()
		AudioManager.play(&"tick")


## Quick color flash on the health label after an HP change
func _flash_health_label(is_heal: bool) -> void:
	var health_label = get_node_or_null("MenuPanel/VBoxContainer/HealthLabel")
	if not health_label:
		return
	var color = Color(0.5, 0.9, 0.5) if is_heal else Color(0.9, 0.4, 0.4)
	health_label.add_theme_color_override("font_color", color)
	var tw = create_tween()
	tw.tween_interval(0.4)
	tw.tween_callback(func(): health_label.remove_theme_color_override("font_color"))


func _on_reset_transform_pressed() -> void:
	if target_token and is_instance_valid(target_token):
		reset_transform_requested.emit()
		AudioManager.play(&"tick")
		close_menu()


func _on_edit_avatar_button_pressed() -> void:
	if target_token and is_instance_valid(target_token):
		edit_avatar_requested.emit(target_token)
		AudioManager.play(&"tick")


func _on_duplicate_button_pressed() -> void:
	if target_token and is_instance_valid(target_token):
		duplicate_requested.emit(target_token)
		AudioManager.play(&"tick")


func _on_remove_button_pressed() -> void:
	if target_token and is_instance_valid(target_token):
		remove_requested.emit(target_token)
		AudioManager.play(&"tick")


## Also connected to RenameInput's text_submitted signal (Enter key), which
## passes the submitted text as an argument the Button's pressed signal does
## not provide -- mirrors _on_hp_adjustment_requested's optional-param pattern.
func _on_rename_button_pressed(_submitted_text: String = "") -> void:
	if target_token and is_instance_valid(target_token):
		rename_requested.emit(target_token, rename_input.text)
		AudioManager.play(&"tick")


func _on_request_control_pressed() -> void:
	if target_token and is_instance_valid(target_token):
		control_requested.emit(target_token)
		# Disable button to prevent duplicate requests
		if request_control_button:
			request_control_button.disabled = true
			request_control_button.text = "Waiting..."
		UIManager.show_info("Request sent. Waiting for the GM...")
		AudioManager.play(&"tick")
		close_menu()


func _on_revoke_control_pressed() -> void:
	if target_token and is_instance_valid(target_token):
		control_revoked.emit(target_token)
		AudioManager.play(&"tick")
		close_menu()


func _on_assign_control_pressed() -> void:
	if target_token and is_instance_valid(target_token):
		control_assign_requested.emit(target_token)
		AudioManager.play(&"tick")
		close_menu()


func _on_check_sightline_pressed() -> void:
	if target_token and is_instance_valid(target_token):
		sightline_requested.emit(target_token)
		AudioManager.play(&"tick")
		close_menu()


func _on_set_vision_pressed() -> void:
	if target_token and is_instance_valid(target_token):
		vision_changed.emit(
			target_token, float(_vision_input.value), float(_darkvision_input.value)
		)
		AudioManager.play(&"tick")
		close_menu()


func _on_close_button_pressed() -> void:
	close_menu()


func close_menu() -> void:
	menu_closed.emit()
	animate_out()


# Close menu when clicking outside or pressing Escape.
# Uses _input instead of _unhandled_input because full-screen Controls in the
# same CanvasLayer (e.g. LevelEditPanel) have mouse_filter STOP, which causes
# the GUI system to consume clicks before _unhandled_input fires.
func _input(event: InputEvent) -> void:
	if not visible or is_animating():
		return

	# Close on Escape key
	if event.is_action_pressed("ui_cancel"):
		close_menu()
		get_viewport().set_input_as_handled()
		return

	if event is InputEventMouseButton and event.pressed:
		# Check if click is outside the menu panel
		var menu_panel = get_node_or_null("MenuPanel")
		if menu_panel:
			var menu_rect = Rect2(menu_panel.global_position, menu_panel.size)
			if not menu_rect.has_point(event.position):
				close_menu()
				get_viewport().set_input_as_handled()
