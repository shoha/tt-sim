class_name Dice3DMeshes
extends RefCounted

## Procedural faceted gouache-styled 3D polyhedra meshes & face-orientation tables for all 6
## standard RPG tabletop dice (`d4`, `d6`, `d8`, `d10`, `d12`, `d20`) — ZERO binary `.glb` assets!
##
## Every mesh is built purely in code with flat facet normals, outward winding, UV-mapped
## hand-painted ink numerals (`1..20` drawn onto one cached procedural RGBA8 `ImageTexture`
## atlas), and warm gouache vertex tinting so every die renders in a single draw call.
##
## Face alignment contract:
##   `up_direction_for_value(sides, value)` returns the die-local unit vector that must point
##   along the terrain normal (`+Y` on flat ground) when `value` is the rolled result:
##     - d6, d8, d10, d12, d20: outward unit normal of the face displaying `value`
##     - d4: unit vector toward the top apex labeled `value` (exact opposite of the base face
##       resting flat on the ground)

const SUPPORTED_SIDES: Array[int] = [4, 6, 8, 10, 12, 20]
const DIE_RADIUS_M := {
	4: 0.34,
	6: 0.28,
	8: 0.32,
	10: 0.34,
	12: 0.35,
	20: 0.37,
}
## Gouache enamel base tints per die polyhedron (warm painted ceramic palette).
const DIE_TINTS := {
	4: Color(0.84, 0.72, 0.56),
	6: Color(0.93, 0.89, 0.80),
	8: Color(0.58, 0.76, 0.72),
	10: Color(0.89, 0.73, 0.42),
	12: Color(0.75, 0.56, 0.68),
	20: Color(0.48, 0.63, 0.80),
}
const ATLAS_COLS := 4
const ATLAS_ROWS := 5
const CELL_PX := 64
## 5x7 crisp bitmap font strokes for digits 0..9 (drawn thick in warm sepia ink).
const DIGIT_GLYPHS := {
	"0": ["01110", "10001", "10011", "10101", "11001", "10001", "01110"],
	"1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
	"2": ["01110", "10001", "00001", "00110", "01000", "10000", "11111"],
	"3": ["01110", "10001", "00001", "00110", "00001", "10001", "01110"],
	"4": ["00010", "00110", "01010", "10010", "11111", "00010", "00010"],
	"5": ["11111", "10000", "11110", "00001", "00001", "10001", "01110"],
	"6": ["01110", "10000", "11110", "10001", "10001", "10001", "01110"],
	"7": ["11111", "00001", "00010", "00100", "01000", "01000", "01000"],
	"8": ["01110", "10001", "10001", "01110", "10001", "10001", "01110"],
	"9": ["01110", "10001", "10001", "01111", "00001", "00010", "01100"],
}

static var _mesh_cache: Dictionary = {}  # int sides -> ArrayMesh
static var _up_cache: Dictionary = {}  # int sides -> Array[Vector3] (index = value - 1)
static var _atlas_texture: ImageTexture = null


## True when `sides` is one of the 6 standard RPG polyhedra (`d4, d6, d8, d10, d12, d20`).
static func is_supported(sides: int) -> bool:
	return SUPPORTED_SIDES.has(sides)


## Effective collision/settle radius (meters) for `sides`.
static func die_radius(sides: int) -> float:
	return float(DIE_RADIUS_M.get(sides, 0.30))


## Returns the cached procedural faceted `ArrayMesh` for `sides` (`4, 6, 8, 10, 12, 20`).
static func get_mesh(sides: int) -> ArrayMesh:
	if not is_supported(sides):
		return null
	if not _mesh_cache.has(sides):
		_build_die(sides)
	return _mesh_cache[sides] as ArrayMesh


## Returns the array of `sides` local-space unit "up" directions (index `value - 1` -> `value`).
static func up_directions(sides: int) -> Array[Vector3]:
	if not is_supported(sides):
		return []
	if not _up_cache.has(sides):
		_build_die(sides)
	return _up_cache[sides] as Array[Vector3]


