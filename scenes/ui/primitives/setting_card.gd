class_name SettingCard
extends PanelContainer

## One setting on its own card (docs/THEME_GUIDE.md "UI Primitives"; plan card 2, the owner's
## note of 2026-11-30: "make sure that the controls are aligned vertically in their cards
## properly and that there is a proper amount of padding to the cards"). The inset card, at
## least HEIGHT (72) tall and 24 px in from each side (the SettingCard variation); at the left
## the setting's name (H3) over its sentence (Caption, soft), at the right its control, centred
## on the card's middle. The alignment probe (tools/render_jobs/probes/ui_align.gd) measures
## every visible SettingCard from the window's pixels.

const HEIGHT := 72.0

## The control at the right (a switch, a slider, SegmentPills ...), or null.
var control: Control

var title_label: Label
var sentence_label: Label

var _row: HBoxContainer
var _slot: CenterContainer


func _init() -> void:
	theme_type_variation = &"SettingCard"
	custom_minimum_size = Vector2(0, HEIGHT)
	_row = HBoxContainer.new()
	_row.name = "Row"
	_row.theme_type_variation = &"SettingRow"
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_row)
	var lines := VBoxContainer.new()
	lines.name = "Lines"
	lines.theme_type_variation = &"SettingLines"
	lines.alignment = BoxContainer.ALIGNMENT_CENTER
	lines.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.add_child(lines)
	title_label = Label.new()
	title_label.name = "Title"
	title_label.theme_type_variation = &"H3"
	lines.add_child(title_label)
	sentence_label = Label.new()
	sentence_label.name = "Sentence"
	sentence_label.theme_type_variation = &"Caption"
	# One line, cut with an ellipsis (the whole sentence in its tooltip), so every card keeps
	# its 72 px and the controls their column.
	sentence_label.clip_text = true
	sentence_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	sentence_label.mouse_filter = Control.MOUSE_FILTER_PASS
	lines.add_child(sentence_label)
	_slot = CenterContainer.new()
	_slot.name = "Slot"
	_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_slot.size_flags_vertical = Control.SIZE_FILL
	_row.add_child(_slot)


## A card naming the setting `title` and saying what it does in `sentence`.
static func make(title: String, sentence: String, with: Control = null) -> SettingCard:
	var card := SettingCard.new()
	card.setup(title, sentence)
	if with:
		card.set_control(with)
	return card


func setup(title: String, sentence: String) -> void:
	title_label.text = title
	sentence_label.text = sentence
	sentence_label.tooltip_text = sentence
	sentence_label.visible = not sentence.is_empty()


## Puts `new_control` at the card's right, centred on its middle (replacing any before it).
func set_control(new_control: Control) -> void:
	if control and control.get_parent() == _slot:
		_slot.remove_child(control)
	control = new_control
	if control:
		_slot.add_child(control)
