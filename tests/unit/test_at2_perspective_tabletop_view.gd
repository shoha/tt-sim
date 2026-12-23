extends GutTest

## AT2 — Elevated Perspective Tabletop View (PerspectiveOrbitView):
## Verifies perspective projection & EyeGlideRig-compatible framing math, ray picking & subsystem
## coordination (tokens, DragController, GridOverlay, ViewGround, SunGizmoTool, CanopyFade,
## GroundThinner, EyeSky, SkirtBackdrop, shadow distance), pan/zoom-toward-cursor/orbit/bounds
## clamping, full mode transitions (Ortho <-> Perspective Tabletop <-> EyeView, Play & Authoring),
## CameraCompass toggle UI, and clean teardown.

const GAME_MAP_SCENE := preload("res://scenes/states/playing/game_map.tscn")
const FRAME := 1.0 / 60.0

var _game_map: GameMap
var _controller: CameraController
var _play: LevelPlayController


func before_each() -> void:
	_play = LevelPlayController.new()
	add_child_autofree(_play)
	_game_map = GAME_MAP_SCENE.instantiate()
	var stand_in := Node.new()
	get_tree().root.add_child(stand_in)
	get_tree().current_scene = stand_in
	add_child_autofree(_game_map)
	get_tree().current_scene = null
	stand_in.free()
	_play.setup(_game_map)
	_game_map.setup(_play)
	_controller = _game_map.get_camera_controller()
	UiMotion.user_reduce = false


func after_each() -> void:
	UiMotion.user_reduce = false
	UIManager.set_street_hints(false)
	UIManager.clear_hints()
	CanopyFade.reset_windows()
	await get_tree().process_frame
	FoliageLight.last_sun = PainterStateReset.LAST_SUN_FRESH
	FoliageDensityController.fraction = 1.0


func after_all() -> void:
	FoliageLight.last_sun = PainterStateReset.LAST_SUN_FRESH
	FoliageDensityController.fraction = 1.0


func _camera() -> Camera3D:
	return _game_map.camera_node


func _key(code: Key, shift := false, alt := false, ctrl := false) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = true
	key.shift_pressed = shift
	key.alt_pressed = alt
	key.ctrl_pressed = ctrl
	return key


func _action(action_name: StringName, pressed: bool) -> InputEventAction:
	var event := InputEventAction.new()
	event.action = action_name
	event.pressed = pressed
	return event


func _step_controller(seconds: float) -> void:
	var steps := int(ceilf(seconds / FRAME))
	for _i in steps:
		_controller._process(FRAME)


func _ground_center(camera: Camera3D) -> Vector3:
	var center := WorldView.canvas_size(_game_map.world_viewport) * 0.5
	var origin := camera.project_ray_origin(center)
	var dir := camera.project_ray_normal(center)
	return origin + dir * (-origin.y / dir.y)


# --- 1. Defaults & pure math ---


func test_orbit_view_remains_default_mode() -> void:
	assert_same(_controller.view_mode(), _controller.orbit_view())
	assert_eq(_controller.view_mode().mode_name(), &"orbit")
	assert_eq(_camera().projection, Camera3D.PROJECTION_ORTHOGONAL)
	assert_false(_controller.is_perspective_orbit())
	assert_true(_controller.is_tabletop_mode())
	assert_false(_controller.compass.is_perspective())


func test_fov_and_eye_glide_compatible_distance_framing_math() -> void:
	assert_gte(PerspectiveOrbitView.FOV_DEG, 34.0, "FOV within 34..38 deg")
	assert_lte(PerspectiveOrbitView.FOV_DEG, 38.0, "FOV within 34..38 deg")
	for h: float in [2.0, 13.85, 34.0, 80.0]:
		var d := PerspectiveOrbitView.distance_for_size(h)
		assert_almost_eq(
			d,
			EyeGlideRig.start_distance(h, PerspectiveOrbitView.FOV_DEG),
			0.0001,
			"matches EyeGlideRig.start_distance"
		)
		assert_almost_eq(
			PerspectiveOrbitView.size_for_distance(d), h, 0.0001, "exact inverse framing"
		)
	assert_gte(
		PerspectiveOrbitView.far_plane_for_distance(20.0),
		PerspectiveOrbitView.FAR_MIN,
		"far plane meets minimum"
	)
	assert_gte(
		PerspectiveOrbitView.far_plane_for_distance(600.0),
		600.0 + PerspectiveOrbitView.FAR_MARGIN,
		"far plane extends past large map distance"
	)


func test_clearance_distance_keeps_camera_above_terrain() -> void:
	var back_y := sin(deg_to_rad(CameraRig.HOME_PITCH))
	# Flat ground at min zoom (d = 3.08 m, y = 1.13 m > 1.0 m clearance): unchanged.
	var base := PerspectiveOrbitView.distance_for_size(2.0)
	assert_almost_eq(
		PerspectiveOrbitView.clamped_clearance_distance(base, 0.0, back_y, 0.0),
		base,
		0.0001,
		"already above clearance"
	)
	# Raised cliff behind pivot (terrain at y = 8 m): lifts along view ray to >= 9 m.
	var lifted := PerspectiveOrbitView.clamped_clearance_distance(base, 0.0, back_y, 8.0)
	assert_gt(lifted, base)
	assert_almost_eq(lifted * back_y, 8.0 + PerspectiveOrbitView.CAMERA_GROUND_CLEARANCE_M, 0.001)


