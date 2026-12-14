@tool
class_name SwitchHoverStyle
extends StyleBox

## A switch under the pointer (docs/THEME_GUIDE.md "UI Primitives"; UI mix card 2 round 3: hover
## is never focus, and the switch's hover deepens the switch). CheckButton has no hover icon, only
## its box behind the switch, so this box draws a pill one step out round the switch in a deeper
## role: the track reads a size larger and darker under the pointer, and nothing else in the row
## changes. CheckButton lays the switch against its right content margin, centered down, so the
## pill is found from the rect, `switch_size` and this style's own right margin (the CheckButton
## styles share it).

@export var halo_color := Color("#475143")
## The switch icon's size and how far the pill stands out round it.
@export var switch_size := Vector2(52, 28)
@export var grow := 2.0


func _draw(to_canvas_item: RID, rect: Rect2) -> void:
	var right := rect.end.x - content_margin_right
	var top := rect.position.y + (rect.size.y - switch_size.y) * 0.5
	var pill := Rect2(Vector2(right - switch_size.x, top), switch_size).grow(grow)
	var box := StyleBoxFlat.new()
	box.bg_color = halo_color
	box.set_corner_radius_all(int(ceilf(pill.size.y * 0.5)))
	box.corner_detail = 12
	box.anti_aliasing_size = 0.7
	box.draw(to_canvas_item, pill)


func _get_draw_rect(rect: Rect2) -> Rect2:
	return rect.grow(grow)
