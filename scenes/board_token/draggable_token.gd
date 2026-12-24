@tool

class_name DraggableToken
extends Draggable3D

## Adds drag-and-drop functionality to a token's RigidBody3D
## Handles visual feedback during dragging (drop indicators, lean effects, settle animations)
## It holds no game entity data. It depends on the UIManager (input hints), the AudioManager
## (pickup and drop sounds) and the NetworkManager (drag locks and synced movement).
##
## Expected hierarchy:
## DraggableToken (this)
## └── RigidBody3D
##     ├── CollisionShape3D (required)
##     └── Visual nodes (MeshInstance3D, etc.)

const PICKUP_HEIGHT: float = 0.25  # How much to raise the token while dragging
const INERTIA_LEAN_STRENGTH: float = 0.3  # How much the token leans from drag velocity (in radians)
const ARTICULATED_MAX_LEAN_RAD: float = 0.075  # Subtle plinth tilt when visual owns skeletal spring
const LEAN_SMOOTHING: float = 8.0  # How quickly the lean adjusts to velocity changes
const SETTLE_DURATION: float = 0.3  # Duration of the settle-to-ground animation when dropped
const PICKUP_SPRING_DURATION: float = 0.15  # Duration of the spring-up animation on pickup
const SCALE_PUNCH_AMOUNT: float = 1.05  # Scale multiplier for the pickup punch effect
const DRAG_SCALE_AMOUNT: float = 1.08  # Sustained scale-up while dragging for "lifted" feel
const TERRAIN_COLLISION_LAYER: int = 1  # Physics layer for terrain/board surfaces

# Network interpolation tuning
const NETWORK_INTERPOLATION_SPEED: float = 15.0
const NETWORK_INTERPOLATION_TIMEOUT: float = 0.3  # Stop interpolating if no updates for this long
const NETWORK_SYNC_POSITION_THRESHOLD: float = 0.05  # Skip interpolation if within this distance
const NETWORK_SYNC_ROTATION_THRESHOLD: float = 0.02  # Skip interpolation if rotation is close (rad)
const NETWORK_SYNC_SCALE_THRESHOLD: float = 0.01  # Skip interpolation if scale within this

@export var rigid_body: RigidBody3D
@export var collision_shape: CollisionShape3D

## When false, left-click will not initiate a drag (hover & right-click still work).
## Set by BoardToken.set_interactive() to prevent unauthorized dragging.
var dragging_allowed: bool = true

## Landing, sink, bob, draft and the submerged cue (see TokenWater).
var water: TokenWater = TokenWater.new(self)

var _base_height_offset: float = 0.0
var _last_drag_position: Vector3 = Vector3.ZERO
var _drag_velocity: Vector3 = Vector3.ZERO
var _target_lean_rotation: Basis = Basis.IDENTITY
var _visual_children: Array[Node3D] = []
var _drop_indicator: DropIndicatorRenderer
var _is_currently_dragging: bool = false
var _is_settling: bool = false  # True during settle/cancel animation
## The base row's caption on the Scroll key before the drag relabeled it Height ("" for none).
var _scroll_caption: String = ""
## Whether the drag's keys are in the hint bar now (_add_drag_hints, _remove_drag_hints).
var _drag_hints_on: bool = false
var _drag_start_position: Vector3 = Vector3.ZERO  # Position when drag started (for cancel/undo)
var _drag_end_position: Vector3 = Vector3.ZERO  # Resolved landing position on drop (for undo)
var _transform_update_timer: float = 0.0
var _last_drop_height: float = 0.0  # Stored during settle for token_landed signal
var _is_cancel_settle: bool = false  # True when settling back to start after cancel (skip effects)

# Tweens
var _pickup_tween: Tween = null
var _settle_tween: Tween = null
var _lean_reset_tween: Tween = null

# Network interpolation state
var _network_interpolating: bool = false
var _network_target_position: Vector3 = Vector3.ZERO
var _network_target_rotation: Vector3 = Vector3.ZERO
var _network_target_scale: Vector3 = Vector3.ONE
var _network_interpolation_timeout: float = 0.0


func _ready() -> void:
	if !rigid_body:
		rigid_body = get_parent().find_child("RigidBody3D", true, false)

		if not rigid_body:
			push_error("DraggableToken: No RigidBody3D found in parent.")
			return

	if !collision_shape:
		collision_shape = rigid_body.find_child("CollisionShape3D", true, false)

		if not collision_shape:
			push_error("DraggableToken: No CollisionShape3D found in parent.")
			return

	update_height_offset()

	set_process(false)

	# Only set up dragging signals and indicators during gameplay
	if not Engine.is_editor_hint():
		collect_visual_children()
		_setup_drop_indicator()
		water.setup_marker()

		dragging_started.connect(_on_dragging_started)
		dragging_stopped.connect(_on_dragging_stopped)
		dragging_canceled.connect(_on_dragging_canceled)
		refresh_resting_elevation.call_deferred()

	super()


