class_name BuildingEditor
extends RefCounted

## AuthoringEditor's enterable multi-story building edits (`AuthoringEditor.buildings`): placing,
## moving, rotating, deleting, converting exterior `Structure` footprints to enterable interiors,
## and live-previewing `1F / 2F / Roof` cutaway on outdoor maps.
##
## Every mutation replaces `MapDocument.buildings` whole (never mutating arrays in place) and
## records a reversible `AuthoringHistory` entry with byte weight.

const REFUSED_FULL := &"full"
const REFUSED_UNKNOWN := &"unknown"
const REFUSED_MISSING := &"missing"
const REFUSED_INVALID := &"invalid"

var last_refusal: StringName = &""
var last_problem: String = ""

var _owner: WeakRef = null
var _previewed: Dictionary = {}  # building_id: int -> original record Dictionary


static func create(editor: AuthoringEditor) -> BuildingEditor:
	var buildings := BuildingEditor.new()
	buildings._owner = weakref(editor)
	return buildings


func _editor() -> AuthoringEditor:
	return _owner.get_ref() as AuthoringEditor if _owner != null else null


## Deep copy of all enterable building records in the document.
func records() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for rec in _editor().document.buildings:
		out.append(rec.duplicate(true))
	return out


## Copy of building record `building_id`, or `{}`.
func record(building_id: int) -> Dictionary:
	var list := _editor().document.buildings
	var idx := BuildingCatalog.index_of(list, building_id)
	return list[idx].duplicate(true) if idx >= 0 else {}


## Returns the id of the enterable building whose world footprint contains `world_point`, or -1.
func find_at(world_point: Vector3) -> int:
	var e := _editor()
	if e == null or world_point == Vector3.INF:
		return -1
	var map_xz := e.to_map_xz(world_point)
	var mgr := BuildingManager.of_map(e.map_root)
	if mgr != null:
		var found := mgr.find_building_at(map_xz)
		if found >= 0:
			return found
	for rec: Dictionary in e.document.buildings:
		var wp := BuildingCatalog.world_plan_for_record(rec)
		if wp != null and wp.is_inside_footprint(map_xz):
			return int(rec["id"])
	return -1


## Stamps an enterable multi-story building at `center_world` turned by `yaw` radians as one
## undoable `AuthoringHistory` entry. Returns the new building id, or -1 on refusal.
func place_building(
	blueprint_id: String,
	center_world: Vector3,
	yaw: float = 0.0,
	custom_plan: BuildingPlan = null,
	name_label: String = ""
) -> int:
	last_refusal = &""
	last_problem = ""
	var e := _editor()
	if e == null or not e.can_paint():
		return _refuse_int(REFUSED_INVALID)
	if custom_plan == null and not BuildingCatalog.has_blueprint(blueprint_id):
		return _refuse_int(REFUSED_UNKNOWN)
	var list := records()
	var bid := BuildingCatalog.free_id(list)
	if bid < 0 or list.size() >= BuildingCatalog.MAX_BUILDINGS:
		return _refuse_int(REFUSED_FULL)
	var center_map := e.to_map_xz(center_world)
	var base_y := _ground_map_y(e.document, center_map)
	var rec := BuildingCatalog.record(
		bid, blueprint_id, center_map, yaw, base_y, name_label, custom_plan
	)
	var next_list := list.duplicate(true)
	next_list.append(rec)
	var check: Variant = BuildingCatalog.list_from(
		BuildingCatalog.list_json(next_list), e.document.extent_m()
	)
	if check is String:
		last_problem = String(check)
		return _refuse_int(REFUSED_INVALID)
	_commit_list("Place " + String(rec["name"]), next_list)
	return bid


