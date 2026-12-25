extends GutTest

## Unit & integration tests for Ticket 72 / Wave 12A-0 Foundation:
## 1. Manifest-driven lazy GarmentCatalog + backfilled metadata on all 47 existing garments
## 2. 16-tile 4x4 UV2 face/skin marks atlas (1024x1024) x all 3 H4 face styles (stride 32, 10/16 IU)
## 3. 10 curated skin swatches (porcelain -> deep brown -> ebony + sage/slate-fae) & Colors UI fit
## 4. Combinable inclusive prop slots (ear_accessory, aid_body, aid_crutch_r/l) + legacy migration
## 5. 500-iteration Ethical Randomizer test asserting 0/500 assistive aids auto-rolled

const FACE_MARKS_ATLAS_PATH := "res://assets/materials/face_marks_atlas.png"
const BODY_SHADER_PATH := "res://addons/character_creator/shaders/body_cutout.gdshader"
const COMMON_INC_PATH := "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"
const CREATOR_PATH := "res://scenes/ui/mpfb2_character_creator.gd"
const MOODS_PATH := "res://utils/mpfb2_preview_moods.gd"
const MPFB2_VIEW_PATH := "res://scenes/board_token/mpfb2_token_view.gd"

const NEW_INCLUSIVE_MARKS: Array[Dictionary] = [
	{"id": "vitiligo_face", "index": 9},
	{"id": "birthmark_cheek", "index": 10},
	{"id": "scar_burn_temple", "index": 11},
	{"id": "cultural_bindi_tilak", "index": 12},
	{"id": "cultural_kohl_dots", "index": 13},
	{"id": "cultural_henna_brows", "index": 14},
	{"id": "freckles_heavy", "index": 15},
	{"id": "laugh_lines_age", "index": 16},
]

const EXPECTED_SKIN_SWATCHES: Array[String] = [
	"#f2d2bc",
	"#ecc5a8",
	"#e0ae88",
	"#d49f79",
	"#b37856",
	"#8a583b",
	"#5b3724",
	"#3b2318",
	"#a8ba9e",
	"#9eaac4",
]

var _old_scene: Node = null
var _scene: Node3D = null


func before_each() -> void:
	_old_scene = get_tree().current_scene
	_scene = Node3D.new()
	_scene.name = "Mpfb2Wave12aFoundationTestScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene


func after_each() -> void:
	for node in _scene.find_children("ColorRect", "ColorRect", true, false):
		UIManager.unregister_overlay(node as Control)
	get_tree().current_scene = _old_scene
	_scene.free()


func _spawn_token(recipe: Dictionary, label: String = "Hero") -> BoardToken:
	var tok := AvatarTokenFactory.create(recipe, label)
	_scene.add_child(tok)
	return tok


static func _count_instance_uniforms(shader_path: String) -> int:
	var common_src := FileAccess.get_file_as_string(COMMON_INC_PATH)
	var sh_src := FileAccess.get_file_as_string(shader_path)
	var count := 0
	for src in [common_src, sh_src]:
		for line in src.split("\n"):
			if line.strip_edges().begins_with("instance uniform "):
				count += 1
	return count


# --- 1. Manifest-Driven Lazy GarmentCatalog ---------------------------------------------------


