extends GutTest

## The map tools' rail of seven and its three hubs (docs/UI_TASTE.md "map building 3"): the
## registry's order, groups and keys, a tab routing to the tool it was a rail item of (so every
## brush mode, pane and id still answers), the keys that open a hub on its last tab and step
## through its tabs, the actions pill, and the layout at 1280x720 and 1920x1080.

const TEMP_PATH := "user://test_authoring_hubs.cfg"
## The 1280x720 window at Auto interface size: its canvas is 1371 x 771 virtual px.
const CANVAS_720P := Vector2(1371.0, 771.0)
const CANVAS_1080P := Vector2(1920.0, 1080.0)
const RAIL_ORDER: Array[StringName] = [
	&"biome", &"place", &"sculpt", &"paint", &"water", &"build", &"fire", &"light"
]

var _host: Control


func before_each() -> void:
	UiPreferences.settings_path = TEMP_PATH
	UiMotion.user_reduce = true
	_host = Control.new()
	_host.size = CANVAS_720P
	add_child_autofree(_host)


func after_each() -> void:
	UiMotion.user_reduce = false
	UiPreferences.settings_path = Paths.SETTINGS_PATH
	if FileAccess.file_exists(TEMP_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEMP_PATH))


func _panel() -> AuthoringPanel:
	var layer := CanvasLayer.new()
	_host.add_child(layer)
	var panel := AuthoringPanel.new()
	panel.theme = AuthoringChrome.surface_theme()
	layer.add_child(panel)
	# A canvas layer's children fill the test window, so the panel takes the host's size by hand.
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = _host.size
	return panel


## What the controller does with the panel's pick: marks the tool active, as _select_tool does.
func _follow(panel: AuthoringPanel) -> void:
	panel.tool_selected.connect(func(id: StringName) -> void: panel.set_active_tool(id))
	panel.water_shape_selected.connect(
		func(_shape: int) -> void: panel.set_active_tool(AuthoringPanel.TOOL_WATER)
	)


## A panel revealed and open (under Reduce motion, so the card is where it stays after a frame).
func _open_panel() -> AuthoringPanel:
	var panel := _panel()
	panel.reveal()
	await get_tree().create_timer(UiMotion.FADE_ONLY_S + 0.1).timeout
	panel.open()
	await get_tree().create_timer(UiMotion.FADE_ONLY_S + 0.1).timeout
	return panel


func _key(keycode: Key, ctrl: bool = false) -> InputEventKey:
	var press := InputEventKey.new()
	press.keycode = keycode
	press.pressed = true
	press.ctrl_pressed = ctrl
	return press


# -- The registry ---------------------------------------------------------------------------------


func test_the_rail_lists_seven_tools_in_order_and_each_hub_tab_has_its_tool() -> void:
	var ids: Array[StringName] = []
	for tool in ToolRegistry.rail_tools(ToolDescriptor.AUTHORING):
		ids.append(tool.id)
	assert_eq(ids, RAIL_ORDER, "Biome, Place, Sculpt, Paint, Water, Build, Fire, Light")
	var listed := ToolRegistry.rail_items(ToolDescriptor.AUTHORING)
	assert_eq(listed.size(), 8)
	for tab_tool: StringName in [
		ThinTool.ID, BridgeTool.ID, WallTool.ID, StructureTool.ID, VillageTool.ID, RoomsTool.ID
	]:
		var tool := ToolRegistry.find(tab_tool)
		assert_not_null(tool, "%s keeps its descriptor" % tab_tool)
		assert_false(tool.on_rail, "%s has no rail item" % tab_tool)
		assert_ne(tool.hub, &"", "%s is a tab of a hub" % tab_tool)
		assert_true(ids.has(tool.hub), "%s's hub is on the rail" % tab_tool)
		assert_eq(ToolRegistry.hub_of(tab_tool), tool.hub)
		assert_false(ToolRegistry.tab_for(tool.hub, tab_tool).is_empty(), "%s has a tab" % tab_tool)
	assert_eq(ToolRegistry.hub_of(WaterTool.ID), WaterTool.ID, "a rail tool is its own hub")


func test_the_hubs_hold_the_tabs_the_owner_asked_for() -> void:
	var labels := func(rail_id: StringName) -> Array:
		return ToolRegistry.find(rail_id).tabs.map(
			func(tab: Dictionary) -> String: return tab["label"]
		)
	assert_eq(labels.call(PlaceTool.ID), ["Add", "Thin / Clear"])
	assert_eq(labels.call(WaterTool.ID), ["River", "Pond", "Crossing"])
	assert_eq(labels.call(BuildTool.ID), ["Walls", "Buildings", "Villages", "Rooms"])
	# The Path tool is a tab of Paint; the first tab never repeats the title.
	assert_eq(labels.call(PaintTool.ID), ["Surface", "Path"])
	assert_eq(labels.call(SculptTool.ID), ["Terrain", "Cave"])
	for rail_id in [BiomeTool.ID, FireTool.ID]:
		assert_true(ToolRegistry.find(rail_id).tabs.is_empty(), "%s has no tabs" % rail_id)


func test_play_keeps_every_live_brush_as_its_own_tool() -> void:
	var play: Array[StringName] = []
	for tool in ToolRegistry.tools(ToolDescriptor.PLAY):
		play.append(tool.id)
	var ids: Array[StringName] = [
		BiomeTool.ID, ThinTool.ID, SculptTool.ID, PaintTool.ID, WaterTool.ID, BridgeTool.ID
	]
	for id: StringName in ids:
		assert_true(play.has(id), "%s is still a play brush" % id)
	assert_false(play.has(BuildTool.ID), "the Build hub is authoring's alone")
	assert_false(play.has(PlaceTool.ID))


