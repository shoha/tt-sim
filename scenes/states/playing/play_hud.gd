class_name PlayHud
extends Control

## The play screen's chrome: single parchment pebbles at the edges and the players' plates, no
## belt, no sunflower at rest.
##
## Model. Top left, the map name pebble (it opens the in-play room under it; Tab does too) and
## under it the PlayPlates column. Top right, the time pebble ("Afternoon, clear sky"): the GM's
## opens the Visuals under it (its chevron says so); a player's is state, its tooltip says who set
## it. Left of the GM's time pebble, the Visuals' other sections as small pebbles (icons at rest,
## the open or focused one wears its word; the time pebble is Sun); the time words give way
## before that row meets the map's name. The camera compass stands under the time
## pebble (CameraCompass.SHELF_GROUP). Bottom center,
## Tokens (the GM adds a token), Measure, Settings and, for the GM, Events (fire and collapse);
## bottom right, Leave (the pause sheet). The key hint bar (InputHints) rests in its own band
## directly above the bottom row: the row, Leave and the Events card are its floors, the plates
## column an obstacle it keeps beside, so the HUD reports where the bar may stand by showing them
## and never places the bar itself. The HUD only lays out and reports presses; the gameplay
## menu wires them. Every pebble keeps one width in every state, so nothing beside it moves.
## Nothing here runs per frame: words and states change through the setters, the plates on events.

signal map_name_pressed
signal time_pressed
signal tokens_pressed
signal initiative_pressed
signal dice_pressed
signal measure_pressed
signal los_pressed
signal cutaway_pressed
signal fow_pressed
signal pins_pressed
signal director_pressed
signal settings_pressed
signal events_pressed
signal leave_pressed

## The edge room and the gap between pebbles.
const EDGE := 16.0
const GAP := 8.0
const NAME_MAX := 320.0
const TIME_MAX := 300.0
## The narrowest the time pebble gets when the top row is short of room (its words cut first).
const TIME_MIN := 120.0
## The bottom row's pebbles share a compact minimum width so all play tools fit cleanly on 720p.
const ACTION_MIN := 88.0
## The Events card's width (the pane's own room, 318, and the card's pads).
const EVENTS_W := 334.0
## The Fog of War card's width (fits strictly <= 480.0 px drawer-width cap with DrawerMarginRoomy).
const FOW_W := 340.0
## The Dice Roller card's width (fits strictly <= 480.0 px drawer-width cap with DrawerMarginRoomy).
const DICE_W := 360.0
## The Map Pins card's width (fits strictly <= 480.0 px drawer-width cap with DrawerMarginRoomy).
const PINS_W := 340.0
## The Director's Cut card's width (fits strictly <= 480 px cap with DrawerMarginRoomy).
const DIRECTOR_W := 360.0

var plates: PlayPlates
var name_pebble: Pebble
var time_pebble: Pebble
var tokens_pebble: Pebble
var initiative_pebble: Pebble
var dice_pebble: Pebble
var measure_pebble: Pebble
var los_pebble: Pebble
var cutaway_pebble: Pebble
var fow_pebble: Pebble
var pins_pebble: Pebble
var director_pebble: Pebble
var settings_pebble: Pebble
var events_pebble: Pebble
var leave_pebble: Pebble
## The GM's Events (fire and collapse), a card on the plates' paper rising from the Events pebble,
## as tall as its pane; the gameplay menu fills it and shows it.
var events_card: PanelContainer
## The Events card's padded body, where the gameplay menu puts the pane.
var events_body: MarginContainer
## The GM's Fog of War controls card rising from the Fog pebble.
var fow_card: PanelContainer
## The Fog card's padded body, where the gameplay menu puts FowPane.
var fow_body: MarginContainer
## The Dice Roller & Roll Log card rising from the Dice pebble.
var dice_card: PanelContainer
## The Dice card's padded body, where the gameplay menu puts VttDicePane.
var dice_body: MarginContainer
## Collapsible top-center Initiative & Turn Tracker ribbon (hidden until started or opened).
var initiative_bar: VttInitiativeBar
## Map Annotations & Numbered Room/Trap Pins card rising from the Pins pebble.
var pins_card: PanelContainer
## The Pins card's padded body, where the gameplay menu puts MapPinsPane.
var pins_body: MarginContainer
## Director's Cut Camera Bookmarks & Scene Beats card rising from the Scenes pebble.
var director_card: PanelContainer
## The Director card's padded body, where the gameplay menu puts DirectorPane.
var director_body: MarginContainer
## The keyboard-focused section's word, a chip under its pebble and outside the row's layout, so
## Tab never moves the row (a focused pebble that widened would shift the row 80 px).
var focus_word: PanelContainer

