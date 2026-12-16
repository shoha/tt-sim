extends GutTest

## The Village tool (villagetool, docs/systems/villages.md section 10): the pure rules
## (VillagePlazas: pick, radius of a drag, the village a press belongs to, a plaza's paving
## stroke, the pane's state; VillageSwatch), the editor's new edits (resize_plaza, remove_plaza
## that takes the paving back) as one history entry each with a live-edit peer ending level, the
## brush's gestures (VillageBrush on a BrushTool), the pane (VillageToolPane) and the tool's place
## in the registry. The paving tests run on a map with a terrain section (the paving goes through
## the terrain core) and are pending without the native library.

const A := BrushTool.Action

var _map: Node3D = null
var _doc: MapDocument = null
var _history: AuthoringHistory = null
var _rigs: Array[TerraRig] = []


func after_each() -> void:
	VillageProps.touchable = true
	TerraRig.free_all(_rigs)


func before_each() -> void:
	# The plaza gestures here press on bare ground; the furnishings have their own tests.
	VillageProps.touchable = false
	_map = Node3D.new()
	_map.name = "LevelMap"
	add_child_autofree(_map)
	_history = AuthoringHistory.new()
	_doc = MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	StructureRecipes.ensure_served()


func _editor(doc: MapDocument = null, history: AuthoringHistory = null) -> AuthoringEditor:
	var use := doc if doc != null else _doc
	var root := _map
	if doc != null:
		root = Node3D.new()
		add_child_autofree(root)
	root.add_child(AuthoredTerrain.create(use))
	var node := AuthoredScatter.create()
	node.name = MapSourceLoader.SCATTER_NODE
	node.budget = 1_000_000_000
	node.grow_seconds = 0.0
	root.add_child(node)
	var editor := AuthoringEditor.create(use, root, history if history != null else _history)
	editor.scatter.attach_document(use)
	return editor


## The editor over `_doc` given a terrain section, where the paving is painted (through the
## terrain core); null (the test pending) without the native library.
func _section_editor() -> AuthoringEditor:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return null
	var rig := await TerraRig.over(self, _doc)
	_rigs.append(rig)
	_history = rig.history
	assert_true(await _settle(), "the load settles")
	return rig.editor


## Frames until the edits have landed.
func _settle() -> bool:
	return await TerraRig.settle(get_tree(), _rigs)


func _street(editor: AuthoringEditor) -> int:
	return editor.walls.place(
		Wall.Kind.ROW,
		Vector3(-12, 0, 0),
		Vector3(12, 0, 0),
		-1.0,
		{"seed": 5, "side": 2, "preset": 3}
	)


func _paint_state(doc: MapDocument) -> String:
	var weights := doc.surface_weights
	return "%s|%d|%d" % [",".join(doc.surface_ids), weights.size(), hash(weights)]


func _weight_at(p: Vector2, surface: String) -> int:
	var s := _doc.world_to_sample(p).round()
	return _doc.surface_weight(_doc.sample_index(int(s.x), int(s.y)), _doc.surface_ids.find(surface))


func _village(plazas: Array = []) -> Settlement:
	var record := Settlement.make(1, "market_town", 1, 5)
	for plaza in plazas:
		record.plazas.append(plaza)
	return record


func _list(records: Array[Settlement]) -> Array[Settlement]:
	return records


# --- the pure rules --------------------------------------------------------------------------


func test_radius_is_held_to_the_plaza_range_in_tenths() -> void:
	assert_eq(VillagePlazas.clamp_radius(0.2), Settlement.PLAZA_MIN_RADIUS_M)
	assert_eq(VillagePlazas.clamp_radius(99.0), Settlement.PLAZA_MAX_RADIUS_M)
	assert_eq(VillagePlazas.clamp_radius(5.04), 5.0)
	assert_almost_eq(VillagePlazas.clamp_radius(5.06), 5.1, 0.0001)


func test_a_click_or_short_drag_makes_the_default_plaza_and_a_drag_sizes_it() -> void:
	var center := Vector2(3, 4)
	assert_eq(VillagePlazas.radius_for_drag(center, center), VillagePlazas.DEFAULT_RADIUS_M)
	assert_eq(
		VillagePlazas.radius_for_drag(center, center + Vector2(1.2, 0)), VillagePlazas.DEFAULT_RADIUS_M
	)
	assert_eq(VillagePlazas.radius_for_drag(center, center + Vector2(0, 7.04)), 7.0)
	assert_eq(VillagePlazas.radius_for_drag(center, center + Vector2(2, 0)), 2.0)
	assert_eq(VillagePlazas.radius_for_drag(center, center + Vector2(40, 0)), 16.0, "clamped")


func test_a_rim_drag_follows_the_pointer_without_jumping_where_it_grabbed() -> void:
	assert_eq(VillagePlazas.radius_for_rim_drag(5.0, 5.4, 5.4), 5.0, "no move, no change")
	assert_eq(VillagePlazas.radius_for_rim_drag(5.0, 5.4, 8.4), 8.0)
	assert_eq(VillagePlazas.radius_for_rim_drag(5.0, 5.4, 0.0), 2.0, "clamped to the minimum")