## Returns the local-space unit vector that aligns with the terrain normal when `value` (`1..sides`)
## is the authoritative rolled face.
static func up_direction_for_value(sides: int, value: int) -> Vector3:
	var dirs := up_directions(sides)
	if dirs.is_empty():
		return Vector3.UP
	var idx := clampi(value - 1, 0, dirs.size() - 1)
	return dirs[idx]


## Computes a clean orthonormal `Basis` whose `basis * up_direction_for_value(sides, value)` aligns
## to `ground_normal` (with horizontal spin `yaw_rad` around `ground_normal`).
static func basis_for_rolled_value(
	sides: int, value: int, ground_normal: Vector3 = Vector3.UP, yaw_rad: float = 0.0
) -> Basis:
	var target_up := (
		ground_normal.normalized() if ground_normal.length_squared() > 1e-6 else Vector3.UP
	)
	var local_up := up_direction_for_value(sides, value).normalized()
	var align_q := _from_to_quat(local_up, target_up)
	var spin_q := Quaternion(target_up, yaw_rad)
	return Basis(spin_q * align_q).orthonormalized()


## Creates a gouache-styled `StandardMaterial3D` for `sides` with subtle crit/fumble gleam.
static func make_material(
	sides: int, is_crit: bool = false, is_fumble: bool = false
) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	var base_tint: Color = DIE_TINTS.get(sides, Color(0.92, 0.88, 0.78))
	if is_crit:
		base_tint = base_tint.lerp(Color(1.0, 0.86, 0.42), 0.35)
		mat.emission_enabled = true
		mat.emission = Color(0.95, 0.75, 0.25)
		mat.emission_energy_multiplier = 0.28
	elif is_fumble:
		base_tint = base_tint.lerp(Color(0.84, 0.36, 0.32), 0.35)
		mat.emission_enabled = true
		mat.emission = Color(0.75, 0.22, 0.18)
		mat.emission_energy_multiplier = 0.20
	mat.albedo_color = base_tint
	mat.albedo_texture = get_numeral_atlas()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.78
	mat.metallic = 0.04
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	return mat


## Returns the single cached procedural painted ink numeral atlas (`1..20` on 4x5 grid).
static func get_numeral_atlas() -> ImageTexture:
	if _atlas_texture != null:
		return _atlas_texture
	var img := _build_numeral_atlas_image()
	_atlas_texture = ImageTexture.create_from_image(img)
	return _atlas_texture


## Clears statically cached meshes and atlas texture (for isolated unit tests).
static func clear_cache() -> void:
	_mesh_cache.clear()
	_up_cache.clear()
	_atlas_texture = null


# =============================================================================
# POLYHEDRON GEOMETRY BUILDERS
# =============================================================================


static func _build_die(sides: int) -> void:
	var faces: Array[Dictionary] = []
	var ups: Array[Vector3] = []
	match sides:
		4:
			var d4 := _build_d4_faces(die_radius(4))
			faces = d4["faces"]
			ups = d4["ups"]
		6:
			faces = _build_d6_faces(die_radius(6))
		8:
			faces = _build_d8_faces(die_radius(8))
		10:
			faces = _build_d10_faces(die_radius(10))
		12:
			faces = _build_d12_faces(die_radius(12))
		20:
			faces = _build_d20_faces(die_radius(20))

	if ups.is_empty():
		ups.resize(sides)
		for f in faces:
			var val := int(f["value"])
			if val >= 1 and val <= sides:
				ups[val - 1] = (f["normal"] as Vector3).normalized()

	_up_cache[sides] = ups
	_mesh_cache[sides] = _assemble_mesh(faces)


