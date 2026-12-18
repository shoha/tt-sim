class_name InputHints
extends CanvasLayer

## Contextual input hints in a bar at the bottom center of the screen: one
## chip per hint, a `KeyChip` key cap beside a caption (the help overlay's
## shortcut rows use the same chip).
##
## The bar stays anchored to the bottom edge. Its entrance and exit tween its
## alpha and [member Control.offset_transform_position], a draw-time offset that
## never touches the anchors or offsets: tweening [member Control.position]
## rewrites the offsets against the top anchor and parks the bar at the top of
## the screen. The bar slides only when it appears or empties.
##
## Hint changes are diffed by key, so a hint toggled mid-drag does not rebuild
## the bar: a chip whose key stays is kept (its caption updated in place), a new
## key's chip fades in, and a dropped key's chip fades out where it stands and is
## then freed. A key re-added while its chip is still fading out takes that chip
## back.
##
## A tool (the measure tool) lays its own keys over the base hints with set_tool_hints: they
## lead the row, and of the base hints only KEPT_WITH_A_TOOL stays, so the camera keys step
## out while a tool is active and its row fits one line at 720p. The base hints are kept
## underneath, untouched, and come back in their own order when the tool clears its layer.
##
## The bar never lies under an open drawer, under a control along the bottom edge or past the
## canvas edge. Two groups of controls say where it may stand, and it derives its place from
## whichever of them are shown:
## - FLOORS, vertically: the bar rests in a band at the bottom edge, and a shown floor that
##   stands in that band (within the free span) lifts it to FLOOR_GAP above the floor's top, as
##   often as another floor is then in the way. The play HUD's bottom pebble row and Leave are
##   floors, so in play the bar rests directly above the pebbles. A floor that would lift it more
##   than MAX_LIFT_PX (the Events card standing over its pebble, the token browser when it
##   reaches down to the bar) makes it step out instead of floating mid-board: its backdrop fades
##   as an idle bar does, and it comes back when that floor goes. The lift is real layout (the
##   bar's bottom offset), so top_edge and the toast column follow it.
## - OBSTACLES, horizontally: the bar centers in the span of the board the open drawers leave
##   free (DrawerContainer.free_span), sliding there by its backdrop's
##   offset_transform_position.x as a drawer slides, and a shown obstacle that reaches into the
##   bar's band (the play HUD's plates column) ends that span where it stands, the bar moving
##   aside only as far as it needs.
## Its row (a centered flow) is held to the span less DRAWER_CLEARANCE each side, so a row longer
## than the span wraps onto a second line, growing up from its band: the play row beside the
## Visuals drawer, or beside the room drawer at 150%. Drawers tell it when they open or close
## (DrawerContainer.WATCHERS), a floor or an obstacle when it shows, hides or moves; a window
## resize and a change of chips refit it too. With no floor shown (the map editor) the bar stands
## at the bottom edge.

## The group the bar is in, for the toast column to find it.
const GROUP := &"input_hints_bar"
## The hints stay this long with no change, then the bar fades (it comes back when the hints
## change, or when the pointer goes to the bottom edge).
const IDLE_S := 20.0
## The band (canvas px) under the bar's resting place in which the pointer wakes a faded bar:
## the bottom edge's band, raised by the bar's lift.
const WAKE_BAND_PX := 96.0
## How far below its resting place the bar starts its entrance, in pixels.
const SLIDE_DISTANCE := 12.0
## A tool hint marked "off" (set_tool_hints) stands in place, read as unavailable: its key cap's
## plate (a control's outline and fill, exempt from 3:1 when inactive, UI_TASTE C6) at this
## opacity, and its words in the solid quiet caption (OFF_WORDS), never an alpha dim, so they keep
## 4.5:1 (C2, C6). Live words are LIVE_WORDS, the caption's size in ink.
const OFF_ALPHA := 0.4
const OFF_WORDS := &"CaptionQuiet"
const LIVE_WORDS := &"SkyCaption"
const BAR_IN_DURATION := 0.25
## The least space between the bar and an open drawer or the canvas edge, each side (space_3).
const DRAWER_CLEARANCE := 12.0
## The drawer slide's length (DrawerContainer.slide_duration), so the bar moves with it.
const SHIFT_DURATION := 0.25
## Controls the bar keeps clear of sideways, when they reach into its band (see the header).
const OBSTACLES := &"hint_bar_obstacles"
## Controls the bar rests above (see the header).
const FLOORS := &"hint_bar_floors"
## The space between the bar and the floor under it (PlayHud.GAP).
const FLOOR_GAP := 8.0
## The most the bar rises over its place at the bottom edge, in canvas px. The play HUD's pebble
## row lifts it 56 (PlayHud.EDGE 16, Pebble.HEIGHT 40 and FLOOR_GAP 8, less the bar's own 8 px
## bottom margin); a floor that would lift it past this is a card or panel over the pebbles, and
## the bar steps out rather than float over the board.
const MAX_LIFT_PX := 120.0
## Base hint keys that stay beside a tool's own: the camera's turn keys (the chip that says
## which mapping is live, CameraRig.turn_hint) and Help.
const KEPT_WITH_A_TOOL: Array[String] = ["Alt + Q E", "Q E", "F1"]

