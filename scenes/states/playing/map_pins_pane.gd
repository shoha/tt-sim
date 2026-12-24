class_name MapPinsPane
extends VBoxContainer

## Map Annotations & Numbered Room/Trap Pins control pane (`PlayHud.pins_card`).
##
## Built solely from themed primitives (`MenuHeader`, `LineEdit`, `TextEdit`, `OptionButton`,
## `SpinBox`, `CheckBox`, `Button`, `ScrollContainer` wrapped in `ShadowGutter`) with zero
## color literals or theme overrides, fitting strictly inside `PlayHud.PINS_W` (340 px, well
## under the 480 px drawer-width cap) and keeping all button shadows unclipped.

signal drop_mode_toggled(active: bool)
signal draft_changed(title: String, body: String, category: String, number: int, gm_only: bool)
signal pin_updated(pin_data: Dictionary)
signal pin_focus_requested(pin_id: String)
signal pin_delete_requested(pin_id: String)
signal show_pins_toggled(shown: bool)
signal clear_all_requested

const LIST_HEIGHT_PX: float = 136.0
const BODY_HEIGHT_PX: float = 56.0

var show_pins_check: CheckBox
var category_option: OptionButton
var number_spin: SpinBox
var title_edit: LineEdit
var body_edit: TextEdit
var gm_only_check: CheckBox
var drop_button: Button
var save_edit_button: Button
var clear_button: Button
var count_label: Label
var pins_scroll: ScrollContainer
var pins_list: VBoxContainer

var _editing_pin: Dictionary = {}
var _updating: bool = false


func _init() -> void:
	name = "MapPinsPane"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme_type_variation = &"BoxContainerSpaced"


func _ready() -> void:
	var header := MenuHeader.new()
	header.name = "MapPinsHeader"
	header.setup("Map Pins", "Numbered room, trap, clue, quest & secret notes.")
	add_child(header)

	show_pins_check = CheckBox.new()
	show_pins_check.name = "ShowPinsCheck"
	show_pins_check.text = "Show pins on map"
	show_pins_check.button_pressed = true
	show_pins_check.toggled.connect(
		func(on: bool) -> void:
			if not _updating:
				show_pins_toggled.emit(on)
	)
	add_child(show_pins_check)

	var meta_row := HBoxContainer.new()
	meta_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	meta_row.theme_type_variation = &"BoxContainerSnug"
	add_child(meta_row)

	category_option = OptionButton.new()
	category_option.name = "PinCategoryOption"
	category_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for cat: String in TacticalSyncCodec.PIN_CATEGORIES:
		category_option.add_item(String(MapPinsController.CATEGORY_LABELS.get(cat, cat)))
	category_option.item_selected.connect(_on_category_selected)
	meta_row.add_child(category_option)

	var num_lbl := Label.new()
	num_lbl.text = "#"
	meta_row.add_child(num_lbl)

	number_spin = SpinBox.new()
	number_spin.name = "PinNumberSpin"
	number_spin.min_value = 0
	number_spin.max_value = TacticalSyncCodec.MAX_PIN_NUMBER
	number_spin.step = 1
	number_spin.value = 1
	number_spin.tooltip_text = "Optional room or marker number (0 hides number)"
	number_spin.value_changed.connect(_on_draft_field_changed)
	meta_row.add_child(number_spin)

	title_edit = LineEdit.new()
	title_edit.name = "PinTitleEdit"
	title_edit.placeholder_text = "Pin title (e.g. Guardroom, Spike Pit)..."
	title_edit.max_length = TacticalSyncCodec.MAX_PIN_TITLE_LEN
	title_edit.text_changed.connect(_on_draft_field_changed)
	add_child(title_edit)

	body_edit = TextEdit.new()
	body_edit.name = "PinBodyEdit"
	body_edit.placeholder_text = "Optional note details..."
	body_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	body_edit.custom_minimum_size = Vector2(0.0, BODY_HEIGHT_PX)
	body_edit.text_changed.connect(_on_body_changed)
	add_child(body_edit)

	gm_only_check = CheckBox.new()
	gm_only_check.name = "PinGmOnlyCheck"
	gm_only_check.text = "GM only (never sent to Players)"
	gm_only_check.toggled.connect(_on_draft_field_changed)
	add_child(gm_only_check)

	var actions := HBoxContainer.new()
	actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	actions.theme_type_variation = &"BoxContainerSnug"
	add_child(actions)

	drop_button = Button.new()
	drop_button.name = "DropPinButton"
	drop_button.text = "Drop Pin on Map"
	drop_button.icon = IconButton.load_icon("map-pin")
	drop_button.toggle_mode = true
	drop_button.theme_type_variation = &"Primary"
	drop_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	drop_button.toggled.connect(
		func(on: bool) -> void:
			if not _updating:
				_emit_draft()
				drop_mode_toggled.emit(on)
	)
	actions.add_child(drop_button)

	save_edit_button = Button.new()
	save_edit_button.name = "SavePinEditButton"
	save_edit_button.text = "Update Pin"
	save_edit_button.theme_type_variation = &"Secondary"
	save_edit_button.visible = false
	save_edit_button.pressed.connect(_on_save_edit_pressed)
	actions.add_child(save_edit_button)

	var list_hdr := HBoxContainer.new()
	list_hdr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	list_hdr.theme_type_variation = &"BoxContainerSnug"
	add_child(list_hdr)

	count_label = Label.new()
	count_label.name = "PinsCountLabel"
	count_label.theme_type_variation = &"Caption"
	count_label.text = "Pins (0/%d)" % MapPinsController.MAX_PINS
	count_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_hdr.add_child(count_label)

	clear_button = Button.new()
	clear_button.name = "ClearPinsButton"
	clear_button.text = "Clear All"
	clear_button.theme_type_variation = &"Secondary"
	clear_button.disabled = true
	clear_button.pressed.connect(clear_all_requested.emit)
	list_hdr.add_child(clear_button)

	pins_scroll = ScrollContainer.new()
	pins_scroll.name = "MapPinsScroll"
	pins_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	pins_scroll.custom_minimum_size = Vector2(0.0, LIST_HEIGHT_PX)
	add_child(pins_scroll)

	pins_list = VBoxContainer.new()
	pins_list.name = "MapPinsList"
	pins_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pins_list.theme_type_variation = &"BoxContainerSnug"
	pins_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var gutter := ShadowGutter.wrap(pins_scroll, ShadowGutter.Kind.BUTTON)
	gutter.add_child(pins_list)


