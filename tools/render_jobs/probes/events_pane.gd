extends RefCounted

## Render-job probe for the GM's Events pane in play (PlayEvents, EventsPane): saves the open
## authoring map as a _gm_events_ test level, then on the table arms a play brush, holds a
## stroke of it on the board, releases it, undoes it through the live history, and stages the
## player's view. Used by jobs/events_pane.json.
##
## Actions (step "action"):
##   save        {"folder"}: the authoring map saved as that level (a _gm_events_ folder only)
##   window      {"size": "WxH"}: the window at that size, Interface size Auto for the run
##   open        the Visuals drawer open on its Events pane
##   arm         {"tool"}: PlayEvents.pick(tool id), the Sculpt tile set to "tile", the
##               brush radius to "radius" (m) and the palette's "biome"-th biome picked (its
##               tile, as a click picks it) if given
##   hover       {"at"} or {"screen"}: the brush's pointer there, not pressed (its ring)
##   press       {"at": [x, z]} or {"screen": [fx, fy]} (fractions of the board's viewport):
##               the play brush's pointer there, pressed, with "ctrl" as given (the drawer
##               steps aside, PlayEvents.stroke_started)
##   move        the pointer moved there ("at" or "screen"), still pressed
##   release     the stroke ends (recorded, sent to the table), reporting its entry's size
##   put_away    PlayEvents.put_away (Esc's path)
##   undo        PlayEvents.undo (Ctrl+Z's path), reporting the entry's size and is_large
##   redo        PlayEvents.redo (Ctrl+Y's path)
##   player      staged player's view: the brush put away, the GM's Visuals drawer concealed,
##               the GM's own HUD buttons hidden and the GM's toasts dismissed, then the
##               notices a player's board shows for "kinds" (TerrainEvent.Kind names, none by
##               default, in that order: TerrainEvents.show_notice, as a client's receive does)
##   gm          the GM's view back after `player`: the drawer and the HUD buttons
##   dismiss     every toast on screen dismissed at once
##   close       the Visuals drawer closed (as a press on the board sends it aside)
##   click_tile  {"id"}: the visible tile of that name pressed as a click presses it (a brush's
##               Shape or Intensity tile, in authoring or play), so its pane and the hint bar
##               follow as they do for a user
##   hover_crossing {"kind"}: the brush's pointer over the first crossing of that kind
##               ("stones", "plank", ...), at its own level
##   tile        {"id"}: a preset or brush tile's state, disabled and tooltip, for the log
##   toasts      the presets' Undo toasts, every kind, as PlayEvents shows them once an
##               event's change lands (its _on_recorded, with stand-in history entries)
##   cleanup     deletes every _gm_events_ level

const PREFIX := "_gm_events_"


