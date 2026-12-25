class_name AuthoringController
extends Node

## Authoring mode (Root.State.AUTHORING): the GM builds or dresses a map in the same GameMap
## players see, so every stroke is judged under the real camera, lighting, sky and weather.
## Offline only; Root refuses entry while hosting or joined.
##
## Owns what LevelPlayController owns in play, minus peers and the token tools: its own
## LevelEnvironmentManager and MapViewFit (the camera model play uses), the GameMap setup it
## needs (authoring mode, measure tool, grid overlay, and play's F3 performance overlay and
## debug render toggles; weather comes with MapSourceLoader.install), the level's tokens as
## play spawns them (AuthoringTokens: draggable, saved back as its placements), and the map,
## loaded through the same MapSourceLoader the play-time load uses (with props kept in their
## own node, since the tools edit scatter and props apart). The MapDocument is the source of
## truth for everything authored: masks and heights are edited in it in place, and the
## scatter and props rows are copied back from their AuthoredScatter nodes whenever the
## document is written (_sync_document).
##
## Three ways in (Root builds the request): a new map (NewMapDialog's spec, NewMap), a level
## with a map.ttmap, and a level with only a map.glb, which opens as a dressing layer: the
## GLB is the base and an empty document covering it is made in memory, written on the
## first save. A leftover autosave is offered first (AuthoringAutosave). Every dressed map
## (has_base_map) has its document heights sampled from the GLB's collision as it opens
## (MapSourceLoader.fit_dressing_ground_async, which a play-time load runs too), so painted
## plants stand on the GLB ground and the grid overlay draws on it.
##
## Saving writes map.ttmap atomically on a worker from a snapshot (AuthoringSaving, the child
## that owns save and autosave), then level.json with map_document set (LevelManager), then a
## thumbnail of the view. Unsaved edits are counted by AuthoringSession and autosaved every
## AuthoringSaving.AUTOSAVE_INTERVAL seconds.
##
## Brushes: GameMap's BrushTool does the gestures and the cursor, and an
## AuthoringEditor made per opened map does the edits (masks, ground, scatter, props,
## history). The controller connects the two to the panel: a rail item picks the tool, a
## biome or Place tile picks what it paints or places (and warms it), the Advanced rows set
## size and strength, and the brush reports its state back (active tool tint, size). The
## tools are ToolRegistry's: each ToolDescriptor says which brush mode it runs, whether the
## open map can take it and what it warms when picked (_select_tool), and how its rail item
## shows that (_refresh_tools, after the map opens and after every edit, undo and redo). Above
## the descriptors stands the open map's offer (MapOffer, from the level's look): a tool it leaves
## out or greys is never picked, by the rail, its key, a pane's button or a render job.

signal loading_started
signal loading_progress(progress: float, status: String)
signal loading_completed
## The author left authoring. `level` is the level the session worked on (saved when its
## level_folder is set), or null when the session never had one.
signal exit_requested(level: LevelData)

## Longest the loading screen waits for the first palette species (see _await_palette_warm).
const PALETTE_WARM_TIMEOUT_MS := 2000
## Frames drawn after the first species resolves before the loading screen goes, so its
## pipeline warm-up node (PipelineWarmer) is drawn under it too.
const PALETTE_WARM_FRAMES := 3
## Longest reopen_async() waits for the scatter to finish growing in before it copies the rows.
const REOPEN_WAIT_MS := 20000
## Longest a fresh enclosed map waits for its Rooms pane to open before framing Home beside it
## (_frame_opening), in frames.
const OPENING_PANE_FRAMES := 120
## The size in meters of the seed room a new enclosed map opens with (start_enclosed).
const SEED_ROOM_SIZE_M := Vector2(8.0, 7.0)
## The group the controller joins, so the F1 help can ask the open map's offer.
const GROUP := &"authoring_controller"
## Where the seed room's lamp stands (map XZ): in the room's far quarter from the home view. The
## home camera looks down at 21.6 degrees from the +X +Z side, so the 3 m rock and walls in front
## hide the floor for 7.6 m behind them (3 / tan 21.6): a lamp at the middle of a 6 x 5 m room was
## hidden (a ray to it met the rock's top at y 3) and the table view saw only the pool's weak far
## rim (strength 0.67 and less against 0.97 at the lamp). In an 8 x 7 m room the floor shows only
## where x < -1.4 and z < -1.9.
const SEED_LAMP_XZ := Vector2(-2.0, -2.0)

var level: LevelData = null
## What the open map offers (MapOffer.of_look(level.look)): set as each map opens.
var offer: MapOffer = MapOffer.new()
var document: MapDocument = null
var session: AuthoringSession = AuthoringSession.new()
var history: AuthoringHistory = AuthoringHistory.new()
var map_root: Node3D = null
var scatter: AuthoredScatter = null
var props: AuthoredScatter = null
var panel: AuthoringPanel = null
## The first-strokes card (AuthoringWelcome): shown once per user, until their first edit; on an
## older map with fixed ground and water it is that map's note, on every open.
var welcome: AuthoringWelcome = null
## The biome the author last picked (the Biome tool's paint), or "".
var selected_biome: String = ""
var brush: BrushTool = null
var editor: AuthoringEditor = null
## The level's tokens, as play spawns them.
var tokens: AuthoringTokens = null
## The last dressing ground fit (fit_dressing_ground_async), for measurement: {"samples",
## "ray_ms", "missed", "settled_rows", "wall_ms"}; {} for a map that is not a dressing.
var ground_fit: Dictionary = {}
## The biome designer when this session is one (BiomeDesignerHost; docs/systems/biome_designer.md):
## the proving ground instead of a map, the designer's panels instead of the tool drawer. A plain
## Node, loaded on first use (OnDemand), so the designer stays out of the start-up compile.
var designer: Node = null
## Save and autosave (a child; this controller is its host).
var saving: AuthoringSaving = null

var _game_map: GameMap = null
var _designer_config: Dictionary = {}
var _environment := LevelEnvironmentManager.new()
var _meta_history: AuthoringMetaHistory = AuthoringMetaHistory.new(self)
var _ui_layer: CanvasLayer = null
## The camera model play uses too: whole-map zoom, pan bounds, near plane, shadow reach.
var _view_fit := MapViewFit.new()
## Whether an edit may have moved the ground the camera and the tokens were fit to.
var _bounds_stale: bool = false
## Bumped by every open and by teardown, so a load still awaiting drops its result.
var _generation: int = 0
var _is_open: bool = false
var _leave_prompt: Node = null
var _recovery_prompt: Node = null
var _settings_menu: Node = null
## True once the open map's crossing textures were warmed (warm_crossings).
var _crossings_warmed: bool = false
## Live GPU contour & slope overlay mode (0 off, 1 contours, 2 slope, 3 both; authoring only).
var _contour_mode: int = 0
var _last_building_cam_basis := Basis()


func _ready() -> void:
	set_process(false)
	add_to_group(GROUP)


func _exit_tree() -> void:
	_clear_input_hints()