## Override base class press to gate drag initiation on dragging_allowed. The base class hands
## a left press (on the body, or on the token's map pin) to the DragController, which starts a
## drag. We suppress that when dragging is disallowed.
func press_at(screen_position: Vector2) -> bool:
	if not dragging_allowed:
		return false
	# Suppress drag when R is held — R+LMB is used for rotate/scale
	if Input.is_key_pressed(KEY_R):
		return false
	return super(screen_position)


func _setup_drop_indicator() -> void:
	_drop_indicator = DropIndicatorRenderer.new()
	_drop_indicator.exclude_body = rigid_body
	if collision_shape:
		_drop_indicator.set_token_footprint(collision_shape)
	add_child(_drop_indicator)


func collect_visual_children() -> void:
	_visual_children.clear()
	for child in rigid_body.get_children():
		if child is Node3D and not child is CollisionShape3D and not child is SubmergedMarker:
			_visual_children.append(child)


## Public method to update height offset based on bounding box
## Should be called when the token's scale or collision shape changes
func update_height_offset() -> void:
	if Engine.is_editor_hint():
		return

	if not collision_shape or not collision_shape.shape:
		return

	var aabb: AABB = collision_shape.shape.get_debug_mesh().get_aabb()

	var scaled_aabb_position = aabb.position * rigid_body.scale
	var scaled_aabb_size = aabb.size * rigid_body.scale
	var scaled_collision_position = collision_shape.position * rigid_body.scale

	var shape_top = scaled_collision_position.y + scaled_aabb_position.y + scaled_aabb_size.y

	_base_height_offset = shape_top / 2
	height_offset = shape_top / 2

	water.refresh_marker()


## Get the visual children (non-collision nodes) of the rigid body
## Useful for external components that need to manipulate visuals
func get_visual_children() -> Array[Node3D]:
	return _visual_children


## Starting position captured when the most recent drag began (for cancel and undo).
func get_drag_start_position() -> Vector3:
	return _drag_start_position


## Resolved landing position computed when the most recent drag stopped (for undo).
func get_drag_end_position() -> Vector3:
	return _drag_end_position


## Whether this token is currently being interacted with (dragging or settling)
func is_being_dragged() -> bool:
	return _is_currently_dragging or _is_settling


## Whether this token is currently interpolating toward a network target
## (i.e., another peer is moving it and the visual is still catching up).
func is_network_interpolating() -> bool:
	return _network_interpolating


# -------------------------------------------------------------------------
# Drag Lifecycle
# -------------------------------------------------------------------------


func _exit_tree() -> void:
	water.stop()

	# Clean up input hints if the token is freed mid-drag (e.g. level clear)
	if _is_currently_dragging or _is_settling:
		_remove_drag_hints()


## The drag's keys join the base row while it lasts: Cancel and Free move are added at its end,
## and the height key shares Scroll with the camera's zoom (or the street's lens), so its chip is
## relabeled Height in place and gets its own caption back after (_scroll_caption).
func _add_drag_hints() -> void:
	var scroll := InputProfile.label(&"drag_height")
	if not _drag_hints_on:
		_scroll_caption = UIManager.hint_action(scroll)
	_drag_hints_on = true
	UIManager.add_hint(InputProfile.label(&"cancel_drag"), "Cancel")
	UIManager.add_hint(scroll, "Height")


## The drag's own keys leave the hint bar and the Scroll chip gets its caption back, so the base
## row stands as it was, in its order.
func _remove_drag_hints() -> void:
	if not _drag_hints_on:
		return
	_drag_hints_on = false
	UIManager.remove_hint(InputProfile.label(&"cancel_drag"))
	UIManager.remove_hint(InputProfile.label(&"free_move"))
	var scroll := InputProfile.label(&"drag_height")
	if _scroll_caption.is_empty():
		UIManager.remove_hint(scroll)
	else:
		UIManager.add_hint(scroll, _scroll_caption)
	_scroll_caption = ""


