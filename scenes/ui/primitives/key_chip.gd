class_name KeyChip
extends PanelContainer

## A key's letter on a small chip (docs/THEME_GUIDE.md "UI Primitives"; plan card 2): the rail's
## tool keys, the hint bar, the help overlay. An inset chip with a 1 px track rim (3:1) and the
## key in ink caption type (the KeyChip and KeyChipLabel variations).
##
## place_inside() puts a chip in a corner of its parent with room to spare: at least `clear_px`
## (4 px) from every edge of the parent, never tangent to one (the owner's note on the rail,
## where the key letters sat on the pebbles' corners). It follows the parent's resizes.

## The least room between a placed chip and each edge of its parent.
const CLEAR := 4.0

@export var text: String = "":
	set(value):
		text = value
		if _label:
			_label.text = value
		_replace()

var _label: Label
var _anchor: Corner = CORNER_BOTTOM_RIGHT
var _clear := CLEAR
var _placed := false


func _init() -> void:
	theme_type_variation = &"KeyChip"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label = Label.new()
	_label.name = "Key"
	_label.theme_type_variation = &"KeyChipLabel"
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	add_child(_label)


## A chip showing `key`.
static func make(key: String) -> KeyChip:
	var chip := KeyChip.new()
	chip.text = key
	return chip


## Places this chip (a child of `container`) in the `anchor` corner of the container's rect,
## at least `clear_px` from every edge, and keeps it there when the container resizes. Returns
## false when the chip cannot fit with that room on some axis: it is then centred on that axis
## (it crosses both edges rather than sitting on one).
func place_inside(
	container: Control, anchor: Corner = CORNER_BOTTOM_RIGHT, clear_px := CLEAR
) -> bool:
	assert(get_parent() == container, "KeyChip.place_inside: the chip must be the parent's child")
	_anchor = anchor
	_clear = maxf(clear_px, CLEAR)
	if not _placed:
		_placed = true
		container.resized.connect(_replace)
	return _replace()


## Whether the chip stands at least `clear_px` inside every edge of its parent. Pure read.
func is_clear_inside(clear_px := CLEAR) -> bool:
	var parent := get_parent() as Control
	if parent == null:
		return false
	var room := Rect2(Vector2.ZERO, parent.size).grow(-clear_px)
	return room.encloses(Rect2(position, size))


func _replace() -> bool:
	var parent := get_parent() as Control
	if not _placed or parent == null:
		return false
	size = get_combined_minimum_size()
	var room := parent.size - Vector2.ONE * _clear * 2.0
	var fits := room.x >= size.x and room.y >= size.y
	var right := _anchor == CORNER_TOP_RIGHT or _anchor == CORNER_BOTTOM_RIGHT
	var bottom := _anchor == CORNER_BOTTOM_LEFT or _anchor == CORNER_BOTTOM_RIGHT
	# Whole pixels, rounded away from the edge it is anchored to, so the room never shrinks.
	var x := floorf(parent.size.x - _clear - size.x) if right else ceilf(_clear)
	var y := floorf(parent.size.y - _clear - size.y) if bottom else ceilf(_clear)
	if room.x < size.x:
		x = roundf((parent.size.x - size.x) * 0.5)
	if room.y < size.y:
		y = roundf((parent.size.y - size.y) * 0.5)
	position = Vector2(x, y)
	return fits
