class_name WaterLayer
extends Node3D

## Detached elevated water reach / basin above Layer 0 WaterField.
##
## Carries its own reach-local `(s, t)` flow coordinates and reach-local `shore_sdf` in vertex
## streams (`CUSTOM0`, `CUSTOM1`), rendered with `depth_draw_never` and ascending `render_priority`
## (`layer_index >= 1`, strictly above Layer 0 `WaterField` at 0 and below `GridOverlay` at 10).
## Never shares a planar shoreline/flow texture with Layer 0, so an aqueduct crossing directly over
## a Layer 0 river produces zero depth-clipping and zero ghost foam.

const SHADER_PATH := "res://painter/shaders/painter_water_layer.gdshader"
const _PAINTER_SHEET_PATH := "res://painter/sheet.gd"
const _PAINTER_WATER_PATH := "res://painter/painter_water.gd"
const FORMAT := (
	(Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
)

var layer_index: int = 1
var level_y: float = 4.2
var depth_m: float = 0.55
var half_width_m: float = 1.25
var flow_speed: float = 1.2
var energy: float = 0.35
var centerline: PackedVector2Array = PackedVector2Array()
var is_basin: bool = false
var basin_center: Vector2 = Vector2.ZERO
var basin_radius_x: float = 0.0
var basin_radius_z: float = 0.0
var basin_outflow_dir: Vector2 = Vector2(0.0, 1.0)
var mesh_node: MeshInstance3D = null
var material: ShaderMaterial = null
var _disturbances: Array[Vector4] = [Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]


## Builds an elevated WaterLayer spline ribbon along `pts` (map-frame XZ, upstream -> downstream).
static func create_ribbon(
	pts: PackedVector2Array,
	p_level_y: float,
	p_half_width: float,
	p_depth: float = 0.55,
	p_speed: float = 1.2,
	p_energy: float = 0.35,
	p_layer_index: int = 1
) -> WaterLayer:
	var node := WaterLayer.new()
	node.name = "WaterLayer_%d" % p_layer_index
	node.layer_index = maxi(p_layer_index, 1)
	node.level_y = p_level_y
	node.half_width_m = maxf(p_half_width, 0.2)
	node.depth_m = maxf(p_depth, 0.05)
	node.flow_speed = p_speed
	node.energy = p_energy
	node.centerline = pts
	node._build_ribbon()
	return node


## Builds an elevated circular/oval spring basin centered at `center_xz` with outflow toward `dir`.
static func create_basin(
	center_xz: Vector2,
	radius_x: float,
	radius_z: float,
	outflow_dir: Vector2,
	p_level_y: float,
	p_depth: float = 0.5,
	p_layer_index: int = 1,
	p_speed: float = 0.45,
	p_energy: float = 0.25
) -> WaterLayer:
	var rx := maxf(radius_x, 0.05)
	var rz := maxf(radius_z, 0.05)
	var node := WaterLayer.new()
	node.name = "WaterLayerBasin_%d" % p_layer_index
	node.layer_index = maxi(p_layer_index, 1)
	node.level_y = p_level_y
	node.half_width_m = maxf(rx, rz)
	node.depth_m = maxf(p_depth, 0.05)
	node.flow_speed = p_speed
	node.energy = p_energy
	node.is_basin = true
	node.basin_center = center_xz
	node.basin_radius_x = rx
	node.basin_radius_z = rz
	node.basin_outflow_dir = (
		outflow_dir.normalized() if outflow_dir.length_squared() > 1e-8 else Vector2(0.0, 1.0)
	)
	node._build_basin(center_xz, rx, rz, node.basin_outflow_dir)
	return node


## Reconstructs a WaterLayer (ribbon or basin, plus optional masonry) from a MapWaterIO record.
static func from_record(record: Dictionary) -> WaterLayer:
	var kind := String(record.get("kind", "basin"))
	var layer_idx := maxi(int(record.get("layer_index", 1)), 1)
	var level := float(record.get("level_y", 2.0))
	var depth := float(record.get("depth_m", 0.5))
	var spd := float(record.get("flow_speed", 1.0))
	var en := float(record.get("energy", 0.35))
	var node: WaterLayer = null
	if kind == "ribbon":
		var pts := PackedVector2Array()
		for pt: Variant in record.get("points", []):
			if pt is Array and (pt as Array).size() == 2:
				pts.append(Vector2(float(pt[0]), float(pt[1])))
		var hw := float(record.get("half_width_m", 1.25))
		node = create_ribbon(pts, level, hw, depth, spd, en, layer_idx)
		if record.get("with_masonry", false) == true and pts.size() >= 2:
			node.add_child(build_aqueduct_masonry(pts, level, hw, depth))
	else:
		var c_arr: Array = record.get("center", [0.0, 0.0])
		var center := (
			Vector2(float(c_arr[0]), float(c_arr[1])) if c_arr.size() == 2 else Vector2.ZERO
		)
		var rx := float(record.get("radius_x", 2.0))
		var rz := float(record.get("radius_z", 2.0))
		var d_arr: Array = record.get("outflow_dir", [0.0, 1.0])
		var dir := (
			Vector2(float(d_arr[0]), float(d_arr[1])) if d_arr.size() == 2 else Vector2(0.0, 1.0)
		)
		node = create_basin(center, rx, rz, dir, level, depth, layer_idx, spd, en)
	var rid := int(record.get("id", 0))
	if rid > 0:
		node.name = "WaterLayer_%d" % rid
		node.set_meta(&"water_layer_record_id", rid)
	return node


## Applies linear water tone uniforms (`p_shallow`, `p_mid`, `p_deep`, `p_foam`, etc.).
func apply_tones(tones: Dictionary) -> void:
	if material == null:
		return
	for uniform_name: Variant in tones:
		material.set_shader_parameter(StringName(uniform_name), tones[uniform_name])


## Applies PainterSheet linear tones matching PainterWater (loads painter/ by path so utils/ keeps
## zero static edges into painter/ for test_boot_graph).
func apply_sheet_tones(sheet_path: String, mood: String, elevation: float) -> void:
	if material == null:
		return
	var sheet_script: Variant = load(_PAINTER_SHEET_PATH)
	var water_script: Variant = load(_PAINTER_WATER_PATH)
	if sheet_script == null or water_script == null:
		return
	var sheet: Dictionary = sheet_script.call("load_sheet", sheet_path)
	if not sheet.has(mood):
		return
	var tones: Dictionary = water_script.call("tones", sheet, mood, elevation)
	apply_tones(tones)


## Sets the pinned/live water clock on this layer's material.
func set_clock(t: float) -> void:
	if material != null:
		material.set_shader_parameter(&"p_clock", t)


## Sets up to 4 analytical wading-token disturbance points `(wx, wz, radius, 1.0)` in this layer's
## elevation band (never leaks into Layer 0 below).
func set_disturbances(points: Array[Vector4]) -> void:
	for i in 4:
		_disturbances[i] = points[i] if i < points.size() else Vector4.ZERO
	if material != null:
		material.set_shader_parameter(&"layer_disturbance_points", _disturbances)


## Returns true when world XZ point `xz` falls inside this ribbon or basin's horizontal footprint
## (optionally expanded by `margin` meters for grazing tokens near channel walls).
func contains_xz(xz: Vector2, margin: float = 0.0) -> bool:
	var pad := maxf(margin, 0.0)
	if is_basin:
		var rx := maxf(basin_radius_x + pad, 0.05)
		var rz := maxf(basin_radius_z + pad, 0.05)
		var d := xz - basin_center
		return (d.x * d.x) / (rx * rx) + (d.y * d.y) / (rz * rz) <= 1.0
	if centerline.size() < 2:
		return false
	var reach := half_width_m + pad
	for k in centerline.size() - 1:
		var a := centerline[k]
		var b := centerline[k + 1]
		var ab := b - a
		var len2 := ab.length_squared()
		if len2 < 1e-6:
			continue
		var t := clampf((xz - a).dot(ab) / len2, 0.0, 1.0)
		if xz.distance_to(a + ab * t) <= reach:
			return true
	return false


## Attaches an elevation-scoped WaterZone covering this elevated layer's footprint (depth-bounded
## so an elevated aqueduct never triggers submersion on tokens walking underneath at Layer 0).
func attach_water_zone() -> WaterZone:
	var existing := get_node_or_null(^"ElevatedWaterZone") as WaterZone
	if existing != null:
		return existing
	var footprint := Rect2()
	if is_basin:
		footprint = Rect2(
			basin_center - Vector2(basin_radius_x, basin_radius_z),
			Vector2(basin_radius_x * 2.0, basin_radius_z * 2.0)
		)
	elif centerline.size() >= 2:
		var lo := centerline[0]
		var hi := centerline[0]
		for p in centerline:
			lo = lo.min(p)
			hi = hi.max(p)
		footprint = Rect2(lo, hi - lo).grow(half_width_m)
	else:
		return null
	var zone := WaterZone.new()
	zone.name = "ElevatedWaterZone"
	zone.collision_layer = 0
	zone.collision_mask = WaterZone.TOKEN_COLLISION_LAYER_MASK
	zone.monitoring = true
	zone.monitorable = false
	zone.position = Vector3(0.0, level_y, 0.0)
	var slab_depth := clampf(depth_m + 0.35, 0.6, 1.15)
	var slab_h := slab_depth + WaterZone.SURFACE_MARGIN
	var shape := BoxShape3D.new()
	shape.size = Vector3(footprint.size.x, slab_h, footprint.size.y)
	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	col.shape = shape
	var c := footprint.get_center()
	col.position = Vector3(c.x, WaterZone.SURFACE_MARGIN - slab_h * 0.5, c.y)
	zone.add_child(col)
	add_child(zone)
	return zone


## Builds an opaque stone aqueduct trough with an open central arch over a lower river.
static func build_aqueduct_masonry(
	pts: PackedVector2Array,
	water_y: float,
	inner_hw: float,
	bed_depth: float,
	wall_thick: float = 0.45,
	wall_top_above_water: float = 0.35,
	floor_y: float = -0.9,
	arch_span_m: float = 7.5
) -> Node3D:
	var root := Node3D.new()
	root.name = "StoneAqueduct"
	if pts.size() < 2 or pts[0].distance_squared_to(pts[pts.size() - 1]) < 1e-6:
		return root
	var mat := ShaderMaterial.new()
	mat.shader = load(CaveOverhangCollar.SHADER_PATH) as Shader
	mat.set_shader_parameter(&"rock_lit", Vector3(0.55, 0.50, 0.44))
	mat.set_shader_parameter(&"rock_shd", Vector3(0.22, 0.21, 0.27))
	mat.set_shader_parameter(&"floor_lit", Vector3(0.36, 0.34, 0.31))
	mat.set_shader_parameter(&"floor_shd", Vector3(0.14, 0.14, 0.19))

	var bed_y := water_y - bed_depth
	var top_y := water_y + wall_top_above_water
	var outer_hw := inner_hw + wall_thick
	var soffit_y := bed_y - 0.42

	var a := pts[0]
	var b := pts[pts.size() - 1]
	var dir := (b - a).normalized()
	var total_len := a.distance_to(b)
	var right := Vector2(-dir.y, dir.x)
	var mid := (a + b) * 0.5

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Helper to add an oriented box in aqueduct-local frame (u along dir, v along right, y vertical).
	var add_box := func(
		u0: float, u1: float, v0: float, v1: float, y0: float, y1: float, is_bed: bool
	) -> void:
		var col := Color(0.0, 1.0 if is_bed else 0.0, 0.0, 1.0)
		var p := func(u: float, v: float, y: float) -> Vector3:
			var xz := mid + dir * u + right * v
			return Vector3(xz.x, y, xz.y)
		var p000: Vector3 = p.call(u0, v0, y0)
		var p100: Vector3 = p.call(u1, v0, y0)
		var p110: Vector3 = p.call(u1, v1, y0)
		var p010: Vector3 = p.call(u0, v1, y0)
		var p001: Vector3 = p.call(u0, v0, y1)
		var p101: Vector3 = p.call(u1, v0, y1)
		var p111: Vector3 = p.call(u1, v1, y1)
		var p011: Vector3 = p.call(u0, v1, y1)
		var quad := func(q0: Vector3, q1: Vector3, q2: Vector3, q3: Vector3, nrm: Vector3) -> void:
			# Godot front faces are CW viewed from outside -> (q1 - q0).cross(q2 - q0) points INWARD
			# (opposite `nrm`). Flip automatically if needed so every face is guaranteed outward.
			var va := q0
			var vb := q1
			var vc := q2
			var vd := q3
			if (vb - va).cross(vc - va).dot(nrm) > 0.0:
				vb = q3
				vd = q1
			st.set_color(col)
			st.set_normal(nrm)
			st.add_vertex(va)
			st.set_normal(nrm)
			st.add_vertex(vb)
			st.set_normal(nrm)
			st.add_vertex(vc)
			st.set_normal(nrm)
			st.add_vertex(va)
			st.set_normal(nrm)
			st.add_vertex(vc)
			st.set_normal(nrm)
			st.add_vertex(vd)
		var n_u := Vector3(dir.x, 0.0, dir.y)
		var n_v := Vector3(right.x, 0.0, right.y)
		# Top (+Y) & Bottom (-Y)
		quad.call(p001, p011, p111, p101, Vector3.UP)
		quad.call(p000, p100, p110, p010, Vector3.DOWN)
		# Sides (+/-V)
		quad.call(p010, p110, p111, p011, n_v)
		quad.call(p100, p000, p001, p101, -n_v)
		# Ends (+/-U)
		quad.call(p100, p101, p111, p110, n_u)
		quad.call(p010, p011, p001, p000, -n_u)

	var half_l := total_len * 0.5
	# Stone channel bed slab (opaque, sits under the depth_draw_never water ribbon).
	add_box.call(-half_l, half_l, -outer_hw, outer_hw, soffit_y, bed_y, true)
	# Left & right stone parapets (with walkable top ledges).
	add_box.call(-half_l, half_l, -outer_hw, -inner_hw, bed_y, top_y, false)
	add_box.call(-half_l, half_l, inner_hw, outer_hw, bed_y, top_y, false)

	# Supporting stone piers straddling the Layer 0 river (leaving open central arch_span_m).
	var pier_half_span := arch_span_m * 0.5
	var pier_thick := 1.4
	for sign_u: float in [-1.0, 1.0]:
		var pu0 := sign_u * pier_half_span
		var pu1 := sign_u * (pier_half_span + pier_thick)
		add_box.call(minf(pu0, pu1), maxf(pu0, pu1), -outer_hw, outer_hw, floor_y, soffit_y, false)
		# End abutment pier
		var au0 := sign_u * (half_l - 1.5)
		var au1 := sign_u * half_l
		add_box.call(minf(au0, au1), maxf(au0, au1), -outer_hw, outer_hw, floor_y, soffit_y, false)

	var mesh := st.commit()
	mesh.surface_set_material(0, mat)

	var mi := MeshInstance3D.new()
	mi.name = "AqueductMesh"
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	root.add_child(mi)

	var body := StaticBody3D.new()
	body.name = "AqueductCollision"
	body.collision_layer = 1
	body.collision_mask = 1
	var col := CollisionShape3D.new()
	col.shape = mesh.create_trimesh_shape()
	body.add_child(col)
	root.add_child(body)
	return root


func _init_material() -> void:
	material = ShaderMaterial.new()
	material.shader = load(SHADER_PATH) as Shader
	material.render_priority = layer_index
	material.set_shader_parameter(&"layer_disturbance_points", _disturbances)
	mesh_node = MeshInstance3D.new()
	mesh_node.name = "WaterLayerMesh"
	mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh_node)