func _on_dragging_started() -> void:
	# If settling from a previous drop, cancel the settle
	if _is_settling:
		_kill_settle_tween()
		_is_settling = false
	_kill_lean_reset_tween()

	_is_currently_dragging = true
	set_process(true)
	water.on_drag_started()

	# Store start position for cancel and drag undo
	_drag_start_position = rigid_body.global_position
	_drag_end_position = _drag_start_position

	# Ensure gravity is off (should already be 0 from factory, but be safe)
	rigid_body.gravity_scale = 0.0

	_last_drag_position = rigid_body.global_position
	_drag_velocity = Vector3.ZERO
	_notify_visuals_drag_started()

	# Show drop indicator
	if _drop_indicator:
		_drop_indicator.show_indicator()

	# Spring height animation (pop up with overshoot)
	_kill_pickup_tween()
	_pickup_tween = create_tween()
	(
		_pickup_tween
		. tween_property(
			self, "height_offset", _base_height_offset + PICKUP_HEIGHT, PICKUP_SPRING_DURATION
		)
		. from(_base_height_offset)
		. set_trans(Tween.TRANS_BACK)
		. set_ease(Tween.EASE_OUT)
	)

	# Scale punch on visual children (subtle pop feel), then hold at drag scale
	_play_scale_punch_then_hold()

	if not is_group_follower:
		# Cursor: closed hand while dragging
		Input.set_default_cursor_shape(Input.CURSOR_DRAG)

		# Sound
		AudioManager.play(&"token_pickup")

		_add_drag_hints()

	# Claim drag lock so other clients cannot start dragging this token
	var board_token := get_parent() as BoardToken
	if board_token and board_token.network_id != "":
		_send_drag_lock_claim(board_token.network_id)


func _on_dragging_stopped() -> void:
	_is_currently_dragging = false
	if not _network_interpolating:
		set_process(false)

	if not is_group_follower:
		_remove_drag_hints()

	# Notify articulated views before clearing drag velocity so their springs settle organically
	# instead of hard-snapping the miniature to Basis.IDENTITY.
	_notify_visuals_drag_ended(_drag_velocity, false)
	_reset_lean()

	# Kill any active pickup tween
	_kill_pickup_tween()
	height_offset = _base_height_offset

	# Hide drop indicator
	if _drop_indicator:
		_drop_indicator.hide_indicator()

	_drag_velocity = Vector3.ZERO
	_target_lean_rotation = Basis.IDENTITY

	# Restore visual scale from the drag hold scale
	_restore_visual_scale()

	# Settle to the ground with animation (replaces physics gravity drop)
	_is_cancel_settle = false
	_settle_to_ground()

	# Release drag lock so other clients can drag this token again
	var board_token := get_parent() as BoardToken
	if board_token and board_token.network_id != "":
		_send_drag_lock_release(board_token.network_id)


func _on_dragging_canceled() -> void:
	_is_currently_dragging = false
	if not _network_interpolating:
		set_process(false)

	if not is_group_follower:
		_remove_drag_hints()

	_notify_visuals_drag_ended(_drag_velocity, true)
	_reset_lean()

	# Kill any active pickup tween
	_kill_pickup_tween()
	height_offset = _base_height_offset

	# Hide drop indicator
	if _drop_indicator:
		_drop_indicator.hide_indicator()

	_drag_velocity = Vector3.ZERO
	_target_lean_rotation = Basis.IDENTITY

	# Restore visual scale from the drag hold scale
	_restore_visual_scale()

	# Animate back to original position (skip drop effects for cancel)
	_is_cancel_settle = true
	_settle_to_position(_drag_start_position)

	# Release drag lock so other clients can drag this token again
	var board_token := get_parent() as BoardToken
	if board_token and board_token.network_id != "":
		_send_drag_lock_release(board_token.network_id)


# -------------------------------------------------------------------------
# Settle Animations
# -------------------------------------------------------------------------


## Settle the token to the ground below it (normal drop).
func _settle_to_ground() -> void:
	var landing_pos = water.landing_position()
	if landing_pos == null:
		# No surface below - just finalize in place
		_drag_end_position = rigid_body.global_position if rigid_body else _drag_start_position
		_on_settle_complete()
		return

	_drag_end_position = landing_pos as Vector3
	_settle_to_position(landing_pos)


## Public wrapper around _settle_to_ground() for external callers that just
## placed this token and want it to drop onto whatever terrain is below its
## current position (e.g. TokenSpawner.spawn_asset() after a drag-place).
func drop_to_ground() -> void:
	_settle_to_ground()


