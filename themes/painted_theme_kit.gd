@tool
extends ProgrammaticTheme

## The pieces the Painted Table themes are built from: size tokens, fonts, StyleBoxFlat
## helpers and the small icons drawn from role colours. painted_theme_controls.gd and
## painted_theme_base.gd define the controls with these; the two leaves (paper_theme.gd,
## glass_theme.gd) only pick a role map from ThemeColors and a save path. Sizes are 1080p
## virtual px (docs/UI_TASTE.md T1, S1, S6).
##
## The type (card ui-type-urbanist, 2026-12-01; owner, board items 107 and 108): Urbanist as one
## family, a variable font with one axis (wght 100-900), at four sizes: heading 32, title 22,
## body 16, caption 14. Titles are the lighter set: the wordmark 700, a screen's title 650, a
## section heading 600. Urbanist's strokes are thin, so the body is 500 (not 400), a control's
## words 700, and soft words and anything at 15 px or under never under 600 (the 4.5:1 bar at
## 720). Urbanist has no tnum feature and its figures are proportional (at 16 px a 1 is 4.5 px,
## a 0 10 px), so anything whose digits tick or must align takes the numeric roles: Inter with
## tnum (font_numeric, font_count, font_code).
##
## Every figure in an Urbanist role is Inter's (card ui-type-digits, 2026-12-01): Urbanist's 1 is
## a bare stem that read as an l at caption size ("F11" read "Fll"), so the roles are built on
## Urbanist-Text.ttf, Urbanist with 0-9 taken out of its character map
## (tools/fonts/urbanist_text_font.gd), and each carries Inter one weight step lighter as its
## fallback (DIGIT_WGHT_STEP), whose 1 has a flag. The fallback's line box is trimmed to the
## Urbanist face's, so a line with a digit is no taller than one without.

const URBANIST := preload("res://assets/fonts/urbanist/Urbanist-Text.ttf")
const INTER := preload("res://assets/fonts/Inter-VariableFont_opsz,wght.ttf")
const FOCUS_RING := preload("res://themes/focus_ring_style.gd")
const PICK_RING_STYLE := preload("res://themes/pick_ring_style.gd")
const SWITCH_HOVER_STYLE := preload("res://themes/switch_hover_style.gd")

# Spacing scale (S1)
const SPACE_1 := 4
const SPACE_2 := 8
const SPACE_3 := 12
const SPACE_4 := 16
const SPACE_5 := 24
const SPACE_6 := 32
const SHEET_PADDING := 24
const GLASS_PADDING := 16
const ROW_HEIGHT := 44
const CONTROL_HEIGHT := 40
## A divider line: at least one physical pixel at the smallest window, 1280x720, where the
## 1080p canvas draws at 0.667.
const DIVIDER := 2

# Radii
const RADIUS_CHIP := 6
const RADIUS_CONTROL := 10
const RADIUS_CARD := 16
const RADIUS_SHEET := 20
## How far a picture tile's picture stands in from the tile's rim (the SkyTile variation): its
## rounded corners are RADIUS_CONTROL less this, 4 px, so the two curves read as nested.
const PICTURE_INSET := 6
## StyleBoxFlat clamps a radius to half the box, so this draws a pill at any height.
const RADIUS_PILL := 64
## The ink ring that marks a picked card or row, on its own edge (inside it, so it moves
## nothing; focus is the double ring 4 px outside).
const PICK_RING := 3
## How far a picture tile's or a card's pick ring stands inside its edge (UI mix card 2 round 4,
## ruling 2): the 1 px rim, then a band of the fill 3 px wide, so the band holds 3 real px down to
## Interface size 1.0; the ring lies over the picture's frame (PickRingOverlay).
const PICK_BAND_INSET := 4

# Type scale (T1): the mix's four sizes. The earlier roles keep their names and take a step:
# the wordmark and a screen's title the heading size, a section heading the title size, a
# control's words the body size.
const SIZE_HEADING_MIX := 32
const SIZE_TITLE_MIX := 22
const SIZE_WORDMARK := SIZE_HEADING_MIX
const SIZE_TITLE := SIZE_HEADING_MIX
const SIZE_HEADING := SIZE_TITLE_MIX
const SIZE_BODY := 16
const SIZE_LABEL := SIZE_BODY
const SIZE_CAPTION := 14