func test_ray_plane_hit_and_pan_delta_on_plane() -> void:
	var hit: Variant = PerspectiveOrbitView.ray_plane_hit(
		Vector3(0.0, 10.0, 10.0), Vector3(0.0, -1.0, -1.0), 0.0
	)
	assert_typeof(hit, TYPE_VECTOR3)
	assert_true((hit as Vector3).is_equal_approx(Vector3.ZERO))
	# Flat or upward rays return null.
	assert_null(
		PerspectiveOrbitView.ray_plane_hit(Vector3(0.0, 10.0, 0.0), Vector3(0.0, 0.0, -1.0), 0.0)
	)
	assert_null(
		PerspectiveOrbitView.ray_plane_hit(Vector3(0.0, 10.0, 0.0), Vector3(0.0, 0.5, -1.0), 0.0)
	)
	# Dragging pointer right shifts holder left so grabbed world point stays under cursor.
	var delta := PerspectiveOrbitView.pan_delta_on_plane(
		Vector3(0.0, 10.0, 10.0),
		Vector3(0.0, -1.0, -1.0),
		Vector3(0.0, 10.0, 10.0),
		Vector3(0.2, -1.0, -1.0),
		0.0,
		100.0
	)
	assert_almost_eq(delta.x, -2.0, 0.001)
	assert_eq(delta.y, 0.0)
	# Step cap bounds extreme grazing deltas.
	var capped := PerspectiveOrbitView.pan_delta_on_plane(
		Vector3(0.0, 10.0, 10.0),
		Vector3(0.0, -1.0, -1.0),
		Vector3(0.0, 10.0, 10.0),
		Vector3(5.0, -1.0, -1.0),
		0.0,
		5.0
	)
	assert_almost_eq(capped.length(), 5.0, 0.001)


func test_activation_preserves_pivot_and_configures_perspective_camera() -> void:
	var ortho_pivot := _ground_center(_camera())
	var ortho_zoom := _controller.orbit_view().target_zoom
	_controller.set_view_mode(_controller.perspective_orbit_view())
	var cam := _camera()
	var persp := _controller.perspective_orbit_view()
	assert_eq(_controller.view_mode().mode_name(), &"perspective_orbit")
	assert_eq(cam.projection, Camera3D.PROJECTION_PERSPECTIVE)
	assert_eq(cam.keep_aspect, Camera3D.KEEP_HEIGHT)
	assert_almost_eq(cam.fov, PerspectiveOrbitView.FOV_DEG, 0.0001)
	assert_almost_eq(_controller.view_mode().fov_deg(), PerspectiveOrbitView.FOV_DEG, 0.0001)
	assert_almost_eq(cam.near, PerspectiveOrbitView.NEAR_PLANE, 0.0001)
	assert_gte(cam.far, PerspectiveOrbitView.FAR_MIN)
	assert_true(cam.has_meta(CameraRig.PERSPECTIVE_ORBIT_META))
	assert_false(CameraRig.is_street_perspective(cam), "tabletop perspective is not street view")
	assert_almost_eq(persp.target_zoom, ortho_zoom, 0.001)
	assert_almost_eq(cam.size, persp.corrected_size(ortho_zoom), 0.001)
	assert_true(_game_map.eye_view_antialiasing, "perspective tabletop raises MSAA smoothing")
	var persp_pivot := _ground_center(cam)
	assert_almost_eq(persp_pivot.x, ortho_pivot.x, 0.02, "pivot X preserved on switch")
	assert_almost_eq(persp_pivot.z, ortho_pivot.z, 0.02, "pivot Z preserved on switch")
	assert_eq(_game_map.cameraholder_node.global_position.y, 0.0, "holder Y stays on ground plane")


func test_narrow_viewport_scales_distance_without_distorting_fov() -> void:
	_controller.set_view_mode(_controller.perspective_orbit_view())
	var persp := _controller.perspective_orbit_view()
	_game_map.world_viewport.size_2d_override = Vector2i.ZERO
	_game_map.world_viewport.size_2d_override_stretch = false
	_game_map.world_viewport.size = Vector2i(1920, 1080)
	persp.viewport_resized()
	var wide_dist := persp.current_distance()
	_game_map.world_viewport.size = Vector2i(1000, 1000)
	persp.viewport_resized()
	var square_dist := persp.current_distance()
	assert_gt(square_dist, wide_dist * 1.5, "narrow window backs off to preserve horizontal span")
	assert_almost_eq(_camera().fov, PerspectiveOrbitView.FOV_DEG, 0.0001, "FOV stays undistorted")


# --- 2. Ray picking & subsystem coordination ---


func test_token_ray_picking_hits_token_at_pivot_in_perspective_tabletop() -> void:
	_controller.set_view_mode(_controller.perspective_orbit_view())
	var persp := _controller.perspective_orbit_view()
	persp.frame_ground(Vector2(4.0, -3.0), 14.0)
	var body := StaticBody3D.new()
	body.collision_layer = CameraController.TOKEN_COLLISION_LAYER
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.2, 2.0, 1.2)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3(4.0, 1.0, -3.0)
	_game_map.map_container.add_child(body)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var center := WorldView.canvas_size(_game_map.world_viewport) * 0.5
	assert_true(
		_controller.is_mouse_over_token(center),
		"perspective tabletop ray hits token at screen center"
	)
	assert_false(
		_controller.is_mouse_over_token(Vector2(20.0, 20.0)), "ray off to corner misses token"
	)


