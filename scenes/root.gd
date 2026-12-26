extends Node3D

## Root scene controller - manages application state and scene transitions.
##
## Uses a state stack to support overlay states (like PAUSED on top of PLAYING).
## - change_state(): Replaces entire stack with a new base state
## - push_state(): Adds overlay state on top of current state
## - pop_state(): Removes top overlay state, returning to previous
##
## Root is the state machine and the wiring between the states' views and its helpers, each a
## child it sets up once:
## - SessionFlow (scenes/session_flow.gd): the way into a hosted session and out of it. Host,
##   Join (in place on the title's card), the room full screen in ROOM (RoomScreen), Set out,
##   leaving, and the network events that move Root between TITLE_SCREEN, ROOM and PLAYING.
## - TableMover (scenes/table_mover.gd): moving the table between the session's maps (the
##   drawer's Move the table here, return_to_room()) and what each map keeps of the session;
##   Root carries a move out (_on_table_level_chosen()), or SessionFlow opens the room.
## - LevelFlow (scenes/level_flow.gd): a table's load and the loading overlay, the level and
##   the state stream a client receives, and the party set out on each new table.
## Every path into play (host, client, solo, a table move) hands its level over in
## pending_level, which LevelFlow clears once the load completes or fails.
## A hosted session goes TITLE > ROOM (Host or Join), ROOM > PLAYING (Set out), PLAYING >
## PLAYING (Move the table here), PLAYING > ROOM (Return everyone to the room), and ROOM or
## PLAYING > TITLE (leave, or the host ends the session); the table of transitions is in
## docs/NETWORKING.md ("Sessions, the room and the table").

signal state_changed(old_state: State, new_state: State)

## The values are fixed: UIManager.ROOT_STATE_*, the validation bridge's state names and the
## net scenarios use the numbers.
enum State {
	TITLE_SCREEN = 0,
	ROOM = 1,  ## A hosted session between maps: everyone connected, no table out
	# 2 is unused: the numbers are fixed (see above).
	PLAYING = 3,
	PAUSED = 4,
	AUTHORING = 5,  ## Building or dressing a map in the game view (offline only)
	# 6 is unused: the first-launch graphics warm-up is not a state, it runs behind the title
	# (_start_warmup).
}

const TITLE_SCREEN_SCENE := preload("res://scenes/states/title_screen/title_screen.tscn")
## Loaded on first Level Editor request (_ensure_app_menu) so AppMenu and LevelEditor stay off
## the start-up graph.
const APP_MENU_SCENE_PATH := "res://scenes/ui/app_menu.tscn"
## The table's scenes and scripts, loaded when a table is first needed (on_demand.gd explains why).
const GAME_MAP_SCENE_PATH := "res://scenes/states/playing/game_map.tscn"
const LEVEL_PLAY_CONTROLLER_PATH := "res://scenes/states/playing/level_play_controller.gd"
const AUTHORING_CONTROLLER_PATH := "res://scenes/states/authoring/authoring_controller.gd"
const PAUSE_OVERLAY_SCENE := preload("res://scenes/states/paused/pause_overlay.tscn")
const UPDATE_DIALOG_SCENE := preload("res://scenes/ui/update_dialog.tscn")
## Where leaving authoring returns to.
const RETURN_TO_TITLE := &"title"
const RETURN_TO_EDITOR := &"editor"

## The level the next table sets out, on every path into play (host, client and solo), from the
## request until its load completes or fails (LevelFlow); null otherwise. Entering ROOM, the
## host's is the map it opened the room with, shelved and selected (SessionFlow).
var pending_level: LevelData = null

var _state_stack: Array[State] = []
var _title_screen: TitleScreen = null
var _app_menu: CanvasLayer = null
var _game_map: Node3D = null
var _pause_overlay: CanvasLayer = null
## The table (LevelPlayController): made by _ensure_table() when a session or a map first needs it.
var _level_play_controller: Node = null
## A table's load and the loading overlay, and a client's level and state stream
var _level_flow: LevelFlow = null
## Moves the table between the session's maps and keeps each map's session state
var _table_mover: TableMover = null
## Host, Join, the room and leaving a session
var _session_flow: SessionFlow = null
var _startup_update_check_pending: bool = false
var _authoring_controller: Node = null
## What the next AUTHORING state opens: {"level": LevelData or null, "new_map": spec,
## "return_to": RETURN_TO_*}. See request_authoring().
var _authoring_request: Dictionary = {}
## The new-map dialog (NewMapDialog) and the warm-up screen (GraphicsWarmupScreen), made through
## OnDemand on first use so neither is compiled at start-up.
var _new_map_dialog: Node = null
var _warmup_screen: Node = null
## A first launch's graphics warm-up has not finished (GraphicsWarmup.should_run()); it runs
## behind the title (_start_warmup), and what would open a map waits for it (_when_warm).
var _warmup_pending: bool = false
## What runs once the warm-up is done (the latest title action that had to wait), or null.
var _warmup_action: Callable = Callable()
## The first-run quality pick while it runs behind the title (OnDemand.quality_pick), or null.
var _quality_pick: Node = null
## Whether the first entry into TITLE_SCREEN starts the startup update check (not for Steam,
## which updates the game itself). Consumed by _take_startup_update_check().
var _update_check_on_title: bool = false


