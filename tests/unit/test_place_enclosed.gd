extends GutTest
## The Place tool on an enclosed map (docs/systems/rooms.md "Place on an enclosed map"), over a new
## dungeon map on the terrain core with its rock and seed room (AuthoringController.start_enclosed):
## the pointer's point is the floor seen under the hand, sliding off a wall or the rock onto the
## nearest floor without a jump up to the rock's top, and refused far out on the rock; a piece set
## on a floor stands at the floor's height; nothing is placed on rock; a placement undoes, redoes,
## saves and reopens. The pane offers the enclosed places only, the map's own leading with a piece
## picked. On an open map the pointer's point, the hint row and the pane are as they were. Saved
## under DIR, removed after each test.

const DIR := "user://_moods-place_/"
const PATH := DIR + "place.ttmap"
## How close a height must be to the floor (m).
const TOLERANCE_M := 0.02
## The core library's dungeon.
const DUNGEON := "dungeon_summer_s1"

var _rigs: Array[TerraRig] = []


func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)


func after_each() -> void:
	TerraRig.free_all(_rigs)
	for file_name in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR + file_name)
	DirAccess.remove_absolute(DIR.trim_suffix("/"))


## A new dungeon map with its rock and seed room (8 x 7 m at the middle), settled; null (pending)
## without the native library.
func _dungeon() -> TerraRig:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return null
	var doc := NewMap.create(100, DUNGEON, 77)
	var rig := await TerraRig.over(self, doc)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the map loads")
	assert_true(AuthoringController.start_enclosed(rig.editor), "filled")
	rig.history.clear()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the rock lands")
	return rig


## The pointer's point under a ray straight down onto map point `xz` (map frame).
func _aim(mode: PlaceBrush, rig: TerraRig, xz: Vector2) -> Vector3:
	var origin := rig.editor.to_world(Vector3(xz.x, 40.0, xz.y))
	var below := rig.editor.to_world(Vector3(xz.x, 0.0, xz.y))
	return rig.editor.to_map(mode.hit_surface(rig.editor, origin, below - origin, below))


func _base(rig: TerraRig) -> float:
	return (rig.doc.rooms as RoomPlan).base_y


func _rule(rig: TerraRig) -> Dictionary:
	var lead := PlaceTool.lead_biome(rig.doc, rig.editor.palette_root)
	return rig.editor.species_rule(lead, "rock")


func test_the_aim_stands_on_the_floor_and_slides_off_a_wall_without_a_jump() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var mode := PlaceBrush.new()
	var base := _base(rig)
	var centre := _aim(mode, rig, Vector2(1.0, 0.5))
	assert_false(mode.refused, "a floor is never refused")
	assert_almost_eq(centre.y, base, TOLERANCE_M, "on the floor")
	assert_almost_eq(Vector2(centre.x, centre.z), Vector2(1.0, 0.5), Vector2.ONE * 0.01, "under it")
	# The hand crosses the seed room's east wall (x = 4) onto the rock in 0.1 m steps.
	var last := Vector3.INF
	var biggest := 0.0
	for i in 21:
		var at := _aim(mode, rig, Vector2(3.0 + 0.1 * i, 1.0))
		assert_false(mode.refused, "within the slide at x %.1f" % (3.0 + 0.1 * i))
		assert_almost_eq(at.y, base, TOLERANCE_M, "never up on the rock's top")
		assert_lte(at.x, 4.0 - LightFloor.INSET_M + 0.01, "clear of the wall")
		if last != Vector3.INF:
			biggest = maxf(biggest, at.distance_to(last))
		last = at
	assert_lt(biggest, 0.5, "the ring glides along the wall (largest step %.2f m)" % biggest)
	var far := _aim(mode, rig, Vector2(10.0, 9.0))
	assert_true(mode.refused, "far out on the rock: refused")
	assert_gt(far.y, base + 1.0, "the dot is on the rock's top, at the hand")


func test_a_piece_on_the_floor_stands_at_its_height_and_none_goes_on_rock() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var rule := _rule(rig)
	assert_false(rule.is_empty(), "the dungeon offers its rock")
	var mode := PlaceBrush.new()
	var slid := rig.editor.to_world(_aim(mode, rig, Vector2(4.6, -1.0)))
	var handle := rig.editor.place_prop(rule, slid, Vector3.UP)
	rig.editor.commit_prop_edit()
	assert_false(handle.is_empty(), "placed on the floor by the wall")
	var row: PackedFloat32Array = handle.get("row", PackedFloat32Array())
	if row.size() > 2:
		assert_almost_eq(row[1], _base(rig), TOLERANCE_M, "at the floor's height")
		var ground := rig.session().height_at(row[0], row[2])
		assert_almost_eq(row[1], ground, TOLERANCE_M, "on the ground drawn there")
	var rock := rig.editor.to_world(Vector3(10.0, _base(rig) + 3.0, 9.0))
	assert_true(rig.editor.place_prop(rule, rock, Vector3.UP).is_empty(), "nothing on rock")
	assert_eq(rig.history.undo_count(), 1, "one placement recorded")


