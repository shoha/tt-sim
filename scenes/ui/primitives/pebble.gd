class_name Pebble
extends Button

## The mix's one control form (docs/THEME_GUIDE.md "UI Primitives"; plan 2026-11-30-ui-mix-build
## card 2): a 40 px pill with an optional 20 px icon, its words, an optional count chip and an
## optional chevron. Every screen composes these rather than drawing its own control.
##
## Model. The pill is the Button's own stylebox, picked by `kind` (Pebble, PebblePrimary,
## PebblePicked, PebbleGhost, PebbleQuiet in themes/painted_theme_pebbles.gd), so hover, press,
## disabled and the focus ring come from the theme. The row inside is laid out here by hand:
## the words sit on the pebble's middle by Urbanist's cap height (0.70 em), not by their label's
## box, so every pebble's words stand at the same optical height. The pebble is as wide as its
## row, held between `min_width` and `max_width`; past the cap the words end in an ellipsis and
## the whole text moves to the tooltip, so a long name never pushes the layout.
##
## Rules: setters are silent (no signal fires but the Button's own on a click); the words' and
## the icon's colors follow the kind and `disabled` at draw time from roles, never literals.

enum Kind { QUIET, PRIMARY, PICKED, GHOST, DESK }

const VARIATIONS := {
	Kind.QUIET: &"Pebble",
	Kind.PRIMARY: &"PebblePrimary",
	Kind.PICKED: &"PebblePicked",
	Kind.GHOST: &"PebbleGhost",
	Kind.DESK: &"PebbleQuiet",
}
## The pill's height, its side room, the icon and the gap between the row's pieces (the mock's
## PILL_H, 18, ICON and 8).
const HEIGHT := 40.0
const PAD := 18.0
const ICON := 20.0
const GAP := 8.0
const CHEVRON := 16.0
## Urbanist's cap height in em (the theme kit's CAP_URBANIST).
const CAP := 0.70

@export var kind: Kind = Kind.QUIET:
	set(value):
		kind = value
		_sync_plate()
		_refit()

## The words. (Button.text stays empty: the row draws them.)
@export var words: String = "":
	set(value):
		words = value
		if _words:
			_words.text = value
		_refit()

## A Tabler icon name (assets/icons/ui/), or "" for none.
@export var icon_name: String = "":
	set(value):
		icon_name = value
		if _icon:
			_icon.texture = IconButton.load_icon(value)
			_icon.visible = _icon.texture != null
		_refit()

@export var min_width: float = 0.0:
	set(value):
		min_width = value
		_refit()

## The widest the pebble grows (0: no cap); past it the words end in an ellipsis.
@export var max_width: float = 0.0:
	set(value):
		max_width = value
		_refit()

## The count chip's number, or -1 for no chip.
@export var count: int = -1:
	set(value):
		count = value
		if _count:
			_count.visible = value >= 0
			_count_label.text = str(value)
		_refit()

## The tooltip while the words are whole (an action's key, "Undo Raise (Ctrl+Z)"); a cut pebble's
## tooltip is its whole words. Set this, not tooltip_text, which every refit rewrites.
@export var hint: String = "":
	set(value):
		hint = value
		_refit()

## Whether a chevron ends the row, and whether it points down (open) rather than right.
@export var chevron: bool = false:
	set(value):
		chevron = value
		if _chevron:
			_chevron.visible = value
		_refit()
@export var chevron_down: bool = false:
	set(value):
		chevron_down = value
		if _chevron:
			_chevron.rotation = PI * 0.5 if value else 0.0

## The pebble lies on the desk's wood (DeskRule.mark sets it): disabled, it keeps a flat plate of
## the sheet's paper (its kind's <kind>OnDesk variation) instead of the hollow form, whose grain
## showed through its words (ruling 1, round 4). On the sheet and the parchment it stays hollow.
@export var on_desk: bool = false:
	set(value):
		on_desk = value
		_sync_plate()

## Words the pebble keeps room for, set in the strong face (a pebble whose words grow with its
## state: Save keeps "Save . Unsaved"'s width while saved, so the row beside it never moves at the
## first edit). Shorter words stand centered in that room. "" for none.
@export var reserve: String = "":
	set(value):
		reserve = value
		_refit()

var _icon: TextureRect
var _words: Label
var _count: PanelContainer
var _count_label: Label
var _chevron: TextureRect


func _init() -> void:
	theme_type_variation = VARIATIONS[kind]
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_icon = _glyph("Icon", ICON)
	_icon.visible = false
	_words = Label.new()
	_words.name = "Words"
	_words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_words.theme_type_variation = &"PebbleWords"
	_words.clip_text = true
	_words.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	add_child(_words)
	_count = PanelContainer.new()
	_count.name = "Count"
	_count.theme_type_variation = &"PebbleCount"
	_count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_count.visible = false
	_count_label = Label.new()
	_count_label.theme_type_variation = &"PebbleCountLabel"
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_count.add_child(_count_label)
	add_child(_count)
	_chevron = _glyph("Chevron", CHEVRON)
	_chevron.texture = IconButton.load_icon("chevron-right")
	_chevron.pivot_offset = Vector2(CHEVRON, CHEVRON) * 0.5
	_chevron.visible = false
	resized.connect(_layout)
	# The words and the count are measured with their own theme, which reaches them after the
	# pebble's ENTER_TREE and changes again when _draw picks the words' variation: refit on each,
	# or the pebble keeps the width of the engine's default font and cuts its words (UI mix
	# card 2 round 2: "Settin...", "Start pl...", a 60 px count chip). Deferred: a Control emits
	# theme_changed before it refreshes its own font cache, so a refit in the signal measures
	# the font it had.
	_words.theme_changed.connect(_refit, CONNECT_DEFERRED)
	_count_label.theme_changed.connect(_refit, CONNECT_DEFERRED)


