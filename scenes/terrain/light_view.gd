class_name LightView
extends Node3D

## Shows a map's placed light sources (docs/systems/lights.md): each MapDocument.lights record set
## into the shared pool field (LightPoolField) under a `doc:` id, and its stand-in mark
## (LightMarks) standing on the ground or floor under it. One per map root, in authoring and in
## play (MapSourceLoader.add_light_view); its node frame is the map's, so a mark's position is the
## record's map point.
##
## Following. Every edit, undo, redo, a peer's live edit and a load put a new list in the document
## (LightEditor replaces it whole), so the view rebuilds when `doc.lights` is another array than
## the one it showed. The field re-rasters only the sources whose records changed (set_lights).
## Leaving the tree takes the `doc:` sources out of the field, so a closed map leaves no pool.
##
## Held gestures. LightBrush moves or sizes a light, or carries a new one, before anything is
## written: preview() sets that one source in the field and moves its mark, and end_preview()
## puts the document's lights back, so a held drag costs one source's raster per step and the
## document is written once, at the release.
##
## Walls. A torch within WALL_FACE_M of a drawn room's wall face is set on it: its mark is a
## bracket out of the face (nearest_wall(), the room view's wall runs).

const NODE_NAME := "LightView"
## The field's id prefix for the document's lights.
const PREFIX := "doc:"
## The id a light being placed holds in the field until it is written.
const NEW_ID := "doc:new"
## A torch whose point lies within this of a wall's face stands on the wall (m).
const WALL_FACE_M := 0.15
## How many frames a mark waits for the ground's collision under it before it stands at 0.
const GROUND_TRIES := 120

## The map document followed.
var doc: MapDocument = null
## The marks shown, by record id (NEW_ID's under -1).
var marks: Dictionary = {}
## True in map building (LightEditor.create sets it): daylight's foot glyph shows (LightMarks).
var authoring := false:
	set(value):
		if value == authoring:
			return
		authoring = value
		if is_inside_tree():
			rebuild()

var _shown: Array[Dictionary] = []
var _pending := 0
var _previewing := false


## A view following `document`.
static func create(document: MapDocument) -> LightView:
	var view := LightView.new()
	view.name = NODE_NAME
	view.doc = document
	return view


func _ready() -> void:
	rebuild()


func _exit_tree() -> void:
	LightPoolField.shared().set_lights(PREFIX, {})


func _process(_delta: float) -> void:
	if doc != null and not is_same(doc.lights, _shown) and not _previewing:
		rebuild()
	elif _pending > 0:
		_pending -= 1
		_stand_all()


## Sets the document's lights into the field and rebuilds every mark.
func rebuild() -> void:
	_shown = doc.lights if doc != null else _shown
	var records := {}
	for l in _shown:
		records[PREFIX + str(l["id"])] = MapLightIO.pool_of(l)
	LightPoolField.shared().set_lights(PREFIX, records)
	for id: int in marks.keys():
		(marks[id] as Node3D).queue_free()
	marks.clear()
	for l in _shown:
		_mark(int(l["id"]), l)
	_pending = GROUND_TRIES
	_stand_all()


## Shows `record` (MapLightIO's form) for light `id` (-1: a light being placed) without writing
## the document: its source in the field and its mark moved (see the header).
func preview(id: int, record: Dictionary) -> void:
	_previewing = true
	var key := NEW_ID if id < 0 else PREFIX + str(id)
	LightPoolField.shared().set_light(key, MapLightIO.pool_of(record))
	var old: Node3D = marks.get(id)
	if old != null:
		# Rebuilt each step (a few meshes): a torch carried onto or off a wall changes its shape.
		old.queue_free()
	_mark(id, record)
	_stand(marks[id])


## Hides light `id`'s mark and source until end_preview() (a light being deleted, or carried).
func hide_light(id: int) -> void:
	_previewing = true
	LightPoolField.shared().remove_light(PREFIX + str(id))
	if marks.has(id):
		(marks[id] as Node3D).visible = false


