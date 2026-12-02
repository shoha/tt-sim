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


## The name wins over the role (part 2: the host plate showed "Pl" for "Player"): a six-letter
## name shows whole beside the role at Interface 100, the role shortening or leaving for the
## tooltip first.
func test_a_six_letter_name_shows_whole_beside_the_role() -> void:
	_plate.setup("Player", 1, "host, you")
	_plate.set_tokens(_names(2))
	await wait_process_frames(3)
	var name_label := _plate.find_child("Name", true, false) as Label
	var role := _plate.find_child("Role", true, false) as Label
	var font := name_label.get_theme_font(&"font")
	var px := name_label.get_theme_font_size(&"font_size")
	var want := font.get_string_size("Player", HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	gut.p("name %.1f of %.1f, role '%s'" % [name_label.size.x, want, role.text])
	assert_gte(name_label.size.x, want, "the name is not cut")
	assert_eq(Plate.short_role("host, you"), "you")
	assert_string_contains(
		(_plate.get_node("Column/HeadButton") as Button).tooltip_text, "host, you"
	)


func test_a_long_name_ends_in_an_ellipsis_and_the_role_gives_way() -> void:
	_plate.setup("A game master with a very long name indeed", 1, "host, you")
	await wait_process_frames(3)
	var role := _plate.find_child("Role", true, false) as Label
	assert_false(role.visible, "the role leaves for the tooltip before the name is cut")
	assert_eq(_plate.size.x, Plate.WIDTH)


## Critic r2 P2: "host" dropped though the board beside the plate was open. A name that fits
## with its role under the cap shows both whole, the plate growing no wider than WIDTH_MAX.
func test_a_name_that_fits_shows_its_role_whole() -> void:
	_plate.setup("Hannah", 1, "host, you")
	_plate.set_tokens(_names(2))
	await wait_process_frames(4)
	var name_label := _plate.find_child("Name", true, false) as Label
	var role := _plate.find_child("Role", true, false) as Label
	var font := name_label.get_theme_font(&"font")
	var px := name_label.get_theme_font_size(&"font_size")
	var want := font.get_string_size("Hannah", HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	gut.p("plate %.1f, name %.1f of %.1f" % [_plate.size.x, name_label.size.x, want])
	assert_true(role.visible, "the role shows")
	assert_eq(role.text, "host, you", "whole, not shortened")
	assert_gte(name_label.size.x, want, "the name is not cut")
	assert_between(_plate.size.x, Plate.WIDTH, Plate.WIDTH_MAX + 0.5, "grown no wider than the cap")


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