func test_pick_prefers_the_rim_then_the_smallest_disc_and_otherwise_nothing() -> void:
	var big := _village([{"at": Vector2(0, 0), "radius": 8.0}])
	var small := Settlement.make(2, "farming_hamlet", 2, 5)
	small.plazas = [{"at": Vector2(0, 0), "radius": 3.0}]
	var all := _list([big, small])
	var rim := VillagePlazas.pick(all, Vector2(8.3, 0), 0.9)
	assert_eq(rim["settlement"], 1)
	assert_eq(rim["part"], VillagePlazas.PART_RIM)
	var inside := VillagePlazas.pick(all, Vector2(1, 0), 0.9)
	assert_eq(inside["settlement"], 2, "the smaller disc of the two")
	assert_eq(inside["part"], VillagePlazas.PART_INSIDE)
	assert_eq(VillagePlazas.pick(all, Vector2(20, 0), 0.9), {}, "bare ground")
	var near_both := VillagePlazas.pick(all, Vector2(3.2, 0), 0.9)
	assert_eq(near_both["settlement"], 2, "the nearer rim wins over the bigger disc's inside")
	assert_eq(near_both["part"], VillagePlazas.PART_RIM)


func test_a_press_belongs_to_the_picked_village_in_reach_else_the_nearest() -> void:
	_doc = MapDocument.create_flat(Vector2i(64, 64), "grass", "v", 9)
	var editor := _editor()
	var first := editor.walls.place(
		Wall.Kind.ROW,
		Vector3(-12, 0, -32),
		Vector3(12, 0, -32),
		-1.0,
		{"seed": 5, "side": 2, "preset": 3}
	)
	var second := editor.walls.place(
		Wall.Kind.ROW,
		Vector3(-12, 0, 32),
		Vector3(12, 0, 32),
		-1.0,
		{"seed": 6, "side": 2, "preset": 3}
	)
	var a := editor.settlements.dress(first, "farming_hamlet")
	var b := editor.settlements.dress(second, "market_town")
	assert_gt(a, 0)
	assert_gt(b, 0)
	var near_a := Vector2(0, -22)
	var near_b := Vector2(0, 38)
	assert_eq(VillagePlazas.village_for(_doc, near_a, a, 30.0), a, "in reach of the picked one")
	assert_eq(VillagePlazas.village_for(_doc, near_b, a, 30.0), b, "too far from it: the nearer one")
	var between := Vector2(0, 1)
	assert_eq(VillagePlazas.village_for(_doc, between, -1), b, "nearest when none is picked")
	assert_eq(VillagePlazas.village_for(_doc, between, a), a, "the picked one by a few meters")
	assert_eq(VillagePlazas.village_for(_doc, Vector2(0, 8), a), b, "but not by many")
	assert_eq(VillagePlazas.village_for(_doc, Vector2(0, 0), -1, 20.0), -1, "out of everyone's reach")
	assert_almost_eq(VillagePlazas.distance_to(_doc, _doc.settlement(a), near_a), 10.0, 0.01)


func test_a_plazas_paving_stroke_is_found_and_a_missing_one_is_minus_one() -> void:
	var plaza := {"at": Vector2(1.25, 8.5), "radius": 4.0}
	var ground: Array[Dictionary] = [
		{"surface": "a", "from": Vector2(-12, 0), "to": Vector2(12, 0), "radius": 3.2, "seconds": 1.2},
		{
			"surface": "b",
			"from": Vector2(1.25, 8.5),
			"to": Vector2(1.25, 8.5),
			"radius": 4.48,
			"seconds": 1.2
		},
		{"surface": "a", "from": Vector2(2, 2), "to": Vector2(2, 3), "radius": 1.0, "seconds": 1.2},
	]
	assert_eq(VillagePlazas.stroke_index(ground, plaza), 1)
	assert_eq(VillagePlazas.stroke_index(ground, {"at": Vector2(1.25, 8.5), "radius": 5.0}), -1)
	assert_eq(VillagePlazas.stroke_index(ground, {"at": Vector2(9, 9), "radius": 4.0}), -1)


func test_the_panes_state_names_the_picked_village_and_plaza() -> void:
	var record := _village(
		[{"at": Vector2(0, 9), "radius": 4.0}, {"at": Vector2(5, 9), "radius": 2.5}]
	)
	_doc.settlements = _list([record])
	var state := VillagePlazas.state_of(_doc, 1, 1)
	assert_eq(state["village"], 1)
	assert_eq(state["kit"], "market_town")
	assert_eq(state["plazas"], 2)
	assert_eq(state["plaza"], 1)
	assert_eq(state["radius"], 2.5)
	assert_false(state["full"])
	assert_ne(state["road"], "", "the kit's road surface is named")
	assert_ne(state["plaza_ground"], "")
	var none := VillagePlazas.state_of(_doc, -1, -1)
	assert_eq(none["village"], -1)
	assert_eq(none["plaza"], -1)
	assert_eq((none["villages"] as Array).size(), 1)
	assert_eq(VillagePlazas.state_of(_doc, 1, 7)["plaza"], -1, "an index past the end is none")


