extends GutTest

## The input hint bar stays anchored to the bottom edge (its slide is a draw
## offset, never a position change), rests above the floors in its band or steps
## out under one too high, and hint changes are diffed by key: kept chips stay the
## same nodes, new ones fade in, dropped ones fade out and go.

const HINTS_SCENE := preload("res://scenes/ui/input_hints.tscn")
## Longer than every fade and the bar's slide (0.25 s).
const SETTLE_S := 0.4

var _hints: InputHints


func before_each() -> void:
	_hints = HINTS_SCENE.instantiate()
	add_child_autofree(_hints)


func _bar() -> MarginContainer:
	return _hints._bar


func _row_keys() -> Array:
	var keys := []
	for chip in _hints.hints_container.get_children():
		keys.append(String(chip.name).trim_prefix("Hint_"))
	return keys


func _show_grid_and_measure() -> void:
	_hints.set_hints([{"key": "G", "action": "Grid"}, {"key": "M", "action": "Measure"}])
	await wait_seconds(SETTLE_S)


## Tweening position.y on the bottom-anchored bar rewrote its offsets against
## the top anchor and left it at the top of the screen.
func test_bar_slides_in_without_leaving_the_bottom_edge() -> void:
	assert_eq(_bar().modulate.a, 0.0, "starts hidden")
	await _show_grid_and_measure()
	assert_eq(_bar().anchor_top, 1.0)
	assert_eq(_bar().anchor_bottom, 1.0)
	assert_eq(_bar().offset_top, 0.0, "no fixed height: the bar is as tall as its row")
	assert_eq(_bar().offset_bottom, 0.0)
	assert_eq(_bar().offset_transform_position, Vector2.ZERO)
	assert_almost_eq(_bar().modulate.a, 1.0, 0.001)


func test_replace_hint_swaps_a_chip_in_place_and_adds_when_absent() -> void:
	_hints.set_hints(
		[
			{"key": "Scroll", "action": "Zoom"},
			CameraRig.turn_hint(false),
			{"key": "F1", "action": "Help"},
		]
	)
	await wait_seconds(SETTLE_S)
	var live := CameraRig.turn_hint(true)
	_hints.replace_hint("Q E", live.key, live.action)
	await wait_seconds(SETTLE_S)
	assert_eq(_row_keys(), ["Scroll", "Alt + Q E", "F1"], "the chip keeps its place")
	_hints.replace_hint("nothing", "Z", "Added")
	await wait_seconds(SETTLE_S)
	assert_eq(_row_keys().back(), "Z", "an absent key is added at the end")
	_hints.set_tool_hints([{"key": "Tab", "action": "Shape"}])
	await wait_seconds(SETTLE_S)
	assert_has(_row_keys(), "Alt + Q E", "the live turn keys stay beside a tool's hints")


func test_set_street_swaps_the_play_row_and_back() -> void:
	_hints.set_street(true)
	assert_true(_hints.is_street())
	assert_eq(_hints.shown_hints().size(), 0, "a bar with no base hints stays empty")
	_hints.set_hints(CameraRig.play_hints(false))
	await wait_seconds(SETTLE_S)
	var orbit_row := _row_keys()
	assert_has(orbit_row, "G")
	_hints.set_street(true)
	await wait_seconds(SETTLE_S)
	var street := CameraRig.play_hints(true)
	var keys := []
	for hint in street:
		keys.append(hint["key"])
	assert_eq(_row_keys(), keys.map(func(k: String) -> String: return k.validate_node_name()))
	assert_eq(street[0]["action"], "Walk")
	assert_eq(_hints.chip_for("WASD").get_node("Action").text, "Walk", "the WASD chip is relabeled")
	_hints.set_street(false)
	await wait_seconds(SETTLE_S)
	assert_eq(_row_keys(), orbit_row, "the orbit row comes back in its order")
	assert_false(_hints.is_street())