## Syncs pane state and pin rows from `MapPinsController`.
func sync_state(
	pins: Array[Dictionary], placing: bool, pins_visible: bool, is_gm: bool, draft: Dictionary
) -> void:
	_updating = true
	if show_pins_check != null:
		show_pins_check.set_pressed_no_signal(pins_visible)
	if gm_only_check != null:
		gm_only_check.visible = is_gm
		if not is_gm:
			gm_only_check.set_pressed_no_signal(false)
	if drop_button != null:
		drop_button.set_pressed_no_signal(placing)
		drop_button.text = "Placing Pin..." if placing else "Drop Pin on Map"
	if clear_button != null:
		clear_button.visible = is_gm
		clear_button.disabled = pins.is_empty()
	if number_spin != null and _editing_pin.is_empty():
		number_spin.set_value_no_signal(int(draft.get("number", 1)))
	if title_edit != null and _editing_pin.is_empty() and not title_edit.has_focus():
		title_edit.text = String(draft.get("title", ""))
	if count_label != null:
		count_label.text = "Pins (%d/%d)" % [pins.size(), MapPinsController.MAX_PINS]
	_rebuild_list(pins, is_gm)
	_updating = false


## Loads an existing pin into the form for live editing.
func load_pin_for_edit(pin: Dictionary) -> void:
	_editing_pin = pin.duplicate(true)
	_updating = true
	var cat := String(pin.get("category", "room"))
	var cat_idx := TacticalSyncCodec.PIN_CATEGORIES.find(cat)
	if category_option != null and cat_idx >= 0:
		category_option.select(cat_idx)
	if number_spin != null:
		number_spin.set_value_no_signal(int(pin.get("number", 0)))
	if title_edit != null:
		title_edit.text = String(pin.get("title", ""))
	if body_edit != null:
		body_edit.text = String(pin.get("body", ""))
	if gm_only_check != null:
		gm_only_check.set_pressed_no_signal(bool(pin.get("gm_only", false)))
	if save_edit_button != null:
		save_edit_button.visible = true
	_updating = false


func _rebuild_list(pins: Array[Dictionary], is_gm: bool) -> void:
	if pins_list == null:
		return
	for child in pins_list.get_children():
		pins_list.remove_child(child)
		child.queue_free()
	for p in pins:
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.theme_type_variation = &"BoxContainerSnug"

		var pid := String(p.get("id", ""))
		var num := int(p.get("number", 0))
		var title := String(p.get("title", "")).strip_edges()
		var cat := String(p.get("category", "room"))
		var cat_lbl := String(MapPinsController.CATEGORY_LABELS.get(cat, "Pin"))
		var gm_tag := " [GM]" if bool(p.get("gm_only", false)) else ""
		var label := (
			"%s%s%s"
			% [
				"#%d " % num if num > 0 else "",
				title if title != "" else cat_lbl,
				gm_tag,
			]
		)

		var focus_btn := Button.new()
		focus_btn.text = label
		focus_btn.theme_type_variation = &"Secondary"
		focus_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		focus_btn.clip_text = true
		focus_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		focus_btn.pressed.connect(func() -> void: pin_focus_requested.emit(pid))
		row.add_child(focus_btn)

		if is_gm:
			var del_btn := Button.new()
			del_btn.text = "Remove"
			del_btn.theme_type_variation = &"Secondary"
			del_btn.pressed.connect(func() -> void: pin_delete_requested.emit(pid))
			row.add_child(del_btn)

		pins_list.add_child(row)


