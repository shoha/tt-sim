extends GutTest

## Settlement edits pressed while an earlier one is still landing (GroundPresses queues them):
## each queued edit reads the settlement record as the edits before it left it, never the record
## as it stood when it was pressed (SettlementEditor._waits). Two quick plaza presses made while a
## dressing's paving lands both wait, and leave two plazas, each with its paving; two undos take
## them back one at a time. A change of character pressed behind a waiting plaza keeps the plaza.
## Runs on a map with a terrain section (the paving goes through the terrain core) and is pending
## without the native library.

var _doc: MapDocument = null
var _rigs: Array[TerraRig] = []


func before_each() -> void:
	# The plazas press on bare ground; the furnishings have their own tests.
	VillageProps.touchable = false
	_doc = MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	StructureRecipes.ensure_served()


func after_each() -> void:
	VillageProps.touchable = true
	TerraRig.free_all(_rigs)


## The editor over `_doc` given a terrain section; null (the test pending) without the library.
func _section_editor() -> AuthoringEditor:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return null
	var rig := await TerraRig.over(self, _doc)
	_rigs.append(rig)
	assert_true(await _settle(), "the load settles")
	return rig.editor


func _settle() -> bool:
	return await TerraRig.settle(get_tree(), _rigs)


## A market town dressed on a street across the map, its paving still landing (the core's work is
## in flight, so the next presses wait): the settlement's id.
func _village(editor: AuthoringEditor) -> int:
	var street := editor.walls.place(
		Wall.Kind.ROW, Vector3(-12, 0, 0), Vector3(12, 0, 0), -1.0, {"seed": 5, "side": 2, "preset": 3}
	)
	assert_true(await _settle(), "the street lands")
	var id := editor.settlements.dress(street, "market_town")
	assert_gt(id, 0, "the street is dressed")
	assert_true(editor.has_height_work(), "the dressing's paving is in flight")
	return id


func _weight_at(p: Vector2, surface: String) -> int:
	var slot := _doc.surface_ids.find(surface)
	if slot < 0:
		return 0
	var s := _doc.world_to_sample(p).round()
	return _doc.surface_weight(_doc.sample_index(int(s.x), int(s.y)), slot)


func test_two_quick_plaza_presses_keep_both_plazas_and_undo_one_at_a_time() -> void:
	var editor := await _section_editor()
	if editor == null:
		return
	var id := await _village(editor)
	var history := editor.history
	var entries := history.undo_count()
	var strokes := _doc.settlement(id).ground.size()
	assert_true(editor.settlements.add_plaza(id, Vector2(-7, 10), 3.0), "the first plaza")
	assert_true(editor.settlements.add_plaza(id, Vector2(7, 10), 3.0), "the second, at once")
	assert_true(editor.presses.is_waiting(), "the second press waits for the first to land")
	assert_true(await _settle(), "both land")
	var plazas := _doc.settlement(id).plazas
	assert_eq(plazas.size(), 2, "the record holds both plazas")
	assert_gt(_weight_at(Vector2(-7, 10), "cobblestone"), 200, "the first is paved")
	assert_gt(_weight_at(Vector2(7, 10), "cobblestone"), 200, "the second is paved")
	assert_eq(_doc.settlement(id).ground.size(), strokes + 2, "both pavings listed")
	assert_eq(history.undo_count(), entries + 2, "one history entry per press")
	history.undo()
	assert_true(await _settle(), "the first undo lands")
	assert_eq(_doc.settlement(id).plazas.size(), 1, "one undo takes back the second plaza")
	assert_eq(_weight_at(Vector2(7, 10), "cobblestone"), 0, "its paving is gone")
	assert_gt(_weight_at(Vector2(-7, 10), "cobblestone"), 200, "the first stays paved")
	history.undo()
	assert_true(await _settle(), "the second undo lands")
	assert_eq(_doc.settlement(id).plazas.size(), 0, "two undos leave no plaza")
	assert_eq(_weight_at(Vector2(-7, 10), "cobblestone"), 0, "the first paving is gone too")


func test_a_change_of_character_pressed_behind_a_plaza_keeps_it() -> void:
	var editor := await _section_editor()
	if editor == null:
		return
	var id := await _village(editor)
	assert_true(editor.settlements.add_plaza(id, Vector2(-7, 10), 3.0), "the plaza")
	assert_true(editor.settlements.set_kit(id, "farming_hamlet"), "the new character, at once")
	assert_true(editor.presses.is_waiting(), "the change waits for the plaza to land")
	assert_true(await _settle(), "both land")
	var record := _doc.settlement(id)
	assert_eq(record.kit, "farming_hamlet", "the new character")
	assert_eq(record.plazas.size(), 1, "the plaza is kept")
	if record.plazas.size() == 1:
		assert_gte(
			VillagePlazas.stroke_index(record.ground, record.plazas[0]), 0, "and listed paved"
		)
