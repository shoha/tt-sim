class_name MapOccluders
extends RefCounted

## Authoritative 2D sight segments, 3D vertical wall quads, 3D horizontal floor/roof slabs, and
## terrain heightfield ridge occlusion extracted from a live map (`BuildingPlan`, `RoomPlan`,
## `MapDocument` walls/structures/caves, plus optional custom occluders).
##
## Used by `VisibilityController` (dynamic Fog of War) and `LosPreviewOverlay` (3D tactical
## Line-of-Sight & Cover checks) through a single shared model.

## Hit kind returned alongside `VisibilityNative.HIT_WALL` / `HIT_SLAB` when terrain blocks 3D LoS.
const HIT_TERRAIN := 3
const DEFAULT_STRUCTURE_HEIGHT_M := 4.5
const TERRAIN_LOS_STEP_M := 0.5
const TERRAIN_LOS_MAX_STEPS := 256
const TERRAIN_LOS_TOL_M := 0.12

var segments_2d := PackedVector2Array()
var wall_quads_3d := PackedFloat32Array()
var slabs_3d: Array = []
## Non-building outdoor 3D occluders (kept apart so a single BuildingView's own FowField can
## merge outdoor walls/structures without duplicating its own building quads/slabs).
var outdoor_wall_quads_3d := PackedFloat32Array()
var outdoor_slabs_3d: Array = []

var _custom_segments_2d := PackedVector2Array()
var _custom_wall_quads_3d := PackedFloat32Array()
var _custom_slabs_3d: Array = []
var _map_doc: MapDocument = null
var _ground_field: GroundHeightField = null


## Clears all extracted and custom occluders.
func clear() -> void:
	segments_2d = PackedVector2Array()
	wall_quads_3d = PackedFloat32Array()
	slabs_3d = []
	outdoor_wall_quads_3d = PackedFloat32Array()
	outdoor_slabs_3d = []
	_custom_segments_2d = PackedVector2Array()
	_custom_wall_quads_3d = PackedFloat32Array()
	_custom_slabs_3d = []
	_map_doc = null
	_ground_field = null


## Replaces custom 2D/3D occluders (e.g. scripted encounter barriers or unit-test walls).
func set_custom(
	segs_2d: PackedVector2Array, quads_3d := PackedFloat32Array(), slabs: Array = []
) -> void:
	_custom_segments_2d = segs_2d.duplicate()
	_custom_wall_quads_3d = quads_3d.duplicate()
	_custom_slabs_3d = slabs.duplicate(true)


## Extracts live 2D/3D occluders from the active map sources and caches them on this instance.
func rebuild(
	map_doc: MapDocument,
	ground_field: GroundHeightField,
	building_views: Array[BuildingView],
	room_view: RoomView
) -> void:
	_map_doc = map_doc
	_ground_field = ground_field
	var segs_2d := _custom_segments_2d.duplicate()
	var quads_3d := _custom_wall_quads_3d.duplicate()
	var slabs: Array = _custom_slabs_3d.duplicate(true)
	var next_quad_id := 1000

	var room_plan := _active_room_plan(map_doc, room_view)
	if room_plan != null:
		next_quad_id = _extract_room(room_plan, room_view, segs_2d, quads_3d, next_quad_id)

	if map_doc != null:
		next_quad_id = _extract_walls(map_doc, segs_2d, quads_3d, next_quad_id)
		next_quad_id = _extract_structures(map_doc, segs_2d, quads_3d, slabs, next_quad_id)
		next_quad_id = _extract_caves(map_doc, quads_3d, slabs, next_quad_id)

	outdoor_wall_quads_3d = quads_3d.duplicate()
	outdoor_slabs_3d = slabs.duplicate(true)

	for bv in building_views:
		if is_instance_valid(bv) and bv.plan != null:
			quads_3d.append_array(bv.plan.wall_quads_3d())
			slabs.append_array(bv.plan.slabs_3d(true))

	segments_2d = segs_2d
	wall_quads_3d = quads_3d
	slabs_3d = slabs


## Exact 3D line-of-sight query from `eye` to `target` against wall quads, floor slabs, and
## terrain heightfield ridges (TTVisibilityNative when loaded, GDScript fallback otherwise).
func test_los_3d(eye: Vector3, target: Vector3) -> Dictionary:
	var res := VisibilityNative.test_los_3d(eye, target, wall_quads_3d, slabs_3d)
	var terrain_hit := _raycast_terrain_heightfield(eye, target)
	if not bool(terrain_hit["visible"]):
		var t_ter := float(terrain_hit["hit_t"])
		if bool(res.get("visible", true)) or t_ter < float(res.get("hit_t", 1.0)):
			return terrain_hit
	return res


