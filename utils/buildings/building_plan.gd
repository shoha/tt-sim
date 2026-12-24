class_name BuildingPlan
extends RefCounted

## Circulation-first multi-story enterable building plan (unifying Structure exteriors with
## RoomPlan cutaway interiors, portals, slab openings, per-floor lights, and LoS/FoW occluders).
##
## Floors are ordered by `floor_index` (0 = ground, 1 = upper story, ...). Each floor holds its
## own rooms, wall runs, floor slab outline, `slab_openings[]` (balcony atriums, stairwells),
## and indoor light fixtures. `portals[]` hold toggleable doors, exterior/interior windows,
## archways, and stairs that drive both rendering and authoritative 2D/3D visibility geometry.
## Pure data model: no scene tree dependency.

const DEFAULT_SLAB_THICKNESS := 0.22
const PARAPET_MAX_SIGHT_H := 1.15
const WINDOW_SHAFT_OFFSET_M := 1.15
const WINDOW_SHAFT_RADIUS_M := 3.6
const WINDOW_SHAFT_STRENGTH := 0.82
## Portal kinds recognized by derivation helpers.
const PORTAL_DOOR := "door"
const PORTAL_WINDOW := "window"
const PORTAL_ARCHWAY := "archway"
const PORTAL_STAIR := "stair"

var name := ""
var footprint := PackedVector2Array()
var roof := {
	"base_y": 6.2,
	"ridge_y": 8.6,
	"overhang": 0.65,
	"axis": "x",
	"chimney": Vector2(-2.0, -4.5),
}
var floors: Array[Dictionary] = []
var portals: Array[Dictionary] = []
var revision := 0

var _seg_cache_rev := -1
var _seg_cache: Dictionary = {}
var _static_segs_built := false
var _static_segs_los: Array[PackedVector2Array] = []
var _static_segs_light: Array[PackedVector2Array] = []
var _static_quads_built := false
var _static_quads_3d := PackedFloat32Array()
var _static_quad_next_id := 1
var _static_slabs_built := false
var _static_slabs_roof: Array = []
var _static_slabs_noroof: Array = []


## Deep copy of the entire plan.
func copy() -> BuildingPlan:
	var out := BuildingPlan.new()
	out.name = name
	out.footprint = footprint.duplicate()
	out.roof = roof.duplicate(true)
	for f in floors:
		out.floors.append(f.duplicate(true))
	for p in portals:
		out.portals.append(p.duplicate(true))
	out.revision = revision
	return out


## Clears derived geometry caches after structural edits to `floors`, `portals`, or `roof`.
func invalidate_caches() -> void:
	_seg_cache.clear()
	_seg_cache_rev = -1
	_static_segs_built = false
	_static_quads_built = false
	_static_slabs_built = false
	revision += 1


## Number of floors in this building.
func floor_count() -> int:
	return floors.size()


## Returns the floor dictionary for `floor_idx`, or an empty Dictionary if out of range.
func get_floor(floor_idx: int) -> Dictionary:
	for f in floors:
		if int(f.get("index", -1)) == floor_idx:
			return f
	return {}


## Returns the portal dictionary matching `portal_id`, or an empty Dictionary.
func get_portal(portal_id: String) -> Dictionary:
	for p in portals:
		if String(p.get("id", "")) == portal_id:
			return p
	return {}


## True when portal `portal_id` is currently open.
func is_door_open(portal_id: String) -> bool:
	var p := get_portal(portal_id)
	return bool(p.get("open", false))


## Sets open/closed state for door portal `portal_id`. Returns true if the state changed.
func set_door_open(portal_id: String, is_open: bool) -> bool:
	for i in portals.size():
		if String(portals[i].get("id", "")) == portal_id:
			if bool(portals[i].get("open", false)) == is_open:
				return false
			portals[i]["open"] = is_open
			revision += 1
			return true
	return false


## Toggles door portal `portal_id` and returns its new open state.
func toggle_door(portal_id: String) -> bool:
	var p := get_portal(portal_id)
	if p.is_empty():
		return false
	var next_open := not bool(p.get("open", false))
	set_door_open(portal_id, next_open)
	return next_open


## True when door portal `portal_id` is currently GM-locked.
func is_door_locked(portal_id: String) -> bool:
	var p := get_portal(portal_id)
	return bool(p.get("locked", false))


