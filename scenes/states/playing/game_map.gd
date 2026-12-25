class_name GameMap
extends GameMapBase

## Main game map controller for the playing state.
## Manages camera movement/zoom, the lo-fi visual effect, and token context menus.
##
## ARCHITECTURE (SubViewport-based rendering):
## The 3D scene renders to a SubViewport, then the lo-fi shader is applied as a
## 2D post-process via SubViewportContainer's material. This approach properly
## handles transparent objects (glass, water, particles, selection glow) - they
## all receive the lo-fi effect correctly.
##
## Scene structure:
##   GameMap (Node3D) - this script
##   ├── WorldViewportLayer (CanvasLayer, layer=-1)
##   │   └── SubViewportContainer (lo-fi shader applied here)
##   │       └── SubViewport
##   │           ├── CameraHolder/Camera3D
##   │           ├── MapContainer (map geometry, environment)
##   │           └── DragController (tokens)
##   └── GameplayMenu (CanvasLayer - UI on top)
##
## INPUT HANDLING NOTE:
## Camera zoom uses _input() instead of _unhandled_input() because input events
## routed through SubViewportContainer may not reach _unhandled_input on this node.
## Keyboard camera movement still uses _unhandled_key_input() which works correctly.
##
## LO-FI EFFECT:
## Toggle via set_lofi_enabled(bool) or Settings menu. The effect is applied
## by setting a ShaderMaterial on viewport_container. See lofi_canvas.gdshader.

## Emitted whenever non-destructive Cutaway View toggles on or off (hides cave overhang roofs and
## multi-story building roofs without modifying MapDocument or FowField).
signal cutaway_view_changed(enabled: bool)
## Emitted when the user presses N in play mode to toggle the Map Pins panel.
signal pins_panel_toggle_requested

## A dragged token's ground downcast starts this far above the terrain's highest ground.
const DRAG_GROUND_CAST_CLEARANCE_M := 1.0

## True in authoring mode (Root.State.AUTHORING, see setup_authoring()): the GameplayMenu is
## hidden and never set up. Tokens drag as in play while no brush is active.
var authoring_mode: bool = false
## Set by an owner that loads a map without a LevelPlayController (AuthoringController), so
## input and the camera wait during that load exactly as they do during a play-time load.
var map_loading: bool = false
## Active map name set by an owner without a LevelPlayController (AuthoringController), so F3
## logs the active map name instead of "unknown".
var active_map_name: String = ""
## The eye view sets this while it is the view: the world viewport is raised to MSAA 4x and put
## back to the player's Antialiasing setting when it goes false (EyeView.activate / deactivate).
var eye_view_antialiasing: bool = false:
	set(active):
		eye_view_antialiasing = active
		if _visual_effects != null:
			_visual_effects.set_eye_view_antialiasing(active)
## Non-destructive Cutaway View: hides cave overhang roofs (`CaveView` / `CaveOverhangCollar`) and
## multi-story building roofs (`BuildingView`) without modifying terrain data or fog-of-war state.
var cutaway_view: bool = false:
	set(enabled):
		if cutaway_view == enabled:
			return
		cutaway_view = enabled
		_apply_cutaway_to_tree(map_container, enabled)
		if (
			not authoring_mode
			and building_play_controller != null
			and building_play_controller.has_buildings()
		):
			building_play_controller.set_cutaway_floor(
				0 if enabled else building_play_controller.max_floor_count()
			)
		cutaway_view_changed.emit(enabled)

## Live Play Dynamic Fog of War controller (default OFF, created by setup_visibility_tools()).
var visibility_controller: VisibilityController = null
## 3D Line-of-Sight & Cover Sightline Preview tool (created by setup_visibility_tools()).
var los_preview: LosPreviewOverlay = null
## Play-mode multi-story enterable building floor switcher & clickable synced doors controller.
var building_play_controller: BuildingPlayController = null
## Live VTT HUD controller (Initiative tracker, Dice roller + log, P2P sync).
var vtt_hud: VttHudController = null
## Shared Networked Pings & GM Focus Beacons controller (Play mode).
var ping_controller: PingController = null
## 3D Floating Map Annotations & Numbered Room/Trap Pins controller (Play mode).
var map_pins_controller: MapPinsController = null
## Director's Cut Camera Bookmarks, Synced Eye-View Reveals & Scene Beats controller (Play mode).
var director_controller: DirectorController = null
## Terrain-colliding 3D painted dice tray (lazily created on first Play roll; idle = 0 cost).
var dice_tray: Dice3DTray = null

var _level_play_controller: LevelPlayController = null
var _measure_tool: MeasureTool = null
var _sun_gizmo: SunGizmoTool = null
var _brush_tool: BrushTool = null
var _grid_overlay: GridOverlay = null
var _drag_ruler: DragRuler = null
var _weather_renderer: WeatherRenderer = null
var _weather_environment: LevelEnvironmentManager = null
var _action_history: GameplayActionHistory = null
var _visual_effects: VisualEffectsController = null
var _grid_visibility: GridVisibilityController = null
var _token_context_menu: TokenContextMenuController = null
var _drag_place: DragPlaceController = null
var _camera_controller: CameraController = null
var _ground_thinner: GroundThinner = null
var _perf_overlay: PerformanceOverlay = null
var _debug_render_toggles: DebugRenderToggles = null
var _perf_overlay_container: VBoxContainer = null
## The map's authored terrain, or null (set_ground_terrain).
var _ground_terrain: AuthoredTerrain = null
## True when the map has water surfaces (set_ground_terrain).
var _has_water: bool = false
## The ground the grid overlay draws on, or null for the fixed band (set_grid_ground).
var _grid_ground: GroundHeightField = null

@onready var viewport_container: SubViewportContainer = $WorldViewportLayer/SubViewportContainer
@onready var world_viewport: SubViewport = $WorldViewportLayer/SubViewportContainer/SubViewport
@onready
var cameraholder_node: Node3D = $WorldViewportLayer/SubViewportContainer/SubViewport/CameraHolder
@onready var camera_node: Camera3D = get_node(
	"WorldViewportLayer/SubViewportContainer/SubViewport/CameraHolder/Camera3D"
)
@onready
var map_container: Node3D = $WorldViewportLayer/SubViewportContainer/SubViewport/MapContainer
@onready var drag_and_drop_node: DragController = get_node(
	"WorldViewportLayer/SubViewportContainer/SubViewport/DragController"
)

@onready var gameplay_menu: CanvasLayer = $GameplayMenu


## Forward to CameraController -- kept callable as GameMap.compute_aspect_corrected_size(...)
## because test_camera_aspect_correction.gd calls it exactly that way.
static func compute_aspect_corrected_size(
	height: float, vp_size: Vector2i, reference_aspect: float
) -> float:
	return CameraController.compute_aspect_corrected_size(height, vp_size, reference_aspect)