func test_garment_catalog_backfilled_manifests_and_zero_table_edit_registration() -> void:
	var gcat := GarmentCatalog.new()
	assert_eq(gcat.load_catalog(), 47, "GarmentCatalog loads all 47 existing garments")

	# Verify Ticket 78 hood_ranger hair_mode: "hood_front" and all 47 material_roles preserved.
	assert_eq(gcat.get_hair_mode("hood_ranger"), "hood_front", "hood_ranger keeps hood_front")
	assert_eq(gcat.get_proxy_silhouette_tris("hood_ranger"), 220, "hood_ranger proxy tris == 220")
	assert_true(gcat.is_flowing("cloak_traveler"), "cloak_traveler declares flowing=true")
	assert_true(gcat.is_tall_crown("hair_curly_afro"), "hair_curly_afro declares tall_crown=true")
	assert_false(gcat.is_tall_crown("hair_short_crop"), "hair_short_crop declares tall_crown=false")

	for g_v in gcat.get_all_garments():
		var gm := g_v as Dictionary
		var gid := String(gm["id"])
		var mats: Array = gm.get("tint_materials", [])
		var roles: Dictionary = gm.get("material_roles", {})
		assert_eq(
			roles.size(),
			mats.size(),
			"%s manifest declares material_roles for all %d tint_materials" % [gid, mats.size()]
		)

	# Register synthetic future Wave 12A garments directly into GarmentCatalog with ZERO edits
	# to utils/mpfb2/character_catalog_data.gd and confirm every CharacterCreatorRecipe API works!
	assert_true(
		(
			gcat
			. register_manifest(
				{
					"id": "head_hijab_test",
					"display_name": "Modest Hijab",
					"slot": "head",
					"glb_path": "res://assets/garments/hood_ranger/hood_ranger.glb",
					"tint_materials": ["HijabCloth", "HijabTrim"],
					"material_roles": {"HijabCloth": "primary", "HijabTrim": "accent"},
					"aesthetic_tags": ["world_folk", "outfits"],
					"hair_mode": "hide",
					"proxy_silhouette": 220,
				}
			)
		)
	)
	assert_true(
		(
			gcat
			. register_manifest(
				{
					"id": "torso_kaftan_test",
					"display_name": "Embroidered Kaftan",
					"slot": "torso",
					"glb_path": "res://assets/garments/robe_archmage/robe_archmage.glb",
					"tint_materials": ["KaftanCloth", "KaftanEmbroidery"],
					"material_roles": {"KaftanCloth": "primary", "KaftanEmbroidery": "accent"},
					"aesthetic_tags": ["world_folk", "outfits"],
					"flowing": true,
					"proxy_silhouette": true,
					"proxy_silhouette_tris": 380,
				}
			)
		)
	)
	assert_true(
		(
			gcat
			. register_manifest(
				{
					"id": "hair_afro_puffs_test",
					"display_name": "Afro Puffs",
					"slot": "hair",
					"glb_path": "res://assets/garments/hair_curly_afro/hair_curly_afro.glb",
					"tint_materials": ["AfroPuffsHair"],
					"material_roles": {"AfroPuffsHair": "hair"},
					"aesthetic_tags": ["coily", "protective"],
					"tall_crown": true,
				}
			)
		)
	)

	var slots := CharacterCreatorRecipe.wardrobe_slots_with_items(gcat)
	var by_slot: Dictionary = {}
	for sdef in slots:
		var ids: Array[String] = []
		for it_v in sdef.get("items", []):
			ids.append(String((it_v as Dictionary)["id"]))
		by_slot[String(sdef["id"])] = ids

	assert_true((by_slot["head"] as Array).has("head_hijab_test"), "head_hijab_test auto-listed")
	assert_true(
		(by_slot["torso"] as Array).has("torso_kaftan_test"), "torso_kaftan_test auto-listed"
	)
	assert_true(
		(by_slot["hair"] as Array).has("hair_afro_puffs_test"), "hair_afro_puffs_test auto-listed"
	)
	assert_true(
		CharacterCreatorRecipe.is_skinned_garment("head_hijab_test", gcat),
		"is_skinned_garment resolves dynamic GarmentCatalog item"
	)
	assert_true(
		CharacterCreatorRecipe.is_flowing_garment("torso_kaftan_test", gcat),
		"is_flowing_garment reads manifest flowing=true"
	)
	assert_true(
		CharacterCreatorRecipe.is_tall_crown_hair("hair_afro_puffs_test", gcat),
		"is_tall_crown_hair reads manifest tall_crown=true"
	)
	assert_eq(
		Mpfb2MeshOptimizer.proxy_silhouette_target(
			"torso_kaftan_test", gcat.get_garment("torso_kaftan_test")
		),
		380,
		"proxy_silhouette_target reads manifest proxy_silhouette_tris"
	)
	assert_eq(
		Mpfb2MeshOptimizer.proxy_silhouette_target(
			"head_hijab_test", gcat.get_garment("head_hijab_test")
		),
		220,
		"proxy_silhouette_target reads numeric proxy_silhouette shorthand"
	)

	var test_rec := CharacterCreatorRecipe.default_recipe()
	test_rec["garments"] = {
		"head": "head_hijab_test",
		"torso": "torso_kaftan_test",
		"hair": "hair_afro_puffs_test",
	}
	assert_eq(
		CharacterCreatorRecipe.resolve_hair_mode(test_rec, null, gcat),
		"hide",
		"resolve_hair_mode reads manifest hair_mode=hide from GarmentCatalog"
	)
	assert_true(
		CharacterCreatorRecipe.should_hide_hair(test_rec, "", null, gcat),
		"should_hide_hair respects dynamic manifest hair_mode=hide"
	)
	var tints := CharacterCreatorRecipe.resolve_garment_material_tints(test_rec, gcat)
	assert_true(tints.has("torso_kaftan_test"), "dynamic garment resolves semantic material tints")
	assert_eq(
		(tints["torso_kaftan_test"] as Dictionary).size(),
		2,
		"both KaftanCloth and KaftanEmbroidery tint cleanly via manifest material_roles"
	)


