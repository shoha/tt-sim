extends GutTest

## The Settings menu's cards (SettingsSpec, SettingsLayout; UI mix card 3): the six tabs, every row
## on its own card, Reset this section, the search, the keyboard reach and the sheet's fit at a
## small window (docs/UI_SYSTEMS.md "Settings Menu").

const MENU_SCENE := preload("res://scenes/ui/settings_menu.tscn")
const TMP_SETTINGS := "user://_ui_settings_test.cfg"
const SIX := ["Display", "Sound", "Controls", "Interface", "Network", "About"]

var _menu: SettingsMenu


func before_each() -> void:
	_menu = MENU_SCENE.instantiate()
	add_child_autofree(_menu)


func after_each() -> void:
	if FileAccess.file_exists(TMP_SETTINGS):
		DirAccess.remove_absolute(TMP_SETTINGS)


func _section(tab: String) -> Dictionary:
	return _menu.layout.group_for_tab(tab)


func test_the_six_tabs_in_the_strip_and_the_container() -> void:
	var ids: Array = SettingsMenu.SECTIONS.map(func(spec: Array) -> String: return spec[0])
	assert_eq(ids, SIX)
	assert_eq(SettingsSpec.TABS.keys(), SIX, "the spec lists the same tabs")
	var names: Array = _menu.tab_container.get_children().map(
		func(tab: Node) -> String: return String(tab.name)
	)
	assert_eq(names, SIX, "the scene's eight tabs became the six, in the strip's order")
	assert_eq(_menu.section_rail.selected, &"Display", "the sheet opens on Display")


func test_every_listed_row_stands_on_its_card_with_its_sentence() -> void:
	for tab_name in SettingsSpec.TABS:
		for spec in SettingsSpec.TABS[tab_name]:
			var row := _menu.find_child(String(spec.row), true, false) as Control
			assert_not_null(row, "row %s" % spec.row)
			if row == null:
				continue
			if spec.get("attach", false):
				assert_true(row.get_parent().name == &"Lines", "%s sits under a card" % spec.row)
				continue
			if spec.get("bare", false) or spec.get("note", false):
				continue
			var card: SettingCard = _menu.layout.card_of(String(spec.row))
			assert_not_null(card, "row %s has its card" % spec.row)
			if card == null:
				continue
			assert_same(card.control, row, "%s is the card's control" % spec.row)
			assert_false(card.title_label.text.is_empty(), "%s has a title" % spec.row)
			if spec.has("desc"):
				assert_eq(card.sentence_label.text, spec.desc)


func test_no_row_is_left_outside_a_card() -> void:
	for tab in _menu.tab_container.get_children():
		var content := tab.get_node_or_null("Margin/Content")
		assert_not_null(content, tab.name)
		for child in content.get_children():
			if child.is_queued_for_deletion():
				continue
			var placed: bool = child is SettingCard or child is Foldout
			placed = placed or child.name == &"ControlsList" or child is Label
			placed = placed or SettingsSpec.HIDDEN.has(String(child.name))
			assert_true(placed, "%s holds a stray %s" % [tab.name, child.name])
	for row_name in ["CellTintOpacity", "LineThickness", "FadeDistance"]:
		var card: SettingCard = _menu.layout.card_of(row_name)
		assert_true(_menu.tab_container.get_node("Display").is_ancestor_of(card), row_name)


func test_unique_names_still_resolve_after_the_rows_move() -> void:
	for node_name in ["InterfaceSizeOption", "ReduceMotionCheck", "WindMotionSlider", "VSyncCheck"]:
		assert_not_null(_menu.get_node_or_null("%" + node_name), node_name)
	assert_not_null(_menu.get_node_or_null("%QualityOption"))
	assert_not_null(_menu.get_node_or_null("%PrereleasesCheck"), "Updates' rows live in About")


