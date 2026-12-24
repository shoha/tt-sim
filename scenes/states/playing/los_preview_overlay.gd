class_name LosPreviewOverlay
extends Node

## 3D Line-of-Sight & Cover Sightline Preview tool for Play mode.
##
## Uses `TTVisibilityNative.test_los_3d` (through `VisibilityController.test_los_3d`, including
## map walls, multi-story slabs/openings, structures, caves, and terrain heightfield ridges, with
## clean GDScript fallback) to cast eye-to-target sightlines from a selected token (or origin point)
## to the hovered token or cursor point.
##
## Renders a color-coded sightline on a screen-space CanvasLayer above the lo-fi shader:
##   - Clear: emerald (`ThemeColors.MINT`)
##   - Partial Cover: amber (`ThemeColors.OCHRE_LIGHT`) + obstruction marker
##   - Blocked: crimson (`ThemeColors.REFUSAL_RED`) + exact 3D obstruction point & distance readout

signal toggled(active: bool)
signal result_updated(result: Dictionary)

enum Status { CLEAR = 0, PARTIAL_COVER = 1, BLOCKED = 2 }

const TERRAIN_COLLISION_LAYER: int = WaterSurface.WALKABLE_MASK
const TOKEN_COLLISION_LAYER: int = 2
const RAYCAST_LENGTH: float = 1000.0
const DEFAULT_EYE_HEIGHT_M: float = FowField.EYE_HEIGHT_M
const DEFAULT_TARGET_HEIGHT_M: float = 1.6
const SHOULDER_OFFSET_M: float = 0.30
const ELEVATION_THRESHOLD_M: float = 0.15

const LINE_WIDTH_PX: float = 3.0
const HALO_WIDTH_PX: float = 5.5
const DASH_LEN_PX: float = 8.0
const DASH_GAP_PX: float = 6.0
const MARKER_RADIUS_PX: float = 6.0
const HIT_CROSS_PX: float = 7.0

var _camera: Camera3D = null
var _world_viewport: SubViewport = null
var _visibility: VisibilityController = null

var _grid_cell_size: float = LevelData.DEFAULT_GRID_CELL_SIZE
var _display_unit: String = LevelData.DEFAULT_DISPLAY_UNIT
var _display_unit_per_cell: float = LevelData.DEFAULT_DISPLAY_UNIT_PER_CELL

var _active: bool = false
var _observer_token: BoardToken = null
var _origin_ground: Vector3 = Vector3.INF
var _target_ground: Vector3 = Vector3.INF
var _target_token: BoardToken = null
var _pinned_target: bool = false
var _preview_dirty: bool = false
var _needs_redraw: bool = false
var _last_view_key: Array = []
var _last_result: Dictionary = {}

var _canvas_layer: CanvasLayer = null
var _draw_control: Control = null


func _ready() -> void:
	set_process(false)
	process_priority = 1


func _exit_tree() -> void:
	if is_instance_valid(_canvas_layer):
		_canvas_layer.queue_free()
	_canvas_layer = null
	_draw_control = null


## Initializes camera, SubViewport, overlay parent, and the active VisibilityController.
func setup(
	cam: Camera3D,
	viewport: SubViewport,
	overlay_parent: Node,
	visibility_controller: VisibilityController
) -> void:
	_camera = cam
	_world_viewport = viewport
	_visibility = visibility_controller
	if not is_instance_valid(_canvas_layer) and overlay_parent != null:
		var created: Dictionary = MapOverlayUtils.create_overlay(
			overlay_parent, Constants.LAYER_MEASURE_OVERLAY, _on_draw
		)
		_canvas_layer = created["canvas_layer"]
		_draw_control = created["draw_control"]


## Updates map display scale used for distance readouts.
func configure(grid_cell_size: float, display_unit: String, display_unit_per_cell: float) -> void:
	_grid_cell_size = grid_cell_size
	_display_unit = display_unit
	_display_unit_per_cell = display_unit_per_cell
	_needs_redraw = true


