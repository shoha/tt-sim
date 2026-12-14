extends GutTest

## IconRail keeps exactly one item active, reports clicks separately from
## selection changes, and forwards badge/enabled/visible to its buttons.


func _rail() -> IconRail:
	var rail := IconRail.new()
	rail.vertical = true
	add_child_autofree(rail)
	rail.add_item(&"sun", "sun", "Sun")
	rail.add_item(&"sky", "haze", "Sky")
	return rail


## A disc rail (the map tools' rail in the mix) of seven items with their keys, discs `side` across.
func _disc_rail(side: float) -> IconRail:
	var rail := IconRail.new()
	rail.vertical = true
	rail.show_labels = true
	rail.discs = true
	rail.item_size = side
	add_child_autofree(rail)
	for key in ["B", "P", "T", "K", "H", "U", "F"]:
		var id := StringName(key.to_lower())
		rail.add_item(id, "sun", "Tool " + key)
		rail.set_item_key(id, key)
	return rail


## The owner's note on board item 80: every key chip sits inside the rail with clear space, 4 px or
## more on screen at every item size and every Interface size, beside its disc and never on it.
func test_disc_keys_stand_inside_the_rail_at_every_size() -> void:
	var least_real := INF
	for side: float in [40.0, 44.0, 48.0, 52.0, 56.0]:
		var rail := _disc_rail(side)
		await wait_process_frames(2)
		for id: StringName in [&"b", &"k", &"f"]:
			var chip := rail.item_key_chip(id)
			assert_not_null(chip, "%s has its chip" % id)
			var cell := chip.get_parent() as Control
			var rect := Rect2(cell.position + chip.position, chip.size)
			var clear := minf(
				minf(rect.position.x, rail.size.x - rect.end.x),
				minf(rect.position.y, rail.size.y - rect.end.y)
			)
			assert_true(chip.is_clear_inside(KeyChip.CLEAR), "%s at %d: clear of its cell" % [id, side])
			var disc := rail._chip_of(cell)
			assert_false(disc.intersects(rect), "%s at %d: the chip is off its disc" % [id, side])
			for window: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
				for choice: int in InterfaceSize.CHOICES:
					var factor := InterfaceSize.factor_for(choice, window)
					var real := clear * InterfaceSize.physical_px(1.0, factor, window)
					least_real = minf(least_real, real)
		rail.queue_free()
	gut.p("least key chip clearance on screen: %.2f px" % least_real)
	assert_gte(least_real, KeyChip.FLOOR, "4 px or more on screen at every size")


func test_disc_rail_picks_with_an_ink_disc_and_an_ink_word() -> void:
	var rail := _disc_rail(48.0)
	rail.select(&"k")
	await wait_process_frames(2)
	var disc := rail._chip_of(rail._items[&"k"])
	assert_almost_eq(rail.chip_rect().get_center(), disc.get_center(), Vector2.ONE * 0.5)
	var word := (rail._items[&"k"] as Control).get_node("Word") as Label
	assert_eq(word.theme_type_variation, &"RailLabelPicked", "the picked word stays ink")
	# Round 1: a word set after a long first text kept that text's width and stood right of the
	# disc, out of the rail. It is centered under its disc, inside the cell, whatever came first.
	rail.set_item_word(&"k", "A long tooltip line that is wider than the whole rail")
	await wait_process_frames(1)
	rail.set_item_word(&"k", "Paint")
	await wait_process_frames(1)
	var button := rail._buttons[&"k"] as Control
	assert_almost_eq(word.get_rect().get_center().x, button.get_rect().get_center().x, 0.5, "centered")
	assert_lte(word.get_rect().end.x, rail.disc_cell_width(48.0), "inside its cell")


## Round 2's capture: the drawer fills its rail before the rail enters the tree, each word set after
## a long tooltip, and every word stood right of its disc ("Fire" under the card). In the tree after
## layout each word's center is within 1 px of its disc's and the word lies inside the rail.
func test_disc_words_filled_out_of_the_tree_stand_under_their_discs() -> void:
	var rail := IconRail.new()
	rail.vertical = true
	rail.show_labels = true
	rail.discs = true
	rail.item_size = 46.0
	for word: String in ["Biome", "Place", "Sculpt", "Paint", "Water", "Build", "Fire"]:
		var id := StringName(word.to_lower())
		rail.add_item(id, "sun", word + " (X): a long tooltip that also says what the tool does")
		rail.set_item_word(id, word)
		rail.set_item_key(id, word.left(1))
	var panel := PanelContainer.new()
	var column := VBoxContainer.new()
	panel.add_child(column)
	column.add_child(rail)
	add_child_autofree(panel)
	await wait_process_frames(2)
	var bounds := rail.get_global_rect().grow(0.5)
	for id: StringName in rail._items:
		var cell := rail._items[id] as Control
		var word := cell.get_node(^"Word") as Label
		var disc := rail.get_global_transform() * rail._chip_of(cell).get_center()
		var rect := word.get_global_rect()
		assert_almost_eq(rect.get_center().x, disc.x, 1.0, "%s: centered under its disc" % id)
		assert_true(bounds.encloses(rect), "%s: %s inside the rail %s" % [id, rect, bounds])


