class_name LevelEditPanel
extends DrawerContainer

## The play screen's Visuals card for real-time visual tuning. Seven sections (sun, sky, color,
## weather, water, film, world) show one at a time in a PaneStack, each opened by its own pebble
## on the play HUD (the time pebble for Sun; board item 112, "C"), so the card holds one section
## and no navigation: its rail is built for the selection only and never shown (rail_hidden). The
## card hangs under the pebble that opened it (hang_at). Under the section, the Show values check,
## then the foot (Revert look, Save look). Each pane owns the
## fields it edits (see LevelEditPane); the Sky and Color panes share an
## EnvironmentEditModel. The panel relays pane signals under the names
## GameplayMenuController has always listened to, tracks dirty state per pane
## (rail badges) and as a whole, and owns the discard-changes prompt.
##
## The foot shows only while the look has a change standing (docs/UI_TASTE.md C5: the one
## fill is for an action that can happen): with nothing to save there is nothing to revert
## either, so a clean drawer is panes alone and the first change brings Save look in as the
## drawer's one Primary with Revert look quiet beside it. Saving or reverting takes the foot
## away again (mark_clean).
##
## The rail's last item is the GM's Events pane (EventsPane, controlled by PlayEvents): live map
## changes for the whole table, undone rather than saved, so the foot steps out while it shows
## and it takes no part in the dirty state.
##
## Every pane is made the first time it is shown or read (PaneStack builders, the pane
## properties below): the drawer is part of the game map, which play builds on every load and
## authoring builds without ever showing it, and its panes were about 1500 Controls (perfaudit
## F-system-8). A pane made later loads the state the drawer was last initialized with, and Save
## starts from that state, so a pane never opened saves what it would have shown.

signal save_requested(state: LevelVisualState)
signal cancel_requested
signal intensity_changed(new_scale: float)
signal scale_config_changed(
	grid_cell_size: float, display_unit: String, display_unit_per_cell: float
)
signal environment_changed(preset: String, overrides: Dictionary)
signal lofi_changed(overrides: Dictionary)
signal weather_changed(overrides: Dictionary)
signal foliage_changed(overrides: Dictionary)
signal sun_changed(settings: SunSettings)
signal water_changed(overrides: Dictionary)

## Emitted when the user toggles "Aim on map". GameplayMenuController owns the
## GameMap reference, so it toggles the actual tool.
signal aim_sun_toggled(active: bool)

## Emitted when the drawer opens (before the animation starts).
## The controller should snapshot current values and call initialize().
signal drawer_opened

## Emitted when the drawer finishes closing.
## The controller should revert changes if not saved.
signal drawer_closed

## Emitted when the Events pane is made (its first show or read of events_pane), so its
## controller (PlayEvents) wires itself to it then.
signal events_pane_built(pane: EventsPane)

const PANE_IDS: Array[StringName] = [
	&"sun", &"sky", &"color", &"weather", &"water", &"film", &"world"
]
## The Events pane's rail item.
const EVENTS_ID := &"events"
const RAIL_ITEMS: Array[Dictionary] = [
	{"id": &"sun", "icon": "sun", "tooltip": "Sun"},
	# The section-* icons are drawn for the play row, where the icon alone names its card: a sky
	# window (no sun, which is the time pebble's), a palette, a film strip, a tree on a measured
	# ground line (ui-play-polish r7).
	{"id": &"sky", "icon": "section-sky", "tooltip": "Sky"},
	{"id": &"color", "icon": "section-color", "tooltip": "Color"},
	# Weather is a cloud with no rain, so it shares no motif with Water's drop beside it (board item
	# 119, option A, ui-play-polish-3; ROW_ICON_OPTIONS holds the three options on the board).
	{"id": &"weather", "icon": "cloud", "tooltip": "Weather"},
	{"id": &"water", "icon": "droplet", "tooltip": "Water"},
	{"id": &"film", "icon": "section-film", "tooltip": "Film"},
	{"id": &"world", "icon": "section-world", "tooltip": "World"},
	{"id": EVENTS_ID, "icon": "wand", "tooltip": "Events: change the map for everyone"},
]
## TEMPORARY (ui-play-polish-3, until the owner picks on board item 119): the row's Weather and
## Water icons for each option, so a render job can show all three on one build
## (apply_row_icon_option). A: rain dropped, the drop kept; B: rain kept, a pond for Water; C: both.
const ROW_ICON_OPTIONS := {
	"A": {&"weather": "cloud", &"water": "droplet"},
	"B": {&"weather": "cloud-rain", &"water": "section-water"},
	"C": {&"weather": "cloud", &"water": "section-water"},
}
## The foot's check that shows every row's number.
const VALUES_WORDS := "Show values"
const VALUES_TIP := "Show each slider's number beside it"
## How long the foot takes to fade in when the first change stands.
const FOOT_FADE_S := 0.18

