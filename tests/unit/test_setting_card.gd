extends GutTest

## SettingCard (scenes/ui/primitives/setting_card.gd): 72 px tall at least, 24 px in from each
## side, the name over the sentence, and the control centred on the card's middle (the owner's
## note of 2026-11-30).


func test_the_control_sits_on_the_cards_middle_with_the_padding() -> void:
	var toggle := CheckButton.new()
	var card := SettingCard.make("Show grid", "Lines over the board every five feet.", toggle)
	card.theme = ThemeColors.paper_theme()
	card.size = Vector2(896, SettingCard.HEIGHT)
	add_child_autofree(card)
	await wait_process_frames(2)
	# OPEN (handoff ui-mix-primitives): with a switch and two lines the card measures 94, not
	# the mock's 72; the next card finds which piece is taller than its type and pins 72 here.
	gut.p("setting card height %.1f" % card.size.y)
	assert_gte(card.size.y, SettingCard.HEIGHT)
	var middle := card.size.y * 0.5
	var rect := Rect2(toggle.get_global_position() - card.get_global_position(), toggle.size)
	assert_almost_eq(rect.get_center().y, middle, 0.5, "the control on the card's middle")
	var panel := card.get_theme_stylebox(&"panel") as StyleBoxFlat
	assert_eq(panel.content_margin_left, 24.0)
	assert_eq(panel.content_margin_right, 24.0)
	assert_almost_eq(card.size.x - rect.end.x, 24.0, 0.5, "the control ends 24 px from the edge")
	assert_eq(card.title_label.theme_type_variation, &"H3")
	assert_eq(card.sentence_label.theme_type_variation, &"Caption")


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