var _left: VBoxContainer
var _actions: HBoxContainer
var _can_set_time := false
## The Visuals' sections as small pebbles left of the time pebble, by id.
var _sections: HBoxContainer
var _section_pebbles: Dictionary = {}
var _picked_section: StringName = &""
## The plate column's fade while the room card is open (fade_plates), replaced by the next.
var _plates_fade: Tween
var _focus_label: Label
## The section pebble that holds keyboard focus, or null.
var _focused_section: Pebble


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
	# Down at rest too: the Visuals hang under the pebble.
	time_pebble.chevron_down = true
	add_child(time_pebble)
	_actions = HBoxContainer.new()
	_actions.name = "Actions"
	_actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_actions.theme_type_variation = &"BoxContainerSnug"
	add_child(_actions)
	tokens_pebble = _action("TokensPebble", &"tokens", "chess", tokens_pressed)
	tokens_pebble.hint = PlayWords.say(&"tokens_tip")
	initiative_pebble = _action(
		"InitiativePebble", &"initiative", "player-play", initiative_pressed
	)
	initiative_pebble.hint = PlayWords.say(&"initiative_tip")
	dice_pebble = _action("DicePebble", &"dice", "grid-dots", dice_pressed)
	dice_pebble.hint = PlayWords.say(&"dice_tip")
	measure_pebble = _action("MeasurePebble", &"measure", "ruler-measure", measure_pressed)
	measure_pebble.hint = PlayWords.say(&"measure_tip")
	los_pebble = _action("LosPebble", &"sightline", "target", los_pressed)
	los_pebble.hint = PlayWords.say(&"sightline_tip")
	cutaway_pebble = _action("CutawayPebble", &"cutaway", "contrast", cutaway_pressed)
	cutaway_pebble.hint = PlayWords.say(&"cutaway_tip")
	fow_pebble = _action("FowPebble", &"fow", "cloud-fog", fow_pressed)
	fow_pebble.hint = PlayWords.say(&"fow_tip")
	pins_pebble = _pebble("PinsPebble", PlayWords.say(&"pins"), "map-pin", pins_pressed)
	pins_pebble.hint = PlayWords.say(&"pins_tip")
	_actions.add_child(pins_pebble)
	director_pebble = _pebble(
		"DirectorPebble", PlayWords.say(&"director"), "section-film", director_pressed
	)
	director_pebble.hint = PlayWords.say(&"director_tip")
	_actions.add_child(director_pebble)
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
	# The PlayCard's own 16 px pad, as the room and Visuals cards stand their content in (the
	# tiles would otherwise run 4 px from the card's edge).
	events_body = MarginContainer.new()
	events_body.name = "EventsBody"
	events_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	events_body.theme_type_variation = &"DrawerMarginRoomy"
	events_card.add_child(events_body)
	fow_card = PanelContainer.new()
	fow_card.name = "FowCard"
	fow_card.theme_type_variation = &"PlayCard"
	fow_card.custom_minimum_size = Vector2(FOW_W, 0)
	fow_card.visible = false
	add_child(fow_card)
	fow_body = MarginContainer.new()
	fow_body.name = "FowBody"
	fow_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fow_body.theme_type_variation = &"DrawerMarginRoomy"
	fow_card.add_child(fow_body)
	dice_card = PanelContainer.new()
	dice_card.name = "DiceCard"
	dice_card.theme_type_variation = &"PlayCard"
	dice_card.custom_minimum_size = Vector2(DICE_W, 0)
	dice_card.visible = false
	add_child(dice_card)
	dice_body = MarginContainer.new()
	dice_body.name = "DiceBody"
	dice_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dice_body.theme_type_variation = &"DrawerMarginRoomy"
	dice_card.add_child(dice_body)
	initiative_bar = VttInitiativeBar.new()
	add_child(initiative_bar)
	pins_card = PanelContainer.new()
	pins_card.name = "PinsCard"
	pins_card.theme_type_variation = &"PlayCard"
	pins_card.custom_minimum_size = Vector2(PINS_W, 0)
	pins_card.visible = false
	add_child(pins_card)
	pins_body = MarginContainer.new()
	pins_body.name = "PinsBody"
	pins_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pins_body.theme_type_variation = &"DrawerMarginRoomy"
	pins_card.add_child(pins_body)
	director_card = PanelContainer.new()
	director_card.name = "DirectorCard"
	director_card.theme_type_variation = &"PlayCard"
	director_card.custom_minimum_size = Vector2(DIRECTOR_W, 0)
	director_card.visible = false
	add_child(director_card)
	director_body = MarginContainer.new()
	director_body.name = "DirectorBody"
	director_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	director_body.theme_type_variation = &"DrawerMarginRoomy"
	director_card.add_child(director_body)
	# The hint bar rests above the bottom row and Leave, steps out under the Events/Fog/Dice/Pins/
	# Director cards, and keeps sideways clear of the plates column where it reaches down.
	for floor_control: Control in [
		_actions, leave_pebble, events_card, fow_card, dice_card, pins_card, director_card
	]:
		floor_control.add_to_group(InputHints.FLOORS)
	plates.add_to_group(InputHints.OBSTACLES)
	events_card.minimum_size_changed.connect(_layout)
	events_card.visibility_changed.connect(_layout)
	fow_card.minimum_size_changed.connect(_layout)
	fow_card.visibility_changed.connect(_layout)
	dice_card.minimum_size_changed.connect(_layout)
	dice_card.visibility_changed.connect(_layout)
	initiative_bar.minimum_size_changed.connect(_layout)
	initiative_bar.visibility_changed.connect(_layout)
	pins_card.minimum_size_changed.connect(_layout)
	pins_card.visibility_changed.connect(_layout)
	director_card.minimum_size_changed.connect(_layout)
	director_card.visibility_changed.connect(_layout)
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
	if _sections != null and _sections.visible != can_set:
		_sections.visible = can_set
		_layout.call_deferred()


