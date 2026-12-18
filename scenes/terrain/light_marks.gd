class_name LightMarks
extends RefCounted

## The stand-in marks of the placed light sources: what a player and an author see standing at a
## light, so every pool has a source to find, until the light-source props exist. Each is a few
## unshaded meshes built in code, flat painterly tones with no shading, so it reads in any mood, and
## each stands about a metre tall or more, so it is at least 24 px tall at the 1080p home zoom:
##   torch   a dark post with a big warm flame on top; set on a wall (a facing given), a dark plate
##           on the face and a bracket out of it with the flame on its end
##   lamp    a table lantern: a warm wooden crate, and on it a glowing glass box in a bronze frame
##           under a peaked cap with a ring handle, in the tones its own light gives them (no post:
##           it is not a street lamp)
##   hearth  a low fire: a ring of pale stones round two crossed logs and three flame tongues
##   shaft   daylight has no source to stand: no mark in play, where only its patch shows; in
##           authoring a small pale ring at its foot, so it can be found and grabbed
## build() is the one entry: a prop that replaces a stand-in replaces this class's output and
## nothing else (LightView places the node and moves it). Each mark carries its pick height
## (meta `pick_y`, map m over its foot), where the hand grabs it.

## The dark of posts, brackets, caps, logs and the lantern's frame (sRGB), the plum-black the
## painted inks use.
const DARK := Color(0.10, 0.08, 0.14)
## The hearth's ring stones: a pale warm stone, so the ring reads against the dark floor.
const STONE := Color(0.52, 0.46, 0.50)
## A flame's colour at its base and at its tip.
const FLAME := Color(1.0, 0.80, 0.38)
const TONGUE := Color(1.0, 0.50, 0.16)
## The lantern's glass.
const GLASS := Color(1.0, 0.86, 0.52)
## The lantern's crate and its frame, cap and handle, as its own glass lights them: warm wood and a
## warm bronze. The lantern stands in the brightest part of its pool, where a crate in DARK (sRGB
## 25,20,35) read as a flat plum-black cut-out; the hearth reads by its pale stones and flames.
const CRATE := Color(0.58, 0.36, 0.20)
const FRAME := Color(0.36, 0.21, 0.12)
## The daylight glyph's pale ring.
const SKY := Color(0.82, 0.90, 1.0)
## How far a wall torch's bracket reaches out of the wall's face (m).
const BRACKET_M := 0.36
## The flame's size on a torch (1: a 0.4 m tongue).
const TORCH_FLAME := 1.7
## The lantern's crate height (m) and its glass box's centre over the foot.
const CRATE_M := 0.42
const GLASS_Y := 0.66
## The radius of each kind's stand on the floor (map m), where no piece may be placed: the torch's
## post and its flame's reach (0.3), the lantern's 0.5 m crate to its corners (0.4), the hearth's
## ring of stones to their outer edge (0.62 + 0.15, so 0.8). Daylight has no stand.
const STAND_M := {"torch": 0.3, "lamp": 0.4, "hearth": 0.8}


## True when map XZ point `at` lies on the stand of one of `lights` (MapLightIO records): within its
## kind's STAND_M of its point. Pure.
static func on_stand(lights: Array[Dictionary], at: Vector2) -> bool:
	for l in lights:
		var r := float(STAND_M.get(String(l.get("kind", "")), 0.0))
		if r > 0.0 and (l.get("at", Vector2.INF) as Vector2).distance_to(at) <= r:
			return true
	return false


## The mark of a light of `kind` whose light stands `height` m over the node's origin (the ground
## under it). `facing` (map XZ, unit) is the direction out of the wall a torch is set on, or ZERO
## for a free-standing one. `authoring`: the daylight glyph shows (see the header).
static func build(
	kind: String, height: float, facing := Vector2.ZERO, authoring := false
) -> Node3D:
	var mark := Node3D.new()
	mark.name = "LightMark"
	var pick := maxf(height, 0.4)
	match kind:
		"torch":
			if facing != Vector2.ZERO:
				_wall_torch(mark, height, facing)
			else:
				_post(mark, height, 0.06, 0.09)
				_flame(mark, Vector3(0, height + 0.1, 0), TORCH_FLAME)
		"lamp":
			_lantern(mark)
			pick = GLASS_Y
		"hearth":
			_hearth(mark)
			pick = 0.45
		"shaft":
			if authoring:
				var ring := TorusMesh.new()
				ring.inner_radius = 0.32
				ring.outer_radius = 0.44
				ring.rings = 24
				ring.ring_segments = 6
				var mi := _add(mark, ring, _flat(SKY), Vector3(0, 0.04, 0))
				mi.scale = Vector3(1.0, 0.25, 1.0)
				_add(mark, _sphere(0.08), _flat(SKY), Vector3(0, 0.08, 0))
			pick = 0.1
	mark.set_meta(&"pick_y", pick)
	return mark


