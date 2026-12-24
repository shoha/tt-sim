class_name BuildingManager
extends Node3D

## Scene host for a map's enterable multi-story `BuildingView` children, synced from
## `MapDocument.buildings` in both Authoring and Play modes.
##
## Coordinates per-building `FloorLightPools` (tight world-space AABB per building so even 512 m
## maps update indoor light pools in < 1 ms), shared `cutaway_floor` preview/play switching,
## merged multi-deck `GridOverlay` deck stacks, camera-driven `RoomCutaway` wall stubs, and
## persistent door open/locked states.

signal buildings_changed
signal cutaway_floor_changed(floor_idx: int)
signal door_state_changed(building_id: int, portal_id: String, is_open: bool, locked: bool)

const NODE_NAME := "BuildingManager"
const LIGHT_POOL_PAD_M := 2.5

## Active visual cutaway floor across all mounted buildings (`0` = 1F, `1` = 2F, ...,
## `max_floor_count()` = Roof/Exterior). Strictly visual: never touches FoW / LoS.
var cutaway_floor: int = 2
var open_sky: bool = true

var _views: Dictionary = {}  # building_id: int -> BuildingView
var _signatures: Dictionary = {}  # building_id: int -> String
var _doc: MapDocument = null
var _environment: LevelEnvironmentManager = null
var _sun_dir := Vector3(0.45, 0.72, 0.52)


func _exit_tree() -> void:
	disconnect_environment()


static func create(doc: MapDocument) -> BuildingManager:
	var mgr := BuildingManager.new()
	mgr.name = NODE_NAME
	mgr._doc = doc
	mgr.sync(doc)
	return mgr


## Returns the BuildingManager child on `root`, or null.
static func of_map(root: Node3D) -> BuildingManager:
	if not is_instance_valid(root):
		return null
	return root.get_node_or_null(NodePath(NODE_NAME)) as BuildingManager


## Returns the BuildingManager child on `root`, creating one when missing.
static func ensure_on(root: Node3D, doc: MapDocument) -> BuildingManager:
	var existing := of_map(root)
	if existing != null:
		return existing
	var mgr := create(doc)
	root.add_child(mgr)
	return mgr


## Reconciles mounted `BuildingView` children against `doc.buildings`.
func sync(doc: MapDocument) -> void:
	_doc = doc
	if doc == null:
		return
	var map_bounds := _map_world_bounds(doc)
	var keep := {}
	var any_changed := false
	for rec: Dictionary in doc.buildings:
		var bid := int(rec["id"])
		keep[bid] = true
		var sig := _record_signature(rec)
		var existing: BuildingView = _views.get(bid)
		if existing != null and is_instance_valid(existing) and _signatures.get(bid) == sig:
			restore_transform(bid, rec)
			_apply_record_door_states(existing, rec)
			continue
		if existing != null and is_instance_valid(existing):
			if existing.get_parent() == self:
				remove_child(existing)
			existing.queue_free()
		var local_plan := BuildingCatalog.plan_for_record(rec)
		if local_plan == null:
			continue
		var world_plan := BuildingCatalog.world_plan_for_record(rec)
		var lp_bounds := world_plan.bounds_2d().grow(LIGHT_POOL_PAD_M)
		var bv := BuildingView.new()
		bv.name = "Building_%d" % bid
		bv.sun_dir = _sun_dir
		bv.fow_enabled = false
		add_child(bv)
		var placement := {
			"id": bid,
			"center": rec["center"],
			"yaw": float(rec.get("yaw", 0.0)),
			"base_y": float(rec.get("base_y", 0.0)),
		}
		bv.setup(local_plan, map_bounds, null, open_sky, false, placement, lp_bounds, false)
		_views[bid] = bv
		_signatures[bid] = sig
		any_changed = true

	for bid: int in _views.keys():
		if not keep.has(bid):
			var stale: BuildingView = _views[bid]
			_views.erase(bid)
			_signatures.erase(bid)
			if is_instance_valid(stale):
				if stale.get_parent() == self:
					remove_child(stale)
				stale.queue_free()
			any_changed = true

	var max_f := max_floor_count()
	if max_f > 0:
		cutaway_floor = clampi(cutaway_floor, 0, max_f)
		for bv: BuildingView in _views.values():
			if is_instance_valid(bv) and bv.plan != null:
				bv.set_view_floor(mini(cutaway_floor, bv.plan.floor_count()))
	if any_changed:
		buildings_changed.emit()


## Returns all live `BuildingView` children mounted by this manager.
func building_views() -> Array[BuildingView]:
	var out: Array[BuildingView] = []
	for bv: BuildingView in _views.values():
		if is_instance_valid(bv):
			out.append(bv)
	return out


## Returns the `BuildingView` for `building_id`, or null.
func view_of(building_id: int) -> BuildingView:
	var bv: BuildingView = _views.get(building_id)
	return bv if is_instance_valid(bv) else null


## Number of mounted enterable buildings.
func building_count() -> int:
	return _views.size()


