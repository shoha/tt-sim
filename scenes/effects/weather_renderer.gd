class_name WeatherRenderer
extends Node3D

## Manages weather particle effects (rain, snow, wind streaks). It draws no fog: the board's
## one fog is the Environment fog that Sky's Fog row sets, so a level saved with a weather
## fog_intensity renders Sky's fog only.
## Lives inside the SubViewport as a sibling of MapContainer.
## Call apply_weather() to set intensities; transitions are automatic.

const TRANSITION_DURATION := 1.0
const EMISSION_MARGIN := 1.25  # 25% beyond visible area to prevent pop-in at edges
## Half-width of the weather box around the eye (meters): the eye view's stand-in for the
## visible area.
const EYE_HALF_EXTENT := 20.0
## Upper cap on tabletop emission half-extent (meters) so wide 200 m+ zooms on 512 m maps keep
## rain/snow dense around the camera pivot and keep the collision heightfield bounded.
const MAX_HALF_EXTENT := 45.0
const RAIN_EMIT_HEIGHT := 10.0
const SNOW_EMIT_HEIGHT := 8.0
const WIND_EMIT_HEIGHT := 2.0
const COLLISION_HEIGHT_MIN := 20.0
const COLLISION_HEIGHT_MAX := 80.0
## Horizontal drift (meters) from the last captured collision heightfield center before re-snapping
## (UPDATE_MODE_WHEN_MOVED with follow_camera_enabled = false avoids per-frame depth passes).
const COLLISION_SNAP_STEP_M := 12.0
## Vertical elevation shift (meters) that triggers a collision heightfield re-snap.
const COLLISION_SNAP_Y_M := 4.0
## Box-size delta (meters) that triggers a collision heightfield resize and re-capture.
const COLLISION_SIZE_STEP_M := 8.0
const RAIN_VELOCITY_MIN := 12.0
const RAIN_VELOCITY_MAX := 16.0
const WIND_ALPHA := 0.4  # wind streak color alpha in a lull; brightens with gustiness
## Drawn frames between rain or snow starting and their collision heightfield going in
## (_sync_rain_collision); a drop takes about 0.6 s to reach the ground.
const COLLISION_DELAY_FRAMES := 2

## Global shader uniform for weather surface response:
##   vec4(rain_wetness, snow_dust, lightning_flash, 0.0)
const GLOBAL_WEATHER_SURFACE := &"weather_surface"
const WETNESS_RISE_S := 5.0
const WETNESS_DRY_S := 9.0
const SNOW_DUST_RISE_S := 7.0
const SNOW_DUST_MELT_S := 11.0
## Storm lightning thresholds (heavy rain + high wind) and soft double-pulse envelope timing.
const LIGHTNING_MIN_RAIN := 0.65
const LIGHTNING_MIN_WIND := 0.60
const LIGHTNING_INTERVAL_MIN_S := 14.0
const LIGHTNING_INTERVAL_MAX_S := 28.0
const LIGHTNING_DURATION_S := 0.42
const LIGHTNING_PEAK := 0.58

# Baseline (local-space) visibility_aabb half-extents, matching the AABB each
# emitter is created with. _grow_visibility_aabb() never shrinks below these.
const BASE_VISIBILITY_HALF_EXTENT := 30.0
const BASE_VISIBILITY_HALF_HEIGHT := 15.0

## Map geometry signals that invalidate the quantized rain/snow collision heightfield.
## Maps signal name -> expected argument count (0 or 1).
const _MAP_EDIT_SIGNALS := {
	&"ground_edited": 1,
	&"built": 1,
	&"buildings_changed": 0,
	&"cutaway_floor_changed": 1,
}

## Mirrors the last `weather_surface` global pushed to RenderingServer (readable in headless tests).
static var published_surface := Vector4.ZERO

## Number of times the wind was written to the materials (tests and the perf probe read it).
var wind_apply_count := 0
## Number of times the rain/snow collision heightfield snapped or re-captured (tests & profiler).
var collision_snap_count := 0

# Intensity targets (0.0-1.0)
var _rain_intensity := 0.0
var _snow_intensity := 0.0
var _wind_intensity := 0.0

# Live weather surface response (eased into weather_surface global uniform).
var _surface_wetness := 0.0
var _surface_snow_dust := 0.0
var _lightning_flash := 0.0
var _lightning_active := false
var _lightning_elapsed := 0.0
var _lightning_cooldown := LIGHTNING_INTERVAL_MIN_S
var _lightning_seed := 1337
var _last_half_extent := 20.0

# Global wind (docs/systems/wind.md phase b): the particles follow Wind, sampled at the view
# center and written to the process materials at most WindParticles.UPDATE_INTERVAL apart, only
# when the smoothed value moved.
var _view_center := Vector3.ZERO
var _wind_accum := 0.0
var _wind_primed := false
var _wind_smooth := Vector3.ZERO
var _gust_smooth := 0.0
var _wind_applied := Vector3.ZERO
var _gust_applied := 0.0

