extends GutTest

## The Settings menu drives its TabContainer from a labelled IconRail across the top (the six
## sections, the pick the ink pill, board item 103); the native tab bar
## is hidden, the strip is one keyboard stop, and the Display tab keeps its advanced rows reachable
## through unique names after the Foldout reparents them.

const MENU_SCENE := preload("res://scenes/ui/settings_menu.tscn")

var _menu: SettingsMenu


func before_each() -> void:
	_menu = MENU_SCENE.instantiate()
	add_child_autofree(_menu)


func test_rail_has_every_section_and_tab_bar_is_hidden() -> void:
	for spec in SettingsMenu.SECTIONS:
		assert_true(_menu.section_rail.has_item(StringName(spec[0])), spec[0])
	assert_eq(SettingsMenu.SECTIONS.size(), 6)
	assert_false(_menu.tab_container.tabs_visible)


func test_rail_selection_switches_tab() -> void:
	_menu.section_rail.select(&"Interface")
	var index: int = _menu.tab_container.get_node("Interface").get_index()
	assert_eq(_menu.tab_container.current_tab, index)


## The rail selects its first section in _ready, before it has laid out its
## items; the underline must still end up under that section.
func test_rail_underline_sits_under_the_selected_section() -> void:
	await wait_process_frames(3)
	var rail := _menu.section_rail
	assert_false(rail.selected.is_empty())
	assert_gt(rail._indicator_pos, 0.0)
	assert_almost_eq(rail._indicator_pos, rail._indicator_target(), 0.5)


func test_advanced_display_rows_keep_unique_names() -> void:
	assert_not_null(_menu.ssao_check)
	assert_not_null(_menu.renderer_method_option)
	var node: Node = _menu.ssao_check
	while node and not node is Foldout:
		node = node.get_parent()
	assert_true(node is Foldout, "the advanced rows stay inside their Foldout")


func test_the_strip_is_one_stop_and_the_arrows_move_the_pick() -> void:
	var rail := _menu.section_rail
	assert_true(rail.one_stop)
	rail.select(&"Display")
	var key := InputEventAction.new()
	key.action = &"ui_right"
	key.pressed = true
	rail._on_item_input(key, &"Display")
	assert_eq(rail.selected, &"Sound", "Right moves the pick")
	assert_eq((rail._buttons[&"Sound"] as Control).focus_mode, Control.FOCUS_ALL)
	assert_eq((rail._buttons[&"Display"] as Control).focus_mode, Control.FOCUS_CLICK)
	key.action = &"ui_left"
	rail._on_item_input(key, &"Sound")
	rail._on_item_input(key, &"Display")
	assert_eq(rail.selected, &"About", "Left wraps to the last")


func test_the_header_keeps_its_faint_rule_over_the_pill_strip() -> void:
	assert_true(_menu.header.rule.visible, "the faint rule under the title closes the header")
