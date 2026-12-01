class_name SliderFocus
extends Control

## The focus ring of a slider (docs/THEME_GUIDE.md "UI Primitives"; UI mix card 2 round 3: hover
## is never focus). Godot's Slider has no focus style: it draws its `grabber_highlight` knob and
## `grabber_area_highlight` fill for the pointer and for keyboard focus alike. The theme makes
## that highlight the pointer's answer (a larger, deeper knob), and this overlay draws the theme's
## focus ring (the SliderFocusRing variation's panel, the double ring) outside the whole slider
## while it has visible focus, the way every other control shows focus.
##
## UIManager connects on_focus_changed to the root viewport, so every slider gets one on its first
## focus; it stays as the slider's child, drawing only while the slider has focus.

const NODE_NAME := "SliderFocus"
## How much taller than the slider the ring stands, each way (round 4: it nearly touched the lit
## knob's rim).
const GROW_Y := 2.0


## Gives `control` its ring when it is a slider that has none yet.
static func on_focus_changed(control: Control) -> void:
	if control is Slider and control.get_node_or_null(NODE_NAME) == null:
		attach(control as Slider)


## Adds the overlay to `slider` (idempotent) and returns it.
static func attach(slider: Slider) -> SliderFocus:
	var existing := slider.get_node_or_null(NODE_NAME) as SliderFocus
	if existing:
		return existing
	var ring := SliderFocus.new()
	ring.name = NODE_NAME
	slider.add_child(ring, false, Node.INTERNAL_MODE_BACK)
	return ring


## Whether the ring shows now: the slider has keyboard focus that is meant to be seen.
func is_lit() -> bool:
	var slider := get_parent() as Control
	return slider != null and slider.has_focus(true)


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var slider := get_parent() as Control
	slider.focus_entered.connect(queue_redraw)
	slider.focus_exited.connect(queue_redraw)


func _draw() -> void:
	if not is_lit():
		return
	draw_style_box(ring_style(), ring_rect())


## The rect the ring is laid round: GROW_Y taller than the slider each way, and as long as makes
## its round ends concentric with the lit knob at either end of the track (the knob's centre
## stands half its width in from the slider's end), so at 0 and at 1 the knob sits in the ring's
## end and never crosses it (round 4).
func ring_rect() -> Rect2:
	return rect_for(get_parent() as Control, size)


## ring_rect() for `slider` of `slider_size` (a gallery stages a focused slider with it).
static func rect_for(slider: Control, slider_size: Vector2) -> Rect2:
	var rect := Rect2(Vector2.ZERO, slider_size).grow_individual(0.0, GROW_Y, 0.0, GROW_Y)
	var knob := slider.get_theme_icon(&"grabber_highlight") if slider else null
	if knob == null:
		return rect
	var reach := rect.size.y * 0.5 - float(knob.get_width()) * 0.5
	return rect.grow_individual(reach, 0.0, reach, 0.0)


## The ring this overlay draws (the theme's SliderFocusRing panel).
func ring_style() -> StyleBox:
	return get_theme_stylebox(&"panel", &"SliderFocusRing")
