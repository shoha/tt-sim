extends GutTest

## The token ghost (scenes/board_token/token_ghost.gd): Architecture E (A2 2-pass stencil union
## outline, 1 shared ShaderMaterial via instance uniforms, occlusion-gated activation, 16-slot
## occluded budget, Low-tier / overflow Option D fallback, rules for hidden/submerged tokens,
## and the saved setting).

const SETTINGS_SCENE := preload("res://scenes/ui/settings_menu.tscn")
const TEMP_PATH := "user://test_token_ghost_settings.cfg"

var _was_enabled := true
var _was_low_tier := false


func before_each() -> void:
	_was_enabled = TokenGhost.enabled
	_was_low_tier = TokenGhost.low_tier
	TokenGhost.enabled = true
	TokenGhost.low_tier = false
	TokenGhost.reset_budget_state()


func after_each() -> void:
	TokenGhost.enabled = _was_enabled
	TokenGhost.low_tier = _was_low_tier
	TokenGhost.reset_budget_state()
	if FileAccess.file_exists(TEMP_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEMP_PATH))


func _token(parts: Array[MeshInstance3D]) -> BoardToken:
	var token := BoardToken.new()
	token._factory_created = true
	var body := RigidBody3D.new()
	token.add_child(body)
	token.rigid_body = body
	for part in parts:
		body.add_child(part)
	add_child_autofree(token)
	return token


func _avatar_part(palette: Texture2D) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = BoxMesh.new()
	var mat := ShaderMaterial.new()
	mat.set_shader_parameter("palette", palette)
	part.material_override = mat
	return part


func _pack_part(color: Color) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = BoxMesh.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	part.material_override = mat
	return part


func _palette() -> ImageTexture:
	return ImageTexture.create_from_image(Image.create(8, 8, false, Image.FORMAT_RGBA8))


func _add_occluder_wall(pos: Vector3, wall_size: Vector3) -> StaticBody3D:
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = wall_size
	col.shape = box
	wall.add_child(col)
	wall.position = pos
	add_child_autofree(wall)
	return wall


# --- A2 shader contract & stencil constants ----------------------------------------------


func test_the_stroke_constants_describe_an_outline() -> void:
	assert_between(TokenGhost.LINE_PX + TokenGhost.INNER_PX, 1.5, 4.5, "line width")
	assert_gt(TokenGhost.INNER_PX, 0.0)
	assert_false(TokenGhost.SHADER.code.contains("fill_alpha"), "the shader has no fill")


func test_the_a2_shaders_use_stencil_union_without_depth_writes_or_depth_texture() -> void:
	for uniform_name in [
		"ghost_line_color",
		"ghost_line_inner",
		"line_px",
		"inner_px",
		"line_alpha",
	]:
		assert_true(
			TokenGhost.SHADER.code.contains(" %s" % uniform_name), "uniform %s" % uniform_name
		)
	assert_true(
		TokenGhost.SHADER.code.contains("depth_test_inverted"), "Pass 2 uses depth_test_inverted"
	)
	assert_true(TokenGhost.SHADER.code.contains("depth_draw_never"), "Pass 2 never writes depth")
	assert_false(
		TokenGhost.SHADER.code.contains("hint_depth_texture"),
		"Pass 2 drops hint_depth_texture copy"
	)
	assert_false(TokenGhost.SHADER.code.contains("DEPTH"), "Pass 2 never writes DEPTH")
	assert_true(
		TokenGhost.MASK_SHADER.code.contains("depth_test_disabled"),
		"Pass 1 masks un-extruded union with depth_test_disabled"
	)
	assert_true(
		TokenGhost.MASK_SHADER.code.contains("depth_draw_never"),
		"Pass 1 preserves Early-Z / TBDR HSR with depth_draw_never"
	)
	assert_false(TokenGhost.MASK_SHADER.code.contains("DEPTH"), "Pass 1 never writes DEPTH")


func test_the_ground_and_the_ground_cover_mark_the_pixels_the_line_skips() -> void:
	var mark := "stencil_mode write, compare_always, %d;" % TokenGhost.GROUND_STENCIL
	for path in TokenGhost.GROUND_STENCIL_WRITERS:
		var code := FileAccess.get_file_as_string(path)
		assert_eq(code.count(mark), 1, "%s writes the mark once" % path)
	assert_true(
		TokenGhost.MASK_SHADER.code.contains(mark),
		"Pass 1 writes GROUND_STENCIL to mask the union silhouette"
	)
	var read_write := "stencil_mode read, write, compare_not_equal, %d;" % TokenGhost.GROUND_STENCIL
	assert_true(
		TokenGhost.SHADER.code.contains(read_write),
		"Pass 2 skips marked ground & Pass 1 silhouette pixels with zero overdraw"
	)