func _build_ribbon() -> void:
	_init_material()
	if centerline.size() < 2:
		return
	# Resample centerline every 0.4 m for smooth curves and exact reach-local arc length s.
	var samples: Array[Vector2] = []
	var arcs: PackedFloat32Array = PackedFloat32Array()
	var total_s := 0.0
	samples.append(centerline[0])
	arcs.append(0.0)
	for k in centerline.size() - 1:
		var a := centerline[k]
		var b := centerline[k + 1]
		var seg_len := a.distance_to(b)
		var steps := maxi(1, ceili(seg_len / 0.4))
		for i in range(1, steps + 1):
			var p := a.lerp(b, float(i) / float(steps))
			total_s += samples[samples.size() - 1].distance_to(p)
			samples.append(p)
			arcs.append(total_s)

	var cross_segs := 8
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var c0 := PackedFloat32Array()
	var c1 := PackedFloat32Array()
	var indices := PackedInt32Array()

	for i in samples.size():
		var prev := samples[maxi(i - 1, 0)]
		var next := samples[mini(i + 1, samples.size() - 1)]
		var tangent := (next - prev).normalized()
		var right := Vector2(-tangent.y, tangent.x)
		var s_m := arcs[i]
		for j in cross_segs + 1:
			var t_norm := lerpf(-1.0, 1.0, float(j) / float(cross_segs))
			var t_m := t_norm * half_width_m
			var xz := samples[i] + right * t_m
			var shore_sdf := half_width_m - absf(t_m)
			verts.append(Vector3(xz.x, level_y, xz.y))
			norms.append(Vector3.UP)
			uvs.append(Vector2(s_m, t_norm))
			c0.append_array([depth_m, energy, shore_sdf, float(layer_index)])
			c1.append_array([tangent.x, tangent.y, flow_speed, level_y - depth_m])

	var stride := cross_segs + 1
	for i in samples.size() - 1:
		for j in cross_segs:
			var v0 := i * stride + j
			var v1 := v0 + 1
			var v2 := v0 + stride
			var v3 := v2 + 1
			# Upward-facing winding (+Y normal in Godot CW-from-above).
			indices.append_array([v0, v2, v1, v1, v2, v3])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_CUSTOM0] = c0
	arrays[Mesh.ARRAY_CUSTOM1] = c1
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, FORMAT)
	mesh.surface_set_material(0, material)
	mesh_node.mesh = mesh