# Particle emitters
var _rain_emitter: GPUParticles3D = null
var _snow_emitter: GPUParticles3D = null
var _wind_emitter: GPUParticles3D = null

# Rain collision (_sync_rain_collision): the heightfield while rain or snow falls, and the
# Engine.get_frames_drawn() it goes in at (-1: none due). Snaps on a quantized grid with
# follow_camera_enabled = false so camera panning never triggers a per-frame depth pass.
var _rain_collision: GPUParticlesCollisionHeightField3D = null
var _collision_due_frame := -1
var _collision_snapped := false
var _collision_center := Vector3.ZERO
var _collision_size := Vector3.ZERO
var _collision_dirty := false
var _watched_map_container: Node = null
var _map_signal_links: Array = []  # Array of [Node, StringName, Callable]

# References
var _camera: Camera3D = null
var _environment_manager: LevelEnvironmentManager = null
var _ground_height_fn: Callable = Callable()

# Tweens for smooth transitions (keyed by emitter name)
var _emitter_tweens: Dictionary = {}


func _ready() -> void:
	set_process(false)


func _exit_tree() -> void:
	unbind_map_container()
	WaterRippleRegistry.clear_rain_state()
	WaterRippleRegistry.flush_disturbances(true)
	reset_surface_global()


func setup(camera: Camera3D, environment_manager: LevelEnvironmentManager) -> void:
	_camera = camera
	_environment_manager = environment_manager
	_create_emitters()
	bind_map_container(_resolve_map_container())
	_refresh_process_state()


## Optional callback `func(xz: Vector2) -> float` returning the live ground elevation at the
## camera pivot so emitters stay above sculpted hills and cliffs.
func set_ground_height_fn(fn: Callable) -> void:
	_ground_height_fn = fn


func _process(delta: float) -> void:
	_add_rain_collision_when_due()
	if _camera and is_instance_valid(_camera):
		_update_emitter_positions()
	if wind_due(delta):
		var state: WindState = Wind.state
		var motion: float = Wind.motion_scale()
		var gust := WindModel.gust_at(state, _view_center, Wind.clock())
		step_wind(Wind.wind_at(_view_center) * motion, state.gust_amp * gust * motion)
	_step_surface_response(delta)
	_step_rain_ripples()
	_refresh_process_state()


## Accumulates [param delta] and says whether the wind should be sampled now: at once when the
## particles were just switched on, else every WindParticles.UPDATE_INTERVAL.
func wind_due(delta: float) -> bool:
	_wind_accum += delta
	if _wind_primed and _wind_accum < WindParticles.UPDATE_INTERVAL:
		return false
	return true


## Feeds one wind sample (already scaled by the player's motion scale) through the smoothing and
## the change rule; writes the materials only when it moved. Returns whether it wrote.
func step_wind(wind: Vector3, gustiness: float) -> bool:
	var dt := _wind_accum
	_wind_accum = 0.0
	if not _wind_primed:
		_wind_primed = true
		_wind_smooth = wind
		_gust_smooth = gustiness
	else:
		_wind_smooth = WindParticles.smooth_toward(_wind_smooth, wind, dt)
		_gust_smooth = WindParticles.smooth_scalar(_gust_smooth, gustiness, dt)
		var moved := WindParticles.changed_enough(
			_wind_applied, _wind_smooth, _gust_applied, _gust_smooth
		)
		if not moved:
			return false
	_write_wind(_wind_smooth, _gust_smooth)
	return true


## Enable _process only while at least one emitter is actively emitting -- called
## whenever an emitter's `emitting` flag changes (see _transition_emitter()) so idle
## weather (all intensities at zero) costs nothing per frame.
func _refresh_process_state() -> void:
	var any_active := (
		(_rain_emitter and _rain_emitter.emitting)
		or (_snow_emitter and _snow_emitter.emitting)
		or (_wind_emitter and _wind_emitter.emitting)
		or _surface_wetness > 0.001
		or _surface_snow_dust > 0.001
		or _lightning_flash > 0.001
		or _rain_intensity > 0.001
		or _snow_intensity > 0.001
	)
	set_process(any_active)
	_sync_rain_collision()


## Whether rain or snow is falling (their particles stop on the collision heightfield).
func is_falling() -> bool:
	return bool(
		(_rain_emitter and _rain_emitter.emitting) or (_snow_emitter and _snow_emitter.emitting)
	)


## The heightfield rain and snow stop on exists only while one of them falls (and for one
## particle lifetime after), and goes in COLLISION_DELAY_FRAMES drawn frames after they start.
## It uses UPDATE_MODE_WHEN_MOVED with follow_camera_enabled = false on a quantized
## COLLISION_SNAP_STEP_M grid and RESOLUTION_256 over PROBE_CULL_MASK (terrain, roofs, buildings
## and bridges, excluding authored scatter grass), so camera panning pays 0 overhead depth passes
## on normal frames while keeping ground and roof collision intact. Adding it a few drawn frames
## after rain starts also avoids main-thread pipeline compiles on a map's first view.
func _sync_rain_collision() -> void:
	if is_falling():
		if _rain_collision == null and _collision_due_frame < 0:
			_collision_due_frame = Engine.get_frames_drawn() + COLLISION_DELAY_FRAMES
		return
	_collision_due_frame = -1
	if _rain_collision != null and is_inside_tree():
		# The last drops still fall after emitting stops; let them land first.
		var linger := maxf(_rain_emitter.lifetime, _snow_emitter.lifetime)
		get_tree().create_timer(linger).timeout.connect(_drop_rain_collision)


