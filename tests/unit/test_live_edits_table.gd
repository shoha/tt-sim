extends GutTest

## LiveEdits, the table's live map edits, end to end without a network: a saved authored level
## (forest west of a river, a plank bridge over it) is loaded three times the way play loads a
## document's map (MapSourceLoader.keep_props_apart), as the GM's copy, a client's and a late
## joiner's, each with its own LiveEdits. The GM's ops (a forest clear, a sculpt, the bridge
## removed, that removal undone, a fire laid and partly put out) leave the GM's service as
## logged bytes and reach the client's service in order, as NetworkGameSync would hand them
## over; after each the two MapFingerprints match and the two draw as many flames. The late
## joiner then takes the header and the whole log and has the GM's map at once, before any
## frame passes (the catch-up is drained, so the tokens that follow land on the edited ground),
## its fire and ash included and its FireField drawn again. The kept document a session file
## writes holds fire.png. Ops of another table, repeated or past a gap are dropped, and a
## refused op stops the table taking more.

const DIR := "user://_live_edits_table/"
const LEVEL := DIR + "map.ttmap"
const FOREST := "temperate_forest_summer_s1"
## 120 ft.
const MAP_CELLS := 24
const SEED := 77
const FOREST_EDGE_X := 2.0
const RIVER: Array[Vector2] = [Vector2(8, -20), Vector2(9, 0), Vector2(10, 20)]
## Ground and water shapes shared with the carve tests.
const Fixtures := preload("res://tests/unit/water_fixtures.gd")
## The longest a wait may take, in wall time. Not a frame count: the frames scatter regeneration
## takes (WorkerThreadPool jobs) grow with a slower, narrower machine, so a frame cap fails a
## slow CI runner (the measurements are at test_live_map_edits.gd's SETTLE_S).
const SETTLE_S := 45.0


## One loaded copy of the level with its live edits.
class Copy:
	var root: Node3D = null
	var doc: MapDocument = null
	var edits: LiveEdits = null


func before_all() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)


func after_all() -> void:
	for file_name in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR + file_name)
	DirAccess.remove_absolute(DIR.trim_suffix("/"))


## Builds the level with an editor (forest, river, plank bridge) and saves it once its scatter
## has landed; false if it never did, since a level saved early holds rows its own masks would
## not grow, and every comparison after it would be against those.
func _make_level() -> bool:
	var doc := MapDocument.create_flat(Vector2i(MAP_CELLS, MAP_CELLS), "grass", "net", SEED)
	doc.biome_ids = PackedStringArray([FOREST])
	var slots := PackedByteArray()
	slots.resize(doc.sample_count())
	var density := PackedByteArray()
	density.resize(doc.sample_count())
	for z in doc.samples_z():
		for x in doc.samples_x():
			if doc.sample_to_world(Vector2(x, z)).x < FOREST_EDGE_X:
				slots[doc.sample_index(x, z)] = 1
				density[doc.sample_index(x, z)] = 200
	doc.biome_slots = slots
	doc.biome_density = density
	# The river, planned and carved into the document before the map is built (a map without a
	# terrain section takes no Water edits).
	var river := Fixtures.river(doc, RIVER[0], RIVER[-1], 1.4, WaterBody.Depth.WAIST)
	assert_false(river.is_empty(), "the river is carved")
	var loader := MapSourceLoader.new(get_tree())
	loader.separate_props = true
	var root := await loader.build_async("", doc)
	add_child(root)
	var scatter := root.get_node(MapSourceLoader.SCATTER_NODE) as AuthoredScatter
	scatter.attach_document(doc)
	var e := AuthoringEditor.create(doc, root, AuthoringHistory.new())
	e.scatter.request_region(Rect2(-doc.extent_m() * 0.5, doc.extent_m()))
	# The river's wet dressing and surface, as an opened map with water has them.
	e.water.refresh()
	e.finish_height_work()
	var bridge := e.crossings.place(Crossing.Kind.PLANK, Vector3(5, 0, 0), Vector3(13, 0, 0))
	assert_gt(bridge, 0, "a plank bridge spans the river")
	e.finish_height_work()
	var growing := func() -> bool: return e.scatter.is_regenerating() or e.scatter.is_growing()
	var settled: bool = await _wait(growing, "the level's scatter")
	doc.scatter = e.scatter.rows_by_asset()
	doc.props = e.props.rows_by_asset()
	assert_eq(MapDocumentIO.write(doc, LEVEL), OK)
	remove_child(root)
	root.free()
	return settled


