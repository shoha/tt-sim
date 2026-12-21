class_name AuthoringAtmosphereCard
extends PanelContainer

## Level Creator's live Atmosphere popover card (`PlayCard`, 350 px wide), reusing Gameplay's
## shared `SkyPane` (Season, Tone/Realm, Fog), `SunPane` (Time of day, Sunlight, Shadows), and
## `WeatherPane` (Rain, Snow, Wind) inside one tabbed `PaneStack`.
##
## Placed dynamically clear of `AuthoringPanel` (left rail/tool card), `AuthoringActions`
## (top-right), `CameraCompass`, `AuthoringWelcome`, `AuthoringUtilities` (bottom-right), and
## registered in `InputHints.FLOORS` so `InputHints` never overlaps it across 1280x720 and
## 1920x1080 at Auto/100%/150% UI scale.

signal look_changed(look: Dictionary)
signal environment_changed(preset: String, overrides: Dictionary)
signal atmosphere_changed(preset: String, overrides: Dictionary, look: Dictionary)
signal sun_changed(settings: SunSettings)
signal weather_changed(overrides: Dictionary)
signal opened
signal closed

const CARD_WIDTH := 350.0
const GAP := 8.0
const MIN_RIGHT_HEIGHT := 320.0
const MIN_CARD_HEIGHT := 180.0
const TAB_SEASON := &"sky"
const TAB_SUN := &"sun"
const TAB_WEATHER := &"weather"
const TAB_IDS: Array[StringName] = [TAB_SEASON, TAB_SUN, TAB_WEATHER]

var sky_pane: SkyPane:
	get:
		return _stack.get_pane(TAB_SEASON) as SkyPane
var sun_pane: SunPane:
	get:
		return _stack.get_pane(TAB_SUN) as SunPane
var weather_pane: WeatherPane:
	get:
		return _stack.get_pane(TAB_WEATHER) as WeatherPane

var _margin: MarginContainer
var _column: VBoxContainer
var _tabs: SegmentedTabs
var _stack: PaneStack
var _close_button: IconButton
var _env_model := EnvironmentEditModel.new()
var _state: LevelVisualState = null
var _has_map_defaults: bool = false
var _place_callback: Callable = Callable()
var _place_queued: bool = false


func _init() -> void:
	name = "AuthoringAtmosphereCard"
	theme_type_variation = &"PlayCard"
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	custom_minimum_size = Vector2(CARD_WIDTH, 0.0)


func _ready() -> void:
	add_to_group(InputHints.FLOORS)
	add_to_group(CameraCompass.BELOW_GROUP)
	add_to_group(DrawerContainer.WATCHERS)
	_env_model.changed.connect(_on_env_model_changed)

	_margin = MarginContainer.new()
	_margin.name = "AtmosphereMargin"
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_margin.theme_type_variation = &"DrawerMarginRoomy"
	add_child(_margin)

	_column = VBoxContainer.new()
	_column.name = "AtmosphereColumn"
	_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.theme_type_variation = &"BoxContainerSnug"
	_margin.add_child(_column)

	var header := HBoxContainer.new()
	header.name = "AtmosphereHeader"
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_column.add_child(header)

	var title := Label.new()
	title.name = "AtmosphereTitle"
	title.text = "Atmosphere"
	title.theme_type_variation = &"SectionHeader"
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	_close_button = IconButton.new()
	_close_button.name = "AtmosphereClose"
	_close_button.icon_name = "x"
	_close_button.tooltip_text = "Close Atmosphere (Esc)"
	_close_button.pressed.connect(close)
	header.add_child(_close_button)

	_tabs = SegmentedTabs.new()
	_tabs.name = "AtmosphereTabs"
	_tabs.add_tab(TAB_SEASON, "Season", "Season, tone, and fog")
	_tabs.add_tab(TAB_SUN, "Sun", "Time of day, sunlight, and shadows")
	_tabs.add_tab(TAB_WEATHER, "Weather", "Rain, snow, and wind")
	_tabs.tab_selected.connect(_on_tab_selected)
	_column.add_child(_tabs)

	_stack = PaneStack.new()
	_stack.name = "AtmospherePaneStack"
	_stack.slide_from_right = true
	_stack.bar_in_margin = true
	_stack.more_below_fade = true
	_stack.fade_chevron_below = true
	_column.add_child(_stack)

	for id in TAB_IDS:
		_stack.add_pane_builder(id, _make_pane.bind(id))
	_stack.pane_built.connect(_on_pane_built)
	_stack.pane_changed.connect(func(_id: StringName) -> void: _queue_place())
	_stack.show_pane(TAB_SEASON, false)
	_tabs.select(TAB_SEASON)


## Supplies the parent panel's placement callback (`func(card: AuthoringAtmosphereCard) -> void`).
func set_place_callback(callback: Callable) -> void:
	_place_callback = callback


## Loads the live level's atmosphere state silently into the shared panes.
func initialize(level_data: LevelData, map_defaults: Dictionary = {}) -> void:
	var state := LevelVisualState.from_level_data(level_data)
	_state = state
	_has_map_defaults = not map_defaults.is_empty()
	_env_model.load_from(state.environment_preset, state.environment_overrides, map_defaults)
	if _stack == null:
		return
	if _stack.is_built(TAB_SEASON):
		sky_pane.set_map_options(_has_map_defaults)
	for id in TAB_IDS:
		if _stack.is_built(id):
			(_stack.get_pane(id) as LevelEditPane).load_state(state)
	_queue_place()