## Adds the collision heightfield once its frame is due (_sync_rain_collision). Called each
## frame while weather runs.
func _add_rain_collision_when_due() -> void:
	if _collision_due_frame < 0 or Engine.get_frames_drawn() < _collision_due_frame:
		return
	_collision_due_frame = -1
	if not is_falling() or _rain_collision != null:
		return
	_rain_collision = GPUParticlesCollisionHeightField3D.new()
	_rain_collision.name = "RainCollision"
	_rain_collision.top_level = true
	_rain_collision.size = Vector3(40, 20, 40)
	_rain_collision.follow_camera_enabled = false
	_rain_collision.update_mode = GPUParticlesCollisionHeightField3D.UPDATE_MODE_WHEN_MOVED
	_rain_collision.resolution = GPUParticlesCollisionHeightField3D.RESOLUTION_256
	_rain_collision.heightfield_mask = LevelEnvironmentManager.PROBE_CULL_MASK
	_collision_snapped = false
	_collision_dirty = false
	add_child(_rain_collision)


func _drop_rain_collision() -> void:
	if is_falling() or _rain_collision == null:
		return
	_rain_collision.queue_free()
	_rain_collision = null
	_collision_snapped = false
	_collision_dirty = false


## Marks the rain/snow collision heightfield stale so the next update triggers one re-capture
## (for example after a terrain sculpt, structure build, or building cutaway edit).
func mark_collision_dirty() -> void:
	_collision_dirty = true


## Subscribes to live terrain, structure and building geometry signals under `container`
## (`AuthoredTerrain.ground_edited`, `AuthoredStructures.built`,
## `BuildingManager.buildings_changed`, `BuildingManager.cutaway_floor_changed`), including nodes
## added dynamically later. Passing null unbinds the previous container cleanly.
func bind_map_container(container: Node) -> void:
	unbind_map_container()
	if container == null or not is_instance_valid(container):
		return
	_watched_map_container = container
	_watch_tree_node(container, 0)
	_bind_map_subtree(container)


## Disconnects every map-edit signal link held by this WeatherRenderer.
func unbind_map_container() -> void:
	for entry: Array in _map_signal_links:
		var node: Variant = entry[0]
		var sig: StringName = entry[1]
		var cb: Callable = entry[2]
		if is_instance_valid(node) and (node as Node).is_connected(sig, cb):
			(node as Node).disconnect(sig, cb)
	_map_signal_links.clear()
	_watched_map_container = null


func _resolve_map_container() -> Node:
	if _environment_manager != null and is_instance_valid(_environment_manager._game_map):
		var gm: Node = _environment_manager._game_map
		if "map_container" in gm and is_instance_valid(gm.map_container):
			return gm.map_container
	var parent := get_parent()
	if parent != null:
		return parent.get_node_or_null("MapContainer")
	return null


func _connect_tracked(node: Node, sig: StringName, cb: Callable) -> void:
	if not is_instance_valid(node) or not node.has_signal(sig) or node.is_connected(sig, cb):
		return
	node.connect(sig, cb)
	_map_signal_links.append([node, sig, cb])


func _watch_tree_node(node: Node, depth: int) -> void:
	# Watch container (depth 0) and immediate map roots (depth 1) so late-created
	# AuthoredStructures / BuildingManager children bind automatically.
	if depth > 1:
		return
	_connect_tracked(node, &"child_entered_tree", _on_map_child_entered.bind(depth + 1))
	_connect_tracked(node, &"child_exiting_tree", _on_map_child_exiting)


func _bind_map_subtree(node: Node, depth: int = 0) -> void:
	_bind_map_signals(node)
	for child: Node in node.get_children():
		_watch_tree_node(child, depth + 1)
		_bind_map_subtree(child, depth + 1)


func _bind_map_signals(node: Node) -> void:
	for sig: StringName in _MAP_EDIT_SIGNALS:
		if not node.has_signal(sig):
			continue
		var cb := (
			_on_map_geometry_edited
			if int(_MAP_EDIT_SIGNALS[sig]) == 0
			else _on_map_geometry_edited_arg
		)
		_connect_tracked(node, sig, cb)


func _on_map_child_entered(child: Node, depth: int) -> void:
	if not is_instance_valid(child):
		return
	_watch_tree_node(child, depth)
	_bind_map_subtree(child, depth)
	if _has_any_map_edit_signal(child):
		mark_collision_dirty()


func _on_map_child_exiting(child: Node) -> void:
	if not is_instance_valid(child):
		return
	_disconnect_subtree(child)
	if _has_any_map_edit_signal(child):
		mark_collision_dirty()


