extends GutTest
## Building edits pressed while the terrain core's work is in flight (GroundPresses queues them):
## each acts on the structure list as it stands when it lands. On a flat map with a terrain section
## (TerraRig.over) a river is released and, before it lands, two lots are laid: both stand, each one
## history entry and each under its own id. A building dragged while a removal of another waits
## writes back only the dragged building, so the removed one stays removed. A peer fed the entries
## as live edits ends with the host's list, and the map saves and reads back with it. Pending
## without the native library.

## The river, along the map's south side, away from the lots.
const RIVER := [Vector2(-14, -10), Vector2(-4, -11), Vector2(6, -10), Vector2(14, -11)]
const SAVE := "user://_legible-b4_structures.ttmap"

var _rigs: Array[TerraRig] = []
var _entries: Array[Dictionary] = []


func after_each() -> void:
	TerraRig.free_all(_rigs)
	_entries.clear()
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(SAVE)


## The host and the peer, both loaded; the host's history entries are kept in `_entries`. Empty
## (the test pending) without the native library.
func _host_and_peer() -> Array[TerraRig]:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return []
	for i in 2:
		var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
		_rigs.append(await TerraRig.over(self, doc))
	assert_true(await TerraRig.settle(get_tree(), _rigs), "both load")
	_rigs[0].history.recorded.connect(func(entry: Dictionary) -> void: _entries.append(entry))
	return _rigs.duplicate()


## Releases a river on `rig` and leaves its derive and landing in flight.
func _river_in_flight(rig: TerraRig) -> void:
	var line := PackedVector2Array(RIVER)
	assert_gt(rig.editor.terra.carve_river(line, PackedFloat32Array([1.4]), 1), 0, "a river")
	assert_true(rig.editor.has_height_work(), "the river is in flight")


## A cottage lot centred on map point (`x`, 4).
func _lot(rig: TerraRig, x: float) -> Structure:
	var c := Vector2(x, 4)
	var plan := PackedVector2Array(
		[c + Vector2(-2, -2), c + Vector2(2, -2), c + Vector2(2, 2), c + Vector2(-2, 2)]
	)
	var lot := rig.editor.structures.lot("core:cottage", plan, 100)
	assert_not_null(lot, "a cottage lot")
	return lot


## Every structure of `doc` as [id, recipe, footprint, seed], in document order.
static func _rows(doc: MapDocument) -> Array:
	var out := []
	for s in doc.structures:
		out.append([s.id, s.recipe, s.footprint, s.seed_value])
	return out


## Sends the host's entries from `from` on to the peer (an undo or redo of entry `undo_of` when it
## is not -1) and lets both land: the peer's list equals the host's.
func _sync(host: TerraRig, peer: TerraRig, from: int, what: String, undo_of := -1) -> void:
	var queue := LiveEditCodec.Queue.new(peer.editor)
	var sent: Array[Dictionary] = []
	if undo_of >= 0:
		sent.append(_entries[undo_of])
	else:
		sent.assign(_entries.slice(from))
	for entry in sent:
		for op in LiveEditCodec.ops_of(entry, host.editor, undo_of >= 0):
			assert_eq(queue.push(LiveEditCodec.encode(op)), "", what + ": the peer reads it")
	assert_true(await TerraRig.settle(get_tree(), _rigs, queue), what + ": both land")
	assert_eq(_rows(peer.doc), _rows(host.doc), what + ": the peer's buildings are the host's")