func test_select_marks_only_that_item_active() -> void:
	var rail := _rail()
	rail.select(&"sun")
	assert_true(rail._buttons[&"sun"].active)
	assert_false(rail._buttons[&"sky"].active)
	rail.select(&"sky")
	assert_false(rail._buttons[&"sun"].active)
	assert_true(rail._buttons[&"sky"].active)
	assert_eq(rail.selected, &"sky")


func test_selection_changed_emits_once_per_change() -> void:
	var rail := _rail()
	watch_signals(rail)
	rail.select(&"sun")
	rail.select(&"sun")
	assert_signal_emit_count(rail, "selection_changed", 1)


func test_click_emits_item_pressed_and_auto_selects() -> void:
	var rail := _rail()
	watch_signals(rail)
	rail._on_item_pressed(&"sky")
	assert_signal_emitted_with_parameters(rail, "item_pressed", [&"sky"])
	assert_eq(rail.selected, &"sky")


func test_click_on_active_item_reports_press_only() -> void:
	var rail := _rail()
	rail.select(&"sun")
	watch_signals(rail)
	rail._on_item_pressed(&"sun")
	assert_signal_emitted(rail, "item_pressed")
	assert_signal_not_emitted(rail, "selection_changed")


func test_auto_select_off_leaves_selection_to_host() -> void:
	var rail := _rail()
	rail.auto_select = false
	rail._on_item_pressed(&"sky")
	assert_eq(rail.selected, &"")


func test_deselect_clears_active() -> void:
	var rail := _rail()
	rail.select(&"sun")
	rail.deselect()
	assert_eq(rail.selected, &"")
	assert_false(rail._buttons[&"sun"].active)


func test_badge_enabled_visible_reach_the_item() -> void:
	var rail := _rail()
	rail.set_badge(&"sun", true)
	assert_true(rail._buttons[&"sun"].badge)
	rail.set_enabled(&"sky", false)
	assert_true(rail._buttons[&"sky"].disabled)
	rail.set_item_visible(&"sky", false)
	assert_false(rail._items[&"sky"].visible)
	assert_true(rail.has_item(&"sun"))
	assert_false(rail.has_item(&"nope"))


func _horizontal_rail() -> IconRail:
	var rail := IconRail.new()
	rail.show_labels = true
	add_child_autofree(rail)
	rail.add_item(&"audio", "volume", "Audio")
	rail.add_item(&"graphics", "photo", "Graphics")
	rail.add_item(&"grid", "grid-dots", "Grid")
	return rail


func _item_center_x(rail: IconRail, id: StringName) -> float:
	var item: Control = rail._items[id]
	return item.position.x + item.size.x / 2.0


## A rail resizes before it sorts its children, so a selection made before the
## first layout (the Settings menu selects in _ready) read every item at x = 0
## and left the underline at x = 18 under no item. It must land after the sort.
func test_indicator_lands_on_the_selected_item_after_the_first_sort() -> void:
	var rail := _horizontal_rail()
	rail.select(&"grid")
	await wait_process_frames(2)
	assert_gt(rail._items[&"grid"].position.x, 0.0, "items are laid out")
	assert_almost_eq(rail._indicator_pos, _item_center_x(rail, &"grid"), 0.5)


func test_indicator_follows_its_item_when_the_rail_resorts() -> void:
	var rail := _horizontal_rail()
	rail.select(&"grid")
	await wait_process_frames(2)
	var before := rail._indicator_pos
	rail.set_item_visible(&"audio", false)
	await wait_process_frames(2)
	assert_lt(rail._indicator_pos, before, "the item moved left, and the indicator with it")
	assert_almost_eq(rail._indicator_pos, _item_center_x(rail, &"grid"), 0.5)


func test_selection_change_slides_to_the_new_item() -> void:
	var rail := _horizontal_rail()
	rail.select(&"audio")
	await wait_process_frames(2)
	rail.select(&"graphics")
	assert_true(rail._indicator_tween != null and rail._indicator_tween.is_running())
	await wait_seconds(Constants.ANIM_PANE_SWAP + 0.1)
	assert_almost_eq(rail._indicator_pos, _item_center_x(rail, &"graphics"), 0.5)


func test_labels_mode_wraps_items_in_a_column() -> void:
	var rail := IconRail.new()
	rail.show_labels = true
	add_child_autofree(rail)
	rail.add_item(&"audio", "volume", "Audio")
	assert_true(rail._items[&"audio"] is VBoxContainer)
	assert_eq(rail._items[&"audio"].get_child(1).text, "Audio")
