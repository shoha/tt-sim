class_name KeyChip
extends PanelContainer

## A key's letter on a small chip (docs/THEME_GUIDE.md "UI Primitives"; plan card 2): the rail's
## tool keys, the hint bar, the help overlay. An inset chip with a 1 px track rim (3:1) and the
## key in ink caption type (the KeyChip and KeyChipLabel variations).
##
## place_inside() puts a chip in a corner of its parent with room to spare: `clear_px` (CLEAR, 8
## px) from every edge of the parent where that fits, down to FLOOR (4 px) where it does not, never
## tangent to one (the owner's note on the rail, where the key letters sat on the pebbles'
## corners). A parent too small for the floor is a layout fault: the chip stays in its corner at
## the floor and place_inside() reports it with push_error (UI mix card 2 round 3: centering it
## instead put it across the parent's edges). It follows the parent's resizes.

## The room a placed chip keeps from each edge of its parent, and the least it may keep.
const CLEAR := 8.0
const FLOOR := 4.0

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
## `clear_px` from every edge (at least FLOOR), less down to FLOOR on an axis where that does not
## fit, and keeps it there when the container resizes. Returns false, after a push_error naming
## the sizes, when the container is too small for the chip even at FLOOR: the chip then stays in
## its corner at FLOOR and crosses the far edge, a fault to fix in the layout, never hidden.
func place_inside(
	container: Control, anchor: Corner = CORNER_BOTTOM_RIGHT, clear_px := CLEAR
) -> bool:
	assert(get_parent() == container, "KeyChip.place_inside: the chip must be the parent's child")
	_anchor = anchor
	_clear = maxf(clear_px, FLOOR)
	if not _placed:
		_placed = true
		container.resized.connect(_replace)
	var fits := _replace()
	if not fits:
		push_error(
			(
				"KeyChip.place_inside: '%s' (%s) does not fit in %s with %d px clear"
				% [text, size, container.size, int(FLOOR)]
			)
		)
	return fits


## Whether the chip stands at least `clear_px` inside every edge of its parent. Pure read.
func is_clear_inside(clear_px := FLOOR) -> bool:
	var parent := get_parent() as Control
	if parent == null:
		return false
	var room := Rect2(Vector2.ZERO, parent.size).grow(-clear_px)
	return room.encloses(Rect2(position, size))


## Re-places the chip; false when its parent cannot hold it at FLOOR on some axis.
func _replace() -> bool:
	var parent := get_parent() as Control
	if not _placed or parent == null:
		return false
	size = get_combined_minimum_size()
	var right := _anchor == CORNER_TOP_RIGHT or _anchor == CORNER_BOTTOM_RIGHT
	var bottom := _anchor == CORNER_BOTTOM_LEFT or _anchor == CORNER_BOTTOM_RIGHT
	var clear_x := _room_on(parent.size.x, size.x)
	var clear_y := _room_on(parent.size.y, size.y)
	# Whole pixels, rounded away from the edge it is anchored to, so the room never shrinks.
	var x := floorf(parent.size.x - clear_x - size.x) if right else ceilf(clear_x)
	var y := floorf(parent.size.y - clear_y - size.y) if bottom else ceilf(clear_y)
	position = Vector2(x, y)
	return parent.size.x - size.x >= FLOOR * 2.0 and parent.size.y - size.y >= FLOOR * 2.0


## The room kept on one axis: the asked clearance where it fits, else what the axis leaves each
## side, but never under FLOOR.
func _room_on(parent_len: float, chip_len: float) -> float:
	return clampf(floorf((parent_len - chip_len) * 0.5), FLOOR, _clear)
