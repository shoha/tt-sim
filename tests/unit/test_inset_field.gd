extends GutTest

## InsetField (scenes/ui/primitives/inset_field.gd): the 40 px inset pill with a 2 px soft-ink
## rim that holds 3:1 on the sheet, on parchment and on the desk's lightest wood (the mock's
## table_kit LIGHT_WOOD and WOOD_LIT), no contact shadow, the search variant's room.

## The desk's lightest wood values (mock ui-table-mock table_kit.gd).
const LIGHT_WOOD := Color("#D0A46E")
const WOOD_LIT := Color("#C8915E")


func test_the_field_is_a_rimmed_well_with_no_shadow() -> void:
	for theme: Theme in [ThemeColors.paper_theme(), ThemeColors.glass_theme()]:
		var well := theme.get_stylebox("normal", &"InsetField") as StyleBoxFlat
		assert_eq(well.bg_color, ThemeColors.CARD_INSET)
		assert_eq(well.border_width_top, 2)
		assert_eq(well.shadow_size, 0, "a well does not press")
		assert_true(theme.get_stylebox("focus", &"InsetField") is FocusRingStyle)


func test_the_rim_holds_three_to_one_on_every_ground() -> void:
	for theme: Theme in [ThemeColors.paper_theme(), ThemeColors.glass_theme()]:
		var rim := (theme.get_stylebox("normal", &"InsetField") as StyleBoxFlat).border_color
		for ground: Color in [ThemeColors.SHEET, ThemeColors.PARCHMENT, LIGHT_WOOD, WOOD_LIT]:
			var ratio := SeatColours.contrast(rim, ground)
			assert_gte(ratio, 3.0, "rim %s on %s: %.2f" % [rim.to_html(), ground.to_html(), ratio])


func test_search_makes_room_for_its_magnifier() -> void:
	var field := InsetField.new()
	field.theme = ThemeColors.paper_theme()
	add_child_autofree(field)
	assert_eq(field.theme_type_variation, &"InsetField")
	assert_eq(field.custom_minimum_size.y, InsetField.HEIGHT)
	field.search = true
	assert_eq(field.theme_type_variation, &"InsetFieldSearch")
	var pad := field.get_theme_stylebox(&"normal").content_margin_left
	assert_gt(pad, InsetField.LENS_X + InsetField.LENS_R, "the words start past the lens")
	assert_not_null(field.get_theme_stylebox(&"panel", &"InsetFieldShade"), "the inner top shade")