## Highest story count across mounted buildings (0 when empty).
func max_floor_count() -> int:
	var highest := 0
	for bv: BuildingView in _views.values():
		if is_instance_valid(bv) and bv.plan != null:
			highest = maxi(highest, bv.plan.floor_count())
	return highest


## Highest walkable world Y across all currently visible building floors (for token drag downcasts),
## transformed into world space on scaled/offset maps.
func world_top() -> float:
	var top := -INF
	for bv: BuildingView in _views.values():
		if not is_instance_valid(bv) or bv.plan == null:
			continue
		var max_fi := mini(bv.view_floor, bv.plan.floor_count() - 1)
		for fi in range(max_fi + 1):
			var f := bv.plan.get_floor(fi)
			if not f.is_empty():
				top = maxf(top, float(f.get("floor_y", 0.0)) + 0.5)
	if top == -INF:
		return -INF
	if is_inside_tree():
		return (global_transform * Vector3(0.0, top, 0.0)).y
	return top


## Moves the existing `BuildingView` transform directly during an Authoring drag preview without
## rebuilding meshes, light pools, or FoW SubViewports every frame.
func preview_transform(building_id: int, center_map: Vector2, yaw: float, base_y: float) -> bool:
	var bv := view_of(building_id)
	if bv == null:
		return false
	bv.position = Vector3(center_map.x, base_y, center_map.y)
	bv.rotation = Vector3(0.0, wrapf(yaw, -PI, PI), 0.0)
	return true


## Restores `building_id`'s `BuildingView` transform from `rec` after a canceled drag preview.
func restore_transform(building_id: int, rec: Dictionary) -> void:
	var bv := view_of(building_id)
	if bv == null or rec.is_empty():
		return
	var c: Vector2 = rec.get("center", Vector2.ZERO)
	bv.position = Vector3(c.x, float(rec.get("base_y", 0.0)), c.y)
	bv.rotation = Vector3(0.0, float(rec.get("yaw", 0.0)), 0.0)


## Returns the id of the enterable building whose world footprint holds `map_xz`, or -1.
func find_building_at(map_xz: Vector2) -> int:
	for bid: int in _views:
		var bv: BuildingView = _views[bid]
		if is_instance_valid(bv) and bv.plan != null and bv.plan.is_inside_footprint(map_xz):
			return bid
	return -1


## Sets visual cutaway floor across every mounted building (`0` = 1F, `1` = 2F, ...,
## `max_floor_count()` = Roof/Exterior). Strictly visual: never touches `FowField`.
func set_cutaway_floor(floor_idx: int) -> void:
	var max_f := max_floor_count()
	if max_f <= 0:
		cutaway_floor = 0
		return
	var clamped := clampi(floor_idx, 0, max_f)
	cutaway_floor = clamped
	for bv: BuildingView in _views.values():
		if is_instance_valid(bv) and bv.plan != null:
			bv.set_view_floor(mini(clamped, bv.plan.floor_count()))
	cutaway_floor_changed.emit(cutaway_floor)


## Updates per-floor `RoomCutaway` wall stubs from `cam` on every mounted building.
func apply_camera(cam: Camera3D) -> void:
	if cam == null:
		return
	for bv: BuildingView in _views.values():
		if is_instance_valid(bv):
			bv.apply_camera(cam)


## Updates door `portal_id` on `building_id`, mirrors state into `MapDocument.buildings`, and
## returns CPU timing stats. `locked_arg`: -1 keeps current lock, 0 unlocks, 1 locks.
func set_door_state(
	building_id: int,
	portal_id: String,
	is_open: bool,
	locked_arg: int = -1,
	animate: bool = false,
	recompute_fow: bool = true
) -> Dictionary:
	var bv := view_of(building_id)
	if bv == null or bv.plan == null or bv.plan.get_portal(portal_id).is_empty():
		return {}
	if locked_arg >= 0:
		bv.set_door_locked(portal_id, locked_arg > 0)
	var stats := bv.set_door_open(portal_id, is_open, animate, recompute_fow)
	var locked_now := bv.plan.is_door_locked(portal_id)
	_mirror_door_state_to_doc(building_id, portal_id, is_open, locked_now)
	door_state_changed.emit(building_id, portal_id, is_open, locked_now)
	return stats


