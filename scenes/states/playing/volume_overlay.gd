class_name VolumeOverlay
extends Node

## Renders a 3D AoE spell volume indicator (Sphere, Cylinder, Cone, Cube/Box, or
## width-carrying Line/Ray) for MeasureTool, Pinned Spell Zones, and Remote Live Previews.
## Adds MeshInstance3D geometry directly to the SubViewport for world-space rendering,
## and a 2D dimension/zone label in a CanvasLayer above the lo-fi shader.
##
## NOTE: Both the wireframe and fill use TRANSPARENCY_ALPHA. Godot's lo-fi post-process
## (lofi_canvas.gdshader) only captures opaque geometry, so both meshes render after the
## lo-fi pass and appear crisp over world geometry.

enum Shape { SPHERE = 0, CYLINDER = 1, CONE = 2, CUBE = 3, RAY = 4 }

const CYLINDER_HEIGHT: float = AoeTemplate.DEFAULT_CYLINDER_HEIGHT_M
const RING_SEGMENTS: int = 32
const CONE_SEGMENTS: int = 24
const VERTICAL_LINES: int = 8
const FLOOR_LIFT_M: float = 0.04

const WIRE_ALPHA_LOCKED: float = 0.96
const WIRE_ALPHA_PREVIEW: float = 0.55
const FILL_ALPHA_LOCKED: float = 0.14
const FILL_ALPHA_PREVIEW: float = 0.07

## References — set once via setup()
var _camera: Camera3D
var _world_viewport: SubViewport
var _overlay_parent: Node

## 3D geometry nodes — added as children of _world_viewport
var _fill_instance: MeshInstance3D
var _wire_instance: MeshInstance3D
var _wire_mesh: ImmediateMesh

## Reusable fill meshes — properties updated in place each show()
var _sphere_mesh: SphereMesh
var _cylinder_mesh: CylinderMesh
var _box_mesh: BoxMesh
var _cone_mesh: ArrayMesh

## Materials — created once in setup(), colors updated in show()
var _wire_material: StandardMaterial3D
var _fill_material: StandardMaterial3D

## 2D label — CanvasLayer + PanelContainer added to overlay_parent
var _canvas_layer: CanvasLayer
var _label_panel: PanelContainer
var _label: Label

## State
var _center: Vector3 = Vector3.ZERO
var _radius: float = 0.0
var _spec: Dictionary = {}
var _label_anchor: Vector3 = Vector3.ZERO
var _is_showing: bool = false


## Build vertex pairs for a horizontal ring at center + (0, y_offset, 0).
## Returns PackedVector3Array with 2*segments vertices (pairs for PRIMITIVE_LINES).
static func build_horizontal_ring(
	center: Vector3, radius: float, y_offset: float, segments: int
) -> PackedVector3Array:
	var verts := PackedVector3Array()
	for i in range(segments):
		var a := TAU * i / segments
		var b := TAU * (i + 1) / segments
		verts.append(center + Vector3(cos(a) * radius, y_offset, sin(a) * radius))
		verts.append(center + Vector3(cos(b) * radius, y_offset, sin(b) * radius))
	return verts


func _ready() -> void:
	set_process(false)


## One-time initialization. Called by MeasureTool.
func setup(cam: Camera3D, viewport: SubViewport, overlay_parent: Node) -> void:
	_camera = cam
	_world_viewport = viewport
	_overlay_parent = overlay_parent
	_create_materials()
	_create_mesh_instances()
	_create_label(overlay_parent)


func _exit_tree() -> void:
	for node: Node in [_wire_instance, _fill_instance, _canvas_layer]:
		if node != null and is_instance_valid(node):
			if node.get_parent() == null:
				node.free()
			else:
				node.queue_free()


func clear() -> void:
	_is_showing = false
	set_process(false)
	if _fill_instance:
		_fill_instance.visible = false
	if _wire_instance:
		_wire_instance.visible = false
		_wire_mesh.clear_surfaces()
	if _label_panel:
		_label_panel.visible = false


