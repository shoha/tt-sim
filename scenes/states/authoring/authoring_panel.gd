# gdlint:disable=max-public-methods
class_name AuthoringPanel
extends DrawerContainer

## Authoring mode's tool drawer on the left edge, in detached rail mode: a parchment rail capsule
## of seven tool discs with their words and key chips that stands still, a separate parchment card
## beside it, the map's name in a pebble top left (AuthoringNamePebble, renamed in place on a
## double click) and the session's actions as pebbles top right (AuthoringActions: Undo, Redo,
## Save, Leave). The card's content is the tool's title over one pane per tool. The tools, their
## order, rail items and pane titles come from ToolRegistry (one ToolDescriptor each); the panes of
## the seven original tools are built here (_build_pane), and any other tool brings its own
## (ToolDescriptor.build_pane). Built in code; every interactive Control is named so the
## validation bridge can click it.
##
## Hubs. The rail lists seven tools; four of them are hubs whose card has top tabs
## (SegmentedTabs): Place (Add, Thin / Clear), Paint (Paint, Path), Water (River, Pond, Crossing)
## and Build (Walls, Buildings, Villages). A tab shows its tool's own pane and picks its brush,
## exactly as a rail item does, so every tool id, brush mode and pane is the same whichever way it
## is reached (ToolDescriptor.hub and tabs). A rail press or the tool's key opens the hub's last
## tab, and the key pressed again steps to the next tab. Signals carry tool ids
## (tool_selected(&"bridge")); the rail item that is tinted and pressed is the hub's.
## AuthoringHubs holds this navigation (the tab strips, the title row, the tab each hub last
## showed); the functions here call it.
##
## The panel owns no map state. It relays what the author does as signals to
## AuthoringController and shows what the controller tells it (dirty, undo/redo
## availability). It is also authoring's Escape handler: registered with UIManager for the
## whole session, its request_close() closes the drawer when it is open and otherwise asks
## to leave (the controller prompts when there are unsaved changes).
##
## Tools. Picking a rail item selects that brush (tool_selected; the controller activates
## BrushTool), and picking a tile in a pane selects what it paints or places (biome_selected,
## place_selected), which also re-activates a brush the author had put down with a right
## click. Each pane says its gestures in its header caption and holds nothing else in the
## main flow: size and strength are gestures (Shift+wheel, dwell), and an Advanced foldout
## per brush pane has the exact size and strength rows, values hidden like the Visuals
## drawer's. The active tool's rail item stays tinted while the drawer is closed. Sculpt and
## Paint are disabled, with a tooltip saying why, on a dressed Blender map
## (set_tool_available). A disabled item clicked, or its key pressed, says the same reason
## (tool_refused). The open map's offer (MapOffer, apply_offer) hides the tools it leaves out and
## greys the ones it shows with a reason (an enclosed map: no Water, Fire, Buildings or Villages;
## Biome and Sculpt greyed).
##
## Water: the River and Pond tabs, then Ankle / Waist / Deep tiles with a hint line and
## the Width row; disabled, with a tooltip saying why, on a dressed Blender map
## (set_water_available). Bridge is Water's Crossing tab, its own tool and pane
## (set_bridge_available).
##
## Paint: one TileField per surface role (Built, Ground, Rock) of palette surface swatches,
## one selection across the groups, built once by ensure_paint_tiles() (the controller calls it
## under the loading screen). The Built tiles are ordered for the map (order_paint_tiles): the
## path surfaces of the biomes on it first, then the rest in palette order; until the author
## picks a surface, the first of them is the one selected. AuthoringPaintTiles holds the tiles and
## the surface picked; the Paint functions here call it.

signal save_pressed
signal leave_pressed
signal undo_pressed
signal redo_pressed
signal tokens_pressed
signal templates_pressed
signal remix_pressed
signal export_pressed
signal atmosphere_pressed
signal contours_pressed
signal cutaway_pressed
signal measure_pressed
signal settings_pressed
signal name_changed(new_name: String)
signal biome_selected(biome_id: String)
signal tool_selected(tool_id: StringName)
## The Pick up button of the put-down notice: the tool whose brush was put down.
signal pick_up_requested(tool_id: StringName)
## A Place tile was picked: species `species_key` of palette biome `biome_id`.
signal place_selected(biome_id: String, species_key: String)
## A Sculpt tile was picked: HeightBrush ops, Terrace, Soften, Ramp or Cliff.
signal sculpt_selected(tile: int)
## Sculpt Ramp options changed: width (m), embankment (m), curve mode (0 linear, 1 S-curve).
signal ramp_params_changed(width: float, bank: float, curve: int)
## Sculpt Cliff options changed: drop height (m), width (m), drop side (+1/-1), crispness, scree.
signal cliff_params_changed(
	drop_height: float, width: float, drop_side: float, crispness: float, scree: float
)
## Sculpt Advanced falloff curve (HeightBrush.FALLOFF_*) and noise jitter (0..1) changed.
signal sculpt_falloff_changed(falloff: int, noise: float)
## Sculpt Stamp options changed: kind (TerraSculpt.STAMP_*), radius (m), height (m).
signal stamp_params_changed(stamp_kind: int, radius: float, height: float)
## Sculpt Erosion options changed: talus angle (deg), hydraulic rill share (0..1).
signal erode_params_changed(talus_deg: float, hydraulic: float)
## A Paint tile was picked: palette surface `surface`.
signal paint_selected(surface: String)
## An Advanced row moved: brush radius (meters) or strength (flow multiplier).
signal brush_size_changed(radius: float)
signal brush_strength_changed(flow: float)
## A Water tile was picked: the shape (WaterBrush.Shape) or the depth (WaterBody.Depth).
signal water_shape_selected(shape: int)
signal water_depth_selected(depth: int)
## The Water Advanced flow row moved (WaterBody speed).
signal water_speed_changed(speed: float)
## A Bridge tile was picked: the crossing kind (Crossing.Kind).
signal bridge_kind_selected(kind: int)
## A tool's own pane was built, on its first show (or a tool_pane() request).
signal tool_pane_built(tool_id: StringName, pane: Control)
## A disabled rail tool was clicked or its key pressed: `reason` says why it cannot be used here
## (its tooltip), for an author who cannot hover (touch, keyboard).
signal tool_refused(tool_id: StringName, reason: String)

## The drawer width token (UI_TASTE S5), as the room drawer: at 320 the two-column biome
## tiles' longest labels (Riverside Wetland) ran within a few px of the tile edges at 720p.
## 364 virtual px is about 340 real px in a 1280x720 window; the Wall pane's tiles are the widest
## content (a narrower drawer pushed them a pixel past the name field).
const DRAWER_WIDTH := 364.0
const BIOME_TILE_SIZE := Vector2(64, 74)
const BIOME_THUMB_PX := 36
const BIOME_COLUMNS := 3
## The extra step over a section label after a hint paragraph (AuthoringPanes.section_gap).
const SECTION_ABOVE := 8
const PLACE_TILE_SIZE := Vector2(64, 56)
const PLACE_COLUMNS := 3
## Species size classes the Place picker offers; ground cover is only ever painted.
const PLACE_SIZE_CLASSES := ["large", "medium", "small"]
## The Place pane's caption over the groups it does not lead, on an open map and an enclosed one.
const OTHER_BIOMES := "Other biomes"
const OTHER_PLACES := "Other places"
## The Place pane's note on an enclosed map (offer_place): one line, what a click does.
const PLACE_ENCLOSED_NOTE := "Click a room's floor to place a piece."
## Tile icon per palette species kind; anything else gets PLACE_DEFAULT_ICON.
const PLACE_ICONS := {"tree": "tree", "palm": "tree", "cactus": "tree", "grass": "leaf"}
const PLACE_DEFAULT_ICON := "grain"

