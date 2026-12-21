extends GutTest

## The mix's material (themes/painted_theme_base.gd; docs/THEME_GUIDE.md) against
## docs/UI_TASTE.md: every role on both leaves (paper the sheet, glass the pebble), contrast for
## every text pair at the sizes used (C6: 4.5:1 for text, 3:1 for focus rings, tracks, segment
## rims and switches), the pebble's words checked on the parchment and over white, black and a
## mid-green board, ink selection with cream words, sunflower the one fill with ink words in
## every state (C5, G2), focus as the ink offset double ring, never sky, the four type sizes in
## Urbanist with Inter's tabular figures (T1-T4) and tinted neutrals (C3).

const TEXT := 4.5
const GLYPH := 3.0
const WHITE := Color(1, 1, 1)
const BLACK := Color(0, 0, 0)
## The board under a pebble: mid green grass at the board's mean value (V 0.65).
const BOARD_GREEN := Color("#6E8F4A")
const URBANIST := "res://assets/fonts/urbanist/Urbanist-Text.ttf"
const INTER := "res://assets/fonts/Inter-VariableFont_opsz,wght.ttf"
const KIT := "res://themes/painted_theme_kit.gd"

var paper: Theme
var glass: Theme


func before_all() -> void:
	paper = ThemeColors.paper_theme()
	glass = ThemeColors.glass_theme()


func test_both_leaves_carry_every_role() -> void:
	for role: StringName in ThemeColors.PAPER_ROLES:
		assert_true(ThemeColors.GLASS_ROLES.has(role), "glass maps %s" % role)
		assert_eq(paper.get_color(role, ThemeColors.TYPE), ThemeColors.PAPER_ROLES[role])
		assert_eq(glass.get_color(role, ThemeColors.TYPE), ThemeColors.GLASS_ROLES[role])


func test_paper_is_the_sheet_and_glass_the_opaque_pebble() -> void:
	assert_eq(ThemeColors.PAPER_ROLES[ThemeColors.SURFACE], ThemeColors.SHEET)
	assert_eq(ThemeColors.GLASS_ROLES[ThemeColors.SURFACE], ThemeColors.PARCHMENT)
	for role: StringName in ThemeColors.GLASS_ROLES:
		if role in [ThemeColors.EDGE, ThemeColors.SHADOW]:
			continue
		assert_eq(ThemeColors.GLASS_ROLES[role].a, 1.0, "the pebble is opaque: %s" % role)
	assert_eq(ThemeColors.GLASS_ROLES[ThemeColors.TEXT], ThemeColors.INK, "ink words on it")


func test_no_token_is_a_pure_gray() -> void:
	for roles: Dictionary in [ThemeColors.PAPER_ROLES, ThemeColors.GLASS_ROLES]:
		for role: StringName in roles:
			var color: Color = roles[role]
			var gray := is_equal_approx(color.r, color.g) and is_equal_approx(color.g, color.b)
			assert_false(gray, "%s is tinted" % role)


func test_sheet_text_pairs_hold_contrast() -> void:
	_check_pairs(ThemeColors.PAPER_ROLES, [WHITE])
	var tooltip := _contrast(ThemeColors.SHEET, ThemeColors.INK)
	assert_gt(tooltip, TEXT, "tooltip cream on ink")


func test_pebble_text_pairs_hold_contrast_over_any_board() -> void:
	_check_pairs(ThemeColors.GLASS_ROLES, [WHITE, BLACK, BOARD_GREEN])