func _create_materials() -> void:
	_wire_material = StandardMaterial3D.new()
	_wire_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_wire_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_wire_material.albedo_color = AoeTemplate.with_alpha(ThemeColors.SUNFLOWER, WIRE_ALPHA_LOCKED)

	_fill_material = StandardMaterial3D.new()
	_fill_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_fill_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_fill_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_fill_material.albedo_color = AoeTemplate.with_alpha(ThemeColors.SUNFLOWER, FILL_ALPHA_LOCKED)


func _create_mesh_instances() -> void:
	_wire_mesh = ImmediateMesh.new()
	_wire_instance = MeshInstance3D.new()
	_wire_instance.mesh = _wire_mesh
	_wire_instance.material_override = _wire_material
	_wire_instance.visible = false

	_sphere_mesh = SphereMesh.new()
	_cylinder_mesh = CylinderMesh.new()
	_cylinder_mesh.height = CYLINDER_HEIGHT
	_box_mesh = BoxMesh.new()
	_cone_mesh = ArrayMesh.new()

	_fill_instance = MeshInstance3D.new()
	_fill_instance.material_override = _fill_material
	_fill_instance.visible = false

	if _world_viewport != null:
		_world_viewport.add_child(_wire_instance)
		_world_viewport.add_child(_fill_instance)


func _create_label(overlay_parent: Node) -> void:
	if overlay_parent == null:
		return
	_canvas_layer = CanvasLayer.new()
	_canvas_layer.layer = Constants.LAYER_MEASURE_OVERLAY
	overlay_parent.add_child(_canvas_layer)

	var result := MapOverlayUtils.create_label_panel(16)
	_label_panel = result.panel
	_label = result.label
	_canvas_layer.add_child(_label_panel)


## Legacy helper for sphere/cylinder callers. Delegates to show_spec().
func show(
	shape: Shape,
	center: Vector3,
	radius: float,
	label_text: String,
	is_preview: bool,
) -> void:
	var spec := AoeTemplate.make_spec(shape, center, radius)
	show_spec(spec, label_text, is_preview, ThemeColors.SUNFLOWER)


## Renders any AoE template spec (`AoeTemplate.make_spec`) with optional tint color.
func show_spec(
	spec: Dictionary, label_text: String, is_preview: bool, tint: Color = ThemeColors.SUNFLOWER
) -> void:
	var shape := int(spec.get("shape", Shape.SPHERE)) as Shape
	_spec = spec.duplicate()
	_center = spec.get("origin", Vector3.ZERO)
	_radius = maxf(float(spec.get("radius", 0.0)), AoeTemplate.MIN_RADIUS_M)
	_label_anchor = AoeTemplate.label_anchor(_spec)
	_is_showing = true
	set_process(true)

	var base_color := tint if tint.a > 0.0 else ThemeColors.SUNFLOWER
	if _wire_material != null:
		_wire_material.albedo_color = AoeTemplate.with_alpha(
			base_color, WIRE_ALPHA_PREVIEW if is_preview else WIRE_ALPHA_LOCKED
		)
	if _fill_material != null:
		_fill_material.albedo_color = AoeTemplate.with_alpha(
			base_color, FILL_ALPHA_PREVIEW if is_preview else FILL_ALPHA_LOCKED
		)

	if _wire_mesh != null:
		_update_wire_mesh(shape)
	if _fill_instance != null:
		_update_fill_mesh(shape)
		_fill_instance.visible = true
	if _wire_instance != null:
		_wire_instance.visible = true
	if _label != null and _label_panel != null:
		_label.text = label_text
		_label_panel.visible = label_text != ""


func _update_wire_mesh(shape: Shape) -> void:
	_wire_mesh.clear_surfaces()
	_wire_mesh.surface_begin(Mesh.PRIMITIVE_LINES)

	match shape:
		Shape.SPHERE:
			_add_sphere_rings()
		Shape.CYLINDER:
			_add_cylinder_geometry()
		Shape.CONE:
			_add_cone_geometry()
		Shape.CUBE:
			_add_cube_geometry()
		Shape.RAY:
			_add_ray_geometry()

	_wire_mesh.surface_end()


