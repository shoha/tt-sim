extends GutTest
## The Rooms tool (docs/systems/rooms.md "The tool"): which gesture a press starts by what lies
## under it (RoomGesture, pure), and on the terrain core (TerraRig.over) the held drag
## (RoomEditor.begin_held, hold, release_held, cancel_held) driven through RoomBrush as the brush
## drives it: a drag of many steps is one history entry with one "rooms" live op, an Escape leaves
## the document byte-equal, a move past the map's edge clamps (no refusal), undo after a drag
## restores the plan and the room cut, delete and its undo, "Fill the map with rock" as one entry,
## and a room drawn on the host reaching a peer through bytes. Pure: the edge clamps, a right
## click never deletes, scatter rows are cleared off the rock. Prints what one step costs on a
## map of ten rooms.

## How close a derived height must be to the floor or the rock's top (m).
const TOLERANCE_M := 0.02

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	TerraRig.free_all(_rigs)


## A flat 30-cell map on the core with a filled floor, settled; null (pending) without the
## native library.
func _floor_rig() -> TerraRig:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return null
	var doc := MapDocument.create_flat(Vector2i(30, 30), "grass", "v", 9)
	var rig := await TerraRig.over(self, doc)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the map loads")
	var base := rig.session().height_at(0.0, 0.0)
	assert_true(rig.editor.rooms.start_floor(base), "the floor starts")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the rock lands")
	return rig


func _state(rig: TerraRig) -> Dictionary:
	return {
		"plan": RoomEditor.json_of(rig.doc.rooms as RoomPlan),
		"doc": (rig.doc.terra as TerraDoc).digest_for(rig.doc),
		"digests": rig.digests(),
	}


## A plan of two rooms and a corridor between them.
func _plan() -> RoomPlan:
	var p := RoomPlan.new()
	p.board = Rect2(-20, -20, 40, 40)
	p.rooms.append(RoomPlan.rect_room(1, Rect2(-8, -3, 6, 6)))
	p.rooms.append(RoomPlan.rect_room(2, Rect2(4, -3, 6, 6)))
	p.corridors.append(RoomPlan.corridor(3, PackedVector2Array([Vector2(-2, 0), Vector2(4, 0)])))
	return p


# ============================================================================
# Gesture picking (pure)
# ============================================================================


func test_what_lies_under_a_press() -> void:
	var p := _plan()
	assert_eq(RoomGesture.pick(p, Vector2(-12, 8))["under"], RoomGesture.ROCK, "rock")
	var edge := RoomGesture.pick(p, Vector2(-5, -2.7))
	assert_eq(edge["under"], RoomGesture.EDGE, "near a wall: its edge")
	assert_eq(edge["id"], 1)
	assert_eq(RoomGesture.pick(p, Vector2(-6.5, 1))["under"], RoomGesture.ROOM, "its floor")
	var grip := RoomGesture.pick(p, Vector2(-5, 0.3))
	assert_eq(grip["under"], RoomGesture.GRIP, "the middle: its grip")
	assert_eq(grip["id"], 1)
	var corridor := RoomGesture.pick(p, Vector2(1, 0))
	assert_eq(corridor["under"], RoomGesture.CORRIDOR, "between the rooms: the corridor")
	assert_eq(corridor["id"], 3)


## Floor draws a corridor and the grip moves, with or without a pick: no hidden mode.
func test_which_gesture_a_press_starts() -> void:
	var p := _plan()
	var cases := [
		[Vector2(-12, 8), RoomGesture.NEW_ROOM, RoomGesture.DESELECT],
		[Vector2(-5, -2.7), RoomGesture.RESIZE, RoomGesture.DOOR],
		[Vector2(-6.5, 1), RoomGesture.NEW_CORRIDOR, RoomGesture.SELECT],
		[Vector2(-5, 0), RoomGesture.MOVE, RoomGesture.SELECT],
		[Vector2(1, 0), RoomGesture.NEW_CORRIDOR, RoomGesture.SELECT],
	]
	for c: Array in cases:
		var g := RoomGesture.begin(p, c[0], "masonry")
		assert_eq(g.kind, c[1], "drag at %s" % c[0])
		assert_eq(g.click, c[2], "click at %s" % c[0])


