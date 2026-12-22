class_name CaveEditor
extends RefCounted

## AuthoringEditor's edits of the map's cave mouths & overhang collars (`AuthoringEditor.caves`):
## placing, moving, removing, and live-resnapping `CaveOverhangCollar` nodes paired 1:1 with
## `TerraCore.HOLE` (kind 20) terrain hole cutouts in `TerraDoc`.
##
## Each place/remove/move groups BOTH the `TerraCore.HOLE` terrain gesture AND the
## `MapDocument.caves` list change into one `AuthoringHistory` group so a single Undo/Redo restores
## both the terrain hole mask and the overhang collar mesh identically.

const REFUSED_NO_CORE := &"no_core"
const REFUSED_FULL := &"full"
const REFUSED_MISSING := &"missing"
const REFUSED_INVALID := &"invalid"

var last_refusal: StringName = &""
var last_problem: String = ""
var _owner: WeakRef = null


static func create(editor: AuthoringEditor) -> CaveEditor:
	var caves := CaveEditor.new()
	caves._owner = weakref(editor)
	return caves


func _editor() -> AuthoringEditor:
	return _owner.get_ref() as AuthoringEditor if _owner != null else null


## Deep copy of the document's cave records.
func records() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in _editor().document.caves:
		out.append(c.duplicate(true))
	return out


## Copy of cave record `id`, or {}.
func record(id: int) -> Dictionary:
	var list := _editor().document.caves
	var i := MapCaveIO.index_of(list, id)
	return list[i].duplicate(true) if i >= 0 else {}


## Returns the id of the cave whose footprint holds `map_xz` (nearest center wins), or -1.
func find_near(map_xz: Vector2) -> int:
	var best_id := -1
	var best_d2 := INF
	for c: Dictionary in _editor().document.caves:
		var center: Vector2 = c["center"]
		var reach := maxf(float(c["width"]), float(c["depth"])) * 0.55
		var d2 := center.distance_squared_to(map_xz)
		if d2 <= reach * reach and d2 < best_d2:
			best_d2 = d2
			best_id = int(c["id"])
	return best_id


## Places a cave mouth & overhang collar centered at `center_world` facing `yaw` (radians; 0 = +Z)
## and cuts its paired `TerraCore.HOLE` (kind 20) polygon in one undoable history group.
## Returns the new cave id, or -1 on refusal.
func place_cave(
	center_world: Vector3,
	yaw: float = 0.0,
	width: float = 4.6,
	depth: float = 6.4,
	arch_height: float = 2.9,
	floor_y_world: float = NAN,
	roof_y_world: float = NAN
) -> int:
	last_refusal = &""
	last_problem = ""
	var e := _editor()
	if e == null or not e.can_sculpt() or not e.terra.active():
		_refuse(REFUSED_NO_CORE)
		return -1
	var list := records()
	var id := MapCaveIO.free_id(list)
	if id < 0 or list.size() >= MapCaveIO.MAX_CAVES:
		_refuse(REFUSED_FULL)
		return -1

	var scale := e.map_scale()
	var center_map := e.to_map_xz(center_world)
	var w_map := clampf(width / scale, MapCaveIO.MIN_WIDTH_M, MapCaveIO.MAX_WIDTH_M)
	var d_map := clampf(depth / scale, MapCaveIO.MIN_DEPTH_M, MapCaveIO.MAX_DEPTH_M)
	var arch_map := clampf(arch_height / scale, MapCaveIO.MIN_ARCH_M, MapCaveIO.MAX_ARCH_M)

	# Auto-sample floor_y at the cave mouth entrance (+local Z) and roof_y over the uphill back.
	var fwd := Vector2(-sin(yaw), cos(yaw))
	var mouth_xz := center_map + fwd * (d_map * 0.55)
	var back_xz := center_map - fwd * (d_map * 0.35)
	var floor_map := (
		e.to_map(Vector3(0.0, floor_y_world, 0.0)).y
		if is_finite(floor_y_world)
		else _ground_map_y(e.document, mouth_xz)
	)
	var sampled_back := _ground_map_y(e.document, back_xz)
	var roof_map := (
		e.to_map(Vector3(0.0, roof_y_world, 0.0)).y
		if is_finite(roof_y_world)
		else maxf(sampled_back, floor_map + arch_map + 0.65)
	)

	var provisional := MapCaveIO.record(
		id, 0, center_map, yaw, w_map, d_map, floor_map, arch_map, roof_map
	)
	var test_list := list.duplicate(true)
	test_list.append(provisional)
	var check: Variant = MapCaveIO.list_from(MapCaveIO.list_json(test_list), e.document.extent_m())
	if check is String:
		last_problem = check
		_refuse(REFUSED_INVALID)
		return -1

	e.commit_prop_edit()
	if e.is_stroking():
		e.end_stroke()

	var hole_poly := CaveOverhangCollar.hole_polygon(MapCaveIO.collar_spec(provisional))
	var before := MapCaveIO.list_json(e.document.caves)

	e.history.begin_group()
	e.terra.begin_gesture()
	var hole_id := e.terra.edit(
		{"op": "add", "kind": TerraCore.HOLE, "data": hole_poly, "flags": 0}
	)
	if hole_id < 0:
		e.terra.abandon_gesture()
		e.history.end_group("Place cave")
		_refuse(REFUSED_INVALID)
		return -1
	e.terra.end_gesture("Cut cave hole", {}, true)

	provisional["hole_id"] = hole_id
	list.append(provisional)
	var after := MapCaveIO.list_json(list)
	apply_list(after)
	(
		e
		. history
		. record(
			{
				"label": "Place cave collar",
				"undo": apply_list.bind(before),
				"redo": apply_list.bind(after),
				"bytes": var_to_bytes(before).size() + var_to_bytes(after).size(),
			}
		)
	)
	e.history.end_group("Place cave")
	e.edited.emit()
	return id


