class_name BuildingMeshBuilder
extends RefCounted

## Pure deterministic ArrayMesh builders for BuildingPlan floors, punched slabs (`slab_openings[]`),
## cutaway walls (stub and whole with doorway/window openings), balustrades, stairs, doors, roof,
## and simple tavern props. No scene tree dependency.

const SLAB_THICKNESS := 0.22


## Builds a solid floor slab from `outline` with `openings` punched out (top face at `y`,
## bottom face at `y - thickness`, and vertical soffit edges around outer perimeter and openings).
static func build_punched_slab(
	outline: PackedVector2Array,
	openings: Array,
	y: float,
	thickness := SLAB_THICKNESS,
	tint := Color.WHITE
) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if outline.size() < 3:
		return st.commit()
	var polys: Array[PackedVector2Array] = [outline]
	for op: PackedVector2Array in openings:
		if op.size() < 3:
			continue
		var op_box := _poly_rect(op)
		var split_x := op_box.get_center().x
		var next: Array[PackedVector2Array] = []
		for p in polys:
			# Split `p` vertically through the opening's centroid so the opening touches a boundary
			# of each half-piece and Geometry2D.clip_polygons produces strictly simple, hole-free
			# polygons (no interior CW hole loops).
			var p_box := _poly_rect(p)
			var halves: Array[PackedVector2Array] = []
			if split_x > p_box.position.x + 1e-3 and split_x < p_box.end.x - 1e-3:
				var pad := 1.0
				var left_clip := PackedVector2Array(
					[
						Vector2(p_box.position.x - pad, p_box.position.y - pad),
						Vector2(split_x, p_box.position.y - pad),
						Vector2(split_x, p_box.end.y + pad),
						Vector2(p_box.position.x - pad, p_box.end.y + pad),
					]
				)
				var right_clip := PackedVector2Array(
					[
						Vector2(split_x, p_box.position.y - pad),
						Vector2(p_box.end.x + pad, p_box.position.y - pad),
						Vector2(p_box.end.x + pad, p_box.end.y + pad),
						Vector2(split_x, p_box.end.y + pad),
					]
				)
				for lp: PackedVector2Array in Geometry2D.intersect_polygons(p, left_clip):
					if not Geometry2D.is_polygon_clockwise(lp) and absf(RoomPlan.area(lp)) > 0.01:
						halves.append(lp)
				for rp: PackedVector2Array in Geometry2D.intersect_polygons(p, right_clip):
					if not Geometry2D.is_polygon_clockwise(rp) and absf(RoomPlan.area(rp)) > 0.01:
						halves.append(rp)
			else:
				halves.append(p)
			for h in halves:
				for piece: PackedVector2Array in Geometry2D.clip_polygons(h, op):
					if (
						not Geometry2D.is_polygon_clockwise(piece)
						and absf(RoomPlan.area(piece)) > 0.01
					):
						next.append(piece)
		polys = next

	for poly in polys:
		var indices := Geometry2D.triangulate_polygon(poly)
		for k in range(0, indices.size() - 2, 3):
			var a := poly[indices[k]]
			var b := poly[indices[k + 1]]
			var c := poly[indices[k + 2]]
			# Godot 3D front faces are clockwise viewed from outside: for +Y top face,
			# (v1 - v0).cross(v2 - v0).y must be < 0.
			var v0 := Vector3(a.x, y, a.y)
			var v1 := Vector3(b.x, y, b.y)
			var v2 := Vector3(c.x, y, c.y)
			var n := (v1 - v0).cross(v2 - v0)
			if n.y > 0.0:
				var tmp := v1
				v1 = v2
				v2 = tmp
			_push_tri(st, v0, v1, v2, Vector3.UP, tint)
			# Underside soffit face (facing -Y: reversed winding).
			var b0 := Vector3(v0.x, y - thickness, v0.z)
			var b1 := Vector3(v2.x, y - thickness, v2.z)
			var b2 := Vector3(v1.x, y - thickness, v1.z)
			_push_tri(st, b0, b1, b2, Vector3.DOWN, tint * 0.72)
		# Vertical edge rims around every piece boundary (frames atrium & stairwell openings).
		for i in poly.size():
			var p0 := poly[i]
			var p1 := poly[(i + 1) % poly.size()]
			_push_vertical_quad(st, p0, p1, y - thickness, y, tint * 0.80)
	return st.commit()


