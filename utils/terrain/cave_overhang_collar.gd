class_name CaveOverhangCollar
extends Node3D

## Snap-fitted procedural cave-mouth & overhang collar mesh with dual-level collision and
## non-destructive Cutaway View support.
##
## Bridges a TerraDerive kind-20 terrain hole cut into a hillside so:
## - Tokens walk cleanly INTO the cave mouth beneath the terrain plane (cave floor at `floor_y`,
##   vaulted interior headroom `arch_height`) with no invisible heightfield wall;
## - Tokens walk cleanly ON TOP of the overhang roof deck directly above the cave chamber;
## - `set_cutaway(enabled)` hides the overhang roof mesh (`roof_mesh`) visually without disabling
##   collision or mutating terrain/map data so tokens resting on the overhang roof stay grounded;
## - `resnap(doc, rebuild_collision)` re-conforms rim anchors whenever terrain adjacent to the hole
##   is sculpted (visual-only mid-stroke, full collision rebuild on stroke release).

const SHADER_PATH := "res://painter/shaders/painter_cave_rock.gdshader"
const _PAINTER_SURFACES_PATH := "res://painter/painter_surfaces.gd"
const DEFAULT_SPEC := {
	"center": Vector2(0.0, 0.0),
	"yaw": 0.0,
	"width": 4.6,
	"depth": 6.4,
	"floor_y": 0.0,
	"arch_height": 2.9,
	"roof_y": 4.3,
	"collar_overlap": 1.35,
	"tuck_depth": 0.65,
	"grid_nx": 28,
	"grid_nz": 30,
	"arch_segs": 28,
	"arch_rings": 14,
}

var spec: Dictionary = {}
## Always-visible interior mesh (walkable cave floor + flanking entrance cheek buttresses).
var visual_mesh: MeshInstance3D = null
## Overhang roof deck + upper vault ceiling + front brow fascia (hidden in Cutaway View).
var roof_mesh: MeshInstance3D = null
var collision_body: StaticBody3D = null
var collision_shape: CollisionShape3D = null
var roof_collision_body: StaticBody3D = null
var roof_collision_shape: CollisionShape3D = null
var material: ShaderMaterial = null
var cutaway: bool = false
var last_build_usec := 0


## Creates a CaveOverhangCollar fitted to `doc` with `custom_spec` merged over DEFAULT_SPEC.
static func create(doc: MapDocument, custom_spec: Dictionary = {}) -> CaveOverhangCollar:
	var node := CaveOverhangCollar.new()
	node.name = "CaveOverhangCollar"
	node.spec = merged_spec(custom_spec)
	node._init_nodes()
	node.resnap(doc)
	return node


## Returns `custom_spec` merged over DEFAULT_SPEC.
static func merged_spec(custom_spec: Dictionary = {}) -> Dictionary:
	var out := DEFAULT_SPEC.duplicate(true)
	for key in custom_spec:
		out[key] = custom_spec[key]
	return out


## Rotates local offset `(lx, lz)` around `center` by `yaw` (radians; mouth faces local +Z).
static func _local_to_world(lx: float, lz: float, c: Vector2, cy: float, sy: float) -> Vector2:
	return Vector2(c.x + lx * cy - lz * sy, c.y + lx * sy + lz * cy)


## Rotates world point `(wx, wz)` into collar local frame around `center` by `-yaw`.
static func _world_to_local(wx: float, wz: float, c: Vector2, cy: float, sy: float) -> Vector2:
	var dx := wx - c.x
	var dz := wz - c.y
	return Vector2(dx * cy + dz * sy, -dx * sy + dz * cy)


static func _rot_normal(n: Vector3, cy: float, sy: float) -> Vector3:
	return Vector3(n.x * cy - n.z * sy, n.y, n.x * sy + n.z * cy).normalized()


## World XZ bounding box of this collar including overlap margins across any yaw rotation.
static func spec_bounds(custom_spec: Dictionary = {}) -> Rect2:
	var s := merged_spec(custom_spec)
	var c: Vector2 = s["center"]
	var overlap := float(s["collar_overlap"])
	var reach := (
		Vector2(float(s["width"]) * 0.5 + overlap + 0.5, float(s["depth"]) * 0.5 + overlap + 0.5)
		. length()
	)
	return Rect2(c - Vector2(reach, reach), Vector2(reach * 2.0, reach * 2.0))