## Wires the controller to a fresh GameMap (already in the tree) and builds the tool drawer.
func setup(game_map: GameMap) -> void:
	_game_map = game_map
	_environment.setup(game_map)
	_view_fit.setup(game_map, _environment)
	game_map.setup_authoring()
	game_map.setup_measure_tool()
	game_map.setup_grid_overlay()
	game_map.setup_drag_ruler()
	# F3 shows the same numbers and switches play does, so a map is judged for cost as it is made.
	game_map.setup_performance_overlay()
	game_map.setup_debug_render_toggles()
	brush = game_map.setup_brush_tool()
	tokens = AuthoringTokens.new(game_map, history)
	tokens.edited.connect(mark_edited)
	_build_ui()
	var measure_tool := game_map.get_measure_tool()
	if measure_tool != null:
		measure_tool.toggled.connect(_on_measure_toggled)
	game_map.cutaway_view_changed.connect(_on_cutaway_toggled)
	brush.toggled.connect(_on_brush_toggled)
	brush.put_down.connect(
		func(put_away: ToolDescriptor) -> void:
			if put_away != null:
				panel.show_put_down(put_away.id)
	)
	brush.refused.connect(
		func(reason: String) -> void: UIManager.show_toast(reason, UIManager.TOAST_WARNING, 5.0)
	)
	PaintTool.of(brush).surface = panel.get_paint_surface()
	SculptTool.of(brush).params_changed.connect(
		func() -> void: panel.set_sculpt_params(SculptTool.of(brush))
	)
	brush.radius_changed.connect(func(_radius: float) -> void: _show_brush_values())
	# Tab switched Water's shape: its River and Pond tabs follow (Fire's pane follows in
	# FireTool.connect_pane).
	brush.shape_toggled.connect(func() -> void: panel.select_water_shape(WaterTool.of(brush).shape))
	_show_brush_values()
	saving = AuthoringSaving.new(self)
	add_child(saving)
	history.changed.connect(_on_history_changed)
	# The first edit of any kind answers what the first-strokes card was for.
	history.recorded.connect(func(_entry: Dictionary) -> void: welcome.dismiss())
	if not InputProfile.profile_changed.is_connected(_on_input_profile_changed):
		InputProfile.profile_changed.connect(_on_input_profile_changed)
	_set_base_hints()


## The environment manager for the open map (SettingsApply applies live Look and toggle edits).
func get_environment_manager() -> LevelEnvironmentManager:
	return _environment


## The GameMap this authoring controller drives.
func game_map() -> GameMap:
	return _game_map


func _build_ui() -> void:
	_ui_layer = CanvasLayer.new()
	_ui_layer.name = "AuthoringUI"
	_ui_layer.layer = Constants.LAYER_AUTHORING
	add_child(_ui_layer)
	panel = AuthoringPanel.new()
	# Map building wears the glass leaf's parchment surface (AuthoringChrome.surface_theme).
	panel.theme = AuthoringChrome.surface_theme()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ui_layer.add_child(panel)
	welcome = AuthoringWelcome.new()
	welcome.theme = AuthoringChrome.surface_theme()
	_ui_layer.add_child(welcome)
	panel.save_pressed.connect(save_async)
	panel.leave_pressed.connect(request_leave)
	panel.undo_pressed.connect(undo)
	panel.redo_pressed.connect(redo)
	panel.tokens_pressed.connect(_on_tokens_pressed)
	panel.remix_pressed.connect(remix_seed)
	AuthoringTemplateApplier.wire_controller(self)
	panel.atmosphere_pressed.connect(_on_atmosphere_pressed)
	panel.contours_pressed.connect(_on_contours_pressed)
	panel.cutaway_pressed.connect(_on_cutaway_pressed)
	panel.measure_pressed.connect(_on_measure_pressed)
	panel.settings_pressed.connect(_on_settings_pressed)
	welcome.dismissed.connect(panel.refresh_atmosphere_layout)
	welcome.visibility_changed.connect(panel.refresh_atmosphere_layout)
	_meta_history.connect_panel(panel)
	var tok_card := panel.tokens_card()
	if tok_card != null:
		tok_card.bind_tokens(tokens)
		tok_card.token_add_requested.connect(_on_token_add_requested)
	panel.biome_selected.connect(_on_biome_selected)
	panel.tool_selected.connect(_on_tool_selected)
	panel.place_selected.connect(_on_place_selected)
	panel.sculpt_selected.connect(_on_sculpt_selected)
	panel.ramp_params_changed.connect(_on_ramp_params_changed)
	panel.cliff_params_changed.connect(_on_cliff_params_changed)
	panel.sculpt_falloff_changed.connect(_on_sculpt_falloff_changed)
	panel.stamp_params_changed.connect(_on_stamp_params_changed)
	panel.erode_params_changed.connect(_on_erode_params_changed)
	panel.paint_selected.connect(_on_paint_selected)
	panel.water_shape_selected.connect(_on_water_shape_selected)
	panel.water_depth_selected.connect(_on_water_depth_selected)
	panel.water_speed_changed.connect(func(speed: float) -> void: WaterTool.of(brush).speed = speed)
	panel.bridge_kind_selected.connect(_on_bridge_kind_selected)
	panel.pick_up_requested.connect(_select_tool)
	# A greyed tool clicked or keyed says why, quietly (an info toast, not a warning).
	panel.tool_refused.connect(
		func(_id: StringName, reason: String) -> void:
			UIManager.show_toast(reason, UIManager.TOAST_INFO, 4.0)
	)
	panel.brush_size_changed.connect(func(radius: float) -> void: brush.set_radius(radius))
	panel.brush_strength_changed.connect(func(flow: float) -> void: brush.set_flow(flow))
	# A tool that brings its own pane wires it here, when the pane is built (on its first show:
	# AuthoringPanel builds those lazily); the panel's own panes signal above.
	panel.tool_pane_built.connect(_on_tool_pane_built)
	for tool in ToolRegistry.tools(ToolDescriptor.AUTHORING):
		if panel.is_tool_pane_built(tool.id):
			tool.connect_pane(self, panel.tool_pane(tool.id))


func _on_tool_pane_built(tool_id: StringName, pane: Control) -> void:
	var tool := ToolRegistry.find(tool_id)
	if tool != null:
		tool.connect_pane(self, pane)


## Opens what `request` names ({"level": LevelData or null, "new_map": NewMapDialog spec or
## absent}), after offering a leftover autosave if there is one.
func start(request: Dictionary) -> void:
	_designer_config = request.get("designer", {})
	# A biome designer session never offers, recovers or discards the author's autosave.
	if AuthoringAutosave.exists() and _designer_config.is_empty():
		_offer_recovery(request)
	else:
		_open_request(request)


func _open_request(request: Dictionary) -> void:
	var spec: Dictionary = request.get("new_map", {})
	var requested: LevelData = request.get("level")
	if requested == null:
		requested = new_level()
	if NewMap.is_enclosed_spec(spec):
		requested.look = RenderStyle.enclosed_look()
	elif not spec.is_empty():
		var season := String(spec.get("season", RenderStyle.SEASON_SUMMER))
		if RenderStyle.is_season_mood(season):
			requested.look = RenderStyle.season_look(season)
	if not spec.is_empty():
		_open_async(requested, spec, "")
	elif requested.map_document != "":
		_open_async(requested, {}, requested.get_absolute_map_document_path())
	else:
		_open_async(requested, {}, "")


## The level a new map made from the title starts as: named NewMap.DEFAULT_NAME, using the default
## painted sheet and preset mood ({}).
static func new_level() -> LevelData:
	var created := LevelData.new()
	created.level_name = NewMap.DEFAULT_NAME
	return created


