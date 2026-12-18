class_name ThinBrush
extends BrushMode

## The Thin / Clear tool's mode (ThinTool): an LMB drag thins what grows; with Ctrl held at
## the press it clears the ground completely (AuthoringEditor.begin_stroke, MaskBrush.THIN or
## CLEAR). The ring is warm white to thin and red to clear, and the canopy over it fades so
## the ground being thinned stays in view.
##
## On a map with a floor (a dungeon's or a cave's rooms) the point is the hand's aim through the
## near wall (LightFloor.aim), as Place's is: the floor under the hand, the ray's own point on a
## cave floor or open ground, and the ray's point on the ink cap over rock with no floor near.
## There the ring is drawn flat at that point: a ring conformed to the collision would climb the
## rock tops and walls around a room and read as a spiked outline across it. On an open map the
## point is the terrain hit and the ring follows the ground, unchanged.

const THIN_TINT := Color(0.98, 0.93, 0.82)
const CLEAR_TEXT := "Clear"
## Points of the outline the flat ring's readout is placed under.
const READOUT_POINTS := 16

## The floor of the editor's plan, or null on a map without one (_floor_of).
var _floor: LightFloor = null


func _init() -> void:
	fades = true


func press(brush: BrushTool) -> bool:
	return brush.editor.begin_stroke(MaskBrush.CLEAR if brush.press_ctrl else MaskBrush.THIN)


## On a map with a floor the hand's aim through the near wall (see the header); elsewhere the
## terrain hit.
func hit_surface(
	editor: AuthoringEditor, origin: Vector3, direction: Vector3, ground: Vector3
) -> Vector3:
	var f := _floor_of(editor)
	if f == null:
		return ground
	var o := editor.to_map(origin)
	var d := editor.to_map(origin + direction) - o
	var aimed := f.aim(o, d)
	if aimed.is_empty():
		var cut := RoomLook.cut_of(f.plan.floor_span()).y
		var t := (cut - o.y) / d.y if absf(d.y) > 1e-5 else -1.0
		return editor.to_world(o + d * t) if t > 0.0 else ground
	if bool(aimed["open"]):
		return ground
	return editor.to_world(aimed["at"] as Vector3)


## Red while clearing: Ctrl held at the press during a stroke, else Ctrl held now.
func cursor_tint(brush: BrushTool) -> Color:
	return BrushCursor.CLEAR_TINT if _clearing(brush) else THIN_TINT


## The red ring says what it does: "Clear" under it while clearing, as Water and Bridge name
## their Ctrl erase.
func cursor_text(brush: BrushTool) -> String:
	return CLEAR_TEXT if _clearing(brush) else ""


## On a map with a floor a flat ring at the point (see the header), else the conformed ring.
func draw_cursor(brush: BrushTool, cursor: BrushCursor) -> void:
	if _floor_of(brush.editor) == null:
		super(brush, cursor)
		return
	var radius := stroke_radius(brush)
	cursor.draw_flat_ring(brush.hit, radius, cursor_tint(brush))
	var text := cursor_text(brush)
	if text == "" or cursor.camera == null:
		return
	var outline := PackedVector2Array()
	for i in READOUT_POINTS:
		var angle := TAU * float(i) / float(READOUT_POINTS)
		var point := brush.hit + Vector3(cos(angle), 0.0, sin(angle)) * radius
		outline.append(cursor.camera.unproject_position(point))
	cursor.draw_readout(text, outline)


func _clearing(brush: BrushTool) -> bool:
	return brush.press_ctrl if brush.stroking else brush.ctrl


## The floor of `editor`'s plan, rebuilt when the plan changes (each room edit replaces it).
func _floor_of(editor: AuthoringEditor) -> LightFloor:
	var plan := editor.document.rooms as RoomPlan if editor != null else null
	if plan == null:
		_floor = null
	elif _floor == null or _floor.plan != plan:
		_floor = LightFloor.of(editor.document)
	return _floor
