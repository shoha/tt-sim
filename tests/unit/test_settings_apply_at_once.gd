extends GutTest

## Settings applies every change at once ("Changes apply at once."): a change reaches the setting
## and the settings file without an Apply, a dragged slider saves on its release, and the display
## rows that can strand a player offer Undo (SettingsSession).
## The real settings file is kept aside and put back after each test.

const MENU_SCENE := preload("res://scenes/ui/settings_menu.tscn")

var _menu: SettingsMenu
var _saved_text := ""
var _had_file := false


func before_each() -> void:
	_had_file = FileAccess.file_exists(Paths.SETTINGS_PATH)
	_saved_text = FileAccess.get_file_as_string(Paths.SETTINGS_PATH) if _had_file else ""
	_write_scratch_settings()
	_menu = MENU_SCENE.instantiate()
	add_child_autofree(_menu)
	_menu.session.live = true


func after_each() -> void:
	_menu.session.live = false
	if _had_file:
		var f := FileAccess.open(Paths.SETTINGS_PATH, FileAccess.WRITE)
		f.store_string(_saved_text)
		f.close()
	elif FileAccess.file_exists(Paths.SETTINGS_PATH):
		DirAccess.remove_absolute(Paths.SETTINGS_PATH)
	SunShadowQuality.set_quality(SettingsMenu.DEFAULT_SHADOW_QUALITY)


## The settings file every test starts from: one unrelated key and none of the keys the tests read
## back, so what an earlier script left in the real file never shows through.
func _write_scratch_settings() -> void:
	var config := ConfigFile.new()
	config.set_value("graphics", "scratch_marker", true)
	DirAccess.make_dir_recursive_absolute(Paths.SETTINGS_PATH.get_base_dir())
	config.save(Paths.SETTINGS_PATH)


## The saved value, or null when the file or the key is absent (get_value with a null default
## logs an engine error for a missing key).
func _saved(section: String, key: String) -> Variant:
	var config := ConfigFile.new()
	if config.load(Paths.SETTINGS_PATH) != OK or not config.has_section_key(section, key):
		return null
	return config.get_value(section, key)


func _pick(option: OptionButton, id: int) -> void:
	var index := option.get_item_index(id)
	option.select(index)
	option.item_selected.emit(index)


func test_a_change_reaches_the_setting_and_the_file_without_apply() -> void:
	var option := _menu.shadow_quality_option
	var other := RenderingServer.SHADOW_QUALITY_SOFT_LOW
	_pick(option, other)
	await wait_process_frames(2)
	assert_eq(SunShadowQuality.current(), other, "the board takes it at once")
	assert_eq(_saved("graphics", "shadow_quality"), other, "and the file has it")
	assert_false("apply_button" in _menu, "there is no Apply")


func test_a_toggle_saves_at_once() -> void:
	var before := _menu.vsync_check.button_pressed
	_menu.vsync_check.button_pressed = not before
	await wait_process_frames(2)
	assert_eq(_saved("graphics", "vsync"), not before)
	_menu.vsync_check.button_pressed = before


func test_a_dragged_slider_saves_on_release() -> void:
	var slider := _menu.cell_tint_opacity_slider
	slider.drag_started.emit()
	slider.value = 12.0
	await wait_process_frames(2)
	var during: Variant = _saved("grid_visuals", "cell_tint_opacity")
	assert_true(during == null or not is_equal_approx(float(during), 0.12), "not written mid-drag")
	slider.drag_ended.emit(true)
	await wait_process_frames(2)
	assert_almost_eq(float(_saved("grid_visuals", "cell_tint_opacity")), 0.12, 0.001, "on release")


func test_display_rows_offer_undo_and_undo_puts_the_value_back() -> void:
	var option := _menu.render_scale_option
	var before := option.get_selected_id()
	var other := -1
	for i in option.item_count:
		if option.get_item_id(i) != before and not option.is_item_disabled(i):
			other = option.get_item_id(i)
			break
	assert_ne(other, -1, "a second render scale to pick")
	_pick(option, other)
	await wait_process_frames(2)
	assert_eq(_menu.session.offered_undo, ["RenderScaleOption"] as Array[String])
	_menu.session._undo("RenderScaleOption", before)
	await wait_process_frames(2)
	assert_eq(option.get_selected_id(), before, "Undo puts it back")
	assert_eq(_menu.session.offered_undo.size(), 1, "an Undo offers no Undo of its own")


