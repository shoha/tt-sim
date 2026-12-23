class_name BallisticWaterfall
extends Node3D

## Detached parabolic overhang waterfall curtain + plunge foam veil + soft mist puffs.
##
## Launches from an overhanging cliff brink `(x0, y0, z0)` with horizontal velocity `v0` along
## `dir_xz` under gravity `g = 9.81 m/s^2` into a receiving Layer 0 pond at `plunge_y`:
##   p(u) = p0 + dir_xz * (v0 * u) + (0, -0.5 * g * u^2, 0)
##
## Draw-order contract (zero depth-clipping, zero self-overlap, zero MSAA 4x depth-edge halos):
##   - Curtain (outer + inner `cull_back` shells offset 0.08 m): `depth_draw_never`, priority 2
##   - Plunge impact foam veil over receiving pond: `depth_draw_never`, priority 3
##   - Painterly mist puffs: `depth_draw_never`, priority 4

const CURTAIN_SHADER := "res://painter/shaders/painter_ballistic_waterfall.gdshader"
const MIST_SHADER := "res://painter/shaders/painter_waterfall_mist.gdshader"
const _PAINTER_SHEET_PATH := "res://painter/sheet.gd"
const _PAINTER_WATER_PATH := "res://painter/painter_water.gd"
const GRAVITY := 9.81
const CURTAIN_PRIORITY := 2
const PLUNGE_PRIORITY := 3
const MIST_PRIORITY := 4
const FORMAT := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT

var brink_pos: Vector3 = Vector3.ZERO
var launch_dir: Vector2 = Vector2(0.0, 1.0)
var launch_speed: float = 2.2
var brink_width: float = 2.4
var plunge_y: float = -0.35
var impact_pos: Vector3 = Vector3.ZERO
var flight_time: float = 0.0

var curtain_node: MeshInstance3D = null
var plunge_node: MeshInstance3D = null
var mist_node: MeshInstance3D = null
var curtain_material: ShaderMaterial = null
var plunge_material: ShaderMaterial = null
var mist_material: ShaderMaterial = null


static func create(
	p_brink: Vector3,
	p_dir_xz: Vector2,
	p_speed: float,
	p_width: float,
	p_plunge_y: float,
	p_energy: float = 0.85
) -> BallisticWaterfall:
	var node := BallisticWaterfall.new()
	node.name = "BallisticWaterfall"
	node.brink_pos = p_brink
	node.launch_dir = (
		p_dir_xz.normalized() if p_dir_xz.length_squared() > 1e-6 else Vector2(0.0, 1.0)
	)
	node.launch_speed = maxf(p_speed, 0.35)
	node.brink_width = maxf(p_width, 0.4)
	node.plunge_y = p_plunge_y
	var drop := maxf(p_brink.y - p_plunge_y, 0.25)
	node.flight_time = sqrt(2.0 * drop / GRAVITY)
	node.impact_pos = node.sample_parabola(1.0)
	node._build_all(p_energy)
	return node


## Reconstructs a BallisticWaterfall from a validated MapWaterIO record.
static func from_record(record: Dictionary) -> BallisticWaterfall:
	var b_arr: Array = record.get("brink", [0.0, 2.0, 0.0])
	var brink := (
		Vector3(float(b_arr[0]), float(b_arr[1]), float(b_arr[2]))
		if b_arr.size() == 3
		else Vector3(0.0, 2.0, 0.0)
	)
	var d_arr: Array = record.get("launch_dir", [0.0, 1.0])
	var dir := Vector2(float(d_arr[0]), float(d_arr[1])) if d_arr.size() == 2 else Vector2(0.0, 1.0)
	var node := create(
		brink,
		dir,
		float(record.get("launch_speed", 2.2)),
		float(record.get("brink_width", 2.4)),
		float(record.get("plunge_y", 0.0)),
		float(record.get("energy", 0.85))
	)
	var rid := int(record.get("id", 0))
	if rid > 0:
		node.name = "BallisticWaterfall_%d" % rid
		node.set_meta(&"ballistic_waterfall_record_id", rid)
	return node


## Evaluates the ballistic centerline at normalized fall progress `u_norm` in [0, 1].
func sample_parabola(u_norm: float) -> Vector3:
	var u := clampf(u_norm, 0.0, 1.05) * flight_time
	return Vector3(
		brink_pos.x + launch_dir.x * launch_speed * u,
		brink_pos.y - 0.5 * GRAVITY * u * u,
		brink_pos.z + launch_dir.y * launch_speed * u
	)