## The saved level loaded as play loads it, with live edits on the GM's side (`sends`) or a
## client's.
func _load(sends: bool) -> Copy:
	var loader := MapSourceLoader.new(get_tree())
	loader.keep_props_apart = true
	var copy := Copy.new()
	copy.root = await loader.load_async("", LEVEL)
	copy.doc = loader.document
	assert_not_null(copy.root, "the level loads")
	add_child_autofree(copy.root)
	copy.edits = LiveEdits.create(copy.root, copy.doc, sends)
	add_child_autofree(copy.edits)
	return copy


func _busy(copy: Copy) -> bool:
	var e := copy.edits.editor
	var water := copy.root.get_node_or_null(AuthoredWater.NODE_NAME) as AuthoredWater
	return (
		not copy.edits.is_settled()
		or e.scatter.is_regenerating()
		or e.scatter.is_growing()
		or e.props.is_growing()
		or (water != null and water.is_refreshing())
	)


## Frames until `busy` says no work is left, at most SETTLE_S; false, with `what` failing to
## settle, past it.
func _wait(busy: Callable, what: String) -> bool:
	var begin := Time.get_ticks_msec()
	var frames := 0
	while busy.call() and Time.get_ticks_msec() - begin < SETTLE_S * 1000.0:
		await get_tree().process_frame
		frames += 1
	var settled: bool = not busy.call()
	var took := "%d frames, %d ms" % [frames, Time.get_ticks_msec() - begin]
	assert_true(settled, "%s: settled within %.0f s (%s)" % [what, SETTLE_S, took])
	return settled


## Frames until every copy has nothing left to do (its LiveEdits steps itself each frame), at
## most SETTLE_S (_wait).
func _settle(copies: Array, what: String) -> void:
	await _wait(func() -> bool: return copies.any(_busy), what)
	# Freed nodes (a removed crossing's) leave at the end of a frame.
	await get_tree().process_frame


func _same(a: Copy, b: Copy, label: String) -> void:
	var diff := MapFingerprint.diff(MapFingerprint.of(a.root, a.doc), MapFingerprint.of(b.root, b.doc))
	assert_true(diff.is_empty(), "%s: the maps differ in %s" % [label, str(diff)])


func _dabs(e: AuthoringEditor, points: Array, radius: float, seconds: float) -> void:
	var last: Vector3 = points[0]
	for p: Vector3 in points:
		e.stroke_dab(last, p, radius, seconds)
		e.flush()
		last = p
	assert_true(e.end_stroke(), "the stroke changed the map")


func _clear(e: AuthoringEditor) -> void:
	assert_true(e.begin_stroke(MaskBrush.CLEAR))
	_dabs(e, [Vector3(-18, 0, -6), Vector3(-10, 0, -7), Vector3(-4, 0, -8)], 4.0, 0.6)


func _raise(e: AuthoringEditor) -> void:
	assert_true(e.begin_height_stroke(HeightBrush.RAISE))
	_dabs(e, [Vector3(-14, 0, 10), Vector3(-11, 0, 12), Vector3(-8, 0, 14)], 4.0, 0.5)


func _remove_bridge(e: AuthoringEditor) -> void:
	assert_eq(e.document.crossings.size(), 1)
	assert_true(e.crossings.remove(e.document.crossings[0].id))


func _undo(e: AuthoringEditor) -> void:
	assert_ne(e.history.undo(), "", "the bridge removal is undone")


## A fire laid in the forest: one entry, three ops (the fire, the burnt forest, the ash).
func _lay_fire(e: AuthoringEditor) -> void:
	assert_true(e.begin_fire_stroke(FireBrush.FLAMES / 255.0, false))
	_dabs(e, [Vector3(-14, 0, 0), Vector3(-11, 0, 1), Vector3(-8, 0, 2)], 3.0, 0.6)


func _put_out_fire(e: AuthoringEditor) -> void:
	assert_true(e.begin_fire_stroke(0.0, true))
	_dabs(e, [Vector3(-13, 0, 0), Vector3(-11, 0, 1)], 2.0, 0.5)


func _flames(copy: Copy) -> int:
	return copy.edits.editor.fire_field.flame_count()


