class_name PlaceholderPicture
extends Texture2D

## The picture of a picture tile that has none (docs/THEME_GUIDE.md "UI Primitives"; UI mix card 2
## round 4, ruling 3): the map placeholder's two-tone gradient (MapPlaceholder.look_for, the sky of
## a mood a step deeper, its top over its horizon) with the name's initial over it in the Title
## face, in the ink MapPlaceholder.ink_on keeps 4.5:1 on it. A glyph in a picture tile's shape read
## as a segment picked the wrong way; a picture tile always shows a picture.
##
## A Texture2D that draws itself, so a Button lays it out, caps it (icon_max_width) and fades it
## (its icon colours) like any picture, at whatever size it is given.

## The initial's height as a share of the picture's.
const INITIAL_SHARE := 0.55
const INITIAL_MIN := 10

var width := 88
var height := 44
var initial := ""
var top := Color.WHITE
var low := Color.WHITE
var ink := Color.BLACK
var font: Font


## The placeholder for `name` at `picture_size`, in PaintedBackdrop mood `mood`.
static func make(name: String, picture_size: Vector2i, mood: int = 0) -> PlaceholderPicture:
	var picture := PlaceholderPicture.new()
	picture.width = maxi(picture_size.x, 1)
	picture.height = maxi(picture_size.y, 1)
	picture.initial = LevelCard.initial_of(name)
	var look := MapPlaceholder.look_for(mood)
	picture.top = _stop(look.sky_top)
	picture.low = _stop(look.sky_low)
	picture.ink = MapPlaceholder.ink_on(look)
	var theme := ThemeDB.get_project_theme()
	if theme != null and theme.has_font(&"font", &"Title"):
		picture.font = theme.get_font(&"font", &"Title")
	else:
		picture.font = ThemeDB.fallback_font
	return picture


## A look's stop (an sRGB triple) as a colour: the look's own, not a palette literal.
static func _stop(rgb: Vector3) -> Color:
	var colour := Color.BLACK
	colour.r = rgb.x
	colour.g = rgb.y
	colour.b = rgb.z
	return colour


func _get_width() -> int:
	return width


func _get_height() -> int:
	return height


func _has_alpha() -> bool:
	return false


func _draw(to_canvas_item: RID, pos: Vector2, modulate: Color, transpose: bool) -> void:
	_draw_rect(to_canvas_item, Rect2(pos, Vector2(width, height)), false, modulate, transpose)


func _draw_rect(
	to_canvas_item: RID, rect: Rect2, _tile: bool, modulate: Color, _transpose: bool
) -> void:
	var top_right := Vector2(rect.end.x, rect.position.y)
	var low_left := Vector2(rect.position.x, rect.end.y)
	var points := PackedVector2Array([rect.position, top_right, rect.end, low_left])
	var colours := PackedColorArray([top * modulate, top * modulate, low * modulate, low * modulate])
	RenderingServer.canvas_item_add_polygon(to_canvas_item, points, colours)
	if font == null or initial.is_empty():
		return
	var font_size := maxi(roundi(rect.size.y * INITIAL_SHARE), INITIAL_MIN)
	var words := font.get_string_size(initial, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var cap := font.get_ascent(font_size) - font.get_descent(font_size) * 0.5
	var at := rect.position + Vector2((rect.size.x - words.x) * 0.5, (rect.size.y + cap) * 0.5)
	font.draw_string(
		to_canvas_item, at, initial, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, ink * modulate
	)


func _draw_rect_region(
	to_canvas_item: RID,
	rect: Rect2,
	_src_rect: Rect2,
	modulate: Color,
	transpose: bool,
	_clip_uv: bool
) -> void:
	_draw_rect(to_canvas_item, rect, false, modulate, transpose)