func _init() -> void:
	BootTrace.mark("main scene loaded")


func _ready() -> void:
	BootTrace.mark("Root _ready (autoloads ready)")
	# Check the saved renderer preference first -- it may relaunch the process
	# entirely (see its own doc comment), so there is no reason to do any other
	# startup work first.
	StartupSettings.apply_startup_rendering_method()

	# Apply saved graphics settings (fullscreen, vsync) before any UI is shown
	StartupSettings.apply_startup_graphics_settings()
	BootTrace.mark("startup settings applied")

	# The saved foliage library (a dev setting) before anything reads the palette, the graphics
	# warm-up included.
	FoliageLibrary.apply_saved()
	BootTrace.mark("foliage library served")

	# Setup core systems
	_setup_level_play_controller()
	_setup_download_notifications()
	# Network signals (hosting, the room, disconnects and player events while in-game)
	_setup_session_flow()
	BootTrace.mark("root controllers built")

	# Connect to level manager signals
	LevelManager.level_loaded.connect(_on_level_loaded)

	# Connect EventBus signals — allows UIManager and other systems to request
	# state changes without importing this script.
	EventBus.pause_requested.connect(func(): push_state(State.PAUSED))
	EventBus.resume_requested.connect(func(): pop_state())
	EventBus.open_editor_requested.connect(_on_open_editor_requested)
	EventBus.foliage_library_changed.connect(_on_foliage_library_changed)
	EventBus.biome_designer_requested.connect(_on_biome_designer_requested)

	# Skip in-app updates for Steam users — Steam handles updates. The check starts on the
	# first title screen.
	_update_check_on_title = OS.get_environment("SteamAppId").is_empty()

	# Enter initial state: always the title; a first launch warms its graphics behind it.
	BootTrace.watch_launch(get_tree())
	_warmup_pending = GraphicsWarmup.should_run()
	BootTrace.mark("warm-up decided: %s" % _warmup_pending)
	push_state(State.TITLE_SCREEN)
	BootTrace.mark("initial state entered")
	# The play and authoring code compiles in slices while the title idles (BootPrecompile). On a
	# first launch the warm-up's screen goes first: its scripts reach the same web, and compiling
	# them on the main thread was a 2.1 s frame.
	var precompile := BootPrecompile.new()
	precompile.name = "BootPrecompile"
	if _warmup_pending:
		precompile.first = PackedStringArray([OnDemand.GRAPHICS_WARMUP_SCREEN])
		precompile.first_loaded.connect(_start_warmup, CONNECT_ONE_SHOT)
		IdleThrottle.busy = true
	else:
		precompile.tree_exited.connect(_compile_shaders_behind, CONNECT_ONE_SHOT | CONNECT_DEFERRED)
	add_child(precompile)
	# Slows the frame rate while the window is in the background (Settings > Graphics).
	IdleThrottle.install(self)


func _exit_tree() -> void:
	if is_in_state(State.AUTHORING):
		_exit_authoring_state()
	if is_in_state(State.PLAYING):
		_exit_playing_state()
	_state_stack.clear()
	GraphicsWarmup.finish_behind()
	RenderStyle.release_warmup()
	GraphicsWarmup.release_materials()
	_release_static_caches()


