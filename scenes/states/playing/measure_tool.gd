class_name MeasureTool
extends Node

## Measurement & Networked AoE Spell Template tool for the game map.
##
## Modes: LINE (0), SPHERE (1), CYLINDER (2), CONE (3), CUBE (4), RAY (5) — Tab cycles them.
## Delegates persistent pinned spell zones (<= 32 cap) and P2P live/pinned AoE sync to its
## child `AoeZonesSync` component; owns local measurement, 3D containment highlights, and
## one-click GM Batch Damage / Heal strictly respecting FoW & GM-hidden token rules.

signal toggled(active: bool)
signal mode_changed(mode: Mode)
signal pinned_zones_changed(zones: Array[Dictionary])
signal batch_health_applied(summary: Dictionary)

enum State {INACTIVE, PLACING_START, PLACING_WAYPOINT, PLACING_VOLUME_CENTER, PLACING_VOLUME_RADIUS}

enum Mode { LINE = 0, SPHERE = 1, CYLINDER = 2, CONE = 3, CUBE = 4, RAY = 5 }

const TERRAIN_COLLISION_LAYER: int = WaterSurface.WALKABLE_MASK
const TOKEN_COLLISION_LAYER: int = 2
const RAYCAST_LENGTH: float = 1000.0

const LINE_WIDTH_PX: float = 2.5
const DASH_LENGTH_PX: float = 8.0
const DASH_GAP_PX: float = 6.0
const ENDPOINT_RADIUS_PX: float = 5.0
const ELEVATION_THRESHOLD: float = 0.15

const HUD_CARD_EDGE_PX: float = 16.0
const HUD_CARD_TOP_PX: float = 144.0

var _camera: Camera3D
var _world_viewport: SubViewport
var _overlay_parent: Node
var _visibility_controller: VisibilityController = null
var _zones_sync: AoeZonesSync = null

var _grid_cell_size: float = LevelData.DEFAULT_GRID_CELL_SIZE
var _display_unit: String = LevelData.DEFAULT_DISPLAY_UNIT
var _display_unit_per_cell: float = LevelData.DEFAULT_DISPLAY_UNIT_PER_CELL

var _state: State = State.INACTIVE
var _mode: Mode = Mode.LINE

var _volume_center: Vector3 = Vector3.ZERO
var _volume_radius: float = 0.0
var _volume_yaw: float = 0.0
var _cone_angle_deg: float = AoeTemplate.DEFAULT_CONE_ANGLE_DEG
var _ray_width_m: float = AoeTemplate.DEFAULT_RAY_WIDTH_M
var _cube_anchored_edge: bool = true
var _has_locked_volume: bool = false
var _volume_overlay: VolumeOverlay
var _aoe_highlighted_tokens: Array[BoardToken] = []

var _waypoints: PackedVector3Array = PackedVector3Array()
var _preview_point: Vector3 = Vector3.ZERO
var _has_preview: bool = false

var _canvas_layer: CanvasLayer
var _draw_control: Control
var _total_label_panel: PanelContainer
var _total_label: Label
var _segment_label_pool: Array[PanelContainer] = []
var _hud_card: MeasureHudCard = null

var _cached_points: PackedVector3Array = PackedVector3Array()
var _screen_points: PackedVector2Array = PackedVector2Array()
var _point_seen: Array[bool] = []
var _screen_segments: Array[PackedVector2Array] = []
var _committed_count: int = 0
var _cursor_dot: Vector2 = Vector2.ZERO
var _show_cursor_dot: bool = false
var _needs_redraw: bool = false
var _preview_dirty: bool = false
var _last_view_key: Array = []


## Returns the next mode in the cycle: LINE -> SPHERE -> CYLINDER -> CONE -> CUBE -> RAY -> LINE.
static func advance_mode(current: Mode) -> Mode:
	return ((current + 1) % Mode.size()) as Mode


func _ready() -> void:
	set_process(false)
	process_priority = 1
	_ensure_zones_sync()


func _exit_tree() -> void:
	if is_instance_valid(_canvas_layer):
		_canvas_layer.queue_free()
	_canvas_layer = null
	_draw_control = null
	_hud_card = null


func _process(_delta: float) -> void:
	_check_camera_changed()
	if _preview_dirty:
		_preview_dirty = false
		_update_preview()
	if not _needs_redraw:
		return
	_needs_redraw = false
	_do_redraw()
	_update_label_positions()


func _ensure_zones_sync() -> AoeZonesSync:
	if _zones_sync == null or not is_instance_valid(_zones_sync):
		_zones_sync = AoeZonesSync.new()
		_zones_sync.name = "AoeZonesSync"
		_zones_sync.pinned_zones_changed.connect(_on_pinned_zones_changed)
		add_child(_zones_sync)
	return _zones_sync


