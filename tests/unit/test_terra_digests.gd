extends GutTest
## The checked digests (docs/systems/terraform.md "Versions and the library"):
## TerraDerive.checked_digests(), computed via incremental per-tile FNV-1a on the derive's own
## thread as it settles, equals a fresh full-rebuild checked_digests() bit for bit (and agrees
## with TerraCache.digests_of on falls, walls and water) after every gesture kind (a scripted
## gesture, its undo and redo, a held sculpt stroke, a wall and its pad) and on a peer through its
## ops and a terra_check; a press (begin_gesture) hashes nothing on the main thread; a held
## frame's derive leaves the hash to its reader, and a map without water digests no bytes as the
## GDScript does.

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	for rig in _rigs:
		if is_instance_valid(rig.root):
			rig.root.free()
	_rigs.clear()


func _rig() -> TerraRig:
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the corpus map loads")
	return rig


## Reference checked digests from a fresh full rebuild of `terra` on `doc`.
static func _fresh_checked(terra: TerraDoc, doc: MapDocument) -> Dictionary:
	return TerraCache.derive_for(terra, doc).checked_digests()


static func _stats(rig: TerraRig) -> Dictionary:
	return rig.session().settled_derive().call("hash_stats")


## The session's cached digests against a fresh full rebuild (and record digests against
## TerraCache.digests_of); returns the reference digests.
func _agree(rig: TerraRig, what: String) -> Dictionary:
	var s := rig.session()
	var all := TerraCache.digests_of(s.settled_derive())
	var fresh := _fresh_checked(rig.doc.terra as TerraDoc, rig.doc)
	var cached := TerraEditor.checked_digests(s)
	assert_eq(cached.size(), TerraEditor.CHECKED.size(), what + ": every checked key")
	assert_eq(cached, fresh, what + ": incremental checked_digests equals full rebuild")
	for key in ["falls", "walls", "water"]:
		assert_eq(cached[key], all[key], what + ": " + key + " matches full digests()")
	return fresh


## One Raise stroke through the editor's routes (test_terra_sculpt's), its frames held.
func _stroke(rig: TerraRig, from: Vector2, to: Vector2) -> bool:
	var e := rig.editor
	if not e.begin_height_stroke(HeightBrush.RAISE, 0.0):
		return false
	for k in 10:
		var a := from.lerp(to, k / 10.0)
		var b := from.lerp(to, (k + 1) / 10.0)
		var wa := e.to_world(Vector3(a.x, 0.0, a.y))
		var wb := e.to_world(Vector3(b.x, 0.0, b.y))
		e.stroke_dab(wa, wb, 3.0, 1.0 / 30.0)
		e.flush()
	return e.end_stroke()


func test_every_gesture_kind_carries_the_full_digests() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig()
	_agree(rig, "the load")
	var before := _stats(rig)
	var g := rig.scripted_gesture()
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	var after := _agree(rig, "a gesture")
	assert_eq(g.digests_after, after, "the gesture's side carries them")
	rig.history.undo()
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	assert_eq(g.digests_before, _agree(rig, "its undo"), "the undo's side")
	rig.history.redo()
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	assert_eq(_agree(rig, "its redo"), after, "the redo's side as the gesture's")
	var entries: Array[Dictionary] = []
	rig.history.recorded.connect(func(entry: Dictionary) -> void: entries.append(entry))
	assert_true(_stroke(rig, Vector2(14.0, 18.0), Vector2(26.0, 22.0)), "a held stroke")
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	var stroke: Dictionary = (entries.back().redo as Callable).get_bound_arguments()[0]
	assert_eq(stroke.digests_after, _agree(rig, "a held stroke"), "the stroke's side")
	assert_true(rig.editor.terra.begin_wall_edit(), "the Wall press goes on")
	var a := rig.corpus.at(10.0, 9.0)
	var b := rig.corpus.at(18.0, 9.0)
	var id := rig.editor.walls.place(
		Wall.Kind.STONE, Vector3(a.x, 0.0, a.y), Vector3(b.x, 0.0, b.y)
	)
	assert_gt(id, 0, "a wall is laid")
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	_agree(rig, "a wall's pad")
	var now := _stats(rig)
	gut.p("hash stats: before %s, after %s" % [before, now])
	# Every full hash was this test's own (_agree: one each); the editor read the cached copies.
	assert_eq(int(now.full) - int(before.full), 5, "no full digests() in the editor")
	assert_eq(int(now.caller), int(before.caller), "and no checked hash on the main thread")
	assert_gt(int(now.worker), int(before.worker), "the derive's thread hashed them")


