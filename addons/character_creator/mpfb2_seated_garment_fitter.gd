class_name Mpfb2SeatedGarmentFitter
extends RefCounted

## Deterministic CPU seated-envelope containment pass for MPFB2 garments when a
## `props.mobility_chair` wheelchair is equipped.
##
## Shared identically by BOTH finalized baked board tokens (`Mpfb2MeshOptimizer`
## and `ShadowProxy`/`GhostProxy`) AND live 50-blendshape Character Creator previews
## (`CharacterAssembler.apply_recipe`), preserving 100% Live == Baked parity with 0 shader edits
## (10/16 IU preserved) and +0 extra draw calls.
##
## Method:
##   1. Reconstructs the exact analytical seated reference bone transforms matching
##      `SeatedMobilityModifier` from morphed `Skeleton3D` rest pose + `chair_metrics`.
##   2. Evaluates each vertex's seated posed position `p = M_seated(v) * v` via LBS.
##   3. Applies C1-monotonic seated envelope projection (preserving arm/sleeve vertices untouched):
##      - Flared robes, skirts, coats, hakama, tabards: drapes excess horizontal knee overhang
##        smoothly down in front of the shins, tucks lateral width inside armrests & wheels,
##        keeps rear hems inside the backrest interior, and lifts under-seat hems onto the cushion.
##      - Poncho (`outer_poncho`): tucks laterally inside armrests & wheels and forward inside
##        the backrest interior so slats/rails never pierce the back.
##      - Rear-draping cloaks/capes (`cloak_traveler`, `cape_short_shoulder`, `cloak_*`, `cape_*`):
##        sweeps smoothly behind per-chair `backrest_rear_z` from shoulder height downward, narrows
##        between push handles and rear wheels, and keeps hems above ground & inside the plinth.
##   4. Maps `p_clean` back into rest space via `v_new = M_seated(v)^-1 * p_clean` so GPU skinning
##      lands on `p_clean` exactly, and refreshes smooth vertex normals on displaced vertices.

const MODE_NONE := 0
const MODE_LOWER_ENVELOPE := 1
const MODE_PONCHO := 2
const MODE_REAR_CLOAK := 3

const DEFAULT_NEUTRAL_PELVIS_Y := 0.87389
const SKIP_SLOTS: PackedStringArray = [
	"hair",
	"head",
	"eyes",
	"eyebrows",
	"face",
	"feet",
	"hands",
	"accessory",
	"prosthetic_arm_l",
	"prosthetic_arm_r",
	"prosthetic_leg_l",
	"prosthetic_leg_r",
]
const ARM_BONE_PREFIXES: PackedStringArray = [
	"clavicle_",
	"upperarm_",
	"lowerarm_",
	"hand_",
	"thumb_",
	"index_",
	"middle_",
	"ring_",
	"pinky_",
]
const SHIN_BONE_PREFIXES: PackedStringArray = [
	"calf_",
	"foot_",
	"ball_",
]


## Classifies how a garment interacts with the wheelchair seated envelope.
static func classify_garment(garment_id: String, slot: String, manifest: Dictionary = {}) -> int:
	if SKIP_SLOTS.has(slot):
		return MODE_NONE
	if garment_id == "outer_poncho":
		return MODE_PONCHO
	var fit_mode := String(manifest.get("fit_mode", ""))
	if garment_id.begins_with("cloak_") or garment_id.begins_with("cape_") or fit_mode == "cloak":
		return MODE_REAR_CLOAK
	return MODE_LOWER_ENVELOPE


## True when `garment_id`/`slot` should pass through seated envelope containment.
static func needs_containment(garment_id: String, slot: String, manifest: Dictionary = {}) -> bool:
	return classify_garment(garment_id, slot, manifest) != MODE_NONE


## True when a lower-envelope garment has a flowing skirt/robe hem that should drape over knees.
static func is_flowing_skirt_garment(garment_id: String, manifest: Dictionary = {}) -> bool:
	if garment_id == "outer_poncho" or garment_id == "legs_hakama":
		return false
	if String(manifest.get("fit_mode", "")) == "skirt":
		return true
	if bool(manifest.get("flowing", false)):
		return true
	return Mpfb2MeshOptimizer.FLOWING_GARMENT_IDS.has(garment_id)