# --- dressing & shared material ----------------------------------------------------------


func test_an_avatar_part_is_dressed_with_the_shared_a2_material() -> void:
	var palette := _palette()
	var part := _avatar_part(palette)
	var token := _token([part])
	TokenGhost.dress(token)
	var ghost := TokenGhost.overlay_of(part)
	assert_not_null(ghost)
	assert_same(ghost, TokenGhost.shared_material(), "all tokens share one ShaderMaterial")
	assert_eq(ghost.shader, TokenGhost.SHADER)
	assert_eq(ghost.render_priority, TokenGhost.RENDER_PRIORITY)
	assert_same(TokenGhost.source_of(part), palette, "source_of resolves AvatarKit palette")
	assert_eq(ghost.get_shader_parameter("line_px"), TokenGhost.LINE_PX)


func test_a_pack_part_is_dressed_from_its_material() -> void:
	var part := _pack_part(Color(0.75, 0.2, 0.15))
	var token := _token([part])
	TokenGhost.dress(token)
	var ghost := TokenGhost.overlay_of(part)
	assert_not_null(ghost)
	assert_same(ghost, TokenGhost.shared_material())
	assert_same(TokenGhost.source_of(part), part.material_override)


func test_dressing_twice_and_across_tokens_reuses_one_shared_overlay_material() -> void:
	var part_a := _avatar_part(_palette())
	var part_b := _pack_part(Color.BLUE)
	var tok_a := _token([part_a])
	var tok_b := _token([part_b])
	TokenGhost.dress(tok_a)
	TokenGhost.dress(tok_b)
	var first := TokenGhost.overlay_of(part_a)
	TokenGhost.dress(tok_a)
	assert_same(TokenGhost.overlay_of(part_a), first)
	assert_same(TokenGhost.overlay_of(part_b), first, "one shared ShaderMaterial across tokens")


# --- body_bounds -------------------------------------------------------------------------


func _offset_part(offset: Vector3, size: Vector3) -> MeshInstance3D:
	var part := _pack_part(Color.RED)
	(part.mesh as BoxMesh).size = size
	part.position = offset
	return part


func test_the_bounds_are_the_cylinder_round_every_part_in_the_bodys_frame() -> void:
	var a := _offset_part(Vector3(-1, 0.5, 0), Vector3(1, 1, 1))
	var b := _offset_part(Vector3(1, 1.5, 0), Vector3(1, 1, 1))
	var token := _token([a, b])
	token.rigid_body.position = Vector3(5, 0, 3)
	token.rigid_body.rotation.y = 1.0
	var bounds := TokenGhost.body_bounds(token.rigid_body, TokenGhost.meshes_of(token.rigid_body))
	assert_almost_eq(bounds.center as Vector3, Vector3(0, 1.0, 0), Vector3.ONE * 0.001)
	assert_almost_eq(bounds.half_height as float, 1.0, 0.001, "y from 0 to 2")
	assert_almost_eq(bounds.radius as float, sqrt(1.5 * 1.5 + 0.5 * 0.5), 0.001)


func test_new_colors_update_instance_stroke_without_allocating_a_new_material() -> void:
	var part := _pack_part(Color(0.9, 0.1, 0.1))
	var token := _token([part])
	TokenGhost.dress(token)
	var first := TokenGhost.overlay_of(part)
	var red_inner: Color = part.get_instance_shader_parameter(TokenGhost.PARAM_LINE_INNER)
	(part.material_override as StandardMaterial3D).albedo_color = Color(0.1, 0.2, 0.9)
	TokenColors._colors.clear()
	TokenColors._vivid.clear()
	TokenGhost.dress(token)
	assert_same(TokenGhost.overlay_of(part), first, "keeps shared ShaderMaterial")
	var blue_inner: Color = part.get_instance_shader_parameter(TokenGhost.PARAM_LINE_INNER)
	assert_gt(absf(blue_inner.h - red_inner.h), 0.2, "updated instance stroke hue")


func test_a_part_of_someone_elses_overlay_is_left_alone() -> void:
	var part := _pack_part(Color.RED)
	var own := ShaderMaterial.new()
	part.material_overlay = own
	_token([part])
	TokenGhost.set_enabled(false, get_tree())
	assert_same(part.material_overlay, own, "only our own overlays are stripped")
	assert_null(TokenGhost.overlay_of(part))