func _on_pinned_zones_changed(zones: Array[Dictionary]) -> void:
	_sync_hud_card()
	pinned_zones_changed.emit(zones)


# ============================================================================
# Setup & Configuration
# ============================================================================


func setup(cam: Camera3D, viewport: SubViewport, overlay_parent: Node) -> void:
	_camera = cam
	_world_viewport = viewport
	_overlay_parent = overlay_parent
	_create_overlay(overlay_parent)
	_volume_overlay = VolumeOverlay.new()
	add_child(_volume_overlay)
	_volume_overlay.setup(cam, viewport, overlay_parent)
	_ensure_zones_sync().setup(cam, viewport, overlay_parent)


func set_visibility_controller(vc: VisibilityController) -> void:
	_visibility_controller = vc


func configure(grid_cell_size: float, display_unit: String, display_unit_per_cell: float) -> void:
	_grid_cell_size = grid_cell_size
	_display_unit = display_unit
	_display_unit_per_cell = display_unit_per_cell
	if _hud_card != null:
		_hud_card.configure_scale(grid_cell_size, display_unit, display_unit_per_cell)
	_ensure_zones_sync().configure(grid_cell_size, display_unit, display_unit_per_cell)
	_mark_dirty()


func on_map_clearing() -> void:
	if is_active():
		deactivate()
	_ensure_zones_sync().on_map_clearing()


# ============================================================================
# Public API
# ============================================================================


func is_active() -> bool:
	return _state != State.INACTIVE


func activate() -> void:
	if _state != State.INACTIVE:
		return
	_state = State.PLACING_START if _mode == Mode.LINE else State.PLACING_VOLUME_CENTER
	_waypoints.clear()
	_has_preview = false
	_has_locked_volume = false
	_clear_visuals()
	_push_measure_hints()
	set_process(true)
	_ensure_hud_card()
	if _hud_card != null:
		_hud_card.visible = true
		_position_hud_card()
		_sync_hud_card()
	toggled.emit(true)


func deactivate() -> void:
	_state = State.INACTIVE
	_waypoints.clear()
	_has_preview = false
	_has_locked_volume = false
	if _volume_overlay:
		_volume_overlay.clear()
	_clear_visuals()
	_clear_token_highlights()
	_ensure_zones_sync().broadcast_live_preview({}, false, true)
	_pop_measure_hints()
	if _hud_card != null:
		_hud_card.visible = false
	set_process(false)
	toggled.emit(false)


func toggle() -> void:
	if is_active():
		deactivate()
	else:
		activate()


func set_mode(target_mode: Mode) -> void:
	if _mode == target_mode:
		return
	var prev_mode := _mode
	_mode = target_mode
	if _state != State.INACTIVE:
		if prev_mode == Mode.LINE and _mode != Mode.LINE:
			if _state == State.PLACING_WAYPOINT and _waypoints.size() > 0:
				_volume_center = _waypoints[_waypoints.size() - 1]
				_waypoints.clear()
				_has_locked_volume = false
				_state = State.PLACING_VOLUME_RADIUS
			else:
				_waypoints.clear()
				_has_locked_volume = false
				_state = State.PLACING_VOLUME_CENTER
			_clear_visuals()
		elif _mode == Mode.LINE:
			_has_locked_volume = false
			_volume_radius = 0.0
			if _volume_overlay:
				_volume_overlay.clear()
			_clear_token_highlights()
			_ensure_zones_sync().broadcast_live_preview({}, false, true)
			_state = State.PLACING_START
		elif _has_locked_volume:
			_redraw_locked_volume()
		_update_hints()
		_sync_hud_card()
		_mark_dirty()
	mode_changed.emit(_mode)


func set_cone_angle(angle_deg: float) -> void:
	_cone_angle_deg = clampf(
		angle_deg, AoeTemplate.MIN_CONE_ANGLE_DEG, AoeTemplate.MAX_CONE_ANGLE_DEG
	)
	if _has_locked_volume and _mode == Mode.CONE:
		_redraw_locked_volume()
	_sync_hud_card()
	_mark_dirty()


func set_ray_width(width_m: float) -> void:
	_ray_width_m = clampf(width_m, AoeTemplate.MIN_WIDTH_M, AoeTemplate.MAX_WIDTH_M)
	if _has_locked_volume and _mode == Mode.RAY:
		_redraw_locked_volume()
	_sync_hud_card()
	_mark_dirty()


func set_cube_anchored_edge(anchored_edge: bool) -> void:
	_cube_anchored_edge = anchored_edge
	if _has_locked_volume and _mode == Mode.CUBE:
		_redraw_locked_volume()
	_sync_hud_card()
	_mark_dirty()


