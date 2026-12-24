class_name GameplayMenuController
extends Control

## Controller for the GameplayMenu UI.
## Handles gameplay-specific UI: asset browser, save positions, and level edit mode.
## Only active when a level is loaded.
## Adding tokens, saving positions, and editing level settings are only available to the GM.

signal drag_place_started(pack_id: String, asset_id: String, variant_id: String, icon: Texture2D)
## A saved avatar dragged out of the Avatar tab: DragPlaceController.begin_drag shows `icon`
## under the cursor and calls `place(ground_position)` on the drop.
signal avatar_drag_place_started(icon: Texture2D, place: Callable)

## Player-facing errors (UI_TASTE W3, W5: what failed, why, how to recover; "map", not
## "level").
const NO_MAP_ERROR := "Could not add a token: no map is on the table. Set out a map first."
const SAVE_ERROR := "Could not save the map: its file was not written. Try again in a moment."
## A token a plate row finds pulses this long.
const PULSE_S := 1.6
## Loaded lazily by path on user click so MPFB2 modules stay out of startup scripts.
const MPFB2_CREATOR_PATH := "res://scenes/ui/mpfb2_character_creator.gd"

## The GM's live brushes: the Visuals drawer's Events pane (made in setup()).
var play_events: PlayEvents = null
## The play screen's pebbles and plates (PlayHud), made in _ready.
var hud: PlayHud
## Rings the token a plate row picked or points at, under the HUD and the drawers.
var focus_marker: TokenFocusMarker

var _level_play_controller: LevelPlayController = null

## Snapshot of every editable visual field, taken when the drawer opens and
## restored on Cancel. See LevelVisualState.
var _original_state: LevelVisualState = LevelVisualState.new()

## Coalesces per-tick visual-settings RPCs from the drawer into one send per interval.
var _visual_broadcast := VisualBroadcastThrottle.new()

var _pictures: TokenPictures
## The measure tool whose toggles the Measure pebble follows (the map's, per level).
var _measure_tool: Node = null
## The 3D Sightline tool whose toggles the Sightline pebble follows.
var _los_preview: LosPreviewOverlay = null
## The VisibilityController whose signals the Fog pane & plates follow.
var _visibility_controller: VisibilityController = null
## Built lazily on first click of the Fog pebble.
var _fow_pane: FowPane = null
## Built lazily on first click of the Dice pebble.
var _dice_pane: VttDicePane = null
## VttHudController whose signals are bound to this menu.
var _vtt_hud: VttHudController = null
## The MapPinsController whose signals the Pins pane follows.
var _map_pins_controller: MapPinsController = null
## Built lazily on first click of the Pins pebble.
var _pins_pane: MapPinsPane = null
## GameMap whose cutaway_view_changed signal is connected to _sync_picked.
var _cutaway_map: GameMap = null
## The Add token browser the Tokens pebble opens (set in _build_hud).
var _browser: AssetBrowserContainer = null

@onready var level_edit_panel: LevelEditPanel = %LevelEditPanel
@onready var room_drawer: RoomDrawer = %RoomDrawer


func _ready() -> void:
	# Connect to AssetBrowser's asset_selected signal
	var asset_browser: AssetBrowser = $AssetBrowserContainer/PanelContainer/VBox/AssetBrowser
	if asset_browser:
		asset_browser.asset_selected.connect(_on_asset_selected)
		asset_browser.avatar_build_requested.connect(_on_avatar_build_requested)
		asset_browser.library_avatar_chosen.connect(place_library_avatar)
		asset_browser.library_avatar_drag_started.connect(_on_library_avatar_drag_started)

	var asset_browser_container = $AssetBrowserContainer
	if asset_browser_container and asset_browser_container.has_signal("asset_drag_started"):
		asset_browser_container.asset_drag_started.connect(_on_asset_drag_started)

	_visual_broadcast.name = "VisualBroadcastThrottle"
	_visual_broadcast.send = NetworkManager.game_sync.broadcast_visual_settings
	add_child(_visual_broadcast)

	# Connect level edit panel (drawer) signals
	if level_edit_panel:
		level_edit_panel.drawer_opened.connect(_on_edit_drawer_opened)
		level_edit_panel.drawer_closed.connect(_on_edit_drawer_closed)
		level_edit_panel.intensity_changed.connect(_on_edit_intensity_changed)
		level_edit_panel.scale_config_changed.connect(_on_edit_scale_config_changed)
		level_edit_panel.environment_changed.connect(_on_edit_environment_changed)
		level_edit_panel.look_changed.connect(_on_edit_look_changed)
		level_edit_panel.atmosphere_changed.connect(_on_edit_atmosphere_changed)
		level_edit_panel.lofi_changed.connect(_on_edit_lofi_changed)
		level_edit_panel.weather_changed.connect(_on_edit_weather_changed)
		level_edit_panel.foliage_changed.connect(_on_edit_foliage_changed)
		level_edit_panel.sun_changed.connect(_on_edit_sun_changed)
		level_edit_panel.aim_sun_toggled.connect(_on_edit_aim_sun_toggled)
		level_edit_panel.water_changed.connect(_on_edit_water_changed)
		level_edit_panel.save_requested.connect(_on_edit_save_requested)
		level_edit_panel.cancel_requested.connect(_on_edit_cancel_requested)

	# Connect to network state changes to show/hide host-only buttons
	NetworkManager.connection_state_changed.connect(_on_connection_state_changed)

	_build_hud()

	# Initially hide buttons since no level is loaded yet
	_update_edit_mode_drawer()
	_update_room_drawer()
	_update_hud()


## The play HUD (PlayHud): the marker first, so the HUD and the drawers lie over it; the plates
## read the board and rebuild on its events, the pebbles open the drawers and cards.
func _build_hud() -> void:
	focus_marker = TokenFocusMarker.new()
	add_child(focus_marker)
	move_child(focus_marker, 0)
	_pictures = TokenPictures.new()
	add_child(_pictures)
	focus_marker.pictures = _pictures
	hud = PlayHud.new()
	add_child(hud)
	move_child(hud, focus_marker.get_index() + 1)
	hud.plates.focus_marker = focus_marker
	hud.plates.pictures = _pictures
	hud.plates.setup(_all_tokens, _plates_is_gm)
	hud.plates.token_chosen.connect(_on_roster_token_chosen)
	hud.plates.menu_requested.connect(_on_roster_menu_requested)
	hud.map_name_pressed.connect(_on_name_pressed)
	hud.time_pressed.connect(_on_time_pressed)
	hud.events_pressed.connect(_on_events_pressed)
	hud.tokens_pressed.connect(_on_tokens_pressed)
	hud.initiative_pressed.connect(_on_initiative_pressed)
	hud.dice_pressed.connect(_on_dice_pressed)
	hud.measure_pressed.connect(_on_measure_pressed)
	hud.initiative_bar.close_requested.connect(_on_initiative_closed)
	hud.initiative_bar.visibility_changed.connect(_sync_picked)
	hud.los_pressed.connect(_on_los_pressed)
	hud.cutaway_pressed.connect(_on_cutaway_pressed)
	hud.fow_pressed.connect(_on_fow_pressed)
	hud.pins_pressed.connect(_on_pins_pressed)
	hud.settings_pressed.connect(UIManager.open_settings)
	hud.leave_pressed.connect(EventBus.pause_requested.emit)
	room_drawer.save_requested.connect(_save_level)
	room_drawer.drawer_moved.connect(_sync_picked)
	level_edit_panel.drawer_opened.connect(_sync_picked)
	level_edit_panel.drawer_closed.connect(_on_visuals_closed)
	level_edit_panel.pane_requested.connect(_sync_picked)
	hud.add_sections(LevelEditPanel.RAIL_ITEMS.filter(_is_hud_section), _on_section_pressed)
	_browser = get_node("AssetBrowserContainer") as AssetBrowserContainer
	_browser.visibility_changed.connect(_sync_picked)
	# The hint bar rests above the browser, or steps out when the browser reaches down to it.
	_browser.add_to_group(InputHints.FLOORS)
	# The plates rebuild on what changes them, never per frame. Bound methods only (never
	# lambdas): a connection to a freed menu's lambda outlives it on the autoloads, and the next
	# emit calls into the freed instance. _exit_tree() disconnects them as well.
	for pair in _plate_signals():
		(pair[0] as Signal).connect(pair[1] as Callable)


