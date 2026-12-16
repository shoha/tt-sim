class_name EventsPane
extends VBoxContainer

## The GM's Events pane: the Visuals drawer's "events" rail item (LevelEditPanel), so it is the
## GM's alone; players never see the drawer. It changes the map for everyone at the table,
## live and undoable (UI_TASTE I4), with the map-building brushes that exist in play
## (ToolRegistry.tools(ToolDescriptor.PLAY)). PlayEvents arms and puts away the brush and tells
## the pane what to show; the pane owns no map state.
##
## Brushes are the building rail's hubs, by their names and icons: Biome,
## Place, Sculpt, Paint, Water and Build, each a tile that arms the hub's first play tool (Place
## arms Thin / Clear, Build arms Walls). A hub with two play tools (Water and Bridge, Walls and
## Buildings) shows a kind switch at the top of its controls (hub_switches). Fire, the rail's
## seventh hub, has one entry only: the Start a fire preset (FIRE_IN_PRESETS), so no second fire
## stands beside it; the Fire brush keeps its descriptor and controls for its shortcut.
##
## Layout, top down: the header (its subtitle says what the pane does; how to work and undo
## is the picked brush's gesture line and the hint bar's, so no intro repeats them), a
## notice line for a map that takes no live edits (a Blender map without a document,
## LiveEdits.refusal), the Brushes tiles, then the picked brush's own controls, built from
## the authoring panes'
## parts: the Sculpt tiles (AuthoringPanel.SCULPT_TILES), the palette biome and surface tiles
## (thumbnails and labels as AuthoringPanel draws them), FireToolPane, WaterToolPane and
## BridgeToolPane as they are (their own headers hidden: the tile above names the brush), and
## one Advanced
## foldout with the exact size and strength. The presets with spectacle (EventPresets: a bridge
## dropping, trees toppling, a fire) have their own field above Brushes, under
## EventPresets.HEADING, one row of three; the picked tool's controls stand directly under its
## own field (show_tool moves them), so a picked preset's gesture line, and Topple's and the
## fire's Advanced size, sit under the preset tiles rather
## than two rows away under the Brushes grid. While the map takes events but has no bridge, a
## caption under the preset tiles says so (NO_BRIDGE): a disabled tile alone would read as one
## at rest.
##
## The preset and Brushes tiles toggle: pressing the armed one's tile again puts it away, so
## they are multi-select TileRows kept to one pressed tile across both by hand. A preset put
## away takes its controls with it (PlayEvents forgets the pick), so the pane is as fresh;
## a brush put away keeps its controls, whose picks arm it again.
##
## Spacing (UI_TASTE S4): a group's heading has more room above it than below. The groups,
## and a brush's gesture line and its own tiles' heading, stand BoxContainerSpaced apart
## (SPACE_3); every heading sits SPACE_1 above its tiles (TileField).

## A preset or Brushes tile was pressed: `on` picks the tool, off puts it away.
signal tool_toggled(tool_id: StringName, on: bool)
signal sculpt_selected(op: int)
signal biome_selected(biome_id: String)
signal paint_selected(surface: String)
## A Fire shape tile was picked (FireBrush.Shape), or an intensity tile: its mask byte
## (FireBrush.EMBERS, FLAMES or BLAZE).
signal fire_shape_selected(shape: int)
signal fire_intensity_selected(intensity: int)
signal water_shape_selected(shape: int)
## A Start a fire shape tile was picked (IgniteMode.Shape).
signal ignite_shape_selected(shape: int)
signal water_depth_selected(depth: int)
signal water_speed_changed(speed: float)
signal bridge_kind_selected(kind: int)
signal wall_kind_selected(kind: int)
signal wall_preset_selected(preset: int)
signal structure_selected(ref: String)
signal structure_reroll_requested
signal brush_size_changed(radius: float)
signal brush_strength_changed(flow: float)

