extends GutTest

## The GM's Events pane in play (EventsPane, PlayEvents): it lists the play brushes only, only
## the GM's side of a table that takes live edits may arm one, a pick arms GameMap's brush
## over the table's live editor and its tile again or Esc puts it away, a stroke through that
## brush goes into the live history and Ctrl+Z's undo takes it back, and a token standing
## where the ground rose is set down on it once the edit settles (LiveEditGround).
##
## The table is a real LevelPlayController and GameMap (wired as Root wires them, as in
## test_dressed_play_load) playing a flat authored level saved under Paths.LEVELS_DIR (the GUT
## run's own data root), removed after each test.

const GAME_MAP_SCENE := preload("res://scenes/states/playing/game_map.tscn")
const TOASTS_SCENE := preload("res://scenes/ui/toast_container.tscn")
const FOLDER := "_gm_events_gut"
const MAP_CELLS := 8
const LOAD_TIMEOUT := 30.0
## The longest a wait may take, in wall time. Not a frame count: the frames a live edit's work
## takes grow with a slower, narrower machine, so a frame cap fails a slow CI runner (the
## measurements are at test_live_map_edits.gd's SETTLE_S).
const SETTLE_S := 45.0
const RECIPE := {
	"format": 1,
	"parts": {"body": "body_a", "head": "head_round", "hair": "hair_bun"},
	"colors": {"skin": 1, "hair": 0, "eyes": 0, "primary": 0, "secondary": 1, "accent": 2},
	"face": {"eyes": 1, "brows": 1, "mouths": 0, "marks": 0},
	"proportions": {"height": 0.5, "build": 0.45, "head": 0.55},
	"stance": "stance_ready",
}
## Where the brush raises the ground, and the token stands.
const RAISE_AT := Vector3(2.0, 0.0, 1.0)

var _controller: LevelPlayController
var _game_map: GameMap
var _pane: EventsPane
var _events: PlayEvents


func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(Paths.get_level_folder(FOLDER))
	_controller = LevelPlayController.new()
	add_child_autofree(_controller)
	_game_map = GAME_MAP_SCENE.instantiate()
	_with_scene(func() -> void: add_child_autofree(_game_map))
	_controller.setup(_game_map)
	_game_map.setup(_controller)


func after_each() -> void:
	UIManager.clear_tool_hints()
	var folder := Paths.get_level_folder(FOLDER)
	for file in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(file))
	DirAccess.remove_absolute(folder.trim_suffix("/"))


## DragAndDrop3D and DraggingObject3D await the current scene's ready signal, and GUT's
## runner has no current scene: a stand-in whose ready has already fired lets that wait sit.
func _with_scene(add: Callable) -> void:
	var stand_in := Node.new()
	get_tree().root.add_child(stand_in)
	get_tree().current_scene = stand_in
	add.call()
	get_tree().current_scene = null
	stand_in.free()


## A flat authored level of `cells` a side played on the table, with its live edits started; with
## `section` the level has a terrain section, as a new map has (the ground tools run on the core).
func _play(cells: int = MAP_CELLS, section := false) -> void:
	var doc := MapDocument.create_flat(Vector2i(cells, cells), "grass", "gm", 5)
	if section:
		assert_true(TerraRig.give_section(doc), "the level has a terrain section")
	assert_eq(MapDocumentIO.write(doc, Paths.get_level_map_document_path(FOLDER)), OK)
	var level := LevelData.new()
	level.level_name = FOLDER
	level.level_folder = FOLDER
	level.map_document = Paths.LEVEL_MAP_DOCUMENT_NAME
	_controller.play_level(level)
	assert_true(await wait_for_signal(_controller.level_loading_completed, LOAD_TIMEOUT))
	await _wait(func() -> bool: return _controller.live_edits == null, "the live edits' start")
	assert_not_null(_controller.live_edits, "the table's live edits started")
	_pane = EventsPane.new()
	add_child_autofree(_pane)
	_events = PlayEvents.new()
	add_child_autofree(_events)
	_events.setup(_controller, _pane)


## Frames until `busy` says no work is left, at most SETTLE_S; false, with `what` failing to
## settle, past it.
func _wait(busy: Callable, what: String) -> bool:
	var begin := Time.get_ticks_msec()
	var frames := 0
	while busy.call() and Time.get_ticks_msec() - begin < SETTLE_S * 1000.0:
		await get_tree().process_frame
		frames += 1
	var settled: bool = not busy.call()
	var took := "%d frames, %d ms" % [frames, Time.get_ticks_msec() - begin]
	assert_true(settled, "%s: settled within %.0f s (%s)" % [what, SETTLE_S, took])
	return settled