## Settle the token to a specific position (used for both drop and cancel).
func _settle_to_position(target_pos: Vector3) -> void:
	_is_settling = true

	# Disable hover detection while settling so the token can't be
	# highlighted / re-picked before it finishes its landing animation.
	rigid_body.input_ray_pickable = false

	# Compute drop height for sound variation and token_landed signal.
	var drop_height := rigid_body.global_position.y - target_pos.y
	_last_drop_height = maxf(drop_height, 0.0)

	# Only play drop sound on real leader drops, not cancel-back-to-start or group followers
	if not _is_cancel_settle and not is_group_follower:
		var height_t := clampf(drop_height / 2.0, 0.0, 1.0)  # Normalize: 2 units = full effect
		var drop_volume_db := lerpf(-3.0, 2.0, height_t)  # Quiet for tiny drops, louder for big
		var drop_pitch := lerpf(1.1, 0.85, height_t)  # Higher pitch for small, lower for heavy
		AudioManager.play(&"token_drop", drop_volume_db, drop_pitch)

	_kill_settle_tween()
	_settle_tween = create_tween()
	(
		_settle_tween
		. tween_property(rigid_body, "global_position", target_pos, SETTLE_DURATION)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	_settle_tween.tween_callback(_on_settle_complete)


func _on_settle_complete() -> void:
	_is_settling = false
	var was_cancel := _is_cancel_settle
	_is_cancel_settle = false

	# Re-enable hover detection now that the settle animation is done,
	# but respect the token's interactive state (e.g. hidden tokens stay non-pickable).
	# Must go through set_interactive() to preserve network-aware logic
	# (non-GM players always keep input_ray_pickable = true for context menus).
	var board_token := get_parent() as BoardToken
	if board_token:
		board_token.set_interactive(board_token._is_interactive)
	else:
		rigid_body.input_ray_pickable = true

	# Sync hierarchy positions
	_sync_parent_position()
	water.update_floating()
	water.update_cue(false)
	refresh_resting_elevation()

	# Only spawn effects and emit signals for real drops, not cancel-to-start
	if not was_cancel:
		# Spawn dust particles at the landing position (local drops only)
		if _last_drop_height > 0.1:
			var dust = DustBurst.create_at(rigid_body.global_position)
			# Add to the world (SubViewport), not the token, so particles stay in place
			rigid_body.get_viewport().add_child(dust)

		# Emit token_landed signal via parent BoardToken (local drops only)
		if board_token:
			board_token.token_landed.emit(_last_drop_height)

	# Cursor: restore to arrow
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)


# -------------------------------------------------------------------------
# Water (TokenWater does the work; these are the token's public face)
# -------------------------------------------------------------------------


## How deep this token rides in floating water (WaterSurface.draft_for: avatars swim).
func water_draft() -> float:
	return water.draft()


## The drag's ground resolver with this token's water_draft() bound: a swimmer drags at swim depth.
func drag_resolver(resolver: Callable) -> Callable:
	return resolver.bind(water_draft())


## Whether the submerged cue is showing (tests, render probes).
func is_submerged_cue_shown() -> bool:
	return water.is_cue_shown()


## The token's collision box in the rigid body's frame at BoardToken's logical scale (not a
## spawn animation's near-zero one): position.y is the base's offset, size.y the height.
func cue_box() -> AABB:
	return water.cue_box()


## Called by WaterZone when this token's RigidBody3D enters/exits a `-water` mesh's
## detection zone: the visual children sink slightly to read as "standing in water"
## (TokenWater.set_submerged). rigid_body.global_position is left alone, since the settle
## tween and network interpolation own it.
func set_submerged(submerged: bool) -> void:
	water.set_submerged(submerged)


# -------------------------------------------------------------------------
# Visual Effects
# -------------------------------------------------------------------------


## Play a scale punch then hold at a slightly enlarged scale while dragging.
## Gives a tactile "lifted off the board" feel.
func _play_scale_punch_then_hold() -> void:
	for child in _visual_children:
		if is_instance_valid(child):
			var base_scale = child.scale
			# Store the base scale so we can restore it on drop
			child.set_meta("_base_scale", base_scale)
			var punch_scale = base_scale * SCALE_PUNCH_AMOUNT
			var hold_scale = base_scale * DRAG_SCALE_AMOUNT
			var tween = create_tween()
			(
				tween
				. tween_property(child, "scale", punch_scale, PICKUP_SPRING_DURATION * 0.5)
				. set_trans(Tween.TRANS_BACK)
				. set_ease(Tween.EASE_OUT)
			)
			(
				tween
				. tween_property(child, "scale", hold_scale, PICKUP_SPRING_DURATION * 0.5)
				. set_trans(Tween.TRANS_CUBIC)
				. set_ease(Tween.EASE_IN_OUT)
			)