## A room drawn as far as the tool allows into each corner of the board keeps at least
## ROCK_MARGIN_M of rock between its wall's outer face and the block's side (BLOCK_RIM_M inside
## the board) on all four edges, for either wall style.
func test_a_carve_keeps_a_rock_margin_at_every_edge() -> void:
	var p := _plan()
	for wall: String in RoomPlan.WALLS:
		var half_wall := float(RoomPlan.THICKNESS[wall]) * 0.5
		var side := p.board.grow(-RoomGesture.BLOCK_RIM_M)
		for corner: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
			var press := corner * 10.0
			var g := RoomGesture.begin(p, press, wall)
			var drawn: RoomPlan = g.plan_at(corner * 200.0)
			assert_true(g.clamped, "%s %s: clamped" % [wall, corner])
			var box := RoomGesture.box_of(drawn.rooms[-1]["outline"]).grow(half_wall)
			var gaps := [
				box.position.x - side.position.x,
				box.position.y - side.position.y,
				side.end.x - box.end.x,
				side.end.y - box.end.y,
			]
			for gap: float in gaps:
				assert_gte(gap, RoomGesture.ROCK_MARGIN_M - 0.001, "%s %s: rock" % [wall, corner])
			assert_almost_eq(
				minf(minf(gaps[0], gaps[1]), minf(gaps[2], gaps[3])),
				RoomGesture.ROCK_MARGIN_M,
				0.001,
				"%s %s: as far as the tool allows" % [wall, corner]
			)


## A drawn room and a drawn corridor take the floor the press names (the place's own), and
## "flagstone" when none is named.
func test_a_drawn_room_takes_the_places_floor() -> void:
	var p := _plan()
	var g := RoomGesture.begin(p, Vector2(12, 10), "masonry", "crypt_slab")
	assert_eq(String(g.plan_at(Vector2(15, 13)).rooms[-1]["surface"]), "crypt_slab")
	var c := RoomGesture.begin(p, Vector2(-6.5, 1), "masonry", "crypt_slab")
	assert_eq(String(c.plan_at(Vector2(-12, 1)).corridors[-1]["surface"]), "crypt_slab")
	var plain := RoomGesture.begin(p, Vector2(12, 10), "masonry")
	assert_eq(String(plain.plan_at(Vector2(15, 13)).rooms[-1]["surface"]), "flagstone")


## A drag past the board's edge stops at it: a drawn room, a moved room and a corridor's end stay
## inset() inside the board, and the plan is one the model takes.
func test_the_edge_clamps_instead_of_refusing() -> void:
	var p := _plan()
	var inner := RoomGesture.inner(p.board)
	var drawn := RoomGesture.begin(p, Vector2(12, 10), "masonry")
	var room: Dictionary = drawn.plan_at(Vector2(35, 15)).rooms[2]
	assert_true(drawn.clamped, "drawn past the edge: clamped")
	assert_eq(RoomGesture.box_of(room["outline"]), Rect2(12, 10, inner.end.x - 12, 5), "to the edge")
	var move := RoomGesture.begin(p, Vector2(7, 0), "masonry")
	assert_eq(move.kind, RoomGesture.MOVE)
	var moved: RoomPlan = move.plan_at(Vector2(60, 0))
	assert_true(move.clamped, "moved past the edge: clamped")
	assert_eq(RoomGesture.box_of(moved.rooms[1]["outline"]).end.x, inner.end.x, "stops at it")
	assert_true(MapRoomIO.plan_from(RoomEditor.json_of(moved), p.board.size) is RoomPlan, "valid")
	var resize := RoomGesture.begin(p, Vector2(10, 1), "masonry")
	assert_eq(resize.kind, RoomGesture.RESIZE)
	var grown: RoomPlan = resize.plan_at(Vector2(80, 1))
	assert_eq(RoomGesture.box_of(grown.rooms[1]["outline"]).end.x, inner.end.x, "a wall stops too")
	var corridor := RoomGesture.begin(p, Vector2(-6.5, 1), "masonry")
	var line: PackedVector2Array = corridor.plan_at(Vector2(-90, 1)).corridors[1]["points"]
	assert_gte(line[1].x, inner.position.x, "a corridor's end stays on the map")


