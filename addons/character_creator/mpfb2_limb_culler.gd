class_name Mpfb2LimbCuller
extends RefCounted

## Single-sided L/R prosthetic limb bone-culling, proxy silhouette filtering, and sole-contact
## helper for Wave 12B+ MPFB2 characters.
##
## Works with zero shader edits (+0 draws, 10/16 instance uniforms) and zero duplicate single-boot
## or single-glove GLBs across:
##   1. Baked merged board tokens (`Mpfb2MeshOptimizer.merge_baked_garments()` ->
##      `cull_surface_arrays_for_replaced_bones`)
##   2. Live 50-blendshape Character Creator preview (`CharacterAssembler.apply_recipe()` ->
##      `cull_garment_mesh_for_replaced_bones`, preserving every blendshape on kept vertices)
##   3. ShadowProxy & TokenGhost A2 silhouettes (`Mpfb2MeshOptimizer.build_shadow_ghost_proxy_fast`
##      -> `filter_proxy_topology_for_replaced_bones`)
##   4. Sole-grounding mesh collection for `ProportionPelvisGroundModifier`
##      (`collect_foot_sole_meshes`)

const PROSTHETIC_SLOTS: PackedStringArray = [
	"prosthetic_arm_l",
	"prosthetic_arm_r",
	"prosthetic_leg_l",
	"prosthetic_leg_r",
]

const CULLABLE_GARMENT_SLOTS: PackedStringArray = [
	"feet",
	"hands",
	"legs",
]

## Fitted long-sleeve coats/tops whose forearm cuffs clip bulky arm prosthetics unless culled
## back to the elbow socket (wide-sleeve robes, kimonos, hanfus, kaftans & ponchos stay untouched).
const FITTED_SLEEVE_GARMENT_IDS: PackedStringArray = [
	"coat_tactical",
	"coat_noble",
	"doublet_bard",
	"flightsuit_scifi",
]

const FOOTWEAR_SOLE_MATCH_MIN_DROP_M := 0.002
const PROSTHETIC_KNEE_RAMP_FRAC := 0.78
const PROSTHETIC_ANKLE_RAMP_FRAC := 0.20

const LEFT_FINGER_BONES: PackedStringArray = [
	"index_01_l",
	"index_02_l",
	"index_03_l",
	"middle_01_l",
	"middle_02_l",
	"middle_03_l",
	"pinky_01_l",
	"pinky_02_l",
	"pinky_03_l",
	"ring_01_l",
	"ring_02_l",
	"ring_03_l",
	"thumb_01_l",
	"thumb_02_l",
	"thumb_03_l",
]

const RIGHT_FINGER_BONES: PackedStringArray = [
	"index_01_r",
	"index_02_r",
	"index_03_r",
	"middle_01_r",
	"middle_02_r",
	"middle_03_r",
	"pinky_01_r",
	"pinky_02_r",
	"pinky_03_r",
	"ring_01_r",
	"ring_02_r",
	"ring_03_r",
	"thumb_01_r",
	"thumb_02_r",
	"thumb_03_r",
]

const SLOT_DEFAULT_REPLACED_BONES: Dictionary = {
	"prosthetic_arm_l":
	[
		"lowerarm_l",
		"hand_l",
		"index_01_l",
		"index_02_l",
		"index_03_l",
		"middle_01_l",
		"middle_02_l",
		"middle_03_l",
		"pinky_01_l",
		"pinky_02_l",
		"pinky_03_l",
		"ring_01_l",
		"ring_02_l",
		"ring_03_l",
		"thumb_01_l",
		"thumb_02_l",
		"thumb_03_l",
	],
	"prosthetic_arm_r":
	[
		"lowerarm_r",
		"hand_r",
		"index_01_r",
		"index_02_r",
		"index_03_r",
		"middle_01_r",
		"middle_02_r",
		"middle_03_r",
		"pinky_01_r",
		"pinky_02_r",
		"pinky_03_r",
		"ring_01_r",
		"ring_02_r",
		"ring_03_r",
		"thumb_01_r",
		"thumb_02_r",
		"thumb_03_r",
	],
	"prosthetic_leg_l": ["calf_l", "foot_l", "ball_l"],
	"prosthetic_leg_r": ["calf_r", "foot_r", "ball_r"],
}

const SLOT_MASK_PATHS: Dictionary = {
	"prosthetic_arm_l": "res://assets/materials/prosthetic_masks/mask_cutout_arm_l.png",
	"prosthetic_arm_r": "res://assets/materials/prosthetic_masks/mask_cutout_arm_r.png",
	"prosthetic_leg_l": "res://assets/materials/prosthetic_masks/mask_cutout_leg_l.png",
	"prosthetic_leg_r": "res://assets/materials/prosthetic_masks/mask_cutout_leg_r.png",
}

const DEFAULT_PROSTHETIC_PROXY_TRIS := 220
const REPLACED_WEIGHT_THRESHOLD := 0.5


## True when `slot_id` is one of the 4 skinned single-sided prosthetic slots.
static func is_prosthetic_slot(slot_id: String) -> bool:
	return PROSTHETIC_SLOTS.has(slot_id.strip_edges().to_lower())


## Shared 512x512 L8 UV0 cutout mask path for prosthetic `slot_id`, or `""` if not prosthetic.
static func mask_path_for_slot(slot_id: String) -> String:
	return String(SLOT_MASK_PATHS.get(slot_id.strip_edges().to_lower(), ""))


## Default replaced skeleton bone names for prosthetic `slot_id`.
static func default_replaced_bones_for_slot(slot_id: String) -> PackedStringArray:
	var out := PackedStringArray()
	var key := slot_id.strip_edges().to_lower()
	if not SLOT_DEFAULT_REPLACED_BONES.has(key):
		return out
	for b_v in SLOT_DEFAULT_REPLACED_BONES[key] as Array:
		out.append(String(b_v))
	return out