## Exact TerraCore.HOLE primitive floats [0.0, x0, z0, ...] cutting the cave mouth & chamber
## opening in the heightfield (inset inside the collar so it overlaps the rim by >= 1 m).
static func hole_polygon(custom_spec: Dictionary = {}) -> PackedFloat32Array:
	var s := merged_spec(custom_spec)
	var c: Vector2 = s["center"]
	var yaw := float(s["yaw"])
	var cy := cos(yaw)
	var sy := sin(yaw)
	var hw := float(s["width"]) * 0.5 + 0.10
	var hd := float(s["depth"]) * 0.5
	var local_pts: Array[Vector2] = [
		Vector2(-hw * 0.90, hd * 0.88),
		Vector2(hw * 0.90, hd * 0.88),
		Vector2(hw, hd * 0.35),
		Vector2(hw, -hd * 0.70),
		Vector2(hw * 0.70, -hd * 0.92),
		Vector2(-hw * 0.70, -hd * 0.92),
		Vector2(-hw, -hd * 0.70),
		Vector2(-hw, hd * 0.35),
	]
	var data := PackedFloat32Array([0.0])
	for lp in local_pts:
		var wp := _local_to_world(lp.x, lp.y, c, cy, sy)
		data.append(wp.x)
		data.append(wp.y)
	return data


## Walkable roof deck height per document sample (GroundHeightField.NO_DECK outside overhang deck)
## so GridOverlay projects crisp squares across the overhang roof.
static func deck_heights(doc: MapDocument, custom_spec: Dictionary = {}) -> PackedFloat32Array:
	var s := merged_spec(custom_spec)
	var count := doc.sample_count()
	var out := PackedFloat32Array()
	out.resize(count)
	out.fill(GroundHeightField.NO_DECK)
	var c: Vector2 = s["center"]
	var yaw := float(s["yaw"])
	var cy := cos(yaw)
	var sy := sin(yaw)
	var hw := float(s["width"]) * 0.5 + float(s["collar_overlap"]) * 0.45
	var hd := float(s["depth"]) * 0.5
	var z_front := hd * 0.25
	var z_back := -hd - float(s["collar_overlap"]) * 0.5
	var heights := TerrainMeshBuilder.collision_heights(doc)
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	for z in sz:
		for x in sx:
			var wp := doc.sample_to_world(Vector2(x, z))
			var lp := _world_to_local(wp.x, wp.y, c, cy, sy)
			if absf(lp.x) <= hw and lp.y <= z_front and lp.y >= z_back:
				var y := _roof_surface_y(lp.x, lp.y, wp.x, wp.y, doc, heights, s)
				if y > float(s["floor_y"]) + float(s["arch_height"]) + 0.3:
					out[doc.sample_index(x, z)] = y
	return out


## Non-destructively toggles Cutaway View on this collar: hides only the overhang roof mesh
## (`roof_mesh`) visually, keeping all Jolt collision shapes active so tokens on the roof deck
## stay grounded during edit settles and saves without mutating terrain data.
func set_cutaway(enabled: bool) -> void:
	cutaway = enabled
	if roof_mesh != null:
		roof_mesh.visible = not enabled


## Rebuilds the collar meshes (and optionally ConcavePolygonShape3Ds) snapped to `doc`'s live
## heights. Pass `rebuild_collision = false` mid-stroke for visual-only updates, `true` on release.
func resnap(doc: MapDocument, rebuild_collision: bool = true) -> void:
	var t0 := Time.get_ticks_usec()
	var built := build_arrays(doc, spec, rebuild_collision)

	var int_mesh := ArrayMesh.new()
	var int_arr: Array = built["interior_arrays"]
	if not (int_arr[Mesh.ARRAY_INDEX] as PackedInt32Array).is_empty():
		int_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, int_arr)
		int_mesh.surface_set_material(0, material)
	visual_mesh.mesh = int_mesh

	var rf_mesh := ArrayMesh.new()
	var rf_arr: Array = built["roof_arrays"]
	if not (rf_arr[Mesh.ARRAY_INDEX] as PackedInt32Array).is_empty():
		rf_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, rf_arr)
		rf_mesh.surface_set_material(0, material)
	roof_mesh.mesh = rf_mesh
	roof_mesh.visible = not cutaway

	if rebuild_collision:
		var int_shape := ConcavePolygonShape3D.new()
		int_shape.set_faces(built["interior_collision_faces"])
		collision_shape.shape = int_shape

		var rf_shape := ConcavePolygonShape3D.new()
		rf_shape.set_faces(built["roof_collision_faces"])
		roof_collision_shape.shape = rf_shape
		roof_collision_shape.disabled = false
	last_build_usec = Time.get_ticks_usec() - t0


