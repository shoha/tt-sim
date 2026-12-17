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


func test_a_stand_covers_its_light_and_not_its_pool() -> void:
	var lights: Array[Dictionary] = [
		MapLightIO.record(1, "lamp", Vector2(0, 0)),
		MapLightIO.record(2, "hearth", Vector2(5, 0)),
		MapLightIO.record(3, "shaft", Vector2(-5, 0)),
	]
	assert_true(LightMarks.on_stand(lights, Vector2(0.3, 0.0)), "on the lantern's crate")
	assert_false(LightMarks.on_stand(lights, Vector2(1.0, 0.0)), "in the lamp's pool")
	assert_true(LightMarks.on_stand(lights, Vector2(5.7, 0.0)), "on the hearth's stones")
	assert_false(LightMarks.on_stand(lights, Vector2(-5.0, 0.0)), "daylight has no stand")


func test_hint_rows_say_what_a_press_does() -> void:
	var brush := LightBrush.new()
	assert_eq(brush.hint_rows(), [{"key": "Click", "action": "Place torch"}])
	brush.refused = true
	assert_eq(
		brush.hint_rows(),
		[{"key": "Click", "action": "Place torch", "off": true}],
		"over rock with no floor near, the Click chip stands off in place, as Place's"
	)
	assert_eq(LightBrush.REFUSED_TINT, ThemeColors.REFUSAL_RED, "its refused mark in the board's red")
	assert_eq(LightBrush.REFUSED_TINT, PlaceBrush.REFUSED_TINT, "one refused mark for both tools")
	assert_eq(LightBrush.refused_radius("torch"), PlaceBrush.PLACE_MARKER_M, "Place's ring's size")
	assert_eq(LightBrush.refused_radius("hearth"), LightMarks.STAND_M["hearth"], "a hearth's own")
	brush.refused = false
	brush.kind = "shaft"
	assert_eq(brush.hint_rows()[0]["action"], "Place daylight")
	brush.over = LightBrush.Over.MARK
	assert_eq(brush.hint_rows()[0], {"key": "Drag", "action": "Move"})
	brush.over = LightBrush.Over.RING
	assert_eq(brush.hint_rows()[0], {"key": "Drag", "action": "Resize"})
	brush.picked = 3
	assert_true(brush.hint_rows().has({"key": "Del", "action": "Delete"}), "one word: Delete")
	brush.over = LightBrush.Over.MARK
	assert_eq(brush.hint_rows()[0], {"key": "Drag", "action": "Move"}, "over the picked light")
	for row: Dictionary in brush.hint_rows():
		assert_ne(row["key"], "Click", "no Place chip over the picked light")
	brush.over = LightBrush.Over.GROUND
	assert_eq(brush.hint_rows()[0]["key"], "Click", "elsewhere on floor: Click Place")
	brush.over = LightBrush.Over.RING
	for row: Dictionary in brush.hint_rows():
		assert_true(["Drag", "Del", "Esc", "Click", "Release"].has(row["key"]), "key chips only")
	assert_eq(MapLightIO.clamp_radius("torch", 1.0), 2.0)
	assert_eq(MapLightIO.clamp_radius("hearth", 20.0), 10.0)


## The floor of a 10 x 8 m room cut into rock filled 3 m high over the whole map.
func _room_floor() -> LightFloor:
	var plan := RoomPlan.new()
	plan.base_y = 0.0
	plan.rooms.append(RoomPlan.rect_room(1, Rect2(0, 0, 10, 8), "dungeon_ashlar"))
	var carve := RoomGround.grid_of(_doc)
	carve.fill(plan.ceiling_m)
	return LightFloor.from(plan, carve)


## The ray a camera looking down at a slant sends through the point `seen` (map frame).
func _ray_to(seen: Vector3) -> Array:
	var dir := Vector3(0.35, -1.0, 0.45).normalized()
	return [seen - dir * 30.0, dir]