## The autoload signals that rebuild the plates, each with the method it calls ([signal,
## callable] pairs; connected in _build_hud(), disconnected in _exit_tree()).
func _plate_signals() -> Array:
	var pairs: Array = [
		[GameState.token_added, _refresh_plates],
		[GameState.token_removed, _refresh_plates],
		[GameState.permissions_changed, _refresh_plates],
		[GameState.state_reset, _refresh_plates],
		[GameState.state_batch_complete, _refresh_plates],
		[GameState.token_state_changed, _on_token_state_changed],
		[NetworkManager.player_joined, _refresh_plates],
		[NetworkManager.player_left, _refresh_plates],
	]
	if NetworkManager.session != null:
		pairs.append([NetworkManager.session.session_changed, _refresh_plates])
	return pairs


## Asks the plates to rebuild (coalesced per frame); takes any signal's arguments.
func _refresh_plates(_a: Variant = null, _b: Variant = null, _c: Variant = null) -> void:
	if hud != null:
		hud.plates.request_refresh()


## A token's state changed: a rename or a hide changes its row (a move does not).
func _on_token_state_changed(
	_id: String, property: String, _old_value: Variant, _new_value: Variant
) -> void:
	if property in ["token_name", "is_visible_to_players", "name"]:
		hud.plates.request_refresh()


## Every token on the board, for the plates.
func _all_tokens() -> Array:
	return get_tree().get_nodes_in_group(BoardToken.GROUP_NAME)


## The time pebble (the GM's) is the Sun section's pebble: it opens the Visuals on Sun, or closes
## them.
func _on_time_pressed() -> void:
	_on_section_pressed(&"sun")


## One card at a time: the Visuals card, the Events card and the room card hang from the HUD over
## the same board, and two open at once would overlap (the World card would cover the Events
## card's right edge). Opening one closes the others; `keep` names the one opening (&"visuals",
## &"events" or &"room"). The Visuals conceal, as their own close ends, since a close waits out a
## slide that is still running and conceal does not.
func _close_other_cards(keep: StringName) -> void:
	if keep != &"visuals":
		level_edit_panel.conceal()
	if keep != &"events":
		hud.events_card.visible = false
	if keep != &"fow":
		hud.fow_card.visible = false
	if keep != &"dice":
		hud.dice_card.visible = false
	if keep != &"pins":
		hud.pins_card.visible = false
	if keep != &"room" and room_drawer.is_open:
		room_drawer.close()
	_sync_picked()


## The map name pebble opens the room card, or closes it; opening it closes the other cards.
func _on_name_pressed() -> void:
	if not room_drawer.is_open:
		_close_other_cards(&"room")
	room_drawer.toggle()


## A section pebble: opens the Visuals card on that one section, hung under the pebble, or
## closes it when it shows that section already. Opening it closes the other cards.
func _on_section_pressed(id: StringName) -> void:
	# The Events have their own card over their own pebble: asked for by section id, they open
	# there, never inside the Visuals card, which would leave the last section's pebble wearing the
	# open fill over the Events (the open card's own button carries the open fill).
	if id == LevelEditPanel.EVENTS_ID:
		_on_events_pressed()
		return
	if level_edit_panel.open_pane_id() == id:
		level_edit_panel.close()
		return
	_close_other_cards(&"visuals")
	var pebble := hud.time_pebble if id == &"sun" else hud.section_pebble(id)
	if pebble != null:
		# Picked first and laid out at once: a section pebble widens with its word and the row
		# grows left, so the card hangs under the pebble's final left edge, not its icon-only one.
		hud.set_picked(hud.time_pebble, id == &"sun")
		hud.pick_section(id)
		hud.settle()
		level_edit_panel.hang_at(pebble.get_global_rect().position.x)
	level_edit_panel.open_pane(id)


## Whether a Visuals section gets its own HUD pebble (Sun is the time pebble's; Events have theirs).
static func _is_hud_section(item: Dictionary) -> bool:
	return item.id != &"sun" and item.id != LevelEditPanel.EVENTS_ID


## The pebble of the section on show reads picked and wears its word (after an open has landed:
## the pane is requested before the drawer counts as open).
func _sync_sections() -> void:
	if hud == null:
		return
	var shown := level_edit_panel.open_pane_id()
	hud.set_picked(hud.time_pebble, shown == &"sun")
	hud.pick_section(shown)


## The Events pebble (the GM's): its card rises from it (HUD's events_card), the pane made and
## handed to the brushes on the first open (the Events do not share the Visuals' drawer).
func _on_events_pressed() -> void:
	var card := hud.events_card
	if not card.visible:
		_close_other_cards(&"events")
	if not card.visible and hud.events_body.get_child_count() == 0 and play_events != null:
		var pane := EventsPane.new()
		pane.name = "EventsPane"
		hud.events_body.add_child(pane)
		play_events.attach_pane(pane)
	card.visible = not card.visible
	_sync_picked()
	# Opened from the keyboard (the pebble holds focus): focus goes on into the card, to the first
	# tile that can act (a disabled Drop bridge takes none).
	if card.visible and hud.events_pebble.has_focus():
		var opened := hud.events_body.get_child(0) as EventsPane
		if opened != null:
			opened.focus_first.call_deferred()


## The Visuals went away: their rail goes with them (only the time pebble brings them back).
func _on_visuals_closed() -> void:
	level_edit_panel.conceal()
	_sync_picked()


func _on_tokens_pressed() -> void:
	_browser.set_open(not _browser.visible)


func _on_initiative_pressed() -> void:
	hud.initiative_bar.visible = not hud.initiative_bar.visible
	var vtt := _game_vtt_hud()
	if vtt != null:
		vtt.refresh_ui()
	_sync_picked()


func _on_initiative_closed() -> void:
	hud.initiative_bar.visible = false
	_sync_picked()


