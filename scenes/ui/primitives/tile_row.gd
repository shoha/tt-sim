class_name TileRow
extends HFlowContainer

## Equal-size selectable tiles (icon above a caption label) for enums of ten or
## fewer options. Single-select by default (one ButtonGroup); [member
## multi_select] makes every tile an independent toggle. Signals fire only for
## user clicks; [method select] and [method set_tile_on] are silent so panes can
## sync from state without feedback. Set [member columns] to fill the row width
## with up to that many tiles per line. Labels are never clipped mid-letter
## (docs/UI_TASTE.md T6): a row too narrow for its longest label at that count
## takes fewer, balanced columns (six landforms become two lines of three), and a
## label that still does not fit ends in an ellipsis with the full name in its
## tooltip.

signal selection_changed(id: StringName)
signal tile_toggled(id: StringName, on: bool)

## Pointer entered / left a tile. Hosts use these for previews; they never
## change the selection, never fire from programmatic calls, and stay silent
## for disabled tiles (nothing to preview that cannot be picked).
signal tile_hovered(id: StringName)
signal tile_unhovered(id: StringName)

## The host's own tooltip, kept so a truncated label can put its full name in front.
const TOOLTIP_META := &"tile_tooltip"
## A tile's own variation while it is marked TileChosenOff (_mark_chosen_off).
const OWN_VARIATION_META := &"tile_own_variation"

@export var multi_select: bool = false
@export var tile_min_size := Vector2(64, 56)

## Tiles per line when greater than zero: every tile is widened to an equal
## share of the row, so the row wraps at this count (fewer when the longest
## label would not fit, see fitted_columns) and fills its width. Zero keeps the
## natural flow (tile_min_size widths).
@export var columns: int = 0:
	set(value):
		columns = value
		_fit_columns()

## Tile icons are pictures (biome thumbnails, surface swatches) rather than tinted glyphs:
## drawn at their own size and untinted in every state. The Tile variation otherwise caps
## icons at 24 px and tints them like the white Tabler icons.
@export var photo_icons: bool = false
## Photo icons fill the tile above its label, as wide as the tile allows at their own aspect
## (Button.expand_icon), for pictures painted as wide strips; the tile's height is then
## tile_min_size's alone, and every picture of a row with [member columns] is drawn in one box
## that keeps the label clear of the pick ring (picture_box).
@export var photo_fill: bool = false
## Labels may break between words onto further lines: a row with [member columns] then fits its
## count by its widest word rather than its longest label (five village characters on one line,
## "Hill fort / village"), and tile_min_size's height should hold the lines.
@export var wrap_labels: bool = false
## The least room, in pixels, each side of a tile's label (0: the Tile style's own padding). A row
## whose labels would come closer to their rims takes fewer, wider columns.
@export var label_side_pad: float = 0.0
## Labels keep to one line and end in an ellipsis, the full name in the tooltip, and the picture
## alone sets the width a column needs, so a long name never drops a column or adds a line (the
## Paint swatches: "Forest floor litter" wraps to a second line the window cuts).
@export var one_line_labels: bool = false

var selected: StringName = &""

## The room between two tiles on a line, set before the row enters the tree. A row whose words
## share a fixed width tightly (the village's five boundaries) takes a little less.
var gap := 6

var _tiles: Dictionary = {}
var _tweens: Dictionary = {}
var _group: ButtonGroup


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("h_separation", gap)
	add_theme_constant_override("v_separation", 6)
	resized.connect(_fit_columns)