func test_the_daylight_glyph_is_authoring_only() -> void:
	var bare := LightMarks.build("shaft", 0.0)
	assert_eq(bare.get_child_count(), 0, "play: daylight has no mark, only its patch")
	var glyph := LightMarks.build("shaft", 0.0, Vector2.ZERO, true)
	assert_gt(glyph.get_child_count(), 0, "authoring: the pale ring to grab it by")
	bare.free()
	glyph.free()
	# An editor on the play side (the live-edit service's) leaves the map's view in play.
	var root := Node3D.new()
	var view := MapSourceLoader.add_light_view(root, _doc)
	var editor := AuthoringEditor.create(_doc, root, AuthoringHistory.new())
	assert_not_null(editor.lights)
	assert_false(view.authoring, "no glyph in play")
	root.free()


func test_floor_behind_a_near_wall_is_not_seen() -> void:
	var f := _room_floor()
	# The camera lies up and toward +x +z: the far half of the room is seen, the floor right in
	# front of the near (+x) wall is under the rock's top on that line.
	var toward := Vector3(1.0, 1.0, 1.0)
	assert_true(f.is_seen(Vector3(2, 0, 2), toward), "far floor: seen")
	assert_false(f.is_seen(Vector3(9, 0, 4), toward), "a metre in front of the near wall: hidden")
	assert_true(f.is_seen(Vector3(9, 0, 4), Vector3(0, 1, 0)), "from straight above: seen")
	# The ring keeps to the floor region its light stands on.
	assert_eq(f.body_at(Vector2(5, 4)), 0, "the room's body")
	assert_true(f.in_region(0, Vector2(2, 7)))
	assert_false(f.in_region(0, Vector2(12, 4)), "past the outline: not the light's floor")


func test_the_foot_is_the_floor_seen_under_the_hand() -> void:
	var f := _room_floor()
	var ray := _ray_to(Vector3(5, 0, 4))
	var foot := f.foot_under(ray[0], ray[1])
	assert_false(foot.is_empty(), "over a room's floor there is a foot")
	assert_almost_eq((foot["at"] as Vector3).distance_to(Vector3(5, 0, 4)), 0.0, 1e-3, "on it")
	assert_true(f.is_floor(Vector2(5, 4)))
	# The rock's top, a metre past the room's outline: the foot slides onto the floor.
	ray = _ray_to(Vector3(11.0, 3.0, 4.0))
	foot = f.foot_under(ray[0], ray[1])
	assert_false(foot.is_empty(), "a floor within 2 m: the foot slides to it")
	var at := foot["at"] as Vector3
	assert_true(f.is_floor(Vector2(at.x, at.z)), "the slid foot is on the floor")
	assert_lt(at.x, 10.0 - 0.3, "in front of the wall, not under it")
	# Far over the rock: no foot.
	ray = _ray_to(Vector3(16.0, 3.0, 4.0))
	assert_true(f.foot_under(ray[0], ray[1]).is_empty(), "no floor near: nothing is placed")
	# Over every seen point of a sweep the foot is never inside rock.
	for x in range(-4, 15):
		for z in range(-4, 13):
			for y: float in [0.0, 3.0]:
				ray = _ray_to(Vector3(x + 0.3, y, z + 0.6))
				foot = f.foot_under(ray[0], ray[1])
				if foot.is_empty() or bool(foot["open"]):
					continue
				var p := foot["at"] as Vector3
				assert_false(f.is_rock(Vector2(p.x, p.z)), "never inside rock at %s" % p)


func test_the_span_fast_path_gives_the_same_weight() -> void:
	var wall: Array[PackedVector2Array] = [RoomPlan.rect_outline(Rect2(2, -1, 1, 6))]
	var light := LightPoolField._normal("doc:1", {"position": Vector2.ZERO, "radius": 6.0})
	var depth := LightPoolField.depth_map(Vector2.ZERO, 6.6, wall)
	var span := LightPoolField.spans_of(depth)
	for k in 400:
		var p := Vector2(fmod(k * 0.37, 12.0) - 6.0, fmod(k * 0.61, 12.0) - 6.0)
		assert_almost_eq(
			LightPoolField.weight(light, p, depth, span),
			LightPoolField.weight(light, p, depth),
			1e-6
		)


func test_overlapping_dirty_rects_merge() -> void:
	var a := Rect2(0, 0, 4, 4)
	var b := Rect2(1, 1, 4, 4)
	var far := Rect2(20, 20, 2, 2)
	var out := LightPoolField.merged([a, b, far] as Array[Rect2])
	assert_eq(out.size(), 2)
	assert_true(out.has(a.merge(b)))
	assert_true(out.has(far))