func test_other_rows_offer_no_undo() -> void:
	_pick(_menu.water_quality_option, SettingsMenu.WaterQuality.LOW)
	await wait_process_frames(2)
	assert_true(_menu.session.offered_undo.is_empty())
	for key in SettingsSpec.UNDO_ROWS:
		assert_true(SettingsSpec.FULL_APPLY.has(key), "%s applies in full" % key)


func test_render_scale_is_a_stepped_slider_with_an_auto_pill() -> void:
	# Render scale: the value word in the control face, a dot at each fixed step, Auto a pill
	# rather than the slider's smallest stop.
	var steps := _menu.find_child("RenderScaleOptionSteps", true, false) as HBoxContainer
	assert_not_null(steps)
	var slider := steps.get_node("Slider") as HSlider
	var auto := steps.get_node("Auto") as Button
	var words := steps.get_node("Words") as Label
	var option := _menu.render_scale_option
	assert_eq(slider.tick_count, RenderScale.CHOICES.size() - 1, "a dot at each fixed step")
	assert_eq(words.theme_type_variation, SettingsMirrors.VALUE_WORDS)
	_pick(option, RenderScale.FULL)
	_menu.layout.mirrors.sync()
	assert_eq(int(slider.value), int(slider.max_value), "100% at the right end")
	assert_eq(words.text, "100%")
	assert_false(auto.button_pressed)
	auto.pressed.emit()
	assert_eq(option.get_selected_id(), RenderScale.AUTO, "the pill picks Auto")
	assert_true(auto.button_pressed)
	assert_eq(words.text, "Native", "Auto names the screen's own pixels, not a lowered percent")
	# The slider is measured in the window's own pixels, so Auto's knob stands at the right end at
	# every window size (a percent-based Auto would sit on the 67 % stop at 720p).
	assert_eq(int(slider.value), int(slider.max_value), "Native at the right end")
	var stop := 0
	slider.value = stop
	var id := option.get_item_id(SettingsMirrors.stops(option)[stop])
	assert_eq(option.get_selected_id(), id, "the knob leaves Auto for a fixed size")
	assert_eq(words.text, "%d%%" % id)
	assert_false(auto.button_pressed)


func test_a_toast_never_overlaps_the_sheet() -> void:
	# A toast goes under the sheet when the gap under it holds the toast and 8 px, else over it.
	# Settings itself raises no toast for a change (the footer's Undo says it).
	var sheet := _menu.get_node("CenterContainer/PanelContainer") as Control
	assert_true(sheet.is_in_group(ToastContainer.KEEP_CLEAR_GROUP), "the whole sheet is kept clear")
	var gap := ToastContainer.KEEP_GAP_PX
	var column := Rect2(500, 0, 280, 58)
	var keep: Array[Rect2] = [Rect2(480, 204, 960, 672)]
	assert_eq(ToastContainer.clear_foot(1000.0, column, keep, 1080.0), 1000.0, "1080: clear, stays")
	var tall: Array[Rect2] = [Rect2(480, 100, 960, 600)]
	var foot := ToastContainer.clear_foot(690.0, column, tall, 780.0)
	assert_eq(foot, 700.0 + gap + 58.0, "drops under the sheet when the gap holds it")
	var high: Array[Rect2] = [Rect2(480, 100, 960, 650)]
	assert_eq(ToastContainer.clear_foot(740.0, column, high, 780.0), 100.0 - gap, "else over it")


