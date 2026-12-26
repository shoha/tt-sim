extends GutTest

## UI and integration tests for the Paper-themed MPFB2 Character Creator
## (scenes/ui/mpfb2_character_creator.tscn / .gd):
## - opens cleanly in all 3 modes with the exact single sunflower primary CTA;
## - exposes ONLY the 7 concise body-type sliders (zero controls for locked defaults);
## - updates archetypes, sliders, wardrobe, colors, stance, base, and Board Mood live
##   while keeping LOCKED_MINI_DEFAULTS strictly immutable on the rig;
## - saves valid format-2 / engine-"mpfb2" recipes and preserves legacy format-1 AvatarBuilder
##   routing in AvatarRoster;
## - fits 1280x720 and 1920x1080 cleanly with zero ShadowGutter violations across all 7 tabs.

const CREATOR_PATH := "res://scenes/ui/mpfb2_character_creator.gd"
const TEST_LIB_DIR := "user://_mpfb2_creator_ui_test_lib/"
const LEGACY_RECIPE := {
	"format": 1,
	"parts": {"body": "body_a", "head": "head_round", "hair": "hair_bun"},
	"colors": {"skin": 1, "hair": 0, "eyes": 0, "primary": 0, "secondary": 1, "accent": 2},
	"face": {"eyes": 1, "brows": 1, "mouths": 0, "marks": 0},
	"proportions": {"height": 0.5, "build": 0.45, "head": 0.55},
	"stance": "stance_ready",
}
const EXPECTED_SLIDER_IDS: Array[String] = [
	"build",
	"stature",
	"power",
	"frame",
	"lineage",
	"age",
	"demeanor",
]
const CANVAS_720 := Vector2(1280.0, 720.0)
const CANVAS_1080 := Vector2(1920.0, 1080.0)
const SLACK_PX := 0.5
const SETTLE_S := 3.0

var _old_scene: Node = null
var _scene: Node = null
var _creator_script: Variant = null


func before_each() -> void:
	AvatarLibrary.directory = TEST_LIB_DIR
	_old_scene = get_tree().current_scene
	_scene = Node.new()
	_scene.name = "Mpfb2CreatorUiTestScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene
	_creator_script = load(CREATOR_PATH)


func after_each() -> void:
	for node in _scene.find_children("ColorRect", "ColorRect", true, false):
		UIManager.unregister_overlay(node as Control)
	for node in get_tree().root.get_children():
		if node is AnimatedCanvasLayerPanel:
			for rect in node.find_children("ColorRect", "ColorRect", true, false):
				UIManager.unregister_overlay(rect as Control)
			node.free()
	get_tree().current_scene = _old_scene
	_scene.free()
	AvatarLibrary.directory = Paths.AVATARS_DIR
	var dir := DirAccess.open(TEST_LIB_DIR)
	if dir != null:
		for file_name in dir.get_files():
			dir.remove(file_name)


func after_all() -> void:
	DirAccess.remove_absolute(TEST_LIB_DIR)


func _assert_locked_defaults(recipe: Dictionary, context: String) -> void:
	var morphs := CharacterCreatorRecipe.resolve_morphs(recipe)
	for key in CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS.keys():
		assert_almost_eq(
			float(morphs.get(key, -1.0)),
			float(CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS[key]),
			0.0001,
			"%s: locked morph %s stays immutable" % [context, key]
		)


func _assert_primary_cta_unique(creator: Node, expected_text: String) -> void:
	var primaries: Array[Button] = []
	for child in creator.find_children("*", "Button", true, false):
		var btn := child as Button
		if btn.theme_type_variation == &"Primary":
			primaries.append(btn)
	assert_eq(primaries.size(), 1, "exactly one sunflower Primary CTA on screen")
	if primaries.size() == 1:
		assert_eq(primaries[0].text, expected_text)


# --- Modes, CTA labels & 7-slider invariant ---------------------------------------------------


