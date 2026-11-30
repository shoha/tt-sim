class_name WallTool
extends ToolDescriptor

## The Wall tool: a drag across the ground lays a side of a dry-stone wall or a post and rail
## fence, and the next drag from its end carries on; Ctrl+click removes one (WallBrush does the
## gesture, WallEditor the edit, AuthoredWalls the nodes). The geometry is the shared procgen
## module's wall and fence recipes (WallGeometry, docs/systems/walls.md). Its pane is
## WallToolPane. A dressed Blender map's ground is the GLB's, so there the tool is disabled with
## a tooltip saying why, as Paint is. A play brush too: the GM's Events pane lists it with the
## kind tiles, and what it lays reaches every peer as a "walls" live edit (LiveEditCodec).

const ID := &"wall"
const LABEL := "Wall"
const UNAVAILABLE_TOOLTIP := "Wall: not on a Blender map, whose ground is the map file's"
## Set on the map's AuthoredWalls once its warm-up has started (prepare).
const WARM_META := &"tt_wall_warm"


func _init() -> void:
	id = ID
	label = LABEL
	summary = "Build a stone wall, a fence or a street of buildings."
	icon = "wall"
	brush_mode = WallBrush
	on_rail = false
	hub = BuildTool.ID
	contexts = AUTHORING | PLAY
	unavailable_tooltip = UNAVAILABLE_TOOLTIP
	help = [
		[
			"Left Drag (Wall)",
			"Lay a side of a wall or fence; start the next drag at its end to carry on",
		],
		["Close (Wall)", "End a drag at the first end of an open wall to close the loop"],
		[
			"Left Drag (Street)",
			"Drag along the street's line: varied buildings with their doors to it"
		],
		[
			"Q / E, R (Street)",
			"Q and E pick the side (left, right, both); R mixes the buildings afresh"
		],
		["Ctrl + Click (Wall)", "Remove the wall under the cursor"],
		[
			"Click a street",
			"Pick it; the pane then offers to dress it with furnishings or split it into separate buildings",
		],
		[
			"Split (picked street)",
			"Replace the street with one Building per house, to move or restyle one by one",
		],
		["Escape (picked street)", "Let go of the street"],
	]


## The tool's mode on `brush`.
static func of(brush: BrushTool) -> WallBrush:
	return brush.mode_for(ToolRegistry.find(ID)) as WallBrush


## As the tool opens: warm() (the map's first refresh has normally started it already).
func prepare(controller: AuthoringController) -> void:
	warm(controller)


## The rail item (ToolDescriptor.refresh) and, on a map's first refresh (AuthoringController's
## install, under the loading screen), warm(): a first wall laid without opening the tool (a render
## job, a script) or soon after it then finds its materials made (card perf-wall-river). Later
## refreshes (after each edit) find the warm-up started and do nothing more.
func refresh(controller: AuthoringController) -> void:
	super.refresh(controller)
	if can_select(controller):
		warm(controller)


## Once per map: the first wall's masonry (on a worker) and materials (one a frame) warm up now
## (WallWarmup), not in the frame it lands: 32 of a 45-50 ms place frame on the 320 ft bench was
## the materials' shaders, which every map builds again (card perf-wall-river), and the procgen
## doors a stopped precompile left (BootPrecompile.resume). Returns the warm-up started, or null
## (no map, or this map's already ran).
static func warm(controller: AuthoringController) -> WallWarmup:
	if controller.editor == null or not is_instance_valid(controller.map_root):
		return null
	var walls := AuthoredWalls.of_map(controller.map_root)
	if walls.has_meta(WARM_META):
		return null
	walls.set_meta(WARM_META, true)
	# The procgen structure doors a precompile stopped at this map's door left, on a worker behind
	# the open map, not in the first wall's place frame (about 1.2 s; card perf-first-use). Not
	# headless (tests, tools): no frame to spare there, and no compile left running at their quit.
	if DisplayServer.get_name() != "headless":
		BootPrecompile.resume(controller.get_tree().root)
	return WallWarmup.start(walls, controller.document.biome_ids)


## Only where the ground is the document's (a wall follows the document's heights).
func can_select(controller: AuthoringController) -> bool:
	return controller.editor != null and works_on(controller.editor)


func works_on(editor: AuthoringEditor) -> bool:
	return editor.can_paint()


func build_pane(_panel: AuthoringPanel) -> Control:
	return WallToolPane.new()


## The kind and species tiles set the brush's, and pick the tool again, so a brush put down with
## a right click comes back with any tile.
func connect_pane(controller: AuthoringController, pane: Control) -> void:
	var wall_pane := pane as WallToolPane
	if wall_pane == null:
		return
	wall_pane.preset_selected.connect(
		func(value: int) -> void:
			if controller.brush != null:
				of(controller.brush).pick_preset(value)
				controller.pick_tool(ID)
	)
	wall_pane.kind_selected.connect(
		func(value: int) -> void:
			if controller.brush != null:
				of(controller.brush).kind = value
				controller.pick_tool(ID)
	)
	_connect_selection(controller, wall_pane)


## The picked street's bar (card S8): the brush says which street is picked and the bar shows it;
## Split is one call on the brush (one history entry). The brush's mode outlives the pane, so the
## old connections (to a pane that is gone) are dropped first.
func _connect_selection(controller: AuthoringController, pane: WallToolPane) -> void:
	if controller.brush == null:
		return
	var mode := of(controller.brush)
	for link: Dictionary in mode.selection_changed.get_connections():
		mode.selection_changed.disconnect(link["callable"])
	mode.selection_changed.connect(
		func(wall_id: int) -> void:
			if controller.brush != null and controller.brush.editor != null:
				SettlementBarLink.show(pane, controller.brush.editor, wall_id)
			else:
				pane.show_selection(null)
	)
	SettlementBarLink.connect_pane(controller, mode, pane)
	pane.split_requested.connect(
		func() -> void:
			if controller.brush == null or controller.brush.editor == null:
				return
			if mode.split_selected(controller.brush.editor) < 0:
				controller.brush.refused.emit(mode.message())
	)
	pane.done_requested.connect(mode.deselect)