## True when a fitted long-sleeve outer/torso garment opts into forearm-only sleeve culling
## (`cull_forearm_sleeve: true` in manifest or registered in `FITTED_SLEEVE_GARMENT_IDS`).
## Wide-sleeve robes, kimonos, hanfus, kaftans, ponchos, and short-sleeve tunics return false.
static func is_forearm_sleeve_cullable(slot: String, manifest: Dictionary = {}) -> bool:
	var sid := slot.strip_edges().to_lower()
	if sid.is_empty() or is_prosthetic_slot(sid):
		return false
	if bool(manifest.get("assistive_aid", false)):
		return false
	var rb: Variant = manifest.get("replaces_bones", [])
	if rb is Array and not (rb as Array).is_empty():
		return false
	if bool(manifest.get("cull_forearm_sleeve", false)):
		return true
	var gid := String(manifest.get("id", "")).strip_edges().to_lower()
	return not gid.is_empty() and FITTED_SLEEVE_GARMENT_IDS.has(gid)


## True when a bilateral garment in `slot` should have triangles dominated by `replaced_bones`
## culled: covers `feet`, `hands`, non-skirt `legs` (`trousers_basic`, `greaves_armored`,
## `legs_hakama`, `legs_sirwal`), and opt-in fitted-sleeve coats (`coat_tactical`, `coat_noble`,
## `doublet_bard`, `flightsuit_scifi`), while never stripping `prosthetic_*` garments, assistive
## aids, skirts (`fit_mode == "skirt"` in `legs`), or wide-sleeve robes/cultural garments.
static func is_cullable_garment(slot: String, manifest: Dictionary = {}) -> bool:
	var sid := slot.strip_edges().to_lower()
	if sid.is_empty() or is_prosthetic_slot(sid):
		return false
	if bool(manifest.get("assistive_aid", false)):
		return false
	var rb: Variant = manifest.get("replaces_bones", [])
	if rb is Array and not (rb as Array).is_empty():
		return false
	if is_forearm_sleeve_cullable(sid, manifest):
		return true
	if not CULLABLE_GARMENT_SLOTS.has(sid):
		return false
	if sid == "legs":
		var fit_mode := String(manifest.get("fit_mode", "fitted")).strip_edges().to_lower()
		if fit_mode == "skirt":
			return false
	return true


## Narrows `replaced_info` to the bones applicable to a specific garment: for opt-in
## `cull_forearm_sleeve` coats/tops, retains strictly arm bones (`lowerarm_*`, `hand_*`, fingers)
## so lower coat tails are never affected by leg prosthetics.
static func filter_replaced_info_for_garment(
	slot: String, manifest: Dictionary, replaced_info: Dictionary
) -> Dictionary:
	if replaced_info.is_empty():
		return _empty_replaced_info()
	if not is_forearm_sleeve_cullable(slot, manifest):
		return replaced_info
	var bone_set: Dictionary = {}
	var raw_bones: Variant = replaced_info.get("bones", PackedStringArray())
	var arm_l_bones: Array = SLOT_DEFAULT_REPLACED_BONES["prosthetic_arm_l"] as Array
	var arm_r_bones: Array = SLOT_DEFAULT_REPLACED_BONES["prosthetic_arm_r"] as Array
	for b_v in raw_bones:
		var bname := String(b_v)
		if arm_l_bones.has(bname) or arm_r_bones.has(bname):
			bone_set[bname] = true
	return _finalize_replaced_info(bone_set)


## Resolves the garment-scoped skeleton bone indices to cull for `(slot, manifest)`.
static func resolve_garment_replaced_bone_indices(
	slot: String, manifest: Dictionary, replaced_info: Dictionary, bone_map: Dictionary
) -> Dictionary:
	if not is_cullable_garment(slot, manifest):
		return {}
	var eff_info := filter_replaced_info_for_garment(slot, manifest, replaced_info)
	if String(eff_info.get("signature", "")).is_empty():
		return {}
	return resolve_bone_index_set(eff_info, bone_map)


## Collects the exact set of replaced bone names from equipped prosthetics in `recipe`
## (accepts a normalized `CharacterCreatorRecipe` Dictionary, a `CharacterRecipe` Resource, or a
## flat `{slot -> garment_id}` Dictionary) using manifest `replaces_bones` or canonical defaults.
## Returns `{"bones": PackedStringArray, "bone_set": Dictionary, "signature": String}`.
static func collect_replaced_bones(recipe: Variant, catalog: RefCounted = null) -> Dictionary:
	var garments: Dictionary = {}
	if recipe is CharacterRecipe:
		garments = (recipe as CharacterRecipe).equipped_garments
	elif recipe is Dictionary:
		var d := recipe as Dictionary
		if d.get("garments") is Dictionary:
			garments = d["garments"] as Dictionary
		elif d.get("equipped_garments") is Dictionary:
			garments = d["equipped_garments"] as Dictionary
		else:
			garments = d
	if garments.is_empty():
		return _empty_replaced_info()

	var bone_set: Dictionary = {}
	for slot_v in garments.keys():
		var slot := String(slot_v).strip_edges().to_lower()
		var gid := String(garments[slot_v]).strip_edges()
		if slot.is_empty() or gid.is_empty():
			continue
		var manifest: Dictionary = {}
		if catalog != null and bool(catalog.call("has_garment", gid)):
			manifest = catalog.call("get_garment", gid) as Dictionary
		_accumulate_manifest_replaced_bones(slot, manifest, bone_set)
	return _finalize_replaced_info(bone_set)


## Collects replaced bones from a `{slot -> manifest}` map (used by `CharacterAssembler`).
static func collect_replaced_bones_from_manifests(manifests_by_slot: Dictionary) -> Dictionary:
	if manifests_by_slot.is_empty():
		return _empty_replaced_info()
	var bone_set: Dictionary = {}
	for slot_v in manifests_by_slot.keys():
		var slot := String(slot_v).strip_edges().to_lower()
		var manifest := manifests_by_slot[slot_v] as Dictionary
		_accumulate_manifest_replaced_bones(slot, manifest, bone_set)
	return _finalize_replaced_info(bone_set)


