class_name IconButton
extends Button

## Flat, icon-only button. Icons are looked up by Tabler name under ICON_DIR
## and tinted by the theme's icon colour states (IconButton / IconButtonActive
## variations), so a white SVG takes hover, pressed and active colours with no
## per-instance colour code. Hover and press motion runs on
## offset_transform_scale so containers never relayout mid-animation.

const ICON_DIR := "res://assets/icons/ui/"
const BADGE_SIZE := 8.0
const BADGE_MARGIN := 2.0

static var _warned_icons: Dictionary = {}

## Tabler icon name without extension, e.g. "cloud-rain".
@export var icon_name: String = "":
	set(value):
		icon_name = value
		_refresh_icon()

## Active items use "<name>-filled.svg" when it exists, otherwise the outline
## icon with the IconButtonActive tint.
@export var active: bool = false:
	set(value):
		active = value
		_refresh_icon()

## On a picture: the button sits on a small paper disc (IconButtonDisc), so it reads over
## any image (a level card's overflow menu).
@export var disc: bool = false:
	set(value):
		disc = value
		_refresh_icon()

## A map tool's glyph: larger (the RailIcon variations; a 26 px cap, not 20), on a pebble too
## with `pebble` (the tool rail: RailPebble).
@export var rail_glyph: bool = false:
	set(value):
		rail_glyph = value
		_refresh_icon()

## A bare rail's glyph: 24 px rather than 20 (the RailGlyph variations), so its strokes keep
## their weight at 720 (IconRail's items that are not on pebbles).
@export var heavy_glyph: bool = false:
	set(value):
		heavy_glyph = value
		_refresh_icon()

## A labelled rail item's glyph (a heavy glyph over its word, the Settings tabs): it draws no
## focus ring of its own (RailTabGlyph); its IconRail draws one outside the whole item.
@export var tab_item: bool = false:
	set(value):
		tab_item = value
		_refresh_icon()

## A labelled tab whose rail marks the pick itself in a sunken well (IconRail.PickLook.WELL): the
## glyph keeps its ink rest look while active, with no ink pebble of its own.
@export var quiet_pick: bool = false:
	set(value):
		quiet_pick = value
		_refresh_icon()

## The glyph on a parchment pebble of its own (IconPebble: the map tools' Undo, Redo and Save).
@export var pebble: bool = false:
	set(value):
		pebble = value
		_refresh_icon()

## The pebble as the screen's one "do": sunflower under an ink glyph (IconPrimary: Save while
## the map has unsaved changes).
@export var primary: bool = false:
	set(value):
		primary = value
		_refresh_icon()

## Small accent dot at the top-right corner (unsaved changes etc).
@export var badge: bool = false:
	set(value):
		badge = value
		if _badge:
			_badge.visible = value

var _tween: Tween
var _badge: Panel
var _hovered: bool = false


func _ready() -> void:
	flat = true
	text = ""
	icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	offset_transform_enabled = true
	_build_badge()
	_refresh_icon()
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	button_down.connect(_on_button_down)
	button_up.connect(_on_button_up)


## Resolve an icon texture by Tabler name. Returns null and warns once per
## name when the file is missing, so a typo degrades to an empty button.
static func load_icon(tabler_name: String) -> Texture2D:
	if tabler_name.is_empty():
		return null
	var path := ICON_DIR + tabler_name + ".svg"
	if not ResourceLoader.exists(path):
		if not _warned_icons.has(tabler_name):
			_warned_icons[tabler_name] = true
			push_warning("IconButton: missing icon %s" % path)
		return null
	return load(path)


func _refresh_icon() -> void:
	if not is_node_ready():
		return
	var marked := active and not (tab_item and quiet_pick)
	if marked:
		if rail_glyph:
			theme_type_variation = &"RailIconActive"
		elif tab_item:
			theme_type_variation = &"RailTabGlyphActive"
		else:
			theme_type_variation = &"RailGlyphActive" if heavy_glyph else &"IconButtonActive"
	elif primary:
		theme_type_variation = &"IconPrimary"
	elif pebble:
		theme_type_variation = &"RailPebble" if rail_glyph else &"IconPebble"
	elif rail_glyph:
		theme_type_variation = &"RailIcon"
	elif tab_item:
		theme_type_variation = &"RailTabGlyph"
	elif heavy_glyph:
		theme_type_variation = &"RailGlyph"
	else:
		theme_type_variation = &"IconButtonDisc" if disc else &"IconButton"
	# A flat button draws no stylebox at all, so the disc never showed: a disc, a pebble and the
	# picked ink pebble are not flat, and their fill shows at rest.
	flat = not (disc or marked or pebble or primary)
	var key := get_node_or_null(^"ItemKey") as Label
	if key != null:
		key.theme_type_variation = &"RailKeyActive" if marked else &"RailKey"
	# A word inside the button (Unsaved under Save) reads in ink on a filled pebble.
	var word := get_node_or_null(^"ItemCaption") as Label
	if word != null:
		word.theme_type_variation = &"RailKey" if primary else &"RailNote"
	var filled_path := ICON_DIR + icon_name + "-filled.svg"
	if active and not icon_name.is_empty() and ResourceLoader.exists(filled_path):
		icon = load(filled_path)
	else:
		icon = load_icon(icon_name)


func _build_badge() -> void:
	_badge = Panel.new()
	_badge.name = "Badge"
	_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_badge.theme_type_variation = &"Badge"
	_badge.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_badge.offset_left = -BADGE_SIZE - BADGE_MARGIN
	_badge.offset_top = BADGE_MARGIN
	_badge.offset_right = -BADGE_MARGIN
	_badge.offset_bottom = BADGE_MARGIN + BADGE_SIZE
	_badge.visible = badge
	add_child(_badge)


func _on_mouse_entered() -> void:
	_hovered = true
	_scale_to(Constants.UI_HOVER_SCALE, Constants.ANIM_HOVER_IN, UiMotion.ARRIVE_TRANS)


func _on_mouse_exited() -> void:
	_hovered = false
	_scale_to(Vector2.ONE, Constants.ANIM_HOVER_OUT, Tween.TRANS_CUBIC)


func _on_button_down() -> void:
	_scale_to(Constants.UI_PRESS_SCALE, Constants.ANIM_PRESS, Tween.TRANS_CUBIC)


func _on_button_up() -> void:
	var target := Constants.UI_HOVER_SCALE if _hovered else Vector2.ONE
	_scale_to(target, Constants.ANIM_HOVER_IN, UiMotion.ARRIVE_TRANS)


func _scale_to(target: Vector2, duration: float, trans: Tween.TransitionType) -> void:
	if disabled:
		if _tween and _tween.is_valid():
			_tween.kill()
		_tween = null
		offset_transform_scale = Vector2.ONE
		return
	_tween = UiMotion.scale_to(self, _tween, target, duration, trans)