func test_drag_controller_uses_physics_ray_with_extended_reach_in_perspective_tabletop() -> void:
	_controller.set_view_mode(_controller.perspective_orbit_view())
	_controller.set_zoom_limits(2.0, 120.0)
	var persp := _controller.perspective_orbit_view()
	# Zoom far out so camera distance > DragController.ray_depth (100 m): 80 m -> ~123 m distance.
	persp.frame_ground(Vector2.ZERO, 80.0)
	assert_gt(persp.current_distance(), 110.0, "camera is farther than default 100 m ray_depth")
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 0.5, 200.0)
	shape.shape = box
	floor_body.add_child(shape)
	floor_body.position = Vector3(0.0, -0.25, 0.0)
	_game_map.map_container.add_child(floor_body)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var drag := _game_map.drag_and_drop_node
	# Even with ground_height pointing elsewhere, perspective tabletop uses the physics ray.
	drag.ground_height = func(_xz: Vector2) -> float: return -50.0
	var token_body := StaticBody3D.new()
	var token_shape := CollisionShape3D.new()
	token_shape.shape = BoxShape3D.new()
	token_body.add_child(token_shape)
	var subject := Draggable3D.new()
	subject.add_child(token_body)
	subject.position = Vector3(1000.0, 1000.0, 1000.0)
	_game_map.map_container.add_child(subject)
	drag.begin_drag(subject)
	var center := WorldView.canvas_size(_game_map.world_viewport) * 0.5
	drag.update_target_position(center)
	assert_true(drag.has_target(), "physics ray reached floor beyond 100 m")
	assert_almost_eq(drag.get_target_ground_position().x, 0.0, 0.1)
	assert_almost_eq(drag.get_target_ground_position().y, 0.0, 0.1)
	assert_almost_eq(drag.get_target_ground_position().z, 0.0, 0.1)
	drag.cancel_drag()


func test_grid_overlay_view_ground_and_sun_gizmo_center_on_tabletop_pivot() -> void:
	_game_map.setup_grid_overlay()
	_game_map.setup_sun_gizmo()
	_controller.set_view_mode(_controller.perspective_orbit_view())
	var persp := _controller.perspective_orbit_view()
	persp.frame_ground(Vector2(12.0, -8.0), 16.0)
	# ViewGround.eye_center is null for tabletop perspective -> spawns land at screen center.
	assert_null(ViewGround.eye_center(_game_map))
	var landing := SessionParty.camera_ground_point(_game_map)
	assert_almost_eq(landing.x, 12.0, 0.05)
	assert_almost_eq(landing.z, -8.0, 0.05)
	# GridOverlay centers its fade on the pivot, not 5 m ahead of the floating camera.
	var grid := _game_map.get_grid_overlay()
	grid.set_floor_level(0.0)
	grid.show_grid_immediate()
	grid._process(FRAME)
	var grid_center: Vector3 = grid._material.get_shader_parameter("grid_center")
	assert_almost_eq(grid_center.x, 12.0, 0.05, "grid fade centered on pivot X")
	assert_almost_eq(grid_center.z, -8.0, 0.05, "grid fade centered on pivot Z")
	# SunGizmoTool ring centers on the tabletop pivot.
	var gizmo := _game_map.get_sun_gizmo()
	var gizmo_center: Vector3 = gizmo._viewport_center_ground_point()
	assert_almost_eq(gizmo_center.x, 12.0, 0.05, "sun gizmo ring at pivot X")
	assert_almost_eq(gizmo_center.z, -8.0, 0.05, "sun gizmo ring at pivot Z")


func test_canopy_fade_and_ground_thinner_treat_perspective_tabletop_as_tabletop() -> void:
	_game_map.world_viewport.size_2d_override = Vector2i.ZERO
	_game_map.world_viewport.size_2d_override_stretch = false
	_game_map.world_viewport.size = Vector2i(1920, 1080)
	_controller.set_view_mode(_controller.perspective_orbit_view())
	_controller.set_zoom_limits(2.0, 60.0)
	var persp := _controller.perspective_orbit_view()
	persp.frame_ground(Vector2.ZERO, 13.85)
	_controller.capture_home_position()
	_step_controller(FRAME)
	assert_eq(
		CanopyFade._last_eye,
		Vector4.ZERO,
		"tabletop perspective does not enable street-level eye canopy fade"
	)
	assert_eq(
		CanopyFade._last_eye_grass,
		0.0,
		"tabletop perspective does not enable street-level near grass"
	)
	var thinner := _game_map._ground_thinner
	assert_almost_eq(thinner.target_fraction(), 1.0, 0.001, "full cover at home zoom")
	persp.frame_ground(Vector2.ZERO, 40.0)
	assert_lt(thinner.target_fraction(), 1.0, "zoomed-out perspective tabletop thins ground cover")


func test_eye_sky_and_skirt_backdrop_coordinate_on_perspective_switch_and_restore() -> void:
	var shader := Shader.new()
	shader.code = """
shader_type sky;
uniform float eye_on = 0.0;
uniform float eye_seed = 0.0;
uniform float hill_height_deg = 0.0;
uniform float hill_period = 0.0;
uniform float hill_angular = 0.0;
uniform float crown_deg = 0.0;
uniform float crown_freq = 0.0;
uniform float crown_shape = 0.0;
uniform vec4 foot_color : source_color = vec4(0.3, 0.4, 0.35, 1.0);
void sky() { COLOR = foot_color.rgb; }
"""
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = shader
	sky_mat.set_meta(EyeSky.PAINTED_LOOK_SKY_META, true)
	sky_mat.set_shader_parameter(&"foot_color", Color(0.3, 0.4, 0.35, 1.0))
	var sky_res := Sky.new()
	sky_res.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky_res
	env.sky_custom_fov = LevelEnvironmentManager.SKY_ORTHO_FOV_DEG
	env.fog_sky_affect = 0.9
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	_game_map.world_viewport.add_child(world_env)

	_controller.eye.sky.set_map("temperate_forest", 42)
	_controller.set_view_mode(_controller.perspective_orbit_view())
	assert_almost_eq(env.sky_custom_fov, 0.0, 0.0001, "perspective tabletop uses true sky FOV")
	assert_almost_eq(float(sky_mat.get_shader_parameter(&"eye_on")), 1.0, 0.0001)
	assert_lte(env.fog_sky_affect, EyeSky.PAINTER_SKY_FOG + 0.0001)
	var skirt_persp := SkirtBackdrop.uniforms(env, -_camera().global_basis.z)
	assert_almost_eq(
		float(skirt_persp["skirt_hold_m"]),
		SkirtBackdrop.EYE_HOLD_M,
		0.001,
		"SkirtBackdrop holds fade past map edge under perspective sky"
	)

	# Returning to OrbitView restores flat ortho sky, fog_sky_affect, and skirt hold = 0.
	_controller.set_view_mode(_controller.orbit_view())
	assert_almost_eq(
		env.sky_custom_fov,
		LevelEnvironmentManager.SKY_ORTHO_FOV_DEG,
		0.0001,
		"ortho restores 2-deg sky FOV"
	)
	assert_almost_eq(float(sky_mat.get_shader_parameter(&"eye_on")), 0.0, 0.0001)
	assert_almost_eq(env.fog_sky_affect, 0.9, 0.0001, "fog_sky_affect restored")
	var skirt_ortho := SkirtBackdrop.uniforms(env, -_camera().global_basis.z)
	assert_almost_eq(float(skirt_ortho["skirt_hold_m"]), 0.0, 0.001)


