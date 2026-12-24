class_name PerspectiveOrbitView
extends ViewMode

## An elevated perspective tabletop view: the same pan, zoom-toward-cursor, 90 degree turn, tilt
## and soft map-bounds controls as OrbitView, rendered through a perspective camera (~36 deg
## vertical field of view) so cliffs, towers and distant terrain carry perspective parallax and
## aerial depth from tabletop tactical distance.
##
## CameraHolder stays on the Y = 0 plane at the ground pivot's XZ (view_center_offset is zero),
## and the Camera3D stands back along its view axis by EyeGlideRig.start_distance(view_height,
## FOV_DEG) above the pivot's ground height. That keeps the pivot plane framed identically to
## OrbitView across aspect ratios, keeps CameraHolder.global_position.y unchanged across mode
## switches, and keeps Camera3D.size synced to the equivalent orthographic height so EyeGlide,
## WeatherRenderer and GroundThinner read the live framing.

## Vertical field of view in degrees (kept fixed across aspect ratios; narrow windows widen the
## framed height through aspect_corrected_size, matching OrbitView).
const FOV_DEG := 36.0
## Positive near plane for reverse-Z perspective depth.
const NEAR_PLANE := 0.1
## Minimum far plane (matches the scene's orthographic far plane) and headroom beyond distance.
const FAR_MIN := 1000.0
const FAR_MARGIN := 600.0
## Far-plane expansion beyond the pivot for wide maps (diagonal * factor + skirt headroom), so
## panning to a corner on a 512 m map never clips the far corner or its 30 m skirt.
const FAR_MAP_SPAN_FACTOR := 1.25
const FAR_SKIRT_PAD_M := 100.0
## Minimum vertical clearance kept above terrain directly beneath the elevated camera.
const CAMERA_GROUND_CLEARANCE_M := 1.0
## Smoothing rate (1 / s) for tracking sculpted ground elevation under the pivot.
const PIVOT_HEIGHT_RATE := 8.0
## Minimum downward ray sine accepted when intersecting the horizontal pan/zoom plane (~1.15 deg):
## admits top screen corners at 21.6 deg pitch and 36 deg vertical FOV while refusing flat rays.
const MIN_GROUND_RAY_SIN := 0.02
## Caps any single-frame ground-plane drag or cursor-zoom correction as a multiple of view height.
const MAX_PAN_STEP_FACTOR := 2.0
## Extra margin as a fraction of map size on each side of the pan bounds (matches OrbitView).
const MAP_BOUNDS_MARGIN_FACTOR := OrbitView.MAP_BOUNDS_MARGIN_FACTOR
## Smoothing rate for edge pan ramp-up and coast-out (matches OrbitView).
const EDGE_PAN_SMOOTH_SPEED := OrbitView.EDGE_PAN_SMOOTH_SPEED

var move_speed: float = 10.0
var move_accel_speed: float = 15.0
var zoom_step: float = 1.5
var zoom_smooth_speed: float = 12.0
var pan_gesture_zoom_factor: float = 0.05
var min_zoom: float = 2.0
var max_zoom: float = 20.0

var camera_move_dir: Vector3 = Vector3.ZERO
var camera_velocity: Vector3 = Vector3.ZERO
var target_zoom: float = 13.85
var current_edge_pan: Vector2 = Vector2.ZERO
var last_mouse_position: Vector2 = Vector2.ZERO

var home_position: Vector3 = Vector3.ZERO
var home_zoom: float = 13.85
var reset_tween: Tween = null

var map_bounds: AABB = AABB()
var has_map_bounds: bool = false
var fit_size: float = INF

var _current_zoom: float = 13.85
var _last_distance: float = 0.0
var _pivot_y: float = 0.0
var _pitch: float = CameraRig.HOME_PITCH
var _right: Vector3 = Vector3.RIGHT
var _is_panning: bool = false
var _pan_start_mouse: Vector2 = Vector2.ZERO
var _rmb_pan_active: bool = false
var _entered: bool = false
var _has_home: bool = false
var _saved_far: float = 1000.0
var _saved_fov: float = 75.0
var _saved_keep: Camera3D.KeepAspect = Camera3D.KEEP_HEIGHT


func mode_name() -> StringName:
	return &"perspective_orbit"


func fov_deg() -> float:
	return FOV_DEG