## Applies linear shader tone uniforms (`rock_lit`, `rock_shd`, `floor_lit`, `floor_shd`,
## `key_lit`).
func apply_tones(tones: Dictionary) -> void:
	if material == null:
		return
	for uniform_name: Variant in tones:
		material.set_shader_parameter(StringName(uniform_name), tones[uniform_name])


## Applies linear rock colors from a PainterSheet mood so the collar matches the painted terrain.
## Loads painter/ by path so utils/ keeps zero static edges into painter/ (test_boot_graph).
func apply_sheet_tones(sheet_path: String, mood: String, elevation: float) -> void:
	if material == null:
		return
	var surfaces: Variant = load(_PAINTER_SURFACES_PATH)
	if surfaces != null and surfaces.has_method("cave_collar_tones"):
		var tones: Dictionary = surfaces.call("cave_collar_tones", sheet_path, mood, elevation)
		if not tones.is_empty():
			apply_tones(tones)


func _init_nodes() -> void:
	material = ShaderMaterial.new()
	material.shader = load(SHADER_PATH) as Shader

	visual_mesh = MeshInstance3D.new()
	visual_mesh.name = "CollarInteriorMesh"
	visual_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(visual_mesh)

	roof_mesh = MeshInstance3D.new()
	roof_mesh.name = "CollarRoofMesh"
	roof_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(roof_mesh)

	collision_body = StaticBody3D.new()
	collision_body.name = "CollarCollision"
	collision_body.collision_layer = 1
	collision_body.collision_mask = 1
	collision_body.input_ray_pickable = false
	collision_shape = CollisionShape3D.new()
	collision_shape.name = "CollarShape"
	collision_body.add_child(collision_shape)
	add_child(collision_body)

	roof_collision_body = StaticBody3D.new()
	roof_collision_body.name = "CollarRoofCollision"
	roof_collision_body.collision_layer = 1
	roof_collision_body.collision_mask = 1
	roof_collision_body.input_ray_pickable = false
	roof_collision_shape = CollisionShape3D.new()
	roof_collision_shape.name = "CollarRoofShape"
	roof_collision_body.add_child(roof_collision_shape)
	add_child(roof_collision_body)


## Appends triangle (a, b, c) with Godot front-facing winding (CW viewed from `want_dir`).
static func _add_tri_oriented(
	verts: PackedVector3Array, indices: PackedInt32Array, a: int, b: int, c: int, want_dir: Vector3
) -> void:
	var cross_v := (verts[b] - verts[a]).cross(verts[c] - verts[a])
	if cross_v.dot(want_dir) > 0.0:
		indices.append_array([a, c, b])
	else:
		indices.append_array([a, b, c])


static func _pack_arrays(
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	cols: PackedColorArray,
	indices: PackedInt32Array
) -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays


static func _faces_of(verts: PackedVector3Array, indices: PackedInt32Array) -> PackedVector3Array:
	var faces := PackedVector3Array()
	faces.resize(indices.size())
	for k in indices.size():
		faces[k] = verts[indices[k]]
	return faces