## The ids of the seven tools that predate ToolRegistry (their descriptors own them).
const TOOL_BIOME := BiomeTool.ID
const TOOL_THIN := ThinTool.ID
const TOOL_PLACE := PlaceTool.ID
const TOOL_SCULPT := SculptTool.ID
const TOOL_PAINT := PaintTool.ID
const TOOL_WATER := WaterTool.ID
const TOOL_BRIDGE := BridgeTool.ID
## The panes the panel builds itself (_build_pane), when the drawer opens: the controller sets
## their fields during the open. Every other tool's pane is built on first show.
const OWN_PANES := [
	TOOL_BIOME, TOOL_THIN, TOOL_PLACE, TOOL_SCULPT, TOOL_PAINT, TOOL_WATER, TOOL_BRIDGE
]
const ACTION_UNDO := AuthoringChrome.ACTION_UNDO
const ACTION_REDO := AuthoringChrome.ACTION_REDO
const ACTION_SAVE := AuthoringChrome.ACTION_SAVE
const ACTION_LEAVE := AuthoringChrome.ACTION_LEAVE

## Rail tooltips of the tools a map can refuse, from their descriptors.
const PAINT_UNAVAILABLE_TOOLTIP := PaintTool.UNAVAILABLE_TOOLTIP
const WATER_UNAVAILABLE_TOOLTIP := WaterTool.UNAVAILABLE_TOOLTIP
## Paint groups in pane order: palette surface role and caption. The ground leads (the map biome's
## own ground first, AuthoringPaintTiles), then the built paths and the rock.
const PAINT_GROUPS: Array[Dictionary] = [
	{"role": "ground", "caption": "Ground"},
	{"role": "built", "caption": "Built"},
	{"role": "cliff", "caption": "Rock"},
]
const PAINT_TILE_SIZE := Vector2(64, 84)
const PAINT_THUMB_PX := 52
const PAINT_COLUMNS := 3
## The authoring Paint swatch's least size: a one-line name under the picture (the tile grows to
## its picture and name; PaintSwatchWindow shows two whole rows of them over a band).
const PAINT_SWATCH_SIZE := Vector2(64, 60)
## Paint tile ids (and node names) are this prefix plus the palette surface name.
const PAINT_TILE_PREFIX := "paint_"
## The surface the Paint tool starts with: a path is what a new map most often wants. The legacy
## value of the `paint.default` library binding (LibraryBindings.paint_default).
const DEFAULT_PAINT_SURFACE := "dirt_road_packed"
## Sculpt tiles: id (the HeightBrush operation), label, icon, tooltip (SculptTool owns them).
const SCULPT_TILES: Array[Dictionary] = SculptTool.TILES
const SCULPT_TILE_SIZE := Vector2(64, 56)

## Palette root the biome tiles come from; tests point it elsewhere.
var palette_root: String = PaletteLibrary.DEFAULT_ROOT

var name_edit: LineEdit
var biome_field: TileField
var biome_filter: AuthoringPaletteFilter
var place_filter: AuthoringPaletteFilter
var paint_filter: AuthoringPaletteFilter
var sculpt_field: TileField
var sculpt_ramp_options: VBoxContainer
var ramp_profile_tabs: SegmentedTabs
var ramp_width_row: PropertyRow
var ramp_bank_row: PropertyRow
var sculpt_cliff_options: VBoxContainer
var cliff_drop_side_tabs: SegmentedTabs
var cliff_height_row: PropertyRow
var cliff_crispness_row: PropertyRow
var cliff_scree_row: PropertyRow
var cliff_width_row: PropertyRow
var sculpt_falloff_tabs: SegmentedTabs
var sculpt_noise_row: PropertyRow
var sculpt_stamp_options: VBoxContainer
var stamp_kind_field: TileField
var stamp_height_row: PropertyRow
var stamp_radius_row: PropertyRow
var sculpt_erode_options: VBoxContainer
var erode_talus_row: PropertyRow
var erode_hydraulic_row: PropertyRow
var terra_layers_pane: TerraLayersPane
## Place tiles, one TileRow per biome group; ids are "<biome id>|<species key>".
var place_rows: Dictionary = {}
## The Place pane's note over its groups, shown on an enclosed map (offer_place).
var place_note: Label
## Paint tiles: role -> TileField (built by ensure_paint_tiles()).
var paint_fields: Dictionary = {}
## The Paint pane's swatch window, which holds paint_fields (AuthoringPanes.paint).
var paint_window: PaintSwatchWindow
## The Water tool's pane (its tiles and Advanced rows).
var water_pane: WaterToolPane
## The Bridge tool's pane (its kind tiles).
var bridge_pane: BridgeToolPane

var _stack: PaneStack
## The actions top right (AuthoringActions), bottom-right utilities (Measure, Settings) and the
## map's name top left (AuthoringNamePebble).
var _actions: AuthoringActions
var _utilities: HBoxContainer
var _tokens_pebble: Pebble
var _templates_pebble: Pebble
var _remix_pebble: Pebble
var _export_pebble: Pebble
var _atmosphere_pebble: Pebble
var _contour_pebble: Pebble
var _cutaway_pebble: Pebble
var _measure_pebble: Pebble
var _settings_pebble: Pebble
var _atmosphere_card: AuthoringAtmosphereCard
var _tokens_card: AuthoringTokensCard
var _templates_card: AuthoringTemplatesCard
var _name_pebble: AuthoringNamePebble
## The rail's navigation: the hubs' top tabs, the title row and the Water shape (AuthoringHubs).
var _hubs: AuthoringHubs = AuthoringHubs.new(self)
## The Paint pane's tiles and the surface picked (AuthoringPaintTiles).
var _paint: AuthoringPaintTiles = AuthoringPaintTiles.new(self)
## Every Advanced size / strength row, kept in step with the brush.
var _size_rows: Array[PropertyRow] = []
var _strength_rows: Array[PropertyRow] = []
var _place_foldouts: Dictionary = {}
## The "Other biomes" caption in the Place pane: the current biome's group stands above it.
var _place_others: Control
var _active_tool: StringName = &""
var _fit_queued: bool = false
## True while the controller's leave prompt is on screen, so Escape does not stack another.
var _leave_pending: bool = false
## The card a right click puts up while a brush is down (PutDownNotice).
var _put_down: PutDownNotice
## Why each disabled rail tool cannot be used (its tooltip), by id (set_tool_available).
var _refusals: Dictionary = {}
## Searchable text indexes for Biome, Place, and Paint panes (item_id -> searchable string).
var _biome_search: Dictionary = {}
var _place_search: Dictionary = {}
var _paint_search: Dictionary = {}
## Biomes currently offered by Place (empty = all; populated by offer_place for enclosed maps).
var _place_allowed_biomes: Dictionary = {}


