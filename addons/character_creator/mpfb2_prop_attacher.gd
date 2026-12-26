class_name Mpfb2PropAttacher
extends RefCounted

## Rigid 1-bone prop mounting & board-token merge baker for MPFB2 avatars (Wave 10).
##
## Hybrid dual-path architecture:
##   1. Character Creator live preview (`keep_live_morphs = true`): instant < 1 ms
##      `BoneAttachment3D` mounting on canonical UE/GameRig bones (`hand_r`, `hand_l`,
##      `lowerarm_l`, `head`, `spine_03`, `pelvis`) with live slider-driven anchor
##      offsets (`build`, `power`, `stout`, equipped `armor`/`outer` layer padding).
##   2. Finalized board tokens (`keep_live_morphs = false`): transforms each rigid prop
##      into morphed character bind space at its exact bone global rest pose, assigns 100%
##      single-bone skinning to that bone, encodes `UV2.y = -1.0` (supine `down01` floor
##      clamp sentinel with 0.0 hem sway), and merges directly into `MergedGarments` +
##      `ShadowProxy`/`GhostProxy` for +0 extra draw calls and +0 extra SceneTree nodes!

const LIVE_ATTACHMENT_PREFIX := "PropMount_"
const LIVE_MESH_PREFIX := "Prop_"
const RIGID_PROP_FLOOR_CLAMP_UV2_Y := -1.0

static var _shared_catalog: PropCatalog = null


## Shared PropCatalog singleton scanning res://assets/props/*/*.json on first use.
static func shared_catalog() -> PropCatalog:
	if _shared_catalog == null:
		_shared_catalog = PropCatalog.new()
		_shared_catalog.load_catalog()
	return _shared_catalog


static func clear_caches() -> void:
	_shared_catalog = null
	Mpfb2PropCache.clear_caches()


