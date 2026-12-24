class_name VttDicePane
extends VBoxContainer

## Dice Roller & Table Roll Log pane hosted inside `PlayHud.dice_card`.
##
## Built solely from ThemeColors-compliant primitives (`MenuHeader`, `Button`, `LineEdit`,
## `CheckBox`, `PanelContainer`, `Label`, `ScrollContainer` wrapped with `ShadowGutter`) with
## zero color literals or theme overrides, fitting cleanly inside `PlayHud.DICE_W` (360 px <= 480).

signal roll_requested(expression: String, secret: bool)
signal clear_log_requested
signal board_dice_toggled(enabled: bool)

const TITLE := "Dice Roller"
const SUMMARY := "Roll standard RPG dice for the table."
const LOG_HEIGHT := 196.0

const QUICK_PILLS: Array[Array] = [
	["d4", "1d4"],
	["d6", "1d6"],
	["d8", "1d8"],
	["d10", "1d10"],
	["d12", "1d12"],
	["d20", "1d20"],
	["d100", "1d100"],
	["Adv", "2d20kh1"],
	["Dis", "2d20kl1"],
]

var expression_input: LineEdit
var roll_button: Button
var board_dice_check: CheckBox
var secret_check: CheckBox
var error_label: Label
var clear_button: Button

var _log_scroll: ScrollContainer
var _log_box: VBoxContainer
var _empty_label: Label


func _init() -> void:
	name = "VttDicePane"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme_type_variation = &"BoxContainerSpaced"


func _ready() -> void:
	var header := MenuHeader.new()
	header.name = "DiceHeader"
	header.setup(TITLE, SUMMARY)
	add_child(header)

	var quick_grid := GridContainer.new()
	quick_grid.name = "QuickRollGrid"
	quick_grid.columns = 3
	quick_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(quick_grid)

	for spec in QUICK_PILLS:
		var label_text := String(spec[0])
		var expr_text := String(spec[1])
		var btn := Button.new()
		btn.name = "QuickRoll_" + label_text
		btn.theme_type_variation = &"Secondary"
		btn.text = label_text
		btn.tooltip_text = "Roll %s" % expr_text
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.pressed.connect(_on_quick_roll_pressed.bind(expr_text))
		quick_grid.add_child(btn)

	var custom_row := HBoxContainer.new()
	custom_row.name = "CustomRollRow"
	custom_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_row.theme_type_variation = &"BoxContainerSnug"
	add_child(custom_row)

	expression_input = LineEdit.new()
	expression_input.name = "DiceExpressionInput"
	expression_input.placeholder_text = "e.g. 2d6+3, 4d6kh3"
	expression_input.max_length = DiceRoller.MAX_EXPRESSION_LEN
	expression_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	expression_input.text_submitted.connect(_on_custom_roll_submitted)
	custom_row.add_child(expression_input)

	roll_button = Button.new()
	roll_button.name = "RollDiceButton"
	roll_button.theme_type_variation = &"Primary"
	roll_button.text = "Roll"
	roll_button.pressed.connect(_on_custom_roll_submitted)
	custom_row.add_child(roll_button)

	error_label = Label.new()
	error_label.name = "DiceErrorLabel"
	error_label.theme_type_variation = &"Caption"
	error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_label.custom_minimum_size = Vector2(1.0, 0.0)
	error_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	error_label.visible = false
	add_child(error_label)

	board_dice_check = CheckBox.new()
	board_dice_check.name = "BoardDice3DCheck"
	board_dice_check.text = "3D Board Dice"
	board_dice_check.tooltip_text = "Toss 3D painted dice onto the live map terrain when rolling"
	board_dice_check.button_pressed = UiPreferences.load_dice_3d_enabled()
	board_dice_check.toggled.connect(func(on: bool) -> void: board_dice_toggled.emit(on))
	add_child(board_dice_check)

	secret_check = CheckBox.new()
	secret_check.name = "SecretRollCheck"
	secret_check.text = "GM Secret Roll (local only)"
	secret_check.tooltip_text = "Keep this roll private on the GM screen without broadcasting"
	secret_check.visible = NetworkManager.has_gm_access()
	add_child(secret_check)

	var log_header := HBoxContainer.new()
	log_header.name = "RollLogHeader"
	log_header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	log_header.theme_type_variation = &"BoxContainerSnug"
	add_child(log_header)

	var log_title := Label.new()
	log_title.name = "RollLogTitle"
	log_title.theme_type_variation = &"H3"
	log_title.text = "Roll Log"
	log_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	log_header.add_child(log_title)

	clear_button = Button.new()
	clear_button.name = "ClearRollLogButton"
	clear_button.theme_type_variation = &"Secondary"
	clear_button.text = "Clear"
	clear_button.pressed.connect(clear_log_requested.emit)
	log_header.add_child(clear_button)

	_empty_label = Label.new()
	_empty_label.name = "RollLogEmptyLabel"
	_empty_label.theme_type_variation = &"Caption"
	_empty_label.text = "No rolls yet. Pick a die above or enter an expression."
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_empty_label)

	_log_scroll = ScrollContainer.new()
	_log_scroll.name = "RollLogScroll"
	_log_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_log_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_log_scroll.custom_minimum_size = Vector2(0.0, LOG_HEIGHT)
	_log_scroll.visible = false
	ShadowGutter.wrap(_log_scroll, ShadowGutter.Kind.BUTTON)
	add_child(_log_scroll)

	_log_box = VBoxContainer.new()
	_log_box.name = "RollLogEntries"
	_log_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_log_box.theme_type_variation = &"BoxContainerSnug"
	_log_scroll.add_child(_log_box)