## Pure geometry builder: returns combined `"arrays"` / `"collision_faces"` plus split
## `"roof_arrays"` / `"roof_collision_faces"` and `"interior_arrays"` / `"interior_collision_faces"`
## for non-destructive Cutaway View. Pass `include_collision = false` to skip allocating
## collision face arrays on mid-stroke visual resnaps.
static func build_arrays(
	doc: MapDocument, custom_spec: Dictionary, include_collision: bool = true
) -> Dictionary:
	var s := merged_spec(custom_spec)
	var heights := TerrainMeshBuilder.collision_heights(doc)

	# Roof / overhang shell (hidden when Cutaway View is active): overhang roof deck + vaulted
	# ceiling arch + front arch brow fascia.
	var r_verts := PackedVector3Array()
	var r_norms := PackedVector3Array()
	var r_cols := PackedColorArray()
	var r_indices := PackedInt32Array()
	var front_roof_row := _append_roof_and_collar(
		doc, heights, s, r_verts, r_norms, r_cols, r_indices
	)
	var front_arch_ring := _append_cave_vault(s, r_verts, r_norms, r_cols, r_indices)
	_append_mouth_fascia(s, front_roof_row, front_arch_ring, r_verts, r_norms, r_cols, r_indices)

	# Interior / base shell (stays visible in Cutaway View): walkable cave floor + flanking
	# rocky entrance cheek buttresses sealing the hole sides.
	var i_verts := PackedVector3Array()
	var i_norms := PackedVector3Array()
	var i_cols := PackedColorArray()
	var i_indices := PackedInt32Array()
	_append_cave_floor(doc, heights, s, i_verts, i_norms, i_cols, i_indices)
	_append_entrance_cheeks(doc, heights, s, i_verts, i_norms, i_cols, i_indices)

	# Combined mesh arrays for callers reading built["arrays"] / built["collision_faces"].
	var c_verts := r_verts.duplicate()
	var c_norms := r_norms.duplicate()
	var c_cols := r_cols.duplicate()
	var c_indices := r_indices.duplicate()
	var offset := c_verts.size()
	c_verts.append_array(i_verts)
	c_norms.append_array(i_norms)
	c_cols.append_array(i_cols)
	for idx in i_indices:
		c_indices.append(idx + offset)

	var r_faces := _faces_of(r_verts, r_indices) if include_collision else PackedVector3Array()
	var i_faces := _faces_of(i_verts, i_indices) if include_collision else PackedVector3Array()
	var c_faces := PackedVector3Array()
	if include_collision:
		c_faces.append_array(r_faces)
		c_faces.append_array(i_faces)

	return {
		"arrays": _pack_arrays(c_verts, c_norms, c_cols, c_indices),
		"collision_faces": c_faces,
		"roof_arrays": _pack_arrays(r_verts, r_norms, r_cols, r_indices),
		"roof_collision_faces": r_faces,
		"interior_arrays": _pack_arrays(i_verts, i_norms, i_cols, i_indices),
		"interior_collision_faces": i_faces,
	}


## Samples doc terrain height at world (wx, wz) on the exact GroundGrid/TerrainCollision triangles.
static func _terrain_y(
	doc: MapDocument, heights: PackedFloat32Array, wx: float, wz: float
) -> float:
	var at := doc.world_to_sample(Vector2(wx, wz))
	return ScatterGenerator.triangle_height(heights, doc.samples_x(), doc.samples_z(), at)


## Deterministic low-frequency rock relief bump (meters) for organic painterly brow silhouettes.
static func _rock_bump(wx: float, wz: float) -> float:
	return (
		0.14 * sin(wx * 1.15 + wz * 0.73) * cos(wz * 0.91 - wx * 0.42)
		+ 0.06 * sin(wx * 2.6 - wz * 2.1)
	)


## Height of the overhang roof & brow surface at local (lx, lz) / world (wx, wz).
static func _roof_surface_y(
	lx: float,
	lz: float,
	wx: float,
	wz: float,
	doc: MapDocument,
	heights: PackedFloat32Array,
	s: Dictionary
) -> float:
	var hw := float(s["width"]) * 0.5
	var hd := float(s["depth"]) * 0.5
	var overlap := float(s["collar_overlap"])
	var roof_y := float(s["roof_y"])
	var floor_y := float(s["floor_y"])
	var arch_h := float(s["arch_height"])
	var th := _terrain_y(doc, heights, wx, wz)

	var dx := absf(lx) / (hw + overlap)
	var dz_back := maxf(0.0, (-hd * 0.85 - lz) / (overlap * 1.1))
	var dz_front := clampf((lz - hd * 0.15) / (hd * 0.35), 0.0, 1.0)
	var core := clampf(1.0 - maxf(dx * dx, dz_back * dz_back), 0.0, 1.0)
	core = core * core * (3.0 - 2.0 * core)

	var deck_y := maxf(th, roof_y)
	var crown_min := floor_y + arch_h + 0.55
	var brow_y := lerpf(th + 0.16, maxf(deck_y, crown_min), core)
	var lip_y := maxf(brow_y - dz_front * 0.40, floor_y + arch_h + 0.35)
	return lip_y + _rock_bump(wx, wz) * (0.35 + 0.65 * (1.0 - core))