## The base hints (set_hints, add_hint, remove_hint).
var _current_hints: Array[Dictionary] = []
## The active tool's own hints; while any, they lead and replace the base hints but the kept.
var _tool_hints: Array[Dictionary] = []
## Whether the camera is at the street (set_street): the base set is the eye's.
var _street: bool = false
## Key -> chip, for every chip in the row, leaving ones included.
var _chips: Dictionary = {}
## Key -> the chip's running fade.
var _chip_tweens: Dictionary = {}
## Keys whose chip is fading out.
var _leaving: Dictionary = {}
var _bar_tween: Tween
var _bar_shown: bool = false
## Where the backdrop stands for the open drawers: its x shift.
var _shift_tween: Tween
var _shift: float = 0.0
## The idle fade: the bar's backdrop fades out when the hints have stood unchanged for IDLE_S.
var _idle_timer: Timer
var _idle_tween: Tween
var _idle_faded: bool = false
## How far a floor lifts the bar over the bottom edge (canvas px), and its running tween.
var _lift: float = 0.0
var _lift_tween: Tween
## Whether a floor would lift the bar past MAX_LIFT_PX, so it has stepped out.
var _stepped_out: bool = false

@onready var hints_container: HFlowContainer = %HintRow
@onready var _bar: MarginContainer = %HintBar
@onready var _backdrop: PanelContainer = %BackdropPanel


func _ready() -> void:
	_bar.modulate.a = 0.0
	_bar.offset_transform_enabled = true
	_bar.offset_transform_position = Vector2(0.0, SLIDE_DISTANCE)
	_backdrop.offset_transform_enabled = true
	add_to_group(DrawerContainer.WATCHERS)
	add_to_group(GROUP)
	get_viewport().size_changed.connect(on_drawers_moved, CONNECT_DEFERRED)
	_idle_timer = Timer.new()
	_idle_timer.name = "IdleTimer"
	_idle_timer.one_shot = true
	_idle_timer.wait_time = IDLE_S
	_idle_timer.timeout.connect(_fade_idle)
	add_child(_idle_timer)


## The y of the bar's top edge while it is on show, INF while it is hidden, faded or stepped
## out: the toast column lifts itself above it (ToastContainer._process), so the two never
## overlap.
func top_edge() -> float:
	if not _bar_shown or _idle_faded or _stepped_out:
		return INF
	return _backdrop.get_global_rect().position.y


## How far floors lift the bar over the bottom edge now, in canvas px (0 with none shown).
func lift() -> float:
	return _lift


## Whether a floor too high to rest on has made the bar step out.
func is_stepped_out() -> bool:
	return _stepped_out


## The pointer going to the bottom of the screen, up to the bar's resting place, brings a faded
## bar back.
func _input(event: InputEvent) -> void:
	if not _idle_faded or not event is InputEventMouseMotion:
		return
	var rect := get_viewport().get_visible_rect()
	if get_viewport().get_mouse_position().y >= rect.end.y - WAKE_BAND_PX - _lift:
		_wake()


