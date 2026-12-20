class_name CaveOverhangCollar
extends Node3D

## Snap-fitted procedural cave-mouth & overhang collar mesh with dual-level collision.
##
## Bridges a TerraDerive kind-20 terrain hole cut into a hillside so:
## - Tokens walk cleanly INTO the cave mouth beneath the terrain plane (cave floor at `floor_y`,
##   vaulted interior headroom `arch_height`) with no invisible heightfield wall;
## - Tokens walk cleanly ON TOP of the overhang roof deck directly above the cave chamber;
## - Every triangle is explicitly outward-oriented (watertight front arch fascia connecting the
##   exact front roof-row vertices to the inner vault arch, plus extended flanking cheek buttresses
##   tucked steeply below intact terrain), guaranteeing zero seam cracks and zero Z-fighting across
##   all 16 yaws and home / 2x zooms;
## - `resnap(doc, rebuild_collision)` re-conforms rim anchors whenever terrain adjacent to the hole
##   is sculpted (visual-only mid-stroke, full collision rebuild on stroke release).

const SHADER_PATH := "res://painter/shaders/painter_cave_rock.gdshader"
const _PAINTER_SURFACES_PATH := "res://painter/painter_surfaces.gd"
const DEFAULT_SPEC := {
	"center": Vector2(0.0, 0.0),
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
var visual_mesh: MeshInstance3D = null
var collision_body: StaticBody3D = null
var collision_shape: CollisionShape3D = null
var material: ShaderMaterial = null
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


## Exact TerraCore.HOLE primitive floats [0.0, x0, z0, ...] cutting the cave mouth & chamber
## opening in the heightfield (inset inside the collar so it overlaps the rim by >= 1 m).
static func hole_polygon(custom_spec: Dictionary = {}) -> PackedFloat32Array:
	var s := merged_spec(custom_spec)
	var c: Vector2 = s["center"]
	var hw := float(s["width"]) * 0.5 + 0.10
	var hd := float(s["depth"]) * 0.5
	var pts: Array[Vector2] = [
		Vector2(c.x - hw * 0.90, c.y + hd * 0.88),
		Vector2(c.x + hw * 0.90, c.y + hd * 0.88),
		Vector2(c.x + hw, c.y + hd * 0.35),
		Vector2(c.x + hw, c.y - hd * 0.70),
		Vector2(c.x + hw * 0.70, c.y - hd * 0.92),
		Vector2(c.x - hw * 0.70, c.y - hd * 0.92),
		Vector2(c.x - hw, c.y - hd * 0.70),
		Vector2(c.x - hw, c.y + hd * 0.35),
	]
	var data := PackedFloat32Array([0.0])
	for p in pts:
		data.append(p.x)
		data.append(p.y)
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
	var hw := float(s["width"]) * 0.5 + float(s["collar_overlap"]) * 0.45
	var hd := float(s["depth"]) * 0.5
	var z_front := c.y + hd * 0.25
	var z_back := c.y - hd - float(s["collar_overlap"]) * 0.5
	var heights := TerrainMeshBuilder.collision_heights(doc)
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	for z in sz:
		for x in sx:
			var wp := doc.sample_to_world(Vector2(x, z))
			if absf(wp.x - c.x) <= hw and wp.y <= z_front and wp.y >= z_back:
				var y := _roof_surface_y(wp.x, wp.y, doc, heights, s)
				if y > float(s["floor_y"]) + float(s["arch_height"]) + 0.3:
					out[doc.sample_index(x, z)] = y
	return out


## Rebuilds the collar mesh (and optionally ConcavePolygonShape3D) snapped to `doc`'s live heights.
## Pass `rebuild_collision = false` mid-stroke for visual-only updates, and `true` on release.
func resnap(doc: MapDocument, rebuild_collision: bool = true) -> void:
	var t0 := Time.get_ticks_usec()
	var built := build_arrays(doc, spec, rebuild_collision)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, built["arrays"])
	mesh.surface_set_material(0, material)
	visual_mesh.mesh = mesh

	if rebuild_collision:
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(built["collision_faces"])
		collision_shape.shape = shape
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
	visual_mesh.name = "CollarMesh"
	visual_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(visual_mesh)

	collision_body = StaticBody3D.new()
	collision_body.name = "CollarCollision"
	collision_body.collision_layer = 1
	collision_body.collision_mask = 1
	collision_body.input_ray_pickable = false
	collision_shape = CollisionShape3D.new()
	collision_shape.name = "CollarShape"
	collision_body.add_child(collision_shape)
	add_child(collision_body)