## Whether Events has a rail item here (the play screen's Events open from their own pebble, so the
## gameplay menu's panel clears it in its scene).
@export var events_in_rail := true

## The panes, each made on its first read or show (see the header).
var sun_pane: SunPane:
	get:
		return _stack.get_pane(&"sun") as SunPane
var sky_pane: SkyPane:
	get:
		return _stack.get_pane(&"sky") as SkyPane
var color_pane: ColorPane:
	get:
		return _stack.get_pane(&"color") as ColorPane
var weather_pane: WeatherPane:
	get:
		return _stack.get_pane(&"weather") as WeatherPane
var water_pane: WaterPane:
	get:
		return _stack.get_pane(&"water") as WaterPane
var film_pane: FilmPane:
	get:
		return _stack.get_pane(&"film") as FilmPane
var world_pane: WorldPane:
	get:
		return _stack.get_pane(&"world") as WorldPane
var events_pane: EventsPane:
	get:
		return _stack.get_pane(EVENTS_ID) as EventsPane

## The foot's Show values check (every PropertyRow's number), always on the card.
var values_toggle: CheckBox

var _env_model := EnvironmentEditModel.new()
var _stack: PaneStack
## The state the drawer was last initialized with (initialize), or null before the first: a pane
## made later loads it, and _build_state starts from it.
var _state: LevelVisualState = null
## initialize's map options for the Sky pane, kept for a Sky pane made later.
var _has_map_defaults: bool = false
var _has_map_sky: bool = false
## Whether every PropertyRow shows its numeric chip. Persisted per user.
var _values_visible: bool = false
## True once a live edit has been made and neither saved nor cancelled.
## Only mark_clean() clears it -- reopening the drawer does not.
var _dirty: bool = false
## The live "discard changes" prompt, while one is on screen. Kept so a second
## close request reuses it instead of stacking a second dialog.
var _close_prompt: Node = null
## The pane on show, so the foot steps out under Events.
var _shown_pane: StringName = &"sun"
## The foot's fade in, replaced by the next one.
var _foot_tween: Tween
var _fit_queued := false
## Above the stack: each look pane's title row (title and Defaults), pinned there when the pane is
## made, the one on show visible, so the card names its section while Advanced scrolls under it.
var _title_slot: VBoxContainer

@onready var save_button: Button = %SaveButton
@onready var revert_button: Button = %RevertButton
@onready var _foot: HBoxContainer = %ButtonsRow