## True while the 3D Sightline tool is active.
func is_active() -> bool:
	return _active


## Activates the sightline preview, optionally binding `observer` immediately.
func activate(observer: BoardToken = null) -> void:
	if observer != null and is_instance_valid(observer):
		set_observer_token(observer)
	elif not is_instance_valid(_observer_token):
		_pick_default_observer()
	if _active:
		_needs_redraw = true
		return
	_active = true
	_pinned_target = false
	_target_ground = Vector3.INF
	_target_token = null
	_last_result = {}
	_preview_dirty = true
	_needs_redraw = true
	set_process(true)
	_push_hints()
	toggled.emit(true)


## Deactivates the sightline preview and clears all drawn overlays.
func deactivate() -> void:
	if not _active:
		return
	_active = false
	_pinned_target = false
	_target_ground = Vector3.INF
	_target_token = null
	_last_result = {}
	_preview_dirty = false
	_needs_redraw = false
	set_process(false)
	if _draw_control != null:
		_draw_control.queue_redraw()
	UIManager.clear_tool_hints()
	toggled.emit(false)


## Toggles the sightline preview on or off.
func toggle(observer: BoardToken = null) -> void:
	if _active:
		deactivate()
	else:
		activate(observer)


## Binds `token` as the sightline's observer origin.
func set_observer_token(token: BoardToken) -> void:
	_observer_token = token
	if is_instance_valid(token):
		_origin_ground = _token_pos(token)
	else:
		_origin_ground = Vector3.INF
	_needs_redraw = true


## Returns the most recently evaluated LOS result dictionary.
func last_result() -> Dictionary:
	return _last_result


# =============================================================================
# 3D LINE-OF-SIGHT & COVER EVALUATION (PURE / TESTABLE)
# =============================================================================


## Direct 3D eye-to-target LOS check via `VisibilityController.test_los_3d` (which uses
## `TTVisibilityNative.test_los_3d` + terrain heightfield ridge checks).
func evaluate_los(eye: Vector3, target: Vector3) -> Dictionary:
	var raw := _test_los_segment(eye, target)
	var visible := bool(raw.get("visible", true))
	var hit_point: Vector3 = raw.get("hit_point", target)
	var hit_t := float(raw.get("hit_t", 1.0))
	var hit_kind := int(raw.get("hit_kind", VisibilityNative.HIT_NONE))
	var status := Status.CLEAR if visible else Status.BLOCKED
	var result := {
		"status": status,
		"label": status_label(status),
		"eye": eye,
		"target": target,
		"hit_point": hit_point,
		"hit_t": hit_t,
		"hit_kind": hit_kind,
		"distance_m": eye.distance_to(target),
		"horizontal_m": Vector2(eye.x, eye.z).distance_to(Vector2(target.x, target.z)),
		"elevation_m": target.y - eye.y,
		"clear_rays": 1 if visible else 0,
		"total_rays": 1,
	}
	_last_result = result
	result_updated.emit(result)
	return result