## Appends triangle (a, b, c) with Godot front-facing winding (CW viewed from `want_dir`).
static func _add_tri_oriented(
	verts: PackedVector3Array, indices: PackedInt32Array, a: int, b: int, c: int, want_dir: Vector3
) -> void:
	var cross_v := (verts[b] - verts[a]).cross(verts[c] - verts[a])
	if cross_v.dot(want_dir) > 0.0:
		indices.append_array([a, c, b])
	else:
		indices.append_array([a, b, c])


## Pure geometry builder: returns {"arrays": Mesh arrays, "collision_faces": PackedVector3Array}.
## Pass `include_collision = false` to skip allocating `collision_faces` on visual-only updates.
static func build_arrays(
	doc: MapDocument, custom_spec: Dictionary, include_collision: bool = true
) -> Dictionary:
	var s := merged_spec(custom_spec)
	var heights := TerrainMeshBuilder.collision_heights(doc)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var indices := PackedInt32Array()

	var front_roof_row := _append_roof_and_collar(doc, heights, s, verts, norms, cols, indices)
	var front_arch_ring := _append_cave_vault(s, verts, norms, cols, indices)
	_append_cave_floor(doc, heights, s, verts, norms, cols, indices)
	_append_mouth_arch_frame(
		doc, heights, s, front_roof_row, front_arch_ring, verts, norms, cols, indices
	)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = indices

	var faces := PackedVector3Array()
	if include_collision:
		faces.resize(indices.size())
		for k in indices.size():
			faces[k] = verts[indices[k]]

	return {"arrays": arrays, "collision_faces": faces}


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


## Height of the overhang roof & brow surface at (wx, wz) before perimeter skirt tuck.
static func _roof_surface_y(
	wx: float, wz: float, doc: MapDocument, heights: PackedFloat32Array, s: Dictionary
) -> float:
	var c: Vector2 = s["center"]
	var hw := float(s["width"]) * 0.5
	var hd := float(s["depth"]) * 0.5
	var overlap := float(s["collar_overlap"])
	var roof_y := float(s["roof_y"])
	var floor_y := float(s["floor_y"])
	var arch_h := float(s["arch_height"])
	var th := _terrain_y(doc, heights, wx, wz)

	var dx := absf(wx - c.x) / (hw + overlap)
	var dz_back := maxf(0.0, (c.y - hd * 0.85 - wz) / (overlap * 1.1))
	var dz_front := clampf((wz - (c.y + hd * 0.15)) / (hd * 0.35), 0.0, 1.0)
	var core := clampf(1.0 - maxf(dx * dx, dz_back * dz_back), 0.0, 1.0)
	core = core * core * (3.0 - 2.0 * core)

	var deck_y := maxf(th, roof_y)
	var crown_min := floor_y + arch_h + 0.55
	var brow_y := lerpf(th + 0.16, maxf(deck_y, crown_min), core)
	var lip_y := maxf(brow_y - dz_front * 0.40, floor_y + arch_h + 0.35)
	return lip_y + _rock_bump(wx, wz) * (0.35 + 0.65 * (1.0 - core))


