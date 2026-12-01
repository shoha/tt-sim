extends GutTest

## Plate (scenes/ui/primitives/plate.gd): one fixed width, the head row, open and closed, the
## row cap with "and N more" that opens the full list, silent setters and the signals.

var _plate: Plate


func before_each() -> void:
	_plate = Plate.new()
	_plate.theme = ThemeColors.glass_theme()
	add_child_autofree(_plate)
	_plate.setup("A game master with a very long name indeed", 1)


func _names(n: int) -> PackedStringArray:
	var names := PackedStringArray()
	for i in n:
		names.append("Token %d" % i)
	return names


func test_every_plate_is_one_width_whatever_the_name() -> void:
	await wait_process_frames(1)
	assert_eq(_plate.size.x, Plate.WIDTH, "a long name is cut, not widening the plate")
	var name_label := _plate.find_child("Name", true, false) as Label
	assert_eq(name_label.text_overrun_behavior, TextServer.OVERRUN_TRIM_ELLIPSIS)
	assert_eq(_plate.get_node("Column/HeadButton").custom_minimum_size.y, Plate.HEAD_H)


func test_few_tokens_all_show() -> void:
	_plate.set_tokens(_names(3))
	assert_eq(_plate.visible_rows(), 3)
	assert_eq(_plate.more_count(), 0)
	assert_null(_plate.find_child("MoreButton", true, false))


func test_the_cap_folds_the_rest_into_and_n_more() -> void:
	_plate.set_tokens(_names(12))
	assert_eq(_plate.visible_rows(), Plate.ROW_CAP - 1, "the last row is the more row")
	assert_eq(_plate.more_count(), 12 - (Plate.ROW_CAP - 1))
	var more := _plate.find_child("MoreButton", true, false) as Button
	assert_eq(more.text, "and %d more" % _plate.more_count())
	watch_signals(_plate)
	more.pressed.emit()
	assert_signal_emitted(_plate, "more_pressed")
	assert_true(_plate.show_all)
	assert_eq(_plate.visible_rows(), 12, "the full list opens")
	assert_eq(_plate.more_count(), 0)


func test_closed_shows_the_head_only_and_the_head_toggles() -> void:
	_plate.set_tokens(_names(2))
	watch_signals(_plate)
	_plate.open = false
	assert_signal_not_emitted(_plate, "open_changed", "the setter is silent")
	assert_eq(_plate.visible_rows(), 0)
	assert_false(_plate.get_node("Column/Rows").visible)
	(_plate.get_node("Column/HeadButton") as Button).pressed.emit()
	assert_signal_emitted_with_parameters(_plate, "open_changed", [true])
	assert_true(_plate.get_node("Column/Rows").visible)


func test_a_token_row_reports_its_index() -> void:
	_plate.set_tokens(_names(3))
	watch_signals(_plate)
	(_plate.find_child("Token2", true, false) as Button).pressed.emit()
	assert_signal_emitted_with_parameters(_plate, "token_pressed", [2])
	var row := _plate.find_child("Token0", true, false) as Button
	assert_eq(row.custom_minimum_size.y, Plate.ROW_H)
