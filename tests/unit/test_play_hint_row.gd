extends GutTest

## The play hint row: entering play sets the camera's base row (CameraRig.play_hints), and the bar
## rests in its own band directly above the play HUD's bottom pebbles (PlayHud's floors,
## InputHints.FLOORS), clear of every HUD control, on the 1920x1080 canvas (100% interface size
## on any 16:9 window), the 1371x771 one (Auto at 720p) and the 1280x720 one (150%), for the
## orbit row and the street row. With the token browser open the bar stays above the pebbles when
## the browser stands clear of its band, and steps out when it reaches down to it; with the Events
## card open it steps out (the card stands over the pebbles, and resting on it would float the bar
## over the board). Toasts stand 16 px clear of the bar, and leaving play clears the row.
##
## Each case opens the real play scene in a SubViewport of the canvas size, as the fit tests do,
## with its own hint bar in that viewport, and runs the entrance tweens to their end.

const PLAY_SCENE := preload("res://scenes/states/playing/gameplay_menu.tscn")
const HINTS_SCENE := preload("res://scenes/ui/input_hints.tscn")
const TOASTS_SCENE := preload("res://scenes/ui/toast_container.tscn")
## The canvases: 100% on any 16:9 window, Auto at 720p, and 150% (InterfaceSize).
const CANVASES: Array[Vector2i] = [Vector2i(1920, 1080), Vector2i(1371, 771), Vector2i(1280, 720)]
## Longer than any entrance or slide.
const SETTLE_S := 3.0
const SLACK_PX := 0.5
## How much wider than the bottom pebble group the play row may come out at 100% (canvas px): the
## five-chip table row measures about 525 against the group's 513.
const PEBBLE_GROUP_SLACK_PX := 48.0

var _host: SubViewport
var _scene: Node
var _old_scene: Node
var _play: Node
var _menu: Node
var _hints: InputHints


## A bare node stands in for the current scene, as in test_interface_size_fit (the drag code and
## the builder's preview wait on one), and holds the canvas.
func before_each() -> void:
	_old_scene = get_tree().current_scene
	_scene = Node.new()
	_scene.name = "PlayHintRowScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene
	_host = SubViewport.new()
	_host.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_scene.add_child(_host)


func after_each() -> void:
	for node in _host.find_children("ColorRect", "ColorRect", true, false):
		UIManager.unregister_overlay(node as Control)
	UIManager.clear_hints()
	UIManager.set_street_hints(false)
	get_tree().current_scene = _old_scene
	_scene.queue_free()


## The play scene on a `canvas` canvas with its HUD shown for the GM (no map is loaded, so the HUD
## is shown by hand), and a hint bar in the same viewport with the base row of the orbit view or,
## with `street`, the street.
func _stage(canvas: Vector2i, street: bool) -> void:
	_host.size = canvas
	_play = PLAY_SCENE.instantiate()
	_host.add_child(_play)
	_menu = _play.get_node("GameplayMenu")
	var hud := _hud()
	hud.visible = true
	hud.set_gm(true)
	hud.set_map_name("Mossy Hollow", "")
	hud.set_time("Afternoon, clear sky", true, "")
	_hints = HINTS_SCENE.instantiate() as InputHints
	_host.add_child(_hints)
	_hints.set_hints(CameraRig.play_hints(street))
	await _settle()


func _hud() -> PlayHud:
	return _menu.get("hud") as PlayHud


## Let deferred refits run and every tween reach its end.
func _settle() -> void:
	await wait_process_frames(2)
	for tween in get_tree().get_processed_tweens():
		tween.custom_step(SETTLE_S)
	await wait_process_frames(3)
	for tween in get_tree().get_processed_tweens():
		tween.custom_step(SETTLE_S)
	await wait_process_frames(2)


func _backdrop() -> Control:
	return _hints.get_node("%BackdropPanel") as Control


