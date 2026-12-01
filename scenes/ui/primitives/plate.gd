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
## A token row was made (each rebuild): its host dresses it (a face, a right click menu).
signal row_built(index: int, row: Button)

const WIDTH := 220.0
## The mock's closed plate (30 px at 720 with the plate's pads) and its rows 32 px apart (round 5).
const HEAD_H := 28.0
const ROW_H := 34.0
const GAP := 6.0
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
var _role: Label
var _push: Control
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
	_column.theme_type_variation = &"PlateColumn"
	add_child(_column)
	_build_head()
	_rows = VBoxContainer.new()
	_rows.name = "Rows"
	_rows.theme_type_variation = &"PlateColumn"
	_column.add_child(_rows)


## Shows `who` at `seat` on the head row, with `role` ("host, you") in soft words after the name.
## A seat under 0 is no player's (the Unowned plate): an ink disc.
func setup(who: String, seat: int, role: String = "") -> void:
	player_name = who
	_name.text = who
	_head.tooltip_text = who if role.is_empty() else "%s (%s)" % [who, role]
	_disc.seat = seat
	_disc.initial = SeatColours.initial_of(who)
	_role.text = role
	_role.visible = not role.is_empty()
	_push.visible = not _role.visible
	_fit_name.call_deferred()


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
	# The role in soft words after the name ("host, you"); the name takes what is left and ends in
	# an ellipsis, the role never cuts.
	_role = Label.new()
	_role.name = "Role"
	_role.theme_type_variation = &"PebbleWordsSoft"
	_role.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_role.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_role.visible = false
	_role.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_role)
	# Without a role, an empty stretch takes the role's place, so the count chip and the chevron
	# stand on the plate's right edge on every plate (round 4 of card 5: they followed each name).
	_push = Control.new()
	_push.name = "Push"
	_push.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_push.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_push)
	# The name is as wide as its words up to the room left (_fit_name), so the role stands right
	# after it and a long name ends in an ellipsis.
	_name.size_flags_horizontal = Control.SIZE_FILL
	row.resized.connect(_fit_name, CONNECT_DEFERRED)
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
		_fit_name.call_deferred()


## The name's width: its words, or the room the head row leaves it (measured in the tree only: a
## Control's cached minimum size is not refreshed outside it).
func _fit_name() -> void:
	var row := _name.get_parent() as HBoxContainer
	if row == null or not is_inside_tree() or row.size.x <= 0.0:
		return
	var others := 0.0
	var shown := 0
	for child in row.get_children():
		var control := child as Control
		if control == null or not control.visible:
			continue
		shown += 1
		if control != _name:
			others += control.get_combined_minimum_size().x
	var room := row.size.x - others - row.get_theme_constant(&"separation") * maxi(shown - 1, 0)
	var font := _name.get_theme_font(&"font")
	var px := _name.get_theme_font_size(&"font_size")
	var want := ceilf(font.get_string_size(_name.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x) + 1.0
	_name.custom_minimum_size.x = clampf(want, 0.0, maxf(room, 0.0))


func _rebuild() -> void:
	if _rows == null:
		return
	# Its own glyph per state: a container resets a child's rotation when it lays it out, so the
	# turned chevron-right pointed right again (round 4, the critic: an open plate's chevron).
	_chevron.texture = IconButton.load_icon("chevron-down" if open else "chevron-right")
	# Open, the rows are the count; closed, the chip says it.
	_count.visible = not open or tokens.is_empty()
	_fit_name.call_deferred()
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
		row_built.emit(i, row)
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