## d4 — Regular Tetrahedron (4 equilateral faces, each subdivided into 3 corner quads around the
## face centroid so every visible sloping face around the top apex displays the rolled value
## upright, with exact CW outward winding).
static func _build_d4_faces(radius: float) -> Dictionary:
	var raw: Array[Vector3] = [
		Vector3(1.0, 1.0, 1.0).normalized(),
		Vector3(1.0, -1.0, -1.0).normalized(),
		Vector3(-1.0, 1.0, -1.0).normalized(),
		Vector3(-1.0, -1.0, 1.0).normalized(),
	]
	var verts: Array[Vector3] = []
	for v in raw:
		verts.append(v * radius)
	var faces: Array[Dictionary] = []
	var ups: Array[Vector3] = [raw[0], raw[1], raw[2], raw[3]]
	for opp in 4:
		var idxs: Array[int] = []
		for idx in 4:
			if idx != opp:
				idxs.append(idx)
		var n := (-raw[opp]).normalized()
		var v_a := verts[idxs[0]]
		var v_b := verts[idxs[1]]
		var v_c := verts[idxs[2]]
		var center := (v_a + v_b + v_c) / 3.0
		var tri_verts := [v_a, v_b, v_c]
		for k in 3:
			var corner: Vector3 = tri_verts[k]
			var prev_v: Vector3 = tri_verts[(k + 2) % 3]
			var next_v: Vector3 = tri_verts[(k + 1) % 3]
			var mid_prev := (corner + prev_v) * 0.5
			var mid_next := (corner + next_v) * 0.5
			var quad: Array[Vector3] = [corner, mid_next, center, mid_prev]
			var up_hint := (corner - center).normalized()
			(
				faces
				. append(
					{
						"verts": _ensure_outward_winding(quad, n),
						"normal": n,
						"value": idxs[k] + 1,
						"up_hint": up_hint,
					}
				)
			)
	return {"faces": faces, "ups": ups}


## d6 — Cube (6 square faces, opposite faces sum to 7).
static func _build_d6_faces(radius: float) -> Array[Dictionary]:
	var h := radius * 0.78
	var specs: Array[Dictionary] = [
		{
			"n": Vector3(0.0, 1.0, 0.0),
			"u": Vector3(1.0, 0.0, 0.0),
			"v": Vector3(0.0, 0.0, -1.0),
			"val": 1
		},
		{
			"n": Vector3(0.0, -1.0, 0.0),
			"u": Vector3(1.0, 0.0, 0.0),
			"v": Vector3(0.0, 0.0, 1.0),
			"val": 6
		},
		{
			"n": Vector3(0.0, 0.0, 1.0),
			"u": Vector3(1.0, 0.0, 0.0),
			"v": Vector3(0.0, 1.0, 0.0),
			"val": 2
		},
		{
			"n": Vector3(0.0, 0.0, -1.0),
			"u": Vector3(-1.0, 0.0, 0.0),
			"v": Vector3(0.0, 1.0, 0.0),
			"val": 5
		},
		{
			"n": Vector3(1.0, 0.0, 0.0),
			"u": Vector3(0.0, 0.0, -1.0),
			"v": Vector3(0.0, 1.0, 0.0),
			"val": 3
		},
		{
			"n": Vector3(-1.0, 0.0, 0.0),
			"u": Vector3(0.0, 0.0, 1.0),
			"v": Vector3(0.0, 1.0, 0.0),
			"val": 4
		},
	]
	var faces: Array[Dictionary] = []
	for s in specs:
		var n: Vector3 = s["n"]
		var u: Vector3 = s["u"]
		var v: Vector3 = s["v"]
		var c := n * h
		var poly: Array[Vector3] = [
			c - u * h - v * h,
			c + u * h - v * h,
			c + u * h + v * h,
			c - u * h + v * h,
		]
		faces.append(
			{"verts": _ensure_outward_winding(poly, n), "normal": n, "value": int(s["val"])}
		)
	return faces