## Deterministic bone-local anchor Transform3D matching Blender validate_garments.py 1:1.
## Scales spine_03 back depth by build/power/stout + equipped armor/outer layers so backpacks
## and wings never clip Stout Dwarf, Heavy Hero, Plate Cuirass, or Traveler Cloak.
static func compute_prop_anchor_transform(
	manifest: Dictionary, sliders: Dictionary, equipped_garments: Dictionary
) -> Transform3D:
	var off_arr: Array = manifest.get("anchor_offset", [0.0, 0.0, 0.0])
	var offset := (
		Vector3(float(off_arr[0]), float(off_arr[1]), float(off_arr[2]))
		if off_arr.size() >= 3
		else Vector3.ZERO
	)
	var rot_arr: Array = manifest.get("anchor_rot_deg", [0.0, 0.0, 0.0])
	var rot_rad := (
		Vector3(
			deg_to_rad(float(rot_arr[0])),
			deg_to_rad(float(rot_arr[1])),
			deg_to_rad(float(rot_arr[2]))
		)
		if rot_arr.size() >= 3
		else Vector3.ZERO
	)

	var bone := String(manifest.get("attach_bone", ""))
	var slot := String(manifest.get("slot", ""))
	var prop_id := String(manifest.get("id", ""))
	var build := clampf(float(sliders.get("build", 0.0)), -1.0, 1.0)
	var stature := clampf(float(sliders.get("stature", 0.0)), -1.0, 1.0)
	var power := clampf(float(sliders.get("power", 0.25)), 0.0, 1.0)
	var lineage := clampf(float(sliders.get("lineage", 0.0)), -1.0, 1.0)
	var stout := maxf(0.0, lineage)
	var elf_t := maxf(0.0, -lineage)
	var bulk := maxf(0.0, 0.55 * maxf(build, 0.0) + 0.35 * power + 0.45 * stout)

	var has_armor := equipped_garments.has("armor")
	var torso_id := String(equipped_garments.get("torso", ""))
	var has_flowing_robe := (
		torso_id in ["robe_archmage", "torso_kaftan", "torso_hanfu", "torso_kimono"]
	)
	var outer_id := String(equipped_garments.get("outer", ""))
	var has_poncho := outer_id == "outer_poncho"
	var has_cloak := outer_id == "cloak_traveler" or outer_id.begins_with("cape_")
	var has_coat := not outer_id.is_empty() and not has_cloak and not has_poncho

	var scale_vec := Vector3.ONE
	if bone == "spine_03" and slot == "back_item":
		var base_z := minf(offset.z, -0.078)
		var pad_z := 0.024 * bulk
		if has_armor:
			pad_z += 0.036 + 0.012 * bulk
		if has_cloak:
			pad_z += 0.072
		elif has_poncho:
			pad_z += 0.042
		elif has_coat:
			pad_z += 0.024
		offset = Vector3(offset.x, offset.y + 0.008 * stout, base_z - pad_z)
	elif bone == "hand_r" and slot == "weapon_main" and prop_id.ends_with("_cane"):
		# Scale mobility canes smoothly with stature and Stout Dwarf proportions so shafts stay
		# above y = 0 during upright stances and walk cycles without shrinking palm grip fit.
		var cane_len := clampf(1.0 + 0.18 * stature - 0.26 * stout, 0.66, 1.16)
		scale_vec = Vector3(cane_len, cane_len, cane_len)
	elif bone == "lowerarm_l" and slot == "weapon_offhand":
		offset = Vector3(offset.x - 0.014 * bulk, offset.y, offset.z)
	elif (
		(bone == "lowerarm_r" and slot == "aid_crutch_r")
		or (bone == "lowerarm_l" and slot == "aid_crutch_l")
	):
		# Open forearm crutch cuff radially around bone Y for Heavy/Stout arms and scale shaft
		# length along bone Y with stature/stoutness so tips stay clear of y = 0 in idle & walk.
		var cuff_rad := 1.0 + 0.06 * bulk
		var crutch_len := clampf(1.0 + 0.18 * stature - 0.24 * stout, 0.68, 1.16)
		scale_vec = Vector3(cuff_rad, crutch_len, cuff_rad)
		offset = Vector3(offset.x, offset.y + (1.0 - crutch_len) * 0.065, offset.z)
	elif bone == "pelvis" and (slot == "aid_body" or slot == "hip_item"):
		# Clear hip/waist medical & comfort gear cleanly across Heavy, Stout, Robed, and Armored builds.
		var hip_pad := (
			0.018 * bulk + (0.012 if has_armor else 0.0) + (0.024 if has_flowing_robe else 0.0)
		)
		if absf(offset.x) > 0.001:
			offset = Vector3(offset.x + signf(offset.x) * hip_pad, offset.y, offset.z)
		else:
			scale_vec = Vector3(
				1.0 + 0.10 * bulk + (0.06 if has_armor else 0.0), 1.0, 1.0 + 0.08 * bulk
			)
	elif bone == "head":
		# Matches H4 head morph scaling (X: +7.2% stout, Y: -1.5% stout, Z: +4.0% stout) so rigid
		# hats, eyewear, masks, earrings, hearing aids, and horns stay locked across all archetypes.
		scale_vec = Vector3(
			1.0 + 0.072 * stout + 0.005 * maxf(build, 0.0),
			1.0 - 0.015 * stout,
			1.0 + 0.040 * stout + 0.004 * maxf(build, 0.0)
		)
		if slot == "ear_accessory" and elf_t > 0.0:
			# Seat ear accessories slightly down/back at the mastoid root to clear pointed elf pinnae.
			offset += Vector3(0.0, -0.0025 * elf_t, -0.003 * elf_t)

	var basis := Basis.from_euler(rot_rad, EULER_ORDER_YXZ) * Basis.from_scale(scale_vec)
	return Transform3D(basis, offset)


## Computes deterministic sorted garment slot signature for view cache keys.
static func garment_signature(garments: Dictionary) -> String:
	if garments.is_empty():
		return ""
	var slots: Array = garments.keys()
	slots.sort()
	var parts := PackedStringArray()
	for s in slots:
		var gid := String(garments[s]).strip_edges()
		if not gid.is_empty():
			parts.append("%s=%s" % [String(s), gid])
	return ";".join(parts)