## Builds analytical seated skinning context (`bone_mats`, `arm_mask`, `shin_mask`, landmarks,
## and chair limits) from morphed `skeleton` rest pose, wheelchair `chair_metrics`, and `sliders`.
static func build_seated_context(
	skeleton: Skeleton3D, chair_metrics: Dictionary, sliders: Dictionary = {}
) -> Dictionary:
	if skeleton == null or not is_instance_valid(skeleton):
		return {}
	var bcount := skeleton.get_bone_count()
	if bcount <= 0:
		return {}

	var seat_y := float(chair_metrics.get("seat_y", Mpfb2PropAttacher.DEFAULT_SEAT_Y_M))
	var seat_z := float(chair_metrics.get("seat_z", Mpfb2PropAttacher.DEFAULT_SEAT_Z_M))
	var seat_hw := float(chair_metrics.get("seat_half_width", 0.221))
	var axle_x := float(chair_metrics.get("axle_x", Mpfb2PropAttacher.DEFAULT_AXLE_X_M))
	var footrest_y := float(chair_metrics.get("footrest_y", Mpfb2PropAttacher.DEFAULT_FOOTREST_Y_M))
	var footrest_z := float(chair_metrics.get("footrest_z", Mpfb2PropAttacher.DEFAULT_FOOTREST_Z_M))
	var backrest_z := float(chair_metrics.get("backrest_z", Mpfb2PropAttacher.DEFAULT_BACKREST_Z_M))
	var backrest_rear_z := float(
		chair_metrics.get("backrest_rear_z", Mpfb2PropAttacher.DEFAULT_BACKREST_REAR_Z_M)
	)
	var armrest_y := float(chair_metrics.get("armrest_y", Mpfb2PropAttacher.DEFAULT_ARMREST_Y_M))

	var build := clampf(float(sliders.get("build", 0.0)), -1.0, 1.0)
	var power := clampf(float(sliders.get("power", 0.25)), 0.0, 1.0)
	var lineage := clampf(float(sliders.get("lineage", 0.0)), -1.0, 1.0)
	var bulk := maxf(0.0, 0.55 * maxf(build, 0.0) + 0.35 * power + 0.45 * maxf(lineage, 0.0))

	var pel_i := skeleton.find_bone("pelvis")
	var pel_rest := (
		skeleton.get_bone_global_rest(pel_i)
		if pel_i >= 0
		else Transform3D(Basis.IDENTITY, Vector3(0.0, DEFAULT_NEUTRAL_PELVIS_Y, 0.0132))
	)
	var prop_scale := clampf(maxf(pel_rest.origin.y, 0.05) / DEFAULT_NEUTRAL_PELVIS_Y, 0.68, 1.35)
	var glute_offset := clampf(0.072 * prop_scale, 0.052, 0.092)
	var pel_target := Vector3(0.0, seat_y + glute_offset, seat_z + 0.014 * bulk)
	var pel_delta := pel_target - pel_rest.origin

	# Default every bone to pure seated torso translation `pel_delta`.
	var bone_mats: Array[Transform3D] = []
	bone_mats.resize(bcount)
	var upper_xf := Transform3D(Basis.IDENTITY, pel_delta)
	var arm_mask := PackedByteArray()
	arm_mask.resize(bcount)
	var shin_mask := PackedByteArray()
	shin_mask.resize(bcount)
	for bi in bcount:
		bone_mats[bi] = upper_xf
		var bn := skeleton.get_bone_name(bi)
		if (
			bn == "Root"
			or bn == Mpfb2PropAttacher.WHEEL_BONE_L
			or bn == Mpfb2PropAttacher.WHEEL_BONE_R
		):
			bone_mats[bi] = Transform3D.IDENTITY
		for pfx in ARM_BONE_PREFIXES:
			if bn.begins_with(pfx):
				arm_mask[bi] = 1
				break
		for spfx in SHIN_BONE_PREFIXES:
			if bn.begins_with(spfx):
				shin_mask[bi] = 1
				break

	var knee_z_sum := 0.0
	var knee_y_sum := 0.0
	var knee_count := 0
	var foot_l_i := skeleton.find_bone("foot_l")
	var rest_foot_h := (
		clampf(skeleton.get_bone_global_rest(foot_l_i).origin.y, 0.050, 0.095)
		if foot_l_i >= 0
		else 0.070
	)
	var leg_cfg := {
		"seat_y": seat_y,
		"seat_hw": seat_hw,
		"footrest_y": footrest_y,
		"footrest_z": footrest_z,
		"rest_foot_h": rest_foot_h,
	}
	for side_spec in [
		["thigh_l", "calf_l", "foot_l", "ball_l", 1.0],
		["thigh_r", "calf_r", "foot_r", "ball_r", -1.0],
	]:
		var leg_res := _solve_seated_leg_skin_mats(
			skeleton, side_spec, pel_delta, leg_cfg, bone_mats
		)
		if bool(leg_res.get("ok", false)):
			var kp := leg_res["knee_pos"] as Vector3
			knee_z_sum += kp.z
			knee_y_sum += kp.y
			knee_count += 1

	var knee_z := knee_z_sum / float(knee_count) if knee_count > 0 else 0.300
	var knee_y := knee_y_sum / float(knee_count) if knee_count > 0 else 0.500

	return {
		"bone_mats": bone_mats,
		"arm_mask": arm_mask,
		"shin_mask": shin_mask,
		"seat_y": seat_y,
		"seat_z": seat_z,
		"seat_half_width": seat_hw,
		"axle_x": axle_x,
		"footrest_y": footrest_y,
		"footrest_z": footrest_z,
		"backrest_z": backrest_z,
		"backrest_rear_z": backrest_rear_z,
		"armrest_y": armrest_y,
		"bulk": bulk,
		"knee_z": knee_z,
		"knee_y": knee_y,
		"pelvis_y": pel_target.y,
	}


