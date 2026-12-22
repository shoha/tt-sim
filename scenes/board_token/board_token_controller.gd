class_name BoardTokenController
extends Node

## Handles user interaction and visual manipulation for tokens
## Manages rotation, scaling, and selection input
## Keeps interaction logic separate from entity data and drag mechanics
##
## This component bridges user input with the token's visual representation
## It operates on the RigidBody3D and coordinates with DraggableToken
##
## Responsibilities:
## - Mouse hover detection (+ cursor feedback)
## - Rotation input (middle mouse drag, 45-degree snapping)
## - Scaling input (middle mouse + shift drag)
## - Reset transformations (middle mouse double-click)
## - Token selection (left click)
## - Context menu (right click)
##
## Network Considerations:
## - All mutating input is gated by _has_input_authority()
## - The host (GameState.has_authority()) always has it; a client has it only with the CONTROL
##   token permission, and not at all without a multiplayer peer

signal context_menu_requested(token: BoardToken, position: Vector2)
signal focus_requested(position: Vector3)  # Double-click to center camera on token

const ROTATION_SNAP_DEGREES: float = 45.0  # Rotation snaps to this increment
const ROTATION_INPUT_THRESHOLD: float = 60.0  # Accumulated pixel distance before each rotation snap
const ROTATION_TWEEN_DURATION: float = 0.1  # Duration of rotation snap animation
const SCALE_SNAP_INCREMENT: float = 0.25  # Scale snaps by this amount per step
const SCALE_INPUT_THRESHOLD: float = 60.0  # Accumulated pixel distance before each scale snap
const SCALE_TWEEN_DURATION: float = 0.1  # Duration of scale snap animation
const SCALE_MIN: float = 0.1
const SCALE_MAX: float = 10.0

@export var rigid_body: RigidBody3D
@export var draggable_token: DraggableToken
@export var animation_tree: AnimationTree

var _rotating: bool = false
var _scaling: bool = false
var _mouse_over: bool = false
var _transform_update_timer: float = 0.0

# Rotation snapping state
var _rotation_accumulator: float = 0.0
var _rotation_tween: Tween = null

# Scale snapping state
var _scale_accumulator: float = 0.0
var _scale_tween: Tween = null

# R+LMB alternative rotate/scale state
var _r_key_rotating: bool = false
var _r_key_scaling: bool = false


## Check if this client has authority to manipulate this token.
## In single-player mode, always returns true.
## In networked games, the host always has authority.
## Players have authority if they've been granted CONTROL permission for this token.
## @return: true if input should be processed, false to ignore
func _has_input_authority() -> bool:
	if GameState.has_authority():
		return true
	# Guard against missing multiplayer peer (can happen during reconnection / disconnect)
	if not multiplayer.multiplayer_peer:
		return false
	var board_token = get_parent() as BoardToken
	if board_token:
		return GameState.has_token_permission(
			board_token.network_id, multiplayer.get_unique_id(), TokenPermissions.Permission.CONTROL
		)
	return false


func _ready() -> void:
	# Out of the viewport's input dispatch until the pointer is over the token (wants_input)
	_refresh_input()
	if not rigid_body:
		push_warning("BoardTokenController: No RigidBody3D assigned.")
		return

	# Connect to mouse events
	rigid_body.connect("mouse_entered", _on_mouse_entered)
	rigid_body.connect("mouse_exited", _on_mouse_exited)

	# Only process when actively scaling or rotating
	set_process(false)


## Whether this controller has a use for an unhandled input event right now. Every branch of
## _unhandled_input acts only while the pointer is over the token or a rotate or scale gesture
## runs, so the others stay out of the viewport's dispatch: with every controller in it, each
## event would visit every token (0.42 us a token per mouse motion and 1.9 us per click, measured
## at 500 tokens); this way it visits the hovered one and any mid-gesture.
func wants_input() -> bool:
	return _mouse_over or _rotating or _scaling or _r_key_rotating or _r_key_scaling


## Puts the controller in or out of the unhandled input dispatch as wants_input says; called
## wherever the hover or a gesture's state changes.
func _refresh_input() -> void:
	set_process_unhandled_input(wants_input())


