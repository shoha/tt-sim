extends RefCounted

## Sculpted beveled round miniature base plinth and soft painted contact-shadow factory
## for Mpfb2TokenView (loaded lazily by path; no class_name so it stays out of the
## startup boot graph). Caches shared static geometry & materials and exposes
## clear_caches() for clean RenderingDevice teardown.

const BASE_MESH_NAME := "MiniatureBase"
const CONTACT_SHADOW_NAME := "ContactShadowBlob"
const CONTACT_SHADOW_SIZE_M := 0.86
const CONTACT_SHADOW_Y_M := 0.008
const BASE_RADIUS_BOTTOM_M := 0.51
const BASE_SHOULDER_RADIUS_M := 0.495
const BASE_RADIUS_TOP_M := 0.47
const BASE_SHOULDER_Y_M := 0.018
const BASE_HEIGHT_M := 0.060
const BASE_SEGMENTS := 32
const CONTACT_SHADOW_SHADER_PATH := "res://shaders/mpfb2_contact_shadow.gdshader"
const DEFAULT_CONTACT_SHADOW_RGB := Color(0.08, 0.09, 0.18, 0.34)

static var _base_mesh: ArrayMesh = null
static var _base_materials: Dictionary = {}
static var _contact_shadow_mesh: QuadMesh = null
static var _contact_shadow_mat: ShaderMaterial = null


## Releases all cached plinth & contact-shadow GPU resources.
static func clear_caches() -> void:
	_base_mesh = null
	_base_materials.clear()
	_contact_shadow_mesh = null
	_contact_shadow_mat = null


## Builds a new MiniatureBase MeshInstance3D sharing the cached beveled plinth mesh.
static func make_base_instance() -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = BASE_MESH_NAME
	mi.mesh = _base_disc_mesh()
	return mi


## Applies the cached painterly top + rim materials for `base_style_id` to `mi`.
static func apply_base_materials(mi: MeshInstance3D, base_style_id: String) -> void:
	var mats := _base_materials_for(base_style_id)
	mi.set_surface_override_material(0, mats[0] as Material)
	mi.set_surface_override_material(1, mats[1] as Material)


## Shared cached QuadMesh for both batched board contact shadows and isolated preview discs.
static func contact_shadow_mesh() -> QuadMesh:
	if _contact_shadow_mesh == null:
		_contact_shadow_mesh = QuadMesh.new()
		_contact_shadow_mesh.size = Vector2(CONTACT_SHADOW_SIZE_M, CONTACT_SHADOW_SIZE_M)
		_contact_shadow_mesh.orientation = PlaneMesh.FACE_Y
	return _contact_shadow_mesh


## Shared cached analytic mood-tinted ShaderMaterial with vertex-color alpha modulation so
## MultiMesh.set_instance_color() controls per-token GM-Hidden / lift opacity cleanly while
## tinting subtly toward the live Painted mood's shade hue (painted_token_shade / tone).
static func contact_shadow_material() -> ShaderMaterial:
	if _contact_shadow_mat == null:
		_contact_shadow_mat = ShaderMaterial.new()
		_contact_shadow_mat.resource_name = "Mpfb2ContactShadowMat"
		_contact_shadow_mat.shader = load(CONTACT_SHADOW_SHADER_PATH) as Shader
		_contact_shadow_mat.render_priority = -1
	return _contact_shadow_mat


## Computes the mood-tinted linear contact shadow color + peak alpha matching
## shaders/mpfb2_contact_shadow.gdshader for unit tests and inspection. Pure.
static func mood_shadow_color(shade_uniform: Vector4, tone_uniform: Vector4) -> Color:
	var mood_on := clampf(tone_uniform.w, 0.0, 1.0)
	var shd := Vector3(
		maxf(shade_uniform.x, 0.02), maxf(shade_uniform.y, 0.02), maxf(shade_uniform.z, 0.02)
	)
	var shd_lum := maxf(0.2126 * shd.x + 0.7152 * shd.y + 0.0722 * shd.z, 1e-4)
	var mood_rgb := Vector3(
		clampf(shd.x / shd_lum * 0.11, 0.02, 0.24),
		clampf(shd.y / shd_lum * 0.11, 0.02, 0.24),
		clampf(shd.z / shd_lum * 0.11, 0.02, 0.24)
	)
	var base := Vector3(
		DEFAULT_CONTACT_SHADOW_RGB.r, DEFAULT_CONTACT_SHADOW_RGB.g, DEFAULT_CONTACT_SHADOW_RGB.b
	)
	var rgb := base.lerp(mood_rgb, mood_on * 0.65)
	var key_scale := lerpf(1.0, lerpf(0.68, 1.0, clampf(tone_uniform.y, 0.0, 1.0)), mood_on)
	return Color(rgb.x, rgb.y, rgb.z, DEFAULT_CONTACT_SHADOW_RGB.a * key_scale)