## Syncs the 3D Board Dice toggle without emitting `board_dice_toggled`.
func set_board_dice_enabled(enabled: bool) -> void:
	if board_dice_check != null:
		board_dice_check.set_pressed_no_signal(enabled)


## Shows or hides the GM-only secret roll toggle.
func set_gm(is_gm: bool) -> void:
	if secret_check != null:
		secret_check.visible = is_gm
		if not is_gm:
			secret_check.set_pressed_no_signal(false)


## Displays or clears an inline syntax/bounds error message.
func show_error(message: String) -> void:
	if error_label == null:
		return
	error_label.text = message
	error_label.visible = not message.is_empty()


## Rebuilds the roll log cards (newest roll on top, strictly bounded to DiceRoller.MAX_LOG_ENTRIES).
func render_log(entries: Array[Dictionary]) -> void:
	if _log_box == null:
		return
	for child in _log_box.get_children():
		_log_box.remove_child(child)
		child.queue_free()

	var empty := entries.is_empty()
	_empty_label.visible = empty
	_log_scroll.visible = not empty
	if clear_button != null:
		clear_button.disabled = empty

	for i in range(entries.size() - 1, -1, -1):
		_log_box.add_child(_build_roll_card(entries[i], i))


func _build_roll_card(entry: Dictionary, idx: int) -> PanelContainer:
	var card := PanelContainer.new()
	card.name = "RollCard_%d" % idx
	card.theme_type_variation = &"Chip"
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.theme_type_variation = &"BoxContainerSnug"
	card.add_child(box)

	var tags: Array[String] = []
	if bool(entry.get("secret", false)):
		tags.append("Secret")
	if bool(entry.get("is_crit", false)):
		tags.append("CRIT")
	elif bool(entry.get("is_fumble", false)):
		tags.append("FUMBLE")
	var tag_suffix := " · [%s]" % ", ".join(tags) if not tags.is_empty() else ""

	var head := Label.new()
	head.theme_type_variation = &"Caption"
	head.text = (
		"%s · %s%s"
		% [
			String(entry.get("roller", "Player")),
			String(entry.get("expression", "")),
			tag_suffix,
		]
	)
	head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(head)

	var detail := Label.new()
	detail.theme_type_variation = &"Body"
	detail.text = (
		"%s  =  %d"
		% [
			String(entry.get("breakdown", "")),
			int(entry.get("total", 0)),
		]
	)
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(detail)

	return card


func _is_secret_checked() -> bool:
	return secret_check != null and secret_check.visible and secret_check.button_pressed


func _on_quick_roll_pressed(expr: String) -> void:
	show_error("")
	roll_requested.emit(expr, _is_secret_checked())


func _on_custom_roll_submitted(_submitted: String = "") -> void:
	if expression_input == null:
		return
	var expr := expression_input.text.strip_edges()
	show_error("")
	roll_requested.emit(expr, _is_secret_checked())