## A new enclosed map (NewMap.is_enclosed_spec) opens as a block of rock with its ink top
## (start_enclosed). The rock and its seed room are where the map starts, as a biome's cover is,
## so the history is cleared after them: Undo on a fresh dungeon has nothing to take back.
func _fill_enclosed() -> void:
	if document != null and document.rooms != null:
		return
	if editor == null or not start_enclosed(editor):
		push_warning("AuthoringController: the enclosed map could not be filled with rock")
	history.clear()


## Fills `editor`'s map with rock (RoomEditor.start_floor, the floor at the ground under the map's
## middle), carves one room of SEED_ROOM_SIZE_M at the map's middle on the place's own floor (the
## document's base surface) with the Rooms tool's default walls, and stands one lamp in it at
## SEED_LAMP_XZ (LightEditor.add_light): the first frame shows lit walls and a warm pool on the ink
## board, not a blank dark block, and the room is one Delete away. False when the rock could not be
## filled.
static func start_enclosed(editor: AuthoringEditor) -> bool:
	if not editor.rooms.start_floor(RoomsTool.floor_base(editor)):
		return false
	var rect := Rect2(-SEED_ROOM_SIZE_M * 0.5, SEED_ROOM_SIZE_M)
	var surface := editor.document.base_surface
	var wall := RoomBrush.new().style
	if editor.rooms.add_room(RoomPlan.rect_room(0, rect, surface, wall)) < 0:
		push_warning(
			"AuthoringController: the seed room was refused: %s" % editor.rooms.last_problem
		)
		return true
	editor.lights.add_light("lamp", SEED_LAMP_XZ)
	return true


func _offer_recovery(request: Dictionary) -> void:
	var saved := AuthoringAutosave.read_level()
	if saved == null:
		AuthoringAutosave.discard()
		_open_request(request)
		return
	_recovery_prompt = UIManager.show_confirmation(
		"Recover an unsaved map?",
		(
			"Map building closed before “%s” was saved. Recover it, or discard it and go on?"
			% saved.level_name
		),
		"Recover",
		"Discard",
		func() -> void: _open_async(saved, {}, AuthoringAutosave.document_path(), true),
		func() -> void:
			AuthoringAutosave.discard()
			_open_request(request)
	)


## Loads and shows a map. `spec` non-empty: a new map from NewMap; else `document_path`
## names the document to read ("" for a GLB-only level, which gets an empty dressing
## document). `recovered`: the document is an autosave, so the session starts unsaved.
## `reopen`: the map is already open and its document is the one in memory (reopen_async), so
## it is built from that and the author's tool, biome and unsaved state carry over.
func _open_async(
	opened: LevelData,
	spec: Dictionary,
	document_path: String,
	recovered: bool = false,
	reopen: bool = false
) -> void:
	_generation += 1
	var generation := _generation
	_is_open = false
	ground_fit = {}
	level = opened
	offer = MapOffer.of_look(opened.look)
	_game_map.map_loading = true
	loading_started.emit()
	loading_progress.emit(0.1, NewMap.opening_status(spec))
	var loader := MapSourceLoader.new(get_tree())
	loader.separate_props = true
	loader.defer_water_mesh = true
	loader.library_choice = MapLibraryGate.ask_dialog
	loader.light_intensity_scale = opened.light_intensity_scale
	loader.foliage_overrides = opened.foliage.to_dict()
	loader.is_superseded = func() -> bool: return _superseded(generation)
	var glb := opened.get_absolute_map_path() if opened.map_path != "" else ""
	var root: Node3D = null
	# The Paint swatches, Structure pictures and Painted shaders warm on workers while the map builds.
	MapSourceLoader.warm_painter_ahead()
	panel.start_paint_swatches()
	StructureTool.warm_ahead()
	if reopen:
		# Rows whose assets the active foliage library lacks are regenerated from the biome
		# painting first (FoliageLibrary.adapt_async), then the map is built from the document.
		var adapted := await FoliageLibrary.adapt_async(document, get_tree())
		var text := FoliageLibrary.describe(adapted)
		if text != "":
			print("AuthoringController: " + text)
			UIManager.show_toast(text, UIManager.TOAST_INFO, 6.0)
		if not _superseded(generation):
			root = await loader.build_async(glb, document)
	elif not spec.is_empty():
		# The recipe runs on a worker under the loading screen (NewMapBuild).
		var made := await NewMapBuild.start(spec).wait(get_tree())
		BootTrace.mark("open: recipe done")
		if not _superseded(generation):
			root = await loader.build_async("", made)
	elif document_path != "":
		root = await loader.load_async(glb, document_path)
	elif glb != "":
		root = await loader.build_async(glb, null)
	if _superseded(generation):
		if root:
			root.free()
		return
	if root == null:
		if loader.library_canceled:
			# The player chose Cancel in the library dialog: back out quietly, not an error.
			_game_map.map_loading = false
			loading_completed.emit()
			exit_requested.emit(level)
			return
		_fail_open()
		return
	BootTrace.mark("open: map built")
	loading_progress.emit(0.8, "Placing the map...")
	_install(root, loader.document)
	var settled_rows := 0
	if document.has_base_map:
		# Rows settled onto the ground are an edit the author saves; not an undoable history
		# entry, since undoing it would only put the plants back in the air.
		loading_progress.emit(0.85, "Fitting to the ground...")
		ground_fit = await loader.fit_dressing_ground_async(map_root, _game_map, document)
		if _superseded(generation):
			return
		settled_rows = ground_fit.get("settled_rows", 0)
	await tokens.spawn_async(level, func() -> bool: return _superseded(generation))
	if _superseded(generation):
		return
	# Paint swatches and Structure pictures decode on workers here, not on the first click.
	await StructureTool.collect_ahead_async(get_tree(), loader.is_superseded)
	await panel.warm_paint_swatches_async(
		get_tree(), func() -> bool: return _superseded(generation)
	)
	if _superseded(generation):
		return
	BootTrace.mark("open: paint swatches warmed")
	panel.ensure_paint_tiles()
	LevelThumbnail.capture_settled(_game_map, level, _superseded.bind(generation), _environment)
	# Finish PainterWarmup before queueing all palette GLBs onto ResourceLoader so background
	# species loads never stall shader/script compilation behind the loading sheet.
	if not await hold_for_painter(get_tree(), _environment, _superseded.bind(generation)):
		return
	loading_progress.emit(0.9, "Preparing the palette...")
	for biome in PaletteLibrary.biomes(scatter.palette_root):
		scatter.prepare_biome(String(biome.get("id", "")))
	BootTrace.mark("open: biomes prepared")
	await _await_palette_warm(generation)
	# A map opened without a missing library's plants differs from its file until saved, so
	# leaving it asks first (MapLibraryGate).
	var left_out: bool = not (loader.library_gate.get("dropped", {}) as Dictionary).is_empty()
	var unsaved := not spec.is_empty() or recovered or settled_rows > 0 or left_out
	session = AuthoringSession.unsaved() if unsaved else AuthoringSession.new()
	session.dirty_changed.connect(_on_dirty_changed)
	# The undo entries point at the old map's nodes, so a reopen drops them.
	history.clear()
	var enclosed := not reopen and NewMap.is_enclosed_spec(spec)
	if enclosed:
		_fill_enclosed()
	if not spec.is_empty() and not document.biome_ids.is_empty():
		# The starting cover grows in across the map on worker threads.
		scatter.request_region(Rect2(-document.extent_m() * 0.5, document.extent_m()))
	_game_map.map_loading = false
	loading_progress.emit(1.0, "Ready")
	loading_completed.emit()
	panel.set_map_name(level.level_name)
	panel.set_dirty(session.is_dirty())
	panel.set_history_state(false, false)
	if panel.atmosphere_card() != null:
		panel.atmosphere_card().initialize(level, _environment.get_map_environment_config())
	if reopen:
		if selected_biome != "":
			_use_biome(selected_biome)
	else:
		if not document.biome_ids.is_empty():
			panel.select_biome(document.biome_ids[0])
			_use_biome(document.biome_ids[0])
		panel.begin_session()
	_offer_place()
	_is_open = true
	_set_base_hints()
	if enclosed:
		# The first drag over the rock draws a room: Rooms is in hand and its pane opens.
		pick_tool(RoomsTool.ID)
		panel.open_on_tool(RoomsTool.ID)
	BootTrace.mark("open: sheet dropped")
	if _designer_config.is_empty():
		saving.start_autosave()
		# An older map's note shows on every open; the first-strokes card once per user.
		welcome.show_for(editor != null and editor.terra.fixed_reason() != "", enclosed, offer)
	if enclosed:
		_frame_opening(generation)
	set_process(true)
	if not _designer_config.is_empty() and designer == null:
		designer = OnDemand.attach_biome_designer(self, _game_map, _designer_config)
	if settled_rows > 0:
		UIManager.show_toast(
			"Plants painted before were set down onto the ground. Save to keep the fix.",
			UIManager.TOAST_INFO,
			6.0
		)


