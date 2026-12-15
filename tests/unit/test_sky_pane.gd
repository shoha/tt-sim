extends GutTest

## SkyPane: painted sky tiles and the grouped preset dropdown write the model,
## map options toggle the revert button and the map-default sky tile, and
## write_state carries preset + overrides.

var _model: EnvironmentEditModel


func _pane() -> SkyPane:
	_model = EnvironmentEditModel.new()
	_model.load_from("outdoor_day", {}, {})
	var pane := SkyPane.new()
	pane.set_model(_model)
	add_child_autofree(pane)
	pane.load_state(LevelVisualState.new())
	return pane


func _index_of_preset(pane: SkyPane, preset: String) -> int:
	for i in range(pane._preset_dropdown.item_count):
		if pane._preset_dropdown.get_item_metadata(i) == preset:
			return i
	return -1


func test_write_state_carries_preset_and_overrides() -> void:
	var pane := _pane()
	_model.set_override("fog_density", 0.05)
	var out := LevelVisualState.new()
	pane.write_state(out)
	assert_eq(out.environment_preset, "outdoor_day")
	assert_eq(out.environment_overrides.get("fog_density"), 0.05)
	out.environment_overrides["probe"] = 1
	assert_false(_model.overrides.has("probe"), "write_state hands out an independent copy")


func test_preset_selection_writes_model_and_emits_changed() -> void:
	var pane := _pane()
	watch_signals(pane)
	pane._on_preset_selected(_index_of_preset(pane, "dungeon_dark"))
	assert_eq(_model.preset, "dungeon_dark")
	assert_signal_emitted(pane, "changed")


func test_fog_row_writes_three_keys_and_tints() -> void:
	var pane := _pane()
	pane._fog_row._check.button_pressed = true
	pane._fog_row._slider.value = 0.02
	assert_true(_model.overrides["fog_enabled"])
	assert_eq(_model.overrides["fog_density"], 0.02)
	assert_true(pane._fog_row.overridden)
	pane._on_reset_requested(SkyPane.FOG_KEYS)
	assert_false(pane._fog_row.overridden)


func test_sky_tile_sets_sky_preset() -> void:
	var pane := _pane()
	pane._on_sky_selected(&"sunset")
	assert_eq(_model.overrides["sky_preset"], "sunset")
	assert_eq(_model.overrides["background_mode"], Environment.BG_SKY)
	assert_true(pane._sky_field.overridden)


func test_map_options_toggle_the_map_default_tile() -> void:
	var pane := _pane()
	assert_false(pane._sky_tiles._tiles[&"map_default"].visible)
	pane.set_map_options(true, true)
	assert_true(pane._sky_tiles._tiles[&"map_default"].visible)
	assert_ne(_index_of_preset(pane, ""), -1, "Map Defaults entry present")


func test_no_map_defaults_offers_no_preset_and_an_honest_caption() -> void:
	var pane := _pane()
	pane.set_map_options(false, false)
	_model.set_preset("")
	assert_eq(pane._preset_dropdown.get_item_metadata(pane._preset_dropdown.selected), "")
	assert_eq(pane._preset_dropdown.get_item_text(pane._preset_dropdown.selected), "No preset")
	assert_eq(pane._preset_caption.text, "No preset: engine defaults")
	pane.set_map_options(true, true)
	var idx := _index_of_preset(pane, "")
	assert_eq(idx, 0)
	assert_eq(pane._preset_dropdown.get_item_text(idx), "Map defaults")
	assert_eq(pane._preset_caption.text, "The map's own lighting")


## One reset in the heading, the eraser, said the same on the Sky and Color panes; the field
## under the heading is not called "Sky" again.
func test_one_clear_in_the_heading() -> void:
	var pane := _pane()
	var header := pane.find_child("Header", true, false) as HBoxContainer
	var buttons := header.find_children("*", "Button", true, false)
	assert_eq(buttons.size(), 1, "one action in the heading, not two resets side by side")
	assert_eq(pane._clear_button.tooltip_text, LevelEditPane.LOOK_CLEAR_TIP)
	# A group reset is a Ghost button that says what it does (UI_TASTE T-S3), not a bare glyph.
	assert_eq(pane._clear_button.text, "Defaults")
	assert_eq(pane._clear_button.theme_type_variation, &"GhostEnd", "a Ghost flush right")
	assert_ne(pane._sky_field.caption, "Sky", "the field does not repeat the heading")
	assert_eq(pane._clear_button.icon, IconButton.load_icon(LevelEditPane.LOOK_CLEAR_ICON))
	# Shown but disabled at the Look's defaults (T-S3), so the first edit moves nothing (a button
	# that appears with the first edit makes the row 8 px taller); the heading's row is one height.
	await wait_process_frames(1)
	var line := header.size.y
	assert_true(pane._clear_button.visible, "shown at defaults")
	assert_true(pane._clear_button.disabled, "but off")
	_model.set_override("fog_density", 0.05)
	assert_true(pane._clear_button.visible)
	assert_false(pane._clear_button.disabled)
	await wait_process_frames(1)
	assert_eq(header.size.y, line, "the heading row is one height at defaults and changed")
	pane._on_clear_pressed()
	assert_true(_model.overrides.is_empty())
	assert_true(pane._clear_button.visible)
	assert_true(pane._clear_button.disabled)