## The bar is on show again: a faded one fades back in, and the idle clock starts over.
func _wake() -> void:
	if _idle_timer == null:
		return
	_idle_timer.start()
	if not _idle_faded:
		return
	_idle_faded = false
	_fade_backdrop(_backdrop_alpha(), UiMotion.fade_s(UiMotion.PANEL_IN_S))


## The backdrop's alpha at rest: hidden while idle-faded or stepped out.
func _backdrop_alpha() -> float:
	return 0.0 if _idle_faded or _stepped_out else 1.0


## Nothing has changed the hints for IDLE_S: the bar has taught what it can, so it fades out
## and the board has the whole bottom edge. A tool's own hints never fade (they are the way
## to use the tool), and neither does the turn chip while a brush owns Q and E (the map tools:
## the live mapping always shows). The Help key and the bottom edge bring it back.
func _fade_idle() -> void:
	if not _tool_hints.is_empty() or not _bar_shown or _shows_live_turn():
		_idle_timer.start()
		return
	_idle_faded = true
	if not _stepped_out:
		_fade_backdrop(0.0, UiMotion.fade_s(UiMotion.PANEL_OUT_S * 2.0))


## Whether the row holds the turn chip of a brush that owns Q and E (CameraRig.turn_hint).
func _shows_live_turn() -> bool:
	var live: String = CameraRig.turn_hint(true)["key"]
	for hint in shown_hints():
		if hint["key"] == live:
			return true
	return false


func _fade_backdrop(alpha: float, seconds: float) -> void:
	if _idle_tween and _idle_tween.is_valid():
		_idle_tween.kill()
	_idle_tween = create_tween().set_trans(UiMotion.ARRIVE_TRANS).set_ease(Tween.EASE_OUT)
	_idle_tween.tween_property(_backdrop, "modulate:a", alpha, seconds)


## Rest the bar above the floors in its way (or step it out past MAX_LIFT_PX), center it in the
## board span the open drawers leave free, as near that center as the obstacles in its band
## allow, and hold its row to the clear span. The moves are animated while the bar shows, so it
## slides beside the drawer.
func on_drawers_moved() -> void:
	var viewport := get_viewport()
	if viewport == null:
		return
	var span := DrawerContainer.free_span(viewport)
	var rise := floor_lift(viewport, span)
	_set_stepped_out(rise > MAX_LIFT_PX)
	_set_lift(minf(rise, MAX_LIFT_PX))
	var center := (span.x + span.y) / 2.0
	var clear := _clear_span(viewport, span, center)
	var half := _fit_row(clear.y - clear.x - 2.0 * DRAWER_CLEARANCE) / 2.0
	var lowest := clear.x + DRAWER_CLEARANCE + half
	var place := clampf(center, lowest, maxf(clear.y - DRAWER_CLEARANCE - half, lowest))
	var shift := place - viewport.get_visible_rect().get_center().x
	if is_equal_approx(shift, _shift):
		return
	_shift = shift
	if _shift_tween and _shift_tween.is_valid():
		_shift_tween.kill()
	if not _bar_shown:
		_backdrop.offset_transform_position.x = shift
		return
	_shift_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_shift_tween.tween_property(_backdrop, "offset_transform_position:x", shift, SHIFT_DURATION)


## How far the shown FLOORS within `span` lift the bar over its place at the bottom edge, in
## canvas px: from that place, each floor that stands in the bar's band (or within FLOOR_GAP
## under it) moves the band's foot to FLOOR_GAP above the floor's top, until none does. Each
## floor refits the bar when it shows, hides or moves.
func floor_lift(viewport: Viewport, span: Vector2) -> float:
	var rects: Array[Rect2] = []
	for control in _watched(viewport, FLOORS):
		var rect := control.get_global_rect()
		if rect.end.x > span.x and rect.position.x < span.y:
			rects.append(rect)
	var height := maxf(_backdrop.size.y, _backdrop.get_combined_minimum_size().y)
	var rest := _rest_bottom(viewport)
	var foot := rest
	var moved := true
	while moved:
		moved = false
		for rect in rects:
			if rect.position.y < foot + FLOOR_GAP and rect.end.y > foot - height:
				foot = rect.position.y - FLOOR_GAP
				moved = true
	return rest - foot