func _build_basin(center_xz: Vector2, rx: float, rz: float, flow_dir: Vector2) -> void:
	_init_material()
	var rings := 8
	var segs := 28
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var c0 := PackedFloat32Array()
	var c1 := PackedFloat32Array()
	var indices := PackedInt32Array()

	var min_r := minf(rx, rz)
	# Center vertex
	verts.append(Vector3(center_xz.x, level_y, center_xz.y))
	norms.append(Vector3.UP)
	uvs.append(Vector2(0.0, 0.0))
	c0.append_array([depth_m, energy, min_r, float(layer_index)])
	c1.append_array([flow_dir.x, flow_dir.y, flow_speed, level_y - depth_m])

	for ir in range(1, rings + 1):
		var frac := float(ir) / float(rings)
		for iseg in segs:
			var a := TAU * float(iseg) / float(segs)
			var local := Vector2(cos(a) * rx * frac, sin(a) * rz * frac)
			var xz := center_xz + local
			var sdf := (1.0 - frac) * min_r
			var d_here := depth_m * (0.25 + 0.75 * (1.0 - frac * frac))
			verts.append(Vector3(xz.x, level_y, xz.y))
			norms.append(Vector3.UP)
			uvs.append(Vector2(local.dot(flow_dir), local.length() / maxf(min_r, 0.1)))
			c0.append_array([d_here, energy, sdf, float(layer_index)])
			c1.append_array([flow_dir.x, flow_dir.y, flow_speed, level_y - d_here])

	# Inner ring fan (CW from +Y -> normal +Y).
	for iseg in segs:
		var next := (iseg + 1) % segs
		indices.append_array([0, 1 + iseg, 1 + next])
	# Outer rings.
	for ir in range(1, rings):
		var r0 := 1 + (ir - 1) * segs
		var r1 := 1 + ir * segs
		for iseg in segs:
			var next := (iseg + 1) % segs
			indices.append_array([r0 + iseg, r1 + iseg, r0 + next, r0 + next, r1 + iseg, r1 + next])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_CUSTOM0] = c0
	arrays[Mesh.ARRAY_CUSTOM1] = c1
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, FORMAT)
	mesh.surface_set_material(0, material)
	mesh_node.mesh = mesh
