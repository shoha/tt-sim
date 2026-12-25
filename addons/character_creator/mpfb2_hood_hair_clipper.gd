class_name Mpfb2HoodHairClipper
extends RefCounted

## Geometric under-hood front-hair clipper (`hair_mode: "hood_front"`).
##
## Preserves a character's actual bangs, forehead fringe, cheek-framing locks, and front
## chest-draping braids inside a hood's front face opening while culling back/side/crown
## hair triangles and smoothly tucking border vertices ~4-6 mm inward beneath the cowl lip.
##
## Runs with +0 extra draw calls and zero duplicate hair GLBs across:
##   1. Baked board tokens (`Mpfb2MeshOptimizer.merge_baked_garments()` -> `clip_surface_arrays`)
##   2. Live Character Creator preview (`CharacterAssembler.apply_recipe()` -> `clip_live_mesh`
##      preserving all 50 blendshapes on kept vertices!)

const MODE_HOOD_FRONT := "hood_front"
const DEFAULT_FRAME: Dictionary = {
	"top_y": 1.6848,
	"front_z": 0.1796,
	"w_scale": 0.915,
	"core_y": 1.5448,
	"core_z": 0.0476,
}


## Returns true when `manifest` declares `hair_mode == "hood_front"`.
static func is_hood_front_manifest(manifest: Dictionary) -> bool:
	return String(manifest.get("hair_mode", "")).strip_edges().to_lower() == MODE_HOOD_FRONT


## Computes the hood's front-opening containment frame directly from the hood's own 3D vertices
## in Godot Y-up bind space (+Z front, +Y up). Works automatically across all body morphs
## (Stout Dwarf, Elven Archmage, Heavy, Slender, Tall, Short) and any hooded garment.
static func compute_hood_frame_from_verts(hood_verts: PackedVector3Array) -> Dictionary:
	if hood_verts.is_empty():
		return DEFAULT_FRAME.duplicate()

	var htop := -1.0e9
	for v in hood_verts:
		if v.y > htop:
			htop = v.y

	var hfront := -1.0e9
	var brow_y_lo := htop - 0.105
	var brow_y_hi := htop - 0.030
	for v in hood_verts:
		if v.y >= brow_y_lo and v.y <= brow_y_hi and v.z > hfront:
			hfront = v.z
	if hfront < -1.0e8:
		for v in hood_verts:
			if v.z > hfront:
				hfront = v.z

	var hwidth := 0.0
	var cheek_y_lo := htop - 0.175
	var cheek_y_hi := htop - 0.090
	var cheek_z_lo := hfront - 0.100
	for v in hood_verts:
		if v.y >= cheek_y_lo and v.y <= cheek_y_hi and v.z >= cheek_z_lo:
			var ax := absf(v.x)
			if ax > hwidth:
				hwidth = ax
	if hwidth < 0.05:
		hwidth = 0.120

	var w_scale := clampf(hwidth / 0.126, 0.75, 1.35)
	return {
		"top_y": htop,
		"front_z": hfront,
		"w_scale": w_scale,
		"core_y": htop - 0.140,
		"core_z": hfront - 0.132,
	}


