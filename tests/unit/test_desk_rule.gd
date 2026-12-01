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


func test_a_sheet_on_the_desk_holds_any_kind() -> void:
	var sheet := SheetPanel.new()
	_desk.add_child(sheet)
	sheet.body.add_child(CheckButton.new())
	sheet.body.add_child(Pebble.make("Got it", "", Pebble.Kind.GHOST))
	assert_eq(DeskRule.violations(_desk), PackedStringArray())