func _notification(what: int) -> void:
	# When the mouse leaves the game window, Godot's physics picking may not
	# fire mouse_exited on the RigidBody3D. This can cause rapid re-entry
	# cycles at the window boundary, repeatedly triggering the hover sound.
	# Force-clear hover state here to prevent that.
	if what == NOTIFICATION_WM_MOUSE_EXIT:
		if _mouse_over:
			_on_mouse_exited()


func _on_mouse_entered() -> void:
	_mouse_over = true
	_refresh_input()
	# Show hover highlight
	var board_token = get_parent() as BoardToken
	if board_token:
		board_token.add_highlight()
	# Cursor: show pointing hand when hovering (not during drag)
	if not draggable_token or not draggable_token.is_being_dragged():
		Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND)
	# Sound: the manifest's cooldown keeps a sweep across several tokens to one chirp
	if wants_hover_sound():
		AudioManager.play(&"token_hover")


## True when hovering this token should chirp: only a token the local player can pick up
## right now (DraggableToken.dragging_allowed is false for tokens without CONTROL
## permission and while another peer holds the drag lock), so the chirp says "you can
## move this" rather than "the mouse crossed something".
func wants_hover_sound() -> bool:
	return draggable_token != null and draggable_token.dragging_allowed


func _on_mouse_exited() -> void:
	_mouse_over = false
	# A gesture that runs on keeps the controller in until its release arrives
	_refresh_input()
	# Hide hover highlight
	var board_token = get_parent() as BoardToken
	if board_token:
		board_token.remove_highlight()
	# Cursor: restore to arrow (only if not currently dragging)
	if not draggable_token or not draggable_token.is_being_dragged():
		Input.set_default_cursor_shape(Input.CURSOR_ARROW)


func _unhandled_input(event: InputEvent) -> void:
	if not rigid_body:
		return

	# Double-click left mouse to focus camera on this token (any player, no authority needed)
	if (
		event is InputEventMouseButton
		and event.button_index == MOUSE_BUTTON_LEFT
		and event.double_click
		and _mouse_over
	):
		focus_requested.emit(rigid_body.global_position)
		return

	# Mouse motion only drives an already-active rotate/scale gesture -- authority was
	# already confirmed by the button press that started the gesture (see the MMB/R+LMB
	# branches below), so handle it here and return before the authority lookup, which
	# otherwise ran on every single mouse-motion event even though motion never needs a
	# fresh permission check. Mouse-motion events fire far more often than button presses.
	if event is InputEventMouseMotion:
		if _rotating:
			_handle_rotation(event)
		elif _scaling:
			_handle_scaling(event)
		return

	# Everything below only ever acts on an InputEventMouseButton; return before the
	# authority lookup for anything else (unrelated keys, etc.) instead of paying for a
	# permission check that no branch here would use. This early return is safe only while
	# rotate_model and the other gated actions below stay mouse-bound (MMB drag, R+LMB,
	# right-click context menu) -- a keyboard rebind of any of them would need this gate
	# widened to check for the relevant InputEventKey too.
	if not (event is InputEventMouseButton):
		return

	# Gate all mutating input behind authority check
	# Context menu is allowed for all (read-only viewing), but actions within may be gated
	if not _has_input_authority():
		# Still allow context menu for viewing token info (actions inside will be gated)
		if (
			event is InputEventMouseButton
			and event.button_index == MOUSE_BUTTON_RIGHT
			and event.pressed
			and _mouse_over
		):
			var board_token = get_parent() as BoardToken
			if board_token:
				context_menu_requested.emit(board_token, event.position)
		return

	# Handle right-click for context menu
	if (
		event is InputEventMouseButton
		and event.button_index == MOUSE_BUTTON_RIGHT
		and event.pressed
		and _mouse_over
	):
		var board_token = get_parent() as BoardToken
		if board_token:
			context_menu_requested.emit(board_token, event.position)
		return

	# Check for double-click on middle mouse button to reset rotation and scale
	if (
		event is InputEventMouseButton
		and event.double_click
		and event.is_action_pressed("rotate_model")
		and _mouse_over
	):
		InputProfile.notify_middle_click()
		_reset_rotation_and_scale()
		return

	# --- MMB rotate/scale (original binding) ---
	if event.is_action_pressed("rotate_model") and _mouse_over:
		InputProfile.notify_middle_click()
		# Check if shift is held to determine scaling vs rotation
		if Input.is_key_pressed(KEY_SHIFT):
			_scaling = true
			_scale_accumulator = 0.0
		else:
			_rotating = true
			_rotation_accumulator = 0.0
		set_process(true)
		return

	if event.is_action_released("rotate_model"):
		if _rotating or _scaling:
			_finalize_rotate_scale()
			return

	# --- R+double-click LMB to reset rotation and scale (alternative binding) ---
	if (
		event is InputEventMouseButton
		and event.button_index == MOUSE_BUTTON_LEFT
		and event.double_click
		and _mouse_over
		and Input.is_key_pressed(KEY_R)
	):
		_reset_rotation_and_scale()
		get_viewport().set_input_as_handled()
		return

	# --- R+LMB rotate/scale (alternative binding) ---
	if (
		event is InputEventMouseButton
		and event.button_index == MOUSE_BUTTON_LEFT
		and event.pressed
		and _mouse_over
		and Input.is_key_pressed(KEY_R)
	):
		if Input.is_key_pressed(KEY_SHIFT):
			_r_key_scaling = true
			_scaling = true
			_scale_accumulator = 0.0
		else:
			_r_key_rotating = true
			_rotating = true
			_rotation_accumulator = 0.0
		set_process(true)
		get_viewport().set_input_as_handled()
		return

	if (
		event is InputEventMouseButton
		and event.button_index == MOUSE_BUTTON_LEFT
		and not event.pressed
		and (_r_key_rotating or _r_key_scaling)
	):
		_r_key_rotating = false
		_r_key_scaling = false
		_finalize_rotate_scale()
		get_viewport().set_input_as_handled()
		return


