class_name BrushTool
extends Node

## Authoring mode's brush: the pointer, the ground under it, the brush size and the dab stroke
## every map tool shares, and the dispatch of each tool's own gestures to its BrushMode. What
## a gesture does to the map is AuthoringEditor's; the tool's mode turns the press, the frames
## after it and the release into calls on it, and BrushCursor draws the cursor the mode asks
## for.
##
## Modal tool contract (MeasureTool, SunGizmoTool): `toggled`, is_active(), idempotent
## activate() / deactivate(), toggle(), handle_input() -> bool, is_dragging(), setup().
## GameMap owns it (setup_brush_tool()), dispatches input to it from _input() with the GUI
## click guard, keeps it exclusive with the other two tools, and CameraController does not
## start a right-button pan while it is active (RMB belongs to the brush).
##
## Tools. use_tool() switches to a ToolDescriptor's mode: the BrushMode subclass its
## `brush_mode` names, made once per tool by mode_for() and kept, so what its pane picked
## survives switching away. The brush knows no tool by name; a new tool brings its gestures
## (and, if it wants one, its own cursor) in its mode class.
##
## Pointer. Handlers read `event.position` (never the viewport's cached mouse position,
## which injected events do not update) and only record it; _process raycasts once per frame
## on collision layer 1, which both AuthoredTerrain and a Blender map's collision use, past
## the map's crossings unless the mode `sees_crossings`. A press waits for that raycast too,
## unless it is released in the same frame (a click), which then resolves at once.
## Sculpting moves the ground under a still pointer, so while a sculpt stroke is held and the
## pointer has not moved the brush keeps its ground point (only its height follows the
## ground) instead of re-casting the ray, which would walk a growing hill toward the camera.
##
## Gestures every tool shares (decide() is the pure input table; the modes' headers say what
## their own presses do):
##   LMB press, drag    the mode's press (BrushMode.press); a dab stroke it begins is painted
##                      along the pointer's path every frame, at the mode's stroke radius
##   hold still         strength builds: exposure is multiplied by 1 + DWELL_GAIN * dwell,
##                      dwell being how long the brush has stayed within DWELL_RADIUS of its
##                      anchor (capped at DWELL_MAX); moving resets it, so moving spreads
##   plain wheel        camera zoom (not consumed)
##   Shift+wheel, [ ]   the mode's step: by default the brush size (min_radius()..MAX_RADIUS,
##                      remembered for the app session); a picking mode's target, only over one
##   RMB press          cancel the gesture in progress (reverting it); idle over a picking
##                      mode's target, remove it; otherwise put the brush down
##   Escape             while a press is held, cancel it as RMB does (idle: not taken)
##   Delete             idle over a picking mode's target, remove it
##   Tab                with no modifier and no press held, the mode's other shape
##                      (BrushMode.toggle_shape: Water's River / Pond, Fire's Line / Area);
##                      taken, so GUI focus does not move (GameMap's _input reaches the brush
##                      first); a mode with one shape leaves it to the room drawer
## A press or release a mode refuses says why through `refused`, which the controller toasts.

signal toggled(active: bool)
## The brush radius changed (world meters), by gesture or set_radius().
signal radius_changed(radius: float)
## A press or release made nothing; `reason` says why, for a toast.
signal refused(reason: String)
## A press on the board started the mode's gesture (the play brush's drawer steps aside).
signal gesture_started
## Tab switched the mode's shape (BrushMode.toggle_shape): the pane's tiles and the hint bar
## follow it.
signal shape_toggled
## The author put the brush down with a right click (the panel says so and offers to pick it up).
signal put_down(tool: ToolDescriptor)

enum Action {
	NONE,
	POINTER,
	BEGIN,
	END,
	CANCEL,
	DESELECT,
	GROW,
	SHRINK,
	REMOVE,
	SWALLOW,
	SHAPE,
	TURN_LEFT,
	TURN_RIGHT,
	REROLL,
	DUPLICATE
}