const TITLE := "Events"
const SUMMARY := "Change the map for everyone at the table."
## The caption under the preset tiles while Drop bridge has no bridge to drop.
const NO_BRIDGE := "No bridge on this map"
## The rail hub Brushes leave out: its one entry in play is the Start a fire preset.
const FIRE_IN_PRESETS := FireTool.ID
const TOOL_TILE_SIZE := Vector2(64, 56)
## A Happenings tile: a Brushes tile with room for a two-line name.
const PRESET_TILE_SIZE := Vector2(64, 72)
const TOOL_COLUMNS := 3
const BIOME_COLUMNS := 3
## Each brush's gesture line. Water and Bridge show theirs in place of their authoring panes'
## paragraph, which repeats the hint bar's keys at length.
const TOOL_HINTS := {
	BiomeTool.ID: "Pick a biome, then drag on the board; linger to thicken it.",
	ThinTool.ID: "Drag to thin trees and plants out; hold Ctrl as you press to clear the ground.",
	SculptTool.ID:
	"Drag to shape the ground; linger to build. Hold Ctrl as you press to lower, Shift to smooth.",
	PaintTool.ID: "Pick a surface, then drag on the board. Hold Ctrl as you press to erase paint.",
	FireTool.ID:
	(
		"Drag to lay fire; it keeps burning and never spreads, trees under it burn to snags and"
		+ " the ground to ash. Hold Ctrl as you press to put it out; the ash stays. Tab: area or"
		+ " line."
	),
	WaterTool.ID:
	(
		"Draw a river from where the water comes to where it goes, or paint a pond."
		+ " Hold Ctrl as you press to erase water."
	),
	BridgeTool.ID:
	"Drag a line across a river or pond, bank to bank. Hold Ctrl and click a crossing to remove it.",
	WallTool.ID:
	(
		"Drag along the ground to lay a stone wall or a fence; start the next drag at its end to carry"
		+ " on. A street is dragged along its line; Q and E pick the side, R mixes it afresh."
		+ " Hold Ctrl and click one to remove it."
	),
	StructureTool.ID:
	"Pick a building, then click the board, or drag out a corner to size it. Keys: the bar below.",
	EventPresets.COLLAPSE: "Click a bridge: it breaks and falls into the water for everyone.",
	EventPresets.TOPPLE:
	"Click in a forest: the marked trees fall away from the click. Drag out for a wider stand.",
	EventPresets.IGNITE:
	(
		"Path: draw the line the fire runs along. Circle: click in a forest, and fire spreads"
		+ " out from the click; drag out for a wider fire. It leaves ash. Tab switches the shape."
	),
}
## Start a fire's Shape tiles (ShapeField: the line shape first), each tooltip saying what its
## shape does; the path's begins "Draw a ..." as the line tools' do.
const IGNITE_SHAPE_TILES: Array[Dictionary] = [
	{
		"shape": IgniteMode.Shape.PATH,
		"id": &"ignite_path",
		"label": "Path",
		"tooltip": "Draw a fire path: the fire runs along it from where you start",
	},
	{
		"shape": IgniteMode.Shape.CIRCLE,
		"id": &"ignite_circle",
		"label": "Circle",
		"tooltip": "Click in a forest: the fire spreads out from the click",
	},
]
## The Advanced size row: the brush's Size, or a fire path's Width (its half-width, meters).
const SIZE_ROW := {"label": "Size", "low": "Small", "high": "Large"}
const WIDTH_ROW := {"label": "Width", "low": "Narrow", "high": "Wide"}

var palette_root: String = PaletteLibrary.DEFAULT_ROOT
var preset_field: TileField
## The caption under the preset tiles (NO_BRIDGE), shown by set_available.
var preset_note: Label
## The pane's row that holds preset_note, inset so the note stands under the Drop bridge tile.
var preset_note_row: NoteRow
var tool_field: TileField
var notice: Label
var biome_field: TileField
var sculpt_field: TileField
## Paint tiles by role (AuthoringPanel.PAINT_GROUPS), filled on first show (ensure_paint_tiles).
var paint_fields: Dictionary = {}
var fire_pane: FireToolPane
var water_pane: WaterToolPane
var bridge_pane: BridgeToolPane
var wall_pane: WallToolPane
## The Building brush's tiles, built on first use (show_tool or this property): 101 structure
## thumbnails, about a second of the first authoring open's first frame for a pane authoring never
## shows (the game map's play drawer is built in authoring too; perfaudit F-system-2).
var structure_pane: StructureToolPane:
	get:
		_ensure_structure_options()
		return _structure_pane
