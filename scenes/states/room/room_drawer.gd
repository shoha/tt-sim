class_name RoomDrawer
extends DrawerContainer

## The room over the table, opened from the play HUD's map name pebble: a
## parchment panel under the pebble at the left edge, the RoomPanel in its drawer form, the same
## players, shelf and code as the full-screen room, learned once. The GM selects a shelf map and
## moves the table there, or saves or discards a changed map's changes from its row (the table's
## own too, read again each time it opens; TableMover.attach_panel()); everyone sees who is here.
## Over it the GM's Save map (the play screen's one save); alone
## at a table it holds Save map and one line that says there is no room and how to make one. Tab
## opens and closes it, only at a table (tab_toggles()). Its own handle is hidden (the pebble is
## the handle); the one-item rail stays as its open state. A player arriving or leaving sounds as
## in the room (the panel's own). The card is as tall as what it holds (fit mode, refit when the
## column changes), on the plates' paper, 16 px in from the edge (one paper, no blank).

signal move_table_requested(key: String)
signal leave_requested
## The GM's Save map was pressed.
signal save_requested
## Export map (.dd2vtt / top-down PNG / diorama postcard) was pressed.
signal export_requested
## The panel finished opening or closing (the HUD's pebble follows it).
signal drawer_moved

## The card's width: Plate.WIDTH, the plates' own (one width down the left edge). Not
## named, so the plates stay off the start-up graph (Root names this drawer; test_boot_graph).
const WIDTH := 220.0
## The rail's one item.
const RAIL_ID := &"room"
## The panel's top: under the map name pebble (the HUD's edge, a pebble and its gap).
const TOP := 64.0
## The card's inset from the canvas edge, PlayHud.EDGE's value: naming PlayHud here would pull
## the play HUD and the plates into the start-up graph (Root names this drawer; test_boot_graph).
const EDGE := 16.0
## What the card says alone at a table (no session, so no code and no shelf).
const OFFLINE_WORDS := "Playing alone. To invite players, host a session from the main menu."

## Cleared by tests before adding, so the panel never reads NetworkManager.
@export var connect_network := true

## Whether the panel can open now (a map is on the table); the gameplay menu sets it.
var available := false

var panel: RoomPanel
var save_pebble: Pebble
var export_pebble: Pebble
var offline_label: Label

var _fit_queued := false


func _on_ready() -> void:
	drawer_width = WIDTH
	tab_top_margin = TOP
	fit_height = true
	panel_variation = &"PlayCard"
	edge_inset = EDGE
	rail_items = [{"id": RAIL_ID, "icon": "users", "tooltip": "The room (Tab)"}]
	save_pebble = Pebble.make("Save map", "device-floppy")
	save_pebble.name = "SaveMapPebble"
	save_pebble.hint = "Save this map with its tokens where they stand"
	save_pebble.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	save_pebble.visible = false
	save_pebble.pressed.connect(func() -> void: save_requested.emit())
	content_container.add_child(save_pebble)
	export_pebble = Pebble.make("Export...", "download")
	export_pebble.name = "ExportMapPebble"
	export_pebble.hint = "Export Universal VTT (.dd2vtt), top-down PNG, or diorama postcard"
	export_pebble.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	export_pebble.visible = false
	export_pebble.pressed.connect(func() -> void: export_requested.emit())
	content_container.add_child(export_pebble)
	offline_label = Label.new()
	offline_label.name = "OfflineWords"
	offline_label.theme_type_variation = &"SettingSentence"
	offline_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	offline_label.visible = false
	content_container.add_child(offline_label)
	offline_label.text = OFFLINE_WORDS
	hide_handle.call_deferred()
	panel = RoomPanel.new()
	panel.name = "RoomPanel"
	panel.in_drawer = true
	panel.connect_network = connect_network
	content_container.add_child(panel)
	panel.move_table_requested.connect(_on_move_table_requested)
	panel.leave_requested.connect(_on_leave_requested)
	var column := panel.content_column()
	if column != null:
		column.minimum_size_changed.connect(_queue_fit)
		# The card is as tall as its content, so what room it has beyond goes to the column.
		panel.column_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		panel.drawer_rest.size_flags_vertical = Control.SIZE_FILL
	if connect_network:
		NetworkManager.connection_state_changed.connect(_on_connection_state_changed)
	# Closed, the card neither draws nor takes focus or clicks: it shows as it opens and hides
	# once its close finishes (else the closed card's contents show at the canvas's edge).
	_panel.visible = is_open
	_queue_fit()