## Where `control` draws: its rect moved by every offset transform on it and its ancestors.
func _drawn_rect(control: Control) -> Rect2:
	var rect := control.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, control.size)
	var node: Node = control
	while node is Control:
		var each := node as Control
		if each.offset_transform_enabled:
			rect.position += each.offset_transform_position
		node = node.get_parent()
	return rect


func _drawn_alpha(control: Control) -> float:
	var alpha := control.self_modulate.a
	var node: Node = control
	while node is CanvasItem:
		alpha *= (node as CanvasItem).modulate.a
		node = node.get_parent()
	return alpha


## The HUD's controls the bar must stay clear of, the shown ones.
func _hud_controls() -> Array[Control]:
	var hud := _hud()
	var all: Array[Control] = [
		hud.name_pebble,
		hud.time_pebble,
		hud.plates,
		hud.tokens_pebble,
		hud.measure_pebble,
		hud.settings_pebble,
		hud.events_pebble,
		hud.leave_pebble,
		hud.events_card,
		_menu.get_node("AssetBrowserContainer/PanelContainer") as Control,
	]
	var shown: Array[Control] = []
	for control in all:
		if control.is_visible_in_tree():
			shown.append(control)
	return shown


## The bar shows, whole on the canvas, its foot GAP above the bottom row, and over no HUD control.
func _assert_rests_clear(what: String) -> void:
	var backdrop := _backdrop()
	assert_almost_eq(_drawn_alpha(backdrop), 1.0, 0.01, "%s: the bar shows" % what)
	var bar := _drawn_rect(backdrop)
	var canvas := Rect2(Vector2.ZERO, Vector2(_host.size))
	assert_true(canvas.encloses(bar), "%s: on the canvas, %s" % [what, bar])
	var row := _hud().tokens_pebble.get_parent() as Control
	var gap := row.get_global_rect().position.y - bar.end.y
	assert_almost_eq(gap, InputHints.FLOOR_GAP, 1.0, "%s: a gap above the pebbles" % what)
	var under := PackedStringArray()
	for control in _hud_controls():
		if _drawn_rect(control).intersects(bar):
			under.append(control.name)
	assert_eq(under.size(), 0, "%s: over %s" % [what, ", ".join(under)])


## How many lines the row's chips lie on.
func _lines() -> int:
	var tops := {}
	for chip in _hints.hints_container.get_children():
		tops[roundi((chip as Control).position.y)] = true
	return tops.size()


func test_entering_play_sets_the_base_row_and_leaving_clears_it() -> void:
	_host.size = Vector2i(1920, 1080)
	UIManager.clear_hints()
	_play = PLAY_SCENE.instantiate()
	_host.add_child(_play)
	_menu = _play.get_node("GameplayMenu")
	var level := LevelPlayController.new()
	_scene.add_child(level)
	_menu.call(&"setup", level)
	var keys := []
	for hint in UIManager._input_hints.shown_hints():
		keys.append(hint["key"])
	var want := []
	for hint in CameraRig.play_hints(false):
		want.append(hint["key"])
	assert_eq(keys, want, "the orbit row")
	_play.queue_free()
	await wait_process_frames(2)
	assert_eq(UIManager._input_hints.shown_hints().size(), 0, "no row outlives play")


func test_the_row_rests_above_the_pebbles_on_every_canvas() -> void:
	for canvas in CANVASES:
		for street in [false, true]:
			var what := "%s %s" % [canvas, "street" if street else "table"]
			await _stage(canvas, street)
			_assert_rests_clear(what)
			if canvas.x >= 1920:
				assert_eq(_lines(), 1, "%s: one line" % what)
			else:
				assert_lte(_lines(), 2, "%s: wraps rather than clips" % what)
			_play.free()
			_hints.free()