## Live-previews moving/turning building `building_id` during a drag by updating its existing
## `BuildingView`'s transform directly (zero per-frame mesh, light-pool, or FoW rebuilds).
func preview_building(building_id: int, center_map: Vector2, yaw: float) -> bool:
	var e := _editor()
	if e == null:
		return false
	var idx := BuildingCatalog.index_of(e.document.buildings, building_id)
	if idx < 0:
		return false
	var half := e.document.extent_m() * 0.5 + Vector2(2.0, 2.0)
	if (
		not is_finite(center_map.x)
		or not is_finite(center_map.y)
		or absf(center_map.x) > half.x
		or absf(center_map.y) > half.y
	):
		return false
	if not _previewed.has(building_id):
		_previewed[building_id] = e.document.buildings[idx].duplicate(true)
	var base_y := _ground_map_y(e.document, center_map)
	var mgr := BuildingManager.of_map(e.map_root)
	if mgr != null:
		return mgr.preview_transform(building_id, center_map, yaw, base_y)
	return true


## Reverts an uncommitted drag preview for `building_id` back to its pre-drag transform.
func end_preview(building_id: int) -> void:
	if not _previewed.has(building_id):
		return
	var orig: Dictionary = _previewed[building_id]
	_previewed.erase(building_id)
	var e := _editor()
	if e == null:
		return
	var mgr := BuildingManager.of_map(e.map_root)
	if mgr != null:
		mgr.restore_transform(building_id, orig)


## Moves building `building_id` to `new_center_world` (re-sampling terrain height) as one
## undoable `AuthoringHistory` entry.
func move_building(building_id: int, new_center_world: Vector3) -> bool:
	last_refusal = &""
	last_problem = ""
	var e := _editor()
	if e == null:
		return _refuse(REFUSED_INVALID)
	var list := records()
	var idx := BuildingCatalog.index_of(list, building_id)
	if idx < 0:
		_previewed.erase(building_id)
		return _refuse(REFUSED_MISSING)
	var before_list := list.duplicate(true)
	if _previewed.has(building_id):
		before_list[idx] = (_previewed[building_id] as Dictionary).duplicate(true)
		_previewed.erase(building_id)
	var center_map := e.to_map_xz(new_center_world)
	var updated: Dictionary = list[idx].duplicate(true)
	updated["center"] = center_map
	updated["base_y"] = _ground_map_y(e.document, center_map)
	list[idx] = updated
	var check: Variant = BuildingCatalog.list_from(
		BuildingCatalog.list_json(list), e.document.extent_m()
	)
	if check is String:
		last_problem = String(check)
		var mgr := BuildingManager.of_map(e.map_root)
		if mgr != null:
			mgr.restore_transform(building_id, before_list[idx])
		apply_list(BuildingCatalog.list_json(before_list))
		return _refuse(REFUSED_INVALID)
	_commit_list("Move " + String(updated["name"]), list, before_list)
	return true


## Rotates building `building_id` by `delta_yaw` radians as one undoable `AuthoringHistory` entry.
func rotate_building(building_id: int, delta_yaw: float) -> bool:
	last_refusal = &""
	last_problem = ""
	var e := _editor()
	if e == null:
		return _refuse(REFUSED_INVALID)
	var list := records()
	var idx := BuildingCatalog.index_of(list, building_id)
	if idx < 0:
		return _refuse(REFUSED_MISSING)
	var updated: Dictionary = list[idx].duplicate(true)
	updated["yaw"] = wrapf(float(updated.get("yaw", 0.0)) + delta_yaw, -PI, PI)
	list[idx] = updated
	_commit_list("Turn " + String(updated["name"]), list)
	return true


## Removes enterable building `building_id` as one undoable `AuthoringHistory` entry.
func remove_building(building_id: int) -> bool:
	last_refusal = &""
	last_problem = ""
	var e := _editor()
	if e == null:
		return _refuse(REFUSED_INVALID)
	_previewed.erase(building_id)
	var list := records()
	var idx := BuildingCatalog.index_of(list, building_id)
	if idx < 0:
		return _refuse(REFUSED_MISSING)
	var removed_name := String(list[idx].get("name", "Building"))
	list.remove_at(idx)
	_commit_list("Remove " + removed_name, list)
	return true


