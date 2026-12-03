extends GutTest

## No drawer pane is wider than its pane, at the 1280x720 window's Auto canvas (1371x771):
## every Visuals pane and every authoring tool pane, Advanced foldouts open, ends on the edge
## the drawer's margin sets, the same edge as the rows pinned above or below the panes (the
## authoring map name). Round 1 of the 2026-10-10 UI fixes found the Sky pane 11 px past the
## edge its neighbours keep (its Look dropdown's longest preset widened everything), and the
## authoring panes 7 px short of the name field above them (a gutter kept for the scroll bar,
## which now lies over the content's margin instead).

const CANVAS := Vector2i(1371, 771)
const PLAY_SCENE := preload("res://scenes/states/playing/gameplay_menu.tscn")
## Layout rounding.
const SLACK_PX := 0.5
const SETTLE_S := 3.0

var _host: SubViewport
var _scene: Node
var _old_scene: Node


func before_each() -> void:
	_old_scene = get_tree().current_scene
	_scene = Node.new()
	_scene.name = "DrawerPaneWidthScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene
	_host = SubViewport.new()
	_host.size = CANVAS
	_host.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_scene.add_child(_host)


func after_each() -> void:
	get_tree().current_scene = _old_scene
	_scene.queue_free()


func test_every_visuals_pane_ends_on_the_drawer_edge() -> void:
	var play := PLAY_SCENE.instantiate()
	_host.add_child(play)
	var menu: Node = play.get_node("GameplayMenu")
	var drawer := menu.get("level_edit_panel") as LevelEditPanel
	drawer.initialize(LevelData.new())
	for id in LevelEditPanel.PANE_IDS:
		if id != drawer._rail.selected or not drawer.is_open:
			drawer._on_rail_item_pressed(id)
		var pane := drawer._stack.get_pane(id)
		_open_foldouts(pane)
		await _settle()
		_assert_inside("visuals %s" % id, pane, drawer.content_container)
		# The card is as tall as its pane (round 6: the Sun card cut its Advanced row by the
		# card's own pads): every visible control ends above the card's content edge, unless the
		# window caps the card and the pane scrolls.
		var room := minf(
			drawer.size.y - drawer.tab_top_margin * 2.0, drawer.size.y * drawer.max_height_fraction
		)
		if drawer._panel.size.y < room - 1.0:
			_assert_above("visuals %s" % id, pane, drawer.content_container)
	drawer.close()
	# The Events rise in their own card over the Events pebble (round 5): the pane fills the
	# card inside its pads, as the controller builds it on the first press.
	var hud := menu.get("hud") as PlayHud
	hud.show()  # As at a table: the HUD shows once a map is out.
	var card := hud.events_card
	if card.get_child_count() == 0:
		card.add_child(EventsPane.new())
	card.visible = true
	var events := card.get_child(0) as Control
	_open_foldouts(events)
	await _settle()
	var pads := card.get_theme_stylebox(&"panel")
	var edge := card.get_global_rect().end.x - pads.get_margin(SIDE_RIGHT)
	_assert_inside_edge("events", events, edge)


## One card at a time (ui-play-polish round 6): the World card covered the Events card's right
## edge when both were open. Opening the Visuals, the Events or the room closes the others.
func test_one_play_card_open_at_a_time() -> void:
	var play := PLAY_SCENE.instantiate()
	_host.add_child(play)
	var menu: Node = play.get_node("GameplayMenu")
	var drawer := menu.get("level_edit_panel") as LevelEditPanel
	drawer.initialize(LevelData.new())
	var hud := menu.get("hud") as PlayHud
	hud.show()
	var room: Node = menu.get("room_drawer")
	menu.call(&"_on_section_pressed", &"world")
	assert_eq(drawer.open_pane_id(), &"world", "the World card opens")
	await wait_until(func() -> bool: return not drawer._is_animating, 3.0)
	menu.call(&"_on_events_pressed")
	assert_true(hud.events_card.visible, "the Events card opens")
	assert_false(drawer.is_open, "opening the Events closed the World card")
	await wait_until(func() -> bool: return not drawer._is_animating, 3.0)
	menu.call(&"_on_section_pressed", &"weather")
	assert_eq(drawer.open_pane_id(), &"weather", "the Weather card opens")
	assert_false(hud.events_card.visible, "opening the Weather closed the Events card")
	await wait_until(func() -> bool: return not drawer._is_animating, 3.0)
	room.set(&"available", true)
	menu.call(&"_on_name_pressed")
	assert_true(bool(room.get(&"is_open")), "the room card opens")
	assert_false(drawer.is_open, "opening the room closed the Weather card")
	await wait_until(func() -> bool: return not bool(room.get(&"_is_animating")), 3.0)
	menu.call(&"_on_events_pressed")
	assert_false(bool(room.get(&"is_open")), "opening the Events closed the room card")
	assert_true(hud.events_card.visible, "the Events card opens over no other card")