## Removes cave `cave_id` and its paired `TerraCore.HOLE` primitive in one undoable history group.
func remove_cave(cave_id: int) -> bool:
	last_refusal = &""
	last_problem = ""
	var e := _editor()
	if e == null:
		return false
	var list := records()
	var idx := MapCaveIO.index_of(list, cave_id)
	if idx < 0:
		return _refuse(REFUSED_MISSING)
	var hole_id := int(list[idx].get("hole_id", 0))
	list.remove_at(idx)

	e.commit_prop_edit()
	if e.is_stroking():
		e.end_stroke()

	var before := MapCaveIO.list_json(e.document.caves)
	var after := MapCaveIO.list_json(list)
	e.history.begin_group()
	if hole_id > 0 and e.terra.active():
		var terra_doc := e.terra.session().terra
		if terra_doc != null and not terra_doc.find(hole_id).is_empty():
			e.terra.begin_gesture()
			e.terra.edit({"op": "remove", "id": hole_id})
			e.terra.end_gesture("Restore cave hole", {}, true)
	apply_list(after)
	(
		e
		. history
		. record(
			{
				"label": "Remove cave collar",
				"undo": apply_list.bind(before),
				"redo": apply_list.bind(after),
				"bytes": var_to_bytes(before).size() + var_to_bytes(after).size(),
			}
		)
	)
	e.history.end_group("Remove cave")
	e.edited.emit()
	return true


## Replaces `doc.caves` from `json` (`MapCaveIO.list_json`) and syncs `CaveView` on `map_root`.
func apply_list(json: Dictionary) -> void:
	var e := _editor()
	if e == null:
		return
	var doc := e.document
	var read: Variant = MapCaveIO.list_from(json, doc.extent_m())
	if read is Array:
		doc.caves = read
		sync_view(true)
	else:
		push_warning("CaveEditor: refused cave list: %s" % read)


## Syncs `CaveView` children on `map_root` with `doc.caves`.
func sync_view(rebuild_collision: bool = true) -> void:
	var e := _editor()
	if e == null or not is_instance_valid(e.map_root):
		return
	var view := CaveView.of_map(e.map_root)
	if view == null:
		if e.document.caves.is_empty():
			return
		view = CaveView.ensure_on(e.map_root, e.document)
	else:
		view.sync(e.document, rebuild_collision)


## Resnaps all cave collars on `map_root` to `doc`'s heights (`rebuild_collision = false` for
## mid-sculpt visual updates).
func resnap(rebuild_collision: bool = false) -> int:
	var e := _editor()
	if e == null or not is_instance_valid(e.map_root) or e.document.caves.is_empty():
		return 0
	var view := CaveView.of_map(e.map_root)
	if view == null:
		return 0
	return view.resnap_all(e.document, rebuild_collision)


## Resnaps cave collars intersecting `sample_rect`. When `live_heights` is supplied mid-stroke,
## temporarily binds it onto `doc.heights` without copying so `collar.resnap(doc, false)` reads
## the live sculpted terrain directly.
func resnap_region(
	sample_rect: Rect2i,
	rebuild_collision: bool = false,
	live_heights: PackedFloat32Array = PackedFloat32Array()
) -> int:
	var e := _editor()
	if (
		e == null
		or not is_instance_valid(e.map_root)
		or e.document.caves.is_empty()
		or not sample_rect.has_area()
	):
		return 0
	var view := CaveView.of_map(e.map_root)
	if view == null:
		return 0
	var doc := e.document
	var world_rect := MaskBrush.sample_rect_to_world(doc, sample_rect).grow(1.0)
	if not live_heights.is_empty() and live_heights.size() == doc.heights.size():
		var saved := doc.heights
		doc.heights = live_heights
		var count := view.resnap_intersecting(doc, world_rect, rebuild_collision)
		doc.heights = saved
		return count
	return view.resnap_intersecting(doc, world_rect, rebuild_collision)


static func _ground_map_y(doc: MapDocument, map_xz: Vector2) -> float:
	if doc.heights.size() != doc.sample_count():
		return 0.0
	var at := doc.world_to_sample(map_xz)
	return ScatterGenerator.triangle_height(doc.heights, doc.samples_x(), doc.samples_z(), at)


func _refuse(why: StringName) -> bool:
	last_refusal = why
	return false
