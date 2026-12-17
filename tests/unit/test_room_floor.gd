extends GutTest
## The enclosed floor on the terrain core (docs/systems/rooms.md), over a flat map with a terrain
## section (TerraRig.over): RoomEditor's operations stand the rock and carve the rooms out of it;
## every operation is one history entry whose undo and redo bring back the plan record and the
## ground digests exactly; a room moved off its place leaves full rock behind; a cave carved under
## a later room is still carved once the room is gone; the floor saves and reopens; and a peer
## following the host's ops through bytes ends with the same plan and digests. Saved under DIR,
## removed after each test.

const DIR := "user://_moods-rooms_/"
const PATH := DIR + "floor.ttmap"
## How close a derived height must be to the floor or the rock's top (m).
const TOLERANCE_M := 0.02

var _rigs: Array[TerraRig] = []


func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)


func after_each() -> void:
	TerraRig.free_all(_rigs)
	for file_name in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR + file_name)
	DirAccess.remove_absolute(DIR.trim_suffix("/"))


## A flat 20-cell map on the core, settled; null (pending) without the native library.
func _rig() -> TerraRig:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return null
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	var rig := await TerraRig.over(self, doc)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the map loads")
	return rig


## A floor made at the map's ground and filled with rock, settled. Returns the base.
func _filled(rig: TerraRig) -> float:
	var base := rig.session().height_at(0.0, 0.0)
	assert_true(rig.editor.rooms.make_floor(base), "the floor is made")
	assert_true(rig.editor.rooms.fill_rock(), "the rock is filled")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the rock lands")
	return base


func _height(rig: TerraRig, xz: Vector2) -> float:
	return rig.session().height_at(xz.x, xz.y)


## The state an undo or redo must bring back: the plan's JSON form and every digest.
func _state(rig: TerraRig) -> Dictionary:
	return {"plan": RoomEditor.json_of(rig.doc.rooms as RoomPlan), "digests": rig.digests()}


func test_rooms_carve_the_rock_and_every_operation_undoes_exactly() -> void:
	var rig := await _rig()
	if rig == null:
		return
	var rooms := rig.editor.rooms
	var base := rig.session().height_at(0.0, 0.0)
	var ids := {}
	var steps: Array[Callable] = [
		func() -> bool: return rooms.make_floor(base),
		func() -> bool: return rooms.fill_rock(),
		func() -> bool:
			ids.room = rooms.add_room(RoomPlan.rect_room(0, Rect2(-4, -4, 8, 8)))
			return ids.room > 0,
		func() -> bool: return rooms.move_room(ids.room, Vector2(6, 0)),
		func() -> bool:
			var r := RoomPlan.rect_room(ids.room, Rect2(2, -3, 7, 6), "planks", "plaster")
			return rooms.change_room(ids.room, r),
		func() -> bool:
			var line := PackedVector2Array([Vector2(9, 0), Vector2(13, 0), Vector2(13, 8)])
			ids.corridor = rooms.add_corridor(RoomPlan.corridor(0, line, 2.0))
			return ids.corridor > 0,
		func() -> bool:
			var line := PackedVector2Array([Vector2(9, 0), Vector2(13, 0), Vector2(13, 10)])
			return rooms.change_corridor(ids.corridor, RoomPlan.corridor(0, line, 2.5)),
		func() -> bool: return rooms.add_opening(ids.room, RoomPlan.opening(Vector2(5, -3))),
		func() -> bool: return rooms.change_opening(ids.room, 0, RoomPlan.opening(Vector2(6, -3), 1.6)),
		func() -> bool: return rooms.delete_opening(ids.room, 0),
		func() -> bool: return rooms.carve_cave(Vector2(-8, 6), 2.0, 3),
		func() -> bool: return rooms.carve_box(Vector2(-8, -8), Vector2(1.5, 1.5)),
		func() -> bool: return rooms.carve_box(Vector2(-8, -8), Vector2(0.5, 0.5), true),
		func() -> bool: return rooms.delete_corridor(ids.corridor),
		func() -> bool: return rooms.delete_room(ids.room),
		func() -> bool: return rooms.remove_floor(),
	]
	var states: Array[Dictionary] = [_state(rig)]
	for k in steps.size():
		var undos := rig.history.undo_count()
		assert_true(steps[k].call(), "step %d goes on (%s)" % [k, rooms.last_refusal])
		assert_true(await TerraRig.settle(get_tree(), [rig]), "step %d lands" % k)
		assert_eq(rig.history.undo_count(), undos + 1, "step %d is one history entry" % k)
		states.append(_state(rig))
		if k == 2:
			assert_almost_eq(_height(rig, Vector2(0, 0)), base, TOLERANCE_M, "the room's floor")
			assert_almost_eq(_height(rig, Vector2(8, 8)), base + 3.0, TOLERANCE_M, "the rock")
		if k == 3:
			assert_almost_eq(
				_height(rig, Vector2(-3, 0)), base + 3.0, TOLERANCE_M, "rock back where it was"
			)
			assert_almost_eq(_height(rig, Vector2(6, 0)), base, TOLERANCE_M, "the moved room")
	assert_eq(rig.doc.rooms, null, "the floor is gone")
	# The document's digest holds next_id, which the floor's rasters advanced; the ground does not.
	assert_eq(rig.digests().arrays, states[0]["digests"]["arrays"], "the ground as before the floor")
	for k in range(steps.size(), 0, -1):
		rig.history.undo()
		assert_true(await TerraRig.settle(get_tree(), [rig]), "undo %d lands" % k)
		assert_eq(_state(rig), states[k - 1], "undo of step %d restores it exactly" % (k - 1))
	for k in steps.size():
		rig.history.redo()
		assert_true(await TerraRig.settle(get_tree(), [rig]), "redo %d lands" % k)
		assert_eq(_state(rig), states[k + 1], "redo of step %d" % k)