## Frames until the live edits are sent and the ground follower has caught up, at most
## SETTLE_S (_wait).
func _settle(what: String) -> void:
	var ground := _controller.live_edits.get_node("LiveEditGround") as LiveEditGround
	var edits := _controller.live_edits
	await _wait(func() -> bool: return not (edits.is_settled() and ground.is_idle()), what)


## A held drag of the play brush along `points` (world XZ), as the render driver drives it.
func _drag(brush: BrushTool, points: Array[Vector3]) -> void:
	brush.pointer = _game_map.camera_node.unproject_position(points[0])
	brush.has_pointer = true
	await get_tree().process_frame
	brush.pressed = true
	brush.press_pending = true
	# Headless frames are short: each point is held for real time, so the dwell builds.
	for point in points:
		var until := Time.get_ticks_msec() + 300
		while Time.get_ticks_msec() < until:
			brush.pointer = _game_map.camera_node.unproject_position(point)
			await get_tree().process_frame
	brush.pressed = false
	brush.finish_gesture()


func _height_at(xz: Vector3) -> float:
	return _controller.live_edits.editor.ground_height_at(xz)


## The pane's shown parts in order (name, visible), and which tiles are on.
func _shown(pane: EventsPane) -> Array:
	var out := []
	for child in pane.get_children():
		out.append([child.name, (child as Control).visible])
	for id in pane.preset_ids():
		out.append([id, pane.preset_field.tiles.is_on(id)])
	var options := pane.get_node("EventsOptions")
	for child in options.get_children():
		out.append([child.name, (child as Control).visible])
	return out


func test_the_pane_lists_the_play_brushes_only() -> void:
	var pane := EventsPane.new()
	add_child_autofree(pane)
	# Brushes are the rail's hubs by name and icon, each tile its hub's first play tool;
	# Fire's one entry is the Start a fire preset, so it has no Brushes tile.
	var labels: Array[String] = []
	for tile: Button in pane.tool_field.tiles.get_children():
		labels.append(tile.text)
	assert_eq(labels, ["Biome", "Place", "Sculpt", "Paint", "Water", "Build"], "the rail's hubs")
	for tile_id in [BiomeTool.ID, ThinTool.ID, SculptTool.ID, PaintTool.ID, WaterTool.ID]:
		assert_true(pane.tool_field.tiles.has_tile(tile_id), "%s has a hub tile" % tile_id)
	assert_true(pane.tool_field.tiles.has_tile(WallTool.ID), "Build arms Walls")
	assert_false(pane.tool_field.tiles.has_tile(FireTool.ID), "one fire entry: the preset")
	assert_eq(pane.tile_for(BridgeTool.ID), WaterTool.ID, "Bridge lives under Water")
	assert_eq(pane.tile_for(StructureTool.ID), WallTool.ID, "Buildings under Build")
	var ids := pane.tool_ids()
	for id in [BridgeTool.ID, StructureTool.ID, ThinTool.ID]:
		assert_true(id in ids, "%s is a play brush" % id)
	assert_false(FireTool.ID in ids, "no Fire brush beside Start a fire")
	# Water's kind switch arms Bridge; the lit Water tile lets the shown Bridge go.
	watch_signals(pane)
	pane.show_tool(BridgeTool.ID)
	assert_true(pane.tool_field.tiles.is_on(WaterTool.ID), "the Water hub reads on for Bridge")
	assert_true((pane.hub_switches[WaterTool.ID] as TileField).visible, "its kind switch shows")
	pane.hub_switches[WaterTool.ID].tiles.selection_changed.emit(WaterTool.ID)
	assert_signal_emitted_with_parameters(pane, "tool_toggled", [WaterTool.ID, true])
	pane._on_tool_tile(WaterTool.ID, false)
	assert_signal_emitted_with_parameters(pane, "tool_toggled", [BridgeTool.ID, false])
	# Walls: the kind tiles, the header hidden, and the pane's pick reaches the signal.
	assert_not_null(pane.wall_pane, "Wall has its controls")
	assert_false(pane.wall_pane.get_node("WallHeader").visible, "the tile above names it")
	watch_signals(pane)
	pane.wall_pane.kind_field.tiles.selection_changed.emit(&"wall_fence")
	assert_signal_emitted_with_parameters(pane, "wall_kind_selected", [Wall.Kind.FENCE])
	# Fire's controls are its authoring pane's intensity tiles, its header hidden.
	assert_not_null(pane.fire_pane, "Fire has its controls")
	assert_false(pane.fire_pane.get_node("FireHeader").visible, "the tile above names it")
	var heard := []
	pane.fire_intensity_selected.connect(func(value: int) -> void: heard.append(value))
	pane.fire_pane.intensity_field.tiles.selection_changed.emit(&"fire_blaze")
	assert_eq(heard, [FireBrush.BLAZE], "a tile sends its mask byte")


