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
## The widest a plate grows so its name and role ("host, you") both show whole: at 1280x720 the
## plates still end well left of the board's middle. Past it the role shortens, then leaves for
## the tooltip, and the plate stays WIDTH.
const WIDTH_MAX := 288.0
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

## The tallest the token list may stand (0: no cap). Past it the list scrolls inside the plate,
## which keeps its rounded foot, and a fade over the cut row says more waits below (round 7, G9:
## the GM's twenty tokens pushed every other plate off the screen). PlayPlates sets it.
var max_list_height := 0.0:
	set(value):
		if is_equal_approx(value, max_list_height):
			return
		max_list_height = value
		_fit_list.call_deferred()

var player_name := ""
var tokens := PackedStringArray()

var _column: VBoxContainer
var _head: Button
var _disc: SeatDisc
var _name: Label
var _role: Label
## The role as setup() gave it; _fit_name shows it whole, shortened or not at all.
var _role_words := ""
var _count: PanelContainer
var _count_label: Label
var _chevron: TextureRect
var _rows: VBoxContainer
var _frame: Control
var _scroll: ScrollContainer
var _list: VBoxContainer
var _fade: MoreBelowFade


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
	_build_list()


## Shows `who` at `seat` on the head row, with `role` ("host, you") in soft words after the name.
## A seat under 0 is no player's (the Unowned plate): an ink disc.
func setup(who: String, seat: int, role: String = "") -> void:
	player_name = who
	_name.text = who
	_head.tooltip_text = who if role.is_empty() else "%s (%s)" % [who, role]
	_disc.seat = seat
	_disc.initial = SeatColours.initial_of(who)
	_role_words = role
	_role.text = role
	_role.visible = not role.is_empty()
	_name.size_flags_horizontal = (
		Control.SIZE_FILL if _role.visible else Control.SIZE_EXPAND_FILL
	)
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


## The token list's height as it stands now (0 while closed): whole, or the cap when it scrolls.
func list_height() -> float:
	return _frame.get_combined_minimum_size().y if _rows.visible else 0.0


## Whether the list runs past max_list_height and scrolls inside the plate.
func list_capped() -> bool:
	return _rows.visible and _scroll.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED


## The token list under the head: the gap, then the rows in a scroll that only scrolls past
## max_list_height (Margin/Content, the path MoreBelowFade.cut_reach reads), its fade over it.
func _build_list() -> void:
	var gap := Control.new()
	gap.name = "Gap"
	gap.custom_minimum_size = Vector2(0, GAP)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rows.add_child(gap)
	# A plain Control as tall as the scroll (_fit_list), the scroll and the fade anchored over it:
	# a MarginContainer here took the theme's margins (16 px over and under the rows, round 7).
	_frame = Control.new()
	_frame.name = "List"
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rows.add_child(_frame)
	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_frame.add_child(_scroll)
	_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var margin := VBoxContainer.new()
	margin.name = "Margin"
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scroll.add_child(margin)
	_list = VBoxContainer.new()
	_list.name = "Content"
	_list.theme_type_variation = &"PlateColumn"
	_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_list.minimum_size_changed.connect(_fit_list, CONNECT_DEFERRED)
	margin.add_child(_list)
	_fade = MoreBelowFade.new()
	_fade.source = func() -> ScrollContainer: return _scroll
	_fade.band_role = ThemeColors.SURFACE_RAISED
	_fade.chevron = true
	_fade.visible = false
	_frame.add_child(_fade)


## The list whole, or capped at max_list_height and scrolling, the fade shown only then.
func _fit_list() -> void:
	var whole := _list.get_combined_minimum_size().y
	var capped := max_list_height > 0.0 and whole > max_list_height + 0.5
	_scroll.vertical_scroll_mode = (
		ScrollContainer.SCROLL_MODE_AUTO if capped else ScrollContainer.SCROLL_MODE_DISABLED
	)
	_frame.custom_minimum_size.y = floorf(max_list_height) if capped else whole
	_fade.visible = capped
	_fade.set_process(capped)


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
	# With a role the name is as wide as its words up to the room left (_fit_name), so the role
	# stands right after it; without one the name takes all the room before the chip (setup()), so
	# the chip and chevron stand on the plate's right edge and a name cuts only when it must.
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


## The role's short form: its last part ("host, you" gives "you"). Pure.
static func short_role(role: String) -> String:
	var parts := role.split(",")
	return parts[parts.size() - 1].strip_edges()


## The name's width: its words, or the room the head row leaves it (measured in the tree only: a
## Control's cached minimum size is not refreshed outside it). The name wins over the role: the
## role shortens ("host, you" to "you"), then leaves for the tooltip (setup() puts it there)
## before the name is cut; a name too long even alone ends in an ellipsis.
func _fit_name() -> void:
	if _role_words.is_empty():
		# The name expands into the free room on its own.
		_name.custom_minimum_size.x = 0.0
		return
	var row := _name.get_parent() as HBoxContainer
	if row == null or not is_inside_tree() or row.size.x <= 0.0:
		return
	var others := 0.0
	var shown := 0
	for child in row.get_children():
		var control := child as Control
		if control == null or control == _role or not (control.visible or control == _name):
			continue
		shown += 1
		if control != _name:
			others += control.get_combined_minimum_size().x
	var gap := float(row.get_theme_constant(&"separation"))
	var room := row.size.x - others - gap * maxi(shown - 1, 0)
	# What the plate spends outside the name and its role, the same at any width.
	var frame := size.x - room
	var want := _text_width(_name, _name.text)
	var role := ""
	var width := WIDTH
	for words: String in [_role_words, short_role(_role_words)]:
		var need := ceilf(frame + want + gap + _text_width(_role, words))
		if need <= WIDTH_MAX:
			role = words
			width = maxf(WIDTH, need)
			break
	if not is_equal_approx(custom_minimum_size.x, width):
		custom_minimum_size.x = width
		if size.x > width and not (get_parent() is Container):
			size.x = width
	_role.text = role
	_role.visible = not role.is_empty()
	_name.size_flags_horizontal = (
		Control.SIZE_FILL if _role.visible else Control.SIZE_EXPAND_FILL
	)
	_name.custom_minimum_size.x = want if _role.visible else 0.0


static func _text_width(label: Label, text: String) -> float:
	var font := label.get_theme_font(&"font")
	var px := label.get_theme_font_size(&"font_size")
	return ceilf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x) + 1.0


func _rebuild() -> void:
	if _rows == null:
		return
	# Its own glyph per state: a container resets a child's rotation when it lays it out, so the
	# turned chevron-right pointed right again (round 4, the critic: an open plate's chevron).
	_chevron.texture = IconButton.load_icon("chevron-down" if open else "chevron-right")
	# Open, the rows are the count; closed, the chip says it.
	_count.visible = not open or tokens.is_empty()
	_fit_name.call_deferred()
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_rows.visible = open and not tokens.is_empty()
	_fit_list.call_deferred()
	if not _rows.visible:
		return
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
	_list.add_child(row)
	return row


func _on_head_pressed() -> void:
	open = not open
	open_changed.emit(open)


func _on_more_pressed() -> void:
	show_all = true
	more_pressed.emit()