## Collects replaced bones from `garment_items` inside `Mpfb2MeshOptimizer`.
static func collect_replaced_bones_from_items(garment_items: Array[Dictionary]) -> Dictionary:
	if garment_items.is_empty():
		return _empty_replaced_info()
	var bone_set: Dictionary = {}
	for item in garment_items:
		var slot := String(item.get("slot", "")).strip_edges().to_lower()
		var manifest := item.get("manifest", {}) as Dictionary
		_accumulate_manifest_replaced_bones(slot, manifest, bone_set)
	return _finalize_replaced_info(bone_set)


## Resolves `replaced_bones` (either a `collect_replaced_bones()` Dictionary, `PackedStringArray`,
## or `Array` of bone names) into `{ skeleton_bone_index (int) -> true }` using `bone_map`.
static func resolve_bone_index_set(replaced_bones: Variant, bone_map: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	if bone_map.is_empty():
		return out
	var names: Array = []
	if replaced_bones is Dictionary:
		var d := replaced_bones as Dictionary
		if d.has("bones"):
			names = Array(d["bones"])
		else:
			names = d.keys()
	elif replaced_bones is PackedStringArray:
		names = Array(replaced_bones as PackedStringArray)
	elif replaced_bones is Array:
		names = replaced_bones as Array
	for name_v in names:
		var bname := String(name_v).strip_edges()
		if bone_map.has(bname):
			out[int(bone_map[bname])] = true
	return out


## Pure CPU triangle filter & vertex compaction for one baked garment surface inside
## `Mpfb2MeshOptimizer.merge_baked_garments()`. Drops every triangle containing any vertex whose
## dominant bone (or combined weight >= 0.5) belongs to `replaced_bone_indices`.
## Returns `src_arr` untouched when zero triangles match, or `[]` when every triangle is culled.
static func cull_surface_arrays_for_replaced_bones(
	src_arr: Array, bone_remap: PackedInt32Array, replaced_bone_indices: Dictionary
) -> Array:
	if src_arr.is_empty() or replaced_bone_indices.is_empty():
		return src_arr
	var verts_v: Variant = src_arr[Mesh.ARRAY_VERTEX]
	if not (verts_v is PackedVector3Array):
		return src_arr
	var src_verts := verts_v as PackedVector3Array
	var vcount := src_verts.size()
	if vcount == 0:
		return []

	var plan := _plan_surface_cull(src_arr, vcount, bone_remap, replaced_bone_indices)
	if not bool(plan["changed"]):
		return src_arr
	var old_verts: PackedInt32Array = plan["old_verts"]
	var new_indices: PackedInt32Array = plan["new_indices"]
	if old_verts.is_empty() or new_indices.is_empty():
		return []
	return _compact_surface_arrays(src_arr, old_verts, new_indices)


## Culls triangles dominated by `replaced_bones` from a live (50-blendshape) or static garment
## `Mesh` for Character Creator preview and unmerged baked assembly. Preserves every blendshape
## target on kept vertices so live slider drags stay 100% locked while the opposite organic
## limb's boot, glove, or trouser cuff stays completely intact.
static func cull_garment_mesh_for_replaced_bones(
	src_mesh: Mesh,
	skin_binds: Array,
	bone_map: Dictionary,
	replaced_bones: Variant,
) -> ArrayMesh:
	if src_mesh == null:
		return ArrayMesh.new()
	var replaced_indices := resolve_bone_index_set(replaced_bones, bone_map)
	if replaced_indices.is_empty():
		return src_mesh as ArrayMesh if src_mesh is ArrayMesh else _copy_as_array_mesh(src_mesh)

	var remap := Mpfb2MeshOptimizer.build_bone_remap(skin_binds, bone_map)
	var out := ArrayMesh.new()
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
		var verts_v: Variant = src_arr[Mesh.ARRAY_VERTEX]
		if not (verts_v is PackedVector3Array):
			continue
		var vcount := (verts_v as PackedVector3Array).size()
		if vcount == 0:
			continue

		var plan := _plan_surface_cull(src_arr, vcount, remap, replaced_indices)
		var old_verts: PackedInt32Array = plan["old_verts"]
		var new_indices: PackedInt32Array = plan["new_indices"]
		if old_verts.is_empty() or new_indices.is_empty():
			continue

		var dst_arr := (
			_compact_surface_arrays(src_arr, old_verts, new_indices)
			if bool(plan["changed"])
			else src_arr
		)
		var flags := 0
		var b_v: Variant = dst_arr[Mesh.ARRAY_BONES]
		if b_v is PackedInt32Array and not old_verts.is_empty():
			if (b_v as PackedInt32Array).size() / old_verts.size() == 8:
				flags = Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS

		var dst_bs: Array[Array] = []
		if bs_count > 0:
			var src_bs := src_mesh.surface_get_blend_shape_arrays(s)
			if bool(plan["changed"]):
				dst_bs = _compact_blend_shape_arrays(src_bs, bs_count, vcount, old_verts)
			else:
				for bi in mini(bs_count, src_bs.size()):
					dst_bs.append(src_bs[bi] as Array)

		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, dst_arr, dst_bs, {}, flags)
		var mat := src_mesh.surface_get_material(s)
		if mat != null:
			out.surface_set_material(added_surf, mat)
		var sname := am.surface_get_name(s) if am != null else ""
		if not sname.is_empty():
			out.surface_set_name(added_surf, sname)
		added_surf += 1

	return out


