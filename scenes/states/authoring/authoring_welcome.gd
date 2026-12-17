class_name AuthoringWelcome
extends PanelContainer

## The card a newcomer sees the first time they open map building: what to do for a first stroke,
## in two lines, and one quiet button to put it away. It stands in the board's top right corner,
## under the column of the action pebbles and the camera compass (the compass places it, never
## over it: CameraCompass.BELOW_GROUP), fades in, and goes for good the first time the author
## makes an edit or presses Got it: the choice is saved in the
## settings file (UiPreferences.load_authoring_welcome_done), so it is never shown again, and it
## never blocks a click. docs/UI_TASTE.md "Re-showing dismissed onboarding" is an anti-pattern.
##
## The same card says once, each time such a map is opened, that an older map saved without a
## terrain section has fixed ground and water (TerraEditor.fixed_reason; show_for): that is the
## map's state, not a first-run hint, so it shows on every open and its Got it saves nothing.
## Sculpt, Paint and Water are disabled on the rail there with the reason as their tooltip. When a
## newcomer opens such a map, the one card carries both: the older-map title and note, then the
## first-stroke line and the keys of the tools that work, and putting it away saves the
## first-strokes choice as usual. Two cards never stack.

## The card was put away, by the button or by the author's first edit.
signal dismissed

const TITLE := "Your first strokes"
const BODY := "Pick Biome or Place on the left, then drag across the map to paint it."
## The first-strokes body on a fresh enclosed map, which opens as rock with one seed room carved
## (AuthoringController.start_enclosed) and Rooms in hand.
const ENCLOSED_BODY := (
	"Drag across the rock to carve your next room, then Place stones and rubble on its floor."
)
const KEYS := "Keys %s pick a tool; F1 lists all."
const BUTTON := "Got it"
## The card's title and note on an older map whose ground and water are fixed.
const FIXED_TITLE := "An older map"
const FIXED_BODY := (
	"This map is from an older version, so its ground and water can't be reshaped."
	+ " Biome, Place, Build and Fire still work."
)
## The card's widest, so its wrapped lines stay short.
const MAX_WIDTH := 340.0
## Its distance from the top edge of the screen until the compass places it: in the board's top
## right corner, where it covers neither the middle of the board nor the drawer.
const TOP_MARGIN := 150.0
## Its distance from the right edge of the window.
const RIGHT_MARGIN := 24.0
## The step between the compass's foot and the card, once the compass has placed itself.
const BELOW_COMPASS_GAP := 12.0

var _fade: Tween
var _in_parchment := false
## Whether the card on show carries the first-strokes lines, so putting it away saves that choice.
var _first_strokes := false
var _title: Label
var _fixed_body: Label
var _body: Label
var _keys: Label


func _init() -> void:
	name = "AuthoringWelcome"
	add_to_group(CameraCompass.BELOW_GROUP)
	theme_type_variation = &"Card"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(MAX_WIDTH, 0)
	set_anchors_preset(Control.PRESET_TOP_RIGHT)
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	offset_top = TOP_MARGIN
	offset_right = -RIGHT_MARGIN
	offset_left = -RIGHT_MARGIN - MAX_WIDTH
	var column := VBoxContainer.new()
	column.theme_type_variation = &"BoxContainerSnug"
	add_child(column)
	_title = Label.new()
	_title.name = "WelcomeTitle"
	_title.text = TITLE
	_title.theme_type_variation = &"Heading"
	column.add_child(_title)
	_fixed_body = _line("WelcomeFixed", FIXED_BODY, &"Body")
	_fixed_body.visible = false
	column.add_child(_fixed_body)
	_body = _line("WelcomeBody", BODY, &"Body")
	column.add_child(_body)
	_keys = _line("WelcomeKeys", keys_line(), &"Caption")
	column.add_child(_keys)
	# A quiet ghost pebble, the one control form of map building (plain words would not read as a
	# button).
	var button := Pebble.make(BUTTON, "", Pebble.Kind.GHOST)
	button.name = "WelcomeDismiss"
	button.size_flags_horizontal = Control.SIZE_SHRINK_END
	button.pressed.connect(dismiss)
	column.add_child(button)


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and not _in_parchment:
		_take_parchment()