func test_the_glow_the_marker_proxies_and_a_placeholder_are_not_dressed() -> void:
	var glow := SelectionGlowRenderer.new()
	var marker := SubmergedMarker.new()
	var placeholder := Node3D.new()
	placeholder.name = "PlaceholderModel"
	var holder := _pack_part(Color.BLUE)
	placeholder.add_child(holder)
	var shadow_proxy := _pack_part(Color.GRAY)
	shadow_proxy.name = "ShadowProxy"
	var ghost_proxy := _pack_part(Color.GRAY)
	ghost_proxy.name = "GhostProxy"
	var body := RigidBody3D.new()
	body.add_child(glow)
	body.add_child(marker)
	body.add_child(placeholder)
	body.add_child(shadow_proxy)
	body.add_child(ghost_proxy)
	var found := TokenGhost.meshes_of(body)
	assert_does_not_have(found, holder)
	assert_does_not_have(found, shadow_proxy)
	assert_does_not_have(found, ghost_proxy)
	body.free()


# --- rules -------------------------------------------------------------------------------


func test_turning_the_setting_off_strips_and_on_dresses_every_token() -> void:
	var part := _pack_part(Color.RED)
	var token := _token([part])
	TokenGhost.dress(token)
	assert_not_null(TokenGhost.overlay_of(part))
	TokenGhost.set_enabled(false, get_tree())
	assert_null(TokenGhost.overlay_of(part), "off strips the overlay")
	assert_false(TokenGhost.enabled)
	TokenGhost.set_enabled(true, get_tree())
	assert_not_null(TokenGhost.overlay_of(part), "on dresses the token again")


func test_a_token_made_while_the_setting_is_off_is_not_dressed() -> void:
	TokenGhost.enabled = false
	var part := _pack_part(Color.RED)
	var token := _token([part])
	TokenGhost.dress(token)
	assert_null(TokenGhost.overlay_of(part))


func test_a_token_hidden_from_players_has_no_ghost_until_shown() -> void:
	var part := _pack_part(Color.RED)
	var token := _token([part])
	TokenGhost.dress(token)
	token.is_visible_to_players = false
	TokenGhost.dress(token)
	assert_null(TokenGhost.overlay_of(part), "hidden: no ghost")
	token.is_visible_to_players = true
	TokenGhost.dress(token)
	assert_not_null(TokenGhost.overlay_of(part), "shown again: the ghost returns")


func test_a_trimmed_token_has_no_ghost() -> void:
	var part := _pack_part(Color.RED)
	var token := _token([part])
	token.set_meta(TokenGhost.TRIMMED_META, true)
	TokenGhost.dress(token)
	assert_null(TokenGhost.overlay_of(part))


func test_the_line_is_gold_and_wider_while_highlighted() -> void:
	var part := _pack_part(Color.RED)
	var token := _token([part])
	TokenGhost.dress(token)
	var plain_inner: Color = part.get_instance_shader_parameter(TokenGhost.PARAM_LINE_INNER)
	var plain_line: Color = part.get_instance_shader_parameter(TokenGhost.PARAM_LINE_COLOR)
	assert_gt(absf(plain_inner.h - TokenGhost.SELECTED_RIM.h), 0.1, "red, not gold")
	assert_almost_eq(plain_line.a, 1.0, 0.001, "normal width_scale == 1.0")
	token.add_highlight()
	var gold: Color = part.get_instance_shader_parameter(TokenGhost.PARAM_LINE_INNER)
	var gold_line: Color = part.get_instance_shader_parameter(TokenGhost.PARAM_LINE_COLOR)
	assert_almost_eq(gold.h, TokenGhost.SELECTED_RIM.h, 0.02)
	assert_almost_eq(
		gold_line.a, TokenGhost.SELECTED_WIDTH, 0.001, "a selected line carries SELECTED_WIDTH"
	)
	token.remove_highlight()
	assert_eq(part.get_instance_shader_parameter(TokenGhost.PARAM_LINE_INNER), plain_inner)
	assert_eq(part.get_instance_shader_parameter(TokenGhost.PARAM_LINE_COLOR), plain_line)


func test_a_token_dressed_while_highlighted_starts_gold() -> void:
	var part := _pack_part(Color.RED)
	var token := _token([part])
	token.is_highlighted = true
	TokenGhost.dress(token)
	var inner: Color = part.get_instance_shader_parameter(TokenGhost.PARAM_LINE_INNER)
	assert_almost_eq(inner.h, TokenGhost.SELECTED_RIM.h, 0.02)


