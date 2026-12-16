class_name MeasureTool
extends Node

## Measurement tool for the game map.
## Allows players to measure distances between points on the terrain (or tokens).
##
## Usage:
##   1. Call setup() after instantiation to provide camera, viewport, and overlay parent.
##   2. Call configure() after a level loads to provide scale settings.
##   3. GameMap feeds input via handle_input() — returns true if the event was consumed.
##
## Modes: LINE (default), SPHERE, CYLINDER — Tab cycles between them.
##
## State machine (LINE mode):
##   INACTIVE ──(activate)──► PLACING_START ──(click)──► PLACING_WAYPOINT
##   PLACING_WAYPOINT ──(click)──► PLACING_WAYPOINT (adds waypoint)
##   PLACING_WAYPOINT / PLACING_START ──(RMB/Esc)──► INACTIVE
##
## State machine (SPHERE / CYLINDER modes):
##   INACTIVE ──(activate)──► PLACING_VOLUME_CENTER ──(click)──► PLACING_VOLUME_RADIUS
##   PLACING_VOLUME_RADIUS ──(click)──► PLACING_VOLUME_CENTER (locks radius)
##   PLACING_VOLUME_RADIUS ──(RMB/Esc)──► PLACING_VOLUME_CENTER (cancel preview)
##   PLACING_VOLUME_CENTER ──(RMB/Esc, no lock)──► INACTIVE
##   PLACING_VOLUME_CENTER ──(RMB/Esc, locked)──► PLACING_VOLUME_CENTER (clears lock)

signal toggled(active: bool)

enum State {INACTIVE, PLACING_START, PLACING_WAYPOINT, PLACING_VOLUME_CENTER, PLACING_VOLUME_RADIUS}

enum Mode { LINE, SPHERE, CYLINDER }

## Ground and water surfaces (WaterSurface.WALKABLE_MASK): a point over a river is on its
## surface, where the grid is, not on the bed under it.
const TERRAIN_COLLISION_LAYER: int = WaterSurface.WALKABLE_MASK
const TOKEN_COLLISION_LAYER: int = 2
## Long enough from a ray origin on the camera's near plane, which stands behind the camera
## (CameraController._hold_near_plane_over_canopies), to the far edge of a zoomed-out view.
const RAYCAST_LENGTH: float = 1000.0

## Color used to highlight tokens inside the active volume
const AOE_HIGHLIGHT_COLOR := Color(1.0, 0.45, 0.1, 1.0)

## 2D visual constants (pixel units — rendered on a CanvasLayer above the lo-fi shader)
const LINE_WIDTH_PX: float = 2.5
const DASH_LENGTH_PX: float = 8.0
const DASH_GAP_PX: float = 6.0
const ENDPOINT_RADIUS_PX: float = 5.0
const LINE_COLOR := Color(1.0, 0.85, 0.2, 1.0)
const PREVIEW_LINE_COLOR := Color(1.0, 0.85, 0.2, 0.5)
const ENDPOINT_COLOR := Color(1.0, 0.85, 0.2, 1.0)

## Elevation threshold — below this delta (in world meters), treat as flat.
const ELEVATION_THRESHOLD: float = 0.15

## References — set once via setup()
var _camera: Camera3D
var _world_viewport: SubViewport

## Scale configuration — updated via configure()
var _grid_cell_size: float = LevelData.DEFAULT_GRID_CELL_SIZE
var _display_unit: String = LevelData.DEFAULT_DISPLAY_UNIT
var _display_unit_per_cell: float = LevelData.DEFAULT_DISPLAY_UNIT_PER_CELL

## State
var _state: State = State.INACTIVE
var _mode: Mode = Mode.LINE

## Volume mode state
var _volume_center: Vector3 = Vector3.ZERO
var _volume_radius: float = 0.0
var _has_locked_volume: bool = false
var _volume_overlay: VolumeOverlay  # created in setup()
var _aoe_highlighted_tokens: Array[BoardToken] = []

var _waypoints: PackedVector3Array = PackedVector3Array()
var _preview_point: Vector3 = Vector3.ZERO
var _has_preview: bool = false