## Distance from the pivot at which a perspective camera of vertical field of view `fov` frames
## `view_height` meters vertically on the pivot plane (EyeGlideRig-compatible formula). Pure.
static func distance_for_size(view_height: float, fov: float = FOV_DEG) -> float:
	return EyeGlideRig.start_distance(maxf(view_height, 0.01), fov)


## Inverse of distance_for_size: vertical meters spanned on the pivot plane at `distance`. Pure.
static func size_for_distance(distance: float, fov: float = FOV_DEG) -> float:
	return 2.0 * maxf(distance, 0.0) * tan(deg_to_rad(fov) * 0.5)


## Far plane for a camera `distance` meters from the pivot over a map whose horizontal diagonal is
## `map_span_m` meters (0 when bounds are unknown). Ensures the far corner and skirt stay inside
## the frustum even when zoomed out or panned to a corner of a 512 m map. Pure.
static func far_plane_for_distance(distance: float, map_span_m: float = 0.0) -> float:
	var margin := maxf(FAR_MARGIN, maxf(map_span_m, 0.0) * FAR_MAP_SPAN_FACTOR + FAR_SKIRT_PAD_M)
	return maxf(FAR_MIN, maxf(EyeGlideRig.far_plane(distance), distance + margin))


## Minimum distance along the view's back axis (rising `back_y` per meter) so the camera stands at
## least CAMERA_GROUND_CLEARANCE_M above `terrain_under_camera_y` while staying on the exact same
## view ray to the pivot. Pure.
static func clamped_clearance_distance(
	base_distance: float, pivot_y: float, back_y: float, terrain_under_camera_y: float
) -> float:
	var min_cam_y := terrain_under_camera_y + CAMERA_GROUND_CLEARANCE_M
	var cam_y := pivot_y + base_distance * back_y
	if cam_y >= min_cam_y or back_y <= 0.001:
		return base_distance
	return base_distance + (min_cam_y - cam_y) / back_y


## Intersection of ray (`origin`, `dir`) with horizontal plane Y = `plane_y`, or null when the
## ray is flatter than MIN_GROUND_RAY_SIN below the horizon or points away from the plane. Pure.
static func ray_plane_hit(origin: Vector3, dir: Vector3, plane_y: float) -> Variant:
	var d := dir.normalized()
	if d.y > -MIN_GROUND_RAY_SIN:
		return null
	var t := (plane_y - origin.y) / d.y
	if t <= 0.0:
		return null
	return origin + d * t


## Ground-plane holder translation that keeps the world point under (`from_origin`, `from_dir`)
## anchored under (`to_origin`, `to_dir`) on plane Y = `plane_y`, clamped to `max_step`. Pure.
static func pan_delta_on_plane(
	from_origin: Vector3,
	from_dir: Vector3,
	to_origin: Vector3,
	to_dir: Vector3,
	plane_y: float,
	max_step: float
) -> Vector3:
	var hit_from: Variant = ray_plane_hit(from_origin, from_dir, plane_y)
	var hit_to: Variant = ray_plane_hit(to_origin, to_dir, plane_y)
	if hit_from == null or hit_to == null:
		return Vector3.ZERO
	var a: Vector3 = hit_from
	var b: Vector3 = hit_to
	var delta := Vector3(a.x - b.x, 0.0, a.z - b.z)
	if max_step > 0.0 and delta.length() > max_step:
		delta = delta.normalized() * max_step
	return delta


## Remember a home ground pivot and reference zoom (called by CameraController when home is
## captured in OrbitView so Home returns to the same spot after switching projection).
func set_home(pivot_world: Vector3, zoom: float) -> void:
	home_position = Vector3(pivot_world.x, 0.0, pivot_world.z)
	home_zoom = zoom
	_has_home = true


## Current reference zoom (eased toward target_zoom).
func current_zoom() -> float:
	return _current_zoom


## Current camera-to-pivot distance in meters (before terrain-clearance lift).
func current_distance() -> float:
	return distance_for_size(corrected_size(_current_zoom), FOV_DEG)