## A pebble of `kind` with `text` and an optional icon, ready to add.
static func make(text: String, icon: String = "", pebble_kind: Kind = Kind.QUIET) -> Pebble:
	var pebble := Pebble.new()
	pebble.kind = pebble_kind
	pebble.words = text
	pebble.icon_name = icon
	return pebble


## True while the words are cut by `max_width` (their whole text is then the tooltip).
func is_cut() -> bool:
	return _words_room() + 0.5 < _words_width()


## The words' label (tests and probes read its rect).
func words_label() -> Label:
	return _words


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED or what == NOTIFICATION_ENTER_TREE:
		_refit()


## The kind's variation, or its <kind>OnDesk twin (disabled is the paper plate) on the desk for
## the kinds the desk allows.
func _sync_plate() -> void:
	var variation: StringName = VARIATIONS[kind]
	if on_desk and kind != Kind.GHOST:
		variation = StringName(String(variation) + "OnDesk")
	if theme_type_variation != variation:
		theme_type_variation = variation


func _draw() -> void:
	# The words and glyphs follow the kind and disabled (Button redraws on either change).
	var variation := _words_variation()
	if disabled:
		variation = &"PebbleWordsOffDesk" if _on_plate() else &"PebbleWordsOff"
	if _words.theme_type_variation != variation:
		_words.theme_type_variation = variation
	var tint := ThemeColors.of(self, _ink_role())
	if disabled and _on_plate():
		tint = ThemeColors.PAPER_ROLES[ThemeColors.TEXT_OFF]
	_icon.self_modulate = tint
	_chevron.self_modulate = tint


## Whether a disabled self is the desk's plate (an OnDesk twin), whose words and glyph take the
## sheet's off ink on either leaf.
func _on_plate() -> bool:
	return String(theme_type_variation).ends_with("OnDesk")


func _words_variation() -> StringName:
	match kind:
		Kind.PRIMARY:
			return &"PebbleWordsStrong"
		Kind.PICKED:
			return &"PebbleWordsOn"
	return &"PebbleWords"


func _ink_role() -> StringName:
	if disabled:
		return ThemeColors.TEXT_OFF
	match kind:
		Kind.PRIMARY:
			return ThemeColors.ON_ACCENT
		Kind.PICKED:
			return ThemeColors.ON_SELECTED
	return ThemeColors.TEXT


func _glyph(glyph_name: String, side: float) -> TextureRect:
	var glyph := TextureRect.new()
	glyph.name = glyph_name
	glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glyph.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	glyph.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	glyph.size = Vector2(side, side)
	add_child(glyph)
	return glyph


func _words_width() -> float:
	var font := _words.get_theme_font(&"font")
	var px := _words.get_theme_font_size(&"font_size")
	return ceilf(font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x)


## The width `reserve` takes in the strong face (PebbleWordsStrong), 0 for none.
func _reserve_width() -> float:
	if reserve.is_empty():
		return 0.0
	var font := _words.get_theme_font(&"font", &"PebbleWordsStrong")
	var px := _words.get_theme_font_size(&"font_size", &"PebbleWordsStrong")
	return ceilf(font.get_string_size(reserve, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x)


## The side room: PAD round words, or a round 40 px pebble round an icon alone.
func _pad() -> float:
	return (HEIGHT - ICON) * 0.5 if words.is_empty() and _icon.visible else PAD


## Everything in the row but the words, side room included.
func _fixed_width() -> float:
	var w := _pad() * 2.0
	if _icon.visible:
		w += ICON + (0.0 if words.is_empty() else GAP)
	if _count.visible:
		w += _count.get_combined_minimum_size().x + GAP
	if _chevron.visible:
		w += CHEVRON + GAP
	return w


func _natural_width() -> float:
	var w := _fixed_width() + maxf(_words_width(), _reserve_width())
	w = maxf(w, min_width)
	if max_width > 0.0:
		w = minf(w, max_width)
	return w


func _words_room() -> float:
	return maxf(size.x, _natural_width()) - _fixed_width()


func _refit() -> void:
	if _words == null:
		return
	custom_minimum_size = Vector2(_natural_width(), HEIGHT)
	tooltip_text = words if is_cut() else hint
	_layout()


func _layout() -> void:
	if _words == null:
		return
	var mid := size.y * 0.5
	var room := _words_room()
	# Room past the words (a reserve, a min_width): the row stands centered in it, unless a chevron
	# ends it at the far side.
	var slack := 0.0 if _chevron.visible else maxf(room - _words_width(), 0.0)
	room -= slack
	var x := _pad() + slack * 0.5
	if _icon.visible:
		_icon.position = Vector2(x, mid - ICON * 0.5)
		x += ICON + (0.0 if words.is_empty() else GAP)
	var font := _words.get_theme_font(&"font")
	var px := _words.get_theme_font_size(&"font_size")
	# The label's top so its capitals' middle is the pebble's middle.
	var top := mid + CAP * px * 0.5 - font.get_ascent(px)
	_words.position = Vector2(x, roundf(top))
	_words.size = Vector2(room, _words.get_combined_minimum_size().y)
	x += room
	if _count.visible:
		var chip := _count.get_combined_minimum_size()
		_count.position = Vector2(x + GAP, mid - chip.y * 0.5)
		_count.size = chip
		x += GAP + chip.x
	if _chevron.visible:
		_chevron.position = Vector2(x + GAP, mid - CHEVRON * 0.5)