## Whether [param event] must skip the active modal world tool (sun gizmo,
## measure tool) in _input() and be left for the GUI.
##
## A mouse button landing on a UI control belongs to that control -- the release
## every bit as much as the press. Godot's Slider clears its drag grab only when
## its own gui_input() sees the button-up (scene/gui/slider.cpp), so a release
## consumed out here leaves the slider tracking the pointer with the button up,
## until something else happens to drop the viewport's mouse focus: the Visuals drawer's
## sliders would stick while Aim Sun is on.
##
## [param tool_is_dragging] is the one exception: a drag that began out on the
## 3D view owns the whole gesture and still needs its release, even if the
## pointer has since crossed over a panel.
static func should_bypass_world_tool(
	event: InputEvent, over_gui: bool, tool_is_dragging: bool
) -> bool:
	if event is not InputEventMouseButton:
		return false
	return over_gui and not tool_is_dragging


func _ready() -> void:
	_action_history = GameplayActionHistory.new()
	_action_history.name = "GameplayActionHistory"
	add_child(_action_history)
	_visual_effects = VisualEffectsController.new()
	_visual_effects.name = "VisualEffectsController"
	add_child(_visual_effects)
	_visual_effects.setup(self)
	_grid_visibility = GridVisibilityController.new()
	_grid_visibility.name = "GridVisibilityController"
	add_child(_grid_visibility)
	_grid_visibility.setup(self)
	_token_context_menu = TokenContextMenuController.new()
	_token_context_menu.name = "TokenContextMenuController"
	add_child(_token_context_menu)
	_token_context_menu.setup(self)
	_drag_place = DragPlaceController.new()
	_drag_place.name = "DragPlaceController"
	add_child(_drag_place)
	_camera_controller = CameraController.new()
	_camera_controller.name = "CameraController"
	add_child(_camera_controller)
	_camera_controller.setup(self)
	_ground_thinner = GroundThinner.new()
	_ground_thinner.name = "GroundThinner"
	add_child(_ground_thinner)
	_ground_thinner.setup(self)
	vtt_hud = VttHudController.new()
	vtt_hud.name = "VttHudController"
	add_child(vtt_hud)
	if drag_and_drop_node != null:
		drag_and_drop_node.gui_blocked = _is_mouse_over_gui
		drag_and_drop_node.drag_committed.connect(_on_play_drag_committed)
	# The Interface size changes the window's content scale, which also fires size_changed.
	get_window().size_changed.connect(_match_world_render)
	_match_world_render()


## Keep the board's viewport at the output's pixel size (WorldView: window pixels from 1080p up to
## 4K, the 1080p-class size below, every position still in canvas units through the viewport's 2D
## size override) and its 3D render at the Render scale of that. A lower Render scale (or Auto on
## a small window) draws fewer pixels and FSR 1.0 upscales them (RenderScale; Settings applies a
## new choice the same way).
func _match_world_render() -> void:
	WorldView.apply_layout(viewport_container, world_viewport, get_window())
	RenderScale.apply_to(world_viewport, get_window(), RenderScale.current)


## Setup with a reference to the level play controller
func setup(level_play_controller: LevelPlayController) -> void:
	_level_play_controller = level_play_controller
	_setup_visibility_tools()
	_setup_tactical_tools()
	_drag_place.setup(self, Callable(_level_play_controller, "spawn_asset"))

	# Store home camera position for reset (Home key).
	_camera_controller.capture_home_position()

	# Pass the controller to the gameplay menu
	if gameplay_menu:
		var menu_controller := (
			gameplay_menu.get_node_or_null("GameplayMenu") as GameplayMenuController
		)
		if menu_controller:
			menu_controller.setup(level_play_controller)
			menu_controller.drag_place_started.connect(_drag_place._on_drag_place_started)
			menu_controller.avatar_drag_place_started.connect(_drag_place.begin_drag)


## Authoring mode's counterpart of setup(): there is no LevelPlayController, so the
## GameplayMenu (whose controller needs one) is hidden and disabled instead of set up, and
## the current camera pose becomes Home. Token drag stays on while no brush is active
## (AuthoringTokens spawns the level's tokens). The authoring owner calls the setup_*
## functions it needs itself.
func setup_authoring() -> void:
	authoring_mode = true
	# Authoring is orbit-only: a map at the eye returns to the orbit rig (its pose restored) first.
	_camera_controller.leave_eye()
	if _camera_controller.compass:
		_camera_controller.compass.street_allowed = false
	if gameplay_menu:
		gameplay_menu.visible = false
		gameplay_menu.process_mode = Node.PROCESS_MODE_DISABLED
	_camera_controller.capture_home_position()
	_update_dragging_enabled()


## The camera zoom range: camera.size at the 16:9 reference height, see CameraController.
## MapViewFit raises the upper limit, in play and authoring, so a whole map fits the screen.
func set_zoom_limits(min_size: float, max_size: float) -> void:
	_camera_controller.set_zoom_limits(min_size, max_size)


## The camera size (16:9 reference height) at which a map of `extent_m` (X by Z meters,
## centered on the origin) with content from `floor_m` (its lowest ground) up to `height_m`
## just fits the view.
func fit_zoom_for_extent(extent_m: Vector2, height_m: float, floor_m: float = 0.0) -> float:
	return CameraController.fit_size_for_extent(
		camera_node.global_basis, extent_m, height_m, CameraController.REFERENCE_ASPECT, floor_m
	)


## The highest ground on the map (world Y) the camera's near plane must stay above; see
## CameraController.set_ground_top. Only authored terrain sets it.
func set_ground_top(y: float) -> void:
	_camera_controller.set_ground_top(y)


## Pan bounds from a known map extent (world space) rather than from the meshes under
## MapContainer; see CameraController.set_map_bounds.
func set_map_bounds(bounds: AABB) -> void:
	_camera_controller.set_map_bounds(bounds)


func get_camera_controller() -> CameraController:
	return _camera_controller


