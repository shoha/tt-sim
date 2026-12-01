class_name PickRingOverlay
extends Control

## The pick ring of a picture tile or a card laid OVER its picture (docs/THEME_GUIDE.md "UI
## Primitives"; UI mix card 2 round 4, the coordinator's ruling 2): the tile's pressed stylebox
## (PickRingStyle with `over_content`) draws only the tile's box under the picture, and this child,
## drawn after the picture, lays the ring 4 px in, so a band of the tile's fill shows between its
## edge and the ring and the tile does not grow. It follows the button's state (picked, picked
## under the pointer) and draws nothing while it is not picked or cannot act.

const NODE_NAME := &"PickRing"


## Adds the overlay to `button` (once) as its last child; returns it.
static func attach(button: BaseButton) -> PickRingOverlay:
	var existing := button.get_node_or_null(NodePath(String(NODE_NAME))) as PickRingOverlay
	if existing != null:
		button.move_child(existing, -1)
		return existing
	var overlay := PickRingOverlay.new()
	overlay.name = NODE_NAME
	button.add_child(overlay)
	return overlay


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var button := get_parent() as BaseButton
	if button != null:
		# The button redraws on every state change (pressed, hover, disabled, theme): follow it.
		button.draw.connect(queue_redraw)


func _draw() -> void:
	var style := ring_style(get_parent() as BaseButton)
	if style != null:
		style.draw_ring(get_canvas_item(), Rect2(Vector2.ZERO, size))


## The PickRingStyle `button` draws now when its ring lies over its content, else null. Pure.
static func ring_style(button: BaseButton) -> PickRingStyle:
	if button == null or button.disabled or not button.button_pressed:
		return null
	var item := &"hover_pressed" if button.is_hovered() else &"pressed"
	var style := button.get_theme_stylebox(item) as PickRingStyle
	if style == null or not style.over_content:
		return null
	return style
