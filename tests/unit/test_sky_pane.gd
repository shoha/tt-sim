extends GutTest

## SkyPane (Atmosphere): first-class Season selector writing LevelData.look["mood"], grouped Tone
## preset dropdown synced cleanly with Season, live Fog controls, and Defaults reset. Dead
## Classic controls (HDRI sky tiles, background/ambient/fog colors) are absent.

var _model: EnvironmentEditModel


func _pane(preset: String = "outdoor_day", look: Dictionary = {}) -> SkyPane:
	_model = EnvironmentEditModel.new()
	_model.load_from(preset, {}, {})
	var pane := SkyPane.new()
	pane.set_model(_model)
	add_child_autofree(pane)
	var state := LevelVisualState.new()
	state.environment_preset = preset
	state.look = look.duplicate()
	pane.load_state(state)
	return pane


func _index_of_preset(pane: SkyPane, preset: String) -> int:
	for i in range(pane._preset_dropdown.item_count):
		if pane._preset_dropdown.get_item_metadata(i) == preset:
			return i
	return -1


func test_write_state_carries_preset_overrides_and_look() -> void:
	var pane := _pane("outdoor_day", RenderStyle.season_look(RenderStyle.SEASON_AUTUMN))
	_model.set_override("fog_density", 0.05)
	var out := LevelVisualState.new()
	pane.write_state(out)
	assert_eq(out.environment_preset, "outdoor_day")
	assert_eq(out.environment_overrides.get("fog_density"), 0.05)
	assert_eq(out.look, {"sheet": "", "mood": "autumn"})
	out.environment_overrides["probe"] = 1
	out.look["mood"] = "winter"
	assert_false(_model.overrides.has("probe"), "write_state hands out an independent copy")
	assert_eq(pane._look["mood"], "autumn", "look copy is independent")


func test_season_selection_writes_look_mood_and_emits() -> void:
	var pane := _pane()
	watch_signals(pane)
	pane._on_season_selected(RenderStyle.SEASON_WINTER)
	assert_eq(pane._look, {"sheet": "", "mood": "winter"})
	assert_eq(pane._season_picker.selected_season(), RenderStyle.SEASON_WINTER)
	assert_signal_emitted_with_parameters(pane, "look_changed", [{"sheet": "", "mood": "winter"}])
	assert_signal_emitted(pane, "changed")


func test_preset_selection_writes_model_and_clears_season_for_non_season_realm() -> void:
	var pane := _pane("outdoor_day", RenderStyle.season_look(RenderStyle.SEASON_WINTER))
	watch_signals(pane)
	watch_signals(_model)
	pane._on_preset_selected(_index_of_preset(pane, "hell"))
	assert_eq(_model.preset, "hell")
	assert_eq(pane._look, {}, "non-season realm clears explicit season so Ember renders")
	assert_eq(pane._season_picker.selected_season(), "")
	assert_string_contains(pane._season_caption.text, "Overridden by Hell")
	assert_signal_emitted_with_parameters(pane, "atmosphere_changed", ["hell", {}, {}])
	assert_signal_not_emitted(_model, "changed", "atomic update avoids double repaint")
	assert_signal_not_emitted(pane, "look_changed", "single combined atmosphere_changed signal")
	assert_signal_emitted(pane, "changed")


func test_picking_season_after_realm_or_indoor_tone_resets_preset_cleanly() -> void:
	for case: Array in [
		["hell", RenderStyle.SEASON_SUMMER],
		["dungeon_crypt", RenderStyle.SEASON_AUTUMN],
		["swamp", RenderStyle.SEASON_WINTER],
		["arctic", RenderStyle.SEASON_SUMMER],
	]:
		var pane := _pane(String(case[0]), {})
		watch_signals(pane)
		watch_signals(_model)
		pane._on_season_selected(String(case[1]))
		assert_eq(_model.preset, "outdoor_day", "%s resets to outdoor_day" % case[0])
		assert_eq(pane._look, {"sheet": "", "mood": String(case[1])})
		assert_eq(
			pane._preset_dropdown.get_item_metadata(pane._preset_dropdown.selected),
			"outdoor_day",
			"Tone dropdown reflects reset preset for %s" % case[0]
		)
		assert_signal_emitted(pane, "atmosphere_changed")
		assert_signal_not_emitted(_model, "changed", "single atomic repaint")
		assert_signal_not_emitted(pane, "look_changed")
		pane.queue_free()


