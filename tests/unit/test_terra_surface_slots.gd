extends GutTest

## The surface table's slots on a map with a terrain section (TerraPaint.with_surfaces): a surface
## taken back everywhere (its coats removed, as a village's paving is by a change of character or a
## removed plaza) leaves its slot free, and the next new surface takes that slot instead of a new
## one, so a map that tries many pavings does not run out of slots. The table change is a
## "surfaces" edit inside the paving's gesture: a peer that receives the gestures as live edits ends
## with the same table and planes after each step, two undos bring the first surface back with its
## paint in its own slot, and a save of the reused table reads back the same. Pending without the
## native library.

const SAVE := "user://_legible-b2_surface_slots.ttmap"
const AT := Vector2(-4, 4)

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	TerraRig.free_all(_rigs)
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(SAVE)


func _rig() -> TerraRig:
	var rig := await TerraRig.over(self, MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9))
	_rigs.append(rig)
	return rig


func _strokes(surface: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var to := AT + Vector2(6, 0)
	out.append({"surface": surface, "from": AT, "to": to, "radius": 2.5, "seconds": 3.0})
	return out


func _weight(doc: MapDocument, surface: String) -> int:
	var slot := doc.surface_ids.find(surface)
	if slot < 0:
		return 0
	var s := doc.world_to_sample(AT + Vector2(3, 0)).round()
	return doc.surface_weight(doc.sample_index(int(s.x), int(s.y)), slot)


func test_a_taken_back_surface_frees_its_slot_for_the_next_and_undo_brings_it_back() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var host := await _rig()
	var peer := await _rig()
	assert_true(await TerraRig.settle(get_tree(), _rigs), "both load")
	var entries: Array[Dictionary] = []
	host.history.recorded.connect(func(entry: Dictionary) -> void: entries.append(entry))
	var queue := LiveEditCodec.Queue.new(peer.editor)
	var paint := host.editor.terra.paint
	var steps := [
		["the cobbles", func() -> void: paint.lay_coats(_strokes("cobblestone"), "Pave"), false],
		["their take-back", func() -> void: paint.unlay_coats(_strokes("cobblestone"), "Un"), false],
		["the packed dirt", func() -> void: paint.lay_coats(_strokes("dirt_road_packed"), "Pave"), false],
		["its undo", func() -> void: host.history.undo(), true],
		["the take-back's undo", func() -> void: host.history.undo(), true],
	]
	var tables: Array[PackedStringArray] = []
	for step: Array in steps:
		var what: String = step[0]
		(step[1] as Callable).call()
		assert_true(await TerraRig.settle(get_tree(), [host]), what + ": the host lands")
		var index := entries.size() - 1
		if step[2]:
			index = 2 if what == "its undo" else 1
		for op in LiveEditCodec.ops_of(entries[index], host.editor, step[2]):
			assert_eq(queue.push(LiveEditCodec.encode(op)), "", what + ": the peer reads it")
		assert_true(await TerraRig.settle(get_tree(), _rigs, queue), what + ": both land")
		assert_eq(peer.doc.surface_ids, host.doc.surface_ids, what + ": the same table")
		assert_eq(peer.doc.surface_weights, host.doc.surface_weights, what + ": the same planes")
		tables.append(host.doc.surface_ids.duplicate())
	var slot := tables[0].find("cobblestone")
	assert_gte(slot, 0, "the cobbles took a slot")
	assert_eq(tables[2].size(), tables[0].size(), "the packed dirt took no new slot")
	assert_eq(tables[2].find("dirt_road_packed"), slot, "it took the cobbles' freed slot")
	assert_eq(tables[3], tables[1], "its undo gives the slot its old name back")
	assert_eq(tables[4], tables[0], "the take-back's undo leaves the table as the cobbles made it")
	assert_gt(_weight(host.doc, "cobblestone"), 200, "and the cobbles are painted again")
	assert_eq(_weight(host.doc, "dirt_road_packed"), 0, "with no packed dirt left")


func test_a_reused_slot_saves_and_reads_back_the_same() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig()
	assert_true(await TerraRig.settle(get_tree(), _rigs), "the load")
	var paint := rig.editor.terra.paint
	paint.lay_coats(_strokes("cobblestone"), "Pave")
	paint.unlay_coats(_strokes("cobblestone"), "Un")
	paint.lay_coats(_strokes("dirt_road_packed"), "Pave")
	assert_true(await TerraRig.settle(get_tree(), _rigs), "the pavings land")
	assert_false("cobblestone" in rig.doc.surface_ids, "the cobbles' slot was taken")
	assert_gt(_weight(rig.doc, "dirt_road_packed"), 200, "the packed dirt is painted")
	assert_eq(MapDocumentIO.write(rig.doc, SAVE), OK)
	var back := MapDocumentIO.read(SAVE)
	assert_false(back.is_empty(), "the save reads back")
	if back.is_empty():
		return
	var read: MapDocument = back["document"] if back.has("document") else null
	assert_not_null(read, "a document")
	if read == null:
		return
	assert_eq(read.surface_ids, rig.doc.surface_ids, "the same table")
	assert_eq(read.surface_weights, rig.doc.surface_weights, "the same planes")
	assert_eq((read.terra as TerraDoc).surfaces, (rig.doc.terra as TerraDoc).surfaces)