## Builds one wall mesh along segment `(a, b)` from `foot_y` to `foot_y + build_h` with thickness
## `thick`, punching doorway and window portals (`floor_portals` on this floor) cleanly.
static func build_wall_mesh(
	a: Vector2,
	b: Vector2,
	foot_y: float,
	build_h: float,
	thick: float,
	floor_portals: Array,
	tint := Color.WHITE
) -> ArrayMesh:
	var ab := b - a
	var length := ab.length()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if length < 1e-4 or build_h <= 1e-4:
		return st.commit()
	var dir := ab / length
	var perp := Vector2(-dir.y, dir.x) * (thick * 0.5)

	# Collect portals lying along this wall segment.
	var spans: Array[Dictionary] = []
	for p: Dictionary in floor_portals:
		var kind := String(p.get("kind", ""))
		if (
			kind != BuildingPlan.PORTAL_DOOR
			and kind != BuildingPlan.PORTAL_WINDOW
			and kind != BuildingPlan.PORTAL_ARCHWAY
		):
			continue
		var pa: Vector2 = p["a"]
		var pb: Vector2 = p["b"]
		if _line_dist(pa, a, dir) > 0.08 or _line_dist(pb, a, dir) > 0.08:
			continue
		var t0 := (pa - a).dot(dir)
		var t1 := (pb - a).dot(dir)
		var lo := maxf(0.0, minf(t0, t1))
		var hi := minf(length, maxf(t0, t1))
		if hi - lo > 0.05:
			(
				spans
				. append(
					{
						"lo": lo,
						"hi": hi,
						"sill": float(p.get("sill_y", 0.0)),
						"head": float(p.get("head_y", 2.2)),
					}
				)
			)
	spans.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return x["lo"] < y["lo"])

	var cursor := 0.0
	for sp in spans:
		var lo := float(sp["lo"])
		var hi := float(sp["hi"])
		if lo > cursor + 0.01:
			_push_wall_box(
				st, a + dir * cursor, a + dir * lo, perp, foot_y, foot_y + build_h, cursor, tint
			)
		var sill := minf(float(sp["sill"]), build_h)
		var head := minf(float(sp["head"]), build_h)
		if sill > 0.02:
			_push_wall_box(st, a + dir * lo, a + dir * hi, perp, foot_y, foot_y + sill, lo, tint)
		if build_h > head + 0.02:
			_push_wall_box(
				st, a + dir * lo, a + dir * hi, perp, foot_y + head, foot_y + build_h, lo, tint
			)
		cursor = maxf(cursor, hi)
	if cursor < length - 0.01:
		_push_wall_box(st, a + dir * cursor, b, perp, foot_y, foot_y + build_h, cursor, tint)
	return st.commit()