func test_shadow_distance_fit_covers_large_map_in_perspective_tabletop() -> void:
	var env_mgr := LevelEnvironmentManager.new()
	env_mgr.setup(_game_map)
	var level := LevelData.new()
	env_mgr.apply_level_environment(level, _game_map.world_viewport)
	_controller.set_view_mode(_controller.perspective_orbit_view())
	_controller.set_zoom_limits(2.0, 120.0)
	_controller.perspective_orbit_view().frame_ground(Vector2.ZERO, 80.0)
	var bounds := AABB(Vector3(-120.0, 0.0, -120.0), Vector3(240.0, 20.0, 240.0))
	var dist := env_mgr.fit_shadow_distance_to_view(
		_camera(), WorldView.canvas_size(_game_map.world_viewport), bounds, 0.0
	)
	var far_depth := LevelEnvironmentManager.far_bounds_depth(_camera(), bounds)
	assert_gte(dist, far_depth, "shadows reach far side of large map from elevated camera")
	env_mgr.clear()


# --- 3. Pan, zoom toward cursor, yaw/pitch orbit, bounds clamping & Home ---


func test_wasd_pan_zoom_toward_cursor_and_bounds_clamping() -> void:
	_controller.set_view_mode(_controller.perspective_orbit_view())
	var persp := _controller.perspective_orbit_view()
	var bounds := AABB(Vector3(-20.0, 0.0, -20.0), Vector3(40.0, 4.0, 40.0))
	_controller.set_map_bounds(bounds)
	_controller.set_zoom_limits(2.0, 60.0)
	persp.frame_ground(Vector2.ZERO, 14.0)

	# WASD forward moves pivot away from viewer (screen_up at yaw 45 is (-0.707, 0, -0.707)).
	_controller._unhandled_key_input(_action(&"camera_move_forward", true))
	_step_controller(0.3)
	var moved := _game_map.cameraholder_node.global_position
	assert_lt(moved.x, -1.0, "W pans along -X at yaw 45")
	assert_lt(moved.z, -1.0, "W pans along -Z at yaw 45")
	_controller._unhandled_key_input(_action(&"camera_move_forward", false))
	_step_controller(1.0)
	assert_true(_controller.is_at_rest(), "comes to rest after key release")

	# Clamping holds pivot inside bounds + 15% margin ([-26, 26]).
	persp.frame_ground(Vector2(200.0, -200.0), 14.0)
	persp.clamp_to_bounds()
	var clamped := _game_map.cameraholder_node.global_position
	var max_edge := 20.0 + 40.0 * PerspectiveOrbitView.MAP_BOUNDS_MARGIN_FACTOR
	assert_almost_eq(clamped.x, max_edge, 0.05)
	assert_almost_eq(clamped.z, -max_edge, 0.05)

	# Zooming out past fit_size recenters onto map center (0, 0).
	persp.frame_ground(Vector2(20.0, -20.0), persp.fit_size + 5.0)
	persp.clamp_to_bounds()
	assert_almost_eq(_game_map.cameraholder_node.global_position.x, 0.0, 0.05, "recentered X")
	assert_almost_eq(_game_map.cameraholder_node.global_position.z, 0.0, 0.05, "recentered Z")

	# Zoom toward off-center cursor keeps the ground point under that cursor anchored.
	persp.frame_ground(Vector2.ZERO, 18.0)
	var cursor := WorldView.canvas_size(_game_map.world_viewport) * Vector2(0.7, 0.65)
	_controller.record_mouse_position(cursor)
	var before: Vector3 = PerspectiveOrbitView.ray_plane_hit(
		_camera().project_ray_origin(cursor), _camera().project_ray_normal(cursor), 0.0
	)
	_controller.zoom_in_step()
	_controller.zoom_in_step()
	_step_controller(1.0)
	assert_almost_eq(persp.current_zoom(), 15.0, 0.01)
	var after: Vector3 = PerspectiveOrbitView.ray_plane_hit(
		_camera().project_ray_origin(cursor), _camera().project_ray_normal(cursor), 0.0
	)
	assert_almost_eq(after.x, before.x, 0.05, "cursor zoom keeps world X anchored")
	assert_almost_eq(after.z, before.z, 0.05, "cursor zoom keeps world Z anchored")