func _has_any_map_edit_signal(node: Node) -> bool:
	for sig: StringName in _MAP_EDIT_SIGNALS:
		if node.has_signal(sig):
			return true
	return false


func _disconnect_subtree(root: Node) -> void:
	var kept: Array = []
	for entry: Array in _map_signal_links:
		var node: Variant = entry[0]
		var sig: StringName = entry[1]
		var cb: Callable = entry[2]
		if not is_instance_valid(node):
			continue
		var n := node as Node
		if n == root or root.is_ancestor_of(n):
			if n.is_connected(sig, cb):
				n.disconnect(sig, cb)
		else:
			kept.append(entry)
	_map_signal_links = kept


func _on_map_geometry_edited() -> void:
	mark_collision_dirty()


func _on_map_geometry_edited_arg(_unused: Variant) -> void:
	mark_collision_dirty()


## The rain and snow collision heightfield while it exists (null with no rain or snow falling).
func rain_collision() -> GPUParticlesCollisionHeightField3D:
	return _rain_collision


func _create_emitters() -> void:
	_rain_emitter = _create_rain_emitter()
	add_child(_rain_emitter)

	_snow_emitter = _create_snow_emitter()
	add_child(_snow_emitter)

	_wind_emitter = _create_wind_emitter()
	add_child(_wind_emitter)


func _create_rain_emitter() -> GPUParticles3D:
	var emitter := GPUParticles3D.new()
	emitter.name = "RainEmitter"
	emitter.emitting = false
	emitter.amount = 1000
	emitter.lifetime = 1.2
	emitter.visibility_aabb = AABB(Vector3(-30, -15, -30), Vector3(60, 30, 60))

	var mat := ParticleProcessMaterial.new()
	mat.direction = Vector3(0, -1, 0)
	mat.spread = 3.0
	mat.initial_velocity_min = RAIN_VELOCITY_MIN
	mat.initial_velocity_max = RAIN_VELOCITY_MAX
	mat.gravity = Vector3(0, -9.8, 0)
	mat.damping_min = 0.0
	mat.damping_max = 0.0
	mat.scale_min = 0.5
	mat.scale_max = 1.0
	mat.color = Color(0.7, 0.75, 0.85, 0.5)
	# Align Y axis to velocity so rain streaks orient along fall direction
	mat.particle_flag_align_y = true

	mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	mat.emission_box_extents = Vector3(15, 0.5, 15)

	var alpha_curve := CurveTexture.new()
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.0))
	curve.add_point(Vector2(0.1, 0.8))
	curve.add_point(Vector2(0.8, 0.6))
	curve.add_point(Vector2(1.0, 0.0))
	alpha_curve.curve = curve
	mat.alpha_curve = alpha_curve

	# Hide particles on contact with map geometry
	mat.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT

	emitter.process_material = mat

	# Thin elongated quad — visible as a rain streak
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.02, 0.3, 0.02)
	var rain_mat := StandardMaterial3D.new()
	rain_mat.albedo_color = Color(0.7, 0.78, 0.9, 0.5)
	rain_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rain_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Note: billboard conflicts with particle_flag_align_y, so omitted
	mesh.material = rain_mat
	emitter.draw_pass_1 = mesh

	emitter.amount_ratio = 0.0
	return emitter


func _create_snow_emitter() -> GPUParticles3D:
	var emitter := GPUParticles3D.new()
	emitter.name = "SnowEmitter"
	emitter.emitting = false
	emitter.amount = 600
	emitter.lifetime = 4.0
	emitter.visibility_aabb = AABB(Vector3(-30, -15, -30), Vector3(60, 30, 60))

	var mat := ParticleProcessMaterial.new()
	mat.direction = Vector3(0, -1, 0)
	mat.spread = 15.0
	mat.initial_velocity_min = 1.0
	mat.initial_velocity_max = 2.0
	mat.gravity = Vector3(0, -WindParticles.SNOW_BASE_FALL, 0)
	mat.damping_min = 0.5
	mat.damping_max = 1.5
	mat.turbulence_enabled = true
	mat.turbulence_noise_strength = 1.0
	mat.turbulence_noise_speed_random = 0.3
	mat.turbulence_noise_scale = 4.0
	mat.scale_min = 0.03
	mat.scale_max = 0.07
	mat.color = Color(0.95, 0.95, 1.0, 0.7)

	mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	mat.emission_box_extents = Vector3(15, 0.5, 15)

	var alpha_curve := CurveTexture.new()
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.0))
	curve.add_point(Vector2(0.15, 0.7))
	curve.add_point(Vector2(0.7, 0.7))
	curve.add_point(Vector2(1.0, 0.0))
	alpha_curve.curve = curve
	mat.alpha_curve = alpha_curve

	# Hide particles on contact with map geometry
	mat.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT

	emitter.process_material = mat

	var mesh := SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	mesh.radial_segments = 4
	mesh.rings = 2
	var snow_mat := StandardMaterial3D.new()
	snow_mat.albedo_color = Color(0.95, 0.95, 1.0, 0.6)
	snow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	snow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh.material = snow_mat
	emitter.draw_pass_1 = mesh

	emitter.amount_ratio = 0.0
	return emitter


