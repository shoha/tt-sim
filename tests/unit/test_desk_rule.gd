extends GutTest

## DeskRule (scenes/ui/primitives/desk_rule.gd): only Desk, Primary, Pebble, picked pebbles,
## KeyChip and SeatDisc may sit on the desk's wood (docs/UI_TASTE.md, 2026-11-30). A desk laid
## with any other kind fails here.

var _desk: Control


func before_each() -> void:
	_desk = Control.new()
	_desk.theme = ThemeColors.glass_theme()
	add_child_autofree(_desk)


func _row() -> HBoxContainer:
	var row := HBoxContainer.new()
	_desk.add_child(row)
	return row


func test_the_allowed_kinds_keep_the_rule() -> void:
	var row := _row()
	for kind: Pebble.Kind in [
		Pebble.Kind.DESK, Pebble.Kind.PRIMARY, Pebble.Kind.QUIET, Pebble.Kind.PICKED
	]:
		row.add_child(Pebble.make("Words", "", kind))
	row.add_child(KeyChip.make("Q"))
	row.add_child(SeatDisc.make("Ann", 0))
	assert_eq(DeskRule.violations(_desk), PackedStringArray())


func test_a_ghost_pebble_on_the_wood_breaks_it() -> void:
	_row().add_child(Pebble.make("Got it", "", Pebble.Kind.GHOST))
	var found := DeskRule.violations(_desk)
	assert_eq(found.size(), 1)
	assert_string_contains(found[0], "GHOST")


func test_every_other_kind_on_the_wood_breaks_it() -> void:
	var row := _row()
	for control: Control in [CheckButton.new(), HSlider.new(), InsetField.new(), SegmentPills.new()]:
		row.add_child(control)
	var tile := Button.new()
	tile.theme_type_variation = &"PictureTile"
	row.add_child(tile)
	var words := Label.new()
	row.add_child(words)
	assert_eq(DeskRule.violations(_desk).size(), 5, str(DeskRule.violations(_desk)))


## Ruling 1 (round 4): a pebble on the wood that cannot act keeps a flat paper plate (no shadow),
## not the hollow form whose grain showed through its words; off the desk it stays hollow. Round
## 4c: the plate takes the live pebble's rest fill (never the brightest pill on the desk) and its
## words the sheet's one warm off ink on either leaf, 4.5:1 and more on the plate.
func test_a_disabled_pebble_on_the_wood_keeps_a_paper_plate() -> void:
	var on_wood := Pebble.make("Start play", "", Pebble.Kind.PRIMARY)
	_row().add_child(on_wood)
	var sheet := SheetPanel.new()
	_desk.add_child(sheet)
	var on_sheet := Pebble.make("Start play", "", Pebble.Kind.PRIMARY)
	sheet.body.add_child(on_sheet)
	assert_eq(DeskRule.mark(_desk), 1, "only the pebble on the wood")
	for pebble: Pebble in [on_wood, on_sheet]:
		pebble.disabled = true
	var plate := on_wood.get_theme_stylebox(&"disabled") as StyleBoxFlat
	assert_true(on_wood.on_desk)
	assert_true(plate.draw_center, "a filled plate")
	# A step deeper than the live pebble's rest fill, so off reads at a glance (ui-mix-build r4).
	var step := ThemeColors.of(on_wood, ThemeColors.SURFACE_HOVER)
	assert_eq(plate.bg_color, step, "the hover step of the live pebble's fill")
	assert_eq(plate.shadow_size, 0, "no lift")
	var hollow := on_sheet.get_theme_stylebox(&"disabled") as StyleBoxFlat
	assert_false(on_sheet.on_desk)
	assert_false(hollow.draw_center, "off the desk it stays hollow")
	var words := on_wood.get_theme_color(&"font_color", &"PebbleWordsOffDesk")
	var off_ink := (ThemeColors.PAPER_ROLES[ThemeColors.TEXT_OFF] as Color).lerp(ThemeColors.INK, 0.5)
	assert_true(words.is_equal_approx(off_ink), "half way from the sheet's off ink to the ink")
	assert_gte(MapPlaceholder.contrast(words, plate.bg_color), 4.5, "its words on the plate")
	assert_gt(words.r, words.g, "a warm soft ink (R above G)")
	on_wood.on_desk = false
	assert_false((on_wood.get_theme_stylebox(&"disabled") as StyleBoxFlat).draw_center)


func test_a_sheet_on_the_desk_holds_any_kind() -> void:
	var sheet := SheetPanel.new()
	_desk.add_child(sheet)
	sheet.body.add_child(CheckButton.new())
	sheet.body.add_child(Pebble.make("Got it", "", Pebble.Kind.GHOST))
	assert_eq(DeskRule.violations(_desk), PackedStringArray())
