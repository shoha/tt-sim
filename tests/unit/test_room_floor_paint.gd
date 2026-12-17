extends GutTest
## The floors' paint (docs/systems/rooms.md "The floors"): every room's and corridor's floor is laid
## on the ground as its record's surface by a paint coat RoomGround derives from the plan, so the
## Painted ground draws it. The surface the derive paints under a floor follows add, resize, move,
## delete, undo, redo, a save and reopen and a peer's ops; no view draws a floor mesh; and the
## author's own paint under a room is untouched by the room's add and delete. Saved under DIR,
## removed after each test.

const DIR := "user://_moods-roomfloor_/"
const PATH := DIR + "floor.ttmap"
## The map's own ground, a room's floor surface and an author's painted surface.
const GROUND := "grass"
const FLOOR := "planks"
const AUTHOR := "sand"

var _rigs: Array[TerraRig] = []


func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)


func after_each() -> void:
	TerraRig.free_all(_rigs)
	for file_name in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR + file_name)
	DirAccess.remove_absolute(DIR.trim_suffix("/"))


## A flat 20-cell map on the core with a filled floor, settled; null (pending) without the native
## library.
func _rig() -> TerraRig:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return null
	var doc := MapDocument.create_flat(Vector2i(20, 20), GROUND, "v", 9)
	var rig := await TerraRig.over(self, doc)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the map loads")
	return rig


func _fill(rig: TerraRig) -> void:
	var base := rig.session().height_at(0.0, 0.0)
	assert_true(rig.editor.rooms.make_floor(base), "the floor is made")
	assert_true(rig.editor.rooms.fill_rock(), "the rock is filled")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the rock lands")


## The surface of greatest weight the derive painted at the sample nearest map point `xz`, or ""
## where nothing is painted.
static func surface_at(doc: MapDocument, xz: Vector2) -> String:
	if doc.surface_ids.is_empty():
		return ""
	var step := doc.sample_step()
	var at := ((xz + doc.extent_m() * 0.5) / step).round()
	var i := int(at.y) * doc.samples_x() + int(at.x)
	var channels := MapDocument.SURFACE_CHANNELS
	var plane := doc.sample_count() * channels
	var best := ""
	var top := 0
	for e in MapDocument.SURFACE_ENTRIES:
		var w := doc.surface_weights[plane + i * channels + e]
		if w > top:
			top = w
			best = doc.surface_ids[doc.surface_weights[i * channels + e]]
	return best


## What a step must bring back: the plan's JSON form, the digests and the surfaces at `points`.
func _state(rig: TerraRig, points: Array[Vector2]) -> Dictionary:
	var surfaces: Array[String] = []
	for p in points:
		surfaces.append(surface_at(rig.doc, p))
	return {
		"plan": RoomEditor.json_of(rig.doc.rooms as RoomPlan),
		"digests": rig.digests(),
		"surfaces": surfaces,
	}