## Sets GM-locked state for door portal `portal_id`. Returns true if the state changed.
func set_door_locked(portal_id: String, locked: bool) -> bool:
	for i in portals.size():
		if String(portals[i].get("id", "")) == portal_id:
			if bool(portals[i].get("locked", false)) == locked:
				return false
			portals[i]["locked"] = locked
			return true
	return false


## Returns all door portals across every floor.
func door_portals() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p in portals:
		if String(p.get("kind", "")) == PORTAL_DOOR:
			out.append(p)
	return out


## Bounding XZ Rect2 of `footprint` (or a default 16x16 rect if empty).
func bounds_2d() -> Rect2:
	if footprint.is_empty():
		return Rect2(-8.0, -8.0, 16.0, 16.0)
	return _poly_bounds(footprint)


## Returns a deep copy of this plan transformed from local space into map/world space by
## Godot Y-axis rotation `yaw` (radians), XZ translation `center`, and elevation offset `base_y`.
func transformed(center: Vector2, yaw: float, base_y: float) -> BuildingPlan:
	var out := copy()
	if center == Vector2.ZERO and is_zero_approx(yaw) and is_zero_approx(base_y):
		return out
	var cy := cos(yaw)
	var sy := sin(yaw)
	out.footprint = _xform_poly(out.footprint, center, cy, sy)
	if not out.roof.is_empty():
		out.roof["base_y"] = float(out.roof.get("base_y", 6.2)) + base_y
		out.roof["ridge_y"] = float(out.roof.get("ridge_y", 8.6)) + base_y
		if out.roof.has("chimney") and out.roof["chimney"] is Vector2:
			out.roof["chimney"] = _xform_pt(out.roof["chimney"] as Vector2, center, cy, sy)
	for f in out.floors:
		f["floor_y"] = float(f.get("floor_y", 0.0)) + base_y
		if f.has("slab_outline"):
			f["slab_outline"] = _xform_poly(f["slab_outline"], center, cy, sy)
		var next_ops: Array[PackedVector2Array] = []
		for op: PackedVector2Array in f.get("slab_openings", []):
			next_ops.append(_xform_poly(op, center, cy, sy))
		f["slab_openings"] = next_ops
		for r: Dictionary in f.get("rooms", []):
			if r.has("outline"):
				r["outline"] = _xform_poly(r["outline"], center, cy, sy)
		for w: Dictionary in f.get("walls", []):
			w["a"] = _xform_pt(w["a"] as Vector2, center, cy, sy)
			w["b"] = _xform_pt(w["b"] as Vector2, center, cy, sy)
		for l: Dictionary in f.get("lights", []):
			l["xz"] = _xform_pt(l["xz"] as Vector2, center, cy, sy)
		if f.has("stairs") and f["stairs"] is Dictionary:
			var st: Dictionary = f["stairs"]
			st["from_y"] = float(st.get("from_y", 0.0)) + base_y
			st["to_y"] = float(st.get("to_y", 3.2)) + base_y
			if st.has("direction") and st["direction"] is Vector2:
				st["direction"] = _rot_dir(st["direction"] as Vector2, cy, sy)
	for p in out.portals:
		p["a"] = _xform_pt(p["a"] as Vector2, center, cy, sy)
		p["b"] = _xform_pt(p["b"] as Vector2, center, cy, sy)
		if p.has("inward") and p["inward"] is Vector2:
			p["inward"] = _rot_dir(p["inward"] as Vector2, cy, sy)
	out.invalidate_caches()
	return out


## Returns the floor index containing elevation `world_y` (clamped to valid floor indices).
func floor_index_for_y(world_y: float) -> int:
	if floors.is_empty():
		return 0
	var best := int(floors[0]["index"])
	for f in floors:
		var fy := float(f["floor_y"])
		if world_y >= fy - 0.15:
			best = int(f["index"])
	return best


## Returns all interior room outlines on `floor_idx` (for RoomCutaway floor raster).
func floor_room_outlines(floor_idx: int) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	var f := get_floor(floor_idx)
	if f.is_empty():
		return out
	for r: Dictionary in f.get("rooms", []):
		var poly: PackedVector2Array = r.get("outline", PackedVector2Array())
		if poly.size() >= 3:
			out.append(poly)
	return out