## Start a fire's Shape field (IGNITE_SHAPE_TILES), and the shape it shows.
var ignite_shape_field: TileField
var ignite_shape: int = IgniteMode.Shape.CIRCLE

## Each hub with two play tools' kind switch (hub tile id -> TileField), at the top of the
## options while one of its tools is shown.
var hub_switches: Dictionary = {}

var _structure_pane: StructureToolPane = null
## The play tools each Brushes tile stands for (tile id, the hub's first play tool -> ids).
var _hub_tools: Dictionary = {}
## The tool whose controls show (show_tool), so the lit hub tile puts it away when pressed.
var _shown_tool: StringName = &""
## Each brush's controls by tool id; only the picked brush's show, in _options_holder.
var _options: Dictionary = {}
var _options_holder: VBoxContainer
var _advanced: Foldout
var _size_row: PropertyRow
var _strength_row: PropertyRow
var _paint_surfaces: Array[String] = []


func _init() -> void:
	name = "EventsPane"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme_type_variation = &"BoxContainerSpaced"


func _ready() -> void:
	var header := MenuHeader.new()
	header.name = "EventsHeader"
	header.setup(TITLE, SUMMARY)
	add_child(header)
	notice = _caption("EventsNotice", "")
	notice.visible = false
	add_child(notice)
	preset_field = _tiles_field("EventsPresetField", EventPresets.HEADING, EventPresets.all())
	# Each Happenings name stands at least 12 px from its rim ("Topple trees" would stand about
	# 5 px from it), on two lines, so the three stand as three equal tiles in one row (a
	# one-line fit takes two columns and leaves an empty cell).
	preset_field.tiles.label_side_pad = 12.0
	preset_field.tiles.wrap_labels = true
	preset_field.tiles.tile_min_size = PRESET_TILE_SIZE
	preset_field.tiles.columns = EventPresets.all().size()
	add_child(preset_field)
	preset_note = _caption("EventsPresetNote", NO_BRIDGE)
	# A status, not a heading: a step quieter than "Happenings" and "Brushes". It is Drop
	# bridge's own reason, under its tile and as wide (else it reads as the row's).
	preset_note.theme_type_variation = &"CaptionQuiet"
	preset_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	preset_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Its own row rather than a MarginContainer: an inset from the theme's margins would be a
	# theme override (test_ui_theme_bypass), and the theme pads every side of one.
	preset_note_row = NoteRow.new()
	preset_note_row.name = "EventsPresetNoteRow"
	preset_note_row.add_child(preset_note)
	add_child(preset_note_row)
	_show_preset_note(false)
	# Placed from the Drop bridge tile itself, not from a row position (under the last tile it
	# would read as Start a fire's): any move or resize of the tile, its row or the note's row.
	var drop := preset_field.tiles.get_node_or_null(NodePath(String(EventPresets.COLLAPSE)))
	if drop is Control:
		(drop as Control).item_rect_changed.connect(_place_preset_note, CONNECT_DEFERRED)
	preset_field.tiles.item_rect_changed.connect(_place_preset_note, CONNECT_DEFERRED)
	preset_note_row.item_rect_changed.connect(_place_preset_note, CONNECT_DEFERRED)
	tool_field = _tiles_field("EventsToolField", "Brushes", [])
	for hub: Dictionary in brush_hubs():
		var tile_id: StringName = hub.tools[0]
		var rail := hub.hub as ToolDescriptor
		tool_field.tiles.add_tile(tile_id, rail.label, rail.icon, rail.summary)
		_hub_tools[tile_id] = hub.tools
	add_child(tool_field)
	_build_options()
	_advanced = _build_advanced()
	add_child(_advanced)
	show_tool(&"")