func test_a_kit_vignette_is_its_paving_on_its_own_ground_with_a_piece() -> void:
	var paving := Image.create(48, 48, false, Image.FORMAT_RGBA8)
	paving.fill(Color(0.8, 0.78, 0.7))
	var means: Array[Color] = []
	for kit in Settlement.KIND_NAMES:
		var picture := VillageSwatch.vignette(kit, paving)
		assert_eq(picture.get_width(), 48, kit)
		var ground: Color = VillageSwatch.LOOKS[kit]["ground"]
		var corner := picture.get_pixel(1, 46)
		assert_lt(_distance(corner, ground), 0.2, "%s: the corner is the kit's ground" % kit)
		var on_disc := picture.get_pixel(7, 28)
		assert_lt(_distance(on_disc, paving.get_pixel(7, 28)), 0.08, "%s: the disc is the paving" % kit)
		assert_false(VillageSwatch.piece_layers(VillageSwatch.LOOKS[kit]["piece"]).is_empty(), kit)
		var copy := picture.duplicate() as Image
		copy.resize(1, 1, Image.INTERPOLATE_BILINEAR)
		means.append(copy.get_pixel(0, 0))
	for a in means.size():
		for b in range(a + 1, means.size()):
			assert_gt(_distance(means[a], means[b]), 0.08, "two kits paved alike still read apart")


func test_the_modern_town_is_the_fifth_character_with_its_phone_box_on_mint() -> void:
	assert_eq(Settlement.KIND_NAMES.size(), 5, "procgen's five kits")
	var kits: Array[String] = []
	for item in SettlementSection.CHIPS:
		kits.append(String(item["kit"]))
		assert_ne(String(item["tip"]), "", "%s has a tip" % item["kit"])
	assert_eq(kits, Settlement.KIND_NAMES, "a chip per kit, in procgen's order")
	assert_eq(String(SettlementSection.CHIPS[4]["label"]), "Modern town")
	assert_eq(VillageSwatch.LOOKS["modern_town"]["piece"], &"phone_box")
	var paving := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	paving.fill(Color(0.8, 0.8, 0.78))
	var picture := VillageSwatch.vignette("modern_town", paving)
	var body := picture.get_pixel(32, 38)
	assert_lt(_distance(body, VillageSwatch.BOX_RED), 0.12, "the box's red stands mid-tile")
	var corner := picture.get_pixel(1, 62)
	assert_gt(corner.g, corner.r, "the ground is a cool mint, not a warm one")
	var pane := VillageToolPane.new()
	add_child_autofree(pane)
	_doc.settlements = _list([_village([{"at": Vector2(0, 9), "radius": 4.0}])])
	pane.show_state(VillagePlazas.state_of(_doc, 1, 0))
	assert_true(pane.kit_field.tiles.has_tile(&"village_kit_modern_town"), "the fifth tile")
	watch_signals(pane)
	pane.kit_field.tiles.get_node("village_kit_modern_town").button_pressed = true
	assert_signal_emitted_with_parameters(pane, "kit_picked", ["modern_town"])


func _distance(a: Color, b: Color) -> float:
	return Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length()


func test_every_kit_has_a_picture_of_its_own_ground() -> void:
	for kit in Settlement.KIND_NAMES:
		var texture := VillageSwatch.kit_texture(kit, PaletteLibrary.DEFAULT_ROOT, 24)
		assert_eq(texture.get_width(), 24, kit)
		assert_ne(VillagePlazas.ground_of(kit).get("road", ""), "", kit)
		var paving := VillageSwatch.paving_color(kit, PaletteLibrary.DEFAULT_ROOT)
		assert_eq(paving.a, 1.0, "%s: the preview tint is opaque until drawn" % kit)


func test_a_handle_dot_is_a_rim_target_wider_than_the_band() -> void:
	var records := _list([_village([{"at": Vector2(0, 0), "radius": 4.0}])])
	var dot: Vector2 = VillagePlazas.handle_points(Vector2.ZERO, 4.0)[0]
	var off := dot + (dot - Vector2.ZERO).normalized() * 1.5
	assert_true(VillagePlazas.pick(records, off, 0.9).is_empty(), "past the band alone")
	assert_eq(VillagePlazas.pick(records, off, 0.9, 2.0)["part"], VillagePlazas.PART_RIM)
	var halfway := Vector2.from_angle(VillagePlazas.HANDLE_ANGLE + TAU / 8.0) * 5.5
	assert_true(VillagePlazas.pick(records, halfway, 0.9, 2.0).is_empty(), "between dots, the band")


func test_a_villages_number_sits_on_its_street_and_the_preview_reads_live() -> void:
	var editor := _editor()
	var id := editor.settlements.dress(_street(editor), "market_town")
	var anchor := VillagePlazas.anchor_of(_doc, _doc.settlement(id))
	assert_lt(anchor.length(), 0.05, "the street's middle")
	assert_eq(VillagePlazas.village_name(id), "Village %d" % id)
	var state := VillagePlazas.with_preview(VillagePlazas.state_of(_doc, id, -1), 7.5)
	assert_true(state["sizing"])
	assert_eq(state["radius"], 7.5)
	assert_false(VillagePlazas.state_of(_doc, id, -1)["sizing"], "the document's state is not")


# --- the editor: resize and remove -------------------------------------------------------------