func test_every_rail_tool_has_its_own_bare_key_that_nothing_else_owns() -> void:
	var seen: Dictionary = {}
	for tool in ToolRegistry.rail_tools(ToolDescriptor.AUTHORING):
		assert_ne(tool.shortcut, KEY_NONE, "%s has a key" % tool.id)
		assert_false(seen.has(tool.shortcut), "%s: the key is unique" % tool.id)
		seen[tool.shortcut] = tool.id
		assert_false(
			AuthoringChrome.TAKEN_LETTERS.has(tool.shortcut),
			"%s: not a camera or brush key" % tool.id
		)
		assert_true(tool.rail_tip().begins_with("%s (%s)" % [tool.label, tool.shortcut_label()]))
	# The final list, as the docs and the help overlay give it.
	var letters := ""
	for tool in ToolRegistry.rail_tools(ToolDescriptor.AUTHORING):
		letters += tool.shortcut_label()
	assert_eq(letters, "BPTKHUFL", "Biome, Place, Terrain, Kolour, H2O, bUild, Fire, Light")
	# Ctrl, Alt, Shift and Meta never trigger a tool.
	var biome := ToolRegistry.find(BiomeTool.ID)
	assert_true(biome.matches_shortcut(_key(KEY_B)))
	assert_false(biome.matches_shortcut(_key(KEY_B, true)), "Ctrl+B")
	var alt := _key(KEY_B)
	alt.alt_pressed = true
	assert_false(biome.matches_shortcut(alt), "Alt+B")


func test_no_rail_key_is_an_action_or_a_projects_input_event() -> void:
	for action in InputMap.get_actions():
		if String(action).begins_with("ui_filedialog"):
			continue  # A file dialog's own keys, never reached from the board.
		for event in InputMap.action_get_events(action):
			var key := event as InputEventKey
			if key == null:
				continue
			# Engine defaults (ui_*) are Ctrl or Command chords: only a bare key could clash.
			if key.ctrl_pressed or key.alt_pressed or key.shift_pressed or key.meta_pressed:
				continue
			if key.command_or_control_autoremap:
				continue
			for tool in ToolRegistry.rail_tools(ToolDescriptor.AUTHORING):
				assert_ne(
					[key.keycode, key.physical_keycode].has(tool.shortcut),
					true,
					"%s: %s is the input map's %s" % [tool.id, tool.shortcut_label(), action]
				)


func test_the_help_names_each_tab_under_its_hub_and_each_rail_tool_with_its_key() -> void:
	var names: Array = []
	for row in ToolRegistry.help_rows(ToolDescriptor.AUTHORING):
		names.append(row[0])
	# The row says the letter, as the rail's tooltip does.
	for expect in ["Place (P)", "Place: Thin / Clear", "Water (H)", "Water: Crossing", "Build (U)"]:
		assert_true(names.has(expect), expect)
	assert_true(names.has("Build: Walls"), "Wall's help row is named under its hub")
	assert_true(names.has("Build: Villages"))
	assert_true(names.has("Biome (B)") and names.has("Sculpt (T)"))
	assert_true(names.has("Fire (F)") and names.has("Paint (K)"))


func test_the_rail_corner_shows_the_letter_only_and_the_welcome_card_names_the_letters() -> void:
	var panel := _panel()
	var item := ToolRegistry.find(WaterTool.ID).rail_item(true)
	assert_eq(item["key"], "H")
	assert_false(item.has("digit"), "the letters are the only keys (owner, 2026-11-16)")
	assert_eq(AuthoringWelcome.keys_line(), "Keys B P T K H U F L pick a tool; F1 lists all.")
	# The key is a KeyChip inside the disc's cell, beside the disc (the UI mix's rail).
	var key := panel._rail.item_key_chip(WaterTool.ID)
	assert_not_null(key)
	assert_eq(key.text, "H")
	assert_null(panel._rail._buttons[WaterTool.ID].get_node_or_null("ItemDigit"), "no digit corner")


# -- Tabs route to the tool they were -----------------------------------------------------


func test_selecting_a_tab_leaves_only_that_tab_pressed() -> void:
	# select() must unpress the others: two tabs drawn pressed is a defect.
	var strip := SegmentedTabs.new()
	add_child_autofree(strip)
	strip.add_tab(&"a", "A")
	strip.add_tab(&"b", "B")
	strip.add_tab(&"c", "C")
	strip.select(&"c")
	assert_false(strip.tab(&"a").button_pressed, "the first tab let go")
	assert_false(strip.tab(&"b").button_pressed)
	assert_true(strip.tab(&"c").button_pressed)


func test_a_rail_press_on_a_hub_opens_its_first_tab_and_picks_that_tool() -> void:
	var panel := _panel()
	var asked: Array[StringName] = []
	panel.tool_selected.connect(func(id: StringName) -> void: asked.append(id))
	panel._on_rail_item_pressed(BuildTool.ID)
	assert_eq(asked, [WallTool.ID] as Array[StringName], "Build opens on Walls")
	assert_eq(panel._stack.current, WallTool.ID, "with the Wall tool's own pane")
	assert_eq(panel.current_tab(BuildTool.ID), WallTool.ID)
	assert_true(panel.hub_tabs(BuildTool.ID).visible, "the tabs show")
	assert_false(panel.hub_tabs(WaterTool.ID).visible, "and only Build's")


func test_each_tab_shows_its_old_pane_and_picks_its_old_tool() -> void:
	var panel := _panel()
	var asked: Array = []
	panel.tool_selected.connect(func(id: StringName) -> void: asked.append(id))
	panel.water_shape_selected.connect(func(shape: int) -> void: asked.append(shape))
	panel._on_rail_item_pressed(PlaceTool.ID)
	panel.hub_tabs(PlaceTool.ID).tab(ThinTool.ID).button_pressed = true
	assert_eq(panel._stack.current, ThinTool.ID, "Thin / Clear's own pane")
	for tab: StringName in [StructureTool.ID, VillageTool.ID, RoomsTool.ID, WallTool.ID]:
		panel._on_rail_item_pressed(BuildTool.ID)
		panel.hub_tabs(BuildTool.ID).tab(tab).button_pressed = true
		assert_eq(panel._stack.current, tab, "%s shows its pane" % tab)
		assert_eq(asked.back(), tab, "and picks it")
	panel._on_rail_item_pressed(WaterTool.ID)
	panel.hub_tabs(WaterTool.ID).tab(&"pond").button_pressed = true
	assert_eq(asked.back(), WaterBrush.Shape.POND, "Pond sets the Water brush's shape")
	assert_eq(panel._stack.current, WaterTool.ID)
	panel.hub_tabs(WaterTool.ID).tab(BridgeTool.ID).button_pressed = true
	assert_eq(asked.back(), BridgeTool.ID, "Crossing is the Bridge tool")
	assert_eq(panel._stack.current, BridgeTool.ID, "with its own tiles")
	panel.hub_tabs(WaterTool.ID).tab(&"river").button_pressed = true
	assert_eq(asked.back(), WaterBrush.Shape.RIVER)
	assert_eq(asked.slice(0, 2), [PlaceTool.ID, ThinTool.ID], "Place first, then its erase mode")


