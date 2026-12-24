class_name AuthoringTokensCard
extends PanelContainer

## In-Authoring encounter token staging card (`PlayCard`, 380 px wide, strictly <= 480 px).
## Lets map authors stage full encounters without leaving Authoring:
## - `Staged` tab: list of tokens on the map, inline quick actions (ambush hide/show, duplicate,
##   remove), and a live inspector for the selected token (name, current/max HP, hidden-from-players
##   ambush toggle, Duplicate Ctrl+D, Remove Del).
## - `Add` tab: searchable catalog across AssetManager packs with one-click map placement.
##
## Placed dynamically clear of AuthoringPanel, AuthoringActions, CameraCompass, AuthoringWelcome,
## and AuthoringUtilities (matching AuthoringAtmosphereCard). ThemeColors & theme variations only.

signal token_add_requested(pack_id: String, asset_id: String, variant_id: String)
signal opened
signal closed

const CARD_WIDTH := 380.0
const GAP := 8.0
const MIN_RIGHT_HEIGHT := 300.0
const MIN_CARD_HEIGHT := 260.0
const MAX_LIST_HEIGHT := 200.0
const TAB_STAGED := &"staged"
const TAB_ADD := &"add"

var tabs: SegmentedTabs
var staged_box: VBoxContainer
var add_box: VBoxContainer
var roster_list: VBoxContainer
var empty_label: Label
var count_label: Label
var inspector_box: VBoxContainer
var name_edit: LineEdit
var hp_current_spin: SpinBox
var hp_max_spin: SpinBox
var ambush_toggle: CheckButton
var duplicate_button: Button
var remove_button: Button
var search_edit: LineEdit
var pack_option: OptionButton
var catalog_list: VBoxContainer
var catalog_empty_label: Label

var _tokens: AuthoringTokens = null
var _margin: MarginContainer
var _column: VBoxContainer
var _close_button: IconButton
var _place_callback: Callable = Callable()
var _place_queued: bool = false
var _syncing_inspector: bool = false
var _active_tab: StringName = TAB_STAGED
var _pack_ids: Array[String] = []


func _init() -> void:
	name = "AuthoringTokensCard"
	theme_type_variation = &"PlayCard"
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	custom_minimum_size = Vector2(CARD_WIDTH, 0.0)


func _ready() -> void:
	add_to_group(InputHints.FLOORS)
	add_to_group(CameraCompass.BELOW_GROUP)
	add_to_group(DrawerContainer.WATCHERS)

	_margin = MarginContainer.new()
	_margin.name = "TokensMargin"
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_margin.theme_type_variation = &"DrawerMarginRoomy"
	add_child(_margin)

	_column = VBoxContainer.new()
	_column.name = "TokensColumn"
	_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.theme_type_variation = &"BoxContainerSnug"
	_margin.add_child(_column)

	_build_header()
	_build_tabs()
	_build_staged_tab()
	_build_add_tab()
	_show_tab(TAB_STAGED)

	if not AssetManager.packs_loaded.is_connected(_refresh_catalog_packs):
		AssetManager.packs_loaded.connect(_refresh_catalog_packs)
	_refresh_catalog_packs()


func _exit_tree() -> void:
	_unbind_tokens()
	if AssetManager != null and AssetManager.packs_loaded.is_connected(_refresh_catalog_packs):
		AssetManager.packs_loaded.disconnect(_refresh_catalog_packs)


## Supplies the parent panel's placement callback (`func(card: AuthoringTokensCard) -> void`).
func set_place_callback(callback: Callable) -> void:
	_place_callback = callback


## Binds this card to the active authoring session's AuthoringTokens controller.
func bind_tokens(staging: AuthoringTokens) -> void:
	_unbind_tokens()
	_tokens = staging
	if _tokens != null:
		_tokens.tokens_changed.connect(refresh_staged)
		_tokens.selection_changed.connect(_on_selection_changed)
	refresh_staged()


