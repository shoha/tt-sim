class_name PlayHud
extends Control

## The play screen's chrome in the UI mix (card 5, board item 78 "Good: build it"): single
## parchment pebbles at the edges and the players' plates, no belt, no sunflower at rest.
##
## Model. Top left, the map name pebble (it opens the in-play room under it; Tab does too) and
## under it the PlayPlates column. Top right, the time pebble ("Afternoon, clear sky"): the GM's
## opens the Visuals under it (its chevron says so); a player's is state, its tooltip says who set
## it. The camera compass stands under the time pebble (CameraCompass.SHELF_GROUP). Bottom centre,
## Tokens (the GM adds a token), Measure, Settings and, for the GM, Events (fire and collapse);
## bottom right, Leave (the pause sheet). The HUD only lays out and reports presses; the gameplay
## menu wires them. Every pebble keeps one width in every state, so nothing beside it moves.
## Nothing here runs per frame: words and states change through the setters, the plates on events.

signal map_name_pressed
signal time_pressed
signal tokens_pressed
signal measure_pressed
signal settings_pressed
signal events_pressed
signal leave_pressed

## The mix's edge room and the gap between pebbles (plan section 0).
const EDGE := 16.0
const GAP := 8.0
const NAME_MAX := 320.0
const TIME_MAX := 300.0
## The bottom row's pebbles share one width, the widest word's.
const ACTION_MIN := 120.0
## The Events card's width (the pane's own room in the old drawer, 318, and the card's pads).
const EVENTS_W := 334.0

var plates: PlayPlates
var name_pebble: Pebble
var time_pebble: Pebble
var tokens_pebble: Pebble
var measure_pebble: Pebble
var settings_pebble: Pebble
var events_pebble: Pebble
var leave_pebble: Pebble
## The GM's Events (fire and collapse), a card on the plates' paper rising from the Events pebble,
## as tall as its pane; the gameplay menu fills it and shows it.
var events_card: PanelContainer

var _left: VBoxContainer
var _actions: HBoxContainer
var _can_set_time := false


func _init() -> void:
	name = "PlayHud"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_left = VBoxContainer.new()
	_left.name = "People"
	_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_left.theme_type_variation = &"BoxContainerSnug"  # GAP, the theme's SPACE_2
	_left.position = Vector2(EDGE, EDGE)
	add_child(_left)
	name_pebble = _pebble("MapNamePebble", "", "", map_name_pressed)
	name_pebble.max_width = NAME_MAX
	name_pebble.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_left.add_child(name_pebble)
	plates = PlayPlates.new()
	_left.add_child(plates)
	time_pebble = _pebble("TimePebble", "", "sun", time_pressed)
	time_pebble.max_width = TIME_MAX
	time_pebble.chevron = true
	# Down at rest too: the Visuals hang under the pebble (round 7, ruling 9).
	time_pebble.chevron_down = true
	add_child(time_pebble)
	_actions = HBoxContainer.new()
	_actions.name = "Actions"
	_actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_actions.theme_type_variation = &"BoxContainerSnug"
	add_child(_actions)
	tokens_pebble = _action("TokensPebble", &"tokens", "chess", tokens_pressed)
	tokens_pebble.hint = PlayWords.say(&"tokens_tip")
	measure_pebble = _action("MeasurePebble", &"measure", "ruler-measure", measure_pressed)
	measure_pebble.hint = PlayWords.say(&"measure_tip")
	settings_pebble = _action("SettingsPebble", &"settings", "settings", settings_pressed)
	events_pebble = _action("EventsPebble", &"events", "flame", events_pressed)
	events_pebble.hint = PlayWords.say(&"events_tip")
	leave_pebble = _pebble("LeavePebble", PlayWords.say(&"leave"), "door-exit", leave_pressed)
	leave_pebble.hint = PlayWords.say(&"leave_tip")
	add_child(leave_pebble)
	events_card = PanelContainer.new()
	events_card.name = "EventsCard"
	events_card.theme_type_variation = &"PlayCard"
	events_card.custom_minimum_size = Vector2(EVENTS_W, 0)
	events_card.visible = false
	add_child(events_card)
	events_card.minimum_size_changed.connect(_layout)
	events_card.visibility_changed.connect(_layout)
	resized.connect(_layout)
	_actions.resized.connect(_layout)
	time_pebble.resized.connect(_layout)
	leave_pebble.resized.connect(_layout)