func add_tile(
	id: StringName,
	label: String,
	icon_name: String = "",
	tooltip: String = "",
	icon_texture: Texture2D = null
) -> Button:
	var tile := Button.new()
	# Node names cannot be empty (Godot errors on set_name("")); a sentinel
	# "no selection" tile (e.g. SkyPane's "None" sky) legitimately has id == "".
	tile.name = String(id) if not String(id).is_empty() else "Tile%d" % get_child_count()
	tile.text = label
	tile.toggle_mode = true
	# A picture tile's pick is a card's, an ink ring; a word tile's the small controls' ink fill.
	tile.theme_type_variation = &"PictureTile" if photo_icons else &"Tile"
	tile.custom_minimum_size = tile_min_size
	tile.icon = icon_texture if icon_texture else IconButton.load_icon(icon_name)
	if photo_icons and icon_texture == null:
		# A picture tile always shows a picture: with none, the placeholder.
		tile.icon = PlaceholderPicture.make(label, placeholder_size(tile_min_size))
	tile.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tile.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
	tile.tooltip_text = tooltip
	tile.set_meta(TOOLTIP_META, tooltip)
	tile.focus_mode = Control.FOCUS_NONE
	tile.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	tile.set_meta("ui_silent", true)
	tile.offset_transform_enabled = true
	if photo_icons and tile.icon:
		_cap_icon(tile, tile.icon.get_width())
		tile.expand_icon = photo_fill
		untint(tile)
		# Disabled, the picture fades toward the paper (the theme's PictureTile); the pick
		# ring lies over its frame.
		PickRingOverlay.attach(tile)
	if not multi_select:
		if not _group:
			_group = ButtonGroup.new()
			_group.allow_unpress = false
		tile.button_group = _group
	tile.toggled.connect(_on_tile_toggled.bind(id))
	tile.mouse_entered.connect(_on_tile_hover.bind(id, true))
	tile.mouse_exited.connect(_on_tile_hover.bind(id, false))
	add_child(tile)
	_tiles[id] = tile
	_fit_columns()
	return tile


## Draws `tile`'s icon in its own colors in every enabled state: a picture, not a glyph the theme
## tints with its ink (a word tile carrying a painted sky would read near-black).
static func untint(tile: Button) -> void:
	for state in [
		"icon_normal_color",
		"icon_hover_color",
		"icon_pressed_color",
		"icon_hover_pressed_color",
		"icon_focus_color",
	]:
		tile.add_theme_color_override(state, Color.WHITE)


## The placeholder picture's size in a tile of `tile_size`: the tile's width less its pads, half
## its height (a wide strip, as the biome thumbnails are). Pure.
static func placeholder_size(tile_size: Vector2) -> Vector2i:
	return Vector2i(maxi(int(tile_size.x) - 8, 24), maxi(int(tile_size.y * 0.5), 16))


func has_tile(id: StringName) -> bool:
	return _tiles.has(id)


## Tile `id`'s rectangle on the screen (its hover scale not counted), or an empty rectangle for
## an id that is not here. A host places a hover card beside it.
func tile_global_rect(id: StringName) -> Rect2:
	if not _tiles.has(id):
		return Rect2()
	return (_tiles[id] as Button).get_global_rect()


## Single-select sync without signals.
func select(id: StringName) -> void:
	selected = id
	for tile_id in _tiles:
		_tiles[tile_id].set_pressed_no_signal(tile_id == id)
		_mark_chosen_off(_tiles[tile_id])


## Shows no tile picked, without signals (the brush a pane belongs to was put down): the next
## pick of any tile, the one that was picked before included, is a selection change again.
func clear_selection() -> void:
	selected = &""
	for tile_id in _tiles:
		_tiles[tile_id].set_pressed_no_signal(false)
		_mark_chosen_off(_tiles[tile_id])


## Multi-select sync without signals.
func set_tile_on(id: StringName, on: bool) -> void:
	if _tiles.has(id):
		_tiles[id].set_pressed_no_signal(on)


func is_on(id: StringName) -> bool:
	return _tiles.has(id) and _tiles[id].button_pressed


func set_tile_visible(id: StringName, tile_visible: bool) -> void:
	if _tiles.has(id):
		_tiles[id].visible = tile_visible


## Disables tile `id` (true) or enables it: a disabled tile is drawn off and cannot be picked;
## give it a tooltip that says why (set_tile_tooltip). The picked tile keeps its mark while
## disabled, muted (TileChosenOff), so the choice that comes back still reads.
func set_tile_disabled(id: StringName, off: bool) -> void:
	if _tiles.has(id):
		(_tiles[id] as Button).disabled = off
		_mark_chosen_off(_tiles[id])


## Tile `tile` in TileChosenOff while it is both picked and disabled, else in its own
## variation (Tile, or one a pane gave it), kept in its meta while it is marked.
static func _mark_chosen_off(tile: Button) -> void:
	var chosen_off := tile.disabled and tile.button_pressed
	var marked := tile.theme_type_variation == &"TileChosenOff"
	if chosen_off and not marked:
		tile.set_meta(OWN_VARIATION_META, tile.theme_type_variation)
		tile.theme_type_variation = &"TileChosenOff"
	elif marked and not chosen_off:
		tile.theme_type_variation = tile.get_meta(OWN_VARIATION_META, &"Tile")