func _selected_category() -> String:
	var idx := category_option.selected if category_option != null else 0
	if idx >= 0 and idx < TacticalSyncCodec.PIN_CATEGORIES.size():
		return TacticalSyncCodec.PIN_CATEGORIES[idx]
	return "room"


func _on_category_selected(_idx: int) -> void:
	if _updating:
		return
	var cat := _selected_category()
	if gm_only_check != null and gm_only_check.visible and _editing_pin.is_empty():
		gm_only_check.set_pressed_no_signal(cat == "secret" or cat == "trap")
	_emit_draft()


func _on_draft_field_changed(_v: Variant = null) -> void:
	if not _updating:
		_emit_draft()


func _on_body_changed() -> void:
	if body_edit != null and body_edit.text.length() > TacticalSyncCodec.MAX_PIN_BODY_LEN:
		body_edit.text = body_edit.text.left(TacticalSyncCodec.MAX_PIN_BODY_LEN)
	if not _updating:
		_emit_draft()


func _emit_draft() -> void:
	draft_changed.emit(
		title_edit.text if title_edit != null else "",
		body_edit.text if body_edit != null else "",
		_selected_category(),
		int(number_spin.value) if number_spin != null else 0,
		gm_only_check.button_pressed if gm_only_check != null and gm_only_check.visible else false
	)


func _on_save_edit_pressed() -> void:
	if _editing_pin.is_empty():
		return
	var updated := _editing_pin.duplicate(true)
	updated["category"] = _selected_category()
	updated["number"] = int(number_spin.value) if number_spin != null else 0
	updated["title"] = title_edit.text if title_edit != null else ""
	updated["body"] = body_edit.text if body_edit != null else ""
	updated["gm_only"] = (
		gm_only_check.button_pressed if gm_only_check != null and gm_only_check.visible else false
	)
	_editing_pin = {}
	if save_edit_button != null:
		save_edit_button.visible = false
	pin_updated.emit(updated)


## Connects this pane's user actions to the active MapPinsController returned by `ctrl_getter`.
func bind_controller(ctrl_getter: Callable) -> void:
	drop_mode_toggled.connect(
		func(on: bool) -> void:
			var ctrl := ctrl_getter.call() as MapPinsController
			if ctrl != null:
				ctrl.set_placing_mode(on)
	)
	draft_changed.connect(
		func(title: String, body: String, category: String, number: int, gm_only: bool) -> void:
			var ctrl := ctrl_getter.call() as MapPinsController
			if ctrl != null:
				ctrl.set_draft(title, body, category, number, gm_only)
	)
	pin_updated.connect(
		func(pin_data: Dictionary) -> void:
			var ctrl := ctrl_getter.call() as MapPinsController
			if ctrl != null:
				ctrl.upsert_pin(pin_data, true)
	)
	pin_focus_requested.connect(
		func(pin_id: String) -> void:
			var ctrl := ctrl_getter.call() as MapPinsController
			if ctrl != null:
				ctrl.select_pin(pin_id)
				for p in ctrl.get_visible_pins():
					if String(p.get("id", "")) == pin_id:
						ctrl.pin_focus_requested.emit(p["position"] as Vector3)
						break
	)
	pin_delete_requested.connect(
		func(pin_id: String) -> void:
			var ctrl := ctrl_getter.call() as MapPinsController
			if ctrl != null:
				ctrl.remove_pin(pin_id, true)
	)
	show_pins_toggled.connect(
		func(shown: bool) -> void:
			var ctrl := ctrl_getter.call() as MapPinsController
			if ctrl != null:
				ctrl.set_pins_visible(shown)
	)
	clear_all_requested.connect(
		func() -> void:
			var ctrl := ctrl_getter.call() as MapPinsController
			if ctrl != null:
				ctrl.clear_pins(true)
	)


## Syncs this pane directly from a MapPinsController instance.
func sync_from_controller(ctrl: MapPinsController) -> void:
	if ctrl == null:
		return
	sync_state(
		ctrl.get_visible_pins(),
		ctrl.is_placing(),
		ctrl.are_pins_visible(),
		not ctrl.is_player_perspective(),
		ctrl.get_draft()
	)
