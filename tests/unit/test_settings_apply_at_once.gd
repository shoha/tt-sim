extends GutTest

## Settings applies every change at once (UI mix card 3, "Changes apply at once."): a change
## reaches the setting and the settings file without an Apply, a dragged slider saves on its
## release, and the display rows that can strand a player offer Undo (SettingsSession).
## The real settings file is kept aside and put back after each test.

const MENU_SCENE := preload("res://scenes/ui/settings_menu.tscn")

var _menu: SettingsMenu
var _saved_text := ""
var _had_file := false


func before_each() -> void:
	_had_file = FileAccess.file_exists(Paths.SETTINGS_PATH)
	_saved_text = FileAccess.get_file_as_string(Paths.SETTINGS_PATH) if _had_file else ""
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


func _saved(section: String, key: String) -> Variant:
	var config := ConfigFile.new()
	if config.load(Paths.SETTINGS_PATH) != OK:
		return null
	return config.get_value(section, key, null)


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


func test_a_toast_stands_clear_of_the_footer() -> void:
	assert_true(_menu.footer.is_in_group(ToastContainer.KEEP_CLEAR_GROUP))
	var footer := Rect2(220, 589, 840, 37)
	var column := Rect2(500, 0, 280, 52)
	var keep: Array[Rect2] = [footer]
	var foot := ToastContainer.clear_foot(640.0, column, keep, 720.0)
	assert_eq(foot, 626.0 + ToastContainer.BAR_GAP_PX + 52.0, "drops under the footer at 720p")
	assert_eq(ToastContainer.clear_foot(900.0, column, keep, 1080.0), 900.0, "clear: stays")
	var no_room := ToastContainer.clear_foot(640.0, column, keep, 680.0)
	assert_eq(no_room, 589.0 - ToastContainer.BAR_GAP_PX, "no room under it: above it")


func test_the_cards_end_on_the_footer_and_search_edge() -> void:
	await wait_process_frames(3)
	var card := _menu.layout.card_of("Fullscreen") as Control
	var right := card.get_global_rect().end.x
	assert_almost_eq(right, _menu.done_button.get_global_rect().end.x, 0.5, "with Done")
	assert_almost_eq(right, _menu.search_box.get_global_rect().end.x, 0.5, "with the search")


func test_the_quality_note_keeps_its_line_once_shown() -> void:
	var quality: RefCounted = _menu._quality
	var row: Control = _menu.get_node("%QualityNoteRow")
	quality.call("_set_note", SettingsQuality.NOTE_CHOSEN)
	quality.call("_set_note", "")
	assert_true(row.visible, "the card keeps its height when the row turns Custom")


func test_nothing_applies_before_the_sheet_has_opened() -> void:
	_menu.session.live = false
	var option := _menu.shadow_quality_option
	var was := SunShadowQuality.current()
	_pick(option, RenderingServer.SHADOW_QUALITY_HARD)
	await wait_process_frames(2)
	assert_eq(SunShadowQuality.current(), was)