const MIN_RADIUS := 1.0
const MAX_RADIUS := 12.0
const DEFAULT_RADIUS := 4.0
## Size change per wheel notch or bracket key: multiplicative, so small brushes step finely.
const RADIUS_STEP := 1.15
## Dwell: within this fraction of the radius of the anchor the brush counts as holding still.
const DWELL_RADIUS := 0.2
## Extra exposure per second of dwell, up to DWELL_MAX seconds (so at most 1 + 1.5 * 2 = 4x).
const DWELL_GAIN := 1.5
const DWELL_MAX := 2.0
## Exposure a click that is released in the same frame still gets, so a tap plants a copse.
const CLICK_SECONDS := 0.12
## A frame longer than this (a hitch) paints as if it were this long.
const MAX_FRAME_SECONDS := 0.1
## Flow (the Advanced strength multiplier) range.
const MIN_FLOW := 0.25
const MAX_FLOW := 2.0
const RAY_LENGTH := 500.0
## structure_blocks ends its segment this far short of the target, so a piece standing at a wall's
## foot is not hidden by the wall it stands against.
const BLOCK_STOP_SHORT_M := 0.25
const DOWNCAST_HEIGHT := 200.0
const TERRAIN_LAYER := 1
## Canopy fade radius as a multiple of the mode's reach (BrushMode.fade_focus; view-plane
## meters). The fade falls off toward this radius, so it has to reach past the ring for the
## canopy over the ring's edge to open up.
const FADE_RADIUS_FACTOR := 1.35
## The global shader parameter the mode's wall peek is sent in (project.godot [shader_globals]).
const PEEK_PARAM := &"room_peek"

## Remembered for the whole app session, like the Visuals drawer's last pane.
static var session_radius: float = DEFAULT_RADIUS
static var session_flow: float = 1.0

## The tool whose gestures the brush runs (null before one is picked), and its mode (a plain
## ring that starts nothing until then).
var tool: ToolDescriptor = null
var mode: BrushMode = BrushMode.new()
## The level's units for the modes' readouts (ScaleUtils): meters per grid cell, display
## units per cell, and their label. AuthoringController sets them from the level.
var unit_cell_m: float = LevelData.DEFAULT_GRID_CELL_SIZE
var unit_per_cell: float = LevelData.DEFAULT_DISPLAY_UNIT_PER_CELL
var unit_label: String = LevelData.DEFAULT_DISPLAY_UNIT
var editor: AuthoringEditor = null
## While a mode that `fades` is the tool, the cursor is the canopy fade's brush window
## (CanopyFade.set_brush), so the crowns between the camera and the ground being worked open
## up card by card, trunks kept. With `fade_held_only` (the play brush, PlayEvents) only while
## a press is held: once it is let go the canopy closes again, so the GM reads the result.
var fade_held_only: bool = false
## FADE_RADIUS_FACTOR, as a var so a tuning probe can change it in a running game.
var fade_radius_factor: float = FADE_RADIUS_FACTOR
## The least exposure (seconds, times the flow) a dab stroke that never left its spot (within
## DWELL_RADIUS of where it began) gets: it is topped up there as it ends. 0, authoring's, leaves
## a click its CLICK_SECONDS; play sets PlayEvents.PLAY_CLICK_SECONDS so a GM's click shows.
var min_stroke_seconds: float = 0.0
## The cursor's overlay and the drawing the modes share.
var cursor := BrushCursor.new()
## The stroke's sounds (start, ticks by distance, settle) for the tool's family.
var sound := StrokeSound.new()

## The pointer and the press, which the modes read (render jobs set them to drive the brush
## without input events): the pointer (screen), LMB down on the 3D view (a gesture in
## progress, or waiting for its ground point), where it was pressed and the modifiers held at
## the press, and the modifiers held now.
var pointer: Vector2 = Vector2.ZERO
var has_pointer: bool = false
var pressed: bool = false
var press_pending: bool = false
var press_position: Vector2 = Vector2.ZERO
var press_ctrl: bool = false
var press_shift: bool = false
var ctrl: bool = false
var shift: bool = false
## Where the pointer meets the ground this frame (Vector3.INF: nowhere), and the normal there.
var hit: Vector3 = Vector3.INF
var hit_normal: Vector3 = Vector3.UP
## A dab stroke is in progress, and how long the brush has dwelt (seconds).
var stroking: bool = false
var dwell: float = 0.0