## 1. Walkable overhang roof deck + terrain-snapped collar flange with downward beveled skirt.
static func _append_roof_and_collar(
	doc: MapDocument,
	heights: PackedFloat32Array,
	s: Dictionary,
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	cols: PackedColorArray,
	indices: PackedInt32Array
) -> PackedInt32Array:
	var c: Vector2 = s["center"]
	var yaw := float(s["yaw"])
	var cy := cos(yaw)
	var sy := sin(yaw)
	var hw := float(s["width"]) * 0.5
	var hd := float(s["depth"]) * 0.5
	var overlap := float(s["collar_overlap"])
	var tuck := float(s["tuck_depth"])
	var nx := int(s["grid_nx"])
	var nz := int(s["grid_nz"])

	var lx_min := -hw - overlap - 0.40
	var lx_max := hw + overlap + 0.40
	var lz_min := -hd - overlap - 0.40
	var lz_max := hd * 0.50

	var base := verts.size()
	var grid_y := PackedFloat32Array()
	grid_y.resize((nx + 1) * (nz + 1))

	for iz in nz + 1:
		var vz := float(iz) / float(nz)
		var lz := lerpf(lz_min, lz_max, vz)
		for ix in nx + 1:
			var vx := float(ix) / float(nx)
			var lx := lerpf(lx_min, lx_max, vx)
			var wp := _local_to_world(lx, lz, c, cy, sy)
			var y := _roof_surface_y(lx, lz, wp.x, wp.y, doc, heights, s)
			var th := _terrain_y(doc, heights, wp.x, wp.y)

			var edge_x := minf(vx, 1.0 - vx)
			var edge_back := vz
			var tuck_k := 0.0
			if ix == 0 or ix == nx or iz == 0:
				tuck_k = 1.0
			elif edge_x < 0.07 or edge_back < 0.07:
				tuck_k = 1.0 - minf(edge_x, edge_back) / 0.07
			if tuck_k > 0.0:
				y = lerpf(y, th - tuck, tuck_k * tuck_k)
			var outside_mouth := clampf((absf(lx) - hw * 0.96) / (overlap + 0.40), 0.0, 1.0)
			if iz == nz and outside_mouth > 0.05:
				y = lerpf(y, th - tuck * 0.85, outside_mouth)

			grid_y[iz * (nx + 1) + ix] = y
			verts.append(Vector3(wp.x, y, wp.y))
			norms.append(Vector3.UP)
			cols.append(Color(0.0, 0.0, 0.0, 1.0))

	var step_x := (lx_max - lx_min) / float(nx)
	var step_z := (lz_max - lz_min) / float(nz)
	for iz in nz + 1:
		for ix in nx + 1:
			var xa := maxi(ix - 1, 0)
			var xb := mini(ix + 1, nx)
			var za := maxi(iz - 1, 0)
			var zb := mini(iz + 1, nz)
			var ddx := (
				(grid_y[iz * (nx + 1) + xb] - grid_y[iz * (nx + 1) + xa])
				/ (float(xb - xa) * step_x)
			)
			var ddz := (
				(grid_y[zb * (nx + 1) + ix] - grid_y[za * (nx + 1) + ix])
				/ (float(zb - za) * step_z)
			)
			norms[base + iz * (nx + 1) + ix] = _rot_normal(Vector3(-ddx, 1.0, -ddz), cy, sy)

	for iz in nz:
		for ix in nx:
			var a := base + iz * (nx + 1) + ix
			var b := a + 1
			var c_idx := a + (nx + 1)
			var d := c_idx + 1
			_add_tri_oriented(verts, indices, a, b, c_idx, Vector3.UP)
			_add_tri_oriented(verts, indices, b, d, c_idx, Vector3.UP)

	var front_row := PackedInt32Array()
	for ix in nx + 1:
		front_row.append(base + nz * (nx + 1) + ix)
	return front_row