func _on_ready() -> void:
	edge = DrawerEdge.RIGHT
	drawer_width = 350.0
	tab_width = 0.0
	# Under the play HUD's section pebbles, which open it one section at a time (board item 112,
	# "C"): the rail keeps the selection and is never shown.
	tab_top_margin = RoomDrawer.TOP
	rail_hidden = true
	# As tall as the pane on show, on the plates' paper, 16 px in from the edge (round 5 of card 5:
	# no full-height drawer, one paper).
	fit_height = true
	panel_variation = &"PlayCard"
	edge_inset = PlayHud.EDGE
	play_sounds = true
	rail_items = RAIL_ITEMS.duplicate()
	if not events_in_rail:
		rail_items = rail_items.filter(func(item: Dictionary) -> bool: return item.id != EVENTS_ID)

	var margin_node := _panel.get_child(0) as MarginContainer
	if margin_node:
		margin_node.add_theme_constant_override("margin_left", 16)
		margin_node.add_theme_constant_override("margin_right", 16)
		margin_node.add_theme_constant_override("margin_top", 16)
		margin_node.add_theme_constant_override("margin_bottom", 16)

	_env_model.changed.connect(_on_env_model_changed)

	_title_slot = VBoxContainer.new()
	_title_slot.name = "TitleSlot"
	_title_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_slot.visible = false
	content_container.add_child(_title_slot)

	_stack = PaneStack.new()
	_stack.name = "PaneStack"
	_stack.slide_from_right = true
	_stack.bar_in_margin = true
	# A card the window cuts (Sky or Water with Advanced open at 720p) shows the band's chevron
	# under its fade, as the authoring drawer does, so the foot says more waits below (critic r3).
	# The chevron stands under the stack, clear of the last slider's knob (critic r4 P3).
	_stack.more_below_fade = true
	_stack.fade_chevron_below = true
	content_container.add_child(_stack)
	_stack.pane_changed.connect(_show_title)
	for id in PANE_IDS:
		_stack.add_pane_builder(id, _make_pane.bind(id))
	_stack.add_pane_builder(EVENTS_ID, EventsPane.new)
	_stack.pane_built.connect(_on_pane_built)
	_stack.pane_built.connect(
		func(_id: StringName, pane: Control) -> void: pane.minimum_size_changed.connect(_queue_fit)
	)
	pane_requested.connect(_queue_fit.unbind(1))

	# Show values lives at the card's foot, under every section (the rail's gauge went with the
	# rail): one quiet check, always there, never a fill.
	values_toggle = CheckBox.new()
	values_toggle.name = "ValuesToggle"
	values_toggle.text = VALUES_WORDS
	values_toggle.tooltip_text = VALUES_TIP
	values_toggle.size_flags_horizontal = Control.SIZE_SHRINK_END
	content_container.add_child(values_toggle)
	values_toggle.toggled.connect(_on_values_toggled)

	# Pinned footer: the scene-defined ButtonsRow moves under the stack.
	# remove_child() clears `owner` on the moved subtree, which breaks the
	# %unique_name lookups; re-establish ownership afterwards.
	_foot.get_parent().remove_child(_foot)
	content_container.add_child(_foot)
	NodeUtils.set_own_children(self)

	save_button.pressed.connect(_on_save_pressed)
	revert_button.pressed.connect(_on_revert_pressed)
	# The first open selects the rail's first item (DrawerContainer.open), which shows it.
	pane_requested.connect(_on_pane_requested)
	_update_foot()
	_values_visible = UiPreferences.load_show_values()
	_apply_values_visible()


## Look pane `id`, made on its first show or read (PaneStack builder) and wired to the panel's
## relays; _on_pane_built loads it once it is in the tree.
func _make_pane(id: StringName) -> LevelEditPane:
	var pane: LevelEditPane
	match id:
		&"sun":
			var sun := SunPane.new()
			sun.sun_changed.connect(sun_changed.emit)
			sun.aim_toggled.connect(aim_sun_toggled.emit)
			pane = sun
		&"sky":
			var sky := SkyPane.new()
			sky.set_model(_env_model)
			pane = sky
		&"color":
			var color := ColorPane.new()
			color.set_model(_env_model)
			color.intensity_changed.connect(intensity_changed.emit)
			pane = color
		&"weather":
			var weather := WeatherPane.new()
			weather.weather_changed.connect(weather_changed.emit)
			pane = weather
		&"water":
			var water := WaterPane.new()
			water.water_changed.connect(water_changed.emit)
			pane = water
		&"film":
			var film := FilmPane.new()
			film.lofi_changed.connect(lofi_changed.emit)
			pane = film
		_:
			var world := WorldPane.new()
			world.scale_config_changed.connect(scale_config_changed.emit)
			world.foliage_changed.connect(foliage_changed.emit)
			pane = world
	pane.name = String(id).capitalize() + "Pane"
	pane.changed.connect(_on_pane_changed.bind(id))
	return pane


## A pane was made (its controls exist now): it takes the values toggle, a look pane loads the
## state the drawer was last initialized with, and the Events pane is announced to its controller.
func _on_pane_built(id: StringName, pane: Control) -> void:
	_apply_values_to(pane)
	if pane is LevelEditPane:
		_pin_title(id, pane as LevelEditPane)
	if id == EVENTS_ID:
		events_pane_built.emit(pane as EventsPane)
		return
	if _state == null:
		return
	if pane is SkyPane:
		(pane as SkyPane).set_map_options(_has_map_defaults, _has_map_sky)
	(pane as LevelEditPane).load_state(_state)


