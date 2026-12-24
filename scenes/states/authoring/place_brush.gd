class_name PlaceBrush
extends BrushMode

## The Place tool's mode (PlaceTool): a click places a prop of `rule`, bedded on the ground
## and turned at random; dragging while pressed turns it toward the pointer once the pointer
## has moved TURN_START_PX. Over a placed prop, Shift+wheel scales it and RMB or Delete
## removes it (`picks`); a press over one places nothing. Props are AuthoringEditor's
## (place_prop, turn_prop, scale_prop, remove_prop; an edit stays open until end() commits it).
##
## Cursor: the hovered prop's footprint, the prop being placed, or a small marker that turns
## red where the prop's base would straddle a drop of more than PLACE_DROP_WARN_M (it would be
## sunk that far to stand).
##
## A map with a floor (an enclosed map: rock with rooms carved in it, docs/systems/rooms.md). A
## piece stands on a room's, a corridor's or a cave's floor, never on the rock's ink top. The
## pointer's point is the hand's aim through the near wall (LightFloor.aim): over a floor, a near
## stub or the ink cap it is the floor straight under the hand, the stub taken as glass, and where
## that floor is hidden behind the stub (`through`) the ring and the footprint of the piece being
## set draw as a dashed outline over it; over a far wall's face it is the floor at that wall's foot
## in the hand's column; a point that lands in rock comes in to the nearest floor within
## LightFloor.AIM_REACH_M; and a floor point within LightFloor.INSET_M of a wall holds that far in,
## so a piece never stands inside a wall. With no floor that near, or with the point on a placed
## light's stand (LightMarks.on_stand, `on_stand`), the point is `refused`: the cursor is the
## refused ring (BrushCursor.draw_refused_ring: the refusal red with no glow, the one refused mark
## of Place and Light), a press places nothing and the hint row's Click and Drag chips stand off in
## place; on a light's stand the Click chip says why (STAND_TEXT). A press on a floor places
## unless the hand is on a placed piece itself (within ON_PIECE_SHARE of its pick extent), so
## pieces can be heaped against a large one; on an open map a press anywhere over a piece's extent
## takes the piece. On every map the hint row says what a press does and how a piece is resized
## (hint_rows): Shift + scroll over a placed piece steps it along PropRows' notch ladder, half to
## double its size, and its ring, its pick radius and its footing follow.
##
## The ring glides (glide): the point itself can jump where the aim changes its rule (the hand
## passing a far wall's top, from the wall's foot to the ink cap at the hand), and there the drawn
## ring eases from where it was to the point over GLIDE_S (UiMotion.STATE_S). A jump is the point
## moving more than GLIDE_JUMP_M in one frame and as far apart from the hand's own point on a
## level plane, so on the floor, where the two move together, and on a far wall's face, where the
## point holds still, the ring is the point every frame and never lags the hand. The glide eases
## out quadratically (ease_out): three quarters of its way in its first half, settling at the
## hand; at 60 fps it takes about 10 frames. While it glides the ring is one whole ring at full
## strength, drawn over the world (never dashed for a stub it passes), and it keeps the look of
## where it left (shows_refused, shows_stand): the red, the off chips and the stand's reason
## change when it arrives. Under the reduce-motion setting (UiMotion.reduced) it never glides:
## the ring is the point every frame.
##
## A ring on a floor hidden behind a stub is drawn as `stub_look` says (see there).

## Pointer travel (px) after a press before the drag turns a newly placed prop.
const TURN_START_PX := 10.0
## Pointer travel (px) after a press over an existing prop before drag-moving it.
const MOVE_START_PX := 6.0
const PLACE_MARKER_M := 0.6
## The marker turns red where the prop's base footprint straddles a drop of more than this
## (AuthoringEditor.footing_drop, meters).
const PLACE_DROP_WARN_M := 0.25
## The refused cursor's ring tint: the board's refusal red (BrushCursor.REFUSED_TINT).
const REFUSED_TINT := BrushCursor.REFUSED_TINT
## The Click chip's words while the point is on a placed light's stand: why a press places nothing.
const STAND_TEXT := "A light stands here"
## The Shift + Scroll chip's words where no piece is under the hand: how a placed piece is resized.
const RESIZE_TEXT := "Resize a piece"
## stub_look's two values (see there).
const STUB_DASHED := 0
const STUB_PEEK := 1
## The ring's glide (see the header): its length (s), the jump that starts one (world m, the point's
## move apart from the hand's level point in one frame), and the longest frame it advances by (s),
## so a slow frame does not skip it.
const GLIDE_S := UiMotion.STATE_S
const GLIDE_JUMP_M := 0.3
const GLIDE_FRAME_S := 1.0 / 30.0
## How long the stub in front of a hidden ring takes to open or close (s; STUB_PEEK).
const PEEK_S := 0.15
## On a map with a floor the hand takes a placed piece only within this share of its pick extent
## (the piece's body, not the ground round it): a scaled cave boulder's extent of over 1 m took
## four of seven clicks meant for the floor beside it.
const ON_PIECE_SHARE := 0.5