func test_street_row_lists_only_working_keys() -> void:
	var labels := {}
	for hint in CameraRig.play_hints(true):
		labels[hint["key"]] = hint["action"]
	assert_eq(labels["V"], "Table view", "not Leave: the Leave pebble ends the session")
	assert_false(labels.has("F9 or V"), "one key a chip: F1 lists F9")
	assert_eq(labels["Scroll"], "Zoom", "the table's word for the wheel")
	assert_false(labels.has("Home"), "the orbit's reset is not the street's")
	assert_false(labels.has("G"), "the grid is not adapted to the eye yet")
	assert_false(labels.has("Alt + drag"))
	assert_false(labels.values().has("Pan"), "Pan is the orbit view's caption")


## The play rows are the few keys a newcomer needs, one or two words a chip: the table's Pan, Zoom,
## Turn view, Grid and Help, the street's Walk, Zoom, Table view and Help.
func test_play_rows_are_short() -> void:
	var table := []
	for hint in CameraRig.play_hints(false):
		table.append(hint["action"])
	assert_eq(table, ["Pan", "Zoom", "Turn view", "Grid", "Help"])
	var street := []
	for hint in CameraRig.play_hints(true):
		street.append(hint["action"])
	assert_eq(street, ["Walk", "Zoom", "Table view", "Help"])
	for hint in CameraRig.play_hints(false) + CameraRig.play_hints(true):
		assert_lte(String(hint["action"]).split(" ").size(), 2, "%s: two words at most" % hint)


func test_chips_use_the_key_chip_style() -> void:
	await _show_grid_and_measure()
	var chip: Control = _hints.chip_for("G")
	assert_eq(chip.get_child(0).theme_type_variation, &"KeyChip")
	assert_eq(_hints._action_label(chip).text, "Grid")


func test_adding_a_hint_keeps_the_other_chips_and_fades_in_only_the_new_one() -> void:
	await _show_grid_and_measure()
	var grid_chip := _hints.chip_for("G")
	var measure_chip := _hints.chip_for("M")
	_hints.add_hint("Shift", "Free Move")
	assert_same(_hints.chip_for("G"), grid_chip)
	assert_same(_hints.chip_for("M"), measure_chip)
	assert_eq(grid_chip.modulate.a, 1.0, "kept chips do not animate")
	assert_eq(_hints.chip_for("Shift").modulate.a, 0.0, "the new chip fades in")
	assert_eq(_bar().offset_transform_position, Vector2.ZERO, "the bar does not re-slide")
	assert_eq(_row_keys(), ["G", "M", "Shift"])
	await wait_seconds(SETTLE_S)
	assert_almost_eq(_hints.chip_for("Shift").modulate.a, 1.0, 0.001)


func test_removing_a_hint_fades_out_only_that_chip() -> void:
	await _show_grid_and_measure()
	_hints.add_hint("Shift", "Free Move")
	await wait_seconds(SETTLE_S)
	var grid_chip := _hints.chip_for("G")
	_hints.remove_hint("Shift")
	assert_true(_hints._leaving.has("Shift"), "the dropped chip fades out in place")
	assert_eq(_row_keys().size(), 3)
	await wait_seconds(SETTLE_S)
	assert_eq(_row_keys(), ["G", "M"])
	assert_null(_hints.chip_for("Shift"))
	assert_same(_hints.chip_for("G"), grid_chip)
	assert_eq(grid_chip.modulate.a, 1.0)
	assert_almost_eq(_bar().modulate.a, 1.0, 0.001, "the bar stays up")


func test_a_key_readded_while_fading_out_takes_its_chip_back() -> void:
	await _show_grid_and_measure()
	var measure_chip := _hints.chip_for("M")
	_hints.remove_hint("M")
	_hints.add_hint("M", "Measure")
	assert_same(_hints.chip_for("M"), measure_chip)
	assert_false(_hints._leaving.has("M"))
	await wait_seconds(SETTLE_S)
	assert_eq(_row_keys(), ["G", "M"])
	assert_almost_eq(measure_chip.modulate.a, 1.0, 0.001)