## d8 — Regular Octahedron (8 equilateral triangular faces, opposite faces sum to 9).
static func _build_d8_faces(radius: float) -> Array[Dictionary]:
	var top := Vector3(0.0, radius, 0.0)
	var bot := Vector3(0.0, -radius, 0.0)
	var ring: Array[Vector3] = [
		Vector3(radius, 0.0, 0.0),
		Vector3(0.0, 0.0, radius),
		Vector3(-radius, 0.0, 0.0),
		Vector3(0.0, 0.0, -radius),
	]
	var upper_vals := [1, 2, 3, 4]
	var lower_vals := [7, 8, 5, 6]
	var faces: Array[Dictionary] = []
	for k in 4:
		var a := ring[k]
		var b := ring[(k + 1) % 4]
		var poly_u: Array[Vector3] = [top, a, b]
		var nu := ((top + a + b) / 3.0).normalized()
		faces.append(
			{"verts": _ensure_outward_winding(poly_u, nu), "normal": nu, "value": upper_vals[k]}
		)
		var poly_l: Array[Vector3] = [bot, b, a]
		var nl := ((bot + a + b) / 3.0).normalized()
		faces.append(
			{"verts": _ensure_outward_winding(poly_l, nl), "normal": nl, "value": lower_vals[k]}
		)
	return faces


## d10 — Pentagonal Trapezohedron (10 planar kite faces, numbered 1..10).
static func _build_d10_faces(radius: float) -> Array[Dictionary]:
	var h := radius * 1.04
	var eq_r := radius * 0.96
	# Exact coplanarity ratio for a regular pentagonal trapezohedron: tan^2(pi / 10).
	var t := tan(PI / 10.0)
	var z_ring := h * t * t
	var top := Vector3(0.0, h, 0.0)
	var bot := Vector3(0.0, -h, 0.0)
	var upper: Array[Vector3] = []
	var lower: Array[Vector3] = []
	for k in 5:
		var a_u := float(k) * (TAU / 5.0)
		var a_l := (float(k) + 0.5) * (TAU / 5.0)
		upper.append(Vector3(cos(a_u) * eq_r, z_ring, sin(a_u) * eq_r))
		lower.append(Vector3(cos(a_l) * eq_r, -z_ring, sin(a_l) * eq_r))

	var faces: Array[Dictionary] = []
	for k in 5:
		var u0 := upper[k]
		var l0 := lower[k]
		var u1 := upper[(k + 1) % 5]
		var kite_u: Array[Vector3] = [top, u1, l0, u0]
		var nu := ((top + u0 + l0 + u1) * 0.25).normalized()
		var real_nu := _polygon_normal(kite_u, nu)
		(
			faces
			. append(
				{
					"verts": _ensure_outward_winding(kite_u, real_nu),
					"normal": real_nu,
					"value": k * 2 + 1,
				}
			)
		)
		var l1 := lower[(k + 1) % 5]
		var kite_l: Array[Vector3] = [bot, l0, u1, l1]
		var nl := ((bot + l0 + u1 + l1) * 0.25).normalized()
		var real_nl := _polygon_normal(kite_l, nl)
		(
			faces
			. append(
				{
					"verts": _ensure_outward_winding(kite_l, real_nl),
					"normal": real_nl,
					"value": k * 2 + 2,
				}
			)
		)
	return faces