## Builds a new ContactShadowBlob MeshInstance3D sharing the cached quad + soft shadow texture.
static func make_contact_shadow() -> MeshInstance3D:
	var blob := MeshInstance3D.new()
	blob.name = CONTACT_SHADOW_NAME
	blob.mesh = contact_shadow_mesh()
	blob.material_override = contact_shadow_material()
	blob.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	blob.position = Vector3(0.0, CONTACT_SHADOW_Y_M, 0.0)
	return blob


static func _base_materials_for(base_style_id: String) -> Array[Material]:
	if _base_materials.has(base_style_id):
		return _base_materials[base_style_id]
	var style := CharacterCreatorRecipe.base_style_def(base_style_id)
	var preset := "plinth_%s" % base_style_id
	var top_mat := MaterialLibrary.create_garment_painted_material(
		preset,
		Color.html(String(style.color)),
		null,
		{"metallic": float(style.metallic), "roughness": float(style.roughness)}
	)
	top_mat.resource_name = "MiniatureBaseTop_%s" % base_style_id

	var rim_mat := (
		MaterialLibrary
		. create_garment_painted_material(
			preset,
			Color.html(String(style.rim_color)),
			null,
			{
				"metallic": float(style.metallic),
				"roughness": clampf(float(style.roughness) * 0.92, 0.05, 1.0),
			}
		)
	)
	rim_mat.resource_name = "MiniatureBaseRim_%s" % base_style_id

	var pair: Array[Material] = [top_mat, rim_mat]
	_base_materials[base_style_id] = pair
	return pair