func _input(event: InputEvent) -> void:
	# Use _input instead of _unhandled_input because events going through
	# SubViewportContainer may not reach _unhandled_input on this node.
	if _is_level_loading() or AnimatedCanvasLayerPanel.any_open():
		return

	# Always track mouse position for zoom-toward-cursor, even during measurement
	if event is InputEventMouseMotion:
		_camera_controller.record_mouse_position(event.position)

	# Observe press/motion for short-click Pings (Alt+Click / MMB) without interfering with
	# Alt+Drag camera orbit or MMB camera pan; short releases fire right after orbit/pan clean up.
	var over_gui := _is_mouse_over_gui()
	if (
		not authoring_mode
		and director_controller != null
		and director_controller.is_transitioning()
	):
		if director_controller.handle_interrupt_input(event, over_gui):
			get_viewport().set_input_as_handled()
			var win := get_window()
			if win != null and win != get_viewport():
				win.set_input_as_handled()
			return
	var ping_blocked := _is_ping_blocked()
	if not authoring_mode and ping_controller != null:
		if (
			event is InputEventMouseMotion
			or (event is InputEventMouseButton and (event as InputEventMouseButton).pressed)
		):
			var over_tok := (
				event is InputEventMouseButton
				and _is_mouse_over_visible_token((event as InputEventMouseButton).position)
			)
			ping_controller.observe_input(event, over_gui, ping_blocked, over_tok)

	# Alt + left drag orbits the view; it comes before every tool so a token drag, a brush stroke
	# or a selection never starts under it (CameraRig.orbit_action).
	if _camera_controller.handle_orbit_input(event, over_gui):
		if (
			not authoring_mode
			and ping_controller != null
			and event is InputEventMouseButton
			and not (event as InputEventMouseButton).pressed
		):
			ping_controller.observe_input(event, over_gui, ping_blocked, false)
		get_viewport().set_input_as_handled()
		return

	# Drag-to-place: track ghost and handle drop/cancel
	if _drag_place.handle_input(event):
		return

	# Toggle measure/LOS/pins/grid/help/perf hotkeys — handled in _input because
	# SubViewportContainer routing can swallow key events before _unhandled_key_input.
	if event is InputEventKey and event.pressed and not event.echo and not _is_text_input_focused():
		if _handle_play_hotkeys(event as InputEventKey):
			get_viewport().set_input_as_handled()
			return

	# Undo / Redo (ui_undo / ui_redo: Ctrl+Z / Ctrl+Y / Cmd+Shift+Z) — GM only in play.
	# In authoring or while a brush is out (the Events pane's in play, an authoring tool),
	# undo and redo belong to that owner's history.
	if (
		not authoring_mode
		and not _is_text_input_focused()
		and _action_history
		and not (_brush_tool and _brush_tool.is_active())
		and NetworkManager.has_gm_access()
	):
		if event.is_action_pressed("ui_undo") and _action_history.can_undo():
			var desc := _action_history.undo()
			if desc != "":
				UIManager.show_info("Undone: %s" % desc)
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("ui_redo") and _action_history.can_redo():
			var desc := _action_history.redo()
			if desc != "":
				UIManager.show_info("Redone: %s" % desc)
			get_viewport().set_input_as_handled()
			return

	# Active modal map tools (brush, sun gizmo, FoW brush, LOS preview, pin placing, measure).
	if _handle_modal_tools_input(event):
		get_viewport().set_input_as_handled()
		return

	# Floating 3D map pins hover/click interaction when no modal tool is active.
	if not authoring_mode and map_pins_controller != null:
		if map_pins_controller.handle_board_input(event, over_gui):
			get_viewport().set_input_as_handled()
			return

	# Enterable multi-story buildings: floor switcher hotkeys (PageUp/PageDown/[/]) & clickable
	# swinging doors (click / E) in Play mode.
	if not authoring_mode and building_play_controller != null:
		if building_play_controller.handle_input(event):
			get_viewport().set_input_as_handled()
			return

	# Mouse motion: pan handling (MMB or RMB)
	if event is InputEventMouseMotion:
		if _camera_controller.handle_pan_mouse_motion(event):
			get_viewport().set_input_as_handled()
		return

	if event is InputEventPanGesture:
		InputProfile.notify_trackpad_gesture()
		if _is_mouse_over_gui():
			return
		if drag_and_drop_node and drag_and_drop_node.is_dragging():
			return
		_camera_controller.handle_pan_gesture_zoom(event.delta.y)
		return

	if event is not InputEventMouseButton:
		return

	# Don't process mouse buttons over UI
	if _is_mouse_over_gui():
		_camera_controller.cancel_pan()
		return

	# Middle-mouse button: pan camera (short tap on empty ground also fires a shared ping)
	if event.button_index == MOUSE_BUTTON_MIDDLE:
		if event.pressed:
			InputProfile.notify_middle_click()
			# Don't start panning if the mouse is over a visible token — let
			# BoardTokenController handle rotation via _unhandled_input, while never leaking
			# FoW-hidden or GM-hidden tokens in Player perspective.
			if not _is_mouse_over_visible_token(event.position):
				_camera_controller.start_pan(event.position)
		else:
			_camera_controller.stop_pan()
			if not authoring_mode and ping_controller != null:
				ping_controller.observe_input(event, over_gui, ping_blocked, false)
		return

	# Right-mouse button: alternative pan (on empty space, not during measure)
	if event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			if _camera_controller.rmb_can_start_pan(event.position):
				_camera_controller.start_rmb_pan(event.position)
				get_viewport().set_input_as_handled()
				return
		else:
			if _camera_controller.is_rmb_pan_active():
				var was_short_click := _camera_controller.rmb_is_short_click(event.position)
				_camera_controller.stop_rmb_pan()
				if not was_short_click:
					# Consume release so it doesn't trigger context menu
					get_viewport().set_input_as_handled()
				return

	# Left button: the active view's own gesture (the eye view grabs the ground with it)
	if event.button_index == MOUSE_BUTTON_LEFT:
		if _camera_controller.handle_primary_button(event):
			get_viewport().set_input_as_handled()
		return

	# Don't zoom when scrolling over any UI element (e.g. asset browser list)
	# Don't zoom while dragging - scroll wheel is used for token height adjustment
	if drag_and_drop_node and drag_and_drop_node.is_dragging():
		return

	if event.is_action_pressed("camera_zoom_in"):
		_camera_controller.zoom_in_step()
	if event.is_action_pressed("camera_zoom_out"):
		_camera_controller.zoom_out_step()


func _handle_play_hotkeys(event: InputEventKey) -> bool:
	var is_m_key: bool = event.is_action_pressed("measure_toggle") or event.keycode == KEY_M
	if is_m_key and _measure_tool:
		_measure_tool.toggle()
		return true
	if not authoring_mode and event.keycode == KEY_L and los_preview:
		los_preview.toggle()
		return true
	if not authoring_mode and event.keycode == KEY_N and map_pins_controller:
		pins_panel_toggle_requested.emit()
		return true
	if event.keycode == KEY_G:
		_grid_visibility.toggle_explicit()
		return true
	if event.is_action_pressed("help_toggle") or event.keycode == KEY_F1:
		UIManager.toggle_help()
		return true
	if (
		(event.is_action_pressed("perf_overlay_toggle") or event.keycode == KEY_F3)
		and _perf_overlay
	):
		_perf_overlay.toggle()
		if _debug_render_toggles:
			_debug_render_toggles.set_panel_visible(_perf_overlay.is_visible_overlay())
		return true
	if _debug_render_toggles and _perf_overlay and _perf_overlay.is_visible_overlay():
		if event.keycode >= KEY_1 and event.keycode <= KEY_9:
			_debug_render_toggles.toggle_by_index(event.keycode - KEY_1)
			return true
		if event.keycode == KEY_0:
			_debug_render_toggles.toggle_by_index(9)
			return true
	if not authoring_mode and director_controller != null:
		if director_controller.try_handle_hotkey(event):
			return true
	return false