## Builds an open timber balustrade along `(a, b)` at `foot_y` (bottom curb, top handrail, posts).
static func build_balustrade(a: Vector2, b: Vector2, foot_y: float, height := 1.0) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ab := b - a
	var length := ab.length()
	if length < 0.05:
		return st.commit()
	var dir := ab / length
	var perp := Vector2(-dir.y, dir.x)
	# Bottom curb + top handrail.
	_push_wall_box(st, a, b, perp * 0.06, foot_y, foot_y + 0.10, 0.0, Color(0.88, 0.85, 0.82))
	_push_wall_box(
		st, a, b, perp * 0.07, foot_y + height - 0.10, foot_y + height, 0.0, Color(0.95, 0.92, 0.88)
	)
	# Baluster posts every ~0.85 m.
	var posts := maxi(2, ceili(length / 0.85) + 1)
	for i in posts:
		var t := (float(i) / float(posts - 1)) * length
		var p0 := a + dir * clampf(t - 0.05, 0.0, length)
		var p1 := a + dir * clampf(t + 0.05, 0.0, length)
		_push_wall_box(
			st,
			p0,
			p1,
			perp * 0.05,
			foot_y + 0.08,
			foot_y + height - 0.08,
			t,
			Color(0.82, 0.78, 0.74)
		)
	return st.commit()


## Builds stepped wooden stairs inside `rect` rising from `from_y` to `to_y`.
static func build_stairs(rect: Rect2, from_y: float, to_y: float, steps := 14) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if steps <= 0:
		return st.commit()
	var dy := (to_y - from_y) / float(steps)
	var dz := rect.size.y / float(steps)
	for i in steps:
		# Rising south-to-north (high z -> low z).
		var z1 := rect.end.y - float(i) * dz
		var z0 := z1 - dz
		var y_top := from_y + float(i + 1) * dy
		var y_bot := maxf(from_y, y_top - dy - 0.12)
		var p0 := Vector2(rect.position.x, (z0 + z1) * 0.5)
		var p1 := Vector2(rect.end.x, (z0 + z1) * 0.5)
		_push_wall_box(st, p0, p1, Vector2(0.0, dz * 0.5), y_bot, y_top, float(i), Color.WHITE)
	return st.commit()


## Builds a pitched gabled roof covering `footprint` (axis-aligned bounding rect + overhang) with
## gable triangles and a stone chimney stack.
static func build_gabled_roof(footprint: PackedVector2Array, roof: Dictionary) -> Dictionary:
	if footprint.size() < 3:
		return {"roof": ArrayMesh.new(), "gables": ArrayMesh.new(), "chimney": ArrayMesh.new()}
	var r := Rect2(footprint[0], Vector2.ZERO)
	for p in footprint:
		r = r.expand(p)
	var ov := float(roof.get("overhang", 0.65))
	var x0 := r.position.x - ov
	var x1 := r.end.x + ov
	var z0 := r.position.y - ov
	var z1 := r.end.y + ov
	var zmid := (z0 + z1) * 0.5
	var y0 := float(roof.get("base_y", 6.2))
	var yr := float(roof.get("ridge_y", 8.8))

	var roof_st := SurfaceTool.new()
	roof_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# North slope (faces -Z / +Y)
	_push_quad_auto(
		roof_st,
		Vector3(x1, y0, z0),
		Vector3(x0, y0, z0),
		Vector3(x0, yr, zmid),
		Vector3(x1, yr, zmid),
		Color.WHITE
	)
	# South slope (faces +Z / +Y)
	_push_quad_auto(
		roof_st,
		Vector3(x0, y0, z1),
		Vector3(x1, y0, z1),
		Vector3(x1, yr, zmid),
		Vector3(x0, yr, zmid),
		Color.WHITE
	)
	# Soffit underside closes the roof cleanly from below (-Y).
	_push_quad_auto(
		roof_st,
		Vector3(x0, y0, z0),
		Vector3(x1, y0, z0),
		Vector3(x1, y0, z1),
		Vector3(x0, y0, z1),
		Color(0.6, 0.58, 0.55)
	)

	# Gable end triangles (plaster, outward facing -X and +X).
	var gable_st := SurfaceTool.new()
	gable_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var gx0 := r.position.x
	var gx1 := r.end.x
	var gz0 := r.position.y
	var gz1 := r.end.y
	_push_tri_auto(
		gable_st, Vector3(gx0, y0, gz0), Vector3(gx0, yr, zmid), Vector3(gx0, y0, gz1), Color.WHITE
	)
	_push_tri_auto(
		gable_st, Vector3(gx1, y0, gz1), Vector3(gx1, yr, zmid), Vector3(gx1, y0, gz0), Color.WHITE
	)

	# Chimney stack.
	var chim_st := SurfaceTool.new()
	chim_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cp: Vector2 = roof.get("chimney", Vector2(-2.0, -4.5))
	_push_wall_box(
		chim_st,
		Vector2(cp.x - 0.55, cp.y),
		Vector2(cp.x + 0.55, cp.y),
		Vector2(0.0, 0.45),
		y0 - 0.2,
		yr + 1.1,
		0.0,
		Color.WHITE
	)
	return {"roof": roof_st.commit(), "gables": gable_st.commit(), "chimney": chim_st.commit()}