## Rebuilds the open map from its document in memory, so the scatter is drawn from the
## foliage library now active (Root calls it on EventBus.foliage_library_changed; rows the new
## library cannot resolve are regenerated from the biome painting in _open_async). The camera
## is not touched, the active tool and biome and the unsaved state carry over, the undo history
## does not (its entries point at the old nodes). Waits for a scatter still growing in first.
## `replacement`: a document to open in place of the one in memory (the biome designer's season
## switch builds a fresh proving ground when the season changes the ground); the scatter's rows
## are then not copied into the old document first.
## Returns false when no map is open or a save is running.
func reopen_async(replacement: MapDocument = null) -> bool:
	if not _is_open or saving.is_saving():
		return false
	_is_open = false
	var deadline := Time.get_ticks_msec() + REOPEN_WAIT_MS
	while (
		Time.get_ticks_msec() < deadline
		and is_instance_valid(scatter)
		and (scatter.is_regenerating() or scatter.is_growing())
	):
		await get_tree().process_frame
	if replacement != null:
		document = replacement
	else:
		_sync_document()
	var was_dirty := session.is_dirty()
	var tool_id: StringName = &""
	if brush.is_active() and brush.tool != null:
		tool_id = brush.tool.id
	brush.deactivate()
	brush.editor = null
	if panel != null and panel.terra_layers_pane != null:
		panel.terra_layers_pane.unbind()
	if editor.terra.landed.is_connected(_on_terra_landed):
		editor.terra.landed.disconnect(_on_terra_landed)
	editor.terra.release_water()
	editor.rock_keeper.release()
	tokens.clear()
	_game_map.notify_map_clearing()
	if is_instance_valid(map_root):
		map_root.get_parent().remove_child(map_root)
		map_root.queue_free()
	_game_map.clear_weather()
	_environment.clear()
	_view_fit.clear()
	await _open_async(level, {}, "", was_dirty, true)
	if tool_id != &"":
		_select_tool(tool_id)
	return true


func _superseded(generation: int) -> bool:
	return generation != _generation or not is_inside_tree()


## Holds the loading screen until the first palette species has resolved and been drawn,
## at most PALETTE_WARM_TIMEOUT_MS. Authoring prepares every palette biome as a map opens:
## the first palette mesh load compiles the GPU pipelines all palette species share (30 on
## the built-in palette, a one-time 100-115 ms stall that otherwise landed on the first
## stroke), and every biome's first dab then finds its species resolved. The rest of the
## palette (180 built-in species, about 4 s) resolves in the background, one species per
## frame (docs/history/performance_log.md "First-use pipeline compilation in authoring").
func _await_palette_warm(generation: int) -> void:
	var deadline := Time.get_ticks_msec() + PALETTE_WARM_TIMEOUT_MS
	while Time.get_ticks_msec() < deadline and not _superseded(generation):
		if not scatter.has_prepared_species() or scatter.resolved_species_count() > 0:
			break
		await get_tree().process_frame
	for _frame in PALETTE_WARM_FRAMES:
		if _superseded(generation):
			return
		await get_tree().process_frame


## Keeps the loading screen up while `environment` (LevelEnvironmentManager) holds the Painted
## look for PainterWarmup (painter_pending), as play's level loader does. Until the painter's
## shaders are compiled the map is drawn in Classic: on the first map of a process that is several
## seconds, and a new enclosed map would show an open-air board under a sky (no ink top, no void,
## no lamp pools) before its own mood arrived. False when `gone` (func() -> bool) turns true.
static func hold_for_painter(tree: SceneTree, environment: Object, gone: Callable) -> bool:
	while environment != null and bool(environment.call("painter_pending")):
		await tree.process_frame
		if gone.call():
			return false
	return not gone.call()


## On a fresh enclosed map, moves Home so the seed room at the map's middle stands in the middle of
## the board's free span: right of the open tool pane and left of the first-strokes card (or of the
## window's right edge when the card is not showing). The look-at point moves, not the room, and
## the zoom stays Home's. Waits at most OPENING_PANE_FRAMES for the pane to open (open_on_tool
## waits for the rail's reveal); DrawerContainer.free_span reads where the pane's slide is heading.
func _frame_opening(generation: int) -> void:
	for _frame in OPENING_PANE_FRAMES:
		if panel.is_open or _superseded(generation):
			break
		await get_tree().process_frame
	if _superseded(generation) or not is_instance_valid(_game_map) or editor == null:
		return
	var canvas := panel.get_viewport()
	var span := DrawerContainer.free_span(canvas)
	if welcome.visible:
		var card := welcome.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, welcome.size)
		span.y = minf(span.y, card.position.x)
	var share := (span.x + span.y) * 0.5 / canvas.get_visible_rect().size.x
	_game_map.cameraholder_node.global_position += opening_shift(_game_map.camera_node, share)
	_game_map.get_camera_controller().capture_home_position()


## Where the ray through `share` of the view's width, at its middle height, meets the ground plane
## (y 0), or null.
static func _ground_under(camera: Camera3D, share: float) -> Variant:
	var view := camera.get_viewport().get_visible_rect().size
	var at := Vector2(view.x * share, view.y * 0.5)
	return Plane(Vector3.UP, 0.0).intersects_ray(
		camera.project_ray_origin(at), camera.project_ray_normal(at)
	)


## The move of the camera's holder that brings what stands at the middle of `camera`'s view to
## `share` of the view's width (0.5: no move), at the same height on screen. Flat (y 0): the holder
## slides over the ground. Exact for the orthographic table camera, whose rays are parallel, so the
## shift is the same on every ground height. Zero when a ray misses the ground plane.
static func opening_shift(camera: Camera3D, share: float) -> Vector3:
	var at_middle: Variant = _ground_under(camera, 0.5)
	var at_target: Variant = _ground_under(camera, share)
	if at_middle == null or at_target == null:
		return Vector3.ZERO
	var shift: Vector3 = at_middle - at_target
	shift.y = 0.0
	return shift