## Filters a cached decimated proxy topology (`old_verts`, `indices`, `bones`, `weights`) so
## `ShadowProxy` & `TokenGhost A2` never cast a phantom organic hand or foot around a prosthetic.
## Never mutates the shared cached `topo` dictionary; returns a compacted copy when triangles drop.
static func filter_proxy_topology_for_replaced_bones(
	topo: Dictionary,
	replaced_bone_indices: Dictionary,
	bone_remap: PackedInt32Array = PackedInt32Array(),
) -> Dictionary:
	if topo.is_empty() or replaced_bone_indices.is_empty():
		return topo
	var old_verts: PackedInt32Array = topo.get("old_verts", PackedInt32Array())
	var indices: PackedInt32Array = topo.get("indices", PackedInt32Array())
	var bones: PackedInt32Array = topo.get("bones", PackedInt32Array())
	var weights: PackedFloat32Array = topo.get("weights", PackedFloat32Array())
	var nv := old_verts.size()
	if nv == 0 or indices.is_empty() or bones.is_empty() or weights.is_empty():
		return topo

	var stride := bones.size() / nv
	if stride <= 0 or weights.size() != bones.size():
		return topo
	var vert_replaced := _classify_replaced_vertices(
		bones, weights, nv, stride, bone_remap, replaced_bone_indices
	)

	var kept_tris := PackedInt32Array()
	var dropped := 0
	for ti in range(0, indices.size(), 3):
		var i0 := indices[ti]
		var i1 := indices[ti + 1]
		var i2 := indices[ti + 2]
		if vert_replaced[i0] != 0 or vert_replaced[i1] != 0 or vert_replaced[i2] != 0:
			dropped += 1
			continue
		kept_tris.append(i0)
		kept_tris.append(i1)
		kept_tris.append(i2)
	if dropped == 0:
		return topo
	if kept_tris.is_empty():
		return {}

	var local_remap := PackedInt32Array()
	local_remap.resize(nv)
	local_remap.fill(-1)
	var new_old_verts := PackedInt32Array()
	var new_indices := PackedInt32Array()
	new_indices.resize(kept_tris.size())
	var kept_local := PackedInt32Array()
	for i in kept_tris.size():
		var li := kept_tris[i]
		var ni := local_remap[li]
		if ni < 0:
			ni = kept_local.size()
			local_remap[li] = ni
			kept_local.append(li)
			new_old_verts.append(old_verts[li])
		new_indices[i] = ni

	var kn := kept_local.size()
	var new_bones := PackedInt32Array()
	var new_weights := PackedFloat32Array()
	new_bones.resize(kn * stride)
	new_weights.resize(kn * stride)
	for ni in kn:
		var ob := kept_local[ni] * stride
		var db := ni * stride
		for k in stride:
			new_bones[db + k] = bones[ob + k]
			new_weights[db + k] = weights[ob + k]

	var new_old_surfs := PackedByteArray()
	var old_surfs_v: Variant = topo.get("old_surfs", null)
	var has_surfs := (
		old_surfs_v is PackedByteArray and (old_surfs_v as PackedByteArray).size() == nv
	)
	var old_surfs: PackedByteArray = (
		old_surfs_v as PackedByteArray if has_surfs else PackedByteArray()
	)
	if has_surfs:
		new_old_surfs.resize(kn)
		for ni in kn:
			new_old_surfs[ni] = old_surfs[kept_local[ni]]

	var out_topo := {
		"old_verts": new_old_verts,
		"indices": new_indices,
		"bones": new_bones,
		"weights": new_weights,
	}
	if has_surfs:
		out_topo["old_surfs"] = new_old_surfs
	return out_topo


## Filters a flat triangle index buffer on raw `src_arr` (used by `build_shadow_ghost_proxy()`).
static func filter_indices_for_replaced_bones(
	src_arr: Array,
	indices: PackedInt32Array,
	bone_remap: PackedInt32Array,
	replaced_bone_indices: Dictionary,
) -> PackedInt32Array:
	if src_arr.is_empty() or indices.is_empty() or replaced_bone_indices.is_empty():
		return indices
	var verts_v: Variant = src_arr[Mesh.ARRAY_VERTEX]
	var bones_v: Variant = src_arr[Mesh.ARRAY_BONES]
	var weights_v: Variant = src_arr[Mesh.ARRAY_WEIGHTS]
	if (
		not (verts_v is PackedVector3Array)
		or not (bones_v is PackedInt32Array)
		or not (weights_v is PackedFloat32Array)
	):
		return indices
	var vcount := (verts_v as PackedVector3Array).size()
	var bones := bones_v as PackedInt32Array
	var weights := weights_v as PackedFloat32Array
	if vcount == 0 or bones.is_empty() or weights.size() != bones.size():
		return indices
	var stride := bones.size() / vcount
	if stride <= 0:
		return indices
	var vert_replaced := _classify_replaced_vertices(
		bones, weights, vcount, stride, bone_remap, replaced_bone_indices
	)
	var kept := PackedInt32Array()
	for ti in range(0, indices.size(), 3):
		var i0 := indices[ti]
		var i1 := indices[ti + 1]
		var i2 := indices[ti + 2]
		if vert_replaced[i0] != 0 or vert_replaced[i1] != 0 or vert_replaced[i2] != 0:
			continue
		kept.append(i0)
		kept.append(i1)
		kept.append(i2)
	return kept


## Cache key for `ProportionPelvisGroundModifier.extract_foot_sole_contacts()` incorporating
## `feet`, `prosthetic_leg_l`, and `prosthetic_leg_r` so leg prosthetics refresh sole grounding.
static func foot_contact_cache_key(
	morph_sig: String, equipped_garments: Dictionary, keep_live_morphs: bool
) -> String:
	var feet_id := String(equipped_garments.get("feet", ""))
	var leg_l_id := String(equipped_garments.get("prosthetic_leg_l", ""))
	var leg_r_id := String(equipped_garments.get("prosthetic_leg_r", ""))
	var mode := "live" if keep_live_morphs else "baked"
	if leg_l_id.is_empty() and leg_r_id.is_empty():
		return "%s|%s|%s" % [morph_sig, feet_id, mode]
	return "%s|%s|pl:%s|pr:%s|%s" % [morph_sig, feet_id, leg_l_id, leg_r_id, mode]


## Collects `BaseBody`, `feet`, `prosthetic_leg_l`, and `prosthetic_leg_r` meshes (deduplicated
## so a shared `MergedGarments` mesh is scanned once) for `extract_foot_sole_contacts()`.
static func collect_foot_sole_meshes(assembler: CharacterAssembler) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if assembler == null or not is_instance_valid(assembler):
		return out
	if assembler.body_mesh != null and is_instance_valid(assembler.body_mesh):
		out.append(assembler.body_mesh)
	for slot in ["feet", "prosthetic_leg_l", "prosthetic_leg_r"]:
		for mi in assembler.get_equipped_meshes(slot):
			if not out.has(mi):
				out.append(mi)
	return out


