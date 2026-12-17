@tool
extends "res://themes/painted_theme_base.gd"

## The UI mix's primitives (docs/THEME_GUIDE.md "UI Primitives"): the pebble and its
## variations, the inset field, the key chip's words, the seat initial, the plate, the segment
## pills, the setting card, the sheet panel, the picture tile's ring and the toast glyph discs.
## The scripts under scenes/ui/primitives/ only pick these by name, so every look lives here, in
## roles.
##
## The pick rule: a pick among small controls (a pebble tab, a segment, a rail tool) is the ink
## fill with cream words; a pick of a card or tile, picture tiles included, is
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
## A toast's glyph discs all stand at this OKLab lightness (at one lerp share each, info reads
## gray and warning barely amber): each disc leans from the cream toward its hue as far as
## this lightness, so the four differ by hue alone.
const GLYPH_DISC_L := 0.87
## How far a picture tile's pick ring stands inside its edge (picked_inside): just inside the
## 1 px rim, so the ring (1 to 4 px in) clears the picture in the tile's 4 px pads and no tile
## row grows (2 in with 6 px pads grows the village rows 4 px past their budget).
const PICK_INSET := 1
## A disabled picture's opacity over the paper behind its hollow tile (40-50% faded toward the
## surface).
const PICTURE_OFF_ALPHA := 0.55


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
## press drops the contact shadow, and the disabled pebble is the one disabled form of every kind
## (hollow(): no fill, no shadow, the faint rim, soft words), so it reads off by its shape.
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
	style.disabled = hollow(rest)
	style.focus = ring(PEBBLE_RADIUS)
	style.icon_max_width = 20
	style.h_separation = SPACE_2
	return style


