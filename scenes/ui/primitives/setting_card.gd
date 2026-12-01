class_name SettingCard
extends PanelContainer

## One setting on its own card (docs/THEME_GUIDE.md "UI Primitives"; plan card 2, the owner's
## note of 2026-11-30: "make sure that the controls are aligned vertically in their cards
## properly and that there is a proper amount of padding to the cards"). The inset card, at
## least HEIGHT (72) tall and 24 px in from each side (the SettingCard variation); at the left
## the setting's name (H3) over its sentence (SettingSentence: the caption in ink), at the right
## its control, centred
## on the card's middle. The alignment probe (tools/render_jobs/probes/ui_align.gd) measures
## every visible SettingCard from the window's pixels.

const HEIGHT := 72.0
## The narrowest the sentence's column gets: a wrapping label asks for no width of its own, so
## without this a wide control would squeeze it to a word a line.
const MIN_WORDS_W := 160.0

## The control at the right (a switch, a slider, SegmentPills ...), or null.
var control: Control

var title_label: Label
var sentence_label: Label

var _row: HBoxContainer
var _slot: CenterContainer
## The inline Undo on show (offer_undo), or null.
var _undo: Pebble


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
	sentence_label.theme_type_variation = &"SettingSentence"
	# The sentence wraps between words and the card grows with it, never cut by an ellipsis (UI
	# mix card 2 round 3, T6): a sentence is written to fit two lines; one line keeps the card at
	# its 72 px, and the control stays centred on the card's middle either way.
	sentence_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sentence_label.custom_minimum_size = Vector2(MIN_WORDS_W, 0)
	sentence_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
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
	sentence_label.visible = not sentence.is_empty()


## Puts `new_control` at the card's right, centred on its middle (replacing any before it).
func set_control(new_control: Control) -> void:
	if control and control.get_parent() == _slot:
		_slot.remove_child(control)
	control = new_control
	if control:
		_slot.add_child(control)


## Offers `undo` for `seconds` as a ghost "Undo" pebble on a line under the sentence: the Settings
## sheet's Undo when no toast fits beside the sheet (ui-mix-settings r3, a 720p window). Pressing
## it runs `undo`; either way the line then goes. A second offer replaces the first.
func offer_undo(undo: Callable, seconds: float, tooltip: String = "") -> Pebble:
	clear_undo()
	var pebble := Pebble.make("Undo", "arrow-back-up", Pebble.Kind.GHOST)
	pebble.name = "InlineUndo"
	pebble.tooltip_text = tooltip
	pebble.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	pebble.pressed.connect(_on_undo_pressed.bind(pebble, undo))
	title_label.get_parent().add_child(pebble)
	_undo = pebble
	if is_inside_tree():
		get_tree().create_timer(seconds).timeout.connect(_end_undo.bind(pebble))
	return pebble


## Takes the inline Undo away, if one is on show.
func clear_undo() -> void:
	if is_instance_valid(_undo):
		_undo.get_parent().remove_child(_undo)
		_undo.queue_free()
	_undo = null


func _on_undo_pressed(pebble: Pebble, undo: Callable) -> void:
	_end_undo(pebble)
	undo.call()


func _end_undo(pebble: Pebble) -> void:
	if _undo == pebble:
		clear_undo()
