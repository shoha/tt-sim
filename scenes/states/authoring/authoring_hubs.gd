class_name AuthoringHubs
extends RefCounted

## The authoring rail's navigation, kept apart from authoring_panel.gd: which pane a rail press, a
## tool's key or a pane's own button shows, and the hubs' top tabs.
##
## Four rail tools are hubs whose card has top tabs (SegmentedTabs): Place, Paint, Water and Build
## (ToolDescriptor.hub and tabs). A tab shows its tool's own pane and picks its brush exactly as a
## rail item does, so every tool id, brush mode and pane is the same whichever way it is reached.
## A rail press or the tool's key opens the hub's last tab, and the key pressed again steps to the
## next enabled one.
##
## The panel (AuthoringPanel) owns the drawer, the rail and the pane stack, and keeps the public
## functions its callers use (request_tool, show_tool_pane, pick_rail_tool, select_water_shape),
## which call these. This owns the card's title row, the tab strips, the tab each hub last showed
## and the Water shape its River and Pond tabs stand for, and emits the panel's tool_selected and
## water_shape_selected.

## The hubs' top tabs (SegmentedTabs) by rail id, and the tab each last showed.
var tabs: Dictionary = {}
var last: Dictionary = {}
## The shape Water's River and Pond tabs stand for (WaterBrush.Shape).
var water_shape: int = WaterBrush.Shape.RIVER
## The card's title row (AuthoringTitleRow), which names the tool on show.
var title_row: AuthoringTitleRow

var _panel: AuthoringPanel


func _init(panel: AuthoringPanel) -> void:
	_panel = panel


## Adds the title row and one hidden tab strip per hub to the card (the panel's _on_ready).
func build() -> void:
	title_row = AuthoringTitleRow.new()
	_panel.content_container.add_child(title_row)
	for tool in ToolRegistry.rail_tools(ToolDescriptor.AUTHORING):
		if tool.tabs.is_empty():
			continue
		var strip := SegmentedTabs.new()
		strip.name = String(tool.id).capitalize() + "Tabs"
		strip.visible = false
		for tab in tool.tabs:
			strip.add_tab(StringName(tab["id"]), String(tab["label"]), String(tab["tip"]))
		strip.tab_selected.connect(open_tab.bind(tool.id))
		_panel.content_container.add_child(strip)
		tabs[tool.id] = strip
		last[tool.id] = StringName(tool.tabs[0]["id"])


## Goes to a tool as its rail item does when pressed (AuthoringPanel.request_tool).
func request_tool(id: StringName) -> void:
	if not _panel.is_open:
		return
	var rail_id := ToolRegistry.hub_of(id)
	if not tabs.has(rail_id):
		_panel._on_rail_item_pressed(id)
		return
	last[rail_id] = tab_id_for(rail_id, id)
	if _panel._rail.selected == rail_id:
		# Already on this hub (the Village pane's "Draw a street" goes to Walls): only the tab
		# changes, and the rail item pressed again would close the card.
		open_tab(last[rail_id], rail_id)
	else:
		_panel._on_rail_item_pressed(rail_id)


## Shows the pane of tool `id` with its hub's tabs and the tab marked
## (AuthoringPanel.show_tool_pane).
func show_tool_pane(id: StringName) -> void:
	if id == AuthoringPanel.TOOL_PAINT:
		_panel.ensure_paint_tiles()
	var rail_id := ToolRegistry.hub_of(id)
	show_tabs(rail_id)
	mark_tab(rail_id, id)
	_panel._stack.show_pane(id)


## Picks rail tool `rail_id` as its key does (AuthoringPanel.pick_rail_tool). A disabled rail
## item's key does what a press on it does: it picks nothing and says why (refuse_tool, the
## reason its tooltip gives). A tool the map leaves out (hidden) does nothing at all.
func pick_rail_tool(rail_id: StringName) -> void:
	if not _panel.is_tool_shown(rail_id):
		return
	if not _panel.is_tool_available(rail_id):
		_panel.refuse_tool(rail_id)
		return
	var active := _panel.get_active_tool()
	var again := active != &"" and ToolRegistry.hub_of(active) == rail_id
	if _panel.is_open and _panel._rail != null and _panel._rail.has_item(rail_id):
		_panel._rail.select(rail_id)
	enter_rail(rail_id, again)


## The tab of hub `rail_id` that is showing (&"" for a tool without tabs).
func current_tab(rail_id: StringName) -> StringName:
	var strip: SegmentedTabs = tabs.get(rail_id)
	return strip.selected if strip != null else &""