# --- the line's color (the token's own most vivid color) ----------------------------------


func test_the_line_takes_the_hue_of_the_tokens_most_vivid_color() -> void:
	var part := _pack_part(Color(0.1, 0.2, 0.8))
	var token := _token([part])
	TokenGhost.dress(token)
	var line: Color = part.get_instance_shader_parameter(TokenGhost.PARAM_LINE_COLOR)
	var inner: Color = part.get_instance_shader_parameter(TokenGhost.PARAM_LINE_INNER)
	assert_almost_eq(line.h, Color(0.1, 0.2, 0.8).h, 0.02, "the token's blue outside")
	assert_almost_eq(inner.h, Color(0.1, 0.2, 0.8).h, 0.02, "and inside")
	assert_gte(inner.v, 0.92, "bright enough to read")


func test_every_part_of_a_token_shares_one_line_color() -> void:
	var red := _pack_part(Color(0.9, 0.1, 0.1))
	var gray := _pack_part(Color(0.5, 0.5, 0.5))
	var token := _token([red, gray])
	TokenGhost.dress(token)
	assert_eq(
		red.get_instance_shader_parameter(TokenGhost.PARAM_LINE_COLOR),
		gray.get_instance_shader_parameter(TokenGhost.PARAM_LINE_COLOR),
		"the vivid red stands for the whole token"
	)


func test_a_double_stroke_is_a_dark_outer_line_over_a_light_inner_one() -> void:
	var colors := TokenGhost.stroke_colors(Color(0.2, 0.7, 0.3), false)
	assert_lt((colors.line as Color).v, 0.4, "the outer line is dark")
	assert_gt((colors.inner as Color).v, 0.9, "the inner line is light")
	assert_gt((colors.inner as Color).s, 0.0)
	var gold := TokenGhost.stroke_colors(Color(0.2, 0.7, 0.3), true)
	assert_almost_eq((gold.inner as Color).h, TokenGhost.SELECTED_RIM.h, 0.02, "gold stays gold")


func test_the_line_avoids_the_leaf_green_when_the_token_has_another_vivid_color() -> void:
	var green := Color(0.1, 0.95, 0.1)
	var colors := PackedColorArray([green, Color(0.9, 0.25, 0.5)])
	var plain := TokenColors.vivid(colors)
	var line := TokenColors.vivid(colors, true)
	assert_almost_eq(plain.h, green.h, 0.02, "the pin keeps the green")
	assert_almost_eq(line.h, Color(0.9, 0.25, 0.5).h, 0.02, "the line takes the pink")
	var only_green := TokenColors.vivid(PackedColorArray([green]), true)
	assert_almost_eq(only_green.h, green.h, 0.02, "a green token stays green")


func test_a_gray_token_keeps_a_gray_line() -> void:
	var line := TokenGhost.readable(Color(0.5, 0.5, 0.5))
	assert_lt(line.s, 0.15)
	assert_gte(line.v, 0.92)


func test_the_overlay_is_a_double_stroke() -> void:
	var part := _pack_part(Color.RED)
	var token := _token([part])
	TokenGhost.dress(token)
	var ghost := TokenGhost.overlay_of(part)
	assert_eq(ghost.get_shader_parameter("inner_px"), TokenGhost.INNER_PX)
	assert_eq(ghost.get_shader_parameter("line_px"), TokenGhost.LINE_PX)


# --- the mask pass (one line round the union of the meshes) -------------------------------------


func test_every_overlay_carries_the_shared_mask_pass_drawn_before_it() -> void:
	var a := _pack_part(Color.RED)
	var b := _pack_part(Color.BLUE)
	var token := _token([a, b])
	TokenGhost.dress(token)
	var first := TokenGhost.overlay_of(a)
	var second := TokenGhost.overlay_of(b)
	assert_same(first, second, "one shared line pass material for every mesh")
	assert_not_null(first.next_pass, "the mask pass")
	assert_same(first.next_pass, TokenGhost.mask_material())
	assert_lt(
		(first.next_pass as Material).render_priority, first.render_priority, "the mask comes first"
	)
	assert_eq((first.next_pass as ShaderMaterial).shader, TokenGhost.MASK_SHADER)


# --- occlusion-gated activation, draw-call budget & Option D fallback --------------------