## Multi-point 3D cover evaluation from `observer_ground` (eye height `eye_height_m`) to a
## standing target at `target_ground` (height `target_height_m`). Distinguishes:
##   - Clear (all 5 body rays unobstructed)
##   - Partial Cover (1..4 body rays unobstructed, e.g. low parapet / wall corner / hill crest)
##   - Blocked (all 5 body rays obstructed)
func evaluate_target_cover(
	observer_ground: Vector3,
	target_ground: Vector3,
	eye_height_m := DEFAULT_EYE_HEIGHT_M,
	target_height_m := DEFAULT_TARGET_HEIGHT_M
) -> Dictionary:
	var eye := observer_ground + Vector3(0.0, eye_height_m, 0.0)
	var chest_y := target_height_m * 0.68
	var head_y := target_height_m * 0.94
	var low_y := target_height_m * 0.30
	var chest := target_ground + Vector3(0.0, chest_y, 0.0)
	var to_target := Vector2(
		target_ground.x - observer_ground.x, target_ground.z - observer_ground.z
	)
	var perp2 := (
		Vector2(-to_target.y, to_target.x).normalized()
		if to_target.length_squared() > 1e-4
		else Vector2(1.0, 0.0)
	)
	var shoulder := Vector3(perp2.x, 0.0, perp2.y) * SHOULDER_OFFSET_M
	var samples: Array[Vector3] = [
		chest,
		target_ground + Vector3(0.0, head_y, 0.0),
		chest + shoulder,
		chest - shoulder,
		target_ground + Vector3(0.0, low_y, 0.0),
	]
	var clear_count := 0
	var primary_raw: Dictionary = {}
	var first_block: Dictionary = {}
	for i in samples.size():
		var r := _test_los_segment(eye, samples[i])
		if i == 0:
			primary_raw = r
		if bool(r.get("visible", true)):
			clear_count += 1
		elif first_block.is_empty():
			first_block = r
	var status: Status
	var chosen_block := primary_raw if not bool(primary_raw.get("visible", true)) else first_block
	if clear_count == samples.size():
		status = Status.CLEAR
	elif clear_count > 0:
		status = Status.PARTIAL_COVER
	else:
		status = Status.BLOCKED
	var hit_point: Vector3 = (
		chest if status == Status.CLEAR else chosen_block.get("hit_point", chest)
	)
	var hit_t := 1.0 if status == Status.CLEAR else float(chosen_block.get("hit_t", 1.0))
	var hit_kind := (
		VisibilityNative.HIT_NONE
		if status == Status.CLEAR
		else int(chosen_block.get("hit_kind", VisibilityNative.HIT_NONE))
	)
	var result := {
		"status": status,
		"label": status_label(status),
		"eye": eye,
		"target": chest,
		"hit_point": hit_point,
		"hit_t": hit_t,
		"hit_kind": hit_kind,
		"distance_m": eye.distance_to(chest),
		"horizontal_m": Vector2(eye.x, eye.z).distance_to(Vector2(chest.x, chest.z)),
		"elevation_m": target_ground.y - observer_ground.y,
		"clear_rays": clear_count,
		"total_rays": samples.size(),
	}
	_last_result = result
	result_updated.emit(result)
	return result


## Human-readable status text for `status`.
static func status_label(status: Status) -> String:
	match status:
		Status.CLEAR:
			return "Clear"
		Status.PARTIAL_COVER:
			return "Partial Cover"
		_:
			return "Blocked"


## Theme-compliant sightline stroke color for `status` (zero raw Color literals).
static func status_color(status: Status) -> Color:
	match status:
		Status.CLEAR:
			return ThemeColors.MINT
		Status.PARTIAL_COVER:
			return ThemeColors.OCHRE_LIGHT
		_:
			return ThemeColors.REFUSAL_RED


# =============================================================================
# INPUT & PER-FRAME DEFERRED PREVIEW
# =============================================================================


## Handles modal sightline input. Returns true when consumed.
func handle_input(event: InputEvent) -> bool:
	if not _active:
		return false
	if event is InputEventMouseMotion:
		if not _pinned_target:
			_preview_dirty = true
		return false
	if event is InputEventKey and event.pressed and not event.echo:
		if (event as InputEventKey).keycode == KEY_ESCAPE:
			_cancel_or_exit()
			return true
		return false
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_cancel_or_exit()
			return true
		if mb.button_index == MOUSE_BUTTON_LEFT:
			return _handle_left_click()
	return false


func _cancel_or_exit() -> void:
	if _pinned_target:
		_pinned_target = false
		_preview_dirty = true
		return
	deactivate()


func _handle_left_click() -> bool:
	var picked := _raycast_under_cursor()
	var hit_token: BoardToken = picked["token"]
	var hit_pos: Vector3 = picked["pos"]
	if hit_token != null and is_instance_valid(hit_token):
		set_observer_token(hit_token)
		_pinned_target = false
		_preview_dirty = true
		AudioManager.play(&"tick")
		return true
	if hit_pos == Vector3.INF:
		return false
	if _origin_ground == Vector3.INF:
		_observer_token = null
		_origin_ground = hit_pos
		_pinned_target = false
		_preview_dirty = true
		AudioManager.play(&"tick")
		return true
	_pinned_target = not _pinned_target
	_target_ground = hit_pos
	_target_token = null
	_recompute_live_result()
	AudioManager.play(&"tick")
	return true