## Fits baked garment items in place (replaces only modified `baked_surfaces` entries so both
## `MergedGarments` and `ShadowProxy`/`GhostProxy` share identical seated geometry).
static func fit_baked_garment_items(
	garment_items: Array[Dictionary],
	bone_map: Dictionary,
	skeleton: Skeleton3D,
	chair_metrics: Dictionary,
	sliders: Dictionary = {}
) -> void:
	if garment_items.is_empty() or chair_metrics.is_empty() or skeleton == null:
		return
	var ctx := build_seated_context(skeleton, chair_metrics, sliders)
	if ctx.is_empty():
		return
	for item in garment_items:
		if bool(item.get("seated_fitted", false)):
			continue
		var gid := String(item.get("id", ""))
		var slot := String(item.get("slot", ""))
		var manifest: Dictionary = item.get("manifest", {}) as Dictionary
		var mode := classify_garment(gid, slot, manifest)
		if mode == MODE_NONE:
			item["seated_fitted"] = true
			continue
		var flowing_skirt := is_flowing_skirt_garment(gid, manifest)
		var baked_surfaces: Array = item.get("baked_surfaces", [])
		var tpl_entries: Array = item.get("tpl_entries", [])
		if baked_surfaces.is_empty() or tpl_entries.is_empty():
			item["seated_fitted"] = true
			continue
		var mi_count := mini(baked_surfaces.size(), tpl_entries.size())
		var new_baked_surfaces: Array = []
		new_baked_surfaces.resize(baked_surfaces.size())
		for mi_idx in baked_surfaces.size():
			new_baked_surfaces[mi_idx] = baked_surfaces[mi_idx]
		for mi_idx in mi_count:
			var entry := tpl_entries[mi_idx] as Dictionary
			var remap := Mpfb2MeshOptimizer.build_bone_remap(
				entry.get("skin_binds", []) as Array, bone_map
			)
			var src_surfs: Array = baked_surfaces[mi_idx] as Array
			var dst_surfs: Array = []
			dst_surfs.resize(src_surfs.size())
			for s in src_surfs.size():
				var sarr: Array = src_surfs[s] as Array
				dst_surfs[s] = contain_surface_arrays(sarr, remap, ctx, mode, flowing_skirt)
			new_baked_surfaces[mi_idx] = dst_surfs
		item["baked_surfaces"] = new_baked_surfaces
		item["seated_fitted"] = true


## Contains one baked CPU surface's `ARRAY_VERTEX` & `ARRAY_NORMAL` into the seated chair envelope.
## Returns the original `arr` untouched if no vertex moves.
static func contain_surface_arrays(
	arr: Array, bone_remap: PackedInt32Array, ctx: Dictionary, mode: int, flowing_skirt: bool
) -> Array:
	if arr.is_empty() or ctx.is_empty() or mode == MODE_NONE:
		return arr
	var verts_v: Variant = arr[Mesh.ARRAY_VERTEX]
	var bones_v: Variant = arr[Mesh.ARRAY_BONES]
	var weights_v: Variant = arr[Mesh.ARRAY_WEIGHTS]
	if (
		not (verts_v is PackedVector3Array)
		or not (bones_v is PackedInt32Array)
		or not (weights_v is PackedFloat32Array)
	):
		return arr
	var src_verts := verts_v as PackedVector3Array
	var vcount := src_verts.size()
	if vcount == 0:
		return arr
	var bones := bones_v as PackedInt32Array
	var weights := weights_v as PackedFloat32Array
	if bones.size() < vcount * 4 or weights.size() < vcount * 4:
		return arr

	var res := _contain_vertices(src_verts, bones, weights, bone_remap, ctx, mode, flowing_skirt)
	if not bool(res["moved"]):
		return arr

	var out_verts: PackedVector3Array = res["verts"] as PackedVector3Array
	var move_mask: PackedFloat32Array = res["move_mask"] as PackedFloat32Array
	var out_arr := arr.duplicate()
	out_arr[Mesh.ARRAY_VERTEX] = out_verts

	var idx_v: Variant = arr[Mesh.ARRAY_INDEX]
	var norms_v: Variant = arr[Mesh.ARRAY_NORMAL]
	if (
		idx_v is PackedInt32Array
		and norms_v is PackedVector3Array
		and (norms_v as PackedVector3Array).size() == vcount
	):
		out_arr[Mesh.ARRAY_NORMAL] = _refresh_moved_normals(
			out_verts, norms_v as PackedVector3Array, idx_v as PackedInt32Array, move_mask
		)
	return out_arr