func _on_dice_pressed() -> void:
	var card := hud.dice_card
	if not card.visible:
		_close_other_cards(&"dice")
	if _dice_pane == null:
		_dice_pane = VttDicePane.new()
		hud.dice_body.add_child(_dice_pane)
		var vtt := _game_vtt_hud()
		if vtt != null:
			vtt.attach_dice_pane(_dice_pane)
	card.visible = not card.visible
	_sync_picked()


func _game_vtt_hud() -> VttHudController:
	if not _level_play_controller:
		return null
	var game_map := _level_play_controller.get_game_map()
	return game_map.vtt_hud if game_map else null


func _on_measure_pressed() -> void:
	var tool := _game_measure_tool()
	if tool != null:
		tool.toggle()


func _on_los_pressed() -> void:
	var los := _game_los_preview()
	if los != null:
		los.toggle()


func _on_fow_pressed() -> void:
	var card := hud.fow_card
	if not card.visible:
		_close_other_cards(&"fow")
	if _fow_pane == null:
		_fow_pane = FowPane.new()
		hud.fow_body.add_child(_fow_pane)
		_connect_fow_pane(_fow_pane)
	_sync_fow_pane()
	card.visible = not card.visible
	_sync_picked()


func _on_pins_pressed() -> void:
	var card := hud.pins_card
	if not card.visible:
		_close_other_cards(&"pins")
	if _pins_pane == null:
		_pins_pane = MapPinsPane.new()
		hud.pins_body.add_child(_pins_pane)
		_connect_pins_pane(_pins_pane)
	_sync_pins_pane()
	card.visible = not card.visible
	_sync_picked()


func _connect_pins_pane(pane: MapPinsPane) -> void:
	pane.drop_mode_toggled.connect(
		func(on: bool) -> void:
			var ctrl := _game_map_pins_controller()
			if ctrl != null:
				ctrl.set_placing_mode(on)
	)
	pane.draft_changed.connect(
		func(title: String, body: String, category: String, number: int, gm_only: bool) -> void:
			var ctrl := _game_map_pins_controller()
			if ctrl != null:
				ctrl.set_draft(title, body, category, number, gm_only)
	)
	pane.pin_updated.connect(
		func(pin_data: Dictionary) -> void:
			var ctrl := _game_map_pins_controller()
			if ctrl != null:
				ctrl.upsert_pin(pin_data, true)
	)
	pane.pin_focus_requested.connect(
		func(pin_id: String) -> void:
			var ctrl := _game_map_pins_controller()
			if ctrl != null:
				ctrl.select_pin(pin_id)
				for p in ctrl.get_visible_pins():
					if String(p.get("id", "")) == pin_id:
						ctrl.pin_focus_requested.emit(p["position"] as Vector3)
						break
	)
	pane.pin_delete_requested.connect(
		func(pin_id: String) -> void:
			var ctrl := _game_map_pins_controller()
			if ctrl != null:
				ctrl.remove_pin(pin_id, true)
	)
	pane.show_pins_toggled.connect(
		func(shown: bool) -> void:
			var ctrl := _game_map_pins_controller()
			if ctrl != null:
				ctrl.set_pins_visible(shown)
	)
	pane.clear_all_requested.connect(
		func() -> void:
			var ctrl := _game_map_pins_controller()
			if ctrl != null:
				ctrl.clear_pins(true)
	)


func _sync_pins_pane(_arg: Variant = null) -> void:
	if _pins_pane == null:
		return
	var ctrl := _game_map_pins_controller()
	if ctrl == null:
		return
	_pins_pane.sync_state(
		ctrl.get_visible_pins(),
		ctrl.is_placing(),
		ctrl.are_pins_visible(),
		not ctrl.is_player_perspective(),
		ctrl.get_draft()
	)


func _on_pin_edit_requested(pin: Dictionary) -> void:
	if not hud.pins_card.visible:
		_on_pins_pressed()
	if _pins_pane != null:
		_pins_pane.load_pin_for_edit(pin)


func _game_map_pins_controller() -> MapPinsController:
	if not _level_play_controller:
		return null
	var game_map := _level_play_controller.get_game_map()
	return game_map.map_pins_controller if game_map else null


func _connect_fow_pane(pane: FowPane) -> void:
	pane.fow_enabled_toggled.connect(
		func(on: bool) -> void:
			var vc := _game_visibility_controller()
			if vc != null:
				vc.set_enabled(on)
	)
	pane.preview_as_player_toggled.connect(
		func(previewing: bool) -> void:
			var vc := _game_visibility_controller()
			if vc != null:
				vc.set_preview_as_player(previewing)
	)
	pane.default_radius_changed.connect(
		func(radius_m: float) -> void:
			var vc := _game_visibility_controller()
			if vc != null:
				vc.set_default_vision_radius(radius_m)
	)
	pane.brush_mode_selected.connect(
		func(mode: int) -> void:
			var vc := _game_visibility_controller()
			if vc != null:
				vc.set_brush_mode(mode)
	)
	pane.brush_radius_changed.connect(
		func(radius_m: float) -> void:
			var vc := _game_visibility_controller()
			if vc != null:
				vc.set_brush_radius(radius_m)
	)
	pane.reveal_all_requested.connect(
		func() -> void:
			var vc := _game_visibility_controller()
			if vc != null:
				vc.reveal_all()
	)
	pane.reset_explored_requested.connect(
		func() -> void:
			var vc := _game_visibility_controller()
			if vc != null:
				vc.reset_explored()
	)


func _sync_fow_pane(_arg: Variant = null) -> void:
	if _fow_pane == null:
		return
	if _level_play_controller != null and _level_play_controller.active_level_data != null:
		var ld := _level_play_controller.active_level_data
		_fow_pane.configure_scale(ld.grid_cell_size, ld.display_unit, ld.display_unit_per_cell)
	var vc := _game_visibility_controller()
	if vc != null:
		_fow_pane.sync_state(
			vc.enabled,
			vc.preview_as_player,
			vc.default_vision_radius_m,
			vc.brush_mode,
			vc.brush_radius_m
		)


func _plates_is_gm() -> bool:
	if not NetworkManager.has_gm_access():
		return false
	var vc := _game_visibility_controller()
	return vc == null or not vc.preview_as_player


func _game_visibility_controller() -> VisibilityController:
	if not _level_play_controller:
		return null
	var game_map := _level_play_controller.get_game_map()
	return game_map.visibility_controller if game_map else null


func _game_los_preview() -> LosPreviewOverlay:
	if not _level_play_controller:
		return null
	var game_map := _level_play_controller.get_game_map()
	return game_map.los_preview if game_map else null


func _on_cutaway_pressed() -> void:
	if not _level_play_controller:
		return
	var game_map := _level_play_controller.get_game_map()
	if game_map != null:
		game_map.cutaway_view = not game_map.cutaway_view
		_sync_picked()


func _game_measure_tool() -> MeasureTool:
	if not _level_play_controller:
		return null
	var game_map := _level_play_controller.get_game_map()
	return game_map.get_measure_tool() if game_map else null


