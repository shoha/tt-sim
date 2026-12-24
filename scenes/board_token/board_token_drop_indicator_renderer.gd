class_name DropIndicatorRenderer
extends Node3D

## Renders drop indicator visuals (dotted line + landing circle) during token dragging.
## This is a pure visual component - attach as child to a draggable object.
##
## RENDER ORDER NOTE:
## This uses OPAQUE rendering (TRANSPARENCY_DISABLED) intentionally. The lo-fi
## post-processing shader (lofi_canvas.gdshader) uses hint_screen_texture which
## only captures opaque objects. Transparent objects would render AFTER the screen
## texture is captured and thus wouldn't receive the lo-fi effect, making them
## visually inconsistent with the rest of the scene.
##
## Trade-off: We lose semi-transparency but gain visual cohesion with the scene.
## The bright emission color ensures visibility without needing alpha blending.

const DOT_LENGTH: float = 0.15
const DOT_GAP: float = 0.1
const LINE_THICKNESS: float = 0.03
const CIRCLE_RADIUS: float = 0.3  # Default/max circle radius
const MAX_CIRCLE_RADIUS: float = 0.4  # Cap to keep the indicator compact on large tokens
const CIRCLE_SEGMENTS: int = 32
const RAYCAST_LENGTH: float = 100.0
## Terrain and water surfaces, not other tokens: over a river the circle lies on the water
## where the player sees it, not on the bed under it.
const TERRAIN_COLLISION_LAYER: int = WaterSurface.WALKABLE_MASK

## Pulsing animation settings
const PULSE_SPEED: float = 3.0
const PULSE_AMOUNT: float = 0.15

## Skip the raycast + line rebuild when start_position has barely moved since
## the last update() call -- avoids rebuilding the ImmediateMesh every frame.
const REBUILD_EPSILON: float = 0.001

## Persistent altitude stem settings for flying / elevated tokens at rest.
const RESTING_ALTITUDE_MIN_M: float = 0.25
const RESTING_STEM_THICKNESS: float = 0.016
const RESTING_CIRCLE_SCALE: float = 0.65
const RESTING_STEM_COLOR := Color(0.94, 0.89, 0.76, 1.0)
const RESTING_STEM_EMISSION := Color(0.76, 0.68, 0.48, 1.0)
const RESTING_BADGE_OFFSET_X: float = 0.22

## The RigidBody3D to exclude from raycasts (the token being dragged)
var exclude_body: RigidBody3D

var _line_mesh_instance: MeshInstance3D
var _line_immediate_mesh: ImmediateMesh
var _circle_mesh_instance: MeshInstance3D
var _circle_immediate_mesh: ImmediateMesh
var _drag_line_material: StandardMaterial3D
var _drag_circle_material: StandardMaterial3D
var _resting_material: StandardMaterial3D = null
## Lazily created ONLY while the token rests above RESTING_ALTITUDE_MIN_M so grounded tokens add
## zero extra nodes (preserves perf_budget avatar_nodes / pack_nodes counters).
var _height_badge: Label3D = null
var _resting_showing: bool = false
var _resting_altitude_m: float = 0.0
var _resting_badge_text: String = ""

## Dynamic circle radius (set from token collision footprint)
var _circle_radius: float = CIRCLE_RADIUS

## Pulse animation time
var _pulse_time: float = 0.0

## Cached raycast inputs/outputs from the last rebuild, so update() can skip
## re-raycasting and redrawing the line when the token hasn't moved.
var _last_start: Vector3 = Vector3.INF
var _last_hit: Dictionary = {}

## Debug counter: how many times the dotted line has actually been rebuilt.
## Exists so tests can assert a rebuild was (or wasn't) skipped.
var _line_rebuilds: int = 0

## True between show_indicator() and hide_indicator(). The circle mesh instance
## itself is only shown once _pose_circle() has actually posed it for a hit, so a
## fresh drag never flashes the circle at the origin or at a stale prior pose.
var _showing: bool = false


func _ready() -> void:
	_create_meshes()
	hide_indicator()


func _create_meshes() -> void:
	_drag_line_material = _create_indicator_material()
	_drag_circle_material = _drag_line_material.duplicate()

	# Line mesh: rebuilt in world space whenever the drag start or raycast hit moves.
	# top_level = true so its transform is independent of the token and geometry can
	# be built directly in world space (no to_local conversions).
	_line_immediate_mesh = ImmediateMesh.new()
	_line_mesh_instance = MeshInstance3D.new()
	_line_mesh_instance.mesh = _line_immediate_mesh
	_line_mesh_instance.material_override = _drag_line_material
	_line_mesh_instance.top_level = true
	add_child(_line_mesh_instance)

	# Circle mesh: built once below as a unit-radius fan at the origin facing +Y,
	# then simply posed (transform + scale) every frame instead of being rebuilt.
	_circle_immediate_mesh = ImmediateMesh.new()
	_circle_mesh_instance = MeshInstance3D.new()
	_circle_mesh_instance.mesh = _circle_immediate_mesh
	_circle_mesh_instance.material_override = _drag_circle_material
	_circle_mesh_instance.top_level = true
	add_child(_circle_mesh_instance)
	_build_circle_mesh()


