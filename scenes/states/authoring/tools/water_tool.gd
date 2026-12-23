class_name WaterTool
extends ToolDescriptor

## The Water tool: rivers drawn the way they flow and ponds painted as areas, carved into the
## map's own ground, and Ctrl to erase (WaterBrush does the gestures, the terrain core the water:
## TerraEditor's water hooks). Its pane is WaterToolPane, which AuthoringPanel builds and
## relays. On a dressed Blender map, whose ground is the GLB's, and on an older map whose ground
## and water are fixed (TerraEditor.fixed_reason), the tool is unavailable (works_on()), River and
## Pond are disabled with a tooltip saying why (AuthoringPanel.set_water_available), as the other
## ground tools are, and no Water press is taken there; the hub stays open for its Crossing tab
## while the map has water to cross (the Bridge tool, which edits crossings, not water).

const ID := &"water"
const LABEL := "Water"
const UNAVAILABLE_TOOLTIP := "Water: not on a Blender map, whose ground is the map file's"


func _init() -> void:
	id = ID
	label = LABEL
	summary = "Rivers, streams and ponds."
	icon = "droplet"
	brush_mode = WaterBrush
	shortcut = KEY_H  # H for H2O (W is the camera's)
	contexts = AUTHORING | PLAY
	# River and Pond are the one tool's two shapes; Crossing is the Bridge tool.
	tabs = [
		{
			"id": &"river",
			"label": "River",
			"tool": ID,
			"shape": WaterBrush.Shape.RIVER,
			"tip":
			"River: draw it the way it flows, always downhill; a steep drop makes a waterfall",
		},
		{
			"id": &"pond",
			"label": "Pond",
			"tool": ID,
			"shape": WaterBrush.Shape.POND,
			"tip": "Pond: paint a pond or a lake, still water in a basin",
		},
		{
			"id": BridgeTool.ID,
			"label": "Crossing",
			"tool": BridgeTool.ID,
			"tip": "Crossing: a bridge, stepping stones, an arch or a ford over water",
		},
	]
	unavailable_tooltip = UNAVAILABLE_TOOLTIP
	edits_ground = true
	help = [
		["Left Drag (Water)", "River: draw it the way it flows. Pond: paint its area"],
		[
			"Waterfall",
			(
				"A river over a steep drop falls there by itself. Sculpting never makes or moves"
				+ " a fall: erase the river and draw it again"
			),
		],
		["Dry channel", "Erased water leaves its channel: Sculpt's Smooth fills it"],
	]


## The tool's mode on `brush`.
static func of(brush: BrushTool) -> WaterBrush:
	return brush.mode_for(ToolRegistry.find(ID)) as WaterBrush


## Where water can be carved (the map's ground is the document's).
func can_select(controller: AuthoringController) -> bool:
	return controller.editor != null and works_on(controller.editor)


func works_on(editor: AuthoringEditor) -> bool:
	return editor.can_sculpt() and ground_editable(editor)


## The falls material and the flow carrier's build now, so the first waterfall drawn and the
## first river's swap pay no shader build (P4c-4; the Bridge tool warms its crossing
## materials the same way).
func prepare(_controller: AuthoringController) -> void:
	AuthoredWater.warm_fall_material()
	AuthoredWater.warm_flow_carrier()


## Wires WaterToolPane's Springs & Elevated feature mode & parameter signals directly to WaterBrush
## without modifying AuthoringPanel.
func connect_pane(controller: AuthoringController, pane: Control) -> void:
	var water_pane := pane as WaterToolPane
	if water_pane == null or controller == null or controller.brush == null:
		return
	var mode := of(controller.brush)
	if mode == null:
		return
	water_pane.select_feature_mode(mode.feature_mode)
	water_pane.set_feature_values(
		mode.elevation_offset_m, mode.spring_max_depth_m, mode.waterfall_speed
	)
	water_pane.feature_mode_selected.connect(
		func(feature_mode: int) -> void:
			mode.feature_mode = feature_mode
			controller.pick_tool(ID)
	)
	water_pane.elevation_offset_changed.connect(
		func(offset_m: float) -> void: mode.elevation_offset_m = offset_m
	)
	water_pane.spring_max_depth_changed.connect(
		func(max_depth_m: float) -> void: mode.spring_max_depth_m = max_depth_m
	)
	water_pane.waterfall_speed_changed.connect(func(spd: float) -> void: mode.waterfall_speed = spd)


## The rail item is enabled while the hub has a tab that works: River and Pond where water can be
## carved, Crossing where there is water to cross (the Bridge tool). Where water cannot be
## carved, River and Pond are disabled with the map's reason, so on a map that already has water
## the hub opens on Crossing; with no tab working the item is disabled with that reason.
func refresh(controller: AuthoringController) -> void:
	var editor := controller.editor
	controller.panel.set_water_available(
		works_on(editor), has_water_work_on(editor), unavailable_reason(editor)
	)


## True when the open map can be given water (the Water tool works on it) or already has some
## in its document: the maps the Bridge tool works on.
static func has_water_work(controller: AuthoringController) -> bool:
	return controller.editor != null and has_water_work_on(controller.editor)


## has_water_work() of the map `editor` edits.
static func has_water_work_on(editor: AuthoringEditor) -> bool:
	var carves := editor.can_sculpt() and ground_editable(editor)
	return carves or not editor.document.water_bodies.is_empty()