var _camera: Camera3D = null
## The wall peek last sent (_send_peek); a value no mode sends, so the first one goes out.
var _peek_sent := Vector4(-1.0, -1.0, -1.0, -1.0)
var _world_viewport: SubViewport = null
var _over_gui: Callable = Callable()
var _active: bool = false
## The modes made so far, by tool id (mode_for).
var _modes: Dictionary = {}
## The pointer the last sculpt hit was cast from (a still pointer keeps its ground point).
var _hit_pointer: Vector2 = Vector2.INF
## True while the hit is a live Water stroke's pen: it is kept after the release until the pointer
## moves (_resolve_hit); _pen_kept once the first frame after the release has kept it.
var _live_pen := false
var _pen_kept := false
var _last_dab: Vector3 = Vector3.INF
var _dwell_anchor: Vector3 = Vector3.INF
## The stroke's start and the exposure it has had (min_stroke_seconds).
var _stroke_start: Vector3 = Vector3.INF
var _stroke_exposure: float = 0.0
## A press the mode took for a gesture of its own is held (BrushMode.took_press: a prop placed,
## a river's or a crossing's line begun), and the ground point its sound last measured from:
## the sound follows the pointer as a dab stroke's does.
var _own_gesture: bool = false
var _sound_at: Vector3 = Vector3.INF
## The mode that last drew a live Water stroke (CanopyFade.water_tool).
var _water_mode: BrushMode = null


## What an input event means to the brush, given whether the mode `picks` targets, whether a
## press is held and whether a target is under the pointer. Pure: the whole input table in
## one place, and what the tests exercise. `right_removes` false (BrushMode.right_click_removes):
## a right click over the target lets a selection go instead of removing it.
static func decide(
	event: InputEvent,
	picks: bool,
	held: bool,
	over_target: bool,
	selected: bool = false,
	duplicates: bool = false,
	right_removes: bool = true,
	deletes_selected: bool = false
) -> Action:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		match button.button_index:
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				if not button.pressed or not button.shift_pressed:
					return Action.NONE
				if picks and not over_target:
					return Action.NONE
				return (
					Action.GROW if button.button_index == MOUSE_BUTTON_WHEEL_UP else Action.SHRINK
				)
			MOUSE_BUTTON_RIGHT:
				if not button.pressed:
					return Action.SWALLOW
				if held:
					return Action.CANCEL
				if picks and over_target and right_removes:
					return Action.REMOVE
				if selected and not right_removes:
					return Action.CANCEL
				return Action.DESELECT
			MOUSE_BUTTON_LEFT:
				if button.pressed:
					return Action.BEGIN
				return Action.END if held else Action.NONE
		return Action.NONE
	if event is InputEventMouseMotion:
		return Action.POINTER
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed:
			return Action.NONE
		match key.keycode:
			KEY_BRACKETRIGHT:
				return Action.GROW
			KEY_BRACKETLEFT:
				return Action.SHRINK
			KEY_R:
				# Varying a mode's street (BrushMode.rerolls); with a modifier it is someone else's.
				if key.ctrl_pressed or key.alt_pressed or key.meta_pressed or key.shift_pressed:
					return Action.NONE
				return Action.REROLL
			KEY_Q, KEY_E:
				# Turning a mode's footprint (BrushMode.rotates); Ctrl, Alt and Meta are others'.
				if key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
					return Action.NONE
				return Action.TURN_RIGHT if key.keycode == KEY_E else Action.TURN_LEFT
			KEY_DELETE, KEY_BACKSPACE:
				# Over its target; or, in a mode whose Delete removes what it holds selected
				# (BrushMode.deletes_selected: the Light tool's picked light), wherever the
				# pointer is.
				if not held and ((picks and over_target) or (deletes_selected and selected)):
					return Action.REMOVE
			KEY_ESCAPE:
				# While a stroke or placement is held, Escape cancels it like RMB; a mode
				# holding a selection (BrushMode.has_selection) lets it go; otherwise it goes
				# on to the drawer (close, then leave).
				if held or selected:
					return Action.CANCEL
			KEY_D:
				# Copying a mode's selected target (BrushMode.duplicates): Ctrl+D only.
				if duplicates and key.ctrl_pressed and not key.alt_pressed and not held:
					return Action.DUPLICATE
			KEY_TAB:
				# A bare Tab switches the shape between gestures; mid-press it does nothing,
				# and with a modifier it is GUI focus navigation's.
				if key.shift_pressed or key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
					return Action.NONE
				return Action.SWALLOW if held else Action.SHAPE
	return Action.NONE


## The exposure multiplier after `seconds` of holding still.
static func dwell_gain(seconds: float) -> float:
	return 1.0 + DWELL_GAIN * clampf(seconds, 0.0, DWELL_MAX)


