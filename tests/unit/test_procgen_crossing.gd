extends GutTest

## The crossings the procgen module builds (ProcgenCrossing, CrossingGeometry.build_one), on a
## narrow river, a wide one and a diagonal over it, for every kind: the recipe evaluates cleanly,
## a deck's collision is its walking surface (CrossingGeometry.deck_y), the boards, stones and
## masonry stand where the house rules put them, every triangle faces its normal, and the build
## repeats on any thread. Placement, the deck field and the nodes are test_crossings.gd's. See
## docs/systems/procgen.md.

const RIVER_LEVEL := -0.2
const BED := -1.0
const BOX_VERTICES := 24
## Vertices of one stepping stone: 9 sides, 9 facets a side, 3 vertices a facet.
const STONE_VERTICES := 9 * 9 * 3


func _doc(half_width: float) -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "test", 7)
	var heights := doc.heights.duplicate()
	for z in doc.samples_z():
		for x in doc.samples_x():
			var p := doc.sample_to_world(Vector2(x, z))
			if absf(p.x) <= 10.0 and absf(p.y) <= half_width:
				heights[doc.sample_index(x, z)] = BED
	doc.heights = heights
	var line := PackedVector2Array([Vector2(-10, 0), Vector2(0, 0), Vector2(10, 0)])
	var widths := PackedFloat32Array([half_width, half_width, half_width])
	var depth := WaterBody.Depth.WAIST
	doc.water_bodies.append(WaterBody.river(1, line, widths, depth, RIVER_LEVEL))
	return doc


func _placed(
	doc: MapDocument,
	from: Vector2,
	to: Vector2,
	width: float = -1.0,
	kind: Crossing.Kind = Crossing.Kind.PLANK
) -> Crossing:
	var placed := CrossingPlacement.place(doc, from, to, kind, width)
	assert_eq(placed.refusal, &"", "placed")
	var crossing: Crossing = placed.crossing
	crossing.id = 1
	doc.crossings.append(crossing)
	return crossing


## Asserts that `faces` lie on `crossing`'s deck curve and that `top` is their highest point.
func _check_deck(crossing: Crossing, faces: PackedVector3Array, top: float, label: String) -> void:
	assert_false(faces.is_empty(), "%s: a walking surface" % label)
	assert_eq(faces.size() % 3, 0, "%s: whole triangles" % label)
	var worst := 0.0
	var highest := -INF
	for v in faces:
		var uv := CrossingGeometry.local_of(crossing, Vector2(v.x, v.z))
		var t := clampf(uv.x / crossing.span_m(), 0.0, 1.0)
		worst = maxf(worst, absf(v.y - CrossingGeometry.deck_y(crossing.levels, t)))
		highest = maxf(highest, v.y)
	assert_lt(worst, 0.001, "%s: the collision is the walking surface (worst %f m)" % [label, worst])
	assert_gte(top, highest - 0.0001, "%s: the top is the deck's highest point" % label)


func _check_plank(doc: MapDocument, crossing: Crossing, label: String) -> int:
	var built := ProcgenCrossing.build(doc, crossing, ProcgenCrossing.load_recipe())
	assert_eq(built.errors, [], "%s: the recipe evaluates cleanly" % label)
	var parts := CrossingGeometry.build_one(doc, crossing)
	_check_deck(crossing, parts.collision, float(parts.top), label)
	assert_true((parts.stone as Array).is_empty(), "%s: a plank bridge has no stone" % label)
	var wood: Array = parts.wood
	assert_false(wood.is_empty(), "%s: the module builds wood" % label)
	var vertices: PackedVector3Array = wood[Mesh.ARRAY_VERTEX]
	assert_eq(vertices.size() % BOX_VERTICES, 0, "%s: whole boxes" % label)
	return vertices.size() / BOX_VERTICES


func _bounds(vertices: PackedVector3Array) -> AABB:
	var box := AABB(vertices[0], Vector3.ZERO)
	for v in vertices:
		box = box.expand(v)
	return box


## How many triangles of `arrays` do not face their normal clockwise.
func _wrong_winding(arrays: Array) -> int:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var wrong := 0
	for t in indices.size() / 3:
		var a := vertices[indices[t * 3]]
		var b := vertices[indices[t * 3 + 1]]
		var c := vertices[indices[t * 3 + 2]]
		if (b - a).cross(c - a).dot(normals[indices[t * 3]]) >= 0.0:
			wrong += 1
	return wrong