## Returns `"prosthetic_leg_l"` or `"prosthetic_leg_r"` when strictly ONE leg prosthetic is
## equipped (unilateral), or `""` for organic or bilateral leg-prosthetic setups.
static func unilateral_leg_prosthetic_slot(equipped_or_manifests: Dictionary) -> String:
	var has_l := _slot_is_equipped(equipped_or_manifests, "prosthetic_leg_l")
	var has_r := _slot_is_equipped(equipped_or_manifests, "prosthetic_leg_r")
	if has_l and not has_r:
		return "prosthetic_leg_l"
	if has_r and not has_l:
		return "prosthetic_leg_r"
	return ""


static func _slot_is_equipped(d: Dictionary, slot: String) -> bool:
	if not d.has(slot):
		return false
	var v: Variant = d[slot]
	if v is Dictionary:
		return not (v as Dictionary).is_empty()
	return not String(v).strip_edges().is_empty()


## Measures the morphed sole depth profile (`min_y`, `heel_y`, `ball_y`) of the kept organic
## side (`"l"` or `"r"`) of an equipped `feet` garment from its CPU surface arrays.
static func measure_footwear_sole_profile(
	surf_arrays: Array, skin_binds: Array, organic_side: String
) -> Dictionary:
	var side := organic_side.strip_edges().to_lower()
	var foot_name := "foot_%s" % side
	var ball_name := "ball_%s" % side
	var foot_bi := -1
	var ball_bi := -1
	for i in skin_binds.size():
		var bn := String((skin_binds[i] as Dictionary).get("name", ""))
		if bn == foot_name:
			foot_bi = i
		elif bn == ball_name:
			ball_bi = i
	var side_sign := 1.0 if side == "l" else -1.0
	var min_y := 999.0
	var heel_y := 999.0
	var ball_y := 999.0
	for arr_v in surf_arrays:
		if not (arr_v is Array):
			continue
		var arr := arr_v as Array
		if arr.size() <= Mesh.ARRAY_VERTEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
			continue
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var vcount := verts.size()
		if vcount == 0:
			continue
		var bones_v: Variant = arr[Mesh.ARRAY_BONES]
		var weights_v: Variant = arr[Mesh.ARRAY_WEIGHTS]
		var has_bw := (
			bones_v is PackedInt32Array
			and weights_v is PackedFloat32Array
			and (bones_v as PackedInt32Array).size() == (weights_v as PackedFloat32Array).size()
			and not (bones_v as PackedInt32Array).is_empty()
		)
		var bones: PackedInt32Array = bones_v as PackedInt32Array if has_bw else PackedInt32Array()
		var weights: PackedFloat32Array = (
			weights_v as PackedFloat32Array if has_bw else PackedFloat32Array()
		)
		var stride := bones.size() / vcount if has_bw else 0
		for vi in vcount:
			var v := verts[vi]
			if v.x * side_sign < -0.005:
				continue
			if v.y < min_y:
				min_y = v.y
			if has_bw and (foot_bi >= 0 or ball_bi >= 0):
				var wf := 0.0
				var wb := 0.0
				var base := vi * stride
				for k in mini(stride, 4):
					var w := weights[base + k]
					if w <= 0.0001:
						continue
					var b := bones[base + k]
					if b == foot_bi:
						wf += w
					elif b == ball_bi:
						wb += w
				if wf >= wb and wf > 0.30 and v.y < heel_y:
					heel_y = v.y
				elif wb > wf and wb > 0.30 and v.y < ball_y:
					ball_y = v.y
	if min_y > 10.0:
		return {"min_y": 0.0, "heel_y": 0.0, "ball_y": 0.0}
	if heel_y > 10.0:
		heel_y = min_y
	if ball_y > 10.0:
		ball_y = min_y
	return {"min_y": min_y, "heel_y": heel_y, "ball_y": ball_y}


## Computes the vertical sole drop (`<= 0.0`) and knee/ankle ramp bounds to seat a unilateral
## leg prosthetic flush with an equipped footwear garment without disturbing its knee socket.
## Ball-less peg ferrules match the footwear's lowest sole `min_y`; footed/bladed prosthetics
## match the footwear's heel-to-ball average sole plane so battlewait01/walk/run stay <= 2 mm.
static func compute_prosthetic_sole_match(
	feet_profile: Dictionary,
	pros_surf_arrays: Array,
	pros_skin_binds: Array,
	pros_side: String,
) -> Dictionary:
	var none := {"drop_y": 0.0, "knee_y": 0.42, "ankle_y": 0.10}
	if feet_profile.is_empty() or pros_surf_arrays.is_empty():
		return none
	var side := pros_side.strip_edges().to_lower()
	var ball_name := "ball_%s" % side
	var ball_bi := -1
	for i in pros_skin_binds.size():
		if String((pros_skin_binds[i] as Dictionary).get("name", "")) == ball_name:
			ball_bi = i
			break

	var pros_min_y := 999.0
	var pros_max_y := -999.0
	var has_ball := false
	for arr_v in pros_surf_arrays:
		if not (arr_v is Array):
			continue
		var arr := arr_v as Array
		if arr.size() <= Mesh.ARRAY_VERTEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
			continue
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var vcount := verts.size()
		if vcount == 0:
			continue
		var bones_v: Variant = arr[Mesh.ARRAY_BONES]
		var weights_v: Variant = arr[Mesh.ARRAY_WEIGHTS]
		var check_ball := (
			not has_ball
			and ball_bi >= 0
			and bones_v is PackedInt32Array
			and weights_v is PackedFloat32Array
			and (bones_v as PackedInt32Array).size() == (weights_v as PackedFloat32Array).size()
			and not (bones_v as PackedInt32Array).is_empty()
		)
		var bones: PackedInt32Array = (
			bones_v as PackedInt32Array if check_ball else PackedInt32Array()
		)
		var weights: PackedFloat32Array = (
			weights_v as PackedFloat32Array if check_ball else PackedFloat32Array()
		)
		var stride := bones.size() / vcount if check_ball else 0
		for vi in vcount:
			var y := verts[vi].y
			if y < pros_min_y:
				pros_min_y = y
			if y > pros_max_y:
				pros_max_y = y
			if check_ball and not has_ball and y < 0.10:
				var base := vi * stride
				for k in mini(stride, 4):
					if bones[base + k] == ball_bi and weights[base + k] >= 0.35:
						has_ball = true
						break
	if pros_min_y > 10.0 or pros_max_y <= pros_min_y + 0.10:
		return none

	var heel_y := float(feet_profile.get("heel_y", 0.0))
	var ball_y := float(feet_profile.get("ball_y", 0.0))
	var min_y := float(feet_profile.get("min_y", 0.0))
	var target_y := lerpf(heel_y, ball_y, 0.45) if has_ball else minf(min_y, minf(heel_y, ball_y))
	var drop_y := target_y - pros_min_y
	if drop_y >= -FOOTWEAR_SOLE_MATCH_MIN_DROP_M:
		return none
	drop_y = clampf(drop_y, -0.035, 0.0)
	var span := pros_max_y - pros_min_y
	return {
		"drop_y": drop_y,
		"knee_y": pros_min_y + span * PROSTHETIC_KNEE_RAMP_FRAC,
		"ankle_y": pros_min_y + span * PROSTHETIC_ANKLE_RAMP_FRAC,
	}