## The time pebble shows only on a map with a sun: an enclosed place (RenderStyle.is_enclosed_look)
## has no time of day, so the pebble is hidden and the Visuals sections take the corner.
func set_time_shown(shown: bool) -> void:
	if time_pebble.visible == shown:
		return
	time_pebble.visible = shown
	_layout.call_deferred()


## The GM's pebbles (Tokens, Fog, Events) show only for the GM.
func set_gm(is_gm: bool) -> void:
	tokens_pebble.visible = is_gm
	fow_pebble.visible = is_gm
	events_pebble.visible = is_gm
	if not is_gm:
		events_card.visible = false
		fow_card.visible = false
	_layout.call_deferred()


## A pebble whose panel or tool is out reads picked (an ink fill); its chevron points down in
## both states, at the panel that hangs under it.
func set_picked(pebble: Pebble, picked: bool) -> void:
	pebble.kind = Pebble.Kind.PICKED if picked else Pebble.Kind.QUIET


## The plate column steps out while the room card stands over it (the card's foot would cut a
## plate through its name), and back when the card goes. Idempotent.
func fade_plates(out: bool) -> void:
	var target := 0.0 if out else 1.0
	if is_equal_approx(plates.modulate.a, target) and _plates_fade == null:
		return
	if _plates_fade != null and _plates_fade.is_valid():
		_plates_fade.kill()
	if not is_inside_tree() or UiMotion.reduced():
		plates.modulate.a = target
		plates.visible = not out
		_plates_fade = null
		return
	plates.visible = true
	_plates_fade = create_tween().set_trans(UiMotion.ARRIVE_TRANS).set_ease(Tween.EASE_OUT)
	_plates_fade.tween_property(plates, "modulate:a", target, UiMotion.STATE_S)
	_plates_fade.tween_callback(func() -> void: plates.visible = not out)
	_plates_fade.tween_callback(func() -> void: _plates_fade = null)