# --- 2. 16-Tile 4x4 UV2 Marks Atlas & Stride-32 Face State Packing ----------------------------


func test_16_uv2_marks_times_3_face_styles_stride_32_and_10_uniforms() -> void:
	assert_eq(MaterialLibrary.FACE_STATE_STYLE_STRIDE, 32, "MaterialLibrary stride == 32")
	assert_eq(MaterialLibrary.FACE_MARKS_GRID, Vector2(4.0, 4.0), "FACE_MARKS_GRID == 4x4")
	assert_eq(MaterialLibrary.FACE_MARKS_COUNT, 16, "FACE_MARKS_COUNT == 16")
	assert_eq(
		_count_instance_uniforms(BODY_SHADER_PATH),
		10,
		"body_cutout.gdshader stays strictly at 10/16 instance uniforms"
	)

	# Verify 1024x1024 4x4 atlas texture + landmark coverage for all 8 new inclusive marks.
	var tex := ResourceLoader.load(FACE_MARKS_ATLAS_PATH) as Texture2D
	assert_not_null(tex)
	var img := tex.get_image()
	assert_eq(img.get_width(), 1024)
	assert_eq(img.get_height(), 1024)
	assert_true(img.is_compressed(), "1024x1024 atlas is VRAM compressed")
	assert_true(img.has_mipmaps(), "1024x1024 atlas has mipmaps")

	var raw := Image.load_from_file(ProjectSettings.globalize_path(FACE_MARKS_ATLAS_PATH))
	assert_not_null(raw)
	# Cultural bindi sits cleanly centered at glabella (tile col=3, row=2, u=0.500, v=0.244).
	var bindi_px := raw.get_pixel(3 * 256 + 128, 2 * 256 + int(round(0.244 * 256.0)))
	assert_gt(bindi_px.a, 0.70, "cultural_bindi_tilak aligns cleanly on H4 glabella")
	# Vitiligo cheek patch covers left cheek (tile col=0, row=2, u=0.26, v=0.50).
	var viti_px := raw.get_pixel(int(round(0.26 * 256.0)), 2 * 256 + int(round(0.50 * 256.0)))
	assert_gt(viti_px.a, 0.50, "vitiligo_face covers H4 left cheek organically")

	# Verify every new inclusive mark ID & index 9..16.
	assert_eq(CharacterCreatorRecipe.FACE_MARK_DEFS.size(), 16)
	for entry in NEW_INCLUSIVE_MARKS:
		var mid := String(entry["id"])
		var expected_idx := int(entry["index"])
		assert_eq(
			CharacterCreatorRecipe.face_mark_index(mid),
			expected_idx,
			"%s maps to 1-based index %d" % [mid, expected_idx]
		)
		var mdef := CharacterCreatorRecipe.face_mark_def(mid)
		assert_false(String(mdef.get("default_color", "")).is_empty(), "%s has default tint" % mid)

	# Verify ALL 16 marks + none (0..16) x ALL 3 H4 face styles (0..2) pack cleanly with stride 32,
	# share 1 immutable ShaderMaterial (+0 draws), and survive expression transitions!
	var base_rec := CharacterCreatorRecipe.from_archetype("paladin")
	var tok := _spawn_token(base_rec, "Stride32Hero")
	var view := AvatarTokenFactory.mpfb2_view_of(tok)
	var body_mi: MeshInstance3D = view.assembler.body_mesh
	var ref_mat: Material = body_mi.get_active_material(0)
	var marks_grid: Variant = (ref_mat as ShaderMaterial).get_shader_parameter("face_marks_grid")
	assert_eq(marks_grid, Vector2(4.0, 4.0), "bound body ShaderMaterial uses 4x4 face_marks_grid")

	var mark_ids: Array[String] = [""]
	for mdef in CharacterCreatorRecipe.FACE_MARK_DEFS:
		mark_ids.append(String(mdef["id"]))

	for style_idx in 3:
		var style_id := String(CharacterCreatorRecipe.FACE_STYLES[style_idx]["id"])
		for mark_idx in mark_ids.size():
			var rec := base_rec.duplicate(true)
			rec["face_style"] = style_id
			rec["face_mark"] = mark_ids[mark_idx]
			assert_true(AvatarTokenFactory.set_recipe(tok, rec))
			assert_same(
				body_mi.get_active_material(0),
				ref_mat,
				"mark %d x style %s reuses shared ShaderMaterial" % [mark_idx, style_id]
			)
			var st: Vector4 = body_mi.get_instance_shader_parameter(&"face_state")
			var expected_w := mark_idx + style_idx * 32
			assert_eq(
				int(round(st.w)),
				expected_w,
				"mark %d x style %d packs to w=%d" % [mark_idx, style_idx, expected_w]
			)
			assert_eq(int(round(st.w)) % 32, mark_idx, "mod 32 recovers mark_idx")
			assert_eq(int(round(st.w)) / 32, style_idx, "div 32 recovers style_idx")

	# Verify highest packed value (mark 16 + style 2 * 32 = 80) survives every live expression!
	for clip in [
		"idle", "combat_idle", "attack_melee", "cast_spell", "damage01", "down01", "victory"
	]:
		view.expression_controller.call("sync_now", clip, 0.45)
		var st_e: Vector4 = body_mi.get_instance_shader_parameter(&"face_state")
		assert_eq(
			int(round(st_e.w)),
			16 + 2 * 32,
			"packed w=80 (laugh_lines_age + sculpted_iconic) survives '%s'" % clip
		)
	tok.free()