## The leads a pane shows: its header's summary and any "...Hint" caption that is a direct child
## (not the depth line under Water's tiles, which says what the pick means, not what to do).
func _leads(pane: Control) -> Array[String]:
	var leads: Array[String] = []
	for child in pane.get_children():
		if (
			child is MenuHeader
			and (child as MenuHeader).is_visible_in_tree()
			and ((child as MenuHeader).caption_label.visible)
		):
			leads.append((child as MenuHeader).caption_label.text)
		elif (
			child is Label
			and String(child.name).ends_with("Hint")
			and not String(child.name).ends_with("DepthHint")
			and (child as Label).visible
		):
			leads.append((child as Label).text)
	return leads


func test_every_hub_tab_shows_exactly_one_lead() -> void:
	var panel := _panel()
	panel._on_rail_item_pressed(PlaceTool.ID)
	var shown: Array = [[PlaceTool.ID, PlaceTool.ID]]
	for tab: Array in [
		[PlaceTool.ID, ThinTool.ID],
		[SculptTool.ID, CaveTool.ID],
		[WaterTool.ID, &"river"],
		[WaterTool.ID, &"pond"],
		[WaterTool.ID, BridgeTool.ID],
		[BuildTool.ID, WallTool.ID],
		[BuildTool.ID, StructureTool.ID],
		[BuildTool.ID, VillageTool.ID],
	]:
		shown.append(tab)
	for entry: Array in shown:
		var rail: StringName = entry[0]
		var tab: StringName = entry[1]
		panel._on_rail_item_pressed(rail)
		if tab != PlaceTool.ID:
			panel.hub_tabs(rail).tab(tab).button_pressed = true
		var leads := _leads(panel._stack.get_pane(panel._stack.current))
		var pane: Control = panel._stack.get_pane(panel._stack.current)
		if tab in [PlaceTool.ID, &"river", &"pond"]:
			# Paint's order (ui-mix-build r5, Water r5b): choices, sliders, then More at the foot, the
			# lead in it.
			assert_eq(leads.size(), 0, "%s / %s: no lead above the choices" % [rail, tab])
			var last: Control = null
			for child in pane.get_children():
				if child is Control and (child as Control).visible:
					last = child
			assert_true(
				String(last.name).ends_with("HintMore"), "%s / %s: More at the foot" % entry
			)
			assert_not_null(
				last.find_child("*Hint", true, false), "%s / %s: the lead in More" % entry
			)
			continue
		assert_eq(leads.size(), 1, "%s / %s shows one lead, not %s" % [rail, tab, leads])
		var first_label := ""
		var headed := false  # the lead is the header's summary (Buildings, Villages)
		for child in pane.get_children():
			if child is MenuHeader:
				headed = (child as MenuHeader).caption_label.visible
			elif child is Control and (child as Control).visible:
				first_label = "Label" if child is Label else "other"
				break
		if not headed:
			assert_eq(first_label, "Label", "%s / %s: the lead comes first" % [rail, tab])
	# With no water the Crossing tab's lead is the line saying so, above its More and picker.
	panel.bridge_pane.set_has_water(false)
	var bridge: Control = panel._stack.get_pane(BridgeTool.ID)
	var first: Node = null
	for child in bridge.get_children():
		if child is Control and (child as Control).visible and not child is MenuHeader:
			first = child
			break
	assert_eq(String(first.name), "BridgeWaterHint", "the no-water line leads the Crossing tab")
	for tile in panel.bridge_pane.kind_field.tiles.get_children():
		if tile is Button:
			assert_true((tile as Button).disabled, "a crossing tile waits while there is no water")
	panel.bridge_pane.set_has_water(true)
	for tile in panel.bridge_pane.kind_field.tiles.get_children():
		if tile is Button:
			assert_false((tile as Button).disabled, "and is live once there is")


func test_a_hub_reopens_on_the_tab_it_last_showed() -> void:
	var panel := _panel()
	_follow(panel)
	panel._on_rail_item_pressed(BuildTool.ID)
	panel.hub_tabs(BuildTool.ID).tab(VillageTool.ID).button_pressed = true
	panel._rail.select(&"")
	panel._on_rail_item_pressed(BiomeTool.ID)
	assert_false(panel.hub_tabs(BuildTool.ID).visible, "a tool without tabs shows none")
	panel._on_rail_item_pressed(BuildTool.ID)
	assert_eq(panel._stack.current, VillageTool.ID, "back on Villages")
	assert_eq(panel.get_active_tool(), VillageTool.ID)


func test_the_rail_chip_is_the_hubs_while_a_tab_s_tool_is_out() -> void:
	var panel := _panel()
	panel.set_active_tool(BridgeTool.ID)
	assert_true(panel._rail._buttons[WaterTool.ID].active, "Water holds the Bridge tool")
	assert_eq(panel.get_active_tool(), BridgeTool.ID, "the controller still hears the real id")
	panel.set_active_tool(WallTool.ID)
	assert_false(panel._rail._buttons[WaterTool.ID].active, "Water let go")
	assert_true(panel._rail._buttons[BuildTool.ID].active)
	assert_eq(panel.current_tab(BuildTool.ID), WallTool.ID)