## The pebbles whose panel or tool is out read picked: the time pebble while the Visuals show a
## look pane, Events on theirs, the map name while the room is open, Tokens while the browser
## shows, Measure while the tool is out. Takes (and ignores) a signal's argument, so the drawers'
## and the tool's signals connect to it as bound methods.
func _sync_picked(_arg: Variant = null) -> void:
	if hud == null:
		return
	_sync_sections()
	_sync_sections.call_deferred()
	hud.set_picked(hud.events_pebble, hud.events_card.visible)
	var vc := _game_visibility_controller()
	hud.set_picked(hud.fow_pebble, hud.fow_card.visible or (vc != null and vc.is_brush_active()))
	hud.set_picked(hud.initiative_pebble, hud.initiative_bar.visible)
	hud.set_picked(hud.dice_pebble, hud.dice_card.visible)
	var pins := _game_map_pins_controller()
	hud.set_picked(hud.pins_pebble, hud.pins_card.visible or (pins != null and pins.is_placing()))
	hud.set_picked(hud.name_pebble, room_drawer.is_open)
	hud.fade_plates(room_drawer.is_open)
	hud.set_picked(hud.tokens_pebble, _browser.visible)
	var tool := _game_measure_tool()
	hud.set_picked(hud.measure_pebble, tool != null and tool.is_active())
	var los := _game_los_preview()
	hud.set_picked(hud.los_pebble, los != null and los.is_active())
	var game_map := _level_play_controller.get_game_map() if _level_play_controller else null
	hud.set_picked(hud.cutaway_pebble, game_map != null and game_map.cutaway_view)


## The HUD shows while a map is on the table; its words follow the map and the role.
func _update_hud() -> void:
	if hud == null:
		return
	var has_level: bool = (
		_level_play_controller != null and _level_play_controller.has_active_level()
	)
	hud.visible = has_level
	if not has_level:
		return
	var is_gm := NetworkManager.has_gm_access()
	hud.set_gm(is_gm)
	var level: LevelData = _level_play_controller.active_level_data
	var room_tip := (
		PlayWords.say(&"room_tip") if NetworkManager.is_networked() else PlayWords.say(&"solo_tip")
	)
	hud.set_map_name(level.level_name, room_tip)
	_update_time_words()
	hud.plates.request_refresh()
	var tool := _game_measure_tool()
	if tool != _measure_tool:
		_measure_tool = tool
		var fresh := tool != null and tool.has_signal(&"toggled")
		if fresh and not tool.is_connected(&"toggled", _sync_picked):
			tool.connect(&"toggled", _sync_picked)
	var los := _game_los_preview()
	if los != _los_preview:
		_disconnect_los_signals()
		_los_preview = los
		if los != null and not los.toggled.is_connected(_sync_picked):
			los.toggled.connect(_sync_picked)
	var vc := _game_visibility_controller()
	if vc != _visibility_controller:
		_disconnect_visibility_signals()
		_visibility_controller = vc
		if vc != null:
			if not vc.enabled_changed.is_connected(_sync_fow_pane):
				vc.enabled_changed.connect(_sync_fow_pane)
			if not vc.preview_as_player_changed.is_connected(_on_fow_preview_changed):
				vc.preview_as_player_changed.connect(_on_fow_preview_changed)
			if not vc.default_vision_radius_changed.is_connected(_sync_fow_pane):
				vc.default_vision_radius_changed.connect(_sync_fow_pane)
			if not vc.brush_mode_changed.is_connected(_sync_fow_pane):
				vc.brush_mode_changed.connect(_sync_fow_pane)
			if not vc.brush_toggled.is_connected(_sync_picked):
				vc.brush_toggled.connect(_sync_picked)
	var vtt := _game_vtt_hud()
	if vtt != _vtt_hud:
		_disconnect_vtt_signals()
		_vtt_hud = vtt
		if vtt != null:
			vtt.attach_initiative_bar(hud.initiative_bar)
			if _dice_pane != null:
				vtt.attach_dice_pane(_dice_pane)
			if not vtt.focus_token_requested.is_connected(_on_roster_token_chosen):
				vtt.focus_token_requested.connect(_on_roster_token_chosen)
	elif vtt != null:
		vtt.refresh_ui()
	var pins := _game_map_pins_controller()
	if pins != _map_pins_controller:
		_disconnect_map_pins_signals()
		_map_pins_controller = pins
		if pins != null:
			if not pins.pins_changed.is_connected(_sync_pins_pane):
				pins.pins_changed.connect(_sync_pins_pane)
			if not pins.placing_toggled.is_connected(_on_pins_placing_changed):
				pins.placing_toggled.connect(_on_pins_placing_changed)
			if not pins.pin_edit_requested.is_connected(_on_pin_edit_requested):
				pins.pin_edit_requested.connect(_on_pin_edit_requested)
	_sync_fow_pane()
	_sync_pins_pane()
	_sync_picked()


func _disconnect_map_pins_signals() -> void:
	if is_instance_valid(_map_pins_controller):
		for pair: Array in [
			[_map_pins_controller.pins_changed, _sync_pins_pane],
			[_map_pins_controller.placing_toggled, _on_pins_placing_changed],
			[_map_pins_controller.pin_edit_requested, _on_pin_edit_requested],
		]:
			var sig := pair[0] as Signal
			var cb := pair[1] as Callable
			if sig.is_connected(cb):
				sig.disconnect(cb)
	_map_pins_controller = null


func _on_pins_placing_changed(_active: bool) -> void:
	_sync_pins_pane()
	_sync_picked()


func _disconnect_vtt_signals() -> void:
	if is_instance_valid(_vtt_hud):
		if _vtt_hud.focus_token_requested.is_connected(_on_roster_token_chosen):
			_vtt_hud.focus_token_requested.disconnect(_on_roster_token_chosen)
	_vtt_hud = null


func _disconnect_los_signals() -> void:
	if is_instance_valid(_los_preview):
		if _los_preview.toggled.is_connected(_sync_picked):
			_los_preview.toggled.disconnect(_sync_picked)
	_los_preview = null


func _disconnect_visibility_signals() -> void:
	if is_instance_valid(_visibility_controller):
		for pair: Array in [
			[_visibility_controller.enabled_changed, _sync_fow_pane],
			[_visibility_controller.preview_as_player_changed, _on_fow_preview_changed],
			[_visibility_controller.default_vision_radius_changed, _sync_fow_pane],
			[_visibility_controller.brush_mode_changed, _sync_fow_pane],
			[_visibility_controller.brush_toggled, _sync_picked],
		]:
			var sig := pair[0] as Signal
			var cb := pair[1] as Callable
			if sig.is_connected(cb):
				sig.disconnect(cb)
	_visibility_controller = null


func _on_fow_preview_changed(_previewing: bool) -> void:
	_sync_fow_pane()
	_sync_pins_pane()
	_refresh_plates()


