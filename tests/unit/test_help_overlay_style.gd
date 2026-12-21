extends GutTest

## The help overlay reads like the rest of the menus: the shared header, themed
## section headings and KeyChip key caps instead of a hand-built StyleBoxFlat.

const SCENE := preload("res://scenes/ui/help_overlay.tscn")
const CHIP_MIN_WIDTH := 140.0


func _overlay():
	var overlay = SCENE.instantiate()
	add_child_autofree(overlay)
	return overlay


func test_header_title_and_close_button() -> void:
	var overlay = _overlay()
	assert_eq(overlay.header.title_label.text, "Keyboard shortcuts")
	assert_not_null(overlay.header.close_button)


func test_one_section_header_variation_per_shortcut_section() -> void:
	var overlay = _overlay()
	# Camera, Tokens, Tools, Map building, General.
	assert_eq(_count_styled(overlay, "Label", &"SectionHeader"), 5)


func test_key_caps_use_the_key_chip_variation() -> void:
	var overlay = _overlay()
	assert_gt(_count_styled(overlay, "PanelContainer", &"KeyChip"), 10)
	var chip := _first_styled(overlay, "PanelContainer", &"KeyChip")
	assert_not_null(chip)
	assert_eq(chip.custom_minimum_size.x, CHIP_MIN_WIDTH)


func test_the_list_wraps_and_never_scrolls_sideways() -> void:
	var overlay = _overlay()
	await wait_physics_frames(3)
	var scroll: ScrollContainer = overlay.scroll
	assert_eq(scroll.horizontal_scroll_mode, ScrollContainer.SCROLL_MODE_DISABLED)
	assert_false(scroll.get_h_scroll_bar().visible, "no sideways scroll bar")
	var width := scroll.size.x
	var rows := 0
	for node in scroll.find_children("*", "HBoxContainer", true, false):
		var row := node as HBoxContainer
		if row.get_child_count() != 2 or not row.get_child(0) is PanelContainer:
			continue
		rows += 1
		assert_lte(row.size.x, width, "a row fits the list")
		var words := row.get_child(1) as Label
		assert_eq(words.autowrap_mode, TextServer.AUTOWRAP_WORD_SMART, "its words wrap")
		assert_lte(words.get_global_rect().end.x, scroll.get_global_rect().end.x + 0.5)
	assert_gt(rows, 30, "the rows were measured")


func test_a_greyed_rows_key_is_drawn_off() -> void:
	var overlay = _overlay()
	var row: HBoxContainer = overlay._create_shortcut_row("Sculpt (T)", "No sculpting here", true)
	add_child_autofree(row)
	var chip := row.get_child(0) as PanelContainer
	assert_eq(chip.theme_type_variation, &"KeyChipOff")
	assert_eq((chip.get_child(0) as Label).theme_type_variation, &"BodyOff")
	var live: HBoxContainer = overlay._create_shortcut_row("Place (P)", "Place props", false)
	add_child_autofree(live)
	assert_eq((live.get_child(0) as Control).theme_type_variation, &"KeyChip")
	var theme := load(ThemeColors.GLASS_THEME_PATH) as Theme
	assert_true(theme.has_stylebox("panel", "KeyChipOff"), "the off chip is a theme variation")


func test_f1_closes_open_help_overlay() -> void:
	UiMotion.user_reduce = true
	var overlays_before := UIManager.get_overlay_count()
	UIManager.open_help()
	await wait_process_frames(2)
	assert_true(is_instance_valid(UIManager._help_overlay), "help overlay opened")
	assert_true(AnimatedCanvasLayerPanel.any_open(), "help overlay is on modal stack")
	assert_eq(UIManager.get_overlay_count(), overlays_before + 1, "help registered in overlay stack")
	var f1 := InputEventKey.new()
	f1.keycode = KEY_F1
	f1.pressed = true
	UIManager._help_overlay._unhandled_input(f1)
	assert_true(UIManager._help_closing, "F1 starts closing the open help overlay")
	await wait_seconds(0.35)
	assert_null(UIManager._help_overlay, "help overlay closed cleanly")
	assert_eq(UIManager.get_overlay_count(), overlays_before, "help unregistered from overlay stack")
	assert_false(AnimatedCanvasLayerPanel.any_open(), "help removed from modal stack")
	UiMotion.user_reduce = false


func _count_styled(node: Node, type: String, variation: StringName) -> int:
	var total := 1 if _matches(node, type, variation) else 0
	for child in node.get_children():
		total += _count_styled(child, type, variation)
	return total


func _first_styled(node: Node, type: String, variation: StringName) -> Control:
	if _matches(node, type, variation):
		return node as Control
	for child in node.get_children():
		var found := _first_styled(child, type, variation)
		if found != null:
			return found
	return null


func _matches(node: Node, type: String, variation: StringName) -> bool:
	if not (node is Control) or not node.is_class(type):
		return false
	return (node as Control).theme_type_variation == variation
