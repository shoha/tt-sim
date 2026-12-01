class_name PaintSwatchWindow
extends MarginContainer

## The Paint pane's swatch window (ui-mix-build r5, the critic's P1-1 and P1-2 on round 4): the
## surface groups (TileFields of picture tiles with one-line names) in a ScrollContainer that shows
## whole rows only.
##
## Its height is the first group's caption and ROWS tile rows, plus SLIVER of the row under them,
## and a MoreBelowFade band (the Settings list's kind, shown only while a group stands cut by the
## foot, with Place's down chevron on it) lies over that sliver, so the foot reads as continuing
## and never cuts a name.
## The wheel steps between stops (each group's caption and each later tile row of it), so the top
## edge never cuts a row either; the content gets a foot pad so the last stop can be reached. The
## scroll handle shows only while the pointer is over the window (ScrollBarFade, the 2026-10-10
## verdict). The picked swatch scrolls into view whenever the window is shown and when a pick is
## made in code (reveal_soon), the least scroll that shows it whole.
##
## Tree: PaintSwatchFrame (this) > PaintSwatches (the scroll) > Margin (a column) > Content
## (`groups`, the TileFields) and FootPad (the foot pad's spacer), and the band over the scroll
## (MoreBelowFade reads Margin/Content's blocks).

## How much of the row under the last whole one shows, under the band, in virtual px.
const SLIVER := MoreBelowFade.HEIGHT
## The tile rows shown whole at the top of the window.
const ROWS := 2

var scroll: ScrollContainer
var groups: VBoxContainer
var fade: MoreBelowFade

## The content's column: `groups` and, under it, the foot pad (a spacer, so no theme override).
var _margin: VBoxContainer
var _foot_pad: Control
var _fit_queued := false
## Frames to wait before a queued reveal runs (the layout settles first).
var _reveal_frames := 0


func _init() -> void:
	name = "PaintSwatchFrame"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll = ScrollContainer.new()
	scroll.name = "PaintSwatches"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_margin = VBoxContainer.new()
	_margin.name = "Margin"
	_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	groups = VBoxContainer.new()
	groups.name = "Content"
	groups.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	groups.theme_type_variation = &"BoxContainerSnug"
	groups.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_margin.add_child(groups)
	_foot_pad = Control.new()
	_foot_pad.name = "FootPad"
	_foot_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_foot_pad.visible = false
	_margin.add_child(_foot_pad)
	scroll.add_child(_margin)
	add_child(scroll)
	ScrollBarFade.attach(scroll)
	fade = MoreBelowFade.new()
	fade.source = func() -> ScrollContainer: return scroll
	fade.chevron = true
	add_child(fade)
	scroll.gui_input.connect(_on_scroll_input)
	groups.sort_children.connect(_queue_fit)
	visibility_changed.connect(reveal_soon)
	set_process(false)


## Adds a group (a TileField) to the window; its rows refit the window as they lay out.
func add_group(field: TileField) -> void:
	groups.add_child(field)
	field.tiles.sort_children.connect(_queue_fit)


## The stops the window's top edge may rest on, in the content's coordinates, ascending: each
## shown group's top (its caption) and the top of each of its tile rows after the first.
func stops() -> Array[float]:
	var out: Array[float] = []
	for field in _fields():
		out.append(field.position.y)
		var rows := _row_tops(field)
		for i in range(1, rows.size()):
			out.append(rows[i])
	return out


## The tops of every tile row in the content's coordinates, ascending (the rows of every group).
func row_tops() -> Array[float]:
	var out: Array[float] = []
	for field in _fields():
		out.append_array(_row_tops(field))
	return out


## The window's height for content laid out as now: down to the top of the row after the first ROWS
## tile rows, plus SLIVER; the whole content when it has no more rows than that.
func window_height() -> float:
	var rows := row_tops()
	if rows.size() <= ROWS:
		return groups.get_combined_minimum_size().y
	return rows[ROWS] + SLIVER


## Scrolls the picked swatch into view a couple of frames from now (the layout settles first).
func reveal_soon() -> void:
	if not is_visible_in_tree():
		return
	_reveal_frames = 2
	set_process(true)