## 2. Interior vaulted cave arch ceiling + closed rocky back wall (inward-facing normals).
static func _append_cave_vault(
	s: Dictionary,
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	cols: PackedColorArray,
	indices: PackedInt32Array
) -> PackedInt32Array:
	var c: Vector2 = s["center"]
	var yaw := float(s["yaw"])
	var cy := cos(yaw)
	var sy := sin(yaw)
	var hw := float(s["width"]) * 0.5
	var hd := float(s["depth"]) * 0.5
	var floor_y := float(s["floor_y"])
	var arch_h := float(s["arch_height"])
	var segs := int(s["arch_segs"])
	var rings := int(s["arch_rings"])
	var lz_front := hd * 0.50
	var lz_back := -hd * 0.96

	var base := verts.size()
	for ir in rings + 1:
		var t_z := float(ir) / float(rings)
		var lz := lerpf(lz_front, lz_back, t_z)
		var pinch := 1.0 - 0.12 * t_z * t_z
		var ao := clampf(t_z * 0.95 + 0.18, 0.0, 1.0)
		for iseg in segs + 1:
			var theta := PI * (1.0 - float(iseg) / float(segs))
			var lx := cos(theta) * hw * pinch
			var ly := sin(theta) * arch_h
			var wp := _local_to_world(lx, lz, c, cy, sy)
			var bump := _rock_bump(wp.x, wp.y) * (0.42 * sin(theta))
			var py := floor_y - 0.25 if (iseg == 0 or iseg == segs) else floor_y + ly + bump
			var inward := _rot_normal(
				Vector3(-cos(theta), -sin(theta) * (hw / maxf(arch_h, 0.1)), 0.0), cy, sy
			)
			verts.append(Vector3(wp.x, py, wp.y))
			norms.append(inward)
			cols.append(Color(ao, 0.0, 0.0, 1.0))

	for ir in rings:
		for iseg in segs:
			var a := base + ir * (segs + 1) + iseg
			var b := a + 1
			var c_idx := a + (segs + 1)
			var d := c_idx + 1
			var want := (norms[a] + norms[b] + norms[c_idx] + norms[d]).normalized()
			_add_tri_oriented(verts, indices, a, b, c_idx, want)
			_add_tri_oriented(verts, indices, b, d, c_idx, want)

	var fwd_w := _rot_normal(Vector3(0.0, 0.0, 1.0), cy, sy)
	var back_wp := _local_to_world(0.0, lz_back - 0.15, c, cy, sy)
	var back_center := verts.size()
	verts.append(Vector3(back_wp.x, floor_y + arch_h * 0.45, back_wp.y))
	norms.append(fwd_w)
	cols.append(Color(1.0, 0.0, 0.0, 1.0))
	var back_ring := base + rings * (segs + 1)
	for iseg in segs:
		_add_tri_oriented(
			verts, indices, back_center, back_ring + iseg, back_ring + iseg + 1, fwd_w
		)
	_add_tri_oriented(verts, indices, back_center, back_ring + segs, back_ring, fwd_w)

	var front_ring := PackedInt32Array()
	for iseg in segs + 1:
		front_ring.append(base + iseg)
	return front_ring