func _on_ready() -> void:
	name = "AuthoringPanel"
	edge = DrawerEdge.LEFT
	drawer_width = DRAWER_WIDTH
	tab_width = 44.0
	play_sounds = true
	start_revealed = false
	rail_items = ToolRegistry.rail_items(ToolDescriptor.AUTHORING)
	rail_item_size = AuthoringChrome.RAIL_ITEM_SIZE
	rail_group_gap = AuthoringChrome.RAIL_GROUP_GAP
	rail_discs = true
	rail_detached = true
	# The rail and the card start under the name pebble.
	tab_top_margin = AuthoringChrome.RAIL_TOP
	# A tall pane (Paint, Buildings) scrolls inside about four fifths of the board, not all of it
	# (0.85: at 720p, 0.8 left Buildings only one row and a half).
	max_height_fraction = 0.85

	margin_variation = &"DrawerMarginRoomy"

	_build_name_field()
	_put_down = PutDownNotice.new()
	_put_down.pick_up_requested.connect(func(id: StringName) -> void: pick_up_requested.emit(id))
	content_container.add_child(_put_down)
	_hubs.build()
	_actions = AuthoringActions.new()
	_actions.visible = false
	_actions.action_pressed.connect(_on_action_pressed)
	add_child(_actions)
	_build_utilities()
	_build_atmosphere_card()
	_build_tokens_card()
	_build_templates_card()
	_stack = PaneStack.new()
	_stack.name = "PaneStack"
	_stack.slide_from_right = false
	_stack.bar_in_margin = true
	_stack.more_below_fade = true
	_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content_container.add_child(_stack)
	# A short pane (Sculpt, Water) leaves the board visible below its card instead of a pale slab
	# down the whole edge.
	fit_height = true
	# The card is as tall as the pane on show: it follows a swap and anything that changes the
	# pane's height (a foldout, a filter, the put-down card).
	_stack.pane_changed.connect(func(_id: StringName) -> void: _queue_fit())
	_stack.pane_built.connect(
		func(id: StringName, pane: Control) -> void:
			pane.minimum_size_changed.connect(_queue_fit)
			AuthoringPanes.hide_titles(pane)
			tool_pane_built.emit(id, pane)
	)
	_margin.minimum_size_changed.connect(_queue_fit)
	for tool in ToolRegistry.tools(ToolDescriptor.AUTHORING):
		if tool.brush_mode == null:
			continue  # A hub with no brush (Build): its tabs' tools have the panes.
		if tool.id in OWN_PANES:
			var pane := tool.build_pane(self)
			if pane == null:
				pane = _build_pane(tool)
			pane.minimum_size_changed.connect(_queue_fit)
			AuthoringPanes.hide_titles(pane)
			_stack.add_pane(tool.id, pane)
		else:
			# A tool's own pane (fire's EventsPane, the structure and village tiles and their
			# thumbnails) is built when it is first shown, not in the open's first frame.
			_stack.add_pane_builder(tool.id, _tool_pane_builder.bind(tool))
	_stack.show_pane(TOOL_BIOME, false)
	_hubs.title_row.show_tool(ToolRegistry.find(TOOL_BIOME))

	pane_requested.connect(_on_pane_requested)
	rail_item_refused.connect(refuse_tool)


func _ready() -> void:
	super._ready()
	set_history_state(false, false)
	_place_actions(false)
	resized.connect(_place_actions.bind(false))
	_round_rail()
	_queue_fit()
	var dimmer := CardDimmer.new()
	dimmer.name = "CardDimmer"
	dimmer.card = _panel
	dimmer.rail = _rail_panel
	dimmer.is_open = func() -> bool: return is_open
	add_child(dimmer)


## Asks for the card to be fitted once this frame's changes are in (one fit per frame).
func _queue_fit() -> void:
	if _fit_queued:
		return
	_fit_queued = true
	_fit_to_pane.call_deferred()


func _fit_to_pane() -> void:
	_fit_queued = false
	if not fit_height or _stack == null:
		return
	var pane := _stack.get_pane(_stack.current) if _stack.current != &"" else null
	fit_panel_height(AuthoringChrome.panel_height(_margin, _stack, pane))


## The map's name, a pebble top left (AuthoringNamePebble) whose field opens on a double click or
## Enter. Its field is name_edit; the tooltip and the accessible name say what it is.
func _build_name_field() -> void:
	_name_pebble = AuthoringNamePebble.new()
	_name_pebble.visible = false
	_name_pebble.position = Vector2(AuthoringChrome.EDGE, AuthoringChrome.EDGE)
	name_edit = _name_pebble.name_edit
	name_edit.text_changed.connect(func(text: String) -> void: name_changed.emit(text))
	add_child(_name_pebble)


## Quiet Atmosphere, Measure and Settings pebbles anchored bottom right, flush with
## AuthoringChrome.EDGE and registered in InputHints.FLOORS so the hint bar rests clear above them.
func _build_utilities() -> void:
	_utilities = HBoxContainer.new()
	_utilities.name = "AuthoringUtilities"
	_utilities.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_utilities.theme_type_variation = &"BoxContainerSnug"
	_utilities.visible = false
	_utilities.add_to_group(InputHints.FLOORS)
	for item in AuthoringChrome.UTILITY_ITEMS:
		var id := StringName(item["id"])
		var pebble := Pebble.make(String(item["word"]), String(item["icon"]))
		pebble.hint = String(item["tooltip"])
		pebble.on_desk = true
		if id == AuthoringChrome.ACTION_TOKENS:
			pebble.name = "TokensPebble"
			_tokens_pebble = pebble
			pebble.pressed.connect(func() -> void: tokens_pressed.emit())
		elif id == AuthoringChrome.ACTION_TEMPLATES:
			pebble.name = "TemplatesPebble"
			_templates_pebble = pebble
			pebble.pressed.connect(func() -> void: templates_pressed.emit())
		elif id == AuthoringChrome.ACTION_REMIX:
			pebble.name = "RemixPebble"
			pebble.visible = false
			_remix_pebble = pebble
			pebble.pressed.connect(func() -> void: remix_pressed.emit())
		elif id == AuthoringChrome.ACTION_EXPORT:
			pebble.name = "ExportPebble"
			_export_pebble = pebble
			pebble.pressed.connect(func() -> void: export_pressed.emit())
		elif id == AuthoringChrome.ACTION_ATMOSPHERE:
			pebble.name = "AtmospherePebble"
			_atmosphere_pebble = pebble
			pebble.pressed.connect(func() -> void: atmosphere_pressed.emit())
		elif id == AuthoringChrome.ACTION_CONTOURS:
			pebble.name = "ContoursPebble"
			_contour_pebble = pebble
			pebble.pressed.connect(func() -> void: contours_pressed.emit())
		elif id == AuthoringChrome.ACTION_CUTAWAY:
			pebble.name = "CutawayPebble"
			_cutaway_pebble = pebble
			pebble.pressed.connect(func() -> void: cutaway_pressed.emit())
		elif id == AuthoringChrome.ACTION_MEASURE:
			pebble.name = "MeasurePebble"
			_measure_pebble = pebble
			pebble.pressed.connect(func() -> void: measure_pressed.emit())
		else:
			pebble.name = "SettingsPebble"
			_settings_pebble = pebble
			pebble.pressed.connect(func() -> void: settings_pressed.emit())
		_utilities.add_child(pebble)
	_utilities.minimum_size_changed.connect(_place_utilities)
	add_child(_utilities)


func _build_atmosphere_card() -> void:
	_atmosphere_card = AuthoringAtmosphereCard.new()
	_atmosphere_card.set_place_callback(_place_right_card)
	_atmosphere_card.opened.connect(
		func() -> void:
			_close_right_cards(_atmosphere_card)
			set_atmosphere_active(true)
	)
	_atmosphere_card.closed.connect(func() -> void: set_atmosphere_active(false))
	add_child(_atmosphere_card)


func _build_tokens_card() -> void:
	_tokens_card = AuthoringTokensCard.new()
	_tokens_card.set_place_callback(_place_right_card)
	_tokens_card.opened.connect(
		func() -> void:
			_close_right_cards(_tokens_card)
			set_tokens_active(true)
	)
	_tokens_card.closed.connect(func() -> void: set_tokens_active(false))
	add_child(_tokens_card)


func _build_templates_card() -> void:
	_templates_card = AuthoringTemplatesCard.new()
	_templates_card.set_place_callback(_place_right_card)
	_templates_card.opened.connect(
		func() -> void:
			_close_right_cards(_templates_card)
			set_templates_active(true)
	)
	_templates_card.closed.connect(func() -> void: set_templates_active(false))
	add_child(_templates_card)


func _close_right_cards(keep: Control) -> void:
	for card: Control in [_atmosphere_card, _tokens_card, _templates_card]:
		if card != null and card != keep and card.visible:
			card.call(&"close")