## Opens the card on its active tab (or `tab_id` when given).
func open(tab_id: StringName = &"") -> void:
	if tab_id == TAB_STAGED or tab_id == TAB_ADD:
		_show_tab(tab_id)
	refresh_staged()
	visible = true
	_run_place()
	_queue_place()
	_notify_watchers()
	opened.emit()


## Closes the card cleanly.
func close() -> void:
	if not visible:
		return
	visible = false
	_notify_watchers()
	closed.emit()


## Toggles open/closed state.
func toggle() -> void:
	if visible:
		close()
	else:
		open()


## Shows tab `tab_id` (`TAB_STAGED` or `TAB_ADD`).
func show_tab(tab_id: StringName) -> void:
	if tab_id == TAB_STAGED or tab_id == TAB_ADD:
		_show_tab(tab_id)


## Active tab identifier.
func current_tab() -> StringName:
	return _active_tab


## Rebuilds the Staged roster list and selected-token inspector from AuthoringTokens.
func refresh_staged() -> void:
	if roster_list == null:
		return
	for child in roster_list.get_children():
		roster_list.remove_child(child)
		child.queue_free()
	var ids: Array[String] = _tokens.ordered_ids() if _tokens != null else []
	count_label.text = "%d staged" % ids.size()
	empty_label.visible = ids.is_empty()
	var sel := _tokens.selected_id if _tokens != null else ""
	for pid in ids:
		var token: BoardToken = _tokens.tokens.get(pid)
		if not is_instance_valid(token):
			continue
		roster_list.add_child(_make_roster_row(pid, token, pid == sel))
	_sync_inspector()
	_queue_place()


## Refreshes the Add catalog list according to the active search query and pack filter.
func refresh_catalog() -> void:
	if catalog_list == null:
		return
	for child in catalog_list.get_children():
		catalog_list.remove_child(child)
		child.queue_free()
	var query := search_edit.text.strip_edges().to_lower() if search_edit != null else ""
	var selected_pack := ""
	if pack_option != null and pack_option.selected > 0:
		var idx := pack_option.selected - 1
		if idx >= 0 and idx < _pack_ids.size():
			selected_pack = _pack_ids[idx]
	var shown := 0
	for pack: AssetPack in AssetManager.get_packs():
		if selected_pack != "" and pack.pack_id != selected_pack:
			continue
		for entry: AssetPack.AssetEntry in pack.get_all_assets():
			var label: String = entry.display_name if entry.display_name != "" else entry.asset_id
			var hay := "%s %s %s" % [label, entry.asset_id, pack.display_name]
			if query != "" and not hay.to_lower().contains(query):
				continue
			var variant_id := "default"
			if not entry.variants.has("default"):
				var vids: Array[String] = entry.get_variant_ids()
				variant_id = vids[0] if not vids.is_empty() else "default"
			catalog_list.add_child(
				_make_catalog_row(
					pack.pack_id, pack.display_name, entry.asset_id, label, variant_id
				)
			)
			shown += 1
	if catalog_empty_label != null:
		catalog_empty_label.visible = shown == 0
	_queue_place()


## Called by CameraCompass (CameraCompass.BELOW_GROUP) whenever the compass moves or opens.
func stand_below_compass(_rect: Rect2) -> void:
	if visible:
		_queue_place()


## Called by DrawerContainer (DrawerContainer.WATCHERS) whenever a tool drawer opens or closes.
func on_drawers_moved() -> void:
	if visible:
		_queue_place()