## Applies semantic color, face-mark, garment, and prop tints onto `assembler` in place.
static func apply_view_tints(
	assembler: CharacterAssembler,
	colors: Dictionary,
	mat_tints: Dictionary,
	prop_tints: Dictionary,
	norm: Dictionary
) -> void:
	assembler.set_skin_color(colors["skin"] as Color)
	assembler.set_eye_color(colors["eyes"] as Color)
	assembler.set_eyebrow_color(colors["eyebrows"] as Color)
	assembler.set_face_style(
		CharacterCreatorRecipe.face_style_index(
			String(norm.get("face_style", CharacterCreatorRecipe.DEFAULT_FACE_STYLE))
		)
	)
	assembler.set_face_mark(
		CharacterCreatorRecipe.face_mark_index(String(norm.get("face_mark", ""))),
		colors["face_mark"] as Color
	)
	if assembler.is_surfaces_merged():
		assembler.refresh_merged_tints(mat_tints, {}, prop_tints)
		return
	for gid_v in mat_tints.keys():
		var gid := String(gid_v)
		var sub: Dictionary = mat_tints[gid_v]
		for mname_v in sub.keys():
			assembler.set_garment_material_tint(gid, String(mname_v), sub[mname_v] as Color)
	update_live_prop_tints(assembler, prop_tints, assembler.get_shading_mode())


## Appends rigid-prop hosting meshes (`MergedGarments` or live props) to `out` for supine floor clamp.
static func append_prop_floor_clamp_meshes(
	assembler: CharacterAssembler, equipped_props: Dictionary, out: Array[MeshInstance3D]
) -> void:
	if equipped_props.is_empty() or assembler == null or not is_instance_valid(assembler):
		return
	if assembler._merged_garments_mesh != null and not out.has(assembler._merged_garments_mesh):
		out.append(assembler._merged_garments_mesh)
	for pmi in get_live_prop_meshes(assembler):
		if not out.has(pmi):
			out.append(pmi)


## Deterministic cache signature for equipped rigid props + dynamic anchor dependencies.
static func prop_signature(
	equipped_props: Dictionary, sliders: Dictionary, equipped_garments: Dictionary
) -> String:
	if equipped_props.is_empty():
		return ""
	var slots: Array = equipped_props.keys()
	slots.sort()
	var parts := PackedStringArray()
	for s in slots:
		var pid := String(equipped_props[s]).strip_edges()
		if not pid.is_empty():
			parts.append("%s=%s" % [String(s), pid])
	if parts.is_empty():
		return ""
	var has_armor := 1 if equipped_garments.has("armor") else 0
	var torso_id := String(equipped_garments.get("torso", ""))
	var has_robe := (
		1 if torso_id in ["robe_archmage", "torso_kaftan", "torso_hanfu", "torso_kimono"] else 0
	)
	var outer_id := String(equipped_garments.get("outer", ""))
	var b := roundi(clampf(float(sliders.get("build", 0.0)), -1.0, 1.0) * 100.0)
	var st := roundi(clampf(float(sliders.get("stature", 0.0)), -1.0, 1.0) * 100.0)
	var p := roundi(clampf(float(sliders.get("power", 0.25)), 0.0, 1.0) * 100.0)
	var l := roundi(clampf(float(sliders.get("lineage", 0.0)), -1.0, 1.0) * 100.0)
	return (
		"%s|a%d|r%d|o%s|s%d,%d,%d,%d"
		% [";".join(parts), has_armor, has_robe, outer_id, b, st, p, l]
	)