## Exactly one pebble wears the open fill, the open card's (critic r3 P1; owner 2026-12-01: the open
## card's button carries the fill): Water then Events leaves Water at rest, by the Events pebble and
## by the Events section id alike.
func test_only_the_open_cards_pebble_reads_picked() -> void:
	var play := PLAY_SCENE.instantiate()
	_host.add_child(play)
	var menu: Node = play.get_node("GameplayMenu")
	var drawer := menu.get("level_edit_panel") as LevelEditPanel
	drawer.initialize(LevelData.new())
	var hud := menu.get("hud") as PlayHud
	hud.show()
	var water := hud.section_pebble(&"water")
	assert_not_null(water, "the Water section pebble")
	for route: StringName in [&"pebble", &"section"]:
		menu.call(&"_on_section_pressed", &"water")
		await wait_until(func() -> bool: return not drawer._is_animating, 3.0)
		await _settle()
		assert_eq(water.kind, Pebble.Kind.PICKED, "%s: Water picked while its card shows" % route)
		if route == &"pebble":
			menu.call(&"_on_events_pressed")
		else:
			menu.call(&"_on_section_pressed", LevelEditPanel.EVENTS_ID)
		await wait_until(func() -> bool: return not drawer._is_animating, 3.0)
		await _settle()
		assert_true(hud.events_card.visible, "%s: the Events card opens" % route)
		assert_eq(water.kind, Pebble.Kind.QUIET, "%s: Water at rest under the Events" % route)
		assert_eq(hud.events_pebble.kind, Pebble.Kind.PICKED, "%s: Events wear the fill" % route)
		menu.call(&"_on_events_pressed")
		assert_false(hud.events_card.visible, "%s: the Events card closes" % route)


## Keyboard focus never reflows the section row (critic r6 P3: Tab widened the focused pebble with
## its word and shifted the row about 80 px): the word stands in a chip under the pebble.
func test_section_focus_word_never_moves_the_row() -> void:
	var play := PLAY_SCENE.instantiate()
	_host.add_child(play)
	var menu: Node = play.get_node("GameplayMenu")
	var hud := menu.get("hud") as PlayHud
	hud.show()
	hud.set_time("Noon", true, "")
	await _settle()
	var weather := hud.section_pebble(&"weather")
	var sky := hud.section_pebble(&"sky")
	assert_not_null(weather, "the Weather section pebble")
	var before := [weather.global_position.x, sky.global_position.x, weather.size.x]
	weather.grab_focus()
	await _settle()
	assert_true(weather.has_focus(true), "keyboard focus")
	assert_eq([weather.global_position.x, sky.global_position.x, weather.size.x], before)
	assert_true(hud.focus_word.visible, "the word chip shows")
	var chip := hud.focus_word.get_global_rect()
	assert_gt(chip.position.y, weather.get_global_rect().end.y, "under the pebble")
	assert_almost_eq(chip.get_center().x, weather.get_global_rect().get_center().x, 1.0)
	weather.release_focus()
	await _settle()
	assert_false(hud.focus_word.visible, "gone with the focus")