func activate(owner_controller: CameraController, map: GameMap) -> void:
	super.activate(owner_controller, map)
	var camera := map.camera_node
	var holder := map.cameraholder_node
	var orbit := owner_controller.orbit_view()
	_right = CameraRig.screen_right(CameraRig.HOME_YAW)
	_saved_far = camera.far
	_saved_fov = camera.fov
	_saved_keep = camera.keep_aspect

	var from_ortho := camera.projection == Camera3D.PROJECTION_ORTHOGONAL
	var canvas := WorldView.canvas_size(map.world_viewport)
	var ref_plane := 0.0 if from_ortho else _pivot_y
	var pivot_xz := _center_ground_xz(camera, canvas, ref_plane)

	if orbit != null:
		min_zoom = orbit.min_zoom
		max_zoom = orbit.max_zoom
		has_map_bounds = orbit.has_map_bounds
		map_bounds = orbit.map_bounds
		if from_ortho:
			target_zoom = clampf(orbit.target_zoom, min_zoom, max_zoom)
			_current_zoom = target_zoom
		else:
			target_zoom = clampf(target_zoom, min_zoom, max_zoom)
			_current_zoom = clampf(_current_zoom, min_zoom, max_zoom)
		if not _has_home:
			home_position = Vector3(pivot_xz.x, 0.0, pivot_xz.y)
			home_zoom = orbit.home_zoom
			_has_home = true

	_clear_input()
	_entered = true
	holder.global_position = Vector3(pivot_xz.x, 0.0, pivot_xz.y)
	_pivot_y = _ground_y(pivot_xz)
	_pitch = clampf(owner_controller.current_pitch(), CameraRig.MIN_PITCH, CameraRig.TOP_DOWN_PITCH)

	camera.set_meta(CameraRig.PERSPECTIVE_ORBIT_META, true)
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.fov = FOV_DEG
	camera.near = NEAR_PLANE
	_place_camera()
	refit_bounds()
	last_mouse_position = owner_controller.get_viewport().get_mouse_position()
	_sync_sky(0.0)
	_sync_painted_sky()
	map.eye_view_antialiasing = true


func deactivate() -> void:
	_clear_input()
	if not _entered:
		return
	_entered = false
	if controller != null:
		var orbit := controller.orbit_view()
		if orbit != null:
			orbit.target_zoom = clampf(target_zoom, orbit.min_zoom, orbit.max_zoom)
		if controller.eye != null:
			controller.eye.sky.leave()
	_sync_sky(LevelEnvironmentManager.SKY_ORTHO_FOV_DEG)
	if (
		is_instance_valid(game_map)
		and is_instance_valid(game_map.world_viewport)
		and (controller == null or controller.view_mode() != controller.eye)
	):
		if game_map.world_viewport.has_meta(&"eye_air_reach"):
			game_map.world_viewport.remove_meta(&"eye_air_reach")
		if game_map.world_viewport.has_meta(&"eye_air_offset"):
			game_map.world_viewport.remove_meta(&"eye_air_offset")
	if not is_instance_valid(game_map) or not is_instance_valid(game_map.camera_node):
		return
	var camera := game_map.camera_node
	if camera.has_meta(CameraRig.PERSPECTIVE_ORBIT_META):
		camera.remove_meta(CameraRig.PERSPECTIVE_ORBIT_META)
	camera.far = _saved_far
	camera.fov = _saved_fov
	camera.keep_aspect = _saved_keep
	game_map.eye_view_antialiasing = false


func process(delta: float) -> void:
	var env := _level_environment()
	_sync_sky(0.0, env)
	_handle_movement(delta)
	_handle_zoom(delta)
	_handle_edge_pan(delta)
	_step_pivot_height(delta)
	_place_camera()
	_sync_painted_sky(env)
	CanopyFade.publish(game_map.camera_node, delta)


## WASD: holder-local movement direction, identical to OrbitView so turning the view keeps W away
## from the viewer.
func handle_input(event: InputEvent) -> bool:
	var input_dir := camera_move_dir

	if event.is_action_released("camera_move_forward"):
		input_dir.x += 1
		input_dir.z += 1
	if event.is_action_released("camera_move_backward"):
		input_dir.x -= 1
		input_dir.z -= 1
	if event.is_action_released("camera_move_left"):
		input_dir.x += 1
		input_dir.z -= 1
	if event.is_action_released("camera_move_right"):
		input_dir.x -= 1
		input_dir.z += 1

	if event.is_action_pressed("camera_move_forward"):
		input_dir.x -= 1
		input_dir.z -= 1
	if event.is_action_pressed("camera_move_backward"):
		input_dir.x += 1
		input_dir.z += 1
	if event.is_action_pressed("camera_move_left"):
		input_dir.x -= 1
		input_dir.z += 1
	if event.is_action_pressed("camera_move_right"):
		input_dir.x += 1
		input_dir.z -= 1

	input_dir.y = 0
	camera_move_dir = input_dir
	return false