## 1. Walkable overhang roof deck + terrain-snapped collar flange with downward beveled skirt.
## Returns the PackedInt32Array of vertex indices along the front brow row (`iz == nz`).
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
	var hw := float(s["width"]) * 0.5
	var hd := float(s["depth"]) * 0.5
	var overlap := float(s["collar_overlap"])
	var tuck := float(s["tuck_depth"])
	var nx := int(s["grid_nx"])
	var nz := int(s["grid_nz"])

	var x_min := c.x - hw - overlap - 0.40
	var x_max := c.x + hw + overlap + 0.40
	var z_min := c.y - hd - overlap - 0.40
	var z_max := c.y + hd * 0.50

	var base := verts.size()
	var grid_y := PackedFloat32Array()
	grid_y.resize((nx + 1) * (nz + 1))

	for iz in nz + 1:
		var vz := float(iz) / float(nz)
		var wz := lerpf(z_min, z_max, vz)
		for ix in nx + 1:
			var vx := float(ix) / float(nx)
			var wx := lerpf(x_min, x_max, vx)
			var y := _roof_surface_y(wx, wz, doc, heights, s)
			var th := _terrain_y(doc, heights, wx, wz)

			# Steep non-coplanar downward skirt tuck around left, right, and back perimeter.
			var edge_x := minf(vx, 1.0 - vx)
			var edge_back := vz
			var tuck_k := 0.0
			if ix == 0 or ix == nx or iz == 0:
				tuck_k = 1.0
			elif edge_x < 0.07 or edge_back < 0.07:
				tuck_k = 1.0 - minf(edge_x, edge_back) / 0.07
			if tuck_k > 0.0:
				y = lerpf(y, th - tuck, tuck_k * tuck_k)
			var outside_mouth := clampf((absf(wx - c.x) - hw * 0.96) / (overlap + 0.40), 0.0, 1.0)
			if iz == nz and outside_mouth > 0.05:
				y = lerpf(y, th - tuck * 0.85, outside_mouth)

			grid_y[iz * (nx + 1) + ix] = y
			verts.append(Vector3(wx, y, wz))
			norms.append(Vector3.UP)
			cols.append(Color(0.0, 0.0, 0.0, 1.0))

	var step_x := (x_max - x_min) / float(nx)
	var step_z := (z_max - z_min) / float(nz)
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
			norms[base + iz * (nx + 1) + ix] = Vector3(-ddx, 1.0, -ddz).normalized()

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


## 2. Interior vaulted cave arch walls + closed rocky back wall (inward-facing normals).
## Returns the front arch ring vertex indices from LEFT (-X, iseg=0) to RIGHT (+X, iseg=segs).
static func _append_cave_vault(
	s: Dictionary,
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	cols: PackedColorArray,
	indices: PackedInt32Array
) -> PackedInt32Array:
	var c: Vector2 = s["center"]
	var hw := float(s["width"]) * 0.5
	var hd := float(s["depth"]) * 0.5
	var floor_y := float(s["floor_y"])
	var arch_h := float(s["arch_height"])
	var segs := int(s["arch_segs"])
	var rings := int(s["arch_rings"])
	var z_front := c.y + hd * 0.50
	var z_back := c.y - hd * 0.96

	var base := verts.size()
	for ir in rings + 1:
		var t_z := float(ir) / float(rings)
		var wz := lerpf(z_front, z_back, t_z)
		var pinch := 1.0 - 0.12 * t_z * t_z
		var ao := clampf(t_z * 0.95 + 0.18, 0.0, 1.0)
		for iseg in segs + 1:
			# Angle PI (-X left base) -> 0 (+X right base) so index order matches roof left->right.
			var theta := PI * (1.0 - float(iseg) / float(segs))
			var local_x := cos(theta) * hw * pinch
			var local_y := sin(theta) * arch_h
			var bump := _rock_bump(c.x + local_x, wz) * (0.42 * sin(theta))
			var px := c.x + local_x
			var py := floor_y - 0.25 if (iseg == 0 or iseg == segs) else floor_y + local_y + bump
			var inward := (
				Vector3(-cos(theta), -sin(theta) * (hw / maxf(arch_h, 0.1)), 0.0).normalized()
			)
			verts.append(Vector3(px, py, wz))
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

	# Closed back wall facing +Z.
	var back_center := verts.size()
	verts.append(Vector3(c.x, floor_y + arch_h * 0.45, z_back - 0.15))
	norms.append(Vector3(0.0, 0.0, 1.0))
	cols.append(Color(1.0, 0.0, 0.0, 1.0))
	var back_ring := base + rings * (segs + 1)
	for iseg in segs:
		_add_tri_oriented(
			verts,
			indices,
			back_center,
			back_ring + iseg,
			back_ring + iseg + 1,
			Vector3(0.0, 0.0, 1.0)
		)
	_add_tri_oriented(
		verts, indices, back_center, back_ring + segs, back_ring, Vector3(0.0, 0.0, 1.0)
	)

	var front_ring := PackedInt32Array()
	for iseg in segs + 1:
		front_ring.append(base + iseg)
	return front_ring