# gdlint: disable=max-returns
static func run(base: Node, step: Dictionary) -> String:
	match String(step.get("action", "")):
		"save":
			return _save(base, String(step.get("folder", PREFIX + "table")))
		"cleanup":
			return _cleanup()
		"window":
			return _window(base, step.get("size", [1920, 1080]))
		"open":
			var panel := base.find_child("LevelEditPanel", true, false) as LevelEditPanel
			if panel == null:
				return "no Visuals drawer"
			if not panel.is_open or panel._rail.selected != LevelEditPanel.EVENTS_ID:
				panel._on_rail_item_pressed(LevelEditPanel.EVENTS_ID)
			return "Visuals drawer open on %s" % panel._rail.selected
		"close":
			var panel := base.find_child("LevelEditPanel", true, false) as LevelEditPanel
			if panel == null:
				return "no Visuals drawer"
			panel.close()
			return "Visuals drawer closed"
		"click_tile":
			return _click_tile(base, StringName(String(step.get("id", ""))))
	var events := _events(base)
	if events == null:
		return "no PlayEvents on the table"
	match String(step.get("action", "")):
		"arm":
			events.pick(StringName(String(step.get("tool", "sculpt"))))
			if step.has("tile") and events.brush() != null:
				SculptTool.of(events.brush()).tile = int(step.get("tile"))
			if step.has("radius") and events.brush() != null:
				events.brush().set_radius(float(step.get("radius")))
			if step.has("biome"):
				var biome := StringName(String(PaletteLibrary.biomes()[int(step.get("biome"))]["id"]))
				events.pane.biome_field.tiles.select(biome)
				if events.armed == &"":
					events._on_biome_selected(String(biome))
			return "armed %s (refusal: '%s')" % [events.armed, events.refusal()]
		"put_away":
			events.put_away()
			return "put away; armed '%s'" % events.armed
		"hover", "press", "move":
			var brush := events.brush()
			if brush == null or not brush.is_active():
				return "no brush out"
			if step.has("screen"):
				# A fraction of the board's viewport, so a point lands in view at any zoom.
				var map: GameMap = base.get("_game_map")
				var at: Array = step.get("screen")
				brush.pointer = Vector2(float(at[0]), float(at[1])) * Vector2(map.world_viewport.size)
				brush.has_pointer = true
			else:
				_point(base, brush, step.get("at", [0, 0]))
			if String(step.get("action")) == "press":
				brush.pressed = true
				brush.press_pending = true
				brush.press_ctrl = bool(step.get("ctrl", false))
				brush.press_shift = false
			return "pointer at %s" % str(brush.pointer)
		"release":
			var brush := events.brush()
			if brush == null:
				return "no brush"
			brush.pressed = false
			brush.finish_gesture()
			var stack: Array = brush.editor.history.get("_undo") if brush.editor else []
			if stack.is_empty():
				return "released, nothing recorded"
			var entry: Dictionary = stack.back()
			return (
				"released: %s, entry %d bytes, large %s"
				% [entry.get("label", ""), int(entry.get("bytes", 0)), PlayEvents.is_large(entry)]
			)
		"undo":
			if events.brush() == null or events.brush().editor == null:
				return "nothing to undo: no brush wired yet"
			var stack: Array = events.brush().editor.history.get("_undo")
			var held := int((stack.back() as Dictionary).get("bytes", 0)) if not stack.is_empty() else 0
			var large := PlayEvents.is_large(stack.back()) if not stack.is_empty() else false
			return "undone: %s (entry %d bytes, large %s)" % [events.undo(), held, large]
		"redo":
			return "redone: %s" % events.redo()
		"player":
			events.put_away()
			var panel := base.find_child("LevelEditPanel", true, false) as LevelEditPanel
			if panel != null:
				panel.close()
				panel.conceal()
			_gm_buttons(base, false)
			# The GM's own toasts (the large edit's Undo, Undone) are not a player's.
			var dismissed := _dismiss_toasts()
			var kinds: Array = step.get("kinds", [])
			for kind_name: String in kinds:
				TerrainEvents.show_notice(TerrainEvent.Kind.get(kind_name, -1))
			return "staged a player's view (%d toasts dismissed), notices %s" % [dismissed, kinds]
		"gm":
			var panel := base.find_child("LevelEditPanel", true, false) as LevelEditPanel
			if panel != null:
				panel.reveal()
			_gm_buttons(base, true)
			return "the GM's view back (%d toasts dismissed)" % _dismiss_toasts()
		"dismiss":
			return "%d toasts dismissed" % _dismiss_toasts()
		"hover_crossing":
			return _hover_crossing(base, events.brush(), String(step.get("kind", "stones")))
		"tile":
			var id := String(step.get("id", "collapse"))
			var preset := EventPresets.find(StringName(id)) != null
			var field := events.pane.preset_field if preset else events.pane.tool_field
			var tile := field.tiles.get_node_or_null(NodePath(id)) as Button
			if tile == null:
				return "no tile %s" % id
			return "tile %s: disabled %s, on %s, tooltip '%s'" % [
				id, tile.disabled, field.tiles.is_on(StringName(id)), tile.tooltip_text
			]
		"toasts":
			for kind in TerrainEvent.KINDS:
				events.call("_on_recorded", {"preset": kind, "label": "", "bytes": 0})
			return "shown: %s" % str(PlayEvents.PRESET_DONE.values())
	return "unknown action"


# gdlint: enable=max-returns
## Presses the visible tile named `id` (a TileRow tile: "fire_line", "fire_blaze", ...) as a
## click does: its toggle fires, so the pane's selection_changed reaches the brush and the hint
## bar, where setting the brush's field from an eval leaves the pane and the bar behind.
## Authoring's panel and play's Events pane alike.
static func _click_tile(base: Node, id: StringName) -> String:
	var found := base.find_children(String(id), "Button", true, false)
	for node in found:
		var tile := node as Button
		if tile.is_visible_in_tree() and not tile.disabled:
			tile.button_pressed = true
			return "clicked tile %s (%s)" % [id, tile.get_path()]
	return "no visible tile %s (%d hidden)" % [id, found.size()]