# --- 3. 10 Curated Skin Swatches --------------------------------------------------------------


func test_ten_curated_skin_swatches_span_porcelain_to_ebony_plus_fantasy() -> void:
	var skin_def: Dictionary = {}
	for cdef in CharacterCreatorRecipe.COLOR_SLOTS:
		if String(cdef["id"]) == "skin":
			skin_def = cdef
			break
	assert_false(skin_def.is_empty(), "skin color slot found")
	var swatches: Array = skin_def.get("swatches", [])
	assert_eq(swatches.size(), 10, "skin palette expanded to 10 curated swatches")
	for i in EXPECTED_SKIN_SWATCHES.size():
		assert_eq(
			String(swatches[i]).to_lower(),
			EXPECTED_SKIN_SWATCHES[i],
			"skin swatch %d matches %s" % [i, EXPECTED_SKIN_SWATCHES[i]]
		)
	# First 8 human tones strictly descend in luminance from porcelain #f2d2bc to ebony #3b2318.
	for i in range(7):
		var lum_hi := Color.html(String(swatches[i])).get_luminance()
		var lum_lo := Color.html(String(swatches[i + 1])).get_luminance()
		assert_gt(
			lum_hi,
			lum_lo,
			(
				"human skin swatch %d (%s) brighter than %d (%s)"
				% [i, swatches[i], i + 1, swatches[i + 1]]
			)
		)


# --- 4. Combinable Inclusive Prop Slots + Legacy earrings_hoop Migration ----------------------