## Releases lazily-loaded static GPU textures, materials, queues, and native singletons before
## RenderingDevice::finalize(). Uses ResourceLoader.has_cached() + load() so none of these paths
## enter the start-up script graph (test_boot_graph).
static func _release_static_caches() -> void:
	for call_pair: Array in [
		["res://painter/painter_occlusion_gpu.gd", &"begin_shutdown"],
		["res://utils/light/light_pool_field.gd", &"release_shared"],
		["res://painter/painter_tuft_atlas.gd", &"clear_cache"],
		["res://utils/water/water_glb_utils.gd", &"clear_cache"],
		["res://utils/environment_presets.gd", &"clear_cache"],
		["res://utils/library/surface_store.gd", &"clear_textures"],
		["res://scenes/states/playing/token_spawn_queue.gd", &"clear_shared"],
		["res://scenes/terrain/water_grid.gd", &"reset_shared"],
		["res://painter/trees/tree_impostor.gd", &"clear_cache"],
		["res://painter/sheet.gd", &"clear_cache"],
		["res://scenes/effects/fire_look.gd", &"release_book"],
		["res://scenes/terrain/fire_field_smoke.gd", &"release_book"],
	]:
		var path: String = call_pair[0]
		if ResourceLoader.has_cached(path):
			(load(path) as GDScript).call(call_pair[1] as StringName)
	for null_prop: Array in [
		["res://scenes/terrain/ground_grid.gd", &"_plant_wet"],
		["res://scenes/terrain/authored_water.gd", &"_fall_material"],
		["res://scenes/terrain/authored_water.gd", &"_carrier_keeper"],
		["res://painter/painter_brushes.gd", &"_texture"],
		["res://painter/trees/tree_brushes.gd", &"_texture"],
		["res://painter/sky_noise_lut.gd", &"_texture"],
		["res://painter/sky_noise_lut.gd", &"_image"],
		["res://utils/terrain/ground_accents.gd", &"_noise_texture"],
		["res://scenes/effects/fire_look.gd", &"_material"],
		["res://scenes/effects/fire_look.gd", &"_flame_mesh"],
		["res://scenes/effects/fire_look.gd", &"_mesh"],
		["res://scenes/terrain/fire_field_smoke.gd", &"_material"],
		["res://scenes/states/playing/events/ground_burn.gd", &"_lobe_texture"],
	]:
		var path: String = null_prop[0]
		if ResourceLoader.has_cached(path):
			(load(path) as GDScript).set(null_prop[1] as StringName, null)
	if ResourceLoader.has_cached("res://scenes/terrain/ground_grid.gd"):
		RenderingServer.global_shader_parameter_set(&"live_wet_tex", null)
	for dict_prop: Array in [
		["res://scenes/states/playing/avatar_thumbnails.gd", &"_cache"],
		["res://utils/swatch_textures.gd", &"_cache"],
		["res://utils/biome_thumbnail.gd", &"_cache"],
		["res://utils/structure/structure_thumbnail.gd", &"_cache"],
	]:
		var path: String = dict_prop[0]
		if ResourceLoader.has_cached(path):
			var held: Variant = (load(path) as GDScript).get(dict_prop[1] as StringName)
			if held is Dictionary:
				(held as Dictionary).clear()
	for native_entry: Array in [
		["res://utils/scatter/scatter_native.gd", &"_native", &""],
		["res://utils/terraform/water_bodies_native.gd", &"_native", &"_checked"],
		["res://painter/trees/tree_tables_native.gd", &"_native", &"_checked"],
		["res://painter/buildings/manner_native.gd", &"_native", &"_checked"],
		["res://utils/visibility/visibility_native.gd", &"_cached", &"_checked"],
		["res://utils/fire/fire_native.gd", &"_cached", &"_checked"],
		["res://utils/map/map_rows_codec.gd", &"_native_inst", &"_native_checked"],
		["res://utils/terraform/terra_core.gd", &"_open_core_inst", &"_open_core_checked"],
	]:
		var path: String = native_entry[0]
		if ResourceLoader.has_cached(path):
			var scr := load(path) as GDScript
			scr.set(native_entry[1] as StringName, null)
			var flag := native_entry[2] as StringName
			if flag != &"":
				scr.set(flag, false)


## A launch that does not warm compiles the covered shaders behind the idle title once the
## precompile is done, so a map's first frames do not (GraphicsWarmup.compile_behind). A door
## into a map stops it (_ensure_table).
func _compile_shaders_behind() -> void:
	if is_inside_tree() and GraphicsWarmup.compile_behind():
		BootTrace.mark("shaders: compiling behind the title")
	_start_painter_warmup()
	_start_quality_pick()


## Compiles the painter's shaders on a worker behind the title (PainterWarmup).
func _start_painter_warmup() -> void:
	if is_inside_tree():
		RenderStyle.start_warmup()
		BootTrace.mark("painter: compiling behind the title")


## Starts the first-run quality pick behind the quiet title (it waits for the shaders compiling
## behind it, and a door into a map stops it: _ensure_table). Loads nothing while its flag is off.
func _start_quality_pick() -> void:
	if is_inside_tree() and _level_play_controller == null and not is_instance_valid(_quality_pick):
		_quality_pick = OnDemand.quality_pick(self)


## Starts the first launch's graphics warm-up behind the title (GraphicsWarmupScreen with its bar
## hidden), once BootPrecompile has its scene loaded. A title action already waiting shows the bar.
func _start_warmup() -> void:
	BootTrace.mark("warm-up: starting behind the title")
	_warmup_screen = OnDemand.graphics_warmup_screen(_on_warmup_finished)
	# By name: the screen (GraphicsWarmupScreen) is made by OnDemand, off the start-up graph.
	_warmup_screen.set("background", not _warmup_action.is_valid())
	add_child(_warmup_screen)


func _on_warmup_finished() -> void:
	_warmup_pending = false
	IdleThrottle.set_busy(false)
	GraphicsWarmup.warm_compute_pipelines()
	_start_painter_warmup()
	var screen := _warmup_screen
	_warmup_screen = null
	if not _warmup_action.is_valid():
		if screen:
			screen.queue_free()
		_start_quality_pick()
		return
	var action := _warmup_action
	_warmup_action = Callable()
	BootTrace.mark("warm-up: the waiting door runs")
	action.call()
	BootTrace.mark("warm-up: the waiting door ran")
	# The screen (its viewport and samples) goes a frame later, so freeing it and entering a map
	# are not one long frame (about 100 ms apart); its bar stays under the
	# door's own overlay meanwhile.
	if screen and is_inside_tree():
		get_tree().process_frame.connect(screen.queue_free, CONNECT_ONE_SHOT)
	elif screen:
		screen.queue_free()