## The y of the backdrop's foot with no floor shown: the canvas bottom less the bar's margin.
func _rest_bottom(viewport: Viewport) -> float:
	return viewport.get_visible_rect().end.y - float(_bar.get_theme_constant(&"margin_bottom"))


## The shown controls of `group` in `viewport`, each watched so that its showing, hiding or
## moving refits the bar (deferred, after the layout that moved it).
func _watched(viewport: Viewport, group: StringName) -> Array[Control]:
	var shown: Array[Control] = []
	for node in get_tree().get_nodes_in_group(group):
		var control := node as Control
		if control == null or control.get_viewport() != viewport:
			continue
		if not control.visibility_changed.is_connected(on_drawers_moved):
			control.visibility_changed.connect(on_drawers_moved, CONNECT_DEFERRED)
		if not control.item_rect_changed.is_connected(on_drawers_moved):
			control.item_rect_changed.connect(on_drawers_moved, CONNECT_DEFERRED)
		if control.is_visible_in_tree() and not control.is_queued_for_deletion():
			shown.append(control)
	return shown


## Move the bar's foot `lift` px over the bottom edge: at once while the bar is hidden, else
## slid. Real layout (the bar's offsets), so its rect and top_edge follow.
func _set_lift(lift_px: float) -> void:
	if is_equal_approx(lift_px, _lift):
		return
	_lift = lift_px
	if _lift_tween and _lift_tween.is_valid():
		_lift_tween.kill()
	if not _bar_shown or not is_inside_tree():
		_apply_lift(lift_px)
		return
	var from := -_bar.offset_bottom
	_lift_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_lift_tween.tween_method(_apply_lift, from, lift_px, SHIFT_DURATION)


## Both offsets at the lift: the bar grows up from its foot to its minimum height (grow_vertical
## BEGIN), so a row that wraps or unwraps still sizes it.
func _apply_lift(lift_px: float) -> void:
	_bar.offset_bottom = -lift_px
	_bar.offset_top = -lift_px


## Step the bar out (its backdrop fades) while a floor stands too high to rest on, and back.
func _set_stepped_out(out: bool) -> void:
	if out == _stepped_out:
		return
	_stepped_out = out
	var seconds := UiMotion.PANEL_OUT_S if out else UiMotion.PANEL_IN_S
	_fade_backdrop(_backdrop_alpha(), UiMotion.fade_s(seconds))


## `span` narrowed by the shown OBSTACLES that reach into the bar's band: one right of `center`
## ends it there, one left of it starts it. Each obstacle refits the bar when it shows, hides or
## moves.
func _clear_span(viewport: Viewport, span: Vector2, center: float) -> Vector2:
	var clear := span
	var foot := _rest_bottom(viewport) - _lift
	var height := maxf(_backdrop.size.y, _backdrop.get_combined_minimum_size().y)
	for control in _watched(viewport, OBSTACLES):
		var rect := control.get_global_rect()
		if rect.end.x <= span.x or rect.position.x >= span.y:
			continue
		if rect.position.y >= foot or rect.end.y <= foot - height:
			continue
		if rect.get_center().x >= center:
			clear.y = minf(clear.y, rect.position.x)
		else:
			clear.x = maxf(clear.x, rect.end.x)
	return clear


## Hold the backdrop to the row's one-line width, or, when `room` is narrower and the flow
## wraps, to the narrowest width that wraps onto no more lines than `room` does, so the lines
## come out even and the last chip (Help) never stands alone on its own. Returns that width.
## A width, not an animation: it changes with the chips or the span.
func _fit_row(room: float) -> float:
	var widths: Array[float] = []
	for chip in hints_container.get_children():
		widths.append((chip as Control).get_combined_minimum_size().x)
	var separation := float(hints_container.get_theme_constant(&"h_separation"))
	var padding := _backdrop.get_theme_stylebox(&"panel").get_minimum_size().x
	var content := balanced_width(widths, separation, maxf(room - padding, 0.0))
	_backdrop.custom_minimum_size.x = minf(content + padding, maxf(room, 0.0))
	return _backdrop.custom_minimum_size.x