## Resolves unilateral footwear sole-matching (`{"slot", "drop_y", "knee_y", "ankle_y"}`)
## directly from `Mpfb2MeshOptimizer` garment_items (supports both `baked_surfaces` from sparse
## board pack and `baked_meshes` from live GLBs so sparse-vs-dense parity stays exact).
static func resolve_unilateral_sole_match_from_items(
	garment_items: Array[Dictionary]
) -> Dictionary:
	var by_slot: Dictionary = {}
	for item in garment_items:
		by_slot[String(item.get("slot", ""))] = item
	var pros_slot := unilateral_leg_prosthetic_slot(by_slot)
	if pros_slot.is_empty() or not by_slot.has("feet"):
		return {}
	var feet_item := by_slot["feet"] as Dictionary
	var pros_item := by_slot[pros_slot] as Dictionary
	var feet_surfs := _item_first_mesh_surface_arrays(feet_item)
	var pros_surfs := _item_first_mesh_surface_arrays(pros_item)
	var feet_tpls: Array = feet_item.get("tpl_entries", [])
	var pros_tpls: Array = pros_item.get("tpl_entries", [])
	if (
		feet_surfs.is_empty()
		or pros_surfs.is_empty()
		or feet_tpls.is_empty()
		or pros_tpls.is_empty()
	):
		return {}
	var pros_side := "l" if pros_slot == "prosthetic_leg_l" else "r"
	var organic_side := "r" if pros_side == "l" else "l"
	var feet_profile := measure_footwear_sole_profile(
		feet_surfs, (feet_tpls[0] as Dictionary).get("skin_binds", []) as Array, organic_side
	)
	var sole_match := compute_prosthetic_sole_match(
		feet_profile,
		pros_surfs,
		(pros_tpls[0] as Dictionary).get("skin_binds", []) as Array,
		pros_side
	)
	if float(sole_match.get("drop_y", 0.0)) >= -FOOTWEAR_SOLE_MATCH_MIN_DROP_M:
		return {}
	sole_match["slot"] = pros_slot
	return sole_match


static func _item_first_mesh_surface_arrays(item: Dictionary) -> Array:
	var baked_surfaces: Array = item.get("baked_surfaces", [])
	if not baked_surfaces.is_empty() and not (baked_surfaces[0] as Array).is_empty():
		return baked_surfaces[0] as Array
	var baked_meshes: Array = item.get("baked_meshes", [])
	if not baked_meshes.is_empty() and baked_meshes[0] is Mesh:
		var bm := baked_meshes[0] as Mesh
		var out: Array = []
		for s in bm.get_surface_count():
			out.append(bm.surface_get_arrays(s))
		return out
	return []


## Smoothly extends a baked CPU prosthetic leg surface below `knee_y` by `drop_y` (rigid below
## `ankle_y`, untouched above `knee_y` so the thigh socket cuff stays 100% sealed).
static func extend_prosthetic_leg_arrays_for_sole_drop(
	surf_arr: Array, drop_y: float, knee_y: float, ankle_y: float
) -> Array:
	if surf_arr.is_empty() or drop_y >= -FOOTWEAR_SOLE_MATCH_MIN_DROP_M:
		return surf_arr
	var verts_v: Variant = surf_arr[Mesh.ARRAY_VERTEX]
	if not (verts_v is PackedVector3Array):
		return surf_arr
	var src_verts := verts_v as PackedVector3Array
	var span := maxf(knee_y - ankle_y, 0.05)
	var dst_verts := src_verts.duplicate()
	for vi in dst_verts.size():
		var v := dst_verts[vi]
		if v.y < knee_y:
			var t := clampf((knee_y - v.y) / span, 0.0, 1.0)
			v.y += drop_y * t
			dst_verts[vi] = v
	var out_arr := surf_arr.duplicate()
	out_arr[Mesh.ARRAY_VERTEX] = dst_verts
	return out_arr