## Merges active floor deck heights (`0 .. cutaway_floor`) across all mounted buildings onto
## `grid` (matching `ground`'s sample grid when available, or clearing the deck stack in Roof view).
func sync_grid_decks(grid: GridOverlay, ground: GroundHeightField = null) -> void:
	if grid == null:
		return
	var max_f := max_floor_count()
	if max_f <= 0 or cutaway_floor >= max_f:
		grid.set_deck_stack([] as Array[Image])
		return
	var cols := 0
	var rows := 0
	var origin := Vector2.ZERO
	var step := Vector2(0.25, 0.25)
	if ground != null and ground.is_valid():
		cols = ground.columns
		rows = ground.rows
		origin = ground.origin
		step = ground.step
	else:
		var union_box := _union_building_bounds()
		cols = ceili(union_box.size.x / step.x) + 1
		rows = ceili(union_box.size.y / step.y) + 1
		origin = union_box.position
		var flat := PackedFloat32Array()
		flat.resize(cols * rows)
		flat.fill(0.0)
		grid.set_ground(GroundHeightField.from_samples(self, flat, cols, rows, origin, step))

	var top_layer := mini(cutaway_floor, max_f - 1)
	var layers: Array[Image] = []
	for fi in range(top_layer + 1):
		var merged := PackedFloat32Array()
		merged.resize(cols * rows)
		merged.fill(GroundHeightField.NO_DECK)
		for bv: BuildingView in _views.values():
			if not is_instance_valid(bv) or bv.plan == null or fi >= bv.plan.floor_count():
				continue
			var decks := bv.plan.deck_heights_for_floor(fi, cols, rows, origin, step)
			for idx in mini(merged.size(), decks.size()):
				if decks[idx] > GroundHeightField.NO_DECK * 0.5:
					merged[idx] = decks[idx]
		layers.append(GroundHeightField.deck_image(merged, cols, rows))
	grid.set_deck_stack(layers)


## Subscribes to `LevelEnvironmentManager.painted_look_changed` so sun direction updates window
## daylight shafts automatically.
func connect_environment(env: LevelEnvironmentManager) -> void:
	if env == null:
		disconnect_environment()
		return
	if (
		_environment == env
		and _environment.painted_look_changed.is_connected(_on_painted_look_changed)
	):
		return
	disconnect_environment()
	_environment = env
	_environment.painted_look_changed.connect(_on_painted_look_changed)
	var state := _environment.painted_state()
	if not state.is_empty():
		_on_painted_look_changed(state)


func disconnect_environment() -> void:
	if is_instance_valid(_environment):
		if _environment.painted_look_changed.is_connected(_on_painted_look_changed):
			_environment.painted_look_changed.disconnect(_on_painted_look_changed)
	_environment = null


func _on_painted_look_changed(state: Dictionary) -> void:
	var raw_sun: Variant = state.get("sun_dir")
	if raw_sun is Vector3 and (raw_sun as Vector3).length_squared() > 1e-4:
		_sun_dir = (raw_sun as Vector3).normalized()
		for bv: BuildingView in _views.values():
			if is_instance_valid(bv):
				bv.apply_sun_direction(_sun_dir)


func _mirror_door_state_to_doc(
	building_id: int, portal_id: String, is_open: bool, locked: bool
) -> void:
	if _doc == null:
		return
	var idx := BuildingCatalog.index_of(_doc.buildings, building_id)
	if idx < 0:
		return
	var rec: Dictionary = _doc.buildings[idx]
	var states: Dictionary = rec.get("door_states", {})
	states[portal_id] = {"open": is_open, "locked": locked}
	rec["door_states"] = states


func _apply_record_door_states(bv: BuildingView, rec: Dictionary) -> void:
	var states: Variant = rec.get("door_states", {})
	if not states is Dictionary or bv.plan == null:
		return
	for pid: Variant in states as Dictionary:
		if not pid is String:
			continue
		var st: Variant = (states as Dictionary)[pid]
		if not st is Dictionary:
			continue
		var sd := st as Dictionary
		if sd.has("locked") and sd["locked"] is bool:
			bv.set_door_locked(String(pid), bool(sd["locked"]))
		if sd.has("open") and sd["open"] is bool:
			if bv.plan.is_door_open(String(pid)) != bool(sd["open"]):
				bv.set_door_open(String(pid), bool(sd["open"]), false, false)


func _union_building_bounds() -> Rect2:
	var r := Rect2(-16.0, -16.0, 32.0, 32.0)
	var first := true
	for bv: BuildingView in _views.values():
		if is_instance_valid(bv) and bv.plan != null:
			var b := bv.plan.bounds_2d().grow(4.0)
			r = b if first else r.merge(b)
			first = false
	return r


static func _map_world_bounds(doc: MapDocument) -> Rect2:
	var ext := doc.extent_m()
	if ext.x > 1.0 and ext.y > 1.0:
		return Rect2(-ext * 0.5, ext).grow(1.0)
	return Rect2(-32.0, -32.0, 64.0, 64.0)


static func _record_signature(rec: Dictionary) -> String:
	var c: Vector2 = rec.get("center", Vector2.ZERO)
	var has_plan := rec.has("plan")
	var plan_hash := hash(rec["plan"]) if has_plan else 0
	return (
		"%d|%s|%s|%.3f|%.3f|%.4f|%.3f|%d"
		% [
			int(rec.get("id", 0)),
			String(rec.get("blueprint", "")),
			String(rec.get("name", "")),
			c.x,
			c.y,
			float(rec.get("yaw", 0.0)),
			float(rec.get("base_y", 0.0)),
			plan_hash,
		]
	)