## The Brushes hubs, in rail order: {hub: the rail's ToolDescriptor, tools: its play tools' ids,
## the hub's own first}, for every rail hub with a play tool but Fire (FIRE_IN_PRESETS). Pure.
static func brush_hubs() -> Array[Dictionary]:
	var hubs: Array[Dictionary] = []
	for rail in ToolRegistry.rail_tools(ToolDescriptor.AUTHORING):
		if rail.id == FIRE_IN_PRESETS:
			continue
		var ids: Array[StringName] = []
		for tool in ToolRegistry.tools(ToolDescriptor.PLAY):
			if ToolRegistry.hub_of(tool.id) == rail.id:
				ids.append(tool.id)
		if not ids.is_empty():
			hubs.append({"hub": rail, "tools": ids})
	return hubs


## The ids of the brushes the pane can show, hub by hub in tile order (a hub's second tool, as
## Bridge, after its first).
func tool_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for tile_id: StringName in _hub_tools:
		ids.append_array(_hub_tools[tile_id])
	return ids


## The Brushes tile that stands for `tool_id` (its hub's), or &"".
func tile_for(tool_id: StringName) -> StringName:
	for tile_id: StringName in _hub_tools:
		if tool_id in _hub_tools[tile_id]:
			return tile_id
	return &""


## Lands keyboard focus on the first tile that can act, presets first (a disabled tile takes no
## focus). Returns whether one took it.
func focus_first() -> bool:
	for field: TileField in [preset_field, tool_field]:
		for tile: Node in field.tiles.get_children():
			var button := tile as Button
			if button != null and not button.disabled and button.focus_mode != FOCUS_NONE:
				button.grab_focus()
				return true
	return false


## The ids of the presets the pane lists, in tile order.
func preset_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for preset in EventPresets.all():
		ids.append(preset.id)
	return ids


## Shows `tool_id`'s controls (&"" for none; a brush or a preset) directly under its own
## field, its tile pressed while `pressed` (it is out, or waits on a pick in its controls).
## A preset's Advanced holds the size alone (no strength: an event has none). Silent.
func show_tool(tool_id: StringName, pressed: bool = true) -> void:
	if tool_id == StructureTool.ID:
		_ensure_structure_options()
	_shown_tool = tool_id
	var lit := tile_for(tool_id)
	for id: StringName in _hub_tools:
		tool_field.tiles.set_tile_on(id, pressed and id == lit)
	for id: StringName in hub_switches:
		var switch := hub_switches[id] as TileField
		switch.visible = id == lit
		if id == lit:
			switch.tiles.select(tool_id)
	for id in preset_ids():
		preset_field.tiles.set_tile_on(id, pressed and id == tool_id)
	for id: StringName in _options:
		(_options[id] as Control).visible = id == tool_id
	var preset := EventPresets.find(tool_id) != null
	# A preset's controls go under the preset tiles' caption, which belongs to the tiles.
	var above: Control = (preset_note_row as Control) if preset else tool_field
	move_child(_options_holder, above.get_index() + 1)
	move_child(_advanced, _options_holder.get_index() + 1)
	var sized := (
		tool_id != &""
		and not tool_id in [WaterTool.ID, BridgeTool.ID, WallTool.ID, StructureTool.ID]
	)
	_advanced.visible = sized and tool_id != EventPresets.COLLAPSE
	_strength_row.visible = not preset
	var path := tool_id == EventPresets.IGNITE and ignite_shape == IgniteMode.Shape.PATH
	_set_size_row(path)
	if tool_id == PaintTool.ID:
		ensure_paint_tiles()
	# An empty holder would still take the pane's gap, leaving the card's foot about 10 px deeper
	# than its sides with no brush armed.
	_options_holder.visible = _options_holder.get_children().any(
		func(child: Node) -> bool: return child is Control and (child as Control).visible
	)


## Selects Start a fire's Shape tile for `shape` (IgniteMode.Shape; -1 leaves it) without
## emitting ignite_shape_selected, and while it is shown its Advanced reads Width for a path.
func select_ignite_shape(shape: int) -> void:
	for tile in IGNITE_SHAPE_TILES:
		if int(tile.shape) == shape:
			ignite_shape = shape
			ignite_shape_field.tiles.select(tile.id)
	var box: Control = _options.get(EventPresets.IGNITE)
	var shown := box != null and box.visible
	_set_size_row(shown and ignite_shape == IgniteMode.Shape.PATH)