## Screen-space overlay (CanvasLayer so it renders above the lo-fi shader)
var _canvas_layer: CanvasLayer
var _draw_control: Control
var _total_label_panel: PanelContainer
var _total_label: Label
var _segment_label_pool: Array[PanelContainer] = []

## Cached per-frame data to avoid redundant computation
var _cached_points: PackedVector3Array = PackedVector3Array()
var _screen_points: PackedVector2Array = PackedVector2Array()
## Per waypoint: whether the camera sees it (at the eye a point can be behind the camera, where
## unproject_position would mirror it). Per segment: its visible screen ends, empty when none.
var _point_seen: Array[bool] = []
var _screen_segments: Array[PackedVector2Array] = []
var _committed_count: int = 0

## 2D position of the cursor dot shown during PLACING_START (before first click)
var _cursor_dot: Vector2 = Vector2.ZERO
var _show_cursor_dot: bool = false

## Dirty flag — only redraw when something changed
var _needs_redraw: bool = false

## Deferred preview raycast — mouse motion sets this instead of raycasting immediately;
## _process() consumes it at most once per frame.
var _preview_dirty: bool = false

## Camera state tracking — detect zoom/pan so we redraw when the camera moves
var _last_view_key: Array = []


## Returns the next mode in the cycle: LINE -> SPHERE -> CYLINDER -> LINE.
static func advance_mode(current: Mode) -> Mode:
	return (current + 1) % 3 as Mode


func _ready() -> void:
	set_process(false)
	# Process after GameMap (default priority 0) so camera zoom/pan
	# interpolation has already run when we project 3D → 2D.
	process_priority = 1


func _process(_delta: float) -> void:
	_check_camera_changed()
	# Raycast at most once per frame, regardless of how many motion events arrived.
	if _preview_dirty:
		_preview_dirty = false
		_update_preview()
	if not _needs_redraw:
		return
	_needs_redraw = false
	_do_redraw()
	_update_label_positions()


# ============================================================================
# Setup & Configuration
# ============================================================================


## One-time initialization. Call after instantiation.
## [param cam] The Camera3D inside the SubViewport.
## [param viewport] The SubViewport containing the 3D scene.
## [param overlay_parent] A node in the main scene tree (e.g. GameMap) for the
## crisp 2D overlay (lines + label) that sits above the lo-fi shader.
func setup(cam: Camera3D, viewport: SubViewport, overlay_parent: Node) -> void:
	_camera = cam
	_world_viewport = viewport
	_create_overlay(overlay_parent)
	_volume_overlay = VolumeOverlay.new()
	add_child(_volume_overlay)
	_volume_overlay.setup(cam, viewport, overlay_parent)


## Configure scale settings. Call after level load and when scale changes.
func configure(grid_cell_size: float, display_unit: String, display_unit_per_cell: float) -> void:
	_grid_cell_size = grid_cell_size
	_display_unit = display_unit
	_display_unit_per_cell = display_unit_per_cell
	_mark_dirty()


# ============================================================================
# Public API
# ============================================================================


## Returns true when the measure tool is actively capturing input.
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
	_pop_measure_hints()
	set_process(false)
	toggled.emit(false)


func toggle() -> void:
	if is_active():
		deactivate()
	else:
		activate()


## Process an input event. Returns true if the event was consumed and should
## not propagate further (e.g. to camera pan/drag systems).
func handle_input(event: InputEvent) -> bool:
	if _state == State.INACTIVE:
		return false

	if event is InputEventMouseMotion:
		_preview_dirty = true
		return false

	if event is InputEventMouseButton:
		return _handle_mouse_button(event)

	if event is InputEventKey:
		return _handle_key(event)

	return false


# ============================================================================
# Input Handling (private)
# ============================================================================


func _handle_mouse_button(event: InputEventMouseButton) -> bool:
	if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		return _handle_left_click(event.ctrl_pressed)
	if event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		_cancel_measurement()
		return true
	return false


