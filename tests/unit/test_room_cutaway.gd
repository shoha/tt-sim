extends GutTest

## RoomCutaway and RoomView's cutaway (docs/systems/rooms.md "The look"): which sides stand whole
## for a plan and a view, the pieces a run is drawn in, the stub's one source, and what the view
## leaves alone (the light's occluders, the plan view, a map without rooms).

## A view at the home pitch's elevation (30 degrees) looking along `dir` on the ground.
const TAN_30 := 0.57735


func _view(dir: Vector2) -> Vector3:
	var d := dir.normalized()
	return Vector3(d.x, d.y, 1.0 / TAN_30)


func _plan(rooms: Array[Rect2], corridors: Array = []) -> RoomPlan:
	var p := RoomPlan.new()
	p.base_y = 0.0
	for i in rooms.size():
		p.rooms.append(RoomPlan.rect_room(i + 1, rooms[i]))
	for i in corridors.size():
		p.corridors.append(RoomPlan.corridor(10 + i, corridors[i][0], corridors[i][1]))
	return p


## {side midpoint: whole} for every side of every run of `p` seen along `v`.
func _sides(p: RoomPlan, v: Vector3) -> Dictionary:
	var d := p.derive()
	var cut := RoomCutaway.new(d["holes"])
	var out := {}
	for run: Dictionary in d["runs"]:
		var pts: PackedVector2Array = run["points"]
		var whole := cut.whole_sides(run, v, 3.0)
		for k in whole.size():
			var mid := (pts[k] + pts[(k + 1) % pts.size()]) * 0.5
			out[mid.snapped(Vector2(0.5, 0.5))] = whole[k] == 1
	return out


func test_a_single_room_cuts_the_walls_toward_the_camera_at_every_yaw() -> void:
	var p := _plan([Rect2(0, 0, 8, 7)])
	var north := Vector2(4, 0)
	var south := Vector2(4, 7)
	var west := Vector2(0, 3.5)
	var east := Vector2(8, 3.5)
	# Looking along +z the camera stands at -z: the z = 0 wall is near, the sides edge-on.
	var cases := [
		[Vector2(0, 1), [north, west, east], [south]],
		[Vector2(0, -1), [south, west, east], [north]],
		[Vector2(1, 0), [west, north, south], [east]],
		[Vector2(-1, 0), [east, north, south], [west]],
	]
	for c: Array in cases:
		var s := _sides(p, _view(c[0]))
		for m: Vector2 in c[1]:
			assert_false(s[m], "looking %s the side at %s is a stub" % [c[0], m])
		for m: Vector2 in c[2]:
			assert_true(s[m], "looking %s the side at %s stands whole" % [c[0], m])


func test_a_diagonal_view_cuts_both_near_sides() -> void:
	var s := _sides(_plan([Rect2(0, 0, 8, 7)]), _view(Vector2(1, 1)))
	assert_false(s[Vector2(4, 0)], "near")
	assert_false(s[Vector2(0, 3.5)], "near")
	assert_true(s[Vector2(4, 7)], "far")
	assert_true(s[Vector2(8, 3.5)], "far")


func test_the_wall_between_two_rooms_is_a_stub_from_both_sides() -> void:
	var p := _plan([Rect2(0, 0, 8, 7), Rect2(0, 8, 8, 7)])
	var s := _sides(p, _view(Vector2(0, 1)))
	assert_false(s[Vector2(4, 7)], "the near room's far wall hides the far room's floor")
	assert_false(s[Vector2(4, 8)], "the far room's near wall")
	assert_true(s[Vector2(4, 15)], "the far room's far wall stands whole")
	s = _sides(p, _view(Vector2(0, -1)))
	assert_false(s[Vector2(4, 8)], "turned round, the far room's far wall hides the near room")
	assert_true(s[Vector2(4, 0)], "and the near room's far wall stands")


func test_a_corridor_wall_with_a_room_behind_it_is_a_stub() -> void:
	var corr := [PackedVector2Array([Vector2(-1, -2.5), Vector2(9, -2.5)]), 2.0]
	var p := _plan([Rect2(0, 0, 8, 7)], [corr])
	var s := _sides(p, _view(Vector2(0, 1)))
	assert_false(s[Vector2(4, -1.5)], "the corridor's side toward the room hides the room")
	assert_false(s[Vector2(4, -3.5)], "the corridor's near side")
	assert_false(s[Vector2(4, 0)], "the room's near wall")
	assert_true(s[Vector2(4, 7)], "the room's far wall")
	s = _sides(p, _view(Vector2(0, -1)))
	assert_false(s[Vector2(4, 0)], "the room's wall with the corridor behind it")
	assert_true(s[Vector2(4, -3.5)], "the corridor's far side stands whole")


func test_straight_down_every_side_stands_whole() -> void:
	assert_eq(RoomCutaway.view_of(Vector3.DOWN), Vector3.ZERO)
	var s := _sides(_plan([Rect2(0, 0, 8, 7), Rect2(0, 8, 8, 7)]), Vector3.ZERO)
	for m: Vector2 in s:
		assert_true(s[m], "the side at %s" % m)
	var v := RoomCutaway.view_of(Vector3(0, -0.5, 0.866))
	assert_almost_eq(v.z, 1.732, 0.01, "a 30 degree elevation hides 1.73 m per meter of height")