func test_drag_pan_and_yaw_pitch_orbit_keep_pivot() -> void:
	_controller.set_view_mode(_controller.perspective_orbit_view())
	var persp := _controller.perspective_orbit_view()
	persp.frame_ground(Vector2(2.0, 3.0), 14.0)

	# MMB drag pan moves holder so grabbed ground follows cursor.
	var p0 := WorldView.canvas_size(_game_map.world_viewport) * 0.5
	var p1 := p0 + Vector2(120.0, 60.0)
	var grabbed: Vector3 = PerspectiveOrbitView.ray_plane_hit(
		_camera().project_ray_origin(p0), _camera().project_ray_normal(p0), 0.0
	)
	_controller.start_pan(p0)
	assert_true(persp.is_panning())
	var motion := InputEventMouseMotion.new()
	motion.position = p1
	_controller.handle_pan_mouse_motion(motion)
	_controller.stop_pan()
	assert_false(persp.is_panning())
	var now_under: Vector3 = PerspectiveOrbitView.ray_plane_hit(
		_camera().project_ray_origin(p1), _camera().project_ray_normal(p1), 0.0
	)
	assert_almost_eq(now_under.x, grabbed.x, 0.05, "grabbed X stayed under cursor")
	assert_almost_eq(now_under.z, grabbed.z, 0.05, "grabbed Z stayed under cursor")

	# Yaw snap & pitch tilt keep the screen-center pivot stationary.
	var pivot_before := _ground_center(_camera())
	_controller.set_yaw_now(135.0)
	_controller.set_pitch_now(65.0)
	var pivot_after := _ground_center(_camera())
	assert_almost_eq(pivot_after.x, pivot_before.x, 0.02, "orbit kept pivot X")
	assert_almost_eq(pivot_after.z, pivot_before.z, 0.02, "orbit kept pivot Z")
	assert_almost_eq(_controller.current_pitch(), 65.0, 0.001)

	# Top-down O toggle and Home reset.
	_controller._unhandled_key_input(_key(KEY_O))
	_step_controller(1.0)
	assert_almost_eq(_controller.current_pitch(), CameraRig.TOP_DOWN_PITCH, 0.05)


# --- 4. Mode transitions (Ortho <-> Perspective Tabletop <-> EyeView) & Authoring ---


func test_shift_v_toggles_perspective_in_play_and_authoring() -> void:
	assert_same(_controller.view_mode(), _controller.orbit_view())
	_controller._unhandled_key_input(_key(KEY_V, true))
	assert_same(_controller.view_mode(), _controller.perspective_orbit_view())
	assert_true(_controller.compass.is_perspective())
	_controller._unhandled_key_input(_key(KEY_V, true))
	assert_same(_controller.view_mode(), _controller.orbit_view())
	assert_false(_controller.compass.is_perspective())

	# Authoring allows Shift+V perspective tabletop while still blocking bare V street view.
	_game_map.setup_authoring()
	_controller._unhandled_key_input(_key(KEY_V, true))
	assert_same(_controller.view_mode(), _controller.perspective_orbit_view())
	_controller._unhandled_key_input(_key(KEY_V, false))
	assert_same(
		_controller.view_mode(),
		_controller.perspective_orbit_view(),
		"bare V stays blocked in authoring"
	)
	_controller.view().tilt_by(-CameraCompass.TILT_STEP)
	assert_same(
		_controller.view_mode(),
		_controller.perspective_orbit_view(),
		"flatter tilt past home stays in perspective tabletop in authoring"
	)


func test_transitions_between_perspective_tabletop_and_eye_view_instant_and_glided() -> void:
	_controller.set_view_mode(_controller.perspective_orbit_view())
	var persp := _controller.perspective_orbit_view()
	persp.frame_ground(Vector2(5.0, -4.0), 16.0)
	_controller.set_pitch_now(32.0)

	# Instant enter & leave street returns to PerspectiveOrbitView with yaw/pitch preserved.
	_controller.view().enter_street(false)
	assert_same(_controller.view_mode(), _controller.eye)
	assert_false(_camera().has_meta(CameraRig.PERSPECTIVE_ORBIT_META))
	assert_true(CameraRig.is_street_perspective(_camera()))
	assert_false(_controller.compass.is_perspective())
	_controller.set_yaw_now(135.0)
	_controller.view().leave_street(false)
	assert_same(_controller.view_mode(), persp, "instant leave returns to perspective tabletop")
	assert_true(_camera().has_meta(CameraRig.PERSPECTIVE_ORBIT_META))
	assert_almost_eq(_controller.current_yaw(), 135.0, 0.01)
	assert_almost_eq(_controller.current_pitch(), 32.0, 0.01)
	assert_true(_controller.compass.is_perspective())

	# Smooth glide enter & glide out returns to PerspectiveOrbitView cleanly.
	_controller.view().enter_street(true)
	assert_same(_controller.view_mode(), _controller.eye)
	assert_true(_controller.eye.is_view_gliding())
	_step_controller(EyeGlideRig.SECONDS + 0.2)
	assert_false(_controller.eye.is_view_gliding())
	_controller.view().leave_street(true)
	assert_true(_controller.eye.is_view_gliding(), "climbing out smoothly")
	_step_controller(EyeGlideRig.SECONDS + 0.2)
	assert_same(_controller.view_mode(), persp, "glided leave lands back in perspective tabletop")
	assert_true(_controller.compass.is_perspective())

	# O key from EyeView returns to PerspectiveOrbitView and tilts top-down.
	_controller.view().enter_street(false)
	_controller._unhandled_key_input(_key(KEY_O))
	assert_same(_controller.view_mode(), persp, "O leaves eye back to perspective tabletop")
	_step_controller(1.0)
	assert_almost_eq(_controller.current_pitch(), CameraRig.TOP_DOWN_PITCH, 0.05)

	# Home from EyeView (entered from PerspectiveOrbitView) returns to PerspectiveOrbitView home.
	_controller.set_pitch_now(21.6)
	persp.frame_ground(Vector2(1.0, 2.0), 14.0)
	_controller.capture_home_position()
	persp.frame_ground(Vector2(10.0, -9.0), 18.0)
	_controller.view().enter_street(false)
	UiMotion.user_reduce = true
	_controller._unhandled_key_input(_action(&"camera_reset", true))
	assert_same(_controller.view_mode(), persp, "Home leaves eye to perspective tabletop")
	assert_almost_eq(persp.target_zoom, 14.0, 0.01)

	# Home from EyeView with smooth glide enabled returns to PerspectiveOrbitView and resets Home.
	UiMotion.user_reduce = false
	persp.frame_ground(Vector2(10.0, -9.0), 18.0)
	_controller.view().enter_street(false)
	_controller._unhandled_key_input(_action(&"camera_reset", true))
	assert_true(_controller.eye.is_view_gliding(), "Home glides out smoothly from eye")
	_step_controller(EyeGlideRig.SECONDS + 0.2)
	assert_same(_controller.view_mode(), persp, "glided Home lands in perspective tabletop")
	assert_almost_eq(persp.target_zoom, 14.0, 0.01, "glided Home targets home zoom")

	# Tilting flatter past home in Play enters EyeView from PerspectiveOrbitView.
	_controller.set_pitch_now(CameraRig.MIN_PITCH)
	_controller.view().tilt_by(-CameraCompass.TILT_STEP)
	assert_same(_controller.view_mode(), _controller.eye, "tilt past home enters street view")
	_controller.view().leave_street(false)
	assert_same(_controller.view_mode(), persp)

	# Explicit set_view_mode(orbit_view()) from EyeView is never hijacked.
	_controller.view().enter_street(false)
	_controller.set_view_mode(_controller.orbit_view())
	assert_same(_controller.view_mode(), _controller.orbit_view())
	assert_eq(_camera().projection, Camera3D.PROJECTION_ORTHOGONAL)