## Builds a live 50-blendshape `ArrayMesh` (or 0-BS unmerged baked `ArrayMesh`) with exact seated
## containment parity to baked board tokens.
##
## Applies `delta_v = contain(v_morphed) - v_morphed` onto the base mesh vertices while keeping
## all blendshape arrays intact so evaluating Godot's live blendshape weights reproduces
## `contain(v_morphed)` bit-for-bit on the current recipe and scrubs smoothly during slider drags.
static func build_live_seated_mesh(
	src_mesh: Mesh,
	skin_binds: Array,
	bone_map: Dictionary,
	ctx: Dictionary,
	mode: int,
	flowing_skirt: bool,
	morph_weights: Dictionary = {},
	tuck_weights: Dictionary = {}
) -> ArrayMesh:
	if src_mesh == null or ctx.is_empty() or mode == MODE_NONE:
		return src_mesh as ArrayMesh
	var remap := Mpfb2MeshOptimizer.build_bone_remap(skin_binds, bone_map)
	var am_src := src_mesh as ArrayMesh
	var bs_count := am_src.get_blend_shape_count() if am_src != null else 0

	var active_bs_indices: Array[int] = []
	var active_bs_weights := PackedFloat32Array()
	for bi in bs_count:
		var bs_name := String(am_src.get_blend_shape_name(bi))
		var w := 0.0
		if tuck_weights.has(bs_name):
			w = float(tuck_weights[bs_name])
		elif morph_weights.has(bs_name):
			w = float(morph_weights[bs_name])
		if absf(w) > 0.0005:
			active_bs_indices.append(bi)
			active_bs_weights.append(w)

	var out := ArrayMesh.new()
	if bs_count > 0:
		out.blend_shape_mode = am_src.blend_shape_mode
		for bi in bs_count:
			out.add_blend_shape(am_src.get_blend_shape_name(bi))

	var any_moved := false
	for s in src_mesh.get_surface_count():
		var arr := src_mesh.surface_get_arrays(s)
		if arr.is_empty():
			continue
		var base_verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var vcount := base_verts.size()
		var bs_arrays: Array[Array] = (
			am_src.surface_get_blend_shape_arrays(s) if bs_count > 0 else ([] as Array[Array])
		)

		# Evaluate morphed positions matching Godot's live blendshape evaluation exactly.
		var eval_verts := base_verts.duplicate()
		for k in active_bs_indices.size():
			var bi := active_bs_indices[k]
			var w := active_bs_weights[k]
			if bi < bs_arrays.size():
				var bsv_v: Variant = (bs_arrays[bi] as Array)[Mesh.ARRAY_VERTEX]
				if bsv_v is PackedVector3Array and (bsv_v as PackedVector3Array).size() == vcount:
					var bsv := bsv_v as PackedVector3Array
					if am_src.blend_shape_mode == Mesh.BLEND_SHAPE_MODE_RELATIVE:
						for vi in vcount:
							eval_verts[vi] += bsv[vi] * w
					else:
						for vi in vcount:
							eval_verts[vi] += (bsv[vi] - base_verts[vi]) * w

		var eval_arr := arr.duplicate()
		eval_arr[Mesh.ARRAY_VERTEX] = eval_verts
		var fitted_eval := contain_surface_arrays(eval_arr, remap, ctx, mode, flowing_skirt)
		var out_arr := arr
		var out_bs_arrays: Array[Array] = bs_arrays
		if fitted_eval != eval_arr:
			any_moved = true
			var fit_v: PackedVector3Array = fitted_eval[Mesh.ARRAY_VERTEX]
			var deltas := PackedVector3Array()
			deltas.resize(vcount)
			var shifted_base := PackedVector3Array()
			shifted_base.resize(vcount)
			for vi in vcount:
				var d := fit_v[vi] - eval_verts[vi]
				deltas[vi] = d
				shifted_base[vi] = base_verts[vi] + d
			out_arr = arr.duplicate()
			out_arr[Mesh.ARRAY_VERTEX] = shifted_base
			if fitted_eval[Mesh.ARRAY_NORMAL] is PackedVector3Array:
				out_arr[Mesh.ARRAY_NORMAL] = fitted_eval[Mesh.ARRAY_NORMAL]
			# In BLEND_SHAPE_MODE_NORMALIZED, blendshape arrays store absolute target positions
			# (`base + delta_k`), so shift each target by `deltas` to preserve `(bs - base)` 1:1.
			if bs_count > 0 and am_src.blend_shape_mode == Mesh.BLEND_SHAPE_MODE_NORMALIZED:
				out_bs_arrays = [] as Array[Array]
				for bi in bs_arrays.size():
					var bsa := (bs_arrays[bi] as Array).duplicate()
					var bsv_v: Variant = bsa[Mesh.ARRAY_VERTEX]
					if (
						bsv_v is PackedVector3Array
						and (bsv_v as PackedVector3Array).size() == vcount
					):
						var bsv := (bsv_v as PackedVector3Array).duplicate()
						for vi in vcount:
							bsv[vi] += deltas[vi]
						bsa[Mesh.ARRAY_VERTEX] = bsv
					out_bs_arrays.append(bsa)

		var flags := 0
		var b_v: Variant = out_arr[Mesh.ARRAY_BONES]
		if b_v is PackedInt32Array and vcount > 0:
			if (b_v as PackedInt32Array).size() / vcount == 8:
				flags = Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out_arr, out_bs_arrays, {}, flags)
		var mat := src_mesh.surface_get_material(s)
		if mat != null:
			out.surface_set_material(out.get_surface_count() - 1, mat)
		if am_src != null:
			var sname := am_src.surface_get_name(s)
			if not sname.is_empty():
				out.surface_set_name(out.get_surface_count() - 1, sname)

	if not any_moved and am_src != null:
		return am_src
	return out