func _create_wind_emitter() -> GPUParticles3D:
	var emitter := GPUParticles3D.new()
	emitter.name = "WindEmitter"
	emitter.emitting = false
	emitter.amount = 200
	emitter.lifetime = 2.5
	emitter.visibility_aabb = AABB(Vector3(-30, -15, -30), Vector3(60, 30, 60))

	var mat := ParticleProcessMaterial.new()
	# Direction, speed and brightness follow the global wind (_write_wind); this is the default.
	mat.direction = WindPresets.default_direction()
	mat.spread = 15.0
	mat.initial_velocity_min = WindParticles.streak_speed(0.0) * 0.8
	mat.initial_velocity_max = WindParticles.streak_speed(0.0) * 1.2
	mat.gravity = Vector3(0, -0.3, 0)
	mat.damping_min = 0.0
	mat.damping_max = 0.5
	mat.scale_min = 0.3
	mat.scale_max = 0.8
	mat.color = Color(0.85, 0.85, 0.8, WIND_ALPHA)
	# Align Y axis to velocity so streaks elongate along travel direction
	mat.particle_flag_align_y = true

	mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	mat.emission_box_extents = Vector3(15, 3, 15)

	var alpha_curve := CurveTexture.new()
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.0))
	curve.add_point(Vector2(0.2, 0.5))
	curve.add_point(Vector2(0.7, 0.4))
	curve.add_point(Vector2(1.0, 0.0))
	alpha_curve.curve = curve
	mat.alpha_curve = alpha_curve

	emitter.process_material = mat

	# Elongated streak visible as a wind wisp
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.03, 0.5, 0.03)
	var wind_mat := StandardMaterial3D.new()
	wind_mat.albedo_color = Color(0.9, 0.9, 0.85, 0.35)
	wind_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	wind_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Note: billboard conflicts with particle_flag_align_y, so omitted
	mesh.material = wind_mat
	emitter.draw_pass_1 = mesh

	emitter.amount_ratio = 0.0
	return emitter


func _update_emitter_positions() -> void:
	# Orthographic: camera holder position is the view center on the ground plane. At the eye
	# (perspective) the weather surrounds the eye itself.
	var holder := _camera.get_parent() as Node3D
	if not holder:
		return
	var center: Vector3 = holder.global_position
	var at_eye := CameraRig.is_street_perspective(_camera)
	if at_eye:
		center = _camera.global_position
	var ground_y := _sample_ground_y(Vector2(center.x, center.z), center.y)
	var base_y := emitter_base_y(at_eye, center.y, ground_y)
	_view_center = Vector3(center.x, base_y, center.z)
	var rain_pos := Vector3(center.x, base_y + RAIN_EMIT_HEIGHT, center.z)
	var snow_pos := Vector3(center.x, base_y + SNOW_EMIT_HEIGHT, center.z)
	var wind_pos := Vector3(center.x, base_y + WIND_EMIT_HEIGHT, center.z)

	if _rain_emitter:
		_rain_emitter.global_position = rain_pos
	if _snow_emitter:
		_snow_emitter.global_position = snow_pos
	if _wind_emitter:
		_wind_emitter.global_position = wind_pos

	var viewport_size := Vector2i(WorldView.canvas_size(_camera.get_viewport()))
	var half_extent := emission_half_extent(at_eye, _camera.size, viewport_size)
	_last_half_extent = half_extent
	_update_emission_extents(_rain_emitter, Vector3(half_extent, 0.5, half_extent))
	_update_emission_extents(_snow_emitter, Vector3(half_extent, 0.5, half_extent))
	_update_emission_extents(_wind_emitter, Vector3(half_extent, 3.0, half_extent))

	# Grow (never shrink below) each emitter's visibility_aabb to cover the current
	# emission box, so particles aren't culled when zoomed out on a wide aspect ratio.
	_grow_visibility_aabb(_rain_emitter, half_extent)
	_grow_visibility_aabb(_snow_emitter, half_extent)
	_grow_visibility_aabb(_wind_emitter, half_extent)

	if _rain_collision:
		var collision_extent := collision_box_extent(half_extent)
		var col_height := clampf(
			(rain_pos.y - minf(base_y, 0.0)) * 2.0 + 4.0, COLLISION_HEIGHT_MIN, COLLISION_HEIGHT_MAX
		)
		var target_size := Vector3(collision_extent, col_height, collision_extent)
		var center_xz := Vector2(center.x, center.z)
		if should_resnap_collision(
			_collision_snapped,
			_collision_dirty,
			_collision_center,
			_collision_size,
			center_xz,
			base_y,
			target_size
		):
			var snapped_pos := snapped_collision_center(center_xz, base_y)
			var pos_changed := (
				not _collision_snapped
				or not _rain_collision.global_position.is_equal_approx(snapped_pos)
			)
			var size_changed := (
				not _collision_snapped or not _rain_collision.size.is_equal_approx(target_size)
			)
			if pos_changed:
				_rain_collision.global_position = snapped_pos
			if size_changed:
				_rain_collision.size = target_size
			if _collision_dirty and not pos_changed and not size_changed:
				var col_rid := _rain_collision.get_base()
				if col_rid.is_valid():
					RenderingServer.particles_collision_height_field_update(col_rid)
			_collision_center = snapped_pos
			_collision_size = target_size
			_collision_snapped = true
			_collision_dirty = false
			collision_snap_count += 1