func corrected_size(height: float) -> float:
	var canvas := Vector2i(WorldView.canvas_size(game_map.world_viewport))
	return OrbitView.aspect_corrected_size(height, canvas, CameraController.REFERENCE_ASPECT)


func _vertical_comp() -> float:
	return CameraRig.vertical_pan_factor(game_map.camera_node.global_basis.z.normalized().y)


func _handle_movement(delta: float) -> void:
	var screen_v_axis := Vector3(-1.0, 0.0, -1.0).normalized()
	var v_component := camera_move_dir.dot(screen_v_axis)
	var compensated_dir := camera_move_dir + screen_v_axis * v_component * (_vertical_comp() - 1.0)
	var target_velocity := compensated_dir * move_speed
	var smooth_factor := 1.0 - exp(-move_accel_speed * delta)
	camera_velocity = camera_velocity.lerp(target_velocity, smooth_factor)

	if camera_velocity.length_squared() > 0.001:
		game_map.cameraholder_node.translate(camera_velocity * delta)
		clamp_to_bounds()


func _handle_zoom(delta: float) -> void:
	var zooming := absf(_current_zoom - target_zoom) > 0.001
	var tween_active := reset_tween != null and reset_tween.is_valid() and reset_tween.is_running()
	if not zooming and not tween_active:
		return

	var camera := game_map.camera_node
	var hit_before: Variant = null
	if zooming and not tween_active:
		hit_before = ray_plane_hit(
			camera.project_ray_origin(last_mouse_position),
			camera.project_ray_normal(last_mouse_position),
			_pivot_y
		)

	var smooth_factor := 1.0 - exp(-zoom_smooth_speed * delta)
	_current_zoom = lerpf(_current_zoom, target_zoom, smooth_factor)
	if absf(_current_zoom - target_zoom) <= 0.001:
		_current_zoom = target_zoom
	_place_camera()

	if zooming and not tween_active and hit_before != null:
		var hit_after: Variant = ray_plane_hit(
			camera.project_ray_origin(last_mouse_position),
			camera.project_ray_normal(last_mouse_position),
			_pivot_y
		)
		if hit_after != null:
			var a: Vector3 = hit_before
			var b: Vector3 = hit_after
			var shift := Vector3(a.x - b.x, 0.0, a.z - b.z)
			var max_step := corrected_size(_current_zoom) * MAX_PAN_STEP_FACTOR
			if shift.length() > max_step:
				shift = shift.normalized() * max_step
			game_map.cameraholder_node.global_position += shift
			clamp_to_bounds()


func _handle_edge_pan(delta: float) -> void:
	var drag_and_drop_node := game_map.drag_and_drop_node
	var target_pan := Vector2.ZERO
	var paused := CameraRig.edge_pan_paused(
		Input.is_key_pressed(KEY_ALT), controller.view().orbiting
	)
	if drag_and_drop_node and drag_and_drop_node.is_dragging() and not paused:
		target_pan = drag_and_drop_node.edge_pan_direction

	var smooth_factor := 1.0 - exp(-EDGE_PAN_SMOOTH_SPEED * delta)
	current_edge_pan = current_edge_pan.lerp(target_pan, smooth_factor)

	if current_edge_pan.length_squared() < 0.0001:
		current_edge_pan = Vector2.ZERO
		return

	var vert := current_edge_pan.y * _vertical_comp()
	var cam_move := Vector3(current_edge_pan.x + vert, 0.0, -current_edge_pan.x + vert)
	var pan_speed := drag_and_drop_node.edge_pan_speed if drag_and_drop_node else 4.0
	game_map.cameraholder_node.translate(cam_move * pan_speed * delta)
	clamp_to_bounds()


func is_at_rest() -> bool:
	if absf(_current_zoom - target_zoom) > 0.001:
		return false
	if reset_tween != null and reset_tween.is_valid() and reset_tween.is_running():
		return false
	var holder := game_map.cameraholder_node.global_position
	if absf(_pivot_y - _ground_y(Vector2(holder.x, holder.z))) > 0.001:
		return false
	return (
		camera_velocity.length_squared() <= 0.001
		and current_edge_pan == Vector2.ZERO
		and not _is_panning
	)