## Shows or hides the GM's own HUD buttons, which a player never has: the play HUD's Tokens and
## Events pebbles (PlayHud.set_gm), and Save level where an older HUD still has it.
static func _gm_buttons(base: Node, shown: bool) -> void:
	for button_name in ["SaveLevelButton", "TokensPebble", "EventsPebble"]:
		var button := base.find_child(button_name, true, false) as Control
		if button != null:
			button.visible = shown


## Dismisses every toast on screen at once; returns how many.
static func _dismiss_toasts() -> int:
	var toasts: ToastContainer = UIManager.get("_toast_container")
	if toasts == null:
		return 0
	var shown: Array = toasts.get("_active_toasts").duplicate()
	for toast: Control in shown:
		toasts.call("_dismiss_toast", toast, true)
	return shown.size()


## The window at `size` ([w, h] or "WxH") with the Interface size at Auto for the run, as
## ui_primitives.gd's window step sets it (never saved).
static func _window(base: Node, size: Variant) -> String:
	var parts: PackedStringArray = (
		(size as String).split("x") if size is String else PackedStringArray([str(size[0]), str(size[1])])
	)
	var window := base.get_window()
	window.size = Vector2i(parts[0].to_int(), parts[1].to_int())
	UIManager.set("_interface_size", InterfaceSize.AUTO)
	UIManager.apply_interface_size()
	return "window %s, content scale %.2f" % [str(window.size), window.content_scale_factor]


static func _events(base: Node) -> PlayEvents:
	var map: GameMap = base.get("_game_map")
	if map == null:
		return null
	var menu := map.gameplay_menu.get_node_or_null("GameplayMenu")
	return menu.get("play_events") as PlayEvents if menu != null else null


## The brush's pointer over the middle of the first crossing of kind `kind_name`
## (Crossing.KIND_NAMES) at its own level, where it is drawn: over a river's bed the pointer's
## ray met the near bank first.
static func _hover_crossing(base: Node, brush: BrushTool, kind_name: String) -> String:
	if brush == null or not brush.is_active() or brush.editor == null:
		return "no brush out"
	var kind := Crossing.KIND_NAMES.find(kind_name)
	for crossing in brush.editor.document.crossings:
		if crossing.kind == kind:
			var middle := (crossing.start + crossing.end) * 0.5
			var world := brush.editor.to_world(Vector3(middle.x, crossing.levels.y, middle.y))
			var map: GameMap = base.get("_game_map")
			brush.pointer = map.camera_node.unproject_position(world)
			brush.has_pointer = true
			return "pointer over %s %d at %s" % [kind_name, crossing.id, str(brush.pointer)]
	return "no %s crossing" % kind_name


## The brush's pointer on the ground at map point `at` ([x, z]).
static func _point(base: Node, brush: BrushTool, at: Array) -> void:
	var map: GameMap = base.get("_game_map")
	var world := Vector3(float(at[0]), 0.0, float(at[1]))
	if brush.editor != null:
		world.y = brush.editor.ground_height_at(world)
	brush.pointer = map.camera_node.unproject_position(world)
	brush.has_pointer = true


static func _save(base: Node, folder: String) -> String:
	var ctrl: AuthoringController = base.get("_authoring_controller")
	if ctrl == null or not folder.begins_with(PREFIX):
		return "no authoring controller, or not a %s folder" % PREFIX
	var path := LevelManager.folder_path(folder)
	_remove_tree(path)
	DirAccess.make_dir_recursive_absolute(path)
	var saved := ctrl.level.duplicate(true) as LevelData
	saved.level_name = "Events table"
	saved.level_folder = folder
	ctrl.call("_sync_document")
	return "saved %s: %s" % [folder, str(AuthoringController.write_level(saved, ctrl.document, null))]


static func _cleanup() -> String:
	var dir := DirAccess.open(LevelManager.levels_dir)
	if dir == null:
		return "no levels folder"
	var removed := PackedStringArray()
	for folder in dir.get_directories():
		if folder.begins_with(PREFIX):
			_remove_tree(LevelManager.folder_path(folder))
			removed.append(folder)
	return "removed %s" % str(removed)


static func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file in dir.get_files():
		dir.remove(file)
	for sub in dir.get_directories():
		_remove_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)
