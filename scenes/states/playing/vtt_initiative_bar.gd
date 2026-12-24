class_name VttInitiativeBar
extends PanelContainer

## Compact collapsible Initiative & Turn Tracker ribbon for live Play mode.
##
## Built solely from ThemeColors-compliant theme variations (PlayCard, Secondary, Primary,
## Caption, Body, DrawerMarginRoomy) with ShadowGutter-wrapped scroll list, zero color literals,
## and fixed width <= 460 px (under the 480 px drawer-width cap). Hidden at rest until combat
## starts or the GM/player opens it from the Turns pebble.

signal next_turn_requested
signal prev_turn_requested
signal roll_all_requested
signal add_board_tokens_requested
signal add_custom_entry_requested(label: String, initiative: int)
signal remove_entry_requested(index: int)
signal initiative_edited(index: int, initiative: int)
signal clear_requested
signal focus_token_requested(token_id: String)
signal close_requested
signal collapsed_changed(collapsed: bool)

const BAR_WIDTH := 420.0
const LIST_MAX_HEIGHT := 200.0

var collapsed: bool = false

var _round_label: Label
var _active_button: Button
var _collapse_button: Button
var _close_button: Button
var _body_box: VBoxContainer
var _scroll: ScrollContainer
var _entries_box: VBoxContainer
var _empty_label: Label
var _gm_controls: VBoxContainer
var _prev_button: Button
var _next_button: Button
var _roll_button: Button
var _add_tokens_button: Button
var _clear_button: Button
var _custom_name_input: LineEdit
var _custom_init_input: SpinBox
var _custom_add_button: Button
var _active_token_id: String = ""
var _updating := false


func _init() -> void:
	name = "VttInitiativeBar"
	theme_type_variation = &"PlayCard"
	custom_minimum_size = Vector2(BAR_WIDTH, 0.0)
	visible = false