## Ground height at world XZ from the active GroundHeightField or MapDocument heights.
func ground_height_at(xz: Vector2) -> float:
	if _ground_field != null and _ground_field.is_valid():
		return _ground_field.world_height_at(xz)
	if _map_doc != null and not _map_doc.heights.is_empty():
		var sample := _map_doc.world_to_sample(xz)
		var sx := _map_doc.samples_x()
		var sz := _map_doc.samples_z()
		var ix := clampi(roundi(sample.x), 0, sx - 1)
		var iz := clampi(roundi(sample.y), 0, sz - 1)
		return _map_doc.heights[iz * sx + ix]
	return 0.0


func _has_terrain_heightfield() -> bool:
	if _ground_field != null and _ground_field.is_valid():
		return true
	return _map_doc != null and not _map_doc.heights.is_empty()


func _raycast_terrain_heightfield(eye: Vector3, target: Vector3) -> Dictionary:
	if not _has_terrain_heightfield():
		return {
			"visible": true,
			"hit_t": 1.0,
			"hit_point": target,
			"hit_kind": VisibilityNative.HIT_NONE,
			"hit_id": -1,
		}
	var horiz := Vector2(target.x - eye.x, target.z - eye.z).length()
	if horiz < 0.25:
		return {
			"visible": true,
			"hit_t": 1.0,
			"hit_point": target,
			"hit_kind": VisibilityNative.HIT_NONE,
			"hit_id": -1,
		}
	var steps := clampi(ceili(horiz / TERRAIN_LOS_STEP_M), 4, TERRAIN_LOS_MAX_STEPS)
	for i in range(1, steps):
		var t := float(i) / float(steps)
		var p := eye.lerp(target, t)
		var gy := ground_height_at(Vector2(p.x, p.z))
		if p.y < gy - TERRAIN_LOS_TOL_M:
			var lo := float(i - 1) / float(steps)
			var hi := t
			for _k in 4:
				var mid := (lo + hi) * 0.5
				var mp := eye.lerp(target, mid)
				if mp.y < ground_height_at(Vector2(mp.x, mp.z)) - TERRAIN_LOS_TOL_M:
					hi = mid
				else:
					lo = mid
			var hit_p := eye.lerp(target, hi)
			hit_p.y = ground_height_at(Vector2(hit_p.x, hit_p.z))
			return {
				"visible": false,
				"hit_t": hi,
				"hit_point": hit_p,
				"hit_kind": HIT_TERRAIN,
				"hit_id": -1,
			}
	return {
		"visible": true,
		"hit_t": 1.0,
		"hit_point": target,
		"hit_kind": VisibilityNative.HIT_NONE,
		"hit_id": -1,
	}


static func _active_room_plan(map_doc: MapDocument, room_view: RoomView) -> RoomPlan:
	if map_doc != null and map_doc.rooms is RoomPlan:
		return map_doc.rooms as RoomPlan
	if is_instance_valid(room_view) and room_view.doc != null and room_view.doc.rooms is RoomPlan:
		return room_view.doc.rooms as RoomPlan
	return null


func _extract_room(
	plan: RoomPlan,
	room_view: RoomView,
	segs_2d: PackedVector2Array,
	quads_3d: PackedFloat32Array,
	next_id: int
) -> int:
	var runs: Array = (
		room_view.runs
		if is_instance_valid(room_view) and not room_view.runs.is_empty()
		else plan.derive().get("runs", [])
	)
	var base_y := plan.base_y
	for run: Dictionary in runs:
		var pts: PackedVector2Array = run.get("points", PackedVector2Array())
		if pts.size() < 2:
			continue
		var closed := bool(run.get("closed", false))
		var wall_h := float(run.get("height", plan.ceiling_m))
		var openings: Array = run.get("openings", [])
		var count := pts.size() if closed else pts.size() - 1
		var dist_acc := 0.0
		for i in count:
			var a := pts[i]
			var b := pts[(i + 1) % pts.size()]
			var seg_len := a.distance_to(b)
			if seg_len < 1e-3:
				continue
			var gaps := _openings_on_segment(openings, dist_acc, seg_len)
			var solid := _subtract_intervals(seg_len, gaps)
			var dir := (b - a) / seg_len
			for iv: Vector2 in solid:
				var p0 := a + dir * iv.x
				var p1 := a + dir * iv.y
				segs_2d.append(p0)
				segs_2d.append(p1)
				_append_quad(quads_3d, p0, p1, base_y, base_y + wall_h, next_id)
				next_id += 1
			for g: Dictionary in gaps:
				var p0 := a + dir * float(g["lo"])
				var p1 := a + dir * float(g["hi"])
				var open_h := float(g["h"])
				if open_h < wall_h - 0.05:
					_append_quad(quads_3d, p0, p1, base_y + open_h, base_y + wall_h, next_id)
					next_id += 1
			dist_acc += seg_len
	return next_id


