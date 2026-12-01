@tool
class_name FocusRingStyle
extends StyleBox

## The keyboard focus ring of the mix (docs/THEME_GUIDE.md "Focus"; UI_TASTE.md I1): an offset
## double ring outside the control, a cream gap next to it and an ink ring outside the gap.
## The gap keeps the ink apart from the control (an ink-filled picked tile, a sunflower
## button), and the pair reads against anything behind it: ink on the sheet, cream on a dark
## board. Focus and selection both use ink, so they differ by shape: a selection is an ink
## fill or a ring ON the control, focus is this ring standing off it.
##
## A StyleBoxFlat has one border colour, so this draws two of them. The themes build it from
## a dictionary (painted_theme_kit.gd ring(), type "stylebox_script"); ShadowGutter reads its
## expand margins like a StyleBoxFlat's.

## How far the ring's outer edge stands outside the control on each side.
@export var expand_margin_left := 4.0
@export var expand_margin_top := 4.0
@export var expand_margin_right := 4.0
@export var expand_margin_bottom := 4.0
## The control's own corner radius; the rings follow it, concentric.
@export var corner_radius := 10
## The ink ring's width and the cream gap's width inside it.
@export var ring_width := 2
@export var gap_width := 2
@export var ring_color := Color("#2A3326")
@export var gap_color := Color("#FFFBEF")
## Leave the foot open: no bottom edge and square lower corners, both bands running down to
## the rect's foot plus expand_margin_bottom. For a control standing on an ink rule that closes
## the ring (IconRail's picked folder tab), so no edge crosses the control's ink body.
@export var open_bottom := false


func _draw(to_canvas_item: RID, rect: Rect2) -> void:
	var reach := maxf(
		maxf(expand_margin_left, expand_margin_right), maxf(expand_margin_top, expand_margin_bottom)
	)
	_band(gap_color, gap_width, float(ring_width), reach).draw(to_canvas_item, rect)
	_band(ring_color, ring_width, 0.0, reach).draw(to_canvas_item, rect)


func _get_draw_rect(rect: Rect2) -> Rect2:
	return rect.grow_individual(
		expand_margin_left, expand_margin_top, expand_margin_right, expand_margin_bottom
	)


## One band: a border `width` px wide whose outer edge stands `inset` px inside the ring's
## outer edge, rounded concentric with the control (`reach` is how far the outer edge is out).
func _band(color: Color, width: int, inset: float, reach: float) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.draw_center = false
	box.bg_color = Color(color, 0.0)
	box.border_color = color
	box.set_border_width_all(width)
	box.expand_margin_left = expand_margin_left - inset
	box.expand_margin_top = expand_margin_top - inset
	box.expand_margin_right = expand_margin_right - inset
	box.expand_margin_bottom = expand_margin_bottom - inset
	box.set_corner_radius_all(int(round(corner_radius + reach - inset)))
	if open_bottom:
		box.border_width_bottom = 0
		box.expand_margin_bottom = expand_margin_bottom
		box.corner_radius_bottom_left = 0
		box.corner_radius_bottom_right = 0
	box.corner_detail = 12
	box.anti_aliasing_size = 0.7
	return box
