class_name PaneStack
extends Control

## Hosts several panes at the same full-rect position and shows one at a time.
## Each pane is wrapped in a vertical ScrollContainer so tall content scrolls
## while the host's header and footer stay pinned; its bar shows only while wanted
## (ScrollBarFade), and a pane that runs past the bottom fades there (ScrollFade), so
## something always says more is below. Swaps crossfade: the
## outgoing pane fades out while the incoming one fades in and slides a few
## pixels from the rail side.
##
## [member bar_in_margin] (the drawers): the bar lies in the margin past the stack's right
## edge rather than in a gutter taken from the pane, so a pane is the stack's width whether
## it scrolls or not and ends on the same edge as the rows pinned above and below it (the
## authoring map name, the Visuals foot). The margin must be wider than the bar.
##
## A pane may be registered with a builder instead (add_pane_builder): it is made the first time
## it is shown or asked for, so a host with many panes pays only for the ones the user opens.

signal pane_changed(id: StringName)
## A pane registered with add_pane_builder was built (on its first show or get_pane).
signal pane_built(id: StringName, pane: Control)

const FADE_OUT_DURATION := 0.10

## Incoming panes slide in from the right (rail on the right edge) or left.
var slide_from_right: bool = true
## Put the scroll bar in the host's margin, past the stack's right edge (see the header).
## Set before the first add_pane().
var bar_in_margin: bool = false
## Lay a MoreBelowFade over the foot (a band and a chevron while the pane can scroll further).
## Set before the first add_pane().
var more_below_fade: bool = false
## Draw the band's chevron just under the stack rather than over its last line, where it sat on a
## slider's knob (MoreBelowFade.chevron_below). Set before the first add_pane().
var fade_chevron_below: bool = false
var current: StringName = &""

var _wrappers: Dictionary = {}
var _panes: Dictionary = {}
## Panes registered with add_pane_builder and not built yet: id -> func() -> Control.
var _builders: Dictionary = {}
var _tween: Tween


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL


## Registers pane `id` to be built by `builder` (func() -> Control) the first time it is shown or
## asked for (show_pane, get_pane), not now: a drawer with many tools builds only the one on
## screen when it opens (building every pane of the authoring drawer costs 19 panes, 2398
## Controls for 73 visible, in the open's first frame). pane_built is emitted when it is made.
func add_pane_builder(id: StringName, builder: Callable) -> void:
	_builders[id] = builder


## Whether pane `id` is registered, built or not.
func has_pane(id: StringName) -> bool:
	return _panes.has(id) or _builders.has(id)


## Whether pane `id` has been built (a builder's pane is made on first use).
func is_built(id: StringName) -> bool:
	return _panes.has(id)


## Builds pane `id` now if it was registered with a builder and not built yet.
func ensure_built(id: StringName) -> void:
	if not _builders.has(id):
		return
	var builder: Callable = _builders[id]
	_builders.erase(id)
	var pane: Control = builder.call()
	if pane == null:
		push_error("PaneStack: the builder of pane %s made nothing" % id)
		return
	add_pane(id, pane)
	pane_built.emit(id, pane)


func add_pane(id: StringName, pane: Control) -> void:
	var wrapper := ScrollContainer.new()
	wrapper.name = String(id) + "Scroll"
	wrapper.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	wrapper.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The clip reaches past the stack by the room a focus ring (and a halo on glass) needs, and
	# the scroll's margins hold the pane back by the same amount: the pane keeps its edges, its
	# rings stay whole at them (the drawers are glass, the avatar builder is paper).
	var room := ShadowGutter.margins(_ring_kind())
	ShadowGutter.wrap(wrapper, _ring_kind())
	wrapper.offset_left = -room.x
	wrapper.offset_top = -room.y
	wrapper.offset_right = room.z
	wrapper.offset_bottom = room.w
	wrapper.visible = false
	wrapper.offset_transform_enabled = true
	pane.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wrapper.add_child(pane)
	wrapper.add_child(ScrollFade.new())
	ScrollBarFade.attach(wrapper)
	if bar_in_margin:
		# The pane keeps the bar's width spare at all times and the wrapper reaches that far
		# past the stack, so the pane is the stack's width with or without a bar.
		wrapper.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
		wrapper.theme_changed.connect(_reach_into_margin.bind(wrapper))
	add_child(wrapper)
	_wrappers[id] = wrapper
	_panes[id] = pane
	if more_below_fade:
		var band := get_node_or_null("MoreBelowFade")
		if band == null:
			band = MoreBelowFade.new()
			band.chevron_below = fade_chevron_below
			add_child(band)
		move_child(band, -1)


