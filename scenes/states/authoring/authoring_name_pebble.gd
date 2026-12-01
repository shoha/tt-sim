class_name AuthoringNamePebble
extends PanelContainer

## The map's name top left while building, the mix's pebble (UI mix card 4, board item 80): the
## name in the pebble's words and the soft word "editing" after it (AuthoringChrome.NAME_MODE_WORD),
## standing AuthoringChrome.EDGE in from the window's corner. It replaces the name field at the top
## of the tool's card. A double click renames the map in place: the words give way to a field of the
## same width holding the name, Enter or a click away puts the words back. The field is the panel's
## name_edit, so the controller's name_changed and get_map_name are unchanged.

## Room either side of the row inside the pebble, and between the name and the soft word.
const PAD := 20.0
const WORD_GAP := 12
## The field's least width while renaming (a short name still gets room to type).
const FIELD_MIN_W := 200.0

## The field the name is typed in (hidden until a double click).
var name_edit: LineEdit

var _row: HBoxContainer
var _name: Label
var _mode: Label
var _styling := false


func _init() -> void:
	name = "MapNamePebble"
	mouse_filter = Control.MOUSE_FILTER_STOP
	tooltip_text = "Map name: double-click to rename"
	custom_minimum_size = Vector2(0.0, Pebble.HEIGHT)
	_row = HBoxContainer.new()
	_row.name = "Row"
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.add_theme_constant_override("separation", WORD_GAP)
	add_child(_row)
	_name = Label.new()
	_name.name = "MapName"
	_name.theme_type_variation = &"PebbleWordsStrong"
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
	name_edit.tooltip_text = "Map name: Enter to keep it"
	name_edit.accessibility_name = "Map name"
	name_edit.placeholder_text = NewMap.DEFAULT_NAME
	name_edit.visible = false
	name_edit.custom_minimum_size = Vector2(FIELD_MIN_W, 0.0)
	name_edit.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	name_edit.text_changed.connect(func(text: String) -> void: _name.text = _shown(text))
	name_edit.text_submitted.connect(func(_text: String) -> void: end_rename())
	name_edit.focus_exited.connect(end_rename)
	_row.add_child(name_edit)
	gui_input.connect(_on_gui_input)


func _notification(what: int) -> void:
	# An override on self sends THEME_CHANGED again: the flag stops the loop.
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


## Shows `map_name` (the field's text too), without a signal.
func set_map_name(map_name: String) -> void:
	name_edit.text = map_name
	_name.text = _shown(map_name)


## The name shown in the words.
func shown_name() -> String:
	return _name.text


## Opens the field for typing, holding the name, all of it selected.
func begin_rename() -> void:
	if name_edit.visible:
		return
	name_edit.custom_minimum_size.x = maxf(FIELD_MIN_W, _name.size.x + _mode.size.x)
	_name.visible = false
	_mode.visible = false
	name_edit.visible = true
	name_edit.grab_focus()
	name_edit.select_all()


## Puts the words back (Enter, or a click away from the field).
func end_rename() -> void:
	if not name_edit.visible:
		return
	name_edit.visible = false
	_name.visible = true
	_mode.visible = true
	_name.text = _shown(name_edit.text)
	if name_edit.has_focus():
		name_edit.release_focus()


## Whether the field is open for typing.
func is_renaming() -> bool:
	return name_edit.visible


func _on_gui_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	if click != null and click.double_click and click.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		begin_rename()


static func _shown(text: String) -> String:
	var trimmed := text.strip_edges()
	return trimmed if trimmed != "" else NewMap.DEFAULT_NAME