## The width a flow of chips `widths` apart by `separation` takes within `room`: its one-line
## width when that fits, else the least width (to the pixel) that wraps it onto as few lines
## as `room` does, which evens the lines out. Pure.
static func balanced_width(widths: Array[float], separation: float, room: float) -> float:
	if widths.is_empty():
		return 0.0
	var line := 0.0
	var widest := 0.0
	for width in widths:
		line += width
		widest = maxf(widest, width)
	line += separation * float(widths.size() - 1)
	if line <= room:
		return line
	if widest >= room:
		return room
	var lines := wrapped_lines(widths, separation, room)
	var low := widest
	var high := room
	while high - low > 1.0:
		var mid := (low + high) / 2.0
		if wrapped_lines(widths, separation, mid) <= lines:
			high = mid
		else:
			low = mid
	return ceilf(high)


## How many lines a flow of chips `widths` apart by `separation` wraps onto at `width`,
## filling each line before starting the next, as the flow does. Pure.
static func wrapped_lines(widths: Array[float], separation: float, width: float) -> int:
	var lines := 1
	var used := -1.0
	for chip in widths:
		if used < 0.0:
			used = chip
		elif used + separation + chip <= width:
			used += separation + chip
		else:
			lines += 1
			used = chip
	return lines


## Set hints to display. Each hint is a dictionary with "key" and "action".
## Example: [{"key": "ESC", "action": "Pause"}, {"key": "E", "action": "Interact"}]
func set_hints(hints: Array) -> void:
	if _are_hints_equal(hints):
		return
	_current_hints.clear()
	for hint in hints:
		_current_hints.append({"key": String(hint["key"]), "action": String(hint["action"])})
	_sync()


## Clear all hints; the bar slides out.
func clear_hints() -> void:
	_current_hints.clear()
	_sync()


## Add a single hint, or relabel the hint already on that key.
func add_hint(key: String, action: String) -> void:
	for hint in _current_hints:
		if hint["key"] == key:
			if hint["action"] == action:
				return
			hint["action"] = action
			_sync()
			return
	_current_hints.append({"key": key, "action": action})
	_sync()


## Swap the base hint on `old_key` for one on `new_key`, in the same place in the row (a chip
## that names live keys, such as the camera's turn keys, changes caption without moving). When
## `old_key` is not there the hint is added at the end.
func replace_hint(old_key: String, new_key: String, action: String) -> void:
	for hint in _current_hints:
		if hint["key"] == old_key:
			hint["key"] = new_key
			hint["action"] = action
			_sync()
			return
	add_hint(new_key, action)


## The caption of the base hint on `key`, "" when the base hints have none.
func action_for(key: String) -> String:
	for hint in _current_hints:
		if hint["key"] == key:
			return hint["action"]
	return ""


## Remove a hint by key. A key that is not shown is a no-op.
func remove_hint(key: String) -> void:
	var removed := false
	for i in range(_current_hints.size() - 1, -1, -1):
		if _current_hints[i]["key"] == key:
			_current_hints.remove_at(i)
			removed = true
	if removed:
		_sync()


## Whether the street (eye) hints are the base set now (set_street).
func is_street() -> bool:
	return _street


## The camera is at the street (`on`) or back in the orbit view: when the bar holds the play
## base hints, swap them for CameraRig.play_hints of that view (the diff keeps the chips whose key
## stays and fades the others). The view is remembered either way, so a later set of the default
## hints (a controls-profile change) comes out in the right set. A bar with no base hints (not
## playing) stays empty.
func set_street(on: bool, brush_owns_keys: bool = false) -> void:
	_street = on
	if _current_hints.is_empty():
		return
	set_hints(CameraRig.play_hints(on, brush_owns_keys))