func test_modes_show_exact_single_sunflower_cta_and_paper_theme() -> void:
	var new_creator: Node = _creator_script.open_for_new(_scene)
	_assert_primary_cta_unique(new_creator, "Place on the table")
	assert_not_null(new_creator.save_choice(), "in-game new mode offers library save")
	var panel := new_creator.get("panel") as Control
	assert_null(panel.theme, "inherits project Paper theme rather than Glass")
	var preview_well := new_creator.get("preview_well") as Panel
	assert_not_null(preview_well, "StagePreview sits inside a rounded CardThumb Panel")
	assert_eq(preview_well.theme_type_variation, &"CardThumb")
	assert_eq(preview_well.clip_children, CanvasItem.CLIP_CHILDREN_AND_DRAW)
	var stack := new_creator.get("stack") as PaneStack
	assert_true(stack.more_below_fade, "PaneStack shows painted scroll fade cue")
	assert_eq(new_creator.TABS.size(), 7, "all 7 Wave 10 creator tabs registered")
	assert_true(stack.is_built(&"archetypes"), "active Archetypes tab built on open")
	assert_false(stack.is_built(&"gear"), "inactive Gear tab deferred via add_pane_builder")
	var seen_icons := {}
	for tab_spec in new_creator.TABS:
		var icon_name := String(tab_spec[1])
		assert_false(seen_icons.has(icon_name), "tab icon %s is unique" % icon_name)
		assert_not_null(IconButton.load_icon(icon_name), "tab icon %s loads cleanly" % icon_name)
		seen_icons[icon_name] = true
	assert_false(seen_icons.has("chess"), "no tab reuses CTA chess icon")
	new_creator.cancel()

	var lib_creator: Node = _creator_script.open_for_library(_scene)
	_assert_primary_cta_unique(lib_creator, "Save character")
	assert_null(lib_creator.save_choice(), "library mode always saves without extra checkbox")
	lib_creator.cancel()

	var paladin := CharacterCreatorRecipe.from_archetype("paladin")
	var token := AvatarTokenFactory.create(paladin, "Sir Roland")
	_scene.add_child(token)
	var edit_creator: Node = _creator_script.open_for_token(_scene, token)
	_assert_primary_cta_unique(edit_creator, "Apply changes")
	edit_creator.cancel()


func test_body_tab_exposes_only_seven_macro_sliders_and_zero_locked_default_controls() -> void:
	var creator: Node = _creator_script.open_for_new(_scene)
	# Visit all 7 lazy tabs so the entire creator tree is materialized before counting HSliders.
	for tab_spec in creator.TABS:
		creator.select_tab(tab_spec[0] as StringName)
	creator.select_tab(&"body")

	var rows: Dictionary = creator.get("slider_rows")
	assert_eq(rows.size(), 7, "exactly 7 macro sliders registered")
	var ids: Array[String] = []
	for key in rows.keys():
		ids.append(String(key))
	assert_eq(ids, EXPECTED_SLIDER_IDS, "slider ids match SLIDER_DEFS in order")

	# Walk every HSlider & PropertyRow in the entire 7-tab creator tree: strictly 7 HSliders!
	var all_sliders := creator.find_children("*", "HSlider", true, false)
	assert_eq(all_sliders.size(), 7, "entire 7-tab creator contains only the 7 macro HSliders")

	for locked_id in CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS.keys():
		assert_false(rows.has(locked_id), "no slider for locked morph %s" % locked_id)

	var lineage_row := rows["lineage"] as PropertyRow
	assert_eq(lineage_row.hint_low, "Elven")
	assert_eq(lineage_row.hint_high, "Stout")
	assert_eq(lineage_row.ticks.size(), 1)
	assert_eq(String(lineage_row.ticks[0].label), "Human")

	# Moving sliders + Reset body preserves locked defaults at every step.
	creator.set_slider("build", 1.0)
	creator.set_slider("stature", -1.0)
	creator.set_slider("lineage", -1.0)
	creator.set_slider("demeanor", 0.9)
	creator.flush_pending_sliders()
	assert_true(creator.preview.portrait_mode, "editing Demeanor eases camera to Portrait")
	_assert_locked_defaults(creator.recipe, "after extreme slider moves")

	creator.reset_body()
	for def in CharacterCreatorRecipe.SLIDER_DEFS:
		var sid := String(def.id)
		assert_almost_eq(
			float(creator.recipe.sliders[sid]),
			float(def.default),
			0.0001,
			"Reset body restores %s default" % sid
		)
	_assert_locked_defaults(creator.recipe, "after reset_body")
	creator.cancel()


# --- Archetypes, Wardrobe, Colors, Stance/Base & Board Moods ----------------------------------