## World position for the rain/snow collision heightfield snapped to a COLLISION_SNAP_STEP_M
## horizontal grid and anchored vertically at `base_y`. Pure.
static func snapped_collision_center(center_xz: Vector2, base_y: float) -> Vector3:
	return Vector3(
		snappedf(center_xz.x, COLLISION_SNAP_STEP_M),
		base_y,
		snappedf(center_xz.y, COLLISION_SNAP_STEP_M),
	)


## Target collision heightfield horizontal width (meters): pads the clamped emission box by
## COLLISION_SNAP_STEP_M on each side so falling particles stay covered across the entire snap
## window, capped at (MAX_HALF_EXTENT + COLLISION_SNAP_STEP_M) * 2.0 (114 m at RESOLUTION_256).
## Pure.
static func collision_box_extent(half_extent: float) -> float:
	return (minf(half_extent, MAX_HALF_EXTENT) + COLLISION_SNAP_STEP_M) * 2.0


## True when the quantized rain/snow collision heightfield must re-snap (first capture, dirty
## terrain/building edit, horizontal drift >= COLLISION_SNAP_STEP_M, vertical shift >=
## COLLISION_SNAP_Y_M, or box resize >= COLLISION_SIZE_STEP_M). Pure.
static func should_resnap_collision(
	is_snapped: bool,
	dirty: bool,
	last_center: Vector3,
	last_size: Vector3,
	target_xz: Vector2,
	target_y: float,
	target_size: Vector3
) -> bool:
	if not is_snapped or dirty:
		return true
	if (
		absf(target_xz.x - last_center.x) >= COLLISION_SNAP_STEP_M
		or absf(target_xz.y - last_center.z) >= COLLISION_SNAP_STEP_M
	):
		return true
	if absf(target_y - last_center.y) >= COLLISION_SNAP_Y_M:
		return true
	if (
		absf(target_size.x - last_size.x) >= COLLISION_SIZE_STEP_M
		or absf(target_size.y - last_size.y) >= COLLISION_SIZE_STEP_M
	):
		return true
	return false


func _sample_ground_y(at_xz: Vector2, fallback_y: float = 0.0) -> float:
	if _ground_height_fn.is_valid():
		return float(_ground_height_fn.call(at_xz))
	return fallback_y


## Base ground elevation (world Y) that rain, snow, and wind emitters anchor above: keeps emitters
## above sculpted hills and down into negative-Y valleys in tabletop views, and at or above eye
## height at street level. Pure.
static func emitter_base_y(at_eye: bool, center_y: float, ground_y: float) -> float:
	return maxf(center_y, ground_y) if at_eye else ground_y


## The half-width of the box the weather falls in, in meters. Orthographic/tabletop: the visible
## area of a camera of `ortho_size` over a `viewport_px` window, plus EMISSION_MARGIN, clamped to
## MAX_HALF_EXTENT so wide 200 m+ zooms stay dense. At the eye (`perspective`): EYE_HALF_EXTENT.
static func emission_half_extent(
	perspective: bool, ortho_size: float, viewport_px: Vector2i
) -> float:
	if perspective:
		return EYE_HALF_EXTENT
	var aspect := float(viewport_px.x) / maxf(float(viewport_px.y), 1.0)
	var half_h := ortho_size * 0.5
	var half_w := half_h * aspect
	return minf(maxf(half_w, half_h) * EMISSION_MARGIN, MAX_HALF_EXTENT)


## Grow (never shrink) an emitter's local-space visibility_aabb so its horizontal
## half-extent covers at least [param horizontal_half_extent]. Keeps culling from
## kicking in when the dynamic emission box (see _update_emitter_positions()) grows
## past the fixed AABB the emitter was created with, e.g. zoomed out on a wide aspect.
func _grow_visibility_aabb(emitter: GPUParticles3D, horizontal_half_extent: float) -> void:
	if not emitter:
		return
	var target_half := maxf(BASE_VISIBILITY_HALF_EXTENT, horizontal_half_extent)
	emitter.visibility_aabb = AABB(
		Vector3(-target_half, -BASE_VISIBILITY_HALF_HEIGHT, -target_half),
		Vector3(target_half * 2.0, BASE_VISIBILITY_HALF_HEIGHT * 2.0, target_half * 2.0)
	)


func _update_emission_extents(emitter: GPUParticles3D, extents: Vector3) -> void:
	if not emitter or not emitter.process_material:
		return
	var mat := emitter.process_material as ParticleProcessMaterial
	if mat:
		mat.emission_box_extents = extents