## The time pebble's words from the map's sun and weather; a player's says who set it. A map whose
## light ignores the clock (LevelEnvironmentManager.has_clock: an enclosed map, or a painted mood
## that holds its light still, as the editing light) has no time of day: the pebble is hidden.
## The environment manager's painted_look_changed calls this again, so a preset picked in the Sky
## pane or the Settings look row hides or shows the pebble in the same session.
func _update_time_words() -> void:
	if hud == null or not _level_play_controller or not _level_play_controller.has_active_level():
		return
	var level: LevelData = _level_play_controller.active_level_data
	var manager := _level_play_controller.get_environment_manager()
	var shown := not RenderStyle.is_enclosed_look(level.look)
	if manager != null:
		if not manager.painted_look_changed.is_connected(_on_painted_look_changed):
			manager.painted_look_changed.connect(_on_painted_look_changed)
		shown = manager.has_clock(level.look)
	hud.set_time_shown(shown)
	# An enclosed map has no sky and no weather to set (MapOffer): their pebbles go with the time.
	var offer := MapOffer.of_look(level.look)
	for item: Dictionary in LevelEditPanel.RAIL_ITEMS:
		hud.set_section_shown(item.id, offer.shows_section(item.id))
	var sun: SunSettings = level.visual_settings.sun
	var weather: WeatherSettings = level.weather
	var words := PlayWords.time_words(
		sun.time_of_day,
		weather.rain_intensity,
		weather.snow_intensity,
		weather.fog_intensity,
		weather.wind_intensity
	)
	var is_gm := NetworkManager.has_gm_access()
	var tip := PlayWords.say(&"time_tip")
	if not is_gm:
		var gm := _gm_name()
		tip = PlayWords.fmt(&"set_by", [gm]) if gm != "" else PlayWords.say(&"set_by_host")
	hud.set_time(words, is_gm, tip)


func _on_painted_look_changed(_state: Dictionary) -> void:
	_update_time_words()


func _gm_name() -> String:
	if NetworkManager.session == null:
		return ""
	return RoomModel.gm_name(RoomModel.players(NetworkManager.session.summary(), ""))


## A plate's token row was pressed: the camera centers on the token and its glow pulses so the
## eye finds it among the others (a second press pulses it again).
func _on_roster_token_chosen(token: BoardToken) -> void:
	if not is_instance_valid(token) or not _level_play_controller:
		return
	var game_map := _level_play_controller.get_game_map()
	if game_map:
		game_map.focus_camera_on(token.global_position)
	token.add_highlight()
	# Bound to the token, so the connection goes if the token does.
	get_tree().create_timer(PULSE_S).timeout.connect(token.remove_highlight)


func _on_roster_menu_requested(token: BoardToken, at: Vector2) -> void:
	if not is_instance_valid(token) or not _level_play_controller:
		return
	var game_map := _level_play_controller.get_game_map()
	if game_map:
		game_map._on_token_context_menu_requested(token, at)


func _exit_tree() -> void:
	_disconnect_los_signals()
	_disconnect_visibility_signals()
	_disconnect_vtt_signals()
	_disconnect_map_pins_signals()
	if is_instance_valid(_cutaway_map):
		if _cutaway_map.cutaway_view_changed.is_connected(_sync_picked):
			_cutaway_map.cutaway_view_changed.disconnect(_sync_picked)
		if _cutaway_map.pins_panel_toggle_requested.is_connected(_on_pins_pressed):
			_cutaway_map.pins_panel_toggle_requested.disconnect(_on_pins_pressed)
	_cutaway_map = null
	if NetworkManager.connection_state_changed.is_connected(_on_connection_state_changed):
		NetworkManager.connection_state_changed.disconnect(_on_connection_state_changed)
	if InputProfile.profile_changed.is_connected(_on_input_profile_changed):
		InputProfile.profile_changed.disconnect(_on_input_profile_changed)
	for pair in _plate_signals():
		var sig := pair[0] as Signal
		if sig.is_connected(pair[1] as Callable):
			sig.disconnect(pair[1] as Callable)
	UIManager.clear_hints()
	# The camera that was at the street goes with the map; the next one starts in the orbit view.
	UIManager.set_street_hints(false)


func _on_input_profile_changed(_new_profile: InputProfile.Profile) -> void:
	_set_default_hints()


## Setup with a reference to the level play controller
func setup(level_play_controller: LevelPlayController) -> void:
	_level_play_controller = level_play_controller

	# Connect to level state changes to update UI
	_level_play_controller.level_loaded.connect(_on_level_loaded)
	_level_play_controller.level_cleared.connect(_on_level_cleared)
	_level_play_controller.token_added.connect(_on_token_added)
	if is_instance_valid(_cutaway_map):
		if _cutaway_map.cutaway_view_changed.is_connected(_sync_picked):
			_cutaway_map.cutaway_view_changed.disconnect(_sync_picked)
		if _cutaway_map.pins_panel_toggle_requested.is_connected(_on_pins_pressed):
			_cutaway_map.pins_panel_toggle_requested.disconnect(_on_pins_pressed)
	_cutaway_map = _level_play_controller.get_game_map()
	if is_instance_valid(_cutaway_map):
		if not _cutaway_map.cutaway_view_changed.is_connected(_sync_picked):
			_cutaway_map.cutaway_view_changed.connect(_sync_picked)
		if not _cutaway_map.pins_panel_toggle_requested.is_connected(_on_pins_pressed):
			_cutaway_map.pins_panel_toggle_requested.connect(_on_pins_pressed)

	# Show default gameplay input hints
	_set_default_hints()
	InputProfile.profile_changed.connect(_on_input_profile_changed)

	# The Events pane's brushes; its rail item stays tinted while one is out.
	if level_edit_panel and play_events == null:
		play_events = PlayEvents.new()
		play_events.name = "PlayEvents"
		add_child(play_events)
		# The pane is made on the drawer's first show of it, and wired then.
		play_events.setup(level_play_controller)
		if level_edit_panel.is_pane_built(LevelEditPanel.EVENTS_ID):
			play_events.attach_pane(level_edit_panel.events_pane)
		level_edit_panel.events_pane_built.connect(play_events.attach_pane)
		# The board is the GM's while they work: the first press sends the drawer aside (its
		# look changes stay, as on any close; the rail item opens it again).
		play_events.stroke_started.connect(
			func() -> void:
				if level_edit_panel.is_open:
					level_edit_panel.close()
		)

	# Update UI state
	_update_edit_mode_drawer()
	_update_room_drawer()
	_update_hud()


# --- Network State Handling ---


func _on_connection_state_changed(
	_old_state: NetworkManager.ConnectionState,
	_new_state: NetworkManager.ConnectionState,
) -> void:
	_update_edit_mode_drawer()
	_update_room_drawer()
	_update_hud()


# --- Save Functionality ---


func _save_level() -> void:
	# Only GM can save
	if NetworkManager.is_restricted_client():
		push_warning("GameplayMenuController: Only GM can save level")
		return

	if not _level_play_controller:
		return
	var path := _level_play_controller.save_level_with_thumbnail()
	if path != "":
		UIManager.show_success("Map saved")
	else:
		UIManager.show_error(SAVE_ERROR)


## The room panel's Save map (the GM's, in the room opened from the map name pebble): it saves
## once the table has a token.
func _update_save_level_button_visibility() -> void:
	var can_save := (
		not NetworkManager.is_restricted_client()
		and _level_play_controller != null
		and _level_play_controller.has_active_level()
	)
	room_drawer.show_save(can_save, can_save and _level_play_controller.get_token_count() > 0)


# --- Level State Handling ---


func _on_level_loaded(_level_data: LevelData) -> void:
	_update_save_level_button_visibility()
	_update_edit_mode_drawer()
	_update_room_drawer()
	_update_hud()