func _install(root: Node3D, loaded: MapDocument) -> void:
	map_root = root
	MapSourceLoader.install(root, _game_map, _environment, level)
	_game_map.active_map_name = level.level_name
	document = loaded
	if document == null:
		# A Blender map with nothing authored over it yet: dress it with an empty document
		# that reaches its farthest geometry. Written on the first save.
		var world := LevelEnvironmentManager.compute_map_bounds(root)
		document = NewMap.create_dressing(
			root.global_transform.affine_inverse() * world, NewMap.random_seed()
		)
	scatter = root.get_node_or_null(NodePath(MapSourceLoader.SCATTER_NODE)) as AuthoredScatter
	props = root.get_node_or_null(NodePath(MapSourceLoader.PROPS_NODE)) as AuthoredScatter
	scatter.attach_document(document)
	FoliageDensityController.apply(root)
	_view_fit.fit(root, document)
	editor = AuthoringEditor.create(document, root, history, "", true)
	# Map building shows the marks only an author needs (daylight's foot glyph); play, where the
	# live-edit service holds an editor of its own, never does.
	var light_view := root.get_node_or_null(NodePath(LightView.NODE_NAME)) as LightView
	if light_view != null:
		light_view.authoring = true
	editor.edited.connect(mark_edited)
	editor.edited.connect(func() -> void: _bounds_stale = true)
	editor.edited.connect(_refresh_tools)
	editor.edited.connect(_refresh_layers_pane)
	editor.edited.connect(_sync_cave_view_look)
	var ambience := AmbienceDirector.of(_game_map)
	if ambience != null:
		ambience.set_map_document(document)
		_sync_ambience_water_field()
		editor.edited.connect(_sync_ambience_water_field)
	if not editor.terra.landed.is_connected(_on_terra_landed):
		editor.terra.landed.connect(_on_terra_landed)
	if panel != null and panel.terra_layers_pane != null:
		panel.terra_layers_pane.bind(editor.terra)
	_set_contour_overlay(0)
	brush.deactivate()
	brush.editor = editor
	brush.unit_cell_m = level.grid_cell_size
	brush.unit_per_cell = level.display_unit_per_cell
	brush.unit_label = level.display_unit
	# The water landing's dressing computes on a worker (WaterEditor), so a stroke never freezes.
	editor.water.use_worker = true
	# A fire dab's re-plan too (FireField), on the host as on every peer.
	if is_instance_valid(editor.fire_field):
		editor.fire_field.use_worker = true
	# A crossing removed with its water is said (it vanished away from the pointer).
	editor.crossings.followed.connect(
		func(_moved: int, removed: int) -> void:
			if removed > 0:
				UIManager.show_toast(BridgeBrush.followed_text(removed), UIManager.TOAST_INFO, 5.0)
	)
	_crossings_warmed = false
	if tokens != null:
		tokens.bind_level(level)
	if panel != null:
		panel.set_remix_available(AuthoringSeedRemix.can_remix(document))
		if panel.tokens_card() != null:
			panel.tokens_card().bind_tokens(tokens)
	# Sculpt, Paint and Water carve the document's own ground, which a dressed Blender map's
	# is not: their rail items say so (ToolDescriptor.refresh).
	_refresh_tools()
	if editor.can_sculpt() and is_instance_valid(editor.terrain):
		# Builds the skirt's CPU vertex copy (45 ms on a 200 ft map) here, under the loading
		# screen, instead of in the first stroke frame that reaches the map edge
		# (docs/history/performance_log.md "In-game authoring phase 3: pinned performance pass").
		editor.terrain.refresh_skirt()
		# The water conditioner's scripts, compiled here unless BootPrecompile did behind the
		# title, instead of in the first river's release frame (53 ms).
		WaterWarm.warm()


## The authored terrain of the open map, or null (a dressed GLB map has none).
func _terrain() -> AuthoredTerrain:
	if not is_instance_valid(map_root):
		return null
	return map_root.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain


## After a sculpt stroke, undo or redo has settled (its chunks rebuilt, so their AABBs are
## exact again): sets the tokens down on the ground it left, and refits the camera and
## shadow bounds (MapViewFit) and resizes the reflection probe to the new ground, when its
## range changed.
func _refresh_bounds_after_edit() -> void:
	var terrain := _terrain()
	if (
		terrain != null
		and ((editor and editor.has_height_work()) or terrain.has_unsettled_chunks())
	):
		return
	_bounds_stale = false
	tokens.reground_after_physics()
	if not _view_fit.ground_moved():
		return
	_view_fit.refit(true)
	_environment.apply_reflection_probe(_game_map.world_viewport)


func _fail_open() -> void:
	_game_map.map_loading = false
	loading_completed.emit()
	UIManager.show_error("This map could not be opened for building.")
	exit_requested.emit(level)


func _process(_delta: float) -> void:
	if not _is_open or not is_instance_valid(_game_map):
		return
	if editor:
		# Sculpt work a stroke's frames left over drains even with the brush put away.
		editor.step_height_work()
	_view_fit.follow()
	if _bounds_stale:
		_refresh_bounds_after_edit()
	if map_root != null and is_instance_valid(_game_map.camera_node):
		var bmgr := BuildingManager.of_map(map_root)
		if bmgr != null and bmgr.building_count() > 0:
			var cb := _game_map.camera_node.global_basis
			if cb != _last_building_cam_basis:
				_last_building_cam_basis = cb
				bmgr.apply_camera(_game_map.camera_node)


func _unhandled_input(event: InputEvent) -> void:
	if not _is_open:
		return
	if designer != null:
		return  # The designer has its own undo and no tool shortcuts.
	if AnimatedCanvasLayerPanel.any_open():
		return  # A full-screen modal sheet (Settings, Help, confirm) owns keyboard input.
	var win := get_window()
	var focused := (
		win.gui_get_focus_owner() if win != null else get_viewport().gui_get_focus_owner()
	)
	if focused is LineEdit or focused is TextEdit:
		return  # Text input owns keyboard shortcuts while editing a name or field.
	if event.is_action_pressed("ui_undo"):
		undo()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_redo"):
		redo()
		get_viewport().set_input_as_handled()
	elif AuthoringChrome.is_save_key(event):
		save_async()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey:
		var brush_active := brush != null and brush.is_active()
		if tokens != null and tokens.handle_shortcut(event, brush_active):
			get_viewport().set_input_as_handled()
			return
		# A rail tool's bare letter picks it as its rail item would: its pane shows, a hub opens on
		# its last tab, and the letter pressed again steps to the hub's next tab. The panel's pick
		# signals the controller back (_on_tool_selected). The key of a tool the map leaves out
		# (MapOffer) is not the tool's here: the event passes on.
		var tool := ToolRegistry.for_shortcut(event, ToolDescriptor.AUTHORING)
		if tool != null and tool.on_rail and offer.shows(tool.id):
			panel.pick_rail_tool(tool.id)
			get_viewport().set_input_as_handled()


# ============================================================================
# Editing seams
# ============================================================================


## Records one edit of the map (every stroke, rename, undo and redo).
func mark_edited() -> void:
	session.mark_edited()


## Undoes the newest edit, with undo's tick (StrokeSound) when there was one. Behind a press waiting
## for the ground (GroundPresses.defer) it waits too, so it undoes that press.
func undo() -> void:
	if not (editor and editor.presses.defer(undo)):
		_step_history(false)


## Redoes the newest undone edit, with redo's tick when there was one (waiting as undo()).
func redo() -> void:
	if not (editor and editor.presses.defer(redo)):
		_step_history(true)