## Runs `action` now, or once the first launch's warm-up is done: a map must not open on pipelines
## still compiling (a compile on first sight of water or fire). Meanwhile the warm-up's bar shows
## over the title; the latest action to wait is the one that runs.
func _when_warm(action: Callable) -> void:
	if not _warmup_pending:
		action.call()
		return
	_warmup_action = action
	if _warmup_screen:
		# By name: the screen (GraphicsWarmupScreen) is made by OnDemand, off the start-up graph.
		_warmup_screen.call("show_progress")
	# A door passed on the way here (the new-map dialog) stopped the precompile; the wait is long
	# enough to finish it on its worker, so the map's entry does not compile the rest on the main
	# thread (a 5 s frame after an early click, measured). One worker at a time: a stopped one
	# still finishing its script goes first.
	if BootPrecompile.current != null or not is_inside_tree():
		return
	var stopped := get_node_or_null("BootPrecompile")
	if stopped != null:
		if not stopped.tree_exited.is_connected(_resume_precompile):
			stopped.tree_exited.connect(_resume_precompile, CONNECT_ONE_SHOT | CONNECT_DEFERRED)
	else:
		_resume_precompile()


func _resume_precompile() -> void:
	if not _warmup_pending or BootPrecompile.current != null:
		return
	var precompile := BootPrecompile.new()
	precompile.name = "BootPrecompileAfterWarmup"
	add_child(precompile)


## Whether entering `state` waits for a first launch's warm-up: the offline doors into a map
## (playing and authoring). A session's doors wait at the title instead (host, join, resume), so
## the network never waits on a state change. Pure.
static func waits_for_warmup(state: State, networked: bool) -> bool:
	return not networked and (state == State.PLAYING or state == State.AUTHORING)


## FoliageLibrary switched the palette: rebuild the open map so its scatter draws the new
## plants. Authoring reopens from its document in memory (camera, tool and biome kept). A solo
## table reloads its level through play_level, which sets the tokens out again from the level's
## saved placements; a networked table is left alone, since a reload would clear every peer's
## table, and says so.
func _on_foliage_library_changed(_library: String) -> void:
	match get_current_state():
		State.AUTHORING:
			if _authoring_controller:
				_authoring_controller.reopen_async()
		State.PLAYING:
			var level: LevelData = _level_play_controller.active_level_data
			if level == null or _level_play_controller.is_loading():
				return
			if NetworkManager.is_networked():
				UIManager.show_toast(
					"Foliage library changed. Reload the map to draw it.", UIManager.TOAST_INFO
				)
				return
			pending_level = level
			_level_play_controller.play_level(level)


func _setup_download_notifications() -> void:
	# Connect to AssetManager.downloader signals for user feedback
	AssetManager.downloader.download_completed.connect(_on_asset_download_completed)
	AssetManager.downloader.download_failed.connect(_on_asset_download_failed)


func _on_asset_download_completed(
	_pack_id: String, _asset_id: String, _variant_id: String, _local_path: String
) -> void:
	# Download success is shown quietly via the download queue UI
	pass


func _on_asset_download_failed(
	pack_id: String, asset_id: String, _variant_id: String, error: String
) -> void:
	var display_name = AssetManager.get_asset_display_name(pack_id, asset_id)
	UIManager.show_error("Failed to download " + display_name + ": " + error)


## The table's helpers, built at start-up without the table itself: the loading overlay and the
## table mover. The table (LevelPlayController, which names the whole play and authoring code) is
## made by _ensure_table() when a session starts or a map first opens, so the title does not
## compile it (perf audit boot2).
func _setup_level_play_controller() -> void:
	# Before TableMover listens for the same signal, so the table exists when it does.
	NetworkManager.connection_state_changed.connect(_on_network_state_for_table)
	_level_flow = LevelFlow.new()
	_level_flow.name = "LevelFlow"
	add_child(_level_flow)
	_level_flow.setup(self)
	_table_mover = TableMover.new()
	_table_mover.name = "TableMover"
	add_child(_table_mover)
	_table_mover.setup()
	_table_mover.level_chosen.connect(_on_table_level_chosen)