## Smoothly extends a live 50-blendshape (or static) prosthetic leg `Mesh` below `knee_y` by
## `drop_y`, preserving all blendshape deltas so live Character Creator preview matches board bake.
static func extend_live_prosthetic_leg_mesh_for_sole_drop(
	src_mesh: Mesh, drop_y: float, knee_y: float = 0.0, ankle_y: float = 0.0
) -> ArrayMesh:
	if src_mesh == null:
		return ArrayMesh.new()
	if drop_y >= -FOOTWEAR_SOLE_MATCH_MIN_DROP_M:
		return src_mesh as ArrayMesh if src_mesh is ArrayMesh else _copy_as_array_mesh(src_mesh)

	var eff_knee := knee_y
	var eff_ankle := ankle_y
	if eff_knee <= 0.0:
		var min_y := 999.0
		var max_y := -999.0
		for s in src_mesh.get_surface_count():
			var sarr := src_mesh.surface_get_arrays(s)
			if sarr.size() > Mesh.ARRAY_VERTEX and sarr[Mesh.ARRAY_VERTEX] is PackedVector3Array:
				for v in sarr[Mesh.ARRAY_VERTEX] as PackedVector3Array:
					if v.y < min_y:
						min_y = v.y
					if v.y > max_y:
						max_y = v.y
		if min_y < 10.0 and max_y > min_y + 0.10:
			var yspan := max_y - min_y
			eff_knee = min_y + yspan * PROSTHETIC_KNEE_RAMP_FRAC
			eff_ankle = min_y + yspan * PROSTHETIC_ANKLE_RAMP_FRAC
		else:
			eff_knee = 0.42
			eff_ankle = 0.10

	var am := src_mesh as ArrayMesh
	var bs_count: int = am.get_blend_shape_count() if am != null else 0
	var bs_mode: Mesh.BlendShapeMode = (
		am.blend_shape_mode if am != null else Mesh.BLEND_SHAPE_MODE_NORMALIZED
	)
	var is_norm := bs_mode == Mesh.BLEND_SHAPE_MODE_NORMALIZED
	var span := maxf(eff_knee - eff_ankle, 0.05)

	var out := ArrayMesh.new()
	out.blend_shape_mode = bs_mode
	for bi in bs_count:
		out.add_blend_shape(am.get_blend_shape_name(bi))

	for s in src_mesh.get_surface_count():
		var src_arr := src_mesh.surface_get_arrays(s)
		if src_arr.is_empty():
			continue
		var src_verts: PackedVector3Array = src_arr[Mesh.ARRAY_VERTEX]
		var vcount := src_verts.size()
		var dys := PackedFloat32Array()
		dys.resize(vcount)
		var dst_verts := src_verts.duplicate()
		for vi in vcount:
			var y := src_verts[vi].y
			if y < eff_knee:
				var dy := drop_y * clampf((eff_knee - y) / span, 0.0, 1.0)
				dys[vi] = dy
				var v := dst_verts[vi]
				v.y += dy
				dst_verts[vi] = v
		var dst_arr := src_arr.duplicate()
		dst_arr[Mesh.ARRAY_VERTEX] = dst_verts

		var flags := 0
		var b_v: Variant = dst_arr[Mesh.ARRAY_BONES]
		if b_v is PackedInt32Array and vcount > 0:
			if (b_v as PackedInt32Array).size() / vcount == 8:
				flags = Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS

		var dst_bs: Array[Array] = []
		if bs_count > 0:
			var src_bs := src_mesh.surface_get_blend_shape_arrays(s)
			for bi in mini(bs_count, src_bs.size()):
				var bsa := (src_bs[bi] as Array).duplicate()
				if is_norm:
					var bv_v: Variant = bsa[Mesh.ARRAY_VERTEX]
					if bv_v is PackedVector3Array and (bv_v as PackedVector3Array).size() == vcount:
						var dbv := (bv_v as PackedVector3Array).duplicate()
						for vi in vcount:
							var dy := dys[vi]
							if dy != 0.0:
								var pv := dbv[vi]
								pv.y += dy
								dbv[vi] = pv
						bsa[Mesh.ARRAY_VERTEX] = dbv
				dst_bs.append(bsa)

		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, dst_arr, dst_bs, {}, flags)
		var mat := src_mesh.surface_get_material(s)
		if mat != null:
			out.surface_set_material(s, mat)
		var sname := am.surface_get_name(s) if am != null else ""
		if not sname.is_empty():
			out.surface_set_name(s, sname)

	return out


## Returns true when an equipped prosthetic on `side` (`"l"` or `"r"`) declares
## `skip_finger_grip: true` (e.g. non-fingered hook hands), suppressing finger-curl grip poses.
static func should_skip_finger_grip(
	equipped_garments: Dictionary, side: String, catalog: RefCounted = null
) -> bool:
	var slot := "prosthetic_arm_%s" % side.strip_edges().to_lower()
	var gid := String(equipped_garments.get(slot, "")).strip_edges()
	if gid.is_empty() or catalog == null or not bool(catalog.call("has_garment", gid)):
		return false
	var manifest := catalog.call("get_garment", gid) as Dictionary
	return bool(manifest.get("skip_finger_grip", false))


static func _empty_replaced_info() -> Dictionary:
	return {"bones": PackedStringArray(), "bone_set": {}, "signature": ""}


static func _accumulate_manifest_replaced_bones(
	slot: String, manifest: Dictionary, out_set: Dictionary
) -> void:
	var raw: Variant = manifest.get("replaces_bones", [])
	var added_explicit := false
	if raw is Array:
		for b_v in raw as Array:
			var bname := String(b_v).strip_edges()
			if bname.is_empty():
				continue
			out_set[bname] = true
			added_explicit = true
			if bname == "hand_l":
				for fb in LEFT_FINGER_BONES:
					out_set[fb] = true
			elif bname == "hand_r":
				for fb in RIGHT_FINGER_BONES:
					out_set[fb] = true
	if not added_explicit and SLOT_DEFAULT_REPLACED_BONES.has(slot):
		for b_v in SLOT_DEFAULT_REPLACED_BONES[slot] as Array:
			out_set[String(b_v)] = true


static func _finalize_replaced_info(bone_set: Dictionary) -> Dictionary:
	if bone_set.is_empty():
		return _empty_replaced_info()
	var keys: Array = bone_set.keys()
	keys.sort()
	var bones := PackedStringArray()
	for k in keys:
		bones.append(String(k))
	return {
		"bones": bones,
		"bone_set": bone_set,
		"signature": ",".join(bones),
	}


static func _classify_replaced_vertices(
	bones: PackedInt32Array,
	weights: PackedFloat32Array,
	vcount: int,
	stride: int,
	bone_remap: PackedInt32Array,
	replaced_bone_indices: Dictionary,
) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(vcount)
	var remap_len := bone_remap.size()
	for vi in vcount:
		var base := vi * stride
		var dom_bone := -1
		var dom_w := -1.0
		var replaced_w := 0.0
		for k in stride:
			var w := weights[base + k]
			if w <= 0.0001:
				continue
			var raw_b := bones[base + k]
			var skel_b := (
				bone_remap[raw_b] if (remap_len > 0 and raw_b >= 0 and raw_b < remap_len) else raw_b
			)
			if w > dom_w:
				dom_w = w
				dom_bone = skel_b
			if replaced_bone_indices.has(skel_b):
				replaced_w += w
		out[vi] = (
			1
			if (replaced_bone_indices.has(dom_bone) or replaced_w >= REPLACED_WEIGHT_THRESHOLD)
			else 0
		)
	return out


