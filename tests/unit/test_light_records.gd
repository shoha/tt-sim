extends GutTest

## The placed light sources (docs/systems/lights.md): MapLightIO's round trip through bytes and its
## refusals, LightEditor's add, change and delete each one history entry whose undo and redo are
## exact, a peer that receives every edit as a "lights" live op and ends with the host's list, and
## LightView holding exactly the document's lights in the pool field after each. Also the Light
## tool's pure rules: the wall snap, the radius clamp and the hint rows.

var _map: Node3D = null
var _doc: MapDocument = null
var _history: AuthoringHistory = null
var _editor: AuthoringEditor = null


func before_each() -> void:
	_map = Node3D.new()
	_map.name = "LevelMap"
	add_child_autofree(_map)
	_doc = MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	_history = AuthoringHistory.new()
	_editor = AuthoringEditor.create(_doc, _map, _history)


func after_each() -> void:
	LightPoolField.shared().set_lights(LightView.PREFIX, {})


func _json(doc: MapDocument) -> String:
	return JSON.stringify(MapLightIO.list_json(doc.lights), "", false, true)


func _field_ids() -> Array:
	var ids: Array = []
	for id: String in (LightPoolField.shared().get("_lights") as Dictionary).keys():
		if id.begins_with(LightView.PREFIX):
			ids.append(id)
	ids.sort()
	return ids


func _doc_ids(doc: MapDocument) -> Array:
	var ids: Array = []
	for l in doc.lights:
		ids.append(LightView.PREFIX + str(l["id"]))
	ids.sort()
	return ids


func test_presets_and_round_trip_through_bytes() -> void:
	var lights := _editor.lights
	assert_eq(lights.add_light("torch", Vector2(1, 2)), 1)
	assert_eq(lights.add_light("hearth", Vector2(-3, 4)), 2)
	assert_eq(lights.add_light("shaft", Vector2(5, -5), {"radius": 99.0}), 3)
	var shaft: Dictionary = _doc.lights[2]
	assert_eq(float(shaft["radius"]), 7.0, "the radius is clamped to the kind's bounds")
	assert_eq(float(_doc.lights[0]["radius"]), 5.0, "a torch takes its preset")
	assert_eq(_doc.lights[1]["color"], Color(1.0, 0.50, 0.19), "a hearth's colour")
	var entries := {}
	MapLightIO.serialize(_doc, entries)
	assert_true(entries.has(MapLightIO.ENTRY))
	var bytes: PackedByteArray = entries[MapLightIO.ENTRY]
	var back := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	MapLightIO.parse(entries, back, MapDocumentIO._WarningLog.new())
	assert_eq(_json(back), bytes.get_string_from_utf8(), "byte for byte")
	assert_eq(back.lights[0]["at"], Vector2(1, 2))
	assert_eq(MapDocumentIO.LIGHTS_ENTRY, MapLightIO.ENTRY)
	assert_eq(MapLightIO.problem(_doc), "")
	var empty := {}
	MapLightIO.serialize(MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9), empty)
	assert_false(empty.has(MapLightIO.ENTRY), "no lights, no entry")


func test_reader_refuses_bad_lists() -> void:
	_editor.lights.add_light("lamp", Vector2(0, 0))
	var good := MapLightIO.list_json(_doc.lights)
	assert_true(MapLightIO.list_from(good, _doc.extent_m()) is Array)
	var cases := [
		func(d: Dictionary) -> void: d["lights"][0]["kind"] = "laser",
		func(d: Dictionary) -> void: d["lights"][0]["at"] = [900, 0],
		func(d: Dictionary) -> void: d["lights"][0]["radius"] = 0.5,
		func(d: Dictionary) -> void: d["lights"][0]["color"] = [2, 0, 0],
		func(d: Dictionary) -> void: d["lights"][0]["strength"] = -1,
		func(d: Dictionary) -> void: d["lights"].append(d["lights"][0].duplicate()),
		func(d: Dictionary) -> void: d["version"] = 7,
	]
	for k in cases.size():
		var bad := good.duplicate(true)
		cases[k].call(bad)
		assert_true(MapLightIO.list_from(bad, _doc.extent_m()) is String, "case %d refused" % k)


func test_each_edit_is_one_entry_and_undo_redo_are_exact() -> void:
	var lights := _editor.lights
	var states: Array[String] = [_json(_doc)]
	var id := lights.add_light("torch", Vector2(1, 1))
	states.append(_json(_doc))
	assert_true(lights.change_light(id, {"at": Vector2(2, 3)}))
	states.append(_json(_doc))
	assert_true(lights.change_light(id, {"radius": 3.0}))
	states.append(_json(_doc))
	assert_true(lights.delete_light(id))
	states.append(_json(_doc))
	assert_eq(_history.undo_count(), 4, "one entry per edit")
	for k in range(states.size() - 2, -1, -1):
		_history.undo()
		assert_eq(_json(_doc), states[k], "undo back to state %d" % k)
	for k in range(1, states.size()):
		_history.redo()
		assert_eq(_json(_doc), states[k], "redo to state %d" % k)
	assert_false(lights.delete_light(99), "a missing light is refused")
	assert_eq(lights.last_refusal, LightEditor.REFUSED_MISSING)