func _extract_walls(
	doc: MapDocument, segs_2d: PackedVector2Array, quads_3d: PackedFloat32Array, next_id: int
) -> int:
	for wall: Wall in doc.walls:
		if wall.kind == Wall.Kind.FENCE or wall.points.size() < 2:
			continue
		var count := wall.points.size() if wall.closed else wall.points.size() - 1
		var h := (
			DEFAULT_STRUCTURE_HEIGHT_M if wall.kind == Wall.Kind.ROW else maxf(wall.height_m, 0.4)
		)
		var blocks_2d := wall.kind == Wall.Kind.ROW or h > BuildingPlan.PARAPET_MAX_SIGHT_H
		for i in count:
			var a := wall.points[i]
			var b := wall.points[(i + 1) % wall.points.size()]
			if a.distance_squared_to(b) < 1e-4:
				continue
			if blocks_2d:
				segs_2d.append(a)
				segs_2d.append(b)
			var mid := (a + b) * 0.5
			var gy := ground_height_at(mid)
			_append_quad(quads_3d, a, b, gy - 0.5, gy + h, next_id)
			next_id += 1
	return next_id


func _extract_structures(
	doc: MapDocument,
	segs_2d: PackedVector2Array,
	quads_3d: PackedFloat32Array,
	slabs: Array,
	next_id: int
) -> int:
	for st: Structure in doc.structures:
		var fp := st.footprint
		if fp.size() < 3:
			continue
		var sum := Vector2.ZERO
		for p in fp:
			sum += p
		var center := sum / float(fp.size())
		var gy := ground_height_at(center)
		var top_y := gy + DEFAULT_STRUCTURE_HEIGHT_M
		for i in fp.size():
			var a := fp[i]
			var b := fp[(i + 1) % fp.size()]
			if a.distance_squared_to(b) < 1e-4:
				continue
			segs_2d.append(a)
			segs_2d.append(b)
			_append_quad(quads_3d, a, b, gy - 0.5, top_y, next_id)
			next_id += 1
		(
			slabs
			. append(
				{
					"y": top_y,
					"thickness": 0.25,
					"outline": fp,
					"openings": [],
					"id": next_id,
				}
			)
		)
		next_id += 1
	return next_id


func _extract_caves(
	doc: MapDocument, quads_3d: PackedFloat32Array, slabs: Array, next_id: int
) -> int:
	for cave: Dictionary in doc.caves:
		var c: Vector2 = cave.get("center", Vector2.ZERO)
		var w := maxf(float(cave.get("width", 4.0)), 1.0) * 0.5
		var d := maxf(float(cave.get("depth", 4.0)), 1.0) * 0.5
		var yaw := float(cave.get("yaw", 0.0))
		var roof_y := float(cave.get("roof_y", float(cave.get("floor_y", 0.0)) + 3.0))
		var floor_y := float(cave.get("floor_y", 0.0))
		var rx := Vector2(cos(yaw), sin(yaw))
		var rz := Vector2(-sin(yaw), cos(yaw))
		var outline := PackedVector2Array(
			[
				c - rx * w - rz * d,
				c + rx * w - rz * d,
				c + rx * w + rz * d,
				c - rx * w + rz * d,
			]
		)
		(
			slabs
			. append(
				{
					"y": roof_y,
					"thickness": 0.4,
					"outline": outline,
					"openings": [],
					"id": next_id,
				}
			)
		)
		next_id += 1
		for idx: int in [1, 2, 3]:
			var a := outline[idx]
			var b := outline[(idx + 1) % 4]
			_append_quad(quads_3d, a, b, floor_y, roof_y, next_id)
			next_id += 1
	return next_id


static func _append_quad(
	arr: PackedFloat32Array, a: Vector2, b: Vector2, y_min: float, y_max: float, id: int
) -> void:
	arr.append(a.x)
	arr.append(a.y)
	arr.append(b.x)
	arr.append(b.y)
	arr.append(y_min)
	arr.append(y_max)
	arr.append(float(id))


static func _openings_on_segment(
	openings: Array, seg_start: float, seg_len: float
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for o: Dictionary in openings:
		var at := float(o.get("at", -1.0))
		var half_w := float(o.get("width", 1.2)) * 0.5
		var lo := maxf(0.0, at - half_w - seg_start)
		var hi := minf(seg_len, at + half_w - seg_start)
		if hi - lo > 0.05:
			out.append({"lo": lo, "hi": hi, "h": float(o.get("height", RoomPlan.DOOR_HEIGHT_M))})
	return out


static func _subtract_intervals(seg_len: float, gaps: Array[Dictionary]) -> Array[Vector2]:
	var ivs: Array[Vector2] = [Vector2(0.0, seg_len)]
	for g in gaps:
		var glo := float(g["lo"])
		var ghi := float(g["hi"])
		var next: Array[Vector2] = []
		for iv in ivs:
			if ghi <= iv.x + 1e-4 or glo >= iv.y - 1e-4:
				next.append(iv)
				continue
			if glo > iv.x + 0.02:
				next.append(Vector2(iv.x, glo))
			if ghi < iv.y - 0.02:
				next.append(Vector2(ghi, iv.y))
		ivs = next
	return ivs
