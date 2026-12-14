extends GutTest

## SettingCard (scenes/ui/primitives/setting_card.gd): 72 px tall at least, 24 px in from each
## side, the name over the sentence, and the control centered on the card's middle (the owner's
## note of 2026-11-30).


func test_the_control_sits_on_the_cards_middle_with_the_padding() -> void:
	var toggle := CheckButton.new()
	var card := SettingCard.make("Show grid", "Lines over the board every five feet.", toggle)
	# In a column, as a screen lays its cards out. Round 1 sized a bare card before it entered
	# the tree: off the tree the theme has not reached the children, so the minimum it latched
	# (94, the engine's default CheckButton and panel) never shrank back to the themed 72.
	var column := VBoxContainer.new()
	column.theme = ThemeColors.paper_theme()
	column.size = Vector2(896, 0)
	column.add_child(card)
	add_child_autofree(column)
	await wait_process_frames(2)
	gut.p("setting card height %.1f" % card.size.y)
	assert_eq(card.size.y, SettingCard.HEIGHT, "a switch card with two lines is 72 px tall")
	var middle := card.size.y * 0.5
	var rect := Rect2(toggle.get_global_position() - card.get_global_position(), toggle.size)
	assert_almost_eq(rect.get_center().y, middle, 0.5, "the control on the card's middle")
	var panel := card.get_theme_stylebox(&"panel") as StyleBoxFlat
	assert_eq(panel.content_margin_left, 24.0)
	assert_eq(panel.content_margin_right, 24.0)
	assert_almost_eq(card.size.x - rect.end.x, 24.0, 0.5, "the control ends 24 px from the edge")
	assert_eq(card.title_label.theme_type_variation, &"H3")
	assert_eq(card.sentence_label.theme_type_variation, &"SettingSentence", "the caption in ink")


func test_a_long_sentence_wraps_to_two_lines_and_the_card_grows() -> void:
	var toggle := CheckButton.new()
	var words := (
		"Hints for every tool you pick, the keys that change it and the gestures that undo it,"
		+ " shown under the board while you work."
	)
	var card := SettingCard.make("Hints", words, toggle)
	var column := VBoxContainer.new()
	column.theme = ThemeColors.paper_theme()
	column.size = Vector2(640, 0)
	column.add_child(card)
	add_child_autofree(column)
	await wait_process_frames(3)
	var label := card.sentence_label
	gut.p("hints card %.1f tall, %d lines" % [card.size.y, label.get_line_count()])
	assert_eq(label.text_overrun_behavior, TextServer.OVERRUN_NO_TRIMMING, "never an ellipsis")
	assert_false(label.clip_text, "never cut")
	assert_eq(label.get_line_count(), 2, "two lines")
	assert_eq(label.get_visible_line_count(), label.get_line_count(), "every line shows")
	assert_gt(card.size.y, SettingCard.HEIGHT, "the card grows with its words")
	var rect := Rect2(toggle.get_global_position() - card.get_global_position(), toggle.size)
	assert_almost_eq(rect.get_center().y, card.size.y * 0.5, 0.5, "still on the middle")


func test_set_control_replaces_and_an_empty_sentence_hides() -> void:
	var card := SettingCard.make("Volume", "")
	add_child_autofree(card)
	assert_false(card.sentence_label.visible)
	var first := HSlider.new()
	var second := SegmentPills.new()
	card.set_control(first)
	card.set_control(second)
	assert_eq(card.control, second)
	assert_null(first.get_parent(), "the first control left the card")
	first.free()