## The notice line: `text` says why the map takes no live edits ("" hides it, and with it the
## brushes stay enabled as available_tools() leaves them).
func set_notice(text: String) -> void:
	notice.text = text
	notice.visible = text != ""


## Enables the Presets and Brushes tiles in `available` (tool id -> true) and disables the
## rest, with the reason in `reasons` (tool id -> text), else the tool's unavailable tooltip,
## saying why.
func set_available(available: Dictionary, reasons: Dictionary = {}) -> void:
	var listed: Array[ToolDescriptor] = EventPresets.all().duplicate()
	listed.append_array(ToolRegistry.tools(ToolDescriptor.PLAY))
	for tool in listed:
		var field := preset_field if EventPresets.find(tool.id) != null else tool_field
		var tile := field.tiles.get_node_or_null(NodePath(String(tool.id))) as Button
		if tile == null:
			continue
		var on := bool(available.get(tool.id, false))
		tile.disabled = not on
		# Keyboard focus lands on tiles that can act only (focus_first; the ring is the theme's
		# ink focus ring with its cream gap, over 3:1 on the card's paper).
		tile.focus_mode = FOCUS_ALL if on else FOCUS_NONE
		var why := String(reasons.get(tool.id, tool.unavailable_tooltip))
		if why == "":
			why = tool.summary
		# Through the row, so a refit (the drawer opening) keeps it.
		field.tiles.set_tile_tooltip(tool.id, tool.summary if on else why)
	# Only while the map takes events at all (Topple is open): otherwise the notice says why.
	var takes_events := bool(available.get(EventPresets.TOPPLE, false))
	_show_preset_note(takes_events and not bool(available.get(EventPresets.COLLAPSE, false)))


## Shows or hides the no-bridge note with its row (a shown empty row still takes the pane's gap).
func _show_preset_note(on: bool) -> void:
	preset_note.visible = on
	preset_note_row.visible = on


## Insets the note's row to the Drop bridge tile's left edge and sizes the note to the tile's width,
## both rounded inward, so the note stays under that tile wherever the row puts it.
func _place_preset_note() -> void:
	var drop := preset_field.tiles.get_node_or_null(NodePath(String(EventPresets.COLLAPSE))) as Control
	if drop == null or not preset_note_row.is_inside_tree():
		return
	var row_from_global := preset_note_row.get_global_transform().affine_inverse()
	var into_row := row_from_global * drop.get_global_transform()
	var left := (into_row * Vector2.ZERO).x
	var right := (into_row * Vector2(drop.size.x, 0.0)).x
	var inset := maxf(ceilf(left), 0.0)
	preset_note_row.place(inset, maxf(floorf(right) - inset, 0.0))


## The no-bridge note's row: stands its child `inset` px from its left edge and `width` wide, as
## tall as the child needs at that width (a Label that wraps grows a line).
class NoteRow extends Container:
	var inset := 0.0
	var width := 0.0

	## Moves and sizes the child; a no-op when nothing changed, so a re-sort cannot loop.
	func place(at: float, wide: float) -> void:
		if is_equal_approx(at, inset) and is_equal_approx(wide, width):
			return
		inset = at
		width = wide
		update_minimum_size()
		queue_sort()

	func _get_minimum_size() -> Vector2:
		var tall := 0.0
		for child: Node in get_children():
			if child is Control and (child as Control).visible:
				tall = maxf(tall, (child as Control).get_combined_minimum_size().y)
		return Vector2(inset + width, tall)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_SORT_CHILDREN:
			for child: Node in get_children():
				if child is Control:
					fit_child_in_rect(child as Control, Rect2(inset, 0.0, width, size.y))


## Shows the brush's size and strength in the Advanced rows, without signals.
func set_brush_values(radius: float, flow: float) -> void:
	_size_row.set_value_no_signal(radius)
	_strength_row.set_value_no_signal(flow)


## The picked Paint surface, or "" before the tiles are built and none is picked.
func paint_surface() -> String:
	for field: TileField in paint_fields.values():
		var surface := AuthoringPanel.paint_tile_surface(field.tiles.selected)
		if surface != "":
			return surface
	return ""


