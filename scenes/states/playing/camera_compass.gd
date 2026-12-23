class_name CameraCompass
extends Control

## The on-screen compass of the camera rig: one pebble disc holding a two-tone needle whose
## vermilion north end points at world north (-Z) as the view is turned now. Clicking the disc
## opens a PlayCard below it with turn buttons (always-live 90 degree turns, as Q / E and `[` / `]`
## depend on what the pointer or a brush owns) and a tilt row (a flatter and a steeper arrow
## either side of an elevation gauge that doubles as the top-down button, O); clicking the disc
## again closes the card. Pebbles, as the rest of the HUD: each disc and button wears the glass
## leaf's surface (parchment) with the edge role's rim and a small contact shadow, the gauge's
## elevation ray in the state role (ink: it shows what is), the chevrons ink, and a hovered button
## a step deeper (SURFACE_HOVER). No sunflower: nothing in play is a fill at rest. The gauge's ray
## reads below home too: in play the street (EyeView) looks from 35 degrees up to 60 down, and a
## flatter press at home glides down to it (CameraView.tilt_by); authoring is orbit-only
## (street_allowed = false).
##
## A plain Control that draws itself and hit-tests its buttons: it wears the glass theme only
## so its drawing reads the glass roles (ThemeColors.of), and it costs nothing while it is
## still. It stops mouse events (mouse_filter STOP) over its own rectangle only, which also
## makes GameMap's pointer handling step around it (a hovered control is "over the GUI").
## CameraController owns it and feeds it the yaw and pitch.

## Emitted with +1 (clockwise on the compass, the E turn) or -1 (the Q turn).
signal turn_requested(direction: int)
## Emitted with the degrees to tilt by: negative flatter, positive steeper (TILT_STEP).
signal tilt_requested(degrees: float)
## Emitted by the elevation gauge: the O key's toggle.
signal top_down_requested
## Emitted by the tabletop projection button: toggle orthographic and perspective tabletop views.
signal perspective_requested

## The hit areas of the tilt row.
enum Tilt { NONE, FLATTER, TOP_DOWN, STEEPER }

## The canvas layer it lives on: above the board, below the menu.
const LAYER := 1
## The buttons' radius: 40 px across, the HUD's target floor (UI_TASTE S7).
const BUTTON_RADIUS := 20.0
const MARGIN := 16.0
const SLIDE_SECONDS := 0.25
## The tilt row below the dial: arrows TILT_REACH either side of the gauge, one TILT_STEP each.
const TILT_ROW_GAP := 6.0
const TILT_BUTTON_RADIUS := 20.0
const GAUGE_RADIUS := 20.0
const TILT_REACH := 46.0
const TILT_STEP := 15.0
## A pebble's rim (the kit's rim(): 2 px of the edge role) and its contact shadow, drawn as a
## disc SHADOW_GROW wider and SHADOW_DROP lower in the shadow role.
const RIM_WIDTH := 2.0
const SHADOW_GROW := 1.5
const SHADOW_DROP := 1.0
## A row of pebbles the compass stands under (map building's Undo / Redo / Save / Leave) joins this
## group and answers compass_shelf() with its rect in canvas units, or an empty Rect2 while hidden.
## The compass then sits SHELF_GAP below it, right-aligned to the same edge.
const SHELF_GROUP := &"compass_shelf"
const SHELF_GAP := 8.0
## A card that stands below the compass (AuthoringWelcome) joins this group; the compass calls its
## stand_below_compass(rect) with the rect it is moving to each time it is placed.
const BELOW_GROUP := &"below_compass"
## The compass's own group, so such a card finds it when it first shows.
const GROUP := &"camera_compass"
## The folded compass: the disc's radius (40 across, the HUD's target floor, a pebble's height),
## the card's pads, its gap under the disc and its width (the tilt row's three discs and pads).
const FOLD_RADIUS := 20.0
const FOLD_PAD := 8.0
const FOLD_GAP := 6.0
const FOLD_WIDTH := (TILT_REACH + TILT_BUTTON_RADIUS) * 2.0 + FOLD_PAD * 2.0
## The gap a card beside the compass leaves to it (keep_clear_rect).
const CLEAR_GAP := 8.0
## The two-tone needle through the disc's center: each half's reach and its half width.
const NEEDLE_REACH := 12.0
const NEEDLE_HALF_W := 4.0