## The scroll wrapper of pane `id`, or null.
func wrapper_of(id: StringName) -> ScrollContainer:
	return _wrappers.get(id)


## Extend `wrapper` past the stack's right edge by its bar's width (bar_in_margin).
func _reach_into_margin(wrapper: ScrollContainer) -> void:
	var bar := wrapper.get_v_scroll_bar()
	var reach := bar.get_combined_minimum_size().x
	reach += float(wrapper.get_theme_constant(&"scrollbar_h_separation"))
	reach += ShadowGutter.margins(_ring_kind()).z
	if not is_equal_approx(wrapper.offset_right, reach):
		wrapper.offset_right = reach


## The drawers (bar in the margin) are glass, whose focus ring carries a halo; the rest is paper.
func _ring_kind() -> ShadowGutter.Kind:
	return ShadowGutter.Kind.GLASS_RING if bar_in_margin else ShadowGutter.Kind.RING


## Pane `id`, built first if it was registered with a builder; null when there is none.
func get_pane(id: StringName) -> Control:
	ensure_built(id)
	return _panes.get(id)


func show_pane(id: StringName, animate: bool = true) -> void:
	ensure_built(id)
	if id == current or not _wrappers.has(id):
		return
	var outgoing: Control = _wrappers.get(current)
	var previous := current
	var incoming: Control = _wrappers[id]
	current = id
	if _tween and _tween.is_valid():
		_tween.kill()
	for other_id: StringName in _wrappers:
		if other_id != id and other_id != previous:
			var other_wrapper: Control = _wrappers[other_id]
			_reset_wrapper(other_wrapper)
			other_wrapper.visible = false
	incoming.visible = true
	if not animate:
		if outgoing:
			_reset_wrapper(outgoing)
			outgoing.visible = false
		_reset_wrapper(incoming)
		pane_changed.emit(id)
		return
	# Under Reduce motion the incoming pane only fades (no slide).
	var offset: float = UiMotion.travel(
		Constants.ANIM_PANE_SWAP_OFFSET_PX * (1.0 if slide_from_right else -1.0), 0.0
	)
	var swap_s := UiMotion.fade_s(Constants.ANIM_PANE_SWAP)
	incoming.modulate.a = 0.0
	incoming.offset_transform_position = Vector2(offset, 0.0)
	_tween = create_tween().set_trans(UiMotion.ARRIVE_TRANS).set_ease(Tween.EASE_OUT)
	_tween.set_parallel(true)
	if outgoing:
		outgoing.offset_transform_position = Vector2.ZERO
		_tween.tween_property(outgoing, "modulate:a", 0.0, minf(FADE_OUT_DURATION, swap_s))
	_tween.tween_property(incoming, "modulate:a", 1.0, swap_s)
	_tween.tween_property(incoming, "offset_transform_position", Vector2.ZERO, swap_s)
	_tween.chain().tween_callback(_on_swap_finished.bind(outgoing))
	pane_changed.emit(id)


func _on_swap_finished(outgoing: Control) -> void:
	if outgoing and outgoing != _wrappers.get(current):
		outgoing.visible = false
		_reset_wrapper(outgoing)


func _reset_wrapper(wrapper: Control) -> void:
	wrapper.modulate.a = 1.0
	wrapper.offset_transform_position = Vector2.ZERO