func _update_fill_mesh(shape: Shape) -> void:
	match shape:
		Shape.SPHERE:
			_sphere_mesh.radius = _radius
			_sphere_mesh.height = _radius * 2.0
			_fill_instance.mesh = _sphere_mesh
			_fill_instance.basis = Basis.IDENTITY
			_fill_instance.position = _center
		Shape.CYLINDER:
			var cyl_h := float(_spec.get("height", CYLINDER_HEIGHT))
			_cylinder_mesh.height = cyl_h
			_cylinder_mesh.top_radius = _radius
			_cylinder_mesh.bottom_radius = _radius
			_fill_instance.mesh = _cylinder_mesh
			_fill_instance.basis = Basis.IDENTITY
			_fill_instance.position = _center + Vector3.UP * cyl_h * 0.5
		Shape.CONE:
			_rebuild_cone_fill_mesh()
			_fill_instance.mesh = _cone_mesh
			_fill_instance.basis = Basis.IDENTITY
			_fill_instance.position = Vector3.ZERO
		Shape.CUBE:
			if _box_mesh == null:
				_box_mesh = BoxMesh.new()
			var yaw := float(_spec.get("yaw", 0.0))
			var anchored_edge := bool(_spec.get("anchored_edge", true))
			var fwd := AoeTemplate.forward_xz(yaw)
			var rgt := AoeTemplate.right_xz(yaw)
			_box_mesh.size = Vector3(_radius, _radius, _radius)
			_fill_instance.mesh = _box_mesh
			_fill_instance.basis = Basis(rgt, Vector3.UP, fwd)
			var offset := fwd * (_radius * 0.5) if anchored_edge else Vector3.ZERO
			_fill_instance.position = _center + offset + Vector3.UP * (_radius * 0.5)
		Shape.RAY:
			if _box_mesh == null:
				_box_mesh = BoxMesh.new()
			var yaw := float(_spec.get("yaw", 0.0))
			var width := float(_spec.get("width", AoeTemplate.DEFAULT_RAY_WIDTH_M))
			var height := float(_spec.get("height", AoeTemplate.DEFAULT_RAY_HEIGHT_M))
			var fwd := AoeTemplate.forward_xz(yaw)
			var rgt := AoeTemplate.right_xz(yaw)
			_box_mesh.size = Vector3(width, height, _radius)
			_fill_instance.mesh = _box_mesh
			_fill_instance.basis = Basis(rgt, Vector3.UP, fwd)
			_fill_instance.position = _center + fwd * (_radius * 0.5) + Vector3.UP * (height * 0.5)


func _add_sphere_rings() -> void:
	for i in range(RING_SEGMENTS):
		var a := TAU * i / RING_SEGMENTS
		var b := TAU * (i + 1) / RING_SEGMENTS
		_wire_mesh.surface_add_vertex(_center + Vector3(cos(a), 0.0, sin(a)) * _radius)
		_wire_mesh.surface_add_vertex(_center + Vector3(cos(b), 0.0, sin(b)) * _radius)

	for i in range(RING_SEGMENTS):
		var a := TAU * i / RING_SEGMENTS
		var b := TAU * (i + 1) / RING_SEGMENTS
		_wire_mesh.surface_add_vertex(_center + Vector3(cos(a), sin(a), 0.0) * _radius)
		_wire_mesh.surface_add_vertex(_center + Vector3(cos(b), sin(b), 0.0) * _radius)

	for i in range(RING_SEGMENTS):
		var a := TAU * i / RING_SEGMENTS
		var b := TAU * (i + 1) / RING_SEGMENTS
		_wire_mesh.surface_add_vertex(_center + Vector3(0.0, cos(a), sin(a)) * _radius)
		_wire_mesh.surface_add_vertex(_center + Vector3(0.0, cos(b), sin(b)) * _radius)


