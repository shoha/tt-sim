extends GutTest

## The UI mix card 2 round 4 rulings on picks and what cannot act: a picture tile's and a card's
## pick ring stands 4 px in and lies over the picture (PickRingOverlay), a tile with no picture
## shows PlaceholderPicture, the Settings sections' three picks (IconRail.PickLook) and their
## alignment with the content column, the focused slider's ring at the track's ends, a field that
## cannot be edited goes hollow, an open plate's chevron points down, and the info disc is a lake.

var _host: Control


## WCAG contrast of two opaque colours.
static func _contrast(a: Color, b: Color) -> float:
	var la := _lum(a)
	var lb := _lum(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


static func _lum(c: Color) -> float:
	var lin := func(v: float) -> float: return (
		v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)
	)
	return 0.2126 * lin.call(c.r) + 0.7152 * lin.call(c.g) + 0.0722 * lin.call(c.b)


func before_each() -> void:
	_host = Control.new()
	_host.theme = ThemeColors.paper_theme()
	_host.size = Vector2(800, 600)
	add_child_autofree(_host)


func test_the_pick_ring_lies_over_the_picture_only_while_picked() -> void:
	var row := TileRow.new()
	row.photo_icons = true
	_host.add_child(row)
	var picture := ImageTexture.create_from_image(Image.create(40, 20, false, Image.FORMAT_RGB8))
	var tile := row.add_tile(&"meadow", "Meadow", "", "", picture)
	var overlay := tile.get_node(NodePath(String(PickRingOverlay.NODE_NAME))) as PickRingOverlay
	assert_not_null(overlay, "a photo tile carries the overlay")
	assert_eq(overlay.get_index(), tile.get_child_count() - 1, "drawn after the picture")
	assert_null(PickRingOverlay.ring_style(tile), "no ring at rest")
	tile.button_pressed = true
	var ring := PickRingOverlay.ring_style(tile)
	assert_not_null(ring, "the ring once picked")
	assert_gte(ring.ring_inset, 4, "the rim and 3 px of fill outside it")
	tile.disabled = true
	assert_null(PickRingOverlay.ring_style(tile), "none while it cannot act")


func test_a_picture_tile_with_no_picture_shows_the_placeholder() -> void:
	var row := TileRow.new()
	row.photo_icons = true
	_host.add_child(row)
	var tile := row.add_tile(&"plant", "Plant", "plant")
	var placeholder := tile.icon as PlaceholderPicture
	assert_not_null(placeholder, "never a glyph in a picture tile's shape")
	assert_eq(placeholder.initial, "P")
	assert_ne(placeholder.top, placeholder.low, "a two-tone gradient")
	assert_eq(placeholder.get_size(), Vector2(TileRow.placeholder_size(row.tile_min_size)))
	assert_lt(
		tile.get_theme_color(&"icon_disabled_color").a, 0.6, "a picture that cannot act fades"
	)


## Board item 103, "A: ink pill": the picked section is the ink pill round icon and word, the word
## cream on it at 4.5:1 or better, and nothing else (no folder tab, no well).
func test_the_section_rail_marks_its_pick_with_the_ink_pill() -> void:
	var rail := IconRail.new()
	rail.show_labels = true
	rail.focusable = true
	_host.add_child(rail)
	for id in ["Audio", "Graphics"]:
		rail.add_item(StringName(id), "volume", id)
	rail.select(&"Audio")
	var audio := rail._buttons[&"Audio"] as IconButton
	var word := (rail._items[&"Audio"] as Control).get_node(^"Word") as Label
	assert_eq(audio.theme_type_variation, &"RailTabGlyphActive", "the ink pill's glyph")
	assert_eq(word.theme_type_variation, &"RailLabelActive")
	assert_false(&"pick_look" in rail, "one treatment: no look to choose")
	var ink := ThemeColors.of(rail, ThemeColors.STATE)
	var cream := word.get_theme_color(&"font_color")
	assert_gte(_contrast(cream, ink), 4.5, "the picked word on the pill")
	rail.select(&"Graphics")
	assert_eq(word.theme_type_variation, &"RailLabel", "the word left behind goes back to the caption")
	assert_eq(audio.theme_type_variation, &"RailTabGlyph")