## The rail's capsule rounded to AuthoringChrome.RAIL_RADIUS (the theme's DrawerRailFloat with its
## corners eased so the key chips stay inside them), again on every theme change.
func _round_rail() -> void:
	if _rail_panel == null:
		return
	_rail_panel.remove_theme_stylebox_override(&"panel")
	var plate := _rail_panel.get_theme_stylebox(&"panel").duplicate() as StyleBoxFlat
	if plate == null:
		return
	plate.set_corner_radius_all(AuthoringChrome.RAIL_RADIUS)
	_rail_panel.add_theme_stylebox_override(&"panel", plate)
	# One paper tone: the card takes the rail's parchment (the glass leaf's card is the sheet).
	_panel.remove_theme_stylebox_override(&"panel")
	var card := _panel.get_theme_stylebox(&"panel").duplicate() as StyleBoxFlat
	if card != null:
		card.bg_color = plate.bg_color
		_panel.add_theme_stylebox_override(&"panel", card)


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_node_ready():
		_round_rail()


## The map's name pebble (AuthoringNamePebble).
func name_pebble() -> AuthoringNamePebble:
	return _name_pebble


## Builds the pane of a tool that brings its own (ToolDescriptor.build_pane); a placeholder
## that says so when it brings none.
func _tool_pane_builder(tool: ToolDescriptor) -> Control:
	var pane := tool.build_pane(self)
	if pane == null:
		push_error("AuthoringPanel: tool %s has no pane" % tool.id)
		pane = VBoxContainer.new()
	return pane


func _build_pane(tool: ToolDescriptor) -> Control:
	match tool.id:
		TOOL_BIOME:
			return AuthoringPanes.biome(self, tool)
		TOOL_PLACE:
			return AuthoringPanes.place(self, tool)
		TOOL_SCULPT:
			return AuthoringPanes.sculpt(self, tool)
		TOOL_PAINT:
			return AuthoringPanes.paint(self, tool)
		TOOL_WATER:
			return AuthoringPanes.water(self)
		TOOL_BRIDGE:
			return AuthoringPanes.bridge(self)
	return null


## A tool's pane (ToolRegistry id), built now if it was not yet, or null.
func tool_pane(id: StringName) -> Control:
	return _stack.get_pane(id)


## Whether a tool's pane has been built (a tool's own pane is built on first show).
func is_tool_pane_built(id: StringName) -> bool:
	return _stack.is_built(id)


## Enables a tool's rail item with its tooltip, or disables it with `why` (else the descriptor's
## unavailable_tooltip) saying why. A disabled rail item's key picks nothing (is_tool_available).
func set_tool_available(id: StringName, available: bool, why: String = "") -> void:
	var tool := ToolRegistry.find(id)
	if tool == null:
		return
	if tool.on_rail:
		set_rail_item_enabled(id, available)
		set_rail_item_tooltip(id, tool.rail_tip_for(available, why))
		if available:
			_refusals.erase(id)
		else:
			_refusals[id] = tool.rail_tip_for(false, why)
		return
	# A tab of a hub (Bridge, Wall, Structure, Village, Thin / Clear): its tab, with the reason.
	var strip: SegmentedTabs = _hubs.tabs.get(tool.hub)
	var tab_id := _hubs.tab_id_for(tool.hub, id)
	if strip != null and tab_id != &"":
		var tip := String(_hubs.tab_of(tool.hub, tab_id)["tip"])
		strip.set_tab_enabled(
			tab_id, available, tip if available else tool.rail_tip_for(false, why)
		)


## Whether rail tool `id`'s item is enabled (set_tool_available); true for an id not on the rail.
func is_tool_available(id: StringName) -> bool:
	return _rail == null or not _rail.has_item(id) or _rail.is_enabled(id)


## Whether rail tool `id`'s item shows (apply_offer); true for an id not on the rail.
func is_tool_shown(id: StringName) -> bool:
	return _rail == null or not _rail.has_item(id) or is_rail_item_visible(id)


## Says why disabled rail tool `id` cannot be used (tool_refused with its tooltip): what a click
## on its greyed item and its key do. Nothing for a tool that is enabled or hidden.
func refuse_tool(id: StringName) -> void:
	if _refusals.has(id) and is_tool_shown(id):
		tool_refused.emit(id, String(_refusals[id]))


## Shows the tools as the open map offers them (MapOffer): a tool it leaves out has no rail item
## or tab (and is disabled, so nothing reaches it), a greyed one is disabled with its reason. Runs
## after every ToolDescriptor.refresh, which knows only whether the map's ground can take a tool.
func apply_offer(offer: MapOffer) -> void:
	for tool in ToolRegistry.tools(ToolDescriptor.AUTHORING):
		var shown := offer.shows(tool.id)
		if tool.on_rail:
			set_rail_item_visible(tool.id, shown)
		elif _hubs.tabs.has(tool.hub):
			var strip: SegmentedTabs = _hubs.tabs[tool.hub]
			strip.set_tab_shown(_hubs.tab_id_for(tool.hub, tool.id), shown)
		if not offer.offers(tool.id):
			set_tool_available(tool.id, false, offer.reason(tool.id))
		elif tool.on_rail and is_tool_available(tool.id):
			# The tip words the tool as the map offers it (Build on an enclosed map: walls and rooms).
			set_rail_item_tooltip(tool.id, tool.rail_tip(offer))
	if _atmosphere_pebble != null:
		_atmosphere_pebble.visible = not offer.enclosed
	if offer.enclosed and _atmosphere_card != null and _atmosphere_card.visible:
		_atmosphere_card.close()
	_place_utilities()


## Shows the Water tool's exact width (meters, the full channel) and flow, without signals.
func set_water_values(width: float, speed: float) -> void:
	water_pane.set_values(width, speed)


## Enables the Water hub while one of its tabs works: River and Pond where water can be carved
## (`carves`), Crossing where there is water to cross (`crosses`). Where water cannot be carved
## (a dressed Blender map, an older map with fixed ground) River and Pond are disabled with `why`,
## so the hub opens on Crossing; with neither the rail item is disabled with `why`.
func set_water_available(carves: bool, crosses: bool, why: String = "") -> void:
	set_tool_available(TOOL_WATER, carves or crosses, why)
	var strip: SegmentedTabs = _hubs.tabs.get(TOOL_WATER)
	if strip != null:
		var reason := why if why != "" else WATER_UNAVAILABLE_TOOLTIP
		for tab in ToolRegistry.find(TOOL_WATER).tabs:
			if StringName(tab["tool"]) == TOOL_WATER:
				var tab_id := StringName(tab["id"])
				strip.set_tab_enabled(tab_id, carves, String(tab["tip"]) if carves else reason)


## Enables the Bridge tool, or disables it with a tooltip saying why (a dressed Blender map
## with no water painted over it: crossings snap to the document's water). `has_water`: the
## pane's line saying to make water first shows while it is false.
func set_bridge_available(available: bool, has_water: bool) -> void:
	set_tool_available(TOOL_BRIDGE, available)
	bridge_pane.set_has_water(has_water)


# ============================================================================
# Paint tiles (AuthoringPaintTiles holds them)
# ============================================================================


## Collects start_paint_swatches()'s warm-up ahead of ensure_paint_tiles(), starting one if none.
func warm_paint_swatches_async(tree: SceneTree, is_superseded: Callable) -> void:
	await _paint.warm_swatches_async(tree, is_superseded)


## Starts the Paint swatches on workers as an open begins (SwatchTextures.warm_start, no bakes).
func start_paint_swatches() -> void:
	_paint.start_swatches()


## Builds the Paint tiles once (palette surfaces by role, swatches from each surface's
## albedo; see the header). Safe to call again.
func ensure_paint_tiles() -> void:
	_paint.ensure_tiles()


## Orders the Built tiles for a map with the palette biomes `biome_ids` on it (see the
## header); a no-op when they are unchanged. Returns true when the selected surface changed
## because the author has not picked one yet (the caller hands it to the brush).
func order_paint_tiles(biome_ids: PackedStringArray) -> bool:
	return _paint.order_tiles(biome_ids)