## Button and field padding: a 16 px line (LINE_BOX) plus these is about CONTROL_HEIGHT tall.
## 14 at the sides, not 16: the control words (700 at 16) run wider than Inter 500 at 15 did,
## and the two px a side keep the rows pinned to a width (the map panel's first line, New map's,
## the village tiles, the table move chip) whole without a smaller type.
const CONTROL_PAD_H := 14
const CONTROL_PAD_V := 10
## Each size's line box in px, kept from the UI mix's first face so every layout kept its heights
## when the type moved to Urbanist (whose natural lines are about 1 px shorter at the body
## sizes). Every face's spacing_top and spacing_bottom are set to fill this box with its
## capitals centred in it (face()).
const LINE_BOX := {14: 18, 16: 21, 22: 27, 32: 41}
## Cap heights in em, from each font's OS/2 table: Urbanist 700 of 1000 (its drawn H measures
## 0.71 at 200 px), Inter 1490 of 2048. Pebble.CAP and SeatDisc.CAP centre their words by the
## same height (test_painted_theme checks they agree).
const CAP_URBANIST := 0.70
const CAP_INTER := 0.727
## An Urbanist face's figures are Inter this much lighter (the numeric roles' rule: Inter's strokes
## are heavier and its x-height larger, so Inter 600 sits with Urbanist 700).
const DIGIT_WGHT_STEP := -100.0

## The role map in use (ThemeColors.PAPER_ROLES or GLASS_ROLES), set by the leaf.
var roles: Dictionary = ThemeColors.PAPER_ROLES
## Light text on glass gets a little more weight (T5).
var on_glass := false

var font_body: FontVariation
## Soft words and anything at 15 px or under: Urbanist 600.
var font_caption: FontVariation
## A control's words (buttons, tabs, a pebble's words): Urbanist 700.
var font_label: FontVariation
## A control's words at caption size (the Tile rows): Urbanist 700 trimmed to LINE_BOX[14]. One
## variation's spacing is in px, so font_label (trimmed for 16) draws a 19 px line at 14 where
## the box is 18; a wrapping tile counts that px once per line (village character tiles, 3 px).
var font_label_caption: FontVariation
var font_strong: FontVariation
## Figures that tick or must align (a slider's "100%", a value chip's "14:30", the clock): Inter
## 600 with tabular figures. One step under the words' 700, since Inter's strokes are heavier and
## its x-height larger (0.55 em to Urbanist's 0.50).
var font_numeric: FontVariation
## A count that ticks in place (the table move's 3, 2, 1, a pebble's count): Inter 700, tnum.
var font_count: FontVariation
var font_wordmark: FontVariation
var font_title: FontVariation
var font_heading: FontVariation
var font_eyebrow: FontVariation
## Codes read aloud (the room code): Inter 600 with tabular figures and a little air between
## the glyphs. The code is lowercase base 36.
var font_code: FontVariation


## Picks the role map and weights for the theme about to be generated.
func use_roles(role_map: Dictionary, glass: bool) -> void:
	roles = role_map
	on_glass = glass


## The colour `role` maps to in this theme.
func c(role: StringName) -> Color:
	return roles[role]


## Builds this theme's fonts once, so every item shares one FontVariation per role.
## Ink words on parchment need no weight lift on glass (the plum glass's chalk did).
## Each role's line box is set for the size it is drawn at most (LINE_BOX).
func build_fonts() -> void:
	font_body = face(URBANIST, 500.0, SIZE_BODY)
	font_caption = face(URBANIST, 600.0, SIZE_CAPTION)
	font_label = face(URBANIST, 700.0, SIZE_LABEL)
	font_label_caption = face(URBANIST, 700.0, SIZE_CAPTION)
	font_strong = face(URBANIST, 800.0, SIZE_BODY)
	font_wordmark = face(URBANIST, 700.0, SIZE_WORDMARK)
	font_title = face(URBANIST, 650.0, SIZE_TITLE)
	font_heading = face(URBANIST, 600.0, SIZE_HEADING)
	font_eyebrow = face(URBANIST, 700.0, SIZE_HEADING)
	font_numeric = face(INTER, 600.0, SIZE_BODY)
	font_count = face(INTER, 700.0, SIZE_BODY)
	font_code = face(INTER, 600.0, SIZE_LABEL)
	font_code.spacing_glyph = 1