## Extracts a hood frame from a garment item dictionary inside `merge_baked_garments()`
## (supports both CPU `baked_surfaces` and `baked_meshes` paths).
static func compute_hood_frame_from_item(hood_item: Dictionary) -> Dictionary:
	var all_verts := PackedVector3Array()
	var baked_surfaces: Array = hood_item.get("baked_surfaces", [])
	if not baked_surfaces.is_empty():
		for surf_list_v in baked_surfaces:
			for arr_v in surf_list_v as Array:
				var arr := arr_v as Array
				if arr.size() > Mesh.ARRAY_VERTEX and arr[Mesh.ARRAY_VERTEX] is PackedVector3Array:
					all_verts.append_array(arr[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	else:
		for bm_v in hood_item.get("baked_meshes", []):
			var bm := bm_v as Mesh
			if bm == null:
				continue
			for s in bm.get_surface_count():
				var arr := bm.surface_get_arrays(s)
				if arr.size() > Mesh.ARRAY_VERTEX and arr[Mesh.ARRAY_VERTEX] is PackedVector3Array:
					all_verts.append_array(arr[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	return compute_hood_frame_from_verts(all_verts)


## Extracts a neutral rest-space hood frame from a cached garment template dictionary.
static func compute_hood_frame_from_template(hood_tpl: Dictionary) -> Dictionary:
	if hood_tpl.is_empty():
		return DEFAULT_FRAME.duplicate()
	var all_verts := PackedVector3Array()
	for entry_v in hood_tpl.get("meshes", []):
		var entry := entry_v as Dictionary
		var m := entry.get("mesh") as Mesh
		if m != null:
			for s in m.get_surface_count():
				var arr := m.surface_get_arrays(s)
				if arr.size() > Mesh.ARRAY_VERTEX and arr[Mesh.ARRAY_VERTEX] is PackedVector3Array:
					all_verts.append_array(arr[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	return compute_hood_frame_from_verts(all_verts)


## Clips a single baked hair surface's CPU arrays (`Mesh.ARRAY_*`) to `hood_frame`,
## culling back/side/crown triangles and smoothly tucking kept cowl-rim border vertices inward.
## Returns compacted surface arrays, or an empty `Array` when all triangles are culled.
static func clip_surface_arrays(src_arr: Array, hood_frame: Dictionary) -> Array:
	if src_arr.is_empty():
		return []
	var verts_v: Variant = src_arr[Mesh.ARRAY_VERTEX]
	if not (verts_v is PackedVector3Array):
		return []
	var src_verts := verts_v as PackedVector3Array
	var vcount := src_verts.size()
	if vcount == 0:
		return []

	var src_indices := _resolve_indices(src_arr, vcount)
	var plan := _plan_clip(src_verts, src_indices, hood_frame)
	var kept_indices: PackedInt32Array = plan["kept_indices"]
	if kept_indices.is_empty():
		return []

	var old_verts: PackedInt32Array = plan["old_verts"]
	var new_indices: PackedInt32Array = plan["new_indices"]
	var tucks: PackedVector3Array = plan["tucks"]
	return _compact_clipped_arrays(src_arr, old_verts, new_indices, tucks)


## Clips a live 50-blendshape hair `Mesh` to `hood_frame` for Character Creator preview,
## preserving every blendshape delta on kept vertices while tucking cowl-lip border vertices
## smoothly inside the hood so live slider drags stay 100% locked with zero poke-through.
static func clip_live_mesh(src_mesh: Mesh, hood_frame: Dictionary) -> ArrayMesh:
	var out := ArrayMesh.new()
	if src_mesh == null or src_mesh.get_surface_count() == 0:
		return out

	var am := src_mesh as ArrayMesh
	var bs_count: int = am.get_blend_shape_count() if am != null else 0
	var bs_mode: Mesh.BlendShapeMode = (
		am.blend_shape_mode if am != null else Mesh.BLEND_SHAPE_MODE_NORMALIZED
	)
	out.blend_shape_mode = bs_mode
	for bi in bs_count:
		out.add_blend_shape(am.get_blend_shape_name(bi))

	var added_surf := 0
	for s in src_mesh.get_surface_count():
		var src_arr := src_mesh.surface_get_arrays(s)
		if src_arr.is_empty():
			continue
		var src_verts: PackedVector3Array = src_arr[Mesh.ARRAY_VERTEX]
		var vcount := src_verts.size()
		if vcount == 0:
			continue
		var src_indices := _resolve_indices(src_arr, vcount)
		var plan := _plan_clip(src_verts, src_indices, hood_frame)
		var kept_indices: PackedInt32Array = plan["kept_indices"]
		if kept_indices.is_empty():
			continue

		var old_verts: PackedInt32Array = plan["old_verts"]
		var new_indices: PackedInt32Array = plan["new_indices"]
		var tucks: PackedVector3Array = plan["tucks"]
		var dst_arr := _compact_clipped_arrays(src_arr, old_verts, new_indices, tucks)

		var flags := 0
		var b_v: Variant = dst_arr[Mesh.ARRAY_BONES]
		if b_v is PackedInt32Array and old_verts.size() > 0:
			if (b_v as PackedInt32Array).size() / old_verts.size() == 8:
				flags = Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS

		var dst_bs: Array[Array] = []
		if bs_count > 0:
			var src_bs := src_mesh.surface_get_blend_shape_arrays(s)
			var is_norm := bs_mode == Mesh.BLEND_SHAPE_MODE_NORMALIZED
			var nv := old_verts.size()
			for bi in mini(bs_count, src_bs.size()):
				var bsa: Array = src_bs[bi]
				var out_bsa: Array = []
				out_bsa.resize(Mesh.ARRAY_MAX)
				var bv_v: Variant = bsa[Mesh.ARRAY_VERTEX]
				if bv_v is PackedVector3Array and (bv_v as PackedVector3Array).size() == vcount:
					var bv := bv_v as PackedVector3Array
					var dbv := PackedVector3Array()
					dbv.resize(nv)
					for ni in nv:
						var oi := old_verts[ni]
						dbv[ni] = (bv[oi] + tucks[oi]) if is_norm else bv[oi]
					out_bsa[Mesh.ARRAY_VERTEX] = dbv
				var bn_v: Variant = (
					bsa[Mesh.ARRAY_NORMAL] if bsa.size() > Mesh.ARRAY_NORMAL else null
				)
				if bn_v is PackedVector3Array and (bn_v as PackedVector3Array).size() == vcount:
					var bn := bn_v as PackedVector3Array
					var dbn := PackedVector3Array()
					dbn.resize(nv)
					for ni in nv:
						dbn[ni] = bn[old_verts[ni]]
					out_bsa[Mesh.ARRAY_NORMAL] = dbn
				var bt_v: Variant = (
					bsa[Mesh.ARRAY_TANGENT] if bsa.size() > Mesh.ARRAY_TANGENT else null
				)
				if bt_v is PackedFloat32Array and (bt_v as PackedFloat32Array).size() == vcount * 4:
					var bt := bt_v as PackedFloat32Array
					var dbt := PackedFloat32Array()
					dbt.resize(nv * 4)
					for ni in nv:
						var o4 := old_verts[ni] * 4
						var d4 := ni * 4
						dbt[d4] = bt[o4]
						dbt[d4 + 1] = bt[o4 + 1]
						dbt[d4 + 2] = bt[o4 + 2]
						dbt[d4 + 3] = bt[o4 + 3]
					out_bsa[Mesh.ARRAY_TANGENT] = dbt
				dst_bs.append(out_bsa)

		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, dst_arr, dst_bs, {}, flags)
		var mat := src_mesh.surface_get_material(s)
		if mat != null:
			out.surface_set_material(added_surf, mat)
		if am != null:
			var sname := am.surface_get_name(s)
			if not sname.is_empty():
				out.surface_set_name(added_surf, sname)
		added_surf += 1

	return out


static func _plan_clip(
	src_verts: PackedVector3Array, src_indices: PackedInt32Array, f: Dictionary
) -> Dictionary:
	var vcount := src_verts.size()
	var top_y := float(f.get("top_y", DEFAULT_FRAME["top_y"]))
	var front_z := float(f.get("front_z", DEFAULT_FRAME["front_z"]))
	var ws := float(f.get("w_scale", DEFAULT_FRAME["w_scale"]))
	var core_y := float(f.get("core_y", top_y - 0.140))
	var core_z := float(f.get("core_z", front_z - 0.132))
	var extra_ceil := float(f.get("extra_ceil_margin", 0.0))

	var keep_flags := PackedByteArray()
	keep_flags.resize(vcount)
	var tucks := PackedVector3Array()
	tucks.resize(vcount)

	for i in vcount:
		var v := src_verts[i]
		var ax := absf(v.x)
		var dy := v.y - top_y
		var dz := v.z - front_z

		var xn := ax / maxf(0.095 * ws, 0.04)
		var xn2 := xn * xn

		# Cull all hair below the hood's front chin/collar opening so closed-capelet hoods
		# (like hood_ranger) never show disconnected braid/lock ends poking through the chest cloth!
		var dy_floor := -0.242 + 0.014 * minf(xn2, 1.2)
		if dy < dy_floor:
			keep_flags[i] = 0
			tucks[i] = Vector3.ZERO
			continue

		# Inside the hood's front face opening (forehead bangs, fringe, cheek-framing locks).
		var depth_drop := maxf(0.0, -dz - 0.028) * 0.30
		# Smooth arched inner hood brow dome: peaks at -40 mm at center brow, curving down at temples.
		var dy_ceil := -0.040 - extra_ceil - 0.040 * xn2 - depth_drop
		var y_norm := (dy - (-0.146)) / 0.104
		var x_wall := (0.094 - 0.024 * minf(y_norm * y_norm, 1.35)) * ws
		var dz_back := -0.092 + 0.024 * minf(xn2, 1.25)

		# Generous acceptance margin so bangs reach seamlessly up under the brow lip;
		# vertices inside the margin are smoothly clamped/tucked beneath the inner hood shell.
		if dy > dy_ceil + 0.016 or ax > x_wall + 0.012 or dz < dz_back - 0.008:
			keep_flags[i] = 0
			tucks[i] = Vector3.ZERO
			continue

		keep_flags[i] = 1
		var tuck := Vector3.ZERO

		# Upper brow dome ceiling tuck & strict inner-shell clamp (zero crown poke-through!).
		var safe_ceil := dy_ceil - 0.005
		if dy > safe_ceil:
			tuck.y -= (dy - safe_ceil) + 0.002
			tuck.z -= 0.003
		elif dy > dy_ceil - 0.022:
			var t_c := smoothstep(dy_ceil - 0.022, safe_ceil, dy)
			tuck.y -= 0.0055 * t_c
			tuck.z -= 0.0025 * t_c

		# Lateral cowl rim tuck & strict inner-wall clamp (zero side poke-through!).
		var safe_x := x_wall - 0.005
		if ax > safe_x and ax > 1.0e-4:
			var sgn := 1.0 if v.x >= 0.0 else -1.0
			tuck.x -= sgn * ((ax - safe_x) + 0.002)
		elif ax > x_wall - 0.018 and ax > 1.0e-4:
			var t_x := smoothstep(x_wall - 0.018, safe_x, ax)
			var sgn := 1.0 if v.x >= 0.0 else -1.0
			tuck.x -= sgn * 0.0050 * t_x

		# Back cowl border tuck pulling fringe cleanly into the inner shadow under the cowl lip.
		if dz < dz_back + 0.018:
			var t_b := clampf(((dz_back + 0.018) - dz) / 0.026, 0.0, 1.0)
			t_b = t_b * t_b * (3.0 - 2.0 * t_b)
			var to_core := Vector3(-v.x, core_y - v.y, core_z - v.z)
			if to_core.length_squared() > 1.0e-6:
				tuck += to_core.normalized() * (0.0050 * t_b)

		# Forward cowl brow-rim tuck keeping extra-voluminous curls (hair_curly_afro,
		# hair_afro_puffs) neatly framed inside the hood opening instead of floating past front_z.
		var safe_front_z := front_z - 0.006 - 0.014 * minf(xn2, 1.2)
		if v.z + tuck.z > safe_front_z:
			var excess := (v.z + tuck.z) - safe_front_z
			tuck.z -= excess + 0.003
			if dy > -0.105:
				var brow_w := smoothstep(-0.105, -0.055, dy)
				tuck.z -= minf(excess * 1.4 + 0.010, 0.032) * brow_w
				tuck.y -= minf(excess * 0.45, 0.008) * brow_w

		tucks[i] = tuck

	# Keep triangles whose 3 vertices all pass the front-opening gate (0 stretched spike tris!).
	var kept_indices := PackedInt32Array()
	for ti in range(0, src_indices.size(), 3):
		var i0 := src_indices[ti]
		var i1 := src_indices[ti + 1]
		var i2 := src_indices[ti + 2]
		if keep_flags[i0] != 0 and keep_flags[i1] != 0 and keep_flags[i2] != 0:
			kept_indices.append(i0)
			kept_indices.append(i1)
			kept_indices.append(i2)

	if kept_indices.is_empty():
		return {
			"kept_indices": kept_indices,
			"old_verts": PackedInt32Array(),
			"new_indices": PackedInt32Array(),
			"tucks": tucks,
		}

	var remap := PackedInt32Array()
	remap.resize(vcount)
	remap.fill(-1)
	var old_verts := PackedInt32Array()
	var new_indices := PackedInt32Array()
	new_indices.resize(kept_indices.size())
	for k in kept_indices.size():
		var oi := kept_indices[k]
		var ni := remap[oi]
		if ni < 0:
			ni = old_verts.size()
			remap[oi] = ni
			old_verts.append(oi)
		new_indices[k] = ni

	return {
		"kept_indices": kept_indices,
		"old_verts": old_verts,
		"new_indices": new_indices,
		"tucks": tucks,
	}


static func _compact_clipped_arrays(
	src_arr: Array,
	old_verts: PackedInt32Array,
	new_indices: PackedInt32Array,
	tucks: PackedVector3Array
) -> Array:
	var src_verts: PackedVector3Array = src_arr[Mesh.ARRAY_VERTEX]
	var vcount := src_verts.size()
	var nv := old_verts.size()

	var dst_arr: Array = []
	dst_arr.resize(Mesh.ARRAY_MAX)

	var dst_verts := PackedVector3Array()
	dst_verts.resize(nv)
	for ni in nv:
		var oi := old_verts[ni]
		dst_verts[ni] = src_verts[oi] + tucks[oi]
	dst_arr[Mesh.ARRAY_VERTEX] = dst_verts

	var src_n_v: Variant = src_arr[Mesh.ARRAY_NORMAL]
	if src_n_v is PackedVector3Array and (src_n_v as PackedVector3Array).size() == vcount:
		var src_n := src_n_v as PackedVector3Array
		var dst_n := PackedVector3Array()
		dst_n.resize(nv)
		for ni in nv:
			dst_n[ni] = src_n[old_verts[ni]]
		dst_arr[Mesh.ARRAY_NORMAL] = dst_n

	var src_t_v: Variant = src_arr[Mesh.ARRAY_TANGENT]
	if src_t_v is PackedFloat32Array and (src_t_v as PackedFloat32Array).size() == vcount * 4:
		var src_t := src_t_v as PackedFloat32Array
		var dst_t := PackedFloat32Array()
		dst_t.resize(nv * 4)
		for ni in nv:
			var o4 := old_verts[ni] * 4
			var d4 := ni * 4
			dst_t[d4] = src_t[o4]
			dst_t[d4 + 1] = src_t[o4 + 1]
			dst_t[d4 + 2] = src_t[o4 + 2]
			dst_t[d4 + 3] = src_t[o4 + 3]
		dst_arr[Mesh.ARRAY_TANGENT] = dst_t

	var src_u0_v: Variant = src_arr[Mesh.ARRAY_TEX_UV]
	if src_u0_v is PackedVector2Array and (src_u0_v as PackedVector2Array).size() == vcount:
		var src_u0 := src_u0_v as PackedVector2Array
		var dst_u0 := PackedVector2Array()
		dst_u0.resize(nv)
		for ni in nv:
			dst_u0[ni] = src_u0[old_verts[ni]]
		dst_arr[Mesh.ARRAY_TEX_UV] = dst_u0

	var src_u2_v: Variant = src_arr[Mesh.ARRAY_TEX_UV2]
	if src_u2_v is PackedVector2Array and (src_u2_v as PackedVector2Array).size() == vcount:
		var src_u2 := src_u2_v as PackedVector2Array
		var dst_u2 := PackedVector2Array()
		dst_u2.resize(nv)
		for ni in nv:
			dst_u2[ni] = src_u2[old_verts[ni]]
		dst_arr[Mesh.ARRAY_TEX_UV2] = dst_u2

	var src_c_v: Variant = src_arr[Mesh.ARRAY_COLOR]
	if src_c_v is PackedColorArray and (src_c_v as PackedColorArray).size() == vcount:
		var src_c := src_c_v as PackedColorArray
		var dst_c := PackedColorArray()
		dst_c.resize(nv)
		for ni in nv:
			dst_c[ni] = src_c[old_verts[ni]]
		dst_arr[Mesh.ARRAY_COLOR] = dst_c

	var src_b_v: Variant = src_arr[Mesh.ARRAY_BONES]
	var src_w_v: Variant = src_arr[Mesh.ARRAY_WEIGHTS]
	if src_b_v is PackedInt32Array and src_w_v is PackedFloat32Array:
		var sb := src_b_v as PackedInt32Array
		var sw := src_w_v as PackedFloat32Array
		if not sb.is_empty() and sb.size() == sw.size():
			var stride := sb.size() / vcount
			var db := PackedInt32Array()
			var dw := PackedFloat32Array()
			db.resize(nv * stride)
			dw.resize(nv * stride)
			for ni in nv:
				var oi := old_verts[ni] * stride
				var di := ni * stride
				for s in stride:
					db[di + s] = sb[oi + s]
					dw[di + s] = sw[oi + s]
			dst_arr[Mesh.ARRAY_BONES] = db
			dst_arr[Mesh.ARRAY_WEIGHTS] = dw

	dst_arr[Mesh.ARRAY_INDEX] = new_indices
	return dst_arr


static func _resolve_indices(src_arr: Array, vcount: int) -> PackedInt32Array:
	var idx_v: Variant = src_arr[Mesh.ARRAY_INDEX]
	if idx_v is PackedInt32Array and not (idx_v as PackedInt32Array).is_empty():
		return idx_v as PackedInt32Array
	var out := PackedInt32Array()
	out.resize(vcount)
	for i in vcount:
		out[i] = i
	return out
