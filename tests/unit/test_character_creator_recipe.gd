extends GutTest

## Unit & integration tests for CharacterCreatorRecipe (format 2, engine "mpfb2"),
## locked invisible miniature defaults, archetype templates, persistence, and live
## MPFB2 BoardToken spawning via AvatarTokenFactory without breaking AvatarKit.

const TEST_LIB_DIR := "user://_mpfb2_avatarlibrary_test/"
const AVATAR_KIT_RECIPE := {
	"format": 1,
	"parts": {"body": "body_a", "head": "head_round", "hair": "hair_bun"},
	"colors": {"skin": 1, "hair": 0, "eyes": 0, "primary": 0, "secondary": 1, "accent": 2},
	"face": {"eyes": 1, "brows": 1, "mouths": 0, "marks": 0},
	"proportions": {"height": 0.5, "build": 0.45, "head": 0.55},
	"stance": "stance_ready",
}
const EXPECTED_ARCHETYPES: Array[String] = [
	"paladin",
	"archmage",
	"stout_dwarf",
	"tavern_bard",
	"woodland_ranger",
	"scifi_scout",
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
const EXPECTED_SLIDERS: Array[String] = [
	"build",
	"stature",
	"power",
	"frame",
	"lineage",
	"age",
	"demeanor",
]

var _old_scene: Node = null
var _scene: Node = null


func before_each() -> void:
	AvatarLibrary.directory = TEST_LIB_DIR
	_old_scene = get_tree().current_scene
	_scene = Node.new()
	_scene.name = "Mpfb2TokenTestScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene


func after_each() -> void:
	get_tree().current_scene = _old_scene
	_scene.free()
	AvatarLibrary.directory = Paths.AVATARS_DIR
	var dir := DirAccess.open(TEST_LIB_DIR)
	if dir != null:
		for file_name in dir.get_files():
			dir.remove(file_name)


func after_all() -> void:
	DirAccess.remove_absolute(TEST_LIB_DIR)


func _in_tree(token: BoardToken) -> BoardToken:
	_scene.add_child(token)
	return token


func _assert_locked_defaults(morphs: Dictionary, context: String) -> void:
	for key in CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS.keys():
		var expected := float(CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS[key])
		assert_true(morphs.has(key), "%s: has locked morph %s" % [context, key])
		assert_almost_eq(
			float(morphs.get(key, -1.0)),
			expected,
			0.0001,
			"%s: locked morph %s stays %.2f" % [context, key, expected]
		)


func _assert_all_weights_clamped(morphs: Dictionary, context: String) -> void:
	for mid in morphs.keys():
		var w := float(morphs[mid])
		assert_between(w, 0.0, 1.0, "%s: morph %s=%.3f in [0, 1]" % [context, mid, w])


func _manifest_morph_ids() -> Dictionary:
	var text := FileAccess.get_file_as_string("res://assets/base_mesh/morph_manifest.json")
	var parsed: Dictionary = JSON.parse_string(text)
	var out := {}
	for entry in parsed.get("morphs", []):
		out[String(entry.get("id", ""))] = true
	return out


func _shape_box(token: BoardToken) -> AABB:
	for child in token.rigid_body.get_children():
		if child is CollisionShape3D:
			return (child as CollisionShape3D).shape.get_debug_mesh().get_aabb()
	return AABB()


# --- recipe schema & metadata -----------------------------------------------------------------


func test_schema_detection_distinguishes_mpfb2_from_avatar_kit() -> void:
	var mpfb2 := CharacterCreatorRecipe.default_recipe()
	assert_true(CharacterCreatorRecipe.is_mpfb2_recipe(mpfb2))
	assert_eq(int(mpfb2.format), CharacterCreatorRecipe.FORMAT)
	assert_eq(String(mpfb2.engine), CharacterCreatorRecipe.ENGINE)
	assert_false(CharacterCreatorRecipe.is_mpfb2_recipe(AVATAR_KIT_RECIPE))
	assert_false(CharacterCreatorRecipe.is_mpfb2_recipe({}))
	assert_false(CharacterCreatorRecipe.is_mpfb2_recipe("not a dict"))


func test_ui_metadata_definitions_are_complete() -> void:
	var slider_ids: Array[String] = []
	for def in CharacterCreatorRecipe.SLIDER_DEFS:
		slider_ids.append(String(def.id))
	assert_eq(slider_ids, EXPECTED_SLIDERS, "exactly 7 semantic macro sliders")

	var arch_ids: Array[String] = []
	for def in CharacterCreatorRecipe.ARCHETYPE_DEFS:
		arch_ids.append(String(def.id))
	assert_eq(arch_ids, EXPECTED_ARCHETYPES, "all 19 tabletop archetypes defined")

	var base_ids: Array[String] = []
	for def in CharacterCreatorRecipe.BASE_STYLE_DEFS:
		base_ids.append(String(def.id))
	assert_eq(base_ids, ["none", "stone", "wood", "brass"], "all 4 base styles defined")

	assert_gt(CharacterCreatorRecipe.WARDROBE_SLOTS.size(), 5)
	assert_gt(CharacterCreatorRecipe.STANCE_DEFS.size(), 5)
	assert_gt(CharacterCreatorRecipe.COLOR_SLOTS.size(), 5)
	for cdef in CharacterCreatorRecipe.COLOR_SLOTS:
		var expected_swatches := 10 if String(cdef.id) == "skin" else 7
		assert_eq(
			(cdef.swatches as Array).size(),
			expected_swatches,
			"color slot %s has %d curated swatches" % [String(cdef.id), expected_swatches]
		)
	assert_eq(
		String(CharacterCreatorRecipe.from_archetype("stout_dwarf").stance),
		"battlewait01",
		"stout_dwarf uses upright battlewait01 stance"
	)
	assert_eq(CharacterCreatorRecipe.DEFAULT_BASE_STYLE, "none", "no-plinth board default")
	assert_almost_eq(
		float(CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS["head_large"]),
		0.72,
		0.0001,
		"enlarged storybook figurine head scale locked at 0.72"
	)
	for arch_id in EXPECTED_ARCHETYPES:
		assert_eq(
			String(CharacterCreatorRecipe.from_archetype(arch_id).base_style),
			"none",
			"%s defaults to base_style='none'" % arch_id
		)
	var archmage_cols := CharacterCreatorRecipe.resolve_colors(
		CharacterCreatorRecipe.from_archetype("archmage")
	)
	assert_gt(
		(
			(archmage_cols["skin"] as Color).get_luminance()
			- (archmage_cols["eyebrows"] as Color).get_luminance()
		),
		0.20,
		"pale-haired archmage keeps legible eyebrow luminance contrast against skin"
	)
	var bard_g: Dictionary = CharacterCreatorRecipe.from_archetype("tavern_bard").garments
	var ranger_g: Dictionary = CharacterCreatorRecipe.from_archetype("woodland_ranger").garments
	assert_ne(
		bard_g, ranger_g, "tavern_bard and woodland_ranger have distinct wardrobe silhouettes"
	)


# --- locked defaults & morph resolution -------------------------------------------------------


func test_locked_defaults_cannot_be_altered_by_any_slider_extremes() -> void:
	var extremes := [-99.0, -1.0, 0.0, 1.0, 99.0, NAN, INF, -INF]
	for val in extremes:
		var sliders := {}
		for def in CharacterCreatorRecipe.SLIDER_DEFS:
			sliders[String(def.id)] = val
		var recipe := CharacterCreatorRecipe.default_recipe()
		recipe["sliders"] = sliders
		var morphs := CharacterCreatorRecipe.resolve_morphs(recipe)
		_assert_locked_defaults(morphs, "all_sliders=%s" % str(val))
		_assert_all_weights_clamped(morphs, "all_sliders=%s" % str(val))

	# Exhaustive corner sweep over all 2^7 = 128 min/max slider combinations.
	for mask in 128:
		var sliders := {}
		for i in CharacterCreatorRecipe.SLIDER_DEFS.size():
			var def: Dictionary = CharacterCreatorRecipe.SLIDER_DEFS[i]
			sliders[String(def.id)] = float(def.max) if ((mask >> i) & 1) == 1 else float(def.min)
		var morphs := CharacterCreatorRecipe.resolve_morphs({"sliders": sliders})
		_assert_locked_defaults(morphs, "corner_mask=%d" % mask)
		_assert_all_weights_clamped(morphs, "corner_mask=%d" % mask)


func test_locked_defaults_cannot_be_altered_by_tampered_json() -> void:
	var tampered := {
		"format": 2,
		"engine": "mpfb2",
		"archetype": "paladin",
		"sliders":
		{
			"build": 1.0,
			"stature": -1.0,
			"power": 1.0,
			"frame": 1.0,
			"lineage": 1.0,
			"age": 1.0,
			"demeanor": -1.0,
			"style_miniature": 0.0,
			"head_large": 0.0,
			"eyes_stylized": 0.0,
			"eye_size_large": 0.0,
		},
		"morph_weights":
		{
			"style_miniature": 0.0,
			"head_large": 0.99,
			"eyes_stylized": 0.0,
			"eye_size_large": 0.99,
			"style_chibi": 1.0,
		},
		"morph_overrides": {"style_miniature": 0.0, "head_large": 0.0},
	}
	var raw_resolved := CharacterCreatorRecipe.resolve_morphs(tampered)
	_assert_locked_defaults(raw_resolved, "raw_tampered")
	assert_false(raw_resolved.has("style_chibi"), "tampered style_chibi is ignored")

	var norm := CharacterCreatorRecipe.normalized(tampered)
	assert_false(norm.has("morph_weights"), "normalized strips raw morph_weights")
	assert_false(norm.has("morph_overrides"), "normalized strips raw morph_overrides")
	assert_false((norm.sliders as Dictionary).has("style_miniature"))
	_assert_locked_defaults(CharacterCreatorRecipe.resolve_morphs(norm), "normalized_tampered")


func test_all_nineteen_archetypes_resolve_cleanly_against_manifest_and_catalog() -> void:
	var manifest_ids := _manifest_morph_ids()
	var catalog := GarmentCatalog.new()
	catalog.load_catalog()
	assert_eq(catalog.count(), 81, "all 81 skinned garments loaded")
	var prop_catalog := PropCatalog.new()
	prop_catalog.load_catalog()
	assert_eq(prop_catalog.count(), 61, "all 61 props loaded (58 rigid + 3 animated wheelchairs)")

	for arch_id in EXPECTED_ARCHETYPES:
		var recipe := CharacterCreatorRecipe.from_archetype(arch_id)
		assert_true(CharacterCreatorRecipe.is_mpfb2_recipe(recipe), arch_id)
		assert_eq(String(recipe.archetype), arch_id)

		var morphs := CharacterCreatorRecipe.resolve_morphs(recipe)
		_assert_locked_defaults(morphs, arch_id)
		_assert_all_weights_clamped(morphs, arch_id)
		for mid in morphs.keys():
			assert_true(
				manifest_ids.has(String(mid)),
				"%s: morph '%s' exists in morph_manifest.json" % [arch_id, mid]
			)

		var garments: Dictionary = recipe.garments
		for slot in garments.keys():
			var gid := String(garments[slot])
			assert_true(
				catalog.has_garment(gid),
				"%s: garment '%s' (%s) exists in catalog" % [arch_id, gid, slot]
			)

		var props: Dictionary = recipe.props
		for pslot in props.keys():
			var pid := String(props[pslot])
			assert_true(
				prop_catalog.has_prop(pid),
				"%s: prop '%s' (%s) exists in PropCatalog" % [arch_id, pid, pslot]
			)

		var fmark := String(recipe.get("face_mark", ""))
		if not fmark.is_empty():
			assert_gt(
				CharacterCreatorRecipe.face_mark_index(fmark),
				0,
				"%s: face_mark '%s' is valid" % [arch_id, fmark]
			)

		# JSON round-trip preserves exact normalized shape through AvatarRecipe.normalized.
		var round_trip := AvatarRecipe.normalized(JSON.parse_string(JSON.stringify(recipe)))
		assert_eq(round_trip, recipe, "%s round-trips through JSON" % arch_id)


func test_wave9_morph_destacking_prevents_stout_short_and_shoulder_double_stack() -> void:
	var human_short := CharacterCreatorRecipe.resolve_morphs(
		{"sliders": {"stature": -0.50, "power": 0.75, "frame": 0.70, "lineage": 0.0}}
	)
	var dwarf_same := CharacterCreatorRecipe.resolve_morphs(
		{"sliders": {"stature": -0.50, "power": 0.75, "frame": 0.70, "lineage": 0.90}}
	)
	assert_lt(
		float(dwarf_same.get("height_short", 0.0)),
		float(human_short.get("height_short", 0.0)) * 0.65,
		"stout lineage de-stacks height_short against style_stout_dwarf"
	)
	assert_lt(
		float(dwarf_same.get("shoulders_wide", 0.0)),
		float(human_short.get("shoulders_wide", 0.0)) * 0.65,
		"stout lineage de-stacks shoulders_wide against style_stout_dwarf"
	)
	assert_lt(
		float(dwarf_same.get("style_heroic", 0.0)),
		float(human_short.get("style_heroic", 0.0)) * 0.70,
		"stout lineage de-stacks style_heroic against style_stout_dwarf"
	)
	assert_lt(
		float(dwarf_same.get("hands_feet_large", 0.0)),
		float(human_short.get("hands_feet_large", 0.0)) * 0.40,
		"stout lineage de-stacks hands_feet_large against style_stout_dwarf"
	)
	var archmage_m := CharacterCreatorRecipe.resolve_morphs(
		CharacterCreatorRecipe.from_archetype("archmage")
	)
	assert_gt(
		float(archmage_m.get("weight_thin", 0.0)),
		0.45,
		"elven lineage preserves graceful slenderness"
	)

	var motion_cls: Variant = load("res://utils/mpfb2/motion_profile.gd")
	var p_dwarf: Dictionary = motion_cls.from_recipe(
		CharacterCreatorRecipe.from_archetype("stout_dwarf")
	)
	var p_pal: Dictionary = motion_cls.from_recipe(CharacterCreatorRecipe.from_archetype("paladin"))
	var p_elf: Dictionary = motion_cls.from_recipe(
		CharacterCreatorRecipe.from_archetype("archmage")
	)
	assert_between(float(p_dwarf.posture_adduct_scale), 0.25, 0.55, "Dwarf attenuates arm tuck")
	assert_gt(
		float(p_pal.posture_adduct_scale),
		float(p_dwarf.posture_adduct_scale) + 0.30,
		"Paladin receives stronger arm-hang tuck than barrel-chested Dwarf"
	)
	assert_gte(
		float(p_elf.posture_adduct_scale),
		float(p_pal.posture_adduct_scale),
		"Slender Elf keeps full safe arm-tuck clearance"
	)


# --- persistence (TokenPlacement, TokenState, AvatarLibrary) ----------------------------------


func test_placement_state_and_library_round_trip_mpfb2_recipes() -> void:
	var archmage := CharacterCreatorRecipe.from_archetype("archmage")

	var placement := TokenPlacement.new()
	placement.avatar_recipe = archmage.duplicate(true)
	placement.token_name = "Lyra"
	var restored_placement := TokenPlacement.from_dict(
		JSON.parse_string(JSON.stringify(placement.to_dict()))
	)
	assert_true(restored_placement.is_avatar())
	assert_eq(restored_placement.avatar_recipe, archmage)
	assert_eq(typeof(restored_placement.avatar_recipe.format), TYPE_INT)

	var state := TokenState.new()
	state.avatar_recipe = archmage.duplicate(true)
	var restored_state := TokenState.from_dict(JSON.parse_string(JSON.stringify(state.to_dict())))
	assert_eq(restored_state.avatar_recipe, archmage)

	# Coexists cleanly with AvatarKit (format: 1) inside AvatarLibrary.
	var saved_kit := AvatarLibrary.save("Plum", AVATAR_KIT_RECIPE)
	var saved_mpfb2 := AvatarLibrary.save("Lyra", archmage)
	assert_false(saved_kit.is_empty())
	assert_false(saved_mpfb2.is_empty())
	assert_eq(AvatarLibrary.list().size(), 2)
	assert_eq(AvatarLibrary.get_entry(String(saved_mpfb2.id)).recipe, archmage)
	assert_eq(
		AvatarLibrary.get_entry(String(saved_kit.id)).recipe,
		AvatarRecipe.normalized(AVATAR_KIT_RECIPE)
	)


# --- live token spawning & AvatarKit coexistence ----------------------------------------------


func test_factory_spawns_live_mpfb2_token_and_keeps_avatar_kit_intact() -> void:
	var paladin := CharacterCreatorRecipe.from_archetype("paladin")
	var token := _in_tree(AvatarTokenFactory.create(paladin, "Sir Roland"))
	assert_not_null(token)
	assert_true(token.is_avatar())
	assert_eq(token.token_name, "Sir Roland")
	assert_eq(token.avatar_recipe, paladin)
	assert_null(AvatarTokenFactory.view_of(token), "MPFB2 token does not use AvatarTokenView")

	var mpfb2_view := AvatarTokenFactory.mpfb2_view_of(token)
	assert_not_null(mpfb2_view, "Mpfb2View is attached under rigid_body")
	assert_false(mpfb2_view.has_base_disc(), "default base_style='none' hides plinth disc")
	assert_true(mpfb2_view.has_contact_shadow(), "base_style='none' shows soft contact shadow")
	assert_almost_eq(
		mpfb2_view.assembler.position.y,
		0.0,
		0.0001,
		"feet sit directly on y = 0.000 m when base_style='none'"
	)
	mpfb2_view.on_drag_started()
	assert_false(mpfb2_view.has_contact_shadow(), "contact shadow hides while airborne in drag")
	mpfb2_view.on_drag_ended()
	assert_true(mpfb2_view.has_contact_shadow(), "contact shadow returns after drag release")
	assert_not_null(mpfb2_view.assembler.skeleton, "live Skeleton3D present")
	assert_null(
		mpfb2_view.assembler.living_idle, "retired LivingIdleController omitted on 2D face atlas"
	)
	assert_not_null(mpfb2_view.animation_player(), "AnimationPlayer present")
	assert_true(
		mpfb2_view.animation_player().has_animation(&"battlewait01"),
		"battlewait01 clip wired for BoardTokenAnimationTree"
	)

	# Verify locked defaults are actually applied on the live MorphRigController.
	var live_morphs: Dictionary = mpfb2_view.assembler.morph_controller.get_all_morph_weights()
	_assert_locked_defaults(live_morphs, "live_paladin_rig")

	# Collision bounds sit cleanly on y = 0.0.
	var box := _shape_box(token)
	assert_almost_eq(box.position.y, 0.0, 0.01, "capsule bottom sits at y = 0")
	assert_between(box.size.y, 1.3, 2.2, "miniature height %.3f m" % box.size.y)

	# TokenGhost skips ContactShadowBlob, EyeTearLine & EyeCornea.
	var ghost_meshes := TokenGhost.meshes_of(token.rigid_body)
	assert_gt(ghost_meshes.size(), 0)
	for mi in ghost_meshes:
		assert_ne(mi.name, &"ContactShadowBlob", "ContactShadowBlob excluded from TokenGhost")
		assert_ne(mi.name, &"EyeTearLine", "EyeTearLine excluded from TokenGhost")
		assert_ne(mi.name, &"EyeCornea", "EyeCornea excluded from TokenGhost")

	# Painterly matte gouache shading mode defaults to SHADING_TTSIM_PAINTED across every submesh,
	# with painted NMM metalness active on plate armor and zero on linen cloth.
	assert_eq(
		mpfb2_view.assembler.get_shading_mode(),
		MaterialLibrary.SHADING_TTSIM_PAINTED,
		"Mpfb2TokenView defaults to SHADING_TTSIM_PAINTED"
	)
	var all_meshes: Array = mpfb2_view.assembler.get_all_character_meshes()
	var saw_steel_nmm := false
	var saw_cloth_matte := false
	for mi_v in all_meshes:
		var mi := mi_v as MeshInstance3D
		if mi == null or not mi.visible or mi.mesh == null:
			continue
		for surf_idx in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(surf_idx)
			assert_true(
				mat is ShaderMaterial,
				"%s surf %d uses painterly ShaderMaterial" % [mi.name, surf_idx]
			)
			if mat is ShaderMaterial:
				var smat := mat as ShaderMaterial
				assert_true(
					bool(smat.get_shader_parameter("ttsim_painted")),
					"%s surf %d has ttsim_painted enabled" % [mi.name, surf_idx]
				)
				if smat.get_shader_parameter("use_merged_attributes") == true:
					var arr := mi.mesh.surface_get_arrays(surf_idx)
					var cols: PackedColorArray = arr[Mesh.ARRAY_COLOR]
					for c in cols:
						if c.a >= 0.75:
							saw_steel_nmm = true
						elif c.a <= 0.001:
							saw_cloth_matte = true
				elif smat.resource_name == "CuirassSteel":
					assert_gt(
						float(smat.get_shader_parameter("nmm_metalness")),
						0.6,
						"plate steel uses painted NMM metalness"
					)
					saw_steel_nmm = true
				elif smat.resource_name == "TunicCloth":
					assert_almost_eq(
						float(smat.get_shader_parameter("nmm_metalness")),
						0.0,
						0.001,
						"linen tunic has zero NMM metalness"
					)
					saw_cloth_matte = true
	assert_true(saw_steel_nmm, "verified CuirassSteel NMM metalness")
	assert_true(saw_cloth_matte, "verified TunicCloth matte gouache")

	# Per-instance ambient_override & mood_override reach every submesh and survive set_recipe().
	mpfb2_view.set_ambient_override(Color(0.42, 0.40, 0.46), 0.85)
	var dusk_shade := Vector4(0.34, 0.22, 0.62, 0.60)
	var dusk_lit := Vector4(1.16, 0.84, 0.56, 0.28)
	mpfb2_view.set_mood_override(dusk_shade, dusk_lit, 0.45)
	var expected_amb := Vector4(0.42, 0.40, 0.46, 0.85)
	assert_eq(mpfb2_view.get_ambient_override(), expected_amb)
	for mi_v in all_meshes:
		var mi := mi_v as MeshInstance3D
		if mi == null or not mi.visible or mi.mesh == null:
			continue
		assert_eq(
			mi.get_instance_shader_parameter(&"ambient_override"),
			expected_amb,
			"%s carries ambient_override" % mi.name
		)
		assert_eq(
			mi.get_instance_shader_parameter(&"mood_shade_override"),
			dusk_shade,
			"%s carries mood_shade_override" % mi.name
		)

	# GM-hidden Bayer dither applies cleanly (no double transparency) & survives set_recipe().
	token.set_visible_to_players(false)
	assert_true(mpfb2_view.is_hidden)
	for mi_v in all_meshes:
		var mi := mi_v as MeshInstance3D
		if mi == null or not mi.visible or mi.mesh == null:
			continue
		assert_almost_eq(
			mi.transparency,
			0.0,
			0.001,
			"%s relies on Bayer hidden_fade, not mesh transparency" % mi.name
		)
		assert_almost_eq(
			float(mi.get_instance_shader_parameter(&"hidden_fade")),
			0.5,
			0.001,
			"%s receives hidden_fade = 0.5" % mi.name
		)

	# Live set_recipe() switches to explicit base_style="stone" plinth (backward-compatible) cleanly.
	var dwarf := CharacterCreatorRecipe.from_archetype("stout_dwarf")
	dwarf["base_style"] = "stone"
	assert_true(AvatarTokenFactory.set_recipe(token, dwarf))
	assert_eq(token.avatar_recipe, dwarf)
	assert_true(mpfb2_view.has_base_disc(), "explicit base_style='stone' attaches sculpted plinth")
	assert_false(mpfb2_view.has_contact_shadow(), "contact shadow hides when plinth is active")
	assert_almost_eq(
		mpfb2_view.assembler.position.y,
		CharacterCreatorRecipe.BASE_HEIGHT_M,
		0.0001,
		"feet raised cleanly onto stone plinth top"
	)
	assert_true(mpfb2_view.is_hidden, "hidden state preserved across set_recipe")
	assert_almost_eq(
		float(mpfb2_view.assembler.body_mesh.get_instance_shader_parameter(&"hidden_fade")),
		0.5,
		0.001
	)
	assert_eq(
		mpfb2_view.assembler.body_mesh.get_instance_shader_parameter(&"ambient_override"),
		expected_amb,
		"ambient_override preserved across set_recipe"
	)
	assert_eq(
		mpfb2_view.assembler.body_mesh.get_instance_shader_parameter(&"mood_shade_override"),
		dusk_shade,
		"mood_shade_override preserved across set_recipe"
	)

	token.set_visible_to_players(true)
	assert_false(mpfb2_view.is_hidden)
	assert_almost_eq(
		float(mpfb2_view.assembler.body_mesh.get_instance_shader_parameter(&"hidden_fade")),
		0.0,
		0.001
	)
	mpfb2_view.set_ambient_override(Color.BLACK, 0.0)
	assert_eq(mpfb2_view.get_ambient_override(), Vector4(0.0, 0.0, 0.0, 0.0))

	# Network client reconstruction from TokenState preserves explicit stone plinth.
	var state := TokenState.from_board_token(token)
	var rebuilt := _in_tree(RootNetworkHandler.create_token_from_state(state))
	assert_not_null(rebuilt)
	var rebuilt_view := AvatarTokenFactory.mpfb2_view_of(rebuilt)
	assert_not_null(rebuilt_view)
	assert_eq(rebuilt.avatar_recipe, dwarf)
	assert_true(rebuilt_view.has_base_disc(), "saved stone plinth restored on network client")

	# Placement factory spawns MPFB2 token directly (never as a placeholder).
	var placement := TokenPlacement.new()
	placement.avatar_recipe = paladin.duplicate(true)
	placement.token_name = "Placed Paladin"
	placement.rotation_y = 0.75
	var spawned := BoardTokenFactory.create_from_placement_async(placement)
	var placed_token: BoardToken = _in_tree(spawned.token)
	assert_false(spawned.is_placeholder)
	assert_not_null(AvatarTokenFactory.mpfb2_view_of(placed_token))
	assert_almost_eq(placed_token.rigid_body.rotation.y, 0.75, 0.0001)

	# Ctrl+Z undo replays the previous MPFB2 recipe onto the live token and GameState.
	GameState.register_token_from_board_token(token)
	var history := GameplayActionHistory.new()
	_scene.add_child(history)
	history.set_token_lookup(func(_id: String) -> BoardToken: return token)
	history.set_recipe_callable(
		func(t: BoardToken, r: Dictionary) -> bool: return AvatarTokenFactory.set_recipe(t, r)
	)
	var ranger := CharacterCreatorRecipe.from_archetype("woodland_ranger")
	history.record_property_change(token.network_id, "avatar_recipe", dwarf, ranger)
	assert_true(AvatarTokenFactory.set_recipe(token, ranger))
	assert_eq(token.avatar_recipe, ranger)
	assert_false(mpfb2_view.has_base_disc(), "ranger defaults to base_style='none'")
	assert_ne(history.undo(), "")
	assert_eq(token.avatar_recipe, dwarf, "undo restores previous MPFB2 recipe")
	assert_true(mpfb2_view.has_base_disc(), "undo restores explicit stone plinth")
	GameState.remove_token(token.network_id)

	# AvatarKit (format: 1) remains 100% intact side by side.
	var kit_token := _in_tree(AvatarTokenFactory.create(AVATAR_KIT_RECIPE, "Plum"))
	assert_not_null(kit_token)
	assert_not_null(AvatarTokenFactory.view_of(kit_token))
	assert_null(AvatarTokenFactory.mpfb2_view_of(kit_token))