func test_ear_accessory_combines_with_face_accessory_and_migrates_legacy_earrings() -> void:
	var pcat := PropCatalog.new()
	pcat.load_catalog()
	assert_true(pcat.has_prop("earrings_hoop"), "earrings_hoop registered in PropCatalog")
	assert_eq(
		String(pcat.get_prop("earrings_hoop")["slot"]),
		"ear_accessory",
		"earrings_hoop migrated to ear_accessory slot"
	)

	# Legacy save migration in CharacterCreatorRecipe.normalized():
	var legacy := CharacterCreatorRecipe.default_recipe()
	legacy["props"] = {"face_accessory": "earrings_hoop"}
	var migrated := CharacterCreatorRecipe.normalized(legacy, pcat)
	assert_false(
		(migrated["props"] as Dictionary).has("face_accessory"),
		"legacy face_accessory: earrings_hoop removed from face_accessory"
	)
	assert_eq(
		String((migrated["props"] as Dictionary).get("ear_accessory", "")),
		"earrings_hoop",
		"legacy face_accessory: earrings_hoop promoted to ear_accessory"
	)

	# Legacy save migration in CharacterRecipe.from_dict() Resource class:
	var cr := CharacterRecipe.from_dict({"equipped_props": {"face_accessory": "earrings_hoop"}})
	assert_false(cr.equipped_props.has("face_accessory"))
	assert_eq(String(cr.equipped_props.get("ear_accessory", "")), "earrings_hoop")

	# Simultaneous combination: glasses_round (face_accessory) + earrings_hoop (ear_accessory)!
	var combo := CharacterCreatorRecipe.from_archetype("archmage")
	combo["props"] = {
		"face_accessory": "glasses_round",
		"ear_accessory": "earrings_hoop",
		"weapon_main": "staff_arcane",
	}
	var norm_combo := CharacterCreatorRecipe.normalized(combo, pcat)
	assert_eq(String(norm_combo["props"]["face_accessory"]), "glasses_round")
	assert_eq(String(norm_combo["props"]["ear_accessory"]), "earrings_hoop")

	# Board token bakes BOTH glasses_round AND earrings_hoop into MergedGarments (+0 draws, +0 nodes)!
	var glasses_only := combo.duplicate(true)
	(glasses_only["props"] as Dictionary).erase("ear_accessory")
	var tok_g := _spawn_token(glasses_only, "GlassesOnly")
	var tok_ge := _spawn_token(norm_combo, "GlassesAndEarrings")
	var asm_g: CharacterAssembler = AvatarTokenFactory.mpfb2_view_of(tok_g).assembler
	var asm_ge: CharacterAssembler = AvatarTokenFactory.mpfb2_view_of(tok_ge).assembler
	assert_eq(
		asm_ge.get_all_character_meshes().size(),
		asm_g.get_all_character_meshes().size(),
		"glasses + earrings keeps exact same visible draw count (+0 draws)"
	)
	var g_tris := (
		(
			(
				asm_g._merged_garments_mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX]
				as PackedInt32Array
			)
			. size()
		)
		/ 3
	)
	var ge_tris := (
		(
			(
				asm_ge._merged_garments_mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX]
				as PackedInt32Array
			)
			. size()
		)
		/ 3
	)
	assert_gt(
		ge_tris,
		g_tris + 300,
		(
			"MergedGarments includes earrings_hoop triangles alongside glasses_round (+%d tris)"
			% (ge_tris - g_tris)
		)
	)
	tok_g.free()
	tok_ge.free()

	# Mastoid-root ear offset clears pointed elf ears (lineage = -1.0).
	var ear_m := pcat.get_prop("earrings_hoop")
	var human_xf := Mpfb2PropAttacher.compute_prop_anchor_transform(
		ear_m, {"build": 0.0, "power": 0.25, "lineage": 0.0}, {}
	)
	var elf_xf := Mpfb2PropAttacher.compute_prop_anchor_transform(
		ear_m, {"build": 0.0, "power": 0.25, "lineage": -1.0}, {}
	)
	assert_lt(elf_xf.origin.z, human_xf.origin.z, "elf mastoid offset clears pointed pinna (-Z)")
	assert_lt(elf_xf.origin.y, human_xf.origin.y, "elf mastoid offset lowers cleanly (-Y)")


