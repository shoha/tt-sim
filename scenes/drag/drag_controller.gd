class_name DragController
extends Node3D

## Picks tokens up with the mouse and carries them across the map. One lives in the GameMap's
## world viewport; every Draggable3D below the map finds it through the group and hands it a
## press (press()), and it drives the rest: the drag threshold, the ground ray, the follow,
## the drop and the cancel.
##
## A drag, as the player sees it:
##   1. Left press on a token arms a drag; nothing moves yet (DragState PENDING).
##   2. Once the pointer has traveled drag_threshold_px the drag begins: dragging_started.
##   3. Each frame the body eases toward a target on the ground under the cursor (the physics
##      ray from the camera, snapped to the grid unless Shift is held, put on the terrain by the
##      ground_resolver, lifted by the token's own height and the mouse wheel's steps).
##   4. Left release drops (dragging_stopped, the body placed on the exact target XZ), right
##      click or Escape cancels (dragging_canceled; the token walks itself back).
##
## The pure rules live in DragMath and DragState; this node is the input, the ray and the signals.
## The camera controller reads is_dragging() and edge_pan_direction to pan while a token is held
## near the screen edge, and DragRuler reads the target to draw the measured line.

signal dragging_started(subject: Draggable3D)
signal dragging_stopped(subject: Draggable3D)
signal dragging_canceled(subject: Draggable3D)
## Emitted when the multi-token selection changes (Shift+Click, Shift-marquee, or clear).
signal selection_changed(selected: Array[BoardToken])
## Emitted once after a completed (non-canceled) drag with one entry per moved token:
## `{"token": BoardToken, "network_id": String, "token_name": String, "old_position": Vector3,
## "new_position": Vector3}`. Used by GameMap to record atomic Play drag undo entries.
signal drag_committed(moves: Array[Dictionary])

## The group every controller is in, so a draggable can find it without a path.
const GROUP := &"drag_controller"
## Selection glow color for multi-selected tokens (ThemeColors token; zero literal Color).
const MULTI_SELECT_COLOR := ThemeColors.SUNFLOWER
const MARQUEE_BORDER_WIDTH := 2.0
const MARQUEE_FILL_ALPHA := 0.16

## Length of the ground ray from the camera, in meters.
@export var ray_depth: float = 100.0
## Physics layers the ground ray hits.
@export_flags_3d_physics var collision_mask: int = 1
## How quickly the held body follows the target. Higher is snappier; the follow is a
## frame-rate independent exponential.
@export var drag_speed: float = 20.0

@export_group("Drag Feel")
## Pixels of mouse movement required before a drag begins, so a click never nudges a token.
@export var drag_threshold_px: float = 5.0
## Height adjustment per mouse wheel notch while dragging.
@export var height_step: float = 0.25

@export_group("Edge Pan")
## Pan the camera when a token is held near the screen edge.
@export var edge_pan_enabled: bool = true
## Distance from the screen edge, in pixels, where panning starts.
@export var edge_pan_margin: float = 50.0
## Camera pan speed multiplier while edge panning (read by the camera controller).
@export var edge_pan_speed: float = 4.0

## Edge pan direction in screen space, read by the camera controller. X: -1 left edge, +1 right
## edge. Y: -1 top edge, +1 bottom edge.
var edge_pan_direction: Vector2 = Vector2.ZERO

## When false, new drags are blocked (for example while the measure tool is active).
var dragging_enabled: bool = true

## Grid snap: when true, a held token aims at grid cell centers on XZ. GameMap configures it
## from LevelData. Hold Shift during a drag for a free move.
var grid_snap_enabled: bool = false
var grid_cell_size: float = 1.524
var grid_origin: Vector2 = Vector2.ZERO

## Optional func(point: Vector3) -> Vector3: the ground under `point`'s XZ, or Vector3.INF.
## When set, the drag target's height is re-resolved on it after the grid snap, so a token
## snapped across a tier edge rides on the tier its cell is on, not on the height the cursor ray
## hit. GameMap sets it only for maps with authored terrain; Blender maps leave it empty and
## keep the cursor-hit height. The dragged object may bind trailing arguments to it first
## (Draggable3D.drag_resolver).
var ground_resolver: Callable = Callable()

