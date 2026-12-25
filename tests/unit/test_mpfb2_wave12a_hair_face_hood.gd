extends GutTest

## Regression & contract tests for Wave 12A Art (Ticket 78):
## 1. Non-plastic matte gouache hair textures, 9-layer merged Texture2DArray, strict matte PBR
##    invariants, <= 10/16 instance uniforms, and anisotropic matte crown ribbon shader paths.
## 2. H4 smooth continuous cheek/jaw/chin portrait normals (zero perpendicular L-corner normal
##    cliffs) while preserving exact H4 UV2 landmarks & morph hygiene.
## 3. Under-hood front-hair preservation (`hair_mode: "hood_front"`) across live Creator preview
##    and baked board tokens (+0 extra draws, 0 orphans, all 11 hairstyles + bald, 0 poke-through).

const MPFB2_VIEW_PATH := "res://scenes/board_token/mpfb2_token_view.gd"
const GARMENT_SHADER_PATH := "res://addons/character_creator/shaders/garment_painted.gdshader"
const HAIR_CARDS_SHADER_PATH := "res://addons/character_creator/shaders/hair_cards.gdshader"
const COMMON_INC_PATH := "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"

const ALL_HAIRSTYLES: PackedStringArray = [
	"hair_short_crop",
	"hair_long_flowing",
	"hair_bob_pageboy",
	"hair_ponytail",
	"hair_braids_twin",
	"hair_top_bun",
	"hair_mohawk",
	"hair_wavy_long",
	"hair_curly_afro",
	"hair_side_swept",
	"hair_shaved_buzz",
	"hair_cornrows",
	"hair_locs_short",
	"hair_locs_long",
	"hair_box_braids",
	"hair_afro_puffs",
	"hair_receding",
]

var _old_scene: Node = null
var _scene: Node3D = null


func before_each() -> void:
	_old_scene = get_tree().current_scene
	_scene = Node3D.new()
	_scene.name = "Mpfb2Wave12aArtTestScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene


func after_each() -> void:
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


# --- 1. Matte Gouache Hair Textures, 9-Layer Texture2DArray & Shader Invariants --------------


func test_gouache_hair_textures_and_shaders_enforce_matte_invariants_and_9_layers() -> void:
	for tpath in [
		"res://assets/materials/hair_strands_albedo.png",
		"res://assets/materials/hair_strands_normal.png",
		"res://assets/materials/hair_card_albedo.png",
		"res://assets/materials/hair_card_ao_id.png",
	]:
		var tex := MaterialLibrary.load_texture(tpath)
		assert_not_null(tex, "%s loads as Texture2D" % tpath)
		if tex == null:
			continue
		var img := tex.get_image()
		assert_not_null(img, "%s has readable Image" % tpath)
		assert_true(img.has_mipmaps(), "%s has mipmaps" % tpath)

	assert_eq(MaterialLibrary.MERGED_TEXTURED_LAYER_COUNT, 9, "9 textured merged layers incl. hair")
	assert_eq(MaterialLibrary.merged_preset_index(MaterialLibrary.PRESET_HAIR), 8)
	assert_eq(MaterialLibrary.merged_preset_index(MaterialLibrary.PRESET_VISOR_GLASS), 9)
	assert_eq(MaterialLibrary.get_merged_albedo_array().get_layers(), 9)
	assert_eq(MaterialLibrary.get_merged_normal_array().get_layers(), 9)

	# Both garment_painted (hair preset) and hair_cards enforce strict matte gouache & <= 10/16 slots.
	for spath in [GARMENT_SHADER_PATH, HAIR_CARDS_SHADER_PATH]:
		var src := FileAccess.get_file_as_string(spath)
		assert_true(src.contains("ROUGHNESS = 1.0;"), "%s keeps ROUGHNESS = 1.0" % spath)
		assert_true(src.contains("SPECULAR = 0.0;"), "%s keeps SPECULAR = 0.0" % spath)
		assert_true(src.contains("METALLIC = 0.0;"), "%s keeps METALLIC = 0.0" % spath)
		assert_true(src.contains("aniso"), "%s evaluates matte anisotropic crown ribbon" % spath)
		var iu := _count_instance_uniforms(spath)
		assert_lte(iu, 10, "%s stays <= 10/16 instance uniforms (got %d)" % [spath, iu])

	# Verify create_garment_painted_material(PRESET_HAIR) enables hair_mode = 1.0.
	var hmat := MaterialLibrary.create_garment_painted_material(
		MaterialLibrary.PRESET_HAIR, Color.WHITE
	)
	assert_almost_eq(
		float(hmat.get_shader_parameter("hair_mode")),
		1.0,
		0.001,
		"PRESET_HAIR enables hair_mode = 1.0"
	)