## Builds the Paint tiles once (each costs a texture decode, so not before Paint is shown),
## the Built group first and its first path picked, as the authoring pane starts.
func ensure_paint_tiles() -> void:
	if not _paint_surfaces.is_empty():
		return
	var surfaces := PaletteLibrary.surfaces(palette_root)
	for group in AuthoringPanel.PAINT_GROUPS:
		var field: TileField = paint_fields[group.role]
		for surface in PaletteLibrary.surfaces_with_role(String(group.role), palette_root):
			field.tiles.add_tile(
				AuthoringPanel.paint_tile_id(surface),
				AuthoringPanel.surface_label(surface),
				"",
				AuthoringPanel.paint_tooltip(surface, String(group.role)),
				SwatchTextures.palette_thumbnail(
					surfaces.get(surface, {}).get("albedo", ""),
					AuthoringPanel.PAINT_THUMB_PX,
					palette_root
				)
			)
			_paint_surfaces.append(surface)
	select_paint_surface(LibraryBindings.paint_default())


## Selects a Paint tile without emitting paint_selected.
func select_paint_surface(surface: String) -> void:
	var id := AuthoringPanel.paint_tile_id(surface)
	for field: TileField in paint_fields.values():
		field.tiles.select(id if field.tiles.has_tile(id) else &"")


## A tile pressed: a hub tile let up puts away whichever of its tools is shown (its second, as
## Bridge, included).
func _on_tool_tile(id: StringName, on: bool) -> void:
	if not on and _hub_tools.has(id) and _shown_tool in _hub_tools[id]:
		tool_toggled.emit(_shown_tool, false)
		return
	tool_toggled.emit(id, on)


## A hub's kind switch picked one of its tools: arms it (PlayEvents swaps the brush).
func _on_hub_switch(id: StringName) -> void:
	if id != &"" and id != _shown_tool:
		tool_toggled.emit(id, true)


## A toggling tile field of `tools` (presets or brushes) under `caption`.
func _tiles_field(node_name: String, caption: String, tools: Array[ToolDescriptor]) -> TileField:
	var field := TileField.new()
	field.name = node_name
	field.caption = caption
	field.tiles.multi_select = true
	field.tiles.tile_min_size = TOOL_TILE_SIZE
	field.tiles.columns = TOOL_COLUMNS
	for tool in tools:
		field.tiles.add_tile(tool.id, tool.label, tool.icon, tool.summary)
	field.tiles.tile_toggled.connect(_on_tool_tile)
	return field


func _build_options() -> void:
	var holder := VBoxContainer.new()
	holder.name = "EventsOptions"
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.theme_type_variation = &"BoxContainerSpaced"
	add_child(holder)
	_options_holder = holder
	for tile_id: StringName in _hub_tools:
		var ids: Array = _hub_tools[tile_id]
		if ids.size() < 2:
			continue
		var switch := TileField.new()
		switch.name = "Events" + String(tile_id).to_pascal_case() + "KindField"
		switch.caption = "Kind"
		switch.tiles.tile_min_size = TOOL_TILE_SIZE
		switch.tiles.columns = TOOL_COLUMNS
		for id: StringName in ids:
			var tool := ToolRegistry.find(id)
			switch.tiles.add_tile(id, tool.label, tool.icon, tool.summary)
		switch.tiles.selection_changed.connect(_on_hub_switch)
		switch.visible = false
		holder.add_child(switch)
		hub_switches[tile_id] = switch
	var listed: Array[ToolDescriptor] = EventPresets.all().duplicate()
	listed.append_array(ToolRegistry.tools(ToolDescriptor.PLAY))
	for tool in listed:
		if tool.id == StructureTool.ID:
			continue  # built on first use (structure_pane)
		var box := _build_tool_options(tool.id)
		if box != null:
			holder.add_child(box)
			_options[tool.id] = box


## Builds the Building brush's options into the holder, hidden, the first time they are needed.
func _ensure_structure_options() -> void:
	if _structure_pane != null or _options_holder == null:
		return
	var box := _build_tool_options(StructureTool.ID)
	box.visible = false
	_options_holder.add_child(box)
	_options[StructureTool.ID] = box