## Places the card inside `canvas` clear of actions, utilities, compass, welcome, and left drawer.
func place_for(
	canvas: Vector2,
	actions_rect: Rect2,
	utilities_rect: Rect2,
	compass_rect: Rect2,
	welcome_rect: Rect2,
	left_edge_x: float
) -> void:
	if canvas.x <= 0.0 or canvas.y <= 0.0 or _margin == null:
		return
	var edge := AuthoringChrome.EDGE
	var bottom := utilities_rect.position.y - GAP if utilities_rect.has_area() else canvas.y - edge
	var x_right := maxf(edge, canvas.x - edge - CARD_WIDTH)
	var right_top := AuthoringAtmosphereCard._top_floor_for(
		x_right, CARD_WIDTH, actions_rect, compass_rect, welcome_rect
	)
	var x := x_right
	var top_floor := right_top
	var blocked_right := welcome_rect.has_area() or (bottom - right_top) < MIN_RIGHT_HEIGHT
	if blocked_right:
		var obstacle_left := canvas.x - edge
		if welcome_rect.has_area():
			obstacle_left = minf(obstacle_left, welcome_rect.position.x)
		if compass_rect.has_area() and (bottom - (compass_rect.end.y + GAP)) < MIN_RIGHT_HEIGHT:
			obstacle_left = minf(obstacle_left, compass_rect.position.x)
		var min_x := left_edge_x + GAP if left_edge_x > 0.0 else edge
		var candidate := obstacle_left - GAP - CARD_WIDTH
		if candidate >= min_x:
			x = candidate
			top_floor = AuthoringAtmosphereCard._top_floor_for(
				x, CARD_WIDTH, actions_rect, compass_rect, welcome_rect
			)
	var panel_box := get_theme_stylebox(&"panel")
	var box_extra := panel_box.get_minimum_size().y if panel_box != null else 0.0
	var wanted := _margin.get_combined_minimum_size().y + box_extra
	var max_h := maxf(bottom - top_floor, 160.0)
	var card_h := minf(maxf(wanted, MIN_CARD_HEIGHT), max_h)
	size = Vector2(CARD_WIDTH, card_h)
	position = Vector2(roundf(x), roundf(bottom - card_h))
	_notify_watchers()


func _build_header() -> void:
	var header := HBoxContainer.new()
	header.name = "TokensHeader"
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_child(header)

	var title := Label.new()
	title.name = "TokensTitle"
	title.text = "Tokens"
	title.theme_type_variation = &"SectionHeader"
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	count_label = Label.new()
	count_label.name = "TokensCount"
	count_label.text = "0 staged"
	count_label.theme_type_variation = &"Caption"
	count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(count_label)

	_close_button = IconButton.new()
	_close_button.name = "TokensClose"
	_close_button.icon_name = "x"
	_close_button.tooltip_text = "Close Tokens (Esc)"
	_close_button.pressed.connect(close)
	header.add_child(_close_button)


func _build_tabs() -> void:
	tabs = SegmentedTabs.new()
	tabs.name = "TokensTabs"
	tabs.add_tab(TAB_STAGED, "Staged", "Inspect, hide, duplicate, or remove staged tokens")
	tabs.add_tab(TAB_ADD, "Add token", "Place new tokens from asset packs onto the map")
	tabs.tab_selected.connect(_show_tab)
	_column.add_child(tabs)