## How a ring on a floor hidden behind a stub is drawn, one of two looks the owner picks between:
## STUB_DASHED (default) the ring dashed through the stub (BrushCursor.draw_flat_ring's `through`),
## the wall left whole; STUB_PEEK the stub makes room, opening round the line of sight to the ring
## in a patch about twice the ring's width with a soft rim (wall_peek, sent as the global shader
## parameter BrushTool.PEEK_PARAM; room_wall.gdshaderinc's PEEK_R), so the ring is seen whole on
## the floor.
static var stub_look: int = STUB_DASHED

## The species rule a click places (AuthoringEditor.species_rule), or {}.
var rule: Dictionary = {}
## True while the pointer is over rock with no floor near, on a map with a floor (see the header):
## nothing is placed.
var refused: bool = false
## True while the point is refused because it lies on a placed light's stand (LightMarks.on_stand).
var on_stand: bool = false
## True while the pointer's point is a floor hidden behind a stub or the ink cap (LightFloor.aim):
## the ring draws as an outline through it.
var through: bool = false
## The hint row's rows last laid (hint_rows).
var rows: Array = []
## The palette the picked piece's name is read from (AuthoringPanel.place_label); frame() follows
## the editor's.
var palette_root: String = PaletteLibrary.DEFAULT_ROOT
## The rule whose name the Click chip shows, and that name (hint_rows).
var _named_rule: Dictionary = {}
var _name: String = ""

## The prop being placed and turned, the existing prop being dragged, and the hovered prop.
var _placing: Dictionary = {}
var _turning: bool = false
var _moving: Dictionary = {}
var _moving_started: bool = false
var _hover: Dictionary = {}
## The map's floor, rebuilt when its plan changes; null on an open map.
var _floor: LightFloor = null
## The point and the hand's level point the last hit_surface found (world), and the glide drawn from
## them (glide); the drawn point is the glide's "at".
var _target := Vector3.INF
var _level := Vector3.INF
var _glide: Dictionary = {}
## What the drawn ring shows ({"refused", "stand"}): the live point's state, held from the glide's
## start until it arrives (see the header).
var _shows := {"refused": false, "stand": false}
## How open the stub in front of a hidden ring stands (0..1; STUB_PEEK), and where.
var _peek := 0.0
var _peek_at := Vector3.ZERO


## The glide after one frame of `dt` seconds (see the header): `state` the last one ({} at first),
## `target` the point and `level` the hand's level point this frame, `length` the glide's length
## (s; 0 never glides, for reduce motion). Returns {"at": the drawn point, "from", "t", "length",
## "jumped": true on the frame a glide starts, "target", "level"}: "at" is `target` unless the
## point jumped more than GLIDE_JUMP_M apart from `level` within the last `length`, and then it
## eases out (ease_out) from where it was drawn at the jump to the live target. Pure.
static func glide(
	state: Dictionary, target: Vector3, level: Vector3, dt: float, length: float = GLIDE_S
) -> Dictionary:
	if state.is_empty() or target == Vector3.INF:
		return {
			"at": target,
			"from": target,
			"t": length,
			"length": length,
			"jumped": false,
			"target": target,
			"level": level,
		}
	var step := minf(dt, GLIDE_FRAME_S)
	var t := float(state["t"]) + step
	var from: Vector3 = state["from"]
	var last: Vector3 = state["target"]
	# A jump: the point itself moves more than a step, and apart from the hand's level point. On the
	# floor the two move together; on a far wall's face the point holds still while the level point
	# races up the wall, so neither starts a glide.
	var moved := target - last
	var apart := moved - (level - (state["level"] as Vector3))
	var jumped := false
	if last == Vector3.INF or (moved.length() > GLIDE_JUMP_M and apart.length() > GLIDE_JUMP_M):
		from = state["at"] if state["at"] != Vector3.INF else target
		t = step
		jumped = length > 0.0 and last != Vector3.INF
	var at := target
	if t < length:
		at = from.lerp(target, ease_out(t / length))
	return {
		"at": at,
		"from": from,
		"t": t,
		"length": length,
		"jumped": jumped,
		"target": target,
		"level": level,
	}