## The Built tiles' order for a map with `biome_ids` on it (AuthoringPaintTiles.paint_order).
static func paint_order(
	built: Array[String], biome_ids: PackedStringArray, root: String
) -> Array[String]:
	return AuthoringPaintTiles.paint_order(built, biome_ids, root)


## The path surfaces `biome_ids` list (in biome order, deduplicated) that are in `built`.
static func listed_paths(
	built: Array[String], biome_ids: PackedStringArray, root: String
) -> Array[String]:
	return AuthoringPaintTiles.listed_paths(built, biome_ids, root)


## A palette surface's readable name ("dirt_road_packed" -> "Dirt track"): the Paint tiles'
## labels and the history labels of Paint strokes (AuthoringPaintTiles.surface_label).
static func surface_label(surface: String) -> String:
	return AuthoringPaintTiles.surface_label(surface)


## A Paint tile's tooltip: the surface's name and what painting it does.
static func paint_tooltip(surface: String, role: String) -> String:
	return AuthoringPaintTiles.paint_tooltip(surface, role)


## The tile id (and node name) of a Paint tile.
static func paint_tile_id(surface: String) -> StringName:
	return AuthoringPaintTiles.tile_id(surface)


## The surface of a Paint tile id, or "".
static func paint_tile_surface(id: StringName) -> String:
	return AuthoringPaintTiles.tile_surface(id)


## Selects a Paint tile without emitting paint_selected.
func select_paint_surface(surface: String) -> void:
	_paint.select_surface(surface)


## The surface picked in the Paint pane.
func get_paint_surface() -> String:
	return _paint.get_surface()


## Shows which Paint tiles can be picked: with every paint slot taken (`full_reason` not
## ""), the surfaces not in `in_use` are disabled and their tooltip says why; else all are
## enabled with their own tooltips.
func set_paint_limits(full_reason: String, in_use: PackedStringArray) -> void:
	_paint.set_limits(full_reason, in_use)


## The tile id of a Sculpt tile's operation ("sculpt_raise", ...; also its node name), or
## &"" for an operation without a tile.
static func sculpt_tile_id(op: int) -> StringName:
	for tile in SculptTool.all_tiles():
		if int(tile.op) == op:
			return StringName("sculpt_" + String(tile.label).to_lower())
	return &""


## The Sculpt operation of a tile id, or -1.
static func sculpt_tile_op(id: StringName) -> int:
	for tile in SculptTool.all_tiles():
		if sculpt_tile_id(int(tile.op)) == id:
			return int(tile.op)
	return -1


## The species of a biome the Place picker offers (PLACE_SIZE_CLASSES), in palette order.
static func place_species(biome_id: String, root: String) -> Array[Dictionary]:
	var picked: Array[Dictionary] = []
	for rule in PaletteLibrary.species(biome_id, root):
		if String(rule.get("size_class", "")) in PLACE_SIZE_CLASSES:
			picked.append(rule)
	return picked


## A readable tile label for a species key: "dwarf_pine" -> "Dwarf pine".
static func species_label(key: String) -> String:
	var words := key.replace("_", " ").strip_edges()
	return words.left(1).to_upper() + words.substr(1) if words != "" else key


## The name the Place hint row gives species `rule` of the palette under `root`: its key's label,
## led by its place's short name when that place is enclosed (PaletteLibrary.ENCLOSED_TAG) and
## another enclosed place offers a piece by the same key, since those groups show side by side and
## their pieces differ ("Cave rock" and "Dungeon rock": a badlands and a taiga rock). The tiles keep
## the key's label: their group's header names the place, and a longer label wraps the tile row.
## An open biome's piece keeps its key's label: every open biome has a rock, and the map's own
## biome leads the pane.
static func place_label(rule: Dictionary, root: String) -> String:
	var key := String(rule.get("key", ""))
	var label := species_label(key)
	var assets: Array = rule.get("assets", [])
	if assets.is_empty():
		return label
	var biome_id := String(assets[0]).get_slice("/", 0)
	var entries := PaletteLibrary.biomes(root)
	var own := {}
	for entry in entries:
		if String(entry["id"]) == biome_id:
			own = entry
	if own.is_empty():
		return label
	if not (PaletteLibrary.ENCLOSED_TAG in (own.get("tags", []) as Array)):
		return label
	for entry in entries:
		var id := String(entry["id"])
		var tags: Array = entry.get("tags", [])
		if id == biome_id or not (PaletteLibrary.ENCLOSED_TAG in tags):
			continue
		for other in place_species(id, root):
			if String(other.get("key", "")) == key:
				return short_name(String(own.get("name", biome_id))) + " " + label.to_lower()
	return label


func _on_place_tile(id: StringName, source: TileRow) -> void:
	# One selection across every group: picking in one clears the others.
	for row: TileRow in place_rows.values():
		if row != source:
			row.select(&"")
	var item_id := String(id)
	var parts := item_id.split("|")
	if parts.size() == 2:
		if place_filter != null:
			place_filter.record_recent(item_id)
		reveal_place(parts[0])
		place_selected.emit(parts[0], parts[1])


## Registers searchable text for a Biome tile (`AuthoringPanes.biome`).
func register_biome_search(biome_id: String, searchable: String) -> void:
	_biome_search[biome_id] = searchable


## Registers searchable text for a Place tile (`AuthoringPanes.place`).
func register_place_search(item_id: String, searchable: String) -> void:
	_place_search[item_id] = searchable


## Registers searchable text for a Paint surface tile (`AuthoringPaintTiles.ensure_tiles`).
func register_paint_search(surface: String, searchable: String) -> void:
	_paint_search[surface] = searchable


## Filters Biome tiles by the active search query and Favorites-only toggle.
func apply_biome_filter() -> void:
	if biome_field == null or biome_filter == null:
		return
	var matched := 0
	for biome_id: String in _biome_search:
		var ok := biome_filter.matches_item(biome_id, String(_biome_search[biome_id]))
		biome_field.tiles.set_tile_visible(StringName(biome_id), ok)
		if ok:
			matched += 1
	biome_filter.set_match_count(matched)
	_queue_fit()


## Filters Place tiles and biome foldouts by search query, Favorites-only toggle, and map offer.
func apply_place_filter() -> void:
	if place_filter == null:
		return
	var filtering := place_filter.is_filtering()
	var others := _place_others as Foldout
	var any_other := false
	var total_matched := 0
	for biome_id: String in _place_foldouts:
		var allowed := _place_allowed_biomes.is_empty() or _place_allowed_biomes.has(biome_id)
		var foldout: Foldout = _place_foldouts[biome_id]
		var row: TileRow = place_rows.get(biome_id)
		var group_matched := 0
		if row != null:
			for child in row.get_children():
				var tile := child as Button
				if tile == null:
					continue
				var item_id := String(tile.name)
				var searchable := String(_place_search.get(item_id, item_id))
				var ok := allowed and place_filter.matches_item(item_id, searchable)
				tile.visible = ok
				if ok:
					group_matched += 1
		var show_group := allowed and (not filtering or group_matched > 0)
		foldout.visible = show_group
		if filtering and group_matched > 0:
			foldout.expanded = true
		if show_group and others != null and others.is_ancestor_of(foldout):
			any_other = true
		total_matched += group_matched
	if others != null:
		others.visible = any_other
		if filtering and any_other:
			others.expanded = true
	place_filter.set_match_count(total_matched)
	_queue_fit()


