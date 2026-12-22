class_name CaveTool
extends ToolDescriptor

## The Cave tool, the Sculpt hub's Cave tab: places and removes snap-fitted cave mouths and
## overhangs (`CaveBrush`, `CaveEditor`, `CaveOverhangCollar` + `TerraCore.HOLE` kind 20).

const ID := &"cave"
const LABEL := "Cave"
const UNAVAILABLE_TOOLTIP := "Cave: not on a Blender map, whose ground is the map file's"


func _init() -> void:
	id = ID
	label = LABEL
	summary = "Carve cave mouths and overhangs into hillsides."
	icon = "landform-gorge"
	brush_mode = CaveBrush
	on_rail = false
	hub = SculptTool.ID
	contexts = AUTHORING
	unavailable_tooltip = UNAVAILABLE_TOOLTIP
	edits_ground = true
	help = [
		["Left Drag (Cave)", "Carve a cave mouth and aim its chamber into a hillside"],
		["Q / E (Cave)", "Turn the cave mouth direction"],
		["Right Click / Delete (Cave)", "Remove the cave under the pointer"],
	]


## The tool's mode on `brush`.
static func of(brush: BrushTool) -> CaveBrush:
	return brush.mode_for(ToolRegistry.find(ID)) as CaveBrush


func can_select(controller: AuthoringController) -> bool:
	return controller.editor != null and works_on(controller.editor)


func works_on(editor: AuthoringEditor) -> bool:
	return editor.can_sculpt() and ground_editable(editor)


func build_pane(_panel: AuthoringPanel) -> Control:
	return CaveToolPane.new()


func connect_pane(controller: AuthoringController, pane: Control) -> void:
	var cave_pane := pane as CaveToolPane
	if cave_pane == null or controller.brush == null:
		return
	var mode := of(controller.brush)
	cave_pane.set_values(mode.width, mode.depth, mode.arch_height)
	var gm := controller.game_map()
	if gm != null:
		cave_pane.set_cutaway_state(gm.cutaway_view)
		var on_cutaway := func(enabled: bool) -> void:
			if is_instance_valid(cave_pane):
				cave_pane.set_cutaway_state(enabled)
		gm.cutaway_view_changed.connect(on_cutaway)
		cave_pane.tree_exiting.connect(
			func() -> void:
				if is_instance_valid(gm) and gm.cutaway_view_changed.is_connected(on_cutaway):
					gm.cutaway_view_changed.disconnect(on_cutaway)
		)
	var on_mode := func() -> void:
		if is_instance_valid(cave_pane):
			cave_pane.set_values(mode.width, mode.depth, mode.arch_height)
	mode.params_changed.connect(on_mode)
	cave_pane.tree_exiting.connect(
		func() -> void:
			if mode.params_changed.is_connected(on_mode):
				mode.params_changed.disconnect(on_mode)
	)
	cave_pane.params_changed.connect(
		func(w: float, d: float, arch: float) -> void:
			mode.width = w
			mode.depth = d
			mode.arch_height = arch
			controller.pick_tool(ID)
	)
	cave_pane.cutaway_toggled.connect(
		func(enabled: bool) -> void:
			var map := controller.game_map()
			if map != null:
				map.cutaway_view = enabled
	)