func _handle_modal_tools_input(event: InputEvent) -> bool:
	var over_gui := _is_mouse_over_gui()
	var text_focused := event is InputEventKey and _is_text_input_focused()
	if _brush_tool and _brush_tool.is_active():
		if (
			not text_focused
			and not should_bypass_world_tool(event, over_gui, _brush_tool.is_dragging())
		):
			if _brush_tool.handle_input(event):
				return true
	if _sun_gizmo and _sun_gizmo.is_active():
		if not should_bypass_world_tool(event, over_gui, _sun_gizmo.is_dragging()):
			if _sun_gizmo.handle_input(event):
				return true
	if visibility_controller and visibility_controller.is_brush_active():
		if (
			not text_focused
			and not should_bypass_world_tool(
				event, over_gui, visibility_controller.is_brush_dragging()
			)
		):
			if visibility_controller.handle_input(event):
				return true
	if los_preview and los_preview.is_active():
		if not text_focused and not should_bypass_world_tool(event, over_gui, false):
			if los_preview.handle_input(event):
				return true
	if map_pins_controller and map_pins_controller.is_placing():
		if not text_focused and not should_bypass_world_tool(event, over_gui, false):
			if map_pins_controller.handle_placing_input(event):
				return true
	if _measure_tool and _measure_tool.is_active():
		if not text_focused and not should_bypass_world_tool(event, over_gui, false):
			if _measure_tool.handle_input(event):
				return true
	return false


## Check if a level is currently being loaded
func _is_level_loading() -> bool:
	if map_loading:
		return true
	return _level_play_controller != null and _level_play_controller.is_loading()


## Check if a text input control currently has focus (checking root Window before SubViewport).
func _is_text_input_focused() -> bool:
	var win := get_window()
	var focused: Control = win.gui_get_focus_owner() if win != null else null
	if focused == null:
		var vp := get_viewport()
		focused = vp.gui_get_focus_owner() if vp != null else null
	return focused is LineEdit or focused is TextEdit


## Forward focus requests to CameraController -- must keep this exact name/signature,
## LevelPlayController connects directly to it:
## token_controller.focus_requested.connect(_game_map.focus_camera_on)
func focus_camera_on(world_position: Vector3) -> void:
	_camera_controller.focus_camera_on(world_position)


## Check if the mouse is currently hovering over any UI control (not the 3D viewport).
## Uses gui_get_hovered_control() for a general check that works with any UI overlay.
func _is_mouse_over_gui() -> bool:
	var hovered = get_viewport().gui_get_hovered_control()
	if hovered == null:
		return false
	# The SubViewportContainer is our 3D rendering surface, not a UI element
	if hovered == viewport_container:
		return false
	return true


## Public wrapper around _is_mouse_over_gui() for external callers (e.g.
## DragPlaceController) that need the same GUI-hover check but aren't part
## of this class.
func is_mouse_over_gui() -> bool:
	return _is_mouse_over_gui()


## Forward a token's context-menu request to TokenContextMenuController.
## Must keep this exact name/signature -- LevelPlayController connects
## directly to it:
## token_controller.context_menu_requested.connect(_game_map._on_token_context_menu_requested)
func _on_token_context_menu_requested(token: BoardToken, menu_position: Vector2) -> void:
	_token_context_menu.open_for_token(token, menu_position)


## Create and configure the MeasureTool.
## The tool lives in the SubViewport for raycasting access, but its 2D overlay
## (lines + label) is parented to GameMap so it renders above the lo-fi shader.
func setup_measure_tool() -> void:
	if _measure_tool:
		return
	_measure_tool = MeasureTool.new()
	_measure_tool.name = "MeasureTool"
	add_child(_measure_tool)
	_measure_tool.setup(camera_node, world_viewport, self)
	if visibility_controller != null:
		_measure_tool.set_visibility_controller(visibility_controller)
	_measure_tool.toggled.connect(_on_measure_tool_toggled)
	# MeasureTool doesn't exist yet when CameraController is constructed in
	# _ready() -- wire the reference here instead, once it does, so
	# rmb_can_start_pan() can check whether a measurement is active.
	_camera_controller.set_measure_tool(_measure_tool)


## Return the MeasureTool instance (may be null before setup).
func get_measure_tool() -> MeasureTool:
	return _measure_tool


## Create the sun-aiming gizmo. Mirrors setup_measure_tool(): the tool doesn't
## exist when CameraController is constructed in _ready(), so the reference is
## wired here instead.
func setup_sun_gizmo() -> void:
	if _sun_gizmo:
		return
	_sun_gizmo = SunGizmoTool.new()
	_sun_gizmo.name = "SunGizmoTool"
	add_child(_sun_gizmo)
	_sun_gizmo.setup(camera_node, world_viewport, self)
	_sun_gizmo.toggled.connect(_on_sun_gizmo_toggled)
	_camera_controller.set_sun_gizmo(_sun_gizmo)


## Return the SunGizmoTool instance (may be null before setup).
func get_sun_gizmo() -> SunGizmoTool:
	return _sun_gizmo


## Suppress token dragging while the sun gizmo is active, re-enable when it's not.
## Uses _update_dragging_enabled() rather than `not active` directly -- see that
## function's doc comment for why.
func _on_sun_gizmo_toggled(active: bool) -> void:
	_update_dragging_enabled()
	# Mutual exclusion between the modal tools lives here, in the node that
	# owns them, so no tool needs to know the others exist. No recursion:
	# deactivate() emits toggled(false), which fails this `active` guard.
	if active and _measure_tool and _measure_tool.is_active():
		_measure_tool.deactivate()
	if active and _brush_tool and _brush_tool.is_active():
		_brush_tool.deactivate()
	if active and visibility_controller and visibility_controller.is_brush_active():
		visibility_controller.deactivate_brush()
	if active and los_preview and los_preview.is_active():
		los_preview.deactivate()
	if active and map_pins_controller and map_pins_controller.is_placing():
		map_pins_controller.cancel_placing()