## Shared finalize logic for ending a rotate/scale gesture (MMB or R+LMB).
func _finalize_rotate_scale() -> void:
	var was_rotating := _rotating
	var was_scaling := _scaling
	_rotating = false
	_scaling = false
	_rotation_accumulator = 0.0
	_scale_accumulator = 0.0
	set_process(false)
	_refresh_input()

	# Emit signal for network sync when rotation/scale changes complete
	var board_token := get_parent() as BoardToken
	if board_token and (was_rotating or was_scaling):
		board_token.transform_changed.emit()


## Handle rotation input with 45-degree snapping.
## Accumulates mouse velocity until a threshold is reached, then snaps to the next increment
## with a smooth tween animation.
func _handle_rotation(event: InputEventMouseMotion) -> void:
	_rotation_accumulator += event.relative.x

	if abs(_rotation_accumulator) >= ROTATION_INPUT_THRESHOLD:
		var direction = sign(_rotation_accumulator)
		_rotation_accumulator = 0.0

		var snap_radians = deg_to_rad(ROTATION_SNAP_DEGREES)
		var current_y = rigid_body.rotation.y
		var target_y = current_y + snap_radians * direction

		# Snap to nearest multiple of the snap angle
		target_y = round(target_y / snap_radians) * snap_radians

		# Smoothly animate to the snapped rotation
		if _rotation_tween and _rotation_tween.is_valid():
			_rotation_tween.kill()
		_notify_visuals_yaw_snap(target_y - current_y)
		_rotation_tween = create_tween()
		(
			_rotation_tween
			. tween_property(rigid_body, "rotation:y", target_y, ROTATION_TWEEN_DURATION)
			. set_trans(Tween.TRANS_CUBIC)
			. set_ease(Tween.EASE_OUT)
		)


