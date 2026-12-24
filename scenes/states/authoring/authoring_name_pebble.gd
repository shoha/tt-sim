class_name AuthoringNamePebble
extends PanelContainer

## The map's name top left while building, as a pebble: the name in the pebble's words and the
## soft word "editing" after it (AuthoringChrome.NAME_MODE_WORD), standing AuthoringChrome.EDGE in
## from the window's corner. A double click renames the map in place: the words give way to a field
## of the same width holding the name, Enter or a click away puts the words back. The field is the
## panel's name_edit, which the controller's name_changed and get_map_name read.

## Emitted when inline renaming ends (Enter, Escape, or focus exit).
signal rename_finished

## Room either side of the row inside the pebble, and between the name and the soft word.
const PAD := Pebble.PAD
const WORD_GAP := 12
## Widest the pebble grows (matches PlayHud.NAME_MAX); longer names ellipsize with full tooltip.
const MAX_WIDTH := 320.0
## The field's least width while renaming (a short name still gets room to type).
const FIELD_MIN_W := 200.0
const DEFAULT_TIP := "Map name: double-click or press Enter to rename"

## Widest the pebble grows (0: no cap); past it the map name ends in an ellipsis.
@export var max_width: float = MAX_WIDTH:
	set(value):
		max_width = value
		_refit_name()

## The field the name is typed in (hidden until a double click or Enter).
var name_edit: LineEdit

var _row: HBoxContainer
var _name: Label
var _mode: Label
var _styling := false
var _before_rename: String = ""


func _init() -> void:
	name = "MapNamePebble"
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	accessibility_name = "Map name"
	tooltip_text = DEFAULT_TIP
	custom_minimum_size = Vector2(0.0, Pebble.HEIGHT)
	_row = HBoxContainer.new()
	_row.name = "Row"
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.add_theme_constant_override("separation", WORD_GAP)
	add_child(_row)
	_name = Label.new()
	_name.name = "MapName"
	_name.theme_type_variation = &"PebbleWordsStrong"
	_name.clip_text = true
	_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_name.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.add_child(_name)
	_mode = Label.new()
	_mode.name = "MapMode"
	_mode.text = AuthoringChrome.NAME_MODE_WORD
	_mode.theme_type_variation = &"PebbleWords"
	_mode.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_mode.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.add_child(_mode)
	name_edit = LineEdit.new()
	name_edit.name = "MapNameEdit"
	name_edit.tooltip_text = "Map name: Enter to keep, Esc to cancel"
	name_edit.accessibility_name = "Map name"
	name_edit.placeholder_text = NewMap.DEFAULT_NAME
	name_edit.mouse_default_cursor_shape = Control.CURSOR_IBEAM
	name_edit.visible = false
	name_edit.custom_minimum_size = Vector2(FIELD_MIN_W, 0.0)
	name_edit.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	name_edit.text_changed.connect(
		func(text: String) -> void:
			_name.text = _shown(text)
			_refit_name()
	)
	name_edit.text_submitted.connect(func(_text: String) -> void: end_rename())
	name_edit.focus_exited.connect(end_rename)
	name_edit.gui_input.connect(_on_name_edit_gui_input)
	_row.add_child(name_edit)
	gui_input.connect(_on_gui_input)
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)
	_name.theme_changed.connect(_refit_name, CONNECT_DEFERRED)
	_mode.theme_changed.connect(_refit_name, CONNECT_DEFERRED)


func _notification(what: int) -> void:
	# An override on self sends THEME_CHANGED again: the flag stops the loop.
	if what == NOTIFICATION_ENTER_TREE:
		_refit_name()
		return
	if what != NOTIFICATION_THEME_CHANGED or _styling:
		return
	_styling = true
	var plate := get_theme_stylebox(&"normal", &"Pebble").duplicate() as StyleBox
	plate.content_margin_left = PAD
	plate.content_margin_right = PAD
	plate.content_margin_top = 0.0
	plate.content_margin_bottom = 0.0
	add_theme_stylebox_override(&"panel", plate)
	_mode.add_theme_color_override(&"font_color", ThemeColors.of(self, ThemeColors.TEXT_SOFT))
	_styling = false
	_refit_name()


func _draw() -> void:
	if has_focus():
		var ring := get_theme_stylebox(&"focus", &"Pebble")
		if ring != null:
			draw_style_box(ring, Rect2(Vector2.ZERO, size))


## True while the map name is cut by `max_width` (the full name then leads the tooltip).
func is_cut() -> bool:
	if max_width <= 0.0:
		return false
	return _name_natural_width() > _name_room() + 0.5


## Shows `map_name` (the field's text too), without a signal.
func set_map_name(map_name: String) -> void:
	name_edit.text = map_name
	_name.text = _shown(map_name)
	_refit_name()


## Opens the field for typing, holding the name, all of it selected.
func begin_rename() -> void:
	if name_edit.visible:
		return
	_before_rename = name_edit.text
	var cap := maxf(FIELD_MIN_W, max_width - PAD * 2.0) if max_width > 0.0 else INF
	name_edit.custom_minimum_size.x = clampf(_name.size.x + _mode.size.x, FIELD_MIN_W, cap)
	_name.visible = false
	_mode.visible = false
	name_edit.visible = true
	name_edit.grab_focus()
	name_edit.select_all()


## Puts the words back (Enter, Escape, or a click away from the field).
func end_rename() -> void:
	if not name_edit.visible:
		return
	name_edit.visible = false
	_name.visible = true
	_mode.visible = true
	_name.text = _shown(name_edit.text)
	_refit_name()
	if name_edit.has_focus():
		name_edit.release_focus()
	rename_finished.emit()


func _on_name_edit_gui_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_cancel"):
		if name_edit.text != _before_rename:
			name_edit.text = _before_rename
			_name.text = _shown(_before_rename)
			name_edit.text_changed.emit(_before_rename)
		end_rename()
		name_edit.accept_event()


func _on_gui_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if click != null and click.double_click and click.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		begin_rename()
		return
	if event.is_action_pressed(&"ui_accept"):
		accept_event()
		begin_rename()


func _name_natural_width() -> float:
	var font := _name.get_theme_font(&"font")
	var px := _name.get_theme_font_size(&"font_size")
	return ceilf(font.get_string_size(_name.text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x)


func _name_room() -> float:
	var mode_w := _mode.get_combined_minimum_size().x
	return maxf(max_width - PAD * 2.0 - float(WORD_GAP) - mode_w, 0.0)


func _refit_name() -> void:
	if _name == null or _mode == null:
		return
	var natural := _name_natural_width()
	if max_width > 0.0:
		var room := _name_room()
		_name.custom_minimum_size.x = minf(natural, room)
		tooltip_text = (
			"%s — double-click or press Enter to rename" % _name.text
			if natural > room + 0.5
			else DEFAULT_TIP
		)
	else:
		_name.custom_minimum_size.x = natural
		tooltip_text = DEFAULT_TIP


static func _shown(text: String) -> String:
	var trimmed := text.strip_edges()
	return trimmed if trimmed != "" else NewMap.DEFAULT_NAME