## Makes the table (LevelPlayController) once, on the first session or map, and hands it to
## everything that listens to it. The loads and the loading overlay come first, so the party is
## set out on a loaded table before TableMover's own level_loaded handler runs.
func _ensure_table() -> void:
	if _level_play_controller != null:
		return
	GraphicsWarmup.stop_behind()
	if is_instance_valid(_quality_pick):
		# By name: the pick (QualityPick) is made by OnDemand, off the start-up graph.
		_quality_pick.call("abort")
	_quality_pick = null
	BootPrecompile.finish_current()
	var table_script: GDScript = load(LEVEL_PLAY_CONTROLLER_PATH)
	_level_play_controller = table_script.new()
	add_child(_level_play_controller)
	# The party (players' avatars) lands on this table after each map change (SessionParty).
	NetworkManager.session.party.attach(_level_play_controller)
	_level_flow.bind_table(_level_play_controller)
	_table_mover.bind_table(_level_play_controller)
	var app_menu_controller := _app_menu.get_node_or_null("AppMenu") if _app_menu else null
	if app_menu_controller:
		app_menu_controller.setup(_level_play_controller)


func _on_network_state_for_table(_old_state: Variant, _new_state: Variant) -> void:
	_ensure_table()


## After TableMover's setup: the flow's network handlers run after the mover's and the
## keeper's (SessionFlow._ready()).
func _setup_session_flow() -> void:
	_session_flow = SessionFlow.new()
	_session_flow.name = "SessionFlow"
	_session_flow.setup(self, _table_mover, _level_flow.loading_overlay)
	add_child(_session_flow)
	# A join from the title's card: its progress and failure show on the card.
	_session_flow.join_status.connect(
		func(state: StringName, message: String) -> void:
			if _title_screen:
				_title_screen.show_join_status(state, message)
	)


## Makes the AppMenu (and LevelEditor behind it) on first editor request so neither compiles at
## start-up.
func _ensure_app_menu() -> Variant:
	if not is_instance_valid(_app_menu):
		_app_menu = (load(APP_MENU_SCENE_PATH) as PackedScene).instantiate()
		add_child(_app_menu)
		var app_menu_controller: Variant = _app_menu.get_node_or_null("AppMenu")
		if app_menu_controller:
			# By name: AppMenuController loads on first editor request, off the start-up graph.
			app_menu_controller.play_level_requested.connect(_on_play_level_requested)
			app_menu_controller.build_map_requested.connect(
				func(level: LevelData) -> void: request_authoring(level, RETURN_TO_EDITOR)
			)
			app_menu_controller.hide_editor_button()
			if _level_play_controller != null:
				app_menu_controller.setup(_level_play_controller)
	return _app_menu.get_node_or_null("AppMenu") if is_instance_valid(_app_menu) else null


func _on_open_editor_requested(level_path: String = "") -> void:
	var app_ctrl: Variant = _ensure_app_menu()
	if app_ctrl:
		app_ctrl.open_level_editor(level_path)


## The title's Resume: the keeper reads the session and asks the flow to host it
## (SessionKeeper.host_requested), and the room opens with its shelf. A session's door: it waits
## for a first launch's warm-up (_when_warm).
func _on_resume_requested(id: String) -> void:
	_when_warm(_table_mover.keeper.resume.bind(id))


func _on_play_level_requested(level_data: LevelData) -> void:
	# In the room a map only goes out through Set out, so the clients follow it.
	if get_current_state() == State.ROOM and NetworkManager.is_host():
		pending_level = level_data
		_session_flow.set_out_pending()
		return

	# If already in PLAYING state, reload the level directly
	if get_current_state() == State.PLAYING and _level_play_controller:
		# Set pending data to prevent level_cleared from triggering title screen
		# Note: Don't clear this until loading completes (play_level is async)
		pending_level = level_data
		# The party leaves with the session before the load clears the table.
		NetworkManager.session.party.take()
		_level_play_controller.play_level(level_data)
		# pending_level is cleared by LevelFlow when loading completes

		# Broadcast level data to clients if we're the host
		if NetworkManager.is_host():
			NetworkManager.broadcast_level_data(level_data.to_dict())
		return

	# Otherwise, store level data and transition to PLAYING state
	pending_level = level_data
	change_state(State.PLAYING)


## Get the current (topmost) state
func get_current_state() -> State:
	if _state_stack.size() > 0:
		return _state_stack[-1]
	return State.TITLE_SCREEN


## True when `state` is anywhere on the stack: PLAYING stays under a PAUSED pushed over it.
func is_in_state(state: State) -> bool:
	return state in _state_stack


## The table's GameMap in PLAYING and AUTHORING, else null.
func get_game_map() -> Node3D:
	return _game_map


## Push a new state onto the stack (for overlay states like PAUSED)
func push_state(state: State) -> void:
	var old_state := get_current_state()
	_state_stack.push_back(state)
	_enter_state(state)
	state_changed.emit(old_state, state)
	EventBus.state_changed.emit(old_state, state)


## Pop the top state from the stack (returns to previous state)
func pop_state() -> void:
	if _state_stack.size() <= 1:
		return  # Don't pop the last state
	var old_state: State = _state_stack.pop_back()
	_exit_state(old_state)
	var new_state := get_current_state()
	state_changed.emit(old_state, new_state)
	EventBus.state_changed.emit(old_state, new_state)


