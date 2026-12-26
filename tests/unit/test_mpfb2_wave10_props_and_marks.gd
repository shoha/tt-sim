extends GutTest

## Unit & integration tests for Wave 10 Foundation (Ticket 56 / W10-0):
## 1. Backward-compatible recipe schema (props, face_mark, prop_material_tints, wood, face_mark)
## 2. Two-handed off-hand conflict clearing & hair_mode (keep / tuck / hide)
## 3. Dynamic PropCatalog discovery & 8-layer MaterialLibrary Texture2DArray (wood_grain, fur_pelt)
## 4. Rigid 1-bone prop baking into MergedGarments + ShadowProxy/GhostProxy (+0 draws, +0 nodes)
## 5. Creator live < 1 ms BoneAttachment3D mounting, slider back-offset scaling, and 0 orphans
## 6. face_marks_atlas.png (8 UV2 decals), body_cutout slot 9/16 (<= 10/16), & face_state.w keep
## 7. Additive weapon grip finger-curl in LivingMotionModifier & supine down01 floor clamp
## 8. Sparse mpfb2_board_pack.mpfb2cache prop parity vs GLB fallback

const PILOT_PROPS: Dictionary = {
	"weapon_main": "sword_longsword",
	"weapon_offhand": "shield_round_wood",
	"back_item": "pack_adventurer_bedroll",
}
const FACE_MARKS_ATLAS_PATH := "res://assets/materials/face_marks_atlas.png"
const MPFB2_VIEW_PATH := "res://scenes/board_token/mpfb2_token_view.gd"

var _old_scene: Node = null
var _scene: Node3D = null


func before_each() -> void:
	_old_scene = get_tree().current_scene
	_scene = Node3D.new()
	_scene.name = "Mpfb2Wave10TestScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene


func after_each() -> void:
	get_tree().current_scene = _old_scene
	_scene.free()


func _spawn_token(recipe: Dictionary, label: String = "Hero") -> BoardToken:
	var tok := AvatarTokenFactory.create(recipe, label)
	_scene.add_child(tok)
	return tok