## `radius` stepped `steps` notches (positive grows), clamped to the brush range.
static func stepped_radius(radius: float, steps: int) -> float:
	return clampf(radius * pow(RADIUS_STEP, steps), MIN_RADIUS, MAX_RADIUS)


func _ready() -> void:
	set_process(false)
	# After GameMap and the camera controller, so the ray and the ring use this frame's
	# camera.
	process_priority = 1


func _exit_tree() -> void:
	# The canopy window and cut are static, so a map unloaded under an active brush would leave
	# them open (the shader keeps cutting a bush in the next map); no gesture is finished here.
	if _active:
		_release_canopy()


## Lets go of the canopy fade's brush window and the Village tool's cut (they close over time).
func _release_canopy() -> void:
	CanopyFade.water_tool = false
	CanopyFade.clear_brush()
	CanopyFade.clear_cut()
	_send_peek(Vector4.ZERO)


func setup(cam: Camera3D, viewport: SubViewport, overlay_parent: Node, over_gui: Callable) -> void:
	_camera = cam
	_world_viewport = viewport
	_over_gui = over_gui
	cursor.setup(cam, viewport, overlay_parent, _on_draw)


func is_active() -> bool:
	return _active


## True while the left button is down on the 3D view: GameMap still hands this gesture its
## release when the pointer has wandered over a panel.
func is_dragging() -> bool:
	return pressed


func activate() -> void:
	if _active:
		return
	_active = true
	cursor.set_visible(true)
	set_process(true)
	toggled.emit(true)


func deactivate() -> void:
	if not _active:
		return
	finish_gesture()
	_active = false
	mode.leave(self)
	_release_canopy()
	cursor.set_visible(false)
	set_process(false)
	toggled.emit(false)


func toggle() -> void:
	if _active:
		deactivate()
	else:
		activate()


## The mode of `of_tool`, made on first use and kept for the brush's life, or null for a tool
## without brush gestures.
func mode_for(of_tool: ToolDescriptor) -> BrushMode:
	if of_tool == null or of_tool.brush_mode == null:
		return null
	if not _modes.has(of_tool.id):
		_modes[of_tool.id] = of_tool.brush_mode.new() as BrushMode
	return _modes[of_tool.id]


## Switches to `new_tool`'s mode (a tool without one is ignored). A gesture in progress is
## finished first.
func use_tool(new_tool: ToolDescriptor) -> void:
	var new_mode := mode_for(new_tool)
	if new_mode == null or new_tool == tool:
		return
	finish_gesture()
	mode.leave(self)
	tool = new_tool
	mode = new_mode
	# A water brush may be narrower than the other brushes (a brook); they start from MIN_RADIUS.
	set_radius(session_radius)
	redraw()


func get_radius() -> float:
	return session_radius


## Sets the brush size, clamped to the mode's min_radius() (MIN_RADIUS but for the Water
## tool, whose ankle-deep brook can be narrower) up to MAX_RADIUS.
func set_radius(radius: float) -> void:
	var clamped := clampf(radius, mode.min_radius(), MAX_RADIUS)
	if is_equal_approx(clamped, session_radius):
		return
	session_radius = clamped
	redraw()
	radius_changed.emit(session_radius)


func get_flow() -> float:
	return session_flow


func set_flow(flow: float) -> void:
	session_flow = clampf(flow, MIN_FLOW, MAX_FLOW)


## Ends whatever gesture is in progress, keeping its result (before an undo, a tool switch,
## or deactivation): a dab stroke is ended, and the mode keeps its own (BrushMode.end: a
## river being drawn is carved, a crossing's line placed, a prop edit committed).
func finish_gesture() -> void:
	pressed = false
	press_pending = false
	if editor != null and stroking:
		_top_up_click()
		editor.end_stroke()
	if stroking or _own_gesture:
		sound.end()
	mode.end(self)
	stroking = false
	_own_gesture = false


## Drops the gesture in progress, reverting it (RMB or Escape while a press is held).
func cancel_gesture() -> void:
	if editor != null and stroking:
		editor.cancel_stroke()
	sound.cancel()
	mode.cancel(self)
	pressed = false
	press_pending = false
	stroking = false
	_own_gesture = false
	redraw()