func _on_level_cleared() -> void:
	_update_save_level_button_visibility()
	_update_edit_mode_drawer()
	_update_room_drawer()
	_update_hud()
	_sync_picked()
	if hud != null:
		hud.fow_card.visible = false
		hud.dice_card.visible = false
		hud.initiative_bar.visible = false
		hud.pins_card.visible = false
	# The browser closes with the map.
	if _browser.visible:
		_browser.set_open(false)
	# Close the edit drawer if open. The unsaved edits belonged to the level that
	# just went away, so there is nothing left to prompt about.
	if level_edit_panel:
		level_edit_panel.mark_clean()
		if level_edit_panel.is_open:
			level_edit_panel.close()


# --- Asset Selection Handling ---


func _on_asset_selected(pack_id: String, asset_id: String, variant_id: String) -> void:
	print("GameplayMenuController: _on_asset_selected %s/%s/%s" % [pack_id, asset_id, variant_id])
	if NetworkManager.is_restricted_client():
		UIManager.show_error("Only the GM can add tokens")
		return

	if not _level_play_controller:
		UIManager.show_error(NO_MAP_ERROR)
		return

	var spawn_pos := _get_spawn_position()
	var token = _level_play_controller.spawn_asset(pack_id, asset_id, variant_id, spawn_pos, true)
	if not token:
		UIManager.show_error(
			"Could not add that token: its model may still be downloading. Try again in a moment."
		)


## "Make an avatar" in the browser's Avatar tab: opens the MPFB2 character creator over
## the board; the confirmed recipe spawns as an avatar token where an asset would
## (_on_avatar_created).
func _on_avatar_build_requested() -> void:
	if NetworkManager.is_restricted_client():
		UIManager.show_error("Only the GM can add tokens")
		return
	if not _level_play_controller:
		UIManager.show_error(NO_MAP_ERROR)
		return
	var creator_script: Variant = load(MPFB2_CREATOR_PATH)
	var builder: Node = creator_script.open_for_new(get_tree().root)
	builder.create_confirmed.connect(_on_avatar_created.bind(builder))


## A saved avatar picked in the Avatar tab (AvatarLibrary entry): placed in one click where
## an asset would land, remembering which library avatar it is. Returns the token.
func place_library_avatar(entry: Dictionary) -> BoardToken:
	if not _can_add_avatar():
		return null
	return place_library_avatar_at(_get_spawn_position(), entry)


## Saved avatar `entry` placed at `spawn_pos` (already PLACE_CLEARANCE above the surface),
## settling, recorded for undo and synced as a click places it. The drop of a drag-place.
func place_library_avatar_at(spawn_pos: Vector3, entry: Dictionary) -> BoardToken:
	if not _can_add_avatar():
		return null
	return _spawn_avatar(entry.get("recipe", {}), String(entry.get("name", "")), entry, spawn_pos)


## A saved avatar dragged out of the Avatar tab: the drag-place ghost carries its card's
## picture and the drop places it there (place_library_avatar_at).
func _on_library_avatar_drag_started(entry: Dictionary, icon: Texture2D) -> void:
	if NetworkManager.is_restricted_client() or not _level_play_controller:
		return
	avatar_drag_place_started.emit(icon, place_library_avatar_at.bind(entry))


func _can_add_avatar() -> bool:
	if NetworkManager.is_restricted_client():
		UIManager.show_error("Only the GM can add tokens")
		return false
	if not _level_play_controller:
		UIManager.show_error(NO_MAP_ERROR)
		return false
	return true


## The builder's new avatar: spawned and recorded so Ctrl+Z removes it again, as a
## duplicate is; tagged with the library entry the builder saved it as, if it did.
func _on_avatar_created(recipe: Dictionary, token_name: String, builder: Node) -> void:
	if not _level_play_controller:
		return
	var entry: Dictionary = {}
	if is_instance_valid(builder) and builder.get("saved_entry") is Dictionary:
		entry = builder.get("saved_entry") as Dictionary
	_spawn_avatar(recipe, token_name, entry, _get_spawn_position())


func _spawn_avatar(
	recipe: Dictionary, token_name: String, entry: Dictionary, spawn_pos: Vector3
) -> BoardToken:
	var token := _level_play_controller.spawn_avatar(recipe, token_name, spawn_pos, true)
	if not token:
		UIManager.show_error("Failed to add the avatar")
		return null
	if not entry.is_empty():
		token.set_meta(AvatarBuilder.LIBRARY_META, String(entry.get("id", "")))
	var game_map := _level_play_controller.get_game_map()
	var history := game_map.get_action_history() if game_map else null
	if history and NetworkManager.has_gm_access():
		history.record_token_spawn(token.network_id, token.token_name)
	return token


## Where a token added from the browser appears: the camera's ground point, with its height
## re-resolved on the real surface.
func _get_spawn_position() -> Vector3:
	# Spawn at camera ground position instead of world origin. That position is
	# a Y=0 plane intersection, so re-resolve the real surface height straight
	# down at its X/Z (same snap-then-resolve order drag-place uses) and spawn
	# with settle := true so the token lands on terrain instead of hovering.
	var spawn_pos := _get_camera_ground_position()
	var game_map := _level_play_controller.get_game_map()
	if game_map and game_map.world_viewport:
		# world_viewport.find_world_3d(), not this node's get_world_3d(): it reads
		# the world tokens actually live in. The world_3d property would be null
		# here because the SubViewport does not own its world (own_world_3d).
		var resolved := DragPlaceController.raycast_terrain_down(
			game_map.world_viewport.find_world_3d().direct_space_state, spawn_pos
		)
		if resolved != Vector3.INF:
			spawn_pos = resolved + Vector3(0, DragPlaceController.PLACE_CLEARANCE, 0)
	return spawn_pos


func _on_asset_drag_started(
	pack_id: String, asset_id: String, variant_id: String, icon: Texture2D
) -> void:
	if NetworkManager.is_restricted_client():
		return
	drag_place_started.emit(pack_id, asset_id, variant_id, icon)


## Get the world position where the camera center intersects the Y=0 ground plane.
## Uses math-only plane intersection (no physics query).
func _get_camera_ground_position() -> Vector3:
	if not _level_play_controller:
		return Vector3.ZERO
	var game_map := _level_play_controller.get_game_map()
	if not game_map or not game_map.camera_node or not game_map.world_viewport:
		return Vector3.ZERO

	# At the eye the center ray meets the ground at the horizon or never: land ahead of the eye.
	var eye: Variant = ViewGround.eye_center(game_map)
	if eye != null:
		return _snapped_if_enabled(game_map, eye)

	var viewport_center := WorldView.canvas_size(game_map.world_viewport) / 2.0
	var origin := game_map.camera_node.project_ray_origin(viewport_center)
	var direction := game_map.camera_node.project_ray_normal(viewport_center)

	# Intersect ray with Y=0 plane
	if abs(direction.y) < 0.0001:
		# Ray is parallel to ground -- fallback to camera holder XZ
		return Vector3(
			game_map.cameraholder_node.global_position.x,
			0,
			game_map.cameraholder_node.global_position.z,
		)
	var t := -origin.y / direction.y
	if t < 0:
		# Ray points away from ground -- fallback
		return Vector3(
			game_map.cameraholder_node.global_position.x,
			0,
			game_map.cameraholder_node.global_position.z,
		)
	return _snapped_if_enabled(game_map, origin + direction * t)