## Picks a Place item `"<biome_id>|<species_key>"` from the Recent/Favorites strip.
func pick_place_item(item_id: String) -> void:
	if not _is_place_item_allowed(item_id):
		return
	var parts := item_id.split("|")
	if parts.size() != 2:
		return
	var biome_id := parts[0]
	var row: TileRow = place_rows.get(biome_id)
	if row == null:
		return
	for other: TileRow in place_rows.values():
		other.select(StringName(item_id) if other == row else &"")
	if place_filter != null:
		place_filter.record_recent(item_id)
	reveal_place(biome_id)
	place_selected.emit(biome_id, parts[1])


func _is_place_item_allowed(item_id: String) -> bool:
	if _place_allowed_biomes.is_empty():
		return true
	var parts := item_id.split("|")
	return parts.size() == 2 and _place_allowed_biomes.has(parts[0])


## Filters Paint surface tiles by the active search query and Favorites-only toggle.
func apply_paint_filter() -> void:
	if paint_filter == null:
		return
	var filtering := paint_filter.is_filtering()
	var total_matched := 0
	for field: TileField in paint_fields.values():
		var group_matched := 0
		for child in field.tiles.get_children():
			var tile := child as Button
			if tile == null:
				continue
			var surface := paint_tile_surface(StringName(tile.name))
			var searchable := String(_paint_search.get(surface, surface))
			var ok := paint_filter.matches_item(surface, searchable)
			tile.visible = ok
			if ok:
				group_matched += 1
		field.visible = not filtering or group_matched > 0
		total_matched += group_matched
	paint_filter.set_match_count(total_matched)
	_queue_fit()


## Picks a Paint surface from the Recent/Favorites strip.
func pick_paint_surface(surface: String) -> void:
	if surface == "":
		return
	select_paint_surface(surface)
	if paint_filter != null:
		paint_filter.record_recent(surface)
	paint_selected.emit(surface)


## Opens Place group `biome_id`, and the "Other places" (or "Other biomes") foldout that holds it,
## so the picked tile in it is on show.
func reveal_place(biome_id: String) -> void:
	var chosen: Foldout = _place_foldouts.get(biome_id)
	if chosen == null:
		return
	chosen.expanded = true
	var others := _place_others as Foldout
	if others != null and others.is_ancestor_of(chosen):
		others.expanded = true


## A brush pane's Size row, in the main flow under the header (the picker and the size are the
## basics, ui-authoring3; they were behind Advanced): the label over a full-width slider, values
## hidden. It follows the brush (set_brush_values), as do all the panes' rows.
func build_size_row(prefix: String) -> PropertyRow:
	var size_row := PropertyRow.new()
	size_row.name = prefix + "BrushSize"
	size_row.label = "Size"
	# Stacked as every drawer slider row is: the label over a full-width slider.
	size_row.stacked = true
	size_row.min_value = BrushTool.MIN_RADIUS
	size_row.max_value = BrushTool.MAX_RADIUS
	size_row.step = 0.1
	size_row.value = BrushTool.session_radius
	size_row.hint_low = "Small"
	size_row.hint_high = "Large"
	size_row.strong_hints = true
	size_row.formatter = func(value: float) -> String: return "%.1f m" % value
	size_row.value_changed.connect(func(value: float) -> void: brush_size_changed.emit(value))
	_size_rows.append(size_row)
	return size_row


## The Advanced foldout of a brush pane: the strength row, value hidden by default. Its row
## follows the brush (set_brush_values); a tool's own pane (FireToolPane) adds one too.
func build_advanced(prefix: String) -> Foldout:
	var foldout := Foldout.new()
	foldout.name = prefix + "Advanced"
	foldout.title = "Advanced"
	foldout.add_child(build_strength_row(prefix))
	return foldout


## A brush pane's Strength row (the brush's flow), kept in step with the brush; Paint shows it under
## Size in the main flow, the other panes behind Advanced (build_advanced).
func build_strength_row(prefix: String) -> PropertyRow:
	var strength_row := PropertyRow.new()
	strength_row.name = prefix + "BrushStrength"
	strength_row.label = "Strength"
	strength_row.stacked = true
	strength_row.min_value = BrushTool.MIN_FLOW
	strength_row.max_value = BrushTool.MAX_FLOW
	strength_row.step = 0.05
	strength_row.value = BrushTool.session_flow
	strength_row.hint_low = "Gentle"
	strength_row.hint_high = "Strong"
	strength_row.strong_hints = true
	strength_row.value_changed.connect(
		func(value: float) -> void: brush_strength_changed.emit(value)
	)
	_strength_rows.append(strength_row)
	return strength_row


## A tile label short enough for a two-column tile: at most the last two words of the
## palette's name ("Temperate Deciduous Forest" shows "Deciduous Forest"; the tooltip has
## the whole name). Two-word names are what the palette mostly uses and stay whole.
static func short_name(full_name: String) -> String:
	var words := full_name.split(" ", false)
	if words.size() <= 2:
		return full_name
	return " ".join(words.slice(words.size() - 2))


## Goes to a tool as its rail item does when pressed (a pane's own button, such as the Village
## pane's "Draw a street"): the rail selects it and its pane shows.
func request_tool(id: StringName) -> void:
	_hubs.request_tool(id)


## Opens the card on tool `id` (its hub's tab marked), as a press on its rail item would, once the
## rail has slid in: a press while the drawer animates is dropped (DrawerContainer), so a map that
## opens on a tool (a fresh enclosed map, on Rooms) waits for the reveal to end.
func open_on_tool(id: StringName) -> void:
	var rail_id := ToolRegistry.hub_of(id)
	if _hubs.tabs.has(rail_id):
		_hubs.last[rail_id] = _hubs.tab_id_for(rail_id, id)
	while _is_animating and is_inside_tree():
		await get_tree().process_frame
	if not is_inside_tree():
		return
	if is_open:
		_hubs.request_tool(id)
	else:
		_on_rail_item_pressed(rail_id)


## A rail item was pressed (the rail's id: a tool, or a hub): its pane shows and its tool is picked.
func _on_pane_requested(rail_id: StringName) -> void:
	_hubs.enter_rail(rail_id, false)


## Shows the pane of tool `id` (a rail tool or a tab's tool; the controller follows a tool chosen by
## other means), with its hub's tabs and the tab marked.
func show_tool_pane(id: StringName) -> void:
	_hubs.show_tool_pane(id)


## Picks rail tool `rail_id` as its key does: the rail item is selected (while the card is open),
## the pane shows, and a hub opens on its last tab, or on the next one when this tool is the one
## already out (the key pressed again steps through Build's Walls, Buildings, Villages). A
## disabled rail item's key picks nothing and says why, as a press on it does (refuse_tool).
func pick_rail_tool(rail_id: StringName) -> void:
	_hubs.pick_rail_tool(rail_id)


## The tab of hub `rail_id` that is showing (&"" for a tool without tabs).
func current_tab(rail_id: StringName) -> StringName:
	return _hubs.current_tab(rail_id)


## The hub's top tabs (SegmentedTabs), or null for a tool without tabs.
## Read by tests: they press its tabs and read which strip shows.
func hub_tabs(rail_id: StringName) -> SegmentedTabs:
	return _hubs.tabs.get(rail_id)


## Shows tab `tab_id` of hub `rail_id` and picks its tool (AuthoringHubs.open_tab).
func _open_tab(tab_id: StringName, rail_id: StringName) -> void:
	_hubs.open_tab(tab_id, rail_id)


## The id of the tab of hub `rail_id` that runs tool `tool_id` (AuthoringHubs.tab_id_for).
func _tab_id_for(rail_id: StringName, tool_id: StringName) -> StringName:
	return _hubs.tab_id_for(rail_id, tool_id)


## Water's tabs follow a shape picked another way (Tab on the board), without a signal.
func select_water_shape(shape: int) -> void:
	_hubs.select_water_shape(shape)


func _on_action_pressed(id: StringName) -> void:
	match id:
		ACTION_UNDO:
			undo_pressed.emit()
		ACTION_REDO:
			redo_pressed.emit()
		ACTION_SAVE:
			save_pressed.emit()
		ACTION_LEAVE:
			leave_pressed.emit()