## Moves look pane `id`'s title row out of its scroll into the slot above the stack (critic r4 P2:
## the card named no section once Advanced scrolled). The card's fit still counts it: it is the
## margin's now, not the pane's.
func _pin_title(id: StringName, pane: LevelEditPane) -> void:
	var title := pane.title_row()
	if title == null or title.get_parent() == _title_slot:
		return
	title.reparent(_title_slot, false)
	title.set_meta(&"pane_id", id)
	_show_title(_stack.current)


## Shows the pinned title of pane `id` alone; the slot hides for a pane with none (Events).
func _show_title(id: StringName) -> void:
	var any := false
	for title: Control in _title_slot.get_children():
		title.visible = title.get_meta(&"pane_id", &"") == id
		any = any or title.visible
	_title_slot.visible = any


## Refits the card to the pane on show at the end of this frame (changes coalesce).
func _queue_fit() -> void:
	if _fit_queued:
		return
	_fit_queued = true
	_fit_card.call_deferred()


## The card's height: the margin's (the pane's head, the foot) with the stack's share swapped for
## the pane's own, as the map tools' card does (AuthoringChrome.panel_height).
func _fit_card() -> void:
	_fit_queued = false
	if _stack == null or _stack.current == &"" or not is_inside_tree():
		return
	fit_panel_height(AuthoringChrome.panel_height(_margin, _stack, _stack.get_pane(_stack.current)))


## The look panes made so far (the others hold the initialized state unchanged).
func _panes() -> Array[LevelEditPane]:
	var out: Array[LevelEditPane] = []
	for id in PANE_IDS:
		if _stack.is_built(id):
			out.append(_stack.get_pane(id) as LevelEditPane)
	return out


## Whether pane `id` (a PANE_IDS entry or EVENTS_ID) has been made.
func is_pane_built(id: StringName) -> bool:
	return _stack.is_built(id)


# ============================================================================
# Drawer Lifecycle
# ============================================================================


## Override open to emit signal before the animation starts.
## The controller uses this to snapshot values and initialize the panel.
## Registering as an overlay routes Escape through request_close().
func open() -> void:
	UIManager.register_overlay(self)
	drawer_opened.emit()
	super.open()


## Override _on_closed to notify the controller when the drawer finishes closing.
func _on_closed() -> void:
	UIManager.unregister_overlay(self)
	drawer_closed.emit()


func _on_pane_requested(id: StringName) -> void:
	# The first pane shown comes in with the drawer, not crossfaded over it.
	_stack.show_pane(id, _stack.current != &"")
	_shown_pane = id
	_update_foot()


## The foot shows while the look has a change standing and the pane on show is a look pane
## (Events are undone, not saved). It fades in over the state band (M1) so Save look arrives
## rather than pops; it leaves at once, as exits are faster.
func _update_foot() -> void:
	var shown := _dirty and _shown_pane != EVENTS_ID
	if shown == _foot.visible:
		return
	if _foot_tween and _foot_tween.is_valid():
		_foot_tween.kill()
	_foot.visible = shown
	_foot.modulate.a = 1.0
	# The card grows by the foot (and shrinks back): unfitted, the foot took its rows from the pane,
	# whose scroll hid the Sky card's Advanced foldout and cut Fog's words to a sliver (critic r9).
	_queue_fit()
	if shown and is_inside_tree():
		_foot.modulate.a = 0.0
		_foot_tween = create_tween()
		_foot_tween.set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
		_foot_tween.tween_property(_foot, "modulate:a", 1.0, FOOT_FADE_S)


## Turns every row's numeric chip on or off (the foot's Show values check does this).
func toggle_values() -> void:
	values_toggle.button_pressed = not _values_visible


## Stands the open card's left edge at canvas x `left` (the pebble that opened it), kept
## PlayHud.EDGE inside the canvas on both sides; a card that would pass the right edge stands
## right-aligned. A card whose rows would run under the camera compass stands left of it instead
## (CameraCompass.keep_clear_rect), so the compass still shows while the card is open (the World
## card covered it at 1280x720, ui-play-polish-2). An open card glides there, a closed one opens
## there.
func hang_at(left: float) -> void:
	var local := left - get_global_rect().position.x
	var low := maxf(PlayHud.EDGE, _compass_inset())
	var inset := clampf(
		size.x - local - drawer_width, low, maxf(size.x - drawer_width - PlayHud.EDGE, low)
	)
	if is_equal_approx(inset, edge_inset):
		return
	edge_inset = inset
	if not is_open or _sled == null:
		return
	var glide := create_tween().set_trans(UiMotion.ARRIVE_TRANS).set_ease(Tween.EASE_OUT)
	glide.tween_property(_sled, "position:x", _get_sled_x(), UiMotion.STATE_S)