## `ground_pos` snapped to the grid when grid snap is on.
func _snapped_if_enabled(game_map: GameMap, ground_pos: Vector3) -> Vector3:
	if game_map.drag_and_drop_node and game_map.drag_and_drop_node.grid_snap_enabled:
		return (
			ScaleUtils
			. snap_to_grid(
				ground_pos,
				game_map.drag_and_drop_node.grid_cell_size,
				game_map.drag_and_drop_node.grid_origin,
			)
		)
	return ground_pos


func _on_token_added(_token: BoardToken) -> void:
	# Save map waits for the first token; the plates read the table again.
	_update_save_level_button_visibility()
	hud.plates.request_refresh()


# ============================================================================
# Edit Mode (Drawer)
# ============================================================================


## The Visuals drawer is the GM's (local play, or the host): it waits off the edge, its rail too,
## until the time pebble or the Events pebble opens it (there is no belt of drawer tabs).
func _update_edit_mode_drawer() -> void:
	if not level_edit_panel:
		return
	var has_level = _level_play_controller and _level_play_controller.has_active_level()
	var can_edit = has_level and NetworkManager.has_gm_access()
	if can_edit:
		level_edit_panel.visible = true
	else:
		level_edit_panel.conceal()
		# No brush outlives the GM's drawer (GM access lost, or the map gone).
		if play_events:
			play_events.put_away()


## Called when the drawer tab is clicked and the drawer opens.
## Snapshot current values so the Cancel button can revert to them.
func _on_edit_drawer_opened() -> void:
	_enter_edit_mode()


## Called when the drawer finishes closing (via tab or programmatically).
## Changes are kept — the user can Cancel to revert, or Save to persist to disk.
## Also deactivates the sun gizmo so it cannot outlive the drawer.
func _on_edit_drawer_closed() -> void:
	_deactivate_sun_gizmo()


## The gizmo is an aiming mode, not a setting: it must not outlive the drawer
## closing or survive a Save that ends the editing pass.
func _deactivate_sun_gizmo() -> void:
	var gizmo := _get_sun_gizmo()
	if gizmo and gizmo.is_active():
		gizmo.deactivate()


## Snapshot current level values and initialize the edit panel.
func _enter_edit_mode() -> void:
	if not _level_play_controller or not _level_play_controller.has_active_level():
		return

	var level_data = _level_play_controller.active_level_data

	# Snapshot original values for cancel/revert, but never over a snapshot that
	# still has unsaved edits standing against it. The tab vetoes a dirty
	# close, so this guards the routes that bypass the prompt: conceal() when GM
	# access is lost mid-edit (the drawer hides without reverting), and any
	# programmatic reopen while dirty. In both cases Cancel must still return to
	# the state the level had before the first of those edits.
	if not level_edit_panel.is_dirty():
		_original_state = LevelVisualState.from_level_data(level_data)

	# Initialize the edit panel with current values
	var map_defaults = _level_play_controller.get_map_environment_config()
	var has_map_sky = _level_play_controller.get_map_sky_resource() != null
	level_edit_panel.initialize(level_data, map_defaults, has_map_sky)


## Revert all live changes to the snapshot taken when the drawer opened.
func _revert_edit_mode_values() -> void:
	if not _level_play_controller or not _level_play_controller.has_active_level():
		return
	var level_data: LevelData = _level_play_controller.active_level_data
	# Level data first: update_measure_tool_scale() below re-reads the grid fields
	# from it; apply_visual_state() itself takes the state object.
	_original_state.apply_to_level_data(level_data)
	_level_play_controller.apply_visual_state(_original_state)
	# apply_visual_state() does not touch the grid fields. The measure tool, snap
	# and overlay read them at configure time, so they must be re-applied
	# explicitly here.
	_level_play_controller.update_measure_tool_scale()
	# A pending partial batch must not land after this full snapshot.
	_visual_broadcast.drop()
	if NetworkManager.is_networked() and NetworkManager.is_host():
		NetworkManager.game_sync.broadcast_visual_settings(_original_state.to_broadcast_dict())


# --- Edit Panel Signal Handlers ---


## Real-time scale config change from the edit panel.
## Keeps level_data in sync so changes survive drawer close/reopen.
## Also updates the measure tool so distance readouts reflect the new units.
func _on_edit_scale_config_changed(
	grid_cell_size: float, display_unit: String, display_unit_per_cell: float
) -> void:
	if _level_play_controller and _level_play_controller.active_level_data:
		var ld = _level_play_controller.active_level_data
		ld.grid_cell_size = grid_cell_size
		ld.display_unit = display_unit
		ld.display_unit_per_cell = display_unit_per_cell
		_level_play_controller.update_measure_tool_scale()


## Real-time light intensity change from the edit panel
func _on_edit_intensity_changed(new_scale: float) -> void:
	if _level_play_controller:
		_level_play_controller.apply_light_intensity_scale(new_scale)
	# Broadcast to clients so they see the same intensity
	if NetworkManager.is_networked() and NetworkManager.is_host():
		_visual_broadcast.queue({"light_intensity": new_scale})


## Real-time environment change from the edit panel
func _on_edit_environment_changed(preset: String, overrides: Dictionary) -> void:
	if _level_play_controller:
		_level_play_controller.apply_environment_settings(preset, overrides)
		# Keep level_data in sync so changes survive drawer close/reopen
		if _level_play_controller.active_level_data:
			_level_play_controller.active_level_data.environment_preset = preset
			_level_play_controller.active_level_data.environment_overrides = overrides.duplicate()
	# Broadcast to clients so they see the same environment
	if NetworkManager.is_networked() and NetworkManager.is_host():
		_visual_broadcast.queue({"environment_preset": preset, "environment_overrides": overrides})


## Real-time look/season change from the Atmosphere pane
func _on_edit_look_changed(look: Dictionary) -> void:
	var clean := RenderStyle.sanitize_look(look)
	if _level_play_controller:
		if _level_play_controller.active_level_data:
			_level_play_controller.active_level_data.look = clean
		_level_play_controller.apply_look(clean)
	_update_time_words()
	if NetworkManager.is_networked() and NetworkManager.is_host():
		_visual_broadcast.queue({"look": clean})


## Atomic Tone preset + Season look update from the Atmosphere pane (single repaint + broadcast).
func _on_edit_atmosphere_changed(preset: String, overrides: Dictionary, look: Dictionary) -> void:
	var clean := RenderStyle.sanitize_look(look)
	if _level_play_controller:
		if _level_play_controller.active_level_data:
			_level_play_controller.active_level_data.environment_preset = preset
			_level_play_controller.active_level_data.environment_overrides = overrides.duplicate()
			_level_play_controller.active_level_data.look = clean
		_level_play_controller.apply_environment_and_look(preset, overrides, clean)
	_update_time_words()
	if NetworkManager.is_networked() and NetworkManager.is_host():
		(
			_visual_broadcast
			. queue(
				{
					"environment_preset": preset,
					"environment_overrides": overrides,
					"look": clean,
				}
			)
		)