func test_the_budget_keeps_the_highlighted_then_the_nearest() -> void:
	var candidates: Array[Dictionary] = [
		{"id": 1, "highlighted": false, "distance": 10.0},
		{"id": 2, "highlighted": false, "distance": 500.0},
		{"id": 3, "highlighted": true, "distance": 900.0},
		{"id": 4, "highlighted": false, "distance": 20.0},
	]
	var kept := TokenGhost.allowed(candidates, 2)
	assert_eq(kept.keys().size(), 2)
	assert_true(kept.has(3), "the highlighted token always stays")
	assert_true(kept.has(1), "then the nearest the screen center")
	assert_eq(TokenGhost.allowed(candidates, 10).keys().size(), 4, "within budget: all stay")


func test_open_field_tokens_get_zero_ghosts_while_occluded_tokens_use_budget_and_fallback() -> void:
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 40.0
	add_child_autofree(camera)
	camera.global_position = Vector3(0, 10, 10)
	camera.look_at(Vector3.ZERO)
	camera.make_current()

	var tokens: Array[BoardToken] = []
	var extra := 4
	for i in TokenGhost.BUDGET_TOKENS + extra:
		var token := _token([_pack_part(Color.RED)])
		token.rigid_body.position = Vector3(float(i % 8) - 4.0, 0.0, float(i / 8) - 1.0)
		tokens.append(token)
	await get_tree().physics_frame

	# Open field: 0 active ghosts!
	TokenGhost.apply_budget(get_tree(), camera)
	var active_open := 0
	for token in tokens:
		if TokenGhost.is_active_on(token):
			active_open += 1
	assert_eq(active_open, 0, "unoccluded open-field tokens pay 0 ghost draw calls")
	assert_false(TokenGhost.has_fallbacks(), "no fallback rings in open field")

	# Place a tall wall on layer 1 between camera and all 20 tokens -> 16 active + 4 fallbacks!
	var wall := _add_occluder_wall(Vector3(0.0, 3.0, 4.0), Vector3(30.0, 8.0, 0.5))
	await get_tree().physics_frame
	TokenGhost.reset_budget_state()
	TokenGhost.apply_budget(get_tree(), camera)
	var trimmed := 0
	var active_occ := 0
	for token in tokens:
		if token.has_meta(TokenGhost.TRIMMED_META):
			trimmed += 1
		if TokenGhost.is_active_on(token):
			active_occ += 1
	assert_eq(active_occ, TokenGhost.BUDGET_TOKENS, "exactly 16 occluded tokens get 3D ghosts")
	assert_eq(trimmed, extra, "4 overflow occluded tokens go to Option D fallback")
	assert_true(TokenGhost.has_fallbacks(), "overflow tokens register for Option D pin+ring")

	# Low tier routes ALL occluded tokens to Option D fallback (0 3D ghosts).
	TokenGhost.set_low_tier(true, get_tree())
	TokenGhost.apply_budget(get_tree(), camera)
	var active_low := 0
	for token in tokens:
		if TokenGhost.is_active_on(token):
			active_low += 1
	assert_eq(active_low, 0, "Low tier disables 3D ghost passes")
	assert_true(TokenGhost.is_fallback(tokens[0].get_instance_id()), "Low tier activates Option D")
	TokenGhost.set_low_tier(false, get_tree())

	# Remove extra 4 tokens -> back within budget, all remaining occluded tokens dressed!
	for i in extra:
		tokens[i].remove_from_group(BoardToken.GROUP_NAME)
	await get_tree().process_frame
	TokenGhost.reset_budget_state()
	TokenGhost.apply_budget(get_tree(), camera)
	for token in tokens.slice(extra):
		assert_false(token.has_meta(TokenGhost.TRIMMED_META), "back within budget: all dressed")
		assert_true(TokenGhost.is_active_on(token), "remaining occluded tokens keep 3D ghosts")
	assert_true(is_instance_valid(wall))