func _build_staged_tab() -> void:
	staged_box = VBoxContainer.new()
	staged_box.name = "StagedTab"
	staged_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	staged_box.theme_type_variation = &"BoxContainerSnug"
	_column.add_child(staged_box)

	var hint := (
		AuthoringChrome
		. help_label(
			"TokensHint",
			"Drag tokens on the map while no brush is active. Ctrl+D duplicates; Del or right-click removes."
		)
	)
	staged_box.add_child(hint)

	empty_label = AuthoringChrome.help_label(
		"TokensEmpty", "No tokens staged yet. Open Add token to place creatures or heroes."
	)
	staged_box.add_child(empty_label)

	var scroll := ScrollContainer.new()
	scroll.name = "StagedScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(0.0, 120.0)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	ShadowGutter.wrap(scroll, ShadowGutter.Kind.RING)
	staged_box.add_child(scroll)

	roster_list = VBoxContainer.new()
	roster_list.name = "StagedList"
	roster_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	roster_list.theme_type_variation = &"BoxContainerTight"
	roster_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(roster_list)

	inspector_box = VBoxContainer.new()
	inspector_box.name = "TokenInspector"
	inspector_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inspector_box.theme_type_variation = &"BoxContainerSnug"
	inspector_box.visible = false
	staged_box.add_child(inspector_box)

	inspector_box.add_child(HSeparator.new())

	var name_row := HBoxContainer.new()
	name_row.name = "TokenNameRow"
	name_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_row.theme_type_variation = &"BoxContainerTight"
	inspector_box.add_child(name_row)

	var name_cap := Label.new()
	name_cap.text = "Name"
	name_cap.theme_type_variation = &"Caption"
	name_row.add_child(name_cap)

	name_edit = LineEdit.new()
	name_edit.name = "TokenNameEdit"
	name_edit.placeholder_text = "Token name"
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.custom_minimum_size = Vector2(1.0, 0.0)
	name_edit.text_changed.connect(_on_name_edited)
	name_row.add_child(name_edit)

	var hp_row := HBoxContainer.new()
	hp_row.name = "TokenHpRow"
	hp_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hp_row.theme_type_variation = &"BoxContainerTight"
	inspector_box.add_child(hp_row)

	var hp_cap := Label.new()
	hp_cap.text = "HP"
	hp_cap.theme_type_variation = &"Caption"
	hp_row.add_child(hp_cap)

	hp_current_spin = SpinBox.new()
	hp_current_spin.name = "TokenHpCurrent"
	hp_current_spin.min_value = 0
	hp_current_spin.max_value = 9999
	hp_current_spin.step = 1
	hp_current_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hp_current_spin.value_changed.connect(_on_hp_edited)
	hp_row.add_child(hp_current_spin)

	var slash := Label.new()
	slash.text = "/"
	slash.theme_type_variation = &"Caption"
	hp_row.add_child(slash)

	hp_max_spin = SpinBox.new()
	hp_max_spin.name = "TokenHpMax"
	hp_max_spin.min_value = 1
	hp_max_spin.max_value = 9999
	hp_max_spin.step = 1
	hp_max_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hp_max_spin.value_changed.connect(_on_hp_edited)
	hp_row.add_child(hp_max_spin)

	ambush_toggle = CheckButton.new()
	ambush_toggle.name = "TokenAmbushToggle"
	ambush_toggle.text = "Hidden from players (ambush)"
	ambush_toggle.tooltip_text = "Hide this token from players until revealed in play"
	ambush_toggle.toggled.connect(_on_ambush_toggled)
	inspector_box.add_child(ambush_toggle)

	var actions := HBoxContainer.new()
	actions.name = "TokenActionsRow"
	actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	actions.theme_type_variation = &"BoxContainerTight"
	inspector_box.add_child(actions)

	duplicate_button = Button.new()
	duplicate_button.name = "TokenDuplicate"
	duplicate_button.text = "Duplicate"
	duplicate_button.icon = IconButton.load_icon("copy")
	duplicate_button.tooltip_text = "Duplicate selected token (Ctrl+D)"
	duplicate_button.theme_type_variation = &"Framed"
	duplicate_button.focus_mode = Control.FOCUS_NONE
	duplicate_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	duplicate_button.pressed.connect(_on_duplicate_pressed)
	actions.add_child(duplicate_button)

	remove_button = Button.new()
	remove_button.name = "TokenRemove"
	remove_button.text = "Remove"
	remove_button.icon = IconButton.load_icon("x")
	remove_button.tooltip_text = "Remove selected token (Del)"
	remove_button.theme_type_variation = &"Framed"
	remove_button.focus_mode = Control.FOCUS_NONE
	remove_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	remove_button.pressed.connect(_on_remove_pressed)
	actions.add_child(remove_button)