func test_archetypes_wardrobe_colors_stance_base_and_mood_switcher() -> void:
	var creator: Node = _creator_script.open_for_new(_scene)
	assert_eq(
		(creator.get("archetype_buttons") as Dictionary).size(), 19, "all 19 archetype cards built"
	)

	# Genre filter SegmentPills filters the 19 archetype cards cleanly.
	var genre_pills := creator.get("archetype_genre_pills") as SegmentPills
	assert_not_null(genre_pills, "Archetypes tab exposes Genre SegmentPills")
	genre_pills.segment(&"scifi").pressed.emit()
	var visible_scifi := 0
	for btn_v in (creator.get("archetype_buttons") as Dictionary).values():
		if (btn_v as Control).visible:
			visible_scifi += 1
	assert_eq(visible_scifi, 1, "Sci-Fi filter shows Sci-Fi Scout")
	genre_pills.segment(&"all").pressed.emit()

	creator.pick_archetype("silver_sage")
	assert_eq(String(creator.recipe.archetype), "silver_sage")
	assert_eq(String(creator.recipe.face_mark), "laugh_lines_age")
	assert_eq(String(creator.recipe.props.weapon_main), "aid_walking_cane")

	creator.pick_archetype("clockwork_artificer")
	assert_eq(String(creator.recipe.archetype), "clockwork_artificer")
	assert_eq(String(creator.recipe.garments.prosthetic_arm_r), "prosthetic_arm_clockwork_r")
	assert_eq(String(creator.recipe.props.face_accessory), "goggles_artificer")
	assert_eq(String(creator.recipe.props.weapon_offhand), "offhand_lantern")

	creator.pick_archetype("swift_strider")
	assert_eq(String(creator.recipe.archetype), "swift_strider")
	assert_eq(String(creator.recipe.garments.prosthetic_leg_l), "prosthetic_leg_blade_l")
	assert_eq(String(creator.recipe.garments.hair), "hair_afro_puffs")
	assert_eq(String(creator.recipe.garments.feet), "boots_leather")

	creator.pick_archetype("arcane_navigator")
	assert_eq(String(creator.recipe.archetype), "arcane_navigator")
	assert_eq(String(creator.recipe.props.mobility_chair), "chair_clockwork_brass")
	assert_eq(String(creator.recipe.garments.head), "head_turban")
	assert_eq(String(creator.recipe.garments.torso), "torso_kaftan")
	assert_eq(String(creator.recipe.props.face_accessory), "glasses_round")
	assert_eq(String(creator.recipe.props.weapon_main), "wand_crystal")
	assert_eq(String(creator.recipe.props.weapon_offhand), "offhand_spellbook")
	assert_true(creator.preview.view.is_seated(), "arcane_navigator seats live Creator preview")

	creator.pick_archetype("archmage")
	assert_eq(String(creator.recipe.archetype), "archmage")
	assert_eq(String(creator.recipe.base_style), "none")
	assert_false(creator.preview.view.has_base_disc(), "default base_style='none' hides plinth")
	assert_true(
		creator.preview.view.has_contact_shadow(), "default base_style='none' shows contact shadow"
	)
	assert_almost_eq(creator.preview.view.assembler.position.y, 0.0, 0.0001)
	_assert_locked_defaults(creator.recipe, "archmage archetype")

	# Hair & Face tab focuses Portrait: Face Style, Hair filter, Ear & Hearing, & 16 Marks.
	creator.select_tab(&"hair_face")
	assert_true(creator.preview.portrait_mode, "Hair & Face tab auto-focuses Portrait")
	var hair_pills := creator.get("hair_filter_pills") as SegmentPills
	assert_not_null(hair_pills, "Hair & Face tab exposes Hair sub-filter SegmentPills")
	assert_not_null(hair_pills.segment(&"coily_braids"), "Hair filter includes Coily & Braids pill")
	hair_pills.segment(&"coily_braids").pressed.emit()
	var hair_tiles := (creator.get("wardrobe_rows") as Dictionary)["hair"] as TileRow
	assert_true(
		_tile_visible(hair_tiles, "hair_box_braids"), "Coily & Braids shows hair_box_braids"
	)
	assert_true(_tile_visible(hair_tiles, "hair_cornrows"), "Coily & Braids shows hair_cornrows")
	assert_false(
		_tile_visible(hair_tiles, "hair_short_crop"), "Coily & Braids hides hair_short_crop"
	)
	hair_pills.segment(&"all").pressed.emit()
	var style_pills := creator.get("face_style_pills") as SegmentPills
	assert_not_null(style_pills, "Hair & Face tab exposes Face Style SegmentPills")
	assert_eq(
		String(creator.recipe.face_style), "minimal_mini", "default face style is minimal_mini"
	)
	style_pills.segment(&"graphic_cel").pressed.emit()
	assert_eq(
		String(creator.recipe.face_style), "graphic_cel", "Face Style pill selects graphic_cel"
	)
	var pbody_cel: MeshInstance3D = creator.preview.view.assembler.body_mesh
	var st_cel: Vector4 = pbody_cel.get_instance_shader_parameter(&"face_state")
	assert_eq(int(round(st_cel.w)) / 32, 1, "creator preview updates face_style layer to 1")
	style_pills.segment(&"sculpted_iconic").pressed.emit()
	assert_eq(
		String(creator.recipe.face_style), "sculpted_iconic", "Face Style pill selects Iconic"
	)
	var st_ico: Vector4 = pbody_cel.get_instance_shader_parameter(&"face_state")
	assert_eq(int(round(st_ico.w)) / 32, 2, "creator preview updates face_style layer to 2")
	style_pills.segment(&"minimal_mini").pressed.emit()
	assert_eq(
		String(creator.recipe.face_style), "minimal_mini", "Face Style pill returns to Minimalist"
	)
	creator.pick_garment("hair", "hair_box_braids")
	assert_eq(String(creator.recipe.garments.hair), "hair_box_braids")
	creator.pick_prop("head_feature", "horns_tiefling_swept")
	assert_eq(String(creator.recipe.props.head_feature), "horns_tiefling_swept")
	creator.pick_face_accessory("glasses_square")
	assert_eq(String(creator.recipe.props.face_accessory), "glasses_square")
	creator.pick_prop("ear_accessory", "aid_hearing_aids")
	assert_eq(String(creator.recipe.props.ear_accessory), "aid_hearing_aids")
	assert_eq(
		String(creator.recipe.props.face_accessory),
		"glasses_square",
		"glasses and hearing aids combine simultaneously"
	)
	var fm_tiles := creator.get("face_mark_tiles") as TileRow
	assert_true(fm_tiles.has_tile(&"vitiligo_face"), "Face Marks exposes vitiligo_face")
	assert_true(fm_tiles.has_tile(&"laugh_lines_age"), "Face Marks exposes laugh_lines_age")
	creator.pick_face_mark("warpaint_arcane")
	assert_eq(String(creator.recipe.face_mark), "warpaint_arcane")

	# Clothing tab supports World & Folk sub-filter + unified Headgear mutual exclusion.
	creator.select_tab(&"wardrobe")
	var cloth_pills := creator.get("clothing_filter_pills") as SegmentPills
	assert_not_null(cloth_pills, "Clothing tab has sub-filter pills")
	assert_not_null(
		cloth_pills.segment(&"world_folk"), "Clothing filter includes World & Folk pill"
	)
	cloth_pills.segment(&"world_folk").pressed.emit()
	var torso_tiles := (creator.get("wardrobe_rows") as Dictionary)["torso"] as TileRow
	var head_tiles := creator.get("headgear_tiles") as TileRow
	assert_true(_tile_visible(torso_tiles, "torso_kaftan"), "World & Folk shows torso_kaftan")
	assert_true(_tile_visible(torso_tiles, "torso_kimono"), "World & Folk shows torso_kimono")
	assert_true(_tile_visible(head_tiles, "head_hijab"), "World & Folk shows head_hijab")
	assert_true(_tile_visible(head_tiles, "hat_kippah"), "World & Folk shows hat_kippah")
	assert_true(_tile_visible(head_tiles, "hat_kufi"), "World & Folk shows hat_kufi")
	assert_false(_tile_visible(torso_tiles, "flightsuit_scifi"), "World & Folk hides flightsuit")
	cloth_pills.segment(&"all").pressed.emit()
	creator.pick_headgear("head_hijab")
	assert_eq(String(creator.recipe.garments.head), "head_hijab")
	creator.pick_headgear("helm_open_sallet")
	assert_eq(String(creator.recipe.props.head), "helm_open_sallet")
	assert_false(
		(creator.recipe.garments as Dictionary).has("head"),
		"picking rigid helm clears skinned garments.head"
	)
	creator.pick_headgear("")
	assert_false((creator.recipe.props as Dictionary).has("head"), "optional headgear clears")

	# Gear tab supports Mobility & Aids pill, 2H off-hand lock/badge, & rear-3/4 Back Items orbit.
	creator.select_tab(&"gear")
	var gear_pills := creator.get("gear_filter_pills") as SegmentPills
	assert_not_null(gear_pills, "Gear tab has sub-filter pills")
	assert_not_null(gear_pills.segment(&"mobility_aids"), "Gear filter includes Mobility & Aids")
	gear_pills.segment(&"mobility_aids").pressed.emit()
	var main_tiles := (creator.get("prop_rows") as Dictionary)["weapon_main"] as TileRow
	var body_aid_tiles := (creator.get("prop_rows") as Dictionary)["aid_body"] as TileRow
	var crutch_r_tiles := (creator.get("prop_rows") as Dictionary)["aid_crutch_r"] as TileRow
	var crutch_l_tiles := (creator.get("prop_rows") as Dictionary)["aid_crutch_l"] as TileRow
	var chair_tiles := (creator.get("prop_rows") as Dictionary)["mobility_chair"] as TileRow
	assert_not_null(chair_tiles, "Gear tab exposes Mobility Chair TileRow")
	for cid in ["chair_wood_iron", "chair_clockwork_brass", "chair_all_terrain"]:
		assert_true(_tile_visible(chair_tiles, cid), "Mobility & Aids shows wheelchair %s" % cid)
	assert_true(_tile_visible(main_tiles, "aid_walking_cane"), "Mobility & Aids shows walking cane")
	assert_true(_tile_visible(body_aid_tiles, "aid_insulin_pump"), "Mobility & Aids shows pump")
	assert_true(
		_tile_visible(crutch_r_tiles, "aid_forearm_crutch_r"), "Mobility & Aids shows R crutch"
	)
	assert_true(
		_tile_visible(crutch_l_tiles, "aid_forearm_crutch_l"), "Mobility & Aids shows L crutch"
	)
	var wrows := creator.get("wardrobe_rows") as Dictionary
	for pcheck in [
		["prosthetic_arm_r", "prosthetic_arm_clockwork_r", "prosthetic_arm_hook_r"],
		["prosthetic_arm_l", "prosthetic_arm_bionic_l", "prosthetic_arm_steel_l"],
		["prosthetic_leg_r", "prosthetic_leg_peg_r", "prosthetic_leg_clockwork_r"],
		["prosthetic_leg_l", "prosthetic_leg_blade_l", "prosthetic_leg_steel_l"],
	]:
		var psid := String(pcheck[0])
		assert_true(wrows.has(psid), "Gear tab registers %s picker" % psid)
		var ptiles := wrows[psid] as TileRow
		assert_true(
			_tile_visible(ptiles, String(pcheck[1])), "Mobility & Aids shows %s" % String(pcheck[1])
		)
		assert_true(
			_tile_visible(ptiles, String(pcheck[2])), "Mobility & Aids shows %s" % String(pcheck[2])
		)
	assert_false(_tile_visible(main_tiles, "sword_longsword"), "Mobility & Aids hides sword")
	gear_pills.segment(&"all").pressed.emit()
	assert_true(
		_tile_visible(chair_tiles, "chair_wood_iron"),
		"All filter shows chair_wood_iron in Mobility Chair picker"
	)
	assert_true(
		_tile_visible(wrows["prosthetic_arm_r"] as TileRow, "prosthetic_arm_clockwork_r"),
		"All filter shows prosthetic_arm_clockwork_r"
	)
	# Live Creator wheelchair toggle ON -> Tab 7 Stance auto-map -> OFF restores standing cleanly.
	creator.pick_archetype("paladin")
	assert_false(creator.preview.view.is_seated(), "standing paladin starts unseated")
	assert_eq(String(creator.recipe.stance), "pose_heroic")
	creator.pick_prop("mobility_chair", "chair_all_terrain")
	assert_eq(String(creator.recipe.props.mobility_chair), "chair_all_terrain")
	assert_true(creator.preview.view.is_seated(), "picking chair immediately seats live preview")
	assert_gte(
		creator.preview.view.assembler.skeleton.find_bone("wheel_l"),
		0,
		"live Creator injects wheel_l axle bone"
	)
	assert_gte(
		creator.preview.view.assembler.skeleton.find_bone("wheel_r"),
		0,
		"live Creator injects wheel_r axle bone"
	)
	assert_eq(
		String(creator.recipe.stance), "pose_heroic", "equipping wheelchair preserves chosen stance"
	)
	creator.select_tab(&"stance")
	assert_true(
		(creator.get("seated_stance_note") as Label).visible,
		"Tab 7 Stance shows seated auto-map note when Mobility Chair is equipped"
	)
	for st_id in ["cast_spell", "wave", "battlewait01", "pose_heroic"]:
		creator.pick_stance(st_id)
		assert_eq(String(creator.recipe.stance), st_id, "seated stance %s remains valid" % st_id)
		assert_true(creator.preview.view.is_seated(), "preview stays seated on stance %s" % st_id)
	creator.pick_prop("mobility_chair", "")
	assert_false(
		(creator.recipe.props as Dictionary).has("mobility_chair"),
		"clearing mobility_chair removes slot from recipe"
	)
	assert_false(creator.preview.view.is_seated(), "clearing chair stands live preview back up")
	assert_false(
		(creator.get("seated_stance_note") as Label).visible,
		"clearing chair hides Tab 7 seated auto-map note"
	)
	assert_eq(
		String(creator.recipe.stance),
		"pose_heroic",
		"clearing wheelchair preserves chosen stance without invalidation"
	)
	# Live Creator preview updates both UV0 body cutout AND unilateral boot/trouser culling on
	# equip and restores full bilateral boots/trousers immediately on clear.
	creator.pick_archetype("paladin")
	var live_asm: CharacterAssembler = creator.preview.view.assembler
	var boot_tris_before: int = (
		live_asm.get_equipped_meshes("feet")[0].mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size()
		/ 3
	)
	creator.pick_garment("prosthetic_leg_l", "prosthetic_leg_blade_l")
	assert_eq(String(creator.recipe.garments.prosthetic_leg_l), "prosthetic_leg_blade_l")
	assert_true(
		live_asm.mask_compositor._active_mask_paths.has("prosthetic_leg_blade_l"),
		"live Creator applies prosthetic UV0 body cutout mask immediately"
	)
	var boot_tris_culled: int = (
		live_asm.get_equipped_meshes("feet")[0].mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size()
		/ 3
	)
	assert_lt(
		boot_tris_culled,
		boot_tris_before,
		"live Creator culls left boot immediately when prosthetic_leg_blade_l is picked"
	)
	creator.pick_garment("prosthetic_leg_l", "")
	assert_false(
		(creator.recipe.garments as Dictionary).has("prosthetic_leg_l"),
		"clearing prosthetic_leg_l removes slot from recipe"
	)
	assert_false(
		live_asm.mask_compositor._active_mask_paths.has("prosthetic_leg_blade_l"),
		"clearing prosthetic removes its UV0 body cutout mask immediately"
	)
	var boot_tris_restored: int = (
		live_asm.get_equipped_meshes("feet")[0].mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size()
		/ 3
	)
	assert_eq(
		boot_tris_restored,
		boot_tris_before,
		"clearing prosthetic restores bilateral boots immediately"
	)
	var back_tiles := (creator.get("prop_rows") as Dictionary)["back_item"] as TileRow
	assert_true(back_tiles.has_tile(&"pack_baby_carrier"), "Back & Packs exposes pack_baby_carrier")
	creator.pick_prop("weapon_main", "sword_greatsword")
	assert_true(
		(creator.get("offhand_badge") as Label).visible, "2H weapon shows Off-Hand disabled badge"
	)
	creator.pick_prop("weapon_main", "sword_longsword")
	assert_false(
		(creator.get("offhand_badge") as Label).visible, "1H weapon re-enables Off-Hand tiles"
	)
	creator.pick_prop("weapon_offhand", "shield_heater_knight")
	assert_eq(String(creator.recipe.props.weapon_offhand), "shield_heater_knight")
	creator.pick_prop("back_item", "wings_angelic")
	assert_eq(String(creator.recipe.props.back_item), "wings_angelic")
	assert_true(
		bool(creator.preview.get("rear_view")),
		"picking a Back & Packs item triggers rear-3/4 camera orbit"
	)

	# Colors tab exposes all 9 semantic color rows + Face Mark tint (10 total).
	creator.select_tab(&"colors")
	assert_eq(
		(creator.get("color_swatch_rows") as Dictionary).size(),
		10,
		"all 9 semantic color rows + Face Mark tint built"
	)
	creator.pick_color("primary", "#9c4338")
	assert_eq(String(creator.recipe.colors.primary), "#9c4338")
	creator.pick_color("wood", "#9a6638")
	assert_eq(String(creator.recipe.colors.wood), "#9a6638")

	creator.select_tab(&"stance")
	creator.pick_stance("victory")
	assert_eq(String(creator.recipe.stance), "victory")
	assert_false(creator.preview.portrait_mode, "picking Stance returns to Full Body")

	for style_id in ["stone", "wood", "brass"]:
		creator.pick_base_style(style_id)
		assert_eq(String(creator.recipe.base_style), style_id)
		assert_true(creator.preview.view.has_base_disc(), "%s attaches plinth disc" % style_id)
		assert_false(
			creator.preview.view.has_contact_shadow(), "%s hides contact shadow" % style_id
		)
		assert_almost_eq(
			creator.preview.view.assembler.position.y,
			CharacterCreatorRecipe.BASE_HEIGHT_M,
			0.0001,
			"%s raises soles onto plinth top" % style_id
		)
	creator.pick_base_style("none")
	assert_eq(String(creator.recipe.base_style), "none")
	assert_false(creator.preview.view.has_base_disc(), "none removes plinth disc")
	assert_true(creator.preview.view.has_contact_shadow(), "none restores contact shadow")
	assert_almost_eq(creator.preview.view.assembler.position.y, 0.0, 0.0001)

	# Board Mood switcher drives preview mood + ambient & matte gouache overrides cleanly.
	var moods_mod: Variant = load("res://utils/mpfb2_preview_moods.gd")
	for mood_id: StringName in [&"summer", &"dusk", &"tavern"]:
		creator.set_mood(mood_id)
		assert_eq(creator.preview.current_mood, mood_id)
		var expected_c: Color = moods_mod.ambient_override_color(mood_id)
		var actual_v: Vector4 = creator.preview.view.get_ambient_override()
		assert_almost_eq(actual_v.x, expected_c.r, 0.001, "%s ambient r" % mood_id)
		assert_almost_eq(actual_v.y, expected_c.g, 0.001, "%s ambient g" % mood_id)
		assert_almost_eq(actual_v.z, expected_c.b, 0.001, "%s ambient b" % mood_id)
		assert_almost_eq(actual_v.w, 1.0, 0.001, "%s ambient weight" % mood_id)
		var expected_mp: Dictionary = moods_mod.gouache_mood_params(mood_id)
		var actual_mp: Dictionary = creator.preview.view.get_mood_override()
		assert_eq(actual_mp["shade_tint"], expected_mp["shade_tint"], "%s shade tint" % mood_id)
		assert_eq(actual_mp["lit_tint"], expected_mp["lit_tint"], "%s lit tint" % mood_id)
		assert_almost_eq(
			float(actual_mp["shade_floor"]),
			float(expected_mp["shade_floor"]),
			0.001,
			"%s shade floor" % mood_id
		)

	# Surprise me keeps valid format-2 recipe & immutable locked defaults on the live rig.
	creator.surprise()
	assert_true(CharacterCreatorRecipe.is_mpfb2_recipe(creator.recipe))
	_assert_locked_defaults(creator.recipe, "surprise recipe")
	var live_morphs: Dictionary = (
		creator.preview.view.assembler.morph_controller.get_all_morph_weights()
	)
	for locked_id in CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS.keys():
		assert_almost_eq(
			float(live_morphs.get(locked_id, -1.0)),
			float(CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS[locked_id]),
			0.0001,
			"live rig keeps locked %s after surprise" % locked_id
		)
	creator.cancel()