func _step_history(is_redo: bool) -> void:
	_finish_brush_gesture()
	var done := history.redo() if is_redo else history.undo()
	if done != "":
		StrokeSound.play_history(is_redo)
		UIManager.show_toast(
			("Redone: %s" if is_redo else "Undone: %s") % done, UIManager.TOAST_INFO, 1.6
		)
		mark_edited()
		_bounds_stale = true
		_refresh_tools()


## A stroke or prop gesture in progress becomes its own history entry before undo or redo
## moves through the stack.
func _finish_brush_gesture() -> void:
	if brush:
		brush.finish_gesture()
	elif editor:
		editor.commit_prop_edit()
	if editor:
		# A water edit still in flight records first, so undo takes it back (not the one before);
		# with the core on its derive stays queued and nothing waits but a trace (finish_water).
		editor.terra.finish_water()


func _on_history_changed() -> void:
	if panel:
		panel.set_history_state(
			history.can_undo(),
			history.can_redo(),
			history.next_undo_label(),
			history.next_redo_label()
		)
	_refresh_layers_pane()


func _on_terra_landed(_redo: bool) -> void:
	_refresh_layers_pane()
	_sync_ambience_water_field()


func _sync_ambience_water_field() -> void:
	var ambience := AmbienceDirector.of(_game_map)
	if ambience == null:
		return
	var sess: TerraSession = (
		editor.terra.session() if editor != null and editor.terra != null else null
	)
	var view: TerraWaterView = (
		sess.bridge.water_view() if sess != null and sess.bridge != null else null
	)
	var field: Variant = view.get(&"field") if view != null else null
	if field is WaterField:
		if ambience.get_water_field() != field:
			ambience.set_water_field(field as WaterField)
		else:
			ambience.mark_water_dirty()
	else:
		ambience.mark_water_dirty()


func _refresh_layers_pane() -> void:
	if panel != null and panel.terra_layers_pane != null:
		panel.terra_layers_pane.refresh()


func _on_dirty_changed(dirty: bool) -> void:
	panel.set_dirty(dirty)


func _on_name_changed(new_name: String) -> void:
	_meta_history.apply_name(new_name)


func _on_tokens_pressed() -> void:
	if _is_open and panel != null and tokens != null:
		tokens.toggle_card(panel.tokens_card(), brush)


func _on_token_add_requested(pack_id: String, asset_id: String, variant_id: String) -> void:
	if tokens != null:
		tokens.place_catalog_asset(pack_id, asset_id, variant_id, brush)


## Deterministically re-rolls `document.map_seed` via MapRecipeRegen while preserving sculpted and
## built layers, pushing one undoable snapshot onto `history`. Pass `new_seed >= 0` to pin a seed.
func remix_seed(new_seed: int = -1) -> Dictionary:
	_finish_brush_gesture()
	var result := AuthoringSeedRemix.remix(
		document,
		history,
		scatter,
		_terrain(),
		editor.fire_field if editor != null else null,
		new_seed,
		panel.palette_root if panel != null else PaletteLibrary.DEFAULT_ROOT,
		_on_seed_remixed
	)
	if bool(result.get("ok", false)):
		UIManager.show_toast(
			"Remixed map seed (%d)" % int(result["seed"]), UIManager.TOAST_INFO, 2.4
		)
	elif String(result.get("error", "")) != "":
		UIManager.show_toast(String(result["error"]), UIManager.TOAST_WARNING, 4.0)
	return result


func _on_seed_remixed() -> void:
	mark_edited()
	_bounds_stale = true
	_sync_ambience_water_field()


func _on_atmosphere_pressed() -> void:
	if not _is_open or level == null or offer.enclosed or panel == null:
		return
	var card := panel.atmosphere_card()
	if card == null:
		return
	if not card.visible:
		card.initialize(level, _environment.get_map_environment_config())
	card.toggle()


func _on_atmosphere_look_changed(look: Dictionary) -> void:
	_meta_history.apply_look(look)


func _on_atmosphere_environment_changed(preset: String, overrides: Dictionary) -> void:
	_meta_history.apply_environment(preset, overrides)


func _on_atmosphere_changed(preset: String, overrides: Dictionary, look: Dictionary) -> void:
	_meta_history.apply_atmosphere(preset, overrides, look)


func _sync_cave_view_look() -> void:
	var view := CaveView.of_map(map_root)
	if view == null:
		return
	view.connect_environment(_environment)


func _on_atmosphere_sun_changed(settings: SunSettings) -> void:
	_meta_history.apply_sun(settings)


func _on_atmosphere_weather_changed(overrides: Dictionary) -> void:
	_meta_history.apply_weather(overrides)


func _on_measure_pressed() -> void:
	var measure_tool := _game_map.get_measure_tool() if is_instance_valid(_game_map) else null
	if measure_tool != null:
		measure_tool.toggle()


func _on_measure_toggled(active: bool) -> void:
	if panel != null:
		panel.set_measure_active(active)


func _on_contours_pressed() -> void:
	_set_contour_overlay((_contour_mode + 1) % 4)


func _set_contour_overlay(mode: int) -> void:
	_contour_mode = clampi(mode, 0, 3)
	var step_m := document.tier_height_m if document != null else 1.5
	_environment.set_contour_overlay(_contour_mode, step_m)
	if panel != null:
		panel.set_contour_mode(_contour_mode)


func _on_cutaway_pressed() -> void:
	if is_instance_valid(_game_map):
		_game_map.cutaway_view = not _game_map.cutaway_view


func _on_cutaway_toggled(active: bool) -> void:
	if panel != null:
		panel.set_cutaway_active(active)


func _on_settings_pressed() -> void:
	if is_instance_valid(_settings_menu):
		return
	_settings_menu = UIManager.open_settings()


func _on_input_profile_changed(_new_profile: InputProfile.Profile) -> void:
	_set_base_hints()


func _set_base_hints() -> void:
	var brush_owns := brush != null and brush.is_active()
	UIManager.set_hints(CameraRig.play_hints(false, brush_owns))


func _clear_input_hints() -> void:
	if InputProfile.profile_changed.is_connected(_on_input_profile_changed):
		InputProfile.profile_changed.disconnect(_on_input_profile_changed)
	UIManager.clear_tool_hints()
	UIManager.clear_hints()


## A picked biome becomes the Biome brush's paint and switches to that brush.
func _on_biome_selected(biome_id: String) -> void:
	_use_biome(biome_id)
	_select_tool(AuthoringPanel.TOOL_BIOME)


## Makes `biome_id` the Biome brush's paint and starts loading its assets and ground surface
## on background threads, so the first stroke with it does not wait on loads.
func _use_biome(biome_id: String) -> void:
	selected_biome = biome_id
	if editor:
		editor.prepare_biome(biome_id)
	elif is_instance_valid(scatter):
		scatter.prepare_biome(biome_id)
	if brush:
		BiomeTool.of(brush).biome_id = biome_id
		BiomeTool.of(brush).tint = CursorTints.biome_tint(biome_id)
	# Silent; also opens the biome's group in the Place picker.
	panel.select_biome(biome_id)


func _on_tool_selected(tool_id: StringName) -> void:
	_select_tool(tool_id)


func _on_place_selected(biome_id: String, species_key: String) -> void:
	if editor == null:
		return
	_use_place_rule(biome_id, species_key)
	_select_tool(AuthoringPanel.TOOL_PLACE)