func test_only_the_gm_side_of_a_document_table_may_change_the_map() -> void:
	var doc := MapDocument.create_flat(Vector2i(2, 2), "", "v", 1)
	var gm_side := LiveEdits.new()
	var client := LiveEdits.new()
	client.sends = false
	assert_eq(PlayEvents.refusal_for(false, doc, gm_side), PlayEvents.NOT_GM, "a player")
	assert_eq(PlayEvents.refusal_for(true, null, null), LiveEdits.NO_DOCUMENT, "a Blender map")
	assert_eq(PlayEvents.refusal_for(true, doc, null), PlayEvents.NOT_READY, "still setting out")
	assert_eq(PlayEvents.refusal_for(true, doc, client), PlayEvents.NOT_HOST, "a client's side")
	assert_eq(PlayEvents.refusal_for(true, doc, gm_side), "", "the GM's side")
	gm_side.free()
	client.free()


func test_each_brush_leads_the_hint_bar_and_ends_on_size_undo_and_its_name() -> void:
	for tool in ToolRegistry.tools(ToolDescriptor.PLAY):
		var hints := PlayEvents.hints_for(tool.id)
		assert_lte(hints.size(), 5, "%s: at most five keys beside Help, one line" % tool.id)
		assert_eq(hints[0]["key"], "Left-drag")
		assert_eq(hints[-3]["key"], PlayEvents.SIZE_KEY, "%s: the size key in one slot" % tool.id)
		assert_eq(hints[-2]["action"], "Undo")
		assert_eq(hints[-1]["action"], "Put away " + tool.label, "Esc names the brush")
		for hint in hints:
			assert_false(
				hint["key"].begins_with("Shift+scroll"), "no Shift size key: Sculpt's Smooth"
			)
	assert_eq(PlayEvents.hints_for(SculptTool.ID, HeightBrush.TIER)[0]["action"], "Tier")


func test_a_large_edit_toast_says_what_was_done_on_one_line() -> void:
	assert_eq(PlayEvents.done_phrase("Clear"), "Cleared")
	assert_eq(PlayEvents.done_phrase("Thin"), "Thinned")
	assert_eq(PlayEvents.done_phrase("Raise"), "Raised")
	assert_eq(PlayEvents.done_phrase("Carve river"), "Carved river")
	assert_eq(PlayEvents.done_phrase("Remove planks"), "Removed planks")
	assert_eq(PlayEvents.UNDO_TOAST % "Cleared", "Cleared for everyone at the table")
	assert_eq(
		PlayEvents.UNDO_TOAST % PlayEvents.done_phrase(FireEditor.LAY_LABEL),
		"Fire laid for everyone at the table"
	)
	assert_eq(PlayEvents.done_phrase(FireEditor.PUT_OUT_LABEL), "Fire put out")
	assert_eq(PlayEvents.hints_for(FireTool.ID)[0], {"key": "Left-drag", "action": "Lay fire"})
	var toasts: ToastContainer = TOASTS_SCENE.instantiate()
	add_child_autofree(toasts)
	var text := PlayEvents.UNDO_TOAST % PlayEvents.done_phrase("Erase water")
	toasts.show_toast(
		text, ToastContainer.ToastType.INFO, 30.0, "Undo", func(): pass, "arrow-back-up"
	)
	await wait_process_frames(2)
	var toast := toasts.toast_vbox.get_child(0) as Control
	var label := toast.get_child(0).get_child(1) as Label
	assert_eq(
		label.get_line_count(),
		1,
		"'%s' beside Undo on one line (toast %.1f, label %.1f)" % [text, toast.size.x, label.size.x]
	)
	assert_lte(toast.size.x, ToastContainer.ACTION_MAX_WIDTH)