static func _contain_vertices(
	src_verts: PackedVector3Array,
	bones: PackedInt32Array,
	weights: PackedFloat32Array,
	bone_remap: PackedInt32Array,
	ctx: Dictionary,
	mode: int,
	flowing_skirt: bool
) -> Dictionary:
	var vcount := src_verts.size()
	var stride := bones.size() / vcount
	var use_k := mini(stride, 4)
	var remap_len := bone_remap.size()
	var bone_mats: Array = ctx["bone_mats"] as Array
	var bcount := bone_mats.size()
	var arm_mask: PackedByteArray = ctx["arm_mask"] as PackedByteArray
	var shin_mask: PackedByteArray = ctx["shin_mask"] as PackedByteArray

	var seat_y := float(ctx["seat_y"])
	var seat_z := float(ctx["seat_z"])
	var seat_hw := float(ctx["seat_half_width"])
	var axle_x := float(ctx["axle_x"])
	var footrest_y := float(ctx["footrest_y"])
	var backrest_z := float(ctx["backrest_z"])
	var backrest_rear_z := float(ctx["backrest_rear_z"])
	var armrest_y := float(ctx["armrest_y"])

	var out_verts := src_verts.duplicate()
	var move_mask := PackedFloat32Array()
	move_mask.resize(vcount)
	var moved_any := false

	for vi in vcount:
		var base := vi * stride
		var bx := Vector3.ZERO
		var by := Vector3.ZERO
		var bz := Vector3.ZERO
		var bo := Vector3.ZERO
		var wsum := 0.0
		var arm_w := 0.0
		var shin_w := 0.0
		var dom_b := -1
		var dom_w := -1.0

		for k in use_k:
			var w := weights[base + k]
			if w <= 0.0001:
				continue
			var raw_b := bones[base + k]
			var bi := (
				bone_remap[raw_b] if (remap_len > 0 and raw_b >= 0 and raw_b < remap_len) else raw_b
			)
			if bi < 0 or bi >= bcount:
				continue
			var m := bone_mats[bi] as Transform3D
			bx += m.basis.x * w
			by += m.basis.y * w
			bz += m.basis.z * w
			bo += m.origin * w
			wsum += w
			if arm_mask[bi] != 0:
				arm_w += w
			if shin_mask[bi] != 0:
				shin_w += w
			if w > dom_w:
				dom_w = w
				dom_b = bi

		if wsum <= 0.0001:
			continue
		var inv_w := 1.0 / wsum
		var m_basis := Basis(bx * inv_w, by * inv_w, bz * inv_w)
		var m_orig := bo * inv_w
		var v := src_verts[vi]
		var p := m_basis * v + m_orig
		var p_clean := p

		if mode == MODE_REAR_CLOAK:
			p_clean = _project_rear_cloak(
				p, seat_hw, axle_x, footrest_y, backrest_rear_z, arm_w * inv_w
			)
		elif mode == MODE_PONCHO:
			p_clean = _project_poncho(
				p, seat_y, seat_z, seat_hw, armrest_y, backrest_z, arm_w * inv_w
			)
		else:
			p_clean = _project_lower_envelope(p, ctx, arm_w * inv_w, shin_w * inv_w, flowing_skirt)

		var disp_sq := p_clean.distance_squared_to(p)
		if disp_sq <= 1.0e-10:
			continue
		moved_any = true
		move_mask[vi] = clampf(sqrt(disp_sq) / 0.015, 0.0, 1.0)

		var det := m_basis.determinant()
		if absf(det) > 0.05:
			out_verts[vi] = m_basis.inverse() * (p_clean - m_orig)
		elif dom_b >= 0:
			out_verts[vi] = (bone_mats[dom_b] as Transform3D).affine_inverse() * p_clean

	return {"moved": moved_any, "verts": out_verts, "move_mask": move_mask}


static func _project_rear_cloak(
	p: Vector3,
	seat_hw: float,
	axle_x: float,
	footrest_y: float,
	backrest_rear_z: float,
	arm_weight: float
) -> Vector3:
	var q := p
	var body_w := 1.0 - _smoothstep(0.55, 0.85, arm_weight)
	if body_w <= 0.001:
		return q

	# Sweep rear cape smoothly behind the chair backrest from shoulder height downward so wooden,
	# brass, or all-terrain backrest slats/rails never slice through the cloak.
	var z_rear_lim := backrest_rear_z - 0.022
	var t_back := _smoothstep(0.965, 0.895, q.y) * body_w
	var t_rear := _smoothstep(-0.035, -0.075, q.z)
	if q.y < 0.885 and q.z < -0.055:
		t_rear = 1.0
	var rear_w := t_back * t_rear
	if rear_w > 0.001 and q.z > z_rear_lim:
		var pushed_z := minf(z_rear_lim - 0.004, _soft_upper(q.z, z_rear_lim - 0.036, z_rear_lim))
		q.z = lerpf(q.z, pushed_z, rear_w)

	# Keep rear cloak tail inside the 1.02 m (0.51 m radius) tabletop plinth and above casters.
	var min_z_plinth := minf(z_rear_lim - 0.145, -0.445)
	if q.z < min_z_plinth + 0.060:
		q.z = lerpf(q.z, _soft_lower(q.z, min_z_plinth + 0.060, min_z_plinth), t_back)

	# Narrow hanging cape sides smoothly between push handles and rear spoked wheels.
	var max_cloak_x := minf(seat_hw - 0.026, axle_x - 0.056)
	var t_lat := _smoothstep(0.940, 0.815, q.y) * body_w
	if t_lat > 0.001:
		var ax := absf(q.x)
		var start_x := max_cloak_x * 0.74
		if ax > start_x:
			var tucked := _soft_upper(ax, start_x, max_cloak_x)
			q.x = signf(q.x) * lerpf(ax, tucked, t_lat)

	# Lift dragging rear hems cleanly above floor and rear anti-tip casters.
	var min_hem_y := footrest_y + 0.095
	if q.y < min_hem_y + 0.085 and q.z < -0.10:
		q.y = lerpf(q.y, _soft_lower(q.y, min_hem_y + 0.085, min_hem_y), body_w)

	return q