## Whether tile `id` is drawn as the picked tile of a disabled row (TileChosenOff).
func is_chosen_off(id: StringName) -> bool:
	return _tiles.has(id) and (_tiles[id] as Button).theme_type_variation == &"TileChosenOff"


## Replaces tile `id`'s tooltip (a disabled tile's says why). Kept as the tile's own, so a
## refit (a resize) keeps it rather than restoring the one add_tile gave.
func set_tile_tooltip(id: StringName, tooltip: String) -> void:
	if not _tiles.has(id):
		return
	var tile: Button = _tiles[id]
	tile.set_meta(TOOLTIP_META, tooltip)
	tile.tooltip_text = tooltip
	_fit_columns()


func _on_tile_toggled(pressed: bool, id: StringName) -> void:
	if multi_select:
		AudioManager.play(&"tick")
		tile_toggled.emit(id, pressed)
		return
	# The group unpresses the previous tile with its own toggled(false); only
	# the newly pressed tile is a selection change.
	if not pressed or id == selected:
		return
	selected = id
	AudioManager.play(&"tick")
	selection_changed.emit(id)


func _on_tile_hover(id: StringName, entered: bool) -> void:
	var tile: Button = _tiles[id]
	if tile.disabled:
		return
	if entered:
		tile_hovered.emit(id)
	else:
		tile_unhovered.emit(id)
	var target := Constants.UI_HOVER_SCALE if entered else Vector2.ONE
	var duration := Constants.ANIM_HOVER_IN if entered else Constants.ANIM_HOVER_OUT
	var trans := UiMotion.ARRIVE_TRANS if entered else UiMotion.EXIT_TRANS
	_tweens[id] = UiMotion.scale_to(tile, _tweens.get(id), target, duration, trans)


## The column count for `count` tiles in a row `width` wide with `gap` between
## tiles, when the widest tile needs `need` px: `wanted`, or fewer when a share
## would be narrower than `need`, then balanced so no line is left nearly empty
## (six that fit five per line become three and three). Never fewer than two
## (one when one is wanted): a picker of one long column is worse than an
## ellipsis.
static func fitted_columns(wanted: int, count: int, width: float, gap: float, need: float) -> int:
	var fit := wanted
	while fit > 1 and floorf((width - gap * float(fit - 1)) / float(fit)) < need:
		fit -= 1
	fit = maxi(fit, mini(wanted, 2))
	if fit < wanted and count > fit:
		var lines := ceili(float(count) / float(fit))
		fit = ceili(float(count) / float(lines))
	return fit


## Size every tile to an equal share of the row so `columns` (or the fitted
## count) fit per line. Setting an unchanged custom_minimum_size is a no-op in
## Godot, so the resized -> fit -> relayout path settles without looping.
func _fit_columns() -> void:
	if columns <= 0:
		for id in _tiles:
			var tile: Button = _tiles[id]
			tile.clip_text = false
			tile.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
			tile.tooltip_text = tile.get_meta(TOOLTIP_META, "")
			tile.custom_minimum_size = tile_min_size
		return
	if size.x <= 0.0 or _tiles.is_empty():
		return
	var gap := float(get_theme_constant("h_separation"))
	var need := 0.0
	for id in _tiles:
		need = maxf(need, _natural_width(_tiles[id]))
	var count := fitted_columns(columns, _tiles.size(), size.x, gap, need)
	var width := floorf((size.x - gap * float(count - 1)) / float(count))
	for id in _tiles:
		var tile: Button = _tiles[id]
		tile.custom_minimum_size = Vector2(width, tile_min_size.y)
		if tile.expand_icon and tile.icon:
			_fit_picture(tile, Vector2(width, tile_min_size.y))
		# A label wider than its share would widen the tile and break the wrap
		# count; it ends in an ellipsis instead, with its full name in the tooltip.
		# A wrapping label breaks between words first, and only a word wider than
		# the tile ends in the ellipsis.
		tile.clip_text = true
		tile.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		if wrap_labels and not one_line_labels:
			tile.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var tooltip: String = tile.get_meta(TOOLTIP_META, "")
		var cut := _natural_width(tile) > width or (one_line_labels and _label_cut(tile, width))
		if cut and not tooltip.contains(tile.text):
			tooltip = tile.text if tooltip.is_empty() else "%s\n%s" % [tile.text, tooltip]
		tile.tooltip_text = tooltip