## Where the compass is placed (the end of its slide), in canvas units.
var target := Vector2.ZERO
## Whether stepping down to the street (EyeView, V) is available in the current mode; false in
## authoring (orbit-only), so tilt tooltips omit the street-view hint there.
var street_allowed := true

var _slide: Tween = null
var _yaw: float = CameraRig.HOME_YAW
var _pitch: float = CameraRig.HOME_PITCH
var _hover: int = 0  # -1 left button, 1 right button, 0 none
var _tilt_hover: Tilt = Tilt.NONE
var _keys_label: String = "Q E"
var _brush_owns_keys: bool = false
## The compass's turn/tilt card is out.
var _open := false
var _disc_hover := false
## Whether elevated perspective tabletop view is active (synced by CameraController).
var _perspective := false
var _perspective_hover := false


## A compass in its own CanvasLayer under `parent`: above the board and below the menus, so
## its buttons are real GUI the map's pointer handling already steps around.
static func attach(parent: Node) -> CameraCompass:
	var layer := CanvasLayer.new()
	layer.name = "CameraCompassLayer"
	layer.layer = LAYER
	parent.add_child(layer)
	var compass := CameraCompass.new()
	compass.name = "CameraCompass"
	layer.add_child(compass)
	return compass


func _ready() -> void:
	theme = ThemeColors.glass_theme()
	mouse_filter = Control.MOUSE_FILTER_STOP
	_apply_size()
	mouse_exited.connect(_on_mouse_exited)
	add_to_group(DrawerContainer.WATCHERS)
	add_to_group(GROUP)
	get_viewport().size_changed.connect(on_drawers_moved, CONNECT_DEFERRED)
	on_drawers_moved.call_deferred()


## Keep clear of an open right drawer: the compass sits in the top corner of the span the drawers
## leave free (or SHELF_GAP under a shelf in SHELF_GROUP), and slides when a drawer opens or
## closes (the drawers call this on every node in DrawerContainer.WATCHERS, as for InputHints).
func on_drawers_moved() -> void:
	var viewport := get_viewport()
	if viewport == null:
		return
	var span := DrawerContainer.free_span(viewport)
	var edge := span.y - MARGIN
	target = Vector2(edge - size.x, MARGIN)
	var shelf := shelf_rect()
	if shelf.has_area():
		target = Vector2(shelf.end.x - size.x, shelf.end.y + SHELF_GAP)
	get_tree().call_group(BELOW_GROUP, "stand_below_compass", Rect2(target, size))
	if _slide != null and _slide.is_valid():
		_slide.kill()
	if not is_inside_tree() or not visible or position == Vector2.ZERO:
		position = target
		return
	_slide = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_slide.tween_property(self, "position", target, SLIDE_SECONDS)


## The rect of the shown row the compass stands under (SHELF_GROUP), or an empty Rect2.
func shelf_rect() -> Rect2:
	var node := _shelf_node()
	return node.call("compass_shelf") if node != null else Rect2()


## The rect a card beside the compass keeps out of, in canvas units: where the compass is placed,
## grown by CLEAR_GAP. The look card that hangs under its pebble (LevelEditPanel.hang_at) stops
## short of it, so both show.
func keep_clear_rect() -> Rect2:
	return Rect2(target, size).grow(CLEAR_GAP)


## Whether the compass's turn/tilt card is out.
func is_card_open() -> bool:
	return _open


## Opens or closes the compass's card (the disc's click); the disc stays where it stands.
func toggle_card() -> void:
	_open = not _open
	_hover = 0
	_tilt_hover = Tilt.NONE
	_perspective_hover = false
	_apply_size()
	on_drawers_moved()
	if _slide != null and _slide.is_valid():
		_slide.kill()
	position = target
	queue_redraw()


## Show whether the elevated perspective tabletop view is active on the projection toggle button.
func set_perspective(active: bool) -> void:
	if _perspective == active:
		return
	_perspective = active
	queue_redraw()


## Whether the projection toggle button reads as perspective.
func is_perspective() -> bool:
	return _perspective


## Whether `point` is over the tabletop projection toggle button (center of the turn row).
func perspective_at(point: Vector2) -> bool:
	if not _open:
		return false
	return point.distance_to(_turn_center()) <= BUTTON_RADIUS


## The angle the needle stands at: the view's north (CameraRig.north_angle).
func needle_angle() -> float:
	return CameraRig.north_angle(_yaw)


## Whether `point` is over the compass disc.
func disc_at(point: Vector2) -> bool:
	return point.distance_to(_dial_center()) <= FOLD_RADIUS