## Moves rain, snow and the wind streaks toward `overrides`' intensities (a missing key keeps
## its value). A "fog_intensity" key is ignored: the one fog is Sky's (see the class header).
func apply_weather(overrides: Dictionary) -> void:
	var rain := float(overrides.get("rain_intensity", _rain_intensity))
	var snow := float(overrides.get("snow_intensity", _snow_intensity))
	var wind := float(overrides.get("wind_intensity", _wind_intensity))

	_transition_emitter("rain", _rain_emitter, _rain_intensity, rain)
	_transition_emitter("snow", _snow_emitter, _snow_intensity, snow)
	# The streaks are a view of the global wind: the tile only says how many show (the amount
	# ratio); direction, speed and brightness come from Wind (see _write_wind).
	_transition_emitter(
		"wind",
		_wind_emitter,
		WindParticles.streak_ratio(_wind_intensity),
		WindParticles.streak_ratio(wind)
	)

	_rain_intensity = clampf(rain, 0.0, 1.0)
	_snow_intensity = clampf(snow, 0.0, 1.0)
	_wind_intensity = clampf(wind, 0.0, 1.0)
	if Wind != null and Wind.is_clock_pinned():
		snap_surface_response()
	else:
		_refresh_process_state()


## Immediately snaps `weather_surface` to target wetness/snow dust with zero lightning (used for
## pinned deterministic captures and tests).
func snap_surface_response() -> void:
	_surface_wetness = target_wetness(_rain_intensity)
	_surface_snow_dust = target_snow_dust(_snow_intensity)
	_lightning_active = false
	_lightning_flash = 0.0
	_publish_surface()
	_step_rain_ripples()


## Resets the global `weather_surface` uniform back to zero (map unload / test reset).
static func reset_surface_global() -> void:
	published_surface = Vector4.ZERO
	RenderingServer.global_shader_parameter_set(GLOBAL_WEATHER_SURFACE, Vector4.ZERO)


## Target rain wetness (0..1) for `rain_intensity` (0..1). Pure.
static func target_wetness(rain_intensity: float) -> float:
	return clampf(rain_intensity, 0.0, 1.0)


## Target dynamic snow dusting (0..1) for `snow_intensity` (0..1). Pure.
static func target_snow_dust(snow_intensity: float) -> float:
	return clampf(snow_intensity, 0.0, 1.0)


## True only when atmospheric storm lightning is allowed: heavy rain + high wind, with both
## Reduce Motion and capture clock pinning inactive. Pure.
static func lightning_allowed(
	rain_intensity: float, wind_intensity: float, reduced_motion: bool, clock_pinned: bool
) -> bool:
	return (
		not reduced_motion
		and not clock_pinned
		and rain_intensity >= LIGHTNING_MIN_RAIN
		and wind_intensity >= LIGHTNING_MIN_WIND
	)


## Soft atmospheric double-pulse sheet-lightning envelope (0..LIGHTNING_PEAK) over
## `elapsed_s in [0, LIGHTNING_DURATION_S]`: gentle silver-blue storm flash, never a harsh strobe.
## Pure.
static func lightning_envelope(elapsed_s: float) -> float:
	if elapsed_s < 0.0 or elapsed_s >= LIGHTNING_DURATION_S:
		return 0.0
	var u := elapsed_s / LIGHTNING_DURATION_S
	var pulse1 := sin(clampf(u / 0.35, 0.0, 1.0) * PI)
	var pulse2 := sin(clampf((u - 0.32) / 0.68, 0.0, 1.0) * PI) * 0.66
	return clampf(maxf(pulse1, pulse2) * LIGHTNING_PEAK, 0.0, LIGHTNING_PEAK)


## Clamped `weather_surface` shader uniform vector. Pure.
static func surface_vector(wetness: float, snow_dust: float, lightning_flash: float) -> Vector4:
	return Vector4(
		clampf(wetness, 0.0, 1.0),
		clampf(snow_dust, 0.0, 1.0),
		clampf(lightning_flash, 0.0, LIGHTNING_PEAK),
		0.0
	)


func _step_surface_response(delta: float) -> void:
	var dt := maxf(delta, 0.0)
	var want_wet := target_wetness(_rain_intensity)
	var wet_tau := WETNESS_RISE_S if want_wet >= _surface_wetness else WETNESS_DRY_S
	_surface_wetness = move_toward(_surface_wetness, want_wet, dt / maxf(wet_tau, 0.05))
	var want_snow := target_snow_dust(_snow_intensity)
	var snow_tau := SNOW_DUST_RISE_S if want_snow >= _surface_snow_dust else SNOW_DUST_MELT_S
	_surface_snow_dust = move_toward(_surface_snow_dust, want_snow, dt / maxf(snow_tau, 0.05))

	var pinned := Wind != null and Wind.is_clock_pinned()
	var reduced := UiMotion.reduced()
	if not lightning_allowed(_rain_intensity, _wind_intensity, reduced, pinned):
		_lightning_active = false
		_lightning_flash = 0.0
	else:
		if _lightning_active:
			_lightning_elapsed += dt
			_lightning_flash = lightning_envelope(_lightning_elapsed)
			if _lightning_elapsed >= LIGHTNING_DURATION_S:
				_lightning_active = false
				_lightning_flash = 0.0
				_lightning_cooldown = _next_lightning_interval()
		else:
			_lightning_flash = 0.0
			_lightning_cooldown -= dt
			if _lightning_cooldown <= 0.0:
				_lightning_active = true
				_lightning_elapsed = 0.0
				_lightning_flash = lightning_envelope(0.0)
	_publish_surface()