## The GM's Visuals sections, one small pebble each left of the time pebble (which is Sun), for
## `items` (LevelEditPanel.RAIL_ITEMS entries: id, icon, tooltip); a press calls `on_press` with
## the section's id. A pebble is always its icon alone; under keyboard focus its word stands in a
## chip under it (focus_word), and its tooltip always says it.
func add_sections(items: Array, on_press: Callable) -> void:
	_sections = HBoxContainer.new()
	_sections.name = "Sections"
	_sections.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sections.theme_type_variation = &"BoxContainerSnug"
	add_child(_sections)
	for item: Dictionary in items:
		var pebble := Pebble.make("", String(item.icon))
		pebble.name = "Section" + String(item.id).capitalize()
		pebble.hint = String(item.tooltip)
		pebble.pressed.connect(on_press.bind(item.id))
		pebble.focus_entered.connect(_word_section.bind(item.id))
		pebble.focus_exited.connect(_word_section.bind(item.id))
		_sections.add_child(pebble)
		_section_pebbles[item.id] = pebble
	focus_word = PanelContainer.new()
	focus_word.name = "SectionFocusWord"
	focus_word.theme_type_variation = &"TooltipPanel"
	focus_word.mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_word.visible = false
	_focus_label = Label.new()
	_focus_label.theme_type_variation = &"TooltipLabel"
	focus_word.add_child(_focus_label)
	add_child(focus_word)
	_sections.minimum_size_changed.connect(_layout)
	_sections.visible = time_pebble.chevron
	_layout.call_deferred()


## The section pebble of `id`, or null.
func section_pebble(id: StringName) -> Pebble:
	return _section_pebbles.get(id) as Pebble


## Shows or hides section `id`'s pebble (a map that does not offer the section, MapOffer); the row
## closes up round a hidden one. An id with no pebble is ignored.
func set_section_shown(id: StringName, shown: bool) -> void:
	var pebble := section_pebble(id)
	if pebble == null or pebble.visible == shown:
		return
	pebble.visible = shown
	_layout.call_deferred()


## The section on show (&"" for none or Sun) reads picked and wears its word; the others are icons.
func pick_section(id: StringName) -> void:
	_picked_section = id
	for key: StringName in _section_pebbles:
		(_section_pebbles[key] as Pebble).kind = (
			Pebble.Kind.PICKED if key == id else Pebble.Kind.QUIET
		)
		_word_section(key)


## Lays the corners out now rather than at the next idle frame, the section row's pebbles at
## their final places: a card hung under a pebble reads where the pebble ends up, after a picked
## section pebble has widened with its word (the row grows left from the time pebble).
func settle() -> void:
	_layout()
	if _sections != null and _sections.visible:
		_sections.notification(Container.NOTIFICATION_SORT_CHILDREN)


## A section pebble is its icon alone: open, it reads picked and the card's heading under it names
## the section, so a click never widens it (a clicked icon would jump about 80 px). Under
## keyboard focus its word stands in a chip under it (focus_word), never in the pebble, so Tab
## never moves the row either. A click's focus is hidden focus, which has_focus(true) does not
## count.
func _word_section(_id: StringName) -> void:
	_focused_section = null
	for key: StringName in _section_pebbles:
		var pebble := _section_pebbles[key] as Pebble
		if pebble.has_focus(true):
			_focused_section = pebble
	focus_word.visible = _focused_section != null
	if _focused_section != null:
		_focus_label.text = _focused_section.hint
		_place_focus_word()


## The focus chip centered under its pebble, kept on the canvas.
func _place_focus_word() -> void:
	if _focused_section == null or not focus_word.visible:
		return
	var chip := focus_word.get_combined_minimum_size()
	focus_word.size = chip
	var pebble := _focused_section
	var center := _sections.position.x + pebble.position.x + pebble.size.x * 0.5
	var x := clampf(roundf(center - chip.x * 0.5), EDGE, maxf(EDGE, size.x - EDGE - chip.x))
	focus_word.position = Vector2(x, _sections.position.y + pebble.size.y + GAP)


## The rect the compass stands under (CameraCompass.SHELF_GROUP): the time pebble's, in canvas
## units, or an empty rect while the HUD is hidden.
func compass_shelf() -> Rect2:
	if not is_visible_in_tree():
		return Rect2()
	return time_pebble.get_global_rect()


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