## The shelf is found by group and asked for its rect by name: the play HUD and the authoring row
## both join SHELF_GROUP but share no base class.
func _shelf_node() -> Node:
	if not is_inside_tree():
		return null
	for node in get_tree().get_nodes_in_group(SHELF_GROUP):
		var rect: Rect2 = node.call("compass_shelf")
		if rect.has_area():
			return node
	return null


## The resting disc, or the disc over its open card.
func _apply_size() -> void:
	if not _open:
		custom_minimum_size = Vector2.ONE * (FOLD_RADIUS + 4.0) * 2.0
	else:
		custom_minimum_size = Vector2(FOLD_WIDTH, _tilt_row_y() + GAUGE_RADIUS + FOLD_PAD + 4.0)
	size = custom_minimum_size


## The compass's card under the disc.
func _card_rect() -> Rect2:
	var top := (FOLD_RADIUS + 4.0) * 2.0 + FOLD_GAP
	return Rect2(2.0, top, size.x - 4.0, size.y - top - 4.0)


## Where the turn buttons stand: the card's first row.
func _turn_center() -> Vector2:
	return Vector2(size.x * 0.5, _card_rect().position.y + FOLD_PAD + BUTTON_RADIUS)


## Show the heading of the view (CameraRig yaw, degrees).
func set_yaw(yaw_deg: float) -> void:
	if is_equal_approx(yaw_deg, _yaw):
		return
	_yaw = yaw_deg
	queue_redraw()


## Show the elevation of the view (CameraRig pitch, degrees) on the gauge.
func set_pitch(pitch_deg: float) -> void:
	if is_equal_approx(pitch_deg, _pitch):
		return
	_pitch = pitch_deg
	queue_redraw()


## Show the heading and the elevation of the view.
func set_view(yaw_deg: float, pitch_deg: float) -> void:
	set_yaw(yaw_deg)
	set_pitch(pitch_deg)


## Follow who owns Q / E: with a brush out they are its footprint turn and the view turns on
## Alt + Q / E. Keeps the tooltip and the hint bar's turn-keys chip naming the live mapping.
func sync_keys(brush_owns_keys: bool) -> void:
	if brush_owns_keys == _brush_owns_keys:
		return
	var old := CameraRig.turn_hint(_brush_owns_keys)
	var live := CameraRig.turn_hint(brush_owns_keys)
	_brush_owns_keys = brush_owns_keys
	_keys_label = live.key
	UIManager.replace_hint(old.key, live.key, live.action)


## -1 or 1 for a point over the left or right button, 0 elsewhere. Pure but for the size.
func button_at(point: Vector2) -> int:
	if not _open:
		return 0
	var center := _turn_center()
	for side in [-1, 1]:
		if point.distance_to(center + Vector2(TILT_REACH * side, 0.0)) <= BUTTON_RADIUS:
			return side
	return 0


## Which tilt-row control a point is over (Tilt.NONE elsewhere). Pure but for the size.
func tilt_at(point: Vector2) -> Tilt:
	if not _open:
		return Tilt.NONE
	var center := Vector2(size.x * 0.5, _tilt_row_y())
	if point.distance_to(center) <= GAUGE_RADIUS:
		return Tilt.TOP_DOWN
	for side in [-1, 1]:
		var at := center + Vector2(TILT_REACH * side, 0.0)
		if point.distance_to(at) <= TILT_BUTTON_RADIUS:
			return Tilt.FLATTER if side < 0 else Tilt.STEEPER
	return Tilt.NONE


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var at := (event as InputEventMouseMotion).position
		var over := button_at(at)
		var tilt_over := tilt_at(at)
		var disc_over := disc_at(at)
		var persp_over := perspective_at(at)
		if (
			over != _hover
			or tilt_over != _tilt_hover
			or disc_over != _disc_hover
			or persp_over != _perspective_hover
		):
			_hover = over
			_tilt_hover = tilt_over
			_disc_hover = disc_over
			_perspective_hover = persp_over
			queue_redraw()
		accept_event()
	elif event is InputEventMouseButton:
		var click := event as InputEventMouseButton
		if click.button_index == MOUSE_BUTTON_LEFT and click.pressed:
			_press(click.position)
		accept_event()