## The glide's share of its way at share `x` (0..1) of its length: a quadratic ease-out,
## `1 - (1 - x)^2`, fast first and settling at the hand (docs/UI_TASTE.md M2, an arrival eases
## out). Pure.
static func ease_out(x: float) -> float:
	var r := 1.0 - clampf(x, 0.0, 1.0)
	return 1.0 - r * r


## True while the glide `state` (glide) is under way: the drawn ring has not reached the point.
## Pure.
static func is_gliding(state: Dictionary) -> bool:
	return not state.is_empty() and float(state["t"]) < float(state["length"])


## The look the ring shows (see the header): `shown` what it showed last frame, `live` the live
## point's ({"refused", "stand"}), `state` this frame's glide. The live look except while the
## ring glides, when it keeps the look it had where it left. Pure.
static func shown_look(shown: Dictionary, live: Dictionary, state: Dictionary) -> Dictionary:
	return shown if is_gliding(state) else live


## True while the drawn ring shows the refused look (shows the live `refused` except while it
## glides; see the header).
func shows_refused() -> bool:
	return bool(_shows["refused"]) if is_gliding(_glide) else refused


## True while the drawn ring shows the refused look of a placed light's stand (as shows_refused).
func shows_stand() -> bool:
	return bool(_shows["stand"]) if is_gliding(_glide) else on_stand


func _init() -> void:
	picks = true


func has_target() -> bool:
	return not _hover.is_empty()


## The rows the hint bar shows for what a press does now, key chips only, on every map: over a
## placed piece how to resize and remove it, elsewhere what a click places, how to turn it and how a
## placed piece is resized. Pure of the scene.
func hint_rows() -> Array:
	if not _hover.is_empty() and _placing.is_empty():
		return [
			{"key": "Drag", "action": "Move"},
			{"key": "Shift + Scroll", "action": "Resize"},
			{"key": "Del", "action": "Remove"},
		]
	if rule.is_empty():
		return []
	if not is_same(rule, _named_rule):
		_named_rule = rule
		_name = AuthoringPanel.place_label(rule, palette_root).to_lower()
	var rows_now: Array = [
		{"key": "Click", "action": "Place " + _name},
		{"key": "Drag", "action": "Turn it"},
		{"key": "Shift + Scroll", "action": RESIZE_TEXT},
	]
	if shows_refused():
		# The chips stay in place, off, so the row keeps its width as the hand leaves the room; on a
		# light's stand the Click chip says why.
		for row: Dictionary in rows_now:
			row["off"] = true
		if shows_stand():
			rows_now[0]["action"] = STAND_TEXT
	return rows_now


func press(brush: BrushTool) -> bool:
	# The hover is from the last frame; the pointer may have jumped since (a press that
	# arrives with its own motion), so look again at the press point.
	_update_hover(brush)
	if not _hover.is_empty():
		_moving = _hover
		_moving_started = false
	elif not rule.is_empty() and not refused:
		_placing = brush.editor.place_prop(rule, brush.bedded(brush.hit), brush.hit_normal)
	return false


## The pointer's point: on a map with a floor the hand's aim through the near wall (LightFloor.aim;
## see the header), with `through` set where that floor is hidden and `refused` where it is on a
## placed light's stand, and the ray's point on the ink cap with `refused` set where no floor is
## near; elsewhere the terrain hit.
func hit_surface(
	editor: AuthoringEditor, origin: Vector3, direction: Vector3, ground: Vector3
) -> Vector3:
	refused = false
	on_stand = false
	through = false
	var f := _floor_of(editor)
	if f == null:
		_target = ground
		_level = ground
		return ground
	var o := editor.to_map(origin)
	var d := editor.to_map(origin + direction) - o
	var cut := RoomLook.cut_of(f.plan.floor_span()).y
	var t := (cut - o.y) / d.y if absf(d.y) > 1e-5 else -1.0
	_level = editor.to_world(o + d * t) if t > 0.0 else ground
	var aimed := f.aim(o, d)
	if aimed.is_empty():
		refused = true
		_target = _level
	elif bool(aimed["open"]):
		_target = ground
	else:
		through = bool(aimed["through"])
		var at: Vector3 = aimed["at"]
		on_stand = LightMarks.on_stand(editor.document.lights, Vector2(at.x, at.z))
		refused = on_stand
		_target = editor.to_world(at)
	return _target