# --- plank bridge ------------------------------------------------------------------------


func test_a_short_bridge_over_a_narrow_river() -> void:
	var doc := _doc(1.5)
	var crossing := _placed(doc, Vector2(0.3, -1), Vector2(0, 1))
	var boxes := _check_plank(doc, crossing, "narrow")
	assert_lt(crossing.span_m(), 5.5, "a short span has no piles")
	assert_gt(boxes, 40, "boards, beams, sills and rails")


func test_a_long_bridge_gets_piles_where_the_ground_is_far_below() -> void:
	var doc := _doc(5.5)
	var crossing := _placed(doc, Vector2(0.3, -1), Vector2(0, 1))
	assert_gt(crossing.span_m(), 5.5, "a long span")
	assert_gt(_check_plank(doc, crossing, "wide"), 100, "piles add boxes")


func test_a_diagonal_bridge_and_a_wide_deck() -> void:
	var doc := _doc(5.5)
	var crossing := _placed(doc, Vector2(-2, -8), Vector2(2, 8), 2.6)
	_check_plank(doc, crossing, "diagonal")
	assert_almost_eq(crossing.width_m, 2.6, 0.0001, "the width came through")


func test_every_module_triangle_faces_its_normal_clockwise() -> void:
	var doc := _doc(5.5)
	var crossing := _placed(doc, Vector2(-2, -8), Vector2(2, 8))
	var built := ProcgenCrossing.build(doc, crossing, ProcgenCrossing.load_recipe())
	assert_eq(_wrong_winding(built.surfaces.wood), 0, "every triangle is clockwise")


func test_the_build_is_deterministic_and_worker_safe() -> void:
	var doc := _doc(5.5)
	var crossing := _placed(doc, Vector2(0.3, -1), Vector2(0, 1))
	var recipe := ProcgenCrossing.load_recipe()
	var first := ProcgenCrossing.build(doc, crossing, recipe)
	var results: Array[Dictionary] = []
	results.resize(4)
	var task := WorkerThreadPool.add_group_task(
		func(i: int) -> void: results[i] = ProcgenCrossing.build(doc, crossing, recipe), 4
	)
	WorkerThreadPool.wait_for_group_task_completion(task)
	for built in results:
		assert_eq(built.collision, first.collision, "collision repeats")
		var wood: Array = built.surfaces.wood
		assert_eq(wood[Mesh.ARRAY_VERTEX], first.surfaces.wood[Mesh.ARRAY_VERTEX], "wood repeats")


func test_wood_carries_unit_tangents_for_the_normal_map() -> void:
	var doc := _doc(1.5)
	var crossing := _placed(doc, Vector2(0.3, -1), Vector2(0, 1))
	var wood: Array = CrossingGeometry.build_one(doc, crossing).wood
	var vertices: PackedVector3Array = wood[Mesh.ARRAY_VERTEX]
	var tangents: PackedFloat32Array = wood[Mesh.ARRAY_TANGENT]
	assert_eq(tangents.size(), vertices.size() * 4, "four floats a vertex")
	var worst := 0.0
	for k in vertices.size():
		var t := Vector3(tangents[k * 4], tangents[k * 4 + 1], tangents[k * 4 + 2])
		worst = maxf(worst, absf(t.length() - 1.0))
		assert_true(absf(tangents[k * 4 + 3]) == 1.0, "binormal sign is plus or minus one")
	assert_lt(worst, 0.001, "unit tangents")


# --- stepping stones -------------------------------------------------------------------


func test_stepping_stones_stand_where_the_brush_previews_them() -> void:
	var doc := _doc(5.5)
	var crossing := _placed(doc, Vector2(0.3, -1), Vector2(0, 1), -1.0, Crossing.Kind.STONES)
	var parts := CrossingGeometry.build_one(doc, crossing)
	var vertices: PackedVector3Array = (parts.stone as Array)[Mesh.ARRAY_VERTEX]
	assert_gt(vertices.size(), 0, "stones exist")
	assert_eq(vertices.size() % STONE_VERTICES, 0, "whole stones of 81 triangles")
	var layout := CrossingGeometry.stone_layout(doc, crossing)
	assert_eq(vertices.size() / STONE_VERTICES, layout.size(), "one stone per previewed stone")
	var highest := -INF
	for stone in layout:
		highest = maxf(highest, float(stone.top))
	assert_lt(absf(float(parts.top) - highest), 0.05, "the top is the previewed tops within jitter")
	var indices: PackedInt32Array = (parts.stone as Array)[Mesh.ARRAY_INDEX]
	assert_eq(parts.collision.size(), indices.size(), "collision is the stones' triangles")
	assert_true((parts.wood as Array).is_empty(), "stones have no wood")