## Optional func(world_xz: Vector2) -> float: the ground height under world XZ (the map's
## GroundHeightField.world_height_at). With it, a perspective camera (the eye view) aims the
## drag at the first ground its ray meets on that field instead of the first physics hit
## (_pick_terrain); an orthographic camera keeps the physics ray either way. GameMap sets it.
var ground_height: Callable = Callable()

## Optional Callable() -> bool: true while pointer is over UI (blocks empty-ground marquee).
var gui_blocked: Callable = Callable()

var _state: DragState = DragState.new()
var _target_drag_position: Vector3 = Vector3.ZERO
var _has_target_position: bool = false
## The target on the ground (after snap and ground_resolver, before the token's height offsets).
var _target_ground_position: Vector3 = Vector3.ZERO

# The latest pointer position from a motion or wheel event during a drag. The ground ray is cast
# from it at most once per frame, in _process, however many events arrived.
var _pending_pointer_position: Vector2 = Vector2.ZERO
var _pointer_dirty: bool = false

# Height added by the mouse wheel during the current drag.
var _wheel_offset: float = 0.0

# Multi-token selection & group drag state
var _selected_tokens: Array[BoardToken] = []
var _press_shift_held: bool = false
var _pending_clear_selection: bool = false
var _leader_start_pos: Vector3 = Vector3.ZERO
var _group_followers: Array[Draggable3D] = []
var _follower_starts: Array[Vector3] = []
var _follower_offsets: Array[Vector3] = []
var _follower_targets: Array[Vector3] = []
var _has_follower_targets: bool = false

# Shift-marquee box selection state
var _marquee_armed: bool = false
var _marquee_active: bool = false
var _marquee_start: Vector2 = Vector2.ZERO
var _marquee_end: Vector2 = Vector2.ZERO
var _marquee_layer: CanvasLayer = null
var _marquee_draw: Control = null


func _ready() -> void:
	set_process(false)
	add_to_group(GROUP)


func _exit_tree() -> void:
	_free_marquee_overlay()


## A draggable was pressed at `press_position` (viewport coordinates): arm a drag on it. The
## drag only begins once the pointer has moved drag_threshold_px.
func press(subject: Draggable3D, press_position: Vector2) -> void:
	if not dragging_enabled:
		return
	_cancel_marquee()
	_pending_clear_selection = false
	_press_shift_held = Input.is_key_pressed(KEY_SHIFT)
	_state.threshold = drag_threshold_px
	_state.press(subject, press_position)


## Returns currently selected valid tokens (pruning freed or non-draggable ones).
func get_selected_tokens() -> Array[BoardToken]:
	_prune_selection()
	return _selected_tokens.duplicate()


## True when `token` is currently in the multi-token selection.
func is_token_selected(token: BoardToken) -> bool:
	return token != null and _selected_tokens.has(token)


## Toggles `token` in the multi-token selection. Returns true if it is now selected.
func toggle_select_token(token: BoardToken) -> bool:
	if not _can_select_token(token):
		return false
	var idx := _selected_tokens.find(token)
	if idx >= 0:
		_selected_tokens.remove_at(idx)
		token.remove_highlight()
		selection_changed.emit(get_selected_tokens())
		return false
	_selected_tokens.append(token)
	token.add_highlight(MULTI_SELECT_COLOR)
	selection_changed.emit(get_selected_tokens())
	return true


## Replaces (or adds to, when `additive` is true) the multi-token selection.
func select_tokens(tokens: Array[BoardToken], additive: bool = false) -> void:
	if not additive:
		_clear_selection_silent()
	var changed := not additive
	for token in tokens:
		if _can_select_token(token) and not _selected_tokens.has(token):
			_selected_tokens.append(token)
			token.add_highlight(MULTI_SELECT_COLOR)
			changed = true
	if changed:
		selection_changed.emit(get_selected_tokens())


## Clears the multi-token selection and removes selection highlights.
func clear_selection() -> void:
	if _selected_tokens.is_empty():
		return
	_clear_selection_silent()
	selection_changed.emit([] as Array[BoardToken])


## Selects every visible, draggable BoardToken whose world origin projects inside `rect`.
func select_tokens_in_screen_rect(rect: Rect2, additive: bool = true) -> Array[BoardToken]:
	var camera := get_viewport().get_camera_3d()
	if camera == null or not is_inside_tree():
		return [] as Array[BoardToken]
	var candidates: Array[BoardToken] = []
	var points := PackedVector2Array()
	for node in get_tree().get_nodes_in_group(BoardToken.GROUP_NAME):
		var token := node as BoardToken
		if not _can_select_token(token):
			continue
		var pos := token.rigid_body.global_position
		if camera.is_position_behind(pos):
			continue
		candidates.append(token)
		points.append(camera.unproject_position(pos))
	var hits: Array[BoardToken] = []
	for idx in TokenGroupDrag.points_in_rect(points, rect):
		hits.append(candidates[idx])
	select_tokens(hits, additive)
	return hits