func _build_tool_options(tool_id: StringName) -> Control:
	match tool_id:
		FireTool.ID:
			# No panel: the pane's own Advanced holds the size and strength.
			fire_pane = FireToolPane.new()
			fire_pane.get_node("FireHeader").visible = false
			(fire_pane.get_node("FireHint") as Label).text = String(TOOL_HINTS[tool_id])
			fire_pane.shape_selected.connect(fire_shape_selected.emit)
			fire_pane.intensity_selected.connect(fire_intensity_selected.emit)
			return fire_pane
		WaterTool.ID:
			water_pane = WaterToolPane.new(true)
			water_pane.get_node("WaterHeader").visible = false
			(water_pane.get_node("WaterHint") as Label).text = String(TOOL_HINTS[tool_id])
			water_pane.shape_selected.connect(water_shape_selected.emit)
			water_pane.depth_selected.connect(water_depth_selected.emit)
			water_pane.speed_changed.connect(water_speed_changed.emit)
			water_pane.width_changed.connect(
				func(width: float) -> void: brush_size_changed.emit(width * 0.5)
			)
			return water_pane
		BridgeTool.ID:
			bridge_pane = BridgeToolPane.new()
			bridge_pane.get_node("BridgeHeader").visible = false
			(bridge_pane.get_node("BridgeHint") as Label).text = String(TOOL_HINTS[tool_id])
			bridge_pane.kind_selected.connect(bridge_kind_selected.emit)
			return bridge_pane
		WallTool.ID:
			wall_pane = WallToolPane.new()
			wall_pane.get_node("WallHeader").visible = false
			(wall_pane.get_node("WallHint") as Label).text = String(TOOL_HINTS[tool_id])
			wall_pane.kind_selected.connect(wall_kind_selected.emit)
			wall_pane.preset_selected.connect(wall_preset_selected.emit)
			return wall_pane
		StructureTool.ID:
			var made := StructureToolPane.new()
			made.get_node("StructureHeader").visible = false
			(made.get_node("StructureHint") as Label).text = String(TOOL_HINTS[tool_id])
			made.structure_selected.connect(structure_selected.emit)
			made.reroll_requested.connect(structure_reroll_requested.emit)
			_structure_pane = made
			return made
	var box := VBoxContainer.new()
	box.name = String(tool_id).to_pascal_case() + "Options"
	# The gesture line belongs to the group under it (S2), but its tiles' heading still has
	# more room above than below (S4).
	box.theme_type_variation = &"BoxContainerSpaced"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_caption(box.name + "Hint", String(TOOL_HINTS.get(tool_id, ""))))
	match tool_id:
		BiomeTool.ID:
			biome_field = _biome_field()
			box.add_child(biome_field)
		SculptTool.ID:
			sculpt_field = _sculpt_field()
			box.add_child(sculpt_field)
		EventPresets.IGNITE:
			ignite_shape_field = ShapeField.build(
				"IgniteShapeField", IGNITE_SHAPE_TILES[0], IGNITE_SHAPE_TILES[1]
			)
			ignite_shape_field.tiles.select(&"ignite_circle")
			ignite_shape_field.tiles.selection_changed.connect(_on_ignite_shape_tile)
			box.add_child(ignite_shape_field)
		PaintTool.ID:
			for group in AuthoringPanel.PAINT_GROUPS:
				var field := TileField.new()
				field.name = "EventsPaint" + String(group.caption) + "Field"
				field.caption = String(group.caption)
				field.tiles.photo_icons = true
				field.tiles.tile_min_size = AuthoringPanel.PAINT_TILE_SIZE
				field.tiles.columns = AuthoringPanel.PAINT_COLUMNS
				field.tiles.selection_changed.connect(_on_paint_tile.bind(field.tiles))
				box.add_child(field)
				paint_fields[group.role] = field
	return box


func _biome_field() -> TileField:
	var field := TileField.new()
	field.name = "EventsBiomeField"
	field.caption = "Biomes"
	field.tiles.photo_icons = true
	field.tiles.tile_min_size = AuthoringPanel.BIOME_TILE_SIZE
	field.tiles.columns = BIOME_COLUMNS
	for biome in PaletteLibrary.biomes(palette_root):
		field.tiles.add_tile(
			StringName(String(biome["id"])),
			AuthoringPanel.short_name(String(biome["name"])),
			"",
			String(biome["name"]),
			BiomeThumbnail.of(biome, AuthoringPanel.BIOME_THUMB_PX, palette_root, true)
		)
	field.tiles.selection_changed.connect(
		func(id: StringName) -> void: biome_selected.emit(String(id))
	)
	return field