func test_two_lots_laid_before_the_ground_lands_both_stand() -> void:
	var rigs := await _host_and_peer()
	if rigs.is_empty():
		return
	var host := rigs[0]
	var peer := rigs[1]
	var count := host.doc.structures.size()
	var base := host.history.undo_count()
	_river_in_flight(host)
	var first := host.editor.structures.add(_lot(host, -5))
	var second := host.editor.structures.add(_lot(host, 5))
	assert_eq(first, StructureEditor.QUEUED, "the first lay waits for the ground")
	assert_eq(second, StructureEditor.QUEUED, "the second too")
	assert_true(await TerraRig.settle(get_tree(), [host]), "the host lands")
	assert_eq(host.doc.structures.size(), count + 2, "both cottages stand")
	var ids := {}
	for s in host.doc.structures:
		ids[s.id] = true
	assert_eq(ids.size(), host.doc.structures.size(), "each under its own id")
	assert_eq(host.history.undo_count(), base + 3, "the river and one entry per lay")
	await _sync(host, peer, 0, "the lays")
	var entries := _entries.size()
	host.history.undo()
	assert_true(await TerraRig.settle(get_tree(), [host]), "the undo lands")
	assert_eq(host.doc.structures.size(), count + 1, "one undo takes back one cottage")
	await _sync(host, peer, 0, "the undo", entries - 1)
	host.history.redo()
	assert_true(await TerraRig.settle(get_tree(), [host]), "the redo lands")
	await _sync(host, peer, entries - 1, "the redo")
	assert_eq(MapDocumentIO.write(host.doc, SAVE), OK, "the map saves")
	var read: MapDocument = MapDocumentIO.read(SAVE)["document"]
	assert_not_null(read, "and reads back")
	if read != null:
		assert_eq(_rows(read), _rows(host.doc), "with both cottages")


func test_a_drag_released_behind_a_waiting_removal_keeps_the_removal() -> void:
	var rigs := await _host_and_peer()
	if rigs.is_empty():
		return
	var host := rigs[0]
	var peer := rigs[1]
	var editor := host.editor
	var dragged := editor.structures.add(_lot(host, -5))
	var removed := editor.structures.add(_lot(host, 5))
	assert_gt(removed, dragged, "two cottages stand")
	assert_true(await TerraRig.settle(get_tree(), [host]), "the lays land")
	await _sync(host, peer, 0, "the lays")
	var from := _entries.size()
	var plan := host.doc.structure(dragged).footprint.duplicate()
	var base := host.history.undo_count()
	_river_in_flight(host)
	assert_true(editor.structures.remove(removed), "the removal is pressed")
	assert_true(editor.presses.is_waiting(), "and waits for the ground")
	var brush := StructureBrush.new()
	brush.pick("core:cottage")
	brush.select(dragged)
	var middle := (plan[0] + plan[2]) * 0.5
	assert_true(brush.begin_edit(editor, middle, true), "the drag begins on the body")
	brush.edit_to(editor, middle + Vector2(0, 1.5))
	assert_ne(host.doc.structure(dragged).footprint, plan, "the drag is shown as it goes")
	assert_true(brush.finish_edit(editor), "the drag is released")
	assert_true(await TerraRig.settle(get_tree(), [host]), "everything lands")
	assert_null(host.doc.structure(removed), "the removed cottage stays removed")
	var moved := host.doc.structure(dragged)
	assert_not_null(moved, "the dragged one stands")
	if moved != null:
		assert_ne(moved.footprint, plan, "where it was dragged")
	assert_eq(host.history.undo_count(), base + 3, "the river, the removal and the drag")
	await _sync(host, peer, from, "the removal and the drag")
	host.history.undo()
	assert_true(await TerraRig.settle(get_tree(), [host]), "the drag's undo lands")
	assert_eq(host.doc.structure(dragged).footprint, plan, "one undo takes back the drag")
	assert_null(host.doc.structure(removed), "and leaves the removal")
	await _sync(host, peer, 0, "the drag's undo", _entries.size() - 1)
	host.history.undo()
	assert_true(await TerraRig.settle(get_tree(), [host]), "the removal's undo lands")
	assert_not_null(host.doc.structure(removed), "the next undo brings the removed one back")
	assert_eq(host.doc.structure(dragged).footprint, plan, "with the other where it began")
	await _sync(host, peer, 0, "the removal's undo", _entries.size() - 2)