func _build_add_tab() -> void:
	add_box = VBoxContainer.new()
	add_box.name = "AddTokenTab"
	add_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_box.theme_type_variation = &"BoxContainerSnug"
	_column.add_child(add_box)

	var filter_row := HBoxContainer.new()
	filter_row.name = "CatalogFilterRow"
	filter_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	filter_row.theme_type_variation = &"BoxContainerTight"
	add_box.add_child(filter_row)

	search_edit = LineEdit.new()
	search_edit.name = "TokenCatalogSearch"
	search_edit.placeholder_text = "Search tokens..."
	search_edit.clear_button_enabled = true
	search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search_edit.custom_minimum_size = Vector2(1.0, 0.0)
	search_edit.text_changed.connect(func(_text: String) -> void: refresh_catalog())
	filter_row.add_child(search_edit)

	pack_option = OptionButton.new()
	pack_option.name = "TokenPackFilter"
	pack_option.tooltip_text = "Filter by asset pack"
	pack_option.clip_text = true
	pack_option.custom_minimum_size = Vector2(110.0, 0.0)
	pack_option.item_selected.connect(func(_idx: int) -> void: refresh_catalog())
	filter_row.add_child(pack_option)

	catalog_empty_label = AuthoringChrome.help_label(
		"TokenCatalogEmpty", "No tokens match that search."
	)
	catalog_empty_label.visible = false
	add_box.add_child(catalog_empty_label)

	var scroll := ScrollContainer.new()
	scroll.name = "CatalogScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(0.0, MAX_LIST_HEIGHT)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	ShadowGutter.wrap(scroll, ShadowGutter.Kind.RING)
	add_box.add_child(scroll)

	catalog_list = VBoxContainer.new()
	catalog_list.name = "CatalogList"
	catalog_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	catalog_list.theme_type_variation = &"BoxContainerTight"
	catalog_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(catalog_list)


func _make_roster_row(pid: String, token: BoardToken, is_selected: bool) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "Roster_" + pid.validate_node_name()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.theme_type_variation = &"BoxContainerTight"
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var pick := Button.new()
	pick.name = "Select"
	var hidden_tag := " [Hidden]" if not token.is_visible_to_players else ""
	pick.text = (
		"%s (%d/%d)%s" % [token.token_name, token.current_health, token.max_health, hidden_tag]
	)
	pick.toggle_mode = true
	pick.button_pressed = is_selected
	pick.alignment = HORIZONTAL_ALIGNMENT_LEFT
	pick.clip_text = true
	pick.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	pick.theme_type_variation = &"ToggleChip"
	pick.focus_mode = Control.FOCUS_NONE
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick.custom_minimum_size = Vector2(1.0, 0.0)
	pick.pressed.connect(func() -> void: _select_token(pid))
	row.add_child(pick)

	var hide_btn := Button.new()
	hide_btn.name = "Ambush"
	hide_btn.icon = IconButton.load_icon(
		"circle-off" if not token.is_visible_to_players else "contrast"
	)
	hide_btn.tooltip_text = (
		"Show to players" if not token.is_visible_to_players else "Hide from players (ambush)"
	)
	hide_btn.theme_type_variation = &"ToggleChip"
	hide_btn.toggle_mode = true
	hide_btn.button_pressed = not token.is_visible_to_players
	hide_btn.focus_mode = Control.FOCUS_NONE
	hide_btn.pressed.connect(
		func() -> void:
			if _tokens != null:
				_tokens.set_token_visible(pid, not token.is_visible_to_players)
	)
	row.add_child(hide_btn)

	var dup_btn := Button.new()
	dup_btn.name = "Copy"
	dup_btn.icon = IconButton.load_icon("copy")
	dup_btn.tooltip_text = "Duplicate (Ctrl+D)"
	dup_btn.theme_type_variation = &"ToggleChip"
	dup_btn.focus_mode = Control.FOCUS_NONE
	dup_btn.pressed.connect(
		func() -> void:
			if _tokens != null:
				_tokens.duplicate_token(pid)
	)
	row.add_child(dup_btn)

	var del_btn := Button.new()
	del_btn.name = "Remove"
	del_btn.icon = IconButton.load_icon("x")
	del_btn.tooltip_text = "Remove (Del)"
	del_btn.theme_type_variation = &"ToggleChip"
	del_btn.focus_mode = Control.FOCUS_NONE
	del_btn.pressed.connect(
		func() -> void:
			if _tokens != null:
				_tokens.remove_token(pid)
	)
	row.add_child(del_btn)
	return row


