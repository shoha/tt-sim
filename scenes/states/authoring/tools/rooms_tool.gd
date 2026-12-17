class_name RoomsTool
extends ToolDescriptor

## The Rooms tool: draws an enclosed floor's rooms, corridors and doorways as shapes, by direct
## gestures on the map (RoomGesture says which press makes what, RoomBrush runs them, RoomEditor
## makes the edits; docs/systems/rooms.md "The tool"). A tab of the Build hub. On a map without a
## floor its pane offers one action, "Fill the map with rock" (RoomEditor.start_floor: the floor
## at the ground under the map's middle, filled with rock, one undo step); after that the gestures
## are live, and what a press will do is in the bottom hint row (key_hints). Its pane is
## RoomToolPane.

const ID := &"rooms"
const LABEL := "Rooms"


func _init() -> void:
	id = ID
	label = LABEL
	summary = "Carve rooms, corridors and doorways out of the rock."
	icon = "wall"
	brush_mode = RoomBrush
	on_rail = false
	hub = BuildTool.ID
	contexts = AUTHORING
	unavailable_tooltip = "Rooms: not on a Blender map, whose ground is the map file's"
	help = [
		["Left Drag on rock (Rooms)", "Draw a room"],
		["Left Drag on a room's floor (Rooms)", "Draw a corridor, straight along an axis"],
		["Left Drag a wall (Rooms)", "Resize the room"],
		["Click a wall (Rooms)", "Open a doorway there, or close the one there"],
		["Left Drag a room's grip (Rooms)", "Move the room with its doorways"],
		["Click a room (Rooms)", "Pick it; Escape or a right click lets it go"],
		["Delete (picked room)", "Remove the room or corridor; undo brings it back"],
	]


## The tool's mode on `brush`.
static func of(brush: BrushTool) -> RoomBrush:
	return brush.mode_for(ToolRegistry.find(ID)) as RoomBrush


func can_select(controller: AuthoringController) -> bool:
	return controller.editor != null and works_on(controller.editor)


func works_on(editor: AuthoringEditor) -> bool:
	return editor.can_paint()


func build_pane(_panel: AuthoringPanel) -> Control:
	return RoomToolPane.new()


## The hint row's chips: what a press does where the pointer is (RoomBrush.key_chips).
func key_hints(brush: BrushTool) -> Array:
	return of(brush).key_chips()


## The pane's start, style and delete reach the brush's mode and the editor; the mode's changes and
## every history step (an undo can take the floor away) redraw the pane and the hint row, and the
## mode's refusals go to the glass toast. The mode outlives the pane, so the old connections are
## dropped first.
func connect_pane(controller: AuthoringController, pane: Control) -> void:
	var room_pane := pane as RoomToolPane
	if room_pane == null or controller.brush == null:
		return
	var mode := of(controller.brush)
	var show := func() -> void:
		if not is_instance_valid(room_pane) or controller.brush == null:
			return
		var editor := controller.brush.editor
		var has_floor := editor != null and editor.document.rooms != null
		var picked := ""
		if editor != null and mode.selected >= 0:
			picked = "corridor" if mode.selected_is_corridor(editor) else "room"
		room_pane.show_state(has_floor, mode.style, picked)
		if controller.brush.tool != null and controller.brush.tool.id == ID:
			controller.refresh_tool_hints()
	for link: Dictionary in mode.changed.get_connections():
		mode.changed.disconnect(link["callable"])
	for link: Dictionary in mode.refused.get_connections():
		mode.refused.disconnect(link["callable"])
	mode.changed.connect(show)
	mode.refused.connect(
		func(reason: String) -> void:
			if controller.brush != null:
				controller.brush.refused.emit(reason)
	)
	if not controller.history.changed.is_connected(show):
		controller.history.changed.connect(show)
	room_pane.tree_exiting.connect(
		func() -> void:
			if controller.history.changed.is_connected(show):
				controller.history.changed.disconnect(show)
	)
	room_pane.start_requested.connect(
		func() -> void:
			var editor := controller.brush.editor if controller.brush != null else null
			if editor == null:
				return
			if not editor.rooms.start_floor(floor_base(editor)):
				controller.brush.refused.emit("Rooms need a map with its own ground.")
			controller.pick_tool(ID)
			show.call()
	)
	room_pane.style_selected.connect(
		func(wall: String) -> void:
			if controller.brush != null and controller.brush.editor != null:
				mode.set_style(controller.brush.editor, wall)
	)
	room_pane.delete_requested.connect(
		func() -> void:
			if controller.brush != null and controller.brush.editor != null:
				mode.delete_selected(controller.brush.editor)
	)
	show.call()


## The base a new floor takes: the derived ground under the map's middle, else 0.
static func floor_base(editor: AuthoringEditor) -> float:
	var s := editor.terra.session() if editor.terra.active() else null
	var y := s.height_at(0.0, 0.0) if s != null else NAN
	return 0.0 if is_nan(y) else y