static func _project_poncho(
	p: Vector3,
	seat_y: float,
	seat_z: float,
	seat_hw: float,
	armrest_y: float,
	backrest_z: float,
	arm_weight: float
) -> Vector3:
	var q := p
	var body_w := 1.0 - _smoothstep(0.30, 0.65, arm_weight)
	if body_w <= 0.001:
		return q

	# Tuck poncho sides smoothly inside armrests & rear spoked wheels.
	var t_lat := _smoothstep(0.895, armrest_y + 0.065, q.y) * body_w
	if t_lat > 0.001:
		var x_lim := seat_hw - (0.024 if q.y < seat_y + 0.05 else 0.018)
		var ax := absf(q.x)
		var start_x := x_lim * 0.74
		if ax > start_x:
			q.x = signf(q.x) * lerpf(ax, _soft_upper(ax, start_x, x_lim), t_lat)

	# Keep poncho back cleanly inside the backrest interior (clearing slats & corner posts).
	var t_back := _smoothstep(0.900, 0.835, q.y) * body_w
	if t_back > 0.001:
		var corner_pad := 0.016 * _smoothstep(seat_hw - 0.065, seat_hw - 0.025, absf(q.x))
		var z_back_lim := backrest_z + 0.020 + corner_pad
		if q.z < z_back_lim + 0.032:
			q.z = lerpf(q.z, _soft_lower(q.z, z_back_lim + 0.032, z_back_lim), t_back)

	# Keep rear/side poncho hem resting on top of the seat cushion instead of piercing below it.
	var cushion_front_z := seat_z + 0.205
	if q.z < cushion_front_z + 0.045:
		var t_seat := _smoothstep(cushion_front_z + 0.045, cushion_front_z - 0.025, q.z) * body_w
		var y_lim := seat_y + 0.016
		if q.y < y_lim + 0.035:
			q.y = lerpf(q.y, _soft_lower(q.y, y_lim + 0.035, y_lim), t_seat)
	elif q.y < seat_y - 0.045:
		q.y = lerpf(q.y, _soft_lower(q.y, seat_y + 0.010, seat_y - 0.055), body_w)

	return q


