@tool
extends ProgrammaticTheme

## The pieces the Painted Table themes are built from: size tokens, fonts, StyleBoxFlat
## helpers and the small icons drawn from role colours. painted_theme_controls.gd and
## painted_theme_base.gd define the controls with these; the two leaves (paper_theme.gd,
## glass_theme.gd) only pick a role map from ThemeColors and a save path. Sizes are 1080p
## virtual px (docs/UI_TASTE.md T1, S1, S6).
##
## The mix's type (the UI mix build, 2026-11-30): Nunito, a variable font with one axis (wght
## 200-1000), at four sizes: heading 32, title 22, body 16, caption 14. Headings are 800, a
## control's words 700, soft words and anything at 15 px or under never under 600 (Nunito 400
## at 13 px measured 3.9:1 at 720). Nunito has no tnum feature and no slashed zero, but its
## figures are tabular by default (every digit one advance), so a count and the room code
## keep their width; the room code is lowercase base 36, so its 0 and o differ in height.

const NUNITO := preload("res://assets/fonts/nunito/Nunito-Variable.ttf")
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

## Button and field padding: a 16 px line of Nunito (20 px tall with LINE_TRIM) plus these is
## CONTROL_HEIGHT tall. 14 at the sides, not 16: Nunito 700 at 16 runs about 8% wider than
## Inter 500 at 15 did, and the two px a side keep the rows pinned to a width (the map panel's
## first line, New map's, the village tiles, the table move chip) whole without a smaller type.
const CONTROL_PAD_H := 14
const CONTROL_PAD_V := 10
## Pixels taken off the top and the bottom of every Nunito line. Its line box is 1.36 em (22
## px at 16, where Inter's was 1.21), most of it a descent no glyph uses; a px off each side
## leaves accents and descenders inside the box and gives the screens that stacked lines for
## Inter's shorter lines their height back.
const LINE_TRIM := 1
## The same for the heading faces (22 and 32 px only), whose headroom above an accent and
## below a descender is 2 px or more at 22.
const HEADING_TRIM := 2

## The role map in use (ThemeColors.PAPER_ROLES or GLASS_ROLES), set by the leaf.
var roles: Dictionary = ThemeColors.PAPER_ROLES
## Light text on glass gets a little more weight (T5).
var on_glass := false

var font_body: FontVariation
## Soft words and anything at 15 px or under: Nunito 600.
var font_caption: FontVariation
## A control's words (buttons, tabs, a pebble's words): Nunito 700.
var font_label: FontVariation
var font_strong: FontVariation
## A count that ticks in place (the table move's 3, 2, 1): the strong weight with tabular
## figures, so every digit takes one width.
var font_count: FontVariation
var font_wordmark: FontVariation
var font_title: FontVariation
var font_heading: FontVariation
var font_eyebrow: FontVariation
## Codes read aloud (the room code): Nunito 700 with tabular figures (its default) and a
## little air between the glyphs. The code is lowercase base 36: Nunito's 0 stands at cap
## height, its o at x-height, and its 1 carries a flag where the l is a plain stroke.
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
func build_fonts() -> void:
	font_body = nunito(400.0)
	font_caption = nunito(600.0)
	font_label = nunito(700.0)
	font_strong = nunito(800.0)
	# Nunito's figures are tabular by default; the count asks for tnum anyway, so a later face
	# without that default still ticks in place.
	font_count = nunito(800.0)
	font_count.opentype_features = {_tag("tnum"): 1}
	font_wordmark = nunito(900.0)
	font_title = nunito(800.0)
	font_heading = nunito(800.0)
	for face: FontVariation in [font_wordmark, font_title, font_heading]:
		face.spacing_top = -HEADING_TRIM
		face.spacing_bottom = -HEADING_TRIM
	font_eyebrow = nunito(700.0)
	font_code = nunito(700.0)
	font_code.spacing_glyph = 1


## Nunito at a weight.
func nunito(wght: float) -> FontVariation:
	var font := FontVariation.new()
	font.base_font = NUNITO
	font.variation_opentype = {_tag("wght"): wght}
	font.spacing_top = -LINE_TRIM
	font.spacing_bottom = -LINE_TRIM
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