func active_aoe_spec() -> Dictionary:
	if _mode == Mode.LINE:
		return {}
	if _state == State.PLACING_VOLUME_RADIUS and _has_preview:
		var delta := _preview_point - _volume_center
		var dist := Vector2(delta.x, delta.z).length()
		if dist < AoeTemplate.MIN_RADIUS_M:
			return {}
		return _build_spec(_volume_center, dist, atan2(delta.z, delta.x))
	if _has_locked_volume and _volume_radius >= AoeTemplate.MIN_RADIUS_M:
		return _build_spec(_volume_center, _volume_radius, _volume_yaw)
	return {}


func get_hud_card() -> MeasureHudCard:
	return _hud_card


func pin_active_zone(label: String = "", tint: String = AoeTemplate.DEFAULT_TINT) -> Dictionary:
	var spec := active_aoe_spec()
	return _ensure_zones_sync().pin_zone(spec, label, tint, true) if not spec.is_empty() else {}


func pin_zone(
	spec: Dictionary,
	label: String = "",
	tint: String = AoeTemplate.DEFAULT_TINT,
	broadcast: bool = true,
	zone_id: String = "",
	owner_peer: int = -1
) -> Dictionary:
	return _ensure_zones_sync().pin_zone(spec, label, tint, broadcast, zone_id, owner_peer)


func remove_pinned_zone(zone_id: String, broadcast: bool = true) -> bool:
	return _ensure_zones_sync().remove_pinned_zone(zone_id, broadcast)


func clear_pinned_zones(broadcast: bool = true) -> void:
	_ensure_zones_sync().clear_pinned_zones(broadcast)


func get_pinned_zones() -> Array[Dictionary]:
	return _ensure_zones_sync().get_pinned_zones()


func pinned_zone_count() -> int:
	return _ensure_zones_sync().pinned_zone_count()


func receive_sync_bytes(bytes: PackedByteArray) -> bool:
	return _ensure_zones_sync().receive_sync_bytes(bytes)


func receive_client_sync_bytes(
	sender_id: int, bytes: PackedByteArray, now_override_s: float = -1.0
) -> bool:
	return _ensure_zones_sync().receive_client_sync_bytes(sender_id, bytes, now_override_s)


func get_remote_live_previews() -> Dictionary:
	return _ensure_zones_sync().get_remote_live_previews()


func is_late_joiner_connected() -> bool:
	return (
		_zones_sync != null
		and is_instance_valid(_zones_sync)
		and _zones_sync.is_late_joiner_connected()
	)


# ============================================================================
# FoW-Safe Token Queries & GM One-Click Batch Damage / Heal
# ============================================================================


func is_player_perspective() -> bool:
	if not NetworkManager.has_gm_access():
		return true
	if _visibility_controller != null and is_instance_valid(_visibility_controller):
		return _visibility_controller.is_player_perspective()
	return false


func get_tokens_in_spec(spec: Dictionary, include_hidden_for_gm: bool = false) -> Array[BoardToken]:
	var out: Array[BoardToken] = []
	if spec.is_empty():
		return out
	var player_view := is_player_perspective()
	var allow_hidden := include_hidden_for_gm and not player_view
	for node in _get_all_tokens():
		var token := node as BoardToken
		if token == null or not is_instance_valid(token) or token.rigid_body == null:
			continue
		if not _is_token_eligible_for_aoe(token, player_view, allow_hidden):
			continue
		if AoeTemplate.contains_point(spec, token.rigid_body.global_position):
			out.append(token)
	return out


func apply_batch_health_delta(
	amount: int,
	is_heal: bool,
	half_on_save: bool = false,
	spec_override: Dictionary = {},
	include_hidden: bool = false
) -> Dictionary:
	if not NetworkManager.has_gm_access() or not GameState.has_authority():
		return {"applied": 0, "effective_amount": 0, "tokens": [], "refused": "gm_only"}
	var clean_amt := maxi(0, amount)
	if clean_amt == 0:
		return {"applied": 0, "effective_amount": 0, "tokens": [], "refused": "zero_amount"}
	var spec := spec_override if not spec_override.is_empty() else active_aoe_spec()
	if spec.is_empty():
		return {"applied": 0, "effective_amount": 0, "tokens": [], "refused": "no_active_aoe"}
	var effective := int(floor(float(clean_amt) * 0.5)) if half_on_save else clean_amt
	if effective <= 0:
		return {"applied": 0, "effective_amount": 0, "tokens": [], "refused": "zero_effective"}

	var targets := get_tokens_in_spec(spec, include_hidden)
	var affected_ids: Array[String] = []
	for token in targets:
		if not is_heal and (not token.is_alive or token.current_health <= 0):
			continue
		if is_heal:
			token.heal(effective)
		else:
			token.take_damage(-effective)
		# TokenSpawner._on_token_property_changed already broadcasts on health_changed;
		# sync GameState directly only for standalone tokens not wired through TokenSpawner.
		if token.network_id != "" and GameState.has_token(token.network_id):
			GameState.sync_from_board_token(token)
		affected_ids.append(token.network_id if token.network_id != "" else token.token_name)

	var summary := {
		"applied": affected_ids.size(),
		"effective_amount": effective,
		"is_heal": is_heal,
		"half_on_save": half_on_save,
		"tokens": affected_ids,
		"refused": "",
	}
	if affected_ids.size() > 0:
		var sign_str := "+" if is_heal else "-"
		var half_str := " (half)" if half_on_save else ""
		var word := "token" if affected_ids.size() == 1 else "tokens"
		UIManager.show_info(
			(
				"Applied %s%d HP%s to %d %s"
				% [sign_str, effective, half_str, affected_ids.size(), word]
			)
		)
	batch_health_applied.emit(summary)
	return summary