func test_season_reset_uses_clean_map_defaults_and_avoids_foggy_map_defaults() -> void:
	var clean_model := EnvironmentEditModel.new()
	clean_model.load_from("hell", {}, MapSourceLoader.AUTHORED_MAP_LIGHTING)
	var clean_pane := SkyPane.new()
	clean_pane.set_model(clean_model)
	add_child_autofree(clean_pane)
	clean_pane.set_map_options(true)
	clean_pane.load_state(LevelVisualState.new())
	clean_pane._on_season_selected(RenderStyle.SEASON_SUMMER)
	assert_eq(clean_model.preset, "", "fog-free map defaults reset cleanly to Map defaults")

	var foggy_model := EnvironmentEditModel.new()
	foggy_model.load_from(
		"dungeon_crypt", {}, {"fog_enabled": true, "fog_density": 0.025, "fog_height_density": 0.5}
	)
	var foggy_pane := SkyPane.new()
	foggy_pane.set_model(foggy_model)
	add_child_autofree(foggy_pane)
	foggy_pane.set_map_options(true)
	foggy_pane.load_state(LevelVisualState.new())
	foggy_pane._on_season_selected(RenderStyle.SEASON_AUTUMN)
	assert_eq(
		foggy_model.preset, "outdoor_day", "foggy map defaults fall back to clean outdoor_day"
	)


func test_summer_mood_preset_preserves_explicit_season() -> void:
	var pane := _pane("outdoor_day", RenderStyle.season_look(RenderStyle.SEASON_WINTER))
	pane._on_preset_selected(_index_of_preset(pane, "forest"))
	assert_eq(_model.preset, "forest")
	assert_eq(pane._look, {"sheet": "", "mood": "winter"}, "winter stays active in forest fog")
	assert_eq(pane._season_picker.selected_season(), RenderStyle.SEASON_WINTER)


func test_enclosed_look_disables_season_picker() -> void:
	var pane := _pane("dungeon_dark", RenderStyle.enclosed_look())
	watch_signals(pane)
	assert_eq(pane._season_picker.selected_season(), "")
	assert_eq(pane._season_caption.text, SkyPane.ENCLOSED_SEASON_NOTE)
	pane._on_season_selected(RenderStyle.SEASON_SUMMER)
	assert_eq(pane._look, RenderStyle.enclosed_look(), "enclosed look stays protected")
	assert_signal_not_emitted(pane, "look_changed")


func test_fog_row_writes_keys_and_tints() -> void:
	var pane := _pane()
	pane._fog_row._check.button_pressed = true
	pane._fog_row._slider.value = 0.02
	assert_true(_model.overrides["fog_enabled"])
	assert_eq(_model.overrides["fog_density"], 0.02)
	assert_true(pane._fog_row.overridden)
	pane._on_reset_requested(SkyPane.FOG_KEYS)
	assert_false(pane._fog_row.overridden)


func test_dead_classic_sky_and_color_controls_are_removed() -> void:
	var pane := _pane()
	assert_null(pane.find_child("SkyPreview", true, false), "Classic HDRI sky preview gone")
	assert_false(pane.get("_sky_tiles") != null, "Classic HDRI sky tiles gone")
	assert_false(pane.get("_bg_row") != null, "Classic background color row gone")
	assert_false(pane.get("_ambient_row") != null, "Classic ambient row gone")
	assert_false(pane.get("_fog_color_row") != null, "Classic fog color row gone")
	assert_eq(pane._fog_row.hint_high, "Thick")
	assert_eq(pane._fog_height_density_row._label.text, "Fog falloff")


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


func test_one_clear_in_the_heading() -> void:
	var pane := _pane()
	var header := pane.find_child("Header", true, false) as HBoxContainer
	var buttons := header.find_children("*", "Button", true, false)
	assert_eq(buttons.size(), 1, "one action in the heading, not two resets side by side")
	assert_eq(pane._clear_button.tooltip_text, LevelEditPane.LOOK_CLEAR_TIP)
	assert_eq(pane._clear_button.text, "Defaults")
	assert_eq(pane._clear_button.theme_type_variation, &"GhostEnd", "a Ghost flush right")
	assert_eq(pane._clear_button.icon, IconButton.load_icon(LevelEditPane.LOOK_CLEAR_ICON))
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


func test_the_look_dropdown_never_widens_the_pane_and_fog_is_a_toggle_row() -> void:
	var pane := _pane()
	assert_false(pane._preset_dropdown.fit_to_longest_item)
	assert_true(pane._preset_dropdown.clip_text)
	assert_true(pane._fog_row.stacked)
	assert_eq(pane._fog_row._check.get_parent(), pane._fog_row._head)
	assert_eq(pane._fog_row._slider.get_index(), 0, "nothing before the slider")