static func _project_lower_envelope(
	p: Vector3, ctx: Dictionary, arm_weight: float, shin_weight: float, flowing_skirt: bool
) -> Vector3:
	var q := p
	var body_w := 1.0 - _smoothstep(0.15, 0.45, arm_weight)
	if body_w <= 0.001:
		return q

	var seat_y := float(ctx["seat_y"])
	var seat_z := float(ctx["seat_z"])
	var seat_hw := float(ctx["seat_half_width"])
	var armrest_y := float(ctx["armrest_y"])
	var backrest_z := float(ctx["backrest_z"])
	var footrest_y := float(ctx["footrest_y"])
	var knee_z := float(ctx["knee_z"])
	var bulk := float(ctx["bulk"])

	# 1. Flowing skirt/robe/coat front knee-over-shin drape:
	# Thigh/calf-blended ankle hems swing horizontally out to z = +0.65 m when seated. Curve any
	# top-lap overhang smoothly down in front of the shins, and tuck under-thigh back panels
	# cleanly onto the seat cushion.
	if flowing_skirt and q.y < seat_y + 0.34:
		var z_knee_front := knee_z + 0.066 + 0.012 * bulk
		if q.z > z_knee_front:
			var front_lap_w := _smoothstep(seat_y + 0.025, seat_y + 0.075, q.y)
			var s := q.z - z_knee_front
			var r_arc := 0.052
			var theta := minf(s / r_arc, 1.44)
			var rem := maxf(s - 1.44 * r_arc, 0.0)
			var drape_z := z_knee_front + r_arc * sin(theta) + rem * 0.08
			var drape_y := q.y - r_arc * (1.0 - cos(theta)) - rem * 0.96
			var min_hem_y := footrest_y + 0.105
			drape_y = _soft_lower(drape_y, min_hem_y + 0.055, min_hem_y)

			# Under-thigh panel tucks under the knee onto the cushion instead of floating below.
			var under_z := _soft_upper(q.z, z_knee_front - 0.025, z_knee_front + 0.018)
			var under_y := _soft_lower(q.y, seat_y + 0.048, seat_y + 0.016)

			var target_z := lerpf(under_z, drape_z, front_lap_w)
			var target_y := lerpf(under_y, drape_y, front_lap_w)
			q.z = lerpf(q.z, target_z, body_w)
			q.y = lerpf(q.y, target_y, body_w)

	# 2. Lateral armrest, side-rail & wheel containment (strictly inside chair inner seat width).
	var t_lat := _smoothstep(armrest_y + 0.210, armrest_y + 0.045, q.y) * body_w
	if t_lat > 0.001:
		var x_lim := seat_hw - (0.024 if q.y < seat_y + 0.030 else 0.018)
		var ax := absf(q.x)
		var start_x := x_lim * 0.76
		if ax > start_x:
			q.x = signf(q.x) * lerpf(ax, _soft_upper(ax, start_x, x_lim), t_lat)

	# 3. Backrest interior containment (never pierce wooden/brass/steel backrest slats or posts,
	# including proud upper-torso stances such as `idle_proud`).
	var t_back := _smoothstep(0.955, 0.885, q.y) * body_w
	if t_back > 0.001:
		var corner_pad := 0.016 * _smoothstep(seat_hw - 0.065, seat_hw - 0.025, absf(q.x))
		var z_back_lim := backrest_z + 0.036 + corner_pad
		if q.z < z_back_lim + 0.030:
			q.z = lerpf(q.z, _soft_lower(q.z, z_back_lim + 0.030, z_back_lim), t_back)

	# 4. Under-seat cushion containment:
	# - For flowing skirts/robes/coats, lift any rear/under-thigh hem cleanly onto the cushion.
	# - For wide split trousers (e.g. legs_hakama), push rear-calf fabric forward of the front
	#   seat-frame edge so wide pant legs drape cleanly in front of the seat rail.
	var cushion_front_z := seat_z + 0.205
	if (flowing_skirt or shin_weight < 0.35) and q.z < cushion_front_z + 0.045:
		var t_seat := _smoothstep(cushion_front_z + 0.045, cushion_front_z - 0.025, q.z) * body_w
		var y_lim := seat_y + 0.015
		if q.y < y_lim + 0.035:
			q.y = lerpf(q.y, _soft_lower(q.y, y_lim + 0.035, y_lim), t_seat)
	elif shin_weight >= 0.35 and q.y < seat_y - 0.010 and q.z < cushion_front_z + 0.010:
		var front_edge_z := seat_z + 0.195
		var t_shin := _smoothstep(seat_y, seat_y - 0.045, q.y) * body_w
		q.z = lerpf(q.z, _soft_lower(q.z, front_edge_z + 0.030, front_edge_z), t_shin)

	# Keep draped shin hems cleanly clear of footplates & floor.
	if flowing_skirt:
		var hem_floor := footrest_y + 0.095
		if q.y < hem_floor + 0.040 and q.z >= cushion_front_z:
			q.y = lerpf(q.y, _soft_lower(q.y, hem_floor + 0.040, hem_floor), body_w)

	return q