static func _is_token_eligible_for_aoe(
	token: BoardToken, player_view: bool, allow_hidden: bool
) -> bool:
	if player_view:
		if token.is_hidden_by_fow() or not token.is_visible_to_players:
			return false
		if token.rigid_body != null and not token.rigid_body.visible:
			return false
		return true
	if not allow_hidden:
		if token.is_hidden_by_fow() or not token.is_visible_to_players:
			return false
	return true


# ============================================================================
# Input Handling
# ============================================================================


func handle_input(event: InputEvent) -> bool:
	if _state == State.INACTIVE:
		return false
	if event is InputEventMouseMotion:
		_preview_dirty = true
		return false
	if event is InputEventMouseButton:
		return _handle_mouse_button(event as InputEventMouseButton)
	if event is InputEventKey:
		return _handle_key(event as InputEventKey)
	return false


func _handle_mouse_button(event: InputEventMouseButton) -> bool:
	if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		return _handle_left_click(event.ctrl_pressed)
	if event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		_cancel_measurement()
		return true
	return false


func _handle_key(event: InputEventKey) -> bool:
	if not event.pressed or event.echo or _is_text_focused():
		return false
	if event.keycode == KEY_TAB:
		_cycle_mode()
		return true
	if event.keycode == KEY_ESCAPE:
		_cancel_measurement()
		return true
	if event.keycode == KEY_P and _mode != Mode.LINE:
		if not pin_active_zone().is_empty():
			AudioManager.play(&"tick")
		return true
	if event.keycode == KEY_BRACKETLEFT or event.keycode == KEY_BRACKETRIGHT:
		var dir := -1 if event.keycode == KEY_BRACKETLEFT else 1
		if _mode == Mode.CONE:
			set_cone_angle(
				AoeTemplate.step_preset(AoeTemplate.CONE_ANGLE_PRESETS, _cone_angle_deg, dir)
			)
			return true
		if _mode == Mode.RAY:
			set_ray_width(
				AoeTemplate.step_preset(AoeTemplate.RAY_WIDTH_PRESETS_M, _ray_width_m, dir)
			)
			return true
		if _mode == Mode.CUBE:
			set_cube_anchored_edge(not _cube_anchored_edge)
			return true
	return false


func _handle_left_click(ctrl_held: bool) -> bool:
	var hit := _raycast(ctrl_held)
	if hit == Vector3.INF:
		return false
	match _state:
		State.PLACING_START:
			_waypoints.clear()
			_waypoints.append(hit)
			_state = State.PLACING_WAYPOINT
			_mark_dirty()
			AudioManager.play(&"tick")
			return true
		State.PLACING_WAYPOINT:
			_waypoints.append(hit)
			_mark_dirty()
			AudioManager.play(&"tick")
			return true
		State.PLACING_VOLUME_CENTER:
			_volume_center = hit
			_volume_radius = 0.0
			_state = State.PLACING_VOLUME_RADIUS
			_update_hints()
			_mark_dirty()
			AudioManager.play(&"tick")
			return true
		State.PLACING_VOLUME_RADIUS:
			if _has_preview:
				var delta := _preview_point - _volume_center
				_volume_radius = Vector2(delta.x, delta.z).length()
				_volume_yaw = atan2(delta.z, delta.x)
				_has_locked_volume = _volume_radius >= AoeTemplate.MIN_RADIUS_M
				_state = State.PLACING_VOLUME_CENTER
				_update_hints()
				if _has_locked_volume:
					_redraw_locked_volume()
					_ensure_zones_sync().broadcast_live_preview(active_aoe_spec(), true, true)
				_sync_hud_card()
				_mark_dirty()
				AudioManager.play(&"tick")
			return true
	return false