func test_the_floor_is_its_record_surface_through_every_edit_undo_and_redo() -> void:
	var rig := await _rig()
	if rig == null:
		return
	await _fill(rig)
	var rooms := rig.editor.rooms
	var ids := {}
	# Points: the room's first place, its grown corner, its moved place, the corridor.
	var points: Array[Vector2] = [Vector2(0, 0), Vector2(4.5, 4.5), Vector2(-6, 0), Vector2(9, -8)]
	var steps: Array[Callable] = [
		func() -> bool:
			ids.room = rooms.add_room(RoomPlan.rect_room(0, Rect2(-3, -3, 6, 6), FLOOR))
			return ids.room > 0,
		func() -> bool:
			return rooms.change_room(ids.room, RoomPlan.rect_room(ids.room, Rect2(-3, -3, 8, 8), FLOOR)),
		func() -> bool: return rooms.move_room(ids.room, Vector2(-6, 0)),
		func() -> bool:
			var line := PackedVector2Array([Vector2(4, -8), Vector2(12, -8)])
			var c := RoomPlan.corridor(0, line, 2.0)
			c["surface"] = FLOOR
			ids.corridor = rooms.add_corridor(c)
			return ids.corridor > 0,
		func() -> bool: return rooms.delete_corridor(ids.corridor),
		func() -> bool: return rooms.delete_room(ids.room),
	]
	# Per step, the surface wanted at each point ("" for the map's own ground).
	var wanted: Array = [
		[FLOOR, "", "", ""],
		[FLOOR, FLOOR, "", ""],
		["", "", FLOOR, ""],
		["", "", FLOOR, FLOOR],
		["", "", FLOOR, ""],
		["", "", "", ""],
	]
	var states: Array[Dictionary] = [_state(rig, points)]
	for k in steps.size():
		assert_true(steps[k].call(), "step %d goes on (%s)" % [k, rooms.last_refusal])
		assert_true(await TerraRig.settle(get_tree(), [rig]), "step %d lands" % k)
		var state := _state(rig, points)
		for n in points.size():
			var want: String = wanted[k][n]
			var got: String = state["surfaces"][n]
			if want == "":
				assert_ne(got, FLOOR, "step %d: no floor paint at %s" % [k, points[n]])
			else:
				assert_eq(got, want, "step %d: the floor's surface at %s" % [k, points[n]])
		var plan := rig.doc.rooms as RoomPlan
		assert_eq(plan.floor_ids.size(), plan.floors().size(), "step %d: one coat a floor" % k)
		states.append(state)
	for k in range(steps.size(), 0, -1):
		rig.history.undo()
		assert_true(await TerraRig.settle(get_tree(), [rig]), "undo %d lands" % k)
		assert_eq(_state(rig, points), states[k - 1], "undo of step %d restores it" % (k - 1))
	for k in steps.size():
		rig.history.redo()
		assert_true(await TerraRig.settle(get_tree(), [rig]), "redo %d lands" % k)
		assert_eq(_state(rig, points), states[k + 1], "redo of step %d" % k)


func test_the_floor_paint_saves_reopens_and_reaches_a_peer() -> void:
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
			ids.room = rooms.add_room(RoomPlan.rect_room(0, Rect2(-3, -3, 6, 6), FLOOR))
			return ids.room > 0,
		func() -> bool: return rooms.move_room(ids.room, Vector2(4, 4)),
	]
	var points: Array[Vector2] = [Vector2(0, 0), Vector2(4, 4)]
	for k in steps.size():
		entries.clear()
		assert_true(steps[k].call(), "step %d" % k)
		assert_true(await TerraRig.settle(get_tree(), [host]), "step %d: the host lands" % k)
		for op in LiveEditCodec.ops_of(entries[0], host.editor, false):
			assert_eq(queue.push(LiveEditCodec.encode(op)), "", "step %d: the peer reads it" % k)
		assert_true(await TerraRig.settle(get_tree(), [host, peer], queue), "step %d: both land" % k)
		assert_eq(_state(peer, points), _state(host, points), "step %d: the peer's floor" % k)
	assert_eq(surface_at(peer.doc, Vector2(4, 4)), FLOOR, "the peer paints the moved floor")
	assert_eq(MapDocumentIO.write(host.doc, PATH), OK)
	var opened := await TerraRig.open(self, PATH)
	assert_not_null(opened, "the map reopens")
	if opened == null:
		return
	_rigs.append(opened)
	assert_true(await TerraRig.settle(get_tree(), [opened]))
	assert_eq(_state(opened, points), _state(host, points), "the same plan, digests and floor")
	assert_eq(RoomGround.mirror_change(opened.doc, opened.doc.rooms)["change"], {}, "in sync")


func test_a_plan_without_floor_paint_ids_gets_its_coats_at_load() -> void:
	var rig := await _rig()
	if rig == null:
		return
	await _fill(rig)
	assert_gt(rig.editor.rooms.add_room(RoomPlan.rect_room(0, Rect2(-3, -3, 6, 6), FLOOR)), 0)
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	var plan := (rig.doc.rooms as RoomPlan).copy()
	var coat: int = plan.floor_ids[0]
	plan.floor_ids = {}
	rig.doc.rooms = plan
	(rig.doc.terra as TerraDoc).remove(coat)
	assert_true(RoomGround.mirror(rig.doc), "the load lays the floor again")
	assert_eq((rig.doc.rooms as RoomPlan).floor_ids.size(), 1, "and names its coat")