func _press(at: Vector2) -> void:
	if disc_at(at):
		toggle_card()
		return
	if perspective_at(at):
		perspective_requested.emit()
		return
	var side := button_at(at)
	if side != 0:
		turn_requested.emit(side)
		return
	match tilt_at(at):
		Tilt.FLATTER:
			tilt_requested.emit(-TILT_STEP)
		Tilt.STEEPER:
			tilt_requested.emit(TILT_STEP)
		Tilt.TOP_DOWN:
			top_down_requested.emit()


func _get_tooltip(at_position: Vector2) -> String:
	if disc_at(at_position):
		return (
			(
				"North is toward the red point. Click to %s the turn and tilt controls;"
				+ " turn the view with %s."
			)
			% ["close" if _open else "open", _keys_label]
		)
	if perspective_at(at_position):
		if _perspective:
			return "Switch to orthographic tabletop view (Shift+V). Currently perspective."
		return "Switch to perspective tabletop view (Shift+V). Currently orthographic."
	match tilt_at(at_position):
		Tilt.FLATTER:
			if street_allowed:
				return (
					"Tilt flatter (Alt + drag down to up)."
					+ " Past home it steps down to the street (V)."
				)
			return "Tilt flatter (Alt + drag down to up)."
		Tilt.STEEPER:
			if street_allowed:
				return (
					"Tilt steeper (Alt + drag up to down)."
					+ " From the street the steepest look climbs up (V)."
				)
			return "Tilt steeper (Alt + drag up to down)."
		Tilt.TOP_DOWN:
			return "Top-down view (O); press again to go back"
	var side := button_at(at_position)
	if side == 0:
		return "North is toward the red point. Turn the view with %s or the buttons." % _keys_label
	return "Turn the view %s (%s)" % ["left" if side < 0 else "right", _keys_label]


func _on_mouse_exited() -> void:
	if _hover != 0 or _tilt_hover != Tilt.NONE or _disc_hover or _perspective_hover:
		_hover = 0
		_tilt_hover = Tilt.NONE
		_disc_hover = false
		_perspective_hover = false
		queue_redraw()


## The disc's center, at the compass's right so it stays put as the card opens.
func _dial_center() -> Vector2:
	return Vector2(size.x - FOLD_RADIUS - 4.0, FOLD_RADIUS + 4.0)


## The y of the tilt row's center: below the card's turn row.
func _tilt_row_y() -> float:
	return _turn_center().y + BUTTON_RADIUS + TILT_ROW_GAP + GAUGE_RADIUS


## The compass: the card when it is out (the turn row, then the tilt row), then the disc
## with its needle turned to the view's north.
func _draw() -> void:
	if _open:
		var card := get_theme_stylebox(&"panel", &"PlayCard")
		if card != null:
			draw_style_box(card, _card_rect())
		var turn := _turn_center()
		for side in [-1, 1]:
			_draw_button(turn + Vector2(TILT_REACH * side, 0.0), side)
		_draw_perspective_button(turn)
		_draw_tilt_row()
	var center := _dial_center()
	_draw_pebble(center, FOLD_RADIUS, _disc_hover or _open)
	var north := Vector2.UP.rotated(needle_angle())
	var across := Vector2.RIGHT.rotated(needle_angle()) * NEEDLE_HALF_W
	# A two-tone needle through the center, the only north cue: the disc carries no letter. Both
	# halves are one size (a hollow south half reads as the smaller end): the north half
	# vermilion, as a compass needle's north end is, the south half the warm soft ink washed
	# toward the sheet. No outline stroke.
	var head := center + north * NEEDLE_REACH
	var tail := center - north * NEEDLE_REACH
	draw_colored_polygon(
		PackedVector2Array([head, center + across, center - across]), ThemeColors.VERMILION
	)
	draw_colored_polygon(
		PackedVector2Array([tail, center - across, center + across]),
		_role(ThemeColors.TEXT_OFF).lerp(ThemeColors.SHEET, 0.4)
	)
	draw_circle(center, 1.5, ThemeColors.INK)