func test_the_default_button_is_quiet_and_primary_is_sunflower() -> void:
	for theme: Theme in [paper, glass]:
		var roles := _roles_of(theme)
		var accent: Color = roles[ThemeColors.ACCENT]
		assert_eq(accent, ThemeColors.SUNFLOWER, "sunflower is the one fill")
		var normal := theme.get_stylebox("normal", "Button") as StyleBoxFlat
		var primary := theme.get_stylebox("normal", "Primary") as StyleBoxFlat
		assert_ne(normal.bg_color, accent, "an unthemed Button never takes the fill")
		assert_eq(primary.bg_color, accent, "Primary is the accent fill")
		assert_eq(theme.get_color("font_color", "Primary"), ThemeColors.INK, "ink words on it")
		assert_eq(theme.get_type_variation_base("Primary"), &"Button")
		for variation in ["Ghost", "Danger", "Secondary"]:
			assert_eq(theme.get_type_variation_base(variation), &"Button", variation)
		for variation in ["Sheet", "Inset"]:
			assert_eq(theme.get_type_variation_base(variation), &"PanelContainer", variation)
		var option := theme.get_stylebox("normal", "OptionButton") as StyleBoxFlat
		assert_ne(option.bg_color, accent, "a dropdown is a field, not a fill (G2)")
	for step in [ThemeColors.SUNFLOWER, ThemeColors.SUNFLOWER_HOVER, ThemeColors.SUNFLOWER_PRESS]:
		var ratio := _contrast(ThemeColors.INK, step)
		assert_gt(ratio, TEXT, "ink on sunflower %s: %.2f" % [step.to_html(false), ratio])
	assert_lt(
		_luminance(ThemeColors.SUNFLOWER_PRESS),
		_luminance(ThemeColors.SUNFLOWER_HOVER),
		"press deeper than hover"
	)
	assert_lt(
		_luminance(ThemeColors.SUNFLOWER_HOVER), _luminance(ThemeColors.SUNFLOWER), "hover deepens"
	)


func test_every_interactive_type_has_the_offset_ring() -> void:
	for theme: Theme in [paper, glass]:
		for type in ["Button", "Primary", "LineEdit", "OptionButton", "CheckBox", "CheckButton"]:
			var focus := theme.get_stylebox("focus", type) as FocusRingStyle
			assert_not_null(focus, "%s focus is the offset double ring (I1)" % type)
		for type in ["Card", "Tile"]:
			assert_not_null(theme.get_stylebox("focus", type) as FocusRingStyle, type)


## Focus is ink as an offset double ring: a 2 px cream gap, then 2 px of ink, outside the
## control. Never the fill, never a blue (state marks are not blue), and the ring
## tells focus from an ink selection by its shape.
func test_focus_is_the_ink_offset_double_ring() -> void:
	for theme: Theme in [paper, glass]:
		var roles := _roles_of(theme)
		var focus: Color = roles[ThemeColors.FOCUS]
		assert_eq(focus, ThemeColors.INK, "the ring is ink")
		assert_ne(focus, roles[ThemeColors.ACCENT], "focus is not the primary fill")
		assert_lt(focus.b, focus.g, "never sky")
		var ring := theme.get_stylebox("focus", "Button") as FocusRingStyle
		assert_eq(ring.ring_color, focus)
		assert_eq(ring.gap_color, ThemeColors.SHEET, "a cream gap")
		# 3 px of ink, so the ring holds 3:1 on a 1:1 crop at 720.
		assert_eq(ring.ring_width, 3)
		assert_eq(ring.gap_width, 1)
		assert_eq(ring.expand_margin_left, 4.0, "the whole ring stands outside the control")
		assert_eq(ring.expand_margin_bottom, 4.0)
	# The pair reads against what lies behind it: the ink on the sheet, the sky and light grass;
	# the cream on a dark board; and against the control: the cream gap beside an ink fill or a
	# sunflower button.
	for back: Color in [ThemeColors.SHEET, ThemeColors.SKY_TOP, ThemeColors.PARCHMENT, WHITE]:
		var ratio := _contrast(ThemeColors.INK, back)
		assert_gt(ratio, GLYPH, "ink ring on %s: %.2f" % [back.to_html(false), ratio])
	for back: Color in [BLACK, Color("#2F4A2A"), ThemeColors.INK]:
		var ratio := _contrast(ThemeColors.SHEET, back)
		assert_gt(ratio, GLYPH, "cream gap on %s: %.2f" % [back.to_html(false), ratio])
	var gap_ink := _contrast(ThemeColors.SHEET, ThemeColors.INK)
	assert_gt(gap_ink, GLYPH, "the two bands part from each other: %.2f" % gap_ink)