## 3. Walkable cave interior floor slab spanning cleanly over the hole and diving steeply below
## the intact meadow entrance (non-coplanar lip -> zero Z-fighting).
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
	var hw := float(s["width"]) * 0.5 + 0.85
	var hd := float(s["depth"]) * 0.5
	var floor_y := float(s["floor_y"])
	var z_back := c.y - hd - 0.45
	var z_hole_front := c.y + hd * 0.94
	var z_apron_end := c.y + hd + 0.90
	var nx := 14
	var nz := 18
	var base := verts.size()

	for iz in nz + 1:
		var vz := float(iz) / float(nz)
		var wz := lerpf(z_back, z_apron_end, vz)
		var ao := clampf((1.0 - vz) * 0.92, 0.0, 0.92)
		for ix in nx + 1:
			var vx := float(ix) / float(nx)
			var wx := lerpf(c.x - hw, c.x + hw, vx)
			var y := floor_y
			# Inside the hole stay cleanly at floor_y; past the cut rim dive steeply beneath intact
			# meadow (-0.28 m) so there is zero coplanar overlap and zero Z-fighting.
			if wz > z_hole_front:
				var k := clampf(
					(wz - z_hole_front) / maxf(z_apron_end - z_hole_front, 0.01), 0.0, 1.0
				)
				var th := _terrain_y(doc, heights, wx, wz)
				y = lerpf(floor_y + 0.008, th - 0.28, k * k)
			verts.append(Vector3(wx, y, wz))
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