## Smoothly restore visual children to their base scale after dragging stops.
func _restore_visual_scale() -> void:
	for child in _visual_children:
		if is_instance_valid(child):
			var base_scale: Vector3 = child.get_meta("_base_scale", child.scale)
			var tween = create_tween()
			(
				tween
				. tween_property(child, "scale", base_scale, SETTLE_DURATION)
				. set_trans(Tween.TRANS_CUBIC)
				. set_ease(Tween.EASE_OUT)
			)


## Turn a visual child to `rotation` and keep its scale. A model's root node carries the scale
## that sizes the model (a horse's is 0.435, a pig's 0.197) and the pick-up punch scales it, so
## setting the whole basis made a pack animal jump to its raw size (a pig five times as big) the
## moment it was dragged, moved by the network or placed.
static func set_lean(child: Node3D, rotation: Basis) -> void:
	child.transform.basis = rotation * Basis.from_scale(child.transform.basis.get_scale())


func _reset_lean() -> void:
	_kill_lean_reset_tween()
	var tween: Tween = null
	for child in _visual_children:
		if not is_instance_valid(child):
			continue
		if _has_articulated_inertia(child):
			# Smoothly level the subtle plinth tilt instead of hard-snapping to Basis.IDENTITY.
			var start_q := child.transform.basis.orthonormalized().get_rotation_quaternion()
			if not start_q.is_equal_approx(Quaternion.IDENTITY):
				if tween == null:
					tween = create_tween().set_parallel(true)
					_lean_reset_tween = tween
				(
					tween
					. tween_method(
						func(t: float) -> void:
							if is_instance_valid(child):
								var q := start_q.slerp(Quaternion.IDENTITY, t)
								set_lean(child, Basis(q)),
						0.0,
						1.0,
						SETTLE_DURATION * 0.65
					)
					. set_trans(Tween.TRANS_CUBIC)
					. set_ease(Tween.EASE_OUT)
				)
		else:
			set_lean(child, Basis.IDENTITY)


static func _has_articulated_inertia(child: Node3D) -> bool:
	return child != null and child.has_method(&"set_drag_inertia")


func _notify_visuals_drag_started() -> void:
	for child in _visual_children:
		if is_instance_valid(child) and child.has_method(&"on_drag_started"):
			child.call(&"on_drag_started")


func _notify_visuals_drag_ended(velocity: Vector3, is_cancel: bool) -> void:
	for child in _visual_children:
		if is_instance_valid(child) and child.has_method(&"on_drag_ended"):
			child.call(&"on_drag_ended", velocity, is_cancel)


func _apply_lean_to_visuals(horizontal_velocity: Vector3, delta: float) -> void:
	var speed := horizontal_velocity.length()
	var lean_axis := Vector3.RIGHT
	if speed > 0.001:
		var world_axis := horizontal_velocity.cross(Vector3.UP).normalized()
		lean_axis = world_axis
		if rigid_body != null:
			var body_basis := (
				rigid_body.global_transform.basis
				if rigid_body.is_inside_tree()
				else rigid_body.transform.basis
			)
			var local_axis := body_basis.orthonormalized().inverse() * world_axis
			if local_axis.length_squared() > 1.0e-6:
				lean_axis = local_axis.normalized()
		var lean_angle := clampf(speed * INERTIA_LEAN_STRENGTH, 0.0, 0.5)
		_target_lean_rotation = Basis(lean_axis, lean_angle)
	else:
		_target_lean_rotation = Basis.IDENTITY

	for child in _visual_children:
		if not is_instance_valid(child):
			continue
		var target_basis := _target_lean_rotation
		if _has_articulated_inertia(child):
			child.call(&"set_drag_inertia", horizontal_velocity, delta)
			if speed > 0.001:
				var subtle_angle := clampf(
					speed * INERTIA_LEAN_STRENGTH * 0.22, 0.0, ARTICULATED_MAX_LEAN_RAD
				)
				target_basis = Basis(lean_axis, subtle_angle)
			else:
				target_basis = Basis.IDENTITY
		var current_basis := child.transform.basis.orthonormalized()
		var blend := clampf(LEAN_SMOOTHING * delta, 0.0, 1.0)
		set_lean(child, current_basis.slerp(target_basis, blend).orthonormalized())


func _update_inertia_lean(delta: float) -> void:
	var current_position = rigid_body.global_position
	var position_delta = current_position - _last_drag_position

	_drag_velocity = _drag_velocity.lerp(position_delta / delta, 0.3)
	_last_drag_position = current_position

	var horizontal_velocity = Vector3(_drag_velocity.x, 0, _drag_velocity.z)
	_apply_lean_to_visuals(horizontal_velocity, delta)