func test_a_large_edit_offers_undo() -> void:
	assert_false(PlayEvents.is_large({"bytes": 100}), "a dab")
	assert_true(PlayEvents.is_large({"bytes": PlayEvents.LARGE_EDIT_BYTES}), "a big stroke")
	var crossings := CrossingEditor.new()
	assert_true(PlayEvents.is_large({"redo": crossings.apply_list.bind([])}), "a crossing")


func test_a_pick_arms_the_board_brush_and_esc_or_the_tile_puts_it_away() -> void:
	await _play(MAP_CELLS, true)
	_events.pick(SculptTool.ID)
	var brush := _game_map.get_brush_tool()
	assert_not_null(brush, "the play brush is made")
	assert_true(brush.is_active(), "armed on the board")
	assert_eq(brush.tool.id, SculptTool.ID)
	assert_same(brush.editor, _controller.live_edits.editor, "over the table's live editor")
	assert_eq(_events.armed, SculptTool.ID)
	assert_true(_pane.tool_field.tiles.is_on(SculptTool.ID), "its tile is pressed")
	var esc := InputEventAction.new()
	esc.action = &"ui_cancel"
	esc.pressed = true
	_events._unhandled_input(esc)
	assert_false(brush.is_active(), "Esc puts it away")
	assert_false(brush.fade_held_only, "GameMap's brush is authoring's again")
	assert_eq(_events.armed, &"")
	assert_false(_pane.tool_field.tiles.is_on(SculptTool.ID), "its tile is up")
	_events._on_tool_toggled(ThinTool.ID, true)
	assert_true(brush.is_active(), "a tile arms its brush")
	_events._on_tool_toggled(ThinTool.ID, false)
	assert_false(brush.is_active(), "its tile again puts it away")
	_events.pick(BiomeTool.ID)
	assert_false(brush.is_active(), "Biome waits for a biome")
	assert_eq(_events.picked, BiomeTool.ID)
	var biome := String(PaletteLibrary.biomes()[0]["id"])
	_events._on_biome_selected(biome)
	assert_true(brush.is_active(), "a picked biome arms it")
	assert_eq(BiomeTool.of(brush).biome_id, biome)


func test_a_live_raise_undoes_through_the_live_history_and_regrounds_a_token() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	await _play(MAP_CELLS, true)
	var token := AvatarTokenFactory.create(RECIPE, "Scout")
	_with_scene(func() -> void: _game_map.drag_and_drop_node.add_child(token))
	token.rigid_body.global_position = RAISE_AT + Vector3(0.0, 3.0, 0.0)
	await get_tree().physics_frame
	await get_tree().physics_frame
	TokenGrounding.reground(token, TokenGrounding.cast_top(_game_map))
	var before := token.rigid_body.global_position.y
	assert_almost_eq(before, 0.0, 0.05, "the token stands on the flat ground")
	var regrounded := []
	var ground := _controller.live_edits.get_node("LiveEditGround") as LiveEditGround
	ground.regrounded.connect(func(moved: int) -> void: regrounded.append(moved))

	_events.pick(SculptTool.ID)
	var brush := _game_map.get_brush_tool()
	assert_true(brush.fade_held_only, "in play the canopy opens only under a held press")
	var strokes := [0]
	_events.stroke_started.connect(func() -> void: strokes[0] += 1)
	await _drag(brush, [RAISE_AT, RAISE_AT + Vector3(0.5, 0.0, 0.0), RAISE_AT])
	assert_eq(strokes[0], 1, "the press told the drawer to step aside")
	await _settle("the raise")
	var raised := _height_at(RAISE_AT)
	assert_gt(raised, 0.2, "the brush raised the ground")
	assert_eq(_controller.live_edits.op_log.size(), 1, "one op logged")
	assert_true(_controller.live_edits.history.can_undo(), "into the live history")
	# One small mound (3.8 KB measured) is no large edit: Ctrl+Z on the hint bar, no toast.
	var stack: Array = _controller.live_edits.history.get("_undo")
	assert_false(PlayEvents.is_large(stack.back()), "a small mound offers no undo toast")
	assert_false(regrounded.is_empty(), "the follower set the tokens down")
	var rest := TokenGrounding.resting_position(token, TokenGrounding.cast_top(_game_map))
	assert_almost_eq(token.rigid_body.global_position.y, rest.y, 0.05, "on its new ground")
	assert_gt(token.rigid_body.global_position.y, before + 0.1, "lifted with the ground")

	var ctrl_z := InputEventAction.new()
	ctrl_z.action = &"ui_undo"
	ctrl_z.pressed = true
	_events._unhandled_input(ctrl_z)
	await _settle("the undo")
	assert_almost_eq(_height_at(RAISE_AT), 0.0, 0.01, "undone")
	assert_eq(_controller.live_edits.op_log.size(), 2, "the undo went out as an op")
	assert_almost_eq(token.rigid_body.global_position.y, before, 0.05, "back down with it")