func test_a_pane_button_that_asks_for_walls_changes_the_tab_and_never_closes_the_card() -> void:
	var panel := await _open_panel()
	_follow(panel)
	panel._on_rail_item_pressed(BuildTool.ID)
	panel.hub_tabs(BuildTool.ID).tab(VillageTool.ID).button_pressed = true
	assert_eq(panel._rail.selected, BuildTool.ID)
	panel.request_tool(WallTool.ID)
	assert_true(panel.is_open, "the card stays")
	assert_eq(panel._stack.current, WallTool.ID, "and goes to Walls")
	assert_eq(panel.current_tab(BuildTool.ID), WallTool.ID)


func test_a_disabled_tab_says_why_and_a_hub_skips_it() -> void:
	var panel := _panel()
	_follow(panel)
	panel.set_tool_available(BridgeTool.ID, false)
	var tab := panel.hub_tabs(WaterTool.ID).tab(BridgeTool.ID)
	assert_true(tab.disabled)
	assert_eq(tab.tooltip_text, BridgeTool.UNAVAILABLE_TOOLTIP)
	panel.set_tool_available(BridgeTool.ID, true)
	assert_false(tab.disabled)
	panel.set_tool_available(WallTool.ID, false)
	panel._on_rail_item_pressed(BuildTool.ID)
	assert_eq(panel._stack.current, StructureTool.ID, "Build opens on the first tab that works")


# -- Keys ---------------------------------------------------------------------------------


func test_a_key_opens_the_hubs_last_tab_and_pressed_again_steps_through_the_tabs() -> void:
	var panel := _panel()
	_follow(panel)
	panel.pick_rail_tool(BuildTool.ID)
	assert_eq(panel.get_active_tool(), WallTool.ID, "the first press: the last tab (Walls)")
	panel.pick_rail_tool(BuildTool.ID)
	assert_eq(panel.get_active_tool(), StructureTool.ID, "again: Buildings")
	panel.pick_rail_tool(BuildTool.ID)
	assert_eq(panel.get_active_tool(), VillageTool.ID, "again: Villages")
	panel.pick_rail_tool(BuildTool.ID)
	assert_eq(panel.get_active_tool(), RoomsTool.ID, "again: Rooms")
	panel.pick_rail_tool(BuildTool.ID)
	assert_eq(panel.get_active_tool(), WallTool.ID, "and round to Walls")
	panel.pick_rail_tool(WaterTool.ID)
	assert_eq(panel.get_active_tool(), WaterTool.ID, "River")
	assert_eq(panel.current_tab(WaterTool.ID), &"river")
	panel.pick_rail_tool(WaterTool.ID)
	assert_eq(panel.current_tab(WaterTool.ID), &"pond", "again: Pond")
	panel.pick_rail_tool(WaterTool.ID)
	assert_eq(panel.get_active_tool(), BridgeTool.ID, "again: Crossing")
	panel.pick_rail_tool(BuildTool.ID)
	assert_eq(panel.get_active_tool(), WallTool.ID, "another hub opens on its last tab, no step")
	panel.pick_rail_tool(PlaceTool.ID)
	panel.pick_rail_tool(PlaceTool.ID)
	assert_eq(panel.get_active_tool(), ThinTool.ID, "P twice is the erase mode")


func test_a_plain_tool_s_key_shows_its_pane_and_the_controller_hears_it() -> void:
	var panel := _panel()
	var asked: Array[StringName] = []
	panel.tool_selected.connect(func(id: StringName) -> void: asked.append(id))
	panel.pick_rail_tool(SculptTool.ID)
	assert_eq(asked, [SculptTool.ID] as Array[StringName])
	assert_eq(panel._stack.current, SculptTool.ID)
	panel.pick_rail_tool(FireTool.ID)
	assert_eq(asked.back(), FireTool.ID)


func test_the_water_tabs_follow_a_shape_switched_by_tab_on_the_board() -> void:
	var panel := _panel()
	panel.pick_rail_tool(WaterTool.ID)
	panel.select_water_shape(WaterBrush.Shape.POND)
	assert_eq(panel.current_tab(WaterTool.ID), &"pond")
	panel.select_water_shape(WaterBrush.Shape.RIVER)
	assert_eq(panel.current_tab(WaterTool.ID), &"river")


# -- The actions pill ---------------------------------------------------------------------


func test_the_pill_buttons_emit_the_same_signals_and_hold_the_same_states() -> void:
	var panel := _panel()
	var pill := panel.actions()
	watch_signals(panel)
	for pair: Array in [
		[AuthoringChrome.ACTION_UNDO, "undo_pressed"],
		[AuthoringChrome.ACTION_REDO, "redo_pressed"],
		[AuthoringChrome.ACTION_SAVE, "save_pressed"],
		[AuthoringChrome.ACTION_LEAVE, "leave_pressed"],
	]:
		var button := pill.button(pair[0])
		assert_not_null(button, "%s is in the pill" % pair[0])
		button.disabled = false
		button.pressed.emit()
		assert_signal_emitted(panel, pair[1], "%s says %s" % [pair[0], pair[1]])
	assert_true(pill.button(AuthoringChrome.ACTION_UNDO).disabled == false)
	panel.set_history_state(false, false)
	assert_true(
		pill.button(AuthoringChrome.ACTION_UNDO).disabled, "Undo is off with nothing to undo"
	)
	panel.set_dirty(true)
	var save := pill.button(AuthoringChrome.ACTION_SAVE) as Pebble
	assert_eq(save.kind, Pebble.Kind.PRIMARY, "the dirty map's Save is the sunflower pebble")
	assert_true(save.words.ends_with(AuthoringChrome.UNSAVED_WORD), "and says Unsaved")
	for id: StringName in [AuthoringChrome.ACTION_UNDO, AuthoringChrome.ACTION_SAVE]:
		assert_ne(pill.button(id).focus_mode, Control.FOCUS_NONE, "%s takes focus" % id)


func test_a_digit_picks_no_tool_in_authoring() -> void:
	# The letters pick tools; the digits stay the play state's F3 toggles.
	assert_eq(ToolRegistry.rail_tools(ToolDescriptor.AUTHORING).size(), 8)
	for i in 8:
		for context in [ToolDescriptor.AUTHORING, ToolDescriptor.PLAY]:
			assert_null(ToolRegistry.for_shortcut(_key(KEY_1 + i), context), "digit %d" % (i + 1))