func _add_cylinder_geometry() -> void:
	var cyl_h := float(_spec.get("height", CYLINDER_HEIGHT))
	var top_y := _center.y + cyl_h

	var bottom_verts := build_horizontal_ring(_center, _radius, 0.0, RING_SEGMENTS)
	for v in bottom_verts:
		_wire_mesh.surface_add_vertex(v)

	var top_verts := build_horizontal_ring(_center, _radius, cyl_h, RING_SEGMENTS)
	for v in top_verts:
		_wire_mesh.surface_add_vertex(v)

	for i in range(VERTICAL_LINES):
		var angle := TAU * i / VERTICAL_LINES
		var x := _center.x + cos(angle) * _radius
		var z := _center.z + sin(angle) * _radius
		_wire_mesh.surface_add_vertex(Vector3(x, _center.y, z))
		_wire_mesh.surface_add_vertex(Vector3(x, top_y, z))


func _add_cone_geometry() -> void:
	var yaw := float(_spec.get("yaw", 0.0))
	var angle_deg := clampf(
		float(_spec.get("angle_deg", AoeTemplate.DEFAULT_CONE_ANGLE_DEG)),
		AoeTemplate.MIN_CONE_ANGLE_DEG,
		AoeTemplate.MAX_CONE_ANGLE_DEG
	)
	var half_rad := deg_to_rad(angle_deg) * 0.5
	var fwd := AoeTemplate.forward_xz(yaw)
	var rgt := AoeTemplate.right_xz(yaw)
	var end_radius := _radius * tan(half_rad)
	var apex := _center + Vector3.UP * FLOOR_LIFT_M
	var end_center := apex + fwd * _radius

	# Painted floor fan boundary lines + flat end edge on the ground plane
	var left_floor := end_center - rgt * end_radius
	var right_floor := end_center + rgt * end_radius
	_wire_mesh.surface_add_vertex(apex)
	_wire_mesh.surface_add_vertex(left_floor)
	_wire_mesh.surface_add_vertex(apex)
	_wire_mesh.surface_add_vertex(right_floor)
	_wire_mesh.surface_add_vertex(left_floor)
	_wire_mesh.surface_add_vertex(right_floor)

	# Mid-range reference tick on floor (half length)
	var mid_center := apex + fwd * (_radius * 0.5)
	var mid_r := end_radius * 0.5
	_wire_mesh.surface_add_vertex(mid_center - rgt * mid_r)
	_wire_mesh.surface_add_vertex(mid_center + rgt * mid_r)

	# Upper 3D semicircular dome rim + ribs so perspective/eye views read the 3D cone volume
	for i in range(CONE_SEGMENTS):
		var a := PI * float(i) / float(CONE_SEGMENTS)
		var b := PI * float(i + 1) / float(CONE_SEGMENTS)
		var pa := end_center + (rgt * cos(a) + Vector3.UP * sin(a)) * end_radius
		var pb := end_center + (rgt * cos(b) + Vector3.UP * sin(b)) * end_radius
		_wire_mesh.surface_add_vertex(pa)
		_wire_mesh.surface_add_vertex(pb)
		if i % 6 == 0:
			_wire_mesh.surface_add_vertex(apex)
			_wire_mesh.surface_add_vertex(pa)


func _rebuild_cone_fill_mesh() -> void:
	if _cone_mesh == null:
		_cone_mesh = ArrayMesh.new()
	_cone_mesh.clear_surfaces()
	var yaw := float(_spec.get("yaw", 0.0))
	var angle_deg := clampf(
		float(_spec.get("angle_deg", AoeTemplate.DEFAULT_CONE_ANGLE_DEG)),
		AoeTemplate.MIN_CONE_ANGLE_DEG,
		AoeTemplate.MAX_CONE_ANGLE_DEG
	)
	var half_rad := deg_to_rad(angle_deg) * 0.5
	var fwd := AoeTemplate.forward_xz(yaw)
	var rgt := AoeTemplate.right_xz(yaw)
	var end_radius := _radius * tan(half_rad)
	var apex := _center + Vector3.UP * FLOOR_LIFT_M
	var end_center := apex + fwd * _radius

	var verts := PackedVector3Array()
	# Floor triangle fan (crisp painted ground footprint)
	var left_floor := end_center - rgt * end_radius
	var right_floor := end_center + rgt * end_radius
	verts.append(apex)
	verts.append(left_floor)
	verts.append(right_floor)

	# Upper 3D conical shell + end semicircle cap
	for i in range(CONE_SEGMENTS):
		var a := PI * float(i) / float(CONE_SEGMENTS)
		var b := PI * float(i + 1) / float(CONE_SEGMENTS)
		var pa := end_center + (rgt * cos(a) + Vector3.UP * sin(a)) * end_radius
		var pb := end_center + (rgt * cos(b) + Vector3.UP * sin(b)) * end_radius
		verts.append(apex)
		verts.append(pa)
		verts.append(pb)
		verts.append(end_center)
		verts.append(pa)
		verts.append(pb)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	_cone_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)