func test_the_gm_edits_reach_a_client_and_a_late_joiner_in_order() -> void:
	var made: bool = await _make_level()
	if not made:
		return
	var gm := await _load(true)
	var client := await _load(false)
	await _settle([gm, client], "the loads")
	_same(gm, client, "loaded")
	var key := gm.edits.table_key
	assert_ne(key, 0, "the GM's side draws its table key")
	assert_eq(client.edits.table_key, 0, "a client waits for the host's header")
	gm.edits.op_logged.connect(
		func(index: int, bytes: PackedByteArray) -> void:
			client.edits.receive_op(key, index, bytes)
	)
	client.edits.receive_log(key, 0)
	assert_eq(client.edits.table_key, key)
	var e := gm.edits.editor
	for step: Array in [
		["forest clear", _clear, 1],
		["sculpt raise", _raise, 1],
		["bridge removal", _remove_bridge, 1],
		["undo", _undo, 1],
		["fire lay", _lay_fire, 3],
		["fire put out", _put_out_fire, 1],
	]:
		var before := gm.edits.op_log.size()
		(step[1] as Callable).call(e)
		await _settle([gm, client], step[0])
		assert_eq(gm.edits.op_log.size(), before + step[2], "%s: its ops logged" % step[0])
		assert_eq(client.edits.op_log.size(), gm.edits.op_log.size(), "%s: received" % step[0])
		_same(gm, client, step[0])
		assert_eq(_flames(client), _flames(gm), "%s: the client draws the GM's fire" % step[0])
	assert_eq(gm.doc.crossings.size(), 1, "the undo put the bridge back")
	var undo_op := LiveEditCodec.decode(gm.edits.op_log[3], gm.doc)
	assert_eq(undo_op.op.kind, "crossings", "the undo traveled as the bridge list before")
	assert_gt(_flames(gm), 0, "part of the fire still burns")
	assert_eq(client.doc.fire_mask, gm.doc.fire_mask)

	var joiner := await _load(false)
	await _settle([joiner], "the late joiner's load")
	assert_eq(_flames(joiner), 0, "the map file has no fire")
	var heard := []
	var drawn := []
	joiner.edits.caught_up.connect(
		func(count: int) -> void:
			heard.append(count)
			drawn.append(_flames(joiner))
	)
	var ops := gm.edits.op_log
	joiner.edits.receive_op(key, 0, ops[0])
	assert_eq(joiner.edits.op_log.size(), 0, "an op before the header is dropped")
	joiner.edits.receive_log(key, ops.size())
	for index in ops.size():
		joiner.edits.receive_op(key, index, ops[index])
	assert_eq(heard, [ops.size()], "caught up once the last op is in")
	assert_eq(joiner.doc.heights, gm.doc.heights, "the ground is edited at once")
	assert_false(joiner.edits.editor.has_height_work(), "its height work is done at once")
	assert_eq(drawn, [_flames(gm)], "its fire is drawn again from the document at the catch-up")
	assert_eq(joiner.doc.fire_mask, gm.doc.fire_mask, "the fire is in its document")
	assert_eq(joiner.doc.surface_weights, gm.doc.surface_weights, "and the ash")
	await _settle([gm, joiner], "the late joiner's catch-up")
	_same(gm, joiner, "late joiner")

	# The session file's kept document (SessionKeeper) and Save into map (TableMover) both write
	# the live document through MapDocumentIO.write, fire.png with it.
	var kept := DIR + "kept.ttmap"
	assert_eq(SessionFile.write_document(TableMover.document_of(gm.edits.editor), kept), OK)
	var zip := ZIPReader.new()
	assert_eq(zip.open(kept), OK)
	assert_true(zip.get_files().has(MapDocumentIO.FIRE_ENTRY), "the kept document has fire.png")
	zip.close()
	var resumed := SessionFile.read_document(kept)
	assert_eq(resumed.fire_mask, gm.doc.fire_mask, "a resumed table burns where it burned")
	assert_eq(resumed.surface_weights, gm.doc.surface_weights, "on its ash")

	joiner.edits.receive_op(key, 1, ops[1])
	joiner.edits.receive_op(key + 2, ops.size(), ops[0])
	joiner.edits.receive_op(key, ops.size() + 3, ops[0])
	assert_eq(joiner.edits.op_log.size(), ops.size(), "a repeat, another table and a gap dropped")
	var hostile := var_to_bytes({"v": LiveEditCodec.VERSION, "kind": "terraform", "args": []})
	joiner.edits.receive_op(key, ops.size(), hostile)
	assert_ne(joiner.edits.problem, "", "a refused op stops the table")
	assert_engine_error(1, "one warning says the map is out of step")
	joiner.edits.receive_op(key, ops.size(), ops[0])
	assert_eq(joiner.edits.op_log.size(), ops.size(), "and nothing more is taken")


func test_a_map_without_a_document_takes_no_live_edits() -> void:
	assert_ne(LiveEdits.refusal(null), "", "a Blender map says why")
	assert_eq(LiveEdits.refusal(MapDocument.create_flat(Vector2i(4, 4), "grass", "v", 1)), "")
