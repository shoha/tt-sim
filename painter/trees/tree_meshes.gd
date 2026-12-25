class_name PainterTreeMeshes
extends RefCounted
## The painted trees' shared meshes (docs/history/painter_log.md "Trees"). No mesh belongs to a
## tree:
## every tree's MultiMesh instances one of these blocks, and the shaders build each piece in the
## vertex stage from the tree's packed masses (PainterTreePack). The blocks are a sphere block, a
## limb ribbon and the stroke blocks:
##   block()      PainterTreePack.ELL_PER_INST unit spheres (ELL_SEGS x ELL_RINGS); VERTEX the
##                unit point, UV2.x which sphere of the instance (painter_tree_blockin kind10 0)
##   ribbon()     PainterTreePack.SEG_PER_INST limb ribbons of RIBBON_SUB pieces each; UV (which
##                edge 0 | 1, how far along the segment), UV2.x which segment (kind10 1)
##   strokes(l)   SLOT_PER_INST slots of ROOTS roots, each root 4^l strokes (stroke level l), each a
##                triangle; UV the corner (0..2: the stroke's unit square lies inside the triangle),
##                UV2.x which stroke (painter_tree_stroke pass10 l)
## Made once per session and shared by every cell; positions are zero or unit, so each carries a
## wide custom AABB (the cells set their own).

## Pieces a limb ribbon has along one segment.
const RIBBON_SUB := 4
## Children a level 2 root draws, of the 16 (4 x 4) its two levels name: the first three quarters
## of each level 1 child's footprint (the stroke shader's `L2_CHILDREN`, pinned by a test;
## 0.036 ms a child at the forest tokens view). Level 0 draws 1, level 1 draws 4.
const L2_CHILDREN := 12
## A bush pad's sphere (block(count, true)).
const BUSH_SEGS := 16
const BUSH_RINGS := 9
## Low-poly shadow-twin sphere tessellation for tree crown masses (4 x 2 octahedron = 8 tris per
## ellipsoid vs 6 x 3 = 24 tris -> 3.0x fewer crown shadow triangles, inflated to match volume).
const SHADOW_ELL_SEGS := 4
const SHADOW_ELL_RINGS := 2
const SHADOW_ELL_FIT := 1.25
## Tapered 4-sided unit trunk frustum for PainterTreeImpostor's trunk shadow proxy (8 tris/tree).
const TRUNK_SHADOW_SIDES := 4
const TRUNK_SHADOW_TOP_RATIO := 0.55
const BOUNDS := AABB(Vector3(-20.0, -2.0, -20.0), Vector3(40.0, 45.0, 40.0))

static var _cache: Dictionary = {}


## The block-in's sphere block of `count` spheres (cached; the tree's sphere is ELL_SEGS x ELL_RINGS
## and its x and z are inflated by ELL_FIT, see PainterTreePack). A bush's cell instances fewer and
## rounder ones (PainterTrees.BUSH_ELL_PER_INST, BUSH_SEGS x BUSH_RINGS): one pad of a bush spans a
## meter or two, and the tree's 8 x 5 sphere would show its faces there as straight-edged lit
## bands.
static func block(count: int = PainterTreePack.ELL_PER_INST, bush: bool = false) -> ArrayMesh:
	var key := "block%d%s" % [count, "b" if bush else ""]
	if not _cache.has(key):
		_cache[key] = _sphere_block(
			BUSH_SEGS if bush else PainterTreePack.ELL_SEGS,
			BUSH_RINGS if bush else PainterTreePack.ELL_RINGS,
			count,
			1.0 if bush else PainterTreePack.ELL_FIT
		)
	return _cache[key]


## Low-poly shadow-only sphere block of `count` ellipsoids: 4 x 2 octahedra for trees (8 tris vs
## 24 -> 3.0x fewer shadow tris while keeping every crown ellipsoid) and 6 x 3 spheres for bushes
## (24 tris vs 256 -> 10.7x fewer shadow tris while keeping all four bush pads).
static func block_shadow(
	count: int = PainterTreePack.ELL_PER_INST, bush: bool = false
) -> ArrayMesh:
	var key := "block_sh%d%s" % [count, "b" if bush else ""]
	if not _cache.has(key):
		_cache[key] = _sphere_block(
			PainterTreePack.ELL_SEGS if bush else SHADOW_ELL_SEGS,
			PainterTreePack.ELL_RINGS if bush else SHADOW_ELL_RINGS,
			count,
			PainterTreePack.ELL_FIT if bush else SHADOW_ELL_FIT
		)
	return _cache[key]