## The unfilled slider track and both switch states hold 3:1 on the surfaces they sit on
## (sheets, raised rows, hovered rows, cards), and the knob holds 3:1 on either track.
func test_tracks_and_switches_hold_glyph_contrast() -> void:
	for roles: Dictionary in [ThemeColors.PAPER_ROLES, ThemeColors.GLASS_ROLES]:
		for surface in [
			ThemeColors.SURFACE,
			ThemeColors.SURFACE_RAISED,
			ThemeColors.SURFACE_HOVER,
			ThemeColors.SURFACE_INSET,
		]:
			for track in [ThemeColors.TRACK, ThemeColors.STATE]:
				var ratio := _contrast(roles[track], roles[surface])
				assert_gt(ratio, GLYPH, "%s on %s: %.2f" % [track, surface, ratio])
		for track in [ThemeColors.TRACK, ThemeColors.STATE]:
			var knob := _contrast(roles[ThemeColors.ON_STATE], roles[track])
			assert_gt(knob, GLYPH, "switch knob on %s: %.2f" % [track, knob])
	for theme: Theme in [paper, glass]:
		var roles := _roles_of(theme)
		var slider := theme.get_stylebox("slider", "HSlider") as StyleBoxFlat
		assert_eq(slider.bg_color, roles[ThemeColors.TRACK], "the slider track is the track role")
		assert_eq(roles[ThemeColors.TRACK], ThemeColors.TRACK_INK)
		assert_eq(theme.get_constant("icon_max_width", "CheckButton"), 0, "no 20 px cap")
		var switch := theme.get_icon("unchecked", "CheckButton")
		assert_eq(switch.get_size(), Vector2(52, 28), "the mix's switch is 52x28")


## What is picked is ink: tiles, rows and segments fill with ink and take cream words (4.5:1 at
## rest and hovered), never a ring of their own (the ring is focus).
func test_selection_is_an_ink_fill_with_cream_words() -> void:
	for theme: Theme in [paper, glass]:
		var roles := _roles_of(theme)
		assert_eq(roles[ThemeColors.SELECTED], ThemeColors.INK)
		assert_eq(roles[ThemeColors.STATE], ThemeColors.INK)
		var picked := theme.get_stylebox("pressed", "Tile") as StyleBoxFlat
		assert_eq(picked.bg_color, roles[ThemeColors.SELECTED])
		assert_eq(picked.border_color, roles[ThemeColors.SELECTED], "no ring: the ring is focus")
		assert_eq(theme.get_color("font_pressed_color", "Tile"), roles[ThemeColors.ON_SELECTED])
		var row := theme.get_stylebox("selected", "ItemList") as StyleBoxFlat
		assert_eq(row.bg_color, roles[ThemeColors.SELECTED])
		var segment := theme.get_stylebox("pressed", "SegmentTab") as StyleBoxFlat
		assert_eq(segment.bg_color, roles[ThemeColors.SELECTED])
		for fill in [ThemeColors.SELECTED, ThemeColors.SELECTED_HOVER]:
			var ratio := _contrast(roles[ThemeColors.ON_SELECTED], roles[fill])
			assert_gt(ratio, TEXT, "cream on %s: %.2f" % [fill, ratio])