## Shows only hub `rail_id`'s tabs (&"" or a tool without tabs: none), and names the tool in the
## card's title row (AuthoringTitleRow).
func show_tabs(rail_id: StringName) -> void:
	for id: StringName in tabs:
		(tabs[id] as Control).visible = id == rail_id
	title_row.show_tool(ToolRegistry.find(rail_id) if rail_id != &"" else null)


## Opens rail tool `rail_id`: a plain tool shows its pane and is picked; a hub opens its last tab,
## or with `step` the next enabled one (and its first enabled one when the last is disabled).
func enter_rail(rail_id: StringName, step: bool) -> void:
	var strip: SegmentedTabs = tabs.get(rail_id)
	if strip == null:
		show_tabs(rail_id)
		if rail_id == AuthoringPanel.TOOL_PAINT:
			_panel.ensure_paint_tiles()
		_panel._stack.show_pane(rail_id)
		_panel.tool_selected.emit(rail_id)
		return
	var tab_id: StringName = last[rail_id]
	if step or strip.tab(tab_id).disabled:
		tab_id = strip.next_enabled(tab_id)
	open_tab(tab_id, rail_id)


## Shows tab `tab_id` of hub `rail_id` and picks its tool as the old rail item did: Water's River
## and Pond set the brush's shape, any other tab selects its tool.
func open_tab(tab_id: StringName, rail_id: StringName) -> void:
	var tab := tab_of(rail_id, tab_id)
	if tab.is_empty():
		return
	last[rail_id] = tab_id
	show_tabs(rail_id)
	(tabs[rail_id] as SegmentedTabs).select(tab_id)
	var tool_id := StringName(tab["tool"])
	if tool_id == AuthoringPanel.TOOL_PAINT:
		_panel.ensure_paint_tiles()
	_panel._stack.show_pane(tool_id)
	_quiet_header(tool_id)
	if tab.has("shape"):
		water_shape = int(tab["shape"])
		if _panel.water_pane != null:
			_panel.water_pane.show_shape(water_shape)
		_panel.water_shape_selected.emit(water_shape)
	else:
		_panel.tool_selected.emit(tool_id)


## Hub `rail_id`'s tab `tab_id` as the descriptor declares it, {} when there is none.
func tab_of(rail_id: StringName, tab_id: StringName) -> Dictionary:
	var rail_tool := ToolRegistry.find(rail_id)
	if rail_tool != null:
		for tab in rail_tool.tabs:
			if StringName(tab["id"]) == tab_id:
				return tab
	return {}


## The id of the tab of hub `rail_id` that runs tool `tool_id`, preferring the River or Pond tab
## that matches the Water shape, or &"" when there is none.
func tab_id_for(rail_id: StringName, tool_id: StringName) -> StringName:
	var rail_tool := ToolRegistry.find(rail_id)
	if rail_tool == null:
		return &""
	var found: StringName = &""
	for tab in rail_tool.tabs:
		if StringName(tab["tool"]) != tool_id:
			continue
		if found == &"":
			found = StringName(tab["id"])
		if tab.has("shape") and int(tab["shape"]) == water_shape:
			return StringName(tab["id"])
	return found


## Marks the tab of hub `rail_id` for tool `tool_id` as the one showing, without a signal.
func mark_tab(rail_id: StringName, tool_id: StringName) -> void:
	var tab_id := tab_id_for(rail_id, tool_id)
	if tab_id == &"":
		return
	last[rail_id] = tab_id
	(tabs[rail_id] as SegmentedTabs).select(tab_id)


## Water's tabs follow a shape picked another way (Tab on the board), without a signal.
func select_water_shape(shape: int) -> void:
	water_shape = shape
	if _panel.water_pane != null:
		_panel.water_pane.show_shape(shape)
	var strip: SegmentedTabs = tabs.get(AuthoringPanel.TOOL_WATER)
	if strip == null or strip.selected == BridgeTool.ID:
		return
	mark_tab(AuthoringPanel.TOOL_WATER, AuthoringPanel.TOOL_WATER)


## A tab's pane keeps its summary line but not its title: the tab above it is the title ("Walls"
## over a pane headed "Wall" read as two names for one thing, and the line is height a 720p card
## needs).
func _quiet_header(tool_id: StringName) -> void:
	var pane: Control = _panel._stack.get_pane(tool_id)
	if pane == null:
		return
	for header: Node in pane.find_children("*", "MenuHeader", true, false):
		(header as MenuHeader).title_label.visible = false
