class_name SegmentPills
extends HBoxContainer

## A segmented choice (docs/THEME_GUIDE.md "UI Primitives"; plan card 2): a short row of sheet
## pills with 2 px track rims (3:1), the picked one the ink fill with cream words, as every pick
## among small controls is. A settings card's Quality or Text size. Single-select through one
## ButtonGroup; segment_selected fires only for a click, select() is silent. Each segment is a
## Button named for its id.

signal segment_selected(id: StringName)

const HEIGHT := 36.0
const MIN_WIDTH := 48.0
## add_gap's step: with the 4 px pill gap either side it reads as a break, as a rail's group gap.
const GROUP_GAP := 12.0

var selected: StringName = &""

var _segments: Dictionary = {}
var _group := ButtonGroup.new()


func _init() -> void:
	# The pills stand 4 px apart (the SegmentRow variation).
	theme_type_variation = &"SegmentRow"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_group.allow_unpress = false


## Adds a segment `id` with `label`; the first one added is picked. Returns its button.
func add_segment(id: StringName, label: String, tooltip: String = "") -> Button:
	var pill := Button.new()
	pill.name = String(id)
	pill.text = label
	pill.tooltip_text = tooltip
	pill.toggle_mode = true
	pill.button_group = _group
	pill.theme_type_variation = &"SegmentPill"
	pill.custom_minimum_size = Vector2(MIN_WIDTH, HEIGHT)
	pill.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pill.pressed.connect(_on_pressed.bind(id))
	add_child(pill)
	_segments[id] = pill
	if selected.is_empty():
		select(id)
	return pill


## A blank step of `step` px on top of the pills' own gap, setting the next pill apart from the
## ones before it (a state, not a choice: Quality's Custom). Proximity says which belong together.
func add_gap(step: float = GROUP_GAP) -> Control:
	var gap := Control.new()
	gap.name = "Gap%d" % get_child_count()
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gap.custom_minimum_size = Vector2(step, 0)
	add_child(gap)
	return gap


## Picks `id` without a signal.
func select(id: StringName) -> void:
	var pill: Button = _segments.get(id)
	if pill == null:
		return
	selected = id
	pill.set_pressed_no_signal(true)
	for other: StringName in _segments:
		if other != id:
			(_segments[other] as Button).set_pressed_no_signal(false)


## The button of segment `id`, or null.
func segment(id: StringName) -> Button:
	return _segments.get(id)


func _on_pressed(id: StringName) -> void:
	if id == selected:
		return
	selected = id
	segment_selected.emit(id)