func test_resizing_a_plaza_repaves_it_as_one_entry_and_undoes() -> void:
	var editor := await _section_editor()
	if editor == null:
		return
	var id := editor.settlements.dress(_street(editor), "market_town", 0.7, 1.0)
	assert_true(editor.settlements.add_plaza(id, Vector2(0, 10), 3.0))
	assert_true(await _settle(), "the plaza lands")
	var small := _paint_state(_doc)
	var strokes := _doc.settlement(id).ground.size()
	var entries := _history.undo_count()
	assert_true(editor.settlements.resize_plaza(id, 0, 5.5))
	assert_true(await _settle(), "the resize lands")
	assert_eq(_history.undo_count(), entries + 1, "the paving and the record are one entry")
	assert_eq(_doc.settlement(id).plazas[0]["radius"], 5.5)
	var ground := _doc.settlement(id).ground
	assert_eq(ground.size(), strokes, "the old disc stroke was replaced, not added to")
	assert_ne(_paint_state(_doc), small, "repaved")
	assert_gt(_weight_at(Vector2(0, 14.8), "cobblestone"), 100, "the wider disc reaches 4.8 m out")
	var wide := {"at": Vector2(0, 10), "radius": 5.5}
	assert_eq(VillagePlazas.stroke_index(ground, wide), strokes - 1)
	_history.undo()
	assert_true(await _settle(), "the undo lands")
	assert_eq(_paint_state(_doc), small)
	assert_eq(_doc.settlement(id).plazas[0]["radius"], 3.0)
	_history.redo()
	assert_true(await _settle(), "the redo lands")
	assert_eq(_doc.settlement(id).plazas[0]["radius"], 5.5)


func test_a_smaller_plaza_gives_its_ground_back() -> void:
	var editor := await _section_editor()
	if editor == null:
		return
	var id := editor.settlements.dress(_street(editor), "market_town")
	assert_true(editor.settlements.add_plaza(id, Vector2(0, 10), 5.5))
	assert_true(await _settle(), "the plaza lands")
	assert_gt(_weight_at(Vector2(0, 14.8), "cobblestone"), 100)
	assert_true(editor.settlements.resize_plaza(id, 0, 3.0))
	assert_true(await _settle(), "the resize lands")
	assert_eq(_weight_at(Vector2(0, 14.8), "cobblestone"), 0, "bare again beyond the new rim")
	assert_gt(_weight_at(Vector2(0, 10), "cobblestone"), 200, "paved inside it")


func test_resize_refuses_what_the_record_refuses_or_changes_nothing() -> void:
	var editor := _editor()
	var id := editor.settlements.dress(_street(editor), "market_town")
	assert_true(editor.settlements.add_plaza(id, Vector2(0, 10), 3.0))
	var entries := _history.undo_count()
	assert_false(editor.settlements.resize_plaza(id, 0, 3.0), "the same size")
	assert_false(editor.settlements.resize_plaza(id, 0, 40.0), "too wide")
	assert_eq(editor.settlements.last_refusal, SettlementEditor.REFUSED_PLAZA)
	assert_false(editor.settlements.resize_plaza(id, 0, 0.5), "too small")
	assert_false(editor.settlements.resize_plaza(id, 3, 4.0), "no such plaza")
	assert_false(editor.settlements.resize_plaza(99, 0, 4.0), "no such village")
	assert_eq(_history.undo_count(), entries, "nothing was recorded")
	assert_eq(_doc.settlement(id).plazas[0]["radius"], 3.0)


func test_removing_a_plaza_takes_its_paving_back_in_one_entry() -> void:
	var editor := await _section_editor()
	if editor == null:
		return
	var id := editor.settlements.dress(_street(editor), "market_town")
	assert_true(await _settle(), "the paving lands")
	var before := _doc.surface_weights.duplicate()
	var strokes := _doc.settlement(id).ground.size()
	assert_true(editor.settlements.add_plaza(id, Vector2(0, 10), 3.0))
	assert_true(await _settle(), "the plaza lands")
	var paved := _paint_state(_doc)
	assert_ne(_doc.surface_weights, before)
	assert_true(_doc.surface_ids.has("cobblestone"))
	var entries := _history.undo_count()
	assert_true(editor.settlements.remove_plaza(id, 0))
	assert_true(await _settle(), "the removal lands")
	assert_eq(_history.undo_count(), entries + 1)
	assert_eq(_doc.settlement(id).plazas.size(), 0)
	assert_eq(_doc.settlement(id).ground.size(), strokes, "its stroke left the record's list")
	# The surface table keeps the plaza's name (the terrain core keeps a name once taken), and the
	# name is last, so the planes compare byte for byte.
	assert_eq(_doc.surface_weights, before, "the ground is as it was before the plaza")
	_history.undo()
	assert_true(await _settle(), "the undo lands")
	assert_eq(_paint_state(_doc), paved, "undo brings the plaza and its ground back")
	assert_eq(_doc.settlement(id).plazas.size(), 1)