func test_leave_is_set_apart_from_save_by_a_gap() -> void:
	var panel := await _open_panel()
	var pill := panel.actions()
	var save := pill.button(AuthoringChrome.ACTION_SAVE)
	var leave := pill.button(AuthoringChrome.ACTION_LEAVE)
	var step := leave.get_global_rect().position.x - save.get_global_rect().end.x
	var redo := pill.button(AuthoringChrome.ACTION_REDO)
	var plain := save.get_global_rect().position.x - redo.get_global_rect().end.x
	assert_gte(step, AuthoringActions.LEAVE_GAP, "a wide step, not a neighbor, before Leave")
	assert_gt(step, plain + 1.0, "wider than the step between the other pebbles")
	assert_not_null(pill.find_child("LeaveGap", true, false), "the step is its own spacer")
	assert_eq((leave as Pebble).words, "Leave", "the word Leave")


## Leave on an Unsaved map asks first (save and leave, discard, or cancel) and stays in the map
## until the author answers; a saved map leaves at once.
func test_leave_on_an_unsaved_map_asks_first() -> void:
	var panel := await _open_panel()
	var ctrl := AuthoringController.new()
	add_child_autofree(ctrl)
	ctrl.panel = panel
	ctrl.saving = autofree(AuthoringSaving.new())
	ctrl._is_open = true
	ctrl.session.mark_edited()
	watch_signals(ctrl)
	ctrl.request_leave()
	assert_not_null(ctrl._leave_prompt, "an unsaved map asks before it leaves")
	assert_signal_not_emitted(ctrl, "exit_requested")
	assert_true(panel._leave_pending, "the panel shows the leave is pending")
	(ctrl._leave_prompt as ConfirmationDialogUI)._on_cancel_pressed()
	await wait_seconds(0.4)
	assert_false(panel._leave_pending, "Cancel keeps the author in the map")
	assert_signal_not_emitted(ctrl, "exit_requested")


# -- Layout -------------------------------------------------------------------------------


func _layout_rects(panel: AuthoringPanel) -> Dictionary:
	return {
		"rail": panel._rail_panel.get_global_rect(),
		"card": panel._panel.get_global_rect(),
		"pill": panel.actions().get_global_rect(),
	}


func _assert_layout(canvas: Vector2) -> void:
	_host.size = canvas
	var panel := await _open_panel()
	panel.show_tool_pane(AuthoringPanel.TOOL_BIOME)
	for i in 4:
		await get_tree().process_frame
	var rects := _layout_rects(panel)
	var rail: Rect2 = rects["rail"]
	var card: Rect2 = rects["card"]
	var pill: Rect2 = rects["pill"]
	assert_almost_eq(card.position.x - rail.end.x, DrawerContainer.FLOAT_GAP, 0.6, "a 12 px gap")
	assert_almost_eq(rail.position.x, DrawerContainer.FLOAT_MARGIN, 0.6, "the rail floats in")
	assert_false(rail.intersects(card), "rail and card do not touch")
	assert_false(pill.intersects(card), "the pill does not overlap the card")
	assert_false(pill.intersects(rail), "or the rail")
	var clear := pill.position.x - card.end.x
	assert_gte(clear, DrawerContainer.FLOAT_GAP - 0.6, "it stands clear of the card")
	assert_lte(card.end.y, canvas.y, "the card is in the window")
	assert_lte(rail.end.y, canvas.y, "and so is the rail")
	assert_gt(pill.end.x, 0.0)
	assert_lt(pill.end.x, canvas.x, "the pill is in the window")


func test_the_rail_card_and_pill_do_not_overlap_at_720p() -> void:
	await _assert_layout(CANVAS_720P)


func test_the_rail_card_and_pill_do_not_overlap_at_1080p() -> void:
	await _assert_layout(CANVAS_1080P)


func test_the_pebbles_stand_in_the_top_right_corner_with_the_card_shut_or_open() -> void:
	_host.size = CANVAS_720P
	var panel := _panel()
	panel.reveal()
	await get_tree().create_timer(UiMotion.FADE_ONLY_S + 0.1).timeout
	var corner := Vector2(CANVAS_720P.x - AuthoringChrome.EDGE, AuthoringChrome.EDGE)
	var row := panel.actions().get_global_rect()
	assert_almost_eq(row.end.x, corner.x, 0.6, "shut: EDGE in from the right")
	assert_almost_eq(row.position.y, corner.y, 0.6, "and from the top")
	panel.open()
	await get_tree().create_timer(UiMotion.FADE_ONLY_S + 0.1).timeout
	row = panel.actions().get_global_rect()
	assert_almost_eq(row.end.x, corner.x, 0.6, "open: the same corner")
	assert_false(row.intersects(panel._panel.get_global_rect()), "clear of the card")
	var free := DrawerContainer.free_span(_host.get_viewport())
	var card_end := panel._panel.get_global_rect().end.x
	assert_gte(free.x, card_end, "the board's free span starts past the card")


## The camera compass (both closed disc and open PlayCard) stands SHELF_GAP under the action
## pebbles, right-aligned to their edge, AuthoringWelcome stands under the compass flush with
## AuthoringChrome.EDGE, and the bottom-right Measure/Settings pebbles stand clear of every
## corner widget and the open tool card at 1280x720 and 1920x1080 across Auto, 100 and 150.
func test_the_compass_and_welcome_card_stand_under_the_pebbles_at_every_size() -> void:
	for window: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		for choice: int in [InterfaceSize.AUTO, 100, 150]:
			var factor := InterfaceSize.factor_for(choice, window)
			await _assert_corner_clear(InterfaceSize.canvas_units(window, factor), choice)