func test_the_presets_stand_above_the_brushes_and_lead_their_hints() -> void:
	var pane := EventsPane.new()
	add_child_autofree(pane)
	assert_eq(pane.preset_ids(), [EventPresets.COLLAPSE, EventPresets.TOPPLE, EventPresets.IGNITE])
	for id in pane.preset_ids():
		assert_true(pane.preset_field.tiles.has_tile(id), "%s has a tile" % id)
		assert_false(pane.tool_field.tiles.has_tile(id), "%s is no brush" % id)
	assert_lt(pane.preset_field.get_index(), pane.tool_field.get_index(), "above Brushes")
	assert_eq(pane.preset_field.caption, EventPresets.HEADING, "the one-shot events' own heading")
	assert_null(ToolRegistry.find(EventPresets.COLLAPSE), "no map tool: authoring never lists it")
	# The tiles say what the pills say, so make (the Bridge brush) and break read apart.
	assert_eq(EventPresets.find(EventPresets.COLLAPSE).label, CollapseMode.DROP)
	assert_eq(EventPresets.find(EventPresets.TOPPLE).label, ToppleMode.TEXT)
	for preset in EventPresets.all():
		assert_not_null(IconButton.load_icon(preset.icon), "%s has its own icon" % preset.id)
		for tool in ToolRegistry.tools(ToolDescriptor.PLAY):
			assert_ne(
				preset.icon, tool.icon, "%s does not repeat %s's picture" % [preset.id, tool.id]
			)
	var collapse := PlayEvents.hints_for(EventPresets.COLLAPSE)
	assert_eq(collapse[0], {"key": "Click", "action": "Drop bridge"})
	assert_eq(collapse[-1], {"key": "Esc", "action": "Put away"}, "the first key names it")
	assert_false(collapse.any(func(h: Dictionary) -> bool: return h.key == PlayEvents.SIZE_KEY))
	var topple := PlayEvents.hints_for(EventPresets.TOPPLE)
	assert_lte(topple.size(), 5, "one line beside Help")
	assert_eq(topple[0], {"key": "Click", "action": "Topple trees"})
	assert_eq(topple[1], {"key": "Drag", "action": "Wider stand"})
	assert_eq(topple[-3]["key"], PlayEvents.SIZE_KEY, "Topple's ring has a size")
	assert_eq(EventPresets.find(EventPresets.IGNITE).label, IgniteMode.IGNITE_TEXT)
	assert_eq(EventPresets.find(EventPresets.IGNITE).icon, "flame")
	var ignite := PlayEvents.hints_for(EventPresets.IGNITE)
	assert_lte(ignite.size(), 5, "one line beside Help")
	assert_eq(ignite[0], {"key": "Click", "action": "Start a fire"})
	assert_eq(ignite[1], {"key": "Tab", "action": "Path"}, "Tab names the shape it switches to")
	assert_eq(ignite[2], {"key": "Drag", "action": "Wider fire"}, "the drag widens the ring")
	assert_eq(ignite[-1], {"key": "Esc", "action": "Put away"})
	var path := PlayEvents.hints_for(EventPresets.IGNITE, HeightBrush.RAISE, IgniteMode.Shape.PATH)
	assert_lte(path.size(), 5, "one line beside Help")
	assert_eq(path[0], {"key": "Left-drag", "action": "Draw a fire path"})
	assert_eq(path[1], {"key": "Tab", "action": "Circle"})
	assert_eq(path[2], {"key": PlayEvents.SIZE_KEY, "action": "Width"}, "a path has a width")
	assert_eq(path[-1], {"key": "Esc", "action": "Put away"})
	# Every preset's Esc reads alike, Start a fire's in both shapes: the first key
	# names the preset; a brush's Esc names the brush.
	for preset in EventPresets.all():
		var esc := {"key": "Esc", "action": "Put away"}
		assert_eq(PlayEvents.hints_for(preset.id)[-1], esc, "%s's Esc as its siblings'" % preset.id)
	# Its Shape field: Path first (the line tools' icon), Circle picked; a pick says which, and
	# Advanced reads Width for a path (its half-width, 1-6 m) and Size for the ring.
	var field := pane.ignite_shape_field
	assert_eq(field.caption, ShapeField.CAPTION, "the one Shape field")
	assert_true(field.tiles.has_tile(&"ignite_path") and field.tiles.has_tile(&"ignite_circle"))
	assert_eq(field.tiles.selected, &"ignite_circle", "Circle by default")
	var shapes := []
	pane.ignite_shape_selected.connect(func(shape: int) -> void: shapes.append(shape))
	pane.call("_on_ignite_shape_tile", &"ignite_path")
	assert_eq(shapes, [IgniteMode.Shape.PATH])
	pane.show_tool(EventPresets.IGNITE)
	var size_row := pane.find_child("EventsBrushSize", true, false) as PropertyRow
	assert_eq(size_row.label, "Width")
	assert_eq([size_row.min_value, size_row.max_value], [1.0, 6.0], "the path's half-width")
	pane.select_ignite_shape(IgniteMode.Shape.CIRCLE)
	assert_eq(field.tiles.selected, &"ignite_circle")
	assert_eq(size_row.label, "Size", "the ring's size")
	assert_eq(shapes.size(), 1, "a select is silent")
	pane.select_ignite_shape(IgniteMode.Shape.PATH)
	pane.show_tool(EventPresets.TOPPLE)
	assert_eq(size_row.label, "Size", "Topple's ring")
	# Off a forest the ring says so in chalk, not the "do" ochre.
	assert_eq(IgniteMode.ring_look(true), {"tint": ToppleMode.TINT, "text": "Start a fire"})
	assert_eq(
		IgniteMode.ring_look(false),
		{"tint": CollapseMode.REFUSED_TINT, "text": IgniteMode.NOT_A_FOREST}
	)
	assert_eq(
		TerrainEvents.NOTICES[TerrainEvent.Kind.FIRE],
		"A fire swept through the forest",
		"a player's chip"
	)
	for kind in TerrainEvent.KINDS:
		assert_true(PlayEvents.PRESET_DONE.has(kind), "every preset has its toast")
		assert_true(TerrainEvents.NOTICES.has(kind), "and its players' notice")
		# The history entry, its undo toast and every chip say and show what the tile does.
		var preset := EventPresets.for_kind(kind)
		assert_eq(TerrainEvents.label_for(kind), preset.label)
		assert_eq(TerrainEvents.icon_for(kind), preset.icon)
	assert_eq(EventPresets.for_kind(TerrainEvent.Kind.FOREST_FALL).id, EventPresets.TOPPLE)
	assert_eq(TerrainEvents.icon_for(-1), "", "an unknown kind keeps the toast's own icon")