# ============================================================================
# The actions pill
# ============================================================================


## The pebbles over the board follow the drawer's reveal (they show while building).
func _animate_to_state() -> void:
	super._animate_to_state()
	_place_actions(true)


## Stands the actions in the window's top-right corner, the utility pebbles bottom-right and the
## name pebble in its top-left, EDGE in, and shows them once the drawer is revealed. `animate`:
## the actions fade (a cut under Reduce motion).
func _place_actions(animate: bool) -> void:
	if _actions == null:
		return
	var seconds := slide_duration if is_revealed else UiMotion.PANEL_OUT_S
	var corner := Vector2(size.x - AuthoringChrome.EDGE, AuthoringChrome.EDGE)
	_actions.show_at(corner, is_revealed, seconds if animate else 0.0)
	if _name_pebble != null:
		_name_pebble.visible = is_revealed
	_place_utilities()


func _place_utilities() -> void:
	if _utilities == null or size.x <= 0.0 or size.y <= 0.0:
		return
	var least := _utilities.get_combined_minimum_size()
	_utilities.size = least
	_utilities.position = Vector2(
		size.x - AuthoringChrome.EDGE - least.x, size.y - AuthoringChrome.EDGE - least.y
	)
	_utilities.visible = is_revealed
	_place_right_card(_atmosphere_card)
	_place_right_card(_tokens_card)
	_place_right_card(_templates_card)


func _place_right_card(card: Control) -> void:
	if card == null or not card.visible or size.x <= 0.0 or size.y <= 0.0:
		return
	var actions_rect := (
		_actions.get_global_rect() if _actions != null and _actions.visible else Rect2()
	)
	var utilities_rect := (
		_utilities.get_global_rect() if _utilities != null and _utilities.visible else Rect2()
	)
	var compass_rect := Rect2()
	var welcome_rect := Rect2()
	if is_inside_tree():
		var compass := get_tree().get_first_node_in_group(CameraCompass.GROUP) as CameraCompass
		if compass != null and compass.is_visible_in_tree():
			compass_rect = Rect2(compass.target, compass.size)
		for node in get_tree().get_nodes_in_group(CameraCompass.BELOW_GROUP):
			if node is AuthoringWelcome and (node as Control).is_visible_in_tree():
				welcome_rect = (node as Control).get_global_rect()
				break
	var left_edge := 0.0
	if is_open and _panel != null:
		left_edge = _panel.get_global_rect().end.x
	elif is_revealed and _rail_panel != null:
		left_edge = _rail_panel.get_global_rect().end.x
	card.call(
		"place_for", size, actions_rect, utilities_rect, compass_rect, welcome_rect, left_edge
	)


## Re-places the open Atmosphere or Tokens card (e.g. after Welcome dismisses or drawer moves).
func refresh_atmosphere_layout() -> void:
	_place_right_card(_atmosphere_card)
	_place_right_card(_tokens_card)
	_place_right_card(_templates_card)


## The Tokens staging pebble bottom right.
func tokens_pebble() -> Pebble:
	return _tokens_pebble


## The Tokens staging popover card.
func tokens_card() -> AuthoringTokensCard:
	return _tokens_card


## Marks the Tokens pebble picked while its card is open, quiet otherwise.
func set_tokens_active(active: bool) -> void:
	if _tokens_pebble != null:
		_tokens_pebble.kind = Pebble.Kind.PICKED if active else Pebble.Kind.QUIET


## The Encounter Templates popover card.
func templates_card() -> AuthoringTemplatesCard:
	return _templates_card


## Marks the Templates pebble picked while its card is open, quiet otherwise.
func set_templates_active(active: bool) -> void:
	if _templates_pebble != null:
		_templates_pebble.kind = Pebble.Kind.PICKED if active else Pebble.Kind.QUIET


## The Remix Seed pebble bottom right (shown when the open map has a MapDocument terrain recipe).
func remix_pebble() -> Pebble:
	return _remix_pebble


## Shows or hides the Remix Seed pebble according to whether the open map has a terrain recipe.
func set_remix_available(available: bool) -> void:
	if _remix_pebble != null:
		_remix_pebble.visible = available
		_place_utilities()


## The Atmosphere pebble bottom right.
func atmosphere_pebble() -> Pebble:
	return _atmosphere_pebble


## The Atmosphere popover card.
func atmosphere_card() -> AuthoringAtmosphereCard:
	return _atmosphere_card


## Marks the Atmosphere pebble picked while its card is open, quiet otherwise.
func set_atmosphere_active(active: bool) -> void:
	if _atmosphere_pebble != null:
		_atmosphere_pebble.kind = Pebble.Kind.PICKED if active else Pebble.Kind.QUIET


## The actions top right (AuthoringActions).
func actions() -> AuthoringActions:
	return _actions


## The bottom-right utility pebble row (Measure and Settings).
func utilities() -> HBoxContainer:
	return _utilities


## The live GPU Contours / Slope overlay pebble bottom right.
func contour_pebble() -> Pebble:
	return _contour_pebble


## Updates the Contours pebble label and picked tint for overlay mode (0 off, 1 contours,
## 2 slope, 3 contours + slope).
func set_contour_mode(mode: int) -> void:
	if _contour_pebble == null:
		return
	var clamped := clampi(mode, 0, 3)
	_contour_pebble.kind = Pebble.Kind.PICKED if clamped > 0 else Pebble.Kind.QUIET
	match clamped:
		1:
			_contour_pebble.words = "Contours"
		2:
			_contour_pebble.words = "Slope"
		3:
			_contour_pebble.words = "Contours+"
		_:
			_contour_pebble.words = "Contours"


## The Cutaway View toggle pebble bottom right.
func cutaway_pebble() -> Pebble:
	return _cutaway_pebble


## Marks the Cutaway View pebble picked while Cutaway View is active, quiet otherwise.
func set_cutaway_active(active: bool) -> void:
	if _cutaway_pebble != null:
		_cutaway_pebble.kind = Pebble.Kind.PICKED if active else Pebble.Kind.QUIET


## The Measure pebble bottom right.
func measure_pebble() -> Pebble:
	return _measure_pebble


## The Settings pebble bottom right.
func settings_pebble() -> Pebble:
	return _settings_pebble


## Marks the Measure pebble picked while MeasureTool is active, quiet otherwise.
func set_measure_active(active: bool) -> void:
	if _measure_pebble != null:
		_measure_pebble.kind = Pebble.Kind.PICKED if active else Pebble.Kind.QUIET


# ============================================================================
# State shown by the controller
# ============================================================================


## Shows the map's name without emitting name_changed.
func set_map_name(map_name: String) -> void:
	_name_pebble.set_map_name(map_name)


func get_map_name() -> String:
	var text := name_edit.text.strip_edges()
	return text if text != "" else NewMap.DEFAULT_NAME


## Badges Save while there are unsaved changes.
func set_dirty(dirty: bool) -> void:
	_actions.set_dirty(dirty, AuthoringChrome.save_tip(dirty))


## Undo and Redo are drawn live only while they have something to do, and their tooltips say
## what: "Undo Raise (Ctrl+Z)" while there is an edit to take back, "Nothing to undo" when not.
## `undo_label` and `redo_label` name the edit each would act on ("" when unknown).
func set_history_state(
	can_undo: bool, can_redo: bool, undo_label: String = "", redo_label: String = ""
) -> void:
	_actions.set_history(
		can_undo,
		can_redo,
		AuthoringChrome.history_tip("Undo", "Ctrl+Z", can_undo, undo_label),
		AuthoringChrome.history_tip("Redo", "Ctrl+Y", can_redo, redo_label)
	)