## 3. Watertight front arch fascia connecting front roof-row to front cave-vault arch vertices.
static func _append_mouth_fascia(
	s: Dictionary,
	front_roof_row: PackedInt32Array,
	front_arch_ring: PackedInt32Array,
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	cols: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var yaw := float(s["yaw"])
	var cy := cos(yaw)
	var sy := sin(yaw)
	var tuck := float(s["tuck_depth"])
	var floor_y := float(s["floor_y"])
	var fwd_w := _rot_normal(Vector3(0.0, 0.1, 1.0), cy, sy)
	var n_arch := _rot_normal(Vector3(0.0, 0.12, 1.0), cy, sy)
	var n_roof := _rot_normal(Vector3(0.0, 0.25, 0.97), cy, sy)
	var n_end := _rot_normal(Vector3(0.0, 0.0, 1.0), cy, sy)

	var n_steps := mini(front_roof_row.size(), front_arch_ring.size()) - 1
	var fascia_base := verts.size()
	for k in n_steps + 1:
		var r_idx := int(roundi(float(k) * float(front_roof_row.size() - 1) / float(n_steps)))
		var a_idx := int(roundi(float(k) * float(front_arch_ring.size() - 1) / float(n_steps)))
		verts.append(verts[front_arch_ring[a_idx]])
		norms.append(n_arch)
		cols.append(Color(0.20, 0.0, 0.0, 1.0))
		verts.append(verts[front_roof_row[r_idx]])
		norms.append(n_roof)
		cols.append(Color(0.0, 0.0, 0.0, 1.0))

	for k in n_steps:
		var i0 := fascia_base + k * 2
		var o0 := i0 + 1
		var i1 := i0 + 2
		var o1 := i0 + 3
		_add_tri_oriented(verts, indices, i0, o0, i1, fwd_w)
		_add_tri_oriented(verts, indices, o0, o1, i1, fwd_w)

	var left_roof := verts[front_roof_row[0]]
	var left_arch := verts[front_arch_ring[0]]
	var right_roof := verts[front_roof_row[front_roof_row.size() - 1]]
	var right_arch := verts[front_arch_ring[front_arch_ring.size() - 1]]
	for end_pair in [[left_arch, left_roof], [right_arch, right_roof]]:
		var pa: Vector3 = end_pair[0]
		var pr: Vector3 = end_pair[1]
		var eb := verts.size()
		verts.append(pa)
		norms.append(n_end)
		cols.append(Color(0.1, 0.0, 0.0, 1.0))
		verts.append(pr)
		norms.append(n_end)
		cols.append(Color(0.0, 0.0, 0.0, 1.0))
		verts.append(Vector3(pr.x, floor_y - tuck - 0.3, pr.z))
		norms.append(n_end)
		cols.append(Color(0.0, 0.0, 0.0, 1.0))
		_add_tri_oriented(verts, indices, eb, eb + 1, eb + 2, n_end)


## 4. Walkable cave interior floor slab spanning cleanly over the hole and diving below intact
## entrance terrain (always visible in both normal and Cutaway View).
static func _append_cave_floor(
	doc: MapDocument,
	heights: PackedFloat32Array,
	s: Dictionary,
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	cols: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var c: Vector2 = s["center"]
	var yaw := float(s["yaw"])
	var cy := cos(yaw)
	var sy := sin(yaw)
	var hw := float(s["width"]) * 0.5 + 0.85
	var hd := float(s["depth"]) * 0.5
	var floor_y := float(s["floor_y"])
	var lz_back := -hd - 0.45
	var lz_hole_front := hd * 0.94
	var lz_apron_end := hd + 0.90
	var nx := 14
	var nz := 18
	var base := verts.size()

	for iz in nz + 1:
		var vz := float(iz) / float(nz)
		var lz := lerpf(lz_back, lz_apron_end, vz)
		var ao := clampf((1.0 - vz) * 0.92, 0.0, 0.92)
		for ix in nx + 1:
			var vx := float(ix) / float(nx)
			var lx := lerpf(-hw, hw, vx)
			var wp := _local_to_world(lx, lz, c, cy, sy)
			var y := floor_y
			if lz > lz_hole_front:
				var k := clampf(
					(lz - lz_hole_front) / maxf(lz_apron_end - lz_hole_front, 0.01), 0.0, 1.0
				)
				var th := _terrain_y(doc, heights, wp.x, wp.y)
				y = lerpf(floor_y + 0.008, th - 0.28, k * k)
			verts.append(Vector3(wp.x, y, wp.y))
			norms.append(Vector3.UP)
			cols.append(Color(ao, 1.0, 0.0, 1.0))

	for iz in nz:
		for ix in nx:
			var a := base + iz * (nx + 1) + ix
			var b := a + 1
			var c_idx := a + (nx + 1)
			var d := c_idx + 1
			_add_tri_oriented(verts, indices, a, b, c_idx, Vector3.UP)
			_add_tri_oriented(verts, indices, b, d, c_idx, Vector3.UP)


## 5. Solid rocky entrance cheek buttresses sealing the hole sides into intact ground.
static func _append_entrance_cheeks(
	doc: MapDocument,
	heights: PackedFloat32Array,
	s: Dictionary,
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	cols: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var c: Vector2 = s["center"]
	var yaw := float(s["yaw"])
	var cy := cos(yaw)
	var sy := sin(yaw)
	var hw := float(s["width"]) * 0.5
	var hd := float(s["depth"]) * 0.5
	var overlap := float(s["collar_overlap"])
	var tuck := float(s["tuck_depth"])
	var floor_y := float(s["floor_y"])
	var arch_h := float(s["arch_height"])
	var lz_front := hd * 0.50
	var fwd_w := _rot_normal(Vector3(0.0, 0.0, 1.0), cy, sy)
	var back_w := _rot_normal(Vector3(0.0, 0.0, -1.0), cy, sy)

	for side: float in [-1.0, 1.0]:
		var cheek_base := verts.size()
		var steps := 12
		var lz_start := lz_front - 0.35
		var lz_end := hd + overlap * 0.85
		var n_in := _rot_normal(Vector3(-side, 0.25, 0.15), cy, sy)
		var n_top := _rot_normal(Vector3(side * 0.2, 0.95, 0.15), cy, sy)
		var n_out := _rot_normal(Vector3(side, 0.25, 0.15), cy, sy)
		var want_in := _rot_normal(Vector3(-side, 0.35, 0.0), cy, sy)
		var want_out := _rot_normal(Vector3(side, 0.45, 0.0), cy, sy)
		for k in steps + 1:
			var t := float(k) / float(steps)
			var lz := lerpf(lz_start, lz_end, t)
			var lx_in := side * (hw - 0.08 + 0.12 * t)
			var lx_out := side * (hw + overlap + 0.40)
			var wp_in := _local_to_world(lx_in, lz, c, cy, sy)
			var wp_mid := _local_to_world(lerpf(lx_in, lx_out, 0.42), lz, c, cy, sy)
			var wp_out := _local_to_world(lx_out, lz, c, cy, sy)
			var th_in := _terrain_y(doc, heights, wp_in.x, wp_in.y)
			var th_out := _terrain_y(doc, heights, wp_out.x, wp_out.y)
			var crest_h := lerpf(
				maxf(th_in + 0.42, floor_y + arch_h * 0.72), th_in - tuck * 0.45, t * t
			)
			if k == steps:
				crest_h = minf(crest_h, th_in - tuck * 0.65)
			verts.append(Vector3(wp_in.x, floor_y - 0.35, wp_in.y))
			norms.append(n_in)
			cols.append(Color(0.18 * (1.0 - t), 0.0, 0.0, 1.0))
			verts.append(Vector3(wp_mid.x, crest_h + _rock_bump(wp_in.x, wp_in.y) * 0.35, wp_mid.y))
			norms.append(n_top)
			cols.append(Color(0.0, 0.0, 0.0, 1.0))
			verts.append(Vector3(wp_out.x, th_out - tuck - 0.15, wp_out.y))
			norms.append(n_out)
			cols.append(Color(0.0, 0.0, 0.0, 1.0))

		for k in steps:
			var r0 := cheek_base + k * 3
			var r1 := r0 + 3
			_add_tri_oriented(verts, indices, r0, r1, r0 + 1, want_in)
			_add_tri_oriented(verts, indices, r1, r1 + 1, r0 + 1, want_in)
			_add_tri_oriented(verts, indices, r0 + 1, r1 + 1, r0 + 2, want_out)
			_add_tri_oriented(verts, indices, r1 + 1, r1 + 2, r0 + 2, want_out)
		var front_r := cheek_base + steps * 3
		_add_tri_oriented(verts, indices, front_r, front_r + 1, front_r + 2, fwd_w)
		_add_tri_oriented(verts, indices, cheek_base, cheek_base + 1, cheek_base + 2, back_w)