## The row reads as a second tier of the HUD it rests on: at 100% (the 1920x1080 canvas) it is
## about as wide as the bottom pebble group, and at 150% (the 1280x720 canvas) it stays on one
## line and clear of the Leave pebble's column, for the table row and the street row.
func test_the_row_is_as_wide_as_the_pebble_group() -> void:
	for street in [false, true]:
		var what := "street" if street else "table"
		await _stage(CANVASES[0], street)
		var bar := _drawn_rect(_backdrop())
		var group := (_hud().tokens_pebble.get_parent() as Control).get_global_rect()
		assert_lte(bar.size.x, group.size.x + PEBBLE_GROUP_SLACK_PX, "%s at 100%%: %s" % [what, bar])
		_play.free()
		_hints.free()
		await _stage(CANVASES[2], street)
		bar = _drawn_rect(_backdrop())
		var leave := _hud().leave_pebble.get_global_rect()
		assert_eq(_lines(), 1, "%s at 150%%: one line" % what)
		assert_lt(bar.end.x, leave.position.x, "%s at 150%%: clear of Leave's column" % what)
		_play.free()
		_hints.free()


## The browser is a panel centered on the board: where it stands clear of the bar's band the bar
## keeps its place above the pebbles; where it reaches down into the band the bar steps out.
func test_the_token_browser_leaves_the_row_or_steps_it_out() -> void:
	for canvas in CANVASES:
		await _stage(canvas, false)
		_menu.call(&"_on_tokens_pressed")
		await _settle()
		var panel := _menu.get_node("AssetBrowserContainer/PanelContainer") as Control
		assert_true(panel.is_visible_in_tree(), "the browser is open")
		if _hints.is_stepped_out():
			assert_almost_eq(_drawn_alpha(_backdrop()), 0.0, 0.01, "%s: stepped out" % canvas)
		else:
			_assert_rests_clear("%s, browser open" % canvas)
		_menu.call(&"_on_tokens_pressed")
		await _settle()
		_assert_rests_clear("%s, browser closed" % canvas)
		_play.free()
		_hints.free()


## The Events card stands over its pebble, a gap above the row: the bar steps out, and comes
## back above the pebbles when the card closes.
func test_the_events_card_steps_the_row_out() -> void:
	for canvas in [CANVASES[0], CANVASES[2]]:
		await _stage(canvas, false)
		var level := LevelPlayController.new()
		_scene.add_child(level)
		_menu.call(&"setup", level)
		# setup hides the HUD with no map loaded; shown again for the GM, as with a map.
		_hud().visible = true
		_hud().set_gm(true)
		_menu.call(&"_on_events_pressed")
		await _settle()
		assert_true(_hud().events_card.is_visible_in_tree(), "the card is open")
		assert_true(_hints.is_stepped_out(), "%s: the bar steps out" % canvas)
		assert_almost_eq(_drawn_alpha(_backdrop()), 0.0, 0.01, "%s: and is not drawn" % canvas)
		assert_eq(_hints.top_edge(), INF, "the toasts need not clear it")
		_menu.call(&"_on_events_pressed")
		await _settle()
		assert_false(_hints.is_stepped_out())
		_assert_rests_clear("%s, card closed" % canvas)
		_play.free()
		_hints.free()
		level.free()


## A tool's keys lead the row and the bar keeps its band (the measure tool's row).
func test_a_tool_row_rests_above_the_pebbles() -> void:
	for canvas in [CANVASES[0], CANVASES[2]]:
		await _stage(canvas, false)
		_hints.set_tool_hints(
			MeasureTool.hints_for(MeasureTool.Mode.LINE, MeasureTool.State.PLACING_START)
		)
		await _settle()
		_assert_rests_clear("%s, measuring" % canvas)
		assert_eq(_lines(), 1, "%s: the measure row on one line" % canvas)
		_play.free()
		_hints.free()