## Opens the Atmosphere card on its active tab (or `tab_id` when given).
func open(tab_id: StringName = &"") -> void:
	if tab_id != &"" and TAB_IDS.has(tab_id):
		_tabs.select(tab_id)
		_stack.show_pane(tab_id, false)
	visible = true
	_run_place()
	_queue_place()
	_notify_watchers()
	opened.emit()


## Closes the Atmosphere card.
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


## Shows tab `tab_id` (`TAB_SEASON`, `TAB_SUN`, `TAB_WEATHER`).
func show_tab(tab_id: StringName) -> void:
	if not TAB_IDS.has(tab_id):
		return
	_tabs.select(tab_id)
	_stack.show_pane(tab_id, visible)
	_queue_place()


## The active tab id.
func current_tab() -> StringName:
	return _stack.current if _stack != null else TAB_SEASON


## Called by CameraCompass (CameraCompass.BELOW_GROUP) whenever the compass moves or opens.
func stand_below_compass(_rect: Rect2) -> void:
	if visible:
		_queue_place()


## Called by DrawerContainer (DrawerContainer.WATCHERS) whenever a tool drawer opens or closes.
func on_drawers_moved() -> void:
	if visible:
		_queue_place()


## Places the card inside `canvas` with zero overlap against `actions_rect`, `utilities_rect`,
## `compass_rect`, `welcome_rect`, and `left_edge_x` (the right edge of the open tool panel or
## rail).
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
	var bottom := (
		utilities_rect.position.y - GAP if utilities_rect.has_area() else canvas.y - edge
	)
	var x_right := maxf(edge, canvas.x - edge - CARD_WIDTH)
	var right_top := _top_floor_for(x_right, CARD_WIDTH, actions_rect, compass_rect, welcome_rect)
	var right_room := bottom - right_top

	var x := x_right
	var top_floor := right_top
	var blocked_right := welcome_rect.has_area() or right_room < MIN_RIGHT_HEIGHT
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
			top_floor = _top_floor_for(x, CARD_WIDTH, actions_rect, compass_rect, welcome_rect)

	var pane := _stack.get_pane(_stack.current) if _stack.current != &"" else null
	var panel_box := get_theme_stylebox(&"panel")
	var box_extra := panel_box.get_minimum_size().y if panel_box != null else 0.0
	var wanted := AuthoringChrome.panel_height(_margin, _stack, pane) + box_extra
	var max_h := maxf(bottom - top_floor, 120.0)
	var card_h := minf(maxf(wanted, MIN_CARD_HEIGHT), max_h)
	size = Vector2(CARD_WIDTH, card_h)
	position = Vector2(roundf(x), roundf(bottom - card_h))
	_notify_watchers()


static func _top_floor_for(
	x: float, width: float, actions_rect: Rect2, compass_rect: Rect2, welcome_rect: Rect2
) -> float:
	var top := AuthoringChrome.EDGE
	for rect: Rect2 in [actions_rect, compass_rect, welcome_rect]:
		if rect.has_area() and _x_overlaps(x, width, rect):
			top = maxf(top, rect.end.y + GAP)
	return top


static func _x_overlaps(x: float, width: float, rect: Rect2) -> bool:
	return rect.end.x > x and rect.position.x < x + width


func _make_pane(id: StringName) -> LevelEditPane:
	var pane: LevelEditPane
	match id:
		TAB_SEASON:
			var sky := SkyPane.new()
			sky.set_model(_env_model)
			sky.look_changed.connect(look_changed.emit)
			sky.atmosphere_changed.connect(atmosphere_changed.emit)
			pane = sky
		TAB_SUN:
			var sun := SunPane.new()
			sun.sun_changed.connect(sun_changed.emit)
			pane = sun
		_:
			var weather := WeatherPane.new()
			weather.weather_changed.connect(weather_changed.emit)
			pane = weather
	pane.name = "Authoring" + String(id).capitalize() + "Pane"
	return pane


func _on_pane_built(id: StringName, pane: Control) -> void:
	pane.minimum_size_changed.connect(_queue_place)
	if pane is LevelEditPane:
		var title := (pane as LevelEditPane).title_row()
		if id == TAB_SEASON and title is HBoxContainer:
			# Keep SkyPane's Defaults button while avoiding a duplicate "Atmosphere" title label.
			for child in title.get_children():
				if child is Label:
					(child as Label).text = ""
		elif title != null:
			title.visible = false
	if pane is SunPane:
		(pane as SunPane).set_aim_visible(false)
	if _state == null:
		return
	if pane is SkyPane:
		(pane as SkyPane).set_map_options(_has_map_defaults)
	if pane is LevelEditPane:
		(pane as LevelEditPane).load_state(_state)
	_queue_place()


func _on_tab_selected(id: StringName) -> void:
	_stack.show_pane(id, visible)
	_queue_place()


func _on_env_model_changed(preset: String, overrides: Dictionary) -> void:
	environment_changed.emit(preset, overrides)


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