# -------------------------------------------------------------------------
# Process
# -------------------------------------------------------------------------


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return

	if _is_currently_dragging:
		_update_drop_indicator()
		_update_inertia_lean(delta)
		water.update_cue(true)

		# Emit throttled transform updates for network sync
		_transform_update_timer += delta
		if _transform_update_timer >= Constants.NETWORK_TRANSFORM_UPDATE_INTERVAL:
			_transform_update_timer = 0.0
			var board_token = get_parent() as BoardToken
			if board_token:
				board_token.transform_updated.emit()
	elif _network_interpolating:
		# Handle network interpolation with lean effects (same as dragging)
		_update_network_interpolation(delta)


func _update_drop_indicator() -> void:
	if not _drop_indicator or not collision_shape or not collision_shape.shape:
		return

	_drop_indicator.update(_token_bottom_world_pos())


## World position of the bottom center of this token's collision bounds.
func _token_bottom_world_pos() -> Vector3:
	if not rigid_body or not collision_shape or not collision_shape.shape:
		return rigid_body.global_position if rigid_body else Vector3.ZERO
	var aabb: AABB = collision_shape.shape.get_debug_mesh().get_aabb()
	var scaled_aabb_position = aabb.position * rigid_body.scale
	var scaled_collision_position = collision_shape.position * rigid_body.scale
	var bottom_y = scaled_collision_position.y + scaled_aabb_position.y
	return rigid_body.global_position + Vector3(0.0, bottom_y, 0.0)


## Refreshes the persistent resting altitude stem + height badge for flying/elevated tokens.
func refresh_resting_elevation() -> float:
	if not is_instance_valid(_drop_indicator) or not is_instance_valid(rigid_body):
		return 0.0
	if _is_currently_dragging or _is_settling or _network_interpolating:
		return 0.0
	if not rigid_body.is_inside_tree():
		_drop_indicator.clear_resting_elevation()
		return 0.0
	var scale_cfg := _resolve_level_scale()
	return _drop_indicator.update_resting_elevation(
		_token_bottom_world_pos(),
		float(scale_cfg["grid_cell_size"]),
		float(scale_cfg["display_unit_per_cell"]),
		String(scale_cfg["display_unit"]),
		rigid_body.visible
	)


## Sets this token's resting elevation above the terrain directly beneath it and refreshes its
## persistent altitude stem.
func set_resting_elevation(elevation_m: float) -> void:
	if not is_instance_valid(rigid_body):
		return
	var target_h := maxf(elevation_m, 0.0)
	var landing: Variant = water.landing_position()
	if landing != null:
		var base_pos := landing as Vector3
		rigid_body.global_position = Vector3(base_pos.x, base_pos.y + target_h, base_pos.z)
	else:
		rigid_body.global_position.y = target_h
	_sync_parent_position()
	water.update_floating()
	water.update_cue(false)
	refresh_resting_elevation()


## Current resting altitude in meters above terrain (0.0 when grounded or dragging).
func get_resting_altitude() -> float:
	return _drop_indicator.resting_altitude_m() if is_instance_valid(_drop_indicator) else 0.0


## True while the persistent resting altitude stem is visible.
func is_resting_stem_visible() -> bool:
	return (
		_drop_indicator.is_resting_stem_visible() if is_instance_valid(_drop_indicator) else false
	)


## Returns the DropIndicatorRenderer owned by this draggable token.
func get_drop_indicator() -> DropIndicatorRenderer:
	return _drop_indicator


func _resolve_level_scale() -> Dictionary:
	var cell_size := LevelData.DEFAULT_GRID_CELL_SIZE
	var unit_per_cell := LevelData.DEFAULT_DISPLAY_UNIT_PER_CELL
	var unit_label := LevelData.DEFAULT_DISPLAY_UNIT
	var node: Node = get_parent()
	while node != null:
		if node.has_method(&"get_level_play_controller"):
			var lpc: Variant = node.call(&"get_level_play_controller")
			if lpc != null and is_instance_valid(lpc):
				var ld: Variant = lpc.get(&"active_level_data")
				if ld is LevelData:
					var data := ld as LevelData
					cell_size = data.grid_cell_size
					unit_per_cell = data.display_unit_per_cell
					unit_label = data.display_unit
			break
		node = node.get_parent()
	return {
		"grid_cell_size": cell_size,
		"display_unit_per_cell": unit_per_cell,
		"display_unit": unit_label,
	}