func test_aid_body_and_forearm_crutch_slot_coexistence_and_mutual_exclusion() -> void:
	var pcat := PropCatalog.new()
	pcat.load_catalog()
	# Register synthetic Wave 12A assistive props so we exercise full slot & anchor pipelines now.
	(
		pcat
		. register_manifest(
			{
				"id": "aid_insulin_pump",
				"display_name": "Insulin Pump",
				"slot": "aid_body",
				"attach_bone": "pelvis",
				"anchor_offset": [0.16, 0.02, 0.04],
				"glb_path": "res://assets/props/offhand_lantern/offhand_lantern.glb",
				"assistive_aid": true,
			}
		)
	)
	(
		pcat
		. register_manifest(
			{
				"id": "aid_forearm_crutch_r",
				"display_name": "Right Forearm Crutch",
				"slot": "aid_crutch_r",
				"attach_bone": "lowerarm_r",
				"grip_style": "one_handed",
				"glb_path": "res://assets/props/wand_crystal/wand_crystal.glb",
				"assistive_aid": true,
			}
		)
	)
	(
		pcat
		. register_manifest(
			{
				"id": "aid_forearm_crutch_l",
				"display_name": "Left Forearm Crutch",
				"slot": "aid_crutch_l",
				"attach_bone": "lowerarm_l",
				"grip_style": "one_handed",
				"glb_path": "res://assets/props/wand_crystal/wand_crystal.glb",
				"assistive_aid": true,
			}
		)
	)

	# 1. aid_body coexists cleanly with weapons, shield, back pack, glasses, and earrings!
	var body_aid_rec := CharacterCreatorRecipe.from_archetype("paladin")
	body_aid_rec["props"]["aid_body"] = "aid_insulin_pump"
	body_aid_rec["props"]["back_item"] = "pack_adventurer_bedroll"
	body_aid_rec["props"]["face_accessory"] = "glasses_round"
	body_aid_rec["props"]["ear_accessory"] = "earrings_hoop"
	var nb := CharacterCreatorRecipe.normalized(body_aid_rec, pcat)
	assert_eq(String(nb["props"]["aid_body"]), "aid_insulin_pump")
	assert_eq(String(nb["props"]["weapon_main"]), "sword_longsword")
	assert_eq(String(nb["props"]["weapon_offhand"]), "shield_heater_knight")
	assert_eq(String(nb["props"]["back_item"]), "pack_adventurer_bedroll")

	# 2. Bilateral crutches (aid_crutch_r + aid_crutch_l) coexist and clear both hand weapons.
	var bilat := CharacterCreatorRecipe.from_archetype("paladin")
	bilat["props"]["aid_crutch_r"] = "aid_forearm_crutch_r"
	bilat["props"]["aid_crutch_l"] = "aid_forearm_crutch_l"
	var n_bilat := CharacterCreatorRecipe.normalized(bilat, pcat)
	assert_eq(String(n_bilat["props"]["aid_crutch_r"]), "aid_forearm_crutch_r")
	assert_eq(String(n_bilat["props"]["aid_crutch_l"]), "aid_forearm_crutch_l")
	assert_false((n_bilat["props"] as Dictionary).has("weapon_main"))
	assert_false((n_bilat["props"] as Dictionary).has("weapon_offhand"))

	# 3. Right crutch coexists cleanly with off-hand item while clearing right weapon_main.
	var right_crutch := CharacterCreatorRecipe.from_archetype("paladin")
	right_crutch["props"]["aid_crutch_r"] = "aid_forearm_crutch_r"
	var n_rc := CharacterCreatorRecipe.normalized(right_crutch, pcat)
	assert_eq(String(n_rc["props"]["aid_crutch_r"]), "aid_forearm_crutch_r")
	assert_eq(
		String(n_rc["props"]["weapon_offhand"]),
		"shield_heater_knight",
		"aid_crutch_r coexists with weapon_offhand"
	)
	assert_false(
		(n_rc["props"] as Dictionary).has("weapon_main"),
		"aid_crutch_r clears conflicting right-hand weapon_main"
	)

	# 4. Left crutch coexists cleanly with 1H weapon_main while clearing off-hand & 2H main.
	var left_1h := CharacterCreatorRecipe.from_archetype("paladin")
	left_1h["props"]["aid_crutch_l"] = "aid_forearm_crutch_l"
	var n_l1 := CharacterCreatorRecipe.normalized(left_1h, pcat)
	assert_eq(String(n_l1["props"]["aid_crutch_l"]), "aid_forearm_crutch_l")
	assert_eq(
		String(n_l1["props"]["weapon_main"]),
		"sword_longsword",
		"aid_crutch_l coexists with 1H weapon_main"
	)
	assert_false((n_l1["props"] as Dictionary).has("weapon_offhand"))

	var left_2h := CharacterCreatorRecipe.from_archetype("archmage")
	left_2h["props"]["aid_crutch_l"] = "aid_forearm_crutch_l"
	var n_l2 := CharacterCreatorRecipe.normalized(left_2h, pcat)
	assert_eq(String(n_l2["props"]["aid_crutch_l"]), "aid_forearm_crutch_l")
	assert_false(
		(n_l2["props"] as Dictionary).has("weapon_main"),
		"aid_crutch_l clears conflicting 2H weapon_main (staff_arcane)"
	)

	# 5. Grip hands & anchor clearance for aid_body and forearm crutches.
	var grip_rc := Mpfb2PropAttacher.resolve_grip_hands(n_rc["props"] as Dictionary, pcat)
	assert_true(bool(grip_rc["right"]), "aid_crutch_r curls right hand grip")
	var grip_bilat := Mpfb2PropAttacher.resolve_grip_hands(n_bilat["props"] as Dictionary, pcat)
	assert_true(bool(grip_bilat["right"]) and bool(grip_bilat["left"]), "bilateral crutches grip")

	var pump_slim := Mpfb2PropAttacher.compute_prop_anchor_transform(
		pcat.get_prop("aid_insulin_pump"), {"build": -0.5, "power": 0.0, "lineage": 0.0}, {}
	)
	var pump_armored := Mpfb2PropAttacher.compute_prop_anchor_transform(
		pcat.get_prop("aid_insulin_pump"),
		{"build": 0.8, "power": 0.8, "lineage": 0.9},
		{"armor": "cuirass_plate"}
	)
	assert_gt(
		pump_armored.origin.x,
		pump_slim.origin.x,
		"pelvis aid_body clears heavy armored waist outward (+X)"
	)

	# 6. Empty new slots on disk are tolerated gracefully by Creator UI (no empty boxes / 0 errors).
	var creator_script: Variant = load(CREATOR_PATH)
	var creator: Node = creator_script.open_for_new(_scene)
	creator.select_tab(&"hair_face")
	var prop_rows: Dictionary = creator.get("prop_rows")
	assert_true(prop_rows.has("ear_accessory"), "Hair & Face exposes Ear & Hearing slot")
	creator.pick_face_accessory("glasses_round")
	creator.pick_prop("ear_accessory", "earrings_hoop")
	assert_eq(String(creator.recipe.props.face_accessory), "glasses_round")
	assert_eq(String(creator.recipe.props.ear_accessory), "earrings_hoop")
	creator.select_tab(&"gear")
	assert_false(
		(creator.get("prop_rows") as Dictionary).has("aid_body"),
		"empty aid_body slot omitted cleanly from Gear pane until Wave 12A assets land"
	)
	creator.cancel()


