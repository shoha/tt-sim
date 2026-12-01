@tool
extends "res://themes/painted_theme_base.gd"

## The UI mix's primitives (docs/THEME_GUIDE.md "UI Primitives"; plan 2026-11-30-ui-mix-build
## card 2): the pebble and its variations, the inset field, the key chip's words, the seat
## initial, the plate, the segment pills, the setting card, the sheet panel, the picture tile's
## ring and the toast glyph discs. The scripts under scenes/ui/primitives/ only pick these by
## name, so every look lives here, in roles.
##
## The pick rule (UI mix round 4): a pick among small controls (a pebble tab, a segment, a rail
## tool) is the ink fill with cream words; a pick of a card or tile, picture tiles included, is
## an ink ring on the control's own edge with its words staying ink. A control at rest (off,
## idle, disabled) stays a pebble with softened ink, never bare words.

## The pebble's height and its round ends (the mock's PILL_H 40: a pill, radius half of it).
const PEBBLE_H := 40
const PEBBLE_RADIUS := 20
## Room either side of a pebble's words (the mock's 18 + 18 round a word).
const PEBBLE_PAD_H := 18
## A segment pill (36 tall, radius 18), a plate (radius 16) and a setting card (radius 20).
const SEGMENT_RADIUS := 18
const PLATE_RADIUS := 16
const CARD_RADIUS := 20
## A sheet's padding and the gap under its header (the mock's settings sheet: 32 and 14).
const SHEET_PAD := 32
## How far a toast's glyph disc reaches out of its tint: the role's share of the disc's fill.
const GLYPH_TINT := 0.16


## Every control of the base, then the primitives' variations (the leaves extend this file).
func define_theme() -> void:
	super()
	_define_pebble_buttons()
	_define_pebble_words()
	_define_pebble_panels()
	_define_inset_field()
	_define_picture_tile()
	_define_glyph_discs()


## A pebble button from its rest fill role and words role: hover and press deepen (C6), the
## press drops the contact shadow, and the disabled pebble keeps its shape and rim with the
## words in the soft role (a control at rest is never bare words).
func _pebble(
	fill: StringName, hover: StringName, press: StringName, words: StringName, rimmed: bool
) -> Dictionary:
	var trim: Dictionary = inherit(rim(), contact()) if rimmed else contact()
	var rest := box(c(fill), PEBBLE_RADIUS, PEBBLE_PAD_H, CONTROL_PAD_V, trim)
	var style := _button(
		rest,
		inherit(rest, {bg_color = c(hover)}),
		inherit(rest, {bg_color = c(press), shadow_size = 0}),
		words
	)
	style.disabled = box(
		c(ThemeColors.SURFACE_RAISED),
		PEBBLE_RADIUS,
		PEBBLE_PAD_H,
		CONTROL_PAD_V,
		inherit(rim(), {shadow_size = 0})
	)
	style.focus = ring(PEBBLE_RADIUS)
	style.icon_max_width = 20
	style.h_separation = SPACE_2
	return style