## Scrolls so the picked swatch (of any group) shows whole: no move when it already does, else the
## least stop that shows it above the band.
func reveal() -> void:
	var tile := picked_tile()
	if tile == null:
		return
	var top := _content_y(tile)
	var bottom := top + tile.size.y
	var height := scroll.size.y
	var shown := float(scroll.scroll_vertical)
	if top >= shown - 0.5 and bottom <= shown + height - SLIVER + 0.5:
		return
	for stop in stops():
		if stop <= top + 0.5 and bottom <= stop + height - SLIVER + 0.5:
			scroll.scroll_vertical = int(roundf(stop))
			return
	scroll.scroll_vertical = int(roundf(top))


## The picked tile of whichever group holds the pick, or null.
func picked_tile() -> Control:
	for field in _fields():
		var id := field.tiles.selected
		if id != &"" and field.tiles.has_tile(id):
			return field.tiles.get_node(NodePath(String(id))) as Control
	return null


func _process(_delta: float) -> void:
	_reveal_frames -= 1
	if _reveal_frames > 0:
		return
	set_process(false)
	reveal()


func _fields() -> Array[TileField]:
	var out: Array[TileField] = []
	for child in groups.get_children():
		var field := child as TileField
		if field != null and field.visible and field.tiles.get_child_count() > 0:
			out.append(field)
	return out


## The tops of `field`'s tile rows in the content's coordinates.
func _row_tops(field: TileField) -> Array[float]:
	var out: Array[float] = []
	var base := field.position.y + field.tiles.position.y
	for tile in field.tiles.get_children():
		var control := tile as Control
		if control == null or not control.visible:
			continue
		var y := base + control.position.y
		if out.is_empty() or y > out[out.size() - 1] + 0.5:
			out.append(y)
	return out


## `control`'s top in the content's coordinates.
func _content_y(control: Control) -> float:
	var y := 0.0
	var node: Control = control
	while node != null and node != groups:
		y += node.position.y
		node = node.get_parent() as Control
	return y


func _queue_fit() -> void:
	if not _fit_queued:
		_fit_queued = true
		_fit.call_deferred()


## Sets the window's height (window_height) and the content's foot pad, so the last stop can rest
## at the top; both only when they change, so the relayout they cause settles.
func _fit() -> void:
	_fit_queued = false
	if not is_inside_tree():
		return
	var height := ceilf(window_height())
	if absf(scroll.custom_minimum_size.y - height) > 0.5:
		scroll.custom_minimum_size = Vector2(0, height)
	var all := stops()
	var pad := 0.0
	if not all.is_empty():
		var natural := groups.get_combined_minimum_size().y
		pad = maxf(all[all.size() - 1] + height - natural, 0.0)
	# The spacer shows only when a pad is needed; its height leaves out the column's separation.
	var shown := pad > 0.5
	var spacer := maxf(ceilf(pad) - float(_margin.get_theme_constant("separation")), 0.0)
	if _foot_pad.visible != shown:
		_foot_pad.visible = shown
	if absf(_foot_pad.custom_minimum_size.y - spacer) > 0.5:
		_foot_pad.custom_minimum_size = Vector2(0, spacer)


## The wheel steps from stop to stop; at either end the event goes on to the card's own scroll.
func _on_scroll_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button == null or not button.pressed:
		return
	var direction := 0
	if button.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		direction = 1
	elif button.button_index == MOUSE_BUTTON_WHEEL_UP:
		direction = -1
	if direction == 0:
		return
	var target := step_target(stops(), float(scroll.scroll_vertical), direction)
	var last := scroll.get_v_scroll_bar().max_value - scroll.get_v_scroll_bar().page
	target = clampf(target, 0.0, maxf(last, 0.0))
	if absf(target - float(scroll.scroll_vertical)) < 0.5:
		return
	scroll.scroll_vertical = int(roundf(target))
	scroll.accept_event()


## The stop the wheel moves to from `at` in `direction` (1 down, -1 up): the next stop past `at`,
## or `at` when there is none. Pure.
static func step_target(all: Array[float], at: float, direction: int) -> float:
	if direction > 0:
		for stop in all:
			if stop > at + 0.5:
				return stop
	else:
		for i in range(all.size() - 1, -1, -1):
			if all[i] < at - 0.5:
				return all[i]
	return at
