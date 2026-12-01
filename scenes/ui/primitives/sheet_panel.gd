class_name SheetPanel
extends PanelContainer

## The sheet that stops play (docs/THEME_GUIDE.md "UI Primitives"; plan card 2): settings,
## dialogs, the desk's panels. Cream on both leaves, 32 px in (the SheetPanel variation), its
## header a 32 px heading (Title) over an optional 14 px caption, and an optional close X at the
## right, a PebbleGhost (the quiet control, never bare). The body below takes the screen's rows.

signal close_requested

var title_label: Label
var caption_label: Label
var close_button: Pebble
## Where the screen puts its rows.
var body: VBoxContainer


func _init() -> void:
	theme_type_variation = &"SheetPanel"
	var column := VBoxContainer.new()
	column.name = "Column"
	column.theme_type_variation = &"SheetColumn"
	add_child(column)
	var header := HBoxContainer.new()
	header.name = "Header"
	header.theme_type_variation = &"SettingRow"
	column.add_child(header)
	var lines := VBoxContainer.new()
	lines.name = "Lines"
	lines.theme_type_variation = &"SettingLines"
	lines.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(lines)
	title_label = Label.new()
	title_label.name = "Title"
	title_label.theme_type_variation = &"Title"
	lines.add_child(title_label)
	caption_label = Label.new()
	caption_label.name = "Caption"
	caption_label.theme_type_variation = &"Caption"
	caption_label.visible = false
	lines.add_child(caption_label)
	close_button = Pebble.make("", "x", Pebble.Kind.GHOST)
	close_button.name = "CloseButton"
	close_button.tooltip_text = "Close"
	close_button.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	close_button.visible = false
	close_button.pressed.connect(func() -> void: close_requested.emit())
	header.add_child(close_button)
	body = VBoxContainer.new()
	body.name = "Body"
	body.theme_type_variation = &"SettingLines"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(body)


## Titles the sheet; a `caption` line shows under the heading when given, the close X when
## `closable`.
func setup(title: String, caption: String = "", closable: bool = false) -> void:
	title_label.text = title
	caption_label.text = caption
	caption_label.visible = not caption.is_empty()
	close_button.visible = closable