## Applies linear water tone uniforms across curtain, plunge veil, and mist materials.
func apply_tones(tones: Dictionary) -> void:
	for mat: ShaderMaterial in [curtain_material, plunge_material]:
		if mat == null:
			continue
		for u: Variant in tones:
			mat.set_shader_parameter(StringName(u), tones[u])
	if mist_material != null:
		mist_material.set_shader_parameter(
			&"p_foam", tones.get(&"p_foam", Vector3(0.95, 0.98, 0.98))
		)
		mist_material.set_shader_parameter(&"p_sky", tones.get(&"p_sky", Vector3(0.7, 0.85, 0.95)))


## Applies PainterSheet linear tones across curtain, plunge veil, and mist (loads painter/ by path
## so utils/ keeps zero static edges into painter/ for test_boot_graph).
func apply_sheet_tones(sheet_path: String, mood: String, elevation: float) -> void:
	var sheet_script: Variant = load(_PAINTER_SHEET_PATH)
	var water_script: Variant = load(_PAINTER_WATER_PATH)
	if sheet_script == null or water_script == null:
		return
	var sheet: Dictionary = sheet_script.call("load_sheet", sheet_path)
	if not sheet.has(mood):
		return
	var tones: Dictionary = water_script.call("tones", sheet, mood, elevation)
	apply_tones(tones)


## Pins or updates the shared water clock on curtain, plunge veil, and mist.
func set_clock(t: float) -> void:
	for mat: ShaderMaterial in [curtain_material, plunge_material, mist_material]:
		if mat != null:
			mat.set_shader_parameter(&"p_clock", t)


func _build_all(energy: float) -> void:
	var curtain_shader := load(CURTAIN_SHADER) as Shader
	curtain_material = ShaderMaterial.new()
	curtain_material.shader = curtain_shader
	curtain_material.render_priority = CURTAIN_PRIORITY

	plunge_material = ShaderMaterial.new()
	plunge_material.shader = curtain_shader
	plunge_material.render_priority = PLUNGE_PRIORITY

	mist_material = ShaderMaterial.new()
	mist_material.shader = load(MIST_SHADER) as Shader
	mist_material.render_priority = MIST_PRIORITY

	_build_curtain(energy)
	_build_plunge_veil(energy)
	_build_mist()


func _build_curtain(energy: float) -> void:
	var steps_u := 24
	var steps_v := 12
	var right_xz := Vector2(-launch_dir.y, launch_dir.x)
	var right := Vector3(right_xz.x, 0.0, right_xz.y)

	# Precompute centerline arc lengths along the parabola.
	var centers: Array[Vector3] = []
	var arcs: PackedFloat32Array = PackedFloat32Array()
	var tangents: Array[Vector3] = []
	var arc := 0.0
	for iu in steps_u + 1:
		var u_norm := float(iu) / float(steps_u)
		var p := sample_parabola(u_norm)
		if iu > 0:
			arc += centers[iu - 1].distance_to(p)
		centers.append(p)
		arcs.append(arc)
		var u := u_norm * flight_time
		var tan_v := (
			Vector3(launch_dir.x * launch_speed, -GRAVITY * u, launch_dir.y * launch_speed)
			. normalized()
		)
		tangents.append(tan_v)

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var c0 := PackedFloat32Array()
	var indices := PackedInt32Array()

	# Two complementary `cull_back` shells (outer faces outward, inner offset 0.08 m faces inward)
	# so 360-deg orbit sees a clean single sheet from both front and behind the overhang with zero
	# self-sorting overlap.
	for shell in 2:
		var base := verts.size()
		var outward := 1.0 if shell == 0 else -1.0
		var thickness_off := 0.0 if shell == 0 else -0.08
		for iu in steps_u + 1:
			var u_norm := float(iu) / float(steps_u)
			var w := brink_width * (1.0 + 0.16 * u_norm * u_norm)
			var out_nrm := right.cross(tangents[iu]).normalized()
			if out_nrm.dot(Vector3(launch_dir.x, 0.2, launch_dir.y)) < 0.0:
				out_nrm = -out_nrm
			for iv in steps_v + 1:
				var t_norm := lerpf(-1.0, 1.0, float(iv) / float(steps_v))
				var lat_m := t_norm * w * 0.5
				var arch_bulge := 0.10 * (1.0 - t_norm * t_norm)
				var pos := centers[iu] + right * lat_m + out_nrm * (arch_bulge + thickness_off)
				var nrm := (out_nrm + right * (t_norm * 0.25)).normalized() * outward
				var edge_mask := clampf(1.0 - absf(t_norm), 0.0, 1.0)
				verts.append(pos)
				norms.append(nrm)
				uvs.append(Vector2(arcs[iu], lat_m))
				c0.append_array([u_norm, energy, 0.0, edge_mask])

		var stride := steps_v + 1
		for iu in steps_u:
			for iv in steps_v:
				var v0 := base + iu * stride + iv
				var v1 := v0 + 1
				var v2 := v0 + stride
				var v3 := v2 + 1
				# Ensure triangle winding aligns with shell's outward normal.
				var tri_n := (verts[v1] - verts[v0]).cross(verts[v2] - verts[v0])
				if tri_n.dot(norms[v0]) < 0.0:
					indices.append_array([v0, v1, v2, v1, v3, v2])
				else:
					indices.append_array([v0, v2, v1, v1, v2, v3])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_CUSTOM0] = c0
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, FORMAT)
	mesh.surface_set_material(0, curtain_material)
	curtain_node = MeshInstance3D.new()
	curtain_node.name = "WaterfallCurtain"
	curtain_node.mesh = mesh
	curtain_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(curtain_node)