## A torch on a wall: a dark plate on the face, a bracket out of it along `facing`, the flame at
## its end.
static func _wall_torch(mark: Node3D, height: float, facing: Vector2) -> void:
	var out := Vector3(facing.x, 0.0, facing.y)
	var arm := CylinderMesh.new()
	arm.top_radius = 0.045
	arm.bottom_radius = 0.045
	arm.height = BRACKET_M
	var mi := _add(mark, arm, _flat(DARK), out * BRACKET_M * 0.5 + Vector3(0, height - 0.05, 0))
	# The arm lies along `out`, tipped up a little at its end.
	mi.basis = Basis(Vector3.UP.cross(out).normalized(), PI * 0.5 - 0.35)
	var plate := _box(Vector3(0.08, 0.46, 0.22))
	var p := _add(mark, plate, _flat(DARK), Vector3(0, height - 0.1, 0))
	p.rotation.y = atan2(-facing.y, facing.x)
	var cup := CylinderMesh.new()
	cup.top_radius = 0.1
	cup.bottom_radius = 0.05
	cup.height = 0.14
	_add(mark, cup, _flat(DARK), out * BRACKET_M + Vector3(0, height + 0.02, 0))
	_flame(mark, out * BRACKET_M + Vector3(0, height + 0.12, 0), TORCH_FLAME)


## A table lantern on a crate (see the header).
static func _lantern(mark: Node3D) -> void:
	_add(mark, _box(Vector3(0.5, CRATE_M, 0.5)), _flat(CRATE), Vector3(0, CRATE_M * 0.5, 0))
	_add(mark, _box(Vector3(0.3, 0.05, 0.3)), _flat(FRAME), Vector3(0, CRATE_M + 0.025, 0))
	_add(mark, _box(Vector3(0.24, 0.32, 0.24)), _flat(GLASS), Vector3(0, GLASS_Y, 0))
	for c: Vector2 in [Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)]:
		var bar := _box(Vector3(0.04, 0.34, 0.04))
		_add(mark, bar, _flat(FRAME), Vector3(c.x * 0.12, GLASS_Y, c.y * 0.12))
	var cap := CylinderMesh.new()
	cap.top_radius = 0.02
	cap.bottom_radius = 0.2
	cap.height = 0.14
	cap.radial_segments = 4
	_add(mark, cap, _flat(FRAME), Vector3(0, GLASS_Y + 0.23, 0))
	var handle := TorusMesh.new()
	handle.inner_radius = 0.06
	handle.outer_radius = 0.1
	var h := _add(mark, handle, _flat(FRAME), Vector3(0, GLASS_Y + 0.36, 0))
	h.rotation.x = PI * 0.5


## A low fire in a ring of stones (see the header).
static func _hearth(mark: Node3D) -> void:
	for k in 9:
		var a := TAU * k / 9.0
		var stone := _box(Vector3(0.3, 0.2, 0.24))
		var mi := _add(mark, stone, _flat(STONE.darkened(0.12 * (k % 3))), _ring(a, 0.62, 0.1))
		mi.rotation.y = -a
	for a: float in [0.5, 2.1]:
		var wood := _box(Vector3(0.9, 0.12, 0.14))
		var mi := _add(mark, wood, _flat(DARK), Vector3(0, 0.08, 0))
		mi.rotation.y = a
	_flame(mark, Vector3(0, 0.22, 0), 2.4)
	_flame(mark, Vector3(0.2, 0.16, 0.08), 1.5)
	_flame(mark, Vector3(-0.16, 0.16, -0.12), 1.6)


static func _ring(a: float, r: float, y: float) -> Vector3:
	return Vector3(cos(a) * r, y, sin(a) * r)


static func _post(mark: Node3D, height: float, top: float, bottom: float) -> void:
	var post := CylinderMesh.new()
	post.top_radius = top
	post.bottom_radius = bottom
	post.height = maxf(height, 0.05)
	_add(mark, post, _flat(DARK), Vector3(0, height * 0.5, 0))


## A flame: one soft teardrop standing on `at`, `size` times 0.4 m tall, round at its foot and drawn
## to a point, its colour running smoothly from the pale bright FLAME at the base to the orange
## TONGUE at the tip (vertex colours, no bands).
static func _flame(mark: Node3D, at: Vector3, size: float) -> void:
	var mat := _flat(Color.WHITE)
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_add(mark, teardrop(0.12 * size, 0.4 * size), mat, at)


## A teardrop of base radius about `radius` and `height` m (origin at its foot): a lathe whose
## radius rises from the foot to its widest a third of the way up and closes to the tip.
static func teardrop(radius: float, height: float) -> ArrayMesh:
	const RINGS := 12
	const SIDES := 12
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in RINGS:
		for side in SIDES:
			var quad: Array[Vector2] = [
				Vector2(k, side), Vector2(k + 1, side), Vector2(k + 1, side + 1), Vector2(k, side + 1)
			]
			for i: int in [0, 1, 2, 0, 2, 3]:
				var t := quad[i].x / RINGS
				var a := TAU * quad[i].y / SIDES
				var r := radius * sin(PI * pow(t, 0.6))
				st.set_color(FLAME.lerp(TONGUE, pow(t, 0.8)))
				st.add_vertex(Vector3(cos(a) * r, t * height, sin(a) * r))
	return st.commit()


static func _box(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b


static func _sphere(r: float) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0
	return s


static func _flat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = c
	return m


static func _add(mark: Node3D, mesh: Mesh, mat: Material, at: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = at
	mark.add_child(mi)
	return mi