func _sculpt_field() -> TileField:
	var field := TileField.new()
	field.name = "EventsSculptField"
	# "Shape", not authoring's "Brush": the field above is the Brushes.
	field.caption = "Shape"
	field.tiles.tile_min_size = AuthoringPanel.SCULPT_TILE_SIZE
	field.tiles.columns = AuthoringPanel.SCULPT_TILES.size()
	for tile in AuthoringPanel.SCULPT_TILES:
		field.tiles.add_tile(
			AuthoringPanel.sculpt_tile_id(int(tile.op)),
			String(tile.label),
			String(tile.icon),
			String(tile.tooltip)
		)
	field.tiles.select(AuthoringPanel.sculpt_tile_id(HeightBrush.RAISE))
	field.tiles.selection_changed.connect(
		func(id: StringName) -> void:
			var op := AuthoringPanel.sculpt_tile_op(id)
			if op >= 0:
				sculpt_selected.emit(op)
	)
	return field


func _on_paint_tile(id: StringName, source: TileRow) -> void:
	# One selection across the groups, as in the authoring pane.
	for field: TileField in paint_fields.values():
		if field.tiles != source:
			field.tiles.select(&"")
	var surface := AuthoringPanel.paint_tile_surface(id)
	if surface != "":
		paint_selected.emit(surface)


func _on_ignite_shape_tile(id: StringName) -> void:
	for tile in IGNITE_SHAPE_TILES:
		if tile.id == id:
			ignite_shape = int(tile.shape)
			_set_size_row(ignite_shape == IgniteMode.Shape.PATH)
			ignite_shape_selected.emit(ignite_shape)


## The Advanced size row as the brush's Size, or with `path` a fire path's Width (its
## half-width, TerrainEvent's 1-6 m).
func _set_size_row(path: bool) -> void:
	var words: Dictionary = WIDTH_ROW if path else SIZE_ROW
	_size_row.label = String(words.label)
	_size_row.hint_low = String(words.low)
	_size_row.hint_high = String(words.high)
	_size_row.min_value = TerrainEvent.MIN_PATH_RADIUS_M if path else BrushTool.MIN_RADIUS
	_size_row.max_value = TerrainEvent.MAX_PATH_RADIUS_M if path else BrushTool.MAX_RADIUS


## The exact size and strength, values hidden like the authoring panes' Advanced rows.
func _build_advanced() -> Foldout:
	var foldout := Foldout.new()
	foldout.name = "EventsAdvanced"
	foldout.title = "Advanced"
	_size_row = PropertyRow.new()
	_size_row.name = "EventsBrushSize"
	_size_row.label = "Size"
	_size_row.min_value = BrushTool.MIN_RADIUS
	_size_row.max_value = BrushTool.MAX_RADIUS
	_size_row.step = 0.1
	_size_row.value = BrushTool.session_radius
	_size_row.hint_low = "Small"
	_size_row.hint_high = "Large"
	_size_row.formatter = func(value: float) -> String: return "%.1f m" % value
	_size_row.value_changed.connect(func(value: float) -> void: brush_size_changed.emit(value))
	foldout.add_child(_size_row)
	_strength_row = PropertyRow.new()
	_strength_row.name = "EventsBrushStrength"
	_strength_row.label = "Strength"
	_strength_row.min_value = BrushTool.MIN_FLOW
	_strength_row.max_value = BrushTool.MAX_FLOW
	_strength_row.step = 0.05
	_strength_row.value = BrushTool.session_flow
	_strength_row.hint_low = "Gentle"
	_strength_row.hint_high = "Strong"
	_strength_row.value_changed.connect(
		func(value: float) -> void: brush_strength_changed.emit(value)
	)
	foldout.add_child(_strength_row)
	return foldout


func _caption(node_name: String, text: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.theme_type_variation = &"Caption"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label