func test_removing_a_plaza_leaves_the_others_paved_and_hand_paint_alone() -> void:
	var editor := await _section_editor()
	if editor == null:
		return
	var id := editor.settlements.dress(_street(editor), "market_town")
	assert_true(editor.settlements.add_plaza(id, Vector2(-7, 10), 3.0))
	assert_true(await _settle(), "the first plaza lands")
	assert_true(editor.settlements.add_plaza(id, Vector2(7, 10), 3.0))
	assert_true(await _settle(), "the plazas land")
	assert_eq(_doc.settlement(id).plazas.size(), 2, "two plazas")
	assert_true(editor.begin_surface_stroke("dirt_road_packed", false), "a hand Paint stroke")
	var at := editor.to_world(Vector3(0, 0, -11))
	for _frame in 30:
		editor.stroke_dab(at, at, 2.0, 0.1)
		editor.flush()
	assert_true(editor.end_stroke())
	assert_true(await _settle(), "the paving and the paint land")
	var handed := _weight_at(Vector2(0, -11), "dirt_road_packed")
	assert_gt(handed, 0, "the hand paint is down")
	assert_true(editor.settlements.remove_plaza(id, 0))
	assert_true(await _settle(), "the removal lands")
	assert_eq(_weight_at(Vector2(-7, 10), "cobblestone"), 0, "the first plaza is bare")
	assert_gt(_weight_at(Vector2(7, 10), "cobblestone"), 200, "the second stays paved")
	assert_eq(_weight_at(Vector2(0, -11), "dirt_road_packed"), handed, "hand paint is untouched")
	assert_eq(_doc.settlement(id).plazas[0]["at"], Vector2(7, 10), "the second is now the first")


func test_a_peer_ends_level_through_add_resize_remove_and_their_undos() -> void:
	var host := _editor()
	var street := _street(host)
	var peer_doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	peer_doc.walls = _doc.walls.duplicate()
	var peer := _editor(peer_doc, AuthoringHistory.new())
	var entries: Array[Dictionary] = []
	_history.recorded.connect(func(entry: Dictionary) -> void: entries.append(entry))
	var id := host.settlements.dress(street, "market_town")
	assert_true(host.settlements.add_plaza(id, Vector2(0, 10), 3.0))
	assert_true(host.settlements.resize_plaza(id, 0, 6.0))
	assert_true(host.settlements.remove_plaza(id, 0))
	assert_eq(entries.size(), 4, "dress, add, resize and remove are one entry each")
	for entry in entries:
		_send(entry, host, peer_doc, peer, false)
	assert_eq(_paint_state(peer_doc), _paint_state(_doc), "the same ground byte for byte")
	assert_eq(peer_doc.settlement(id).plazas.size(), 0)
	for k in range(entries.size() - 1, -1, -1):
		_history.undo()
		_send(entries[k], host, peer_doc, peer, true)
		assert_eq(_paint_state(peer_doc), _paint_state(_doc), "undo %d keeps the peer level" % k)
		assert_eq(peer_doc.settlements.size(), _doc.settlements.size())


func _send(
	entry: Dictionary, host: AuthoringEditor, peer_doc: MapDocument, peer: AuthoringEditor, undo: bool
) -> void:
	for op in LiveEditCodec.ops_of(entry, host, undo):
		var decoded := LiveEditCodec.decode(LiveEditCodec.encode(op), peer_doc)
		assert_eq(decoded["problem"], "")
		LiveEditCodec.apply(decoded["op"], peer)


# --- the brush: gestures -----------------------------------------------------------------------


func _tool(editor: AuthoringEditor) -> BrushTool:
	var tool := BrushTool.new()
	add_child_autofree(tool)
	tool.editor = editor
	return tool


func _frame(mode: VillageBrush, tool: BrushTool, at: Vector3) -> void:
	tool.hit = at
	mode.frame(tool)


func test_a_click_on_bare_ground_opens_a_default_plaza_in_one_entry_and_picks_it() -> void:
	var editor := _editor()
	var id := editor.settlements.dress(_street(editor), "farming_hamlet")
	var mode := VillageBrush.new()
	var tool := _tool(editor)
	_frame(mode, tool, Vector3(0, 0, 9))
	assert_eq(mode.selected_village, id, "the only village is picked without a press")
	var entries := _history.undo_count()
	assert_false(mode.press(tool))
	assert_true(mode.took_press())
	assert_eq(mode.gesture, VillageBrush.GESTURE_NEW)
	mode.end(tool)
	assert_eq(_doc.settlement(id).plazas.size(), 1)
	assert_eq(_doc.settlement(id).plazas[0]["radius"], VillagePlazas.DEFAULT_RADIUS_M)
	assert_eq(_history.undo_count(), entries + 1)
	assert_eq(mode.selected_plaza, 0)
	assert_true(mode.has_selection())
	assert_false(mode.took_press(), "the gesture is over")


func test_a_market_plaza_is_never_laid_smaller_than_its_stalls_allow() -> void:
	var editor := _editor()
	var id := editor.settlements.dress(_street(editor), "market_town")
	assert_eq(VillagePlazas.min_radius("market_town"), 6.0)
	assert_eq(VillagePlazas.min_radius("farming_hamlet"), Settlement.PLAZA_MIN_RADIUS_M)
	var mode := VillageBrush.new()
	var tool := _tool(editor)
	_frame(mode, tool, Vector3(0, 0, 9))
	mode.press(tool)
	mode.end(tool)
	assert_eq(_doc.settlement(id).plazas[0]["radius"], 6.0, "a click lays the market's floor")
	_frame(mode, tool, Vector3(-6, 0, -9))
	mode.press(tool)
	_frame(mode, tool, Vector3(-3, 0, -9))
	mode.end(tool)
	assert_eq(_doc.settlement(id).plazas[1]["radius"], 6.0, "a short drag too")
	assert_eq(VillagePlazas.radius_for_rim_drag(4.0, 4.0, 3.0, 4.0), 4.0, "a grab never shrinks")
	assert_eq(VillagePlazas.radius_for_rim_drag(4.0, 4.0, 5.0, 4.0), 5.0)


