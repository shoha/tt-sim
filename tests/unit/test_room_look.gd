extends GutTest

## RoomLook (docs/systems/rooms.md "The look"): the cut from a floor, the walls' height and cache
## key, the runs broken by carved rock, and the light's occluders from a plan and from the rock.


func _plan() -> RoomPlan:
	var p := RoomPlan.new()
	p.base_y = 2.0
	p.rooms.append(RoomPlan.rect_room(1, Rect2(-10, -4, 8, 8)))
	p.rooms.append(RoomPlan.rect_room(2, Rect2(6, -4, 8, 8)))
	p.corridors.append(RoomPlan.corridor(3, PackedVector2Array([Vector2(-3, 0), Vector2(7, 0)])))
	return p


func test_the_cut_stands_at_the_stub() -> void:
	var p := _plan()
	var stub := Vector4(5.0, 2.0 + RoomLook.STUB_M, 1.0, 0.0)
	assert_eq(RoomLook.cut_of(p.floor_span()), stub)
	assert_eq(RoomLook.cut_of(p.floor_span(), 1.4), Vector4(5.0, 3.4, 1.0, 0.0))
	assert_eq(RoomLook.cut_of(p.floor_span(), 9.0), Vector4(5.0, 5.0, 1.0, 0.0), "never above")


func test_a_wall_is_rebuilt_at_the_cut_and_never_below_the_stub() -> void:
	assert_eq(RoomLook.wall_height(3.0, 2.0, INF), 3.0)
	assert_almost_eq(RoomLook.wall_height(3.0, 2.0, 3.42), 1.4, 1e-6, "5 cm steps")
	assert_eq(RoomLook.wall_height(3.0, 2.0, 2.1), RoomLook.MIN_WALL_M)


func test_the_cache_key_names_the_run_and_its_height() -> void:
	var runs: Array = _plan().derive()["runs"]
	var a := RoomLook.cache_key(runs[0], 3.0)
	assert_eq(a, RoomLook.cache_key(_plan().derive()["runs"][0], 3.0), "same plan, same key")
	assert_ne(a, RoomLook.cache_key(runs[0], 1.4), "another height")
	assert_ne(a, RoomLook.cache_key(runs[1], 3.0), "another run")
	assert_false(a.contains("."), "a node name")
	var moved := _plan()
	moved.rooms[0]["outline"] = RoomPlan.rect_outline(Rect2(-10, -5, 8, 9))
	assert_ne(a, RoomLook.cache_key(moved.derive()["runs"][0], 3.0), "an edit changes it")


## True when a segment of `segs` crosses the segment from `a` to `b`.
func _crosses(segs: Array[PackedVector2Array], a: Vector2, b: Vector2) -> bool:
	for s in segs:
		if Geometry2D.segment_intersects_segment(a, b, s[0], s[1]) != null:
			return true
	return false


func test_the_walls_stop_light_except_at_their_doorways() -> void:
	var runs: Array = _plan().derive()["runs"]
	var segs := RoomLook.wall_occluders(runs)
	assert_gt(segs.size(), 8)
	for s in segs:
		assert_eq(s.size(), 2, "two-point segments")
	# Through the doorway the corridor opens in the first room's east wall: no occluder.
	assert_false(_crosses(segs, Vector2(-4, 0), Vector2(-1, 0)), "the doorway is open")
	# Through that wall beside the doorway: stopped.
	assert_true(_crosses(segs, Vector2(-4, 3), Vector2(-1, 3)), "the wall stops it")


func test_a_run_breaks_where_its_rock_was_carved() -> void:
	var run := {
		"points": PackedVector2Array([Vector2(0, 0), Vector2(10, 0)]),
		"closed": false,
		"wall": "masonry",
		"height": 3.0,
		"openings": [{"at": 8.0, "width": 1.0, "height": 2.1, "target": ""}],
		"key": 1,
	}
	var none := RoomLook.break_run(run, func(_p: Vector2) -> bool: return false)
	assert_eq(none.size(), 1)
	assert_eq(none[0], run, "nothing carved: the run itself")
	var cave := func(p: Vector2) -> bool: return p.x > 3.0 and p.x < 5.0
	var pieces := RoomLook.break_run(run, cave)
	assert_eq(pieces.size(), 2, "one gap, two pieces")
	var first: PackedVector2Array = pieces[0]["points"]
	var second: PackedVector2Array = pieces[1]["points"]
	assert_almost_eq(first[0].x, 0.0, 1e-4)
	assert_lt(first[first.size() - 1].x, 3.01)
	assert_gt(second[0].x, 4.99)
	assert_almost_eq(second[second.size() - 1].x, 10.0, 1e-4)
	assert_eq((pieces[0]["openings"] as Array).size(), 0)
	var moved: Array = pieces[1]["openings"]
	assert_eq(moved.size(), 1, "the doorway goes with its piece")
	assert_almost_eq(float(moved[0]["at"]), 8.0 - second[0].x, 0.26, "in the piece's measure")
	assert_ne(int(pieces[0]["key"]), int(pieces[1]["key"]))
	var all := RoomLook.break_run(run, func(_p: Vector2) -> bool: return true)
	assert_eq(all.size(), 0, "all carved: no wall")


func test_a_closed_run_broken_once_is_one_open_piece_round_its_start() -> void:
	var run := {
		"points": RoomPlan.rect_outline(Rect2(0, 0, 4, 4)),
		"closed": true,
		"wall": "masonry",
		"height": 3.0,
		"openings": [],
		"key": 2,
	}
	var cave := func(p: Vector2) -> bool: return p.y < 0.5 and p.x > 1.5 and p.x < 2.5
	var pieces := RoomLook.break_run(run, cave)
	assert_eq(pieces.size(), 1)
	var pts: PackedVector2Array = pieces[0]["points"]
	assert_false(pieces[0]["closed"])
	assert_gt(pts[0].x, 2.4, "starts after the gap")
	assert_lt(pts[pts.size() - 1].x, 1.6, "ends before it")
	assert_eq(pts.size(), 6, "both ends and the four corners")


func test_the_rock_outline_rings_a_carved_square() -> void:
	var height := func(p: Vector2) -> float: return 0.0 if Rect2(2, 2, 4, 4).has_point(p) else 3.0
	var segs := RoomLook.rock_outline(Rect2(0, 0, 8, 8), height, 1.5)
	assert_gt(segs.size(), 3)
	assert_lt(segs.size(), 60, "runs along a row are joined")
	assert_true(_crosses(segs, Vector2(4, 4), Vector2(4, 7.5)), "out of the room is stopped")
	assert_false(_crosses(segs, Vector2(3, 3), Vector2(5, 5)), "inside it is open")