func handle_input(event: InputEvent) -> bool:
	if not _active:
		return false
	if event is InputEventWithModifiers:
		var ctrl_now := (event as InputEventWithModifiers).ctrl_pressed
		if event is InputEventKey and (event as InputEventKey).keycode == KEY_CTRL:
			ctrl_now = (event as InputEventKey).pressed
		var shift_now := (event as InputEventWithModifiers).shift_pressed
		if event is InputEventKey and (event as InputEventKey).keycode == KEY_SHIFT:
			shift_now = (event as InputEventKey).pressed
		if ctrl_now != ctrl or shift_now != shift:
			ctrl = ctrl_now
			shift = shift_now
			redraw()
	var action := decide(
		event,
		mode.picks,
		pressed,
		mode.has_target(),
		mode.has_selection(),
		mode.duplicates(),
		mode.right_click_removes(),
		mode.deletes_selected
	)
	match action:
		Action.POINTER:
			pointer = (event as InputEventMouseMotion).position
			has_pointer = true
			return false
		Action.BEGIN:
			pointer = (event as InputEventMouseButton).position
			has_pointer = true
			pressed = true
			press_pending = true
			press_position = pointer
			press_ctrl = (event as InputEventMouseButton).ctrl_pressed
			press_shift = (event as InputEventMouseButton).shift_pressed
			return true
		Action.END:
			if press_pending:
				# Released within the frame it was pressed: resolve the click now.
				_resolve_hit()
				_start_gesture(CLICK_SECONDS)
			finish_gesture()
			return true
		Action.CANCEL:
			cancel_gesture()
			return true
		Action.DESELECT:
			var was := tool
			deactivate()
			put_down.emit(was)
			return true
		Action.GROW, Action.SHRINK:
			mode.step(self, 1 if action == Action.GROW else -1)
			return true
		Action.REROLL:
			if not mode.rerolls():
				return false
			# A held key's repeats reroll nothing more.
			if not (event as InputEventKey).echo:
				mode.reroll(self)
			return true
		Action.TURN_LEFT, Action.TURN_RIGHT:
			if not mode.rotates():
				return false
			# Shift turns a quarter, a bare press a notch; a held key's repeats turn on.
			var quarter := (event as InputEventKey).shift_pressed
			var steps := (6 if quarter else 1) * (1 if action == Action.TURN_RIGHT else -1)
			mode.rotate(self, steps)
			return true
		Action.REMOVE:
			mode.remove_target(self)
			return true
		Action.DUPLICATE:
			mode.duplicate(self)
			return true
		Action.SHAPE:
			if not mode.has_shapes():
				return false
			# A held Tab's repeats are taken too, but switch nothing.
			if not (event as InputEventKey).echo and mode.toggle_shape(self):
				shape_toggled.emit()
			return true
		Action.SWALLOW:
			return true
	return false


## True while Tab is the brush's: it is out and its mode has two shapes (BrushMode.has_shapes),
## so the room drawer leaves Tab alone.
func takes_tab() -> bool:
	return _active and mode.has_shapes()


func _process(delta: float) -> void:
	var seconds := minf(delta, MAX_FRAME_SECONDS)
	_resolve_hit()
	_update_fade()
	if press_pending and hit != Vector3.INF:
		_start_gesture(0.0)
	mode.frame(self)
	if stroking and hit != Vector3.INF:
		_paint(seconds)
	follow_sound(seconds)
	if editor != null:
		editor.tick(seconds)
	redraw()


## Starts the gesture a press asked for, now that the pointer's ground point is known.
## `click_seconds` > 0 is a click already released: a dab stroke gets that much exposure.
func _start_gesture(click_seconds: float) -> void:
	press_pending = false
	if editor == null or hit == Vector3.INF:
		return
	if not mode.press(self):
		if mode.took_press():
			_own_gesture = true
			_sound_at = hit
			sound.begin(tool.id if tool != null else &"", session_radius)
		return
	gesture_started.emit()
	stroking = true
	sound.begin(tool.id if tool != null else &"", session_radius)
	_hit_pointer = pointer
	_last_dab = hit
	dwell = 0.0
	_dwell_anchor = hit
	_stroke_start = hit
	_stroke_exposure = 0.0
	if click_seconds > 0.0:
		editor.stroke_dab(hit, hit, mode.stroke_radius(self), click_seconds * session_flow)
		editor.flush()
		_stroke_exposure = click_seconds * session_flow
		mode.dabbed(self)