## Replace the entire state stack with a new base state
func change_state(new_state: State) -> void:
	if _warmup_pending and waits_for_warmup(new_state, NetworkManager.is_networked()):
		_when_warm(change_state.bind(new_state))
		return
	var old_state := get_current_state()
	if new_state == old_state and _state_stack.size() == 1:
		return

	# Exit all current states (top to bottom)
	while _state_stack.size() > 0:
		var state_to_exit: State = _state_stack.pop_back()
		_exit_state(state_to_exit)

	# Push the new base state
	_state_stack.push_back(new_state)
	_enter_state(new_state)

	state_changed.emit(old_state, new_state)
	EventBus.state_changed.emit(old_state, new_state)


## True once, on the first call, when the startup update check is wanted.
func _take_startup_update_check() -> bool:
	var take := _update_check_on_title
	_update_check_on_title = false
	return take


func _enter_state(state: State) -> void:
	match state:
		State.TITLE_SCREEN:
			_title_screen = TITLE_SCREEN_SCENE.instantiate()
			add_child(_title_screen)
			# Connect title screen signals
			# A session's doors wait for a first launch's warm-up here (waits_for_warmup).
			_title_screen.host_game_requested.connect(
				func(info: Dictionary) -> void: _when_warm(_session_flow.host_from_title.bind(info))
			)
			_title_screen.join_requested.connect(
				func(code: String) -> void: _when_warm(_session_flow.join_session.bind(code))
			)
			_title_screen.join_cancel_requested.connect(_session_flow.cancel_join)
			_title_screen.resume_requested.connect(_on_resume_requested)
			_title_screen.play_solo_requested.connect(_on_play_solo_requested)
			_title_screen.build_map_requested.connect(
				func(preset: Dictionary) -> void: request_authoring(null, RETURN_TO_TITLE, preset)
			)
			_title_screen.design_biome_requested.connect(
				func() -> void: OnDemand.show_biome_designer_picker(self)
			)
			_title_screen.edit_map_requested.connect(_on_edit_map_requested)
			var title_app_ctrl = _app_menu.get_node_or_null("AppMenu") if _app_menu else null
			if title_app_ctrl:
				title_app_ctrl.hide_editor_button()
			if _take_startup_update_check():
				_check_for_updates_on_startup()
		State.ROOM:
			_ensure_table()
			_session_flow.enter_room()
		State.PLAYING:
			_enter_playing_state()
		State.PAUSED:
			_enter_paused_state()
		State.AUTHORING:
			_enter_authoring_state()


func _enter_playing_state() -> void:
	# Instantiate GameMap
	_ensure_table()
	_game_map = (load(GAME_MAP_SCENE_PATH) as PackedScene).instantiate()
	BootTrace.mark("play: table instantiated")
	add_child(_game_map)
	BootTrace.mark("play: table in the tree")

	# Setup bidirectional references between LevelPlayController and GameMap
	_level_play_controller.setup(_game_map)
	_game_map.setup(_level_play_controller)
	_connect_room_drawer()
	BootTrace.mark("play: table set up")

	# Hide the AppMenu "Level Editor" button during gameplay — the pause
	# menu provides "Edit Level" instead.
	var app_ctrl = _app_menu.get_node_or_null("AppMenu") if _app_menu else null
	if app_ctrl:
		app_ctrl.hide_editor_button()

	# Handle networked vs local play
	# Note: Don't clear pending_level until loading completes (play_level is async)
	# LevelFlow clears it once the table has loaded or the load ends
	if NetworkManager.is_host() and pending_level:
		# Host: Load level and broadcast to clients
		if not _level_play_controller.play_level(pending_level):
			push_error("Root: Failed to play level")
		else:
			# Broadcast level data to all clients
			NetworkManager.broadcast_level_data(pending_level.to_dict())
	elif NetworkManager.is_client():
		# Client: Listen for level data and state updates from host
		_level_flow.start_client_table()
	elif pending_level:
		# Local play: Just load the level
		if not _level_play_controller.play_level(pending_level):
			push_error("Root: Failed to play level")
		BootTrace.mark("play: load started")


## The room drawer over the table: Move the table here, the shelf rows' Save into map and
## Discard changes (TableMover), and Leave or End session.
func _connect_room_drawer() -> void:
	var menu = _game_map.gameplay_menu.get_node_or_null("GameplayMenu")
	# By name: naming GameplayMenuController here would load the play web at start-up.
	var drawer: RoomDrawer = menu.get("room_drawer") if menu else null
	if drawer:
		drawer.move_table_requested.connect(_table_mover.request_move)
		drawer.leave_requested.connect(_on_pause_main_menu_requested)
		_table_mover.attach_panel(drawer.panel)