func test_settings_puts_its_sections_on_the_content_column() -> void:
	var menu: SettingsMenu = load("res://scenes/ui/settings_menu.tscn").instantiate()
	add_child_autofree(menu)
	await wait_process_frames(2)
	var rail := menu.section_rail
	assert_true(menu.header.rule.visible, "the faint rule under the title closes the header")
	assert_eq(rail.alignment, BoxContainer.ALIGNMENT_BEGIN, "not centred in the sheet")
	# The first chip (LABEL_CHIP_PAD past its word) starts on the cards' left edge (UI mix card 3).
	var margin := rail.get_parent() as MarginContainer
	var cards := margin.get_theme_constant(&"margin_left", SettingsLayout.CARDS_MARGIN)
	assert_eq(
		float(margin.get_theme_constant(&"margin_left")) - IconRail.LABEL_CHIP_PAD,
		float(cards),
		"the first chip starts where the cards start"
	)


func test_the_focused_slider_ring_holds_the_knob_at_either_end() -> void:
	var slider := HSlider.new()
	_host.add_child(slider)
	slider.size = Vector2(200, 26)
	var knob := float(slider.get_theme_icon(&"grabber_highlight").get_width())
	var rect := SliderFocus.rect_for(slider, slider.size)
	assert_almost_eq(rect.size.y, slider.size.y + 2.0 * SliderFocus.GROW_Y, 0.01, "taller")
	# The ring's round end is concentric with the knob at value 0 (its centre half a knob in).
	assert_almost_eq(rect.position.x + rect.size.y * 0.5, knob * 0.5, 0.01, "at 0")
	assert_almost_eq(rect.end.x - rect.size.y * 0.5, slider.size.x - knob * 0.5, 0.01, "at 1")


func test_a_field_that_cannot_be_edited_is_hollow() -> void:
	var field := InsetField.new()
	field.text = "KQ4X"
	_host.add_child(field)
	field.editable = false
	var box := field.get_theme_stylebox(&"read_only") as StyleBoxFlat
	assert_false(box.draw_center, "no fill")
	assert_eq(box.shadow_size, 0)
	assert_eq(
		field.get_theme_color(&"font_uneditable_color"),
		ThemeColors.of(field, ThemeColors.TEXT_OFF),
		"the warm soft ink"
	)


func test_an_open_plate_points_its_chevron_down() -> void:
	var plate := Plate.new()
	_host.add_child(plate)
	plate.setup("Rowan", 2)
	plate.set_tokens(PackedStringArray(["A", "B"]))
	plate.open = true
	var chevron := plate.find_child("Chevron", true, false) as TextureRect
	assert_eq(chevron.texture, IconButton.load_icon("chevron-down"))
	plate.open = false
	assert_eq(chevron.texture, IconButton.load_icon("chevron-right"))


func test_the_info_disc_is_a_lake() -> void:
	var disc := ThemeColors.paper_theme().get_stylebox(&"panel", &"GlyphDiscState") as StyleBoxFlat
	var lab := _lab(disc.bg_color)
	assert_lt(lab.z, -15.0, "b* below -15: blue, not grey")
	var success := ThemeColors.paper_theme().get_stylebox(&"panel", &"GlyphDiscSuccess")
	var other := _lab((success as StyleBoxFlat).bg_color)
	assert_almost_eq(lab.x, other.x, 4.0, "at its siblings' lightness")


func test_raised_controls_stand_off_the_parchment() -> void:
	var raised := _lab(ThemeColors.GLASS_ROLES[ThemeColors.SURFACE_RAISED])
	var ground := _lab(ThemeColors.GLASS_ROLES[ThemeColors.SURFACE])
	assert_gte(raised.x - ground.x, 6.0, "a pebble on the parchment is a clear step off it")


## CIELAB (D65) of an sRGB colour: L*, a*, b*.
func _lab(color: Color) -> Vector3:
	var lin := color.srgb_to_linear()
	var x := (0.4124 * lin.r + 0.3576 * lin.g + 0.1805 * lin.b) / 0.95047
	var y := 0.2126 * lin.r + 0.7152 * lin.g + 0.0722 * lin.b
	var z := (0.0193 * lin.r + 0.1192 * lin.g + 0.9505 * lin.b) / 1.08883
	var fx := _f(x)
	var fy := _f(y)
	var fz := _f(z)
	return Vector3(116.0 * fy - 16.0, 500.0 * (fx - fy), 200.0 * (fy - fz))


func _f(t: float) -> float:
	return pow(t, 1.0 / 3.0) if t > 0.008856 else 7.787 * t + 16.0 / 116.0