## `file` at weight `wght`, its line filling LINE_BOX[size] with its capitals centred in it
## (the cap height from the font's own table, CAP_URBANIST or CAP_INTER). Inter takes tnum.
func face(file: FontFile, wght: float, size: int) -> FontVariation:
	var font := FontVariation.new()
	font.base_font = file
	font.variation_opentype = {_tag("wght"): wght}
	var cap := CAP_INTER if file == INTER else CAP_URBANIST
	if file == INTER:
		font.opentype_features = {_tag("tnum"): 1}
	var box := float(LINE_BOX[size])
	var top := (box + cap * size) * 0.5
	font.spacing_top = roundi(top - font.get_ascent(size))
	font.spacing_bottom = roundi(box - top - font.get_descent(size))
	if file == URBANIST:
		font.fallbacks = [digits(wght + DIGIT_WGHT_STEP, font)]
	return font


## The figures of an Urbanist face `text`: Inter at weight `wght`, its ascent and descent trimmed
## to `text`'s at every size of the scale (a face is drawn at other sizes than its own, and Inter's
## line runs about 0.02 em taller), so a digit never grows a line. Urbanist-Text.ttf has no digits,
## so the shaper takes every figure from this fallback and every other character from `text`.
func digits(wght: float, text: FontVariation) -> FontVariation:
	var font := FontVariation.new()
	font.base_font = INTER
	font.variation_opentype = {_tag("wght"): wght}
	var top := INF
	var bottom := INF
	for size: int in LINE_BOX:
		top = minf(top, text.get_ascent(size) - font.get_ascent(size))
		bottom = minf(bottom, text.get_descent(size) - font.get_descent(size))
	font.spacing_top = floori(top)
	font.spacing_bottom = floori(bottom)
	return font


## A StyleBoxFlat item: `bg` fill, `radius` corners, content margins `pad_h` and `pad_v`,
## then `extra` on top (edge(), lift(), ring() and plain keys).
func box(bg: Color, radius: int, pad_h := 0, pad_v := 0, extra := {}) -> Dictionary:
	var style := {
		type = "stylebox_flat",
		bg_color = bg,
		corner_radius_top_left = radius,
		corner_radius_top_right = radius,
		corner_radius_bottom_right = radius,
		corner_radius_bottom_left = radius,
		content_margin_left = pad_h,
		content_margin_right = pad_h,
		content_margin_top = pad_v,
		content_margin_bottom = pad_v,
		anti_aliasing_size = 0.7,
	}
	style.merge(extra, true)
	return style


## A border of `width` px in `color` on every side.
func edge(width: int, color: Color) -> Dictionary:
	return {
		border_color = color,
		border_width_left = width,
		border_width_top = width,
		border_width_right = width,
		border_width_bottom = width,
	}


## The pebble's rim: a thin line of the edge role (the board's shade at 0.35) all round.
func rim() -> Dictionary:
	return edge(2, c(ThemeColors.EDGE))


## A pebble control's small contact shadow (mock round 10b's quiet button): the board's shade
## at 0.25, 3 px, 1 px down, on either leaf. The mock's 5 px, 2 down reached past the focus
## ring's 4 px, the room every ring-only scroll keeps (ShadowGutter RING and GLASS_RING), so it
## stays inside it: 3 to each side, 2 above, 4 below.
func contact() -> Dictionary:
	return {
		shadow_color = Color(ThemeColors.PEBBLE_SHADOW, 0.25),
		shadow_size = 3,
		shadow_offset = Vector2(0, 1),
	}


## The rest shadow (cards and sheets at rest), or the lifted one (hovered cards). The pebble
## has one small contact shadow, from its role.
func lift(lifted := false) -> Dictionary:
	if on_glass:
		return {shadow_color = c(ThemeColors.SHADOW), shadow_size = 10, shadow_offset = Vector2(0, 4)}
	if lifted:
		return {
			shadow_color = ThemeColors.SHADOW_LIFTED,
			shadow_size = 18,
			shadow_offset = Vector2(0, 8),
		}
	return {shadow_color = ThemeColors.SHADOW_REST, shadow_size = 10, shadow_offset = Vector2(0, 4)}


