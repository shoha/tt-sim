class_name Plate
extends PanelContainer

## A player's plate (docs/THEME_GUIDE.md "UI Primitives"; plan card 2): a parchment pebble slab
## one fixed width (WIDTH, 220), a 36 px head row (the seat disc, the name cut with an ellipsis,
## a count chip and a chevron) and, while open, one 34 px row per token below an 8 px gap.
##
## Model. The plate lists at most `row_cap` tokens; past that the last row says "and N more",
## which opens the full list (`show_all`) and emits more_pressed, so the GM's own plate with many
## tokens never grows past the screen. Clicking the head opens or closes the plate and emits
## open_changed; the setters (`open`, `show_all`, set_tokens) are silent. Token rows are Buttons
## named Token<i>; the head is HeadButton, the more row MoreButton (the bridge clicks them).

signal open_changed(open: bool)
signal token_pressed(index: int)
signal more_pressed

const WIDTH := 220.0
const HEAD_H := 36.0
const ROW_H := 34.0
const GAP := 8.0
const ROW_CAP := 5

@export var open: bool = true:
	set(value):
		open = value
		_rebuild()

## How many token rows show before the "and N more" row.
@export var row_cap: int = ROW_CAP:
	set(value):
		row_cap = maxi(value, 1)
		_rebuild()

## True once the full list is open (after "and N more").
var show_all := false:
	set(value):
		show_all = value
		_rebuild()

var player_name := ""
var tokens := PackedStringArray()

var _column: VBoxContainer
var _head: Button
var _disc: SeatDisc
var _name: Label
var _count: PanelContainer
var _count_label: Label
var _chevron: TextureRect
var _rows: VBoxContainer


func _init() -> void:
	theme_type_variation = &"Plate"
	custom_minimum_size = Vector2(WIDTH, 0)
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_column = VBoxContainer.new()
	_column.name = "Column"
	_column.theme_type_variation = &"BoxContainerSnug"
	add_child(_column)
	_build_head()
	_rows = VBoxContainer.new()
	_rows.name = "Rows"
	_rows.theme_type_variation = &"BoxContainerSnug"
	_column.add_child(_rows)


## Shows `who` at `seat` on the head row.
func setup(who: String, seat: int) -> void:
	player_name = who
	_name.text = who
	_name.tooltip_text = who
	_disc.seat = seat
	_disc.initial = SeatColours.initial_of(who)


## The tokens this player has, by name. Silent.
func set_tokens(names: PackedStringArray) -> void:
	tokens = names
	_count_label.text = str(names.size())
	_rebuild()


## How many token rows show now (the "and N more" row not counted).
func visible_rows() -> int:
	if not open:
		return 0
	return tokens.size() if show_all or tokens.size() <= row_cap else row_cap - 1


## How many tokens the "and N more" row stands for (0 when it does not show).
func more_count() -> int:
	return 0 if not open else tokens.size() - visible_rows()


func _build_head() -> void:
	_head = Button.new()
	_head.name = "HeadButton"
	_head.theme_type_variation = &"PlateHead"
	_head.custom_minimum_size = Vector2(0, HEAD_H)
	_head.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_head.pressed.connect(_on_head_pressed)
	_column.add_child(_head)
	var row := HBoxContainer.new()
	row.name = "HeadRow"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.theme_type_variation = &"BoxContainerSpaced"
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 4.0
	row.offset_right = -4.0
	_head.add_child(row)
	_disc = SeatDisc.new()
	_disc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_disc)
	_name = Label.new()
	_name.name = "Name"
	_name.theme_type_variation = &"H3"
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_name.clip_text = true
	_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_name)
	_count = PanelContainer.new()
	_count.name = "Count"
	_count.theme_type_variation = &"PebbleCount"
	_count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_count_label = Label.new()
	_count_label.theme_type_variation = &"PebbleCountLabel"
	_count_label.text = "0"
	_count.add_child(_count_label)
	row.add_child(_count)
	_chevron = TextureRect.new()
	_chevron.name = "Chevron"
	_chevron.texture = IconButton.load_icon("chevron-right")
	_chevron.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_chevron.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_chevron.custom_minimum_size = Vector2(Pebble.CHEVRON, Pebble.CHEVRON)
	_chevron.pivot_offset = Vector2(Pebble.CHEVRON, Pebble.CHEVRON) * 0.5
	_chevron.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_chevron.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_chevron)


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and _chevron:
		_chevron.self_modulate = ThemeColors.of(self, ThemeColors.TEXT_SOFT)


func _rebuild() -> void:
	if _rows == null:
		return
	# Its own glyph per state: a container resets a child's rotation when it lays it out, so the
	# turned chevron-right pointed right again (round 4, the critic: an open plate's chevron).
	_chevron.texture = IconButton.load_icon("chevron-down" if open else "chevron-right")
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	_rows.visible = open and not tokens.is_empty()
	if not _rows.visible:
		return
	var gap := Control.new()
	gap.name = "Gap"
	gap.custom_minimum_size = Vector2(0, GAP)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rows.add_child(gap)
	for i in visible_rows():
		var row := _row("Token%d" % i, tokens[i])
		row.pressed.connect(func() -> void: token_pressed.emit(i))
	var more := more_count()
	if more > 0:
		var row := _row("MoreButton", "and %d more" % more)
		# PlateMore: the names' own pads, so its words start where theirs do (round 4: the link's
		# pads put it 4 px left of them).
		row.theme_type_variation = &"PlateMore"
		row.pressed.connect(_on_more_pressed)


func _row(row_name: String, words: String) -> Button:
	var row := Button.new()
	row.name = row_name
	row.text = words
	row.theme_type_variation = &"PlateRow"
	row.alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.clip_text = true
	row.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.custom_minimum_size = Vector2(0, ROW_H)
	row.tooltip_text = words
	_rows.add_child(row)
	return row


func _on_head_pressed() -> void:
	open = not open
	open_changed.emit(open)


func _on_more_pressed() -> void:
	show_all = true
	more_pressed.emit()