func _assert_corner_clear(canvas: Vector2, choice: int) -> void:
	for child in _host.get_children():
		child.free()
	_host.size = canvas
	var panel := await _open_panel()
	var compass := CameraCompass.new()
	_host.add_child(compass)
	var welcome := AuthoringWelcome.new()
	welcome.theme = AuthoringChrome.surface_theme()
	_host.add_child(welcome)
	await get_tree().process_frame
	compass.on_drawers_moved()
	assert_true(welcome.show_for(false), "the welcome card shows")
	for card_open: bool in [false, true]:
		if card_open:
			compass.toggle_card()
		for i in 3:
			await get_tree().process_frame
		var state := "open" if card_open else "closed"
		var at := "%s at %d (%s)" % [canvas, choice, state]
		var disc := (CameraCompass.FOLD_RADIUS + 4.0) * 2.0
		if not card_open:
			assert_eq(compass.size, Vector2(disc, disc), "resting disc, %s" % at)
		else:
			assert_true(compass.is_card_open(), "PlayCard open, %s" % at)
			assert_eq(compass.size.x, CameraCompass.FOLD_WIDTH, "card width, %s" % at)
		var rects: Dictionary = {}
		for item in AuthoringChrome.ACTION_ITEMS:
			rects[item["id"]] = panel.actions().button(StringName(item["id"])).get_global_rect()
		var row := panel.actions().get_global_rect()
		rects["compass"] = Rect2(compass.target, compass.size)  # where its slide ends
		rects["welcome"] = welcome.get_global_rect()
		rects["measure"] = panel.measure_pebble().get_global_rect()
		rects["settings"] = panel.settings_pebble().get_global_rect()
		rects["card"] = panel._panel.get_global_rect()
		rects["name"] = panel.name_pebble().get_global_rect()
		var names := rects.keys()
		for i in names.size():
			var rect: Rect2 = rects[names[i]]
			assert_true(
				Rect2(Vector2.ZERO, canvas).encloses(rect), "%s in the window, %s" % [names[i], at]
			)
			for j in range(i + 1, names.size()):
				var other: Rect2 = rects[names[j]]
				assert_false(
					rect.intersects(other), "%s clear of %s, %s" % [names[i], names[j], at]
				)
		var dial: Rect2 = rects["compass"]
		assert_almost_eq(
			dial.end.x, row.end.x, 0.6, "the compass right-aligned to the pebbles, %s" % at
		)
		assert_almost_eq(
			dial.position.y - row.end.y, CameraCompass.SHELF_GAP, 0.6, "8 px under them, %s" % at
		)
		var wel: Rect2 = rects["welcome"]
		assert_gte(wel.position.y, dial.end.y, "the card under the compass, %s" % at)
		assert_almost_eq(
			wel.end.x, row.end.x, 0.6, "welcome flush with AuthoringChrome.EDGE, %s" % at
		)
		var util_end := panel.utilities().get_global_rect().end
		assert_almost_eq(
			util_end.x, canvas.x - AuthoringChrome.EDGE, 0.6, "utilities right edge, %s" % at
		)
		assert_almost_eq(
			util_end.y, canvas.y - AuthoringChrome.EDGE, 0.6, "utilities bottom edge, %s" % at
		)


## InputHints rests above Authoring's bottom-right utility pebbles with zero overlap against the
## open AuthoringPanel card, AuthoringActions, CameraCompass (closed & open), AuthoringWelcome,
## and utility pebbles across 1280x720 and 1920x1080 at 100% and 150% UI scale.
func test_authoring_input_hints_clear_of_utilities_and_chrome_at_every_size() -> void:
	var hints_scene: PackedScene = load("res://scenes/ui/input_hints.tscn")
	for window: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		for choice: int in [100, 150]:
			var factor := InterfaceSize.factor_for(choice, window)
			var canvas := InterfaceSize.canvas_units(window, factor)
			var vp := SubViewport.new()
			vp.size = Vector2i(canvas)
			vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
			add_child(vp)
			var panel := AuthoringPanel.new()
			panel.theme = AuthoringChrome.surface_theme()
			panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
			panel.size = canvas
			vp.add_child(panel)
			panel.reveal()
			panel.open()
			var compass := CameraCompass.new()
			vp.add_child(compass)
			var welcome := AuthoringWelcome.new()
			welcome.theme = AuthoringChrome.surface_theme()
			vp.add_child(welcome)
			var hints := hints_scene.instantiate() as InputHints
			vp.add_child(hints)
			hints.set_hints(CameraRig.play_hints(false))
			for _i in 4:
				await get_tree().process_frame
			compass.on_drawers_moved()
			welcome.show_for(false)
			compass.toggle_card()
			for _i in 4:
				await get_tree().process_frame
			for tween in get_tree().get_processed_tweens():
				tween.custom_step(3.0)
			for _i in 3:
				await get_tree().process_frame
			var backdrop := hints.get_node("%BackdropPanel") as Control
			var bar := (
				backdrop.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, backdrop.size)
			)
			var node: Node = backdrop
			while node is Control:
				var c := node as Control
				if c.offset_transform_enabled:
					bar.position += c.offset_transform_position
				node = node.get_parent()
			var at := "%s at %d%%" % [canvas, choice]
			assert_true(Rect2(Vector2.ZERO, canvas).encloses(bar), "hints in canvas, %s" % at)
			for obstacle: Array in [
				["card", panel._panel.get_global_rect()],
				["rail", panel._rail_panel.get_global_rect()],
				["actions", panel.actions().get_global_rect()],
				["compass", Rect2(compass.target, compass.size)],
				["welcome", welcome.get_global_rect()],
				["utilities", panel.utilities().get_global_rect()],
			]:
				assert_false(
					bar.intersects(obstacle[1]), "hints clear of %s, %s" % [obstacle[0], at]
				)
			vp.free()