## The card takes the rail's parchment, one paper with the rest of map building (the sheet's
## near-white would make it the brightest thing on screen). An override notifies a theme
## change itself, so the flag stops the second pass.
func _take_parchment() -> void:
	_in_parchment = true
	remove_theme_stylebox_override(&"panel")
	var card := get_theme_stylebox(&"panel").duplicate() as StyleBoxFlat
	if card != null:
		card.bg_color = ThemeColors.of(self, ThemeColors.SURFACE_RAISED)
		add_theme_stylebox_override(&"panel", card)
	_in_parchment = false


## The keys line: each rail tool's letter in rail order ("Keys B P T K H U F pick a tool; F1 lists
## all."), the same keys the rail's corners, its tooltips and F1 show. `fixed`: the map's ground
## and water are fixed, so the tools that edit them (ToolDescriptor.edits_ground), whose rail items
## are disabled, are left out ("Keys B P U F ..."); so are the tools the map's `offer` (MapOffer)
## leaves out or greys (an enclosed map: "Keys P K U L ...").
static func keys_line(fixed: bool = false, offer: MapOffer = null) -> String:
	var letters: PackedStringArray = []
	for tool in ToolRegistry.rail_tools(ToolDescriptor.AUTHORING):
		if tool.shortcut_label() == "" or (fixed and tool.edits_ground):
			continue
		if offer != null and not offer.offers(tool.id):
			continue
		letters.append(tool.shortcut_label())
	return KEYS % " ".join(letters)


## Shows the card for the map just opened: on an older map whose ground and water are fixed
## (`fixed`) its note, every time, with the first-strokes lines below it for a newcomer; on any
## other map the first-strokes card unless this user has put it away before. On a fresh enclosed
## map (`enclosed`: a block of rock, the Rooms tool in hand) the first stroke carves a room, so the
## body says that (ENCLOSED_BODY). The keys line names the tools the map's `offer` lets the author
## pick (keys_line). True when showing.
func show_for(fixed: bool, enclosed: bool = false, offer: MapOffer = null) -> bool:
	_first_strokes = not UiPreferences.load_authoring_welcome_done()
	if not fixed and not _first_strokes:
		return false
	_title.text = FIXED_TITLE if fixed else TITLE
	_fixed_body.visible = fixed
	_body.text = ENCLOSED_BODY if enclosed else BODY
	_body.visible = _first_strokes
	_keys.visible = _first_strokes
	_keys.text = keys_line(fixed, offer)
	if _fade != null and _fade.is_valid():
		_fade.kill()
	visible = true
	modulate.a = 0.0
	var compass := get_tree().get_first_node_in_group(CameraCompass.GROUP) as CameraCompass
	if compass != null:
		stand_below_compass(Rect2(compass.target, compass.size))
	_fade = create_tween()
	_fade.tween_property(self, "modulate:a", 1.0, UiMotion.fade_s(UiMotion.ENTRANCE_S))
	return true


## Stands the card BELOW_COMPASS_GAP under the camera compass's `rect` (canvas units), never under
## it; the compass calls this each time it is placed (CameraCompass.BELOW_GROUP).
func stand_below_compass(rect: Rect2) -> void:
	offset_top = maxf(rect.end.y + BELOW_COMPASS_GAP, 0.0)


## Puts the card away, and for good when it carried the first-strokes lines (saved). Does nothing
## when it is not showing.
func dismiss() -> void:
	if not visible:
		return
	if _first_strokes:
		UiPreferences.save_authoring_welcome_done(true)
	if _fade != null and _fade.is_valid():
		_fade.kill()
	_fade = create_tween()
	_fade.tween_property(self, "modulate:a", 0.0, UiMotion.fade_s(UiMotion.PANEL_OUT_S))
	_fade.finished.connect(func() -> void: visible = false, CONNECT_ONE_SHOT)
	dismissed.emit()


func _line(line_name: String, text: String, variation: StringName) -> Label:
	var label := Label.new()
	label.name = line_name
	label.text = text
	label.theme_type_variation = variation
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label