func _create_indicator_material() -> StandardMaterial3D:
	var material = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Use opaque rendering so indicators are captured by post-process effects
	# Cyan/blue with emission for a softer, more polished look
	material.albedo_color = Color(0.2, 0.7, 1.0, 1.0)
	material.emission_enabled = true
	material.emission = Color(0.1, 0.5, 1.0, 1.0)
	material.emission_energy_multiplier = 1.5
	material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	return material


## Set the circle radius based on the token's collision footprint.
## Call this when creating the indicator so it matches the token's size.
func set_token_footprint(collision_shape: CollisionShape3D) -> void:
	if collision_shape and collision_shape.shape:
		var aabb = collision_shape.shape.get_debug_mesh().get_aabb()
		# Use a fraction of the footprint so the indicator stays compact,
		# just large enough to communicate placement position
		_circle_radius = clampf(max(aabb.size.x, aabb.size.z) * 0.25, 0.2, MAX_CIRCLE_RADIUS)


func show_indicator() -> void:
	_resting_showing = false
	_resting_altitude_m = 0.0
	_resting_badge_text = ""
	if _height_badge != null and is_instance_valid(_height_badge):
		_height_badge.hide()
	_pulse_time = 0.0
	_showing = true
	_last_start = Vector3.INF
	_last_hit = {}
	_clear_line_mesh()
	_line_mesh_instance.material_override = _drag_line_material
	_circle_mesh_instance.material_override = _drag_circle_material
	_line_mesh_instance.show()
	_circle_mesh_instance.hide()
	# The circle is intentionally left hidden here -- it has no valid pose yet, and
	# showing it now would flash it at the origin (first drag) or at whatever pose
	# a previous drag last left it at. _pose_circle() shows it once update() has
	# actually posed it against a real hit.


func hide_indicator() -> void:
	_clear_line_mesh()
	# Force a fresh raycast + line rebuild on the next drag rather than trusting
	# stale cached values from whatever the previous drag last saw.
	_last_start = Vector3.INF
	_last_hit = {}
	_showing = false
	_resting_showing = false
	_resting_altitude_m = 0.0
	_resting_badge_text = ""
	if _height_badge != null and is_instance_valid(_height_badge):
		_height_badge.hide()
	_line_mesh_instance.hide()
	_circle_mesh_instance.hide()


## Formats an elevated token's altitude badge string (e.g. "+10 ft", "+3 m"). Pure.
static func format_altitude_badge(
	altitude_m: float,
	grid_cell_size: float = LevelData.DEFAULT_GRID_CELL_SIZE,
	display_unit_per_cell: float = LevelData.DEFAULT_DISPLAY_UNIT_PER_CELL,
	unit_label: String = LevelData.DEFAULT_DISPLAY_UNIT
) -> String:
	return (
		"+"
		+ ScaleUtils.format_distance(
			maxf(altitude_m, 0.0), grid_cell_size, display_unit_per_cell, unit_label
		)
	)


## Updates the persistent resting altitude stem + height badge for flying/elevated tokens at rest.
## Draws a slim parchment-gold vertical stem, calm ground anchor disc, and lazily-created billboard
## Label3D when `start_position` sits at least RESTING_ALTITUDE_MIN_M above walkable terrain.
## Returns the measured altitude in meters (0.0 when grounded, hidden, or dragging).
func update_resting_elevation(
	start_position: Vector3,
	grid_cell_size: float = LevelData.DEFAULT_GRID_CELL_SIZE,
	display_unit_per_cell: float = LevelData.DEFAULT_DISPLAY_UNIT_PER_CELL,
	unit_label: String = LevelData.DEFAULT_DISPLAY_UNIT,
	visible_to_viewer: bool = true
) -> float:
	if _showing:
		return 0.0
	if not visible_to_viewer or not is_inside_tree() or not is_instance_valid(_line_mesh_instance):
		clear_resting_elevation()
		return 0.0
	var hit := _raycast_down(start_position)
	if hit.is_empty():
		clear_resting_elevation()
		return 0.0
	var ground_pos: Vector3 = hit.position
	var altitude := start_position.y - ground_pos.y
	if altitude < RESTING_ALTITUDE_MIN_M:
		clear_resting_elevation()
		return 0.0

	var mat := _get_resting_material()
	_line_mesh_instance.material_override = mat
	_circle_mesh_instance.material_override = mat
	_clear_line_mesh()
	_draw_resting_stem(start_position, ground_pos)
	_line_mesh_instance.show()

	_resting_showing = true
	_resting_altitude_m = altitude
	_resting_badge_text = format_altitude_badge(
		altitude, grid_cell_size, display_unit_per_cell, unit_label
	)
	_pose_circle(ground_pos, hit.normal, _circle_radius * RESTING_CIRCLE_SCALE)
	_circle_mesh_instance.show()

	var badge := _ensure_height_badge()
	badge.text = _resting_badge_text
	badge.global_position = (
		ground_pos.lerp(start_position, 0.5) + Vector3(RESTING_BADGE_OFFSET_X, 0.0, 0.0)
	)
	badge.show()
	return altitude


