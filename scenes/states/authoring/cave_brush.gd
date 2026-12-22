class_name CaveBrush
extends BrushMode

## The Cave tool's mode (CaveTool, the Sculpt hub's Cave tab): places and removes cave mouths and
## snap-fitted overhang collars (`CaveEditor` -> `TerraCore.HOLE` kind 20 + `CaveOverhangCollar`).
##
## Gestures:
##   LMB click / drag   place a cave mouth; dragging into a hillside aims the chamber direction
##   Q / E              rotate cave mouth yaw in 22.5 deg steps (Shift: 90 deg)
##   Shift + wheel / [] adjust cave mouth width (2.0..12.0 m)
##   Ctrl + click over a cave   remove the cave and restore solid ground

signal params_changed

const CAVE_TINT := ThemeColors.OCHRE_LIGHT
const WIDTH_STEP := 0.4
const DRAG_AIM_MIN_M := 0.6

var width: float = 4.6
var depth: float = 6.4
var arch_height: float = 2.9
var yaw: float = 0.0

var _hovered_id: int = -1
var _dragging: bool = false
var _anchor: Vector3 = Vector3.ZERO
var _aim_yaw: float = 0.0


func _init() -> void:
	# Keep picks = false so Shift + scroll sizes cave width over empty ground (BrushTool.decide).
	picks = false
	fades = true


static func stepped_width(from: float, steps: int) -> float:
	return clampf(
		snappedf(from + WIDTH_STEP * steps, 0.1), MapCaveIO.MIN_WIDTH_M, MapCaveIO.MAX_WIDTH_M
	)


func has_target() -> bool:
	return _hovered_id >= 0


func press(brush: BrushTool) -> bool:
	var editor := brush.editor
	if editor == null:
		return false
	if brush.press_ctrl and _hovered_id >= 0:
		editor.caves.remove_cave(_hovered_id)
		_hovered_id = -1
		return false
	var reason := editor.terra.refusal()
	if reason != "":
		brush.refused.emit(reason)
		return false
	_dragging = true
	_anchor = brush.hit
	_aim_yaw = yaw
	return false


func took_press() -> bool:
	return _dragging


func frame(brush: BrushTool) -> void:
	if brush.editor == null or brush.hit == Vector3.INF:
		_hovered_id = -1
		return
	if _dragging:
		var delta := Vector2(brush.hit.x - _anchor.x, brush.hit.z - _anchor.z)
		if delta.length() >= DRAG_AIM_MIN_M:
			# Drag goes from mouth entrance INTO hillside; mouth faces opposite drag (-delta).
			var mouth_dir := -delta.normalized()
			_aim_yaw = atan2(-mouth_dir.x, mouth_dir.y)
		return
	var map_xz := brush.editor.to_map_xz(brush.hit)
	_hovered_id = brush.editor.caves.find_near(map_xz)


func end(brush: BrushTool) -> void:
	if not _dragging:
		return
	_dragging = false
	if brush.editor == null:
		return
	var placed := brush.editor.caves.place_cave(_anchor, _aim_yaw, width, depth, arch_height)
	if placed < 0:
		if brush.editor.caves.last_refusal == CaveEditor.REFUSED_FULL:
			brush.refused.emit("Cave limit reached (%d caves)." % MapCaveIO.MAX_CAVES)
	else:
		yaw = _aim_yaw
		params_changed.emit()


func cancel(_brush: BrushTool) -> void:
	_dragging = false


func leave(_brush: BrushTool) -> void:
	_dragging = false
	_hovered_id = -1


func remove_target(brush: BrushTool) -> void:
	if _hovered_id >= 0 and brush.editor != null:
		brush.editor.caves.remove_cave(_hovered_id)
		_hovered_id = -1
		brush.redraw()


func step(brush: BrushTool, steps: int) -> void:
	width = stepped_width(width, steps)
	params_changed.emit()
	brush.redraw()


func rotates() -> bool:
	return true


func rotate(brush: BrushTool, steps: int) -> void:
	yaw = wrapf(yaw + float(steps) * (PI / 8.0), -PI, PI)
	if _dragging:
		_aim_yaw = yaw
	params_changed.emit()
	brush.redraw()


func stroke_radius(_brush: BrushTool) -> float:
	return width * 0.5


func cursor_tint(brush: BrushTool) -> Color:
	if _hovered_id >= 0 and (brush.ctrl or not _dragging):
		return BrushCursor.CLEAR_TINT
	return CAVE_TINT


func cursor_text(brush: BrushTool) -> String:
	if _hovered_id >= 0 and not _dragging:
		return "Remove cave (Ctrl+click)" if brush.ctrl else "Cave (Ctrl+click to remove)"
	var w_disp := roundi(ScaleUtils.world_to_display(width, brush.unit_cell_m, brush.unit_per_cell))
	var d_disp := roundi(ScaleUtils.world_to_display(depth, brush.unit_cell_m, brush.unit_per_cell))
	return "Cave  %d x %d %s  (Q/E turn)" % [w_disp, d_disp, brush.unit_label]


func draw_cursor(brush: BrushTool, cursor: BrushCursor) -> void:
	if brush.editor != null and brush.hit != Vector3.INF:
		var center_world := _anchor if _dragging else brush.hit
		var active_yaw := _aim_yaw if _dragging else yaw
		var tint := cursor_tint(brush)
		_draw_footprint(cursor, brush.editor, center_world, active_yaw, width, depth, tint)
	cursor.draw_ring(brush, cursor_tint(brush), cursor_text(brush), false)


## Draws the cave chamber footprint box and an entrance-mouth arrow pointing out the front (+Z).
static func _draw_footprint(
	cursor: BrushCursor,
	editor: AuthoringEditor,
	center_world: Vector3,
	active_yaw: float,
	w: float,
	d: float,
	tint: Color
) -> void:
	var ground := LineRibbon.on_ground(cursor.camera, editor)
	var c := Vector2(center_world.x, center_world.z)
	var cy := cos(active_yaw)
	var sy := sin(active_yaw)
	var hw := w * 0.5
	var hd := d * 0.5
	var local_corners: Array[Vector2] = [
		Vector2(-hw, hd),
		Vector2(hw, hd),
		Vector2(hw, -hd),
		Vector2(-hw, -hd),
		Vector2(-hw, hd),
	]
	var pts := PackedVector2Array()
	for lc in local_corners:
		var wp := Vector2(c.x + lc.x * cy - lc.y * sy, c.y + lc.x * sy + lc.y * cy)
		pts.append(ground.call(wp))
	var canvas := cursor.canvas
	var ink := ThemeColors.INK
	ink.a = BrushCursor.INK_ALPHA
	canvas.draw_polyline(pts, ink, 5.0, true)
	canvas.draw_polyline(pts, tint, 2.4, true)

	# Mouth entrance arrow pointing outward along local +Z.
	var p_in := Vector2(c.x - (-hd * 0.2) * sy, c.y + (-hd * 0.2) * cy)
	var p_out := Vector2(c.x - (hd + 1.1) * sy, c.y + (hd + 1.1) * cy)
	var s_in: Vector2 = ground.call(p_in)
	var s_out: Vector2 = ground.call(p_out)
	var arrow := PackedVector2Array([s_in, s_out])
	canvas.draw_polyline(arrow, ink, 5.0, true)
	canvas.draw_polyline(arrow, tint, 2.4, true)