func _define_pebble_buttons() -> void:
	# Hover a clear step (the press role), press a step past it (a hover of 6 levels reads as
	# none).
	var quiet := _pebble(
		ThemeColors.SURFACE_RAISED,
		ThemeColors.SURFACE_PRESS,
		ThemeColors.SURFACE_DEEP,
		ThemeColors.TEXT,
		true
	)
	define_variant_style("Pebble", "Button", quiet)
	# A control at rest that still acts (Settings' Reset all with nothing changed): the pebble
	# with its words in the soft role, ink under the pointer; never bare words.
	var soft := quiet.duplicate()
	soft.merge(_on_colors(ThemeColors.TEXT_SOFT), true)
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
	# The quiet control ("Got it", a close X, Leave): an outline in the track role (3:1 on the
	# sheet and the parchment), ink words and icon and no fill or shadow at rest, so the control
	# is seen as one (bare words are not) but weighs less than a pebble; the pointer fills it.
	# Disabled it is hollow() like every kind: the faint rim and soft words, so it reads off by
	# its outline too (6.4 against 8.8 for words alone reads live). Never on the desk.
	var clear_fill := Color(c(ThemeColors.SURFACE), 0.0)
	var outline := box(
		clear_fill, PEBBLE_RADIUS, PEBBLE_PAD_H, CONTROL_PAD_V, edge(2, c(ThemeColors.TRACK))
	)
	var ghost := _button(
		outline,
		inherit(outline, {bg_color = c(ThemeColors.SURFACE_PRESS)}),
		inherit(outline, {bg_color = c(ThemeColors.SURFACE_DEEP)}),
		ThemeColors.TEXT
	)
	ghost.disabled = hollow(outline)
	ghost.focus = ring(PEBBLE_RADIUS)
	ghost.icon_max_width = 20
	ghost.h_separation = SPACE_2
	define_variant_style("PebbleGhost", "Button", ghost)
	# On the desk: the sunlit sheet's cream instead of the parchment (the mock's `lit` pebble).
	var desk := _pebble(
		ThemeColors.PANE, ThemeColors.SURFACE_HOVER, ThemeColors.SURFACE_PRESS, ThemeColors.TEXT, true
	)
	define_variant_style("PebbleQuiet", "Button", desk)
	# A pebble that cannot act ON THE DESK's wood: hollow shows the grain through it (its soft
	# words 2.9:1 on lit wood, about 1:1 on the darkest grain), so there it keeps a flat plate:
	# the pebble's shape in the live pebble's rest fill, never brighter (the sheet's paper makes
	# it the brightest pill on the desk), no shadow or lift, the faint rim, and its words and
	# glyph in the sheet's one off ink (PebbleWordsOffDesk, Pebble), about 6.4:1 on it against the
	# live words' 10. Each kind the desk allows has its <kind>OnDesk twin, which Pebble.on_desk
	# picks.
	# The plate is a step deeper than the live pebble's rest (the same parchment as a live pebble
	# makes the off Undo read live), so off reads at a glance by fill, no shadow and words.
	var plate := box(c(ThemeColors.SURFACE_HOVER), PEBBLE_RADIUS, PEBBLE_PAD_H, CONTROL_PAD_V, rim())
	var on_desk := {Pebble = quiet, PebblePrimary = primary, PebblePicked = picked, PebbleQuiet = desk}
	for kind: String in on_desk:
		define_variant_style(kind + "OnDesk", "Button", inherit(on_desk[kind], {disabled = plate}))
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
	segment.disabled = hollow(seg)
	# A pill that cannot be picked (Quality's Custom while the rows name a preset) keeps ink words:
	# the hollow outline alone says it is unavailable. The off role reads 4.51:1 at 720.
	segment.font_disabled_color = c(ThemeColors.TEXT)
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
	# The play HUD's token rows: a face (30 px disc, PlayPlates) where the icon stands, the name in
	# the control words' face (Urbanist 700) and full ink (the body face reads 4.50:1 at 720).
	define_variant_style(
		"PlateRowFace", "Button", inherit(row, {font = font_label, icon_max_width = 30})
	)
	# The play HUD's plates column: 8 px between plates (the mock's 41 px pitch at 720), 3 past
	# eight players (the closed plates compress to their head rows).
	define_variant_style("PlatesColumn", "BoxContainer", {separation = 8})
	define_variant_style("PlatesColumnTight", "BoxContainer", {separation = 3})
	# A plate's own column (head, rows): no gap, the rows one row height apart (the mock's 32 px).
	define_variant_style("PlateColumn", "BoxContainer", {separation = 0})
	# A plate's "and N more" row: a token row's pads (its words start where the names do), the
	# strong face so it reads as the way to the rest.
	define_variant_style("PlateMore", "Button", inherit(row, {font = font_strong}))
	# The Settings sections' row: the first tab's chip (IconRail.LABEL_CHIP_PAD past its word) starts
	# on the cards' left edge, no room above or below (the cards start on the sheet's content
	# column; a centered row would leave the picked tab aligned to nothing).
	define_variant_style(
		"SectionRailMargin",
		"MarginContainer",
		{margin_left = SPACE_2, margin_right = SPACE_2, margin_top = 0, margin_bottom = 0}
	)
	# A Settings tab's cards: on the sheet's content column at the left, a lane for the scroll
	# handle at the right, and room for a focus ring above the first card and below the last.
	define_variant_style(
		"SettingsCardsMargin",
		"MarginContainer",
		{margin_left = 0, margin_right = SPACE_3, margin_top = SPACE_1, margin_bottom = SPACE_1}
	)
	# The tabs' frame reaches into the sheet's right padding by that lane and the scroll bar (6: the
	# lane box's 3 + 3), so the cards end on the content column's right edge with the search field,
	# the header's rule and Done, and the handle stands in the padding. Its foot
	# runs down through the sheet's 12 px row gap to the footer's top, so the list takes that room
	# for the card its foot cuts.
	define_variant_style(
		"SettingsListBleed",
		"MarginContainer",
		{margin_left = 0, margin_right = -(SPACE_3 + 6), margin_top = 0, margin_bottom = -SPACE_3}
	)
	# The Settings header's soft rule under the title: its line in a 4 px box, 2 px of air each side
	# (the pill strip keeps the rule the folder tab hid, and a 12 px box would cost the list).
	define_variant_style("SettingsHeaderRule", "HSeparator", {separation = SPACE_1})
	# Rows on the spacing scale: segment pills 4 px apart (SegmentRow), and 8 (TabRow, the
	# Settings quality note's words and its Re-detect pebble).
	define_variant_style("SegmentRow", "HBoxContainer", {separation = SPACE_1})
	define_variant_style("TabRow", "HBoxContainer", {separation = SPACE_2})
	# A setting card's row (its words and its control, 16 apart) and its two lines (8 apart).
	define_variant_style("SettingRow", "HBoxContainer", {separation = SPACE_4})
	define_variant_style("SettingLines", "VBoxContainer", {separation = SPACE_1})
	# A setting's sentence (and the Settings sheet's caption): the caption's face and size in full
	# ink. Soft ink measured 3.76-4.05:1 at 720p (Auto 1.40 draws it at 13 px, and a line that lands
	# between pixel rows never reaches its color; the same line one half pixel lower reads 5.0-5.3),
	# so the sentences take ink, as the mock's own soft words fall short at 720 too.
	define_variant_style(
		"SettingSentence",
		"Label",
		{font = font_caption, font_size = SIZE_CAPTION, font_color = c(ThemeColors.TEXT)}
	)
	# A setting's value word (a slider's 90%, a stepped slider's Auto): the numeric role (Inter
	# 600, tabular figures, so a dragged value keeps its width) in ink at the body size, as the
	# mock's "90%". The body face reads 4.39-4.46:1 at 720p, thin strokes on fractional pixel rows.
	define_variant_style(
		"SettingValue",
		"Label",
		{font = font_numeric, font_size = SIZE_BODY, font_color = c(ThemeColors.TEXT)}
	)
	# A sheet's column: the header, then 24 to the body.
	define_variant_style("SheetColumn", "VBoxContainer", {separation = SPACE_5})
	# A focused slider's ring, outside the whole slider (SliderFocus draws it; HSlider has no
	# focus item, and its highlight knob answers the pointer and focus alike).
	define_variant_style("SliderFocusRing", "Panel", {panel = ring(RADIUS_PILL)})