## The Color pane shares the Look heading (_add_look_heading): Defaults shown but off at its
## defaults, and the heading row keeps one height once a change turns it on.
func test_color_heading_keeps_one_height() -> void:
	var model := EnvironmentEditModel.new()
	model.load_from("outdoor_day", {}, {})
	var pane := ColorPane.new()
	pane.set_model(model)
	add_child_autofree(pane)
	pane.load_state(LevelVisualState.new())
	var header := pane.find_child("Header", true, false) as HBoxContainer
	await wait_process_frames(1)
	var line := header.size.y
	assert_gt(line, 0.0, "the heading row is laid out")
	assert_true(pane.clear_button.visible, "shown at defaults")
	assert_true(pane.clear_button.disabled, "but off")
	model.set_override("glow_intensity", 1.4)
	assert_false(pane.clear_button.disabled)
	await wait_process_frames(1)
	assert_eq(header.size.y, line, "the Color heading row is one height at defaults and changed")


## The Look dropdown takes the row's free width: the label stands at its words, so a name that
## fits (Outdoor Day) is never ellipsized with room left beside it.
func test_the_look_dropdown_takes_the_free_width() -> void:
	var holder := Control.new()
	holder.size = Vector2(300, 800)
	add_child_autofree(holder)
	_model = EnvironmentEditModel.new()
	_model.load_from("outdoor_day", {}, {})
	var pane := SkyPane.new()
	pane.set_model(_model)
	holder.add_child(pane)
	pane.load_state(LevelVisualState.new())
	pane.size.x = 300
	await wait_process_frames(3)
	var row := pane._preset_dropdown.get_parent() as HBoxContainer
	var label := pane._preset_row._label
	var gap := float(row.get_theme_constant(&"separation"))
	assert_almost_eq(label.size.x, label.get_combined_minimum_size().x, 0.5, "the label's words")
	assert_almost_eq(
		label.size.x + gap + pane._preset_dropdown.size.x, row.size.x, 1.0, "the rest is the list's"
	)
	var font := pane._preset_dropdown.get_theme_font(&"font")
	var font_size := pane._preset_dropdown.get_theme_font_size(&"font_size")
	var words := font.get_string_size("Outdoor Day", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	assert_gt(
		pane._preset_dropdown.size.x, words + 64.0, "room for the whole name, swatch and arrow"
	)


func test_load_selects_preset_and_shows_its_description() -> void:
	var pane := _pane()
	var selected: int = pane._preset_dropdown.selected
	assert_eq(pane._preset_dropdown.get_item_metadata(selected), "outdoor_day")
	assert_eq(pane._preset_dropdown.get_item_text(selected), "Outdoor Day")
	assert_eq(pane._preset_caption.text, EnvironmentPresets.get_preset_description("outdoor_day"))


func test_picker_has_a_separator_per_group_and_swatches() -> void:
	var pane := _pane()
	var separators := 0
	var swatches := 0
	for i in range(pane._preset_dropdown.item_count):
		if pane._preset_dropdown.is_item_separator(i):
			separators += 1
		elif pane._preset_dropdown.get_item_icon(i) != null:
			swatches += 1
	assert_eq(separators, EnvironmentPresets.PRESET_GROUPS.size())
	assert_eq(swatches, EnvironmentPresets.PRESETS.size())


## The Look dropdown is sized by the pane, not by its longest preset (fitted, it widened the
## pane past the drawer's margin at 720p), and Fog is the toggle variant: its check ends the
## label's line and the slider runs the row's width.
func test_the_look_dropdown_never_widens_the_pane_and_fog_is_a_toggle_row() -> void:
	var pane := _pane()
	assert_false(pane._preset_dropdown.fit_to_longest_item)
	assert_true(pane._preset_dropdown.clip_text)
	assert_true(pane._fog_row.stacked)
	assert_eq(pane._fog_row._check.get_parent(), pane._fog_row._head)
	assert_eq(pane._fog_row._slider.get_index(), 0, "nothing before the slider")


func test_sky_tiles_are_ten_in_order_five_per_row_with_thumbnails() -> void:
	var pane := _pane()
	assert_true(pane._sky_field is TileField)
	assert_eq(
		pane._sky_tiles._tiles.keys(),
		[
			&"",
			&"map_default",
			&"clear_day",
			&"cloudy",
			&"overcast",
			&"morning",
			&"sunset",
			&"dusk",
			&"storm",
			&"night_sky",
		]
	)
	assert_eq(pane._sky_tiles.columns, 3)
	assert_eq(pane._sky_tiles.tile_min_size, SkyPane.SKY_TILE_SIZE)
	# The rounded picture, nested inside the tile's corners (docs/UI_TASTE.md).
	assert_same(pane._sky_tiles._tiles[&"storm"].icon, SwatchTextures.sky_tile("storm"))
	var corner := (SwatchTextures.sky_tile("storm").get_image() as Image).get_pixel(0, 0)
	assert_almost_eq(corner.a, 0.0, 0.01, "the picture's corner is cut round")
	# A sky's picture fills its tile above the word, uncapped; a glyph tile keeps the cap.
	assert_true(pane._sky_tiles._tiles[&"storm"].expand_icon)
	assert_false(pane._sky_tiles._tiles[&"map_default"].expand_icon)
	assert_same(pane._sky_tiles._tiles[&"night_sky"].icon, SwatchTextures.sky_tile("night_sky"))
	assert_false(pane._sky_tiles._tiles[&"map_default"].visible)


func test_fog_color_lives_in_advanced_with_its_own_reset() -> void:
	var pane := _pane()
	pane._fog_color_row._picker.color = Color.RED
	pane._fog_color_row._on_color_changed(Color.RED)
	assert_eq(_model.overrides["fog_light_color"], Color.RED)
	assert_true(pane._fog_color_row.overridden)
	pane._on_reset_requested(["fog_light_color"])
	assert_false(pane._fog_color_row.overridden)
	assert_eq(pane._fog_row.hint_high, "Thick")
	assert_eq(pane._fog_height_density_row._label.text, "Fog falloff")


func test_preview_shows_the_selected_sky_and_its_description() -> void:
	var pane := _pane()
	assert_true(pane._sky_preview.visible)
	assert_same(pane._sky_preview.texture, SwatchTextures.sky_preview_picture("clear_day"))
	assert_eq(pane._sky_caption.text, EnvironmentPresets.get_sky_preset_description("clear_day"))


func test_hover_previews_without_touching_the_model_then_reverts() -> void:
	var pane := _pane()
	watch_signals(pane)
	pane._on_sky_tile_hovered(&"storm")
	assert_same(pane._sky_preview.texture, SwatchTextures.sky_preview_picture("storm"))
	assert_eq(pane._sky_caption.text, EnvironmentPresets.get_sky_preset_description("storm"))
	assert_eq(_model.resolve().get("sky_preset", ""), "clear_day", "hover is not an edit")
	assert_signal_not_emitted(pane, "changed")
	pane._on_sky_tile_unhovered(&"storm")
	assert_same(pane._sky_preview.texture, SwatchTextures.sky_preview_picture("clear_day"))


func test_none_and_map_hide_the_strip_with_honest_captions() -> void:
	var pane := _pane()
	pane._on_sky_tile_hovered(&"")
	assert_false(pane._sky_preview.visible)
	assert_eq(pane._sky_caption.text, SkyPane.CAPTION_NONE)
	pane._on_sky_tile_unhovered(&"")
	pane._on_sky_tile_hovered(&"map_default")
	assert_false(pane._sky_preview.visible)
	assert_eq(pane._sky_caption.text, SkyPane.CAPTION_MAP)
	pane._on_sky_tile_unhovered(&"map_default")
	assert_true(pane._sky_preview.visible, "back to the selected sky")


func test_selecting_a_tile_updates_the_preview() -> void:
	var pane := _pane()
	pane._on_sky_selected(&"dusk")
	assert_same(pane._sky_preview.texture, SwatchTextures.sky_preview_picture("dusk"))
	assert_eq(pane._sky_caption.text, EnvironmentPresets.get_sky_preset_description("dusk"))