## A stroke that never left its spot gets the rest of min_stroke_seconds there as it ends.
func _top_up_click() -> void:
	var least := min_stroke_seconds * session_flow
	if least <= _stroke_exposure or _last_dab == Vector3.INF or _stroke_start == Vector3.INF:
		return
	if _stroke_start.distance_to(_last_dab) > session_radius * DWELL_RADIUS:
		return
	editor.stroke_dab(_last_dab, _last_dab, mode.stroke_radius(self), least - _stroke_exposure)
	editor.flush()
	_stroke_exposure = least
	mode.dabbed(self)


func _paint(seconds: float) -> void:
	if _dwell_anchor.distance_to(hit) <= session_radius * DWELL_RADIUS:
		dwell += seconds
	else:
		dwell = 0.0
		_dwell_anchor = hit
	var exposure := seconds * session_flow * dwell_gain(dwell)
	editor.stroke_dab(_last_dab, hit, mode.stroke_radius(self), exposure)
	editor.flush()
	_stroke_exposure += exposure
	sound.moved(_last_dab.distance_to(hit), seconds)
	_last_dab = hit
	mode.dabbed(self)


## A frame of a gesture the mode took itself (see _own_gesture): its sound hears how far the
## pointer's ground point moved over `seconds`, as _paint tells it for a dab stroke.
func follow_sound(seconds: float) -> void:
	if not _own_gesture or hit == Vector3.INF:
		return
	sound.moved(_sound_at.distance_to(hit), seconds)
	_sound_at = hit


## Where the pointer meets the ground this frame (layer 1), or Vector3.INF.
func _resolve_hit() -> void:
	var previous := hit
	hit = Vector3.INF
	if not has_pointer or _camera == null or _world_viewport == null:
		return
	if _over_gui.is_valid() and _over_gui.call() and not pressed:
		return
	var still := pointer == _hit_pointer or not _pen_kept
	if _live_pen and not pressed and previous != Vector3.INF and still:
		# A live Water stroke's pen stays where the hold left it until the pointer moves (a move in
		# the release's own frame, the button's event beside the last motion, is taken as none).
		# After the release the heights it read (the held derive's) are gone for a frame or two and
		# the ray then meets the new water's surface, so with no move of the hand the pen would
		# jump up and along the ray, and the canopy window over it would move two frames after the
		# release.
		hit = previous
		_hit_pointer = pointer
		_pen_kept = true
		return
	_live_pen = false
	_pen_kept = false
	var origin := _camera.project_ray_origin(pointer)
	var direction := _camera.project_ray_normal(pointer)
	if editor != null and editor.is_sculpting():
		_live_pen = _live_water()
		if pointer == _hit_pointer and previous != Vector3.INF:
			# A still pointer keeps its ground point; only its height follows the ground.
			hit = Vector3(previous.x, editor.ground_height_at(previous), previous.z)
			return
		_hit_pointer = pointer
		# The collision is brought up to date when the stroke ends; until then the ground
		# the brush is shaping is only in the document, so the ray marches its heights.
		# A live Water stroke carves its channel under the pen: on the drawn ground the ray to
		# the channel's floor at the tip grazes the uncut bank ahead of it, and the pen jumped
		# onto that bank for a frame every meter or so. Its pointer meets the ground the
		# stroke started from instead, so its own carve never moves the pen; the height
		# follows the drawn ground, as for a still pointer.
		var own := _live_water()
		var ground := editor.raycast_ground(origin, direction, _ray_reach(1000.0), not own)
		if not ground.is_empty():
			hit = ground.position
			hit_normal = ground.normal
			# Over water the ray stops at its surface (_stop_at_surface). A live stroke's water is
			# not the document's until its release, so that is the water standing at the stroke's
			# start: the pen meets neither the stroke's own carve nor its new water. Off that
			# water a live stroke's pen sits on the drawn ground below the start's.
			var met := hit
			_stop_at_surface(origin, direction)
			if own and hit == met:
				hit.y = editor.ground_height_at(hit)
		return
	var space := _world_viewport.find_world_3d().direct_space_state
	if space == null:
		return
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * _ray_reach())
	query.collision_mask = TERRAIN_LAYER
	# Every brush edits the ground under a bridge or its stones, never their tops; the Bridge
	# tool picks a crossing where it is drawn (a deck stands well above the bed under it).
	if not mode.sees_crossings:
		query.exclude = _crossing_bodies()
	var result := space.intersect_ray(query)
	if result.is_empty():
		# A mode may meet its own ground past the map edge (a river drawn on past it).
		hit = mode.hit_past_edge(origin, direction)
		if hit != Vector3.INF:
			hit_normal = Vector3.UP
		return
	hit = result.position
	hit_normal = result.normal
	_stop_at_surface(origin, direction)


