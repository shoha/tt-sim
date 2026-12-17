extends GutTest
## The enclosed floor's pure parts (docs/systems/rooms.md): RoomPlan.derive (overlapping rooms
## join, a corridor cuts a doorway of its mouth less the piers, clamped, a placed doorway follows
## its room), the point queries, MapRoomIO's round trip and refusals, RoomCarve's kernels and
## rasters, and RoomGround's room cut over a rock block. No scene tree.


func _plan() -> RoomPlan:
	var p := RoomPlan.new()
	p.board = Rect2(-40, -40, 80, 80)
	return p


func test_overlapping_rooms_join_into_one_group() -> void:
	var p := _plan()
	p.rooms.append(RoomPlan.rect_room(1, Rect2(0, 0, 10, 8)))
	p.rooms.append(RoomPlan.rect_room(2, Rect2(8, 2, 6, 4), "planks", "plaster"))
	p.rooms.append(RoomPlan.rect_room(3, Rect2(-20, -20, 5, 5)))
	var groups := p.groups()
	assert_eq(groups.size(), 2, "the two overlapping rooms are one group")
	var joined: Dictionary = groups[0] if (groups[0]["rooms"] as Array).size() == 2 else groups[1]
	assert_eq(joined["wall"], "masonry", "the group takes the first room's wall")
	assert_almost_eq(absf(RoomPlan.area(joined["outline"])), 80.0 + 24.0 - 8.0, 0.01, "the union")
	var d := p.derive()
	var closed := (d["runs"] as Array).filter(func(r: Dictionary) -> bool: return r["closed"])
	assert_eq(closed.size(), 2, "one closed wall run per group")
	assert_eq((d["holes"] as Array).size(), 2, "one ink hole per group")
	assert_gt((d["ink"] as PackedVector2Array).size(), 0, "the ink around them")


## The doorways of the room's run when a corridor of `width` leaves its east wall.
func _doors(width: float) -> Array:
	var p := _plan()
	p.rooms.append(RoomPlan.rect_room(1, Rect2(0, 0, 10, 8)))
	var line := PackedVector2Array([Vector2(10, 4), Vector2(20, 4)])
	p.corridors.append(RoomPlan.corridor(2, line, width))
	for run: Dictionary in p.derive()["runs"]:
		if run["closed"]:
			return run["openings"]
	return []


func test_a_corridor_cuts_a_doorway_of_its_mouth_less_the_piers() -> void:
	# The mouth is the corridor's width plus 0.1 m each side (a corridor ending on the wall opens it).
	var doors := _doors(3.0)
	assert_eq(doors.size(), 1, "one doorway")
	assert_almost_eq(float(doors[0]["width"]), 3.2 - RoomPlan.MOUTH_PIERS_M, 0.01, "mouth less piers")
	assert_almost_eq(float(doors[0]["at"]), 10.0 + 4.0, 0.01, "at the corridor's middle")
	var wide := _doors(6.0)
	assert_eq(float(wide[0]["width"]), RoomPlan.DOOR_WIDTH.y, "clamped to 3.0 m")
	var narrow := _doors(1.4)
	var expected := RoomPlan.DOOR_WIDTH.x + 0.1
	assert_almost_eq(float(narrow[0]["width"]), expected, 0.01, "1.6 m mouth: 0.7 m")
	assert_eq(_doors(1.0).size(), 0, "a mouth under 1.5 m opens no doorway")


func test_corridor_walls_are_its_sides_and_its_floor_is_outside_the_room() -> void:
	var p := _plan()
	p.rooms.append(RoomPlan.rect_room(1, Rect2(0, 0, 10, 8)))
	p.corridors.append(RoomPlan.corridor(2, PackedVector2Array([Vector2(5, 4), Vector2(20, 4)])))
	var d := p.derive()
	var open := (d["runs"] as Array).filter(func(r: Dictionary) -> bool: return not r["closed"])
	assert_eq(open.size(), 1, "one wall line round the sides and the dead end; the mouth is open")
	assert_eq((open[0]["points"] as PackedVector2Array).size(), 4, "three sides")
	assert_eq((d["floors"] as Array).size(), 2, "the room's floor and the corridor's outside it")
	assert_eq((d["holes"] as Array).size(), 1, "room and corridor are one hole")