func test_the_budget_skips_a_pass_when_nothing_moved() -> void:
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 40.0
	add_child_autofree(camera)
	camera.global_position = Vector3(0, 10, 10)
	camera.look_at(Vector3.ZERO)
	camera.make_current()
	_add_occluder_wall(Vector3(0.0, 3.0, 4.0), Vector3(30.0, 8.0, 0.5))
	var tokens: Array[BoardToken] = []
	for i in TokenGhost.BUDGET_TOKENS + 2:
		var token := _token([_pack_part(Color.RED)])
		token.rigid_body.position = Vector3(float(i % 8) - 4.0, 0.0, float(i / 8) - 1.0)
		tokens.append(token)
	await get_tree().physics_frame
	TokenGhost.apply_budget(get_tree(), camera)
	var trimmed := func(t: BoardToken) -> bool: return t.has_meta(TokenGhost.TRIMMED_META)
	var marked := tokens.filter(trimmed)
	assert_eq(marked.size(), 2, "setup: two past the budget")
	marked[0].remove_meta(TokenGhost.TRIMMED_META)
	TokenGhost.apply_budget(get_tree(), camera)
	assert_false(marked[0].has_meta(TokenGhost.TRIMMED_META), "nothing moved: the pass is skipped")
	camera.global_position += Vector3(0.01, 0, 0)
	TokenGhost.apply_budget(get_tree(), camera)
	assert_true(marked[0].has_meta(TokenGhost.TRIMMED_META), "the camera moved: the pass runs")
	marked[0].remove_meta(TokenGhost.TRIMMED_META)
	tokens[0].rigid_body.position += Vector3(0.0, 0.0, 0.01)
	TokenGhost.apply_budget(get_tree(), camera)
	assert_true(marked[0].has_meta(TokenGhost.TRIMMED_META), "a token moved: the pass runs")


# --- the saved setting -------------------------------------------------------------------


func test_the_setting_defaults_on() -> void:
	assert_true(TokenGhost.DEFAULT_ENABLED)


func test_the_menu_saves_and_shows_the_option() -> void:
	var menu: SettingsMenu = SETTINGS_SCENE.instantiate()
	add_child_autofree(menu)
	menu.token_ghost_check.set_pressed_no_signal(false)
	menu._save_settings(TEMP_PATH)
	var config := ConfigFile.new()
	assert_eq(config.load(TEMP_PATH), OK)
	assert_eq(config.get_value("graphics", "token_ghost_enabled"), false)
	assert_false(config.has_section_key("graphics", "occlusion_fade_enabled"), "key retired")
	assert_false(config.has_section_key("graphics", "canopy_fade_enabled"), "key retired")
	SettingsSeeThrough.show_defaults(menu)
	assert_true(menu.token_ghost_check.button_pressed)
	SettingsSeeThrough.show_saved(menu, config)
	assert_false(menu.token_ghost_check.button_pressed)


func test_a_settings_file_with_the_retired_fade_keys_still_loads() -> void:
	var menu: SettingsMenu = SETTINGS_SCENE.instantiate()
	add_child_autofree(menu)
	var config := ConfigFile.new()
	config.set_value("graphics", "occlusion_fade_enabled", false)
	config.set_value("graphics", "canopy_fade_enabled", true)
	config.set_value("graphics", "token_ghost_enabled", false)
	SettingsSeeThrough.show_saved(menu, config)
	assert_false(menu.has_node("%OcclusionFadeCheck"), "no row for the retired fade")
	assert_false(menu.has_node("%CanopyFadeCheck"), "no row for the canopy window")


func test_the_option_has_a_tooltip_and_the_menu_row_label() -> void:
	var menu: SettingsMenu = SETTINGS_SCENE.instantiate()
	add_child_autofree(menu)
	assert_ne(menu.token_ghost_check.tooltip_text, "")
	assert_eq(menu.layout.card_of("TokenGhost").title_label.text, "Token ghost")


func test_option_d_ring_shader_uses_inverted_depth_stencil_and_muted_chalk_stroke() -> void:
	var ring_code: String = TokenMarkers.FALLBACK_RING_SHADER.code
	assert_true(
		ring_code.contains("depth_test_inverted"),
		"Option D ring shader uses depth_test_inverted (never paints over visible avatars/ground)"
	)
	assert_false(
		ring_code.contains("depth_test_disabled"),
		"Option D ring shader does not use depth_test_disabled"
	)
	var stencil := "stencil_mode read, compare_not_equal, %d;" % TokenGhost.GROUND_STENCIL
	assert_true(ring_code.contains(stencil), "Option D ring skips ground/grass stencil 1")
	assert_true(ring_code.contains("0.80"), "Option D ring uses thin chalk inner edge 0.80")
	assert_true(ring_code.contains("0.94"), "Option D ring uses thin chalk outer edge 0.94")
	var cols := TokenGhost.ring_colors(Color(0.2, 0.4, 0.85), false)
	assert_lt((cols.inner as Color).v, 0.93, "muted warm chalk stays softer than neon white")
	assert_lt((cols.line as Color).v, 0.35, "outer ink stays dark and grounded")