func _exit_state(state: State) -> void:
	match state:
		State.TITLE_SCREEN:
			if _title_screen:
				if BootTrace.enabled:
					_title_screen.tree_exited.connect(BootTrace.mark.bind("title left the tree"))
				_title_screen.queue_free()
				_title_screen = null
			_session_flow.end_join()
		State.ROOM:
			_session_flow.exit_room()
		State.PLAYING:
			_exit_playing_state()
		State.PAUSED:
			_exit_paused_state()
		State.AUTHORING:
			_exit_authoring_state()


func _exit_playing_state() -> void:
	# Disconnect network signals
	if is_instance_valid(_level_flow):
		_level_flow.stop_client_table()

	# The session file keeps the table as it stands; a move counting down goes with it.
	if is_instance_valid(_table_mover):
		_table_mover.table_closing()

	# Clear the level and reset loading state
	if is_instance_valid(_level_play_controller):
		_level_play_controller.reset_loading_state()
		_level_play_controller.clear_level_tokens()
		_level_play_controller.clear_level_map()

	# Remove GameMap
	if is_instance_valid(_game_map):
		_game_map.queue_free()
		_game_map = null


## The level TableMover chose for the table: set out from the room, or the table moved to it
## in play (over the pause menu too).
func _on_table_level_chosen(level: LevelData) -> void:
	if get_current_state() == State.PAUSED:
		pop_state()
	_on_play_level_requested(level)


## PLAYING > ROOM (host): Return everyone to the room, the table move with the room as its
## destination (TableMover: the notice, then the move; the table is kept as it is).
func return_to_room() -> void:
	if not NetworkManager.is_host() or State.PLAYING not in _state_stack:
		return
	_table_mover.request_move(TableMover.ROOM)


func _on_play_solo_requested(level_info: Dictionary) -> void:
	var level := LevelManager.load_level(String(level_info.get("path", "")), false)
	if level == null:
		UIManager.show_error(MapLoadError.for_info(level_info))
		return
	_on_play_level_requested(level)


func _on_level_loaded(_level_data: LevelData) -> void:
	pending_level = _level_data
	change_state(State.PLAYING)


# ============================================================================
# Authoring
# ============================================================================


## Opens map building for `level` (null: a level made there). A level with a map opens at
## once (a GLB-only level as a dressing layer over its Blender map); otherwise the new-map
## dialog asks for a size and starting biome first, and canceling it changes nothing.
## `return_to` (RETURN_TO_TITLE or RETURN_TO_EDITOR) is where leaving goes back to. `preset`
## is what the library's New map card chose (NewMapDialog.preset: size and seed).
func request_authoring(level: LevelData, return_to: StringName, preset := {}) -> void:
	var refusal := authoring_refusal(level, NetworkManager.is_networked())
	if refusal != "":
		UIManager.show_warning(refusal)
		return
	if level != null and level.has_map():
		_begin_authoring({"level": level, "return_to": return_to})
		return
	if is_instance_valid(_new_map_dialog):
		return
	_new_map_dialog = OnDemand.new_map_dialog(
		preset,
		func(spec: Dictionary) -> void:
			_begin_authoring({"level": level, "new_map": spec, "return_to": return_to})
	)
	add_child(_new_map_dialog)


## Why map building cannot open for `level` right now, or "" when it can. Authoring is
## offline only (a session only ever receives a finished, saved map), and a built-in res://
## map has no level folder to write a document into. Pure.
static func authoring_refusal(level: LevelData, networked: bool) -> String:
	if networked:
		return "Maps are built offline. Leave the session to build or edit a map."
	if level != null and level.map_path.begins_with("res://"):
		return "Built-in maps cannot be edited in the game."
	return ""


## Opens biome `biome_id` of library `library_id` in the biome designer: the draft is compiled
## and laid over the palette, then the proving ground opens as an authoring session
## (docs/systems/biome_designer.md). Offline only, like map building.
func _on_biome_designer_requested(library_id: String, biome_id: String) -> void:
	var refusal := authoring_refusal(null, NetworkManager.is_networked())
	if refusal != "":
		UIManager.show_warning(refusal)
		return
	var prepared := OnDemand.prepare_biome_designer(library_id, biome_id)
	if not prepared["ok"]:
		UIManager.show_error(String(prepared["error"]))
		return
	_begin_authoring(prepared["request"])


func _begin_authoring(request: Dictionary) -> void:
	_authoring_request = request
	var app_ctrl = _app_menu.get_node_or_null("AppMenu") if _app_menu else null
	if app_ctrl:
		app_ctrl.close_level_editor()
	change_state(State.AUTHORING)


func _on_edit_map_requested(level_info: Dictionary) -> void:
	var level := LevelManager.load_level(String(level_info.get("path", "")), false)
	if level == null:
		UIManager.show_error(MapLoadError.for_info(level_info))
		return
	request_authoring(level, RETURN_TO_TITLE)