func test_the_authors_paint_under_a_room_is_untouched_by_its_add_and_delete() -> void:
	var rig := await _rig()
	if rig == null:
		return
	await _fill(rig)
	var terra := rig.editor.terra
	var t := rig.doc.terra as TerraDoc
	terra.begin_gesture()
	var names := t.surfaces.duplicate()
	names.append(AUTHOR)
	assert_true(terra.edit({"op": "surfaces", "names": names}) >= 0, "the author's surface")
	var dab := PackedFloat32Array([names.size() - 1, -2.0, 0.0, 2.0, 0.0, 1.5, 60.0])
	var author := terra.edit({"op": "add", "kind": TerraCore.PAINT, "data": dab})
	assert_gt(author, 0, "the author's coat")
	terra.end_gesture("Paint")
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	var coat: PackedFloat32Array = (t.find(author)["data"] as PackedFloat32Array).duplicate()
	assert_eq(surface_at(rig.doc, Vector2.ZERO), AUTHOR, "the author's paint")
	var rooms := rig.editor.rooms
	var id := rooms.add_room(RoomPlan.rect_room(0, Rect2(-3, -3, 6, 6), FLOOR))
	assert_gt(id, 0)
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	assert_eq(surface_at(rig.doc, Vector2.ZERO), FLOOR, "the room's floor over it")
	assert_eq(t.find(author)["data"], coat, "the author's coat is untouched by the add")
	assert_true(rooms.delete_room(id))
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	assert_eq(t.find(author)["data"], coat, "and by the delete")
	assert_eq(surface_at(rig.doc, Vector2.ZERO), AUTHOR, "the author's paint shows again")


func test_the_base_surface_painted_where_it_lies_keeps_its_path_slot() -> void:
	var doc := MapDocument.create_flat(Vector2i(4, 4), "dungeon_ashlar", "v", 9)
	var n := doc.sample_count()
	doc.surface_ids = PackedStringArray(["dungeon_ashlar", FLOOR])
	doc.surface_weights.resize(n * MapDocument.SURFACE_BYTES)
	doc.surface_weights.fill(0)
	var plane := n * MapDocument.SURFACE_CHANNELS
	# Sample 0 painted the base surface in full, sample 1 the floor surface in full.
	doc.surface_weights[0] = 0
	doc.surface_weights[plane] = 255
	doc.surface_weights[MapDocument.SURFACE_CHANNELS] = 1
	doc.surface_weights[plane + MapDocument.SURFACE_CHANNELS] = 255
	var planes := PainterGroundPaths._planes(doc, PackedStringArray(["dungeon_ashlar", FLOOR]))
	assert_eq(planes[0][0], 1.0, "the base painted over itself is the base")
	assert_eq(planes[0][1], 0.0, "the base under another surface's full paint")
	assert_eq(planes[1][1], 1.0, "the floor surface")
	assert_eq(planes[0][2], 1.0, "the base where nothing is painted")


func test_no_view_draws_a_floor_mesh() -> void:
	var doc := MapDocument.create_flat(Vector2i(20, 20), GROUND, "v", 9)
	var plan := RoomPlan.new()
	plan.rooms.append(RoomPlan.rect_room(1, Rect2(-3, -3, 6, 6), FLOOR))
	doc.rooms = plan
	var view := RoomView.create(doc)
	add_child_autofree(view)
	view.rebuild()
	var walls := view.get_node("Walls")
	var ghosts := view.get_node("Ghosts")
	for mi: Node in view.find_children("*", "MeshInstance3D", true, false):
		assert_true(
			walls.is_ancestor_of(mi) or ghosts.is_ancestor_of(mi),
			"%s is a wall or its ghost, not a floor" % mi.name
		)
	assert_eq(view.get_child_count(), 2, "the view holds its walls and their ghosts alone")