func test_a_cave_under_a_later_room_stays_carved_once_the_room_is_gone() -> void:
	var rig := await _rig()
	if rig == null:
		return
	var base := await _filled(rig)
	var rooms := rig.editor.rooms
	var cave := Vector2(6, 6)
	assert_true(rooms.carve_cave(cave, 2.0, 1), "the cave is carved")
	var id := rooms.add_room(RoomPlan.rect_room(0, Rect2(3, 3, 7, 7)))
	assert_gt(id, 0, "the room is drawn over it")
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	assert_almost_eq(_height(rig, Vector2(8.5, 8.5)), base, TOLERANCE_M, "the room's floor")
	assert_true(rooms.delete_room(id), "the room is deleted")
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	var floor := _height(rig, cave) - base
	assert_lt(absf(floor), RoomCarve.FLOOR_BUMP_M + TOLERANCE_M, "the cave (%.3f m)" % floor)
	assert_almost_eq(_height(rig, Vector2(9.5, 9.5)), base + 3.0, TOLERANCE_M, "rock outside it")
	assert_almost_eq(RoomGround.standing_at(rig.doc, Vector2(9.5, 9.5)), 3.0, 0.001, "the query")


func test_the_floor_saves_and_reopens() -> void:
	var rig := await _rig()
	if rig == null:
		return
	await _filled(rig)
	var rooms := rig.editor.rooms
	var id := rooms.add_room(RoomPlan.rect_room(0, Rect2(-4, -4, 8, 8)))
	assert_true(rooms.add_opening(id, RoomPlan.opening(Vector2(0, -4))))
	var line := PackedVector2Array([Vector2(4, 0), Vector2(12, 0)])
	assert_gt(rooms.add_corridor(RoomPlan.corridor(0, line)), 0)
	assert_true(rooms.carve_cave(Vector2(-9, 9), 2.0, 2))
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	assert_eq(MapDocumentIO.write(rig.doc, PATH), OK)
	var opened := await TerraRig.open(self, PATH)
	assert_not_null(opened, "the map reopens")
	if opened == null:
		return
	_rigs.append(opened)
	assert_true(await TerraRig.settle(get_tree(), [opened]))
	assert_eq(_state(opened), _state(rig), "the same plan and digests")
	assert_eq(opened.history.undo_count(), 0, "the load mirrors nothing")
	assert_eq(RoomGround.mirror_change(opened.doc, opened.doc.rooms)["change"], {}, "in sync")


func test_a_peer_follows_the_floor_and_its_undo() -> void:
	var host := await _rig()
	var peer := await _rig()
	if host == null or peer == null:
		return
	var entries: Array[Dictionary] = []
	host.history.recorded.connect(func(entry: Dictionary) -> void: entries.append(entry))
	var queue := LiveEditCodec.Queue.new(peer.editor)
	var rooms := host.editor.rooms
	var base := host.session().height_at(0.0, 0.0)
	var ids := {}
	var steps: Array[Callable] = [
		func() -> bool: return rooms.make_floor(base),
		func() -> bool: return rooms.fill_rock(),
		func() -> bool:
			ids.room = rooms.add_room(RoomPlan.rect_room(0, Rect2(-4, -4, 8, 8)))
			return ids.room > 0,
		func() -> bool: return rooms.carve_cave(Vector2(-9, 9), 2.0, 5),
		func() -> bool: return rooms.move_room(ids.room, Vector2(3, 3)),
	]
	var recorded: Array[Dictionary] = []
	for k in steps.size():
		entries.clear()
		assert_true(steps[k].call(), "step %d" % k)
		assert_true(await TerraRig.settle(get_tree(), [host]), "step %d: the host lands" % k)
		assert_eq(entries.size(), 1, "step %d: one entry" % k)
		recorded.append(entries[0])
		await _send(host, peer, queue, entries[0], false, "step %d" % k)
	for k in range(steps.size() - 1, -1, -1):
		host.history.undo()
		assert_true(await TerraRig.settle(get_tree(), [host]), "undo %d: the host lands" % k)
		await _send(host, peer, queue, recorded[k], true, "undo %d" % k)


## Sends `entry`'s ops (its undo with `undo`) from `host` to `peer` as bytes and checks they end
## the same.
func _send(
	host: TerraRig, peer: TerraRig, queue: LiveEditCodec.Queue, entry: Dictionary, undo: bool,
	what: String
) -> void:
	var ops := LiveEditCodec.ops_of(entry, host.editor, undo)
	assert_gt(ops.size(), 0, what + ": ops")
	for op in ops:
		assert_eq(queue.push(LiveEditCodec.encode(op)), "", what + ": the peer reads it")
	assert_true(await TerraRig.settle(get_tree(), [host, peer], queue), what + ": both land")
	assert_eq(_state(peer), _state(host), what + ": the same plan and digests")