## Create the map brush (see BrushTool): authoring's, or in play the GM's Events pane's
## (PlayEvents, over the table's live editor). Mirrors setup_sun_gizmo(): owned here,
## dispatched from _input(), exclusive with the measure tool and the sun gizmo, and wired
## into CameraController so RMB does not pan while it is active. The brushes that `fade` open
## the canopy over their ring through the canopy fade's brush window (CanopyFade.set_brush).
func setup_brush_tool() -> BrushTool:
	if _brush_tool:
		return _brush_tool
	_brush_tool = BrushTool.new()
	_brush_tool.name = "BrushTool"
	add_child(_brush_tool)
	_brush_tool.setup(camera_node, world_viewport, self, _is_mouse_over_gui)
	_brush_tool.toggled.connect(_on_brush_tool_toggled)
	_camera_controller.set_brush_tool(_brush_tool)
	return _brush_tool


## Return the BrushTool instance (null until authoring or the Events pane made it).
func get_brush_tool() -> BrushTool:
	return _brush_tool


## A brush with two shapes out (Water, Fire) switches its shape on Tab (BrushTool.takes_tab); a
## measurement in progress keeps Tab as well.
func board_takes_tab() -> bool:
	if _brush_tool != null and _brush_tool.takes_tab():
		return true
	return _measure_tool != null and _measure_tool.is_active()


func _on_brush_tool_toggled(active: bool) -> void:
	_update_dragging_enabled()
	if active and _measure_tool and _measure_tool.is_active():
		_measure_tool.deactivate()
	if active and _sun_gizmo and _sun_gizmo.is_active():
		_sun_gizmo.deactivate()
	if active and visibility_controller and visibility_controller.is_brush_active():
		visibility_controller.deactivate_brush()
	if active and los_preview and los_preview.is_active():
		los_preview.deactivate()
	if active and map_pins_controller and map_pins_controller.is_placing():
		map_pins_controller.cancel_placing()


## Create and configure VisibilityController (default OFF) and 3D LosPreviewOverlay.
func _setup_visibility_tools() -> void:
	if not visibility_controller:
		visibility_controller = VisibilityController.new()
		visibility_controller.name = "VisibilityController"
		add_child(visibility_controller)
		visibility_controller.setup(self, camera_node, world_viewport)
		visibility_controller.brush_toggled.connect(_on_fow_brush_toggled)
	if not los_preview:
		los_preview = LosPreviewOverlay.new()
		los_preview.name = "LosPreviewOverlay"
		add_child(los_preview)
		los_preview.setup(camera_node, world_viewport, self, visibility_controller)
		los_preview.toggled.connect(_on_los_preview_toggled)
	if not building_play_controller:
		building_play_controller = BuildingPlayController.new()
		building_play_controller.name = "BuildingPlayController"
		add_child(building_play_controller)
		building_play_controller.setup(self, camera_node, world_viewport)
	if _camera_controller != null and is_instance_valid(_camera_controller.markers):
		_camera_controller.markers.is_gm_view = _is_gm_perspective
	if vtt_hud != null:
		vtt_hud.setup(self)
	if _measure_tool != null:
		_measure_tool.set_visibility_controller(visibility_controller)


func _is_gm_perspective() -> bool:
	if not NetworkManager.has_gm_access():
		return false
	return visibility_controller == null or not visibility_controller.preview_as_player


func _on_play_drag_committed(moves: Array[Dictionary]) -> void:
	if authoring_mode or _action_history == null or not NetworkManager.has_gm_access():
		return
	_action_history.record_token_moves(moves)


## Create and configure PingController and MapPinsController for Play mode.
func _setup_tactical_tools() -> void:
	if not ping_controller:
		ping_controller = PingController.new()
		ping_controller.name = "PingController"
		add_child(ping_controller)
		ping_controller.setup(camera_node, world_viewport, self)
		ping_controller.focus_beacon_received.connect(_on_focus_beacon_received)
	if not map_pins_controller:
		map_pins_controller = MapPinsController.new()
		map_pins_controller.name = "MapPinsController"
		add_child(map_pins_controller)
		map_pins_controller.setup(camera_node, world_viewport, self)
		map_pins_controller.set_visibility_controller(visibility_controller)
		map_pins_controller.placing_toggled.connect(_on_map_pins_placing_toggled)
		map_pins_controller.pin_focus_requested.connect(focus_camera_on)
	if not director_controller:
		director_controller = DirectorController.new()
		director_controller.name = "DirectorController"
		add_child(director_controller)
		director_controller.setup(self)


func _on_focus_beacon_received(world_pos: Vector3, _sender_name: String) -> void:
	if drag_and_drop_node != null and drag_and_drop_node.is_dragging():
		return
	focus_camera_on(world_pos)


func _on_map_pins_placing_toggled(active: bool) -> void:
	_update_dragging_enabled()
	if active and _measure_tool and _measure_tool.is_active():
		_measure_tool.deactivate()
	if active and _sun_gizmo and _sun_gizmo.is_active():
		_sun_gizmo.deactivate()
	if active and _brush_tool and _brush_tool.is_active():
		_brush_tool.deactivate()
	if active and visibility_controller and visibility_controller.is_brush_active():
		visibility_controller.deactivate_brush()
	if active and los_preview and los_preview.is_active():
		los_preview.deactivate()


## Raycasts TOKEN_COLLISION_LAYER with collider RID exclusion so Middle-click pan/ping never
## treats FoW-hidden or GM-hidden tokens as present in Player perspective (zero FoW side-channel).
func _is_mouse_over_visible_token(screen_pos: Vector2) -> bool:
	if camera_node == null or world_viewport == null:
		return false
	var world: World3D = world_viewport.find_world_3d()
	if world == null or world.direct_space_state == null:
		return false
	var player_view := (
		visibility_controller.is_player_perspective()
		if visibility_controller != null and is_instance_valid(visibility_controller)
		else not NetworkManager.has_gm_access()
	)
	var from := camera_node.project_ray_origin(screen_pos)
	var reach := maxf(1000.0, camera_node.far)
	var to := from + camera_node.project_ray_normal(screen_pos) * reach
	var space := world.direct_space_state
	var exclude: Array[RID] = []
	for _attempt in 8:
		var query := PhysicsRayQueryParameters3D.create(from, to)
		query.collision_mask = CameraController.TOKEN_COLLISION_LAYER
		query.exclude = exclude
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			return false
		var bt := _board_token_from_collider(hit.get("collider"))
		if bt == null:
			return true
		if _is_token_visible_to_viewer(bt, player_view):
			return true
		var rid_v: Variant = hit.get("rid")
		if rid_v is RID and (rid_v as RID).is_valid():
			exclude.append(rid_v as RID)
		else:
			return false
	return false