## Lay a tool's own hints over the base ones while it is active (see the header). Each hint
## is a dictionary with "key" and "action", as for set_hints; an empty array clears the layer.
## A hint with "off": true keeps its chip in place, stood off (OFF_ALPHA: the key does nothing here
## just now), so the row keeps its width while the tool's state changes under the hand.
func set_tool_hints(hints: Array) -> void:
	var next: Array[Dictionary] = []
	for hint in hints:
		var entry := {"key": String(hint["key"]), "action": String(hint["action"])}
		if bool(hint.get("off", false)):
			entry["off"] = true
		next.append(entry)
	if next == _tool_hints:
		return
	_tool_hints = next
	_sync()


## Drop the tool's layer: the base hints return in their own order.
func clear_tool_hints() -> void:
	set_tool_hints([])


## What the row shows, in order: the base hints, or the tool's hints followed by the base
## hints in KEPT_WITH_A_TOOL.
func shown_hints() -> Array[Dictionary]:
	if _tool_hints.is_empty():
		return _current_hints
	var shown: Array[Dictionary] = _tool_hints.duplicate()
	var taken := {}
	for hint in shown:
		taken[hint["key"]] = true
	for hint in _current_hints:
		if KEPT_WITH_A_TOOL.has(hint["key"]) and not taken.has(hint["key"]):
			shown.append(hint)
	return shown


## The chip shown for [param key], or null. A chip that is fading out still
## counts until it is freed.
func chip_for(key: String) -> Control:
	return _chips.get(key)


func _are_hints_equal(new_hints: Array) -> bool:
	if new_hints.size() != _current_hints.size():
		return false
	for i in range(new_hints.size()):
		if (
			new_hints[i]["key"] != _current_hints[i]["key"]
			or new_hints[i]["action"] != _current_hints[i]["action"]
		):
			return false
	return true


## Bring the chips in line with shown_hints(), animating only what changed. While
## the bar is hidden (or on its way out) nobody sees single chips, so stale ones
## go at once and new ones arrive opaque; the bar's own entrance carries them.
func _sync() -> void:
	_wake()
	var shown := shown_hints()
	if shown.is_empty():
		_show_bar(false)
		return
	var animate := _bar_shown
	var wanted := {}
	for hint in shown:
		wanted[hint["key"]] = true
	for key in _chips.keys():
		if wanted.has(key):
			continue
		if not animate:
			_drop_chip(key)
		elif not _leaving.has(key):
			_leaving[key] = true
			_fade_chip(key, 0.0)
	var previous: Control = null
	for hint in shown:
		previous = _sync_chip(hint, previous, animate)
	on_drawers_moved()
	_show_bar(true)


## Keep, revive or create the chip for [param hint] and place it after
## [param previous]. Kept chips move only when they sit before the chip they
## should follow, so chips fading out stay where they were.
func _sync_chip(hint: Dictionary, previous: Control, animate: bool) -> Control:
	var key: String = hint["key"]
	var alpha := 1.0
	var chip: Control = _chips.get(key)
	if chip == null:
		chip = _create_hint_widget(key, hint["action"])
		_set_off(chip, bool(hint.get("off", false)))
		_chips[key] = chip
		hints_container.add_child(chip)
		hints_container.move_child(chip, 0 if previous == null else previous.get_index() + 1)
		if animate:
			chip.modulate.a = 0.0
			_fade_chip(key, alpha)
		else:
			chip.modulate.a = alpha
		return chip
	_action_label(chip).text = hint["action"]
	_set_off(chip, bool(hint.get("off", false)))
	if _leaving.has(key):
		_leaving.erase(key)
		_fade_chip(key, alpha)
	elif not animate:
		_kill_chip_tween(key)
		chip.modulate.a = alpha
	elif not is_equal_approx(chip.modulate.a, alpha):
		_fade_chip(key, alpha)
	if previous != null and chip.get_index() < previous.get_index():
		hints_container.move_child(chip, previous.get_index())
	return chip