# --- 5. 500-Iteration Ethical Randomizer Test (0/500 assistive aids auto-rolled!) ------------


func test_ethical_surprise_recipe_never_rolls_assistive_aids_across_500_iterations() -> void:
	var moods: Variant = load(MOODS_PATH)

	# Build populated catalogs with synthetic `assistive_aid: true` items across EVERY slot so we
	# prove the data-driven filter blocks assistive aids even once Wave 12A/12B assets are present!
	var pcat := PropCatalog.new()
	pcat.load_catalog()
	var synthetic_aids: Array[Dictionary] = [
		{
			"id": "aid_walking_cane",
			"display_name": "Walking Cane",
			"slot": "weapon_main",
			"attach_bone": "hand_r",
			"glb_path": "res://assets/props/wand_crystal/wand_crystal.glb",
			"assistive_aid": true,
		},
		{
			"id": "aid_white_cane",
			"display_name": "White Mobility Cane",
			"slot": "weapon_main",
			"attach_bone": "hand_r",
			"glb_path": "res://assets/props/wand_crystal/wand_crystal.glb",
			"assistive_aid": true,
		},
		{
			"id": "blindfold_silk",
			"display_name": "Silk Blindfold",
			"slot": "face_accessory",
			"attach_bone": "head",
			"glb_path": "res://assets/props/mask_bandit_domino/mask_bandit_domino.glb",
			"assistive_aid": true,
		},
		{
			"id": "aid_hearing_aids",
			"display_name": "Hearing Aids",
			"slot": "ear_accessory",
			"attach_bone": "head",
			"glb_path": "res://assets/props/earrings_hoop/earrings_hoop.glb",
			"assistive_aid": true,
		},
		{
			"id": "aid_cochlear_implant",
			"display_name": "Cochlear Implant",
			"slot": "ear_accessory",
			"attach_bone": "head",
			"glb_path": "res://assets/props/earrings_hoop/earrings_hoop.glb",
			"assistive_aid": true,
		},
		{
			"id": "aid_insulin_pump",
			"display_name": "Insulin Pump",
			"slot": "aid_body",
			"attach_bone": "pelvis",
			"glb_path": "res://assets/props/offhand_lantern/offhand_lantern.glb",
			"assistive_aid": true,
		},
		{
			"id": "aid_forearm_crutch_r",
			"display_name": "Right Forearm Crutch",
			"slot": "aid_crutch_r",
			"attach_bone": "lowerarm_r",
			"glb_path": "res://assets/props/wand_crystal/wand_crystal.glb",
			"assistive_aid": true,
		},
		{
			"id": "aid_forearm_crutch_l",
			"display_name": "Left Forearm Crutch",
			"slot": "aid_crutch_l",
			"attach_bone": "lowerarm_l",
			"glb_path": "res://assets/props/wand_crystal/wand_crystal.glb",
			"assistive_aid": true,
		},
	]
	var aid_id_set := {}
	for entry in synthetic_aids:
		assert_true(pcat.register_manifest(entry))
		aid_id_set[String(entry["id"])] = true

	var gcat := GarmentCatalog.new()
	gcat.load_catalog()
	assert_true(
		(
			gcat
			. register_manifest(
				{
					"id": "prosthetic_arm_r_steel",
					"display_name": "Forged Steel Prosthetic Arm",
					"slot": "prosthetic_arm_r",
					"glb_path": "res://assets/garments/bracers_armored/bracers_armored.glb",
					"assistive_aid": true,
				}
			)
		)
	)
	aid_id_set["prosthetic_arm_r_steel"] = true

	var rng := RandomNumberGenerator.new()
	rng.seed = 20261225
	var assistive_hits := 0
	var skin_seen := {}
	var new_marks_seen := {}
	var saw_glasses := false
	var saw_earrings := false

	for _i in 500:
		var r: Dictionary = moods.call("surprise_recipe", rng, pcat, gcat)
		var props: Dictionary = r.get("props", {}) as Dictionary
		var garments: Dictionary = r.get("garments", {}) as Dictionary

		for pslot_v in props.keys():
			var pslot := String(pslot_v)
			var pid := String(props[pslot_v])
			if (
				CharacterCreatorRecipe.is_assistive_slot(pslot)
				or CharacterCreatorRecipe.is_assistive_prop(pid, pcat)
				or aid_id_set.has(pid)
			):
				assistive_hits += 1
		for gslot_v in garments.keys():
			var gslot := String(gslot_v)
			var gid := String(garments[gslot_v])
			if (
				CharacterCreatorRecipe.is_assistive_slot(gslot)
				or CharacterCreatorRecipe.is_assistive_garment(gid, gcat)
				or aid_id_set.has(gid)
			):
				assistive_hits += 1

		var skin_hex := String((r.get("colors", {}) as Dictionary).get("skin", "")).to_lower()
		skin_seen[skin_hex] = true
		var fm := String(r.get("face_mark", ""))
		if CharacterCreatorRecipe.face_mark_index(fm) >= 9:
			new_marks_seen[fm] = true
		if String(props.get("face_accessory", "")) == "glasses_round":
			saw_glasses = true
		if String(props.get("ear_accessory", "")) == "earrings_hoop":
			saw_earrings = true

	assert_eq(
		assistive_hits,
		0,
		"Ethical randomizer rolled strictly 0/500 assistive/mobility/medical aids"
	)
	assert_eq(
		skin_seen.size(),
		10,
		"500 surprise_recipe rolls freely sample all 10 skin swatches (porcelain..ebony + fantasy)"
	)
	assert_gte(
		new_marks_seen.size(),
		6,
		"500 surprise_recipe rolls freely sample the new inclusive UV2 face marks"
	)
	assert_true(saw_glasses, "surprise_recipe freely samples everyday spectacles (glasses_round)")
	assert_true(saw_earrings, "surprise_recipe freely samples non-aid ear jewelry (earrings_hoop)")
	assert_gte(VersionGate.PROTOCOL, 10, "VersionGate.PROTOCOL bumped to >= 10 for Wave 12A")
