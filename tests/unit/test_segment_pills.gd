extends GutTest

## SegmentPills (scenes/ui/primitives/segment_pills.gd): single select, the pick as the ink fill
## with cream words, track rims at 3:1, the click signal and the silent select().

var _pills: SegmentPills


func before_each() -> void:
	_pills = SegmentPills.new()
	_pills.theme = ThemeColors.paper_theme()
	add_child_autofree(_pills)
	for id: StringName in [&"low", &"medium", &"high"]:
		_pills.add_segment(id, String(id).capitalize())


func test_the_first_segment_is_picked_and_one_stays_picked() -> void:
	assert_eq(_pills.selected, &"low")
	assert_true(_pills.segment(&"low").button_pressed)
	_pills.select(&"high")
	var on := 0
	for id: StringName in [&"low", &"medium", &"high"]:
		on += int(_pills.segment(id).button_pressed)
	assert_eq(on, 1)
	assert_eq(_pills.segment(&"high").custom_minimum_size.y, SegmentPills.HEIGHT)


func test_select_is_silent_and_a_click_signals() -> void:
	watch_signals(_pills)
	_pills.select(&"medium")
	assert_signal_not_emitted(_pills, "segment_selected")
	_pills.segment(&"high").pressed.emit()
	assert_signal_emitted_with_parameters(_pills, "segment_selected", [&"high"])
	assert_eq(_pills.selected, &"high")


func test_the_pick_is_ink_with_cream_words_and_the_rims_hold_three_to_one() -> void:
	for theme: Theme in [ThemeColors.paper_theme(), ThemeColors.glass_theme()]:
		var picked := theme.get_stylebox("pressed", &"SegmentPill") as StyleBoxFlat
		assert_eq(picked.bg_color, ThemeColors.INK)
		assert_eq(theme.get_color("font_pressed_color", &"SegmentPill"), ThemeColors.SHEET)
		var rest := theme.get_stylebox("normal", &"SegmentPill") as StyleBoxFlat
		for ground: Color in [ThemeColors.CARD_INSET, ThemeColors.PARCHMENT, ThemeColors.SHEET]:
			assert_gte(SeatColours.contrast(rest.border_color, ground), 3.0)