func test_pieces_join_the_sides_that_share_a_state() -> void:
	var p := _plan([Rect2(0, 0, 8, 7)])
	var run: Dictionary = p.derive()["runs"][0]
	var same := RoomCutaway.pieces(run, PackedInt32Array([1, 1, 1, 1]))
	assert_eq(same.size(), 1)
	assert_eq(same[0]["run"], run, "one state: the run itself")
	var split := RoomCutaway.pieces(run, PackedInt32Array([0, 1, 1, 1]))
	assert_eq(split.size(), 2, "a stub side and the three whole ones joined")
	var total := 0.0
	for piece: Dictionary in split:
		var pts: PackedVector2Array = piece["run"]["points"]
		assert_false(piece["run"]["closed"])
		for i in pts.size() - 1:
			total += pts[i].distance_to(pts[i + 1])
	assert_almost_eq(total, 30.0, 1e-3, "the pieces cover the outline once")
	var wrap := RoomCutaway.pieces(run, PackedInt32Array([1, 0, 0, 1]))
	assert_eq(wrap.size(), 2, "the two whole sides across the run's start are one piece")


func test_a_piece_keeps_the_doorway_in_its_sides() -> void:
	var p := _plan([Rect2(0, 0, 8, 7), Rect2(12, 0, 8, 7)])
	var line := PackedVector2Array([Vector2(6, 3.5), Vector2(14, 3.5)])
	p.corridors.append(RoomPlan.corridor(9, line, 2.0))
	var run: Dictionary = p.derive()["runs"][0]
	var openings := 0
	var labels := PackedInt32Array()
	for k in (run["points"] as PackedVector2Array).size():
		labels.append(k % 2)
	for piece: Dictionary in RoomCutaway.pieces(run, labels):
		openings += (piece["run"]["openings"] as Array).size()
	assert_eq(openings, (run["openings"] as Array).size(), "every doorway lands in one piece")


func _view_node(p: RoomPlan) -> RoomView:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass", "v", 9)
	doc.rooms = p
	var view := RoomView.create(doc)
	add_child_autofree(view)
	# The test drives the view by hand: no camera, no frames.
	view.set_process(false)
	view.rebuild()
	return view


func test_the_stub_has_one_source() -> void:
	var view := _view_node(_plan([Rect2(0, 0, 8, 7)]))
	assert_almost_eq(view.cut().y, RoomLook.STUB_M, 1e-6, "the ink cap stands at the stub")
	view.look_from(_view(Vector2(0, 1)))
	view._clock += RoomView.EASE_S + 0.01
	view._advance()
	var heights := {}
	for mi: Node in view.get_node("Walls").get_children():
		if not mi.is_queued_for_deletion():
			heights[String(mi.name).get_slice("_", 1)] = true
	assert_eq(
		heights.keys().size(),
		2,
		"a whole piece and a stub: %s %s" % [str(heights.keys()), str(view.standing())]
	)
	assert_true(heights.has(str(roundi(RoomLook.STUB_M * 100.0))), "the stub at STUB_M")
	assert_true(heights.has("300"), "the far walls whole")


func test_a_turn_moves_the_sides_and_leaves_the_occluders() -> void:
	var view := _view_node(_plan([Rect2(0, 0, 8, 7), Rect2(0, 8, 8, 7)]))
	var occ := view.occluders.duplicate()
	assert_eq(view.look_from(Vector3.ZERO), 0, "the test has no camera: it starts straight down")
	var changed := view.look_from(_view(Vector2(0, 1)))
	assert_gt(changed, 0, "the near sides start down")
	assert_false(view._moving.is_empty(), "they move, they do not pop")
	for row in view.standing():
		for share in row:
			assert_between(share, 0.0, 1.0)
	view._clock += RoomView.EASE_S * 0.5
	view._advance()
	var mid := view.standing()
	assert_true(mid.any(func(row: PackedFloat32Array) -> bool: return Array(row).any(
		func(s: float) -> bool: return s > 0.05 and s < 0.95)), "half way, a side stands between")
	view._clock += RoomView.EASE_S
	view._advance()
	assert_true(view._moving.is_empty(), "the move ends")
	var stubs := 0
	for row in view.standing():
		for share in row:
			stubs += 1 if share == 0.0 else 0
	# The near room's two walls across the view, the far room's near wall, and four edge-on sides.
	assert_eq(stubs, 7, "the stubs")
	assert_eq(view.occluders, occ, "the light's occluders are the plan's, whatever the view")


func test_a_map_without_rooms_has_the_cut_off() -> void:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	var view := RoomView.create(doc)
	add_child_autofree(view)
	view.rebuild()
	assert_eq(view.cut(), Vector4.ZERO, "the room cut published is off")
	assert_eq(view.get_node("Walls").get_child_count(), 0)