func _cancel_measurement() -> void:
	if _state == State.PLACING_WAYPOINT and _waypoints.size() > 1:
		_waypoints.resize(_waypoints.size() - 1)
		_mark_dirty()
		if _waypoints.size() < 1:
			_state = State.PLACING_START
			if _total_label_panel:
				_total_label_panel.visible = false
			for panel in _segment_label_pool:
				panel.visible = false
	elif _state == State.PLACING_VOLUME_RADIUS:
		_state = State.PLACING_VOLUME_CENTER
		_has_preview = false
		if _volume_overlay:
			if _has_locked_volume:
				_redraw_locked_volume()
			else:
				_volume_overlay.clear()
				_ensure_zones_sync().broadcast_live_preview({}, false, true)
		_sync_hud_card()
		_mark_dirty()
	elif _state == State.PLACING_VOLUME_CENTER:
		if _has_locked_volume:
			_has_locked_volume = false
			_volume_radius = 0.0
			if _volume_overlay:
				_volume_overlay.clear()
			_clear_token_highlights()
			_ensure_zones_sync().broadcast_live_preview({}, false, true)
			_sync_hud_card()
			_mark_dirty()
		else:
			deactivate()
	elif (
		_state == State.PLACING_START
		or (_state == State.PLACING_WAYPOINT and _waypoints.size() <= 1)
	):
		deactivate()


func _update_preview() -> void:
	var hit: Vector3 = (
		_raycast_horizontal_plane(_volume_center.y)
		if _state == State.PLACING_VOLUME_RADIUS
		else _raycast(Input.is_key_pressed(KEY_CTRL))
	)
	_has_preview = hit != Vector3.INF
	if _has_preview:
		_preview_point = hit
	_mark_dirty()


func _mark_dirty() -> void:
	_needs_redraw = true


func _check_camera_changed() -> void:
	if not _camera:
		return
	var key := CameraRig.view_key(_camera)
	if key != _last_view_key:
		_last_view_key = key
		_mark_dirty()


func _is_text_focused() -> bool:
	var vp := get_viewport()
	if vp == null:
		return false
	var focused := vp.gui_get_focus_owner()
	return focused is LineEdit or focused is TextEdit


# ============================================================================
# Token Highlighting & Raycasting
# ============================================================================


func _get_all_tokens() -> Array[Node]:
	return get_tree().get_nodes_in_group(BoardToken.GROUP_NAME) if is_inside_tree() else []


func _token_in_volume(
	token_pos: Vector3, shape: VolumeOverlay.Shape, center: Vector3, radius: float
) -> bool:
	return AoeTemplate.contains_point(_build_spec(center, radius, _volume_yaw, shape), token_pos)


func _update_token_highlights_for_spec(
	spec: Dictionary, include_hidden_for_gm: bool = false
) -> void:
	var next := get_tokens_in_spec(spec, include_hidden_for_gm)
	for token in _aoe_highlighted_tokens:
		if is_instance_valid(token) and not next.has(token):
			token.remove_highlight()
	for token in next:
		if not _aoe_highlighted_tokens.has(token):
			token.add_highlight(ThemeColors.EMBER)
		else:
			token.set_highlight_color(ThemeColors.EMBER)
	_aoe_highlighted_tokens = next


func _clear_token_highlights() -> void:
	for token in _aoe_highlighted_tokens:
		if is_instance_valid(token):
			token.remove_highlight()
	_aoe_highlighted_tokens.clear()


func _raycast(include_tokens: bool = false) -> Vector3:
	if not _camera or not _world_viewport:
		return Vector3.INF
	var world: World3D = _world_viewport.find_world_3d()
	if not world or not world.direct_space_state:
		return Vector3.INF
	var space_state := world.direct_space_state
	var vp_mouse := _world_viewport.get_mouse_position()
	var from := _camera.project_ray_origin(vp_mouse)
	var to := from + _camera.project_ray_normal(vp_mouse) * maxf(RAYCAST_LENGTH, _camera.far)

	if include_tokens:
		var token_hit := _raycast_visible_token(space_state, from, to)
		if token_hit != Vector3.INF:
			return token_hit

	var terrain_hit := _raycast_layer(space_state, from, to, TERRAIN_COLLISION_LAYER)
	return terrain_hit.position if not terrain_hit.is_empty() else Vector3.INF


func _raycast_visible_token(
	space_state: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3
) -> Vector3:
	var player_view := is_player_perspective()
	var exclude: Array[RID] = []
	for _attempt in 8:
		var q := PhysicsRayQueryParameters3D.create(from, to)
		q.collision_mask = TOKEN_COLLISION_LAYER
		q.exclude = exclude
		var hit := space_state.intersect_ray(q)
		if hit.is_empty():
			return Vector3.INF
		var bt := _board_token_of(hit.get("collider"))
		if bt != null and _is_token_eligible_for_aoe(bt, player_view, not player_view):
			return Vector3(
				bt.rigid_body.global_position.x,
				(hit["position"] as Vector3).y,
				bt.rigid_body.global_position.z
			)
		var rid_v: Variant = hit.get("rid")
		if rid_v is RID and (rid_v as RID).is_valid():
			exclude.append(rid_v as RID)
		else:
			return Vector3.INF
	return Vector3.INF