func _handle_key(event: InputEventKey) -> bool:
	if event.pressed and event.keycode == KEY_TAB:
		_cycle_mode()
		return true
	if event.pressed and event.keycode == KEY_ESCAPE:
		_cancel_measurement()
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
				_volume_radius = Vector2(_preview_point.x, _preview_point.z).distance_to(
					Vector2(_volume_center.x, _volume_center.z)
				)
				_has_locked_volume = true
				_state = State.PLACING_VOLUME_CENTER
				_update_hints()
				_redraw_locked_volume()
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
		_mark_dirty()
	elif _state == State.PLACING_VOLUME_CENTER:
		if _has_locked_volume:
			_has_locked_volume = false
			_volume_radius = 0.0
			if _volume_overlay:
				_volume_overlay.clear()
			_mark_dirty()
		else:
			deactivate()
	elif (
		_state == State.PLACING_START
		or (_state == State.PLACING_WAYPOINT and _waypoints.size() <= 1)
	):
		deactivate()


## Update the live preview point from the SubViewport mouse position.
func _update_preview() -> void:
	var hit: Vector3
	if _state == State.PLACING_VOLUME_RADIUS:
		# Skip physics — intersect with the horizontal plane at center Y for smooth scaling.
		hit = _raycast_horizontal_plane(_volume_center.y)
	else:
		hit = _raycast(Input.is_key_pressed(KEY_CTRL))
	if hit != Vector3.INF:
		_preview_point = hit
		_has_preview = true
	else:
		_has_preview = false
	_mark_dirty()


func _mark_dirty() -> void:
	_needs_redraw = true


## Compare current camera state to last frame; mark dirty if it moved or zoomed.
func _check_camera_changed() -> void:
	if not _camera:
		return
	var key := CameraRig.view_key(_camera)
	if key != _last_view_key:
		_last_view_key = key
		_mark_dirty()


# ============================================================================
# Token Highlighting
# ============================================================================


func _get_all_tokens() -> Array[Node]:
	if not _world_viewport:
		return []
	return get_tree().get_nodes_in_group(BoardToken.GROUP_NAME)


func _token_in_volume(
	token_pos: Vector3, shape: VolumeOverlay.Shape, center: Vector3, radius: float
) -> bool:
	match shape:
		VolumeOverlay.Shape.SPHERE:
			return token_pos.distance_to(center) <= radius
		VolumeOverlay.Shape.CYLINDER:
			# Cylinder is a vertical column — only the XZ footprint matters.
			return (
				Vector2(token_pos.x, token_pos.z).distance_to(Vector2(center.x, center.z)) <= radius
			)
	return false


func _update_token_highlights(shape: VolumeOverlay.Shape, center: Vector3, radius: float) -> void:
	var next: Array[BoardToken] = []
	for node in _get_all_tokens():
		var token := node as BoardToken
		if not token or not token.rigid_body:
			continue
		if _token_in_volume(token.rigid_body.global_position, shape, center, radius):
			next.append(token)

	# Unhighlight tokens that left the volume
	for token in _aoe_highlighted_tokens:
		if is_instance_valid(token) and not next.has(token):
			token.remove_highlight()

	# Highlight (or re-confirm color on) tokens inside the volume
	for token in next:
		if not _aoe_highlighted_tokens.has(token):
			token.add_highlight(AOE_HIGHLIGHT_COLOR)
		else:
			token.set_highlight_color(AOE_HIGHLIGHT_COLOR)

	_aoe_highlighted_tokens = next


func _clear_token_highlights() -> void:
	for token in _aoe_highlighted_tokens:
		if is_instance_valid(token):
			token.remove_highlight()
	_aoe_highlighted_tokens.clear()


# ============================================================================
# Raycasting
# ============================================================================


## Raycast against terrain (and optionally tokens).
## Returns the hit position or Vector3.INF if nothing was hit.
## Uses the SubViewport's mouse position because Camera3D.project_ray_origin
## works in the camera's own viewport space, not the main window's space.
func _raycast(include_tokens: bool = false) -> Vector3:
	if not _camera or not _world_viewport:
		return Vector3.INF

	var world: World3D = _world_viewport.find_world_3d()
	if not world:
		return Vector3.INF

	var space_state := world.direct_space_state
	if not space_state:
		return Vector3.INF

	var vp_mouse := _world_viewport.get_mouse_position()
	var from := _camera.project_ray_origin(vp_mouse)
	var to := from + _camera.project_ray_normal(vp_mouse) * RAYCAST_LENGTH

	if include_tokens:
		var token_hit := _raycast_layer(space_state, from, to, TOKEN_COLLISION_LAYER)
		if not token_hit.is_empty():
			var collider = token_hit.collider
			if collider:
				return Vector3(
					collider.global_position.x,
					token_hit.position.y,
					collider.global_position.z,
				)

	var terrain_hit := _raycast_layer(space_state, from, to, TERRAIN_COLLISION_LAYER)
	if not terrain_hit.is_empty():
		return terrain_hit.position

	return Vector3.INF


