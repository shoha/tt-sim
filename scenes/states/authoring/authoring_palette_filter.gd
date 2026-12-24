class_name AuthoringPaletteFilter
extends VBoxContainer

## Unified Search (`LineEdit`), Favorites star toggle, and Recently Used strip shared across
## AuthoringPanel's Biome, Place, and Paint panes (strictly within DRAWER_WIDTH <= 480 px,
## ThemeColors & theme variations only, ShadowGutter-safe inside PaneStack).
##
## Persists per-scope favorites and recents via UiPreferences (Paths.SETTINGS_PATH, redirected
## by tests). Emits `filter_changed` when query or favorites-only changes, and `item_picked`
## when the author clicks a chip in the Recently Used / Favorites strip.

signal filter_changed
signal item_picked(item_id: String)
signal favorites_changed

const MAX_RECENTS := 6

var scope: String = ""
var search_edit: LineEdit
var star_button: Button
var favorites_only_button: Button
var recent_box: VBoxContainer
var recent_label: Label
var recent_flow: HFlowContainer
var no_match_label: Label

var _favorites: Array[String] = []
var _recents: Array[String] = []
var _current_id: String = ""
var _labels: Dictionary = {}
var _persist: bool = true
var _item_allowed: Callable = Callable()


func _init(
	p_scope: String = "",
	placeholder: String = "Search...",
	no_match_text: String = "No matching items.",
	p_persist: bool = true
) -> void:
	scope = p_scope
	_persist = p_persist
	name = p_scope.capitalize() + "Filter" if p_scope != "" else "PaletteFilter"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme_type_variation = &"BoxContainerTight"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var row := HBoxContainer.new()
	row.name = "FilterRow"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.theme_type_variation = &"BoxContainerTight"
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(row)

	search_edit = LineEdit.new()
	search_edit.name = name + "Search"
	search_edit.placeholder_text = placeholder
	search_edit.tooltip_text = "Filter by name"
	search_edit.clear_button_enabled = true
	search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search_edit.custom_minimum_size = Vector2(1.0, 0.0)
	search_edit.text_changed.connect(func(_text: String) -> void: filter_changed.emit())
	row.add_child(search_edit)

	star_button = Button.new()
	star_button.name = name + "Star"
	star_button.text = "☆"
	star_button.toggle_mode = true
	star_button.theme_type_variation = &"ToggleChip"
	star_button.focus_mode = Control.FOCUS_NONE
	star_button.tooltip_text = "Favorite the selected item"
	star_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	star_button.toggled.connect(_on_star_toggled)
	row.add_child(star_button)

	favorites_only_button = Button.new()
	favorites_only_button.name = name + "FavoritesOnly"
	favorites_only_button.text = "Fav"
	favorites_only_button.toggle_mode = true
	favorites_only_button.theme_type_variation = &"ToggleChip"
	favorites_only_button.focus_mode = Control.FOCUS_NONE
	favorites_only_button.tooltip_text = "Show favorited items only"
	favorites_only_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	favorites_only_button.toggled.connect(func(_on: bool) -> void: filter_changed.emit())
	row.add_child(favorites_only_button)

	recent_box = VBoxContainer.new()
	recent_box.name = name + "RecentBox"
	recent_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	recent_box.theme_type_variation = &"BoxContainerTight"
	recent_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	recent_box.visible = false
	add_child(recent_box)

	recent_label = Label.new()
	recent_label.name = name + "RecentCaption"
	recent_label.text = "Recent"
	recent_label.theme_type_variation = &"Caption"
	recent_box.add_child(recent_label)

	recent_flow = HFlowContainer.new()
	recent_flow.name = name + "RecentFlow"
	recent_flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	recent_flow.theme_type_variation = &"FactsFlow"
	recent_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	recent_box.add_child(recent_flow)

	no_match_label = AuthoringChrome.help_label(name + "NoMatch", no_match_text)
	no_match_label.visible = false
	add_child(no_match_label)

	if _persist and scope != "":
		_favorites = UiPreferences.load_palette_favorites(scope)
		_recents = UiPreferences.load_palette_recents(scope)
	_sync_controls()


## Registers display labels for items (`item_id -> display_label`) used on the Recently Used strip.
func register_item(item_id: String, display_label: String) -> void:
	_labels[item_id] = display_label


## Sets an optional predicate `func(item_id: String) -> bool` gating which items appear in the
## Recently Used / Favorites strip and favorite count (e.g. hiding outdoor items on enclosed maps).
func set_item_allowed(predicate: Callable) -> void:
	_item_allowed = predicate
	_sync_controls()


func _is_allowed(item_id: String) -> bool:
	return not _item_allowed.is_valid() or bool(_item_allowed.call(item_id))


## Rebuilds the strip after all items have been registered (e.g. after ensure_paint_tiles).
func refresh_strip() -> void:
	_rebuild_strip()