## Scatter rows on standing rock and on the board's rim are cleared; rows in a room's hole stay.
func test_scatter_keeps_off_the_rock() -> void:
	var carve := RoomCarve.for_grid(Vector2i(41, 41), Vector2(40, 40))
	carve.fill(3.0)
	var hole := RoomPlan.rect_outline(Rect2(-4, -4, 8, 8))
	var keep := {"holes": [hole], "rock": carve, "inner": Rect2(-19.5, -19.5, 39, 39)}
	var rows := PackedFloat32Array()
	for at: Vector2 in [Vector2(0, 1), Vector2(10, 10), Vector2(19.8, 0)]:
		var row := PackedFloat32Array()
		row.resize(MapDocument.ROW_STRIDE)
		row[0] = at.x
		row[2] = at.y
		rows.append_array(row)
	var kept: Dictionary = RoomGround.off_rock(keep, {"grass": rows})
	var flat: PackedFloat32Array = kept["grass"]
	assert_eq(flat.size(), MapDocument.ROW_STRIDE, "one row left")
	assert_eq(Vector2(flat[0], flat[2]), Vector2(0, 1), "the one in the room")
	assert_eq(RoomGround.off_rock({}, {"grass": rows})["grass"], rows, "no floor: untouched")


## A right click lets a Rooms selection go and never deletes; Delete still removes.
func test_right_click_never_deletes() -> void:
	var right := InputEventMouseButton.new()
	right.button_index = MOUSE_BUTTON_RIGHT
	right.pressed = true
	var rooms := RoomBrush.new()
	assert_false(rooms.right_click_removes())
	var action := BrushTool.decide(right, true, false, true, true, false, false)
	assert_eq(action, BrushTool.Action.CANCEL, "over the picked room: lets it go")
	var other := BrushTool.decide(right, true, false, true, true, false, true)
	assert_eq(other, BrushTool.Action.REMOVE, "another tool's right click still removes")
	var delete := InputEventKey.new()
	delete.keycode = KEY_DELETE
	delete.pressed = true
	assert_eq(BrushTool.decide(delete, true, false, true, true, false, false), BrushTool.Action.REMOVE)


func test_shapes_a_drag_makes() -> void:
	var p := _plan()
	var g := RoomGesture.begin(p, Vector2(-15, 8), "plaster")
	var drawn := g.plan_at(Vector2(-10.2, 12.1))
	assert_eq(drawn.rooms.size(), 3, "a new room")
	assert_eq(drawn.rooms[2]["wall"], "plaster", "in the picked style")
	assert_eq(drawn.rooms[2]["outline"], RoomPlan.rect_outline(Rect2(-15, 8, 5, 4)), "snapped")
	assert_eq(p.rooms.size(), 2, "the press's plan is left alone")
	assert_eq(RoomGesture.drawn_rect(Vector2.ZERO, Vector2(0.5, 0.5)).size, Vector2(2, 2), "least")
	var line := RoomGesture.corridor_line(Vector2(0, 0), Vector2(5, 1.5))
	assert_eq(line, PackedVector2Array([Vector2(0, 0), Vector2(5, 0)]), "along the nearer axis")
	assert_true(RoomGesture.corridor_line(Vector2.ZERO, Vector2(0.5, 0)).is_empty(), "too short")
	var room: Dictionary = p.rooms[0]
	room["openings"] = [RoomPlan.opening(Vector2(-8, 0))]
	var e := 3  # (-8, 3) to (-8, -3): the west wall
	var grown := RoomGesture.resized(room, e, Vector2(-2, 0.3))
	assert_eq((grown["outline"] as PackedVector2Array)[3], Vector2(-10, 3), "the west wall out")
	assert_eq(grown["openings"][0]["at_xz"], Vector2(-10, 0), "its doorway with it")
	var shrunk := RoomGesture.resized(room, e, Vector2(20, 0))
	assert_eq((shrunk["outline"] as PackedVector2Array)[3].x, -4.0, "never under 2 m wide")
	var moved := RoomGesture.moved(room, Vector2(1, 2))
	assert_eq(moved["openings"][0]["at_xz"], Vector2(-7, 2), "a move takes the doorways")
	var opened := RoomGesture.toggled_door(p.rooms[1], 0, Vector2(7.2, -3.3))
	assert_eq((opened["openings"] as Array).size(), 1, "a click on a wall opens a doorway")
	var closed := RoomGesture.toggled_door(opened, 0, Vector2(7.0, -3.1))
	assert_eq((closed["openings"] as Array).size(), 0, "and again closes it")
	var tiny := RoomPlan.rect_room(9, Rect2(0, 0, 2, 2))
	assert_true(RoomGesture.toggled_door(tiny, 0, Vector2(1, 0)).is_empty(), "too short a wall")