## Deterministic tint cache signature for equipped rigid props.
static func prop_tint_signature(
	equipped_props: Dictionary, prop_material_tints: Dictionary
) -> String:
	if equipped_props.is_empty():
		return ""
	var slots: Array = equipped_props.keys()
	slots.sort()
	var parts := PackedStringArray()
	for s in slots:
		var pid := String(equipped_props[s]).strip_edges()
		if pid.is_empty():
			continue
		var mt: Dictionary = (
			prop_material_tints[pid] as Dictionary
			if (prop_material_tints.has(pid) and prop_material_tints[pid] is Dictionary)
			else {}
		)
		var mkeys: Array = mt.keys()
		mkeys.sort()
		var sub := PackedStringArray()
		for k in mkeys:
			if mt[k] is Color:
				sub.append("%s=%s" % [String(k), (mt[k] as Color).to_html(false)])
		parts.append("%s:%s" % [pid, ",".join(sub)])
	return ";".join(parts)


## Populates a `CharacterRecipe` from a normalized `CharacterCreatorRecipe` Dictionary,
## applying `hair_mode` (`hide` / `tuck`) and resolving semantic prop & face-mark colors.
static func build_addon_recipe(
	norm: Dictionary, morphs: Dictionary, colors: Dictionary, garment_mat_tints: Dictionary
) -> CharacterRecipe:
	var cat := shared_catalog()
	var next_garments: Dictionary = (norm.get("garments", {}) as Dictionary).duplicate(true)
	if next_garments.has("hair") and CharacterCreatorRecipe.should_hide_hair(norm, "", cat):
		next_garments.erase("hair")

	var addon_recipe := CharacterRecipe.new()
	addon_recipe.preset_name = String(
		norm.get("archetype", CharacterCreatorRecipe.DEFAULT_ARCHETYPE)
	)
	addon_recipe.skin_color = colors["skin"] as Color
	addon_recipe.eye_color = colors["eyes"] as Color
	addon_recipe.eyebrow_color = colors["eyebrows"] as Color
	addon_recipe.shading_mode = MaterialLibrary.SHADING_TTSIM_PAINTED
	addon_recipe.morph_weights = morphs
	addon_recipe.equipped_garments = next_garments
	addon_recipe.garment_material_tints = garment_mat_tints
	addon_recipe.equipped_props = (norm.get("props", {}) as Dictionary).duplicate(true)
	addon_recipe.prop_material_tints = CharacterCreatorRecipe.resolve_prop_material_tints(norm, cat)
	addon_recipe.face_style = String(
		norm.get("face_style", CharacterCreatorRecipe.DEFAULT_FACE_STYLE)
	)
	addon_recipe.face_mark = String(norm.get("face_mark", ""))
	addon_recipe.face_mark_color = colors.get("face_mark", Color(0.659, 0.267, 0.220, 1.0)) as Color
	addon_recipe.sliders = (norm.get("sliders", {}) as Dictionary).duplicate(true)
	return addon_recipe


## Syncs Wave 10/11 face mark, face style, and additive hand grip curl onto view controllers.
static func sync_view_controllers(
	norm: Dictionary,
	colors: Dictionary,
	expression_controller: RefCounted,
	living_modifier: SkeletonModifier3D
) -> void:
	var mark_idx := CharacterCreatorRecipe.face_mark_index(String(norm.get("face_mark", "")))
	var style_idx := CharacterCreatorRecipe.face_style_index(
		String(norm.get("face_style", CharacterCreatorRecipe.DEFAULT_FACE_STYLE))
	)
	if expression_controller != null:
		expression_controller.call("set_face_style_index", style_idx)
		expression_controller.call("set_face_mark_index", mark_idx)
	if living_modifier != null and is_instance_valid(living_modifier):
		var hands := resolve_grip_hands(norm.get("props", {}) as Dictionary)
		var gmap: Dictionary = norm.get("garments", {}) as Dictionary
		var gcat: RefCounted = CharacterCreatorRecipe._get_garment_catalog()
		var right_grip := (
			bool(hands["right"]) and not Mpfb2LimbCuller.should_skip_finger_grip(gmap, "r", gcat)
		)
		var left_grip := (
			bool(hands["left"]) and not Mpfb2LimbCuller.should_skip_finger_grip(gmap, "l", gcat)
		)
		living_modifier.call("set_grip_hands", right_grip, left_grip)
	var _unused_colors := colors