func _fade_chip(key: String, alpha: float) -> void:
	_kill_chip_tween(key)
	var chip: Control = _chips[key]
	var fading_in := alpha > 0.0
	var tween := chip.create_tween().set_trans(Tween.TRANS_CUBIC)
	tween.set_ease(Tween.EASE_OUT if fading_in else Tween.EASE_IN)
	var duration := (
		Constants.ANIM_FADE_IN_DURATION if fading_in else Constants.ANIM_FADE_OUT_DURATION
	)
	tween.tween_property(chip, "modulate:a", alpha, duration)
	if not fading_in:
		tween.tween_callback(_drop_chip.bind(key))
	_chip_tweens[key] = tween


func _kill_chip_tween(key: String) -> void:
	var tween: Tween = _chip_tweens.get(key)
	if tween and tween.is_valid():
		tween.kill()
	_chip_tweens.erase(key)


## Free [param key]'s chip now. Its fade, bound to the chip, dies with it (this
## also runs as a fade-out's own last step, so it does not kill that tween).
func _drop_chip(key: String) -> void:
	_chip_tweens.erase(key)
	_leaving.erase(key)
	var chip: Control = _chips.get(key)
	_chips.erase(key)
	if chip == null:
		return
	hints_container.remove_child(chip)
	chip.queue_free()
	on_drawers_moved()


func _show_bar(on: bool) -> void:
	if on == _bar_shown:
		return
	_bar_shown = on
	if _bar_tween and _bar_tween.is_valid():
		_bar_tween.kill()
	# Each leg tweens from wherever an interrupted one left off, so rapid
	# show/hide calls never drift.
	_bar_tween = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC)
	if on:
		_bar_tween.set_ease(Tween.EASE_OUT)
		_bar_tween.tween_property(_bar, "modulate:a", 1.0, Constants.ANIM_FADE_IN_DURATION)
		_bar_tween.tween_property(_bar, "offset_transform_position:y", 0.0, BAR_IN_DURATION)
		return
	_bar_tween.set_ease(Tween.EASE_IN)
	_bar_tween.tween_property(_bar, "modulate:a", 0.0, Constants.ANIM_FADE_OUT_DURATION)
	_bar_tween.tween_property(
		_bar, "offset_transform_position:y", SLIDE_DISTANCE, Constants.ANIM_FADE_OUT_DURATION
	)
	_bar_tween.chain().tween_callback(_on_bar_hidden)


## The bar is out of sight with nothing to show: free its chips.
func _on_bar_hidden() -> void:
	if _bar_shown:
		return
	for key in _chips.keys():
		_drop_chip(key)


func _create_hint_widget(key: String, action: String) -> Control:
	var hbox := HBoxContainer.new()
	hbox.name = "Hint_" + key.validate_node_name()
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_theme_constant_override("separation", 6)

	var chip := PanelContainer.new()
	chip.theme_type_variation = &"KeyChip"
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var key_label := Label.new()
	key_label.text = key
	key_label.theme_type_variation = &"Body"
	chip.add_child(key_label)
	hbox.add_child(chip)

	var action_label := Label.new()
	action_label.name = "Action"
	action_label.text = action
	# The caption's size in ink, not soft ink: the hint chip says how to use the board, so its
	# words read as the key caps do.
	action_label.theme_type_variation = LIVE_WORDS
	hbox.add_child(action_label)
	return hbox


func _action_label(chip: Control) -> Label:
	return chip.get_node("Action") as Label


## True when `chip` stands off (set_tool_hints): its key cap's plate at OFF_ALPHA and its words in
## OFF_WORDS.
static func is_off(chip: Control) -> bool:
	return (chip.get_node("Action") as Label).theme_type_variation == OFF_WORDS


## Stands `chip` off or live in place (see OFF_ALPHA): only the key cap's plate fades; its words
## stay solid.
static func _set_off(chip: Control, off: bool) -> void:
	(chip.get_node("Action") as Label).theme_type_variation = OFF_WORDS if off else LIVE_WORDS
	var cap := chip.get_child(0) as Control
	cap.self_modulate.a = OFF_ALPHA if off else 1.0