## Builds a hinged door leaf in local coordinates starting at the hinge `(0, 0, 0)` along `+X`.
static func build_door_leaf(width: float, height: float, thick := 0.12) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_push_wall_box(
		st,
		Vector2(0.0, 0.0),
		Vector2(width, 0.0),
		Vector2(0.0, thick * 0.5),
		0.0,
		height,
		0.0,
		Color.WHITE
	)
	return st.commit()


## Builds a simple axis-aligned box mesh from `box_min` to `box_max`.
static func build_box(box_min: Vector3, box_max: Vector3, tint := Color.WHITE) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var p0 := Vector2(box_min.x, (box_min.z + box_max.z) * 0.5)
	var p1 := Vector2(box_max.x, (box_min.z + box_max.z) * 0.5)
	var hz := (box_max.z - box_min.z) * 0.5
	_push_wall_box(st, p0, p1, Vector2(0.0, hz), box_min.y, box_max.y, 0.0, tint)
	return st.commit()


static func _push_wall_box(
	st: SurfaceTool,
	a: Vector2,
	b: Vector2,
	perp: Vector2,
	y0: float,
	y1: float,
	u0: float,
	tint: Color
) -> void:
	var length := a.distance_to(b)
	if length < 1e-4 or y1 <= y0 + 1e-4:
		return
	var u1 := u0 + length
	var a0 := a - perp
	var a1 := a + perp
	var b0 := b - perp
	var b1 := b + perp
	# Front face (a0 -> b0)
	_push_uv_quad(
		st,
		Vector3(a0.x, y0, a0.y),
		Vector3(b0.x, y0, b0.y),
		Vector3(b0.x, y1, b0.y),
		Vector3(a0.x, y1, a0.y),
		Vector2(u0, 0.0),
		Vector2(u1, y1 - y0),
		tint
	)
	# Back face (b1 -> a1)
	_push_uv_quad(
		st,
		Vector3(b1.x, y0, b1.y),
		Vector3(a1.x, y0, a1.y),
		Vector3(a1.x, y1, a1.y),
		Vector3(b1.x, y1, b1.y),
		Vector2(u0, 0.0),
		Vector2(u1, y1 - y0),
		tint
	)
	# End caps
	_push_uv_quad(
		st,
		Vector3(a1.x, y0, a1.y),
		Vector3(a0.x, y0, a0.y),
		Vector3(a0.x, y1, a0.y),
		Vector3(a1.x, y1, a1.y),
		Vector2(0.0, 0.0),
		Vector2(perp.length() * 2.0, y1 - y0),
		tint * 0.92
	)
	_push_uv_quad(
		st,
		Vector3(b0.x, y0, b0.y),
		Vector3(b1.x, y0, b1.y),
		Vector3(b1.x, y1, b1.y),
		Vector3(b0.x, y1, b0.y),
		Vector2(0.0, 0.0),
		Vector2(perp.length() * 2.0, y1 - y0),
		tint * 0.92
	)
	# Top cap (+Y front-facing CW)
	var t0 := Vector3(a0.x, y1, a0.y)
	var t1 := Vector3(b0.x, y1, b0.y)
	var t2 := Vector3(b1.x, y1, b1.y)
	var t3 := Vector3(a1.x, y1, a1.y)
	if (t1 - t0).cross(t2 - t0).y > 0.0:
		_push_tri(st, t0, t2, t1, Vector3.UP, tint * 0.96)
		_push_tri(st, t0, t3, t2, Vector3.UP, tint * 0.96)
	else:
		_push_tri(st, t0, t1, t2, Vector3.UP, tint * 0.96)
		_push_tri(st, t0, t2, t3, Vector3.UP, tint * 0.96)