func test_token_markers_and_weather_renderer_coordinate_with_perspective_tabletop() -> void:
	_game_map.world_viewport.size_2d_override = Vector2i.ZERO
	_game_map.world_viewport.size_2d_override_stretch = false
	_game_map.world_viewport.size = Vector2i(1920, 1080)
	_controller.set_view_mode(_controller.perspective_orbit_view())
	var persp := _controller.perspective_orbit_view()
	persp.frame_ground(Vector2(6.0, -5.0), 18.0)
	# TokenMarkers: perspective depth-based pin sizing, but no street-only edge arrows.
	var markers := _game_map.world_viewport.get_node_or_null("TokenMarkers") as TokenMarkers
	assert_not_null(markers)
	markers._process(FRAME)
	assert_null(markers.arrows_node(), "no street edge arrows in tabletop perspective")
	var near_px := markers._head_at_px(Vector3(6.0, 0.0, -5.0), TokenMarkers.HEAD_PX)
	assert_gt(near_px, 0.0, "perspective pin head meters computed cleanly")
	# WeatherRenderer: centers over ground pivot and sizes emission box from camera.size.
	var env_mgr := LevelEnvironmentManager.new()
	env_mgr.setup(_game_map)
	_game_map.setup_weather(env_mgr)
	var weather := _game_map._weather_renderer
	weather._update_emitter_positions()
	assert_almost_eq(weather._rain_emitter.global_position.x, 6.0, 0.05)
	assert_almost_eq(weather._rain_emitter.global_position.z, -5.0, 0.05)
	var rain_mat := weather._rain_emitter.process_material as ParticleProcessMaterial
	var expected_half := WeatherRenderer.emission_half_extent(
		false, _camera().size, Vector2i(1920, 1080)
	)
	assert_almost_eq(rain_mat.emission_box_extents.x, expected_half, 0.1)
	_game_map.clear_weather()
	env_mgr.clear()


# --- 5. CameraCompass toggle UI ---


func test_camera_compass_perspective_toggle_hit_test_signal_tooltip_and_dimensions() -> void:
	var compass := _controller.compass
	var disc := (CameraCompass.FOLD_RADIUS + 4.0) * 2.0
	assert_eq(compass.size, Vector2(disc, disc), "closed compass size unchanged")
	assert_false(compass.perspective_at(compass._turn_center()), "not hittable while closed")

	compass.toggle_card()
	assert_true(compass.is_card_open())
	assert_eq(compass.size.x, CameraCompass.FOLD_WIDTH, "open compass width unchanged")
	var btn_pt := compass._turn_center()
	assert_true(compass.perspective_at(btn_pt), "center of turn row hits perspective toggle")
	assert_eq(compass.button_at(btn_pt), 0, "does not collide with turn chevrons")
	assert_string_contains(compass._get_tooltip(btn_pt), "Shift+V")
	assert_string_contains(compass._get_tooltip(btn_pt), "orthographic")

	# Clicking toggles into PerspectiveOrbitView and updates tooltip & state.
	compass._press(btn_pt)
	assert_same(_controller.view_mode(), _controller.perspective_orbit_view())
	assert_true(compass.is_perspective())
	assert_string_contains(compass._get_tooltip(btn_pt), "perspective")

	# Clicking again returns to Orthographic OrbitView.
	compass._press(btn_pt)
	assert_same(_controller.view_mode(), _controller.orbit_view())
	assert_false(compass.is_perspective())
	compass.toggle_card()


# --- 6. Clean teardown ---