## True when map XZ point `p` lies inside the solid (non-opening) interior area of `floor_idx`.
func is_interior_at(floor_idx: int, p: Vector2) -> bool:
	var f := get_floor(floor_idx)
	if f.is_empty():
		return false
	var outline: PackedVector2Array = f.get("slab_outline", footprint)
	if outline.size() < 3 or not Geometry2D.is_point_in_polygon(p, outline):
		return false
	for op: PackedVector2Array in f.get("slab_openings", []):
		if op.size() >= 3 and Geometry2D.is_point_in_polygon(p, op):
			return false
	return true


## True when map XZ point `p` lies inside the building's horizontal footprint (including atriums).
func is_inside_footprint(p: Vector2) -> bool:
	return footprint.size() >= 3 and Geometry2D.is_point_in_polygon(p, footprint)


## Splits wall segment `(a, b)` on `floor_idx` by portals that lie along it and pass `predicate`
## (e.g. open doors + windows for sight; all portals for solid wall mesh gaps).
func split_wall_by_portals(
	floor_idx: int, a: Vector2, b: Vector2, include_predicate: Callable
) -> Array[Dictionary]:
	var ab := b - a
	var length := ab.length()
	if length < 1e-4:
		return []
	var dir := ab / length
	var gaps: Array[Vector2] = []
	for p in portals:
		if int(p.get("floor", -1)) != floor_idx:
			continue
		if not bool(include_predicate.call(p)):
			continue
		var pa: Vector2 = p["a"]
		var pb: Vector2 = p["b"]
		# Check collinearity with wall segment within 0.08m.
		if _point_line_dist(pa, a, dir) > 0.08 or _point_line_dist(pb, a, dir) > 0.08:
			continue
		var t0 := (pa - a).dot(dir)
		var t1 := (pb - a).dot(dir)
		var lo := maxf(0.0, minf(t0, t1))
		var hi := minf(length, maxf(t0, t1))
		if hi - lo > 0.05:
			gaps.append(Vector2(lo, hi))
	var intervals: Array[Vector2] = [Vector2(0.0, length)]
	for g in gaps:
		var next: Array[Vector2] = []
		for iv in intervals:
			if g.y <= iv.x + 1e-4 or g.x >= iv.y - 1e-4:
				next.append(iv)
				continue
			if g.x > iv.x + 0.02:
				next.append(Vector2(iv.x, g.x))
			if g.y < iv.y - 0.02:
				next.append(Vector2(g.y, iv.y))
		intervals = next
	var out: Array[Dictionary] = []
	for iv in intervals:
		if iv.y - iv.x > 0.02:
			out.append({"a": a + dir * iv.x, "b": a + dir * iv.y, "t0": iv.x, "t1": iv.y})
	return out


## Authoritative 2D eye-height LoS & light-pool occluder segments for `floor_idx`, packed as
## `[a0, b0, a1, b1, ...]`. Open doors, windows, archways, and low balcony balustrades pass 2D
## eye-height sight; solid walls and closed doors block it cleanly with zero gaps.
func occluder_segments_2d(floor_idx: int, windows_block_light := false) -> PackedVector2Array:
	if _seg_cache_rev != revision:
		_seg_cache.clear()
		_seg_cache_rev = revision
	var cache_key := (floor_idx << 1) | (1 if windows_block_light else 0)
	if _seg_cache.has(cache_key):
		return _seg_cache[cache_key]
	if not _static_segs_built:
		_build_static_2d_segments()
	var base: PackedVector2Array = (
		(_static_segs_light[floor_idx] if windows_block_light else _static_segs_los[floor_idx])
		if floor_idx >= 0 and floor_idx < _static_segs_los.size()
		else PackedVector2Array()
	)
	var out := base.duplicate()
	# Append only closed door segments on this floor (open doors leave the pre-split gap open).
	for p in portals:
		if int(p.get("floor", -1)) != floor_idx:
			continue
		if String(p.get("kind", "")) == PORTAL_DOOR and not bool(p.get("open", false)):
			out.append(p["a"])
			out.append(p["b"])
	_seg_cache[cache_key] = out
	return out