## A card must show at Interface 150 at 720 (pressing Paint while Paint is open closes the card,
## the rail's toggle). At 1280x720 and 1920x1080, Interface Auto, 100, 125 and 150, the Paint,
## Place and Water cards show, tall enough for their choices, inside the window and clear of the
## rail, the action pebbles and the compass, and the board's free span (where the hint chip
## centers) starts past them.
func test_the_card_shows_at_every_interface_size() -> void:
	for window: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		for choice: int in [InterfaceSize.AUTO, 100, 125, 150]:
			var factor := InterfaceSize.factor_for(choice, window)
			var canvas := InterfaceSize.canvas_units(window, factor)
			for child in _host.get_children():
				child.free()
			_host.size = canvas
			var panel := await _open_panel()
			var compass := CameraCompass.new()
			_host.add_child(compass)
			await get_tree().process_frame
			compass.on_drawers_moved()
			for id: StringName in [&"paint", &"place", &"water"]:
				panel.show_tool_pane(id)
				for i in 4:
					await get_tree().process_frame
				var at := "%s at %s %d" % [id, canvas, choice]
				var card := panel._panel.get_global_rect()
				gut.p("card, %s: %.0f px tall" % [at, card.size.y])
				assert_true(panel._panel.is_visible_in_tree() and panel.is_open, "open, %s" % at)
				assert_gt(card.size.y, 200.0, "tall enough for its choices, %s" % at)
				assert_true(Rect2(Vector2.ZERO, canvas).encloses(card), "in the window, %s" % at)
				for other: Rect2 in [
					panel._rail_panel.get_global_rect(),
					panel.actions().get_global_rect(),
					Rect2(compass.target, compass.size)
				]:
					assert_false(card.intersects(other), "clear of %s, %s" % [other, at])
				var free := DrawerContainer.free_span(_host.get_viewport())
				assert_gte(free.x, card.end.x, "the hint chip's span starts past the card, %s" % at)


## A rail word must not stand right of its disc (the drawer fills its rail before the rail enters
## the tree), and Redo must not seem covered by Save. At 1280x720 and 1920x1080 and the Interface
## sizes Auto, 100 and 150, with Save saved and unsaved: each word is centered under its disc
## within 1 px and inside the rail, and no action pebble overlaps another or is narrower than its
## words and padding.
func test_the_rail_words_and_action_pebbles_fit_at_every_size() -> void:
	for window: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		for choice: int in [InterfaceSize.AUTO, 100, 150]:
			var factor := InterfaceSize.factor_for(choice, window)
			var canvas := InterfaceSize.canvas_units(window, factor)
			for child in _host.get_children():
				child.free()
			_host.size = canvas
			var panel := await _open_panel()
			var at := "%s at %d" % [canvas, choice]
			_assert_words_under_discs(panel._rail, at)
			for dirty: bool in [false, true]:
				panel.set_dirty(dirty)
				for i in 3:
					await get_tree().process_frame
				_assert_pebbles_fit(panel.actions(), "%s, unsaved %s" % [at, dirty])


## The action pebbles lie on the map (a hollow Redo's words and rim are lost on a dark tree, and
## it reads "Red"): Undo and Redo, off, are the desk's parchment plate, their words 4.5:1 and
## more on it.
func test_the_off_undo_and_redo_lie_on_a_parchment_plate() -> void:
	var panel := await _open_panel()
	for id: StringName in [AuthoringChrome.ACTION_UNDO, AuthoringChrome.ACTION_REDO]:
		var pebble := panel.actions().button(id) as Pebble
		assert_true(pebble.disabled, "%s is off with nothing to do" % id)
		assert_true(pebble.on_desk and pebble._on_plate(), "%s takes the desk's plate" % id)
		var plate := pebble.get_theme_stylebox(&"disabled") as StyleBoxFlat
		assert_true(plate.draw_center, "%s: a filled plate, not the hollow form" % id)
		var words := pebble.get_theme_color(&"font_color", &"PebbleWordsOffDesk")
		var ratio := MapPlaceholder.contrast(words, plate.bg_color)
		gut.p("%s: off words %.2f:1 on the plate" % [id, ratio])
		assert_gte(ratio, 4.5, "%s: its words on the plate" % id)


## A first edit that widened Save would push Undo 81 px left at 720. Save keeps the unsaved
## width from the start, so the row never moves, and the off plate is a step deeper than a live
## pebble with its words still 4.5:1 and clearly softer than live words.
func test_save_keeps_its_width_and_off_reads_quieter() -> void:
	var panel := await _open_panel()
	var undo := panel.actions().button(AuthoringChrome.ACTION_UNDO) as Pebble
	var save := panel.actions().button(AuthoringChrome.ACTION_SAVE) as Pebble
	var before := [undo.get_global_rect(), save.get_global_rect()]
	panel.set_dirty(true)
	for i in 3:
		await get_tree().process_frame
	assert_almost_eq(undo.get_global_rect().position.x, (before[0] as Rect2).position.x, 0.5)
	assert_almost_eq(save.get_global_rect().size.x, (before[1] as Rect2).size.x, 0.5)
	assert_false(save.is_cut(), "Save . Unsaved whole")
	var live := save.get_theme_stylebox(&"normal", &"Pebble") as StyleBoxFlat
	var off := undo.get_theme_stylebox(&"disabled") as StyleBoxFlat
	assert_ne(off.bg_color, live.bg_color, "the off plate is not a live pebble's fill")
	assert_eq(off.shadow_size, 0, "and has no contact shadow")
	var ink := undo.get_theme_color(&"font_color", &"PebbleWords")
	var soft := undo.get_theme_color(&"font_color", &"PebbleWordsOffDesk")
	var live_ratio := MapPlaceholder.contrast(ink, live.bg_color)
	var off_ratio := MapPlaceholder.contrast(soft, off.bg_color)
	gut.p("words: live %.2f:1, off %.2f:1" % [live_ratio, off_ratio])
	assert_gte(off_ratio, 4.5)
	assert_gt(live_ratio - off_ratio, 0.1)


func _assert_words_under_discs(rail: IconRail, at: String) -> void:
	var bounds := rail.get_global_rect().grow(0.5)
	var worst := 0.0
	for id: StringName in rail._items:
		var cell := rail._items[id] as Control
		var word := cell.get_node(^"Word") as Label
		var disc := rail.get_global_transform() * rail._chip_of(cell).get_center()
		var rect := word.get_global_rect()
		var off := rect.get_center().x - disc.x
		worst = maxf(worst, absf(off))
		assert_almost_eq(off, 0.0, 1.0, "%s: its word under its disc, %s" % [id, at])
		assert_true(bounds.encloses(rect), "%s: its word %s inside the rail, %s" % [id, rect, at])
	gut.p("rail words, %s: at most %.2f px off their discs" % [at, worst])