static func _board_token_from_collider(collider: Variant) -> BoardToken:
	if not collider is Node:
		return null
	var cur := collider as Node
	while cur != null:
		if cur is BoardToken:
			return cur as BoardToken
		cur = cur.get_parent()
	return null


static func _is_token_visible_to_viewer(token: BoardToken, player_view: bool) -> bool:
	if token.is_hidden_by_cutaway():
		return false
	if not player_view:
		return true
	if token.is_hidden_by_fow() or not token.is_visible_to_players:
		return false
	if token.rigid_body != null and not token.rigid_body.visible:
		return false
	return true


func _is_ping_blocked() -> bool:
	if _is_text_input_focused():
		return true
	if drag_and_drop_node != null and drag_and_drop_node.is_dragging():
		return true
	return _any_modal_tool_active()


func _any_modal_tool_active() -> bool:
	return (
		(_measure_tool != null and _measure_tool.is_active())
		or (_sun_gizmo != null and _sun_gizmo.is_active())
		or (_brush_tool != null and _brush_tool.is_active())
		or (visibility_controller != null and visibility_controller.is_brush_active())
		or (los_preview != null and los_preview.is_active())
		or (map_pins_controller != null and map_pins_controller.is_placing())
	)


func _on_fow_brush_toggled(active: bool) -> void:
	_update_dragging_enabled()
	if active and _measure_tool and _measure_tool.is_active():
		_measure_tool.deactivate()
	if active and _sun_gizmo and _sun_gizmo.is_active():
		_sun_gizmo.deactivate()
	if active and _brush_tool and _brush_tool.is_active():
		_brush_tool.deactivate()
	if active and los_preview and los_preview.is_active():
		los_preview.deactivate()
	if active and map_pins_controller and map_pins_controller.is_placing():
		map_pins_controller.cancel_placing()


func _on_los_preview_toggled(active: bool) -> void:
	_update_dragging_enabled()
	if active and _measure_tool and _measure_tool.is_active():
		_measure_tool.deactivate()
	if active and _sun_gizmo and _sun_gizmo.is_active():
		_sun_gizmo.deactivate()
	if active and _brush_tool and _brush_tool.is_active():
		_brush_tool.deactivate()
	if active and visibility_controller and visibility_controller.is_brush_active():
		visibility_controller.deactivate_brush()
	if active and map_pins_controller and map_pins_controller.is_placing():
		map_pins_controller.cancel_placing()


## Get the action history (for undo recording from external code).
func get_action_history() -> GameplayActionHistory:
	return _action_history


## Suppress token dragging while the measure tool is active, re-enable when
## it's not. Also auto-show/hide the grid overlay during measurement.
func _on_measure_tool_toggled(active: bool) -> void:
	_update_dragging_enabled()
	_grid_visibility.set_auto_show_measure(active)
	if active and _sun_gizmo and _sun_gizmo.is_active():
		_sun_gizmo.deactivate()
	if active and _brush_tool and _brush_tool.is_active():
		_brush_tool.deactivate()
	if active and visibility_controller and visibility_controller.is_brush_active():
		visibility_controller.deactivate_brush()
	if active and los_preview and los_preview.is_active():
		los_preview.deactivate()
	if active and map_pins_controller and map_pins_controller.is_placing():
		map_pins_controller.cancel_placing()


## Token dragging is suppressed while either modal map tool is active.
##
## Derived from both tools rather than from the toggling tool's own `active`
## argument: switching tools deactivates the other one synchronously, so a
## handler writing `not active` from its own perspective gets overwritten by the
## other handler's callback and leaves dragging enabled mid-aim.
func _update_dragging_enabled() -> void:
	if not drag_and_drop_node:
		return
	var tool_active: bool = _any_modal_tool_active()
	# Authoring shows the level's tokens and lets them be moved while no brush is out.
	drag_and_drop_node.dragging_enabled = not tool_active


## Create and configure the GridOverlay.
## Parented to Camera3D inside the SubViewport so it receives the lo-fi effect.
func setup_grid_overlay() -> void:
	if _grid_overlay:
		return
	_grid_overlay = GridOverlay.create(camera_node)
	_visual_effects.load_grid_visual_settings()
	if _grid_ground != null and _grid_ground.is_valid():
		_grid_overlay.set_ground(_grid_ground)


## Return the GridOverlay instance (may be null before setup).
func get_grid_overlay() -> GridOverlay:
	return _grid_overlay


## Create and configure the DragRuler.
## Connects to DragController signals for automatic activation during drags.
func setup_drag_ruler() -> void:
	if _drag_ruler:
		return
	_drag_ruler = DragRuler.new()
	_drag_ruler.name = "DragRuler"
	add_child(_drag_ruler)
	_drag_ruler.setup(camera_node, world_viewport, self, drag_and_drop_node)

	# Auto-show/hide grid during drags
	drag_and_drop_node.dragging_started.connect(_grid_visibility._on_drag_started_grid)
	drag_and_drop_node.dragging_stopped.connect(_grid_visibility._on_drag_stopped_grid)
	drag_and_drop_node.dragging_canceled.connect(_grid_visibility._on_drag_stopped_grid)


## Return the DragRuler instance (may be null before setup).
func get_drag_ruler() -> DragRuler:
	return _drag_ruler


## Create and configure the PerformanceOverlay.
## Toggled by the perf_overlay_toggle action (F3); off by default each session.
func setup_performance_overlay() -> void:
	if _perf_overlay:
		return
	_perf_overlay = PerformanceOverlay.new()
	_perf_overlay.name = "PerformanceOverlay"
	add_child(_perf_overlay)
	_perf_overlay.setup(self)


## Return the PerformanceOverlay instance (may be null before setup).
func get_performance_overlay() -> PerformanceOverlay:
	return _perf_overlay


## Return the currently loaded level's display name, or "unknown" if none is
## loaded. Used by PerformanceOverlay to tag log rows with the active map.
func get_current_map_name() -> String:
	if _level_play_controller and _level_play_controller.active_level_data:
		return _level_play_controller.active_level_data.level_name
	var named := active_map_name.strip_edges()
	if not named.is_empty():
		return named
	return "unknown"


## Return the level play controller this GameMap was set up with (see
## setup()), or null before setup() runs. Lets other code (e.g. SettingsMenu)
## reach it through the same GameMap lookup they already use, instead of
## re-implementing GameMap's own scene-tree search a second time.
func get_level_play_controller() -> LevelPlayController:
	return _level_play_controller


## Create and configure DebugRenderToggles (the F3 overlay's checkbox panel:
## foliage visibility and per-category (tree/grass/map) shadow toggles).
func setup_debug_render_toggles() -> void:
	if _debug_render_toggles:
		return
	_debug_render_toggles = DebugRenderToggles.new()
	_debug_render_toggles.name = "DebugRenderToggles"
	add_child(_debug_render_toggles)
	_debug_render_toggles.setup(self)