func test_a_picked_tools_controls_stand_under_its_own_field() -> void:
	var pane := EventsPane.new()
	add_child_autofree(pane)
	var holder := pane.get_node("EventsOptions") as Control
	var advanced := pane.get_node("EventsAdvanced") as Control
	pane.show_tool(EventPresets.TOPPLE)
	assert_true(pane.preset_field.tiles.is_on(EventPresets.TOPPLE))
	assert_eq(pane.preset_note_row.get_index(), pane.preset_field.get_index() + 1, "the caption")
	assert_eq(holder.get_index(), pane.preset_note_row.get_index() + 1, "the line under the presets")
	assert_eq(advanced.get_index(), holder.get_index() + 1, "Advanced under the line")
	assert_lt(advanced.get_index(), pane.tool_field.get_index(), "both above Brushes")
	assert_true(advanced.visible, "Topple's size")
	var strength := advanced.find_child("EventsBrushStrength", true, false) as Control
	assert_false(strength.visible, "an event has no strength")
	pane.show_tool(SculptTool.ID)
	assert_eq(holder.get_index(), pane.tool_field.get_index() + 1, "a brush's under Brushes")
	assert_true(strength.visible)


func test_a_preset_put_away_leaves_the_pane_as_fresh() -> void:
	await _play(MAP_CELLS, true)
	var fresh := _shown(_pane)
	_events.pick(EventPresets.TOPPLE)
	assert_ne(_shown(_pane), fresh, "a picked preset shows its line and size")
	_events.put_away()
	assert_eq(_events.picked, &"", "a put-away preset is forgotten")
	assert_eq(_shown(_pane), fresh, "the put-away pane equals the fresh one")
	_events.pick(EventPresets.TOPPLE)
	var esc := InputEventAction.new()
	esc.action = &"ui_cancel"
	esc.pressed = true
	_events._unhandled_input(esc)
	assert_eq(_shown(_pane), fresh, "Esc too")
	# A brush keeps its controls: their picks arm it again.
	_events.pick(SculptTool.ID)
	_events.put_away()
	assert_eq(_events.picked, SculptTool.ID)