func test_a_placed_doorway_follows_its_room() -> void:
	var p := _plan()
	var room := RoomPlan.rect_room(1, Rect2(0, 0, 10, 8))
	(room["openings"] as Array).append(RoomPlan.opening(Vector2(5, 0)))
	p.rooms.append(room)
	var before: Array = p.derive()["runs"][0]["openings"]
	assert_eq(before.size(), 1)
	assert_almost_eq(float(before[0]["at"]), 5.0, 0.01, "5 m along the run")
	var delta := Vector2(3, -2)
	var outline: PackedVector2Array = room["outline"]
	for k in outline.size():
		outline[k] += delta
	room["outline"] = outline
	room["openings"][0]["at_xz"] += delta
	var after: Array = p.derive()["runs"][0]["openings"]
	assert_almost_eq(float(after[0]["at"]), 5.0, 0.01, "still 5 m along the moved run")


func test_point_queries() -> void:
	var p := _plan()
	p.base_y = 2.0
	p.rooms.append(RoomPlan.rect_room(1, Rect2(0, 0, 10, 8)))
	p.corridors.append(RoomPlan.corridor(2, PackedVector2Array([Vector2(10, 4), Vector2(20, 4)])))
	assert_true(p.is_inside(Vector2(5, 4)), "in the room")
	assert_true(p.is_inside(Vector2(15, 4)), "in the corridor")
	assert_false(p.is_inside(Vector2(15, 7)), "in the rock")
	assert_eq(p.floor_below(Vector2(5, 4)), 2.0, "the base under a room")
	assert_true(is_nan(p.floor_below(Vector2(-5, -5))), "none in the rock")
	assert_eq(p.room_at(Vector2(5, 4)), 0)
	assert_eq(p.room_at(Vector2(15, 4)), -1, "a corridor is not a room")
	assert_eq(p.floor_span(), Vector2(2.0, 5.0), "base and ceiling")


func test_the_plan_round_trips_through_its_json() -> void:
	var p := _plan()
	p.base_y = 1.5
	p.ceiling_m = 4.0
	var room := RoomPlan.rect_room(1, Rect2(0, 0, 10, 8), "planks", "plaster")
	(room["openings"] as Array).append(RoomPlan.opening(Vector2(5, 0), 1.4))
	p.rooms.append(room)
	p.corridors.append(RoomPlan.corridor(2, PackedVector2Array([Vector2(10, 4), Vector2(20, 4)])))
	p.rock_ids = {0: 5, 1: 6}
	p.cut_ids = {0: 9}
	var text := JSON.stringify(MapRoomIO.plan_json(p), "", false, true)
	var back: Variant = MapRoomIO.plan_from(JSON.parse_string(text), Vector2(80, 80))
	assert_true(back is RoomPlan, "it reads back (%s)" % [back])
	if not back is RoomPlan:
		return
	assert_eq(JSON.stringify(MapRoomIO.plan_json(back), "", false, true), text, "byte for byte")
	assert_eq((back as RoomPlan).rock_ids, p.rock_ids)
	assert_eq((back as RoomPlan).rooms[0]["openings"][0]["at_xz"], Vector2(5, 0))


func test_the_reader_refuses_a_broken_plan() -> void:
	var p := _plan()
	p.rooms.append(RoomPlan.rect_room(1, Rect2(0, 0, 10, 8)))
	p.corridors.append(RoomPlan.corridor(2, PackedVector2Array([Vector2(10, 4), Vector2(20, 4)])))
	var good := MapRoomIO.plan_json(p)
	assert_true(MapRoomIO.plan_from(good, Vector2(80, 80)) is RoomPlan)
	var cases: Array[Callable] = [
		func(d: Dictionary) -> void: d["rooms"][0]["wall"] = "glass",
		func(d: Dictionary) -> void: d["corridors"][0]["id"] = 1,
		func(d: Dictionary) -> void: d["rooms"][0]["outline"][0] = [900, 0],
		func(d: Dictionary) -> void: d["rooms"][0]["outline"] = [[0, 0], [1, 1]],
		func(d: Dictionary) -> void: d["floor"]["ceiling_m"] = 0.0,
		func(d: Dictionary) -> void: d["floor"] = null,
		func(d: Dictionary) -> void: d["corridors"][0]["width"] = "wide",
		func(d: Dictionary) -> void: d["rock"] = [[0, 1], [0, 2]],
		func(d: Dictionary) -> void: d["version"] = 2,
	]
	for k in cases.size():
		var bad: Dictionary = good.duplicate(true)
		cases[k].call(bad)
		assert_true(MapRoomIO.plan_from(bad, Vector2(80, 80)) is String, "case %d refused" % k)
	assert_true(MapRoomIO.plan_from("x", Vector2(80, 80)) is String, "not an object")