## Caps filling picture tile `tile`'s picture (icon_max_width) at picture_box for a tile of
## `tile_size`, so every tile of the row draws its picture in the same box and its label clear of
## the pick ring.
func _fit_picture(tile: Button, tile_size: Vector2) -> void:
	var style := tile.get_theme_stylebox(&"normal")
	var content := tile_size
	var bottom := 0.0
	if style:
		content -= style.get_minimum_size()
		bottom = style.get_margin(SIDE_BOTTOM)
	var ring := tile.get_theme_stylebox(&"pressed") as PickRingStyle
	var clear := 0.0
	if ring != null and ring.over_content:
		clear = maxf(float(ring.ring_inset + ring.ring_width) - bottom, 0.0)
	var font := tile.get_theme_font(&"font")
	var line := font.get_height(tile.get_theme_font_size(&"font_size")) if font else 0.0
	var aspect := float(tile.icon.get_width()) / maxf(float(tile.icon.get_height()), 1.0)
	var box := picture_box(content, aspect, line, tile.get_theme_constant(&"h_separation"), clear)
	_cap_icon(tile, int(box.x))


## The widest `tile`'s picture draws (Button's icon_max_width): its own width at add_tile, the
## row's picture box once the row has its columns.
static func _cap_icon(tile: Button, width: int) -> void:
	tile.add_theme_constant_override("icon_max_width", width)


## The box a filling picture of `aspect` (width over height) is drawn in, in a tile whose content
## is `content`: as wide as the content, but never so tall that the label's line (`line` px,
## `separation` under the picture) comes within `clear` px of the content's bottom. A Button
## centres its label in the room under a top-aligned picture, so the picture gives up twice
## `clear`. The pick ring of a picture tile lies over the content's bottom 3 px (PickRingOverlay):
## a full-width picture on the 177 px tiles of New map's 600 sheet left the label's descenders
## under it. Pure.
static func picture_box(
	content: Vector2, aspect: float, line: float, separation: float, clear: float
) -> Vector2:
	var tallest := maxf(content.y - separation - line - 2.0 * clear, 1.0)
	var height := minf(content.x / maxf(aspect, 0.01), tallest)
	return Vector2(floorf(height * aspect), floorf(height))


## The width `tile` needs to show its label and icon whole: the wider of the two
## plus the Tile style's side padding. A wrapping label needs only its widest word.
func _natural_width(tile: Button) -> float:
	var font := tile.get_theme_font(&"font")
	var font_size := tile.get_theme_font_size(&"font_size")
	var text_width := 0.0
	var words := tile.text.split(" ", false) if wrap_labels else PackedStringArray([tile.text])
	if one_line_labels:
		words = PackedStringArray()
	for word in words:
		text_width = maxf(
			text_width, font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		)
	var icon_width := 0.0
	# A filling picture shrinks to the tile, so only the label sets the width it needs.
	if tile.icon and not tile.expand_icon:
		var cap := tile.get_theme_constant(&"icon_max_width")
		icon_width = float(tile.icon.get_width())
		if cap > 0:
			icon_width = minf(icon_width, float(cap))
	var style := tile.get_theme_stylebox(&"normal")
	var sides := style.get_margin(SIDE_LEFT) + style.get_margin(SIDE_RIGHT) if style else 0.0
	sides = maxf(sides, 2.0 * label_side_pad)
	return ceilf(maxf(text_width, icon_width) + sides)


## Whether `tile`'s whole label on one line is wider than a tile `width` wide (it ends in an
## ellipsis then, and the tooltip must carry the name).
static func _label_cut(tile: Button, width: float) -> bool:
	var font := tile.get_theme_font(&"font")
	var font_size := tile.get_theme_font_size(&"font_size")
	var style := tile.get_theme_stylebox(&"normal")
	var sides := style.get_margin(SIDE_LEFT) + style.get_margin(SIDE_RIGHT) if style else 0.0
	return font.get_string_size(tile.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x + sides > width