func test_a_preset_stays_armed_after_it_fires_until_no_bridge_is_left() -> void:
	# test_terrain_events's river and plank bridge, on a flat map of its size, and a second
	# bridge downstream.
	await _play(24)
	var editor := _controller.live_edits.editor
	# The river planned and carved into the play copy's document (this map has no terrain section,
	# so no Water edit makes it), then dressed as an opened map's water is.
	var fixtures: GDScript = load("res://tests/unit/water_fixtures.gd")
	var river: Array = fixtures.river(
		editor.document, Vector2(8, -20), Vector2(10, 20), 1.4, WaterBody.Depth.WAIST
	)
	assert_false(river.is_empty(), "the river is carved")
	editor.water.refresh()
	editor.finish_height_work()
	for z: float in [0.0, 8.0]:
		var at := 9.0 + z / 20.0
		var id := editor.crossings.place(
			Crossing.Kind.PLANK, Vector3(at - 4.0, 0, z), Vector3(at + 4.0, 0, z)
		)
		assert_gt(id, 0, "a plank bridge at z %.0f" % z)
	editor.finish_height_work()
	_events.refresh()
	_events.pick(EventPresets.COLLAPSE)
	var brush := _game_map.get_brush_tool()
	assert_true(brush.is_active(), "Drop bridge is out")
	for left in [1, 0]:
		var bridge := editor.document.crossings[0]
		var middle := (bridge.start + bridge.end) * 0.5
		brush.hit = editor.to_world(Vector3(middle.x, 0.0, middle.y))
		brush.mode.press(brush)
		assert_eq(_controller.live_edits.events.active_count(), 1, "the click started the drop")
		# Stepped as test_terrain_events steps it: into the fall, then to its end.
		_controller.live_edits.events.advance(0.6)
		_controller.live_edits.events.advance(
			TerrainEvent.bridge_collapse(bridge.id, middle, 1).duration_s
		)
		await _settle("the bridge's fall with %d left" % left)
		assert_eq(editor.document.crossings.size(), left, "the bridge fell")
		# The entry is named as the tile is (W5); its toast offers Undo in the event's icon.
		var newest_entry: Dictionary = (_controller.live_edits.history.get("_undo") as Array).back()
		assert_eq(newest_entry.label, EventPresets.DROP_LABEL)
		var toasts: ToastContainer = UIManager.get("_toast_container")
		var newest: Control = toasts.get("_active_toasts").back()
		var icon := newest.find_child("Icon", true, false) as TextureRect
		assert_eq(
			icon.texture, IconButton.load_icon(EventPresets.DROP_BRIDGE_ICON), "the event's own icon"
		)
		assert_not_null(newest.find_child("Action", true, false), "with Undo")
		if left > 0:
			assert_false(_pane.preset_note.visible, "a bridge still stands")
			assert_eq(_events.armed, EventPresets.COLLAPSE, "still armed for the next bridge")
			assert_true(brush.is_active(), "still out on the board")
			assert_true(_pane.preset_field.tiles.is_on(EventPresets.COLLAPSE))
	assert_eq(_events.armed, &"", "with no bridge left it puts itself away")
	assert_eq(_events.picked, &"")
	assert_false(brush.is_active())
	var tile := _pane.preset_field.tiles.get_node(String(EventPresets.COLLAPSE)) as Button
	assert_true(tile.disabled, "Drop bridge is off on a map without a bridge")
	assert_eq(tile.tooltip_text, EventPresets.NO_BRIDGE_TOOLTIP, "and its tooltip says why")
	_pane.preset_field.tiles.call("_fit_columns")
	assert_eq(tile.tooltip_text, EventPresets.NO_BRIDGE_TOOLTIP, "kept through a refit (a resize)")
	# A disabled tile alone reads as one at rest: a caption under the tiles says why.
	assert_true(_pane.preset_note.visible, "the caption shows")
	assert_eq(_pane.preset_note.text, EventsPane.NO_BRIDGE)
	assert_true(_pane.preset_note_row.visible, "with its row")
	assert_eq(_pane.preset_note_row.get_index(), _pane.preset_field.get_index() + 1, "under the tiles")