## How far in from this panel's right edge a card stands to stay clear of a shown camera compass,
## in canvas units (0 with none).
func _compass_inset() -> float:
	if not is_inside_tree():
		return 0.0
	var compass := get_tree().get_first_node_in_group(CameraCompass.GROUP) as CameraCompass
	# Not yet placed (target still the origin): no claim, rather than a card pushed off the canvas.
	if compass == null or not compass.is_visible_in_tree() or compass.target == Vector2.ZERO:
		return 0.0
	return get_global_rect().end.x - compass.keep_clear_rect().position.x


## TEMPORARY (board item 119): puts option `option` of ROW_ICON_OPTIONS ("A", "B" or "C") on
## `hud`'s Weather and Water pebbles, for the render job that shows the three side by side.
static func apply_row_icon_option(hud: PlayHud, option: String) -> void:
	var icons: Dictionary = ROW_ICON_OPTIONS.get(option, {})
	for id: StringName in icons:
		var pebble := hud.section_pebble(id)
		if pebble != null:
			pebble.icon_name = String(icons[id])


func _on_values_toggled(on: bool) -> void:
	if on == _values_visible:
		return
	_values_visible = on
	UiPreferences.save_show_values(_values_visible)
	_apply_values_visible()


## One toggle for every row in every pane made so far (a pane made later takes it in
## _on_pane_built), mirrored on the foot's check.
func _apply_values_visible() -> void:
	_apply_values_to(_stack)
	values_toggle.set_pressed_no_signal(_values_visible)


## Every PropertyRow under `root` shows its numeric chip or not, per the toggle.
func _apply_values_to(root: Node) -> void:
	for row in root.find_children("*", "PropertyRow", true, false):
		row.values_visible = _values_visible


# ============================================================================
# Unsaved Changes
# ============================================================================


## Whether the drawer holds live edits that have been neither saved nor reverted.
func is_dirty() -> bool:
	return _dirty


## Called by the controller after Save, Cancel or a level change.
func mark_clean() -> void:
	_dismiss_close_prompt()
	_dirty = false
	set_tab_badge(false)
	for item in RAIL_ITEMS:
		set_rail_item_tooltip(item["id"], item["tooltip"])
	_update_foot()


func _mark_dirty() -> void:
	_dirty = true
	_update_foot()


## A changed pane's rail item takes the lake dot (it says what is, C5) and a tooltip that
## names the state in words, since a dot alone is colour as the only cue.
func _on_pane_changed(id: StringName) -> void:
	_mark_dirty()
	set_rail_badge(id, true)
	set_rail_item_tooltip(id, pending_tooltip(id))


## The tooltip of pane `id`'s rail item while it holds unsaved edits.
static func pending_tooltip(id: StringName) -> String:
	for item in RAIL_ITEMS:
		if item["id"] == id:
			return "%s: unsaved changes to this map's look" % item["tooltip"]
	return "Unsaved changes to this map's look"


## The shared environment model is edited by two panes; its change is the
## single environment_changed broadcast. Pane badges come from each pane's
## own changed signal.
func _on_env_model_changed(preset: String, overrides: Dictionary) -> void:
	_mark_dirty()
	environment_changed.emit(preset, overrides)


## Close if clean; otherwise ask before discarding. Used by the rail and by
## UIManager's Escape handling, which pops the overlay before dispatching -- so
## every branch that leaves the drawer open re-registers it, or the next Escape
## falls through to the pause menu. register_overlay() is idempotent.
func request_close() -> void:
	# close() is a no-op mid-animation, and a second Escape must not stack a
	# second dialog -- both leave the drawer open with nothing else to do.
	if _is_animating or _is_close_prompt_open():
		UIManager.register_overlay(self)
		return
	if not _dirty:
		close()
		return
	UIManager.register_overlay(self)
	_close_prompt = UIManager.show_danger_confirmation(
		"Discard changes?",
		"The changes to this map's look are not saved. Save look keeps them instead.",
		_on_discard_confirmed,
		"Discard changes",
		"Cancel"
	)
	if _close_prompt:
		_close_prompt.closed.connect(_on_close_prompt_closed)