## Real-time lo-fi shader change from the edit panel
func _on_edit_lofi_changed(overrides: Dictionary) -> void:
	if _level_play_controller:
		var game_map = _level_play_controller.get_game_map()
		if game_map:
			game_map.apply_lofi_overrides(overrides)
		# Keep level_data in sync so changes survive drawer close/reopen
		if _level_play_controller.active_level_data:
			_level_play_controller.active_level_data.lofi = LofiSettings.from_dict(overrides)
	# Broadcast to clients so they see the same lo-fi settings
	if NetworkManager.is_networked() and NetworkManager.is_host():
		_visual_broadcast.queue({"lofi_overrides": overrides})


## Real-time weather change from the edit panel
func _on_edit_weather_changed(overrides: Dictionary) -> void:
	if _level_play_controller:
		var game_map = _level_play_controller.get_game_map()
		if game_map and _level_play_controller.active_level_data:
			game_map.apply_weather_overrides(
				overrides, _level_play_controller.active_level_data.look
			)
		if _level_play_controller.active_level_data:
			_level_play_controller.active_level_data.weather = WeatherSettings.from_dict(overrides)
	_update_time_words()
	if NetworkManager.is_networked() and NetworkManager.is_host():
		_visual_broadcast.queue({"weather_overrides": overrides})


## Real-time foliage sway change from the edit panel
func _on_edit_foliage_changed(overrides: Dictionary) -> void:
	if _level_play_controller:
		_level_play_controller.apply_foliage_overrides(overrides)
		if _level_play_controller.active_level_data:
			_level_play_controller.active_level_data.foliage = FoliageSettings.from_dict(overrides)
	if NetworkManager.is_networked() and NetworkManager.is_host():
		_visual_broadcast.queue({"foliage_overrides": overrides})


## Real-time sun change from the edit panel
func _on_edit_sun_changed(settings: SunSettings) -> void:
	if _level_play_controller:
		_level_play_controller.apply_sun_settings(settings)
		var level_data = _level_play_controller.active_level_data
		if level_data:
			level_data.visual_settings.sun = settings.copy_settings()
	_update_time_words()
	if NetworkManager.is_networked() and NetworkManager.is_host():
		_visual_broadcast.queue({"sun_settings": settings.to_dict()})


## Toggle the sun-aiming gizmo, and keep the panel's numeric fields and toggle
## button in step with it. The gizmo is created per level load, so it is looked
## up on demand rather than cached.
func _on_edit_aim_sun_toggled(active: bool) -> void:
	var gizmo := _get_sun_gizmo()
	if not gizmo:
		return
	if active:
		var sun: SunSettings = _level_play_controller.active_level_data.visual_settings.sun
		gizmo.set_direction(sun.azimuth_degrees, sun.elevation_degrees)
		if not gizmo.direction_changed.is_connected(_on_sun_gizmo_direction_changed):
			gizmo.direction_changed.connect(_on_sun_gizmo_direction_changed)
			gizmo.toggled.connect(_on_sun_gizmo_toggled_externally)
	if gizmo.is_active() != active:
		gizmo.toggle()


func _on_sun_gizmo_direction_changed(azimuth_degrees: float, elevation_degrees: float) -> void:
	if level_edit_panel:
		level_edit_panel.set_sun_direction_from_gizmo(azimuth_degrees, elevation_degrees)


## The gizmo can deactivate without the panel asking (RMB, or the measure tool
## taking over), so mirror its state back onto the toggle button.
func _on_sun_gizmo_toggled_externally(active: bool) -> void:
	if level_edit_panel:
		level_edit_panel.set_aim_sun_pressed(active)


func _get_sun_gizmo() -> SunGizmoTool:
	if not _level_play_controller or not _level_play_controller.has_active_level():
		return null
	var game_map = _level_play_controller.get_game_map()
	return game_map.get_sun_gizmo() if game_map else null


## Real-time water change from the edit panel
func _on_edit_water_changed(overrides: Dictionary) -> void:
	if _level_play_controller:
		_level_play_controller.apply_water_settings(overrides)
		var level_data: LevelData = _level_play_controller.active_level_data
		if level_data:
			level_data.water = WaterSettings.from_dict(overrides)
			level_data.water_style = level_data.water.matching_look()
	if NetworkManager.is_networked() and NetworkManager.is_host():
		_visual_broadcast.queue({"water_overrides": overrides})


## Save all edited values to level data and persist to disk
func _on_edit_save_requested(state: LevelVisualState) -> void:
	if not _level_play_controller or not _level_play_controller.has_active_level():
		return

	var level_data: LevelData = _level_play_controller.active_level_data
	state.apply_to_level_data(level_data)

	# Re-broadcast the saved values so the host's late-joiner snapshot
	# (_current_level_dict) is guaranteed to reflect what was just saved, even
	# if this save wasn't preceded by a live-edit broadcast for every field.
	# A pending partial batch must not land after this full snapshot.
	_visual_broadcast.drop()
	if NetworkManager.is_networked() and NetworkManager.is_host():
		NetworkManager.game_sync.broadcast_visual_settings(state.to_broadcast_dict())

	# Save to disk — use folder format when the level came from a folder
	var thumbnail := _level_play_controller.capture_thumbnail() if _level_play_controller else null
	var save_path := LevelManager.save_level_in_place(level_data)
	if save_path != "":
		if thumbnail:
			LevelManager.save_thumbnail(level_data, thumbnail)
		UIManager.show_success("Map's look saved")

		# The drawer does not close on Save, so the revert snapshot has to
		# advance with it -- otherwise a later Cancel would undo work already
		# written to disk.
		_original_state = state.copy()

		# The drawer stays open after a save so tuning can continue; only the
		# unsaved-changes flag is cleared. Save still ends the editing pass,
		# though, so the aiming gizmo goes away exactly as it would on a close.
		level_edit_panel.mark_clean()
	else:
		UIManager.show_error(
			"Could not save the map's look: its file was not written. Your changes are kept here."
		)
		# The disk write failed: the panel stays dirty and the revert snapshot
		# is left untouched so Cancel still reverts to the last known-good state.

	_deactivate_sun_gizmo()


## Cancel editing: revert to the snapshot taken when the drawer was opened
func _on_edit_cancel_requested() -> void:
	_revert_edit_mode_values()
	level_edit_panel.mark_clean()
	level_edit_panel.close()


# --- Player List ---


## The room panel opens from the map name pebble while a map is out (its session part only in a
## session; its own update_visibility).
func _update_room_drawer() -> void:
	if room_drawer:
		room_drawer.available = (
			_level_play_controller != null and _level_play_controller.has_active_level()
		)
		room_drawer.update_visibility()


## Clear the current level (exposed for external use)
func clear_level() -> void:
	if _level_play_controller:
		_level_play_controller.clear_level()
	_update_save_level_button_visibility()


## Play's base hint row: the camera's keys for the view the camera is in (CameraRig.play_hints,
## key caps with one-word captions). The bar rests above the HUD's bottom pebbles (PlayHud's
## floors), fades after InputHints.IDLE_S, and a tool's own hints lead it while the tool is out.
func _set_default_hints() -> void:
	UIManager.set_hints(CameraRig.play_hints(UIManager.is_street_hints()))