func test_refusals_read_in_plain_words() -> void:
	var off := RoomGesture.refusal_text("a room: a point is not a number or is off the map")
	assert_true(off.begins_with("A room has to stay on the map"), off)
	assert_eq(RoomGesture.refusal_text(""), "")


# ============================================================================
# The held drag on the core
# ============================================================================


## Drags `brush` on `rig` from map point `a` to `b` in `steps` steps, as the brush's frames do,
## letting each step's derive settle first; ends with a release unless `release` is false.
func _drag(
	rig: TerraRig, brush: RoomBrush, a: Vector2, b: Vector2, steps: int, release := true
) -> Array[int]:
	var cost: Array[int] = []
	assert_true(brush.begin_at(rig.editor, a), "the press")
	for k in steps:
		var at := a.lerp(b, float(k + 1) / steps)
		brush.drag_to(rig.editor, at, true)
		cost.append(rig.editor.rooms.last_hold_usec)
		await TerraRig.settle(get_tree(), [rig])
	if release:
		brush.finish_at(rig.editor, b)
	return cost


func test_a_drag_is_one_entry_and_one_live_op_and_undoes_exactly() -> void:
	var rig := await _floor_rig()
	if rig == null:
		return
	var rooms := rig.editor.rooms
	for k in 9:
		var at := Vector2(-12 + (k % 3) * 9, -12 + (k / 3) * 9)
		assert_gt(rooms.add_room(RoomPlan.rect_room(0, Rect2(at, Vector2(5, 4)))), 0, "room %d" % k)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "nine rooms land")
	var entries: Array[Dictionary] = []
	rig.history.recorded.connect(func(entry: Dictionary) -> void: entries.append(entry))
	var before := _state(rig)
	var undos := rig.history.undo_count()
	var brush := RoomBrush.new()
	var cost := await _drag(rig, brush, Vector2(-13.5, 9), Vector2(-6.5, 13.5), 14)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the release lands")
	assert_eq(rig.history.undo_count(), undos + 1, "one history entry")
	assert_eq(entries.size(), 1, "one recorded entry")
	var kinds := LiveEditCodec.ops_of(entries[0], rig.editor).map(
		func(op: Dictionary) -> String: return op["kind"]
	)
	assert_eq(kinds.count("rooms"), 1, "one rooms op (%s)" % [kinds])
	assert_eq(kinds.count("terra"), 1, "one terra op")
	var plan := rig.doc.rooms as RoomPlan
	assert_eq(plan.rooms.size(), 10, "the tenth room")
	assert_almost_eq(rig.session().height_at(-10, 11), plan.base_y, TOLERANCE_M, "its floor is cut")
	var after := _state(rig)
	cost.sort()
	var median := cost[cost.size() / 2]
	gut.p("one held step on ten rooms: median %d us, worst %d us" % [median, cost.back()])
	assert_lt(median, TimingBudget.limit(13000), "a step under a frame")
	rig.history.undo()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the undo lands")
	assert_eq(_state(rig), before, "undo restores the plan and the cut exactly")
	assert_almost_eq(
		rig.session().height_at(-10, 11), plan.base_y + plan.ceiling_m, TOLERANCE_M, "rock again"
	)
	rig.history.redo()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the redo lands")
	assert_eq(_state(rig), after, "redo puts it back")


func test_escape_leaves_the_document_as_it_was_and_the_edge_clamps() -> void:
	var rig := await _floor_rig()
	if rig == null:
		return
	assert_gt(rig.editor.rooms.add_room(RoomPlan.rect_room(0, Rect2(-4, -4, 6, 6))), 0)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "a room lands")
	var before := _state(rig)
	var plan_object := rig.doc.rooms
	var undos := rig.history.undo_count()
	var brush := RoomBrush.new()
	await _drag(rig, brush, Vector2(8, 8), Vector2(13, 12), 6, false)
	assert_eq((rig.doc.rooms as RoomPlan).rooms.size(), 2, "the drag shows its room")
	brush.cancel_press(rig.editor)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the cancel lands")
	assert_eq(_state(rig), before, "Escape: byte-equal")
	assert_same(rig.doc.rooms, plan_object, "the plan object from before")
	assert_eq(rig.history.undo_count(), undos, "and no entry")
	# A move by the grip past the map's edge clamps: no refusal, the room ends inside the map.
	await _drag(rig, brush, Vector2(-1, -1), Vector2(-60, -1), 6, false)
	assert_eq(brush.refusal, "", "the edge clamps, it does not refuse")
	assert_true(brush.finish_at(rig.editor, Vector2(-60, -1)), "the release keeps the move")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the move lands")
	var o: PackedVector2Array = (rig.doc.rooms as RoomPlan).rooms[0]["outline"]
	var half := rig.doc.extent_m() * 0.5
	for q in o:
		assert_lte(absf(q.x), half.x - RoomGesture.inset() + 0.001, "inside the map")
	assert_almost_eq(
		RoomGesture.box_of(o).position.x, -half.x + RoomGesture.inset(), 0.5, "at the west edge"
	)
	assert_eq(rig.history.undo_count(), undos + 1, "one entry")