func _raycast_layer(
	space_state: PhysicsDirectSpaceState3D,
	from: Vector3,
	to: Vector3,
	layer: int,
) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = layer
	return space_state.intersect_ray(query)


## Intersect the camera ray through the current mouse position with a horizontal
## plane at the given world Y. Returns Vector3.INF if the ray is parallel to the
## plane or the intersection is behind the camera.
func _raycast_horizontal_plane(y: float) -> Vector3:
	if not _camera or not _world_viewport:
		return Vector3.INF
	var vp_mouse := _world_viewport.get_mouse_position()
	var from := _camera.project_ray_origin(vp_mouse)
	var dir := _camera.project_ray_normal(vp_mouse)
	if abs(dir.y) < 0.001:
		return Vector3.INF
	var t := (y - from.y) / dir.y
	if t < 0.0:
		return Vector3.INF
	return from + dir * t


# ============================================================================
# Distance Calculation
# ============================================================================


## Calculate distance metrics from the cached points.
## Returns {horizontal: float, elevation: float, direct: float}.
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


## Build the combined waypoints + optional preview point array.
## Also records how many are committed (for rendering the preview differently).
func _build_points() -> PackedVector3Array:
	var pts := _waypoints.duplicate()
	_committed_count = pts.size()
	if _has_preview and _state == State.PLACING_WAYPOINT:
		pts.append(_preview_point)
	return pts


# ============================================================================
# Rendering — 2D overlay (drawn on _draw_control in the CanvasLayer)
# ============================================================================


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


func _current_volume_shape() -> VolumeOverlay.Shape:
	return VolumeOverlay.Shape.SPHERE if _mode == Mode.SPHERE else VolumeOverlay.Shape.CYLINDER


func _redraw_locked_volume() -> void:
	if not _volume_overlay or not _has_locked_volume:
		return
	var label := ScaleUtils.format_distance(
		_volume_radius, _grid_cell_size, _display_unit_per_cell, _display_unit
	)
	_volume_overlay.show(_current_volume_shape(), _volume_center, _volume_radius, label, false)


func _redraw_volume_preview() -> void:
	if not _volume_overlay or not _has_preview:
		return
	var radius := Vector2(_preview_point.x, _preview_point.z).distance_to(
		Vector2(_volume_center.x, _volume_center.z)
	)
	if radius < 0.01:
		return
	var label := ScaleUtils.format_distance(
		radius, _grid_cell_size, _display_unit_per_cell, _display_unit
	)
	_volume_overlay.show(_current_volume_shape(), _volume_center, radius, label, true)