func _define_pebble_buttons() -> void:
	var quiet := _pebble(
		ThemeColors.SURFACE_RAISED,
		ThemeColors.SURFACE_HOVER,
		ThemeColors.SURFACE_PRESS,
		ThemeColors.TEXT,
		true
	)
	define_variant_style("Pebble", "Button", quiet)
	# A control at rest that still acts (Settings' Reset all with nothing changed): the pebble
	# with its words in the soft role, ink under the pointer; never bare words (round 4).
	var soft := quiet.duplicate()
	soft.merge(_on_colours(ThemeColors.TEXT_SOFT), true)
	for state: String in ["hover_", "pressed_", "hover_pressed_"]:
		soft["font_%scolor" % state] = c(ThemeColors.TEXT)
		soft["icon_%scolor" % state] = c(ThemeColors.TEXT)
	define_variant_style("PebbleSoft", "Button", soft)
	# The screen's one bright fill: sunflower, ink words, no rim (the fill is its edge).
	var primary := _pebble(
		ThemeColors.ACCENT,
		ThemeColors.ACCENT_HOVER,
		ThemeColors.ACCENT_PRESS,
		ThemeColors.ON_ACCENT,
		false
	)
	primary.font = font_strong
	define_variant_style("PebblePrimary", "Button", primary)
	# What is picked or open among small controls: the ink fill with cream words.
	var picked := _pebble(
		ThemeColors.SELECTED,
		ThemeColors.SELECTED_HOVER,
		ThemeColors.STATE_PRESS,
		ThemeColors.ON_SELECTED,
		false
	)
	picked.font = font_strong
	define_variant_style("PebblePicked", "Button", picked)
	# The quiet control ("Got it", a close X, Leave): the pebble's outline, ink words and icon and
	# no fill or shadow at rest, so the control is seen as one (round 4: bare words were not) but
	# weighs less than a pebble; the pointer fills it.
	var clear_fill := Color(c(ThemeColors.SURFACE), 0.0)
	var outline := box(clear_fill, PEBBLE_RADIUS, PEBBLE_PAD_H, CONTROL_PAD_V, rim())
	var ghost := _button(
		outline,
		inherit(outline, {bg_color = c(ThemeColors.SURFACE_HOVER)}),
		inherit(outline, {bg_color = c(ThemeColors.SURFACE_PRESS)}),
		ThemeColors.TEXT
	)
	ghost.disabled = outline
	ghost.focus = ring(PEBBLE_RADIUS)
	ghost.icon_max_width = 20
	ghost.h_separation = SPACE_2
	define_variant_style("PebbleGhost", "Button", ghost)
	# On the desk: the sunlit sheet's cream instead of the parchment (the mock's `lit` pebble).
	var desk := _pebble(
		ThemeColors.PANE, ThemeColors.SURFACE_HOVER, ThemeColors.SURFACE_PRESS, ThemeColors.TEXT, true
	)
	define_variant_style("PebbleQuiet", "Button", desk)
	# A segment: a sheet pill with a 2 px track rim (3:1 on cards and pebbles), picked the ink fill
	# with cream words.
	var seg := box(
		c(ThemeColors.PANE), SEGMENT_RADIUS, CONTROL_PAD_H, SPACE_1, edge(2, c(ThemeColors.TRACK))
	)
	var seg_on := box(
		c(ThemeColors.SELECTED), SEGMENT_RADIUS, CONTROL_PAD_H, SPACE_1, edge(2, c(ThemeColors.SELECTED))
	)
	var seg_on_hover: Dictionary = inherit(
		seg_on,
		{bg_color = c(ThemeColors.SELECTED_HOVER), border_color = c(ThemeColors.SELECTED_HOVER)}
	)
	var segment := _button(
		seg, inherit(seg, {bg_color = c(ThemeColors.SURFACE_HOVER)}), seg_on, ThemeColors.TEXT
	)
	segment.hover_pressed = seg_on_hover
	segment.disabled = inherit(seg, {border_color = Color(c(ThemeColors.TRACK), 0.6)})
	segment.focus = ring(SEGMENT_RADIUS)
	segment.font = font_strong
	segment.font_size = SIZE_CAPTION
	for state: String in ["pressed_", "hover_pressed_"]:
		segment["font_%scolor" % state] = c(ThemeColors.ON_SELECTED)
		segment["icon_%scolor" % state] = c(ThemeColors.ON_SELECTED)
	define_variant_style("SegmentPill", "Button", segment)
	# A plate's head (the row that opens and closes it) and its token rows: clear, the hover wash.
	var clear := box(Color(c(ThemeColors.SURFACE), 0.0), RADIUS_CONTROL, SPACE_1, 0)
	var row := _button(
		clear,
		inherit(clear, {bg_color = c(ThemeColors.SURFACE_HOVER)}),
		inherit(clear, {bg_color = c(ThemeColors.SURFACE_PRESS)}),
		ThemeColors.TEXT
	)
	row.disabled = clear
	define_variant_style("PlateHead", "Button", row)
	define_variant_style("PlateRow", "Button", inherit(row, {font = font_body}))
	# The rows the pills and pebble tabs stand in: segments 4 px apart, tabs 8.
	define_variant_style("SegmentRow", "HBoxContainer", {separation = SPACE_1})
	define_variant_style("TabRow", "HBoxContainer", {separation = SPACE_2})
	# A setting card's row (its words and its control, 16 apart) and its two lines (8 apart).
	define_variant_style("SettingRow", "HBoxContainer", {separation = SPACE_4})
	define_variant_style("SettingLines", "VBoxContainer", {separation = SPACE_1})
	# A sheet's column: the header, then 24 to the body.
	define_variant_style("SheetColumn", "VBoxContainer", {separation = SPACE_5})


## The words inside a pebble (Pebble lays them out itself, centred by Nunito's cap height).
func _define_pebble_words() -> void:
	var words := {font = font_label, font_size = SIZE_BODY, font_color = c(ThemeColors.TEXT)}
	define_variant_style("PebbleWords", "Label", words)
	define_variant_style(
		"PebbleWordsStrong",
		"Label",
		inherit(words, {font = font_strong, font_color = c(ThemeColors.ON_ACCENT)})
	)
	define_variant_style(
		"PebbleWordsOn",
		"Label",
		inherit(words, {font = font_strong, font_color = c(ThemeColors.ON_SELECTED)})
	)
	define_variant_style(
		"PebbleWordsSoft", "Label", inherit(words, {font_color = c(ThemeColors.TEXT_SOFT)})
	)
	var small := {font = font_strong, font_size = SIZE_CAPTION, font_color = c(ThemeColors.TEXT)}
	define_variant_style("PebbleCountLabel", "Label", small)
	define_variant_style("KeyChipLabel", "Label", small)
	# A seat's initial on its disc: the disc picks ink or cream by contrast (SeatColours).
	define_variant_style("SeatInitial", "Label", small)