## The tilt row: a flatter arrow (chevron down), the elevation gauge, a steeper arrow (chevron up).
func _draw_tilt_row() -> void:
	var center := Vector2(size.x * 0.5, _tilt_row_y())
	var ink := _role(ThemeColors.TEXT)
	for side in [-1, 1]:
		var at := center + Vector2(TILT_REACH * side, 0.0)
		var tilt := Tilt.FLATTER if side < 0 else Tilt.STEEPER
		_draw_pebble(at, TILT_BUTTON_RADIUS, _tilt_hover == tilt)
		var lean := 3.0 if side > 0 else -3.0  # chevron up when steeper, down when flatter
		draw_polyline(
			PackedVector2Array(
				[at + Vector2(-5.0, lean), at + Vector2(0.0, -lean), at + Vector2(5.0, lean)]
			),
			ink,
			2.5,
			true
		)
	_draw_pebble(center, GAUGE_RADIUS, _tilt_hover == Tilt.TOP_DOWN)
	var state := _role(ThemeColors.STATE)
	if _pitch >= CameraRig.TOP_DOWN_PITCH - 0.5:
		# Top-down is on: the gauge's rim turns ink, as an on toggle does.
		draw_arc(center, GAUGE_RADIUS - RIM_WIDTH * 0.5, 0.0, TAU, 40, state, RIM_WIDTH, true)
	# The elevation: a horizon tick and the camera's ray from its foot, rising with the pitch.
	var foot := center + Vector2(-5.0, 6.0)
	var horizon := _role(ThemeColors.TEXT_SOFT)
	draw_line(foot + Vector2(-4.0, 0.0), foot + Vector2(15.0, 0.0), horizon, 1.5, true)
	var ray := Vector2.from_angle(-deg_to_rad(_pitch)) * 15.0
	draw_line(foot, foot + ray, state, 2.5, true)
	draw_circle(foot + ray, 2.2, state)


func _draw_button(at: Vector2, side: int) -> void:
	_draw_pebble(at, BUTTON_RADIUS, _hover == side)
	# A chevron pointing the way the north wedge will go: left button counter-clockwise.
	var s := float(side)
	draw_polyline(
		PackedVector2Array(
			[at + Vector2(-3.5 * s, -6.0), at + Vector2(3.5 * s, 0.0), at + Vector2(-3.5 * s, 6.0)]
		),
		_role(ThemeColors.TEXT),
		2.5,
		true
	)


## Tabletop projection toggle pebble: parallel grid rails when orthographic, converging perspective
## frustum rails with an active state rim when elevated perspective tabletop is on.
func _draw_perspective_button(at: Vector2) -> void:
	_draw_pebble(at, BUTTON_RADIUS, _perspective_hover)
	var state := _role(ThemeColors.STATE)
	var ink := state if _perspective else _role(ThemeColors.TEXT)
	if _perspective:
		draw_arc(at, BUTTON_RADIUS - RIM_WIDTH * 0.5, 0.0, TAU, 40, state, RIM_WIDTH, true)
		# Converging perspective grid: top narrows toward the horizon.
		draw_line(at + Vector2(-4.5, -5.5), at + Vector2(4.5, -5.5), ink, 1.8, true)
		draw_line(at + Vector2(-6.5, 0.0), at + Vector2(6.5, 0.0), ink, 1.8, true)
		draw_line(at + Vector2(-8.5, 5.5), at + Vector2(8.5, 5.5), ink, 2.0, true)
		draw_line(at + Vector2(-8.5, 5.5), at + Vector2(-4.5, -5.5), ink, 2.0, true)
		draw_line(at + Vector2(0.0, 5.5), at + Vector2(0.0, -5.5), ink, 1.8, true)
		draw_line(at + Vector2(8.5, 5.5), at + Vector2(4.5, -5.5), ink, 2.0, true)
		return
	# Parallel orthographic grid.
	for y_off in [-5.5, 0.0, 5.5]:
		draw_line(at + Vector2(-6.5, y_off), at + Vector2(6.5, y_off), ink, 1.8, true)
	for x_off in [-6.5, 0.0, 6.5]:
		draw_line(at + Vector2(x_off, -5.5), at + Vector2(x_off, 5.5), ink, 1.8, true)


## One pebble disc: its contact shadow, the surface (a step deeper when `lit`) and its rim.
func _draw_pebble(at: Vector2, radius: float, lit: bool) -> void:
	var shade := _role(ThemeColors.SHADOW)
	draw_circle(at + Vector2(0.0, SHADOW_DROP), radius + SHADOW_GROW, shade, true, -1.0, true)
	var fill := _role(ThemeColors.SURFACE_HOVER if lit else ThemeColors.SURFACE)
	draw_circle(at, radius, fill, true, -1.0, true)
	var rim := _role(ThemeColors.EDGE)
	draw_arc(at, radius - RIM_WIDTH * 0.5, 0.0, TAU, 48, rim, RIM_WIDTH, true)


## The color `role` resolves to on the compass (the glass leaf's: it wears the glass theme).
func _role(role: StringName) -> Color:
	return ThemeColors.of(self, role)