## The focus ring (I1): the offset double ring (FocusRingStyle), a 1 px cream gap then 3 px
## of ink, 4 px outside a control of `radius` in all. The cream gap holds it apart from an ink
## selection and lights it over a dark board; the ink reads on the sheet and on light grass.
## UI mix card 2: 3 px of ink (it was 2), so the ring holds 3:1 on a 1:1 crop at 720, where the
## round 4 critic read a 2 px ring as a slightly heavier rim; the reach stays 4 (ShadowGutter).
func ring(radius: int = RADIUS_CONTROL) -> Dictionary:
	return {
		type = "stylebox_script",
		script = FOCUS_RING,
		corner_radius = radius,
		ring_color = c(ThemeColors.FOCUS),
		gap_color = c(ThemeColors.FOCUS_GAP),
		ring_width = 3,
		gap_width = 1,
		expand_margin_left = 4.0,
		expand_margin_top = 4.0,
		expand_margin_right = 4.0,
		expand_margin_bottom = 4.0,
	}


## The pick of a tile or a card (PickRingStyle): `rest` (a box() item) with an ink ring `width`
## px wide laid `inset` px INSIDE its edge, a band of the fill between it and the rim, so it never
## reads as the focus ring, which stands outside with its cream gap. The content margins should
## clear inset + width, unless `over` lays the ring over the content (a picture's frame; drawn by
## PickRingOverlay). `extra` goes on the rest box (a hovered pick's fill, its lift).
func picked_inside(
	rest: Dictionary, radius: int, inset := 2, width := PICK_RING, extra := {}, over := false
) -> Dictionary:
	var shown: Dictionary = inherit(rest, extra)
	var style := {
		type = "stylebox_script",
		script = PICK_RING_STYLE,
		base = _create_stylebox_from_dict(shown),
		ring_color = c(ThemeColors.SELECTED),
		ring_width = width,
		ring_inset = inset,
		corner_radius = radius,
		over_content = over,
	}
	for side: String in ["left", "top", "right", "bottom"]:
		style["content_margin_" + side] = shown.get("content_margin_" + side, 0)
	return style


## The one disabled form (UI mix card 2 round 3, the coordinator's ruling): flat, no fill, no
## shadow or lift, only the control's rim on the surface it sits on, so a control that cannot act
## reads as hollow on the sheet, the parchment and the desk alike; its words take the soft role.
## The rim is the pebble's faint one (EDGE, 2 px) on every kind, so a live control with a firm
## outline (a Ghost pebble, a segment) still differs from its disabled self by more than words.
## `rest` is the control's box at rest (its radius and pads are kept).
func hollow(rest: Dictionary) -> Dictionary:
	var off: Dictionary = rest.duplicate()
	off.bg_color = Color(c(ThemeColors.SURFACE), 0.0)
	off.draw_center = false
	off.shadow_size = 0
	off.merge(edge(2, c(ThemeColors.EDGE)), true)
	return off


## An icon `width` x `height` px drawn from SVG `body` markup at 1x. Colours come in through
## paint(), so each theme draws its own switch, check and knob from its roles.
func svg_icon(width: int, height: int, body: String) -> ImageTexture:
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d">%s</svg>'
	var image := Image.new()
	var err := image.load_svg_from_string(svg % [width, height, body], 1.0)
	if err != OK:
		push_error("painted theme: icon SVG did not parse")
		return null
	return ImageTexture.create_from_image(image)


## `role` as an SVG paint and opacity pair: `fill="#rrggbb" fill-opacity="a"` style text
## for attribute `attr` ("fill" or "stroke").
func paint(attr: String, role: StringName, alpha := 1.0) -> String:
	var color := c(role)
	return '%s="#%s" %s-opacity="%.3f"' % [attr, color.to_html(false), attr, color.a * alpha]


func _tag(axis: String) -> int:
	return TextServerManager.get_primary_interface().name_to_tag(axis)