func test_interface_holds_text_size_and_motion() -> void:
	var tab := _menu.tab_container.get_node("Interface")
	for row_name in ["InterfaceSize", "ReduceMotion", "WindMotion"]:
		assert_not_null(tab.find_child(row_name, true, false), row_name)
	assert_eq(_menu.layout.card_of("InterfaceSize").title_label.text, "Text size")
	var steps := tab.find_child("InterfaceSizeOptionSteps", true, false)
	assert_not_null(steps, "Text size is a stepped slider")
	assert_false(_menu.interface_size_option.visible, "its OptionButton stays as the model")
	assert_null(_menu.tab_container.get_node("Display").find_child("ReduceMotion", true, false))


func test_short_choices_show_as_pills_and_follow_their_option() -> void:
	var option := _menu.foliage_edges_option
	assert_true(SettingsMirrors.fits_pills(option))
	var pills := option.get_parent().get_node("FoliageEdgesOptionPills") as SegmentPills
	assert_not_null(pills)
	assert_false(option.visible)
	var other := option.get_item_id(1 - option.selected)
	SettingsSession.show_value(option, other)
	_menu.session.refresh()
	assert_eq(pills.selected, StringName(str(other)), "a silent change reaches the pills")


func test_every_value_control_is_reachable_by_keyboard() -> void:
	for control in _menu.session.value_controls():
		assert_ne(control.focus_mode, Control.FOCUS_NONE, "%s takes focus" % control.name)
	for tab in _menu.tab_container.get_children():
		assert_true((tab as ScrollContainer).follow_focus, "%s follows focus" % tab.name)
	# The strip is one stop: the picked section takes Tab, the rest a click (UI_TASTE I2).
	for spec in SettingsMenu.SECTIONS:
		var button := _menu.section_rail._buttons[StringName(spec[0])] as Control
		var picked: bool = StringName(spec[0]) == _menu.section_rail.selected
		var want := Control.FOCUS_ALL if picked else Control.FOCUS_CLICK
		assert_eq(button.focus_mode, want, "%s" % spec[0])
	assert_eq(_menu.reset_button.focus_mode, Control.FOCUS_ALL)
	assert_eq(_menu.done_button.focus_mode, Control.FOCUS_ALL)


func test_section_keys_step_through_the_rail() -> void:
	_menu.section_rail.select(&"Display")
	_menu._step_section(1)
	assert_eq(_menu.section_rail.selected, &"Sound")
	_menu._step_section(-1)
	_menu._step_section(-1)
	assert_eq(_menu.section_rail.selected, &"About", "wraps from the first to the last")


func test_reset_this_section_puts_only_that_section_back() -> void:
	_menu.shadow_quality_option.select(
		_menu.shadow_quality_option.get_item_index(RenderingServer.SHADOW_QUALITY_SOFT_LOW)
	)
	_menu.antialiasing_option.select(_menu.antialiasing_option.get_item_index(2))
	_menu.sfx_slider.set_value_no_signal(40.0)
	_menu.section_rail.select(&"Display")
	_menu.session.reset_current()
	assert_eq(
		_menu.shadow_quality_option.get_selected_id(), SettingsMenu.DEFAULT_SHADOW_QUALITY
	)
	assert_eq(_menu.antialiasing_option.get_selected_id(), Viewport.MSAA_DISABLED)
	assert_almost_eq(_menu.sfx_slider.value, 40.0, 0.01, "Sound is another section")


func test_reset_glides_sliders_home() -> void:
	_menu.cell_tint_opacity_slider.set_value_no_signal(10.0)
	_menu.line_thickness_slider.set_value_no_signal(5.0)
	_menu.session.reset_group(_section("Display"))
	await wait_seconds(UiMotion.STATE_S + 0.2)
	assert_almost_eq(_menu.cell_tint_opacity_slider.value, 65.0, 0.01)
	assert_almost_eq(_menu.line_thickness_slider.value, 2.0, 0.01)
	assert_false(_menu._resetting, "the sliders tick again once they land")


func test_reset_button_is_off_while_the_section_is_at_defaults() -> void:
	_menu._show_defaults(true)
	_menu.section_rail.select(&"Sound")
	_menu.session.refresh()
	assert_true(_menu.reset_button.disabled)
	_menu.sfx_slider.set_value_no_signal(40.0)
	_menu.session.refresh()
	assert_false(_menu.reset_button.disabled)
	_menu.section_rail.select(&"Network")
	assert_true(_menu.reset_button.disabled, "it speaks for the section on show")