## Determines whether right (`hand_r`) and/or left (`hand_l`) fingers should curl into a weapon grip.
static func resolve_grip_hands(
	equipped_props: Dictionary, catalog: PropCatalog = null
) -> Dictionary:
	var cat := catalog if catalog != null else shared_catalog()
	var right_held := false
	var left_held := false
	for slot_v in equipped_props.keys():
		var pid := String(equipped_props[slot_v]).strip_edges()
		if pid.is_empty():
			continue
		var manifest: Dictionary = cat.get_prop(pid) if cat != null and cat.has_prop(pid) else {}
		var bone := String(manifest.get("attach_bone", ""))
		var grip := String(manifest.get("grip_style", ""))
		if grip == "none" or grip == "forearm_shield":
			continue
		var slot_s := String(slot_v)
		if (
			bone == "hand_r"
			or slot_s == "aid_crutch_r"
			or (bone.is_empty() and slot_s == "weapon_main")
		):
			right_held = true
		elif bone == "hand_l" or slot_s == "aid_crutch_l":
			left_held = true
	return {"right": right_held, "left": left_held}


## Attaches live `< 1 ms` `BoneAttachment3D` rigid props for Character Creator preview mode.
static func attach_live_props(
	assembler: CharacterAssembler,
	equipped_props: Dictionary,
	prop_material_tints: Dictionary,
	sliders: Dictionary,
	equipped_garments: Dictionary,
	shading_mode: String = CharacterRecipe.SHADING_TTSIM_PAINTED,
	catalog: PropCatalog = null
) -> Array[MeshInstance3D]:
	clear_live_props(assembler)
	var out: Array[MeshInstance3D] = []
	if assembler == null or assembler.skeleton == null or equipped_props.is_empty():
		return out

	var skel := assembler.skeleton
	var cat := catalog if catalog != null else shared_catalog()
	var slots: Array = equipped_props.keys()
	slots.sort()

	for slot_v in slots:
		var pid := String(equipped_props[slot_v]).strip_edges()
		if pid.is_empty() or not cat.has_prop(pid):
			continue
		var manifest := cat.get_prop(pid)
		var bone_name := String(manifest.get("attach_bone", ""))
		if skel.find_bone(bone_name) < 0:
			continue
		var glb_path := String(manifest.get("glb_path", ""))
		var tpl := Mpfb2PropCache.get_prop_template(glb_path)
		if tpl.is_empty():
			continue
		var vmesh := tpl.get("visual_mesh") as ArrayMesh
		if vmesh == null or vmesh.get_surface_count() == 0:
			continue

		var ba := _get_or_create_bone_attachment(skel, bone_name)
		var mi := MeshInstance3D.new()
		mi.name = "%s%s" % [LIVE_MESH_PREFIX, pid]
		mi.mesh = vmesh
		mi.transform = compute_prop_anchor_transform(manifest, sliders, equipped_garments)
		mi.extra_cull_margin = 1.5
		mi.set_meta(&"prop_id", pid)
		mi.set_meta(&"prop_slot", String(slot_v))
		ba.add_child(mi)

		var tints: Dictionary = (
			prop_material_tints[pid] as Dictionary
			if (prop_material_tints.has(pid) and prop_material_tints[pid] is Dictionary)
			else {}
		)
		_apply_live_prop_materials(mi, manifest, tints, shading_mode)
		out.append(mi)

	return out


## Updates live `BoneAttachment3D` prop transforms in `< 0.05 ms` on slider or layer edits.
static func update_live_prop_transforms(
	assembler: CharacterAssembler,
	equipped_props: Dictionary,
	sliders: Dictionary,
	equipped_garments: Dictionary,
	catalog: PropCatalog = null
) -> void:
	if assembler == null or assembler.skeleton == null:
		return
	var cat := catalog if catalog != null else shared_catalog()
	for child in assembler.skeleton.get_children():
		if not (child is BoneAttachment3D) or not child.name.begins_with(LIVE_ATTACHMENT_PREFIX):
			continue
		for pchild in child.get_children():
			if not (pchild is MeshInstance3D) or not pchild.has_meta(&"prop_id"):
				continue
			var pid := String(pchild.get_meta(&"prop_id"))
			if cat.has_prop(pid):
				var manifest := cat.get_prop(pid)
				(pchild as MeshInstance3D).transform = compute_prop_anchor_transform(
					manifest, sliders, equipped_garments
				)
	var _unused := equipped_props