## 4. Watertight front arch fascia connecting the EXACT front roof-row vertices directly to the
## EXACT front cave-vault arch vertices (shared vertex positions -> mathematically zero gaps),
## plus solid flanking rocky entrance cheek buttresses sealing the hole sides into intact ground.
static func _append_mouth_arch_frame(
	doc: MapDocument,
	heights: PackedFloat32Array,
	s: Dictionary,
	front_roof_row: PackedInt32Array,
	front_arch_ring: PackedInt32Array,
	verts: PackedVector3Array,
	norms: PackedVector3Array,
	cols: PackedColorArray,
	indices: PackedInt32Array
) -> void:
	var c: Vector2 = s["center"]
	var hw := float(s["width"]) * 0.5
	var hd := float(s["depth"]) * 0.5
	var overlap := float(s["collar_overlap"])
	var tuck := float(s["tuck_depth"])
	var floor_y := float(s["floor_y"])
	var arch_h := float(s["arch_height"])
	var z_front := c.y + hd * 0.50

	# Duplicate the exact front roof row & front arch ring positions with +Z fascia normals so
	# shading is crisp AND vertices share exact coordinates (0.000 m seam gap).
	var n_steps := mini(front_roof_row.size(), front_arch_ring.size()) - 1
	var fascia_base := verts.size()
	for k in n_steps + 1:
		var r_idx := int(roundi(float(k) * float(front_roof_row.size() - 1) / float(n_steps)))
		var a_idx := int(roundi(float(k) * float(front_arch_ring.size() - 1) / float(n_steps)))
		var p_roof := verts[front_roof_row[r_idx]]
		var p_arch := verts[front_arch_ring[a_idx]]
		verts.append(p_arch)
		norms.append(Vector3(0.0, 0.12, 1.0).normalized())
		cols.append(Color(0.20, 0.0, 0.0, 1.0))
		verts.append(p_roof)
		norms.append(Vector3(0.0, 0.25, 0.97).normalized())
		cols.append(Color(0.0, 0.0, 0.0, 1.0))

	for k in n_steps:
		var i0 := fascia_base + k * 2
		var o0 := i0 + 1
		var i1 := i0 + 2
		var o1 := i0 + 3
		_add_tri_oriented(verts, indices, i0, o0, i1, Vector3(0.0, 0.1, 1.0))
		_add_tri_oriented(verts, indices, o0, o1, i1, Vector3(0.0, 0.1, 1.0))

	# Seal bottom ends of the front roof outer corners down to floor_y - tuck so nothing peeks
	# beneath the outer cheek flanges at oblique front yaws.
	var left_roof := verts[front_roof_row[0]]
	var left_arch := verts[front_arch_ring[0]]
	var right_roof := verts[front_roof_row[front_roof_row.size() - 1]]
	var right_arch := verts[front_arch_ring[front_arch_ring.size() - 1]]
	for end_pair in [[left_arch, left_roof], [right_arch, right_roof]]:
		var pa: Vector3 = end_pair[0]
		var pr: Vector3 = end_pair[1]
		var eb := verts.size()
		verts.append(pa)
		norms.append(Vector3(0.0, 0.0, 1.0))
		cols.append(Color(0.1, 0.0, 0.0, 1.0))
		verts.append(pr)
		norms.append(Vector3(0.0, 0.0, 1.0))
		cols.append(Color(0.0, 0.0, 0.0, 1.0))
		verts.append(Vector3(pr.x, floor_y - tuck - 0.3, pr.z))
		norms.append(Vector3(0.0, 0.0, 1.0))
		cols.append(Color(0.0, 0.0, 0.0, 1.0))
		_add_tri_oriented(verts, indices, eb, eb + 1, eb + 2, Vector3(0.0, 0.0, 1.0))

	# Left and right solid rocky entrance cheek buttresses extending from slightly BEHIND z_front
	# forward past the entire hole entrance, sealing the side cut edges down below both cave floor
	# and intact outer hillside.
	for side: float in [-1.0, 1.0]:
		var cheek_base := verts.size()
		var steps := 12
		var z_start := z_front - 0.35
		var z_end := c.y + hd + overlap * 0.85
		for k in steps + 1:
			var t := float(k) / float(steps)
			var wz := lerpf(z_start, z_end, t)
			var x_in := c.x + side * (hw - 0.08 + 0.12 * t)
			var x_out := c.x + side * (hw + overlap + 0.40)
			var th_in := _terrain_y(doc, heights, x_in, wz)
			var th_out := _terrain_y(doc, heights, x_out, wz)
			var crest_h := lerpf(
				maxf(th_in + 0.42, floor_y + arch_h * 0.72), th_in - tuck * 0.45, t * t
			)
			if k == steps:
				crest_h = minf(crest_h, th_in - tuck * 0.65)
			var foot_in := floor_y - 0.35
			var foot_out := th_out - tuck - 0.15
			verts.append(Vector3(x_in, foot_in, wz))
			norms.append(Vector3(-side, 0.25, 0.15).normalized())
			cols.append(Color(0.18 * (1.0 - t), 0.0, 0.0, 1.0))
			verts.append(
				Vector3(lerpf(x_in, x_out, 0.42), crest_h + _rock_bump(x_in, wz) * 0.35, wz)
			)
			norms.append(Vector3(side * 0.2, 0.95, 0.15).normalized())
			cols.append(Color(0.0, 0.0, 0.0, 1.0))
			verts.append(Vector3(x_out, foot_out, wz))
			norms.append(Vector3(side, 0.25, 0.15).normalized())
			cols.append(Color(0.0, 0.0, 0.0, 1.0))

		for k in steps:
			var r0 := cheek_base + k * 3
			var r1 := r0 + 3
			var inward_n := Vector3(-side, 0.35, 0.0).normalized()
			var outward_n := Vector3(side, 0.45, 0.0).normalized()
			_add_tri_oriented(verts, indices, r0, r1, r0 + 1, inward_n)
			_add_tri_oriented(verts, indices, r1, r1 + 1, r0 + 1, inward_n)
			_add_tri_oriented(verts, indices, r0 + 1, r1 + 1, r0 + 2, outward_n)
			_add_tri_oriented(verts, indices, r1 + 1, r1 + 2, r0 + 2, outward_n)
		# Cap the back and front triangular ends of each cheek buttress.
		var front_r := cheek_base + steps * 3
		_add_tri_oriented(verts, indices, front_r, front_r + 1, front_r + 2, Vector3(0.0, 0.0, 1.0))
		_add_tri_oriented(
			verts, indices, cheek_base, cheek_base + 1, cheek_base + 2, Vector3(0.0, 0.0, -1.0)
		)