func test_every_setting_round_trips_through_save_and_load() -> void:
	var changed := {}
	for control in _menu.session.value_controls():
		var key := String(control.name)
		if SettingsSpec.LIVE_DEFAULTS.has(key) or key == "QualityOption":
			continue
		var value: Variant = SettingsSession.value_of(control)
		if control is OptionButton:
			var option := control as OptionButton
			for i in option.item_count:
				if not option.is_item_disabled(i) and option.get_item_id(i) != value:
					value = option.get_item_id(i)
					break
		elif control is CheckButton:
			value = not value
		else:
			var slider := control as HSlider
			value = slider.min_value + (slider.max_value - slider.min_value) * 0.5
		SettingsSession.show_value(control, value)
		changed[key] = SettingsSession.value_of(control)
	_menu._save_settings(TMP_SETTINGS)
	_menu._show_defaults(true)
	_menu._load_settings(TMP_SETTINGS)
	for key in changed:
		var control := _menu.get_node("%" + String(key)) as Control
		assert_true(
			SettingsSession.same(SettingsSession.value_of(control), changed[key]),
			"%s survives save and load" % key
		)


func test_token_pins_row_is_in_display_and_is_covered_by_reset_and_round_trip() -> void:
	var group := _section("Display")
	assert_true(group.controls.has(_menu.token_pins_option), "the row is in its section")
	assert_eq(_menu.session.defaults()["TokenPinsOption"], TokenMarkers.PinMode.ALWAYS)
	assert_true(_menu.session.value_controls().has(_menu.token_pins_option))
	_menu.token_pins_option.select(
		_menu.token_pins_option.get_item_index(TokenMarkers.PinMode.TOP_DOWN)
	)
	_menu._save_settings(TMP_SETTINGS)
	_menu.session.reset_group(group)
	assert_eq(_menu.token_pins_option.get_selected_id(), TokenMarkers.PinMode.ALWAYS)
	_menu._load_settings(TMP_SETTINGS)
	assert_eq(_menu.token_pins_option.get_selected_id(), TokenMarkers.PinMode.TOP_DOWN)


func test_search_hides_what_does_not_match() -> void:
	_menu.layout.set_filter("shadow")
	var shadow: SettingCard = _menu.layout.card_of("ShadowQuality")
	var fullscreen: SettingCard = _menu.layout.card_of("Fullscreen")
	assert_true(shadow.visible)
	assert_false(fullscreen.visible)
	assert_false(_menu.section_rail.is_item_visible(&"Sound"))
	assert_true(_menu.section_rail.is_item_visible(&"Display"))
	assert_eq(_menu.section_rail.selected, &"Display", "stays on the section with a match")
	_menu.layout.set_filter("zzzzqq")
	assert_false(_menu.tab_container.visible)
	assert_true(_menu.get_node("CenterContainer/PanelContainer/VBoxContainer/NoResults").visible)
	_menu.layout.set_filter("")
	assert_true(fullscreen.visible)
	assert_true(_menu.section_rail.is_item_visible(&"Sound"))
	assert_true(_menu.tab_container.visible)


func test_search_finds_a_row_by_what_it_does() -> void:
	_menu.layout.set_filter("reduce animation sway")
	var wind: SettingCard = _menu.layout.card_of("WindMotion")
	assert_false(wind.visible, "sway alone is wind; reduce animation is not in its words")
	_menu.layout.set_filter("sway wind")
	assert_true(wind.visible)
	assert_eq(_menu.section_rail.selected, &"Interface", "moves to the section with a match")


func test_search_lists_a_name_match_before_a_sentence_match() -> void:
	var shadow: SettingCard = _menu.layout.card_of("ShadowQuality")
	var quality: SettingCard = _menu.layout.card_of("Quality")
	assert_lt(quality.get_index(), shadow.get_index(), "the table's order")
	_menu.layout.set_filter("shadow")
	assert_lt(shadow.get_index(), quality.get_index(), "Shadow quality before Quality")
	_menu.layout.set_filter("")
	assert_lt(quality.get_index(), shadow.get_index(), "back in place when the search is cleared")