static func _board_token_of(collider: Variant) -> BoardToken:
	if not collider is Node:
		return null
	var cur := collider as Node
	while cur != null:
		if cur is BoardToken:
			return cur as BoardToken
		cur = cur.get_parent()
	return null


func _raycast_layer(
	space_state: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, layer: int
) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = layer
	return space_state.intersect_ray(query)


func _raycast_horizontal_plane(y: float) -> Vector3:
	if not _camera or not _world_viewport:
		return Vector3.INF
	var vp_mouse := _world_viewport.get_mouse_position()
	var from := _camera.project_ray_origin(vp_mouse)
	var dir := _camera.project_ray_normal(vp_mouse)
	if abs(dir.y) < 0.001:
		return Vector3.INF
	var t := (y - from.y) / dir.y
	return from + dir * t if t >= 0.0 else Vector3.INF


# ============================================================================
# Distance, Spec Builders & 2D/3D Rendering
# ============================================================================


func _calculate_distances(points: PackedVector3Array) -> Dictionary:
	if points.size() < 2:
		return {horizontal = 0.0, elevation = 0.0, direct = 0.0}
	var total_h := 0.0
	var total_d := 0.0
	var total_elev := 0.0
	for i in range(1, points.size()):
		var a: Vector3 = points[i - 1]
		var b: Vector3 = points[i]
		total_h += Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z))
		total_d += a.distance_to(b)
		total_elev += b.y - a.y
	return {horizontal = total_h, elevation = total_elev, direct = total_d}


func _build_points() -> PackedVector3Array:
	var pts := _waypoints.duplicate()
	_committed_count = pts.size()
	if _has_preview and _state == State.PLACING_WAYPOINT:
		pts.append(_preview_point)
	return pts


func _current_volume_shape() -> VolumeOverlay.Shape:
	match _mode:
		Mode.SPHERE:
			return VolumeOverlay.Shape.SPHERE
		Mode.CYLINDER:
			return VolumeOverlay.Shape.CYLINDER
		Mode.CONE:
			return VolumeOverlay.Shape.CONE
		Mode.CUBE:
			return VolumeOverlay.Shape.CUBE
		Mode.RAY:
			return VolumeOverlay.Shape.RAY
		_:
			return VolumeOverlay.Shape.SPHERE


func _build_spec(
	center: Vector3, radius: float, yaw: float, shape_override: int = -1
) -> Dictionary:
	var shape := shape_override if shape_override >= 0 else int(_current_volume_shape())
	return AoeTemplate.make_spec(
		shape, center, radius, yaw, _cone_angle_deg, _ray_width_m, -1.0, _cube_anchored_edge
	)


func _clear_visuals() -> void:
	_screen_points.clear()
	_point_seen.clear()
	_screen_segments.clear()
	_cached_points.clear()
	_show_cursor_dot = false
	_committed_count = 0
	if _draw_control:
		_draw_control.queue_redraw()
	if _total_label_panel:
		_total_label_panel.visible = false
	for panel in _segment_label_pool:
		panel.visible = false


func _redraw_locked_volume() -> void:
	if not _volume_overlay or not _has_locked_volume:
		return
	var spec := _build_spec(_volume_center, _volume_radius, _volume_yaw)
	var label := AoeTemplate.format_readout(
		spec, _grid_cell_size, _display_unit_per_cell, _display_unit
	)
	_volume_overlay.show_spec(spec, label, false, ThemeColors.SUNFLOWER)


func _redraw_volume_preview() -> void:
	if not _volume_overlay or not _has_preview:
		return
	var spec := active_aoe_spec()
	if spec.is_empty():
		_volume_overlay.clear()
		return
	var label := AoeTemplate.format_readout(
		spec, _grid_cell_size, _display_unit_per_cell, _display_unit
	)
	_volume_overlay.show_spec(spec, label, true, ThemeColors.SUNFLOWER)


