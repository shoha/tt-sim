class_name AuthoringTemplatesCard
extends PanelContainer

## Compact Authoring "Encounter Templates" popover card (`PlayCard`, 360 px <= 480 px),
## allowing one-click deterministic generation of any of the 5 table-ready Encounter Diorama &
## 5-Room Dungeon templates directly onto the open map with full `AuthoringHistory` undo/redo.
##
## Built strictly with ThemeColors-compliant primitives (`Label`, `IconButton`, `Button`,
## `LineEdit`, `ScrollContainer` wrapped with `ShadowGutter`) and placed via the shared
## `_place_right_card` callback so it never collides with the left rail, actions, or InputHints.

signal apply_requested(template_id: String, seed_value: int)
signal opened
signal closed

const CARD_WIDTH := 360.0
const LIST_HEIGHT := 260.0

var seed_edit: LineEdit
var randomize_button: Button
var apply_button: Button
var caption_label: Label
var error_label: Label
var preset_buttons: Dictionary = {}

var _selected_id: String = EncounterDioramaGenerator.ROADSIDE_AMBUSH
var _place_callback: Callable = Callable()
var _place_queued: bool = false
var _list_scroll: ScrollContainer


func _init() -> void:
	name = "AuthoringTemplatesCard"
	theme_type_variation = &"PlayCard"
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	custom_minimum_size = Vector2(CARD_WIDTH, 0.0)


func _ready() -> void:
	add_to_group(InputHints.FLOORS)
	add_to_group(CameraCompass.BELOW_GROUP)
	add_to_group(DrawerContainer.WATCHERS)

	var margin := MarginContainer.new()
	margin.name = "TemplatesMargin"
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.theme_type_variation = &"DrawerMarginRoomy"
	add_child(margin)

	var col := VBoxContainer.new()
	col.name = "TemplatesColumn"
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.theme_type_variation = &"BoxContainerSnug"
	margin.add_child(col)

	var head := HBoxContainer.new()
	head.name = "TemplatesHeader"
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(head)

	var title := Label.new()
	title.name = "TemplatesTitle"
	title.text = "Encounter Templates"
	title.theme_type_variation = &"SectionHeader"
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)

	var close_btn := IconButton.new()
	close_btn.name = "TemplatesClose"
	close_btn.icon_name = "x"
	close_btn.tooltip_text = "Close Encounter Templates (Esc)"
	close_btn.pressed.connect(close)
	head.add_child(close_btn)

	var hint := Label.new()
	hint.name = "TemplatesHint"
	hint.text = "Generate a table-ready encounter on this map. Ctrl+Z undoes cleanly."
	hint.theme_type_variation = &"Caption"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(1.0, 0.0)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(hint)

	_list_scroll = ScrollContainer.new()
	_list_scroll.name = "TemplatesScroll"
	_list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_list_scroll.custom_minimum_size = Vector2(0.0, LIST_HEIGHT)
	ShadowGutter.wrap(_list_scroll, ShadowGutter.Kind.BUTTON)
	col.add_child(_list_scroll)

	var list_box := VBoxContainer.new()
	list_box.name = "TemplatesList"
	list_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_box.theme_type_variation = &"BoxContainerSnug"
	_list_scroll.add_child(list_box)

	for preset_id in EncounterDioramaGenerator.PRESETS:
		var btn := Button.new()
		btn.name = "Template_" + preset_id
		btn.toggle_mode = true
		btn.theme_type_variation = &"Secondary"
		btn.text = EncounterDioramaGenerator.display_name(preset_id)
		btn.tooltip_text = EncounterDioramaGenerator.caption(preset_id)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.pressed.connect(_on_preset_pressed.bind(preset_id))
		list_box.add_child(btn)
		preset_buttons[preset_id] = btn

	caption_label = Label.new()
	caption_label.name = "TemplateCaption"
	caption_label.theme_type_variation = &"Caption"
	caption_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	caption_label.custom_minimum_size = Vector2(1.0, 0.0)
	caption_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(caption_label)

	var seed_row := HBoxContainer.new()
	seed_row.name = "TemplateSeedRow"
	seed_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	seed_row.theme_type_variation = &"BoxContainerTight"
	col.add_child(seed_row)

	var seed_lbl := Label.new()
	seed_lbl.name = "TemplateSeedLabel"
	seed_lbl.text = "Seed"
	seed_lbl.theme_type_variation = &"Caption"
	seed_row.add_child(seed_lbl)

	seed_edit = LineEdit.new()
	seed_edit.name = "TemplateSeedEdit"
	seed_edit.placeholder_text = "Random (leave blank)"
	seed_edit.max_length = 10
	seed_edit.clear_button_enabled = true
	seed_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_edit.text_changed.connect(_on_seed_changed)
	seed_row.add_child(seed_edit)

	randomize_button = Button.new()
	randomize_button.name = "TemplateRandomSeed"
	randomize_button.text = "Roll"
	randomize_button.icon = IconButton.load_icon("rotate-clockwise")
	randomize_button.theme_type_variation = &"Framed"
	randomize_button.tooltip_text = "Roll a fresh visible random seed"
	randomize_button.pressed.connect(_on_randomize_pressed)
	seed_row.add_child(randomize_button)

	error_label = Label.new()
	error_label.name = "TemplateSeedError"
	error_label.text = NewMapDialog.SEED_ERROR
	error_label.theme_type_variation = &"CaptionDanger"
	error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_label.custom_minimum_size = Vector2(1.0, 0.0)
	error_label.visible = false
	col.add_child(error_label)

	apply_button = Button.new()
	apply_button.name = "ApplyTemplateButton"
	apply_button.text = "Generate Encounter"
	apply_button.theme_type_variation = &"Primary"
	apply_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	apply_button.pressed.connect(_on_apply_pressed)
	col.add_child(apply_button)

	select_preset(_selected_id)


func set_place_callback(cb: Callable) -> void:
	_place_callback = cb


func open() -> void:
	visible = true
	_queue_place()
	opened.emit()


func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func toggle() -> void:
	if visible:
		close()
	else:
		open()


func select_preset(template_id: String) -> void:
	if not EncounterDioramaGenerator.is_valid_template(template_id):
		return
	_selected_id = template_id
	for pid: String in preset_buttons:
		var btn := preset_buttons[pid] as Button
		if btn != null:
			btn.set_pressed_no_signal(pid == _selected_id)
	if caption_label != null:
		caption_label.text = EncounterDioramaGenerator.caption(_selected_id)


func selected_preset() -> String:
	return _selected_id


func _on_preset_pressed(template_id: String) -> void:
	select_preset(template_id)


func _on_seed_changed(_text: String) -> void:
	var invalid := NewMapSpec.parse_seed(seed_edit.text) < -1
	if error_label != null:
		error_label.visible = invalid
	if apply_button != null:
		apply_button.disabled = invalid


func _on_randomize_pressed() -> void:
	if seed_edit != null:
		seed_edit.text = str(NewMapSpec.random_seed())
		_on_seed_changed(seed_edit.text)


func _on_apply_pressed() -> void:
	var parsed := NewMapSpec.parse_seed(seed_edit.text) if seed_edit != null else -1
	if parsed < -1:
		return
	var chosen_seed := parsed if parsed >= 0 else NewMapSpec.random_seed()
	apply_requested.emit(_selected_id, chosen_seed)


func _queue_place() -> void:
	if _place_queued or not _place_callback.is_valid():
		return
	_place_queued = true
	_do_place.call_deferred()


func _do_place() -> void:
	_place_queued = false
	if visible and is_inside_tree() and _place_callback.is_valid():
		_place_callback.call(self)
