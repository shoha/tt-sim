@tool
class_name PickRingStyle
extends StyleBox

## The pick of a tile or a card (docs/THEME_GUIDE.md "UI Primitives"; UI mix card 2 round 3, the
## coordinator's ruling: pick and focus look different): the control's own box, then an ink ring
## INSIDE its edge, a band of the fill between them. Focus stays OUTSIDE with its cream gap
## (FocusRingStyle), so a picked tile, a focused one and one both picked and focused each read by
## shape. The themes build it from a dictionary (painted_theme_kit.gd picked_inside(), type
## "stylebox_script"): `base` is the box at rest (fill, rim, shadow) the ring is laid in.
##
## Round 4: a picture tile's or a card's ring stands 4 px in (its 1 px rim, then 3 px of the fill)
## and lies OVER the picture's frame, so the tile keeps its size and the band of fill shows. A
## stylebox draws under the control's content, so with `over_content` the style draws the base
## alone and PickRingOverlay, a child drawn after the picture, lays the ring (draw_ring()).

## The control's box at rest; drawn first, its margins are the style's.
@export var base: StyleBoxFlat
@export var ring_color := Color("#2A3326")
## The ring's width, and how far its outer edge stands inside the control's edge.
@export var ring_width := 3
@export var ring_inset := 3
## The control's corner radius; the ring follows it, concentric.
@export var corner_radius := 10
## The ring lies over the content (a picture): drawn by PickRingOverlay, not here.
@export var over_content := false


func _draw(to_canvas_item: RID, rect: Rect2) -> void:
	if base:
		base.draw(to_canvas_item, rect)
	if not over_content:
		draw_ring(to_canvas_item, rect)


## The ring alone in `rect` (the control's own rect), `ring_inset` px in.
func draw_ring(to_canvas_item: RID, rect: Rect2) -> void:
	var band := StyleBoxFlat.new()
	band.draw_center = false
	band.bg_color = Color(ring_color, 0.0)
	band.border_color = ring_color
	band.set_border_width_all(ring_width)
	band.set_corner_radius_all(maxi(corner_radius - ring_inset, 0))
	band.corner_detail = 12
	band.anti_aliasing_size = 0.7
	band.draw(to_canvas_item, rect.grow(-float(ring_inset)))


## The base's shadow reaches past the rect (the ring stays inside it).
func _get_draw_rect(rect: Rect2) -> Rect2:
	if base == null:
		return rect
	return rect.grow(float(base.shadow_size) + base.shadow_offset.length())