## Current normalized lowercase search query.
func query() -> String:
	return search_edit.text.strip_edges().to_lower() if search_edit != null else ""


## Sets the search query text and emits filter_changed.
func set_query(text: String) -> void:
	if search_edit != null and search_edit.text != text:
		search_edit.text = text
		filter_changed.emit()


## True when the Favorites-only toggle is active.
func is_favorites_only() -> bool:
	return favorites_only_button != null and favorites_only_button.button_pressed


## Sets the Favorites-only toggle and emits filter_changed.
func set_favorites_only(on: bool) -> void:
	if favorites_only_button != null and favorites_only_button.button_pressed != on:
		favorites_only_button.set_pressed_no_signal(on)
		filter_changed.emit()


## True when either a search query or the Favorites-only filter is active.
func is_filtering() -> bool:
	return query() != "" or is_favorites_only()


## Pure match predicate against the active search query and Favorites-only filter.
func matches_item(item_id: String, searchable_text: String) -> bool:
	if is_favorites_only() and not is_favorite(item_id):
		return false
	var q := query()
	if q == "":
		return true
	return searchable_text.to_lower().contains(q) or item_id.to_lower().contains(q)


## Updates the empty-state caption visibility after the pane applies filtering.
func set_match_count(count: int) -> void:
	if no_match_label != null:
		no_match_label.visible = is_filtering() and count == 0


## Updates which item is currently selected in the pane (syncs the star toggle silently).
func set_current_item(item_id: String) -> void:
	_current_id = item_id
	_sync_controls()


## True when `item_id` is starred as a favorite.
func is_favorite(item_id: String) -> bool:
	return item_id != "" and _favorites.has(item_id)


## Toggles favorite status for `item_id`. Returns the new favorite state.
func toggle_favorite(item_id: String) -> bool:
	if item_id == "":
		return false
	var now_fav := false
	if _favorites.has(item_id):
		_favorites.erase(item_id)
	else:
		_favorites.append(item_id)
		now_fav = true
	if _persist and scope != "":
		UiPreferences.save_palette_favorites(scope, _favorites)
	_sync_controls()
	favorites_changed.emit()
	if is_favorites_only():
		filter_changed.emit()
	return now_fav


## Copy of favorite item ids.
func favorites() -> Array[String]:
	return _favorites.duplicate()


## Records `item_id` at the front of the Recently Used strip (capped at MAX_RECENTS).
func record_recent(item_id: String) -> void:
	if item_id == "":
		return
	_recents.erase(item_id)
	_recents.push_front(item_id)
	while _recents.size() > MAX_RECENTS:
		_recents.pop_back()
	if _persist and scope != "":
		UiPreferences.save_palette_recents(scope, _recents)
	_current_id = item_id
	_sync_controls()


## Copy of recently used item ids (most recent first).
func recents() -> Array[String]:
	return _recents.duplicate()


func _on_star_toggled(on: bool) -> void:
	if _current_id == "":
		star_button.set_pressed_no_signal(false)
		return
	if is_favorite(_current_id) != on:
		toggle_favorite(_current_id)


func _sync_controls() -> void:
	if star_button != null:
		var allowed_current := _current_id != "" and _is_allowed(_current_id)
		var fav := allowed_current and is_favorite(_current_id)
		star_button.disabled = not allowed_current
		star_button.set_pressed_no_signal(fav)
		star_button.text = "★" if fav else "☆"
		star_button.tooltip_text = (
			"Remove from favorites" if fav else "Add selected item to favorites"
		)
	if favorites_only_button != null:
		var count := 0
		for item_id in _favorites:
			if _is_allowed(item_id):
				count += 1
		favorites_only_button.text = "★ %d" % count if count > 0 else "★"
	_rebuild_strip()


func _rebuild_strip() -> void:
	if recent_flow == null:
		return
	for child in recent_flow.get_children():
		recent_flow.remove_child(child)
		child.queue_free()
	var shown: Array[String] = []
	for item_id in _recents:
		if _labels.has(item_id) and _is_allowed(item_id) and not shown.has(item_id):
			shown.append(item_id)
	for item_id in _favorites:
		if shown.size() >= MAX_RECENTS:
			break
		if _labels.has(item_id) and _is_allowed(item_id) and not shown.has(item_id):
			shown.append(item_id)
	recent_box.visible = not shown.is_empty()
	for item_id in shown:
		var chip := Button.new()
		chip.name = ("Recent_" + item_id).validate_node_name()
		var display := String(_labels.get(item_id, item_id))
		chip.text = ("★ " + display) if is_favorite(item_id) else display
		chip.theme_type_variation = &"ToggleChip"
		chip.focus_mode = Control.FOCUS_NONE
		chip.clip_text = false
		chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		chip.tooltip_text = "Pick %s" % display
		chip.pressed.connect(func() -> void: item_picked.emit(item_id))
		recent_flow.add_child(chip)