## Whether the discard prompt is currently on screen. Also true while the
## prompt is animating out (about 0.2 s after Cancel), so a rail press
## or Escape in that window is a no-op rather than a second prompt -- that is
## intended.
func _is_close_prompt_open() -> bool:
	return is_instance_valid(_close_prompt) and _close_prompt.is_inside_tree()


## The dialog frees itself after animating out, so drop the reference with it.
func _on_close_prompt_closed(_confirmed: bool) -> void:
	_close_prompt = null


## Dismiss any open close prompt so it cannot outlive the state it was asked
## about -- e.g. a level change that calls mark_clean() while the "Discard
## changes" prompt from the OLD level is still on screen. queue_free() bypasses
## the dialog's own animate-out/closed signal, so the reference is dropped here
## directly rather than relying on _on_close_prompt_closed.
func _dismiss_close_prompt() -> void:
	if _is_close_prompt_open():
		_close_prompt.queue_free()
	_close_prompt = null


## The rail must not close a drawer with unsaved work; it prompts instead.
func _can_close_from_tab() -> bool:
	if _dirty:
		request_close()
		return false
	return true


## The controller listens for cancel_requested: it reverts and closes the drawer.
## The dialog is still inside its own confirm handler here and will animate out
## by itself, so the reference is dropped first: otherwise the controller's
## mark_clean() would queue_free() it mid-handler and cut the fade short.
func _on_discard_confirmed() -> void:
	_close_prompt = null
	cancel_requested.emit()


# ============================================================================
# Initialize / Save
# ============================================================================


## Initialize every pane from the current level data. Call this in response to
## drawer_opened, before the panel animates in. [param map_defaults] is the
## environment config extracted from the map's embedded WorldEnvironment
## (empty dict if none); it is the base layer when the preset is "" and it
## enables the "Map Defaults" preset.
func initialize(
	level_data: LevelData, map_defaults: Dictionary = {}, has_map_sky: bool = false
) -> void:
	var state := LevelVisualState.from_level_data(level_data)
	_state = state
	_has_map_defaults = not map_defaults.is_empty()
	_has_map_sky = has_map_sky
	_env_model.load_from(state.environment_preset, state.environment_overrides, map_defaults)
	# Panes not made yet load the state when they are (_on_pane_built).
	if _stack.is_built(&"sky"):
		sky_pane.set_map_options(_has_map_defaults, _has_map_sky)
	for pane in _panes():
		pane.load_state(state)
	# The gizmo does not survive a level change, so the toggle must not either.
	if _stack.is_built(&"sun"):
		sun_pane.set_aim_pressed(false)


## Apply new environment state from outside and refresh the Sky and Color panes without
## re-broadcasting.
func apply_environment_state(preset: String, overrides: Dictionary) -> void:
	_env_model.load_from(preset, overrides, _env_model.map_defaults)


## Everything the drawer currently shows, as one independent LevelVisualState: the initialized
## state (what a pane not made yet would show), the environment model the Sky and Color panes
## edit, then each pane made so far.
func _build_state() -> LevelVisualState:
	var state := _state.copy() if _state != null else LevelVisualState.new()
	state.environment_preset = _env_model.preset
	state.environment_overrides = _env_model.overrides.duplicate()
	for pane in _panes():
		pane.write_state(state)
	return state


func _on_save_pressed() -> void:
	save_requested.emit(_build_state())


## Revert look: the controller puts the look back as it was when the drawer opened (or as last
## saved) and closes the drawer, as the discard prompt's confirm does.
func _on_revert_pressed() -> void:
	cancel_requested.emit()


# ============================================================================
# Sun gizmo forwards (GameplayMenuController owns the tool)
# ============================================================================


## Called when the gizmo reports a drag, so the numeric rows track the handle.
func set_sun_direction_from_gizmo(azimuth_degrees: float, elevation_degrees: float) -> void:
	sun_pane.apply_gizmo_direction(azimuth_degrees, elevation_degrees)


## Called when the gizmo deactivates by any route (RMB, or the measure tool
## taking over), so the toggle cannot be left pressed for an inactive tool.
func set_aim_sun_pressed(pressed: bool) -> void:
	sun_pane.set_aim_pressed(pressed)