func _next_lightning_interval() -> float:
	_lightning_seed = (_lightning_seed * 1664525 + 1013904223) & 0x7FFFFFFF
	var u := float(_lightning_seed & 0xFFFF) / 65535.0
	return lerpf(LIGHTNING_INTERVAL_MIN_S, LIGHTNING_INTERVAL_MAX_S, u)


func _publish_surface() -> void:
	var next := surface_vector(_surface_wetness, _surface_snow_dust, _lightning_flash)
	if (next - published_surface).length_squared() <= 1e-6:
		return
	published_surface = next
	RenderingServer.global_shader_parameter_set(GLOBAL_WEATHER_SURFACE, next)


func _step_rain_ripples() -> void:
	if _rain_intensity < WaterRippleRegistry.RAIN_MIN_INTENSITY or UiMotion.reduced():
		WaterRippleRegistry.clear_rain_state()
		WaterRippleRegistry.flush_disturbances()
		return
	var clock_s := Wind.clock() if Wind != null else 0.0
	WaterRippleRegistry.set_rain_state(_rain_intensity, _view_center, _last_half_extent, clock_s)
	WaterRippleRegistry.flush_disturbances()


## Writes the (smoothed, motion-scaled) wind to the three process materials: rain leans and
## speeds up, snow drifts and swirls, the streaks point and speed along the wind. Only the
## materials change; nothing runs per particle.
func _write_wind(wind: Vector3, gustiness: float) -> void:
	wind_apply_count += 1
	_wind_applied = wind
	_gust_applied = gustiness
	var speed := wind.length()
	var rain := _material_of(_rain_emitter)
	if rain:
		rain.direction = WindParticles.rain_direction(wind)
		rain.gravity = WindParticles.rain_gravity(wind)
		var launch_scale := WindParticles.rain_speed_scale(wind)
		rain.initial_velocity_min = RAIN_VELOCITY_MIN * launch_scale
		rain.initial_velocity_max = RAIN_VELOCITY_MAX * launch_scale
	var snow := _material_of(_snow_emitter)
	if snow:
		snow.gravity = WindParticles.snow_gravity(wind)
		snow.turbulence_noise_strength = WindParticles.snow_turbulence(speed, gustiness)
		snow.turbulence_noise_speed = WindParticles.snow_swirl(wind)
	var streak := _material_of(_wind_emitter)
	if streak:
		streak.direction = WindParticles.horizontal_direction(wind)
		var streak_speed := WindParticles.streak_speed(speed)
		streak.initial_velocity_min = streak_speed * 0.8
		streak.initial_velocity_max = streak_speed * 1.2
		streak.color = Color(
			0.85, 0.85, 0.8, WIND_ALPHA * (0.7 + 0.6 * clampf(gustiness, 0.0, 1.0))
		)
		# Reduced motion (wind sample 0) hides the streaks; rain and snow keep falling.
		_wind_emitter.visible = speed > 1e-3


func _material_of(emitter: GPUParticles3D) -> ParticleProcessMaterial:
	if not emitter:
		return null
	return emitter.process_material as ParticleProcessMaterial


func _transition_emitter(
	emitter_name: String, emitter: GPUParticles3D, from: float, to: float
) -> void:
	if not emitter or is_equal_approx(from, to):
		return

	if from <= 0.0 and to > 0.0:
		emitter.amount_ratio = 0.0
		emitter.emitting = true
		_wind_primed = false  # sample the wind at once for the emitter that just switched on
		_refresh_process_state()

	var existing_tween: Tween = _emitter_tweens.get(emitter_name)
	if existing_tween and existing_tween.is_valid():
		existing_tween.kill()

	var tween := create_tween()
	tween.tween_property(emitter, "amount_ratio", to, TRANSITION_DURATION)
	tween.tween_callback(
		func() -> void:
			if to <= 0.0:
				emitter.emitting = false
				_refresh_process_state()
	)
	_emitter_tweens[emitter_name] = tween


func clear() -> void:
	mark_collision_dirty()
	_surface_wetness = 0.0
	_surface_snow_dust = 0.0
	_lightning_active = false
	_lightning_flash = 0.0
	apply_weather(
		{
			"rain_intensity": 0.0,
			"snow_intensity": 0.0,
			"wind_intensity": 0.0,
		}
	)
	WaterRippleRegistry.clear_rain_state()
	WaterRippleRegistry.flush_disturbances(true)
	reset_surface_global()
	_refresh_process_state()