func _process(_delta: float) -> void:
	if not _active:
		set_process(false)
		return
	if is_instance_valid(_observer_token):
		var live_pos := _token_pos(_observer_token)
		if live_pos.distance_squared_to(_origin_ground) > 1e-4:
			_origin_ground = live_pos
			_preview_dirty = true
	if _camera != null:
		var key := CameraRig.view_key(_camera)
		if key != _last_view_key:
			_last_view_key = key
			_needs_redraw = true
	if _preview_dirty and not _pinned_target:
		_preview_dirty = false
		var picked := _raycast_under_cursor()
		_target_token = picked["token"]
		_target_ground = picked["pos"]
		_recompute_live_result()
	if _needs_redraw:
		_needs_redraw = false
		if _draw_control != null:
			_draw_control.queue_redraw()


func _recompute_live_result() -> void:
	if _origin_ground == Vector3.INF or _target_ground == Vector3.INF:
		_last_result = {}
		_needs_redraw = true
		return
	var eye_h := _observer_eye_height()
	var tgt_h := _target_height()
	evaluate_target_cover(_origin_ground, _target_ground, eye_h, tgt_h)
	_needs_redraw = true


func _observer_eye_height() -> float:
	if is_instance_valid(_observer_token):
		var sy := clampf(_observer_token.get_logical_scale().y, 0.5, 3.0)
		return clampf(DEFAULT_EYE_HEIGHT_M * sy, 0.6, 4.0)
	return DEFAULT_EYE_HEIGHT_M


func _target_height() -> float:
	if is_instance_valid(_target_token):
		var sy := clampf(_target_token.get_logical_scale().y, 0.5, 3.0)
		return clampf(DEFAULT_TARGET_HEIGHT_M * sy, 0.6, 4.0)
	return DEFAULT_TARGET_HEIGHT_M


# =============================================================================
# DRAWING
# =============================================================================


func _on_draw() -> void:
	if not _active or _camera == null or _draw_control == null:
		return
	if _last_result.is_empty():
		if _origin_ground != Vector3.INF:
			var sp: Variant = CameraRig.screen_of(_camera, _origin_ground + Vector3(0.0, 1.5, 0.0))
			if sp != null:
				_draw_control.draw_circle(sp as Vector2, MARKER_RADIUS_PX + 2.0, ThemeColors.INK)
				_draw_control.draw_circle(sp as Vector2, MARKER_RADIUS_PX, ThemeColors.MINT)
		return
	var status: Status = _last_result["status"]
	var col := status_color(status)
	var eye: Vector3 = _last_result["eye"]
	var target: Vector3 = _last_result["target"]
	var hit_pt: Vector3 = _last_result["hit_point"]

	if status == Status.CLEAR:
		_draw_segment_3d(eye, target, col, false)
	else:
		_draw_segment_3d(eye, hit_pt, col, false)
		_draw_segment_3d(hit_pt, target, col, true)
		_draw_obstruction_marker(hit_pt, col)

	var eye_sp: Variant = CameraRig.screen_of(_camera, eye)
	if eye_sp != null:
		_draw_control.draw_circle(eye_sp as Vector2, MARKER_RADIUS_PX + 2.0, ThemeColors.INK)
		_draw_control.draw_circle(eye_sp as Vector2, MARKER_RADIUS_PX, col)
	var tgt_sp: Variant = CameraRig.screen_of(_camera, target)
	if tgt_sp != null:
		_draw_control.draw_circle(tgt_sp as Vector2, MARKER_RADIUS_PX + 2.0, ThemeColors.INK)
		_draw_control.draw_circle(tgt_sp as Vector2, MARKER_RADIUS_PX, col)
		_draw_readout_chip(tgt_sp as Vector2, status, col)