func _do_redraw() -> void:
	# Volume mode — skip line rendering entirely
	if _mode != Mode.LINE:
		if _state != State.INACTIVE and _has_preview and _camera:
			var dot: Variant = CameraRig.screen_of(_camera, _preview_point)
			_show_cursor_dot = dot != null
			if dot != null:
				_cursor_dot = dot
		else:
			_show_cursor_dot = false
		if _draw_control:
			_draw_control.queue_redraw()
		if _state == State.PLACING_VOLUME_RADIUS:
			_redraw_volume_preview()
		# Sync token highlights with the active volume (preview or locked)
		if _state == State.PLACING_VOLUME_RADIUS and _has_preview:
			var r := Vector2(_preview_point.x, _preview_point.z).distance_to(
				Vector2(_volume_center.x, _volume_center.z)
			)
			if r >= 0.01:
				_update_token_highlights(_current_volume_shape(), _volume_center, r)
			else:
				_clear_token_highlights()
		elif _has_locked_volume:
			_update_token_highlights(_current_volume_shape(), _volume_center, _volume_radius)
		else:
			_clear_token_highlights()
		return

	# Show a cursor dot at the mouse position whenever there's a preview hit.
	# In PLACING_START this is the only visual; in PLACING_WAYPOINT it reinforces
	# the endpoint of the tentative segment (especially useful when very short).
	if _state != State.INACTIVE and _has_preview and _camera:
		var dot: Variant = CameraRig.screen_of(_camera, _preview_point)
		_show_cursor_dot = dot != null
		if dot != null:
			_cursor_dot = dot
	else:
		_show_cursor_dot = false

	# Build and cache points once per frame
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

	# Project 3D waypoints to 2D screen coordinates
	_screen_points.clear()
	_point_seen.clear()
	_screen_segments.clear()
	for pt in _cached_points:
		_screen_points.append(_camera.unproject_position(pt))
		_point_seen.append(not _camera.is_position_behind(pt))
	for i in range(_cached_points.size() - 1):
		var a: Vector3 = _cached_points[i]
		var b: Vector3 = _cached_points[i + 1]
		_screen_segments.append(CameraRig.screen_segment(_camera, a, b))

	if _draw_control:
		_draw_control.queue_redraw()

	var segment_count := _cached_points.size() - 1

	# Update per-segment labels
	var has_preview_seg := _cached_points.size() > _committed_count
	_ensure_segment_label_count(segment_count)
	for i in range(segment_count):
		var a: Vector3 = _cached_points[i]
		var b: Vector3 = _cached_points[i + 1]
		var h_dist := Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z))
		var seg_text := ScaleUtils.format_distance(
			h_dist, _grid_cell_size, _display_unit_per_cell, _display_unit
		)
		var panel: PanelContainer = _segment_label_pool[i]
		var lbl: Label = panel.get_child(0) as Label
		lbl.text = seg_text

		# Hide the preview (tentative) segment label when it's too short on
		# screen — prevents overlap with the total label and the previous endpoint.
		var is_preview_seg := has_preview_seg and i == segment_count - 1
		var seen: PackedVector2Array = _screen_segments[i]
		if is_preview_seg:
			panel.visible = seen.size() == 2 and seen[0].distance_to(seen[1]) > 80.0
		else:
			panel.visible = seen.size() == 2

	# Hide any excess pooled labels
	for i in range(segment_count, _segment_label_pool.size()):
		_segment_label_pool[i].visible = false

	# Update total label (only show when there are 2+ segments for clarity)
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


## Called by _draw_control's draw signal — renders dotted lines and endpoint dots.
func _on_draw_control_draw() -> void:
	# Cursor dot shown during PLACING_START before the first click
	if _show_cursor_dot:
		_draw_control.draw_circle(_cursor_dot, ENDPOINT_RADIUS_PX, ENDPOINT_COLOR)

	if _screen_points.size() < 2:
		return

	# Draw committed segments (full opacity)
	for i in range(1, mini(_committed_count, _screen_points.size())):
		var seen: PackedVector2Array = _screen_segments[i - 1]
		if seen.size() == 2:
			_draw_dashed_line_2d(seen[0], seen[1], LINE_COLOR)

	# Draw preview segment (half opacity) — last segment when there's a preview
	if _screen_points.size() > _committed_count:
		var last: PackedVector2Array = _screen_segments[_screen_points.size() - 2]
		if last.size() == 2:
			_draw_dashed_line_2d(last[0], last[1], PREVIEW_LINE_COLOR)

	# Draw endpoint circles at each waypoint the camera sees
	for i in _screen_points.size():
		if _point_seen[i]:
			_draw_control.draw_circle(_screen_points[i], ENDPOINT_RADIUS_PX, ENDPOINT_COLOR)


func _draw_dashed_line_2d(from_pt: Vector2, to_pt: Vector2, color: Color) -> void:
	# A line cut at the eye's near plane ends far off screen: draw only what the control shows.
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
		var dash_start_pt := from_pt + direction * current
		var dash_end_pt := from_pt + direction * dash_end
		_draw_control.draw_line(dash_start_pt, dash_end_pt, color, LINE_WIDTH_PX, true)
		current += DASH_LENGTH_PX + DASH_GAP_PX