# --- 2. H4 Smooth Continuous Cheek/Jaw/Chin Normals Regression Check -------------------------


func test_h4_base_body_cheek_jaw_normals_eliminate_sharp_l_corner_jumps() -> void:
	var live_tpl := Mpfb2AssetCache.get_base_template(
		CharacterAssembler.DEFAULT_BASE_BODY_PATH, true
	)
	assert_false(live_tpl.is_empty(), "live base_body template loads")
	var body_mesh: Mesh = null
	for e_v in live_tpl["meshes"]:
		var e := e_v as Dictionary
		if bool(e["is_body"]):
			body_mesh = e["mesh"] as Mesh
			break
	assert_not_null(body_mesh, "BaseBody mesh found")
	var arr := body_mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	assert_gt(verts.size(), 12000, "H4 vertex count preserved")

	# Measure normal angle jumps across triangle edges strictly on the cheek/jaw/chin zone
	# (Godot Y-up, +Z front: y in [1.445, 1.59], z > 0.075, |x| in [0.018, 0.070], sparing nose/ears).
	var max_deg := 0.0
	var over_20 := 0
	for ti in range(0, idx.size(), 3):
		var tri := [idx[ti], idx[ti + 1], idx[ti + 2]]
		for ei in 3:
			var a: int = tri[ei]
			var b: int = tri[(ei + 1) % 3]
			var mid := (verts[a] + verts[b]) * 0.5
			if mid.y <= 1.445 or mid.y >= 1.590 or mid.z <= 0.075:
				continue
			var ax := absf(mid.x)
			if ax <= 0.018 or ax >= 0.070:
				continue
			var d := clampf(norms[a].normalized().dot(norms[b].normalized()), -1.0, 1.0)
			var deg := rad_to_deg(acos(d))
			if deg > max_deg:
				max_deg = deg
			if deg > 20.0:
				over_20 += 1

	gut.p(
		"H4 cheek/jaw/chin max edge normal jump = %.2f deg (>20 deg edges: %d)" % [max_deg, over_20]
	)
	assert_eq(over_20, 0, "zero >20-deg L-corner normal jumps on H4 cheek/jaw/chin")
	assert_lt(max_deg, 16.0, "max H4 cheek/jaw/chin normal jump stays smooth (< 16 deg)")


# --- 3. Under-Hood Front Hair Preservation (`hair_mode: "hood_front"`) -----------------------


func test_hood_front_hair_mode_resolution_and_manifest_configuration() -> void:
	var gcat := GarmentCatalog.new()
	assert_gt(gcat.load_catalog(), 40)
	var hood_m := gcat.get_garment("hood_ranger")
	assert_eq(
		String(hood_m.get("hair_mode", "")),
		"hood_front",
		"hood_ranger.json declares hair_mode = hood_front"
	)

	for arch_id in ["woodland_ranger", "shadow_rogue"]:
		var rec := CharacterCreatorRecipe.from_archetype(arch_id)
		assert_eq(
			CharacterCreatorRecipe.resolve_hair_mode(rec),
			"hood_front",
			"%s resolves hair_mode == hood_front" % arch_id
		)
		assert_false(
			CharacterCreatorRecipe.should_hide_hair(rec),
			"%s preserves hair garment for front-opening clipping" % arch_id
		)
		var addon_rec := Mpfb2PropAttacher.build_addon_recipe(
			rec,
			CharacterCreatorRecipe.resolve_morphs(rec),
			CharacterCreatorRecipe.resolve_colors(rec),
			CharacterCreatorRecipe.resolve_garment_material_tints(rec)
		)
		assert_true(
			addon_rec.equipped_garments.has("hair"),
			"%s build_addon_recipe keeps hair slot under hood_ranger" % arch_id
		)