static func _plan_surface_cull(
	src_arr: Array,
	vcount: int,
	bone_remap: PackedInt32Array,
	replaced_bone_indices: Dictionary,
) -> Dictionary:
	var bones_v: Variant = src_arr[Mesh.ARRAY_BONES]
	var weights_v: Variant = src_arr[Mesh.ARRAY_WEIGHTS]
	var src_indices := _resolve_indices(src_arr, vcount)
	if (
		not (bones_v is PackedInt32Array)
		or not (weights_v is PackedFloat32Array)
		or src_indices.is_empty()
	):
		return _unchanged_plan(vcount, src_indices)
	var bones := bones_v as PackedInt32Array
	var weights := weights_v as PackedFloat32Array
	if bones.is_empty() or weights.size() != bones.size():
		return _unchanged_plan(vcount, src_indices)
	var stride := bones.size() / vcount
	if stride <= 0:
		return _unchanged_plan(vcount, src_indices)

	var vert_replaced := _classify_replaced_vertices(
		bones, weights, vcount, stride, bone_remap, replaced_bone_indices
	)

	var kept_raw := PackedInt32Array()
	var dropped := 0
	for ti in range(0, src_indices.size(), 3):
		var i0 := src_indices[ti]
		var i1 := src_indices[ti + 1]
		var i2 := src_indices[ti + 2]
		if vert_replaced[i0] != 0 or vert_replaced[i1] != 0 or vert_replaced[i2] != 0:
			dropped += 1
			continue
		kept_raw.append(i0)
		kept_raw.append(i1)
		kept_raw.append(i2)

	if dropped == 0:
		return _unchanged_plan(vcount, src_indices)
	if kept_raw.is_empty():
		return {
			"changed": true,
			"old_verts": PackedInt32Array(),
			"new_indices": PackedInt32Array(),
		}

	var remap := PackedInt32Array()
	remap.resize(vcount)
	remap.fill(-1)
	var old_verts := PackedInt32Array()
	var new_indices := PackedInt32Array()
	new_indices.resize(kept_raw.size())
	for i in kept_raw.size():
		var oi := kept_raw[i]
		var ni := remap[oi]
		if ni < 0:
			ni = old_verts.size()
			remap[oi] = ni
			old_verts.append(oi)
		new_indices[i] = ni

	return {"changed": true, "old_verts": old_verts, "new_indices": new_indices}


static func _unchanged_plan(vcount: int, src_indices: PackedInt32Array) -> Dictionary:
	var old_verts := PackedInt32Array()
	old_verts.resize(vcount)
	for vi in vcount:
		old_verts[vi] = vi
	return {"changed": false, "old_verts": old_verts, "new_indices": src_indices}


static func _resolve_indices(src_arr: Array, vcount: int) -> PackedInt32Array:
	var idx_v: Variant = src_arr[Mesh.ARRAY_INDEX]
	if idx_v is PackedInt32Array and not (idx_v as PackedInt32Array).is_empty():
		return idx_v as PackedInt32Array
	var seq := PackedInt32Array()
	seq.resize(vcount)
	for i in vcount:
		seq[i] = i
	return seq


static func _compact_surface_arrays(
	src_arr: Array, old_verts: PackedInt32Array, new_indices: PackedInt32Array
) -> Array:
	var src_verts: PackedVector3Array = src_arr[Mesh.ARRAY_VERTEX]
	var vcount := src_verts.size()
	var nv := old_verts.size()
	var dst_arr: Array = []
	dst_arr.resize(Mesh.ARRAY_MAX)

	var dst_v := PackedVector3Array()
	dst_v.resize(nv)
	for ni in nv:
		dst_v[ni] = src_verts[old_verts[ni]]
	dst_arr[Mesh.ARRAY_VERTEX] = dst_v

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

	var src_u_v: Variant = src_arr[Mesh.ARRAY_TEX_UV]
	if src_u_v is PackedVector2Array and (src_u_v as PackedVector2Array).size() == vcount:
		var src_u := src_u_v as PackedVector2Array
		var dst_u := PackedVector2Array()
		dst_u.resize(nv)
		for ni in nv:
			dst_u[ni] = src_u[old_verts[ni]]
		dst_arr[Mesh.ARRAY_TEX_UV] = dst_u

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
				for k in stride:
					db[di + k] = sb[oi + k]
					dw[di + k] = sw[oi + k]
			dst_arr[Mesh.ARRAY_BONES] = db
			dst_arr[Mesh.ARRAY_WEIGHTS] = dw

	dst_arr[Mesh.ARRAY_INDEX] = new_indices
	return dst_arr


static func _compact_blend_shape_arrays(
	src_bs: Array[Array], bs_count: int, vcount: int, old_verts: PackedInt32Array
) -> Array[Array]:
	var dst_bs: Array[Array] = []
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
				dbv[ni] = bv[old_verts[ni]]
			out_bsa[Mesh.ARRAY_VERTEX] = dbv
		var bn_v: Variant = bsa[Mesh.ARRAY_NORMAL]
		if bn_v is PackedVector3Array and (bn_v as PackedVector3Array).size() == vcount:
			var bn := bn_v as PackedVector3Array
			var dbn := PackedVector3Array()
			dbn.resize(nv)
			for ni in nv:
				dbn[ni] = bn[old_verts[ni]]
			out_bsa[Mesh.ARRAY_NORMAL] = dbn
		var bt_v: Variant = bsa[Mesh.ARRAY_TANGENT]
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
	return dst_bs


static func _copy_as_array_mesh(src_mesh: Mesh) -> ArrayMesh:
	var out := ArrayMesh.new()
	for s in src_mesh.get_surface_count():
		var arr := src_mesh.surface_get_arrays(s)
		if arr.is_empty():
			continue
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		var mat := src_mesh.surface_get_material(s)
		if mat != null:
			out.surface_set_material(out.get_surface_count() - 1, mat)
	return out
