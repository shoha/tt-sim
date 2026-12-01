class_name InsetField
extends LineEdit

## The mix's field (docs/THEME_GUIDE.md "UI Primitives"; plan card 2): the room code and search.
## A 40 px pill in the inset fill with a 2 px soft-ink rim (3:1 and more on the sheet, on
## parchment and on the desk's lightest wood) and an inner top shade, never a contact shadow: a
## field is a well, it does not press. `search` adds a magnifier at the left (drawn from the
## soft role, so no icon file is needed) and makes room for it.
##
## The look is the theme's (InsetField, InsetFieldSearch, InsetFieldShade, InsetFieldError); this
## script only draws the shade, the error rim and the magnifier over the built-in field, from
## roles. A field that cannot be edited is hollow (the theme's read_only box) and draws no shade:
## a well with nothing in it to press (round 4).

const HEIGHT := 40.0
## The magnifier: its lens's centre from the field's left and its radius.
const LENS_X := 24.0
const LENS_R := 6.0

@export var search: bool = false:
	set(value):
		search = value
		theme_type_variation = &"InsetFieldSearch" if value else &"InsetField"
		queue_redraw()

## What was typed cannot be used (a room code that names no room): the rim turns the danger role.
## The host says why in words beside it; the colour is never the only cue (C7).
@export var error: bool = false:
	set(value):
		error = value
		queue_redraw()


func _init() -> void:
	theme_type_variation = &"InsetField"
	custom_minimum_size = Vector2(0, HEIGHT)


func _draw() -> void:
	var shade := get_theme_stylebox(&"panel", &"InsetFieldShade")
	if shade and editable:
		draw_style_box(shade, Rect2(Vector2.ZERO, size))
	if error and editable:
		draw_style_box(get_theme_stylebox(&"panel", &"InsetFieldError"), Rect2(Vector2.ZERO, size))
	if search:
		var soft := ThemeColors.of(
			self, ThemeColors.TEXT_SOFT if editable else ThemeColors.TEXT_OFF
		)
		var lens := Vector2(LENS_X, size.y * 0.5 - 1.5)
		draw_arc(lens, LENS_R, 0.0, TAU, 24, soft, 2.0, true)
		var dir := Vector2(1, 1).normalized()
		draw_line(lens + dir * LENS_R, lens + dir * (LENS_R + 5.0), soft, 2.5, true)