func _enter_authoring_state() -> void:
	BootTrace.mark("authoring: state entered")
	_ensure_table()
	_game_map = (load(GAME_MAP_SCENE_PATH) as PackedScene).instantiate()
	add_child(_game_map)
	var authoring_script: GDScript = load(AUTHORING_CONTROLLER_PATH)
	_authoring_controller = authoring_script.new()
	_authoring_controller.name = "AuthoringController"
	add_child(_authoring_controller)
	_level_flow.track_authoring(_authoring_controller)
	_authoring_controller.exit_requested.connect(_on_authoring_exit_requested)
	_authoring_controller.setup(_game_map)
	var app_ctrl = _app_menu.get_node_or_null("AppMenu") if _app_menu else null
	if app_ctrl:
		app_ctrl.hide_editor_button()
	BootTrace.mark("authoring: scene built")
	_authoring_controller.start(_authoring_request)


func _exit_authoring_state() -> void:
	if is_instance_valid(_authoring_controller):
		_authoring_controller.teardown()
		_authoring_controller.queue_free()
		_authoring_controller = null
	if is_instance_valid(_level_flow):
		_level_flow.end_loading()
	if is_instance_valid(_game_map):
		_game_map.queue_free()
		_game_map = null


## Back to where authoring was opened from: the title (its level list is rebuilt on entry,
## so a saved map shows with its new thumbnail), or the Level Editor on the same level.
func _on_authoring_exit_requested(level: LevelData) -> void:
	var return_to: StringName = _authoring_request.get("return_to", RETURN_TO_TITLE)
	_authoring_request = {}
	change_state(State.TITLE_SCREEN)
	if return_to != RETURN_TO_EDITOR:
		return
	var app_ctrl: Variant = _ensure_app_menu()
	if app_ctrl:
		app_ctrl.open_level_editor_with_level(level)


# ============================================================================
# Paused
# ============================================================================


func _enter_paused_state() -> void:
	# Only pause the game tree in local (non-networked) games
	# Networked games continue running with the menu as an overlay
	if not NetworkManager.is_networked():
		get_tree().paused = true

	# Show pause overlay
	_pause_overlay = PAUSE_OVERLAY_SCENE.instantiate()
	add_child(_pause_overlay)

	# Connect pause overlay signals
	if _pause_overlay.has_signal("resume_requested"):
		_pause_overlay.resume_requested.connect(_on_pause_resume_requested)
	if _pause_overlay.has_signal("main_menu_requested"):
		_pause_overlay.main_menu_requested.connect(_on_pause_main_menu_requested)
	if _pause_overlay.has_signal("room_requested"):
		_pause_overlay.room_requested.connect(_on_pause_room_requested)
	if _pause_overlay is PauseOverlay and _level_play_controller:
		(_pause_overlay as PauseOverlay).watch_table(_level_play_controller)


func _on_pause_resume_requested() -> void:
	pop_state()


## Pause > Return everyone to the room: resume, then move the table to the room.
func _on_pause_room_requested() -> void:
	pop_state()
	return_to_room()


## PLAYING > TITLE: leave the table (a client leaves the session, the host ends it). The
## title comes first, so a client's own disconnect is not read as a lost connection (which
## would leave a "connection to the host was lost" dialog over the title).
func _on_pause_main_menu_requested() -> void:
	var networked := NetworkManager.is_networked()
	if not networked:
		get_tree().paused = false
	change_state(State.TITLE_SCREEN)
	if networked:
		NetworkManager.disconnect_game()


func _exit_paused_state() -> void:
	# Hide pause overlay
	if _pause_overlay:
		_pause_overlay.queue_free()
		_pause_overlay = null

	# Resume the game tree (only needed for local games that were actually paused)
	if not NetworkManager.is_networked():
		get_tree().paused = false


# ============================================================================
# Update Checking
# ============================================================================


func _check_for_updates_on_startup() -> void:
	# Wait a moment for the title screen to fully load before checking
	await get_tree().create_timer(1.0).timeout

	if not is_instance_valid(self):
		return

	# Only check if we're still on the title screen
	if get_current_state() == State.TITLE_SCREEN:
		_startup_update_check_pending = true

		# Connect one-shot handler for startup check only
		UpdateManager.update_available.connect(_on_startup_update_available, CONNECT_ONE_SHOT)
		UpdateManager.update_check_complete.connect(_on_startup_check_complete, CONNECT_ONE_SHOT)

		UpdateManager.check_for_updates()


func _on_startup_update_available(release_info: Dictionary) -> void:
	_startup_update_check_pending = false
	# Disconnect the complete signal since we got an update
	if UpdateManager.update_check_complete.is_connected(_on_startup_check_complete):
		UpdateManager.update_check_complete.disconnect(_on_startup_check_complete)

	# Show the update dialog
	var dialog = UPDATE_DIALOG_SCENE.instantiate()
	add_child(dialog)
	dialog.setup(release_info)


func _on_startup_check_complete(_has_update: bool) -> void:
	_startup_update_check_pending = false
	# Disconnect the available signal since check is done
	if UpdateManager.update_available.is_connected(_on_startup_update_available):
		UpdateManager.update_available.disconnect(_on_startup_update_available)