# --- Save, Token Edit/Cancel & AvatarRoster Dispatch ------------------------------------------


func test_save_emits_valid_mpfb2_recipe_and_token_cancel_restores_original() -> void:
	# Library save emits format-2 mpfb2 recipe.
	var lib_creator: Node = _creator_script.open_for_library(_scene)
	watch_signals(lib_creator)
	lib_creator.pick_archetype("woodland_ranger")
	lib_creator.name_input.text = "Rowan"
	lib_creator.confirm()
	assert_signal_emit_count(lib_creator, "create_confirmed", 1)
	assert_signal_emit_count(lib_creator, "library_saved", 1)
	var saved_list := AvatarLibrary.list()
	assert_eq(saved_list.size(), 1)
	assert_eq(String(saved_list[0].name), "Rowan")
	assert_eq(int(saved_list[0].recipe.format), CharacterCreatorRecipe.FORMAT)
	assert_eq(String(saved_list[0].recipe.engine), CharacterCreatorRecipe.ENGINE)

	# Editing a placed token previews live and restores exact original on cancel.
	var orig := CharacterCreatorRecipe.from_archetype("paladin")
	var token := AvatarTokenFactory.create(orig, "Roland")
	_scene.add_child(token)
	var edit_creator: Node = _creator_script.open_for_token(_scene, token)
	edit_creator.pick_archetype("stout_dwarf")
	assert_eq(String(token.avatar_recipe.archetype), "stout_dwarf", "live preview on board token")
	edit_creator.cancel()
	assert_eq(token.avatar_recipe, orig, "cancel restores original recipe on placed token")

	# Confirming an edit emits edit_confirmed with original & edited recipes.
	var edit2: Node = _creator_script.open_for_token(_scene, token)
	watch_signals(edit2)
	edit2.pick_base_style("brass")
	edit2.name_input.text = "Sir Roland"
	edit2.confirm()
	assert_signal_emit_count(edit2, "edit_confirmed", 1)
	var params: Array = get_signal_parameters(edit2, "edit_confirmed")
	assert_same(params[0], token)
	assert_eq(params[1], orig)
	assert_eq(String(params[2].base_style), "brass")
	assert_eq(String(params[4]), "Sir Roland")