## The placed piece the hand at world `hit` takes, or {}: on a map with a floor only within
## ON_PIECE_SHARE of its pick extent (see the header), elsewhere anywhere over its extent.
func pick_at(editor: AuthoringEditor, hit: Vector3) -> Dictionary:
	var found := editor.prop_at(hit)
	if found.is_empty() or _floor_of(editor) == null:
		return found
	var centre := editor.prop_position(found)
	var off := Vector2(hit.x - centre.x, hit.z - centre.z).length()
	return found if off <= float(found.get("radius", 0.0)) * ON_PIECE_SHARE else {}


## True when the press placed a new prop or began dragging an existing one.
func took_press() -> bool:
	return not _placing.is_empty() or not _moving.is_empty()


func frame(brush: BrushTool) -> void:
	if not _placing.is_empty():
		_turn_placing(brush)
	elif not _moving.is_empty():
		_move_dragging(brush)
	elif not brush.pressed:
		_update_hover(brush)
	if brush.editor != null:
		palette_root = brush.editor.palette_root
	var dt := brush.get_process_delta_time()
	var still := UiMotion.reduced()
	var length := 0.0 if still else GLIDE_S
	_glide = glide(_glide, _target if _floor != null else Vector3.INF, _level, dt, length)
	_shows = shown_look(_shows, {"refused": refused, "stand": on_stand}, _glide)
	_lay_hints()
	var open := (
		stub_look == STUB_PEEK
		and _floor != null
		and through
		and _hover.is_empty()
		and not is_gliding(_glide)
	)
	if open:
		_peek_at = shown(brush)
	var rate := 1.0 if still else minf(dt, GLIDE_FRAME_S) / PEEK_S
	_peek = move_toward(_peek, 1.0 if open else 0.0, rate)


## The point the hand's ring is drawn at: the glide's on a map with a floor, else the hit.
func shown(brush: BrushTool) -> Vector3:
	var at: Vector3 = _glide.get("at", Vector3.INF)
	return at if _floor != null and at != Vector3.INF else brush.hit


## The patch the stub in front of a hidden ring opens (stub_look 2; see there): world centre in
## xyz, how open in w (0 closed).
func wall_peek(_brush: BrushTool) -> Vector4:
	if _peek <= 0.0:
		return Vector4.ZERO
	return Vector4(_peek_at.x, _peek_at.y, _peek_at.z, _peek)


## Commits the prop edit in progress (a placement, a drag-move, a turn or a scale).
func end(brush: BrushTool) -> void:
	if brush.editor != null:
		brush.editor.commit_prop_edit()
	_placing = {}
	_turning = false
	_moving = {}
	_moving_started = false


func cancel(brush: BrushTool) -> void:
	if brush.editor != null and (not _placing.is_empty() or not _moving.is_empty()):
		brush.editor.cancel_prop_edit()
	_placing = {}
	_turning = false
	_moving = {}
	_moving_started = false
	_hover = {}


func leave(_brush: BrushTool) -> void:
	_hover = {}
	_moving = {}
	_moving_started = false
	_glide = {}
	_peek = 0.0


## Scales the hovered prop by `steps` notches (PropRows.stepped_scale); its ring and its pick
## radius follow its new size. Ignored while a drag-move or placement is in progress.
func step(brush: BrushTool, steps: int) -> void:
	var editor := brush.editor
	if editor == null or _hover.is_empty() or not _moving.is_empty() or not _placing.is_empty():
		return
	_hover = editor.scale_prop(_hover, steps)
	var new_scale: float = (_hover.row as PackedFloat32Array)[7]
	var radius := editor.pick_radius(String(_hover.asset_id))
	_hover["radius"] = PropRows.pick_extent(radius, new_scale) * editor.map_scale()
	brush.redraw()


func remove_target(brush: BrushTool) -> void:
	if brush.editor != null and not _hover.is_empty():
		brush.editor.remove_prop(_hover)
		_hover = {}
		brush.redraw()