func test_undo_has_one_home_in_the_footer_and_names_the_newest_change() -> void:
	# Undo lives in the footer's free middle, at every size, moving nothing.
	var spacer := _menu.done_button.get_parent().get_node("Spacer") as Control
	await wait_process_frames(3)
	var done_at := _menu.done_button.position
	var option := _menu.render_scale_option
	var before := option.get_selected_id()
	_pick(option, 85 if before != 85 else 75)
	await wait_process_frames(2)
	_pick(option, RenderScale.FULL)
	await wait_process_frames(2)
	var note := spacer.get_node_or_null("FooterUndo") as Control
	assert_not_null(note, "the footer offers Undo")
	assert_eq(spacer.get_child_count(), 1, "one Undo at a time")
	assert_eq((note.get_node("Words") as Label).text, "Render scale 100%.", "the newest change")
	var pebble := note.get_node("Undo") as Pebble
	assert_eq(pebble.kind, Pebble.Kind.GHOST)
	await wait_process_frames(1)
	assert_eq(_menu.done_button.position, done_at, "nothing moves")
	pebble.pressed.emit()
	await wait_process_frames(2)
	assert_eq(option.get_selected_id(), 85 if before != 85 else 75, "Undo reverts the newest")
	assert_null(spacer.get_node_or_null("FooterUndo"), "and the line goes")


func test_a_fresh_install_is_the_defaults_and_reset_keeps_it() -> void:
	# A fresh install (no settings file) shows the defaults table, Reset is quiet on every tab,
	# and Reset on every tab leaves the fresh values unchanged.
	if FileAccess.file_exists(Paths.SETTINGS_PATH):
		DirAccess.remove_absolute(Paths.SETTINGS_PATH)
	var fresh: SettingsMenu = MENU_SCENE.instantiate()
	add_child_autofree(fresh)
	await wait_process_frames(2)
	var defaults: Dictionary = fresh.session.defaults()
	var shown: Dictionary = fresh.session.read_all()
	for key in defaults:
		assert_true(SettingsSession.same(shown[key], defaults[key]), "%s fresh = default" % key)
	assert_eq(fresh.render_scale_option.get_selected_id(), RenderScale.AUTO, "Auto is the default")
	assert_true(fresh.session.all_at_defaults(), "every section at its defaults")
	for group in fresh.layout.groups:
		fresh.session.reset_group(group)
	await wait_process_frames(2)
	var after: Dictionary = fresh.session.read_all()
	for key in shown:
		assert_true(SettingsSession.same(after[key], shown[key]), "%s kept by Reset" % key)


func test_the_cards_end_on_the_footer_and_search_edge() -> void:
	await wait_process_frames(3)
	var card := _menu.layout.card_of("Fullscreen") as Control
	var right := card.get_global_rect().end.x
	assert_almost_eq(right, _menu.done_button.get_global_rect().end.x, 0.5, "with Done")
	assert_almost_eq(right, _menu.search_box.get_global_rect().end.x, 0.5, "with the search")


func test_the_quality_note_keeps_its_line_once_shown() -> void:
	var quality: RefCounted = _menu._quality
	var row: Control = _menu.get_node("%QualityNoteRow")
	var redetect: Control = _menu.get_node("%QualityRedetectButton")
	_menu.section_rail.select(&"Display")
	quality.call("_set_note", SettingsQuality.NOTE_CHOSEN)
	await wait_process_frames(2)
	var shown := redetect.position.x
	quality.call("_set_note", SettingsQuality.NOTE_CUSTOM)
	await wait_process_frames(2)
	assert_true(row.visible, "the card keeps its height when the row turns Custom")
	var note: Label = _menu.get_node("%QualityNote")
	assert_false(note.text.is_empty(), "words stand before Re-detect under Custom too")
	# Re-detect keeps one place in both states, 8 px after the words.
	assert_almost_eq(redetect.position.x, shown, 1.0, "Re-detect stays put")
	assert_eq(row.theme_type_variation, &"TabRow", "the spacing scale's 8 between them")


func test_nothing_applies_before_the_sheet_has_opened() -> void:
	_menu.session.live = false
	var option := _menu.shadow_quality_option
	var was := SunShadowQuality.current()
	var medium := RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM
	_pick(option, medium if was != medium else RenderingServer.SHADOW_QUALITY_SOFT_LOW)
	await wait_process_frames(2)
	assert_eq(SunShadowQuality.current(), was)