func _define_pebble_panels() -> void:
	# The count in a pebble or on a plate's head: an inset pill with a 1 px track rim.
	define_variant_style(
		"PebbleCount",
		"PanelContainer",
		{
			panel =
			box(c(ThemeColors.SURFACE_INSET), RADIUS_PILL, SPACE_2, 2, edge(1, c(ThemeColors.TRACK)))
		}
	)
	# A player's plate: a parchment pebble slab with its rim and small contact shadow.
	define_variant_style(
		"Plate",
		"PanelContainer",
		{
			panel =
			box(
				c(ThemeColors.SURFACE_RAISED), PLATE_RADIUS, SPACE_2, SPACE_1, inherit(rim(), contact())
			)
		}
	)
	# A setting's card: the inset well, 24 px in from each side, no rim (it does not press).
	define_variant_style(
		"SettingCard",
		"PanelContainer",
		{panel = box(c(ThemeColors.SURFACE_INSET), CARD_RADIUS, SPACE_5, SPACE_3)}
	)
	# The sheet that stops play (settings, dialogs, the desk's panels): cream, 32 px in.
	define_variant_style(
		"SheetPanel",
		"PanelContainer",
		{
			panel =
			box(
				c(ThemeColors.PANE),
				RADIUS_SHEET,
				SHEET_PAD,
				SHEET_PAD,
				inherit(edge(1, c(ThemeColors.EDGE)), lift())
			)
		}
	)


## The inset field (the room code, search): the inset fill in a pill, a 2 px soft-ink rim (3:1
## on the desk's lightest wood, where the track role was 2.2), no contact shadow; InsetField
## draws the inner top shade (InsetFieldShade) over it.
func _define_inset_field() -> void:
	var rimmed: Dictionary = edge(2, c(ThemeColors.TEXT_SOFT))
	var fill := c(ThemeColors.SURFACE_INSET)
	var well := box(fill, PEBBLE_RADIUS, CONTROL_PAD_H + 2, CONTROL_PAD_V, rimmed)
	var field := {
		normal = well,
		focus = ring(PEBBLE_RADIUS),
		read_only = inherit(well, {border_color = c(ThemeColors.TRACK)}),
	}
	define_variant_style("InsetField", "LineEdit", field)
	var search: Dictionary = inherit(well, {content_margin_left = 44})
	define_variant_style(
		"InsetFieldSearch",
		"LineEdit",
		inherit(
			field,
			{normal = search, read_only = inherit(search, {border_color = c(ThemeColors.TRACK)})}
		)
	)
	# The inner top shade: a top border in the shadow role, blended inward, inside the 2 px rim.
	var shade := box(Color(c(ThemeColors.SHADOW), 0.0), PEBBLE_RADIUS)
	shade.merge(
		{
			draw_center = false,
			border_color = c(ThemeColors.SHADOW),
			border_width_top = 4,
			border_blend = true,
			expand_margin_left = -2,
			expand_margin_right = -2,
			expand_margin_top = -2,
		},
		true
	)
	define_variant_style("InsetFieldShade", "Panel", {panel = shade})


## A picture tile (the biome tiles): a card's pick, so an ink ring on its own edge, the words
## staying ink, never the small controls' ink fill.
func _define_picture_tile() -> void:
	var tile := box(
		c(ThemeColors.SURFACE_RAISED), RADIUS_CONTROL, SPACE_1, SPACE_1, edge(1, c(ThemeColors.EDGE))
	)
	var ringed: Dictionary = inherit(tile, edge(PICK_RING, c(ThemeColors.SELECTED)))
	var style := {
		pressed = ringed,
		hover_pressed = inherit(ringed, {bg_color = c(ThemeColors.SURFACE_HOVER)}),
	}
	for state: String in ["pressed_", "hover_pressed_"]:
		style["font_%scolor" % state] = c(ThemeColors.TEXT)
	define_variant_style("PictureTile", "Tile", style)


## A toast's kind glyph sits on a disc tinted with its role (round 4: the tints rode on thin
## strokes alone), the sheet's cream leaning GLYPH_TINT of the way to the role, so the glyph
## keeps its contrast on it.
func _define_glyph_discs() -> void:
	for role: StringName in [
		ThemeColors.STATE, ThemeColors.SUCCESS, ThemeColors.WARNING, ThemeColors.DANGER
	]:
		var tint := c(ThemeColors.PANE).lerp(c(role), GLYPH_TINT)
		define_variant_style(
			"GlyphDisc" + String(role).capitalize(), "Panel", {panel = box(tint, RADIUS_PILL)}
		)