func test_dragging_from_bare_ground_sizes_the_new_plaza() -> void:
	var editor := _editor()
	var id := editor.settlements.dress(_street(editor), "farming_hamlet")
	var mode := VillageBrush.new()
	var tool := _tool(editor)
	_frame(mode, tool, Vector3(0, 0, 9))
	mode.press(tool)
	_frame(mode, tool, Vector3(4.04, 0, 9))
	assert_eq(mode.preview_radius(), 4.0, "the preview is the radius the release lays")
	assert_eq(_doc.settlement(id).plazas.size(), 0, "nothing is laid until the release")
	mode.end(tool)
	assert_eq(_doc.settlement(id).plazas[0]["radius"], 4.0)
	assert_eq(_doc.settlement(id).plazas[0]["at"], Vector2(0, 9))


func test_dragging_a_rim_resizes_and_a_press_inside_only_picks() -> void:
	var editor := _editor()
	var id := editor.settlements.dress(_street(editor), "market_town")
	assert_true(editor.settlements.add_plaza(id, Vector2(0, 9), 4.0))
	var mode := VillageBrush.new()
	var tool := _tool(editor)
	var entries := _history.undo_count()
	_frame(mode, tool, Vector3(1, 0, 9))
	assert_eq(mode.hover_part, VillagePlazas.PART_INSIDE)
	mode.press(tool)
	assert_eq(mode.gesture, VillageBrush.GESTURE_PICK)
	mode.end(tool)
	assert_eq(mode.selected_plaza, 0, "picked")
	assert_eq(_history.undo_count(), entries, "a pick records nothing")
	_frame(mode, tool, Vector3(4, 0, 9))
	assert_eq(mode.hover_part, VillagePlazas.PART_RIM)
	mode.press(tool)
	assert_eq(mode.gesture, VillageBrush.GESTURE_RESIZE)
	_frame(mode, tool, Vector3(7, 0, 9))
	assert_eq(mode.preview_radius(), 7.0, "the rim follows the pointer")
	assert_eq(_doc.settlement(id).plazas[0]["radius"], 4.0, "until the release")
	mode.end(tool)
	assert_eq(_doc.settlement(id).plazas[0]["radius"], 7.0)
	assert_eq(_history.undo_count(), entries + 1, "one entry for the whole drag")


func test_a_rim_press_released_in_place_changes_nothing() -> void:
	var editor := _editor()
	var id := editor.settlements.dress(_street(editor), "market_town")
	assert_true(editor.settlements.add_plaza(id, Vector2(0, 9), 4.0))
	var mode := VillageBrush.new()
	var tool := _tool(editor)
	var entries := _history.undo_count()
	_frame(mode, tool, Vector3(4, 0, 9))
	mode.press(tool)
	mode.end(tool)
	assert_eq(_history.undo_count(), entries)
	assert_eq(mode.selected_plaza, 0)


func test_a_press_with_no_village_or_a_full_one_says_why_and_lays_nothing() -> void:
	var editor := _editor()
	var mode := VillageBrush.new()
	var tool := _tool(editor)
	watch_signals(tool)
	_frame(mode, tool, Vector3(0, 0, 9))
	assert_false(mode.press(tool))
	assert_false(mode.took_press())
	assert_eq(mode.message(), VillageBrush.NO_VILLAGE)
	assert_signal_emitted_with_parameters(tool, "refused", [VillageBrush.NO_VILLAGE])
	var id := editor.settlements.dress(_street(editor), "market_town")
	for k in Settlement.MAX_PLAZAS:
		assert_true(editor.settlements.add_plaza(id, Vector2(-9.0 + 6.0 * k, 10), 2.5))
	_frame(mode, tool, Vector3(0, 0, -9))
	mode.press(tool)
	assert_eq(mode.message(), VillageBrush.FULL)
	assert_eq(_doc.settlement(id).plazas.size(), Settlement.MAX_PLAZAS)


func test_delete_removes_the_plaza_under_the_pointer_and_keeps_the_pick_in_step() -> void:
	var editor := _editor()
	var id := editor.settlements.dress(_street(editor), "market_town")
	assert_true(editor.settlements.add_plaza(id, Vector2(-7, 10), 3.0))
	assert_true(editor.settlements.add_plaza(id, Vector2(7, 10), 3.0))
	var mode := VillageBrush.new()
	var tool := _tool(editor)
	mode.select(id, 1)
	_frame(mode, tool, Vector3(-7, 0, 10))
	assert_true(mode.has_target())
	var key := InputEventKey.new()
	key.keycode = KEY_DELETE
	key.pressed = true
	assert_eq(BrushTool.decide(key, mode.picks, false, mode.has_target()), A.REMOVE)
	var entries := _history.undo_count()
	mode.remove_target(tool)
	assert_eq(_doc.settlement(id).plazas.size(), 1)
	assert_eq(_history.undo_count(), entries + 1)
	assert_eq(mode.selected_plaza, 0, "the picked plaza is now the first")
	assert_false(mode.has_target())
	assert_eq(BrushTool.decide(key, mode.picks, false, mode.has_target()), A.NONE, "nothing under it")


