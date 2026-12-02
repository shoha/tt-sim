class_name MoreBelowFade
extends Control

## A band over the foot of a PaneStack that says more of the pane on show waits below: the
## surface colour rising from clear to nearly solid, with a small down chevron in it, so the row
## the foot cuts reads as continuing and not as clipped. It shows only while the pane can scroll
## further and goes at the end of the scroll (UI_TASTE round 2: Place and Biome cut their last
## tile row with only ScrollFade's soft mask to say so). Solid colours only, no texture. It eases
## in and out over UiMotion.FEEDBACK_IN_S, and cuts under Reduce motion. It takes no input.
##
## Owned by a PaneStack (PaneStack.more_below_fade); it reads the stack's current pane's scroll.
## A list outside a stack (the Settings sheet's tabs) gives `source` instead: the band then shows
## only while a card stands cut by the list's foot, reaches no higher than the gap above that card
## (so a whole card above it is never dimmed) and draws no chevron, the footer's More below saying
## it (ui-mix-settings r3).

## The band's height in virtual px.
const HEIGHT := 44.0
## How solid the band is at the foot.
const FOOT_ALPHA := 0.96
const CHEVRON_PX := 16.0

## Returns the ScrollContainer on show, for a list outside a PaneStack (see above).
var source: Callable
## The colour role the band rises to (the surface the list stands on).
var band_role: StringName = ThemeColors.SURFACE
## Draw the down chevron for a `source` list too (Paint's swatch window, which has no footer More
## below to say it; critic r3 P2-2). A stack's band always draws it.
var chevron: bool = false
## Draw the chevron centred just under the band's foot, in the gap below the list, instead of
## inside the band: over a slider row the band's chevron sat on its knob (the Visuals card).
var chevron_below: bool = false

var _stack: PaneStack
var _amount: float = 0.0
var _last_amount: float = -1.0
var _reach := HEIGHT


func _init() -> void:
	name = "MoreBelowFade"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _ready() -> void:
	_stack = get_parent() as PaneStack


## Whether the pane on show can scroll further down.
func more_below() -> bool:
	if source.is_valid():
		_reach = cut_reach(source.call() as ScrollContainer)
		return _reach > 0.0
	if _stack == null or not _stack.has_pane(_stack.current):
		return false
	var wrapper: ScrollContainer = _stack.wrapper_of(_stack.current)
	if wrapper == null or not wrapper.visible:
		return false
	var bar := wrapper.get_v_scroll_bar()
	return bar.max_value - bar.page > 1.0 and bar.value + bar.page < bar.max_value - 1.0


## How far the band reaches over the foot of `scroll` (at most HEIGHT): over the card the foot cuts
## and the gap above it, down from the foot of the block before (so a thin sliver of a card still
## stands deep in the fade, and no whole card is dimmed), or 0 when no shown block of its list
## (Margin/Content's children) stands across the foot.
static func cut_reach(scroll: ScrollContainer) -> float:
	if scroll == null or not scroll.is_visible_in_tree():
		return 0.0
	var content := scroll.get_node_or_null(^"Margin/Content")
	if content == null:
		return 0.0
	var foot := scroll.get_global_rect().end.y
	var above := -INF
	for child in content.get_children():
		var block := child as Control
		if block == null or not block.visible:
			continue
		var r := block.get_global_rect()
		if r.position.y < foot - 0.5 and r.end.y > foot + 0.5:
			return minf(foot - maxf(minf(above, r.position.y), r.position.y - HEIGHT), HEIGHT)
		above = maxf(above, r.end.y)
	return 0.0


## How much of the band shows now, 0 to 1.
func amount() -> float:
	return _amount


func _process(delta: float) -> void:
	var target := 1.0 if more_below() else 0.0
	if UiMotion.reduced():
		_amount = target
	else:
		_amount = move_toward(_amount, target, delta / UiMotion.FEEDBACK_IN_S)
	if not is_equal_approx(_amount, _last_amount):
		_last_amount = _amount
		queue_redraw()


func _draw() -> void:
	if _amount <= 0.0:
		return
	var surface := ThemeColors.of(self, band_role)
	var clear := surface
	clear.a = 0.0
	var foot := surface
	foot.a = FOOT_ALPHA * _amount
	var top := maxf(size.y - _reach, 0.0)
	var band := PackedVector2Array(
		[Vector2(0.0, top), Vector2(size.x, top), Vector2(size.x, size.y), Vector2(0.0, size.y)]
	)
	draw_polygon(band, PackedColorArray([clear, clear, foot, foot]))
	var glyph := IconButton.load_icon("chevron-right")
	if glyph == null or (source.is_valid() and not chevron):
		return
	var tint := ThemeColors.of(self, ThemeColors.TEXT_SOFT)
	tint.a = _amount
	# The chevron points right; a quarter turn about its centre points it down.
	var centre := Vector2(size.x / 2.0, size.y - CHEVRON_PX * 0.75)
	if chevron_below:
		centre.y = size.y + CHEVRON_PX * 0.5
	draw_set_transform(centre, PI / 2.0, Vector2.ONE)
	draw_texture_rect(
		glyph,
		Rect2(Vector2(-CHEVRON_PX, -CHEVRON_PX) / 2.0, Vector2(CHEVRON_PX, CHEVRON_PX)),
		false,
		tint
	)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