## The Sky card with its foot showing, on a canvas with room for the whole card (critic r9 P2): the
## first change brings Revert look and Save look in, and the card grows by them, so every row keeps
## its height and the Advanced foldout stays on the card. Unfitted, the foot took its room from the
## pane, whose scroll cut Fog's Thin and Thick to a sliver and hid the foldout (Show values moved up
## about 50 px).
func test_the_look_foot_grows_a_card_with_room_and_keeps_every_row() -> void:
	# The 720p canvas's width, taller: the card with its foot (657 px since the title row moved to
	# the pinned TitleSlot, r5) fits the window's limit with room to spare.
	const TALL_CANVAS := Vector2i(1371, 900)
	_host.size = TALL_CANVAS
	var drawer: LevelEditPanel = await _open_sky()
	var pane := drawer._stack.get_pane(&"sky")
	var clean_height := drawer._panel.size.y
	drawer._mark_dirty()
	await _settle()
	assert_lt(drawer._fit_px, _room(drawer), "the canvas has room for the whole card")
	assert_almost_eq(drawer._panel.size.y, drawer._fit_px, SLACK_PX, "the card takes its whole fit")
	var grown := drawer._panel.size.y - clean_height
	assert_gte(grown + SLACK_PX, drawer._foot.size.y, "the card grows by the foot (%.1f)" % grown)
	_assert_above("sky with its foot", pane, drawer.content_container)
	_assert_sky_rows(drawer, pane)
	# Unscrolled, a squeezed pane runs on under the scroll's edge into Show values and the foot.
	var values_top := drawer.values_toggle.get_global_rect().position.y
	var pane_end := pane.get_global_rect().end.y
	assert_gte(values_top + SLACK_PX, pane_end, "the pane ends above its foot")


## The same card on the 720p canvas, where the card with its foot wants 14 px more than the
## window's limit (643 px of room against a 657 px fit, since the r5 TitleSlot): the card stops
## exactly at the limit and the pane's scroll takes the difference. Every row keeps its height, the
## scroll reaches
## the pane's last row, and Show values stays whole on the card under the scroll.
func test_the_look_foot_stops_at_the_window_and_the_pane_scrolls() -> void:
	var drawer: LevelEditPanel = await _open_sky()
	var pane := drawer._stack.get_pane(&"sky")
	drawer._mark_dirty()
	await _settle()
	var room := _room(drawer)
	assert_gt(drawer._fit_px, room, "the card with its foot wants more than the window has")
	assert_almost_eq(drawer._panel.size.y, room, SLACK_PX, "the card stops at the window's limit")
	_assert_sky_rows(drawer, pane)
	var scroll := drawer._stack.wrapper_of(&"sky")
	var overrun := pane.get_global_rect().end.y - scroll.get_global_rect().end.y
	assert_gt(overrun, 0.0, "the pane runs past its scroll (%.1f px)" % overrun)
	var bar := scroll.get_v_scroll_bar()
	var reach := bar.max_value - bar.page
	assert_gte(reach + SLACK_PX, overrun, "the scroll reaches the overrun (%.1f px)" % reach)
	scroll.scroll_vertical = int(ceilf(reach))
	await _settle()
	_assert_above("sky scrolled to its end", pane, scroll)
	var values := drawer.values_toggle.get_global_rect()
	var scroll_end := scroll.get_global_rect().end.y
	assert_gte(values.position.y + SLACK_PX, scroll_end, "Show values sits under the scroll")
	var card_end := drawer.content_container.get_global_rect().end.y
	assert_gte(card_end + SLACK_PX, values.end.y, "Show values stays whole on the card")


func test_every_authoring_pane_ends_on_the_card_content_edge() -> void:
	var layer := CanvasLayer.new()
	_host.add_child(layer)
	var panel := AuthoringPanel.new()
	panel.theme = AuthoringChrome.surface_theme()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(panel)
	for tool in ToolRegistry.tools(ToolDescriptor.AUTHORING):
		if tool.brush_mode == null:
			continue  # The Build hub: its three tabs' tools have the panes.
		var hub := ToolRegistry.hub_of(tool.id)
		if hub != panel._rail.selected or not panel.is_open:
			panel._on_rail_item_pressed(hub)
		panel.show_tool_pane(tool.id)
		var pane := panel.tool_pane(tool.id)
		_open_foldouts(pane)
		await _settle()
		_assert_inside("authoring %s" % tool.id, pane, panel.content_container)
		# The map's name left the card for the name pebble (UI mix card 4): every pane fills the
		# card's content width, so all of them end on one edge.
		assert_almost_eq(
			pane.get_global_rect().end.x,
			panel.content_container.get_global_rect().end.x,
			SLACK_PX,
			"authoring %s ends on the card's content edge" % tool.id
		)