## One rule for a pick: a picked rail tool or tab is the ink pebble with a cream glyph
## and key; a picked card or row wears an ink ring on its own edge over its rest fill, never a
## dark fill, and keeps its ink words.
func test_a_small_pick_fills_with_ink_and_a_card_or_row_pick_is_a_ring() -> void:
	for theme: Theme in [paper, glass]:
		var roles := _roles_of(theme)
		var ink: Color = roles[ThemeColors.SELECTED]
		var pebble := theme.get_stylebox("normal", "IconButtonActive") as StyleBoxFlat
		assert_eq(pebble.bg_color, roles[ThemeColors.STATE], "an ink pebble")
		var glyph := theme.get_color("icon_normal_color", "IconButtonActive")
		assert_eq(glyph, roles[ThemeColors.ON_STATE], "a cream glyph")
		assert_eq(theme.get_type_variation_base("RailIconActive"), &"IconButtonActive")
		assert_eq(theme.get_color("font_color", "RailKeyActive"), roles[ThemeColors.ON_STATE])
		assert_eq(theme.get_color("font_color", "RailKey"), roles[ThemeColors.TEXT], "ink keys")
		var row_rest := theme.get_stylebox("normal", "ListRow") as StyleBoxFlat
		var row_picked := theme.get_stylebox("pressed", "ListRow") as StyleBoxFlat
		assert_eq(row_picked.bg_color, row_rest.bg_color, "ListRow: no dark fill")
		assert_eq(row_picked.border_color, ink, "ListRow: an ink ring")
		assert_gte(row_picked.border_width_top, 2, "ListRow: a ring that reads")
		# A card's and a picture tile's pick is the ring INSIDE the edge: its rest box
		# under an ink ring standing in from the edge, so it never reads as the focus ring outside.
		for variation in ["Card", "PictureTile"]:
			var rest := theme.get_stylebox("normal", variation) as StyleBoxFlat
			var picked := theme.get_stylebox("pressed", variation) as PickRingStyle
			assert_not_null(picked, "%s: the inside ring" % variation)
			assert_eq(picked.base.bg_color, rest.bg_color, "%s: no dark fill" % variation)
			assert_eq(picked.ring_color, ink, "%s: an ink ring" % variation)
			assert_gte(picked.ring_width, 2, "%s: a ring that reads" % variation)
			# The 1 px rim, then a band of the fill 3 px wide, then the ring,
			# laid over the picture's frame by PickRingOverlay.
			assert_gte(picked.ring_inset, 4, "%s: a band of fill outside the ring" % variation)
			assert_true(picked.over_content, "%s: the ring over the picture" % variation)
		assert_eq(
			theme.get_color("font_pressed_color", "PictureTile"),
			roles[ThemeColors.TEXT],
			"a picture tile's words stay ink under its ring pick"
		)
		assert_eq(
			theme.get_color("icon_pressed_color", "PictureTile"),
			Color.WHITE,
			"a picture is never tinted"
		)
		assert_lt(
			theme.get_color("icon_disabled_color", "PictureTile").a,
			0.6,
			"a picture that cannot be picked fades toward the paper (ruling 4)"
		)
		assert_eq(theme.get_color("font_pressed_color", "ListRow"), roles[ThemeColors.TEXT])


## Big sheets are cream on both leaves (a drawer's pane, the token browser), fields are rimmed
## pebbles whose edge holds 3:1 on the sheet and in the well, and the undo, redo and save pebbles
## are parchment with the rim; Save's unsaved state is the sunflower fill.
func test_sheets_are_cream_and_fields_and_pebbles_are_rimmed() -> void:
	for theme: Theme in [paper, glass]:
		var roles := _roles_of(theme)
		assert_eq(roles[ThemeColors.PANE], ThemeColors.SHEET)
		for variation in ["DrawerPanelLeft", "DrawerCardRight", "DrawerCardFloat"]:
			var pane := theme.get_stylebox("panel", variation) as StyleBoxFlat
			assert_eq(pane.bg_color, ThemeColors.SHEET, "%s: cream" % variation)
		var sheet := theme.get_stylebox("panel", "PanelContainer") as StyleBoxFlat
		assert_eq(sheet.bg_color, ThemeColors.SHEET, "the default sheet is cream")
		var well := theme.get_stylebox("normal", "LineEdit") as StyleBoxFlat
		assert_gte(well.border_width_left, 1, "a field has a rim")
		for ground in [roles[ThemeColors.PANE], roles[ThemeColors.SURFACE_INSET]]:
			var ratio := _contrast(well.border_color, ground)
			assert_gte(ratio, 3.0, "the field's rim on %s: %.2f" % [ground.to_html(false), ratio])
		var pebble := theme.get_stylebox("normal", "IconPebble") as StyleBoxFlat
		assert_eq(pebble.bg_color, roles[ThemeColors.SURFACE_RAISED])
		assert_gt(pebble.border_width_top, 0, "the pebble's rim")
		var sunny := theme.get_stylebox("normal", "IconPrimary") as StyleBoxFlat
		assert_eq(sunny.bg_color, roles[ThemeColors.ACCENT])
		assert_eq(theme.get_color("icon_normal_color", "IconPrimary"), roles[ThemeColors.ON_ACCENT])