# ============================================================================
# Screen-Space Overlay
# ============================================================================


## Create the screen-space overlay (line drawing + distance label). Parented
## outside the SubViewport so visuals aren't pixelated by the lo-fi shader.
func _create_overlay(overlay_parent: Node) -> void:
	var overlay: Dictionary = MapOverlayUtils.create_overlay(
		overlay_parent, Constants.LAYER_MEASURE_OVERLAY, _on_draw_control_draw
	)
	_canvas_layer = overlay.canvas_layer
	_draw_control = overlay.draw_control

	# Total distance label (larger, shown when 2+ segments)
	var total: Dictionary = MapOverlayUtils.create_label_panel(20)
	_total_label_panel = total.panel
	_total_label = total.label
	_canvas_layer.add_child(_total_label_panel)


## Ensure the segment label pool has at least [param count] entries.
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

	# Position per-segment labels at each segment's midpoint
	for i in range(mini(mini(segment_count, _segment_label_pool.size()), _screen_segments.size())):
		var panel: PanelContainer = _segment_label_pool[i]
		if not panel.visible:
			continue
		var seen: PackedVector2Array = _screen_segments[i]
		if seen.size() == 2:
			# The part on screen: a segment cut at the eye's near plane runs far below the screen.
			seen = CameraRig.clip_line_to_rect(seen[0], seen[1], Rect2(Vector2.ZERO, _draw_control.size))
		if seen.size() < 2:
			panel.visible = false
			continue
		var screen_pos := (seen[0] + seen[1]) * 0.5
		screen_pos.y -= 24.0
		panel.position = screen_pos - panel.size * 0.5

	# Position total label at the endpoint of the path (hidden when it is behind the camera)
	if _total_label_panel and _total_label_panel.visible:
		var end_screen: Variant = CameraRig.screen_of(_camera, _cached_points[_cached_points.size() - 1])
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


## The tool's own keys lead the hint bar while it is active (InputHints.set_tool_hints): the
## camera keys step out and Help stays, so the row fits one line at 720p.
func _update_hints() -> void:
	UIManager.set_tool_hints(hints_for(_mode, _state))


## The measure tool's hints for `mode` and `state`, in order, one or two plain words a chip: snap
## (line only), the click that locks a sphere's or cylinder's radius, what Right-click takes back,
## Tab changing the shape (Shape in every mode: the tool shows the shape in hand), and Done (M;
## Right-click with nothing left to take back stops it too). A bare click that places a point
## teaches nothing and has no chip. Keys read as Settings > Controls names them.
static func hints_for(mode: Mode, state: State) -> Array[Dictionary]:
	var hints: Array[Dictionary] = []
	if mode == Mode.LINE:
		hints.append(_hint(&"snap_token", "Snap"))
		hints.append(_hint(&"undo_cancel", "Undo"))
		hints.append(_hint(&"cycle_mode", "Shape"))
	else:
		var centering := state == State.PLACING_VOLUME_CENTER
		if not centering:
			hints.append(_hint(&"place_point", "Lock radius"))
		hints.append(_hint(&"undo_cancel", "Clear" if centering else "Move center"))
		hints.append(_hint(&"cycle_mode", "Shape"))
	hints.append(_hint(&"done", "Done"))
	return hints


static func _hint(action_id: StringName, action: String) -> Dictionary:
	return {"key": InputProfile.label(action_id), "action": action}


func _pop_measure_hints() -> void:
	UIManager.clear_tool_hints()


func _cycle_mode() -> void:
	var prev_mode := _mode
	_mode = advance_mode(_mode)

	if prev_mode == Mode.LINE:
		# LINE -> SPHERE/CYLINDER: inherit last placed waypoint as volume center if available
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
		# CYLINDER -> LINE: clear volume, return to line start
		_has_locked_volume = false
		_volume_radius = 0.0
		if _volume_overlay:
			_volume_overlay.clear()
		_clear_token_highlights()
		_state = State.PLACING_START
	else:
		# SPHERE <-> CYLINDER: preserve locked volume if present, just redraw as new shape
		if _has_locked_volume:
			_redraw_locked_volume()

	_update_hints()
	_mark_dirty()