## A token drag lays its keys over the play row and gives the row back as it was: during the drag
## the Scroll chip reads Height and Cancel and Free move join; after the drop the row is the one
## from before, in its order, Zoom back, with no Measure or Grid chip appended (DraggableToken's
## drag hints, the ones its drag start, stop and cancel set and clear).
func test_a_token_drag_gives_the_row_back() -> void:
	UIManager.set_hints(CameraRig.play_hints(false))
	var bar := UIManager._input_hints as InputHints
	var before := bar.shown_hints().duplicate(true)
	var token: DraggableToken = autofree(DraggableToken.new())
	token.call(&"_add_drag_hints")
	UIManager.add_hint(InputProfile.label(&"free_move"), "Free move")
	var scroll := InputProfile.label(&"drag_height")
	assert_eq(bar.action_for(scroll), "Height", "the Scroll chip reads Height during the drag")
	assert_eq(bar.action_for(InputProfile.label(&"cancel_drag")), "Cancel")
	token.call(&"_remove_drag_hints")
	assert_eq(bar.shown_hints(), before, "the row from before, in its order, Zoom back")
	token.call(&"_remove_drag_hints")
	assert_eq(bar.shown_hints(), before, "a second clear (freed while settling) changes nothing")
	UIManager.set_street_hints(true)
	var street := bar.shown_hints().duplicate(true)
	token.call(&"_add_drag_hints")
	token.call(&"_remove_drag_hints")
	assert_eq(bar.shown_hints(), street, "the street row too")


## The measure tool's chips say one or two plain words each; a bare click that places a point and
## the Right-click that takes a step back have no chip; Done ends every mode's row.
func test_the_measure_row_is_plain_words() -> void:
	var line := MeasureTool.hints_for(MeasureTool.Mode.LINE, MeasureTool.State.PLACING_START)
	var words := line.map(func(hint: Dictionary) -> String: return hint["action"])
	assert_eq(words, ["Snap", "Shape", "Done"])
	var center := MeasureTool.hints_for(
		MeasureTool.Mode.SPHERE, MeasureTool.State.PLACING_VOLUME_CENTER
	)
	words = center.map(func(hint: Dictionary) -> String: return hint["action"])
	assert_eq(words, ["Shape", "Done"])
	var radius := MeasureTool.hints_for(
		MeasureTool.Mode.CYLINDER, MeasureTool.State.PLACING_VOLUME_RADIUS
	)
	words = radius.map(func(hint: Dictionary) -> String: return hint["action"])
	assert_eq(words, ["Lock radius", "Shape", "Done"])
	var undo_key := InputProfile.label(&"undo_cancel")
	for hint in line + center + radius:
		assert_lte(String(hint["action"]).split(" ").size(), 2, "%s: two words at most" % hint)
		assert_ne(hint["key"], undo_key, "%s: no Right-click chip" % hint)


## The toast column stands BAR_GAP_PX (16) clear of the lifted bar: the column finds the first bar
## in InputHints.GROUP, the UIManager's in the root viewport, so the play scene opens there.
func test_toasts_stand_clear_of_the_lifted_bar() -> void:
	var layer := CanvasLayer.new()
	_scene.add_child(layer)
	var play := PLAY_SCENE.instantiate()
	layer.add_child(play)
	var menu := play.get_node("GameplayMenu")
	var hud := menu.get("hud") as PlayHud
	hud.visible = true
	hud.set_gm(true)
	UIManager.set_hints(CameraRig.play_hints(false))
	var toasts := TOASTS_SCENE.instantiate()
	_scene.add_child(toasts)
	toasts.show_toast("Map saved", ToastContainer.ToastType.SUCCESS, 30.0)
	await _settle()
	var bar := UIManager._input_hints as InputHints
	assert_gt(bar.lift(), 0.0, "the bar rests above the pebbles")
	var top := bar.top_edge()
	assert_lt(top, INF, "the bar shows")
	var column: Rect2 = toasts.toast_vbox.get_global_rect()
	assert_lte(column.end.y, top - ToastContainer.BAR_GAP_PX + SLACK_PX, "16 px clear of the bar")
	play.queue_free()
	await wait_process_frames(2)
	# The map editor's row, set after play has gone, stands at the bottom edge again.
	UIManager.set_hints([{"key": "F1", "action": "Help"}])
	assert_eq(bar.lift(), 0.0, "the bar is back at the bottom edge once play has gone")