func test_the_sheet_fits_a_small_window_and_the_last_card_scrolls_into_view() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1280, 720)
	add_child_autofree(viewport)
	var menu := MENU_SCENE.instantiate() as SettingsMenu
	viewport.add_child(menu)
	await wait_process_frames(4)
	var panel := menu.get_node("CenterContainer/PanelContainer") as Control
	var canvas := Rect2(Vector2.ZERO, Vector2(viewport.size))
	assert_true(canvas.encloses(panel.get_global_rect()), "the sheet stays on the canvas")
	for spec in SettingsMenu.SECTIONS:
		menu.section_rail.select(StringName(spec[0]))
		await wait_process_frames(2)
		var scroll := menu.tab_container.get_current_tab_control() as ScrollContainer
		scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
		await wait_process_frames(2)
		var last: Control = null
		for entry in menu.layout.entries:
			if entry.tab == spec[0] and (entry.block as Control).is_visible_in_tree():
				last = entry.block
		if last == null:
			continue
		var bottom := scroll.get_global_rect().end.y
		assert_true(
			last.get_global_rect().end.y <= bottom + 1.0,
			"%s: the last card ends inside the scroll area" % spec[0]
		)


func test_display_says_more_below_until_the_scroll_reaches_the_end() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1280, 720)
	add_child_autofree(viewport)
	var menu := MENU_SCENE.instantiate() as SettingsMenu
	viewport.add_child(menu)
	await wait_process_frames(4)
	menu.section_rail.select(&"Display")
	await wait_process_frames(3)
	var hint := menu.find_child("MoreBelow", true, false) as Pebble
	assert_not_null(hint)
	assert_same(hint.get_parent(), menu.footer, "it stands at the footer's left")
	assert_eq(hint.get_index(), 0)
	await wait_seconds(UiMotion.STATE_S + 0.1)
	assert_almost_eq(hint.modulate.a, 1.0, 0.01, "cards wait below the first screen")
	var scroll := menu.tab_container.get_current_tab_control() as ScrollContainer
	scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
	await wait_seconds(UiMotion.STATE_S + 0.2)
	assert_almost_eq(hint.modulate.a, 0.0, 0.01, "gone at the end")
	scroll.scroll_vertical = 0
	await wait_seconds(UiMotion.STATE_S + 0.2)
	assert_almost_eq(hint.modulate.a, 1.0, 0.01, "back when the scroll returns")
	menu.section_rail.select(&"Interface")
	await wait_seconds(UiMotion.STATE_S + 0.4)
	assert_almost_eq(hint.modulate.a, 0.0, 0.01, "a short tab has nothing below")


## A sheet opened straight onto Sound (the job's board shots) under each strip look: Sound's cards
## take their places a sort after the first read, which saw them stacked on the first guess. The
## pebble must follow the settled layout (r4b: it faded in and stayed, with nothing below).
func test_a_sheet_opened_onto_a_short_tab_hides_more_below_under_every_look() -> void:
	var was := SettingsMenu.opening_pick
	for look in [IconRail.PickLook.PILL, IconRail.PickLook.TAB, IconRail.PickLook.WELL]:
		SettingsMenu.opening_pick = look
		var viewport := SubViewport.new()
		viewport.size = Vector2i(1280, 720)
		add_child_autofree(viewport)
		var menu := MENU_SCENE.instantiate() as SettingsMenu
		viewport.add_child(menu)
		menu.section_rail.select(&"Sound")
		await wait_seconds(UiMotion.STATE_S + 0.3)
		var hint := menu.find_child("MoreBelow", true, false) as Pebble
		var chrome: Object = menu.session.get("_chrome")
		assert_false(chrome.call("more_below"), "look %d: Sound's three cards fit" % look)
		assert_almost_eq(hint.modulate.a, 0.0, 0.01, "look %d: More below stays hidden" % look)
		viewport.queue_free()
		await wait_process_frames(2)
	SettingsMenu.opening_pick = was