func test_relabel_updates_the_chip_in_place() -> void:
	await _show_grid_and_measure()
	var grid_chip := _hints.chip_for("G")
	_hints.add_hint("G", "Hide grid")
	assert_same(_hints.chip_for("G"), grid_chip)
	assert_eq(_hints._action_label(grid_chip).text, "Hide grid")


func test_set_hints_keeps_chips_and_follows_the_new_order() -> void:
	await _show_grid_and_measure()
	var grid_chip := _hints.chip_for("G")
	var measure_chip := _hints.chip_for("M")
	_hints.set_hints(
		[
			{"key": "Scroll", "action": "Height"},
			{"key": "G", "action": "Grid"},
			{"key": "M", "action": "Measure"},
		]
	)
	assert_eq(_row_keys(), ["Scroll", "G", "M"])
	assert_same(_hints.chip_for("G"), grid_chip)
	assert_same(_hints.chip_for("M"), measure_chip)


func test_clear_slides_the_bar_out_and_frees_the_chips() -> void:
	await _show_grid_and_measure()
	_hints.clear_hints()
	await wait_seconds(SETTLE_S)
	assert_almost_eq(_bar().modulate.a, 0.0, 0.001)
	assert_eq(_bar().offset_transform_position.y, InputHints.SLIDE_DISTANCE)
	assert_eq(_bar().offset_top, 0.0, "still anchored at the bottom")
	assert_eq(_bar().offset_bottom, 0.0, "still anchored at the bottom")
	assert_eq(_hints.hints_container.get_child_count(), 0)


## A tool's keys lead while it is active and the camera keys step out (Help stays); when the
## tool ends the base hints come back in their own order, not with Measure and Grid last.
func test_a_tool_layer_leads_and_the_base_row_returns_in_order() -> void:
	var base := [
		{"key": "Esc", "action": "Pause"},
		{"key": "WASD", "action": "Pan"},
		{"key": "M", "action": "Measure"},
		{"key": "G", "action": "Grid"},
		{"key": "F1", "action": "Help"},
	]
	_hints.set_hints(base)
	await wait_seconds(SETTLE_S)
	_hints.set_tool_hints([{"key": "LMB", "action": "Place point"}, {"key": "M", "action": "Done"}])
	await wait_seconds(SETTLE_S)
	assert_eq(_row_keys(), ["LMB", "M", "F1"])
	assert_eq(_hints._action_label(_hints.chip_for("M")).text, "Done")
	_hints.clear_tool_hints()
	await wait_seconds(SETTLE_S)
	assert_eq(_row_keys(), ["Esc", "WASD", "M", "G", "F1"])
	assert_eq(_hints._action_label(_hints.chip_for("M")).text, "Measure")


## A tool hint marked off keeps its chip in place, faded, and comes back on in place.
func test_an_off_tool_hint_keeps_its_chip_in_place() -> void:
	_hints.set_hints([{"key": "F1", "action": "Help"}])
	await wait_seconds(SETTLE_S)
	var on := [{"key": "Click", "action": "Place rock"}, {"key": "Drag", "action": "Turn it"}]
	_hints.set_tool_hints(on)
	await wait_seconds(SETTLE_S)
	var chip := _hints.chip_for("Click")
	_hints.set_tool_hints(
		[
			{"key": "Click", "action": "Place rock", "off": true},
			{"key": "Drag", "action": "Turn it", "off": true},
		]
	)
	await wait_seconds(SETTLE_S)
	assert_eq(_row_keys(), ["Click", "Drag", "F1"], "the chips stay")
	assert_eq(_hints.chip_for("Click"), chip, "the same chip")
	assert_true(InputHints.is_off(chip), "stood off")
	assert_almost_eq(chip.modulate.a, 1.0, 0.02, "its words never alpha-dimmed (C2)")
	var cap := chip.get_child(0) as Control
	assert_almost_eq(cap.self_modulate.a, InputHints.OFF_ALPHA, 0.02, "the key cap's plate fades")
	var words := chip.get_node("Action") as Label
	var ink := words.get_theme_color(&"font_color")
	assert_gte(_contrast(ink, ThemeColors.PAPER), 4.5, "off words keep 4.5:1 on the paper (C6)")
	_hints.set_tool_hints(on)
	await wait_seconds(SETTLE_S)
	assert_false(InputHints.is_off(chip), "on again")
	assert_almost_eq(cap.self_modulate.a, 1.0, 0.02, "the plate whole again")