## Selects a biome tile without emitting biome_selected, and opens that biome's Place group, which
## leads the Place pane (just above the "Other biomes" caption).
func select_biome(biome_id: String) -> void:
	biome_field.tiles.select(StringName(biome_id))
	if biome_filter != null:
		biome_filter.set_current_item(biome_id)
	var chosen: Foldout = _place_foldouts.get(biome_id)
	if chosen == null:
		return
	chosen.expanded = true
	AuthoringPanes.lead_place(_place_others, chosen)


## Fits the Place pane to the open map and returns the species key it picked ("" for none). On an
## enclosed map (`enclosed`) only the groups of enclosed places (biomes tagged
## PaletteLibrary.ENCLOSED_TAG) show, since a tree or a bush has no place on a room's floor:
## `lead_id`'s group leads, open, with its first piece picked so the first click on a floor sets
## one; the other enclosed places are under "Other places"; the note says what a click does. On an
## open map every group shows under
## "Other biomes" and nothing is picked.
func offer_place(lead_id: String, enclosed: bool) -> String:
	var others := _place_others as Foldout
	var tagged := {}
	for entry in PaletteLibrary.biomes(palette_root):
		if PaletteLibrary.ENCLOSED_TAG in (entry.get("tags", []) as Array):
			tagged[String(entry["id"])] = String(entry.get("name", entry["id"]))
	_place_allowed_biomes = tagged if enclosed else {}
	if place_filter != null:
		place_filter.set_item_allowed(_is_place_item_allowed)
	var any_other := false
	for biome_id: String in _place_foldouts:
		var shown := not enclosed or tagged.has(biome_id)
		(_place_foldouts[biome_id] as Foldout).visible = shown
		if shown and others != null and others.is_ancestor_of(_place_foldouts[biome_id]):
			any_other = true
	if others != null:
		others.title = OTHER_PLACES if enclosed else OTHER_BIOMES
		others.visible = any_other
	var key := ""
	if enclosed and _place_foldouts.has(lead_id):
		var chosen: Foldout = _place_foldouts[lead_id]
		chosen.expanded = true
		AuthoringPanes.lead_place(_place_others, chosen)
		var species := place_species(lead_id, palette_root)
		if not species.is_empty():
			key = String(species[0].get("key", ""))
	if enclosed:
		for biome_id: String in place_rows:
			var picked := (
				StringName(lead_id + "|" + key) if biome_id == lead_id and key != "" else &""
			)
			(place_rows[biome_id] as TileRow).select(picked)
		if place_filter != null and key != "":
			place_filter.set_current_item(lead_id + "|" + key)
	if place_note != null:
		place_note.visible = enclosed
		place_note.text = PLACE_ENCLOSED_NOTE
	apply_place_filter()
	return key


## Tints the rail item of the active brush tool (&"" for none).
func set_active_tool(tool_id: StringName) -> void:
	if _active_tool != &"":
		set_rail_item_active(ToolRegistry.hub_of(_active_tool), false)
	_active_tool = tool_id
	if tool_id != &"":
		var rail_id := ToolRegistry.hub_of(tool_id)
		set_rail_item_active(rail_id, true)
		if _hubs.tabs.has(rail_id):
			_hubs.mark_tab(rail_id, tool_id)
		hide_put_down()


## Says the brush of tool `tool_id` was put down with a right click and how to pick it up
## (PutDownNotice): a card above the pane, and the pane's tiles drawn unpicked, until a brush is
## out again.
func show_put_down(tool_id: StringName) -> void:
	var tool := ToolRegistry.find(tool_id)
	if tool != null:
		_put_down.show_for(tool, tool_pane(tool_id))


func hide_put_down() -> void:
	if _put_down != null:
		_put_down.hide_notice()


## True while the put-down notice is showing.
## Read by tests.
func is_put_down_shown() -> bool:
	return _put_down != null and _put_down.visible


func get_active_tool() -> StringName:
	return _active_tool


## Shows contextual Ramp, Cliff, Stamp or Erode rows under Sculpt tiles and hides the others.
func show_sculpt_options(op: int) -> void:
	if sculpt_ramp_options != null:
		sculpt_ramp_options.visible = op == TerraSculpt.RAMP
	if sculpt_cliff_options != null:
		sculpt_cliff_options.visible = op == TerraSculpt.CLIFF
	if sculpt_stamp_options != null:
		sculpt_stamp_options.visible = op == TerraSculpt.STAMP
	if sculpt_erode_options != null:
		sculpt_erode_options.visible = op == TerraSculpt.ERODE
	_queue_fit()


## Syncs Sculpt Ramp, Cliff, Stamp, Erode and Falloff/Noise controls from SculptBrush cleanly.
func set_sculpt_params(brush: SculptBrush) -> void:
	if brush == null:
		return
	if ramp_width_row != null:
		ramp_width_row.set_value_no_signal(brush.ramp_width)
	if ramp_bank_row != null:
		ramp_bank_row.set_value_no_signal(brush.ramp_bank)
	if ramp_profile_tabs != null:
		ramp_profile_tabs.select(&"scurve" if brush.ramp_curve == 1 else &"linear")
	if cliff_height_row != null:
		cliff_height_row.set_value_no_signal(brush.cliff_drop_height)
	if cliff_width_row != null:
		cliff_width_row.set_value_no_signal(brush.cliff_width)
	if cliff_crispness_row != null:
		cliff_crispness_row.set_value_no_signal(brush.cliff_crispness)
	if cliff_scree_row != null:
		cliff_scree_row.set_value_no_signal(brush.cliff_scree)
	if cliff_drop_side_tabs != null:
		cliff_drop_side_tabs.select(&"left" if brush.cliff_drop_side >= 0.0 else &"right")
	if sculpt_falloff_tabs != null:
		var f_ids: Array[StringName] = [&"soft", &"dome", &"plateau", &"sharp"]
		sculpt_falloff_tabs.select(f_ids[clampi(brush.falloff_profile, 0, f_ids.size() - 1)])
	if sculpt_noise_row != null:
		sculpt_noise_row.set_value_no_signal(brush.noise_amount)
	if stamp_kind_field != null:
		var s_ids: Array[StringName] = [&"knoll", &"mesa", &"crater", &"ridge", &"ravine"]
		stamp_kind_field.tiles.select(s_ids[clampi(brush.stamp_kind, 0, s_ids.size() - 1)])
	if stamp_height_row != null:
		stamp_height_row.set_value_no_signal(brush.stamp_height)
	if stamp_radius_row != null:
		stamp_radius_row.set_value_no_signal(brush.stamp_radius)
	if erode_talus_row != null:
		erode_talus_row.set_value_no_signal(brush.erode_talus_deg)
	if erode_hydraulic_row != null:
		erode_hydraulic_row.set_value_no_signal(brush.erode_hydraulic)


## Shows the brush's size and strength in every Advanced foldout, without signals.
func set_brush_values(radius: float, flow: float) -> void:
	for row in _size_rows:
		row.set_value_no_signal(radius)
	for row in _strength_rows:
		row.set_value_no_signal(flow)


# ============================================================================
# Escape
# ============================================================================


## Shows the rail and takes over Escape for the session.
func begin_session() -> void:
	reveal()
	UIManager.register_overlay(self)


## Releases Escape (the session is over).
func end_session() -> void:
	_close_right_cards(null)
	UIManager.unregister_overlay(self)


## UIManager pops the overlay before calling this, so every branch that stays in authoring
## re-registers it, or the next Escape would find nothing to close.
func request_close() -> void:
	UIManager.register_overlay(self)
	if _leave_pending:
		return
	for card: Control in [_tokens_card, _templates_card, _atmosphere_card]:
		if card != null and card.visible:
			card.call(&"close")
			return
	if _is_animating:
		return
	if is_open:
		close()
		return
	leave_pressed.emit()


## The controller brackets its leave prompt with these, so Escape during the prompt goes
## to the prompt alone.
func set_leave_pending(pending: bool) -> void:
	_leave_pending = pending