func test_a_press_hashes_nothing_on_the_main_thread() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig()
	var terra := rig.editor.terra
	var before := _stats(rig)
	var started := Time.get_ticks_usec()
	terra.begin_gesture()
	var usec := Time.get_ticks_usec() - started
	var now := _stats(rig)
	assert_eq(now.full, before.full, "begin_gesture ran no full digests()")
	assert_eq(now.caller, before.caller, "nor hashed the checked arrays on the main thread")
	var open: TerraEditor.OpenGesture = terra.get("_open")
	assert_eq(
		open.digests_before,
		_fresh_checked(rig.doc.terra as TerraDoc, rig.doc),
		"and read the digests"
	)
	terra.abandon_gesture()
	gut.p("begin_gesture: %d us" % usec)


func test_a_peer_compares_cached_digests_through_ops_and_a_check() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var host := await _rig()
	var peer := await _rig()
	var entries: Array[Dictionary] = []
	host.history.recorded.connect(func(entry: Dictionary) -> void: entries.append(entry))
	var queue := LiveEditCodec.Queue.new(peer.editor)
	host.scripted_gesture()
	assert_true(await TerraRig.settle(get_tree(), [host]))
	for op in LiveEditCodec.ops_of(entries[0], host.editor, false):
		assert_eq(queue.push(LiveEditCodec.encode(op)), "")
	assert_true(await TerraRig.settle(get_tree(), [host, peer], queue))
	assert_true(bool(peer.editor.terra.last_check.get("ok", false)), "the peer's landing agrees")
	assert_eq(_agree(peer, "the peer"), _agree(host, "the host"), "the two agree")
	var before := _stats(peer)
	var check := LiveEditCodec.terra_check_op(host.editor)
	assert_eq(
		check.args[1],
		_fresh_checked(host.doc.terra as TerraDoc, host.doc),
		"the check carries them"
	)
	assert_eq(queue.push(LiveEditCodec.encode(check)), "")
	assert_true(await TerraRig.settle(get_tree(), [peer], queue))
	assert_true(bool(peer.editor.terra.last_check.get("ok", false)), "the check agrees")
	var now := _stats(peer)
	assert_eq(now.full, before.full, "the peer's check hashed no array")
	assert_eq(now.caller, before.caller, "not even the checked ones")


func test_a_held_derive_leaves_the_hash_to_its_reader() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var c := TerraCorpus.build(TerraRig.CELLS)
	var derive := TerraCache.derive_for(c.terra, c.map_doc)
	var base_checked := _fresh_checked(c.terra, c.map_doc)
	assert_eq(derive.call("checked_digests"), base_checked, "after a full derive")
	var p := c.at(30.0, 30.0)
	var hill := PackedFloat32Array([p.x, p.y, 1.5, 4.0, 2.0])
	assert_true(derive.call("set_prim", 9999, TerraCore.HILL, hill))
	derive.call("set_held", true)
	derive.call("derive")
	derive.call("set_held", false)
	var fresh_hill := TerraCache.prepare(c.terra, c.map_doc)
	assert_true(fresh_hill.set_prim(9999, TerraCore.HILL, hill))
	fresh_hill.derive_full()
	var hill_checked := fresh_hill.checked_digests()
	var before: Dictionary = derive.call("hash_stats")
	assert_eq(derive.call("checked_digests"), hill_checked, "after a held derive")
	assert_ne(hill_checked.H2, base_checked.H2, "the hill moved H2's checked digest")
	var now: Dictionary = derive.call("hash_stats")
	assert_eq(int(now.caller), int(before.caller) + 1, "hashed by its reader")
	assert_eq(int(now.worker), int(before.worker), "no thread hashed a held frame")
	derive.call("remove_prim", 9999)
	derive.call("derive_async")
	while bool(derive.call("is_busy")):
		OS.delay_usec(100)
	var result: Dictionary = derive.call("take_result")
	assert_true(result.has("checked_usec"), "the async derive hashed on its thread")
	assert_eq(derive.call("checked_digests"), base_checked, "after an async derive")
	var last: Dictionary = derive.call("hash_stats")
	assert_eq(int(last.worker), int(now.worker) + 1, "on the derive's thread")
	assert_eq(int(last.caller), int(now.caller), "none on the reader")


func test_a_map_without_water_digests_no_bytes() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(TerraRig.CELLS, "grass", "v", 3)
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([0.0, 0.0, 0.0]))
	var derive := TerraCache.derive_for(terra, doc)
	var records: Dictionary = derive.call("water_records")
	assert_eq((records.rivers as Array).size() + (records.ponds as Array).size(), 0, "no water")
	var cached: Dictionary = derive.call("checked_digests")
	assert_eq(cached.water, TerraCache.water_digest(records), "the SHA-256 of no bytes")
	assert_eq(cached, _fresh_checked(terra, doc), "and every checked digest")