## d12 — Regular Dodecahedron (12 exact regular pentagonal faces, opposite faces sum to 13).
static func _build_d12_faces(radius: float) -> Array[Dictionary]:
	var phi := (1.0 + sqrt(5.0)) * 0.5
	var inv_phi := 1.0 / phi
	var verts: Array[Vector3] = []
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				verts.append(Vector3(sx, sy, sz).normalized() * radius)
	for s1 in [-1.0, 1.0]:
		for s2 in [-1.0, 1.0]:
			verts.append(Vector3(0.0, s1 * inv_phi, s2 * phi).normalized() * radius)
			verts.append(Vector3(s1 * inv_phi, s2 * phi, 0.0).normalized() * radius)
			verts.append(Vector3(s2 * phi, 0.0, s1 * inv_phi).normalized() * radius)

	# Face normals of the dodecahedron (cyclic permutation matching `(0, ±1/φ, ±φ)` vertices so
	# every pentagon is strictly coplanar with dot == φ^2), grouped in 6 antipodal pairs summing 13.
	var half_normals: Array[Vector3] = [
		Vector3(0.0, phi, 1.0).normalized(),
		Vector3(0.0, -phi, 1.0).normalized(),
		Vector3(phi, 1.0, 0.0).normalized(),
		Vector3(-phi, 1.0, 0.0).normalized(),
		Vector3(1.0, 0.0, phi).normalized(),
		Vector3(1.0, 0.0, -phi).normalized(),
	]
	var faces: Array[Dictionary] = []
	for p_idx in half_normals.size():
		var pair_norms := [half_normals[p_idx], -half_normals[p_idx]]
		var pair_vals := [p_idx + 1, 13 - (p_idx + 1)]
		for side_i in 2:
			var n: Vector3 = pair_norms[side_i]
			var poly := _select_coplanar_ring(verts, n, 5)
			(
				faces
				. append(
					{
						"verts": _ensure_outward_winding(poly, n),
						"normal": n,
						"value": pair_vals[side_i],
					}
				)
			)
	return faces


## d20 — Regular Icosahedron (20 exact equilateral triangular faces, opposite faces sum to 21).
static func _build_d20_faces(radius: float) -> Array[Dictionary]:
	var phi := (1.0 + sqrt(5.0)) * 0.5
	var raw: Array[Vector3] = [
		Vector3(0.0, 1.0, phi),
		Vector3(0.0, -1.0, phi),
		Vector3(0.0, 1.0, -phi),
		Vector3(0.0, -1.0, -phi),
		Vector3(1.0, phi, 0.0),
		Vector3(-1.0, phi, 0.0),
		Vector3(1.0, -phi, 0.0),
		Vector3(-1.0, -phi, 0.0),
		Vector3(phi, 0.0, 1.0),
		Vector3(-phi, 0.0, 1.0),
		Vector3(phi, 0.0, -1.0),
		Vector3(-phi, 0.0, -1.0),
	]
	var verts: Array[Vector3] = []
	for v in raw:
		verts.append(v.normalized() * radius)
	var edge_len := (2.0 / sqrt(1.0 + phi * phi)) * radius
	var tol := edge_len * 0.06
	var raw_faces: Array[Dictionary] = []
	for i in verts.size():
		for j in range(i + 1, verts.size()):
			if absf(verts[i].distance_to(verts[j]) - edge_len) > tol:
				continue
			for k in range(j + 1, verts.size()):
				if (
					absf(verts[i].distance_to(verts[k]) - edge_len) <= tol
					and absf(verts[j].distance_to(verts[k]) - edge_len) <= tol
				):
					var poly: Array[Vector3] = [verts[i], verts[j], verts[k]]
					var n := ((verts[i] + verts[j] + verts[k]) / 3.0).normalized()
					raw_faces.append({"verts": _ensure_outward_winding(poly, n), "normal": n})

	# Pair antipodal faces so opposite faces sum to 21.
	var used: Array[bool] = []
	used.resize(raw_faces.size())
	used.fill(false)
	var faces: Array[Dictionary] = []
	var next_low := 1
	for i in raw_faces.size():
		if used[i]:
			continue
		used[i] = true
		var n_a: Vector3 = raw_faces[i]["normal"]
		var opp_idx := -1
		var best_dot := 1.0
		for j in range(i + 1, raw_faces.size()):
			if used[j]:
				continue
			var d := n_a.dot(raw_faces[j]["normal"] as Vector3)
			if d < best_dot:
				best_dot = d
				opp_idx = j
		var fa: Dictionary = raw_faces[i]
		fa["value"] = next_low
		faces.append(fa)
		if opp_idx >= 0:
			used[opp_idx] = true
			var fb: Dictionary = raw_faces[opp_idx]
			fb["value"] = 21 - next_low
			faces.append(fb)
		next_low += 1
	return faces