## The sheet sizes from the canvas alone (ui-mix-settings-polish P2-2): a sheet opened onto Display
## and then moved to Sound, and one opened straight onto Sound, stand on the same top and bottom
## edges, under every look (r4: 593 against 640 px tall at 720p); the footer keeps the sheet's foot.
func test_the_sheet_keeps_its_edges_whichever_section_it_opens_on() -> void:
	var was := SettingsMenu.opening_pick
	for look in [IconRail.PickLook.PILL, IconRail.PickLook.TAB, IconRail.PickLook.WELL]:
		SettingsMenu.opening_pick = look
		var rects: Array[Rect2] = []
		var feet: Array[float] = []
		for straight in [false, true]:
			var viewport := SubViewport.new()
			viewport.size = Vector2i(1280, 720)
			add_child_autofree(viewport)
			var menu := MENU_SCENE.instantiate() as SettingsMenu
			viewport.add_child(menu)
			if not straight:
				await wait_process_frames(6)
			menu.section_rail.select(&"Sound")
			await wait_process_frames(8)
			var panel := menu.get_node("CenterContainer/PanelContainer") as Control
			rects.append(panel.get_global_rect())
			feet.append(menu.footer.get_global_rect().end.y)
			viewport.queue_free()
			await wait_process_frames(2)
		for k in 2:
			var side := "top" if k == 0 else "bottom"
			var a := rects[0].position.y if k == 0 else rects[0].end.y
			var b := rects[1].position.y if k == 0 else rects[1].end.y
			assert_almost_eq(b, a, 0.5, "look %d: the %s edge" % [look, side])
		assert_almost_eq(feet[1], feet[0], 0.5, "look %d: the footer's foot" % look)
	SettingsMenu.opening_pick = was


## Never empty sheet beside More below (polish-b: Display's list, snapped short to whole cards,
## left about 60 px of bare sheet over the footer at 720p and 25 at 1080p). On every section whose
## cards pass the list's foot, at 720p and 1080p, the list reaches down to the footer and the room
## under the last whole card holds the next card's top, under the MoreBelowFade band.
func test_more_below_always_shows_the_next_card_under_the_band() -> void:
	for window in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		var viewport := SubViewport.new()
		viewport.size = window
		add_child_autofree(viewport)
		var menu := MENU_SCENE.instantiate() as SettingsMenu
		viewport.add_child(menu)
		await wait_process_frames(6)
		var chrome: Object = menu.session.get("_chrome")
		var fade := menu.find_child("MoreBelowFade", true, false) as MoreBelowFade
		var box := menu.footer.get_parent() as VBoxContainer
		var bleed := menu.tab_container.get_parent() as Control
		var room := (
			box.get_theme_constant(&"separation")
			+ maxf(bleed.get_theme_constant(&"margin_bottom"), 0.0)
		)
		var tabs := menu.tab_container
		var checked := 0
		for i in tabs.get_tab_count():
			if tabs.is_tab_hidden(i):
				continue
			tabs.current_tab = i
			await wait_seconds(UiMotion.STATE_S + 0.2)
			var scroll := tabs.get_current_tab_control() as ScrollContainer
			if not chrome.call("more_below"):
				continue
			checked += 1
			var what := "%s at %dp" % [scroll.name, window.y]
			var foot := scroll.get_global_rect().end.y
			var gap := menu.footer.get_global_rect().position.y - foot
			assert_lte(gap, room + 0.5, "%s: the list reaches the footer (%.1f px)" % [what, gap])
			assert_true(fade.more_below(), "%s: a card's top shows under the band" % what)
		assert_gt(checked, 0, "%dp: some section has more below" % window.y)
		viewport.queue_free()
		await wait_process_frames(2)


func test_a_first_run_720p_window_gets_auto_at_one_point_four() -> void:
	var window := Vector2(1280.0, 720.0)
	assert_almost_eq(InterfaceSize.auto_factor(window), 1.4, 0.001)
	var at_hundred := InterfaceSize.CAPTION_PX * InterfaceSize.window_scale(window)
	assert_lt(at_hundred, InterfaceSize.CAPTION_FLOOR_PX, "100% would draw the caption too small")