static func _push_vertical_quad(
	st: SurfaceTool, p0: Vector2, p1: Vector2, y0: float, y1: float, tint: Color
) -> void:
	var a := Vector3(p0.x, y0, p0.y)
	var b := Vector3(p1.x, y0, p1.y)
	var c := Vector3(p1.x, y1, p1.y)
	var d := Vector3(p0.x, y1, p0.y)
	_push_quad_auto(st, a, b, c, d, tint)
	_push_quad_auto(st, b, a, d, c, tint)


static func _push_uv_quad(
	st: SurfaceTool,
	v0: Vector3,
	v1: Vector3,
	v2: Vector3,
	v3: Vector3,
	uv0: Vector2,
	uv1: Vector2,
	tint: Color
) -> void:
	# v0=BL, v1=BR, v2=TR, v3=TL viewed from front -> outward normal is (v1 - v0) x (v3 - v0);
	# emit CW triangles (v0, v3, v2) and (v0, v2, v1) for Godot front-face culling.
	var n := (v1 - v0).cross(v3 - v0)
	if n.length_squared() < 1e-10:
		return
	n = n.normalized()
	_push_vert(st, v0, n, Vector2(uv0.x, uv0.y), tint)
	_push_vert(st, v3, n, Vector2(uv0.x, uv1.y), tint)
	_push_vert(st, v2, n, Vector2(uv1.x, uv1.y), tint)
	_push_vert(st, v0, n, Vector2(uv0.x, uv0.y), tint)
	_push_vert(st, v2, n, Vector2(uv1.x, uv1.y), tint)
	_push_vert(st, v1, n, Vector2(uv1.x, uv0.y), tint)


static func _push_quad_auto(
	st: SurfaceTool, v0: Vector3, v1: Vector3, v2: Vector3, v3: Vector3, tint: Color
) -> void:
	_push_uv_quad(st, v0, v1, v2, v3, Vector2.ZERO, Vector2.ONE, tint)


static func _push_tri_auto(
	st: SurfaceTool, v0: Vector3, v1: Vector3, v2: Vector3, tint: Color
) -> void:
	# CW triangle (v0, v1, v2) viewed from front -> outward normal is (v2 - v0) x (v1 - v0).
	var n := (v2 - v0).cross(v1 - v0)
	if n.length_squared() < 1e-10:
		return
	_push_tri(st, v0, v1, v2, n.normalized(), tint)


static func _push_tri(
	st: SurfaceTool, v0: Vector3, v1: Vector3, v2: Vector3, n: Vector3, tint: Color
) -> void:
	_push_vert(st, v0, n, Vector2(v0.x, v0.z), tint)
	_push_vert(st, v1, n, Vector2(v1.x, v1.z), tint)
	_push_vert(st, v2, n, Vector2(v2.x, v2.z), tint)


static func _push_vert(st: SurfaceTool, v: Vector3, n: Vector3, uv: Vector2, c: Color) -> void:
	st.set_normal(n)
	st.set_uv(uv)
	st.set_color(c)
	st.add_vertex(v)


static func _poly_rect(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r


static func _line_dist(p: Vector2, a: Vector2, unit_dir: Vector2) -> float:
	var rel := p - a
	return absf(rel.x * unit_dir.y - rel.y * unit_dir.x)