func _do_redraw() -> void:
	if _state != State.INACTIVE and _has_preview and _camera:
		var dot: Variant = CameraRig.screen_of(_camera, _preview_point)
		_show_cursor_dot = dot != null
		if dot != null:
			_cursor_dot = dot
	else:
		_show_cursor_dot = false

	if _mode != Mode.LINE:
		if _draw_control:
			_draw_control.queue_redraw()
		if _state == State.PLACING_VOLUME_RADIUS:
			_redraw_volume_preview()
		var spec := active_aoe_spec()
		if not spec.is_empty():
			var inc_hidden := (
				not is_player_perspective() and _hud_card != null and _hud_card.is_include_hidden()
			)
			_update_token_highlights_for_spec(spec, inc_hidden)
			_ensure_zones_sync().broadcast_live_preview(spec, true, false)
		else:
			if _volume_overlay:
				_volume_overlay.clear()
			_clear_token_highlights()
			_ensure_zones_sync().broadcast_live_preview({}, false, true)
		_sync_hud_card()
		return

	_cached_points = _build_points()
	if _cached_points.size() < 2:
		_screen_points.clear()
		_point_seen.clear()
		_screen_segments.clear()
		if _draw_control:
			_draw_control.queue_redraw()
		if _total_label_panel:
			_total_label_panel.visible = false
		for panel in _segment_label_pool:
			panel.visible = false
		return

	_screen_points.clear()
	_point_seen.clear()
	_screen_segments.clear()
	for pt in _cached_points:
		_screen_points.append(_camera.unproject_position(pt))
		_point_seen.append(not _camera.is_position_behind(pt))
	for i in range(_cached_points.size() - 1):
		_screen_segments.append(
			CameraRig.screen_segment(_camera, _cached_points[i], _cached_points[i + 1])
		)

	if _draw_control:
		_draw_control.queue_redraw()

	var segment_count := _cached_points.size() - 1
	var has_preview_seg := _cached_points.size() > _committed_count
	_ensure_segment_label_count(segment_count)
	for i in range(segment_count):
		var a: Vector3 = _cached_points[i]
		var b: Vector3 = _cached_points[i + 1]
		var h_dist := Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z))
		var panel: PanelContainer = _segment_label_pool[i]
		(panel.get_child(0) as Label).text = ScaleUtils.format_distance(
			h_dist, _grid_cell_size, _display_unit_per_cell, _display_unit
		)
		var is_preview_seg := has_preview_seg and i == segment_count - 1
		var seen: PackedVector2Array = _screen_segments[i]
		panel.visible = (
			seen.size() == 2 and (not is_preview_seg or seen[0].distance_to(seen[1]) > 80.0)
		)

	for i in range(segment_count, _segment_label_pool.size()):
		_segment_label_pool[i].visible = false

	if _total_label and _total_label_panel:
		var dists := _calculate_distances(_cached_points)
		_total_label.text = (
			ScaleUtils
			. format_distance_with_elevation(
				dists.horizontal,
				dists.elevation,
				dists.direct,
				_grid_cell_size,
				_display_unit_per_cell,
				_display_unit,
				ELEVATION_THRESHOLD,
			)
		)
		_total_label_panel.visible = segment_count >= 2


func _on_draw_control_draw() -> void:
	var line_col := ThemeColors.SUNFLOWER
	var preview_col := AoeTemplate.with_alpha(ThemeColors.SUNFLOWER, 0.5)
	if _show_cursor_dot:
		_draw_control.draw_circle(_cursor_dot, ENDPOINT_RADIUS_PX, line_col)
	if _screen_points.size() < 2:
		return
	for i in range(1, mini(_committed_count, _screen_points.size())):
		var seen: PackedVector2Array = _screen_segments[i - 1]
		if seen.size() == 2:
			_draw_dashed_line_2d(seen[0], seen[1], line_col)
	if _screen_points.size() > _committed_count:
		var last: PackedVector2Array = _screen_segments[_screen_points.size() - 2]
		if last.size() == 2:
			_draw_dashed_line_2d(last[0], last[1], preview_col)
	for i in _screen_points.size():
		if _point_seen[i]:
			_draw_control.draw_circle(_screen_points[i], ENDPOINT_RADIUS_PX, line_col)


func _draw_dashed_line_2d(from_pt: Vector2, to_pt: Vector2, color: Color) -> void:
	var visible := CameraRig.clip_line_to_rect(
		from_pt, to_pt, Rect2(Vector2.ZERO, _draw_control.size).grow(40.0)
	)
	if visible.size() < 2:
		return
	from_pt = visible[0]
	to_pt = visible[1]
	var total_dist := from_pt.distance_to(to_pt)
	if total_dist < 0.5:
		return
	var direction := (to_pt - from_pt) / total_dist
	var current := 0.0
	while current < total_dist:
		var dash_end := minf(current + DASH_LENGTH_PX, total_dist)
		_draw_control.draw_line(
			from_pt + direction * current,
			from_pt + direction * dash_end,
			color,
			LINE_WIDTH_PX,
			true
		)
		current += DASH_LENGTH_PX + DASH_GAP_PX


func _create_overlay(overlay_parent: Node) -> void:
	var overlay: Dictionary = MapOverlayUtils.create_overlay(
		overlay_parent, Constants.LAYER_MEASURE_OVERLAY, _on_draw_control_draw
	)
	_canvas_layer = overlay.canvas_layer
	_draw_control = overlay.draw_control

	var total: Dictionary = MapOverlayUtils.create_label_panel(20)
	_total_label_panel = total.panel
	_total_label = total.label
	_canvas_layer.add_child(_total_label_panel)
	_draw_control.resized.connect(_position_hud_card)