static func _solve_seated_leg_skin_mats(
	skel: Skeleton3D,
	side_spec: Array,
	pel_delta: Vector3,
	leg_cfg: Dictionary,
	bone_mats: Array[Transform3D]
) -> Dictionary:
	var th_i := skel.find_bone(String(side_spec[0]))
	var ca_i := skel.find_bone(String(side_spec[1]))
	var fo_i := skel.find_bone(String(side_spec[2]))
	var ba_i := skel.find_bone(String(side_spec[3]))
	var side_sign := float(side_spec[4])
	var seat_y := float(leg_cfg["seat_y"])
	var seat_hw := float(leg_cfg["seat_hw"])
	var footrest_y := float(leg_cfg["footrest_y"])
	var footrest_z := float(leg_cfg["footrest_z"])
	var rest_foot_h := float(leg_cfg["rest_foot_h"])
	if th_i < 0 or ca_i < 0 or fo_i < 0:
		return {"ok": false}

	var th_rest := skel.get_bone_global_rest(th_i)
	var ca_rest := skel.get_bone_global_rest(ca_i)
	var fo_rest := skel.get_bone_global_rest(fo_i)

	var l1 := maxf(th_rest.origin.distance_to(ca_rest.origin), 0.12)
	var l2 := maxf(ca_rest.origin.distance_to(fo_rest.origin), 0.12)
	var hip_pos := th_rest.origin + pel_delta

	var foot_x := side_sign * clampf(absf(hip_pos.x) * 1.06, 0.095, seat_hw - 0.055)
	var ankle_y := footrest_y + rest_foot_h + 0.006
	var leg_sum := l1 + l2
	var ankle_z := clampf(
		footrest_z + (leg_sum - 0.775) * 0.16, footrest_z - 0.055, footrest_z + 0.032
	)
	var ankle_target := Vector3(foot_x, ankle_y, ankle_z)

	var d_vec := ankle_target - hip_pos
	var d_raw := d_vec.length()
	var d := clampf(d_raw, absf(l1 - l2) + 0.025, (l1 + l2) * 0.96)
	var u := d_vec / maxf(d_raw, 1.0e-5)
	var knee_hint := Vector3(side_sign * 0.08, 0.7071, 0.7071).normalized()
	var perp := knee_hint - u * knee_hint.dot(u)
	perp = perp.normalized() if perp.length_squared() > 1.0e-6 else Vector3.UP

	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var sin_a := sqrt(maxf(1.0 - cos_a * cos_a, 0.0))
	var knee_pos := hip_pos + (u * cos_a + perp * sin_a) * l1
	var min_knee_y := seat_y + 0.030
	if knee_pos.y < min_knee_y:
		knee_pos.y = min_knee_y
		knee_pos = hip_pos + (knee_pos - hip_pos).normalized() * l1

	var th_rest_dir := (ca_rest.origin - th_rest.origin).normalized()
	var th_tgt_dir := (knee_pos - hip_pos).normalized()
	var th_q := _aim_bone_global_rot(th_rest, th_rest_dir, th_tgt_dir, Vector3(1.0, 0.0, 0.0))
	var th_posed := Transform3D(Basis(th_q), hip_pos)
	bone_mats[th_i] = th_posed * th_rest.affine_inverse()

	var posed_knee := bone_mats[th_i] * ca_rest.origin
	var ca_rest_dir := (fo_rest.origin - ca_rest.origin).normalized()
	var ca_tgt_dir := (ankle_target - posed_knee).normalized()
	var ca_q := _aim_bone_global_rot(ca_rest, ca_rest_dir, ca_tgt_dir, Vector3(1.0, 0.0, 0.0))
	var ca_posed := Transform3D(Basis(ca_q), posed_knee)
	bone_mats[ca_i] = ca_posed * ca_rest.affine_inverse()

	var posed_ankle := bone_mats[ca_i] * fo_rest.origin
	var foot_tilt := Quaternion(Vector3.RIGHT, deg_to_rad(-6.0))
	var fo_q := (foot_tilt * fo_rest.basis.get_rotation_quaternion().normalized()).normalized()
	var fo_posed := Transform3D(Basis(fo_q), posed_ankle)
	bone_mats[fo_i] = fo_posed * fo_rest.affine_inverse()

	if ba_i >= 0:
		var ba_rest := skel.get_bone_global_rest(ba_i)
		var posed_ball := bone_mats[fo_i] * ba_rest.origin
		var ba_q := (foot_tilt * ba_rest.basis.get_rotation_quaternion().normalized()).normalized()
		var ba_posed := Transform3D(Basis(ba_q), posed_ball)
		bone_mats[ba_i] = ba_posed * ba_rest.affine_inverse()

	return {"ok": true, "knee_pos": posed_knee, "ankle_pos": posed_ankle}


static func _refresh_moved_normals(
	verts: PackedVector3Array,
	src_norms: PackedVector3Array,
	indices: PackedInt32Array,
	move_mask: PackedFloat32Array
) -> PackedVector3Array:
	var vcount := verts.size()
	var acc := PackedVector3Array()
	acc.resize(vcount)
	for ti in range(0, indices.size(), 3):
		var i0 := indices[ti]
		var i1 := indices[ti + 1]
		var i2 := indices[ti + 2]
		if move_mask[i0] <= 0.0 and move_mask[i1] <= 0.0 and move_mask[i2] <= 0.0:
			continue
		var fn := (verts[i1] - verts[i0]).cross(verts[i2] - verts[i0])
		if fn.length_squared() <= 1.0e-12:
			continue
		acc[i0] += fn
		acc[i1] += fn
		acc[i2] += fn

	var out := src_norms.duplicate()
	for vi in vcount:
		var mw := move_mask[vi]
		if mw <= 0.001:
			continue
		var an := acc[vi]
		if an.length_squared() <= 1.0e-12:
			continue
		var rn := an.normalized()
		if rn.dot(src_norms[vi]) < 0.0:
			rn = -rn
		out[vi] = src_norms[vi].lerp(rn, mw * 0.75).normalized()
	return out


static func _aim_bone_global_rot(
	rest_xf: Transform3D, rest_dir: Vector3, target_dir: Vector3, hint_x: Vector3
) -> Quaternion:
	var q_aim := Quaternion(rest_dir, target_dir)
	var aimed_basis := Basis(q_aim) * rest_xf.basis
	var cur_x := aimed_basis.x - target_dir * aimed_basis.x.dot(target_dir)
	var des_x := hint_x - target_dir * hint_x.dot(target_dir)
	if cur_x.length_squared() > 1.0e-5 and des_x.length_squared() > 1.0e-5:
		var twist_q := Quaternion(cur_x.normalized(), des_x.normalized())
		aimed_basis = Basis(twist_q) * aimed_basis
	return aimed_basis.orthonormalized().get_rotation_quaternion().normalized()


static func _soft_upper(x: float, start: float, limit: float) -> float:
	if x <= start:
		return x
	var margin := maxf(limit - start, 0.001)
	var excess := x - start
	return start + margin * (excess / (excess + margin))


static func _soft_lower(x: float, start: float, limit: float) -> float:
	if x >= start:
		return x
	var margin := maxf(start - limit, 0.001)
	var excess := start - x
	return start - margin * (excess / (excess + margin))


static func _smoothstep(edge0: float, edge1: float, x: float) -> float:
	if absf(edge1 - edge0) < 1.0e-6:
		return 1.0 if x >= edge1 else 0.0
	var t := clampf((x - edge0) / (edge1 - edge0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