## Handle scaling input with increment snapping.
## Accumulates mouse Y movement until a threshold is reached, then snaps to the next scale
## increment with a smooth tween animation. Mouse up = scale up, mouse down = scale down.
func _handle_scaling(event: InputEventMouseMotion) -> void:
	# Negative so mouse-up = scale-up
	_scale_accumulator -= event.relative.y

	if abs(_scale_accumulator) >= SCALE_INPUT_THRESHOLD:
		var direction = sign(_scale_accumulator)
		_scale_accumulator = 0.0

		var current_scale_val = rigid_body.scale.x
		var target_scale_val = current_scale_val + SCALE_SNAP_INCREMENT * direction

		# Snap to nearest multiple of the snap increment
		target_scale_val = snapped(target_scale_val, SCALE_SNAP_INCREMENT)
		target_scale_val = clampf(target_scale_val, SCALE_MIN, SCALE_MAX)

		var target_scale = Vector3.ONE * target_scale_val

		# Adjust position so the bottom stays grounded
		_adjust_position_for_scale(rigid_body.scale, target_scale)

		# Smoothly animate to the snapped scale
		if _scale_tween and _scale_tween.is_valid():
			_scale_tween.kill()
		_scale_tween = create_tween()
		(
			_scale_tween
			. tween_property(rigid_body, "scale", target_scale, SCALE_TWEEN_DURATION)
			. set_trans(Tween.TRANS_CUBIC)
			. set_ease(Tween.EASE_OUT)
		)
		_scale_tween.tween_callback(
			func() -> void:
				if draggable_token:
					draggable_token.update_height_offset()
		)


func _adjust_position_for_scale(old_scale: Vector3, new_scale: Vector3) -> void:
	# Get the collision shape to determine the object's height
	var collision_shape_node: CollisionShape3D = rigid_body.get_node_or_null("CollisionShape3D")
	if collision_shape_node and collision_shape_node.shape:
		var aabb: AABB = collision_shape_node.shape.get_debug_mesh().get_aabb()
		# Calculate the bottom position in local space
		var local_bottom_y = collision_shape_node.position.y + aabb.position.y
		# Calculate how much the bottom moves when scaling from center
		var bottom_offset_old = local_bottom_y * old_scale.y
		var bottom_offset_new = local_bottom_y * new_scale.y
		# Adjust position to compensate
		rigid_body.position.y += (bottom_offset_old - bottom_offset_new)


func _reset_rotation_and_scale() -> void:
	# Store the old scale to calculate position adjustment
	var old_scale = rigid_body.scale

	# Animate rotation reset
	if _rotation_tween and _rotation_tween.is_valid():
		_rotation_tween.kill()
	_notify_visuals_yaw_snap(-rigid_body.rotation.y)
	_rotation_tween = create_tween()
	(
		_rotation_tween
		. tween_property(rigid_body, "rotation", Vector3.ZERO, ROTATION_TWEEN_DURATION * 2.0)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)

	# Calculate position adjustment to keep bottom fixed when resetting scale
	_adjust_position_for_scale(old_scale, Vector3.ONE)

	# Reset scale to default
	rigid_body.scale = Vector3.ONE

	# Recompute the height offset
	if draggable_token:
		draggable_token.update_height_offset()

	# Emit signal for network sync
	var board_token = get_parent() as BoardToken
	if board_token:
		board_token.transform_changed.emit()


## Duck-typed notification so articulated views (e.g. Mpfb2TokenView) keep TokenAnimationLod
## at full rate during a 45-degree snap without pulling MPFB2 scripts into the boot graph.
func _notify_visuals_yaw_snap(delta_rad: float) -> void:
	if rigid_body == null or absf(delta_rad) < 0.001:
		return
	for child in rigid_body.get_children():
		if child.has_method(&"on_yaw_snap_started"):
			child.call(&"on_yaw_snap_started", delta_rad)


func _process(delta: float) -> void:
	# Emit throttled transform updates during rotation/scaling for network sync
	if _rotating or _scaling:
		_transform_update_timer += delta
		if _transform_update_timer >= Constants.NETWORK_TRANSFORM_UPDATE_INTERVAL:
			_transform_update_timer = 0.0
			# _unhandled_input()'s mouse-motion branch does not re-check authority per
			# event (it runs ahead of the authority gate so a permission lookup isn't paid
			# on every motion frame -- see the comment there), so this throttled tick is
			# the one place that confirms the gesture is authorized. If CONTROL was
			# revoked mid-gesture, end it here instead of continuing to rotate/scale and
			# broadcast indefinitely.
			if not _has_input_authority():
				_finalize_rotate_scale()
				return
			var board_token = get_parent() as BoardToken
			if board_token:
				board_token.transform_updated.emit()