func _draw_segment_3d(a: Vector3, b: Vector3, col: Color, dashed: bool) -> void:
	var seg := CameraRig.screen_segment(_camera, a, b)
	if seg.size() < 2:
		return
	var clipped := CameraRig.clip_line_to_rect(
		seg[0], seg[1], Rect2(Vector2.ZERO, _draw_control.size).grow(40.0)
	)
	if clipped.size() < 2:
		return
	if not dashed:
		_draw_control.draw_line(clipped[0], clipped[1], ThemeColors.INK, HALO_WIDTH_PX, true)
		_draw_control.draw_line(clipped[0], clipped[1], col, LINE_WIDTH_PX, true)
		return
	var dist := clipped[0].distance_to(clipped[1])
	if dist < 0.5:
		return
	var dir := (clipped[1] - clipped[0]) / dist
	var cur := 0.0
	while cur < dist:
		var fin := minf(cur + DASH_LEN_PX, dist)
		var p0 := clipped[0] + dir * cur
		var p1 := clipped[0] + dir * fin
		_draw_control.draw_line(p0, p1, ThemeColors.INK, HALO_WIDTH_PX * 0.85, true)
		_draw_control.draw_line(p0, p1, col, LINE_WIDTH_PX * 0.85, true)
		cur += DASH_LEN_PX + DASH_GAP_PX


func _draw_obstruction_marker(hit_pt: Vector3, col: Color) -> void:
	var sp: Variant = CameraRig.screen_of(_camera, hit_pt)
	if sp == null:
		return
	var p := sp as Vector2
	var d := Vector2(HIT_CROSS_PX, HIT_CROSS_PX)
	var d2 := Vector2(HIT_CROSS_PX, -HIT_CROSS_PX)
	_draw_control.draw_circle(p, HIT_CROSS_PX + 3.0, ThemeColors.INK)
	_draw_control.draw_line(p - d, p + d, col, 2.8, true)
	_draw_control.draw_line(p - d2, p + d2, col, 2.8, true)


func _draw_readout_chip(at_screen: Vector2, status: Status, col: Color) -> void:
	var dist_m := float(_last_result.get("distance_m", 0.0))
	var dist_str := ScaleUtils.format_distance(
		dist_m, _grid_cell_size, _display_unit_per_cell, _display_unit
	)
	var text := "%s · %s" % [status_label(status), dist_str]
	if status != Status.CLEAR:
		var hit_d := (_last_result["eye"] as Vector3).distance_to(
			_last_result["hit_point"] as Vector3
		)
		var hit_str := ScaleUtils.format_distance(
			hit_d, _grid_cell_size, _display_unit_per_cell, _display_unit
		)
		text += " (hit %s)" % hit_str
	var elev := float(_last_result.get("elevation_m", 0.0))
	if absf(elev) >= ELEVATION_THRESHOLD_M:
		var elev_str := ScaleUtils.format_distance(
			absf(elev), _grid_cell_size, _display_unit_per_cell, _display_unit
		)
		text += " %s%s" % ["+" if elev > 0.0 else "-", elev_str]
	var sz := MapOverlayUtils.chip_size(_draw_control, text)
	var pos := at_screen + Vector2(-sz.x * 0.5, -sz.y - 18.0)
	pos.x = clampf(pos.x, 8.0, maxf(8.0, _draw_control.size.x - sz.x - 8.0))
	pos.y = clampf(pos.y, 8.0, maxf(8.0, _draw_control.size.y - sz.y - 8.0))
	MapOverlayUtils.draw_chip(_draw_control, pos, text, col)


# =============================================================================
# INTERNALS
# =============================================================================


func _test_los_segment(eye: Vector3, target: Vector3) -> Dictionary:
	if _visibility != null and is_instance_valid(_visibility):
		return _visibility.test_los_3d(eye, target)
	return VisibilityNative.test_los_3d(eye, target, PackedFloat32Array(), [])