func test_deactivating_perspective_tabletop_clears_all_state_and_restores_orbit() -> void:
	var cam := _camera()
	var orig_far := cam.far
	var orig_fov := cam.fov
	var orig_keep := cam.keep_aspect
	var orig_size := cam.size

	_controller.set_view_mode(_controller.perspective_orbit_view())
	var persp := _controller.perspective_orbit_view()
	persp.handle_input(_action(&"camera_move_forward", true))
	persp.camera_velocity = Vector3(4.0, 0.0, 4.0)
	persp.current_edge_pan = Vector2(0.5, -0.5)
	persp.pan_begin(Vector2(100.0, 100.0), true)
	persp.focus_on(Vector3(10.0, 0.0, 10.0))

	_controller.set_view_mode(_controller.orbit_view())
	assert_eq(persp.camera_move_dir, Vector3.ZERO, "held keys cleared")
	assert_eq(persp.camera_velocity, Vector3.ZERO, "velocity cleared")
	assert_eq(persp.current_edge_pan, Vector2.ZERO, "edge pan cleared")
	assert_false(persp.is_panning(), "drag pan cleared")
	assert_false(persp.is_rmb_pan_active(), "RMB pan cleared")
	assert_false(cam.has_meta(CameraRig.PERSPECTIVE_ORBIT_META), "metadata removed")
	assert_false(_game_map.eye_view_antialiasing, "AA smoothing restored")
	assert_eq(cam.projection, Camera3D.PROJECTION_ORTHOGONAL)
	assert_almost_eq(cam.far, orig_far, 0.001, "far plane restored")
	assert_almost_eq(cam.fov, orig_fov, 0.001, "fov restored")
	assert_eq(cam.keep_aspect, orig_keep, "keep_aspect restored")
	assert_almost_eq(cam.size, orig_size, 0.01, "ortho size intact")


func test_raised_terrain_keeps_pivot_centered_and_camera_above_ground() -> void:
	var field := GroundHeightField.new()
	field._frame = _game_map.map_container
	field.origin = Vector2(-50.0, -50.0)
	field.step = Vector2(50.0, 50.0)
	field.columns = 3
	field.rows = 3
	field.heights = PackedFloat32Array([6.0, 6.0, 6.0, 6.0, 6.0, 6.0, 6.0, 6.0, 6.0])
	_game_map.set_grid_ground(field)
	_controller.set_ground_top(6.0)

	var center := WorldView.canvas_size(_game_map.world_viewport) * 0.5
	var ortho_origin := _camera().project_ray_origin(center)
	var ortho_dir := _camera().project_ray_normal(center)
	var ortho_hill := GridOverlay.look_center(ortho_origin, ortho_dir, 0.0, field.world_height_at)

	_controller.set_view_mode(_controller.perspective_orbit_view())
	var persp := _controller.perspective_orbit_view()
	var persp_origin := _camera().project_ray_origin(center)
	var persp_dir := _camera().project_ray_normal(center)
	var persp_hill := GridOverlay.look_center(persp_origin, persp_dir, 0.0, field.world_height_at)
	assert_almost_eq(persp_hill.x, ortho_hill.x, 0.05, "sculpted hill X preserved on switch")
	assert_almost_eq(persp_hill.z, ortho_hill.z, 0.05, "sculpted hill Z preserved on switch")
	assert_gt(_camera().global_position.y, 6.0 + PerspectiveOrbitView.CAMERA_GROUND_CLEARANCE_M)

	# Zooming all the way in to min_zoom still keeps camera strictly above the raised ground.
	persp.frame_ground(Vector2(persp_hill.x, persp_hill.z), persp.min_zoom)
	assert_gt(_camera().global_position.y, 6.0 + PerspectiveOrbitView.CAMERA_GROUND_CLEARANCE_M)

	# Switching back to OrbitView keeps the exact same raised hill point centered on screen.
	_controller.set_view_mode(_controller.orbit_view())
	var back_origin := _camera().project_ray_origin(center)
	var back_dir := _camera().project_ray_normal(center)
	var back_hill := GridOverlay.look_center(back_origin, back_dir, 0.0, field.world_height_at)
	assert_almost_eq(back_hill.x, persp_hill.x, 0.05, "hill X preserved returning to ortho")
	assert_almost_eq(back_hill.z, persp_hill.z, 0.05, "hill Z preserved returning to ortho")


func test_512m_far_plane_clears_opposite_corner_and_skirt_when_panned_to_corner() -> void:
	var bounds := AABB(Vector3(-256.0, 0.0, -256.0), Vector3(512.0, 20.0, 512.0))
	var span := Vector2(bounds.size.x, bounds.size.z).length()
	var pure_far := PerspectiveOrbitView.far_plane_for_distance(400.0, span)
	assert_gte(
		pure_far,
		(
			400.0
			+ span * PerspectiveOrbitView.FAR_MAP_SPAN_FACTOR
			+ PerspectiveOrbitView.FAR_SKIRT_PAD_M
		),
		"far plane includes scaled map diagonal plus skirt headroom"
	)

	_game_map.world_viewport.size_2d_override = Vector2i.ZERO
	_game_map.world_viewport.size_2d_override_stretch = false
	_game_map.world_viewport.size = Vector2i(1920, 1080)
	_controller.set_view_mode(_controller.perspective_orbit_view())
	_controller.set_zoom_limits(2.0, 600.0)
	_controller.set_map_bounds(bounds)
	var persp := _controller.perspective_orbit_view()
	# Pan near (+256, +256) at 21.6 deg pitch: opposite corner + 30 m skirt stays inside far plane.
	persp.frame_ground(Vector2(256.0, 256.0), 120.0)
	var cam := _camera()
	var forward := -cam.global_basis.z
	var far_skirt_corner := Vector3(-286.0, 0.0, -286.0)
	var corner_depth := (far_skirt_corner - cam.global_position).dot(forward)
	assert_lt(corner_depth, cam.far, "opposite corner + 30 m skirt is never clipped by camera.far")