## Updates live prop material tints without detaching or rebuilding meshes.
static func update_live_prop_tints(
	assembler: CharacterAssembler,
	prop_material_tints: Dictionary,
	shading_mode: String = CharacterRecipe.SHADING_TTSIM_PAINTED,
	catalog: PropCatalog = null
) -> void:
	if assembler == null or assembler.skeleton == null:
		return
	var cat := catalog if catalog != null else shared_catalog()
	for child in assembler.skeleton.get_children():
		if not (child is BoneAttachment3D) or not child.name.begins_with(LIVE_ATTACHMENT_PREFIX):
			continue
		for pchild in child.get_children():
			if not (pchild is MeshInstance3D) or not pchild.has_meta(&"prop_id"):
				continue
			var pid := String(pchild.get_meta(&"prop_id"))
			if cat.has_prop(pid):
				var tints: Dictionary = (
					prop_material_tints[pid] as Dictionary
					if (prop_material_tints.has(pid) and prop_material_tints[pid] is Dictionary)
					else {}
				)
				_apply_live_prop_materials(
					pchild as MeshInstance3D, cat.get_prop(pid), tints, shading_mode
				)


## Frees all live preview `BoneAttachment3D` prop mounts cleanly (0 orphans).
static func clear_live_props(assembler: CharacterAssembler) -> void:
	if assembler == null or assembler.skeleton == null:
		return
	var to_remove: Array[Node] = []
	for child in assembler.skeleton.get_children():
		if child is BoneAttachment3D and child.name.begins_with(LIVE_ATTACHMENT_PREFIX):
			to_remove.append(child)
	for ba in to_remove:
		for pchild in ba.get_children():
			if pchild is MeshInstance3D:
				CharacterAssembler._clear_mesh_overrides(pchild as MeshInstance3D)
			ba.remove_child(pchild)
			pchild.free()
		assembler.skeleton.remove_child(ba)
		ba.free()


## Collects live preview prop `MeshInstance3D` nodes for ambient/hidden/tint passes.
static func get_live_prop_meshes(assembler: CharacterAssembler) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if assembler == null or assembler.skeleton == null:
		return out
	for child in assembler.skeleton.get_children():
		if child is BoneAttachment3D and child.name.begins_with(LIVE_ATTACHMENT_PREFIX):
			for pchild in child.get_children():
				if pchild is MeshInstance3D and is_instance_valid(pchild):
					out.append(pchild as MeshInstance3D)
	return out


