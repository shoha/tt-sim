class_name LightMarks
extends RefCounted

## The stand-in marks of the placed light sources: what an author sees standing at a light, in
## authoring and in play, until the light-source props exist. Each is a few unshaded meshes built
## in code, flat painterly tones with no shading, so it reads in any mood:
##   torch   a dark post with a warm flame on top; set on a wall (a facing given), a short dark
##           bracket out of the wall's face with the flame on its end
##   lamp    a taller dark post holding a glowing lantern under a dark cap
##   hearth  a low ring of dark stones round three flame tongues
##   shaft   a pale column of daylight falling from above, additive and faint
## build() is the one entry: a prop that replaces a stand-in replaces this class's output and
## nothing else (LightView places the node and moves it).

## The dark of posts, brackets, caps and stones (sRGB), the plum-black the painted inks use.
const DARK := Color(0.10, 0.08, 0.14)
## A flame's core and its tongue.
const FLAME := Color(1.0, 0.74, 0.32)
const TONGUE := Color(1.0, 0.52, 0.18)
## How far a wall torch's bracket reaches out of the wall's face (m).
const BRACKET_M := 0.32
## The shaft's column height (m) and its share of the light's radius at its foot and top.
const SHAFT_HEIGHT_M := 6.0
const SHAFT_FOOT := 0.5
const SHAFT_TOP := 0.32


## The mark of a light of `kind` whose light stands `height` m over the node's origin (the ground
## under it), in `color` (the shaft's column takes it). `facing` (map XZ, unit) is the direction
## out of the wall a torch is set on, or ZERO for a free-standing one. `radius` sizes the shaft.
static func build(
	kind: String, height: float, color: Color, radius: float, facing := Vector2.ZERO
) -> Node3D:
	var mark := Node3D.new()
	mark.name = "LightMark"
	match kind:
		"torch":
			if facing != Vector2.ZERO:
				_wall_torch(mark, height, facing)
			else:
				_post(mark, height, 0.05, 0.07)
				_flame(mark, Vector3(0, height + 0.16, 0), 1.0)
		"lamp":
			_post(mark, height, 0.045, 0.06)
			_add(mark, _box(Vector3(0.24, 0.26, 0.24)), _flat(FLAME), Vector3(0, height + 0.13, 0))
			var cap := CylinderMesh.new()
			cap.top_radius = 0.0
			cap.bottom_radius = 0.2
			cap.height = 0.14
			_add(mark, cap, _flat(DARK), Vector3(0, height + 0.33, 0))
		"hearth":
			for k in 7:
				var a := TAU * k / 7.0
				var stone := _box(Vector3(0.22, 0.16, 0.18))
				var mi := _add(mark, stone, _flat(DARK), Vector3(cos(a), 0.08, sin(a)) * 0.48)
				mi.rotation.y = -a
			for k in 3:
				var a := TAU * k / 3.0 + 0.4
				_flame(mark, Vector3(cos(a) * 0.12, 0.28 + 0.06 * k, sin(a) * 0.12), 1.4 - 0.2 * k)
		"shaft":
			var col := CylinderMesh.new()
			col.top_radius = radius * SHAFT_TOP
			col.bottom_radius = radius * SHAFT_FOOT
			col.height = SHAFT_HEIGHT_M
			col.cap_top = false
			col.cap_bottom = false
			# Faint: at 0.16 the column read as a grey pillar standing over the room.
			var air := Color(color.r * 0.5, color.g * 0.55, color.b * 0.6, 0.06)
			_add(mark, col, _flat(air, true), Vector3(0, SHAFT_HEIGHT_M * 0.5, 0))
	return mark


## A torch on a wall: a dark bracket from the wall's face along `facing`, the flame at its end.
static func _wall_torch(mark: Node3D, height: float, facing: Vector2) -> void:
	var out := Vector3(facing.x, 0.0, facing.y)
	var arm := CylinderMesh.new()
	arm.top_radius = 0.035
	arm.bottom_radius = 0.035
	arm.height = BRACKET_M
	var mi := _add(mark, arm, _flat(DARK), out * BRACKET_M * 0.5 + Vector3(0, height - 0.05, 0))
	# The arm lies along `out`, tipped up a little at its end.
	mi.basis = Basis(Vector3.UP.cross(out).normalized(), PI * 0.5 - 0.35)
	var plate := _box(Vector3(0.06, 0.3, 0.16))
	var p := _add(mark, plate, _flat(DARK), Vector3(0, height - 0.12, 0))
	p.rotation.y = atan2(-facing.y, facing.x)
	_flame(mark, out * BRACKET_M + Vector3(0, height + 0.12, 0), 1.0)


static func _post(mark: Node3D, height: float, top: float, bottom: float) -> void:
	var post := CylinderMesh.new()
	post.top_radius = top
	post.bottom_radius = bottom
	post.height = maxf(height, 0.05)
	_add(mark, post, _flat(DARK), Vector3(0, height * 0.5, 0))


## A flame: a warm core and a taller orange tongue, `size` times the torch's.
static func _flame(mark: Node3D, at: Vector3, size: float) -> void:
	var core := SphereMesh.new()
	core.radius = 0.1 * size
	core.height = 0.3 * size
	_add(mark, core, _flat(FLAME), at)
	var tongue := CylinderMesh.new()
	tongue.top_radius = 0.0
	tongue.bottom_radius = 0.075 * size
	tongue.height = 0.32 * size
	_add(mark, tongue, _flat(TONGUE), at + Vector3(0, 0.16 * size, 0))


static func _box(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b


static func _flat(c: Color, add := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = c
	if add:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


static func _add(mark: Node3D, mesh: Mesh, mat: Material, at: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = at
	mark.add_child(mi)
	return mi