func draw_cursor(brush: BrushTool, cursor: BrushCursor) -> void:
	var editor := brush.editor
	if not _moving.is_empty():
		var center := editor.prop_position(_moving)
		var r := float(_moving.get("radius", 1.0))
		cursor.draw_flat_ring(center, r, BrushCursor.PLACE_TINT, _dashed(editor, cursor, center))
		return
	if not _hover.is_empty() and _placing.is_empty():
		var center := editor.prop_position(_hover)
		var r := float(_hover.get("radius", 1.0))
		cursor.draw_flat_ring(center, r, BrushCursor.PLACE_TINT, _dashed(editor, cursor, center))
		return
	if not _placing.is_empty():
		var at := editor.prop_position(_placing)
		var dashed := _dashed(editor, cursor, at)
		cursor.draw_flat_ring(at, PLACE_MARKER_M, BrushCursor.PLACE_TINT, dashed)
		return
	var hand := shown(brush)
	# While it glides the ring is one whole ring over the world, in the look of where it left.
	var through_now := through and stub_look == STUB_DASHED and not ring_is_whole(_glide)
	if shows_refused():
		# No floor near, or a light's stand: the refused ring, where the point is.
		cursor.draw_refused_ring(hand, PLACE_MARKER_M, through_now)
		return
	var tint := BrushCursor.PLACE_TINT
	if not rule.is_empty() and editor.footing_drop(rule, brush.hit) > PLACE_DROP_WARN_M:
		tint = BrushCursor.CLEAR_TINT
	cursor.draw_flat_ring(hand, PLACE_MARKER_M, tint, through_now)


## True when the hand's ring is drawn whole over the world, never dashed: while the glide `state`
## is under way (see the header). Pure.
static func ring_is_whole(state: Dictionary) -> bool:
	return is_gliding(state)


## True where a placed piece's ring at world `at` is drawn dashed: STUB_DASHED, on a floor hidden
## behind a stub.
func _dashed(editor: AuthoringEditor, cursor: BrushCursor, at: Vector3) -> bool:
	return stub_look == STUB_DASHED and _hidden(editor, cursor, at)


## True where world point `at` is a floor hidden behind a stub or the ink cap from `cursor`'s camera
## (LightFloor.is_seen_over_cut); false on an open map.
func _hidden(editor: AuthoringEditor, cursor: BrushCursor, at: Vector3) -> bool:
	if _floor == null or cursor.camera == null:
		return false
	var back := cursor.camera.global_basis.z
	var toward := editor.to_map(at + back) - editor.to_map(at)
	return not _floor.is_seen_over_cut(editor.to_map(at), toward)


## Once the pointer has moved MOVE_START_PX from the press over a placed prop, smoothly drags
## the prop across the ground (or room floor on an enclosed map).
func _move_dragging(brush: BrushTool) -> void:
	var editor := brush.editor
	if brush.hit == Vector3.INF or editor == null or editor.prop_move == null or refused:
		return
	if not _moving_started and brush.pointer.distance_to(brush.press_position) < MOVE_START_PX:
		return
	_moving_started = true
	var target := brush.hit if _floor != null else brush.bedded(brush.hit)
	_moving = editor.prop_move.move(_moving, target, brush.hit_normal)
	_hover = _moving


## Once the pointer has moved TURN_START_PX from the press, the prop turns to face it.
func _turn_placing(brush: BrushTool) -> void:
	var editor := brush.editor
	if brush.hit == Vector3.INF or editor == null:
		return
	if not _turning and brush.pointer.distance_to(brush.press_position) < TURN_START_PX:
		return
	_turning = true
	var center := editor.prop_position(_placing)
	var toward := brush.hit - center
	if Vector2(toward.x, toward.z).length() < 0.05:
		return
	_placing = editor.turn_prop(_placing, atan2(-toward.x, -toward.z))


## The floor of `editor`'s plan, rebuilt when the plan changes (each room edit replaces it).
func _floor_of(editor: AuthoringEditor) -> LightFloor:
	var plan := editor.document.rooms as RoomPlan if editor != null else null
	if plan == null:
		_floor = null
	elif _floor == null or _floor.plan != plan:
		_floor = LightFloor.of(editor.document)
	return _floor


func _lay_hints() -> void:
	var next := hint_rows()
	if next == rows:
		return
	rows = next
	UIManager.set_tool_hints(rows)


func _update_hover(brush: BrushTool) -> void:
	var editor := brush.editor
	if editor == null or brush.hit == Vector3.INF:
		_hover = {}
		return
	var found := pick_at(editor, brush.hit)
	if found.get("row") != _hover.get("row"):
		editor.commit_prop_edit()
	_hover = found
