extends GutTest

## The Settings chrome follows the mix (UI mix card 3): the header says changes apply at once and
## holds the search field, with no close X; the footer is More below at the left, then Reset this
## section as a ghost pebble and Done, the sheet's one sunflower pebble, at the right.

const MENU_SCENE := preload("res://scenes/ui/settings_menu.tscn")

var _menu: SettingsMenu


func before_each() -> void:
	_menu = MENU_SCENE.instantiate()
	add_child_autofree(_menu)


func test_done_is_the_only_primary_and_reset_is_a_ghost() -> void:
	assert_eq(_menu.done_button.kind, Pebble.Kind.PRIMARY)
	assert_eq(_menu.done_button.words, "Done")
	assert_eq(_menu.reset_button.kind, Pebble.Kind.GHOST)
	assert_eq(_menu.reset_button.words, "Reset this section")
	assert_eq(_menu.reset_button.icon_name, "restore")
	var primaries := 0
	for node in _menu.find_children("*", "Pebble", true, false):
		if (node as Pebble).kind == Pebble.Kind.PRIMARY:
			primaries += 1
	assert_eq(primaries, 1, "one bright fill per screen")


func test_footer_order() -> void:
	var names: Array = _menu.footer.get_children().map(
		func(node: Node) -> String: return String(node.name)
	)
	assert_eq(names, ["MoreBelow", "Spacer", "ResetButton", "DoneButton"])


func test_header_carries_the_title_caption_and_search_but_no_close() -> void:
	assert_eq(_menu.header.title_label.text, "Settings")
	assert_eq(_menu.header.caption_label.text, SettingsMenu.CAPTION)
	assert_null(_menu.header.close_button, "Done and Escape close the sheet")
	assert_true(_menu.search_box is InsetField)
	assert_true(_menu.search_box.search)


func test_done_closes_the_sheet() -> void:
	var state := {"closed": false}
	_menu.closed.connect(func() -> void: state.closed = true)
	_menu.done_button.pressed.emit()
	await wait_seconds(0.8)
	assert_true(state.closed, "Done closes the sheet")