func _assert_pebbles_fit(row: AuthoringActions, at: String) -> void:
	var last := Rect2()
	var least_gap := INF
	for item in AuthoringChrome.ACTION_ITEMS:
		var pebble := row.button(StringName(item["id"])) as Pebble
		var rect := pebble.get_global_rect()
		var tag := "%s, %s" % [pebble.words, at]
		var need := pebble._fixed_width() + pebble._words_width()
		assert_gte(rect.size.x + 0.5, need, "%s: %.1f wide for %.1f" % [tag, rect.size.x, need])
		var words := pebble.words_label().get_global_rect()
		assert_lte(words.end.x, rect.end.x - Pebble.PAD + 0.5, "%s: its words inside" % tag)
		if last.has_area():
			assert_false(rect.intersects(last), "%s: clear of the pebble before it" % tag)
			least_gap = minf(least_gap, rect.position.x - last.end.x)
		last = rect
	gut.p("action pebbles, %s: least gap %.2f px" % [at, least_gap])


func test_the_basics_fit_above_the_fold_of_every_pane_at_720p() -> void:
	var panel := await _open_panel()
	for tool in ToolRegistry.tools(ToolDescriptor.AUTHORING):
		if tool.brush_mode == null:
			continue
		panel.show_tool_pane(tool.id)
		for i in 4:
			await get_tree().process_frame
		var pane := panel._stack.get_pane(tool.id)
		var card := panel._panel.get_global_rect()
		var foot := _basics_bottom(pane)
		assert_lt(
			foot,
			card.end.y - 8.0,
			"%s: its picker and size end at %.0f, the card at %.0f" % [tool.id, foot, card.end.y]
		)


## The global y of the foot of the pane's basics: its size row (when it has one) and the first
## row of its picker, which may be a long catalog that scrolls (Paint's surfaces, the buildings).
func _basics_bottom(pane: Control) -> float:
	var bottom := 0.0
	for row: Node in pane.find_children("*", "PropertyRow", true, false):
		if row.name.ends_with("BrushSize") or row.name == "WaterWidth":
			bottom = maxf(bottom, (row as Control).get_global_rect().end.y)
	for node: Node in pane.find_children("*", "Control", true, false):
		var control := node as Control
		if not control.is_visible_in_tree():
			continue
		if control is TileRow and control.get_child_count() > 0:
			bottom = maxf(bottom, (control.get_child(0) as Control).get_global_rect().end.y)
			break
		if control is Foldout and control.name.begins_with("Place_"):
			bottom = maxf(bottom, control.get_global_rect().end.y)
			break
	return bottom


## The swatch window must not cut a row's names, and the picked surface must stay in view. At
## 1280x720 and 1920x1080, Interface Auto and 150, the window shows whole rows over its band:
## every swatch in it is whole above the band, or in the sliver under it with its name wholly
## below the foot; the lead ground is picked, first and whole.
func test_the_swatch_window_shows_whole_rows_and_the_pick() -> void:
	var biome := "temperate_forest_summer_s1"
	for window: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		for choice: int in [InterfaceSize.AUTO, 150]:
			var canvas := InterfaceSize.canvas_units(
				window, InterfaceSize.factor_for(choice, window)
			)
			for child in _host.get_children():
				child.free()
			_host.size = canvas
			var panel := await _open_panel()
			panel.ensure_paint_tiles()
			panel.order_paint_tiles(PackedStringArray([biome]))
			var at := "%s %d" % [window, choice]
			for id: StringName in [&"place", &"water", &"paint"]:
				panel.show_tool_pane(id)
				for i in 5:
					await get_tree().process_frame
				gut.p("card %s, %s: %.0f virtual px" % [id, at, panel._panel.size.y])
			var lead := (
				AuthoringPaintTiles
				. biome_grounds(PackedStringArray([biome]), PaletteLibrary.DEFAULT_ROOT)[0]
			)
			assert_eq(panel.get_paint_surface(), lead, "the lead ground is the pick, %s" % at)
			var frame := panel.paint_window
			var picked := frame.picked_tile()
			assert_eq(picked.get_index(), 0, "the pick leads the Ground group, %s" % at)
			_assert_whole_rows(frame, at)
			# Scrolled down a row and back by the wheel, the window still rests on whole rows.
			var stops := frame.stops()
			frame.scroll.scroll_vertical = int(stops[1])
			await get_tree().process_frame
			_assert_whole_rows(frame, "%s scrolled" % at)
			frame.reveal()
			assert_eq(frame.scroll.scroll_vertical, 0, "reveal brings the lead back, %s" % at)


func _assert_whole_rows(frame: PaintSwatchWindow, at: String) -> void:
	var rect := frame.scroll.get_global_rect()
	var k := rect.size.y / frame.scroll.size.y
	var foot := rect.end.y - PaintSwatchWindow.SLIVER * k
	var whole := 0
	for field: TileField in frame.groups.get_children():
		for tile: Button in field.tiles.get_children():
			var r := tile.get_global_rect()
			if not r.intersects(rect):
				continue
			var font_size := tile.get_theme_font_size("font_size")
			var font_h := tile.get_theme_font("font").get_height(font_size)
			var pad := tile.get_theme_stylebox("normal").get_margin(SIDE_BOTTOM)
			var name_top := r.end.y - (font_h + pad) * k
			var name_cut := name_top < rect.end.y - 0.5 and r.end.y > rect.end.y + 0.5
			assert_false(name_cut, "%s's name is not cut by the foot, %s" % [tile.text, at])
			assert_gte(
				r.position.y, rect.position.y - 0.5, "%s whole at the top, %s" % [tile.text, at]
			)
			if r.end.y <= foot + 0.5:
				whole += 1
	assert_gte(whole, 2 * AuthoringPanel.PAINT_COLUMNS - 1, "two whole rows, %s" % at)