## Begin dragging `subject` at once, with no press and no threshold. A press that crossed the
## threshold gets here too.
func begin_drag(subject: Draggable3D) -> void:
	if _state.is_active() or _state.begin(subject):
		_on_begun(subject)


## True while a token is held (not while a press is only armed). Used by the camera to block
## zoom and enable edge pan.
func is_dragging() -> bool:
	return _state.is_active()


## The held token, or null.
func get_subject() -> Draggable3D:
	return _subject()


## Where the held body is being steered (ground target plus the token's height offsets); valid
## while has_target().
func get_target_position() -> Vector3:
	return _target_drag_position


## The current target on the ground, before the height offsets; valid while has_target().
func get_target_ground_position() -> Vector3:
	return _target_ground_position


## Whether the pointer has produced a target yet in this drag.
func has_target() -> bool:
	return _has_target_position


## Drop the held token (and any multi-selected followers). Each is placed on its exact target XZ
## (see DragMath.landing) and dragging_stopped is emitted, followed by one atomic drag_committed.
func stop_drag() -> void:
	var subject := _subject()
	if subject == null:
		_reset_drag()
		return
	var body: Node3D = subject.body
	if _has_target_position and body:
		body.global_position = DragMath.landing(
			body.global_position, _target_drag_position, ground_resolver.is_valid()
		)
	var followers := _group_followers.duplicate()
	var follower_starts := _follower_starts.duplicate()
	var follower_targets := _follower_targets.duplicate()
	var had_follower_targets := _has_follower_targets
	var leader_start := _leader_start_pos

	for i in followers.size():
		var f: Draggable3D = followers[i]
		if not is_instance_valid(f):
			continue
		if had_follower_targets and i < follower_targets.size() and f.body:
			f.body.global_position = DragMath.landing(
				f.body.global_position, follower_targets[i], ground_resolver.is_valid()
			)

	edge_pan_direction = Vector2.ZERO
	dragging_stopped.emit(subject)
	subject.dragging_stopped.emit()
	for f: Draggable3D in followers:
		if is_instance_valid(f):
			f.dragging_stopped.emit()
			f.is_group_follower = false

	var moves := _collect_committed_moves(subject, leader_start, followers, follower_starts)
	_reset_drag()
	if not moves.is_empty():
		drag_committed.emit(moves)


## Cancel the held token's drag (and any multi-selected followers); each returns to start.
func cancel_drag() -> void:
	var subject := _subject()
	if subject == null:
		_reset_drag()
		return
	var followers := _group_followers.duplicate()
	edge_pan_direction = Vector2.ZERO
	dragging_canceled.emit(subject)
	subject.dragging_canceled.emit()
	for f: Draggable3D in followers:
		if is_instance_valid(f):
			f.dragging_canceled.emit()
			f.is_group_follower = false
	_reset_drag()


## Aim the held token (and any multi-selected followers) at the ground under `screen_position`.
func update_target_position(screen_position: Vector2) -> void:
	var subject := _subject()
	if subject == null:
		return
	var hit := _pick_ground(screen_position, subject)
	if hit == Vector3.INF:
		return
	var snap := grid_snap_enabled and not Input.is_key_pressed(KEY_SHIFT)
	var resolver := ground_resolver
	if resolver.is_valid():
		resolver = subject.drag_resolver(resolver)
	_target_ground_position = DragMath.resolve_target_ground(
		hit, snap, grid_cell_size, grid_origin, resolver
	)
	_target_drag_position = DragMath.lifted_target(
		_target_ground_position, subject.get_height_offset(), _wheel_offset
	)
	_has_target_position = true
	_update_follower_targets()


func _input(event: InputEvent) -> void:
	if _state.is_pending():
		_input_pending(event)
	elif _state.is_active():
		_input_active(event)
	else:
		_input_idle(event)