## Selected text in a field sits on the SELECTION role: opaque, so the well cannot muddy it,
## ink's hue washed pale (lake's tint left with the blue marks), and the field's ink holds
## 4.5:1 on it on both leaves.
func test_text_selection_is_a_pale_ink_tint() -> void:
	for theme: Theme in [paper, glass]:
		var roles := _roles_of(theme)
		var selection: Color = roles[ThemeColors.SELECTION]
		assert_eq(selection.a, 1.0, "opaque")
		assert_almost_eq(selection.h, ThemeColors.INK.h, 0.06, "ink's hue")
		for type in ["LineEdit", "TextEdit"]:
			assert_eq(theme.get_color("selection_color", type), selection, type)
		var ratio := _contrast(roles[ThemeColors.TEXT], selection)
		assert_gt(ratio, TEXT, "text on the selection: %.2f" % ratio)
		assert_gt(_luminance(selection), 0.6, "pale")


## The room code: Urbanist's figures are proportional (no tnum), so the code takes the numeric
## role, Inter with tnum; the code is lowercase base 36, so its 0 and o differ.
func test_the_room_code_reads_aloud() -> void:
	var code := paper.get_font("font", "Code") as FontVariation
	assert_eq(code.base_font, load(INTER))
	var size := paper.get_font_size("font_size", "Code")
	var advances := {}
	for digit in "0123456789":
		advances[code.get_string_size(digit, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x] = true
	assert_eq(advances.size(), 1, "every figure one advance (tabular): %s" % [advances.keys()])
	var zero := code.get_string_size("0", HORIZONTAL_ALIGNMENT_LEFT, -1, size)
	var o := code.get_string_size("o", HORIZONTAL_ALIGNMENT_LEFT, -1, size)
	assert_eq(zero.y, o.y, "one line box")
	assert_eq(LobbyCode.ALPHABET, LobbyCode.ALPHABET.to_lower(), "no capital O beside the 0")
	# Every label whose figures tick or must align draws them at one advance.
	var numeric_types := ["Count", "PebbleCountLabel", "SettingValue", "ValueChip", "WashField"]
	numeric_types.append_array(["Numeric", "CaptionNumeric"])
	for type: String in numeric_types:
		var face := paper.get_font("font", type) as FontVariation
		assert_eq(face.base_font, load(INTER), "%s takes the numeric role" % type)
		var widths := {}
		for digit in "0123456789":
			widths[face.get_string_size(digit, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x] = true
		assert_eq(widths.size(), 1, "%s figures tabular: %s" % [type, widths.keys()])


## The readouts that tick while watched take the numeric role: a slider row's readout, the frame
## overlay and the biome designer's budget line (Urbanist's own figures are proportional).
func test_ticking_readouts_take_the_numeric_role() -> void:
	# The readout sits in a stacked row's head line, over its slider (PropertyRow._build_row).
	var row := PropertyRow.new()
	row.show_slider = true
	row.stacked = true
	row.show_readout = true
	add_child_autofree(row)
	var readout := row.find_child("Readout", true, false) as Label
	assert_not_null(readout, "a stacked readout row builds its readout")
	if readout != null:
		assert_eq(readout.theme_type_variation, &"Numeric")
	var overlay := FileAccess.get_file_as_string("res://scenes/states/playing/performance_overlay.gd")
	assert_string_contains(overlay, "_label.theme_type_variation = &\"Numeric\"")
	var meter := FileAccess.get_file_as_string("res://scenes/ui/biome_designer/budget_meter.gd")
	assert_string_contains(meter, "_label.theme_type_variation = &\"CaptionNumeric\"")


## One family: every role is Urbanist but the numeric roles (Inter, tnum), at the chosen weights;
## titles are the lighter set: wordmark 700, title 650, heading 600.
func test_every_role_is_urbanist_at_its_weight() -> void:
	var weights := {
		Wordmark = 700, Title = 650, Heading = 600, Label = 500, Body = 500, Caption = 600,
		CaptionStrong = 700, Button = 700, H3 = 800, PebbleWords = 700, RailLabelPicked = 700,
	}
	var numeric := {Count = 700, Code = 600, SettingValue = 600, ValueChip = 600}
	for theme: Theme in [paper, glass]:
		for type: String in weights:
			var face := theme.get_font("font", type) as FontVariation
			assert_eq(face.base_font, load(URBANIST), type)
			assert_eq(face.variation_opentype.get(_tag("wght")), float(weights[type]), type)
		for type: String in numeric:
			var face := theme.get_font("font", type) as FontVariation
			assert_eq(face.base_font, load(INTER), type)
			assert_eq(face.variation_opentype.get(_tag("wght")), float(numeric[type]), type)
		for type: StringName in theme.get_font_type_list():
			for item: StringName in theme.get_font_list(type):
				var base := (theme.get_font(item, type) as FontVariation).base_font
				assert_true(base in [load(URBANIST), load(INTER)], "%s %s" % [type, item])


## Every figure is Inter's: Urbanist's 1 read as an l at caption size, so each Urbanist face is
## built on a file with no digits and carries Inter one step lighter behind it, trimmed so a line
## with a digit keeps the face's line box. Shaping "F11 of 4" in any Urbanist role takes the
## letters from Urbanist and the 1s and the 4 from Inter.
func test_every_figure_in_an_urbanist_face_is_inter() -> void:
	var kit := load(KIT)
	var urbanist := load(URBANIST) as FontFile
	for ch in "0123456789":
		assert_false(urbanist.has_char(ch.unicode_at(0)), "Urbanist-Text has no %s" % ch)
	assert_true(urbanist.has_char("l".unicode_at(0)), "but keeps its letters")
	var ts := TextServerManager.get_primary_interface()
	for theme: Theme in [paper, glass]:
		for type: StringName in theme.get_font_type_list():
			for item: StringName in theme.get_font_list(type):
				var face := theme.get_font(item, type) as FontVariation
				if face.base_font != urbanist:
					continue
				var label := "%s %s" % [type, item]
				assert_eq(face.fallbacks.size(), 1, label)
				var digits := face.fallbacks[0] as FontVariation
				assert_eq(digits.base_font, load(INTER), label)
				var wght: float = face.variation_opentype.get(_tag("wght"))
				assert_eq(
					digits.variation_opentype.get(_tag("wght")), wght + kit.DIGIT_WGHT_STEP, label
				)
		for size: int in kit.LINE_BOX:
			var face := theme.get_font("font", &"Caption") as FontVariation
			var line := TextLine.new()
			line.add_string("F11 of 4", face, size)
			var bare := TextLine.new()
			bare.add_string("Fll of", face, size)
			assert_eq(line.get_size().y, bare.get_size().y, "a digit keeps the %d px line" % size)
			var faces := ""
			for glyph in ts.shaped_text_get_glyphs(line.get_rid()):
				faces += "U" if glyph.font_rid == face.get_rids()[0] else "I"
			assert_eq(faces, "UIIUUUUI", "F11 of 4 at %d: letters Urbanist, figures Inter" % size)


## Pebble words stay centered: every role's capitals sit on its line box's middle (within a
## px of rounding) at the size it is drawn at, and Pebble and SeatDisc center by the cap height
## the kit uses, which matches Urbanist's drawn H.
func test_capitals_centered_in_every_line_box() -> void:
	var kit := load("res://themes/painted_theme_kit.gd")
	assert_eq(Pebble.CAP, kit.CAP_URBANIST, "Pebble centers by Urbanist's cap height")
	assert_eq(SeatDisc.CAP, kit.CAP_URBANIST, "SeatDisc too")
	var ts := TextServerManager.get_primary_interface()
	var rid: RID = (load(URBANIST) as FontFile).get_rids()[0]
	var px := Vector2i(200, 0)
	var glyph := ts.font_get_glyph_index(rid, 200, "H".unicode_at(0), 0)
	ts.font_render_glyph(rid, px, glyph)
	var drawn := -ts.font_get_glyph_offset(rid, px, glyph).y / 200.0
	assert_almost_eq(drawn, kit.CAP_URBANIST, 0.015, "the drawn H")
	var sizes := {Wordmark = 32, Title = 32, Heading = 22, Body = 16, Caption = 14, Count = 16}
	for type: String in sizes:
		var face := paper.get_font("font", type) as FontVariation
		var size: int = sizes[type]
		var cap: float = kit.CAP_INTER if face.base_font == load(INTER) else kit.CAP_URBANIST
		var box := face.get_height(size)
		assert_almost_eq(box, float(kit.LINE_BOX[size]), 1.0, "%s keeps its line box" % type)
		var cap_mid := face.get_ascent(size) - cap * size * 0.5
		assert_almost_eq(cap_mid, box * 0.5, 1.0, "%s capitals on the middle" % type)


## The four sizes: heading 32 (a screen's title, the wordmark), title 22 (a section heading),
## body 16 (words and a control's words), caption 14; soft words never under 600.
func test_type_scale() -> void:
	assert_eq(paper.default_font_size, 16, "the default Label is body 16 (T4)")
	assert_eq(paper.get_font_size("font_size", "Label"), 16)
	var sizes := {Wordmark = 32, Title = 32, Heading = 22, Body = 16, Caption = 14}
	for type: String in sizes:
		assert_eq(paper.get_font_size("font_size", type), sizes[type], type)
	assert_eq(paper.get_font_size("font_size", "Button"), 16, "a control's words are body size")
	var weights := {Title = 650, Heading = 600, Caption = 600, BodyOff = 600, Button = 700}
	for theme: Theme in [paper, glass]:
		assert_eq((theme.default_font as FontVariation).base_font, load(URBANIST), "Urbanist")
		for type: String in weights:
			var face := theme.get_font("font", type) as FontVariation
			assert_eq(face.base_font, load(URBANIST), type)
			assert_eq(face.variation_opentype.get(_tag("wght")), float(weights[type]), type)
	var used := {}
	for theme: Theme in [paper, glass]:
		for type: StringName in theme.get_font_size_type_list():
			for item: StringName in theme.get_font_size_list(type):
				used[theme.get_font_size(item, type)] = true
	for size: int in used:
		assert_true(size in [32, 22, 16, 14], "a size off the scale: %d" % size)


## A disabled Framed button (New map's Generate when refused) drops its fill, shadow and firm
## frame to go hollow with muted track-role words and icon, unmistakably disabled beside live
## raised buttons while holding 4.5:1 text contrast on paper (C6).
func test_framed_disabled_is_hollow_and_dimmer_while_readable() -> void:
	for theme: Theme in [paper, glass]:
		var roles := _roles_of(theme)
		var normal := theme.get_stylebox("normal", "Framed") as StyleBoxFlat
		var disabled := theme.get_stylebox("disabled", "Framed") as StyleBoxFlat
		assert_true(normal.draw_center, "live Framed has a fill")
		assert_gt(normal.shadow_size, 0, "live Framed lifts")
		assert_eq(normal.border_color, roles[ThemeColors.TRACK])
		assert_false(disabled.draw_center, "disabled Framed is hollow")
		assert_eq(disabled.shadow_size, 0, "disabled Framed is flat")
		assert_eq(disabled.border_color, roles[ThemeColors.EDGE], "faint rim when disabled")
		assert_ne(disabled.border_color, normal.border_color)
		assert_eq(theme.get_color("font_disabled_color", "Framed"), roles[ThemeColors.TRACK])
		assert_eq(theme.get_color("icon_disabled_color", "Framed"), roles[ThemeColors.TRACK])
	var paper_surface: Color = ThemeColors.PAPER_ROLES[ThemeColors.SURFACE]
	var live_ratio := _contrast(paper.get_color("font_color", "Framed"), paper_surface)
	var off_ratio := _contrast(paper.get_color("font_disabled_color", "Framed"), paper_surface)
	assert_gte(off_ratio, TEXT, "disabled Framed words hold 4.5:1 on paper: %.2f" % off_ratio)
	assert_lt(off_ratio, live_ratio, "disabled Framed words are visibly dimmer than live")


func _check_pairs(roles: Dictionary, grounds: Array) -> void:
	# Text, captions and the focus ring sit on every surface; state, danger and success text
	# on sheets, raised controls and hovered rows (not inside field wells).
	var everywhere := [[ThemeColors.TEXT, TEXT], [ThemeColors.TEXT_SOFT, TEXT]]
	everywhere.append([ThemeColors.FOCUS, GLYPH])
	var on_sheets := [[ThemeColors.STATE, TEXT], [ThemeColors.DANGER, TEXT]]
	on_sheets.append([ThemeColors.SUCCESS, TEXT])
	var pairs_by_surface := {
		ThemeColors.SURFACE: everywhere + on_sheets,
		ThemeColors.SURFACE_RAISED: everywhere + on_sheets,
		ThemeColors.SURFACE_HOVER: everywhere + on_sheets,
		ThemeColors.SURFACE_PRESS: everywhere,
		ThemeColors.SURFACE_INSET: everywhere,
	}
	for ground: Color in grounds:
		for surface: StringName in pairs_by_surface:
			var back := _over(roles[surface], ground)
			for pair: Array in pairs_by_surface[surface]:
				var ratio := _contrast(roles[pair[0]], back)
				assert_gt(ratio, pair[1], "%s on %s: %.2f" % [pair[0], surface, ratio])
	var fills := [
		[ThemeColors.ON_ACCENT, ThemeColors.ACCENT],
		[ThemeColors.ON_ACCENT, ThemeColors.ACCENT_HOVER],
		[ThemeColors.ON_ACCENT, ThemeColors.ACCENT_PRESS],
		[ThemeColors.ON_STATE, ThemeColors.STATE],
		[ThemeColors.ON_STATE, ThemeColors.STATE_HOVER],
		[ThemeColors.ON_STATE, ThemeColors.STATE_PRESS],
		[ThemeColors.ON_SELECTED, ThemeColors.SELECTED],
		[ThemeColors.ON_SELECTED, ThemeColors.SELECTED_HOVER],
		[ThemeColors.ON_DANGER, ThemeColors.DANGER_FILL],
		[ThemeColors.ON_DANGER, ThemeColors.DANGER_FILL_HOVER],
		[ThemeColors.ON_DANGER, ThemeColors.DANGER_FILL_PRESS],
	]
	for pair: Array in fills:
		var ratio := _contrast(roles[pair[0]], roles[pair[1]])
		assert_gt(ratio, TEXT, "%s on %s: %.2f" % [pair[0], pair[1], ratio])
	var ink_on_warning := _contrast(ThemeColors.INK, roles[ThemeColors.WARNING_FILL])
	assert_gt(ink_on_warning, TEXT, "ink on the warning chip: %.2f" % ink_on_warning)
	# The warning mark (the alert triangle) is a glyph on every surface it sits on.
	for surface: StringName in [
		ThemeColors.SURFACE, ThemeColors.SURFACE_RAISED, ThemeColors.SURFACE_HOVER
	]:
		var mark := _contrast(roles[ThemeColors.WARNING], roles[surface])
		assert_gt(mark, GLYPH, "the warning mark on %s: %.2f" % [surface, mark])


func _roles_of(theme: Theme) -> Dictionary:
	return ThemeColors.PAPER_ROLES if theme == paper else ThemeColors.GLASS_ROLES


func _tag(axis: String) -> int:
	return TextServerManager.get_primary_interface().name_to_tag(axis)


## `color` composited over an opaque `ground`.
func _over(color: Color, ground: Color) -> Color:
	return Color(
		lerpf(ground.r, color.r, color.a),
		lerpf(ground.g, color.g, color.a),
		lerpf(ground.b, color.b, color.a),
		1.0
	)


## WCAG 2.x contrast ratio of two opaque colors.
func _contrast(a: Color, b: Color) -> float:
	var la := _luminance(a)
	var lb := _luminance(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


func _luminance(color: Color) -> float:
	var linear := color.srgb_to_linear()
	return 0.2126 * linear.r + 0.7152 * linear.g + 0.0722 * linear.b