## WCAG contrast of two opaque sRGB colours.
func _contrast(a: Color, b: Color) -> float:
	var lum := func(c: Color) -> float:
		var lin := func(v: float) -> float:
			return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)
		return 0.2126 * lin.call(c.r) + 0.7152 * lin.call(c.g) + 0.0722 * lin.call(c.b)
	var la: float = lum.call(a)
	var lb: float = lum.call(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


## A row that must wrap is held to the narrowest width that keeps its line count, so its
## lines come out even and the last chip (Help) is never left alone on a line.
func test_a_wrapped_row_balances_its_lines() -> void:
	var widths: Array[float] = [100.0, 100.0, 100.0, 100.0, 100.0, 60.0]
	# One line is 560 + 5 * 10 = 610; in 600 the greedy wrap leaves the 60 alone.
	assert_eq(InputHints.wrapped_lines(widths, 10.0, 600.0), 2)
	var width := InputHints.balanced_width(widths, 10.0, 600.0)
	assert_eq(InputHints.wrapped_lines(widths, 10.0, width), 2)
	assert_true(width <= 331.0, "three chips a line, not five and one: %.0f" % width)
	assert_eq(InputHints.balanced_width(widths, 10.0, 700.0), 610.0, "one line fits")
	assert_eq(InputHints.balanced_width([] as Array[float], 10.0, 600.0), 0.0)


## The key caps stand centered in the backdrop: the gap above the topmost cap equals the gap below
## the lowest (a bar of fixed 52 px height with its flow row at the top would sit 4 px under the
## edge and 9 px above the foot). Held for a single line and for a wrapped row.
func test_key_caps_are_centered_in_the_backdrop() -> void:
	_hints.set_hints([{"key": "WASD", "action": "Pan"}, {"key": "Scroll", "action": "Zoom"}])
	await wait_seconds(SETTLE_S)
	_assert_caps_centered("one line")
	var keys := ["Esc", "WASD", "Scroll", "Q E", "Home", "M", "G", "Click", "Tab", "Ctrl + click"]
	var many: Array[Dictionary] = []
	for key in keys:
		many.append({"key": key, "action": "A caption of some length"})
	_hints.set_hints(many)
	await wait_seconds(SETTLE_S)
	var caps := _cap_rects()
	assert_gt(caps[caps.size() - 1].position.y, caps[0].position.y, "the row wrapped")
	_assert_caps_centered("wrapped")


func _cap_rects() -> Array[Rect2]:
	var caps: Array[Rect2] = []
	for chip in _hints.hints_container.get_children():
		caps.append((chip.get_child(0) as Control).get_global_rect())
	return caps


func _assert_caps_centered(label: String) -> void:
	var panel: Rect2 = _hints._backdrop.get_global_rect()
	var top := INF
	var bottom := -INF
	for cap in _cap_rects():
		top = minf(top, cap.position.y)
		bottom = maxf(bottom, cap.end.y)
	var above := top - panel.position.y
	var below := panel.end.y - bottom
	assert_almost_eq(above, below, 1.0, "%s: top gap equals bottom gap" % label)
	var air := float(_hints._backdrop.get_theme_constant(&"space_2", &"Space"))
	assert_almost_eq(above, air, 1.0, "%s: the air is the theme's space_2" % label)


## A control in FLOORS, shown, `size` big, its foot `foot` px over the canvas bottom, centered.
func _floor(size: Vector2, foot: float) -> Control:
	var control := Control.new()
	control.size = size
	var canvas := get_viewport().get_visible_rect().size
	control.position = Vector2((canvas.x - size.x) / 2.0, canvas.y - foot - size.y)
	control.add_to_group(InputHints.FLOORS)
	add_child_autofree(control)
	return control


## A floor in the bar's band lifts the bar to FLOOR_GAP above it, by real layout (top_edge and the
## wake band follow); hiding the floor sets the bar back at the bottom edge.
func test_a_floor_lifts_the_bar_above_it_and_back() -> void:
	await _show_grid_and_measure()
	var rest := _hints._backdrop.get_global_rect()
	var pebble := _floor(Vector2(400.0, 40.0), 16.0)
	_hints.on_drawers_moved()
	await wait_seconds(SETTLE_S)
	var lifted := _hints._backdrop.get_global_rect()
	assert_almost_eq(lifted.end.y, pebble.get_global_rect().position.y - InputHints.FLOOR_GAP, 0.5)
	assert_almost_eq(_hints.lift(), rest.end.y - lifted.end.y, 0.5, "lift() says how far")
	assert_almost_eq(_hints.top_edge(), lifted.position.y, 0.5, "the toasts see the lifted bar")
	assert_almost_eq(lifted.size.y, rest.size.y, 0.5, "the bar keeps its height")
	assert_false(_hints.is_stepped_out())
	pebble.visible = false
	await wait_seconds(SETTLE_S)
	assert_almost_eq(_hints._backdrop.get_global_rect().end.y, rest.end.y, 0.5, "back at the edge")
	assert_eq(_bar().offset_bottom, 0.0)


## A floor that would lift the bar past MAX_LIFT_PX (a card over the pebbles) steps it out: its
## backdrop fades and top_edge is INF; the bar steps back in when the floor goes.
func test_a_floor_too_high_steps_the_bar_out() -> void:
	await _show_grid_and_measure()
	var card := _floor(Vector2(334.0, 300.0), 16.0)
	_hints.on_drawers_moved()
	await wait_seconds(SETTLE_S)
	assert_true(_hints.is_stepped_out())
	assert_almost_eq(_hints._backdrop.modulate.a, 0.0, 0.01, "the backdrop has faded")
	assert_eq(_hints.top_edge(), INF)
	card.visible = false
	await wait_seconds(SETTLE_S)
	assert_false(_hints.is_stepped_out())
	assert_almost_eq(_hints._backdrop.modulate.a, 1.0, 0.01)


## A floor or an obstacle that stands clear of the bar's band (above it) moves nothing.
func test_controls_above_the_band_leave_the_bar_alone() -> void:
	await _show_grid_and_measure()
	var rest := _hints._backdrop.get_global_rect()
	_floor(Vector2(600.0, 200.0), 200.0)
	var side := Control.new()
	side.size = Vector2(500.0, 100.0)
	side.position = Vector2(0.0, 0.0)
	side.add_to_group(InputHints.OBSTACLES)
	add_child_autofree(side)
	_hints.on_drawers_moved()
	await wait_seconds(SETTLE_S)
	assert_eq(_hints.lift(), 0.0)
	assert_true(_hints._backdrop.get_global_rect().is_equal_approx(rest), "the bar did not move")


func test_hints_set_while_hidden_arrive_with_the_bar() -> void:
	_hints.set_hints([{"key": "G", "action": "Grid"}])
	assert_eq(_hints.chip_for("G").modulate.a, 1.0, "the bar's entrance carries the chip")
	assert_true(_hints._bar_shown)