func test_brackets_step_the_plaza_under_the_pointer_a_meter() -> void:
	var editor := _editor()
	var id := editor.settlements.dress(_street(editor), "farming_hamlet")
	assert_true(editor.settlements.add_plaza(id, Vector2(0, 10), 4.0))
	var mode := VillageBrush.new()
	var tool := _tool(editor)
	_frame(mode, tool, Vector3(0, 0, 10))
	mode.step(tool, 1)
	assert_eq(_doc.settlement(id).plazas[0]["radius"], 5.0)
	mode.step(tool, -1)
	mode.step(tool, -1)
	assert_eq(_doc.settlement(id).plazas[0]["radius"], 3.0)
	for k in 6:
		mode.step(tool, -1)
	assert_eq(_doc.settlement(id).plazas[0]["radius"], 2.0, "held at the smallest")
	_frame(mode, tool, Vector3(0, 0, -9))
	mode.select(id, 0)
	mode.step(tool, 2)
	assert_eq(_doc.settlement(id).plazas[0]["radius"], 4.0, "with none under it, the picked plaza")


func test_escape_lets_go_of_a_gesture_then_of_the_pick() -> void:
	var editor := _editor()
	var id := editor.settlements.dress(_street(editor), "market_town")
	var mode := VillageBrush.new()
	var tool := _tool(editor)
	_frame(mode, tool, Vector3(0, 0, 9))
	mode.press(tool)
	_frame(mode, tool, Vector3(5, 0, 9))
	mode.cancel(tool)
	assert_eq(mode.gesture, &"")
	assert_eq(_doc.settlement(id).plazas.size(), 0, "nothing laid")
	assert_true(editor.settlements.add_plaza(id, Vector2(0, 9), 4.0))
	mode.select(id, 0)
	assert_true(mode.has_selection())
	mode.cancel(tool)
	assert_false(mode.has_selection())
	assert_eq(mode.selected_village, id, "the village stays picked")


func test_an_undo_that_takes_the_picked_plaza_away_lets_go_of_it() -> void:
	var editor := _editor()
	var id := editor.settlements.dress(_street(editor), "market_town")
	assert_true(editor.settlements.add_plaza(id, Vector2(0, 9), 4.0))
	var mode := VillageBrush.new()
	var tool := _tool(editor)
	mode.select(id, 0)
	_history.undo()
	_frame(mode, tool, Vector3(0, 0, -9))
	assert_eq(mode.selected_plaza, -1)
	assert_eq(mode.selected_village, id)


func test_the_view_changes_when_the_document_does() -> void:
	var editor := _editor()
	var id := editor.settlements.dress(_street(editor), "market_town")
	var mode := VillageBrush.new()
	var tool := _tool(editor)
	_frame(mode, tool, Vector3(0, 0, -9))
	watch_signals(mode)
	_frame(mode, tool, Vector3(1, 0, -9))
	assert_signal_not_emitted(mode, "view_changed")
	assert_true(editor.settlements.add_plaza(id, Vector2(0, 9), 4.0))
	_frame(mode, tool, Vector3(1, 0, -9))
	assert_signal_emitted(mode, "view_changed")


## The pane and the ghost's hint name one village, not two (the pane follows the mode's first
## pick, the ghost the village a press would join).
func test_the_pane_and_the_ghost_name_one_village_and_a_pick_stays() -> void:
	_doc = MapDocument.create_flat(Vector2i(64, 64), "grass", "v", 9)
	var editor := _editor()
	var ends := [[-20, "farming_hamlet"], [20, "market_town"]]
	var ids: Array[int] = []
	for pair in ends:
		var z := float(pair[0])
		var wall := editor.walls.place(
			Wall.Kind.ROW, Vector3(-12, 0, z), Vector3(12, 0, z), -1.0, {"seed": 5, "side": 2, "preset": 3}
		)
		ids.append(editor.settlements.dress(wall, String(pair[1])))
	var a := ids[0]
	var b := ids[1]
	var mode := VillageBrush.new()
	var tool := _tool(editor)
	for at in [Vector3(0, 0, 27), Vector3(0, 0, -13), Vector3(0, 0, 27)]:
		_frame(mode, tool, at)
		var ghost := mode.ghost_village(editor, editor.to_map_xz(at))
		var shown := VillagePlazas.state_of(_doc, mode.selected_village, mode.selected_plaza)
		assert_eq(shown["village"], ghost, "the pane names the village the ghost joins")
	assert_eq(mode.selected_village, b)
	assert_eq(VillageBrush.ghost_hint(_doc, b), VillageBrush.IDLE_IN % ("village %d" % b))
	mode.press(tool)
	mode.end(tool)
	assert_eq(_doc.settlement(b).plazas.size(), 1, "the press joined the village the pane named")
	_frame(mode, tool, Vector3(0, 0, -13))
	assert_eq(mode.selected_village, b, "a pick stays while the pointer is elsewhere")
	assert_eq(mode.ghost_village(editor, editor.to_map_xz(Vector3(0, 0, -13))), a)
	mode.press(tool)
	mode.end(tool)
	assert_eq(mode.selected_village, a, "a press elsewhere picks that village")
	var plaza: Dictionary = _doc.settlement(mode.selected_village).plazas[mode.selected_plaza]
	assert_eq(plaza["at"], editor.to_map_xz(Vector3(0, 0, -13)), "and the pane is on its new plaza")


# --- the pane and the registry -----------------------------------------------------------------