func _ensure_hud_card() -> void:
	if _hud_card != null or _canvas_layer == null:
		return
	_hud_card = MeasureHudCard.new()
	_hud_card.configure_scale(_grid_cell_size, _display_unit, _display_unit_per_cell)
	_hud_card.mode_selected.connect(func(m: int) -> void: set_mode(m as Mode))
	_hud_card.cone_angle_selected.connect(set_cone_angle)
	_hud_card.ray_width_selected.connect(set_ray_width)
	_hud_card.cube_anchor_toggled.connect(set_cube_anchored_edge)
	_hud_card.pin_zone_requested.connect(
		func(lbl: String, tint: String) -> void: pin_active_zone(lbl, tint)
	)
	_hud_card.unpin_zone_requested.connect(func(zid: String) -> void: remove_pinned_zone(zid, true))
	_hud_card.clear_pinned_requested.connect(func() -> void: clear_pinned_zones(true))
	_hud_card.include_hidden_toggled.connect(
		func(_on: bool) -> void:
			var spec := active_aoe_spec()
			if not spec.is_empty():
				var inc := not is_player_perspective() and _hud_card.is_include_hidden()
				_update_token_highlights_for_spec(spec, inc)
			_sync_hud_card()
	)
	_hud_card.batch_health_requested.connect(
		func(amt: int, heal_flag: bool, half: bool, inc_hid: bool) -> void:
			apply_batch_health_delta(amt, heal_flag, half, {}, inc_hid)
	)
	_canvas_layer.add_child(_hud_card)


func _position_hud_card() -> void:
	if _hud_card == null or _draw_control == null or _draw_control.size.x <= 0.0:
		return
	_hud_card.position = Vector2(
		maxf(HUD_CARD_EDGE_PX, _draw_control.size.x - MeasureHudCard.CARD_W - HUD_CARD_EDGE_PX),
		HUD_CARD_TOP_PX
	)


func _sync_hud_card() -> void:
	if _hud_card == null:
		return
	var spec := active_aoe_spec()
	var is_gm := not is_player_perspective()
	var inc_hidden := is_gm and _hud_card.is_include_hidden()
	var affected := get_tokens_in_spec(spec, inc_hidden).size() if not spec.is_empty() else 0
	var sync := _ensure_zones_sync()
	_hud_card.sync_state(
		int(_mode),
		_cone_angle_deg,
		_ray_width_m,
		_cube_anchored_edge,
		not spec.is_empty(),
		affected,
		is_gm,
		sync.get_pinned_zones(),
		sync.local_peer_id()
	)


func _ensure_segment_label_count(count: int) -> void:
	while _segment_label_pool.size() < count:
		var result: Dictionary = MapOverlayUtils.create_label_panel(14)
		var panel: PanelContainer = result.panel
		_canvas_layer.add_child(panel)
		_segment_label_pool.append(panel)


func _update_label_positions() -> void:
	if not _camera or _cached_points.size() < 2:
		return
	var segment_count := _cached_points.size() - 1
	for i in range(mini(mini(segment_count, _segment_label_pool.size()), _screen_segments.size())):
		var panel: PanelContainer = _segment_label_pool[i]
		if not panel.visible:
			continue
		var seen: PackedVector2Array = _screen_segments[i]
		if seen.size() == 2:
			seen = CameraRig.clip_line_to_rect(
				seen[0], seen[1], Rect2(Vector2.ZERO, _draw_control.size)
			)
		if seen.size() < 2:
			panel.visible = false
			continue
		var screen_pos := (seen[0] + seen[1]) * 0.5
		screen_pos.y -= 24.0
		panel.position = screen_pos - panel.size * 0.5

	if _total_label_panel and _total_label_panel.visible:
		var end_screen: Variant = CameraRig.screen_of(
			_camera, _cached_points[_cached_points.size() - 1]
		)
		_total_label_panel.visible = end_screen != null
		if end_screen != null:
			var screen_pos: Vector2 = end_screen
			screen_pos.y -= 40.0
			_total_label_panel.position = screen_pos - _total_label_panel.size * 0.5


# ============================================================================
# Input Hints
# ============================================================================


func _push_measure_hints() -> void:
	_update_hints()


func _update_hints() -> void:
	UIManager.set_tool_hints(hints_for(_mode, _state))


static func hints_for(mode: Mode, state: State) -> Array[Dictionary]:
	var hints: Array[Dictionary] = []
	if mode == Mode.LINE:
		hints.append(_hint(&"snap_token", "Snap"))
	elif state != State.PLACING_VOLUME_CENTER:
		hints.append(_hint(&"place_point", "Lock radius"))
	hints.append(_hint(&"cycle_mode", "Shape"))
	hints.append(_hint(&"done", "Done"))
	return hints


static func _hint(action_id: StringName, action: String) -> Dictionary:
	return {"key": InputProfile.label(action_id), "action": action}


func _pop_measure_hints() -> void:
	UIManager.clear_tool_hints()


func _cycle_mode() -> void:
	set_mode(advance_mode(_mode))
