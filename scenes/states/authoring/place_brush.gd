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
## pointer's point is the floor seen under the hand, as the Light tool's foot is (LightFloor
## .foot_under): over a wall or the rock it slides to the nearest floor within LightFloor.SLIDE_M,
## so as the hand crosses a wall the ring glides along the wall's inner face instead of jumping up
## to the rock's top; on a floor within LightFloor.INSET_M of a wall it holds that far in
## (LightFloor.clear_of_walls), so a piece never stands inside a wall. With no floor within the
## slide (`refused`) the cursor is a small dot at the hand, a press places nothing and the hint
## row offers no click. The hint row there says what a press
## does (hint_rows); on an open map it keeps the base keys.

## Pointer travel (px) after a press before the drag turns the prop.
const TURN_START_PX := 10.0
const PLACE_MARKER_M := 0.6
## The marker turns red where the prop's base footprint straddles a drop of more than this
## (AuthoringEditor.footing_drop, meters).
const PLACE_DROP_WARN_M := 0.25
## The refused cursor's dot (px), the Light tool's size for the same state.
const REFUSED_DOT_PX := 2.5

## The species rule a click places (AuthoringEditor.species_rule), or {}.
var rule: Dictionary = {}
## True while the pointer is over rock with no floor near, on a map with a floor (see the header):
## nothing is placed.
var refused: bool = false
## The hint row's rows last laid (hint_rows).
var rows: Array = []

## The prop being placed and turned, and the prop under the pointer.
var _placing: Dictionary = {}
var _turning: bool = false
var _hover: Dictionary = {}
## The map's floor, rebuilt when its plan changes; null on an open map.
var _floor: LightFloor = null


func _init() -> void:
	picks = true


func has_target() -> bool:
	return not _hover.is_empty()


## The rows the hint bar shows on a map with a floor for what a press does now, key chips only;
## [] on an open map (the bar keeps its base keys). Pure of the scene.
func hint_rows() -> Array:
	if _floor == null:
		return []
	if not _hover.is_empty() and _placing.is_empty():
		return [
			{"key": "Shift + Scroll", "action": "Resize"},
			{"key": "Del", "action": "Remove"},
		]
	if refused or rule.is_empty():
		return []
	var name := AuthoringPanel.species_label(String(rule.get("key", ""))).to_lower()
	return [
		{"key": "Click", "action": "Place " + name},
		{"key": "Drag", "action": "Turn it"},
	]


func press(brush: BrushTool) -> bool:
	# The hover is from the last frame; the pointer may have jumped since (a press that
	# arrives with its own motion), so look again at the press point.
	_update_hover(brush)
	if _hover.is_empty() and not rule.is_empty() and not refused:
		_placing = brush.editor.place_prop(rule, brush.bedded(brush.hit), brush.hit_normal)
	return false


## The pointer's point: on a map with a floor the floor seen under the hand (LightFloor
## .foot_under; see the header), the ray's point on the rock's top with `refused` set where no floor
## is near; elsewhere the terrain hit.
func hit_surface(
	editor: AuthoringEditor, origin: Vector3, direction: Vector3, ground: Vector3
) -> Vector3:
	refused = false
	var f := _floor_of(editor)
	if f == null:
		return ground
	var o := editor.to_map(origin)
	var d := editor.to_map(origin + direction) - o
	var foot := f.foot_under(o, d)
	if foot.is_empty():
		refused = true
		var t := (f.plan.base_y + f.plan.ceiling_m - o.y) / d.y if absf(d.y) > 1e-5 else -1.0
		return editor.to_world(o + d * t) if t > 0.0 else ground
	if bool(foot["open"]):
		return ground
	# A piece stands clear of the walls, so near a wall the point holds INSET_M in from its face.
	var at: Vector3 = foot["at"]
	var clear := f.clear_of_walls(Vector2(at.x, at.z))
	return editor.to_world(Vector3(clear.x, at.y, clear.y))


## True when the press placed a prop (not over a placed one, a species picked).
func took_press() -> bool:
	return not _placing.is_empty()


func frame(brush: BrushTool) -> void:
	if not _placing.is_empty():
		_turn_placing(brush)
	elif not brush.pressed:
		_update_hover(brush)
	_lay_hints()


## Commits the prop edit in progress (a placement, a turn or a scale).
func end(brush: BrushTool) -> void:
	if brush.editor != null:
		brush.editor.commit_prop_edit()
	_placing = {}
	_turning = false


func cancel(brush: BrushTool) -> void:
	if brush.editor != null and not _placing.is_empty():
		brush.editor.cancel_prop_edit()
	_placing = {}
	_turning = false


func leave(_brush: BrushTool) -> void:
	_hover = {}


## Scales the hovered prop by `steps` notches, within its species' range.
func step(brush: BrushTool, steps: int) -> void:
	var editor := brush.editor
	if editor == null or _hover.is_empty():
		return
	var scale_rule := rule
	var asset_rule := editor.rule_for_asset(String(_hover.asset_id))
	if not asset_rule.is_empty():
		scale_rule = asset_rule
	_hover = editor.scale_prop(_hover, steps, scale_rule)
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
	if not _hover.is_empty() and _placing.is_empty():
		var center := editor.prop_position(_hover)
		cursor.draw_flat_ring(center, float(_hover.get("radius", 1.0)), BrushCursor.PLACE_TINT)
		return
	if not _placing.is_empty():
		var at := editor.prop_position(_placing)
		cursor.draw_flat_ring(at, PLACE_MARKER_M, BrushCursor.PLACE_TINT)
		return
	if refused:
		# Over rock with no floor near: only the small dot at the hand.
		var at_screen := cursor.camera.unproject_position(brush.hit)
		cursor.canvas.draw_circle(at_screen, REFUSED_DOT_PX + 1.0, BrushCursor.SHADOW_COLOR)
		cursor.canvas.draw_circle(at_screen, REFUSED_DOT_PX, BrushCursor.PLACE_TINT)
		return
	var tint := BrushCursor.PLACE_TINT
	if not rule.is_empty() and editor.footing_drop(rule, brush.hit) > PLACE_DROP_WARN_M:
		tint = BrushCursor.CLEAR_TINT
	cursor.draw_flat_ring(brush.hit, PLACE_MARKER_M, tint)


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
	var found := editor.prop_at(brush.hit)
	if found.get("row") != _hover.get("row"):
		editor.commit_prop_edit()
	_hover = found