func finish_zoom() -> void:
	_current_zoom = target_zoom
	var holder := game_map.cameraholder_node.global_position
	_pivot_y = _ground_y(Vector2(holder.x, holder.z))
	_place_camera()


func frame_ground(at: Vector2, zoom: float) -> void:
	target_zoom = clampf(zoom, min_zoom, max_zoom)
	_current_zoom = target_zoom
	game_map.cameraholder_node.global_position = Vector3(at.x, 0.0, at.y)
	_pivot_y = _ground_y(at)
	_place_camera()


func record_mouse(screen_pos: Vector2) -> void:
	last_mouse_position = screen_pos


func is_panning() -> bool:
	return _is_panning


func is_rmb_pan_active() -> bool:
	return _rmb_pan_active


func pan_begin(screen_pos: Vector2, rmb: bool) -> void:
	_is_panning = true
	if rmb:
		_rmb_pan_active = true
	_pan_start_mouse = screen_pos


func pan_end(rmb: bool) -> void:
	_is_panning = false
	if rmb:
		_rmb_pan_active = false


func pan_cancel() -> void:
	_is_panning = false
	_rmb_pan_active = false


func pan_motion(event: InputEventMouseMotion) -> bool:
	if not _is_panning:
		return false
	_handle_pan_motion(event)
	return _rmb_pan_active


func zoom_by(delta: float) -> void:
	target_zoom = clampf(target_zoom + delta, min_zoom, max_zoom)


func zoom_notch(direction: int) -> void:
	zoom_by(direction * zoom_step)


func zoom_gesture(delta_y: float) -> void:
	if delta_y < 0.0:
		zoom_by(-zoom_step * pan_gesture_zoom_factor)
	elif delta_y > 0.0:
		zoom_by(zoom_step * pan_gesture_zoom_factor)


func set_zoom_limits(low: float, high: float) -> void:
	min_zoom = low
	max_zoom = maxf(high, low)
	target_zoom = clampf(target_zoom, min_zoom, max_zoom)
	_current_zoom = clampf(_current_zoom, min_zoom, max_zoom)
	if _entered and is_instance_valid(game_map):
		_place_camera()


func focus_on(world_position: Vector3) -> void:
	var target_pos := _clamp_position_to_bounds(Vector3(world_position.x, 0.0, world_position.z))
	if reset_tween != null and reset_tween.is_valid():
		reset_tween.kill()
	reset_tween = controller.create_tween()
	(
		reset_tween
		. tween_property(game_map.cameraholder_node, "global_position", target_pos, 0.3)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)


func capture_home() -> void:
	var holder := game_map.cameraholder_node.global_position
	home_position = Vector3(holder.x, 0.0, holder.z)
	home_zoom = target_zoom
	_has_home = true


func reset_home() -> void:
	cancel_glide()
	target_zoom = clampf(home_zoom, min_zoom, max_zoom)
	if not controller.view().go_home():
		glide_home()


func glide_home() -> void:
	var target_pos := _clamp_position_to_bounds(home_position)
	reset_tween = controller.create_tween()
	reset_tween.set_ease(Tween.EASE_OUT)
	reset_tween.set_trans(Tween.TRANS_CUBIC)
	reset_tween.tween_property(game_map.cameraholder_node, "global_position", target_pos, 0.3)


func cancel_glide() -> void:
	if reset_tween != null and reset_tween.is_valid():
		reset_tween.kill()


func apply_pitch(pitch_deg: float) -> void:
	_pitch = clampf(pitch_deg, CameraRig.MIN_PITCH, CameraRig.TOP_DOWN_PITCH)
	_place_camera()


## The holder stands at the pivot's XZ, so the offset to the pivot is always zero.
func view_center_offset() -> Vector2:
	return Vector2.ZERO


func update_camera_offset() -> void:
	if _entered and is_instance_valid(game_map):
		_place_camera()


func ground_top_changed() -> void:
	if _entered and is_instance_valid(game_map):
		_place_camera()


func viewport_resized() -> void:
	if _entered and is_instance_valid(game_map) and is_instance_valid(game_map.camera_node):
		_place_camera()


func map_loaded() -> void:
	_compute_map_bounds()
	if _entered:
		clamp_to_bounds()
		_place_camera()