## Assembles flat-shaded `ArrayMesh` with per-face gouache shading variation and atlas UVs.
static func _assemble_mesh(faces: Array[Dictionary]) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for f_idx in faces.size():
		var f: Dictionary = faces[f_idx]
		var poly: Array[Vector3] = f["verts"]
		var n: Vector3 = (f["normal"] as Vector3).normalized()
		var val := int(f["value"])
		var uv_box := _atlas_uv_rect(val)
		var up_hint: Vector3 = f.get("up_hint", Vector3.ZERO)
		var uvs := _project_face_uvs(poly, n, uv_box, up_hint)
		# Subtle per-facet gouache brush variation so every bevel reads crisply.
		var shade := 0.94 + 0.08 * float((f_idx * 7) % 5) / 4.0
		var col := Color(shade, shade * 0.995, shade * 0.98, 1.0)
		for k in range(1, poly.size() - 1):
			st.set_normal(n)
			st.set_color(col)
			st.set_uv(uvs[0])
			st.add_vertex(poly[0])
			st.set_normal(n)
			st.set_color(col)
			st.set_uv(uvs[k])
			st.add_vertex(poly[k])
			st.set_normal(n)
			st.set_color(col)
			st.set_uv(uvs[k + 1])
			st.add_vertex(poly[k + 1])
	return st.commit()


static func _select_coplanar_ring(
	verts: Array[Vector3], normal: Vector3, count: int
) -> Array[Vector3]:
	var scored: Array[Dictionary] = []
	for v in verts:
		scored.append({"v": v, "d": v.dot(normal)})
	scored.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool: return float(a["d"]) > float(b["d"])
	)
	var picked: Array[Vector3] = []
	var centroid := Vector3.ZERO
	for i in mini(count, scored.size()):
		var pt: Vector3 = scored[i]["v"]
		picked.append(pt)
		centroid += pt
	centroid /= float(maxi(picked.size(), 1))
	var ref := Vector3.UP if absf(normal.y) < 0.9 else Vector3.RIGHT
	var tangent := ref.cross(normal).normalized()
	var bitangent := normal.cross(tangent).normalized()
	picked.sort_custom(
		func(a: Vector3, b: Vector3) -> bool:
			var da := a - centroid
			var db := b - centroid
			return (
				atan2(da.dot(bitangent), da.dot(tangent))
				< atan2(db.dot(bitangent), db.dot(tangent))
			)
	)
	return picked


static func _ensure_outward_winding(poly: Array[Vector3], outward: Vector3) -> Array[Vector3]:
	if poly.size() < 3:
		return poly
	var n := (poly[1] - poly[0]).cross(poly[2] - poly[0])
	# Godot front-face culling expects CW winding when viewed from outside (+normal).
	if n.dot(outward) > 0.0:
		var flipped := poly.duplicate()
		flipped.reverse()
		return flipped
	return poly


static func _polygon_normal(poly: Array[Vector3], hint: Vector3) -> Vector3:
	if poly.size() < 3:
		return hint.normalized()
	var n := (poly[1] - poly[0]).cross(poly[2] - poly[0]).normalized()
	return -n if n.dot(hint) < 0.0 else n


static func _atlas_uv_rect(value: int) -> Rect2:
	var idx := clampi(value - 1, 0, ATLAS_COLS * ATLAS_ROWS - 1)
	var col := idx % ATLAS_COLS
	var row := idx / ATLAS_COLS
	var du := 1.0 / float(ATLAS_COLS)
	var dv := 1.0 / float(ATLAS_ROWS)
	var pad := 0.015
	return Rect2(
		Vector2(float(col) * du + pad * du, float(row) * dv + pad * dv),
		Vector2(du * (1.0 - 2.0 * pad), dv * (1.0 - 2.0 * pad))
	)