## Fits the Place pane to the open map (AuthoringPanel.offer_place): on an enclosed map the piece
## it picks is the one a click places, with no tool switched.
func _offer_place() -> void:
	var lead := PlaceTool.lead_biome(document, panel.palette_root) if offer.enclosed else ""
	var key := panel.offer_place(lead, offer.enclosed)
	if key != "" and editor != null and brush != null:
		_use_place_rule(lead, key)


## Makes species `species_key` of palette biome `biome_id` the one a Place click sets, its assets
## loading ahead of the first click.
func _use_place_rule(biome_id: String, species_key: String) -> void:
	var place := PlaceTool.of(brush)
	place.rule = editor.species_rule(biome_id, species_key)
	for asset_id in place.rule.get("assets", []):
		if is_instance_valid(props):
			props.prepare_assets([asset_id])


## A picked Sculpt tile becomes the Sculpt brush's operation and switches to that brush.
func _on_sculpt_selected(tile: int) -> void:
	if brush:
		var mode := SculptTool.of(brush)
		mode.tile = tile
		panel.show_sculpt_options(tile)
		panel.set_sculpt_params(mode)
	_select_tool(AuthoringPanel.TOOL_SCULPT)


func _on_ramp_params_changed(width: float, bank: float, curve: int) -> void:
	if brush == null:
		return
	var mode := SculptTool.of(brush)
	mode.ramp_width = width
	mode.ramp_bank = bank
	mode.ramp_curve = curve
	brush.redraw()


func _on_cliff_params_changed(
	drop_height: float, width: float, drop_side: float, crispness: float, scree: float
) -> void:
	if brush == null:
		return
	var mode := SculptTool.of(brush)
	mode.cliff_drop_height = drop_height
	mode.cliff_width = width
	mode.cliff_drop_side = drop_side
	mode.cliff_crispness = crispness
	mode.cliff_scree = scree
	brush.redraw()


func _on_sculpt_falloff_changed(falloff: int, noise: float) -> void:
	if brush == null:
		return
	var mode := SculptTool.of(brush)
	mode.falloff_profile = falloff
	mode.noise_amount = noise


func _on_stamp_params_changed(stamp_kind: int, radius: float, height: float) -> void:
	if brush == null:
		return
	var mode := SculptTool.of(brush)
	mode.stamp_kind = stamp_kind
	mode.stamp_radius = radius
	mode.stamp_height = height
	brush.redraw()


func _on_erode_params_changed(talus_deg: float, hydraulic: float) -> void:
	if brush == null:
		return
	var mode := SculptTool.of(brush)
	mode.erode_talus_deg = talus_deg
	mode.erode_hydraulic = hydraulic
	brush.redraw()


## A picked Paint tile becomes the Paint brush's surface (its textures start loading so the
## first dab binds them from the cache) and switches to that brush. A surface that cannot
## take a slot says why at once rather than on the first press.
func _on_paint_selected(surface: String) -> void:
	use_surface(surface)
	if editor != null:
		var reason := editor.surface_refusal(surface)
		if reason != "":
			UIManager.show_toast(reason, UIManager.TOAST_WARNING, 5.0)
	_select_tool(AuthoringPanel.TOOL_PAINT)


## Makes `surface` the Paint brush's surface and ring tint, starts loading its textures and
## binding its ground layer (so the first dab sets only uniforms) and shows its tile as
## picked, without a signal.
func use_surface(surface: String) -> void:
	if brush == null:
		return
	PaintTool.of(brush).surface = surface
	PaintTool.of(brush).tint = CursorTints.surface_tint(surface)
	panel.select_paint_surface(surface)


## Binds the ground layers a Dress in `kit` paints (its road, door path and plaza surfaces)
## ahead of the Dress (SettlementBarLink.prepare_dress; the Street tool's bar calls it when it
## shows an undressed street).
func prepare_dress(kit: String) -> void:
	SettlementBarLink.prepare_dress(editor, kit)


## A picked Water tile (River or Pond) becomes the Water brush's shape and switches to it.
func _on_water_shape_selected(shape: int) -> void:
	if brush:
		WaterTool.of(brush).shape = shape
	_select_tool(AuthoringPanel.TOOL_WATER)


## A picked depth tile becomes the depth the Water brush's next stroke makes.
func _on_water_depth_selected(depth: int) -> void:
	if brush:
		WaterTool.of(brush).depth = depth
		_show_brush_values()
	_select_tool(AuthoringPanel.TOOL_WATER)


## Shows the brush's size and strength in the Advanced rows, and the Water tool's width (its
## radius clamped to the depth's narrowest channel, as a full width) and flow.
func _show_brush_values() -> void:
	var water := WaterTool.of(brush)
	panel.set_brush_values(brush.get_radius(), brush.get_flow())
	panel.set_water_values(2.0 * water.radius(brush.get_radius()), water.speed)


## Shows on the rail which tools the open map can take, tool by tool
## (ToolDescriptor.refresh), then what the map offers over that (AuthoringPanel.apply_offer):
## after the map opens and after every edit, undo and redo.
func _refresh_tools() -> void:
	if editor == null or panel == null:
		return
	for tool in ToolRegistry.tools(ToolDescriptor.AUTHORING):
		tool.refresh(self)
	panel.apply_offer(offer)


## A picked Bridge tile becomes the kind the Bridge tool lays and switches to it. The pane's
## tile follows (without a signal), so a kind picked another way (a render job's
## `bridge_kind`) shows in the pane as the tile would.
func _on_bridge_kind_selected(kind: int) -> void:
	if brush:
		BridgeTool.of(brush).kind = kind
	if panel != null and panel.bridge_pane != null:
		panel.bridge_pane.select_kind(kind)
	_select_tool(AuthoringPanel.TOOL_BRIDGE)


## Once per map, when the Bridge tool opens: starts loading the textures a crossing on this
## map would bind (the palette planks and each map biome's cliff rock) on background threads,
## then 0.4 s later makes the crossing materials of the map's biomes (their shaders build), so
## the first placement pays for neither (17 ms of first use on the main thread).
func warm_crossings() -> void:
	if _crossings_warmed or not is_instance_valid(map_root):
		return
	_crossings_warmed = true
	var generation := _generation
	get_tree().create_timer(0.4).timeout.connect(
		func() -> void:
			if not _superseded(generation) and is_instance_valid(map_root):
				AuthoredCrossings.of_map(map_root).warm_materials(document.biome_ids)
	)


## Disables the Paint tiles that cannot take a slot (all MapDocument.PAINT_SURFACE_LIMIT, 64,
## hold paint) with the reason in their tooltips; enables them all otherwise. The slot walk
## only runs when all are taken (AuthoringEditor.surface_refusal). Then orders the Built
## tiles for the map.
func refresh_paint_limits() -> void:
	if editor == null or panel == null:
		return
	var reason := ""
	if document.surface_ids.size() >= MapDocument.PAINT_SURFACE_LIMIT:
		reason = editor.surface_refusal("")
	panel.set_paint_limits(reason, document.surface_ids)
	_refresh_paint_order()


## Orders the Paint tool's Built tiles for the biomes on the map: the painted ones in
## document order, then the base's (the palette's first biome on the base surface), whose
## palette path_surfaces come first. A default the author has not replaced follows.
func _refresh_paint_order() -> void:
	var biomes := document.biome_ids.duplicate()
	for biome in PaletteLibrary.biomes(panel.palette_root):
		if biome.get("ground_surface", "") == document.base_surface:
			if not biomes.has(String(biome.id)):
				biomes.append(String(biome.id))
			break
	if panel.order_paint_tiles(biomes):
		use_surface(panel.get_paint_surface())


