extends GutTest

## KeyChip (scenes/ui/primitives/key_chip.gd): the restyled chip and place_inside, which keeps a
## chip in a corner of its parent at least 4 px from every edge, never tangent to one (the
## owner's note on the rail), following the parent's resizes.

var _box: Control


func before_each() -> void:
	_box = Control.new()
	_box.theme = ThemeColors.glass_theme()
	_box.size = Vector2(52, 52)
	add_child_autofree(_box)


func _chip(key := "B") -> KeyChip:
	var chip := KeyChip.make(key)
	_box.add_child(chip)
	return chip


func test_the_chip_shows_its_key_on_an_inset_with_a_track_rim() -> void:
	var chip := _chip("W")
	assert_eq((chip.get_node("Key") as Label).text, "W")
	var panel := chip.get_theme_stylebox(&"panel") as StyleBoxFlat
	assert_eq(panel.bg_color, ThemeColors.CARD_INSET)
	assert_eq(panel.border_color, ThemeColors.TRACK_INK, "3:1 on parchment")


func test_every_corner_keeps_four_px_clear_and_never_touches_an_edge() -> void:
	for corner: Corner in [CORNER_TOP_LEFT, CORNER_TOP_RIGHT, CORNER_BOTTOM_LEFT, CORNER_BOTTOM_RIGHT]:
		var chip := _chip()
		assert_true(chip.place_inside(_box, corner), "fits in corner %d" % corner)
		assert_true(chip.is_clear_inside(KeyChip.CLEAR), "corner %d clear" % corner)
		var r := Rect2(chip.position, chip.size)
		assert_gte(r.position.x, KeyChip.CLEAR)
		assert_gte(r.position.y, KeyChip.CLEAR)
		assert_lte(r.end.x, _box.size.x - KeyChip.CLEAR)
		assert_lte(r.end.y, _box.size.y - KeyChip.CLEAR)
		chip.free()


func test_a_smaller_clearance_is_raised_to_the_floor() -> void:
	var chip := _chip()
	chip.place_inside(_box, CORNER_BOTTOM_RIGHT, 0.0)
	assert_true(chip.is_clear_inside(KeyChip.CLEAR), "0 px asked, 4 px kept")


func test_the_chip_follows_its_parent_and_odd_sizes_keep_the_room() -> void:
	var chip := _chip()
	chip.place_inside(_box, CORNER_BOTTOM_RIGHT)
	_box.size = Vector2(73.5, 61.5)
	assert_true(chip.is_clear_inside(KeyChip.CLEAR), "re-placed after the resize")
	assert_eq(chip.position, chip.position.round(), "whole pixels")


func test_a_chip_too_big_to_fit_is_centred_not_tangent() -> void:
	var chip := _chip("Shift")
	_box.size = Vector2(16, 52)
	assert_false(chip.place_inside(_box, CORNER_TOP_LEFT))
	var r := Rect2(chip.position, chip.size)
	assert_ne(r.position.x, 0.0, "not on the left edge")
	assert_ne(r.end.x, _box.size.x, "not on the right edge")