func _ready() -> void:
	var margin := MarginContainer.new()
	margin.name = "InitiativeMargin"
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.theme_type_variation = &"DrawerMarginRoomy"
	add_child(margin)

	var root := VBoxContainer.new()
	root.name = "InitiativeRoot"
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme_type_variation = &"BoxContainerSnug"
	margin.add_child(root)

	# Header bar (always visible even when collapsed)
	var header := HBoxContainer.new()
	header.name = "InitiativeHeader"
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.theme_type_variation = &"BoxContainerSnug"
	root.add_child(header)

	_round_label = Label.new()
	_round_label.name = "RoundLabel"
	_round_label.theme_type_variation = &"SectionHeader"
	_round_label.text = "Initiative"
	header.add_child(_round_label)

	_active_button = Button.new()
	_active_button.name = "ActiveTurnFocusButton"
	_active_button.theme_type_variation = &"Secondary"
	_active_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_active_button.clip_text = true
	_active_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_active_button.text = "Not started"
	_active_button.tooltip_text = "Click to center camera on the active combatant"
	_active_button.pressed.connect(_on_active_button_pressed)
	header.add_child(_active_button)

	_collapse_button = Button.new()
	_collapse_button.name = "CollapseInitiativeButton"
	_collapse_button.theme_type_variation = &"Secondary"
	_collapse_button.icon = IconButton.load_icon("chevron-down")
	_collapse_button.tooltip_text = "Collapse or expand turn order"
	_collapse_button.pressed.connect(toggle_collapsed)
	header.add_child(_collapse_button)

	_close_button = Button.new()
	_close_button.name = "CloseInitiativeButton"
	_close_button.theme_type_variation = &"Secondary"
	_close_button.icon = IconButton.load_icon("x")
	_close_button.tooltip_text = "Hide initiative bar"
	_close_button.pressed.connect(close_requested.emit)
	header.add_child(_close_button)

	# Collapsible body
	_body_box = VBoxContainer.new()
	_body_box.name = "InitiativeBody"
	_body_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body_box.theme_type_variation = &"BoxContainerSnug"
	root.add_child(_body_box)

	_empty_label = Label.new()
	_empty_label.name = "InitiativeEmptyLabel"
	_empty_label.theme_type_variation = &"Caption"
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.text = "No combatants in turn order yet."
	_body_box.add_child(_empty_label)

	_scroll = ScrollContainer.new()
	_scroll.name = "InitiativeScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.custom_minimum_size = Vector2(0.0, 0.0)
	_scroll.visible = false
	ShadowGutter.wrap(_scroll, ShadowGutter.Kind.BUTTON)
	_body_box.add_child(_scroll)

	_entries_box = VBoxContainer.new()
	_entries_box.name = "InitiativeEntries"
	_entries_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_entries_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_entries_box.theme_type_variation = &"BoxContainerSnug"
	_scroll.add_child(_entries_box)

	# GM-only controls
	_gm_controls = VBoxContainer.new()
	_gm_controls.name = "InitiativeGmControls"
	_gm_controls.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_gm_controls.theme_type_variation = &"BoxContainerSnug"
	_body_box.add_child(_gm_controls)

	var turn_row := HBoxContainer.new()
	turn_row.name = "TurnButtonsRow"
	turn_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	turn_row.theme_type_variation = &"BoxContainerSnug"
	_gm_controls.add_child(turn_row)

	_prev_button = Button.new()
	_prev_button.name = "PrevTurnButton"
	_prev_button.theme_type_variation = &"Secondary"
	_prev_button.icon = IconButton.load_icon("arrow-left")
	_prev_button.text = "Prev"
	_prev_button.pressed.connect(prev_turn_requested.emit)
	turn_row.add_child(_prev_button)

	_next_button = Button.new()
	_next_button.name = "NextTurnButton"
	_next_button.theme_type_variation = &"Primary"
	_next_button.icon = IconButton.load_icon("player-play")
	_next_button.text = "Next Turn"
	_next_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_next_button.pressed.connect(next_turn_requested.emit)
	turn_row.add_child(_next_button)

	var batch_row := HBoxContainer.new()
	batch_row.name = "BatchButtonsRow"
	batch_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	batch_row.theme_type_variation = &"BoxContainerSnug"
	_gm_controls.add_child(batch_row)

	_add_tokens_button = Button.new()
	_add_tokens_button.name = "AddTokensButton"
	_add_tokens_button.theme_type_variation = &"Secondary"
	_add_tokens_button.icon = IconButton.load_icon("users")
	_add_tokens_button.text = "Add Tokens"
	_add_tokens_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_add_tokens_button.pressed.connect(add_board_tokens_requested.emit)
	batch_row.add_child(_add_tokens_button)

	_roll_button = Button.new()
	_roll_button.name = "RollInitiativeButton"
	_roll_button.theme_type_variation = &"Secondary"
	_roll_button.icon = IconButton.load_icon("sparkles")
	_roll_button.text = "Roll All"
	_roll_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_roll_button.pressed.connect(roll_all_requested.emit)
	batch_row.add_child(_roll_button)

	_clear_button = Button.new()
	_clear_button.name = "ClearInitiativeButton"
	_clear_button.theme_type_variation = &"Secondary"
	_clear_button.icon = IconButton.load_icon("restore")
	_clear_button.text = "Clear"
	_clear_button.pressed.connect(clear_requested.emit)
	batch_row.add_child(_clear_button)

	var add_row := HBoxContainer.new()
	add_row.name = "CustomAddRow"
	add_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_row.theme_type_variation = &"BoxContainerSnug"
	_gm_controls.add_child(add_row)

	_custom_name_input = LineEdit.new()
	_custom_name_input.name = "CustomCombatantInput"
	_custom_name_input.placeholder_text = "Add combatant..."
	_custom_name_input.max_length = InitiativeTracker.MAX_LABEL_LEN
	_custom_name_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_custom_name_input.text_submitted.connect(_on_custom_add)
	add_row.add_child(_custom_name_input)

	_custom_init_input = SpinBox.new()
	_custom_init_input.name = "CustomInitSpinBox"
	_custom_init_input.min_value = -20.0
	_custom_init_input.max_value = 99.0
	_custom_init_input.value = 10.0
	_custom_init_input.tooltip_text = "Initiative score"
	add_row.add_child(_custom_init_input)

	_custom_add_button = Button.new()
	_custom_add_button.name = "CustomAddButton"
	_custom_add_button.theme_type_variation = &"Secondary"
	_custom_add_button.text = "Add"
	_custom_add_button.pressed.connect(_on_custom_add)
	add_row.add_child(_custom_add_button)


## Toggles collapsed ribbon mode (shows only header with round + active combatant).
func toggle_collapsed() -> void:
	set_collapsed(not collapsed)


## Sets collapsed state explicitly.
func set_collapsed(is_collapsed: bool) -> void:
	if collapsed == is_collapsed:
		return
	collapsed = is_collapsed
	if _body_box != null:
		_body_box.visible = not collapsed
	if _collapse_button != null:
		_collapse_button.icon = IconButton.load_icon(
			"chevron-right" if collapsed else "chevron-down"
		)
	collapsed_changed.emit(collapsed)