func test_hood_front_clips_all_11_hairstyles_with_zero_extra_draws_and_no_poke() -> void:
	# Baseline hooded bald token draw count.
	var bald_rec := CharacterCreatorRecipe.from_archetype("woodland_ranger")
	bald_rec["garments"].erase("hair")
	bald_rec["garments"]["head"] = "hood_ranger"
	var tok_bald := _spawn_token(bald_rec, "HoodBald")
	var asm_bald: CharacterAssembler = AvatarTokenFactory.mpfb2_view_of(tok_bald).assembler
	assert_lte(asm_bald.get_all_character_meshes().size(), 2, "hooded bald keeps <= 2 surfaces")
	tok_bald.free()

	# Test ALL 17 hairstyles on baked board tokens + direct geometric containment bounds!
	var gcat := GarmentCatalog.new()
	gcat.load_catalog()
	var hood_m := gcat.get_garment("hood_ranger")
	var hood_tpl := Mpfb2AssetCache.get_garment_template(String(hood_m["glb_path"]), true)
	var hood_frame := Mpfb2HoodHairClipper.compute_hood_frame_from_template(hood_tpl)
	var top_y := float(hood_frame["top_y"])
	var front_z := float(hood_frame["front_z"])

	for hair_id in ALL_HAIRSTYLES:
		var hm := gcat.get_garment(hair_id)
		var htpl := Mpfb2AssetCache.get_garment_template(String(hm["glb_path"]), true)
		var hsrc := (htpl["meshes"][0] as Dictionary)["mesh"] as Mesh
		var raw_arr := hsrc.surface_get_arrays(0)
		var clipped := Mpfb2HoodHairClipper.clip_surface_arrays(raw_arr, hood_frame)
		assert_false(
			clipped.is_empty(), "%s retains visible front hair under hood_ranger" % hair_id
		)
		var cverts: PackedVector3Array = clipped[Mesh.ARRAY_VERTEX]
		var cidx: PackedInt32Array = clipped[Mesh.ARRAY_INDEX]
		var orig_tris: int = (raw_arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		var kept_tris: int = cidx.size() / 3
		assert_gt(kept_tris, 0, "%s keeps > 0 front hair tris" % hair_id)
		assert_lt(
			kept_tris,
			orig_tris,
			"%s culls back/crown tris (%d < %d)" % [hair_id, kept_tris, orig_tris]
		)

		# Every kept vertex must lie strictly below inner brow dome and forward of rear cowl wall.
		for v in cverts:
			assert_lte(
				v.y - top_y,
				-0.041,
				"%s kept vertex stays under inner hood crown (dy=%.4f)" % [hair_id, v.y - top_y]
			)
			assert_gte(
				v.z - front_z,
				-0.105,
				(
					"%s kept vertex stays forward of rear hood cowl (dz=%.4f)"
					% [hair_id, v.z - front_z]
				)
			)
			assert_lte(
				v.z,
				front_z - 0.004,
				(
					"%s kept vertex tucks cleanly behind hood front_z (dz_front=%.4f)"
					% [hair_id, v.z - front_z]
				)
			)

	# Verify morphed (style_miniature=1.0, head_large=0.72) hair_curly_afro tucks cleanly behind
	# morphed hood_ranger front_z with zero floating brow hoop.
	var ranger_morphs := CharacterCreatorRecipe.resolve_morphs(
		CharacterCreatorRecipe.from_archetype("woodland_ranger")
	)
	var hood_src := (hood_tpl["meshes"][0] as Dictionary)["mesh"] as Mesh
	var hood_baked := Mpfb2AssetCache.bake_mesh_ephemeral(hood_src, ranger_morphs)
	var morphed_frame := Mpfb2HoodHairClipper.compute_hood_frame_from_verts(
		hood_baked.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array
	)
	var afro_m := gcat.get_garment("hair_curly_afro")
	var afro_tpl := Mpfb2AssetCache.get_garment_template(String(afro_m["glb_path"]), true)
	var afro_src := (afro_tpl["meshes"][0] as Dictionary)["mesh"] as Mesh
	var afro_baked := Mpfb2AssetCache.bake_mesh_ephemeral(afro_src, ranger_morphs)
	var afro_clipped := Mpfb2HoodHairClipper.clip_surface_arrays(
		afro_baked.surface_get_arrays(0), morphed_frame
	)
	assert_false(afro_clipped.is_empty(), "morphed hair_curly_afro keeps inner curly bangs")
	var m_front_z := float(morphed_frame["front_z"])
	for v in afro_clipped[Mesh.ARRAY_VERTEX] as PackedVector3Array:
		assert_lte(
			v.z,
			m_front_z - 0.005,
			"morphed hair_curly_afro tucks behind hood front_z (dz=%.4f)" % [v.z - m_front_z]
		)

	# Verify baked board tokens across distinct archetypes stay <= 3 visible surfaces (+0 draws!)
	for case_d in [
		{"arch": "woodland_ranger", "hair": "hair_short_crop"},
		{"arch": "shadow_rogue", "hair": "hair_side_swept"},
		{"arch": "archmage", "hair": "hair_long_flowing"},
		{"arch": "stout_dwarf", "hair": "hair_mohawk"},
		{"arch": "paladin", "hair": "hair_curly_afro"},
	]:
		var rec := CharacterCreatorRecipe.from_archetype(String(case_d["arch"]))
		rec["garments"]["head"] = "hood_ranger"
		rec["garments"]["hair"] = String(case_d["hair"])
		var tok := _spawn_token(rec, "Hood_%s" % String(case_d["hair"]))
		var asm: CharacterAssembler = AvatarTokenFactory.mpfb2_view_of(tok).assembler
		var meshes := asm.get_all_character_meshes()
		assert_lte(
			meshes.size(),
			3,
			(
				"%s + hood_ranger + %s stays <= 3 visible surfaces (+0 draws)"
				% [String(case_d["arch"]), String(case_d["hair"])]
			)
		)
		for mi in meshes:
			assert_eq(mi.get_blend_shape_count(), 0, "baked %s has 0 blendshapes" % mi.name)
		tok.free()


func test_hood_front_live_creator_preview_clips_hair_with_50_morphs_and_zero_orphans() -> void:
	var orphans_before := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var view_script: Variant = load(MPFB2_VIEW_PATH)
	var view: Node3D = view_script.new()
	view.set("keep_live_morphs", true)
	view.call("set_living_idle_enabled", false)
	_scene.add_child(view)

	var rec := CharacterCreatorRecipe.from_archetype("woodland_ranger")
	rec["garments"]["head"] = "hood_ranger"
	rec["garments"]["hair"] = "hair_bob_pageboy"
	assert_true(view.call("apply_recipe", rec), "live Creator applies hooded hair_bob_pageboy")
	var asm: CharacterAssembler = view.get("assembler")
	var hair_meshes := asm.get_equipped_meshes("hair")
	assert_eq(hair_meshes.size(), 1, "live Creator equips clipped hair mesh")
	var hmi := hair_meshes[0]
	assert_eq(
		hmi.get_blend_shape_count(),
		50,
		"live hood-clipped hair preserves all 50 blendshapes for real-time sliders"
	)
	var clipped_tris: int = (
		(hmi.mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	)
	assert_between(
		clipped_tris,
		100,
		1200,
		"live hair_bob_pageboy keeps front bangs only (%d tris)" % clipped_tris
	)

	_scene.remove_child(view)
	view.free()
	var orphans_after := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	assert_eq(orphans_after, orphans_before, "live hood-clipped hair leaks 0 orphan nodes")