func test_a_live_rooms_edit_is_read_as_untrusted_input() -> void:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	var p := _plan()
	p.rooms.append(RoomPlan.rect_room(1, Rect2(0, 0, 4, 4)))
	var good := MapRoomIO.plan_json(p)
	var op := {"v": LiveEditCodec.VERSION, "kind": "rooms", "args": [good], "redo": true}
	var read := LiveEditCodec.decode(LiveEditCodec.encode(op), doc)
	assert_eq(read.problem, "", "a good plan is read")
	assert_eq(read.op.args[0], good, "rebuilt as it was")
	op.args = [{}]
	assert_eq(LiveEditCodec.decode(LiveEditCodec.encode(op), doc).problem, "", "no floor")
	var bad := good.duplicate(true)
	bad["rooms"][0]["outline"][1] = [500, 0]
	op.args = [bad]
	assert_ne(LiveEditCodec.decode(LiveEditCodec.encode(op), doc).problem, "", "off the map")


func test_a_document_without_a_floor_writes_no_entry() -> void:
	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass", "v", 3)
	var entries := {}
	MapRoomIO.serialize(doc, entries)
	assert_eq(entries, {}, "no rooms.json")
	assert_eq(MapRoomIO.problem(doc), "")
	var p := _plan()
	p.rooms.append(RoomPlan.rect_room(1, Rect2(0, 0, 4, 4)))
	doc.rooms = p
	MapRoomIO.serialize(doc, entries)
	assert_true(entries.has(MapRoomIO.ENTRY), "a floor writes its entry")
	assert_eq(MapDocumentIO.ROOMS_ENTRY, MapRoomIO.ENTRY)


func test_carve_kernels_and_rasters() -> void:
	var c := RoomCarve.for_grid(Vector2i(129, 97), Vector2(32, 24))
	assert_eq(c.tiles(), Vector2i(3, 2))
	c.fill(3.0)
	assert_eq(c.height_at(Vector2(0, 0)), 3.0, "the block")
	var r := c.carve_box(Vector2(0, 0), Vector2(2, 1), 0.0, false, 3.0)
	assert_eq(c.height_at(Vector2(1.5, 0.5)), 0.0, "carved inside the box")
	assert_eq(c.height_at(Vector2(2.5, 0.0)), 3.0, "rock beside it")
	assert_true(r.has_point(Vector2i(64, 48)), "the rect it touched holds its centre")
	c.carve_box(Vector2(0, 0), Vector2(0.5, 0.5), 0.0, true, 3.0)
	assert_eq(c.height_at(Vector2(0, 0)), 3.0, "filled back")
	c.carve_soft(Vector2(-8, 4), 2.0, 0.0, false, 3.0, 4)
	assert_lt(absf(c.height_at(Vector2(-8, 4))), RoomCarve.FLOOR_BUMP_M + 0.001, "a cave floor")
	assert_eq(c.height_at(Vector2(-8, 7)), 3.0, "rock past its radius")
	var copy := RoomCarve.for_grid(c.size, Vector2(32, 24))
	for t in c.all_tiles():
		assert_true(copy.load_raster(c.raster(t)), "tile %d reads back" % t)
	for t in c.all_tiles():
		assert_eq(copy.raster(t), c.raster(t), "tile %d is the same" % t)
	var other := RoomCarve.for_grid(Vector2i(65, 65), Vector2(10, 10))
	assert_false(other.load_raster(c.raster(0)), "another grid's raster is refused")


func test_the_room_cut_lowers_the_rock_to_the_floor_inside_the_holes() -> void:
	var c := RoomCarve.for_grid(Vector2i(129, 97), Vector2(32, 24))
	c.fill(3.0)
	var p := _plan()
	p.rooms.append(RoomPlan.rect_room(1, Rect2(-2, -2, 4, 4)))
	var cuts := RoomGround.cut_rasters(p, c)
	assert_eq(cuts.size(), 2, "the room straddles the edge of two tiles")
	var cut :=RoomCarve.for_grid(c.size, Vector2(32, 24))
	for t: int in cuts:
		cut.load_raster(cuts[t])
	assert_eq(c.height_at(Vector2(0, 0)) + cut.height_at(Vector2(0, 0)), 0.0, "the floor inside")
	assert_eq(cut.height_at(Vector2(2.2, 0)), -3.0, "the hole reaches the wall's half thickness")
	assert_eq(cut.height_at(Vector2(2.5, 0)), 0.0, "rock past the wall")