## Hides the persistent resting altitude stem and height badge (leaving active drags untouched).
func clear_resting_elevation() -> void:
	_resting_showing = false
	_resting_altitude_m = 0.0
	_resting_badge_text = ""
	if _height_badge != null and is_instance_valid(_height_badge):
		_height_badge.hide()
	if not _showing and is_instance_valid(_line_mesh_instance):
		_clear_line_mesh()
		_line_mesh_instance.hide()
		_circle_mesh_instance.hide()


## True while the persistent resting altitude stem is visible for a flying/elevated token.
func is_resting_stem_visible() -> bool:
	return _resting_showing


## Measured resting altitude in meters above terrain (0.0 while grounded or hidden).
func resting_altitude_m() -> float:
	return _resting_altitude_m


## Formatted altitude badge text (e.g. "+10 ft"), or "" while grounded or hidden.
func resting_badge_text() -> String:
	return _resting_badge_text


func _get_resting_material() -> StandardMaterial3D:
	if _resting_material == null:
		_resting_material = StandardMaterial3D.new()
		_resting_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_resting_material.albedo_color = RESTING_STEM_COLOR
		_resting_material.emission_enabled = true
		_resting_material.emission = RESTING_STEM_EMISSION
		_resting_material.emission_energy_multiplier = 0.85
		_resting_material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	return _resting_material


func _ensure_height_badge() -> Label3D:
	if _height_badge == null or not is_instance_valid(_height_badge):
		_height_badge = Label3D.new()
		_height_badge.name = "AltitudeBadge"
		_height_badge.top_level = true
		_height_badge.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_height_badge.no_depth_test = false
		_height_badge.pixel_size = 0.0045
		_height_badge.font_size = 34
		_height_badge.outline_size = 10
		_height_badge.modulate = Color(0.98, 0.95, 0.86, 1.0)
		_height_badge.outline_modulate = Color(0.11, 0.09, 0.14, 0.95)
		_height_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		add_child(_height_badge)
	return _height_badge


func _draw_resting_stem(from: Vector3, to: Vector3) -> void:
	var direction := (to - from).normalized()
	if from.distance_to(to) < 0.01:
		return
	var perp1 := direction.cross(Vector3.UP).normalized()
	if perp1.length_squared() < 0.001:
		perp1 = direction.cross(Vector3.RIGHT).normalized()
	var perp2 := direction.cross(perp1).normalized()
	var half_t := RESTING_STEM_THICKNESS * 0.5
	_line_immediate_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_segment_face(from, to, perp1 * half_t, perp2 * half_t)
	_add_segment_face(from, to, perp2 * half_t, -perp1 * half_t)
	_add_segment_face(from, to, -perp1 * half_t, -perp2 * half_t)
	_add_segment_face(from, to, -perp2 * half_t, perp1 * half_t)
	_line_immediate_mesh.surface_end()


func _clear_line_mesh() -> void:
	if _line_immediate_mesh:
		_line_immediate_mesh.clear_surfaces()


## Updates the drop indicator based on the token's current position
## start_position: The bottom center of the token in global space
func update(start_position: Vector3) -> void:
	if not is_instance_valid(_line_mesh_instance):
		return

	# Advance pulse animation
	_pulse_time += get_process_delta_time()

	if start_position.distance_squared_to(_last_start) > REBUILD_EPSILON * REBUILD_EPSILON:
		_last_start = start_position
		_last_hit = _raycast_down(start_position)
		_rebuild_line(start_position)

	if _last_hit.is_empty():
		# No terrain under the drag -- match the old per-frame-rebuild behavior of
		# not drawing a circle for a frame with no hit, instead of leaving it frozen
		# at its last pose.
		_circle_mesh_instance.hide()
		return

	# Apply pulsing to the landing circle radius
	var pulse_scale: float = 1.0 + sin(_pulse_time * PULSE_SPEED) * PULSE_AMOUNT
	_pose_circle(_last_hit.position, _last_hit.normal, _circle_radius * pulse_scale)