func _ready() -> void:
	add_to_group(CameraCompass.SHELF_GROUP)
	_layout.call_deferred()


## Shows the map's name on its pebble.
func set_map_name(map_name: String, tip: String) -> void:
	name_pebble.words = map_name
	name_pebble.hint = tip


## The time pebble's words. `can_set` (the GM): it opens the Visuals and wears a chevron; else it is
## state, and `tip` says who set it.
func set_time(words: String, can_set: bool, tip: String) -> void:
	_can_set_time = can_set
	time_pebble.words = words
	time_pebble.chevron = can_set
	time_pebble.hint = tip
	time_pebble.mouse_default_cursor_shape = (
		Control.CURSOR_POINTING_HAND if can_set else Control.CURSOR_ARROW
	)
	time_pebble.focus_mode = Control.FOCUS_ALL if can_set else Control.FOCUS_NONE


## The GM's pebbles (Tokens, Events) show only for the GM.
func set_gm(is_gm: bool) -> void:
	tokens_pebble.visible = is_gm
	events_pebble.visible = is_gm
	if not is_gm:
		events_card.visible = false
	_layout.call_deferred()


## A pebble whose panel or tool is out reads picked (an ink fill); its chevron points down in
## both states, at the panel that hangs under it.
func set_picked(pebble: Pebble, picked: bool) -> void:
	pebble.kind = Pebble.Kind.PICKED if picked else Pebble.Kind.QUIET


## The rect the compass stands under (CameraCompass.SHELF_GROUP): the time pebble's, in canvas
## units, or an empty rect while the HUD is hidden.
func compass_shelf() -> Rect2:
	if not is_visible_in_tree():
		return Rect2()
	return time_pebble.get_global_rect()


## In play the compass is one disc that opens its turn and tilt card (CameraCompass, folded).
func compass_folds() -> bool:
	return true


func _pebble(node_name: String, words: String, icon: String, pressed_signal: Signal) -> Pebble:
	var pebble := Pebble.make(words, icon)
	pebble.name = node_name
	pebble.pressed.connect(
		func() -> void:
			if pebble != time_pebble or _can_set_time:
				pressed_signal.emit()
	)
	return pebble


func _action(node_name: String, word: StringName, icon: String, pressed_signal: Signal) -> Pebble:
	var pebble := _pebble(node_name, PlayWords.say(word), icon, pressed_signal)
	pebble.min_width = ACTION_MIN
	_actions.add_child(pebble)
	return pebble


## Places the corners: the time pebble top right, the actions bottom centre, Leave bottom right;
## the plates get the height between the name pebble and the bottom row.
func _layout() -> void:
	var canvas := size
	if canvas.x <= 0.0:
		return
	var time_size := time_pebble.get_combined_minimum_size()
	time_pebble.size = time_size
	time_pebble.position = Vector2(canvas.x - EDGE - time_size.x, EDGE)
	var leave_size := leave_pebble.get_combined_minimum_size()
	leave_pebble.size = leave_size
	leave_pebble.position = canvas - Vector2(EDGE, EDGE) - leave_size
	var row := _actions.get_combined_minimum_size()
	_actions.size = row
	_actions.position = Vector2(roundf((canvas.x - row.x) * 0.5), canvas.y - EDGE - row.y)
	if events_card.visible:
		# Centred over its pebble, kept on the canvas, its foot a gap above the row.
		var card := events_card.get_combined_minimum_size()
		card.y = minf(card.y, canvas.y - EDGE * 2.0 - row.y - GAP)
		events_card.size = card
		var centre := _actions.position.x + events_pebble.position.x + events_pebble.size.x * 0.5
		var x := clampf(roundf(centre - card.x * 0.5), EDGE, canvas.x - EDGE - card.x)
		events_card.position = Vector2(x, _actions.position.y - GAP - card.y)
	var top := EDGE + Pebble.HEIGHT + GAP
	plates.fit_height(maxf(canvas.y - top - (EDGE + Pebble.HEIGHT + GAP * 2.0), Plate.HEAD_H))
	if is_inside_tree():
		get_tree().call_group(CameraCompass.GROUP, &"on_drawers_moved")