## True when `bt` is visible to the local perspective and allowed to be picked/snapped by the LOS
## tool (never leaks FoW-hidden tokens or GM-hidden tokens in Player view).
func is_token_pickable_for_los(bt: BoardToken) -> bool:
	if bt == null or not is_instance_valid(bt):
		return false
	if bt.rigid_body == null or not is_instance_valid(bt.rigid_body):
		return false
	if not bt.rigid_body.visible or bt.is_hidden_by_fow():
		return false
	var player_view := (
		_visibility.is_player_perspective()
		if _visibility != null and is_instance_valid(_visibility)
		else not NetworkManager.has_gm_access()
	)
	if player_view and not bt.is_visible_to_players:
		return false
	return true


func _pick_default_observer() -> void:
	if not is_inside_tree():
		return
	var tokens := get_tree().get_nodes_in_group(BoardToken.GROUP_NAME)
	var fallback: BoardToken = null
	for node in tokens:
		var t := node as BoardToken
		if t == null or not is_instance_valid(t) or not t.is_alive:
			continue
		if not is_token_pickable_for_los(t):
			continue
		if t.is_highlighted:
			set_observer_token(t)
			return
		if t.is_player_controlled and fallback == null:
			fallback = t
	if fallback != null:
		set_observer_token(fallback)
		return
	for node in tokens:
		var t := node as BoardToken
		if (
			t != null
			and is_instance_valid(t)
			and t.is_alive
			and t.is_visible_to_players
			and is_token_pickable_for_los(t)
		):
			set_observer_token(t)
			return


func _raycast_under_cursor() -> Dictionary:
	if _camera == null or _world_viewport == null:
		return {"token": null, "pos": Vector3.INF}
	var world := _world_viewport.find_world_3d()
	if world == null or world.direct_space_state == null:
		return {"token": null, "pos": Vector3.INF}
	var space := world.direct_space_state
	var mouse := _world_viewport.get_mouse_position()
	var from := _camera.project_ray_origin(mouse)
	var reach := maxf(RAYCAST_LENGTH, _camera.far)
	var to := from + _camera.project_ray_normal(mouse) * reach

	# Skip FoW-hidden and GM-hidden tokens (in Player view) so cursor raycasts never reveal or
	# snap onto invisible tokens; fall through cleanly to visible tokens behind them or terrain.
	var exclude: Array[RID] = []
	for _attempt in 8:
		var tok_q := PhysicsRayQueryParameters3D.create(from, to)
		tok_q.collision_mask = TOKEN_COLLISION_LAYER
		tok_q.exclude = exclude
		var tok_hit := space.intersect_ray(tok_q)
		if tok_hit.is_empty():
			break
		var col: Variant = tok_hit.get("collider")
		var bt := _board_token_of(col)
		if is_token_pickable_for_los(bt):
			return {"token": bt, "pos": _token_pos(bt)}
		var hit_rid: Variant = tok_hit.get("rid")
		if hit_rid is RID and (hit_rid as RID).is_valid():
			exclude.append(hit_rid as RID)
		else:
			break

	var ter_q := PhysicsRayQueryParameters3D.create(from, to)
	ter_q.collision_mask = TERRAIN_COLLISION_LAYER
	var ter_hit := space.intersect_ray(ter_q)
	if not ter_hit.is_empty():
		return {"token": null, "pos": ter_hit["position"] as Vector3}
	return {"token": null, "pos": Vector3.INF}


static func _board_token_of(collider: Variant) -> BoardToken:
	if not collider is Node:
		return null
	var cur := collider as Node
	while cur != null:
		if cur is BoardToken:
			return cur as BoardToken
		cur = cur.get_parent()
	return null


static func _token_pos(token: BoardToken) -> Vector3:
	if token.rigid_body != null and is_instance_valid(token.rigid_body):
		return token.rigid_body.global_position
	return token.global_position


func _push_hints() -> void:
	(
		UIManager
		. set_tool_hints(
			[
				{"key": "Click", "action": "Pick token / pin"},
				{"key": "L", "action": "Done"},
			]
		)
	)