## Shows the card before it slides in, its contents clipped to it while it moves.
func open() -> void:
	if not is_open and not _is_animating:
		_panel.visible = true
		_margin.clip_contents = true
	super()


## Clips the card's contents to it while it slides out (it hides once out, _on_closed()).
func close() -> void:
	if is_open and not _is_animating:
		_margin.clip_contents = true
	super()


## The table changes under the drawer (a token moved, the look): in a session its row reads
## them again each time it opens.
func _on_opened() -> void:
	# At rest nothing is clipped, so the focus rings at the card's pads stay whole.
	_margin.clip_contents = false
	if connect_network and NetworkManager.is_networked():
		panel.refresh()
	_queue_fit()
	drawer_moved.emit()


## Refits the card to what it holds at the end of this frame (any number of changes coalesce).
func _queue_fit() -> void:
	if _fit_queued:
		return
	_fit_queued = true
	_fit_card.call_deferred()


## The card's height: its margin's (Save map, the offline words) plus the room's whole column.
func _fit_card() -> void:
	_fit_queued = false
	if _margin == null or not is_inside_tree():
		return
	var want := _margin.get_combined_minimum_size().y
	if panel.visible:
		# One pixel over: the boxes lay their rows out on whole pixels, so a column of fractional
		# rows ends a pixel below its own minimum (the last shelf row is cut by 1 px);
		# the scroll takes that pixel (it expands in the card, the rest spacer does not).
		want += panel.content_height() - panel.get_combined_minimum_size().y + 1.0
	fit_panel_height(want)


func _on_closed() -> void:
	_panel.visible = false
	drawer_moved.emit()


func _exit_tree() -> void:
	if NetworkManager.connection_state_changed.is_connected(_on_connection_state_changed):
		NetworkManager.connection_state_changed.disconnect(_on_connection_state_changed)


## The session part shows in a session only; the panel closes when it cannot open (no map).
func update_visibility() -> void:
	visible = true
	var in_session := not connect_network or NetworkManager.is_networked()
	panel.visible = in_session
	offline_label.visible = not in_session
	if export_pebble != null:
		export_pebble.visible = available
	_queue_fit()
	if not available and is_open:
		close()


## The GM's Save map: `shown` for the GM with a map out, `enabled` once it has a token (a
## quieter plate before).
func show_save(shown: bool, enabled: bool) -> void:
	save_pebble.visible = shown
	save_pebble.disabled = not enabled
	_queue_fit()


## Opens or closes the panel when it can open (the map name pebble).
func toggle() -> void:
	if available or is_revealed or is_open:
		super()


func _input(event: InputEvent) -> void:
	if not tab_toggles(event, _at_table(), available or is_revealed, _board_busy()):
		return
	toggle()
	get_viewport().set_input_as_handled()


## Whether `event` opens or closes the drawer: a bare Tab press, at a table (`at_table`: Root
## is PLAYING with nothing paused over it), with the drawer's tab shown, and nothing else
## taking Tab (`busy`: an overlay or panel over the board, a focused text field, the measure
## tool, which cycles its mode with Tab, or a brush with two shapes, which switches its shape
## with it). Pure.
static func tab_toggles(event: InputEvent, at_table: bool, revealed: bool, busy: bool) -> bool:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or key.keycode != KEY_TAB:
		return false
	if key.shift_pressed or key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
		return false
	return at_table and revealed and not busy


func _at_table() -> bool:
	return UIManager.get_current_state() == UIManager.ROOT_STATE_PLAYING


func _board_busy() -> bool:
	if UIManager.has_open_overlay() or AnimatedCanvasLayerPanel.any_open():
		return true
	var focused := get_viewport().gui_get_focus_owner()
	if focused is LineEdit or focused is TextEdit:
		return true
	var map := _game_map()
	return map != null and map.board_takes_tab()


## The GameMap this drawer sits under, as its start-up face (GameMapBase: GameMap's own script
## stays off the start-up graph).
func _game_map() -> GameMapBase:
	var node := get_parent()
	while node != null and not node is GameMapBase:
		node = node.get_parent()
	return node as GameMapBase


func _on_move_table_requested(key: String) -> void:
	close()
	move_table_requested.emit(key)


func _on_leave_requested() -> void:
	close()
	leave_requested.emit()


func _on_connection_state_changed(
	_old_state: NetworkManager.ConnectionState, _new_state: NetworkManager.ConnectionState
) -> void:
	update_visibility()