static func _tri_count(mesh: Mesh, surf: int = 0) -> int:
	if mesh == null or surf >= mesh.get_surface_count():
		return 0
	var arr := mesh.surface_get_arrays(surf)
	if arr.is_empty():
		return 0
	var idx: Variant = arr[Mesh.ARRAY_INDEX]
	if idx is PackedInt32Array and not (idx as PackedInt32Array).is_empty():
		return (idx as PackedInt32Array).size() / 3
	return (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3


# --- 1. Backward-compatible schema, split modules, two-handed & hair_mode rules ---------------


func test_pre_wave10_recipe_normalizes_backward_compatibly_with_new_defaults() -> void:
	var legacy_mpfb2 := {
		"format": 2,
		"engine": "mpfb2",
		"archetype": "paladin",
		"sliders": {"build": 0.2, "stature": 0.1, "power": 0.75},
		"garments": {"torso": "tunic_basic", "feet": "boots_leather"},
		"colors": {"skin": "#e0ae88", "primary": "#3864b4"},
		"stance": "battlewait01",
		"base_style": "none",
	}
	var norm := CharacterCreatorRecipe.normalized(legacy_mpfb2)
	assert_eq(norm["props"], {}, "missing props normalizes to empty dict")
	assert_eq(
		String(norm["face_style"]),
		CharacterCreatorRecipe.DEFAULT_FACE_STYLE,
		"missing face_style defaults to minimal_mini"
	)
	assert_eq(String(norm["face_mark"]), "", "missing face_mark normalizes to empty string")
	assert_eq(norm["prop_material_tints"], {}, "missing prop_material_tints normalizes cleanly")
	assert_true(
		(norm["colors"] as Dictionary).has("wood"), "colors.wood backfilled on legacy recipe"
	)
	assert_true(
		(norm["colors"] as Dictionary).has("face_mark"),
		"colors.face_mark backfilled on legacy recipe"
	)
	var rt: Dictionary = AvatarRecipe.normalized(JSON.parse_string(JSON.stringify(norm)))
	assert_eq(rt, norm, "Wave 10/11 recipe survives JSON + AvatarRecipe round-trip identically")

	# CharacterRecipe Resource to_dict()/from_dict() preserves face_style and defaults missing cleanly.
	var cr := CharacterRecipe.new()
	cr.face_style = "graphic_cel"
	var cr_rt := CharacterRecipe.from_dict(cr.to_dict())
	assert_eq(cr_rt.face_style, "graphic_cel", "CharacterRecipe preserves face_style")
	var legacy_cr_dict := cr.to_dict()
	legacy_cr_dict.erase("face_style")
	assert_eq(
		CharacterRecipe.from_dict(legacy_cr_dict).face_style,
		"minimal_mini",
		"CharacterRecipe.from_dict defaults missing face_style to minimal_mini"
	)


func test_two_handed_conflict_clearing_and_hair_mode_rules() -> void:
	# 1H weapon preserves off-hand shield.
	var one_h := CharacterCreatorRecipe.from_archetype("paladin")
	one_h["props"] = PILOT_PROPS.duplicate()
	var norm_1h := CharacterCreatorRecipe.normalized(one_h)
	assert_eq(String(norm_1h["props"]["weapon_main"]), "sword_longsword")
	assert_eq(String(norm_1h["props"]["weapon_offhand"]), "shield_round_wood")
	assert_eq(String(norm_1h["props"]["back_item"]), "pack_adventurer_bedroll")

	# 2H weapon clears weapon_offhand deterministically.
	for two_h_id in ["sword_greatsword", "staff_arcane", "bow_longbow", "polearm_halberd"]:
		var r := CharacterCreatorRecipe.from_archetype("paladin")
		r["props"] = {"weapon_main": two_h_id, "weapon_offhand": "shield_round_wood"}
		var nr := CharacterCreatorRecipe.normalized(r)
		assert_eq(String(nr["props"]["weapon_main"]), two_h_id)
		assert_false(
			(nr["props"] as Dictionary).has("weapon_offhand"),
			"%s clears weapon_offhand conflict" % two_h_id
		)

	# hair_mode: keep / tuck / hide
	var keep_r := CharacterCreatorRecipe.from_archetype("paladin")
	keep_r["garments"]["hair"] = "hair_ponytail"
	keep_r["garments"]["head"] = "circlet_royal"
	assert_eq(CharacterCreatorRecipe.resolve_hair_mode(keep_r), "keep")
	assert_false(CharacterCreatorRecipe.should_hide_hair(keep_r))

	var tuck_r := CharacterCreatorRecipe.from_archetype("paladin")
	tuck_r["garments"]["hair"] = "hair_ponytail"
	tuck_r["props"] = {"head": "hat_wide_brim"}
	assert_eq(CharacterCreatorRecipe.resolve_hair_mode(tuck_r), "tuck")
	assert_true(
		CharacterCreatorRecipe.should_hide_hair(tuck_r),
		"tuck hides tall_crown hairstyle hair_ponytail"
	)
	tuck_r["garments"]["hair"] = "hair_short_crop"
	assert_false(
		CharacterCreatorRecipe.should_hide_hair(tuck_r), "tuck keeps compact hair_short_crop"
	)

	var hide_r := CharacterCreatorRecipe.from_archetype("paladin")
	hide_r["garments"]["hair"] = "hair_short_crop"
	hide_r["props"] = {"head": "helm_open_sallet"}
	assert_eq(CharacterCreatorRecipe.resolve_hair_mode(hide_r), "hide")
	assert_true(
		CharacterCreatorRecipe.should_hide_hair(hide_r),
		"hide suppresses hair under solid steel helm"
	)
	var addon_rec := Mpfb2PropAttacher.build_addon_recipe(
		CharacterCreatorRecipe.normalized(hide_r),
		CharacterCreatorRecipe.resolve_morphs(hide_r),
		CharacterCreatorRecipe.resolve_colors(hide_r),
		CharacterCreatorRecipe.resolve_garment_material_tints(hide_r)
	)
	assert_false(
		addon_rec.equipped_garments.has("hair"),
		"build_addon_recipe removes hair garment when headgear hair_mode == 'hide'"
	)


# --- 2. PropCatalog & 8-layer MaterialLibrary Texture2DArray ----------------------------------


func test_prop_catalog_discovers_pilot_props_and_material_library_loads_8_layers() -> void:
	var cat := PropCatalog.new()
	var count := cat.load_catalog()
	assert_gte(count, 3, "PropCatalog discovers all 3 W10-0 pilot props")
	for slot_id in PILOT_PROPS.keys():
		var pid := String(PILOT_PROPS[slot_id])
		assert_true(cat.has_prop(pid), "catalog registered %s" % pid)
		var m := cat.get_prop(pid)
		assert_eq(String(m["slot"]), String(slot_id), "%s slot matches" % pid)
		assert_true(bool(m["proxy_silhouette"]), "%s declares proxy_silhouette=true" % pid)
		assert_true(FileAccess.file_exists(String(m["glb_path"])), "%s glb exists" % pid)

	assert_eq(
		String(cat.get_prop("shield_round_wood")["material_types"]["ShieldWood"]),
		MaterialLibrary.PRESET_WOOD_GRAIN,
		"shield_round_wood uses new wood_grain preset"
	)

	var slots_with_items := CharacterCreatorRecipe.prop_slots_with_items(cat)
	assert_gte(slots_with_items.size(), 5, "prop_slots_with_items returns modular prop slots")

	# Verify 9-layer Texture2DArray (wood=6, fur=7, hair=8, visor_glass=9).
	assert_eq(MaterialLibrary.merged_preset_index(MaterialLibrary.PRESET_WOOD_GRAIN), 6)
	assert_eq(MaterialLibrary.merged_preset_index(MaterialLibrary.PRESET_FUR_PELT), 7)
	assert_eq(MaterialLibrary.merged_preset_index(MaterialLibrary.PRESET_HAIR), 8)
	assert_eq(MaterialLibrary.merged_preset_index(MaterialLibrary.PRESET_VISOR_GLASS), 9)
	var alb_arr := MaterialLibrary.get_merged_albedo_array()
	var nrm_arr := MaterialLibrary.get_merged_normal_array()
	assert_not_null(alb_arr, "9-layer merged_albedo_array builds cleanly")
	assert_not_null(nrm_arr, "9-layer merged_normal_array builds cleanly")
	assert_eq(
		alb_arr.get_layers(),
		9,
		"merged_albedo_array has 9 layers (incl. wood_grain, fur_pelt & hair)"
	)
	assert_eq(
		nrm_arr.get_layers(),
		9,
		"merged_normal_array has 9 layers (incl. wood_grain, fur_pelt & hair)"
	)


# --- 3. Rigid 1-bone prop baking (+0 draw calls, +0 nodes, 0 BS, Shadow/Ghost Proxy) ----------


func test_baked_board_token_props_merge_with_zero_extra_draw_calls_nodes_or_blendshapes() -> void:
	for arch_id in ["paladin", "stout_dwarf", "archmage"]:
		var base_rec := CharacterCreatorRecipe.from_archetype(arch_id)
		base_rec["props"] = {}
		var prop_rec := CharacterCreatorRecipe.from_archetype(arch_id)
		prop_rec["props"] = PILOT_PROPS.duplicate()
		prop_rec["face_mark"] = "scar_eye"

		var tok_base := _spawn_token(base_rec, "%s_Base" % arch_id)
		var tok_prop := _spawn_token(prop_rec, "%s_Props" % arch_id)
		var v_base := AvatarTokenFactory.mpfb2_view_of(tok_base)
		var v_prop := AvatarTokenFactory.mpfb2_view_of(tok_prop)
		var asm_base: CharacterAssembler = v_base.assembler
		var asm_prop: CharacterAssembler = v_prop.assembler

		# Strictly +0 extra visible meshes / draw calls and +0 extra BoneAttachment3D nodes!
		assert_eq(
			asm_prop.get_all_character_meshes().size(),
			asm_base.get_all_character_meshes().size(),
			"%s keeps exact same visible draw-call mesh count with 3 props" % arch_id
		)
		assert_lte(
			asm_prop.get_all_character_meshes().size(),
			3,
			"%s stays <= 3 visible surfaces total" % arch_id
		)
		var ba_count := 0
		for ch in asm_prop.skeleton.get_children():
			if ch is BoneAttachment3D:
				ba_count += 1
		assert_eq(ba_count, 0, "%s board token creates 0 BoneAttachment3D nodes" % arch_id)

		for mi in asm_prop.get_all_character_meshes():
			assert_eq(
				mi.get_blend_shape_count(),
				0,
				"%s %s keeps strictly 0 blendshapes" % [arch_id, mi.name]
			)

		# MergedGarments gained all 3 props' triangles + UV2.y == -1.0 floor clamp sentinel!
		var base_g_tris := _tri_count(asm_base._merged_garments_mesh.mesh, 0)
		var prop_g_tris := _tri_count(asm_prop._merged_garments_mesh.mesh, 0)
		assert_gt(
			prop_g_tris - base_g_tris,
			1500,
			(
				"%s MergedGarments merged all 3 rigid props (+%d tris)"
				% [arch_id, prop_g_tris - base_g_tris]
			)
		)
		var uv2: PackedVector2Array = asm_prop._merged_garments_mesh.mesh.surface_get_arrays(0)[
			Mesh.ARRAY_TEX_UV2
		]
		var sentinel_verts := 0
		for uv in uv2:
			if absf(uv.y - (-1.0)) < 0.01:
				sentinel_verts += 1
		assert_gt(
			sentinel_verts,
			500,
			"%s rigid prop vertices carry UV2.y == -1.0 floor-clamp sentinel" % arch_id
		)

		# ShadowProxy & GhostProxy gained all 3 props' ProxyHull silhouettes for TokenGhost A2!
		var base_p_tris := _tri_count(v_base.ghost_proxy().mesh, 0)
		var prop_p_tris := _tri_count(v_prop.ghost_proxy().mesh, 0)
		assert_gt(
			prop_p_tris - base_p_tris,
			120,
			(
				"%s GhostProxy/ShadowProxy merged prop ProxyHulls (+%d tris)"
				% [arch_id, prop_p_tris - base_p_tris]
			)
		)

		tok_base.free()
		tok_prop.free()


func test_creator_live_preview_mounts_props_with_dynamic_back_offset_and_zero_orphans() -> void:
	var cat := PropCatalog.new()
	cat.load_catalog()
	var pack_m := cat.get_prop("pack_adventurer_bedroll")

	# Verify dynamic spine_03 back offset scales monotonically across races & armor/cloak layers.
	var elf_xf := Mpfb2PropAttacher.compute_prop_anchor_transform(
		pack_m, {"build": -0.45, "power": 0.10, "lineage": -0.95}, {}
	)
	var dwarf_xf := Mpfb2PropAttacher.compute_prop_anchor_transform(
		pack_m, {"build": 0.50, "power": 0.75, "lineage": 0.90}, {}
	)
	var armor_xf := Mpfb2PropAttacher.compute_prop_anchor_transform(
		pack_m, {"build": 0.50, "power": 0.75, "lineage": 0.90}, {"armor": "cuirass_plate"}
	)
	var cloak_xf := Mpfb2PropAttacher.compute_prop_anchor_transform(
		pack_m,
		{"build": 0.50, "power": 0.75, "lineage": 0.90},
		{"armor": "cuirass_plate", "outer": "cloak_traveler"}
	)
	assert_lt(dwarf_xf.origin.z, elf_xf.origin.z, "stout dwarf pushes backpack further back (-Z)")
	assert_lt(armor_xf.origin.z, dwarf_xf.origin.z, "cuirass_plate adds back clearance pad")
	assert_lt(cloak_xf.origin.z, armor_xf.origin.z, "cloak_traveler adds cloak clearance pad")

	# Live view mounts BoneAttachment3D props cleanly and leaks 0 orphans when freed.
	var orphans_before := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var view_script: Variant = load(MPFB2_VIEW_PATH)
	var view: Node3D = view_script.new()
	view.set("keep_live_morphs", true)
	_scene.add_child(view)

	var rec := CharacterCreatorRecipe.from_archetype("paladin")
	rec["props"] = PILOT_PROPS.duplicate()
	assert_true(view.call("apply_recipe", rec), "live Creator view applies recipe with 3 props")
	var live_props := Mpfb2PropAttacher.get_live_prop_meshes(view.get("assembler"))
	assert_eq(live_props.size(), 3, "live Creator mounts 3 BoneAttachment3D prop meshes")

	# Remove props cleanly and free view.
	rec["props"] = {}
	assert_true(view.call("apply_recipe", rec), "clearing props detaches live props cleanly")
	assert_eq(Mpfb2PropAttacher.get_live_prop_meshes(view.get("assembler")).size(), 0)
	_scene.remove_child(view)
	view.free()
	var orphans_after := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	assert_eq(orphans_after, orphans_before, "live prop attach/detach leaks 0 orphan nodes")


# --- 4. Face Marks Atlas, body_cutout slot 9/16 & Expression Controller preservation ----------


func test_face_marks_atlas_shader_slot_and_expression_controller_preservation() -> void:
	# Verify face_marks_atlas.png dimensions, VRAM compression, mipmaps, and 16 non-empty tiles.
	var tex := ResourceLoader.load(FACE_MARKS_ATLAS_PATH) as Texture2D
	assert_not_null(tex, "face_marks_atlas.png loads as Texture2D")
	var img := tex.get_image()
	assert_not_null(img)
	assert_eq(img.get_width(), 1024, "face_marks_atlas width == 1024")
	assert_eq(img.get_height(), 1024, "face_marks_atlas height == 1024 (4x4 grid)")
	assert_true(img.is_compressed(), "face_marks_atlas is VRAM compressed")
	assert_true(img.has_mipmaps(), "face_marks_atlas has mipmaps")

	var raw_img := Image.load_from_file(ProjectSettings.globalize_path(FACE_MARKS_ATLAS_PATH))
	assert_not_null(raw_img)
	for idx in 16:
		var col := idx % 4
		var row := idx / 4
		var opaque_px := 0
		for py in range(row * 256, (row + 1) * 256, 4):
			for px in range(col * 256, (col + 1) * 256, 4):
				if raw_img.get_pixel(px, py).a > 0.15:
					opaque_px += 1
		assert_gt(opaque_px, 5, "face_marks_atlas tile %d has painted decal pixels" % (idx + 1))

	# Verify H4 alignment: scar_eye crosses H4 left eye & nose_bandage sits on nose bridge.
	var scar_eye_px := raw_img.get_pixel(int(round(0.2831 * 256.0)), int(round(0.3900 * 256.0)))
	assert_gt(scar_eye_px.a, 0.35, "scar_eye aligns directly across H4 left eye (0.2831, 0.3900)")
	var bandage_px := raw_img.get_pixel(3 * 256 + 128, 256 + int(round(0.518 * 256.0)))
	assert_gt(bandage_px.a, 0.80, "nose_bandage sits centered on H4 nose bridge (0.500, 0.518)")

	# Verify both shaders stay <= 10/16 instance uniforms (TokenGhost pins 14..15).
	var common_src := FileAccess.get_file_as_string(
		"res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"
	)
	for spath in [
		"res://addons/character_creator/shaders/body_cutout.gdshader",
		"res://addons/character_creator/shaders/garment_painted.gdshader",
	]:
		var sh_src := FileAccess.get_file_as_string(spath)
		var count := 0
		for src in [common_src, sh_src]:
			for line in src.split("\n"):
				if line.strip_edges().begins_with("instance uniform "):
					count += 1
		assert_lte(count, 10, "%s stays <= 10/16 instance uniforms (got %d)" % [spath, count])

	# Verify face_state.w & face_mark_color survive live expression transitions.
	var rec := CharacterCreatorRecipe.from_archetype("stout_dwarf")
	rec["face_mark"] = "warpaint_stripes"
	rec["colors"]["face_mark"] = "#3864b4"
	var tok := _spawn_token(rec, "MarkedDwarf")
	var view := AvatarTokenFactory.mpfb2_view_of(tok)
	var body_mi: MeshInstance3D = view.assembler.body_mesh
	var expr_ctrl: RefCounted = view.expression_controller

	var st0: Vector4 = body_mi.get_instance_shader_parameter(&"face_state")
	assert_almost_eq(st0.w, 5.0, 0.001, "warpaint_stripes sets face_state.w == 5.0")
	var mc: Color = body_mi.get_instance_shader_parameter(&"face_mark_color")
	assert_true(mc.is_equal_approx(Color.html("#3864b4")), "face_mark_color matches recipe")

	# Cycle through combat, attack, cast, hurt, ko, revive — face_state.w MUST stay 5.0!
	for clip in [
		"idle", "combat_idle", "attack_melee", "cast_spell", "damage01", "down01", "victory"
	]:
		expr_ctrl.call("sync_now", clip, 0.45)
		var st: Vector4 = body_mi.get_instance_shader_parameter(&"face_state")
		assert_almost_eq(
			st.w, 5.0, 0.001, "face_state.w preserved across expression clip '%s'" % clip
		)
	tok.free()


# --- 5. Additive grip finger-curl & supine down01 floor clamp on rigid props ------------------


func test_weapon_grip_finger_curl_and_supine_down01_floor_clamp_on_props() -> void:
	# Stout Dwarf WITHOUT cloak — equipped with sword + shield + backpack!
	var armed := CharacterCreatorRecipe.from_archetype("stout_dwarf")
	armed["props"] = PILOT_PROPS.duplicate()
	var unarmed := CharacterCreatorRecipe.from_archetype("stout_dwarf")
	unarmed["props"] = {}

	var tok_unarmed := _spawn_token(unarmed, "UnarmedDwarf")
	var tok_armed := _spawn_token(armed, "ArmedDwarf")
	var v_unarmed := AvatarTokenFactory.mpfb2_view_of(tok_unarmed)
	var v_armed := AvatarTokenFactory.mpfb2_view_of(tok_armed)
	v_unarmed.set_living_idle_enabled(false)
	v_armed.set_living_idle_enabled(false)

	# Grip hands: sword on hand_r activates grip_right; forearm shield leaves grip_left false.
	assert_true(bool(v_armed.living_modifier.get("grip_right")), "sword enables right-hand grip")
	assert_false(
		bool(v_armed.living_modifier.get("grip_left")), "forearm shield leaves left-hand grip off"
	)
	assert_false(bool(v_unarmed.living_modifier.get("grip_right")), "unarmed leaves right grip off")

	var sk_u: Skeleton3D = v_unarmed.assembler.skeleton
	var sk_a: Skeleton3D = v_armed.assembler.skeleton
	var mid_idx := sk_a.find_bone("middle_01_r")
	var mid_tip_idx := sk_a.find_bone("middle_03_r")
	var hand_idx := sk_a.find_bone("hand_r")
	var captured := {
		"q_u": Quaternion.IDENTITY,
		"q_a": Quaternion.IDENTITY,
		"tip_u": Vector3.ZERO,
		"tip_a": Vector3.ZERO,
		"u_ok": false,
		"a_ok": false
	}
	sk_u.skeleton_updated.connect(
		func() -> void:
			captured["q_u"] = sk_u.get_bone_pose_rotation(mid_idx)
			var h_inv := sk_u.get_bone_global_pose(hand_idx).affine_inverse()
			captured["tip_u"] = h_inv * sk_u.get_bone_global_pose(mid_tip_idx).origin
			captured["u_ok"] = true
	)
	sk_a.skeleton_updated.connect(
		func() -> void:
			captured["q_a"] = sk_a.get_bone_pose_rotation(mid_idx)
			var h_inv := sk_a.get_bone_global_pose(hand_idx).affine_inverse()
			captured["tip_a"] = h_inv * sk_a.get_bone_global_pose(mid_tip_idx).origin
			captured["a_ok"] = true
	)
	await get_tree().process_frame
	sk_u.advance(0.016)
	sk_a.advance(0.016)
	assert_true(
		bool(captured["u_ok"]) and bool(captured["a_ok"]), "both skeletons updated modifiers"
	)
	var q_u: Quaternion = captured["q_u"]
	var q_a: Quaternion = captured["q_a"]
	var tip_u: Vector3 = captured["tip_u"]
	var tip_a: Vector3 = captured["tip_a"]
	var curl_deg := rad_to_deg(q_u.angle_to(q_a))
	assert_gt(
		curl_deg, 30.0, "armed middle_01_r curls > 30 deg vs unarmed (got %.1f deg)" % curl_deg
	)
	assert_gt(
		tip_a.z - tip_u.z,
		0.005,
		"armed middle fingertip curls inward toward +Z palm (dz=%.4f m)" % (tip_a.z - tip_u.z)
	)
	assert_gt(
		tip_a.distance_to(tip_u),
		0.025,
		"armed middle fingertip closes tightly around grip (dist=%.4f m)" % tip_a.distance_to(tip_u)
	)

	# Supine down01 floor clamp MUST include MergedGarments even with zero flowing cloak/robe!
	var clamp_meshes: Array = v_armed.inertia_modifier.get("floor_clamp_meshes")
	assert_true(
		clamp_meshes.has(v_armed.assembler._merged_garments_mesh),
		"MergedGarments hosting rigid props is registered in floor_clamp_meshes"
	)
	v_armed.inertia_modifier.set("current_clip_id", "down01")
	v_armed.inertia_modifier.call("sync_floor_clamp", true)
	var fc: Vector4 = v_armed.assembler._merged_garments_mesh.get_instance_shader_parameter(
		&"instance_floor_clamp"
	)
	assert_almost_eq(fc.x, 1.0, 0.001, "down01 activates floor_clamp_weight == 1.0 on props")
	assert_gte(fc.y, 0.0039, "down01 floor_clamp_y stays >= 0.4 cm above ground")

	tok_unarmed.free()
	tok_armed.free()


# --- 6. Sparse board pack prop parity ---------------------------------------------------------


func test_sparse_board_pack_prop_entries_match_glb_fallback_parity() -> void:
	Mpfb2AssetCache.clear_caches()
	assert_true(Mpfb2BoardPack.is_available(), "mpfb2_board_pack is available")

	var cat := PropCatalog.new()
	cat.load_catalog()
	for slot_id in PILOT_PROPS.keys():
		var pid := String(PILOT_PROPS[slot_id])
		var glb_path := String(cat.get_prop(pid)["glb_path"])
		assert_true(Mpfb2BoardPack.has_entry(glb_path), "board pack contains %s" % pid)

		var pack_tpl := Mpfb2PropCache.get_prop_template(glb_path, false)
		var glb_tpl := Mpfb2PropCache.get_prop_template(glb_path, true)
		var p_surfs: Array = pack_tpl["visual_surfaces"]
		var g_surfs: Array = glb_tpl["visual_surfaces"]
		assert_eq(p_surfs.size(), g_surfs.size(), "%s packed surface count matches GLB" % pid)
		var max_err := 0.0
		for s in p_surfs.size():
			var pv: PackedVector3Array = (p_surfs[s] as Dictionary)["arrays"][Mesh.ARRAY_VERTEX]
			var gv: PackedVector3Array = (g_surfs[s] as Dictionary)["arrays"][Mesh.ARRAY_VERTEX]
			assert_eq(pv.size(), gv.size(), "%s surface %d vertex count matches" % [pid, s])
			for i in pv.size():
				max_err = maxf(max_err, pv[i].distance_to(gv[i]))
		assert_lt(max_err, 1.0e-5, "%s packed prop vertices match GLB within 1e-5 m" % pid)

		var pp: Array = pack_tpl["proxy_arrays"]
		var gp: Array = glb_tpl["proxy_arrays"]
		assert_eq(
			(pp[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(),
			(gp[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(),
			"%s packed ProxyHull matches GLB" % pid
		)


# --- 7. Full Wave 13 Catalog (81 garments + 61 props + 16 face marks + 19 archetypes) --------


func test_full_wave10_catalog_tinting_pack_entries_and_12_archetypes_spawn_cleanly() -> void:
	assert_gte(VersionGate.PROTOCOL, 12, "VersionGate.PROTOCOL bumped to >= 12 for Wave 13")
	assert_true(Mpfb2BoardPack.is_available(), "final mpfb2_board_pack is available")
	var pack_entries: Dictionary = Mpfb2BoardPack._pack_toc.get("entries", {})
	assert_eq(
		pack_entries.size(),
		143,
		"mpfb2_board_pack holds all 143 entries (base_body + 81 garments + 61 props)"
	)
	var pack_abs := ProjectSettings.globalize_path(Mpfb2BoardPack.PACK_PATH)
	var pack_mb := float(FileAccess.get_file_as_bytes(pack_abs).size()) / 1048576.0
	gut.p("Final mpfb2_board_pack.mpfb2cache size = %.2f MB (budget <= 28.0 MB)" % pack_mb)
	assert_lte(pack_mb, 28.0, "final board pack %.2f MB stays <= 28 MB budget" % pack_mb)

	# Verify ALL 81 skinned garments are discovered via GarmentCatalog, merged into
	# wardrobe_slots_with_items(), packed in mpfb2_board_pack, and resolve live semantic tints.
	var gcat := GarmentCatalog.new()
	assert_eq(gcat.load_catalog(), 81, "GarmentCatalog discovers all 81 skinned garments")
	var registered_garments := {}
	for sdef in CharacterCreatorRecipe.wardrobe_slots_with_items(gcat):
		for item_v in sdef.get("items", []):
			registered_garments[String((item_v as Dictionary)["id"])] = String(sdef["id"])
	assert_eq(
		registered_garments.size(),
		81,
		"wardrobe_slots_with_items() registers all 81 skinned garments"
	)

	var sentinel_rec := CharacterCreatorRecipe.default_recipe()
	sentinel_rec["colors"] = {
		"skin": "#e0ae88",
		"eyes": "#2d7be0",
		"hair": "#112233",
		"primary": "#223344",
		"secondary": "#334455",
		"accent": "#445566",
		"metal": "#556677",
		"leather": "#667788",
		"wood": "#778899",
		"face_mark": "#8899aa",
	}

	for g_v in gcat.get_all_garments():
		var gm := g_v as Dictionary
		var gid := String(gm["id"])
		var gslot := String(gm["slot"])
		var gpath := String(gm["glb_path"])
		assert_true(
			registered_garments.has(gid), "%s registered in wardrobe_slots_with_items" % gid
		)
		assert_true(FileAccess.file_exists(gpath), "%s GLB exists on disk" % gid)
		assert_true(Mpfb2BoardPack.has_entry(gpath), "%s packed in mpfb2_board_pack" % gid)
		var manifest_roles: Dictionary = gm.get("material_roles", {})
		for mname_v in gm.get("tint_materials", []):
			var mname := String(mname_v)
			assert_true(
				manifest_roles.has(mname) or CharacterCreatorRecipe.MATERIAL_COLOR_ROLES.has(mname),
				"garment %s material %s mapped in manifest or MATERIAL_COLOR_ROLES" % [gid, mname]
			)
		var test_r := sentinel_rec.duplicate(true)
		test_r["garments"] = {gslot: gid}
		var resolved := CharacterCreatorRecipe.resolve_garment_material_tints(test_r, gcat)
		assert_true(resolved.has(gid), "garment %s resolves live semantic tints" % gid)
		assert_eq(
			(resolved[gid] as Dictionary).size(),
			(gm.get("tint_materials", []) as Array).size(),
			"garment %s tints every material" % gid
		)

	# Verify ALL 61 props (58 rigid + 3 animated wheelchairs) exist in PropCatalog, have valid
	# GLB & board pack entry, and resolve semantic tints cleanly.
	var pcat := PropCatalog.new()
	assert_eq(pcat.load_catalog(), 61, "PropCatalog discovers all 61 props")
	for p_v in pcat.get_all_props():
		var pm := p_v as Dictionary
		var pid := String(pm["id"])
		var pslot := String(pm["slot"])
		var ppath := String(pm["glb_path"])
		assert_true(FileAccess.file_exists(ppath), "%s GLB exists on disk" % pid)
		assert_true(Mpfb2BoardPack.has_entry(ppath), "%s packed in mpfb2_board_pack" % pid)
		var test_r := sentinel_rec.duplicate(true)
		test_r["props"] = {pslot: pid}
		var resolved := CharacterCreatorRecipe.resolve_prop_material_tints(test_r, pcat)
		assert_true(resolved.has(pid), "prop %s resolves live semantic tints" % pid)
		assert_gt((resolved[pid] as Dictionary).size(), 0, "prop %s tints >= 1 material" % pid)

	# Verify all 16 face marks map 1..16 cleanly.
	assert_eq(CharacterCreatorRecipe.FACE_MARK_DEFS.size(), 16, "16 UV2 face marks defined")
	for idx in 16:
		var mdef := CharacterCreatorRecipe.FACE_MARK_DEFS[idx]
		assert_eq(
			CharacterCreatorRecipe.face_mark_index(String(mdef["id"])),
			idx + 1,
			"face mark %s maps to index %d" % [String(mdef["id"]), idx + 1]
		)

	# Verify all 19 archetypes spawn cleanly on board with 0 blendshapes, <= 3 surfaces, 0 extra nodes.
	assert_eq(CharacterCreatorRecipe.ARCHETYPE_DEFS.size(), 19, "all 19 archetypes registered")
	for adef in CharacterCreatorRecipe.ARCHETYPE_DEFS:
		var aid := String(adef["id"])
		var rec := CharacterCreatorRecipe.from_archetype(aid)
		var tok := _spawn_token(rec, "Arch_%s" % aid)
		var view := AvatarTokenFactory.mpfb2_view_of(tok)
		var asm: CharacterAssembler = view.assembler
		var vis := asm.get_all_character_meshes()
		assert_between(vis.size(), 2, 3, "%s keeps 2-3 visible surfaces" % aid)
		for mi in vis:
			assert_eq(mi.get_blend_shape_count(), 0, "%s %s keeps 0 blendshapes" % [aid, mi.name])
		var ba_count := 0
		for ch in asm.skeleton.get_children():
			if ch is BoneAttachment3D:
				ba_count += 1
		assert_eq(ba_count, 0, "%s spawns 0 BoneAttachment3D nodes on board" % aid)
		tok.free()


func test_sparse_lru_parity_across_all_six_new_wave10_archetypes() -> void:
	Mpfb2AssetCache.clear_caches()
	var new_archetypes: Array[String] = [
		"shadow_rogue",
		"battle_cleric",
		"wild_barbarian",
		"town_villager",
		"wandering_monk",
		"arcane_alchemist",
		"desert_wayfarer",
		"archivist_scholar",
		"silver_sage",
		"hearthstrider",
		"clockwork_artificer",
		"swift_strider",
		"arcane_navigator",
	]
	var base_path := CharacterAssembler.DEFAULT_BASE_BODY_PATH
	var live_base_tpl := Mpfb2AssetCache.get_base_template(base_path, true)
	var live_base_mesh := (live_base_tpl["meshes"][0] as Dictionary)["mesh"] as Mesh

	for aid in new_archetypes:
		var rec := CharacterCreatorRecipe.from_archetype(aid)
		var tok := _spawn_token(rec, "Parity_%s" % aid)
		var asm: CharacterAssembler = AvatarTokenFactory.mpfb2_view_of(tok).assembler
		var morphs: Dictionary = asm._baked_resolved_morphs.duplicate(true)
		var tucks: Dictionary = asm._baked_tuck_weights.duplicate(true)
		var got_gv: PackedVector3Array = asm._merged_garments_mesh.mesh.surface_get_arrays(0)[
			Mesh.ARRAY_VERTEX
		]
		var bone_map := Mpfb2MeshOptimizer.skeleton_bone_map(asm.skeleton)
		var dense_props := Mpfb2PropAttacher.build_baked_prop_items(
			asm.skeleton,
			rec["props"] as Dictionary,
			CharacterCreatorRecipe.resolve_prop_material_tints(rec),
			rec["sliders"] as Dictionary,
			rec["garments"] as Dictionary
		)
		var dense_items: Array[Dictionary] = []
		for spec_v in asm._baked_garment_specs:
			var spec := spec_v as Dictionary
			var gp := String(spec["glb_path"])
			var live_gtpl := Mpfb2AssetCache.get_garment_template(gp, true)
			var tpl_entries: Array = live_gtpl["meshes"]
			var baked_meshes: Array[Mesh] = []
			for ei in tpl_entries.size():
				var sm := (tpl_entries[ei] as Dictionary)["mesh"] as Mesh
				baked_meshes.append(Mpfb2AssetCache.bake_mesh_ephemeral(sm, morphs, tucks))
			(
				dense_items
				. append(
					{
						"id": spec["id"],
						"slot": spec["slot"],
						"glb_path": gp,
						"manifest": spec["manifest"],
						"baked_meshes": baked_meshes,
						"tpl_entries": tpl_entries,
						"mat_tints": spec["mat_tints"],
						"garment_tint": spec["garment_tint"],
					}
				)
			)
		var dense_merged := Mpfb2MeshOptimizer.merge_baked_garments(
			dense_items, bone_map, dense_props
		)
		var ref_gv: PackedVector3Array = (
			(dense_merged["garments_mesh"] as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		)
		assert_eq(got_gv.size(), ref_gv.size(), "%s MergedGarments vert count parity" % aid)
		var max_err := 0.0
		for k in ref_gv.size():
			max_err = maxf(max_err, got_gv[k].distance_to(ref_gv[k]))
		assert_lt(max_err, 1.0e-4, "%s sparse pack parity < 1e-4 m (got %.7f)" % [aid, max_err])

		# BaseBody parity too.
		var dense_body := Mpfb2AssetCache.bake_mesh_ephemeral(live_base_mesh, morphs)
		var combo := asm.mask_compositor.get_mask_combo_key()
		if not combo.is_empty():
			var plan := Mpfb2AssetCache.get_body_strip_plan(
				base_path, live_base_mesh, combo, asm.mask_compositor.composite_image
			)
			if int(plan.get("stripped_tri_count", 0)) > 0:
				dense_body = Mpfb2AssetCache._apply_strip_plan(dense_body, plan)
		var got_bv: PackedVector3Array = asm.body_mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var ref_bv: PackedVector3Array = dense_body.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		assert_eq(got_bv.size(), ref_bv.size(), "%s BaseBody vert count parity" % aid)
		var b_err := 0.0
		for k in ref_bv.size():
			b_err = maxf(b_err, got_bv[k].distance_to(ref_bv[k]))
		assert_lt(b_err, 1.0e-4, "%s BaseBody parity < 1e-4 m (got %.7f)" % [aid, b_err])
		tok.free()
	Mpfb2AssetCache.release_live_creator_templates()


# --- 8. Wave 10 QA Round 1 Regressions (unarmed flowing clamp & visor/face exclusion) ---------


func test_unarmed_wave10_flowing_garments_clamp_in_supine_down01_and_register_hem_sway() -> void:
	for item_spec in [
		{"slot": "torso", "id": "coat_noble"},
		{"slot": "legs", "id": "kilt_highland"},
		{"slot": "outer", "id": "cape_short_shoulder"},
	]:
		var rec := CharacterCreatorRecipe.from_archetype("paladin")
		rec["props"] = {}
		rec["garments"] = {
			"hair": "hair_long_flowing",
			"feet": "boots_leather",
			String(item_spec["slot"]): String(item_spec["id"]),
		}
		rec["base_style"] = "none"

		for ground_y in [0.0, 2.5]:
			var tok := _spawn_token(rec, "Unarmed_%s_%.1f" % [String(item_spec["id"]), ground_y])
			tok.position = Vector3(0.0, ground_y, 0.0)
			var view := AvatarTokenFactory.mpfb2_view_of(tok)
			var merged: MeshInstance3D = view.assembler._merged_garments_mesh
			assert_not_null(merged, "%s spawns MergedGarments" % String(item_spec["id"]))

			var flow_meshes: Array = view.inertia_modifier.get("flowing_garment_meshes")
			var inertia_meshes: Array = view.inertia_modifier.get("inertia_meshes")
			var clamp_meshes: Array = view.inertia_modifier.get("floor_clamp_meshes")
			assert_true(
				flow_meshes.has(merged),
				"unarmed %s registers MergedGarments in flowing_garment_meshes" % item_spec["id"]
			)
			assert_true(
				inertia_meshes.has(merged),
				"unarmed %s registers MergedGarments for hem inertia sway" % item_spec["id"]
			)
			assert_true(
				clamp_meshes.has(merged),
				"unarmed %s registers MergedGarments in floor_clamp_meshes" % item_spec["id"]
			)

			view.inertia_modifier.set("current_clip_id", "down01")
			view.inertia_modifier.call("sync_floor_clamp", true)
			var fc: Vector4 = merged.get_instance_shader_parameter(&"instance_floor_clamp")
			assert_almost_eq(
				fc.x,
				1.0,
				0.001,
				"unarmed %s @ y=%.1f activates floor_clamp weight=1.0" % [item_spec["id"], ground_y]
			)
			assert_gte(
				fc.y,
				ground_y + 0.0039,
				(
					"unarmed %s @ y=%.1f clamps floor_y >= ground+0.4cm (got %.4f)"
					% [item_spec["id"], ground_y, fc.y]
				)
			)
			tok.free()


func test_visor_scifi_and_face_accessory_mutual_exclusion_and_200_surprise_rolls() -> void:
	# Explicit normalized() mutual exclusion: props.face_accessory clears garments.accessory,
	# and props.head clears garments.head, while preserving standalone visor_scifi.
	var conflict := CharacterCreatorRecipe.from_archetype("scifi_scout")
	conflict["garments"]["accessory"] = "visor_scifi"
	conflict["garments"]["head"] = "hat_wizard"
	conflict["props"]["face_accessory"] = "glasses_round"
	conflict["props"]["head"] = "hat_wide_brim"
	var norm := CharacterCreatorRecipe.normalized(conflict)
	assert_eq(String(norm["props"]["face_accessory"]), "glasses_round")
	assert_false(
		(norm["garments"] as Dictionary).has("accessory"),
		"props.face_accessory clears garments.accessory (visor_scifi)"
	)
	assert_eq(String(norm["props"]["head"]), "hat_wide_brim")
	assert_false((norm["garments"] as Dictionary).has("head"), "props.head clears garments.head")

	# Standalone visor_scifi stays intact when props.face_accessory is absent.
	var visor_only := CharacterCreatorRecipe.from_archetype("scifi_scout")
	visor_only["props"].erase("face_accessory")
	var norm_v := CharacterCreatorRecipe.normalized(visor_only)
	assert_eq(
		String((norm_v["garments"] as Dictionary).get("accessory", "")),
		"visor_scifi",
		"standalone visor_scifi preserved when no rigid face_accessory is equipped"
	)

	# 200 seeded surprise_recipe() rolls must produce 0 visor/face_accessory & 0 head conflicts!
	var moods_script: Variant = load("res://utils/mpfb2_preview_moods.gd")
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261224
	var face_conflicts := 0
	var head_conflicts := 0
	var visor_seen := 0
	for _i in 200:
		var r: Dictionary = moods_script.call("surprise_recipe", rng)
		var g: Dictionary = r.get("garments", {}) as Dictionary
		var p: Dictionary = r.get("props", {}) as Dictionary
		if g.has("accessory") and p.has("face_accessory"):
			face_conflicts += 1
		if g.has("head") and p.has("head"):
			head_conflicts += 1
		if String(g.get("accessory", "")) == "visor_scifi":
			visor_seen += 1
	assert_eq(face_conflicts, 0, "0/200 surprise_recipe rolls stack visor_scifi + face_accessory")
	assert_eq(head_conflicts, 0, "0/200 surprise_recipe rolls stack garments.head + props.head")
	assert_gt(visor_seen, 0, "scifi_scout still keeps visor_scifi when no rigid face_acc rolls")
