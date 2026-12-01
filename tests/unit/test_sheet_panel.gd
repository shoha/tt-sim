extends GutTest

## SheetPanel (scenes/ui/primitives/sheet_panel.gd): the cream sheet 32 px in, its 32 px heading
## over a 14 px caption, the close X a PebbleGhost, and close_requested.


func test_the_sheet_is_cream_and_thirty_two_in() -> void:
	for theme: Theme in [ThemeColors.paper_theme(), ThemeColors.glass_theme()]:
		var sheet := theme.get_stylebox("panel", &"SheetPanel") as StyleBoxFlat
		assert_eq(sheet.bg_color, ThemeColors.SHEET)
		assert_eq(sheet.content_margin_left, 32.0)
		assert_eq(sheet.content_margin_top, 32.0)
	var paper := ThemeColors.paper_theme()
	assert_eq(paper.get_font_size("font_size", &"Title"), 32, "the heading")
	assert_eq(paper.get_font_size("font_size", &"Caption"), 14, "the caption")


func test_setup_shows_the_caption_and_the_close_x() -> void:
	var sheet := SheetPanel.new()
	sheet.theme = ThemeColors.paper_theme()
	add_child_autofree(sheet)
	sheet.setup("Settings")
	assert_eq(sheet.title_label.text, "Settings")
	assert_false(sheet.caption_label.visible)
	assert_false(sheet.close_button.visible)
	sheet.setup("Settings", "Display, sound and controls", true)
	assert_true(sheet.caption_label.visible)
	assert_true(sheet.close_button.visible)
	assert_eq(sheet.close_button.kind, Pebble.Kind.GHOST, "the quiet control, never bare")
	watch_signals(sheet)
	sheet.close_button.pressed.emit()
	assert_signal_emitted(sheet, "close_requested")
	assert_not_null(sheet.body)