func test_module_stones_face_their_normals_clockwise_and_are_rooted() -> void:
	var doc := _doc(5.5)
	var crossing := _placed(doc, Vector2(0.3, -1), Vector2(0, 1), -1.0, Crossing.Kind.STONES)
	var arrays: Array = CrossingGeometry.build_one(doc, crossing).stone
	assert_eq(_wrong_winding(arrays), 0, "every facet is clockwise seen from its normal's side")
	assert_lt(_bounds(arrays[Mesh.ARRAY_VERTEX]).position.y, BED, "the roots go under the bed")


# --- stone arch ------------------------------------------------------------------------


func _check_arch(doc: MapDocument, crossing: Crossing, label: String) -> void:
	var parts := CrossingGeometry.build_one(doc, crossing)
	_check_deck(crossing, parts.collision, float(parts.top), label)
	for part in ["stone", "paving"]:
		assert_false((parts[part] as Array).is_empty(), "%s: the module builds %s" % [label, part])
		assert_eq(_wrong_winding(parts[part]), 0, "%s: %s faces clockwise" % [label, part])
	assert_true((parts.wood as Array).is_empty(), "%s: no wood" % label)
	# The moss keys are in the map frame: near the crossing, not near the local origin.
	var uvs: PackedVector2Array = (parts.stone as Array)[Mesh.ARRAY_TEX_UV]
	var near := Rect2(crossing.start, Vector2.ZERO).expand(crossing.end).grow(9.0)
	var keyed := 0
	for uv in uvs:
		if uv != Vector2.ZERO:
			keyed += 1
			assert_true(near.has_point(uv), "%s: a moss key lies by the crossing (%s)" % [label, uv])
			break
	assert_gt(keyed, 0, "%s: the copings and caps carry moss keys" % label)


func test_a_short_arch() -> void:
	var doc := _doc(1.5)
	var crossing := _placed(doc, Vector2(0.3, -1), Vector2(0, 1), -1.0, Crossing.Kind.ARCH)
	assert_lt(crossing.span_m(), 9.0, "no pier")
	_check_arch(doc, crossing, "arch")


func test_a_long_arch_with_a_pier() -> void:
	var doc := _doc(5.5)
	var crossing := _placed(doc, Vector2(0.3, -1), Vector2(0, 1), -1.0, Crossing.Kind.ARCH)
	assert_gt(crossing.span_m(), 9.0, "a pier")
	_check_arch(doc, crossing, "pier arch")


func test_a_diagonal_arch_with_a_wide_deck() -> void:
	var doc := _doc(5.5)
	var crossing := _placed(doc, Vector2(-2, -8), Vector2(2, 8), 2.8, Crossing.Kind.ARCH)
	_check_arch(doc, crossing, "diagonal arch")


# --- ford --------------------------------------------------------------------------------


func _check_ford(doc: MapDocument, crossing: Crossing, label: String) -> void:
	var parts := CrossingGeometry.build_one(doc, crossing)
	var gravel: Array = parts.gravel
	var stones: Array = parts.stone
	assert_false(gravel.is_empty(), "%s: the module builds gravel" % label)
	assert_false(stones.is_empty(), "%s: and marker stones" % label)
	assert_eq(_wrong_winding(stones), 0, "%s: the stones face clockwise" % label)
	var stone_vertices: PackedVector3Array = stones[Mesh.ARRAY_VERTEX]
	assert_eq(stone_vertices.size() % STONE_VERTICES, 0, "%s: whole marker stones" % label)
	assert_eq(
		parts.collision.size(),
		(
			(gravel[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
			+ (stones[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
		),
		"%s: bar and stones both walk" % label
	)


func test_a_ford() -> void:
	var doc := _doc(1.5)
	var crossing := _placed(doc, Vector2(0.3, -1), Vector2(0, 1), -1.0, Crossing.Kind.FORD)
	_check_ford(doc, crossing, "ford")


func test_a_wide_ford() -> void:
	var doc := _doc(5.5)
	var crossing := _placed(doc, Vector2(0.3, -1), Vector2(0, 1), -1.0, Crossing.Kind.FORD)
	_check_ford(doc, crossing, "wide ford")