func set_map_bounds(bounds: AABB) -> void:
	map_bounds = bounds
	has_map_bounds = bounds.size.x > 0.0 or bounds.size.z > 0.0
	fit_size = _fit_size_for_bounds(bounds) if has_map_bounds else INF
	if _entered:
		clamp_to_bounds()
		_place_camera()


func refit_bounds() -> void:
	if has_map_bounds:
		fit_size = _fit_size_for_bounds(map_bounds)


func _fit_size_for_bounds(bounds: AABB) -> float:
	if not is_instance_valid(game_map) or not is_instance_valid(game_map.camera_node):
		return INF
	return OrbitView.fit_size_for_extent(
		game_map.camera_node.global_transform.basis,
		Vector2(bounds.size.x, bounds.size.z),
		bounds.size.y,
		CameraController.REFERENCE_ASPECT,
		0.0
	)


func map_clearing() -> void:
	has_map_bounds = false
	fit_size = INF
	_pivot_y = 0.0


func clamp_to_bounds() -> void:
	var holder := game_map.cameraholder_node
	holder.global_position = _clamp_position_to_bounds(holder.global_position)


# --- internals ---


func _handle_pan_motion(event: InputEventMouseMotion) -> void:
	var camera := game_map.camera_node
	if camera == null:
		return
	var max_step := corrected_size(_current_zoom) * MAX_PAN_STEP_FACTOR
	var delta := pan_delta_on_plane(
		camera.project_ray_origin(_pan_start_mouse),
		camera.project_ray_normal(_pan_start_mouse),
		camera.project_ray_origin(event.position),
		camera.project_ray_normal(event.position),
		_pivot_y,
		max_step
	)
	if delta != Vector3.ZERO:
		game_map.cameraholder_node.global_position += delta
		clamp_to_bounds()
		_place_camera()
	_pan_start_mouse = event.position


func _place_camera() -> void:
	if not is_instance_valid(game_map) or not is_instance_valid(game_map.camera_node):
		return
	var camera := game_map.camera_node
	var holder := game_map.cameraholder_node
	var view_height := corrected_size(_current_zoom)
	var base_dist := distance_for_size(view_height, FOV_DEG)
	var local_basis := CameraRig.camera_basis(_right, _pitch)
	var world_back := (holder.global_basis * local_basis.z).normalized()
	var pivot_world := Vector3(holder.global_position.x, _pivot_y, holder.global_position.z)
	var candidate_cam := pivot_world + world_back * base_dist
	var terrain_y := _ground_y(Vector2(candidate_cam.x, candidate_cam.z))
	var dist := clamped_clearance_distance(base_dist, _pivot_y, world_back.y, terrain_y)
	_last_distance = dist
	camera.basis = local_basis
	camera.position = Vector3(0.0, _pivot_y, 0.0) + local_basis.z * dist
	camera.fov = FOV_DEG
	camera.near = NEAR_PLANE
	var map_span := (
		Vector2(map_bounds.size.x, map_bounds.size.z).length() if has_map_bounds else 0.0
	)
	camera.far = far_plane_for_distance(dist, map_span)
	# Keep camera.size current (ignored by perspective rendering) so EyeGlide, WeatherRenderer and
	# GroundThinner read the exact equivalent view height.
	camera.size = view_height


func _step_pivot_height(delta: float) -> void:
	var holder := game_map.cameraholder_node.global_position
	var ground := _ground_y(Vector2(holder.x, holder.z))
	if _is_panning:
		_pivot_y = ground
		return
	_pivot_y = EyeRig.smooth_toward(_pivot_y, ground, PIVOT_HEIGHT_RATE, delta)
	if absf(_pivot_y - ground) < 0.001:
		_pivot_y = ground


func _ground_y(at: Vector2) -> float:
	if not is_instance_valid(game_map):
		return 0.0
	var field := game_map.get_grid_ground()
	if field == null or not field.is_valid():
		return 0.0
	return field.world_height_at(at)