func _build_static_2d_segments() -> void:
	_static_segs_los.clear()
	_static_segs_light.clear()
	var pred_los := func(p: Dictionary) -> bool:
		var k := String(p.get("kind", ""))
		return k == PORTAL_DOOR or k == PORTAL_WINDOW or k == PORTAL_ARCHWAY
	var pred_light := func(p: Dictionary) -> bool:
		var k := String(p.get("kind", ""))
		return k == PORTAL_DOOR or k == PORTAL_ARCHWAY
	for fi in floors.size():
		var f := get_floor(fi)
		var segs_los := PackedVector2Array()
		var segs_light := PackedVector2Array()
		for w: Dictionary in f.get("walls", []):
			if not bool(w.get("blocks_sight", true)):
				continue
			if float(w.get("height", 3.0)) <= PARAPET_MAX_SIGHT_H:
				continue
			for sp in split_wall_by_portals(fi, w["a"], w["b"], pred_los):
				segs_los.append(sp["a"])
				segs_los.append(sp["b"])
			for sp in split_wall_by_portals(fi, w["a"], w["b"], pred_light):
				segs_light.append(sp["a"])
				segs_light.append(sp["b"])
		_static_segs_los.append(segs_los)
		_static_segs_light.append(segs_light)
	_static_segs_built = true


## Authoritative 3D vertical wall quads across all floors, packed as stride-7 floats:
## `[ax, az, bx, bz, y_min, y_max, id, ...]`. Handles full walls, window sills/headers, closed
## doors, open door headers, and balcony balustrades. Static wall/sill/lintel quads are cached
## once; door open/close only appends the currently closed door leaves.
func wall_quads_3d() -> PackedFloat32Array:
	if not _static_quads_built:
		_build_static_wall_quads_3d()
	var out := _static_quads_3d.duplicate()
	var quad_id := _static_quad_next_id
	for p in portals:
		if String(p.get("kind", "")) != PORTAL_DOOR or bool(p.get("open", false)):
			continue
		var f := get_floor(int(p.get("floor", 0)))
		if f.is_empty():
			continue
		var fy := float(f["floor_y"])
		var head := float(p.get("head_y", 2.2))
		_append_quad(out, p["a"], p["b"], fy, fy + head, quad_id)
		quad_id += 1
	return out


func _build_static_wall_quads_3d() -> void:
	_static_quads_3d = PackedFloat32Array()
	var quad_id := 1
	var any_opening := func(p: Dictionary) -> bool:
		var k := String(p.get("kind", ""))
		return k == PORTAL_DOOR or k == PORTAL_WINDOW or k == PORTAL_ARCHWAY
	for f in floors:
		var fi := int(f["index"])
		var fy := float(f["floor_y"])
		for w: Dictionary in f.get("walls", []):
			var wh := float(w.get("height", float(f.get("ceiling_h", 3.0))))
			if not bool(w.get("blocks_sight", true)) and String(w.get("style", "")) != "balustrade":
				continue
			for sp in split_wall_by_portals(fi, w["a"], w["b"], any_opening):
				_append_quad(_static_quads_3d, sp["a"], sp["b"], fy, fy + wh, quad_id)
				quad_id += 1
			var wa: Vector2 = w["a"]
			var wb: Vector2 = w["b"]
			var wdir := (wb - wa).normalized()
			var wlen := wa.distance_to(wb)
			for p in portals:
				if int(p.get("floor", -1)) != fi:
					continue
				if not bool(any_opening.call(p)):
					continue
				var pa: Vector2 = p["a"]
				var pb: Vector2 = p["b"]
				if _point_line_dist(pa, wa, wdir) > 0.08 or _point_line_dist(pb, wa, wdir) > 0.08:
					continue
				var t0 := (pa - wa).dot(wdir)
				var t1 := (pb - wa).dot(wdir)
				if maxf(t0, t1) <= 0.02 or minf(t0, t1) >= wlen - 0.02:
					continue
				var sill := float(p.get("sill_y", 0.0))
				var head := float(p.get("head_y", 2.2))
				if sill > 0.02:
					_append_quad(_static_quads_3d, pa, pb, fy, fy + sill, quad_id)
					quad_id += 1
				if head < wh - 0.02:
					_append_quad(_static_quads_3d, pa, pb, fy + head, fy + wh, quad_id)
					quad_id += 1
	_static_quad_next_id = quad_id
	_static_quads_built = true