## Return the DebugRenderToggles instance (may be null before setup).
func get_debug_render_toggles() -> DebugRenderToggles:
	return _debug_render_toggles


## Shared top-left VBoxContainer (on Constants.LAYER_PERF_OVERLAY) that PerformanceOverlay's
## metrics panel and DebugRenderToggles' checkbox panel both add themselves to, so the two
## stack automatically as either one's content grows or shrinks -- avoids the two panels
## needing a hardcoded Y offset between them that silently goes stale (and overlaps) whenever
## a line/checkbox is added to either. Created lazily since either consumer may call this
## first depending on setup order.
func get_perf_overlay_container() -> VBoxContainer:
	if not _perf_overlay_container:
		var canvas_layer := CanvasLayer.new()
		canvas_layer.layer = Constants.LAYER_PERF_OVERLAY
		add_child(canvas_layer)

		_perf_overlay_container = VBoxContainer.new()
		_perf_overlay_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_perf_overlay_container.set_anchors_preset(Control.PRESET_TOP_LEFT)
		_perf_overlay_container.position = Vector2(16, 16)
		_perf_overlay_container.add_theme_constant_override("separation", 8)
		canvas_layer.add_child(_perf_overlay_container)
	return _perf_overlay_container


## Configure grid overlay and drag systems from LevelData.
func configure_grid(level_data: LevelData) -> void:
	_grid_visibility.configure_grid(level_data)


## Reset grid state when a level is cleared.
func reset_grid_state() -> void:
	_grid_visibility.reset_grid_state()


## The map's authored terrain (MapSourceLoader.install passes it, or null for a Blender map
## without one): the grid overlay draws on its ground instead of the fixed Y = 0 band
## (set_grid_ground), and a dragged token's height is re-resolved on it at the snapped cell
## (DragController.ground_resolver) so a drag across a tier edge lands on the right tier. With
## null both keep their Blender-map behavior (the grid's ground may be set later from the
## map's collision, set_grid_ground).
##
## Water (`has_water`: the map has water surfaces, WaterSurface): the drag cursor also hits
## water surfaces (the pointer over a river is on its surface), and the resolver applies
## the float rule (WaterSurface.landing_below). On a Blender map with water the resolver
## only answers over water and leaves the cursor-hit height everywhere else.
func set_ground_terrain(terrain: AuthoredTerrain, has_water: bool = false) -> void:
	_ground_terrain = terrain
	_has_water = has_water
	set_grid_ground(GroundHeightField.from_terrain(terrain))
	if drag_and_drop_node:
		drag_and_drop_node.collision_mask = WaterSurface.WALKABLE_MASK
		drag_and_drop_node.ground_resolver = (
			_resolve_drag_ground if terrain != null or has_water else Callable()
		)


## The ground the grid overlay draws on (GridOverlay.set_ground): authored terrain's field
## (set_ground_terrain), a Blender map's ground sampled from its collision
## (MapSourceLoader.fit_grid_ground_async, or fit_dressing_ground_async for a dressed one), or
## null for the fixed Y = 0 band.
func set_grid_ground(field: GroundHeightField) -> void:
	_grid_ground = field
	if _grid_overlay:
		_grid_overlay.set_ground(field)
	if drag_and_drop_node:
		drag_and_drop_node.ground_height = ViewGround.height_function(self)


## The ground the grid overlay draws on, or null (the fixed band).
func get_grid_ground() -> GroundHeightField:
	return _grid_ground


## Where a token dragged to `point` rests: the terrain under it (straight down on the terrain
## collision layer, as a browser drop re-resolves after its grid snap), or in water the bed
## or the float height (WaterSurface.landing_below); a bridge deck or a stepping stone is on
## that layer too (AuthoredCrossings). Vector3.INF with no terrain or no hit.
## A Blender map (no authored terrain) answers only over water below the bank's height, so
## the cursor-hit height stays everywhere else (an overhang can be anywhere above it).
## `draft` is the dragged token's (DraggableToken.drag_resolver binds its water_draft()).
func _resolve_drag_ground(point: Vector3, draft: float = WaterSurface.DRAFT_M) -> Vector3:
	if not world_viewport:
		return Vector3.INF
	var space := world_viewport.find_world_3d().direct_space_state
	if is_instance_valid(_ground_terrain):
		# From above the highest ground and the highest crossing (a bridge's arch can stand
		# over the banks), so a drop onto a deck lands on it.
		var top := _ground_terrain.world_height_range().y
		var crossings := _ground_terrain.get_parent()
		if crossings != null:
			crossings = crossings.get_node_or_null(NodePath(AuthoredCrossings.NODE_NAME))
		if crossings is AuthoredCrossings:
			top = maxf(top, (crossings as AuthoredCrossings).world_top())
		var walls := _ground_terrain.get_parent()
		if walls != null:
			walls = walls.get_node_or_null(NodePath(AuthoredWalls.NODE_NAME))
		if walls is AuthoredWalls:
			top = maxf(top, (walls as AuthoredWalls).world_top())
		var structures := _ground_terrain.get_parent()
		if structures != null:
			structures = structures.get_node_or_null(NodePath(AuthoredStructures.NODE_NAME))
		if structures is AuthoredStructures:
			top = maxf(top, (structures as AuthoredStructures).world_top())
		var buildings := _ground_terrain.get_parent()
		if buildings != null:
			buildings = buildings.get_node_or_null(NodePath(BuildingManager.NODE_NAME))
		if buildings is BuildingManager:
			top = maxf(top, (buildings as BuildingManager).world_top())
		return WaterSurface.landing_below(space, point, top + DRAG_GROUND_CAST_CLEARANCE_M, draft)
	if not _has_water:
		return Vector3.INF
	var water := WaterSurface.water_below(space, point, point.y + WaterSurface.CAST_CLEARANCE_M)
	if water.is_empty():
		return Vector3.INF
	var ground := WaterSurface.landing_below(
		space, point, maxf(point.y, water.y) + DRAG_GROUND_CAST_CLEARANCE_M, draft
	)
	if ground == Vector3.INF or ground.y >= water.y:
		return Vector3.INF
	return ground


## Enable or disable the lo-fi visual filter
func set_lofi_enabled(enabled: bool) -> void:
	_visual_effects.set_lofi_enabled(enabled)


## Apply grid visual settings from the settings menu.
func apply_grid_visual_settings(
	cell_tint_opacity: float, line_thickness: float, fade_radius: float
) -> void:
	_visual_effects.apply_grid_visual_settings(cell_tint_opacity, line_thickness, fade_radius)