## Renders a perspective-filtered view dictionary from `InitiativeTracker.visible_view()`.
func render_view(view: Dictionary, is_gm: bool) -> void:
	if _entries_box == null:
		return
	_updating = true
	var is_started := bool(view.get("started", false))
	var round_num := int(view.get("round_number", 1))
	var active_idx := int(view.get("active_index", -1))
	var rows: Array = view.get("entries", [])

	_round_label.text = "Round %d" % round_num if is_started else "Initiative"
	_gm_controls.visible = is_gm
	_prev_button.disabled = rows.is_empty()
	_next_button.disabled = rows.is_empty()
	_roll_button.disabled = rows.is_empty()
	_clear_button.disabled = rows.is_empty() and not is_started

	_active_token_id = ""
	if is_started and active_idx >= 0 and active_idx < rows.size():
		var active_row: Dictionary = rows[active_idx]
		_active_token_id = String(active_row.get("token_id", ""))
		_active_button.text = (
			"▶ %s (%d)"
			% [String(active_row.get("label", "Combatant")), int(active_row.get("initiative", 0))]
		)
		_active_button.disabled = _active_token_id.is_empty()
	elif is_started:
		_active_button.text = "Turn in progress"
		_active_button.disabled = true
	else:
		_active_button.text = "%d ready" % rows.size() if not rows.is_empty() else "Not started"
		_active_button.disabled = true

	for child in _entries_box.get_children():
		_entries_box.remove_child(child)
		child.queue_free()

	_empty_label.visible = rows.is_empty()
	_empty_label.text = (
		"No combatants yet. Add table tokens or enter a name below."
		if is_gm
		else "Waiting for the GM to start initiative."
	)
	_scroll.visible = not rows.is_empty()
	if not rows.is_empty():
		var desired_h := minf(
			LIST_MAX_HEIGHT, float(rows.size()) * 42.0 + ShadowGutter.extra_height()
		)
		_scroll.custom_minimum_size = Vector2(0.0, desired_h)

	for i in rows.size():
		var entry: Dictionary = rows[i]
		var is_active := is_started and i == active_idx
		_entries_box.add_child(_build_entry_row(i, entry, is_active, is_gm))

	_updating = false


func _build_entry_row(index: int, entry: Dictionary, is_active: bool, is_gm: bool) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "InitiativeRow_%d" % index
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.theme_type_variation = &"BoxContainerSnug"

	var tid := String(entry.get("token_id", ""))
	var lbl := String(entry.get("label", "Combatant"))
	var init_score := int(entry.get("initiative", 0))
	var is_hidden := bool(entry.get("hidden_from_players", false))

	var focus_btn := Button.new()
	focus_btn.name = "FocusRowButton_%d" % index
	focus_btn.theme_type_variation = &"Primary" if is_active else &"Secondary"
	focus_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	focus_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	focus_btn.clip_text = true
	focus_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var prefix := "▶ " if is_active else ""
	var suffix := " (hidden)" if (is_gm and is_hidden) else ""
	focus_btn.text = "%s%d · %s%s" % [prefix, init_score, lbl, suffix]
	focus_btn.tooltip_text = (
		"Focus camera on %s" % lbl if not tid.is_empty() else "Ad-hoc combatant"
	)
	focus_btn.disabled = tid.is_empty()
	focus_btn.pressed.connect(focus_token_requested.emit.bind(tid))
	row.add_child(focus_btn)

	if is_gm:
		var score_box := SpinBox.new()
		score_box.name = "InitScore_%d" % index
		score_box.min_value = float(InitiativeTracker.MIN_INITIATIVE)
		score_box.max_value = float(InitiativeTracker.MAX_INITIATIVE)
		score_box.value = float(init_score)
		score_box.tooltip_text = "Edit initiative"
		score_box.value_changed.connect(_on_row_score_changed.bind(index))
		row.add_child(score_box)

		var rm_btn := Button.new()
		rm_btn.name = "RemoveRow_%d" % index
		rm_btn.theme_type_variation = &"Secondary"
		rm_btn.icon = IconButton.load_icon("x")
		rm_btn.tooltip_text = "Remove %s from initiative" % lbl
		rm_btn.pressed.connect(remove_entry_requested.emit.bind(index))
		row.add_child(rm_btn)

	return row


func _on_active_button_pressed() -> void:
	if not _active_token_id.is_empty():
		focus_token_requested.emit(_active_token_id)


func _on_row_score_changed(value: float, index: int) -> void:
	if not _updating:
		initiative_edited.emit(index, int(roundf(value)))


func _on_custom_add(_submitted: String = "") -> void:
	if _custom_name_input == null:
		return
	var text := _custom_name_input.text.strip_edges()
	if text.is_empty():
		return
	var score := int(roundf(_custom_init_input.value)) if _custom_init_input != null else 0
	_custom_name_input.clear()
	add_custom_entry_requested.emit(text, score)