func test_click_select_delete_and_undo() -> void:
	var rig := await _floor_rig()
	if rig == null:
		return
	var id := rig.editor.rooms.add_room(RoomPlan.rect_room(0, Rect2(-4, -4, 6, 6)))
	assert_true(await TerraRig.settle(get_tree(), [rig]), "a room lands")
	var before := _state(rig)
	var brush := RoomBrush.new()
	assert_true(brush.begin_at(rig.editor, Vector2(-1, -1)))
	assert_false(brush.finish_at(rig.editor, Vector2(-1, -1)), "a click picks, changes nothing")
	assert_eq(brush.selected, id, "picked")
	assert_true(brush.begin_at(rig.editor, Vector2(-1, -4.2)))
	assert_true(brush.finish_at(rig.editor, Vector2(-1, -4.2)), "a click on a wall opens a door")
	var room: Dictionary = (rig.doc.rooms as RoomPlan).rooms[0]
	assert_eq((room["openings"] as Array).size(), 1, "one doorway")
	assert_true(brush.set_style(rig.editor, "plaster"), "restyled at once")
	assert_eq((rig.doc.rooms as RoomPlan).rooms[0]["wall"], "plaster")
	assert_true(brush.delete_selected(rig.editor), "deleted")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the delete lands")
	assert_eq((rig.doc.rooms as RoomPlan).rooms.size(), 0, "gone")
	assert_eq(brush.selected, -1, "nothing picked")
	assert_almost_eq(rig.session().height_at(-1, -1), rig.doc.rooms.base_y + 3.0, TOLERANCE_M)
	for k in 3:
		rig.history.undo()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the undos land")
	assert_eq(_state(rig), before, "undo brings the room back as it was")


func test_starting_a_floor_is_one_entry() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await TerraRig.over(self, MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9))
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the map loads")
	var undos := rig.history.undo_count()
	assert_true(rig.editor.rooms.start_floor(RoomsTool.floor_base(rig.editor)), "started")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the rock lands")
	assert_eq(rig.history.undo_count(), undos + 1, "one undo step")
	assert_false((rig.doc.rooms as RoomPlan).rock_ids.is_empty(), "filled with rock")
	assert_false(rig.editor.rooms.start_floor(0.0), "a second is refused")
	rig.history.undo()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the undo lands")
	assert_eq(rig.doc.rooms, null, "no floor again")


func test_a_room_drawn_on_the_host_reaches_a_peer() -> void:
	var host := await _floor_rig()
	var peer := await _floor_rig()
	if host == null or peer == null:
		return
	assert_eq(_state(peer), _state(host), "both start alike")
	var entries: Array[Dictionary] = []
	host.history.recorded.connect(func(entry: Dictionary) -> void: entries.append(entry))
	var queue := LiveEditCodec.Queue.new(peer.editor)
	await _drag(host, RoomBrush.new(), Vector2(-6, -6), Vector2(2, 1), 8)
	assert_true(await TerraRig.settle(get_tree(), [host]), "the host lands")
	assert_eq(entries.size(), 1, "one entry")
	for op in LiveEditCodec.ops_of(entries[0], host.editor):
		assert_eq(queue.push(LiveEditCodec.encode(op)), "", "the peer reads it")
	assert_true(await TerraRig.settle(get_tree(), [host, peer], queue), "both land")
	assert_eq(_state(peer), _state(host), "the peer has the room and its cut")
	assert_eq((peer.doc.rooms as RoomPlan).rooms.size(), 1)
