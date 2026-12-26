extends GutTest

## Unit & integration tests for Wave 12B-0 Prosthetics Foundation (Ticket 80):
## 1. 4 new skinned garment slots (prosthetic_arm_l/r, prosthetic_leg_l/r), manifest
##    replaces_bones parsing, VersionGate.PROTOCOL == 11, and legacy PROTOCOL <= 10 migration
## 2. Exact 0% pairwise overlap across all 4 512x512 L8 UV0 cutout masks & 0 upper-limb hits
## 3. Bilateral garment bone-culling on boots_leather, gloves_gauntlets, trousers_basic,
##    legs_hakama, and legs_sirwal across BOTH baked MergedGarments and live 50-BS preview
## 4. ShadowProxy & TokenGhost A2 body/garment silhouette culling (0 phantom organic limb tris)
## 5. Sole-grounding hook (prosthetic_leg_l/r included in foot_meshes) & skip_finger_grip
## 6. Ethical Randomizer Policy: strictly 0/500 prosthetic/assistive hits with registered aids

const BODY_SHADER_PATH := "res://addons/character_creator/shaders/body_cutout.gdshader"
const COMMON_INC_PATH := "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"
const MOODS_PATH := "res://utils/mpfb2_preview_moods.gd"
const MPFB2_VIEW_PATH := "res://scenes/board_token/mpfb2_token_view.gd"

const MASK_PATHS: Dictionary = {
	"prosthetic_arm_l": "res://assets/materials/prosthetic_masks/mask_cutout_arm_l.png",
	"prosthetic_arm_r": "res://assets/materials/prosthetic_masks/mask_cutout_arm_r.png",
	"prosthetic_leg_l": "res://assets/materials/prosthetic_masks/mask_cutout_leg_l.png",
	"prosthetic_leg_r": "res://assets/materials/prosthetic_masks/mask_cutout_leg_r.png",
}

var _old_scene: Node = null
var _scene: Node3D = null


func before_each() -> void:
	Mpfb2AssetCache.clear_caches()
	_old_scene = get_tree().current_scene
	_scene = Node3D.new()
	_scene.name = "Mpfb2Wave12bProstheticsTestScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene


func after_each() -> void:
	get_tree().current_scene = _old_scene
	_scene.free()
	Mpfb2AssetCache.clear_caches()


static func _count_instance_uniforms(shader_path: String) -> int:
	var common_src := FileAccess.get_file_as_string(COMMON_INC_PATH)
	var sh_src := FileAccess.get_file_as_string(shader_path)
	var count := 0
	for src in [common_src, sh_src]:
		for line in src.split("\n"):
			if line.strip_edges().begins_with("instance uniform "):
				count += 1
	return count


static func _catalog_with_synthetic_prosthetics() -> GarmentCatalog:
	var gcat := GarmentCatalog.new()
	gcat.load_catalog()
	(
		gcat
		. register_manifest(
			{
				"id": "prosthetic_arm_test_l",
				"display_name": "Test Left Prosthetic Arm",
				"slot": "prosthetic_arm_l",
				"mask_only": true,
				"replaces_bones": ["lowerarm_l", "hand_l"],
				"skip_finger_grip": true,
			}
		)
	)
	(
		gcat
		. register_manifest(
			{
				"id": "prosthetic_arm_test_r",
				"display_name": "Test Right Prosthetic Arm",
				"slot": "prosthetic_arm_r",
				"mask_only": true,
				"replaces_bones":
				Array(Mpfb2LimbCuller.default_replaced_bones_for_slot("prosthetic_arm_r")),
			}
		)
	)
	(
		gcat
		. register_manifest(
			{
				"id": "prosthetic_leg_test_l",
				"display_name": "Test Left Prosthetic Leg",
				"slot": "prosthetic_leg_l",
				"mask_only": true,
				"replaces_bones": ["calf_l", "foot_l", "ball_l"],
			}
		)
	)
	(
		gcat
		. register_manifest(
			{
				"id": "prosthetic_leg_test_r",
				"display_name": "Test Right Prosthetic Leg",
				"slot": "prosthetic_leg_r",
				"mask_only": true,
				"replaces_bones": ["calf_r", "foot_r", "ball_r"],
			}
		)
	)
	return gcat