# A press is armed and waiting for the pointer to travel the threshold.
func _input_pending(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		# The event's own position, not get_viewport().get_mouse_position(): that cached cursor
		# only follows real OS motion and is stale for injected events.
		if _state.motion(motion.position):
			var subject := _subject()
			_on_begun(subject)
			update_target_position(motion.position)
	elif event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT and not button.pressed:
			var pending_subject := _state.subject as Draggable3D
			var was_shift := _press_shift_held
			_press_shift_held = false
			_state.abort_pending()  # released before the threshold: a click
			if pending_subject != null and is_instance_valid(pending_subject):
				var token := pending_subject.get_parent() as BoardToken
				if token != null:
					if was_shift:
						toggle_select_token(token)
					elif not is_token_selected(token):
						clear_selection()
		elif button.button_index == MOUSE_BUTTON_RIGHT and button.pressed:
			_press_shift_held = false
			_state.abort_pending()


# Idle input: Shift-marquee on empty ground, plain click to clear selection, Escape to clear.
func _input_idle(event: InputEvent) -> void:
	if not dragging_enabled:
		if _marquee_armed or _marquee_active:
			_cancel_marquee()
		return
	if _marquee_armed or _marquee_active:
		if event is InputEventMouseMotion:
			_marquee_end = (event as InputEventMouseMotion).position
			if (
				not _marquee_active
				and _marquee_start.distance_to(_marquee_end) >= drag_threshold_px
			):
				_marquee_active = true
				_ensure_marquee_overlay()
			if _marquee_active and _marquee_draw != null:
				_marquee_draw.queue_redraw()
			return
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
				var was_active := _marquee_active
				var rect := TokenGroupDrag.marquee_rect(_marquee_start, mb.position)
				_cancel_marquee()
				if was_active:
					select_tokens_in_screen_rect(rect, true)
					get_viewport().set_input_as_handled()
				return
			if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
				_cancel_marquee()
				return
		if event is InputEventKey:
			var k := event as InputEventKey
			if k.pressed and k.keycode == KEY_ESCAPE:
				_cancel_marquee()
				get_viewport().set_input_as_handled()
				return
		return

	if event is InputEventKey:
		if _is_text_input_or_modal_focused():
			return
		var key := event as InputEventKey
		if (
			key.pressed
			and not key.echo
			and key.keycode == KEY_ESCAPE
			and not _selected_tokens.is_empty()
		):
			clear_selection()
			_mark_input_handled()
			return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if AnimatedCanvasLayerPanel.any_open():
					return
				if gui_blocked.is_valid() and bool(gui_blocked.call()):
					return
				if Input.is_key_pressed(KEY_SHIFT) and not Input.is_key_pressed(KEY_R):
					_marquee_armed = true
					_marquee_active = false
					_marquee_start = mb.position
					_marquee_end = mb.position
				elif not _selected_tokens.is_empty():
					_pending_clear_selection = true
			elif _pending_clear_selection:
				_pending_clear_selection = false
				clear_selection()


# A token is held.
func _input_active(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT and not button.pressed:
			stop_drag()
		elif button.button_index == MOUSE_BUTTON_RIGHT and button.pressed:
			cancel_drag()
			get_viewport().set_input_as_handled()
		elif button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_UP:
			_step_height(height_step, button.position)
		elif button.pressed and button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_step_height(-height_step, button.position)
	elif event is InputEventMouseMotion:
		_pending_pointer_position = (event as InputEventMouseMotion).position
		_pointer_dirty = true
	elif event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and key.keycode == KEY_ESCAPE:
			cancel_drag()
			get_viewport().set_input_as_handled()


func _step_height(step: float, pointer: Vector2) -> void:
	_wheel_offset += step
	_pending_pointer_position = pointer
	_pointer_dirty = true
	get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	var subject := _subject()
	if subject == null:
		# The held token left the tree (a level cleared mid-drag): nothing to carry.
		_reset_drag()
		return
	# Cast the ground ray at most once per frame, from the last event's position.
	if _pointer_dirty:
		_pointer_dirty = false
		update_target_position(_pending_pointer_position)
	if _has_target_position and subject.body:
		subject.body.global_position = DragMath.eased(
			subject.body.global_position, _target_drag_position, drag_speed, delta
		)
	if _has_follower_targets:
		for i in _group_followers.size():
			var f := _group_followers[i]
			if is_instance_valid(f) and f.body and i < _follower_targets.size():
				f.body.global_position = DragMath.eased(
					f.body.global_position, _follower_targets[i], drag_speed, delta
				)
	_update_edge_pan()


func _on_begun(subject: Draggable3D) -> void:
	_wheel_offset = 0.0
	_pointer_dirty = false
	_has_target_position = false
	_press_shift_held = false
	_cancel_marquee()
	_leader_start_pos = subject.body.global_position if subject.body else Vector3.ZERO
	_setup_group_followers(subject)
	set_process(true)
	subject.is_group_follower = false
	dragging_started.emit(subject)
	subject.dragging_started.emit()
	for f in _group_followers:
		if is_instance_valid(f):
			f.is_group_follower = true
			f.dragging_started.emit()


## The held draggable, or null (also when it was freed mid-drag).
func _subject() -> Draggable3D:
	if not _state.is_active() or not is_instance_valid(_state.subject):
		return null
	return _state.subject as Draggable3D


func _reset_drag() -> void:
	for f in _group_followers:
		if is_instance_valid(f):
			f.is_group_follower = false
	_state.finish()
	_has_target_position = false
	_wheel_offset = 0.0
	_pointer_dirty = false
	_press_shift_held = false
	_group_followers.clear()
	_follower_starts.clear()
	_follower_offsets.clear()
	_follower_targets.clear()
	_has_follower_targets = false
	edge_pan_direction = Vector2.ZERO
	set_process(false)


func _is_text_input_or_modal_focused() -> bool:
	if AnimatedCanvasLayerPanel.any_open():
		return true
	var win := get_window()
	var focused: Control = win.gui_get_focus_owner() if win != null else null
	if focused == null:
		var vp := get_viewport()
		focused = vp.gui_get_focus_owner() if vp != null else null
	return focused is LineEdit or focused is TextEdit


func _mark_input_handled() -> void:
	var vp := get_viewport()
	if vp != null:
		vp.set_input_as_handled()
	var win := get_window()
	if win != null and win != vp:
		win.set_input_as_handled()


func _can_select_token(token: BoardToken) -> bool:
	if token == null or not is_instance_valid(token) or token.is_queued_for_deletion():
		return false
	if token.rigid_body == null or not token.rigid_body.visible:
		return false
	if token.is_hidden_by_fow() and not NetworkManager.has_gm_access():
		return false
	var draggable := token.get_dragging_object()
	return draggable != null and draggable.dragging_allowed


func _prune_selection() -> void:
	var kept: Array[BoardToken] = []
	for token in _selected_tokens:
		if _can_select_token(token):
			kept.append(token)
		elif is_instance_valid(token):
			token.remove_highlight()
	_selected_tokens = kept


func _clear_selection_silent() -> void:
	for token in _selected_tokens:
		if is_instance_valid(token):
			token.remove_highlight()
	_selected_tokens.clear()


func _setup_group_followers(leader: Draggable3D) -> void:
	_group_followers.clear()
	_follower_starts.clear()
	_follower_offsets.clear()
	_follower_targets.clear()
	_has_follower_targets = false
	_prune_selection()
	var leader_token := leader.get_parent() as BoardToken
	if leader_token == null or not _selected_tokens.has(leader_token):
		if not _selected_tokens.is_empty():
			clear_selection()
		return
	for token in _selected_tokens:
		if token == leader_token:
			continue
		var d := token.get_dragging_object()
		if d == null or not d.dragging_allowed or d.body == null:
			continue
		_group_followers.append(d)
		_follower_starts.append(d.body.global_position)
	_follower_offsets = TokenGroupDrag.compute_offsets(_leader_start_pos, _follower_starts)


func _update_follower_targets() -> void:
	if _group_followers.is_empty():
		_has_follower_targets = false
		return
	_follower_targets.clear()
	for i in _group_followers.size():
		var f := _group_followers[i]
		if not is_instance_valid(f):
			_follower_targets.append(Vector3.ZERO)
			continue
		var resolver := ground_resolver
		if resolver.is_valid():
			resolver = f.drag_resolver(resolver)
		var f_ground := TokenGroupDrag.resolve_follower_ground(
			_target_ground_position, _follower_offsets[i], resolver
		)
		_follower_targets.append(
			DragMath.lifted_target(f_ground, f.get_height_offset(), _wheel_offset)
		)
	_has_follower_targets = true


func _collect_committed_moves(
	leader: Draggable3D,
	leader_start: Vector3,
	followers: Array[Draggable3D],
	follower_starts: Array[Vector3],
) -> Array[Dictionary]:
	var moves: Array[Dictionary] = []
	var leader_move := _move_entry_for(leader, leader_start)
	if not leader_move.is_empty():
		moves.append(leader_move)
	for i in followers.size():
		var fm := _move_entry_for(followers[i], follower_starts[i])
		if not fm.is_empty():
			moves.append(fm)
	return moves


func _move_entry_for(draggable: Draggable3D, start_pos: Vector3) -> Dictionary:
	if not is_instance_valid(draggable):
		return {}
	var token := draggable.get_parent() as BoardToken
	if token == null or not is_instance_valid(token) or token.network_id.is_empty():
		return {}
	var end_pos := draggable.body.global_position if draggable.body else start_pos
	if draggable.has_method(&"get_drag_end_position"):
		end_pos = draggable.call(&"get_drag_end_position") as Vector3
	return {
		"token": token,
		"network_id": token.network_id,
		"token_name": token.token_name,
		"old_position": start_pos,
		"new_position": end_pos,
	}


func _ensure_marquee_overlay() -> void:
	if is_instance_valid(_marquee_layer):
		return
	var created := MapOverlayUtils.create_overlay(self, Constants.LAYER_DRAG_RULER, _draw_marquee)
	_marquee_layer = created["canvas_layer"] as CanvasLayer
	_marquee_draw = created["draw_control"] as Control


func _cancel_marquee() -> void:
	_marquee_armed = false
	_marquee_active = false
	if is_instance_valid(_marquee_draw):
		_marquee_draw.queue_redraw()


func _free_marquee_overlay() -> void:
	if is_instance_valid(_marquee_layer):
		_marquee_layer.queue_free()
	_marquee_layer = null
	_marquee_draw = null


func _draw_marquee() -> void:
	if not _marquee_active or not is_instance_valid(_marquee_draw):
		return
	var rect := TokenGroupDrag.marquee_rect(_marquee_start, _marquee_end)
	var fill := ThemeColors.of(_marquee_draw, ThemeColors.ACCENT)
	fill.a = MARQUEE_FILL_ALPHA
	var border := ThemeColors.of(_marquee_draw, ThemeColors.TEXT)
	_marquee_draw.draw_rect(rect, fill, true)
	_marquee_draw.draw_rect(rect, border, false, MARQUEE_BORDER_WIDTH)


func _update_edge_pan() -> void:
	if not edge_pan_enabled or not _state.is_active():
		edge_pan_direction = Vector2.ZERO
		return
	var viewport := get_viewport()
	edge_pan_direction = DragMath.edge_pan(
		viewport.get_mouse_position(), viewport.get_visible_rect().size, edge_pan_margin
	)


## The 3D point under `screen_position`: a physics ray from the camera through it. Takes the
## position explicitly, from the event in hand, because get_viewport().get_mouse_position() is
## stale for injected input and would cast from an unrelated point. Vector3.INF when the ray
## hits nothing (or there is no camera).
func _pick_ground(screen_position: Vector2, subject: Draggable3D) -> Vector3:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return Vector3.INF
	if CameraRig.is_street_perspective(camera) and ground_height.is_valid():
		return _pick_terrain(camera, screen_position)
	var reach := (
		maxf(ray_depth, camera.far)
		if camera.has_meta(CameraRig.PERSPECTIVE_ORBIT_META)
		else ray_depth
	)
	var query := PhysicsRayQueryParameters3D.new()
	query.from = camera.project_ray_origin(screen_position)
	query.to = camera.project_position(screen_position, reach)
	query.collide_with_areas = true
	query.collision_mask = collision_mask
	if subject.body:
		query.exclude = [subject.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return hit["position"] if not hit.is_empty() else Vector3.INF


## The drag target under `screen_position` for a perspective camera (the eye view): the first
## ground the ray meets on the map's height field (ViewGround.march), never a wall, roof or
## trunk in front of it, so a token pressed behind a house is carried on the ground and not onto
## its facade. Vector3.INF for a ray flatter than EyeRig.MIN_GROUND_RAY_DEG below the horizon or
## past ViewGround.MARCH_MAX_M: the token stays where it was.
func _pick_terrain(camera: Camera3D, screen_position: Vector2) -> Vector3:
	var hit: Variant = ViewGround.march(
		camera.project_ray_origin(screen_position),
		camera.project_ray_normal(screen_position),
		ground_height
	)
	return hit if hit != null else Vector3.INF