## Transforms equipped rigid props into morphed character bind space bound 100% to their
## single canonical bone, ready for direct merging into `MergedGarments` + `ShadowProxy`/`GhostProxy`.
static func build_baked_prop_items(
	skeleton: Skeleton3D,
	equipped_props: Dictionary,
	prop_material_tints: Dictionary,
	sliders: Dictionary,
	equipped_garments: Dictionary,
	catalog: PropCatalog = null
) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	if skeleton == null or equipped_props.is_empty():
		return items
	var cat := catalog if catalog != null else shared_catalog()
	var slots: Array = equipped_props.keys()
	slots.sort()

	for slot_v in slots:
		var slot_s := String(slot_v)
		var pid := String(equipped_props[slot_v]).strip_edges()
		if pid.is_empty() or not cat.has_prop(pid):
			continue
		var manifest := cat.get_prop(pid)
		var bone_name := String(manifest.get("attach_bone", ""))
		var bone_idx := skeleton.find_bone(bone_name)
		if bone_idx < 0:
			continue
		var glb_path := String(manifest.get("glb_path", ""))
		var tpl := Mpfb2PropCache.get_prop_template(glb_path)
		if tpl.is_empty():
			continue

		var anchor_xf := compute_prop_anchor_transform(manifest, sliders, equipped_garments)
		# Bind-space transform: M_global_rest[bi] * T_anchor cancels M_bind_pose[bi] = M_global_rest[bi]^-1
		# during Godot skinning so posed vertex = M_global_pose[bi] * T_anchor * v_prop!
		var char_xf := skeleton.get_bone_global_rest(bone_idx) * anchor_xf

		var tints: Dictionary = (
			prop_material_tints[pid] as Dictionary
			if (prop_material_tints.has(pid) and prop_material_tints[pid] is Dictionary)
			else {}
		)
		var baked_surfaces: Array[Dictionary] = []
		for srec_v in tpl.get("visual_surfaces", []):
			var srec := srec_v as Dictionary
			var src_arr: Array = srec.get("arrays", [])
			if src_arr.is_empty():
				continue
			var mname := String(srec.get("material_name", ""))
			var preset := MaterialLibrary.resolve_preset_id(mname, manifest)
			var col: Color = _resolve_prop_tint(
				mname, srec.get("albedo", Color.WHITE) as Color, manifest, tints
			)
			var skinned := _bake_single_bone_arrays(src_arr, char_xf, bone_idx)
			(
				baked_surfaces
				. append(
					{
						"arrays": skinned,
						"preset": preset,
						"color": col,
						"uv2_y": RIGID_PROP_FLOOR_CLAMP_UV2_Y,
					}
				)
			)

		var proxy_baked: Array = []
		var raw_proxy: Array = tpl.get("proxy_arrays", [])
		if bool(manifest.get("proxy_silhouette", false)) and not raw_proxy.is_empty():
			proxy_baked = _bake_single_bone_arrays(raw_proxy, char_xf, bone_idx)

		(
			items
			. append(
				{
					"id": pid,
					"slot": slot_s,
					"bone_idx": bone_idx,
					"manifest": manifest,
					"surfaces": baked_surfaces,
					"proxy_arrays": proxy_baked,
				}
			)
		)

	return items


static func _bake_single_bone_arrays(src_arr: Array, char_xf: Transform3D, bone_idx: int) -> Array:
	var sv: PackedVector3Array = src_arr[Mesh.ARRAY_VERTEX]
	var vcount := sv.size()
	var basis := char_xf.basis
	var n_basis := basis.inverse().transposed()

	var dv := PackedVector3Array()
	dv.resize(vcount)
	for i in vcount:
		dv[i] = char_xf * sv[i]

	var dn := PackedVector3Array()
	dn.resize(vcount)
	var sn_v: Variant = src_arr[Mesh.ARRAY_NORMAL]
	if sn_v is PackedVector3Array and (sn_v as PackedVector3Array).size() == vcount:
		var sn := sn_v as PackedVector3Array
		for i in vcount:
			dn[i] = (n_basis * sn[i]).normalized()
	else:
		dn.fill(Vector3.UP)

	var dt := PackedFloat32Array()
	dt.resize(vcount * 4)
	var st_v: Variant = src_arr[Mesh.ARRAY_TANGENT]
	if st_v is PackedFloat32Array and (st_v as PackedFloat32Array).size() == vcount * 4:
		var st := st_v as PackedFloat32Array
		for i in vcount:
			var o := i * 4
			var tv := (basis * Vector3(st[o], st[o + 1], st[o + 2])).normalized()
			dt[o] = tv.x
			dt[o + 1] = tv.y
			dt[o + 2] = tv.z
			dt[o + 3] = st[o + 3]
	else:
		for i in vcount:
			dt[i * 4] = 1.0
			dt[i * 4 + 3] = 1.0

	var duv := PackedVector2Array()
	var suv_v: Variant = src_arr[Mesh.ARRAY_TEX_UV]
	if suv_v is PackedVector2Array and (suv_v as PackedVector2Array).size() == vcount:
		duv = (suv_v as PackedVector2Array).duplicate()
	else:
		duv.resize(vcount)

	var db := PackedInt32Array()
	db.resize(vcount * 4)
	var dw := PackedFloat32Array()
	dw.resize(vcount * 4)
	for i in vcount:
		var o := i * 4
		db[o] = bone_idx
		db[o + 1] = 0
		db[o + 2] = 0
		db[o + 3] = 0
		dw[o] = 1.0
		dw[o + 1] = 0.0
		dw[o + 2] = 0.0
		dw[o + 3] = 0.0

	var idx_v: Variant = src_arr[Mesh.ARRAY_INDEX]
	var didx: PackedInt32Array
	if idx_v is PackedInt32Array and not (idx_v as PackedInt32Array).is_empty():
		didx = (idx_v as PackedInt32Array).duplicate()
	else:
		didx = PackedInt32Array()
		didx.resize(vcount)
		for i in vcount:
			didx[i] = i

	var out: Array = []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = dv
	out[Mesh.ARRAY_NORMAL] = dn
	out[Mesh.ARRAY_TANGENT] = dt
	out[Mesh.ARRAY_TEX_UV] = duv
	out[Mesh.ARRAY_BONES] = db
	out[Mesh.ARRAY_WEIGHTS] = dw
	out[Mesh.ARRAY_INDEX] = didx
	return out