## Converts exterior `Structure` `structure_id` into an enterable multi-story `BuildingPlan`
## inside a single undoable `AuthoringHistory` group (removes the exterior shell and mounts the
## enterable interior at the exact same footprint center & orientation). Returns new building id
## or -1 on refusal.
func convert_structure_to_enterable(structure_id: int, stories: int = 2) -> int:
	last_refusal = &""
	last_problem = ""
	var e := _editor()
	if e == null or not e.can_paint():
		return _refuse_int(REFUSED_INVALID)
	var st := e.document.structure(structure_id)
	if st == null:
		return _refuse_int(REFUSED_MISSING)
	if e.document.buildings.size() >= BuildingCatalog.MAX_BUILDINGS:
		return _refuse_int(REFUSED_FULL)
	var label := String(st.recipe.get_slice(":", 1)).replace("_", " ").capitalize()
	if label.is_empty():
		label = "Enterable Building"
	var conv := BuildingCatalog.from_footprint(st.footprint, stories, label)
	if conv.is_empty():
		return _refuse_int(REFUSED_INVALID)
	var center_map: Vector2 = conv["center"]
	var yaw := float(conv["yaw"])
	var custom_plan: BuildingPlan = conv["plan"]
	var base_y := _ground_map_y(e.document, center_map)
	var center_world := e.to_world(Vector3(center_map.x, base_y, center_map.y))

	e.history.begin_group()
	var new_id := place_building(
		BuildingCatalog.BLUEPRINT_CUSTOM, center_world, yaw, custom_plan, label
	)
	if new_id < 0:
		e.history.end_group("Make building enterable")
		return -1
	e.structures.remove(structure_id)
	e.history.end_group("Make building enterable")
	return new_id


## Sets the live Authoring cutaway preview floor (`0` = 1F, `1` = 2F, `2` = Roof) on the map's
## `BuildingManager` (and updates `grid` decks when supplied).
func set_preview_floor(
	floor_idx: int, grid: GridOverlay = null, ground: GroundHeightField = null
) -> void:
	var e := _editor()
	if e == null or not is_instance_valid(e.map_root):
		return
	var mgr := BuildingManager.of_map(e.map_root)
	if mgr == null:
		return
	mgr.set_cutaway_floor(floor_idx)
	if grid != null:
		mgr.sync_grid_decks(grid, ground)


## Replaces `doc.buildings` from validated `json` (`BuildingCatalog.list_json`) and syncs views.
func apply_list(json: Dictionary) -> void:
	var e := _editor()
	if e == null:
		return
	var doc := e.document
	var read: Variant = BuildingCatalog.list_from(json, doc.extent_m())
	if read is Array:
		doc.buildings = read
		sync_view()
	else:
		push_warning("BuildingEditor: refused building list: %s" % read)


## Syncs `BuildingManager` on `map_root` with `doc.buildings`.
func sync_view() -> void:
	var e := _editor()
	if e == null or not is_instance_valid(e.map_root):
		return
	var mgr := BuildingManager.of_map(e.map_root)
	if mgr == null:
		if e.document.buildings.is_empty():
			return
		mgr = BuildingManager.ensure_on(e.map_root, e.document)
	else:
		mgr.sync(e.document)


func _commit_list(
	label: String, after_list: Array[Dictionary], before_override: Array[Dictionary] = []
) -> void:
	var e := _editor()
	e.commit_prop_edit()
	if e.is_stroking():
		e.end_stroke()
	var before_json := BuildingCatalog.list_json(
		before_override if not before_override.is_empty() else e.document.buildings
	)
	var after_json := BuildingCatalog.list_json(after_list)
	apply_list(after_json)
	(
		e
		. history
		. record(
			{
				"label": label,
				"undo": apply_list.bind(before_json),
				"redo": apply_list.bind(after_json),
				"bytes": var_to_bytes(before_json).size() + var_to_bytes(after_json).size(),
			}
		)
	)
	e.edited.emit()


static func _ground_map_y(doc: MapDocument, map_xz: Vector2) -> float:
	if doc.heights.size() != doc.sample_count():
		return 0.0
	var at := doc.world_to_sample(map_xz)
	return ScatterGenerator.triangle_height(doc.heights, doc.samples_x(), doc.samples_z(), at)


func _refuse(why: StringName) -> bool:
	last_refusal = why
	return false


func _refuse_int(why: StringName) -> int:
	last_refusal = why
	return -1