func test_the_tool_is_on_the_rail_with_an_icon_help_and_no_shortcut_clash() -> void:
	var tool := ToolRegistry.find(VillageTool.ID)
	assert_not_null(tool)
	assert_true(tool.exists_in(ToolDescriptor.AUTHORING))
	assert_false(tool.exists_in(ToolDescriptor.PLAY))
	assert_not_null(IconButton.load_icon(tool.icon), "the rail icon exists")
	assert_gt(tool.help_rows().size(), 3)
	assert_true(tool.brush_mode == VillageBrush)


func test_the_pane_shows_what_to_do_first_then_the_kits_with_their_ground() -> void:
	var pane := VillageToolPane.new()
	add_child_autofree(pane)
	pane.show_state(VillagePlazas.state_of(_doc, -1, -1))
	assert_true(pane.empty_note.visible, "no village: it says what to do")
	assert_false(pane.kit_field.visible)
	var record := _village([{"at": Vector2(0, 9), "radius": 4.0}])
	_doc.settlements = _list([record])
	pane.show_state(VillagePlazas.state_of(_doc, 1, 0), 3.28, "ft")
	assert_false(pane.empty_note.visible)
	assert_true(pane.kit_field.visible)
	for item in SettlementSection.CHIPS:
		assert_true(pane.kit_field.tiles.has_tile(StringName("village_kit_" + String(item["kit"]))))
	assert_eq(pane.kit_field.tiles.selected, &"village_kit_market_town")
	assert_eq(pane.kit_field.caption, "Character")
	assert_true(pane.plaza_box.visible)
	assert_eq(pane.plaza_title.text, "Room for 3 more plazas")
	assert_ne(pane.plaza_title.autowrap_mode, TextServer.AUTOWRAP_OFF, "it wraps, never clips")
	assert_ne(pane.plaza_title.theme_type_variation, &"SectionHeader", "a row is body text (T3)")
	assert_false(pane.remove_button.disabled)
	assert_true(pane.remove_button.visible)
	assert_false(pane.pick_note.visible)
	assert_eq(pane.size_slider.value, 4.0)
	assert_eq(pane.size_value.text, "26 ft", "the width across, in the level's units")
	assert_false(pane.village_field.visible, "one village needs no row of them")


func test_the_pane_signals_are_the_authors_picks_and_not_the_panes_updates() -> void:
	var pane := VillageToolPane.new()
	add_child_autofree(pane)
	_doc.settlements = _list([_village([{"at": Vector2(0, 9), "radius": 4.0}])])
	watch_signals(pane)
	pane.show_state(VillagePlazas.state_of(_doc, 1, 0))
	assert_signal_not_emitted(pane, "kit_picked")
	assert_signal_not_emitted(pane, "radius_committed")
	pane.kit_field.tiles.get_node("village_kit_hill_fort_village").button_pressed = true
	assert_signal_emitted_with_parameters(pane, "kit_picked", ["hill_fort_village"])
	pane.size_slider.value = 7.0
	assert_signal_emitted_with_parameters(pane, "radius_committed", [7.0])
	pane.remove_button.pressed.emit()
	assert_signal_emitted(pane, "remove_requested")


func test_the_pane_offers_a_row_of_villages_when_there_are_several() -> void:
	var pane := VillageToolPane.new()
	add_child_autofree(pane)
	var other := Settlement.make(2, "harbour_town", 2, 5)
	_doc.settlements = _list([_village(), other])
	pane.show_state(VillagePlazas.state_of(_doc, 2, -1))
	assert_true(pane.village_field.visible)
	assert_eq(pane.village_field.tiles.selected, &"village_2")
	assert_true(pane.size_slider.editable == false, "no plaza picked: the size is not editable")
	assert_true(pane.remove_button.disabled)
	assert_false(pane.size_row.visible, "nothing to size is not shown as a disabled box")
	assert_false(pane.pick_note.visible, "no plaza yet to click")
	var tile := pane.village_field.tiles.get_node("village_2") as Button
	assert_eq(tile.text, "Village 2", "one word, the board's and the hint's")
	assert_eq(pane.kit_field.caption, "Character of village 2", "the kit is the village's")
	watch_signals(pane)
	pane.village_field.tiles.get_node("village_1").button_pressed = true
	assert_signal_emitted_with_parameters(pane, "village_picked", [1])


func test_the_pane_reads_a_held_drag_live_and_counts_the_room_left() -> void:
	var pane := VillageToolPane.new()
	add_child_autofree(pane)
	_doc.settlements = _list([_village([{"at": Vector2(0, 9), "radius": 4.0}])])
	pane.show_state(VillagePlazas.state_of(_doc, 1, -1), 3.28, "ft")
	assert_true(pane.pick_note.visible, "a plaza to click")
	pane.show_state(VillagePlazas.with_preview(VillagePlazas.state_of(_doc, 1, -1), 6.0), 3.28, "ft")
	assert_true(pane.size_row.visible)
	assert_eq(pane.size_value.text, "39 ft", "the drag's width, not the last plaza's")
	assert_false(pane.size_slider.editable, "the drag owns the size until it is let go")
	assert_false(pane.remove_button.visible)
	assert_eq(VillageToolPane.room_text(3), "Room for 1 more plaza")
	assert_eq(VillageToolPane.room_text(4), VillageToolPane.ROOM_NONE)