## Clears and redraws the dotted line for the current _last_start/_last_hit.
## Kept apart from update() so the raycast-skip branch above stays simple.
func _rebuild_line(start_position: Vector3) -> void:
	_clear_line_mesh()
	if not _last_hit.is_empty():
		_draw_dotted_line(start_position, _last_hit.position)
	_line_rebuilds += 1


func _raycast_down(from: Vector3) -> Dictionary:
	var space_state = get_world_3d().direct_space_state
	var query = PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * RAYCAST_LENGTH)
	query.collision_mask = TERRAIN_COLLISION_LAYER  # Only hit terrain, not other tokens
	if exclude_body:
		query.exclude = [exclude_body.get_rid()]
	return space_state.intersect_ray(query)


func _draw_dotted_line(from: Vector3, to: Vector3) -> void:
	var direction = (to - from).normalized()
	var total_distance = from.distance_to(to)

	if total_distance < 0.01:
		return

	# Create perpendicular vectors for line thickness
	var perp1 = direction.cross(Vector3.UP).normalized()
	if perp1.length_squared() < 0.001:
		perp1 = direction.cross(Vector3.RIGHT).normalized()
	var perp2 = direction.cross(perp1).normalized()

	_line_immediate_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)

	var current_distance = 0.0
	while current_distance < total_distance:
		var dash_end_distance = min(current_distance + DOT_LENGTH, total_distance)
		var dash_start = from + direction * current_distance
		var dash_end = from + direction * dash_end_distance

		_draw_thick_segment(dash_start, dash_end, perp1, perp2)
		current_distance += DOT_LENGTH + DOT_GAP

	_line_immediate_mesh.surface_end()


## top_level means the mesh instance's local space IS world space, so vertices
## are built directly in world space with no to_local conversion.
func _draw_thick_segment(start: Vector3, end: Vector3, perp1: Vector3, perp2: Vector3) -> void:
	var half_thickness: float = LINE_THICKNESS * 0.5

	var offset1: Vector3 = perp1 * half_thickness
	var offset2: Vector3 = perp2 * half_thickness
	var offset3: Vector3 = -offset1
	var offset4: Vector3 = -offset2

	# Draw 4 rectangular faces around the line
	_add_segment_face(start, end, offset1, offset2)
	_add_segment_face(start, end, offset2, offset3)
	_add_segment_face(start, end, offset3, offset4)
	_add_segment_face(start, end, offset4, offset1)


func _add_segment_face(start: Vector3, end: Vector3, offset_a: Vector3, offset_b: Vector3) -> void:
	var p1: Vector3 = start + offset_a
	var p2: Vector3 = start + offset_b
	var p3: Vector3 = end + offset_b
	var p4: Vector3 = end + offset_a

	# First triangle
	_line_immediate_mesh.surface_add_vertex(p1)
	_line_immediate_mesh.surface_add_vertex(p2)
	_line_immediate_mesh.surface_add_vertex(p3)

	# Second triangle
	_line_immediate_mesh.surface_add_vertex(p1)
	_line_immediate_mesh.surface_add_vertex(p3)
	_line_immediate_mesh.surface_add_vertex(p4)


## Builds the landing circle once as a unit-radius fan at the origin facing +Y.
## Posing it per frame (see _pose_circle) reorients/rescales this same prebuilt
## geometry instead of rebuilding the mesh every frame.
func _build_circle_mesh() -> void:
	_circle_immediate_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)

	var angle_step: float = TAU / CIRCLE_SEGMENTS
	var center: Vector3 = Vector3.ZERO

	for i in range(CIRCLE_SEGMENTS):
		var angle1: float = i * angle_step
		var angle2: float = (i + 1) * angle_step

		var p1: Vector3 = Vector3(cos(angle1), 0.0, sin(angle1))
		var p2: Vector3 = Vector3(cos(angle2), 0.0, sin(angle2))

		_circle_immediate_mesh.surface_add_vertex(center)
		_circle_immediate_mesh.surface_add_vertex(p1)
		_circle_immediate_mesh.surface_add_vertex(p2)

	_circle_immediate_mesh.surface_end()


## Poses the prebuilt unit circle to land on the hit point, oriented to the
## surface normal and scaled to the (pulsing) radius.
func _pose_circle(hit_position: Vector3, normal: Vector3, radius: float) -> void:
	# Create a basis oriented to the surface
	var up: Vector3 = normal
	var right: Vector3 = up.cross(Vector3.FORWARD)
	if right.length_squared() < 0.001:
		right = up.cross(Vector3.RIGHT)
	right = right.normalized()
	var forward: Vector3 = right.cross(up).normalized()

	# Offset slightly above the surface to prevent z-fighting
	var origin: Vector3 = hit_position + normal * 0.01

	_circle_mesh_instance.global_transform = Transform3D(Basis(right, up, forward), origin)
	_circle_mesh_instance.scale = Vector3.ONE * radius
	if _showing:
		_circle_mesh_instance.show()