## The words inside a pebble (Pebble lays them out itself, centered by Urbanist's cap height).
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
	# A pebble that cannot act: the one warm soft ink of what is off.
	define_variant_style(
		"PebbleWordsOff", "Label", inherit(words, {font_color = c(ThemeColors.TEXT_OFF)})
	)
	# The same on the desk's plate: the sheet's off ink on either leaf (the glass leaf's deeper one
	# reads as strong as live words there).
	# Half way from the off ink to the ink: on the plate a step deeper, the off ink
	# alone measures 3.93:1 at 720 Auto; softer than live words, still 4.5:1 there.
	var off_desk := (ThemeColors.PAPER_ROLES[ThemeColors.TEXT_OFF] as Color).lerp(ThemeColors.INK, 0.5)
	define_variant_style("PebbleWordsOffDesk", "Label", inherit(words, {font_color = off_desk}))
	# The picked map tool's word under its ink disc (IconRail.discs): in ink.
	define_variant_style(
		"RailLabelPicked",
		"Label",
		{font = font_label, font_size = SIZE_CAPTION, font_color = c(ThemeColors.TEXT)}
	)
	var small := {font = font_strong, font_size = SIZE_CAPTION, font_color = c(ThemeColors.TEXT)}
	# A pebble's count (the token count chips) ticks in place: the count role's tabular figures.
	define_variant_style("PebbleCountLabel", "Label", inherit(small, {font = font_count}))
	define_variant_style("KeyChipLabel", "Label", small)
	# A seat's initial on its disc: the disc picks ink or cream by contrast (SeatColors).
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
	# A play panel (the room, the Visuals, Events): the plate's paper, rim and contact shadow, so
	# the play screen has one paper.
	define_variant_style(
		"PlayCard",
		"PanelContainer",
		{
			panel =
			box(
				c(ThemeColors.SURFACE_RAISED), PLATE_RADIUS, SPACE_2, SPACE_2, inherit(rim(), contact())
			)
		}
	)
	# The input hint bar's backdrop, with 8 px of air above and below its key caps. Over the board
	# (glass) it is a pebble: the pebble's raised parchment, its rim and contact shadow, and its
	# radius, which on the one-line bar (39 px tall, the pebble's 40) rounds its ends to a pill, so
	# the row reads as a second tier of the HUD it rests on. On the sheet it is a raised slab with a
	# pencil edge.
	var hint_backdrop := box(
		c(ThemeColors.SURFACE_RAISED), PEBBLE_RADIUS, SPACE_3, SPACE_2, inherit(rim(), contact())
	)
	if not on_glass:
		var pencil := edge(1, c(ThemeColors.EDGE))
		hint_backdrop = box(c(ThemeColors.SURFACE_RAISED), RADIUS_CHIP, SPACE_3, SPACE_2, pencil)
	define_variant_style("HintBackdrop", "PanelContainer", {panel = hint_backdrop})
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
	# A field that cannot be edited is hollow like every kind (with its fill a value in soft
	# words would read as a live field's placeholder), its words the warm soft ink;
	# InsetField hides its inner shade then.
	var field := {
		normal = well,
		focus = ring(PEBBLE_RADIUS),
		read_only = hollow(well),
		font_uneditable_color = c(ThemeColors.TEXT_OFF),
	}
	define_variant_style("InsetField", "LineEdit", field)
	var search: Dictionary = inherit(well, {content_margin_left = 44})
	define_variant_style(
		"InsetFieldSearch",
		"LineEdit",
		inherit(field, {normal = search, read_only = hollow(search)})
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
	# A field whose words cannot be used: the 2 px rim in the danger role (InsetField.error).
	var wrong := box(Color(c(ThemeColors.DANGER), 0.0), PEBBLE_RADIUS)
	wrong.merge(edge(2, c(ThemeColors.DANGER)), true)
	wrong.draw_center = false
	define_variant_style("InsetFieldError", "Panel", {panel = wrong})


## A picture tile (the biome tiles, a paint's crop): a card's pick, so an ink ring INSIDE its edge,
## the words staying ink, never the small controls' ink fill; focus stays outside with its cream
## gap. The ring stands PICK_BAND_INSET in (the 1 px rim, then 3 px of the
## tile's fill) and lies over the picture's frame (PickRingOverlay draws it after the picture), so
## the tile keeps its size and its 4 px pads. The picture is never tinted (white in every state)
## and, disabled, fades toward the paper behind the hollow tile (PICTURE_OFF_ALPHA), never darker
## than at rest. A tile with no picture shows TileRow.placeholder_picture(). An icon-over-word
## choice tile (the Sun pane's Sunlight and Shadows) is not a picture tile: it is a segment, the
## Tile variation, picked by the ink fill.
##
## PictureTileFill is the PictureTile of a row whose pictures fill their tiles (TileRow.photo_fill,
## New map's Start-from strips): there the label is the tile's last line and sits on the content's
## bottom, so with a 4 px pad a picked tile's descenders lie under the ring. Its bottom pad clears
## the ring (PICK_BAND_INSET + PICK_RING, 7 px). A tile whose picture keeps its own size leaves room
## under the label and keeps the 4 px pad, so the panes' measured heights hold.
func _define_picture_tile() -> void:
	var style := _picture_tile_boxes(PICK_INSET + PICK_RING)
	for state: String in ["pressed_", "hover_pressed_"]:
		style["font_%scolor" % state] = c(ThemeColors.TEXT)
	for state: String in ["normal_", "hover_", "pressed_", "hover_pressed_", "focus_"]:
		style["icon_%scolor" % state] = Color.WHITE
	style.icon_disabled_color = Color(1.0, 1.0, 1.0, PICTURE_OFF_ALPHA)
	define_variant_style("PictureTile", "Tile", style)
	define_variant_style(
		"PictureTileFill", "PictureTile", _picture_tile_boxes(PICK_BAND_INSET + PICK_RING)
	)


## A picture tile's five state boxes, with bottom_pad px under its content.
func _picture_tile_boxes(bottom_pad: int) -> Dictionary:
	var pad := PICK_INSET + PICK_RING
	var rim_1 := edge(1, c(ThemeColors.EDGE))
	rim_1.content_margin_bottom = bottom_pad
	var tile := box(c(ThemeColors.SURFACE_RAISED), RADIUS_CONTROL, pad, pad, rim_1)
	var deeper := {bg_color = c(ThemeColors.SURFACE_PRESS)}
	return {
		normal = tile,
		hover = inherit(tile, deeper),
		pressed = picked_inside(tile, RADIUS_CONTROL, PICK_BAND_INSET, PICK_RING, {}, true),
		hover_pressed =
		picked_inside(tile, RADIUS_CONTROL, PICK_BAND_INSET, PICK_RING, deeper, true),
		disabled = hollow(tile),
	}


## A toast's kind glyph sits on a disc tinted with its kind's hue (a tint on thin strokes alone
## reads faint): info a lake tint, success pine, warning a clear ochre, danger brick, each the
## sheet's cream leaning toward the hue until it reaches GLYPH_DISC_L, so the four sit at one
## lightness step and the glyph keeps its contrast on each. No gray: info's glyph is ink, its disc
## a clear lake (leaned from the cream toward the deep LAKE it reads gray; LAKE_DISC is
## already at the discs' lightness, so it is taken as it is, b* -20).
func _define_glyph_discs() -> void:
	var hues := {
		ThemeColors.STATE: ThemeColors.LAKE_DISC,
		ThemeColors.SUCCESS: c(ThemeColors.SUCCESS),
		ThemeColors.WARNING: c(ThemeColors.WARNING_FILL),
		ThemeColors.DANGER: c(ThemeColors.DANGER),
	}
	for role: StringName in hues:
		var tint: Color = hues[role]
		if role != ThemeColors.STATE:
			tint = tint_to_lightness(c(ThemeColors.PANE), tint, GLYPH_DISC_L)
		define_variant_style(
			"GlyphDisc" + String(role).capitalize(), "Panel", {panel = box(tint, RADIUS_PILL)}
		)


## `from` leaned toward `hue` (an sRGB mix) as far as OKLab lightness `lightness`, or all the way
## when `hue` is lighter than that. Pure.
static func tint_to_lightness(from: Color, hue: Color, lightness: float) -> Color:
	if SeatColors.oklab(hue).x >= lightness:
		return hue
	var lo := 0.0
	var hi := 1.0
	for _i in 24:
		var mid := (lo + hi) * 0.5
		if SeatColors.oklab(from.lerp(hue, mid)).x > lightness:
			lo = mid
		else:
			hi = mid
	return from.lerp(hue, lo)