## The pane fills the content column, and no visible control in it ends past the column.
func _assert_inside(what: String, pane: Control, column: Control) -> void:
	_assert_inside_edge(what, pane, column.get_global_rect().end.x)


## The pane ends on `edge`, and no visible control in it ends past it.
func _assert_inside_edge(what: String, pane: Control, edge: float) -> void:
	assert_almost_eq(pane.get_global_rect().end.x, edge, SLACK_PX, "%s fills the column" % what)
	var past := PackedStringArray()
	_walk(pane, edge + SLACK_PX, past)
	assert_eq(past.size(), 0, "%s stays inside x=%.1f: %s" % [what, edge, "; ".join(past)])


## No visible control in the pane ends below the column's bottom (the fitted card shows it all).
func _assert_above(what: String, pane: Control, column: Control) -> void:
	var bottom := column.get_global_rect().end.y + SLACK_PX
	var below := PackedStringArray()
	for node in pane.find_children("*", "Control", true, false):
		var control := node as Control
		if control.is_visible_in_tree() and control.get_global_rect().end.y > bottom:
			below.append("%s ends at %.1f" % [control.name, control.get_global_rect().end.y])
	var listed := "; ".join(below)
	assert_eq(below.size(), 0, "%s shows all of it above y=%.1f: %s" % [what, bottom, listed])


## Opens the Visuals drawer on its Sky pane on the host canvas, settled.
func _open_sky() -> LevelEditPanel:
	var play := PLAY_SCENE.instantiate()
	_host.add_child(play)
	var menu: Node = play.get_node("GameplayMenu")
	var drawer := menu.get("level_edit_panel") as LevelEditPanel
	drawer.initialize(LevelData.new())
	drawer._on_rail_item_pressed(&"sky")
	await _settle()
	return drawer


## The window's limit on the card's height, as `DrawerContainer._apply_panel_height` takes it.
func _room(drawer: DrawerContainer) -> float:
	var edge := maxf(drawer.size.y - drawer.tab_top_margin * 2.0, 0.0)
	return minf(edge, drawer.size.y * drawer.max_height_fraction)


## The foot shows, the Sky pane keeps its Advanced foldout, and every row keeps its full height.
func _assert_sky_rows(drawer: LevelEditPanel, pane: Control) -> void:
	assert_true(drawer._foot.is_visible_in_tree(), "the foot shows")
	var foldouts := pane.find_children("*", "Foldout", true, false)
	assert_eq(foldouts.size(), 1, "the Advanced foldout")
	for node in foldouts:
		assert_true((node as Control).is_visible_in_tree(), "Advanced stays on the card")
	for node in pane.find_children("*", "PropertyRow", true, false):
		var row := node as PropertyRow
		if row.is_visible_in_tree():
			var least := row.get_combined_minimum_size().y
			assert_gte(row.size.y + SLACK_PX, least, "%s keeps its height" % row.label)


func _walk(node: Node, edge: float, past: PackedStringArray) -> void:
	if node is Window:
		return
	if node is Control:
		var control := node as Control
		if not control.is_visible_in_tree():
			return
		var rect := control.get_global_rect()
		if rect.size.x > 0.0 and rect.end.x > edge:
			past.append("%s ends at %.1f" % [control.name, rect.end.x])
	for child in node.get_children():
		_walk(child, edge, past)


func _open_foldouts(pane: Control) -> void:
	for node in pane.find_children("*", "Foldout", true, false):
		(node as Foldout).expanded = true


func _settle() -> void:
	await wait_process_frames(2)
	for tween in get_tree().get_processed_tweens():
		tween.custom_step(SETTLE_S)
	await wait_process_frames(3)