func _build_plunge_veil(energy: float) -> void:
	var radius := brink_width * 0.95 + 0.9
	var segs := 28
	var rings := 6
	var y := plunge_y + 0.025
	var center := Vector3(impact_pos.x, y, impact_pos.z)

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var c0 := PackedFloat32Array()
	var indices := PackedInt32Array()

	verts.append(center)
	norms.append(Vector3.UP)
	uvs.append(Vector2(0.0, 0.0))
	c0.append_array([0.0, energy, 1.0, 1.0])

	for ir in range(1, rings + 1):
		var frac := float(ir) / float(rings)
		for iseg in segs:
			var a := TAU * float(iseg) / float(segs)
			var pos := center + Vector3(cos(a) * radius * frac, 0.0, sin(a) * radius * frac)
			verts.append(pos)
			norms.append(Vector3.UP)
			uvs.append(Vector2(frac, a))
			c0.append_array([frac, energy, 1.0, 1.0 - smoothstep_f(0.85, 1.0, frac)])

	for iseg in segs:
		var next := (iseg + 1) % segs
		indices.append_array([0, 1 + iseg, 1 + next])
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
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, FORMAT)
	mesh.surface_set_material(0, plunge_material)
	plunge_node = MeshInstance3D.new()
	plunge_node.name = "WaterfallPlungeVeil"
	plunge_node.mesh = mesh
	plunge_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(plunge_node)


func _build_mist() -> void:
	var right_xz := Vector2(-launch_dir.y, launch_dir.x)
	var puffs := 5
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	var cols := PackedColorArray()
	var indices := PackedInt32Array()

	var corners := [Vector2(-1.0, -1.0), Vector2(1.0, -1.0), Vector2(1.0, 1.0), Vector2(-1.0, 1.0)]
	var uv_corners := [Vector2(0.0, 1.0), Vector2(1.0, 1.0), Vector2(1.0, 0.0), Vector2(0.0, 0.0)]

	for k in puffs:
		var frac := (float(k) / float(puffs - 1) - 0.5) * brink_width * 0.85
		var seed := float(k) / float(puffs) + 0.13
		var puff_center := Vector3(
			impact_pos.x + right_xz.x * frac + launch_dir.x * 0.25,
			plunge_y + 0.28,
			impact_pos.z + right_xz.y * frac + launch_dir.y * 0.25
		)
		var size := 0.95 + 0.25 * sin(float(k) * 1.9)
		var base := verts.size()
		for c_idx in 4:
			verts.append(puff_center)
			uvs.append(uv_corners[c_idx])
			uv2s.append((corners[c_idx] as Vector2) * size)
			cols.append(Color(0.0, 1.0, seed, 1.0))
		indices.append_array([base, base + 1, base + 2, base, base + 2, base + 3])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, mist_material)
	mist_node = MeshInstance3D.new()
	mist_node.name = "WaterfallMist"
	mist_node.mesh = mesh
	mist_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mist_node)


static func smoothstep_f(e0: float, e1: float, x: float) -> float:
	var t := clampf((x - e0) / maxf(e1 - e0, 1e-6), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