# -------------------------------------------------------------------------
# Position Sync
# -------------------------------------------------------------------------


## Sync the parent BoardToken's position with the rigid body after dragging
## This keeps the entire hierarchy in sync so reading from any node gives the correct position
func _sync_parent_position() -> void:
	if not rigid_body:
		return

	# Find the BoardToken (grandparent: BoardToken -> DraggableToken -> RigidBody3D)
	var board_token = get_parent()
	if not board_token or not board_token is BoardToken:
		return

	# Get the rigid body's world position
	var world_pos = rigid_body.global_position
	var world_rot = rigid_body.global_rotation

	# Move the BoardToken to match the rigid body's world position
	board_token.global_position = world_pos
	board_token.global_rotation = world_rot

	# Reset the intermediate nodes to local origin so hierarchy stays clean
	# DraggableToken (self) relative to BoardToken
	position = Vector3.ZERO
	rotation = Vector3.ZERO

	# RigidBody3D relative to DraggableToken
	rigid_body.position = Vector3.ZERO
	rigid_body.rotation = Vector3.ZERO

	# Notify that the token position has changed (for network sync)
	board_token.transform_changed.emit()


# -------------------------------------------------------------------------
# Tween Helpers
# -------------------------------------------------------------------------


func _kill_pickup_tween() -> void:
	if _pickup_tween and _pickup_tween.is_valid():
		_pickup_tween.kill()
	_pickup_tween = null


func _kill_settle_tween() -> void:
	if _settle_tween and _settle_tween.is_valid():
		_settle_tween.kill()
	_settle_tween = null


func _kill_lean_reset_tween() -> void:
	if _lean_reset_tween and _lean_reset_tween.is_valid():
		_lean_reset_tween.kill()
	_lean_reset_tween = null


# -------------------------------------------------------------------------
# Network Interpolation
# -------------------------------------------------------------------------


## Handle network interpolation - smoothly moves towards target with lean effects
func _update_network_interpolation(delta: float) -> void:
	if not rigid_body:
		return

	# Store previous position for velocity calculation
	var prev_position = rigid_body.global_position

	# Interpolate position, rotation, and scale (exponential smoothing for frame-rate independence)
	var smooth_factor := 1.0 - exp(-NETWORK_INTERPOLATION_SPEED * delta)
	rigid_body.global_position = rigid_body.global_position.lerp(
		_network_target_position, smooth_factor
	)
	rigid_body.global_rotation = rigid_body.global_rotation.lerp(
		_network_target_rotation, smooth_factor
	)
	rigid_body.scale = rigid_body.scale.lerp(_network_target_scale, smooth_factor)

	# Update drop indicator and the submerged cue (same as local dragging)
	_update_drop_indicator()
	water.update_cue(true)

	# Compute velocity from movement for lean effect
	var position_delta = rigid_body.global_position - prev_position
	_drag_velocity = _drag_velocity.lerp(position_delta / delta, 0.3)

	# Apply lean based on velocity (same formula as local dragging)
	var horizontal_velocity = Vector3(_drag_velocity.x, 0, _drag_velocity.z)
	_apply_lean_to_visuals(horizontal_velocity, delta)

	# Check timeout - stop interpolating if no updates received recently
	_network_interpolation_timeout -= delta
	if _network_interpolation_timeout <= 0:
		_stop_network_interpolation()


## Set network interpolation target (called by network sync on clients)
func set_network_target(p_position: Vector3, p_rotation: Vector3, p_scale: Vector3) -> void:
	# While this client is dragging or settling this token, it is authoritative over the
	# token's position. Ignore incoming network targets (including reconciliation) so they
	# don't fight the local settle animation and cause the token to visually jump upward.
	if _is_currently_dragging or _is_settling:
		return

	# Skip interpolation if already very close to target (prevents reconciliation churn)
	if not _network_interpolating and rigid_body:
		var pos_diff = rigid_body.global_position.distance_to(p_position)
		var rot_diff = (rigid_body.global_rotation - p_rotation).length()
		var scl_diff = (rigid_body.scale - p_scale).length()
		if (
			pos_diff < NETWORK_SYNC_POSITION_THRESHOLD
			and rot_diff < NETWORK_SYNC_ROTATION_THRESHOLD
			and scl_diff < NETWORK_SYNC_SCALE_THRESHOLD
		):
			return

	_network_target_position = p_position
	_network_target_rotation = p_rotation
	_network_target_scale = p_scale

	# Reset timeout - we're still receiving updates
	_network_interpolation_timeout = NETWORK_INTERPOLATION_TIMEOUT

	# Start network interpolation if not already active
	if not _network_interpolating:
		_network_interpolating = true
		set_process(true)
		# Disable gravity while being remotely manipulated (same as local dragging)
		if rigid_body:
			rigid_body.gravity_scale = 0.0
		# Show drop indicator (same as local dragging)
		if _drop_indicator:
			_drop_indicator.show_indicator()

	# Initialize last drag position if not already set
	if _last_drag_position == Vector3.ZERO and rigid_body:
		_last_drag_position = rigid_body.global_position