func _center_ground_xz(camera: Camera3D, viewport_px: Vector2, plane_y: float) -> Vector2:
	var center := viewport_px * 0.5
	var origin := camera.project_ray_origin(center)
	var dir := camera.project_ray_normal(center)
	if absf(dir.y) < 0.001:
		var holder := game_map.cameraholder_node.global_position
		return Vector2(holder.x, holder.z)
	var field := game_map.get_grid_ground()
	if field != null and field.is_valid():
		var ground := GridOverlay.look_center(origin, dir, plane_y, field.world_height_at)
		if ground != origin:
			return Vector2(ground.x, ground.z)
	var t := (plane_y - origin.y) / dir.y
	if t < 0.0 and camera.projection == Camera3D.PROJECTION_PERSPECTIVE:
		var holder := game_map.cameraholder_node.global_position
		return Vector2(holder.x, holder.z)
	var hit := origin + dir * t
	return Vector2(hit.x, hit.z)


func _compute_map_bounds() -> void:
	has_map_bounds = false
	if not is_instance_valid(game_map) or not game_map.map_container:
		return
	var bounds := LevelEnvironmentManager.compute_map_bounds(game_map.map_container)
	has_map_bounds = bounds != AABB()
	if has_map_bounds:
		map_bounds = bounds
		fit_size = _fit_size_for_bounds(bounds)


func _clamp_position_to_bounds(pos: Vector3) -> Vector3:
	if not has_map_bounds:
		return pos
	if (
		not is_instance_valid(game_map.camera_node)
		or not is_instance_valid(game_map.world_viewport)
	):
		return pos

	var margin_x := map_bounds.size.x * MAP_BOUNDS_MARGIN_FACTOR
	var margin_z := map_bounds.size.z * MAP_BOUNDS_MARGIN_FACTOR
	var map_min_x := map_bounds.position.x - margin_x
	var map_max_x := map_bounds.position.x + map_bounds.size.x + margin_x
	var map_min_z := map_bounds.position.z - margin_z
	var map_max_z := map_bounds.position.z + map_bounds.size.z + margin_z

	var recenter := OrbitView.recenter_weight(
		corrected_size(_current_zoom), corrected_size(fit_size)
	)
	if recenter > 0.0:
		var center := map_bounds.get_center()
		map_min_x = lerpf(map_min_x, center.x, recenter)
		map_max_x = lerpf(map_max_x, center.x, recenter)
		map_min_z = lerpf(map_min_z, center.z, recenter)
		map_max_z = lerpf(map_max_z, center.z, recenter)

	if map_min_x >= map_max_x:
		pos.x = map_bounds.position.x + map_bounds.size.x * 0.5
	else:
		pos.x = clampf(pos.x, map_min_x, map_max_x)

	if map_min_z >= map_max_z:
		pos.z = map_bounds.position.z + map_bounds.size.z * 0.5
	else:
		pos.z = clampf(pos.z, map_min_z, map_max_z)

	pos.y = 0.0
	return pos


func _clear_input() -> void:
	camera_move_dir = Vector3.ZERO
	camera_velocity = Vector3.ZERO
	current_edge_pan = Vector2.ZERO
	pan_cancel()
	cancel_glide()


func _level_environment() -> Environment:
	if not is_instance_valid(game_map) or not is_instance_valid(game_map.world_viewport):
		return null
	var world := game_map.world_viewport.find_world_3d()
	return world.environment if world != null else null


func _sync_sky(fov: float, known_env: Environment = null) -> void:
	var env := known_env if known_env != null else _level_environment()
	if env != null and not is_equal_approx(env.sky_custom_fov, fov):
		env.sky_custom_fov = fov


func _sync_painted_sky(known_env: Environment = null) -> void:
	if controller == null or controller.eye == null:
		return
	var sun := FoliageLight.last_sun
	var to_sun := Vector3(sun.x, sun.y, sun.z)
	if to_sun.length() < 0.5:
		to_sun = Vector3(0.0, 0.64, 0.77)
	var holder := game_map.cameraholder_node.global_position
	var bounds := map_bounds if has_map_bounds else AABB()
	var reach := StreetSkyLook.map_reach(Vector2(holder.x, holder.z), bounds)
	var offset := maxf(_last_distance if _last_distance > 0.0 else current_distance(), 0.0)
	controller.eye.sky.reach = reach
	if is_instance_valid(game_map) and is_instance_valid(game_map.world_viewport):
		game_map.world_viewport.set_meta(&"eye_air_reach", reach)
		game_map.world_viewport.set_meta(&"eye_air_offset", offset)
	controller.eye.sky.sync(
		known_env if known_env != null else _level_environment(), to_sun.normalized()
	)