func test_extended_ray_depths_reach_ground_and_tokens_beyond_1000m_on_512m_map() -> void:
	_game_map.world_viewport.size_2d_override = Vector2i.ZERO
	_game_map.world_viewport.size_2d_override_stretch = false
	_game_map.world_viewport.size = Vector2i(1920, 1080)
	_game_map.setup_measure_tool()
	var brush := _game_map.setup_brush_tool()
	_controller.set_view_mode(_controller.perspective_orbit_view())
	var bounds := AABB(Vector3(-256.0, 0.0, -256.0), Vector3(512.0, 20.0, 512.0))
	_controller.set_zoom_limits(2.0, 900.0)
	_controller.set_map_bounds(bounds)
	var persp := _controller.perspective_orbit_view()
	# Frame at zoom 720 m -> camera stands ~1108 m from the pivot (> 1000 m old floor).
	persp.frame_ground(Vector2.ZERO, 720.0)
	var cam := _camera()
	assert_gt(cam.global_position.length(), 1050.0, "camera is > 1050 m from origin")
	assert_gt(cam.far, cam.global_position.length() + 900.0, "camera.far clears 512 m span")

	# Broad ground floor (layer 1) covering the whole 512 m map + token at origin (layer 2).
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var floor_shape := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(2000.0, 1.0, 2000.0)
	floor_shape.shape = floor_box
	floor_body.add_child(floor_shape)
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	_game_map.map_container.add_child(floor_body)

	var token_body := StaticBody3D.new()
	token_body.collision_layer = CameraController.TOKEN_COLLISION_LAYER
	var token_shape := CollisionShape3D.new()
	var token_box := BoxShape3D.new()
	token_box.size = Vector3(8.0, 8.0, 8.0)
	token_shape.shape = token_box
	token_body.add_child(token_shape)
	token_body.position = Vector3(0.0, 4.0, 0.0)
	_game_map.map_container.add_child(token_body)
	await get_tree().physics_frame
	await get_tree().physics_frame

	var center := WorldView.canvas_size(_game_map.world_viewport) * 0.5
	var space := _game_map.world_viewport.find_world_3d().direct_space_state

	# 1. CameraController.is_mouse_over_token reaches beyond 1000 m.
	assert_true(
		_controller.is_mouse_over_token(center), "token ray pick reaches past 1000 m on 512 m map"
	)

	# 2. DragPlaceController.raycast_terrain reaches beyond 1000 m.
	var drop_hit := DragPlaceController.raycast_terrain(cam, space, center)
	assert_ne(drop_hit, Vector3.INF, "DragPlaceController hits ground past 1000 m")
	assert_almost_eq(drop_hit.x, 0.0, 0.5)
	assert_almost_eq(drop_hit.z, 0.0, 0.5)

	# 3. BrushTool._resolve_hit reaches beyond 1000 m (old RAY_LENGTH was 500 m).
	brush.pointer = center
	brush.has_pointer = true
	brush._resolve_hit()
	assert_ne(brush.hit, Vector3.INF, "BrushTool hits ground past 1000 m")
	assert_almost_eq(brush.hit.x, 0.0, 0.5)
	assert_almost_eq(brush.hit.z, 0.0, 0.5)

	# 4. MeasureTool._raycast reaches beyond 1000 m (reads viewport mouse, at (0, 0) headless).
	_controller.set_pitch_now(60.0)
	var vp_mouse := _game_map.world_viewport.get_mouse_position()
	var m_hit: Variant = PerspectiveOrbitView.ray_plane_hit(
		cam.project_ray_origin(vp_mouse), cam.project_ray_normal(vp_mouse), 0.0
	)
	assert_not_null(m_hit)
	floor_body.position = Vector3((m_hit as Vector3).x, -0.5, (m_hit as Vector3).z)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var measure := _game_map.get_measure_tool()
	var measure_hit := measure._raycast(false)
	assert_ne(measure_hit, Vector3.INF, "MeasureTool hits ground past 1000 m")
	assert_gt(cam.global_position.distance_to(measure_hit), 1000.0)


func test_capture_home_position_in_perspective_syncs_orbit_home_position() -> void:
	_game_map.world_viewport.size_2d_override = Vector2i.ZERO
	_game_map.world_viewport.size_2d_override_stretch = false
	_game_map.world_viewport.size = Vector2i(1920, 1080)
	_controller.set_view_mode(_controller.perspective_orbit_view())
	var persp := _controller.perspective_orbit_view()
	_controller.set_yaw_now(135.0)
	_controller.set_pitch_now(50.0)
	persp.frame_ground(Vector2(18.0, -14.0), 16.0)
	_controller.capture_home_position()

	# Switch back to OrbitView, move far away, then press Home: must frame (18, -14) at zoom 16.
	_controller.set_view_mode(_controller.orbit_view())
	var orbit := _controller.orbit_view()
	_controller.set_yaw_now(225.0)
	_controller.set_pitch_now(70.0)
	orbit.frame_ground(Vector2(-30.0, 25.0), 8.0)

	_controller._unhandled_key_input(_action(&"camera_reset", true))
	_step_controller(2.0)
	for tween in get_tree().get_processed_tweens():
		tween.custom_step(2.0)
	_step_controller(0.5)
	_controller.finish_zoom()

	assert_almost_eq(_controller.current_yaw(), CameraRig.HOME_YAW, 0.05)
	assert_almost_eq(_controller.current_pitch(), CameraRig.HOME_PITCH, 0.05)
	assert_almost_eq(orbit.target_zoom, 16.0, 0.01)
	var landed := _ground_center(_camera())
	assert_almost_eq(landed.x, 18.0, 0.05, "OrbitView Home frames Perspective home pivot X")
	assert_almost_eq(landed.z, -14.0, 0.05, "OrbitView Home frames Perspective home pivot Z")