func test_a_placement_undoes_redoes_saves_and_reopens() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var rule := _rule(rig)
	var at := rig.editor.to_world(Vector3(-2.0, _base(rig), 1.0))
	assert_false(rig.editor.place_prop(rule, at, Vector3.UP).is_empty())
	rig.editor.commit_prop_edit()
	assert_false(rig.editor.prop_at(at).is_empty(), "placed")
	rig.history.undo()
	assert_true(rig.editor.prop_at(at).is_empty(), "undone")
	rig.history.redo()
	assert_false(rig.editor.prop_at(at).is_empty(), "redone")
	var placed := rig.editor.props.rows_by_asset()
	rig.doc.props = placed
	assert_eq(MapDocumentIO.write(rig.doc, PATH), OK)
	var opened := await TerraRig.open(self, PATH)
	assert_not_null(opened, "the map reopens")
	if opened == null:
		return
	_rigs.append(opened)
	assert_true(await TerraRig.settle(get_tree(), [opened]))
	assert_eq(opened.doc.props, placed, "the same pieces, where they were")


func test_an_open_map_aims_at_its_ground_with_the_base_hint_row() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	var rig := await TerraRig.over(self, doc)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	var mode := PlaceBrush.new()
	var ground := Vector3(1.5, 0.25, -2.0)
	var origin := ground + Vector3(0, 30, 0)
	assert_eq(mode.hit_surface(rig.editor, origin, Vector3.DOWN, ground), ground, "the ground")
	assert_false(mode.refused)
	mode.rule = {"key": "boulder"}
	assert_eq(mode.hint_rows(), [], "the bar keeps its base keys")


func test_the_hint_row_names_the_piece_a_click_places() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var mode := PlaceBrush.new()
	mode.rule = _rule(rig)
	_aim(mode, rig, Vector2(0.0, 0.0))
	assert_eq(mode.hint_rows()[0], {"key": "Click", "action": "Place rock"})
	_aim(mode, rig, Vector2(10.0, 9.0))
	assert_eq(mode.hint_rows(), [], "far out on the rock no click is offered")


# -- The pane ---------------------------------------------------------------------------------


func _panel() -> AuthoringPanel:
	var host := Control.new()
	host.size = Vector2(1371.0, 771.0)
	add_child_autofree(host)
	var panel := AuthoringPanel.new()
	panel.theme = AuthoringChrome.surface_theme()
	host.add_child(panel)
	panel.show_tool_pane(AuthoringPanel.TOOL_PLACE)
	return panel


func _enclosed_ids(root: String) -> Array[String]:
	var ids: Array[String] = []
	for entry in PaletteLibrary.biomes(root):
		if PaletteLibrary.ENCLOSED_TAG in (entry.get("tags", []) as Array):
			ids.append(String(entry["id"]))
	return ids


func test_an_enclosed_map_offers_its_own_pieces_first_and_no_trees() -> void:
	var panel := _panel()
	var root := panel.palette_root
	var doc := NewMap.create(100, DUNGEON, 77)
	var lead := PlaceTool.lead_biome(doc, root)
	assert_eq(lead, DUNGEON, "the dungeon's own pieces lead")
	var key := panel.offer_place(lead, true)
	assert_eq(key, String(AuthoringPanel.place_species(lead, root)[0]["key"]), "its first is picked")
	assert_eq((panel.place_rows[lead] as TileRow).selected, StringName(lead + "|" + key))
	var enclosed := _enclosed_ids(root)
	for biome_id: String in panel._place_foldouts:
		var shown: bool = (panel._place_foldouts[biome_id] as Foldout).visible
		assert_eq(shown, biome_id in enclosed, "%s shown only if enclosed" % biome_id)
	var others := panel._place_others as Foldout
	assert_eq(others.title, AuthoringPanel.OTHER_PLACES)
	assert_true(panel.place_note.visible, "the note says what a click does")
	assert_string_contains(panel.place_note.text, "dungeon")
	# Back to an open map: every group shows again under Other biomes, the note goes.
	assert_eq(panel.offer_place("", false), "")
	for biome_id: String in panel._place_foldouts:
		assert_true((panel._place_foldouts[biome_id] as Foldout).visible, biome_id)
	assert_eq(others.title, AuthoringPanel.OTHER_BIOMES)
	assert_false(panel.place_note.visible)