## Picks tool `tool_id` again: what a tile of a registry tool's own pane does (ToolDescriptor
## .connect_pane), so a brush put down with a right click comes back with the pick.
func pick_tool(tool_id: StringName) -> void:
	_select_tool(tool_id)


## Switches the brush to tool `tool_id` (a ToolRegistry id) and activates it, as its
## descriptor allows: a tool the open map does not offer (MapOffer) or cannot take is refused
## (Sculpt and Paint need a map whose ground is the document's), and a tool with nothing to work
## with yet is switched to but left put down (the Biome brush before a biome is picked).
func _select_tool(tool_id: StringName) -> void:
	var tool := ToolRegistry.find(tool_id)
	if brush == null or not _is_open or tool == null or tool.brush_mode == null:
		return
	if not offer.offers(tool_id) or not tool.can_select(self):
		return
	brush.use_tool(tool)
	if not tool.armed(self):
		brush.deactivate()
		return
	tool.prepare(self)
	brush.activate()
	panel.set_active_tool(tool_id)
	refresh_tool_hints()


## Tints the rail item of the tool whose brush is active.
func _on_brush_toggled(active: bool) -> void:
	var tool := brush.tool if active else null
	panel.set_active_tool(tool.id if tool != null else &"")
	refresh_tool_hints()


## Lays the active tool's own keys on the hint bar (ToolDescriptor.key_hints), or clears the
## layer while no brush is down (leaving MeasureTool's own keys intact if Measure is active).
func refresh_tool_hints() -> void:
	var active := brush != null and brush.is_active() and brush.tool != null
	if active:
		UIManager.set_tool_hints(brush.tool.key_hints(brush))
		return
	var measure := _game_map.get_measure_tool() if is_instance_valid(_game_map) else null
	if measure != null and measure.is_active():
		return
	UIManager.clear_tool_hints()


## Copies what the scene holds back into the document and the level: the scatter and props
## rows (their AuthoredScatter nodes hold the current rows) with the grass-mass anchors, the
## tokens' placements, and the map name.
func _sync_document() -> void:
	if is_instance_valid(scatter):
		document.scatter = scatter.rows_by_asset()
		document.mass_anchors = ScatterMass.anchors_entry(scatter.mass_anchors, document.scatter)
	if is_instance_valid(props):
		document.props = props.rows_by_asset()
	tokens.write_placements(level)
	level.level_name = panel.get_map_name()


# ============================================================================
# Saving
# ============================================================================


## Saves the map into its level folder (AuthoringSaving.save_async: a snapshot written on a
## worker, then level.json and a thumbnail). Keeps the drawer open. Returns true on success.
func save_async() -> bool:
	return await saving.save_async()


## Writes `doc` and `saved` into the level's folder on the calling thread (render jobs and
## tests; AuthoringSaving.write_level documents it).
static func write_level(saved: LevelData, doc: MapDocument, thumbnail: Image) -> bool:
	return AuthoringSaving.write_level(saved, doc, thumbnail)


# --- AuthoringSaving's host -----------------------------------------------------------


func is_session_open() -> bool:
	return _is_open


func sync_document() -> void:
	_sync_document()


## False while half-regenerated rows or height work would be autosaved.
func can_autosave() -> bool:
	var regenerating := is_instance_valid(scatter) and scatter.is_regenerating()
	return not regenerating and not (editor and editor.has_height_work())


## A manual save's waits and fixes before it syncs: the height work and any scatter
## regeneration land first, so what is saved is what is shown.
func prepare_save_async() -> void:
	if editor:
		# Kept rocks and regrowth come with the height work (core on: over frames, GroundPresses).
		await editor.presses.settle_async(get_tree())
	while is_instance_valid(scatter) and scatter.is_regenerating():
		await get_tree().process_frame
	# Every token is saved standing on the ground as it is now (TokenGrounding).
	await get_tree().physics_frame
	if not is_inside_tree():
		return
	tokens.reground_all()


## The world viewport as it is now (no drawer: that lives on its own layer), or null.
func capture_thumbnail() -> Image:
	if not is_instance_valid(_game_map):
		return null
	return LevelThumbnail.capture(_game_map.world_viewport)


# ============================================================================
# Leaving
# ============================================================================


## Leave authoring: at once when everything is saved, else after asking whether to save,
## discard, or keep editing.
func request_leave() -> void:
	if is_instance_valid(_leave_prompt) or saving.is_saving():
		return
	if not _is_open or not session.is_dirty():
		_leave()
		return
	panel.set_leave_pending(true)
	_leave_prompt = UIManager.show_choice(
		"Leave with unsaved changes?",
		"The changes to “%s” are not saved yet." % panel.get_map_name(),
		"Save and leave",
		"Discard",
		"Cancel",
		_save_and_leave,
		_discard_and_leave
	)
	_leave_prompt.closed.connect(_on_leave_prompt_closed)


func _on_leave_prompt_closed(_confirmed: bool) -> void:
	_leave_prompt = null
	if panel:
		panel.set_leave_pending(false)


func _save_and_leave() -> void:
	if await save_async():
		_leave()


func _discard_and_leave() -> void:
	saving.discard_autosave()
	_leave()


## Leaves at once, asking nothing (the biome designer asks about its own unsaved biome).
func leave_now() -> void:
	_leave()


func _leave() -> void:
	_is_open = false
	saving.teardown()
	exit_requested.emit(level)


## Called by Root when the state exits: drops any load in flight and releases Escape.
func teardown() -> void:
	_generation += 1
	_is_open = false
	set_process(false)
	if brush:
		brush.deactivate()
		brush.editor = null
	var measure_tool := _game_map.get_measure_tool() if is_instance_valid(_game_map) else null
	if measure_tool != null:
		if measure_tool.is_active():
			measure_tool.deactivate()
		if measure_tool.toggled.is_connected(_on_measure_toggled):
			measure_tool.toggled.disconnect(_on_measure_toggled)
	if is_instance_valid(_game_map):
		_game_map.cutaway_view = false
		if _game_map.cutaway_view_changed.is_connected(_on_cutaway_toggled):
			_game_map.cutaway_view_changed.disconnect(_on_cutaway_toggled)
	_set_contour_overlay(0)
	if panel != null and panel.terra_layers_pane != null:
		panel.terra_layers_pane.unbind()
	if editor:
		if editor.terra.landed.is_connected(_on_terra_landed):
			editor.terra.landed.disconnect(_on_terra_landed)
		editor.terra.release_water()
		editor.rock_keeper.release()
	if tokens:
		tokens.clear()
	if saving:
		saving.teardown()
	if panel:
		panel.end_session()
	if welcome:
		welcome.visible = false  # Leaving is not putting it away: the next map shows it again.
	if is_instance_valid(_settings_menu) and _settings_menu.has_method(&"_cleanup_overlay"):
		_settings_menu.call(&"_cleanup_overlay")
	for prompt in [_leave_prompt, _recovery_prompt, _settings_menu]:
		if is_instance_valid(prompt) and prompt.is_inside_tree():
			prompt.queue_free()
	_leave_prompt = null
	_recovery_prompt = null
	_settings_menu = null
	_clear_input_hints()
	_view_fit.clear()
	_environment.clear()