## Authoritative horizontal floor slabs (Floor >= 1) and optional roof slab for exact 3D LoS tests.
func slabs_3d(include_roof := true) -> Array:
	if not _static_slabs_built:
		_static_slabs_noroof = []
		for f in floors:
			var fi := int(f["index"])
			if fi <= 0:
				continue
			var outline: PackedVector2Array = f.get("slab_outline", footprint)
			var openings: Array = []
			for op: PackedVector2Array in f.get("slab_openings", []):
				openings.append(op)
			(
				_static_slabs_noroof
				. append(
					{
						"y": float(f["floor_y"]),
						"thickness": float(f.get("slab_thickness", DEFAULT_SLAB_THICKNESS)),
						"outline": outline,
						"openings": openings,
						"id": fi,
					}
				)
			)
		_static_slabs_roof = _static_slabs_noroof.duplicate()
		if not roof.is_empty() and footprint.size() >= 3:
			(
				_static_slabs_roof
				. append(
					{
						"y": float(roof.get("base_y", 6.2)),
						"thickness": 0.25,
						"outline": footprint,
						"openings": [],
						"id": 99,
					}
				)
			)
		_static_slabs_built = true
	return _static_slabs_roof if include_roof else _static_slabs_noroof


## Automatically spawns exterior window daylight shaft lights (`kind = "shaft"`) for `floor_idx`
## under open-sky moods. `sun_dir` points FROM the scene toward the sun (or sun forward).
func window_daylight_shafts(
	floor_idx: int, sun_dir := Vector3(0.45, 0.72, 0.52), daylight_color := Color(0.84, 0.91, 1.0)
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var sun_xz := Vector2(sun_dir.x, sun_dir.z)
	if sun_xz.length_squared() > 1e-4:
		sun_xz = sun_xz.normalized()
	for p in portals:
		if int(p.get("floor", -1)) != floor_idx:
			continue
		if String(p.get("kind", "")) != PORTAL_WINDOW or not bool(p.get("exterior", false)):
			continue
		var mid := (Vector2(p["a"]) + Vector2(p["b"])) * 0.5
		var inward := Vector2(p.get("inward", Vector2.ZERO))
		if inward.length_squared() < 1e-4:
			continue
		inward = inward.normalized()
		# Direct sunlight shines inward when exterior normal (-inward) faces the sun; opposite
		# windows still admit softer ambient sky bounce.
		var facing := clampf((-inward).dot(sun_xz), 0.0, 1.0)
		var shift := (inward - sun_xz * (0.35 * facing)).normalized() * WINDOW_SHAFT_OFFSET_M
		var strength := lerpf(0.58, WINDOW_SHAFT_STRENGTH, facing)
		var shaft_color := daylight_color.lerp(Color(1.0, 0.96, 0.86), facing * 0.35)
		(
			out
			. append(
				{
					"id": "shaft_%s" % String(p["id"]),
					"xz": mid + shift,
					"radius": WINDOW_SHAFT_RADIUS_M + facing * 0.6,
					"color": shaft_color,
					"strength": strength,
					"kind": "shaft",
					"clip_to_interior": true,
					"portal_id": String(p["id"]),
				}
			)
		)
	return out


## Returns all light sources for `floor_idx` (indoor hearth/lamps + optional open-sky window
## daylight shafts).
func floor_lights(
	floor_idx: int,
	include_window_shafts := true,
	sun_dir := Vector3(0.45, 0.72, 0.52),
	daylight_color := Color(0.84, 0.91, 1.0)
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var f := get_floor(floor_idx)
	if f.is_empty():
		return out
	for l: Dictionary in f.get("lights", []):
		var rec := l.duplicate(true)
		rec["clip_to_interior"] = true
		out.append(rec)
	if include_window_shafts:
		out.append_array(window_daylight_shafts(floor_idx, sun_dir, daylight_color))
	return out


## Rasterizes `interior_mask` (L8, 255 = indoor, 0 = outdoor) for `floor_idx` on the given grid.
## On Floor 0 the entire enclosed footprint is interior; on Floor >= 1 `slab_openings[]` are 0 so
## Floor 1's light pool never bleeds into the atrium opening over Floor 0.
func interior_mask_bytes(
	floor_idx: int, grid_size: Vector2i, origin: Vector2, texel_m: float
) -> PackedByteArray:
	var out := PackedByteArray()
	if grid_size.x <= 0 or grid_size.y <= 0 or texel_m <= 0.0:
		return out
	out.resize(grid_size.x * grid_size.y)
	out.fill(0)
	var f := get_floor(floor_idx)
	if f.is_empty():
		return out
	var outline: PackedVector2Array = f.get("slab_outline", footprint)
	if outline.size() < 3:
		return out
	var openings: Array = f.get("slab_openings", [])
	var r := _poly_bounds(outline)
	var x0 := clampi(floori((r.position.x - origin.x) / texel_m) - 1, 0, grid_size.x)
	var z0 := clampi(floori((r.position.y - origin.y) / texel_m) - 1, 0, grid_size.y)
	var x1 := clampi(ceili((r.end.x - origin.x) / texel_m) + 1, 0, grid_size.x)
	var z1 := clampi(ceili((r.end.y - origin.y) / texel_m) + 1, 0, grid_size.y)
	for j in range(z0, z1):
		var pz := origin.y + (j + 0.5) * texel_m
		for i in range(x0, x1):
			var px := origin.x + (i + 0.5) * texel_m
			var pt := Vector2(px, pz)
			if not Geometry2D.is_point_in_polygon(pt, outline):
				continue
			var in_op := false
			for op: PackedVector2Array in openings:
				if op.size() >= 3 and Geometry2D.is_point_in_polygon(pt, op):
					in_op = true
					break
			if not in_op:
				out[j * grid_size.x + i] = 255
	return out


## Builds a multi-deck GridOverlay height field (`GroundHeightField.NO_DECK` where no upper deck
## exists, or the active floor's elevation on solid deck samples) for `floor_idx`.
func deck_heights_for_floor(
	floor_idx: int, columns: int, rows: int, origin: Vector2, step: Vector2
) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if columns <= 0 or rows <= 0 or step.x <= 0.0 or step.y <= 0.0:
		return out
	out.resize(columns * rows)
	out.fill(GroundHeightField.NO_DECK)
	var f := get_floor(floor_idx)
	if f.is_empty():
		return out
	var fy := float(f["floor_y"])
	var outline: PackedVector2Array = f.get("slab_outline", footprint)
	if outline.size() < 3:
		return out
	var openings: Array = f.get("slab_openings", [])
	var r := _poly_bounds(outline)
	var x0 := clampi(floori((r.position.x - origin.x) / step.x) - 1, 0, columns)
	var z0 := clampi(floori((r.position.y - origin.y) / step.y) - 1, 0, rows)
	var x1 := clampi(ceili((r.end.x - origin.x) / step.x) + 1, 0, columns)
	var z1 := clampi(ceili((r.end.y - origin.y) / step.y) + 1, 0, rows)
	for j in range(z0, z1):
		var pz := origin.y + float(j) * step.y
		for i in range(x0, x1):
			var px := origin.x + float(i) * step.x
			var pt := Vector2(px, pz)
			if not Geometry2D.is_point_in_polygon(pt, outline):
				continue
			var in_op := false
			for op: PackedVector2Array in openings:
				if op.size() >= 3 and Geometry2D.is_point_in_polygon(pt, op):
					in_op = true
					break
			if not in_op:
				out[j * columns + i] = fy
	return out


## Converts `floor_idx`'s walls into RoomCutaway-compatible wall runs (`{points, closed, height,
## wall_index, id}`) so RoomCutaway.whole_sides() decides near-wall stubs using the same rule
## as RoomView.
func cutaway_runs(floor_idx: int) -> Array[Dictionary]:
	var f := get_floor(floor_idx)
	if f.is_empty():
		return []
	var runs: Array[Dictionary] = []
	var walls: Array = f.get("walls", [])
	for wi in walls.size():
		var w: Dictionary = walls[wi]
		if String(w.get("style", "")) == "balustrade":
			continue
		(
			runs
			. append(
				{
					"points": PackedVector2Array([w["a"], w["b"]]),
					"closed": false,
					"height": float(w.get("height", float(f.get("ceiling_h", 3.0)))),
					"wall_index": wi,
					"id": String(w.get("id", "w%d" % wi)),
				}
			)
		)
	return runs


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


static func _point_line_dist(p: Vector2, a: Vector2, unit_dir: Vector2) -> float:
	var rel := p - a
	return absf(rel.x * unit_dir.y - rel.y * unit_dir.x)


static func _poly_bounds(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r


static func _xform_pt(p: Vector2, center: Vector2, cos_y: float, sin_y: float) -> Vector2:
	return Vector2(p.x * cos_y + p.y * sin_y, -p.x * sin_y + p.y * cos_y) + center


static func _rot_dir(d: Vector2, cos_y: float, sin_y: float) -> Vector2:
	return Vector2(d.x * cos_y + d.y * sin_y, -d.x * sin_y + d.y * cos_y)


static func _xform_poly(
	poly: PackedVector2Array, center: Vector2, cos_y: float, sin_y: float
) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(poly.size())
	for i in poly.size():
		out[i] = _xform_pt(poly[i], center, cos_y, sin_y)
	return out