## Places the corners: the time pebble top right, the actions bottom center, Leave bottom right;
## the plates get the height between the name pebble and the bottom row.
func _layout() -> void:
	var canvas := size
	if canvas.x <= 0.0:
		return
	var sections := Vector2.ZERO
	if _sections != null and _sections.visible:
		sections = _sections.get_combined_minimum_size()
	# The time words give way before the top row meets the map's name (Interface 150 at 720).
	var name_end := _left.position.x + name_pebble.size.x
	var time_room := canvas.x - EDGE - name_end - GAP * 2.0 - sections.x
	var time_max := clampf(time_room, TIME_MIN, TIME_MAX)
	if not is_equal_approx(time_pebble.max_width, time_max):
		time_pebble.max_width = time_max
	var time_size := time_pebble.get_combined_minimum_size()
	time_pebble.size = time_size
	time_pebble.position = Vector2(canvas.x - EDGE - time_size.x, EDGE)
	# The sections end where the time pebble starts, or at the corner while it is hidden.
	var row_end := time_pebble.position.x - GAP if time_pebble.visible else canvas.x - EDGE
	if sections.x > 0.0:
		_sections.size = sections
		_sections.position = Vector2(row_end - sections.x, EDGE)
		_place_focus_word()
	var leave_size := leave_pebble.get_combined_minimum_size()
	leave_pebble.size = leave_size
	leave_pebble.position = canvas - Vector2(EDGE, EDGE) - leave_size
	var row := _actions.get_combined_minimum_size()
	_actions.size = row
	var actions_max_x := maxf(EDGE, leave_pebble.position.x - GAP - row.x)
	_actions.position = Vector2(
		clampf(roundf((canvas.x - row.x) * 0.5), EDGE, actions_max_x), canvas.y - EDGE - row.y
	)
	if events_card.visible:
		# Centered over its pebble, kept on the canvas, its foot a gap above the row.
		var card := events_card.get_combined_minimum_size()
		card.y = minf(card.y, canvas.y - EDGE * 2.0 - row.y - GAP)
		events_card.size = card
		var center := _actions.position.x + events_pebble.position.x + events_pebble.size.x * 0.5
		var x := clampf(roundf(center - card.x * 0.5), EDGE, canvas.x - EDGE - card.x)
		events_card.position = Vector2(x, _actions.position.y - GAP - card.y)
	if fow_card.visible:
		var card := fow_card.get_combined_minimum_size()
		card.y = minf(card.y, canvas.y - EDGE * 2.0 - row.y - GAP)
		fow_card.size = card
		var center := _actions.position.x + fow_pebble.position.x + fow_pebble.size.x * 0.5
		var x := clampf(roundf(center - card.x * 0.5), EDGE, canvas.x - EDGE - card.x)
		fow_card.position = Vector2(x, _actions.position.y - GAP - card.y)
	if dice_card.visible:
		var card := dice_card.get_combined_minimum_size()
		card.y = minf(card.y, canvas.y - EDGE * 2.0 - row.y - GAP)
		dice_card.size = card
		var center := _actions.position.x + dice_pebble.position.x + dice_pebble.size.x * 0.5
		var x := clampf(roundf(center - card.x * 0.5), EDGE, canvas.x - EDGE - card.x)
		dice_card.position = Vector2(x, _actions.position.y - GAP - card.y)
	if pins_card.visible:
		var card := pins_card.get_combined_minimum_size()
		card.y = minf(card.y, canvas.y - EDGE * 2.0 - row.y - GAP)
		pins_card.size = card
		var center := _actions.position.x + pins_pebble.position.x + pins_pebble.size.x * 0.5
		var x := clampf(roundf(center - card.x * 0.5), EDGE, canvas.x - EDGE - card.x)
		pins_card.position = Vector2(x, _actions.position.y - GAP - card.y)
	if director_card.visible:
		var card := director_card.get_combined_minimum_size()
		card.y = minf(card.y, canvas.y - EDGE * 2.0 - row.y - GAP)
		director_card.size = card
		var center := (
			_actions.position.x + director_pebble.position.x + director_pebble.size.x * 0.5
		)
		var x := clampf(roundf(center - card.x * 0.5), EDGE, canvas.x - EDGE - card.x)
		director_card.position = Vector2(x, _actions.position.y - GAP - card.y)
	var top := EDGE + Pebble.HEIGHT + GAP
	if initiative_bar.visible:
		var bar_sz := initiative_bar.get_combined_minimum_size()
		bar_sz.x = minf(bar_sz.x, canvas.x - EDGE * 2.0)
		bar_sz.y = minf(bar_sz.y, canvas.y - top - row.y - EDGE - GAP * 2.0)
		initiative_bar.size = bar_sz
		var bar_x := clampf(
			roundf((canvas.x - bar_sz.x) * 0.5), EDGE, maxf(EDGE, canvas.x - EDGE - bar_sz.x)
		)
		initiative_bar.position = Vector2(bar_x, top)
	plates.fit_height(maxf(canvas.y - top - (EDGE + Pebble.HEIGHT + GAP * 2.0), Plate.HEAD_H))
	if is_inside_tree():
		get_tree().call_group(CameraCompass.GROUP, &"on_drawers_moved")