func _add_cube_geometry() -> void:
	var yaw := float(_spec.get("yaw", 0.0))
	var anchored_edge := bool(_spec.get("anchored_edge", true))
	var fwd := AoeTemplate.forward_xz(yaw)
	var rgt := AoeTemplate.right_xz(yaw)
	var half := _radius * 0.5
	var near_d := 0.0 if anchored_edge else -half
	var far_d := _radius if anchored_edge else half
	_add_oriented_box_edges(_center, fwd, rgt, near_d, far_d, half, _radius)


func _add_ray_geometry() -> void:
	var yaw := float(_spec.get("yaw", 0.0))
	var width := float(_spec.get("width", AoeTemplate.DEFAULT_RAY_WIDTH_M))
	var height := float(_spec.get("height", AoeTemplate.DEFAULT_RAY_HEIGHT_M))
	var fwd := AoeTemplate.forward_xz(yaw)
	var rgt := AoeTemplate.right_xz(yaw)
	var half_w := width * 0.5
	_add_oriented_box_edges(_center, fwd, rgt, 0.0, _radius, half_w, height)
	# Centerline aim guide on floor
	var start_pt := _center + Vector3.UP * FLOOR_LIFT_M
	var end_pt := start_pt + fwd * _radius
	_wire_mesh.surface_add_vertex(start_pt)
	_wire_mesh.surface_add_vertex(end_pt)


func _add_oriented_box_edges(
	origin: Vector3,
	fwd: Vector3,
	rgt: Vector3,
	near_d: float,
	far_d: float,
	half_w: float,
	height: float
) -> void:
	var b0 := origin + fwd * near_d - rgt * half_w + Vector3.UP * FLOOR_LIFT_M
	var b1 := origin + fwd * near_d + rgt * half_w + Vector3.UP * FLOOR_LIFT_M
	var b2 := origin + fwd * far_d + rgt * half_w + Vector3.UP * FLOOR_LIFT_M
	var b3 := origin + fwd * far_d - rgt * half_w + Vector3.UP * FLOOR_LIFT_M
	var up := Vector3.UP * height
	var t0 := b0 + up
	var t1 := b1 + up
	var t2 := b2 + up
	var t3 := b3 + up

	for pair: Array in [
		[b0, b1],
		[b1, b2],
		[b2, b3],
		[b3, b0],
		[t0, t1],
		[t1, t2],
		[t2, t3],
		[t3, t0],
		[b0, t0],
		[b1, t1],
		[b2, t2],
		[b3, t3],
	]:
		_wire_mesh.surface_add_vertex(pair[0] as Vector3)
		_wire_mesh.surface_add_vertex(pair[1] as Vector3)


func _process(_delta: float) -> void:
	if not _is_showing or not _camera or not _label_panel or not _label_panel.visible:
		return
	_update_label_position()


func _update_label_position() -> void:
	var seen: Variant = CameraRig.screen_of(_camera, _label_anchor)
	if seen == null:
		_label_panel.position = Vector2(-10000.0, -10000.0)
		return
	var screen_pos: Vector2 = seen
	screen_pos.y -= 24.0
	_label_panel.position = screen_pos - _label_panel.size * 0.5