static func _get_or_create_bone_attachment(skel: Skeleton3D, bone_name: String) -> BoneAttachment3D:
	var node_name := "%s%s" % [LIVE_ATTACHMENT_PREFIX, bone_name]
	var existing := skel.get_node_or_null(node_name) as BoneAttachment3D
	if existing != null:
		return existing
	var ba := BoneAttachment3D.new()
	ba.name = node_name
	ba.bone_name = bone_name
	skel.add_child(ba)
	return ba


static func _apply_live_prop_materials(
	mi: MeshInstance3D, manifest: Dictionary, tints: Dictionary, shading_mode: String
) -> void:
	if mi == null or mi.mesh == null:
		return
	var is_painted := shading_mode == CharacterRecipe.SHADING_TTSIM_PAINTED
	for s in mi.mesh.get_surface_count():
		var src_mat := mi.mesh.surface_get_material(s)
		var mname := src_mat.resource_name if src_mat != null else ""
		var fallback := (
			(src_mat as StandardMaterial3D).albedo_color
			if src_mat is StandardMaterial3D
			else Color.WHITE
		)
		var col := _resolve_prop_tint(mname, fallback, manifest, tints)
		var preset := MaterialLibrary.resolve_preset_id(mname, manifest)
		if is_painted and not preset.is_empty():
			if s <= 2:
				var pmat := Mpfb2AssetCache.get_shared_garment_painted_material(
					preset, mname, s, 0.0, null
				)
				mi.set_surface_override_material(s, pmat)
				mi.set_instance_shader_parameter(Mpfb2AssetCache.tint_param_name(s), col)
			else:
				# Props with > 3 surfaces (e.g. shield_round_wood's 4th leather strap) keep a
				# dedicated per-surface albedo_color on preview without touching tint_0..2!
				var smat := MaterialLibrary.create_garment_painted_material(preset, col)
				smat.resource_name = mname
				smat.set_shader_parameter("tint_slot", -1)
				mi.set_surface_override_material(s, smat)
		else:
			var std := StandardMaterial3D.new()
			std.resource_name = mname
			std.albedo_color = col
			MaterialLibrary.apply_preset_to_material(
				std, preset, shading_mode != CharacterRecipe.SHADING_REALISTIC
			)
			mi.set_surface_override_material(s, std)


static func _resolve_prop_tint(
	mname: String, fallback: Color, manifest: Dictionary, tints: Dictionary
) -> Color:
	if not mname.is_empty() and tints.has(mname) and tints[mname] is Color:
		return tints[mname] as Color
	var def_cols: Variant = manifest.get("default_colors", {})
	if def_cols is Dictionary and (def_cols as Dictionary).has(mname):
		var c_v: Variant = (def_cols as Dictionary)[mname]
		if c_v is Array and (c_v as Array).size() >= 3:
			var a := c_v as Array
			return Color(float(a[0]), float(a[1]), float(a[2]), 1.0)
	return fallback