## Shared 8-triangle unit tapered trunk frustum (y in [0, 1], base radius 1.0, top radius
## TRUNK_SHADOW_TOP_RATIO, outward CW winding and unit vertex normals for shadow_normal_bias).
static func trunk_shadow_mesh() -> ArrayMesh:
	if _cache.has("trunk_shadow"):
		return _cache["trunk_shadow"]
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var idx := PackedInt32Array()
	for i in TRUNK_SHADOW_SIDES:
		var th := TAU * float(i) / float(TRUNK_SHADOW_SIDES)
		var c := cos(th)
		var s := sin(th)
		verts.append(Vector3(c, 0.0, s))
		normals.append(Vector3(c, 0.0, s))
		verts.append(Vector3(c * TRUNK_SHADOW_TOP_RATIO, 1.0, s * TRUNK_SHADOW_TOP_RATIO))
		normals.append(Vector3(c, 0.0, s))
	for i in TRUNK_SHADOW_SIDES:
		var nxt := (i + 1) % TRUNK_SHADOW_SIDES
		var b0 := i * 2
		var t0 := b0 + 1
		var b1 := nxt * 2
		var t1 := b1 + 1
		idx.append_array(PackedInt32Array([b0, b1, t0, b1, t1, t0]))
	var a: Array = []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = verts
	a[Mesh.ARRAY_NORMAL] = normals
	a[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	mesh.custom_aabb = AABB(Vector3(-1.0, 0.0, -1.0), Vector3(2.0, 1.0, 2.0))
	_cache["trunk_shadow"] = mesh
	return mesh


## The block-in's limb ribbon block (cached).
static func ribbon() -> ArrayMesh:
	if not _cache.has("ribbon"):
		_cache["ribbon"] = _ribbon_block()
	return _cache["ribbon"]


## Stroke level `level`'s block of `slots` slots (cached; a bush's cell instances fewer,
## PainterTrees.BUSH_SLOT_PER_INST): ONE triangle a stroke, UV (0,0) (2,0) (0,2). The stroke's unit
## square lies inside it and the fragment discards what is outside, so the vertex stage runs three
## times a stroke, not four (saves 0.2 ms at the forest tokens view, where the vertex stage is
## the cost).
static func strokes(level: int, slots: int = PainterTreePack.SLOT_PER_INST) -> ArrayMesh:
	var per_root := L2_CHILDREN if level == 2 else int(pow(4.0, float(level)))
	var key := "strokes%d_%d_%d" % [level, slots, per_root]
	if not _cache.has(key):
		_cache[key] = _tri_block(slots * PainterTreePack.ROOTS * per_root)
	return _cache[key]


static func _mesh(
	v: PackedVector3Array, uv: PackedVector2Array, uv2: PackedVector2Array, idx: PackedInt32Array
) -> ArrayMesh:
	var a: Array = []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = v
	a[Mesh.ARRAY_TEX_UV] = uv
	a[Mesh.ARRAY_TEX_UV2] = uv2
	a[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	mesh.custom_aabb = BOUNDS
	return mesh


## A unit sphere as (points, indices): rings + 1 rows of segs + 1 points, each quad two
## triangles wound clockwise seen from outside (Godot's front face), slivers at the poles dropped.
static func unit_sphere(segs: int, rings: int) -> Array:
	var v := PackedVector3Array()
	for iy in rings + 1:
		var phi := PI * float(iy) / float(rings)
		for ix in segs + 1:
			var th := TAU * float(ix) / float(segs)
			v.append(Vector3(sin(phi) * cos(th), cos(phi), sin(phi) * sin(th)))
	var idx := PackedInt32Array()
	for iy in rings:
		for ix in segs:
			var a := iy * (segs + 1) + ix
			var c := a + segs + 1
			_tri(v, idx, a, a + 1, c)
			_tri(v, idx, a + 1, c + 1, c)
	return [v, idx]


static func _tri(v: PackedVector3Array, idx: PackedInt32Array, a: int, b: int, c: int) -> void:
	var cr := (v[b] - v[a]).cross(v[c] - v[a])
	if cr.length_squared() < 1e-12:
		return
	if cr.dot(v[a] + v[b] + v[c]) > 0.0:
		idx.append_array(PackedInt32Array([a, c, b]))
	else:
		idx.append_array(PackedInt32Array([a, b, c]))


static func _sphere_block(segs: int, rings: int, count: int, fit: float = 1.0) -> ArrayMesh:
	var soup := unit_sphere(segs, rings)
	var points: PackedVector3Array = soup[0]
	for i in points.size():
		points[i] = Vector3(points[i].x * fit, points[i].y, points[i].z * fit)
	var tris: PackedInt32Array = soup[1]
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()
	for j in count:
		var base := v.size()
		v.append_array(points)
		for k in points.size():
			uv.append(Vector2.ZERO)
			uv2.append(Vector2(float(j), 0.0))
		for k in tris:
			idx.append(base + k)
	return _mesh(v, uv, uv2, idx)


static func _ribbon_block() -> ArrayMesh:
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()
	for j in PainterTreePack.SEG_PER_INST:
		var base := v.size()
		for k in RIBBON_SUB + 1:
			for e in 2:
				v.append(Vector3.ZERO)
				uv.append(Vector2(float(e), float(k) / float(RIBBON_SUB)))
				uv2.append(Vector2(float(j), 0.0))
		for k in RIBBON_SUB:
			var a := base + k * 2
			# Seen from the eye with the limb running up: a left, a + 1 right, a + 2, a + 3 above.
			idx.append_array(PackedInt32Array([a, a + 2, a + 3, a, a + 3, a + 1]))
	return _mesh(v, uv, uv2, idx)


## `count` strokes, a triangle each: UV (0,0) (2,0) (0,2) (the unit square lies inside), UV2.x the
## stroke's index in the block.
static func _tri_block(count: int) -> ArrayMesh:
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()
	v.resize(count * 3)
	uv.resize(count * 3)
	uv2.resize(count * 3)
	idx.resize(count * 3)
	for q in count:
		var b := q * 3
		uv[b] = Vector2(0.0, 0.0)
		uv[b + 1] = Vector2(2.0, 0.0)
		uv[b + 2] = Vector2(0.0, 2.0)
		for k in 3:
			uv2[b + k] = Vector2(float(q), 0.0)
			idx[b + k] = b + k
	return _mesh(v, uv, uv2, idx)