func _make_catalog_row(
	pack_id: String, pack_name: String, asset_id: String, label: String, variant_id: String
) -> Button:
	var btn := Button.new()
	btn.name = ("Catalog_%s_%s" % [pack_id, asset_id]).validate_node_name()
	btn.text = "%s  —  %s" % [label, pack_name]
	btn.icon = IconButton.load_icon("user-plus")
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.clip_text = true
	btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	btn.tooltip_text = "Place %s from %s onto the map" % [label, pack_name]
	btn.theme_type_variation = &"Framed"
	btn.focus_mode = Control.FOCUS_NONE
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.custom_minimum_size = Vector2(1.0, 0.0)
	btn.pressed.connect(func() -> void: token_add_requested.emit(pack_id, asset_id, variant_id))
	return btn


func _refresh_catalog_packs() -> void:
	if pack_option == null:
		return
	pack_option.clear()
	_pack_ids.clear()
	pack_option.add_item("All packs")
	for pack in AssetManager.get_packs():
		_pack_ids.append(pack.pack_id)
		pack_option.add_item(pack.display_name)
	pack_option.select(0)
	refresh_catalog()


func _show_tab(tab_id: StringName) -> void:
	_active_tab = tab_id
	if tabs != null:
		tabs.select(tab_id)
	if staged_box != null:
		staged_box.visible = tab_id == TAB_STAGED
	if add_box != null:
		add_box.visible = tab_id == TAB_ADD
	_queue_place()


func _select_token(pid: String) -> void:
	if _tokens != null:
		_tokens.select(pid)


func _on_selection_changed(_pid: String) -> void:
	refresh_staged()


func _sync_inspector() -> void:
	if inspector_box == null:
		return
	var pid := _tokens.selected_id if _tokens != null else ""
	var token: BoardToken = _tokens.tokens.get(pid) if pid != "" and _tokens != null else null
	inspector_box.visible = is_instance_valid(token)
	if not is_instance_valid(token):
		return
	_syncing_inspector = true
	if not name_edit.has_focus():
		name_edit.text = token.token_name
	hp_max_spin.set_value_no_signal(float(token.max_health))
	hp_current_spin.max_value = float(token.max_health)
	hp_current_spin.set_value_no_signal(float(token.current_health))
	ambush_toggle.set_pressed_no_signal(not token.is_visible_to_players)
	_syncing_inspector = false


func _on_name_edited(new_text: String) -> void:
	if _syncing_inspector or _tokens == null or _tokens.selected_id == "":
		return
	_tokens.set_token_name(_tokens.selected_id, new_text)


func _on_hp_edited(_val: float) -> void:
	if _syncing_inspector or _tokens == null or _tokens.selected_id == "":
		return
	var max_hp := maxi(1, roundi(hp_max_spin.value))
	hp_current_spin.max_value = float(max_hp)
	var cur_hp := clampi(roundi(hp_current_spin.value), 0, max_hp)
	_tokens.set_token_health(_tokens.selected_id, cur_hp, max_hp)


func _on_ambush_toggled(hidden_on: bool) -> void:
	if _syncing_inspector or _tokens == null or _tokens.selected_id == "":
		return
	_tokens.set_token_visible(_tokens.selected_id, not hidden_on)


func _on_duplicate_pressed() -> void:
	if _tokens != null and _tokens.selected_id != "":
		_tokens.duplicate_token(_tokens.selected_id)


func _on_remove_pressed() -> void:
	if _tokens != null and _tokens.selected_id != "":
		_tokens.remove_token(_tokens.selected_id)


func _unbind_tokens() -> void:
	if _tokens == null:
		return
	if _tokens.tokens_changed.is_connected(refresh_staged):
		_tokens.tokens_changed.disconnect(refresh_staged)
	if _tokens.selection_changed.is_connected(_on_selection_changed):
		_tokens.selection_changed.disconnect(_on_selection_changed)
	_tokens = null


func _queue_place() -> void:
	if _place_queued or not visible:
		return
	_place_queued = true
	_run_place.call_deferred()


func _run_place() -> void:
	_place_queued = false
	if visible and _place_callback.is_valid():
		_place_callback.call(self)


func _notify_watchers() -> void:
	if is_inside_tree():
		get_tree().call_group(InputHints.GROUP, "on_drawers_moved")