## Sculpted beveled round miniature base plinth (1.02 m bottom dia, 0.94 m top dia,
## 0.060 m height, sitting strictly in y = [0.0, 0.060]). Surface 0 is the top face;
## Surface 1 is the beveled rim and underside.
static func _base_disc_mesh() -> ArrayMesh:
	if _base_mesh != null:
		return _base_mesh
	var mesh := ArrayMesh.new()
	var st_top := SurfaceTool.new()
	st_top.begin(Mesh.PRIMITIVE_TRIANGLES)
	var center_top := Vector3(0.0, BASE_HEIGHT_M, 0.0)
	var top_inv_d := 1.0 / (BASE_RADIUS_TOP_M * 2.0)
	for i in BASE_SEGMENTS:
		var a0 := TAU * float(i) / float(BASE_SEGMENTS)
		var a1 := TAU * float(i + 1) / float(BASE_SEGMENTS)
		var p0 := Vector3(cos(a0) * BASE_RADIUS_TOP_M, BASE_HEIGHT_M, sin(a0) * BASE_RADIUS_TOP_M)
		var p1 := Vector3(cos(a1) * BASE_RADIUS_TOP_M, BASE_HEIGHT_M, sin(a1) * BASE_RADIUS_TOP_M)
		st_top.set_uv(Vector2(0.5, 0.5))
		st_top.set_normal(Vector3.UP)
		st_top.add_vertex(center_top)
		st_top.set_uv(Vector2(p0.x * top_inv_d + 0.5, p0.z * top_inv_d + 0.5))
		st_top.set_normal(Vector3.UP)
		st_top.add_vertex(p0)
		st_top.set_uv(Vector2(p1.x * top_inv_d + 0.5, p1.z * top_inv_d + 0.5))
		st_top.set_normal(Vector3.UP)
		st_top.add_vertex(p1)
	st_top.generate_tangents()
	st_top.commit(mesh)

	var st_rim := SurfaceTool.new()
	st_rim.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings: Array[Vector2] = [
		Vector2(BASE_RADIUS_BOTTOM_M, 0.0),
		Vector2(BASE_SHOULDER_RADIUS_M, BASE_SHOULDER_Y_M),
		Vector2(BASE_RADIUS_TOP_M, BASE_HEIGHT_M),
	]
	for r_idx in rings.size() - 1:
		var r0 := rings[r_idx].x
		var y0 := rings[r_idx].y
		var r1 := rings[r_idx + 1].x
		var y1 := rings[r_idx + 1].y
		var dr := r0 - r1
		var dy := y1 - y0
		var v_ring0 := float(r_idx) * 0.25
		var v_ring1 := float(r_idx + 1) * 0.25
		for i in BASE_SEGMENTS:
			var a0 := TAU * float(i) / float(BASE_SEGMENTS)
			var a1 := TAU * float(i + 1) / float(BASE_SEGMENTS)
			var u0 := float(i) / float(BASE_SEGMENTS) * 4.0
			var u1 := float(i + 1) / float(BASE_SEGMENTS) * 4.0
			var c0 := cos(a0)
			var s0 := sin(a0)
			var c1 := cos(a1)
			var s1 := sin(a1)
			var n0 := Vector3(c0 * dy, dr, s0 * dy).normalized()
			var n1 := Vector3(c1 * dy, dr, s1 * dy).normalized()
			var v00 := Vector3(c0 * r0, y0, s0 * r0)
			var v10 := Vector3(c1 * r0, y0, s1 * r0)
			var v01 := Vector3(c0 * r1, y1, s0 * r1)
			var v11 := Vector3(c1 * r1, y1, s1 * r1)
			st_rim.set_uv(Vector2(u0, v_ring0))
			st_rim.set_normal(n0)
			st_rim.add_vertex(v00)
			st_rim.set_uv(Vector2(u1, v_ring0))
			st_rim.set_normal(n1)
			st_rim.add_vertex(v10)
			st_rim.set_uv(Vector2(u1, v_ring1))
			st_rim.set_normal(n1)
			st_rim.add_vertex(v11)
			st_rim.set_uv(Vector2(u0, v_ring0))
			st_rim.set_normal(n0)
			st_rim.add_vertex(v00)
			st_rim.set_uv(Vector2(u1, v_ring1))
			st_rim.set_normal(n1)
			st_rim.add_vertex(v11)
			st_rim.set_uv(Vector2(u0, v_ring1))
			st_rim.set_normal(n0)
			st_rim.add_vertex(v01)

	# Watertight bottom cap on y = 0.0.
	var center_bot := Vector3.ZERO
	var bot_inv_d := 1.0 / (BASE_RADIUS_BOTTOM_M * 2.0)
	for i in BASE_SEGMENTS:
		var a0 := TAU * float(i) / float(BASE_SEGMENTS)
		var a1 := TAU * float(i + 1) / float(BASE_SEGMENTS)
		var p0 := Vector3(cos(a0) * BASE_RADIUS_BOTTOM_M, 0.0, sin(a0) * BASE_RADIUS_BOTTOM_M)
		var p1 := Vector3(cos(a1) * BASE_RADIUS_BOTTOM_M, 0.0, sin(a1) * BASE_RADIUS_BOTTOM_M)
		st_rim.set_uv(Vector2(0.5, 0.5))
		st_rim.set_normal(Vector3.DOWN)
		st_rim.add_vertex(center_bot)
		st_rim.set_uv(Vector2(p1.x * bot_inv_d + 0.5, p1.z * bot_inv_d + 0.5))
		st_rim.set_normal(Vector3.DOWN)
		st_rim.add_vertex(p1)
		st_rim.set_uv(Vector2(p0.x * bot_inv_d + 0.5, p0.z * bot_inv_d + 0.5))
		st_rim.set_normal(Vector3.DOWN)
		st_rim.add_vertex(p0)
	st_rim.generate_tangents()
	st_rim.commit(mesh)

	var default_mat := StandardMaterial3D.new()
	default_mat.resource_name = "MiniatureBaseDefault"
	mesh.surface_set_material(0, default_mat)
	mesh.surface_set_material(1, default_mat)

	_base_mesh = mesh
	return _base_mesh