static func _project_face_uvs(
	poly: Array[Vector3], normal: Vector3, box: Rect2, up_hint: Vector3 = Vector3.ZERO
) -> Array[Vector2]:
	var center := Vector3.ZERO
	for v in poly:
		center += v
	center /= float(maxi(poly.size(), 1))
	var right: Vector3
	var up: Vector3
	if up_hint.length_squared() > 1e-4:
		up = (up_hint - normal * up_hint.dot(normal)).normalized()
		right = up.cross(normal).normalized()
	else:
		var ref := Vector3.UP if absf(normal.y) < 0.92 else Vector3.FORWARD
		right = ref.cross(normal).normalized()
		up = normal.cross(right).normalized()
	var max_r := 0.001
	var coords: Array[Vector2] = []
	for v in poly:
		var rel := v - center
		var p := Vector2(rel.dot(right), -rel.dot(up))
		coords.append(p)
		max_r = maxf(max_r, maxf(absf(p.x), absf(p.y)))
	var out: Array[Vector2] = []
	var box_c := box.position + box.size * 0.5
	var uv_scale := box.size * 0.44
	for p in coords:
		out.append(box_c + Vector2(p.x / max_r, p.y / max_r) * uv_scale)
	return out


static func _from_to_quat(from_dir: Vector3, to_dir: Vector3) -> Quaternion:
	var a := from_dir.normalized()
	var b := to_dir.normalized()
	var d := clampf(a.dot(b), -1.0, 1.0)
	if d > 0.99999:
		return Quaternion.IDENTITY
	if d < -0.99999:
		var ortho := Vector3.RIGHT if absf(a.x) < 0.9 else Vector3.FORWARD
		return Quaternion(a.cross(ortho).normalized(), PI)
	var axis := a.cross(b).normalized()
	return Quaternion(axis, acos(d))


# =============================================================================
# PROCEDURAL GOUACHE INK NUMERAL ATLAS (1..20)
# =============================================================================


static func _build_numeral_atlas_image() -> Image:
	var w := ATLAS_COLS * CELL_PX
	var h := ATLAS_ROWS * CELL_PX
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.98, 0.96, 0.92, 1.0))
	var ink := Color(0.18, 0.14, 0.12, 1.0)
	var rim := Color(0.85, 0.80, 0.72, 1.0)
	for n in range(1, ATLAS_COLS * ATLAS_ROWS + 1):
		var idx := n - 1
		var ox := (idx % ATLAS_COLS) * CELL_PX
		var oy := (idx / ATLAS_COLS) * CELL_PX
		# Soft painted bevel margin at each cell border.
		for px in CELL_PX:
			img.set_pixel(ox + px, oy, rim)
			img.set_pixel(ox + px, oy + CELL_PX - 1, rim)
		for py in CELL_PX:
			img.set_pixel(ox, oy + py, rim)
			img.set_pixel(ox + CELL_PX - 1, oy + py, rim)
		_draw_number(img, ox, oy, str(n), ink, n == 6 or n == 9)
	return img


static func _draw_number(
	img: Image, ox: int, oy: int, text: String, ink: Color, underline: bool
) -> void:
	var pixel_scale := 3 if text.length() == 1 else 2
	var char_w := 5 * pixel_scale
	var char_h := 7 * pixel_scale
	var gap := pixel_scale
	var total_w := text.length() * char_w + (text.length() - 1) * gap
	var start_x := ox + (CELL_PX - total_w) / 2
	var start_y := oy + (CELL_PX - char_h) / 2 - (2 if underline else 0)
	for c_i in text.length():
		var glyph: Array = DIGIT_GLYPHS.get(text[c_i], [])
		var gx := start_x + c_i * (char_w + gap)
		for row in glyph.size():
			var line := String(glyph[row])
			for col in line.length():
				if line[col] != "1":
					continue
				for dy in pixel_scale:
					for dx in pixel_scale:
						img.set_pixel(
							gx + col * pixel_scale + dx, start_y + row * pixel_scale + dy, ink
						)
	if underline:
		var uy := start_y + char_h + 3
		for ux in range(start_x, start_x + total_w):
			img.set_pixel(ux, uy, ink)
			img.set_pixel(ux, uy + 1, ink)