## Ends a preview: the document's lights shown again, and a placed light's preview gone.
func end_preview() -> void:
	_previewing = false
	LightPoolField.shared().remove_light(NEW_ID)
	rebuild()


## The world point where light `id`'s mark holds its light (its pick point), or Vector3.INF.
func light_point(id: int) -> Vector3:
	var mark: Node3D = marks.get(id)
	if mark == null or not mark.is_inside_tree():
		return Vector3.INF
	return mark.global_transform * Vector3(0, float(mark.get_meta(&"pick_y", 0.4)), 0)


## The world point of the ground under light `id`'s mark, or Vector3.INF.
func ground_point(id: int) -> Vector3:
	var mark: Node3D = marks.get(id)
	return mark.global_position if mark != null and mark.is_inside_tree() else Vector3.INF


## The wall nearest map point `at` among `runs` (RoomView.runs: {"points", "closed", "wall"}):
## {"point": the nearest point of its centre line, "normal": the unit direction from the wall
## toward `at`, "face": the distance from `at` to the wall's face on that side (negative inside the
## wall), "half": its half thickness}, or {} with no wall. Pure.
static func nearest_wall(runs: Array, at: Vector2) -> Dictionary:
	var best := {}
	var best_d := INF
	for run: Dictionary in runs:
		var pts: PackedVector2Array = run["points"]
		var n := pts.size()
		var segs := n if bool(run.get("closed", false)) else n - 1
		var half := float(RoomPlan.THICKNESS.get(run.get("wall", "masonry"), 0.6)) * 0.5
		for i in segs:
			var a := pts[i]
			var b := pts[(i + 1) % n]
			var p := Geometry2D.get_closest_point_to_segment(at, a, b)
			var d := p.distance_to(at)
			if d < best_d:
				best_d = d
				var normal := (at - p).normalized() if d > 1e-4 else (b - a).orthogonal().normalized()
				best = {"point": p, "normal": normal, "face": d - half, "half": half}
	return best


## The wall runs of the map's drawn rooms (the room view's), or [].
func wall_runs() -> Array:
	var rooms := get_parent().get_node_or_null(NodePath(RoomView.NODE_NAME)) as RoomView
	return rooms.runs if rooms != null else []


func _mark(id: int, l: Dictionary) -> void:
	var facing := Vector2.ZERO
	if String(l["kind"]) == "torch":
		var wall := nearest_wall(wall_runs(), l["at"])
		if not wall.is_empty() and float(wall["face"]) <= WALL_FACE_M:
			facing = wall["normal"]
	var mark := LightMarks.build(String(l["kind"]), float(l["height"]), facing, authoring)
	mark.set_meta(&"record", l)
	mark.set_meta(&"kind", String(l["kind"]))
	add_child(mark)
	marks[id] = mark


func _stand_all() -> void:
	for mark: Node3D in marks.values():
		_stand(mark)


## Stands `mark` on the ground or floor under its record's point: the floor's base inside a drawn
## room (the node frame is the map's, as the room view's floor), else the first terrain hit cast
## down. A miss (the collision not built yet) keeps the record's map height 0 and is tried again on
## later frames.
func _stand(mark: Node3D) -> void:
	var r: Dictionary = mark.get_meta(&"record")
	var at: Vector2 = r["at"]
	var plan := doc.rooms as RoomPlan if doc != null else null
	if plan != null and plan.is_inside(at):
		mark.position = Vector3(at.x, plan.base_y, at.y)
		return
	mark.position = Vector3(at.x, mark.position.y, at.y)
	if not is_inside_tree():
		return
	var space := get_world_3d().direct_space_state
	var hit := DragPlaceController.raycast_terrain_down(space, global_transform * mark.position)
	if hit != Vector3.INF:
		mark.position.y = (global_transform.affine_inverse() * hit).y