## Lets the mode stop the ray short of the ground it met (BrushMode.hit_surface: the Water tool
## aims at the water surface over water, not the bed under it); a surface point faces up.
func _stop_at_surface(origin: Vector3, direction: Vector3) -> void:
	if editor == null or mode == null:
		return
	var stop := mode.hit_surface(editor, origin, direction, hit)
	if stop != hit:
		hit = stop
		hit_normal = Vector3.UP


## True while a held Water stroke carves live (TerraWaterLive): its pointer meets the ground the
## stroke started from (_resolve_hit).
func _live_water() -> bool:
	if editor == null or editor.terra == null:
		return false
	var live := editor.terra.water_live
	return live != null and (live.is_drawing() or live.is_stroking())


## The height (world Y) of the ground the pointer meets at world point `world` ([x, z]): the
## drawn ground, or the ground a live Water stroke started from. A scripted pointer aims there
## (render jobs), as a hand aims at the map point it traces.
func pointer_ground_height_at(world: Vector3) -> float:
	return editor.ground_height_at(world, not _live_water())


## The id of the authored structure whose collision (a roof, a wall) the pointer's ray meets first,
## or -1 (nothing, or something else first: a bridge). What a person sees under the pointer is the
## building, not the ground behind it that the brush ray reaches with the structures excluded,
## so the Structure tool picks by this.
func structure_under_pointer() -> int:
	var result := _structure_ray()
	if result.is_empty():
		return -1
	var body := result.get("collider") as Node
	return int(body.get_meta(AuthoredStructures.STRUCTURE_META, -1)) if body != null else -1


## Whether a building's collision (a roof, a wall) stands between `from` and `to`: the Village tool
## asks it with the camera and a furnishing's center, so a piece hidden behind a building cannot be
## hovered or picked, and one in front of it can be. The segment stops a little short of `to`.
func structure_blocks(from: Vector3, to: Vector3) -> bool:
	if _world_viewport == null or editor == null:
		return false
	var space := _world_viewport.find_world_3d().direct_space_state
	if space == null:
		return false
	var end := to - (to - from).normalized() * BLOCK_STOP_SHORT_M
	return _building_between(space, from, end)


## How far the view ray through world point `at` runs across the ground per meter it descends
## (world XZ per meter of height; zero for a view from straight above or with no camera): a point
## the pointer met on raised ground lies this far, times the height, short of where the same ray
## meets the ground once that rise is gone (WaterBrush.through_rises: a river's cut).
func ray_slant(at: Vector3) -> Vector2:
	if _camera == null:
		return Vector2.ZERO
	var along := -_camera.global_basis.z
	if _camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		along = (at - _camera.global_position).normalized()
	if along.y > -0.05:
		return Vector2.ZERO
	return Vector2(along.x, along.z) / -along.y


## Whether a building (an authored structure, or a wall row's house) is what the pointer is over:
## its ray meets one before the ground. The Village tool refuses a carried piece there, since the
## ground the brush ray reaches through a roof is hidden behind it.
func building_under_pointer() -> bool:
	if not has_pointer or _camera == null or _world_viewport == null or editor == null:
		return false
	if _over_gui.is_valid() and _over_gui.call() and not pressed:
		return false
	var space := _world_viewport.find_world_3d().direct_space_state
	if space == null:
		return false
	var origin := _camera.project_ray_origin(pointer)
	return _building_between(
		space, origin, origin + _camera.project_ray_normal(pointer) * _ray_reach()
	)