## Gives wind materials created after load (AuthoredScatter.species_added: a species first
## painted mid-session) the foliage AA variant that notify_map_loaded() gives load-time ones.
## Wind re-tuning is the environment manager's: LevelEnvironmentManager.add_wind_materials().
func adopt_foliage_materials(materials: Array[ShaderMaterial]) -> void:
	_visual_effects.adopt_foliage_materials(materials)


## Set the foliage antialiasing level (a Viewport.MSAA enum value) from the settings menu.
func set_foliage_antialiasing_level(level: int) -> void:
	_visual_effects.set_foliage_antialiasing_level(level)


## Notify the map that a new map has been loaded: foliage antialiasing, token ghosts and the
## camera's soft bounds from the map AABB are redone for the new geometry.
func notify_map_loaded() -> void:
	# Avatar tokens' shade rays collect the new map's canopies on their next ray.
	AvatarShadeCache.clear()
	_visual_effects.apply_foliage_antialiasing()
	_visual_effects.refresh_token_ghosts()

	# Compute camera soft bounds from map geometry and snap the camera into
	# the allowed range immediately so the first user input doesn't jump.
	_camera_controller.notify_map_loaded()

	# Re-collect foliage/mesh references against the new map and reset every
	# toggle to its default -- the previous map's nodes are gone, and no toggle
	# persists across a map switch.
	cutaway_view = false
	if _ground_thinner != null:
		_ground_thinner.on_map_loaded()
	if _debug_render_toggles:
		_debug_render_toggles.refresh()


static func _apply_cutaway_to_tree(root: Node, enabled: bool) -> void:
	if not is_instance_valid(root):
		return
	for child in root.get_children():
		if child is CaveView:
			(child as CaveView).set_cutaway(enabled)
		elif child is CaveOverhangCollar:
			(child as CaveOverhangCollar).set_cutaway(enabled)
		elif child is BuildingManager:
			var bm := child as BuildingManager
			if bm.building_count() > 0:
				bm.set_cutaway_floor(0 if enabled else bm.max_floor_count())
		elif child is BuildingView:
			var bv := child as BuildingView
			bv.set_roof_hidden(
				enabled or (bv.plan != null and bv.view_floor < bv.plan.floor_count())
			)
		else:
			_apply_cutaway_to_tree(child, enabled)


## Call before loading a new map; notify_map_loaded() follows it.
func notify_map_clearing() -> void:
	cutaway_view = false
	AmbienceDirector.detach(self)
	if los_preview != null and los_preview.is_active():
		los_preview.deactivate()
	if visibility_controller != null:
		visibility_controller.on_map_clearing()
	if building_play_controller != null:
		building_play_controller.on_map_clearing()
	if vtt_hud != null:
		vtt_hud.on_map_clearing()
	if drag_and_drop_node != null:
		drag_and_drop_node.clear_selection()
	if ping_controller != null:
		ping_controller.on_map_clearing()
	if map_pins_controller != null:
		map_pins_controller.on_map_clearing()
	if director_controller != null:
		director_controller.on_map_clearing()
	if is_instance_valid(dice_tray):
		dice_tray.clear()
	if _measure_tool != null:
		_measure_tool.on_map_clearing()
	if _ground_thinner != null:
		_ground_thinner.on_map_clearing()
	AvatarShadeCache.clear()
	_clear_mpfb2_recipe_caches()

	# The camera's soft bounds and ground top belong to the map being cleared
	_camera_controller.notify_map_clearing()


func _exit_tree() -> void:
	AmbienceDirector.detach(self)
	_clear_mpfb2_recipe_caches()


## Releases per-recipe MPFB2 mesh caches on map unload without adding addons/character_creator/
## to the startup script graph (keeps GLB templates, AnimationLibraries & shared materials warm).
static func _clear_mpfb2_recipe_caches() -> void:
	if ResourceLoader.has_cached("res://addons/character_creator/mpfb2_asset_cache.gd"):
		load("res://addons/character_creator/mpfb2_asset_cache.gd").call("clear_recipe_caches")
	if ResourceLoader.has_cached("res://scenes/board_token/mpfb2_contact_shadow_batch.gd"):
		load("res://scenes/board_token/mpfb2_contact_shadow_batch.gd").call("clear_all")


## Override lo-fi shader parameters from map data
## Call this after loading a map to apply map-specific visual settings
## Parameters dict can contain any subset of shader parameter names
func apply_lofi_overrides(overrides: Dictionary) -> void:
	_visual_effects.apply_lofi_overrides(overrides)


## Create and attach a WeatherRenderer to the world viewport.
## Called once per level load; subsequent calls are no-ops.
func setup_weather(environment_manager: LevelEnvironmentManager) -> void:
	_weather_environment = environment_manager
	if _weather_renderer:
		return
	_weather_renderer = WeatherRenderer.new()
	_weather_renderer.name = "WeatherRenderer"
	world_viewport.add_child(_weather_renderer)
	_weather_renderer.setup(camera_node, environment_manager)
	_weather_renderer.set_ground_height_fn(Callable(self, &"_weather_ground_y"))


func _weather_ground_y(at_xz: Vector2) -> float:
	var field := get_grid_ground()
	if field != null and field.is_valid():
		return field.world_height_at(at_xz)
	return _camera_controller.ground_top_y if _camera_controller != null else 0.0


## Forward weather override parameters to the active WeatherRenderer, as the map drawn in `look`
## (LevelData.look) offers them (MapOffer.weather): an enclosed map stays calm whatever weather
## it saved, so no rain, fog or wind streaks cross the rock.
func apply_weather_overrides(overrides: Dictionary, look: Variant) -> void:
	var drawn := MapOffer.of_look(look).weather(overrides)
	# The wind is global and outlives the renderer (a level with no renderer yet still blows).
	Wind.apply_weather_dict(drawn, _level_key())
	if _weather_renderer:
		_weather_renderer.apply_weather(drawn)
	var ambience := AmbienceDirector.of(self)
	if ambience != null:
		ambience.apply_weather(drawn, look)
	if _weather_environment != null:
		_weather_environment.apply_weather_settings(drawn, look)


## What seeds a level whose weather sets no wind seed: its folder name ("" when it has none,
## which leaves the wind unphased).
func _level_key() -> String:
	if _level_play_controller and _level_play_controller.active_level_data:
		return _level_play_controller.active_level_data.level_folder
	return ""


## Remove all active weather effects and free the renderer.
## A fresh renderer is created on the next setup_weather() call.
func clear_weather() -> void:
	_weather_environment = null
	AmbienceDirector.detach(self)
	Wind.set_from_weather(WeatherSettings.default())
	if _weather_renderer:
		_weather_renderer.queue_free()
		_weather_renderer = null