## Stop network interpolation and snap to target position.
## We snap to the host's authoritative position rather than settling via local
## raycast, which can produce slightly different results and cause a repeating
## reconciliation cycle every 2 seconds.
func _stop_network_interpolation() -> void:
	if not _network_interpolating:
		return

	_network_interpolating = false
	if not _is_currently_dragging:
		set_process(false)
	_drag_velocity = Vector3.ZERO

	# Hide drop indicator
	if _drop_indicator:
		_drop_indicator.hide_indicator()

	# Snap to exact target — the host has already determined the resting position.
	# Using _settle_to_ground() here would do a local raycast that may differ
	# from the host's, causing positional drift and a repeating sync cycle.
	# Note: gravity_scale stays at 0 — tokens never use physics gravity.
	# All positioning is managed by tweens, interpolation, and direct placement.
	if rigid_body:
		rigid_body.global_position = _network_target_position
		rigid_body.global_rotation = _network_target_rotation
		rigid_body.scale = _network_target_scale

	# Reset lean on visual children
	_target_lean_rotation = Basis.IDENTITY
	_notify_visuals_drag_ended(_drag_velocity, false)
	_reset_lean()
	water.update_floating()
	water.update_cue(false)
	refresh_resting_elevation()


## Directly set transform without interpolation (for initial placement or undo/redo)
func set_transform_immediate(p_position: Vector3, p_rotation: Vector3, p_scale: Vector3) -> void:
	_stop_network_interpolation()
	_kill_pickup_tween()
	var was_settling := _is_settling
	_kill_settle_tween()
	_is_settling = false
	_is_cancel_settle = false
	_kill_lean_reset_tween()
	_target_lean_rotation = Basis.IDENTITY

	if rigid_body:
		# Use local transform if not yet in the tree (global requires a parent).
		if rigid_body.is_inside_tree():
			rigid_body.global_position = p_position
			rigid_body.global_rotation = p_rotation
		else:
			rigid_body.position = p_position
			rigid_body.rotation = p_rotation
		rigid_body.scale = p_scale
		if was_settling:
			var board_token := get_parent() as BoardToken
			if board_token:
				board_token.set_interactive(board_token._is_interactive)
			else:
				rigid_body.input_ray_pickable = true

	# Reset lean on visual children
	for child in _visual_children:
		if is_instance_valid(child):
			set_lean(child, Basis.IDENTITY)

	# Update targets to match
	_network_target_position = p_position
	_network_target_rotation = p_rotation
	_network_target_scale = p_scale
	water.update_floating()
	water.update_cue(false)
	refresh_resting_elevation()


## Cancel an in-progress drag because the host denied our lock claim.
## Uses DragController.cancel_drag() so all state is cleaned up correctly.
## No-op if not currently dragging.
func cancel_from_lock_denied() -> void:
	if not _is_currently_dragging:
		return
	var controller := get_tree().get_first_node_in_group(DragController.GROUP) as DragController
	if controller:
		controller.cancel_drag()


## Send a drag lock claim to the host (client) or grant it to ourselves (host). The host's
## grant goes through the same NetworkGameSync.grant_drag_lock() a client's claim does, so
## this token locks through the drag_lock_granted listener like every other peer's copy.
func _send_drag_lock_claim(network_id: String) -> void:
	if not NetworkManager.is_networked():
		return
	if NetworkManager.is_host():
		NetworkManager.game_sync.grant_drag_lock(network_id, 1)
	else:
		NetworkManager.game_sync.send_drag_lock_claim(network_id)


## Send a drag lock release to the host (client) or release our own lock (host), through
## the same NetworkGameSync.release_drag_lock() as a client's release, so this token unlocks
## through the drag_lock_released listener like every other peer's copy.
func _send_drag_lock_release(network_id: String) -> void:
	if not NetworkManager.is_networked():
		return
	if NetworkManager.is_host():
		NetworkManager.game_sync.release_drag_lock(network_id, 1)
	else:
		NetworkManager.game_sync.send_drag_lock_release(network_id)