## True when the first thing the segment meets (bridges skipped) is a structure's body or a wall's.
func _building_between(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> bool:
	var query := PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = TERRAIN_LAYER
	var skipped := AuthoredCrossings.exclude_of(editor.map_root)
	skipped.append_array(AuthoredSettlements.exclude_of(editor.map_root))
	query.exclude = skipped
	var result := space.intersect_ray(query)
	if result.is_empty():
		return false
	var body := result.get("collider") as Node
	if body != null and int(body.get_meta(AuthoredStructures.STRUCTURE_META, -1)) >= 0:
		return true
	return AuthoredWalls.exclude_of(editor.map_root).has(result.get("rid"))


## The pointer's ray cast against the authored buildings (bridges and walls skipped), {} for none.
func _structure_ray() -> Dictionary:
	if not has_pointer or _camera == null or _world_viewport == null:
		return {}
	if _over_gui.is_valid() and _over_gui.call() and not pressed:
		return {}
	var space := _world_viewport.find_world_3d().direct_space_state
	if space == null:
		return {}
	var origin := _camera.project_ray_origin(pointer)
	var direction := _camera.project_ray_normal(pointer)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * _ray_reach())
	query.collision_mask = TERRAIN_LAYER
	if editor != null:
		var excluded := AuthoredCrossings.exclude_of(editor.map_root)
		excluded.append_array(AuthoredWalls.exclude_of(editor.map_root))
		excluded.append_array(AuthoredSettlements.exclude_of(editor.map_root))
		query.exclude = excluded
	return space.intersect_ray(query)


## Ray reach in meters: at least `floor_m`, extended to the active camera's far plane so zoomed-out
## 512 m perspective tabletop views still pick ground and structures across the whole map.
func _ray_reach(floor_m: float = RAY_LENGTH) -> float:
	return maxf(floor_m, _camera.far) if _camera != null else floor_m


## A mode that `fades` makes the cursor the canopy fade's brush window (BrushMode.fade_focus),
## so the canopy over it opens up; any other mode, no ground under the pointer, or no press
## held (the window opens only under a press, except the Water tool's hover lantern; the play
## brush, `fade_held_only`, has no lantern either), lets it close.
func _update_fade() -> void:
	# The trail and the lantern belong to the Water tool alone.
	if _live_water():
		_water_mode = mode
	CanopyFade.water_tool = _active and editor != null and mode == _water_mode
	# The lantern: the Water tool's window follows the cursor on hover; a press draws the
	# trail.
	var held := fade_held_only or not CanopyFade.water_tool
	if _active and mode.fades and hit != Vector3.INF and (pressed or not held):
		var focus := mode.fade_focus(self)
		var at := Vector3(focus.x, focus.y, focus.z)
		CanopyFade.set_brush(at, focus.w * fade_radius_factor, pressed)
	else:
		CanopyFade.clear_brush()
	var cut := mode.fade_cut(self) if _active else Vector4.ZERO
	if cut.w > 0.0:
		CanopyFade.set_cut(Vector3(cut.x, cut.y, cut.z), cut.w)
	else:
		CanopyFade.clear_cut()
	_send_peek(mode.wall_peek(self) if _active else Vector4.ZERO)


## Sets the global shader parameter PEEK_PARAM (BrushMode.wall_peek; read by room_wall.gdshader)
## when it changes.
func _send_peek(peek: Vector4) -> void:
	if peek == _peek_sent:
		return
	_peek_sent = peek
	RenderingServer.global_shader_parameter_set(PEEK_PARAM, peek)


## A point bedded on the ground below `point`: DragPlaceController's downward terrain ray,
## so a placed prop stands on the ground rather than on whatever the camera ray met.
func bedded(point: Vector3) -> Vector3:
	if _world_viewport == null:
		return point
	var space := _world_viewport.find_world_3d().direct_space_state
	var down := WaterSurface.cast_down(
		space, point, point.y + DOWNCAST_HEIGHT, TERRAIN_LAYER, _crossing_bodies()
	)
	return down.position if not down.is_empty() else point


## The map's crossing bodies (AuthoredCrossings.exclude_of), which the brush rays skip.
func _crossing_bodies() -> Array[RID]:
	if editor == null:
		return []
	var bodies := AuthoredCrossings.exclude_of(editor.map_root)
	bodies.append_array(AuthoredWalls.exclude_of(editor.map_root))
	bodies.append_array(AuthoredStructures.exclude_of(editor.map_root))
	bodies.append_array(AuthoredSettlements.exclude_of(editor.map_root))
	return bodies


func redraw() -> void:
	cursor.redraw()


## The cursor is the mode's to draw, at the pointer's ground point.
func _on_draw() -> void:
	# A mode holding a selection keeps drawing it while the pointer is off the ground (over the
	# pane, say), so the selected building does not vanish when its bar is reached for.
	if not _active or _camera == null or (hit == Vector3.INF and not mode.has_selection()):
		return
	mode.draw_cursor(self, cursor)