func test_a_peer_receives_place_move_and_delete() -> void:
	var peer_map := Node3D.new()
	add_child_autofree(peer_map)
	var peer_doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	var peer := AuthoringEditor.create(peer_doc, peer_map, AuthoringHistory.new())
	var sent: Array[Dictionary] = []
	_history.recorded.connect(func(entry: Dictionary) -> void: sent.append(entry))
	var lights := _editor.lights
	var id := lights.add_light("lamp", Vector2(-2, 1))
	lights.change_light(id, {"at": Vector2(3, 1)})
	var second := lights.add_light("torch", Vector2(4, 4))
	lights.delete_light(id)
	assert_eq(sent.size(), 4)
	for entry in sent:
		for op in LiveEditCodec.ops_of(entry, _editor):
			assert_eq(String(op.kind), "lights")
			var read := LiveEditCodec.decode(LiveEditCodec.encode(op), peer_doc)
			assert_eq(read.problem, "")
			LiveEditCodec.apply(read.op, peer)
	assert_eq(_json(peer_doc), _json(_doc), "the peer holds the host's list")
	assert_eq(peer_doc.lights.size(), 1)
	assert_eq(int(peer_doc.lights[0]["id"]), second)


func test_the_field_holds_exactly_the_documents_lights() -> void:
	var view := MapSourceLoader.add_light_view(_map, _doc)
	var lights := _editor.lights
	var id := lights.add_light("hearth", Vector2(0, 0))
	view._process(0.0)
	assert_eq(_field_ids(), _doc_ids(_doc), "after a place")
	lights.add_light("torch", Vector2(3, 0))
	lights.change_light(id, {"at": Vector2(-2, 1)})
	view._process(0.0)
	assert_eq(_field_ids(), _doc_ids(_doc), "after a move")
	assert_eq(view.marks.size(), 2, "a mark per light")
	view.preview(-1, MapLightIO.record(-1, "lamp", Vector2(1, 1)))
	assert_true(_field_ids().has(LightView.NEW_ID), "a light being placed shows in the field")
	view.end_preview()
	assert_eq(_field_ids(), _doc_ids(_doc), "the preview gone")
	lights.delete_light(id)
	view._process(0.0)
	assert_eq(_field_ids(), _doc_ids(_doc), "after a delete")
	_history.undo()
	view._process(0.0)
	assert_eq(_field_ids(), _doc_ids(_doc), "after an undo")
	view.free()
	assert_eq(_field_ids(), [], "a closed map leaves no source")


func test_a_torch_by_a_wall_snaps_to_its_face() -> void:
	var runs := [
		{
			"points": RoomPlan.rect_outline(Rect2(0, 0, 10, 8)),
			"closed": true,
			"wall": "masonry",
		}
	]
	var half := 0.3
	var near := LightBrush.snap_to_wall(runs, Vector2(5, 0.7))
	assert_almost_eq(near.y, half + LightBrush.FACE_GAP_M, 1e-4, "set on the inner face")
	assert_almost_eq(near.x, 5.0, 1e-4)
	var far := LightBrush.snap_to_wall(runs, Vector2(5, 2.0))
	assert_eq(far, Vector2(5, 2.0), "beyond 0.6 m of the face it stays")
	var wall := LightView.nearest_wall(runs, near)
	assert_lt(float(wall["face"]), LightView.WALL_FACE_M, "its mark hangs on the wall")
	assert_almost_eq((wall["normal"] as Vector2).y, 1.0, 1e-4, "turned into the room")


func test_hint_rows_say_what_a_press_does() -> void:
	var brush := LightBrush.new()
	assert_eq(brush.hint_rows(true), [{"key": "Click", "action": "Place torch"}])
	brush.kind = "shaft"
	assert_eq(brush.hint_rows(true)[0]["action"], "Place daylight")
	brush.over = LightBrush.Over.MARK
	assert_eq(brush.hint_rows(true)[0], {"key": "Drag", "action": "Move"})
	brush.over = LightBrush.Over.RING
	assert_eq(brush.hint_rows(true)[0], {"key": "Drag", "action": "Resize"})
	brush.picked = 3
	assert_true(brush.hint_rows(true).has({"key": "Del", "action": "Remove"}))
	var open := brush.hint_rows(false)
	assert_eq(open.back(), LightBrush.OPEN_SKY, "under an open sky it says where lights show")
	assert_eq(MapLightIO.clamp_radius("torch", 1.0), 2.0)
	assert_eq(MapLightIO.clamp_radius("hearth", 20.0), 10.0)