func test_the_no_bridge_note_stands_under_drop_bridge_wherever_the_tile_stands() -> void:
	var pane := EventsPane.new()
	add_child_autofree(pane)
	pane.set_available({EventPresets.TOPPLE: true, EventPresets.IGNITE: true})
	assert_true(pane.preset_note.visible, "no bridge, so the note shows")
	var tiles := pane.preset_field.tiles
	var drop := tiles.get_node(String(EventPresets.COLLAPSE)) as Control
	# The row's first tile now, then its last: the note follows the tile, not a row position.
	for at: int in [0, tiles.get_child_count() - 1]:
		tiles.move_child(drop, at)
		await wait_process_frames(4)
		var tile := drop.get_global_rect()
		var note := pane.preset_note.get_global_rect()
		assert_gt(note.size.x, tile.size.x - 2.0, "about as wide as the tile at %d" % at)
		assert_true(
			note.position.x >= tile.position.x and note.end.x <= tile.end.x,
			"the note %s lies within Drop bridge %s at %d" % [note, tile, at]
		)
		assert_gt(note.position.y, tile.end.y - 1.0, "and under it")


func test_a_preset_arms_the_board_and_a_map_without_a_bridge_refuses_collapse() -> void:
	await _play()
	assert_false(_events.available()[EventPresets.COLLAPSE], "a flat map has no bridge")
	assert_true(_events.available()[EventPresets.TOPPLE])
	_events.pick(EventPresets.TOPPLE)
	var brush := _game_map.get_brush_tool()
	assert_true(brush.is_active(), "Topple is out on the board")
	assert_true(brush.mode is ToppleMode)
	assert_eq(brush.min_stroke_seconds, PlayEvents.PLAY_CLICK_SECONDS)
	var fired := []
	(brush.mode as ToppleMode).fired.connect(func(event: TerrainEvent) -> void: fired.append(event))
	brush.hit = RAISE_AT
	brush.mode.press(brush)
	brush.mode.end(brush)
	assert_true(_pane.preset_note.visible, "no bridge on a flat map, says the caption")
	assert_eq(fired.size(), 1, "a click fires a forest fall")
	assert_eq((fired[0] as TerrainEvent).kind, TerrainEvent.Kind.FOREST_FALL)
	assert_almost_eq((fired[0] as TerrainEvent).radius_m, brush.get_radius(), 0.01)
	# Start a fire on a map with no forest: the click says why and lights nothing.
	assert_true(_events.available()[EventPresets.IGNITE])
	_events.pick(EventPresets.IGNITE)
	assert_true(brush.mode is IgniteMode, "the fire's ring is out")
	var lit := []
	var refused := []
	(brush.mode as IgniteMode).fired.connect(func(event: TerrainEvent) -> void: lit.append(event))
	brush.refused.connect(func(why: String) -> void: refused.append(why))
	brush.hit = RAISE_AT
	brush.mode.press(brush)
	brush.mode.end(brush)
	assert_eq(lit.size(), 0, "no forest, no fire")
	assert_eq(refused, [TerrainEvents.NO_FOREST], "only a forest burns")
	_events.put_away()
	assert_eq(brush.min_stroke_seconds, 0.0, "authoring's click again")


func test_a_quick_click_in_play_shows_on_the_board() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	await _play(MAP_CELLS, true)
	_events.pick(SculptTool.ID)
	var brush := _game_map.get_brush_tool()
	brush.set_radius(BrushTool.DEFAULT_RADIUS)
	brush.pointer = _game_map.camera_node.unproject_position(RAISE_AT)
	brush.has_pointer = true
	await get_tree().process_frame
	# Pressed and released within one frame: BrushTool resolves the click at once.
	brush.pressed = true
	brush.press_pending = true
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = brush.pointer
	brush.handle_input(release)
	await _settle("the click's mound")
	var raised := _height_at(RAISE_AT)
	assert_gt(raised, 0.12, "one click raises a mound a GM can see (%.3f m)" % raised)