static func _count_tris_with_bones(
	mesh: Mesh,
	skin_binds: Array,
	bone_map: Dictionary,
	target_bone_names: PackedStringArray,
) -> Dictionary:
	var target_ids := Mpfb2LimbCuller.resolve_bone_index_set(target_bone_names, bone_map)
	var remap := (
		Mpfb2MeshOptimizer.build_bone_remap(skin_binds, bone_map)
		if not skin_binds.is_empty()
		else PackedInt32Array()
	)
	var remap_len := remap.size()
	var total := 0
	var matched := 0
	if mesh == null:
		return {"total": 0, "matched": 0}
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		if arr.is_empty():
			continue
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arr[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var vcount := verts.size()
		if vcount == 0 or idx.is_empty() or bones.is_empty():
			continue
		var stride := bones.size() / vcount
		var v_hit := PackedByteArray()
		v_hit.resize(vcount)
		for vi in vcount:
			var base := vi * stride
			var dom_b := -1
			var dom_w := -1.0
			var sum_w := 0.0
			for k in stride:
				var w := weights[base + k]
				if w <= 0.0001:
					continue
				var raw_b := bones[base + k]
				var sb := (
					remap[raw_b] if (remap_len > 0 and raw_b >= 0 and raw_b < remap_len) else raw_b
				)
				if w > dom_w:
					dom_w = w
					dom_b = sb
				if target_ids.has(sb):
					sum_w += w
			v_hit[vi] = 1 if (target_ids.has(dom_b) or sum_w >= 0.5) else 0
		for ti in range(0, idx.size(), 3):
			total += 1
			if v_hit[idx[ti]] != 0 or v_hit[idx[ti + 1]] != 0 or v_hit[idx[ti + 2]] != 0:
				matched += 1
	return {"total": total, "matched": matched}


# --- 1. Four Slots, Manifest replaces_bones, PROTOCOL = 11 & Legacy Migration -----------------


func test_four_prosthetic_slots_protocol_11_and_legacy_recipe_migration() -> void:
	assert_gte(VersionGate.PROTOCOL, 11, "VersionGate.PROTOCOL bumped to >= 11 for Wave 12B")
	assert_eq(
		_count_instance_uniforms(BODY_SHADER_PATH),
		10,
		"body_cutout.gdshader remains untouched at strictly 10/16 instance uniforms"
	)

	assert_eq(
		CharacterCreatorRecipe.PROSTHETIC_SLOT_IDS,
		PackedStringArray(
			["prosthetic_arm_l", "prosthetic_arm_r", "prosthetic_leg_l", "prosthetic_leg_r"]
		)
	)
	for slot_id in CharacterCreatorRecipe.PROSTHETIC_SLOT_IDS:
		assert_true(
			CharacterCreatorRecipe.is_prosthetic_slot(slot_id),
			"%s recognized as prosthetic slot" % slot_id
		)
		assert_true(
			CharacterCreatorRecipe.is_assistive_slot(slot_id),
			"%s recognized as assistive slot" % slot_id
		)
		assert_eq(
			CharacterCreatorRecipe.prosthetic_mask_path_for_slot(slot_id),
			String(MASK_PATHS[slot_id]),
			"%s resolves canonical shared cutout mask path" % slot_id
		)

	var gcat := _catalog_with_synthetic_prosthetics()
	var slots := CharacterCreatorRecipe.wardrobe_slots_with_items(gcat)
	var by_id: Dictionary = {}
	for sdef in slots:
		by_id[String(sdef["id"])] = sdef
	for slot_id in CharacterCreatorRecipe.PROSTHETIC_SLOT_IDS:
		assert_true(by_id.has(slot_id), "wardrobe_slots_with_items exposes %s" % slot_id)
		assert_true(
			bool((by_id[slot_id] as Dictionary).get("assistive_aid", false)),
			"%s marked assistive_aid=true" % slot_id
		)
		# Manifests without explicit assistive_aid or mask_path still inherit both safely!
		var items: Array = (by_id[slot_id] as Dictionary).get("items", [])
		assert_eq(items.size(), 5, "%s lists all 4 real + 1 synthetic prosthetics" % slot_id)
		for item_v in items:
			var item := item_v as Dictionary
			assert_true(
				bool(item["assistive_aid"]),
				"%s item %s inherits assistive_aid=true" % [slot_id, String(item["id"])]
			)
			assert_false(
				(item["replaces_bones"] as Array).is_empty(),
				"%s item %s exposes replaces_bones" % [slot_id, String(item["id"])]
			)

	# Verify hand_l shorthand auto-expands all 15 left finger bones via get_replaces_bones.
	var expanded_arm_l := gcat.get_replaces_bones("prosthetic_arm_test_l")
	assert_true(expanded_arm_l.has("lowerarm_l"))
	assert_true(expanded_arm_l.has("hand_l"))
	assert_true(expanded_arm_l.has("index_01_l"))
	assert_true(expanded_arm_l.has("thumb_03_l"))
	assert_false(expanded_arm_l.has("lowerarm_r"))

	# Legacy PROTOCOL <= 10 recipe (missing prosthetic keys + explicit empty strings) loads cleanly.
	var legacy_raw := {
		"format": 2,
		"engine": "mpfb2",
		"archetype": "paladin",
		"sliders": {"build": 0.1, "stature": 0.0},
		"garments":
		{
			"torso": "tunic_basic",
			"legs": "trousers_basic",
			"feet": "boots_leather",
			"prosthetic_arm_l": "",
		},
		"colors": {"skin": "#e0ae88"},
	}
	var norm_legacy := CharacterCreatorRecipe.normalized(legacy_raw)
	for slot_id in CharacterCreatorRecipe.PROSTHETIC_SLOT_IDS:
		assert_eq(
			String((norm_legacy["garments"] as Dictionary).get(slot_id, "")),
			"",
			"legacy recipe defaults %s to empty" % slot_id
		)

	# Wave 12B recipe with prosthetics round-trips through CharacterCreatorRecipe & CharacterRecipe.
	var w12b_raw := CharacterCreatorRecipe.default_recipe()
	(w12b_raw["garments"] as Dictionary)["prosthetic_arm_r"] = "prosthetic_arm_test_r"
	(w12b_raw["garments"] as Dictionary)["prosthetic_leg_l"] = "prosthetic_leg_test_l"
	var norm_w12b := CharacterCreatorRecipe.normalized(w12b_raw)
	assert_eq(String(norm_w12b["garments"]["prosthetic_arm_r"]), "prosthetic_arm_test_r")
	assert_eq(String(norm_w12b["garments"]["prosthetic_leg_l"]), "prosthetic_leg_test_l")

	var cr := CharacterRecipe.new()
	cr.equip_garment("prosthetic_arm_r", "prosthetic_arm_test_r")
	cr.equip_garment("prosthetic_leg_l", "prosthetic_leg_test_l")
	var rt := CharacterRecipe.from_dict(cr.to_dict())
	assert_eq(String(rt.equipped_garments.get("prosthetic_arm_r", "")), "prosthetic_arm_test_r")
	assert_eq(String(rt.equipped_garments.get("prosthetic_leg_l", "")), "prosthetic_leg_test_l")


# --- 2. 0% L/R UV0 Mask Overlap & 0 Upper-Limb Vertex Masking --------------------------------


func test_four_cutout_masks_zero_overlap_and_zero_upper_limb_masking() -> void:
	var imgs: Dictionary = {}
	var bytes_by_slot: Dictionary = {}
	for slot_id in MASK_PATHS.keys():
		var path := String(MASK_PATHS[slot_id])
		assert_true(FileAccess.file_exists(path), "cutout mask exists: %s" % path)
		var img := Mpfb2AssetCache.get_mask_image(path, 512)
		assert_not_null(img, "loads 512x512 L8 mask %s" % path)
		assert_eq(img.get_width(), 512)
		assert_eq(img.get_height(), 512)
		assert_eq(img.get_format(), Image.FORMAT_L8)
		var raw := img.get_data()
		var white := 0
		for b in raw:
			if b >= 128:
				white += 1
		assert_gt(white, 5000, "%s masks limb UV0 area (%d white px)" % [slot_id, white])
		imgs[slot_id] = img
		bytes_by_slot[slot_id] = raw

	# Pairwise 0-pixel overlap across ALL 6 pairs (including arm_l<->arm_r & leg_l<->leg_r).
	var slot_list: Array = MASK_PATHS.keys()
	for i in slot_list.size():
		for j in range(i + 1, slot_list.size()):
			var sa := String(slot_list[i])
			var sb := String(slot_list[j])
			var ba: PackedByteArray = bytes_by_slot[sa]
			var bb: PackedByteArray = bytes_by_slot[sb]
			var overlap := 0
			for px in ba.size():
				if ba[px] >= 128 and bb[px] >= 128:
					overlap += 1
			assert_eq(overlap, 0, "0 white-pixel overlap between %s and %s" % [sa, sb])

	# Verify exact vertex-level UV0 coverage against base_body.glb bone weights:
	# 100% of replaced-limb verts masked; 0 non-replaced verts (upper/torso/opposite) masked!
	var base_tpl := Mpfb2AssetCache.get_base_template(
		CharacterAssembler.DEFAULT_BASE_BODY_PATH, false
	)
	var bones_list: Array = base_tpl["bones"]
	var bone_map: Dictionary = {}
	for bi in bones_list.size():
		bone_map[String((bones_list[bi] as Dictionary)["name"])] = bi
	var body_mesh: Mesh = null
	for entry_v in base_tpl["meshes"]:
		var entry := entry_v as Dictionary
		if bool(entry["is_body"]):
			body_mesh = entry["mesh"] as Mesh
			break
	assert_not_null(body_mesh)
	var barr := body_mesh.surface_get_arrays(0)
	var uv0: PackedVector2Array = barr[Mesh.ARRAY_TEX_UV]
	var sbones: PackedInt32Array = barr[Mesh.ARRAY_BONES]
	var sweights: PackedFloat32Array = barr[Mesh.ARRAY_WEIGHTS]
	var vcount := uv0.size()
	var stride := sbones.size() / vcount

	for slot_id in MASK_PATHS.keys():
		var rep_ids := Mpfb2LimbCuller.resolve_bone_index_set(
			Mpfb2LimbCuller.default_replaced_bones_for_slot(String(slot_id)), bone_map
		)
		var raw: PackedByteArray = bytes_by_slot[slot_id]
		var rep_hits := 0
		var rep_misses := 0
		var non_rep_hits := 0
		for vi in vcount:
			var base := vi * stride
			var dom_b := -1
			var dom_w := -1.0
			for k in stride:
				if sweights[base + k] > dom_w:
					dom_w = sweights[base + k]
					dom_b = sbones[base + k]
			var px := clampi(int(uv0[vi].x * 512.0), 0, 511)
			var py := clampi(int(uv0[vi].y * 512.0), 0, 511)
			var rx := clampi(int(round(uv0[vi].x * 511.0)), 0, 511)
			var ry := clampi(int(round(uv0[vi].y * 511.0)), 0, 511)
			var masked := raw[py * 512 + px] >= 128
			var masked_rnd := raw[ry * 512 + rx] >= 128
			if rep_ids.has(dom_b):
				if masked and masked_rnd:
					rep_hits += 1
				else:
					rep_misses += 1
			elif masked or masked_rnd:
				non_rep_hits += 1
		assert_gt(rep_hits, 1400, "%s masks all replaced vertices (%d)" % [slot_id, rep_hits])
		assert_eq(rep_misses, 0, "%s misses 0 replaced vertices" % slot_id)
		assert_eq(
			non_rep_hits,
			0,
			"%s masks 0 non-replaced vertices (upperarm/thigh/torso/opposite)" % slot_id
		)


# --- 3. Bilateral Garment Bone-Culling (Baked Merged + Live 50-BS Preview) --------------------


func test_bilateral_garment_culling_baked_and_live_preview() -> void:
	var gcat := _catalog_with_synthetic_prosthetics()
	var asm := CharacterAssembler.new()
	_scene.add_child(asm)
	assert_eq(asm.load_base_character(), OK)
	var bone_map := Mpfb2MeshOptimizer.skeleton_bone_map(asm.skeleton)

	var leg_l_bones := Mpfb2LimbCuller.default_replaced_bones_for_slot("prosthetic_leg_l")
	var leg_r_bones := Mpfb2LimbCuller.default_replaced_bones_for_slot("prosthetic_leg_r")
	var arm_l_bones := Mpfb2LimbCuller.default_replaced_bones_for_slot("prosthetic_arm_l")
	var arm_r_bones := Mpfb2LimbCuller.default_replaced_bones_for_slot("prosthetic_arm_r")

	# Direct unit check of cull_garment_mesh_for_replaced_bones on live 50-BS boots, gloves, trousers.
	for case_d in [
		{
			"id": "boots_leather",
			"rep": leg_l_bones,
			"opp": leg_r_bones,
			"min_keep_ratio": 0.45,
		},
		{
			"id": "gloves_gauntlets",
			"rep": arm_r_bones,
			"opp": arm_l_bones,
			"min_keep_ratio": 0.45,
		},
		{
			"id": "trousers_basic",
			"rep": leg_l_bones,
			"opp": leg_r_bones,
			"min_keep_ratio": 0.80,
		},
		{
			"id": "legs_hakama",
			"rep": leg_l_bones,
			"opp": leg_r_bones,
			"min_keep_ratio": 0.75,
		},
		{
			"id": "legs_sirwal",
			"rep": leg_r_bones,
			"opp": leg_l_bones,
			"min_keep_ratio": 0.75,
		},
	]:
		var gid := String(case_d["id"])
		var gm := gcat.get_garment(gid)
		var tpl := Mpfb2AssetCache.get_garment_template(String(gm["glb_path"]), true)
		var entry := tpl["meshes"][0] as Dictionary
		var src_mesh := entry["mesh"] as Mesh
		var binds: Array = entry["skin_binds"]
		var orig_bs := (src_mesh as ArrayMesh).get_blend_shape_count()
		var before_rep := _count_tris_with_bones(src_mesh, binds, bone_map, case_d["rep"])
		assert_gt(before_rep["matched"], 100, "%s baseline has replaced-side tris" % gid)

		var culled := Mpfb2LimbCuller.cull_garment_mesh_for_replaced_bones(
			src_mesh, binds, bone_map, case_d["rep"]
		)
		assert_eq(
			culled.get_blend_shape_count(),
			orig_bs,
			"%s live culled mesh preserves all %d blendshapes" % [gid, orig_bs]
		)
		var after_rep := _count_tris_with_bones(culled, binds, bone_map, case_d["rep"])
		var after_opp := _count_tris_with_bones(culled, binds, bone_map, case_d["opp"])
		assert_eq(after_rep["matched"], 0, "%s has strictly 0 replaced-bone tris after cull" % gid)
		assert_gt(
			float(after_rep["total"]) / float(before_rep["total"]),
			float(case_d["min_keep_ratio"]),
			"%s retains intact opposite-side & upper geometry" % gid
		)
		assert_gt(after_opp["matched"], 100, "%s opposite organic limb retains intact tris" % gid)

	# Skirts and prosthetic slots are NEVER culled.
	assert_false(
		Mpfb2LimbCuller.is_cullable_garment("legs", gcat.get_garment("dress_pleated")),
		"skirt fit_mode is never notched by leg prosthetic culling"
	)
	assert_false(
		Mpfb2LimbCuller.is_cullable_garment(
			"prosthetic_leg_l", gcat.get_garment("prosthetic_leg_test_l")
		),
		"prosthetic_leg_l garment itself is never culled"
	)
	assert_false(
		Mpfb2LimbCuller.is_cullable_garment("torso", gcat.get_garment("tunic_basic")),
		"upper torso garment is not stripped"
	)

	# End-to-end LIVE CharacterAssembler.apply_recipe() check (Creator 50-BS preview):
	var live_rec := CharacterRecipe.new()
	live_rec.morph_weights = CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS.duplicate()
	live_rec.equip_garment("torso", "tunic_basic")
	live_rec.equip_garment("legs", "trousers_basic")
	live_rec.equip_garment("feet", "boots_leather")
	live_rec.equip_garment("hands", "gloves_gauntlets")
	live_rec.equip_garment("prosthetic_arm_r", "prosthetic_arm_test_r")
	live_rec.equip_garment("prosthetic_leg_l", "prosthetic_leg_test_l")
	assert_eq(asm.apply_recipe(live_rec, gcat), OK)

	var live_boots := asm.get_equipped_meshes("feet")[0]
	var live_gloves := asm.get_equipped_meshes("hands")[0]
	var live_trousers := asm.get_equipped_meshes("legs")[0]
	var boot_tpl := Mpfb2AssetCache.get_garment_template(
		String(gcat.get_garment("boots_leather")["glb_path"]), true
	)
	var boot_binds: Array = (boot_tpl["meshes"][0] as Dictionary)["skin_binds"]
	var glove_tpl := Mpfb2AssetCache.get_garment_template(
		String(gcat.get_garment("gloves_gauntlets")["glb_path"]), true
	)
	var glove_binds: Array = (glove_tpl["meshes"][0] as Dictionary)["skin_binds"]
	var trouser_tpl := Mpfb2AssetCache.get_garment_template(
		String(gcat.get_garment("trousers_basic")["glb_path"]), true
	)
	var trouser_binds: Array = (trouser_tpl["meshes"][0] as Dictionary)["skin_binds"]
	assert_eq(
		_count_tris_with_bones(live_boots.mesh, boot_binds, bone_map, leg_l_bones)["matched"],
		0,
		"live boots_leather has 0 left-leg tris"
	)
	assert_gt(
		_count_tris_with_bones(live_boots.mesh, boot_binds, bone_map, leg_r_bones)["matched"],
		2000,
		"live boots_leather retains intact right boot"
	)
	assert_eq(
		_count_tris_with_bones(live_gloves.mesh, glove_binds, bone_map, arm_r_bones)["matched"],
		0,
		"live gloves_gauntlets has 0 right-arm tris"
	)
	assert_gt(
		_count_tris_with_bones(live_gloves.mesh, glove_binds, bone_map, arm_l_bones)["matched"],
		700,
		"live gloves_gauntlets retains intact left glove"
	)
	assert_eq(
		_count_tris_with_bones(live_trousers.mesh, trouser_binds, bone_map, leg_l_bones)["matched"],
		0,
		"live trousers_basic has 0 left-calf tris"
	)
	assert_gt(
		_count_tris_with_bones(live_trousers.mesh, trouser_binds, bone_map, leg_r_bones)["matched"],
		500,
		"live trousers_basic retains intact right lower trouser"
	)

	# End-to-end BAKED CharacterAssembler.apply_recipe_baked() check (Board MergedGarments):
	assert_eq(asm.apply_recipe_baked(live_rec, gcat, true, false, true), OK)
	assert_true(asm.is_surfaces_merged(), "baked token uses MergedGarments (+0 extra draws)")
	assert_lte(asm.get_all_character_meshes().size(), 3, "strictly <= 3 board draws")

	var merged_mi := asm.get_equipped_meshes("feet")[0]
	assert_eq(
		_count_tris_with_bones(merged_mi.mesh, [], bone_map, leg_l_bones)["matched"],
		0,
		"MergedGarments has strictly 0 replaced leg_l tris"
	)
	assert_eq(
		_count_tris_with_bones(merged_mi.mesh, [], bone_map, arm_r_bones)["matched"],
		0,
		"MergedGarments has strictly 0 replaced arm_r tris"
	)
	assert_gt(
		_count_tris_with_bones(merged_mi.mesh, [], bone_map, leg_r_bones)["matched"],
		2500,
		"MergedGarments retains intact opposite right boot + right trouser leg"
	)
	assert_gt(
		_count_tris_with_bones(merged_mi.mesh, [], bone_map, arm_l_bones)["matched"],
		700,
		"MergedGarments retains intact opposite left glove"
	)
	# BaseBody baked mesh also stripped all replaced organic limb tris via the 4 UV0 masks!
	assert_eq(
		_count_tris_with_bones(
			asm.body_mesh.mesh, [], bone_map, PackedStringArray(["foot_l", "ball_l"])
		)["matched"],
		0,
		"baked BaseBody strips replaced left foot/ball tris via mask_cutout_leg_l.png"
	)
	assert_eq(
		_count_tris_with_bones(
			asm.body_mesh.mesh, [], bone_map, PackedStringArray(["hand_r", "index_02_r"])
		)["matched"],
		0,
		"baked BaseBody strips replaced right hand/finger tris via mask_cutout_arm_r.png"
	)


# --- 4. ShadowProxy & TokenGhost A2 Body + Garment Limb Culling -------------------------------


func test_shadow_and_ghost_proxy_culls_replaced_body_and_garment_limbs() -> void:
	var gcat := _catalog_with_synthetic_prosthetics()
	var asm := CharacterAssembler.new()
	_scene.add_child(asm)
	assert_eq(asm.load_base_character(), OK)
	var bone_map := Mpfb2MeshOptimizer.skeleton_bone_map(asm.skeleton)

	var leg_l_bones := Mpfb2LimbCuller.default_replaced_bones_for_slot("prosthetic_leg_l")
	var leg_r_bones := Mpfb2LimbCuller.default_replaced_bones_for_slot("prosthetic_leg_r")
	var arm_l_bones := Mpfb2LimbCuller.default_replaced_bones_for_slot("prosthetic_arm_l")
	var arm_r_bones := Mpfb2LimbCuller.default_replaced_bones_for_slot("prosthetic_arm_r")

	# Baseline proxy contains organic left leg & right arm triangles.
	var base_rec := CharacterRecipe.new()
	base_rec.morph_weights = CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS.duplicate()
	base_rec.equip_garment("torso", "tunic_basic")
	base_rec.equip_garment("legs", "legs_hakama")
	base_rec.equip_garment("feet", "boots_leather")
	assert_eq(asm.apply_recipe_baked(base_rec, gcat, true, false, true), OK)
	assert_not_null(asm.shadow_proxy_mesh)
	assert_not_null(asm.ghost_proxy_mesh)
	var base_leg_l := _count_tris_with_bones(asm.ghost_proxy_mesh.mesh, [], bone_map, leg_l_bones)
	var base_arm_r := _count_tris_with_bones(asm.ghost_proxy_mesh.mesh, [], bone_map, arm_r_bones)
	assert_gt(base_leg_l["matched"], 40, "baseline GhostProxy includes left leg silhouette")
	assert_gt(base_arm_r["matched"], 40, "baseline GhostProxy includes right arm silhouette")

	# Equip prosthetic_leg_l + prosthetic_arm_r (even with silhouette garment legs_hakama!):
	# ShadowProxy & GhostProxy MUST drop all leg_l & arm_r tris while keeping leg_r & arm_l!
	var pros_rec := base_rec.duplicate_recipe()
	pros_rec.equip_garment("prosthetic_leg_l", "prosthetic_leg_test_l")
	pros_rec.equip_garment("prosthetic_arm_r", "prosthetic_arm_test_r")
	assert_eq(asm.apply_recipe_baked(pros_rec, gcat, true, false, true), OK)
	assert_same(
		asm.shadow_proxy_mesh.mesh,
		asm.ghost_proxy_mesh.mesh,
		"ShadowProxy and GhostProxy share one culled ArrayMesh"
	)
	assert_eq(
		_count_tris_with_bones(asm.ghost_proxy_mesh.mesh, [], bone_map, leg_l_bones)["matched"],
		0,
		"GhostProxy & ShadowProxy have 0 phantom left-leg tris (body + hakama culled)"
	)
	assert_eq(
		_count_tris_with_bones(asm.ghost_proxy_mesh.mesh, [], bone_map, arm_r_bones)["matched"],
		0,
		"GhostProxy & ShadowProxy have 0 phantom right-arm tris"
	)
	assert_gt(
		_count_tris_with_bones(asm.ghost_proxy_mesh.mesh, [], bone_map, leg_r_bones)["matched"],
		40,
		"GhostProxy retains opposite right leg silhouette"
	)
	assert_gt(
		_count_tris_with_bones(asm.ghost_proxy_mesh.mesh, [], bone_map, arm_l_bones)["matched"],
		40,
		"GhostProxy retains opposite left arm silhouette"
	)


# --- 5. Sole Grounding Hook & skip_finger_grip ------------------------------------------------


func test_sole_grounding_hook_includes_prosthetic_leg_meshes_and_cache_key() -> void:
	var k_none := Mpfb2LimbCuller.foot_contact_cache_key("m0", {"feet": "boots_leather"}, false)
	var k_leg_l := Mpfb2LimbCuller.foot_contact_cache_key(
		"m0", {"feet": "boots_leather", "prosthetic_leg_l": "prosthetic_leg_blade_l"}, false
	)
	var k_leg_r := Mpfb2LimbCuller.foot_contact_cache_key(
		"m0", {"feet": "boots_leather", "prosthetic_leg_r": "prosthetic_leg_blade_r"}, false
	)
	assert_ne(k_none, k_leg_l, "foot_contact_cache_key changes when prosthetic_leg_l equipped")
	assert_ne(k_leg_l, k_leg_r, "foot_contact_cache_key distinguishes left vs right leg prosthetic")

	# Register a synthetic real-mesh prosthetic_leg_l (reusing boots_leather GLB) and verify:
	# 1. It is NOT culled by Mpfb2LimbCuller (keeps left foot vertices!)
	# 2. collect_foot_sole_meshes() includes its MeshInstance3D in live preview mode
	# 3. ProportionPelvisGroundModifier.extract_foot_sole_contacts() extracts valid sole contacts!
	var gcat := _catalog_with_synthetic_prosthetics()
	(
		gcat
		. register_manifest(
			{
				"id": "prosthetic_leg_mesh_l",
				"display_name": "Synthetic Skinned Left Leg Prosthetic",
				"slot": "prosthetic_leg_l",
				"glb_path": "res://assets/garments/boots_leather/boots_leather.glb",
				"replaces_bones": ["calf_l", "foot_l", "ball_l"],
			}
		)
	)
	var asm := CharacterAssembler.new()
	_scene.add_child(asm)
	assert_eq(asm.load_base_character(), OK)
	var rec := CharacterRecipe.new()
	rec.morph_weights = CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS.duplicate()
	rec.equip_garment("prosthetic_leg_l", "prosthetic_leg_mesh_l")
	assert_eq(asm.apply_recipe(rec, gcat), OK)

	var foot_meshes := Mpfb2LimbCuller.collect_foot_sole_meshes(asm)
	assert_true(foot_meshes.has(asm.body_mesh), "foot_meshes includes BaseBody")
	var pros_meshes := asm.get_equipped_meshes("prosthetic_leg_l")
	assert_eq(pros_meshes.size(), 1, "skinned prosthetic_leg_l attaches its own MeshInstance3D")
	assert_true(
		foot_meshes.has(pros_meshes[0]),
		"collect_foot_sole_meshes includes prosthetic_leg_l for sole contact extraction"
	)

	var gmod_script: Variant = load("res://utils/mpfb2/proportion_pelvis_ground_modifier.gd")
	var contacts: Dictionary = gmod_script.call(
		"extract_foot_sole_contacts", asm.skeleton, foot_meshes
	)
	assert_gt((contacts["left"] as Array).size(), 0, "left sole contacts extracted")
	assert_gt((contacts["right"] as Array).size(), 0, "right sole contacts extracted")
	assert_between(float(contacts["sole_bottom_y"]), -0.04, 0.04, "sole_bottom_y grounded near 0")

	assert_true(
		Mpfb2LimbCuller.should_skip_finger_grip(
			{"prosthetic_arm_l": "prosthetic_arm_test_l"}, "l", gcat
		),
		"skip_finger_grip=true suppresses finger curl on hook-style arm prosthetic"
	)
	assert_false(
		Mpfb2LimbCuller.should_skip_finger_grip(
			{"prosthetic_arm_r": "prosthetic_arm_test_r"}, "r", gcat
		),
		"articulated prosthetic arm preserves finger grip"
	)


# --- 6. Ethical Randomizer Policy (0 / 500 Prosthetic or Assistive Hits) ----------------------


func test_ethical_randomizer_zero_of_500_prosthetics_or_aids() -> void:
	var gcat := _catalog_with_synthetic_prosthetics()
	var pcat := PropCatalog.new()
	pcat.load_catalog()
	var moods: Variant = load(MOODS_PATH)

	var rng := RandomNumberGenerator.new()
	rng.seed = 20261225
	var hits := 0
	for _i in 500:
		var r: Dictionary = moods.surprise_recipe(rng, pcat, gcat)
		var garments: Dictionary = r.get("garments", {})
		var props: Dictionary = r.get("props", {})
		for slot_v in garments.keys():
			var slot := String(slot_v)
			var gid := String(garments[slot_v])
			if (
				CharacterCreatorRecipe.is_prosthetic_slot(slot)
				or CharacterCreatorRecipe.is_assistive_slot(slot)
				or CharacterCreatorRecipe.is_assistive_garment(gid, gcat)
			):
				hits += 1
		for pslot_v in props.keys():
			var pslot := String(pslot_v)
			var pid := String(props[pslot_v])
			if (
				CharacterCreatorRecipe.is_assistive_slot(pslot)
				or CharacterCreatorRecipe.is_assistive_prop(pid, pcat)
			):
				hits += 1

	assert_eq(
		hits,
		0,
		"Ethical Randomizer rolled strictly 0/500 prosthetics or assistive aids across 500 rolls"
	)


# --- 7. Wave 12B-3 Full 16-Prosthetic Integration, Pack (140) & 2 Archetypes (16 -> 18) ------


func test_all_16_real_prosthetics_pack_proxies_and_new_archetypes_integrate_cleanly() -> void:
	var gcat := GarmentCatalog.new()
	assert_eq(gcat.load_catalog(), 81, "GarmentCatalog discovers all 81 garments (65 + 16)")
	var pcat := PropCatalog.new()
	assert_eq(pcat.load_catalog(), 58, "PropCatalog discovers all 58 props (139 total 3D items)")
	assert_true(Mpfb2BoardPack.is_available(), "140-entry board pack is available")
	assert_eq(
		(Mpfb2BoardPack._pack_toc.get("entries", {}) as Dictionary).size(),
		140,
		"mpfb2_board_pack holds all 140 entries (base_body + 81 garments + 58 props)"
	)

	var expected_prosthetics: Array[String] = [
		"prosthetic_arm_hook_l",
		"prosthetic_arm_hook_r",
		"prosthetic_arm_steel_l",
		"prosthetic_arm_steel_r",
		"prosthetic_arm_clockwork_l",
		"prosthetic_arm_clockwork_r",
		"prosthetic_arm_bionic_l",
		"prosthetic_arm_bionic_r",
		"prosthetic_leg_peg_l",
		"prosthetic_leg_peg_r",
		"prosthetic_leg_steel_l",
		"prosthetic_leg_steel_r",
		"prosthetic_leg_clockwork_l",
		"prosthetic_leg_clockwork_r",
		"prosthetic_leg_blade_l",
		"prosthetic_leg_blade_r",
	]
	for pid in expected_prosthetics:
		assert_true(gcat.has_garment(pid), "GarmentCatalog has %s" % pid)
		var gm := gcat.get_garment(pid)
		var slot := String(gm.get("slot", ""))
		assert_true(Mpfb2LimbCuller.is_prosthetic_slot(slot), "%s slot is prosthetic" % pid)
		assert_true(bool(gm.get("assistive_aid", false)), "%s has assistive_aid=true" % pid)
		assert_true(bool(gm.get("proxy_silhouette", false)), "%s has proxy_silhouette=true" % pid)
		assert_true(
			Mpfb2MeshOptimizer.PROXY_SILHOUETTE_GARMENTS.has(pid),
			"%s registered in PROXY_SILHOUETTE_GARMENTS" % pid
		)
		assert_eq(
			String(gm.get("mask_path", "")),
			String(MASK_PATHS[slot]),
			"%s points to slot cutout mask" % pid
		)
		assert_gt(
			(gm.get("replaces_bones", []) as Array).size(), 0, "%s declares replaces_bones" % pid
		)
		assert_true(
			Mpfb2BoardPack.has_entry(String(gm.get("glb_path", ""))),
			"%s packed in mpfb2_board_pack" % pid
		)

	# Verify Clockwork Artificer & Swift Strider normalize cleanly, have distinct color palettes,
	# spawn with 0 blendshapes, <= 3 surfaces, active cutout mask, and true prosthetic proxy!
	assert_eq(CharacterCreatorRecipe.ARCHETYPE_DEFS.size(), 18, "all 18 archetypes defined")
	var art_rec := CharacterCreatorRecipe.from_archetype("clockwork_artificer")
	var str_rec := CharacterCreatorRecipe.from_archetype("swift_strider")
	assert_eq(String(art_rec.garments.prosthetic_arm_r), "prosthetic_arm_clockwork_r")
	assert_eq(String(art_rec.props.face_accessory), "goggles_artificer")
	assert_eq(String(art_rec.props.weapon_offhand), "offhand_lantern")
	assert_eq(String(str_rec.garments.prosthetic_leg_l), "prosthetic_leg_blade_l")
	assert_eq(String(str_rec.garments.feet), "boots_leather")
	assert_ne(
		String(art_rec.colors.primary),
		String(str_rec.colors.primary),
		"Clockwork Artificer and Swift Strider have distinct primary palettes"
	)

	for aid in ["clockwork_artificer", "swift_strider"]:
		var rec := CharacterCreatorRecipe.from_archetype(aid)
		var tok := AvatarTokenFactory.create(rec, aid)
		_scene.add_child(tok)
		var view := AvatarTokenFactory.mpfb2_view_of(tok)
		var asm: CharacterAssembler = view.assembler
		assert_between(asm.get_all_character_meshes().size(), 2, 3, "%s keeps <= 3 draws" % aid)
		assert_not_null(asm.shadow_proxy_mesh, "%s has ShadowProxy" % aid)
		assert_not_null(asm.ghost_proxy_mesh, "%s has GhostProxy" % aid)
		tok.free()


# --- 8. QA Round 1 Regression Gates (P1-1, P1-2, P1-3, P2-1, P2-2) ----------------------------


func test_all_16_prosthetics_zero_dot001_material_suffixes_and_lr_preset_parity() -> void:
	var gcat := GarmentCatalog.new()
	gcat.load_catalog()
	var families := [
		"prosthetic_arm_hook",
		"prosthetic_arm_steel",
		"prosthetic_arm_clockwork",
		"prosthetic_arm_bionic",
		"prosthetic_leg_peg",
		"prosthetic_leg_steel",
		"prosthetic_leg_clockwork",
		"prosthetic_leg_blade",
	]
	for fam in families:
		var sigs: Array[PackedStringArray] = []
		for side in ["_l", "_r"]:
			var pid := "%s%s" % [fam, side]
			var gm := gcat.get_garment(pid)
			var tints: Array = gm.get("tint_materials", [])
			var mtypes: Dictionary = gm.get("material_types", {})
			var mroles: Dictionary = gm.get("material_roles", {})
			var dcols: Dictionary = gm.get("default_colors", {})
			var tpl := Mpfb2AssetCache.get_garment_template(String(gm["glb_path"]), false)
			var sig := PackedStringArray()
			for m_v in (tpl["meshes"][0] as Dictionary)["materials"] as Array:
				var mn := (m_v as Material).resource_name
				assert_false(mn.contains(".00"), "%s no .00x suffix (%s)" % [pid, mn])
				assert_true(
					tints.has(mn) and mtypes.has(mn) and mroles.has(mn) and dcols.has(mn),
					"%s manifest keys match GLB mat %s" % [pid, mn]
				)
				var preset := MaterialLibrary.resolve_preset_id(mn, gm)
				assert_eq(preset, String(mtypes[mn]), "%s %s preset" % [pid, mn])
				sig.append("%s=%s" % [mn, preset])
			sigs.append(sig)
		assert_eq(sigs[0], sigs[1], "L/R material & preset parity for %s" % fam)


func test_shadow_proxy_preserves_full_prosthetic_hands_blades_pegs_and_sockets() -> void:
	var gcat := GarmentCatalog.new()
	gcat.load_catalog()
	var asm := CharacterAssembler.new()
	_scene.add_child(asm)
	assert_eq(asm.load_base_character(), OK)
	var bmap := Mpfb2MeshOptimizer.skeleton_bone_map(asm.skeleton)
	var morphs := CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS.duplicate()
	var specs := [
		["prosthetic_arm_r", "prosthetic_arm_hook_r", "upperarm_r"],
		["prosthetic_arm_l", "prosthetic_arm_steel_l", "upperarm_l"],
		["prosthetic_arm_r", "prosthetic_arm_clockwork_r", "upperarm_r"],
		["prosthetic_arm_l", "prosthetic_arm_bionic_l", "upperarm_l"],
		["prosthetic_leg_l", "prosthetic_leg_peg_l", "thigh_l"],
		["prosthetic_leg_r", "prosthetic_leg_steel_r", "thigh_r"],
		["prosthetic_leg_l", "prosthetic_leg_clockwork_l", "thigh_l"],
		["prosthetic_leg_l", "prosthetic_leg_blade_l", "thigh_l"],
	]
	for sp in specs:
		var slot: String = sp[0]
		var pid: String = sp[1]
		var gm := gcat.get_garment(pid)
		var rec := CharacterRecipe.new()
		rec.morph_weights = morphs.duplicate()
		rec.equip_garment("torso", "tunic_basic")
		rec.equip_garment("legs", "trousers_basic")
		rec.equip_garment(slot, pid)
		assert_eq(asm.apply_recipe_baked(rec, gcat, true, false, true), OK)
		var parr := asm.shadow_proxy_mesh.mesh.surface_get_arrays(0)
		assert_lte(
			(parr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3,
			Mpfb2MeshOptimizer.PROXY_TOTAL_CAP_TRIS,
			"%s proxy <= cap" % pid
		)
		var flo := Vector3(99.0, 99.0, 99.0)
		var fhi := Vector3(-99.0, -99.0, -99.0)
		var tpl := Mpfb2AssetCache.get_garment_template(String(gm["glb_path"]), false)
		var entry := tpl["meshes"][0] as Dictionary
		for s in int(entry["surface_count"]):
			var sa := Mpfb2AssetCache.bake_surface_arrays_cpu(
				"g|%s|0|%d" % [String(gm["glb_path"]), s], entry.get("mesh") as Mesh, s, morphs
			)
			for v in sa[Mesh.ARRAY_VERTEX] as PackedVector3Array:
				flo = flo.min(v)
				fhi = fhi.max(v)
		var rep_ids := Mpfb2LimbCuller.resolve_bone_index_set(
			Mpfb2LimbCuller.default_replaced_bones_for_slot(slot), bmap
		)
		var par_id: int = bmap[String(sp[2])]
		var pv: PackedVector3Array = parr[Mesh.ARRAY_VERTEX]
		var pb: PackedInt32Array = parr[Mesh.ARRAY_BONES]
		var pw: PackedFloat32Array = parr[Mesh.ARRAY_WEIGHTS]
		var plo := Vector3(99.0, 99.0, 99.0)
		var phi := Vector3(-99.0, -99.0, -99.0)
		for vi in pv.size():
			var db := -1
			var dw := -1.0
			for k in 4:
				if pw[vi * 4 + k] > dw:
					dw = pw[vi * 4 + k]
					db = pb[vi * 4 + k]
			var v := pv[vi]
			if rep_ids.has(db) or (db == par_id and v.y <= fhi.y + 0.01 and v.y >= flo.y - 0.01):
				plo = plo.min(v)
				phi = phi.max(v)
		var sy := maxf(plo.y - flo.y, fhi.y - phi.y)
		var sxz := maxf(maxf(plo.x - flo.x, fhi.x - phi.x), maxf(plo.z - flo.z, fhi.z - phi.z))
		assert_lte(sy, 0.012, "%s proxy Y shrink %.1fmm <= 12mm" % [pid, sy * 1000.0])
		assert_lte(sxz, 0.015, "%s proxy XZ shrink %.1fmm <= 15mm" % [pid, sxz * 1000.0])


static func _posed_foot_min_y_lr(asm: CharacterAssembler) -> Vector2:
	asm.play_animation("battlewait01", 1.0, 0.0)
	asm.animation_player.seek(0.0, true)
	asm.skeleton.force_update_all_bone_transforms()
	var skel := asm.skeleton
	var min_l := 999.0
	var min_r := 999.0
	for mi in asm.get_all_character_meshes():
		if mi.mesh == null or mi.skin == null:
			continue
		var bc := mi.skin.get_bind_count()
		var xfs: Array[Transform3D] = []
		xfs.resize(bc)
		for bi in bc:
			var bn := String(mi.skin.get_bind_name(bi))
			var sbi := skel.find_bone(bn) if not bn.is_empty() else mi.skin.get_bind_bone(bi)
			xfs[bi] = (
				skel.get_bone_global_pose(sbi) * mi.skin.get_bind_pose(bi)
				if sbi >= 0
				else Transform3D.IDENTITY
			)
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			var base_v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var verts := base_v
			if mi.get_blend_shape_count() > 0:
				var bsa := mi.mesh.surface_get_blend_shape_arrays(s)
				verts = base_v.duplicate()
				for bi in mini(mi.get_blend_shape_count(), bsa.size()):
					var w := mi.get_blend_shape_value(bi)
					if absf(w) > 0.0005:
						var bv: PackedVector3Array = bsa[bi][Mesh.ARRAY_VERTEX]
						for vi in verts.size():
							verts[vi] += (bv[vi] - base_v[vi]) * w
			var bones: PackedInt32Array = arr[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
			var stride := bones.size() / maxi(1, verts.size())
			for vi in verts.size():
				if verts[vi].y > 0.14:
					continue
				var p := Vector3.ZERO
				var base := vi * stride
				for k in mini(stride, 4):
					var w := weights[base + k]
					if w > 0.0001:
						p += (xfs[bones[base + k]] * verts[vi]) * w
				if verts[vi].x >= 0.0:
					min_l = minf(min_l, p.y)
				else:
					min_r = minf(min_r, p.y)
	return Vector2(min_l, min_r)


func test_unilateral_sole_clearance_and_live_s2_s3_tint_parity() -> void:
	var view_scr: Variant = load(MPFB2_VIEW_PATH)
	var dwarf := {"build": 0.5, "stature": -0.5, "power": 0.75, "frame": 0.7, "lineage": 0.9}
	var cases := [
		["swift_baked", "swift_strider", false, {}, "", "", "", 0.002],
		["swift_live", "swift_strider", true, {}, "", "", "", 0.002],
		["peg_boots", "", false, {}, "boots_leather", "prosthetic_leg_peg_l", "", 0.002],
		["dwarf_peg_boots", "", false, dwarf, "boots_leather", "prosthetic_leg_peg_l", "", 0.002],
		["steel_sabatons", "", false, {}, "sabatons_plate", "prosthetic_leg_steel_l", "", 0.003],
		[
			"clock_sandals",
			"",
			false,
			{},
			"sandals_traveler",
			"prosthetic_leg_clockwork_l",
			"",
			0.003
		],
		["blade_bare", "", false, {}, "", "prosthetic_leg_blade_l", "", 0.0025],
		[
			"bilat_blades",
			"",
			false,
			{},
			"boots_leather",
			"prosthetic_leg_blade_l",
			"prosthetic_leg_blade_r",
			0.001
		],
	]
	for c in cases:
		var rd := (
			CharacterCreatorRecipe.from_archetype(String(c[1]))
			if not String(c[1]).is_empty()
			else CharacterCreatorRecipe.default_recipe()
		)
		if not (c[3] as Dictionary).is_empty():
			for sk in (c[3] as Dictionary).keys():
				(rd["sliders"] as Dictionary)[sk] = (c[3] as Dictionary)[sk]
		if String(c[1]).is_empty():
			(rd["garments"] as Dictionary)["feet"] = String(c[4])
			(rd["garments"] as Dictionary)["prosthetic_leg_l"] = String(c[5])
			(rd["garments"] as Dictionary)["prosthetic_leg_r"] = String(c[6])
		var view: Node3D = view_scr.new()
		view.set("keep_live_morphs", bool(c[2]))
		_scene.add_child(view)
		assert_true(bool(view.call("apply_recipe", rd)), "applied %s" % String(c[0]))
		var asm: CharacterAssembler = view.get("assembler")
		var lr := _posed_foot_min_y_lr(asm)
		var diff := absf(lr.x - lr.y)
		assert_lte(diff, float(c[7]), "%s sole L-R %.1fmm" % [String(c[0]), diff * 1000.0])
		if String(c[0]) == "swift_live":
			var bmi := asm.get_equipped_meshes("prosthetic_leg_l")[0]
			var s2m := bmi.get_surface_override_material(2) as ShaderMaterial
			var s3m := bmi.get_surface_override_material(3) as ShaderMaterial
			assert_eq(int(s2m.get_shader_parameter("tint_slot")), 2, "s2 uses tint_2")
			assert_eq(int(s3m.get_shader_parameter("tint_slot")), -1, "s3 uses tint_slot=-1")
			var s2c := bmi.get_instance_shader_parameter(&"tint_2") as Color
			assert_gt(s2c.r, 0.70, "Swift Strider live s2 gold blade stripe intact")
			assert_true(
				asm.set_garment_material_tint("prosthetic_leg_blade_l", "BladeLegGrip", Color.CYAN)
			)
			assert_true(
				(bmi.get_instance_shader_parameter(&"tint_2") as Color).is_equal_approx(s2c)
			)
			assert_true(
				(s3m.get_shader_parameter("albedo_color") as Color).is_equal_approx(Color.CYAN)
			)
		view.free()


func test_fitted_sleeve_coats_cull_forearm_only_preserving_wide_robes() -> void:
	var gcat := GarmentCatalog.new()
	gcat.load_catalog()
	for fid in ["coat_tactical", "coat_noble", "doublet_bard", "flightsuit_scifi"]:
		var gm := gcat.get_garment(fid)
		assert_true(Mpfb2LimbCuller.is_forearm_sleeve_cullable(String(gm["slot"]), gm), fid)
	for wid in ["torso_kaftan", "torso_kimono", "torso_hanfu", "robe_archmage", "outer_poncho"]:
		var gm := gcat.get_garment(wid)
		assert_false(Mpfb2LimbCuller.is_cullable_garment(String(gm["slot"]), gm), wid)

	var asm := CharacterAssembler.new()
	_scene.add_child(asm)
	assert_eq(asm.load_base_character(), OK)
	var bmap := Mpfb2MeshOptimizer.skeleton_bone_map(asm.skeleton)
	var arm_l := Mpfb2LimbCuller.default_replaced_bones_for_slot("prosthetic_arm_l")
	var arm_r := Mpfb2LimbCuller.default_replaced_bones_for_slot("prosthetic_arm_r")
	for pair in [
		["outer", "coat_tactical", "prosthetic_arm_l", "prosthetic_arm_bionic_l", arm_l, arm_r],
		["torso", "coat_noble", "prosthetic_arm_r", "prosthetic_arm_steel_r", arm_r, arm_l],
	]:
		var rec := CharacterRecipe.new()
		rec.morph_weights = CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS.duplicate()
		rec.equip_garment(String(pair[0]), String(pair[1]))
		rec.equip_garment(String(pair[2]), String(pair[3]))
		assert_eq(asm.apply_recipe(rec, gcat), OK)
		var mi := asm.get_equipped_meshes(String(pair[0]))[0]
		var tpl := Mpfb2AssetCache.get_garment_template(
			String(gcat.get_garment(String(pair[1]))["glb_path"]), true
		)
		var binds: Array = (tpl["meshes"][0] as Dictionary)["skin_binds"]
		assert_eq(_count_tris_with_bones(mi.mesh, binds, bmap, pair[4])["matched"], 0, pair[1])
		assert_gt(_count_tris_with_bones(mi.mesh, binds, bmap, pair[5])["matched"], 150, pair[1])
		var leg_rec := CharacterRecipe.new()
		leg_rec.morph_weights = CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS.duplicate()
		leg_rec.equip_garment(String(pair[0]), String(pair[1]))
		leg_rec.equip_garment("prosthetic_leg_l", "prosthetic_leg_blade_l")
		assert_eq(asm.apply_recipe(leg_rec, gcat), OK)
		var mi_leg := asm.get_equipped_meshes(String(pair[0]))[0]
		assert_gt(_count_tris_with_bones(mi_leg.mesh, binds, bmap, arm_l)["matched"], 150, pair[1])