func test_avatar_roster_dispatches_mpfb2_and_legacy_cards_cleanly() -> void:
	var legacy_entry := AvatarLibrary.save("Plum", LEGACY_RECIPE)
	var mpfb2_entry := AvatarLibrary.save("Lyra", CharacterCreatorRecipe.from_archetype("archmage"))
	var roster := AvatarRoster.open(_scene)

	var made := roster.make()
	assert_eq(
		(made.get_script() as Script).resource_path,
		CREATOR_PATH,
		"Make an avatar opens MPFB2 creator"
	)
	made.cancel()

	var edited_mpfb2 := roster.edit(mpfb2_entry)
	assert_eq(
		(edited_mpfb2.get_script() as Script).resource_path,
		CREATOR_PATH,
		"clicking mpfb2 library card opens MPFB2 creator"
	)
	edited_mpfb2.cancel()

	var edited_legacy := roster.edit(legacy_entry)
	assert_true(
		edited_legacy is AvatarBuilder,
		"clicking legacy format-1 card still opens legacy AvatarBuilder"
	)
	edited_legacy.cancel()
	roster.close()


# --- 1280x720 & 1920x1080 fit + ShadowGutter audit across all 7 tabs --------------------------


func test_all_seven_tabs_fit_1280x720_and_1920x1080_with_zero_shadow_violations() -> void:
	for canvas in [CANVAS_720, CANVAS_1080]:
		var host := SubViewport.new()
		host.size = Vector2i(canvas)
		host.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_scene.add_child(host)

		var creator: Node = _creator_script.open_for_new(host)
		for tab_spec in creator.TABS:
			var tab_id: StringName = tab_spec[0]
			creator.select_tab(tab_id)
			await wait_process_frames(2)
			for tween in get_tree().get_processed_tweens():
				tween.custom_step(SETTLE_S)
			await wait_process_frames(3)

			var outside := PackedStringArray()
			_walk_bounds(host, host, Rect2(Vector2.ZERO, canvas).grow(SLACK_PX), outside)
			assert_eq(
				outside.size(), 0, "tab %s fits %s: %s" % [tab_id, canvas, "; ".join(outside)]
			)

			var shadow_issues := ShadowGutter.violations(creator)
			assert_eq(
				shadow_issues.size(),
				0,
				(
					"tab %s on %s has no ShadowGutter clips: %s"
					% [tab_id, canvas, "\n".join(shadow_issues)]
				)
			)

			# Also ensure no SegmentPills row overflows its ScrollContainer width horizontally!
			for pills_v in creator.find_children("*", "HBoxContainer", true, false):
				var pills := pills_v as Control
				if not (pills is SegmentPills) or not pills.is_visible_in_tree():
					continue
				var clip_ancestor := pills.get_parent()
				while clip_ancestor != null and not (clip_ancestor is ScrollContainer):
					clip_ancestor = clip_ancestor.get_parent()
				if clip_ancestor is ScrollContainer:
					var sc := clip_ancestor as ScrollContainer
					var pr := pills.get_global_rect()
					var sr := sc.get_global_rect()
					assert_lte(
						pr.end.x,
						sr.end.x + SLACK_PX,
						(
							"SegmentPills %s on tab %s fits %s without horizontal clip (%.1f <= %.1f)"
							% [pills.name, tab_id, canvas, pr.end.x, sr.end.x]
						)
					)

		for rect in host.find_children("ColorRect", "ColorRect", true, false):
			UIManager.unregister_overlay(rect as Control)
		host.free()


static func _tile_visible(row: TileRow, tile_id: String) -> bool:
	var btn := row.get_node_or_null(tile_id) as Control
	return btn != null and btn.visible


func _walk_bounds(root: Node, node: Node, canvas: Rect2, outside: PackedStringArray) -> void:
	if node is Window:
		return
	if node is Control:
		var ctrl := node as Control
		if not ctrl.is_visible_in_tree():
			return
		var rect := ctrl.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, ctrl.size)
		if rect.size.x > 0.0 and rect.size.y > 0.0 and not canvas.encloses(rect):
			outside.append("%s at %s" % [root.get_path_to(ctrl), str(rect)])
		if ctrl is ScrollContainer:
			return
	for child in node.get_children():
		_walk_bounds(root, child, canvas, outside)
